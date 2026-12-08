;; gaps: G12 · constraints: L14/C5
(ns slot-cid-test
  "L14 C5 (G12) — every child slot carries its child's page CID, inner offset and SHA-256 on the DEFAULT path, as in
   VSv1: nodeSet wrote the child's page CID and inner offset into the slot and sealed the child eagerly
   (1b37d45e:src/vs/eve/vec.js:280-296; eve/hamt.js:322-328; eve/set_native.js:179-182). Read through program_runtime.vs's
   rt-kstat-slot receipt: words 0..3 the slot's PAGE_CID@0, word 4 its INNER_OFFSET, words 5..8 the page CID of the region
   the inner offset lies in, words 9..16 the slot's SHA-256@80, words 17..24 the child block's own SHA-256@80.
   Fails today: the receipt does not exist on the committed builder, and the default write path leaves PAGE_CID@0 zero
   (eve.vs copy_block_sha_to_slot fills it only under AEGIS_SEAL 1; L14 §0 'Not ported (1)')."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- words [s from n] (mapv (fn [i] (bit-and (vs.core/rt-kstat-at s (+ from i)) 0xffffffff)) (range n)))
(defn- slot [c off]
  (let [s (vs.core/rt-kstat-slot c off)
        r {:cid (words s 0 4) :inner (vs.core/rt-kstat-at s 4) :region-cid (words s 5 4)
           :sha (words s 9 8) :child-sha (words s 17 8)}]
    (vs.core/rt-kstat-free s)
    r))
(def zero4 [0 0 0 0])
(def zero8 [0 0 0 0 0 0 0 0])

(defn- carries? [r]
  (and (not= zero4 (:cid r)) (= (:cid r) (:region-cid r))
       (not= zero8 (:sha r)) (= (:sha r) (:child-sha r))))

(deftest slot-carries-page-cid
  (testing "a map root's child slot (@261) names the page its child lies in"
    (let [r (slot (zipmap (range 40) (range 40)) 261)]
      (is (not= zero4 (:cid r)) "the slot's PAGE_CID is filled")
      (is (= (:cid r) (:region-cid r)) "and it is the CID of the child's page")))
  (testing "a vector root's tail (@273) and trie (@529) slots"
    (let [v (vec (range 70))]
      (is (carries? (slot v 273)))
      (is (carries? (slot v 529)))))
  (testing "a set root's child slot (@261: a program's set is a HAMT, program_runtime.vs setof)"
    (is (carries? (slot (set (range 40)) 261))))
  (testing "a list root's head slot (@261)"
    (is (carries? (slot (list 1 2 3 4 5) 261)))))

(deftest slot-carries-sha
  (testing "the slot's SHA-256 is the child's own seal, for a map, a vector and a set child"
    (let [m (slot (zipmap (range 40) (range 40)) 261)
          v (slot (vec (range 70)) 529)
          s (slot (set (range 40)) 261)]
      (is (and (not= zero8 (:sha m)) (= (:sha m) (:child-sha m))))
      (is (and (not= zero8 (:sha v)) (= (:sha v) (:child-sha v))))
      (is (and (not= zero8 (:sha s)) (= (:sha s) (:child-sha s)))))))

(deftest equal-values-seal-equal
  (testing "the page CID is addressing: two equal maps built at different addresses carry equal child SHAs"
    (let [a (slot (zipmap (range 60) (range 60)) 261)
          b (slot (into {} (map vector (range 60) (range 60))) 261)]
      (is (= (:sha a) (:sha b))))))

(deftest defer-leaves-sha-zero
  (testing "L14 C5 / L09 C13 (VSv1 1b37d45e:src/vs/eve/vec.js:280-296, hamt.js:157-168): under (set-defer-seal! true) a
            child slot's SHA field reads 32 zero bytes and its page CID is still filled"
    (let [prev (set-defer-seal! true)
          m (zipmap (range 40) (range 40))
          v (vec (range 70))
          _ (set-defer-seal! prev)
          r (slot m 261)
          t (slot v 529)]
      (is (false? prev) "the flag was off: set-defer-seal! answers the previous value")
      (is (= zero8 (:sha r)) "the map root's child slot: SHA deferred")
      (is (and (not= zero4 (:cid r)) (= (:cid r) (:region-cid r))) "and its page CID filled")
      (is (= zero8 (:sha t)) "a vector's trie slot too")
      (is (= m (zipmap (range 40) (range 40))) "the value built under the flag is the same value")))
  (testing "the flag cleared, a slot is eager again"
    (is (carries? (slot (zipmap (range 40) (range 40)) 261))))
  (testing "transduce defers for its body and restores the flag, also when the body throws"
    (is (= 6 (transduce (map inc) + [0 1 2])))
    (is (false? (set-defer-seal! false)) "restored after a transduction")
    (is (thrown? Exception (transduce (map (fn [x] (throw (ex-info "boom" {})))) + [1])))
    (is (false? (set-defer-seal! false)) "restored after a body that threw")))
