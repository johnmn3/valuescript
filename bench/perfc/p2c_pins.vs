;; p2c_pins — perf-C (2026-11-30): the allocation counts test/vs/vector_door_test.vs pins, printed (a failed `is` prints its
;; form, not its numbers), and the processor count the program sees.
;;   VS_ENGINE=wasmtime VS_MESH_RUN_CACHE_SKIP=1 [VALUESCRIPT_PATH=<pair>] bin/vs run --max-threads 1 bench/perfc/p2c_pins.vs
(defn sum [v] (reduce + 0 v))
(defn sum-inc [v] (reduce + 0 (map inc v)))
(defn sum-let [n] (let [v (vec (range n))] (reduce + 0 v)))
(defn sum-inc-let [n] (let [v (vec (range n))] (reduce + 0 (map inc v))))
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(let [v1 (vec (range 1000)) v2 (vec (range 2000)) v40 (vec (range 40000))]
  (println "PIN procs" (vs.core/prog--available-processors--0))
  (println "PIN sum-1000" (allocs (fn [] (sum v1))))
  (println "PIN sum-inc-1000" (allocs (fn [] (sum-inc v1))))
  (println "PIN sum-2000" (allocs (fn [] (sum v2))))
  (println "PIN sum-40000" (allocs (fn [] (sum v40))))
  (println "PIN build-1000" (allocs (fn [] (count (vec (range 1000))))))
  (println "PIN sum-let-1000" (allocs (fn [] (sum-let 1000))))
  (println "PIN sum-inc-let-1000" (allocs (fn [] (sum-inc-let 1000))))
  (println "DONE"))
