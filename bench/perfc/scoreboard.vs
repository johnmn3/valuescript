(ns perfc.scoreboard
  "scoreboard — Perf-C, wave 8, P0; two engines, bench seat (perf research Q3), 2026-12-02: the operation table from ONE
   command on ONE box, with its receipt. It runs bench/perfc/prim_rows.clj on VS — the native engine (the prebuilt the
   product path runs, spike/chicory-selfhost/aot/out/vs) and/or the wasmtime leg (VS_ENGINE=wasmtime), one worker, the
   run cache off — and on JVM Clojure, K fresh processes a side, and prints for every row: the median of the processes'
   medians and their spread (ns an operation), VS ÷ JVM per engine, and whether each engine's answers agree with the
   JVM's (one more JVM process at the VS n answers that). Then one geomean of the ratios per engine. Compiled once, run
   under a host that serves the :proc family:
     bin/vs compile bench/perfc/scoreboard.vs -o <work>/scoreboard.wasm
     vs-aot --host --inherit-env --dir /::/ <work>/scoreboard.wasm --root <tree, absolute> [--engine native|wasmtime|both]
            [--runs 3] [--n-vs 100000] [--n-jvm 1000000] [--pair <builder.wasm>] [--cache <dir>] [--out <rows.tsv>]
            [--route front|leg-compile] [--jvm-from <rows.tsv>]
   --cache <dir> runs the VS processes with XDG_CACHE_HOME=<dir> (a fresh directory for a baseline).
   --engine both (the default) scores the native engine and the wasmtime leg against ONE set of JVM processes.
   --pair runs VS on a probe pair (VALUESCRIPT_PATH) instead of the tree's shipped pair.
   --route (bench seat, 2026-12-02): how the NATIVE side gets its program. `front` (the default without --pair) is the
     product path, `bin/vs run`. `leg-compile` (the default with --pair) compiles the program ONCE on the wasmtime leg,
     linked over the builder (VS_LINK_CORE=0), and runs that module on the native engine with vs-aot — the native front
     pointed at another builder would rebuild itself first (docs/wave8-perf/RUNBOOK.md, Traps). A candidate pair is
     compared with the shipped pair THROUGH THE SAME ROUTE: `--route leg-compile` without --pair is that baseline.
     MEASURED on the shipped pair (lever agent PATHS, 2026-12-02, exclusive box): vec-nth 828 / 761 ns by `front`,
     817 / 822 by `leg-compile`; kw-eq 23.1 / 22.0 and 21.8 / 21.6.
   --jvm-from <rows.tsv> reads the JVM column from an earlier run's --out file instead of running the K JVM processes
     (the one JVM process that answers at the VS n still runs): a before/after pair then shares one JVM column, so
     their ratios move with VS alone. The receipt names the file.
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

(defn num-or-nil [s]
  (let [s (str s) d (parse-double s)]
    (if (nil? d) (let [n (parse-long s)] (if (nil? n) nil (double n))) d)))

(defn tsv-jvm
  "--jvm-from: the JVM column of an earlier --out file, one table's rows (`rows` or `stored`): {name {:med :lo :hi}}.
   A file written before the stored table has no `table` column: all of its rows are `rows`. A row is read once (the
   file repeats it per engine with the same JVM numbers); a row with no JVM median is left out."
  [text table]
  (let [ls (vec (remove str/blank? (str/split-lines (str text))))
        hdr (if (empty? ls) [] (str/split (nth ls 0) #"\t"))
        col (fn [nm] (loop [i 0] (if (< i (count hdr)) (if (= (nth hdr i) nm) i (recur (inc i))) -1)))
        cr (col "row") cm (col "jvm_med") cl (col "jvm_lo") ch (col "jvm_hi") ct (col "table")]
    (if (or (< cr 0) (< cm 0) (< cl 0) (< ch 0))
      {}
      (loop [i 1 m {}]
        (if (< i (count ls))
          (let [t (str/split (nth ls i) #"\t")
                n (count t)
                tb (if (and (>= ct 0) (< ct n)) (nth t ct) "rows")
                med (if (< cm n) (num-or-nil (nth t cm)) nil)]
            (if (and (= tb table) (< cr n) (< ch n) (not (nil? med)) (not (contains? m (nth t cr))))
              (recur (inc i) (assoc m (nth t cr) {:med med :lo (num-or-nil (nth t cl)) :hi (num-or-nil (nth t ch))}))
              (recur (inc i) m)))
          m)))))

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

(def tsv-sample
  "--self-test: an --out file of today's shape (two tables, each row once per engine) and one of the shape before the
   stored table (no `table` column)"
  (str "row\tengine\tvs_med\tvs_lo\tvs_hi\tjvm_med\tjvm_lo\tjvm_hi\tratio\tanswers\ttable\n"
       "long-add\tnative\t0.37\t0.37\t0.39\t0.467\t0.451\t0.654\t0.8\tagree\trows\n"
       "kw-eq\tnative\t19.3\t18.6\t20.6\t1.19\t1.1\t1.3\t16.2\tagree\trows\n"
       "long-add\twasmtime\t0.93\t0.92\t0.97\t0.467\t0.451\t0.654\t2.0\tagree\trows\n"
       "stored-vec2\tnative\t7397.0\t7311.5\t7620.1\t26.4\t26.0\t28.9\t280.3\tagree\tstored\n"
       "no-jvm\tnative\t1.0\t1.0\t1.0\t\t\t\t\tdiffer\trows\n"))

(def tsv-old-sample
  (str "row\tengine\tvs_med\tvs_lo\tvs_hi\tjvm_med\tjvm_lo\tjvm_hi\tratio\tanswers\n"
       "vec-nth\tnative\t838.4\t800.0\t850.0\t11.11\t10.8\t11.3\t75.5\tagree\n"))

(defn tsv-cases []
  (let [rows (tsv-jvm tsv-sample "rows") stored (tsv-jvm tsv-sample "stored") old (tsv-jvm tsv-old-sample "rows")]
    [["jvm-from: a row's median" (:med (get rows "long-add")) 0.467]
     ["jvm-from: a row's hi" (:hi (get rows "kw-eq")) 1.3]
     ["jvm-from: rows read once, the stored table apart, a row with no JVM left out" (count rows) 2]
     ["jvm-from: the stored table" (:lo (get stored "stored-vec2")) 26.0]
     ["jvm-from: a file with no table column is all rows" (:med (get old "vec-nth")) 11.11]
     ["jvm-from: and has no stored rows" (count (tsv-jvm tsv-old-sample "stored")) 0]]))

(defn self-test []
  (let [bad (remove (fn [[x want]] (= (f1 x) want)) self-cases)
        tbad (remove (fn [c] (= (nth c 1) (nth c 2))) (tsv-cases))
        n (+ (count self-cases) (count (tsv-cases)))]
    (doseq [[x want] bad] (err "scoreboard --self-test: (f1 " x ") answered " (f1 x) ", want " want))
    (doseq [c tbad] (err "scoreboard --self-test: " (nth c 0) " answered " (nth c 1) ", want " (nth c 2)))
    (println (str "scoreboard --self-test: " (- n (count bad) (count tbad)) "/" n " pass"))
    (if (and (empty? bad) (empty? tbad)) 0 1)))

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
   was built in, so a baseline starts from a fresh cache."
  [engine pair cache lc]
  (let [e (if (= engine "wasmtime")
            {"VS_ENGINE" "wasmtime" "VS_MAX_THREADS" "1" "VS_WORKERS" nil "VS_MESH_RUN_CACHE_SKIP" "1"}
            {"VS_ENGINE" nil "VS_MAX_THREADS" "1" "VS_WORKERS" nil "VS_MESH_RUN_CACHE_SKIP" "1"})
        e (if pair (assoc e "VALUESCRIPT_PATH" pair) e)
        ;; the leg-compile route links a program over the BUILDER (what a probe pair, which has no core beside it,
        ;; does anyway), so the shipped pair is compared through the same link
        e (if lc (assoc e "VS_LINK_CORE" "0") e)]
    (if cache (assoc e "XDG_CACHE_HOME" cache) e)))

(defn engine-id
  "what names an engine in the receipt: the wasmtime version, or the native engine's binary digest and its pin"
  [engine root]
  (if (= engine "wasmtime")
    (sh-line ["wasmtime" "--version"] {})
    (let [aot (str root "/spike/chicory-selfhost/aot/out")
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
        route (arg args "--route" (if pair "leg-compile" "front"))
        lc (= route "leg-compile")
        jvm-from (arg args "--jvm-from" nil)]
    (when (or (nil? root) (not (str/starts-with? root "/")) (nil? k) (< k 1) (nil? engines)
              (not (or lc (= route "front"))))
      (throw (ex-info "usage: scoreboard --root <tree, absolute> [--engine native|wasmtime|both] [--runs 3] [--n-vs 100000] [--n-jvm 1000000] [--pair <builder.wasm>] [--cache <dir>] [--out <rows.tsv>] [--route front|leg-compile] [--jvm-from <rows.tsv>]" {:exit 2})))
    (let [prog "bench/perfc/prim_rows.clj"
          builder (if pair pair (str root "/src/vs/kernel/wasm/valuescript.wasm"))
          vs-argv [(str root "/bin/vs") "run" prog nvs]
          ;; THE LEG-COMPILE ROUTE: the program compiled once on the leg, linked over the builder, and that module run on
          ;; the native engine by vs-aot (its first run builds the module's native object: the prime pays it)
          native-lc (and lc (some #{"native"} engines))
          cwasm (when native-lc (str (sh-line ["mktemp" "-d"] {}) "/prim_rows.wasm"))
          compile-argv [(str root "/bin/vs") "compile" prog "-o" (str cwasm)]
          aot-argv (fn [n] [(str root "/spike/chicory-selfhost/aot/out/vs-aot") "--host" "--inherit-env" "--dir" "/::/" (str cwasm) n])
          run-argv (fn [e n] (if (and lc (= e "native")) (aot-argv n) [(str root "/bin/vs") "run" prog n]))
          ;; the JVM runs from an empty directory whose deps.edn is {} (docs/wave8-perf/RUNBOOK.md): the tree's own deps.edn
          ;; names git dependencies that are no part of the operation table
          jdir (let [d (sh-line ["mktemp" "-d"] {})] (spit (str d "/deps.edn") "{}\n") d)
          jvm-argv (fn [n] ["clojure" "-M" "-i" (str root "/" prog) "-e" (str "(perfc.prim-rows/-main \"" n "\")")])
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
          ;; the prime runs with VS_RUN_ENGINE=native, which builds it before the run, so the timed processes run it
          ;; native from their start. MEASURED (E1, main 82d7f54737, fresh cache, docs/perf-research/BENCH-VALIDITY.md):
          ;; long-add 29.9 ns in a cold first process, 0.37 ns in the next; protocol-mono 46,635 against 1,382.
          ;; On the leg the prime pays the program's compile; its rows are not read.
          compiled (when native-lc
                     (let [r (sh compile-argv {:cwd root :env (engine-env "wasmtime" pair cache lc)})]
                       (when (not= 0 (:exit r))
                         (throw (ex-info (str "VS native, leg-compile: the compile exited " (:exit r) ": " (tail (str (:out r) "\n" (:err r)))) {:exit 1})))
                       (err "scoreboard: VS native program compiled on the leg (linked over the builder)")
                       true))
          primed (reduce (fn [acc e]
                           (let [r (sh (run-argv e "1000")
                                       {:cwd root :env (if (and (= e "native") (not lc)) (assoc (engine-env e pair cache lc) "VS_RUN_ENGINE" "native") (engine-env e pair cache lc))})]
                             (when (or (not= 0 (:exit r)) (empty? (parse-rows (:out r) "ROW")))
                               (throw (ex-info (str "VS " e " prime: exited " (:exit r) ": " (tail (str (:out r) "\n" (:err r)))) {:exit 1})))
                             (err "scoreboard: VS " e " primed")
                             (conj acc e)))
                         [] engines)
          runs (reduce (fn [acc e]
                         (let [l0 (load-of)
                               outs (side (str "VS " e) k (fn [] (sh (run-argv e nvs) {:cwd root :env (engine-env e pair cache lc)})))]
                           (assoc acc e {:outs outs :load (str l0 " → " (load-of)) :id (engine-id e root)})))
                       {} engines)
          jl0 (load-of)
          jouts (if jvm-from [] (side "JVM" k (fn [] (sh (jvm-argv njvm) {:cwd jdir}))))
          jtext (when jvm-from (slurp jvm-from))
          jaouts (side "JVM answers" 1 (fn [] (sh (jvm-argv nvs) {:cwd jdir})))
          jload (str jl0 " → " (load-of))
          load1 (load-of)
          lead (first engines)
          ;; one table per tag, all from the same processes: ROW = the 31 rows of the headline; SROW = the stored table
          ;; (a value built and stored through an atom every iteration), printed beside it with its own geomean
          table (fn [tag]
                  (let [[jn jvm] (if jvm-from [nil (tsv-jvm jtext (if (= tag "ROW") "rows" "stored"))] (summarize jouts tag))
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
      (println "scoreboard: prim_rows ·" at)
      (println "  machine:" (machine) "· load" load0 "→" load1)
      (println "  tree:" commit "· builder" bsha (if pair "(probe pair)" "(the tree's shipped pair)") "·" jv)
      (doseq [e engines]
        (let [r (get runs e)]
          (println (str "  VS " e ": ") (:id r) "·" (env-str (engine-env e pair cache lc)) (str/join " " (run-argv e nvs)) "×" k
                   "· load" (:load r)
                   (if (some #{e} primed)
                     (str "· primed by one untimed run at n 1000" (if (and (= e "native") (not lc)) " under VS_RUN_ENGINE=native" ""))
                     "")
                   (if (and lc (= e "native"))
                     (str "· route leg-compile: " (env-str (engine-env "wasmtime" pair cache lc)) " " (str/join " " compile-argv) ", once")
                     ""))))
      (if jvm-from
        (println "  JVM:  column read from" jvm-from "(not re-run) · answers: one process at n" nvs "· load" jload)
        (println "  JVM: " (str "(cd " jdir ", deps.edn {})") (str/join " " (jvm-argv njvm)) "×" k "· load" jload))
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
