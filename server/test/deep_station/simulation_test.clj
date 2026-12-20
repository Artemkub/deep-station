(ns deep-station.simulation-test
  (:require [clojure.test :refer [deftest is testing]]
            [deep-station.simulation :as sim]
            [deep-station.station :as station]
            [deep-station.world :as world]))

(def rates
  {:flooding-per-tick 4
   :pressure-loss-per-tick 3
   :pressure-recovery-per-tick 2
   :integrity-loss-per-tick 2
   :water-spread-per-tick 2
   :pump-power 5
   :pump-drain-per-tick 8
   :oxygen-consumption-per-tick 1
   :oxygen-production-per-tick 2
   :energy-consumption-per-tick 1
   :energy-production-per-tick 3})

(def dry {:pressure 100 :flooding 0 :integrity 100 :leak? false :pump :off})

(defn- room [& kvs] (apply assoc dry kvs))

(defn- gate [id a b state] {:id id :a a :b b :state state})

(defn- total-water [rooms]
  (reduce + (map :flooding (vals rooms))))

(deftest leaks-test
  (testing "утечка: затопление растёт, давление и целостность падают"
    (is (= (room :leak? true :flooding 4 :pressure 97 :integrity 98)
           (:lab (sim/apply-leaks {:lab (room :leak? true)} rates)))))
  (testing "значения не выходят за 0..100"
    (is (= (room :leak? true :flooding 100 :pressure 0 :integrity 0)
           (:lab (sim/apply-leaks {:lab (room :leak? true :flooding 98 :pressure 1 :integrity 1)}
                                  rates)))))
  (testing "после устранения утечки вода не прибывает, давление восстанавливается"
    (is (= (room :flooding 30 :pressure 62)
           (:lab (sim/apply-leaks {:lab (room :flooding 30 :pressure 60)} rates)))))
  (testing "давление восстанавливается не выше 100"
    (is (= 100 (get-in (sim/apply-leaks {:lab (room :pressure 99)} rates) [:lab :pressure])))))

(deftest spread-water-test
  (let [rooms {:lab (room :flooding 40) :corridor (room :flooding 10) :control (room :flooding 0)}]
    (testing "через открытый шлюз уходит не больше water-spread-per-tick"
      (let [result (sim/spread-water rooms {:g1 (gate :g1 :lab :corridor :open)} rates)]
        (is (= 38 (get-in result [:lab :flooding])))
        (is (= 12 (get-in result [:corridor :flooding])))))
    (testing "через закрытый и недоступный шлюз вода не идёт"
      (is (= rooms (sim/spread-water rooms {:g1 (gate :g1 :lab :corridor :closed)
                                            :g2 (gate :g2 :corridor :control :blocked)}
                                     rates))))
    (testing "не больше половины разницы: уровни не перескакивают друг через друга"
      (let [result (sim/spread-water {:a (room :flooding 3) :b (room :flooding 0)}
                                     {:g (gate :g :a :b :open)} rates)]
        (is (= [2 1] (map #(get-in result [% :flooding]) [:a :b])))))
    (testing "вода сохраняется"
      (let [gates  {:g1 (gate :g1 :lab :corridor :open) :g2 (gate :g2 :corridor :control :open)}
            result (nth (iterate #(sim/spread-water % gates rates) rooms) 50)]
        (is (= (total-water rooms) (total-water result)))))))

(deftest energy-test
  (is (= 100 (:energy (sim/update-energy {:energy 100 :generator :ok} rates))))
  (is (= 52 (:energy (sim/update-energy {:energy 50 :generator :ok} rates))))
  (is (= 49 (:energy (sim/update-energy {:energy 50 :generator :broken} rates))))
  (is (= 0 (:energy (sim/update-energy {:energy 0 :generator :broken} rates)))))

(deftest energy-clamp-test
  (is (= 100 (:energy (sim/update-energy {:energy 99 :generator :ok} rates)))))

(deftest pumps-test
  (testing "включённый насос откачивает воду и тратит энергию"
    (let [result (sim/run-pumps {:rooms {:lab (room :flooding 30 :pump :on)}
                                 :resources {:energy 20}}
                                rates)]
      (is (= 22 (get-in result [:rooms :lab :flooding])))
      (is (= 15 (get-in result [:resources :energy])))))
  (testing "без энергии насос не работает"
    (let [state {:rooms {:lab (room :flooding 30 :pump :on)} :resources {:energy 4}}]
      (is (= state (sim/run-pumps state rates)))))
  (testing "выключенный и сломанный насосы не работают"
    (let [state {:rooms {:a (room :flooding 30 :pump :off) :b (room :flooding 30 :pump :broken)}
                 :resources {:energy 50}}]
      (is (= state (sim/run-pumps state rates)))))
  (testing "энергии хватает только на один насос из двух"
    (let [result (sim/run-pumps {:rooms {:a (room :flooding 30 :pump :on)
                                         :b (room :flooding 30 :pump :on)}
                                 :resources {:energy 7}}
                                rates)]
      (is (= [22 30] (map #(get-in result [:rooms % :flooding]) [:a :b])))
      (is (= 2 (get-in result [:resources :energy]))))))

(deftest oxygen-test
  (is (= 51 (:oxygen (sim/update-oxygen {:oxygen 50 :energy 10 :life-support :working} rates))))
  (is (= 49 (:oxygen (sim/update-oxygen {:oxygen 50 :energy 10 :life-support :broken} rates))))
  (is (= 49 (:oxygen (sim/update-oxygen {:oxygen 50 :energy 0 :life-support :working} rates))))
  (is (= 0 (:oxygen (sim/update-oxygen {:oxygen 0 :energy 0 :life-support :broken} rates)))))

(deftest tick-state-test
  (let [config (station/load-config)
        state  {:rooms     (assoc-in (:initial-rooms config) [:laboratory :leak?] true)
                :gates     (-> (into {} (map (juxt :id identity)) (:gates config))
                               (assoc-in [:corridor-reactor :state] :closed))
                :resources (:initial-resources config)}
        after  (nth (iterate #(sim/tick-state % (:rates config)) state) 10)]
    (testing "утечка в лаборатории затапливает её и через открытый шлюз коридор"
      (is (pos? (get-in after [:rooms :laboratory :flooding])))
      (is (pos? (get-in after [:rooms :corridor :flooding])))
      (is (> (get-in after [:rooms :laboratory :flooding])
             (get-in after [:rooms :corridor :flooding]))))
    (testing "давление и целостность лаборатории падают"
      (is (< (get-in after [:rooms :laboratory :pressure]) 100))
      (is (< (get-in after [:rooms :laboratory :integrity]) 100)))
    (testing "за закрытым шлюзом коридор-реакторная сухо"
      (is (zero? (get-in after [:rooms :reactor :flooding])))
      (is (zero? (get-in after [:rooms :engine :flooding]))))))

(deftest step-test
  (let [w (world/create-world (station/load-config))]
    (world/alter-room! w :laboratory assoc :leak? true)
    (testing "на паузе такт не выполняется"
      (is (nil? (sim/step! w)))
      (is (= 0 (:tick (world/snapshot w))))
      (is (= 0 (get-in (world/snapshot w) [:rooms :laboratory :flooding]))))
    (testing "когда игра идёт, такт меняет состояние и номер"
      (world/set-status! w :running)
      (is (= 1 (:tick (sim/step! w))))
      (let [snap (world/snapshot w)]
        (is (= 1 (:tick snap)))
        (is (= 2 (get-in snap [:rooms :laboratory :flooding])) "4 прибыло, 2 ушло в коридор")))))

(deftest step-with-concurrent-commands-test
  (testing "такты и параллельные изменения игроков не теряют друг друга"
    (let [config (-> (station/load-config)
                     (assoc-in [:simulation :initial-emergencies] [])
                     (assoc-in [:thresholds :victory-ticks] Long/MAX_VALUE)
                     (assoc-in [:rates :emergency-chance-per-tick] 0))
          w      (world/create-world config)]
      (world/set-status! w :running)
      (let [ticks   (future (dotimes [_ 200] (sim/step! w)))
            players (doall (for [_ (range 4)]
                             (future (dotimes [_ 200]
                                       (world/alter-gate! w :corridor-laboratory update :state
                                                          {:open :closed :closed :open})))))]
        @ticks
        (run! deref players)
        (let [snap (world/snapshot w)]
          (is (= 200 (:tick snap)))
          (testing "4 × 200 переключений — чётное число, шлюз снова открыт"
            (is (= :open (get-in snap [:gates :corridor-laboratory :state])))))))))

(deftest start-stop-test
  (let [w     (world/create-world (station/load-config))
        third (promise)]
    (world/set-status! w :running)
    (let [scheduler (sim/start! w {:interval-ms 10
                                   :on-tick (fn [_ {:keys [tick]}] (when (= 3 tick) (deliver third tick)))})]
      (is (= 3 (deref third 5000 :timeout)))
      (sim/stop! scheduler)
      (let [tick (:tick (world/snapshot w))]
        (Thread/sleep 50)
        (is (= tick (:tick (world/snapshot w))) "после stop! такты не идут")))))
