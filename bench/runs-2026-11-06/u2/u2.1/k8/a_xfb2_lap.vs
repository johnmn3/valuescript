(ns k8xfb2
  (:require [vs.memstat :as m]))

;; K8's failing command, its own form: bench/xf/xf_bench2.vs v-loop-fnval (`(let [f +] …)`, a let-bound fn value), beside the
;; after proxy (the rung op let-bound: what the K8 fix emits in place). Lapped at 10^6, twice, on the installed pair.
(defn lap-line [label n t lap]
  (let [nz (filterv (fn [c] (or (pos? (nth lap c)) (pos? (nth lap (+ 16 c))))) (range 16))
        parts (mapv (fn [c] (str "c" c "=" (nth lap c) "/" (nth lap (+ 16 c)))) nz)
        ab (m/lap-bytes lap)]
    (println (str "ROW " label " n=" n " ns_per_iter=" (long (/ (* t 1000000.0) n))
                  " allocB_per_iter=" (/ (long (* 100 (/ (nth ab 0) n))) 100.0)
                  " classes(allocs/frees)=" (apply str (interpose " " parts))))))
(defn shape [label n f]
  (m/lap!)
  (let [t0 (System/nanoTime) r (f n) t (/ (- (System/nanoTime) t0) 1000000.0) lap (m/lap!)]
    (lap-line label n t lap) r))
(defn v-loop-fnval [n]
  (let [f +]
    (loop [i 0 acc 0]
      (if (< i n) (recur (inc i) (if (even? i) (f acc (inc i)) acc)) acc))))
(defn v-loop-fnval-proxy [n]
  (let [f +]
    (loop [i 0 acc 0]
      (if (< i n) (let [j (inc i)] (recur j (if (even? i) (f acc j) acc))) acc))))
(m/lap!)
(doseq [n [1000000 1000000]]
  (println "ANS" (shape "v-loop-fnval" n v-loop-fnval) (shape "v-loop-fnval-proxy" n v-loop-fnval-proxy)))
(println "DONE")
