(ns loop-tail-pred-test
  "A numeric predicate (zero? pos? neg? = <) as a loop's tail answers a boolean. MEASURED 2026-12-08 (atom.broker G4,
   vs_crypto_kdf_test): vs.crypto/constant-time-equal?'s (zero? acc) as its loop's tail answered the number 1 / 0 —
   (true? 1) failed — while the same test outside the loop answered true / false."
  (:require [clojure.test :refer [deftest is]]))

(defn- tail-zero [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-or acc i)) (zero? acc))))
(defn- tail-zero-one [x] (loop [a x] (zero? a)))
(defn- tail-pos [n] (loop [i 0] (if (< i n) (recur (inc i)) (pos? i))))
(defn- tail-eq [n] (loop [i 0] (if (< i n) (recur (inc i)) (= i 2))))
(defn- tail-lt [n] (loop [i 0] (if (< i n) (recur (inc i)) (< i 1))))

(deftest a-loop-tail-predicate-is-a-boolean
  (is (true? (tail-zero 0)) "zero? of a loop local, no iteration")
  (is (true? (tail-zero 1)) "zero? after one (acc stays 0)")
  (is (false? (tail-zero 3)) "zero? false")
  (is (true? (tail-zero-one 0)) "a one-local loop")
  (is (true? (tail-pos 2)) "pos?")
  (is (true? (tail-eq 2)) "=")
  (is (true? (tail-lt 0)) "<")
  (is (true? (loop [a 0] (zero? a))) "a loop inline in the assertion"))
