(ns fn-valued-coll-ctors-test
  "conj, vector and hash-set as FUNCTION VALUES, through swap!, map, reduce and apply, on the probe pair's builder. The
   form is C's (out/u1.md 2026-12-14 6:58 AM ET), measured on the shipped pair of main 3298335813a:
   [[1] ([1 3] [2 4]) #{2 1} #{2 1}]. On the probe pairs of ts/unit-1 before the fix every compile stopped at stage 4,
   `X 4 0 769 vs.core/conj-slab-arm` (rc 75): vs.wasm.backend/uni-module bound a nine-capture closure, packed through
   vs.core/vs-vector, whose host leg is a throw stub in the linked builder (a trap backtrace: uni-module ->
   DIRECT/shape-6 -> vs-vector -> DIRECT/throw-2). This file compiles at all only when the builder's own frames stay
   off that stub."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest fn-valued-coll-ctors
  (testing "C's form"
    (is (= [[1] '([1 3] [2 4]) #{1 2} #{1 2}]
           (let [a (atom [])]
             (swap! a conj 1)
             [(deref a) (map vector [1 2] [3 4]) (reduce conj #{} [1 2]) (apply hash-set [1 2])]))))
  (testing "each piece alone"
    (is (= [1 2] (let [a (atom [1])] (swap! a conj 2) (deref a))))
    (is (= '([1 3] [2 4]) (map vector [1 2] [3 4])))
    (is (= #{1 2} (reduce conj #{} [1 2])))
    (is (= #{1 2} (apply hash-set [1 2])))
    (is (= [1 2 3] (apply vector [1 2 3])))))

(deftest closure-of-more-than-four-captures
  (testing "a closure's captures past four are packed through vs-vector; non-storable ones (fns, atoms) included"
    (is (= [2 0 "1" [1] 1 1 :k]
           (let [a inc b dec c str d vector e atom f identity g keyword]
             ((fn [] [(a 1) (b 1) (c 1) (d 1) (deref (e 1)) (f 1) (g "k")])))))
    (is (= 21 (let [a (atom 1) b (atom 2) c (atom 3) d (atom 4) e (atom 5) f (atom 6)]
                ((fn [] (+ @a @b @c @d @e @f))))))
    (is (= '(28 29) (map (let [a 1 b 2 c 3 d 4 e 5 f 6 g 7] (fn [x] (+ x a b c d e f g))) [0 1])))))

(deftest closure-of-nine-captures
  (testing "nine captures, the shape of the closure vs.wasm.backend/uni-module once bound (its sc mb env cx env0 pslots cxf ps irfn)"
    (is (= 45 (let [a 1 b 2 c 3 d 4 e 5 f 6 g 7 h 8 i 9]
                ((fn [] (+ a b c d e f g h i))))))
    (is (= [[1 2] nil "x" :k 5 6.5 \c [inc] #{9}]
           (let [a [1 2] b nil c "x" d :k e 5 f 6.5 g \c h [inc] i #{9}]
             (let [w (fn [] [a b c d e f g h i])] (assoc (w) 7 [(first h)])))))))

