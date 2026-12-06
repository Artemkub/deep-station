% Ремонтный робот Deep Station (SWI-Prolog).
% См. docs/backlog.md, задачи 16-19.

:- module(deep_station_bot, [main/0]).

:- initialization(main, main).

main :-
    format("Deep Station bot: каркас готов, см. docs/backlog.md~n").
