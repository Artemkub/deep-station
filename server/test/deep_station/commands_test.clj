(ns deep-station.commands-test
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [deep-station.commands :as cmd]
            [deep-station.station :as station]
            [deep-station.world :as world]))

(def config (station/load-config))

(defn- state-with
  "Состояние новой станции, где игрок Иван стоит в помещении `room`.
  На старте в лаборатории утечка (авария 1) — из конфигурации."
  [room]
  (let [w (world/create-world config)]
    (world/join! w "Иван" room)
    (dissoc (world/snapshot w) :tick)))

(defn- exec [state action]
  (cmd/execute config state "Иван" action))

(defn- ok? [result] (contains? result :state))

;; Перемещение

(deftest move-test
  (let [state (state-with :corridor)]
    (testing "через открытый шлюз в соседнее помещение"
      (let [r (exec state {:action :move :room :laboratory})]
        (is (= :laboratory (get-in r [:state :players "Иван" :room])))
        (is (= "ОТВЕТ: вы в лаборатории." (:reply r)))
        (is (= ["СОБЫТИЕ: Иван перешёл в лабораторию."] (:events r)))))
    (testing "уже здесь"
      (is (= {:reply "ОШИБКА: вы уже в коридоре."} (exec state {:action :move :room :corridor}))))
    (testing "нельзя пройти через закрытый шлюз"
      (is (= {:reply "ОШИБКА: шлюз коридор-лаборатория закрыт."}
             (exec (assoc-in state [:gates :corridor-laboratory :state] :closed)
                   {:action :move :room :laboratory}))))
    (testing "нельзя пройти через недоступный шлюз"
      (is (= {:reply "ОШИБКА: шлюз коридор-лаборатория недоступен."}
             (exec (assoc-in state [:gates :corridor-laboratory :state] :blocked)
                   {:action :move :room :laboratory}))))
    (testing "нельзя войти в недоступное (затопленное) помещение"
      (is (= {:reply "ОШИБКА: лаборатория недоступна: сильное затопление."}
             (exec (assoc-in state [:rooms :laboratory :flooding] 70)
                   {:action :move :room :laboratory})))))
  (testing "нет прямого перехода"
    (is (= {:reply "ОШИБКА: перехода центр управления-лаборатория нет."}
           (exec (state-with :control) {:action :move :room :laboratory})))))

;; Шлюзы

(deftest gates-test
  (let [state (state-with :control)]
    (testing "шлюз между двумя помещениями, управлять можно издалека"
      (let [r (exec state {:action :close-gate :rooms [:laboratory :corridor]})]
        (is (= :closed (get-in r [:state :gates :corridor-laboratory :state])))
        (is (= "ОТВЕТ: шлюз коридор-лаборатория закрыт." (:reply r)))
        (is (= ["СОБЫТИЕ: Иван закрыл шлюз коридор-лаборатория."] (:events r)))))
    (testing "одно помещение — шлюз между ним и текущим"
      (let [r (exec state {:action :close-gate :rooms [:corridor]})]
        (is (= :closed (get-in r [:state :gates :control-corridor :state])))))
    (testing "уже закрыт и снова открыт"
      (let [closed (assoc-in state [:gates :corridor-laboratory :state] :closed)]
        (is (= {:reply "ОШИБКА: шлюз коридор-лаборатория уже закрыт."}
               (exec closed {:action :close-gate :rooms [:laboratory :corridor]})))
        (is (= :open (get-in (exec closed {:action :open-gate :rooms [:laboratory :corridor]})
                             [:state :gates :corridor-laboratory :state])))))
    (testing "недоступный шлюз не переключается"
      (is (= {:reply "ОШИБКА: шлюз коридор-лаборатория недоступен."}
             (exec (assoc-in state [:gates :corridor-laboratory :state] :blocked)
                   {:action :open-gate :rooms [:laboratory :corridor]}))))
    (testing "между несоседними помещениями шлюза нет"
      (is (= {:reply "ОШИБКА: перехода центр управления-лаборатория нет."}
             (exec state {:action :close-gate :rooms [:laboratory]}))))))

;; Ремонт

(deftest repair-leak-test
  (let [state (state-with :laboratory)
        r     (exec state {:action :repair :target :leak :room nil})]
    (testing "утечка устранена, целостность восстановлена, авария снята"
      (is (false? (get-in r [:state :rooms :laboratory :leak?])))
      (is (= 100 (get-in r [:state :rooms :laboratory :integrity])))
      (is (empty? (get-in r [:state :emergencies])))
      (is (= "ОТВЕТ: утечка в лаборатории устранена." (:reply r)))
      (is (= ["СОБЫТИЕ: Иван устранил утечку в лаборатории."] (:events r)))))
  (testing "«почини» без цели — то, что сломано здесь"
    (is (ok? (exec (state-with :laboratory) {:action :repair :target nil :room nil}))))
  (testing "нельзя ремонтировать удалённое помещение"
    (is (= {:reply "ОШИБКА: вы не в лаборатории."}
           (exec (state-with :corridor) {:action :repair :target :leak :room :laboratory}))))
  (testing "нечего и нечего именно этого"
    (is (= {:reply "ОШИБКА: нечего ремонтировать в коридоре."}
           (exec (state-with :corridor) {:action :repair :target nil :room nil})))
    (is (= {:reply "ОШИБКА: утечки в коридоре нет."}
           (exec (state-with :corridor) {:action :repair :target :leak :room nil})))
    (is (= {:reply "ОШИБКА: насос в коридоре исправен."}
           (exec (state-with :corridor) {:action :repair :target :pump :room nil}))))
  (testing "нельзя действовать в недоступном помещении"
    (is (= {:reply "ОШИБКА: лаборатория недоступна: сильное затопление."}
           (exec (assoc-in (state-with :laboratory) [:rooms :laboratory :flooding] 90)
                 {:action :repair :target :leak :room nil})))))

(deftest repair-systems-test
  (testing "насос"
    (let [state (-> (state-with :engine)
                    (assoc-in [:rooms :engine :pump] :broken)
                    (assoc-in [:emergencies 2] {:id 2 :kind :pump-failure :room :engine :level :medium}))
          r     (exec state {:action :repair :target :pump :room nil})]
      (is (= :off (get-in r [:state :rooms :engine :pump])))
      (is (= #{1} (set (keys (get-in r [:state :emergencies])))))
      (is (= "ОТВЕТ: насос в машинном отделении починен." (:reply r)))
      (is (= ["СОБЫТИЕ: Иван починил насос в машинном отделении."] (:events r)))))
  (testing "генератор чинится только в реакторной"
    (let [state (assoc-in (state-with :corridor) [:resources :generator] :broken)]
      (is (= {:reply "ОШИБКА: вы не в реакторной."}
             (exec state {:action :repair :target :generator :room nil})))
      (is (= :ok (get-in (exec (assoc-in state [:players "Иван" :room] :reactor)
                               {:action :repair :target :generator :room nil})
                         [:state :resources :generator])))))
  (testing "жизнеобеспечение"
    (let [state (assoc-in (state-with :life-support) [:resources :life-support] :broken)
          r     (exec state {:action :repair :target :life-support :room :life-support})]
      (is (= :working (get-in r [:state :resources :life-support])))
      (is (= "ОТВЕТ: жизнеобеспечение в отсеке жизнеобеспечения починено." (:reply r))))))

;; Насосы

(deftest pumps-test
  (let [state (state-with :laboratory)]
    (testing "включить насос здесь и выключить"
      (let [r (exec state {:action :pump-on :room nil})]
        (is (= :on (get-in r [:state :rooms :laboratory :pump])))
        (is (= "ОТВЕТ: насос в лаборатории включен." (:reply r)))
        (is (= ["СОБЫТИЕ: Иван включил насос в лаборатории."] (:events r)))
        (is (= :off (get-in (exec (:state r) {:action :pump-off :room nil})
                            [:state :rooms :laboratory :pump])))))
    (testing "насосом можно управлять издалека"
      (is (= :on (get-in (exec state {:action :pump-on :room :engine})
                         [:state :rooms :engine :pump]))))
    (testing "нельзя включить насос без энергии"
      (is (= {:reply "ОШИБКА: недостаточно энергии."}
             (exec (assoc-in state [:resources :energy] 4) {:action :pump-on :room nil}))))
    (testing "сломанный и уже включённый"
      (is (= {:reply "ОШИБКА: насос в лаборатории сломан."}
             (exec (assoc-in state [:rooms :laboratory :pump] :broken) {:action :pump-on :room nil})))
      (is (= {:reply "ОШИБКА: насос в лаборатории уже выключен."}
             (exec state {:action :pump-off :room nil}))))))

;; Энергия

(deftest energy-test
  (let [state (-> (state-with :laboratory)
                  (assoc-in [:rooms :laboratory :flooding] 50)
                  (assoc-in [:resources :oxygen] 40))]
    (testing "энергия на насос откачивает воду"
      (let [r (exec state {:action :transfer-energy :amount 20 :target :pump :room nil})]
        (is (= 30 (get-in r [:state :rooms :laboratory :flooding])))
        (is (= 80 (get-in r [:state :resources :energy])))
        (is (= "ОТВЕТ: 20 энергии направлено на насос в лаборатории." (:reply r)))
        (is (= ["СОБЫТИЕ: Иван направил 20 энергии на насос в лаборатории."] (:events r)))))
    (testing "энергия на жизнеобеспечение даёт кислород"
      (let [r (exec state {:action :transfer-energy :amount 25 :target :life-support :room nil})]
        (is (= 65 (get-in r [:state :resources :oxygen])))
        (is (= 75 (get-in r [:state :resources :energy])))))
    (testing "нельзя потратить больше, чем есть"
      (is (= {:reply "ОШИБКА: недостаточно энергии."}
             (exec state {:action :transfer-energy :amount 101 :target :pump :room nil}))))
    (testing "неподходящая цель"
      (is (= {:reply "ОШИБКА: энергию можно направить только на насос или жизнеобеспечение."}
             (exec state {:action :transfer-energy :amount 5 :target :generator :room nil}))))))

;; Чат

(deftest say-test
  (let [state (-> (state-with :corridor)
                  (assoc-in [:players "Пётр"] {:room :corridor :online? true}))]
    (testing "«скажи всем …» — строка чата в ответе и событии для остальных"
      (let [r (exec state {:action :say :to :all :text "привет, коллеги"})]
        (is (= "ЧАТ: Иван: привет, коллеги" (:reply r)))
        (is (= ["ЧАТ: Иван: привет, коллеги"] (:events r)))))
    (testing "«скажи <имя> …» — адресное событие только этому игроку"
      (let [r (exec state {:action :say :to "Петру" :text "проверь реактор"})]
        (is (= "ЧАТ: Иван: проверь реактор" (:reply r)))
        (is (= [{:line "ЧАТ: Иван: проверь реактор" :to "Пётр"}] (:events r)))))
    (testing "неизвестный адресат — ошибка, состояние не меняется"
      (is (= {:reply "ОШИБКА: игрок Незнакомцу не найден."}
             (exec state {:action :say :to "Незнакомцу" :text "привет"}))))
    (testing "имя в именительном падеже тоже находится"
      (is (= [{:line "ЧАТ: Иван: привет" :to "Пётр"}]
             (:events (exec state {:action :say :to "Пётр" :text "привет"})))))))

;; Через STM

(defn- running-world []
  (let [w (world/create-world config)]
    (world/join! w "Иван" :corridor)
    w))

(deftest run-test
  (let [w (running-world)]
    (testing "результат применяется к общему состоянию, :state наружу не отдаётся"
      (let [r (cmd/run w "Иван" {:action :move :room :laboratory})]
        (is (= #{:reply :events} (set (keys r))))
        (is (= :laboratory (get-in (world/snapshot w) [:players "Иван" :room])))))
    (testing "ошибка ничего не меняет"
      (let [before (world/snapshot w)]
        (cmd/run w "Иван" {:action :move :room :control})
        (is (= before (world/snapshot w)))))
    (testing "команды осмотра поддерживаются"
      (is (str/starts-with? (:reply (cmd/run w "Иван" {:action :inspect-station}))
                            "ЦЕНТР УПРАВЛЕНИЯ:")))
    (testing "после конца игры команды не выполняются"
      (world/set-status! w :lost)
      (is (= {:reply "ОШИБКА: игра окончена."}
             (cmd/run w "Иван" {:action :move :room :corridor}))))))

(deftest concurrent-energy-test
  (testing "20 игроков одновременно тратят по 10 энергии из 100: успехов ровно 10"
    (let [w       (running-world)
          players (map #(str "игрок" %) (range 20))]
      (doseq [p players] (world/join! w p :corridor))
      (let [results (doall (pmap #(cmd/run w % {:action :transfer-energy :amount 10
                                                 :target :life-support :room nil})
                                 players))]
        (is (= 10 (count (remove #(re-find #"ОШИБКА" (:reply %)) results))))
        (is (= 0 (get-in (world/snapshot w) [:resources :energy])))))))

(deftest concurrent-gate-test
  (testing "двое одновременно закрывают один шлюз: успешно только один"
    (dotimes [_ 20]
      (let [w (running-world)]
        (world/join! w "Пётр" :corridor)
        (let [results (doall (pmap #(cmd/run w % {:action :close-gate :rooms [:laboratory :corridor]})
                                   ["Иван" "Пётр"]))]
          (is (= 1 (count (filter #(re-find #"^ОТВЕТ" (:reply %)) results)))))))))
