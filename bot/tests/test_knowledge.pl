% Тесты базы знаний робота Deep Station (bot/knowledge.pl).
%
% Проверяются:
%   - добавление фактов (assertz) по разобранным сообщениям сервера и игроков;
%   - удаление фактов (retract) — отключение игрока, смена местоположения;
%   - обновление фактов (retractall + assertz) — повторное состояние помещения;
%   - исправление модели после отказа сервера (ОШИБКА).

:- use_module(library(plunit)).
:- use_module('../knowledge', [
    reset_kb/0,
    update_from_line/1,
    update_from_message/1,
    apply_error/1,
    apply_event/1,
    apply_answer/1,
    set_robot_at/1,
    set_player_at/2,
    add_request/2,
    clear_requests/0,
    known_room/1,
    known_door/3,
    known_pressure/2,
    known_flooding/2,
    known_integrity/2,
    known_leak/2,
    known_pump/2,
    known_resource/2,
    known_robot_at/1,
    known_player_at/2,
    known_request/2
]).
:- use_module('../parser', [parse_line/2, parse_message/2]).

% ---------------------------------------------------------------------------
% Добавление фактов
% ---------------------------------------------------------------------------

:- begin_tests(kb_add).

test(add_room_status_from_line, [cleanup(reset_kb)]) :-
    parse_line("ЛАБОРАТОРИЯ: давление=72, затопление=25, целостность=81, утечка=обнаружена, насос=выключен",
               Term),
    update_from_line(Term),
    known_room(laboratory),
    known_pressure(laboratory, 72),
    known_flooding(laboratory, 25),
    known_integrity(laboratory, 81),
    known_leak(laboratory, true),
    known_pump(laboratory, off).

test(add_resources_from_line, [cleanup(reset_kb)]) :-
    parse_line("РЕСУРСЫ: кислород=90, энергия=45, генератор=исправен, жизнеобеспечение=работает",
               Term),
    update_from_line(Term),
    known_resource(oxygen, 90),
    known_resource(energy, 45),
    known_resource(generator, ok),
    known_resource(life_support, working).

test(add_gate_both_directions, [cleanup(reset_kb)]) :-
    parse_line("ШЛЮЗ: лаборатория-коридор=открыт", Term),
    update_from_line(Term),
    known_room(laboratory),
    known_room(corridor),
    known_door(laboratory, corridor, open),
    known_door(corridor, laboratory, open).

test(add_emergency_leak, [cleanup(reset_kb)]) :-
    parse_line("АВАРИЯ: обнаружена утечка в лаборатории. Уровень опасности: критический.",
               Term),
    update_from_line(Term),
    known_room(laboratory),
    known_leak(laboratory, true).

test(add_emergency_pump_failure, [cleanup(reset_kb)]) :-
    parse_line("АВАРИЯ: обнаружена поломка насоса в машинном отделении. Уровень опасности: высокий.",
               Term),
    update_from_line(Term),
    known_room(engine),
    known_pump(engine, broken).

test(add_robot_location_from_answer, [cleanup(reset_kb)]) :-
    parse_line("ОТВЕТ: вы в лаборатории.", Term),
    update_from_line(Term),
    known_room(laboratory),
    known_robot_at(laboratory).

test(add_player_location_from_answer, [cleanup(reset_kb)]) :-
    parse_line("ОТВЕТ: Иван — в лаборатории (в сети).", Term),
    update_from_line(Term),
    known_room(laboratory),
    known_player_at('Иван', laboratory).

test(add_robot_location_from_player_location_answer, [cleanup(reset_kb)]) :-
    parse_line("ОТВЕТ: ABYSS-ROBOT — в центре управления (в сети).", Term),
    update_from_line(Term),
    known_room(control),
    known_player_at('ABYSS-ROBOT', control),
    known_robot_at(control).

test(add_player_joined, [cleanup(reset_kb)]) :-
    parse_line("СОБЫТИЕ: Иван подключился.", Term),
    update_from_line(Term),
    known_player_at('Иван', unknown).

test(add_player_moved, [cleanup(reset_kb)]) :-
    parse_line("СОБЫТИЕ: Иван перешёл в лабораторию.", Term),
    update_from_line(Term),
    known_room(laboratory),
    known_player_at('Иван', laboratory).

test(add_request_from_message, [cleanup(reset_kb)]) :-
    parse_message("робот, почини утечку в лаборатории", Term),
    update_from_message(Term),
    known_request(repair, laboratory).

test(add_request_deduplicated, [cleanup(reset_kb)]) :-
    add_request(repair, laboratory),
    add_request(repair, laboratory),
    findall(Goal-Room, known_request(Goal, Room), Requests),
    Requests = [repair-laboratory].

test(add_fact_leak_from_message, [cleanup(reset_kb)]) :-
    parse_message("утечка в лаборатории", Term),
    update_from_message(Term),
    known_leak(laboratory, true).

test(add_fact_pump_broken_from_message, [cleanup(reset_kb)]) :-
    parse_message("насос сломан в машинном отделении", Term),
    update_from_message(Term),
    known_pump(engine, broken).

test(add_room_from_fact_message, [cleanup(reset_kb)]) :-
    parse_message("затопление в лаборатории", Term),
    update_from_message(Term),
    known_room(laboratory).

test(add_robot_at_direct, [cleanup(reset_kb)]) :-
    set_robot_at(corridor),
    known_robot_at(corridor).

test(add_player_at_direct, [cleanup(reset_kb)]) :-
    set_player_at('Иван', reactor),
    known_player_at('Иван', reactor).

:- end_tests(kb_add).

% ---------------------------------------------------------------------------
% Удаление фактов
% ---------------------------------------------------------------------------

:- begin_tests(kb_delete).

test(delete_player_on_left, [cleanup(reset_kb)]) :-
    set_player_at('Иван', laboratory),
    apply_event(player_left('Иван')),
    \+ known_player_at('Иван', _).

test(delete_player_on_left_keeps_others, [cleanup(reset_kb)]) :-
    set_player_at('Иван', laboratory),
    set_player_at('Пётр', corridor),
    apply_event(player_left('Иван')),
    \+ known_player_at('Иван', _),
    known_player_at('Пётр', corridor).

test(delete_old_robot_location, [cleanup(reset_kb)]) :-
    set_robot_at(laboratory),
    set_robot_at(corridor),
    known_robot_at(corridor),
    \+ known_robot_at(laboratory).

test(delete_old_player_location, [cleanup(reset_kb)]) :-
    set_player_at('Иван', laboratory),
    set_player_at('Иван', corridor),
    known_player_at('Иван', corridor),
    \+ known_player_at('Иван', laboratory).

test(delete_requests, [cleanup(reset_kb)]) :-
    add_request(repair, laboratory),
    add_request(pump_on, engine),
    clear_requests,
    \+ known_request(_, _).

test(delete_robot_location_on_not_in_room, [cleanup(reset_kb)]) :-
    set_robot_at(laboratory),
    apply_error(not_in_room(laboratory)),
    \+ known_robot_at(laboratory).

test(delete_leak_on_no_leak_error, [cleanup(reset_kb)]) :-
    parse_line("ЛАБОРАТОРИЯ: давление=72, затопление=25, целостность=81, утечка=обнаружена, насос=выключен",
               Term),
    update_from_line(Term),
    known_leak(laboratory, true),
    apply_error(no_leak(laboratory)),
    known_leak(laboratory, false),
    \+ known_leak(laboratory, true).

:- end_tests(kb_delete).

% ---------------------------------------------------------------------------
% Обновление фактов
% ---------------------------------------------------------------------------

:- begin_tests(kb_update).

test(update_room_status_replaces_values, [cleanup(reset_kb)]) :-
    parse_line("ЛАБОРАТОРИЯ: давление=72, затопление=25, целостность=81, утечка=обнаружена, насос=выключен",
               Term1),
    update_from_line(Term1),
    parse_line("ЛАБОРАТОРИЯ: давление=50, затопление=10, целостность=60, утечка=нет, насос=включен",
               Term2),
    update_from_line(Term2),
    known_pressure(laboratory, 50),
    known_flooding(laboratory, 10),
    known_integrity(laboratory, 60),
    known_leak(laboratory, false),
    known_pump(laboratory, on),
    \+ known_pressure(laboratory, 72),
    \+ known_leak(laboratory, true).

test(update_resources_replaces_values, [cleanup(reset_kb)]) :-
    parse_line("РЕСУРСЫ: кислород=90, энергия=45, генератор=исправен, жизнеобеспечение=работает",
               Term1),
    update_from_line(Term1),
    parse_line("РЕСУРСЫ: кислород=80, энергия=30, генератор=сломан, жизнеобеспечение=сломано",
               Term2),
    update_from_line(Term2),
    known_resource(oxygen, 80),
    known_resource(energy, 30),
    known_resource(generator, broken),
    known_resource(life_support, broken),
    \+ known_resource(oxygen, 90).

test(update_gate_state, [cleanup(reset_kb)]) :-
    parse_line("ШЛЮЗ: лаборатория-коридор=открыт", Term1),
    update_from_line(Term1),
    known_door(laboratory, corridor, open),
    parse_line("ШЛЮЗ: лаборатория-коридор=закрыт", Term2),
    update_from_line(Term2),
    known_door(laboratory, corridor, closed),
    known_door(corridor, laboratory, closed),
    \+ known_door(laboratory, corridor, open).

test(update_robot_location, [cleanup(reset_kb)]) :-
    parse_line("ОТВЕТ: вы в лаборатории.", Term1),
    update_from_line(Term1),
    known_robot_at(laboratory),
    parse_line("ОТВЕТ: вы в коридоре.", Term2),
    update_from_line(Term2),
    known_robot_at(corridor),
    \+ known_robot_at(laboratory).

test(update_player_location, [cleanup(reset_kb)]) :-
    parse_line("ОТВЕТ: Иван — в лаборатории (в сети).", Term1),
    update_from_line(Term1),
    known_player_at('Иван', laboratory),
    parse_line("ОТВЕТ: Иван — в коридоре (в сети).", Term2),
    update_from_line(Term2),
    known_player_at('Иван', corridor),
    \+ known_player_at('Иван', laboratory).

test(update_leak_repaired_event, [cleanup(reset_kb)]) :-
    parse_line("АВАРИЯ: обнаружена утечка в лаборатории. Уровень опасности: критический.",
               Term1),
    update_from_line(Term1),
    known_leak(laboratory, true),
    parse_line("СОБЫТИЕ: ABYSS-ROBOT устранил утечку в лаборатории.", Term2),
    update_from_line(Term2),
    known_leak(laboratory, false),
    \+ known_leak(laboratory, true).

test(update_pump_switched_event, [cleanup(reset_kb)]) :-
    parse_line("СОБЫТИЕ: Иван включил насос в машинном отделении.", Term1),
    update_from_line(Term1),
    known_pump(engine, on),
    parse_line("СОБЫТИЕ: Иван выключил насос в машинном отделении.", Term2),
    update_from_line(Term2),
    known_pump(engine, off),
    \+ known_pump(engine, on).

test(update_pump_repaired_answer, [cleanup(reset_kb)]) :-
    parse_line("ЛАБОРАТОРИЯ: давление=50, затопление=10, целостность=60, утечка=нет, насос=сломан",
               Term1),
    update_from_line(Term1),
    known_pump(laboratory, broken),
    parse_line("ОТВЕТ: насос в лаборатории починен.", Term2),
    update_from_line(Term2),
    known_pump(laboratory, off),
    \+ known_pump(laboratory, broken).

test(update_generator_repaired_answer, [cleanup(reset_kb)]) :-
    parse_line("РЕСУРСЫ: кислород=90, энергия=45, генератор=сломан, жизнеобеспечение=работает",
               Term1),
    update_from_line(Term1),
    known_resource(generator, broken),
    parse_line("ОТВЕТ: генератор в лаборатории починен.", Term2),
    update_from_line(Term2),
    known_resource(generator, ok),
    \+ known_resource(generator, broken).

test(update_player_moved_event, [cleanup(reset_kb)]) :-
    set_player_at('Иван', laboratory),
    parse_line("СОБЫТИЕ: Иван перешёл в коридор.", Term),
    update_from_line(Term),
    known_player_at('Иван', corridor),
    \+ known_player_at('Иван', laboratory).

:- end_tests(kb_update).

% ---------------------------------------------------------------------------
% Исправление модели после ошибки сервера
% ---------------------------------------------------------------------------

:- begin_tests(kb_error_correction).

test(correct_leak_after_no_leak_error, [cleanup(reset_kb)]) :-
    parse_line("АВАРИЯ: обнаружена утечка в лаборатории. Уровень опасности: критический.",
               Term),
    update_from_line(Term),
    known_leak(laboratory, true),
    parse_line("ОШИБКА: утечки в лаборатории нет.", ErrorTerm),
    update_from_line(ErrorTerm),
    known_leak(laboratory, false),
    \+ known_leak(laboratory, true).

test(correct_leak_after_nothing_to_repair_error, [cleanup(reset_kb)]) :-
    parse_line("АВАРИЯ: обнаружена утечка в лаборатории. Уровень опасности: критический.",
               Term),
    update_from_line(Term),
    known_leak(laboratory, true),
    parse_line("ОШИБКА: нечего ремонтировать в лаборатории.", ErrorTerm),
    update_from_line(ErrorTerm),
    known_leak(laboratory, false).

test(correct_pump_after_pump_broken_error, [cleanup(reset_kb)]) :-
    parse_line("ЛАБОРАТОРИЯ: давление=72, затопление=25, целостность=81, утечка=нет, насос=включен",
               Term),
    update_from_line(Term),
    known_pump(laboratory, on),
    parse_line("ОШИБКА: насос в лаборатории сломан.", ErrorTerm),
    update_from_line(ErrorTerm),
    known_pump(laboratory, broken),
    \+ known_pump(laboratory, on).

test(correct_pump_after_pump_already_on_error, [cleanup(reset_kb)]) :-
    parse_line("ЛАБОРАТОРИЯ: давление=72, затопление=25, целостность=81, утечка=нет, насос=выключен",
               Term),
    update_from_line(Term),
    known_pump(laboratory, off),
    parse_line("ОШИБКА: насос в лаборатории уже включен.", ErrorTerm),
    update_from_line(ErrorTerm),
    known_pump(laboratory, on),
    \+ known_pump(laboratory, off).

test(correct_pump_after_pump_already_off_error, [cleanup(reset_kb)]) :-
    parse_line("ЛАБОРАТОРИЯ: давление=72, затопление=25, целостность=81, утечка=нет, насос=включен",
               Term),
    update_from_line(Term),
    known_pump(laboratory, on),
    parse_line("ОШИБКА: насос в лаборатории уже выключен.", ErrorTerm),
    update_from_line(ErrorTerm),
    known_pump(laboratory, off),
    \+ known_pump(laboratory, on).

test(correct_pump_after_system_ok_error, [cleanup(reset_kb)]) :-
    parse_line("ЛАБОРАТОРИЯ: давление=72, затопление=25, целостность=81, утечка=нет, насос=сломан",
               Term),
    update_from_line(Term),
    known_pump(laboratory, broken),
    parse_line("ОШИБКА: насос в лаборатории исправен.", ErrorTerm),
    update_from_line(ErrorTerm),
    known_pump(laboratory, off),
    \+ known_pump(laboratory, broken).

test(correct_generator_after_system_ok_error, [cleanup(reset_kb)]) :-
    parse_line("РЕСУРСЫ: кислород=90, энергия=45, генератор=сломан, жизнеобеспечение=работает",
               Term),
    update_from_line(Term),
    known_resource(generator, broken),
    parse_line("ОШИБКА: генератор в лаборатории исправен.", ErrorTerm),
    update_from_line(ErrorTerm),
    known_resource(generator, ok),
    \+ known_resource(generator, broken).

test(correct_life_support_after_system_ok_error, [cleanup(reset_kb)]) :-
    parse_line("РЕСУРСЫ: кислород=90, энергия=45, генератор=исправен, жизнеобеспечение=сломано",
               Term),
    update_from_line(Term),
    known_resource(life_support, broken),
    parse_line("ОШИБКА: жизнеобеспечение в лаборатории исправно.", ErrorTerm),
    update_from_line(ErrorTerm),
    known_resource(life_support, working),
    \+ known_resource(life_support, broken).

test(correct_gate_after_gate_closed_error, [cleanup(reset_kb)]) :-
    parse_line("ШЛЮЗ: лаборатория-коридор=открыт", Term),
    update_from_line(Term),
    known_door(laboratory, corridor, open),
    parse_line("ОШИБКА: шлюз лаборатория-коридор закрыт.", ErrorTerm),
    update_from_line(ErrorTerm),
    known_door(laboratory, corridor, closed),
    known_door(corridor, laboratory, closed),
    \+ known_door(laboratory, corridor, open).

test(correct_gate_after_gate_blocked_error, [cleanup(reset_kb)]) :-
    parse_line("ШЛЮЗ: лаборатория-коридор=открыт", Term),
    update_from_line(Term),
    known_door(laboratory, corridor, open),
    parse_line("ОШИБКА: шлюз коридор-лаборатория недоступен.", ErrorTerm),
    update_from_line(ErrorTerm),
    known_door(laboratory, corridor, blocked),
    known_door(corridor, laboratory, blocked),
    \+ known_door(laboratory, corridor, open).

test(correct_gate_after_gate_already_error, [cleanup(reset_kb)]) :-
    parse_line("ШЛЮЗ: лаборатория-коридор=открыт", Term),
    update_from_line(Term),
    known_door(laboratory, corridor, open),
    parse_line("ОШИБКА: шлюз коридор-лаборатория уже закрыт.", ErrorTerm),
    update_from_line(ErrorTerm),
    known_door(laboratory, corridor, closed),
    \+ known_door(laboratory, corridor, open).

test(correct_gate_after_no_passage_error, [cleanup(reset_kb)]) :-
    parse_line("ШЛЮЗ: лаборатория-коридор=открыт", Term),
    update_from_line(Term),
    known_door(laboratory, corridor, open),
    parse_line("ОШИБКА: перехода центр управления-лаборатория нет.", ErrorTerm),
    update_from_line(ErrorTerm),
    known_door(control, laboratory, blocked),
    known_door(laboratory, control, blocked).

test(correct_robot_location_after_already_here_error, [cleanup(reset_kb)]) :-
    set_robot_at(corridor),
    parse_line("ОШИБКА: вы уже в лаборатории.", ErrorTerm),
    update_from_line(ErrorTerm),
    known_robot_at(laboratory),
    \+ known_robot_at(corridor).

test(correct_robot_location_after_not_in_room_error, [cleanup(reset_kb)]) :-
    set_robot_at(laboratory),
    parse_line("ОШИБКА: вы не в лаборатории.", ErrorTerm),
    update_from_line(ErrorTerm),
    \+ known_robot_at(laboratory).

test(correct_after_error_then_new_status, [cleanup(reset_kb)]) :-
    parse_line("АВАРИЯ: обнаружена утечка в лаборатории. Уровень опасности: критический.",
               Term1),
    update_from_line(Term1),
    known_leak(laboratory, true),
    parse_line("ОШИБКА: утечки в лаборатории нет.", ErrorTerm),
    update_from_line(ErrorTerm),
    known_leak(laboratory, false),
    parse_line("ЛАБОРАТОРИЯ: давление=72, затопление=25, целостность=81, утечка=обнаружена, насос=выключен",
               Term2),
    update_from_line(Term2),
    known_leak(laboratory, true),
    known_pressure(laboratory, 72).

:- end_tests(kb_error_correction).

% ---------------------------------------------------------------------------
% Сброс базы знаний
% ---------------------------------------------------------------------------

:- begin_tests(kb_reset).

test(reset_clears_everything, [cleanup(reset_kb)]) :-
    parse_line("ЛАБОРАТОРИЯ: давление=72, затопление=25, целостность=81, утечка=обнаружена, насос=выключен",
               Term),
    update_from_line(Term),
    set_robot_at(laboratory),
    set_player_at('Иван', laboratory),
    add_request(repair, laboratory),
    reset_kb,
    \+ known_room(_),
    \+ known_door(_, _, _),
    \+ known_pressure(_, _),
    \+ known_flooding(_, _),
    \+ known_integrity(_, _),
    \+ known_leak(_, _),
    \+ known_pump(_, _),
    \+ known_resource(_, _),
    \+ known_robot_at(_),
    \+ known_player_at(_, _),
    \+ known_request(_, _).

:- end_tests(kb_reset).
