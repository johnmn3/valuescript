(ns p3-identity
  ;; Thread-identity witnesses: an `in` body and a watch callback must run in the named
  ;; thread's context, on the one worker its loop task lives on — not on the caller.
  (:require [cljs-thread.core :as t :refer [future in spawn add-watch]]
            [vs.thread :as thread]))

(def state (t/atom ::state {:counter 0}))
(def seen (atom {}))
(def renderer
  (spawn ::renderer
    (add-watch state ::render
      (fn [_k _r _o _n] (swap! seen assoc :watch [(t/current-thread) (thread/worker-id)])))))

(println "main" [(t/current-thread) (thread/worker-id)])
(let [a @(in renderer [] [(t/current-thread) (thread/worker-id)])
      b @(in renderer [] [(t/current-thread) (thread/worker-id)])]
  (println "in-thread" (first a))
  (println "in-worker-same" (= (second a) (second b)))
  (println "in-worker-pos" (pos? (second a)))
  (swap! state update :counter inc)
  (let [w @(in renderer (:watch @seen))]
    (println "watch-thread" (first w))
    (println "watch-worker-eq-in" (= (second w) (second a)))))
(println "future-ctx" @(future (t/current-thread)))
