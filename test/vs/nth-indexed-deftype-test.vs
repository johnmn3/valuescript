;; gaps: none · constraints: L17/C5
;; RED-FIRST on the builder before the c28 landing (a7e9e76d; the BUILDER-BOUND line is retired: green on the landing, 459e9d46) — `(nth r 1)` answers `nth: unsupported collection type 0xed`,
;; `(nth r 5 :nf)` and the destructuring throw UnsupportedOperationException "nth not supported on this type: PersistentArrayMap"; `(.nth r 1)` answers
;; (the Java layer dispatches). The JVM answers every assertion below (OpenJDK 21.0.12.1, Clojure 1.12.0: 4 assertions, 0 failures).
;; Cause: core.vs prog--nth--2 / prog--nth--3 give a typed-map receiver no hook for a registered `nth` (L15-java report, item 3c). test.check's
;; rose_tree.cljc is this shape: `(deftype RoseTree [root children] clojure.lang.Indexed …)`, destructured as `[root children]` all through generators.cljc.
;; Fixed in source by unify-fix-l17-nth-indexed, commit 09e168bee (core.vs prog--nth--2 / prog--nth--3 + prog-h-nth-method; interop.vs
;; -nth-method under the var-registry key " vs-nth-method"): PASS (4 passed, 0 failed) over a member link of core.vs on the landed
;; builder (a7e9e76d). Moved to vs/test/vs/ 2026-10-16 ET: PASS (4 passed, 0 failed) on the c28 landing
;; (valuescript.wasm 459e9d46, the c28 parked-tree run).
(ns nth-indexed-deftype-test
  (:require [clojure.test :refer [deftest is]]))

(deftype Rt [root children]
  clojure.lang.Indexed
  (nth [this i] (cond (= i 0) root (= i 1) children :else (throw (IndexOutOfBoundsException.))))
  (nth [this i not-found] (cond (= i 0) root (= i 1) children :else not-found)))

(deftest nth-of-an-indexed-deftype
  (let [r (Rt. 7 8)]
    (is (= 8 (nth r 1)))
    (is (= :nf (nth r 5 :nf)))
    (is (= [7 8] (let [[a b] r] [a b])))
    (is (= 7 (.nth r 0)))))
