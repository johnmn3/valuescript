(ns vs.host.jar-points
  "TD-8 PERF harness, scoreboard rows 16–18 (jar execution points). Each subcommand runs in its own JVM process.

     clojure -M:jar-points machine
         one line each: cores, CPU model, MemTotal, uptime/load, commit, java, wasmtime (read firsthand)
     clojure -M:jar-points pack <leg.wasm> <ns> <label> <template.jar> <out.jar>
         a vs_wasm_jar of the same shape as the template (META-INF/vs/caps.edn + vs/<ns>.vs.leg, STORED, fixed
         1980-02-01 mtime): the template's caps.edn with label and ns substituted, and the leg replaced
     clojure -M:jar-points spawn <reps> <cwd> -- <argv…>
         runs argv reps times as separate child processes, one after another. For each rep it prints load1
         before and after, the wall-clock ms, the exit code, the stdout sha256, the first stdout line, and every
         ROW line the child printed. Then a SUMMARY line: median, min, max.
     clojure -M:jar-points jvm <jar> <leg> <cache-root> <reps>
         the JVM point in one process through the W7-B JIT cache (vs.host.endive-jit/run-jar, --run-export
         _start). cache-root must not exist yet. Rep 0 runs against the empty cache (a MISS: endive compiles the
         module and the artifact is recorded). Reps 1..reps-1 are HITs: the artifact is served from the cache and
         nothing is compiled. Every rep's stdout must equal rep 0's. Prints ROW lines (median, min–max of the hits).

   Times are System/nanoTime wall-clock, ms. load1 is read from /proc/loadavg."
  (:require [clojure.string :as str]
            [vs.host.endive-jit :as jit])
  (:import [java.io ByteArrayOutputStream File]
           [java.nio.file Files Path]
           [java.security MessageDigest]
           [java.util.zip CRC32 ZipEntry ZipInputStream ZipOutputStream]))

(set! *warn-on-reflection* true)

(defn- p ^Path [^String s] (Path/of s (into-array String [])))
(defn- slurp-bytes ^bytes [^String s] (Files/readAllBytes (p s)))
(defn- hex [^bytes b] (apply str (map (fn [x] (format "%02x" (bit-and (int x) 255))) b)))
(defn- sha ^String [^bytes b] (hex (.digest (MessageDigest/getInstance "SHA-256") b)))
(defn- ms [t0 t1] (/ (double (- t1 t0)) 1e6))
(defn load1 [] (first (str/split (str/trim (String. (slurp-bytes "/proc/loadavg") "UTF-8")) #"\s+")))
(defn- med [v] (let [s (vec (sort v)) n (count s)]
                 (if (odd? n) (nth s (quot n 2)) (/ (+ (nth s (dec (quot n 2))) (nth s (quot n 2))) 2.0))))
(defn- f1 [x] (format "%.1f" (double x)))

(defn- sh-out [cwd & argv]
  (try
    (let [pb (doto (ProcessBuilder. ^java.util.List (vec argv)) (.directory (File. ^String cwd)) (.redirectErrorStream true))
          pr (.start pb)
          o (slurp (.getInputStream pr))]
      (.waitFor pr)
      (str/trim o))
    (catch Exception e (str "unavailable: " (.getMessage e)))))

(defn machine []
  (let [cpu (String. (slurp-bytes "/proc/cpuinfo") "UTF-8")
        cores (count (re-seq #"(?m)^processor\s*:" cpu))
        model (second (re-find #"(?m)^model name\s*:\s*(.*)$" cpu))
        mem (second (re-find #"(?m)^MemTotal:\s*(.*)$" (String. (slurp-bytes "/proc/meminfo") "UTF-8")))]
    (println "MACHINE host" (str/trim (String. (slurp-bytes "/proc/sys/kernel/hostname") "UTF-8")))
    (println "MACHINE cores" cores "(/proc/cpuinfo processors)")
    (println "MACHINE cpu" model)
    (println "MACHINE mem" mem)
    (println "MACHINE uptime" (sh-out "." "uptime"))
    (println "MACHINE commit" (sh-out "." "git" "rev-parse" "HEAD"))
    (println "MACHINE java" (System/getProperty "java.vm.version") (System/getProperty "java.vm.name"))
    (println "MACHINE wasmtime" (sh-out "." "wasmtime" "--version"))))

(defn pack [leg-path ns-name label template out]
  (let [caps (with-open [z (ZipInputStream. (java.io.FileInputStream. ^String template))]
               (loop []
                 (let [e (.getNextEntry z)]
                   (cond (nil? e) (throw (ex-info "template has no META-INF/vs/caps.edn" {}))
                         (= "META-INF/vs/caps.edn" (.getName e)) (String. (.readAllBytes z) "UTF-8")
                         :else (recur)))))
        caps (-> caps
                 (str/replace "\"//src/mini:mini.core\"" (pr-str label))
                 (str/replace "\"mini.core\"" (pr-str ns-name)))
        leg (slurp-bytes leg-path)
        t (.getTimeInMillis (java.util.GregorianCalendar. 1980 1 1 0 0 0))
        put! (fn [^ZipOutputStream z ^String nm ^bytes b]
               (let [c (doto (CRC32.) (.update b))
                     e (doto (ZipEntry. nm) (.setMethod ZipEntry/STORED) (.setSize (alength b))
                         (.setCompressedSize (alength b)) (.setCrc (.getValue c)) (.setTime t))]
                 (.putNextEntry z e) (.write z b) (.closeEntry z)))]
    (with-open [z (ZipOutputStream. (java.io.FileOutputStream. ^String out))]
      (put! z "META-INF/vs/caps.edn" (.getBytes ^String caps "UTF-8"))
      (put! z (str "vs/" ns-name ".vs.leg") leg))
    (println "PACKED" out "sha256" (sha (slurp-bytes out)) "leg sha256" (sha leg) "leg bytes" (alength leg))))

(defn spawn [reps cwd argv]
  (println "SPAWN cwd" cwd)
  (println "SPAWN argv" (str/join " " argv))
  (let [walls
        (vec (for [i (range reps)]
               (let [l0 (load1)
                     pb (doto (ProcessBuilder. ^java.util.List (vec argv)) (.directory (File. ^String cwd)))
                     _ (.redirectError pb (java.lang.ProcessBuilder$Redirect/appendTo (File. "/dev/null")))
                     t0 (System/nanoTime)
                     pr (.start pb)
                     o (.readAllBytes (.getInputStream pr))
                     code (.waitFor pr)
                     t1 (System/nanoTime)
                     l1 (load1)
                     s (String. o "UTF-8")
                     lines (str/split-lines s)]
                 (println "REP" i "load1-start" l0 "load1-end" l1 "wall-ms" (f1 (ms t0 t1)) "exit" code
                          "stdout-sha256" (sha o) "first-line" (pr-str (first lines)))
                 (doseq [ln lines :when (str/starts-with? ln "ROW")] (println "  " ln))
                 (ms t0 t1))))]
    (println "SUMMARY wall-ms median" (f1 (med walls)) "min" (f1 (apply min walls)) "max" (f1 (apply max walls))
             "n" (count walls))))

(defn jvm-point [jar leg cache-root reps]
  (when (.exists (File. ^String cache-root))
    (throw (ex-info (str "cache-root exists; the cold rep needs an empty cache: " cache-root) {})))
  (let [l0 (load1)
        runs (vec (for [i (range reps)]
                    (let [t0 (System/nanoTime)
                          r (jit/run-jar jar cache-root {:leg (keyword leg) :run-export "_start"})
                          t1 (System/nanoTime)]
                      {:i i :ms (ms t0 t1) :cache (:cache r) :stdout (:stdout r) :exit (:exit r)})))
        out0 (:stdout (first runs))
        hits (vec (map :ms (rest runs)))]
    (doseq [r runs]
      (println "REP" (:i r) "cache" (name (or (:cache r) :none)) "ms" (f1 (:ms r)) "exit" (:exit r)
               "stdout" (pr-str (:stdout r))))
    (when-not (every? #(= out0 (:stdout %)) runs)
      (throw (ex-info "stdout differs between reps" {})))
    (println "ROW jvm-cold-miss" (pr-str out0) "ms" (f1 (:ms (first runs))))
    (when (seq hits)
      (println "ROW jvm-warm-hit" (pr-str out0) "med" (f1 (med hits)) "min" (f1 (apply min hits))
               "max" (f1 (apply max hits)) "n" (count hits)))
    (println "LOAD1 start" l0 "end" (load1))))

(defn -main [& args]
  (let [[cmd & r] args]
    (case cmd
      "machine" (machine)
      "pack" (apply pack r)
      "spawn" (let [[n cwd sep & argv] r]
                (when-not (= sep "--") (throw (ex-info "usage: spawn <reps> <cwd> -- argv…" {})))
                (spawn (parse-long n) cwd (vec argv)))
      "jvm" (let [[jar leg root n] r] (jvm-point jar leg root (parse-long n)))
      (do (binding [*out* *err*] (println "usage: jar-points machine|pack|spawn|jvm …")) (System/exit 2)))
    (shutdown-agents)
    (System/exit 0)))
