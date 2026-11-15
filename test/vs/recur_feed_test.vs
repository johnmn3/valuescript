(ns recur-feed-test
  (:require [clojure.test :refer [deftest is testing]]))

;; FIXES-d1.md units c and d.
;; c: a recur that mixes bare local args with call args. The stage-4 pre-pass wraps each bare local in `identity`
;;    ($sv_recurwrap); the emitter reads `(identity <local>)` as the local itself (w5-recur-arg), so every arg must
;;    still be read at its OLD value before any binding is rebound, whatever each binding's machine type.
;; d: a global read goes through the registry's own marked read ($var_lookup -> vars/vr-find-str; the
;;    $vrc cache that once sat in front of it was retired 2026-10-15, vrc-fix); a re-def must be seen
;;    at the next read.

(defn fib [n] (loop [a 0 b 1 i 0] (if (< i n) (recur b (+ a b) (inc i)) a)))
(defn rot3 [n] (loop [x 1 y 2 z 3 i 0] (if (< i n) (recur y z (+ x 0) (inc i)) [x y z])))
(defn swap-mixed [n] (loop [s "a" v [1] i 0] (if (< i n) (recur (str s "b") s (inc i)) [s v])))
(defn float-feed [n] (loop [x nil y 0 i 0] (if (< i n) (recur y (* (+ i 1) 1.5) (inc i)) [x y])))
(defn host-init [v n] (loop [h (nth v 0) a 0 i 0] (if (< i n) (recur h (+ a h 0.5) (inc i)) [h a])))
(defn window [n]
  (loop [i 0 w0 0 w1 0 w2 0 w3 0]
    (if (< i n) (recur (inc i) w1 w2 w3 (+ w0 (bit-xor w1 i) 1)) [w0 w1 w2 w3])))
(defn keep-colls [n] (loop [m {:k 1} s #{2} l (list 3) i 0] (if (< i n) (recur m s (conj l i) (inc i)) [m s (count l)])))

(def counter 1)
(defn read-counter [] counter)
(def K [10 20 30])
(defn k-sum [] (loop [i 0 acc 0] (if (< i 3) (recur (inc i) (+ acc (nth K i))) acc)))

(deftest bare-locals-beside-calls
  (is (= 0 (fib 0)))
  (is (= 55 (fib 10)))
  (is (= 832040 (fib 30)))
  (is (= [1 2 3] (rot3 0)))
  (is (= [2 3 1] (rot3 1)))
  (is (= [1 2 3] (rot3 3)))
  (is (= ["abbb" "abb"] (swap-mixed 3)))
  (is (= [1 "a"] (let [[s v] (swap-mixed 1)] [(count v) (subs s 0 1)])))
  (is (= [nil 0] (float-feed 0)))
  (is (= [0 1.5] (float-feed 1)))
  (is (= [3.0 4.5] (float-feed 3)))
  (is (= [7 0] (host-init [7] 0)))
  (is (= [7 22.5] (host-init [7] 3)))
  (is (= [0 0 0 0] (window 0)))
  (is (= [0 0 0 1] (window 1)))
  (is (= [2 3 3 8] (window 5)))
  (is (= [{:k 1} #{2} 6] (keep-colls 5))))

(deftest global-reads-see-redefinition
  (is (= 60 (k-sum)))
  (is (= 1 (read-counter)))
  (is (= 1 counter))
  (def counter 2)
  (is (= 2 (read-counter)))
  (is (= 2 counter))
  (def counter :three)
  (is (= :three (read-counter))))
