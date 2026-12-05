;; vs-test-timeout: 1800
(ns merkle-opening-1m-test
  "THE REGION OPENING at 1,000,000 entries (merkle_opening_test.vs carries the 10 and 10,000 rows and the refusals): a
   map write (a key added, a key replaced) and a vector append and assoc over trees of a million entries verify from
   the opening's images alone, no block faulted in while verifying. The trees are built once per row; each build
   and each opening/verify is timed and printed on its RESULT line, so the cost of the scale is measured, not guessed.
   The network walk's graft (vs.base.net.walk/delta) is not recomputed here — it walks both whole trees; the 10,000 rows
   pin the opening's lists to it. A tampered image, a missing block and an unclaimed change are refused by name at
   this size too."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.merkle :as m]
            [vs.base.bin :as bytes]))

(defn- ms-since [t0] (quot (- (System/nanoTime) t0) 1000000))
(defn- image [v] (vs.core/rt-block-image-bin (vs.core/rt-addr v)))
(defn- faults []
  (let [s (vs.core/rt-kstat-tier)]
    (try [(vs.core/rt-kstat-at s 1) (vs.core/rt-kstat-at s 2) (vs.core/rt-kstat-at s 3)]
         (finally (vs.core/rt-kstat-free s)))))
(defn- detached [op] (into {} (map (fn [kv] [(first kv) (bytes/unhex (bytes/hex (second kv)))])) op))
(defn- side [v path i] (nth (get (:values v) path) i))

(defn- row! [what n build-ms r0 r1 p]
  (let [t0 (System/nanoTime)
        o (m/opening* r0 r1 [p])
        open-ms (ms-since t0)
        op (detached (:opening o))
        f0 (faults)
        t1 (System/nanoTime)
        v (m/verify-opening (m/value-band r0) (image r1) [p] op {:branch (:branch o) :retired (:retired o)})
        verify-ms (ms-since t1)]
    (is (= f0 (faults)) "no block faulted in while verifying")
    (is (true? (:ok v)) (pr-str (dissoc v :values)))
    (is (= (set (keys (:opening o))) (into (set (:branch o)) (:retired o))) "the opening is branch ∪ retired")
    (println (str "RESULT: " what " n=" n " build-ms=" build-ms " opening-ms=" open-ms " verify-ms=" verify-ms
                  " blocks=" (count (:opening o)) " bytes=" (m/opening-bytes (:opening o)) " reads=" (:reads v)
                  " branch=" (count (:branch o)) " retired=" (count (:retired o)) " ok=" (:ok v)))
    v))

(def ^:private N 1000000)

(defn- refusals!
  "a tampered image, a missing block and a change no claim names (r1x, at px) are each refused by name"
  [what r0 r1 p r1x px]
  (let [o (m/opening* r0 r1 [p])
        inner (or (first (remove (fn [k] (or (= k (:old-key o)) (= k (:new-key o)))) (:branch o))) (:old-key o))
        img (get (:opening o) inner)
        bad (bytes/join [(bytes/slice img 0 3) (bytes/of-ints [(bit-xor 1 (bytes/at img 3))]) (bytes/slice img 4 (bytes/len img))])
        vt (m/verify-opening (m/value-band r0) (image r1) [p] (assoc (detached (:opening o)) inner bad))
        vm (m/verify-opening (m/value-band r0) (image r1) [p] (dissoc (detached (:opening o)) inner))
        ox (m/opening* r0 r1x [p px])
        vx (m/verify-opening (m/value-band r0) (image r1x) [p] (detached (:opening ox)))]
    (is (= :claim/opening-hash (:reason vt)) (pr-str vt))
    (is (= inner (:sha (:detail vt))))
    (is (= :claim/opening-incomplete (:reason vm)) (pr-str vm))
    (is (= inner (:sha (:detail vm))))
    (is (= :claim/extra-change (:reason vx)) (pr-str vx))
    (is (= px (:path (:detail vx))))
    (println (str "RESULT: refusals " what " n=" N " tampered=" (:reason vt) " missing=" (:reason vm)
                  " unclaimed=" (:reason vx) " " (pr-str (:path (:detail vx)))))))

(deftest map-1m-verifies
  (let [t0 (System/nanoTime)
        m0 (persistent! (reduce (fn [t i] (assoc! t (str "k" i) (str "v" i))) (transient {}) (range N)))
        build-ms (ms-since t0)]
    (is (= N (count m0)))
    (testing "a key added"
      (let [p ["fresh"] v (row! "map-add" N build-ms m0 (assoc m0 "fresh" "new value") p)]
        (is (false? (:present (side v p 0))))
        (is (= "new value" (:value (side v p 1))))
        (is (= {:kind :map :count (inc N)} (:in (side v p 1))))))
    (testing "a key replaced"
      (let [p ["k424242"] v (row! "map-replace" N build-ms m0 (assoc m0 "k424242" "replaced") p)]
        (is (= "v424242" (:value (side v p 0))))
        (is (= "replaced" (:value (side v p 1))))))
    (testing "refusals by name"
      (let [m1 (assoc m0 "fresh" "x")] (refusals! "map" m0 m1 ["fresh"] (assoc m1 "k5" "other") ["k5"])))))

(deftest vector-1m-verifies
  (let [t0 (System/nanoTime)
        v0 (persistent! (reduce (fn [t i] (conj! t i)) (transient []) (range N)))
        build-ms (ms-since t0)]
    (is (= N (count v0)))
    (testing "an append"
      (let [p [N] v (row! "vec-append" N build-ms v0 (conj v0 -1) p)]
        (is (false? (:present (side v p 0))))
        (is (= -1 (:value (side v p 1))))
        (is (= (inc N) (:count (:in (side v p 1)))))))
    (testing "an element replaced deep in the trie"
      (let [p [654321] v (row! "vec-assoc" N build-ms v0 (assoc v0 654321 :x) p)]
        (is (= 654321 (:value (side v p 0))))
        (is (= :x (:value (side v p 1))))))
    (testing "refusals by name"
      (let [v1 (conj v0 -1)] (refusals! "vector" v0 v1 [N] (assoc v1 3 :z) [3])))))
