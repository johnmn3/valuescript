;; vs-test-timeout: 600
;; gaps: TS-U2.4 TS-U2.3
(ns u2-self-raw-test
  "Unit 2 of docs/type-system/PLAN.md (docs/type-system/U2-unboxing.md §2.2 (c) THE INSTANCE'S SELF-CALL IN THE RUNG and
   §3.1 item 4 THE MULTIPLY FEED; both written 2026-12-18, not built, not tested — this file is parked with them).
   - A typed instance whose body folds over its own calls answers the raw long (tag 0): each self-call is a call of the
     instance itself over raw arguments, its long read back raw, so a recursion whose every answer is past 65,535 boxes
     nothing per call (src/vs/jit_wasm.vs w5-self-raw-call?, w5-emit-self-raw-call; src/vs/wasm/backend.vs
     d-self-raw-call). Before it the self-call had no rung class, the instance answered tag 1, and every return boxed.
   - A loop accumulator fed by `(* acc x)` with x a value the rung does not class is a raw carry, as `(+ acc x)` is
     (jit_wasm.vs w5-t1-x-idx).
   The answers are Clojure's on every path: the generic entry (apply, a Double, a Ratio) and the bail (a Double or a
   Ratio in the stream) answer what the boxed code answers.
   The allocation rows use u2_loop_carry_test.vs's instrument (blocks grown between two sizes after a warm run)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- blocks [lap] (reduce + (subvec lap 0 15)))

(defn- grown-between
  "blocks allocated by (f b) less those by (f a), after one warm run of each"
  [f a b]
  (f a)
  (f b)
  (m/lap!)
  (f a)
  (let [l1 (m/lap!)]
    (f b)
    (let [l2 (m/lap!)]
      (- (blocks l2) (blocks l1)))))

;; fibk n k = F(n+1) * k + F(n): every answer is at least k, so with k past 65,535 every return is a Long no immediate
;; holds. Both params are operands of arithmetic, so THE PARAMETER EDGE's body scan guards both whatever the table says
(defn fibk [n k] (if (< n 2) (+ k n) (+ (fibk (- n 1) k) (fibk (- n 2) k))))
;; the tail shape: the body's else arm is the self-call itself
(defn climb [x k] (if (<= k 0) x (climb (+ x 3) (dec k))))
(defn sum-climb [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (climb (+ i 100000) 2))) acc)))

(deftest a-self-recursive-instance-answers
  (is (= 98700610 (fibk 15 100000)))
  (is (= 159700987 (fibk 16 100000)))
  (is (= java.lang.Long (class (fibk 15 100000))))
  (is (= 100006 (climb 100000 2)))
  (is (= 15000550000 (sum-climb 100000))))

(deftest a-self-recursive-instance-boxes-nothing-per-call
  (testing "fibk 16 makes 1,220 more calls than fibk 15, each answer past 65,535"
    (is (<= (grown-between (fn [n] (fibk n 100000)) 15 16) 4)))
  (testing "100,000 more calls of climb from a loop, each answer past 65,535"
    (is (<= (grown-between sum-climb 100000 200000) 4))))

(deftest the-generic-entry-answers-every-category
  (is (= 17.0 (fibk 5 1.5)))
  (is (= java.lang.Double (class (fibk 5 1.5))))
  (is (= 7/2 (fibk 3 1/2)))
  (is (= 322 (apply fibk [10 3])))
  (is (= 13N (fibk 5 1N)))
  (is (= 7.5 (climb 1.5 2)))
  (is (thrown? NullPointerException (fibk 3 nil))))

;; ── THE MULTIPLY FEED
(def ones (vec (repeat 1000 1)))
(defn prod [n v] (loop [i 0 acc 100000] (if (< i n) (recur (inc i) (* acc (nth v (rem i 1000)))) acc)))
(defn prod-left [n v] (loop [i 0 acc 100000] (if (< i n) (recur (inc i) (* (nth v (rem i 1000)) acc)) acc)))
(defn prod-of [n v] (loop [i 0 acc 100000] (if (< i n) (recur (inc i) (* acc (nth v i))) acc)))
(defn prod-of-left [n v] (loop [i 0 acc 100000] (if (< i n) (recur (inc i) (* (nth v i) acc)) acc)))

(deftest a-multiply-carry-answers
  (is (= 100000 (prod 1000 ones)))
  (is (= 100000 (prod-left 1000 ones)))
  (is (= 2400000 (prod-of 3 [2 3 4])))
  (is (= 2400000 (prod-of-left 3 [2 3 4])))
  (is (= java.lang.Long (class (prod-of 3 [2 3 4]))))
  (is (= 0 (prod-of 3 [2 0 4]))))

(deftest a-multiply-carry-allocates-nothing-per-iteration
  (is (<= (grown-between (fn [k] (prod k ones)) 100000 200000) 4))
  (is (<= (grown-between (fn [k] (prod-left k ones)) 100000 200000) 4)))

(deftest a-multiply-carry-bails-correctly
  (testing "a Double mid-stream: the boxed copy answers Clojure's product, a Double from there on"
    (is (= 3600000.0 (prod-of 4 [2 3 1.5 4])))
    (is (= java.lang.Double (class (prod-of 4 [2 3 1.5 4]))))
    (is (= 3600000.0 (prod-of-left 4 [2 3 1.5 4]))))
  (testing "a Ratio mid-stream"
    (is (= 300000 (prod-of 3 [2 1/2 3])))
    (is (= 50000 (prod-of 1 [1/2])))))
