;; vs-test-timeout: 240 — MEASURED 2026-11-16 on a 4-core box: this file compiles vs.merkle, vs.tier, vs.net.bytes
;; and vs.crypto with it, past the runner's 60 s; the deftests that need none of them are struct_value_test.vs.
(ns struct-value-digest-test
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
            [vs.base.net.pages :as tier]
            [vs.base.net.bytes :as bytes]
            [vs.crypto :as crypto]))

(deftype P [^:int32 x ^:int32 y])
(deftype P2 [^:int32 x ^:int32 y])
(deftype Q [a b])
(deftype F [^:float64 d])
(deftype Rec [^:int32 id ^:float64 score ^:boolean active name])

(defn- digest "the hex of v's 32-byte digest, as its reference carries it" [v]
  (bytes/hex (vs.core/rt-ssub (bytes/from-b64 (tier/root-text v)) 32 64)))

(def ^:private zeros "0000000000000000000000000000000000000000000000000000000000000000")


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

(deftest every-field-kind-in-one-type
  (is (= (Rec. 7 1.5 true "station") (Rec. 7 1.5 true "station")))
  (is (not= (Rec. 7 1.5 true "station") (Rec. 8 1.5 true "station")))
  (is (not= (Rec. 7 1.5 true "station") (Rec. 7 2.5 true "station")))
  (is (not= (Rec. 7 1.5 true "station") (Rec. 7 1.5 false "station")))
  (is (not= (Rec. 7 1.5 true "station") (Rec. 7 1.5 true "other")))
  (is (= (hash (Rec. 7 1.5 true "station")) (hash (Rec. 7 1.5 true "station"))))
  (is (= (digest (Rec. 7 1.5 true "station")) (digest (Rec. 7 1.5 true "station"))))
  (is (not= (digest (Rec. 7 1.5 true "station")) (digest (Rec. 7 1.5 false "station")))))

;; ── the wire refuses an instance by name (its shape and layout words are one slab's addresses) ──────────────────────
(deftest the-page-writers-refuse-an-instance-by-name
  (is (thrown-with-msg? clojure.lang.ExceptionInfo #"fixed-layout deftype instance is not written"
                        (tier/write-pages {:r (Q. "name" [1 2 3])} #{} (crypto/sha256 "struct-value-test"))))
  (is (thrown-with-msg? clojure.lang.ExceptionInfo #"fixed-layout deftype instance is not walked"
                        (vm/block-pages {:r (Q. "name" [1 2 3])} (fn [_] false))))
  (testing "a value holding none is written as before"
    (is (pos? (:blocks (tier/write-pages {:r ["name" [1 2 3]]} #{} (crypto/sha256 "struct-value-test 2")))))))
