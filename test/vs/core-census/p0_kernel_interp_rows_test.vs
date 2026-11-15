;; model-migration P0 (lane claude/mm-p0-interp-retire): the kernel interpreter's probe rows, on the L2 path.
;;
;; The kernel interpreter (kernel/wasm/{reader,compile,ir,eval,repl}.vs, reached only through kernel.wasm's
;; `eval_source`) is deleted. Two census probes reached it: vs/test/core-census/kernel_v3_slot.py's INTRO family and
;; kernel_v3_vec.py's EVAL family. Every row whose subject the language has is here, compiled by the shipped compiler
;; and run like any program (`vs test p0_kernel_interp_rows`), so it now exercises the real compiler's output instead
;; of the interpreter's dialect. Rows whose subject was the interpreter itself died with it; the receipt
;; (docs/port-gap-closure/coordination/reports/model-migration-audit-STATUS.md, "P0 — the kernel interpreter
;; retired") lists them with the reason: methods-of / fields-of / frozen? / freeze-type! (the interpreter's own
;; forms; the language does not resolve them — scope doc §6 P0 item 3 and decision Q7 place their port), and the
;; slot-layout rows over the interpreter's output blocks (the kernel-direct INT / VEC families of kernel_v3_vec.py
;; keep the layout checks over kernel-built vectors).
(ns p0-kernel-interp-rows-test
  (:require [clojure.test :refer [deftest is testing]]))

(defprotocol P0Area (p0-area [p]))
(deftype P0Point [x y])
(deftype P0Sq [side] P0Area (p0-area [_] 99))

;; INTRO "extends? P :area: false, then true after extend-type" — Clojure's (extends? protocol type).
(deftest p0-intro-extends-before-and-after-extend-type
  (is (not (extends? P0Area P0Point)))
  (extend-type P0Point P0Area (p0-area [p] 1))
  (is (extends? P0Area P0Point))
  (is (= 1 (p0-area (->P0Point 3 4)))))

;; INTRO "a method stamped on a type dispatches: (area s) = 99" (the freeze half is not language: Q7).
(deftest p0-intro-method-dispatches
  (is (= 99 (p0-area (->P0Sq 7)))))

;; EVAL "(list 1 2 3) answers a list root" and "(list-first (list 1 2 3)) is 1".
(deftest p0-eval-list
  (let [l (list 1 2 3)]
    (is (list? l))
    (is (= '(1 2 3) l))
    (is (= 1 (first l)))))

;; EVAL "a vector of :k 1.5 \"s\" nil true 7 by vec-conj" and "(vec-nth V i) is what each literal evaluates to".
(deftest p0-eval-mixed-vector-by-conj
  (let [lits [:k 1.5 "s" nil true 7]
        v (reduce conj [] lits)]
    (is (vector? v))
    (is (= 6 (count v)))
    (is (= lits v))
    (is (every? true? (map-indexed (fn [i x] (= x (nth v i))) lits)))))

;; EVAL "a vector holding a map" and "(wm-get (vec-nth V 0) \"a\") is \"b\"".
(deftest p0-eval-vector-holding-a-map
  (let [v (conj [] (assoc {} "a" "b"))]
    (is (map? (nth v 0)))
    (is (= "b" (get (nth v 0) "a")))))
