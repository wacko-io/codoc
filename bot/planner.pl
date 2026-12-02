:- module(planner, [plan_edits/3]).
:- use_module(library(assoc)).
:- use_module(library(heaps)).

plan_edits(Current, Target, Commands) :-
    maplist(block_pair, Current, Start),
    maplist(block_pair, Target, Goal),
    empty_heap(Empty), h(Start, Goal, H),
    add_to_heap(Empty, H-H, node(Start, 0, []), Open),
    empty_assoc(None), put_assoc(Start, None, 0, Costs),
    search(Open, Costs, Goal, 2000, Start, Commands).

block_pair(block(_, Kind, Text), Kind-Text).

search(Open, Costs, Goal, Remaining, Start, Plan) :-
    get_from_heap(Open, _, node(State, G, Path), Rest),
    ( State == Goal -> reverse(Path, Plan)
    ; Remaining =:= 0 -> fallback_plan(Start, Goal, Plan)
    ; get_assoc(State, Costs, Best), G > Best ->
        search(Rest, Costs, Goal, Remaining, Start, Plan)
    ; findall(Command-Next, step(State, Goal, Command, Next), Moves),
      G1 is G + 1,
      foldl(enqueue(Goal, G1, Path), Moves, Rest-Costs, Queue-Updated),
      Left is Remaining - 1,
      search(Queue, Updated, Goal, Left, Start, Plan)
    ).

enqueue(Goal, G, Path, Command-State, Open-Costs, Queue-Updated) :-
    ( get_assoc(State, Costs, Best), Best =< G ->
        Queue = Open, Updated = Costs
    ; put_assoc(State, Costs, G, Updated),
      h(State, Goal, H), F is G + H,
      add_to_heap(Open, F-H, node(State, G, [Command|Path]), Queue)
    ).

h(State, Goal, H) :-
    mismatches(State, Goal, Positions),
    msort(State, Sorted), msort(Goal, Target),
    unmatched(Sorted, Target, Extra, Missing),
    H is min(Positions, min(Extra, Missing) + abs(Extra - Missing)).

mismatches([], Ys, N) :- !, length(Ys, N).
mismatches(Xs, [], N) :- !, length(Xs, N).
mismatches([X|Xs], [Y|Ys], N) :-
    mismatches(Xs, Ys, Tail),
    ( X == Y -> N = Tail ; N is Tail + 1 ).

unmatched([], Ys, 0, M) :- !, length(Ys, M).
unmatched(Xs, [], N, 0) :- !, length(Xs, N).
unmatched([X|Xs], [Y|Ys], N, M) :-
    ( X == Y -> unmatched(Xs, Ys, N, M)
    ; X @< Y -> unmatched(Xs, [Y|Ys], Rest, M), N is Rest + 1
    ; unmatched([X|Xs], Ys, N, Rest), M is Rest + 1
    ).

step(State, Goal, Command, Next) :-
    first_difference(State, Goal, 1, I, Prefix, Current, Target),
    change(Current, Target, I, Command, Tail),
    append(Prefix, Tail, Next).

first_difference([X|Xs], [X|Ys], N, I, [X|Prefix], Current, Target) :-
    !, N1 is N + 1, first_difference(Xs, Ys, N1, I, Prefix, Current, Target).
first_difference(Xs, Ys, I, I, [], Xs, Ys).

change([Kind-Old|Xs], [_-Text|_], I, edit(I, Text), [Kind-Text|Xs]) :-
    Old \== Text.
change([Old-Text|Xs], [Kind-Text|_], I, set_kind(I, Kind), [Kind-Text|Xs]) :-
    Old \== Kind.
change(Current, [Wanted|_], I, move(From, I), [Wanted|Rest]) :-
    nth0(Offset, Current, Wanted, Rest), Offset > 0, From is I + Offset.
change([Block|Xs], Target, I, move(I, To), Next) :-
    nth0(Offset, Target, Block), Offset > 0,
    nth0(Offset, Next, Block, Xs), To is I + Offset.
change([Block|Xs], Target, I, delete(I), Xs) :-
    surplus(Block, [Block|Xs], Target).
change(Current, [Kind-Text|Ys], I, Command, [Kind-Text|Current]) :-
    surplus(Kind-Text, [Kind-Text|Ys], Current),
    ( Current == [] -> Command = add(Kind, Text)
    ; After is I - 1, Command = insert_after(After, Kind, Text)
    ).

surplus(Block, A, B) :-
    include(==(Block), A, InA), include(==(Block), B, InB),
    length(InA, N), length(InB, M), N > M.

fallback_plan(State, Goal, Plan) :-
    ( State == Goal -> Plan = []
    ; once(step(State, Goal, Command, Next)),
      Plan = [Command|Rest], fallback_plan(Next, Goal, Rest)
    ).
