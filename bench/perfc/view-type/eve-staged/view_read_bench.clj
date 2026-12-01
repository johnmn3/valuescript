(ns ev.bench2
  (:require [eve.alpha :as e] [eve.deftype :as edt]))
(defprotocol IW (total [this]) (nn [this]) (lbl [this]) (prt [this]))
(edt/deftype Gadget [^:int32 k note] IW (total [_] k) (nn [_] k) (lbl [_] note) (prt [_] nil))
(edt/deftype Widget [^:int32 n ^:float64 score label ^:Gadget part]
  IW (total [_] (+ n score)) (nn [_] n) (lbl [_] label) (prt [_] part))
(def tmx (java.lang.management.ManagementFactory/getThreadMXBean))
(defn alloc [] (.getThreadAllocatedBytes ^com.sun.management.ThreadMXBean tmx (.getId (Thread/currentThread))))
(defn row [nm n f]
  (dotimes [_ 12] (f))
  (let [ts (vec (for [_ (range 9)] (let [t0 (System/nanoTime) _ (f) t1 (System/nanoTime)] (- t1 t0))))
        a0 (alloc) _ (f) a1 (alloc)]
    (println "ROW" nm "ns" (format "%.1f" (/ (double (nth (sort ts) 4)) n)) "bytes" (format "%.1f" (/ (double (- a1 a0)) n)))))
(let [n 200000 a (e/atom nil)]
  (swap! a (fn [_] (->Widget 3 1.5 "three" (->Gadget 10 "g1"))))
  (let [w @a]
    (println "CLASS" (.getSimpleName (class w)))
    (row "primitive field of a value read out of an atom (nn w)" n #(loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (nn w)))) acc)))
    (row "serialized field of the same (lbl w)" n #(loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (.length ^String (lbl w)))) acc)))
    (row "reference field of the same (prt w)" n #(loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (prt w)) acc (inc acc))) acc)))
    (row "a field of the referenced value (nn (prt w))" n #(loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (nn (prt w))))) acc)))))
(println "DONE")
