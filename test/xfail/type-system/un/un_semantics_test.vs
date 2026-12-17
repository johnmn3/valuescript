;; vs-test-timeout: 180
;; gaps: TS-UN.1 TS-UN.6
(ns un-semantics-test
  "Unit N of docs/type-system/PLAN.md (docs/type-system/UN-one-number-system.md §2.1): THE SEMANTICS TABLE, one model
   in every namespace and every call shape, in John's order (2026-12-11): wasm's instruction where the operation is
   one, then JVM Clojure 1.12's answer, then ClojureScript's. The JVM column was run 2026-12-11 12:05 PM and 12:50 PM ET
   with operands passed through an opaque identity so nothing folds; where VS's answer differs from it the row says so
   and names the difference (D1-D5 and D7 of §2.1; D7 is hash, eve's and not Murmur3).
   The overflow mode (§2.4a; John 2026-12-11, a compile option): this file runs twice, `bin/vs test <file>` and
   `bin/vs test --long-overflow throw <file>`. The rows the mode changes (D1: + - * inc dec and unary - on longs) read
   (vs.core/long-overflow-mode) and pin that mode's answer; every other row has one answer in both runs.
   Red today, read from source (NOT VERIFIED by running): the + - * inc dec rows (the compiler emits the checked
   sequence and throws, jit_wasm.vs w5-emit-long-checked; the kernel's rows raise \"integer overflow\", program_runtime.vs
   l_addsub mode 0); the casts of D3-D5 (they throw today, as the JVM does); the checked functions' message on the kernel
   path; long-overflow-mode (it does not exist, and the try does not save the file: MEASURED 2026-12-11 on pair
   53e611a8919c290b, the same `mode` form in un_doors_test.vs answers WALLED(run: … vs.core/long-overflow-mode), an
   unresolved callee the run refuses before any row); and the byte functions (TS-UN.6). The
   Clojure-layer rows are pins: a user namespace answers them today."
  (:require [clojure.test :refer [deftest is testing]]))

(defn id [x] x)
(defn nan? [x] (not (== x x)))
(defn mode [] (try (vs.core/long-overflow-mode) (catch Exception _ :wrap)))
(def ops {:+ + :- - :* * :inc inc :dec dec})
(defn via [k & xs] (apply (get ops k) xs))           ;; the fn-value shape
(defn msg [f] (try (f) (catch ArithmeticException e (.getMessage e))))
(defn cls-msg [f] (try (f) (catch Exception e [(.getName (class e)) (.getMessage e)])))
;; D1's two answers: the wrapped long (wasm's instruction) under :wrap, the JVM's throw under :throw
(defn d1 [wrapped] (if (= :throw (mode)) "long overflow" wrapped))
(def MIN -9223372036854775808)
(def MAX 9223372036854775807)
;; the typed-loop shape: acc starts as a long and the step overflows on the last trip
(defn add-loop [start k] (loop [i 0 acc start] (if (< i k) (recur (inc i) (+ acc 1)) acc)))
(defn mul-loop [k] (loop [i 0 acc 1] (if (< i k) (recur (inc i) (* acc 4294967296)) acc)))

;; ── layer 1: wasm's instruction ─────────────────────────────────────────────────────────────────────────────────────

(deftest long-arithmetic-by-mode
  ;; D1. JVM 1.12: every row throws ArithmeticException "long overflow"
  (testing "direct"
    (is (= (d1 MIN) (msg #(+ (id MAX) 1))))
    (is (= (d1 MAX) (msg #(- (id MIN) 1))))
    (is (= (d1 0) (msg #(* (id 4294967296) 4294967296))))
    (is (= (d1 -9223372036709301616) (msg #(* (id 3037000500) 3037000500))))
    (is (= (d1 MIN) (msg #(inc (id MAX)))))
    (is (= (d1 MAX) (msg #(dec (id MIN)))))
    (is (= (d1 MIN) (msg #(- (id MIN))))))
  (testing "through a fn value, apply and reduce"
    (is (= (d1 MIN) (msg #(via :+ MAX 1))))
    (is (= (d1 0) (msg #(via :* 4294967296 4294967296))))
    (is (= (d1 MIN) (msg #(via :inc MAX))))
    (is (= (d1 MIN) (msg #(apply + [(id MAX) 1]))))
    (is (= (d1 MIN) (msg #(reduce + [(id MAX) 1])))))
  (testing "on the typed fast path"
    (is (= (d1 MIN) (msg #(add-loop (- MAX 2) 3))))
    (is (= (- MAX 1) (add-loop (- MAX 2) 1)))
    (is (= (d1 0) (msg #(mul-loop 2))))
    (is (= 4294967296 (mul-loop 1)))))

(deftest unchecked-wraps
  (is (= MIN (unchecked-add (id MAX) 1)))
  (is (= 0 (unchecked-multiply (id 4294967296) 4294967296)))
  (is (= -9223372036709301616 (unchecked-multiply (id 3037000500) 3037000500)))
  (is (= MAX (unchecked-dec (id MIN))))
  (is (= MIN (unchecked-negate (id MIN)))))

(deftest quot-rem-truncate
  (is (= [-3 -1] [(quot (id 7) -2) (rem (id -7) 2)]))
  (is (= 0 (rem (id MIN) -1))))

(deftest bits-are-64-bit
  (is (= 1099511627776 (bit-shift-left (id 1) 40)))
  (is (= 1 (bit-shift-left (id 1) 64)))
  (is (= 2 (bit-shift-left (id 1) 65)))
  (is (= MAX (unsigned-bit-shift-right (id -1) 1)))
  (is (= -1 (bit-shift-right (id -1) 70)))
  (is (= 4294967295 (bit-and (id 4294967295) 4294967295)))
  (is (= -1 (bit-not (id 0))))
  (is (true? (bit-test (id 1) 64)))
  (is (= 1099511627777 (bit-set (id 1) 40)))
  (testing "in a loop, past 32 bits"
    (is (= 1099511627776 (loop [i 0 acc 1] (if (< i 40) (recur (inc i) (bit-shift-left acc 1)) acc))))))

(deftest double-division-is-ieee
  ;; D2. JVM 1.12: (/ x 0) of a boxed 0.0 throws "Divide by zero"; the primitive (/ -1.0 0.0) is ##-Inf
  (is (nan? (/ (id 0.0) 0)))
  (is (= ##Inf (/ (id 1.0) 0)))
  (is (= ##-Inf (/ (id -1.0) 0.0)))
  (is (= 0.5 (/ (id 1.0) 2))))

(deftest double-max-min-are-f64
  (is (nan? (max (id 1.0) ##NaN)))
  (is (= "0.0" (str (max (id -0.0) 0.0))))
  (is (= "-0.0" (str (min (id -0.0) 0.0)))))

(deftest casts-wrap-and-saturate
  (is (= [1 -1 0] [(long (id 1.9)) (long (id -1.9)) (long (id ##NaN))]))
  (is (= 9.007199254740992E15 (double (id 9007199254740993))))
  ;; D3. JVM: IllegalArgumentException "Value out of range for long: 1.0E19"
  (is (= MAX (long (id 1e19))))
  (is (= MIN (long (id -1e19))))
  ;; D4. JVM: ArithmeticException "integer overflow"
  (is (= -2147483648 (int (id 2147483648))))
  (is (= 2147483647 (int (id -2147483649))))
  (is (= 2 (int (id 2.5))))
  (is (= 2147483647 (int (id 1e10))))
  ;; D5. JVM: IllegalArgumentException "Value out of range for short: 40000" / "… for byte: 200"
  (is (= -25536 (short (id 40000))))
  (is (= -56 (byte (id 200))))
  (testing "the unchecked casts, the same instruction (no difference from the JVM)"
    (is (= -2147483648 (unchecked-int (id 2147483648))))
    (is (= 0 (unchecked-multiply-int (id 65536) 65536)))
    (is (= -2147483648 (unchecked-add-int (id 2147483647) 1)))))

(deftest abs-of-min
  (is (= MIN (abs (id MIN)))))

;; ── layer 2: Clojure's (wasm has no instruction, or the instruction traps) ─────────────────────────────────────────

(deftest quot-of-min-by-minus-one
  ;; i64.div_s traps here; the b == -1 arm answers the JVM's MIN (§2.1, decided), in both modes
  (is (= MIN (quot (id MIN) -1)))
  (is (= 0 (mod (id MIN) -1)))
  (is (= MIN (loop [i 0 acc 0] (if (< i 1) (recur (inc i) (quot (id MIN) (- i 1))) acc)))))

(deftest division-by-zero-throws
  (is (= "Divide by zero" (msg #(quot (id 1) 0))))
  (is (= "Divide by zero" (msg #(rem (id 1) 0))))
  (is (= "Divide by zero" (msg #(mod (id 1) 0))))
  (is (= "Divide by zero" (msg #(/ (id 1) 0))))
  (testing "on the typed fast path: the emitter's zero arm, never the trap"
    (is (= "Divide by zero" (msg #(loop [i 0 acc 7] (if (< i 1) (recur (inc i) (quot acc i)) acc)))))))

(deftest mod-floors
  (is (= [1 -1 0] [(mod (id -7) 2) (mod (id 7) -2) (mod (id -8) 2)])))

(deftest division-answers-ratio
  (is (= "1/3" (pr-str (/ (id 1) 3))))
  (is (= 2 (/ (id 4) 2)))
  (is (integer? (/ (id 4) 2)))
  (is (= "9223372036854775808N" (pr-str (/ (id MIN) -1))))
  (is (= "1N" (pr-str (+ (id 1/2) 1/2)))))

(deftest promoting-answers-bigint
  (is (= "9223372036854775808N" (pr-str (+' (id MAX) 1))))
  (is (= "18446744073709551616N" (pr-str (*' (id 4294967296) 4294967296))))
  (is (= 3 (+' (id 1) 2))))

(deftest double-quot-rem
  (is (= [3.0 1.5 -1.5] [(quot (id 7.5) 2) (rem (id 7.5) 2) (rem (id -7.5) 2)]))
  (is (= 3.3333333333333335E299 (quot (id 1e300) 3.0))))

(deftest mixed-max-min
  (is (= 2.0 (max (id 1) 2.0)))
  (is (= 7 (max (id 7) 2.0)))
  (is (= java.lang.Long (class (max (id 7) 2.0)))))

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

(deftest hash-is-eves
  ;; D7 (UN §2.1): `hash` is eve's wide hash, xxh3-128 of the value's eve.codec bytes folded to int32, never the JVM's
  ;; Murmur3, by the standing ruling core.vs cites ("Yes, eve hashes", stream 8, 2026-11-23), which Merkle Phase 2 §1b
  ;; also holds; the coordinator applied it to this table 2026-12-12 4:28 AM ET and again 2026-12-14 2:38 PM ET. JVM 1.12:
  ;; [1392991556 1072693248 1392991556 -2106506049 1651860712]. MEASURED eve's five on pair 95a011ef (`vs -e`,
  ;; 2026-12-12), on the installed pair (4be8653ef7c) and on L1's pair 8853641af46c411c (2026-12-14 2:33 – 2:34 PM ET), so
  ;; the row restated here is what the language answered before unit N, not a change it makes
  (is (= [-1774424801 346363421 -1774424801 1205562860 -1325173453]
         [(hash (id 1)) (hash (id 1.0)) (hash (id 1N)) (hash (id MAX)) (hash (id -1))]))
  (testing "the hasheq contract: equal numbers hash equal, a Long and a Double of one value are not ="
    (is (= (hash (id 1)) (hash (id 1N))))
    (is (not= (hash (id 1)) (hash (id 1.0))))))

(deftest classes
  (is (false? (integer? (id 1.0))))
  (is (true? (float? (id 1.0)))))

(deftest printing
  (is (= ["1.0" "5000000.0" "1.0E21" "1.0E-5" "0.1" "1/3" "9223372036854775807"]
         [(str (id 1.0)) (str (id 5000000.0)) (str (id 1e21)) (str (id 1.0E-5)) (str (id 0.1)) (pr-str (id 1/3))
          (str (id MAX))]))
  (testing "a double computed in a loop prints as a double (the marked model printed 5000000)"
    (is (= "5000000.0" (str (loop [i 0 x 0.0] (if (< i 10000000) (recur (inc i) (+ x 0.5)) x)))))))

(deftest strings-count-chars
  (is (= 5 (count (id "héllo"))))
  (is (= "él" (subs (id "héllo") 1 3)))
  (is (= 2 (count (id "𝄞"))))
  (is (= \é (nth (id "héllo") 1)))
  (is (= 2 (clojure.string/index-of (id "héllo") "l"))))

(deftest checked-functions-throw-by-name
  ;; §2.3: the JVM's own spellings, routed to the kernel's mode-3 rows; the same answer in both modes
  (testing "clojure.math"
    (is (= "long overflow" (msg #(clojure.math/add-exact (id MAX) 1))))
    (is (= "long overflow" (msg #(clojure.math/subtract-exact (id MIN) 1))))
    (is (= "long overflow" (msg #(clojure.math/multiply-exact (id 4294967296) 4294967296))))
    (is (= "long overflow" (msg #(clojure.math/increment-exact (id MAX)))))
    (is (= "long overflow" (msg #(clojure.math/decrement-exact (id MIN)))))
    (is (= "long overflow" (msg #(clojure.math/negate-exact (id MIN)))))
    (is (= 3 (clojure.math/add-exact (id 1) 2)))
    (is (= [-4 1] [(clojure.math/floor-div (id -7) 2) (clojure.math/floor-mod (id -7) 2)])))
  (testing "java.lang.Math"
    (is (= "long overflow" (msg #(Math/addExact (id MAX) 1))))
    (is (= "long overflow" (msg #(Math/multiplyExact (id 3037000500) 3037000500))))
    (is (= "integer overflow" (msg #(Math/toIntExact (id 2147483648)))))
    (is (= 7 (Math/toIntExact (id 7)))))
  (testing "on the typed fast path"
    (is (= "long overflow"
           (msg #(loop [i 0 acc (- MAX 2)] (if (< i 3) (recur (inc i) (clojure.math/add-exact acc 1)) acc)))))
    (is (= (- MAX 1) (loop [i 0 acc (- MAX 2)] (if (< i 1) (recur (inc i) (clojure.math/add-exact acc 1)) acc))))))

(deftest byte-functions-read-bytes
  ;; TS-UN.6: the compiler's and the toolchain's byte reads, by name (§2.3); a user namespace's count stays in chars
  (is (= 6 (vs.core/byte-count (id "héllo"))))
  (is (= "é" (vs.core/byte-subs (id "héllo") 1 3)))
  (is (= "llo" (vs.core/byte-subs (id "héllo") 3)))
  (is (= 3 (vs.core/byte-index-of (id "héllo") "l")))
  (is (= 4 (vs.core/byte-last-index-of (id "héllo") "l")))
  ;; the 3-argument forms (prog--vs-core--byte-index-of--3 / --byte-last-index-of--3; the ARITY lint reads them under
  ;; the plain name since 69d495b8df0): from counts bytes, the answer too, nil when absent
  (is (= 4 (vs.core/byte-index-of (id "héllo") "l" 4)))
  (is (= 3 (vs.core/byte-index-of (id "héllo") "l" 2)))
  (is (nil? (vs.core/byte-index-of (id "héllo") "é" 2)))
  (is (= 3 (vs.core/byte-last-index-of (id "héllo") "l" 3)))
  (is (nil? (vs.core/byte-last-index-of (id "héllo") "l" 2)))
  (is (= 5 (count "héllo"))))
