(ns closure-width-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Closures and defs past the frames' widths: more than six captures, a def of eight
;; or more params (THE LINK's by-name trampolines stop at eight, the closure-minting frame at seven), a closure of five
;; captures inside a vector literal (an f64 local that received an i32), and a binding whose `if` joins a loop with a
;; boxed branch. Each of these once failed to compile, linked an invalid module, or answered an address.

(defn- blk [n f] (map f (range n)))
(defn- five-caps [s n]
  (let [a (count s) b (inc a) c (dec a) d (* a 2) e (quot a 2)
        blocks [(str "x" a) (blk n (fn [i] (+ i a b c d e)))]]
    blocks))
(defn- five-caps-f64 [s n]
  (let [a (count s) b (inc a) c (dec a) d (* a 2) e (quot a 2)]
    [(/ a 8) (blk n (fn [i] (+ i a b c d e)))]))
(defn- seven-caps [a b c d e f g] (fn [x] (+ x a b c d e f g)))
(defn- eight-caps [a b c d e f g h] (fn [x] (+ x a b c d e f g h)))
(defn- nine-caps [a b c d e f g h i] (fn [x] (+ x a b c d e f g h i)))

(deftest many-captures
  (is (= ["x4" [22 23]] (let [[s xs] (five-caps "abcd" 2)] [s (vec xs)])))
  (is (= 22 (first (second (five-caps-f64 "abcd" 2)))))
  (is (= 37 ((seven-caps 1 2 3 4 5 6 7) 9)))
  (is (= 45 ((eight-caps 1 2 3 4 5 6 7 8) 9)))
  (is (= 55 ((nine-caps 1 2 3 4 5 6 7 8 9) 10)))
  (is (= 45 (let [a 1 b 2 c 3 d 4 e 5 f 6 g 7 h 8] ((fn [x] (+ x a b c d e f g h)) 9)))))

(defn- f8 [a b c d e f g h] (+ a b c d e f g h))
(defn- f9 [a b c d e f g h i] (+ a b c d e f g h i))
(defn- f10 [a b c d e f g h i j] (+ a b c d e f g h i j))
(defn- f9-recur [a b c d e f g h i] (if (> a 3) (+ a b c d e f g h i) (recur (inc a) b c d e f g h i)))
(defn- f9-self [a b c d e f g h i] (if (> a 3) (+ a i) (f9-self (inc a) b c d e f g h i)))
(defn- mk8 [a b c d e f g h] (fn [x] (+ x a h)))

;; a def of exactly eight params that mints no closure keeps THE LINK's frame, so a program's eight-arg call of a core
;; fn reaches that fn's eight-param row
(deftest eight-arg-core-rows
  (is (= "12345678" (str 1 2 3 4 5 6 7 8)))
  (is (= 8 (count (list 1 2 3 4 5 6 7 8))))
  (is (= 4 (count (hash-map 1 2 3 4 5 6 7 8))))
  (is (= 7 (count (merge {} {:a 1} {:b 2} {:c 3} {:d 4} {:e 5} {:f 6} {:g 7})))))

(deftest wide-defns
  (is (= 36 (f8 1 2 3 4 5 6 7 8)))
  (is (= 45 (f9 1 2 3 4 5 6 7 8 9)))
  (is (= 55 (f10 1 2 3 4 5 6 7 8 9 10)))
  (is (= 48 (f9-recur 1 2 3 4 5 6 7 8 9)))
  (is (= 13 (f9-self 1 2 3 4 5 6 7 8 9)))
  (is (= 18 ((mk8 1 2 3 4 5 6 7 8) 9))))

(defn- ws? [ch] (or (= ch 32) (= ch 9) (= ch 10)))
(defn- close-after? [s e]
  (let [n (count s)]
    (loop [w e]
      (if (and (< w n) (ws? (.charCodeAt s w)))
        (recur (inc w))
        (and (< w n) (= (.charCodeAt s w) 41))))))
(defn- literal-end [s p]
  (let [n (count s)
        q p
        hex-e (when (and (< (inc q) n) (= (.charCodeAt s q) 48) (= (.charCodeAt s (inc q)) 120))
                (loop [e (+ q 2)] (if (< e n) (recur (inc e)) e)))
        dec-e (loop [e q]
                (if (and (< e n) (let [ch (.charCodeAt s e)] (and (>= ch 48) (<= ch 57))))
                  (recur (inc e))
                  e))]
    (cond (and hex-e (> hex-e (+ q 2)) (close-after? s hex-e)) hex-e
          (and (> dec-e q) (close-after? s dec-e)) dec-e
          :else nil)))
(defn- when-loop [p] (let [h (when (> p 5) (loop [e 0] (if (< e 3) (recur (inc e)) e)))] [h (if h 1 2)]))
(defn- if-loop-str [p] (let [h (if (> p 5) (loop [e 0] (if (< e 3) (recur (inc e)) e)) "x")] h))
(defn- loop-binding [p]
  (loop [h (when (> p 5) (loop [e 0] (if (< e 3) (recur (inc e)) e))) k 0]
    (if (< k 1) (recur h (inc k)) h)))

(deftest loop-branch-joins
  (is (= 9 (literal-end "123456789)" 0)))
  (is (= [nil 2] (when-loop 0)))
  (is (= [3 1] (when-loop 7)))
  (is (= "x" (if-loop-str 0)))
  (is (= 3 (if-loop-str 7)))
  (is (nil? (loop-binding 0)))
  (is (= 3 (loop-binding 7))))
