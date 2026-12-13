(ns deep-station.game
  "Правила победы и поражения.

  Все проверки — чистые функции над срезом состояния станции и конфигурацией.
  Пороги и длительность контрольного периода берутся только из
  `:thresholds` конфигурации."
  (:require [deep-station.emergencies :as emergencies]))

(defn critical-leaks
  "Помещения с действующей критической утечкой.

  Критической считается утечка в жизненно важном помещении, а также любая
  утечка, зарегистрированная как авария уровня `:critical`."
  [{:keys [rooms emergencies]}]
  (let [critical-rooms (into #{}
                             (keep (fn [[_ {:keys [kind room level]}]]
                                     (when (and (= :leak kind)
                                                (= :critical level))
                                       room)))
                             emergencies)]
    (->> rooms
         (keep (fn [[id room]]
                 (when (and (:leak? room)
                            (or (contains? emergencies/vital-rooms id)
                                (contains? critical-rooms id)))
                   id)))
         set)))

(defn unsafe-rooms
  "Помещения, которые не находятся в безопасном состоянии.

  Безопасным считается помещение, у которого давление и целостность не ниже
  `:safe-pressure` и `:safe-integrity`, а затопление не выше
  `:safe-flooding`."
  [{:keys [rooms]} {:keys [safe-pressure safe-flooding safe-integrity]}]
  (->> rooms
       (keep (fn [[id {:keys [pressure flooding integrity]}]]
               (when (or (< pressure safe-pressure)
                         (> flooding safe-flooding)
                         (< integrity safe-integrity))
                 id)))
       set))

(defn lost-rooms
  "Помещения, потерянные из-за критического состояния.

  Потерянным считается помещение, у которого давление или целостность ниже
  критического порога либо затопление выше критического порога."
  [{:keys [rooms]} {:keys [pressure-critical flooding-critical integrity-critical]}]
  (->> rooms
       (keep (fn [[id {:keys [pressure flooding integrity]}]]
               (when (or (< pressure pressure-critical)
                         (> flooding flooding-critical)
                         (< integrity integrity-critical))
                 id)))
       set))

(defn vital-room-lost
  "Первое потерянное жизненно важное помещение или nil."
  [state thresholds]
  (first (sort (filter emergencies/vital-rooms
                       (lost-rooms state thresholds)))))

(defn systems-maintainable?
  "Можно ли поддерживать жизненно важные системы станции.

  Генератор и жизнеобеспечение должны быть исправны, а кислород — выше
  критического порога."
  [{:keys [resources]} {:keys [oxygen-critical]}]
  (and (= :ok (:generator resources))
       (= :working (:life-support resources))
       (> (:oxygen resources) oxygen-critical)))

(defn defeat-reason
  "Причина поражения или nil.

  Проверки идут в порядке приоритета: кислород, потеря жизненно важного
  помещения, затем неспособность поддерживать системы."
  [state thresholds]
  (let [{:keys [resources]} state]
    (cond
      (<= (:oxygen resources) (:oxygen-critical thresholds))
      {:reason :oxygen}

      (vital-room-lost state thresholds)
      {:reason :room-lost :room (vital-room-lost state thresholds)}

      (not (systems-maintainable? state thresholds))
      {:reason :systems}

      :else nil)))

(defn victory-ready?
  "Выполнены ли все условия победы на текущем такте.

  Нет критических утечек, все помещения безопасны, а жизненно важные системы
  исправны."
  [state thresholds]
  (and (empty? (critical-leaks state))
       (empty? (unsafe-rooms state thresholds))
       (systems-maintainable? state thresholds)))

(defn evaluate
  "Оценивает состояние после такта.

  Возвращает `{:status :won}` после `:victory-ticks` подряд успешных тактов,
  `{:status :lost :reason ...}` при поражении либо `{:status :running}`.
  Поле `:victory-ticks` в результате — новое число подряд идущих успешных
  тактов."
  [state thresholds]
  (if-let [defeat (defeat-reason state thresholds)]
    {:status :lost
     :reason (:reason defeat)
     :room (:room defeat)
     :victory-ticks 0}
    (if (victory-ready? state thresholds)
      (let [ticks (inc (or (:victory-ticks state) 0))]
        (if (>= ticks (:victory-ticks thresholds))
          {:status :won
           :victory-ticks ticks}
          {:status :running
           :victory-ticks ticks}))
      {:status :running
       :victory-ticks 0})))
