(ns p3-smoke
  (:require [cljs-thread.core :as t :refer [future in spawn add-watch]]))

(def state (t/atom ::state {:counter 0}))
(def log (atom []))
(def renderer
  (spawn ::renderer
    (add-watch state ::render (fn [_k _r o n] (swap! log conj [(:counter o) (:counter n)])))))

(println "future-str" @(future "hello"))
(println "future-kw" @(future :done))
(println "future-vec" @(future [] [1 [2 3] {:a "x"}]))
(println "in-basic" @(in renderer (+ 1 2)))
(println "in-conveyed" (let [x 40] @(in renderer (+ x 2))))
(println "in-kw" @(in renderer :kw))
(println "in-vec" @(in renderer [] [1 [2 3] {:a "x"}]))
(println "in-yield" @(in renderer (yield :early) :late))
(println "in-err" (try @(in renderer (throw (ex-info "boom" {:code 7})))
                       (catch :default e (ex-message e))))
(swap! state update :counter inc)
(swap! state update :counter inc)
(println "watch-log" @(in renderer @log))
(println "state" @state)
