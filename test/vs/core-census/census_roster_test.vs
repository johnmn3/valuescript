;; gaps: CC-STREAM-01 CC-STREAM-02 CC-STREAM-03 CC-STREAM-04 CC-WAIT-01 CC-WAIT-02 CC-WAIT-03 CC-WAIT-04 CC-MISC-09 · constraints: C1 C2
;;
;; C1: every async name resolves to exactly one row -- L13's (core.vs VFUTURE / WAITABLE SETS / RENDEZVOUS STREAMS) --
;; with VSv1's signature (1b37d45e:src/vs/runtime.js 'stream' :5995, 'waitable-set' :5864, 'yield' :6185, the
;; stream and wait rows between them). The roster half is a gate line, not a deftest: core_vars.vs's core-var-table
;; carries each name once (`dups []`).
;; C2: `stream` called with an argument constructs the same rendezvous stream as `(stream)`. VSv1's row is
;; `'stream': () => {…}` (runtime.js:5995): a JS function ignores an extra argument, so `(stream 4)` answered the same
;; rendezvous stream. The census work's arity-1 buffered body that `stream?` rejected (CC-STREAM-01) is deleted (L13).
;;
;; RED on the committed builder: `(stream 4)` is outside the declared arity set `stream 0` (core.vs ;;@arity, L13), an
;; ArityException at the call. Moves to vs/test/vs/ when green on a builder carrying L09's core.vs.
(ns census-roster-test
  (:require [clojure.test :refer [deftest testing is]]))

(deftest async-names-resolve-once
  (testing "each async name is a function"
    (is (fn? stream))
    (is (fn? stream?))
    (is (fn? closed?))
    (is (fn? close!))
    (is (fn? >!!))
    (is (fn? <!!))
    (is (fn? offer!))
    (is (fn? poll!))
    (is (fn? waitable-set))
    (is (fn? waitable-set?))
    (is (fn? poll-any))
    (is (fn? poll-all))
    (is (fn? wait-any))
    (is (fn? wait-all))
    (is (fn? yield))
    (is (fn? async-to-array)))
  (testing "VSv1's arities"
    (is (stream? (stream)))
    (is (stream? (stream 0)))
    (is (nil? (let [s (stream)] (close! s) (<!! s))) "<!! of a closed stream is nil (arity 1)")
    (is (false? (offer! (stream) 1)) "offer! with no taker is false (arity 2)")
    (is (nil? (poll! (stream))) "poll! of an empty stream is nil (arity 1)")
    (is (waitable-set? (waitable-set [(future 1)])))
    (is (= 7 (yield 7)) "yield outside a spawn answers its value")))

(deftest stream-with-an-argument
  (testing "(stream n) is the same rendezvous stream type as (stream)"
    (is (stream? (stream 4)))
    (is (false? (closed? (stream 4))))
    (is (false? (offer! (stream 4) 1)) "a rendezvous stream holds no buffer: no taker, no offer")))

;; `>!!` answers nil on every path (VSv1: 1b37d45e:src/vs/runtime.js:6103-6114 `return null` at the direct hand-off, the parked
;; writer's ack resolves null; :448-458 _streamTryPutSync `return null`). The first row answered true (found by the mesh row
;; l09-cc-stream-04-mesh, round 5). A taker is parked by hand here (a bare vfuture in the stream's state) so one thread can
;; reach the hand-off path the mesh reaches with two.
(deftest put-answers-nil
  (testing "a put handed to a parked taker answers nil and resolves the taker with the value"
    (let [s (stream)
          taker (vfuture)]
      (swap! (:state s) (fn [st] (assoc st :takers [taker])))
      (is (nil? (>!! s 7)))
      (is (= 7 @taker)))))
