(ns retire-size-class-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Atom reclamation across the slab's sixteen size classes (alloc.vs: 0..14 bitmap classes of 4 B … 10,240 B, 15 the
;; coalescing class past 10,240 B). Each deftest churns an atom whose structure or values live in named classes, after
;; a warm-up that has displaced the atom's initial value (an atom marks its initial value, and the retire keeps what
;; the mark reaches), and reads the allocator's census before and after: a class whose blocks the retire releases
;; stays at its high-water mark — no growth in live blocks, at most one region (a transient block meeting the mark).
;; Each then reads its atom back in full. vs/docs/reclaim/size-classes.md maps
;; every scenario to the classes it allocates, with the block sizes, and records the BASE numbers.
;;   (js/kr.alloc_class_audit) — 32 entries: [0..14] live blocks of classes 0-14 (bitmap counts), [15] 0 (class 15 is
;;                                `alloc_c15_audit`'s), [16..31] the 1 MB regions classes 0-15 own
;;   (js/kr.retire_diff_stats old new) — the diff's receipt [emitted refused candidates inconclusive overflow released]:
;;                                with a new value named, the blocks of old's own the write SUPERSEDED are its candidates
;;                                (field 2) and nothing is emitted
;;   (js/kr.retire_collect old new) — the blocks the diff itself would release: 0 with a new value named; nothing is freed
;; Since the atom-domain tally (2026-10-20) the diff frees nothing: a block is freed when its last holder lets go (a
;; commit drops what the old value held, the epoch-gated flush frees what reached zero) — the release the churn deftests
;; measure. Rewritten against it 2026-10-21 (rule 13): the single-write clauses read what a write SUPERSEDES (the same
;; counts the walker released), a nested write's inner versions are released with the outer path (the walker kept them).
;;   (js/kr.memory_pages) — the linear memory's size in 64 KB pages
;; What the retire never releases, BY DESIGN (retire.vs VALUE OWNERSHIP): a value below class 15 (a box, a string, a
;; keyword) and a collection held as a value (a nested map's inner versions). What the WRITE PATH leaks, measured at
;; BASE 948192b9 and not the retire's (size-classes.md §3, findings): a map write's minted key (kmap.vs tkn / tks keep
;; their staging block, program-runtime.wat $passoc never frees the key leaf: 2 blocks a write, classes 3/4, class 8
;; for an 800-B key), a vector assoc's 288-B staging ($pvassoc, class 6), and one 32-B block a `pop`. Those classes
;; are held under the leak's own rate (an upper bound, which a fix of the leak still meets), never asserted flat.

(defn audit [] (js/kr.alloc_class_audit))
(defn live [au c] (nth au c))
(defn regions [au c] (nth au (+ 16 c)))
(defn collect [old new] (js/kr.retire_collect old new))
(defn superseded [old new] (nth (js/kr.retire_diff_stats old new) 2))
(defn pages [] (js/kr.memory_pages))

(defn ldiff [x y] (mapv (fn [c] (- (live y c) (live x c))) (range 15)))
(defn rdiff [x y] (mapv (fn [c] (- (regions y c) (regions x c))) (range 16)))
;; one audit's own blocks (its vector, the boxes of its numbers): the first audit is live in the second
(defn audit-cost [] (let [x (audit) y (audit)] (ldiff x y)))
;; warm!, one unmeasured churn! (first-time fills — the small-int box cache boxes each number below 4,096 the first
;; time it is seen, ~1,700 32-B blocks over a first 2,000-write loop at BASE — belong to no churn), then churn!
;; measured: per-class live growth less one audit's own, regions claimed, pages
(defn churn-growth [warm! churn!]
  (warm!)
  (churn!)
  (let [cost (audit-cost)
        p0 (pages)
        a0 (audit)]
    (churn!)
    (let [a1 (audit)
          p1 (pages)]
      [(mapv - (ldiff a0 a1) cost) (rdiff a0 a1) (- p1 p0)])))
(defn grown [g c] (nth (nth g 0) c))
(defn claimed [g c] (nth (nth g 1) c))
;; the classes whose blocks the retire releases: no live growth (2 blocks of slack) — a leak of one block a write would
;; read in the thousands — and at most one region (a transient block that meets a class's high-water mark)
;; A class's claim is read in PAGES: the census counts a region's sub-pages (alloc.vs alloc_census, L03 C35), and a
;; region holds 16, 4 or 1 of them (64 KB, 256 KB, 1 MB — graduated per instance, U5), so one region is at most 16 pages
;; (pages-within? bounds the bytes). MEASURED (the Unit E builder): a 200-entry map's churn met class 6's high-water mark
;; with one region of four 256-KB pages, its live blocks flat
(def one-region 16)
(defn flat? [g classes] (every? (fn [c] (and (<= (grown g c) 2) (<= (claimed g c) one-region))) classes))
;; classes 0-2 (4, 8, 16 B): no allocation site a program reaches (size-classes.md §1) — never a block, never a region
(defn untouched? [g] (every? (fn [c] (and (= 0 (grown g c)) (= 0 (claimed g c)))) [0 1 2]))
;; the linear memory over the measured pass: within what the scenario keeps by design or leaks by rate (KiB) in whole
;; 1 MB regions, plus one region for each of the n classes that grow (each claims its own) and one for a transient
;; block — a class the retire releases claims none
(defn pages-within? [g kib n] (<= (nth g 2) (* 16 (+ 1 n (quot (+ kib 1023) 1024)))))
(def node-classes [7 8 9 10 11 12 13 14])
(def boxes-noise 64)   ;; class 3: the audits' own number boxes (values >= 4,096 are boxed through a memo)

;; values of classes 3-6, made once and held by the pool: the retire must keep every one (VALUE OWNERSHIP)
(def boxes (mapv (fn [i] (+ 100000 i)) (range 8)))                       ;; INT32 box, 32 B: class 3
(def shorts (vec (concat (map (fn [i] (str "s" i)) (range 4))                ;; STRING_LEAF 24 + 2 B: class 4
                         (map (fn [i] (keyword (str "kw" i))) (range 4)))))   ;; a keyword block 24 + 4 B: class 4
(def mids (mapv (fn [i] (str (apply str (repeat 60 "m")) i)) (range 8)))  ;; 24 + 61 B: class 5
(def longs (mapv (fn [i] (str (apply str (repeat 200 "l")) i)) (range 8))) ;; 24 + 201 B: class 6
(def pool (vec (concat boxes shorts mids longs)))
(defn pv [i] (nth pool (mod i 32)))

;; ── classes 3-14: a vector refilled from empty walks its tail leaf through every class 7-14 ────────────────────────
;; vec.vs alloc_vec_leaf sizes a tail exactly, 265 + 256·n B: 1 slot class 7 (576), 2 class 8 (832), 3 class 9
;; (1,088), 4-5 class 10 (1,600), 6-7 class 11 (2,112), 8-11 class 12 (3,200), 12-15 class 13 (4,224), 16-32 class 14
;; (10,240); every conj copies the root (785 B, class 8); at 33 the full tail becomes the trie's first leaf (class 14).
;; Each round: 40 statement conj-swaps of pool values, then (reset! a base). A loop/recur with the write as a statement:
;; at BASE a `dotimes` whose body ends in a value (an `if`, a `when`) mints a 32-B block an iteration, and entering a
;; nested `dotimes` one or two — the loop's own, never the atom's.
(def base [])
(defn refill! [a rounds]
  (loop [r 0 j 0]
    (when (< r rounds)
      (if (= j 40)
        (do (reset! a base) (recur (inc r) 0))
        (do (swap! a conj (pv (+ r j))) (recur r (inc j)))))))

(deftest a-vector-refill-walks-its-tail-through-classes-7-to-14
  (let [a (atom base)
        g (churn-growth (fn [] (refill! a 20)) (fn [] (refill! a 100)))]
    (println "  vector refill x100 (40 conj + reset!):" g)
    (testing "the released classes stay at their high-water mark"
      (is (flat? g node-classes))
      (is (flat? g [4 5 6]))
      (is (<= (grown g 3) boxes-noise))
      (is (untouched? g))
      (is (pages-within? g 0 0)))
    (testing "the last refill reads back whole, every pool value intact"
      (dotimes [j 37] (swap! a conj (pv (+ 7 j))))
      (is (= (mapv (fn [j] (pv (+ 7 j))) (range 37)) @a))
      (is (= (mapv (fn [i] (+ 100000 i)) (range 8)) boxes))
      (is (= [:kw0 :kw1 :kw2 :kw3] (subvec shorts 4 8)))
      (is (every? (fn [i] (= (str (apply str (repeat 200 "l")) i) (nth longs i))) (range 8)))))
  (testing "what one conj supersedes, at each size: the old root and tail (an empty vector has no tail; at 32 the tail moves into the trie)"
    (let [r (mapv (fn [n] (let [v (vec (map pv (range n)))] (superseded v (conj v (pv n))))) (range 41))]
      (is (= 1 (nth r 0)))
      (is (every? (fn [n] (= 2 (nth r n))) (range 1 32)))
      (is (= 1 (nth r 32)))
      (is (every? (fn [n] (= 2 (nth r n))) (range 33 41))))))

;; ── classes 7-14: HAMT roots and bitmap nodes ──────────────────────────────────────────────────────────────────────
;; hamt.vs: a root is 517 B (class 7); a bitmap node is 269 + 256·children + 16·entries + Σ(8 + key + value) B, a
;; number key 9 B (kmap.vs tkn: [0][f64]) and a value one 256-B ExtCID — 289 B an inline entry. The node an assoc of key
;; 0 path-copies, MEASURED at BASE (some keys share a slot and sit in a child): 1 entry class 7, 2 class 9, 4 class 10,
;; 6 class 11, 9 class 12, 16 class 13, 24 class 14; 200 entries a class-14 top node over a class-11 node, 1,000 two
;; class-14 levels.
(defn map-churn [n writes]
  (let [a (atom (zipmap (range n) (range n)))]
    [a (churn-growth (fn [] (dotimes [i (+ 200 (* 2 n))] (swap! a assoc (rem i n) (pv i))))
                     (fn [] (dotimes [i writes] (swap! a assoc (rem i n) (pv (+ 1 i))))))]))

(deftest map-nodes-of-every-class-under-assoc-churn
  (doseq [n [1 2 4 6 9 16 24 200 1000]]
    (let [[a g] (map-churn n 2000)]
      (println "  map of" n "assoc x2000:" g)
      (testing (str "a map of " n ": nodes released, values kept")
        (is (flat? g node-classes))
        (is (flat? g [5 6]))
        (is (<= (grown g 3) boxes-noise))
        (is (<= (grown g 4) (+ 4000 boxes-noise)))      ;; the write path's minted key, 2 blocks a write (§3)
        (is (untouched? g))
        (is (pages-within? g 250 1))
        (is (= n (count @a)))
        (is (every? (fn [k] (= (pv (+ 1 (+ k (* n (quot (- 1999 k) n))))) (get @a k))) (range (min n 2000))))))))

;; ── class 14: vector trie interiors and leaves; class 8 roots ──────────────────────────────────────────────────────
(deftest a-vector-trie-under-assoc-churn
  (let [a (atom [])
        _ (dotimes [i 1100] (swap! a conj (pv i)))
        g (churn-growth (fn [] (dotimes [i 1200] (swap! a assoc (rem i 1100) (pv (+ 3 i)))))
                        (fn [] (dotimes [i 2000] (swap! a assoc (rem i 1100) (pv (+ 5 i))))))]
    (println "  1,100-element vector, assoc x2000:" g)
    (is (flat? g node-classes))
    (is (<= (grown g 6) (+ 2000 2)))                     ;; $pvassoc's staging, one 288-B block a write (§3)
    (is (<= (grown g 3) boxes-noise))
    (is (untouched? g))
    (is (pages-within? g 563 1))
    (is (= 1100 (count @a)))
    (is (every? (fn [i] (= (pv (+ 5 i)) (nth @a (rem i 1100)))) (range 900 2000))))   ;; the last write at every index
  (testing "one assoc supersedes the root, the two interiors on its path and the leaf"
    (let [v (vec (map pv (range 1100)))
          o (assoc v 5 :x)]
      (is (= 4 (superseded o (assoc o 5 :y)))))))

;; ── sets: a map root flagged, its nodes the map's ──────────────────────────────────────────────────────────────────
(deftest a-set-under-conj-disj-churn
  (let [a (atom (set (range 12)))
        g (churn-growth (fn [] (dotimes [i 200] (swap! a conj (+ 100 (mod i 7))) (swap! a disj (+ 100 (mod i 7)))))
                        (fn [] (dotimes [i 1000] (swap! a conj (+ 100 (mod i 7))) (swap! a disj (+ 100 (mod i 7))))))]
    (println "  12-element set, conj+disj x1000:" g)
    (is (flat? g node-classes))
    (is (<= (grown g 4) (+ 4000 boxes-noise)))
    (is (<= (grown g 3) boxes-noise))
    (is (untouched? g))
    (is (pages-within? g 250 1))
    (is (= (set (range 12)) @a))))

;; ── class 15: big strings, the owned-blob rule ─────────────────────────────────────────────────────────────────────
;; a STRING_LEAF past 10,216 B goes to a class-15 coalescing page; written inside the swap it is the atom's own, and the
;; retire releases it once the scan of what stays live does not reach it
(def blob-size 12000)
(def blob-base (apply str (repeat blob-size "x")))
(defn blob [i] (str blob-base i))
(defn blob-of? [s i]
  (and (string? s) (= (+ blob-size (count (str i))) (count s)) (= (str i) (subs s blob-size))))

(deftest big-strings-are-released-and-their-pages-reused
  (let [a (atom {})
        g (churn-growth (fn [] (dotimes [i 400] (swap! a assoc (mod i 8) (blob i))))
                        (fn [] (dotimes [i 2000] (swap! a assoc (mod i 8) (blob (+ 400 i))))))]
    (println "  8 big strings, assoc x2000:" g)
    (is (flat? g node-classes))
    (is (<= (claimed g 15) 0))
    (is (untouched? g))
    (is (pages-within? g 625 2))                           ;; building (str base i): 2 class-3 + 2 class-4 blocks; the key
    (is (= 8 (count @a)))
    (is (every? (fn [k] (blob-of? (get @a k) (+ 400 (+ 1992 k)))) (range 8)))))

;; ── nested: a map of vectors of maps ───────────────────────────────────────────────────────────────────────────────
;; (swap! a assoc-in [k j :n] v) path-copies the inner map (root 517 B class 7, a 2-entry node 835 B class 9), the
;; inner vector (root 785 B class 8, its tail: `mapv` built it linearly, a 4-slot leaf 1,289 B class 10) and the outer
;; map (root class 7, one or two nodes). Under the tally every one of them is released: the superseded outer node drops
;; its holds of the inner versions, and those reach zero too (the retire walker released the OUTER path only and kept the
;; inner versions, VALUES it never recursed into: 4 blocks a write, classes 7-10 — MEASURED flat on the Unit E builder).
(defn inner [k j] {:n (* 10 k) :t j})
(def nested0 (zipmap (range 16) (map (fn [k] (mapv (fn [j] (inner k j)) (range 3))) (range 16))))
;; the 48 paths, made once (a path literal per write would add its own vector: root and three leaves)
(def paths (vec (for [k (range 16) j (range 3)] [k j :n])))
(defn path [i] (nth paths (+ (* 3 (rem i 16)) (rem i 3))))

(deftest a-nested-map-releases-its-outer-path-only
  (let [a (atom nested0)
        g (churn-growth (fn [] (dotimes [i 300] (swap! a assoc-in (path i) (pv i))))
                        (fn [] (dotimes [i 1000] (swap! a assoc-in (path i) (pv (+ 1 i))))))]
    (println "  nested map, assoc-in x1000:" g)
    (testing "the outer path and the inner versions are released: classes 6-14 stay at their high-water mark"
      (is (flat? g [6 7 8 9 10 11 12 13 14]))
      (is (untouched? g))
      (is (pages-within? g 5100 7)))                       ;; the inner versions, the staging and the keys: ~5.1 KiB a write
    (testing "every inner map reads back"
      (is (= 16 (count @a)))
      (is (every? (fn [i] (= (pv (+ 1 i)) (get-in @a (path i)))) (range 952 1000)))
      (is (every? (fn [k] (every? (fn [j] (= j (get-in @a [k j :t]))) (range 3))) (range 16)))))
  (testing "one assoc-in supersedes the outer root and node; the diff never walks into the inner versions"
    (let [m (assoc-in nested0 [0 1 :t] 9)
          r (superseded m (assoc-in m [0 0 :n] :x))]
      (is (= 2 r)))))

;; ── lists: never read through ──────────────────────────────────────────────────────────────────────────────────────
;; list.vs: a root 517 B (class 7), a node 517 + the value's bytes (class 7 for a number). The scan cannot read a list
;; (its values are inline copies), so a list atom's write releases nothing — by design (leak over UAF).
(deftest a-list-atom-releases-nothing
  (let [a (atom (list 1 2 3))
        g (churn-growth (fn [] (dotimes [i 50] (swap! a conj 0) (swap! a pop)))
                        (fn [] (dotimes [i 500] (swap! a conj (mod i 50)) (swap! a pop))))]
    (println "  3-element list, conj+pop x500:" g)
    (is (<= (grown g 7) (+ 1500 2)))                     ;; a conj's root and node, a pop's root, all kept
    (is (<= (grown g 3) (+ 500 boxes-noise)))            ;; a pop's 32-B block (§3)
    (is (flat? g [8 9 10 11 12 13 14]))
    (is (untouched? g))
    (is (pages-within? g 860 2))
    (is (= '(1 2 3) @a)))
  (is (= 0 (let [l (list 1 2 3)] (collect l (conj l 0))))))

;; ── HAMT collision nodes (retire_size_class_line_test.vs has the construction) ─────────────────────────────────────
;; two 799-byte string keys whose xxh3_128 collide: their entries share one collision node (293 + 2·(8 + 800 + 256)
;; = 2,421 B, class 12) under a one-child top node (525 B, class 7); the minted 800-B key and its staging leak into
;; class 8, 2 blocks a write (§3). hamt.vs node_collect has no collision arm, so nothing here enumerates the map.
(defn dots [n] (apply str (repeat n ".")))
(defn ctext [c11 c651] (str "coll..." "aa00" c11 "xyz" (dots 632) "%y^Z" c651 "xyz" (dots 144)))
(def KA (ctext "b" "c"))
(def KB (ctext "c" "b"))

(deftest a-collision-node-under-churn
  (let [a (atom {})
        g (churn-growth (fn [] (dotimes [i 200] (swap! a assoc (if (even? i) KA KB) (blob i))))
                        (fn [] (dotimes [i 2000] (swap! a assoc (if (even? i) KA KB) (blob (+ 200 i))))))]
    (println "  collision node, assoc x2000:" g)
    (is (flat? g [7 9 10 11 12 13 14]))
    (is (<= (grown g 8) (+ 4000 2)))
    (is (<= (claimed g 15) 0))
    (is (untouched? g))
    (is (pages-within? g 3625 3))
    (is (= 2 (count @a)))
    (is (blob-of? (get @a KA) 2198))
    (is (blob-of? (get @a KB) 2199)))
  (testing "a write copies root, top node and collision node"
    (let [m (assoc (assoc {} KA 1) KB 2)
          m2 (assoc m KA 3)]
      (is (= 3 (superseded m2 (assoc m2 KB 4)))))))

(deftest classes-0-to-2-hold-no-region
  ;; size-classes.md §1: no program allocation asks for 16 B or less (every block carries a 16-B type-CID and the
  ;; runtime's $alloc_sized rounds anything up to 64 B into class 4)
  (let [au (audit)]
    (is (= [0 0 0] [(regions au 0) (regions au 1) (regions au 2)]))
    (is (= [0 0 0] [(live au 0) (live au 1) (live au 2)]))))
