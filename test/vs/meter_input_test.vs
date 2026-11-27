;; gaps: MD-G11 · constraints: MD-8/C1 MD-8/C2 MD-8/C3 (docs/merkle/lanes/MD-build-lanes-2026-10-19.md)
;; vs-test-timeout: 120
(ns meter-input-test
  "MD-8 (docs/merkle/lanes/MD-build-lanes-2026-10-19.md §MD-8; ruling D-MD-5): vs.meter.input/input-commitment, the
   :input-commitment a metering event signs (metering plan §4.6), is the seal of the vector of the arguments' slot
   images.

   C1 — one 200-entry map built the merkle plan's twelve ways (P§4.5's construction histories: S01 ascending, S02
   descending, S03 / S04 shuffled under two seeds, S06 transient, S08 a value detour, S09 single-key churn, S10 a dissoc
   detour, S11 dissoc half and re-assoc, S12 dissoc everything and rebuild, S15 under the defer-seal flag; S16, the aegis
   seal mode, is a kernel switch no program reaches — vs/test/core-census/kernel_input_commitment.py builds it
   kernel-direct and pins the same commitment as `pinned` below), alone and among other arguments, plus a nested value
   in two orders and the program's own builders (merge, into, zipmap): one commitment. One value apart, one key apart,
   the arguments reordered, one argument more: another.
   C2 — a tier-4 value (a fn, a regex, an atom, …) anywhere in the input: refused, the refusal naming each path as
   get-in takes it from the argument vector.
   C3 — given the commitment and the argument's 325-B root block (and the argument vector's blocks down to it), the
   checker re-hashes the root and reads the count; a forged count fails the re-hash, and so does a forgery carried up
   every level to the root.

   Paths are compared by `=`, sorted by their printed form, not as set members: a key read back from a map can seal
   apart from the literal it equals (MD-3's F1)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.meter.input :as in]
            [vs.base.bin :as bytes]))

(def n 200)
(defn K [i] (keyword (str "k" i)))
(defn V [i] (keyword (str "v" i)))
(defn W [i] (keyword (str "w" i)))
(defn build-on [m ks] (reduce (fn [m i] (assoc m (K i) (V i))) m ks))
(defn build [ks] (build-on {} ks))

;; a seeded shuffle (MINSTD: s' = 48271 s mod 2^31 - 1, every product under 2^53)
(defn shuffled [seed xs]
  (let [r (atom (inc (mod seed 2147483646)))
        rnd (fn [k] (mod (swap! r (fn [s] (mod (* s 48271) 2147483647))) k))]
    (loop [v (vec xs) i (dec (count xs))]
      (if (<= i 0) v (let [j (rnd (inc i))] (recur (assoc v i (nth v j) j (nth v i)) (dec i)))))))

(defn deferred [f] (let [p (set-defer-seal! true)] (try (f) (finally (set-defer-seal! p)))))

(def ref-map (build (range n)))

(defn histories
  "P§4.5's twelve construction histories of ref-map's content, as a program spells them (S16: the kernel-direct gate)"
  []
  [["S01 insert ascending" (build (range n))]
   ["S02 insert descending" (build (range (dec n) -1 -1))]
   ["S03 insert shuffled (seed 1)" (build (shuffled 1 (range n)))]
   ["S04 insert shuffled (seed 2)" (build (shuffled 2 (range n)))]
   ["S06 transient" (persistent! (reduce (fn [t i] (assoc! t (K i) (V i))) (transient {}) (range n)))]
   ["S08 value detour" (reduce (fn [m i] (assoc (assoc m (K i) (W i)) (K i) (V i))) ref-map (range 0 n 7))]
   ["S09 single-key churn" (assoc (dissoc ref-map (K 7)) (K 7) (V 7))]
   ["S10 dissoc detour" (reduce (fn [m i] (dissoc m (K i))) (build (range (* 2 n))) (range n (* 2 n)))]
   ["S11 dissoc half, re-assoc" (build-on (reduce (fn [m i] (dissoc m (K i))) ref-map (range 0 n 2)) (range 0 n 2))]
   ["S12 dissoc everything, rebuild" (build-on (reduce (fn [m i] (dissoc m (K i))) ref-map (range n)) (range n))]
   ["S15 under set-defer-seal!" (deferred (fn [] (build (range n))))]
   ["S07 merged from two halves" (merge (build (range 0 n 2)) (build (range 1 n 2)))]
   ["S13 into from pairs" (into {} (map (fn [i] [(K i) (V i)]) (range n)))]
   ["zipmap" (zipmap (map K (range n)) (map V (range n)))]])

(defn others [m] [m 7 "x" :kw :a/b 2.5 nil true \c [1 2] #{3} {:n {:m [4]}} (list 5 6)])

;; the commitment of [{:k0 :v0 … :k199 :v199}], pinned: vs/test/core-census/kernel_input_commitment.py builds the same
;; content kernel-direct in every history (S16, the aegis seal mode, retired with that mode in Phase A) and pins this value too
(def pinned "sha256:33e943a73290b2b117ef3621175cd0d0f4a3a0ee6b25974e1793549b7fe77363")

(deftest twelve-histories-one-commitment
  (let [c0 (in/input-commitment [ref-map])
        cx (in/input-commitment (others ref-map))]
    (is (= pinned c0))
    (doseq [[label m] (histories)]
      (testing label
        (is (= n (count m)))
        (is (= ref-map m))
        (is (= c0 (in/input-commitment [m])))
        (is (= cx (in/input-commitment (others m))))))
    (testing "the argument vector however it is spelled: a seq, a subvec, a transient-built vector"
      (is (= cx (in/input-commitment (seq (others ref-map)))))
      (is (= cx (in/input-commitment (subvec (into [0] (others ref-map)) 1))))
      (is (= cx (in/input-commitment (persistent! (reduce conj! (transient []) (others ref-map)))))))
    (testing "inside a transduce (the defer flag on): the same commitment"
      (is (= c0 (deferred (fn [] (in/input-commitment [ref-map]))))))
    (testing "a nested value in two orders"
      (let [a {:a (build (range 50)) :b [(build (range 20)) 1 "s"] :c #{:x :y}}
            b (-> {} (assoc :c #{:y :x}) (assoc :b [(build (range 19 -1 -1)) 1 "s"]) (assoc :a (build (range 49 -1 -1))))]
        (is (= a b))
        (is (= (in/input-commitment [a :z]) (in/input-commitment [b :z])))))
    (testing "one apart: another commitment"
      (doseq [[label args] [["one value differs" [(assoc ref-map (K 100) (W 100))]]
                            ["one key absent" [(dissoc ref-map (K 66))]]
                            ["one key more" [(assoc ref-map :extra 1)]]
                            ["the map nested one level" [[ref-map]]]
                            ["the map and nothing" [ref-map nil]]
                            ["no arguments" []]]]
        (testing label (is (not= c0 (in/input-commitment args)))))
      (is (not= (in/input-commitment [ref-map 7]) (in/input-commitment [7 ref-map])))
      (is (not= cx (in/input-commitment (conj (others ref-map) 0))))
      (is (not= (in/input-commitment [{:a 1}]) (in/input-commitment [{:a 1.0}])))
      (is (not= (in/input-commitment [{"a" 1}]) (in/input-commitment [{:a 1}])))
      (is (not= (in/input-commitment [#{1}]) (in/input-commitment [{1 1}]))))
    (testing "the commitment follows bits, as replay does (merkle plan §5.4 #4)"
      (is (= (in/input-commitment [{:k (/ 0.0 0.0)}]) (in/input-commitment [{:k (/ 0.0 0.0)}])))
      (is (not= (in/input-commitment [{:k 0.0}]) (in/input-commitment [{:k -0.0}]))))))

;; ── C2 ──────────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn refusal [args]
  (try (in/input-commitment args) nil
       (catch :default e (or (:vs.meter.input/refused (ex-data e)) (str "not a refusal: " (ex-message e))))))
(defn by-path [os] (vec (sort-by (fn [o] (pr-str (:path o))) os)))

(deftest tier-4-refused-with-the-path
  (let [r (by-path (refusal [{:f inc :re #"a+" :n 1}]))]
    (is (= [[0 :f] [0 :re]] (mapv :path r)))
    (is (= ["a fn" "a regex"] (mapv :what r)))
    (is (= [:value :value] (mapv :role r))))
  (let [msg (try (in/input-commitment [{:f inc :re #"a+" :n 1}]) "" (catch :default e (ex-message e)))]
    (is (some? (re-find #"a fn at \[0 :f\]" msg)))
    (is (some? (re-find #"a regex at \[0 :re\]" msg))))
  (testing "at any depth, in any role"
    (is (= [{:path [0] :role :argument :what "a fn"}] (refusal [inc])))
    (is (= [[2 :a 1 :b]] (mapv :path (refusal [1 "x" {:a [2 {:b (atom 1)}]}]))))
    (let [f (fn [x] x)]
      (is (= [{:path [0 f] :role :key :what "a fn"}] (refusal [{f 1}])))
      (is (= [{:path [0 f] :role :member :what "a fn"}] (refusal [#{1 f}])))
      (is (= [{:path [1 2] :role :element :what "a fn"}] (refusal [0 [0 1 f]]))))
    (is (= [[0 :v]] (mapv :path (refusal [{:v (volatile! 1)}]))))
    (is (= [[0 :s]] (mapv :path (refusal [{:s (map inc [1 2])}])))))
  (testing "a list holding a collection commits by content: a list node holds each element by reference (ExtCID v3, A3's R-A3.7), so two equal such lists built apart commit equal (the MD-8 report's v2 refusal is gone)"
    (is (nil? (refusal [{:l (list {:a 1} 2)}])))
    (is (= (in/input-commitment [{:l (list {:a 1} 2)}]) (in/input-commitment [{:l (list {:a (inc 0)} (+ 1 1))}])))
    (is (not= (in/input-commitment [{:l (list {:a 1} 2)}]) (in/input-commitment [{:l (list {:a 2} 2)}])))
    ;; an argument list of collections commits as its elements do
    (is (= (in/input-commitment (list {:a 1} 7)) (in/input-commitment (list {:a (inc 0)} (+ 3 4)))))
    ;; a refusing value inside a list is named where it lies: the element is its own block, no inline copy
    (is (= [[0 :l 0 :v]] (mapv :path (refusal [{:l (list {:v (volatile! 1)} 2)}])))))
  (testing "a seq and a range are tier 4"
    (is (= [{:path [0] :role :argument :what "a seq"}] (refusal [(range 3)]))))
  (testing "every content kind commits"
    (is (string? (in/input-commitment [nil true false 5 2.5 1099511627776 1180591620717411303424N "x" :kw :a/b 'sym \c
                                       [1] #{1} {:a 1} (list 1 2) (sorted-map :b 2 :a 1) (sorted-set 3 1)
                                       (apply str (repeat 2000 "abcdefghij"))]))))
  (testing "a sorted map is a kernel map root, its SORTED bit outside the seal (as `=` ignores it): its insertion order
            does not move the commitment, and the hash map with the same entries commits alike"
    (let [asc (reduce (fn [m i] (assoc m i (* 10 i))) (sorted-map) (range 40))
          desc (reduce (fn [m i] (assoc m i (* 10 i))) (sorted-map) (range 39 -1 -1))]
      (is (= (in/input-commitment [asc]) (in/input-commitment [desc])))
      (is (= (in/input-commitment [asc]) (in/input-commitment [(into {} asc)]))))))

;; ── C3 ──────────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn check-failure [c o]
  (try (str "checked: " (in/checked-count c o))
       (catch :default e (or (:vs.meter.input/check (ex-data e)) (str "not a check failure: " (ex-message e))))))
(defn with-u32 [s off x] (bytes/join [(bytes/slice s 0 off) (bytes/u32le x) (bytes/slice s (+ off 4) (bytes/len s))]))
(defn with-band [s off band] (bytes/join [(bytes/slice s 0 off) band (bytes/slice s (+ off 32) (bytes/len s))]))
(defn sha-hex [s] (bytes/hex (vs.core/rt-crypto-sha256 s)))

(deftest count-checked-from-the-root
  (let [args [ref-map 7 "x"]
        c (in/input-commitment args)
        o (in/opening args 0)
        rb (:root-block o)]
    (is (= c (:commitment o)))
    (is (= 325 (bytes/len rb)))   ;; ExtCID v3: hamt.vs ROOT_BLOCK_SIZE, 261 + one 64-B slot
    (is (= 2 (count (:blocks o))))
    (testing "the checker's image of the root is the kernel's, and its SHA the root's seal"
      (is (= (bytes/bin (vs.core/rt-block-image (vs.core/rt-addr ref-map))) (in/block-image rb)))
      (is (= (bytes/hex (bytes/slice rb 32 64)) (sha-hex (in/block-image rb)))))   ;; the own SHA @32 (FORMAT.md §2.1)
    (is (= n (in/checked-count c o)))
    (testing "a forged count fails the re-hash"
      (let [forged (with-u32 rb 257 (inc n))]
        (is (= (inc n) (bytes/read-u32le forged 257)))
        (is (= :argument-band (check-failure c (assoc o :root-block forged))))
        ;; the forgery carried up: the leaf's band rewritten to the forged root's key, the vector root's tail band to
        ;; the forged leaf's — every level checks but the last, which is the commitment
        (let [leaf (peek (:blocks o))
              leaf' (with-band leaf (+ 265 32) (bytes/unhex (sha-hex (in/block-image forged))))   ;; slot 0's SHA @32
              root' (with-band (first (:blocks o)) (+ 273 32) (bytes/unhex (sha-hex (in/block-image leaf'))))]
          (is (= :node-band (check-failure c (assoc o :root-block forged :blocks [(first (:blocks o)) leaf']))))
          (is (= :commitment (check-failure c (assoc o :root-block forged :blocks [root' leaf'])))))))
    (testing "an opening checked at another index, or against another commitment, fails"
      (is (= :argument-band (check-failure c (assoc o :index 1))))
      (is (= :commitment (check-failure (in/input-commitment [ref-map 8 "x"]) o)))))
  (testing "the trie (two leaves under an interior node: shift 5) and the tail, a set, a vector, a map written under the
            defer flag"
    (let [small (build (range 9))
          dm (deferred (fn [] (build (range 50))))
          args (vec (concat (range 3) [ref-map] (range 4 35) [small #{1 2 3} [1 2 3 4] dm] (range 39 66) [(build (range 5))]
                            (range 67 70)))
          c (in/input-commitment args)]
      (is (= 70 (count args)))
      (doseq [[i want blocks] [[3 n 3] [35 9 3] [36 3 3] [37 4 3] [38 50 3] [66 5 2]]]
        (let [o (in/opening args i)]
          (testing (str "argument " i)
            (is (= blocks (count (:blocks o))))
            (is (= want (in/checked-count c o))))))
      (is (= 401 (bytes/len (:root-block (in/opening args 37)))))   ;; vec.vs VEC_ROOT_SIZE (v3)
      (is (= :argument-band (check-failure c (assoc (in/opening args 3) :root-block (:root-block (in/opening args 38)))))))))
