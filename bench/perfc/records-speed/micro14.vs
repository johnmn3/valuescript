(ns vs.bench.records-micro14
  "micro14 <sources-list> — does an aset statement into an int-array parameter keep micro12's `<`-only byte loop typed?
   `MICRO <variant> <bytes> <ms> <ns/byte> <answer>`. Run as micro.vs is."
  {:vs/lang true}
  (:require [clojure.string :as str]))

(defn- now [] (System/currentTimeMillis))

(defn- base [t] (let [n (count t)] (loop [i 0 d 0] (if (>= i n) d (recur (inc i) (if (< (.charCodeAt t i) 41) (if (< (.charCodeAt t i) 40) d (inc d)) (if (< (.charCodeAt t i) 42) (dec d) d)))))))
(defn- mark [t seen g] (let [n (count t) g (+ g 0)]
  (loop [i 0 d 0]
    (if (>= i n) d
        (if (< (.charCodeAt t i) 40) (recur (inc i) d)
            (if (< (.charCodeAt t i) 41) (do (aset seen (.charCodeAt t (+ i 1)) g) (recur (inc i) (inc d))) (recur (inc i) d)))))))
(defn- mark-read [t seen g] (let [n (count t) g (+ g 0)]
  (loop [i 0 d 0]
    (if (>= i n) d
        (if (< (.charCodeAt t i) 40) (recur (inc i) d)
            (if (< (.charCodeAt t i) 41)
              (if (< (aget seen (.charCodeAt t (+ i 1))) g) (do (aset seen (.charCodeAt t (+ i 1)) g) (recur (inc i) (inc d))) (recur (inc i) d))
              (recur (inc i) d)))))))

(defn- bench []
  (let [paths (vec (remove (fn [l] (= l "")) (str/split (wasi/path-read (first *command-line-args*)) #"\n")))
        texts (vec (keep (fn [p] (let [r (wasi/path-read p)] (when-not (number? r) r))) paths))
        bytes (reduce + 0 (map count texts))
        seen (int-array 512)
        go (fn [nm f] (let [t (now) a (reduce + 0 (map f texts)) ms (- (now) t)]
                        (println (str "MICRO " nm " " bytes " " ms " ms " (/ (* 1000000.0 ms) bytes) " ns/byte " a))))]
    (go "base" base)
    (go "aset-stmt" (fn [t] (mark t seen 7)))
    (go "aget-aset" (fn [t] (mark-read t seen 9)))
    0))

(System/exit (bench))
