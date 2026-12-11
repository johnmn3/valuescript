;; vs-test-timeout: 600
;; gaps: TS-U2.4 TS-U2.5
(ns u2-call-edge-test
  "Unit 2 of docs/type-system/PLAN.md (docs/type-system/U2-unboxing.md §2.2 (c), (d), THE TYPED ENTRY): a long or a
   Double crosses a call edge to a definition whose summary proves the signature without a box. The callee's record
   compiles an instance per signature, keyed by the definition's content plus the type arguments, never by the
   expression. A protocol call on a receiver whose type is proven reaches the impl the same way. From an `any` call site
   (apply, the Var's value, a fn read from a collection, map) the generic entry is taken, and the answers are Clojure's
   for every argument type.
   The callees are self-recursive by name so that THE INLINER cannot replace the call with the body. NOT VERIFIED that
   il_root refuses a self-call; the spec's step 5 checks it in the module before these allocation rows are trusted.
   Red today: no typed entry exists (runtime_abi.vs def-module-for frames one $entry with i32 params and result), so
   each call boxes an argument past 65,535 and its result (P3-immediates.md B1, B7, B8), and every Double is a block."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(def n 100000)

(defn- blocks [lap] (reduce + (subvec lap 0 15)))

(defn- grown
  "blocks allocated by (f (* 2 n)) less those by (f n), after one warm run (u2_loop_carry_test.vs's instrument)"
  [f]
  (f n)
  (m/lap!)
  (f n)
  (let [l1 (m/lap!)]
    (f (* 2 n))
    (let [l2 (m/lap!)]
      (- (blocks l2) (blocks l1)))))

;; summary: (Num a, Num b) => a -> b -> a; instances long,long>long and double,double>double
(defn step [x k] (if (<= k 0) x (step (+ x 1) (dec k))))
(defn call-step [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (step i 2))) acc)))

(defn dstep [x k] (if (<= k 0) x (dstep (+ (* x 0.999) 0.5) (dec k))))
(defn call-dstep [n] (loop [i 0 x 0.25] (if (< i n) (recur (inc i) (dstep x 1)) x)))
(defn inline-dstep [n] (loop [i 0 x 0.25] (if (< i n) (recur (inc i) (+ (* x 0.999) 0.5)) x)))   ;; the same IEEE ops

;; prim_rows.clj's protocol-mono, verbatim: t's type is T1, whose impl is inline (no later extend can replace it)
(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)))
(defn protocol-mono [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm t i))) acc))))

(deftest a-long-crosses-a-call-edge-unboxed
  (is (= 501500 (call-step 1000)))
  (is (= 5000150000 (call-step n)))
  (is (= java.lang.Long (class (call-step n))))
  (is (<= (grown call-step) 4)))

(deftest a-double-crosses-a-call-edge-unboxed
  (is (= (inline-dstep n) (call-dstep n)))
  (is (= java.lang.Double (class (call-dstep n))))
  (is (<= (grown call-dstep) 4)))

(deftest a-protocol-call-on-a-proven-type
  (is (= 5000250000 (protocol-mono n)))
  (is (<= (grown protocol-mono) 4)))

;; every site below is `any` to the table: the generic entry answers, whatever the argument is
(def step-in-a-vector [step])
(defn call-any [xs] (reduce (fn [a x] (+ a (step x 1))) 0 xs))

(deftest any-call-sites-take-the-generic-entry
  (testing "apply, the Var's value, a fn read from a collection"
    (is (= 7/2 (apply step [3/2 2])))
    (is (= 4.5 ((deref (var step)) 2.5 2)))
    (is (= 3000000002 ((first step-in-a-vector) 3000000000 2))))
  (testing "arguments no long instance serves"
    (is (= 3N (step 1N 2)))
    (is (= java.lang.Double (class (step 2.0 1))))
    (is (= java.lang.Long (class (step 1 2))))
    (is (= [2 3.5 3/2] (vec (map (fn [x] (step x 1)) [1 2.5 1/2]))))
    (is (= 5.5 (call-any [1 2.5]))))
  (testing "what + throws, step throws"
    (is (thrown? NullPointerException (step nil 1)))
    (is (thrown? Exception (step "a" 1)))))
