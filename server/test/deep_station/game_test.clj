(ns deep-station.game-test
  (:require [clojure.test :refer [deftest is testing]]
            [deep-station.game :as game]
            [deep-station.simulation :as sim]
            [deep-station.station :as station]
            [deep-station.world :as world]))

(def config (station/load-config))
(def thresholds (:thresholds config))

(defn- safe-state []
  {:rooms (:initial-rooms config)
   :resources (:initial-resources config)
   :emergencies {}})

(defn- state-with [path value]
  (assoc-in (safe-state) path value))

(deftest critical-leaks-test
  (testing "утечка в жизненно важном помещении критическая"
    (is (= #{:reactor}
           (game/critical-leaks
            (state-with [:rooms :reactor :leak?] true)))))
  (testing "утечка, зарегистрированная как критическая авария, тоже критическая"
    (is (= #{:laboratory}
           (game/critical-leaks
            (assoc (state-with [:rooms :laboratory :leak?] true)
                   :emergencies {1 {:kind :leak :room :laboratory :level :critical}})))))
  (testing "обычная утечка в нежизненно важном помещении не критическая"
    (is (empty? (game/critical-leaks
                 (state-with [:rooms :laboratory :leak?] true))))))

(deftest unsafe-rooms-test
  (testing "безопасное помещение не попадает в список"
    (is (empty? (game/unsafe-rooms (safe-state) thresholds))))
  (testing "низкое давление, высокое затопление и низкая целостность опасны"
    (is (= #{:control} (game/unsafe-rooms
                        (state-with [:rooms :control :pressure] 59) thresholds)))
    (is (= #{:corridor} (game/unsafe-rooms
                         (state-with [:rooms :corridor :flooding] 21) thresholds)))
    (is (= #{:storage} (game/unsafe-rooms
                        (state-with [:rooms :storage :integrity] 59) thresholds)))))

(deftest defeat-reason-test
  (testing "кислород на критическом пороге — поражение"
    (is (= {:reason :oxygen}
           (game/defeat-reason
            (state-with [:resources :oxygen] (:oxygen-critical thresholds))
            thresholds))))
  (testing "потеря жизненно важного помещения — поражение"
    (is (= {:reason :room-lost :room :reactor}
           (game/defeat-reason
            (state-with [:rooms :reactor :pressure] 19)
            thresholds))))
  (testing "неисправный генератор — поражение"
    (is (= {:reason :systems}
           (game/defeat-reason
            (state-with [:resources :generator] :broken)
            thresholds))))
  (testing "неисправное жизнеобеспечение — поражение"
    (is (= {:reason :systems}
           (game/defeat-reason
            (state-with [:resources :life-support] :broken)
            thresholds))))
  (testing "безопасное состояние — поражения нет"
    (is (nil? (game/defeat-reason (safe-state) thresholds)))))

(deftest victory-ready-test
  (testing "безопасное состояние готово к победе"
    (is (game/victory-ready? (safe-state) thresholds)))
  (testing "критическая утечка мешает победе"
    (is (not (game/victory-ready?
              (state-with [:rooms :reactor :leak?] true) thresholds))))
  (testing "небезопасное помещение мешает победе"
    (is (not (game/victory-ready?
              (state-with [:rooms :laboratory :flooding] 21) thresholds))))
  (testing "неисправная система мешает победе"
    (is (not (game/victory-ready?
              (state-with [:resources :life-support] :broken) thresholds)))))

(deftest evaluate-test
  (testing "победа наступает только после контрольного периода"
    (let [ticks (:victory-ticks thresholds)
          results (reductions (fn [state _]
                                (let [outcome (game/evaluate state thresholds)]
                                  (assoc state
                                         :status (:status outcome)
                                         :victory-ticks (:victory-ticks outcome))))
                              (assoc (safe-state) :victory-ticks 0)
                              (range ticks))]
      (is (= :running (:status (nth results (dec ticks)))))
      (is (= :won (:status (last results))))))
  (testing "сброс счётчика при нарушении условий"
    (is (= {:status :running :victory-ticks 0}
           (game/evaluate (assoc (state-with [:rooms :reactor :leak?] true)
                                 :victory-ticks 5)
                          thresholds))))
  (testing "поражение возвращает причину"
    (is (= {:status :lost :reason :oxygen :room nil :victory-ticks 0}
           (game/evaluate (state-with [:resources :oxygen] 0) thresholds)))))

(deftest simulation-step-game-over-test
  (testing "поражение по кислороду останавливает игру и возвращает событие"
    (let [w (world/create-world config)]
      (world/alter-resources! w assoc :oxygen 0)
      (world/set-status! w :running)
      (let [result (sim/step! w)
            snap (world/snapshot w)]
        (is (= :lost (:status snap)))
        (is (= {:status :lost :reason :oxygen} (:game-over result)))
        (is (nil? (sim/step! w)) "после поражения такты не выполняются"))))
  (testing "победа после контрольного периода"
    (let [w (world/create-world config)]
      (world/alter-room! w :laboratory assoc :leak? false)
      (world/resolve-emergency! w 1)
      (world/set-status! w :running)
      (dotimes [_ (dec (:victory-ticks thresholds))]
        (is (= :running (:status (world/snapshot w))))
        (sim/step! w))
      (let [result (sim/step! w)]
        (is (= :won (:status (world/snapshot w))))
        (is (= {:status :won} (:game-over result)))))))
