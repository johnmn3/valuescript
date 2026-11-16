;; SPIKE (measuring aid): Eve flat objects in a ValueScript program (valuescript release/vs 1138a72d3, Eve eve/ at
;; atom.broker fcfe141f, the deps.edn pin). The 1BRC result map's shape: 407 string keys -> [min sum max count].
(ns flatprobe
  (:require [eve.flat.chunk :as fc]))
(defn tm [label f] (let [a (System/nanoTime) r (f) b (System/nanoTime)] (println label (quot (- b a) 1000) "us") r))
(def ks (vec (for [i (range 407)] (str "Station-" i))))
(def vs* (vec (for [i (range 407)] [(- i) (* 1000 i) (+ i 50) (+ i 7)])))
(def m (tm "persistent map x407 (assoc! chain)" (fn [] (loop [i 0 m (transient {})] (if (< i 407) (recur (inc i) (assoc! m (nth ks i) (nth vs* i))) (persistent! m))))))
(def f (tm "fc/pack of that map" (fn [] (fc/pack m))))
(println "flat?" (some? f) "count" (count f))
(println "get" (get f "Station-5") "vs" (get m "Station-5"))
(tm "seq walk flat" (fn [] (loop [s (seq f) c 0] (if s (recur (next s) (inc c)) c))))
(tm "seq walk persistent" (fn [] (loop [s (seq m) c 0] (if s (recur (next s) (inc c)) c))))
(tm "get x407 flat" (fn [] (loop [i 0 a 0] (if (< i 407) (recur (inc i) (+ a (nth (get f (nth ks i)) 3))) a))))
(tm "get x407 persistent" (fn [] (loop [i 0 a 0] (if (< i 407) (recur (inc i) (+ a (nth (get m (nth ks i)) 3))) a))))
(println "equal?" (= f m))
