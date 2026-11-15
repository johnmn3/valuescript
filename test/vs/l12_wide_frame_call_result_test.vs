(ns l12-wide-frame-call-result-test
  "L12 (post-swap-stmt) -- in a closure-less defn of EIGHT params, a let / loop / if-joined binding of a call of FOUR OR MORE
   arguments holds the call's value, not its slab offset read as a number.

   MEASURED 2026-10-14 (ET) on chain18's gen2 (<chain>/c18/gen2.wasm, c66ea817b):
     (defn n4 [a b c d e f g h] (let [x (vector a b c d)] x))   (n4 1 2 3 4 5 6 7 8)  ->  54672608
     the same with hash-map / list / merge-with / update-in / assoc of five -> a number; (str a b c d) -> 4
     (the length: the string's offset read as a number); `(let [x (vector a b c)] x)` (three arguments), the same bodies at
     seven params, at nine, and at eight with a closure are right.
   Producer: vs.jit-wasm/call-external (jit_wasm.vs) answered false past three arguments, while the host-call arm of
   w5-emit-call lowers a call of any width to an offset; an eight-param closure-less defn is framed wext / wxc (the uni frame
   takes seven at most), the one frame whose let-binding inference reads it. core.vs prog-h-state-commit-loop-w! is that shape
   (every statement swap! of a known fn with operands, vs/test-xfail/atoms/l07_c1_stmt_swap_known_fn_test.vs).
   Plan:, the post-swap-stmt record."
  (:require [clojure.test :refer [deftest testing is]]))

(defn- w-vector [a b c d e f g h] (let [x (vector a b c d)] x))
(defn- w-hash-map [a b c d e f g h] (let [x (hash-map a b c d)] x))
(defn- w-list [a b c d e f g h] (let [x (list a b c d)] x))
(defn- w-str [a b c d e f g h] (let [x (str a b c d)] x))
(defn- w-merge-with [a b c d e f g h] (let [x (merge-with + a b c d)] x))
(defn- w-assoc [a b c d e f g h] (let [x (assoc a b c d e)] x))
(defn- w-update-in [a b c d e f g h] (let [x (update-in a [:k] + 1 2)] x))
(defn- w-loop [a b c d e f g h] (loop [i 0 acc nil] (if (< i 1) (recur (inc i) (vector a b c d)) acc)))
(defn- w-if [a b c d e f g h] (if a (let [x (vector a b c d)] x) nil))
(defn- w-typed [a b c d e f g h] (let [x (vector a b c d)] [(vector? x) (number? x)]))

(defn- three-args [a b c d e f g h] (let [x (vector a b c)] x))
(defn- seven-params [a b c d e f g] (let [x (vector a b c d)] x))
(defn- nine-params [a b c d e f g h i] (let [x (vector a b c d)] x))
(defn- eight-with-closure [a b c d e f g h] (let [x (vector a b c d) k (fn [] h)] [x (k)]))

(deftest eight-param-let-bound-call-of-four-or-more-arguments
  (testing "the let-bound result is the value (a collection / string), not an offset"
    (is (= [1 2 3 4] (w-vector 1 2 3 4 5 6 7 8)))
    (is (= {1 2, 3 4} (w-hash-map 1 2 3 4 5 6 7 8)))
    (is (= '(1 2 3 4) (w-list 1 2 3 4 5 6 7 8)))
    (is (= "abcd" (w-str "a" "b" "c" "d" 5 6 7 8)))
    (is (= {:k 10} (w-merge-with {:k 1} {:k 2} {:k 3} {:k 4} 5 6 7 8)))
    (is (= {1 2, 3 4} (w-assoc {} 1 2 3 4 6 7 8)))
    (is (= {:k 4} (w-update-in {:k 1} 2 3 4 5 6 7 8)))))

(deftest eight-param-loop-and-if-joined-bindings
  (testing "a loop accumulator and an if-joined let binding keep the value"
    (is (= [1 2 3 4] (w-loop 1 2 3 4 5 6 7 8)))
    (is (= [1 2 3 4] (w-if 1 2 3 4 5 6 7 8)))
    (is (= [true false] (w-typed 1 2 3 4 5 6 7 8)) "(vector? x) true, (number? x) false")))

(deftest the-controls-answer-on-every-builder
  (testing "three arguments, seven params, nine params, eight with a closure"
    (is (= [1 2 3] (three-args 1 2 3 4 5 6 7 8)))
    (is (= [1 2 3 4] (seven-params 1 2 3 4 5 6 7)))
    (is (= [1 2 3 4] (nine-params 1 2 3 4 5 6 7 8 9)))
    (is (= [[1 2 3 4] 8] (eight-with-closure 1 2 3 4 5 6 7 8)))))
