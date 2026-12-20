(ns deep-station.parser
  "Разбор команд на русском языке: текст → структурированное действие.

  Чистые функции. `(parse config текст)` возвращает действие, например
  `{:action :move :room :laboratory}`, или ошибку
  `{:error :unknown|:incomplete :hint пример-команды}`.

  Падежи не перебираются: слова сводятся к основе отбрасыванием окончания,
  поэтому «лаборатория», «лабораторию» и «лаборатории» — одно помещение.
  Названия и синонимы помещений берутся из конфигурации станции."
  (:require [clojure.string :as str]))

;; Нормализация

(def ^:private fillers
  #{"пожалуйста" "давай" "ну" "же" "срочно" "быстро" "мне" "нам"})

(defn tokens
  "Слова команды: нижний регистр, «ё» → «е», без знаков препинания и
  слов вежливости."
  [text]
  (->> (str/split (-> (str/lower-case text)
                      (str/replace "ё" "е")
                      (str/replace #"[^\p{L}\p{N}]+" " "))
                  #" ")
       (remove str/blank?)
       (remove fillers)
       vec))

(def ^:private endings
  "Окончания, от длинных к коротким."
  ["ией" "ием" "ого" "его" "ому" "ему" "ии" "ия" "ию" "ие" "ой" "ей" "ую" "юю" "ая" "яя" "ое" "ее"
   "ом" "ем" "ам" "ям" "ах" "ях" "ый" "ий" "ым" "им" "ы" "и" "а" "я" "у" "ю" "е" "о"])

(defn stem
  "Основа слова: отбрасывается окончание, если остаётся не меньше 3 букв."
  [word]
  (or (some (fn [e]
              (when (and (str/ends-with? word e)
                         (>= (- (count word) (count e)) 3))
                (subs word 0 (- (count word) (count e)))))
            endings)
      word))

;; Помещения

(defn- without-preposition [phrase]
  (str/replace phrase #"^(в|во|на)\s+" ""))

(defn- room-phrases
  "Варианты названий помещений как последовательности основ, длинные первыми."
  [config]
  (->> (:rooms config)
       (mapcat (fn [{:keys [id name loc to synonyms]}]
                 (for [phrase (concat [name (without-preposition loc) (without-preposition to)]
                                      synonyms)]
                   {:room id :stems (mapv stem (tokens phrase))})))
       distinct
       (sort-by (comp - count :stems))))

(defn find-rooms
  "Помещения, упомянутые в словах `words`, в порядке упоминания."
  [config words]
  (let [ws      (mapv stem words)
        n       (count ws)
        phrases (room-phrases config)
        match   (fn [i]
                  (some (fn [{:keys [stems] :as phrase}]
                          (when (= stems (subvec ws i (min n (+ i (count stems)))))
                            phrase))
                        phrases))]
    (loop [i 0, found []]
      (if (>= i n)
        (vec (distinct found))
        (if-let [{:keys [room stems]} (match i)]
          (recur (+ i (count stems)) (conj found room))
          (recur (inc i) found))))))

;; Числа

(def ^:private units
  {"ноль" 0 "один" 1 "одну" 1 "два" 2 "две" 2 "три" 3 "четыре" 4 "пять" 5 "шесть" 6
   "семь" 7 "восемь" 8 "девять" 9 "десять" 10 "одиннадцать" 11 "двенадцать" 12
   "тринадцать" 13 "четырнадцать" 14 "пятнадцать" 15 "шестнадцать" 16
   "семнадцать" 17 "восемнадцать" 18 "девятнадцать" 19})

(def ^:private tens
  {"двадцать" 20 "тридцать" 30 "сорок" 40 "пятьдесят" 50 "шестьдесят" 60
   "семьдесят" 70 "восемьдесят" 80 "девяносто" 90 "сто" 100})

(defn find-number
  "Первое число в словах — цифрами или словами («двадцать пять»), иначе nil."
  [words]
  (some (fn [[w next-w]]
          (cond
            (re-matches #"\d+" w) (parse-long w)
            (tens w)              (let [u (units next-w)]
                                    (+ (tens w) (if (and u (< 0 u 10)) u 0)))
            (units w)             (units w)))
        (partition-all 2 1 words)))

;; Системы

(def ^:private systems
  "Основы слов → цель ремонта или энергии. Порядок — приоритет."
  [["утечк" :leak] ["течь" :leak] ["пробоин" :leak]
   ["насос" :pump] ["генератор" :generator]
   ["жизнеобеспечен" :life-support]])

(defn- find-system [words]
  (let [stems (set (map stem words))]
    (some (fn [[s target]] (when (stems s) target)) systems)))

;; Словарь команд

(def ^:private verbs
  {:inspect     #{"осмотри" "осмотреть" "покажи" "показать" "проверь" "проверить"
                  "посмотри" "посмотреть" "глянь"}
   :look-around #{"осмотрись" "оглядись"}
   :move        #{"перейди" "перейти" "иди" "идти" "пройди" "пройти" "переместись"
                  "двигайся" "ступай" "отправляйся"}
   :open        #{"открой" "открыть" "отопри"}
   :close       #{"закрой" "закрыть" "запри" "задрай"}
   :repair      #{"почини" "починить" "отремонтируй" "отремонтировать" "исправь"
                  "исправить" "устрани" "устранить" "залатай" "заделай" "чини" "ремонтируй"}
   :pump-on     #{"включи" "включить" "запусти" "запустить"}
   :pump-off    #{"выключи" "выключить" "отключи" "отключить" "останови" "остановить"}
   :energy      #{"переведи" "перевести" "направь" "направить" "передай" "передать"
                  "перераспредели" "дай" "подай"}
   :say         #{"скажи" "сообщи" "напиши"}
   :resources   #{"ресурсы" "запасы"}
   :emergencies #{"аварии" "неисправности" "поломки"}
   :help        #{"помощь" "справка" "команды" "help"}
   :station     #{"станция" "статус"}})

(def examples
  "Пример команды для подсказки."
  {:inspect     "осмотри лабораторию"
   :look-around "осмотрись"
   :move        "перейди в лабораторию"
   :open        "открой шлюз лаборатория коридор"
   :close       "закрой шлюз лаборатория коридор"
   :repair      "отремонтируй утечку"
   :pump-on     "включи насос"
   :pump-off    "выключи насос"
   :energy      "переведи 20 энергии на насос"
   :say         "скажи всем привет"
   :resources   "покажи ресурсы"
   :emergencies "покажи аварии"
   :help        "помощь"
   :station     "осмотри станцию"})

(defn- verb-kind [word]
  (some (fn [[kind words]] (when (words word) kind)) verbs))

(defn- levenshtein [a b]
  (last (reduce (fn [prev ca]
                  (reduce (fn [row [j cb]]
                            (conj row (min (inc (peek row))
                                           (inc (nth prev (inc j)))
                                           (+ (nth prev j) (if (= ca cb) 0 1)))))
                          [(inc (first prev))]
                          (map-indexed vector b)))
                (vec (range (inc (count b))))
                a)))

(defn- hint-for
  "Пример команды, похожей на слово с опечаткой, или nil."
  [word]
  (when word
    (let [[dist kind] (->> (for [[kind words] verbs, w words] [(levenshtein word w) kind])
                           (sort-by first)
                           first)]
      (when (<= dist 2) (examples kind)))))

;; Разбор

(defn- unknown [words]
  {:error :unknown :hint (hint-for (first words))})

(defn- incomplete [kind]
  {:error :incomplete :hint (examples kind)})

(def ^:private gate-words #{"шлюз" "люк" "переход" "дверь" "шлюзы" "люки"})

(def ^:private current-room-words #{"помещение" "отсек" "здесь" "вокруг" "состояние" "тут"})

(defn- stems-of [words] (set (map stem words)))

(defn- parse-inspect [config words]
  (let [rest-words (remove #{"состояние"} words)
        stems      (stems-of rest-words)
        rooms      (find-rooms config rest-words)]
    (cond
      (some (verbs :resources) rest-words)   {:action :resources}
      (some (verbs :emergencies) rest-words) {:action :emergencies}
      (stems "станц")                        {:action :inspect-station}
      (seq rooms)                            {:action :inspect-room :room (first rooms)}
      (every? current-room-words words)      {:action :inspect-room :room nil}
      :else                                  (incomplete :inspect))))

(defn- parse-gate [config action kind words]
  (let [words (if (gate-words (first words)) (rest words) words)
        rooms (find-rooms config words)]
    (if (<= 1 (count rooms) 2)
      {:action action :rooms (vec rooms)}
      (incomplete kind))))

(defn- parse-energy [config words]
  (let [amount (find-number words)
        target (find-system words)]
    (if (and amount (pos? amount) target)
      {:action :transfer-energy :amount amount :target target
       :room (first (find-rooms config words))}
      (incomplete :energy))))

(defn- parse-say [text]
  (if-let [[_ to message] (re-matches #"(?isu)\s*\S+\s+([^\s:,]+)\s*[:,]?\s*(.*?)\s*" text)]
    (if (str/blank? message)
      (incomplete :say)
      {:action :say
       :to     (if (= "всем" (str/lower-case to)) :all to)
       :text   message})
    (incomplete :say)))

(defn parse
  "Разбирает команду игрока. `config` — конфигурация станции (для названий
  помещений). Возвращает действие или `{:error … :hint …}`."
  [config text]
  (let [words (tokens text)
        [verb & args] words
        kind  (verb-kind verb)]
    (case kind
      nil          (cond
                     (and (= "что" verb) (some #{"сломано" "сломалось" "случилось" "горит"} args))
                     {:action :emergencies}

                     (and (= "что" verb) (seq (find-rooms config args)))
                     {:action :inspect-room :room (first (find-rooms config args))}

                     :else (unknown words))
      :help        {:action :help}
      :resources   {:action :resources}
      :emergencies {:action :emergencies}
      :station     {:action :inspect-station}
      :look-around {:action :inspect-room :room nil}
      :inspect     (parse-inspect config args)
      :move        (if-let [room (first (find-rooms config args))]
                     {:action :move :room room}
                     (incomplete :move))
      :open        (parse-gate config :open-gate :open args)
      :close       (parse-gate config :close-gate :close args)
      :repair      {:action :repair
                    :target (find-system args)
                    :room   (first (find-rooms config args))}
      :pump-on     (if ((stems-of args) "насос")
                     {:action :pump-on :room (first (find-rooms config args))}
                     (incomplete :pump-on))
      :pump-off    (if ((stems-of args) "насос")
                     {:action :pump-off :room (first (find-rooms config args))}
                     (incomplete :pump-off))
      :energy      (parse-energy config args)
      :say         (parse-say text))))
