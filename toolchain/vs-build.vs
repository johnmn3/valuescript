(ns vs.tool.vs-build
  "vs-build — the build's decisions in the language (docs/build-as-library.md change list items 6 and 8; §8 \"pmint2 /
   mint-records / vs-build --plan\"): toolchain/vs-build's plan, toolchain/mint-records' run and pmint2.py's planner.

     vs-build plan <check-out> [<tree>]    the stale set by file and its family, as `toolchain/vs-build --plan` prints it:
                                           `VS-BUILD stale set: <n> records in <m> files (<time> ET)`, then one
                                           `  <kernel|corpus|eve|other> <source> <count>` line a file, sorted by source;
                                           exit 1 (a line on stderr) when a stale record is of no known family.
                                           <check-out>: the records check's output over <tree>/records (its
                                           RECORDS-STALE / RECORDS-DOUBLED lines); <tree> defaults to `.`
     vs-build mint <tree> <cwd> <work-dir> <out-root> [options] core|universe|<path>=<logical> …
                                           mint-records' run: its options, refusals and lines, the reference's reuse and
                                           the sessions (vs.host proc) and the product's copy;
                                           <tree> the tree mint-records lives in, <cwd> resolves relative paths
     vs-build probes <work>                pmint2.py plan2's parse probes' inputs under <work>/parseprobe/<stem>/
     vs-build plan2 <work> <jobs> <out>    pmint2.py plan2 over <work>'s reference dumps and the probes' walls
                                           (<work>/parseprobe/<stem>/wall); PMINT2_RATE_FACTOR (WASI env) as pmint2.py's
     vs-build tasks <work> <plan> <jobs>   pmint2.py run2's tasks: each closure checked, each worker input written to
                                           <work>/par2/f<i>t<j>/ses/, the `RUN2:` line, the tasks longest first

   `mint` runs its sessions and the builder's precompile through vs.host's proc family (the native host:
   `vs-aot --host --dir /::/ vs-build.wasm …`), `jobs` at a time, and writes, stamps and checks the records in process
   (vs.toolchain.records) — pmint2.py's / pmint.py's argv, cwd, stdin and outputs. Still named, not run (a SPAWN line;
   `mint --partition` exits 3): the partitioned path, the probes and tasks of `probes` / `tasks`, and the build steps
   `plan` names. Exit 0 · 1 a refusal · 2 usage · 3 a step not yet run from here.
   Solution code (rule 16): every computation here is the language's own."
  {:vs/lang true}
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.mintplan :as mp]
            [vs.toolchain.records :as records]
            [vs.host :as host]
            [vs.toolchain.sha256 :as sha]
            [vs.toolchain.text :as text]
            [vs.file :as file]))

(defn- fail [msg] (binding [*out* *err*] (println msg)) (System/exit 1))

;; ── the clock, US Eastern (date '+%I:%M:%S %p ET' under TZ=America/New_York) ──────────────────────────────────────

(defn- fdiv [a q] (let [r (quot a q)] (if (and (< a 0) (not= (* r q) a)) (dec r) r)))

(defn- days-from-civil [y m d]
  (let [y (if (<= m 2) (dec y) y)
        era (fdiv y 400) yoe (- y (* era 400))
        doy (+ (quot (+ (* 153 (if (> m 2) (- m 3) (+ m 9))) 2) 5) (dec d))
        doe (+ (* yoe 365) (quot yoe 4) (- 0 (quot yoe 100)) doy)]
    (+ (* era 146097) doe -719468)))

(defn- civil-year [days]
  (let [z (+ days 719468) era (fdiv z 146097) doe (- z (* era 146097))
        yoe (quot (- (+ doe (quot doe 36524)) (quot doe 1460) (quot doe 146096)) 365)
        doy (- doe (- (+ (* 365 yoe) (quot yoe 4)) (quot yoe 100)))
        mp (quot (+ (* 5 doy) 2) 153) m (if (< mp 10) (+ mp 3) (- mp 9))]
    (+ yoe (* era 400) (if (<= m 2) 1 0))))

(defn- weekday [days] (let [r (- (+ days 4) (* 7 (fdiv (+ days 4) 7)))] r))   ;; 0 Sunday

(defn- nth-sunday [y m k] (let [d1 (days-from-civil y m 1) w (weekday d1)] (+ d1 (- 7 w) (if (= w 0) -7 0) (* 7 (dec k)))))

(defn- two [n] (if (< n 10) (str "0" n) (str n)))

(defn et-clock
  "the wall clock at UTC epoch milliseconds ms in US Eastern: `hh:mm:ss AM ET` (EDT from 2:00 the second Sunday of
   March to 2:00 the first Sunday of November)"
  [ms]
  (let [s (fdiv ms 1000)
        y (civil-year (fdiv s 86400))
        on (+ (* (nth-sunday y 3 2) 86400) (* 7 3600))
        off (+ (* (nth-sunday y 11 1) 86400) (* 6 3600))
        loc (- s (* 3600 (if (and (>= s on) (< s off)) 4 5)))
        sod (- loc (* 86400 (fdiv loc 86400)))
        h (quot sod 3600) mi (quot (- sod (* h 3600)) 60) sec (- sod (* h 3600) (* mi 60))
        h12 (let [x (- h (* 12 (quot h 12)))] (if (= x 0) 12 x))]
    (str (two h12) ":" (two mi) ":" (two sec) " " (if (< h 12) "AM" "PM") " ET")))

;; ── the stale set ────────────────────────────────────────────────────────────────────────────────────────────────

(defn- latin1-of-utf8
  "the bytes Python's print of a latin-1-read name wrote, read back: each two-byte UTF-8 sequence of a code point below
   256 as that byte"
  [s]
  (if (loop [i 0] (if (< i (count s)) (if (> (.charCodeAt s i) 127) false (recur (inc i))) true))
    s
    (do (b/init-bytes!)
        (let [out (mp/buf)]
          (loop [i 0]
            (when (< i (count s))
              (let [c (.charCodeAt s i)]
                (if (and (or (= c 194) (= c 195)) (< (inc i) (count s)))
                  (do (mp/buf-add! out (b/byte-str (bit-or (bit-shift-left (bit-and c 3) 6) (bit-and (.charCodeAt s (inc i)) 63))))
                      (recur (+ i 2)))
                  (do (mp/buf-add! out (subs s i (inc i))) (recur (inc i)))))))
          (mp/buf-str out)))))

(defn stale-names
  "the names the check's RECORDS-STALE and RECORDS-DOUBLED lines name, in order"
  [text]
  (let [n (count text) out (mp/buf)]
    (loop [p 0]
      (when (< p n)
        (let [e (let [i (mp/index-of text "\n" p)] (if (< i 0) n i))
              line (subs text p e)]
          (cond
            (mp/starts-with? line "RECORDS-STALE ")
            (let [rest (subs line 14) sp (let [i (.indexOf rest " ")] (if (< i 0) (count rest) i)) t (subs rest 0 sp)]
              (mp/buf-add! out (latin1-of-utf8 (if (mp/starts-with? rest (str t " built against an older ")) t (subs t 0 (dec (count t)))))))
            (mp/starts-with? line "RECORDS-DOUBLED ")
            (let [rest (subs line 16) sp (let [i (.indexOf rest " ")] (if (< i 0) (count rest) i))]
              (mp/buf-add! out (latin1-of-utf8 (subs rest 0 sp)))))
          (recur (inc e)))))
    out))

(defn record-sources
  "every record of the tree (records.py all_defs: <root>/<ns>/<name>/record, a namespace dir not starting with `.`)
   -> [names sources]: each record's `name` line and its last `source` line's first field (records.py read_record)"
  [root]
  (let [names (mp/buf) srcs (mp/buf)
        pre (str root "/") np (count pre)]
    (doseq [p (file-seq root)]
      (let [n (count p)]
        (when (and (> n (+ np 7)) (mp/starts-with? p pre) (= (subs p (- n 7)) "/record") (not= (.charCodeAt p np) 46))
          (let [s1 (mp/index-of p "/" np) s2 (if (< s1 0) -1 (mp/index-of p "/" (inc s1)))]
            (when (and (> s1 np) (= s2 (- n 7)) (> s2 (inc s1)))
              (let [t (file/read-file p) tn (count t)]
                (loop [q 0 name nil src nil]
                  (if (< q tn)
                    (let [e (let [i (mp/index-of t "\n" q)] (if (< i 0) tn i))
                          sp (let [i (mp/index-of (subs t q e) " " 0)] (if (< i 0) e (+ q i)))
                          tok (subs t q sp)]
                      (cond (= tok "name") (recur (inc e) (if (< (+ q 5) e) (subs t (+ q 5) e) "") src)
                            (= tok "source") (recur (inc e) name (let [z (let [i (if (< (inc sp) e) (mp/index-of (subs t (inc sp) e) " " 0) -1)] (if (< i 0) e (+ (inc sp) i)))]
                                                                   (subs t (min (inc sp) e) z)))
                            :else (recur (inc e) name src)))
                    (do (mp/buf-add! names name) (mp/buf-add! srcs src))))))))))
    [names srcs]))

(def kernel-ports (mapv (fn [p] (str "src/vs/kernel/wasm/" p ".vs")) ["boot" "slab_io" "vars" "program_runtime" "closures"]))

(def corpus
  (mapv (fn [f] (str "src/vs/" f))
        ["reader.vs" "ir.vs" "analyzer_scope.vs" "macros.vs" "analyzer.vs" "core.vs" "jit/wasm_numtype.vs"
         "jit/wasm_builder.vs" "jit_wasm.vs" "jit/runtime_abi.vs" "compiler_utils.vs" "wasm/backend.vs" "wasm/encode.vs"]))

(defn- lines-of
  "the lines of t, each stripped of spaces, tabs and line ends at both ends, the empty ones dropped (Python's
   l.strip() over the file's lines)"
  [t]
  (let [n (count t) ws? (fn [c] (or (= c 32) (= c 9) (= c 10) (= c 13) (= c 11) (= c 12)))]
    (loop [p 0 out []]
      (if (>= p n)
        out
        (let [e (let [i (mp/index-of t "\n" p)] (if (< i 0) n i))
              a (loop [a p] (if (and (< a e) (ws? (.charCodeAt t a))) (recur (inc a)) a))
              z (loop [z e] (if (and (> z a) (ws? (.charCodeAt t (dec z)))) (recur (dec z)) z))]
          (recur (inc e) (if (> z a) (conj out (subs t a z)) out)))))))

(defn- member? [v x] (loop [i 0] (cond (= i (count v)) false (= (nth v i) x) true :else (recur (inc i)))))

(defn plan
  "the stale set by file: [[kind source count] …] sorted by source (a record no tree record names: source `None`)"
  [tree check-text]
  (let [[names srcs] (record-sources (str tree "/records"))
        tab (mp/name-table (aget names 0) (mp/buf-n names))
        eve (let [t (file/read-file (str tree "/toolchain/eve-closure.txt"))]
              (lines-of t))
        stale (stale-names check-text)
        ;; per source, its distinct names
        by (loop [i 0 acc {}]
             (if (< i (mp/buf-n stale))
               (let [nm (mp/buf-get stale i) q (mp/name-pos tab nm)
                     src (if (< q 0) "None" (let [s (mp/buf-get srcs q)] (if (nil? s) "None" s)))]
                 (recur (inc i) (assoc acc src (conj (get acc src #{}) nm))))
               acc))
        srcs-sorted (b/sort-strings (vec (keys by)))]
    (mapv (fn [src] [(cond (member? kernel-ports src) "kernel" (member? corpus src) "corpus" (member? eve src) "eve" :else "other")
                     src (count (get by src))])
          srcs-sorted)))

;; ── the records mint's decisions (toolchain/mint-records) ────────────────────────────────────────────────────────

(def universe
  ["src/vs/reader.vs" "src/vs/ir.vs" "src/vs/analyzer_scope.vs" "src/vs/macros.vs" "src/vs/analyzer.vs" "src/vs/core.vs"
   "src/vs/jit/wasm_numtype.vs" "src/vs/jit/wasm_builder.vs" "src/vs/jit_wasm.vs" "src/vs/jit/runtime_abi.vs"
   "src/vs/compiler_utils.vs" "src/vs/wasm/backend.vs" "src/vs/wasm/encode.vs"])

(defn normpath
  "Python's os.path.abspath: a relative path taken against cwd, then `.`, `..` and repeated slashes resolved"
  [cwd p]
  (let [p (if (and (> (count p) 0) (= (.charCodeAt p 0) 47)) p (str cwd "/" p))
        parts (loop [i 0 st 0 out []]
                (if (> i (count p))
                  out
                  (if (or (= i (count p)) (= (.charCodeAt p i) 47))
                    (let [seg (subs p st i)]
                      (recur (inc i) (inc i) (cond (or (= seg "") (= seg ".")) out
                                                   (= seg "..") (if (empty? out) out (pop out))
                                                   :else (conj out seg))))
                    (recur (inc i) st out))))]
    (str "/" (apply str (interpose "/" parts)))))

(defn- basename [p] (let [i (.lastIndexOf p "/")] (if (< i 0) p (subs p (inc i)))))

(defn- exists? [p] (mp/exists? p))

(defn- dir? [p] (mp/dir? p))

(defn- sha-file [p] (sha/hex (file/read-file p)))

(defn- stem-of [base] (if (and (>= (count base) 3) (= (subs base (- (count base) 3)) ".vs")) (subs base 0 (- (count base) 3)) base))

(defn resolve-files
  "[[abs path, logical, base] …] for set names (core, universe) or <path>=<logical> specs (mint-records resolve_files),
   with its two refusals"
  [repo cwd specs]
  (let [files (reduce (fn [acc s]
                        (let [eq (.indexOf s "=")]
                          (cond (>= eq 0) (let [path (subs s 0 eq)] (conj acc [(normpath cwd path) (subs s (inc eq)) (basename path)]))
                                (= s "core") (conj acc [(str repo "/vs/src/vs/core.vs") "src/vs/core.vs" "core.vs"])
                                (= s "universe") (into acc (map (fn [l] [(str repo "/vs/" l) l (basename l)]) universe))
                                :else (fail (str "mint-records: unknown set or spec " (text/quote-str s)
                                                 " (sets: core, universe; or <path>=<logical>)")))))
                      [] specs)]
    (doseq [[path logical _] files]
      (when (not (exists? path)) (fail (str "mint-records: no source at " path " (logical " logical ")"))))
    files))

(defn- state-text [work] (try (file/read-file (str work "/files.json")) (catch Exception e nil)))

(defn- state-get [t k] (when t (let [at (b/json-field-at t 0 k)] (when at (b/json-read t at)))))

(defn- trimmed [t]
  (let [ws? (fn [c] (or (= c 10) (= c 32) (= c 13) (= c 9) (= c 11) (= c 12)))
        e (loop [e (count t)] (if (and (> e 0) (ws? (.charCodeAt t (dec e)))) (recur (dec e)) e))
        a (loop [a 0] (if (and (< a e) (ws? (.charCodeAt t a))) (recur (inc a)) a))]
    (subs t a e)))

(defn reference-current?
  "the recorded reference matches this builder and file set (mint-records reference_current)"
  [work bsha files]
  (let [t (state-text work)]
    (and (some? t)
         (= (state-get t "builder_sha") bsha)
         (= (state-get t "files") files)
         (exists? (str work "/serial-rows.json"))
         (dir? (str work "/root-serial"))
         (exists? (str work "/builder.txt"))
         (let [rec (trimmed (file/read-file (str work "/builder.txt")))]
           (and (exists? rec) (= (sha-file rec) bsha))))))

(defn stale-files
  "the files whose reference dump may not be reused (mint-records stale_files)"
  [work files]
  (let [rows (try (let [s (file/read-file (str work "/serial-rows.json"))]
                    (set (map (fn [p] (mp/json-field-str s p "file")) (b/json-array-positions s 0))))
                  (catch Exception e #{}))]
    (vec (filter (fn [[path logical base]]
                   (let [d (str work "/serial/" (stem-of base)) copy (str d "/" base)]
                     (or (not (contains? rows logical)) (not (exists? (str d "/meta.json"))) (not (exists? copy))
                         (not= (sha-file copy) (sha-file path)))))
                 files))))

(defn- copy-tree!
  "every file under src copied to the same place under dst (shutil.copytree, dirs_exist_ok)"
  [src dst]
  (let [np (count src)]
    (mp/mkdir! dst)
    (doseq [p (rest (file-seq src))]
      (let [q (str dst (subs p np))]
        (if (dir? p) (mp/mkdir! q) (file/write-file q (file/read-file p)))))))

(defn- delete-tree!
  "p and everything under it (shutil.rmtree / os.remove): the walk reversed, so a directory goes after its entries"
  [p]
  (when (exists? p)
    (doseq [q (reverse (vec (file-seq p)))] (mp/delete! q))))

(defn- spawn-gap
  "the step needs a process the launcher spawns (BUILD-CUTOVER.md C9): named, and the run stops, exit 3"
  [what]
  (println (str "MINT-RECORDS-SPAWN: " what " — a host spawn (the launcher's capability); stopping here"))
  (System/exit 3))

;; ── sessions, run by the host (vs.host proc: the native host's process family) ──────────────────────────────────

(def wasm-flags ["-W" "threads=y" "-W" "shared-memory=y" "-W" "exceptions=y" "-W" "max-wasm-stack=67108864"])

(defn- now-s [] (/ (System/currentTimeMillis) 1000.0))

(defn- secs [t0] (- (now-s) t0))

(defn- f1 [x] (mp/py-fixed x 1))

(defn ensure-cwasm
  "pmint2.py ensure_cwasm: the builder's digest-keyed .cwasm under cache (`wasmtime compile` once per builder sha256)
   -> [path seconds]"
  [cache builder]
  (mp/mkdir! cache)
  (let [out (str cache "/builder-" (sha-file builder) ".cwasm")]
    (if (exists? out)
      [out 0.0]
      (let [tmp (str out ".tmp-" (System/currentTimeMillis)) t0 (now-s)
            r (host/proc-run (into (into ["wasmtime" "compile"] wasm-flags) [builder "-o" tmp]))]
        (when (not= (:exit r) 0) (fail (str "wasmtime compile of builder failed rc=" (:exit r))))
        (wasi/path-rename tmp out)
        [out (secs t0)]))))

(defn run-sessions!
  "each spec {:builder :dir :stem :pre} a whole-file session — `wasmtime run <flags> [--allow-precompiled] --dir <dir>::/
   <builder> session <stem>`, cwd the dir, stdin its in.txt, stdout ses.out, stderr ses.err (pmint.py run_session /
   pmint2.py run_session2) — `jobs` at a time, in the specs' order; (done spec rc wall) as each ends"
  [jobs specs done]
  (let [n (count specs)]
    (loop [nx 0 running {}]
      (cond
        (and (< nx n) (< (count running) jobs))
        (let [spec (nth specs nx) builder (:builder spec) dir (:dir spec) stem (:stem spec) pre (:pre spec)
              argv (-> ["wasmtime" "run"] (into wasm-flags) (into (if pre ["--allow-precompiled"] []))
                       (into ["--dir" (str dir "::/") builder "session" stem]))
              id (host/proc-spawn argv {:cwd dir :in :text :in-text (file/read-file (str dir "/in.txt"))
                                        :out :file :out-file (str dir "/ses.out") :err :file :err-file (str dir "/ses.err")})]
          (recur (inc nx) (assoc running id [spec (now-s)])))
        (seq running)
        (let [r (host/proc-wait nil) [spec t0] (get running (:id r))]
          (done spec (:exit r) (secs t0))
          (recur nx (dissoc running (:id r))))
        :else nil))))

(defn- count-rows
  "pmint.py count_rows: the lines of <dir>/ses.out starting `<tag> `, -1 when there is none"
  [dir tag]
  (let [t (try (file/read-file (str dir "/ses.out")) (catch Exception e nil))]
    (if (nil? t)
      -1
      (let [n (count t) pre (str tag " ")]
        (loop [p 0 c 0]
          (if (>= p n)
            c
            (let [e (let [i (mp/index-of t "\n" p)] (if (< i 0) n i))]
              (recur (inc e) (if (mp/starts-with? (subs t p (min e (+ p 2))) pre) (inc c) c)))))))))

(defn- prepare-dump!
  "a reference dump's dir for one file (pmint.py do_serial / pmint2.py do_files): the last session's outputs removed,
   the source copied, meta.json and in.txt written"
  [d srcpath logical base]
  (mp/mkdir! d)
  (doseq [j (mp/list-dir d)]
    (when (or (and (mp/starts-with? j "m") (>= (count j) 5) (= (subs j (- (count j) 5)) ".wasm")) (= j "p.rec") (= j "ses.out") (= j "ses.err"))
      (mp/delete! (str d "/" j))))
  (file/write-file (str d "/" base) (file/read-file srcpath))
  (file/write-file (str d "/meta.json") (str "{\"logical\": " (mp/json-str logical) ", \"base\": " (mp/json-str base) "}"))
  (file/write-file (str d "/in.txt") (mp/load-in-txt base)))

;; JSON with indent=1, as json.dump(…, indent=1) writes the work dir's state: [:obj [k v] …] · a vector · a string ·
;; an integer · [:float x] · [:raw text] (a value read and written back as it was)
(defn- pj [v ind]
  (let [pad (fn [k] (apply str (repeat k " ")))]
    (cond
      (string? v) (mp/json-str v)
      (and (vector? v) (= (first v) :obj))
      (if (= (count v) 1) "{}"
          (str "{\n" (apply str (interpose ",\n" (map (fn [[k x]] (str (pad (inc ind)) (mp/json-str k) ": " (pj x (inc ind)))) (rest v))))
               "\n" (pad ind) "}"))
      (and (vector? v) (= (first v) :float)) (mp/py-repr (second v))
      (and (vector? v) (= (first v) :raw)) (second v)
      (vector? v) (if (empty? v) "[]" (str "[\n" (apply str (interpose ",\n" (map (fn [x] (str (pad (inc ind)) (pj x (inc ind)))) v))) "\n" (pad ind) "]"))
      :else (str v))))

(defn- write-json! [p v] (file/write-file p (pj v 0)))

(defn- raw-rows
  "serial-rows.json's rows as [:obj [k [:raw text]] …] (Python's load and dump give each scalar back as it was written)"
  [work]
  (try (let [s (file/read-file (str work "/serial-rows.json"))]
         (mapv (fn [p] (into [:obj] (map (fn [[k at]] [k [:raw (subs s at (b/json-skip s at))]]) (b/json-entries s p))))
               (b/json-array-positions s 0)))
       (catch Exception e [])))

(defn- row-get [row k] (some (fn [[rk v]] (when (= rk k) v)) (rest row)))

(defn- prev-walls
  "mint-records prev_walls: file -> its last session wall"
  [work]
  (into {} (map (fn [r] [(b/json-str (second (row-get r "file")) 0) (mp/parse-float (second (row-get r "wall")))]) (raw-rows work))))

(defn- write-records!
  "records.py write of each file's dump into root (request 1 its whole file), then stamps and check (in process:
   vs.toolchain.records) -> the check's exit (1 stale or doubled)"
  [vsdir sroot root files minter]
  (doseq [[_ logical base] files]
    (let [d (str sroot "/" (stem-of base))]
      (records/write vsdir d (str d "/ses.out") root [(str "1=" logical ":" base) (str "--minter=" minter)] nil)))
  (records/stamps vsdir root)
  (records/check vsdir root nil))

(defn- py-str-list [xs] (str "[" (apply str (interpose ", " (map text/quote-str xs))) "]"))

(defn do-files
  "pmint2.py do_files: one whole-file session per file on the precompiled builder, `jobs` at a time, longest first (the
   previous mint's wall, else the source's size); then write, stamps, check into out-root -> the rows"
  [vsdir work out-root builder jobs files prev minter]
  (let [[cwasm built] (ensure-cwasm (str work "/cache") builder)
        _ (println (str "FILES builder: " cwasm " (precompile " (f1 built) "s, once per builder sha)"))
        sroot (str work "/serial")
        o (b/sort-indices (fn [i j] (let [a (nth files i) c (nth files j)
                                          wa (get prev (second a) 0.0) wc (get prev (second c) 0.0)]
                                      (or (> wa wc) (and (not (< wa wc)) (> (mp/file-size (first a)) (mp/file-size (first c)))))))
                          (count files))
        order (mapv (fn [k] (nth files (aget o k))) (range (count files)))
        rows (atom [])]
    (mp/mkdir! sroot)
    (doseq [[srcpath logical base] order] (prepare-dump! (str sroot "/" (stem-of base)) srcpath logical base))
    (let [t0 (now-s)]
      (run-sessions! jobs (mapv (fn [[_ logical base]] {:builder cwasm :dir (str sroot "/" (stem-of base)) :stem (stem-of base) :pre true :file logical}) order)
                     (fn [spec rc wall]
                       (let [e (count-rows (:dir spec) "E")]
                         (swap! rows conj [:obj ["file" (:file spec)] ["rc" rc] ["wall" [:float wall]] ["errors" e] ["dir" (:dir spec)] ["jobs" jobs]])
                         (println (str "FILES " (:file spec) ": rc " rc " · session " (f1 wall) "s · E " e)))))
      (let [sessions (secs t0)
            bad (keep (fn [r] (when (or (not= (row-get r "rc") 0) (not= (row-get r "errors") 0)) (row-get r "file"))) @rows)]
        (when (seq bad) (fail (str "file sessions failed: " (py-str-list bad))))
        (let [t1 (now-s) rc (write-records! vsdir sroot out-root files minter)]
          (println (str "FILES: sessions " (f1 sessions) "s wall (" (f1 (reduce + 0.0 (map (fn [r] (second (row-get r "wall"))) @rows)))
                        "s summed, jobs " jobs ") · write+stamps+check " (f1 (secs t1)) "s"))
          (when (not= rc 0) (fail "file-parallel tree check failed"))
          @rows)))))

(defn do-serial
  "pmint.py do_serial at jobs 1 (mint-records --serial): the whole-file sessions on the builder itself, the SERIAL lines
   by file, then write, stamps, check -> the rows"
  [vsdir work out-root builder files minter]
  (let [sroot (str work "/serial") rows (atom [])]
    (mp/mkdir! sroot)
    (doseq [[srcpath logical base] files]
      (let [d (str sroot "/" (stem-of base))]
        (prepare-dump! d srcpath logical base)
        (run-sessions! 1 [{:builder builder :dir d :stem (stem-of base) :pre false}]
                       (fn [spec rc wall]
                         (swap! rows conj [:obj ["file" logical] ["rc" rc] ["wall" [:float wall]] ["errors" (count-rows d "E")] ["dir" d]])))))
    (doseq [r (b/sort-by-index (fn [x y] (< (b/cmp-bytes (row-get x "file") (row-get y "file")) 0)) @rows)]
      (println (str "SERIAL " (row-get r "file") ": rc " (row-get r "rc") " · wall " (f1 (second (row-get r "wall"))) "s · E rows " (row-get r "errors")))
      (when (or (not= (row-get r "rc") 0) (not= (row-get r "errors") 0)) (fail (str "serial session failed for " (row-get r "file")))))
    (when (not= (write-records! vsdir sroot out-root files minter) 0) (fail "serial tree check failed"))
    @rows))

(defn- files-state [bsha files] [:obj ["builder_sha" bsha] ["files" (vec files)]])

(defn mint
  "toolchain/mint-records' run, its decisions in the language: the arguments, the refusals, the mode, the reference's
   reuse, the sessions (vs.host proc), the records written in process (vs.toolchain.records) and the product's copy.
   tree: the tree mint-records lives in (its REPO is tree's parent, its sets REPO/vs/<logical>); cwd: the directory
   relative paths are taken against. The partitioned path (--partition) is still named, not run (exit 3)"
  [tree cwd args]
  (let [t-all (System/currentTimeMillis)
        repo (let [i (.lastIndexOf tree "/")] (if (<= i 0) "/" (subs tree 0 i)))
        work (normpath cwd (nth args 0)) out-root (normpath cwd (nth args 1))
        [builder jobs serial fresh into partition specs]
        (loop [i 2 builder (str repo "/vs/src/vs/kernel/wasm/valuescript.wasm") jobs 4 serial (= (System/getenv "VS_MINT") "serial")
               fresh false into false partition false specs []]
          (if (< i (count args))
            (let [x (nth args i)]
              (cond (= x "--builder") (recur (+ i 2) (normpath cwd (nth args (inc i))) jobs serial fresh into partition specs)
                    (= x "--jobs") (recur (+ i 2) builder (parse-long (nth args (inc i))) serial fresh into partition specs)
                    (= x "--serial") (recur (inc i) builder jobs true fresh into partition specs)
                    (= x "--fresh") (recur (inc i) builder jobs serial true into partition specs)
                    (= x "--into-existing") (recur (inc i) builder jobs serial fresh true partition specs)
                    (= x "--partition") (recur (inc i) builder jobs serial fresh into true specs)
                    :else (recur (inc i) builder jobs serial fresh into partition (conj specs x))))
            [builder jobs serial fresh into partition specs]))]
    (when (empty? specs) (println "usage: mint-records <work-dir> <out-root> [options] core|universe|<path>=<logical> ...") (System/exit 2))
    (when (and into (every? (fn [s] (>= (.indexOf s "=") 0)) specs) (not= (System/getenv "VS_DECOMMISSIONED_FLOW") "1"))
      (binding [*out* *err*]
        (print (str "DECOMMISSIONED: this is being decommissioned - use the fast path.\n"
                    "  A file mint into the records tree is the old harvest. Write the edited files' records through THE SESSION:\n"
                    "    vs-aot --host --inherit-env --dir /::/ \"$(vs/scripts/vs-wasm-leg --tool session-start)\" --root \"$PWD\" harvest "
                    (apply str (interpose " " specs)) "\n"
                    "  (vs/docs/procedure.md §1 step 5; ~10x faster, the same records). A kernel port is encoded by its own tool.\n"
                    "  Override, with the reason named in your commit: VS_DECOMMISSIONED_FLOW=1\n"))
        (flush))
      (System/exit 4))
    (when (not (exists? builder)) (fail (str "mint-records: no builder at " builder)))
    (when (= out-root (str work "/root-serial"))
      (fail "mint-records: <out-root> must not be <work-dir>/root-serial (that is the reference tree)"))
    (when (and (dir? out-root) (seq (mp/list-dir out-root)) (not into))
      (fail (str "mint-records: " out-root " is not empty — refusing (a mint tree is a whole product; pass "
                 "--into-existing for per-def replacement)")))
    (mp/mkdir! work)
    (let [files (resolve-files repo cwd specs)
          bsha (sha-file builder)
          vsdir (if (exists? (str repo "/vs/toolchain/records.py")) (str repo "/vs") tree)
          rs (str work "/root-serial")
          wall (fn [] (f1 (/ (- (System/currentTimeMillis) t-all) 1000.0)))]
      (println (str "MINT-RECORDS: builder " builder " sha256 " (subs bsha 0 12) "… · " (count files) " file(s) · jobs " jobs
                    " · mode " (if serial "serial" "parallel")))
      (when serial
        (file/write-file (str work "/builder.txt") builder)
        (let [rows (do-serial vsdir work out-root builder files bsha)]
          (write-json! (str work "/serial-rows.json") rows)
          (write-json! (str work "/files.json") (files-state bsha files))
          (println (str "MINT-RECORDS-SERIAL: wall " (wall) "s · tree at " out-root " · session wall-sum "
                        (f1 (reduce + 0.0 (map (fn [r] (second (row-get r "wall"))) rows))) "s"))
          (System/exit 0)))
      (let [t (state-text work)]
        (when (and (some? t) (not= (state-get t "files") files))
          (println "MINT-RECORDS: file set differs from the recorded one — clearing the reference state (serial/, par2/, root-serial/, plan + rows)")
          (doseq [sub ["serial" "par2" "root-serial" "plan2.json" "serial-rows.json"]] (delete-tree! (str work "/" sub)))))
      (let [t0 (now-s)
            cur (and (not fresh) (reference-current? work bsha files))
            changed (if cur (stale-files work files) files)
            serial-s
            (cond
              (not cur)
              (let [walls (prev-walls work)]
                (delete-tree! rs)
                (file/write-file (str work "/builder.txt") builder)
                (let [rows (do-files vsdir work rs builder jobs files walls bsha)]
                  (write-json! (str work "/serial-rows.json") rows)
                  (write-json! (str work "/files.json") (files-state bsha files)))
                (let [s (secs t0)]
                  (println (str "MINT-RECORDS: reference minted (file-parallel, jobs " jobs ") in " (f1 s) "s (tree at " rs ")"))
                  s))
              (seq changed)
              (let [rows (do-files vsdir work rs builder jobs changed (prev-walls work) bsha)
                    old (raw-rows work)
                    fname (fn [r] (let [v (row-get r "file")] (if (string? v) v (b/json-str (second v) 0))))
                    merged (reduce (fn [acc r] (let [i (loop [i 0] (cond (= i (count acc)) -1 (= (fname (nth acc i)) (fname r)) i :else (recur (inc i))))]
                                                 (if (< i 0) (conj acc r) (assoc acc i r))))
                                   old rows)
                    s (secs t0)]
                (write-json! (str work "/serial-rows.json") merged)
                (println (str "MINT-RECORDS: reference refreshed for " (count changed) " changed file(s) ("
                              (apply str (interpose ", " (map second changed))) ") in " (f1 s) "s — the other "
                              (- (count files) (count changed)) " file(s) reused their dumps"))
                s)
              :else
              (do (println "MINT-RECORDS: reference dump reused (builder sha + every copied source byte-identical to the live tree)")
                  0.0))]
        (when (and partition cur) (spawn-gap "the partitioned path: plan2's parse probes, then run2's sessions"))
        (copy-tree! rs out-root)
        (if (not cur)
          (do (println (str "MINT-RECORDS-COLD: no reusable reference — shipped the whole-file sessions' tree (file-parallel, the "
                            "serial reference's own unit) as the product and banked the reference dump at " rs "; the next mint in "
                            "this work dir re-runs only the files whose bytes changed"))
              (println (str "MINT-RECORDS: wall " (wall) "s (file sessions " (f1 serial-s) "s · cold: reference tree shipped as "
                            "product, reference banked) · tree at " out-root)))
          (println (str "MINT-RECORDS: wall " (wall) "s (file sessions " (f1 serial-s)
                        "s · incremental: the current reference shipped as the product) · tree at " out-root)))))))

;; ── the parse probes and the plan (pmint2.py plan2) ──────────────────────────────────────────────────────────────

(def wflags "-W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864")

(defn- probes [work]
  (doseq [fi (mp/reference-files work)]
    (let [d (str work "/parseprobe/" (:stem fi))]
      (mp/mkdir! (str work "/parseprobe"))
      (mp/mkdir! d)
      (file/write-file (str d "/" (:base fi)) (first (mp/blanked-file fi (fn [_] false))))
      (file/write-file (str d "/in.txt") (mp/load-in-txt (:base fi)))
      (println (str "SPAWN wasmtime run " wflags " --dir " d "::/ <builder> session " (:stem fi)
                    " < " d "/in.txt > " d "/ses.out · its wall (s) -> " d "/wall")))))

(defn- wall-of [work]
  (fn [stem]
    (let [p (str work "/parseprobe/" stem "/wall")
          t (try (file/read-file p) (catch Exception e (fail (str "pmint2: no parse-probe wall at " p))))]
      (mp/parse-float (trimmed t)))))

(def usage
  (str "usage: vs-build plan <check-out> [<tree>]\n"
       "       vs-build mint <tree> <cwd> <work-dir> <out-root> [--builder <wasm>] [--jobs N] [--serial] [--fresh]"
       " [--into-existing] [--partition] core|universe|<path>=<logical> ...\n"
       "       vs-build probes <work>\n"
       "       vs-build plan2 <work> <jobs> <plan2.json>\n"
       "       vs-build tasks <work> <plan2.json> <jobs>"))

(let [args (vec *command-line-args*) verb (first args) n (count args)]
  (cond
    (and (= verb "plan") (>= n 2) (<= n 3))
    (let [tree (if (= n 3) (nth args 2) ".")
          rows (plan tree (file/read-file (nth args 1)))]
      (println (str "VS-BUILD stale set: " (reduce + 0 (map (fn [r] (nth r 2)) rows)) " records in " (count rows) " files ("
                    (et-clock (System/currentTimeMillis)) ")"))
      (doseq [[kind src k] rows] (println (str "  " kind " " src " " k)))
      (when (some (fn [r] (= (first r) "other")) rows)
        (fail "vs-build: a stale record of no known family (above): re-mint it by hand")))
    (and (= verb "mint") (>= n 3))
    (if (< n 6) (do (println usage) (System/exit 2)) (mint (nth args 1) (nth args 2) (subvec args 3)))
    (and (= verb "probes") (= n 2)) (probes (nth args 1))
    (and (= verb "plan2") (= n 4))
    (let [rf (System/getenv "PMINT2_RATE_FACTOR")]
      (mp/plan2 (nth args 1) (parse-long (nth args 2)) (nth args 3) (if (nil? rf) 1.0 (mp/parse-float rf)) (wall-of (nth args 1))))
    (and (= verb "tasks") (= n 4))
    (doseq [[tag src owned cset sdir stem] (mp/run2-tasks (nth args 1) (nth args 2) (parse-long (nth args 3)))]
      (println (str "SPAWN " tag " " src " owned " owned "+closure " (- cset owned) ": wasmtime run " wflags
                    " --allow-precompiled --dir " sdir "::/ <builder.cwasm> session " stem
                    " < in.txt > ses.out, then the records write into " sdir "/../root")))
    :else (do (println usage) (System/exit 2))))
