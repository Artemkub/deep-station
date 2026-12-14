% Тесты планировщика робота Deep Station (bot/planner.pl).
%
% Проверяются:
%   - приоритеты задач a–f (критические утечки в жизненно важных помещениях,
%     угроза затопления, жизнеобеспечение, электроснабжение, менее критичные
%     неисправности, осмотр неизвестных помещений);
%   - выбор задачи при нескольких одновременных авариях;
%   - учёт опасности, доступности маршрута, расстояния и ресурсов;
%   - проверка условий по фактам бота (не отправлять заведомо невозможное);
%   - генерация команд на русском языке.

:- use_module(library(plunit)).
:- use_module('../planner', [
    plan/1,
    plan_command/2,
    task_priority/2,
    task_room/2,
    route/3,
    can_execute/1,
    vital_room/1,
    command_text/2
]).
:- use_module('../knowledge', [
    reset_kb/0,
    update_from_line/1,
    apply_error/1,
    set_robot_at/1,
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
    known_request/2
]).
:- use_module('../parser', [parse_line/2]).

% Вспомогательные предикаты для тестов.

% set_room(+Room, +Pressure, +Flooding, +Integrity, +Leak, +Pump)
set_room(Room, Pressure, Flooding, Integrity, Leak, Pump) :-
    format(atom(Line),
           '~w: давление=~w, затопление=~w, целостность=~w, утечка=~w, насос=~w',
           [Room, Pressure, Flooding, Integrity, Leak, Pump]),
    parse_line(Line, Term),
    update_from_line(Term).

% set_resources(+Oxygen, +Energy, +Generator, +LifeSupport)
set_resources(Oxygen, Energy, Generator, LifeSupport) :-
    format(atom(Line),
           'РЕСУРСЫ: кислород=~w, энергия=~w, генератор=~w, жизнеобеспечение=~w',
           [Oxygen, Energy, Generator, LifeSupport]),
    parse_line(Line, Term),
    update_from_line(Term).

% set_gate(+A, +B, +State) — A и B — названия помещений в именительном падеже.
set_gate(A, B, State) :-
    format(atom(Line), 'ШЛЮЗ: ~w-~w=~w', [A, B, State]),
    parse_line(Line, Term),
    update_from_line(Term).

% ---------------------------------------------------------------------------
% Приоритеты задач
% ---------------------------------------------------------------------------

:- begin_tests(planner_priority).

test(critical_leak_vital_is_highest) :-
    task_priority(repair_leak(reactor), 1),
    task_priority(repair_leak(life_support), 1),
    task_priority(repair_leak(control), 1).

test(non_vital_leak_is_second) :-
    task_priority(repair_leak(laboratory), 2),
    task_priority(repair_leak(engine), 2).

test(flooding_threat_is_second) :-
    task_priority(pump_on(laboratory), 2),
    task_priority(repair_pump(engine), 2).

test(life_support_is_third) :-
    task_priority(repair_life_support, 3).

test(power_is_fourth) :-
    task_priority(repair_generator, 4).

test(minor_fault_is_fifth) :-
    task_priority(repair_integrity(laboratory), 5).

test(inspect_unknown_is_sixth) :-
    task_priority(inspect(storage), 6).

test(priority_order_is_descending) :-
    task_priority(repair_leak(reactor), P1),
    task_priority(repair_leak(laboratory), P2),
    task_priority(repair_life_support, P3),
    task_priority(repair_generator, P4),
    task_priority(repair_integrity(laboratory), P5),
    task_priority(inspect(storage), P6),
    P1 < P2, P2 < P3, P3 < P4, P4 < P5, P5 < P6.

test(vital_rooms) :-
    vital_room(control),
    vital_room(reactor),
    vital_room(life_support),
    \+ vital_room(laboratory),
    \+ vital_room(engine).

:- end_tests(planner_priority).

% ---------------------------------------------------------------------------
% Маршруты
% ---------------------------------------------------------------------------

:- begin_tests(planner_route).

test(direct_route, [cleanup(reset_kb)]) :-
    set_gate('коридор', 'лаборатория', 'открыт'),
    route(corridor, laboratory, [corridor, laboratory]).

test(two_step_route, [cleanup(reset_kb)]) :-
    set_gate('коридор', 'лаборатория', 'открыт'),
    set_gate('коридор', 'реакторная', 'открыт'),
    route(laboratory, reactor, [laboratory, corridor, reactor]).

test(closed_gate_blocks_route, [cleanup(reset_kb)]) :-
    set_gate('коридор', 'лаборатория', 'закрыт'),
    \+ route(corridor, laboratory, _).

test(blocked_gate_blocks_route, [cleanup(reset_kb)]) :-
    set_gate('коридор', 'лаборатория', 'недоступен'),
    \+ route(corridor, laboratory, _).

test(no_route_between_disconnected, [cleanup(reset_kb)]) :-
    set_gate('коридор', 'лаборатория', 'открыт'),
    \+ route(laboratory, reactor, _).

:- end_tests(planner_route).

% ---------------------------------------------------------------------------
% Проверка условий (не отправлять заведомо невозможное)
% ---------------------------------------------------------------------------

:- begin_tests(planner_can_execute).

test(repair_leak_requires_known_leak, [cleanup(reset_kb)]) :-
    set_room('лаборатория', 100, 0, 100, 'нет', 'выключен'),
    \+ can_execute(repair_leak(laboratory)),
    set_room('лаборатория', 100, 0, 100, 'обнаружена', 'выключен'),
    can_execute(repair_leak(laboratory)).

test(pump_on_requires_off_and_flooding, [cleanup(reset_kb)]) :-
    set_room('лаборатория', 100, 0, 100, 'нет', 'выключен'),
    \+ can_execute(pump_on(laboratory)),
    set_room('лаборатория', 100, 30, 100, 'нет', 'выключен'),
    can_execute(pump_on(laboratory)).

test(pump_on_not_when_broken, [cleanup(reset_kb)]) :-
    set_room('лаборатория', 100, 30, 100, 'нет', 'сломан'),
    \+ can_execute(pump_on(laboratory)).

test(repair_pump_requires_broken, [cleanup(reset_kb)]) :-
    set_room('машинное отделение', 100, 0, 100, 'нет', 'выключен'),
    \+ can_execute(repair_pump(engine)),
    set_room('машинное отделение', 100, 0, 100, 'нет', 'сломан'),
    can_execute(repair_pump(engine)).

test(repair_life_support_requires_broken, [cleanup(reset_kb)]) :-
    set_resources(100, 100, 'исправен', 'работает'),
    \+ can_execute(repair_life_support),
    set_resources(100, 100, 'исправен', 'сломано'),
    can_execute(repair_life_support).

test(repair_generator_requires_broken, [cleanup(reset_kb)]) :-
    set_resources(100, 100, 'исправен', 'работает'),
    \+ can_execute(repair_generator),
    set_resources(100, 100, 'сломан', 'работает'),
    can_execute(repair_generator).

test(move_requires_open_route_and_not_here, [cleanup(reset_kb)]) :-
    set_gate('коридор', 'лаборатория', 'открыт'),
    set_robot_at(corridor),
    can_execute(move(laboratory)),
    \+ can_execute(move(corridor)),
    set_gate('коридор', 'лаборатория', 'закрыт'),
    \+ can_execute(move(laboratory)).

test(open_gate_requires_closed, [cleanup(reset_kb)]) :-
    set_gate('коридор', 'лаборатория', 'открыт'),
    \+ can_execute(open_gate(corridor, laboratory)),
    set_gate('коридор', 'лаборатория', 'закрыт'),
    can_execute(open_gate(corridor, laboratory)).

test(open_gate_not_when_blocked, [cleanup(reset_kb)]) :-
    set_gate('коридор', 'лаборатория', 'недоступен'),
    \+ can_execute(open_gate(corridor, laboratory)).

:- end_tests(planner_can_execute).

% ---------------------------------------------------------------------------
% Выбор задачи при нескольких одновременных авариях
% ---------------------------------------------------------------------------

:- begin_tests(planner_selection).

% Критическая утечка в жизненно важном помещении важнее утечки в
% лаборатории и поломки насоса.
test(critical_vital_leak_beats_others, [cleanup(reset_kb)]) :-
    set_room('реакторная', 100, 0, 100, 'обнаружена', 'выключен'),
    set_room('лаборатория', 100, 30, 100, 'обнаружена', 'выключен'),
    set_room('машинное отделение', 100, 0, 100, 'нет', 'сломан'),
    set_robot_at(corridor),
    set_gate('коридор', 'реакторная', 'открыт'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    set_gate('коридор', 'машинное отделение', 'открыт'),
    plan(Task),
    Task == repair_leak(reactor).

% Угроза затопления важнее жизнеобеспечения.
test(flooding_beats_life_support, [cleanup(reset_kb)]) :-
    set_room('лаборатория', 100, 50, 100, 'нет', 'выключен'),
    set_resources(100, 100, 'исправен', 'сломано'),
    set_robot_at(corridor),
    set_gate('коридор', 'лаборатория', 'открыт'),
    plan(Task),
    Task == pump_on(laboratory).

% Жизнеобеспечение важнее электроснабжения.
test(life_support_beats_generator, [cleanup(reset_kb)]) :-
    set_resources(100, 100, 'сломан', 'сломано'),
    set_robot_at(corridor),
    set_gate('коридор', 'отсек жизнеобеспечения', 'открыт'),
    set_gate('коридор', 'реакторная', 'открыт'),
    plan(Task),
    Task == repair_life_support.

% Электроснабжение важнее менее критичной неисправности.
test(generator_beats_minor_fault, [cleanup(reset_kb)]) :-
    set_resources(100, 100, 'сломан', 'работает'),
    set_room('лаборатория', 100, 0, 40, 'нет', 'выключен'),
    set_robot_at(corridor),
    set_gate('коридор', 'реакторная', 'открыт'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    plan(Task),
    Task == repair_generator.

% Менее критичная неисправность важнее осмотра неизвестного помещения.
test(minor_fault_beats_inspect, [cleanup(reset_kb)]) :-
    set_room('лаборатория', 100, 0, 40, 'нет', 'выключен'),
    set_room('склад', 100, 0, 100, 'нет', 'выключен'),
    set_robot_at(corridor),
    set_gate('коридор', 'лаборатория', 'открыт'),
    set_gate('коридор', 'склад', 'открыт'),
    plan(Task),
    Task == repair_integrity(laboratory).

% Если срочных задач нет — осматриваем неизвестное помещение.
% Склад известен только по шлюзу (статуса ещё нет) — его и осматриваем.
test(inspect_unknown_when_no_urgent, [cleanup(reset_kb)]) :-
    set_room('коридор', 100, 0, 100, 'нет', 'выключен'),
    set_gate('коридор', 'склад', 'открыт'),
    set_robot_at(corridor),
    plan(Task),
    Task == inspect(storage).

% При равном приоритете выбирается более близкая задача.
test(closer_task_wins_on_tie, [cleanup(reset_kb)]) :-
    set_room('лаборатория', 100, 0, 100, 'обнаружена', 'выключен'),
    set_room('машинное отделение', 100, 0, 100, 'обнаружена', 'выключен'),
    set_robot_at(corridor),
    set_gate('коридор', 'лаборатория', 'открыт'),
    set_gate('коридор', 'реакторная', 'открыт'),
    set_gate('реакторная', 'машинное отделение', 'открыт'),
    plan(Task),
    Task == repair_leak(laboratory).

% Недоступная задача (закрытый шлюз) не выбирается, если есть доступная.
test(unreachable_task_skipped, [cleanup(reset_kb)]) :-
    set_room('реакторная', 100, 0, 100, 'обнаружена', 'выключен'),
    set_room('лаборатория', 100, 0, 100, 'обнаружена', 'выключен'),
    set_robot_at(corridor),
    set_gate('коридор', 'реакторная', 'закрыт'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    plan(Task),
    Task == repair_leak(laboratory).

% Просьба игрока учитывается, если нет срочных задач.
test(request_used_when_no_urgent, [cleanup(reset_kb)]) :-
    set_room('коридор', 100, 0, 100, 'нет', 'выключен'),
    set_room('лаборатория', 100, 0, 100, 'нет', 'выключен'),
    set_robot_at(corridor),
    set_gate('коридор', 'лаборатория', 'открыт'),
    add_request(inspect, laboratory),
    plan(Task),
    Task == request(inspect, laboratory).

:- end_tests(planner_selection).

% ---------------------------------------------------------------------------
% Генерация команд
% ---------------------------------------------------------------------------

:- begin_tests(planner_commands).

test(repair_leak_command) :-
    command_text(repair_leak(laboratory), Command),
    atom_string(Command, "отремонтируй утечку в лаборатории").

test(pump_on_command) :-
    command_text(pump_on(engine), Command),
    atom_string(Command, "включи насос в машинном отделении").

test(repair_pump_command) :-
    command_text(repair_pump(engine), Command),
    atom_string(Command, "отремонтируй насос в машинном отделении").

test(repair_life_support_command) :-
    command_text(repair_life_support, Command),
    atom_string(Command, "отремонтируй жизнеобеспечение").

test(repair_generator_command) :-
    command_text(repair_generator, Command),
    atom_string(Command, "отремонтируй генератор").

test(move_command) :-
    command_text(move(laboratory), Command),
    atom_string(Command, "перейди в лабораторию").

test(open_gate_command) :-
    command_text(open_gate(corridor, laboratory), Command),
    atom_string(Command, "открой шлюз коридор-лаборатория").

test(inspect_command) :-
    command_text(inspect(storage), Command),
    atom_string(Command, "осмотри на складе").

test(plan_command_returns_task_and_command, [cleanup(reset_kb)]) :-
    set_room('лаборатория', 100, 0, 100, 'обнаружена', 'выключен'),
    set_robot_at(corridor),
    set_gate('коридор', 'лаборатория', 'открыт'),
    plan_command(Task, Command),
    Task == repair_leak(laboratory),
    atom_string(Command, "отремонтируй утечку в лаборатории").

:- end_tests(planner_commands).
