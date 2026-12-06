# Протокол обмена

> Черновик. Фиксируется в спринте 1 (задача 2), далее меняется только через PR с одобрением обоих участников.

Транспорт: WebSocket `/ws`, сообщения JSON:

```json
{"type": "...", "payload": {}, "seq": 0}
```

## Команды клиента → сервер
`join`, `move`, `repair`, `set-power`, `toggle-hatch`, `pump`, `extinguish`

## События сервер → клиент
`welcome`, `snapshot`, `delta`, `alarm`, `ack`, `error`, `game-over`

## Коды ошибок
`invalid-command`, `not-in-compartment`, `insufficient-power`, `already-repairing`, `game-not-running`
