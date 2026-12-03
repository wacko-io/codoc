:- encoding(utf8).
:- module(codoc_bot, [run_bot/0]).
:- set_prolog_flag(encoding, utf8).

:- use_module(library(http/json), [atom_json_dict/3]).
:- use_module(library(http/websocket)).
:- use_module(kb).
:- use_module(dcg).

run_bot :-
    (   getenv('WS_URL', Url), Url \== ''
    ->  true
    ;   Url = 'ws://localhost:8080/ws'
    ),
    reconnect_loop(Url).

reconnect_loop(Url) :-
    catch(
        setup_call_cleanup(
            http_open_websocket(Url, WS, []),
            once(bot_session(WS)),
            close(WS, [force(true)])
        ),
        error(Reason, Context),
        print_message(warning, error(Reason, Context))
    ),
    sleep(3),
    reconnect_loop(Url).

bot_session(WS) :-
    % После перезапуска сервера идентификаторы сообщений могут повториться.
    kb_reset,
    send_json(WS, _{type:"join", user:"bot", role:"bot"}),
    writeln('Бот подключился к CoDoc как bot'),
    flush_output,
    listen_loop(WS).

listen_loop(WS) :-
    ws_receive(WS, Frame, [format(json), value_string_as(string)]),
    (   Frame.opcode == close
    ->  (   get_dict(code, Frame, Code)
        ->  ws_send(WS, close(Code, Frame.data))
        ;   true
        )
    ;   handle_frame(WS, Frame),
        listen_loop(WS)
    ).

handle_frame(WS, Frame) :-
    (   Frame.opcode == ping
    ->  % SWI-Prolog обычно отвечает на ping ещё внутри ws_receive/3.
        ws_send(WS, pong(Frame.data))
    ;   Frame.opcode == text, is_dict(Frame.data)
    ->  handle_event(WS, Frame.data)
    ;   true
    ).

handle_event(WS, Event) :-
    (   _{type:"state_sync", version:Version, blocks:Blocks} :< Event,
        integer(Version), is_list(Blocks),
        maplist(json_block, Blocks, Terms)
    ->  kb_sync(Version, Terms)
    ;   _{type:"chat_event", message:Message} :< Event,
        chat_fields(Message, Id, User, Role, Text)
    ->  kb_add_chat(Id, User, Role, Text),
        (   Role \== "bot", parse_bot_mention(Text, Query)
        ->  handle_mention(WS, User, Query)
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

handle_mention(WS, _User, Query) :-
    string_concat("Принял запрос: ", Query, Reply),
    send_idiom(WS, say(Reply)).
