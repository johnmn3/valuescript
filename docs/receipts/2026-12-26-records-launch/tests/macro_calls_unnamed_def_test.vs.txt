(ns macro-calls-unnamed-def-test
  (:require [clojure.test :refer [deftest is testing]]))

;; A top-level form is loaded before the next one is compiled, whether or not a later form names what it defines: a macro
;; finds a function through its Var, as Clojure's compiler has it. Only a literal top-level `(defn f …)` is followed by
;; the store of its fn in its Var, and THE SESSION installed a `def` of a fn, a protocol's method, a record's
;; constructor or a defn a macro wrote only once a loaded body called it by name; a body that names it by its Var, or
;; looks it up, does not. MEASURED before (dev image of 39d718bdcf482a71, both postures of the session): `(#'g 1)`
;; stopped at the function's stub, `((resolve 'v/g) 1)` was a NullPointerException; usermanager left 487 of its 10,004
;; definitions so.
;; Each function has one reader: a call by name would install it for the others.

(def by-var (fn [x] (inc x)))
(def by-special-form (fn [x] (inc x)))
(def by-resolve (fn [x] (inc x)))
(def by-name-text (fn [x] (inc x)))
(def closed-over (let [n 10] (fn [x] (+ n x))))
(defprotocol Sized (size-of [x]))
(defrecord Crate [n] Sized (size-of [_] n))
(defmacro def-inc [n] `(defn ~n [x#] (inc x#)))
(def-inc made-by-a-macro)
(def-inc made-and-resolved)

(defn call-named [s x] ((resolve (symbol "macro-calls-unnamed-def-test" s)) x))

(defmacro var-call [] (#'by-var 1))
(defmacro special-form-call [] ((var by-special-form) 1))
(defmacro resolve-call [] ((resolve 'macro-calls-unnamed-def-test/by-resolve) 1))
(defmacro name-text-call [] (call-named "by-name-text" 1))
(defmacro closed-over-call [] (#'closed-over 1))
(defmacro constructor-call [] (:n (#'->Crate 7)))
(defmacro method-call [] (#'size-of (->Crate 8)))
(defmacro macro-made-call [] (#'made-by-a-macro 1))
(defmacro macro-made-resolve [] (call-named "made-and-resolved" 1))

(deftest a-macro-calls-a-fn-through-its-var
  (is (= 2 (var-call)))
  (is (= 2 (special-form-call)))
  (is (= 11 (closed-over-call)))
  (is (= 7 (constructor-call)))
  (is (= 8 (method-call)))
  (is (= 2 (macro-made-call))))

(deftest a-macro-calls-a-fn-it-looks-up
  (is (= 2 (resolve-call)))
  (is (= 2 (name-text-call)))
  (is (= 2 (macro-made-resolve))))
