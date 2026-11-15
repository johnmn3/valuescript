(ns retire-parity-base-test
  (:require [clojure.test :refer [deftest is testing]]))

;; The retire's JS VALUE CONTRACT, clause by clause, against its wasm twin (vs/src/vs/kernel/wasm/retire.vs) — the
;; half of the parity tests that runs on the committed builder. Every clause here reads the twin through the receipt
;;   (js/kr.retire_diff_stats old new keep) -> [emitted refused-frees candidates inconclusive overflow released]
;; Every case builds its own fresh trees (computed arguments only — a literal constant is never handed to it).
;; The clauses that need the new rows (retire_collect, the epoch ring) are in retire_parity_test.vs.
;;
;; SINCE THE ATOM-DOMAIN TALLY (2026-10-20) THE DIFF FREES NOTHING: the blocks the twin released are its CANDIDATES,
;; and the tally frees a block when its last holder lets go (the commit's drop, the epoch-gated flush). So every receipt
;; reads (rc n) = [0 0 n 0 0 0]: n the twin's count for the nodes; a VALUE is never a candidate (the owned-blob arm is
;; deleted: a blob goes when its last holder lets go); and with the scan and its budget deleted no diff is inconclusive
;; and the candidate table is unbounded. MEASURED on the Unit E builder: every receipt below as derived. Rewritten
;; 2026-10-21 (atom-domain Unit F, rule 13); the "JS n — twin m" comments keep the derivations of the node counts.
;;
;; THE EXPECTED NUMBERS. Each is what the JS contract names for the same logical diff — vs/src/vs/eve/retire.js at
;; 2cb9afe75^ (its knc arm read the KERNEL layout; its eve arms the eve layout) — adjusted only where
;; vs/docs/reclaim/js-parity.md records a deliberate difference. The comment beside each assertion gives the
;; derivation as "JS n — twin m" and the doc row ([M3], [O2], ...). For maps and sets "JS n" is the knc arm's count
;; (it read the kernel layout, retire.js:634-838); for vectors and lists, which the knc arm never walked, it is the
;; eve arms' count for the same shape (retire.js:470-616), unless a mode is named.
;;
;; LAYOUT FACTS the derivations use (hamt.vs, vec.vs, list.vs headers):
;;   map    — a root block + one bitmap node per level; an entry sits inline in a node until another key shares its
;;            5-bit slot, then both move into a child node. Keys hash by xxh3-128, so a map's shape is fixed by its
;;            keys: each multi-entry shape below is checked first by its whole-tree count (root + every node).
;;   vector — a root, a tail leaf (the last 1-32 elements), a trie of full 32-slot leaves under interior nodes;
;;            shift 0 means the trie is a single leaf.
;;   list   — a root + one node per element.
;;   values — a map / vector slot holds a REFERENCE to the value's own block, shared, cached or interned [O2].

(def blob-size 12000)
(def base-text (apply str (repeat blob-size "x")))
(defn blob [i] (str base-text i))                     ;; one class-15 STRING_LEAF: the one value kind a retire releases
(defn blob-of? [s i]
  (and (string? s)
       (= (+ blob-size (count (str i))) (count s))
       (= (str i) (subs s blob-size))))
(defn vecof [n] (loop [v [] i 0] (if (< i n) (recur (conj v i) (inc i)) v)))
(defn bigvec [n] (loop [t (transient []) i 0] (if (< i n) (recur (conj! t i) (inc i)) (persistent! t))))
(defn table [n] (zipmap (range n) (map (fn [i] (* 10 i)) (range n))))
(defn kmap [ks] (zipmap ks (range 1 (inc (count ks)))))
(defn lst3 [] (list (inc 0) (inc 1) (inc 2)))         ;; a fresh kernel list: root + 3 nodes
(defn st [old new] (js/kr.retire_diff_stats old new))
(defn emitted [s] (nth s 0))
(defn rc [n] [0 0 n 0 0 0])                           ;; a receipt naming n candidates, freeing nothing
(defn whole [m] (nth (st m nil) 2))                   ;; root + every node: the candidates against nil (nothing freed)
(defn churn []                                        ;; reuses released blocks of every class the cases touch
  (doall (map (fn [_] (vecof 32)) (range 40)))
  (doall (map (fn [i] (zipmap [i (+ i 1)] [i i])) (range 200)))
  (doall (map (fn [_] (zipmap (range 40) (range 40))) (range 20))))

;; [A1] retire.js:86-88 (collect: 627-629) — an old root that IS the new root frees nothing; retire.vs:766-767.
(deftest a-shared-root-frees-nothing
  (let [m (kmap [:a :b :c])]
    (is (= [0 0 0 0 0 0] (st m m)))                   ;; JS 0 — twin 0: SAME
    (is (identical? m (dissoc m :zz)))                ;; hm_dissoc answers the input root for an absent key
    (is (= [0 0 0 0 0 0] (st m (dissoc m :zz))))      ;; JS 0 — twin 0: SAME
    (is (= {:a 1 :b 2 :c 3} m))))

;; [O1] retire.js:113-116 — an old root that is no collection is "Leaf or unknown — free this block directly"; the
;; twin sends it to the value arm (retire.vs:768-771 -> 385-390): released only as an owned blob nothing reaches.
(deftest a-non-collection-root
  (testing "a cached int box, a fresh short string, a keyword"
    (is (= 0 (emitted (st 5 6))))                     ;; JS 1 (the box freed) — twin 0 [O1]
    (is (= 0 (emitted (st (str "ab" (inc 0)) nil))))  ;; JS 1 — twin 0 [O1]
    (is (= 0 (emitted (st :kk nil))))                 ;; JS 1 — twin 0 [O1]
    (is (= 100 (+ 50 50)))
    (is (= :kk (keyword "kk"))))
  (testing "an owned blob against nil"
    (is (= (rc 0) (st (blob 1) nil))))                ;; JS 1 — twin 1 — now 0: a value is never the diff's [O1]
  (testing "an owned blob the new value holds"
    (let [b (blob 2)
          s (st b (zipmap [:k] [b]))]
      (is (= (rc 0) s))                               ;; JS 1 (freed whatever new holds) — twin 0, a candidate reached — now no candidate [K3]
      (churn)
      (is (blob-of? b 2)))))

;; [M1] a map against nil: the knc arm pushes every node and the root (retire.js:743-793) and every value block it
;; supersedes (retire.js:710-726, 724); the twin the nodes and the root (retire.vs:585-604).
(deftest a-whole-map-against-nil
  (is (= (rc 1) (st (zipmap [] []) nil)))      ;; empty: a root whose child slot is inactive — JS 1 (791-792) — twin 1: SAME
  (is (= 2 (whole (kmap [:a]))))                      ;; root + one node — JS 3 (+ the box of 1) — twin 2 [O2]
  (is (= 2 (whole (kmap [:a :b :c])))))               ;; three slots, still one node — JS 5 — twin 2 [O2]

;; [M2] a single-node map edited: the root and its only node are path-copied, so both die (retire.js:787-793 <->
;; retire.vs:596-604); the knc arm also pushes a superseded value block (retire.js:734-739), the twin never [O2].
(deftest single-node-map-edits
  (testing "replace"
    (let [m (kmap [:a :b :c]) m2 (assoc m :b 20) s (st m m2)]
      (is (= (rc 2) s))                        ;; JS 3 (root, node, the box of 2) — twin 2 [O2]
      (churn)
      (is (= {:a 1 :b 20 :c 3} m2))))
  (testing "add a key"
    (let [m (kmap [:a :b :c]) m2 (assoc m :d 4) s (st m m2)]
      (is (= (rc 2) s))                        ;; JS 2 (nothing superseded) — twin 2: SAME
      (churn)
      (is (= {:a 1 :b 2 :c 3 :d 4} m2))))
  (testing "dissoc"
    (let [m (kmap [:a :b :c]) m2 (dissoc m :b) s (st m m2)]
      (is (= (rc 2) s))                        ;; JS 3 (+ the removed box) — twin 2 [O2]
      (churn)
      (is (= {:a 1 :c 3} m2))))
  (testing "dissoc the last entry: the new root has no node"
    (let [m (kmap [:a]) m2 (dissoc m :a) s (st m m2)]
      (is (= (rc 2) s))                        ;; JS 3 — twin 2 [O2]
      (is (= 0 (count m2)))))
  (testing "a new value of another kind: the old tree dies whole"
    (is (= (rc 2) (st (kmap [:a]) 5)))         ;; JS 3 (2 nodes + the box) — twin 2 [A3]
    (is (= (rc 2) (st (kmap [:a]) (vecof 3)))))) ;; JS 3 — twin 2 [A3]

;; [M3] a path copy frees the old root and the old path, and skips every subtree the new map shares
;; (retire.js:765-776 / 337-358 <-> retire.vs:495-511, 587).
(deftest a-path-copy-frees-the-path-and-skips-shared-subtrees
  ;; keys 0 and 31 share their first 5-bit slot and 1 does not, so {0 31 1} is root R, node N (1 inline, one child
  ;; slot) and child C (0 and 31) — the whole-tree counts say so first
  (is (= 2 (whole (zipmap [0 1] [0 10]))))            ;; R + N
  (is (= 3 (whole (zipmap [0 31] [0 310]))))          ;; R + N + C
  (is (= 3 (whole (zipmap [0 31 1] [0 310 10]))))     ;; R + N + C
  (testing "assoc 1 (inline in N): R and N die, C is shared"
    (let [m (zipmap [0 31 1] [0 310 10]) m2 (assoc m 1 :x) s (st m m2)]
      (is (= (rc 2) s))                        ;; JS 3 (R, N + the box of 10) — twin 2 [M3][O2]
      (churn)
      (is (= {0 0 31 310 1 :x} m2))))
  (testing "assoc 31 (in C): R, N and C die"
    (let [m (zipmap [0 31 1] [0 310 10]) m2 (assoc m 31 :x) s (st m m2)]
      (is (= (rc 3) s))                        ;; JS 4 (R, N, C + the box of 310) — twin 3 [M3][O2]
      (churn)
      (is (= {0 0 31 :x 1 10} m2))))
  (testing "dissoc 31: C keeps one entry (hamt.vs never pulls an entry up), so R, N and C are path-copied"
    (let [m (zipmap [0 31 1] [0 310 10]) m2 (dissoc m 31) s (st m m2)]
      (is (= (rc 3) s))                        ;; JS 4 — twin 3 [M3][M10][O2]
      (churn)
      (is (= {0 0 1 10} m2))))
  (testing "a 300-entry table: the path is as long both ways and far shorter than the tree"
    (let [w  (whole (table 300))
          w2 (whole (assoc (table 300) 7 :x))
          p1 (let [m (table 300)] (nth (st m (assoc m 7 :x)) 2))
          p2 (let [m (table 300)] (nth (st (assoc m 7 :x) m) 2))
          m  (table 300)
          m2 (assoc m 7 :x)
          s  (st m m2)]
      (is (= p1 p2))                                  ;; a path copy replaces each node of the path one for one
      (is (= w w2))                                   ;; so a replace keeps the node count
      (is (<= 2 p1))                                  ;; at least R and the root node
      (is (< p1 w))                                   ;; every shared subtree skipped [M3]
      (is (= (rc p1) s))
      (churn)
      (is (= :x (get m2 7)))
      (is (= 300 (count m2)))
      (is (every? (fn [i] (= (* 10 i) (get m2 i))) (remove (fn [i] (= i 7)) (range 300)))))))

;; [M5] SPLIT: an inline entry whose slot is a CHILD in the new node was pushed down; its value lives on there and
;; is never nominated (retire.js:737, 244, 871 <-> retire.vs:536).
(deftest the-split-guard
  (is (= 2 (whole (zipmap [0 1] [0 10]))))            ;; 0 and 1 inline in one node
  (is (= 3 (whole (zipmap [0 31] [0 310]))))          ;; 31 shares 0's slot
  (let [b  (blob 3)
        m  (zipmap [0 1] [b 10])
        m2 (assoc m 31 :x)                            ;; 0 moves down with 31 into a new child
        s  (st m m2)]
    ;; JS 2 (R, N; the value of 0 skipped) — twin 2, and 2 candidates: the blob is not even nominated (without the
    ;; guard it would be a third candidate, kept only by the scan of m2)
    (is (= (rc 2) s))
    (churn)
    (is (blob-of? (get m2 0) 3))
    (is (= 10 (get m2 1)))
    (is (= :x (get m2 31)))))

;; [O2] a replaced or removed VALUE: the knc arm pushes the superseded value block whatever it is
;; (retire.js:710-726, 734-739); the twin nominated an owned blob only (retire.vs:385-390) and released it when the scan
;; of what stays live did not reach it; since the tally a value is never a candidate.
(deftest a-replaced-value-is-never-a-candidate
  (testing "a blob replaced"
    (let [m (zipmap [:k] [(blob 4)]) m2 (assoc m :k 7) s (st m m2)]
      (is (= (rc 2) s))                               ;; JS 3 (root, node, the blob) — twin 3 — now 2: never the blob
      (churn)
      (is (= {:k 7} m2))))
  (testing "a blob dissoc'd"
    (let [m (zipmap [:k :j] [(blob 5) 1]) m2 (dissoc m :k) s (st m m2)]
      (is (= (rc 2) s))                               ;; JS 3 — twin 3 — now 2: never the blob
      (churn)
      (is (= {:j 1} m2))))
  (testing "a short string replaced"
    (let [m (zipmap [:k] [(str "ab" (inc 0))]) m2 (assoc m :k 7) s (st m m2)]
      (is (= (rc 2) s))))                      ;; JS 3 — twin 2 [O2]
  (testing "one blob at two keys, one of them replaced"
    (let [b (blob 6) m (zipmap [:a :b] [b b]) m2 (assoc m :a 7) s (st m m2)]
      ;; JS 3 (the shared block freed: a use-after-free at :b) — twin 2, the blob a third candidate the scan of m2
      ;; found alive [O3] — now 2 candidates, root and node
      (is (= (rc 2) s))
      (churn)
      (is (blob-of? (:b m2) 6)))))

;; [O4] a collection VALUE is never recursed into: the knc arm diffed a nested map positionally (retire.js:721-722;
;; the eve arms every compound value, 145-158 / 848-856); the twin leaves its nodes to whatever else holds it
;; (retire.vs:51-53, 380-384).
(deftest a-collection-value-is-never-recursed-into
  (let [inner (zipmap [:a] [1])
        m     (zipmap [:k] [inner])
        m2    (assoc m :k (zipmap [:b] [2]))
        s     (st m m2)]
    (is (= (rc 2) s))                          ;; JS 5 (R, N, inner's root and node, its box) — twin 2 [O4]
    (churn)
    (is (= {:a 1} inner))
    (is (= {:k {:b 2}} m2))))

;; [V1] a vector against nil: the eve arm freed the root, the tail, every trie node and every value block
;; (retire.js:482-505, 512-552); the twin the nodes (retire.vs:661-722 with no new vector).
(deftest a-whole-vector-against-nil
  ;; 100 elements: tail 4, trie 96 = three leaves under one interior (shift 5): 6 nodes
  (is (= (rc 6) (st (vecof 100) nil))))       ;; JS 106 (+ 100 value blocks) — twin 6 [V1][O2]

;; [V2] a vector replaced by a vector: the eve arm freed the old ROOT only — "this walker has no per-node sharing
;; diff" (retire.js:470-481) — and the knc arm nothing (retire.js:831-837); the twin pairs the tail and the trie
;; positionally (retire.vs:714-722) and releases what the new vector does not share.
(deftest a-vector-edit-frees-the-old-path
  (testing "conj into the tail of 40: root and tail die, the trie leaf is shared"
    (let [v (vecof 40) w (conj v 40) s (st v w)]
      (is (= (rc 2) s))                        ;; JS 1 — twin 2 [V2]
      (churn)
      (is (= (vecof 41) w))))
  (testing "assoc into the trie of 100: root, interior, leaf 0"
    (let [v (vecof 100) w (assoc v 5 :x) s (st v w)]
      (is (= (rc 3) s))                        ;; JS 1 — twin 3 [V2]
      (churn)
      (is (= :x (nth w 5)))
      (is (= 99 (nth w 99)))
      (is (= 6 (nth w 6)))))
  (testing "assoc into the tail of 100: root and tail"
    (let [v (vecof 100) w (assoc v 98 :x) s (st v w)]
      (is (= (rc 2) s))                        ;; JS 1 — twin 2 [V2]
      (churn)
      (is (= :x (nth w 98)))
      (is (= 5 (nth w 5)))))
  (testing "two equal vectors built apart share no block: root, tail AND trie leaf die"
    (let [v (vecof 40) w (conj (vecof 40) 40) s (st v w)]
      (is (= (rc 3) s))                        ;; JS 1 (identity, never equality) — twin 3 [V2][A1]
      (churn)
      (is (= (vecof 41) w)))))

;; [V3] a SHAPE CHANGE — another height, the tail pushed into the trie, fewer elements: no position is paired; the
;; old root, the old tail and the old trie's right edge are candidates and the scan of the new vector keeps what it
;; still holds (retire.vs:673-707, 635-659). JS: the root only (retire.js:477-481).
(deftest a-vector-shape-change
  (testing "a tail push into a two-leaf trie (96 -> 97)"
    (let [v (vecof 96) w (conj v 96) s (st v w)]
      ;; candidates: root, interior — the FULL old tail was pushed into the new trie (alive, never a candidate) and
      ;; leaf 1 is shared (retire.vs THE VECTOR ARM, positional: L21 K1; the scan-settled twin nominated 4)
      (is (= (rc 2) s))                        ;; JS 1 — twin 2 (root, interior) [V3]
      (churn)
      (is (= (vecof 97) w))))
  (testing "a new height (64 -> 65): the old trie leaf and the old tail become the two leaves of a new interior"
    (let [v (vecof 64) w (conj v 64) s (st v w)]
      (is (= (rc 1) s))                        ;; JS 1 — twin 1: SAME count [V3]; K1: the root the one candidate
      (churn)
      (is (= (vecof 65) w))))
  (testing "a new height past a full interior (1056 -> 1057)"
    (let [v (vecof 1056) w (conj v 1056) s (st v w)]
      (is (= (rc 1) s))                        ;; JS 1 — twin 1: SAME count [V3]; K1: the root the one candidate
      (churn)
      (is (= 1057 (count w)))
      (is (= 1023 (nth w 1023)))
      (is (= 1056 (nth w 1056)))))
  (testing "a pop that moves the last trie leaf to the tail (33 -> 32)"
    (let [v (vecof 33) w (pop v) s (st v w)]
      (is (= (rc 2) s))                        ;; JS 1 — twin 2 (root, the one-element tail) [V3]; K1: both candidates
      (churn)
      (is (= (vecof 32) w))))
  (testing "a pop that clones the tail (40 -> 39): the trie leaf is shared"
    (let [v (vecof 40) w (pop v) s (st v w)]
      (is (= (rc 2) s))                        ;; JS 1 — twin 2 (root, tail) [V3]; K1: both candidates
      (churn)
      (is (= (vecof 39) w))))
  (testing "an unrelated shorter vector (100 vs 10)"
    (let [s (st (vecof 100) (vecof 10))]
      ;; any other shrink is no lineage K1 pairs: the old root only — a slice may share leaves at shifted positions
      ;; (leak over UAF, named; the twin before K1 released the right edge: root, tail, interior, leaf 2) [V4]
      (is (= (rc 1) s)))))                     ;; JS 1 — twin 1: SAME [V3][V4]

;; [V5] an emptied vector holds no node, so it is no shape change: the old tail and trie die whole
;; (retire.vs:692-698). JS: the root only, the new value being a vector (retire.js:477-481).
(deftest an-emptied-vector
  (is (= (rc 3) (st (vecof 60) []))))          ;; JS 1 — twin 3 (root, tail, trie leaf) [V5]

;; [V6] a value in a vector slot: the positional arm nominates a replaced owned blob (retire.vs:627-630); the shape
;; change arm nominates nodes only, so a blob popped off stays allocated — a leak, never a release.
(deftest values-in-vector-slots
  (testing "a blob in the tail replaced"
    (let [b (blob 7) v (conj (vecof 10) b) w (assoc v 10 7) s (st v w)]
      (is (= (rc 2) s))                               ;; JS 1 — twin 3 (root, tail, blob) — now 2: never the blob [V2][V6]
      (churn)
      (is (= (conj (vecof 10) 7) w))))
  (testing "a blob popped off"
    (let [b (blob 8) v (conj (vecof 10) b) w (pop v) s (st v w)]
      (is (= (rc 2) s))                        ;; JS 1 — twin 2 (root, tail; the blob not nominated) [V6]
      (churn)
      (is (blob-of? b 8))
      (is (= (vecof 10) w)))))

;; [L1] a list against nil: the eve arm freed the header, every cell and every compound value in them
;; (retire.js:574-616); the twin the root and every node (retire.vs:727-754 with no new list).
(deftest a-whole-list-against-nil
  (is (= (rc 4) (st (lst3) nil))))             ;; JS 4 (no compound value) — twin 4: SAME [L1]

;; [L2][L3] a list replaced by a list: the twin's walk stops at the first old node the new list holds
;; (retire.vs:736-753); the scan that could not read through a new list (inconclusive) is deleted. JS: the root only in the collect mode (retire.js:815-819); the immediate walker
;; stopped at the new HEAD alone (retire.js:596-598).
(deftest a-list-replaced-by-a-list
  (testing "conj: the old list is the new list's tail"
    (let [l (lst3) l2 (conj l 0) s (st l l2)]
      (is (= (rc 1) s))                               ;; JS 1 (collect) — twin 1 candidate (the root), now never inconclusive [L2][L3]
      (churn)
      (is (= (list 0 1 2 3) l2))
      (is (= (list 1 2 3) l))))
  (testing "pop: the new list is the old list's tail"
    (let [l (lst3) l2 (pop l) s (st l l2)]
      (is (= (rc 2) s))                               ;; JS 1 (collect) / 2 (immediate) — twin 2 candidates, never inconclusive [L3]
      (churn)
      (is (= (list 2 3) l2)))))

;; [K3] WHAT THE NEW VALUE HOLDS: a new value holding the old version as a VALUE. JS has no reachability step: its
;; positional diff freed the old root and path while the new value still reached them; the twin scans the new value
;; (retire.vs:92-105, 1018-1039).
(deftest a-new-value-that-holds-the-old-version
  (testing "a map holding the old map"
    (let [m (kmap [:x]) m2 (assoc m :prev m) s (st m m2)]
      (is (= [0 0 2 0 0 0] s))                        ;; JS 2 — twin 0, both candidates reached [K3]
      (churn)
      (is (= {:x 1 :prev {:x 1}} m2))))
  (testing "a vector holding the old vector"
    (let [v (vecof 5) w [v] s (st v w)]
      (is (= [0 0 1 0 0 0] s))                        ;; JS 1 — twin 0 [K3]; K1: a shrink, the root the one candidate, kept
      (churn)
      (is (= [[0 1 2 3 4]] w))))
  (testing "a set holding the old map (a program set is a map root: the element is the value)"
    (let [m (kmap [:y]) m2 (assoc m :h (set [m])) s (st m m2)]
      (is (= [0 0 2 0 0 0] s))                        ;; JS 2 — twin 0 [K3][M8]
      (churn)
      (is (= {:y 1 :h #{{:y 1}}} m2)))))

;; [K2] a KEPT version: every candidate its scan reaches stays (retire.vs:1012-1039, 1097-1098, 1115-1116). JS had no
;; kept version: it protected by TIME, the epoch pin [K1].
(deftest a-kept-version-keeps-what-it-reaches
  (testing "kept = the old version: every candidate reached"
    (let [m (table 300) m2 (assoc m 7 :x) s (js/kr.retire_diff_stats m m2 m)]
      (is (= 0 (emitted s)))                          ;; JS: no counterpart — twin 0 [K2]
      (is (<= 2 (nth s 2)))
      (is (= 0 (nth s 3)))
      (churn)
      (is (= 70 (get m 7)))
      (is (= 300 (count m)))))
  (testing "an unrelated kept version: the path named, nothing freed"
    (let [m (table 300) m2 (assoc m 7 :x) s (js/kr.retire_diff_stats m m2 (table 5))]
      (is (<= 2 (nth s 2)))
      (is (= 0 (emitted s)))                          ;; every candidate released before the tally [K2]
      (is (= 0 (nth s 1)))
      (churn)
      (is (= :x (get m2 7)))
      (is (= 2500 (get m2 250))))))

;; [K4] the scan and its budget are deleted: no diff is inconclusive — a new value that is a list, a new vector past the
;; old 32,768-visit budget — and the candidate table is unbounded ([K5]: 2,560 entries before, RT_CAND_CAP)
(deftest no-diff-is-inconclusive-and-the-candidates-are-unbounded
  (testing "a new value that is a list: the old map's root and node"
    (is (= (rc 2) (st (kmap [:a]) (list (inc 0))))))   ;; JS 3 — twin 0, inconclusive before [K4]
  (testing "a new vector past the old scan budget: the root and the tail"
    (let [big (bigvec 40010) w (conj big 1) s (st big w)]
      (is (= (rc 2) s))                               ;; JS 1 — twin 0, inconclusive before [K4]
      (is (= 40010 (count big)))
      (is (= 40009 (nth big 40009)))))
  (testing "a 90,000-element vector against nil: every node"
    ;; tail 16 + 2,812 leaves under 88 shift-5 interiors, 3 shift-10 interiors and a top interior, and the root:
    ;; 1 + 1 + 2,812 + 88 + 3 + 1 = 2,906 (the cap's 2,560 masked the derivation's 88 lowest interiors)
    (let [v (bigvec 90000)]
      (is (= (rc 2906) (st v nil))))))                 ;; JS 92,818 — twin 2,560 (capped) before [K5]

;; [F1] a second release of one block was refused and counted; the diff releases nothing now, and a blob is never a
;; candidate (the owned-blob arm, whose second retire of one blob the descriptor's RETIRED status refused, is deleted)
(deftest a-blob-is-never-released-by-the-diff
  (let [b (blob 9) s1 (st b nil) s2 (st b nil)]
    (is (= (rc 0) s1))                                ;; released before the tally
    (is (= (rc 0) s2))                                ;; refused 1 before the tally [F1]
    (churn)
    (is (blob-of? b 9))))
