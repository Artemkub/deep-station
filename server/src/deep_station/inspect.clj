(ns deep-station.inspect
  "Команды осмотра: состояние станции → строки протокола.

  Все функции чистые: принимают конфигурацию и срез состояния (как его отдаёт
  `world/snapshot`) и возвращают вектор строк протокола. Никаких изменений
  состояния и никаких обращений к STM."
  (:require [deep-station.protocol :as protocol]
            [deep-station.station :as station]))

(defn- room [config id]
  (station/room-by-id config id))

(defn- room-line
  "Строка состояния помещения `id` с его описанием из конфигурации."
  [config state id]
  (protocol/room-status (merge (room config id) (get-in state [:rooms id]))))

(defn- gate-line
  "Строка шлюза: названия помещений и текущее состояние."
  [config state gate]
  (protocol/gate (room config (:a gate))
                 (room config (:b gate))
                 (get-in state [:gates (:id gate) :state])))

(defn- player-location
  "Строка местоположения игрока или робота."
  [config player {:keys [online?] :as entry}]
  (protocol/player-location player (room config (:room entry)) online?))

;; Осмотр станции

(defn station-lines
  "«осмотри станцию»: все помещения, шлюзы, местоположения игроков и робота.

  Помещения и шлюзы идут в порядке конфигурации, игроки — по имени."
  [config state]
  (let [rooms   (for [{:keys [id]} (:rooms config)]
                  (room-line config state id))
        gates   (for [gate (:gates config)]
                  (gate-line config state gate))
        players (for [[name player] (sort-by key (:players state))]
                  (player-location config name player))]
    (vec (concat rooms gates players))))

;; Осмотр помещения

(defn room-lines
  "«осмотри помещение»: состояние помещения `id` и его шлюзы.

  Если `id` — nil, осматривается помещение, где стоит игрок `player`."
  [config state player id]
  (let [id    (or id (get-in state [:players player :room]))
        gates (filter (fn [gate]
                        (or (= id (:a gate)) (= id (:b gate))))
                      (:gates config))]
    (vec (cons (room-line config state id)
               (map #(gate-line config state %) gates)))))

;; Ресурсы

(defn resources-lines
  "«покажи ресурсы»: строка ресурсов станции."
  [state]
  [(protocol/resources (:resources state))])

;; Аварии

(defn emergency-lines
  "«покажи аварии»: строки действующих аварий в порядке id.

  Если аварий нет — одна строка-ответ об этом."
  [config state]
  (let [emergencies (sort-by key (:emergencies state))]
    (if (seq emergencies)
      (vec (for [[_ e] emergencies]
             (protocol/emergency (assoc e :room (room config (:room e))))))
      [(protocol/no-emergencies)])))

;; Помощь

(def ^:private help-commands
  ["осмотри станцию — все помещения, шлюзы и местоположения"
   "осмотри <помещение> — состояние помещения и его шлюзов"
   "осмотрись — осмотреть текущее помещение"
   "покажи ресурсы — кислород, энергия, генератор и жизнеобеспечение"
   "покажи аварии — действующие аварии"
   "перейди в <помещение> — перейти через открытый шлюз"
   "открой/закрой шлюз <помещение> <помещение> — управлять шлюзом"
   "отремонтируй <утечку|насос|генератор|жизнеобеспечение> — ремонт"
   "включи/выключи насос [в <помещении>] — управлять насосом"
   "переведи <N> энергии на <насос|жизнеобеспечение> — распределить энергию"
   "скажи всем <текст> — чат"
   "помощь — этот список"])

(defn help-lines
  "«помощь»: список команд."
  []
  (vec (cons (protocol/help-header)
             (map protocol/help-command help-commands))))
