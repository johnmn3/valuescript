(ns loop-nil-result-test
  (:require [clojure.test :refer [deftest is]]))

;; sim-fixes-2 F8 (FIXES-dfound.md): a loop whose exits join a numeric loop variable with nil (or false) keeps the
;; nil. The emitter typed the result a FLOAT box and normalized every offset into one as if it were an INT box, so
;; nil's slab ADDRESS came back as a float (`(when-exit 3)` → 19999696); a float source was truncated (2.25 → 2.0).

(defn when-exit [n] (loop [i 0] (if (< i n) (recur (inc i)) (when (> i 5) i))))
(defn false-exit [n] (loop [i 0] (if (< i n) (recur (inc i)) (if (> i 5) i false))))
(defn half-steps [n] (loop [i 0] (if (< i n) (recur (+ i 0.5)) (when (> i 5) i))))
(defn nil-binding [n] (loop [i 0 x nil] (if (< i n) (recur (inc i) (* i 1.5)) x)))
(defn float-init [x n] (loop [v x i 0] (if (< i n) (recur (+ v 0.5) (inc i)) v)))

(deftest a-loop-result-keeps-nil-and-false
  (is (nil? (when-exit 3))) (is (= 7 (when-exit 7)))
  (is (false? (false-exit 3))) (is (= 7 (false-exit 7)))
  (is (nil? (half-steps 3))) (is (= 6.0 (half-steps 6))))   ;; 0 + 0.5 … is a double: 6.0, not `=` to 6 (UP1 A2)

(deftest a-loop-binding-keeps-nil
  (is (nil? (nil-binding 0))) (is (= 3.0 (nil-binding 3))))

(deftest a-float-source-is-not-truncated
  (is (= 2.75 (float-init 2.25 1))))
