;; gaps: RAM-09 · constraints: C23
(ns nested-definitions-test
  "RAM-09, C23 — a `defmulti` in value position (inside a `do` that is an
   expression, inside a fn body) compiles, and the form answers Clojure's value.

   VSv1 contract: `src/vs/analyzer.js:285-300@1b37d45e` (\"macro expansion fires wherever the list appears; analyzeDo
   analyzes children as ordinary forms\"), `test/multimethods_test.js`; Clojure: `(println (do (defmulti m :k) 1))` prints 1.
   `defmethod`, `defn` and `def` in the same position already emitted; `defmulti`'s expansion did not (a `fn` literal as an
   argument of the call `prog-h-defmulti` gaps the emit, `vs.jit-wasm/emit-gap`, outside a top-level form).

   Not in scope: `defmacro` / `ns` nested in a `do` (VSv1 recognised both at the top level only)."
  (:require [clojure.test :refer [deftest is]]))

(deftest defmulti-in-value-position-emits
  (is (= 1 (do (defmulti nm1 :k) (defmethod nm1 :a [_] 1) (nm1 {:k :a})))))

(deftest defmulti-in-a-fn-body-emits
  (is (= 2 ((fn [] (do (defmulti nm2 :k) (defmethod nm2 :a [_] 2) (nm2 {:k :a})))))))

(deftest defmulti-with-a-fn-dispatch-in-value-position-emits
  (is (= 3 (do (defmulti nm3 (fn [x] (:k x))) (defmethod nm3 :b [_] 3) (nm3 {:k :b})))))

(deftest defmulti-in-a-deftest-body-emits
  (defmulti nm4 :k)
  (defmethod nm4 :c [_] 4)
  (is (= 4 (nm4 {:k :c}))))

;; a top-level defmulti reads as it always did (its dispatch def is a top-level form of the unrolled expansion)
(defmulti nm5 :k)
(defmethod nm5 :d [_] 5)
(defmulti nm6 (fn [x y] [(:k x) (:k y)]))
(defmethod nm6 [:a :b] [_ _] 6)

(deftest top-level-defmulti-is-unchanged
  (is (= 5 (nm5 {:k :d})))
  (is (= 6 (nm6 {:k :a} {:k :b}))))
