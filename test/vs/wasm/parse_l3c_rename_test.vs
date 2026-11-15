(ns parse-l3c-rename-test
  "Level-3c — rename synthesized p<N> / l<N> / B<N> to pool letters.

   Pools (per-defn, first-appearance order):
     params  → x y z w a b c d
     locals  → i j k m n p q r
     labels  → L M N P Q R S T

   Overflow (>8 of any kind) keeps the original name."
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

(defn- has-sym? [sym form]
  (seq (walk-collect (fn [f] (= f sym)) form)))

;; ---------------------------------------------------------------------------
;; G1 — anonymous params get renamed to pool letters (x y z …)
;; ---------------------------------------------------------------------------

(deftest g1-anon-params-renamed
  (testing "(param i32 i32 i32) → [x y z], no stray p0/p1/p2"
    (let [wat "(module (func $f (param i32 i32 i32) (result i32) (i32.add (local.get 0) (i32.add (local.get 1) (local.get 2)))))"
          vs-form (p/wat->vs wat)]
      (is (has-sym? 'x vs-form)
          (str "expected 'x in form; got: " vs-form))
      (is (has-sym? 'y vs-form)
          (str "expected 'y in form; got: " vs-form))
      (is (has-sym? 'z vs-form)
          (str "expected 'z in form; got: " vs-form))
      (is (not (has-sym? 'p0 vs-form))
          (str "expected no 'p0 remnant; got: " vs-form))
      (is (not (has-sym? 'p1 vs-form))
          (str "expected no 'p1 remnant; got: " vs-form)))))

;; ---------------------------------------------------------------------------
;; G2 — anonymous locals get renamed to i/j/k …
;; ---------------------------------------------------------------------------

(deftest g2-anon-locals-renamed
  (testing "(local i32 i32) → [i j], no stray l0/l1"
    (let [wat "(module (func $f (result i32) (local i32 i32) (local.set 0 (i32.const 1)) (local.set 1 (i32.const 2)) (i32.add (local.get 0) (local.get 1))))"
          vs-form (p/wat->vs wat)]
      (is (has-sym? 'i vs-form)
          (str "expected 'i in form; got: " vs-form))
      (is (has-sym? 'j vs-form)
          (str "expected 'j in form; got: " vs-form))
      (is (not (has-sym? 'l0 vs-form))
          (str "expected no 'l0 remnant; got: " vs-form)))))

;; ---------------------------------------------------------------------------
;; G3 — anonymous labels get renamed to L/M/N …
;; ---------------------------------------------------------------------------

(deftest g3-anon-labels-renamed
  (testing "no synthesized B<N> label survives the pipeline to be renamed: tag-translate collapses a bare (loop (br 0)) to (loop [] (recur))"
    ;; An anonymous label never reaches the L3c rename: tag-translate is the LAST
    ;; structural-uplift pass and rewrites every surviving (wasm/block $L …) /
    ;; (wasm/loop $L …), leaving zero symbol-labeled blocks/loops, so the label
    ;; pool (L M N …) is reachable by no input. A bare (loop (br 0)) collapses to
    ;; a recur loop, as in parse_l3b_block_loop_until_test.vs G4 (an infinite loop
    ;; collapses to (wasm/loop [] …) with a recur).
    ;;
    ;; Measured on the compiled path: (p/wat->vs wat) is
    ;;   (wasm/module (defn- f {:return :none} [] (loop [] (recur))))
    ;; — the same answer as l3b G4's input. This test pins that answer.
    (let [wat "(module (func $f (loop (br 0))))"
          vs-form (p/wat->vs wat)]
      (is (not (has-sym? 'B1 vs-form))
          (str "expected no 'B1 remnant; got: " vs-form))
      (is (not (has-sym? 'L vs-form))
          (str "expected no renamed label (none survives tag-translate); got: " vs-form))
      (is (or (has-sym? 'recur vs-form) (has-sym? 'wasm/recur vs-form))
          (str "expected the bare loop collapsed to a recur loop; got: " vs-form)))))

;; ---------------------------------------------------------------------------
;; G4 — named params/locals pass through unchanged (no spurious rename)
;; ---------------------------------------------------------------------------

(deftest g4-named-not-renamed
  (testing "(param $foo i32) stays 'foo, not renamed to 'x"
    (let [wat "(module (func $f (param $foo i32) (result i32) (local.get $foo)))"
          vs-form (p/wat->vs wat)]
      (is (has-sym? 'foo vs-form)
          (str "expected named 'foo to survive; got: " vs-form))
      (is (not (has-sym? 'x vs-form))
          (str "expected no pool rename of named param; got: " vs-form)))))
