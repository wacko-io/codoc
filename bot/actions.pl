% проверка намерений модели и обработка результатов mcp
:- module(actions, [checked_plan/4, run_tools/4, wiki_title/2, matching_paragraph/4]).
:- use_module(library(pcre)).
:- use_module(library(snowball), [snowball/3]).
:- meta_predicate run_tools(3, +, +, -).

% проверяем весь план до первого вызова mcp
checked_plan(Query, Tools, Answer, Plan) :-
    Answer = _{steps:Steps},
    is_list(Steps), length(Steps, Count), between(1, 3, Count),
    maplist(step(Query), Steps, Actions),
    list_to_set(Actions, Unique),
    ( Unique = [Single], memberchk(Single, [chat, edit, clarify]) -> Plan = Single
    ; maplist(available(Tools), Unique, Names),
      sort(Names, Distinct), same_length(Names, Distinct),
      partition(read_only, Unique, Reads, Writes),
      valid_writes(Writes, Reads),
      append(Reads, Writes, Ordered),
      Plan = tools(Ordered)
    ).

available(Tools, tool(Name, _, _), Name) :-
    atom_string(Name, Text), member(Tool, Tools), get_dict(name, Tool, Text), !.

read_only(tool(_, _, show)).

% одна запись в конце, вместе с проверкой дубля укладываемся в три вызова
valid_writes([], _).
valid_writes([tool(_, _, Mode)], Reads) :-
    ( Mode == save -> length(Reads, N), N < 2 ; true ).

% параметры для mcp собираем сами, лишние поля модели к инструменту не попадают
step(Query, Step, Action) :-
    Step = _{action:Kind, mode:Mode, subject:Raw, text:Text},
    maplist(string, [Kind, Mode, Raw, Text]),
    split_string(Raw, "", " \t\r\n", [Subject]),
    memberchk(Mode, ["show","append","replace"]),
    intent(Kind, Mode, Subject, Text, Query, Action).

intent("chat", "show", _, _, _, chat).
intent("edit", _, _, _, _, edit).
intent("clarify", _, _, _, _, clarify).
intent("stats", "show", _, _, _, tool(doc_stats, args{}, show)).
intent("structure", "show", _, _, _, tool(check_structure, args{}, show)).
intent(Action, Mode, Raw, _, Query, tool(wiki_lookup, Args, Use)) :-
    memberchk(Action, ["wiki", "wiki_detail"]),
    memberchk(Mode-Use, ["show"-show, "append"-append]),
    article_subject(Query, Raw, Title),
    wiki_title(Query, Title, fragment),
    ( Action == "wiki_detail" -> Args = args{query:Title, focus:Query}
    ; Args = args{query:Title}
    ).
intent("template", Mode, Name, _, _, tool(get_template, args{name:Name}, Use)) :-
    memberchk(Name, ["report","notes","plan","readme"]),
    atom_string(Use, Mode).
intent("list_notes", "show", _, _, _, tool(notes_store, args{op:"list"}, show)).
intent("search_notes", "show", Term, _, Query, tool(notes_store, args{op:"search", query:Term}, show)) :-
    search_term(Query, Term).
intent("add_note", "show", Title, Body, Query, tool(notes_store, args{op:"add", title:Title, body:Body}, save)) :-
    Title \== "", normalize_space(string(Clean), Body), Clean \== "",
    % название и текст должны быть двумя отдельными фрагментами просьбы
    sub_string(Query, I, A, _, Title), sub_string(Query, J, B, _, Body),
    ( I + A =< J ; J + B =< I ), !.

% не принимаем пустые значения, весь запрос и придуманные моделью данные
search_term(Query, Term) :-
    valid_term(Term),
    string_lower(Query, Lower), string_lower(Term, Part),
    Lower \== Part, once(sub_string(Lower, _, _, _, Part)).

valid_term(Term) :-
    string_length(Term, N), between(1, 255, N),
    \+ re_match("[{}\\[\\]\\r\\n]", Term).

% Модель иногда дописывает пояснения в скобках. Явные уточнения пользователя сохраняем.
article_subject(Query, Raw, Title) :-
    ( \+ sub_string(Query, _, _, _, "("),
      re_matchsub("^([^()]+?)\\s*\\(.*\\)$", Raw, Match, []) ->
        Title = Match.1
    ; Title = Raw
    ).

% Википедии нужен именительный падеж. Сверяем основы соседних слов только для статей.
wiki_title(Source, Title) :-
    wiki_title(Source, Title, full_or_fragment).

wiki_title(Source, Title, Scope) :-
    valid_term(Title),
    stems(Source, Words), stems(Title, Wanted), Wanted = [_|_],
    ( Scope == fragment -> Words \== Wanted ; true ),
    once((append(_, Tail, Words), append(Wanted, _, Tail))).

stems(Text, Stems) :-
    string_lower(Text, Lower),
    Separators = " \t\r\n,!?«»\"():;.",
    split_string(Lower, Separators, Separators, Words),
    maplist(snowball(russian), Words, Stems).

% Уникальное совпадение по словам запроса, кроме названия самой статьи.
matching_paragraph(Query, Title, Paragraphs, Match) :-
    stems(Query, Words), stems(Title, Topic),
    subtract(Words, Topic, Rest),
    include(long_stem, Rest, Terms), Terms = [_|_],
    include(mentions(Terms), Paragraphs, [Match]).

long_stem(Stem) :- atom_length(Stem, N), N >= 4.

mentions(Terms, Paragraph) :-
    stems(Paragraph, Words),
    once((member(Term, Terms), memberchk(Term, Words))).

% каждый шаг выполняется один раз
run_tools(Call, Pairs, Steps, respond(Reply, Target)) :-
    maplist(run_tool(Call, Pairs), Steps, Replies, Targets),
    atomics_to_string(Replies, "\n", Reply),
    last(Targets, Target).

run_tool(Call, _, tool(notes_store, Args, save), Reply, none) :-
    !,
    once(call(Call, notes_store, args{op:"search",query:Args.title}, Found)),
    notes(Found, Existing),
    ( member(Note, Existing), same_note(Args, Note) ->
        Reply = "Такая заметка уже есть."
    ; once(call(Call, notes_store, Args, Saved)),
      notes(Saved, All), last(All, Added), same_note(Args, Added) ->
        format(string(Reply), "Сохранил заметку «~s».", [Args.title])
    ; Reply = "Не удалось подтвердить сохранение заметки."
    ).
run_tool(Call, Pairs, tool(Name, Args, Mode), Reply, Target) :-
    once(call(Call, Name, Args, Result)),
    result(Name, Args, Result, Mode, Pairs, Reply, Target).

same_note(Args, Note) :- Args.title == Note.title, Args.body == Note.body.
notes(Result, Notes) :- _{ok:true, notes:Notes} :< Result, is_list(Notes).

result(doc_stats, _, Data, show, _, Reply, none) :-
    format(string(Reply), "Блоков: ~d, заголовков: ~d, абзацев: ~d, слов: ~d, символов: ~d. Время чтения: ~w мин.",
           [Data.totalBlocks, Data.headings, Data.paragraphs, Data.words, Data.chars, Data.readingTimeMin]).
result(check_structure, _, Data, show, _, Reply, none) :-
    ( Data.issues == [], Data.ok == true -> Reply = "Замечаний нет."
    ; Data.issues = [_|_], maplist(issue_text, Data.issues, Messages),
      atomics_to_string(Messages, "\n", Reply)
    ).
result(notes_store, _, Data, show, _, Reply, none) :-
    notes(Data, Notes),
    ( Notes == [] -> Reply = "Заметок не найдено."
    ; maplist(note_text, Notes, Lines), atomics_to_string(Lines, "\n", Reply)
    ).
result(get_template, Args, Data, Mode, Pairs, Reply, Target) :-
    Data.name == Args.name, Data.blocks = [_|_],
    maplist(template_block, Data.blocks, Template),
    ( Mode == show ->
        pairs_values(Template, Lines), atomics_to_string(Lines, "\n", Reply), Target = none
    ; ( Mode == replace -> Pairs == Template ; append(_, Template, Pairs) ) ->
        Target = none, Reply = "Шаблон уже в документе."
    ; Mode == replace -> Target = Template, Reply = "Применил шаблон."
    ; append(Pairs, Template, Target), Reply = "Добавил шаблон."
    ).
result(wiki_lookup, Args, Data, Mode, Pairs, Reply, Target) :-
    ( _{ok:false, reason:Reason} :< Data ->
        format(string(Reply), "~s. Запрос «~s».", [Reason, Args.query]), Target = none
    ; _{ok:true, title:Title, extract:Extract, url:URL} :< Data,
      maplist(string, [Title, Extract, URL]), Title \== "", URL \== "",
      normalize_space(string(Text), Extract),
      ( Text == "" ->
          format(string(Reply), "~s. Краткого описания нет.\n~s", [Title, URL]), Target = none
      ; ( get_dict(focus, Args, _) -> Summary = Text ; short_extract(Text, Summary) ),
        format(string(Info), "~s\n~s", [Summary, URL]),
        ( Mode == show -> Reply = Info, Target = none
        ; memberchk(paragraph-Summary, Pairs) ->
            string_concat("Такой абзац уже есть в документе.\n", Info, Reply), Target = none
        ; append(Pairs, [paragraph-Summary], Target),
          string_concat("Добавил абзац в документ.\n", Info, Reply)
        )
      )
    ).

issue_text(Issue, Line) :-
    format(string(Line), "Блок #~d: ~s", [Issue.blockIndex, Issue.message]).

note_text(Note, Line) :-
    format(string(Line), "~s — ~s", [Note.title, Note.body]).

template_block(Block, Kind-Text) :-
    _{kind:Name, text:Text} :< Block,
    memberchk(Name, ["heading","paragraph"]), atom_string(Kind, Name), string(Text).

% берём начало самой статьи, не генерируем справку по памяти модели
short_extract(Text, Summary) :-
    ( string_length(Text, N), N =< 400 -> Summary = Text
    ; re_matchsub("^(.{1,399}[.!?]) ", Text, Match, []) -> Summary = Match.1
    ; sub_string(Text, 0, 399, _, Start), string_concat(Start, "…", Summary)
    ).
