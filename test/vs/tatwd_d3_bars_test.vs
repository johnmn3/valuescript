;; tatwd_d3_bars_test.vs — lane D3 (2026-11-23): the bars TATWD U2 / U3 left open, pinned as allocation and retention
;; counts (deterministic on any box; the wall-clock ratios are the bench's, bench/runs-2026-11-23/d3/):
;; - the stage runner (core.vs prog-h-hof-xfstep) walks its stages by self-calls: a loop carrying an offset local minted
;;   its carry scope's 128-B keep block on every entry, once an element (MEASURED on CP17: 1,000,017 class-5 blocks for a
;;   held-xf transduce at 10^6);
;; - F1 (analyzer.vs f1-view-site, f1-into-form) fuses (reduce F INIT (eduction XF… X)), (reduce F INIT (sequence XF X))
;;   and (into [] XF X) as it fuses transduce: U3's `sequence` <= 1.1x `transduce` and `into-xf` <= 1.3x `filterv-mapv`;
;; - K7: `transduce` keeps < 4 B an element once the box memo is full (MEASURED on CP17, one row a fresh process at 10^6:
;;   2.12 B — the 106 B of U2.1-RESULT was the lap's flow across rows, not retention).
;; Every answer is JVM Clojure 1.12's.
(ns tatwd-d3-bars-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- c5-allocs [f]
  (m/lap!)
  (let [r (f) lap (m/lap!)] [r (nth lap 5)]))
(defn- alloc-bytes [f]
  (m/lap!)
  (let [r (f) [a _] (m/lap-bytes (m/lap!))] [r a]))

(deftest the-stage-runner-mints-no-block-an-element
  (let [xf (comp (filter even?) (map inc))
        [r c5] (c5-allocs (fn [] (transduce xf + 0 (range 10000))))]
    (is (= 25000000 r))
    ;; before: 10,000 (one keep block an element); the run's own records and the reduce's frames stay
    (is (< c5 100)))
  (let [xf (map inc)
        [r c5] (c5-allocs (fn [] (transduce xf conj [] [1 2 3])))]
    (is (= [2 3 4] r))
    (is (< c5 100)))
  (testing "every stage kind still steps as before"
    (is (= [2 4] (transduce (comp (map inc) (filter even?) (take 2)) conj [] (range 10))))
    (is (= [[0 1] [2 3] [4]] (into [] (partition-all 2) (range 5))))
    (is (= [1 2 3] (sequence (comp (remove nil?) (keep identity) (dedupe)) [1 nil 2 2 3])))
    (is (= [[0 :a] [1 :b]] (into [] (map-indexed vector) [:a :b])))
    (is (= [1 :s 2] (into [] (interpose :s) [1 2])))
    (is (= [3 4] (into [] (drop-while #(< % 3)) [1 2 3 4])))))

;; the sites sit in top-level defns: F1 walks a defn's body, never a deftest's or an is's (canonical_form_test.vs's note)
(defn- r-transduce [n] (transduce (comp (filter even?) (map inc)) + 0 (range n)))
(defn- r-eduction [n] (reduce + 0 (eduction (filter even?) (map inc) (range n))))
(defn- r-sequence [n] (reduce + 0 (sequence (comp (filter even?) (map inc)) (range n))))
(defn- r-into-xf [n] (into [] (comp (filter even?) (map inc)) (range n)))
(defn- r-filterv-mapv [n] (mapv inc (filterv even? (range n))))
(defn- r-into-spelled [n] (persistent! (transduce (comp (filter even?) (map inc)) conj! (transient []) (range n))))
(defn- g-educ-odd [] (reduce + 0 (eduction (filter odd?) [1 2 3 4 5])))
(defn- g-educ-early [] (reduce (fn [a x] (if (> x 40) (reduced a) (+ a x))) 0 (eduction (map inc) (range 100))))
(defn- g-seq-early [] (reduce (fn [a x] (if (> x 40) (reduced a) (+ a x))) 0 (sequence (map inc) (range 100))))
(defn- g-seq-vec [] (reduce conj [] (sequence (comp (map inc) (filter even?)) [1 2 3 4])))
(defn- g-educ-many [] (reduce + 0 (eduction (map inc) (remove odd?) (keep identity) (map (fn [x] x)) [1 2 3 4])))
(defn- g-seq-empty [] (reduce + 0 (sequence (map inc) [])))
(defn- g-educ-lazy-src [] (reduce + 0 (eduction (comp (map inc) (filter even?)) (take 5 (iterate inc 0)))))
(defn- g-educ-2arity-f [] (reduce (fn [a x] (+ a x)) 0 (eduction (map identity) [1 2])))
(defn- g-educ-order []
  (let [log (atom [])]
    (reduce (fn [a x] (swap! log conj [:f x]) a) 0 (eduction (map (fn [x] (swap! log conj [:m x]) x)) [1 2 3]))
    @log))
(defn- g-seq-order []
  (let [log (atom [])]
    (reduce (fn [a x] (swap! log conj [:f x]) a) 0 (sequence (map (fn [x] (swap! log conj [:m x]) x)) [1 2 3]))
    @log))
(defn- g-into [] (into [] (map inc) [1 2 3]))
(defn- g-into-empty [] (into [] (filter odd?) [2 4]))
(defn- g-into-take [] (into [] (comp (map inc) (take 2)) [0 1 2 3]))
(defn- g-into-meta [] (meta (into [] (map inc) [1])))
(defn- g-into-target-meta [] (meta (into ^{:a 1} [] (map inc) [1])))
(defn- g-into-nonempty [] (into [0] (map inc) [0 1]))
(defn- g-into-map [] (into {} (map identity) [[:a 1]]))

(deftest a-reduced-view-is-the-fused-fold
  (let [n 20000
        [t ta] (alloc-bytes (fn [] (r-transduce n)))
        [e ea] (alloc-bytes (fn [] (r-eduction n)))
        [s sa] (alloc-bytes (fn [] (r-sequence n)))]
    (is (= 100000000 t e s))
    ;; before: eduction 225 B and sequence 299 B an element against transduce's 49-70 (CP17, 10^5)
    (is (< ea (+ (* 11 (quot ta 10)) 65536)))
    (is (< sa (+ (* 11 (quot ta 10)) 65536))))
  (testing "the answers of the reduce arm: an early exit, a vector, many steps, an empty and a lazy source"
    (is (= 9 (g-educ-odd)))
    (is (= 820 (g-educ-early)))
    (is (= 820 (g-seq-early)))
    (is (= [2 4] (g-seq-vec)))
    (is (= 6 (g-educ-many)))
    (is (= 0 (g-seq-empty)))
    (is (= 6 (g-educ-lazy-src))))
  (testing "an eduction reduces as transduce: one element at a time, F's completion never called"
    (is (= [[:m 1] [:f 1] [:m 2] [:f 2] [:m 3] [:f 3]] (g-educ-order)))
    (is (= 3 (g-educ-2arity-f))))
  (testing "a sequence whose step is impure keeps the view's chunk order (the purity gate refuses the fold)"
    (is (= [[:m 1] [:m 2] [:m 3] [:f 1] [:f 2] [:f 3]] (g-seq-order)))))

;; each number past 4,095 is boxed ONCE, into the wide table (docs/maintenance.md), and the first of the three folds paid for
;; all three: MEASURED (2026-12-25, pair 7e9b17a4afec7c58) into-xf 1,419,664 B when it runs first, spelled out 1,058,784 B
;; after it. So the numbers are boxed before the first is measured
(deftest into-a-vector-is-the-fused-fold
  (let [n 20000
        _ (r-filterv-mapv n)
        [v va] (alloc-bytes (fn [] (r-into-xf n)))
        [w wa] (alloc-bytes (fn [] (r-filterv-mapv n)))
        [u ua] (alloc-bytes (fn [] (r-into-spelled n)))]
    (is (= w v u))
    (is (vector? v))
    (is (= 10000 (count v)))
    ;; into is Clojure's into/3 spelled out, and F1 fuses that spelling: the same allocation, within 10 % (before: the
    ;; stage runner and a conj! call an output — into-xf at 2.9-3.6x filterv-mapv's time, CP17 10^6)
    (is (< va (+ (* 11 (quot ua 10)) 65536)))
    (is (< va (* 13 (quot wa 10)))))
  (testing "into/3's answers"
    (is (= [2 3 4] (g-into)))
    (is (= [] (g-into-empty)))
    (is (= [1 2] (g-into-take)))
    (is (nil? (g-into-meta)))
    (is (= {:a 1} (g-into-target-meta)))
    (is (= [0 1 2] (g-into-nonempty)))
    (is (= {:a 1} (g-into-map)))))

(deftest k7-transduce-keeps-under-4-bytes-an-element
  (let [live (fn [] (:live (m/classes)))
        settle (fn [] (dotimes [_ 4] (reduce + 0 (range 64))))
        kept (fn [n] (settle)
               (let [l0 (live) r (r-transduce n) _ (settle) l1 (live) bs (m/block-sizes)]
                 [r (loop [c 0 s 0] (if (< c 15) (recur (inc c) (+ s (* (- (nth l1 c) (nth l0 c)) (nth bs c)))) s))]))
        _ (kept 100000)
        [r k] (kept 300000)]
    (is (= 22500000000 r))
    ;; the box memo (65,536 entries) is full after the first run: what the second keeps is per element
    (is (< k (* 4 300000)))))

;; lane D3 unit 2 — THE PULL'S QUOTA (core.vs prog-h-xv-resume): a view's mapcat stage stops its inner reduce at the
;; chunk's quota and the next pull resumes it, so one output of an expanding step costs one chunk, not the expansion.
;; MEASURED before on CP17: 59,165,408 B for the first output below (its bar 1 MB). Every answer here is JVM Clojure 1.12.0's
;; (bench/runs-2026-11-23/d3/unit2/bars-jvm.txt); an unbounded inner input is not pinned — the JVM's step buffers a
;; whole inner expansion, so (take 5 (sequence (mapcat repeat) [1 2])) never returns there
(deftest a-view-mapcat-stops-at-the-quota
  (let [n 100000
        [r a] (alloc-bytes (fn [] (first (sequence (mapcat (fn [_] (range n))) [1 2 3]))))]
    (is (= 0 r))
    (is (< a (* 1024 1024))))
  (testing "the outputs, in order, through every pause"
    (is (= (concat (range 40) (range 40) (range 40)) (sequence (mapcat (fn [_] (range 40))) [1 2 3])))
    (is (= [0 0 1 0 1 2] (vec (sequence (mapcat range) [1 2 3]))))
    (is (= 300 (count (sequence (mapcat (fn [x] (repeat 100 x))) [1 2 3]))))
    (is (= [[0 1] [2 0] [1 2]] (vec (sequence (comp (mapcat (fn [_] (range 3))) (partition-all 2)) [1 2]))))
    (is (= [0 0 1 0 1 2 0 1 2 3] (vec (sequence (comp (mapcat range) (mapcat (fn [x] [x]))) [1 2 3 4]))))
    (is (= [0 1 2] (vec (sequence (comp (mapcat (fn [_] (range 100))) (take 3)) [1 2]))))
    (is (= 5870 (reduce + 0 (sequence (comp (mapcat (fn [x] (range x))) (map inc)) [100 0 40]))))
    (is (= 100 (nth (sequence (mapcat (fn [x] [x (* 10 x)])) (range 100)) 21)))))

;; lane D3 unit 2 — THE PICKED ARMS (program_runtime.vs f940 / afn_pick): a multi-arity fn value's arm for 0-3 args is
;; resolved once when the value is made. Every pick answers as before
(deftest a-multi-arity-value-picks-its-arm
  (let [f (fn ([] :zero) ([a] [:one a]) ([a b] [:two a b]) ([a b c] [:three a b c]) ([a b c d & more] [:many a d more]))
        g (fn ([a] [:one a]) ([a b & more] [:rest a b more]))
        h (fn ([a b] (+ a b)) ([a] a))]
    (is (= :zero (f)))
    (is (= [:one 1] (f 1)))
    (is (= [:two 1 2] (f 1 2)))
    (is (= [:three 1 2 3] (f 1 2 3)))
    (is (= [:many 1 4 '(5 6)] (f 1 2 3 4 5 6)))
    (is (= [:one 1] (g 1)))
    (is (= [:rest 1 2 nil] (g 1 2)))
    (is (= [:rest 1 2 '(3)] (g 1 2 3)))
    (is (= 5 (h 2 3)))
    (is (= 2 (h 2)))
    (is (= [1 3 5] (mapv h [1 3 5])))
    (is (= 9 (reduce h [2 3 4])))
    (is (thrown? Exception (g)))
    (is (thrown? Exception (h 1 2 3))))
  (let [h (fn ([a] a) ([a x] (+ a x)))
        [r a] (alloc-bytes (fn [] (loop [i 0 acc 0] (if (< i 10000) (recur (inc i) (h (bit-and i 63) 1)) acc))))]
    (is (= 16 r))
    (is (< a 65536))))

;; lane D3 unit 2 — THE MAP'S STEP (hamt.vs hm_cur_init / hm_cur_next, program_runtime.vs rt_map_reduce_kv): a hash map's
;; entries reduced a step at a time, in (seq m)'s order, with no key or value vector. MEASURED before on CP17 over 100,000
;; entries: reduce-kv 2,087 B and reduce over the entries 3,236 B an entry (bar 1,024; a MapEntry alone is 1,155 B, a
;; 2-slot kernel vector — its layout is the entries row's remaining gap)
(deftest a-map-reduces-a-step-at-a-time
  (let [n 20000
        mp (into {} (map (fn [i] [i i])) (range n))
        [s a] (alloc-bytes (fn [] (reduce-kv (fn [acc k v] (+ acc v)) 0 mp)))
        [s2 a2] (alloc-bytes (fn [] (reduce (fn [acc e] (+ acc (val e))) 0 mp)))]
    (is (= 199990000 s s2))
    (is (< a (* 1024 n)))
    (is (< a2 (* 1400 n))))
  (testing "the order is (seq m)'s, for every key kind; reduced ends the walk; reduce/2 seeds from the first entry"
    (let [m (zipmap (concat (range 5000 5040) [:a :b "s" "t" nil 1.5 \c 'sym])
                    (range 1000))]
      (is (= (vec (map key (seq m))) (reduce-kv (fn [acc k _] (conj acc k)) [] m)))
      (is (= (vec (seq m)) (reduce conj [] m)))
      (is (= (vec (seq m)) (reduce (fn [acc e] (conj (if (map-entry? acc) [acc] acc) e)) m)))
      (is (= (first (seq m)) (reduce (fn [acc e] (reduced acc)) m)))
      (is (= 3 (reduce-kv (fn [acc k v] (if (= acc 3) (reduced acc) (inc acc))) 0 m)))
      (is (every? map-entry? (reduce conj [] m))))
    (is (= [[1 :a] [2 :b]] (reduce-kv (fn [acc k v] (conj acc [k v])) [] (sorted-map 2 :b 1 :a))))
    (is (= [[:x 1]] (reduce conj [] (array-map :x 1))))
    (is (= 6 (reduce-kv (fn [acc k v] (+ acc v)) 0 {:a 1 :b 2 :c 3})))
    (is (= 0 (reduce-kv (fn [acc k v] (+ acc v)) 0 {})))))
