% Тесты автономного цикла робота Deep Station (bot/loop.pl).
%
% Проверяются:
%   - чтение строк и обновление базы знаний (drain/0);
%   - начальный осмотр станции (initial_inspect/0);
%   - выбор действия по базе знаний (decide/1): осмотр, задача, шаг
%     маршрута A*, открытие закрытого шлюза, ожидание;
%   - генерация текста команд (action_command/2);
%   - выполнение действия и обработка ответа (execute/1);
%   - полный шаг цикла (step/1);
%   - сквозной сценарий: бот сам находит и устраняет утечку.

:- use_module(library(plunit)).
:- use_module('../loop', [
    step/1,
    drain/0,
    decide/1,
    execute/1,
    initial_inspect/0,
    set_transport/2,
    reset_transport/0,
    action_command/2,
    next_move/3
]).
:- use_module('../knowledge', [
    reset_kb/0,
    update_from_line/1,
    known_room/1,
    known_door/3,
    known_leak/2,
    known_flooding/2,
    known_pump/2,
    known_robot_at/1
]).
:- use_module('../parser', [parse_line/2]).

% ---------------------------------------------------------------------------
% Вспомогательные предикаты
% ---------------------------------------------------------------------------

% loop_set_room(+Room, +Pressure, +Flooding, +Integrity, +Leak, +Pump)
%
% Room — идентификатор помещения (laboratory, corridor, ...).
loop_set_room(Room, Pressure, Flooding, Integrity, Leak, Pump) :-
    room_name(Room, Name),
    format(atom(Line),
           '~w: давление=~w, затопление=~w, целостность=~w, утечка=~w, насос=~w',
           [Name, Pressure, Flooding, Integrity, Leak, Pump]),
    parse_line(Line, Term),
    update_from_line(Term).

% room_name(+Id, -Name) — название помещения в именительном падеже.
room_name(control, 'центр управления').
room_name(corridor, 'коридор').
room_name(reactor, 'реакторная').
room_name(life_support, 'отсек жизнеобеспечения').
room_name(laboratory, 'лаборатория').
room_name(medical, 'медицинский отсек').
room_name(storage, 'склад').
room_name(airlock, 'шлюз').
room_name(engine, 'машинное отделение').

% loop_set_gate(+A, +B, +State) — A и B — названия помещений в именительном падеже.
loop_set_gate(A, B, State) :-
    format(atom(Line), 'ШЛЮЗ: ~w-~w=~w', [A, B, State]),
    parse_line(Line, Term),
    update_from_line(Term).

% loop_set_robot(+Room) — робот в помещении (через ответ сервера).
loop_set_robot(Room) :-
    format(atom(Line), 'ОТВЕТ: вы ~w.', [Room]),
    parse_line(Line, Term),
    update_from_line(Term).

% loop_set_emergency(+Kind, +Room, +Level) — строка АВАРИЯ.
loop_set_emergency(Kind, Room, Level) :-
    format(atom(Line),
           'АВАРИЯ: обнаружена ~w ~w. Уровень опасности: ~w.',
           [Kind, Room, Level]),
    parse_line(Line, Term),
    update_from_line(Term).

% loop_set_resources(+Oxygen, +Energy, +Generator, +LifeSupport)
loop_set_resources(Oxygen, Energy, Generator, LifeSupport) :-
    format(atom(Line),
           'РЕСУРСЫ: кислород=~w, энергия=~w, генератор=~w, жизнеобеспечение=~w',
           [Oxygen, Energy, Generator, LifeSupport]),
    parse_line(Line, Term),
    update_from_line(Term).

% ---------------------------------------------------------------------------
% Имитация транспорта
% ---------------------------------------------------------------------------

% Транспорт хранит очередь входящих строк и журнал отправленных команд.
:- dynamic inbox/1.
:- dynamic sent/1.
:- dynamic responder/2.

% inbox_push(+Line) — положить строку во входящую очередь.
inbox_push(Line) :-
    assertz(inbox(Line)).

% inbox_clear/0 — очистить очередь и журнал.
inbox_clear :-
    retractall(inbox(_)),
    retractall(sent(_)),
    retractall(responder(_, _)).

% fake_send(+Text) — записать отправленную команду в журнал и, если
% задан ответчик, положить ответ сервера во входящую очередь.
fake_send(Text) :-
    assertz(sent(Text)),
    (   responder(Command, Reply),
        Command == Text
    ->  inbox_push(Reply)
    ;   true
    ).

% fake_read(-Line) — взять строку из очереди (неудача, если пусто).
fake_read(Line) :-
    retract(inbox(Line)).

% respond(+Command, +Reply) — сервер отвечает на команду строкой Reply.
respond(Command, Reply) :-
    assertz(responder(Command, Reply)).

% setup_fake/0 — установить имитацию транспорта и очистить состояние.
setup_fake :-
    inbox_clear,
    set_transport(fake_send, fake_read).

% cleanup_fake/0 — вернуть транспорт по умолчанию и очистить состояние.
cleanup_fake :-
    inbox_clear,
    reset_transport.

% sent_commands(-Commands) — список отправленных команд в порядке отправки.
sent_commands(Commands) :-
    findall(Text, sent(Text), Commands).

% ---------------------------------------------------------------------------
% drain/0 — чтение строк и обновление базы знаний
% ---------------------------------------------------------------------------

:- begin_tests(loop_drain).

test(drain_reads_all_lines, [cleanup(cleanup_fake)]) :-
    setup_fake,
    inbox_push('ЛАБОРАТОРИЯ: давление=72, затопление=25, целостность=81, утечка=обнаружена, насос=выключен'),
    inbox_push('ШЛЮЗ: лаборатория-коридор=открыт'),
    drain,
    known_leak(laboratory, true),
    known_flooding(laboratory, 25),
    known_door(laboratory, corridor, open).

test(drain_stops_on_empty_inbox, [cleanup(cleanup_fake)]) :-
    setup_fake,
    drain,
    inbox_clear.

test(drain_ignores_unparsed_lines, [cleanup(cleanup_fake)]) :-
    setup_fake,
    inbox_push('мусорная строка без формата'),
    inbox_push('ЛАБОРАТОРИЯ: давление=72, затопление=25, целостность=81, утечка=нет, насос=выключен'),
    drain,
    known_flooding(laboratory, 25).

test(drain_updates_robot_position, [cleanup(cleanup_fake)]) :-
    setup_fake,
    inbox_push('ОТВЕТ: вы в лаборатории.'),
    drain,
    known_robot_at(laboratory).

:- end_tests(loop_drain).

% ---------------------------------------------------------------------------
% initial_inspect/0 — начальный осмотр станции
% ---------------------------------------------------------------------------

:- begin_tests(loop_initial_inspect).

test(initial_inspect_sends_station_command, [cleanup(cleanup_fake)]) :-
    setup_fake,
    initial_inspect,
    sent_commands(['осмотри станцию']).

test(initial_inspect_fills_knowledge_base, [cleanup(cleanup_fake)]) :-
    setup_fake,
    inbox_push('ЛАБОРАТОРИЯ: давление=72, затопление=25, целостность=81, утечка=обнаружена, насос=выключен'),
    inbox_push('ШЛЮЗ: лаборатория-коридор=открыт'),
    inbox_push('ОТВЕТ: вы в коридоре.'),
    initial_inspect,
    known_room(laboratory),
    known_leak(laboratory, true),
    known_door(laboratory, corridor, open),
    known_robot_at(corridor).

:- end_tests(loop_initial_inspect).

% ---------------------------------------------------------------------------
% decide/1 — выбор действия
% ---------------------------------------------------------------------------

:- begin_tests(loop_decide).

test(decide_inspect_when_no_position, [cleanup(cleanup_fake)]) :-
    setup_fake,
    reset_kb,
    decide(Action),
    Action == inspect_station.

test(decide_task_when_already_in_room, [cleanup(cleanup_fake)]) :-
    setup_fake,
    reset_kb,
    % Насос включён, поэтому главная задача — устранение утечки.
    loop_set_room(laboratory, 72, 25, 81, 'обнаружена', 'включен'),
    loop_set_robot('в лаборатории'),
    decide(Action),
    Action == task(repair_leak(laboratory)).

test(decide_move_toward_task, [cleanup(cleanup_fake)]) :-
    setup_fake,
    reset_kb,
    loop_set_room(laboratory, 72, 25, 81, 'обнаружена', 'включен'),
    loop_set_room(corridor, 90, 0, 100, 'нет', 'выключен'),
    loop_set_gate('лаборатория', 'коридор', 'открыт'),
    loop_set_robot('в коридоре'),
    decide(Action),
    Action == move(laboratory).

test(decide_open_gate_when_closed, [cleanup(cleanup_fake)]) :-
    setup_fake,
    reset_kb,
    loop_set_room(laboratory, 72, 25, 81, 'обнаружена', 'включен'),
    loop_set_room(corridor, 90, 0, 100, 'нет', 'выключен'),
    loop_set_gate('лаборатория', 'коридор', 'закрыт'),
    loop_set_robot('в коридоре'),
    decide(Action),
    Action == open_gate(corridor, laboratory).

test(decide_wait_when_no_task, [cleanup(cleanup_fake)]) :-
    setup_fake,
    reset_kb,
    loop_set_room(laboratory, 72, 0, 81, 'нет', 'выключен'),
    loop_set_room(corridor, 90, 0, 100, 'нет', 'выключен'),
    loop_set_gate('лаборатория', 'коридор', 'открыт'),
    loop_set_robot('в коридоре'),
    decide(Action),
    Action == wait.

:- end_tests(loop_decide).

% ---------------------------------------------------------------------------
% action_command/2 — текст команды
% ---------------------------------------------------------------------------

:- begin_tests(loop_action_command).

test(command_move) :-
    action_command(move(laboratory), Command),
    Command == 'перейди в лабораторию'.

test(command_open_gate) :-
    action_command(open_gate(corridor, laboratory), Command),
    Command == 'открой шлюз коридор-лаборатория'.

test(command_task_repair_leak) :-
    action_command(task(repair_leak(laboratory)), Command),
    Command == 'отремонтируй утечку в лаборатории'.

test(command_task_pump_on) :-
    action_command(task(pump_on(laboratory)), Command),
    Command == 'включи насос в лаборатории'.

test(command_inspect_station) :-
    action_command(inspect_station, Command),
    Command == 'осмотри станцию'.

test(command_wait) :-
    action_command(wait, Command),
    Command == 'покажи аварии'.

:- end_tests(loop_action_command).

% ---------------------------------------------------------------------------
% next_move/3 — шаг маршрута A*
% ---------------------------------------------------------------------------

:- begin_tests(loop_next_move).

test(next_move_direct) :-
    reset_kb,
    loop_set_room(corridor, 90, 0, 100, 'нет', 'выключен'),
    loop_set_room(laboratory, 72, 25, 81, 'обнаружена', 'включен'),
    loop_set_gate('лаборатория', 'коридор', 'открыт'),
    next_move(corridor, laboratory, Next),
    Next == laboratory.

test(next_move_multi_hop) :-
    reset_kb,
    loop_set_room(control, 90, 0, 100, 'нет', 'выключен'),
    loop_set_room(corridor, 90, 0, 100, 'нет', 'выключен'),
    loop_set_room(laboratory, 72, 25, 81, 'обнаружена', 'включен'),
    loop_set_gate('центр управления', 'коридор', 'открыт'),
    loop_set_gate('лаборатория', 'коридор', 'открыт'),
    next_move(control, laboratory, Next),
    Next == corridor.

:- end_tests(loop_next_move).

% ---------------------------------------------------------------------------
% execute/1 — выполнение действия
% ---------------------------------------------------------------------------

:- begin_tests(loop_execute).

test(execute_sends_command, [cleanup(cleanup_fake)]) :-
    setup_fake,
    reset_kb,
    loop_set_room(laboratory, 72, 25, 81, 'обнаружена', 'включен'),
    loop_set_room(corridor, 90, 0, 100, 'нет', 'выключен'),
    loop_set_gate('лаборатория', 'коридор', 'открыт'),
    loop_set_robot('в коридоре'),
    execute(move(laboratory)),
    sent_commands(['перейди в лабораторию']).

test(execute_processes_answer, [cleanup(cleanup_fake)]) :-
    setup_fake,
    reset_kb,
    loop_set_room(laboratory, 72, 25, 81, 'обнаружена', 'включен'),
    loop_set_room(corridor, 90, 0, 100, 'нет', 'выключен'),
    loop_set_gate('лаборатория', 'коридор', 'открыт'),
    loop_set_robot('в коридоре'),
    inbox_push('ОТВЕТ: вы в лаборатории.'),
    execute(move(laboratory)),
    known_robot_at(laboratory).

:- end_tests(loop_execute).

% ---------------------------------------------------------------------------
% step/1 — полный шаг цикла
% ---------------------------------------------------------------------------

:- begin_tests(loop_step).

test(step_moves_toward_leak, [cleanup(cleanup_fake)]) :-
    setup_fake,
    reset_kb,
    loop_set_room(laboratory, 72, 25, 81, 'обнаружена', 'включен'),
    loop_set_room(corridor, 90, 0, 100, 'нет', 'выключен'),
    loop_set_gate('лаборатория', 'коридор', 'открыт'),
    loop_set_robot('в коридоре'),
    % Сервер отвечает на команду перехода.
    respond('перейди в лабораторию', 'ОТВЕТ: вы в лаборатории.'),
    step(Action),
    Action == move(laboratory),
    sent_commands(['перейди в лабораторию']),
    known_robot_at(laboratory).

test(step_repairs_leak_when_in_room, [cleanup(cleanup_fake)]) :-
    setup_fake,
    reset_kb,
    loop_set_room(laboratory, 72, 25, 81, 'обнаружена', 'включен'),
    loop_set_robot('в лаборатории'),
    % Сервер отвечает на команду ремонта.
    respond('отремонтируй утечку в лаборатории',
            'ОТВЕТ: утечка в лаборатории устранена.'),
    step(Action),
    Action == task(repair_leak(laboratory)),
    sent_commands(['отремонтируй утечку в лаборатории']),
    known_leak(laboratory, false).

:- end_tests(loop_step).

% ---------------------------------------------------------------------------
% Сквозной сценарий: бот сам находит и устраняет утечку
% ---------------------------------------------------------------------------

:- begin_tests(loop_scenario).

% Прогоняет шаги цикла, пока утечка не устранена (не более Max шагов).
run_until_repaired(Max) :-
    Max > 0,
    (   known_leak(laboratory, false)
    ->  true
    ;   step(_Action),
        Max1 is Max - 1,
        run_until_repaired(Max1)
    ).

test(bot_finds_and_repairs_leak, [cleanup(cleanup_fake)]) :-
    setup_fake,
    reset_kb,
    % Начальное состояние станции: утечка в лаборатории, насос уже
    % включён, робот в коридоре.
    loop_set_room(laboratory, 72, 25, 81, 'обнаружена', 'включен'),
    loop_set_room(corridor, 90, 0, 100, 'нет', 'выключен'),
    loop_set_gate('лаборатория', 'коридор', 'открыт'),
    loop_set_robot('в коридоре'),
    % Имитация сервера: на «перейди в лабораторию» робот оказывается там,
    % на «отремонтируй утечку» утечка устранена.
    respond('перейди в лабораторию', 'ОТВЕТ: вы в лаборатории.'),
    respond('отремонтируй утечку в лаборатории',
            'ОТВЕТ: утечка в лаборатории устранена.'),
    run_until_repaired(5),
    known_leak(laboratory, false),
    known_robot_at(laboratory),
    sent_commands(['перейди в лабораторию', 'отремонтируй утечку в лаборатории']).

:- end_tests(loop_scenario).
