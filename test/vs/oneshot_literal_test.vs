(ns oneshot-literal-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.net.bytes :as bytes]))

;; Wave 8, P1 — THE ONE-SHOT LITERAL (program_runtime.vs rk_kvmapown): a map literal of k pairs is one
;; kernel/hm_build_entries call, where it was k persistent assocs from {}. The map must be the chain's byte for byte:
;;  - the root's SHA (its digest, @+32 of the root block — EXTCID_SHA_OFF; the pin of toolchain/wasm-threads/tests/
;;    kernel_direct_hm_build.py `canonical`) equal to the same map built by `assoc` one key at a time;
;;  - the root's ORDER bytes equal: +325's bit 4 (ordered), +336 the count, +337 three fingerprint bytes a key — as the
;;    chain's aord_w leaves them (ordered over at most 8 keys, a hash map past 8);
;;  - =, hash and the order of keys (Clojure's: a literal of at most 8 keys iterates in insertion order);
;;  - a key written twice at run time ({k1 1 k2 2}, k1 = k2) answers the chain's map — the last value — as Clojure's
;;    RT.map (createAsIfByAssoc) does, and two keys whose fingerprints collide answer the chain's map too (both take the
;;    chain: the one-shot never answers them);
;;  - records (a record's map is its literal, macros.vs expand-deftype-leg-kh*), their SHA against the same record
;;    built by assoc;
;;  - fewer blocks claimed than the chain.
;; No Java interop (a bare probe pair resolves no Java shim).

;; the bytes as ints (vs.base.net.bytes/ints: a byte string's elements are not chars to compare)
(defn- raw [m off n] (bytes/ints (vs.core/rt-block-text (+ (vs.core/rt-addr m) off) n)))
(defn- sha [m] (raw m 32 32))
;; the ORDER as the kernel reads it (program_runtime.vs $aordp: (+325 & 19) = 16; then +336 the count and +337 three
;; fingerprint bytes a key) — the other bits of +325 (a sorted root's class, a transient's state) and the bytes an
;; unordered root never reads are not the order. MEASURED on the base pair: the program `assoc` chain's root and the
;; literal's differ in +325's bit 7 and in unread bytes past +336 while both are the same ordered map, same SHA.
(defn- order-bytes [m]
  (let [ordered (= 16 (bit-and (first (raw m 325 1)) 19))]
    (if ordered
      (let [n (first (raw m 336 1))] [true n (raw m 337 (* 3 n))])
      [false])))
(defn- chain [pairs] (reduce (fn [m [k v]] (assoc m k v)) {} pairs))
(defn- same-as-chain [lit pairs]
  (let [c (chain pairs)]
    (is (= c lit))
    (is (= (hash c) (hash lit)))
    (is (= (vec (keys c)) (vec (keys lit))) "the order of keys")
    (is (= (sha c) (sha lit)) "the root's digest")
    (is (= (order-bytes c) (order-bytes lit)) "the root's order bytes")))

;; literals over a run-time value, so each is built when it runs (a constant literal can be built once, earlier)
(defn lit1 [i] {:a i})
(defn lit2 [i] {:a i :b i})
(defn lit3 [i] {:a i :b (inc i) :c "x"})
(defn lit8 [i] {:a i :b i :c i :d i :e i :f i :g i :h i})
(defn lit9 [i] {:a i :b i :c i :d i :e i :f i :g i :h i :i i})
(defn lit20 [i] {:k0 i :k1 i :k2 i :k3 i :k4 i :k5 i :k6 i :k7 i :k8 i :k9 i
                 :k10 i :k11 i :k12 i :k13 i :k14 i :k15 i :k16 i :k17 i :k18 i :k19 i})
(defn lit-mixed [i] {"s" i 7 :seven :kw [i] [1 2] #{:x}})
(defn lit-computed [k1 v1 k2 v2] {k1 v1 k2 v2})
(defn lit-empty [] {})

(deftest literals-are-the-chains-map
  (let [i 41]
    (testing "k = 0"
      (is (= {} (lit-empty)))
      (is (= (sha {}) (sha (lit-empty)))))
    (testing "k = 1, 2, 3"
      (same-as-chain (lit1 i) [[:a i]])
      (same-as-chain (lit2 i) [[:a i] [:b i]])
      (same-as-chain (lit3 i) [[:a i] [:b (inc i)] [:c "x"]]))
    (testing "k = 8, the array map's reach"
      (same-as-chain (lit8 i) (mapv (fn [k] [k i]) [:a :b :c :d :e :f :g :h])))
    (testing "k = 9 and 20, hash maps"
      (same-as-chain (lit9 i) (mapv (fn [k] [k i]) [:a :b :c :d :e :f :g :h :i]))
      (same-as-chain (lit20 i) (mapv (fn [j] [(keyword (str "k" j)) i]) (range 20))))
    (testing "keys and values of several kinds"
      (same-as-chain (lit-mixed i) [["s" i] [7 :seven] [:kw [i]] [[1 2] #{:x}]]))))

(deftest a-key-written-twice-at-run-time
  (testing "{k1 1 k2 2} with k1 = k2: the last value, as the chain (Clojure: RT.map, createAsIfByAssoc)"
    (let [m (lit-computed :a 1 :a 2)]
      (is (= {:a 2} m))
      (is (= 1 (count m)))
      (same-as-chain m [[:a 1] [:a 2]])))
  (testing "two keys equal by value"
    (same-as-chain (lit-computed 1 :x 1 :y) [[1 :x] [1 :y]])))

;; the kernel's key fingerprint ($kfp): FNV-1a over the key leaf's canonical bytes — a keyword's [0x01][":name"] — kept
;; to 24 bits. Two keywords whose fingerprints collide are found by search, and their literal must still be the chain's.
(defn- fnv24 [s]
  (let [bs (cons 1 (map int (str ":" s)))]
    (bit-and (reduce (fn [h b] (bit-and (unchecked-multiply (bit-xor h b) 16777619) 0xffffffff)) 2166136261 bs)
             0xffffff)))
(defn- colliding-pair []
  (loop [i 0 seen {}]
    (when (< i 40000)
      (let [nm (str "c" i) f (fnv24 nm)]
        (if-let [o (get seen f)] [o nm] (recur (inc i) (assoc seen f nm)))))))

(deftest colliding-fingerprints-take-the-chain
  (let [[a b] (colliding-pair)]
    (is (some? a) "a fingerprint collision among 40,000 names")
    (when a
      (let [ka (keyword a) kb (keyword b)]
        (same-as-chain (lit-computed ka 1 kb 2) [[ka 1] [kb 2]])))))

(defrecord R [a b])

(deftest records
  (let [r (R. 5 2)
        c (-> (R. 0 0) (assoc :a 5) (assoc :b 2))]
    (is (= c r))
    (is (= (hash c) (hash r)))
    (is (= [:a :b] (vec (keys r))))
    (is (= (sha c) (sha r)) "the record's root digest against the same record built by assoc")
    (is (= 3 (:c (assoc r :c 3))))
    (is (= {:a 5 :b 2} (into {} r)))))

(defn- allocs [f]
  (start-alloc-tracking)
  (f)
  (reduce + 0 (map :allocs (stop-alloc-tracking))))

;; MEASURED before (release-2-perf @ d1d430745fdc, pair ae0d1731, bench/perfc/runs-2026-11-30/
;; p1-assoc-class-allocs-base.txt and p1-oneshot-gate-*.txt): 1,000 2-key literals claimed 28,004 blocks (27.7 an op in
;; the gate's loop); the one assoc that makes the same map 13.3. The one-shot claims the k key mints, the pairs and
;; fingerprint blocks and ONE build — under 20 a literal is the change's line.
(deftest fewer-blocks-than-the-chain
  (let [a (allocs #(dotimes [i 1000] (lit2 i)))]
    (is (< a 20000) (str "1,000 2-key literals claimed " a " blocks (before: 28,004)"))))
