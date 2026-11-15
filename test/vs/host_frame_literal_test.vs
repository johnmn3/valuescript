(ns vs-hot-path.host-frame-literal-test
  "A literal answered from the host-call frame is the literal. A defn of eight params is framed by the def framer (wext,
   the host-call frame), where a string / keyword / char literal is its interned leaf's offset and nil / true / false
   are the canonical boxes. The frame typed those literals as raw i32s, so an `if` of two literals unboxed each arm's
   offset and boxed the result as an integer: a silent wrong answer, not a crash.

   MEASURED on the landed builder (main f1be9b6e8, 2026-10-17 ET; L20's unit-2 gen-2 alike), FAIL 5 passed 15 failed:
   `kw` 2 and 5, `st` 3 and 2, `mx` 2 for :x, `ch` 1 and 1, `lk` [2 false] for both, `lp` 5 for :done, `nb` 1 and 0, `fb`
   0 for false, `cd` 4 for :two and 0 for nil. The fix (jit_wasm.vs w5-value-mt's literal arm,
   w5-emit-typed-node / backend.vs d-emit-typed-node) types them as offsets in that frame, as the uni frame does."
  (:require [clojure.test :refer [deftest is]]))

(defn kw [a b c d e f g h] (if (< 0 a) (do (+ b c) :x) :done))
(defn st [a b c d e f g h] (if (< 0 a) "yes" "no"))
(defn mx [a b c d e f g h] (if (< 0 a) :x 7))
(defn nb [a b c d e f g h] (if (< 0 a) true nil))
(defn fb [a b c d e f g h] (if (< 0 a) false 3))
(defn lk [a b c d e f g h] (let [k (if (< 0 a) :x :y)] [k (= k :x)]))
(defn wn [a b c d e f g h] (when (< 0 a) (+ b c)))
(defn cd [a b c d e f g h] (cond (= a 1) 5 (= a 2) :two))
(defn lp [a b c d e f g h] (loop [i 0] (if (< i a) (recur (inc i)) :done)))
(defn ch [a b c d e f g h] (if (< 0 a) \a \b))

(deftest keyword-and-string-literals
  (is (= :x (kw 1 2 3 4 5 6 7 8)))
  (is (= :done (kw 0 2 3 4 5 6 7 8)))
  (is (= "yes" (st 1 2 3 4 5 6 7 8)))
  (is (= "no" (st 0 2 3 4 5 6 7 8)))
  (is (= :x (mx 1 2 3 4 5 6 7 8)))
  (is (= 7 (mx 0 2 3 4 5 6 7 8)))
  (is (= \a (ch 1 2 3 4 5 6 7 8)))
  (is (= \b (ch 0 2 3 4 5 6 7 8)))
  (is (= [:x true] (lk 1 2 3 4 5 6 7 8)))
  (is (= [:y false] (lk 0 2 3 4 5 6 7 8)))
  (is (= :done (lp 3 2 3 4 5 6 7 8))))

(deftest nil-and-boolean-literals
  (is (= true (nb 1 2 3 4 5 6 7 8)))
  (is (nil? (nb 0 2 3 4 5 6 7 8)))
  (is (= false (fb 1 2 3 4 5 6 7 8)))
  (is (= 3 (fb 0 2 3 4 5 6 7 8)))
  (is (= 5 (wn 1 2 3 4 5 6 7 8)))
  (is (nil? (wn 0 2 3 4 5 6 7 8)))
  (is (= 5 (cd 1 2 3 4 5 6 7 8)))
  (is (= :two (cd 2 2 3 4 5 6 7 8)))
  (is (nil? (cd 3 2 3 4 5 6 7 8))))
