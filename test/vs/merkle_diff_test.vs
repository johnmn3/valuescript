;; gaps: MD-G5 · constraints: MD-3/C1 MD-3/C2 (docs/merkle/lanes/MD-build-lanes-2026-10-19.md)
;; vs-test-timeout: 300
(ns merkle-diff-test
  "MD-3 (docs/merkle/lanes/MD-build-lanes-2026-10-19.md §MD-3): vs.merkle/diff-paths equals a naive diff — every key
   of both maps, every index of both vectors, `=` at the leaves — on seeded random edits of random maps, nested maps
   and vector values, in both directions and against a copy rebuilt in another order (a value built apart: only the
   seal can prune there); a kind mismatch is reported at its path; a watch wrapped by vs.merkle/watch-diff receives
   exactly the paths of 1 and of 100 edits, computed only when it asks; and a one-key difference between maps built
   apart reads a path of nodes, not the tree.

   A value whose blocks this slab adopted elsewhere — every child slot naming its child by content, no offset of this
   slab's (B0's M1, 2026-10-24: a slot's INNER_OFFSET is its writer's) — is walked as it is where it was built: the same
   paths, no level compared entry by entry, the same nodes read.

   Paths are compared by `=` (sorted by their printed form), not as set members: a key read back by `keys` can seal
   apart from the literal it equals (measured: [(first (keys {7 :a}))] keys a set apart from [7]), so set membership
   would test the runtime's key canonicalization, not the diff."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.merkle :as m]
            [vs.base.bin :as bytes]
            [vs.net.blobs :as walk]))

;; ── a seeded generator (MINSTD: s' = 48271 s mod 2^31 - 1, every product under 2^53) ────────────────────────────────
(defn- rng [seed] (atom (inc (mod seed 2147483646))))
(defn- rnd [r n] (mod (swap! r (fn [s] (mod (* s 48271) 2147483647))) n))

(defn- rkey [r]
  (let [i (rnd r 300)]
    (case (rnd r 4)
      0 i
      1 (keyword (str "k" i))
      2 (str "s" i)
      3 (keyword "ns" (str "q" i)))))

(defn- rscalar [r]
  (case (rnd r 7)
    0 (rnd r 1000)
    1 (str "v" (rnd r 50))
    2 (keyword (str "v" (rnd r 50)))
    3 nil
    4 (= 0 (rnd r 2))
    5 (- (rnd r 100))
    6 (str "é" (rnd r 5))))

;; built by transient reduces, never a lazy `map`: a realized lazy element costs ~12 KB of slab here, and a compiled
;; program frees only what an atom's write replaces (measured, docs/merkle/lanes/MD-3-report-2026-10-19.md)
(defn- rvec [r n] (persistent! (reduce (fn [t _] (conj! t (rscalar r))) (transient []) (range n))))

(declare rmap)
(defn- rval [r depth]
  (let [c (rnd r 10)]
    (cond (and (pos? depth) (< c 2)) (rmap r (rnd r 12) (dec depth))
          (and (pos? depth) (< c 3)) (rvec r (rnd r 80))
          :else (rscalar r))))

(defn- rmap [r n depth] (persistent! (reduce (fn [t _] (assoc! t (rkey r) (rval r depth))) (transient {}) (range n))))

(defn- vedit [r v]
  (let [n (count v) c (rnd r 5)]
    (cond (or (zero? n) (= c 0)) (conj v (rscalar r))
          (= c 1) (pop v)
          (= c 2) (into v (rvec r (rnd r 40)))
          :else (assoc v (rnd r n) (rscalar r)))))

(declare edits)
(defn- edit
  "one random edit of the map mp, its keys drawn from ks (the keys it started with — `keys` costs ~10 KB of slab a key
   here, so it is read once a batch): a key added or replaced, a key removed, or an edit inside a nested map or vector"
  [r mp ks depth]
  (let [c (rnd r 6)]
    (cond (or (empty? ks) (= c 0)) (assoc mp (rkey r) (rval r depth))
          (= c 1) (dissoc mp (nth ks (rnd r (count ks))))
          :else (let [k (nth ks (rnd r (count ks))) v (get mp k)]
                  (assoc mp k (cond (map? v) (edits r v 1 (max 0 (dec depth)))
                                    (vector? v) (vedit r v)
                                    :else (rval r depth)))))))

(defn- edits [r mp n depth]
  (let [ks (vec (keys mp))] (reduce (fn [acc _] (edit r acc ks depth)) mp (range n))))

(defn- rebuild
  "an equal value built apart: each map by persistent assoc from its entries in reverse order, each vector by a
   transient over its elements rebuilt"
  [x]
  (cond (map? x) (reduce (fn [acc e] (assoc acc (key e) (rebuild (val e)))) {} (reverse (vec x)))
        (vector? x) (persistent! (reduce (fn [t e] (conj! t (rebuild e))) (transient []) x))
        :else x))

;; ── the reference: every key of both maps, every index of both vectors, `=` at the leaves (a place whose two values are
;; `=` is passed over before its path is built — a recursion into it would report nothing, and each path is a vector the
;; program never frees)
(defn- naive
  ([a b] (naive a b [] []))
  ([a b path acc]
   (cond
     (and (map? a) (map? b))
     (let [acc (reduce (fn [acc k]
                         (if (contains? b k)
                           (let [x (get a k) y (get b k)] (if (= x y) acc (naive x y (conj path k) acc)))
                           (conj acc (conj path k))))
                       acc (keys a))]
       (reduce (fn [acc k] (if (contains? a k) acc (conj acc (conj path k)))) acc (keys b)))
     (and (vector? a) (vector? b))
     (reduce (fn [acc i]
               (if (and (< i (count a)) (< i (count b)))
                 (let [x (nth a i) y (nth b i)] (if (= x y) acc (naive x y (conj path i) acc)))
                 (conj acc (conj path i))))
             acc (range (max (count a) (count b))))
     (= a b) acc
     :else (conj acc path))))

(defn- agrees? [a b]
  (let [got (m/diff-paths a b)]
    (and (= (sort-by pr-str (naive a b)) (sort-by pr-str got))
         (= (count got) (count (distinct (map pr-str got)))))))

(defn- check [label a b]
  (let [a2 (rebuild a)]
    (is (agrees? a b) (str label ": old → new"))
    (is (agrees? b a) (str label ": new → old"))
    (is (agrees? a2 b) (str label ": old built apart → new"))
    (is (= [] (m/diff-paths a a2)) (str label ": a value and its copy built apart"))))

(deftest random-flat-maps
  (doseq [seed (range 1 21)]
    (let [r (rng seed)
          a (rmap r (+ 20 (rnd r 200)) 0)
          b (edits r a (rnd r 30) 0)]
      (check (str "flat seed " seed) a b))))

(deftest random-nested-maps
  (doseq [seed (range 100 125)]
    (let [r (rng seed)
          a (rmap r (+ 5 (rnd r 40)) 3)
          b (edits r a (rnd r 12) 3)]
      (check (str "nested seed " seed) a b))))

(deftest random-vector-values
  (doseq [seed (range 200 225)]
    (let [r (rng seed)
          v (rvec r (rnd r 1500))
          w (reduce (fn [acc _] (vedit r acc)) v (range (rnd r 12)))]
      (check (str "vector seed " seed) v w)
      (check (str "vector-in-map seed " seed) {:v v :n (count v)} {:v w :n (count v)})))
  (testing "a relaxed vector (subvec) beside its strict equal: compared element by element, same answer"
    (let [v (vec (range 300))]
      (check "subvec" {:s (subvec v 10 250)} {:s (assoc (vec (range 10 250)) 7 :x)})
      (is (= [] (m/diff-paths {:s (subvec v 10 250)} {:s (vec (range 10 250))}))))))

(deftest kinds-and-edges
  (is (= [[:a]] (m/diff-paths {:a {:x 1}} {:a [1]})) "a map against a vector: its path, not descended")
  (is (= [[:a 1]] (m/diff-paths {:a [0 {:x 1}]} {:a [0 #{:x}]})) "a map against a set")
  (is (= [[:a]] (m/diff-paths {:a "s"} {:a {:s 1}})) "a scalar against a map")
  (is (= [[]] (m/diff-paths {:a 1} [1])) "the roots of two kinds")
  (is (= [[]] (m/diff-paths 1 2)))
  (is (= [] (m/diff-paths {:a 0.0} {:a -0.0})) "values that differ by bytes but are `=`")
  (is (= [] (m/diff-paths {:a '(1 2)} {:a [1 2]})) "a list `=` to a vector")
  (is (= [[:a]] (m/diff-paths {:a 1} {:a 1.0})) "1 against 1.0, as Clojure's `=`")
  (is (= [[:a]] (m/diff-paths {:a nil} {})) "a key present with nil against an absent key")
  (testing "keys this ns does not decode: compared by `get`, still exactly"
    (check "exotic" {1.5 1 [1 2] {:x 1} \c 3 ":k" 4 :z 5 #{1} 6} {1.5 2 [1 2] {:x 2} \c 3 ":k" 5 :z 5 #{1} 6 [3] 7})
    (is (= 1 (:fallbacks (m/diff-stats {[1] 1 :a 1} {[1] 2 :a 1}))) "the level compared by get")
    (is (= 0 (:fallbacks (m/diff-stats {[1] 1 :a 1} {[1] 1 :a 2}))) "no fall-back where only decoded keys differ")))

(deftest an-entry-pushed-a-level-down-is-not-a-change
  ;; MEASURED before (valuescript c1a5c28be): one new key whose hash shares a bit position with an inline entry pushes
  ;; that entry into a child node; the walk matched the two sides' entries in a map keyed by their key leaves — binaries,
  ;; which a map keyed by identity then — so the moved key read as changed, twice: 14 of these 39 sizes; aegis's gate
  ;; refused a chat write :claim/extra-change on an earlier write's [:aegis :spent n] (atom.broker CHAT01 2026-12-05)
  (doseq [n (range 1 40)]
    (let [old {:aegis {:spent (into {} (map (fn [i] [(str "nullifier-" i) true]) (range n)))}}
          new (assoc-in old [:aegis :spent (str "nullifier-" n)] true)]
      (is (= [[:aegis :spent (str "nullifier-" n)]] (m/diff-paths old new)) (str "size " n)))))

(deftest watch-receives-exactly-the-paths
  (let [base (into {} (map (fn [i] [(keyword (str "k" i)) {:n i :tags [i (inc i)]}]) (range 1000)))
        a (atom base)
        seen (atom [])]
    (add-watch a :diff (m/watch-diff (fn [k ref old new paths] (swap! seen conj (deref paths)))))
    (testing "one edit"
      (swap! a assoc-in [:k7 :n] -7)
      (is (= [[:k7 :n]] (last (deref seen)))))
    (testing "100 edits in one swap: replaced, nested, added, removed"
      (let [r (rng 9)
            ks (vec (distinct (map (fn [_] (rnd r 500)) (range 400))))
            plan (vec (take 100 ks))
            want (map (fn [i]
                        (case (mod i 4)
                          0 [(keyword (str "k" i))]
                          1 [(keyword (str "k" i)) :tags 1]
                          2 [(keyword (str "k" i)) :n]
                          3 [(keyword (str "new" i))]))
                      plan)]
        (swap! a (fn [mp]
                   (reduce (fn [acc i]
                             (case (mod i 4)
                               0 (dissoc acc (keyword (str "k" i)))
                               1 (assoc-in acc [(keyword (str "k" i)) :tags 1] :t)
                               2 (update-in acc [(keyword (str "k" i)) :n] inc)
                               3 (assoc acc (keyword (str "new" i)) i)))
                           mp plan)))
        (is (= 100 (count (last (deref seen)))))
        (is (= (sort-by pr-str want) (sort-by pr-str (last (deref seen)))))))
    (testing "100 swaps of one edit each: each delivers its own path"
      (let [before (count (deref seen))]
        (doseq [i (range 100)] (swap! a assoc-in [(keyword (str "k" (+ 500 i))) :tags 0] :w))
        (is (= (map (fn [i] [[(keyword (str "k" (+ 500 i))) :tags 0]]) (range 100))
               (drop before (deref seen))))))
    (remove-watch a :diff))
  (testing "the paths are a delay: computed on first deref, not before"
    (let [a (atom {:x 1}) held (atom nil)]
      (add-watch a :lazy (m/watch-diff (fn [k ref old new paths] (reset! held paths))))
      (swap! a assoc :x 2)
      (is (false? (realized? (deref held))))
      (is (= [[:x]] (deref (deref held))))
      (is (true? (realized? (deref held)))))))

(deftest a-path-of-nodes-not-the-tree
  (let [n 5000
        build (fn [ks] (persistent! (reduce (fn [t i] (assoc! t i i)) (transient {}) ks)))
        a (build (range n))
        c (build (reverse (range n)))
        b (assoc c 4321 -1)
        s (m/diff-stats a b)]
    (is (= [[4321]] (:paths s)))
    (is (<= 1 (:nodes s) 5) (str "nodes read for one key between maps built apart: " (:nodes s)))
    (is (= 0 (:nodes (m/diff-stats a c))) "equal maps built apart: the roots' seals agree, no node read")))

;; ── a value adopted elsewhere (B0's M1) ──────────────────────────────────────────────────────────────────────────────
;; The broker adopts a writer's blocks at places of its own: a page at another base (its slots keep the writer's page
;; CID and INNER_OFFSET, which the page table rebases) or a block by its content (eve_block_adopt: a block page of this
;; slab's, each collection child slot a reference by content — page-CID 0, INNER_OFFSET 0, the child's SHA). Either way
;; the raw INNER_OFFSET names no block of this slab, and the walk must ask the kernel's resolver. Here every block of two
;; values is cut as its wire image (vs.base.net.walk/walk-all) and adopted again under its key (rt-block-adopt!): the same
;; entries, at other offsets, every slot by content.

(defn- by-content
  "the value adopted under key (64 hex), read through a slot that names it by content (eve.vs eve_slot_resolve's SHA
   arm; FORMAT.md §2.1: VERSION, ACTIVE and the SHA, no page CID, no offset)"
  [key]
  (let [cps (vs.core/rt-extcid-core) sha-off (vs.core/rt-extcid-sha-off)
        head (-> (vec (repeat sha-off 0))
                 (assoc (vs.core/rt-extcid-version-off) (vs.core/rt-extcid-version))
                 (assoc (vs.core/rt-extcid-flags-off) (vs.core/rt-extcid-f-active)))]
    (is (= cps (+ sha-off (bytes/len (bytes/unhex key)))) "a slot is its head and the SHA")
    (vs.core/rt-slot-value (bytes/to-b64 (bytes/join [(bytes/of-ints head) (bytes/unhex key)])))))

(defn- adopted-copy
  "v's every block adopted again under its key, the copy's root read by content"
  [v]
  (let [w (walk/walk-all v (fn [_] false))]
    (doseq [[k b] (:blocks w)] (is (pos? (vs.core/rt-block-adopt! b k)) "a block adopted under its key"))
    (by-content (:root w))))

(defn- raw-child "the raw INNER_OFFSET of a map root's child slot (@261, hamt.vs ROOT_CHILD_OFF)" [x]
  (bytes/read-u32le (vs.core/rt-block-text-bin (+ (vs.core/rt-addr x) 261 (vs.core/rt-extcid-inner-off)) 4) 0))

(deftest a-value-adopted-elsewhere-is-walked-as-it-is
  (let [build (fn [ks] (persistent! (reduce (fn [t i] (assoc! t i i)) (transient {}) ks)))
        v (persistent! (reduce (fn [t i] (conj! t (str "e" i))) (transient []) (range 300)))
        a {:m (build (range 2000)) :v v :s "same"}
        b {:m (assoc (build (reverse (range 2000))) 1234 -1) :v (conj (assoc v 77 :x) "e300") :s "same"}
        want [[:m 1234] [:v 77] [:v 300]]
        local (m/diff-stats a b)
        a2 (adopted-copy a)
        b2 (adopted-copy b)]
    (is (= (sort-by pr-str want) (sort-by pr-str (:paths local))) "the diff where the values were built")
    (is (= 0 (:fallbacks local)))
    (testing "the copies are the values, at other offsets, every child named by content"
      (is (and (map? a2) (map? b2)))
      (is (not= (vs.core/rt-addr a) (vs.core/rt-addr a2)))
      (is (not= (vs.core/rt-addr b) (vs.core/rt-addr b2)))
      (is (= 0 (raw-child a2) (raw-child b2)) "the adopted roots' child slots carry no offset of this slab")
      (is (= a a2))
      (is (= b b2)))
    (testing "the walk resolves each child through the kernel: the same paths, no fall-back, the same nodes read"
      (let [s (m/diff-stats a2 b2)]
        (is (= (sort-by pr-str want) (sort-by pr-str (:paths s))))
        (is (= 0 (:fallbacks s)) (str "levels compared entry by entry: " (:fallbacks s)))
        (is (= (:nodes local) (:nodes s)) (str "nodes read: " (:nodes s) " adopted, " (:nodes local) " built here"))))
    (testing "one side adopted, the other built here"
      (let [s (m/diff-stats a b2)]
        (is (= (sort-by pr-str want) (sort-by pr-str (:paths s))))
        (is (= 0 (:fallbacks s)))))
    (testing "MD-3's rule on the copies: one key between maps built apart reads a path of nodes"
      (let [s (m/diff-stats (:m a2) (:m b2))]
        (is (= [[1234]] (:paths s)))
        (is (<= 1 (:nodes s) 5) (str "nodes read: " (:nodes s)))
        (is (= 0 (:nodes (m/diff-stats (:m a2) (adopted-copy (build (reverse (range 2000))))))) "equal: no node read")))))

;; ── block-pages (B0's ruling, HEADER-RESTORE-STATUS.md 2026-10-24 1:08 PM ET): the pages a value's blocks live
;; in, node by node — the nodes no value names included (a map's HAMT nodes, a vector's tail and trie), read here from
;; the slots themselves; a page held? answers true for is neither counted nor entered ──────────────────────────────────
(defn- page-at "the PAGE_CID (32 hex) of the 64-B slot at x's block + o" [x o]
  (bytes/hex (vs.core/rt-block-text-bin (+ (vs.core/rt-addr x) o) 16)))
(defn- page-of "the PAGE_CID of x's own block (its reference: vs.core/rt-slot-text)" [x]
  (bytes/hex (bytes/slice (bytes/from-b64 (vs.core/rt-slot-text x)) 0 16)))
(defn- inner-at "the raw INNER_OFFSET of the slot at x's block + o (a value built here: this slab's offset)" [x o]
  (bytes/read-u32le (vs.core/rt-block-text-bin (+ (vs.core/rt-addr x) o (vs.core/rt-extcid-inner-off)) 4) 0))

(deftest block-pages-names-every-block-s-page
  (let [m (persistent! (reduce (fn [t i] (assoc! t i {:i i :s (str "v" i)})) (transient {}) (range 2000)))
        v (persistent! (reduce (fn [t i] (conj! t (str "e" i))) (transient []) (range 300)))
        x {:m m :v v :s "same" :n {:deep [1 2 {:k "z"}]}}
        p (m/block-pages x (fn [_] false))
        ps (set p)]
    (testing "distinct CIDs of 32 hex, the root's first"
      (is (= (count p) (count ps)))
      (is (every? (fn [c] (and (string? c) (= 32 (count c)))) p))
      (is (= (page-of x) (first p))))
    (testing "the nodes no value names: the map's HAMT root node, the vector's tail and trie"
      (is (contains? ps (page-at m 261)) "the map root's child slot (@261)")
      (is (contains? ps (page-at v 273)) "the vector's tail slot (@273)")
      (is (contains? ps (page-at v 337)) "the vector's trie slot (@337)"))
    (testing "every value's block: each entry's value, each tail element (read from the tail's own slots)"
      (is (every? (fn [e] (contains? ps (page-of e))) (vals m)))
      (is (contains? ps (page-of (get-in x [:n :deep 2]))))
      (let [t (inner-at v 273) tl (- (count v) (* 32 (quot (count v) 32)))]
        (is (= 12 tl))
        (is (every? (fn [i] (contains? ps (bytes/hex (vs.core/rt-block-text-bin (+ t 265 (* i (vs.core/rt-extcid-core))) 16))))
                    (range tl)))))
    (testing "a page held? answers true for is neither counted nor entered"
      (is (= [] (m/block-pages x (fn [c] (= c (first p))))) "the root's page held: nothing")
      (is (= [] (m/block-pages x ps)) "every page held: nothing")
      (is (not (contains? (set (m/block-pages x (fn [c] (= c (page-at m 261))))) (page-at m 261)))))
    (testing "the same pages walked twice"
      (is (= p (m/block-pages x (fn [_] false)))))))
