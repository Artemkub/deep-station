% Тесты поиска пути A* робота Deep Station (bot/astar.pl).
%
% Проверяются:
%   - штрафы за помещение (опасное, сильное затопление, без известных данных);
%   - стоимость перехода и эвристика (число переходов, не завышает);
%   - A* на разных графах: прямой путь, обход, выбор более дешёвого пути;
%   - обход затопленного помещения;
%   - отсутствие маршрута (закрытые/заблокированные шлюзы, разрыв графа);
%   - восстановление пути от старта до цели;
%   - пересчёт маршрута при изменении известных условий.

:- use_module(library(plunit)).
:- use_module('../astar', [
    astar_path/3,
    astar_cost/3,
    astar_route/4,
    heuristic/3,
    room_penalty/2,
    edge_cost/3
]).
:- use_module('../knowledge', [
    reset_kb/0,
    update_from_line/1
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

% set_gate(+A, +B, +State) — A и B — названия помещений в именительном падеже.
set_gate(A, B, State) :-
    format(atom(Line), 'ШЛЮЗ: ~w-~w=~w', [A, B, State]),
    parse_line(Line, Term),
    update_from_line(Term).

% set_safe(+Room) — помещение с известными безопасными данными.
set_safe(Room) :-
    set_room(Room, 100, 0, 100, 'нет', 'выключен').

% ---------------------------------------------------------------------------
% Штрафы за помещение
% ---------------------------------------------------------------------------

:- begin_tests(astar_penalty).

test(safe_room_has_no_penalty, [cleanup(reset_kb)]) :-
    set_safe('лаборатория'),
    room_penalty(laboratory, 0).

test(dangerous_leak_penalty, [cleanup(reset_kb)]) :-
    set_room('лаборатория', 100, 0, 100, 'обнаружена', 'выключен'),
    room_penalty(laboratory, 5).

test(dangerous_low_pressure_penalty, [cleanup(reset_kb)]) :-
    set_room('лаборатория', 10, 0, 100, 'нет', 'выключен'),
    room_penalty(laboratory, 5).

test(dangerous_low_integrity_penalty, [cleanup(reset_kb)]) :-
    set_room('лаборатория', 100, 0, 10, 'нет', 'выключен'),
    room_penalty(laboratory, 5).

test(heavy_flooding_penalty, [cleanup(reset_kb)]) :-
    set_room('лаборатория', 100, 80, 100, 'нет', 'выключен'),
    room_penalty(laboratory, 10).

test(moderate_flooding_penalty, [cleanup(reset_kb)]) :-
    set_room('лаборатория', 100, 30, 100, 'нет', 'выключен'),
    room_penalty(laboratory, 3).

test(unknown_room_penalty, [cleanup(reset_kb)]) :-
    % Помещение известно только по шлюзу — данных о нём нет.
    set_gate('коридор', 'лаборатория', 'открыт'),
    room_penalty(laboratory, 2).

test(penalties_add_up, [cleanup(reset_kb)]) :-
    % Опасное помещение + сильное затопление.
    set_room('лаборатория', 10, 80, 100, 'нет', 'выключен'),
    room_penalty(laboratory, 15).

test(edge_cost_is_one_plus_penalty, [cleanup(reset_kb)]) :-
    set_safe('коридор'),
    set_safe('лаборатория'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    edge_cost(corridor, laboratory, 1).

test(edge_cost_includes_penalty, [cleanup(reset_kb)]) :-
    set_safe('коридор'),
    set_room('лаборатория', 100, 80, 100, 'нет', 'выключен'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    edge_cost(corridor, laboratory, 11).

test(edge_cost_closed_gate_fails, [cleanup(reset_kb)]) :-
    set_safe('коридор'),
    set_safe('лаборатория'),
    set_gate('коридор', 'лаборатория', 'закрыт'),
    \+ edge_cost(corridor, laboratory, _).

:- end_tests(astar_penalty).

% ---------------------------------------------------------------------------
% Эвристика
% ---------------------------------------------------------------------------

:- begin_tests(astar_heuristic).

test(heuristic_zero_at_goal, [cleanup(reset_kb)]) :-
    heuristic(laboratory, laboratory, 0).

test(heuristic_direct_neighbor, [cleanup(reset_kb)]) :-
    set_gate('коридор', 'лаборатория', 'открыт'),
    heuristic(corridor, laboratory, 1).

test(heuristic_two_hops, [cleanup(reset_kb)]) :-
    set_gate('коридор', 'лаборатория', 'открыт'),
    set_gate('коридор', 'реакторная', 'открыт'),
    heuristic(laboratory, reactor, 2).

test(heuristic_ignores_penalties, [cleanup(reset_kb)]) :-
    % Даже если помещение затоплено, эвристика — число переходов.
    set_room('лаборатория', 100, 80, 100, 'нет', 'выключен'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    heuristic(corridor, laboratory, 1).

test(heuristic_unreachable_is_zero, [cleanup(reset_kb)]) :-
    set_gate('коридор', 'лаборатория', 'открыт'),
    heuristic(laboratory, reactor, 0).

test(heuristic_does_not_overestimate, [cleanup(reset_kb)]) :-
    % h <= реальная стоимость пути (каждый переход >= 1).
    set_safe('коридор'),
    set_safe('лаборатория'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    heuristic(corridor, laboratory, H),
    astar_cost(corridor, laboratory, Cost),
    H =< Cost.

:- end_tests(astar_heuristic).

% ---------------------------------------------------------------------------
% A* на разных графах
% ---------------------------------------------------------------------------

:- begin_tests(astar_paths).

test(direct_path, [cleanup(reset_kb)]) :-
    set_safe('коридор'),
    set_safe('лаборатория'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    astar_path(corridor, laboratory, [corridor, laboratory]).

test(path_to_self, [cleanup(reset_kb)]) :-
    set_safe('коридор'),
    astar_path(corridor, corridor, [corridor]).

test(two_step_path, [cleanup(reset_kb)]) :-
    set_safe('коридор'),
    set_safe('лаборатория'),
    set_safe('реакторная'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    set_gate('коридор', 'реакторная', 'открыт'),
    astar_path(laboratory, reactor, [laboratory, corridor, reactor]).

test(chooses_shorter_path, [cleanup(reset_kb)]) :-
    % Граф: лаборатория — коридор — склад (2 перехода)
    %       лаборатория — реакторная — склад (2 перехода)
    %       лаборатория — склад (1 переход)
    % A* должен выбрать прямой путь лаборатория → склад.
    set_safe('коридор'),
    set_safe('лаборатория'),
    set_safe('реакторная'),
    set_safe('склад'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    set_gate('коридор', 'склад', 'открыт'),
    set_gate('реакторная', 'лаборатория', 'открыт'),
    set_gate('реакторная', 'склад', 'открыт'),
    set_gate('лаборатория', 'склад', 'открыт'),
    astar_path(laboratory, storage, [laboratory, storage]).

test(bypasses_flooded_room, [cleanup(reset_kb)]) :-
    % Граф: коридор — лаборатория — склад (короткий путь)
    %       коридор — реакторная — склад (длинный путь)
    % Лаборатория сильно затоплена, поэтому A* обходит её.
    set_safe('коридор'),
    set_room('лаборатория', 100, 80, 100, 'нет', 'выключен'),
    set_safe('реакторная'),
    set_safe('склад'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    set_gate('лаборатория', 'склад', 'открыт'),
    set_gate('коридор', 'реакторная', 'открыт'),
    set_gate('реакторная', 'склад', 'открыт'),
    astar_path(corridor, storage, [corridor, reactor, storage]).

test(bypasses_dangerous_room, [cleanup(reset_kb)]) :-
    % Опасное помещение (утечка) тоже обходится, если есть альтернатива.
    set_safe('коридор'),
    set_room('лаборатория', 100, 0, 100, 'обнаружена', 'выключен'),
    set_safe('реакторная'),
    set_safe('склад'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    set_gate('лаборатория', 'склад', 'открыт'),
    set_gate('коридор', 'реакторная', 'открыт'),
    set_gate('реакторная', 'склад', 'открыт'),
    astar_path(corridor, storage, [corridor, reactor, storage]).

test(bypasses_unknown_room, [cleanup(reset_kb)]) :-
    % Помещение без известных данных имеет штраф, поэтому обходится.
    set_safe('коридор'),
    % лаборатория известна только по шлюзу — данных нет.
    set_safe('реакторная'),
    set_safe('склад'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    set_gate('лаборатория', 'склад', 'открыт'),
    set_gate('коридор', 'реакторная', 'открыт'),
    set_gate('реакторная', 'склад', 'открыт'),
    astar_path(corridor, storage, [corridor, reactor, storage]).

test(uses_flooded_room_when_only_option, [cleanup(reset_kb)]) :-
    % Если альтернативы нет, путь идёт через затопленное помещение.
    set_safe('коридор'),
    set_room('лаборатория', 100, 80, 100, 'нет', 'выключен'),
    set_safe('склад'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    set_gate('лаборатория', 'склад', 'открыт'),
    astar_path(corridor, storage, [corridor, laboratory, storage]).

test(cost_includes_penalties, [cleanup(reset_kb)]) :-
    set_safe('коридор'),
    set_room('лаборатория', 100, 80, 100, 'нет', 'выключен'),
    set_safe('склад'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    set_gate('лаборатория', 'склад', 'открыт'),
    % 1 (в лабораторию) + 10 (затопление) + 1 (в склад) = 12
    astar_cost(corridor, storage, 12).

test(route_returns_path_and_cost, [cleanup(reset_kb)]) :-
    set_safe('коридор'),
    set_safe('лаборатория'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    astar_route(corridor, laboratory, [corridor, laboratory], 1).

:- end_tests(astar_paths).

% ---------------------------------------------------------------------------
% Отсутствие маршрута
% ---------------------------------------------------------------------------

:- begin_tests(astar_no_route).

test(no_route_disconnected, [cleanup(reset_kb)]) :-
    set_safe('коридор'),
    set_safe('лаборатория'),
    set_safe('реакторная'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    \+ astar_path(laboratory, reactor, _).

test(closed_gate_blocks_route, [cleanup(reset_kb)]) :-
    set_safe('коридор'),
    set_safe('лаборатория'),
    set_gate('коридор', 'лаборатория', 'закрыт'),
    \+ astar_path(corridor, laboratory, _).

test(blocked_gate_blocks_route, [cleanup(reset_kb)]) :-
    set_safe('коридор'),
    set_safe('лаборатория'),
    set_gate('коридор', 'лаборатория', 'недоступен'),
    \+ astar_path(corridor, laboratory, _).

test(no_route_when_all_gates_closed, [cleanup(reset_kb)]) :-
    set_safe('коридор'),
    set_safe('лаборатория'),
    set_safe('склад'),
    set_gate('коридор', 'лаборатория', 'закрыт'),
    set_gate('коридор', 'склад', 'закрыт'),
    \+ astar_path(laboratory, storage, _).

test(no_route_empty_graph, [cleanup(reset_kb)]) :-
    \+ astar_path(corridor, laboratory, _).

:- end_tests(astar_no_route).

% ---------------------------------------------------------------------------
% Пересчёт при изменении известных условий
% ---------------------------------------------------------------------------

:- begin_tests(astar_recalc).

test(recalc_when_gate_closes, [cleanup(reset_kb)]) :-
    set_safe('коридор'),
    set_safe('лаборатория'),
    set_safe('реакторная'),
    set_safe('склад'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    set_gate('лаборатория', 'склад', 'открыт'),
    set_gate('коридор', 'реакторная', 'открыт'),
    set_gate('реакторная', 'склад', 'открыт'),
    astar_path(corridor, storage, [corridor, laboratory, storage]),
    % Закрываем шлюз коридор—лаборатория: путь пересчитывается.
    set_gate('коридор', 'лаборатория', 'закрыт'),
    astar_path(corridor, storage, [corridor, reactor, storage]).

test(recalc_when_flooding_appears, [cleanup(reset_kb)]) :-
    set_safe('коридор'),
    set_safe('лаборатория'),
    set_safe('реакторная'),
    set_safe('склад'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    set_gate('лаборатория', 'склад', 'открыт'),
    set_gate('коридор', 'реакторная', 'открыт'),
    set_gate('реакторная', 'склад', 'открыт'),
    astar_path(corridor, storage, [corridor, laboratory, storage]),
    % Затапливаем лабораторию: путь пересчитывается в обход.
    set_room('лаборатория', 100, 80, 100, 'нет', 'выключен'),
    astar_path(corridor, storage, [corridor, reactor, storage]).

test(recalc_when_flooding_clears, [cleanup(reset_kb)]) :-
    set_safe('коридор'),
    set_room('лаборатория', 100, 80, 100, 'нет', 'выключен'),
    set_safe('реакторная'),
    set_safe('склад'),
    set_gate('коридор', 'лаборатория', 'открыт'),
    set_gate('лаборатория', 'склад', 'открыт'),
    set_gate('коридор', 'реакторная', 'открыт'),
    set_gate('реакторная', 'склад', 'открыт'),
    astar_path(corridor, storage, [corridor, reactor, storage]),
    % Вода ушла: снова выгоден короткий путь.
    set_safe('лаборатория'),
    astar_path(corridor, storage, [corridor, laboratory, storage]).

test(recalc_when_gate_opens, [cleanup(reset_kb)]) :-
    set_safe('коридор'),
    set_safe('лаборатория'),
    set_gate('коридор', 'лаборатория', 'закрыт'),
    \+ astar_path(corridor, laboratory, _),
    set_gate('коридор', 'лаборатория', 'открыт'),
    astar_path(corridor, laboratory, [corridor, laboratory]).

:- end_tests(astar_recalc).
