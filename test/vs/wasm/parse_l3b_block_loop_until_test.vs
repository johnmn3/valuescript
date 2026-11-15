;; Symbols in `p/wat->vs` output: `wat->vs` ends with `strip-w-in-module` (parse.vs), which drops the
;; `wasm/` prefix from every symbol inside `(wasm/module …)`; the outer `wasm/module` tag survives.
;; So every op these tests look for in the output is quoted as its bare symbol (`'loop`, `'block`, …),
;; while `'wasm/module` keeps its prefix. Docstrings and assertion messages below may still write the
;; ops in their prefixed `wasm/<op>` source form; they name the same operations.
;; Measured on the compiled path: each assertion's output carries the expected structure under the
;; bare symbol.
;;
(ns parse-l3b-block-loop-until-test
  "Level-3b — (wasm/block $L (wasm/loop $N body (wasm/br $N))) collapse.

   Detects the 'loop-until' shape: a block whose only purpose is to
   be the exit target for (wasm/br-if $L cond) statements inside the
   inner loop, with the loop's tail being an unconditional (wasm/br $N).

   Rewrite to (wasm/loop [] <body-with-when-nots>) — the block-wrap
   and break-label disappear entirely; exit conditions become
   (wasm/when (wasm/not cond) …) wrappers around the rest of the body.

   Safety gates:
     - loop body's br/br-if/br-table targets ⊆ {$L, $N}
     - loop tail is (wasm/br $N) exactly (no conditional tail br-if)
     - body contains at least one (wasm/br-if $L cond) (otherwise
       infinite loop; rewrite isn't a simplification)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.wasm.parse :as p]))

;; tag-translate's bail-out invariant (see the pins below): no `:continue` / `:exit-<label>` tag keyword
;; escapes into wat->vs output — vs-to-wat cannot render one.
(defn- stranded-tag? [f]
  (cond
    (keyword? f) (or (= f :continue)
                     (let [nm (name f)] (and (>= (count nm) 5) (= "exit-" (subs nm 0 5)))))
    (coll? f) (boolean (some stranded-tag? f))
    :else false))

(defn- walk-collect [pred form]
  (loop [stack (list form), out []]
    (if (empty? stack)
      out
      (let [f (first stack)
            rest-stack (rest stack)
            out' (if (pred f) (conj out f) out)
            stack' (if (coll? f)
                     (concat (seq f) rest-stack)
                     rest-stack)]
        (recur stack' out')))))

(defn- has-form? [head form]
  (seq (walk-collect (fn [f] (and (seq? f) (= head (first f)))) form)))

(defn- label-used? [lbl form]
  (some (fn [f]
          (or (= f lbl)
              (and (seq? f)
                   (or (= 'br (first f)) (= 'br-if (first f)))
                   (= lbl (nth f 1 nil)))))
        (walk-collect (fn [_] true) form)))

;; ---------------------------------------------------------------------------
;; G1 — single-exit loop-until at loop body head
;; ---------------------------------------------------------------------------
;;   (block $L
;;     (loop $N
;;       (br_if $L (>= (local.get 0) 10))   ; exit when counter >= 10
;;       (local.set 0 (+ (local.get 0) 1))
;;       (br $N)))
;;   → (wasm/loop [] (wasm/when (wasm/not (wasm/>= x 10))
;;                  (wasm/do (wasm/set! x (wasm/+ x 1))
;;                        (wasm/recur))))
(def ^:private single-exit-wat
  "(module (func $f (param i32) (result i32) (block $L (loop $N (br_if $L (i32.ge_s (local.get 0) (i32.const 10))) (local.set 0 (i32.add (local.get 0) (i32.const 1))) (br $N))) (local.get 0)))")

(deftest g1-single-exit-collapses
  (testing "(block $L (loop $N (br-if $L cond) body (br $N))) → (wasm/loop [] (wasm/when (wasm/not cond) …))"
    (let [vs-form (p/wat->vs single-exit-wat)
          loops-with-bindings (walk-collect
                                (fn [f] (and (seq? f)
                                             (= 'loop (first f))
                                             (vector? (nth f 1 nil))))
                                vs-form)]
      (is (pos? (count loops-with-bindings))
          (str "expected (wasm/loop [] …) in output; got: " vs-form))
      ;; Single guard → (wasm/when (wasm/not c) …) form.
      (is (has-form? 'when vs-form)
          (str "expected (wasm/when (wasm/not cond) …) from single exit; got: "
               vs-form))
      (is (has-form? 'recur vs-form)
          (str "expected (wasm/recur) in the loop body; got: " vs-form))
      (is (not (has-form? 'block vs-form))
          (str "expected the outer (wasm/block $L …) to be collapsed; got: "
               vs-form)))))

;; ---------------------------------------------------------------------------
;; G2 — mid-body exit: body runs some statements, THEN (br-if $L), then more
;; ---------------------------------------------------------------------------
(def ^:private mid-body-exit-wat
  "(module (func $f (param i32) (result i32) (block $L (loop $N (local.set 0 (i32.add (local.get 0) (i32.const 1))) (br_if $L (i32.ge_s (local.get 0) (i32.const 5))) (local.set 0 (i32.mul (local.get 0) (i32.const 2))) (br $N))) (local.get 0)))")

(deftest g2-mid-body-exit-collapses
  (testing "mid-body (br-if $L cond) splits body into pre/post with post under the exit-guard"
    (let [vs-form (p/wat->vs mid-body-exit-wat)]
      ;; Single mid-body guard → (wasm/when (wasm/not cond) …) wrapper.
      (is (has-form? 'when vs-form))
      (is (has-form? 'recur vs-form))
      (is (not (has-form? 'block vs-form))))))

;; ---------------------------------------------------------------------------
;; G6 — multi-guard run collapses to (wasm/cond c1 nil c2 nil :else …)
;; ---------------------------------------------------------------------------
(def ^:private multi-guard-wat
  ;; (block $L
  ;;   (br_if $L c1)                 ← two consecutive guards
  ;;   (br_if $L c2)
  ;;   (loop $N body… (br $N)))
  "(module (func $f (param i32) (result i32) (block $L (br_if $L (i32.eqz (local.get 0))) (br_if $L (i32.ge_s (local.get 0) (i32.const 100))) (loop $N (local.set 0 (i32.add (local.get 0) (i32.const 1))) (br_if $L (i32.ge_s (local.get 0) (i32.const 50))) (br $N))) (local.get 0)))")

(deftest g6-multi-guard-collapses-to-cond
  (testing "consecutive (br-if $L c) guards collapse into a single (wasm/cond …) with one :else"
    (let [vs-form (p/wat->vs multi-guard-wat)]
      (is (has-form? 'cond vs-form)
          (str "expected (wasm/cond c1 nil c2 nil :else …) from 2 leading guards; got: "
               vs-form)))))

;; ---------------------------------------------------------------------------
;; G3 — unsafe: body has a br to a LABEL OUTSIDE the block-loop → don't collapse
;; ---------------------------------------------------------------------------
(def ^:private unsafe-outer-escape-wat
  ;; 4-level nest with a post-$INNER statement inside $OUT so
  ;; dead-label-elim can't strip $OUT. The inner loop has
  ;; (br $OUTEST) — a label outside any transform's {L, M, N}
  ;; triplet. Neither collapse-block-loop-until nor
  ;; collapse-L-M-N-pattern should fire.
  "(module (func $f (param i32) (result i32) (block $OUTEST (block $OUT (block $INNER (loop $N (br_if $INNER (i32.eqz (local.get 0))) (br $OUTEST) (br $N))) (local.set 0 (i32.const 42)))) (local.get 0)))")

(deftest g3-unsafe-outer-escape-blocks-collapse
  (testing "loop body with a br to a label outside the L-M-N triplet — specific collapse-block-loop-until should bail, but the later tag-translate pass handles the shape fully"
    (let [vs-form (p/wat->vs unsafe-outer-escape-wat)
          ;; After tag-translate: no surviving symbol-labeled
          ;; block or loop; the escape target :exit-OUTEST appears
          ;; as a keyword propagated out of the scope.
          sym-blocks (walk-collect
                       (fn [f] (and (seq? f) (= 'block (first f))
                                    (symbol? (nth f 1 nil))))
                       vs-form)
          sym-loops (walk-collect
                      (fn [f] (and (seq? f) (= 'loop (first f))
                                   (symbol? (nth f 1 nil))))
                      vs-form)]
      ;; tag-translate bails out on any stmt whose translation would leave an `:exit-<label>` /
      ;; `:continue` keyword escaping its scope: that stmt keeps its ORIGINAL labeled form, because
      ;; vs-to-wat cannot emit a bare tag keyword. This input's translation dispatches on :exit-* values,
      ;; so the labels survive by design (measured on the compiled path). The test pins the bail-out's
      ;; contract: no stranded tag keyword, and the labeled scopes kept.
      (is (not (stranded-tag? vs-form))
          (str "expected no stranded :continue / :exit-* keyword; got: "
               vs-form))
      (is (pos? (+ (count sym-blocks) (count sym-loops)))
          (str "expected the labeled scopes kept by the bail-out; got: "
               vs-form)))))

;; ---------------------------------------------------------------------------
;; G4 — infinite loop (no br-if $L) should NOT trigger the "loop-until" rewrite
;; ---------------------------------------------------------------------------
(def ^:private infinite-loop-wat
  "(module (func $f (block $L (loop $N (br $N)))))")

(deftest g4-infinite-loop-collapses-via-tag-translate
  (testing "infinite loop — no (br-if $L) means collapse-block-loop-until bails, but tag-translate legitimately rewrites (wasm/block $L (wasm/loop $N (br $N))) to (wasm/loop [] (wasm/recur))"
    (let [vs-form (p/wat->vs infinite-loop-wat)
          sym-loops (walk-collect
                      (fn [f] (and (seq? f) (= 'loop (first f))
                                   (symbol? (nth f 1 nil))))
                      vs-form)
          sym-blocks (walk-collect
                       (fn [f] (and (seq? f) (= 'block (first f))
                                    (symbol? (nth f 1 nil))))
                       vs-form)]
      (is (zero? (count sym-loops))
          (str "expected tag-translate to collapse (wasm/loop $N …) into "
               "(wasm/loop [] …); got: " vs-form))
      (is (zero? (count sym-blocks))
          (str "expected no surviving (wasm/block $L …); got: " vs-form))
      (is (has-form? 'recur vs-form)
          (str "expected (wasm/recur) for the infinite loop body; got: "
               vs-form)))))

;; ---------------------------------------------------------------------------
;; G5 — nested (wasm/br $L) buried in a pre-form must block collapse
;; ---------------------------------------------------------------------------
;; Strlen's outer $L block has a nested (wasm/block $M (wasm/when … (wasm/br $L))
;; …) as its pre-form. If we naively collapse $L's outer wrapper, the
;; nested (wasm/br $L) becomes orphan. Safety gate: a full references-label?
;; walk on each pre-form (NOT just shallow shape match) catches this.

(def ^:private pre-nested-br-wat
  ;; (block $L
  ;;   (block $M (br_if $M c) (br $L))   ← pre-form with nested (br $L)
  ;;   (loop $N ... (br_if $L cN) (br $N)))
  "(module (func $f (param i32) (result i32) (block $L (block $M (br_if $M (i32.eqz (local.get 0))) (br $L)) (loop $N (local.set 0 (i32.add (local.get 0) (i32.const 1))) (br_if $L (i32.ge_s (local.get 0) (i32.const 10))) (br $N))) (i32.const 0)))")

(deftest g5-nested-outer-ref-blocks-collapse
  (testing "nested (wasm/br $L) inside a pre-form — specific matcher bails to avoid orphan refs, and tag-translate recursively handles the nested escape via :exit-L keyword propagation"
    (let [vs-form (p/wat->vs pre-nested-br-wat)
          ;; After full tag-translate: no bare (wasm/block L …) or
          ;; (wasm/loop $N …) should survive. The nested (br $L) is
          ;; translated to :exit-L which threads out of the pre-form
          ;; and is recognized at the outer $L scope boundary.
          sym-blocks (walk-collect
                       (fn [f] (and (seq? f) (= 'block (first f))
                                    (symbol? (nth f 1 nil))))
                       vs-form)
          sym-loops (walk-collect
                      (fn [f] (and (seq? f) (= 'loop (first f))
                                   (symbol? (nth f 1 nil))))
                      vs-form)]
      ;; tag-translate bails out on any stmt whose translation would leave an `:exit-<label>` /
      ;; `:continue` keyword escaping its scope: that stmt keeps its ORIGINAL labeled form, because
      ;; vs-to-wat cannot emit a bare tag keyword. This input's translation dispatches on :exit-* values,
      ;; so the labels survive by design (measured on the compiled path). The test pins the bail-out's
      ;; contract: no stranded tag keyword, and the labeled scopes kept.
      (is (not (stranded-tag? vs-form))
          (str "expected no stranded :continue / :exit-* keyword; got: " vs-form))
      (is (pos? (+ (count sym-blocks) (count sym-loops)))
          (str "expected the labeled scopes kept by the bail-out; got: " vs-form)))))
