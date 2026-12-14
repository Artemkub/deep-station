% Тесты сетевого слоя робота Deep Station.
%
% Поднимают простой TCP-сервер на Prolog, имитирующий протокол ABYSS-9,
% и проверяют подключение, вход, чтение строк и переподключение.

:- use_module(library(plunit)).
:- use_module(library(socket), [tcp_socket/1, tcp_setopt/2, tcp_bind/2,
                                tcp_listen/2, tcp_open_socket/2, tcp_accept/3]).
:- use_module(library(thread)).
:- use_module(library(option)).

:- use_module('../network', [bot_name/1, tcp_connect/3, close_connection/1,
                             send_line/2, read_line/2, login/4,
                             connect_and_login/5, run_bot/3, start_bot/4,
                             stop_bot/1]).

% ---------------------------------------------------------------------------
% Тестовый TCP-сервер
% ---------------------------------------------------------------------------

% test_server(+Handler, -Port, -ThreadId)
%
% Поднимает TCP-сервер на свободном порту. Handler вызывается в потоке
% на каждое принятое соединение: Handler(StreamPair).
test_server(Handler, Port, ThreadId) :-
    tcp_socket(Socket),
    tcp_setopt(Socket, reuseaddr),
    tcp_bind(Socket, Port),
    tcp_listen(Socket, 5),
    tcp_open_socket(Socket, StreamPair),
    stream_pair(StreamPair, AcceptFd, _),
    assertz(server_socket(StreamPair)),
    thread_create(accept_loop(AcceptFd, Handler), ThreadId, []).

accept_loop(AcceptFd, Handler) :-
    catch(tcp_accept(AcceptFd, Slave, _Peer), _, fail),
    (   Slave == fail
    ->  true
    ;   tcp_open_socket(Slave, ClientPair),
        thread_create(call(Handler, ClientPair), _ClientThread, [detached(true)]),
        accept_loop(AcceptFd, Handler)
    ).

% ---------------------------------------------------------------------------
% Тесты
% ---------------------------------------------------------------------------

:- begin_tests(bot_network).

% Протокол: приветствие, вход, ответ.
test(login_flow, [setup(setup_echo_server), cleanup(cleanup_server)]) :-
    server_port(Port),
    bot_network:tcp_connect('127.0.0.1', Port, Connection),
    bot_network:login(Connection, 'ABYSS-ROBOT', user_output, Reply),
    bot_network:close_connection(Connection),
    % Ответ сервера — строка входа.
    once(sub_string(Reply, _, _, _, "ABYSS-ROBOT")).

% Чтение и отправка строк.
test(send_and_read_line, [setup(setup_echo_server), cleanup(cleanup_server)]) :-
    server_port(Port),
    bot_network:tcp_connect('127.0.0.1', Port, Connection),
    % Вход: приветствие, имя, ответ.
    bot_network:login(Connection, 'ABYSS-ROBOT', user_output, _Reply),
    % Эхо-строка.
    bot_network:send_line(Connection, "привет"),
    bot_network:read_line(Connection, Line),
    bot_network:close_connection(Connection),
    Line == "привет".

% Переподключение: бот переживает обрыв и подключается снова.
test(reconnect, [setup(setup_restartable_server), cleanup(cleanup_server)]) :-
    server_port(Port),
    % Первое подключение.
    bot_network:tcp_connect('127.0.0.1', Port, C1),
    bot_network:close_connection(C1),
    % Сервер перезапускается на том же порту.
    restart_server(Port),
    % Второе подключение проходит.
    bot_network:tcp_connect('127.0.0.1', Port, C2),
    bot_network:close_connection(C2).

:- end_tests(bot_network).

% ---------------------------------------------------------------------------
% Фикстуры
% ---------------------------------------------------------------------------

:- dynamic server_port/1.
:- dynamic server_thread/1.
:- dynamic server_socket/1.

setup_echo_server :-
    test_server(echo_handler, Port, ThreadId),
    assertz(server_port(Port)),
    assertz(server_thread(ThreadId)).

setup_restartable_server :-
    setup_echo_server.

cleanup_server :-
    (   retract(server_thread(ThreadId))
    ->  catch(thread_signal(ThreadId, throw(stop)), _, true),
        catch(thread_join(ThreadId, _), _, true)
    ;   true
    ),
    (   retract(server_socket(StreamPair))
    ->  catch(close(StreamPair), _, true)
    ;   true
    ),
    retractall(server_port(_)).

restart_server(Port) :-
    retractall(server_port(_)),
    (   retract(server_thread(OldThread))
    ->  catch(thread_signal(OldThread, throw(stop)), _, true),
        catch(thread_join(OldThread, _), _, true)
    ;   true
    ),
    (   retract(server_socket(OldPair))
    ->  catch(close(OldPair), _, true)
    ;   true
    ),
    test_server(echo_handler, Port, NewThread),
    assertz(server_port(Port)),
    assertz(server_thread(NewThread)).

% Эхо-обработчик: читает строку, отвечает приветствием и эхом.
% Обрыв соединения клиентом — штатная ситуация, а не ошибка потока.
echo_handler(StreamPair) :-
    catch(echo_session(StreamPair), _, true),
    catch(close(StreamPair), _, true).

echo_session(StreamPair) :-
    stream_pair(StreamPair, Read, Write),
    set_stream(Read, encoding(utf8)),
    set_stream(Write, encoding(utf8)),
    format(Write, "ОТВЕТ: станция ABYSS-9 на связи. Введите имя.~n", []),
    flush_output(Write),
    (   read_line_to_codes(Read, NameCodes),
        NameCodes \== end_of_file
    ->  string_codes(Name, NameCodes),
        format(Write, "ОТВЕТ: вы вошли как ~w. Вы в центре управления.~n", [Name]),
        flush_output(Write),
        echo_loop(Read, Write)
    ;   true
    ).

echo_loop(Read, Write) :-
    (   catch(read_line_to_codes(Read, Codes), _, fail),
        Codes \== end_of_file
    ->  string_codes(Line, Codes),
        format(Write, "~w~n", [Line]),
        flush_output(Write),
        echo_loop(Read, Write)
    ;   true
    ).
