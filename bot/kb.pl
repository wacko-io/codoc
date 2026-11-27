:- module(kb, [kb_reset/0, kb_sync/2, kb_get_blocks/1, kb_get_version/1,
               kb_add_chat/4, kb_recent_chat/2]).

:- dynamic doc_block/3, doc_version/1, chat_msg/4.

kb_reset :-
    transaction((retractall(doc_block(_, _, _)),
                 retractall(doc_version(_)),
                 retractall(chat_msg(_, _, _, _)))).

kb_sync(Version, Blocks) :-
    transaction((retractall(doc_version(_)),
                 retractall(doc_block(_, _, _)),
                 assertz(doc_version(Version)),
                 maplist(store_block, Blocks))).

store_block(block(Index, Kind, Text)) :-
    assertz(doc_block(Index, Kind, Text)).

kb_get_blocks(Blocks) :-
    findall(block(I, K, T), doc_block(I, K, T), Unsorted),
    sort(1, @=<, Unsorted, Blocks).

kb_get_version(Version) :-
    (doc_version(Current) -> Version = Current ; Version = 0).

kb_add_chat(Id, User, Role, Text) :-
    with_mutex(kb_chat, transaction(add_message(Id, User, Role, Text))).

add_message(Id, User, Role, Text) :-
    (   chat_msg(Id, _, _, _)
    ->  true
    ;   assertz(chat_msg(Id, User, Role, Text)),
        aggregate_all(count, chat_msg(_, _, _, _), Count),
        (Count > 30 -> once(retract(chat_msg(_, _, _, _))) ; true)
    ).

kb_recent_chat(N, Messages) :-
    findall(chat_msg(I, U, R, T), chat_msg(I, U, R, T), All),
    length(All, Count),
    Skip is max(0, Count - max(0, N)),
    length(Older, Skip),
    append(Older, Messages, All).
