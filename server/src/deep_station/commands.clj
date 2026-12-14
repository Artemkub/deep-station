(ns deep-station.commands
  "Выполнение команд игроков.

  `execute` — чистая функция: конфигурация, состояние станции, игрок и действие
  от парсера → результат. Результат — карта:

  - `:reply`  — строка протокола для автора команды;
  - `:events` — строки протокола для остальных игроков либо карты
    `{:line строка :to игрок}` для адресной доставки;
  - `:state`  — новое состояние, если команда его меняет.

  При ошибке в результате только `:reply` со строкой `ОШИБКА:`, состояние не
  меняется. `execute` — мультиметод по `:action`: новые команды (осмотр, чат)
  добавляются своими методами в своих пространствах имён."
  (:require [clojure.string :as str]
            [deep-station.inspect :as inspect]
            [deep-station.parser :as parser]
            [deep-station.protocol :as protocol]
            [deep-station.station :as station]
            [deep-station.world :as world]))

;; Общие проверки

(defn- room [config id]
  (station/room-by-id config id))

(defn- player-room [state player]
  (get-in state [:players player :room]))

(defn find-gate
  "Шлюз между помещениями `a` и `b` (в любом порядке) или nil."
  [state a b]
  (some (fn [gate] (when (= (hash-set a b) (hash-set (:a gate) (:b gate))) gate))
        (vals (:gates state))))

(defn room-available?
  "Помещение доступно, пока затопление ниже критического порога."
  [config state id]
  (< (get-in state [:rooms id :flooding])
     (get-in config [:thresholds :flooding-critical])))

(defn- error [line]
  {:reply line})

(defn- done [state reply & events]
  {:state state :reply reply :events (vec events)})

;; Команды

(defmulti execute
  "Выполняет действие `action` игрока `player`. См. описание пространства имён."
  (fn [_config _state _player action] (:action action)))

(defmethod execute :default [_ _ _ _]
  (error (protocol/unsupported-command-error)))

(defmethod execute :move [config state player {to :room}]
  (let [from (player-room state player)
        gate (find-gate state from to)]
    (cond
      (= from to)                         (error (protocol/already-here-error (room config to)))
      (nil? gate)                         (error (protocol/no-passage-error (room config from) (room config to)))
      (= :closed (:state gate))           (error (protocol/gate-closed-error (room config (:a gate)) (room config (:b gate))))
      (= :blocked (:state gate))          (error (protocol/gate-blocked-error (room config (:a gate)) (room config (:b gate))))
      (not (room-available? config state to)) (error (protocol/room-unavailable-error (room config to)))
      :else
      (done (assoc-in state [:players player :room] to)
            (protocol/location (room config to))
            (protocol/player-moved player (room config to))))))

(defn- switch-gate [config state player rooms target]
  (let [[a b] (if (= 1 (count rooms)) [(player-room state player) (first rooms)] rooms)
        gate  (find-gate state a b)]
    (if (nil? gate)
      (error (protocol/no-passage-error (room config a) (room config b)))
      (let [ra (room config (:a gate))
            rb (room config (:b gate))]
        (cond
          (= :blocked (:state gate)) (error (protocol/gate-blocked-error ra rb))
          (= target (:state gate))   (error (protocol/gate-already-error ra rb target))
          :else
          (done (assoc-in state [:gates (:id gate) :state] target)
                (protocol/gate-answer ra rb target)
                (protocol/gate-changed player ra rb target)))))))

(defmethod execute :open-gate [config state player {:keys [rooms]}]
  (switch-gate config state player rooms :open))

(defmethod execute :close-gate [config state player {:keys [rooms]}]
  (switch-gate config state player rooms :closed))

;; Ремонт

(def ^:private system-rooms
  "Где находятся общие системы станции."
  {:generator :reactor :life-support :life-support})

(defn- broken-here
  "Что можно отремонтировать в помещении `id`, по приоритету."
  [state id]
  (cond-> []
    (get-in state [:rooms id :leak?])                 (conj :leak)
    (= :broken (get-in state [:rooms id :pump]))      (conj :pump)
    (and (= :reactor id)
         (= :broken (get-in state [:resources :generator])))     (conj :generator)
    (and (= :life-support id)
         (= :broken (get-in state [:resources :life-support])))  (conj :life-support)))

(defn- resolve-emergencies
  "Снимает аварии, устранённые ремонтом `target` в помещении `id`."
  [emergencies target id]
  (let [kind ({:leak :leak :pump :pump-failure
               :generator :generator-failure :life-support :life-support-failure} target)]
    (into {} (remove (fn [[_ e]] (and (= kind (:kind e)) (= id (:room e))))) emergencies)))

(defn- repair-state
  "Ремонт: утечка закрывается и целостность восстанавливается, сломанная
  система снова исправна."
  [state target id]
  (-> (case target
        :leak         (update-in state [:rooms id] assoc :leak? false :integrity 100)
        :pump         (assoc-in state [:rooms id :pump] :off)
        :generator    (assoc-in state [:resources :generator] :ok)
        :life-support (assoc-in state [:resources :life-support] :working))
      (update :emergencies resolve-emergencies target id)))

(defmethod execute :repair [config state player {:keys [target] target-room :room}]
  (let [here   (player-room state player)
        id     (or target-room (system-rooms target) here)
        broken (broken-here state id)
        target (or target (first broken))]
    (cond
      (not= id here)
      (error (protocol/not-in-room-error (room config id)))

      (not (room-available? config state here))
      (error (protocol/room-unavailable-error (room config here)))

      (nil? target)
      (error (protocol/nothing-to-repair-error (room config id)))

      (not (some #{target} broken))
      (error (if (= :leak target)
               (protocol/no-leak-error (room config id))
               (protocol/system-ok-error target (room config id))))

      :else
      (done (repair-state state target id)
            (protocol/repaired-answer target (room config id))
            (if (= :leak target)
              (protocol/leak-repaired player (room config id))
              (protocol/system-repaired player target (room config id)))))))

;; Насосы и энергия

(defn- switch-pump [config state player id on?]
  (let [id   (or id (player-room state player))
        pump (get-in state [:rooms id :pump])
        need (get-in config [:rates :pump-power])]
    (cond
      (= :broken pump)                     (error (protocol/pump-broken-error (room config id)))
      (= pump (if on? :on :off))           (error (protocol/pump-already-error (room config id) on?))
      (and on? (< (get-in state [:resources :energy]) need))
      (error (protocol/not-enough-energy-error))
      :else
      (done (assoc-in state [:rooms id :pump] (if on? :on :off))
            (protocol/pump-answer (room config id) on?)
            (protocol/pump-switched player (room config id) on?)))))

(defmethod execute :pump-on [config state player {id :room}]
  (switch-pump config state player id true))

(defmethod execute :pump-off [config state player {id :room}]
  (switch-pump config state player id false))

(defn- clamp [x] (max 0 (min 100 x)))

(defmethod execute :transfer-energy [config state player {:keys [amount target] id :room}]
  (let [id    (or id (player-room state player))
        spent (world/spend (:resources state) :energy amount)]
    (cond
      (not (#{:pump :life-support} target))
      (error (protocol/energy-target-error))

      (and (= :pump target) (= :broken (get-in state [:rooms id :pump])))
      (error (protocol/pump-broken-error (room config id)))

      (:error spent)
      (error (protocol/not-enough-energy-error))

      :else
      (let [state (assoc state :resources (:ok spent))
            state (case target
                    :pump         (update-in state [:rooms id :flooding] #(clamp (- % amount)))
                    :life-support (update-in state [:resources :oxygen] #(clamp (+ % amount))))]
        (done state
              (protocol/energy-answer amount target (room config id))
              (protocol/energy-transferred player amount target (room config id)))))))

;; Осмотр

(defn- lines-reply
  "Ответ из нескольких строк протокола: строки соединяются переводом строки."
  [lines]
  {:reply (str/join protocol/line-end lines)})

(defmethod execute :inspect-station [config state _player _action]
  (lines-reply (inspect/station-lines config state)))

(defmethod execute :inspect-room [config state player {:keys [room]}]
  (lines-reply (inspect/room-lines config state player room)))

(defmethod execute :resources [_config state _player _action]
  (lines-reply (inspect/resources-lines state)))

(defmethod execute :emergencies [config state _player _action]
  (lines-reply (inspect/emergency-lines config state)))

(defmethod execute :help [_config _state _player _action]
  (lines-reply (inspect/help-lines)))

;; Чат

(defn- normalize-name
  "Имя для сравнения: нижний регистр, «ё» → «е», основа слова."
  [s]
  (parser/stem (str/replace (str/lower-case s) "ё" "е")))

(defn- chat-recipient
  "Имя игрока из адресата команды «скажи <имя> …» или nil, если такого
  игрока нет. Адресат приходит в падеже («Ивану», «Петру»), поэтому
  сравниваются основы слов."
  [state to]
  (when (string? to)
    (let [target (normalize-name to)]
      (some (fn [player]
              (when (= target (normalize-name player))
                player))
            (keys (:players state))))))

(defmethod execute :say [_config state player {:keys [to text]}]
  (let [line (protocol/chat player text)]
    (cond
      (= :all to)
      (done state line line)

      (nil? (chat-recipient state to))
      (error (protocol/no-such-player-error to))

      :else
      (done state line {:line line :to (chat-recipient state to)}))))

;; Вход для сервера

(defn run
  "Проверяет и выполняет действие одной транзакцией. Возвращает `{:reply :events}`."
  [world player action]
  (world/transact! world
                   (fn [state]
                     (if (#{:won :lost} (:status state))
                       (error (protocol/game-over-error))
                       (execute (:config world) state player action)))))
