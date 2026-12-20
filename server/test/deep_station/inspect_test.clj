(ns deep-station.inspect-test
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [deep-station.commands :as cmd]
            [deep-station.inspect :as inspect]
            [deep-station.station :as station]
            [deep-station.world :as world]))

(def config (station/load-config))

(defn- fixed-state
  "Фиксированное состояние: Иван в коридоре, робот в лаборатории, утечка в
  лаборатории (стартовая авария 1)."
  []
  (let [w (world/create-world config)]
    (world/join! w "Иван" :corridor)
    (world/join! w "Робот" :laboratory)
    (dissoc (world/snapshot w) :tick)))

(defn- exec [state action]
  (cmd/execute config state "Иван" action))

(defn- reply-lines [result]
  (str/split (:reply result) #"\r\n"))

;; Осмотр станции

(deftest inspect-station-test
  (let [state (fixed-state)
        lines (inspect/station-lines config state)]
    (testing "все помещения в порядке конфигурации"
      (is (= 9 (count (filter #(re-find #"^(ЦЕНТР УПРАВЛЕНИЯ|КОРИДОР|РЕАКТОРНАЯ|ОТСЕК ЖИЗНЕОБЕСПЕЧЕНИЯ|ЛАБОРАТОРИЯ|МЕДИЦИНСКИЙ ОТСЕК|СКЛАД|ШЛЮЗ|МАШИННОЕ ОТДЕЛЕНИЕ): давление=" %)
                               lines)))))
    (testing "все шлюзы"
      (is (= 8 (count (filter #(re-find #"^ШЛЮЗ: [а-яё ]+-[а-яё ]+=(открыт|закрыт)$" %)
                               lines)))))
    (testing "местоположения игроков и робота"
      (is (some #(= "ОТВЕТ: Иван — в коридоре (в сети)." %) lines))
      (is (some #(= "ОТВЕТ: Робот — в лаборатории (в сети)." %) lines))))
  (testing "команда возвращает те же строки"
    (let [r (exec (fixed-state) {:action :inspect-station})]
      (is (= (inspect/station-lines config (fixed-state)) (reply-lines r))))))

;; Осмотр помещения

(deftest inspect-room-test
  (let [state (fixed-state)]
    (testing "указанное помещение и его шлюзы"
      (let [lines (inspect/room-lines config state "Иван" :laboratory)]
        (is (= "ЛАБОРАТОРИЯ: давление=100, затопление=0, целостность=100, утечка=обнаружена, насос=выключен"
               (first lines)))
        (is (some #(= "ШЛЮЗ: коридор-лаборатория=открыт" %) lines))))
    (testing "без помещения — текущее помещение игрока"
      (let [lines (inspect/room-lines config state "Иван" nil)]
        (is (str/starts-with? (first lines) "КОРИДОР:"))))
    (testing "команда возвращает строки помещения"
      (let [r (exec state {:action :inspect-room :room :laboratory})]
        (is (= (inspect/room-lines config state "Иван" :laboratory)
               (reply-lines r)))))))

;; Ресурсы

(deftest resources-test
  (let [state (fixed-state)]
    (is (= ["РЕСУРСЫ: кислород=100, энергия=100, генератор=исправен, жизнеобеспечение=работает"]
           (inspect/resources-lines state)))
    (is (= (inspect/resources-lines state)
           (reply-lines (exec state {:action :resources}))))))

;; Аварии

(deftest emergencies-test
  (let [state (fixed-state)]
    (testing "действующая авария"
      (is (= ["АВАРИЯ: обнаружена утечка в лаборатории. Уровень опасности: критический."]
             (inspect/emergency-lines config state))))
    (testing "аварий нет"
      (is (= ["ОТВЕТ: действующих аварий нет."]
             (inspect/emergency-lines config (assoc state :emergencies {})))))
    (testing "команда возвращает строки аварий"
      (is (= (inspect/emergency-lines config state)
             (reply-lines (exec state {:action :emergencies})))))))

;; Помощь

(deftest help-test
  (let [lines (inspect/help-lines)]
    (testing "заголовок и список команд"
      (is (= "ОТВЕТ: доступные команды:" (first lines)))
      (is (some #(str/includes? % "осмотри станцию") lines))
      (is (some #(str/includes? % "покажи ресурсы") lines))
      (is (some #(str/includes? % "покажи аварии") lines)))
    (testing "команда возвращает список"
      (is (= lines (reply-lines (exec (fixed-state) {:action :help})))))))

;; Через STM

(deftest run-inspect-test
  (let [w (world/create-world config)]
    (world/join! w "Иван" :corridor)
    (testing "осмотр не меняет состояние"
      (let [before (world/snapshot w)
            r      (cmd/run w "Иван" {:action :inspect-station})]
        (is (= before (world/snapshot w)))
        (is (str/starts-with? (:reply r) "ЦЕНТР УПРАВЛЕНИЯ:"))
        (is (empty? (:events r)))))))
