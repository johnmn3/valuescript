(ns numeric-truthiness-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Clojure's truthiness: only nil and false are falsy — every number, 0 and 0.0 included, is true. The emitter types
;; a number literal, an arithmetic or bitwise call, and a local bound to one raw (an i32 or an f64), and its test
;; lowering read a raw 0 as false (jit_wasm.vs w5-emit-test-generic; `not` as i32.eqz): `(if 0 :yes :no)` answered
;; :no, `(and 0 :a)` 0, `(if-let [x 0] x :none)` :none, `(if-not 0 :y :n)` :y (measured on the committed
;; builder 34c7769c). A runtime 0 — a value the frame carries boxed — was already true; it is the control below.

(defn- zero "a 0 the compiler cannot see: it comes back from a call, boxed" [] 0)

(deftest a-literal-number-test-is-true
  (is (= :yes (if 0 :yes :no)))
  (is (= :yes (if 0.0 :yes :no)))
  (is (= :yes (if -1 :yes :no)))
  (is (= :w (when 0 :w)))
  (is (= :c (cond 0 :c :else :e)))
  (is (= :a (and 0 :a)))
  (is (= 0 (or 0 :o)))
  (is (= :b (and 1 0 :b))))

(deftest a-computed-zero-is-true
  (is (= :yes (if (- 1 1) :yes :no)))
  (is (= :yes (if (* 3 0) :yes :no)))
  (is (= :yes (if (inc -1) :yes :no)))
  (is (= :yes (if (dec 1) :yes :no)))
  (is (= :yes (if (bit-and 2 1) :yes :no)))
  (is (= :yes (if (bit-shift-left 0 3) :yes :no)))
  (is (= :yes (if (- 0.5 0.5) :yes :no)))
  (is (= :yes (if (/ 0 4) :yes :no)))
  (is (= :yes (let [z (- 5 5)] (if z :yes :no))))
  (is (= :yes (let [z (inc -1) w z] (if w :yes :no))))
  (is (= :yes (let [z (bit-xor 6 6)] (when z :yes)))))

(deftest a-binding-of-zero-is-taken
  (is (= 0 (if-let [x 0] x :none)))
  (is (= [:got 0] (when-let [x 0] [:got x])))
  (is (= [:got 0] (when-let [x (- 2 2)] [:got x])))
  (is (= :got (if-let [x 0.0] :got :none))))

(deftest not-of-a-number-is-false
  (is (= :n (if-not 0 :y :n)))
  (is (nil? (when-not 0 :w)))
  (is (= :n (if (not (- 3 3)) :y :n)))
  (is (= :n (let [z (bit-and 1 2)] (if (not z) :y :n)))))

(deftest nil-false-and-a-failed-compare-stay-false
  (is (= :no (if nil :yes :no)))
  (is (= :no (if false :yes :no)))
  (is (= :no (if (< 2 1) :yes :no)))
  (is (= :no (let [b (< 2 1)] (if b :yes :no))))
  (is (nil? (when nil :w)))
  (is (= :o (or nil :o)))
  (is (= :o (or false :o)))
  (is (nil? (and nil :a)))
  (is (= :y (if-not nil :y :n)))
  (is (= :y (if (not (< 2 1)) :y :n))))

(deftest a-runtime-zero-was-already-true
  (is (= :yes (if (zero) :yes :no)))
  (is (= :a (and (zero) :a)))
  (is (= :yes (if (first [0]) :yes :no))))
