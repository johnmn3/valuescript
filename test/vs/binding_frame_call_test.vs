;; binding_frame_call_test.vs — a thread with a dynamic binding in force calls by the root of every name it does not bind,
;; and by its binding of every name it does. program_runtime.vs's call caches (the redef site cache, the no-Var table, the
;; protocol call-site cache, the fn-value memo) ask whether THIS thread binds THE NAME, not whether it binds any: on the
;; default core cohost keeps clojure.main's frame open for the whole run, so the old question turned every cache off.
;; MEASURED before (2026-12-24, pair 7f39dc69ba6be0c3, `vs run`): (first v) 2,069 ns, 1,122 with that frame popped. These
;; are the answers the caches must keep giving.
(ns vs.binding-frame-call-test
  (:require [clojure.test :refer [deftest is testing]]))

(def ^:dynamic *other* 0)
(def ^:dynamic *f* (fn [x] [:root x]))
(def g (fn [x] [:g x]))
(defn call-f [x] (*f* x))
(defn call-g [x] (g x))

(defprotocol P (m [this]))
(defrecord A [])
(defrecord B [])
(extend-type A P (m [_] :a))

(deftest a-bound-name-reads-its-binding
  (binding [*other* 1]
    (is (= [[:root 1] [:root 2] [:root 3]] (mapv call-f [1 2 3])) "the root, called from one site again and again")
    (binding [*f* (fn [x] [:bound x])]
      (is (= [[:bound 1] [:bound 2]] (mapv call-f [1 2])) "the site read the root before; the name is bound now")
      (binding [*f* (fn [x] [:inner x])] (is (= [:inner 1] (call-f 1))))
      (is (= [:bound 3] (call-f 3)) "the inner frame popped"))
    (is (= [:root 4] (call-f 4)) "every frame of the name popped"))
  (is (= [:root 5] (call-f 5))))

(deftest a-root-changed-under-a-frame
  (binding [*other* 1]
    (is (= [:g 1] (call-g 1)))
    (with-redefs [g (fn [x] [:redef x])] (is (= [:redef 1] (call-g 1))))
    (is (= [:g 2] (call-g 2)))
    (alter-var-root #'g (fn [_] (fn [x] [:altered x])))
    (is (= [:altered 1] (call-g 1)))))

(deftest a-protocol-extended-under-a-frame
  (binding [*other* 1]
    (is (= [:a :a :a] (mapv m [(->A) (->A) (->A)])))
    (is (thrown? Exception (m (->B))))
    (extend-type B P (m [_] :b))
    (is (= [:b :a] (mapv m [(->B) (->A)])))
    (extend-type A P (m [_] :a2))
    (is (= [:a2 :b] (mapv m [(->A) (->B)])))))

(deftest a-future-carries-the-frame
  (binding [*f* (fn [x] [:conveyed x])]
    (is (= [:conveyed 1] @(future (call-f 1)))))
  (is (= [:root 1] @(future (call-f 1)))))
