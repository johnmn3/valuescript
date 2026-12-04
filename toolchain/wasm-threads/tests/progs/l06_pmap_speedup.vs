(ns l06-pmap-speedup
  "L06 C10 (mesh leg): the engine's own speedup bar. Mode `pmap`
   runs (pmap cpu-burn (range 10000)), mode `pipeline` (=>> (range 10000) (map cpu-burn) (filter odd?) (vec)); each
   prints `l06-c10 <mode> checksum=<sum>` (identical across the serial and every worker count, else the run is
   INVALID) and `l06-c10 spawned=<k>` (>= 2 under the mesh, else a \"parallel\" run that dispatched nothing is INVALID,
   not a slow PASS). cpu-burn is the first round's fixture (pmap-cpu-bound-speedup-test.vs:23-24). The harness
   (run.py l06-c10-engine-speedup) times the whole run: serial = the untransformed module under plain wasmtime,
   parallel at --workers 1 2 4, medians of 3, the 1-minute load below 1.0 before each run or INVALID.")

(defn cpu-burn [x] (reduce + (map (fn [i] (* i x)) (range 200))))

(def mode (first *command-line-args*))

(js/kr.par_reset)
(if (= mode "pipeline")
  (println (str "l06-c10 pipeline checksum=" (reduce + (=>> (range 10000) (map cpu-burn) (filter odd?) (vec)))))
  (println (str "l06-c10 pmap checksum=" (reduce + (pmap cpu-burn (range 10000))))))
(println (str "l06-c10 spawned=" (js/kr.par_spawned)))
