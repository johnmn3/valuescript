(ns vs.host.museum
  "TD-10 PERF (Perf-C scoreboard row 14): the museum's in-memory probes (manifest mode `run`) on one tree. This is
   test/perf/museum/lib/harness.sh's exec_probe and run.sh's row, transcribed to Clojure, so a pass runs with no python.
   The museum's disk, d2d and socket modes need lib/gen.py, lib/peer.py or the python vs-term host, so this harness
   does not run them; it names each one it skips.

     clojure -M:museum <tree> --switches \"VS_F6=0 [VS_PAR=0]\" [--sizes \"s m\"] [--only ID-REGEX] [--data <dir>]

   For each manifest row of mode `run` and each size, it runs `<tree>/bin/vs run <museum>/<file> <n>` with cwd
   <data>. VS_ROW, VS_PAR, VS_ZH and VS_SBV are unset first, then the switches are set, and the timeout is 1800 s.
   It appends one row to test/perf/museum/results.tsv in run.sh's format:
     builder, date ET, probe, size, n, switches, workers, hash ok, hash, allocs, units, allocs/unit, ns/unit, load1,
     timing valid (load1 < 3), rc
   - builder: the first 16 hex of the sha256 of <tree>/src/vs/kernel/wasm/valuescript.wasm.
   - hash: the first 16 hex of the sha256 of stdout minus its `#museum` lines, checked against refs.tsv (the JVM
     reference).
   - On stderr it logs every row with the exact command, load1 at start and end, and the process wall time."
  (:require [clojure.string :as str])
  (:import [java.io File]
           [java.nio.file Files Path]
           [java.security MessageDigest]
           [java.time ZonedDateTime ZoneId]
           [java.time.format DateTimeFormatter]
           [java.util.concurrent TimeUnit]))

(set! *warn-on-reflection* true)

(defn- p ^Path [^String s] (Path/of s (into-array String [])))
(defn- rd [^String s] (String. (Files/readAllBytes (p s)) "UTF-8"))
(defn- load1 [] (first (str/split (str/trim (rd "/proc/loadavg")) #"\s+")))
(defn- sha16 ^String [^bytes b]
  (subs (apply str (map (fn [x] (format "%02x" (bit-and (int x) 255))) (.digest (MessageDigest/getInstance "SHA-256") b))) 0 16))
(defn- ts [] (.format (ZonedDateTime/now (ZoneId/of "America/New_York")) (DateTimeFormatter/ofPattern "yyyy-MM-dd hh:mm:ss a 'ET'")))
(defn- log [& xs] (binding [*out* *err*] (println (str "[" (ts) "] " (str/join " " xs))) (flush)))

(defn- tsv [^String path] (->> (str/split-lines (rd path)) (remove #(str/starts-with? % "#")) (map #(str/split % #"\t" -1))))

(defn- exec-probe [tree museum data file n switches]
  (let [argv [(str tree "/bin/vs") "run" (str museum "/" file) (str n)]
        pb (doto (ProcessBuilder. ^java.util.List argv) (.directory (File. ^String data)))
        env (.environment pb)
        _ (doseq [k ["VS_ROW" "VS_PAR" "VS_ZH" "VS_SBV"]] (.remove env k))
        _ (doseq [kv switches] (let [[k v] (str/split kv #"=" 2)] (.put env k v)))
        errf (File/createTempFile "museum-se" ".txt" (File. ^String data))
        _ (.redirectError pb errf)
        _ (.redirectInput pb (java.lang.ProcessBuilder$Redirect/from (File. "/dev/null")))
        l0 (load1) t0 (System/nanoTime)
        pr (.start pb)
        out (future (.readAllBytes (.getInputStream pr)))
        done (.waitFor pr 1800 TimeUnit/SECONDS)
        _ (when-not done (.destroyForcibly pr) (.waitFor pr))
        rc (if done (.exitValue pr) 124)
        so (String. ^bytes @out "UTF-8")
        wall (/ (double (- (System/nanoTime) t0)) 1e6)
        l1 (load1)
        lines (str/split-lines so)
        body (apply str (map #(str % "\n") (remove #(str/starts-with? % "#museum") lines)))
        hash (sha16 (.getBytes ^String body "UTF-8"))
        meta (last (filter #(str/starts-with? % "#museum") lines))
        rc (if (and (zero? rc) (nil? meta)) 92 rc)
        [_ _ u _ a _ t] (when meta (str/split (str/trim meta) #"\s+"))]
    (when-not (zero? rc)
      (log "FAIL" file "n" n "rc" rc ":" (let [e (rd (.getPath errf))] (subs e (max 0 (- (count e) 600))))))
    (.delete errf)
    {:rc rc :hash hash :allocs (or a "0") :units (or u "0") :ns (or t "0")
     :l0 l0 :l1 l1 :wall wall :cmd (str/join " " argv)}))

(defn run-museum! [tree {:keys [switches sizes only data]}]
  (let [museum (str tree "/test/perf/museum")
        builder (sha16 (Files/readAllBytes (p (str tree "/src/vs/kernel/wasm/valuescript.wasm"))))
        results (str museum "/results.tsv")
        refs (tsv (str museum "/refs.tsv"))
        rows (filter #(re-find (re-pattern only) (first %)) (tsv (str museum "/manifest.tsv")))]
    (.mkdirs (File. ^String data))
    (log "START builder" builder "tree" tree "switches" (pr-str switches) "sizes" (pr-str sizes) "only" (pr-str only)
         "data" data)
    (doseq [[id _cat file mode _input ns nm _lanes] rows
            sz sizes]
      (if-not (= mode "run")
        (log "SKIP" id sz "mode" mode "(needs lib/gen.py / lib/peer.py / the python vs-term host; not run: no python)")
        (let [n (if (= sz "m") nm ns)
              r (exec-probe tree museum data file n switches)
              ref (last (keep (fn [[i s nn h]] (when (and (= i id) (= s sz) (= nn n)) h)) refs))
              ok (cond (not (zero? (:rc r))) "fail" (nil? ref) "noref" (= ref (:hash r)) "yes" :else "NO")
              a (parse-long (:allocs r)) u (parse-long (:units r)) t (parse-long (:ns r))
              apu (if (pos? u) (format "%.2f" (/ (double a) u)) "-")
              npu (if (pos? u) (format "%.0f" (/ (double t) u)) "-")
              valid (if (< (parse-double (:l0 r)) 3.0) "yes" "no")
              row (str/join "\t" [builder (ts) id sz n (str/join "," switches) "1" ok (:hash r) a u apu npu (:l0 r) valid (:rc r)])]
          (Files/writeString (p results) (str row "\n")
                             (into-array java.nio.file.OpenOption [java.nio.file.StandardOpenOption/APPEND]))
          (log id sz (str "n=" n) (pr-str switches) "hash" ok (str "(" (:hash r) ")") "allocs" a (str "(" apu "/unit)")
               "ns/unit" npu "load1" (:l0 r) "->" (:l1 r) "wall-ms" (format "%.0f" (:wall r)) "rc" (:rc r)
               "cmd" (str "(cd " data " && " (str/join " " switches) " " (:cmd r) ")")))))
    (log "END builder" builder)))

(declare compare!)

(defn -main [tree & args]
  (when (= tree "compare") (let [[t c b sd sp] args] (compare! t c b sd sp)) (shutdown-agents) (System/exit 0))
  (let [o (loop [xs args m {:switches ["VS_F6=0"] :sizes ["s" "m"] :only "." :data "/workspace/perf-tmp/museum-data"}]
            (if (empty? xs) m
                (let [[k v & r] xs]
                  (recur r (case k
                             "--switches" (assoc m :switches (str/split (str/trim v) #"\s+"))
                             "--sizes" (assoc m :sizes (str/split (str/trim v) #"\s+"))
                             "--only" (assoc m :only v)
                             "--data" (assoc m :data v))))))]
    (run-museum! (.getCanonicalPath (File. ^String tree)) o)
    (shutdown-agents)
    (System/exit 0)))

;; ── compare: the row-14 summary from results.tsv ────────────────────────────────────────────────────────────────────

(defn- rows-of [results builder switches]
  (into {} (keep (fn [r] (let [[b _d id sz _n sw _w ok _h _a _u apu npu] r]
                           (when (and (= b builder) (= sw switches)) [[id sz] {:ok ok :apu apu :npu npu}])))
                 (tsv results))))

(defn- num* [s] (when (and s (not= s "-")) (parse-double s)))

(defn- verdict [old new]
  (let [o (num* (:apu old)) n (num* (:apu new))]
    (cond (nil? old) "no-cp18-row"
          (not= "yes" (:ok new)) (str "new-" (:ok new) (when (not= "yes" (:ok old)) "(cp18-too)"))
          (not= "yes" (:ok old)) "cp18-failed"
          (and (zero? o) (zero? n)) "unchanged"
          (< n (* o 0.98)) "improved"
          (> n (* o 1.02)) "regressed"
          :else "unchanged")))

(defn compare! [tree cp18 builder & [sw-default sw-par0]]
  (let [results (str tree "/test/perf/museum/results.tsv")
        old (rows-of results cp18 "VS_F6=0")
        d (rows-of results builder (or sw-default "VS_F6=0"))
        p0 (rows-of results builder (or sw-par0 "VS_F6=0,VS_PAR=0"))
        ks (sort (set (concat (keys d) (keys p0))))
        fmt (fn [x] (or (:apu x) "·"))]
    (println (str/join "\t" ["probe" "size" "cp18 a/u" "default a/u" "par0 a/u" "cp18 ns/u" "default ns/u" "par0 ns/u"
                             "default vs cp18" "par0 vs cp18" "PAR cost a/u (default÷par0)" "PAR cost ns/u"]))
    (doseq [k ks]
      (let [o (old k) a (d k) b (p0 k)
            r (fn [x y] (let [x (num* x) y (num* y)] (cond (or (nil? x) (nil? y)) "·" (zero? y) (if (zero? x) "1.00x" "∞") :else (format "%.2fx" (/ x y)))))]
        (println (str/join "\t" [(first k) (second k) (fmt o) (fmt a) (fmt b) (or (:npu o) "·") (or (:npu a) "·") (or (:npu b) "·")
                                 (if a (verdict o a) "·") (if b (verdict o b) "·")
                                 (if (and a b (= "yes" (:ok a)) (= "yes" (:ok b))) (r (:apu a) (:apu b)) "·")
                                 (if (and a b (= "yes" (:ok a)) (= "yes" (:ok b))) (r (:npu a) (:npu b)) "·")]))))
    (doseq [[nm m] [["default" d] ["par0" p0]]]
      (let [fr (frequencies (map (fn [k] (verdict (old k) (m k))) (keys m)))]
        (println "COUNT" nm (pr-str (into (sorted-map) fr)) "rows" (count m))))))
