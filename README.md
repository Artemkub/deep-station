# Deep Station

[![CI](https://github.com/Artemkub/deep-station/actions/workflows/ci.yml/badge.svg?branch=dev)](https://github.com/Artemkub/deep-station/actions/workflows/ci.yml)

Многопользовательский симулятор управления аварийной подводной исследовательской станцией.

Несколько игроков подключаются к общему серверу и вместе управляют системами станции: устраняют аварии, распределяют ресурсы и поддерживают жизнеобеспечение. Им помогает автономный ремонтный робот на Prolog.

## Компоненты

| Папка | Что | Стек |
|---|---|---|
| `server/` | TCP-сервер: симуляция станции, разбор команд на русском языке, общее состояние на STM, рассылка событий | Clojure, Malli |
| `bot/` | Ремонтный робот: DCG-разбор сообщений, база фактов, приоритеты, A* | SWI-Prolog |
| `scenarios/` | Конфиги станции и сценарии (EDN) | |
| `docs/` | Бэклог, протокол, архитектура | |

Клиент — telnet: игроки подключаются к серверу и вводят команды на русском языке, например «почини насос в машинном отсеке».

## Требования

- JDK 17+ и [Clojure CLI](https://clojure.org/guides/install_clojure)
- [SWI-Prolog](https://www.swi-prolog.org/) 9+
- Telnet-клиент с поддержкой UTF-8: PuTTY (Connection type: Telnet, Window → Translation: UTF-8), `telnet` в Linux/WSL или `ncat`

## Запуск

```bash
# сервер (порт 5555)
cd server && clj -M:run
# тесты сервера / линтер
cd server && clj -M:test
cd server && clj -M:lint

# игрок
telnet localhost 5555

# бот
swipl bot/main.pl
# тесты бота
swipl -g run_tests -t halt bot/tests/test_main.pl
```

## Документация

- [Бэклог и распределение задач](docs/backlog.md)
- [Протокол обмена](docs/protocol.md)
