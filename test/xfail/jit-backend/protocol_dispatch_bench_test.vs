;; gaps: JIT-08 · constraints: L12/C5
(ns jit-protocol-dispatch-bench-test
  "L12 C5 (JIT-08): the decision rule's bench - a protocol method call on a deftype within 2x of a direct fn call.

   Plan the L12 plan C5: if a protocol-dispatch microbench (`(defprotocol P (m [x]))`,
   1M calls on a deftype) is within 2x of a direct fn call WITHOUT the kernel method cache, delete the three
   eve_method_cache_* exports and their code; otherwise wire the linked program's protocol dispatch to them.

   RED by design. MEASURED on the committed builder (integration db92fabd3 + L12, 2026-10-14, box load 4-11):
   - 1M calls of a one-method protocol on a deftype, one run: 10531 ms against 187 ms for `(direct x)` (a constant), 56x;
     the other coordinator's work-L12-r2 e0ebbba607 reports 1.38x for a field-reading direct fn - not reproduced here
     (a field read `(.-v this)` inside the method itself traps, see below).
   - this file under `vs test`: WALLED(run trap) - the second million protocol calls of one program run to an
     `unreachable`. Bisected with 3M-iteration loops of each step of the dispatch (work doc section 6, round 2):
     `(deref a)` and `(get hm \"m\")` finish 3M iterations; `(vs.core/prog-h-vs-type x)` on a deftype instance traps
     within 3M calls. core.vs prog-h-vs-type reads `(-c2-get3 x :vs-type (rt-nil))` per call - the per-call cost
     (277 ms per 100k = 2.8 us) and the trap are one defect, in core.vs (L09/L08), not in the method cache.
   The plan's rule (2x holds: delete the cache exports; otherwise wire the cache) is therefore decided by neither number
   in the work's favour: the bound does not hold, and the kernel cache cannot serve a linked program (keyed by the
   interpreter's instance user-CID at instance+257, answering interpreter fn-blocks, composed in the global scratch
   EVE_METHOD_KEY_BUF / HASH_BUF under one global root which auto-par workers would race on). The exports are dead
   either way (no linked artifact imports them) and are removed (eve.vs defn-); this test pins the bound the rule names
   and is green when dispatch reaches it."
  (:require [clojure.test :refer [deftest is testing]]))

(defprotocol P (m [x]))
(deftype T [v] P (m [this] 1))

(defn- direct [x] 1)

(defn- now-ms [] (/ (System/nanoTime) 1000000.0))

(defn- median3 [a b c] (nth (sort [a b c]) 1))

(defn- run-direct [x]
  (loop [i 0 acc 0] (if (< i 1000000) (recur (inc i) (+ acc (direct x))) acc)))

(defn- run-proto [x]
  (loop [i 0 acc 0] (if (< i 1000000) (recur (inc i) (+ acc (m x))) acc)))

(defn- bench3 [f x]
  (let [[r1 t1] (let [t0 (now-ms) r (f x)] [r (- (now-ms) t0)])
        [r2 t2] (let [t0 (now-ms) r (f x)] [r (- (now-ms) t0)])
        [r3 t3] (let [t0 (now-ms) r (f x)] [r (- (now-ms) t0)])]
    [r1 (median3 t1 t2 t3)]))

(deftest protocol-dispatch-within-2x-of-direct
  (testing "1M protocol calls on a deftype vs 1M direct fn calls, medians of three"
    (let [x (->T 1)
          [rd direct-ms] (bench3 run-direct x)
          [rp proto-ms]  (bench3 run-proto x)]
      (is (= 1000000 rd) "direct value")
      (is (= 1000000 rp) "protocol value")
      (println (str "  direct " direct-ms " ms, protocol " proto-ms " ms, ratio " (/ proto-ms direct-ms) "x"))
      (is (<= proto-ms (* 2.0 direct-ms))
          (str "protocol dispatch " proto-ms " ms is over 2x the direct call's " direct-ms " ms")))))

(deftest protocol-dispatch-answers
  (testing "dispatch itself is right (a guard: the bound above is about speed only)"
    (is (= 1 (m (->T 1))))))
