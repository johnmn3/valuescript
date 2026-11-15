(ns p3-demo-shapes
  ;; The reagami-counter demo's own call shapes, with reagami/d3/confetti replaced by
  ;; recording stubs: defonce named atom, spawn ::renderer holding the render watch,
  ;; a future derefed inside the component, (in renderer (render)) from main, clicks
  ;; swap!ing the atom so renders land on the renderer thread.
  (:require [cljs-thread.core :as t :refer [future in spawn add-watch]]))

(defonce state (t/atom ::state {:counter 0}))
(def bar-calls (atom []))
(def renders (atom []))

(defn update-bar! [n]
  (swap! bar-calls conj (* n 10)))

(defn my-component []
  [:div
   [:svg {:width "100%" :height 40}
    [:rect#bar {:x 0 :y 5 :height 30 :width 0}]]
   [:div "Counted: " @(future (* 100 (:counter @state)))]
   [:button "Click me!"]])

(defn render []
  (swap! renders conj (my-component)))

(def renderer
  (spawn ::renderer
    (add-watch state ::render (fn [_ _ _ _] (render)))))

(defn click! []
  (let [n (:counter (swap! state update :counter inc))]
    (update-bar! n)
    (when (= n 10) :confetti)))

(defn main []
  @renderer ;; the boot item (the add-watch) has completed: registration is in force
  (in renderer (render))
  (dotimes [_ 3] (click!))
  @(in renderer (count @renders)))

(println "renders" (main))
(println "bar" @bar-calls)
(println "counter" (:counter @state))
