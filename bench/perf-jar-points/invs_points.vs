(ns perf.invs-points
  "TD-8 PERF probe, scoreboard row 16 (the in-VS jar execution point). One process runs the jar's leg through
   vs.toolchain.invs-runner/run-jar! (open, admit, instantiate under the caps.edn grant, then run export _start
   on the :vs-interp-standin engine) RUNS+1 times. Rep 0 is the process's first run (COLD). Reps 1..RUNS are WARM.
   Every rep's stdout must equal rep 0's. A leg outside the stand-in's slice is refused by opcode; the probe
   prints that refusal as a REACH line, and that line carries no timing.
     args: <jar path> <runs>
     compile:  bin/vs compile bench/perf-jar-points/invs_points.vs -o <x.wasm>
     run:      wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 \\
                 --env PWD=$PWD --dir /::/ <x.wasm> <jar> <runs>"
  {:vs/lang true}
  (:require [vs.toolchain.invs-runner :as run]))

(def ^:private pwd (or (System/getenv "PWD") "/"))
(defn- abs-path [p] (if (and (> (count p) 0) (= (.charCodeAt p 0) 47)) p (str pwd "/" p)))
(defn- med [v] (let [s (vec (sort v)) n (count s)]
                 (if (odd? n) (nth s (quot n 2)) (/ (+ (nth s (dec (quot n 2))) (nth s (quot n 2))) 2.0))))
(defn- ms [t] (/ (double t) 1000000.0))

(let [jar (first *command-line-args*)
      runs (parse-long (second *command-line-args*))
      j (wasi/path-read (abs-path jar))]
  (when (number? j) (println "REFUSED cannot read jar" jar) (System/exit 1))
  (try
    (let [ts (loop [i 0 acc []]
               (if (<= i runs)
                 (let [t0 (System/nanoTime) r (run/run-jar! j :vs "_start") t1 (System/nanoTime)]
                   (recur (inc i) (conj acc {:ms (ms (- t1 t0)) :stdout (:stdout r) :engine (:engine r)})))
                 acc))
          out0 (:stdout (first ts))
          warm (vec (map :ms (rest ts)))]
      (doseq [[i t] (map vector (range) ts)]
        (println "REP" i "ms" (:ms t) "stdout" (pr-str (:stdout t))))
      (when-not (every? (fn [t] (= out0 (:stdout t))) ts)
        (println "MISMATCH stdout differs between reps") (System/exit 1))
      (println "ROW invs-cold" (pr-str out0) "engine" (:engine (first ts)) "ms" (:ms (first ts)))
      (println "ROW invs-warm" (pr-str out0) "med" (med warm) "min" (apply min warm) "max" (apply max warm)
               "n" (count warm)))
    (catch Exception e
      (println "REACH refused" (pr-str (:type (ex-data e))) (ex-message e))
      (System/exit 3))))
