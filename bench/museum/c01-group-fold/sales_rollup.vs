(ns museum.sales-rollup
  (:require [clojure.string :as str]))
;; c01 group-by fold, not 1BRC: a CSV sales log "region,product,qty,cents" rolled up per region into a small map
;; {:orders :units :revenue :max} with update + fnil, then per (region, product) revenue for the top products.
;; args: <input-file>

(defn parse-sale [line]
  (let [[region product qty cents] (str/split line #",")]
    {:region region :product product :qty (parse-long qty) :cents (parse-long cents)}))

(defn add-sale [acc {:keys [region product qty cents]}]
  (let [rev (* qty cents)]
    (-> acc
        (update-in [:regions region] (fnil (fn [m] (-> m
                                                       (update :orders inc)
                                                       (update :units + qty)
                                                       (update :revenue + rev)
                                                       (update :max max rev)))
                                           {:orders 0 :units 0 :revenue 0 :max 0}))
        (update-in [:products product] (fnil + 0) rev))))

(defn run [file]
  (let [lines (str/split-lines (slurp file))]
    [(count lines) (reduce add-sale {} (map parse-sale lines))]))

(defn report [{:keys [regions products]}]
  (doseq [[r {:keys [orders units revenue max]}] (sort-by key regions)]
    (println r orders units revenue max))
  (doseq [[p rev] (take 10 (sort-by (fn [[p rev]] [(- rev) p]) products))]
    (println "top" p rev)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[[units acc] allocs ns] (measure #(run (first *command-line-args*)))]
  (report acc)
  (println "#museum units" units "allocs" allocs "ns" ns))
