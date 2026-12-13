(ns deep-station.emergencies-test
  (:require [clojure.test :refer [deftest is testing]]
            [deep-station.emergencies :as em]
            [deep-station.simulation :as sim]
            [deep-station.station :as station]
            [deep-station.world :as world]))

(def dry {:pressure 100 :flooding 0 :integrity 100 :leak? false :pump :off})

(def state
  {:rooms     {:laboratory dry :corridor dry :reactor dry}
   :resources {:oxygen 100 :energy 100 :generator :ok :life-support :working}})

(deftest danger-level-test
  (is (= :critical (em/danger-level :leak :life-support)))
  (is (= :critical (em/danger-level :leak :control)))
  (is (= :high (em/danger-level :leak :laboratory)))
  (is (= :medium (em/danger-level :pump-failure :engine)))
  (is (= :high (em/danger-level :generator-failure :reactor)))
  (is (= :critical (em/danger-level :life-support-failure :life-support))))

(deftest apply-emergency-test
  (is (true? (get-in (em/apply-emergency state {:kind :leak :room :laboratory})
                     [:rooms :laboratory :leak?])))
  (is (= :broken (get-in (em/apply-emergency state {:kind :pump-failure :room :corridor})
                         [:rooms :corridor :pump])))
  (is (= :broken (get-in (em/apply-emergency state {:kind :generator-failure :room :reactor})
                         [:resources :generator])))
  (is (= :broken (get-in (em/apply-emergency state {:kind :life-support-failure :room :life-support})
                         [:resources :life-support]))))

(deftest candidates-test
  (testing "на исправной станции возможны все аварии"
    (is (= (+ 3 3 1 1) (count (em/candidates state)))))
  (testing "повторно не ломается то, что уже сломано"
    (let [broken (-> state
                     (assoc-in [:rooms :laboratory :leak?] true)
                     (assoc-in [:rooms :corridor :pump] :broken)
                     (assoc-in [:resources :generator] :broken)
                     (assoc-in [:resources :life-support] :broken))
          kinds  (set (em/candidates broken))]
      (is (not (kinds {:kind :leak :room :laboratory})))
      (is (not (kinds {:kind :pump-failure :room :corridor})))
      (is (not-any? #(#{:generator-failure :life-support-failure} (:kind %)) kinds))
      (is (= (+ 2 2) (count kinds))))))

(deftest roll-test
  (testing "один seed — одна и та же последовательность аварий"
    (let [run #(mapv (fn [tick] (em/roll 42 tick state 30)) (range 1 200))]
      (is (= (run) (run)))
      (is (some some? (run)))))
  (testing "другой seed — другая последовательность"
    (is (not= (mapv #(em/roll 1 % state 30) (range 1 200))
              (mapv #(em/roll 2 % state 30) (range 1 200)))))
  (testing "вероятность 0 — аварий нет, 100 — авария каждый такт"
    (is (every? nil? (map #(em/roll 42 % state 0) (range 1 100))))
    (is (every? some? (map #(em/roll 42 % state 100) (range 1 100)))))
  (testing "выпавшая авария возможна и имеет уровень опасности"
    (let [e (em/roll 42 7 state 100)]
      (is (some #{(dissoc e :level)} (em/candidates state)))
      (is (= (:level e) (em/danger-level (:kind e) (:room e))))))
  (testing "если ломать нечего, аварии нет"
    (is (nil? (em/roll 42 1 {:rooms {} :resources {:generator :broken :life-support :broken}} 100)))))

(defn- world-with-chance [chance]
  (doto (world/create-world (assoc-in (station/load-config) [:rates :emergency-chance-per-tick] chance))
    (world/set-status! :running)))

(deftest initial-emergency-test
  (testing "стартовая авария из конфигурации применяется к помещению"
    (let [snap (world/snapshot (world/create-world (station/load-config)))]
      (is (true? (get-in snap [:rooms :laboratory :leak?])))
      (is (= :critical (get-in snap [:emergencies 1 :level]))))))

(deftest step-emergencies-test
  (testing "без вероятности аварий такт их не создаёт"
    (let [w (world-with-chance 0)]
      (is (= {:tick 1 :emergencies []} (select-keys (sim/step! w) [:tick :emergencies])))))
  (testing "авария такта регистрируется с новым id и применяется к станции"
    (let [w (world-with-chance 100)
          {[e] :emergencies} (sim/step! w)
          snap (world/snapshot w)]
      (is (= 2 (:id e)))
      (is (= e (get-in snap [:emergencies 2])))
      (is (= (em/apply-emergency (select-keys snap [:rooms :resources]) e)
             (select-keys snap [:rooms :resources])))))
  (testing "две игры с одним seed дают одинаковые аварии"
    (let [run #(let [w (world-with-chance 20)]
                 (dotimes [_ 100] (sim/step! w))
                 (:emergencies (world/snapshot w)))]
      (is (= (run) (run)))
      (is (< 1 (count (run)))))))
