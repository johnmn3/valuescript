;; vs-test-timeout: 300
;; gaps: TS-UN.4 TS-UN.5 TS-UN.8
(ns un-alloc-test
  "Unit N of docs/type-system/PLAN.md (§3a: \"a number is a machine word wherever its type is known, and a block only
   where it is stored\"; docs/type-system/UN-one-number-system.md §2.2): the allocation pins.
   - TS-UN.4: typed checked arithmetic in a loop allocates no block — values past 65,536 and past 2^32, so a box would
     show (P3-immediates B3); + * quot rem bit ops = on longs, and the double ops. An untyped operand read from a
     vector is unboxed at its read and the arithmetic over it allocates nothing more (the guarded unbox, §2.2).
   - TS-UN.5: across a typed call and in a return, nothing is boxed (B1, B8) — needs unit 2's typed entries
     (U2 §2.2 (c)); red until unit 2.
   - TS-UN.8, the negative cases: overflow still throws on the fast path, and a number stored into a vector or an
     atom (B9, where a block is legitimately built) still answers Clojure's =.
   The pin is growth, not an absolute: vs.memstat's lap (classes 0–14 by blocks, class 15 by its census) around n and
   around 10n iterations, as test/vs/native_reduce_test.vs laps; a loop that boxes grows by about 32 B a trip, one
   that does not grows by nothing. The callees are defns, so each loop is a def root (THE INLINER's rule, noted in
   test/vs/destructured_view_alloc_test.vs).
   Red today: the untyped row (B3/B4: a call of the num-add row per element, P3 §1); the division and cast rows call
   their rows (§1.2's list); TS-UN.5 boxes at the call and the return."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- alloc-bytes [f]
  (f)
  (m/lap!)
  (f)
  (first (m/lap-bytes (m/lap!))))
(defn- grows? [g n]                                      ;; does g's allocation grow with its trip count?
  (> (- (alloc-bytes #(g (* 10 n))) (alloc-bytes #(g n))) 256))

(def n 20000)

(defn add-past-i32 [k] (loop [i 0 acc 4294967296] (if (< i k) (recur (inc i) (+ acc i)) acc)))
(defn mul-mask [k] (loop [i 0 acc 1] (if (< i k) (recur (inc i) (bit-and (* acc 1000003) 4294967295)) acc)))
(defn quot-rem [k] (loop [i 1 acc 0] (if (< i k) (recur (inc i) (+ acc (quot 9000000000000 i) (rem i 7))) acc)))
(defn bits64 [k] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (bit-xor acc (bit-shift-left i 40))) acc)))
(defn eq-count [k] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (if (= (+ i 4294967296) 4294967300) (inc acc) acc)) acc)))
(defn dbl-ops [k] (loop [i 0 x 1.5] (if (< i k) (recur (inc i) (+ (/ x 1.0000001) (double i))) x)))
(defn to-long [k] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (+ acc (long (* i 0.75)))) acc)))
(defn boxed-sum [k v] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))

(defn step [a b] (+ (* a 3) b))                          ;; typed entry long,long>long (unit 2)
(defn call-loop [k] (loop [i 0 acc 4294967296] (if (< i k) (recur (inc i) (step acc i)) (bit-and acc 65535))))
(defn ret-big [i] (+ i 4294967296))                      ;; a return past i32
(defn ret-loop [k] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (bit-xor acc (ret-big i))) acc)))

(def big-v (vec (map #(+ % 4294967296) (range 1000))))

(deftest typed-checked-arithmetic-in-a-loop-allocates-nothing
  (is (= (+ 4294967296 (quot (* n (dec n)) 2)) (add-past-i32 n)))
  (is (not (grows? add-past-i32 n)) "+ past 2^32")
  (is (not (grows? mul-mask n)) "* under a mask")
  (is (not (grows? quot-rem n)) "quot / rem")
  (is (not (grows? bits64 n)) "64-bit shifts")
  (is (not (grows? eq-count n)) "= of longs past 2^32")
  (is (= 1 (eq-count 10))))

(deftest double-ops-and-casts-allocate-nothing
  (is (not (grows? dbl-ops n)) "/ of doubles, double of a long")
  (is (not (grows? to-long n)) "long of a double"))

(deftest untyped-operands-allocate-nothing-past-the-read
  (is (= (+ (* 1000 4294967296) 499500) (boxed-sum 1000 big-v)))
  (is (not (grows? #(boxed-sum % big-v) n)) "the guarded unbox: the element's block is read, not copied"))

(deftest a-typed-call-and-return-allocate-nothing
  ;; TS-UN.5: unit 2's typed entries (U2 §2.2 (c)); P3 B1 / B8
  (is (not (grows? call-loop n)) "a typed call of step past i32")
  (is (not (grows? ret-loop n)) "a return past i32"))

(deftest overflow-still-throws-on-the-fast-path
  (is (thrown-with-msg? ArithmeticException #"long overflow"
        (loop [i 0 acc (- Long/MAX_VALUE 5)] (if (< i 10) (recur (inc i) (+ acc 1)) acc))))
  (is (thrown-with-msg? ArithmeticException #"long overflow"
        (loop [i 0 acc 3037000500] (if (< i 2) (recur (inc i) (* acc acc)) acc))))
  (is (thrown? ArithmeticException (loop [i 3 acc 0] (if (> i -1) (recur (dec i) (+ acc (quot 10 i))) acc))))
  (is (= 9223372036854775807 (loop [i 0 acc (- Long/MAX_VALUE 5)] (if (< i 5) (recur (inc i) (+ acc 1)) acc)))))

(deftest a-stored-number-answers-clojures-equality
  ;; B9: the block is built at the store, and = reads it as Clojure does
  (let [x (loop [i 0 acc 4294967290] (if (< i 6) (recur (inc i) (inc acc)) acc))
        d (loop [i 0 y 0.0] (if (< i 2) (recur (inc i) (+ y 0.5)) y))
        a (atom nil)]
    (reset! a x)
    (is (= 4294967296 @a))
    (is (= [4294967296] [x]))
    (is (= {:k 4294967296} {:k x}))
    (is (false? (= [1] [d])) "a stored Double is not a Long")
    (is (true? (== 1 (first [d]))))
    (is (= 1.0 (first [d])))
    (is (= "[4294967296 1.0]" (pr-str [x d])))))
