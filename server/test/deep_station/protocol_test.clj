(ns deep-station.protocol-test
  "Образцы строк протокола. Эти же строки — образцы для тестов DCG-грамматик бота."
  (:require [clojure.test :refer [deftest is testing]]
            [deep-station.protocol :as p]))

(def lab      {:name "лаборатория" :loc "в лаборатории" :to "в лабораторию"})
(def corridor {:name "коридор" :loc "в коридоре" :to "в коридор"})
(def engine   {:name "машинное отделение" :loc "в машинном отделении" :to "в машинное отделение"})
(def storage  {:name "склад" :loc "на складе" :to "на склад"})

(deftest emergency-test
  (is (= "АВАРИЯ: обнаружена утечка в лаборатории. Уровень опасности: критический."
         (p/emergency {:kind :leak :room lab :level :critical})))
  (is (= "АВАРИЯ: обнаружена поломка насоса в машинном отделении. Уровень опасности: высокий."
         (p/emergency {:kind :pump-failure :room engine :level :high}))))

(deftest room-status-test
  (is (= "ЛАБОРАТОРИЯ: давление=72, затопление=25, целостность=81, утечка=обнаружена, насос=выключен"
         (p/room-status (assoc lab :pressure 72 :flooding 25 :integrity 81 :leak? true :pump :off))))
  (is (= "МАШИННОЕ ОТДЕЛЕНИЕ: давление=100, затопление=0, целостность=100, утечка=нет, насос=включен"
         (p/room-status (assoc engine :pressure 100 :flooding 0 :integrity 100 :leak? false :pump :on)))))

(deftest resources-test
  (is (= "РЕСУРСЫ: кислород=80, энергия=45, генератор=исправен, жизнеобеспечение=работает"
         (p/resources {:oxygen 80 :energy 45 :generator :ok :life-support :working}))))

(deftest gate-test
  (is (= "ШЛЮЗ: лаборатория-коридор=закрыт" (p/gate lab corridor :closed)))
  (is (= "ШЛЮЗ: лаборатория-коридор=недоступен" (p/gate lab corridor :blocked))))

(deftest event-test
  (is (= "СОБЫТИЕ: Иван подключился." (p/player-joined "Иван")))
  (is (= "СОБЫТИЕ: Иван отключился." (p/player-left "Иван")))
  (is (= "СОБЫТИЕ: Иван перешёл в лабораторию." (p/player-moved "Иван" lab)))
  (is (= "СОБЫТИЕ: Иван перешёл на склад." (p/player-moved "Иван" storage)))
  (is (= "СОБЫТИЕ: Иван закрыл шлюз лаборатория-коридор." (p/gate-changed "Иван" lab corridor :closed)))
  (is (= "СОБЫТИЕ: Иван открыл шлюз лаборатория-коридор." (p/gate-changed "Иван" lab corridor :open)))
  (is (= "СОБЫТИЕ: ABYSS-ROBOT устранил утечку в лаборатории." (p/leak-repaired "ABYSS-ROBOT" lab)))
  (is (= "СОБЫТИЕ: Иван включил насос в машинном отделении." (p/pump-switched "Иван" engine true)))
  (is (= "СОБЫТИЕ: Иван выключил насос в машинном отделении." (p/pump-switched "Иван" engine false))))

(deftest answer-test
  (is (= "ОТВЕТ: вы в лаборатории." (p/location lab)))
  (is (= "ОТВЕТ: вы на складе." (p/location storage))))

(deftest error-test
  (is (= "ОШИБКА: шлюз лаборатория-коридор закрыт." (p/gate-closed-error lab corridor)))
  (is (= "ОШИБКА: вы не в лаборатории." (p/not-in-room-error lab)))
  (is (= "ОШИБКА: недостаточно энергии." (p/not-enough-energy-error)))
  (is (= "ОШИБКА: команда не распознана. Наберите «помощь»." (p/unknown-command-error))))

(deftest chat-test
  (is (= "ЧАТ: Иван: робот, почини утечку в лаборатории"
         (p/chat "Иван" "робот, почини утечку в лаборатории")))
  (testing "перевод строки в тексте не ломает протокол"
    (is (= "ЧАТ: Иван: первая вторая" (p/chat "Иван" "первая\r\nвторая\n")))))

(deftest game-test
  (is (= "ИГРА: победа." (p/victory)))
  (is (= "ИГРА: поражение: кислород исчерпан." (p/defeat {:reason :oxygen})))
  (is (= "ИГРА: поражение: потеряно помещение лаборатория."
         (p/defeat {:reason :room-lost :room lab}))))

(deftest unknown-value-test
  (testing "неизвестное значение — ошибка в коде, а не тихая порча строки"
    (is (thrown? clojure.lang.ExceptionInfo (p/emergency {:kind :fire :room lab :level :critical})))
    (is (thrown? clojure.lang.ExceptionInfo (p/gate lab corridor :ajar)))))
