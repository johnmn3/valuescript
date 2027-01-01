;; vs-test-timeout: 180
(ns low-regions-array-test
  "An index into an array stays an index when it is the address of a window's bytes that look like a boxed number or a
   string (low_regions_test.vs has the same for a text). Its own file: the array is as long as the window's address."
  (:require [clojure.test :refer [deftest is testing]]))

;; bytes that look like a string leaf, a boxed long and a boxed double, in a window
(def w (mmap/reserve! 900000))
(def as-leaf (+ w 4096))
(def as-long (+ w 8192))
(def as-double (+ w 12288))
(defn plant! []
  (mmap/i32! as-leaf 2610732338) (mmap/i32! (+ as-leaf 16) 3) (mmap/i32! (+ as-leaf 24) 6513249)
  (mmap/i32! as-long -791621423) (mmap/i32! (+ as-long 16) 77)
  (mmap/i32! as-double -151587082) (mmap/f64! (+ as-double 16) 2.5))

(defn put! [b i v] (aset b i (byte v)))
(defn at [b i] (aget b i))
(defn sum-around [b i] (loop [k (- i 2) s 0] (if (< k (+ i 3)) (recur (inc k) (+ s (aget b k))) s)))

(deftest an-array-index-that-is-such-an-address-is-an-index
  (plant!)
  (let [n (+ as-double 4096) b (byte-array n)]
    (is (= [n n] [(alength b) (count b)]))
    (doseq [i [as-leaf as-long as-double]]
      (testing (str "the index " i)
        (aset b i (byte 7))
        (put! b (inc i) 5)
        (is (= [7 5 7 5] [(aget b i) (aget b (inc i)) (at b i) (at b (inc i))]))
        (is (= [0 12] [(at b (dec i)) (sum-around b i)]))))))
