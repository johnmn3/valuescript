;; vs-test-timeout: 600
;; gaps: TS-U8.7 TS-U8.8
(ns retire-by-u5-test
  "Unit 8 of docs/type-system/PLAN.md (spec docs/type-system/U8-retire-shape-passes.md): the shape passes that unit 5
   (fused pipelines) subsumes, each run with its pass gone or switched off. TS-U8.7 the sources read by a cursor (THE
   LINE SOURCE, THE COUNTED RANGE, THE SEQ CURSOR and its fold, THE TEXT CURSOR); TS-U8.8 the fusions (F1 THE FUSED
   FOLD, THE FUSED REDUCE-MAP, zh-sp THE LAZY SPINE, ZH's reduce site, F6 LIN, and the implicit ->> rewrite).
   Each deftest first asserts its pass is gone from its file, or that VS_SHAPE_OFF names its key (spec §2.1). It then
   runs its pins' key cases and asserts Clojure's answer and no more allocations than the pin's bound, or than the
   pass's rewrite written by hand (the twin: the loop the pass emits, spelled out). The NEGATIVE cases are what a
   fusion must keep: a with-redefs'd step reached, early termination, a lazy seq that escapes staying lazy, an init
   never written, an effectful step's order.
   Red today: every pass is in the tree and nothing reads VS_SHAPE_OFF, so the first assertion of each deftest fails.
   With the switch read but unit 5 not landed, the allocation comparisons fail."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]))

(def analyzer-src (slurp "src/vs/analyzer.vs"))
(def macros-src (slurp "src/vs/macros.vs"))
(defn- shape-off [] (set (str/split (or (System/getenv "VS_SHAPE_OFF") "") #",")))
(defn- off?
  "true when `marker` is gone from `src`, or VS_SHAPE_OFF names the pass's key `k` (spec §2.1)"
  [src marker k]
  (or (not (str/includes? src marker)) (contains? (shape-off) k)))
(defn- allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + 0 (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn- no-worse
  "[answer allocations twin-answer twin-allocations] of (g) and of (twin)"
  [g twin]
  (let [[r a] (allocs g) [rt at] (allocs twin)] [r a rt at]))

;; ── TS-U8.7 the sources ─────────────────────────────────────────────────────────────────────────────────────────────
(def lines-text (apply str (map (fn [i] (str "line " i "\n")) (range 1000))))
;; d2_line_source_test.vs:80-87: a reduce over (line-seq *in*) allocates the line and its loop, under 400 a line
(defn read-lines [] (with-in-str lines-text (reduce (fn [k l] (inc k)) 0 (line-seq *in*))))
;; THE COUNTED RANGE (analyzer.vs 5828-): a doseq over (range n) is a counter; the twin is that counter
(defn rng-sum [n] (let [a (long-array 1)] (doseq [i (range n)] (aset a 0 (+ (aget a 0) i))) (aget a 0)))
(defn rng-sum-twin [n] (let [a (long-array 1)] (loop [i 0] (when (< i n) (aset a 0 (+ (aget a 0) i)) (recur (inc i)))) (aget a 0)))
;; THE SEQ CURSOR'S FOLD (seq_fold_test.vs:9): the hand walk over a seq is the reduce
(defn seq-sum [x] (loop [s (seq x) a 0] (if s (recur (next s) (+ a (first s))) a)))
(defn seq-sum-twin [x] (reduce + 0 x))
;; THE TEXT CURSOR (analyzer.vs 13643-): a loop reading (.charAt S I) of a held string; the twin reads the char code
(defn count-a [s] (loop [i 0 k 0] (if (< i (count s)) (recur (inc i) (if (= (.charAt s i) \a) (inc k) k)) k)))
(defn count-a-twin [s] (loop [i 0 k 0] (if (< i (count s)) (recur (inc i) (if (= (.charCodeAt s i) 97) (inc k) k)) k)))

(deftest ts-u8-7-the-source-passes-are-off
  (is (off? analyzer-src "(defn line-src-form " "ls") "THE LINE SOURCE (analyzer.vs line-src-form)")
  (is (off? analyzer-src "(defn rng-doseq-form " "rng") "THE COUNTED RANGE (analyzer.vs rng-doseq-form)")
  (is (off? analyzer-src "(defn sc-loop-site " "sc") "THE SEQ CURSOR and its fold (analyzer.vs sc-loop-site, sc-fold-site)")
  (is (off? analyzer-src "(defn tc-loop-site " "tc") "THE TEXT CURSOR (analyzer.vs tc-loop-site)"))

(deftest ts-u8-7-a-source-is-read-by-its-cursor
  (is (off? analyzer-src "(defn line-src-form " "ls"))
  (is (off? analyzer-src "(defn rng-doseq-form " "rng"))
  (is (off? analyzer-src "(defn sc-loop-site " "sc"))
  (is (off? analyzer-src "(defn tc-loop-site " "tc"))
  (let [[r a] (allocs read-lines)]
    (is (= 1000 r))
    (is (< (quot a 1000) 400) (str "line-seq reduce, allocations a line " (quot a 1000))))
  (let [[r a rt at] (no-worse #(rng-sum 10000) #(rng-sum-twin 10000))]
    (is (= r rt 49995000)) (is (<= a at) (str "rng-sum " a " twin " at)))
  (let [v (vec (range 1000))
        [r a rt at] (no-worse #(seq-sum v) #(seq-sum-twin v))]
    (is (= r rt 499500)) (is (<= a at) (str "seq-sum " a " twin " at)))
  (let [s (apply str (repeat 1000 "abca"))
        [r a rt at] (no-worse #(count-a s) #(count-a-twin s))]
    (is (= r rt 2000)) (is (<= a at) (str "count-a " a " twin " at))))

;; ── TS-U8.8 the fusions ─────────────────────────────────────────────────────────────────────────────────────────────
;; F1 (fold_fusion_test.vs) and the ->> hook: a pipeline into a scalar sink; the twin is F1's one loop
(defn pipe-sum [n] (reduce + 0 (filter even? (map inc (range n)))))
(defn pipe-sum-arrow [n] (->> (range n) (map inc) (filter even?) (reduce + 0)))
(defn pipe-sum-twin [n] (loop [i 0 acc 0] (if (< i n) (let [y (inc i)] (recur (inc i) (if (even? y) (+ acc y) acc))) acc)))
;; THE FUSED REDUCE-MAP (reduce_map_fused_test.vs:7)
(defn sum-inc [acc v] (reduce + acc (map inc v)))
(defn sum-inc-twin [acc v] (reduce (fn [a x] (+ a (inc x))) acc v))
;; zh-sp (zh_bare_source_test.vs:26's count over a pipeline): the count sink, the twin a counting walk
(defn count-pipe [v] (count (filter even? (map inc v))))
(defn count-pipe-twin [v] (reduce (fn [k x] (if (even? (inc x)) (inc k) k)) 0 v))
;; ZH's reduce site (analyzer.vs 12318-): an empty-literal seed with a linear step is its transient twin
(defn into-map [n] (reduce (fn [m i] (assoc m (mod i 97) i)) {} (range n)))
(defn into-map-twin [n] (persistent! (reduce (fn [m i] (assoc! m (mod i 97) i)) (transient {}) (range n))))
;; F6 LIN (linear_accumulator_test.vs): a reduce-kv whose fn literal threads its map linearly through get
(defn kv-totals [src] (reduce-kv (fn [m k v] (assoc m (mod k 13) (+ (get m (mod k 13) 0) v))) {} src))
(defn kv-totals-twin [src] (persistent! (reduce-kv (fn [m k v] (assoc! m (mod k 13) (+ (get m (mod k 13) 0) v))) (transient {}) src)))
;; NEGATIVE (zh_with_redefs_test.vs:6-9, :36-40): a named step redefined after the site was compiled is the one called
(defn add-kv [m [k v]] (assoc m k (+ (get m k 0) v)))
(defn sum-pairs [pairs] (reduce add-kv {} pairs))

(deftest ts-u8-8-the-fusion-passes-are-off
  (is (off? analyzer-src "(defn f1-walk-top " "f1") "F1 THE FUSED FOLD (analyzer.vs f1-walk-top)")
  (is (off? analyzer-src "(defn rm-site " "rm") "THE FUSED REDUCE-MAP (analyzer.vs rm-site)")
  (is (off? analyzer-src "(defn zh-sp-site " "zh-sp") "THE LAZY SPINE (analyzer.vs zh-sp-site)")
  (is (off? analyzer-src "(defn zh-site " "zh-reduce") "ZH's reduce site (analyzer.vs zh-site)")
  (is (off? analyzer-src "(defn f6-lin-site " "f6-lin") "F6 LIN (analyzer.vs f6-lin-site)")
  (is (off? analyzer-src "(vs.macros/auto-walk-form f1 true)" "arrow") "the ->> rewrite (analyzer.vs auto-walk-analyze)"))

(deftest ts-u8-8-a-pipeline-is-one-loop
  (is (off? analyzer-src "(defn f1-walk-top " "f1"))
  (is (off? analyzer-src "(vs.macros/auto-walk-form f1 true)" "arrow"))
  (let [[r a rt at] (no-worse #(pipe-sum 10000) #(pipe-sum-twin 10000))]
    (is (= r rt 25005000)) (is (<= a at) (str "pipe-sum " a " twin " at)))
  (let [[r a rt at] (no-worse #(pipe-sum-arrow 10000) #(pipe-sum-twin 10000))]
    (is (= r rt 25005000)) (is (<= a at) (str "pipe-sum-arrow " a " twin " at))))

(deftest ts-u8-8-a-reduce-over-a-mapped-vector-is-one-walk
  (is (off? analyzer-src "(defn rm-site " "rm"))
  (is (off? analyzer-src "(defn zh-sp-site " "zh-sp"))
  (let [v (vec (range 10000))
        [r a rt at] (no-worse #(sum-inc 0 v) #(sum-inc-twin 0 v))]
    (is (= r rt 50005000)) (is (<= a at) (str "sum-inc " a " twin " at)))
  (let [v (vec (range 3000))
        [r a rt at] (no-worse #(count-pipe v) #(count-pipe-twin v))]
    (is (= r rt 1500)) (is (<= a at) (str "count-pipe " a " twin " at))))

(deftest ts-u8-8-an-owned-sink-is-written-in-place
  (is (off? analyzer-src "(defn zh-site " "zh-reduce"))
  (is (off? analyzer-src "(defn f6-lin-site " "f6-lin"))
  (let [[r a rt at] (no-worse #(into-map 10000) #(into-map-twin 10000))]
    (is (= r rt)) (is (= 97 (count r))) (is (<= a at) (str "into-map " a " twin " at)))
  (let [src (zipmap (range 1000) (range 1000))
        [r a rt at] (no-worse #(kv-totals src) #(kv-totals-twin src))]
    (is (= r rt)) (is (= 499500 (reduce + (vals r)))) (is (<= a at) (str "kv-totals " a " twin " at))))

(deftest ts-u8-8-what-a-fusion-must-keep
  (is (off? analyzer-src "(defn f1-walk-top " "f1"))
  (is (off? analyzer-src "(defn zh-site " "zh-reduce"))
  (testing "a named step redefined after the site was compiled is the one called"
    (is (= {:a 3 :b 5} (sum-pairs [[:a 1] [:b 5] [:a 2]])))
    (is (= {} (with-redefs [add-kv (fn [m _] m)] (sum-pairs [[:a 1] [:b 5] [:a 2]]))))
    (is (= {:a 3 :b 5} (sum-pairs [[:a 1] [:b 5] [:a 2]]))))
  (testing "early termination"
    (is (= 15 (reduce (fn [a x] (if (> x 5) (reduced a) (+ a x))) 0 (map inc (range 100)))))
    (is (= 6 (transduce (comp (map inc) (take 3)) + 0 (range)))))
  (testing "a lazy seq that escapes stays lazy"
    (is (= [1 2 3] (let [s (map inc (range))] (vec (take 3 s))))))
  (testing "the init is the caller's, never written; an unwritten init is the very object (linear_accumulator_test.vs:66-83)"
    (let [m {:a 1} r (reduce (fn [a x] (assoc a x x)) m [:b :c])]
      (is (= {:a 1} m))
      (is (= {:a 1 :b :b :c :c} r)))
    (let [m {:a 1}]
      (is (identical? m (reduce (fn [a x] (if (neg? x) (assoc a x x) a)) m [1 2 3])))))
  (testing "the init's metadata rides the answer (linear_accumulator_test.vs:63)"
    (is (= {:tag 1} (meta (reduce-kv (fn [m k v] (assoc m k v)) (with-meta {} {:tag 1}) {:x 1 :y 2}))))))

;; NEGATIVE: the user-facing auto>> / auto-ns macros keep their walk (macros.vs auto-walk-form, expand-auto-ns); only the
;; analyzer's implicit call of it retires. The macro is not called here: test/vs/core-census/auto_macros_test.vs:8-9 records
;; that `auto>>` does not resolve in a user namespace on the committed builder, and an unresolved macro would stop this
;; whole file compiling. Its answers are that file's pins.
(deftest ts-u8-8-the-auto-macros-stay
  (is (str/includes? macros-src "(defn auto-walk-form "))
  (is (str/includes? macros-src "(defn expand-auto-ns ")))
