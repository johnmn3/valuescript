(ns perfc.scoreboard
  "scoreboard — Perf-C, wave 8, P0: the operation table from ONE command on ONE box, with its receipt.
   It runs bench/perfc/prim_rows.clj on VS (the wasmtime leg, one worker, the run cache off) and on JVM Clojure, K fresh
   processes a side, and prints for every row: the median of the processes' medians and their spread (ns an operation),
   VS ÷ JVM, and whether the two sides' answers agree (one more JVM process at the VS n answers that). Then the geomean
   of the ratios. Compiled once, run under a host that serves the :proc family:
     bin/vs compile bench/perfc/scoreboard.vs -o <work>/scoreboard.wasm
     vs-aot --host --inherit-env --dir /::/ <work>/scoreboard.wasm --root <tree, absolute> [--runs 3] [--n-vs 100000]
            [--n-jvm 1000000] [--pair <builder.wasm>] [--out <rows.tsv>]
   --pair runs VS on a probe pair (VALUESCRIPT_PATH) instead of the tree's shipped pair.
   The last line:  scoreboard: GEOMEAN VS÷JVM ×<g> · <n> rows · <K> processes a side · answers <agree>/<n>
   Exit 0 · 1 a process failed or an answer differs · 2 usage. NOT in this cut: the four plb2 programs against node."
  (:require [clojure.string :as str]
            [vs.host :as host]))

(defn err [& xs] (binding [*out* *err*] (println (apply str xs))))

(defn arg [args k d]
  (loop [a (seq args)]
    (if a (if (= (first a) k) (second a) (recur (next a))) d)))

(defn sh [argv opts]
  (host/proc-run argv (merge {:in :null :out :capture :err :capture} opts)))

(defn sh-line
  "the first line a command prints that is not the JVM's `Picked up …` notice"
  [argv opts]
  (let [r (sh argv opts)]
    (str/trim (first (remove (fn [l] (str/starts-with? l "Picked up ")) (str/split-lines (str (:out r) (:err r) "\n-")))))))

(defn num-of [s]
  (let [d (parse-double s)] (if (nil? d) (double (parse-long s)) d)))

(defn parse-rows
  "prim_rows' lines `ROW <name> <answer> med <ns> min <ns>`, in order: [[name {:ans :med :min}] …]"
  [out]
  (reduce (fn [v l]
            (let [t (str/split (str/trim l) #" +")]
              (if (and (= (count t) 7) (= (nth t 0) "ROW") (= (nth t 3) "med") (= (nth t 5) "min"))
                (conj v [(nth t 1) {:ans (nth t 2) :med (num-of (nth t 4)) :min (num-of (nth t 6))}])
                v)))
          [] (str/split-lines (str out))))

(defn tail [s]
  (let [ls (vec (remove str/blank? (str/split-lines (str s))))]
    (str/join " | " (subvec ls (max 0 (- (count ls) 3))))))

(defn median [xs] (let [s (vec (sort xs))] (nth s (quot (count s) 2))))

(defn side
  "K fresh processes of one side: [names {name {:med :lo :hi :ans}}] — :med the median of the processes' medians"
  [label k run!]
  (loop [i 0 names nil acc {}]
    (if (< i k)
      (let [r (run!)
            rows (parse-rows (:out r))]
        (when (or (not= 0 (:exit r)) (empty? rows))
          (throw (ex-info (str label ": process " (inc i) " exited " (:exit r) " with " (count rows) " rows: "
                               (tail (str (:out r) "\n" (:err r))))
                          {:exit 1})))
        (err "scoreboard: " label " " (inc i) "/" k " · " (count rows) " rows")
        (recur (inc i)
               (if names names (mapv first rows))
               (reduce (fn [a [nm row]] (assoc a nm (conj (get a nm []) row))) acc rows)))
      [names
       (reduce (fn [m nm]
                 (let [rs (get acc nm) ms (mapv :med rs)]
                   (assoc m nm {:med (median ms) :lo (apply min ms) :hi (apply max ms) :ans (:ans (first rs))})))
               {} names)])))

;; one decimal, half up, WITHOUT `format`: on the shipped pair fa6ad04c (format "%.1f" 0.0949) — and 0.049, 0.0104: any
;; value under 0.1 of more than one digit — throws ClassCastException "not a character" (core.vs prog-h-fmt-round reads
;; the whole digit string as one char when it keeps no digit). MEASURED 2026-12-01: this tool stopped on its last row,
;; with no geomean, the first time a ratio fell under 0.1.
(defn f1 [x]
  (let [d (double x)
        neg (< d 0.0)
        a (if neg (- 0.0 d) d)
        r (long (+ (* a 10.0) 0.5))]
    (str (if neg "-" "") (quot r 10) "." (rem r 10))))

(defn pad [s n] (let [s (str s)] (if (< (count s) n) (str s (apply str (repeat (- n (count s)) " "))) s)))

(defn load-of [] (str/join " " (take 3 (str/split (str/trim (slurp "/proc/loadavg")) #" "))))

(defn machine []
  (let [ls (str/split-lines (slurp "/proc/cpuinfo"))
        model (some (fn [l] (when (str/starts-with? l "model name") (str/trim (second (str/split l #":" 2))))) ls)
        cores (count (filter (fn [l] (str/starts-with? l "processor")) ls))
        mem (some (fn [l] (when (str/starts-with? l "MemTotal:") (str/trim (subs l 9)))) (str/split-lines (slurp "/proc/meminfo")))]
    (str (or model "-") " · " cores " cores · " (or mem "-"))))

(defn measure [args]
  (let [root (arg args "--root" nil)
        k (parse-long (arg args "--runs" "3"))
        nvs (arg args "--n-vs" "100000")
        njvm (arg args "--n-jvm" "1000000")
        pair (arg args "--pair" nil)
        out (arg args "--out" nil)]
    (when (or (nil? root) (not (str/starts-with? root "/")) (nil? k) (< k 1))
      (throw (ex-info "usage: scoreboard --root <tree, absolute> [--runs 3] [--n-vs 100000] [--n-jvm 1000000] [--pair <builder.wasm>] [--out <rows.tsv>]" {:exit 2})))
    (let [prog "bench/perfc/prim_rows.clj"
          builder (if pair pair (str root "/src/vs/kernel/wasm/valuescript.wasm"))
          vs-env (let [e {"VS_ENGINE" "wasmtime" "VS_MAX_THREADS" "1" "VS_MESH_RUN_CACHE_SKIP" "1"}]
                   (if pair (assoc e "VALUESCRIPT_PATH" pair) e))
          vs-argv [(str root "/bin/vs") "run" prog nvs]
          jvm-argv (fn [n] ["clojure" "-M" "-i" prog "-e" (str "(perfc.prim-rows/-main \"" n "\")")])
          at (sh-line ["date" "+%Y-%m-%d %I:%M %p ET"] {:env {"TZ" "America/New_York"}})
          commit (sh-line ["git" "-C" root "rev-parse" "--short=12" "HEAD"] {})
          bsha (subs (sh-line ["sha256sum" builder] {}) 0 16)
          wt (sh-line ["wasmtime" "--version"] {})
          jv (sh-line ["java" "-version"] {})
          load0 (load-of)
          [names vs] (side "VS" k (fn [] (sh vs-argv {:cwd root :env vs-env})))
          [_ jvm] (side "JVM" k (fn [] (sh (jvm-argv njvm) {:cwd root})))
          [_ jans] (side "JVM answers" 1 (fn [] (sh (jvm-argv nvs) {:cwd root})))
          load1 (load-of)
          rows (mapv (fn [nm]
                       (let [v (get vs nm) j (get jvm nm) a (get jans nm)]
                         {:name nm :vs v :jvm j
                          :ratio (when (and j (> (:med j) 0.0)) (/ (:med v) (:med j)))
                          :agree (and a (= (:ans v) (:ans a)))
                          :vs-ans (:ans v) :jvm-ans (:ans a)}))
                     names)
          rated (filterv :ratio rows)
          geo (Math/exp (/ (reduce + (map (fn [r] (Math/log (:ratio r))) rated)) (count rated)))
          agree (count (filter :agree rows))
          sorted (sort-by (fn [r] (- (or (:ratio r) 0.0))) rows)]
      (println "scoreboard: prim_rows ·" at)
      (println "  machine:" (machine) "· load" load0 "→" load1)
      (println "  tree:" commit "· builder" bsha (if pair "(probe pair)" "(the tree's shipped pair)") "·" wt "·" jv)
      (println "  VS:  " (str/join " " (map (fn [[a b]] (str a "=" b)) (sort vs-env))) (str/join " " vs-argv) "×" k)
      (println "  JVM: " (str/join " " (jvm-argv njvm)) "×" k)
      (println (pad "row" 20) (pad "VS ns [lo–hi]" 34) (pad "JVM ns [lo–hi]" 28) (pad "VS÷JVM" 10) "answers")
      (doseq [r sorted]
        (let [v (:vs r) j (:jvm r)]
          (println (pad (:name r) 20)
                   (pad (str (f1 (:med v)) " [" (f1 (:lo v)) "–" (f1 (:hi v)) "]") 34)
                   (pad (if j (str (f1 (:med j)) " [" (f1 (:lo j)) "–" (f1 (:hi j)) "]") "-") 28)
                   (pad (if (:ratio r) (str "×" (f1 (:ratio r))) "-") 10)
                   (if (:agree r) "agree" (str "DIFFER vs " (:vs-ans r) " jvm " (:jvm-ans r))))))
      (when out
        (spit out (apply str "row\tvs_med\tvs_lo\tvs_hi\tjvm_med\tjvm_lo\tjvm_hi\tratio\tanswers\n"
                         (map (fn [r] (let [v (:vs r) j (:jvm r)]
                                        (str (:name r) "\t" (:med v) "\t" (:lo v) "\t" (:hi v) "\t" (:med j) "\t" (:lo j) "\t" (:hi j)
                                             "\t" (:ratio r) "\t" (if (:agree r) "agree" "differ") "\n")))
                              rows))))
      (println (str "scoreboard: GEOMEAN VS÷JVM ×" (f1 geo) " · " (count rated) " rows · " k " processes a side · answers "
                    agree "/" (count rows)))
      (if (= agree (count rows)) 0 1))))

(let [code (try (measure (vec *command-line-args*))
                (catch Exception e
                  (let [m (ex-message e) x (:exit (ex-data e))]
                    (when (and m (not= m "")) (err m))
                    (if (number? x) x 1))))]
  (when (not= code 0) (System/exit code)))
