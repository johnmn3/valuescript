(ns vs.tool.cc-wasm-bench
  "cc-wasm-bench <label> <runs> <before-argv-file|-> -- <argv...> — R8's measurement receipts: runs <argv> <runs> times
   (after `before`, a file of one argv a line — each run once before every timed run, untimed: a cold-start reset such
   as removing an output), each through vs.host proc-run with its output to <label>.<i>.log, and prints one TSV line a
   run: label, run, wall ms, exit, load1 (from /proc/loadavg), then min / median / max. No bash, no python."
  {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.host :as h]))

(defn- load1 []
  (let [r (wasi/path-read "/proc/loadavg")]
    (if (string? r) (first (str/split r #" ")) "unreadable")))

(defn- befores [path]
  (if (= path "-")
    []
    (let [r (wasi/path-read path)]
      (->> (str/split-lines (if (string? r) r ""))
           (remove str/blank?)
           (map #(str/split (str/trim %) #" +"))
           vec))))

(defn run
  [[label runs before sep & argv]]
  (if (not= sep "--")
    (do (println "usage: cc-wasm-bench <label> <runs> <before-file|-> -- <argv...>") 2)
    (let [n (parse-long runs)
          pre (befores before)
          ms (loop [i 1 acc []]
               (if (> i n)
                 acc
                 (do (doseq [b pre] (h/proc-run b {:out :null :err :null}))
                     (let [l (load1)
                           t0 (System/currentTimeMillis)
                           r (h/proc-run (vec argv) {:out :file :out-file (str label "." i ".log")
                                                     :err :file :err-file (str label "." i ".log")})
                           dt (- (System/currentTimeMillis) t0)]
                       (println (str/join "\t" [label i dt (:exit r) l]))
                       (recur (inc i) (conj acc dt))))))
          s (vec (sort ms))]
      (println (str/join "\t" [label "min/median/max" (first s) (nth s (quot (count s) 2)) (peek s)]))
      0)))

(System/exit (run (vec *command-line-args*)))
