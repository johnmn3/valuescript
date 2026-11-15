(ns pkt-b1-arity-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 packet B1, arity mismatches raise instead of trap (test/up1-conformance/WORK-ITEMS.md, WAT-REPORT.md). A fn
;; called at an arity it lacks raises Clojure's clojure.lang.ArityException — an IllegalArgumentException a `try`
;; catches — on every path a program calls through: a direct call, a closure through a value, a named fn through a value,
;; apply, a multi-arity or a variadic fn (THE LINK's F18 / F18b and program-runtime's $arity_throw). B1 adds: a count
;; past twenty reads "> 20" as Clojure's message spells it, and a keyword, a map, a set or a vector called through a
;; value with no args or with three raises the arity error (they are fns of one or two args) where it raised the
;; refusal of a value that is no fn. Operands go through `id` so no compile-time fold sees a constant.

(defn- thrown
  "the value f throws, or :no-throw"
  [f]
  (try (f) :no-throw (catch :default e e)))

(defn- cls [f] (:vs-type (thrown f)))
(defn- msg [f] (ex-message (thrown f)))

(defn- id [x] x)

(defn two [a b] [a b])
(defn many ([a] [:one a]) ([a b c] [:three a b c]))
(defn at-least-two [a b & more] [a b more])
(defn call0 [f] (f))
(defn call1 [f] (f 1))
(defn call2 [f] (f 1 2))

(deftest a-direct-call-at-a-missing-arity-raises
  (is (= "clojure.lang.ArityException" (cls #(two 1))))
  (is (= "Wrong number of args (1) passed to a fn" (msg #(two 1))))
  (is (= "Wrong number of args (3) passed to a fn" (msg #(two 1 2 3))))
  (is (= "Wrong number of args (2) passed to a fn" (msg #(many 1 2))))
  (is (= "Wrong number of args (1) passed to a fn" (msg #(at-least-two 1))))
  (is (= [:one 1] (many 1)))
  (is (= [1 2 [3 4]] (vec (at-least-two 1 2 3 4))))
  (is (= "Wrong number of args (2) passed to a fn" (msg #((fn [x] x) 1 2))))
  (is (= "Wrong number of args (0) passed to a fn" (msg #((fn [x] x))))))

(deftest a-call-through-a-value-at-a-missing-arity-raises
  (testing "a closure"
    (is (= "Wrong number of args (1) passed to a fn" (msg #(call1 (fn [] 1)))))
    (is (= "Wrong number of args (2) passed to a fn" (msg #(call2 (fn [a] a)))))
    (is (= "Wrong number of args (0) passed to a fn" (msg #(call0 (fn [a b] a)))))
    (is (= 3 (call0 #(+ 1 2)))))
  (testing "a named fn"
    (is (= "Wrong number of args (1) passed to a fn" (msg #(call1 two))))
    (is (= "Wrong number of args (2) passed to a fn" (msg #(call2 inc))))
    (is (= [1 2] (call2 two))))
  (testing "apply"
    (is (= "Wrong number of args (1) passed to a fn" (msg #(apply (fn [a b] a) [1]))))
    (is (= "Wrong number of args (1) passed to a fn" (msg #(apply two [1]))))
    (is (= [1 2] (apply two [1 2])))))

(deftest the-arity-error-is-an-illegal-argument-exception
  (is (= :ae (try (two (id 1)) (catch clojure.lang.ArityException e :ae))))
  (is (= :iae (try (two (id 1)) (catch IllegalArgumentException e :iae))))
  (is (= :rte (try (call2 (fn [a] a)) (catch RuntimeException e :rte))))
  (is (= :default (try (call1 (fn [] 1)) (catch :default e :default)))))

(deftest a-count-past-twenty-reads-more-than-twenty
  (is (= "Wrong number of args (> 20) passed to a fn" (msg #(apply (fn [x] x) (range 22)))))
  (is (= "Wrong number of args (> 20) passed to a fn" (msg #(apply (fn [x] x) (range 21)))))
  (is (= "Wrong number of args (20) passed to a fn" (msg #(apply (fn [x] x) (range 20)))))
  (is (= "Wrong number of args (> 20) pa" (subs (msg #(apply (fn [x] x) (range 22))) 0 30)))
  (is (= "clojure.lang.ArityException" (cls #(apply (fn [x] x) (range 22))))))

(deftest a-keyword-or-a-collection-is-a-fn-of-one-or-two-args
  (testing "the lookups it answers"
    (is (= 1 ((id :a) {:a 1})))
    (is (= :nf ((id :a) {} :nf)))
    (is (= 1 ((id {:a 1}) :a)))
    (is (= :nf ((id {:a 1}) :b :nf)))
    (is (= 1 ((id #{1}) 1)))
    (is (= 6 ((id [5 6]) 1))))
  (testing "no args, or three: the arity error"
    (is (= "clojure.lang.ArityException" (cls #((id :a)))))
    (is (= "Wrong number of args (0) passed to a fn" (msg #((id :a)))))
    (is (= "Wrong number of args (3) passed to a fn" (msg #((id :a) {} 1 2))))
    (is (= "Wrong number of args (0) passed to a fn" (msg #((id {:a 1})))))
    (is (= "Wrong number of args (3) passed to a fn" (msg #((id {:a 1}) :a 1 2))))
    (is (= "Wrong number of args (0) passed to a fn" (msg #((id #{1})))))
    (is (= "Wrong number of args (0) passed to a fn" (msg #((id [1 2])))))
    (is (= "Wrong number of args (3) passed to a fn" (msg #((id [1 2]) 0 1 2)))))
  (testing "a value that is no fn is still refused as one"
    (is (= "java.lang.ClassCastException" (cls #((id 42)))))
    (is (= "java.lang.NullPointerException" (cls #((id nil)))))
    (is (= "java.lang.ClassCastException" (cls #((id "s") 1 2 3))))))
