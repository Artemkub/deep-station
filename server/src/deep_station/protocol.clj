(ns deep-station.protocol
  "Строки протокола «сервер → клиент».

  Формат строки: `ТИП: текст`. Одна строка — одно сообщение, перевод строки
  (`line-end`) добавляет сетевой слой. Все функции чистые: данные → строка.

  Помещение передаётся картой с названиями в нужных формах:
  `{:name \"лаборатория\" :loc \"в лаборатории\" :to \"в лабораторию\"}`
  — `:name` для перечислений, `:loc` — «где», `:to` — «куда»."
  (:require [clojure.string :as str]))

(def line-end "\r\n")

(def ^:private danger-levels
  {:low "низкий" :medium "средний" :high "высокий" :critical "критический"})

(def ^:private emergency-kinds
  {:leak                 "утечка"
   :pump-failure         "поломка насоса"
   :generator-failure    "поломка генератора"
   :life-support-failure "поломка жизнеобеспечения"})

(def ^:private pump-states {:on "включен" :off "выключен" :broken "сломан"})

(def ^:private gate-states {:open "открыт" :closed "закрыт" :blocked "недоступен"})

(def ^:private generator-states {:ok "исправен" :broken "сломан"})

(def ^:private life-support-states {:working "работает" :broken "сломано"})

(defn- lookup
  "Слово протокола для значения `v`; неизвестное значение — ошибка в коде сервера."
  [words v]
  (or (get words v)
      (throw (ex-info "Неизвестное значение протокола" {:value v :allowed (keys words)}))))

(defn- one-line
  "Свободный текст не должен ломать построчный протокол."
  [text]
  (str/trim (str/replace (str text) #"[\r\n]+" " ")))

(defn- line [type text]
  (str type ": " text))

(defn- fields [pairs]
  (str/join ", " (map (fn [[k v]] (str k "=" v)) pairs)))

(defn gate-name
  "Шлюз между помещениями `a` и `b`: «лаборатория-коридор»."
  [a b]
  (str (:name a) "-" (:name b)))

;; АВАРИЯ

(defn emergency
  "АВАРИЯ: обнаружена утечка в лаборатории. Уровень опасности: критический."
  [{:keys [kind room level]}]
  (line "АВАРИЯ" (str "обнаружена " (lookup emergency-kinds kind) " " (:loc room)
                      ". Уровень опасности: " (lookup danger-levels level) ".")))

;; Состояние

(defn room-status
  "ЛАБОРАТОРИЯ: давление=72, затопление=25, целостность=81, утечка=обнаружена, насос=выключен"
  [{:keys [name pressure flooding integrity leak? pump]}]
  (line (str/upper-case name)
        (fields [["давление" pressure]
                 ["затопление" flooding]
                 ["целостность" integrity]
                 ["утечка" (if leak? "обнаружена" "нет")]
                 ["насос" (lookup pump-states pump)]])))

(defn resources
  "РЕСУРСЫ: кислород=80, энергия=45, генератор=исправен, жизнеобеспечение=работает"
  [{:keys [oxygen energy generator life-support]}]
  (line "РЕСУРСЫ"
        (fields [["кислород" oxygen]
                 ["энергия" energy]
                 ["генератор" (lookup generator-states generator)]
                 ["жизнеобеспечение" (lookup life-support-states life-support)]])))

(defn gate
  "ШЛЮЗ: лаборатория-коридор=закрыт"
  [a b state]
  (line "ШЛЮЗ" (str (gate-name a b) "=" (lookup gate-states state))))

;; СОБЫТИЕ

(defn- event [text]
  (line "СОБЫТИЕ" (str text ".")))

(defn player-joined
  "СОБЫТИЕ: Иван подключился."
  [player]
  (event (str player " подключился")))

(defn player-left
  "СОБЫТИЕ: Иван отключился."
  [player]
  (event (str player " отключился")))

(defn player-moved
  "СОБЫТИЕ: Иван перешёл в лабораторию."
  [player room]
  (event (str player " перешёл " (:to room))))

(defn gate-changed
  "СОБЫТИЕ: Иван закрыл шлюз лаборатория-коридор."
  [player a b state]
  (event (str player " " (lookup {:open "открыл" :closed "закрыл"} state)
              " шлюз " (gate-name a b))))

(defn leak-repaired
  "СОБЫТИЕ: Иван устранил утечку в лаборатории."
  [player room]
  (event (str player " устранил утечку " (:loc room))))

(defn pump-switched
  "СОБЫТИЕ: Иван включил насос в машинном отделении."
  [player room on?]
  (event (str player " " (if on? "включил" "выключил") " насос " (:loc room))))

(def ^:private system-names
  {:pump "насос" :generator "генератор" :life-support "жизнеобеспечение"})

(defn system-repaired
  "СОБЫТИЕ: Иван починил насос в машинном отделении."
  [player system room]
  (event (str player " починил " (lookup system-names system) " " (:loc room))))

(defn- energy-target [target room]
  (case target
    :pump         (str "насос " (:loc room))
    :life-support "жизнеобеспечение"))

(defn energy-transferred
  "СОБЫТИЕ: Иван направил 20 энергии на насос в лаборатории."
  [player amount target room]
  (event (str player " направил " amount " энергии на " (energy-target target room))))

;; ОТВЕТ

(defn answer
  "ОТВЕТ: произвольный текст ответа на команду."
  [text]
  (line "ОТВЕТ" (one-line text)))

(defn no-emergencies
  "ОТВЕТ: действующих аварий нет."
  []
  (answer "действующих аварий нет."))

(defn location
  "ОТВЕТ: вы в лаборатории."
  [room]
  (answer (str "вы " (:loc room) ".")))

(defn player-location
  "ОТВЕТ: Иван — в лаборатории (в сети). / ОТВЕТ: Робот — в коридоре (не в сети)."
  [player room online?]
  (answer (str player " — " (:loc room) " (" (if online? "в сети" "не в сети") ").")))

(defn gate-answer
  "ОТВЕТ: шлюз коридор-лаборатория закрыт."
  [a b state]
  (answer (str "шлюз " (gate-name a b) " " (lookup gate-states state) ".")))

(defn repaired-answer
  "ОТВЕТ: утечка в лаборатории устранена. / ОТВЕТ: насос в лаборатории починен."
  [kind room]
  (answer (str (case kind
                 :leak         "утечка"
                 :pump         "насос"
                 :generator    "генератор"
                 :life-support "жизнеобеспечение")
               " " (:loc room) " "
               (case kind
                 :leak         "устранена"
                 :life-support "починено"
                 "починен")
               ".")))

(defn pump-answer
  "ОТВЕТ: насос в лаборатории включен."
  [room on?]
  (answer (str "насос " (:loc room) " " (if on? "включен" "выключен") ".")))

(defn energy-answer
  "ОТВЕТ: 20 энергии направлено на насос в лаборатории."
  [amount target room]
  (answer (str amount " энергии направлено на " (energy-target target room) ".")))

(defn welcome
  "ОТВЕТ: станция ABYSS-9 на связи. Введите имя."
  []
  (answer "станция ABYSS-9 на связи. Введите имя."))

(defn logged-in
  "ОТВЕТ: вы вошли как Иван. Вы в центре управления.
  При повторном входе: ОТВЕТ: с возвращением, Иван. Вы в лаборатории."
  [player room resumed?]
  (answer (str (if resumed?
                 (str "с возвращением, " player ".")
                 (str "вы вошли как " player "."))
               " Вы " (:loc room) ".")))

(defn goodbye
  "ОТВЕТ: связь завершена."
  []
  (answer "связь завершена."))

;; ОШИБКА

(defn error
  "ОШИБКА: произвольный текст ошибки."
  [text]
  (line "ОШИБКА" (one-line text)))

(defn gate-closed-error
  "ОШИБКА: шлюз лаборатория-коридор закрыт."
  [a b]
  (error (str "шлюз " (gate-name a b) " закрыт.")))

(defn not-in-room-error
  "ОШИБКА: вы не в лаборатории."
  [room]
  (error (str "вы не " (:loc room) ".")))

(defn no-passage-error
  "ОШИБКА: перехода центр управления-лаборатория нет."
  [a b]
  (error (str "перехода " (gate-name a b) " нет.")))

(defn gate-blocked-error
  "ОШИБКА: шлюз коридор-лаборатория недоступен."
  [a b]
  (error (str "шлюз " (gate-name a b) " недоступен.")))

(defn gate-already-error
  "ОШИБКА: шлюз коридор-лаборатория уже закрыт."
  [a b state]
  (error (str "шлюз " (gate-name a b) " уже " (lookup gate-states state) ".")))

(defn already-here-error
  "ОШИБКА: вы уже в лаборатории."
  [room]
  (error (str "вы уже " (:loc room) ".")))

(defn room-unavailable-error
  "ОШИБКА: лаборатория недоступна: сильное затопление."
  [room]
  (error (str (:name room) " недоступна: сильное затопление.")))

(defn nothing-to-repair-error
  "ОШИБКА: нечего ремонтировать в лаборатории."
  [room]
  (error (str "нечего ремонтировать " (:loc room) ".")))

(defn no-leak-error
  "ОШИБКА: утечки в лаборатории нет."
  [room]
  (error (str "утечки " (:loc room) " нет.")))

(defn system-ok-error
  "ОШИБКА: насос в лаборатории исправен."
  [system room]
  (error (str (lookup system-names system) " " (:loc room) " "
              (if (= :life-support system) "исправно" "исправен") ".")))

(defn pump-broken-error
  "ОШИБКА: насос в лаборатории сломан."
  [room]
  (error (str "насос " (:loc room) " сломан.")))

(defn pump-already-error
  "ОШИБКА: насос в лаборатории уже включен."
  [room on?]
  (error (str "насос " (:loc room) " уже " (if on? "включен" "выключен") ".")))

(defn energy-target-error
  "ОШИБКА: энергию можно направить только на насос или жизнеобеспечение."
  []
  (error "энергию можно направить только на насос или жизнеобеспечение."))

(defn game-over-error
  "ОШИБКА: игра окончена."
  []
  (error "игра окончена."))

(defn unsupported-command-error
  "ОШИБКА: команда пока не поддерживается."
  []
  (error "команда пока не поддерживается."))

(defn name-taken-error
  "ОШИБКА: имя Иван уже занято."
  [player]
  (error (str "имя " player " уже занято.")))

(defn invalid-name-error
  "ОШИБКА: имя — от 1 до 32 букв, цифр, дефисов или подчёркиваний."
  []
  (error "имя — от 1 до 32 букв, цифр, дефисов или подчёркиваний."))

(defn line-too-long-error
  "ОШИБКА: слишком длинная строка."
  []
  (error "слишком длинная строка."))

(defn bad-encoding-error
  "ОШИБКА: строка не в кодировке UTF-8."
  []
  (error "строка не в кодировке UTF-8."))

(defn not-enough-energy-error
  "ОШИБКА: недостаточно энергии."
  []
  (error "недостаточно энергии."))

(defn unknown-command-error
  "ОШИБКА: команда не распознана. Наберите «помощь».
  С подсказкой: ОШИБКА: команда не распознана. Возможно, вы имели в виду «перейди в лабораторию»."
  ([]
   (error "команда не распознана. Наберите «помощь»."))
  ([hint]
   (if hint
     (error (str "команда не распознана. Возможно, вы имели в виду «" hint "»."))
     (unknown-command-error))))

(defn incomplete-command-error
  "ОШИБКА: команда неполная. Например: «перейди в лабораторию»."
  [hint]
  (error (str "команда неполная. Например: «" hint "».")))

;; ЧАТ

(defn chat
  "ЧАТ: Иван: робот, почини утечку в лаборатории"
  [player text]
  (line "ЧАТ" (str player ": " (one-line text))))

(defn no-such-player-error
  "ОШИБКА: игрок Ивану не найден."
  [player]
  (error (str "игрок " player " не найден.")))

;; ИГРА

(defn victory
  "ИГРА: победа."
  []
  (line "ИГРА" "победа."))

(defn defeat
  "ИГРА: поражение: кислород исчерпан.
  `reason` — :oxygen, :systems или :room-lost (тогда нужен `room`)."
  [{:keys [reason room]}]
  (line "ИГРА" (str "поражение: "
                    (case reason
                      :oxygen    "кислород исчерпан"
                      :systems   "системы станции не поддерживаются"
                      :room-lost (str "потеряно помещение " (:name room)))
                    ".")))

;; ПОМОЩЬ

(defn help-header
  "ОТВЕТ: доступные команды:"
  []
  (answer "доступные команды:"))

(defn help-command
  "ОТВЕТ: осмотри станцию — все помещения, шлюзы и местоположения"
  [text]
  (answer text))
