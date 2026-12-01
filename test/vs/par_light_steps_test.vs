;; par_light_steps_test.vs — perf-C (2026-11-30): a step fn of straight-line scalar code is LIGHT, not heavy.
;; PAR (analyzer.vs par-emit) splits a "heavy" site from 2 elements, one element a slice. par-heavy? called a site heavy
;; when any step named a fn outside clojure.*, whatever the fn cost. MEASURED before (integration e5bb0b72e712's records,
;; pair abf1374695369712, 4 cores at load 5-7, bench/perfc/dispatch_rows.vs; ns a call of (reduce + 0 (map f v)) with
;; f = (+ x 3), four workers / one worker): n = 2 461,354 / 6,827 (68x) · 8 142x · 64 77x · 256 15x · 1,000 4.2x —
;; about 225 us a dispatched slice against a step of nanoseconds.
;; A fn is light when its body is literals, name reads, if / do / when / cond / and / or / let, clojure.core scalar ops
;; and calls of light fns (analyzer.vs THE LIGHT STEP). A site whose only user fns are light no longer splits below the
;; core-only floor (4,096 elements); a step that may loop or recurse still splits from 2.
;; The dispatch counter is the kernel's (auto_par_scan_test.vs). The split happens only with more than one worker and
;; `vs test` runs one thread, where every count below is 0 before and after. The run that shows the change:
;;   vs run --max-threads 4 test/vs/par_light_steps_test.vs
;; BEFORE the change, that run on pair abf1374695369712: the six light checks failed — (= 0 8) and (= 0 16), the slices
;; each site dispatched — and the loop step's two split checks passed.
;; Every answer is JVM Clojure 1.12's. No Java interop, so the file runs on a probe pair.
;; The sites sit in top-level defns: F1 walks a defn's body, never a deftest's or an is's.
(ns par-light-steps-test
  (:require [clojure.test :refer [deftest is testing]]))

(def cores (vs.core/prog--available-processors--0))

;; [answer spawned] of a thunk, the counters reset before it
(defn run-counted [thunk]
  (js/kr.par_reset)
  (let [r (thunk)]
    [r (js/kr.par_spawned)]))

(defn split-as-cores? [spawned]
  (if (> cores 1) (pos? spawned) (= 0 spawned)))

(defn near? [want got] (let [d (- want got)] (< (if (< d 0) (- d) d) 1.0e-6)))

;; light: straight-line scalar code
(defn f [x] (+ x 3))
(defn a [i j] (/ 1.0 (+ (quot (* (+ i j) (+ i j 1)) 2) i 1)))
(defn clamp [x] (let [y (* 2 x)] (if (> y 100) 100 y)))
(defn g [x] (+ (f x) (clamp x)))
;; not light: a loop, and a recursion
(defn sum-to [x] (loop [i 0 s 0] (if (< i x) (recur (inc i) (+ s i)) s)))
(defn fact [x] (if (< x 2) 1 (* x (fact (dec x)))))

(defn light-sum [v] (reduce + 0 (map f v)))
(defn light-nested [v] (reduce + 0 (map g v)))
(defn light-lit [v i] (reduce + 0.0 (map (fn [x] (* (a i 1) x)) v)))
(defn heavy-loop-sum [v] (reduce + 0 (map sum-to v)))
(defn heavy-rec-sum [v] (reduce + 0 (map fact v)))

(def v8 [1 2 3 4 5 6 7 8])
(def v12 [1 2 3 4 5 6 7 8 9 10 11 12])
(def v1k (vec (range 1000)))

(deftest a-light-step-does-not-split-a-small-seed
  (testing "a one-line fn"
    (let [[r n] (run-counted #(light-sum v8))] (is (= 60 r)) (is (= 0 n)))
    (let [[r n] (run-counted #(light-sum v1k))] (is (= 502500 r)) (is (= 0 n))))
  (testing "a fn that calls light fns only, one with a let and an if"
    (let [[r n] (run-counted #(light-nested v8))] (is (= 132 r)) (is (= 0 n)))
    (let [[r n] (run-counted #(light-nested v1k))] (is (= 599950 r)) (is (= 0 n))))
  (testing "a fn literal that closes over a local and calls a light fn (the museum's spectral_norm step)"
    (let [[r n] (run-counted #(light-lit v8 2))] (is (near? 4.0 r)) (is (= 0 n)))
    (let [[r n] (run-counted #(light-lit v1k 2))] (is (near? 55500.0 r)) (is (= 0 n)))))

(deftest a-step-that-may-loop-still-splits-from-two-elements
  (testing "a loop in the step"
    (let [[r n] (run-counted #(heavy-loop-sum v8))] (is (= 84 r)) (is (split-as-cores? n)))
    (let [[r n] (run-counted #(heavy-loop-sum v1k))] (is (= 166167000 r)) (is (split-as-cores? n))))
  ;; a recursive step is not light, and it is no PAR site either: a self-call reads no purity verdict (analyzer.vs
  ;; f1-note-def!), so the site is never proven splittable — before this change and after it. Its answers are pinned;
  ;; its dispatch count is not (BEFORE, pair abf1374695369712: both dispatched 0).
  (testing "a recursive step answers right"
    (is (= 46233 (heavy-rec-sum v8)))
    (is (= 522956313 (heavy-rec-sum v12)))))
