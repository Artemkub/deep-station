(ns deep-station.parser-test
  (:require [clojure.test :refer [deftest is testing]]
            [deep-station.parser :as parser]
            [deep-station.protocol :as protocol]
            [deep-station.station :as station]))

(def config (station/load-config))

(defn- parse [text] (parser/parse config text))

(def commands
  "Формулировка → ожидаемое действие."
  [;; осмотр станции
   ["осмотри станцию"                       {:action :inspect-station}]
   ["покажи станцию"                        {:action :inspect-station}]
   ["Осмотри всю станцию!"                  {:action :inspect-station}]
   ["статус"                                {:action :inspect-station}]
   ;; осмотр помещения
   ["осмотри лабораторию"                   {:action :inspect-room :room :laboratory}]
   ["покажи состояние лаборатории"          {:action :inspect-room :room :laboratory}]
   ["проверь реакторную"                    {:action :inspect-room :room :reactor}]
   ["посмотри машинное отделение"           {:action :inspect-room :room :engine}]
   ["покажи состояние медицинского отсека"  {:action :inspect-room :room :medical}]
   ["осмотри отсек жизнеобеспечения"        {:action :inspect-room :room :life-support}]
   ["осмотри центр управления"              {:action :inspect-room :room :control}]
   ["что в лаборатории?"                    {:action :inspect-room :room :laboratory}]
   ["осмотри шлюз"                          {:action :inspect-room :room :airlock}]
   ["осмотрись"                             {:action :inspect-room :room nil}]
   ["осмотри помещение"                     {:action :inspect-room :room nil}]
   ["осмотри"                               {:action :inspect-room :room nil}]
   ;; ресурсы и аварии
   ["покажи ресурсы"                        {:action :resources}]
   ["ресурсы"                               {:action :resources}]
   ["покажи аварии"                         {:action :emergencies}]
   ["аварии"                                {:action :emergencies}]
   ["что сломано?"                          {:action :emergencies}]
   ["что случилось"                         {:action :emergencies}]
   ;; перемещение
   ["перейди в лабораторию"                 {:action :move :room :laboratory}]
   ["иди в коридор"                         {:action :move :room :corridor}]
   ["пройди на склад"                       {:action :move :room :storage}]
   ["Перейди в машинное отделение, пожалуйста" {:action :move :room :engine}]
   ["иди в медотсек"                        {:action :move :room :medical}]
   ["отправляйся в реактор"                 {:action :move :room :reactor}]
   ["перейди в шлюз"                        {:action :move :room :airlock}]
   ["переместись в цпу"                     {:action :move :room :control}]
   ["иди в центр"                           {:action :move :room :control}]
   ;; шлюзы
   ["закрой шлюз лаборатория коридор"       {:action :close-gate :rooms [:laboratory :corridor]}]
   ["открой шлюз лаборатория коридор"       {:action :open-gate :rooms [:laboratory :corridor]}]
   ["закрой шлюз лаборатория-коридор"       {:action :close-gate :rooms [:laboratory :corridor]}]
   ["задрай люк между коридором и лабораторией" {:action :close-gate :rooms [:corridor :laboratory]}]
   ["открой шлюз в лабораторию"             {:action :open-gate :rooms [:laboratory]}]
   ["закрой шлюз шлюз коридор"              {:action :close-gate :rooms [:airlock :corridor]}]
   ["открыть переход реакторная машинное отделение" {:action :open-gate :rooms [:reactor :engine]}]
   ;; ремонт
   ["отремонтируй утечку"                   {:action :repair :target :leak :room nil}]
   ["почини утечку"                         {:action :repair :target :leak :room nil}]
   ["устрани течь в лаборатории"            {:action :repair :target :leak :room :laboratory}]
   ["заделай пробоину"                      {:action :repair :target :leak :room nil}]
   ["почини насос"                          {:action :repair :target :pump :room nil}]
   ["почини генератор в реакторной"         {:action :repair :target :generator :room :reactor}]
   ["почини жизнеобеспечение"               {:action :repair :target :life-support :room :life-support}]
   ["исправь утечку в отсеке жизнеобеспечения" {:action :repair :target :leak :room :life-support}]
   ["почини"                                {:action :repair :target nil :room nil}]
   ;; насосы
   ["включи насос"                          {:action :pump-on :room nil}]
   ["запусти насос в машинном отделении"    {:action :pump-on :room :engine}]
   ["выключи насос"                         {:action :pump-off :room nil}]
   ["останови насос в лаборатории"          {:action :pump-off :room :laboratory}]
   ;; энергия
   ["переведи 20 энергии на насос"          {:action :transfer-energy :amount 20 :target :pump :room nil}]
   ["направь двадцать пять энергии на жизнеобеспечение"
    {:action :transfer-energy :amount 25 :target :life-support :room :life-support}]
   ["дай тридцать процентов насосу"         {:action :transfer-energy :amount 30 :target :pump :room nil}]
   ["переведи 15 энергии на насос в лаборатории"
    {:action :transfer-energy :amount 15 :target :pump :room :laboratory}]
   ;; справка
   ["помощь"                                {:action :help}]
   ["команды"                               {:action :help}]
   ["Справка"                               {:action :help}]
   ;; чат
   ["скажи всем привет, коллеги"            {:action :say :to :all :text "привет, коллеги"}]
   ["Скажи всем: Робот, почини утечку!"     {:action :say :to :all :text "Робот, почини утечку!"}]
   ["скажи Ивану: проверь реактор"          {:action :say :to "Ивану" :text "проверь реактор"}]])

(deftest commands-test
  (is (<= 50 (count commands)))
  (doseq [[text expected] commands]
    (is (= expected (parse text)) text)))

(defn- are-incomplete [text hint]
  (is (= {:error :incomplete :hint hint} (parse text)) text))

(deftest incomplete-test
  (testing "команда понятна, но не хватает данных — пример правильной"
    (are-incomplete "перейди"               "перейди в лабораторию")
    (are-incomplete "иди в кухню"           "перейди в лабораторию")
    (are-incomplete "закрой шлюз"           "закрой шлюз лаборатория коридор")
    (are-incomplete "включи"                "включи насос")
    (are-incomplete "переведи энергию"      "переведи 20 энергии на насос")
    (are-incomplete "переведи 20 энергии"   "переведи 20 энергии на насос")
    (are-incomplete "скажи всем"            "скажи всем привет")
    (are-incomplete "покажи погоду"         "осмотри лабораторию")))

(deftest unknown-test
  (testing "опечатка в команде — подсказка похожей"
    (is (= {:error :unknown :hint "перейди в лабораторию"} (parse "перийди в лабораторию")))
    (is (= {:error :unknown :hint "отремонтируй утечку"} (parse "почени утечку"))))
  (testing "совсем непонятное — без подсказки"
    (is (= {:error :unknown :hint nil} (parse "абракадабра")))
    (is (= {:error :unknown :hint nil} (parse "!!!")))))

(deftest normalization-test
  (is (= ["осмотри" "лабораторию"] (parser/tokens "  Осмотри,   ЛАБОРАТОРИЮ!! пожалуйста ")))
  (is (= ["еще"] (parser/tokens "ЕЩЁ")))
  (is (= "лаборатор" (parser/stem "лаборатории") (parser/stem "лабораторию") (parser/stem "лаборатория")))
  (is (= "дом" (parser/stem "дом")) "короткое слово не обрезается"))

(deftest numbers-test
  (is (= 20 (parser/find-number ["переведи" "20" "энергии"])))
  (is (= 7 (parser/find-number ["семь"])))
  (is (= 45 (parser/find-number ["сорок" "пять"])))
  (is (= 100 (parser/find-number ["сто"])))
  (is (nil? (parser/find-number ["энергии"]))))

(deftest error-lines-test
  (is (= "ОШИБКА: команда не распознана. Возможно, вы имели в виду «перейди в лабораторию»."
         (protocol/unknown-command-error "перейди в лабораторию")))
  (is (= "ОШИБКА: команда не распознана. Наберите «помощь»."
         (protocol/unknown-command-error nil)))
  (is (= "ОШИБКА: команда неполная. Например: «перейди в лабораторию»."
         (protocol/incomplete-command-error "перейди в лабораторию"))))
