;; vs-test-timeout: 300
(ns lb-nested-carry-test
  "THE BOUND EDGE's carry, nested (src/vs/jit_wasm.vs w5-lb-env; type-system U2's edge, U2-unboxing.md §5.1). The edge
   copies a loop whose test compares a rung long with an unclassed local b, and reads b in the copy from the frame's T1
   carry local. Its env was to mark that carry taken, so no second bound edge nests in the copy; the mark was a put of a
   key already in the env, which w5-env-get never reads (it answers the first match). A loop inside the copy with a bound
   of its own then took the edge into the same local, and after it ran the outer loop compared with the inner bound.
   Red on main 7a1a33a5e97's pair (type-system unit N, measured 2026-12-16): `(f \"3\" \"1\")` below answered [10], the
   sum loop 4 for 10, and records.vs each-body's walk never ended (\"out of memory … building a vector\"; L2's pair build).
   Each outer loop stops itself past 20 trips, a test of k alone, so the red answer is a value, not a full slab: a
   test that read the bound anywhere else would keep the loop off the edge (w5-lb-reads-ok?) and hide the defect."
  (:require [clojure.test :refer [deftest is]]
            [vs.toolchain.wasm :as wasm]))

(defn nested-collect [a b]
  (let [cnt (parse-long a)]
    (loop [k 0 acc []]
      (cond (> k 20) [:runaway acc]
            (= k cnt) acc
            :else (let [m (parse-long b)
                        s (loop [j 0 t 0] (if (< j m) (recur (inc j) (+ t 10)) t))]
                    (recur (inc k) (conj acc s)))))))

(defn nested-sum [a b]
  (let [cnt (parse-long a)]
    (loop [k 0 acc 0]
      (if (> k 20)
        :runaway
        (if (< k cnt)
          (let [m (parse-long b)
                s (loop [j 0 t 0] (if (< j m) (recur (inc j) (+ t 1)) t))]
            (recur (inc k) (+ acc s)))
          acc)))))

(defn nested-from-reads [v w]
  (let [cnt (first v)]
    (loop [k 0 acc []]
      (cond (> k 20) [:runaway acc]
            (= k cnt) acc
            :else (let [m (first w)
                        s (loop [j 0 t 0] (if (< j m) (recur (inc j) (+ t 1)) t))]
                    (recur (inc k) (conj acc s)))))))

;; records.vs each-body's walk over a code section, as the evestream mint ran it: the bounds are the module's LEBs
(def module
  "\u0000asm\u0001\u0000\u0000\u0000\u0001\u0005\u0001\u0060\u0000\u0001\u007f\u0003\u0002\u0001\u0000\u0007\n\u0001\u0006$entry\u0000\u0000\n\u0006\u0001\u0004\u0000\u0041\u0000\u000b")

(defn each-body [s a e f acc]
  (let [cnt (wasm/uleb s a)]
    (loop [k 0 p (wasm/leb-end s a) acc acc]
      (cond (> k 20) [:runaway acc]
            (= k cnt) acc
            :else (let [sz (wasm/uleb s p) bs (wasm/leb-end s p) be (+ bs sz)
                        nl (wasm/uleb s bs)
                        is (loop [j 0 q (wasm/leb-end s bs)] (if (< j nl) (recur (inc j) (inc (wasm/leb-end s q))) q))]
                    (recur (inc k) be (f acc bs is be)))))))

(deftest a-nested-bound-keeps-the-outer-bound
  (is (= [10 10 10] (nested-collect "3" "1")))
  (is (= [] (nested-collect "0" "4")))
  (is (= 10 (nested-sum "5" "2")))
  (is (= [2 2 2 2] (nested-from-reads [4] [2]))))

(deftest the-records-walk-ends
  (is (= [[35 36 39]] (each-body module 33 39 (fn [out bs is be] (conj out [bs is be])) []))))
