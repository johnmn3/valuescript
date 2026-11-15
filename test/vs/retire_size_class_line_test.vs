(ns retire-size-class-line-test
  (:require [clojure.test :refer [deftest is testing]]))

;; THERE IS NO SCAN-BUDGET LINE. The atom retire's line (vs/docs/reclaim/size-classes.md §4) was the size past which the
;; reachability scan of what stays live could not finish inside RT_SCAN_BUDGET = 8,192 visits, so a committed write
;; released nothing (INCONCLUSIVE). The scan and its budget are deleted (atom-domain Phase 3; the operator's 2026-10-17
;; ruling: never a reachability scan, never a visit budget): under the tally a write's superseded blocks are freed when
;; their last holder lets go (the commit's drop, the epoch-gated flush) at ANY size. This file keeps the old line's
;; shapes and sizes — one just below and one just above each measured line (948192b9, 2026-10-06) — and pins that both
;; sides now read the same: the diff names the write's superseded path as candidates, emits nothing, refuses nothing and
;; is never inconclusive; an atom just past the old line reclaims as one below it does.
;;   (js/kr.retire_diff_stats old new keep) — the diff's receipt:
;;       [emitted refused-frees candidates inconclusive overflow released]
;;   (js/kr.memory_pages) — the linear memory's size in 64 KB pages
;;   (js/kr.alloc_c15_audit) — the class-15 census [pages allocated allocated-bytes free free-bytes …]
;; Every receipt below is taken on a FRESH path copy (o = (w c), then o against (w o)): only o's own new nodes are
;; candidates. Rewritten 2026-10-21 (atom-domain Unit F, rule 13): the file asserted the deleted scan's line.

(defn st [old new] (js/kr.retire_diff_stats old new))
(defn stk [old new keep] (js/kr.retire_diff_stats old new keep))
(defn pages [] (js/kr.memory_pages))
(defn vecof [n] (loop [v [] i 0] (if (< i n) (recur (conj v i) (inc i)) v)))
(defn mapof [n] (loop [m {} i 0] (if (< i n) (recur (assoc m i i) (inc i)) m)))
;; grow c with (g c i) for i in [from, to)
(defn grow [c g from to] (loop [c c i from] (if (< i to) (recur (g c i) (inc i)) c)))
;; the receipt of one write w on a fresh path copy of c; with a kept version: keep = c itself (a same-size mark)
(defn receipt [c w] (let [o (w c)] (st o (w o))))
(defn receipt-marked [c w] (let [o (w c)] (stk o (w o) c)))
;; a write's new value: one less than the number it replaces, else -1 — never the value the key already holds, whose
;; assoc answers the map itself (Clojure's PersistentHashMap / PersistentHashSet; UP1 finish unit 11), nothing to retire
(defn next-val [x] (if (number? x) (dec x) -1))
;; the diff's whole receipt since the tally: its superseded path as candidates, nothing emitted, refused or inconclusive
(defn superseded-only? [r] (and (= 0 (nth r 0)) (= 0 (nth r 1)) (pos? (nth r 2)) (= 0 (nth r 3)) (= 0 (nth r 4)) (= 0 (nth r 5))))
;; the two sides of an old line read alike: both superseded-only, the same path length
(defn no-line? [below above] (and (superseded-only? below) (superseded-only? above) (= (nth below 2) (nth above 2))))

(deftest a-vector-of-numbers-has-no-line
  ;; the old line: 7,934 elements (1 visit the root, 1 each node, 1 each element: 8,192)
  (let [w (fn [v] (assoc v 0 -1))
        v1 (vecof 7934)
        v2 (conj v1 7934)]
    (is (no-line? (receipt v1 w) (receipt v2 w)))
    (is (= [0 0 4 0 0 0] (receipt v2 w)))               ;; root, two interiors, the leaf
    (is (= (vec (range 7935)) v2))))

(deftest a-kept-version-changes-no-receipt
  ;; the old line halved under a same-size mark (3,966 elements; 3,000 entries): a kept version now changes nothing
  (let [w (fn [v] (assoc v 0 -1))
        v1 (vecof 3966)
        v2 (conj v1 3966)]
    (is (no-line? (receipt-marked v1 w) (receipt-marked v2 w)))
    (is (= (receipt v2 w) (receipt-marked v2 w)))
    (is (= (vec (range 3967)) v2)))
  (let [w (fn [m] (assoc m 0 (next-val (get m 0))))
        m1 (mapof 3000)
        m2 (grow m1 (fn [m i] (assoc m i i)) 3000 3200)]
    (is (superseded-only? (receipt-marked m1 w)))
    (is (superseded-only? (receipt-marked m2 w)))
    (is (every? (fn [i] (= i (get m2 i))) (range 3200)))))

(deftest a-map-of-numbers-has-no-line
  ;; the old line: about 6,580 entries
  (let [w (fn [m] (assoc m 0 (next-val (get m 0))))
        m1 (mapof 6560)
        m2 (grow m1 (fn [m i] (assoc m i i)) 6560 6600)]
    (is (superseded-only? (receipt m1 w)))
    (is (superseded-only? (receipt m2 w)))
    (is (= 6600 (count m2)))
    (is (every? (fn [i] (= i (get m2 i))) (range 6600)))))

(deftest keyword-keys-have-no-line
  (let [k (fn [i] (keyword (str "k" i)))
        w (fn [m] (assoc m :k0 (next-val (get m :k0))))
        m1 (grow {} (fn [m i] (assoc m (k i) i)) 0 6500)
        m2 (grow m1 (fn [m i] (assoc m (k i) i)) 6500 6560)]
    (is (superseded-only? (receipt m1 w)))
    (is (superseded-only? (receipt m2 w)))
    (is (every? (fn [i] (= i (get m2 (k i)))) (range 6560)))))

(deftest a-set-of-numbers-has-no-line
  ;; a program set is a map root flagged @+517
  (let [w (fn [s] (conj s (- -1 (count s))))
        s1 (grow #{} conj 0 6500)
        s2 (grow s1 conj 6500 6600)]
    (is (superseded-only? (receipt s1 w)))
    (is (superseded-only? (receipt s2 w)))
    (is (= 6600 (count s2)))
    (is (every? (fn [i] (contains? s2 i)) (range 6600)))))

(deftest collection-values-have-no-line
  (testing "a map of two-element vectors (the old line: 1,870 entries)"
    (let [w (fn [m] (assoc m 0 (next-val (get m 0))))
          m1 (grow {} (fn [m i] (assoc m i [i i])) 0 1870)
          m2 (grow m1 (fn [m i] (assoc m i [i i])) 1870 1900)]
      (is (superseded-only? (receipt m1 w)))
      (is (superseded-only? (receipt m2 w)))
      (is (every? (fn [i] (= [i i] (get m2 i))) (range 1900)))))
  (testing "a map of one-entry maps (the old line: 2,440 entries)"
    (let [w (fn [m] (assoc m 0 (next-val (get m 0))))
          m1 (grow {} (fn [m i] (assoc m i {:a i})) 0 2440)
          m2 (grow m1 (fn [m i] (assoc m i {:a i})) 2440 2470)]
      (is (superseded-only? (receipt m1 w)))
      (is (superseded-only? (receipt m2 w)))
      (is (every? (fn [i] (= {:a i} (get m2 i))) (range 2470)))))
  (testing "a vector of one-entry maps (the old line: 2,690 elements)"
    (let [w (fn [v] (assoc v 0 -1))
          v1 (grow [] (fn [v i] (conj v {:a i})) 0 2690)
          v2 (grow v1 (fn [v i] (conj v {:a i})) 2690 2720)]
      (is (no-line? (receipt v1 w) (receipt v2 w)))
      (is (every? (fn [i] (= {:a i} (nth v2 i))) (range 2720))))))

(deftest a-list-write-names-its-superseded-nodes
  ;; the scan could not read a list, so every list write was inconclusive at any size; the diff now names a list
  ;; write's superseded nodes as any other collection's — a conj the old root, a pop the old root and head node
  (let [l (apply list (range 3))]
    (is (= [0 0 1 0 0 0] (st l (conj l 9))))
    (is (= [0 0 2 0 0 0] (let [l2 (apply list (range 3))] (st l2 (pop l2)))))
    (is (= '(0 1 2) l))))

;; Through an atom. The value is built by statement conj-swaps; then 400 assoc-swaps on a vector just below the old
;; line and 400 on one just above it: each write's path copy is released on both sides (the old line kept every write's
;; replaced root, two interiors and leaf above it: > 120 pages over 400 writes, MEASURED at 948192b9).
(defn filled [n] (let [a (atom [])] (dotimes [i n] (swap! a conj i)) a))
(defn churn-pages [n]
  (let [a (filled n)]
    (dotimes [i 400] (swap! a assoc (mod (* i 7) n) i))
    (let [p0 (pages)]
      (dotimes [i 400] (swap! a assoc (mod (* i 7) n) (+ 400 i)))
      [a (- (pages) p0)])))
(deftest an-atom-past-the-old-line-reclaims-as-one-below-it
  (doseq [n [7800 8100]]
    (testing (str n " elements: each write's path copy released")
      (let [[a dp] (churn-pages n)]
        (println "  pages over 400 writes," n "-element vector atom:" dp)
        (is (< dp 40))
        (is (= n (count @a)))
        (is (every? (fn [i] (= (nth @a (mod (* i 7) n)) (+ 400 i))) (range 400)))
        (is (every? (fn [j] (= j (nth @a j))) (remove (set (map (fn [i] (mod (* i 7) n)) (range 400))) (range n))))))))

;; ── HAMT collision nodes ─────────────────────────────────────────────────────────────────────────────────────────
;; A program map keys a string by the kernel key [0x01][text] (program-runtime.wat $str_key → kmap.vs tks) and hashes
;; that span with xxh3_128 (hamt.vs hm_assoc_off → xxhash.vs). Past 240 bytes xxh3 accumulates each 8-byte lane
;; ADDITIVELY: work i of stripe s adds its data word d to acc[i^1] and lo32(d^k)·hi32(d^k) to acc[i] (k the secret
;; word at 8(s+i)). Toggling bit 32 of work 1 in stripe 0 (span byte 12) and in stripe 10 (span byte 652) cancels in
;; both sums when the two words' lo32(d^k) agree and their bit-32s differ — the secret words at 8 and 88 allow it
;; with printable text: (ctext "b" "c") and (ctext "c" "b") differ at text bytes 11 and 651 and hash to the same 128
;; bits (7c4408d3…e67c4b72, computed over a transcription of xxhash.vs; size-classes.md §5). Their map holds a
;; COLLISION node (hamt.vs make_collision_node_kv): a write to either key path-copies root, top node AND the
;; collision node — three blocks — where a non-colliding pair (ctext "b" "b") / (ctext "c" "c") copies two.
;; DEFECT FOUND (not this file's to fix, size-classes.md §5): hamt.vs node_collect — hm_keys / hm_vals, so `keys`,
;; `vals`, `seq`, `=`, printing — has no collision arm and walks a collision node's hash and entries as child slots
;; (MEASURED: a memory fault at 0x2e2e2f33, a key's "...." bytes + 261). So nothing below enumerates such a map.
(defn dots [n] (apply str (repeat n ".")))
(defn ctext [c11 c651] (str "coll..." "aa00" c11 "xyz" (dots 632) "%y^Z" c651 "xyz" (dots 144)))
(def KA (ctext "b" "c"))
(def KB (ctext "c" "b"))
(def KC (ctext "b" "b"))
(def KD (ctext "c" "c"))
(def blob-size 12000)
(def blob-base (apply str (repeat blob-size "x")))
(defn blob [i] (str blob-base i))
(defn blob-of? [s i]
  (and (string? s) (= (+ blob-size (count (str i))) (count s)) (= (str i) (subs s blob-size))))
(defn c15-alloc-bytes [] (nth (js/kr.alloc_c15_audit) 2))
(defn c15-pages [] (nth (js/kr.alloc_c15_audit) 0))

(deftest colliding-keys-share-a-collision-node
  (is (= 799 (count KA) (count KB)))
  (is (not= KA KB))
  (let [m (assoc (assoc {} KA 1) KB 2)
        n (assoc (assoc {} KC 1) KD 2)]
    (is (= [2 1 2 nil] [(count m) (get m KA) (get m KB) (get m KC)]))
    (testing "a write to a colliding key supersedes the collision node too: root, top node, collision node"
      (is (= [0 0 3 0 0 0] (st m (assoc m KA 3)))))
    (testing "the control pair: root and one node"
      (is (= [0 0 2 0 0 0] (st n (assoc n KC 3)))))
    (testing "a dissoc out of the collision node"
      (let [m2 (assoc (assoc {} KA 1) KB 2)
            m3 (dissoc m2 KB)]
        (is (= [0 0 3 0 0 0] (st m2 m3)))
        (is (= [1 1 nil] [(count m3) (get m3 KA) (get m3 KB)]))))))

(deftest an-atom-churned-through-a-collision-node
  ;; fresh blobs written at the two colliding keys: each replaced blob, root, top node and collision node is released
  ;; when the commit drops the old value (the epoch-gated flush) — the churn runs in units, each followed by a flush
  (let [a (atom {})
        in-unit (fn [f] (let [m (vs.core/rt-unit-begin)] (f) (vs.core/rt-unit-end m) (js/kr.retire_sweep) nil))]
    (in-unit (fn [] (swap! a assoc KA (blob 0)) (swap! a assoc KB (blob 1))))
    (in-unit (fn [] (dotimes [i 200] (swap! a assoc (if (even? i) KA KB) (blob (+ 2 i))))))
    (let [b0 (c15-alloc-bytes)
          q0 (c15-pages)]
      (dotimes [u 20]
        (in-unit (fn [] (dotimes [j 100] (let [i (+ (* u 100) j)] (swap! a assoc (if (even? i) KA KB) (blob (+ 1000 i))))))))
      (is (= q0 (c15-pages)))
      (is (<= (c15-alloc-bytes) (+ b0 (* 4 blob-size)))))
    (is (= 2 (count @a)))
    (is (blob-of? (get @a KA) 2998))
    (is (blob-of? (get @a KB) 2999))))
