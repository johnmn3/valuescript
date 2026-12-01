(ns ev.bench
  (:require [eve.alpha :as e] [eve.deftype :as edt]))
(defprotocol IW (describe [this]) (total [this]) (nn [this]))
(edt/deftype Gadget [^:int32 k note] IW (describe [_] (str "gadget:" note)) (total [_] k) (nn [_] k))
(edt/deftype Widget [^:int32 n ^:float64 score label ^:Gadget part]
  IW (describe [_] (str label "#" n)) (total [_] (+ n score)) (nn [_] n))
(def tmx (java.lang.management.ManagementFactory/getThreadMXBean))
(defn alloc [] (.getThreadAllocatedBytes ^com.sun.management.ThreadMXBean tmx (.getId (Thread/currentThread))))
(defn row [nm n f]
  (dotimes [_ 3] (f))
  (let [ts (vec (for [_ (range 7)] (let [t0 (System/nanoTime) _ (f) t1 (System/nanoTime)] (- t1 t0))))
        a0 (alloc) _ (f) a1 (alloc)]
    (println "ROW" nm "ns" (format "%.1f" (/ (double (nth (sort ts) 3)) n)) "bytes" (format "%.1f" (/ (double (- a1 a0)) n)))))
(let [n 200000
      a (e/atom nil)]
  (swap! a (fn [_] (->Widget 3 1.5 "three" (->Gadget 10 "g1"))))
  (let [w @a                                   ;; read out of the atom, outside a swap
        c (->Widget 3 1.5 "three" (->Gadget 10 "g1"))]   ;; constructed outside a swap
    (println "CLASSES deref" (.getSimpleName (class w)) "constructed" (.getSimpleName (class c)))
    (row "field read of a value read out of an atom (nn w)" n #(loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (nn w)))) acc)))
    (row "two-field method of the same (total w)" n #(loop [i 0 acc 0.0] (if (< i n) (recur (inc i) (+ acc (double (total w)))) acc)))
    (row "field read of a value constructed outside a swap (nn c)" n #(loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (nn c)))) acc)))
    (row "construct outside a swap (->Gadget i \"g\")" n #(loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (nn (->Gadget i "g"))))) acc)))))
(println "DONE")
