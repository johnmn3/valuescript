(ns museum.map-loop-state)
;; c17 maps as loop state: a bouncing ball whose state {:x :y :vx :vy :bounces} is a map rebuilt with assoc / update
;; every step. Nothing outside the loop ever sees an intermediate map (scalar replacement candidate).
;; args: <n>

(defn step [{:keys [x y vx vy] :as s}]
  (let [vy (- vy 0.05) nx (+ x vx) ny (+ y vy)]
    (if (neg? ny)
      (-> s (assoc :x nx :y (- ny) :vx vx :vy (* -0.95 vy)) (update :bounces inc))
      (assoc s :x nx :y ny :vy vy))))

(defn run [n]
  (loop [i 0 s {:x 0.0 :y 50.0 :vx 0.5 :vy 0.0 :bounces 0}]
    (if (< i n)
      (recur (inc i) (step s))
      [(format "%.6f" (:x s)) (format "%.6f" (:y s)) (:bounces s)])))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
