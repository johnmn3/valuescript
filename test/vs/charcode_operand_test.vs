(ns charcode-operand-test
  "THE CHAR CODE OPERAND (jit_wasm.vs w5-emit-charcode-operand; vs.wasm.backend d-emit-charcode-operand): `(.charCodeAt s i)`
   read inline as a bit or arithmetic operand in a boxed frame. The expected answers are the host call's on this platform
   (jit_wasm.vs THE CHAR CODE IN THE RUNG, MEASURED: the UTF-8 byte of s at byte index i, -1 past either end): a string with an
   integral index reads its byte, -1 at or past either end; the same reads with an f64 index; and the reads the arm leaves to
   the host call."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- word [s p]                             ;; SHA-256's message-word shape: four codes shifted into one int
  (bit-or (bit-or (bit-shift-left (.charCodeAt s p) 24) (bit-shift-left (.charCodeAt s (+ p 1)) 16))
          (bit-or (bit-shift-left (.charCodeAt s (+ p 2)) 8) (.charCodeAt s (+ p 3)))))
(defn- sum-codes [s]                          ;; an arithmetic operand, the index an f64 counter
  (loop [i 0 acc 0] (if (< i (count s)) (recur (+ i 1) (+ acc (.charCodeAt s i))) acc)))
(defn- code-or [s i] (bit-or (.charCodeAt s i) 0))
(defn- code-plus [s i] (+ 0.5 (.charCodeAt s i)))

(deftest bytes-of-a-string
  (is (= 1633837924 (word "abcd" 0)))
  (is (= 1650680933 (word "abcde" 1)))
  (is (= 294 (sum-codes "abc")))
  (is (= 98 (code-or "abc" 1)))
  (is (= 195 (code-or "é" 0)))
  (is (= 99.5 (code-plus "abc" 2))))

(deftest past-either-end
  (is (= -1 (code-or "abc" 3)))
  (is (= -1 (code-or "abc" -1)))
  (is (= -1 (code-or "" 0)))
  (is (= -0.5 (code-plus "abc" 7))))
