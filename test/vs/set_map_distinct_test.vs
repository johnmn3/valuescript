(ns set-map-distinct-test
  (:require [clojure.test :refer [deftest is]]))

;; sim-fixes-3 F13c (FIXES-sf3-f13.md §F13c): a set and a map with the same entries — #{1} and {1 1} — were `=`, and
;; one key. A program set is a kernel MAP root carrying knc-flag-set (+517 bit 0) with each member stored as an
;; entry, so `=` (program-runtime.wat $eqv_raw), which compared two map roots by their entries, and a key's content
;; image (kernel eve.vs copy_block_sha_to_slot: the root's own SHA, whose payload the flag lies outside of) both took
;; the one for the other. `=` now reads the flag, and a set's image carries it.

(defn bset [] (hash-set 1))      ;; #{1}, built
(defn bmap [] (hash-map 1 1))    ;; {1 1}, built

(deftest a-set-is-never-equal-to-a-map
  (is (not (= #{1} {1 1})))
  (is (not (= {1 1} #{1})))
  (is (not= #{1} {1 1}))
  (is (not (= #{} {})))
  (is (not (= {} #{})))
  (is (not (= #{1 2} {1 1 2 2})))
  (is (not (= #{:a} {:a :a})))
  (is (not (= #{nil} {nil nil})))
  (is (not (= (bset) (bmap))))
  (is (not (= #{1} (persistent! (assoc! (transient {}) 1 1)))))
  (is (not (= (sorted-set 1) {1 1})))
  (is (not (= [#{1}] [{1 1}])))
  (is (not (= {:a #{1}} {:a {1 1}})))
  (is (not (= (list #{1}) (list {1 1})))))

(deftest a-set-and-a-map-are-two-keys
  (is (nil? (get {#{1} :set} {1 1})))
  (is (nil? (get {{1 1} :map} #{1})))
  (is (not (contains? #{#{1}} {1 1})))
  (is (not (contains? #{{1 1}} #{1})))
  (is (nil? (get {#{} :set} {})))
  (is (nil? (get {{} :map} #{})))
  (is (nil? (get {#{1} :set} (bmap))))
  (is (nil? (get {[#{1}] :v} [{1 1}])))
  (is (nil? (get {[{1 1}] :v} [#{1}])))
  (is (not (contains? #{[#{1}]} [{1 1}])))
  ;; a map value: on a builder without F13b this misses for another reason (map values sealed by address)
  (is (nil? (get {{:a #{1}} :x} {:a {1 1}})))
  (is (= 2 (count (set [#{1} {1 1}]))))
  (is (= 2 (count (distinct [#{1} {1 1}]))))
  (is (= 2 (count (assoc {#{1} :set} {1 1} :map)))))

(deftest each-key-reads-back-as-its-own-kind
  (let [m (assoc {#{1} :set} {1 1} :map)]
    (is (= :set (get m #{1})))
    (is (= :map (get m {1 1})))
    (is (= #{:set :map} (set (vals m)))))
  ;; a key decodes through tkr's registry, which keeps the first block minted for a digest: whichever of #{1} and
  ;; {1 1} came first, one of these read back the other kind
  (is (set? (first (keys {#{1} :set}))))
  (is (map? (first (keys {{1 1} :map})))))

(deftest equal-sets-and-equal-maps-still-meet
  (is (= #{1} (bset)))
  (is (= {1 1} (bmap)))
  (is (= :set (get {#{1} :set} (bset))))
  (is (= :set (get {#{1 2} :set} (into #{} [2 1]))))
  (is (= :set (get {#{1} :set} (persistent! (conj! (transient #{}) 1)))))
  (is (contains? #{#{1}} (set [1])))
  (is (= :map (get {{1 1} :map} (bmap))))
  (is (= :v (get {[#{1}] :v} [(bset)])))
  (is (= #{1 2} (sorted-set 2 1)))
  (is (= :set (get {#{1 2} :set} (sorted-set 2 1))))
  (is (= {1 1} (sorted-map 1 1)))
  (is (= :map (get {{1 1} :map} (sorted-map 1 1))))
  (is (not= #{1} #{2}))
  (is (not= {1 1} {1 2})))
