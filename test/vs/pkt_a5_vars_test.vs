(ns pkt-a5-vars-test
  "UP1 A5 — Clojure's Vars and metadata (2026-10-04: Vars become runtime values; meta, docstrings,
   arglists, ^:dynamic all work as in Clojure). Slice 1, vars as values: (var x) / #'x is a Var at top level and
   inside a fn — one block a name (identical?, a map key that reads back), printing #'ns/name, deref / var-get to what
   a value read of the name answers (a value def through its redefinitions and bindings, a defn, a core fn), callable
   with what it derefs to, var? true, fn? false, ifn? true; meta / reset-meta! / alter-meta! on a var. Before slice 1
   every (var x) was an emit gap (V <form> 0 … vs.jit-wasm/emit-gap) and var-get / alter-meta! / reset-meta! were
   refused at analysis (not in the core roster)."
  (:require [clojure.test :refer [deftest is testing]]))

(def x 5)
(def y 1)
(def vy #'y)
(def y 2)
(defn f [a b] (+ a b))
(defn g [] #'x)
(def ^:dynamic *d* 1)
(declare fwd)
(def vfwd #'fwd)
(defn fwd [] 42)

(deftest a-var-is-a-value
  (testing "the special form and the reader macro"
    (is (var? (var x)))
    (is (var? #'x))
    (is (var? #'f))
    (is (var? #'inc))
    (is (not (var? 5)))
    (is (not (var? :x)))
    (is (var? (g))))
  (testing "one var a name"
    (is (identical? #'x #'x))
    (is (identical? #'x (var x)))
    (is (= #'x #'x))
    (is (not= #'x #'y))
    (is (identical? (g) #'x))
    (is (identical? #'inc #'clojure.core/inc)))
  (testing "fn? and ifn?"
    (is (not (fn? #'f)))
    (is (ifn? #'f))))

(deftest a-var-prints-its-name
  (is (= "#'pkt-a5-vars-test/x" (pr-str #'x)))
  (is (= "#'pkt-a5-vars-test/x" (str #'x)))
  (is (= "#'clojure.core/inc" (pr-str #'inc)))
  (is (= "[#'pkt-a5-vars-test/f]" (pr-str [#'f]))))

(deftest a-var-derefs-to-its-value
  (testing "a value def"
    (is (= 5 @#'x))
    (is (= 5 (deref #'x)))
    (is (= 5 (var-get #'x)))
    (is (= 2 @vy) "a var taken before a redefinition reads the new value"))
  (testing "a defn and a core fn"
    (is (= 3 (@#'f 1 2)))
    (is (= 2 ((var-get #'inc) 1)))
    (is (identical? > (var-get #'clojure.core/>))))
  (testing "a declared fn, defined after its var was taken"
    (is (= 42 (@vfwd))))
  (testing "a dynamic binding"
    (is (= 2 (binding [*d* 2] @#'*d*)))
    (is (= 1 @#'*d*))))

(deftest a-var-is-callable
  (is (= 3 (#'f 1 2)))
  (is (= 2 ((var inc) 1)))
  (is (= [2 3] (mapv #'inc [1 2])))
  (is (= 3 (apply #'f [1 2])))
  (is (= 10 (apply #'+ [1 2 3 4]))))

(deftest a-var-keys-a-map
  (is (= 1 (get {#'x 1} #'x)))
  (is (contains? #{#'x #'y} #'y))
  (is (identical? #'x (first (keys {#'x 1})))))

(def mv 1)

(deftest a-var-has-its-own-meta
  (is (= {:k 7} (reset-meta! #'mv {:k 7})))
  (is (= {:k 7} (meta #'mv)))
  (is (= {:k 7 :j 1} (alter-meta! #'mv assoc :j 1)))
  (is (= 1 (:j (meta #'mv))))
  (is (= 9 (:q (alter-meta! #'mv assoc :q 9)))))
