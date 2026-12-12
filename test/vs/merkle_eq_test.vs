;; vs-test-timeout: 120
(ns clojure.merkle-eq-lang)

;; MD-1 (docs/merkle/lanes/MD-1-report-2026-10-19.md) — `=` decided by the seals where they decide, and the walk where
;; they do not. This first namespace's `eq` is the core's own `=`, `vs.core/=` (until type-system unit N it was this
;; namespace's bare `=` under the language marker; MEASURED 2026-12-12 4:54 AM ET on pair 95a011ef, the two answer alike):
;; strict 0, which equates numbers across their kinds — `{:a 1}` and `{:a 1.0}` are `=` here and seal apart — so the
;; negative path (unequal seals answer false) never runs in it (C2). The deftests below call these.

(defn eq [a b] (vs.core/= a b))
(defn amap [n] (reduce (fn [m i] (assoc m i i)) {} (range n)))
(defn dmap [n] (reduce (fn [m i] (assoc m i i)) {} (reverse (range n))))

(ns merkle-eq-test
  (:require [clojure.test :refer [deftest is testing]]))

;; This namespace is a user namespace: strict 1, Clojure's `=`. Equal seals answer true (C1) unless a NaN / ±0.0 or an
;; identity-imaged value lies beneath (the doubles bit, C3); unequal seals answer false (C2) unless a value whose `=`
;; crosses an encoding lies beneath (a number but INT32, a nested vector). Every row is Clojure's answer; each
;; cross-representation row was measured at the base 8e6eb848c and must not move.

(defn asc [n] (reduce (fn [m i] (assoc m i i)) {} (range n)))
(defn desc [n] (reduce (fn [m i] (assoc m i i)) {} (reverse (range n))))
(defn tbuild [n] (persistent! (reduce (fn [t i] (assoc! t i i)) (transient {}) (shuffle (range n)))))

(deftest equal-collections-built-two-ways
  (is (= (asc 2000) (desc 2000)))
  (is (= (asc 2000) (tbuild 2000)))
  (is (= (vec (range 3000)) (into [] (range 3000))))
  (is (= (vec (range 3000)) (persistent! (reduce conj! (transient []) (range 3000)))))
  (is (= #{1 2 3 4 5} (into #{} (reverse (range 1 6)))))
  (is (= {:a {:b [1 2 3]}} {:a {:b (vec (range 1 4))}})))

(deftest unequal-collections
  (is (false? (= (asc 2000) (assoc (asc 2000) 7 -7))))
  (is (false? (= (asc 2000) (dissoc (asc 2000) 7))))
  (is (false? (= (vec (range 3000)) (assoc (vec (range 3000)) 2999 -1))))
  (is (false? (= {:a {:b [1 2 3]}} {:a {:b [1 2 4]}})))
  (is (false? (= #{1 2 3} #{1 2 4}))))

;; Unit 1: a vector a slice or a join built seals as the conj-built vector with the same elements, so an equal subvec
;; is the same map key and set member. MEASURED at 8e6eb848c: [true nil false nil] for the four lookups.
(deftest a-subvec-is-the-key-of-the-equal-vector
  (let [v (vec (range 100)) s (subvec v 50 90) w (vec (range 50 90))]
    (is (= s w))
    (is (= :hit (get {s :hit} w)))
    (is (contains? #{s} w))
    (is (= :hit (get {w :hit} s))))
  (is (= :hit (get {(subvec (vec (range 100)) 50 90) :hit} (vec (range 50 90)))))
  (let [v (vec (range 5000))]
    (is (= :hit (get {(subvec v 1 4000) :hit} (vec (range 1 4000)))))
    (is (= :hit (get {(subvec v 64 4000) :hit} (vec (range 64 4000)))))
    (is (= :hit (get {(subvec v 0 4000) :hit} (vec (range 4000)))))
    (is (= (conj (subvec v 1 4000) :x) (conj (vec (range 1 4000)) :x)))
    (is (= :hit (get {(conj (subvec v 1 4000) :x) :hit} (conj (vec (range 1 4000)) :x))))
    (is (= (pop (subvec v 3 70)) (vec (range 3 69))))
    (is (= 3998 (nth (subvec v 1 4000) 3997)))))

(deftest across-representations
  (is (= [1 2 3] '(1 2 3)))
  (is (= [1 2 3] (map identity [1 2 3])))
  (is (= [[1 2]] [(list 1 2)]))
  (is (= {:a [1 2]} {:a '(1 2)}))
  (is (= (sorted-map 1 1 2 2) {1 1 2 2}))
  (is (= {1 1 2 2} (sorted-map 1 1 2 2)))
  (is (= (sorted-set 1 2) #{1 2}))
  (is (= [(sorted-map 1 1)] [{1 1}])))

(deftest a-set-is-never-a-map
  (is (false? (= #{1} {1 1})))
  (is (false? (= {1 1} #{1})))
  (is (false? (= [#{1}] [{1 1}])))
  (is (false? (= {:k #{1}} {:k {1 1}}))))

(deftest nan-and-signed-zero
  (is (false? (= [##NaN] [##NaN])))
  (is (false? (= {:a ##NaN} {:a ##NaN})))
  (is (false? (= [[##NaN]] [[##NaN]])))
  (is (false? (= {:a [1 ##NaN]} {:a [1 ##NaN]})))
  (is (false? (= (conj (vec (range 100)) ##NaN) (conj (vec (range 100)) ##NaN))))
  (is (= [0.0] [-0.0]))
  (is (= {:a 0.0} {:a -0.0}))
  (is (= {:a {:b -0.0}} {:a {:b 0.0}}))
  (is (= (conj (vec (range 100)) 0.0) (conj (vec (range 100)) -0.0))))

;; Numbers whose `=` crosses an encoding seal apart: the negative path steps aside for them (ALIAS). MEASURED at
;; 8e6eb848c: `(get {[5] :hit} [5N])` and the parseLong / parseInt rows answer nil — they seal apart.
(deftest numbers-across-encodings
  (is (= [5] [5N]))
  (is (= [5] [(Long/parseLong "5")]))
  (is (= [5] [(Integer/parseInt "5")]))
  (is (= {:a 5} {:a 5N}))
  (is (= [5 6 7] [(Long/parseLong "5") 6 7]))
  (is (false? (= [1] [1.0])))
  (is (false? (= {:a 1} {:a 1.0})))
  (is (= [1.5] [(/ 3.0 2)])))

(deftest strings-and-keywords
  (is (false? (= {":a" 1} {:a 1})))
  (is (false? (= [":a"] [:a])))
  (is (= ["ab"] [(str "a" "b")]))
  (is (= [:a] [(keyword "a")]))
  (is (= [(apply str (repeat 300 "x"))] [(apply str (repeat 300 "x"))])))

(defrecord R [a])
(deftype T [a])

;; a record carries its kind outside the seal (the root's metadata word): never seal-decided, nested too. A deftype
;; instance (a fixed-layout struct block) is a value sealed by its type and its fields (lane M struct-defect,
;; 2026-11-16; the operator's ruling of 2026-11-15: "We have strong equality in VS, with merkle hashing everywhere"):
;; equal fields are `=`, a field apart is not — the two rows below pinned `false` for equal fields before.
(deftest records-and-deftypes
  (is (= (->R 1) (->R 1)))
  (is (false? (= (->R 1) {:a 1})))
  (is (false? (= [(->R 1)] [{:a 1}])))
  (is (= [(->R 1)] [(->R 1)]))
  (is (= (T. 1) (T. 1)))
  (is (= [(T. 1)] [(T. 1)]))
  (is (false? (= (T. 1) (T. 2))))
  (is (false? (= [(T. 1)] [(T. 2)])))
  (is (false? (= (T. 1) (->R 1))))
  (is (false? (= [(T. 1)] [{:a 1}]))))

;; set-defer-seal! defers the child images in a parent's slots; the roots are sealed all the same, so a deferred build
;; is decided like any other — and a NaN beneath one still steps aside (its bit computed with the deferred image)
(deftest a-deferred-seal-operand
  (let [p (set-defer-seal! true)
        a (asc 300) v (vec (range 500)) n (conj (vec (range 40)) ##NaN) z (conj (vec (range 40)) 0.0)
        _ (set-defer-seal! p)]
    (is (= a (desc 300)))
    (is (false? (= a (assoc (desc 300) 3 -3))))
    (is (= v (vec (range 500))))
    (is (false? (= n (conj (vec (range 40)) ##NaN))))
    (is (= z (conj (vec (range 40)) -0.0)))))

;; the core's own `=` (vs.core/=): strict 0
(deftest strict-zero
  (is (true? (clojure.merkle-eq-lang/eq {:a 1} {:a 1.0})))
  (is (true? (clojure.merkle-eq-lang/eq [1] [1.0])))
  (is (true? (clojure.merkle-eq-lang/eq (clojure.merkle-eq-lang/amap 500) (clojure.merkle-eq-lang/dmap 500))))
  (is (false? (clojure.merkle-eq-lang/eq (clojure.merkle-eq-lang/amap 500) (assoc (clojure.merkle-eq-lang/dmap 500) 1 -1))))
  (is (false? (clojure.merkle-eq-lang/eq [##NaN] [##NaN])))
  (is (true? (clojure.merkle-eq-lang/eq [0.0] [-0.0])))
  (is (false? (clojure.merkle-eq-lang/eq #{1} {1 1})))
  (is (true? (clojure.merkle-eq-lang/eq [[1 2]] [(list 1 2)]))))
