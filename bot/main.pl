:- encoding(utf8).
:- module(codoc_bot, [run_bot/0]).
:- set_prolog_flag(encoding, utf8).

:- use_module(library(http/json), [atom_json_dict/3]).
:- use_module(library(http/websocket)).
:- use_module(kb).
:- use_module(dcg).
:- use_module(llm, [llm_decide/5]).
:- use_module(mcp_client, [mcp_start/1, mcp_list_tools/2, mcp_call_tool/4, mcp_stop/1]).
:- use_module(planner, [plan_edits/3]).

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

bot_session(Session) :-
    Session = session(WS, _, _),
    % После перезапуска сервера идентификаторы сообщений могут повториться.
    kb_reset,
    send_json(WS, _{type:"join", user:"bot", role:"bot"}),
    writeln('Бот подключился к CoDoc как bot'),
    flush_output,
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

handle_frame(Frame, Session) :-
    (   Frame.opcode == ping
    ->  % SWI-Prolog обычно отвечает на ping ещё внутри ws_receive/3.
        Session = session(WS, _, _),
        ws_send(WS, pong(Frame.data))
    ;   Frame.opcode == text, is_dict(Frame.data)
    ->  handle_event(Frame.data, Session)
    ;   true
    ).

handle_event(Event, Session) :-
    (   _{type:"state_sync", version:Version, blocks:Blocks} :< Event,
        integer(Version), is_list(Blocks),
        maplist(json_block, Blocks, Terms)
    ->  kb_sync(Version, Terms)
    ;   _{type:"chat_event", message:Message} :< Event,
        chat_fields(Message, Id, User, Role, Text)
    ->  kb_add_chat(Id, User, Role, Text),
        (   Role \== "bot", parse_bot_mention(Text, Query)
        ->  handle_mention(Session, User, Query)
        ;   true
        )
    ;   _{type:"error", message:Message} :< Event, string(Message)
    ->  format(user_error, 'Сервер CoDoc: ~s~n', [Message])
    ;   true
    ).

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

send_idiom(WS, Term) :-
    format_idiom(Term, Text),
    send_json(WS, _{type:"idiom", text:Text}).

send_bot_status(WS, Status, Detail) :-
    send_json(WS, _{type:"bot_status", status:Status, detail:Detail}).

% CoDoc распознаёт JSON по открывающей фигурной скобке в начале кадра.
send_json(WS, Message) :-
    atom_json_dict(Json, Message, [width(0)]),
    ws_send(WS, string(Json)).

execute_plan(_, []).
execute_plan(WS, [Term|Rest]) :-
    send_idiom(WS, Term),
    (Rest == [] -> true ; sleep(0.35), execute_plan(WS, Rest)).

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

answer_mention(Session, Query) :-
    Session = session(WS, _, _),
    kb_get_blocks(Blocks),
    agent_loop(Session, Query, Blocks, [], 3, respond(Reply, Target)),
    (   Target == none
    ->  true
    ;   send_bot_status(WS, "editing", "Строю A*-план правок..."),
        require_success(
            (number_blocks(Target, 1, TargetBlocks), plan_edits(Blocks, TargetBlocks, Plan)),
            "Не удалось построить план правок."
        ),
        execute_plan(WS, Plan)
    ),
    send_idiom(WS, say(Reply)).

agent_loop(Session, Query, Blocks, History, StepsLeft, Response) :-
    Session = session(WS, MCP, Tools),
    require_success(llm_decide(Query, Blocks, Tools, History, Decision),
                    "Не удалось получить ответ от модели."),
    (   Decision = call_tool(Name, Args)
    ->  require_success(StepsLeft > 0, "Достигнут лимит из трёх вызовов MCP за запрос."),
        format(string(Detail), 'Вызываю MCP: ~w', [Name]),
        send_bot_status(WS, "thinking", Detail),
        tool_arguments(Name, Args, Blocks, ToolArgs),
        require_success(mcp_call_tool(MCP, Name, ToolArgs, Text),
                        "Инструмент MCP не смог обработать запрос."),
        atom_json_dict(Text, Result, []),
        atom_string(Name, ToolName),
        append(History, [tool_result(ToolName, Result)], NextHistory),
        Remaining is StepsLeft - 1,
        agent_loop(Session, Query, Blocks, NextHistory, Remaining, Response)
    ;   Response = Decision
    ).

tool_arguments(Name, Args, Blocks, ToolArgs) :-
    (   memberchk(Name, [doc_stats, check_structure])
    ->  maplist(block_json, Blocks, JsonBlocks),
        put_dict(blocks, Args, JsonBlocks, ToolArgs)
    ;   ToolArgs = Args
    ).

block_json(block(_, Kind, Text), _{kind:Kind, text:Text}).

number_blocks([], _, []).
number_blocks([Kind-Text|Rest], Id, [block(Id, Kind, Text)|Blocks]) :-
    block_kind(_, Kind),
    string(Text),
    NextId is Id + 1,
    number_blocks(Rest, NextId, Blocks).

require_success(Goal, Message) :-
    (once(Goal) -> true ; throw(error(codoc_bot(Message), _))).

report_error(WS, error(codoc_bot(Message), _)) :-
    !,
    send_idiom(WS, say(Message)).
report_error(WS, Error) :-
    print_message(warning, Error),
    send_idiom(WS, say("Не удалось обработать запрос. Попробуйте ещё раз.")).
