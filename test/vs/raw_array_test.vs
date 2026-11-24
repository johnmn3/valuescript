(ns raw-array-test
    "THE RAW ARRAY (program_runtime.vs; jit_wasm.vs THE RAW ARRAY IN THE EMITTER): a short / int / long array holds i64
   elements and a float / double array f64 ones, with no box behind a slot. Every expected answer here is JVM Clojure
   1.12.0's (the file runs there unchanged: 0 failures, 2026-11-24). The rows are the readers and writers a program
   reaches an array through — the constructors, aget / aset in value and in statement position, count / alength, nth,
   seq and its views, vec / into / reduce, aclone, amap / areduce — and the three inline arms: THE STORE STATEMENT, THE
   RAW READ and THE DOUBLE DOOR."
    (:require [clojure.test :refer [deftest is testing]]))

(defn- sum-ints [a]
       (loop [i 0 s 0] (if (< i (alength a)) (recur (inc i) (+ s (aget a i))) s)))

(defn- fill-squares! [a]
       (dotimes [i (alength a)] (aset a i (* i i)))
       a)

(defn- fill-halves! [a]
       (dotimes [i (alength a)] (aset a i (* 0.5 i)))
       a)

(deftest constructors-and-reads
         (testing "a size: the kind's zero"
                  (is (= [0 0 0] (vec (int-array 3))))
                  (is (= [0 0 0] (vec (long-array 3))))
                  (is (= [0 0] (vec (short-array 2))))
                  (is (= [0.0 0.0] (vec (double-array 2))))
                  (is (= [0.0 0.0] (vec (float-array 2)))))
         (testing "a seq: each item cast"
                  (is (= [1 2 3] (vec (int-array [1 2 3]))))
                  (is (= [1 2 3] (vec (long-array [1 2 3]))))
                  (is (= [1.0 2.0 3.5] (vec (double-array [1 2 3.5]))))
                  (is (= [7 8] (vec (short-array [7 8])))))
         (testing "a size and an init"
                  (is (= [9 9 9] (vec (int-array 3 9))))
                  (is (= [1.5 1.5] (vec (double-array 2 1.5))))
                  (is (= [4 5 0] (vec (long-array 3 [4 5])))))
         (testing "aget answers the element's own class"
                  (is (= 2 (aget (int-array [1 2 3]) 1)))
                  (is (= 2.5 (aget (double-array [1.5 2.5]) 1)))
                  (is (instance? Double (aget (double-array [1 2]) 0)))
                  (is (instance? Long (aget (long-array [1 2]) 0)))
                  (is (= "class java.lang.Double" (str (class (aget (double-array 1) 0)))))
                  (is (= 1.0 (aget (double-array [1]) 0)))
                  (is (not (= 1 (aget (double-array [1]) 0))))))

(deftest counts-and-seqs
         (let [a (int-array [5 6 7 8])]
              (is (= 4 (alength a)))
              (is (= 4 (count a)))
              (is (= 7 (nth a 2)))
              (is (= 5 (first a)))
              (is (= [6 7 8] (vec (rest a))))
              (is (= [7 8] (vec (drop 2 a))))
              (is (= 26 (reduce + a)))
              (is (= [6 7 8 9] (mapv inc a)))
              (is (= [5 6 7 8] (into [] a)))
              (is (= '(5 6 7 8) (seq a)))
              (is (nil? (seq (int-array 0))))
              (is (= 0 (count (double-array 0)))))
         (let [d (double-array [0.5 1.5 2.5])]
              (is (= 4.5 (reduce + d)))
              (is (= [1.5 2.5] (vec (next d))))
              (is (= 2.5 (last d)))))

(deftest a-seq-reads-the-array-as-it-is
         (let [a (int-array [1 2 3])
               s (seq a)]
              (aset a 0 9)
              (is (= 9 (first s)))
              (is (= [9 2 3] (vec s))))
         (let [d (double-array [1.0 2.0])
               r (rest d)]
              (aset d 1 7.5)
              (is (= 7.5 (first r)))))

(deftest stores
         (testing "aset answers the value and writes the slot"
                  (let [a (int-array 3)]
                       (is (= 5 (aset a 1 5)))
                       (is (= [0 5 0] (vec a))))
                  (let [d (double-array 2)]
                       (is (= 2.25 (aset d 0 2.25)))
                       (is (= [2.25 0.0] (vec d)))))
         (testing "a store a reader took a value before does not change that value"
                  (let [a (long-array [10 20])
                        x (aget a 0)]
                       (aset a 0 99)
                       (is (= 10 x))
                       (is (= 99 (aget a 0)))))
         (testing "statements in a loop"
                  (is (= [0 1 4 9 16] (vec (fill-squares! (int-array 5)))))
                  (is (= [0 1 4 9 16] (vec (fill-squares! (long-array 5)))))
                  (is (= [0.0 0.5 1.0 1.5] (vec (fill-halves! (double-array 4)))))
                  (is (= 30 (sum-ints (fill-squares! (int-array 5))))))
         (testing "a long past 2^53 and at the long's ends"
                  (let [a (long-array 3)]
                       (aset a 0 9007199254740993)
                       (aset a 1 Long/MAX_VALUE)
                       (aset a 2 Long/MIN_VALUE)
                       (is (= 9007199254740993 (aget a 0)))
                       (is (= Long/MAX_VALUE (aget a 1)))
                       (is (= Long/MIN_VALUE (aget a 2)))
                       (is (= [9007199254740993 9223372036854775807 -9223372036854775808] (vec a)))))
         (testing "a double's edges"
                  (let [d (double-array 4)]
                       (aset d 0 ##Inf)
                       (aset d 1 ##-Inf)
                       (aset d 2 -0.0)
                       (aset d 3 ##NaN)
                       (is (= ##Inf (aget d 0)))
                       (is (= ##-Inf (aget d 1)))
                       (is (= "-0.0" (str (aget d 2))))
                       (is (Double/isNaN (aget d 3)))))
         (testing "a float element is the binary32 nearest"
                  (let [f (float-array [0.1])]
                       (is (= "0.10000000149011612" (str (double (aget f 0))))))))

(deftest bounds
         (is (thrown? ArrayIndexOutOfBoundsException (aget (int-array 2) 2)))
         (is (thrown? ArrayIndexOutOfBoundsException (aget (double-array 2) -1)))
         (is (thrown? ArrayIndexOutOfBoundsException (aset (long-array 2) 5 1)))
         (is (thrown? ArrayIndexOutOfBoundsException (let [d (double-array 2)] (dotimes [i 3] (aset d i 1.0)) d))))

(deftest identity-and-copies
         (let [a (int-array [1 2])
               b (aclone a)]
              (is (= a a))
              (is (not (= a b)))
              (is (= [1 2] (vec b)))
              (aset b 0 7)
              (is (= [1 2] (vec a)))
              (is (= [7 2] (vec b))))
         (let [d (double-array [1.5 2.5])
               e (aclone d)]
              (aset e 1 0.0)
              (is (= [1.5 2.5] (vec d)))
              (is (= [1.5 0.0] (vec e)))))

(deftest amap-and-areduce
         (let [a (int-array [1 2 3 4])]
              (is (= 10 (areduce a i s 0 (+ s (aget a i)))))
              (is (= [2 4 6 8] (vec (amap a i _r (* 2 (aget a i)))))))
         (let [d (double-array [1.0 2.0 3.0])]
              (is (= 6.0 (areduce d i s 0.0 (+ s (aget d i)))))
              (is (= [1.0 4.0 9.0] (vec (amap d i _r (* (aget d i) (aget d i))))))))

(defn- counts! [n]
       (let [c (int-array 4)]
            (dotimes [i n]
                     (let [k (bit-and i 3)]
                          (aset c k (+ (aget c k) 1))))
            c))

(defn- bits [n]
       (let [w (int-array 8)]
            (dotimes [i 8] (aset w i (bit-xor (bit-shift-left i 20) n)))
            (loop [i 0 x 0]
                  (if (< i 8)
                      (recur (inc i) (bit-xor x (unsigned-bit-shift-right (aget w i) 3)))
                      x))))

(deftest numbers-in-and-out
         (is (= [25 25 25 25] (vec (counts! 100))))
         (is (= [3 3 2 2] (vec (counts! 10))))
         (is (= 0 (bits 0)))
         (is (= 0 (bits 12345)))
         (is (= 131072 (bit-xor (unsigned-bit-shift-right (bit-shift-left 1 20) 3) 0))))

(defn- matgen [n]
       (let [a (make-array Object n)
             tmp (/ 1.0 n n)]
            (dotimes [i n]
                     (let [row (double-array n)]
                          (dotimes [j n]
                                   (aset row j (* tmp (- i j) (+ i j))))
                          (aset a i row)))
            a))

(defn- matmul [a b n]
       (let [c (make-array Object n)]
            (dotimes [i n]
                     (aset c i (double-array n)))
            (dotimes [i n]
                     (dotimes [k n]
                              (let [t (aget (aget a i) k)
                                    ci (aget c i)
                                    bk (aget b k)]
                                   (dotimes [j n]
                                            (aset ci j (+ (aget ci j) (* t (aget bk j))))))))
            c))

(deftest the-double-door
         (testing "a product accumulated into a double array through arrays read out of an Object array"
                  (let [n 6
                        a (matgen n)
                        b (matgen n)
                        c (matmul a b n)]
                       (is (= "-0.3665123456790123" (str (aget (aget c 3) 3))))
                       (is (= "0.3055555555555555" (str (aget (aget c 5) 0))))
                       (is (= [0.0 -0.027777777777777776 -0.1111111111111111 -0.25 -0.4444444444444444 -0.6944444444444444]
                              (vec (aget a 0))))))
         (testing "the door's other side: a leaf that is no Double takes the checked row"
                  (let [d (double-array [1.0 2.0])
                        k 3]
                       (dotimes [i 2] (aset d i (+ (aget d i) k)))
                       (is (= [4.0 5.0] (vec d))))
                  (let [d (double-array [1.0 2.0])
                        x 0.5]
                       (dotimes [i 2] (aset d i (* x (aget d i))))
                       (is (= [0.5 1.0] (vec d))))
                  (let [l (long-array [1 2])
                        d (double-array [10.0 20.0])]
                       (dotimes [i 2] (aset d i (- (aget d i) (aget l i))))
                       (is (= [9.0 18.0] (vec d)))))
         (testing "a Double the rung computes, stored as a statement"
                  (let [d (double-array 3)]
                       (dotimes [i 3] (aset d i (* 1.5 i)))
                       (is (= [0.0 1.5 3.0] (vec d)))
                       (is (instance? Double (aget d 1))))))

(deftest arrays-of-arrays
         (let [m (into-array (map (fn [i] (double-array 3 (double i))) (range 3)))]
              (is (= 3 (alength m)))
              (is (= [2.0 2.0 2.0] (vec (aget m 2))))
              (aset (aget m 1) 2 9.5)
              (is (= [1.0 1.0 9.5] (vec (aget m 1))))
              (is (= 9.5 (aget m 1 2)))))
