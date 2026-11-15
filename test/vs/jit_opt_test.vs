(ns jit-opt-test
  "Tests for JIT loop codegen optimizations.
   Covers loop/recur, dotimes, nested loops, let-in-loop,
   when-in-loop, and cross-referencing recur bindings.

   Run: node bin/valuescript.js test/vs/jit_opt_test.vs"
  (:require [clojure.test :refer [deftest is testing]]))

;; ============================================================================
;; loop/recur correctness
;; ============================================================================

(deftest loop-0-bindings
  (testing "loop with 0 bindings (bare recur/break)"
    (let [a (make-array 1)]
      (aset a 0 0)
      (loop []
        (when (< (aget a 0) 5)
          (aset a 0 (inc (aget a 0)))
          (recur)))
      (is (= 5 (aget a 0)) "mutable counter via recur"))))

(deftest loop-1-binding
  (testing "simple counter"
    (is (= 10 (loop [i 0] (if (< i 10) (recur (inc i)) i))))
    (is (= 0  (loop [i 0] (if (< i 0)  (recur (inc i)) i)))
        "zero iterations")))

(deftest loop-2-bindings-sum
  (testing "sum accumulator"
    (is (= 10 (loop [i 0 sum 0]
                (if (< i 5)
                  (recur (inc i) (+ sum i))
                  sum)))
        "0+1+2+3+4=10")
    (is (= 0 (loop [i 0 sum 0]
               (if (< i 0)
                 (recur (inc i) (+ sum i))
                 sum)))
        "zero iterations")))

(deftest loop-3-bindings-cross-ref
  (testing "cross-referencing recur captures all old values before update"
    ;; (recur b a (inc i)) — swaps a and b each iteration
    ;; a=0,b=1 → a=1,b=0 → a=0,b=1 → ...
    (is (= 0 (loop [a 0 b 1 i 0] (if (< i 0) (recur b a (inc i)) a))))
    (is (= 1 (loop [a 0 b 1 i 0] (if (< i 1) (recur b a (inc i)) a))))
    (is (= 0 (loop [a 0 b 1 i 0] (if (< i 2) (recur b a (inc i)) a))))
    (is (= 1 (loop [a 0 b 1 i 0] (if (< i 3) (recur b a (inc i)) a))))))

(deftest loop-fibonacci
  (testing "fibonacci via loop/recur"
    (let [fib (fn [n]
                (loop [a 0 b 1 i 0]
                  (if (< i n)
                    (recur b (+ a b) (inc i))
                    a)))]
      (is (= 0  (fib 0)))
      (is (= 1  (fib 1)))
      (is (= 1  (fib 2)))
      (is (= 5  (fib 5)))
      (is (= 55 (fib 10))))))

(deftest nested-loops
  (testing "inner recur targets inner loop"
    ;; Sum of i*j for i,j in 0..n
    (let [sum-products (fn [n]
                         (loop [i 0 total 0]
                           (if (< i n)
                             (let [inner (loop [j 0 s 0]
                                           (if (< j n)
                                             (recur (inc j) (+ s (* i j)))
                                             s))]
                               (recur (inc i) (+ total inner)))
                             total)))]
      ;; 0*0+0*1+0*2 + 1*0+1*1+1*2 + 2*0+2*1+2*2 = 0+0+0 + 0+1+2 + 0+2+4 = 9
      (is (= 9  (sum-products 3)))
      (is (= 0  (sum-products 0)))
      (is (= 0  (sum-products 1))))))

(deftest sequential-loops
  (testing "two sequential loops produce independent results"
    (let [a (loop [i 0] (if (< i 3) (recur (inc i)) i))
          b (loop [j 0] (if (< j 5) (recur (inc j)) j))]
      (is (= 8 (+ a b))))))

;; ============================================================================
;; dotimes correctness
;; ============================================================================

(deftest dotimes-basic
  (testing "simple array mutation"
    (let [a (make-array 5)]
      (dotimes [i 5]
        (aset a i (* i i)))
      (is (= 0  (aget a 0)))
      (is (= 1  (aget a 1)))
      (is (= 4  (aget a 2)))
      (is (= 9  (aget a 3)))
      (is (= 16 (aget a 4))))))

(deftest dotimes-nested
  (testing "nested dotimes"
    (let [a (make-array 5)]
      (dotimes [i 5]
        (aset a i 0)
        (dotimes [j 5]
          (aset a i (+ (aget a i) j))))
      ;; Each a[i] = 0+1+2+3+4 = 10
      (is (= 10 (aget a 0)))
      (is (= 10 (aget a 4))))))

(deftest dotimes-zero
  (testing "dotimes with 0 iterations"
    (let [x (make-array 1)]
      (aset x 0 42)
      (dotimes [i 0]
        (aset x 0 0))
      (is (= 42 (aget x 0)) "body should not execute"))))

(deftest dotimes-side-effects
  (testing "dotimes with multiple body forms"
    (let [a (make-array 3)
          b (make-array 3)]
      (dotimes [i 3]
        (aset a i (* i 10))
        (aset b i (* i 100)))
      (is (= 0   (aget a 0)))
      (is (= 10  (aget a 1)))
      (is (= 20  (aget a 2)))
      (is (= 0   (aget b 0)))
      (is (= 100 (aget b 1)))
      (is (= 200 (aget b 2))))))

;; ============================================================================
;; let inside loop
;; ============================================================================

(deftest let-in-loop-body
  (testing "let bindings inside loop/recur"
    (is (= 14 (loop [i 0 sum 0]
                (if (< i 4)
                  (let [sq (* i i)]
                    (recur (inc i) (+ sum sq)))
                  sum)))
        "0+1+4+9=14")))

(deftest let-in-dotimes
  (testing "let with array access inside dotimes"
    (let [src (make-array 3)
          dst (make-array 3)]
      (aset src 0 1) (aset src 1 2) (aset src 2 3)
      (dotimes [i 3]
        (let [v (aget src i)
              doubled (* v 2)]
          (aset dst i doubled)))
      (is (= 2 (aget dst 0)))
      (is (= 4 (aget dst 1)))
      (is (= 6 (aget dst 2))))))

(deftest nested-let-in-loop
  (testing "multiple nested lets in loop body"
    (let [result (loop [i 0 sum 0]
                   (if (< i 5)
                     (let [a (* i 2)
                           b (+ a 1)]
                       (let [c (* a b)]
                         (recur (inc i) (+ sum c))))
                     sum))]
      ;; i=0: a=0,b=1,c=0; i=1: a=2,b=3,c=6; i=2: a=4,b=5,c=20
      ;; i=3: a=6,b=7,c=42; i=4: a=8,b=9,c=72; sum=0+6+20+42+72=140
      (is (= 140 result)))))

;; ============================================================================
;; when inside loop
;; ============================================================================

(deftest when-in-loop
  (testing "when with multiple body forms"
    (let [a (make-array 3)]
      (loop [i 0]
        (when (< i 3)
          (aset a i (* i 10))
          (recur (inc i))))
      (is (= 0  (aget a 0)))
      (is (= 10 (aget a 1)))
      (is (= 20 (aget a 2))))))

(deftest when-false-returns-nil
  (testing "when returns nil when condition is false"
    (is (nil? (loop [i 0]
                (when (< i 0)
                  (recur (inc i))))))))

;; ============================================================================
;; bitwise operations in loops (nqueen-like pattern)
;; ============================================================================

(deftest bitwise-in-loop
  (testing "bitwise ops in a counting loop"
    ;; Count bits set in numbers 0..15
    (let [popcount (fn [x]
                     (loop [n x cnt 0]
                       (if (zero? n) cnt
                         (recur (unsigned-bit-shift-right n 1)
                                (+ cnt (bit-and n 1))))))]
      (is (= 0 (popcount 0)))
      (is (= 1 (popcount 1)))
      (is (= 2 (popcount 3)))
      (is (= 4 (popcount 15)))
      (is (= 8 (popcount 255))))))

(deftest nqueen-small
  (testing "n-queens via bitwise backtracking (n=8 → 92 solutions)"
    (let [nq-solve (fn [n]
                     (let [a (make-array n)
                           l (make-array n)
                           c (make-array n)
                           r (make-array n)
                           y0 (dec (bit-shift-left 1 n))]
                       (dotimes [k n]
                         (aset a k -1) (aset l k 0) (aset c k 0) (aset r k 0))
                       (loop [k 0 m 0]
                         (if (< k 0) m
                           (let [y (bit-and (bit-or (bit-or (aget l k) (aget c k)) (aget r k)) y0)]
                             (if (not (zero? (unsigned-bit-shift-right (bit-xor y y0) (inc (aget a k)))))
                               (let [i (loop [i (inc (aget a k))]
                                         (if (>= i n) i
                                           (if (zero? (bit-and y (bit-shift-left 1 i))) i
                                             (recur (inc i)))))]
                                 (if (< k (dec n))
                                   (let [z (bit-shift-left 1 i) k1 (inc k)]
                                     (aset a k i)
                                     (aset l k1 (bit-shift-left (bit-or (aget l k) z) 1))
                                     (aset c k1 (bit-or (aget c k) z))
                                     (aset r k1 (unsigned-bit-shift-right (bit-or (aget r k) z) 1))
                                     (recur k1 m))
                                   (recur (dec k) (inc m))))
                               (do (aset a k -1)
                                   (recur (dec k) m))))))))]
      (is (= 2  (nq-solve 4)))
      (is (= 10 (nq-solve 5)))
      (is (= 92 (nq-solve 8))))))

;; ============================================================================
;; matmul-like pattern (triple-nested dotimes with float arrays)
;; ============================================================================

(deftest matmul-small
  (testing "3x3 matrix multiply"
    (let [n 3
          ;; identity matrix
          a (make-array n)
          b (make-array n)
          c (make-array n)]
      (dotimes [i n]
        (aset a i (double-array n))
        (aset b i (double-array n))
        (aset c i (double-array n)))
      ;; a = [[1,0,0],[0,1,0],[0,0,1]], b = [[1,2,3],[4,5,6],[7,8,9]]
      (aset (aget a 0) 0 1.0) (aset (aget a 1) 1 1.0) (aset (aget a 2) 2 1.0)
      (aset (aget b 0) 0 1.0) (aset (aget b 0) 1 2.0) (aset (aget b 0) 2 3.0)
      (aset (aget b 1) 0 4.0) (aset (aget b 1) 1 5.0) (aset (aget b 1) 2 6.0)
      (aset (aget b 2) 0 7.0) (aset (aget b 2) 1 8.0) (aset (aget b 2) 2 9.0)
      ;; c = a * b (identity times b = b)
      (dotimes [i n]
        (dotimes [k n]
          (let [t (aget (aget a i) k)
                ci (aget c i)
                bk (aget b k)]
            (dotimes [j n]
              (aset ci j (+ (aget ci j) (* t (aget bk j))))))))
      (is (= 1.0 (aget (aget c 0) 0)))
      (is (= 5.0 (aget (aget c 1) 1)))
      (is (= 9.0 (aget (aget c 2) 2)))
      (is (= 6.0 (aget (aget c 1) 2))))))

;; ============================================================================
;; bedcov-like pattern (stack-based loop with push/pop)
;; ============================================================================

(deftest stack-loop
  (testing "loop with array-as-stack (push/pop)"
    ;; DFS traversal of a complete binary tree with nodes 0..6
    ;; Children of node n: left=2n+1, right=2n+2
    ;; Pre-order: 0,1,3,4,2,5,6
    (let [result (make-array 0)
          stack (make-array 0)]
      (.push stack 0)  ;; root
      (loop []
        (when (> (alength stack) 0)
          (let [node (.pop stack)]
            (.push result node)
            (let [right (+ (* 2 node) 2)
                  left  (+ (* 2 node) 1)]
              ;; Push right first so left is popped first
              (when (< right 7) (.push stack right))
              (when (< left 7)  (.push stack left))))
          (recur)))
      (is (= 7 (alength result)) "should visit 7 nodes")
      (is (= 0 (aget result 0)))
      (is (= 1 (aget result 1)))
      (is (= 3 (aget result 2)))
      (is (= 4 (aget result 3)))
      (is (= 2 (aget result 4)))
      (is (= 5 (aget result 5)))
      (is (= 6 (aget result 6))))))

;; ============================================================================
;; plb2 benchmark correctness (small sizes)
;; ============================================================================

(deftest plb2-nqueen-correctness
  (testing "nqueen benchmark produces correct output"
    ;; Just call the actual benchmark at small size
    (is (= 92 (let [n 8
                     a (make-array n) l (make-array n) c (make-array n) r (make-array n)
                     y0 (dec (bit-shift-left 1 n))]
                (dotimes [k n] (aset a k -1) (aset l k 0) (aset c k 0) (aset r k 0))
                (loop [k 0 m 0]
                  (if (< k 0) m
                    (let [y (bit-and (bit-or (bit-or (aget l k) (aget c k)) (aget r k)) y0)]
                      (if (not (zero? (unsigned-bit-shift-right (bit-xor y y0) (inc (aget a k)))))
                        (let [i (loop [i (inc (aget a k))]
                                  (if (>= i n) i
                                    (if (zero? (bit-and y (bit-shift-left 1 i))) i
                                      (recur (inc i)))))]
                          (if (< k (dec n))
                            (let [z (bit-shift-left 1 i) k1 (inc k)]
                              (aset a k i)
                              (aset l k1 (bit-shift-left (bit-or (aget l k) z) 1))
                              (aset c k1 (bit-or (aget c k) z))
                              (aset r k1 (unsigned-bit-shift-right (bit-or (aget r k) z) 1))
                              (recur k1 m))
                            (recur (dec k) (inc m))))
                        (do (aset a k -1) (recur (dec k) m)))))))))))

;; ============================================================================
;; Report
;; ============================================================================

(let [r (deref *test-results*)]
  (println (str "\njit-opt-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed"))
  (when (pos? (aget r ":fail"))
    (js/process.exit 1)))
