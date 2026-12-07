% клиент локальной llm (lm studio json_schema) и встроенный mock-режим для разработки
:- module(llm, [llm_decide/5]).
:- use_module(library(http/http_client)).
:- use_module(library(http/http_json)).
:- use_module(library(http/json)).

% подгружает переменные из bot/.env при старте модуля (если ещё не заданы в окружении)
load_env :-
    source_file(llm:load_env, Source),
    file_directory_name(Source, Dir),
    directory_file_path(Dir, '.env', File),
    ( exists_file(File) ->
        read_file_to_string(File, Contents, []),
        split_string(Contents, "\n", " \r\t", Lines),
        maplist(load_setting, Lines)
    ; true
    ).

load_setting(Line) :-
    ( sub_string(Line, Before, 1, After, "="),
      sub_string(Line, 0, Before, _, KeyText),
      normalize_space(atom(Key), KeyText),
      memberchk(Key, ['LLM_MODE','LLM_BASE_URL','LLM_MODEL','LLM_API_KEY']),
      \+ getenv(Key, _) ->
        sub_string(Line, _, After, 0, Value), setenv(Key, Value)
    ; true
    ).

:- initialization(load_env).

% читает настройку из env с подстановкой значения по умолчанию
setting(Key, Default, Value) :-
    ( getenv(Key, Env), Env \== '' -> Value = Env ; Value = Default ).

% главная точка входа: выбирает mock или live по LLM_MODE и возвращает call_tool/2 или respond/2
llm_decide(Query, Blocks, Tools, History, Decision) :-
    setting('LLM_MODE', mock, Mode),
    maplist(document_pair, Blocks, Pairs),
    maplist(history_entry, History, Results),
    ( Mode == mock -> mock(Query, Pairs, Results, Decision)
    ; Mode == live -> live(Query, Pairs, Tools, Results, Decision)
    ; domain_error(llm_mode, Mode)
    ).

document_pair(block(_, Kind, Text), Kind-Text).
document_pair(Kind-Text, Kind-Text).
document_pair(Dict, Kind-Text) :-
    is_dict(Dict), atom_string(Kind, Dict.kind), Text = Dict.text.

history_entry(tool_result(Name, Result), _{tool:Name, result:Result}).
history_entry(Dict, Dict) :- is_dict(Dict).

% детерминированный mock-режим для разработки и автотестов без lm studio
mock(Query, Pairs, History, Decision) :-
    string_lower(Query, Lower),
    ( sub_string(Lower, _, _, _, "статистик") -> Tool = doc_stats
    ; sub_string(Lower, _, _, _, "структур") -> Tool = check_structure
    ; sub_string(Lower, _, _, _, "проверь") -> Tool = check_structure
    ; sub_string(Lower, _, _, _, "шаблон") -> Tool = get_template
    ; Tool = none
    ),
    ( Tool == none ->
        append(Pairs, [paragraph-Query], Target),
        Decision = respond("Добавляю абзац.", Target)
    ; member(Entry, History), atom_string(Tool, Entry.tool) ->
        mock_result(Tool, Entry.result, Decision)
    ; Tool == get_template -> Decision = call_tool(Tool, _{name:"report"})
    ; Decision = call_tool(Tool, _{})
    ).

% преобразует результат mcp-тула в готовый ответ для mock-режима
mock_result(doc_stats, Result, respond(Reply, none)) :-
    format(string(Reply), 'Блоков: ~w, слов: ~w.', [Result.totalBlocks, Result.words]).
mock_result(check_structure, Result, respond(Reply, none)) :-
    ( Result.issues == [] -> Reply = "Замечаний нет."
    ; findall(Message, (member(I, Result.issues), Message = I.message), Messages),
      atomics_to_string(Messages, "\n", Reply)
    ).
mock_result(get_template, Result, respond("Применяю шаблон отчёта.", Target)) :-
    maplist(document_pair, Result.blocks, Target).

pair_json(Kind-Text, _{kind:Kind, text:Text}).

% живой запрос к lm studio: строго response_format.type = json_schema (на json_object возвращает 400)
live(Query, Pairs, Tools, History, Decision) :-
    setting('LLM_BASE_URL', 'http://localhost:1234/v1', Base),
    setting('LLM_MODEL', 'qwen2.5-coder-14b', Model),
    setting('LLM_API_KEY', 'lm-studio', Key),
    atom_concat(Base, '/chat/completions', URL),
    atom_concat('Bearer ', Key, Auth),
    atom_json_dict(ToolList, Tools, []),
    format(string(Rules), 'Помогай редактировать документ. Для call_tool выбери доступный инструмент, arguments_json - JSON-объект в строке. Учитывай результаты, максимум три вызова. Для respond ответь по-русски. Для правки верни modify_document=true и весь целевой документ, иначе false и пустой список. Инструменты: ~w', [ToolList]),
    Examples = ['Для статистики вызови doc_stats. Если результат уже есть, ответь по нему. Добавление блоков и явно заданную перестройку выполняй сразу через respond, без инструментов. get_template нужен только для запроса шаблона.',
                '{"action":"call_tool","tool":"doc_stats","arguments_json":"{}","reply":"Считаю статистику.","modify_document":false,"target_blocks":[]}',
                'Если документ содержит заголовок «План» и просят добавить абзац «Начало», сохрани заголовок:',
                '{"action":"respond","tool":"","arguments_json":"{}","reply":"Добавляю абзац.","modify_document":true,"target_blocks":[{"kind":"heading","text":"План"},{"kind":"paragraph","text":"Начало"}]}'],
    atomics_to_string([Rules|Examples], "\n", System),
    maplist(pair_json, Pairs, Blocks),
    atom_json_dict(Context, _{query:Query, blocks:Blocks, tool_results:History}, []),
    Messages = [_{role:system, content:System}, _{role:user, content:Context}],
    response_format(Format),
    Body = _{model:Model, messages:Messages, temperature:0.2, response_format:Format},
    ask(URL, Auth, Body, First),
    ( checked_decision(Query, Pairs, First, Valid) -> Decision = Valid
    ; Hint = "Исправь ответ. Заполни reply, передай arguments_json как строку с JSON-объектом. Сохрани исходные блоки, кроме явно запрошенных изменений.",
      append(Messages, [_{role:assistant, content:First}, _{role:user, content:Hint}], RetryMessages),
      ask(URL, Auth, Body.put(messages, RetryMessages), Second),
      ( checked_decision(Query, Pairs, Second, Valid) -> Decision = Valid
      ; Decision = respond("Модель не смогла подготовить корректный ответ.", none)
      )
    ).

% http post к локальной модели с таймаутом 60 с на холодный старт
ask(URL, Auth, Body, Content) :-
    http_post(URL, json(Body), Response,
              [timeout(60), json_object(dict), request_header('Authorization'=Auth)]),
    Response.choices = [Choice|_],
    Content = Choice.message.content.

% страховка от частичного ответа модели: не даём потерять больше половины блоков без явной просьбы
checked_decision(Query, Pairs, Content, Decision) :-
    catch((atom_json_dict(Content, Answer, []),
           string(Answer.reply), normalize_space(string(Reply), Answer.reply), Reply \== "",
           decision(Answer, Decision)), error(_, _), fail),
    ( Decision = respond(_, Target), is_list(Target) ->
        length(Pairs, Old), length(Target, New),
        ( 2 * New >= Old -> true
        ; re_match("(*UCP)(?i)\\b(удали|очисти|замени|шаблон|перепиши)\\b", Query)
        )
    ; true
    ).

% разбор json-ответа модели в терм call_tool/2 или respond/2
decision(Answer, Decision) :-
    ( Answer.action == "call_tool" ->
        atom_string(Name, Answer.tool),
        atom_json_dict(Answer.arguments_json, Args, []), is_dict(Args),
        Decision = call_tool(Name, Args)
    ; Answer.action == "respond", string(Answer.reply),
      ( Answer.modify_document == true -> maplist(document_pair, Answer.target_blocks, Target)
      ; Answer.modify_document == false, Target = none
      ),
      Decision = respond(Answer.reply, Target)
    ).

response_format(_{type:json_schema, json_schema:_{name:codoc_bot_decision, strict:true, schema:Schema}}) :-
    String = _{type:string},
    Block = _{type:object, additionalProperties:false, required:[kind,text],
              properties:_{kind:_{type:string, enum:[heading,paragraph]}, text:String}},
    Schema = _{type:object, additionalProperties:false,
               required:[action,tool,arguments_json,reply,modify_document,target_blocks],
               properties:_{action:_{type:string, enum:[call_tool,respond]}, tool:String,
                            arguments_json:String, reply:String, modify_document:_{type:boolean},
                            target_blocks:_{type:array, items:Block}}}.
