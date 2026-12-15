;; vs-test-timeout: 300
;; gaps: TS-U5.4
(ns u5-legality-test
  "Unit 5, when fusion is legal and what it must never change (docs/type-system/U5-fused-pipelines.md §2.5, PLAN.md §5
   \"When fusion is legal is read from the types\"). Fusion is read from effect rows: a chunked context (a lazy chain,
   a `sequence`) fuses only when no observer can tell how far ahead its stages ran, an element context (`transduce`,
   `into` with a transducer, a reduced `eduction`) applies its stages one element at a time already. NEGATIVE: an
   impure stage under a chunked context keeps Clojure's 32-wide chunk order; a threaded chain with an impure stage is
   not turned into a `sequence`; a lazy seq that escapes stays lazy. And every fused pipeline answers what its
   `no-fuse` twin answers. Every expected value is JVM Clojure 1.12's. Red today in part: the `->>` hook groups steps by
   head name, not by effect (macros.vs transducify-thread / is-transducible?), and nothing reads effect rows yet."
  (:require [clojure.test :refer [deftest is testing]]))

;; the sites sit in top-level defns: the walk enters a defn's body, never a deftest's or an is's
(defn- l-chunked-order [v]
  (let [log (atom [])]
    (reduce (fn [a x] (swap! log conj [:f x]) a) 0 (map (fn [x] (swap! log conj [:m x]) x) v))
    @log))
(defn- l-element-order [v]
  (let [log (atom [])]
    (transduce (map (fn [x] (swap! log conj [:m x]) x)) (completing (fn [a x] (swap! log conj [:f x]) a)) 0 v)
    @log))
(defn- l-thread-first []
  (let [c (atom 0)]
    (first (->> (range 1 100) (map (fn [x] (swap! c inc) x)) (filter odd?)))
    @c))
(defn- l-escape [v] (map inc v))                                          ;; returned: the caller holds it
(defn- l-escape-twice [v] (let [s (map inc v)] [s (reduce + 0 s)]))       ;; bound, then read twice
(defn- l-escape-count [v] (let [c (atom 0) s (map (fn [x] (swap! c inc) x) v)] (first s) @c))
(defn- l-infinite [] (take 3 (l-escape (range))))

(deftest an-impure-stage-keeps-the-chunked-order
  (let [tag (fn [k xs] (mapv (fn [x] [k x]) xs))
        want (vec (concat (tag :m (range 32)) (tag :f (range 32)) (tag :m (range 32 40)) (tag :f (range 32 40))))]
    (is (= want (l-chunked-order (vec (range 40)))))))

(deftest an-element-context-interleaves
  (is (= [[:m 0] [:f 0] [:m 1] [:f 1] [:m 2] [:f 2]] (l-element-order [0 1 2]))))

(deftest a-threaded-chain-with-an-impure-stage-realizes-a-chunk
  ;; (range 1 100) is chunked: map realizes a 32-item chunk before filter sees its first element
  (is (= 32 (l-thread-first))))

(deftest an-escaping-lazy-seq-stays-lazy
  (let [s (l-escape [1 2 3])]
    (is (not (realized? s)))
    (is (= '(2 3 4) s)))
  (is (= '(1 2 3) (l-infinite)))
  (let [[s r] (l-escape-twice [1 2 3])]
    (is (= '(2 3 4) s))
    (is (= 9 r)))
  (is (= 32 (l-escape-count (vec (range 100))))))

;; ── fused answers equal the unfused ones, shape by shape
(defn- count-ish [x] (if (coll? x) (count x) 1))   ;; a pure defn of this unit: its row comes from its own summary
(defn- f01 [c] (into [] (comp (map inc) (filter even?) (take 7)) c))
(defn- u01 [c] (no-fuse (into [] (comp (map inc) (filter even?) (take 7)) c)))
(defn- f02 [c] (reduce + 0 (remove odd? (keep #(when (number? %) (* 3 %)) c))))
(defn- u02 [c] (no-fuse (reduce + 0 (remove odd? (keep #(when (number? %) (* 3 %)) c)))))
(defn- f03 [c] (transduce (comp (mapcat (fn [x] [x x])) (take-nth 3)) conj [] c))
(defn- u03 [c] (no-fuse (transduce (comp (mapcat (fn [x] [x x])) (take-nth 3)) conj [] c)))
(defn- f04 [c] (->> c (map-indexed vector) (filter #(even? (first %))) (map second) (into [])))
(defn- u04 [c] (no-fuse (->> c (map-indexed vector) (filter #(even? (first %))) (map second) (into []))))
(defn- f05 [c] (reduce (fn [a x] (conj a x)) (map identity c)))
(defn- u05 [c] (no-fuse (reduce (fn [a x] (conj a x)) (map identity c))))
(defn- f06 [c] (count (filter some? (map identity c))))
(defn- u06 [c] (no-fuse (count (filter some? (map identity c)))))
(defn- f07 [c] (first (filter some? (map identity c))))
(defn- u07 [c] (no-fuse (first (filter some? (map identity c)))))
(defn- f08 [c] (some #(when (= % 2) :two) (map identity c)))
(defn- u08 [c] (no-fuse (some #(when (= % 2) :two) (map identity c))))
(defn- f09 [c] (into #{} (map str) c))
(defn- u09 [c] (no-fuse (into #{} (map str) c)))
(defn- f10 [c] (reduce + 0 (eduction (map hash) (filter odd?) c)))
(defn- u10 [c] (no-fuse (reduce + 0 (eduction (map hash) (filter odd?) c))))
(defn- f11 [c] (reduce + 0 (sequence (comp (map hash) (filter even?)) c)))
(defn- u11 [c] (no-fuse (reduce + 0 (sequence (comp (map hash) (filter even?)) c))))
(defn- f12 [c] (into [0] (comp (map str) (take-while #(not= % "x"))) c))
(defn- u12 [c] (no-fuse (into [0] (comp (map str) (take-while #(not= % "x"))) c)))
(defn- f13 [c] (transduce (map count-ish) + c))
(defn- u13 [c] (no-fuse (transduce (map count-ish) + c)))
(defn- f14 [c] (mapv str (filterv some? c)))
(defn- u14 [c] (no-fuse (mapv str (filterv some? c))))
(defn- f15 [c] (count (into [] (map identity) c)))
(defn- u15 [c] (no-fuse (count (into [] (map identity) c))))
(defn- f16 [c] (reduce (fn [a x] (if (= x 2) (reduced [:stop a]) (conj a x))) [] (map identity c)))
(defn- u16 [c] (no-fuse (reduce (fn [a x] (if (= x 2) (reduced [:stop a]) (conj a x))) [] (map identity c))))

(deftest fused-answers-equal-the-unfused
  (let [inputs [[] [42] (vec (range 100)) (range 100) '(1 2 3) {:a 1 :b 2 :c 3} "abc"]
        pairs [["f01" f01 u01] ["f02" f02 u02] ["f03" f03 u03] ["f04" f04 u04] ["f05" f05 u05] ["f06" f06 u06]
               ["f07" f07 u07] ["f08" f08 u08] ["f09" f09 u09] ["f10" f10 u10] ["f11" f11 u11] ["f12" f12 u12]
               ["f13" f13 u13] ["f14" f14 u14] ["f15" f15 u15] ["f16" f16 u16]]
        run (fn [g c] (try (g c) (catch Exception e [:threw (class e)])))]
    (doseq [[nm f u] pairs c inputs]
      (testing (str nm " over " (pr-str (if (map? c) c (take 3 c))))
        (is (= (run u c) (run f c)))))))
