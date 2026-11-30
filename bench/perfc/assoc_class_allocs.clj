;; assoc_class_allocs — wave 8, P1 part 2: blocks claimed per class by 1,000 single-key assocs onto a 3-key map, and by
;; 1,000 2-key literals (each class's :allocs from start/stop-alloc-tracking). No Java interop.
;;   VS_ENGINE=wasmtime VS_MESH_RUN_CACHE_SKIP=1 VALUESCRIPT_PATH=<pair> … /home/user/bin/probe bin/vs run bench/perfc/assoc_class_allocs.clj
(ns perfc.assoc-class-allocs)
(defn by-class [f]
  (start-alloc-tracking)
  (f)
  (into (sorted-map) (keep (fn [r] (when (pos? (:allocs r)) [(:cls r) (:allocs r)])) (stop-alloc-tracking))))
(defn lit2 [i] {:a i :b i})
(let [m {:a 1 :b 2 :c 3}]
  (println "ASSOC 1000 single-key assocs, claims by class:" (by-class #(dotimes [i 1000] (assoc m :d i))))
  (println "LIT2 1000 2-key literals, claims by class:" (by-class #(dotimes [i 1000] (lit2 i)))))
