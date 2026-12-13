% Планировщик ремонтного робота Deep Station.
%
% Планировщик читает модель мира из базы знаний (bot/knowledge.pl) и
% выбирает следующую задачу по приоритетам (по убыванию):
%
%   a. критические утечки в жизненно важных помещениях;
%   b. угроза дальнейшего затопления;
%   c. жизнеобеспечение;
%   d. электроснабжение;
%   e. менее критичные неисправности;
%   f. осмотр неизвестных помещений, если срочных задач нет.
%
% При выборе задачи учитываются опасность, доступность маршрута,
% расстояние и ресурсы. Перед отправкой команды бот проверяет условия по
% своим фактам и не отправляет заведомо невозможные действия.
%
% Точки входа:
%   plan/1          — выбрать лучшую задачу: plan(Task)
%   plan_command/2  — выбрать задачу и команду: plan_command(Task, Command)
%   task_priority/2 — приоритет задачи (a=1 .. f=6)
%   task_room/2     — помещение задачи
%   route/3         — маршрут между помещениями по известным шлюзам
%   can_execute/1   — проверка выполнимости задачи по фактам бота

:- module(bot_planner, [
    plan/1,
    plan_command/2,
    task_priority/2,
    task_room/2,
    route/3,
    can_execute/1,
    vital_room/1,
    command_text/2
]).

:- use_module(library(lists)).
:- use_module('../bot/knowledge', [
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
:- use_module('../bot/parser', [
    room/2,
    room_loc/2,
    room_to/2,
    gate_name/3
]).

% ---------------------------------------------------------------------------
% Константы станции (из server/resources/station.edn)
% ---------------------------------------------------------------------------

% Жизненно важные помещения: утечка в них — критическая авария.
vital_room(control).
vital_room(reactor).
vital_room(life_support).

% Пороги опасности.
flooding_critical(70).
flooding_safe(20).
pressure_critical(20).
integrity_critical(20).
pump_power(5).

% ---------------------------------------------------------------------------
% Задачи
% ---------------------------------------------------------------------------
%
% Задача — терм одного из видов:
%   repair_leak(Room)          — устранить утечку
%   pump_on(Room)              — включить насос (откачка воды)
%   repair_pump(Room)          — починить сломанный насос
%   repair_life_support         — починить жизнеобеспечение
%   repair_generator            — починить генератор
%   repair_integrity(Room)      — восстановить целостность (менее критично)
%   inspect(Room)               — осмотреть неизвестное помещение
%   move(Room)                  — перейти в помещение (шаг маршрута)
%   open_gate(A, B)             — открыть закрытый шлюз на пути
%   request(Goal, Room)         — просьба игрока (если нет срочных задач)

% task_priority(+Task, -Priority)
%
% Приоритет задачи: 1 (a) — высший, 6 (f) — низший.
task_priority(repair_leak(Room), 1) :-
    vital_room(Room), !.
task_priority(repair_leak(_), 2) :- !.
task_priority(pump_on(_), 2) :- !.
task_priority(repair_pump(_), 2) :- !.
task_priority(repair_life_support, 3) :- !.
task_priority(repair_generator, 4) :- !.
task_priority(repair_integrity(_), 5) :- !.
task_priority(inspect(_), 6) :- !.
task_priority(move(_), 7) :- !.
task_priority(open_gate(_, _), 7) :- !.
task_priority(request(_, _), 8) :- !.
task_priority(_, 9).

% task_room(+Task, -Room) — помещение, к которому относится задача.
task_room(repair_leak(Room), Room) :- !.
task_room(pump_on(Room), Room) :- !.
task_room(repair_pump(Room), Room) :- !.
task_room(repair_life_support, life_support) :- !.
task_room(repair_generator, reactor) :- !.
task_room(repair_integrity(Room), Room) :- !.
task_room(inspect(Room), Room) :- !.
task_room(move(Room), Room) :- !.
task_room(open_gate(A, _B), A) :- !.
task_room(request(_, Room), Room) :- !.
task_room(_, none).

% ---------------------------------------------------------------------------
% Маршруты по известным шлюзам
% ---------------------------------------------------------------------------

% route(+From, +To, -Path)
%
% Кратчайший путь между помещениями по известным открытым шлюзам.
% Path — список помещений от From до To включительно. Если пути нет —
% завершается неудачей.
route(From, To, Path) :-
    route_bfs([[From]], To, Path), !.

route_bfs([[To | Rest] | _], To, Path) :-
    reverse([To | Rest], Path), !.
route_bfs([Path | Queue], To, Result) :-
    Path = [Current | _],
    findall([Next | Path],
            ( known_door(Current, Next, open),
              \+ member(Next, Path)
            ),
            Nexts),
    append(Queue, Nexts, NewQueue),
    route_bfs(NewQueue, To, Result).

% route_distance(+From, +To, -Distance) — длина маршрута в шагах.
route_distance(From, To, Distance) :-
    route(From, To, Path),
    length(Path, Length),
    Distance is Length - 1.

% ---------------------------------------------------------------------------
% Проверка выполнимости задачи по фактам бота
% ---------------------------------------------------------------------------

% reachable(+Room) — до помещения можно добраться по известным открытым шлюзам.
%
% Если бот не знает, где он, или не знает ни одного шлюза, доказать
% недостижимость нельзя — считаем помещение достижимым (не отправляем
% заведомо невозможное, но и не блокируем всё из-за неполной модели).
reachable(Room) :-
    (   known_robot_at(Here)
    ->  (   Here == Room
        ->  true
        ;   route(Here, Room, _)
        )
    ;   true
    ).

% can_execute(+Task) — задача выполнима по текущим фактам бота.
%
% Проверяет, что бот не отправит заведомо невозможное действие:
%   - ремонт утечки — только если утечка известна и помещение достижимо;
%   - насос — только если он не сломан, не включён и помещение достижимо;
%   - ремонт систем — только если система сломана и помещение достижимо;
%   - переход — только если есть открытый маршрут и бот не там;
%   - открытие шлюза — только если шлюз закрыт (не открыт и не заблокирован).
can_execute(repair_leak(Room)) :-
    known_leak(Room, true),
    reachable(Room), !.
can_execute(pump_on(Room)) :-
    known_pump(Room, off),
    known_flooding(Room, Flooding),
    Flooding > 0,
    reachable(Room), !.
can_execute(repair_pump(Room)) :-
    known_pump(Room, broken),
    reachable(Room), !.
can_execute(repair_life_support) :-
    known_resource(life_support, broken),
    reachable(life_support), !.
can_execute(repair_generator) :-
    known_resource(generator, broken),
    reachable(reactor), !.
can_execute(repair_integrity(Room)) :-
    known_integrity(Room, Integrity),
    Integrity < 60,
    reachable(Room), !.
can_execute(inspect(Room)) :-
    known_room(Room),
    reachable(Room), !.
can_execute(move(Room)) :-
    known_robot_at(Here),
    Here \== Room,
    route(Here, Room, _), !.
can_execute(open_gate(A, B)) :-
    known_door(A, B, closed), !.
can_execute(request(Goal, Room)) :-
    can_execute_request(Goal, Room), !.
can_execute(_) :-
    fail.

% can_execute_request(+Goal, +Room) — проверка просьбы игрока.
can_execute_request(repair, Room) :-
    known_leak(Room, true),
    reachable(Room), !.
can_execute_request(pump_on, Room) :-
    known_pump(Room, off),
    reachable(Room), !.
can_execute_request(pump_off, Room) :-
    known_pump(Room, on),
    reachable(Room), !.
can_execute_request(open_gate, gate(A, B)) :-
    known_door(A, B, closed), !.
can_execute_request(close_gate, gate(A, B)) :-
    known_door(A, B, open), !.
can_execute_request(move, Room) :-
    known_robot_at(Here),
    Here \== Room,
    route(Here, Room, _), !.
can_execute_request(inspect, Room) :-
    known_room(Room),
    reachable(Room), !.
can_execute_request(resources, _) :- !.
can_execute_request(emergencies, _) :- !.
can_execute_request(_, _) :-
    fail.

% ---------------------------------------------------------------------------
% Кандидаты задач из базы знаний
% ---------------------------------------------------------------------------

% candidate(+Task, -Score)
%
% Собирает все задачи, которые бот может выполнить, и вычисляет их
% оценку. Оценка — число: меньше = важнее. Учитывает приоритет,
% опасность (затопление/давление/целостность), расстояние и ресурсы.
candidate(Task, Score) :-
    task_candidate(Task),
    can_execute(Task),
    task_score(Task, Score).

% task_candidate(+Task) — перечисляет возможные задачи по фактам.
task_candidate(repair_leak(Room)) :-
    known_leak(Room, true).
task_candidate(pump_on(Room)) :-
    known_pump(Room, off),
    known_flooding(Room, Flooding),
    Flooding > 0.
task_candidate(repair_pump(Room)) :-
    known_pump(Room, broken).
task_candidate(repair_life_support) :-
    known_resource(life_support, broken).
task_candidate(repair_generator) :-
    known_resource(generator, broken).
task_candidate(repair_integrity(Room)) :-
    known_integrity(Room, Integrity),
    Integrity < 60.
task_candidate(inspect(Room)) :-
    known_room(Room),
    \+ known_pressure(Room, _),
    \+ known_flooding(Room, _).
task_candidate(request(Goal, Room)) :-
    known_request(Goal, Room).

% task_score(+Task, -Score)
%
% Оценка задачи: приоритет * 1000 + опасность + расстояние.
% Меньшая оценка — более срочная задача.
task_score(Task, Score) :-
    task_priority(Task, Priority),
    task_danger(Task, Danger),
    task_distance(Task, Distance),
    Score is Priority * 1000 + Danger * 10 + Distance.

% task_danger(+Task, -Danger) — опасность задачи (0..100).
task_danger(repair_leak(Room), Danger) :-
    (   vital_room(Room)
    ->  Danger = 100
    ;   Danger = 60
    ), !.
task_danger(pump_on(Room), Danger) :-
    (   known_flooding(Room, Flooding)
    ->  Danger = Flooding
    ;   Danger = 50
    ), !.
task_danger(repair_pump(Room), Danger) :-
    (   known_flooding(Room, Flooding)
    ->  Danger = Flooding
    ;   Danger = 40
    ), !.
task_danger(repair_life_support, 90) :- !.
task_danger(repair_generator, 80) :- !.
task_danger(repair_integrity(Room), Danger) :-
    (   known_integrity(Room, Integrity)
    ->  Danger is 100 - Integrity
    ;   Danger = 30
    ), !.
task_danger(inspect(_), 0) :- !.
task_danger(request(_, _), 20) :- !.
task_danger(_, 0).

% task_distance(+Task, -Distance) — расстояние от робота до помещения задачи.
task_distance(Task, Distance) :-
    task_room(Task, Room),
    known_robot_at(Here),
    (   Room == Here
    ->  Distance = 0
    ;   route_distance(Here, Room, Distance)
    ->  true
    ;   Distance = 100
    ), !.
task_distance(_, 100).

% ---------------------------------------------------------------------------
% Выбор задачи
% ---------------------------------------------------------------------------

% plan(-Task) — лучшая задача по приоритетам и оценке.
plan(Task) :-
    findall(Score-Task, candidate(Task, Score), Pairs),
    Pairs \== [],
    sort(Pairs, [_-Task | _]), !.

% plan_command(-Task, -Command) — задача и команда для отправки серверу.
plan_command(Task, Command) :-
    plan(Task),
    command_text(Task, Command).

% ---------------------------------------------------------------------------
% Генерация команд
% ---------------------------------------------------------------------------

% command_text(+Task, -Command) — текст команды на русском для сервера.
command_text(repair_leak(Room), Command) :-
    room_loc(Room, Loc),
    format(atom(Command), 'отремонтируй утечку ~w', [Loc]), !.
command_text(pump_on(Room), Command) :-
    room_loc(Room, Loc),
    format(atom(Command), 'включи насос ~w', [Loc]), !.
command_text(repair_pump(Room), Command) :-
    room_loc(Room, Loc),
    format(atom(Command), 'отремонтируй насос ~w', [Loc]), !.
command_text(repair_life_support, 'отремонтируй жизнеобеспечение') :- !.
command_text(repair_generator, 'отремонтируй генератор') :- !.
command_text(repair_integrity(Room), Command) :-
    room_loc(Room, Loc),
    format(atom(Command), 'осмотри ~w', [Loc]), !.
command_text(inspect(Room), Command) :-
    room_loc(Room, Loc),
    format(atom(Command), 'осмотри ~w', [Loc]), !.
command_text(move(Room), Command) :-
    room_to(Room, To),
    format(atom(Command), 'перейди ~w', [To]), !.
command_text(open_gate(A, B), Command) :-
    gate_name(A, B, Name),
    format(atom(Command), 'открой шлюз ~w', [Name]), !.
command_text(request(Goal, Room), Command) :-
    request_command(Goal, Room, Command), !.

% request_command(+Goal, +Room, -Command) — команда по просьбе игрока.
request_command(repair, Room, Command) :-
    room_loc(Room, Loc),
    format(atom(Command), 'отремонтируй утечку ~w', [Loc]), !.
request_command(pump_on, Room, Command) :-
    room_loc(Room, Loc),
    format(atom(Command), 'включи насос ~w', [Loc]), !.
request_command(pump_off, Room, Command) :-
    room_loc(Room, Loc),
    format(atom(Command), 'выключи насос ~w', [Loc]), !.
request_command(open_gate, gate(A, B), Command) :-
    gate_name(A, B, Name),
    format(atom(Command), 'открой шлюз ~w', [Name]), !.
request_command(close_gate, gate(A, B), Command) :-
    gate_name(A, B, Name),
    format(atom(Command), 'закрой шлюз ~w', [Name]), !.
request_command(move, Room, Command) :-
    room_to(Room, To),
    format(atom(Command), 'перейди ~w', [To]), !.
request_command(inspect, Room, Command) :-
    room_loc(Room, Loc),
    format(atom(Command), 'осмотри ~w', [Loc]), !.
request_command(resources, _, 'покажи ресурсы') :- !.
request_command(emergencies, _, 'покажи аварии') :- !.
