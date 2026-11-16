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
