;; Symbols in `p/wat->vs` output: `wat->vs` ends with `strip-w-in-module` (parse.vs), which drops the
;; `wasm/` prefix from every symbol inside `(wasm/module …)`; the outer `wasm/module` tag survives.
;; So every op these tests look for in the output is quoted as its bare symbol (`'loop`, `'block`, …),
;; while `'wasm/module` keeps its prefix. Docstrings and assertion messages below may still write the
;; ops in their prefixed `wasm/<op>` source form; they name the same operations.
;; Measured on the compiled path: each assertion's output carries the expected structure under the
;; bare symbol.
;;
(ns parse-l3b-collapse-scope-test
  "Level-3b — generalized nested-block collapse via `collapse-scope`.

   The L-M-N pattern (commit 7ed4838) specifically handled
   (wasm/block $L (wasm/block $M (wasm/loop $N …)) post). collapse-scope
   generalizes to arbitrary-depth single-child block chains:
     (wasm/block $L0 guards*
       (wasm/block $L1 (wasm/block $L2 … (wasm/block $Lk (wasm/loop $N body))…))
       post)
   plus the post-L0 dispatch condition is `(not= tag :exit-L0)` so
   natural loop fall-through also runs post-L0."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.wasm.parse :as p]))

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

(defn- find-tags [form]
  (walk-collect (fn [f]
                  (and (keyword? f)
                       (clojure.string/starts-with? (name f) "exit-")))
                form))

;; ---------------------------------------------------------------------------
;; G1 — 3-level nested single-child blocks + loop → tagged collapse
;; ---------------------------------------------------------------------------
;;
;; (block $L0
;;   (br_if $L0 c-guard)
;;   (block $L1 (block $L2
;;     (loop $N
;;       (br_if $L2 c2)     ; innermost escape — exits L2
;;       (br_if $L1 c1)     ; mid escape — exits L1
;;       (br_if $L0 c0)     ; outermost escape — exits L0, skips post
;;       (local.set 0 ...)
;;       (br $N))))
;;   (local.set 0 99))      ; post-L0
;;
;; Expected: collapsed to a tagged loop with :exit-L0, :exit-L1,
;; :exit-L2 tags; post-L0 runs iff tag != :exit-L0.

(def ^:private three-level-wat
  "(module (func $f (param i32) (result i32) (block $L0 (br_if $L0 (i32.ge_s (local.get 0) (i32.const 100))) (block $L1 (block $L2 (loop $N (br_if $L2 (i32.eq (local.get 0) (i32.const 50))) (br_if $L1 (i32.eq (local.get 0) (i32.const 30))) (br_if $L0 (i32.eq (local.get 0) (i32.const 20))) (local.set 0 (i32.add (local.get 0) (i32.const 1))) (br $N)))) (local.set 0 (i32.const 99))) (local.get 0)))")

(deftest g1-three-level-collapse
  (testing "3-level nested single-child blocks + loop → tagged cond"
    (let [vs-form (p/wat->vs three-level-wat)
          loops-with-bindings (walk-collect
                                (fn [f] (and (seq? f)
                                             (= 'loop (first f))
                                             (vector? (nth f 1 nil))))
                                vs-form)
          tags (find-tags vs-form)]
      (is (pos? (count loops-with-bindings))
          (str "expected (wasm/loop [] …) in output; got: " vs-form))
      (is (has-form? 'recur vs-form)
          (str "expected (wasm/recur) continue path; got: " vs-form))
      (is (>= (count (set tags)) 2)
          (str "expected at least 2 distinct :exit-* tags from 3 escape "
               "labels; got tags: " (vec (set tags))))
      ;; No surviving (wasm/block $L<n> …) — all three levels collapsed.
      (let [surviving-blocks
            (walk-collect (fn [f]
                            (and (seq? f)
                                 (= 'block (first f))
                                 (symbol? (nth f 1 nil))))
                          vs-form)]
        (is (zero? (count surviving-blocks))
            (str "expected all 3 outer blocks to collapse; got "
                 (count surviving-blocks) " surviving: "
                 (mapv (fn [b] (nth b 1)) surviving-blocks)))))))

;; ---------------------------------------------------------------------------
;; G2 — 2-level with post-code — same shape as L-M-N but the collapse-
;; scope path exercises the generalized output form (tag check via
;; `(not= tag :exit-L0)` instead of `(= tag :exit-<deepest>)`)
;; ---------------------------------------------------------------------------

(def ^:private two-level-with-post-wat
  "(module (func $f (param i32) (result i32) (block $L0 (block $L1 (loop $N (br_if $L1 (i32.eq (local.get 0) (i32.const 5))) (br_if $L0 (i32.eq (local.get 0) (i32.const 9))) (local.set 0 (i32.add (local.get 0) (i32.const 1))) (br $N))) (local.set 0 (i32.mul (local.get 0) (i32.const 2)))) (local.get 0)))")

(deftest g2-post-check-uses-not-equals-L0
  (testing "post-code check is (wasm/not (wasm/= tag :exit-L0)) — natural fall-through also runs post"
    (let [vs-form (p/wat->vs two-level-with-post-wat)
          ;; Walk for (wasm/when (wasm/not (wasm/= tag :exit-…)) …) shape.
          when-nots
          (walk-collect
            (fn [f]
              (and (seq? f)
                   (= 'when (first f))
                   (>= (count f) 3)
                   (let [c (nth f 1)]
                     (and (seq? c) (= 'not (first c))
                          (let [eq (nth c 1)]
                            (and (seq? eq) (= '= (first eq))))))))
            vs-form)]
      (is (pos? (count when-nots))
          (str "expected (wasm/when (wasm/not (wasm/= tag :exit-…)) …) post-check; "
               "got: " vs-form)))))

;; ---------------------------------------------------------------------------
;; G3 — k=0 single-level case does NOT fire collapse-scope (deferred
;; to collapse-block-loop-until which produces cleaner when-not)
;; ---------------------------------------------------------------------------

(def ^:private single-level-wat
  "(module (func $f (param i32) (result i32) (block $L (loop $N (br_if $L (i32.ge_s (local.get 0) (i32.const 10))) (local.set 0 (i32.add (local.get 0) (i32.const 1))) (br $N))) (local.get 0)))")

(deftest g3-single-level-defers-to-specific-matcher
  (testing "k=0 (no inner block) → collapse-scope bails, collapse-block-loop-until produces when-not"
    (let [vs-form (p/wat->vs single-level-wat)]
      ;; Single-guard output should be (wasm/when (wasm/not …) …), NOT a
      ;; tagged (wasm/let [tag …] …) structure.
      (is (has-form? 'when vs-form)
          (str "expected (wasm/when (wasm/not …) …); got: " vs-form))
      ;; No tag-let expected for single-level.
      (let [tag-lets (walk-collect
                       (fn [f]
                         (and (seq? f)
                              (= 'let (first f))
                              (vector? (nth f 1 nil))
                              (let [bs (nth f 1)]
                                (and (>= (count bs) 2)
                                     (= 'tag (nth bs 0))))))
                       vs-form)]
        (is (zero? (count tag-lets))
            (str "expected no (wasm/let [tag …] …) — single-level uses "
                 "when-not path; got: " vs-form))))))
