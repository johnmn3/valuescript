(ns vs.bench.records-micro11
  "micro11 <sources-list> — a matrix over the byte-loop features left after micro9/10: `inc` against `(+ i 1)`, `cond`
   against nested `if`, a `let` of the byte, each `MICRO <variant> <bytes> <ms> <ns/byte> <answer>`. Run as micro.vs is."
  {:vs/lang true}
  (:require [clojure.string :as str]))

(defn- now [] (System/currentTimeMillis))

(defn- a-bsum-plus1 [t] (let [n (count t)] (loop [i 0 x 0] (if (< i n) (recur (+ i 1) (+ x (.charCodeAt t i))) x))))
(defn- b-low-lit0 [t] (let [n (count t)] (loop [i 0 x 0] (if (>= i n) x (recur (inc i) (if (< (.charCodeAt t i) 128) (inc x) x))))))
(defn- c-incdec-cond-let [t] (let [n (count t)] (loop [i 0 d 0] (if (>= i n) d (let [c (.charCodeAt t i)] (recur (inc i) (cond (== c 40) (inc d) (== c 41) (dec d) :else d)))))))
(defn- d-incdec-cond [t] (let [n (count t)] (loop [i 0 d 0] (if (>= i n) d (recur (inc i) (cond (== (.charCodeAt t i) 40) (inc d) (== (.charCodeAt t i) 41) (dec d) :else d))))))
(defn- e-incdec-if [t] (let [n (count t)] (loop [i 0 d 0] (if (>= i n) d (recur (inc i) (if (== (.charCodeAt t i) 40) (inc d) (if (== (.charCodeAt t i) 41) (dec d) d)))))))
(defn- f-if-lt [t] (let [n (count t)] (loop [i 0 d 0] (if (>= i n) d (recur (inc i) (if (< (.charCodeAt t i) 41) (if (< (.charCodeAt t i) 40) d (inc d)) (if (< (.charCodeAt t i) 42) (dec d) d)))))))
(defn- g-plus-if-lt [t] (let [n (count t)] (loop [i 0 d 0] (if (>= i n) d (recur (+ i 1) (if (< (.charCodeAt t i) 41) (if (< (.charCodeAt t i) 40) d (+ d 1)) (if (< (.charCodeAt t i) 42) (- d 1) d)))))))
(defn- h-one-arm-eq [t] (let [n (count t)] (loop [i 0 d 0] (if (>= i n) d (recur (inc i) (if (== (.charCodeAt t i) 40) (inc d) d))))))
(defn- k-one-arm-eqsign [t] (let [n (count t)] (loop [i 0 d 0] (if (>= i n) d (recur (inc i) (if (= (.charCodeAt t i) 40) (inc d) d))))))

(defn- bench []
  (let [paths (vec (remove (fn [l] (= l "")) (str/split (wasi/path-read (first *command-line-args*)) #"\n")))
        texts (vec (keep (fn [p] (let [r (wasi/path-read p)] (when-not (number? r) r))) paths))
        bytes (reduce + 0 (map count texts))
        go (fn [nm f] (let [t (now) a (reduce + 0 (map f texts)) ms (- (now) t)]
                        (println (str "MICRO " nm " " bytes " " ms " ms " (/ (* 1000000.0 ms) bytes) " ns/byte " a))))]
    (go "a-bsum-plus1" a-bsum-plus1)
    (go "b-low-lit0" b-low-lit0)
    (go "c-incdec-cond-let" c-incdec-cond-let)
    (go "d-incdec-cond" d-incdec-cond)
    (go "e-incdec-if" e-incdec-if)
    (go "f-if-lt" f-if-lt)
    (go "g-plus-if-lt" g-plus-if-lt)
    (go "h-one-arm-eqeq" h-one-arm-eq)
    (go "k-one-arm-eq" k-one-arm-eqsign)
    0))

(System/exit (bench))
