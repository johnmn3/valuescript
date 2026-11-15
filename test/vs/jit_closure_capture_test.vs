(ns kl-c1-closure-cells-test
  "JIT-02 - C9-C12: a closure reads the value a set! of its captured local gave after the closure was created; set! inside the closure writes through; repeated set!s accumulate; sibling closures share one cell."
  (:require [clojure.test :refer [deftest is testing]]))

;; Gap doc: "Closure captures a set!-rebound local *by value*; VSv1 saw the
;; rebinding. Stale reads in closures over mutable locals."
;; Relocated from vs/test/vs/jit_closure_capture_test.vs (L01 kernel-layers).
;; Constraints C9-C12 (JIT-02, evidence-ten-readers.md:1772-1783; VSv1
;; src/vs/jit.js:2232-2238@1b37d45e emitSetBang -> a JS assignment on a
;; closure-shared binding): a local that is BOTH captured by a closure AND
;; assigned by set! becomes an atom cell - (atom <init>) at the binding,
;; (set! S v) -> (reset! S v), value reads -> (deref S), cell fn params boxed
;; on entry.
;; Mechanics: w5-emit-mkclo (vs/src/vs/jit_wasm.vs:3805) pushes each captured
;; outer local via local.get AT CREATION TIME (jit_wasm.vs:3829); a later set!
;; of the outer local is invisible to the closure. VSv1 (V8) closed over cells.
;;
;; LEG-PINNING NOTE (test-plan test-design constraint): the plan was written
;; against the old jitEval two-leg harness (js-arm vs wasm-arm). That mechanism
;; no longer exists: vs test compiles this file through the wasm emitter and a
;; form the emitter cannot lower walls the whole file LOUDLY (vs compile exits
;; 77 with its V <form> 0 <pages> vs.jit-wasm/emit-gap row; verified 2026-10-11
;; with (js* "1+1")). There is no per-form JS-arm fallback left to mask a bug.
;; Every form below was verified to COMPILE on the current frame (vs run rc 0)
;; and to answer the buggy value -- so each failure below fails for the right
;; reason: the wasm emitter's by-value capture, not a fallback.

(deftest closure-sees-later-set!
  (testing "C1.1: a closure sees a set! of its captured local that happens after creation"
    ;; VSv1/Clojure: 42 (shared cell). Buggy wasm leg: 1 (creation-time snapshot).
    (is (= 42 (let [x 1]
                 (let [f (fn [] x)]
                   (set! x 42)
                   (f)))))
    "closure captured the pre-set! value by value"))

(deftest closure-set!-writes-through
  (testing "C1.2: set! inside the closure body rebinds the outer local"
    ;; VSv1/Clojure: 2. Buggy wasm leg: 1 (set! writes the closure body's
    ;; param-slot copy; the outer local never moves).
    (is (= 2 (let [x 1]
                (let [f (fn [] (set! x 2))]
                  (f)
                  x))))
    "set! inside the closure did not reach the outer local"))

(deftest closure-counter-accumulates
  (testing "C1.3: the stateful-closure accumulator"
    ;; VSv1/Clojure: 3. Buggy wasm leg: 0 (each call reads its own stale
    ;; snapshot and writes the increment to its private copy).
    (is (= 3 (let [c 0]
                (let [bump (fn [] (set! c (+ c 1)))]
                  (bump) (bump) (bump)
                  c))))
    "repeated capture did not compound into a partially-correct answer"))

(deftest closures-share-one-cell
  (testing "C1.4: sibling closures share one mutable cell"
    ;; VSv1/Clojure: 7 (both closures share x's cell). Buggy wasm leg: 0
    ;; (put's set! writes its param copy; get reads its own snapshot).
    (is (= 7 (let [x 0]
                (let [get (fn [] x)
                      put (fn [v] (set! x v))]
                  (put 7)
                  (get)))))
    "sibling closures did not share the cell"))
