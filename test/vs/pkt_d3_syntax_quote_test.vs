(ns pkt-d3-syntax-quote-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as cstr]))

;; UP1 packet D3 (test/up1-conformance/WORK-ITEMS.md): syntax-quote as Clojure's reader expands it, and the core macros
;; and special forms a template names through clojure.core (analyzer.vs, SYNTAX-QUOTE and clj-core-head?). Before
;; (builder f87257fc) a template qualified every symbol to the current namespace as a symbol NAMED "ns/x" (unequal to
;; the reader's ns/x), took foo# literally, quoted a map or set template whole (its unquotes unexpanded), and
;; `(clojure.core/cond …)` was a call of a var that tripped.

(defn- id [x] x)

(deftest symbols-resolve-as-the-reader-resolves-them
  (testing "an unmapped name qualifies to this namespace, a core name to clojure.core"
    (is (= (quote pkt-d3-syntax-quote-test/foo) `foo))
    (is (= (quote clojure.core/str) `str))
    (is (= (quote clojure.core/when) `when))
    (is (= (quote clojure.core/let) `let))
    (is (= (quote clojure.core/defmacro) `defmacro)))
  (testing "clojure.core's values: before (main 5febf4addbf, 2026-12-26) each qualified to this namespace"
    (is (= (quote clojure.core/print-method) `print-method))
    (is (= (quote clojure.core/print-dup) `print-dup))
    (is (= (quote clojure.core/default-data-readers) `default-data-readers))
    (is (= (quote clojure.core/Inst) `Inst)))
  (testing "a special form and & stay bare; an alias resolves"
    (is (= (quote if) `if))
    (is (= (quote &) `&))
    (is (= (quote clojure.string/join) `cstr/join)))
  (testing "a symbol this namespace defines qualifies to it"
    (is (= (quote pkt-d3-syntax-quote-test/id) `id))))

(deftest auto-gensyms
  (testing "foo# is one gensym across its template, a fresh one in the next"
    (let [s `[meow# meow#]] (is (= (first s) (second s))))
    (is (not= `meow# `meow#))
    (is (nil? (namespace `meow#))))
  (testing "a template's let binds its gensym, and the body reads it"
    (let [form `(let [a# 3] a#)]
      (is (= (quote clojure.core/let) (first form)))
      (is (= (first (second form)) (nth form 2))))))

(deftest collection-templates
  (is (= [1 2] `[1 ~(+ 1 (id 1))]))
  (is (= {:a 2} `{:a ~(+ 1 (id 1))}))
  (is (= #{2} `#{~(+ 1 (id 1))}))
  (is (= [1 2 3] `[~@(list 1 2 3)]))
  (is (= {:a 1 :b 2} `{~@[:a 1] ~@[:b 2]}))
  (is (= (quote (clojure.core/str 1 2 3)) `(str ~@[1 2 3])))
  (is (= (quote (clojure.core/str)) `(str ~@[]))))

(deftest a-quoted-backtick-is-its-expansion
  (let [f (quote `foo)]
    (is (= [true true "foo"] [(seq? f) (= (quote quote) (first f)) (name (second f))]))))

(deftest qualified-core-macros-and-special-forms
  (is (= :yes (clojure.core/let [x 1] (clojure.core/when x :yes))))
  (is (= [:g 9] (clojure.core/letfn [(g [x] [:g x])] (g 9))))
  (is (= :two (clojure.core/cond (= 1 (id 2)) :one :else :two)))
  (is (= 6 (clojure.core/-> 1 (+ 2) (* 2))))
  (is (= 3 ((clojure.core/fn [a b] (+ a b)) 1 2))))

;; ` ~ ~@ read as clojure.core's symbols (reader.vs reader-wrap-core): quoted data holds clojure.core/unquote, and a
;; var may be named syntax-quote — a backtick in the same namespace is still the reader's. Before (builder f87257fc)
;; all three read bare, and (defn syntax-quote …) was refused as a special form's name.
(defn syntax-quote [a b] [:sq a b])

(deftype Boxed [v])
(defmacro prints-as [t text] `(defmethod print-method ~t [x# w#] (.write w# ~text)))
(prints-as Boxed "#boxed")

(deftest a-template-gives-print-method-a-method   ;; before: "defmethod: not a multimethod" as the namespace loaded
  (is (= "#boxed" (pr-str (->Boxed 1))))
  (is (= "[#boxed]" (pr-str [(->Boxed 1)]))))

(deftest reader-markers
  (is (= (quote clojure.core/unquote) (first (quote ~x))))
  (is (= (quote clojure.core/unquote-splicing) (first (quote ~@x))))
  (let [v (quote [a `b ~(quote c)])]
    (is (= (quote clojure.core/unquote) (first (nth v 2))))
    (is (= "b" (name (second (second v))))))
  (testing "a var named syntax-quote is an ordinary var"
    (is (= [:sq 1 2] (syntax-quote 1 2)))
    (is (= (quote pkt-d3-syntax-quote-test/syntax-quote) `syntax-quote))
    (is (= [1 2] `[1 ~(+ 1 (id 1))]))))
