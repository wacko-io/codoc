:- encoding(utf8).
% автотесты бота на plunit: проверка dcg, базы фактов, оптимальности a* и mock-режима llm
:- set_prolog_flag(encoding, utf8).

:- use_module(library(plunit)).
:- use_module(dcg).
:- use_module(kb).
:- use_module(planner).
:- use_module(llm).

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

test(stats_triggers_doc_stats_then_responds) :-
    Blocks = [block(1, heading, "Тема"), block(2, paragraph, "Два слова")],
    once(llm_decide("посчитай статистику", Blocks, [], [], Step1)),
    assertion(Step1 =@= call_tool(doc_stats, _{})),
    History = [tool_result(doc_stats, _{totalBlocks: 2, words: 3})],
    once(llm_decide("посчитай статистику", Blocks, [], History, Step2)),
    assertion(Step2 == respond("Блоков: 2, слов: 3.", none)).

test(structure_triggers_check_structure_then_responds) :-
    Blocks = [block(1, heading, "Тема")],
    once(llm_decide("проверь структуру", Blocks, [], [], Step1)),
    assertion(Step1 =@= call_tool(check_structure, _{})),
    History = [tool_result(check_structure, _{ok: true, issues: []})],
    once(llm_decide("проверь структуру", Blocks, [], History, Step2)),
    assertion(Step2 == respond("Замечаний нет.", none)).

test(template_triggers_get_template_then_returns_target_blocks) :-
    once(llm_decide("создай шаблон отчёта", [], [], [], Step1)),
    assertion(Step1 =@= call_tool(get_template, _{name: "report"})),
    History = [tool_result(get_template, _{
        name: "report",
        blocks: [
            _{kind: "heading", text: "Отчёт"},
            _{kind: "paragraph", text: "Цель работы."}
        ]
    })],
    once(llm_decide("создай шаблон отчёта", [], [], History, Step2)),
    assertion(Step2 == respond("Применяю шаблон отчёта.", [
        heading-"Отчёт",
        paragraph-"Цель работы."
    ])).

test(free_query_appends_paragraph_to_target) :-
    Blocks = [block(1, heading, "Введение")],
    once(llm_decide("Добавь заключение", Blocks, [], [], Decision)),
    assertion(Decision == respond("Добавляю абзац.", [
        heading-"Введение",
        paragraph-"Добавь заключение"
    ])).

:- end_tests(llm_mock).