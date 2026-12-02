(ns vs.bench.records-micro3
  "micro3 — the replacements the records tool's speed work tries, timed as micro.vs times its own: a fixed-arity byte
   join (a leaf and two or three puts) against join-bytes, and an open-addressing table on two arrays (one thread's,
   never shared) against a persistent map. Run as micro.vs is."
  {:vs/lang true}
  (:require [vs.toolchain.bytes :as b]))

(defn- now [] (System/currentTimeMillis))
(defn- report [op n t0]
  (let [ms (- (now) t0)] (println (str "MICRO " op " " n " " ms " ms " (/ (* 1000.0 ms) n) " us/op"))))

(defn- cat3 [a x c]
  (let [out (b/leaf (+ (count a) (count x) (count c)))] (b/put-str out (b/put-str out (b/put-str out 0 a) x) c) out))

;; the table: [keys vals mask count] in an object array of 4 slots
(defn- tnew [cap] (let [t (make-array 4)] (aset t 0 (make-array cap)) (aset t 1 (make-array cap)) (aset t 2 (dec cap)) (aset t 3 0) t))
(defn- tslot [ks mask k]
  (loop [i (bit-and (hash k) mask)]
    (let [x (aget ks i)] (if (or (nil? x) (= x k)) i (recur (bit-and (inc i) mask))))))
(defn- tget [t k] (let [ks (aget t 0) i (tslot ks (aget t 2) k)] (when (some? (aget ks i)) (aget (aget t 1) i))))
(declare tput!)
(defn- tgrow! [t]
  (let [ks (aget t 0) vs (aget t 1) n (alength ks) n2 (* 2 n)]
    (aset t 0 (make-array n2)) (aset t 1 (make-array n2)) (aset t 2 (dec n2)) (aset t 3 0)
    (dotimes [i n] (let [k (aget ks i)] (when (some? k) (tput! t k (aget vs i)))))))
(defn- tput! [t k v]
  (let [ks (aget t 0) i (tslot ks (aget t 2) k)]
    (if (some? (aget ks i))
      (aset (aget t 1) i v)
      (do (aset ks i k) (aset (aget t 1) i v) (aset t 3 (inc (aget t 3)))
          (when (> (* 2 (aget t 3)) (alength ks)) (tgrow! t))))
    t))

(defn- bench []
  (let [n 20000
        names (let [a (make-array n)] (dotimes [i n] (aset a i (str "vs.core/prog-h-some-name-" i))) a)]
    (let [t (now)] (loop [i 0 x nil] (if (< i n) (recur (inc i) (b/join-bytes [(aget names i) "/" "record"])) x)) (report "join-bytes-3" n t))
    (let [t (now)] (loop [i 0 x nil] (if (< i n) (recur (inc i) (cat3 (aget names i) "/" "record")) x)) (report "cat3-leaf-puts" n t))
    (let [t (now)] (loop [i 0 x nil] (if (< i n) (recur (inc i) (b/leaf 40)) x)) (report "leaf-40" n t))
    (let [tb (tnew 16) t (now)] (dotimes [i n] (tput! tb (aget names i) i)) (report "table-put-grow" n t)
         (let [t (now)] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (tget tb (aget names i)))) s)) (report "table-get" n t))
         (println (str "MICRO-CHECK table " (tget tb (aget names 777)) " " (aget tb 3))))
    (let [t (now)] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (aget names i) i)) (count m))) (report "map-assoc-grow" n t))
    0))

(System/exit (bench))
