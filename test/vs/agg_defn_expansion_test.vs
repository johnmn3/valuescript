(ns agg-defn-expansion-test
  "THE DEFN'S OWN EXPANSION is not a second definition (analyzer.vs agg-note-def!, agg-defn-expansion?). expand-defn
   writes a one-arity body of other than one form as one (do …). MEASURED 2026-12-14 on pair 539ea10656b49b46 and on the
   shipped pair: `(defn- push* [F k] (vswap! (:sk F) conj k) (grew F))` noted, then its `(def push* (fn push* [F k]
   (do …)))`, read [\"u3.cm/push*\" nil [:twice-defined] \"unknown\"], so THE OWNED CELL, ESC and F5 refused such a
   defn in every compile."
  (:require [clojure.test :refer [deftest is]]
            [vs.reader :as rd]
            [vs.analyzer :as an]))

(defn- rd1 [s] (js-nth (rd/read-string-all s nil) 0))
(defn- exp? [old new] (an/agg-defn-expansion? (rd1 old) (rd1 new)))
(defn- own-exp? [s] (let [f (rd1 s)] (an/agg-defn-expansion? f (an/apply-macro (an/f6-row-hn f) f))))

(deftest the-expanders-own-output-is-the-same-definition
  (is (own-exp? "(defn- push* [F k] (vswap! (:sk F) conj k) (grew F))"))
  (is (own-exp? "(defn f [a] (println a) :k \"s\" 1 a)"))
  (is (own-exp? "(defn f \"doc\" {:x 1} [a] (inc a) a)"))
  (is (own-exp? "(defn f [a])"))
  (is (own-exp? "(defn f [a] (inc a))"))
  (is (own-exp? "(defn f ([a] (inc a) a) ([a b] b))")))

(deftest a-one-arity-body-is-read-through-its-do
  (is (exp? "(defn- f [a] (inc a) a)" "(def f (fn f [a] (do (inc a) a)))"))
  (is (exp? "(defn f [a])" "(def f (fn f [a] (do)))"))
  (is (exp? "(defn f [a] (inc a))" "(def f (fn f [a] (inc a)))")))

(deftest a-redefinition-is-still-refused
  (is (not (exp? "(defn f [a] (inc a) a)" "(def f (fn f [a] (do (dec a) a)))")))
  (is (not (exp? "(defn f [a] (inc a) a)" "(def g (fn g [a] (do (inc a) a)))")))
  (is (not (exp? "(defn f [a] (inc a) a)" "(def f (fn f [b] (do (inc a) a)))")))
  (is (not (exp? "(defn f [a] (inc a) a)" "(def f (fn f [a] (do (inc a))))")))
  (is (not (exp? "(defn f [a] (inc a))" "(def f (fn f [a] (do (inc a) a)))")))
  (is (not (exp? "(defn f ([a] (inc a) a) ([a b] b))" "(def f (fn f ([a] (do (inc a) a)) ([a b] b)))"))))
