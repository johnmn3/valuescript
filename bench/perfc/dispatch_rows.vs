;; dispatch_rows — Perf-C, wave 8: what ONE automatic split costs, and from which source size it pays.
;; Four reduce sites over a vector of n elements, each run in a loop of `reps` calls (~200,000 elements a timed run,
;; at most 1,000 calls); 2 warm-ups, 5 timed runs, median and minimum. Run it twice and compare a row at the same n:
;;   VS_ENGINE=wasmtime VS_MESH_RUN_CACHE_SKIP=1 bin/vs run --max-threads 4 bench/perfc/dispatch_rows.vs
;;   VS_ENGINE=wasmtime VS_MESH_RUN_CACHE_SKIP=1 bin/vs run --max-threads 1 bench/perfc/dispatch_rows.vs
;; Sizes: the arguments, else 2 … 65,536. VS_PAR=0 (a compile-time switch) leaves each site to C9 or F1.
;; spawned/call (the kernel's dispatch counter) says whether the site split. The cost of a split is
;; ns/call at W workers minus ns/call at 1 worker, at an n where the site splits.
(ns perfc.dispatch-rows)

(defn f [x] (+ x 3))

;; a chain of core fns: PAR calls it core-only
(defn core-loop [v reps] (loop [i 0 acc 0] (if (< i reps) (recur (inc i) (+ acc (reduce + 0 (map inc v)))) acc)))
;; a chain that calls a user fn: PAR calls it heavy
(defn heavy-loop [v reps] (loop [i 0 acc 0] (if (< i reps) (recur (inc i) (+ acc (reduce + 0 (map f v)))) acc)))
;; no step: C9's site
(defn plain-loop [v reps] (loop [i 0 acc 0] (if (< i reps) (recur (inc i) (+ acc (reduce + 0 v))) acc)))
;; auto_par_scan_test's bit-and check
(defn bitand-loop [v reps] (loop [i 0 acc 0] (if (< i reps) (recur (inc i) (+ acc (reduce bit-and -1 (map inc v)))) acc)))

(defn med [xs] (nth (vec (sort xs)) (quot (count xs) 2)))

(defn row [nm n reps g]
  (g) (g)
  (js/kr.par_reset)
  (let [ts (loop [i 0 a []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj a (- t1 t0))))
               a))
        sp (js/kr.par_spawned)
        r (g)]
    (println "ROW" nm "n" n "reps" reps
             "ns/call-med" (/ (double (med ts)) reps) "ns/call-min" (/ (double (apply min ts)) reps)
             "ns/el-med" (/ (double (med ts)) (* reps n))
             "spawned/call" (/ (double sp) (* 5 reps)) "answer" r)))

(println "workers" (vs.core/prog--available-processors--0))
(loop [ns (if (seq *command-line-args*) (mapv parse-long *command-line-args*) [2 8 64 256 1000 4096 16384 65536])]
  (when (seq ns)
    (let [n (first ns)
          v (vec (range n))
          reps (max 1 (min 1000 (quot 200000 n)))]
      (row "core-chain" n reps (fn [] (core-loop v reps)))
      (row "heavy-chain" n reps (fn [] (heavy-loop v reps)))
      (row "plain" n reps (fn [] (plain-loop v reps)))
      (row "bit-and-chain" n reps (fn [] (bitand-loop v reps))))
    (recur (rest ns))))
(println "DONE")
