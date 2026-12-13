(ns deep-station.events-test
  (:require [clojure.test :refer [deftest is testing]]
            [deep-station.events :as events]
            [deep-station.station :as station]))

(def config (station/load-config))

(def lab-state {:pressure 97 :flooding 4 :integrity 98 :leak? true :pump :off})

(deftest tick-lines-test
  (testing "аварии, затем помещения по id, затем ресурсы"
    (is (= ["АВАРИЯ: обнаружена поломка насоса в машинном отделении. Уровень опасности: средний."
            "КОРИДОР: давление=100, затопление=2, целостность=100, утечка=нет, насос=выключен"
            "ЛАБОРАТОРИЯ: давление=97, затопление=4, целостность=98, утечка=обнаружена, насос=выключен"
            "РЕСУРСЫ: кислород=100, энергия=98, генератор=исправен, жизнеобеспечение=работает"]
           (events/tick-lines config
                              {:tick        3
                               :emergencies [{:id 2 :kind :pump-failure :room :engine :level :medium}]
                               :rooms       {:laboratory lab-state
                                             :corridor   (assoc lab-state :pressure 100 :flooding 2
                                                                :integrity 100 :leak? false)}
                               :resources   {:oxygen 100 :energy 98 :generator :ok
                                             :life-support :working}}))))
  (testing "ничего не изменилось — строк нет"
    (is (empty? (events/tick-lines config {:tick 4 :emergencies [] :rooms {} :resources nil}))))
  (testing "итог игры добавляется последней строкой"
    (is (= ["ИГРА: победа."]
           (events/tick-lines config {:tick 5 :emergencies [] :rooms {}
                                      :resources nil :game-over {:status :won}})))
    (is (= ["ИГРА: поражение: кислород исчерпан."]
           (events/tick-lines config {:tick 5 :emergencies [] :rooms {}
                                      :resources nil
                                      :game-over {:status :lost :reason :oxygen}})))
    (is (= ["ИГРА: поражение: потеряно помещение лаборатория."]
           (events/tick-lines config {:tick 5 :emergencies [] :rooms {}
                                      :resources nil
                                      :game-over {:status :lost :reason :room-lost
                                                  :room :laboratory}})))))

(deftest publish-in-transaction-test
  (testing "публикация из отменённой транзакции не уходит"
    (let [bus (events/create-bus)]
      (try
        (dosync
         (events/publish! bus {:registry (ref {:conns {}})} ["СОБЫТИЕ: не должно уйти."])
         (throw (ex-info "откат" {})))
        (catch clojure.lang.ExceptionInfo _))
      (await-for 1000 bus)
      (is (= 0 @bus))))
  (testing "после коммита — уходит"
    (let [bus (events/create-bus)]
      (dosync (events/publish! bus {:registry (ref {:conns {}})} ["СОБЫТИЕ: ушло."]))
      (await-for 1000 bus)
      (is (= 1 @bus)))))
