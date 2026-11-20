(ns k8proxy
  (:require [vs.memstat :as m]))

;; K8 (a) on the INSTALLED pair: each loop of u2/k8/fnval_lap.vs beside its AFTER PROXY — the same work with the rung op
;; let-bound, which the installed emitter already lowers the way the K8 fix lowers the op in place (raw, its answer boxed
;; once at the read: jit_wasm.vs w5-emit-box-local). The proxy's lap is the measured basis of the fix's bars.
;; Block sizes by class: [4 8 16 32 64 128 288 576 832 1088 1600 2112 3200 4224 10240 0].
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
(defn call-small [f n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f (bit-and i 63) 1)) acc)))
(defn call-small-proxy [f n] (loop [i 0 acc 0] (if (< i n) (let [m (bit-and i 63)] (recur (inc i) (f m 1))) acc)))
(defn call-big [f n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f acc (inc i))) acc)))
(defn call-big-proxy [f n] (loop [i 0 acc 0] (if (< i n) (let [j (inc i)] (recur j (f acc j))) acc)))
(defn call-even [f n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (even? i) (f acc (inc i)) acc)) acc)))
(defn call-even-proxy [f n] (loop [i 0 acc 0] (if (< i n) (let [j (inc i)] (recur j (if (even? i) (f acc j) acc))) acc)))

(m/lap!)
(doseq [n [1000000 1000000]]
  (println "SIZE" n)
  (println "ANS" (shape "call-small(+)" n (fn [n] (call-small + n))) (shape "call-small-proxy(+)" n (fn [n] (call-small-proxy + n))))
  (println "ANS" (shape "call-big(+)" n (fn [n] (call-big + n))) (shape "call-big-proxy(+)" n (fn [n] (call-big-proxy + n))))
  (println "ANS" (shape "loop-fnval(+,even)" n (fn [n] (call-even + n))) (shape "loop-fnval-proxy(+,even)" n (fn [n] (call-even-proxy + n)))))
(println "DONE")
