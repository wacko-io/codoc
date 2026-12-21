:- encoding(utf8).
% автотесты бота на plunit: проверка dcg, базы фактов, оптимальности a* и mock-режима llm
:- set_prolog_flag(encoding, utf8).

:- use_module(library(plunit)).
:- use_module(dcg).
:- use_module(kb).
:- use_module(planner).
:- use_module(llm).
:- use_module(actions).
:- use_module(main, []).

% симулятор применения плана к списку пар Kind-Text для проверки корректности a*
apply_plan(State, [], State).
apply_plan(State, [Cmd|Rest], Final) :-
    apply_cmd(Cmd, State, Next),
    apply_plan(Next, Rest, Final).

apply_cmd(edit(I, NewText), State, Next) :-
    nth1(I, State, Kind-_, Rest),
    nth1(I, Next, Kind-NewText, Rest).
apply_cmd(set_kind(I, NewKind), State, Next) :-
    nth1(I, State, _-Text, Rest),
    nth1(I, Next, NewKind-Text, Rest).
apply_cmd(move(From, To), State, Next) :-
    nth1(From, State, Block, Without),
    nth1(To, Next, Block, Without).
apply_cmd(delete(I), State, Next) :-
    nth1(I, State, _, Next).
apply_cmd(add(Kind, Text), State, Next) :-
    append(State, [Kind-Text], Next).
apply_cmd(insert_after(After, Kind, Text), State, Next) :-
    Pos is After + 1,
    nth1(Pos, Next, Kind-Text, State).

blocks_to_pairs([], []).
blocks_to_pairs([block(_, Kind, Text)|Rest], [Kind-Text|Pairs]) :-
    blocks_to_pairs(Rest, Pairs).

% ---------------------------------------------------------------------------
% 1. Тесты DCG-грамматик (bot/dcg.pl)
% ---------------------------------------------------------------------------
:- begin_tests(dcg).

test(mention_latin_and_cyrillic_case_insensitive) :-
    parse_bot_mention("@bot посчитай статистику", Q1),
    Q1 == "посчитай статистику",
    parse_bot_mention("Привет, @БОТ: проверь структуру!", Q2),
    Q2 == "проверь структуру!",
    parse_bot_mention("Коллеги, @Bot, сделай план", Q3),
    Q3 == "сделай план".

test(mention_absent_or_inside_word, [fail]) :-
    parse_bot_mention("обычное сообщение без тега", _).

test(mention_email_not_matched, [fail]) :-
    parse_bot_mention("напиши на user@bot.ru завтра", _).

test(roundtrip_idioms_with_escapes) :-
    Commands = [
        show,
        undo,
        add(heading, "Введение"),
        add(paragraph, "Строка \"с кавычками\"\nи переносом \\ пути"),
        insert_after(0, heading, "Титул"),
        edit(2, "Обновлённый текст"),
        set_kind(2, heading),
        split(2, 7),
        move(3, 1),
        delete(4),
        say("Готово!\nСмотри блок \"1\"")
    ],
    forall(member(Cmd, Commands), (
        format_idiom(Cmd, Formatted),
        parse_idiom(Formatted, Parsed),
        assertion(Parsed == Cmd)
    )).

:- end_tests(dcg).

% ---------------------------------------------------------------------------
% 2. Тесты базы фактов в памяти (bot/kb.pl)
% ---------------------------------------------------------------------------
:- begin_tests(kb, [setup(kb_reset), cleanup(kb_reset)]).

test(initial_empty_version_zero) :-
    kb_get_version(V),
    kb_get_blocks(Blocks),
    assertion(V =:= 0),
    assertion(Blocks == []).

test(sync_sorts_blocks_by_index) :-
    kb_sync(5, [
        block(3, paragraph, "Третий"),
        block(1, heading, "Первый"),
        block(2, paragraph, "Второй")
    ]),
    kb_get_version(V),
    kb_get_blocks(Blocks),
    assertion(V =:= 5),
    assertion(Blocks == [
        block(1, heading, "Первый"),
        block(2, paragraph, "Второй"),
        block(3, paragraph, "Третий")
    ]).

test(chat_deduplicates_and_caps_at_30) :-
    forall(between(1, 35, I), (
        format(string(Text), "Сообщение ~w", [I]),
        kb_add_chat(I, "Матвеев", human, Text)
    )),
    % Повторный Id не должен создавать дубль или вытеснять записи.
    kb_add_chat(35, "Матвеев", human, "Дубль"),
    kb_recent_chat(50, All),
    length(All, Total),
    assertion(Total =:= 30),
    kb_recent_chat(2, LastTwo),
    assertion(LastTwo == [
        chat_msg(34, "Матвеев", human, "Сообщение 34"),
        chat_msg(35, "Матвеев", human, "Сообщение 35")
    ]).

:- end_tests(kb).

% ---------------------------------------------------------------------------
% 3. Тесты A*-планировщика в пространстве состояний (bot/planner.pl)
% ---------------------------------------------------------------------------
:- begin_tests(planner).

test(empty_plan_when_equal) :-
    Doc = [block(1, heading, "Введение"), block(2, paragraph, "Текст")],
    plan_edits(Doc, Doc, Plan),
    assertion(Plan == []).

test(single_step_retype_heading) :-
    Current = [block(1, paragraph, "Введение"), block(2, paragraph, "Текст")],
    Target  = [block(1, heading, "Введение"),   block(2, paragraph, "Текст")],
    plan_edits(Current, Target, Plan),
    assertion(Plan == [set_kind(1, heading)]).

test(optimal_swap_in_one_move_not_delete_insert) :-
    Current = [block(1, paragraph, "Первый"), block(2, paragraph, "Второй")],
    Target  = [block(1, paragraph, "Второй"), block(2, paragraph, "Первый")],
    plan_edits(Current, Target, Plan),
    length(Plan, Steps),
    assertion(Steps =:= 1),
    assertion((Plan == [move(2, 1)] ; Plan == [move(1, 2)])),
    blocks_to_pairs(Current, StartPairs),
    blocks_to_pairs(Target, TargetPairs),
    apply_plan(StartPairs, Plan, ResultPairs),
    assertion(ResultPairs == TargetPairs).

test(insert_delete_and_edit_converge_to_target) :-
    Current = [
        block(1, paragraph, "Заголовок"),
        block(2, paragraph, "Лишний блок"),
        block(3, paragraph, "Старый текст")
    ],
    Target = [
        block(1, heading, "Заголовок"),
        block(2, paragraph, "Новый текст"),
        block(3, paragraph, "Вывод")
    ],
    plan_edits(Current, Target, Plan),
    length(Plan, Steps),
    assertion(Steps =< 4),
    blocks_to_pairs(Current, StartPairs),
    blocks_to_pairs(Target, TargetPairs),
    apply_plan(StartPairs, Plan, ResultPairs),
    assertion(ResultPairs == TargetPairs).

test(retype_and_edit_same_block_converges) :-
    Current = [block(1, paragraph, "Черновик")],
    Target  = [block(1, heading, "Финальный заголовок")],
    plan_edits(Current, Target, Plan),
    length(Plan, Steps),
    assertion(Steps =:= 2),
    blocks_to_pairs(Current, StartPairs),
    blocks_to_pairs(Target, TargetPairs),
    apply_plan(StartPairs, Plan, ResultPairs),
    assertion(ResultPairs == TargetPairs).

:- end_tests(planner).

% ---------------------------------------------------------------------------
% 4. Тесты mock-режима LLM (bot/llm.pl)
% ---------------------------------------------------------------------------
:- begin_tests(llm_mock, [setup(setenv('LLM_MODE', 'mock'))]).

test(stats_triggers_doc_stats) :-
    Blocks = [block(1, heading, "Тема"), block(2, paragraph, "Два слова")],
    once(llm_decide("посчитай статистику", Blocks, [], Decision)),
    assertion(Decision == tools([tool(doc_stats, args{}, show)])).

test(structure_triggers_check_structure) :-
    once(llm_decide("проверь структуру", [], [], Decision)),
    assertion(Decision == tools([tool(check_structure, args{}, show)])).

test(template_triggers_get_template) :-
    once(llm_decide("создай шаблон отчёта", [], [], Decision)),
    assertion(Decision == tools([tool(get_template, args{name:"report"}, append)])).

test(mock_edit_uses_idiom) :-
    Blocks = [block(1, heading, "Введение")],
    once(llm_decide("добавить абзац \"Заключение\"", Blocks, [], Decision)),
    assertion(Decision == respond("Добавил блок.", [
        heading-"Введение",
        paragraph-"Заключение"
    ])).

test(free_search_does_not_edit) :-
    once(llm_decide("чекни в вики Clojure", [], [], respond(_, none))).

:- end_tests(llm_mock).

% проверяем план и ответы без сети, подставляя данные вместо модели и mcp
:- begin_tests(actions).

plan(Query, Steps, Plan) :-
    findall(_{name:Name}, member(Name, ["doc_stats","check_structure","get_template","notes_store","wiki_lookup"]), Tools),
    once(checked_plan(Query, Tools, _{steps:Steps}, Plan)).

sample(wiki_lookup, args{query:"Clojure"}, _{ok:true, title:"Clojure", extract:"Clojure — диалект Лиспа.", url:"https://ru.wikipedia.org/wiki/Clojure"}).
sample(doc_stats, args{}, _{totalBlocks:2, headings:1, paragraphs:1, words:3, chars:12, readingTimeMin:0.02}).
sample(check_structure, args{}, _{ok:false, issues:[_{blockIndex:2, message:"Блок пуст"}]}).
sample(get_template, args{name:"report"}, _{name:"report", blocks:[_{kind:"heading", text:"Отчёт"}]}).

test(wiki_chat_only) :-
    Step = _{action:"wiki", mode:"show", subject:"Clojure", text:""},
    plan("посмотри в Википедии, что такое Clojure", [Step], tools(Steps)),
    run_tools(sample, [heading-"Статистика"], Steps, Response),
    assertion(Response == respond("Clojure — диалект Лиспа.\nhttps://ru.wikipedia.org/wiki/Clojure", none)).

test(wiki_appends_once_from_result) :-
    Step = _{action:"wiki", mode:"append", subject:"Clojure", text:"Выдуманный текст"},
    plan("Найди Clojure и добавь абзац", [Step,Step], tools(Steps)),
    assertion(Steps == [tool(wiki_lookup, args{query:"Clojure"}, append)]),
    run_tools(sample, [heading-"Старый"], Steps, respond(Added, Target)),
    assertion(sub_string(Added, 0, _, _, "Добавил абзац")),
    assertion(Target == [heading-"Старый", paragraph-"Clojure — диалект Лиспа."]),
    run_tools(sample, Target, Steps, respond(Repeated, none)),
    assertion(sub_string(Repeated, _, _, _, "уже есть")).

fixed(Result, _, _, Result).

test(wiki_failure_never_edits, [forall(member(Result, [
    _{ok:false, reason:"Статья не найдена"}, _{ok:false, reason:"Нет сети"},
    _{ok:true, title:"X", url:"https://ru.wikipedia.org/wiki/X", extract:" "}
]))]) :-
    run_tools(fixed(Result), [], [tool(wiki_lookup, args{query:"X"}, append)], respond(Reply, none)),
    assertion(Reply \== "").

test(invalid_wiki_result, [fail]) :-
    Result = _{ok:true, title:"X", extract:null, url:"https://ru.wikipedia.org/wiki/X"},
    run_tools(fixed(Result), [], [tool(wiki_lookup, args{query:"X"}, append)], _).

test(wiki_title_must_come_from_subject) :-
    assertion(llm:title_fragment("что такое Clojure", _{title:"Clojure"}, "Clojure")),
    assertion(\+ llm:title_fragment("что такое Clojure", _{title:"Lisp"}, _)).

test(analytics_combined_without_repeats) :-
    Stats = _{action:"stats", mode:"show", subject:"", text:""},
    Check = _{action:"structure", mode:"show", subject:"", text:""},
    plan("структура и объём", [Stats,Check,Stats], tools(Steps)),
    assertion(Steps == [tool(doc_stats, args{}, show), tool(check_structure, args{}, show)]),
    run_tools(sample, [], Steps, respond(Reply, none)),
    assertion(sub_string(Reply, _, _, _, "слов: 3")),
    assertion(sub_string(Reply, _, _, _, "Блок #2: Блок пуст")).

test(template_preview_and_application) :-
    Step = _{action:"template", mode:"show", subject:"report", text:""},
    plan("образец отчёта", [Step], tools(Preview)),
    run_tools(sample, [], Preview, respond("Отчёт", none)),
    plan("замени документ шаблоном отчёта", [Step.put(mode,"replace")], tools(Apply)),
    run_tools(sample, [], Apply, respond(_, [heading-"Отчёт"])),
    plan("создай шаблон отчёта", [Step.put(mode,"append")], tools(Append)),
    run_tools(sample, [heading-"План",heading-"Отчёт"], Append, respond(_, none)).

test(list_and_search_notes) :-
    Step = _{action:"list_notes", mode:"show", subject:"", text:""},
    plan("мои заметки", [Step], tools([tool(notes_store, args{op:"list"}, show)])),
    plan("в заметках про A*", [Step.put(_{action:"search_notes",subject:"A*"})], tools(Search)),
    assertion(Search == [tool(notes_store, args{op:"search", query:"A*"}, show)]),
    run_tools(fixed(_{ok:true, notes:[]}), [], Search, respond("Заметок не найдено.", none)).

stored_note(notes_store, args{op:"search",query:"Тема"}, _{ok:true, notes:[_{title:"Тема", body:"Данные"}]}).
new_note(notes_store, args{op:"search",query:"Тема"}, _{ok:true, notes:[]}).
new_note(notes_store, args{op:"add",title:"Тема",body:"Данные"}, _{ok:true, notes:[_{title:"Тема",body:"Данные"}]}).

test(add_note_checks_before_and_after_write) :-
    Step = _{action:"add_note", mode:"show", subject:" Тема ", text:"Данные"},
    plan("Заметка «Тема» с текстом «Данные»", [Step,Step], tools(Steps)),
    run_tools(new_note, [], Steps, respond("Сохранил заметку «Тема».", none)),
    run_tools(stored_note, [], Steps, respond("Такая заметка уже есть.", none)),
    run_tools(fixed(_{ok:true,notes:[]}), [], Steps, respond("Не удалось подтвердить сохранение заметки.", none)).

test(bad_action_or_parameters, [forall(member(Step, [
    _{action:"delete", mode:"show", subject:"", text:""},
    _{action:"wiki", mode:"show", subject:"", text:""},
    _{action:"wiki", mode:"show", subject:"Найди Clojure", text:""},
    _{action:"wiki", mode:"show", subject:[_{kind:"paragraph",text:"X"}], text:""},
    _{action:"wiki", mode:"replace", subject:"Clojure", text:""},
    _{action:"template", mode:"replace", subject:"unknown", text:""},
    _{action:"add_note", mode:"show", subject:"Clojure", text:"выдумано"},
    _{action:"add_note", mode:"show", subject:"Clojure", text:"Clojure"},
    _{action:"stats", mode:"show", subject:"", text:"", blocks:[]},
    _{action:"search_notes", mode:"show", subject:" ", text:""}
]))]) :-
    assertion(\+ plan("Найди Clojure", [Step], _)).

test(missing_tool_and_over_budget) :-
    A = _{action:"stats", mode:"show", subject:"", text:""},
    B = A.put(action, "structure"),
    C = _{action:"add_note", mode:"show", subject:"Тема", text:"Срок"},
    assertion(\+ checked_plan("Статистика", [], _{steps:[A]}, _)),
    assertion(\+ plan("Тема и Срок", [A,B,C], _)),
    assertion(\+ plan("Тема и Срок", [A,B,A,B], _)).

test(ambiguous_writes_require_clarification) :-
    Wiki = _{action:"wiki", mode:"append", subject:"Clojure", text:""},
    Template = _{action:"template", mode:"replace", subject:"plan", text:""},
    Tools = [_{name:"wiki_lookup"}, _{name:"get_template"}],
    llm:parse_plan("Clojure и план", Tools, _{steps:[Wiki,Template]}, Plan),
    assertion(Plan == clarify).

test(edit_guard) :-
    Pairs = [heading-"Тема", paragraph-"1", paragraph-"2"],
    Answer = _{target_blocks:[_{kind:"paragraph",text:"Итог"}]},
    assertion(llm:checked_target(append, Pairs, Answer, [heading-"Тема",paragraph-"1",paragraph-"2",paragraph-"Итог"])),
    assertion(\+ llm:checked_target(append, Pairs, _{target_blocks:[_{kind:"paragraph",text:"1"}]}, _)),
    assertion(\+ llm:checked_target(edit, Pairs, Answer, _)),
    assertion(llm:checked_target(replace, Pairs, Answer, [paragraph-"Итог"])),
    assertion(\+ llm:checked_target(replace, [], _{target_blocks:[_{kind:"bad",text:"X"}]}, _)).

test(confirm_matching_change) :-
    Event = _{type:"state_sync",version:5,last_change:_{user:"bot",idiom:"правка"}},
    assertion(\+ codoc_bot:confirmed(change(5,"правка"), Event)),
    assertion(codoc_bot:confirmed(change(4,"правка"), Event)).

test(reject_another_edit, [throws(error(codoc_bot(_), _))]) :-
    codoc_bot:confirmed(change(4,"правка"), _{type:"state_sync",version:5,last_change:_{user:"Костя",idiom:"правка"}}).

:- end_tests(actions).
