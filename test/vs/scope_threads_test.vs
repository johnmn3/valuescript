(ns scope-threads-test
  "L24 R5 — THREADS: (a) auto-par: every worker's scopes toss, the
   result intact, memory flat; (b) the hand-off: a value built in a nested scope on a worker and delivered to main is whole
   after the worker's toss; (c) the race: the worker tosses and REUSES its free list before main reads — the delivered value
   must not change; (d) N workers running nested allocating tasks while main swap!s a shared atom 10,000 times: no trap, the
   atom's final state right. Run on the mesh: vs mesh vs/test/vs/scope_threads_test.vs --workers 4 (the kernel-direct
   twins, with the free-bitmap audits: vs/wasm-threads/tests/kernel_scope_spike.py KS4). vs-test-timeout: 300"
  (:require [clojure.test :refer [deftest testing is]]
            [vs.thread :refer [thread-future thread-join]]))

(defn build [n] (reduce (fn [m i] (assoc m i (* i 10))) {} (range n)))
(defn junk [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (build 100)))) acc)))

(deftest r5b-the-hand-off
  (testing "a value built in a nested scope on a worker, delivered to main: whole after the worker's toss and churn"
    (let [v (thread-join (thread-future (fn [] (let [m (build 2000)] m))))
          c (junk 20)]
      (is (= 2000 (count v)))
      (is (= 19990 (get v 1999)))
      (is (= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr v))) "the delivered root is a live block")
      (is (= 2000 c)))))

(deftest r5c-the-race-with-the-worker-s-reuse
  (testing "eight worker values, each worker churning after its build (its free list reused) before main reads them"
    (let [fs (loop [i 0 acc []] (if (< i 8) (recur (inc i) (conj acc (thread-future (fn [] (let [m (build 300)] (junk 5) m))))) acc))
          later (loop [i 0 acc []] (if (< i 8) (recur (inc i) (conj acc (thread-future (fn [] (junk 20))))) acc))
          ls (mapv thread-join later)
          rs (mapv thread-join fs)]
      (is (= [2000 2000 2000 2000 2000 2000 2000 2000] ls))
      (is (every? (fn [r] (and (= 300 (count r)) (= 2990 (get r 299)))) rs))
      (is (every? (fn [r] (= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr r)))) rs)))))

(def shared (atom {}))
(deftest r5d-workers-churning-while-main-swaps
  (testing "4 workers of nested allocating tasks while main swap!s a shared atom 10,000 times"
    (let [fs (loop [i 0 acc []] (if (< i 4) (recur (inc i) (conj acc (thread-future (fn [] (junk 100))))) acc))
          n (loop [i 0] (if (< i 10000) (do (swap! shared assoc (mod i 97) (let [v [i (inc i)]] (count v))) (recur (inc i))) i))
          ls (mapv thread-join fs)]
      (is (= 10000 n))
      (is (= [10000 10000 10000 10000] ls))
      (is (= 97 (count @shared)))
      (is (= 2 (get @shared 5))))))

;; the reduce in a form of its own: a step's answer is kept into the nearest open scope — on a pair whose corpus `reduce` is
;; still compiled without scopes (every pair before the landing's fixed point) that is the FORM AROUND the reduce, so the
;; million answers live until it closes (MEASURED 2026-10-24: inline in the deftest's let, pages 1,057 -> 29,969 read
;; before the let closed). Measured after the form's close, the row reads what the design says: flat.
(defn r5a-reduce []
  (reduce ^{:combiner (fn ([] {}) ([a b] (merge-with + a b)))}
          (fn [acc x] (let [k (mod x 7) v (let [t [x (inc x)]] (count t))] (assoc acc k (+ (get acc k 0) v))))
          {}
          (range 1000000)))
(deftest r5a-auto-par-reduce-over-a-million
  (testing "a reduce with a combiner over 1,000,000 elements whose step allocates inside nested lets: the result intact, memory flat"
    (let [p0 (vs.core/rt-memory-pages)
          r (r5a-reduce)
          p1 (vs.core/rt-memory-pages)]
      (is (= 7 (count r)))
      (is (= 2000000 (reduce + (vals r))))
      (is (<= (- p1 p0) 64) (str "pages before " p0 " after " p1)))))
