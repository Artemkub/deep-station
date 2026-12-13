(ns deep-station.core-test
  (:require [clojure.test :refer [deftest is testing]]
            [deep-station.core :as core]
            [deep-station.network :as net]
            [deep-station.station :as station]
            [deep-station.world :as world])
  (:import (java.io BufferedReader InputStreamReader)
           (java.net Socket)
           (java.nio.charset StandardCharsets)))

(deftest commands-over-network-test
  (let [server (net/start-server! (world/create-world (station/load-config))
                                  {:port 0 :on-command core/handle-command})]
    (try
      (let [socket (doto (Socket. "localhost" (int (net/port server))) (.setSoTimeout 3000))
            in     (BufferedReader. (InputStreamReader. (.getInputStream socket) StandardCharsets/UTF_8))
            out    (.getOutputStream socket)
            say    (fn [text]
                     (.write out (.getBytes (str text "\r\n") StandardCharsets/UTF_8))
                     (.flush out)
                     (.readLine in))]
        (.readLine in)
        (say "Иван")
        (testing "команда разбирается и выполняется"
          (is (= "ОТВЕТ: вы в коридоре." (say "перейди в коридор")))
          (is (= "ОТВЕТ: шлюз коридор-лаборатория закрыт." (say "закрой шлюз лаборатория коридор")))
          (is (= "ОШИБКА: шлюз коридор-лаборатория закрыт." (say "иди в лабораторию"))))
        (testing "неполная команда и опечатка — подсказки"
          (is (= "ОШИБКА: команда неполная. Например: «перейди в лабораторию»." (say "перейди")))
          (is (= "ОШИБКА: команда не распознана. Возможно, вы имели в виду «перейди в лабораторию»."
                 (say "перийди в коридор")))))
      (finally
        (net/stop-server! server)))))
