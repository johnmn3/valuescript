(ns kernel-value-dispatch-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Pins the kernel paths the 2026-10-04 defect sweep (unit dsl, upcall zero) re-routed, by their answers:
;;   * closures.wat applies a closure through its dispatch table: clo-invoke<k> is a `call_indirect` of entry k, the
;;     invoke.d<k> chain (it imported invoke.d0-d3 from the bake before) — fn values applied at arity 0, 1, 2 and 3;
;;   * program-runtime.wat reaches core.vs's `get` with a not-found (`-c2-get3`) and the total `nth`
;;     (`coll-nth-total`) as member VALUES by name — clo-value-invoke3 -> the d3 chain's value arm — where it imported
;;     them before: a keyword or a collection applied as a fn with a not-found (apply-value-2), `ex-message` /
;;     `ex-data`, a multimethod's dispatch-value lookup, and `nth` past the fast paths.

(defn- pick [x] (if (pos? x) :a :b))
(defn- ap0 [f] (f))
(defn- ap3 [f] (f 1 10 100))

(defmulti area :shape)
(defmethod area :square [m] (* (:side m) (:side m)))
(defmethod area :default [_] :unknown)

(deftest closures-through-the-dispatch-table
  (testing "a fn value applied at each static arity"
    (is (= 7 (ap0 (fn [] 7))))
    (is (= 9 (ap0 (constantly 9))))
    (is (= [2 3 4] (mapv (fn [x] (+ x 1)) [1 2 3])))
    (is (= 10 (reduce (fn [a b] (+ a b)) [1 2 3 4])))
    (is (= 111 (ap3 (fn [a b c] (+ a b c)))))
    (is (= [1 10 100] (ap3 vector)))
    (is (= 3 (reduce-kv (fn [acc k v] (+ acc v)) 0 {:a 1 :b 2})))
    (let [f (fn [a b c] (+ a b c))]
      (is (= 6 (f 1 2 3)))
      (is (= 6 (apply f [1 2 3])))))
  (testing "closures capturing their environment"
    (let [k 5 f (fn [x] (* x k))]
      (is (= [5 10 15] (mapv f [1 2 3]))))
    (let [adder (fn [n] (fn [x] (+ x n)))]
      (is (= 13 ((adder 10) 3)))
      (is (= [11 12] (map (adder 10) [1 2])))))
  (testing "a closure handed through comp / partial"
    (is (= 8 ((comp inc (fn [x] (* 7 x))) 1)))
    (is (= 6 ((partial + 1 2) 3)))))

(deftest get-with-a-not-found-as-a-value
  (testing "a keyword applied as a fn with a not-found"
    (is (= 1 ((pick 1) {:a 1} :nf)))
    (is (= :nf ((pick -1) {:a 1} :nf)))
    (is (= 2 ((pick -1) {:b 2} :nf))))
  (testing "a collection applied as a fn with a not-found"
    (let [m {:a 1} s #{:x} v [:p :q]]
      (is (= 1 ((identity m) :a :nf)))
      (is (= :nf ((identity m) :zz :nf)))
      (is (= :x ((identity s) :x :nf)))
      (is (= :nf ((identity s) :y :nf)))
      (is (= :q ((identity v) 1 :nf)))
      (is (= :nf ((identity v) 9 :nf)))))
  (testing "ex-message / ex-data read the ex-info map"
    (let [e (ex-info "boom" {:code 42})]
      (is (= "boom" (ex-message e)))
      (is (= {:code 42} (ex-data e)))
      (is (= 42 (:code (ex-data e))))))
  (testing "a multimethod's dispatch-value lookup, and its :default"
    (is (= 9 (area {:shape :square :side 3})))
    (is (= :unknown (area {:shape :circle :r 1})))))

(deftest nth-past-the-fast-paths
  (testing "strings, lists and lazy seqs"
    (is (= "b" (str (nth "abc" 1))))
    (is (= 3 (nth '(1 2 3) 2)))
    (is (= 4 (nth (map inc [1 2 3]) 2)))
    (is (= 4 (nth (range 10) 4))))
  (testing "a not-found past the end"
    (is (= :nf (nth [1 2] 5 :nf)))
    (is (= :nf (nth '(1 2) 5 :nf)))
    (is (= :nf (nth "ab" 5 :nf)))
    (is (= nil (nth nil 0)))))
