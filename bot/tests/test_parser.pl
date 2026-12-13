% Тесты DCG-грамматик робота Deep Station.
%
% На каждый образец строки из задачи 2 (server/test/deep_station/protocol_test.clj)
% есть тест plunit. Дополнительно проверяются разбор сообщений игроков
% (цели и факты) и строки протокола, не вошедшие в образцы задачи 2.

:- use_module(library(plunit)).
:- use_module('../parser', [parse_line/2, parse_message/2, tokens/2, stem/2]).

% ---------------------------------------------------------------------------
% АВАРИЯ
% ---------------------------------------------------------------------------

:- begin_tests(parser_emergency).

test(leak_critical) :-
    parse_line("АВАРИЯ: обнаружена утечка в лаборатории. Уровень опасности: критический.",
               emergency(leak, laboratory, critical)).

test(pump_failure_high) :-
    parse_line("АВАРИЯ: обнаружена поломка насоса в машинном отделении. Уровень опасности: высокий.",
               emergency(pump_failure, engine, high)).

test(generator_failure_medium) :-
    parse_line("АВАРИЯ: обнаружена поломка генератора в реакторной. Уровень опасности: средний.",
               emergency(generator_failure, reactor, medium)).

test(life_support_failure_low) :-
    parse_line("АВАРИЯ: обнаружена поломка жизнеобеспечения в отсеке жизнеобеспечения. Уровень опасности: низкий.",
               emergency(life_support_failure, life_support, low)).

:- end_tests(parser_emergency).

% ---------------------------------------------------------------------------
% Состояние помещения
% ---------------------------------------------------------------------------

:- begin_tests(parser_room_status).

test(laboratory) :-
    parse_line("ЛАБОРАТОРИЯ: давление=72, затопление=25, целостность=81, утечка=обнаружена, насос=выключен",
               room_status(laboratory,
                           [pressure(72), flooding(25), integrity(81),
                            leak(true), pump(off)])).

test(engine) :-
    parse_line("МАШИННОЕ ОТДЕЛЕНИЕ: давление=100, затопление=0, целостность=100, утечка=нет, насос=включен",
               room_status(engine,
                           [pressure(100), flooding(0), integrity(100),
                            leak(false), pump(on)])).

test(pump_broken) :-
    parse_line("ЛАБОРАТОРИЯ: давление=50, затопление=10, целостность=60, утечка=нет, насос=сломан",
               room_status(laboratory,
                           [pressure(50), flooding(10), integrity(60),
                            leak(false), pump(broken)])).

:- end_tests(parser_room_status).

% ---------------------------------------------------------------------------
% Ресурсы
% ---------------------------------------------------------------------------

:- begin_tests(parser_resources).

test(resources) :-
    parse_line("РЕСУРСЫ: кислород=80, энергия=45, генератор=исправен, жизнеобеспечение=работает",
               resources([oxygen(80), energy(45), generator(ok), life_support(working)])).

test(resources_broken) :-
    parse_line("РЕСУРСЫ: кислород=10, энергия=0, генератор=сломан, жизнеобеспечение=сломано",
               resources([oxygen(10), energy(0), generator(broken), life_support(broken)])).

:- end_tests(parser_resources).

% ---------------------------------------------------------------------------
% Шлюз
% ---------------------------------------------------------------------------

:- begin_tests(parser_gate).

test(closed) :-
    parse_line("ШЛЮЗ: лаборатория-коридор=закрыт",
               gate(laboratory, corridor, closed)).

test(blocked) :-
    parse_line("ШЛЮЗ: лаборатория-коридор=недоступен",
               gate(laboratory, corridor, blocked)).

test(open) :-
    parse_line("ШЛЮЗ: коридор-лаборатория=открыт",
               gate(corridor, laboratory, open)).

:- end_tests(parser_gate).

% ---------------------------------------------------------------------------
% СОБЫТИЕ
% ---------------------------------------------------------------------------

:- begin_tests(parser_event).

test(player_joined) :-
    parse_line("СОБЫТИЕ: Иван подключился.", player_joined('Иван')).

test(player_left) :-
    parse_line("СОБЫТИЕ: Иван отключился.", player_left('Иван')).

test(player_moved_lab) :-
    parse_line("СОБЫТИЕ: Иван перешёл в лабораторию.",
               player_moved('Иван', laboratory)).

test(player_moved_storage) :-
    parse_line("СОБЫТИЕ: Иван перешёл на склад.",
               player_moved('Иван', storage)).

test(gate_closed) :-
    parse_line("СОБЫТИЕ: Иван закрыл шлюз лаборатория-коридор.",
               gate_changed('Иван', laboratory, corridor, closed)).

test(gate_open) :-
    parse_line("СОБЫТИЕ: Иван открыл шлюз лаборатория-коридор.",
               gate_changed('Иван', laboratory, corridor, open)).

test(leak_repaired) :-
    parse_line("СОБЫТИЕ: ABYSS-ROBOT устранил утечку в лаборатории.",
               leak_repaired('ABYSS-ROBOT', laboratory)).

test(pump_on) :-
    parse_line("СОБЫТИЕ: Иван включил насос в машинном отделении.",
               pump_switched('Иван', engine, true)).

test(pump_off) :-
    parse_line("СОБЫТИЕ: Иван выключил насос в машинном отделении.",
               pump_switched('Иван', engine, false)).

test(system_repaired) :-
    parse_line("СОБЫТИЕ: Иван починил насос в машинном отделении.",
               system_repaired('Иван', pump, engine)).

test(energy_to_pump) :-
    parse_line("СОБЫТИЕ: Иван направил 20 энергии на насос в лаборатории.",
               energy_transferred('Иван', 20, pump, laboratory)).

test(energy_to_life_support) :-
    parse_line("СОБЫТИЕ: Иван направил 20 энергии на жизнеобеспечение.",
               energy_transferred('Иван', 20, life_support, none)).

:- end_tests(parser_event).

% ---------------------------------------------------------------------------
% ОТВЕТ
% ---------------------------------------------------------------------------

:- begin_tests(parser_answer).

test(location_lab) :-
    parse_line("ОТВЕТ: вы в лаборатории.", location(laboratory)).

test(location_storage) :-
    parse_line("ОТВЕТ: вы на складе.", location(storage)).

test(welcome) :-
    parse_line("ОТВЕТ: станция ABYSS-9 на связи. Введите имя.", welcome).

test(logged_in_new) :-
    parse_line("ОТВЕТ: вы вошли как Иван. Вы в центре управления.",
               logged_in('Иван', control, false)).

test(logged_in_resumed) :-
    parse_line("ОТВЕТ: с возвращением, Иван. Вы в лаборатории.",
               logged_in('Иван', laboratory, true)).

test(goodbye) :-
    parse_line("ОТВЕТ: связь завершена.", goodbye).

test(player_location_online) :-
    parse_line("ОТВЕТ: Иван — в лаборатории (в сети).",
               player_location('Иван', laboratory, true)).

test(player_location_offline) :-
    parse_line("ОТВЕТ: Робот — в коридоре (не в сети).",
               player_location('Робот', corridor, false)).

test(gate_answer) :-
    parse_line("ОТВЕТ: шлюз коридор-лаборатория закрыт.",
               gate(corridor, laboratory, closed)).

test(repaired_leak) :-
    parse_line("ОТВЕТ: утечка в лаборатории устранена.",
               repaired(leak, laboratory)).

test(repaired_pump) :-
    parse_line("ОТВЕТ: насос в лаборатории починен.",
               repaired(pump, laboratory)).

test(pump_answer_on) :-
    parse_line("ОТВЕТ: насос в лаборатории включен.",
               pump_switched(laboratory, true)).

test(energy_answer) :-
    parse_line("ОТВЕТ: 20 энергии направлено на насос в лаборатории.",
               energy_transferred(20, pump, laboratory)).

test(no_emergencies) :-
    parse_line("ОТВЕТ: действующих аварий нет.", no_emergencies).

test(help_header) :-
    parse_line("ОТВЕТ: доступные команды:", help_header).

test(help_line) :-
    parse_line("ОТВЕТ: осмотри станцию — все помещения, шлюзы и местоположения",
               help_line("осмотри станцию — все помещения, шлюзы и местоположения")).

:- end_tests(parser_answer).

% ---------------------------------------------------------------------------
% ОШИБКА
% ---------------------------------------------------------------------------

:- begin_tests(parser_error).

test(gate_closed) :-
    parse_line("ОШИБКА: шлюз лаборатория-коридор закрыт.",
               gate_closed(laboratory, corridor)).

test(not_in_room) :-
    parse_line("ОШИБКА: вы не в лаборатории.", not_in_room(laboratory)).

test(not_enough_energy) :-
    parse_line("ОШИБКА: недостаточно энергии.", not_enough_energy).

test(unknown_command) :-
    parse_line("ОШИБКА: команда не распознана. Наберите «помощь».",
               unknown_command).

test(unknown_command_hint) :-
    parse_line("ОШИБКА: команда не распознана. Возможно, вы имели в виду «перейди в лабораторию».",
               unknown_command("перейди в лабораторию")).

test(incomplete_command) :-
    parse_line("ОШИБКА: команда неполная. Например: «перейди в лабораторию».",
               incomplete_command("перейди в лабораторию")).

test(name_taken) :-
    parse_line("ОШИБКА: имя Иван уже занято.", name_taken('Иван')).

test(invalid_name) :-
    parse_line("ОШИБКА: имя — от 1 до 32 букв, цифр, дефисов или подчёркиваний.",
               invalid_name).

test(line_too_long) :-
    parse_line("ОШИБКА: слишком длинная строка.", line_too_long).

test(bad_encoding) :-
    parse_line("ОШИБКА: строка не в кодировке UTF-8.", bad_encoding).

test(game_over) :-
    parse_line("ОШИБКА: игра окончена.", game_over).

test(unsupported_command) :-
    parse_line("ОШИБКА: команда пока не поддерживается.", unsupported_command).

test(no_such_player) :-
    parse_line("ОШИБКА: игрок Ивану не найден.", no_such_player('Ивану')).

test(no_passage) :-
    parse_line("ОШИБКА: перехода центр управления-лаборатория нет.",
               no_passage(control, laboratory)).

test(gate_blocked) :-
    parse_line("ОШИБКА: шлюз коридор-лаборатория недоступен.",
               gate_blocked(corridor, laboratory)).

test(gate_already) :-
    parse_line("ОШИБКА: шлюз коридор-лаборатория уже закрыт.",
               gate_already(corridor, laboratory, closed)).

test(already_here) :-
    parse_line("ОШИБКА: вы уже в лаборатории.", already_here(laboratory)).

test(room_unavailable) :-
    parse_line("ОШИБКА: лаборатория недоступна: сильное затопление.",
               room_unavailable(laboratory)).

test(nothing_to_repair) :-
    parse_line("ОШИБКА: нечего ремонтировать в лаборатории.",
               nothing_to_repair(laboratory)).

test(no_leak) :-
    parse_line("ОШИБКА: утечки в лаборатории нет.", no_leak(laboratory)).

test(system_ok) :-
    parse_line("ОШИБКА: насос в лаборатории исправен.",
               system_ok(pump, laboratory)).

test(pump_broken) :-
    parse_line("ОШИБКА: насос в лаборатории сломан.", pump_broken(laboratory)).

test(pump_already) :-
    parse_line("ОШИБКА: насос в лаборатории уже включен.",
               pump_already(laboratory, true)).

test(energy_target) :-
    parse_line("ОШИБКА: энергию можно направить только на насос или жизнеобеспечение.",
               energy_target).

:- end_tests(parser_error).

% ---------------------------------------------------------------------------
% ЧАТ
% ---------------------------------------------------------------------------

:- begin_tests(parser_chat).

test(chat) :-
    parse_line("ЧАТ: Иван: робот, почини утечку в лаборатории",
               chat('Иван', "робот, почини утечку в лаборатории")).

test(chat_empty_text) :-
    parse_line("ЧАТ: Иван: ", chat('Иван', "")).

:- end_tests(parser_chat).

% ---------------------------------------------------------------------------
% ИГРА
% ---------------------------------------------------------------------------

:- begin_tests(parser_game).

test(victory) :-
    parse_line("ИГРА: победа.", victory).

test(defeat_oxygen) :-
    parse_line("ИГРА: поражение: кислород исчерпан.", defeat(oxygen)).

test(defeat_room_lost) :-
    parse_line("ИГРА: поражение: потеряно помещение лаборатория.",
               defeat(room_lost(laboratory))).

test(defeat_systems) :-
    parse_line("ИГРА: поражение: системы станции не поддерживаются.",
               defeat(systems)).

:- end_tests(parser_game).

% ---------------------------------------------------------------------------
% Сообщения игроков: цели и факты
% ---------------------------------------------------------------------------

:- begin_tests(parser_message).

test(request_repair) :-
    parse_message("робот, почини утечку в лаборатории",
                  request(repair, laboratory)).

test(request_repair_no_address) :-
    parse_message("почини утечку в лаборатории",
                  request(repair, laboratory)).

test(request_pump_on) :-
    parse_message("включи насос в машинном отделении",
                  request(pump_on, engine)).

test(request_pump_off) :-
    parse_message("выключи насос в машинном отделении",
                  request(pump_off, engine)).

test(request_open_gate) :-
    parse_message("открой шлюз лаборатория-коридор",
                  request(open_gate, gate(laboratory, corridor))).

test(request_close_gate) :-
    parse_message("закрой шлюз лаборатория-коридор",
                  request(close_gate, gate(laboratory, corridor))).

test(request_move) :-
    parse_message("перейди в лабораторию", request(move, laboratory)).

test(request_resources) :-
    parse_message("покажи ресурсы", request(resources, none)).

test(request_emergencies) :-
    parse_message("покажи аварии", request(emergencies, none)).

test(request_inspect) :-
    parse_message("осмотри лабораторию", request(inspect, laboratory)).

test(fact_leak) :-
    parse_message("утечка в лаборатории", fact(leak, laboratory)).

test(fact_pump_broken) :-
    parse_message("насос сломан в машинном отделении",
                  fact(pump_broken, engine)).

test(fact_pump_off) :-
    parse_message("насос выключен в машинном отделении",
                  fact(pump_off, engine)).

test(fact_pump_on) :-
    parse_message("насос включен в машинном отделении",
                  fact(pump_on, engine)).

test(fact_flooding) :-
    parse_message("затопление в лаборатории", fact(flooding, laboratory)).

test(fact_pressure) :-
    parse_message("давление в лаборатории", fact(pressure, laboratory)).

test(fact_integrity) :-
    parse_message("целостность в лаборатории", fact(integrity, laboratory)).

test(unknown_message_fails) :-
    \+ parse_message("просто болтовня", _).

:- end_tests(parser_message).

% ---------------------------------------------------------------------------
% Нормализация слов
% ---------------------------------------------------------------------------

:- begin_tests(parser_tokens).

test(tokens_lowercase) :-
    tokens("Перейди В Лабораторию!", ['перейди', 'в', 'лабораторию']).

test(tokens_yo) :-
    tokens("перешёл", ['перешел']).

test(tokens_fillers) :-
    tokens("пожалуйста почини срочно утечку", ['почини', 'утечку']).

test(stem_laboratory) :-
    stem('лаборатории', 'лаборатор').

test(stem_short_word) :-
    stem('дом', 'дом').

:- end_tests(parser_tokens).
