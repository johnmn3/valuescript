(ns p3-core-watch
  ;; The :core-owned watch: written from a named thread, delivered at the main thread's next
  ;; wait in this API (the helping pump). Plus: spawn by opts map + boot deref, the handle
  ;; as an `in` target, the :pool target, remove-watch, and the unknown-target error.
  (:require [cljs-thread.core :as t :refer [in spawn add-watch remove-watch]]))

(def state (t/atom ::state {:counter 0}))
(def core-log (atom []))
(add-watch state ::core-watch (fn [_k _r o n] (swap! core-log conj [(:counter o) (:counter n)])))

(def writer (spawn {:id ::writer} :booted))
(println "boot-deref" @writer)
(println "pool" @(in :pool (+ 1 1)))
(println "handle-in" @(in writer (+ 2 2)))
@(in writer (swap! state update :counter inc))
@(in writer :again)
(println "core-log-after-pump" @core-log)
(remove-watch state ::core-watch)
@(in writer (swap! state update :counter inc))
@(in writer :again)
(println "core-log-after-remove" @core-log)
(println "unknown"
         (= "cljs-thread: unknown target :p3-core-watch/nope (spawn it first)"
            (try @(in ::nope 1) (catch :default e (ex-message e)))))
