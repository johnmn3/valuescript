(ns ev.bench4
  (:require [eve.alpha :as e] [eve.deftype :as edt]))
(defprotocol IW (total [this]) (nn [this]) (prt [this]))
(edt/deftype Gadget [^:int32 k note] IW (total [_] k) (nn [_] k) (prt [_] nil))
(edt/deftype Widget [^:int32 n ^:float64 score label ^:Gadget part] IW (total [_] (+ n score)) (nn [_] n) (prt [_] part))
(def tmx (java.lang.management.ManagementFactory/getThreadMXBean))
(defn alloc [] (.getThreadAllocatedBytes ^com.sun.management.ThreadMXBean tmx (.getId (Thread/currentThread))))
(defn row [nm n f]
  (dotimes [_ 12] (f))
  (let [ts (vec (for [_ (range 9)] (let [t0 (System/nanoTime) _ (f) t1 (System/nanoTime)] (- t1 t0))))
        a0 (alloc) _ (f) a1 (alloc)]
    (println "ROW" nm "ns" (format "%.1f" (/ (double (nth (sort ts) 4)) n)) "bytes" (format "%.1f" (/ (double (- a1 a0)) n)))))
(let [n 50000 g (->Gadget 10 "g1")]
  (println "CLASS" (.getSimpleName (class g)) "| checks" (nn (->Gadget 7 "x")) (total (->Widget 1 1.5 "one" g)) (nn (prt (->Widget 1 1.5 "one" g))) (= (->Gadget 7 "x") (->Gadget 7 "x")) (pr-str (->Gadget 7 "x")))
  (row "construct a two-field type outside a swap, read one field" n #(loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (nn (->Gadget i "g"))))) acc)))
  (row "construct a four-field type holding another, read one field" n #(loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (nn (->Widget i 1.5 "one" g))))) acc))))
(println "DONE")
