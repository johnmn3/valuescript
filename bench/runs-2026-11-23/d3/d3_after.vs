;; lane D3 re-derivation: K7 (transduce kept), U3 view rows, map rows, the local multi-arity call.
(ns d3bench
  (:require [vs.memstat :as m]))

(defn measure [label n f]
  (m/lap!)
  (let [t0 (System/nanoTime)
        r (f n)
        t (/ (- (System/nanoTime) t0) 1000000.0)
        lap (m/lap!)
        ab (m/lap-bytes lap)]
    (println (str "ROW " label " n=" n " result=" r " ms=" (long t)
                  " alloc=" (nth ab 0) " freed=" (nth ab 1) " kept=" (- (nth ab 0) (nth ab 1))
                  " allocB/el=" (long (/ (nth ab 0) n)) " keptB/el=" (/ (long (* 10 (/ (- (nth ab 0) (nth ab 1)) n))) 10.0)
                  " classes=" lap))))

(defn add2 [a x] (+ a x))
(defn v-transduce [n] (transduce (comp (filter even?) (map inc)) + 0 (range n)))
(defn v-into-xf [n] (count (into [] (comp (filter even?) (map inc)) (range n))))
(defn v-filterv-mapv [n] (count (mapv inc (filterv even? (range n)))))
(defn v-eduction [n] (reduce + 0 (eduction (filter even?) (map inc) (range n))))
(defn v-sequence [n] (reduce + 0 (sequence (comp (filter even?) (map inc)) (range n))))
(defn v-lazy-nested [n] (reduce + 0 (map inc (filter even? (range n)))))
(defn v-td-held [n] (let [xf (comp (filter even?) (map inc))] (transduce xf + 0 (range n))))
(defn v-hold-head [n] (let [s (map inc (filter even? (range n)))] (+ (reduce + 0 s) (reduce + 0 s))))
(defn call-small [f n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f (bit-and i 63) 1)) acc)))

(defn run-xf [n]
  (println (str "SIZE " n))
  (measure "transduce" n v-transduce)
  (measure "sequence" n v-sequence)
  (measure "eduction" n v-eduction)
  (measure "into-xf" n v-into-xf)
  (measure "filterv-mapv" n v-filterv-mapv)
  (measure "lazy-nested" n v-lazy-nested)
  (measure "hold-head" n v-hold-head)
  (measure "td-held-xf" n v-td-held))

(defn run-calls [n]
  (println (str "SIZE " n))
  (let [lm (fn ([a] a) ([a x] (+ a x)))]
    (measure "defn-as-value/small" n (fn [n] (call-small add2 n)))
    (measure "local-multi-arity-fn/small" n (fn [n] (call-small lm n)))))

(defn run-map [n]
  (let [mp (into {} (map (fn [i] [i i])) (range n))]
    (println (str "SIZE " n " map"))
    (measure "map-reduce-kv" n (fn [_] (reduce-kv (fn [a k x] (+ a x)) 0 mp)))
    (measure "map-reduce-entries" n (fn [_] (reduce (fn [a e] (+ a (nth e 1))) 0 mp)))
    (measure "juxt-first-sequence-mapcat" n (fn [_] (first (sequence (mapcat (fn [_] (range n))) [1 2 3]))))))

(m/lap!)
(run-calls 1000)
(run-calls 1000000)
(run-calls 1000000)
(run-calls 1000000)
(run-map 100000)
(run-xf 100000)
(run-xf 1000000)
(println "DONE")
