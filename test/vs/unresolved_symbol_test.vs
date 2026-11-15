(ns unresolved-symbol-test
  (:require [clojure.test :refer [deftest is]]))

;; sim-fixes-3 F15 (FIXES-sf3-f15.md): a bare symbol that no def of the compile unit binds is refused, as Clojure
;; refuses it — `Unable to resolve symbol: A in this context`; `vs compile` prints `X 2 0 <pages> …` and exits 75.
;; Per-form compilation (Branch A, 2026-10-18): the refusal is AT THE FORM — a name must be defined before its
;; first use or declared, exactly as the kernel compiler's form-by-form interning and Clojure's load require. A
;; refused source cannot be a test file, so the refusals are the compile rows of vs/test/host-exception/run (§7).
;; Before F15, `(def c A)` compiled and `c` held a fn value BY NAME (`#object[fn]`) that trapped when called.
;; Pinned here is what a program that compiles still sees: a DECLARED name a later def binds resolves, a quoted
;; unbound symbol is a symbol, and the names the run time serves keep compiling.

(defn defined-before-reentry [] 5)

(declare later-defn later-defn-value)
(defn calls-a-later-defn [] (later-defn 20))
(def holds-a-later-fn later-defn-value)
(defn later-defn [x] (+ x 1))
(defn later-defn-value [] 42)

(ns unresolved-symbol-test.elsewhere)
(defn elsewhere-fn [] 6)

;; this ns form RE-ENTERS the namespace: a namespace's defs are cumulative across a load (Clojure's rule, and the
;; kernel compiler's), so `defined-before-reentry`, defined above it, resolves here with no declare
(ns unresolved-symbol-test
  (:require [clojure.test :refer [deftest is]]))

(deftest a-later-def-resolves
  (is (= 21 (calls-a-later-defn)))
  (is (= 42 (holds-a-later-fn))))

(deftest a-def-before-the-ns-reentry-resolves
  (is (= 5 (defined-before-reentry)))
  (is (= 6 (unresolved-symbol-test.elsewhere/elsewhere-fn))))

(deftest a-quoted-unbound-symbol-is-a-symbol
  (is (symbol? 'not-bound-anywhere))
  (is (not (string? 'not-bound-anywhere)))
  (is (= "not-bound-anywhere" (name 'not-bound-anywhere)))
  (is (= "not-bound-anywhere" (pr-str 'not-bound-anywhere)))
  (is (= 'not-bound-anywhere (symbol "not-bound-anywhere")))
  (is (= ['not-bound-anywhere 'nor-this] (vector 'not-bound-anywhere 'nor-this))))

(deftest the-run-time-names-still-compile
  (is (nil? *command-line-args*)))
