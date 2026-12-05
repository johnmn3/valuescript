(ns dom-future
  ;; test/hosts/browser/progs/dom_future.cljs — the reagami counter's shape (docs/examples/reagami_counter/core.cljs: a
  ;; named atom, a spawned renderer that re-renders on its watch, a render that derefs a future, a button whose click
  ;; swaps the atom) with the threads named in the DOM, for threads_test.py's mesh-page check: the future's worker id
  ;; differs from main's while a click still updates the page.
  (:require
   [cljs-thread.core :as t :refer [future in spawn add-watch]]
   [reagami.core :as reagami]
   [vs.thread :as thread]
   [vs.dom :as dom]))

(defonce state (t/atom ::state {:counter 0}))

(defn my-component []
  (let [[v w] @(future (vector (* 100 (:counter @state)) (thread/worker-id)))]
    [:div
     [:div#count (str "Counted: " v)]
     [:div#ids (str "future-worker " w " render-worker " (thread/worker-id))]
     [:button {:on-click #(swap! state update :counter inc)} "Click me!"]]))

(defn render []
  (reagami/render (.querySelector js/document "#app") [my-component]))

(def renderer
  (spawn ::renderer
         (add-watch state ::render (fn [_ _ _ _] (render)))))

(println "main-worker-id" (thread/worker-id))
(in renderer (render))
(dom/run!)
