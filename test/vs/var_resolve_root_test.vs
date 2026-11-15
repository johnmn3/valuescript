(ns var-resolve-root-test
  (:require [clojure.test :refer [deftest is testing]]))

;; THE PIN (2026-10-26, UP1 deep-pair work — corpus rows c4696 c4697).
;;
;; A var made at run time by resolve / ns-resolve for a clojure.core name must
;; deref to the core fn, as in Clojure: the var's root IS the fn. Before the
;; fix, core.vs's resolution path (prog-h-ns-own, prog-h-resolve-in's refer
;; arm) made such vars by rt-var-named, which mints no fn value, so var-get
;; answered nil and the corpus forms threw calling it:
;;
;;   c4696  ((var-get (ns-resolve (quote clojure.core) (quote inc))) 2)  → 3
;;   c4697  ((var-get (resolve (quote inc))) 2)                          → 3
;;
;; MEASURED on the shipped pair (builder 506199d12b18 / core 89f99b6619cfb49e):
;; (var-get (resolve 'inc)) → nil, both corpus forms throw. The fix makes the
;; resolution path by rt-var-of — the analyzer's own var constructor — so the
;; link's mint walk traces the name through the resolution bodies and arms the
;; fn (the walk is interprocedural over ordinary bodies: a name passed as a
;; parameter into a body calling rt-var-of roots the var, probe-measured).
;;
;; This file names inc / first / map ONLY through resolve / ns-resolve, never
;; as values — naming one anywhere in the program roots it by the mint rule
;; itself and the pin would pass unfixed. On the shipped pair every deftest
;; here is red; on a pair built from the fixed core all are green.

(deftest ns-resolve-core-var-derefs-to-the-fn
  (testing "c4696: (var-get (ns-resolve 'clojure.core 'inc)) is the fn"
    (is (fn? (var-get (ns-resolve 'clojure.core 'inc))))
    (is (= 3 ((var-get (ns-resolve 'clojure.core 'inc)) 2)))))

(deftest resolve-core-var-derefs-to-the-fn
  (testing "c4697: (var-get (resolve 'inc)) is the fn"
    (is (fn? (var-get (resolve 'inc))))
    (is (= 3 ((var-get (resolve 'inc)) 2)))))

(deftest resolved-core-var-derefs-by-at
  (testing "@(resolve 'first) is the fn, and resolved vars compose as fns"
    (is (= 7 (@(resolve 'first) [7 8])))
    (is (= '(2 3) ((var-get (resolve 'map)) (var-get (resolve 'inc)) [1 2])))))
