(ns deep-station.world
  "Общее состояние станции на STM.

  Состояние разбито на несколько ref, чтобы независимые изменения не
  конфликтовали, а связанные выполнялись одной транзакцией:

  - по ref на каждое помещение и на каждый шлюз;
  - ref ресурсов, ref игроков (робот — тоже игрок), ref аварий;
  - ref часов: такт и статус игры.

  Атомы не используются. Логика изменений — чистые функции над обычными
  данными, STM-обёртки только применяют их в `dosync`. Сетевые операции
  внутри транзакций не выполняются: транзакция может перезапуститься."
  (:require [deep-station.emergencies :as emergencies]
            [deep-station.station :as station]))

;; Чистые функции

(defn spend
  "Списывает `amount` ресурса `k`. Возвращает `{:ok ресурсы}` или `{:error …}`."
  [resources k amount]
  (let [have (get resources k)]
    (cond
      (not (and (integer? amount) (pos? amount)))
      {:error {:reason :invalid-amount :resource k :amount amount}}

      (not (integer? have))
      {:error {:reason :unknown-resource :resource k}}

      (< have amount)
      {:error {:reason :not-enough :resource k :have have :need amount}}

      :else
      {:ok (assoc resources k (- have amount))})))

(defn- next-id [m]
  (inc (reduce max 0 (keys m))))

(defn add-emergency
  "Добавляет аварию с новым id в карту `{id авария}`."
  [emergencies emergency]
  (let [id (next-id emergencies)]
    (assoc emergencies id (assoc emergency :id id))))

;; Создание

(defn create-world
  "Создаёт состояние станции из проверенной конфигурации `station/load-config`.
  Стартовые аварии из конфигурации сразу применяются к помещениям и ресурсам."
  [config]
  (let [{:keys [initial-rooms gates initial-resources simulation]} config
        initial (:initial-emergencies simulation)
        {:keys [rooms resources]} (reduce emergencies/apply-emergency
                                          {:rooms initial-rooms :resources initial-resources}
                                          initial)]
    {:config      config
     :rooms       (update-vals rooms ref)
     :gates       (into {} (map (juxt :id ref)) gates)
     :resources   (ref resources)
     :players     (ref {})
     :emergencies (ref (reduce add-emergency {} initial))
     :clock       (ref {:tick   (:start-ticks simulation)
                        :status (if (:start-paused? simulation) :paused :running)})}))

(defn- room-ref [world id]
  (or (get-in world [:rooms id])
      (throw (ex-info "Неизвестное помещение" {:room id}))))

(defn- gate-ref [world id]
  (or (get-in world [:gates id])
      (throw (ex-info "Неизвестный шлюз" {:gate id}))))

;; Чтение

(defn snapshot
  "Согласованный срез всего состояния: все ref читаются в одной транзакции."
  [world]
  (dosync
   {:tick        (:tick @(:clock world))
    :status      (:status @(:clock world))
    :rooms       (update-vals (:rooms world) deref)
    :gates       (update-vals (:gates world) deref)
    :resources   @(:resources world)
    :players     @(:players world)
    :emergencies @(:emergencies world)}))

(defn- write-if-changed!
  "Изменённое значение записывается. Неизменённое защищается `ensure`: решение
  принималось с учётом него, и параллельное изменение должно перезапустить
  транзакцию."
  [r old new]
  (if (= old new) (ensure r) (ref-set r new)))

(defn transact!
  "Применяет чистую функцию `(f состояние)` к состоянию станции одной транзакцией.

  `состояние` — карта `{:status :rooms :gates :resources :players :emergencies}`.
  `f` возвращает карту результата; если в ней есть `:state`, изменённые части
  записываются в ref. Возвращается результат без `:state`.
  `f` может выполниться несколько раз при перезапуске транзакции, поэтому
  должна быть без побочных эффектов."
  [world f]
  (dosync
   (let [clock  (ensure (:clock world))
         state  {:status      (:status clock)
                 :rooms       (update-vals (:rooms world) deref)
                 :gates       (update-vals (:gates world) deref)
                 :resources   @(:resources world)
                 :players     @(:players world)
                 :emergencies @(:emergencies world)}
         result (f state)]
     (when-let [new (:state result)]
       (doseq [k [:rooms :gates]
               [id r] (get world k)]
         (write-if-changed! r (get-in state [k id]) (get-in new [k id])))
       (doseq [k [:resources :players :emergencies]]
         (write-if-changed! (get world k) (get state k) (get new k))))
     (dissoc result :state))))

(defn ensure-gate
  "Состояние шлюза, защищённое `ensure` до конца текущей транзакции.

  Нужно, когда решение опирается на шлюз, но транзакция его не меняет:
  например, перемещение игрока через открытый шлюз. Без `ensure` другой игрок
  мог бы закрыть шлюз одновременно, и обе транзакции завершились бы успешно.
  Вызывать только внутри `dosync`."
  [world gate-id]
  (ensure (gate-ref world gate-id)))

(defn gate-between
  "Шлюз между двумя помещениями (id из конфигурации) или nil."
  [world a b]
  (:id (station/gate-between (:config world) a b)))

;; Изменение

(defn alter-room!
  "Применяет `(f состояние-помещения & args)` к помещению `id`."
  [world id f & args]
  (dosync (apply alter (room-ref world id) f args)))

(defn alter-gate!
  "Применяет `(f шлюз & args)` к шлюзу `gate-id`."
  [world gate-id f & args]
  (dosync (apply alter (gate-ref world gate-id) f args)))

(defn alter-resources!
  "Применяет `(f ресурсы & args)` к ресурсам станции."
  [world f & args]
  (dosync (apply alter (:resources world) f args)))

(defn spend!
  "Списывает ресурс, если его хватает. Возвращает результат `spend`.

  Проверка и списание выполняются одной транзакцией: два игрока не могут
  одновременно потратить одну и ту же последнюю единицу."
  [world k amount]
  (dosync
   (let [result (spend @(:resources world) k amount)]
     (when-let [resources (:ok result)]
       (ref-set (:resources world) resources))
     result)))

(defn join!
  "Подключает игрока. Новый игрок появляется в помещении `room`; игрок, который
  отключился раньше, возвращается туда, где был. Имя, под которым кто-то сейчас
  в сети, занято. Возвращает `{:ok игрок :resumed? bool}` или `{:error …}`."
  [world player room]
  (room-ref world room)
  (dosync
   (let [existing (get @(:players world) player)]
     (cond
       (:online? existing)
       {:error {:reason :name-taken :player player}}

       existing
       (let [entry (assoc existing :online? true)]
         (alter (:players world) assoc player entry)
         {:ok entry :resumed? true})

       :else
       (let [entry {:room room :online? true}]
         (alter (:players world) assoc player entry)
         {:ok entry :resumed? false})))))

(defn disconnect!
  "Отмечает игрока как отключённого. Он остаётся на станции в своём помещении."
  [world player]
  (dosync
   (when (contains? @(:players world) player)
     (alter (:players world) assoc-in [player :online?] false)))
  nil)

(defn leave!
  "Убирает игрока со станции."
  [world player]
  (dosync (alter (:players world) dissoc player))
  nil)

(defn add-emergency!
  "Регистрирует аварию и возвращает её с присвоенным id."
  [world emergency]
  (dosync
   (let [emergencies (alter (:emergencies world) add-emergency emergency)]
     (get emergencies (reduce max (keys emergencies))))))

(defn resolve-emergency!
  "Снимает аварию с id `id`."
  [world id]
  (dosync (alter (:emergencies world) dissoc id))
  nil)

(defn tick!
  "Увеличивает номер такта. `commute`: порядок увеличений неважен."
  [world]
  (dosync (:tick (commute (:clock world) update :tick inc))))

(defn set-status!
  "Меняет статус игры: :paused, :running, :won или :lost."
  [world status]
  {:pre [(#{:paused :running :won :lost} status)]}
  (dosync (alter (:clock world) assoc :status status))
  status)
