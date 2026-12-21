% Автономный цикл ремонтного робота Deep Station.
%
% Робот работает без участия человека:
%
%   подключение → «осмотри станцию» → разбор строк → заполнение базы
%   знаний → новые события → обновление базы → выбор задачи (planner) →
%   маршрут через A* (astar) → пошаговое выполнение → обработка
%   результата → повтор.
%
% Сетевой слой подключается через транспорт: модуль вызывает
% transport_send/1 и transport_read/1, которые в рабочем режиме
% отправляют/читают строки протокола через bot/network.pl, а в тестах
% подменяются имитацией сервера. Это позволяет проверять цикл без
% реального TCP-соединения.
%
% Точки входа:
%   run/0              — автономный цикл (бесконечно, до обрыва/остановки)
%   step/1             — один шаг цикла: drain → decide → execute
%   drain/0            — прочитать все доступные строки и обновить базу
%   decide/1           — выбрать следующее действие по базе знаний
%   execute/1          — отправить команду и обработать ответ
%   initial_inspect/0  — отправить «осмотри станцию» и прочитать ответ
%   set_transport/2    — задать транспорт (send/read предикаты)
%   reset_transport/0  — вернуть транспорт по умолчанию (сеть)

:- module(bot_loop, [
    run/0,
    run/2,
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

:- use_module(library(lists)).
:- use_module(library(option)).
:- use_module('../bot/knowledge', [
    reset_kb/0,
    update_from_line/1,
    known_room/1,
    known_door/3,
    known_robot_at/1,
    known_leak/2,
    known_flooding/2,
    known_pump/2,
    known_resource/2
]).
:- use_module('../bot/parser', [
    parse_line/2,
    room_loc/2,
    room_to/2,
    gate_name/3
]).
:- use_module('../bot/planner', [
    plan/1,
    task_room/2,
    command_text/2,
    can_execute/1
]).
:- use_module('../bot/astar', [
    astar_path/3
]).

% ---------------------------------------------------------------------------
% Транспорт
% ---------------------------------------------------------------------------

% Транспорт по умолчанию — сетевой слой (bot/network.pl). Он
% подключается лениво, чтобы тесты могли работать без сокета.
:- dynamic transport/2.

% set_transport(+Send, +Read)
%
% Задаёт транспорт: Send(+Text) отправляет строку, Read(-Line)
% читает строку (при отсутствии данных завершается неудачей).
set_transport(Send, Read) :-
    retractall(transport(_, _)),
    assertz(transport(Send, Read)).

% reset_transport/0 — возвращает транспорт по умолчанию (сеть).
reset_transport :-
    retractall(transport(_, _)).

% transport_send(+Text) — отправить строку через текущий транспорт.
transport_send(Text) :-
    (   transport(Send, _)
    ->  call(Send, Text)
    ;   default_send(Text)
    ).

% transport_read(-Line) — прочитать строку через текущий транспорт.
% Завершается неудачей, если данных нет.
transport_read(Line) :-
    (   transport(_, Read)
    ->  call(Read, Line)
    ;   default_read(Line)
    ).

% Транспорт по умолчанию: сетевой слой. Соединение хранится в
% динамическом факте connection/1, установленном run/0.
:- dynamic connection/1.

default_send(Text) :-
    connection(Conn),
    bot_network:send_line(Conn, Text).

default_read(Line) :-
    connection(Conn),
    bot_network:read_line(Conn, Line).

% ---------------------------------------------------------------------------
% Чтение и обновление базы знаний
% ---------------------------------------------------------------------------

% drain/0 — читает все доступные строки и обновляет базу знаний.
%
% Читает строки, пока транспорт отдаёт данные. Каждая строка
% разбирается parse_line/2 и применяется update_from_line/1.
drain :-
    (   transport_read(Line)
    ->  handle_line(Line),
        drain
    ;   true
    ).

% handle_line(+Line) — разобрать строку и обновить модель мира.
handle_line(Line) :-
    (   catch(parse_line(Line, Term), _, fail)
    ->  update_from_line(Term)
    ;   true
    ).

% ---------------------------------------------------------------------------
% Начальный осмотр станции
% ---------------------------------------------------------------------------

% initial_inspect/0 — отправить «осмотри станцию» и прочитать ответ.
%
% Сервер отвечает строками состояния всех помещений, шлюзов и
% местоположений. Они обновляют базу знаний.
initial_inspect :-
    transport_send('осмотри станцию'),
    drain.

% ---------------------------------------------------------------------------
% Выбор действия
% ---------------------------------------------------------------------------

% decide(-Action) — выбрать следующее действие по базе знаний.
%
% Действие — терм:
%   move(Room)          — перейти в соседнее помещение (шаг маршрута A*)
%   open_gate(A, B)     — открыть закрытый шлюз на пути
%   task(Task)          — выполнить задачу (ремонт, насос, осмотр)
%   inspect_station     — осмотреть станцию (если база пуста)
%   wait                — ждать (нет задач и нет новых данных)
decide(Action) :-
    (   known_robot_at(_)
    ->  decide_with_position(Action)
    ;   decide_without_position(Action)
    ).

% decide_without_position(-Action) — робот ещё не знает, где он.
decide_without_position(inspect_station) :-
    \+ known_robot_at(_), !.

% decide_with_position(-Action) — робот знает своё местоположение.
%
% Если планировщик нашёл задачу — выполняем/идём к ней. Если задач
% нет, но есть известная авария в помещении, до которого можно
% добраться только через закрытый шлюз, — открываем этот шлюз.
decide_with_position(Action) :-
    (   plan(Task)
    ->  decide_task(Task, Action)
    ;   blocked_task_gate(A, B)
    ->  Action = open_gate(A, B)
    ;   decide_no_task(Action)
    ).

% blocked_task_gate(-A, -B) — закрытый шлюз на пути к помещению с
% известной аварией (утечка, сломанный насос, низкая целостность).
%
% Планировщик не предлагает такие задачи, потому что помещение
% недостижимо по открытым шлюзам. Открыв шлюз, робот сделает его
% достижимым и на следующем шаге получит задачу.
blocked_task_gate(A, B) :-
    known_robot_at(Here),
    urgent_room(Room),
    Room \== Here,
    route_any(Here, Room, [Here, Next | _]),
    known_door(Here, Next, closed),
    A = Here,
    B = Next.

% urgent_room(-Room) — помещение с известной неисправностью.
urgent_room(Room) :-
    known_leak(Room, true).
urgent_room(Room) :-
    known_pump(Room, broken).
urgent_room(Room) :-
    known_flooding(Room, Flooding),
    Flooding >= 70.

% decide_task(+Task, -Action) — действие для выбранной задачи.
%
% Если робот уже в помещении задачи — выполнить задачу. Иначе
% построить маршрут A* и сделать первый шаг; если шлюз закрыт —
% открыть его.
decide_task(Task, Action) :-
    task_room(Task, Room),
    known_robot_at(Here),
    (   Room == Here
    ->  Action = task(Task)
    ;   decide_route(Here, Room, Action)
    ).

% decide_route(+From, +To, -Action) — первый шаг маршрута A*.
%
% Если A* нашёл путь — идём по нему (закрытый шлюз на пути
% открываем). Если пути нет, но есть закрытый шлюз, ведущий в
% сторону цели, — открываем его: A* считает закрытые шлюзы
% непроходимыми, поэтому после открытия маршрут появится.
decide_route(From, To, Action) :-
    (   astar_path(From, To, [From, Next | _])
    ->  (   known_door(From, Next, open)
        ->  Action = move(Next)
        ;   known_door(From, Next, closed)
        ->  Action = open_gate(From, Next)
        ;   Action = move(Next)
        )
    ;   closed_gate_toward(From, To, A, B)
    ->  Action = open_gate(A, B)
    ;   Action = wait
    ).

% closed_gate_toward(+From, +To, -A, -B) — закрытый шлюз, который
% нужно открыть, чтобы добраться до цели.
%
% Ищем путь по всем известным шлюзам (включая закрытые) и берём
% первый закрытый шлюз на этом пути.
closed_gate_toward(From, To, A, B) :-
    route_any(From, To, [From, Next | _]),
    known_door(From, Next, closed),
    A = From,
    B = Next.

% route_any(+From, +To, -Path) — путь по всем известным шлюзам
% независимо от их состояния (BFS).
route_any(From, To, Path) :-
    route_any_bfs([[From]], To, Path), !.

route_any_bfs([[To | Rest] | _], To, Path) :-
    reverse([To | Rest], Path), !.
route_any_bfs([Path | Queue], To, Result) :-
    Path = [Current | _],
    findall([Next | Path],
            ( known_door(Current, Next, _),
              \+ member(Next, Path)
            ),
            Nexts),
    append(Queue, Nexts, NewQueue),
    route_any_bfs(NewQueue, To, Result).

% decide_no_task(-Action) — задач нет: осмотреть неизвестное
% помещение или ждать.
decide_no_task(Action) :-
    (   unknown_room(Room)
    ->  Action = task(inspect(Room))
    ;   Action = wait
    ).

% unknown_room(-Room) — известное помещение без данных о состоянии.
unknown_room(Room) :-
    known_room(Room),
    \+ known_flooding(Room, _),
    \+ known_leak(Room, _).

% ---------------------------------------------------------------------------
% Выполнение действия
% ---------------------------------------------------------------------------

% execute(+Action) — отправить команду и обработать ответ.
execute(Action) :-
    action_command(Action, Command),
    transport_send(Command),
    drain.

% action_command(+Action, -Command) — текст команды для действия.
action_command(move(Room), Command) :-
    room_to(Room, To),
    format(atom(Command), 'перейди ~w', [To]), !.
action_command(open_gate(A, B), Command) :-
    gate_name(A, B, Name),
    format(atom(Command), 'открой шлюз ~w', [Name]), !.
action_command(task(Task), Command) :-
    command_text(Task, Command), !.
action_command(inspect_station, 'осмотри станцию') :- !.
action_command(wait, 'покажи аварии') :- !.

% next_move(+From, +To, -Next) — следующее помещение на маршруте A*.
next_move(From, To, Next) :-
    astar_path(From, To, [From, Next | _]).

% ---------------------------------------------------------------------------
% Шаг цикла
% ---------------------------------------------------------------------------

% step(-Action) — один шаг автономного цикла.
%
% Читает новые строки, выбирает действие и выполняет его. Возвращает
% выполненное действие.
step(Action) :-
    drain,
    decide(Action),
    execute(Action).

% ---------------------------------------------------------------------------
% Автономный цикл
% ---------------------------------------------------------------------------

% run/0 — автономный цикл робота.
%
% Подключается к серверу (если транспорт не задан), осматривает
% станцию и бесконечно повторяет шаги цикла. При обрыве связи
% завершается, чтобы внешний цикл переподключения мог перезапустить
% робота.
run :-
    default_host(Host),
    default_port(Port),
    run(Host, Port).

% run(+Host, +Port) — автономный цикл с явными адресом и портом сервера.
%
% Используется точкой входа bot/main.pl, чтобы параметры --host/--port
% доходили до сетевого слоя.
run(Host, Port) :-
    (   transport(_, _)
    ->  run_loop
    ;   run_network(Host, Port)
    ).

% run_network(+Host, +Port) — цикл с сетевым транспортом.
run_network(Host, Port) :-
    bot_network:bot_name(Name),
    bot_network:connect_and_login(Host, Port, Name, user_output, Conn),
    assertz(connection(Conn)),
    catch(run_loop, _, true),
    retractall(connection(_)),
    bot_network:close_connection(Conn).

% run_loop/0 — цикл шагов (транспорт уже задан).
run_loop :-
    reset_kb,
    initial_inspect,
    loop.

loop :-
    catch(step(_Action), stop, true),
    loop.

% Параметры подключения по умолчанию (совпадают с main.pl).
default_host('127.0.0.1').
default_port(5555).
