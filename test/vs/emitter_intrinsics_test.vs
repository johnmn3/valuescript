(ns emitter-intrinsics-test
  (:require [clojure.test :refer [deftest is testing]]))

;; sim-fixes-3 F21 (FIXES-sf3-f21.md): the emitter lowers its intrinsics by callee TAIL — the name after the last '/'
;; (jit_wasm.vs -wcnm) — whatever namespace qualifies the call. The slab-frame family is the one the suite spells
;; outside a `vs.` namespace: `frame-slot-int` · `-offset` · `-string`, `frame-set-slot-int` · `-offset` · `-string`
;; and `frame-count` have no def anywhere (w5-emit-uni-call lowers each to a load or a store, no call by name), and
;; `frame-create` is the link's renamed word (program-runtime `prog:frame-create/2`). F15's end-of-unit check
;; (analyzer.vs unresolved-noted?) exempted the link's words but not the emitter's: bake A refused the five suite
;; files that read node blocks — intern_table_family, interop_args_read, ir_node_accessor, slab_vec_builder,
;; wbuf_record — `X 2 0 <pages> Unable to resolve symbol: frame-set-slot-offset in this context`, rc 75. Pinned here,
;; by execution, in a namespace that is not `vs.`: the eight names compile bare and read back what they wrote.

(def TK 0x46323154)                     ;; 'F21T' — a typekey nothing dispatches on

(defn- block [n] (frame-create TK n))

(defn- filled []                        ;; every slot written before any read: a block is never zeroed
  (let [b (block 4)]
    (frame-set-slot-int b 0 7)
    (frame-set-slot-int b 1 -3)
    (frame-set-slot-string b 2 "twenty-one")
    (frame-set-slot-offset b 3 (block 1))
    b))

(deftest the-frame-family-compiles-bare-outside-a-vs-namespace
  (let [b (filled)]
    (testing "frame-create · frame-count · frame-slot-int — slot i is the word @+24+4i, so slot -6 is the typekey @+0"
      (is (= 4 (frame-count b)))
      (is (= TK (frame-slot-int b -6)))
      (is (= 7 (frame-slot-int b 0)))
      (is (= -3 (frame-slot-int b 1))))
    (testing "frame-set-slot-string / frame-slot-string — a string is its leaf offset"
      (is (= "twenty-one" (frame-slot-string b 2))))
    (testing "frame-set-slot-offset / frame-slot-offset — a block reference"
      (let [inner (frame-slot-offset b 3)]
        (is (= 1 (frame-count inner)))
        (is (= TK (frame-slot-int inner -6)))))
    ;; through a local, as every caller in the corpus and the suite writes it: the arm emits its block operand
    ;; twice (the address, then the answer), so a call there would run twice (FIXES-sf3-f21.md, out of unit)
    (testing "a setter answers its block"
      (let [c (block 2)]
        (is (= 9 (frame-slot-int (frame-set-slot-int c 0 9) 0)))
        (is (= "f21" (frame-slot-string (frame-set-slot-string c 1 "f21") 1)))))))

;; Defect sweep F27 (FIXES-sf3-f21.md §F27): an intrinsic is bound only as a call head — the arm lowers a call, there
;; is no value to take. A value use (`(mapv frame-count xs)`, a let-bound or returned intrinsic) compiled and trapped
;; `unreachable` at run time, past every try; it is now refused at compile time, `Unable to resolve symbol:
;; frame-count (a compiler intrinsic: it can only be called, not used as a value — wrap it: #(frame-count %)) in
;; this context` — a refused source cannot be a test file, so those rows are vs/test/host-exception/run §7. Pinned
;; here: the call head is unchanged, and wrapping the call in a fn literal gives the value the program wanted.
(deftest an-intrinsic-is-called-and-a-fn-literal-wraps-it
  (let [bs [(block 1) (block 3) (block 2)]]
    (testing "a call head, as before — direct, threaded, inside a fn body"
      (is (= 3 (frame-count (nth bs 1))))
      (is (= 2 (-> (nth bs 2) frame-count)))
      (is (= 16 (align-up 13 8))))
    (testing "#(…) and (fn …) wrap the call: passed to mapv / map / filter, bound in a let, returned"
      (is (= [1 3 2] (mapv #(frame-count %) bs)))
      (is (= [1 3 2] (mapv (fn [b] (frame-count b)) bs)))
      (is (= [16 24] (vec (map #(align-up % 8) [13 17]))))
      (is (= 2 (count (filter #(> (frame-count %) 1) bs))))
      (let [count-of #(frame-count %)
            slot-of  #(frame-slot-int %1 %2)
            c        (block 2)                  ;; a local: a setter's block operand runs twice (F26)
            _        (frame-set-slot-int c 0 42)]
        (is (= 3 (count-of (nth bs 1))))
        (is (= 42 (slot-of c 0))))
      (let [pick (fn [] #(align-up % 4))]
        (is (= 8 ((pick) 5)))))))
