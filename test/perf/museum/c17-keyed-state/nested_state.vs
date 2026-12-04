(ns museum.nested-state)
;; c17 maps as loop state, nested: a two-player game whose state {:turn :scores {:a :b} :streak} is updated with
;; update-in / assoc-in each round.
;; args: <n>

(defn round [s i]
  (let [p (if (even? (:turn s)) :a :b)
        pts (mod (* i 7919) 7)]
    (cond-> (-> s (update :turn inc) (update-in [:scores p] + pts))
      (zero? pts) (assoc :streak 0)
      (pos? pts) (update :streak inc)
      (> (:streak s) (get-in s [:best])) (assoc-in [:best] (:streak s)))))

(defn run [n]
  (let [s (reduce round {:turn 0 :scores {:a 0 :b 0} :streak 0 :best 0} (range n))]
    [(:scores s) (:best s)]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
