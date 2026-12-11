;; vs-test-timeout: 180
;; gaps: TS-UN.1 TS-UN.6
(ns un-semantics-test
  "Unit N of docs/type-system/PLAN.md (docs/type-system/UN-one-number-system.md §2.1): THE SEMANTICS TABLE, one model,
   Clojure's on the JVM, in every namespace and every call shape. Every expected value is JVM Clojure 1.12.0's, run
   2026-12-11 12:05 PM ET with operands passed through an opaque identity so nothing folds. Each family is asked three
   ways: a direct call, a call through a fn value, and inside a typed loop (the fast path of §2.2), because a fast path
   must answer what the row answers.
   Red today, read from source (NOT VERIFIED by running): the overflow message — the kernel's checked rows raise
   \"integer overflow\" (program_runtime.vs nr_ovf, l_addsub mode 0) where JVM 1.12 says \"long overflow\"; and the
   byte functions (TS-UN.6), which do not exist yet. The other rows are pins: a user namespace answers them today, and
   they must hold when the compiler, the toolchain and the shims move onto this model."
  (:require [clojure.test :refer [deftest is testing]]))

(defn id [x] x)
(def ops {:+ + :- - :* * :inc inc :dec dec})
(defn via [k & xs] (apply (get ops k) xs))           ;; the fn-value shape
(defn msg [f] (try (f) :no-throw (catch ArithmeticException e (.getMessage e))))
(defn cls-msg [f] (try (f) :no-throw (catch Exception e [(.getName (class e)) (.getMessage e)])))
;; the typed-loop shape: acc starts as a long and the step overflows on the last trip
(defn add-loop [start k] (loop [i 0 acc start] (if (< i k) (recur (inc i) (+ acc 1)) acc)))
(defn mul-loop [k] (loop [i 0 acc 1] (if (< i k) (recur (inc i) (* acc 4294967296)) acc)))

(deftest checked-overflow-throws
  (testing "direct"
    (is (= "long overflow" (msg #(+ (id Long/MAX_VALUE) 1))))
    (is (= "long overflow" (msg #(- (id Long/MIN_VALUE) 1))))
    (is (= "long overflow" (msg #(* (id 4294967296) 4294967296))))
    (is (= "long overflow" (msg #(inc (id Long/MAX_VALUE)))))
    (is (= "long overflow" (msg #(dec (id Long/MIN_VALUE)))))
    (is (= "long overflow" (msg #(- (id Long/MIN_VALUE))))))
  (testing "through a fn value"
    (is (= "long overflow" (msg #(via :+ Long/MAX_VALUE 1))))
    (is (= "long overflow" (msg #(via :* 4294967296 4294967296))))
    (is (= "long overflow" (msg #(via :inc Long/MAX_VALUE)))))
  (testing "on the typed fast path"
    (is (= "long overflow" (msg #(add-loop (- Long/MAX_VALUE 2) 3))))
    (is (= (- Long/MAX_VALUE 1) (add-loop (- Long/MAX_VALUE 2) 1)))
    (is (= "long overflow" (msg #(mul-loop 2))))
    (is (= 4294967296 (mul-loop 1)))))

(deftest unchecked-wraps
  (is (= -9223372036854775808 (unchecked-add (id Long/MAX_VALUE) 1)))
  (is (= 0 (unchecked-multiply (id 4294967296) 4294967296)))
  (is (= 9223372036854775807 (unchecked-dec (id Long/MIN_VALUE))))
  (is (= -9223372036854775808 (unchecked-negate (id Long/MIN_VALUE)))))

(deftest promoting-answers-bigint
  (is (= "9223372036854775808N" (pr-str (+' (id Long/MAX_VALUE) 1))))
  (is (= "18446744073709551616N" (pr-str (*' (id 4294967296) 4294967296))))
  (is (= 3 (+' (id 1) 2))))

(deftest division-answers-ratio
  (is (= "1/3" (pr-str (/ (id 1) 3))))
  (is (= 2 (/ (id 4) 2)))
  (is (integer? (/ (id 4) 2)))
  (is (= "Divide by zero" (msg #(/ (id 1) 0))))
  (is (= "1N" (pr-str (+ (id 1/2) 1/2))))
  (is (= 0.5 (/ (id 1.0) 2))))

(deftest quot-rem-mod-truncate
  (is (= [-3 -1 1 3.0] [(quot (id 7) -2) (rem (id -7) 2) (mod (id -7) 2) (quot (id 7.5) 2)]))
  (is (= [-9223372036854775808 0 0]
         [(quot (id Long/MIN_VALUE) -1) (rem (id Long/MIN_VALUE) -1) (mod (id Long/MIN_VALUE) -1)]))
  (is (= "Divide by zero" (msg #(quot (id 1) 0))))
  (is (= "Divide by zero" (msg #(rem (id 1) 0)))))

(deftest bits-are-64-bit
  (is (= 1099511627776 (bit-shift-left (id 1) 40)))
  (is (= 1 (bit-shift-left (id 1) 64)))
  (is (= 2 (bit-shift-left (id 1) 65)))
  (is (= 9223372036854775807 (unsigned-bit-shift-right (id -1) 1)))
  (is (= -1 (bit-shift-right (id -1) 70)))
  (is (= 4294967295 (bit-and (id 4294967295) 4294967295)))
  (is (= -1 (bit-not (id 0))))
  (is (true? (bit-test (id 1) 64)))
  (is (= 1099511627777 (bit-set (id 1) 40)))
  (testing "in a loop, past 32 bits"
    (is (= 1099511627776 (loop [i 0 acc 1] (if (< i 40) (recur (inc i) (bit-shift-left acc 1)) acc))))))

(deftest bits-refuse-a-double
  (is (= ["java.lang.IllegalArgumentException" "bit operation not supported for: class java.lang.Double"]
         (cls-msg #(bit-or (id 1.0) 0)))))

(deftest equality-and-numeric-equality
  (is (false? (= (id 1) 1.0)))
  (is (true? (== (id 1) 1.0)))
  (is (true? (= (id 1) 1N)))
  (is (false? (= (id 1/2) 0.5)))
  (is (true? (== (id 1/2) 0.5)))
  (is (false? (= (id ##NaN) ##NaN)))
  (is (true? (= (id 0.0) -0.0))))

(deftest compare-across-categories
  (is (= 0 (compare (id 1) 1.0)))
  (is (= -1 (compare (id 1) 2.5))))

(deftest hash-is-clojures
  (is (= [1392991556 1072693248 1392991556 -2106506049 1651860712]
         [(hash (id 1)) (hash (id 1.0)) (hash (id 1N)) (hash (id Long/MAX_VALUE)) (hash (id -1))])))

(deftest casts-and-their-range
  (is (= [1 -1 0] [(long (id 1.9)) (long (id -1.9)) (long (id ##NaN))]))
  (is (= ["java.lang.IllegalArgumentException" "Value out of range for long: 1.0E19"] (cls-msg #(long (id 1e19)))))
  (is (= "integer overflow" (msg #(int (id 2147483648)))))
  (is (= 2 (int (id 2.5))))
  (is (= -2147483648 (unchecked-int (id 2147483648))))
  (is (= 9.007199254740992E15 (double (id 9007199254740993)))))

(deftest int-width-family
  (is (= 0 (unchecked-multiply-int (id 65536) 65536)))
  (is (= -2147483648 (unchecked-add-int (id 2147483647) 1))))

(deftest classes-and-max
  (is (false? (integer? (id 1.0))))
  (is (true? (float? (id 1.0))))
  (is (= 2.0 (max (id 1) 2.0)))
  (is (= 7 (max (id 7) 2.0)))
  (is (= -9223372036854775808 (abs (id Long/MIN_VALUE)))))

(deftest printing
  (is (= ["1.0" "5000000.0" "1.0E21" "1.0E-5" "0.1" "1/3" "9223372036854775807"]
         [(str (id 1.0)) (str (id 5000000.0)) (str (id 1e21)) (str (id 1.0E-5)) (str (id 0.1)) (pr-str (id 1/3))
          (str (id 9223372036854775807))]))
  (testing "a double computed in a loop prints as a double (the marked model printed 5000000)"
    (is (= "5000000.0" (str (loop [i 0 x 0.0] (if (< i 10000000) (recur (inc i) (+ x 0.5)) x)))))))

(deftest strings-count-chars
  (is (= 5 (count (id "héllo"))))
  (is (= "él" (subs (id "héllo") 1 3)))
  (is (= 2 (count (id "𝄞"))))
  (is (= \é (nth (id "héllo") 1)))
  (is (= 2 (clojure.string/index-of (id "héllo") "l"))))

(deftest byte-functions-read-bytes
  ;; TS-UN.6: the compiler's and the toolchain's byte reads, by name (§2.3); a user namespace's count stays in chars
  (is (= 6 (vs.core/byte-count (id "héllo"))))
  (is (= "é" (vs.core/byte-subs (id "héllo") 1 3)))
  (is (= "llo" (vs.core/byte-subs (id "héllo") 3)))
  (is (= 3 (vs.core/byte-index-of (id "héllo") "l")))
  (is (= 4 (vs.core/byte-last-index-of (id "héllo") "l")))
  (is (= 5 (count "héllo"))))
