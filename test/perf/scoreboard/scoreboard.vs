(ns perfc.scoreboard
  "scoreboard — VS against JVM Clojure on the operation table, from one command:
     vs bench [--runs 3] [--n-vs 100000] [--n-jvm 1000000] [--out <rows.tsv>] [--prog <rows.clj> --ns <ns>]
              [--long-overflow wrap|throw]
   It runs test/perf/scoreboard/prim_rows.clj the way anyone runs a program in each language — `vs run <file> <n>` and
   `clojure -M -i <file> -e (-main n)` — one untimed run a side, then K fresh processes a side, and prints for every row
   the median of the processes' medians and their spread (ns an operation), VS ÷ JVM, and whether VS's answers agree
   with the JVM's (one more JVM process at the VS n answers that); then one geomean of the ratios.
   VS is a language: the board runs it as it runs `clojure`, with no engine, no environment and no switch of its own.
   How a `vs run` runs — which tier, how many threads, the run cache — is VS's default, and a row that is slow or
   interpreted under that default is VS's defect, fixed in VS, never routed around here. Before (to 935687f0eb4) the
   board picked an engine (--engine native|wasmtime|both) and ran VS under VS_ENGINE, VS_RUN_ENGINE=native,
   VS_MAX_THREADS=1 and VS_MESH_RUN_CACHE_SKIP=1: a path no user's `vs run` takes. The board inherits the environment it
   is started in, as any program does; the receipt names each variable of `vs-env-names` that environment sets (a
   probe pair is VALUESCRIPT_PATH=<builder.wasm>, another cache XDG_CACHE_HOME=<dir>).
   `vs bench` compiles this program once and runs it over its tree; by hand, on a host that serves vs.host's :proc family:
     bin/vs compile test/perf/scoreboard/scoreboard.vs -o <work>/scoreboard.wasm
     src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ <work>/scoreboard.wasm [--root <tree, absolute>] …
   (--root defaults to the working directory). It runs on Linux and macOS: the machine line reads /proc where there is
   one, else sysctl; a digest is sha256sum's, else `shasum -a 256`'s.
   The last line:
     scoreboard: GEOMEAN VS÷JVM ×<g> · <n> rows · <K> processes a side · answers <agree>/<n>
   THE STORED TABLE (coordinator's ruling, 2026-12-02 2:12 PM ET): prim_rows also prints `SROW` lines — a record, a
   two-key map and a two-element vector, each built and stored through an atom every iteration. They are a second
   table printed beside the 31 rows, with their own line just above the headline's:
     scoreboard: STORED GEOMEAN VS÷JVM ×<g> · <n> rows · <K> processes a side · answers <agree>/<n>
   They are never part of the headline geomean; an answer that differs there fails the run all the same. In --out's
   TSV the last column, `table`, is `rows` or `stored`.
   A row whose VS median reads 0.0 ns measured nothing: the run FAILS, naming it, and prints no geomean. The table is the
   same 31 rows every run or there is no headline (John 2026-12-16: "I'd like the bench to actually be a bench"; from
   2026-12-08 such a row was counted `unrated` and left out of the geomean, so the headline averaged fewer rows unseen —
   after landing #19, 25 of 31).
   THE OVERFLOW MODE (type-system unit N; docs/type-system/UN-one-number-system.md §2.4a): --long-overflow throw runs
   every VS process as `vs run --long-overflow throw <file> <n>` — the rows compiled with + - * inc dec throwing past
   the long range, as the JVM's do — and the VS line of the receipt shows the command; the default (wrap) adds nothing
   to it. The JVM side is the same in both.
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

(defn text-of
  "a file's text, or nil where there is none (/proc on macOS)"
  [p]
  (try (slurp p) (catch Exception _ nil)))

(defn sysctl [k] (sh-line ["sysctl" "-n" k] {}))

(defn load-of
  "the 1-, 5- and 15-minute load: /proc/loadavg, or where there is no /proc sysctl's vm.loadavg (`{ 1.92 2.01 2.10 }`).
   MEASURED before (John's Mac, main a03a7af9dd8, 2026-12-08 ~8:05 PM ET): the board stopped at its first line,
   `/proc/loadavg (No such file or directory)`, having read /proc alone."
  []
  (let [s (or (text-of "/proc/loadavg") (sysctl "vm.loadavg"))]
    (str/join " " (take 3 (remove (fn [t] (or (= t "{") (= t "}") (= t ""))) (str/split (str/trim s) #" +"))))))

(defn machine []
  (if-let [ci (text-of "/proc/cpuinfo")]
    (let [ls (str/split-lines ci)
          model (some (fn [l] (when (str/starts-with? l "model name") (str/trim (second (str/split l #":" 2))))) ls)
          cores (count (filter (fn [l] (str/starts-with? l "processor")) ls))
          mem (some (fn [l] (when (str/starts-with? l "MemTotal:") (str/trim (subs l 9))))
                    (str/split-lines (or (text-of "/proc/meminfo") "")))]
      (str (or model "-") " · " cores " cores · " (or mem "-")))
    (let [b (parse-long (sysctl "hw.memsize"))]
      (str (sysctl "machdep.cpu.brand_string") " · " (sysctl "hw.ncpu") " cores · " (if b (str (quot b 1024) " kB") "-")))))

(defn hex64? [s]
  (and (= 64 (count s)) (every? (fn [c] (str/includes? "0123456789abcdef" (str c))) s)))

(defn digest16
  "the first 16 hex digits of a file's SHA-256: sha256sum's, else `shasum -a 256`'s (macOS ships the second), else -"
  [f]
  (let [one (fn [argv] (try (let [d (first (str/split (sh-line argv {}) #" +"))] (when (hex64? d) d))
                            (catch Exception _ nil)))
        d (or (one ["sha256sum" f]) (one ["shasum" "-a" "256" f]))]
    (if d (subs d 0 16) "-")))

(defn vs-id
  "what names the VS the board ran: the launcher's digest and the engine pack's pin"
  [root]
  (let [aot (str root "/src/engine/aot/out")
        pin (str/trim (or (text-of (str aot "/pin.unpacked")) "-"))]
    (str "out/vs " (digest16 (str aot "/vs")) " · pin.unpacked " (subs pin 0 (min 12 (count pin))))))

(def vs-env-names
  "the variables that change how a `vs run` runs, named in the receipt when the environment the board was started in
   sets them. The board sets none of them, as it sets none for the JVM."
  ["VALUESCRIPT_PATH" "XDG_CACHE_HOME" "VS_ENGINE" "VS_RUN_ENGINE" "VS_MAX_THREADS" "VS_WORKERS" "VS_PROMOTE"
   "VS_INTERP" "VS_MESH_RUN_CACHE" "VS_MESH_RUN_CACHE_SKIP" "VS_LINK_CORE"])


(defn rate
  "VS's rows against the JVM's: {name {:vs :ratio :agree :unrated}}"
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


(def usage
  "usage: vs bench [--runs 3] [--n-vs 100000] [--n-jvm 1000000] [--out <rows.tsv>] [--prog <rows.clj> --ns <ns>] [--long-overflow wrap|throw] (by hand: scoreboard.wasm [--root <tree, absolute>] …)")

(defn measure [args]
  (let [root (or (arg args "--root" nil) (System/getenv "PWD"))
        k (parse-long (arg args "--runs" "3"))
        nvs (arg args "--n-vs" "100000")
        njvm (arg args "--n-jvm" "1000000")
        out (arg args "--out" nil)
        ;; --prog / --ns: another row file of the same shape (ROW / SROW lines, a -main of n) — the lever benches,
        ;; test/perf/scoreboard/lever_rows.clj (perfc.lever-rows); an absolute --prog is read where it is
        prog (arg args "--prog" "test/perf/scoreboard/prim_rows.clj")
        pns (arg args "--ns" "scoreboard.prim-rows")
        ovf (arg args "--long-overflow" "wrap")]
    (when (or (nil? root) (not (str/starts-with? root "/")) (nil? k) (< k 1) (not (contains? #{"wrap" "throw"} ovf)))
      (throw (ex-info usage {:exit 2})))
    (let [pair (System/getenv "VALUESCRIPT_PATH")
          builder (or pair (str root "/src/vs/kernel/wasm/valuescript.wasm"))
          vs-argv (if (= ovf "throw")
                    [(str root "/bin/vs") "run" "--long-overflow" "throw" prog nvs]
                    [(str root "/bin/vs") "run" prog nvs])
          ;; the JVM runs from an empty directory whose deps.edn is {} (docs/wave8-perf/RUNBOOK.md): the tree's own deps.edn
          ;; names git dependencies that are no part of the operation table
          jdir (let [d (sh-line ["mktemp" "-d"] {})] (spit (str d "/deps.edn") "{}\n") d)
          jvm-argv (fn [n] ["clojure" "-M" "-i" (if (str/starts-with? prog "/") prog (str root "/" prog)) "-e" (str "(" pns "/-main \"" n "\")")])
          at (sh-line ["date" "+%Y-%m-%d %I:%M %p ET"] {:env {"TZ" "America/New_York"}})
          commit (sh-line ["git" "-C" root "rev-parse" "--short=12" "HEAD"] {})
          jv (let [r (sh ["java" "-version"] {})]
               (or (some (fn [l] (when (str/includes? l "version") (str/trim l))) (str/split-lines (str (:out r) (:err r)))) "-"))
          set-env (keep (fn [n] (when-let [v (System/getenv n)] (str n "=" v))) vs-env-names)
          load0 (load-of)
          ;; THE UNTIMED RUN, one a side at n 1000: a program's first run in either language pays what its second does
          ;; not (VS compiles the file; clojure computes the classpath), and no timed process is a first run. Nothing
          ;; else is done for VS: if its later runs are slow, the board shows it.
          _ (doseq [[label argv dir] [["VS" (conj (pop vs-argv) "1000") root] ["JVM" (jvm-argv "1000") jdir]]]
              (let [r (sh argv {:cwd dir})]
                (when (or (not= 0 (:exit r)) (empty? (parse-rows (:out r) "ROW")))
                  (throw (ex-info (str label " untimed run: exited " (:exit r) ": " (tail (str (:out r) "\n" (:err r)))) {:exit 1})))
                (err "scoreboard: " label " untimed run done")))
          vl0 (load-of)
          vouts (side "VS" k (fn [] (sh vs-argv {:cwd root})))
          vload (str vl0 " → " (load-of))
          jl0 (load-of)
          jouts (side "JVM" k (fn [] (sh (jvm-argv njvm) {:cwd jdir})))
          jaouts (side "JVM answers" 1 (fn [] (sh (jvm-argv nvs) {:cwd jdir})))
          jload (str jl0 " → " (load-of))
          load1 (load-of)
          ;; one table per tag, all from the same processes: ROW = the 31 rows of the headline; SROW = the stored table
          ;; (a value built and stored through an atom every iteration), printed beside it with its own geomean
          table (fn [tag]
                  (let [[jn jvm] (summarize jouts tag)
                        [_ jans] (summarize jaouts tag)
                        [vn vs] (summarize vouts tag)
                        names (if (seq vn) vn jn)
                        rated (rate names vs jvm jans)]
                    {:names names :jvm jvm :jans jans :rated rated
                     :sorted (sort-by (fn [nm] (- (or (:ratio (get rated nm)) 0.0))) names)}))
          main (table "ROW")
          stored (table "SROW")
          stat (fn [v] (if v (str (f1 (:med v)) " [" (f1 (:lo v)) "–" (f1 (:hi v)) "]") "-"))
          print-table (fn [t]
                        (println (str (pad "row" 18) (pad "VS ns [lo–hi]" 34) (pad "÷JVM" 10) (pad "JVM ns [lo–hi]" 28) "answers"))
                        (doseq [nm (:sorted t)]
                          (let [j (get (:jvm t) nm)
                                r (get (:rated t) nm)]
                            (println (str (pad nm 18)
                                          (pad (stat (:vs r)) 34)
                                          (pad (if (:ratio r) (str "×" (f1 (:ratio r))) (if (:unrated r) "0 ns" "-")) 10)
                                          (pad (stat j) 28)
                                          (if (:agree r) "agree" (str "DIFFER vs " (:ans r) " jvm " (:ans (get (:jans t) nm)))))))))
          geo-line (fn [t what]
                     (let [rs (vals (:rated t))
                           ratios (keep :ratio rs)
                           unrated (count (filter :unrated rs))
                           agree (count (filter :agree rs))]
                       (if (> unrated 0)
                         {:agree? false
                          :line (str "scoreboard: " what " FAILED · " unrated " of " (count (:names t))
                                     " rows read 0 ns on VS, so measured nothing: "
                                     (str/join " " (filter (fn [nm] (:unrated (get (:rated t) nm))) (:names t))))}
                         {:agree? (= agree (count (:names t)))
                          :line (str "scoreboard: " what " VS÷JVM ×" (f1 (geomean ratios)) " · "
                                     (count ratios) " rows"
                                     " · " k " processes a side · answers " agree "/" (count (:names t)))})))]
      (println (str "scoreboard: " pns " (" prog ") ·") at)
      (println "  machine:" (machine) "· load" load0 "→" load1)
      (println "  tree:" commit "· builder" (digest16 builder) (if pair "(VALUESCRIPT_PATH)" "(the tree's shipped pair)") "·" jv)
      (println "  VS: " (vs-id root) "·" (str/join " " vs-argv) "×" k "· load" vload "· after one untimed run at n 1000"
               (if (seq set-env) (str "· the environment sets " (str/join " " set-env)) "· the environment sets none of VS's switches"))
      (println "  JVM:" (str "(cd " jdir ", deps.edn {})") (str/join " " (jvm-argv njvm)) "×" k "· load" jload "· after one untimed run at n 1000")
      (print-table main)
      (when (seq (:names stored))
        (println "stored values — a value built and stored through an atom every iteration; beside the rows above, not in the headline")
        (print-table stored))
      (when out
        (spit out (apply str "row\tvs_med\tvs_lo\tvs_hi\tjvm_med\tjvm_lo\tjvm_hi\tratio\tanswers\ttable\n"
                         (for [tw [[main "rows"] [stored "stored"]] nm (:names (first tw))]
                           (let [t (first tw) what (second tw)
                                 r (get (:rated t) nm) v (:vs r) j (get (:jvm t) nm)]
                             (str nm "\t" (:med v) "\t" (:lo v) "\t" (:hi v) "\t" (:med j) "\t" (:lo j) "\t" (:hi j)
                                  "\t" (:ratio r) "\t" (if (:agree r) "agree" "differ") "\t" what "\n"))))))
      ;; the stored table's geomean first, the headline's last: the last line stays the 31 rows'
      (let [sline (when (seq (:names stored)) (geo-line stored "STORED GEOMEAN"))
            line (geo-line main "GEOMEAN")]
        (when sline (println (:line sline)))
        (println (:line line))
        (if (and (:agree? line) (or (nil? sline) (:agree? sline))) 0 1)))))

(let [code (try (if (= (first *command-line-args*) "--self-test") (self-test) (measure (vec *command-line-args*)))
                (catch Exception e
                  (let [m (ex-message e) x (:exit (ex-data e))]
                    (when (and m (not= m "")) (err m))
                    (if (number? x) x 1))))]
  (when (not= code 0) (System/exit code)))
