:- encoding(utf8).
% dcg-грамматики бота: поиск тега @bot, разбор и генерация всех 13 серверных идиом
:- module(dcg, [parse_bot_mention/2, parse_idiom/2, format_idiom/2]).

:- use_module(library(dcg/basics), [blank//0, blanks//0, digits//1, remainder//1, string//1]).

% вытаскивает запрос после тега @bot или @бот через dcg
parse_bot_mention(Text, Query) :-
    text_codes(Text, Codes),
    once(phrase(bot_mention(Query), Codes)).

% разбирает строку идиомы в пролог-терм
parse_idiom(Text, Term) :-
    text_codes(Text, Codes),
    once(phrase((blanks, idiom_cmd(Term), blanks), Codes)).

% собирает из терма каноническую русскую строку идиомы для сервера
format_idiom(Term, String) :-
    once(phrase(command(format, Term), Codes)),
    string_codes(String, Codes).

text_codes(Text, Codes) :-
    (atom(Text) -> atom_codes(Text, Codes) ; string_codes(Text, Codes)).

% ищем первое отдельное упоминание и сохраняем пробелы внутри запроса
bot_mention(Query) --> find_mention(0' , Query).

find_mention(Previous, Query) -->
    { \+ mention_word_code(Previous) },
    "@", (keyword("bot") ; keyword("бот")),
    mention_boundary, mention_separator, remainder(Rest),
    { trim_codes(Rest, Codes), Codes = [_|_], text_codes(Query, Codes) }.
find_mention(_, Query) --> [Code], find_mention(Code, Query).

% проверяем следующий символ, оставляя его во входном списке
mention_boundary, [Code] --> [Code], { \+ mention_word_code(Code) }.

mention_word_code(Code) :-
    (code_type(Code, alnum) ; Code =:= 0'_).

% после тега допустимы пробелы, запятая или двоеточие
mention_separator --> blanks, ((":" ; ",") -> blanks ; []).

% убираем пробелы по краям выделенного запроса
trim_codes(Codes, Trimmed) :-
    phrase(blanks, Codes, LeftTrimmed),
    reverse(LeftTrimmed, Reversed),
    phrase(blanks, Reversed, RightTrimmed),
    reverse(RightTrimmed, Trimmed).

% одни и те же шаблоны задают порядок слов при разборе и генерации
idiom_cmd(Term) --> command(parse, Term).

command(Mode, Term) -->
    { command_parts(Term, [First|Rest]) },
    part(Mode, First), following_parts(Mode, Rest).

following_parts(_, []) --> [].
following_parts(Mode, [Part|Rest]) -->
    separator(Mode), part(Mode, Part), following_parts(Mode, Rest).

% таблица всех 13 идиом: одна декларация работает и на разбор, и на генерацию
command_parts(show, ["показать", "документ"]).
command_parts(undo, ["отменить"]).
command_parts(add(Kind, Text), ["добавить", Noun, quoted(Text)]) :-
    block_kind(Kind, Noun, _).
command_parts(insert_after(N, Kind, Text), ["вставить", Noun, "после", index(0, N), quoted(Text)]) :-
    block_kind(Kind, Noun, _).
command_parts(edit(N, Text), ["изменить", "блок", index(1, N), "на", quoted(Text)]).
command_parts(set_kind(N, Kind), ["сделать", "блок", index(1, N), Noun]) :-
    block_kind(Kind, _, Noun).
command_parts(split(N, Pos), ["разбить", "блок", index(1, N), "на", "позиции", index(1, Pos)]).
command_parts(move(From, To), ["переместить", "блок", index(1, From), "на", index(1, To)]).
command_parts(delete(N), ["удалить", "блок", index(1, N)]).
command_parts(say(Text), ["сказать", quoted(Text)]).

% соответствие внутреннего типа русским формам (винительный и творительный падежи)
block_kind(heading, "заголовок", "заголовком").
block_kind(paragraph, "абзац", "абзацем").

% при генерации ставим один пробел, при разборе принимаем любое число пробелов
separator(parse) --> blank, blanks.
separator(format) --> " ".

part(parse, index(Min, N)) -->
    digits(Codes), { Codes = [_|_], number_codes(N, Codes), N >= Min }.
part(format, index(Min, N)) -->
    { integer(N), N >= Min, number_codes(N, Codes) }, string(Codes).
part(parse, quoted(Text)) --> quoted_text(Text).
part(format, quoted(Text)) -->
    { text_codes(Text, Codes) }, "\"", escape_codes(Codes), "\"".
part(parse, Word) --> { string(Word) }, keyword(Word).
part(format, Word) --> { string(Word), string_codes(Word, Codes) }, string(Codes).

% сравниваем без учёта регистра только ключевые слова
keyword(Word) --> { string_codes(Word, Codes) }, keyword_codes(Codes).

keyword_codes([]) --> [].
keyword_codes([Lower|Rest]) -->
    [Code], { code_type(Lower, to_lower(Code)) }, keyword_codes(Rest).

% разбор строкового аргумента в кавычках с поддержкой \", \n и \\
quoted_text(Text) -->
    "\"", quoted_codes(Codes), "\"", { text_codes(Text, Codes) }.

quoted_codes([Code|Rest]) -->
    "\\", [Escape], { escape_code(Code, Escape) }, !, quoted_codes(Rest).
quoted_codes([Code|Rest]) -->
    [Code], { Code =\= 0'", Code =\= 0'\\ }, !, quoted_codes(Rest).
quoted_codes([]) --> [].

% при генерации экранируем те же три символа, что и при разборе
escape_codes([]) --> [].
escape_codes([Code|Rest]) -->
    ({ escape_code(Code, Escape) } -> "\\", [Escape] ; [Code]),
    escape_codes(Rest).

escape_code(0'", 0'").
escape_code(0'\n, 0'n).
escape_code(0'\\, 0'\\).
