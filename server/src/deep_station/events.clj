(ns deep-station.events
  "Рассылка событий всем игрокам.

  Все события проходят через одну шину — agent. Agent выполняет действия по
  очереди, поэтому все игроки получают события в одном и том же порядке, даже
  если команды и такты выполняются параллельно.

  Публиковать можно и внутри транзакции: отправка в agent из `dosync`
  откладывается до коммита, а при перезапуске транзакции отменяется. Так
  изменение состояния и уведомление о нём не расходятся."
  (:require [deep-station.network :as network]
            [deep-station.protocol :as protocol]
            [deep-station.station :as station]))

(defn create-bus
  "Новая шина. Состояние agent — число доставленных пачек событий."
  []
  (agent 0 :error-mode :continue))

(defn- deliver-lines
  "Доставляет строки `lines`: если задан `to` — только игроку `to`, иначе
  всем вошедшим игрокам, кроме соединения с id `except`."
  [delivered server lines except to]
  (if to
    (doseq [line lines]
      (network/send-to-player! server to line))
    (doseq [conn  (network/players-online server)
            :when (not= except (:id conn))
            line  lines]
      (network/send-line! conn line)))
  (inc delivered))

(defn publish!
  "Ставит строки `lines` в очередь рассылки.

  По умолчанию — всем вошедшим игрокам, кроме соединения с id `except`
  (автора команды). Если передан `:to` — только игроку с этим именем."
  ([bus server lines]
   (publish! bus server lines nil))
  ([bus server lines except]
   (publish! bus server lines except nil))
  ([bus server lines except to]
   (when (seq lines)
     (send-off bus deliver-lines server lines except to))
   nil))

(defn tick-lines
  "Строки после такта по результату `simulation/step!`: новые аварии, затем
  состояние изменившихся помещений (по id), затем ресурсы, если изменились,
  затем итог игры, если она закончилась."
  [config {:keys [emergencies rooms resources game-over]}]
  (let [room (fn [id] (station/room-by-id config id))]
    (concat
     (for [e emergencies]
       (protocol/emergency (assoc e :room (room (:room e)))))
     (for [[id state] (sort-by key rooms)]
       (protocol/room-status (merge (room id) state)))
     (when resources
       [(protocol/resources resources)])
     (when game-over
       [(case (:status game-over)
          :won (protocol/victory)
          :lost (protocol/defeat
                 (cond-> {:reason (:reason game-over)}
                   (:room game-over) (assoc :room (room (:room game-over))))))]))))

(defn publish-tick!
  "Рассылает итоги такта всем игрокам."
  [bus server result]
  (publish! bus server (tick-lines (get-in server [:world :config]) result)))
