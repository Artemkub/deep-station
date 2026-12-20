(ns deep-station.station-test
  (:require [clojure.test :refer [deftest is testing]]
            [deep-station.station :as station]))

(defn- with-config-change [f]
  (let [config (station/load-config)]
    (f (assoc config :rooms (vec (take 8 (:rooms config)))))))

(deftest load-config-test
  (let [config (station/load-config)]
    (is (= 9 (count (:rooms config))))
    (is (= 8 (count (:gates config))))
    (is (= 9 (count (:initial-rooms config))))
    (is (= 100 (get-in config [:initial-resources :oxygen])))
    (is (= 5000 (get-in config [:simulation :tick-interval-ms])))
    (is (= :laboratory (get-in config [:simulation :initial-emergencies 0 :room])))))

(deftest room-descriptions-test
  (let [config (station/load-config)
        laboratory (station/room-by-id config :laboratory)]
    (is (= "лаборатория" (:name laboratory)))
    (is (= "в лаборатории" (:loc laboratory)))
    (is (= "в лабораторию" (:to laboratory)))
    (is (some #{"лаборатория"} (:synonyms laboratory)))
    (is (nil? (station/room-by-id config :unknown)))))

(deftest topology-test
  (let [config (station/load-config)]
    (is (= #{:control :reactor :laboratory :medical :storage :airlock :life-support}
           (set (station/neighbors config :corridor))))
    (is (= #{:reactor} (set (station/neighbors config :engine))))
    (is (= :corridor-laboratory
           (:id (station/gate-between config :corridor :laboratory))))
    (is (= :corridor-laboratory
           (:id (station/gate-between config :laboratory :corridor))))
    (is (nil? (station/gate-between config :control :laboratory)))))

(deftest closed-gate-is-not-a-neighbor-test
  (let [config (station/load-config)
        config (update config :gates
                       (fn [gates]
                         (mapv #(if (= :corridor-laboratory (:id %))
                                  (assoc % :state :closed)
                                  %)
                               gates)))]
    (is (not (some #{:laboratory} (station/neighbors config :corridor))))))

(deftest invalid-config-test
  (testing "значение вне диапазона отклоняется"
    (with-config-change
      (fn [config]
        (let [config (assoc-in config [:initial-rooms :laboratory :pressure] 101)]
          (is (thrown-with-msg? clojure.lang.ExceptionInfo
                                #"Некорректная конфигурация станции"
                                (station/validate-config! config)))))))
  (testing "неизвестное помещение в переходе отклоняется"
    (with-config-change
      (fn [config]
        (let [config (assoc-in config [:gates 0 :a] :unknown)]
          (is (thrown-with-msg? clojure.lang.ExceptionInfo
                                #"Некорректная конфигурация станции"
                                (station/validate-config! config)))))))
  (testing "неполный список помещений отклоняется"
    (with-config-change
      (fn [config]
        (is (thrown-with-msg? clojure.lang.ExceptionInfo
                              #"Некорректная конфигурация станции"
                              (station/validate-config! config)))))))

(deftest invalid-edn-test
  (let [file (java.io.File/createTempFile "station" ".edn")]
    (try
      (spit file "{:rooms [")
      (is (thrown-with-msg? clojure.lang.ExceptionInfo
                            #"Не удалось прочитать конфигурацию станции"
                            (station/load-config file)))
      (finally
        (.delete file)))))
