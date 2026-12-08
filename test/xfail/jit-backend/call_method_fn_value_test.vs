;; gaps: L12-CALLMETHOD · constraints: L00 done bar (artifact freshness)
(ns vs.jit-backend-call-method-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]))

;; L00 done bar (artifact freshness), unit L12-callmethod — no L12 constraint names it (the L12 plan's
;; C1-C10 are nested multi-arity, call heads, inline arithmetic, the method cache, the deftype shape registry,
;; closure widths, D2d, the NF2 comment, red-by-design files); this unit serves L00's done bar: `check-artifact-freshness`
;; reads `kept=80 kept-changed=1 -> STALE`, the stale member `vs.core/async-to-array`.
;;
;; `(.call f this a …)` on a function value is JS's Function.prototype.call: f is invoked with `this` bound and the
;; arguments a …. A VS function has no `this` (no form reads one; make-async-iterator's `{next …}` slots close over
;; their object), so the call is `(f a …)` and `this` is evaluated for its effect only. The language's own namespaces
;; (`vs.`-prefixed: no Java lowering, js/ interop allowed) lower `.call` to an IRInterop method call, which
;; jit_wasm.vs sent to the host-leg imports h.c0/h.c1/h.c2 (three or more arguments: `vs.core/-host-method-call-<n>`),
;; and THE LINK's DROP_HC rule (vs/toolchain/drophc.vs) drops any member whose module calls them. core.vs spells `.call`
;; four times (async-iter-source, async-iter-close, async-to-array x2).
;;
;; (MEASURED while writing this file, landed builder: on the wasm leg `(.-asyncIterator js/Symbol)` is nil and `(aset o "x" 1)`
;; on a `(js-obj)` throws "aset: not an array: object", so make-async-iterator's JS-style objects cannot be built here:
;; the slot shape is asserted with a map holding the fn.)
;;
;; MEASURED on the landed builder (L00 tip 71b8f53a3, 2026-10-12): `(.call add2 nil 1 2)` throws
;; IllegalArgumentException ".call: no host method of 3 arguments in a standalone program"; `(.call (fn [] 7) nil)`
;; (h.c1, method "call", no ground row) traps the program: `RUN-TRIP form 104 call` — this file therefore WALLS
;; (the trap ends the process before a report) until the emitter lowers `.call` in-module.
;;
;; The contract asserted: the answer is `(f a …)`; `this` is ignored by the callee; an effectful `this` runs once.

(defn call0 [f] (.call f nil))
(defn call1 [f a] (.call f nil a))
(defn call2 [f a b] (.call f nil a b))
(defn call3 [f a b c] (.call f nil a b c))
(defn call-this [f this a] (.call f this a))
(defn call-eff [f n a] (.call f (swap! n inc) a))

(deftest call-on-a-fn-value-answers-the-fn-applied-to-the-args
  (testing "0 to 3 arguments after `this`"
    (is (= 7 (call0 (fn [] 7))))
    (is (= 6 (call1 (fn [x] (+ x 1)) 5)))
    (is (= 3 (call2 (fn [a b] (+ a b)) 1 2)))
    (is (= 6 (call3 (fn [a b c] (+ a b c)) 1 2 3)))))

(deftest call-ignores-this
  (testing "the callee never sees `this`"
    (is (= 6 (call-this (fn [x] (+ x 1)) {:a 1} 5)))
    (is (= 6 (call-this (fn [x] (+ x 1)) nil 5)))))

(deftest call-evaluates-this-once
  (testing "an effectful `this` runs exactly once and the result is still (f a)"
    (let [n (atom 0)]
      (is (= 6 (call-eff (fn [x] (+ x 1)) n 5)))
      (is (= 1 (deref n))))))

(deftest slot-fn-called-with-its-object-as-this
  (testing "a fn read out of a slot and called with the holder as `this` — the shape of async-iter-source (core.vs:4167)"
    (let [o {:f (fn [] 42)}]
      (is (= 42 (.call (get o :f) o))))))

(let [r (deref *test-results*)]
  (println (str "\njit-backend-call-method-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
