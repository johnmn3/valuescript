;; vs-test-timeout: 120
(ns clojure.merkle-sorted-lang {:vs/lang true}
  ;; the launcher composes the libraries the FIRST ns form requires (vs-wasm-leg lib_chain), so they are named here
  (:require [vs.base.bin] [vs.base.net.walk] [vs.net.blobs]))

;; MD-6 (docs/merkle/sorted-identity.md; D-MD-4: sorted `=` is never seal-decided). This first namespace is a LANGUAGE
;; namespace: its `=` is strict 0 (MD-1 C2), which takes the seal's positive path only — a row below calls it to show
;; that a sorted collection steps aside in both modes.

(defn eq [a b] (= a b))

(ns merkle-sorted-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.bin :as bytes]   ; the binary (U1b: the read Bloom is a binary)
            [vs.net.blobs :as walk]))

;; A user namespace: strict 1, Clojure's `=`. Every sorted pair below is `=` by the WALK and never by the seal: MD-1's
;; eve_seal_eq answers -1 for a map root carrying the SORTED bit (+325 bit 1) or a metadata word (+332: a sorted
;; collection's ordered index and comparator box), and a parent holding one carries IDENT (eve.vs _seq_tier1_bits).
;;
;; THE COUNTER. The read Bloom (`tracking` below, over rt-read-tracking!): while it is installed, every kernel map
;; lookup marks the node it ended in (hamt.vs node_get → eve.vs _rb_note). The seal path does no lookup; the walk does
;; one per entry of a in b (program_runtime.vs eqv_m: pg_kp, pg_rt_get). So the bits set across one `=` count the
;; walk's lookups: 0 when the seal decided — the hash-map and hash-set controls built the same three ways read 0 — and
;; more than 0 when it walked (an empty collection walks with nothing to look up: every row here has entries). Nothing
;; else runs while the Bloom is installed: the operands are built before it.
;; MEASURED at 92b72b56 (the probe behind this file): 211 bits for two 300-entry sorted maps, 215 for sorted sets, 0 for
;; the hash controls, in both strict modes.

(def n 300)
(def orders {:asc (range n)
             :desc (reverse (range n))
             :stride (map (fn [i] (mod (* 37 i) n)) (range n))})   ; 37 is coprime to 300: a permutation
(def pairs [[:asc :desc] [:asc :stride] [:desc :stride]])

(defn- by-assoc [m0 ks] (reduce (fn [m i] (assoc m i (* 10 i))) m0 ks))
(defn- by-conj [s0 ks] (reduce conj s0 ks))
(def builders
  {"sorted-map"      (fn [ks] (by-assoc (sorted-map) ks))
   "sorted-set"      (fn [ks] (by-conj (sorted-set) ks))
   "sorted-map-by >" (fn [ks] (by-assoc (sorted-map-by >) ks))
   "sorted-set-by >" (fn [ks] (by-conj (sorted-set-by >) ks))})
(def controls
  {"hash-map" (fn [ks] (by-assoc {} ks))
   "hash-set" (fn [ks] (by-conj #{} ks))})

(defn- three [build] (into {} (map (fn [[o ks]] [o (build ks)]) orders)))

;; the walk, written out: Clojure's APersistentMap / APersistentSet equiv — the same count, every entry of a in b with
;; an `=` value (every member of a in b)
(defn walk= [a b]
  (and (= (count a) (count b))
       (every? (fn [e] (if (map? a)
                         (and (contains? b (key e)) (= (val e) (get b (key e))))
                         (contains? b e)))
               a)))

(defn- tracking
  "calls (thunk) with this thread's read Bloom installed: [its value, the Bloom's 512 bytes as a binary]; uninstalled
   when it returns or throws (was vs.base.net.graft/tracking, deleted with that namespace in U4)"
  [thunk]
  (vs.core/rt-read-tracking! true)
  (let [v (try (thunk) (catch Exception e (vs.core/rt-read-tracking! false) (throw e)))]
    [v (bytes/bin (vs.core/rt-read-tracking! false))]))

(defn- marks [bs] (reduce + (map (fn [i] (Integer/bitCount (bytes/at bs i))) (range (bytes/len bs)))))
;; [(f a b), the Bloom bits that one call set] — f the `=` to run: this namespace's, or the language namespace's
(defn- counted
  ([a b] (counted = a b))
  ([f a b] (let [[r bs] (tracking (fn [] (f a b)))] [r (marks bs)])))

;; a collection root's bytes, by its slab address (vs.core/rt-addr): its 32-B seal @32 (ExtCID v3, FORMAT.md §2.1), its
;; flag byte @325 and its metadata word @332 (hamt.vs ROOT_FLAGS_OFF / ROOT_META_OFF: past the 64-B root slot)
(defn- at [x off] (+ (vs.core/rt-addr x) off))
(defn- seal [x] (mapv (fn [i] (wasm-memory-read-u8 0 (at x (+ 32 i)))) (range 32)))
(defn- flags [x] (wasm-memory-read-u8 0 (at x 325)))
(defn- meta-word [x] (wasm-memory-read-u32 0 (at x 332)))

(deftest the-counter-reads-zero-when-the-seal-decides
  ;; the controls: a hash map and a hash set built three ways are decided by their seals (MD-1) — no lookup
  (doseq [[nm build] controls]
    (let [t (three build)]
      (doseq [[x y] pairs]
        (let [[r c] (counted (t x) (t y))]
          (is (true? r) (str nm " " x " / " y))
          (is (zero? c) (str nm " " x " / " y ": decided by the seal, 0 marks")))))))

(deftest sorted-collections-built-three-ways-are-equal-by-the-walk
  (doseq [[nm build] builders]
    (let [t (three build)]
      (doseq [[x y] pairs]
        (let [a (t x) b (t y) [r c] (counted a b)]
          (testing (str nm " " x " / " y)
            (is (true? r))
            (is (= r (walk= a b) (walk= b a)) "the walk's answer")
            (is (pos? c) "the counter: the walk ran — the fast path was not taken")
            (is (true? (= b a)))))))))

(deftest the-seal-would-have-answered-and-was-not-asked
  ;; the language's sorted collection is a HAMT root (canonical) with the SORTED bit and its index outside the seal: the
  ;; three builds share ONE seal, the hash collection's — so the counter above is the exclusion, not a seal mismatch
  (doseq [[nm build] builders]
    (let [t (three build)
          h ((if (map? (t :asc)) (controls "hash-map") (controls "hash-set")) (orders :asc))]
      (testing nm
        (is (every? (fn [x] (= 2 (bit-and 2 (flags x)))) (vals t)) "the SORTED bit, every build")
        (is (every? (fn [x] (not (zero? (meta-word x)))) (vals t)) "the index / comparator box, every build")
        (is (apply = (map seal (vals t))) "one seal over the three orders")
        (is (= (seal (t :asc)) (seal h)) "the hash collection's seal")
        (is (zero? (bit-and 2 (flags h))) "the control carries no SORTED bit")))))

(deftest the-language-namespace-steps-aside-too
  ;; strict 0 runs the seal's positive path (MD-1 C1); a sorted pair still walks
  (let [sm (three (builders "sorted-map")) hm (three (controls "hash-map"))]
    (let [[r c] (counted clojure.merkle-sorted-lang/eq (sm :asc) (sm :stride))]
      (is (true? r))
      (is (pos? c) "sorted-map, strict 0: walked"))
    (let [[r c] (counted clojure.merkle-sorted-lang/eq (hm :asc) (hm :stride))]
      (is (true? r))
      (is (zero? c) "hash-map, strict 0: the seal decided"))))

(deftest unequal-sorted-collections
  (let [sm (fn [ks] (by-assoc (sorted-map) ks))
        a (sm (orders :asc))]
    (doseq [b [(assoc (sm (orders :desc)) 7 -7)
               (dissoc (sm (orders :stride)) 7)
               (assoc (sm (orders :stride)) n 0)
               (by-assoc {} (orders :desc))
               (by-assoc (sorted-map-by >) (orders :desc))]]
      (is (= (= a b) (walk= a b)) "the walk's answer"))
    (is (false? (= a (assoc (sm (orders :desc)) 7 -7))))
    (is (false? (= a (dissoc (sm (orders :stride)) 7))))
    (is (false? (= (by-conj (sorted-set) (orders :asc)) (disj (by-conj (sorted-set) (orders :desc)) 0))))
    (is (false? (= (by-conj (sorted-set) (orders :asc)) a)) "a set is never a map")))

(deftest across-representations-and-nested
  (let [sm (three (builders "sorted-map"))
        ss (three (builders "sorted-set"))
        hm (three (controls "hash-map"))
        hs (three (controls "hash-set"))]
    (testing "a sorted collection against the hash collection with its entries: true, walked"
      (let [[r c] (counted (sm :desc) (hm :asc))] (is (true? r)) (is (pos? c)))
      (let [[r c] (counted (hm :stride) (sm :asc))] (is (true? r)) (is (pos? c)))
      (let [[r c] (counted (ss :stride) (hs :desc))] (is (true? r)) (is (pos? c)))
      (let [[r c] (counted ((builders "sorted-map-by >") (orders :asc)) (sm :desc))] (is (true? r)) (is (pos? c))))
    (testing "nested: a parent holding a sorted collection carries IDENT and walks"
      (let [[r c] (counted [(sm :asc)] [(sm :desc)])] (is (true? r)) (is (pos? c)))
      (let [[r c] (counted {:k (ss :asc)} {:k (ss :stride)})] (is (true? r)) (is (pos? c)))
      (let [[r c] (counted [1 {:k (sm :stride)}] [1 {:k (sm :asc)}])] (is (true? r)) (is (pos? c))))
    (testing "nested controls: the seal decides"
      (let [[r c] (counted [(hm :asc)] [(hm :desc)])] (is (true? r)) (is (zero? c)))
      (let [[r c] (counted {:k (hs :asc)} {:k (hs :stride)})] (is (true? r)) (is (zero? c))))
    (testing "other builds: into, apply, a dissoc detour, a transient"
      (is (= (sm :asc) (into (sorted-map) (map (fn [i] [i (* 10 i)]) (orders :desc)))))
      (is (= (ss :asc) (apply sorted-set (orders :stride))))
      (is (= (sm :asc) (dissoc (assoc (sm :desc) 1000 1) 1000)))
      (is (= (ss :asc) (persistent! (reduce conj! (transient (sorted-set)) (orders :stride))))))
    (testing "still the key of the equal collection: its seal is canonical, and `hash` is not the seal's"
      (is (= :hit (get {(sm :asc) :hit} (sm :desc))))
      (is (= :hit (get {(sm :asc) :hit} (hm :stride))))
      (is (contains? #{(ss :asc)} (ss :desc)))
      (is (= (hash (sm :asc)) (hash (sm :desc)) (hash (hm :asc)))))))

(deftest the-wire-refuses-a-sorted-collection
  ;; vs.net.walk: a sorted collection's wire image is the hash collection's (the same key, the same blobs), its order and
  ;; comparator outside it — so it is refused at any depth, and before a known key could cut it (refuse-sorted!).
  ;; MEASURED at 92b72b56, before the refusal: each of these walked to the hash collection's root key, blocks and kind.
  (let [s20 (fn [build] (build (range 20)))
        refused? (fn [thunk] (try (thunk) false (catch Exception e (= :sorted (:kind (ex-data e))))))]
    (doseq [[nm build] builders]
      (is (refused? (fn [] (walk/walk-all (s20 build) (fn [_] false)))) (str nm ": walk-all refuses"))
      (is (refused? (fn [] (walk/walk (s20 build) (fn [_] true)))) (str nm ": refused though its key is known"))
      (is (refused? (fn [] (walk/value-key (s20 build)))) (str nm ": no key")))
    (is (refused? (fn [] (walk/walk-all {:k (s20 (builders "sorted-map"))} (fn [_] false)))) "nested in a map")
    (is (refused? (fn [] (walk/walk-all [(s20 (builders "sorted-set"))] (fn [_] false)))) "nested in a vector")
    (is (refused? (fn [] (walk/walk-all {:k (s20 (builders "sorted-map"))} (fn [_] true))))
        "nested, its key known: refused before the cut")
    (is (refused? (fn [] (walk/walk {:k (s20 (builders "sorted-map"))} (fn [_] true))))
        "nested, the root's key known (walk's short cut): refused")
    (is (refused? (fn [] (walk/walk-all {:a {:k (s20 (controls "hash-map"))} :b {:k (s20 (builders "sorted-map"))}}
                                        (fn [_] false))))
        "beneath a twin of a block this walk already banked (the hash version's): refused")
    (let [w (walk/walk-all {:a {:k (s20 (controls "hash-map"))} :b {:k (s20 (controls "hash-map"))}} (fn [_] false))]
      (is (pos? (count (:blocks w))) "the control: two equal hash subtrees walk, the second cut"))
    (is (map? (walk/walk {:k (s20 (controls "hash-map"))} (fn [_] true))) "the control: a known root with nothing sorted")
    (doseq [[nm build] controls]
      (let [w (walk/walk-all (s20 build) (fn [_] false))]
        (is (= (walk/value-key (s20 build)) (:root w)) (str nm ": the control walks"))
        (is (pos? (count (:blocks w))))))))
