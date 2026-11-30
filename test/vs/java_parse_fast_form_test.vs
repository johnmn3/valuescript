;; java_parse_fast_form_test.vs — perf-C (2026-11-30): an integer the Java parse shims answer is in the kernel's 32-bit
;; form when it fits one. java.lang.Number's limb arithmetic runs through 2^32, so Integer/parseInt, Long/parseLong,
;; valueOf and decode answered the DOUBLE form of a small integer: `=` to the INT32 form and printed the same, but every
;; compare or add against it left the compiled fast path. MEASURED before (integration 3bfc095ecd, wasmtime 45.0.1,
;; bench/perfc/loop_floor_rows.vs): a counted loop bounded by it 186–194 ns and 0.34 allocations an iteration against
;; 1.4 ns and 0 from parse-long. Pinned as the form and as an allocation count. Every answer is JVM Clojure 1.12's.
(ns java-parse-fast-form-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn sum-to [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))

(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

(deftest a-small-integer-leaves-the-parse-in-the-fast-form
  (is (vs.core/rt-int32? (Integer/parseInt "100000")))
  (is (vs.core/rt-int32? (Long/parseLong "100000")))
  (is (vs.core/rt-int32? (Integer/parseInt "-100000")))
  (is (vs.core/rt-int32? (Long/parseLong "-7")))
  (is (vs.core/rt-int32? (Integer/parseInt "ff" 16)))
  (is (vs.core/rt-int32? (Integer/valueOf "70000")))
  (is (vs.core/rt-int32? (Long/valueOf "70000")))
  (is (vs.core/rt-int32? (Integer/decode "0x10000")))
  (is (vs.core/rt-int32? (Integer/parseInt "2147483647")))
  (is (vs.core/rt-int32? (Integer/parseInt "-2147483648"))))

(deftest every-answer-is-the-jvm-s
  (is (= 100000 (Integer/parseInt "100000")))
  (is (= -100000 (Integer/parseInt "-100000")))
  (is (= 255 (Integer/parseInt "ff" 16)))
  (is (= 0 (Integer/parseInt "0")))
  (is (= 0 (Long/parseLong "-0")))
  (is (= 2147483647 (Integer/parseInt "2147483647")))
  (is (= -2147483648 (Integer/parseInt "-2147483648")))
  (is (= 2147483648 (Long/parseLong "2147483648")))
  (is (= -2147483649 (Long/parseLong "-2147483649")))
  (is (= 9007199254740993 (Long/parseLong "9007199254740993")))
  (is (= 9223372036854775807 (Long/parseLong "9223372036854775807")))
  (is (= -9223372036854775808 (Long/parseLong "-9223372036854775808")))
  (is (= 65536 (Integer/decode "0x10000")))
  (is (= "java.lang.Long" (.getName (class (Integer/parseInt "5")))))
  (testing "the refusals are unchanged"
    (is (thrown? NumberFormatException (Integer/parseInt "2147483648")))
    (is (thrown? NumberFormatException (Integer/parseInt "")))
    (is (thrown? NumberFormatException (Long/parseLong "12x")))))

(deftest a-loop-bounded-by-a-parsed-integer-allocates-nothing-an-iteration
  (let [[r a] (allocs (fn [] (sum-to (Integer/parseInt "100000"))))]
    (is (= 4999950000 r))
    ;; before: 34,469 (one box a compare from index 65,536 up)
    (is (< a 200)))
  (let [[r a] (allocs (fn [] (sum-to (Long/parseLong "100000"))))]
    (is (= 4999950000 r))
    (is (< a 200))))
