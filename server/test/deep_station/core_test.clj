(ns deep-station.core-test
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing use-fixtures]]
            [deep-station.core :as core]
            [deep-station.network :as net]
            [deep-station.station :as station]
            [deep-station.world :as world])
  (:import (java.io BufferedReader InputStreamReader)
           (java.net Socket)
           (java.nio.charset StandardCharsets)))

(def ^:dynamic *app* nil)

(defn- start-app
  "Сервер на свободном порту. Игра на паузе: такты не мешают тестам команд."
  []
  (core/start! (world/create-world (assoc-in (station/load-config) [:rates :emergency-chance-per-tick] 0))
               {:port 0 :interval-ms 20}))

(use-fixtures :each
  (fn [test]
    (binding [*app* (start-app)]
      (try (test) (finally (core/stop! *app*))))))

(defn- connect []
  (let [socket (doto (Socket. "localhost" (int (net/port (:server *app*)))) (.setSoTimeout 5000))]
    {:socket socket
     :in     (BufferedReader. (InputStreamReader. (.getInputStream socket) StandardCharsets/UTF_8))
     :out    (.getOutputStream socket)}))

(defn- send-ln [client text]
  (doto (:out client)
    (.write (.getBytes (str text "\r\n") StandardCharsets/UTF_8))
    (.flush)))

(defn- read-ln [client]
  (.readLine ^BufferedReader (:in client)))

(defn- reply
  "Следующий ответ или ошибка, события по пути пропускаются."
  [client]
  (first (drop-while #(re-find #"^(СОБЫТИЕ|АВАРИЯ|РЕСУРСЫ|[А-ЯЁ ]+: давление)" %)
                     (repeatedly #(read-ln client)))))

(defn- login [player]
  (let [client (connect)]
    (read-ln client)
    (send-ln client player)
    (read-ln client)
    client))

(defn- close-all [clients]
  (doseq [c clients] (.close ^Socket (:socket c))))

(deftest commands-over-network-test
  (let [ivan (login "Иван")
        petr (login "Пётр")]
    (try
      (is (= "СОБЫТИЕ: Пётр подключился." (read-ln ivan)))
      (testing "команда разбирается и выполняется, ответ — автору"
        (send-ln ivan "перейди в коридор")
        (is (= "ОТВЕТ: вы в коридоре." (read-ln ivan))))
      (testing "событие о команде получают остальные"
        (is (= "СОБЫТИЕ: Иван перешёл в коридор." (read-ln petr))))
      (testing "автор своё событие не получает: следующая строка — ответ на новую команду"
        (send-ln ivan "закрой шлюз лаборатория коридор")
        (is (= "ОТВЕТ: шлюз коридор-лаборатория закрыт." (read-ln ivan)))
        (is (= "СОБЫТИЕ: Иван закрыл шлюз коридор-лаборатория." (read-ln petr)))
        (send-ln ivan "иди в лабораторию")
        (is (= "ОШИБКА: шлюз коридор-лаборатория закрыт." (read-ln ivan))))
      (testing "неполная команда и опечатка — подсказки"
        (send-ln ivan "перейди")
        (is (= "ОШИБКА: команда неполная. Например: «перейди в лабораторию»." (read-ln ivan)))
        (send-ln ivan "перийди в коридор")
        (is (= "ОШИБКА: команда не распознана. Возможно, вы имели в виду «перейди в лабораторию»."
               (read-ln ivan))))
      (testing "выход игрока видят остальные"
        (close-all [petr])
        (is (= "СОБЫТИЕ: Пётр отключился." (read-ln ivan))))
      (finally (close-all [ivan petr])))))

(deftest chat-over-network-test
  (let [ivan  (login "Иван")
        petr  (login "Пётр")
        robot (login "Робот")]
    (try
      ;; входы: Иван видит Петра и Робота, Пётр — Робота
      (read-ln ivan) (read-ln ivan)
      (read-ln petr)
      (testing "«скажи всем …» доходит до всех, включая бота"
        (send-ln ivan "скажи всем привет, коллеги")
        (is (= "ЧАТ: Иван: привет, коллеги" (read-ln ivan)))
        (is (= "ЧАТ: Иван: привет, коллеги" (read-ln petr)))
        (is (= "ЧАТ: Иван: привет, коллеги" (read-ln robot))))
      (testing "«скажи <имя> …» доходит только адресату"
        (send-ln ivan "скажи Роботу проверь реактор")
        (is (= "ЧАТ: Иван: проверь реактор" (read-ln ivan)))
        (is (= "ЧАТ: Иван: проверь реактор" (read-ln robot)))
        ;; Пётр не должен получить адресное сообщение: следующая строка — ответ на его команду
        (send-ln petr "покажи ресурсы")
        (is (str/starts-with? (read-ln petr) "РЕСУРСЫ:")))
      (testing "неизвестный адресат — ошибка автору"
        (send-ln ivan "скажи Незнакомцу привет")
        (is (= "ОШИБКА: игрок Незнакомцу не найден." (read-ln ivan))))
      (finally (close-all [ivan petr robot])))))

(deftest tick-events-test
  (let [ivan (login "Иван")]
    (try
      (world/set-status! (get-in *app* [:server :world]) :running)
      (testing "после такта игроки получают состояние изменившихся помещений"
        (let [lines (take 10 (repeatedly #(read-ln ivan)))]
          (is (some #(str/starts-with? % "ЛАБОРАТОРИЯ: давление=") lines)
              "в лаборатории утечка из конфигурации — её состояние меняется каждый такт")))
      (finally (close-all [ivan])))))

(def ^:private actor-gates
  ["коридор склад" "коридор медотсек" "коридор шлюз" "реакторная машинное отделение"])

(deftest same-order-for-everyone-test
  (testing "четыре игрока параллельно переключают шлюзы, три наблюдателя видят одно и то же"
    (let [actors    (doall (for [i (range 4)] (login (str "игрок" i))))
          observers (doall (for [i (range 3)] (login (str "наблюдатель" i))))
          rounds    20]
      (try
        (let [results (doall (pmap (fn [actor gate]
                                     (vec (for [i (range rounds)]
                                            (do (send-ln actor (str (if (even? i) "закрой" "открой")
                                                                    " шлюз " gate))
                                                (reply actor)))))
                                   actors actor-gates))
              expected (* 4 rounds)
              ;; входы других наблюдателей случились до начала и порядок не проверяют
              seen     (doall (pmap (fn [o]
                                      (->> (repeatedly #(read-ln o))
                                           (remove #(str/starts-with? % "СОБЫТИЕ: наблюдатель"))
                                           (take expected)
                                           vec))
                                    observers))]
          (is (every? #(str/starts-with? % "ОТВЕТ: шлюз") (flatten results)))
          (is (= expected (count (first seen))))
          (is (every? #(str/starts-with? % "СОБЫТИЕ: игрок") (first seen)))
          (is (apply = seen) "порядок событий у всех наблюдателей одинаковый"))
        (finally (close-all (concat actors observers)))))))
