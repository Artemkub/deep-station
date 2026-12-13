(ns deep-station.core
  "Точка входа сервера ABYSS-9: собирает мир, сеть, симуляцию и команды."
  (:require [deep-station.commands :as commands]
            [deep-station.network :as network]
            [deep-station.parser :as parser]
            [deep-station.protocol :as protocol]
            [deep-station.simulation :as simulation]
            [deep-station.station :as station]
            [deep-station.world :as world]))

(defn handle-command
  "Команда вошедшего игрока: разбор, выполнение одной транзакцией, ответ автору.
  Отправка идёт после транзакции: сетевые операции внутри неё не выполняются."
  [server conn text]
  (let [w      (:world server)
        action (parser/parse (:config w) text)]
    (network/send-line!
     conn
     (case (:error action)
       :incomplete (protocol/incomplete-command-error (:hint action))
       :unknown    (protocol/unknown-command-error (:hint action))
       (:reply (commands/run w (:player conn) action))))))

(defn -main
  "Запуск: `clj -M:run [порт]`, по умолчанию порт 5555."
  [& [port]]
  (let [world  (world/create-world (station/load-config))
        server (network/start-server! world {:port       (if port (Long/parseLong port) 5555)
                                             :on-command handle-command})]
    (simulation/start! world {})
    (println (str "ABYSS-9: сервер слушает порт " (network/port server)))))
