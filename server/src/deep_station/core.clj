(ns deep-station.core
  "Точка входа сервера ABYSS-9."
  (:require [deep-station.network :as network]
            [deep-station.simulation :as simulation]
            [deep-station.station :as station]
            [deep-station.world :as world]))

(defn -main
  "Запуск: `clj -M:run [порт]`, по умолчанию порт 5555."
  [& [port]]
  (let [world  (world/create-world (station/load-config))
        server (network/start-server! world {:port (if port (Long/parseLong port) 5555)})]
    (simulation/start! world {})
    (println (str "ABYSS-9: сервер слушает порт " (network/port server)))))
