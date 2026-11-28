(ns future-join-hold-test
  "G1 Y2b (2026-10-31) — a future's SLOT holds what it carries: the closure a thread-future posts until a worker has run
   it, and the task's result from the task's unit end until the joiner that wins the slot's claim takes it
   (vs/wasm-threads/transform.py $vs_run_task / $vs_vfuture_claim_ok; thread.vs mesh-spawn* links rt-take and
   rt-unit-end-hold into every program that requires vs.thread). The defects these pin: on pair c3b47e11 the post held
   nothing in a vs.thread program (rt-take and leg:r.ls were link stubs), so a closure posted from inside a fn was freed
   by its poster's scope and a worker invoked the reused block (ClassCastException #object[], ArityException), and the
   result was freed under its joiner (bad= 3000 in g1_y2a_result_xfer.vs). Mesh programs: vs/wasm-threads/tests/progs/
   g1_y2a_cce_min.vs, g1_y2a_result_xfer.vs (rows g1-y2b-* in vs/wasm-threads/tests/run.py). On one thread a
   thread-future runs at creation, so these pass trivially there; the pin is the mesh run:
   vs run --workers 2 vs/test/vs/future_join_hold_test.vs (measured on the wasmtime and node hosts). vs-test-timeout: 300"
  (:require [clojure.test :refer [deftest testing is]]
            [vs.thread :refer [thread-future thread-join]]))

(deftest y2b-mapv-spawn-mapv-join
  (testing "g1_y2a_cce_min.vs: one future posted from inside mapv's fn, joined through mapv"
    (let [futs (mapv (fn [i] (thread-future (fn [] [i 7]))) (range 1))
          rs (mapv thread-join futs)]
      (is (= [[0 7]] rs)))))

(deftest y2b-many-posts-from-inside-a-fn
  (testing "200 rounds of four futures posted from inside a fn and joined through mapv: every closure runs, every result reads"
    (is (= 0 (loop [round 0 bad 0]
               (if (< round 200)
                 (let [rs (mapv thread-join (mapv (fn [i] (thread-future (fn [] [round i (* i i)]))) (range 4)))]
                   (recur (inc round) (if (= rs (mapv (fn [i] [round i (* i i)]) (range 4))) bad (inc bad))))
                 bad))))))

(deftest y2b-joined-result-is-a-live-block
  (testing "a joined result is a live block after the worker's unit end and main's churn (the slot held it; the joiner took it)"
    (let [rs (mapv thread-join (mapv (fn [i] (thread-future (fn [] (vec (range (* 100 (inc i))))))) (range 2)))
          junk (mapv (fn [r] [r r [r r]]) (range 3000))]
      (is (= [100 200] (mapv count rs)))
      (is (= [99 199] (mapv peek rs)))
      (is (= 3000 (count junk)))
      (is (every? (fn [r] (= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr r)))) rs) "each delivered root is a live block"))))

(defn xfer-build [i]
  (loop [r 0 out []]
    (if (< r 3000) (recur (inc r) (conj out [i r [i r]])) out)))

(deftest y2b-result-xfer
  (testing "g1_y2a_result_xfer.vs: two tasks each return 3000 [i r [i r]]; main allocates after the joins; every entry reads back"
    (let [rs (mapv thread-join (mapv (fn [i] (thread-future (fn [] (xfer-build i)))) (range 2)))
          junk (mapv (fn [r] [r r [r r]]) (range 3000))]
      (is (= 3000 (count junk)))
      (is (= [3000 3000] (mapv count rs)))
      (is (= 0 (count (remove true? (for [i (range 2) r (range 3000)] (= [i r [i r]] (nth (nth rs i) r))))))))))
