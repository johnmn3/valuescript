(ns struct-value-fields-test
  "A fixed-layout deftype instance is a VALUE (lane M struct-defect, 2026-11-16).

   The operator's ruling of 2026-11-15: \"We have strong equality in VS, with merkle hashing everywhere, for super
   fast filter and sort and compare\". An instance's digest covers its type's identity and its field values: two
   instances of one type with equal fields are `=`, hash alike and are one map key and one set member; instances
   apart in a field are apart in all three, and so are two types of one field list.

   MEASURED before, on the shipped pair of valuescript e62199fce (docs/vs-flat-analysis/spikes/struct-defect): the
   kernel never sealed a struct block, so its digest was 32 zero bytes and every digest above it was blind to it —
   `(get {[(P. 1 2)] :hit} [(P. 1 3)])` answered :hit, `(count (assoc {[(P. 1 2)] :a} [(P. 1 3)] :b))` 1,
   `(keys {[(P. 8 9)] :b})` another map's key, `(vs.merkle/diff-paths {:k (P. 1 2)} {:k (P. 1 3)})` [] — while
   `(= (P. 1 2) (P. 1 2))` was false, `(hash p)` the block's address, and `(get {p :hit} p)` a trap in
   vs.core/-c2-get3. The page writer wrote a struct block as an opaque value, its reference fields' blocks unwritten.

   The change: kernel sstruct.vs (the shape's digest) and eve.vs (THE STRUCT SEAL, made on demand), program_runtime.vs
   (`=`, `hash`, the key: THE STRUCT AS A VALUE), core.vs prog-h-ident-key?, and the refusals of vs.tier/write-pages
   and vs.merkle/block-pages (vs.net.walk's are net_walk_test.vs's). Fails on a pair without them."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.merkle :as vm]
            [vs.tier :as tier]
            [vs.net.bytes :as bytes]
            [vs.crypto :as crypto]))

(deftype P [^:int32 x ^:int32 y])
(deftype P2 [^:int32 x ^:int32 y])
(deftype Q [a b])
(deftype F [^:float64 d])
(deftype Rec [^:int32 id ^:float64 score ^:boolean active name])

(defn- digest "the hex of v's 32-byte digest, as its reference carries it" [v]
  (bytes/hex (vs.core/rt-ssub (bytes/from-b64 (tier/root-text v)) 32 64)))

(def ^:private zeros "0000000000000000000000000000000000000000000000000000000000000000")

;; ── the measured defect: a holder's digest sees the instance it holds ─────────────────────────────────────────────
(deftest equal-fields-hash-alike
  (is (= (hash (P. 1 2)) (hash (P. 1 2))))
  (is (not= (hash (P. 1 2)) (hash (P. 1 3))))
  (is (= (hash [(P. 1 2)]) (hash [(P. 1 2)])))
  (is (not= (hash [(P. 1 2)]) (hash [(P. 1 3)])))
  (is (= (hash {:k (P. 1 2)}) (hash {:k (P. 1 2)})))
  (is (not= (hash {:k (P. 1 2)}) (hash {:k (P. 1 3)})))
  (is (= (hash (Q. 1 "s")) (hash (Q. 1 "s"))))
  (is (not= (hash (Q. 1 "s")) (hash (Q. 1 "t")))))

;; ── a reference field ────────────────────────────────────────────────────────────────────────────────────────────
(deftest a-reference-field-participates
  (testing "a string, a vector, a map, a keyword, nil"
    (is (= (Q. 1 "s") (Q. 1 "s")))
    (is (not= (Q. 1 "s") (Q. 1 "t")))
    (is (= (Q. "s" [1 2]) (Q. "s" [1 2])))
    (is (not= (Q. "s" [1 2]) (Q. "s" [1 3])))
    (is (= (Q. :k {:a [1 2]}) (Q. :k {:a [1 2]})))
    (is (not= (Q. :k {:a [1 2]}) (Q. :j {:a [1 2]})))
    (is (= (Q. 1 nil) (Q. 1 nil)))
    (is (not= (Q. 1 nil) (Q. 1 false))))
  (testing "another instance"
    (is (= (Q. (P. 1 2) nil) (Q. (P. 1 2) nil)))
    (is (not= (Q. (P. 1 2) nil) (Q. (P. 9 9) nil))))
  (testing "inside a holder"
    (is (= [(Q. "s" [1 2])] [(Q. "s" [1 2])]))
    (is (not= [(Q. "s" [1 2])] [(Q. "t" [1 2])]))
    (is (nil? (get {[(Q. 1 "s")] :hit} [(Q. 1 "t")])))
    (is (= :hit (get {[(Q. 1 "s")] :hit} [(Q. 1 "s")])))
    (is (nil? (get {[(Q. (P. 1 2) nil)] :hit} [(Q. (P. 9 9) nil)])))
    (is (= :hit (get {[(Q. (P. 1 2) nil)] :hit} [(Q. (P. 1 2) nil)])))
    (is (not= (hash {:k (Q. 1 "s")}) (hash {:k (Q. 1 "t")})))))

;; ── a float64 field: the number rules a vector's double follows ─────────────────────────────────────────────────────
(deftest a-float-field-follows-the-number-rules
  (is (= (F. 1.5) (F. 1.5)))
  (is (not= (F. 1.5) (F. 2.5)))
  (testing "0.0 equals -0.0, as (= [0.0] [-0.0])"
    (is (= (F. 0.0) (F. -0.0)))
    (is (= [(F. 0.0)] [(F. -0.0)])))
  (testing "NaN equals nothing, as (= [##NaN] [##NaN]) is false"
    (is (not= (F. ##NaN) (F. ##NaN)))
    (is (not= [(F. ##NaN)] [(F. ##NaN)])))
  (is (= [(F. 1.5)] [(F. 1.5)]))
  (is (not= [(F. 1.5)] [(F. 2.5)]))
  (is (nil? (get {[(F. 1.5)] :hit} [(F. 2.5)])))
  (is (= :hit (get {[(F. 1.5)] :hit} [(F. 1.5)]))))

(deftest every-field-kind-in-one-type
  (is (= (Rec. 7 1.5 true "station") (Rec. 7 1.5 true "station")))
  (is (not= (Rec. 7 1.5 true "station") (Rec. 8 1.5 true "station")))
  (is (not= (Rec. 7 1.5 true "station") (Rec. 7 2.5 true "station")))
  (is (not= (Rec. 7 1.5 true "station") (Rec. 7 1.5 false "station")))
  (is (not= (Rec. 7 1.5 true "station") (Rec. 7 1.5 true "other")))
  (is (= (hash (Rec. 7 1.5 true "station")) (hash (Rec. 7 1.5 true "station"))))
  (is (= (digest (Rec. 7 1.5 true "station")) (digest (Rec. 7 1.5 true "station"))))
  (is (not= (digest (Rec. 7 1.5 true "station")) (digest (Rec. 7 1.5 false "station")))))

;; ── an instance as a key and a member (`get` of one trapped before: vs.core/-c2-get3) ───────────────────────────────
