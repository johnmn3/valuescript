(ns vs.bench.records-micro12
  "micro12 <sources-list> — the `<`-only byte loop of micro11 (f-if-lt, 18 ns a byte) with one feature added each:
   a `let` of the byte, an `and`, an `or`, a `when`, a 2-arm `cond`; `MICRO <variant> <bytes> <ms> <ns/byte> <answer>`.
   Run as micro.vs is."
  {:vs/lang true}
  (:require [clojure.string :as str]))

(defn- now [] (System/currentTimeMillis))

(defn- base [t] (let [n (count t)] (loop [i 0 d 0] (if (>= i n) d (recur (inc i) (if (< (.charCodeAt t i) 41) (if (< (.charCodeAt t i) 40) d (inc d)) (if (< (.charCodeAt t i) 42) (dec d) d)))))))
(defn- with-let [t] (let [n (count t)] (loop [i 0 d 0] (if (>= i n) d (let [c (.charCodeAt t i)] (recur (inc i) (if (< c 41) (if (< c 40) d (inc d)) (if (< c 42) (dec d) d))))))))
(defn- with-and [t] (let [n (count t)] (loop [i 0 d 0] (if (>= i n) d (recur (inc i) (if (and (>= (.charCodeAt t i) 40) (< (.charCodeAt t i) 41)) (inc d) (if (and (>= (.charCodeAt t i) 41) (< (.charCodeAt t i) 42)) (dec d) d)))))))
(defn- with-or [t] (let [n (count t)] (loop [i 0 d 0] (if (>= i n) d (recur (inc i) (if (or (< (.charCodeAt t i) 40) (>= (.charCodeAt t i) 42)) d (if (< (.charCodeAt t i) 41) (inc d) (dec d))))))))
(defn- with-cond [t] (let [n (count t)] (loop [i 0 d 0] (if (>= i n) d (recur (inc i) (cond (< (.charCodeAt t i) 40) d (< (.charCodeAt t i) 41) (inc d) (< (.charCodeAt t i) 42) (dec d) :else d))))))
(defn- with-let-plus [t] (let [n (count t)] (loop [i 0 d 0] (if (>= i n) d (let [c (.charCodeAt t i) e (+ i 1)] (recur e (if (< c 41) (if (< c 40) d (+ d 1)) (if (< c 42) (- d 1) d))))))))

(defn- bench []
  (let [paths (vec (remove (fn [l] (= l "")) (str/split (wasi/path-read (first *command-line-args*)) #"\n")))
        texts (vec (keep (fn [p] (let [r (wasi/path-read p)] (when-not (number? r) r))) paths))
        bytes (reduce + 0 (map count texts))
        go (fn [nm f] (let [t (now) a (reduce + 0 (map f texts)) ms (- (now) t)]
                        (println (str "MICRO " nm " " bytes " " ms " ms " (/ (* 1000000.0 ms) bytes) " ns/byte " a))))]
    (go "base" base) (go "with-let" with-let) (go "with-and" with-and) (go "with-or" with-or) (go "with-cond" with-cond)
    (go "with-let-plus" with-let-plus)
    0))

(System/exit (bench))
