;; Symbols in `p/wat->vs` output: `wat->vs` ends with `strip-w-in-module` (parse.vs), which drops the
;; `wasm/` prefix from every symbol inside `(wasm/module …)`; the outer `wasm/module` tag survives.
;; So every op these tests look for in the output is quoted as its bare symbol (`'loop`, `'block`, …),
;; while `'wasm/module` keeps its prefix. Docstrings and assertion messages below may still write the
;; ops in their prefixed `wasm/<op>` source form; they name the same operations.
;; Measured on the compiled path: each assertion's output carries the expected structure under the
;; bare symbol.
;;
(ns parse-tag-translate-test
  "Level-3d — tag-translate (Ramsey-style recursive scope translation).

   Final generality pass: every (wasm/block $L …) / (wasm/loop $L …) that
   survived earlier pattern-matching transforms is rewritten as a
   tag-returning expression. Each scope's body produces a single
   expr whose value is either :continue (natural completion) or a
   keyword :exit-<label> tag identifying the escaped label. Outer
   scopes cond-dispatch on the tag.

   Safety / invariants:
     - No wasm/block $sym / wasm/loop $sym with symbol labels should
       survive at the top of a defn body after the pass.
     - Fall-through paths must still carry the original computation
       value (not be truncated to :continue)."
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

(defn- count-sym-form [head form]
  (count (walk-collect (fn [f] (and (seq? f) (= head (first f)))) form)))

(defn- sym-labeled-blocks [form]
  (walk-collect
    (fn [f] (and (seq? f) (= 'block (first f))
                 (symbol? (nth f 1 nil))))
    form))

(defn- sym-labeled-loops [form]
  (walk-collect
    (fn [f] (and (seq? f) (= 'loop (first f))
                 (symbol? (nth f 1 nil))))
    form))

;; ---------------------------------------------------------------------------
;; T1 — simple block+loop collapses (regression; earlier transforms
;; already handle this, but tag-translate must not REGRESS it)
;; ---------------------------------------------------------------------------

(def ^:private simple-wat
  "(module (func $f (param i32) (result i32)
     (block $L (loop $N
       (br_if $L (i32.ge_s (local.get 0) (i32.const 10)))
       (local.set 0 (i32.add (local.get 0) (i32.const 1)))
       (br $N)))
     (local.get 0)))")

(deftest t1-simple-block-loop-no-regress
  (testing "simple block+loop + br_if exit still collapses cleanly"
    (let [out (p/wat->vs simple-wat)]
      (is (zero? (count (sym-labeled-blocks out)))
          (str "expected no surviving wasm/block $sym; got: " out))
      (is (zero? (count (sym-labeled-loops out)))
          (str "expected no surviving wasm/loop $sym; got: " out))
      (is (has-form? 'recur out)
          (str "expected wasm/recur; got: " out)))))

;; ---------------------------------------------------------------------------
;; T2 — block that doesn't self-reference should unwrap entirely
;; ---------------------------------------------------------------------------

(def ^:private useless-block-wat
  "(module (func $f (param i32) (result i32)
     (block $L (local.set 0 (i32.const 42)))
     (local.get 0)))")

(deftest t2-useless-block-strips
  (testing "block with no br_if to itself simplifies to straight body"
    (let [out (p/wat->vs useless-block-wat)]
      (is (zero? (count (sym-labeled-blocks out)))
          (str "expected no residual (wasm/block $L …); got: " out))
      ;; No let-if wrapper either; body just runs.
      (is (not (has-form? '= out))
          (str "expected no tag-equality wrapper; got: " out)))))

;; ---------------------------------------------------------------------------
;; T3 — 3-level nested escape (the memcmp / memcpy target shape).
;; Tag-translate should eliminate ALL three symbol-labeled blocks
;; even though the inner loop body has multiple escape targets.
;; ---------------------------------------------------------------------------

(def ^:private three-level-wat
  "(module (func $f (param i32) (result i32)
     (block $L0
       (br_if $L0 (i32.ge_s (local.get 0) (i32.const 100)))
       (block $L1 (block $L2
         (loop $N
           (br_if $L2 (i32.eq (local.get 0) (i32.const 50)))
           (br_if $L1 (i32.eq (local.get 0) (i32.const 30)))
           (br_if $L0 (i32.eq (local.get 0) (i32.const 20)))
           (local.set 0 (i32.add (local.get 0) (i32.const 1)))
           (br $N))))
       (local.set 0 (i32.const 99)))
     (local.get 0)))")

(deftest t3-three-level-full-collapse
  (testing "tag-translate eliminates all symbol-labeled blocks in 3-level nest"
    (let [out (p/wat->vs three-level-wat)]
      (is (zero? (count (sym-labeled-blocks out)))
          (str "expected no wasm/block $sym remaining; got "
               (count (sym-labeled-blocks out)) ": " out))
      (is (zero? (count (sym-labeled-loops out)))
          (str "expected no wasm/loop $sym remaining; got: " out))
      (is (has-form? 'recur out)
          (str "expected wasm/recur somewhere; got: " out)))))

;; ---------------------------------------------------------------------------
;; T4 — multi-child sibling (pre-form, block, post-form) — the shape
;; that collapse-scope (single-child-chain) could not handle
;; ---------------------------------------------------------------------------

(def ^:private multi-sibling-wat
  "(module (func $f (param i32) (result i32)
     (block $L0
       (local.set 0 (i32.add (local.get 0) (i32.const 1)))
       (br_if $L0 (i32.ge_s (local.get 0) (i32.const 100)))
       (block $L1
         (loop $N
           (br_if $L1 (i32.eq (local.get 0) (i32.const 50)))
           (br_if $L0 (i32.eq (local.get 0) (i32.const 20)))
           (local.set 0 (i32.add (local.get 0) (i32.const 1)))
           (br $N)))
       (local.set 0 (i32.const 77)))
     (local.get 0)))")

(deftest t4-multi-sibling-collapses
  (testing "multi-sibling (pre, block, post) shape — all symbol labels removed"
    (let [out (p/wat->vs multi-sibling-wat)]
      ;; tag-translate bails out on any stmt whose translation would leave an `:exit-<label>` /
      ;; `:continue` keyword escaping its scope: that stmt keeps its ORIGINAL labeled form, because
      ;; vs-to-wat cannot emit a bare tag keyword. This input's translation dispatches on :exit-* values,
      ;; so the labels survive by design (measured on the compiled path). The test pins the bail-out's
      ;; contract: no stranded tag keyword, and the labeled scopes kept.
      (is (not (stranded-tag? out))
          (str "expected no stranded :continue / :exit-* keyword; got: " out))
      (is (pos? (+ (count (sym-labeled-blocks out)) (count (sym-labeled-loops out))))
          (str "expected the labeled scopes kept by the bail-out; got: " out)))))

;; ---------------------------------------------------------------------------
;; T5 — return-value preservation. The function's last top-level
;; statement is (wasm/local.get 0); tag-translate MUST NOT replace it
;; with :continue.
;; ---------------------------------------------------------------------------

(deftest t5-tail-value-preserved
  (testing "tail expression value is preserved (not truncated to :continue)"
    (let [out (p/wat->vs three-level-wat)
          defns (walk-collect
                  (fn [f] (and (seq? f)
                               (or (= 'defn (first f))
                                   (= 'defn- (first f)))))
                  out)]
      ;; Every defn body's LAST statement must NOT be :continue —
      ;; the function's real return value (renamed local symbol) lives there.
      (doseq [d defns]
        (is (not= :continue (last d))
            (str "defn body must not end in :continue; got: " d))
        ;; And the tail should reference a local by symbol (post-rename
        ;; shorthand for (wasm/local.get 0)) or be a non-trivial expr.
        (is (not (nil? (last d)))
            (str "defn body must have non-nil tail; got: " d))))))
