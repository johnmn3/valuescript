;; xxh3_ws_allocs — wave 8, THE KEYWORD PROBE: class-5 (128-B) blocks claimed by 1,000 keyword lookups, per key length
;; (xxh3_128's per-call workspace was one class-5 claim a hash before the change). No Java interop.
;;   VS_ENGINE=wasmtime VS_MESH_RUN_CACHE_SKIP=1 VALUESCRIPT_PATH=<pair> … /home/user/bin/probe bin/vs run bench/perfc/xxh3_ws_allocs.clj
(ns perfc.xxh3-ws-allocs)
(defn class5-allocs [f]
  (start-alloc-tracking)
  (f)
  (let [rows (stop-alloc-tracking)]
    (reduce + 0 (map :allocs (filter #(= 5 (:cls %)) rows)))))
(let [m {:a 1 :bb 2 :name 3 :a-longer-keyword-name 4}]
  (doseq [k [:a :bb :name :a-longer-keyword-name]]
    (println "ALLOCS" k "class-5 over 1000 lookups:" (class5-allocs #(dotimes [_ 1000] (get m k))))))
