;; CC-MISC-03 — `par-xf-apply` applies a transducer in parallel.
;;
;; Severity: missing (gap doc §12-E).
;; Steps: (par-xf-apply (comp (map inc) (filter odd?)) (range 1000)) → same vector as
;;   the sequential (sequence …) result; the chunks ran on worker threads (observed via
;;   vs.thread/thread-worker?); (par-xf-apply xf []) → empty list.
;; Expected (VSv1): chunks the input (up to 4 workers), applies the transducer per
;;   chunk, concatenates (1b37d45e:src/vs/runtime.js:6160).
;; HOSTLESS FILE + MESH ROW (L09 round 5, M1): everything here is hostless; the worker half (every chunk on a worker thread) is
;; mesh row `l06-c1-par-equals-serial-mesh` (vs/wasm-threads/tests/run.py: its `l06-c1 on-worker=` line, program
;; progs/l06_par_equals_serial.vs). Red on chain18's gen2 only through the statement-position `swap!` defect (WALLED form 36
;; `conj: not a collection: number`, `(swap! on-worker conj ..)` below): the integration's post-swap-stmt fix is in chain19's gen2.
(ns cc-misc-03-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.thread :as th]))

(deftest par-xf-apply-parallel-transduction
  (testing "same values as the sequential application, as a vector"
    (let [xf (comp (map inc) (filter odd?))
          expected (into [] (sequence xf (range 1000)))
          got (par-xf-apply xf (range 1000))]
      (is (= expected got))))
  (testing "the chunk fn ran over every element (the worker half -- every chunk on a worker thread -- is mesh-only:
            it is read under the mesh by vs/wasm-threads/tests/progs/l06_par_equals_serial.vs, run.py row
            l06-c1-par-equals-serial-mesh; hostless th/thread-worker? is false on the one thread -- L06 C17 / L09 CC-MISC-03)"
    (let [on-worker (atom [])
          xf (comp (map (fn [x] (swap! on-worker conj (th/thread-worker?)) (inc x)))
                   (filter odd?))]
      (par-xf-apply xf (range 100))
      (is (= 100 (count @on-worker)))))
  (testing "a stateful transducer answers exactly the sequential application (L06 C17: one pass, never per chunk)"
    (is (= 3 (count (par-xf-apply (comp (map inc) (take 3)) (range 1000)))))
    (is (= (vec (sequence (dedupe) (range 1000))) (vec (par-xf-apply (dedupe) (range 1000))))))
  (testing "empty input → empty list"
    (is (= '() (par-xf-apply (comp (map inc) (filter odd?)) [])))))
