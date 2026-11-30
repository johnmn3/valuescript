(ns p1-generic-paths-interop-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Wave 8 P1: the interop rows of p1_generic_paths_test.vs's doors (they need the Java shims a landed pair links):
;; a deftype's ILookup still answers through its valAt past the keyword door (core.vs prog-h-kw-door? keeps kind 2 on
;; the long path), and the multimethod's exact door leaves ambiguity and no-method to MultiFn's full choice. Every
;; assertion holds on JVM Clojure 1.12.

(deftype L [m]
  clojure.lang.ILookup
  (valAt [_ k] (if (= k :a) :from-valAt (get m k)))
  (valAt [_ k nf] (if (= k :a) :from-valAt (get m k nf))))

(derive ::c ::p1)
(derive ::c ::p2)
(defmulti ambiguous identity)
(defmethod ambiguous ::p1 [x] :p1)
(defmethod ambiguous ::p2 [x] :p2)

(defmulti no-default identity)
(defmethod no-default 1 [x] :one)

(deftest ilookup-past-the-keyword-door
  (let [l (L. {:a 1 :b 2})]
    (is (= :from-valAt (:a l)))
    (is (= :from-valAt (get l :a)))
    (is (= 2 (:b l)))
    (is (= 8 (get l :z 8)))))

(deftest multimethod-full-choice-past-the-exact-door
  (testing "ambiguity, then a preference"
    (is (thrown? IllegalArgumentException (ambiguous ::c)))
    (prefer-method ambiguous ::p1 ::p2)
    (is (= :p1 (ambiguous ::c))))
  (testing "no method"
    (is (= :one (no-default 1)))
    (is (thrown-with-msg? IllegalArgumentException #"No method in multimethod 'no-default' for dispatch value: 2"
          (no-default 2)))))
