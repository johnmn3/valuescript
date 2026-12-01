(ns vs.host.native-rows
  "TD-9 PERF harness for Perf-C scoreboard rows 5, 9 and 15, the native-host rows. Each subcommand runs in its own JVM.

     clojure -M:native-rows machine
         one line each, read firsthand: cores, CPU model, MemTotal, uptime/load, commit, java, wasmtime, and
         whether the native front and the embedder are built
     clojure -M:native-rows spawn <reps> <cwd> [--env K=V]… [--keep <prefix>]… -- <argv…>
         runs argv reps times as separate child processes, one after another. For each rep it prints load1
         before and after, the wall-clock ms and the exit code, plus every child stdout line that starts with a
         kept prefix (default ROW, LINK-LATENCY, LL-STAT, LL-MACHINE).
         Every 100 ms it samples the child's whole process tree (ProcessHandle descendants) and reads Threads:
         from /proc/<pid>/status. The THREADS line gives the peak total, the peak per command name, and the
         number of samples. Ends with a SUMMARY line: median, min, max of wall.

   Times are System/nanoTime wall-clock, ms. load1 is read from /proc/loadavg."
  (:require [clojure.string :as str])
  (:import [java.io File]
           [java.lang ProcessHandle]
           [java.nio.file Files Path]))

(set! *warn-on-reflection* true)

(defn- p ^Path [^String s] (Path/of s (into-array String [])))
(defn- rd [^String s] (try (String. (Files/readAllBytes (p s)) "UTF-8") (catch Exception _ nil)))
(defn- load1 [] (first (str/split (str/trim (rd "/proc/loadavg")) #"\s+")))
(defn- ms [t0 t1] (/ (double (- t1 t0)) 1e6))
(defn- med [v] (let [s (vec (sort v)) n (count s)]
                 (if (odd? n) (nth s (quot n 2)) (/ (+ (nth s (dec (quot n 2))) (nth s (quot n 2))) 2.0))))
(defn- f1 [x] (format "%.1f" (double x)))

(defn- sh-out [& argv]
  (try
    (let [pr (.start (doto (ProcessBuilder. ^java.util.List (vec argv)) (.redirectErrorStream true)))
          o (slurp (.getInputStream pr))]
      (.waitFor pr) (str/trim o))
    (catch Exception e (str "unavailable: " (.getMessage e)))))

(defn machine []
  (let [cpu (rd "/proc/cpuinfo")]
    (println "MACHINE host" (str/trim (rd "/proc/sys/kernel/hostname")))
    (println "MACHINE cores" (count (re-seq #"(?m)^processor\s*:" cpu)) "(/proc/cpuinfo processors)")
    (println "MACHINE cpu" (second (re-find #"(?m)^model name\s*:\s*(.*)$" cpu)))
    (println "MACHINE mem" (second (re-find #"(?m)^MemTotal:\s*(.*)$" (rd "/proc/meminfo"))))
    (println "MACHINE uptime" (sh-out "uptime"))
    (println "MACHINE commit" (sh-out "git" "rev-parse" "HEAD"))
    (println "MACHINE java" (System/getProperty "java.vm.version"))
    (println "MACHINE wasmtime" (sh-out "wasmtime" "--version"))
    (doseq [f ["../../spike/chicory-selfhost/aot/out/vs" "../../spike/chicory-selfhost/aot/out/vs-aot"
               "../../term/hosts/c/vs-embed"]]
      (println "MACHINE built" f (.canExecute (File. ^String f))))))

(defn- tree-threads
  "{comm threads} summed over the live process tree rooted at handle h (the root included)"
  [^ProcessHandle h]
  (let [hs (cons h (iterator-seq (.iterator (.descendants h))))]
    (reduce (fn [m ^ProcessHandle x]
              (let [st (rd (str "/proc/" (.pid x) "/status"))
                    nm (and st (second (re-find #"(?m)^Name:\s*(.*)$" st)))
                    th (and st (some-> (re-find #"(?m)^Threads:\s*(\d+)$" st) second parse-long))]
                (if th (update m nm (fnil + 0) th) m)))
            {} hs)))

(defn spawn [reps cwd envs keeps argv]
  (println "SPAWN cwd" cwd)
  (println "SPAWN env" (str/join " " envs))
  (println "SPAWN argv" (str/join " " argv))
  (let [walls
        (vec (for [i (range reps)]
               (let [l0 (load1)
                     pb (doto (ProcessBuilder. ^java.util.List (vec argv)) (.directory (File. ^String cwd)))
                     _ (doseq [e envs] (let [[k v] (str/split e #"=" 2)] (.put (.environment pb) k v)))
                     _ (.redirectError pb (java.lang.ProcessBuilder$Redirect/appendTo (File. "/dev/null")))
                     t0 (System/nanoTime)
                     pr (.start pb)
                     peak (atom {:total 0 :by {} :n 0})
                     sampler (future
                               (while (.isAlive pr)
                                 (let [m (tree-threads (.toHandle pr)) tot (reduce + 0 (vals m))]
                                   (swap! peak (fn [s] {:total (max (:total s) tot)
                                                        :by (merge-with max (:by s) m)
                                                        :n (inc (:n s))})))
                                 (Thread/sleep 100)))
                     o (slurp (.getInputStream pr))
                     code (.waitFor pr)
                     t1 (System/nanoTime)
                     _ (deref sampler 2000 nil)
                     l1 (load1)]
                 (println "REP" i "load1-start" l0 "load1-end" l1 "wall-ms" (f1 (ms t0 t1)) "exit" code)
                 (println "  THREADS peak-total" (:total @peak) "peak-by-name" (pr-str (into (sorted-map) (:by @peak)))
                          "samples" (:n @peak))
                 (doseq [ln (str/split-lines o) :when (some #(str/starts-with? ln %) keeps)] (println "  " ln))
                 (ms t0 t1))))]
    (println "SUMMARY wall-ms median" (f1 (med walls)) "min" (f1 (apply min walls)) "max" (f1 (apply max walls))
             "n" (count walls))))

(defn -main [& args]
  (let [[cmd & r] args]
    (case cmd
      "machine" (machine)
      "spawn" (let [[n cwd & more] r]
                (loop [xs more envs [] keeps []]
                  (let [[a b & rest*] xs]
                    (cond (= a "--env") (recur rest* (conj envs b) keeps)
                          (= a "--keep") (recur rest* envs (conj keeps b))
                          (= a "--") (spawn (parse-long n) cwd envs
                                            (if (seq keeps) keeps ["ROW" "LINK-LATENCY" "LL-STAT" "LL-MACHINE"])
                                            (vec (rest xs)))
                          :else (throw (ex-info "usage: spawn <reps> <cwd> [--env K=V]… [--keep p]… -- argv…" {}))))))
      (do (binding [*out* *err*] (println "usage: native-rows machine|spawn …")) (System/exit 2)))
    (shutdown-agents)
    (System/exit 0)))
