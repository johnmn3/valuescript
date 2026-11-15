(ns retire-oracle-diff-test
  (:require [clojure.test :refer [deftest is testing]]))

;; THE RECLAMATION ORACLE (c) — THE POSITIONAL-DIFF CONTRACT on constructed old/new pairs (vs/docs/reclaim/README.md,
;; slice 2; oracle.md holds the coverage table and the BASE verdicts). The diff names the node blocks of OLD's own
;; structure that differ POSITIONALLY from NEW's — shared subtrees (the same block on both sides) are skipped whole.
;; Since the atom-domain tally (2026-10-20) the diff frees nothing: the blocks it names are its CANDIDATES — a write's
;; superseded nodes, or against nil the whole tree — and the tally frees a block when its last holder lets go (the
;; commit's drop, the epoch-gated flush). MEASURED (the Unit E builder): every receipt reads [0 0 candidates 0 0 0]; a
;; 3,000-entry map against nil names its 978 blocks and reads back whole. Through
;;   (js/kr.retire_diff_stats old new keep) — the diff, with its receipt:
;;       [emitted refused-frees candidates inconclusive overflow released]
;;       `old`, `new`, `keep` and what they reach are read back, element by element, after a churn of fresh allocations
;;   (js/kr.alloc_c15_audit) — the class-15 census [pages allocated allocated-bytes free free-bytes …]
;; The laws:
;;   * a PATH: the blocks `(assoc v i x)` / `(conj v x)` / `(pop v)` supersede in a vector are exactly the root and the
;;     path it copied — computed here from the count alone (a 32-way trie: the tail holds 1-32 elements, the trie's
;;     height grows at 1 / 32 / 1,024 leaves) — at ANY size; a map's or a set's is its root and the HAMT path to the
;;     entry (MEASURED 2-4 blocks up to 3,000 entries, against a whole tree of 978; bounded at 7), and a key's path never
;;     shortens as the map grows;
;;   * A WRITE FREES NOTHING ITSELF: with a new value or a kept version named, nothing is emitted, released or refused,
;;     and the diff is never inconclusive — there is no scan and no budget (the operator's 2026-10-17 ruling);
;;   * VALUES ARE NEVER THE DIFF'S: a big string (class 15, past 10,216 B), a box, a keyword, a literal string and a
;;     collection value are never candidates — a value goes when its last holder lets go (the tally).
;; Rewritten 2026-10-21 (atom-domain Unit F, rule 13): the file asserted the deleted walker's receipts — the path
;; emitted and released, a dropped blob released, a scan budget past which a write released nothing.
;; (js/kr.retire_collect old new), the non-destructive count, needs README §4's row: retire_oracle_rows_test.vs.

(defn vecof [n] (loop [v [] i 0] (if (< i n) (recur (conj v i) (inc i)) v)))
;; a transient build: the K4 vector and map are sized past the 32,768-visit budget, so the build must stay cheap
(defn bigvec [n] (loop [t (transient []) i 0] (if (< i n) (recur (conj! t i) (inc i)) (persistent! t))))
(defn tmap [n f] (persistent! (reduce (fn [t i] (assoc! t i (f i))) (transient {}) (range n))))
(defn table [n] (tmap n (fn [i] i)))
(def blob-size 10400)
(def blob-base (loop [s "b"] (if (< (count s) blob-size) (recur (str s s)) (subs s 0 blob-size))))
(defn blob [i] (str blob-base i))
(defn blob-of? [s i] (if (string? s) (if (= (+ blob-size (count (str i))) (count s)) (= (str i) (subs s blob-size)) false) false))

(defn receipt [old new keep] (js/kr.retire_diff_stats old new keep))
(defn emitted [st] (nth st 0))
(defn refused [st] (nth st 1))
(defn cands [st] (nth st 2))
(defn inconclusive [st] (nth st 3))
(defn released [st] (nth st 5))
;; nothing shared was nominated and nothing nominated was kept: every candidate released, conclusively, no refused free
(defn clean-release? [st]
  (if (= 0 (refused st)) (if (= 0 (inconclusive st)) (if (= 0 (nth st 4)) (= (cands st) (released st) (emitted st)) false) false) false))
;; a WRITE's receipt (a new value or a kept version named): its superseded nodes are candidates; nothing emitted,
;; released or refused; never inconclusive — what it superseded is the tally's to free
(defn superseded-only? [st]
  (and (= 0 (emitted st)) (= 0 (released st)) (= 0 (refused st)) (= 0 (inconclusive st)) (= 0 (nth st 4)) (pos? (cands st))))

;; fresh blocks of every class a released root, node, tail, leaf or blob sat in
(defn churn! []
  (dotimes [i 40] (vecof (inc i)))
  (dotimes [i 32] (assoc (tmap (inc i) (fn [j] (- j))) 0 :y))
  (dotimes [i 4] (blob (+ 900000 i)))
  0)
(defn whole-vec? [v n] (if (= n (count v)) (loop [i 0] (if (< i n) (if (= i (nth v i)) (recur (inc i)) false) true)) false))
;; a map built by (table n), then assoc'd k -> x: read key by key
(defn table-with? [m n k x]
  (if (= n (count m))
    (loop [i 0] (if (< i n) (if (= (get m i :absent) (if (= i k) x i)) (recur (inc i)) false) true))
    false))

;; ── vectors: the path is computed from the count ─────────────────────────────────────────────────────────────────────
(defn tail-len [n] (if (= n 0) 0 (inc (mod (dec n) 32))))
(defn trie-count [n] (- n (tail-len n)))
(defn shift-of [n] (let [leaves (quot (trie-count n) 32)] (if (<= leaves 1) 0 (if (<= leaves 32) 5 (if (<= leaves 1024) 10 15)))))
(defn trie-full? [n] (= (trie-count n) (case (shift-of n) 0 32 5 1024 10 32768 1048576)))
(defn pow32 [k] (loop [r 1 i 0] (if (< i k) (recur (* r 32) (inc i)) r)))
;; (assoc v i x): the root, and the tail — or the trie's path from its root to the leaf (height/5 + 1 nodes)
(defn assoc-path [n i] (if (>= i (trie-count n)) 2 (+ 2 (quot (shift-of n) 5))))
;; (conj v x): the root and the tail while the tail has room; a full tail moves into the trie — the root and the trie's
;; right-edge interiors it copied (none when the trie grows a new root above the old one, or is a lone leaf)
(defn conj-path [n] (if (< (tail-len n) 32) 2 (if (= n 32) 1 (if (trie-full? n) 1 (+ 1 (quot (shift-of n) 5))))))
;; (pop v): the root and the tail; a one-element tail is replaced by the trie's last leaf, which moves — the old tail,
;; the root and every interior on the trie's right edge the pop COPIES: one whose subtree keeps another leaf. An interior
;; that held only the moved leaf is dropped whole, not copied — the tally frees it through the interior above it (MEASURED
;; on the interim builder 9ef6a5ed: 1,057 -> 1,056, the height collapsing, 200 pops in units leave class 7 flat), and the
;; diff names the copied path. (The formula counted every right-edge interior: 4 for 1,057, where main's own builder
;; named 3 — this clause was red before the tally too.)
(defn pop-path [n]
  (if (> (tail-len n) 1)
    2
    (let [last (dec (quot (trie-count n) 32))]
      (loop [s 5 c 2]
        (if (> s (shift-of n)) c (recur (+ s 5) (if (= 0 (mod last (pow32 (quot s 5)))) c (inc c))))))))
;; every node of (vecof n): root, tail, leaves, interiors
(defn vec-nodes [n]
  (let [leaves (quot (trie-count n) 32)
        sh (shift-of n)]
    (+ 1 (if (> n 0) 1 0) leaves (if (= sh 0) 0 (if (= sh 5) 1 (+ 1 (quot (+ leaves 31) 32)))))))

(deftest a-vector-write-supersedes-exactly-its-path
  (doseq [n [3 33 40 64 100 1056 1100 3000 7000]]
    (testing (str "assoc into a " n "-element vector, in the trie and in the tail")
      (doseq [i (if (> (trie-count n) 0) [0 (quot (trie-count n) 2) (dec (trie-count n)) (dec n)] [0 (dec n)])]
        (let [v (vecof n)
              w (assoc v i :x)
              st (receipt v w nil)]
          (is (= (assoc-path n i) (cands st)) (str "n " n " i " i " receipt " st))
          (is (superseded-only? st))
          (churn!)
          (is (= :x (nth w i)))
          (is (whole-vec? (assoc w i i) n)))))))

(deftest conj-and-pop-supersede-exactly-their-paths
  (doseq [n [1 31 32 33 63 64 65 96 97 1056 1057 1088 1089 3000]]
    (testing (str "conj onto " n)
      (let [v (vecof n)
            w (conj v n)
            st (receipt v w nil)]
        (is (= (conj-path n) (cands st)) (str "conj n " n " receipt " st))
        (is (superseded-only? st))
        (churn!)
        (is (whole-vec? w (inc n)))))
    (testing (str "pop of " n)
      (let [v (vecof n)
            w (pop v)
            st (receipt v w nil)]
        (is (= (pop-path n) (cands st)) (str "pop n " n " receipt " st))
        (is (superseded-only? st))
        (churn!)
        (is (whole-vec? w (dec n)))))))

(deftest the-whole-tree-against-the-path
  (testing "new = nil: every node of the old vector is a candidate — the whole tree, not a path — and none is freed"
    (doseq [n [40 100 1100 3000]]
      (let [v (vecof n)
            st (receipt v nil nil)]
        (is (= (vec-nodes n) (cands st)) (str "n " n " receipt " st))
        (is (superseded-only? st))
        (churn!)
        (is (whole-vec? v n)))))
  (testing "a 3,000-entry map: the whole tree is dozens of blocks, a path a handful"
    (let [whole (cands (receipt (table 3000) nil nil))
          m (table 3000)
          path (cands (receipt m (assoc m 1 :x) nil))]
      (println "  a 3,000-entry map: the whole tree" whole "blocks, the path of key 1" path)
      (is (> whole 32))
      (is (<= 2 path 7)))))

;; ── maps and sets: the HAMT path, never more as the collection grows ─────────────────────────────────────────────────
(deftest a-map-write-supersedes-only-the-path-to-the-entry
  (let [paths (volatile! {})]
    (doseq [n [8 64 300 1000 3000]
            k [0 3 5 7]]
      (let [m (table n)
            w (assoc m k :x)
            st (receipt m w nil)]
        (vswap! paths assoc [k n] (cands st))
        (is (<= 2 (cands st) 7) (str "n " n " k " k " receipt " st))
        (is (superseded-only? st))
        (churn!)
        (is (table-with? w n k :x))))
    (println "  the HAMT path a key's assoc supersedes, by map size [k n] -> blocks:" (into (sorted-map) @paths))
    (testing "a key's path never shortens as the map grows (the HAMT's shape is its key set's)"
      (doseq [k [0 3 5 7]]
        (is (<= (get @paths [k 8]) (get @paths [k 64]) (get @paths [k 300]) (get @paths [k 1000]) (get @paths [k 3000]))
            (str "k " k))))))

(deftest a-dissoc-and-a-set-supersede-their-paths
  (doseq [n [8 300 3000]]
    (let [m (table n)
          w (dissoc m 5)
          st (receipt m w nil)]
      (is (<= 1 (cands st) 7) (str "dissoc n " n " receipt " st))
      (is (superseded-only? st))
      (churn!)
      (is (= (dec n) (count w)))
      (is (nil? (get w 5)))
      (is (= 4 (get w 4))))
    (let [s (set (range n))
          w (conj s n)
          st (receipt s w nil)]
      (is (<= 2 (cands st) 7) (str "set conj n " n " receipt " st))
      (is (superseded-only? st))
      (churn!)
      (is (= (inc n) (count w)))
      (is (every? (fn [i] (contains? w i)) (range (inc n)))))
    (let [s (set (range n))
          w (disj s 5)
          st (receipt s w nil)]
      (is (<= 1 (cands st) 7) (str "set disj n " n " receipt " st))
      (is (superseded-only? st))
      (churn!)
      (is (= (dec n) (count w)))
      (is (not (contains? w 5))))))

(deftest a-kept-version-keeps-what-it-reaches
  (testing "the kept version is old itself: every candidate reached, nothing released"
    (let [v (vecof 100) w (assoc v 50 :x) st (receipt v w v)]
      (is (= 0 (emitted st)))
      (is (pos? (cands st)))
      (churn!)
      (is (whole-vec? v 100))
      (is (= :x (nth w 50))))
    (let [m (table 300) w (assoc m 7 :x) st (receipt m w m)]
      (is (= 0 (emitted st)))
      (is (pos? (cands st)))
      (churn!)
      (is (table-with? m 300 7 7))
      (is (table-with? w 300 7 :x))))
  (testing "a kept version that shares the old one's subtrees: the candidates named, nothing emitted"
    (let [s (vecof 40)
          v (loop [v s i 40] (if (< i 60) (recur (conj v i) (inc i)) v))
          st (receipt v [] s)]
      (is (= 3 (cands st)))
      (is (= 0 (emitted st)))
      (churn!)
      (is (whole-vec? s 40)))))

;; ── values ───────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn c15 [] (js/kr.alloc_c15_audit))
(defn c15-alloc [a] (nth a 1))
(deftest a-big-string-is-never-the-diffs
  ;; the owned-blob arm, which released a dropped blob the scan of what stays live did not reach, is deleted with the
  ;; scan: a blob goes when its last holder lets go (the tally); the diff names only the collection's own nodes
  (testing "dropped and reached by nothing: the map's nodes are the candidates, the blob is not, nothing is freed"
    (let [m {:a (blob 1) :b 2}
          w (dissoc m :a)
          a0 (c15)
          st (receipt m w nil)
          a1 (c15)]
      (is (superseded-only? st))
      (is (= (c15-alloc a0) (c15-alloc a1)) (str "class-15 allocated " (c15-alloc a0) " -> " (c15-alloc a1)))
      (churn!)
      (is (= {:b 2} w))))
  (testing "one blob at two keys, one of them dropped: whole"
    (let [s (blob 2)
          m {:a s :b s}
          w (dissoc m :a)
          st (receipt m w nil)]
      (is (superseded-only? st))
      (churn!)
      (is (blob-of? (get w :b) 2))
      (is (blob-of? s 2))))
  (testing "moved to another key in the same write: whole"
    (let [s (blob 3)
          m {:a s :n 1}
          w (-> m (dissoc :a) (assoc :c s))
          st (receipt m w nil)]
      (is (superseded-only? st))
      (churn!)
      (is (blob-of? (get w :c) 3))))
  (testing "dropped, a kept version reaching it: whole"
    (let [s (blob 4)
          m {:a s :n 1}
          w (dissoc m :a)
          st (receipt m w {:x s})]
      (is (superseded-only? st))
      (churn!)
      (is (blob-of? s 4))))
  (testing "replaced in a vector's tail: the root and the tail, never the blob"
    (let [v [(blob 5) 1 2]
          w (assoc v 0 :x)
          a0 (c15)
          st (receipt v w nil)]
      (is (= 2 (cands st)))
      (is (superseded-only? st))
      (is (= (c15-alloc a0) (c15-alloc (c15))))
      (churn!)
      (is (= [:x 1 2] w))))
  (testing "popped off a vector: the root and the tail, the blob stays"
    (let [s (blob 6)
          v [1 2 s]
          w (pop v)
          a0 (c15)
          st (receipt v w nil)]
      (is (= 2 (cands st)))
      (is (superseded-only? st))
      (is (= (c15-alloc a0) (c15-alloc (c15))))
      (churn!)
      (is (blob-of? s 6))
      (is (= [1 2] w)))))

(deftest cached-boxes-keywords-literals-and-collection-values-are-never-released
  (let [big (+ 4999 1)
        inner [1 2 3]
        m {:n 5 :k :kw :s "lit" :big big :coll inner :neg -7}
        w (assoc m :n 4000 :k :other :s "other" :big 7 :coll [9] :neg 8)
        st (receipt m w nil)]
    (is (superseded-only? st))
    (is (<= 2 (cands st) 3) (str "receipt " st))
    (churn!)
    (is (= 5 (+ 2 3)))
    (is (= :kw (keyword "kw")))
    (is (= "lit" (str "l" "it")))
    (is (= 5000 big))
    (is (= [1 2 3] inner))
    (is (= -7 (- 0 7)))
    (is (= {:n 4000 :k :other :s "other" :big 7 :coll [9] :neg 8} w)))
  (testing "3,000 retires each replacing a cached box (the BASE-era trap: a released box read back as a handle)"
    (loop [i 0 m {:val 0 :data [1 2 3] :tag :t}]
      (if (< i 3000)
        (let [w (assoc m :val (mod (inc i) 1000))]
          (receipt m w nil)
          (recur (inc i) w))
        (do (churn!)
            (is (= 100 (+ 50 50)))
            (is (= [0 1 2 3] (vec (range 4))))
            (is (= :t (get m :tag)))
            (is (= [1 2 3] (get m :data)))
            (is (= 0 (mod 3000 1000) (get m :val))))))))

;; ── no budget: a write's path at any size, a list's too ─────────────────────────────────────────────────────────────
;; The scan's budget (RT_SCAN_BUDGET: 32,768 visits, 8,192 before ca95643a3) made a write whose new value was past it
;; INCONCLUSIVE — nothing released — and a new list unreadable. Both are gone with the scan.
(deftest there-is-no-scan-budget
  (testing "a 7,000-element new vector: its path"
    (let [v (vecof 7000) w (conj v 1) st (receipt v w nil)]
      (is (superseded-only? st))
      (is (= (conj-path 7000) (cands st)))))
  (testing "a 40,010-element new vector (past the old budget with margin, tail 10): its path, as at any size"
    (let [v (bigvec 40010) w (assoc v 5 :x) st (receipt v w nil)]
      (is (superseded-only? st))
      (is (= (assoc-path 40010 5) (cands st)))
      (churn!)
      (is (= 40009 (nth v 40009)))
      (is (= :x (nth w 5)))))
  (testing "a 33,500-entry new map (its count past the old budget): its path"
    (let [m (table 33500) w (assoc m 3 :x) st (receipt m w nil)]
      (is (superseded-only? st))
      (is (<= 2 (cands st) 7))
      (churn!)
      (is (table-with? m 33500 3 3))
      (is (table-with? w 33500 3 :x))))
  (testing "a 5,000-entry new map: its path"
    (let [m (table 5000) w (assoc m 3 :x) st (receipt m w nil)]
      (is (superseded-only? st))
      (is (<= 2 (cands st) 7))
      (churn!)
      (is (table-with? w 5000 3 :x))))
  (testing "a new list: the conj's superseded root, read as any collection's"
    (let [l (list 1 2 3)
          w (conj l 0)
          st (receipt l w nil)]
      (println "  a list's receipt (conj onto (list 1 2 3)):" st)
      (is (superseded-only? st))
      (churn!)
      (is (= [0 1 2 3] (vec w)))
      (is (= [1 2 3] (vec l))))))
