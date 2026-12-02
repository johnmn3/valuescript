(ns vs.bench.records-micro2
  "micro2 — the mutable and scalar operations a lean records walk would be made of, timed as micro.vs times its own
   (`MICRO <op> <n> <ms> <us/op>`). Run as micro.vs is."
  {:vs/lang true}
  (:require [vs.toolchain.bytes :as b]))

(defn- now [] (System/currentTimeMillis))

(defn- report [op n t0]
  (let [ms (- (now) t0)]
    (println (str "MICRO " op " " n " " ms " ms " (/ (* 1000.0 ms) n) " us/op"))))

(defn- bench []
  (let [n 20000
        names (let [a (make-array n)] (dotimes [i n] (aset a i (str "vs.core/prog-h-some-name-" i))) a)]
    (let [t (now) a (make-array n)] (dotimes [i n] (aset a i i)) (report "make-array-aset" n t))
    (let [t (now) a (int-array n)] (dotimes [i n] (aset a i i)) (report "int-array-aset" n t))
    (let [a (int-array n) t (now)] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (aget a i))) s)) (report "int-array-aget" n t))
    (let [t (now)] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (count (aget names i)))) s)) (report "obj-aget+count" n t))
    (let [t (now)] (loop [i 0 v (transient [])] (if (< i n) (recur (inc i) (conj! v i)) (count (persistent! v)))) (report "vec-conj!" n t))
    (let [t (now)] (loop [i 0 x 0] (if (< i n) (recur (inc i) (hash (aget names i))) x)) (report "hash-name" n t))
    (let [t (now)] (loop [i 0 x 0] (if (< i n) (recur (inc i) (if (= (aget names i) (aget names (- n i 1))) 1 0)) x)) (report "str-eq-name" n t))
    (let [t (now)] (loop [i 0 x nil] (if (< i n) (recur (inc i) [i i i i]) x)) (report "vec-literal-4" n t))
    (let [t (now)] (loop [i 0 x nil] (if (< i n) (recur (inc i) [i i]) x)) (report "vec-literal-2" n t))
    (let [t (now)] (loop [i 0 x nil] (if (< i n) (recur (inc i) (str (aget names i) "/" "record")) x)) (report "str-3" n t))
    (let [t (now)] (loop [i 0 x nil] (if (< i n) (recur (inc i) (b/join-bytes [(aget names i) "/" "record"])) x)) (report "join-bytes-3" n t))
    (let [a (atom 0) t (now)] (dotimes [i n] (reset! a i)) (report "atom-reset!" n t))
    (let [a (atom 0) t (now)] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s @a)) s)) (report "atom-deref" n t))
    (let [t (now)] (loop [i 0 h 0] (if (< i n) (recur (inc i) (let [s (aget names i) m (count s)] (loop [k 0 h 2166136261] (if (< k m) (recur (inc k) (bit-and (* (bit-xor h (.charCodeAt s k)) 16777619) 0xffffffff)) h)))) h)) (report "fnv-name" n t))
    (let [t (now) v (vec (range n))] (report "vec-range" n t))
    (let [t (now) s (sort (vec (map (fn [i] (aget names (- n i 1))) (range n))))] (report "sort-names" n t))
    (let [t (now)] (loop [i 0 x nil] (if (< i n) (recur (inc i) (.slice (aget names i) 3 20)) x)) (report "slice" n t))
    0))

(System/exit (bench))
