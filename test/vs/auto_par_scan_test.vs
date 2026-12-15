;; auto_par_scan_test.vs — C9 (U4): the automatic reduce site. The analyzer reads a written reduction, proves it
;; splittable (a known combiner, pure stages by F1's inference, no early exit) and emits vs.core/prog-h-c9-site, which
;; splits at RUN TIME from the source's count and the core count. Operator, 2026-11-22: "programs never ask to be
;; parallelized. That's why it's "auto-par-fuse". It's auto." — so nothing below carries a hint.
;;
;; Every answer is compared with the SERIAL oracle, the same form under no-fuse (the walk never reads inside it). The
;; dispatch counters are read per site: under `vs run --workers 4` (four cores) a proven site over a source of
;; 1,000 elements or more takes the engine (spawned > 0); on one thread (`vs test`, available-processors 1) the split
;; is one slice and the site runs as written (spawned 0) — the same program, the run time decides. A site the walk
;; refuses (a side-effecting step) dispatches nothing on any core count.
(ns auto-par-scan-test
  (:require [clojure.test :refer [deftest is testing]]))

(def cores (vs.core/prog--available-processors--0))

;; [answer spawned] of a thunk, the counters reset before it
(defn run-counted [thunk]
  (js/kr.par_reset)
  (let [r (thunk)]
    [r (js/kr.par_spawned)]))

;; the site dispatched exactly when there is more than one core
(defn split-as-cores? [spawned]
  (if (> cores 1) (pos? spawned) (= 0 spawned)))

(def v (vec (map (fn [i] (- (* 7 i) 3000)) (range 100000))))
(def small (vec (map (fn [i] (mod i 37)) (range 1000))))

(deftest computed-vector-sum-splits
  (testing "(reduce + 0 v) over a COMPUTED 100,000-element vector: the serial value, split by the run time"
    (let [[r n] (run-counted #(reduce + 0 v))]
      (is (= (no-fuse (reduce + 0 v)) r))
      (is (split-as-cores? n))))
  (testing "the two-argument reduce and a pure map stage take the same site"
    (let [[r n] (run-counted #(reduce + (map inc v)))]
      (is (= (no-fuse (reduce + (map inc v))) r))
      (is (split-as-cores? n)))
    (let [[r n] (run-counted #(->> v (filter odd?) (map (fn [x] (* 2 x))) (reduce + 0)))]
      (is (= (no-fuse (reduce + 0 (map (fn [x] (* 2 x)) (filter odd? v)))) r))
      (is (split-as-cores? n)))))

(deftest side-effects-do-not-dispatch
  (testing "a step that swaps an atom is no combiner: the reduce runs as written, every effect in order"
    (let [hits (atom 0)
          [r n] (run-counted #(reduce (fn [a x] (swap! hits inc) (+ a x)) 0 v))]
      (is (= (no-fuse (reduce + 0 v)) r))
      (is (= 100000 @hits))
      (is (= 0 n))))
  (testing "a stage that may print is not pure: no dispatch"
    (let [[r n] (run-counted #(reduce + 0 (map (fn [x] (when (> x 1000000) (println x)) x) v)))]
      (is (= (no-fuse (reduce + 0 v)) r))
      (is (= 0 n))))
  (testing "an early exit (take-while) stays sequential: its source is the reduce's whole source"
    (let [[r n] (run-counted #(reduce + 0 (take-while neg? v)))]
      (is (= (no-fuse (reduce + 0 (take-while neg? v))) r))
      (is (= 0 n)))))

(def big (assoc (vec (repeat 1000 0)) 500 9223372036854775807 501 1))
(def transient-big (assoc (vec (repeat 1000 0)) 10 -10 600 9223372036854775800 900 10))
(def doubles (vec (map (fn [i] (/ (double i) 3.0)) (range 1000))))

(defn caught [thunk] (try (thunk) (catch :default e (str "threw " (ex-message e)))))

(deftest overflow-answers-as-serial
  ;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, §2.4a; John's ruling, 2026-12-11): a long sum past the range wraps, the wasm
  ;; instruction's answer (a wrapped sum is the same under any grouping); a program compiled with --long-overflow throw
  ;; throws "long overflow". Before: "threw integer overflow" in every program
  (testing "an overflowing sum answers exactly as the serial reduce: wrapped, or Clojure's exception under :throw"
    (is (= (caught #(no-fuse (reduce + 0 big))) (caught #(reduce + 0 big))))
    (is (= (if (= :throw (vs.core/long-overflow-mode)) "threw long overflow" -9223372036854775808)
           (caught #(reduce + 0 big)))))
  (testing "a sum whose regrouping would overflow in a slice answers the serial value (the slice deopts, the site
  reruns)"
    (is (= (no-fuse (reduce + 0 transient-big)) (reduce + 0 transient-big))))
  (testing "Doubles rerun the written form: the serial rounding is the answer"
    (is (= (no-fuse (reduce + 0 doubles)) (reduce + 0 doubles)))
    (is (= (no-fuse (reduce + 0.5 small)) (reduce + 0.5 small))))
  (testing "* over Longs: in range the engine's, past the bound the serial exception"
    (let [ones (vec (map (fn [i] (if (odd? i) -1 1)) (range 1000)))]
      (is (= (no-fuse (reduce * 1 ones)) (reduce * 1 ones))))
    (let [twos (vec (repeat 1000 2))]
      (is (= (caught #(no-fuse (reduce * 1 twos))) (caught #(reduce * 1 twos)))))))

;; one family's case: the answer equals the serial oracle's (compared as printed: order and type kept), and the site
;; dispatched as the core count says
(defn check [label oracle [r n]]
  (testing label
    (is (= (pr-str oracle) (pr-str r)))
    (is (split-as-cores? n))))

(def colls (vec (map (fn [i] (vec (range i (+ i 3)))) (range 300))))
(def maps (vec (map (fn [i] {(mod i 7) i (keyword (str "k" (mod i 5))) 1}) (range 1000))))

(deftest combiner-families
  (check "min" (no-fuse (reduce min 5000 small)) (run-counted #(reduce min 5000 small)))
  (check "max" (no-fuse (reduce max small)) (run-counted #(reduce max small)))
  (check "bit-and" (no-fuse (reduce bit-and -1 (map inc small))) (run-counted #(reduce bit-and -1 (map inc small))))
  (check "bit-or" (no-fuse (reduce bit-or 0 small)) (run-counted #(reduce bit-or 0 small)))
  (check "bit-xor" (no-fuse (reduce bit-xor 0 v)) (run-counted #(reduce bit-xor 0 v)))
  (check "conj into a set" (no-fuse (reduce conj #{} small)) (run-counted #(reduce conj #{} small)))
  (check "conj into a vector, order kept" (no-fuse (reduce conj [] (map inc small))) (run-counted #(reduce conj [] (map inc small))))
  (check "into [], order kept" (no-fuse (reduce into [] colls)) (run-counted #(reduce into [] colls)))
  (check "concat, order kept" (no-fuse (vec (reduce concat [] colls))) (run-counted #(vec (reduce concat [] colls))))
  (check "merge-with +" (no-fuse (reduce (partial merge-with +) {} maps)) (run-counted #(reduce (partial merge-with +) {} maps)))
  (check "merge-with max, as a fn literal" (no-fuse (reduce #(merge-with max %1 %2) {} maps)) (run-counted (fn [] (reduce #(merge-with max %1 %2) {} maps))))
  (check "count" (no-fuse (count (filter odd? v))) (run-counted #(count (filter odd? v))))
  (check "frequencies" (no-fuse (frequencies (map (fn [x] (mod x 11)) small))) (run-counted #(frequencies (map (fn [x] (mod x 11)) small))))
  (check "group-by" (no-fuse (group-by (fn [x] (mod x 5)) small)) (run-counted #(group-by (fn [x] (mod x 5)) small))))
