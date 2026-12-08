(ns int-key-scratch-test
  "THE KEY SCRATCH, AN INTEGER KEY (kernel program_runtime.vs rt-hm-get3's integer arm, $pg_hm_get_num): a get of a hash
   map by an integer key — a raw sub-64K scalar or an INT32 box — probes with the key's bytes written in the thread's key
   scratch, as a keyword's get does, where it minted a key leaf and freed it around every probe. Every expected value is
   Clojure's; the last test pins the point of the unit (a get of an integer key allocates nothing). The scratch is one
   block a thread, shared with the keyword's probe and its hash memo, so the tests interleave the two kinds of key."
  (:require [clojure.test :refer [deftest testing is]]))

(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

(defn mk-ints [n] (zipmap (range n) (range n)))
(defn mk-wide [n] (zipmap (map (fn [i] (* 100000 i)) (range n)) (range n)))

(deftest a-small-integer-key
  (let [m (zipmap [1 2 3] [:a :b :c])]
    (is (= :a (get m 1)))
    (is (= :b (get m 2)))
    (is (= :c (get m 3)))
    (is (nil? (get m 4)))
    (is (= :nf (get m 4 :nf)))
    (is (= :a (m 1)))
    (is (= :nf (m 9 :nf)))))

(deftest zero-and-negative-keys
  (let [m (zipmap [-1 0 1 -70000 70000] [:neg :zero :pos :far-neg :far-pos])]
    (is (= :neg (get m -1)))
    (is (= :zero (get m 0)))
    (is (= :pos (get m 1)))
    (is (= :far-neg (get m -70000)))
    (is (= :far-pos (get m 70000)))
    (is (nil? (get m -2)))
    (is (nil? (get m 69999)))
    (is (= :nf (get m -69999 :nf)))))

(deftest a-key-past-the-raw-scalars
  (let [m (mk-wide 50)]
    (is (= 0 (get m 0)))
    (is (= 3 (get m 300000)))
    (is (= 49 (get m 4900000)))
    (is (nil? (get m 300001)))
    (is (nil? (get m 5000000)))
    (is (= :nf (get m 65536 :nf)))))

(deftest a-thousand-entries
  (let [m (mk-ints 1000)]
    (is (= 0 (get m 0)))
    (is (= 999 (get m 999)))
    (is (nil? (get m 1000)))
    (is (= 1498500 (loop [i 0 acc 0] (if (< i 3000) (recur (inc i) (+ acc (get m (rem i 1000)))) acc))))
    (is (= 1000 (loop [i 0 hits 0] (if (< i 2000) (recur (inc i) (if (nil? (get m i)) hits (inc hits))) hits))))))

(deftest a-nil-value-is-present
  (let [m (zipmap [1 2] [nil 5])]
    (is (nil? (get m 1)))
    (is (nil? (get m 1 :nf)))
    (is (= :nf (get m 3 :nf)))
    (is (contains? m 1))
    (is (not (contains? m 3)))))

(deftest a-long-and-a-double-key-apart
  (let [mi (zipmap [1 2] [:i1 :i2])
        md (zipmap [1.0 2.5] [:d1 :d2])]
    (is (= :i1 (get mi 1)))
    (is (nil? (get mi 1.0)))
    (is (= :d1 (get md 1.0)))
    (is (nil? (get md 1)))
    (is (= :d2 (get md 2.5)))))

(deftest a-long-past-int32-keeps-its-key
  (let [m (zipmap [4294967296 -4294967296 7] [:big :small :seven])]
    (is (= :big (get m 4294967296)))
    (is (= :small (get m -4294967296)))
    (is (= :seven (get m 7)))
    (is (nil? (get m 4294967297)))))

;; the scratch is the keyword probe's too: its memo of the last keyword must not answer after a number rewrote the bytes
(deftest keywords-and-integers-interleaved
  (let [m (zipmap [:a 1 "s" 2 :bb 300000] [10 :one :str :two 20 :wide])]
    (is (= 10 (get m :a)))
    (is (= :one (get m 1)))
    (is (= 10 (get m :a)))
    (is (= :two (get m 2)))
    (is (= 20 (get m :bb)))
    (is (= :wide (get m 300000)))
    (is (= 20 (:bb m)))
    (is (= :str (get m "s")))
    (is (= :one (get m 1)))
    (is (nil? (get m :c)))
    (is (nil? (get m 3)))
    (is (= 10 (:a m)))
    (is (= 6000 (loop [i 0 acc 0]
                  (if (< i 200)
                    (recur (inc i) (+ acc (:a m) (if (= :one (get m 1)) 0 1000) (:bb m) (if (= :wide (get m 300000)) 0 1000)))
                    acc))))))

(deftest a-set-and-a-vector-keep-their-own-get
  (is (= 2 (get (set [1 2 3]) 2)))
  (is (nil? (get (set [1 2 3]) 4)))
  (is (= :b (get [:a :b :c] 1)))
  (is (nil? (get [:a :b :c] 3)))
  (is (= 2 (get (sorted-map 1 2 3 4) 1)))
  (is (nil? (get (sorted-map 1 2 3 4) 2))))

(defn count-hits [m n] (loop [i 0 hits 0] (if (< i n) (recur (inc i) (if (nil? (get m (rem i 1000))) hits (inc hits))) hits)))

;; MEASURED before (pair 6ef27a1a, `bin/vs run` of this file, 2026-12-08 03:50 ET): "1,000 integer gets allocated 2008
;; blocks" — two a get, tkn's staging block and the key's leaf; the other 60 assertions of this file passed there. The
;; bound leaves room for the tracking's own records, not for a mint.
(deftest an-integer-get-allocates-nothing
  (let [m (mk-ints 1000)
        _ (count-hits m 1000)
        [r a] (allocs #(count-hits m 1000))]
    (is (= 1000 r))
    (is (< a 100) (str "1,000 integer gets allocated " a " blocks"))))
