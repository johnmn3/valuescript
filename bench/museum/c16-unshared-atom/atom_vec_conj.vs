(ns museum.atom-vec-conj)
;; c16 swap! on an unshared atom: a vector atom grown by swap! conj while scanning, plus a reset! of a "last seen"
;; atom; both are local, so both could be in-place (transient) updates.
;; args: <n>

(defn run [n]
  (let [hits (atom []) last-seen (atom nil)]
    (doseq [i (range n)]
      (let [x (mod (* i 2654435761) 1000003)]
        (when (< (mod x 100) 3) (swap! hits conj x))
        (reset! last-seen x)))
    [(count @hits) (reduce + @hits) @last-seen]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
