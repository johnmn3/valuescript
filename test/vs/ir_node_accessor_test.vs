;; The .vs IR-node accessor layer (jit_wasm.vs's shape table, ir-node-field, the -ir-slab-* reads over the frame
;; family), exercised on the wasm leg. kernel_collections.vs is not a pair member on this leg, so the table is
;; checked against itself (every row's index, every field's (slot << 2) | kind) rather than against another copy.
(ns ir-node-accessor-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.jit-wasm :as jw]))

;; The IR-node accessor layer, ONE representation (jit_wasm.vs, "THE IR-NODE ACCESSOR
;; LAYER").
;;
;; What this checks, by execution:
;;   1. the shape table `ir-node-shapes` has 26 rows, and `ir-node-shape-index` /
;;      `ir-node-field` (the literal cond chains, spelled from the same list as the f1 arms'
;;      SHAPE TABLE) agree with it: each row's typekey maps to its index, each field to
;;      (slot << 2) | kind, and an unknown typekey or field answers -1;
;;   2. the slab reads over the frame family (`-ir-slab-type-key` / `-ir-slab-get` /
;;      `-ir-slab-nth` / `-ir-slab-count`) answer correctly on node blocks minted with the
;;      frame family the way the analyzer mints them (typekey · count · slots), including
;;      the out-of-range and nil cases, and a boxed slot reads through to its node.
;;

(def kind-code {"i32" 0 "ref" 1 "ref-handle" 2 "i32n" 3})

(deftest ir-node-shape-table
  (testing "26 rows; every row's index and every field's (slot << 2) | kind agree with the table itself"
    (is (= 26 jw/ir-node-shape-count))
    (is (= 26 (count jw/ir-node-shapes)))
    (loop [i 0]
      (when (< i 26)
        (let [row (nth jw/ir-node-shapes i)
              tk (nth row 0)
              flds (nth row 2)]
          (is (= i (jw/ir-node-shape-index tk)))
          (loop [j 0]
            (when (< j (count flds))
              (let [f (nth flds j)]
                ;; the chain: (slot << 2) | kind
                (is (= (+ (* 4 j) (get kind-code (nth f 1))) (jw/ir-node-field tk (nth f 0))) (str (nth row 1) "/" (nth f 0))))
              (recur (inc j))))
          (is (= -1 (jw/ir-node-field tk "_noSuchField"))))
        (recur (inc i)))))
  (testing "a typekey that is not an IR node's"
    (is (= -1 (jw/ir-node-shape-index 0x57425546)))          ;; 'WBUF'
    (is (= -1 (jw/ir-node-shape-index 0x6c697374)))          ;; 'list'
    (is (= -1 (jw/ir-node-field 0x6c697374 "value")))
    (is (= 0 (jw/ir-node-field 0x4e4c4954 "value")))         ;; IRLiteral value: slot 0, i32
    (is (= 5 (jw/ir-node-field 0x4e444546 "init")))          ;; IRDef init: slot 1, ref
    (is (= 10 (jw/ir-node-field 0x4e464e20 "meta")))         ;; IRFn meta: slot 2, ref-handle
    (is (= 11 (jw/ir-node-field 0x4e4c5020 "budget")))))     ;; IRLoop budget: slot 2, i32n

(defn- mk-block [tk slots]        ;; a node / form block as the analyzer mints it: typekey · count · slots
  (let [b (frame-create tk (count slots))]
    (loop [i 0]
      (when (< i (count slots))
        (let [v (nth slots i)]
          (if (vector? v) (frame-set-slot-offset b i (nth v 0)) (frame-set-slot-int b i v)))
        (recur (inc i))))
    b))

(defn- box-of [blk i] (frame-slot-int blk i))   ;; a raw word read: an INT32 box at the call boundary

(deftest ir-node-slab-reads
  (testing "the slab path over node blocks minted the way the analyzer's flip mints them"
    ;; (def x 41): IRLiteral [value kind valueHi] · IRDef [nameId init meta] · the ir receipt, a 'list'
    ;; FORM of the nodes. (The IR ctors need the _irT factory the test runner does not install —
    ;; measured `Cannot read properties of null (reading 'create')` — so the blocks are minted here with
    ;; the same frame family the analyzer's producers use; an offset slot is [off].)
    (let [lit  (mk-block 0x4e4c4954 [41 0 0])
          node (mk-block 0x4e444546 [7 [lit] 0])
          ir   (mk-block 0x6c697374 [[node]])]
      (is (= 0x4e444546 (jw/-ir-slab-type-key node)))
      (is (jw/-ir-node-block? node))
      (is (not (jw/-ir-node-block? 0)))
      (is (not (jw/-ir-node-block? ir)))
      (is (jw/-ir-slab-list? ir))
      (is (= 7 (jw/-ir-slab-get node "nameId")))
      (is (= lit (jw/-ir-slab-get node "init")))
      (is (nil? (jw/-ir-slab-get node "meta")))
      (is (nil? (jw/-ir-slab-get node "_noSuchField")))
      (is (= 0x4e4c4954 (jw/-ir-slab-type-key lit)))
      (is (= 41 (jw/-ir-slab-get lit "value")))
      (is (= 0 (jw/-ir-slab-get lit "kind")))
      (is (= 1 (jw/-ir-slab-count ir)))
      (is (= node (jw/-ir-slab-nth ir 0)))
      (is (nil? (jw/-ir-slab-nth ir 1)))
      (is (nil? (jw/-ir-slab-nth ir -1)))
      (is (= 0 (jw/-ir-slab-count 0)))
      (is (nil? (jw/-ir-slab-nth nil 0)))
      ;; a boxed slot (the b12-gen20 class): an INT32 box around the node reads as the node.
      ;; The box is the one this leg makes — a raw word read returned across a call
      ;; boundary. A block minted by hand with the INT32 typekey cannot be written through the frame
      ;; family here: its operand unbox reads THROUGH a box_i32, so such a block is taken as its count
      ;; word (MEASURED: its typekey read back 0 and `(+ 0 box)` read 1) and `(frame-set-slot-int box -2
      ;; node)` writes at 1 + 24 - 8 = address 17 (INFERRED from those two reads).
      (let [box (box-of ir 0)]
        (is (int? box))
        (is (not (= node box)))
        (is (= node (jw/-ir-slab-unbox-node box)))
        (is (= node (jw/-ir-slab-unbox-form box))))
      (let [nilb (mk-block -353703190 [0])]        ;; a NIL block reads as nil
        (is (nil? (jw/-ir-slab-unbox-node nilb))))
      ;; (the JS-leg natives are not compared here: their path reads `vs.form-runtime/slabFormsCtx`,
      ;; a namespace this test runner does not load — measured `$.$ns.vs.form-runtime/slabFormsCtx is
      ;; not a function`; the JS leg's own reads of these blocks are the CLI's, exercised by the
      ;; JS-leg battery in the unit's Gate trailer)
      )))

