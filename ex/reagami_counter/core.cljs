(ns reagami-counter.core
  ;; cljs-thread's reagami-counter demo (johnmn3/cljs-thread, branch eve-external, ex/reagami_counter/src/
  ;; reagami_counter/core.cljs), compiled by VS in its ClojureScript dialect and run on the browser page host. The
  ;; program runs in the page's Web Worker; the page thread applies its DOM ops. Three changes from the original, each
  ;; forced by the platform (docs: vs/ex/reagami_counter/README.md):
  ;;   1. the macros are referred through :require (VS's :require-macros resolves nothing), with add-watch from
  ;;      cljs-thread.core (a named atom's cross-thread watches are that namespace's);
  ;;   2. d3 and canvas-confetti are the page's libraries, reached through vs.dom's proxy executor (px-global /
  ;;      px-call) — no npm module crosses into the program;
  ;;   3. the program starts itself: (main), then vs.dom's event loop.
    (:require
     [cljs-thread.core :as t :refer [future in spawn add-watch]]
     [reagami.core :as reagami]
     [vs.dom :as dom]))

;; we're in a worker right now...

(defonce state (t/atom ::state {:counter 0}))

(defn update-bar! [n]
      (-> (dom/px-call (dom/px-global "d3") "select" "#bar")
          (dom/px-call "transition")
          (dom/px-call "duration" 300)
          (dom/px-call "attr" "width" (str (* n 10) "%"))))

(defn confetti [opts]
      (dom/px-call (dom/px-global "confetti") nil opts))

(defn my-component []
      [:div
       [:svg {:width "100%" :height 40}
        [:rect#bar {:x 0 :y 5 :height 30 :fill "#4CAF50" :rx 4 :width 0}]]
       [:div "Counted: " @(future (* 100 (:counter @state)))]
       [:button
        {:on-click #(let [n (:counter (swap! state update :counter inc))]
                         (update-bar! n)
                         (when (= n 10)
                               (confetti {:particleCount 200 :spread 70})))}
        "Click me!"]])

(defn render []
      (reagami/render (.querySelector js/document "#app") [my-component]))

(def renderer
     (spawn ::renderer
            (add-watch state ::render (fn [_ _ _ _] (render)))))

(defn ^:export main []
      (in renderer (render)))

(main)
(dom/run!)
