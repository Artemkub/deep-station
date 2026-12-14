% Разбор строк протокола ABYSS-9 и сообщений игроков (DCG, без LLM).
%
% Каждый тип строки сервера разбирается отдельной грамматикой:
%   АВАРИЯ: ...        → emergency(Kind, Room, Level)
%   ЛАБОРАТОРИЯ: ...   → room_status(Room, Fields)
%   РЕСУРСЫ: ...       → resources(Fields)
%   ШЛЮЗ: ...          → gate(A, B, State)
%   СОБЫТИЕ: ...       → event(...)
%   ОТВЕТ: ...         → answer(...)
%   ОШИБКА: ...        → error(...)
%   ЧАТ: ...           → chat(Player, Text)
%   ИГРА: ...          → game(...)
%
% Сообщения игроков (текст чата) разбираются в цели и факты:
%   «робот, почини утечку в лаборатории» → request(repair, laboratory)
%   «утечка в лаборатории»               → fact(leak, laboratory)
%
% Точка входа: parse_line(+String, -Term) — разбирает строку сервера;
% parse_message(+String, -Term) — разбирает сообщение игрока.

:- module(bot_parser, [
    parse_line/2,
    parse_message/2,
    parse_emergency/2,
    parse_room_status/2,
    parse_resources/2,
    parse_gate/2,
    parse_event/2,
    parse_answer/2,
    parse_error/2,
    parse_chat/2,
    parse_game/2,
    room/2,
    room_loc/2,
    room_to/2,
    gate_name/3,
    tokens/2,
    stem/2
]).

:- use_module(library(dcg/basics)).
:- use_module(library(lists)).

% ---------------------------------------------------------------------------
% Точки входа
% ---------------------------------------------------------------------------

% parse_line(+String, -Term)
%
% Разбирает строку протокола «сервер → клиент». Терм зависит от типа
% строки. Если строка не распознана — завершается неудачей.
parse_line(String, Term) :-
    string_codes(String, Codes),
    phrase(line(Term), Codes).

% parse_message(+String, -Term)
%
% Разбирает сообщение игрока (текст из чата) в цель или факт.
parse_message(String, Term) :-
    string_codes(String, Codes),
    phrase(message(Term), Codes).

% ---------------------------------------------------------------------------
% Общие правила: пробелы, слова, числа, помещения
% ---------------------------------------------------------------------------

% Пробелы (включая переводы строк) между словами.
% Определены детерминированно (без точки выбора), чтобы разбор не оставлял
% альтернатив.
ws --> ws_codes, !.
ws1 --> ws_codes, ws_codes, !.

ws_codes(Cs, Rest) :-
    (   Cs = [C|Cs1],
        code_type(C, space)
    ->  ws_codes(Cs1, Rest)
    ;   Rest = Cs
    ).

% Слово: последовательность букв, цифр, дефиса или подчёркивания.
word(W) -->
    word_codes(Codes),
    { atom_codes(W, Codes) }.

word_codes([C|Cs]) -->
    word_char(C),
    word_chars(Cs).

word_chars([C|Cs]) -->
    word_char(C),
    !,
    word_chars(Cs).
word_chars([]) --> [].

word_char(C) -->
    [C],
    { code_type(C, alnum) ; C =:= 0'- ; C =:= 0'_ }.

% Число цифрами (хотя бы одна цифра).
int(N) -->
    digit(D),
    digits(Ds),
    { number_codes(N, [D|Ds]) }.

% Последовательность слов через пробел.
words([W|Ws]) -->
    word(W),
    words_rest(Ws).

words_rest([W|Ws]) -->
    ws1,
    word(W),
    words_rest(Ws).
words_rest([]) --> [].

% ---------------------------------------------------------------------------
% Помещения
% ---------------------------------------------------------------------------

% room(+Id, +Name) — идентификатор и название помещения в именительном падеже.
room(control,      'центр управления').
room(corridor,     'коридор').
room(reactor,      'реакторная').
room(life_support, 'отсек жизнеобеспечения').
room(laboratory,   'лаборатория').
room(medical,      'медицинский отсек').
room(storage,      'склад').
room(airlock,      'шлюз').
room(engine,       'машинное отделение').

% room_loc(+Id, +Phrase) — «где»: «в лаборатории», «на складе».
room_loc(control,      'в центре управления').
room_loc(corridor,     'в коридоре').
room_loc(reactor,      'в реакторной').
room_loc(life_support, 'в отсеке жизнеобеспечения').
room_loc(laboratory,   'в лаборатории').
room_loc(medical,      'в медицинском отсеке').
room_loc(storage,      'на складе').
room_loc(airlock,      'в шлюзе').
room_loc(engine,       'в машинном отделении').

% room_to(+Id, +Phrase) — «куда»: «в лабораторию», «на склад».
room_to(control,      'в центр управления').
room_to(corridor,     'в коридор').
room_to(reactor,      'в реакторную').
room_to(life_support, 'в отсек жизнеобеспечения').
room_to(laboratory,   'в лабораторию').
room_to(medical,      'в медицинский отсек').
room_to(storage,      'на склад').
room_to(airlock,      'в шлюз').
room_to(engine,       'в машинное отделение').

% room_name(+Id, +Name) — название для перечислений (в т.ч. в верхнем регистре).
room_name(Id, Name) :-
    room(Id, Name).

% room_loc_phrase(+Id, +Phrase) — фраза «в/на ...» для разбора.
room_loc_phrase(Id, Phrase) :-
    room_loc(Id, Phrase).

% room_to_phrase(+Id, +Phrase) — фраза «в/на ...» для разбора.
room_to_phrase(Id, Phrase) :-
    room_to(Id, Phrase).

% room_phrase(+Id, +Phrase) — любая форма названия помещения.
room_phrase(Id, Phrase) :-
    room(Id, Phrase).
room_phrase(Id, Phrase) :-
    room_loc(Id, Phrase).
room_phrase(Id, Phrase) :-
    room_to(Id, Phrase).
room_phrase(Id, Phrase) :-
    room_loc(Id, Loc),
    strip_preposition(Loc, Phrase).
room_phrase(Id, Phrase) :-
    room_to(Id, To),
    strip_preposition(To, Phrase).

% strip_preposition(+Phrase, -Bare) — «в лаборатории» → «лаборатории».
strip_preposition(Phrase, Bare) :-
    atom_codes(Phrase, Codes),
    (   append([0'в, 0' ], Rest, Codes)
    ->  BareCodes = Rest
    ;   append([0'н, 0'а, 0' ], Rest, Codes)
    ->  BareCodes = Rest
    ;   BareCodes = Codes
    ),
    atom_codes(Bare, BareCodes).

% room_by_loc(+RoomId) — разбирает «в лаборатории» / «на складе».
room_by_loc(Id) -->
    { room_loc(Id, Phrase), string_codes(Phrase, Codes) },
    Codes, !.

% room_by_to(+RoomId) — разбирает «в лабораторию» / «на склад».
room_by_to(Id) -->
    { room_to(Id, Phrase), string_codes(Phrase, Codes) },
    Codes, !.

% room_by_name(+RoomId) — разбирает название в именительном падеже.
room_by_name(Id) -->
    { room(Id, Phrase), string_codes(Phrase, Codes) },
    Codes, !.

% room_any(+RoomId) — любая форма названия.
room_any(Id) -->
    { room_phrase(Id, Phrase), string_codes(Phrase, Codes) },
    Codes, !.

% ---------------------------------------------------------------------------
% Шлюз: «лаборатория-коридор»
% ---------------------------------------------------------------------------

% gate_name(+A, +B, +Atom) — имя шлюза «лаборатория-коридор».
gate_name(A, B, Name) :-
    room(A, NA),
    room(B, NB),
    format(atom(Name), '~w-~w', [NA, NB]).

% gate_pair(-A, -B) — разбирает «лаборатория-коридор».
gate_pair(A, B) -->
    room_by_name(A),
    "-",
    room_by_name(B).

% ---------------------------------------------------------------------------
% АВАРИЯ
% ---------------------------------------------------------------------------

% parse_emergency(+String, -Term)
%   «АВАРИЯ: обнаружена утечка в лаборатории. Уровень опасности: критический.»
%   → emergency(leak, laboratory, critical)
parse_emergency(String, Term) :-
    string_codes(String, Codes),
    phrase(emergency(Term), Codes).

emergency(emergency(Kind, Room, Level)) -->
    "АВАРИЯ:", ws1,
    "обнаружена", ws1,
    emergency_kind(Kind), ws1,
    room_by_loc(Room),
    ".", ws1,
    "Уровень опасности:", ws1,
    danger_level(Level),
    ".",
    ws.

% Вид аварии: «утечка», «поломка насоса», «поломка генератора»,
% «поломка жизнеобеспечения».
emergency_kind(leak) --> "утечка".
emergency_kind(pump_failure) --> "поломка насоса".
emergency_kind(generator_failure) --> "поломка генератора".
emergency_kind(life_support_failure) --> "поломка жизнеобеспечения".

danger_level(low) --> "низкий".
danger_level(medium) --> "средний".
danger_level(high) --> "высокий".
danger_level(critical) --> "критический".

% ---------------------------------------------------------------------------
% Состояние помещения
% ---------------------------------------------------------------------------

% parse_room_status(+String, -Term)
%   «ЛАБОРАТОРИЯ: давление=72, затопление=25, целостность=81,
%     утечка=обнаружена, насос=выключен»
%   → room_status(laboratory, [pressure(72), flooding(25), integrity(81),
%                              leak(true), pump(off)])
parse_room_status(String, Term) :-
    string_codes(String, Codes),
    phrase(room_status(Term), Codes).

room_status(room_status(Room, Fields)) -->
    room_title(Room),
    ":", ws1,
    room_fields(Fields).

% Заголовок помещения в верхнем регистре: «ЛАБОРАТОРИЯ», «МАШИННОЕ ОТДЕЛЕНИЕ».
room_title(Room) -->
    { room(Room, Name), string_codes(Name, Codes) },
    upper_codes(Codes).

upper_codes([]) --> [].
upper_codes([C|Cs]) -->
    [U],
    { code_type(C, to_lower(U)) },
    upper_codes(Cs).

room_fields([F|Fs]) -->
    room_field(F),
    room_fields_rest(Fs).

room_fields_rest([F|Fs]) -->
    ",", ws,
    room_field(F),
    room_fields_rest(Fs).
room_fields_rest([]) --> [].

room_field(pressure(N)) -->
    "давление=", int(N).
room_field(flooding(N)) -->
    "затопление=", int(N).
room_field(integrity(N)) -->
    "целостность=", int(N).
room_field(leak(true)) -->
    "утечка=обнаружена".
room_field(leak(false)) -->
    "утечка=нет".
room_field(pump(on)) -->
    "насос=включен".
room_field(pump(off)) -->
    "насос=выключен".
room_field(pump(broken)) -->
    "насос=сломан".

% ---------------------------------------------------------------------------
% Ресурсы
% ---------------------------------------------------------------------------

% parse_resources(+String, -Term)
%   «РЕСУРСЫ: кислород=80, энергия=45, генератор=исправен,
%     жизнеобеспечение=работает»
%   → resources([oxygen(80), energy(45), generator(ok), life_support(working)])
parse_resources(String, Term) :-
    string_codes(String, Codes),
    phrase(resources(Term), Codes).

resources(resources(Fields)) -->
    "РЕСУРСЫ:", ws1,
    resource_fields(Fields).

resource_fields([F|Fs]) -->
    resource_field(F),
    resource_fields_rest(Fs).

resource_fields_rest([F|Fs]) -->
    ",", ws,
    resource_field(F),
    resource_fields_rest(Fs).
resource_fields_rest([]) --> [].

resource_field(oxygen(N)) -->
    "кислород=", int(N).
resource_field(energy(N)) -->
    "энергия=", int(N).
resource_field(generator(ok)) -->
    "генератор=исправен".
resource_field(generator(broken)) -->
    "генератор=сломан".
resource_field(life_support(working)) -->
    "жизнеобеспечение=работает".
resource_field(life_support(broken)) -->
    "жизнеобеспечение=сломано".

% ---------------------------------------------------------------------------
% Шлюз
% ---------------------------------------------------------------------------

% parse_gate(+String, -Term)
%   «ШЛЮЗ: лаборатория-коридор=закрыт» → gate(laboratory, corridor, closed)
parse_gate(String, Term) :-
    string_codes(String, Codes),
    phrase(gate(Term), Codes).

gate(gate(A, B, State)) -->
    "ШЛЮЗ:", ws1,
    gate_pair(A, B),
    "=",
    gate_state(State),
    ws.

gate_state(open) --> "открыт".
gate_state(closed) --> "закрыт".
gate_state(blocked) --> "недоступен".

% ---------------------------------------------------------------------------
% СОБЫТИЕ
% ---------------------------------------------------------------------------

% parse_event(+String, -Term)
parse_event(String, Term) :-
    string_codes(String, Codes),
    phrase(event(Term), Codes).

event(Event) -->
    "СОБЫТИЕ:", ws1,
    event_body(Event),
    ".",
    ws.

% Иван подключился.
event_body(player_joined(Player)) -->
    player_name(Player), ws1, "подключился".

% Иван отключился.
event_body(player_left(Player)) -->
    player_name(Player), ws1, "отключился".

% Иван перешёл в лабораторию.
event_body(player_moved(Player, Room)) -->
    player_name(Player), ws1, "перешёл", ws1,
    room_by_to(Room).

% Иван закрыл шлюз лаборатория-коридор.
event_body(gate_changed(Player, A, B, closed)) -->
    player_name(Player), ws1, "закрыл", ws1, "шлюз", ws1,
    gate_pair(A, B).

% Иван открыл шлюз лаборатория-коридор.
event_body(gate_changed(Player, A, B, open)) -->
    player_name(Player), ws1, "открыл", ws1, "шлюз", ws1,
    gate_pair(A, B).

% ABYSS-ROBOT устранил утечку в лаборатории.
event_body(leak_repaired(Player, Room)) -->
    player_name(Player), ws1, "устранил", ws1, "утечку", ws1,
    room_by_loc(Room).

% Иван включил насос в машинном отделении.
event_body(pump_switched(Player, Room, true)) -->
    player_name(Player), ws1, "включил", ws1, "насос", ws1,
    room_by_loc(Room).

% Иван выключил насос в машинном отделении.
event_body(pump_switched(Player, Room, false)) -->
    player_name(Player), ws1, "выключил", ws1, "насос", ws1,
    room_by_loc(Room).

% Иван починил насос в машинном отделении.
event_body(system_repaired(Player, System, Room)) -->
    player_name(Player), ws1, "починил", ws1,
    system_name(System), ws1,
    room_by_loc(Room).

% Иван направил 20 энергии на насос в лаборатории.
event_body(energy_transferred(Player, Amount, pump, Room)) -->
    player_name(Player), ws1, "направил", ws1,
    int(Amount), ws1, "энергии", ws1, "на", ws1,
    "насос", ws1, room_by_loc(Room).

% Иван направил 20 энергии на жизнеобеспечение.
event_body(energy_transferred(Player, Amount, life_support, none)) -->
    player_name(Player), ws1, "направил", ws1,
    int(Amount), ws1, "энергии", ws1, "на", ws1,
    "жизнеобеспечение".

% Имя игрока: последовательность слов/символов до пробела-разделителя.
% Имена могут содержать дефис (ABYSS-ROBOT) и подчёркивание.
player_name(Name) -->
    word(Name).

system_name(pump) --> "насос".
system_name(generator) --> "генератор".
system_name(life_support) --> "жизнеобеспечение".

% ---------------------------------------------------------------------------
% ОТВЕТ
% ---------------------------------------------------------------------------

% parse_answer(+String, -Term)
parse_answer(String, Term) :-
    string_codes(String, Codes),
    phrase(answer(Term), Codes).

answer(Answer) -->
    "ОТВЕТ:", ws1,
    answer_body(Answer),
    ws.

% ОТВЕТ: вы в лаборатории. / ОТВЕТ: вы на складе.
answer_body(location(Room)) -->
    "вы", ws1, room_by_loc(Room), ".".

% ОТВЕТ: вы вошли как Иван. Вы в центре управления.
answer_body(logged_in(Player, Room, false)) -->
    "вы вошли как", ws1, player_name(Player), ".",
    ws1, "Вы", ws1, room_by_loc(Room), ".".

% ОТВЕТ: с возвращением, Иван. Вы в лаборатории.
answer_body(logged_in(Player, Room, true)) -->
    "с возвращением,", ws1, player_name(Player), ".",
    ws1, "Вы", ws1, room_by_loc(Room), ".".

% ОТВЕТ: станция ABYSS-9 на связи. Введите имя.
answer_body(welcome) -->
    "станция ABYSS-9 на связи. Введите имя.".

% ОТВЕТ: связь завершена.
answer_body(goodbye) -->
    "связь завершена.".

% ОТВЕТ: Иван — в лаборатории (в сети).
answer_body(player_location(Player, Room, true)) -->
    player_name(Player), ws1, "—", ws1, room_by_loc(Room),
    ws1, "(в сети).".

% ОТВЕТ: Робот — в коридоре (не в сети).
answer_body(player_location(Player, Room, false)) -->
    player_name(Player), ws1, "—", ws1, room_by_loc(Room),
    ws1, "(не в сети).".

% ОТВЕТ: шлюз коридор-лаборатория закрыт.
answer_body(gate(A, B, State)) -->
    "шлюз", ws1, gate_pair(A, B), ws1, gate_state(State), ".".

% ОТВЕТ: утечка в лаборатории устранена.
answer_body(repaired(leak, Room)) -->
    "утечка", ws1, room_by_loc(Room), ws1, "устранена.".

% ОТВЕТ: насос в лаборатории починен.
answer_body(repaired(pump, Room)) -->
    "насос", ws1, room_by_loc(Room), ws1, "починен.".

% ОТВЕТ: генератор в лаборатории починен.
answer_body(repaired(generator, Room)) -->
    "генератор", ws1, room_by_loc(Room), ws1, "починен.".

% ОТВЕТ: жизнеобеспечение в лаборатории починено.
answer_body(repaired(life_support, Room)) -->
    "жизнеобеспечение", ws1, room_by_loc(Room), ws1, "починено.".

% ОТВЕТ: насос в лаборатории включен.
answer_body(pump_switched(Room, true)) -->
    "насос", ws1, room_by_loc(Room), ws1, "включен.".

% ОТВЕТ: насос в лаборатории выключен.
answer_body(pump_switched(Room, false)) -->
    "насос", ws1, room_by_loc(Room), ws1, "выключен.".

% ОТВЕТ: 20 энергии направлено на насос в лаборатории.
answer_body(energy_transferred(Amount, pump, Room)) -->
    int(Amount), ws1, "энергии", ws1, "направлено", ws1, "на", ws1,
    "насос", ws1, room_by_loc(Room), ".".

% ОТВЕТ: 20 энергии направлено на жизнеобеспечение.
answer_body(energy_transferred(Amount, life_support, none)) -->
    int(Amount), ws1, "энергии", ws1, "направлено", ws1, "на", ws1,
    "жизнеобеспечение", ".".

% ОТВЕТ: действующих аварий нет.
answer_body(no_emergencies) -->
    "действующих аварий нет.".

% ОТВЕТ: доступные команды:
answer_body(help_header) -->
    "доступные команды:".

% ОТВЕТ: осмотри станцию — все помещения, шлюзы и местоположения
answer_body(help_line(Text)) -->
    rest_codes(Codes),
    { string_codes(Text, Codes) }.

% Остаток строки как коды символов.
rest_codes([C|Cs]) --> [C], rest_codes(Cs).
rest_codes([]) --> [].

% ---------------------------------------------------------------------------
% ОШИБКА
% ---------------------------------------------------------------------------

% parse_error(+String, -Term)
parse_error(String, Term) :-
    string_codes(String, Codes),
    phrase(error(Term), Codes).

error(Error) -->
    "ОШИБКА:", ws1,
    error_body(Error),
    ws.

% ОШИБКА: шлюз лаборатория-коридор закрыт.
error_body(gate_closed(A, B)) -->
    "шлюз", ws1, gate_pair(A, B), ws1, "закрыт.".

% ОШИБКА: шлюз коридор-лаборатория недоступен.
error_body(gate_blocked(A, B)) -->
    "шлюз", ws1, gate_pair(A, B), ws1, "недоступен.".

% ОШИБКА: шлюз коридор-лаборатория уже закрыт.
error_body(gate_already(A, B, closed)) -->
    "шлюз", ws1, gate_pair(A, B), ws1, "уже", ws1, "закрыт.".

% ОШИБКА: шлюз коридор-лаборатория уже открыт.
error_body(gate_already(A, B, open)) -->
    "шлюз", ws1, gate_pair(A, B), ws1, "уже", ws1, "открыт.".

% ОШИБКА: вы не в лаборатории.
error_body(not_in_room(Room)) -->
    "вы не", ws1, room_by_loc(Room), ".".

% ОШИБКА: вы уже в лаборатории.
error_body(already_here(Room)) -->
    "вы уже", ws1, room_by_loc(Room), ".".

% ОШИБКА: перехода центр управления-лаборатория нет.
error_body(no_passage(A, B)) -->
    "перехода", ws1, gate_pair(A, B), ws1, "нет.".

% ОШИБКА: лаборатория недоступна: сильное затопление.
error_body(room_unavailable(Room)) -->
    room_by_name(Room), ws1, "недоступна:", ws1, "сильное затопление.".

% ОШИБКА: нечего ремонтировать в лаборатории.
error_body(nothing_to_repair(Room)) -->
    "нечего ремонтировать", ws1, room_by_loc(Room), ".".

% ОШИБКА: утечки в лаборатории нет.
error_body(no_leak(Room)) -->
    "утечки", ws1, room_by_loc(Room), ws1, "нет.".

% ОШИБКА: насос в лаборатории исправен.
error_body(system_ok(pump, Room)) -->
    "насос", ws1, room_by_loc(Room), ws1, "исправен.".

% ОШИБКА: генератор в лаборатории исправен.
error_body(system_ok(generator, Room)) -->
    "генератор", ws1, room_by_loc(Room), ws1, "исправен.".

% ОШИБКА: жизнеобеспечение в лаборатории исправно.
error_body(system_ok(life_support, Room)) -->
    "жизнеобеспечение", ws1, room_by_loc(Room), ws1, "исправно.".

% ОШИБКА: насос в лаборатории сломан.
error_body(pump_broken(Room)) -->
    "насос", ws1, room_by_loc(Room), ws1, "сломан.".

% ОШИБКА: насос в лаборатории уже включен.
error_body(pump_already(Room, true)) -->
    "насос", ws1, room_by_loc(Room), ws1, "уже", ws1, "включен.".

% ОШИБКА: насос в лаборатории уже выключен.
error_body(pump_already(Room, false)) -->
    "насос", ws1, room_by_loc(Room), ws1, "уже", ws1, "выключен.".

% ОШИБКА: энергию можно направить только на насос или жизнеобеспечение.
error_body(energy_target) -->
    "энергию можно направить только на насос или жизнеобеспечение.".

% ОШИБКА: игра окончена.
error_body(game_over) -->
    "игра окончена.".

% ОШИБКА: команда пока не поддерживается.
error_body(unsupported_command) -->
    "команда пока не поддерживается.".

% ОШИБКА: имя Иван уже занято.
error_body(name_taken(Player)) -->
    "имя", ws1, player_name(Player), ws1, "уже занято.".

% ОШИБКА: имя — от 1 до 32 букв, цифр, дефисов или подчёркиваний.
error_body(invalid_name) -->
    "имя — от 1 до 32 букв, цифр, дефисов или подчёркиваний.".

% ОШИБКА: слишком длинная строка.
error_body(line_too_long) -->
    "слишком длинная строка.".

% ОШИБКА: строка не в кодировке UTF-8.
error_body(bad_encoding) -->
    "строка не в кодировке UTF-8.".

% ОШИБКА: недостаточно энергии.
error_body(not_enough_energy) -->
    "недостаточно энергии.".

% ОШИБКА: команда не распознана. Наберите «помощь».
error_body(unknown_command) -->
    "команда не распознана. Наберите «помощь».".

% ОШИБКА: команда не распознана. Возможно, вы имели в виду «перейди в лабораторию».
error_body(unknown_command(Hint)) -->
    "команда не распознана. Возможно, вы имели в виду «",
    rest_until_quote(HintCodes),
    "».",
    { string_codes(Hint, HintCodes) }.

% ОШИБКА: команда неполная. Например: «перейди в лабораторию».
error_body(incomplete_command(Hint)) -->
    "команда неполная. Например: «",
    rest_until_quote(HintCodes),
    "».",
    { string_codes(Hint, HintCodes) }.

% ОШИБКА: игрок Ивану не найден.
error_body(no_such_player(Player)) -->
    "игрок", ws1, player_name(Player), ws1, "не найден.".

rest_until_quote([C|Cs]) -->
    [C],
    { C =\= 0'» },
    rest_until_quote(Cs).
rest_until_quote([]) --> [].

% ---------------------------------------------------------------------------
% ЧАТ
% ---------------------------------------------------------------------------

% parse_chat(+String, -Term)
%   «ЧАТ: Иван: робот, почини утечку в лаборатории»
%   → chat('Иван', "робот, почини утечку в лаборатории")
parse_chat(String, Term) :-
    string_codes(String, Codes),
    phrase(chat(Term), Codes).

chat(chat(Player, Text)) -->
    "ЧАТ:", ws1,
    player_name(Player),
    ":", ws,
    rest_codes(TextCodes),
    { string_codes(Text, TextCodes) }.

% ---------------------------------------------------------------------------
% ИГРА
% ---------------------------------------------------------------------------

% parse_game(+String, -Term)
parse_game(String, Term) :-
    string_codes(String, Codes),
    phrase(game(Term), Codes).

game(Game) -->
    "ИГРА:", ws1,
    game_body(Game),
    ws.

% ИГРА: победа.
game_body(victory) -->
    "победа.".

% ИГРА: поражение: кислород исчерпан.
game_body(defeat(oxygen)) -->
    "поражение:", ws1, "кислород исчерпан.".

% ИГРА: поражение: системы станции не поддерживаются.
game_body(defeat(systems)) -->
    "поражение:", ws1, "системы станции не поддерживаются.".

% ИГРА: поражение: потеряно помещение лаборатория.
game_body(defeat(room_lost(Room))) -->
    "поражение:", ws1, "потеряно помещение", ws1, room_by_name(Room), ".".

% ---------------------------------------------------------------------------
% Общая грамматика строки протокола
% ---------------------------------------------------------------------------

% Каждый тип строки начинается с уникального префикса, поэтому после
% успешного разбора ветки отсекаем остальные (детерминированный разбор).
line(Term) -->
    emergency(Term), !.
line(Term) -->
    room_status(Term), !.
line(Term) -->
    resources(Term), !.
line(Term) -->
    gate(Term), !.
line(Term) -->
    event(Term), !.
line(Term) -->
    answer(Term), !.
line(Term) -->
    error(Term), !.
line(Term) -->
    chat(Term), !.
line(Term) -->
    game(Term), !.

% ---------------------------------------------------------------------------
% Сообщения игроков: цели и факты
% ---------------------------------------------------------------------------

% message(+Term) — разбор текста сообщения игрока.
message(Term) -->
    ws,
    message_body(Term),
    ws.

% «робот, почини утечку в лаборатории» → request(repair, laboratory)
% «почини утечку в лаборатории»          → request(repair, laboratory)
message_body(request(repair, Room)) -->
    optional_address,
    repair_verb, ws1,
    leak_word, ws1,
    room_by_loc(Room), !.

% «включи насос в машинном отделении» → request(pump_on, engine)
message_body(request(pump_on, Room)) -->
    optional_address,
    pump_on_verb, ws1,
    "насос", ws1,
    room_by_loc(Room), !.

% «выключи насос в машинном отделении» → request(pump_off, engine)
message_body(request(pump_off, Room)) -->
    optional_address,
    pump_off_verb, ws1,
    "насос", ws1,
    room_by_loc(Room), !.

% «открой шлюз лаборатория-коридор» → request(open_gate, gate(laboratory, corridor))
message_body(request(open_gate, gate(A, B))) -->
    optional_address,
    open_verb, ws1,
    "шлюз", ws1,
    gate_pair(A, B), !.

% «закрой шлюз лаборатория-коридор» → request(close_gate, gate(laboratory, corridor))
message_body(request(close_gate, gate(A, B))) -->
    optional_address,
    close_verb, ws1,
    "шлюз", ws1,
    gate_pair(A, B), !.

% «перейди в лабораторию» → request(move, laboratory)
message_body(request(move, Room)) -->
    optional_address,
    move_verb, ws1,
    room_by_to(Room), !.

% «покажи ресурсы» → request(resources, none)
message_body(request(resources, none)) -->
    optional_address,
    inspect_verb, ws1,
    "ресурсы", !.

% «покажи аварии» → request(emergencies, none)
message_body(request(emergencies, none)) -->
    optional_address,
    inspect_verb, ws1,
    "аварии", !.

% «осмотри лабораторию» → request(inspect, laboratory)
message_body(request(inspect, Room)) -->
    optional_address,
    inspect_verb, ws1,
    room_any(Room), !.

% Факты: «утечка в лаборатории» → fact(leak, laboratory)
message_body(fact(leak, Room)) -->
    leak_word, ws1,
    room_by_loc(Room), !.

% «насос сломан в машинном отделении» → fact(pump_broken, engine)
message_body(fact(pump_broken, Room)) -->
    "насос", ws1, "сломан", ws1,
    room_by_loc(Room), !.

% «насос выключен в машинном отделении» → fact(pump_off, engine)
message_body(fact(pump_off, Room)) -->
    "насос", ws1, "выключен", ws1,
    room_by_loc(Room), !.

% «насос включен в машинном отделении» → fact(pump_on, engine)
message_body(fact(pump_on, Room)) -->
    "насос", ws1, "включен", ws1,
    room_by_loc(Room), !.

% «затопление в лаборатории» → fact(flooding, laboratory)
message_body(fact(flooding, Room)) -->
    "затопление", ws1,
    room_by_loc(Room), !.

% «давление в лаборатории» → fact(pressure, laboratory)
message_body(fact(pressure, Room)) -->
    "давление", ws1,
    room_by_loc(Room), !.

% «целостность в лаборатории» → fact(integrity, laboratory)
message_body(fact(integrity, Room)) -->
    "целостность", ws1,
    room_by_loc(Room), !.

% Обращение к роботу: «робот,» / «ABYSS-ROBOT,» / «эй, робот,».
% Если обращения нет — ветка отсекается, чтобы не оставлять точку выбора.
optional_address -->
    (   address_word, ws, ",", ws
    ->  []
    ;   []
    ).

address_word -->
    "робот".
address_word -->
    "ABYSS-ROBOT".
address_word -->
    "абис".
address_word -->
    "эй".

repair_verb --> "почини".
repair_verb --> "починить".
repair_verb --> "отремонтируй".
repair_verb --> "отремонтировать".
repair_verb --> "исправь".
repair_verb --> "устрани".
repair_verb --> "залатай".
repair_verb --> "заделай".
repair_verb --> "чини".
repair_verb --> "ремонтируй".

pump_on_verb --> "включи".
pump_on_verb --> "включить".
pump_on_verb --> "запусти".
pump_on_verb --> "запустить".

pump_off_verb --> "выключи".
pump_off_verb --> "выключить".
pump_off_verb --> "отключи".
pump_off_verb --> "отключить".
pump_off_verb --> "останови".
pump_off_verb --> "остановить".

open_verb --> "открой".
open_verb --> "открыть".
open_verb --> "отопри".

close_verb --> "закрой".
close_verb --> "закрыть".
close_verb --> "запри".
close_verb --> "задрай".

move_verb --> "перейди".
move_verb --> "перейти".
move_verb --> "иди".
move_verb --> "идти".
move_verb --> "пройди".
move_verb --> "пройти".
move_verb --> "переместись".
move_verb --> "двигайся".
move_verb --> "ступай".
move_verb --> "отправляйся".

inspect_verb --> "осмотри".
inspect_verb --> "осмотреть".
inspect_verb --> "покажи".
inspect_verb --> "показать".
inspect_verb --> "проверь".
inspect_verb --> "проверить".
inspect_verb --> "посмотри".
inspect_verb --> "посмотреть".
inspect_verb --> "глянь".

leak_word --> "утечку".
leak_word --> "утечка".
leak_word --> "утечки".
leak_word --> "течь".
leak_word --> "пробоину".
leak_word --> "пробоина".

% ---------------------------------------------------------------------------
% Нормализация слов (для разбора сообщений игроков)
% ---------------------------------------------------------------------------

% tokens(+String, -Words) — слова в нижнем регистре, «ё» → «е», без
% знаков препинания и слов вежливости.
tokens(String, Words) :-
    string_codes(String, Codes),
    lower_codes(Codes, Lower),
    normalize_yo(Lower, Norm),
    split_words(Norm, Raw),
    maplist(atom_codes, Atoms, Raw),
    exclude(filler, Atoms, Words).

lower_codes([], []).
lower_codes([C|Cs], [L|Ls]) :-
    lower_char(C, L),
    lower_codes(Cs, Ls).

% Приведение символа к нижнему регистру, включая кириллицу.
lower_char(C, L) :-
    (   C >= 0'А, C =< 0'Я
    ->  L is C + 32
    ;   C =:= 0'Ё
    ->  L =:= 0'ё
    ;   C >= 0'а, C =< 0'я
    ->  L = C
    ;   C =:= 0'ё
    ->  L = C
    ;   code_type(C, to_lower(L))
    ->  true
    ;   L = C
    ).

normalize_yo([], []).
normalize_yo([C|Cs], [R|Rs]) :-
    (   C =:= 0'ё
    ->  R = 0'е
    ;   R = C
    ),
    normalize_yo(Cs, Rs).

% Разбиение на слова по не-буквам/не-цифрам.
split_words(Codes, Words) :-
    split_words(Codes, [], Words).

split_words([], Current, Words) :-
    (   Current = []
    ->  Words = []
    ;   reverse(Current, W),
        Words = [W]
    ).
split_words([C|Cs], Current, Words) :-
    (   code_type(C, alnum)
    ->  split_words(Cs, [C|Current], Words)
    ;   Current = []
    ->  split_words(Cs, [], Words)
    ;   reverse(Current, W),
        Words = [W|Rest],
        split_words(Cs, [], Rest)
    ).

filler(Word) :-
    member(Word, ['пожалуйста', 'давай', 'ну', 'же', 'срочно', 'быстро',
                  'мне', 'нам']).

% stem(+Atom, -Stem) — основа слова: отбрасывается окончание, если
% остаётся не меньше 3 букв.
stem(Word, Stem) :-
    atom_codes(Word, Codes),
    stem_codes(Codes, StemCodes),
    atom_codes(Stem, StemCodes).

stem_codes(Codes, Stem) :-
    endings(Endings),
    (   member(E, Endings),
        atom_codes(E, ECodes),
        append(Prefix, ECodes, Codes),
        length(Prefix, Len),
        Len >= 3
    ->  Stem = Prefix
    ;   Stem = Codes
    ).

endings(['ией', 'ием', 'ого', 'его', 'ому', 'ему', 'ии', 'ия', 'ию', 'ие',
         'ой', 'ей', 'ую', 'юю', 'ая', 'яя', 'ое', 'ее', 'ом', 'ем', 'ам',
         'ям', 'ах', 'ях', 'ый', 'ий', 'ым', 'им', 'ы', 'и', 'а', 'я', 'у',
         'ю', 'е', 'о']).