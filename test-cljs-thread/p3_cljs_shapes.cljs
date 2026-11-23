(ns p3-cljs-shapes
  ;; The demo's ns form plus the one wiring change VS needs: on VS, :require-macros against
  ;; a .vs namespace resolves nothing (probed: even a non-builtin macro name is unresolved
  ;; through it, and the clause is silently inert) — macros are referred through the plain
  ;; :require, in both dialects. The :require-macros clause is kept here to prove it is
  ;; harmless; the :refer in :require is what makes future/in/spawn this namespace's.
    (:require-macros [cljs-thread.core :refer [future in spawn]])
    (:require [cljs-thread.core :as t :refer [future in spawn]]))

(def state (t/atom ::state {:counter 0}))
(def log (atom []))
(def renderer
     (spawn ::renderer
            (t/add-watch state ::render (fn [_ _ _ _] (swap! log conj :rendered)))))

;; splint/disable reason: (+ 1 2) is the demonstrated payload — this file is the
;; cljs-thread shapes demo, and the future's body is the shape under demonstration.
#_{:splint/disable [style/plus-one]}
(println "future" @(future (+ 1 2)))
(println "in" @(in renderer (+ 3 4)))
(swap! state update :counter inc)
(println "log" @(in renderer @log))
(println "counter" (:counter @state))
