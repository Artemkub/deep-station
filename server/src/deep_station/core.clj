(ns deep-station.core
  "Точка входа сервера ABYSS-9: собирает мир, сеть, симуляцию, команды и события."
  (:require [deep-station.commands :as commands]
            [deep-station.events :as events]
            [deep-station.network :as network]
            [deep-station.parser :as parser]
            [deep-station.protocol :as protocol]
            [deep-station.simulation :as simulation]
            [deep-station.station :as station]
            [deep-station.world :as world]))

(defn- publish-events!
  "Рассылает события команды: строки — всем, кроме автора; карты
  `{:line строка :to игрок}` — только адресату."
  [bus server events except]
  (let [broadcast (filter string? events)
        targeted  (filter map? events)]
    (events/publish! bus server broadcast except)
    (doseq [{:keys [line to]} targeted]
      (events/publish! bus server [line] except to))))

(defn command-handler
  "Обработчик команд вошедшего игрока: разбор, выполнение одной транзакцией,
  ответ — автору, события — остальным через шину `bus`. Всё отправляется после
  транзакции: сетевые операции внутри неё не выполняются."
  [bus]
  (fn [server conn text]
    (let [w      (:world server)
          action (parser/parse (:config w) text)]
      (case (:error action)
        :incomplete (network/send-line! conn (protocol/incomplete-command-error (:hint action)))
        :unknown    (network/send-line! conn (protocol/unknown-command-error (:hint action)))
        (let [{:keys [reply events]} (commands/run w (:player conn) action)]
          (network/send-line! conn reply)
          (publish-events! bus server events (:id conn)))))))

(defn start!
  "Запускает сервер и такты симуляции. Возвращает `{:server :scheduler :bus}`."
  [world {:keys [port interval-ms]}]
  (let [bus       (events/create-bus)
        server    (network/start-server! world {:port       port
                                                :on-command (command-handler bus)
                                                :publish    (partial events/publish! bus)})
        scheduler (simulation/start! world {:interval-ms interval-ms
                                            :on-tick     (fn [_ result]
                                                           (events/publish-tick! bus server result))})]
    {:server server :scheduler scheduler :bus bus}))

(defn stop!
  "Останавливает такты и сервер, запущенные `start!`."
  [{:keys [server scheduler]}]
  (simulation/stop! scheduler)
  (network/stop-server! server))

(defn -main
  "Запуск: `clj -M:run [порт]`, по умолчанию порт 5555."
  [& [port]]
  (let [{:keys [server]} (start! (world/create-world (station/load-config))
                                 {:port (if port (Long/parseLong port) 5555)})]
    (println (str "ABYSS-9: сервер слушает порт " (network/port server)))))
