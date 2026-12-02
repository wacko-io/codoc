:- module(llm, [llm_decide/5]).
:- use_module(library(http/http_client)).
:- use_module(library(http/http_json)).
:- use_module(library(http/json)).

setting(Key, Default, Value) :-
    ( getenv(Key, Env), Env \== '' -> Value = Env ; Value = Default ).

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

live(Query, Pairs, Tools, History, Decision) :-
    setting('LLM_BASE_URL', 'http://localhost:1234/v1', Base),
    setting('LLM_MODEL', 'qwen2.5-coder-14b', Model),
    setting('LLM_API_KEY', 'lm-studio', Key),
    atom_concat(Base, '/chat/completions', URL),
    atom_concat('Bearer ', Key, Auth),
    atom_json_dict(ToolList, Tools, []),
    format(string(System), 'Помогай редактировать документ. Для call_tool выбери доступный инструмент, arguments_json — JSON-объект в строке. Учитывай результаты, максимум три вызова. Для respond ответь по-русски. Для правки верни modify_document=true и весь целевой документ, иначе false и пустой список. Инструменты: ~w', [ToolList]),
    maplist(pair_json, Pairs, Blocks),
    atom_json_dict(Context, _{query:Query, blocks:Blocks, tool_results:History}, []),
    Messages = [_{role:system, content:System}, _{role:user, content:Context}],
    response_format(Format),
    Body = _{model:Model, messages:Messages, temperature:0.2, response_format:Format},
    http_post(URL, json(Body), Response,
              [timeout(60), json_object(dict), request_header('Authorization'=Auth)]),
    Response.choices = [Choice|_],
    atom_json_dict(Choice.message.content, Answer, []),
    decision(Answer, Decision).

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
