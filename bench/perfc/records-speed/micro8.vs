(ns vs.bench.records-micro8
  "micro8 <sources-list> — which feature of a byte loop puts it off the fast path: variants of one paren-counting loop
   over real sources, each `MICRO <variant> <bytes> <ms> <ns/byte> <answer>`. Run as micro.vs is."
  {:vs/lang true}
  (:require [clojure.string :as str]))

(defn- now [] (System/currentTimeMillis))

(defn- v1 [t n] (let [n (+ n 0)] (loop [i 0 d 0] (if (>= i n) d (let [c (.charCodeAt t i)] (recur (+ i 1) (cond (= c 40) (+ d 1) (= c 41) (- d 1) :else d)))))))
(defn- v2 [t n] (let [n (+ n 0)] (loop [i 0 d 0 s -1 k 0] (if (>= i n) (+ d k) (let [c (.charCodeAt t i)] (cond (= c 40) (recur (+ i 1) (+ d 1) (if (< s 0) i s) k) (= c 41) (recur (+ i 1) (- d 1) -1 (+ k 1)) :else (recur (+ i 1) d s k)))))))
(defn- v3 [t n] (let [n (+ n 0)] (loop [i 0 d 0] (if (>= i n) d (let [c (.charCodeAt t i)] (cond (= c 59) (recur (loop [q i] (if (or (>= q n) (= (.charCodeAt t q) 10)) q (recur (+ q 1)))) d) (= c 40) (recur (+ i 1) (+ d 1)) (= c 41) (recur (+ i 1) (- d 1)) :else (recur (+ i 1) d)))))))
(defn- v4 [t n buf] (let [n (+ n 0)] (loop [i 0 d 0 k 0] (if (>= i n) k (let [c (.charCodeAt t i)] (cond (= c 40) (recur (+ i 1) (+ d 1) k) (= c 41) (do (aset buf (rem k 1000) i) (recur (+ i 1) (- d 1) (+ k 1))) :else (recur (+ i 1) d k)))))))
(defn- v5 [t n] (let [n (+ n 0)] (loop [i 0 d 0] (if (>= i n) d (let [c (.charCodeAt t i)] (recur (+ i 1) (if (or (and (>= c 9) (<= c 13)) (and (>= c 28) (<= c 32)) (= c 133) (= c 160) (= c 44)) (+ d 1) d)))))))
(defn- v6 [t n] (let [n (+ n 0)] (loop [i 0 d 0] (if (>= i n) d (let [c (.charCodeAt t i)] (recur (+ i 1) (if (= c 41) (min (+ d 1) n) d)))))))
(defn- v7 [t n] (let [n (+ n 0)] (loop [i 0 d 0] (if (>= i n) d (let [c (.charCodeAt t i) e (if (= c 34) (+ 1 (loop [q (+ i 1)] (if (>= q n) q (if (= (.charCodeAt t q) 34) q (recur (+ q 1)))))) (+ i 1))] (recur e (+ d 1)))))))
(defn- v8 [t n] (let [n (+ n 0)] (loop [i 0 d 0 s -1] (if (>= i n) d (let [c (.charCodeAt t i)] (cond (= c 40) (recur (+ i 1) (+ d 1) (if (< s 0) i s)) (and (not= d 0) (>= s 0)) (recur (+ i 1) d s) :else (recur (+ i 1) d -1)))))))

(defn- bench []
  (let [paths (vec (remove (fn [l] (= l "")) (str/split (wasi/path-read (first *command-line-args*)) #"\n")))
        texts (vec (keep (fn [p] (let [r (wasi/path-read p)] (when-not (number? r) r))) paths))
        bytes (reduce + 0 (map count texts))
        buf (int-array 1000)
        go (fn [nm f] (let [t (now) a (reduce + 0 (map f texts)) ms (- (now) t)]
                        (println (str "MICRO " nm " " bytes " " ms " ms " (/ (* 1000000.0 ms) bytes) " ns/byte " a))))]
    (go "v1-cond2" (fn [t] (v1 t (count t))))
    (go "v2-4vars" (fn [t] (v2 t (count t))))
    (go "v3-nested-loop" (fn [t] (v3 t (count t))))
    (go "v4-aset" (fn [t] (v4 t (count t) buf)))
    (go "v5-or-chain" (fn [t] (v5 t (count t))))
    (go "v6-min" (fn [t] (v6 t (count t))))
    (go "v7-nested-in-let" (fn [t] (v7 t (count t))))
    (go "v8-and-guard" (fn [t] (v8 t (count t))))
    0))

(System/exit (bench))
