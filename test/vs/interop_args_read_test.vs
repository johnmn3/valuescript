;; 2026-09-25 (integrator, the generator's U3) — the IRInterop / IRRecur `args` reads.
;;
;; MEASURED on the shipped pair (the 2026-09-25 cut, the first pair to RUN jit_wasm.vs's members as wasm):
;; `vs.jit-wasm/interop-argc` (func[1408]) loads `i32.load offset=28` — IRCall's args slot, which is
;; an IRInterop's TARGET — on a node whose args sit at slot 3 (@+36). The cause is w5-emit-irget's
;; caller-trust fold: every `(ir-get x "args")` in a host/UNI-frame body grounded to +28 whatever the
;; receiver's typekey (IRRecur's args is slot 0, @+24). Every `(.m x a …)` in the corpus therefore emitted
;; with argc 0 (h.c0 + the name: `TRIP!startsWith` from the new reader's vs-read-number), and the walkers'
;; IRRecur / IRInterop arms read the wrong word.
;;
;; The fix (jit_wasm.vs): `-ir-args` (the typekey-dispatched read, spelled without `ir-get`) at every
;; IRInterop / IRRecur receiver; the fold's "args" row retired (-u5-irget-field-for); `js-nan?` counted
;; by the nil/bool recognizer (its UNI arm boxes through boxbool-fi — unrecognized, the frame stayed
;; unmarked and the member called the default 24).
;;
;; This file is RED on the pair that carries the fold (the shipped cut: the old members answer 0 / 28 /
;; false) and GREEN from the first pair whose jit_wasm.vs members were emitted from the fixed source —
;; the generational receipt for the fix. The blocks are minted as the analyzer's flip mints them (the
;; ir_node_accessor_test precedent): typekey · count · slots, refs via frame-set-slot-offset.
(ns interop-args-read-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.jit-wasm :as jw]))

(defn- mk-block [tk slots]        ;; a node / form block: typekey · count · slots (a vector-wrapped slot is a ref)
  (let [b (frame-create tk (count slots))]
    (loop [i 0]
      (when (< i (count slots))
        (let [v (nth slots i)]
          (if (vector? v) (frame-set-slot-offset b i (nth v 0)) (frame-set-slot-int b i v)))
        (recur (inc i))))
    b))

(defn- int-lit [v] (mk-block 0x4e4c4954 [v 0 0]))          ;; IRLiteral [value kind valueHi], kind 0 = an int
(defn- nil-lit []  (mk-block 0x4e4c4954 [0 1 0]))          ;; kind 1 = nil
(defn- form-list [nodes]                                    ;; a 'list' FORM of node refs
  (mk-block 0x6c697374 (loop [i 0 acc []] (if (< i (count nodes)) (recur (inc i) (conj acc [(nth nodes i)])) acc))))

(deftest interop-args-slot-3
  (testing "IRInterop [kind target nameId args]: the args list is slot 3 (@+36) — never IRCall's slot 1"
    (let [t    (int-lit 42)
          a0   (int-lit 1)
          a1   (int-lit 2)
          args (form-list [a0 a1])
          node (mk-block 0x4e494e54 [0 [t] 7 [args]])]
      (is (= 0 (jw/ir-interop-kind node)))
      (is (= t (jw/ir-interop-target node)))
      (is (= 2 (jw/interop-argc node)) "argc read at +36, not the target at +28")
      (is (= a0 (jw/interop-arg node 0)))
      (is (= a1 (jw/interop-arg node 1)))))
  (testing "an IRInterop with no args (a property GET) still answers 0"
    (let [node (mk-block 0x4e494e54 [1 [(int-lit 1)] 9 0])]
      (is (= 0 (jw/interop-argc node))))))

(deftest recur-args-slot-0
  (testing "IRRecur [args]: the args list is slot 0 (@+24)"
    (let [args (form-list [(nil-lit) (int-lit 3)])
          node (mk-block 0x4e524543 [[args]])]
      (is (= args (jw/w9e-w2-args-of node)))
      (is (= 2 (jw/ir-count (jw/w9e-w2-args-of node))))
      (is (true? (jw/w6nb-walk node)) "the nil/bool recognizer sees the nil literal inside the recur's args"))))

(deftest fold-and-recognizer-rows
  (testing "the +28 fold keeps only its internId key"
    (is (= 24 (jw/-u5-irget-field-for "internId")))
    (is (= -1 (jw/-u5-irget-field-for "args")))
    (is (= -1 (jw/-u5-irget-field-for "nameId"))))
  (testing "js-nan? is a bool-producing callee for the nil/bool recognizer"
    (is (true? (jw/w6-bool-op-name? "js-nan?")))
    (is (true? (jw/w6-bool-op-name? "nil?")))
    (is (false? (jw/w6-bool-op-name? "inc")))))
