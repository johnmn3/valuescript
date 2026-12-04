(ns museum.swap-stats
  (:require [clojure.java.io :as io]
            [clojure.string :as str]))
;; c05 disk -> atom: a sales CSV streamed (line-seq) into an atom of region -> {:n :units :lo :hi} via
;; swap! update-in, plus a global row counter atom.
;; args: <input-file>

(def stats (atom {}))
(def rows (atom 0))

(defn record! [[region _ qty cents]]
  (let [qty (parse-long qty) cents (parse-long cents)]
    (swap! rows inc)
    (swap! stats update region
           (fn [s] (if s
                     (-> s (update :n inc) (update :units + qty) (update :lo min cents) (update :hi max cents))
                     {:n 1 :units qty :lo cents :hi cents})))))

(defn run [in]
  (with-open [r (io/reader in)]
    (doseq [line (line-seq r)]
      (record! (str/split line #","))))
  @rows)

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[units allocs ns] (measure #(run (first *command-line-args*)))]
  (doseq [[region {:keys [n units lo hi]}] (sort-by key @stats)]
    (println region n units lo hi))
  (println "#museum units" units "allocs" allocs "ns" ns))
