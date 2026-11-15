(ns keyword-ns-reads-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; KEYWORD LITERALS COMPILE AND EVALUATE (U1.1, model-migration Act 1). The compiler reads a keyword's namespace in
;; 38 places (vs.reader/keyword-ns since this change; `(.-ns k)` before). The analyzer's var-member guard (UP1,
;; f46ab8b288) lowered each `(.-ns k)` to `(if (var? k) …)`, so a universe minted by a builder that carries the guard
;; called `var?` BY NAME inside the compiler, where no `var?` is defined: every keyword literal stopped the compile at
;; analysis — MEASURED on builder 15cdd5f897af8d8e: `(println :a)` → `X 2 0 1377 var?`, and the same for {:a 1},
;; ^:private, a docstring def, defn and defmacro (they build :arglists / :doc maps). Each assertion below reaches one of
;; the rewritten reads: the literal path (auto-kw? / resolve-auto-kw), the namespaced map (vs.reader/ns-map-key), case
;; constants (vs.macros/case-const-eq? / case-const-text), defn metadata (defn-meta-entries), destructuring
;; (ed-map / ed-simple-keys), and the macro interpreter's keyword reads (mx-kw-text, mx=, mx-core-str, mx-core-pred).

(def ^:private priv 3)
(def documented "a docstring" 4)
(defn twice "doubles x" [x] (* 2 x))
(defmacro kw-ns-at-expansion [k] (namespace k))
(defmacro kw-qualified-at-expansion? [k] (qualified-keyword? k))
(defmacro kw-text-at-expansion [k] (pr-str k))
(defmacro kw-same-at-expansion? [a b] (= a b))

(deftest keyword-literals-compile-and-evaluate
  (is (= ":a" (str :a)))
  (is (= 1 (:a {:a 1})))
  (is (= [3 4 8] [priv documented (twice 4)]))
  (is (= "doubles x" (:doc (meta #'twice))))
  (is (true? (:private (meta #'priv)))))

(deftest auto-resolved-keywords-read-their-namespace
  (is (= :keyword-ns-reads-test/k ::k))
  (is (= "keyword-ns-reads-test" (namespace ::k)))
  (is (= :clojure.string/s ::str/s))
  (is (= "b" (namespace :b/c))))

(deftest namespaced-maps-qualify-their-keys
  (is (= {:foo/a 1 :b 2} #:foo{:a 1 :_/b 2})))

(deftest case-on-qualified-keyword-constants
  (is (= [1 2 3] (mapv (fn [k] (case k :x/a 1 :a 2 3)) [:x/a :a :y/a]))))

(deftest destructuring-namespaced-keys
  (let [{:keys [a] :foo/keys [b] :as m} {:a 1 :foo/b 2}]
    (is (= [1 2 {:a 1 :foo/b 2}] [a b m])))
  (let [{:keys [:bar/c]} {:bar/c 3}]
    (is (= 3 c))))

(deftest the-macro-interpreter-reads-keyword-namespaces
  (is (= "x" (kw-ns-at-expansion :x/y)))
  (is (nil? (kw-ns-at-expansion :y)))
  (is (= [true false] [(kw-qualified-at-expansion? :x/y) (kw-qualified-at-expansion? :y)]))
  (is (= ":x/y" (kw-text-at-expansion :x/y)))
  (is (= [true false] [(kw-same-at-expansion? :x/y :x/y) (kw-same-at-expansion? :x/y :z/y)])))
