(ns core-async-test
    "CLJSJ: core.async 1.8.741's channel runtime (vendored unmodified under vs/vendor/cljs/core.async) — ManyToManyChannel
   (^:mutable fields set! in place), RingBuffer and the fixed buffer (an Object block, ICounted), boxes (a reify of
   cljs.core/IDeref), the dispatcher (goog.async.nextTick over vs.cljs's microtask loop). put! and take! here are the
   channel protocol's, with handlers: what cljs.core.async's put! / take! are (that namespace itself is built from go
   blocks — macros, the user-macro stop of docs/cljs-compat/design.md §8)."
    (:require [clojure.test :refer [deftest is]]
              [cljs.core.async.impl.protocols :as impl]
              [cljs.core.async.impl.channels :as channels]
              [cljs.core.async.impl.buffers :as buffers]))

(def log (atom []))

(defn handler [f]
      (reify impl/Handler
             (active? [_] true)
             (blockable? [_] true)
             (commit [_] f)))

(defn note [tag] (fn [v] (swap! log conj [tag v])))

(deftest buffered-round-trip
         (let [c (channels/chan (buffers/fixed-buffer 2))]
              (is (true? @(impl/put! c :a (handler (note :put-a)))))
              (is (true? @(impl/put! c :b (handler (note :put-b)))))
              (is (= 2 (count (.-buf c))))
              (is (impl/full? (.-buf c)))
              (is (= :a @(impl/take! c (handler (note :take-1)))))
              (is (= 1 (count (.-buf c))))
              (is (= :b @(impl/take! c (handler (note :take-2)))))
              (is (nil? (impl/take! c (handler (note :parked-take)))))      ; nothing buffered: the taker parks
              (is (true? @(impl/put! c :c (handler (note :put-c)))))     ; meets the parked taker, delivered by dispatch
              (is (= [] @log))))

(deftest unbuffered-rendezvous
         (let [c (channels/chan nil)]
              (is (nil? (impl/put! c :x (handler (note :put-x)))))       ; no taker yet: the putter parks
              (is (= :x @(impl/take! c (handler (note :take-x)))))       ; the taker takes the parked value now
              (impl/close! c)
              (is (impl/closed? c))
              (is (nil? @(impl/take! c (handler (note :take-closed)))))
              (is (false? @(impl/put! c :y (handler (note :put-closed)))))))

(deftest ring-buffer
         (let [r (buffers/ring-buffer 2)]
              (.unbounded-unshift r 1)
              (.unbounded-unshift r 2)
              (.unbounded-unshift r 3)                                   ; resizes past 2
              (is (= 3 (.-length r)))
              (is (= [1 2 3] [(.pop r) (.pop r) (.pop r)]))
              (is (nil? (.pop r)))))

(deftest sliding-and-dropping
         (let [s (buffers/sliding-buffer 2) d (buffers/dropping-buffer 2)]
              (doseq [x [1 2 3]] (impl/add! s x) (impl/add! d x))
              (is (= [2 3] [(impl/remove! s) (impl/remove! s)]))
              (is (= [1 2] [(impl/remove! d) (impl/remove! d)]))))

;; clj-kondo/ignore reason: vs.cljs is a ValueScript runtime namespace (implemented
;; in .vs, loaded by the VS cljs test harness before this file); it is not a source
;; namespace in this repo and cannot be required from here.
#_{:clj-kondo/ignore [:unresolved-namespace]}
(vs.cljs/run-loop!)

(deftest dispatched-callbacks
  ;; the put callbacks that rendezvoused, run by the dispatcher on the loop: the parked taker got :c, the parked
  ;; putter :x was told true
         (is (= #{[:parked-take :c] [:put-x true]} (set @log))))
