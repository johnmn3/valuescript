;; k2-2-pmap-probe.vs — skeptic 2 of K2's design (u2/reviews/k2-2.md), one run on pair 3261508d85821993.
;; The failing test's four rows (u2/k2/probe_today.vs) with each store loop run inside a PMAP CHUNK instead of a future.
;; On one thread `(future …)` is no unit: macros.vs:2422-2427 → core.vs:10273-10294 (serial leg) → prog-h-vfuture-force
;; 10587-10619 → rt-try0, no rt-unit-begin. A pmap chunk is one: macros.vs:2457-2463 → core.vs:7480-7482 →
;; prog-h-lzpmap-fill 7449-7454 → prog-h-future-spawn 20088-20103 → rt-unit-begin. So these rows are the ones K2's
;; bottom 2 could move; today they must read red like probe_today's.
;; The last line: a value superseded inside a unit and returned as the unit's answer (pm_unit_end_hold holds it before
;; the toss, program_runtime.vs:27422-27424) must read right after the unit.
(require '[vs.memstat :as m])
(defn live-blocks [] (reduce + (:live (:classes (m/snapshot)))))
(defn in-unit [f] (first (pmap (fn [_] (f)) [0])))
(def n 100000)
(def w 100)
(defn s-of [i] (str "pstore-unit-release-string-" i))
(defn v-of [i] (vector (str "pstore-unit-release-a-" i) (str "pstore-unit-release-b-" i)))
(defn local-strings [k] (loop [i 0 x nil] (if (< i k) (recur (inc i) (s-of i)) x)))
(defn local-vectors [k] (loop [i 0 x nil] (if (< i k) (recur (inc i) (v-of i)) x)))
(defn fill-strings [k slots]
  (let [a (object-array slots)]
    (loop [i 0] (if (< i k) (do (aset a (rem i slots) (s-of i)) (recur (inc i))) a))))
(defn fill-vectors [k slots]
  (let [a (object-array slots)]
    (loop [i 0] (if (< i k) (do (aset a (rem i slots) (v-of i)) (recur (inc i))) a))))
(def b0 (live-blocks))
(def r-cs (in-unit (fn [] (local-strings n))))
(def b1 (live-blocks))
(def r-s (in-unit (fn [] (fill-strings n w))))
(def b2 (live-blocks))
(def r-cv (in-unit (fn [] (local-vectors n))))
(def b3 (live-blocks))
(def r-v (in-unit (fn [] (fill-vectors n w))))
(def b4 (live-blocks))
(println "control-strings" (- b1 b0) "store-strings" (- b2 b1) "store-minus-control" (- (- b2 b1) (- b1 b0)))
(println "control-vectors" (- b3 b2) "store-vectors" (- b4 b3) "store-minus-control" (- (- b4 b3) (- b3 b2)))
(println "last-slots" (= (aget r-s 0) (s-of (- n w))) (= (aget r-v (dec w)) (v-of (dec n))))
(def ret (in-unit (fn [] (let [c (object-array 1)] (aset c 0 (v-of 7)) (let [v (aget c 0)] (aset c 0 nil) v)))))
(defn churn [k] (loop [i 0 x nil] (if (< i k) (recur (inc i) (v-of (+ 1000000 i))) x)))
(churn 2000)
(println "unit-answer-superseded" (= ret (v-of 7)))
