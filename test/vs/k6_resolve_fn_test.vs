(ns k6-resolve-fn-test
  (:require [clojure.test :refer [deftest is]]
            [clojure.string]))

;; resolve answers a var that derefs to the fn its name reads as (core.vs prog-h-ns-own: rt-var-of, as the analyzer
;; lowers #'ns/name). MEASURED before (2026-12-09 ~4:20 PM ET, the default core): in a macro,
;; @(resolve 'clojure.string/capitalize) was nil while @(resolve 'inc) was the fn, so camel-snake-kebab's defconversion
;; (which calls (resolve first-fn) while it expands) threw NullPointerException.

(defmacro call-resolved [s arg] ((deref (resolve s)) arg))

(defn my-fn [x] (str "<" x ">"))

(deftest a-carried-public-resolved-in-a-macro-calls
  (is (= "Abc" (call-resolved clojure.string/capitalize "abc"))))

(deftest a-carried-public-resolved-at-run-time-calls
  (is (fn? @(resolve 'clojure.string/upper-case)))
  (is (= "AB" ((resolve 'clojure.string/upper-case) "ab"))))

(deftest the-units-own-defn-resolved-calls
  (is (= "<a>" ((resolve 'k6-resolve-fn-test/my-fn) "a"))))

;; the var itself called (Clojure's Var.invoke), as camel-snake-kebab's macro helper does with (resolve first-fn).
;; MEASURED before (THE SESSION, dev image of records c49316a170): the var's by-name value reached the chain's wall,
;; `E … clojure.string/capitalize` (core.vs prog-h-name-var)
(defmacro call-var [s arg] ((resolve s) arg))

(deftest a-resolved-var-called-in-a-macro
  (is (= "Abc" (call-var clojure.string/capitalize "abc"))))
