(ns deep-station.simulation
  "Игровой цикл: развитие станции по тактам.

  Правила такта — чистые функции над обычными данными:
  `(tick-state состояние rates)` → новое состояние. `step!` применяет такт к
  STM-состоянию одной транзакцией, `start!` запускает такты по таймеру."
  (:require [deep-station.emergencies :as emergencies]
            [deep-station.game :as game]
            [deep-station.world :as world])
  (:import (java.util.concurrent Executors ScheduledExecutorService TimeUnit)))

(defn- clamp [x]
  (max 0 (min 100 x)))

;; Правила такта

(defn apply-leaks
  "В помещениях с утечкой растёт затопление, падают давление и целостность.
  Без утечки давление восстанавливается."
  [rooms {:keys [flooding-per-tick pressure-loss-per-tick integrity-loss-per-tick
                 pressure-recovery-per-tick]}]
  (update-vals rooms
               (fn [room]
                 (if (:leak? room)
                   (-> room
                       (update :flooding #(clamp (+ % flooding-per-tick)))
                       (update :pressure #(clamp (- % pressure-loss-per-tick)))
                       (update :integrity #(clamp (- % integrity-loss-per-tick))))
                   (update room :pressure #(clamp (+ % pressure-recovery-per-tick)))))))

(defn- spread-through-gate [rooms {:keys [a b]} spread]
  (let [fa   (get-in rooms [a :flooding])
        fb   (get-in rooms [b :flooding])
        [from to] (if (> fa fb) [a b] [b a])
        flow (min spread (quot (abs (- fa fb)) 2))]
    (if (pos? flow)
      (-> rooms
          (update-in [from :flooding] - flow)
          (update-in [to :flooding] + flow))
      rooms)))

(defn spread-water
  "Вода перетекает через открытые шлюзы из более затопленного помещения в менее.
  За такт через шлюз уходит не больше `water-spread-per-tick` и не больше
  половины разницы, поэтому вода сохраняется и уровни не выходят за 0..100.
  Шлюзы обходятся в порядке id, чтобы такт был детерминированным."
  [rooms gates {:keys [water-spread-per-tick]}]
  (->> (vals gates)
       (filter #(= :open (:state %)))
       (sort-by :id)
       (reduce #(spread-through-gate %1 %2 water-spread-per-tick) rooms)))

(defn update-energy
  "Исправный генератор вырабатывает энергию, станция тратит базовую нагрузку."
  [resources {:keys [energy-production-per-tick energy-consumption-per-tick]}]
  (update resources :energy
          #(clamp (- (+ % (if (= :ok (:generator resources)) energy-production-per-tick 0))
                     energy-consumption-per-tick))))

(defn run-pumps
  "Включённый насос откачивает воду, если хватает энергии на его работу.
  Насосы обслуживаются в порядке id помещений."
  [state {:keys [pump-power pump-drain-per-tick]}]
  (reduce (fn [state id]
            (if (and (= :on (get-in state [:rooms id :pump]))
                     (>= (get-in state [:resources :energy]) pump-power))
              (-> state
                  (update-in [:rooms id :flooding] #(clamp (- % pump-drain-per-tick)))
                  (update-in [:resources :energy] - pump-power))
              state))
          state
          (sort (keys (:rooms state)))))

(defn update-oxygen
  "Экипаж расходует кислород; работающее жизнеобеспечение при наличии энергии
  его восполняет."
  [resources {:keys [oxygen-consumption-per-tick oxygen-production-per-tick]}]
  (let [produce? (and (= :working (:life-support resources))
                      (pos? (:energy resources)))]
    (update resources :oxygen
            #(clamp (+ (- % oxygen-consumption-per-tick)
                       (if produce? oxygen-production-per-tick 0))))))

(defn tick-state
  "Один такт: `{:rooms :gates :resources}` → новое состояние того же вида."
  [state rates]
  (-> state
      (update :rooms apply-leaks rates)
      (update :rooms spread-water (:gates state) rates)
      (update :resources update-energy rates)
      (run-pumps rates)
      (update :resources update-oxygen rates)))

;; Применение к STM-состоянию

(defn- write-if-changed!
  "Изменённое значение записывается, неизменённое защищается `ensure`: такт
  считался по нему, и параллельное изменение должно перезапустить транзакцию."
  [r old new]
  (if (= old new) (ensure r) (ref-set r new)))

(defn- roll-emergency
  "После такта может случиться новая авария: она применяется к состоянию."
  [state seed tick chance]
  (if-let [emergency (emergencies/roll seed tick state chance)]
    [(emergencies/apply-emergency state emergency) emergency]
    [state nil]))

(defn step!
  "Выполняет один такт одной транзакцией, если игра идёт: развитие станции,
  возможная новая авария и проверка условий победы/поражения. Возвращает nil,
  если игра не в статусе :running, иначе

      {:tick        номер
       :emergencies [новые аварии]
       :rooms       {id состояние} — только изменившиеся помещения
       :resources   новые ресурсы или nil, если не изменились
       :game-over   {:status :won} или {:status :lost :reason ...} при окончании}"
  [world]
  (let [{:keys [rates simulation thresholds]} (:config world)]
    (dosync
     (let [clock (ensure (:clock world))]
       (when (= :running (:status clock))
         (let [tick  (inc (:tick clock))
               state {:rooms       (update-vals (:rooms world) deref)
                      :gates       (update-vals (:gates world) ensure)
                      :resources   @(:resources world)
                      :emergencies @(:emergencies world)}
               [new emergency] (roll-emergency (tick-state state rates)
                                               (:seed simulation) tick
                                               (:emergency-chance-per-tick rates))
               new (if emergency
                     (assoc new :emergencies
                            (world/add-emergency (:emergencies state) emergency))
                     new)
               outcome (game/evaluate (assoc new :victory-ticks (:victory-ticks clock))
                                      thresholds)
               game-over (when (#{:won :lost} (:status outcome))
                           (cond-> {:status (:status outcome)}
                             (:reason outcome) (assoc :reason (:reason outcome))
                             (:room outcome) (assoc :room (:room outcome))))
               next-status (:status outcome)]
           (doseq [[id r] (:rooms world)]
             (write-if-changed! r (get-in state [:rooms id]) (get-in new [:rooms id])))
           (write-if-changed! (:resources world) (:resources state) (:resources new))
           (when emergency
             (write-if-changed! (:emergencies world)
                                (:emergencies state)
                                (:emergencies new)))
           (alter (:clock world) assoc
                  :tick tick
                  :status next-status
                  :victory-ticks (:victory-ticks outcome))
           (cond-> {:tick        tick
                    :emergencies (if emergency
                                   [(get (:emergencies new)
                                         (reduce max (keys (:emergencies new))))]
                                   [])
                    :rooms       (into {}
                                       (remove (fn [[id room]]
                                                 (= room (get-in state [:rooms id]))))
                                       (:rooms new))
                    :resources   (when (not= (:resources new) (:resources state))
                                   (:resources new))}
             game-over (assoc :game-over game-over))))))))

;; Таймер

(defn start!
  "Запускает такты каждые `:tick-interval-ms` из конфигурации (или `interval-ms`).
  После каждого выполненного такта вызывает `(on-tick world результат-step!)` —
  уже вне транзакции, поэтому там можно рассылать события. Возвращает
  планировщик для `stop!`."
  [world {:keys [interval-ms on-tick] :or {on-tick (fn [_ _])}}]
  (let [interval  (or interval-ms (get-in world [:config :simulation :tick-interval-ms]))
        scheduler (Executors/newSingleThreadScheduledExecutor)
        task      (fn []
                    (try
                      (when-let [result (step! world)]
                        (on-tick world result))
                      (catch Throwable e
                        (binding [*out* *err*]
                          (println "Ошибка такта симуляции:" (.getMessage e))))))]
    (.scheduleAtFixedRate scheduler ^Runnable task
                          (long interval) (long interval) TimeUnit/MILLISECONDS)
    scheduler))

(defn stop!
  "Останавливает такты, запущенные `start!`, и ждёт завершения текущего такта."
  [^ScheduledExecutorService scheduler]
  (.shutdown scheduler)
  (.awaitTermination scheduler 5 TimeUnit/SECONDS)
  nil)
