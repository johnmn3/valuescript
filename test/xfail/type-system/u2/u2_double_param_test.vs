;; gaps: TS-U2.4
(ns u2-double-param-test
  "Unit 2 of docs/type-system/PLAN.md, THE DOUBLE PARAMETER (docs/type-system/U2-unboxing.md §3.1's 2026-12-18 status,
   item 3; src/vs/jit_wasm.vs w5-guard-fmask and the definitions beside it, w5-ty-dbl-mask, w5-guard-install-f,
   w5-emit-guard-test-dbl, w5-emit-guard-unbox-dbl; src/vs/wasm/backend.vs d-guard-test-dbl, d-guard-unbox-dbl;
   src/vs/analyzer.vs ty-double-slot-mask): a parameter whose slot unit 1 types :double is tested at the frame's entry
   as a Double and read raw by the rung body, from an i64 alias that holds the Double's bits. Any other argument runs
   the boxed body.
   The first four deftests read the emitter's and the table's own functions. The last holds the answers of definitions
   over a Double parameter, for every kind of argument: they are Clojure's on either body, so they are red only if the
   edge answers wrong. NOT VERIFIED which source gives a parameter slot the text \":double\" in (ty-slot-types name
   arity): no row here proves the edge was taken. Written 2026-12-18, not built, not run.
   Red until the pair carries the definitions: the compiler's namespaces a test requires are the pair's."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.analyzer :as an]
            [vs.jit-wasm :as jw]))

(defn- env-with [k mask]   ;; a frame env carrying one guard mask under key k, as the env stores it: -2 - mask
  (jw/w5-env-put (jw/w5-env-empty) k (- -2 mask)))

(defn- env-with2 [k1 m1 k2 m2]
  (jw/w5-env-put (env-with k1 m1) k2 (- -2 m2)))

(deftest the-double-mask-reads-as-the-other-masks-do
  (is (= 0 (jw/w5-guard-fmask (jw/w5-env-empty))))
  (is (= 2 (jw/w5-guard-fmask (env-with (jw/w5-guard-fmask-key) 2))))
  (is (true? (jw/w5-guarded? (env-with (jw/w5-guard-fmask-key) 2))))
  (testing "a double parameter is one only under the rung body's env, and is no long parameter"
    (let [e (env-with (jw/w5-guard-fmask-key) 2)]
      (is (false? (jw/w5-guard-dbl-param? e 1)))
      (is (true? (jw/w5-guard-dbl-param? (jw/w5-guard-on e) 1)))
      (is (false? (jw/w5-guard-dbl-param? (jw/w5-guard-on e) 0)))
      (is (false? (jw/w5-guard-param? (jw/w5-guard-on e) 1))))))

(deftest the-aliases-rank-over-both-masks
  (testing "params 0 and 2 long, param 1 a Double: three aliases, in parameter order"
    (let [e (env-with2 (jw/w5-guard-mask-key) 5 (jw/w5-guard-fmask-key) 2)]
      (is (= 7 (jw/w5-guard-alias-mask e)))
      (is (= 3 (jw/w5-guard-count e)))
      (is (= 0 (jw/w5-guard-rank (jw/w5-guard-alias-mask e) 0)))
      (is (= 1 (jw/w5-guard-rank (jw/w5-guard-alias-mask e) 1)))
      (is (= 2 (jw/w5-guard-rank (jw/w5-guard-alias-mask e) 2)))))
  (testing "no double bit: the count the long mask gave"
    (let [e (env-with (jw/w5-guard-mask-key) 5)]
      (is (= 5 (jw/w5-guard-alias-mask e)))
      (is (= 2 (jw/w5-guard-count e))))))

(deftest a-frame-with-a-double-parameter-keeps-the-boxing-adapter
  (is (= #{0} (jw/w5-typed-raw-slots (env-with (jw/w5-guard-mask-key) 1) [["long" "any"] "long"])))
  (is (nil? (jw/w5-typed-raw-slots (env-with2 (jw/w5-guard-mask-key) 1 (jw/w5-guard-fmask-key) 2) [["long" "any"] "long"])))
  (is (nil? (jw/w5-typed-raw-slots (env-with2 (jw/w5-guard-mask-key) 1 (jw/w5-guard-fmask-key) 2) [["long" "double"] "double"]))))

(deftest the-tables-double-slot-mask
  (testing "a frame with no facts reads as Any: no bit"
    (is (= 0 (an/ty-double-slot-mask "no/such-name" 2)))
    (is (= 0 (an/ty-double-slot-mask "no/such-name" -1)))))

(defn area [r] (* 3.5 (* r r)))
(defn lerp [a b t] (+ a (* t (- b a))))
(defn half-up [x] (if (< x 0.5) (+ x 0.5) x))

(deftest a-double-parameter-answers-clojures-for-every-argument
  (testing "a Double"
    (is (= 14.0 (area 2.0)))
    (is (= 0.875 (area 0.5)))
    (is (= 0.0 (area 0.0)))
    (is (= 0.0 (area -0.0)))
    (is (= 2.5 (lerp 2.0 4.0 0.25)))
    (is (= 0.75 (half-up 0.25)))
    (is (= 0.75 (half-up 0.75))))
  (testing "a Long, past i32 too: the boxed body's answer"
    (is (= 14.0 (area 2)))
    (is (= java.lang.Double (class (area 2))))
    (is (= 3 (lerp 1 5 1/2)))
    (is (= java.lang.Long (class (lerp 2 4 1))))
    (is (= 6000000000 (lerp 3000000000 6000000000 1)))
    (is (= 7 (half-up 7)))
    (is (= java.lang.Long (class (half-up 7)))))
  (testing "an integral Double stays a Double"
    (is (= java.lang.Double (class (half-up 2.0))))
    (is (= java.lang.Double (class (lerp 2.0 4.0 1.0))))
    (is (= 4.0 (lerp 2.0 4.0 1.0))))
  (testing "a Ratio"
    (is (= 0.875 (area 1/2)))
    (is (= 5/6 (half-up 5/6))))
  (testing "what the operators throw, the definitions throw"
    (is (thrown? NullPointerException (area nil)))
    (is (thrown? Exception (half-up "a")))))
