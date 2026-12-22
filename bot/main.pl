:- encoding(utf8).
% главный модуль бота: ws-подключение к серверу, синхронизация kb, цикл llm/mcp и запуск a*
:- module(codoc_bot, [run_bot/0]).
:- set_prolog_flag(encoding, utf8).

:- use_module(library(http/json), [atom_json_dict/3]).
:- use_module(library(http/websocket)).
:- use_module(kb).
:- use_module(dcg).
:- use_module(llm, [llm_decide/4, wiki_detail/3]).
:- use_module(actions, [run_tools/4]).
:- use_module(library(time), [call_with_time_limit/2]).
:- use_module(mcp_client, [mcp_start/1, mcp_list_tools/2, mcp_call_tool/4, mcp_stop/1]).
:- use_module(planner, [plan_edits/3]).
:- thread_local pending_mention/2.

% точка входа бота: запускает mcp-server и держит ws-соединение с авто-реконнектом
run_bot :-
    (   getenv('WS_URL', Url), Url \== ''
    ->  true
    ;   Url = 'ws://localhost:8080/ws'
    ),
    setup_call_cleanup(
        require_success(mcp_start(MCP), "Не удалось запустить MCP-сервер."),
        (   require_success(mcp_list_tools(MCP, Tools), "Не удалось получить инструменты MCP."),
            reconnect_loop(Url, MCP, Tools)
        ),
        mcp_stop(MCP)
    ).

% бесконечный цикл переподключения к ws с паузой 3 с при обрыве сервера
reconnect_loop(Url, MCP, Tools) :-
    catch(
        setup_call_cleanup(
            http_open_websocket(Url, WS, []),
            once(bot_session(session(WS, MCP, Tools))),
            close(WS, [force(true)])
        ),
        error(Reason, Context),
        print_message(warning, error(Reason, Context))
    ),
    sleep(3),
    reconnect_loop(Url, MCP, Tools).

% инициализация одной ws-сессии: сброс локальной kb и отправка join с ролью bot
bot_session(Session) :-
    Session = session(WS, _, _),
    % после перезапуска сервера id сообщений могут повториться, поэтому чистим kb
    kb_reset,
    retractall(pending_mention(_, _)),
    send_json(WS, _{type:"join", user:"bot", role:"bot"}),
    writeln('Бот подключился к codoc как bot'),
    flush_output,
    listen_loop(Session).

% главный цикл чтения входящих ws-кадров от clojure-сервера
listen_loop(Session) :-
    retract(pending_mention(User, Query)), !,
    handle_mention(Session, User, Query),
    listen_loop(Session).
listen_loop(Session) :-
    Session = session(WS, _, _),
    ws_receive(WS, Frame, [format(json), value_string_as(string)]),
    (   Frame.opcode == close
    ->  (   get_dict(code, Frame, Code)
        ->  ws_send(WS, close(Code, Frame.data))
        ;   true
        )
    ;   handle_frame(Frame, Session),
        listen_loop(Session)
    ).

% разбор типа ws-фрейма: ping -> pong, text -> событие сервера
handle_frame(Frame, Session) :-
    (   Frame.opcode == ping
    ->  % swi-prolog обычно отвечает на ping внутри ws_receive/3, но страхуемся явно
        Session = session(WS, _, _),
        ws_send(WS, pong(Frame.data))
    ;   Frame.opcode == text, is_dict(Frame.data)
    ->  handle_event(Frame.data, Session)
    ;   true
    ).

% синхронизирует базу фактов на state_sync и ловит @bot в chat_event
handle_event(Event, _) :-
    (   _{type:"state_sync", version:Version, blocks:Blocks} :< Event,
        integer(Version), is_list(Blocks),
        maplist(json_block, Blocks, Terms)
    ->  kb_sync(Version, Terms)
    ;   _{type:"chat_event", message:Message} :< Event,
        chat_fields(Message, Id, User, Role, Text)
    ->  kb_add_chat(Id, User, Role, Text),
        % игнорируем собственные сообщения бота, чтобы исключить бесконечный цикл @bot
        (   Role \== "bot", parse_bot_mention(Text, Query)
        ->  assertz(pending_mention(User, Query))
        ;   true
        )
    ;   _{type:"error", message:Message} :< Event, string(Message)
    ->  format(user_error, 'Сервер codoc: ~s~n', [Message])
    ;   true
    ).

% конвертация json-блока и сообщения чата в пролог-термы для kb.pl
json_block(Dict, block(Id, Kind, Text)) :-
    is_dict(Dict),
    _{id:Id, kind:KindName, text:Text} :< Dict,
    integer(Id), Id > 0,
    block_kind(KindName, Kind),
    string(Text).

block_kind("heading", heading).
block_kind("paragraph", paragraph).

chat_fields(Dict, Id, User, Role, Text) :-
    is_dict(Dict),
    _{id:Id, user:User, role:Role, text:Text} :< Dict,
    integer(Id), Id > 0,
    string(User), memberchk(Role, ["human", "bot"]), string(Text).

% форматирует терм идиомы через dcg и отправляет на сервер
send_idiom(WS, Term) :-
    format_idiom(Term, Text),
    send_json(WS, _{type:"idiom", text:Text}).

% обновляет индикатор работы бота (thinking/editing/idle) в ui клиентов
send_bot_status(WS, Status, Detail) :-
    send_json(WS, _{type:"bot_status", status:Status, detail:Detail}).

% codoc распознаёт JSON по открывающей фигурной скобке в начале кадра.
send_json(WS, Message) :-
    atom_json_dict(Json, Message, [width(0)]),
    ws_send(WS, string(Json)).

% новые упоминания ждут в очереди, пока сервер подтверждает текущую правку
wait_for(Session, Expected) :-
    catch(call_with_time_limit(10, receive_until(Session, Expected)),
          time_limit_exceeded, throw(error(codoc_bot("Сервер не подтвердил правку вовремя."), _))).

receive_until(Session, Expected) :-
    Session = session(WS, _, _),
    ws_receive(WS, Frame, [format(json), value_string_as(string)]),
    ( Frame.opcode == close -> throw(error(codoc_bot("Соединение закрыто."), _))
    ; Frame.opcode == text, _{type:"error", message:Message} :< Frame.data ->
        throw(error(codoc_bot(Message), _))
    ; handle_frame(Frame, Session),
      ( Frame.opcode == text, confirmed(Expected, Frame.data) -> true
      ; receive_until(Session, Expected)
      )
    ).

confirmed(ready, Event) :-
    _{type:"bot_status_event", status:"editing"} :< Event.
confirmed(change(Version, Text), Event) :-
    _{type:"state_sync", version:Next} :< Event, Next > Version,
    require_success((Next =:= Version + 1, _{user:"bot", idiom:Text} :< Event.last_change),
                    "Документ изменился во время правки. Остановил план.").

% шлём следующую идиому только после подтверждения предыдущей
execute_plan(Session, [Term|Rest]) :-
    Session = session(WS, _, _),
    kb_get_version(Version),
    % до своего статуса получим все изменения, накопившиеся за время ожидания
    send_bot_status(WS, "editing", "Применяю A*-план правок..."),
    wait_for(Session, ready),
    require_success(kb_get_version(Version), "Документ уже изменился. Повтори просьбу."),
    format_idiom(Term, Text),
    send_json(WS, _{type:"idiom", text:Text}),
    wait_for(Session, change(Version, Text)),
    (Rest == [] -> true ; sleep(0.35), execute_plan(Session, Rest)).

% обработка тега @bot с гарантированным сбросом статуса в idle при любой ошибке
handle_mention(Session, _User, Query) :-
    Session = session(WS, _, _),
    setup_call_cleanup(
        send_bot_status(WS, "thinking", "Анализирую запрос..."),
        catch(
            require_success(answer_mention(Session, Query), "Не удалось выполнить запрос."),
            error(Reason, Context),
            report_error(WS, error(Reason, Context))
        ),
        send_bot_status(WS, "idle", "")
    ).

% сквозной пайплайн: чтение kb -> llm/mcp -> a*-план -> отправка идиом и ответ в чат
answer_mention(Session, Query) :-
    Session = session(WS, _, Tools),
    kb_get_blocks(Blocks),
    require_success(llm_decide(Query, Blocks, Tools, Decision), "Не удалось получить ответ от модели."),
    ( Decision = tools(Steps) ->
        findall(Kind-Text, member(block(_, Kind, Text), Blocks), Pairs),
        require_success(run_tools(call_mcp(Session, Blocks), Pairs, Steps, Response),
                        "Не удалось проверить ответ MCP.")
    ; Response = Decision
    ),
    Response = respond(Reply, Target),
    ( Target == none -> Message = Reply
    ; require_success(
          (number_blocks(Target, 1, TargetBlocks), plan_edits(Blocks, TargetBlocks, Plan)),
          "Не удалось построить план правок."
      ),
      ( Plan == [] -> Message = "Документ уже в таком состоянии."
      ; execute_plan(Session, Plan),
        require_success(kb_get_blocks(TargetBlocks), "Итоговый документ отличается от плана."),
        Message = Reply
      )
    ),
    send_idiom(WS, say(Message)).

call_mcp(session(WS, MCP, _), Blocks, Name, Args, Result) :-
    format(string(Detail), 'Вызываю MCP: ~w', [Name]),
    send_bot_status(WS, "thinking", Detail),
    tool_arguments(Name, Args, Blocks, ToolArgs),
    require_success(mcp_call_tool(MCP, Name, ToolArgs, Text),
                    "Инструмент MCP не смог обработать запрос."),
    atom_json_dict(Text, Data, []), is_dict(Data),
    ( Name == wiki_lookup, get_dict(focus, Args, Query) ->
        wiki_detail(Query, Data, Result)
    ; Result = Data
    ).

% для doc_stats и check_structure сами подставляем блоки из kb.pl, чтобы модель их не копировала
tool_arguments(Name, Args, Blocks, ToolArgs) :-
    (   memberchk(Name, [doc_stats, check_structure])
    ->  maplist(block_json, Blocks, JsonBlocks),
        put_dict(blocks, Args, JsonBlocks, ToolArgs)
    ;   Name == wiki_lookup
    ->  ToolArgs = args{query:Args.query}
    ;   ToolArgs = Args
    ).

block_json(block(_, Kind, Text), _{kind:Kind, text:Text}).

% пронумеровывает целевые пары Kind-Text с 1 перед передачей в a*-планировщик
number_blocks([], _, []).
number_blocks([Kind-Text|Rest], Id, [block(Id, Kind, Text)|Blocks]) :-
    block_kind(_, Kind),
    string(Text),
    NextId is Id + 1,
    number_blocks(Rest, NextId, Blocks).

% переводит провал цели в понятную ошибку для отправки в чат
require_success(Goal, Message) :-
    (once(Goal) -> true ; throw(error(codoc_bot(Message), _))).

report_error(WS, error(codoc_bot(Message), _)) :-
    !,
    send_idiom(WS, say(Message)).
report_error(WS, Error) :-
    print_message(warning, Error),
    send_idiom(WS, say("Не удалось обработать запрос. Попробуйте ещё раз.")).
