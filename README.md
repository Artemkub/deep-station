# Deep Station

[![CI](https://github.com/Artemkub/deep-station/actions/workflows/ci.yml/badge.svg?branch=dev)](https://github.com/Artemkub/deep-station/actions/workflows/ci.yml)

Многопользовательский симулятор управления аварийной подводной исследовательской станцией.

Несколько игроков подключаются к общему серверу и вместе управляют системами станции: устраняют аварии, распределяют ресурсы и поддерживают жизнеобеспечение. Им помогает автономный ремонтный робот на Prolog.

## Компоненты

| Папка | Что | Стек |
|---|---|---|
| `server/` | Симуляция станции, обработка команд, общее состояние на STM, рассылка обновлений | Clojure, http-kit, jsonista, Malli |
| `client/` | Интерфейс игрока | ClojureScript, shadow-cljs, Reagent |
| `bot/` | Ремонтный робот: база фактов, приоритеты, маршруты A* | SWI-Prolog |
| `scenarios/` | Конфиги станции и сценарии (EDN) | |
| `docs/` | Бэклог, протокол, архитектура | |

## Требования

- JDK 17+ и [Clojure CLI](https://clojure.org/guides/install_clojure)
- Node.js 18+
- [SWI-Prolog](https://www.swi-prolog.org/) 9+

## Запуск

```bash
# сервер
cd server && clj -M:run
# тесты сервера / линтер
cd server && clj -M:test
cd server && clj -M:lint

# клиент (http://localhost:8280)
cd client && npm install && npm run dev

# бот
swipl bot/main.pl
# тесты бота
swipl -g run_tests -t halt bot/tests/test_main.pl
```

## Документация

- [Бэклог и распределение задач](docs/backlog.md)
- [Протокол обмена](docs/protocol.md)
