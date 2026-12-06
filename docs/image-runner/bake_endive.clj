(ns vs.spike.bake-endive
  "JIT bake-off leg (e): endive's MachineFactoryCompiler over core's record fn.wasm files, per-record compile ms (no cache, no
   instantiation). usage: <tree-dir> <manifest> [N]   (parse and compile are timed apart; a module endive refuses is counted)"
  (:import [run.endive.wasm Parser]
           [run.endive.compiler MachineFactoryCompiler]
           [java.nio.file Files Path]))
(defn- ms [t0] (/ (- (System/nanoTime) t0) 1e6))
(defn bench [jit? files]
  (doseq [f files]
    (let [b (Files/readAllBytes (Path/of f (into-array String [])))
          run (fn [] (let [t0 (System/nanoTime) m (Parser/parse b)
                           fac (when jit? (-> (MachineFactoryCompiler/builder m) .compile))
                           t1 (System/nanoTime)
                           bld (run.endive.runtime.Instance/builder m)
                           inst (.build (if jit? (.withMachineFactory bld fac) bld))
                           t2 (System/nanoTime)]
                       (.apply (.export inst "_start") (long-array 0))
                       [(ms t0) (/ (- t1 t0) 1e6) (/ (- t2 t1) 1e6) (ms t2)]))
          rs (vec (repeatedly 4 run))
          f1 (fn [i] (mapv #(format "%.0f" (double (nth % i))) rs))]
      (println (format "ENDIVE-BENCH %s %s: parse+compile ms %s · build %s · _start %s · total %s" (if jit? "jit" "interp") (last (clojure.string/split f #"/"))
                       (f1 1) (f1 2) (f1 3) (f1 0))))))

(defn -main [tree manifest & [n]]
  (when (= tree "bench") (bench (= manifest "jit") (clojure.string/split n #",")) (System/exit 0))
  (let [paths (->> (clojure.string/split-lines (slurp manifest)) (keep #(first (clojure.string/split % #" "))) (take (if n (Long/parseLong n) 100000)) vec)
        t0 (System/nanoTime)
        res (mapv (fn [p]
                    (let [b (Files/readAllBytes (Path/of (str tree "/" p) (into-array String [])))
                          t1 (System/nanoTime)
                          m (try (Parser/parse b) (catch Throwable e nil))
                          tp (ms t1) t2 (System/nanoTime)
                          ok (when m (try (-> (MachineFactoryCompiler/builder m) .compile) true (catch Throwable e (println "COMPILE-FAIL" p (.getMessage e)) false)))]
                      [(alength b) tp (ms t2) (boolean ok)]))
                  paths)
        tot (ms t0) cs (map #(nth % 2) res) ps (map second res)
        sorted (vec (sort cs))]
    (println (format "ENDIVE-JIT records %d · compiled %d · parse total %.0f ms · compile total %.0f ms (%.2f ms/rec, median %.2f, p90 %.2f) · wall %.0f ms · bytes %d"
                     (count res) (count (filter #(nth % 3) res)) (reduce + ps) (reduce + cs) (/ (reduce + cs) (count res)) (nth sorted (quot (count sorted) 2)) (nth sorted (long (* 0.9 (count sorted)))) tot (reduce + (map first res))))
    (System/exit 0)))
