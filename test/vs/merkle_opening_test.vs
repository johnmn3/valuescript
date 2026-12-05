;; vs-test-timeout: 900
(ns merkle-opening-test
  "THE REGION OPENING (atom.broker aegis/docs/extcid-v3/FORMAT.md §2.9; aegis/docs/chat-peer/U2-REGION-OPENING.md §7,
   step 2): vs.merkle/opening cuts from the client's slab the images of the blocks a walk from R₀ and from R₁ enters
   down a write's claimed paths, and vs.merkle/verify-opening checks a write from R₀'s key, R₁'s image, the paths and
   those images alone.

   Rows, at 10 and 10,000 entries (the 1,000,000 rows are merkle_opening_1m_test.vs): a map write (a key added, a key
   replaced) and a vector append (in the tail, past a full tail, past a full root) verify, each answer read from the
   images — the value present, absent with its proof position, the vector's count and tail — and the opening equals the
   swap's graft: its side-1-only blocks are vs.base.net.walk/delta's branch and its side-0-only blocks its retired;
   nested collections (a record appended to a vector in a map, a nullifier in a map in a map); a change off the claimed
   paths, a tampered image, a missing block and a graft that is not the blocks entered are refused by name; the reads
   are counted and no block is faulted in while the broker verifies, and a tree that exists
   only as images (a collision bucket built by hand) verifies; a nullifier's absence is proved and a spent one reads
   present. Each row prints a RESULT line: the opening's blocks and bytes and verify's reads."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.merkle :as m]
            [vs.base.bin :as bytes]
            [vs.base.net.walk :as walk]
            [eve.net.xxh3 :as xxh]))

(defn- build-map [n]
  (persistent! (reduce (fn [t i] (assoc! t (str "k" i) (str "v" i))) (transient {}) (range n))))
(defn- build-vec [n]
  (persistent! (reduce (fn [t i] (conj! t i)) (transient []) (range n))))

(defn- image [v] (vs.core/rt-block-image-bin (vs.core/rt-addr v)))

(defn- faults
  "the slab's page-fault receipts (vs.core/rt-kstat-tier: 1 evictions, 2 reloads, 3 registrations) — a block read
   from the slab that was not resident would move them"
  []
  (let [s (vs.core/rt-kstat-tier)]
    (try [(vs.core/rt-kstat-at s 1) (vs.core/rt-kstat-at s 2) (vs.core/rt-kstat-at s 3)]
         (finally (vs.core/rt-kstat-free s)))))

(defn- detached
  "the opening as fresh binaries, each rebuilt from its hex: the broker's copy of what a client sent"
  [op]
  (into {} (map (fn [kv] [(first kv) (bytes/unhex (bytes/hex (second kv)))])) op))

(defn- verify
  "the broker's verify over a detached copy of the client's opening, its graft lists the client's"
  ([r0 r1 paths o] (verify r0 r1 paths o {:branch (:branch o) :retired (:retired o)}))
  ([r0 r1 paths o graft]
   (m/verify-opening (m/value-band r0) (image r1) paths (detached (:opening o)) graft)))

(defn- result! [what n o v]
  (when (:ok v)
    (is (= (set (keys (:opening o))) (set (concat (:branch (:blocks v)) (:retired (:blocks v)) (:shared (:blocks v)))))
        "verify read exactly the opening's blocks")
    (is (<= (count (:opening o)) (:reads v)) "every read counted"))
  (println (str "RESULT: " what " n=" n " blocks=" (count (:opening o)) " bytes=" (m/opening-bytes (:opening o))
                " reads=" (:reads v) " branch=" (count (:branch o)) " retired=" (count (:retired o))
                " shared=" (count (:shared (:blocks v))) " ok=" (:ok v))))

(defn- tree-keys "every block key of the tree v, its root's included: a whole walk (vs.base.net.walk/walk-all, no cut)" [v]
  (let [w (walk/walk-all v (fn [_] false))] (conj (set (:keys w)) (:root w))))

(defn- graft-of
  "the swap's graft for r0 → r1 by its definition (U2-REGION-OPENING §2a), from two whole walks: branch, the blocks the
   new tree has that the old one does not; retired, the blocks the old tree had that the new one does not"
  [r0 r1]
  (let [a (tree-keys r0) b (tree-keys r1)]
    {:branch (set (remove a b)) :retired (set (remove b a))}))

(defn- side [v path i] (nth (get (:values v) path) i))

(deftest map-write-verifies
  (doseq [n [10 10000]]
    (let [m0 (build-map n)]
      (testing (str "a key added, n=" n)
        (let [m1 (assoc m0 "fresh" "new value") p ["fresh"] o (m/opening* m0 m1 [p]) f0 (faults) v (verify m0 m1 [p] o)]
          (is (= f0 (faults)) "no block faulted in while verifying")
          (is (true? (:ok v)) (pr-str (dissoc v :values)))
          (is (false? (:present (side v p 0))))
          (is (contains? #{:empty-bit :other-key} (:at (side v p 0))))
          (is (= "new value" (:value (side v p 1))))
          (is (= {:kind :map :count n} (:in (side v p 0))))
          (is (= {:kind :map :count (inc n)} (:in (side v p 1))))
          (is (= (m/value-band "new value") (:band (side v p 1))))
          (is (empty? (:unused v)))
          (is (= (set (keys (:opening o))) (into (set (:branch o)) (:retired o))) "the opening is branch ∪ retired")
          (when (<= n 10000)
            (let [g (graft-of m0 m1)]
              (is (= (:branch g) (set (:branch o))) "branch = the network walk's")
              (is (= (:retired g) (set (:retired o))) "retired = the network walk's")))
          (result! "map-add" n o v)))
      (testing (str "a key replaced, n=" n)
        (let [m1 (assoc m0 "k3" "replaced") p ["k3"] o (m/opening* m0 m1 [p]) v (verify m0 m1 [p] o)]
          (is (true? (:ok v)) (pr-str (dissoc v :values)))
          (is (= "v3" (:value (side v p 0))))
          (is (= "replaced" (:value (side v p 1))))
          (let [g (graft-of m0 m1)]
            (is (= (:branch g) (set (:branch o))))
            (is (= (:retired g) (set (:retired o)))))
          (result! "map-replace" n o v)))
      (testing (str "a key removed, n=" n)
        (let [m1 (dissoc m0 "k7") p ["k7"] o (m/opening* m0 m1 [p]) v (verify m0 m1 [p] o)]
          (is (true? (:ok v)) (pr-str (dissoc v :values)))
          (is (= "v7" (:value (side v p 0))))
          (is (false? (:present (side v p 1))))
          (result! "map-remove" n o v))))))

(deftest vector-append-verifies
  ;; 10 and 10,000: in the tail; 32: past a full tail (the tail becomes the trie's first leaf); 1,056: past a full root
  ;; (32 leaves in the root and a full tail — the trie grows a level)
  (doseq [n [10 32 1056 10000]]
    (let [v0 (build-vec n) v1 (conj v0 -1) p [n] o (m/opening* v0 v1 [p]) f0 (faults) v (verify v0 v1 [p] o)]
      (testing (str "append at n=" n)
        (is (= f0 (faults)) "no block faulted in while verifying")
        (is (true? (:ok v)) (pr-str (dissoc v :values)))
        (is (= {:present false :at :beyond-count :count n} (select-keys (side v p 0) [:present :at :count])))
        (is (= -1 (:value (side v p 1))))
        (is (= n (:count (:in (side v p 0)))))
        (is (= (inc n) (:count (:in (side v p 1)))))
        (is (= (inc (mod (dec (inc n)) 32)) (:tail-len (:in (side v p 1)))))
        (let [g (graft-of v0 v1)]
          (is (= (:branch g) (set (:branch o))) "branch = the network walk's")
          (is (= (:retired g) (set (:retired o))) "retired = the network walk's"))
        (result! "vec-append" n o v))))
  (testing "an element replaced in the trie"
    (let [v0 (build-vec 10000) v1 (assoc v0 77 :x) p [77] o (m/opening* v0 v1 [p]) v (verify v0 v1 [p] o)]
      (is (true? (:ok v)) (pr-str (dissoc v :values)))
      (is (= 77 (:value (side v p 0))))
      (is (= :x (:value (side v p 1))))
      (result! "vec-assoc" 10000 o v))))

(deftest nested-collections-verify
  (testing "a record appended to a vector in a map"
    (let [m0 {:log (build-vec 10000) :meta {:name "room"}}
          rec {:text "hello" :from "alice" :n 7}
          m1 (update m0 :log conj rec)
          p [:log 10000] o (m/opening* m0 m1 [p]) v (verify m0 m1 [p] o)]
      (is (true? (:ok v)) (pr-str (dissoc v :values)))
      (is (= rec (:value (side v p 1))) "the appended record, read from the opening")
      (is (= {:kind :map :count 3} (:coll (side v p 1))))
      (is (= {:present false :at :beyond-count :count 10000} (select-keys (side v p 0) [:present :at :count])))
      (is (= 10001 (:count (:in (side v p 1)))))
      (let [g (graft-of m0 m1)]
        (is (= (:branch g) (set (:branch o))))
        (is (= (:retired g) (set (:retired o)))))
      (result! "nested-append" 10000 o v)))
  (testing "a vector inside a map inside a vector"
    (let [v0 [{:a [1 2 3]} {:b [4 5 6]}] v1 (update-in v0 [1 :b] conj 7) p [1 :b 3] o (m/opening* v0 v1 [p])
          v (verify v0 v1 [p] o)]
      (is (true? (:ok v)) (pr-str (dissoc v :values)))
      (is (= 7 (:value (side v p 1))))
      (is (false? (:present (side v p 0)))))))

(defn- refusals!
  "a write r0 → r1 at path p, and r1x: r1 with a change at px no claim names — a tampered image, a missing block and
   the unclaimed change are each refused by name"
  [what n r0 r1 p r1x px]
  (let [o (m/opening* r0 r1 [p])
        inner (or (first (remove (fn [k] (or (= k (:old-key o)) (= k (:new-key o)))) (:branch o))) (:old-key o))
        img (get (:opening o) inner)
        bad (bytes/join [(bytes/slice img 0 3) (bytes/of-ints [(bit-xor 1 (bytes/at img 3))]) (bytes/slice img 4 (bytes/len img))])
        vt (m/verify-opening (m/value-band r0) (image r1) [p] (assoc (detached (:opening o)) inner bad))
        vm (m/verify-opening (m/value-band r0) (image r1) [p] (dissoc (detached (:opening o)) inner))
        ox (m/opening* r0 r1x [p px])
        vx (verify r0 r1x [p] ox nil)]
    (testing (str what " n=" n)
      (is (= :claim/opening-hash (:reason vt)) (pr-str vt))
      (is (= inner (:sha (:detail vt))))
      (is (= :claim/opening-incomplete (:reason vm)) (pr-str vm))
      (is (= inner (:sha (:detail vm))))
      (is (vector? (:path (:detail vm))))
      (is (= :claim/extra-change (:reason vx)) (pr-str vx))
      (is (= px (:path (:detail vx))))
      (is (thrown? Exception (m/opening* r0 r1x [p])) "the client's own walk refuses the unclaimed change"))
    (println (str "RESULT: refusals " what " n=" n " tampered=" (:reason vt) " missing=" (:reason vm)
                  " unclaimed=" (:reason vx) " " (pr-str (:path (:detail vx)))))))

(deftest refusals-on-maps-and-vectors
  (doseq [n [10 10000]]
    (let [m0 (build-map n) m1 (assoc m0 "fresh" "x")]
      (refusals! "map" n m0 m1 ["fresh"] (assoc m1 "k5" "other") ["k5"]))
    (let [v0 (build-vec n) v1 (conj v0 -1)]
      (refusals! "vector" n v0 v1 [n] (assoc v1 3 :z) [3]))))

(deftest refusals-by-name
  (let [m0 (build-map 10000)]
    (testing "claim/extra-change: a second key changed off the claimed path"
      (let [m1 (-> m0 (assoc "fresh" 1) (assoc "k5" "other")) o (m/opening* m0 m1 [["fresh"] ["k5"]])
            v (verify m0 m1 [["fresh"]] o nil)]
        (is (= :claim/extra-change (:reason v)) (pr-str v))
        (is (= ["k5"] (:path (:detail v))))))
    (testing "claim/extra-change: the client's own walk refuses an unclaimed change"
      (is (thrown? Exception (m/opening* m0 (-> m0 (assoc "fresh" 1) (assoc "k5" "other")) [["fresh"]]))))
    (testing "claim/extra-change: a vector element changed off the claimed index"
      (let [v0 (build-vec 10000) v1 (-> v0 (assoc 3 :z) (conj 9)) o (m/opening* v0 v1 [[3] [10000]])
            v (verify v0 v1 [[10000]] o nil)]
        (is (= :claim/extra-change (:reason v)) (pr-str v))
        (is (= [3] (:path (:detail v))))))
    (let [m1 (assoc m0 "fresh" "x") p ["fresh"] o (m/opening* m0 m1 [p])
          inner (first (remove (fn [k] (or (= k (:old-key o)) (= k (:new-key o)))) (:branch o)))]
      (testing "claim/opening-hash: a tampered image"
        (let [img (get (:opening o) inner)
              bad (bytes/join [(bytes/slice img 0 3) (bytes/of-ints [(bit-xor 1 (bytes/at img 3))]) (bytes/slice img 4 (bytes/len img))])
              v (m/verify-opening (m/value-band m0) (image m1) [p] (assoc (detached (:opening o)) inner bad))]
          (is (= :claim/opening-hash (:reason v)) (pr-str v))
          (is (= inner (:sha (:detail v))))))
      (testing "claim/opening-incomplete: a block the walk needs is missing"
        (let [v (m/verify-opening (m/value-band m0) (image m1) [p] (dissoc (detached (:opening o)) inner))]
          (is (= :claim/opening-incomplete (:reason v)) (pr-str v))
          (is (= inner (:sha (:detail v))))
          (is (vector? (:path (:detail v))))))
      (testing "claim/opening-incomplete: the old root itself"
        (let [v (m/verify-opening (m/value-band m0) (image m1) [p] (dissoc (detached (:opening o)) (:old-key o)))]
          (is (= :claim/opening-incomplete (:reason v)))
          (is (= (:old-key o) (:sha (:detail v))))))
      (testing "claim/graft-mismatch: a graft that is not the blocks entered"
        (let [v1 (verify m0 m1 [p] o {:branch (rest (:branch o)) :retired (:retired o)})
              v2 (verify m0 m1 [p] o {:branch (:branch o) :retired (conj (:retired o) (:new-key o))})]
          (is (= :claim/graft-mismatch (:reason v1)) (pr-str v1))
          (is (= [(first (:branch o))] (:unlisted (:branch (:detail v1)))))
          (is (= :claim/graft-mismatch (:reason v2)) (pr-str v2))
          (is (= [(:new-key o)] (:unreached (:retired (:detail v2))))))))))

;; ── a tree that exists only as images: a map whose root child is a collision bucket, built by hand ───────────────────
(defn- leaf-of [s] (bytes/join [(bytes/of-ints [1]) (bytes/bin s)]))
(defn- entry [s v]
  (let [l (leaf-of s)]
    (bytes/join [(bytes/u32le (bytes/len l)) l (bytes/u32le 64) (bytes/unhex (m/value-band v))])))
(defn- sha [b] (bytes/hex (vs.core/rt-crypto-sha256 b)))

(deftest a-collision-bucket-from-images-alone
  (let [h (bytes/of-ints (xxh/xxh3-128 (bytes/ints (leaf-of "a"))))
        bucket (bytes/join [(bytes/of-ints [3 2 0 0 0]) h (bytes/of-ints (repeat 16 0)) (entry "a" 1) (entry "b" 2)])
        root (bytes/join [(bytes/of-ints [0xED]) (bytes/u32le 2) (bytes/unhex (sha bucket))])
        op {(sha bucket) bucket}
        v (m/verify-opening (sha root) root [["a"] ["b"] ["c"]] op)]
    (is (true? (:ok v)) (pr-str v))
    (is (= 1 (:value (side v ["a"] 0))))
    (is (= 2 (:value (side v ["b"] 1))))
    (is (= {:present false :at :collision :depth 0} (select-keys (side v ["c"] 0) [:present :at :depth])))
    (is (= 2 (count (:shared (:blocks v)))) "both blocks read on both sides — no write, nothing branch or retired")
    (testing "an entry dropped from the bucket under its key is refused"
      (let [forged (bytes/join [(bytes/of-ints [3 1 0 0 0]) h (bytes/of-ints (repeat 16 0)) (entry "b" 2)])
            v (m/verify-opening (sha root) root [["a"]] {(sha bucket) forged})]
        (is (= :claim/opening-hash (:reason v)))))
    (println (str "RESULT: collision-from-images reads=" (:reads v) " ok=" (:ok v)))))

(deftest nullifier-absence
  (let [nf (fn [i] (sha (bytes/bin (str "nullifier-" i))))
        spent (persistent! (reduce (fn [t i] (assoc! t (nf i) true)) (transient {}) (range 10000)))
        m0 {:aegis {:spent spent} :log []}
        fresh (nf 10000001)
        p [:aegis :spent fresh]
        m1 (assoc-in m0 p true)
        o (m/opening* m0 m1 [p])
        v (verify m0 m1 [p] o)]
    (testing "a fresh nullifier: absent in R₀, true in R₁"
      (is (true? (:ok v)) (pr-str (dissoc v :values)))
      (is (false? (:present (side v p 0))))
      (is (contains? #{:empty-bit :other-key} (:at (side v p 0))))
      (is (true? (:value (side v p 1))))
      (result! "nullifier" 10000 o v))
    (testing "a spent nullifier reads present in R₀: the spend is refused"
      (let [q [:aegis :spent (nf 42)]
            o2 (m/opening* m0 m0 [q])
            v2 (m/verify-opening (m/value-band m0) (image m0) [q] (detached (:opening o2)))
            spend-refusal (fn [v path] (when (:present (side v path 0)) :claim/spent))]
        (is (true? (:ok v2)))
        (is (true? (:value (side v2 q 0))))
        (is (= :claim/spent (spend-refusal v2 q)))
        (is (nil? (spend-refusal v p)))
        (is (empty? (:branch (:blocks v2))) "a read-only opening: no branch")
        (is (empty? (:retired (:blocks v2))) "and nothing retired")))
    (testing "absence cannot be forged: the node holding a spent nullifier, its entry dropped, does not hash to its key"
      (let [q [:aegis :spent (nf 42)]
            o2 (m/opening* m0 m0 [q])
            path-node (last (sort-by (fn [k] (bytes/len (get (:opening o2) k))) (keys (:opening o2))))
            v3 (m/verify-opening (m/value-band m0) (image m0) [q]
                                 (assoc (detached (:opening o2)) path-node (bytes/slice (get (:opening o2) path-node) 0 40)))]
        (is (contains? #{:claim/opening-hash} (:reason v3)) (pr-str v3))))))
