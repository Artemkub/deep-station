(ns deep-station.emergencies
  "Аварии: их последствия для станции и случайное появление.

  Всё — чистые функции. Случайность детерминирована: генератор создаётся
  заново из пары (seed, номер такта), поэтому одна и та же пара всегда даёт
  одну и ту же аварию. Это важно и для повторяемости игры, и для STM:
  перезапущенная транзакция такта выбросит ту же аварию, а не новую."
  (:import (java.util Random)))

(def vital-rooms
  "Жизненно важные помещения: утечка в них — критическая авария."
  #{:control :reactor :life-support})

(defn danger-level
  "Уровень опасности аварии вида `kind` в помещении `room`."
  [kind room]
  (case kind
    :leak                 (if (vital-rooms room) :critical :high)
    :pump-failure         :medium
    :generator-failure    :high
    :life-support-failure :critical))

(defn apply-emergency
  "Последствия аварии для `{:rooms :resources}`."
  [state {:keys [kind room]}]
  (case kind
    :leak                 (assoc-in state [:rooms room :leak?] true)
    :pump-failure         (assoc-in state [:rooms room :pump] :broken)
    :generator-failure    (assoc-in state [:resources :generator] :broken)
    :life-support-failure (assoc-in state [:resources :life-support] :broken)))

(defn candidates
  "Аварии, которые ещё могут произойти: утечка там, где её нет, поломка того,
  что пока исправно. Порядок фиксирован, чтобы выбор по seed был повторяемым."
  [{:keys [rooms resources]}]
  (let [ids (sort (keys rooms))]
    (concat
     (for [id ids :when (not (get-in rooms [id :leak?]))]
       {:kind :leak :room id})
     (for [id ids :when (not= :broken (get-in rooms [id :pump]))]
       {:kind :pump-failure :room id})
     (when (= :ok (:generator resources))
       [{:kind :generator-failure :room :reactor}])
     (when (= :working (:life-support resources))
       [{:kind :life-support-failure :room :life-support}]))))

(defn roll
  "Случайная авария на такте `tick` или nil.
  С вероятностью `chance` процентов выбирается одна из возможных аварий."
  [seed tick state chance]
  (let [rnd     (Random. (hash [seed tick]))
        options (vec (candidates state))]
    (when (and (< (.nextInt rnd 100) chance) (seq options))
      (let [{:keys [kind room] :as e} (nth options (.nextInt rnd (count options)))]
        (assoc e :level (danger-level kind room))))))
