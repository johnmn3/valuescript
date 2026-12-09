(ns perfc.scoreboard
  "scoreboard — Perf-C, wave 8, P0; two engines, bench seat (perf research Q3), 2026-12-02: the operation table from ONE
   command on ONE box, with its receipt. It runs test/perf/scoreboard/prim_rows.clj on VS — the native engine (the prebuilt the
   product path runs, src/engine/aot/out/vs) and/or the wasmtime leg (VS_ENGINE=wasmtime), one worker, the
   run cache off — and on JVM Clojure, K fresh processes a side, and prints for every row: the median of the processes'
   medians and their spread (ns an operation), VS ÷ JVM per engine, and whether each engine's answers agree with the
   JVM's (one more JVM process at the VS n answers that). Then one geomean of the ratios per engine. Compiled once, run
   under a host that serves the :proc family:
     bin/vs compile test/perf/scoreboard/scoreboard.vs -o <work>/scoreboard.wasm
     vs-aot --host --inherit-env --dir /::/ <work>/scoreboard.wasm --root <tree, absolute> [--engine native|wasmtime|both]
            [--runs 3] [--n-vs 100000] [--n-jvm 1000000] [--pair <builder.wasm>] [--cache <dir>] [--out <rows.tsv>] [--prog <rows.clj> --ns <ns>]
   --cache <dir> runs the VS processes with XDG_CACHE_HOME=<dir> (a fresh directory for a baseline).
   --engine both (the default) scores the native engine and the wasmtime leg against ONE set of JVM processes.
   --pair runs VS on a probe pair (VALUESCRIPT_PATH) instead of the tree's shipped pair.
   The last lines, one per engine:
     scoreboard: GEOMEAN VS÷JVM ×<g> · engine <e> · <n> rows · <K> processes a side · answers <agree>/<n>
   THE STORED TABLE (coordinator's ruling, 2026-12-02 2:12 PM ET): prim_rows also prints `SROW` lines — a record, a
   two-key map and a two-element vector, each built and stored through an atom every iteration. They are a second
   table printed beside the 31 rows, with their own line per engine just above the headline's:
     scoreboard: STORED GEOMEAN VS÷JVM ×<g> · engine <e> · <n> rows · <K> processes a side · answers <agree>/<n>
   They are never part of the headline geomean; an answer that differs there fails the run all the same. In --out's
   TSV the last column, `table`, is `rows` or `stored`.
   A row whose VS median reads 0.0 ns has no ratio (the clock resolved no work); it is printed as such, counted on the
   geomean line as `unrated`, and kept out of the geomean.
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
  "prim_rows' lines `<tag> <name> <answer> med <ns> min <ns>`, in order: [[name {:ans :med :min}] …]. The tag is ROW
   (the 31 rows of the headline) or SROW (the stored table)."
  [out tag]
  (reduce (fn [v l]
            (let [t (str/split (str/trim l) #" +")]
              (if (and (= (count t) 7) (= (nth t 0) tag) (= (nth t 3) "med") (= (nth t 5) "min"))
                (conj v [(nth t 1) {:ans (nth t 2) :med (num-of (nth t 4)) :min (num-of (nth t 6))}])
                v)))
          [] (str/split-lines (str out))))

(defn tail [s]
  (let [ls (vec (remove str/blank? (str/split-lines (str s))))]
    (str/join " | " (subvec ls (max 0 (- (count ls) 3))))))

(defn median [xs] (let [s (vec (sort xs))] (nth s (quot (count s) 2))))

(defn side
  "K fresh processes of one side: their outputs, in order (each checked: exit 0 and at least one ROW line)"
  [label k run!]
  (loop [i 0 outs []]
    (if (< i k)
      (let [r (run!)
            rows (parse-rows (:out r) "ROW")
            stored (count (parse-rows (:out r) "SROW"))]
        (when (or (not= 0 (:exit r)) (empty? rows))
          (throw (ex-info (str label ": process " (inc i) " exited " (:exit r) " with " (count rows) " rows: "
                               (tail (str (:out r) "\n" (:err r))))
                          {:exit 1})))
        (err "scoreboard: " label " " (inc i) "/" k " · " (count rows) " rows"
             (if (> stored 0) (str " + " stored " stored") ""))
        (recur (inc i) (conj outs (:out r))))
      outs)))

(defn summarize
  "one tag's rows over a side's outputs: [names {name {:med :lo :hi :ans}}] — :med the median of the processes' medians"
  [outs tag]
  (let [per (mapv (fn [o] (parse-rows o tag)) outs)
        names (mapv first (first per))
        acc (reduce (fn [a rows] (reduce (fn [a [nm row]] (assoc a nm (conj (get a nm []) row))) a rows)) {} per)]
    [names
     (reduce (fn [m nm]
               (let [rs (get acc nm) ms (mapv :med rs)]
                 (assoc m nm {:med (median ms) :lo (apply min ms) :hi (apply max ms) :ans (:ans (first rs))})))
             {} names)]))

;; fixed-point decimals, half up, WITHOUT `format`. MEASURED (Perf-C 2026-12-01 on fa6ad04c; bench seat 2026-12-02 on
;; main 82d7f54737): VS's (format "%.1f" x) throws ClassCastException "not a character" for a value under 0.1 of more
;; than one digit (0.0949, 0.049, 0.0104) — core.vs prog-h-fmt-round reads the whole digit string as one char when it
;; keeps no digit — so this tool stopped on its table, with no geomean line, the first time a ratio fell under 0.1. The
;; defect is core's; this tool does not route through it.
(defn fixed [x places]
  (let [d (double x)
        neg (< d 0.0)
        a (if neg (- 0.0 d) d)
        scale (if (= places 0) 1 (if (= places 1) 10 (if (= places 2) 100 1000)))
        r (long (+ (* a (double scale)) 0.5))
        ip (quot r scale)
        fp (str (rem r scale))
        fp (str (apply str (repeat (- (count (str scale)) 1 (count fp)) "0")) fp)]
    (str (if (and neg (> r 0)) "-" "") ip (if (> scale 1) (str "." fp) ""))))

(defn f1
  "one decimal from 1 up; three below 1, so a sub-ns time or a ratio under ×1 keeps its digits"
  [x]
  (let [d (double x) a (if (< d 0.0) (- 0.0 d) d)] (if (< a 1.0) (fixed d 3) (fixed d 1))))

(def self-cases
  "--self-test: the formatter on the values (format \"%.1f\" x) throws on (0.099 0.0123 0.0588… 0.0601… 0.09999,
   MEASURED on both engines at 82d7f54737), the ratios of 12-02's 0.0 ns rows, and ordinary ones"
  [[0.099 "0.099"] [0.0123 "0.012"] [(/ 1.6 27.2) "0.059"] [(/ 0.8 13.3) "0.060"] [0.09999 "0.100"] [0.0 "0.000"]
   [0.0004 "0.000"] [0.5 "0.500"] [1.0 "1.0"] [1.04 "1.0"] [1.05 "1.1"] [27.2 "27.2"]
   [123.456 "123.5"] [1584.0 "1584.0"] [34807.25 "34807.3"] [-0.05 "-0.050"] [-12.34 "-12.3"]])

(defn self-test []
  (let [bad (remove (fn [[x want]] (= (f1 x) want)) self-cases)]
    (doseq [[x want] bad] (err "scoreboard --self-test: (f1 " x ") answered " (f1 x) ", want " want))
    (println (str "scoreboard --self-test: " (- (count self-cases) (count bad)) "/" (count self-cases) " pass"))
    (if (empty? bad) 0 1)))

(defn pad [s n] (let [s (str s)] (if (< (count s) n) (str s (apply str (repeat (- n (count s)) " "))) s)))

(defn load-of [] (str/join " " (take 3 (str/split (str/trim (slurp "/proc/loadavg")) #" "))))

(defn machine []
  (let [ls (str/split-lines (slurp "/proc/cpuinfo"))
        model (some (fn [l] (when (str/starts-with? l "model name") (str/trim (second (str/split l #":" 2))))) ls)
        cores (count (filter (fn [l] (str/starts-with? l "processor")) ls))
        mem (some (fn [l] (when (str/starts-with? l "MemTotal:") (str/trim (subs l 9)))) (str/split-lines (slurp "/proc/meminfo")))]
    (str (or model "-") " · " cores " cores · " (or mem "-"))))

(defn engine-env
  "the environment one engine's VS processes run under. :env overrides the host's (vs.host proc-run), and a nil
   unsets, so the native side cannot inherit a VS_ENGINE=wasmtime from the shell that started the tool. `cache`
   (--cache) is the VS processes' XDG_CACHE_HOME — the measured tree's cache, apart from the one this tool's own host
   was built in, so a baseline starts from a fresh cache. The native side runs under VS_RUN_ENGINE=native, the prime
   and every timed process alike: no timed process can take the interpreter tier (src/vs/main/build.vs program-argv:
   without it `vs run` asks `vs-aot --built` and, on a miss, runs the program in vs-interp, promoting a function only
   for its NEXT call — a row's loop is one call, so it stays interpreted for the whole process, and its row reads as
   any other). Before (7b6df7bfb4a) only the prime ran under it, and the timed processes relied on its build."
  [engine pair cache]
  (let [e (if (= engine "wasmtime")
            {"VS_ENGINE" "wasmtime" "VS_MAX_THREADS" "1" "VS_WORKERS" nil "VS_MESH_RUN_CACHE_SKIP" "1"}
            {"VS_ENGINE" nil "VS_MAX_THREADS" "1" "VS_WORKERS" nil "VS_MESH_RUN_CACHE_SKIP" "1" "VS_RUN_ENGINE" "native"})]
    (let [e (if pair (assoc e "VALUESCRIPT_PATH" pair) e)]
      (if cache (assoc e "XDG_CACHE_HOME" cache) e))))

(defn engine-id
  "what names an engine in the receipt: the wasmtime version, or the native engine's binary digest and its pin"
  [engine root]
  (if (= engine "wasmtime")
    (sh-line ["wasmtime" "--version"] {})
    (let [aot (str root "/src/engine/aot/out")
          vsd (sh-line ["sha256sum" (str aot "/vs")] {})
          pin (sh-line ["cat" (str aot "/pin.unpacked")] {})]
      (str "native out/vs " (subs vsd 0 (min 16 (count vsd))) " · pin.unpacked " (subs pin 0 (min 12 (count pin)))))))

(defn env-str [e]
  (str/join " " (map (fn [[a b]] (if (nil? b) (str "-u " a) (str a "=" b))) (sort-by first e))))

(defn rate
  "one engine's rows against the JVM's: {name {:vs :ratio :agree :unrated}}"
  [names vs jvm jans]
  (reduce (fn [m nm]
            (let [v (get vs nm) j (get jvm nm) a (get jans nm)
                  unrated (and v (not (> (:med v) 0.0)))]
              (assoc m nm {:vs v
                           :ratio (when (and v j (> (:med j) 0.0) (not unrated)) (/ (:med v) (:med j)))
                           :unrated unrated
                           :agree (boolean (and v a (= (:ans v) (:ans a))))
                           :ans (:ans v)})))
          {} names))

(defn geomean [rs]
  (if (empty? rs) 0.0 (Math/exp (/ (reduce + (map (fn [r] (Math/log r)) rs)) (count rs)))))

(defn measure [args]
  (let [root (arg args "--root" nil)
        k (parse-long (arg args "--runs" "3"))
        eng (arg args "--engine" "both")
        engines (if (= eng "both") ["native" "wasmtime"] (if (or (= eng "native") (= eng "wasmtime")) [eng] nil))
        nvs (arg args "--n-vs" "100000")
        njvm (arg args "--n-jvm" "1000000")
        pair (arg args "--pair" nil)
        cache (arg args "--cache" nil)
        out (arg args "--out" nil)
        ;; --prog / --ns: another row file of the same shape (ROW / SROW lines, a -main of n) — the lever benches,
        ;; test/perf/scoreboard/lever_rows.clj (perfc.lever-rows); an absolute --prog is read where it is
        prog (arg args "--prog" "test/perf/scoreboard/prim_rows.clj")
        pns (arg args "--ns" "perfc.prim-rows")]
    (when (or (nil? root) (not (str/starts-with? root "/")) (nil? k) (< k 1) (nil? engines))
      (throw (ex-info "usage: scoreboard --root <tree, absolute> [--engine native|wasmtime|both] [--runs 3] [--n-vs 100000] [--n-jvm 1000000] [--pair <builder.wasm>] [--cache <dir>] [--out <rows.tsv>] [--prog <rows.clj> --ns <ns>]" {:exit 2})))
    (let [builder (if pair pair (str root "/src/vs/kernel/wasm/valuescript.wasm"))
          vs-argv [(str root "/bin/vs") "run" prog nvs]
          ;; the JVM runs from an empty directory whose deps.edn is {} (docs/wave8-perf/RUNBOOK.md): the tree's own deps.edn
          ;; names git dependencies that are no part of the operation table
          jdir (let [d (sh-line ["mktemp" "-d"] {})] (spit (str d "/deps.edn") "{}\n") d)
          jvm-argv (fn [n] ["clojure" "-M" "-i" (if (str/starts-with? prog "/") prog (str root "/" prog)) "-e" (str "(" pns "/-main \"" n "\")")])
          at (sh-line ["date" "+%Y-%m-%d %I:%M %p ET"] {:env {"TZ" "America/New_York"}})
          commit (sh-line ["git" "-C" root "rev-parse" "--short=12" "HEAD"] {})
          bsha (subs (sh-line ["sha256sum" builder] {}) 0 16)
          jv (let [r (sh ["java" "-version"] {})]
               (or (some (fn [l] (when (str/includes? l "version") (str/trim l))) (str/split-lines (str (:out r) (:err r)))) "-"))
          load0 (load-of)
          ;; each engine's K processes, then the JVM's K, then the one JVM process at the VS n that answers.
          ;; THE PRIME (bench seat, 2026-12-02): one untimed process per engine first, so every timed process runs the
          ;; engine's steady state. On native, `vs run` takes the interpreter tier (src/vs/main/build.vs run-engine,
          ;; program-argv: vs-interp --promote, no on-stack replacement) until the program's native object is built;
          ;; every native process runs with VS_RUN_ENGINE=native (engine-env), which builds it before the run, so no timed
          ;; process runs interpreted. MEASURED (E1, main 82d7f54737, fresh cache, docs/perf-research/BENCH-VALIDITY.md):
          ;; long-add 29.9 ns in a cold first process, 0.37 ns in the next; protocol-mono 46,635 against 1,382.
          ;; On the leg the prime pays the program's compile; its rows are not read.
          primed (reduce (fn [acc e]
                           (let [r (sh [(str root "/bin/vs") "run" prog "1000"]
                                       {:cwd root :env (engine-env e pair cache)})]
                             (when (or (not= 0 (:exit r)) (empty? (parse-rows (:out r) "ROW")))
                               (throw (ex-info (str "VS " e " prime: exited " (:exit r) ": " (tail (str (:out r) "\n" (:err r)))) {:exit 1})))
                             (err "scoreboard: VS " e " primed")
                             (conj acc e)))
                         [] engines)
          runs (reduce (fn [acc e]
                         (let [l0 (load-of)
                               outs (side (str "VS " e) k (fn [] (sh vs-argv {:cwd root :env (engine-env e pair cache)})))]
                           (assoc acc e {:outs outs :load (str l0 " → " (load-of)) :id (engine-id e root)})))
                       {} engines)
          jl0 (load-of)
          jouts (side "JVM" k (fn [] (sh (jvm-argv njvm) {:cwd jdir})))
          jaouts (side "JVM answers" 1 (fn [] (sh (jvm-argv nvs) {:cwd jdir})))
          jload (str jl0 " → " (load-of))
          load1 (load-of)
          lead (first engines)
          ;; one table per tag, all from the same processes: ROW = the 31 rows of the headline; SROW = the stored table
          ;; (a value built and stored through an atom every iteration), printed beside it with its own geomean
          table (fn [tag]
                  (let [[jn jvm] (summarize jouts tag)
                        [_ jans] (summarize jaouts tag)
                        per (reduce (fn [m e] (assoc m e (summarize (:outs (get runs e)) tag))) {} engines)
                        names (let [n (first (get per lead))] (if (seq n) n jn))
                        rated (reduce (fn [m e] (assoc m e (rate names (second (get per e)) jvm jans))) {} engines)]
                    {:names names :jvm jvm :jans jans :rated rated
                     :sorted (sort-by (fn [nm] (- (or (:ratio (get (get rated lead) nm)) 0.0))) names)}))
          main (table "ROW")
          stored (table "SROW")
          stat (fn [v] (if v (str (f1 (:med v)) " [" (f1 (:lo v)) "–" (f1 (:hi v)) "]") "-"))
          print-table (fn [t]
                        (println (apply str (pad "row" 18)
                                        (concat (mapcat (fn [e] [(pad (str "VS " e " ns [lo–hi]") 34) (pad "÷JVM" 10)]) engines)
                                                [(pad "JVM ns [lo–hi]" 28) "answers"])))
                        (doseq [nm (:sorted t)]
                          (let [j (get (:jvm t) nm)
                                per (map (fn [e] (get (get (:rated t) e) nm)) engines)]
                            (println (apply str (pad nm 18)
                                            (concat (mapcat (fn [r] [(pad (stat (:vs r)) 34)
                                                                     (pad (if (:ratio r) (str "×" (f1 (:ratio r))) (if (:unrated r) "0 ns" "-")) 10)])
                                                            per)
                                                    [(pad (stat j) 28)
                                                     (str/join " "
                                                               (map (fn [e r] (if (:agree r) (str e ":agree")
                                                                                  (str e ":DIFFER vs " (:ans r) " jvm " (:ans (get (:jans t) nm)))))
                                                                    engines per))]))))))
          geo-lines (fn [t what]
                      (mapv (fn [e]
                              (let [rs (vals (get (:rated t) e))
                                    ratios (keep :ratio rs)
                                    unrated (count (filter :unrated rs))
                                    agree (count (filter :agree rs))]
                                {:agree? (= agree (count (:names t)))
                                 :line (str "scoreboard: " what " VS÷JVM ×" (f1 (geomean ratios)) " · engine " e " · "
                                            (count ratios) " rows"
                                            (if (> unrated 0) (str " (" unrated " unrated: VS read 0 ns)") "")
                                            " · " k " processes a side · answers " agree "/" (count (:names t)))}))
                            engines))]
      (println (str "scoreboard: " pns " (" prog ") ·") at)
      (println "  machine:" (machine) "· load" load0 "→" load1)
      (println "  tree:" commit "· builder" bsha (if pair "(probe pair)" "(the tree's shipped pair)") "·" jv)
      (doseq [e engines]
        (let [r (get runs e)]
          (println (str "  VS " e ": ") (:id r) "·" (env-str (engine-env e pair cache)) (str/join " " vs-argv) "×" k
                   "· load" (:load r)
                   (if (some #{e} primed)
                     (str "· primed by one untimed run at n 1000" (if (= e "native") ", every process under VS_RUN_ENGINE=native" ""))
                     ""))))
      (println "  JVM: " (str "(cd " jdir ", deps.edn {})") (str/join " " (jvm-argv njvm)) "×" k "· load" jload)
      (print-table main)
      (when (seq (:names stored))
        (println "stored values — a value built and stored through an atom every iteration; beside the rows above, not in the headline")
        (print-table stored))
      (when out
        (spit out (apply str "row\tengine\tvs_med\tvs_lo\tvs_hi\tjvm_med\tjvm_lo\tjvm_hi\tratio\tanswers\ttable\n"
                         (for [tw [[main "rows"] [stored "stored"]] e engines nm (:names (first tw))]
                           (let [t (first tw) what (second tw)
                                 r (get (get (:rated t) e) nm) v (:vs r) j (get (:jvm t) nm)]
                             (str nm "\t" e "\t" (:med v) "\t" (:lo v) "\t" (:hi v) "\t" (:med j) "\t" (:lo j) "\t" (:hi j)
                                  "\t" (:ratio r) "\t" (if (:agree r) "agree" "differ") "\t" what "\n"))))))
      ;; the stored table's geomeans first, the headline's last: the last lines stay the 31 rows'
      (let [slines (if (seq (:names stored)) (geo-lines stored "STORED GEOMEAN") [])
            lines (geo-lines main "GEOMEAN")]
        (doseq [l slines] (println (:line l)))
        (doseq [l lines] (println (:line l)))
        (if (and (every? :agree? lines) (every? :agree? slines)) 0 1)))))

(let [code (try (if (= (first *command-line-args*) "--self-test") (self-test) (measure (vec *command-line-args*)))
                (catch Exception e
                  (let [m (ex-message e) x (:exit (ex-data e))]
                    (when (and m (not= m "")) (err m))
                    (if (number? x) x 1))))]
  (when (not= code 0) (System/exit code)))
