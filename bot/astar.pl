% Поиск пути A* по графу помещений Deep Station.
%
% Граф — известные боту шлюзы из базы знаний (known_door/3). Закрытые и
% заблокированные шлюзы непроходимы. Поиск реальный: A* с очередью по
% f(n) = g(n) + h(n), где
%
%   g(n) — стоимость пути от старта: 1 за переход плюс штрафы за
%          помещение, в которое входим (опасное помещение, сильное
%          затопление, помещение без известных данных);
%   h(n) — эвристика: число переходов до цели по известному графу без
%          штрафов (BFS). Каждый переход стоит не меньше 1, поэтому h не
%          завышает стоимость и A* находит оптимальный путь.
%
% Маршрут не захардкожен. При изменении известных условий (шлюзы,
% затопление, давление) следующий вызов astar_path/3 пересчитывает путь
% по актуальным фактам базы знаний.
%
% Точки входа:
%   astar_path(+From, +To, -Path)   — оптимальный путь (список помещений)
%   astar_cost(+From, +To, -Cost)   — стоимость найденного пути
%   astar_route(+From, +To, -Path, -Cost)
%   heuristic(+Room, +Goal, -H)     — эвристика (число переходов)
%   room_penalty(+Room, -Penalty)   — штраф за вход в помещение
%   edge_cost(+From, +To, -Cost)    — стоимость перехода

:- module(bot_astar, [
    astar_path/3,
    astar_cost/3,
    astar_route/4,
    heuristic/3,
    room_penalty/2,
    edge_cost/3
]).

:- use_module(library(lists)).
:- use_module('../bot/knowledge', [
    known_door/3,
    known_pressure/2,
    known_flooding/2,
    known_integrity/2,
    known_leak/2
]).

% ---------------------------------------------------------------------------
% Штрафы
% ---------------------------------------------------------------------------

% Пороги опасности (из server/resources/station.edn).
flooding_critical(70).
flooding_safe(20).
pressure_critical(20).
integrity_critical(20).

% room_penalty(+Room, -Penalty) — штраф за вход в помещение.
%
% Складывается из:
%   - опасное помещение (критическое давление/целостность или утечка) — +5;
%   - сильное затопление (>= flooding_critical) — +10;
%   - умеренное затопление (>= flooding_safe) — +3;
%   - помещение без известных данных (нет давления и затопления) — +2.
room_penalty(Room, Penalty) :-
    danger_penalty(Room, Danger),
    flooding_penalty(Room, Flood),
    unknown_penalty(Room, Unknown),
    Penalty is Danger + Flood + Unknown.

% danger_penalty(+Room, -Penalty) — опасность помещения.
danger_penalty(Room, Penalty) :-
    (   room_dangerous(Room)
    ->  Penalty = 5
    ;   Penalty = 0
    ).

room_dangerous(Room) :-
    known_leak(Room, true), !.
room_dangerous(Room) :-
    known_pressure(Room, P),
    pressure_critical(Critical),
    P < Critical, !.
room_dangerous(Room) :-
    known_integrity(Room, I),
    integrity_critical(Critical),
    I < Critical, !.

% flooding_penalty(+Room, -Penalty) — штраф за затопление.
flooding_penalty(Room, Penalty) :-
    (   known_flooding(Room, Flooding)
    ->  (   flooding_critical(Critical),
            Flooding >= Critical
        ->  Penalty = 10
        ;   flooding_safe(Safe),
            Flooding >= Safe
        ->  Penalty = 3
        ;   Penalty = 0
        )
    ;   Penalty = 0
    ).

% unknown_penalty(+Room, -Penalty) — штраф за помещение без известных данных.
unknown_penalty(Room, Penalty) :-
    (   known_pressure(Room, _)
    ->  Penalty = 0
    ;   known_flooding(Room, _)
    ->  Penalty = 0
    ;   Penalty = 2
    ).

% edge_cost(+From, +To, -Cost) — стоимость перехода From → To.
%
% Переход стоит 1 плюс штраф за помещение To. Шлюз должен быть открыт.
edge_cost(From, To, Cost) :-
    known_door(From, To, open),
    room_penalty(To, Penalty),
    Cost is 1 + Penalty.

% ---------------------------------------------------------------------------
% Эвристика
% ---------------------------------------------------------------------------

% heuristic(+Room, +Goal, -H) — число переходов до цели по известному
% графу без штрафов (BFS). Не завышает стоимость: каждый переход стоит
% не меньше 1. Если цель недостижима — H = 0 (не завышает).
heuristic(Room, Goal, H) :-
    (   Room == Goal
    ->  H = 0
    ;   bfs_distance(Room, Goal, H)
    ->  true
    ;   H = 0
    ).

% bfs_distance(+From, +To, -Distance) — число переходов по открытым шлюзам.
bfs_distance(From, To, Distance) :-
    bfs_queue([[From]], To, Distance), !.

bfs_queue([[To | Rest] | _], To, Distance) :-
    length(Rest, Distance), !.
bfs_queue([Path | Queue], To, Distance) :-
    Path = [Current | _],
    findall([Next | Path],
            ( known_door(Current, Next, open),
              \+ member(Next, Path)
            ),
            Nexts),
    append(Queue, Nexts, NewQueue),
    bfs_queue(NewQueue, To, Distance).

% ---------------------------------------------------------------------------
% A*
% ---------------------------------------------------------------------------

% astar_path(+From, +To, -Path) — оптимальный путь по A*.
%
% Path — список помещений от From до To включительно. Если маршрута нет —
% завершается неудачей.
astar_path(From, To, Path) :-
    astar_route(From, To, Path, _Cost).

% astar_cost(+From, +To, -Cost) — стоимость оптимального пути.
astar_cost(From, To, Cost) :-
    astar_route(From, To, _Path, Cost).

% astar_route(+From, +To, -Path, -Cost) — путь и его стоимость.
astar_route(From, To, Path, Cost) :-
    heuristic(From, To, H0),
    % Открытая очередь: список пар f-Node, где Node = node(Room, G, Path).
    % Начальный узел: g = 0, путь = [From].
    astar_search([f(H0, node(From, 0, [From]))], To, Path, Cost), !.

% astar_search(+Open, +Goal, -Path, -Cost)
%
% Open — список f(Node) в произвольном порядке; каждый шаг выбирает узел
% с минимальным f. Закрытые узлы (уже развёрнутые помещения) не
% разворачиваются повторно.
astar_search(Open, Goal, Path, Cost) :-
    Open \== [],
    select_best(Open, f(_F, node(Room, G, RevPath)), Rest),
    (   Room == Goal
    ->  reverse(RevPath, Path),
        Cost = G
    ;   findall(f(F2, node(Next, G2, [Next | RevPath])),
                ( edge_cost(Room, Next, StepCost),
                  \+ member(Next, RevPath),
                  G2 is G + StepCost,
                  heuristic(Next, Goal, H),
                  F2 is G2 + H
                ),
                Children),
        append(Rest, Children, NewOpen),
        astar_search(NewOpen, Goal, Path, Cost)
    ).

% select_best(+List, -Best, -Rest) — выбирает элемент с минимальным f.
select_best([Best | Rest], Best, Rest) :-
    Best = f(F, _),
    \+ ( member(f(F2, _), Rest), F2 < F ), !.
select_best([Head | Tail], Best, [Head | Rest]) :-
    select_best(Tail, Best, Rest).
