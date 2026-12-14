% Сетевой слой ремонтного робота Deep Station.
%
% Робот подключается к серверу как обычный игрок с именем ABYSS-ROBOT,
% читает строки протокола в UTF-8 и переподключается при обрыве связи.

:- module(bot_network, [
    bot_name/1,
    tcp_connect/3,
    close_connection/1,
    send_line/2,
    read_line/2,
    login/4,
    connect_and_login/5,
    run_bot/3,
    start_bot/4,
    stop_bot/1
]).

:- use_module(library(socket), [tcp_connect/3 as socket_tcp_connect]).
:- use_module(library(thread)).
:- use_module(library(utf8)).

% Имя робота в игре.
bot_name('ABYSS-ROBOT').

% Таймаут чтения строки из сокета (секунды). Нужен, чтобы цикл робота
% (bot/loop.pl: drain/0) не блокировался навсегда, когда сервер молчит:
% по истечении таймаута read_line/2 завершается неудачей, и цикл
% переходит к выбору следующего действия.
read_timeout(0.5).

% tcp_connect(+Host, +Port, -Connection)
%
% Открывает TCP-соединение с сервером. Connection — пара потоков
% (Read, Write), настроенная на UTF-8. Поток чтения получает таймаут
% read_timeout/1, чтобы чтение не блокировало автономный цикл.
tcp_connect(Host, Port, Connection) :-
    Address = Host:Port,
    socket_tcp_connect(Address, StreamPair, [nodelay(true), bypass_proxy(true)]),
    stream_pair(StreamPair, Read, Write),
    set_stream(Read, encoding(utf8)),
    set_stream(Write, encoding(utf8)),
    read_timeout(Timeout),
    set_stream(Read, timeout(Timeout)),
    Connection = connection(StreamPair, Read, Write).

% close_connection(+Connection)
%
% Закрывает соединение. Ошибки закрытия игнорируются: соединение могло
% уже оборваться со стороны сервера.
close_connection(connection(StreamPair, _, _)) :-
    catch(close(StreamPair), _, true).

% send_line(+Connection, +Text)
%
% Отправляет одну строку протокола с завершающим CRLF.
send_line(connection(_, _, Write), Text) :-
    format(Write, "~w~n", [Text]),
    flush_output(Write).

% read_line(+Connection, -Line)
%
% Читает одну строку протокола без завершающего перевода строки.
% При обрыве связи или ошибке чтения завершается неудачей.
read_line(connection(_, Read, _), Line) :-
    catch(read_line_to_codes(Read, Codes), _, fail),
    Codes \== end_of_file,
    string_codes(Line, Codes).

% login(+Connection, +Name, +Out, -Reply)
%
% Проходит вход: читает приветствие, отправляет имя и читает ответ
% сервера. Все входящие строки печатаются в Out. Reply — строка ответа
% на вход.
login(Connection, Name, Out, Reply) :-
    read_line(Connection, Welcome),
    print_line(Out, Welcome),
    send_line(Connection, Name),
    read_line(Connection, Reply),
    print_line(Out, Reply).

% connect_and_login(+Host, +Port, +Name, +Out, -Connection)
%
% Подключается и входит в игру. При ошибке соединение закрывается.
connect_and_login(Host, Port, Name, Out, Connection) :-
    tcp_connect(Host, Port, Connection),
    catch(login(Connection, Name, Out, _Reply), Error,
          (close_connection(Connection), throw(Error))).

% run_bot(+Host, +Port, +Options)
%
% Основной цикл робота: подключается, входит как ABYSS-ROBOT, печатает
% все входящие строки. При обрыве связи ждёт паузу и переподключается.
% Options:
%   pause(+Seconds) — пауза перед переподключением (по умолчанию 1)
%   output(+Stream) — поток для печати строк (по умолчанию user_output)
run_bot(Host, Port, Options) :-
    option(pause(Pause), Options, 1),
    option(output(Out), Options, user_output),
    bot_name(Name),
    catch(loop(Host, Port, Name, Pause, Out), stop, true).

loop(Host, Port, Name, Pause, Out) :-
    (   catch(connect_and_login(Host, Port, Name, Out, Connection), _, fail)
    ->  format(Out, "Бот ~w подключился к ~w:~w~n", [Name, Host, Port]),
        flush_output(Out),
        serve(Connection, Out),
        close_connection(Connection),
        format(Out, "Связь с сервером потеряна, переподключение через ~w с~n", [Pause]),
        flush_output(Out)
    ;   true
    ),
    sleep(Pause),
    loop(Host, Port, Name, Pause, Out).

% print_line(+Out, +Line)
%
% Печатает входящую строку протокола.
print_line(Out, Line) :-
    format(Out, "~w~n", [Line]),
    flush_output(Out).

% serve(+Connection, +Out)
%
% Читает строки, пока связь не оборвётся. При обрыве завершается
% успешно, чтобы цикл переподключения продолжил работу.
serve(Connection, Out) :-
    (   read_line(Connection, Line)
    ->  print_line(Out, Line),
        serve(Connection, Out)
    ;   true
    ).

% start_bot(+Host, +Port, +Options, -ThreadId)
%
% Запускает цикл робота в отдельном потоке. ThreadId можно передать
% в stop_bot/1.
start_bot(Host, Port, Options, ThreadId) :-
    thread_create(run_bot(Host, Port, Options), ThreadId, []).

% stop_bot(+ThreadId)
%
% Останавливает поток робота.
stop_bot(ThreadId) :-
    catch(thread_signal(ThreadId, throw(stop)), _, true),
    catch(thread_join(ThreadId, _), _, true).
