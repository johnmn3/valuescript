(ns macro-fn-values-and-unbound-test
  (:require [clojure.edn :as edn]
            [clojure.set :as set]
            [clojure.test :refer [deftest is testing]]))

;; Loaded code (a macro's body is, and every form of a program started from its records) reads a function the image holds as
;; a value that carries its name. MEASURED before (the macro image over round 2's pair, 2026-12-27):
;; - read through its Var, `(#'set/union a b)`, `(apply #'set/union …)`, and any call once a with-redefs had put the value
;;   back, threw the bare name, which no catch receives;
;; - a function wrapped by its own old value, with-redefs or alter-var-root, called the wrapper from the wrapper until the
;;   process ended;
;; - a call of a declared name with no root threw the bare name too.
;; Each expression runs in a macro's body, so that loaded code runs it, and leaves its answer as the macro's expansion.

(defn union-of [a b] (set/union a b))
(defn difference-of [a b] (set/difference a b))
(declare never)
(defn call-never [& args] (case (count args) 0 (never) 1 (never 1) (never 1 2)))
(defn message-of [f] (try (f) (catch Throwable e (.getMessage e))))

(defmacro var-calls []
  [(#'set/subset? #{1} #{1 2}) (count (#'set/union #{1} #{2})) (#'edn/read-string "[1]")])
(defmacro var-applied []
  [(count (apply #'set/union [#{1} #{2}])) (mapv #'edn/read-string ["1" "2"])])
(defmacro var-read []
  [(count (@#'set/union #{1} #{2})) ((var-get #'edn/read-string) "7") (= set/union @#'set/union)])
(defmacro after-with-redefs []
  [(with-redefs [set/union (fn [& _] :other)] (union-of #{1} #{2})) (count (union-of #{1} #{2}))])
(defmacro after-same-value []
  [(with-redefs [set/union set/union] (count (union-of #{1} #{2}))) (count (union-of #{1} #{2}))])
(defmacro kept-value []
  (let [f set/difference] (with-redefs [set/difference (fn [& _] :other)] (count (f #{1 2} #{2})))))
(defmacro wrapped-in-with-redefs []
  (let [f set/union]
    [(with-redefs [set/union (fn [& args] [:wrapped (count (apply f args))])] (union-of #{1} #{2}))
     (count (union-of #{1} #{2}))]))
(defmacro wrapped-through-the-var []
  (let [f @#'set/difference]
    (with-redefs [set/difference (fn [a b] [:wrapped (count (f a b))])] (difference-of #{1 2} #{2}))))
(defmacro wrapped-in-alter-var-root []
  (let [old set/difference]
    (alter-var-root #'set/difference (fn [f] (fn [a b] (conj (f a b) :wrapped))))
    (let [n (count (difference-of #{1 2} #{2}))]
      (alter-var-root #'set/difference (constantly old))
      [n (count (difference-of #{1 2} #{2}))])))
(defmacro never-called []
  (into [] (distinct (map message-of [#(call-never) #(call-never 1) #(call-never 1 2) #(apply never [1]) #(mapv never [1])]))))

(deftest a-function-read-through-its-var
  (is (= [true 2 [1]] (var-calls)))
  (is (= [2 [1 2]] (var-applied)))
  (is (= [2 7 true] (var-read))))

(deftest a-function-put-back
  (is (= [:other 2] (after-with-redefs)))
  (is (= [2 2] (after-same-value))))

(deftest a-value-is-the-function-it-was-read-as
  (is (= 1 (kept-value)))
  (is (= [[:wrapped 2] 2] (wrapped-in-with-redefs)))
  (is (= [:wrapped 1] (wrapped-through-the-var)))
  (is (= [2 1] (wrapped-in-alter-var-root))))

(deftest a-declared-name-with-no-root
  (is (= ["Attempting to call unbound fn: #'macro-fn-values-and-unbound-test/never"] (never-called))))
