(ns transients-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Transients edit in place. A vector's is a builder; a map's or a set's is the collection's root edited under the
;; kernel's transient discipline — writes go into the nodes it owns, the collection it came from is never touched,
;; and persistent! re-seals it into an ordinary map or set. A write after persistent! throws, as Clojure's does, and
;; so does a persistent write handed a live transient.

(defn- caught
  "what thunk throws, as a message (:returned when nothing is thrown)"
  [thunk]
  (try (do (thunk) :returned)
       (catch :default e (if (string? e) e (ex-message e)))))

(deftest a-map-transient-is-edited-in-place
  (let [m {:a 1 :b 2}
        t (transient m)]
    (is (identical? t (assoc! t :c 3)))
    (testing "reads see the writes"
      (is (= 3 (count t)))
      (is (= 3 (get t :c)))
      (is (= 3 (:c t)))
      (is (= 3 (t :c)))
      (is (contains? t :c))
      (is (= :none (get t :z :none))))
    (testing "the collection it came from is untouched"
      (is (= {:a 1 :b 2} m))
      (is (= 2 (count m))))
    (let [p (persistent! t)]
      (is (map? p))
      (is (= {:a 1 :b 2 :c 3} p))
      (is (= p {:c 3 :b 2 :a 1})))))

(deftest a-map-built-through-a-transient
  (let [p (persistent! (reduce (fn [t i] (assoc! t i (* i i))) (transient {}) (range 2000)))
        q (reduce (fn [m i] (assoc m i (* i i))) {} (range 2000))]
    (is (= 2000 (count p)))
    (is (= 3996001 (get p 1999)))
    (is (= q p))
    (testing "the re-sealed map is a value: equal, hashed and keyed as the persistent one is"
      (is (= (hash q) (hash p)))
      (is (= :found (get {q :found} p)))
      (is (contains? #{q} p)))
    (testing "and stays persistent"
      (is (= 2001 (count (assoc p :x 1))))
      (is (= 2000 (count p))))))

(deftest overwriting-a-key
  (let [t (transient {:a 1})]
    (assoc! t :a 2)
    (assoc! t :a 3)
    (is (= 1 (count t)))
    (is (= {:a 3} (persistent! t)))))

(deftest conj!-on-a-map
  (let [t (transient {})]
    (conj! t [:a 1])
    (conj! t {:b 2 :c 3})
    (conj! t nil)
    (is (= {:a 1 :b 2 :c 3} (persistent! t)))))

(deftest dissoc!-removes-in-place
  (let [m {:a 1 :b 2 :c 3}
        t (transient m)]
    (is (identical? t (dissoc! t :b)))
    (is (= 2 (count t)))
    (is (nil? (get t :b)))
    (dissoc! t :missing)
    (assoc! t :d 4)
    (is (= {:a 1 :c 3 :d 4} (persistent! t)))
    (is (= {:a 1 :b 2 :c 3} m))))

(deftest a-set-transient
  (let [s #{1 2}
        t (transient s)]
    (is (identical? t (conj! t 3)))
    (disj! t 1)
    (is (= 2 (count t)))
    (is (contains? t 3))
    (is (not (contains? t 1)))
    (let [p (persistent! t)]
      (is (set? p))
      (is (= #{2 3} p)))
    (is (= #{1 2} s))
    (is (= #{0 1 2 3 4} (persistent! (reduce conj! (transient #{}) (range 5)))))))

(deftest a-transient-of-a-transient-map-starts-fresh
  (let [p (persistent! (assoc! (transient {}) :a 1))
        t (transient p)]
    (assoc! t :b 2)
    (is (= {:a 1} p))
    (is (= {:a 1 :b 2} (persistent! t)))))

(deftest writes-after-persistent!-throw
  (let [t (transient {:a 1})
        p (persistent! t)]
    (is (= {:a 1} p))
    (is (= "Transient used after persistent! call" (caught (fn [] (assoc! t :b 2)))))
    (is (= "Transient used after persistent! call" (caught (fn [] (conj! t [:b 2])))))
    (is (= "Transient used after persistent! call" (caught (fn [] (dissoc! t :a)))))
    (is (= "Transient used after persistent! call" (caught (fn [] (persistent! t)))))
    (is (= {:a 1 :b 2} (assoc p :b 2)) "the persistent value it answered stays usable")
    (let [s (transient #{1})]
      (persistent! s)
      (is (= "Transient used after persistent! call" (caught (fn [] (conj! s 2)))))
      (is (= "Transient used after persistent! call" (caught (fn [] (disj! s 1))))))))

(deftest a-persistent-write-on-a-live-transient-throws
  (let [t (transient {:a 1})]
    (is (= "a transient is not persistent" (caught (fn [] (assoc t :b 2)))))
    (is (= "a transient is not persistent" (caught (fn [] (conj t [:b 2])))))
    (is (= "a transient is not persistent" (caught (fn [] (dissoc t :a)))))
    (is (= {:a 1} (persistent! t)))))

(deftest vectors-keep-their-builder
  (let [v [1 2 3]
        t (transient v)]
    (conj! t 4)
    (assoc! t 0 :x)
    (pop! t)
    (is (= 3 (count t)))
    (is (= [:x 2 3] (persistent! t)))
    (is (= [1 2 3] v))
    (is (= (vec (range 100)) (persistent! (reduce conj! (transient []) (range 100)))))))

;; (js/kr.memory_pages) — the linear memory's size in 64 KB pages. A persistent assoc copies the path from the root
;; to the entry on every write; a transient copies a node only the first time a write reaches it. MEASURED on the
;; builder that carries this (bake P1, 5809d3e7): 20,000 entries claimed 1,969 pages through a transient against 8,289
;; through assoc.
(deftest a-transient-map-build-claims-a-fraction-of-the-persistent-build
  (let [n 5000
        p0 (js/kr.memory_pages)
        a (reduce (fn [m i] (assoc m i i)) {} (range n))
        p1 (js/kr.memory_pages)
        b (persistent! (reduce (fn [t i] (assoc! t i i)) (transient {}) (range n)))
        p2 (js/kr.memory_pages)]
    (is (= a b))
    (is (< (* 2 (- p2 p1)) (- p1 p0)))))
