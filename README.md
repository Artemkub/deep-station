# Deep Station

[![CI](https://github.com/Artemkub/deep-station/actions/workflows/ci.yml/badge.svg?branch=dev)](https://github.com/Artemkub/deep-station/actions/workflows/ci.yml)

Многопользовательский симулятор управления аварийной подводной исследовательской станцией.

| Папка | Что | Стек |
|---|---|---|
| `server/` | Сервер: симуляция станции, общее состояние на STM, обработка команд | Clojure |
| `bot/` | Ремонтный робот | SWI-Prolog |

## Требования

- JDK 17+ и [Clojure CLI](https://clojure.org/guides/install_clojure)
- [SWI-Prolog](https://www.swi-prolog.org/) 9+

## Запуск

```bash
# сервер
cd server && clj -M:run
# тесты и линтер сервера
cd server && clj -M:test
cd server && clj -M:lint

# бот
swipl bot/main.pl
# тесты бота
swipl -g "consult('bot/tests/test_main.pl'), consult('bot/tests/test_network.pl'), consult('bot/tests/test_parser.pl'), consult('bot/tests/test_knowledge.pl'), consult('bot/tests/test_planner.pl'), consult('bot/tests/test_astar.pl'), consult('bot/tests/test_loop.pl'), run_tests" -t halt
```
