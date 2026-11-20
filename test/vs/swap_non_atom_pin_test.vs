;; vs-test-timeout: 300 — MEASURED 2026-11-07 on the landed pair ad4f62913a: PASS (5 passed) at VS_TEST_TIMEOUT=300 where the
;; suite's default 60 s bound walled the file (its compile, not its run: the three 20k-cons loops take ~0.1 s each)
(ns swap-non-atom-pin-test
  (:require [clojure.test :refer [deftest is testing]]))

;; THE LEAKED PIN (2026-11-07, docs/vs-cohost/STATUS.md; core.vs 38864d204c). A swap! on a non-atom raised its cast error
;; inside the swap loop's pinned region (rt-atom-peek under rt-epoch-pin) and the pin was never released: no deferred
;; free landed for the rest of the run, and every allocation after it cost ~2.8 ms where it had cost 3 µs. MEASURED
;; before the fix (docs/vs-cohost/perf/alloc-growth6.vs): a 20k-cons loop 109 ms before `(try (swap! nil inc) …)`,
;; 8,856 ms after it, 26,770 ms after a second one. The loops now read the atom once before the pin.
(defn cons-loop-us []
  (let [t0 (System/nanoTime)]
    (loop [i 0 acc nil] (if (< i 20000) (recur (+ i 1) (cons i acc)) (count acc)))
    (quot (- (System/nanoTime) t0) 1000)))

(deftest swap-on-a-non-atom-raises-and-leaves-allocation-alone
  (testing "the cast error is Clojure's"
    (is (thrown? Throwable (swap! nil inc)))
    (is (thrown? Throwable (swap! {:a 1} assoc :b 2))))
  (testing "a throw out of the swap fn leaves allocation alone"
    (let [a (atom 0)
          before (cons-loop-us)
          _ (try (swap! a (fn [x] (throw (ex-info "in swap" {})))) (catch Throwable e nil))
          after (cons-loop-us)]
      (is (= 0 @a))
      (is (< after (* 5 (max before 1))) (str "before " before " us, after " after " us"))))
  (testing "a swap! on a non-atom, caught, leaves allocation alone"
    (let [before (cons-loop-us)
          _ (try (swap! nil inc) (catch Throwable e nil))
          _ (try (swap! nil inc) (catch Throwable e nil))
          after (cons-loop-us)]
      (is (< after (* 5 (max before 1))) (str "before " before " us, after " after " us")))))

;; D64 (2026-11-10): the same leaked pin on the four entries the 2026-11-07 fix did not reach. Each raised its error
;; inside the writer's pin with nothing to release it. MEASURED on pair 756da5f9 (landing/d56/pinleak/pl.vs, one process
;; per case, a 20k-cons loop before / after the caught error): a statement (swap! nil conj 1) 99 ms -> 13.4 s;
;; (add-watch nil ...) 90 ms -> 12.8 s; (set-validator! {} nil) 100 ms -> 12.4 s; (aget (array 1 2 3) nil) 108 ms ->
;; 13.2 s; value-position (swap! nil inc) unchanged (0.99x). The fix checks the operand (or casts the index) before the
;; pin: prog-h-state-commit-loop-w!, prog-h-atom-meta-swap!, prog-h-ea-aget, prog-h-ea-nth.
(def an-array (array 1 2 3))
(deftest a-raise-on-the-other-pinned-entries-leaves-allocation-alone
  (testing "each still raises Clojure's error"
    (is (thrown? Throwable (do (swap! nil conj 1) nil)))
    (is (thrown? Throwable (add-watch nil :k (fn [k r o n] n))))
    (is (thrown? Throwable (set-validator! {} nil)))
    (is (thrown? Throwable (aget an-array nil)))
    (is (thrown? Throwable (nth an-array 1e10))))
  (testing "and none of them leaves a pin behind"
    (let [before (cons-loop-us)
          _ (try (do (swap! nil conj 1) nil) (catch Throwable e nil))
          _ (try (add-watch nil :k (fn [k r o n] n)) (catch Throwable e nil))
          _ (try (set-validator! {} nil) (catch Throwable e nil))
          _ (try (aget an-array nil) (catch Throwable e nil))
          _ (try (nth an-array 1e10) (catch Throwable e nil))
          after (cons-loop-us)]
      (is (< after (* 5 (max before 1))) (str "before " before " us, after " after " us")))))
