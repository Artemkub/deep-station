(ns deep-station.world-test
  (:require [clojure.test :refer [deftest is testing]]
            [deep-station.station :as station]
            [deep-station.world :as world]))

(defn- new-world []
  (world/create-world (station/load-config)))

(defn- run-parallel
  "Запускает `threads` потоков, каждый выполняет `(f)` `times` раз. Ждёт все."
  [threads times f]
  (let [start   (promise)
        workers (doall (repeatedly threads
                                   #(future @start (dotimes [_ times] (f)))))]
    (deliver start true)
    (run! deref workers)))

(deftest spend-test
  (let [resources {:oxygen 50 :energy 3}]
    (is (= {:ok {:oxygen 50 :energy 1}} (world/spend resources :energy 2)))
    (is (= :not-enough (get-in (world/spend resources :energy 4) [:error :reason])))
    (is (= :invalid-amount (get-in (world/spend resources :energy 0) [:error :reason])))
    (is (= :invalid-amount (get-in (world/spend resources :energy -5) [:error :reason])))
    (is (= :unknown-resource (get-in (world/spend resources :water 1) [:error :reason])))))

(deftest create-world-test
  (let [w    (new-world)
        snap (world/snapshot w)]
    (is (= 9 (count (:rooms snap))))
    (is (= 8 (count (:gates snap))))
    (is (= 100 (get-in snap [:resources :energy])))
    (is (= {:tick 0 :status :paused} (select-keys snap [:tick :status])))
    (is (= {1 {:id 1 :kind :leak :room :laboratory :level :critical}} (:emergencies snap)))
    (is (= :open (get-in snap [:gates :corridor-laboratory :state])))
    (testing "в состоянии только ref, атомов нет"
      (is (every? #(instance? clojure.lang.Ref %)
                  (concat (vals (:rooms w)) (vals (:gates w))
                          (map w [:resources :players :emergencies :clock])))))))

(deftest snapshot-is-immutable-test
  (let [w    (new-world)
        snap (world/snapshot w)]
    (world/alter-room! w :laboratory assoc :flooding 50)
    (is (= 0 (get-in snap [:rooms :laboratory :flooding])))
    (is (= 50 (get-in (world/snapshot w) [:rooms :laboratory :flooding])))))

(deftest alter-test
  (let [w (new-world)]
    (world/alter-gate! w :corridor-laboratory assoc :state :closed)
    (world/alter-resources! w update :oxygen - 30)
    (let [snap (world/snapshot w)]
      (is (= :closed (get-in snap [:gates :corridor-laboratory :state])))
      (is (= 70 (get-in snap [:resources :oxygen]))))
    (is (= :corridor-laboratory (world/gate-between w :laboratory :corridor)))
    (is (thrown? clojure.lang.ExceptionInfo (world/alter-room! w :kitchen assoc :flooding 1)))))

(deftest players-test
  (let [w (new-world)]
    (is (= {:ok {:room :control :online? true} :resumed? false} (world/join! w "Иван" :control)))
    (is (= :name-taken (get-in (world/join! w "Иван" :corridor) [:error :reason])))
    (testing "после отключения игрок возвращается туда, где был"
      (dosync (alter (:players w) assoc-in ["Иван" :room] :laboratory))
      (world/disconnect! w "Иван")
      (is (false? (get-in (world/snapshot w) [:players "Иван" :online?])))
      (is (= {:ok {:room :laboratory :online? true} :resumed? true}
             (world/join! w "Иван" :control))))
    (world/join! w "ABYSS-ROBOT" :control)
    (is (= #{"Иван" "ABYSS-ROBOT"} (set (keys (:players (world/snapshot w))))))
    (world/leave! w "Иван")
    (is (= #{"ABYSS-ROBOT"} (set (keys (:players (world/snapshot w))))))))

(deftest emergencies-and-clock-test
  (let [w (new-world)
        e (world/add-emergency! w {:kind :pump-failure :room :engine :level :high})]
    (is (= 2 (:id e)))
    (world/resolve-emergency! w 1)
    (is (= #{2} (set (keys (:emergencies (world/snapshot w))))))
    (is (= 1 (world/tick!  w)))
    (world/set-status! w :running)
    (is (= {:tick 1 :status :running} (select-keys (world/snapshot w) [:tick :status])))))

;; Конкурентность

(deftest last-energy-is-spent-once-test
  (testing "50 потоков тратят 100 единиц энергии по одной: успехов ровно 100, запас 0"
    (let [w         (new-world)
          successes (ref 0)]
      (run-parallel 50 10
                    #(when (:ok (world/spend! w :energy 1))
                       (dosync (commute successes inc))))
      (is (= 100 @successes))
      (is (= 0 (get-in (world/snapshot w) [:resources :energy]))))))

(deftest last-units-race-test
  (testing "много потоков одновременно пытаются потратить последние 3 единицы по 2"
    (dotimes [_ 20]
      (let [w (new-world)]
        (world/alter-resources! w assoc :energy 3)
        (let [results (pmap (fn [_] (world/spend! w :energy 2)) (range 10))]
          (is (= 1 (count (filter :ok results))))
          (is (= 1 (get-in (world/snapshot w) [:resources :energy]))))))))

(deftest coordinated-rooms-test
  (testing "перенос воды между помещениями в одной транзакции сохраняет сумму"
    (let [w     (new-world)
          total #(let [rooms (:rooms (world/snapshot w))]
                   (+ (get-in rooms [:laboratory :flooding])
                      (get-in rooms [:corridor :flooding])))]
      (world/alter-room! w :laboratory assoc :flooding 50)
      (world/alter-room! w :corridor assoc :flooding 50)
      (run-parallel 50 1000
                    #(let [[from to] (shuffle [:laboratory :corridor])]
                       (dosync
                        (when (pos? (:flooding @(get-in w [:rooms from])))
                          (world/alter-room! w from update :flooding dec)
                          (world/alter-room! w to update :flooding inc)))))
      (is (= 100 (total)))
      (testing "срезы во время переноса тоже согласованы"
        (let [watcher (future (every? #(= 100 %) (repeatedly 1000 total)))]
          (run-parallel 10 500
                        #(dosync
                          (when (pos? (:flooding @(get-in w [:rooms :laboratory])))
                            (world/alter-room! w :laboratory update :flooding dec)
                            (world/alter-room! w :corridor update :flooding inc))))
          (is (true? @watcher)))))))

(deftest ensure-gate-test
  (testing "решение по шлюзу и изменение игрока — одна транзакция"
    (let [w (new-world)]
      (world/join! w "Иван" :corridor)
      (dosync
       (when (= :open (:state (world/ensure-gate w :corridor-laboratory)))
         (alter (:players w) assoc-in ["Иван" :room] :laboratory)))
      (is (= :laboratory (get-in (world/snapshot w) [:players "Иван" :room]))))))
