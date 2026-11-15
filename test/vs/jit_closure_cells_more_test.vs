(ns kl-c1-closure-cells-more-test
  "JIT-02 - C13-C18/C22/C23: cell shapes beyond the reader's probes - fn params, method bodies, loop bodies and binders, apply/HOF travel, escaping closures, the sibling-slot alias guard, two cells, catch binders."
  (:require [clojure.test :refer [deftest is testing]]))

;; L01 kernel-layers. Constraints C13 (a fn PARAMETER captured and set! is one
;; cell), C14 (a set! in a reify method body is visible to a closure made
;; before it), C15 (a set! in a loop body on an outer captured local is
;; visible; a closure made in a loop iteration sees that iteration's set!),
;; C16 (a loop BINDER captured and set! is one cell across recur), C17 (a
;; closure over a cell keeps the cell through apply and through a HOF), C22
;; (the cell outlives the frame: a factory's returned closure reads the set!
;; its frame performed; a returned get/put pair shares one cell), C23 (guard -
;; sibling scopes reusing one slot number keep their own values under the cell
;; rewrite), C18 (two captured-and-set! locals are two cells; a catch binder
;; captured and set! is a cell).
;; Source: JIT-02 (evidence-ten-readers.md:1772-1783), VSv1
;; src/vs/jit.js:2232-2238@1b37d45e (emitSetBang -> a JS assignment on a
;; closure-shared binding), :1256-1265 (params as JS parameters), :1275-1310
;; and :1943-2060 (loop/recur as while with let binders).
;; Leg: linked-program on the scratch gen-1 (master plan section 5).

(defprotocol P (m [this]))

(defn pf [p] (let [g (fn [] p)] (set! p 2) (g)))

(defn mk [] (let [x 1 g (fn [] x)] (set! x 5) g))

(deftest fn-param-cell
  (testing "C13: a fn param captured by a closure and set! is one cell"
    ;; Buggy today: 1 (R6 JIT-02-param). VSv1 by reading: 2.
    (is (= 2 (pf 1)))
    "the fn param was not a cell"))

(deftest method-body-set!-visible
  (testing "C14: a set! in a reify method body is visible to a closure made before it"
    ;; Buggy today: 1 (R6 method-body; the shape compiles and answers the
    ;; snapshot). VSv1 by reading: 5.
    (is (= 5 (let [x 1 f (fn [] x)] (let [o (reify P (m [_] (set! x 5)))] (m o) (f)))))
    "the method body's set! did not reach the closure"))

(deftest loop-body-set!-visible
  (testing "C15: a set! in a loop body on an outer captured local is visible to a closure made before the loop"
    ;; Buggy today: 0 (R6 loop-body). VSv1 by reading: 30.
    (is (= 30 (let [x 0 f (fn [] x)] (loop [i 0] (when (< i 3) (set! x (+ x 10)) (recur (inc i)))) (f))))
    "the loop body's set! did not reach the closure"))

(deftest closure-in-loop-iteration
  (testing "C15: a closure made in a loop iteration sees that iteration's set!"
    ;; Buggy today: [0 1] (R6 closure-in-loop). VSv1 by reading: [10 11].
    (is (= [10 11] (loop [i 0 acc []] (if (< i 2) (let [k i f (fn [] k)] (set! k (+ k 10)) (recur (inc i) (conj acc (f)))) acc))))
    "the iteration's set! did not reach its closure"))

(deftest loop-binder-cell-with-recur
  (testing "C16: a captured loop binder set! in the body is one cell across recur"
    ;; Buggy today: [0 1] (R6 loop-binder-cell). VSv1 by reading: [100 101].
    (is (= [100 101] (loop [i 0 acc []] (let [f (fn [] i)] (set! i (+ i 100)) (if (< (count acc) 2) (recur (- i 99) (conj acc (f))) acc)))))
    "the loop binder was not a cell across recur"))

;; --- audit B1 (round 2): sv_fix re-frames every `recur` as a 2-slot node whose
;; args list sits in BOTH slots (+24 and +28). A pass that walks "the first 1-3
;; fields" visits that one list twice. The three deftests below put a cell shape
;; INSIDE a recur argument, where a second visit shows: a cell read is wrapped
;; twice (deref (deref x)), a cell let-binder twice (atom (atom init)), a cell fn
;; param boxed twice. (loop-binder-cell-with-recur above is the loop-binder form
;; of the first.) ---

(deftest cell-read-in-recur-arg
  (testing "B1: a captured-and-set! local that is NOT a loop binder, read inside a recur argument, is read once"
    ;; x is a cell (captured by f AND set!). VSv1 by reading: x is 5 when the loop
    ;; starts, so i goes 0 -> 5 and the loop ends with [i (f)] = [5 5]. Under a
    ;; double visit the argument reads (deref (deref x)), a deref of the number 5.
    (is (= [5 5] (let [x 1 f (fn [] x)] (set! x 5) (loop [i 0] (if (< i 3) (recur (+ i x)) [i (f)]))))
        "a cell read inside a recur argument was dereferenced twice")))

(deftest let-cell-in-recur-arg
  (testing "B1: a captured-and-set! let binder INSIDE a recur argument is one cell, not a cell of a cell"
    ;; Each iteration's argument builds k, captures it in f, set!s it, and reads it
    ;; through f: [10 11]. A double visit wraps k's init (atom (atom n)).
    (is (= [10 11] (loop [n 0 acc []] (if (< n 2) (recur (inc n) (conj acc (let [k n f (fn [] k)] (set! k (+ k 10)) (f)))) acc)))
        "the let binder inside the recur argument was not one cell")))

(deftest fn-param-cell-in-recur-arg
  (testing "B1: a fn whose PARAM is a cell, created inside a recur argument, boxes that param once"
    ;; The fn's param p is captured by g and set!; (p -> 10 + p). A double visit
    ;; boxes p on entry twice: (do (set! p (atom p)) (do (set! p (atom p)) body)).
    (is (= [10 11] (loop [n 0 acc []] (if (< n 2) (recur (inc n) (conj acc ((fn [p] (let [g (fn [] p)] (set! p (+ p 10)) (g))) n))) acc)))
        "the fn param inside the recur argument was boxed twice")))

;; --- audit M4 (round 2): cb_derefwrap's default arm reads fields +24 +28 +32, so an
;; IRInterop's args list (+36) was never wrapped. ---

(deftest cell-local-as-interop-receiver-and-arg
  (testing "M4: a cell local used as an interop receiver (+28) and as an interop ARGUMENT (+36) is read, not the atom"
    ;; x and y are cells (captured by f AND set!). (f) reads both through the
    ;; closure; (.toLowerCase x) takes x as the receiver, (.indexOf "abc" y) as
    ;; an argument. Buggy today: the closure sees the creation snapshot (VSv1
    ;; by reading: a JS call on the shared bindings).
    (is (= [["C" "b"] "c" 1]
           (let [x "A" y "z" f (fn [] [x y])] (set! x "C") (set! y "b") [(f) (.toLowerCase x) (.indexOf "abc" y)]))
        "a cell local passed to an interop call stayed the atom")))

(deftest cell-closure-through-apply
  (testing "C17: a closure over a cell keeps the cell through apply"
    ;; Buggy today: 1 (R6 apply-cell). VSv1 by reading: 3.
    (is (= 3 (let [x 1 f (fn [] x)] (set! x 3) (apply f []))))
    "the cell did not travel through apply"))

(deftest cell-closure-through-hof
  (testing "C17: a closure over a cell keeps the cell through a HOF"
    ;; Buggy today: [1] (R4 hof-cell). VSv1 by reading: [3].
    (is (= [3] (let [x 1 f (fn [] x)] (set! x 3) (mapv (fn [g] (g)) [f]))))
    "the cell did not travel through the HOF"))

(deftest escaping-closure-keeps-cell
  (testing "C22: a factory's returned closure reads the set! its frame performed"
    ;; Buggy today: 1 (R13 escaping-closure). VSv1 by reading: 5. This is the
    ;; shape that proves the cell is a slab-resident atom, not a wasm frame
    ;; slot that happens to still be live.
    (is (= 5 ((mk))))
    "the escaping closure lost its cell"))

(deftest escaping-pair-shares-cell
  (testing "C22: a returned get/put pair shares one cell across calls made by the caller"
    ;; Buggy today: 1 (R13 escaping-pair). VSv1 by reading: 9.
    (is (= 9 (let [p (let [x 1] [(fn [] x) (fn [v] (set! x v))])] ((second p) 9) ((first p)))))
    "the escaping pair did not share one cell"))

(deftest two-cells-one-closure
  (testing "C18: two captured-and-set! locals in one closure are two cells"
    ;; Buggy today: 3 (R6 two-cells-one-closure). VSv1 by reading: 30.
    (is (= 30 (let [a 1 b 2 g (fn [] (+ a b))] (set! a 10) (set! b 20) (g))))
    "the two locals were not two cells"))

(deftest catch-binder-cell
  (testing "C18: a catch binder captured and set! is a cell"
    ;; Buggy today: 1 (R6 catch-binder-cell; the shape compiles and answers
    ;; the snapshot). VSv1 by reading: 2.
    (is (= 2 (try (throw (ex-info "x" {:n 1})) (catch :default e (let [g (fn [] (:n (ex-data e)))] (set! e (ex-info "y" {:n 2})) (g))))))
    "the catch binder was not a cell"))

(deftest sibling-scope-slot-alias-guard
  (testing "C23 (guard): sibling scopes reusing one slot number keep their own values"
    ;; Green today (R13 sibling-alias [1 2]); guards the cell rewrite against
    ;; the slot-aliasing hazard (analyzer_scope.vs sc-child starts every child
    ;; scope at the parent's nextSlot, so sibling let/fn scopes reuse slot
    ;; numbers; cells are keyed by slot across the whole root).
    (is (= [1 2] (let [r1 (let [x 1 f (fn [] x)] (f)) r2 (let [y 1] (set! y 2) y)] [r1 r2])))
    "sibling slot aliasing broke under the cell rewrite"))

;; --- audit B1 addendum (fix-L01): the two value-position shapes the cell
;; rewrite's order of passes (cb_derefwrap BEFORE cb_setrewrite) decides. ---

(deftest cell-local-callee
  (testing "B1 addendum: a cell local in CALLEE position reads the fn the cell holds"
    ;; Buggy today: 1 (the closure h captured f by value at creation; VSv1 by
    ;; reading: a JS call of the shared binding, so 2). Under the cell rewrite
    ;; f is a cell (captured by h AND set!), and `(f)` must be `((deref f))`,
    ;; never a call of the atom itself.
    (is (= 2 (let [f (fn [] 1) h (fn [] (f))] (set! f (fn [] 2)) (h)))
        "a call through a cell local did not read the cell")))

(deftest user-reset-of-cell-local-guard
  (testing "B1 addendum (guard): a program's own (reset! a v) on a cell local resets the atom the cell holds"
    ;; Green today: 1 (no cell is made today, `a` is a plain slot). Guards the
    ;; choice of pass order over the alternative "skip arg 0 of every reset!":
    ;; here `a` is a cell (captured by f AND set!) holding an ATOM, so the
    ;; program's own (reset! a 1) must read the cell -> (reset! (deref a) 1),
    ;; and the compiler-made (reset! a (atom 5)) of the set! must not.
    (is (= 1 (let [a (atom 0) f (fn [] a)] (set! a (atom 5)) (reset! a 1) @a))
        "the program's own reset! on a cell local was mis-rewritten")))
