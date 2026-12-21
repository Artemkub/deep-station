% База знаний ремонтного робота Deep Station.
%
% Собственная модель мира бота: динамические факты, которые обновляются
% по разобранным сообщениям сервера (parse_line/2) и сообщениям игроков
% (parse_message/2). Модель не обязательно полная — бот знает только то,
% что ему сообщили. Отказ сервера (ОШИБКА) исправляет модель.
%
% Динамические факты:
%   room/1          — известное помещение
%   door/3          — шлюз между помещениями: door(A, B, State)
%   pressure/2      — давление в помещении
%   flooding/2      — затопление в помещении
%   integrity/2     — целостность помещения
%   leak/2          — утечка в помещении: leak(Room, true/false)
%   pump/2          — насос в помещении: pump(Room, on/off/broken)
%   resource/2      — ресурс станции: resource(Name, Value)
%   robot_at/1      — где находится робот
%   player_at/2     — где находится игрок: player_at(Player, Room)
%   request/2       — просьба игрока: request(Goal, Room)
%
% Точки входа:
%   reset_kb/0              — очистить базу знаний
%   update_from_line/1      — обновить по разобранной строке сервера
%   update_from_message/1   — обновить по разобранному сообщению игрока
%   apply_error/1           — исправить модель по ошибке сервера
%   apply_event/1           — обновить по событию
%   apply_answer/1          — обновить по ответу сервера

:- module(bot_knowledge, [
    bot_name/1,
    reset_kb/0,
    update_from_line/1,
    update_from_message/1,
    apply_error/1,
    apply_event/1,
    apply_answer/1,
    apply_room_status/1,
    apply_resources/1,
    apply_gate/1,
    apply_emergency/1,
    apply_game/1,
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

% Имя робота в игре. Совпадает с bot_network:bot_name/1; хранится здесь,
% чтобы база знаний могла узнавать робота в строках «ОТВЕТ: <имя> — в ...».
bot_name('ABYSS-ROBOT').

:- use_module(library(lists)).

% ---------------------------------------------------------------------------
% Динамические факты
% ---------------------------------------------------------------------------

:- dynamic room/1.
:- dynamic door/3.
:- dynamic pressure/2.
:- dynamic flooding/2.
:- dynamic integrity/2.
:- dynamic leak/2.
:- dynamic pump/2.
:- dynamic resource/2.
:- dynamic robot_at/1.
:- dynamic player_at/2.
:- dynamic request/2.

% ---------------------------------------------------------------------------
% Очистка базы знаний
% ---------------------------------------------------------------------------

% reset_kb/0 — удаляет все факты модели мира.
reset_kb :-
    retractall(room(_)),
    retractall(door(_, _, _)),
    retractall(pressure(_, _)),
    retractall(flooding(_, _)),
    retractall(integrity(_, _)),
    retractall(leak(_, _)),
    retractall(pump(_, _)),
    retractall(resource(_, _)),
    retractall(robot_at(_)),
    retractall(player_at(_, _)),
    retractall(request(_, _)).

% ---------------------------------------------------------------------------
% Обновление по разобранной строке сервера
% ---------------------------------------------------------------------------

% update_from_line(+Term)
%
% Принимает терм, полученный из parse_line/2, и обновляет модель мира.
% Неизвестные термы игнорируются (бот не обязан понимать всё).
%
% parse_line/2 возвращает «голые» термы без обёртки типа строки:
%   emergency/3, room_status/2, resources/1, gate/3, chat/2, game/1,
%   а также термы ответов (location/1, player_location/3, ...),
%   событий (player_joined/1, player_moved/2, ...) и ошибок
%   (no_leak/1, gate_closed/2, ...). Поэтому диспетчеризация идёт по
%   конкретному терму, а не по обёртке answer/error/event.
update_from_line(emergency(Kind, Room, Level)) :-
    apply_emergency(emergency(Kind, Room, Level)), !.
update_from_line(room_status(Room, Fields)) :-
    apply_room_status(room_status(Room, Fields)), !.
update_from_line(resources(Fields)) :-
    apply_resources(resources(Fields)), !.
update_from_line(gate(A, B, State)) :-
    apply_gate(gate(A, B, State)), !.
update_from_line(chat(Player, Text)) :-
    update_from_chat(Player, Text), !.
update_from_line(game(Game)) :-
    apply_game(Game), !.
update_from_line(Term) :-
    is_answer(Term), !,
    apply_answer(Term).
update_from_line(Term) :-
    is_event(Term), !,
    apply_event(Term).
update_from_line(Term) :-
    is_error(Term), !,
    apply_error(Term).
update_from_line(_) :-
    true.

% is_answer(+Term) — терм является ответом сервера (ОТВЕТ).
is_answer(location(_)).
is_answer(logged_in(_, _, _)).
is_answer(player_location(_, _, _)).
is_answer(repaired(_, _)).
is_answer(pump_switched(_, _)).
is_answer(energy_transferred(_, _, _)).
is_answer(no_emergencies).
is_answer(welcome).
is_answer(goodbye).
is_answer(help_header).
is_answer(help_line(_)).

% is_event(+Term) — терм является событием сервера (СОБЫТИЕ).
is_event(player_joined(_)).
is_event(player_left(_)).
is_event(player_moved(_, _)).
is_event(gate_changed(_, _, _, _)).
is_event(leak_repaired(_, _)).
is_event(pump_switched(_, _, _)).
is_event(system_repaired(_, _, _)).
is_event(energy_transferred(_, _, _, _)).

% is_error(+Term) — терм является ошибкой сервера (ОШИБКА).
is_error(gate_closed(_, _)).
is_error(gate_blocked(_, _)).
is_error(gate_already(_, _, _)).
is_error(not_in_room(_)).
is_error(already_here(_)).
is_error(no_passage(_, _)).
is_error(room_unavailable(_)).
is_error(nothing_to_repair(_)).
is_error(no_leak(_)).
is_error(system_ok(_, _)).
is_error(pump_broken(_)).
is_error(pump_already(_, _)).
is_error(energy_target).
is_error(game_over).
is_error(unsupported_command).
is_error(name_taken(_)).
is_error(invalid_name).
is_error(line_too_long).
is_error(bad_encoding).
is_error(not_enough_energy).
is_error(unknown_command).
is_error(unknown_command(_)).
is_error(incomplete_command(_)).
is_error(no_such_player(_)).

% ---------------------------------------------------------------------------
% Обновление по разобранному сообщению игрока
% ---------------------------------------------------------------------------

% update_from_message(+Term)
%
% Принимает терм, полученный из parse_message/2. Цели (request/2)
% сохраняются как просьбы, факты (fact/2) обновляют модель мира.
update_from_message(request(Goal, Room)) :-
    add_request(Goal, Room), !.
update_from_message(fact(Kind, Room)) :-
    apply_fact(Kind, Room), !.
update_from_message(_) :-
    true.

% apply_fact(+Kind, +Room) — факт из сообщения игрока.
apply_fact(leak, Room) :-
    set_leak(Room, true), !.
apply_fact(pump_broken, Room) :-
    set_pump(Room, broken), !.
apply_fact(pump_off, Room) :-
    set_pump(Room, off), !.
apply_fact(pump_on, Room) :-
    set_pump(Room, on), !.
apply_fact(flooding, Room) :-
    ensure_room(Room), !.
apply_fact(pressure, Room) :-
    ensure_room(Room), !.
apply_fact(integrity, Room) :-
    ensure_room(Room), !.
apply_fact(_, _) :-
    true.

% ---------------------------------------------------------------------------
% АВАРИЯ
% ---------------------------------------------------------------------------

% apply_emergency(+Term) — авария сообщает о помещении и утечке.
apply_emergency(emergency(leak, Room, _Level)) :-
    ensure_room(Room),
    set_leak(Room, true), !.
apply_emergency(emergency(pump_failure, Room, _Level)) :-
    ensure_room(Room),
    set_pump(Room, broken), !.
apply_emergency(emergency(generator_failure, Room, _Level)) :-
    ensure_room(Room),
    set_resource(generator, broken), !.
apply_emergency(emergency(life_support_failure, Room, _Level)) :-
    ensure_room(Room),
    set_resource(life_support, broken), !.
apply_emergency(_) :-
    true.

% ---------------------------------------------------------------------------
% Состояние помещения
% ---------------------------------------------------------------------------

% apply_room_status(+Term) — обновляет все параметры помещения.
apply_room_status(room_status(Room, Fields)) :-
    ensure_room(Room),
    forall(member(Field, Fields), apply_room_field(Room, Field)), !.

apply_room_field(Room, pressure(N)) :-
    set_pressure(Room, N), !.
apply_room_field(Room, flooding(N)) :-
    set_flooding(Room, N), !.
apply_room_field(Room, integrity(N)) :-
    set_integrity(Room, N), !.
apply_room_field(Room, leak(Bool)) :-
    set_leak(Room, Bool), !.
apply_room_field(Room, pump(State)) :-
    set_pump(Room, State), !.
apply_room_field(_, _) :-
    true.

% ---------------------------------------------------------------------------
% Ресурсы
% ---------------------------------------------------------------------------

% apply_resources(+Term) — обновляет ресурсы станции.
apply_resources(resources(Fields)) :-
    forall(member(Field, Fields), apply_resource_field(Field)), !.

apply_resource_field(oxygen(N)) :-
    set_resource(oxygen, N), !.
apply_resource_field(energy(N)) :-
    set_resource(energy, N), !.
apply_resource_field(generator(State)) :-
    set_resource(generator, State), !.
apply_resource_field(life_support(State)) :-
    set_resource(life_support, State), !.
apply_resource_field(_) :-
    true.

% ---------------------------------------------------------------------------
% Шлюз
% ---------------------------------------------------------------------------

% apply_gate(+Term) — обновляет состояние шлюза.
apply_gate(gate(A, B, State)) :-
    ensure_room(A),
    ensure_room(B),
    set_door(A, B, State), !.

% ---------------------------------------------------------------------------
% События
% ---------------------------------------------------------------------------

% apply_event(+Event) — обновляет модель по событию сервера.
apply_event(player_joined(Player)) :-
    ensure_player(Player), !.
apply_event(player_left(Player)) :-
    retractall(player_at(Player, _)), !.
apply_event(player_moved(Player, Room)) :-
    ensure_room(Room),
    set_player_at(Player, Room), !.
apply_event(gate_changed(_Player, A, B, State)) :-
    ensure_room(A),
    ensure_room(B),
    set_door(A, B, State), !.
apply_event(leak_repaired(_Player, Room)) :-
    ensure_room(Room),
    set_leak(Room, false), !.
apply_event(pump_switched(_Player, Room, true)) :-
    ensure_room(Room),
    set_pump(Room, on), !.
apply_event(pump_switched(_Player, Room, false)) :-
    ensure_room(Room),
    set_pump(Room, off), !.
apply_event(system_repaired(_Player, System, Room)) :-
    ensure_room(Room),
    apply_system_repaired(System, Room), !.
apply_event(energy_transferred(_Player, _Amount, _Target, _Room)) :-
    true, !.
apply_event(_) :-
    true.

apply_system_repaired(pump, Room) :-
    set_pump(Room, off), !.
apply_system_repaired(generator, _Room) :-
    set_resource(generator, ok), !.
apply_system_repaired(life_support, _Room) :-
    set_resource(life_support, working), !.
apply_system_repaired(_, _) :-
    true.

% ---------------------------------------------------------------------------
% Ответы сервера
% ---------------------------------------------------------------------------

% apply_answer(+Answer) — обновляет модель по ответу сервера.
apply_answer(location(Room)) :-
    ensure_room(Room),
    set_robot_at(Room), !.
apply_answer(logged_in(_Player, Room, _Resumed)) :-
    ensure_room(Room),
    set_robot_at(Room), !.
apply_answer(player_location(Player, Room, _Online)) :-
    ensure_room(Room),
    set_player_at(Player, Room),
    (   bot_name(Player)
    ->  set_robot_at(Room)
    ;   true
    ), !.
apply_answer(gate(A, B, State)) :-
    ensure_room(A),
    ensure_room(B),
    set_door(A, B, State), !.
apply_answer(repaired(leak, Room)) :-
    ensure_room(Room),
    set_leak(Room, false), !.
apply_answer(repaired(pump, Room)) :-
    ensure_room(Room),
    set_pump(Room, off), !.
apply_answer(repaired(generator, _Room)) :-
    set_resource(generator, ok), !.
apply_answer(repaired(life_support, _Room)) :-
    set_resource(life_support, working), !.
apply_answer(pump_switched(Room, true)) :-
    ensure_room(Room),
    set_pump(Room, on), !.
apply_answer(pump_switched(Room, false)) :-
    ensure_room(Room),
    set_pump(Room, off), !.
apply_answer(energy_transferred(_Amount, _Target, _Room)) :-
    true, !.
apply_answer(no_emergencies) :-
    true, !.
apply_answer(welcome) :-
    true, !.
apply_answer(goodbye) :-
    true, !.
apply_answer(help_header) :-
    true, !.
apply_answer(help_line(_)) :-
    true, !.
apply_answer(_) :-
    true.

% ---------------------------------------------------------------------------
% Ошибки сервера: исправление модели
% ---------------------------------------------------------------------------

% apply_error(+Error) — отказ сервера исправляет модель мира.
%
% Например, если бот считал, что утечка есть, а сервер ответил
% «утечки в лаборатории нет», модель исправляется на leak(Room, false).
apply_error(gate_closed(A, B)) :-
    ensure_room(A),
    ensure_room(B),
    set_door(A, B, closed), !.
apply_error(gate_blocked(A, B)) :-
    ensure_room(A),
    ensure_room(B),
    set_door(A, B, blocked), !.
apply_error(gate_already(A, B, State)) :-
    ensure_room(A),
    ensure_room(B),
    set_door(A, B, State), !.
apply_error(not_in_room(Room)) :-
    ensure_room(Room),
    retractall(robot_at(Room)), !.
apply_error(already_here(Room)) :-
    ensure_room(Room),
    set_robot_at(Room), !.
apply_error(no_passage(A, B)) :-
    ensure_room(A),
    ensure_room(B),
    set_door(A, B, blocked), !.
apply_error(room_unavailable(Room)) :-
    ensure_room(Room), !.
apply_error(nothing_to_repair(Room)) :-
    ensure_room(Room),
    set_leak(Room, false), !.
apply_error(no_leak(Room)) :-
    ensure_room(Room),
    set_leak(Room, false), !.
apply_error(system_ok(System, Room)) :-
    ensure_room(Room),
    apply_system_ok(System, Room), !.
apply_error(pump_broken(Room)) :-
    ensure_room(Room),
    set_pump(Room, broken), !.
apply_error(pump_already(Room, true)) :-
    ensure_room(Room),
    set_pump(Room, on), !.
apply_error(pump_already(Room, false)) :-
    ensure_room(Room),
    set_pump(Room, off), !.
apply_error(energy_target) :-
    true, !.
apply_error(game_over) :-
    true, !.
apply_error(unsupported_command) :-
    true, !.
apply_error(name_taken(_Player)) :-
    true, !.
apply_error(invalid_name) :-
    true, !.
apply_error(line_too_long) :-
    true, !.
apply_error(bad_encoding) :-
    true, !.
apply_error(not_enough_energy) :-
    true, !.
apply_error(unknown_command) :-
    true, !.
apply_error(unknown_command(_Hint)) :-
    true, !.
apply_error(incomplete_command(_Hint)) :-
    true, !.
apply_error(no_such_player(_Player)) :-
    true, !.
apply_error(_) :-
    true.

apply_system_ok(pump, Room) :-
    set_pump(Room, off), !.
apply_system_ok(generator, _Room) :-
    set_resource(generator, ok), !.
apply_system_ok(life_support, _Room) :-
    set_resource(life_support, working), !.
apply_system_ok(_, _) :-
    true.

% ---------------------------------------------------------------------------
% Игра
% ---------------------------------------------------------------------------

apply_game(victory) :-
    true, !.
apply_game(defeat(_Reason)) :-
    true, !.
apply_game(_) :-
    true.

% ---------------------------------------------------------------------------
% Чат
% ---------------------------------------------------------------------------

% update_from_chat(+Player, +Text) — разбирает сообщение игрока из чата.
update_from_chat(_Player, Text) :-
    catch(bot_parser:parse_message(Text, Term), _, fail),
    update_from_message(Term), !.
update_from_chat(_, _) :-
    true.

% ---------------------------------------------------------------------------
% Примитивы обновления фактов (assertz / retract)
% ---------------------------------------------------------------------------

% ensure_room(+Room) — добавляет помещение, если его ещё нет.
ensure_room(Room) :-
    (   room(Room)
    ->  true
    ;   assertz(room(Room))
    ).

% ensure_player(+Player) — игрок известен (без местоположения).
ensure_player(Player) :-
    (   player_at(Player, _)
    ->  true
    ;   assertz(player_at(Player, unknown))
    ).

% set_pressure(+Room, +N) — обновляет давление.
set_pressure(Room, N) :-
    retractall(pressure(Room, _)),
    assertz(pressure(Room, N)).

% set_flooding(+Room, +N) — обновляет затопление.
set_flooding(Room, N) :-
    retractall(flooding(Room, _)),
    assertz(flooding(Room, N)).

% set_integrity(+Room, +N) — обновляет целостность.
set_integrity(Room, N) :-
    retractall(integrity(Room, _)),
    assertz(integrity(Room, N)).

% set_leak(+Room, +Bool) — обновляет утечку.
set_leak(Room, Bool) :-
    retractall(leak(Room, _)),
    assertz(leak(Room, Bool)).

% set_pump(+Room, +State) — обновляет насос.
set_pump(Room, State) :-
    retractall(pump(Room, _)),
    assertz(pump(Room, State)).

% set_resource(+Name, +Value) — обновляет ресурс.
set_resource(Name, Value) :-
    retractall(resource(Name, _)),
    assertz(resource(Name, Value)).

% set_door(+A, +B, +State) — обновляет шлюз (в обе стороны).
set_door(A, B, State) :-
    retractall(door(A, B, _)),
    retractall(door(B, A, _)),
    assertz(door(A, B, State)),
    assertz(door(B, A, State)).

% set_robot_at(+Room) — обновляет местоположение робота.
set_robot_at(Room) :-
    retractall(robot_at(_)),
    assertz(robot_at(Room)).

% set_player_at(+Player, +Room) — обновляет местоположение игрока.
set_player_at(Player, Room) :-
    retractall(player_at(Player, _)),
    assertz(player_at(Player, Room)).

% add_request(+Goal, +Room) — сохраняет просьбу игрока.
add_request(Goal, Room) :-
    (   request(Goal, Room)
    ->  true
    ;   assertz(request(Goal, Room))
    ).

% clear_requests/0 — удаляет все просьбы.
clear_requests :-
    retractall(request(_, _)).

% ---------------------------------------------------------------------------
% Запросы к базе знаний
% ---------------------------------------------------------------------------

known_room(Room) :- room(Room).
known_door(A, B, State) :- door(A, B, State).
known_pressure(Room, N) :- pressure(Room, N).
known_flooding(Room, N) :- flooding(Room, N).
known_integrity(Room, N) :- integrity(Room, N).
known_leak(Room, Bool) :- leak(Room, Bool).
known_pump(Room, State) :- pump(Room, State).
known_resource(Name, Value) :- resource(Name, Value).
known_robot_at(Room) :- robot_at(Room).
known_player_at(Player, Room) :- player_at(Player, Room).
known_request(Goal, Room) :- request(Goal, Room).
