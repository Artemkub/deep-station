% Ремонтный робот Deep Station (SWI-Prolog).
%
% Точка входа: подключается к серверу как ABYSS-ROBOT и запускает
% автономный цикл (bot/loop.pl): осмотр станции, выбор задачи,
% маршрут через A*, выполнение команд и обработка результата.
%
% Запуск:
%   swipl bot/main.pl
%   swipl bot/main.pl --host 127.0.0.1 --port 5555

:- module(deep_station_bot, [main/0]).

:- use_module(library(optparse)).
:- use_module(network).
:- use_module(loop).

:- initialization(main, main).

% Параметры запуска: хост и порт сервера.
default_host('127.0.0.1').
default_port(5555).

main :-
    catch(parse_args(Args), Error, (print_message(error, Error), halt(1))),
    default_host(HostDefault),
    opt_value(host, Args, Host, HostDefault),
    default_port(PortDefault),
    opt_value(port, Args, Port, PortDefault),
    bot_loop:run(Host, Port).

% opt_value(+Name, +Args, -Value, +Default)
%
% Значение опции из разобранных аргументов. opt_parse/4 возвращает
% терм Name(_) с неозначенной переменной для опций, не указанных в
% командной строке, поэтому проверяется связанность значения.
opt_value(Name, Args, Value, Default) :-
    (   member(Term, Args),
        Term =.. [Name, Value],
        nonvar(Value)
    ->  true
    ;   Value = Default
    ).

% Разбор аргументов командной строки.
parse_args(Args) :-
    current_prolog_flag(argv, Argv),
    opt_spec(Spec),
    opt_parse(Spec, Argv, Args, _Positional).

opt_spec([
    [opt(host), longflags(['host']), type(atom), help('Адрес сервера')],
    [opt(port), longflags(['port']), type(integer), help('Порт сервера')],
    [opt(pause), longflags(['pause']), type(integer), help('Пауза переподключения, с')]
]).
