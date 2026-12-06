:- module(mcp_client, [mcp_start/1, mcp_list_tools/2, mcp_call_tool/4, mcp_stop/1]).
:- use_module(library(process)).
:- use_module(library(http/json)).
:- use_module(library(readutil)).
:- use_module(library(gensym)).

server_script(Script) :-
    ( getenv('MCP_SERVER_PATH', Path), Path \== '' -> Script = Path
    ; source_file(mcp_client:mcp_start(_), File),
      file_directory_name(File, Dir),
      directory_file_path(Dir, '../mcp-server/dist/index.js', Script)
    ).

mcp_start(Handle) :-
    server_script(Script),
    process_create(path(node), [Script],
                   [stdin(pipe(In)), stdout(pipe(Out)), stderr(std), process(Pid)]),
    Handle = mcp(In, Out, Pid),
    setup_call_catcher_cleanup(true, once(initialize(Handle)), Reason,
                               (Reason == exit -> true ; mcp_stop(Handle))).

initialize(Handle) :-
    Handle = mcp(In, Out, _),
    set_stream(In, encoding(utf8)),
    set_stream(Out, encoding(utf8)),
    ( current_prolog_flag(windows, true) -> true ; set_stream(Out, timeout(60)) ),
    Params = _{protocolVersion:"2024-11-05", capabilities:_{},
               clientInfo:_{name:"codoc-bot", version:"1.0.0"}},
    request(Handle, initialize, Params, Result),
    Result.protocolVersion == "2024-11-05",
    send(In, _{jsonrpc:"2.0", method:"notifications/initialized"}).

send(In, Message) :-
    json_write_dict(In, Message, [width(0)]),
    nl(In), flush_output(In).

request(Handle, Method, Params, Result) :-
    catch(exchange(Handle, Method, Params, Result), Error,
          (print_message(error, Error), fail)).

exchange(mcp(In, Out, _), Method, Params, Result) :-
    gensym(mcp_request_, Id),
    send(In, _{jsonrpc:"2.0", id:Id, method:Method, params:Params}),
    read_line_to_string(Out, Line),
    Line \== end_of_file,
    atom_json_dict(Line, Reply, []),
    atom_string(Id, Expected),
    Reply.jsonrpc == "2.0", Reply.id == Expected,
    ( get_dict(error, Reply, Error) ->
        format(user_error, 'MCP ~w: ~w~n', [Method, Error.message]), fail
    ; get_dict(result, Reply, Result)
    ).

mcp_list_tools(Handle, Tools) :-
    request(Handle, 'tools/list', _{}, Result),
    Tools = Result.tools.

mcp_call_tool(Handle, Name, Args, Text) :-
    request(Handle, 'tools/call', _{name:Name, arguments:Args}, Result),
    Result.content = [Item|_], Item.type == "text", Text = Item.text.

mcp_stop(mcp(In, Out, Pid)) :-
    close(In, [force(true)]),
    close(Out, [force(true)]),
    process_wait(Pid, Status, [timeout(0)]),
    ( Status == timeout -> process_kill(Pid, term), process_wait(Pid, _)
    ; true
    ).
