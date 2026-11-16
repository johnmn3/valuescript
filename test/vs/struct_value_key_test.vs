(ns struct-value-key-test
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
(deftest an-instance-is-a-key-by-its-fields
  (is (= :hit (get {(P. 1 2) :hit} (P. 1 2))))
  (is (nil? (get {(P. 1 2) :hit} (P. 1 3))))
  (is (nil? (get {(P. 1 2) :hit} (P2. 1 2))))
  (let [p (P. 1 2)] (is (= :hit (get {p :hit} p))))
  (is (contains? {(P. 1 2) 1} (P. 1 2)))
  (is (not (contains? {(P. 1 2) 1} (P. 1 3))))
  (is (= 1 (count (assoc {(P. 1 2) 1} (P. 1 2) 2))))
  (is (= 2 (get (assoc {(P. 1 2) 1} (P. 1 2) 2) (P. 1 2))))
  (is (= 2 (count (assoc {(P. 1 2) 1} (P. 1 3) 2))))
  (is (= 0 (count (dissoc {(P. 1 2) 1} (P. 1 2)))))
  (is (= :hit ({(P. 1 2) :hit} (P. 1 2))))
  (is (some? (find {(P. 1 2) :hit} (P. 1 2))))
  (is (= 2 (get (update {(P. 1 2) 1} (P. 1 2) inc) (P. 1 2))))
  (is (= 1 (count (select-keys {(P. 1 2) 1} [(P. 1 2)]))))
  (is (= 1 (count (merge {(P. 1 2) 1} {(P. 1 2) 2}))))
  (is (= 2 (.-y (first (keys {(P. 1 2) 1})))))
  (is (= :hit (get {(Q. (P. 1 2) "s") :hit} (Q. (P. 1 2) "s"))))
  (is (= :hit (get {(F. 1.5) :hit} (F. 1.5))))
  (is (= :hit (get {(Rec. 7 1.5 true "station") :hit} (Rec. 7 1.5 true "station"))))
  (is (nil? (get {(Rec. 7 1.5 true "station") :hit} (Rec. 7 1.5 false "station")))))

(deftest an-instance-is-a-member-by-its-fields
  (is (contains? #{(P. 1 2)} (P. 1 2)))
  (is (not (contains? #{(P. 1 2)} (P. 1 3))))
  (is (= 1 (count (conj #{(P. 1 2)} (P. 1 2)))))
  (is (= 2 (count (conj #{(P. 1 2)} (P. 1 3)))))
  (is (= 0 (count (disj #{(P. 1 2)} (P. 1 2)))))
  (is (= 1 (count (into #{} [(P. 1 2) (P. 1 2)]))))
  (is (= 2 (count (distinct [(P. 1 2) (P. 1 2) (P. 1 3)]))))
  (is (= 2 (count (frequencies [(P. 1 2) (P. 1 2) (P. 1 3)]))))
  (is (= 2 (get (frequencies [(P. 1 2) (P. 1 2) (P. 1 3)]) (P. 1 2))))
  (is (= 1 (count (group-by identity [(P. 1 2) (P. 1 2)]))))
  (is (= 2 (count (dedupe [(P. 1 2) (P. 1 2) (P. 1 3)])))))

(deftest a-key-built-apart-is-the-same-key
  (testing "a string built at run time, a double computed"
    (let [built (str "a" (count [1]))]
      (is (= (Q. 1 "a1") (Q. 1 built)))
      (is (= :hit (get {(Q. 1 "a1") :hit} (Q. 1 built))))
      (is (= :hit (get {[(Q. 1 "a1")] :hit} [(Q. 1 built)]))))
    (is (= (Q. 1.5 nil) (Q. (+ 1.0 0.5) nil)))
    (is (= :hit (get {(Q. 1.5 nil) :hit} (Q. (+ 1.0 0.5) nil)))))
  (testing "0.0 and -0.0 in a float64 field are one key, as (get {[0.0] :hit} [-0.0]) is :hit"
    (is (= :hit (get {(F. 0.0) :hit} (F. -0.0))))
    (is (= :hit (get {[(F. 0.0)] :hit} [(F. -0.0)])))))

;; ── an atom ──────────────────────────────────────────────────────────────────────────────────────────────────────
(deftest a-round-trip-through-an-atom-keeps-equality
  (let [a (atom nil)
        p (P. 1 2)]
    (reset! a p)
    (is (= @a p))
    (is (= @a (P. 1 2)))
    (is (not= @a (P. 1 3)))
    (is (= 2 (.-y @a)))
    (reset! a [(P. 1 2) (Q. "s" [1 2])])
    (is (= @a [(P. 1 2) (Q. "s" [1 2])]))
    (is (not= @a [(P. 1 2) (Q. "t" [1 2])]))
    (swap! a conj (P. 3 4))
    (is (= (P. 3 4) (peek @a)))
    (reset! a {(P. 1 2) :v})
    (is (= :v (get @a (P. 1 2))))
    (is (nil? (get @a (P. 1 3))))))

;; ── reads are untouched by the seal ────────────────────────────────────────────────────────────────────────────────
(deftest a-sealed-instance-reads-as-before
  (let [p (P. 1 2)
        r (Rec. 7 1.5 true "station")
        _ [(hash p) (get {p 1} p) #{r} [p r]]]
    (is (= 1 (.-x p)))
    (is (= 2 (.-y p)))
    (is (= 7 (.-id r)))
    (is (= 1.5 (.-score r)))
    (is (true? (.-active r)))
    (is (= "station" (.-name r)))
    (is (instance? P p))
    (is (not (instance? P2 p)))))

;; ── the wire refuses an instance by name (its shape and layout words are one slab's addresses) ──────────────────────
(deftest the-page-writers-refuse-an-instance-by-name
  (is (thrown-with-msg? clojure.lang.ExceptionInfo #"fixed-layout deftype instance is not written"
                        (tier/write-pages {:r (Q. "name" [1 2 3])} #{} (crypto/sha256 "struct-value-test"))))
  (is (thrown-with-msg? clojure.lang.ExceptionInfo #"fixed-layout deftype instance is not walked"
                        (vm/block-pages {:r (Q. "name" [1 2 3])} (fn [_] false))))
  (testing "a value holding none is written as before"
    (is (pos? (:blocks (tier/write-pages {:r ["name" [1 2 3]]} #{} (crypto/sha256 "struct-value-test 2")))))))
