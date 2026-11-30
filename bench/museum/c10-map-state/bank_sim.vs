(ns museum.bank-sim)
;; c10 small maps as state: an account simulated over n transactions; the loop carries a 5-key map updated with
;; assoc / update each step (escape analysis: the map never leaves the loop until the end).
;; args: <n>

(defn apply-tx [acct amount]
  (let [bal (+ (:balance acct) amount)]
    (cond-> (assoc acct :balance bal)
      (pos? amount) (update :deposits + amount)
      (neg? amount) (update :withdrawals - amount)
      (neg? bal) (update :overdrafts inc)
      (> bal (:high acct)) (assoc :high bal))))

(defn run [n]
  (loop [i 0 acct {:balance 0 :deposits 0 :withdrawals 0 :overdrafts 0 :high 0}]
    (if (< i n)
      (recur (inc i) (apply-tx acct (- (mod (* i 7919) 2003) 1000)))
      (into (sorted-map) acct))))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
