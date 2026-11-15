(ns conj-map-test
  (:require [clojure.test :refer [deftest is]]))

;; conj onto a map (Clojure's APersistentMap.cons): a [k v] vector's entry is assoc'd, a map's entries are merged and
;; nil adds nothing — in every call shape (a direct call, through a value, apply, reduce, swap!). Before: core.vs
;; prog--conj walled (rt-trap) on a map or nil argument, so `(conj {:a 1} {:b 2})` trapped.

(deftest conj-a-map-onto-a-map
  (is (= {:a 1 :b 2} (conj {:a 1} {:b 2})))
  (is (= {:a 3} (conj {:a 1} {:a 3})))
  (is (= {:a 1 :b 2 :c 3} (conj {:a 1} {:b 2 :c 3})))
  (is (= {:a 1} (conj {:a 1} {}))))

(deftest conj-nil-onto-a-map
  (is (= {:a 1} (conj {:a 1} nil)))
  (is (= {} (conj {} nil))))

(deftest conj-an-entry-onto-a-map
  (is (= {:a 1 :b 2} (conj {:a 1} [:b 2])))
  (is (= {:a 2} (conj {:a 1} [:a 2]))))

(deftest conj-onto-a-map-in-every-call-shape
  (let [f conj]
    (is (= {:a 1 :b 2} (f {:a 1} {:b 2})))
    (is (= {:a 1 :b 2 :c 3} (conj {:a 1} {:b 2} [:c 3])))
    (is (= {:a 1 :b 2 :c 3} (apply conj {:a 1} [{:b 2} [:c 3]])))
    (is (= {:a 1 :b 2 :c 3} (reduce conj {} [{:a 1} [:b 2] {:c 3}])))
    (is (= {:a 1 :b 2} (let [a (atom {:a 1})] (swap! a conj {:b 2}) @a)))
    (is (= {:a 1 :b 2} (let [a (atom {:a 1})] (swap! a conj {:b 2}))))))
