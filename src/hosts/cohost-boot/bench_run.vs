;; src/hosts/cohost-boot/bench_run.vs — the compiled bench's driver (docs/cohost-in-vs/PLAN.md K5), joined by the rig after the
;; two sides into .work/cohost-boot/bench_aot.vs: cohost-bench.stock (cohost.bench's cases as cohost's loader rewrote them,
;; over cohost.core — bench-emit) and cohost-bench.host (the same text over VS's own core). Both are compiled; nothing is
;; evaluated at run time. Each case is measured as cohost.bench measures it: one cold call, warm-up, then calls until
;; at least 3 are taken and the budget is spent; the number is the median call. A case whose two sides answer
;; differently is reported as differing, not timed into the geomean.
(ns cohost-bench.run
  (:require [cohost-bench.host :as h]
            [cohost-bench.stock :as s]))

(defn now-ms [] (/ (double (System/nanoTime)) 1000000.0))

(defn median [xs]
  (let [v (vec (sort xs)) n (count v)]
    (if (odd? n) (nth v (quot n 2)) (/ (+ (nth v (dec (quot n 2))) (nth v (quot n 2))) 2.0))))

(defn measure [f]
  (let [t0 (now-ms) v (f) cold (- (now-ms) t0)]
    (loop [] (when (< (- (now-ms) t0) 300.0) (f) (recur)))
    (loop [samples [] spent 0.0]
      (if (or (>= (count samples) 500) (and (>= (count samples) 3) (>= spent 700.0)))
        {:value v :cold cold :median (median samples) :runs (count samples)}
        (let [a (now-ms) _ (f) d (- (now-ms) a)] (recur (conj samples d) (+ spent d)))))))

(defn side [f] (try (measure f) (catch :default e {:error (str (ex-message e))})))

(defn fmt [x] (if (number? x) (str (/ (Math/round (* 1000.0 x)) 1000.0)) "-"))

(let [rows (mapv (fn [[id label hf] [sid _ sf]]
                   (let [hm (side hf) sm (side sf)
                         same? (and (not (:error hm)) (not (:error sm)) (= sid id) (= (:value hm) (:value sm)))
                         ratio (when (and same? (pos? (:median hm))) (/ (:median sm) (:median hm)))]
                     (println "BENCH:" (name id) "· host" (fmt (:median hm)) "ms ·" "stock" (fmt (:median sm)) "ms ·"
                              (if ratio (str "stock/host " (fmt ratio)) (str "not timed: " (or (:error hm) (:error sm) "the sides differ")))
                              "· runs" (:runs hm) "/" (:runs sm))
                     {:id id :ratio ratio}))
                 h/cases s/cases)
      rs (keep :ratio rows)
      g (when (seq rs) (Math/exp (/ (reduce + (map (fn [r] (Math/log r)) rs)) (count rs))))]
  (println "BENCH: geomean stock/host" (fmt g) "over" (count rs) "of" (count rows) "cases (both sides compiled)")
  (println "REPL: bench done"))
