(ns deep-station.client.core
  (:require [reagent.dom.client :as rdc]))

(defonce root (delay (rdc/create-root (js/document.getElementById "app"))))

(defn app []
  [:div
   [:h1 "Deep Station"]
   [:p "Клиент: каркас готов, см. docs/backlog.md (задачи 13–15)."]])

(defn init []
  (rdc/render @root [app]))
