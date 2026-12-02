(ns vs.bench.records-micro9
  "micro9 <sources-list> — `=` against `==` and `<`-only tests in a byte loop over large sources, each
   `MICRO <variant> <bytes> <ms> <ns/byte> <answer>`. Run as micro.vs is."
  {:vs/lang true}
  (:require [clojure.string :as str]))

(defn- now [] (System/currentTimeMillis))

(defn- eq [t n] (let [n (+ n 0)] (loop [i 0 d 0] (if (>= i n) d (let [c (.charCodeAt t i)] (recur (+ i 1) (cond (= c 40) (+ d 1) (= c 41) (- d 1) :else d)))))))
(defn- eqeq [t n] (let [n (+ n 0)] (loop [i 0 d 0] (if (>= i n) d (let [c (.charCodeAt t i)] (recur (+ i 1) (cond (== c 40) (+ d 1) (== c 41) (- d 1) :else d)))))))
(defn- ltgt [t n] (let [n (+ n 0)] (loop [i 0 d 0] (if (>= i n) d (let [c (.charCodeAt t i)] (recur (+ i 1) (cond (and (>= c 40) (<= c 40)) (+ d 1) (and (>= c 41) (<= c 41)) (- d 1) :else d)))))))
(defn- bsum [t] (let [n (count t)] (loop [i 0 x 0] (if (< i n) (recur (inc i) (+ x (.charCodeAt t i))) x))))
(defn- eq-nocount [t] (let [n (count t)] (loop [i 0 d 0] (if (>= i n) d (let [c (.charCodeAt t i)] (recur (+ i 1) (cond (= c 40) (+ d 1) (= c 41) (- d 1) :else d)))))))

(defn- nolet [t n] (let [n (+ n 0)] (loop [i 0 d 0] (if (>= i n) d (recur (+ i 1) (cond (== (.charCodeAt t i) 40) (+ d 1) (== (.charCodeAt t i) 41) (- d 1) :else d))))))
(defn- loopvar [t n] (let [n (+ n 0)] (loop [i 0 d 0 c (if (> n 0) (.charCodeAt t 0) 0)] (if (>= i n) d (recur (+ i 1) (cond (== c 40) (+ d 1) (== c 41) (- d 1) :else d) (if (< (+ i 1) n) (.charCodeAt t (+ i 1)) 0))))))
(defn- nolet-eq [t n] (let [n (+ n 0)] (loop [i 0 d 0] (if (>= i n) d (recur (+ i 1) (cond (= (.charCodeAt t i) 40) (+ d 1) (= (.charCodeAt t i) 41) (- d 1) :else d))))))
(defn- bench []
  (let [paths (vec (remove (fn [l] (= l "")) (str/split (wasi/path-read (first *command-line-args*)) #"\n")))
        texts (vec (keep (fn [p] (let [r (wasi/path-read p)] (when-not (number? r) r))) paths))
        bytes (reduce + 0 (map count texts))
        go (fn [nm f] (let [t (now) a (reduce + 0 (map f texts)) ms (- (now) t)]
                        (println (str "MICRO " nm " " bytes " " ms " ms " (/ (* 1000000.0 ms) bytes) " ns/byte " a))))]
    (go "bsum" bsum)
    (go "eq-count-local" eq-nocount)
    (go "eq" (fn [t] (eq t (count t))))
    (go "eqeq" (fn [t] (eqeq t (count t))))
    (go "lt-ge" (fn [t] (ltgt t (count t))))
    (go "nolet" (fn [t] (nolet t (count t))))
    (go "nolet-eq" (fn [t] (nolet-eq t (count t))))
    (go "loopvar" (fn [t] (loopvar t (count t))))
    0))

(System/exit (bench))
