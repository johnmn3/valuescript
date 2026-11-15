(ns retire-oracle-rows-test
  (:require [clojure.test :refer [deftest is testing]]))

;; THE RECLAMATION ORACLE — WHAT NEEDS README §4's ROWS (vs/docs/reclaim/README.md §4, slice 2; oracle.md holds the
;; coverage table). These rows are the work's (core.vs family STATE over program-runtime and the kernel); a build
;; without them does not link this file:
;;   (js/kr.alloc_class_audit) — 32 numbers: the live blocks of size classes 0-14 by bitmap count (index 15 = 0), then
;;       the regions each class 0-15 owns. The size classes: 0:4 1:8 2:16 3:32 4:64 5:128 6:288 7:576 8:832 9:1088
;;       10:1600 11:2112 12:3200 13:4224 14:10240 B, 15 the coalescing class (alloc.vs class_to_block_size). An atom's
;;       NODE blocks — map / set roots and bitmap nodes, vector roots, tails and leaves — are 576 B and up: classes
;;       7-14 (a node bigger than 10,240 B is class 15's, counted by alloc_c15_audit).
;;   (js/kr.retire_collect old new) — the number of blocks the diff of old against new (no kept version) would release,
;;       NOTHING freed (retire_tree_collect, mode 1): 0 for every write since the atom-domain tally (2026-10-20) — a
;;       write's diff frees nothing; what it SUPERSEDES is the receipt's candidates (field 2 below), which a write's
;;       receipt reads without freeing (a new value named), and the tally frees when the last holder lets go.
;;   (js/kr.retire_epoch_current) · (js/kr.retire_epoch_inc) · (js/kr.retire_begin_read) · (js/kr.retire_end_read e) ·
;;   (js/kr.retire_readers e) · (js/kr.retire_min_safe_epoch) · (js/kr.retire_set_last_swept e) — the reader ring.
;; Beside them (rows at BASE): (js/kr.retire_diff_stats old new keep) the diff and its receipt
;; [emitted refused candidates inconclusive overflow released] — since the tally it frees nothing: every receipt reads
;; [0 0 candidates 0 0 0], against nil the whole tree's count (MEASURED, the Unit E builder); (js/kr.memory_pages). Rewritten 2026-10-21 (atom-domain Unit F, rule 13) against the
;; tally: the ring read in one expression (the run's flushes move the epoch), the counts from the receipt's candidates.

(defn vecof [n] (loop [v [] i 0] (if (< i n) (recur (conj v i) (inc i)) v)))
(defn tmap [n f] (persistent! (reduce (fn [t i] (assoc! t i (f i))) (transient {}) (range n))))
(defn table [n] (tmap n (fn [i] i)))
(defn churn! []
  (dotimes [i 40] (vecof (inc i)))
  (dotimes [i 32] (assoc (tmap (inc i) (fn [j] (- j))) 0 :y))
  0)
;; the reads: a value released and reused may throw when read — a failed check, never a stop of the file
(defn whole-vec? [v n]
  (try (if (= n (count v)) (loop [i 0] (if (< i n) (if (= i (nth v i)) (recur (inc i)) false) true)) false)
       (catch Exception e false)))
(defn table-with? [m n k x]
  (try (if (= n (count m))
         (loop [i 0] (if (< i n) (if (= (get m i :absent) (if (= i k) x i)) (recur (inc i)) false) true))
         false)
       (catch Exception e false)))

;; ── the epoch reader ring (retire.vs, the epoch-pinned-reader gate) ─────────────────────────────────────────────────────
;; The run's flushes move the epoch (tally.vs tl_flush_run: an advancing flush with no older reader pinned moves it two —
;; a unit's end, a sweep), and an `is` runs program code that may flush, so every sequence is read in ONE expression —
;; kernel rows and local bindings, nothing that flushes — and checked after. (The file asserted the program starts at
;; epoch 0 and read the ring between checks: MEASURED on the Unit E builder, the run's epoch was 16 at the first read.)
(deftest the-epoch-reader-ring
  (testing "the epoch is the run's: no reader pinned at it"
    (let [e0 (js/kr.retire_epoch_current)
          r0 (js/kr.retire_readers e0)]
      (is (>= e0 0))
      (is (= 0 r0))))
  (testing "a reader pinned before an increment is the min-safe epoch after it, until it leaves"
    (let [v (let [e0 (js/kr.retire_epoch_current)
                  p (js/kr.retire_begin_read)
                  rp (js/kr.retire_readers p)
                  i1 (js/kr.retire_epoch_inc)
                  c1 (js/kr.retire_epoch_current)
                  ms1 (js/kr.retire_min_safe_epoch)
                  end1 (js/kr.retire_end_read p)
                  rp2 (js/kr.retire_readers p)
                  ms2 (js/kr.retire_min_safe_epoch)]
              {:e0 e0 :p p :rp rp :i1 i1 :c1 c1 :ms1 ms1 :end1 end1 :rp2 rp2 :ms2 ms2})]
      (is (= (:e0 v) (:p v)))
      (is (= 1 (:rp v)))
      (is (= (inc (:e0 v)) (:i1 v) (:c1 v)))
      (is (= (:p v) (:ms1 v)))
      (is (= 1 (:end1 v)))
      (is (= 0 (:rp2 v)))
      (is (= (inc (:e0 v)) (:ms2 v)))))
  (testing "the lowest pinned epoch, until its readers leave; then the current one"
    (let [v (let [p1 (js/kr.retire_begin_read)
                  p1b (js/kr.retire_begin_read)
                  r1 (js/kr.retire_readers p1)
                  _ (js/kr.retire_epoch_inc)
                  _ (js/kr.retire_epoch_inc)
                  p3 (js/kr.retire_begin_read)
                  ms-a (js/kr.retire_min_safe_epoch)
                  _ (js/kr.retire_end_read p1)
                  ms-b (js/kr.retire_min_safe_epoch)
                  _ (js/kr.retire_end_read p1b)
                  ms-c (js/kr.retire_min_safe_epoch)
                  _ (js/kr.retire_end_read p3)
                  r3 (js/kr.retire_readers p3)
                  cur (js/kr.retire_epoch_current)
                  ms-d (js/kr.retire_min_safe_epoch)]
              {:p1 p1 :p1b p1b :r1 r1 :p3 p3 :ms-a ms-a :ms-b ms-b :ms-c ms-c :r3 r3 :cur cur :ms-d ms-d})]
      (is (= (:p1 v) (:p1b v)))
      (is (= 2 (:r1 v)))
      (is (= (+ (:p1 v) 2) (:p3 v)))
      (is (= (:p1 v) (:ms-a v) (:ms-b v)))
      (is (= (:p3 v) (:ms-c v)))
      (is (= 0 (:r3 v)))
      (is (= (:cur v) (:ms-d v)))))
  (testing "the sweep floor: the scan starts at it; a floor ahead of the epoch scans nothing"
    (let [v (let [p (js/kr.retire_begin_read)
                  cur (js/kr.retire_epoch_inc)
                  s1 (js/kr.retire_set_last_swept cur)
                  ms1 (js/kr.retire_min_safe_epoch)
                  _ (js/kr.retire_set_last_swept 0)
                  ms2 (js/kr.retire_min_safe_epoch)
                  _ (js/kr.retire_set_last_swept (+ cur 10))
                  ms3 (js/kr.retire_min_safe_epoch)
                  _ (js/kr.retire_end_read p)
                  _ (js/kr.retire_set_last_swept 0)
                  ms4 (js/kr.retire_min_safe_epoch)]
              {:p p :cur cur :s1 s1 :ms1 ms1 :ms2 ms2 :ms3 ms3 :ms4 ms4})]
      (is (= 1 (:s1 v)))
      (is (= (:cur v) (:ms1 v)))
      (is (= (:p v) (:ms2 v)))
      (is (= (:cur v) (:ms3 v)))
      (is (= (:cur v) (:ms4 v)))))
  (testing "an epoch never pinned has no reader"
    (is (= 0 (js/kr.retire_readers 12345)))))

;; ── (c) what a write supersedes, nothing freed ───────────────────────────────────────────────────────────────────────
(defn collect [old new] (js/kr.retire_collect old new))
(defn receipt [old new keep] (js/kr.retire_diff_stats old new keep))
;; the blocks of old's own a write supersedes: the receipt's candidates — a new value named, nothing freed
(defn superseded [old new] (nth (receipt old new nil) 2))
(defn tail-len [n] (if (= n 0) 0 (inc (mod (dec n) 32))))
(defn trie-count [n] (- n (tail-len n)))
(defn shift-of [n] (let [leaves (quot (trie-count n) 32)] (if (<= leaves 1) 0 (if (<= leaves 32) 5 10))))
(defn assoc-path [n i] (if (>= i (trie-count n)) 2 (+ 2 (quot (shift-of n) 5))))

(deftest a-vectors-path-at-every-index-is-superseded-and-nothing-freed
  (doseq [n [40 100 1100 3000]]
    (let [v (vecof n)
          step (if (> n 1000) 7 1)
          bad (loop [i 0 out []]
                (if (< i n)
                  (let [c (superseded v (assoc v i :x))]
                    (recur (+ i step) (if (= c (assoc-path n i)) out (conj out [i c (assoc-path n i)]))))
                  out))]
      (is (empty? bad) (str "n " n ": [index superseded expected] " (vec (take 5 bad))))
      (is (= 0 (collect v (assoc v 0 :x))) (str "n " n ": the write's diff releases nothing"))
      (churn!)
      (is (whole-vec? v n) (str "n " n ": the vector the diffs walked reads back whole")))))

(deftest a-write-frees-nothing-itself
  ;; collect and the receipt agree: a write's diff releases nothing (both 0), and the receipt names its path
  (doseq [n [8 300 3000]
          k [0 3 5 7]]
    (let [m (table n)
          c (collect m (assoc m k :x))
          st (receipt m (assoc m k :x) nil)]
      (is (= [0 0] [c (nth st 0)]) (str "n " n " k " k ": collect " c ", the receipt " st))
      (is (<= 2 (nth st 2) 7) (str "n " n " k " k ": the receipt " st))
      (churn!)
      (is (table-with? m n k k))))
  (doseq [n [33 97 1057]]
    (let [v (vecof n)
          c (collect v (pop v))
          st (receipt v (pop v) nil)]
      (is (= [0 0] [c (nth st 0)]) (str "pop n " n ": collect " c ", the receipt " st))
      (churn!)
      (is (whole-vec? v n)))))

(deftest a-maps-paths-never-grow-with-the-map
  (let [sizes [8 64 300 1000 3000]
        maps (mapv table sizes)
        depth (fn [m k] (superseded m (assoc m k :x)))
        per-size (mapv (fn [m] (mapv (fn [k] (depth m k)) (range 8))) maps)]
    (println "  superseded by (assoc m k :x), k 0-7, at sizes" sizes ":" per-size)
    (testing "the path of any key of a 1,000-entry map: root and 1-6 HAMT nodes"
      (let [m (nth maps 3)
            ds (mapv (fn [k] (depth m k)) (range 1000))]
        (is (every? (fn [d] (<= 2 d 7)) ds))
        (println "  path lengths over the 1,000 keys of a 1,000-entry map (length count):" (frequencies ds))))
    (testing "a key's path never shortens as the map grows"
      (doseq [k (range 8)]
        (is (apply <= (mapv (fn [row] (nth row k)) per-size)) (str "k " k))))
    (testing "the whole tree, against which a path is small (the 3,000-entry map against nil: every block a candidate)"
      (is (> (nth (receipt (nth maps 4) nil nil) 2) 32)))
    (churn!)
    (is (every? (fn [i] (table-with? (nth maps i) (nth sizes i) 0 0)) (range 5)))))

(deftest a-big-string-is-never-superseded
  ;; the owned-blob arm counted a dropped blob the scan did not reach; a value is never the diff's now (the tally frees
  ;; it when its last holder lets go): dropping, keeping or moving the blob supersedes the same map nodes
  (let [b (loop [s "b"] (if (< (count s) 10400) (recur (str s s)) (subs s 0 10400)))
        s1 (str b 1)
        m {:a s1 :n 1}]
    (is (= (superseded m (assoc m :n 2)) (superseded m (dissoc m :a))))
    (is (= (superseded m (assoc m :n 2)) (superseded m (assoc (dissoc m :a) :c s1))))
    (is (= (+ 10400 1) (count s1)))))

;; ── (b) per class: a reclaiming sequence leaves no node block behind ─────────────────────────────────────────────────
(defn audit [] (js/kr.alloc_class_audit))
(defn class-deltas [a0 a1] (mapv (fn [c] (- (nth a1 c) (nth a0 c))) (range 15)))
;; a lean statement-swap loop, its fn carried by the op (no lookup)
(defn lean! [a op]
  (case (nth op 0)
    :s2 (do (swap! a (nth op 1)) 0)
    :s3 (do (swap! a (nth op 1) (nth op 2)) 0)
    :s4 (do (swap! a (nth op 1) (nth op 2) (nth op 3)) 0)
    :u4 (let [f (nth op 1) x (nth op 2) y (nth op 3)] (swap! a (fn [m] (f m x y))) 0)
    :reset (do (reset! a (nth op 1)) 0)))
(defn lean-run! [a ops rounds]
  (let [n (count ops)]
    (dotimes [r rounds] (loop [i 0] (if (< i n) (do (lean! a (nth ops i)) (recur (inc i))) 0)))
    0))
;; one warm-up round, then `rounds`: the live blocks each class gained. An audit's own answer is a vector the row
;; builds by 32 persistent conjs (core.vs prog--js--kr-alloc_class_audit--0), whose roots and tails the NEXT census
;; counts in classes 5-14: two audits back to back measure that footprint, and it is subtracted
(defn class-growth [label a ops rounds]
  (lean-run! a ops 1)
  (let [x (audit)
        a0 (audit)
        self (class-deltas x a0)]
    (lean-run! a ops rounds)
    (let [a1 (audit)
          d0 (class-deltas a0 a1)
          d (mapv (fn [c] (- (nth d0 c) (nth self c))) (range 15))
          r (mapv (fn [c] (- (nth a1 (+ 16 c)) (nth a0 (+ 16 c)))) (range 16))]
      (println "  live blocks gained by class 0-14," label "(" (* rounds (count ops)) "writes):" d
               "; an audit's own:" self "; regions gained:" r)
      d)))
;; the node classes, 7-14, gain at most a handful (one path copy kept a write would be thousands)
(defn nodes-flat? [d] (every? (fn [c] (<= (nth d c) 16)) (range 7 15)))
(defn assoc-ops [n] (into (mapv (fn [i] [:s4 assoc i (mod (* 7 i) 1000)]) (range n))
                          (mapv (fn [i] [:s4 assoc i (mod (* 11 i) 1000)]) (range n))))

(deftest highwater-by-class-the-reclaiming-sequences
  (let [a (atom (table 300)) s @a]
    (is (nodes-flat? (class-growth "statement assoc, a 300-entry map, a deref held" a (assoc-ops 300) 17)))
    (is (table-with? s 300 0 0)))
  (let [a (atom (table 300))]
    (is (nodes-flat? (class-growth "statement dissoc then assoc, a 300-entry map" a
                                   (into (mapv (fn [i] [:s3 dissoc i]) (range 300)) (mapv (fn [i] [:s4 assoc i i]) (range 300)))
                                   17)))
    (is (table-with? @a 300 0 0)))
  (let [a (atom (table 300))]
    (is (nodes-flat? (class-growth "statement (update k inc), a 300-entry map" a (mapv (fn [i] [:s4 update i inc]) (range 300)) 34))))
  (let [a (atom (vecof 300))]
    (is (nodes-flat? (class-growth "statement pop then conj, a 300-element vector" a
                                   (into [] (mapcat (fn [i] [[:s2 pop] [:s3 conj 299]]) (range 300))) 17)))
    (is (whole-vec? @a 300)))
  (let [a (atom [])]
    (is (nodes-flat? (class-growth "reset! [] then 60 statement conj" a (into [[:reset []]] (mapv (fn [j] [:s3 conj j]) (range 60))) 150)))
    (is (whole-vec? @a 60)))
  (let [a (atom (set (range 300)))]
    (is (nodes-flat? (class-growth "statement disj then conj, a 300-member set" a
                                   (into (mapv (fn [i] [:s3 disj i]) (range 300)) (mapv (fn [i] [:s3 conj i]) (range 300))) 17)))
    (is (= 300 (count @a))))
  (let [a (atom (table 300))
        _ (set-validator! a map?)
        s @a]
    (is (nodes-flat? (class-growth "statement assoc under map? (a core predicate), a deref held" a (assoc-ops 300) 17)))
    (is (table-with? s 300 0 0))))

(deftest highwater-by-class-the-by-design-keeps
  (let [a (atom (table 300)) s @a]
    (class-growth "BY DESIGN a closure swap fn, a 300-entry map" a (mapv (fn [op] [:u4 (nth op 1) (nth op 2) (nth op 3)]) (assoc-ops 300)) 2)
    (is (table-with? s 300 0 0)))
  (let [a (atom (table 300))
        _ (set-validator! a (fn [v] (map? v)))
        s @a]
    (class-growth "BY DESIGN statement assoc under a closure validator, a deref held" a (assoc-ops 300) 2)
    (is (table-with? s 300 0 0)))
  (let [a (atom (tmap 100 (fn [i] {:x i :y 0})))]
    (class-growth "BY DESIGN statement update-in on 100 nested maps" a (mapv (fn [i] [:s4 update-in [i :y] inc]) (range 100)) 10)
    (is (= 11 (try (get-in @a [5 :y]) (catch Exception e :threw))))))
