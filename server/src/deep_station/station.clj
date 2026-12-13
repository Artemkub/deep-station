(ns deep-station.station
  "Модель станции и загрузка конфигурации.

  Конфигурация читается из EDN и проверяется Malli до использования. Функции
  модели чистые: они принимают данные и возвращают новые данные, не изменяя
  глобального состояния."
  (:require [clojure.edn :as edn]
            [clojure.java.io :as io]
            [clojure.string :as str]
            [malli.core :as m]
            [malli.error :as me]))

(def room-ids
  #{:control :corridor :reactor :life-support :laboratory
    :medical :storage :airlock :engine})

(def gate-states #{:open :closed :blocked})
(def pump-states #{:on :off :broken})
(def generator-states #{:ok :broken})
(def life-support-states #{:working :broken})
(def emergency-kinds
  #{:leak :pump-failure :generator-failure :life-support-failure})
(def danger-levels #{:low :medium :high :critical})

(def percent?
  [:fn {:error/message "должно быть целым числом от 0 до 100"}
   (fn [x] (and (integer? x) (<= 0 x 100)))])

(def non-negative?
  [:fn {:error/message "должно быть неотрицательным целым числом"}
   (fn [x] (and (integer? x) (<= 0 x)))])

(def positive?
  [:fn {:error/message "должно быть положительным целым числом"}
   (fn [x] (and (integer? x) (pos? x)))])

(def room-id?
  [:fn {:error/message "неизвестное помещение"}
   (fn [x] (contains? room-ids x))])

(def room-name?
  [:fn {:error/message "должно быть непустой строкой"}
   (fn [x] (and (string? x) (not (str/blank? x))))])

(def Room
  [:map
   [:id room-id?]
   [:name room-name?]
   [:loc room-name?]
   [:to room-name?]
   [:synonyms [:vector room-name?]]])

(def Gate
  [:map
   [:id keyword?]
   [:a room-id?]
   [:b room-id?]
   [:state (into [:enum] gate-states)]])

(def RoomState
  [:map
   [:pressure percent?]
   [:flooding percent?]
   [:integrity percent?]
   [:leak? :boolean]
   [:pump (into [:enum] pump-states)]])

(def Resources
  [:map
   [:oxygen percent?]
   [:energy percent?]
   [:generator (into [:enum] generator-states)]
   [:life-support (into [:enum] life-support-states)]])

(def Thresholds
  [:map
   [:oxygen-critical percent?]
   [:pressure-critical percent?]
   [:flooding-critical percent?]
   [:integrity-critical percent?]
   [:safe-pressure percent?]
   [:safe-flooding percent?]
   [:safe-integrity percent?]
   [:victory-ticks positive?]])

(def Rates
  [:map
   [:flooding-per-tick non-negative?]
   [:pressure-loss-per-tick non-negative?]
   [:pressure-recovery-per-tick non-negative?]
   [:integrity-loss-per-tick non-negative?]
   [:water-spread-per-tick non-negative?]
   [:pump-power non-negative?]
   [:pump-drain-per-tick non-negative?]
   [:oxygen-consumption-per-tick non-negative?]
   [:oxygen-production-per-tick non-negative?]
   [:energy-consumption-per-tick non-negative?]
   [:energy-production-per-tick non-negative?]
   [:emergency-chance-per-tick percent?]])

(def Emergency
  [:map
   [:kind (into [:enum] emergency-kinds)]
   [:room room-id?]
   [:level (into [:enum] danger-levels)]])

(def Simulation
  [:map
   [:tick-interval-ms positive?]
   [:seed :int]
   [:start-ticks non-negative?]
   [:start-paused? :boolean]
   [:initial-emergencies [:vector Emergency]]])

(def StationConfig
  [:map
   [:rooms [:vector Room]]
   [:gates [:vector Gate]]
   [:initial-rooms [:map-of room-id? RoomState]]
   [:initial-resources Resources]
   [:thresholds Thresholds]
   [:rates Rates]
   [:simulation Simulation]])

(defn- validation-error [path value errors]
  (ex-info
   (str "Некорректная конфигурация станции в " path ": "
        (str/join "; " (map str errors)))
   {:type ::invalid-config
    :path path
    :value value
    :errors errors}))

(defn- validate! [schema value path]
  (let [explanation (m/explain schema value)]
    (when explanation
      (throw (validation-error path value (me/humanize explanation)))))
  value)

(defn- validate-room-ids! [{:keys [rooms gates initial-rooms]}]
  (let [ids (map :id rooms)
        unique-ids (distinct ids)
        missing-initial (remove (set ids) (keys initial-rooms))
        unknown-gates (remove (set ids) (mapcat (juxt :a :b) gates))]
    (when (not= (count ids) (count unique-ids))
      (throw (validation-error "rooms" rooms ["идентификаторы помещений должны быть уникальны"])))
    (when (not= (count ids) (count room-ids))
      (throw (validation-error "rooms" rooms
                               [(str "должно быть ровно " (count room-ids) " помещений")])))
    (when (seq missing-initial)
      (throw (validation-error "initial-rooms" initial-rooms
                               [(str "нет начального состояния для " (pr-str missing-initial))])))
    (when (seq unknown-gates)
      (throw (validation-error "gates" gates
                               [(str "переходы ссылаются на неизвестные помещения " (pr-str unknown-gates))])))))

(defn- validate-gates! [{:keys [gates]}]
  (let [pairs (map (fn [{:keys [a b]}] (set [a b])) gates)]
    (when (not= (count pairs) (count (distinct pairs)))
      (throw (validation-error "gates" gates ["между одной парой помещений должно быть не более одного перехода"])))))

(defn validate-config!
  "Проверяет конфигурацию и возвращает её без изменений.

  Кроме схемы Malli проверяются ссылочные ограничения: все 9 помещений
  присутствуют, их id уникальны, начальные состояния заданы для каждого
  помещения, а переходы ссылаются только на существующие помещения."
  [config]
  (validate! StationConfig config "station.edn")
  (validate-room-ids! config)
  (validate-gates! config)
  config)

(defn load-config
  "Читает EDN-конфигурацию из `path` и проверяет её.

  По умолчанию используется ресурс `station.edn` из classpath. Ошибки чтения
  и валидации содержат понятное сообщение и исходный путь."
  ([] (load-config (io/resource "station.edn")))
  ([path]
   (let [source (if (instance? java.net.URL path)
                  (slurp path)
                  (slurp (io/file path)))]
     (try
       (validate-config! (edn/read-string source))
       (catch clojure.lang.ExceptionInfo e
         (if (= ::invalid-config (:type (ex-data e)))
           (throw e)
           (throw (ex-info (str "Не удалось прочитать конфигурацию станции: " (.getMessage e))
                           {:type ::invalid-config :path (str path)}
                           e))))
       (catch Exception e
         (throw (ex-info (str "Не удалось прочитать конфигурацию станции: " (.getMessage e))
                         {:type ::invalid-config :path (str path)}
                         e)))))))

(defn room-by-id
  "Находит описание помещения по его id."
  [config id]
  (some #(when (= id (:id %)) %) (:rooms config)))

(defn gate-between
  "Находит переход между двумя помещениями независимо от порядка аргументов."
  [config x y]
  (some (fn [{:keys [a b] :as gate}]
          (when (or (and (= a x) (= b y))
                    (and (= a y) (= b x)))
            gate))
        (:gates config)))

(defn room-state
  "Возвращает начальное состояние помещения из конфигурации."
  [config id]
  (get-in config [:initial-rooms id]))

(defn room-snapshot
  "Собирает описание помещения и его текущее состояние в одну карту."
  [config id state]
  (merge (room-by-id config id) state))

(defn neighbors
  "Возвращает соседние помещения, доступные через открытые переходы."
  [config id]
  (->> (:gates config)
       (filter #(= :open (:state %)))
       (keep (fn [{:keys [a b]}]
               (cond
                 (= a id) b
                 (= b id) a
                 :else nil)))
       distinct
       vec))
