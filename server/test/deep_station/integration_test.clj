(ns deep-station.integration-test
  "Интеграционные тесты: настоящий TCP-сервер, несколько клиентов, общее
  состояние на STM.

  А. Конкурентные операции: несколько клиентов одновременно тратят
     ограниченный ресурс (энергию), состояние остаётся корректным.
  Б. Полный сценарий: два оператора и бот, утечка в лаборатории,
     бот её устраняет."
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
  (let [socket (doto (Socket. "localhost" (int (net/port (:server *app*))))
                 (.setSoTimeout 5000))]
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

(defn- reply-any
  "Следующая строка, отличная от события (АВАРИЯ и прочие не пропускаются)."
  [client]
  (first (drop-while #(str/starts-with? % "СОБЫТИЕ")
                     (repeatedly #(read-ln client)))))

(defn- login [player]
  (let [client (connect)]
    (read-ln client)
    (send-ln client player)
    (read-ln client)
    client))

(defn- close-all [clients]
  (doseq [c clients] (.close ^Socket (:socket c))))

(defn- energy-of [world]
  (get-in (world/snapshot world) [:resources :energy]))

;; ---------------------------------------------------------------------------
;; А. Конкурентные операции
;; ---------------------------------------------------------------------------

(deftest concurrent-energy-spending-test
  (testing "несколько клиентов одновременно тратят ограниченную энергию"
    (let [world   (get-in *app* [:server :world])
          ;; 100 энергии, 20 клиентов по 10 — успешно ровно 10
          clients (doall (for [i (range 20)] (login (str "игрок" i))))]
      (try
        (let [results (doall (pmap (fn [client]
                                     (send-ln client "переведи 10 энергии на жизнеобеспечение")
                                     (reply client))
                                   clients))
              ok      (filter #(str/starts-with? % "ОТВЕТ: 10 энергии направлено") results)
              failed  (filter #(str/starts-with? % "ОШИБКА: недостаточно энергии") results)]
          (is (= 10 (count ok)) "ровно 10 команд потратили энергию")
          (is (= 10 (count failed)) "остальные 10 получили отказ")
          (is (= 20 (count results)) "каждый клиент получил ровно один ответ")
          (is (= 0 (energy-of world)) "энергия израсходована без остатка")
          (is (every? #(or (str/starts-with? % "ОТВЕТ:")
                           (str/starts-with? % "ОШИБКА:"))
                      results)
              "ответы только двух видов: успех или отказ"))
        (finally (close-all clients))))))

(deftest concurrent-energy-state-consistent-test
  (testing "после конкурентной траты состояние станции согласовано"
    (let [world   (get-in *app* [:server :world])
          clients (doall (for [i (range 12)] (login (str "оператор" i))))]
      (try
        (let [results  (doall (pmap (fn [client]
                                      (send-ln client "переведи 15 энергии на жизнеобеспечение")
                                      (reply client))
                                    clients))
              ok       (filter #(str/starts-with? % "ОТВЕТ: 15 энергии направлено") results)
              snapshot (world/snapshot world)
              energy   (get-in snapshot [:resources :energy])
              oxygen   (get-in snapshot [:resources :oxygen])]
          (is (= 6 (count ok)) "из 12 попыток по 15 энергии при 100 хватило ровно на 6")
          (is (= 10 energy) "остаток энергии 10: 100 - 6 * 15")
          (is (<= 0 oxygen 100) "кислород в допустимых пределах")
          (is (= 100 oxygen) "кислород не превышает максимум (ограничен 100)"))
        (finally (close-all clients))))))

(deftest concurrent-gate-and-energy-test
  (testing "одновременные операции разных типов не ломают состояние"
    (let [world   (get-in *app* [:server :world])
          spenders (doall (for [i (range 8)] (login (str "тратит" i))))
          gates    (doall (for [i (range 4)] (login (str "шлюз" i))))]
      (try
        (let [spend-results (doall (pmap (fn [c]
                                           (send-ln c "переведи 20 энергии на жизнеобеспечение")
                                           (reply c))
                                         spenders))
              gate-results  (doall (pmap (fn [c]
                                           (send-ln c "закрой шлюз коридор склад")
                                           (reply c))
                                         gates))]
          (is (= 5 (count (filter #(str/starts-with? % "ОТВЕТ: 20 энергии") spend-results)))
              "из 8 попыток по 20 энергии при 100 хватило ровно на 5")
          (is (= 0 (energy-of world)))
          (is (every? #(or (str/starts-with? % "ОТВЕТ: шлюз")
                           (str/starts-with? % "ОШИБКА: шлюз"))
                      gate-results)
              "шлюз закрыт один раз, остальные получили ошибку «уже закрыт»")
          (is (= :closed (get-in (world/snapshot world) [:gates :corridor-storage :state]))))
        (finally (close-all (concat spenders gates)))))))

;; ---------------------------------------------------------------------------
;; Б. Полный сценарий: два оператора и бот, утечка в лаборатории
;; ---------------------------------------------------------------------------

(defn- bot-step
  "Один шаг бота: отправить команду и прочитать ответ, пропуская события."
  [bot command]
  (send-ln bot command)
  (reply bot))

(deftest full-scenario-two-operators-and-bot-test
  (testing "два оператора и бот: утечка в лаборатории, бот её устраняет"
    (let [world (get-in *app* [:server :world])
          ivan  (login "Иван")
          petr  (login "Пётр")
          bot   (login "ABYSS-ROBOT")]
      (try
        ;; входы: Иван видит Петра и бота, Пётр — бота
        (read-ln ivan) (read-ln ivan)
        (read-ln petr)

        (testing "утечка в лаборатории есть с самого начала"
          (let [snapshot (world/snapshot world)]
            (is (true? (get-in snapshot [:rooms :laboratory :leak?])))
            (is (some #(= :leak (:kind %)) (vals (:emergencies snapshot))))))

        (testing "оператор видит аварию и сообщает о ней в чат"
          (send-ln ivan "покажи аварии")
          (is (str/starts-with? (reply-any ivan) "АВАРИЯ: обнаружена утечка в лаборатории"))
          (send-ln ivan "скажи всем утечка в лаборатории")
          (is (= "ЧАТ: Иван: утечка в лаборатории" (read-ln ivan)))
          (is (= "ЧАТ: Иван: утечка в лаборатории" (read-ln petr)))
          (is (= "ЧАТ: Иван: утечка в лаборатории" (read-ln bot))))

        (testing "бот идёт в лабораторию и устраняет утечку"
          ;; бот в центре управления; путь до лаборатории: центр → коридор → лаборатория
          (is (= "ОТВЕТ: вы в коридоре." (bot-step bot "перейди в коридор")))
          (is (= "ОТВЕТ: вы в лаборатории." (bot-step bot "перейди в лабораторию")))
          (is (= "ОТВЕТ: утечка в лаборатории устранена."
                 (bot-step bot "отремонтируй утечку в лаборатории"))))

        (testing "состояние станции обновилось"
          (let [snapshot (world/snapshot world)]
            (is (false? (get-in snapshot [:rooms :laboratory :leak?])))
            (is (= 100 (get-in snapshot [:rooms :laboratory :integrity])))
            (is (not-any? #(= :leak (:kind %)) (vals (:emergencies snapshot))))))

        (testing "операторы получили событие о ремонте"
          ;; Иван: событие о переходе бота в коридор, в лабораторию и о ремонте
          (let [lines (repeatedly 6 #(read-ln ivan))]
            (is (some #(= "СОБЫТИЕ: ABYSS-ROBOT устранил утечку в лаборатории." %) lines)))
          (let [lines (repeatedly 6 #(read-ln petr))]
            (is (some #(= "СОБЫТИЕ: ABYSS-ROBOT устранил утечку в лаборатории." %) lines))))

        (testing "после ремонта аварий нет"
          (send-ln ivan "покажи аварии")
          (is (= "ОТВЕТ: действующих аварий нет." (reply ivan))))

        (finally (close-all [ivan petr bot]))))))

(deftest full-scenario-bot-repairs-after-gate-opened-test
  (testing "оператор закрыл шлюз, бот открывает его и устраняет утечку"
    (let [world (get-in *app* [:server :world])
          ivan  (login "Иван")
          bot   (login "ABYSS-ROBOT")]
      (try
        (read-ln ivan) ;; вход бота
        (testing "оператор закрывает шлюз коридор-лаборатория"
          (send-ln ivan "закрой шлюз коридор лаборатория")
          (is (= "ОТВЕТ: шлюз коридор-лаборатория закрыт." (reply ivan)))
          (is (= :closed (get-in (world/snapshot world) [:gates :corridor-laboratory :state]))))
        (testing "бот открывает шлюз и идёт к утечке"
          (is (= "ОТВЕТ: вы в коридоре." (bot-step bot "перейди в коридор")))
          (is (= "ОТВЕТ: шлюз коридор-лаборатория открыт."
                 (bot-step bot "открой шлюз коридор лаборатория")))
          (is (= "ОТВЕТ: вы в лаборатории." (bot-step bot "перейди в лабораторию")))
          (is (= "ОТВЕТ: утечка в лаборатории устранена."
                 (bot-step bot "отремонтируй утечку в лаборатории"))))
        (testing "утечка устранена"
          (is (false? (get-in (world/snapshot world) [:rooms :laboratory :leak?]))))
        (finally (close-all [ivan bot]))))))
