(ns struct-value-test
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
(deftest a-holder-finds-only-its-own-key
  (testing "the wrong key answers nil"
    (is (nil? (get {[(P. 1 2)] :hit} [(P. 1 3)])))
    (is (nil? (get {{:k (P. 1 2)} :hit} {:k (P. 1 3)})))
    (is (nil? (get {[(P. 1 2)] :hit} [(P2. 1 2)]))))
  (testing "the equal key answers its entry"
    (is (= :hit (get {[(P. 1 2)] :hit} [(P. 1 2)])))
    (is (= :hit (get {{:k (P. 1 2)} :hit} {:k (P. 1 2)}))))
  (testing "two keys apart in a field are two entries, two members"
    (is (= 2 (count (assoc {[(P. 1 2)] :a} [(P. 1 3)] :b))))
    (is (= :a (get (assoc {[(P. 1 2)] :a} [(P. 1 3)] :b) [(P. 1 2)])))
    (is (= 2 (count (conj #{[(P. 1 2)]} [(P. 1 3)]))))
    (is (not (contains? #{[(P. 1 2)]} [(P. 7 7)])))
    (is (= 2 (count (distinct [[(P. 1 2)] [(P. 1 3)]]))))
    (is (= 3 (count (frequencies [[(P. 1 2)] [(P. 1 3)] [(P. 4 4)]]))))))

(deftest a-map-answers-its-own-key
  (let [m1 {[(P. 5 6)] :a}
        k2 (first (keys {[(P. 8 9)] :b}))]
    (is (= 1 (count m1)))
    (is (= 8 (.-x (first k2))))))

(deftest the-digest-covers-the-type-and-the-fields
  (is (= (digest [(P. 1 2)]) (digest [(P. 1 2)])))
  (is (not= (digest [(P. 1 2)]) (digest [(P. 1 3)])))
  (is (not= (digest [(P. 1 2)]) (digest [(P2. 1 2)])))
  (is (= (digest (P. 1 2)) (digest (P. 1 2))))
  (is (not= (digest (P. 1 2)) (digest (P. 1 3))))
  (is (not= (digest (P. 1 2)) (digest (P2. 1 2))))
  (is (not= zeros (digest (P. 1 2))))
  (is (not= (digest {:k (Q. 1 "s")}) (digest {:k (Q. 1 "t")}))))

(deftest the-pruned-diff-reports-an-instance-that-changed
  (is (= [[:k]] (vm/diff-paths {:k (P. 1 2)} {:k (P. 1 3)})))
  (is (= [] (vm/diff-paths {:k (P. 1 2)} {:k (P. 1 2)})))
  (is (= #{[:k] [:j]} (set (vm/diff-paths {:k (P. 1 2) :j 1} {:k (P. 1 3) :j 2}))))
  (is (= [[0]] (vm/diff-paths [(P. 1 2)] [(P. 1 3)]))))

;; ── `=` ──────────────────────────────────────────────────────────────────────────────────────────────────────────
(deftest equal-fields-are-equal
  (is (= (P. 1 2) (P. 1 2)))
  (is (not= (P. 1 2) (P. 1 3)))
  (let [p (P. 1 2)] (is (= p p)))
  (is (= [(P. 1 2)] [(P. 1 2)]))
  (is (not= [(P. 1 2)] [(P. 1 3)]))
  (is (= {:k (P. 1 2)} {:k (P. 1 2)}))
  (is (not= {:k (P. 1 2)} {:k (P. 1 3)}))
  (is (= (list (P. 1 2)) [(P. 1 2)])))

(deftest two-types-of-one-field-list-are-apart
  (is (not= (P. 1 2) (P2. 1 2)))
  (is (not= [(P. 1 2)] [(P2. 1 2)]))
  (is (not= (hash (P. 1 2)) (hash (P2. 1 2)))))

(deftest an-instance-equals-nothing-but-an-instance
  (is (not= (P. 1 2) {:x 1 :y 2}))
  (is (not= (P. 1 2) [1 2]))
  (is (not= (P. 1 2) nil))
  (is (not= nil (P. 1 2)))
  (is (not= (P. 1 2) 1)))

;; ── `hash` ───────────────────────────────────────────────────────────────────────────────────────────────────────
