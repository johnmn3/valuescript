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

     vs-build build <tree> [--plan] [--jobs N] [--link <work>] [--land <work> <commit>] [--kernel] [--tests <names>]
                                           toolchain/vs-build's run: the kernel ports beside session-start.vs's harvest
                                           (VS_HOST_CMD runs it: default `vs-aot --host --inherit-env --dir /::/`), the
                                           check, the link and the land — each tool spawned with its argv, cwd and env
     vs-build eve-mint <tree> <list> <out-root> [<work>]
                                           toolchain/eve-mint: one form a request on the macro image's session, the
                                           family's records replaced, write --forms, stamps, check

   `mint` runs its sessions and the builder's precompile through vs.host's proc family (the native host:
   `vs-aot --host --dir /::/ vs-build.wasm …`), `jobs` at a time, and writes, stamps and checks the records in process
   (vs.toolchain.records) — pmint2.py's / pmint.py's argv, cwd, stdin and outputs; `mint --partition` runs plan2's
   probes, run2's tasks, merge2 and the verify the same way. `probes` and `tasks` only write their inputs and print the
   sessions as SPAWN lines (the partitioned mint runs them). Exit 0 · 1 a refusal · 2 usage.
   Solution code (rule 16): every computation here is the language's own."
  {:vs/lang true}
  (:require [System :as System] [vs.toolchain.bytes :as b]
            [vs.toolchain.mintplan :as mp]
            [vs.toolchain.records :as records]
            [vs.toolchain.session :as ses]
            [vs.host :as host]
            [vs.toolchain.sha256 :as sha]
            [vs.toolchain.text :as text]
            [vs.file :as file]
            [vs.main.help :as help]
            [vs.main.seslink :as seslink]
            [vs.main.fs :as mfs]))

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
  (if (loop [i 0] (if (< i (.-length s)) (if (> (.charCodeAt s i) 127) false (recur (inc i))) true))
    s
    (do (b/init-bytes!)
        (let [out (mp/buf)]
          (loop [i 0]
            (when (< i (.-length s))
              (let [c (.charCodeAt s i)]
                (if (and (or (= c 194) (= c 195)) (< (inc i) (.-length s)))
                  (do (mp/buf-add! out (b/byte-str (bit-or (bit-shift-left (bit-and c 3) 6) (bit-and (.charCodeAt s (inc i)) 63))))
                      (recur (+ i 2)))
                  (do (mp/buf-add! out (.slice s i (inc i))) (recur (inc i)))))))
          (mp/buf-str out)))))

(defn stale-names
  "the names the check's RECORDS-STALE and RECORDS-DOUBLED lines name, in order; py?: the lines records.py printed (a
   name read as latin-1 and printed as UTF-8, read back), else the in-process check's (the names' own bytes)"
  [text py?]
  (let [n (.-length text) out (mp/buf)]
    (loop [p 0]
      (when (< p n)
        (let [e (let [i (mp/index-of text "\n" p)] (if (< i 0) n i))
              line (.slice text p e)]
          (cond
            (mp/starts-with? line "RECORDS-STALE ")
            (let [rest (.slice line 14) sp (let [i (mp/index-of rest " " 0)] (if (< i 0) (.-length rest) i)) t (.slice rest 0 sp)]
              (mp/buf-add! out ((if py? latin1-of-utf8 identity) (if (mp/starts-with? rest (str t " built against an older ")) t (.slice t 0 (dec (.-length t)))))))
            (mp/starts-with? line "RECORDS-DOUBLED ")
            (let [rest (.slice line 16) sp (let [i (mp/index-of rest " " 0)] (if (< i 0) (.-length rest) i))]
              (mp/buf-add! out ((if py? latin1-of-utf8 identity) (.slice rest 0 sp)))))
          (recur (inc e)))))
    out))

(defn record-sources
  "every record of the tree (records.py all_defs: <root>/<ns>/<name>/record, a namespace dir not starting with `.`)
   -> [names sources]: each record's `name` line and its last `source` line's first field (records.py read_record)"
  [root]
  (let [names (mp/buf) srcs (mp/buf) dirs (mp/buf)
        pre (str root "/") np (.-length pre)]
    (doseq [p (file-seq root)]
      (let [n (.-length p)]
        (when (and (> n (+ np 7)) (mp/starts-with? p pre) (= (.slice p (- n 7)) "/record") (not= (.charCodeAt p np) 46))
          (let [s1 (mp/index-of p "/" np) s2 (if (< s1 0) -1 (mp/index-of p "/" (inc s1)))]
            (when (and (> s1 np) (= s2 (- n 7)) (> s2 (inc s1)))
              (let [t (file/read-file p) tn (.-length t)]
                (loop [q 0 name nil src nil]
                  (if (< q tn)
                    (let [e (let [i (mp/index-of t "\n" q)] (if (< i 0) tn i))
                          sp (let [i (mp/index-of (.slice t q e) " " 0)] (if (< i 0) e (+ q i)))
                          tok (.slice t q sp)]
                      (cond (= tok "name") (recur (inc e) (if (< (+ q 5) e) (.slice t (+ q 5) e) "") src)
                            (= tok "source") (recur (inc e) name (let [z (let [i (if (< (inc sp) e) (mp/index-of (.slice t (inc sp) e) " " 0) -1)] (if (< i 0) e (+ (inc sp) i)))]
                                                                   (.slice t (min (inc sp) e) z)))
                            :else (recur (inc e) name src)))
                    (do (mp/buf-add! names name) (mp/buf-add! srcs src) (mp/buf-add! dirs (.slice p 0 (- n 7))))))))))))
    [names srcs dirs]))

(def kernel-ports (mapv (fn [p] (str "src/vs/kernel/wasm/" p ".vs")) ["boot" "slab_io" "vars" "program_runtime" "closures"]))

(def corpus
  (mapv (fn [f] (str "src/vs/" f))
        ["reader.vs" "ir.vs" "analyzer_scope.vs" "macros.vs" "analyzer.vs" "core.vs" "jit/wasm_numtype.vs"
         "jit/wasm_builder.vs" "jit_wasm.vs" "jit/runtime_abi.vs" "compiler_utils.vs" "wasm/backend.vs" "wasm/encode.vs"
         "toolchain/sha256.vs" "meter/schedule.vs" "cost/axioms.vs" "cost/infer.vs" "toolchain/meter.vs"]))

(defn- lines-of
  "the lines of t, each stripped of spaces, tabs and line ends at both ends, the empty ones dropped (Python's
   l.strip() over the file's lines)"
  [t]
  (let [n (.-length t) ws? (fn [c] (or (= c 32) (= c 9) (= c 10) (= c 13) (= c 11) (= c 12)))]
    (loop [p 0 out []]
      (if (>= p n)
        out
        (let [e (let [i (mp/index-of t "\n" p)] (if (< i 0) n i))
              a (loop [a p] (if (and (< a e) (ws? (.charCodeAt t a))) (recur (inc a)) a))
              z (loop [z e] (if (and (> z a) (ws? (.charCodeAt t (dec z)))) (recur (dec z)) z))]
          (recur (inc e) (if (> z a) (conj out (.slice t a z)) out)))))))

(defn- member? [v x] (loop [i 0] (cond (= i (count v)) false (= (nth v i) x) true :else (recur (inc i)))))

(declare ns-name-of)

(defn unrecorded
  "THE UNRECORDED DEFINITION (P, 2026-12-09): [[source #{name …}] …], each corpus file holding a top-level definition
   (session.vs def-head, qualified by the file's ns form's name unless it holds a slash, as present-plan qualifies it)
   that no record of the tree names.
   The rest of the stale set is read off the records check, which judges the records that exist; a definition ADDED
   beside forms whose records all stand is in no stale line, so its file was never harvested and no pair held it
   (MEASURED 2026-12-09, disp-1207/p-landing5: core.vs's new prog-h-get-miss2 / -miss3 beside 2,840 current records
   made a stale set of analyzer.vs and the kernel port alone, and every program's get site would have called a name
   the pair did not define). On that tree each corpus file's definitions were exactly its records' names but for the
   ten new ones of the analyzer.vs being landed, so the rule marks nothing a landing would not compile anyway. tab:
   the records' name table (plan's)"
  [tree tab]
  (vec (keep (fn [src]
               (let [forms (ses/split-forms (file/read-file (str tree "/" src)))
                     ;; the file's ns form's name (ns-name-of below, which reads a text: here the form's own)
                     ns (let [f (ses/ns-form forms)] (when f (ns-name-of f)))
                     miss (reduce (fn [acc f]
                                    (let [h (ses/def-head f)]
                                      (if (nil? h)
                                        acc
                                        (let [q (if (or (nil? ns) (>= (mp/index-of h "/" 0) 0)) h (str ns "/" h))]
                                          (if (< (mp/name-pos tab q) 0) (conj acc q) acc)))))
                                  #{} forms)]
                 (when (seq miss) [src miss])))
             corpus)))
(defn- cohost-closure "toolchain/cohost-closure.txt's sources in order, [] without the file" [tree]
  (let [f (str tree "/toolchain/cohost-closure.txt")]
    (if (mp/exists? f) (lines-of (file/read-file f)) [])))

(defn plan
  "the stale set by file: [[kind source count] …] sorted by source (a record no tree record names: source `None`)"
  [tree check-text py?]
  (let [[names srcs] (record-sources (str tree "/records"))
        tab (mp/name-table (aget names 0) (mp/buf-n names))
        eve (let [t (file/read-file (str tree "/toolchain/eve-closure.txt"))]
              (lines-of t))
        ;; the cohost family (toolchain/cohost-closure.txt): linked into the builder's stream as corpus (records.vs
        ;; linkstream), never on eve's served closure; minted by eve-mint over its own list (shim.cljc redefines names,
        ;; which the corpus harvest refuses)
        cohost (cohost-closure tree)
        stale (stale-names check-text py?)
        ;; per source, its distinct names
        by (loop [i 0 acc {}]
             (if (< i (mp/buf-n stale))
               (let [nm (mp/buf-get stale i) q (mp/name-pos tab nm)
                     src (if (< q 0) "None" (let [s (mp/buf-get srcs q)] (if (nil? s) "None" s)))]
                 (recur (inc i) (assoc acc src (conj (get acc src #{}) nm))))
               acc))
        ;; and each corpus file's definitions no record names yet (unrecorded): its file is harvested whole
        by (reduce (fn [acc [src nms]] (assoc acc src (into (get acc src #{}) nms))) by (unrecorded tree tab))
        srcs-sorted (b/sort-strings (vec (keys by)))]
    (mapv (fn [src] [(cond (member? kernel-ports src) "kernel" (member? corpus src) "corpus" (member? cohost src) "cohost" (member? eve src) "eve" :else "other")
                     src (count (get by src))])
          srcs-sorted)))

;; ── the records mint's decisions (toolchain/mint-records) ────────────────────────────────────────────────────────

(def universe
  ["src/vs/reader.vs" "src/vs/ir.vs" "src/vs/analyzer_scope.vs" "src/vs/macros.vs" "src/vs/analyzer.vs" "src/vs/core.vs"
   "src/vs/jit/wasm_numtype.vs" "src/vs/jit/wasm_builder.vs" "src/vs/jit_wasm.vs" "src/vs/jit/runtime_abi.vs"
   "src/vs/compiler_utils.vs" "src/vs/wasm/backend.vs" "src/vs/wasm/encode.vs"
   "src/vs/toolchain/sha256.vs" "src/vs/meter/schedule.vs" "src/vs/cost/axioms.vs" "src/vs/cost/infer.vs"
   "src/vs/toolchain/meter.vs"])   ;; U7 step 5: the analyzer's claim hook calls vs.cost.infer; step 9: vs.jit-wasm/def-meter! calls vs.toolchain.meter

(defn normpath
  "Python's os.path.abspath: a relative path taken against cwd, then `.`, `..` and repeated slashes resolved"
  [cwd p]
  (let [p (if (and (> (.-length p) 0) (= (.charCodeAt p 0) 47)) p (str cwd "/" p))
        parts (loop [i 0 st 0 out []]
                (if (> i (.-length p))
                  out
                  (if (or (= i (.-length p)) (= (.charCodeAt p i) 47))
                    (let [seg (.slice p st i)]
                      (recur (inc i) (inc i) (cond (or (= seg "") (= seg ".")) out
                                                   (= seg "..") (if (empty? out) out (pop out))
                                                   :else (conj out seg))))
                    (recur (inc i) st out))))]
    (str "/" (apply str (interpose "/" parts)))))

(defn- last-byte-of
  "the byte index of the last occurrence of the one-byte string x in s, or -1"
  [s x]
  (let [c (.charCodeAt x 0)]
    (loop [i (dec (.-length s))] (cond (< i 0) -1 (= (.charCodeAt s i) c) i :else (recur (dec i))))))

(defn- basename [p] (let [i (last-byte-of p "/")] (if (< i 0) p (.slice p (inc i)))))

(defn- exists? [p] (mp/exists? p))

(defn- dir? [p] (mp/dir? p))

(defn- sha-file [p] (sha/hex (file/read-file p)))

(def ^:private tool-core
  "TOOL-CORE: the environment every tool this build compiles runs its compile under (session-start, kernel-encode,
   wat-port in both legs, kernel-records, the kernel-wasm leg's tools, tool!, speed-probe). A tool is the language's program (src/vs/main/build.vs
   vs-tool-src): it compiles on VS_CORE=vs whatever core the caller's programs run on. MEASURED before (2026-12-11
   12:28-12:53 PM ET, this box, the K6 tree with VS_CORE unset): session-start compiled on the default core was a
   30.2 MB module whose native build exited 73 (gcc's cc1 OOM-killed on the giant invoke/d1), so the build failed at
   'session-start did not compile'"
  {"VS_CORE" "vs"})

(defn- tool-key
  "the key a build tool compiled into the work dir stands under: the builder that compiled it, its entry source and
   every .vs source of src/vs/toolchain — the build's own rules (the record writer, the check, the bundle, the session)"
  [tree entry minter]
  (let [td (str tree "/src/vs/toolchain")]
    ;; "core=vs": a build tool compiles on the language's core (TOOL-CORE below), so a tool another core compiled is
    ;; never kept under its key
    (sha/hex (str minter "\n" entry " " (sha-file (str tree "/" entry)) "\ncore=vs\n"
                  (apply str (map (fn [f] (str f " " (sha-file (str td "/" f)) "\n"))
                                  (filter (fn [f] (and (> (count f) 3) (= (subs f (- (count f) 3)) ".vs")))
                                          (mp/list-dir td))))))))

(def kernel-tool-sources
  "what the kernel leg's two compiled tools are made of beside src/vs/toolchain: the encoder (toolchain/kernel-encode.vs)
   and the transpiler driver (src/vs/kernel/wasm/wat-port.vs), with the namespaces they require"
  ["toolchain/kernel-encode.vs" "src/vs/kernel/wasm/wat-port.vs" "src/vs/kernel/wasm/node_shapes.vs" "src/vs/wasm/encode.vs"
   "src/vs/wasm/backend.vs" "src/vs/wasm/transpile.vs" "src/vs/compiler_utils.vs" "src/vs/jit/wasm_builder.vs"])

(defn- kernel-tool-key
  "the key the kernel leg's encoder (<W>/ke.wasm) and each port's transpiler driver (wat-port.wasm) stand under:
   tool-key over the entry, and every source of kernel-tool-sources. MEASURED 2026-12-08 (P): both were compiled once
   and kept while the file existed (kernel-leg's ke.wasm; toolchain/kernel-census's `[ ! -s wat-port.wasm ]`), so the
   p-landing3 landing (pair 10ff4acd03427411) encoded every kernel port with the .work/vs-build encoder and the
   .work/vs-build-k driver of 2026-12-07 22:40 UTC, before THE PORT'S INLINE TEST (c071207b439): fn_fi's k1.body held 0
   inline flag tests (main's: 27), encoder and driver agreed so the parity passed, and the board's read rows ran
   13-27 % slower (kw-lookup 154.9 -> 194.7 ns native). disp-1207/k1 2a20b831851's records read the same"
  [tree entry minter]
  (sha/hex (str (tool-key tree entry minter)
                (apply str (map (fn [f] (str f " " (sha-file (str tree "/" f)) "\n")) kernel-tool-sources)))))

(defn- stem-of [base] (if (and (>= (count base) 3) (= (subs base (- (count base) 3)) ".vs")) (subs base 0 (- (count base) 3)) base))

(defn resolve-files
  "[[abs path, logical, base] …] for set names (core, universe) or <path>=<logical> specs (mint-records resolve_files),
   with its two refusals. root: the language's checkout (src/vs/core.vs under it)"
  [root cwd specs]
  (let [files (reduce (fn [acc s]
                        (let [eq (mp/index-of s "=" 0)]
                          (cond (>= eq 0) (let [path (.slice s 0 eq)] (conj acc [(normpath cwd path) (.slice s (inc eq)) (basename path)]))
                                (= s "core") (conj acc [(str root "/src/vs/core.vs") "src/vs/core.vs" "core.vs"])
                                (= s "universe") (into acc (map (fn [l] [(str root "/" l) l (basename l)]) universe))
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
        e (loop [e (.-length t)] (if (and (> e 0) (ws? (.charCodeAt t (dec e)))) (recur (dec e)) e))
        a (loop [a 0] (if (and (< a e) (ws? (.charCodeAt t a))) (recur (inc a)) a))]
    (.slice t a e)))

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
  (let [np (.-length src)]
    (mp/mkdir! dst)
    (doseq [p (rest (file-seq src))]
      (let [q (str dst (.slice p np))]
        (if (dir? p) (mp/mkdir! q) (file/write-file q (file/read-file p)))))))

(defn- delete-tree!
  "p and everything under it (shutil.rmtree / os.remove): the walk reversed, so a directory goes after its entries"
  [p]
  (when (exists? p)
    (doseq [q (reverse (vec (file-seq p)))] (mp/delete! q))))

(defn- ship-per-def!
  "mint-records' ship_per_def: the reference tree rs shipped into out-root with PER-DEF REPLACEMENT (--into-existing's
   contract): each definition directory the mint wrote replaces the one already there, whole; a top-level file is
   copied. MEASURED before (landing lane, 2026-11-27 11:20 AM ET, CP32's builder 7f54f5677572151f, `vs-build mint …
   --into-existing --jobs 4 universe` into a tree holding the eve family): copy-tree! merged, so every old built/ stamp
   stayed beside the new one — the mint's own check said doubled 0, records.py check over the tree said doubled 1978
   ('stamps two versions of vs.analyzer-scope/nsc-refers-text'), the defect mint-records fixed on 2026-11-24"
  [rs out-root]
  (mp/mkdir! out-root)
  (doseq [ns (sort (mp/list-dir rs))]
    (let [src-ns (str rs "/" ns) dst-ns (str out-root "/" ns)]
      (if (not (dir? src-ns))
        (file/write-file dst-ns (file/read-file src-ns))
        (do (mp/mkdir! dst-ns)
            (doseq [d (mp/list-dir src-ns)]
              (let [a (str src-ns "/" d) b (str dst-ns "/" d)]
                (delete-tree! b)
                (if (dir? a) (copy-tree! a b) (file/write-file b (file/read-file a))))))))))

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
      (let [n (.-length t) pre (str tag " ")]
        (loop [p 0 c 0]
          (if (>= p n)
            c
            (let [e (let [i (mp/index-of t "\n" p)] (if (< i 0) n i))]
              (recur (inc e) (if (mp/starts-with? (.slice t p (min e (+ p 2))) pre) (inc c) c)))))))))

(defn- prepare-dump!
  "a reference dump's dir for one file (pmint.py do_serial / pmint2.py do_files): the last session's outputs removed,
   the source copied, meta.json and in.txt written"
  [d srcpath logical base]
  (mp/mkdir! d)
  (doseq [j (mp/list-dir d)]
    (when (or (and (mp/starts-with? j "m") (>= (.-length j) 5) (= (.slice j (- (.-length j) 5)) ".wasm")) (= j "p.rec") (= j "ses.out") (= j "ses.err"))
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
         (mapv (fn [p] (into [:obj] (map (fn [[k at]] [k [:raw (.slice s at (b/json-skip s at))]]) (b/json-entries s p))))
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

(declare partition!)

(defn mint
  "toolchain/mint-records' run, its decisions in the language: the arguments, the refusals, the mode, the reference's
   reuse, the sessions (vs.host proc), the records written in process (vs.toolchain.records) and the product's copy.
   tree: the tree mint-records lives in (its REPO is tree's parent, its sets REPO/vs/<logical>); cwd: the directory
   relative paths are taken against. --partition: plan2 with its probes, run2, merge2, verify"
  [tree cwd args]
  (let [t-all (System/currentTimeMillis)
        repo (let [i (last-byte-of tree "/")] (if (<= i 0) "/" (.slice tree 0 i)))
        ;; the checkout: tree itself when it holds the language (this repository's layout since 2026-11-17), else REPO/vs (the
        ;; atom.broker nesting). MEASURED before (2026-12-15, the re-stamp of pair 9a1914f9 from a worktree named pin-wt):
        ;; `no builder at …/scratchpad/vs/src/vs/kernel/wasm/valuescript.wasm` — the mint worked only from a tree named vs
        root (if (exists? (str tree "/src/vs/core.vs")) tree (str repo "/vs"))
        work (normpath cwd (nth args 0)) out-root (normpath cwd (nth args 1))
        [builder jobs serial fresh into partition specs]
        (loop [i 2 builder (str root "/src/vs/kernel/wasm/valuescript.wasm") jobs 4 serial (= (System/getenv "VS_MINT") "serial")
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
    (when (and into (every? (fn [s] (>= (mp/index-of s "=" 0) 0)) specs) (not= (System/getenv "VS_DECOMMISSIONED_FLOW") "1"))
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
    (let [files (resolve-files root cwd specs)
          bsha (sha-file builder)
          vsdir (if (exists? (str repo "/vs/toolchain/records.py")) (str repo "/vs") tree)
          rs (str work "/root-serial")
          wall (fn [] (f1 (/ (- (System/currentTimeMillis) t-all) 1000.0)))]
      (println (str "MINT-RECORDS: builder " builder " sha256 " (.slice bsha 0 12) "… · " (count files) " file(s) · jobs " jobs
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
        (when (and partition cur)
          (partition! {:vsdir vsdir :work work :out-root out-root :builder builder :jobs jobs :minter bsha :t-all t-all :serial-s serial-s})
          (System/exit 0))
        (ship-per-def! rs out-root)
        (if (not cur)
          (do (println (str "MINT-RECORDS-COLD: no reusable reference — shipped the whole-file sessions' tree (file-parallel, the "
                            "serial reference's own unit) as the product and banked the reference dump at " rs "; the next mint in "
                            "this work dir re-runs only the files whose bytes changed"))
              (println (str "MINT-RECORDS: wall " (wall) "s (file sessions " (f1 serial-s) "s · cold: reference tree shipped as "
                            "product, reference banked) · tree at " out-root)))
          (println (str "MINT-RECORDS: wall " (wall) "s (file sessions " (f1 serial-s)
                        "s · incremental: the current reference shipped as the product) · tree at " out-root)))))))

(defn- split-words "the space-separated words of t" [t]
  (let [n (.-length t)]
    (loop [p 0 out []]
      (if (>= p n) out
          (let [e (let [i (mp/index-of t " " p)] (if (< i 0) n i))]
            (recur (inc e) (if (> e p) (conj out (.slice t p e)) out)))))))

;; ── one build (toolchain/vs-build's run): the stale set, the kernel ports beside the corpus harvest, the check, the
;; link and the land — each tool vs-build runs spawned through vs.host proc with its argv, cwd and env ────────────────

(defn- say [& xs] (println (str "VS-BUILD " (apply str xs) " (" (et-clock (System/currentTimeMillis)) ")")))

(defn- cache-home
  "the cache directory as the front names it (vs.main.build/cache-home): XDG_CACHE_HOME, else HOME/.cache"
  []
  (let [x (System/getenv "XDG_CACHE_HOME")] (if (and x (not= x "")) x (str (or (System/getenv "HOME") "") "/.cache"))))

(defn- mkdirs! [p] (loop [i 1] (let [j (mp/index-of p "/" i)] (when (>= j 0) (mp/mkdir! (.slice p 0 j)) (recur (inc j))))) (mp/mkdir! p))

(defn- last-line
  "tail -1 of a text: its last line (a trailing line end ignored)"
  [t]
  (let [t (if (and (> (.-length t) 0) (= (.charCodeAt t (dec (.-length t))) 10)) (.slice t 0 (dec (.-length t))) t)
        i (last-byte-of t "\n")]
    (if (< i 0) t (.slice t (inc i)))))

(defn- text-lines [t] (let [n (.-length t)] (loop [p 0 out []] (if (>= p n) out (let [e (let [i (mp/index-of t "\n" p)] (if (< i 0) n i))] (recur (inc e) (conj out (.slice t p e))))))))

(defn- run-log!
  "runs argv (opts: :cwd :env) with stdout and stderr into the log file `log` (a shell's `> log 2>&1`: the two as one
   text, stdout first) -> the exit code"
  [argv opts log]
  (let [r (host/proc-run argv (merge opts {:in :null :out :capture :err :capture}))]
    (file/write-file log (str (or (:out r) "") (or (:err r) "")))
    (:exit r)))

(defn- contains-text? [t x] (>= (mp/index-of t x 0) 0))

(defn- restamp-names
  "the names of the check's RECORDS-STALE lines that fault a record for its minter alone (`minted by <b>, unverified:`
   or `minted by <b>, which diverged from`): its source and stamps stand, so only a re-mint by the builder of record
   clears it"
  [chk]
  (stale-names (apply str (map (fn [l] (str l "\n"))
                               (filter (fn [l] (and (mp/starts-with? l "RECORDS-STALE ")
                                                    (or (contains-text? l ", unverified: ") (contains-text? l ", which diverged from "))))
                                       (text-lines chk))))
               false))

;; ── THE KERNEL CENSUS (was toolchain/kernel-census, bash + Python under wasmtime) ─────────────────────────────────────
;; THE FOLD's per-defn encode census for one kernel port (U4.4 design §5 M1; U4.4-S2): the port's CONTEXT and defn
;; spans by wat-port.vs `plan` (compiled over the installed pair, D4-59), then kernel-encode (<enc>, compiled by the
;; caller) over each run of KERNEL_CENSUS_CHUNK defns (default 1: one defn a process), `jobs` processes at a time. Both
;; modules run on the native launcher (`<aot> --host --dir <tree>::/`, the tree preopened at / as wasmtime's
;; `--dir <tree>::/` did). Writes <d>/{context,defns,plan,plan.src,encode.out} and returns
;; [rc "KERNEL-CENSUS: <port> <mode> · defns n · written k · refused r · failed f"]. Paths: d, port, enc relative to tree.

(defn- tail-bytes [t n] (let [t (or t "")] (if (> (count t) n) (subs t (- (count t) n)) t)))

(defn- kr-lines
  "the `K `/`R ` lines of a text, each with its line end (grep -aE '^[KR] ')"
  [t]
  (apply str (keep (fn [l] (when (or (mp/starts-with? l "K ") (mp/starts-with? l "R ")) (str l "\n"))) (text-lines (or t "")))))

(defn- census-encode!
  "THE CENSUS'S ENCODE: the defn texts `texts` (each one form, in index order) by the encoder module `enc` against the
   context <d>/context, <chunk> defns a process (KERNEL_CENSUS_CHUNK, default 1), `jobs` processes side by side; the
   K/R lines into <d>/encode.out -> [0 the KERNEL-CENSUS line] (its `label`: the port, or the kernel)"
  [tree aot label mode enc d jobs texts]
  (let [at (fn [p] (str tree "/" p))
        run (fn [module args opts] (host/proc-spawn (into [aot "--host" "--dir" (str tree "::/") (at module)] args) (merge {:cwd tree :in :null} opts)))
        out (mp/buf) err! (fn [s] (mp/buf-add! out (str s "\n")))
        n (count texts)
        chunk (let [c (System/getenv "KERNEL_CENSUS_CHUNK")] (if (and c (not= c "")) (parse-long c) 1))
        starts (vec (range 0 n chunk))
        ;; the defn texts, <chunk> a file, each a vector of them
        _ (doseq [s starts]
            (file/write-file (at (str d "/chunk" s ".vs")) (str "[" (apply str (interpose "\n" (subvec texts s (min n (+ s chunk))))) "]")))
        k1 (if (= mode "k1") ["k1"] [])
        one (fn [s] (run enc (into [(str d "/context") (str d "/chunk" s ".vs") (str s)] k1)
                         {:out :file :out-file (at (str d "/run" s ".out")) :err :file :err-file (at (str d "/run" s ".err"))}))
        reap (fn [[s id]]
               (let [r (host/proc-wait id)
                     o (try (file/read-file (at (str d "/run" s ".out"))) (catch Exception e ""))
                     e (try (file/read-file (at (str d "/run" s ".err"))) (catch Exception e ""))]
                 (mp/delete! (at (str d "/run" s ".out"))) (mp/delete! (at (str d "/run" s ".err")))
                 (if (= 0 (:exit r))
                   (kr-lines o)
                   (let [f (str "kernel-census: defns " s ".. rc " (:exit r) ": " (tail-bytes e 300))]
                     (err! f) (str f "\n")))))
        ;; THE CHUNKS SIDE BY SIDE: `jobs` at a time, each its own process over its own input; reaped in chunk
        ;; order, by id (the corpus harvest is this process's child too: never wait on whichever ends first)
        done (loop [todo starts live [] done []]
               (cond
                 (and (seq todo) (< (count live) jobs)) (recur (rest todo) (conj live [(first todo) (one (first todo))]) done)
                 (seq live) (recur todo (subvec live 1) (conj done (reap (first live))))
                 :else done))
        enc-out (apply str done)
        cnt (fn [pfx] (count (filter (fn [l] (mp/starts-with? l pfx)) (text-lines enc-out))))
        line (str "KERNEL-CENSUS: " label " " mode " · defns " n " · written " (cnt "K ") " · refused " (cnt "R ")
                  " · failed " (cnt "kernel-census: "))]
    (file/write-file (at (str d "/encode.out")) enc-out)
    [0 (str (mp/buf-str out) line "\n")]))

(defn kernel-census!
  [tree aot port mode enc d jobs]
  (let [at (fn [p] (str tree "/" p))
        pair (str tree "/src/vs/kernel/wasm")
        run (fn [module args opts] (host/proc-spawn (into [aot "--host" "--dir" (str tree "::/") (at module)] args) (merge {:cwd tree :in :null} opts)))
        out (mp/buf) err! (fn [s] (mp/buf-add! out (str s "\n")))]
    (mkdirs! (at d))
    (cond
      (not (and (> (mp/file-size (str pair "/valuescript.wasm")) 0) (> (mp/file-size (str pair "/valuescript-core.wasm")) 0)))
      [1 "kernel-census: the installed pair is absent"]

      (and (not (> (mp/file-size (at (str d "/wat-port.wasm"))) 0))
           (not= 0 (run-log! [(str tree "/bin/vs") "compile" "src/vs/kernel/wasm/wat-port.vs" "-o" (at (str d "/wat-port.wasm"))]
                             {:cwd tree :env (merge tool-core {"VALUESCRIPT_PATH" (str pair "/valuescript.wasm")
                                                              "VALUESCRIPT_CORE_PATH" (str pair "/valuescript-core.wasm")})}
                             (at (str d "/compile-wat-port.log")))))
      [1 (str "kernel-census: wat-port.vs did not compile (" (at (str d "/compile-wat-port.log")) ")")]

      :else
      (let [src (file/read-file (at port))
            psha (sha/hex src)
            ;; the plan is the PORT'S, kept only while the port's bytes are the ones it was made from (MEASURED before,
            ;; 2026-11-23: boot.vs edited between two censuses into one work dir, the old spans cut the new source)
            fresh (and (> (mp/file-size (at (str d "/defns"))) 0) (> (mp/file-size (at (str d "/context"))) 0)
                       (= psha (try (file/read-file (at (str d "/plan.src"))) (catch Exception e ""))))
            prc (if fresh
                  0
                  (:exit (host/proc-wait (run (str d "/wat-port.wasm") ["plan" port "65536" "--context" (str d "/context") "--defns" (str d "/defns")]
                                              {:out :file :out-file (at (str d "/plan")) :err :file :err-file (at (str d "/plan.err"))}))))]
        (if (not= prc 0)
          [1 (str "kernel-census: plan rc " prc ": " (tail-bytes (try (file/read-file (at (str d "/plan.err"))) (catch Exception e "")) 400))]
          (let [_ (when-not fresh (file/write-file (at (str d "/plan.src")) psha))
                spans (mapv (fn [l] (let [w (split-words l)] [(parse-long (nth w 0)) (parse-long (nth w 1))]))
                            (remove (fn [l] (= l "")) (text-lines (file/read-file (at (str d "/defns"))))))]
            ;; the defn texts are the port's source bytes (byte spans, as `plan --defns` gives them)
            (census-encode! tree aot port mode enc d jobs (mapv (fn [[a b]] (subs src a b)) spans))))))))

;; the K lines' hex bodies (the parity reads them)
(defn- hexval [c] (cond (<= 48 c 57) (- c 48) (<= 97 c 102) (- c 87) (<= 65 c 70) (- c 55) :else (throw (ex-info "kernel-records: a body is no hex" {}))))
(defn- unhex [h] (b/join-bytes (map (fn [i] (b/byte-str (+ (* 16 (hexval (.charCodeAt h (* 2 i)))) (hexval (.charCodeAt h (inc (* 2 i))))))) (range (quot (count h) 2)))))

;; ── THE PORT'S WAT (was toolchain/dsl-emit, bash + Python under wasmtime) and THE PARITY (toolchain/kernel-encode-parity)
;; The WAT of a kernel module's wasm-DSL port as vs.wasm.transpile/vs-to-wat writes it, one window of defns per process
;; (wat-port.vs `plan` → `fns` windows of DSL_EMIT_BUDGET bytes of defn text, K1's synthesized tail alone → `preamble` and
;; `exports` over the union of the defns' runtime ops → `(module <preamble> <defn>… <exports>)`, single spaces, an empty
;; fragment dropped — vs-to-wat's single-shot text, byte for byte). A window whose process traps runs again from its
;; first defn without a fragment (THE RESUME, Act 4 U4.2); a defn that traps as its process's first fails the emit. No
;; emit cache: every defn is emitted (the cache changed no byte, only the wall). The WAT is the parity's input only:
;; wabt 1.0.39 assembles it and every census body is held to its code entry.

(defn- dsl-emit!
  "-> [rc text] — <d>/port.wat from <port> by <drv> (wat-port.wasm), K1 (--keystream); paths relative to tree"
  [tree aot drv port out d jobs]
  (let [at (fn [p] (str tree "/" p))
        run (fn [args log] (host/proc-spawn (into [aot "--host" "--dir" (str tree "::/") (at drv)] args)
                                             {:cwd tree :in :null :out :file :out-file (at log) :err :file :err-file (at (str log ".err"))}))
        budget (let [c (System/getenv "DSL_EMIT_BUDGET")] (if (and c (not= c "")) (parse-long c) 65536))
        rd (fn [p] (try (file/read-file (at p)) (catch Exception e "")))
        why (fn [log] (let [t (str (rd log) (rd (str log ".err")))
                            l (first (filter (fn [l] (or (contains-text? l "RUN-TRIP") (contains-text? l "trap") (contains-text? l "Error"))) (text-lines t)))]
                        (tail-bytes (or l (last-line t)) 300)))]
    (delete-tree! (at d)) (mkdirs! (at d))
    (if (not= 0 (:exit (host/proc-wait (run ["plan" port (str budget) "--keystream" "--spans" (str d "/spans") "--context" (str d "/context") "--defns" (str d "/defns")]
                                           (str d "/plan")))))
      [1 (str "plan failed: " (why (str d "/plan")))]
      (let [n (parse-long (nth (split-words (first (text-lines (rd (str d "/plan"))))) 1))
            sizes (mapv (fn [l] (let [w (split-words l)] (- (parse-long (nth w 1)) (parse-long (nth w 0)))))
                        (remove (fn [l] (= l "")) (text-lines (rd (str d "/defns")))))
            nall (inc n)
            ;; consecutive defns while their text stays within the budget; K1's tail (defn n) alone
            wins (reduce (fn [ws k]
                           (let [sz (if (< k n) (nth sizes k) 0) [s c t] (peek ws)]
                             (if (or (= k n) (empty? ws) (= (+ s c) n) (> (+ t sz) budget))
                               (conj ws [k 1 sz])
                               (conj (pop ws) [s (inc c) (+ t sz)]))))
                         [] (range nall))
            frag? (fn [k] (> (mp/file-size (at (str d "/f" k ".wat"))) 0))
            round! (fn [todo]
                     (loop [todo todo live [] failed []]
                       (cond
                         (and (seq todo) (< (count live) jobs))
                         (let [[s c] (first todo) log (str d "/w" s ".log")]
                           (recur (rest todo) (conj live [s c log (run ["fns" port (str d "/f") (str s) (str c) "--keystream" "--spans" (str d "/spans")] log)]) failed))
                         (seq live)
                         (let [[s c log id] (first live)]
                           (recur todo (subvec live 1) (if (= 0 (:exit (host/proc-wait id))) failed (conj failed [s c log]))))
                         :else failed)))
            res (loop [todo (mapv (fn [[s c]] [s c]) wins) resumed 0]
                  (let [failed (round! todo)]
                    (if (empty? failed)
                      [0 resumed]
                      (let [next (mapv (fn [[s c log]]
                                         (let [k (loop [k s] (if (and (< k (+ s c)) (frag? k)) (recur (inc k)) k))]
                                           (if (> k s) [k (- (+ s c) k)] [:fail (str "fns " s " " c " failed: " (why log))])))
                                       failed)
                            bad (first (filter (fn [[x _]] (= x :fail)) next))]
                        (if bad [1 (second bad)] (recur next (+ resumed (count next))))))))]
        (if (not= 0 (first res))
          [1 (second res)]
          (let [ops (str "[" (apply str (map (fn [k] (let [o (trimmed (rd (str d "/f" k ".ops")))] (str (subs o 1 (dec (count o))) " "))) (range nall))) "]")
                _ (file/write-file (at (str d "/ops.txt")) ops)
                pe (fn [verb] (host/proc-wait (run [verb port (str d "/" verb) (str d "/ops.txt") "--keystream" "--spans" (str d "/spans")] (str d "/" verb ".log"))))]
            (cond
              (not= 0 (:exit (pe "preamble"))) [1 (str "preamble failed: " (why (str d "/preamble.log")))]
              (not= 0 (:exit (pe "exports"))) [1 (str "exports failed: " (why (str d "/exports.log")))]
              :else
              (let [frags (concat [(str d "/preamble")] (map (fn [k] (str d "/f" k ".wat")) (range nall)) [(str d "/exports")])]
                (file/write-file (at out) (b/join-bytes (concat ["(module"] (mapcat (fn [f] (let [t (rd f)] (if (= t "") [] [" " t]))) frags) [")"])))
                [0 (str "windows=" (count wins) " defns=" nall "/" nall " ops=" (count (remove (fn [i] (>= (.indexOf "[] \n" (subs ops i (inc i))) 0)) (range (count ops))))
                        " resumed " (second res))]))))))))

(defn- uleb-at [t p] (loop [p p r 0 s 1] (let [x (.charCodeAt t p)] (if (< x 128) [(+ r (* x s)) (inc p)] (recur (inc p) (+ r (* (- x 128) s)) (* s 128))))))

(defn- code-bodies
  "the code section's function bodies of a module (each after its size), in order"
  [t]
  (loop [p 8]
    (if (>= p (count t))
      []
      (let [sid (.charCodeAt t p) [n q] (uleb-at t (inc p))]
        (if (= sid 10)
          (let [[k q] (uleb-at t q)]
            (loop [i 0 q q out []] (if (>= i k) out (let [[sz q] (uleb-at t q)] (recur (inc i) (+ q sz) (conj out (subs t q (+ q sz))))))))
          (recur (+ q n)))))))

(defn- hex-of [s] (apply str (map (fn [i] (let [c (.charCodeAt s i)] (str (subs "0123456789abcdef" (quot c 16) (inc (quot c 16))) (subs "0123456789abcdef" (rem c 16) (inc (rem c 16)))))) (range (count s)))))

(defn kernel-encode-parity
  "THE FOLD's parity gate (U4.4-S1, design §4): every `K <k> <name> <hex>` line of the census held to code entry k of
   <wasm>, the module wabt 1.0.39 assembled from the same port's vs-to-wat text: the entry's body bytes, byte for byte.
   A checker of the census's output, not a step: it decides nothing a record holds -> [rc text], rc 0 only when every
   defn is EQUAL. Lines `PARITY <k> <name> EQUAL|DIFFERS at <byte> …|REFUSED <why>`, then
   `KERNEL-ENCODE-PARITY: <equal>/<defns> equal · <refused> refused · <differ> differ (wabt code entries n)`"
  [wasm lines]
  (let [bodies (code-bodies (file/read-file wasm)) out (mp/buf)
        [eq ref dif tot]
        (reduce (fn [[eq ref dif tot] l]
                  (let [f (split-words l)]
                    (cond
                      (= (first f) "R") (do (mp/buf-add! out (str "PARITY " (nth f 1) " " (nth f 2) " REFUSED " (subs l (min (count l) (+ 4 (count (nth f 1)) (count (nth f 2)))) (min (count l) (+ 204 (count (nth f 1)) (count (nth f 2))))) "\n"))
                                            [eq (inc ref) dif (inc tot)])
                      (= (first f) "K")
                      (let [k (parse-long (nth f 1)) mine (unhex (nth f 3)) want (if (< k (count bodies)) (nth bodies k) "")]
                        (if (= mine want)
                          (do (mp/buf-add! out (str "PARITY " k " " (nth f 2) " EQUAL " (count mine) " B\n")) [(inc eq) ref dif (inc tot)])
                          (let [m (min (count mine) (count want)) a (loop [i 0] (if (and (< i m) (= (.charCodeAt mine i) (.charCodeAt want i))) (recur (inc i)) i))
                                win (fn [s] (hex-of (subs s (min (count s) (max 0 (- a 4))) (min (count s) (+ a 12)))))]
                            (mp/buf-add! out (str "PARITY " k " " (nth f 2) " DIFFERS at " a " (encode " (count mine) " B, wabt " (count want) " B): encode " (win mine) " | wabt " (win want) "\n"))
                            [eq ref (inc dif) (inc tot)])))
                      :else [eq ref dif tot])))
                [0 0 0 0] (text-lines (file/read-file lines)))]
    [(if (and (= eq tot) (> tot 0)) 0 1)
     (str (mp/buf-str out) "KERNEL-ENCODE-PARITY: " eq "/" tot " equal · " ref " refused · " dif " differ (wabt code entries " (count bodies) ")\n")]))

(defn- wat2wasm?
  "wabt's wat2wasm is on this box's PATH (a missing program is a thrown host error)"
  []
  (try (= 0 (:exit (host/proc-run ["wat2wasm" "--version"] {:in :null :out :capture :err :capture}))) (catch Exception _ false)))

(defn- keyed-tool!
  "the tool compiled from entry into out (env: the compile's environment, or nil) unless out is already there under key
   (its out.key) -> the compile's exit code, 0 when kept; the key is written only after a compile that succeeded"
  [tree entry out key log env]
  (if (and (> (mp/file-size out) 0) (> (mp/file-size (str out ".key")) 0)
           (= key (try (file/read-file (str out ".key")) (catch Exception _ nil))))
    0
    (let [rc (run-log! [(str tree "/bin/vs") "compile" entry "-o" out] {:cwd tree :env (merge tool-core env)} log)]
      (when (= rc 0) (file/write-file (str out ".key") key))
      rc)))

(defn- kernel-leg
  "toolchain/vs-build kernel_leg: kernel-encode.vs compiled into <W>/ke.wasm and each port's wat-port.vs driver into its
   work dir, each kept only while its kernel-tool-key stands (keyed-tool!), then per stale kernel port the census
   (K1, N jobs) → the port's WAT + wat2wasm → the parity → the records, every step in the language on the native launcher
   (<aot>) but wabt's assembler -> [rc the leg's output parity-not-run]. Where this box has no wat2wasm the parity is NOT
   RUN, said on its own line, and the leg's third value names the ports: --land refuses them (a landing is checked)."
  [tree w ports jobs minter aot]
  (let [out (mp/buf) say! (fn [s] (mp/buf-add! out (str s "\n")))
        kdir (str tree "/.work/vs-build-k") ke (str w "/ke.wasm")
        jobs (if (string? jobs) (parse-long jobs) jobs)
        wabt (wat2wasm?)]
    (if (and (seq ports)
             (not= 0 (keyed-tool! tree "toolchain/kernel-encode.vs" ke (kernel-tool-key tree "toolchain/kernel-encode.vs" minter)
                                  (str w "/ke.log") nil)))
      (do (say! (str "vs-build: kernel-encode did not compile (" w "/ke.log)")) [1 (mp/buf-str out) []])
      (do
        (mkdirs! kdir)
        (when (seq ports) (file/write-file (str kdir "/ke.wasm") (file/read-file ke)))
        (loop [ps ports unchecked []]
          (if (empty? ps)
            [0 (mp/buf-str out) unchecked]
            (let [port (first ps) p (let [b (basename port)] (subs b 0 (- (count b) 3)))
                  d (str ".work/vs-build-k/" p) ns (str "vs.kernel.wasm." (apply str (map (fn [i] (if (= (.charCodeAt p i) 95) "-" (subs p i (inc i)))) (range (count p)))))
                  cl (str w "/census-" p ".log") pl (str w "/parity-" p ".log") el (str w "/emit-" p ".log") rl (str w "/records-" p ".log")
                  ;; the port's driver, compiled here under its kernel-tool-key over the installed pair kernel-census! would
                  ;; compile it over (kernel-census! compiles one only when none is there, so a kept file was never renewed)
                  pair (str tree "/src/vs/kernel/wasm")
                  wl (str w "/wat-port-" p ".log")
                  wrc (do (mkdirs! (str tree "/" d))
                          (keyed-tool! tree "src/vs/kernel/wasm/wat-port.vs" (str tree "/" d "/wat-port.wasm")
                                       (kernel-tool-key tree "src/vs/kernel/wasm/wat-port.vs" minter) wl
                                       {"VALUESCRIPT_PATH" (str pair "/valuescript.wasm")
                                        "VALUESCRIPT_CORE_PATH" (str pair "/valuescript-core.wasm")}))
                  ;; THE CENSUS'S KEY: what its output reads — the port's bytes, the encoder, the driver, the mode. An
                  ;; encode.out kept under the same key is the census's own output for these inputs, reused (MEASURED
                  ;; 2026-12-08: the census of program_runtime.vs, 3,179 defns at 4 jobs, 18 min on this box, then the
                  ;; build stopped at its next step; the rerun repaid all of it for identical bytes)
                  ckey (when (= wrc 0)
                         (str (sha-file (str tree "/" port)) " " (sha-file ke) " " (sha-file (str tree "/" d "/wat-port.wasm")) " k1"))
                  kept (and ckey (> (mp/file-size (str tree "/" d "/encode.out")) 0) (> (mp/file-size (str tree "/" d "/census.log")) 0)
                            (= ckey (try (file/read-file (str tree "/" d "/encode.key")) (catch Exception _ ""))))
                  _ (when (not kept) (mp/delete! (str tree "/" d "/encode.out")) (mp/delete! (str tree "/" d "/encode.key")))
                  [crc ctext] (cond
                                (not= wrc 0) [1 (str "kernel-census: wat-port.vs did not compile (" wl ")\n")]
                                kept [0 (str "kernel-census: kept (encode.key unchanged: the port, ke.wasm, wat-port.wasm, k1)\n"
                                             (file/read-file (str tree "/" d "/census.log")))]
                                :else (try (kernel-census! tree aot port "k1" ".work/vs-build-k/ke.wasm" d jobs)
                                           (catch Exception e [1 (str "kernel-census: " (ex-message e) "\n")])))
                  _ (when (and (not kept) (= crc 0) (contains-text? ctext "refused 0 · failed 0"))
                      (file/write-file (str tree "/" d "/census.log") (str (last-line ctext) "\n"))
                      (file/write-file (str tree "/" d "/encode.key") ckey))
                  _ (file/write-file cl ctext)]
              (cond
                (not= crc 0) (do (say! (str "vs-build: census " p ": " (last-line ctext) " (" cl ")")) [1 (mp/buf-str out) unchecked])
                (not (contains-text? ctext "refused 0 · failed 0")) (do (say! (str "vs-build: census " p ": " (last-line ctext))) [1 (mp/buf-str out) unchecked])
                :else
                (let [[prc ptext] (if (not wabt)
                                    [0 nil]
                                    (let [[erc etext] (try (dsl-emit! tree aot (str d "/wat-port.wasm") port (str d "/port.wat") (str d "/emit") jobs)
                                                           (catch Exception e [1 (ex-message e)]))]
                                      (file/write-file el (str etext "\n"))
                                      (if (not= erc 0)
                                        [1 (str "dsl-emit: " etext)]
                                        (let [r (host/proc-run ["wat2wasm" "--enable-threads" "--enable-exceptions" (str d "/port.wat") "-o" (str d "/port.wasm")]
                                                               {:cwd tree :in :null :out :capture :err :capture})]
                                          (if (not= 0 (:exit r))
                                            [1 (str "wat2wasm: " (tail-bytes (str (:out r) (:err r)) 300))]
                                            (kernel-encode-parity (str tree "/" d "/port.wasm") (str tree "/" d "/encode.out")))))))
                      _ (when ptext (file/write-file pl ptext))
                      ;; the records by toolchain/kernel-records.vs, its own process: this program is compiled in
                      ;; windows, and a windowed program's call of a served library fn at 7 or 8 arguments throws
                      ;; `Wrong number of args` (the pair has no dispatcher at 7 or 8, docs/dynamic-link-abi.md; MEASURED
                      ;; 2026-12-08, vs.toolchain.records/kernel-records' 8, direct and by apply); the tool compiles whole
                      [rrc rtext] (when (= prc 0)
                                    (let [krw (str w "/kernel-records.wasm")]
                                      (if (not= 0 (run-log! [(str tree "/bin/vs") "compile" "toolchain/kernel-records.vs" "-o" krw] {:cwd tree :env tool-core} (str w "/kr.log")))
                                        [1 (str "kernel-records.vs did not compile (" w "/kr.log)")]
                                        (let [r (host/proc-run [aot "--host" "--env" (str "PWD=" tree) "--env" (str "VS_DIR=" tree) "--dir" "/::/" krw
                                                                port ns d (str d "/encode.out") minter "records"]
                                                               {:cwd tree :in :null :out :capture :err :capture})]
                                          [(:exit r) (trimmed (str (:out r) (:err r)))]))))
                      _ (when rtext (file/write-file rl (str rtext "\n")))]
                  (cond
                    (not= prc 0) (do (say! (str "vs-build: parity " p ": " (last-line ptext))) [1 (mp/buf-str out) unchecked])
                    (not= rrc 0) (do (say! (str "vs-build: " rtext " (" rl ")")) [1 (mp/buf-str out) unchecked])
                    :else
                    (let [cline (last-line ctext) di (mp/index-of cline "· defns" 0)]
                      (when (not wabt)
                        (say! (str "kernel " p ": parity NOT RUN — no wat2wasm on this box's PATH (wabt 1.0.39, toolchain/pins.tsv): its census bodies are unchecked against wabt")))
                      (say! (str "kernel " p ": " (if (>= di 0) (subs cline (+ di 3)) cline) " · " (if ptext (last-line ptext) "parity NOT RUN") " · " (last-line rtext)))
                      (recur (rest ps) (if wabt unchecked (conj unchecked p))))))))))))))


(defn- session-census!
  "THE KERNEL CENSUS IN THE SESSION: the defn texts `texts` encoded by THIS TREE's encoder (src/vs/wasm/encode.vs,
   src/vs/toolchain/kencode.vs, src/vs/toolchain/bytes.vs), loaded into the dev image's session (THE FAST LOOP,
   docs/procedure.md §1), against the context <d>/context, 100 defns a request; the K/R lines into <d>/encode.out ->
   [rc the KERNEL-CENSUS line]. A compiled census tool links the PAIR's served vs.wasm.encode (compose.vs art-has-ns?
   skips a namespace the artifact carries), so an encoder edit reaches it only after a landing; the kernel's own ops
   (atomics, rotr, the one-armed if, i64.store32, the f32 reinterprets — MEASURED 2026-12-08: 23 defns refused and
   rb_assoc trapping under the served encoder) are encoded here by the tree's"
  [tree d texts]
  (let [at (fn [p] (str tree "/" p)) ses (at d)
        img (str tree "/src/vs/kernel/wasm/valuescript-dev.wasm")
        embed (let [e (System/getenv "VS_EMBED")] (if (and e (not= e "")) e (str tree "/src/engine/aot/out/vs-embed-native")))
        n (count texts)
        starts (vec (range 0 n 100))
        reqs (mp/buf)
        req (fn [op id p] (mp/buf-add! reqs (str op " " id " " (count p) "\n" p)))
        files (concat ["ke-encode.vs" "ke-bytes.vs" "ke-kencode.vs" "ke-ctx.vs"] (map (fn [s] (str "kq" s ".vs")) starts))]
    (doseq [[f src] [["ke-encode.vs" "src/vs/wasm/encode.vs"] ["ke-bytes.vs" "src/vs/toolchain/bytes.vs"]
                     ["ke-kencode.vs" "src/vs/toolchain/kencode.vs"]]]
      (file/write-file (str ses "/" f) (file/read-file (at src))))
    (file/write-file (str ses "/ke-ctx.vs") "(def ctx-items (rest (read-string (slurp \"context\"))))")
    (doseq [s starts]
      (mp/delete! (str ses "/ko" s ".txt"))
      (file/write-file (str ses "/kc" s ".vs") (str "[" (apply str (interpose "\n" (subvec texts s (min n (+ s 100))))) "]"))
      (file/write-file (str ses "/kq" s ".vs")
                       (str "(let [out (atom [])] (census! (fn [l] (swap! out conj l)) \"kernel\" ctx-items (read-string (slurp \"kc" s ".vs\")) "
                            s " true) (spit \"ko" s ".txt\" (apply str (interpose \"\\n\" @out))) (str (count @out)))")))
    (loop [fs files id 1] (when (seq fs) (req "load" id (first fs)) (recur (rest fs) (+ id 2))))
    (req "quit" (+ 1 (* 2 (count files))) "")
    (let [r (host/proc-run [embed "--exec-load" "abi" "--dir" (str ses "::/") img "session" "exec" "lazy" "session.vs"]
                           {:in :text :in-text (mp/buf-str reqs) :out :file :out-file (str ses "/ke-rows") :err :file :err-file (str ses "/ke-err")})
          rows (try (file/read-file (str ses "/ke-rows")) (catch Exception _ ""))
          errs (filter (fn [l] (mp/starts-with? l "E ")) (text-lines rows))
          enc-out (apply str (map (fn [s] (kr-lines (try (file/read-file (str ses "/ko" s ".txt")) (catch Exception _ "")))) starts))
          cnt (fn [pfx] (count (filter (fn [l] (mp/starts-with? l pfx)) (text-lines enc-out))))
          k (cnt "K ") rf (cnt "R ") failed (- n (+ k rf))
          line (str "KERNEL-CENSUS: vs.kernel.wasm.kernel k1 (the session, this tree's encoder) · defns " n " · written " k
                    " · refused " rf " · failed " failed)]
      (file/write-file (at (str d "/encode.out")) enc-out)
      (cond
        (not (= 0 (:exit r))) [1 (str "kernel-census: the session exited " (:exit r) " (" ses "/ke-err)\n" line "\n")]
        (seq errs) [1 (str "kernel-census: the session refused a request: " (first errs) "\n" line "\n")]
        :else [0 (str line "\n")]))))

;; ── THE KERNEL LEG, WAT-FREE — kernel.wasm from vs.kernel.wasm.kernel's module-form on the native launcher ─────────────
;; scripts/kernel-rebuild writes the kernel's WAT under wasmtime and wabt assembles it; neither is on every box. This leg
;; takes the road the kernel PORTS take to the template (THE FOLD: census → kernel-assemble): vs-to-wat.vs `census`
;; writes the module's context and its defns, each read back equal to the form it was printed from (or refused) → the
;; census encodes every defn in the dev image's session with THIS tree's encoder (session-census!) → kernel-assemble.vs writes the module from the
;; bodies and the context (K1's ks_lowered with it) → toolchain/validate.vs reads it valid. Where wasmtime and wabt are
;; on the PATH, kernel-rebuild's kernel is built too and the two must be the same bytes (KERNEL-PARITY).

(defn- kernel-wasm-leg
  "-> [rc text]; the kernel module at <tree>/.work/vs-build-kw/kernel.wasm"
  [tree w aot jobs]
  (let [d ".work/vs-build-kw" at (fn [p] (str tree "/" p))
        out (mp/buf) say! (fn [s] (mp/buf-add! out (str s "\n")))
        fail (fn [s] (say! s) [1 (mp/buf-str out)])
        tool (fn [src wasm] (if (= 0 (run-log! [(str tree "/bin/vs") "compile" src "-o" (at (str d "/" wasm))] {:cwd tree :env tool-core} (at (str d "/compile-" wasm ".log"))))
                              nil
                              (str src " did not compile (" (at (str d "/compile-" wasm ".log")) ")")))
        run (fn [args] (host/proc-run (into [aot "--host" "--dir" (str tree "::/")] args) {:cwd tree :in :null :out :capture :err :capture}))]
    (delete-tree! (at (str d "/run"))) (mkdirs! (at d))
    (let [t0 (System/currentTimeMillis)
          e1 (tool "src/vs/kernel/wasm/vs-to-wat.vs" "vs-to-wat.wasm")]
      (if e1
        (fail (str "kernel leg: " e1))
        (let [_ (say! (str "kernel leg: driver compiled (" (quot (- (System/currentTimeMillis) t0) 1000) " s)"))
              ci (run [(at (str d "/vs-to-wat.wasm")) (str d "/context") "census" (str d "/defns.txt")])
              cl (or (first (filter (fn [l] (mp/starts-with? l "CENSUS-INPUT:")) (text-lines (str (:out ci))))) "")]
          (say! (str (:out ci) (:err ci)))
          (if (not= 0 (:exit ci))
            (fail (str "kernel leg: census input refused (rc " (:exit ci) ") " cl))
            (let [texts (vec (remove (fn [l] (= l "")) (text-lines (file/read-file (at (str d "/defns.txt"))))))
                  ;; the census's key (as kernel-leg's): its inputs' bytes — the context, the defns, the encoder's sources
                  ;; and the image whose session encodes them
                  ckey (str (sha-file (at (str d "/context"))) " " (sha-file (at (str d "/defns.txt")))
                            " " (sha-file (at "src/vs/wasm/encode.vs")) " " (sha-file (at "src/vs/toolchain/kencode.vs"))
                            " " (sha-file (at "src/vs/toolchain/bytes.vs")) " " (sha-file (at "src/vs/kernel/wasm/valuescript-dev.wasm")) " k1 session")
                  kept (and (> (mp/file-size (at (str d "/encode.out"))) 0)
                            (= ckey (try (file/read-file (at (str d "/encode.key"))) (catch Exception _ ""))))
                  _ (when (not kept) (mp/delete! (at (str d "/encode.out"))) (mp/delete! (at (str d "/encode.key"))))
                  [crc ct] (if kept
                             [0 (str "kernel-census: kept (encode.key unchanged)\n" (file/read-file (at (str d "/census.log"))))]
                             (session-census! tree d texts))
                  ok (and (= crc 0) (contains-text? ct "refused 0 · failed 0"))
                  _ (when (and ok (not kept))
                      (file/write-file (at (str d "/census.log")) (str (last-line ct) "\n"))
                      (file/write-file (at (str d "/encode.key")) ckey))]
              (say! (trimmed ct))
              (if (not ok)
                (fail (str "kernel leg: census " (last-line ct)))
                (let [e2 (tool "toolchain/kernel-assemble.vs" "kernel-assemble.wasm")
                      a (when (nil? e2) (run [(at (str d "/kernel-assemble.wasm")) "k1" (str d "/encode.out") (str d "/kernel.wasm") (str d "/context")]))]
                  (cond
                    e2 (fail (str "kernel leg: " e2))
                    (not= 0 (:exit a)) (fail (str "kernel leg: kernel-assemble rc " (:exit a) ": " (tail-bytes (str (:out a) (:err a)) 400)))
                    :else
                    (let [_ (say! (trimmed (str (:out a))))
                          e3 (tool "toolchain/validate.vs" "validate.wasm")
                          v (when (nil? e3) (run [(at (str d "/validate.wasm")) (str d "/kernel.wasm")]))
                          kb (file/read-file (at (str d "/kernel.wasm")))]
                      (cond
                        e3 (fail (str "kernel leg: " e3))
                        (not= 0 (:exit v)) (fail (str "kernel leg: the kernel is not valid: " (trimmed (str (:out v) (:err v)))))
                        (not (contains-text? kb "ks_lowered")) (fail "kernel leg: the assembled kernel carries no ks_lowered export — not K1, refused")
                        :else
                        (do (say! (str "KERNEL-LEG: kernel.wasm " (subs (sha-file (at (str d "/kernel.wasm"))) 0 16) " " (mp/file-size (at (str d "/kernel.wasm")))
                                       " B · defns " (count texts) " · valid · K1 (ks_lowered) · " (quot (- (System/currentTimeMillis) t0) 1000) " s"))
                            [0 (mp/buf-str out)])))))))))))))

;; ── THE BY-FORM BUILDER LINK — vs.main.seslink/link-stream!, the one link (the front's dev image runs it too) ──────────
;; What toolchain/byform-link added around the link, kept here: the procedure check (was scripts/check-procedure-current)
;; and THE TWO-TIMES STOP (was toolchain/price-guard). Every module runs on the native launcher; a new template's native
;; build runs before its first run, outside the price (wasmtime compiled a module inside the run the price measured),
;; the deadline moved by its wall.

(def procedure-files
  ["docs/procedure.md" "toolchain/prices.tsv" "CLAUDE.md" "AGENTS.md" "docs/build.md" "toolchain/bake-cut" "toolchain/byform-link"
   "toolchain/byform-land" "toolchain/price-guard" "toolchain/vs-build.vs" "toolchain/session-start.vs" "toolchain/records.py"
   "toolchain/chain" "toolchain/README.md"])

(defn procedure-current
  "is this checkout building by MAIN's current procedure? (scripts/check-procedure-current) The newest commit on
   origin/main that touched a procedure file must be an ancestor of HEAD -> [3 text] STALE, else [0 text] (CURRENT, or
   UNKNOWN when origin/main cannot be read: offline warns, never blocks)"
  [tree]
  (let [git (fn [args] (try (host/proc-run (into ["git" "-C" tree] args) {:in :null :out :capture :err :null}) (catch Exception _ {:exit 1 :out ""})))
        out (fn [args] (trimmed (or (:out (git args)) "")))]
    (git ["fetch" "-q" "origin" "main"])
    (if (not= 0 (:exit (git ["rev-parse" "-q" "--verify" "origin/main"])))
      [0 "PROCEDURE UNKNOWN: origin/main cannot be read (offline?) — main's procedure governs; check it before building"]
      (let [last (out (into ["log" "-1" "--format=%H" "origin/main" "--"] procedure-files))
            anc? (fn [] (= 0 (:exit (git ["merge-base" "--is-ancestor" last "HEAD"]))))]
        (cond
          (= last "") [0 "PROCEDURE UNKNOWN: no procedure commit found on origin/main"]
          (or (anc?)
              (and (= (out ["rev-parse" "--is-shallow-repository"]) "true")
                   (do (git ["fetch" "-q" "--deepen=800" "origin" "main" (out ["rev-parse" "--abbrev-ref" "HEAD"])]) (anc?))))
          [0 (str "PROCEDURE CURRENT: main's last procedure change (" (out ["log" "-1" "--format=%h %ad" "--date=short" last]) ") is merged")]
          :else
          (let [mb (out ["merge-base" "HEAD" "origin/main"])]
            [3 (str "PROCEDURE STALE: main changed the build procedure in commits this branch has not merged — merge origin/main first.\n"
                    "  main's procedure governs (docs/procedure.md).\n"
                    (if (= mb "")
                      "  (no merge base found: the clone may be too shallow — git fetch --deepen=2000 origin main)\n"
                      (str "  behind origin/main by " (out ["rev-list" "--count" (str mb "..origin/main")]) " commits; procedure commits not merged:\n"
                           (apply str (map (fn [l] (str "    " (subs l 0 (min 136 (count l))) "\n"))
                                           (take 15 (text-lines (out (into ["log" "--format=%h %ad %s" "--date=short" (str mb "..origin/main") "--"] procedure-files))))))
                           "  files: " (apply str (interpose " " (text-lines (out (into ["diff" "--name-only" mb "origin/main" "--"] procedure-files))))) "\n")))]))))))


(defn- leg-limit-ms
  "THE TWO-TIMES STOP (was toolchain/price-guard): twice the leg's ledger price (toolchain/prices.tsv, read from the
   tree, never from the environment; a decimal limit rounds up to the next whole second), in ms -> [limit-ms price];
   throws when the ledger has no price for the leg"
  [tree leg]
  (let [row (first (filter (fn [l] (mp/starts-with? l (str leg "\t"))) (text-lines (file/read-file (str tree "/toolchain/prices.tsv")))))
        p (when row (let [a (inc (count leg)) e (mp/index-of row "\t" a)] (subs row a (if (< e 0) (count row) e))))
        ;; the price in tenths of a second: digits, at most one `.` between digits (price-guard's case pattern)
        dot (when p (mp/index-of p "." 0))
        ok (and p (> (count p) 0) (not= dot 0) (not= dot (dec (count p)))
                (every? (fn [i] (let [c (.charCodeAt p i)] (or (<= 48 c 57) (and (= c 46) (= i dot))))) (range (count p))))
        whole (when ok (parse-long (if (< dot 0) p (subs p 0 dot))))
        frac? (and ok (>= dot 0) (some (fn [i] (not= (.charCodeAt p i) 48)) (range (inc dot) (count p))))]
    (when (not ok) (throw (ex-info (str "FATAL price-guard: no price for '" leg "' in toolchain/prices.tsv") {})))
    ;; 2 x price rounded up to a whole second: 2 x whole, +1 when a nonzero fraction makes 2 x it pass the next second
    [(* 1000 (+ (* 2 whole) (if frac? (let [f (subs p (inc dot)) n (parse-long f) d (reduce (fn [a _] (* a 10)) 1 (range (count f)))] (quot (+ (* 2 n) (dec d)) d)) 0))) p]))

(defn- run-by!
  "proc-run's map for argv / opts, the child stopped — SIGKILL to its process group, {:exit 124 :stopped true} — once
   `deadline` (epoch ms; nil: none) passes: the step raced against a `sleep` child for the time left, whichever ends
   first decides (no other child of this process runs beside a link step)"
  [argv opts deadline]
  (if (nil? deadline)
    (host/proc-run argv opts)
    (let [left (- deadline (System/currentTimeMillis))]
      (if (<= left 0)
        {:exit 124 :stopped true}
        (let [id (host/proc-spawn argv (assoc opts :session true))
              sl (host/proc-spawn ["sleep" (str (quot (+ left 999) 1000))] {:in :null :out :null :err :null})
              r (host/proc-wait nil)]
          (if (= (:id r) id)
            (do (host/proc-kill sl) (host/proc-wait sl) r)
            (do (host/proc-kill id) (host/proc-wait id) {:exit 124 :stopped true})))))))

(defn- tool!
  "the toolchain program <src> (relative to the tree, or absolute under it) compiled into <tools>/<t>.wasm by the
   installed pair, kept only while its key stands (keyed-tool! under kernel-tool-key: the pair, the entry, every .vs of
   src/vs/toolchain and every kernel-tool-sources file) -> its path, or nil (<logs>/compile-<t>.log). MEASURED
   2026-12-12 6:17 AM ET (C, the THE LITERAL WITHOUT A LEAF probe): this kept any <t>.wasm already there, so a re-run
   of `vs build --link` in the same work dir ran the 6:07 wat-port.wasm, built before node_shapes.vs's lit_ceq edit
   (61523cf0fd5), and its `generated` check read the corrected port STALE"
  [tree tools logs t src]
  (let [wasm (str tools "/" t ".wasm")
        pre (str tree "/")
        entry (if (= (mp/index-of src pre 0) 0) (subs src (count pre)) src)
        minter (sha-file (str tree "/src/vs/kernel/wasm/valuescript.wasm"))]
    (when (= 0 (keyed-tool! tree src wasm (kernel-tool-key tree entry minter) (str logs "/compile-" t ".log") nil))
      wasm)))

(defn byform-link!
  "THE BY-FORM BUILDER LINK over <stream> into <work> (absolute paths): vs.main.seslink/link-stream! under
   BYFORM_LINK_POLICY (direct, or redef behind the decommission guard), behind the procedure check and the two-times stop
   -> [rc its log]; rc 124 a stop, 4 a decommissioned :redef link"
  [tree root aot work stream]
  (let [logs (str work "/logs") tools (str work "/tools") lg (str work "/byform-link.log")
        notes (mp/buf) note! (fn [s] (mp/buf-add! notes (str s "\n")))
        text (fn [] (str (mp/buf-str notes) (try (file/read-file lg) (catch Exception _ ""))))
        policy (let [p (System/getenv "BYFORM_LINK_POLICY")] (if (and p (not= p "")) p "direct"))]
    (mkdirs! logs) (mkdirs! tools) (mp/delete! lg)
    (if (and (= policy "redef") (not= (System/getenv "VS_DECOMMISSIONED_FLOW") "1") (not= (System/getenv "BYFORM_LINK_PURPOSE") "macro-image")
             (let [m (try (file/read-file (str tree "/src/vs/kernel/wasm/valuescript.manifest.json")) (catch Exception _ ""))
                   i (mp/index-of m "\"sourceCommit\"" 0)
                   src (when (>= i 0) (let [a (inc (mp/index-of m "\"" (+ i 15)))] (subs m a (mp/index-of m "\"" a))))]
               (or (nil? src)
                   (not= 0 (:exit (host/proc-run ["git" "-C" tree "diff" "--quiet" src "--" "records"] {:in :null :out :null :err :null})))
                   (not= "" (trimmed (or (:out (host/proc-run ["git" "-C" tree "status" "--porcelain" "--" "records"] {:in :null :out :capture :err :null})) ""))))))
      [4 "DECOMMISSIONED: this is being decommissioned - use the fast path (docs/procedure.md §1): a :redef dev image is linked ONCE PER LANDING, over the landed records. A kernel port change needs a probe pair (the default :direct link). Override, with the reason named in your commit: VS_DECOMMISSIONED_FLOW=1\n"]
      (let [[prc ptext] (if (= (System/getenv "VS_PROCEDURE_STALE_OK") "1") [0 "procedure check skipped: VS_PROCEDURE_STALE_OK=1"] (procedure-current tree))]
        (file/write-file (str logs "/procedure.log") (str ptext "\n"))
        (note! ptext)
        (if (= prc 3)
          [1 (str (text) "FATAL procedure STALE: merge origin/main first (logs/procedure.log)\n")]
          (let [leg (if (= policy "redef") "link-redef" "link")
                [lim price] (leg-limit-ms tree leg)
                began (System/currentTimeMillis)
                dl (atom (+ began lim))
                built (atom #{})
                ;; ONE-TIME COSTS ARE OUTSIDE THE PRICE: a module's first native build (the template's, a tool's) and a
                ;; tool's compile from source run before the leg's work, the deadline moved by their wall. MEASURED
                ;; 2026-12-07 9:37 PM ET (K-1 probe, a fresh <work>/tools): five tool compiles (wat-port, kernel-assemble,
                ;; bake, dropdel, validate) and their native builds put a link whose own steps finished (pairlink rc 0,
                ;; verify rc 0) past 2x its 351 s row; the row prices the link, not the toolchain's first build
                outside! (fn [f] (let [nb (System/currentTimeMillis) v (f)] (swap! dl + (- (System/currentTimeMillis) nb)) v))
                tool (fn [t src]
                       (let [hit (> (mp/file-size (str tools "/" t ".wasm")) 0)
                             p (outside! (fn [] (tool! tree tools logs t src)))]
                         (when (and p (not hit)) (note! (str "tool " t ": compiled (outside the price; logs/compile-" t ".log)")))
                         p))
                run (fn [lopts module args popts]
                      ;; a module the native engine has not built this link: its build first, outside the price
                      (when (not (contains? @built module))
                        (let [nb (System/currentTimeMillis)
                              r (host/proc-run [aot "--build" module] {:in :null :out :capture :err :capture})
                              nw (- (System/currentTimeMillis) nb)
                              lg (str "native-" (basename module) ".log")]
                          (swap! dl + nw) (swap! built conj module)
                          (file/write-file (str logs "/" lg) (str (:out r) (:err r)))
                          (note! (str "the native build of " (basename module) ": " (quot nw 1000) " s, rc " (:exit r) " (outside the price; logs/" lg ")"))))
                      (run-by! (-> [aot "--host"] (into lopts) (conj module) (into args)) (merge {:in :null} popts) @dl))
                ops {:run run
                     :tool tool
                     :sha sha-file
                     :valid (fn [m]
                              (let [vt (tool "validate" "toolchain/validate.vs")
                                    r (when vt (run ["--dir" "/::/"] vt [m] {:out :capture :err :capture}))]
                                (file/write-file (str logs "/byform-valid.log") (str (:out r) (:err r)))
                                (when-not (and r (= 0 (:exit r)))
                                  (throw (ex-info (str "byform INVALID (logs/byform-valid.log): " (last-line (str (:out r) (:err r)))) {:seslink true})))
                                true))
                     :log note!
                     :now (fn [] (System/currentTimeMillis))
                     :what "the pair"}
                r (try (seslink/link-stream! ops tree root work stream policy) [0 nil]
                       (catch Exception e [1 (ex-message e)]))]
            (cond
              (> (System/currentTimeMillis) @dl)
              (let [line (str "STOP " leg ": ran " (quot (- (System/currentTimeMillis) began) 1000) "s, past 2x its ledger price (" price
                              " s, toolchain/prices.tsv) — killed. A diagnosis to make, not a run to repeat. (" (et-clock (System/currentTimeMillis)) ")")]
                (mkdirs! (str tree "/.work"))
                (file/write-file (str tree "/.work/price-stops.log")
                                 (str (try (file/read-file (str tree "/.work/price-stops.log")) (catch Exception _ "")) line "\n"))
                [124 (str (text) line "\n")])
              (not= 0 (first r)) [1 (str (text) "FATAL " (second r) "\n")]
              :else [0 (text)])))))))

;; the corpus in link order, as records.vs's corpus-order (the stream): U7 step 5 (54be98846e6) added sha256, meter/schedule,
;; cost/axioms and cost/infer there and to `corpus`, not here, so the harvest never wrote their records. MEASURED before (K6,
;; 2026-12-14 11:17 PM ET): `vs build --plan` lists the four files' 123 definitions as unrecorded on every run; the harvest
;; of main's analyzer text wrote vs.analyzer/cost-def-cert naming vs.cost.infer/analyzer-certificate, which no record
;; carries, and the land's pairlink trapped, "memory fault at wasm address 0x356a000c in linear memory of size 0x356a0000"
(def corpus-order ["reader" "ir" "analyzer_scope" "macros" "analyzer" "core" "jit/wasm_numtype" "jit/wasm_builder" "jit_wasm"
                   "jit/runtime_abi" "compiler_utils" "wasm/backend" "wasm/encode" "toolchain/sha256" "meter/schedule" "cost/axioms"
                   "cost/infer" "toolchain/meter"])   ;; U7 step 5 (and step 9's toolchain/meter) added the last four to the corpus (the other lists, corpus_lists_agree); this one drives the harvest: without them no record of vs.cost.* was ever minted and the pair held no vs.cost.infer (UNRESOLVED vs.cost.infer/analyzer-certificate)


(defn- split-tab "the tab-separated fields of l" [l]
  (let [n (count l)] (loop [p 0 out []] (let [i (mp/index-of l "\t" p)] (if (< i 0) (conj out (subs l p n)) (recur (inc i) (conj out (subs l p i))))))))

;; ── THE BY-FORM LAND, in the language (was toolchain/byform-land + speed-gate + land-prime, bash under wasmtime) ──────
;; The same steps over the linked work dir, every module on the native launcher: the nine landed files into <work>/land —
;; the builder (byform.*), its manifest (manifest.vs `byform` over the source tree at the source commit), the core
;; derived by core-modules + the builder's own `core drop` (its walk's E receipt: no coarse fallback), both seals
;; verified — then THE SPEED GATE (the fixed probe compiled by the new pair and by the tree's, fastest of 3 over the same
;; 162,000,000 bytes, STOP past the measured tolerance), then the prime (each landed module's native build). Under the
;; land row's two-times stop; a tool's compile and a module's first native build outside the price, as in the link.
;; MEASURED 2026-12-07 9:52 PM ET: the bash land died `FATAL compile manifest.vs` (`vs: wasmtime absent`) on a box with
;; no wasmtime — the step every landing runs could not run where the rest of the build does.

(def land-tolerance 1.036)   ;; toolchain/speed-gate TOLERANCE (receipt: speed-gate-54mb-calibration-2026-11-27)
(def land-spread 1.085)      ;; toolchain/speed-gate SPREAD
(def land-bytes 162000000)   ;; toolchain/speed-gate BYTES
(def land-known "d8d7883ef49a240c97608816ed6366e2d231819979d440c0b08c1b5d8631c9e2")
(def land-line "vs speed probe: the same 1,000,000 bytes on every landing\n")

(defn- fx2 [x] (mp/py-fixed x 2))

(defn byform-land!
  "THE BY-FORM LAND over <work> (byform-link's: byform.{wasm,symtab,names}, template.wasm + template.built) and the
   stream the link read, for <src> (the source commit) -> [rc its log]; the nine files in <work>/land"
  [tree root aot work stream src]
  (let [logs (str work "/logs") tools (str work "/tools") land (str work "/land") core (str land "/core")
        out (mp/buf) say! (fn [s] (mp/buf-add! out (str s " (" (et-clock (System/currentTimeMillis)) ")\n")))
        [lim price] (leg-limit-ms tree "land")
        began (System/currentTimeMillis) dl (atom (+ began lim)) built (atom #{})
        outside! (fn [f] (let [nb (System/currentTimeMillis) v (f)] (swap! dl + (- (System/currentTimeMillis) nb)) v))
        fail (fn [s] (throw (ex-info s {:land true})))
        tool (fn [t] (or (outside! (fn [] (tool! tree tools logs t (str "toolchain/" t ".vs"))))
                         (fail (str "compile " t ".vs (logs/compile-" t ".log)"))))
        native! (fn [m] (when (not (contains? @built m))
                          (outside! (fn [] (host/proc-run [aot "--build" m] {:in :null :out :capture :err :capture})))
                          (swap! built conj m)))
        ;; a module run with <dir> preopened as `/` (cwd dir), stdout and stderr captured, under the deadline
        run (fn [dir m args] (native! m)
              (let [r (run-by! (-> [aot "--host" "--dir" (str dir "::/") m] (into args)) {:cwd dir :in :null :out :capture :err :capture} @dl)]
                (when (:stopped r) (fail "STOP"))
                r))
        need (fn [r tag what] (let [t (str (:out r) (:err r))]
                                (if (and (= 0 (:exit r)) (contains-text? t tag)) t (fail (str what " (rc " (:exit r) "): " (last-line t))))))
        tagged (fn [t tag] (first (filter (fn [l] (mp/starts-with? l tag)) (text-lines t))))
        sha (fn [p] (sha-file p))
        seal! (fn [m]
                (let [d (subs m 0 (.lastIndexOf m "/")) stem (subs m 0 (- (count m) 5))
                      r (run d m ["symtab" "-"])]
                  (when (not= 0 (:exit r)) (fail (str "symtab - of " m)))
                  (file/write-file (str stem ".img") (str (:out r)))
                  (tagged (need (run "/" (tool "symtab") ["seal" m (str stem ".img") (sha m)]) "SYMTAB-SEAL: " (str "seal " m)) "SYMTAB-SEAL: ")))
        verify! (fn [m sc]
                  (let [d (subs m 0 (.lastIndexOf m "/")) stem (subs m 0 (- (count m) 5))
                        r (run d m ["symtab" "-"])]
                    (when (not= 0 (:exit r)) (fail (str "symtab - of " m)))
                    (file/write-file (str stem ".vimg") (str (:out r)))
                    (tagged (need (run "/" (tool "symtab") ["verify" m sc (str stem ".vimg") (sha m)]) "SYMTAB-VERIFY" (str (basename m) " sidecar")) "SYMTAB-VERIFY")))
        corpus (map (fn [c] (str "vs/src/vs/" c ".vs")) corpus-order)
        git-show (fn [rev path] (host/proc-run ["git" "-C" tree "show" (str rev ":" path)] {:in :null :out :capture :err :capture}))]
    (mkdirs! logs) (mkdirs! tools)
    (try
      (do
        (mp/delete! (str tools "/manifest.wasm"))   ;; the tree's manifest.vs carries the byform verb: compiled fresh
        (doseq [t ["manifest" "symtab" "core-modules"]] (tool t))
        (when (not (> (mp/file-size (str stream "/all.rec")) 0)) (fail (str "no linked stream at " stream " (all.rec)")))
        (delete-tree! land) (mkdirs! core)
        (doseq [x ["wasm" "symtab" "names"]]
          (when (not (> (mp/file-size (str work "/byform." x)) 0)) (fail (str "no byform." x)))
          (file/write-file (str land "/valuescript." x) (file/read-file (str work "/byform." x))))
        (say! (str "land: the by-form artifact as valuescript.* (" (mp/file-size (str land "/valuescript.wasm")) " B, sha "
                   (subs (sha (str land "/valuescript.wasm")) 0 16) ")"))
        ;; the replaced manifest: the committed builder manifest this landing supersedes
        (let [g (git-show "HEAD" "src/vs/kernel/wasm/valuescript.manifest.json")]
          (when (not= 0 (:exit g)) (fail "no committed manifest"))
          (file/write-file (str land "/replaced.manifest.json") (:out g)))
        ;; the source tree at the source commit, with member digests
        (let [st (str land "/source-tree")]
          (doseq [f corpus]
            (let [g (git-show src (subs f 3)) p (str st "/" f)]
              (when (= 0 (:exit g))
                (mkdirs! (subs p 0 (.lastIndexOf p "/")))
                (file/write-file p (:out g))
                (let [r (run "/" (tool "manifest") ["members" p (str p ".members")])]
                  (when (or (not= 0 (:exit r)) (not (exists? (str p ".members")))) (fail (str "members " f)))))))
          (say! (str "land: source tree at " src " + members"))
          ;; the template THIS LINK built, its sha the one the link recorded
          (when (not (and (> (mp/file-size (str work "/template.wasm")) 0) (> (mp/file-size (str work "/template.built")) 0)))
            (fail "no template built by this link (<work>/template.wasm + template.built)"))
          (when (not= (sha (str work "/template.wasm")) (trimmed (file/read-file (str work "/template.built"))))
            (fail "template.wasm is not the template this link built (template.built)"))
          (file/write-file (str land "/digests")
                           (apply str (concat (map (fn [f] (str f " " (sha f) "\n"))
                                                   [(str land "/valuescript.wasm") (str land "/valuescript.symtab") (str land "/valuescript.names") (str work "/template.wasm")])
                                              (mapcat (fn [f] (concat [(str root "/" f " " (sha (str root "/" f)) "\n")]
                                                                      (if (exists? (str st "/" f)) [(str st "/" f " " (sha (str st "/" f)) "\n")] [])))
                                                      corpus))))
          (let [t (need (run "/" (tool "manifest") ["byform" "--artifact" (str land "/valuescript.wasm") "--template" (str work "/template.wasm")
                                                     "--template-manifest" (str land "/replaced.manifest.json") "--stream" stream
                                                     "--source-commit" src "--repo" root "--source-tree" st "--digests" (str land "/digests")
                                                     "--out" (str land "/valuescript.manifest.json")])
                        "wrote " "builder manifest")]
            (file/write-file (str logs "/land-manifest.log") t)
            (say! (str "land: " (tagged t "wrote ")))))
        ;; the core, derived from the builder
        (doseq [x ["wasm" "names" "manifest.json"]] (file/write-file (str core "/valuescript." x) (file/read-file (str land "/valuescript." x))))
        (let [t (need (run "/" (tool "core-modules") [(str land "/valuescript.wasm") (str tree "/toolchain/core-set.tsv") (str core "/valuescript-core.modules")])
                      "CORE-MODULES: " "core-modules")]
          (say! (str "land: " (let [l (tagged t "CORE-MODULES: ") i (mp/index-of l " -> " 0)] (if (< i 0) l (subs l 0 i))))))
        (file/write-file (str core "/core.drop")
                         (apply str (keep (fn [l] (let [fs (split-tab l)] (when (and (= (first fs) "drop") (>= (count fs) 4)) (str (nth fs 2) "\t" (nth fs 3) "\n"))))
                                          (text-lines (file/read-file (str core "/valuescript-core.modules"))))))
        (let [r (run core (str core "/valuescript.wasm") ["core" "drop" "core.drop" "valuescript.wasm"])
              e (str (:err r))
              el (last (filter (fn [l] (mp/starts-with? l "E ")) (text-lines e)))
              ef (when el (vec (split-words el)))]
          (file/write-file (str core "/core.err") e)
          (when (not= 0 (:exit r)) (fail (str "the core verb (land/core/core.err): " (last-line e))))
          (when (not (> (mp/file-size (str core "/valuescript-core.wasm")) 0)) (fail "the core verb wrote no valuescript-core.wasm"))
          (when (not (and ef (= 5 (count ef)) (= "0" (nth ef 3)) (= "0" (nth ef 4))))
            (fail (str "the core verb's walk took a coarse fallback: " el)))
          (say! (str "land: the core's walk " el " (no coarse fallback)")))
        (say! (str "land: core " (seal! (str core "/valuescript-core.wasm"))))
        (file/write-file (str core "/digests")
                         (apply str (map (fn [f] (str core "/" f " " (sha (str core "/" f)) "\n"))
                                         ["valuescript-core.wasm" "valuescript.wasm" "valuescript-core.symtab" "valuescript-core.names" "valuescript-core.modules"])))
        (let [t (need (run "/" (tool "manifest") ["core" "--core" (str core "/valuescript-core.wasm") "--builder" (str core "/valuescript.wasm")
                                                   "--digests" (str core "/digests") "--out" (str core "/valuescript-core.manifest.json")])
                      "wrote " "core manifest")]
          (say! (str "land: core " (tagged t "wrote "))))
        (doseq [x ["wasm" "symtab" "names" "manifest.json" "modules"]]
          (file/write-file (str land "/valuescript-core." x) (file/read-file (str core "/valuescript-core." x))))
        (say! (str "land: " (verify! (str land "/valuescript-core.wasm") (str land "/valuescript-core.symtab"))))
        (say! (str "land: " (verify! (str land "/valuescript.wasm") (str land "/valuescript.symtab"))))
        ;; THE SPEED GATE, alone after the land's work: the probe compiled by each pair, fastest of 3 over the same bytes
        (let [w (str work "/speed") in (str w "/input") prev (str tree "/src/vs/kernel/wasm")
              unmeasured (fn [s] (fail (str "SPEED-GATE: UNMEASURED — " s)))
              chunk (apply str (repeat 17241 land-line)) cn (count chunk)]
          (mkdirs! w)
          ;; the input a ~1 MB chunk at a time: whole chunks of the line, then the chunk's prefix to BYTES (the chunk is a
          ;; whole number of lines, so the stream stays `yes | head -c BYTES`). MEASURED 2026-12-12 9:22 and 9:49 AM ET
          ;; (C, the re-stamp landing, pair 3d8cfced): the one-write form built the 162 MB input as one string in this
          ;; program's slab, after the land's own work, and the build died "out of memory ... building a runtime block"
          (file/write-file in "")
          (loop [i 0] (when (< i (quot land-bytes cn)) (mfs/append-file in chunk) (recur (inc i))))
          (mfs/append-file in (subs chunk 0 (rem land-bytes cn)))
          (let [k (first (split-words (str (:out (host/proc-run ["sha256sum" in] {:in :null :out :capture :err :capture})))))]
            (when (not= k land-known) (unmeasured (str "the input is not the known " land-bytes " bytes"))))
          (let [compile! (fn [dir who]
                           (let [p (str w "/probe-" who ".wasm")]
                             (mp/delete! p)
                             (outside! (fn [] (run-log! [(str tree "/bin/vs") "compile" "toolchain/speed-probe.vs" "-o" p]
                                                        {:cwd tree :env (merge tool-core {"VALUESCRIPT_PATH" (str dir "/valuescript.wasm")
                                                                                         "VALUESCRIPT_CORE_PATH" (str dir "/valuescript-core.wasm")})}
                                                        (str w "/compile-" who ".log"))))
                             (when (not (> (mp/file-size p) 0)) (unmeasured (str "the " who " pair cannot compile the probe (speed/compile-" who ".log)")))
                             (native! p)
                             p))
                pn (compile! land "new") pp (compile! prev "previous")
                nsha (subs (sha (str land "/valuescript.wasm")) 0 16) psha (subs (sha (str prev "/valuescript.wasm")) 0 16)
                once (fn [p who i]
                       (let [t0 (System/currentTimeMillis)
                             r (run-by! [aot "--host" "--dir" "/::/" p in] {:in :null :out :capture :err :capture} @dl)
                             t (/ (- (System/currentTimeMillis) t0) 1000.0)]
                         (when (:stopped r) (fail "STOP"))
                         (when (not= (trimmed (last-line (str (:out r)))) land-known)
                           (unmeasured (str "run " i " by the " who " pair printed '" (trimmed (last-line (str (:out r)))) "', not the input's sha256")))
                         (say! (str "speed: run " i " " who ": " (fx2 t) " s"))
                         t))
                [bn bp] (loop [i 1 bn nil bp nil]
                          (let [tn (once pn "new" i) tp (once pp "previous" i)
                                bn (if (or (nil? bn) (< tn bn)) tn bn) bp (if (or (nil? bp) (< tp bp)) tp bp)]
                            (cond (>= i 3) [bn bp]
                                  (<= (* land-spread bn) (* bp land-tolerance))
                                  (do (say! (str "speed: round " i " decides: " land-spread " × ratio " (fx2 (/ bn bp)) " is within the tolerance")) [bn bp])
                                  :else (recur (inc i) bn bp))))
                verdict (if (> bn (* bp land-tolerance)) "STOP" "PASS")
                line (str "SPEED-GATE: new " nsha " " (fx2 bn) " s · previous " psha " " (fx2 bp) " s · ratio " (fx2 (/ bn bp))
                          " (tolerance " land-tolerance ") -> " verdict)]
            (say! (str "land: " line))
            (when (= verdict "STOP") (fail (str "THE SPEED GATE: " line)))))
        (say! (str "BYFORM-LAND DONE: nine files in " land))
        ;; THE PRIME: each landed module's native build, so the pair's first run compiles nothing (a failure is named, the
        ;; pair lands)
        (doseq [m ["valuescript.wasm" "valuescript-core.wasm"]]
          (let [r (host/proc-run [aot "--build" (str land "/" m)] {:in :null :out :capture :err :capture})]
            (say! (str "land: PRIME native " m (if (= 0 (:exit r)) "" (str " NOT BUILT: " (last-line (str (:out r) (:err r)))))))))
        [0 (mp/buf-str out)])
      (catch Exception e
        (let [m (ex-message e)]
          (if (or (= m "STOP") (> (System/currentTimeMillis) @dl))
            [124 (str (mp/buf-str out) "STOP land: ran " (quot (- (System/currentTimeMillis) began) 1000) "s, past 2x its ledger price (" price
                      " s, toolchain/prices.tsv) — killed. A diagnosis to make, not a run to repeat. (" (et-clock (System/currentTimeMillis)) ")\n")]
            [1 (str (mp/buf-str out) "FATAL " m "\n")]))))))

(defn- wasmtime?
  "wasmtime is on this box's PATH (a missing program is a thrown host error)"
  []
  (try (= 0 (:exit (host/proc-run ["wasmtime" "--version"] {:in :null :out :capture :err :capture}))) (catch Exception _ false)))

(defn- harvest-argv
  "the corpus leg's session (toolchain/vs-build corpus_leg: session-start's harvest of every stale corpus file, in
   corpus order) as session-start.vs runs it under the native host, or nil when no corpus file is stale. Without
   wasmtime on the PATH THE SESSION runs on the native launcher (session-start --aot): MEASURED 2026-12-07 9:14 PM ET,
   the harvest of encode.vs's 14 records died `proc: wasmtime: No such file or directory` on a box with no wasmtime"
  [tree root w files host-cmd ss]
  (let [stale (set files)
        specs (vec (keep (fn [c] (let [f (str "src/vs/" c ".vs")] (when (contains? stale f) (str root "/vs/" f "=" f)))) corpus-order))]
    (when (seq specs)
      (-> host-cmd (into [ss "--root" root "--work" (str w "/harvest")])
          (into (if (> (mp/file-size (str w "/restamp")) 0) ["--restamp" (str w "/restamp")] []))
          (into (if (wasmtime?) [] ["--aot" (str tree "/src/engine/aot/out/vs-aot")]))
          (into ["--split" "harvest"]) (into specs)))))

(defn- restamp-run!
  "THE RE-STAMP (docs/procedure.md §1 step 5): after a landing installs its pair, the pair re-mints every record it can
   — the universe (vs build mint … --into-existing universe) and eve's closure (vs build eve-mint, on the dev image the
   landing just linked) — into the tree's records, so a byte-equal record gains cutoff=<pair>, a record the pair emits
   differently is re-minted as the pair's own (diverged=), and the pair is the tree's builder of record.
   -> true when the records check then reads stale 0 · doubled 0 with the installed pair as its builder of record.
   MEASURED before (2026-12-12 11:24 PM ET, origin/main after the landing of pair 3d8cfced6b2864da): the step was a
   manual one (a landing whose pair changes how code is emitted re-mints …) and that landing skipped it. Its harvest
   had stamped records with the builder it ran on (95a011ef, the pair before), no record named 3d8cfced, the builder of
   record stayed fcd4192b, and 3d8cfced emits the literals differently (THE LITERAL WITHOUT A LEAF), so every later
   harvest by the installed pair read its own output diverged from the tree's builder of record: ts-numbers' L1 probe
   link read stale 212 (vs.jit-wasm 82, vs.wasm.backend 70, vs.core 33, vs.analyzer 16, vs.macros 11), and no landing
   could pass its records check."
  [tree w jobs]
  (let [pair (sha-file (str tree "/src/vs/kernel/wasm/valuescript.wasm"))
        vs (str tree "/bin/vs")
        recs (str tree "/records")
        t0 (System/currentTimeMillis)
        rc1 (run-log! [vs "build" "mint" tree tree (str w "/restamp-mint") recs "--into-existing" "--jobs" (str jobs) "universe"]
                      {:cwd tree} (str w "/restamp-mint.log"))]
    (say "re-stamp: the universe minted by the installed pair " (.slice pair 0 16) " (rc " rc1 ", "
         (quot (- (System/currentTimeMillis) t0) 1000) " s)")
    (if (not= rc1 0)
      (do (say "re-stamp FAILED: the universe mint (" w "/restamp-mint.log)") false)
      (let [t1 (System/currentTimeMillis)
            ;; eve's closure by parallel sessions (eve-mint-par), its sessions and its write each their own process, on
            ;; the dev image the landing just linked. MEASURED before (2026-12-19 8:50-9:24 PM ET, the landing of
            ;; d7b48382e02f9223): the serial eve-mint's one session had answered 2,475 of 5,470 requests in 2,027 s when
            ;; the harness's 2-hour job limit stopped the landing (rc 137); eve-mint-par's three groups then answered all
            ;; of them in 5,393 s (sessions) + 738 s (write)
            ew (str w "/restamp-eve") el (str tree "/toolchain/eve-closure.txt")
            menv (merge tool-core {"VS_CLI_SESSION_IMAGE" (str tree "/src/vs/kernel/wasm/valuescript-dev.wasm")})
            _ (delete-tree! ew)
            rc2a (run-log! [vs "build" "eve-mint-par" tree tree el recs ew "--sessions-only"] {:cwd tree :env menv}
                           (str w "/restamp-eve.log"))
            rc2 (if (not= rc2a 0) rc2a
                    (run-log! [vs "build" "eve-mint-par" tree tree el recs ew "--write-only"] {:cwd tree :env menv}
                              (str w "/restamp-eve-write.log")))
            _ (say "re-stamp: eve's closure minted by " (.slice pair 0 16) " (rc " rc2 ", "
                   (quot (- (System/currentTimeMillis) t1) 1000) " s)")
            ;; THE COHOST FAMILY (toolchain/cohost-closure.txt, K6): its records are minted by eve-mint as eve's are, so
            ;; the installed pair re-mints them too. MEASURED before (2026-12-19 11:24 PM ET, the same landing): the
            ;; re-stamp minted the universe and eve's closure only, and the check read stale 5,218 — every one a record
            ;; of the family's 14 sources still minted by 84d843e7bb4b9a9b, unverified against the new builder of record
            ;; gated on the sessions (rc2a), not the write (rc2): the write's exit is its own records check, which reads
            ;; the family stale until this mint runs. MEASURED before (2026-12-20 4:35 AM ET, the landing of
            ;; 8881f3d3ecef8c1a): the write took all 13,643 records and exited 1 on stale 5,218 — every one the family's —
            ;; so gating on rc2 skipped the one step that clears them; the check below decides
            t2 (System/currentTimeMillis)
            rc3 (if (and (= rc2a 0) (seq (cohost-closure tree)))
                  (run-log! [vs "build" "eve-mint" tree (str tree "/toolchain/cohost-closure.txt") recs (str w "/restamp-cohost")]
                            {:cwd tree :env menv} (str w "/restamp-cohost.log"))
                  rc2)
            _ (when (seq (cohost-closure tree))
                (say "re-stamp: the cohost family minted by " (.slice pair 0 16) " (rc " rc3 ", "
                     (quot (- (System/currentTimeMillis) t2) 1000) " s)"))
            chk (with-out-str (records/check tree recs nil))
            _ (file/write-file (str w "/restamp-check.log") chk)
            cl (or (first (filter (fn [l] (mp/starts-with? l "RECORDS-CHECK:")) (text-lines chk))) "")
            ok (and (contains-text? chk "stale 0 · doubled 0") (contains-text? cl (str " · minter " (.slice pair 0 16) " ")))]
        (say "re-stamp: " (.slice cl 0 (min 160 (.-length cl))))
        (when (not ok)
          (say "re-stamp FAILED: the records check after the re-stamp is not stale 0 · doubled 0 with builder of record "
               (.slice pair 0 16) " (" w "/restamp-check.log)"))
        ok))))

(defn- restamp!
  "THE RE-STAMP, once (mp/restamp-skip?): when the records check already reads stale 0 · doubled 0 with the installed
   pair as the builder of record, there is nothing to re-mint and the step is skipped; else restamp-run!.
   MEASURED before (2026-12-13): the landing of pair 427bca2a7acd79af re-stamped by hand (universe 733 s, eve's closure
   2.5 h), and the --land that proves it would have re-minted the same records again, unconditionally."
  [tree w jobs]
  (let [pair (sha-file (str tree "/src/vs/kernel/wasm/valuescript.wasm"))
        chk (with-out-str (records/check tree (str tree "/records") nil))]
    (file/write-file (str w "/restamp-precheck.log") chk)
    (if (mp/restamp-skip? chk (.slice pair 0 16))
      (do (say "re-stamp: SKIPPED — the records already read stale 0 · doubled 0 with builder of record " (.slice pair 0 16)) true)
      (restamp-run! tree w jobs))))

(defn- land-commit-records!
  "THE LANDING'S OWN RECORDS (mp/land-records-commit): before the dev image, the records the landing's kernel ports and
   harvest wrote are committed, so HEAD:records — the dev image's key — names them -> true when the records tree is
   then clean (git's own log in w/records-commit.log)."
  [tree w]
  (let [porc (fn [] (or (:out (host/proc-run ["git" "-C" tree "status" "--porcelain" "--" "records"] {:out :capture :err :null})) ""))
        plan (mp/land-records-commit tree (porc))]
    (if (nil? plan)
      (do (say "records: the landing wrote none (clean)") true)
      (let [rcs (mapv (fn [[i a]] (run-log! a {:cwd tree} (str w "/records-commit-" i ".log"))) (map-indexed vector (:argvs plan)))
            left (trimmed (porc))]
        (if (and (every? zero? rcs) (= left ""))
          (do (say "records: committed the " (:paths plan) " paths the landing wrote, "
                   (trimmed (or (:out (host/proc-run ["git" "-C" tree "rev-parse" "--short=11" "HEAD"] {:out :capture :err :null})) "")))
              true)
          (do (say "records: commit FAILED (rc " rcs "; " w "/records-commit-*.log)") false))))))

(defn- dev-image!
  "THE MACRO IMAGE beside the installed pair (procedure.md §1 step 1; scripts/vs-wasm-leg macro_image_link, whose key
   it writes): a :redef link of the landing's own stream (<link>/stream) into <link>/dev, shipped as
   valuescript-dev.wasm + .symtab + .key (<pair sha16>-<HEAD:records id16>) in k and into this box's cache dir
   (~/.cache/vs-hosts/dev-image/<key>/byform.*), so neither a later compile nor eve-mint links it again -> true when
   shipped. Refused while the records tree has uncommitted changes: the key names HEAD's records, not the worktree's."
  [tree root w link k stream]
  (let [rid (let [o (or (:out (host/proc-run ["git" "-C" tree "rev-parse" "HEAD:records"] {:out :capture :err :null})) "")]
              (.slice o 0 (min 16 (.-length o))))
        dirty (trimmed (or (:out (host/proc-run ["git" "-C" tree "status" "--porcelain" "--" "records"] {:out :capture :err :null})) ""))
        key (str (.slice (sha-file (str k "/valuescript.wasm")) 0 16) "-" (if (= rid "") "norev" rid))
        d (str link "/dev")]
    (cond (not= dirty "")
          (do (say "dev image: refused — the records tree has uncommitted changes (its key would name HEAD's records); commit them, then --dev-image") false)
          (not= 0 (run-log! [(str root "/vs/toolchain/byform-link") d stream]
                            ;; its tools (toolchain/bake-cut's wat-port and the rest, `vs compile`d by the script) are tools:
                            ;; TOOL-CORE. MEASURED before (s1f, 2026-12-11 8:25 PM ET, the default core): "FATAL the template",
                            ;; wat-port.wasm's native build exited 73
                            {:cwd root :env (merge tool-core {"KERNEL_KEYSTREAM" "1" "BYFORM_LINK_POLICY" "redef" "BYFORM_LINK_PURPOSE" "macro-image"})}
                            (str w "/dev-link.log")))
          (do (say "dev image link FAILED (" w "/dev-link.log)") false)
          :else
          ;; the cache the front reads (vs.main.build/cache-home: XDG_CACHE_HOME, else HOME/.cache). MEASURED before
          ;; (2026-12-10 6:49 PM ET, the collation landing, XDG_CACHE_HOME set): this wrote HOME/.cache alone, which the
          ;; front never reads there, and the write died "cannot write /root/.cache/vs-hosts/dev-image/…/byform.wasm"
          (let [c (str (cache-home) "/vs-hosts/dev-image/" key)]
            (mkdirs! c)
            (doseq [[f t] [["byform.wasm" "valuescript-dev.wasm"] ["byform.symtab" "valuescript-dev.symtab"]]]
              (file/write-file (str k "/" t) (file/read-file (str d "/" f)))
              (file/write-file (str c "/" f) (file/read-file (str d "/" f))))
            (when (exists? (str d "/byform.names")) (file/write-file (str c "/byform.names") (file/read-file (str d "/byform.names"))))
            (file/write-file (str k "/valuescript-dev.key") (str key "\n"))
            (say "dev image " (.slice (sha-file (str k "/valuescript-dev.wasm")) 0 16) " beside the pair, key " key " (cache " c ")")
            ;; THE DEV IMAGE'S NATIVE BUILD IS THE LANDING'S, NOT THE FIRST LAUNCH'S: every session compile runs on the native
            ;; build of valuescript-dev.wasm (vs-embed-native: vs-aot --build <image>, cached by the image's bytes), so the
            ;; landing builds it into this box's cache here. MEASURED before (2026-12-12 12:11-12:47 AM ET, usermanager um1,
            ;; the first launch after dev image aac458ff): the launch spent 2148 s in vs-aot --build of the dev image (26 C
            ;; files, 354 MB of C; four cc1 OOM-killed at 12:23 AM ET, then one at a time) before its first form
            (let [t0 (System/currentTimeMillis)
                  rc (run-log! [(str tree "/src/engine/aot/out/vs-aot") "--build" (str k "/valuescript-dev.wasm")]
                               {:cwd root} (str w "/dev-native.log"))]
              (if (= rc 0)
                (do (say "dev image native build in " (quot (- (System/currentTimeMillis) t0) 1000) " s (" w "/dev-native.log)") true)
                (do (say "dev image native build FAILED, exit " rc " (" w "/dev-native.log)") false)))))))

(defn- run-core!
  "THE READY-MADE CORE beside the installed pair (docs/architecture.md; vs.main.build run-core), what `vs run` starts a
   program's records on: the default core's own stream — an empty program's — linked by the pair as the mesh's module
   whose members ask for later definitions (VS_LINK_CORE), shipped as valuescript-run.wasm + .run (its run list) + .key
   (the dev image's rule: <pair sha16>-<HEAD:records id16>) in k, and built natively into this box's cache, as the dev
   image is, for no launch to build; and THE WHOLE STREAM its own was selected from (vs.main.build full-stream) as
   valuescript-run.stream, its `key` the stream's name; and THE FACTORY'S SCANS (vs.main.compose) as valuescript-run.scans -> true when shipped. Refused while the records tree has uncommitted changes"
  [tree w work k]
  (let [out (fn [a] (trimmed (or (:out (host/proc-run a {:out :capture :err :null})) "")))
        rid (let [o (out ["git" "-C" tree "rev-parse" "HEAD:records"])] (.slice o 0 (min 16 (.-length o))))
        key (str (.slice (sha-file (str k "/valuescript.wasm")) 0 16) "-" (if (= rid "") "norev" rid))
        src (str work "/core.vs") m (str work "/core.wasm") tw (str work "/core.threads.wasm")]
    (file/write-file src "(ns user)\n")
    (cond (not= "" (out ["git" "-C" tree "status" "--porcelain" "--" "records"]))
          (do (say "run core: refused — the records tree has uncommitted changes (its key would name HEAD's records); commit them, then --run-core") false)
          (not (and (= 0 (run-log! [(str tree "/bin/vs") "compile" src "-o" m] {:cwd tree :env {"VS_LINK_MESH" "1" "VS_LINK_CORE" "1" "VS_COMPILE_CACHE" "0"}}
                                   (str w "/run-core.log")))
                    (exists? tw) (exists? (str work "/core.threads.run")) (exists? (str work "/core.threads.stream")) (exists? (str work "/core.threads.scans"))))
          (do (say "run core link FAILED (" w "/run-core.log)") false)
          :else
          (let [to (str k "/valuescript-run")]
            (doseq [[f t] [[tw (str to ".wasm")] [(str tw ".tcb.json") (str to ".wasm.tcb.json")] [(str work "/core.threads.run") (str to ".run")]
                            [(str work "/core.threads.scans") (str to ".scans")]]]
              (file/write-file t (file/read-file f)))
            (file/write-file (str to ".key") (str key "\n"))
            (let [from (trimmed (file/read-file (str work "/core.threads.stream"))) sd (str to ".stream")]
              (when (not= from sd)
                (mp/mkdir! sd)
                (doseq [n ["p.rec" "eve.vsrb" "eve.vsrb.deps" "run" "names" "macros" "namespaces" "files.sha256" "forms" "shapes.vs" "shapes.forms" "index" "places" "mods"]]
                  (file/write-file (str sd "/" n) (file/read-file (str from "/" n))))
                (file/write-file (str sd "/key") (str (.slice from (inc (.lastIndexOf from "/")) (.-length from)) "\n"))))
            (say "run core " (.slice (sha-file (str to ".wasm")) 0 16) " beside the pair, key " key)
            (let [t0 (System/currentTimeMillis)
                  rc (run-log! [(str tree "/src/engine/aot/out/vs-aot") "--build" (str to ".wasm")] {:cwd tree} (str w "/run-core-native.log"))]
              (say "run core native build " (if (= rc 0) "in " "FAILED after ") (quot (- (System/currentTimeMillis) t0) 1000) " s (" w "/run-core-native.log)")
              (= rc 0))))))

(defn- shas! "[[sha256 bytes path under d] …] of every file under the folder d, in path order" [d]
  (let [n (inc (.-length d))
        fs (filterv (fn [p] (not (dir? p))) (sort (rest (file-seq d))))]
    (mapcat (fn [ps]
              (map (fn [l] (let [p (.slice l 66 (.-length l))]
                             [(.slice l 0 64) (trimmed (:out (host/proc-run ["stat" "-L" "-c" "%s" p] {:out :capture :err :null}))) (.slice p n (.-length p))]))
                   (text-lines (:out (host/proc-run (into ["sha256sum"] ps) {:out :capture :err :null})))))
            (partition-all 200 fs))))

(defn- seat-pack!
  "THE PACK'S PARTS OF THE SEAT (src/vs/main/seat.vs), so a user's first launch that names a Java class compiles that class
   and nothing of VS's: they stand in <aot>/prebuilt when the last step says so:
     vs-tools/seat-build-<key>          the builder program, as the front compiles it for such a launch (build.vs vs-tool-src)
     core-modules/<key>/                the core the tools are linked on (build.vs core-variant)
     <module key>/<host>/module.so      the native build of each of the two
     seat/                              seat-build.vs --parts: TeaVM's jars, VS's own Java classes, wasi-sdk's part
   and seat/files.tsv names every one: sha256, bytes, path under prebuilt.
   One call does ONE step, the first whose result <work> does not hold, and names it; a step that was ended goes on from what
   it left in <work>/cache and <work>/parts. The steps:
     launch   a program that names a Java class, launched with a cache of its own: the builder and its core are what it leaves
     parts    seat-build.vs --parts
     place    both, and the two native builds, copied where the pack has them, and files.tsv
   -> true when the step held"
  [tree w work]
  (let [env (fn [k] (let [v (System/getenv k)] (when (and v (not= v "")) v)))
        cache (str work "/cache") stage (str work "/parts") pre (str tree "/src/engine/aot/prebuilt")
        aot (or (env "VS_AOT_CACHE") (str (or (env "XDG_CACHE_HOME") (str (env "HOME") "/.cache")) "/vs/aot"))
        vars {"XDG_CACHE_HOME" cache "VS_AOT_CACHE" aot}
        vs-aot (str tree "/src/engine/aot/out/vs-aot")
        cp! (fn [a b] (host/proc-run ["cp" "-RP" a b] {:out :null :err :capture}))
        named (fn [d has] (filterv (fn [n] (and (contains-text? n has) (contains-text? n ".wasm"))) (or (mp/list-dir d) [])))
        names (fn [m] (str (.slice m 0 (- (.-length m) 5)) ".names"))
        done (fn [step] (str work "/" step ".done"))
        step! (fn [step t0 ok? & said]
                (when ok? (file/write-file (done step) ""))
                (say "seat pack: " step (if ok? " done" " FAILED") " after " (- (System/currentTimeMillis) t0) " ms: " (apply str said))
                ok?)
        ;; a module's native build, where vs-aot looks for the pack's (vs-aot.c, THE OFFICIAL PREBUILT)
        native! (fn [m]
                  (let [so (last-line (or (:out (host/proc-run [vs-aot "--build" m] {:cwd tree :env vars :out :capture :err :capture})) ""))
                        up (fn [p] (.slice p 0 (max 0 (.lastIndexOf p "/")))) host-dir (basename (up so)) key (basename (up (up so)))
                        host (let [i (mp/index-of host-dir "." 0)] (if (< i 0) host-dir (.slice host-dir 0 i)))
                        to (str pre "/" key "/" host "/module.so")]
                    (when (and (= 64 (.-length key)) (exists? so))
                      (when (not= so to) (mkdirs! (up to)) (cp! so to))
                      (str key "/" host "/module.so"))))
        t0 (System/currentTimeMillis)
        tools (named (str cache "/vs-tools") "seat-build-")
        tool (str cache "/vs-tools/" (first tools))]
    (cond
      (not (exists? (done "launch")))
      (let [prog (str work "/seat-pack.vs")
            _ (file/write-file prog "(ns seat-pack (:import [java.util BitSet]))\n(let [b (BitSet.)] (.set b 3) (.set b 5) (println \"seat\" (.cardinality b)))\n")
            rc (run-log! [(str tree "/bin/vs") "run" prog] {:cwd tree :env vars} (str w "/seat-pack.log"))
            made (named (str cache "/vs-tools") "seat-build-")]
        (step! "launch" t0 (and (= rc 0) (contains-text? (or (file/read-file (str w "/seat-pack.log")) "") "seat 2") (= 1 (count made)))
               "exit " rc ", builders " (pr-str made) " (" w "/seat-pack.log)"))

      (not (exists? (done "parts")))
      (let [rc (run-log! [vs-aot "--host" "--inherit-env" "--dir" "/::/" tool tree (str "--parts=" stage)] {:cwd tree :env vars} (str w "/seat-parts.log"))]
        (step! "parts" t0 (= rc 0) "exit " rc " (" w "/seat-parts.log)"))

      :else
      (let [cores (vec (mapcat (fn [k] (map (fn [n] (str k "/" n)) (named (str cache "/vs/core-modules/" k) "core+"))) (or (mp/list-dir (str cache "/vs/core-modules")) [])))
            _ (do (mkdirs! (str pre "/vs-tools")) (cp! tool (str pre "/vs-tools/")) (cp! (names tool) (str pre "/vs-tools/")))
            _ (doseq [c cores]
                (let [d (.slice c 0 (.lastIndexOf c "/")) f (str cache "/vs/core-modules/" c)]
                  (mkdirs! (str pre "/core-modules/" d)) (cp! f (str pre "/core-modules/" c)) (cp! (names f) (str pre "/core-modules/" d "/"))))
            sos (mapv native! (into [(str pre "/vs-tools/" (first tools))] (map (fn [c] (str pre "/core-modules/" c)) cores)))
            _ (delete-tree! (str pre "/seat"))
            put (:exit (cp! stage (str pre "/seat")))]
        (if-not (and (= put 0) (every? some? sos))
          (step! "place" t0 false "copy exit " put ", native builds " (pr-str sos))
          (let [under (fn [d keep?] (map (fn [[s n p]] [s n (str d "/" p)]) (filter (fn [[_ _ p]] (keep? p)) (shas! (str pre "/" d)))))
                rows (vec (concat (under "seat" (fn [_] true)) (under "vs-tools" (fn [p] (contains-text? p "seat-build-")))
                                  (when (seq cores) (under "core-modules" (fn [_] true)))
                                  (mapcat (fn [so] (under (.slice so 0 (.lastIndexOf so "/")) (fn [_] true))) sos)))]
            (file/write-file (str pre "/seat/files.tsv") (apply str (map (fn [[s n p]] (str s "\t" n "\t" p "\n")) rows)))
            (step! "place" t0 true (count rows) " files, builder " (first tools) ", " (count cores) " cores; the pack's parts stand (" pre "/seat/files.tsv)")))))))

(defn- dev-image-child!
  "THE LANDING'S DEV IMAGE, in its own process: `vs build --dev-image <work>` over the committed records (the stream,
   the :redef link, the copies beside the pair and into the cache) -> true on its exit 0. A compiled program frees only
   what an atom's write replaces, so the landing process still holds every file it read since it started, and
   dev-image!'s whole-file copies (byform.wasm and its symtab, each read twice) are more than its slab has left after a
   link and a speed gate. MEASURED before (2026-12-14 10:14 PM ET, the landing of 9a1914f9a95d4dc5 at 51157c1b803):
   dev-link.log ended BYFORM-LINK DONE, and the landing died in the copy, `out of memory: no memory left in the slab,
   building a runtime block`, rc 134, before its re-stamp and its tests. A fresh process holds only its own reads."
  [tree w link]
  (let [rc (run-log! [(str tree "/bin/vs") "build" "--dev-image" link] {:cwd tree} (str w "/dev-image.log"))]
    (say "dev image (its own process, rc " rc "): " (last-line (or (file/read-file (str w "/dev-image.log")) "")))
    (= rc 0)))

(defn- run-core-child! "the landing's ready-made core (run-core!), in its own process as the dev image is" [tree w link]
  (let [rc (run-log! [(str tree "/bin/vs") "build" "--run-core" (str link "/run-core")] {:cwd tree} (str w "/run-core-verb.log"))]
    (say "run core (its own process, rc " rc "): " (last-line (or (file/read-file (str w "/run-core-verb.log")) "")))
    (= rc 0)))

(defn- land-step!
  "THE LANDING'S LAND, in its own process (`vs build --land-step <work> <source-commit> [--jobs N] [--tests <names>]`):
   byform-land! over <work>/link (the nine files, the core, the speed gate, the prime), then the install and after in a
   process of their own (install-tail!) -> the process's exit. A compiled program frees only what an atom's write
   replaces, and sha-file reads a whole file to hash it. MEASURED (2026-12-15 5:15 and 5:28 PM ET, C, landing #16 at
   fff727410fc, pair beae6c991ce1ad03): linked, then both speed probes compiled, then `out of memory: no memory left in
   the slab, building a runtime block`, rc 134, in the landing process, with the kernel leg run (5:15) and without it
   (5:28): the records check's and the link's reads, then the land's copies and hashes of the 24 MB builder, left the
   speed gate's two hashes no slab. Landing #15 (88322128e3d77bbe, 11:59 AM ET) passed the same steps in one process.
   A fresh process holds only its own."
  [tree link jobs tests src]
  (let [w (str tree "/.work/vs-build") root (str tree "/.work/layout") link (normpath tree link)
        host-cmd (let [h (System/getenv "VS_HOST_CMD")] (if (and h (not= h "")) (split-words h) ["vs-aot" "--host" "--inherit-env" "--dir" "/::/"]))]
    (mkdirs! w)
    (let [[lrc lt] (try (byform-land! tree root (first host-cmd) (str link "/link") (str link "/stream") src)
                        (catch Exception e [1 (str "byform-land: " (ex-message e) "\n")]))]
      (file/write-file (str w "/land.log") lt)
      (when (not= lrc 0) (say "byform-land FAILED (" w "/land.log): " (last-line lt)) (System/exit 1))
      (say (apply str (map (fn [l] (str l " ")) (filter (fn [l] (or (contains-text? l "SPEED-GATE") (contains-text? l "BYFORM-LAND DONE"))) (text-lines lt))))))
    ;; THE INSTALL AND AFTER, in their own process (install-tail!): this one holds the land's reads
    (let [r (host/proc-run (into [(str tree "/bin/vs") "build" "--install" link "--jobs" jobs] (if tests ["--tests" tests] []))
                           {:cwd tree :in :null :out :inherit :err :inherit})]
      (System/exit (:exit r)))))

(defn- install-tail!
  "THE LANDING'S INSTALL AND AFTER, in its own process (`vs build --install <work> [--jobs N] [--tests <names>]`): the
   nine landed files of <work>/link/land installed beside the kernel, the callees check, the landing's own records
   committed, the dev image (dev-image-child!), THE RE-STAMP and the named tests -> the process's exit. A compiled
   program frees only what an atom's write replaces, so the landing process still holds every file it read since it
   started. MEASURED (2026-12-15 1:41 AM ET, the collated landing of b4b20c67f23a1b66 at a42ceb841cf with --kernel):
   SPEED-GATE PASS and BYFORM-LAND DONE, then `out of memory: no memory left in the slab, building a runtime block`,
   rc 134, in the copies: the kernel leg's reads had taken what the copies needed. A fresh process holds only its own."
  [tree link jobs tests]
  (let [w (str tree "/.work/vs-build") k (str tree "/src/vs/kernel/wasm") link (normpath tree link)]
    (mkdirs! w)
    (doseq [f ["valuescript.wasm" "valuescript.symtab" "valuescript.names" "valuescript.manifest.json" "valuescript-core.wasm"
               "valuescript-core.symtab" "valuescript-core.names" "valuescript-core.manifest.json" "valuescript-core.modules"]]
      (when (not (> (mp/file-size (str link "/link/land/" f)) 0)) (say "landed " f " missing") (System/exit 1))
      (file/write-file (str k "/" f) (file/read-file (str link "/link/land/" f))))
    (say "INSTALLED builder " (.slice (sha-file (str k "/valuescript.wasm")) 0 16) " core " (.slice (sha-file (str k "/valuescript-core.wasm")) 0 16)
         " kernel " (.slice (sha-file (str k "/kernel.wasm")) 0 16) " runtime " (.slice (sha-file (str k "/runtime.wasm")) 0 16))
    ;; its tool (toolchain/unresolved.vs, compiled by the script's `vs compile`) is a tool: TOOL-CORE (K6). MEASURED before
    ;; (s1f, 2026-12-11 7:39-8:14 PM ET, the default core): the compile ran 35 minutes and failed, "the native engine's
    ;; build exited 73"
    (run-log! ["bash" "scripts/check-unresolved-callees"] {:cwd tree :env tool-core} (str w "/callees.log"))
    (say "callees: " (last-line (file/read-file (str w "/callees.log"))))
    ;; THE LANDING'S OWN RECORDS: committed before the dev image, whose key is HEAD:records (land-commit-records!)
    (when (not (land-commit-records! tree w)) (System/exit 1))
    (when (not (dev-image-child! tree w link)) (System/exit 1))
    (when (not (run-core-child! tree w link)) (System/exit 1))
    ;; THE RE-STAMP: the installed pair becomes the tree's builder of record (restamp!); its records go in the landing commit
    (when (not (restamp! tree w jobs)) (System/exit 1))
    ;; THE DEV IMAGE OF THE RE-STAMPED RECORDS: the re-stamp rewrote the records the first image's key (HEAD:records)
    ;; names, so they are committed and the image linked again over them; the first stays only as the re-stamp's own
    ;; session image. MEASURED before (2026-12-20 5:45-6:01 AM ET, the landing of 8881f3d3ecef8c1a): the dev image it
    ;; shipped (key 8881f3d3ecef8c1a-ca515f45c111b9b3) named the records before the re-stamp (1bb4e5bf7bd, 58f5b3c5bed),
    ;; so the session image was absent and usermanager's first launch linked one (16 min) before its compile
    (when (not= "" (trimmed (or (:out (host/proc-run ["git" "-C" tree "status" "--porcelain" "--" "records"] {:out :capture :err :null})) "")))
      (when (not (land-commit-records! tree w)) (System/exit 1))
      (when (not (dev-image-child! tree w link)) (System/exit 1))
      (when (not (run-core-child! tree w link)) (System/exit 1)))
    (when (nil? tests) (System/exit 0))
    (run-log! (into [(str tree "/bin/vs") "test" "--jobs" jobs] (split-words tests))
              {:cwd tree :env {"VS_TEST_JOBS" jobs}} (str w "/tests.log"))
    (say "named tests (--jobs " jobs "): " (or (last (filter (fn [l] (mp/starts-with? l "VS-TEST:")) (text-lines (file/read-file (str w "/tests.log"))))) ""))
    (System/exit 0)))

(defn build
  "toolchain/vs-build's run: [--plan] [--jobs N] [--link <work>] [--land <work> <source-commit>] [--kernel]
   [--tests <names>] [--dev-image <work>] [--run-core <work>] [--seat-pack <work>] over the tree. --dev-image alone links only the macro
   image of the installed pair over the committed records (a landing links it itself, after the install), and --run-core
   the ready-made core `vs run` starts records on"
  [tree args]
  (let [[plan? jobs link land src kernel tests dev core]
        (loop [a args plan? false jobs nil link nil land false src nil kernel false tests nil dev nil core nil]
          (if (empty? a)
            [plan? jobs link land src kernel tests dev core]
            (let [x (first a)]
              (cond (= x "--plan") (recur (rest a) true jobs link land src kernel tests dev core)
                    (= x "--jobs") (recur (drop 2 a) plan? (second a) link land src kernel tests dev core)
                    (= x "--link") (recur (drop 2 a) plan? jobs (second a) land src kernel tests dev core)
                    (= x "--land") (recur (drop 3 a) plan? jobs (second a) true (nth (vec a) 2) kernel tests dev core)
                    (= x "--kernel") (recur (rest a) plan? jobs link land src true tests dev core)
                    (= x "--tests") (recur (drop 2 a) plan? jobs link land src kernel (second a) dev core)
                    (= x "--dev-image") (recur (drop 2 a) plan? jobs link land src kernel tests (second a) core)
                    (= x "--run-core") (recur (drop 2 a) plan? jobs link land src kernel tests dev (second a))
                    (= x "--seat-pack")
                    (let [w (str tree "/.work/vs-build") d (normpath tree (second a))]
                      (mkdirs! w) (mkdirs! d)
                      (System/exit (if (seat-pack! tree w d) 0 1)))
                    :else (fail (str "vs-build: unknown argument " x))))))
        _ (when core
            (let [w (str tree "/.work/vs-build") d (normpath tree core)]
              (mkdirs! w) (mkdirs! d)
              (System/exit (if (run-core! tree w d (str tree "/src/vs/kernel/wasm")) 0 1))))
        _ (when (and dev (nil? link))
            (let [w (str tree "/.work/vs-build") root (str tree "/.work/layout") dl (normpath tree dev)]
              (mkdirs! w) (mkdirs! root) (mkdirs! dl)
              (host/proc-run ["ln" "-sfn" "../.." (str root "/vs")])
              (when (not (try (do (file/write-file (str w "/linkstream.log")
                                                   (with-out-str (records/linkstream tree (str tree "/records") (str dl "/stream-dev") (str dl "/stream-dev"))))
                                  true)
                              (catch Exception e (file/write-file (str w "/linkstream.log") (str (ex-message e) "\n")) false)))
                (say "linkstream FAILED (" w "/linkstream.log)") (System/exit 1))
              (System/exit (if (dev-image! tree root w dl (str tree "/src/vs/kernel/wasm") (str dl "/stream-dev")) 0 1))))
        ;; getconf, not nproc: macOS has no nproc, and a missing program is a thrown host error, not an empty :out
        ;; (engine-prebuilt run 46799489589, darwin-aarch64: `vs build --plan` -> "proc: nproc: No such file or directory")
        jobs (or jobs (trimmed (or (try (:out (host/proc-run ["getconf" "_NPROCESSORS_ONLN"] {:out :capture})) (catch Exception _ nil)) "4")))
        w (str tree "/.work/vs-build") root (str tree "/.work/layout")
        _ (mkdirs! w) _ (mkdirs! root)
        _ (host/proc-run ["ln" "-sfn" "../.." (str root "/vs")])
        chk0 (with-out-str (records/check tree (str tree "/records") nil))
        rows (plan tree chk0 false)
        _ (file/write-file (str w "/plan") (apply str (map (fn [[k s n]] (str k " " s " " n "\n")) rows)))
        ;; THE RESTAMP (session-start's --restamp): the records the check reads stale for their minter alone, which the
        ;; harvest would otherwise install unchanged from its bundle
        _ (file/write-file (str w "/restamp") (let [rn (restamp-names chk0)] (apply str (map (fn [i] (str (mp/buf-get rn i) "\n")) (range (mp/buf-n rn))))))]
    (say "stale set: " (reduce + 0 (map (fn [r] (nth r 2)) rows)) " records in " (count rows) " files")
    (doseq [[k s n] rows] (println (str "  " k " " s " " n)))
    (when (some (fn [r] (= (first r) "other")) rows) (fail "vs-build: a stale record of no known family (above): re-mint it by hand"))
    (when (and (not plan?) (some (fn [r] (= (first r) "cohost")) rows))
      (fail "vs-build: stale cohost records (above): re-mint the family first — bin/vs build eve-mint <tree> toolchain/cohost-closure.txt records <work>"))
    (when plan? (System/exit 0))
    (let [minter (sha-file (str tree "/src/vs/kernel/wasm/valuescript.wasm"))
          of (fn [kind] (vec (keep (fn [[k s _]] (when (= k kind) s)) rows)))
          host-cmd (let [h (System/getenv "VS_HOST_CMD")] (if (and h (not= h "")) (split-words h) ["vs-aot" "--host" "--inherit-env" "--dir" "/::/"]))
          ss (let [s (System/getenv "VS_SESSION_START_WASM")] (if (and s (not= s "")) s (str w "/session-start.wasm")))
          _ (say "kernel ports and corpus harvest side by side (jobs " jobs ")")
          hv (harvest-argv tree root w (of "corpus") host-cmd ss)
          ;; the session-start tool, compiled into the build's work dir when no other is named and kept while its key
          ;; stands (tool-key: the builder, its entry, src/vs/toolchain). MEASURED 2026-12-07: it was compiled once and
          ;; reused whatever its sources said (as ke.wasm was too, until kernel-tool-key), so a fix of the record writer in
          ;; src/vs/toolchain/records.vs never reached a box that had built before — the harvest kept the old writer
          own-ss? (= ss (str w "/session-start.wasm"))
          ss-key (when (and hv own-ss?) (tool-key tree "toolchain/session-start.vs" minter))
          ss-held (when (and ss-key (exists? (str ss ".key"))) (try (file/read-file (str ss ".key")) (catch Exception e nil)))
          _ (when (and hv (or (not (> (mp/file-size ss) 0)) (and own-ss? (not= ss-key ss-held))))
              (when (not= 0 (run-log! [(str tree "/bin/vs") "compile" "toolchain/session-start.vs" "-o" ss] {:cwd tree :env tool-core} (str w "/ss.log")))
                (fail (str "vs-build: session-start did not compile (" w "/ss.log)")))
              (when own-ss? (file/write-file (str ss ".key") ss-key)))
          hid (when hv (host/proc-spawn hv {:cwd root :in :null :out :file :out-file (str w "/harvest.log") :err :file :err-file (str w "/harvest.err")}))
          [rk kout unchecked] (kernel-leg tree w (of "kernel") jobs minter (first host-cmd))
          [rc cout] (if (nil? hid)
                      [0 ""]
                      (let [r (host/proc-wait hid)
                            ;; THE SPLIT HARVEST (session-start --split): the harvest stops at its rows, then its write and
                            ;; its close (stamps, check, the HARVEST line) each run as a fresh process of the same tool, in
                            ;; turn, each only after the one before it ended 0: one process over every phase ran out of the
                            ;; slab (MEASURED 2026-12-14, session-start.vs THE SPLIT HARVEST)
                            part! (fn [mode] (host/proc-run (into host-cmd [ss "--root" root "--work" (str w "/harvest") mode])
                                                            {:cwd root :in :null :out :file :out-file (str w "/harvest-" mode ".log")
                                                             :err :file :err-file (str w "/harvest-" mode ".err")}))
                            logs (fn [stem] (str (file/read-file (str w "/" stem ".log")) (try (file/read-file (str w "/" stem ".err")) (catch Exception e ""))))
                            log0 (logs "harvest")
                            wr (when (and (= (:exit r) 0) (contains-text? log0 "HARVEST-ROWS: ")) (part! "write"))
                            cl (when (and wr (= (:exit wr) 0)) (part! "close"))
                            log (str log0 (if wr (logs "harvest-write") "") (if cl (logs "harvest-close") ""))
                            hl (last (filter (fn [l] (mp/starts-with? l "HARVEST:")) (text-lines log)))
                            ok (and hl (or (contains-text? hl "stale 0")
                                           (let [i (mp/index-of hl " doubled 0" 0)] (and (>= i 0) (contains-text? (.slice hl 0 i) "stale ")))))]
                        (file/write-file (str w "/harvest.log") log)
                        [(if ok 0 1) (str (if hl (str hl "\n") "") (if ok "" (str "vs-build: harvest (" w "/harvest.log)\n")))]))]
      (print kout) (print cout) (flush)
      (when (or (not= rk 0) (not= rc 0)) (say "FAILED (kernel rc " rk " · corpus rc " rc ")") (System/exit 1))
      ;; a landing is checked: a kernel port whose census bodies wabt did not check is never landed
      (when (and land (seq unchecked))
        (say "REFUSED --land: kernel parity NOT RUN for " (apply str (interpose " " unchecked)) " (no wat2wasm on this box)") (System/exit 1))
      (let [chk (with-out-str (records/check tree (str tree "/records") nil))
            _ (file/write-file (str w "/check.log") chk)
            cl (or (first (filter (fn [l] (mp/starts-with? l "RECORDS-CHECK:")) (text-lines chk))) "")]
        (say (.slice cl 0 (min 80 (.-length cl))))
        (when (not (contains-text? chk "stale 0 · doubled 0"))
          (when (seq (of "eve")) (say "the eve family is stale (" (count (of "eve")) " files): toolchain/eve-mint toolchain/eve-closure.txt records, on the dev image"))
          (System/exit 1)))
      (when (nil? link) (System/exit 0))
      (let [k (str tree "/src/vs/kernel/wasm")]
        (when kernel
          ;; kernel-rebuild (wasmtime + wabt) builds the kernel where those are on the PATH, the WAT-free leg beside it as
          ;; a check (KERNEL-PARITY, never a stop). Its census is the dev image's session over THIS tree's encoder
          ;; (session-census!): the served vs.wasm.encode refused 23 kernel defns and trapped on rb_assoc, MEASURED
          ;; 2026-12-08. Without wasmtime and wabt the WAT-free leg is the kernel, and its refusal stops the build, named.
          (let [kw (str tree "/.work/vs-build-kw/kernel.wasm")
                wabt (and (wat2wasm?) (try (= 0 (:exit (host/proc-run ["wasmtime" "--version"] {:in :null :out :capture :err :capture}))) (catch Exception _ false)))
                _ (when wabt
                    (delete-tree! (str w "/krb")) (mkdirs! (str w "/krb"))
                    (when (not (and (= 0 (run-log! ["bash" "scripts/kernel-rebuild" (str w "/kernel.wat") "160"]
                                                   {:cwd tree :env {"KERNEL_KEYSTREAM" "1" "KERNEL_REBUILD_DIR" (str w "/krb")}} (str w "/kernel-rebuild.log")))
                                    (= 0 (:exit (host/proc-run ["wat2wasm" "--enable-threads" "--enable-exceptions" "--enable-multi-memory" (str w "/kernel.wat") "-o" (str w "/kernel.wasm")] {:cwd tree})))))
                      (say "kernel-rebuild FAILED (" w "/kernel-rebuild.log)") (System/exit 1))
                    (let [x (host/proc-run ["wasm-objdump" "-x" "-j" "Export" (str w "/kernel.wasm")] {:cwd tree :out :capture :err :null})]
                      (file/write-file (str w "/kernel.exports") (or (:out x) ""))
                      (when (not (contains-text? (or (:out x) "") "\"ks_lowered\"")) (say "census: the rebuilt kernel.wasm is not K1 — refused") (System/exit 1))))
                ;; the WAT-free leg always: beside kernel-rebuild it is KERNEL-PARITY's other side
                [krc kt] (kernel-wasm-leg tree w (first host-cmd) jobs)]
            (file/write-file (str w "/kernel-leg.log") kt)
            (print kt) (flush)
            (cond
              (and wabt (not= krc 0))
              (say "KERNEL-PARITY NOT RUN: the WAT-free leg did not build (" w "/kernel-leg.log): " (last-line kt))
              wabt
              (if (= (sha-file kw) (sha-file (str w "/kernel.wasm")))
                (say "KERNEL-PARITY: the WAT-free kernel and kernel-rebuild + wabt's are the same bytes")
                (say "KERNEL-PARITY: DIFFERS — " kw " " (mp/file-size kw) " B · " w "/kernel.wasm " (mp/file-size (str w "/kernel.wasm")) " B (kernel-rebuild's is the kernel)"))
              (not= krc 0)
              (do (say "kernel leg FAILED (" w "/kernel-leg.log): " (last-line kt)) (System/exit 1))
              :else
              (do (say "kernel leg: KERNEL-PARITY NOT RUN — no wasmtime and wat2wasm on this box's PATH (toolchain/pins.tsv): the WAT-free kernel is unchecked")
                  (when land (say "REFUSED --land: the kernel's parity with kernel-rebuild + wabt NOT RUN") (System/exit 1))))
            (file/write-file (str k "/kernel.wasm") (file/read-file (if wabt (str w "/kernel.wasm") kw))))
          (if (and (wat2wasm?) (try (= 0 (:exit (host/proc-run ["wasmtime" "--version"] {:in :null :out :capture :err :capture}))) (catch Exception _ false)))
            (do
              ;; the runtime leg's driver (scripts/kernel-module-build: `vs compile driver.vs`) is a tool, so TOOL-CORE.
              ;; MEASURED before (s1, 2026-12-11 5:42-5:58 PM ET, the default core): driver.wasm 27.4 MB, its native build
              ;; held one cc1 at 8.4 GB RSS (box MemAvailable about 600 MB) and the leg failed "FAILED compiling the driver"
              (when (not= 0 (run-log! ["bash" "scripts/kernel-module-build" "runtime"] {:cwd tree :env (merge tool-core {"KERNEL_KEYSTREAM" "1"})} (str w "/runtime-leg.log")))
                (say "runtime leg FAILED (" w "/runtime-leg.log)") (System/exit 1))
              (let [x (host/proc-run ["wasm-objdump" "-x" "-j" "Export" (str k "/runtime.wasm")] {:cwd tree :out :capture :err :null})]
                (file/write-file (str w "/runtime.exports") (or (:out x) ""))
                (when (not (contains-text? (or (:out x) "") "\"ks_lowered\"")) (say "census: runtime.wasm is not K1 — refused") (System/exit 1))))
            ;; no WAT-free runtime leg yet: the installed runtime.wasm is kept, and must already be K1
            (do (say "runtime leg NOT RUN (no wasmtime and wat2wasm): the installed runtime.wasm kept")
                (when (not (contains-text? (file/read-file (str k "/runtime.wasm")) "ks_lowered")) (say "census: runtime.wasm is not K1 — refused") (System/exit 1))))
          (say "kernel K1 " (subs (sha-file (str k "/kernel.wasm")) 0 16) " " (mp/file-size (str k "/kernel.wasm")) " B · runtime K1 "
               (subs (sha-file (str k "/runtime.wasm")) 0 16) " (census ks_lowered: both)"))
        (let [link (normpath tree link)]
          (mkdirs! link)
          ;; the pair's stream is the corpus alone; THE SESSION's dev image links the cohost family too (records.vs, K6)
          (when (not (try (let [t (with-out-str (records/linkstream-pair tree (str tree "/records") (str link "/stream") (str link "/stream")))]
                            (file/write-file (str w "/linkstream.log") t) true)
                          (catch Exception e (file/write-file (str w "/linkstream.log") (str (ex-message e) "\n")) false)))
            (say "linkstream FAILED (" w "/linkstream.log)") (System/exit 1))
          (mkdirs! (str link "/link"))
          (let [[lrc lt] (try (byform-link! tree root (first host-cmd) (str link "/link") (str link "/stream"))
                              (catch Exception e [1 (str "byform-link: " (ex-message e) "\n")]))]
            (file/write-file (str w "/link.log") lt)
            (when (not= lrc 0) (say "byform-link FAILED (" w "/link.log): " (last-line lt)) (System/exit 1)))
          (say "linked " link "/link/byform.wasm " (subs (sha-file (str link "/link/byform.wasm")) 0 16))
          (when (not land) (System/exit 0))
          ;; THE LAND, THE SPEED GATE AND THE INSTALL, in their own processes (land-step!, install-tail!): this process
          ;; holds every file it read since it started — the records check, the link — and the land's own whole-file
          ;; reads of the builder found no slab left (land-step!'s MEASURED)
          (let [r (host/proc-run (into [(str tree "/bin/vs") "build" "--land-step" link src "--jobs" jobs] (if tests ["--tests" tests] []))
                                 {:cwd tree :in :null :out :inherit :err :inherit})]
            (System/exit (:exit r))))))))

;; ── the eve family's mint (toolchain/eve-mint) ───────────────────────────────────────────────────────────────────

(defn- eprint [& xs] (binding [*out* *err*] (println (apply str xs))))

(defn- clock24
  "date +%T under TZ=America/New_York: HH:MM:SS"
  [ms]
  (let [c (et-clock ms) h (parse-long (.slice c 0 2)) pm (= (.slice c 9 11) "PM")
        h24 (cond (and pm (< h 12)) (+ h 12) (and (not pm) (= h 12)) 0 :else h)]
    (str (two h24) (.slice c 2 8))))

(defn- count-tag [t tag] (count (filter (fn [l] (mp/starts-with? l tag)) (text-lines t))))

(defn mint-dialect
  "a list source's read dialect (vs.main.compose/read-dialect): \"vs\" under cohost's vendored roots, else \"clj\""
  [src]
  (if (or (mp/starts-with? src "vendor/cohost/") (mp/starts-with? src "vendor/cohost-core/")) "vs" "clj"))

(defn mint-dialect-req!
  "when source src's dialect d is not d0 (the one in force), its directive written as <ses>/<pre>_dialect_<base> and
   sent as one `load` request (id+1), never entered in the write's map -> the last id used"
  [ses pre src d d0 id req]
  (if (= d d0)
    id
    (let [dn (str pre "_dialect_" (basename src))]
      (file/write-file (str ses "/" dn) (str "#vs/dialect \"" d "\"\n"))
      (req "load" (inc id) dn)
      (inc id))))

(defn eve-requests!
  "eve-mint's request stream: ONE SOURCE FORM A REQUEST (records.py split_forms), each form written into ses as
   e<i>_f<j>_<base>, `load <id> <len>\\n<name>` per form in the list's order, then `emit` and `dump` -> [the stream, the
   write's <id>=<source>:<file> map, the number of sources, the dump's id]"
  [tree srcs ses]
  (let [out (mp/buf) req (fn [op id p] (mp/buf-add! out (str op " " id " " (.-length p) "\n" p)))
        ;; THE READ'S DIALECT (vs.main.compose/read-dialect): a source under a host root — cohost's vendored roots,
        ;; portable sources written for many hosts — reads its :vs branches and :default, never :clj. The reader's
        ;; dialect is the session's (rc-dialect, set by `#vs/dialect`, kept across requests), so a source whose dialect
        ;; differs from the one in force is preceded by ONE request holding the directive alone — no form of the source,
        ;; and no entry of the write's map, so no record is written for it and every form's request stays its exact
        ;; text (the writer's span is the sha of the request's bytes). MEASURED before (2026-12-04 12:35 PM ET, the
        ;; cohost family's mint): cohost.io read its :clj arms — E rows `clojure.lang.RT/baseLoader`, `Unable to resolve
        ;; symbol: frame-bindings`, REFUSED
        [i id m _] (reduce (fn [[i id m d0] src]
                           (let [i (inc i) t (file/read-file (str tree "/" src)) [ss es] (mp/split-forms t)
                                 pre (str "e" (let [s (str i)] (str (apply str (repeat (- 3 (.-length s)) "0")) s)))
                                 d (mint-dialect src)
                                 id (mint-dialect-req! ses pre src d d0 id req)]
                             (loop [j 0 id id m m]
                               (if (< j (mp/buf-n ss))
                                 (let [js (str j) nm (str pre "_f" (apply str (repeat (- 4 (count js)) "0")) js "_" (basename src))
                                       id (inc id)]
                                   (file/write-file (str ses "/" nm) (.slice t (mp/buf-get ss j) (mp/buf-get es j)))
                                   (req "load" id nm)
                                   (recur (inc j) id (conj m (str id "=" src ":" nm))))
                                 [i id m d]))))
                         [0 0 [] "clj"] srcs)]
    (req "emit" (inc id) "")
    (req "dump" (+ id 2) "")
    [(mp/buf-str out) m i (+ id 2)]))

(def ^:private eve-snap
  "the records tree as an eve mint found it, before it removed the family (records/snapshot): carry-family-provenance!'s
   old records"
  (atom {}))

(defn- carry-family-provenance!
  "the family's records were removed before the write, so the write saw no old record and named every record its own
   (a fresh-root record): each record at <out>/<rel> that had one before gets that record's provenance back — output the
   old record's byte for byte keeps the old minter with this builder as a cutoff (records/carry-provenance!, the early
   cutoff), output changed while its span and every stamped dependency stayed the same is marked diverged
   (records/mark-divergence!). MEASURED before (2026-12-03 12:05 AM ET, eve-mint-par over toolchain/eve-closure.txt on
   the pair ff7d2555465f66ff, the tree's builder of record 4e1d888718e303f1): all 7,819 family records were written as
   ff7d2555's own, which made it the plurality minter, so the check took it as the builder of record and read 7,384
   corpus records `unverified` (stale 7384, exit 1)"
  [out snap rels minter tag]
  (let [[names kept] (reduce (fn [[names kept] rel]
                               (let [d (str out "/" rel) rp (str d "/record")]
                                 (if (exists? rp)
                                   (let [nm (:name (records/read-record (file/read-file rp))) old (first (get snap nm))]
                                     (if (some? old)
                                       (do (records/carry-provenance! d old)
                                           [(conj names nm) (if (< (mp/index-of (file/read-file rp) (str "\nminter " minter) 0) 0) (inc kept) kept)])
                                       [names kept]))
                                   [names kept])))
                             [[] 0] rels)
        marked (records/mark-divergence! out snap names minter)]
    (println (str tag ": provenance carried over the removal: " (count names) " records had one before · " kept
                  " reproduced byte for byte (old minter, cutoff= this builder) · diverged " (count marked)))
    (doseq [n (take 20 marked)] (println (str tag " DIVERGED " n ": span and dependencies unchanged, output changed — the emitters differ")))))

(defn eve-mint
  "toolchain/eve-mint <list> <out-root> [<work>]: eve's closure minted through THE SESSION on the macro image
   (vs-embed-native --exec-load abi … session lazy macros library certs; VS_EMBED another embedder; `certs`: the records written
   here carry every definition's certificate, U7 §3 step 6), one form a request, the family's records replaced in
   out-root, then write --forms, stamps, check (in process) -> exits with the check's code"
  [tree list out w]
  (let [srcs (vec (remove (fn [l] (= l "")) (text-lines (file/read-file list))))
        w (or w (str "/tmp/eve-mint." (System/currentTimeMillis)))
        pair (str tree "/src/vs/kernel/wasm/valuescript.wasm")
        minter0 (sha-file pair)
        r16 (let [g (host/proc-run ["git" "-C" tree "rev-parse" "HEAD:records"] {:out :capture :err :capture})
                  o (or (:out g) "")]
              (when (seq (:err g)) (binding [*out* *err*] (print (:err g)) (flush)))   ;; git's complaint, where bash lets it through
              (.slice o 0 (min 16 (.-length o))))
        home (or (System/getenv "HOME") "")
        ;; THE IMAGE, as the native front's session-image picks it (vs.main.build/session-image): VS_CLI_SESSION_IMAGE,
        ;; else the dev image landed beside the pair when its key names this pair and records tree, else this box's
        key16 (str (.slice minter0 0 16) "-" r16)
        landed (str tree "/src/vs/kernel/wasm/valuescript-dev.wasm")
        landed? (and (exists? landed) (exists? (str tree "/src/vs/kernel/wasm/valuescript-dev.key"))
                     (= (first (text-lines (file/read-file (str tree "/src/vs/kernel/wasm/valuescript-dev.key")))) key16))
        img (let [v (System/getenv "VS_CLI_SESSION_IMAGE")]
              (cond (and v (not= v "")) v
                    landed? landed
                    :else (str (cache-home) "/vs-hosts/dev-image/" key16 "/byform.wasm")))
        _ (when (not (exists? img))
            (eprint "eve-mint: no macro image at " img " (run any `vs run` of a macro-defining file once, or set VS_CLI_SESSION_IMAGE)")
            (System/exit 2))
        id16 (if (= img landed) (.slice minter0 0 16) (let [d (.slice img 0 (last-byte-of img "/")) b (basename d)] (.slice b 0 (min 16 (.-length b)))))
        minter (if (= id16 (.slice minter0 0 16))
                 minter0
                 (let [e (or (System/getenv "EVE_MINT_MINTER") "")]
                   (when (not (and (>= (.-length e) 16) (= (.slice e 0 16) id16) (= (.-length e) 64)))
                     (eprint "eve-mint: the image " img " is pair " id16 "'s, not the shipped pair's: set EVE_MINT_MINTER to its full sha256")
                     (System/exit 2))
                   e))
        ;; THE EMBEDDER: VS_EMBED, else the native one beside the native launcher (vs.main.build/embedder) — the
        ;; same argv as vs-embed's; only the C embedder (wasmtime) takes a --cwasm
        embed (let [e (System/getenv "VS_EMBED")] (if (and e (not= e "")) e (str tree "/src/engine/aot/out/vs-embed-native")))
        cw (str home "/.cache/vs-hosts/vs-embed/" (.slice (sha-file img) 0 16) ".cwasm")
        cwa (if (and (= embed (str tree "/src/term/hosts/c/vs-embed")) (exists? cw)) ["--cwasm" cw] [])
        ses (str w "/r0")
        _ (mkdirs! ses)
        [reqs m nsrc dump] (eve-requests! tree srcs ses)
        ;; THE RESUME (EVE_MINT_RESUME=1): a session whose rows already answer this list's dump (`D <dump> `) and whose
        ;; p.rec stands is not run again — the family's removal and the write run over its dump. MEASURED before (landing
        ;; lane, 2026-11-27): the session ended (rc 0 · 6,801 s · E 0, its dump written) and the harness's 2-hour job
        ;; limit stopped the write after the family's removal, leaving out-root without its 7,691 eve records; a rerun
        ;; repaid the whole session. The removal is idempotent, so a resumed write lands on the tree a full run would.
        resume? (and (= (System/getenv "EVE_MINT_RESUME") "1")
                     (exists? (str w "/rows")) (> (mp/file-size (str ses "/p.rec")) 0)
                     (> (count-tag (file/read-file (str w "/rows")) (str "D " dump " ")) 0)
                     (exists? (str w "/reqs")) (= (file/read-file (str w "/reqs")) reqs))
        _ (when (not resume?) (file/write-file (str w "/reqs") reqs) (file/write-file (str w "/rows") ""))
        _ (eprint "eve-mint: " nsrc " sources, " dump " requests · image " img " · work " w
                  (if resume? " · RESUMED: the session's dump stands, the write runs over it" "")
                  " · start " (clock24 (System/currentTimeMillis)) " ET")
        t0 (System/currentTimeMillis)
        r (if resume?
            {:exit 0}
            (host/proc-run (-> [embed "--exec-load" "abi"] (into cwa)
                               (into ["--dir" (str ses "::/") img "session" "lazy" "macros" "library" "certs" "e000.vs"]))
                           {:in :text :in-text reqs :out :file :out-file (str w "/rows") :err :file :err-file (str w "/err")}))
        rows (file/read-file (str w "/rows"))]
    (eprint "eve-mint: session rc " (:exit r) " · " (quot (- (System/currentTimeMillis) t0) 1000) " s · V " (count-tag rows "V ") " · E " (count-tag rows "E "))
    (when (> (count-tag rows "E ") 0)
      (doseq [l (take 20 (filter (fn [l] (mp/starts-with? l "E ")) (text-lines rows)))] (eprint l))
      (eprint "eve-mint: REFUSED (E rows)") (System/exit 1))
    (when (not (and (> (count-tag rows (str "D " dump " ")) 0) (> (mp/file-size (str ses "/p.rec")) 0)))
      (eprint "eve-mint: the dump did not answer (no D " dump " / p.rec)") (System/exit 1))
    ;; THE FAMILY IS REPLACED, NOT OVERLAID: every record of a list source leaves out-root before the write
    ;; THE EVIDENCE IS CARRIED ACROSS THE REMOVAL: each removed record's text is kept, and a definition the write puts
    ;; back with the same digest keeps its old minter and adds this builder as a cutoff (records/carry-provenance!, the
    ;; parallel mint's merge step). MEASURED before (2026-12-04, closure files 1-92 on builder cdf9c759): every record
    ;; came back byte-equal under `minter cdf9c759…` alone, and the check read all 3,904 of them STALE (unverified:
    ;; no record of the source showed the new builder reproducing the builder of record's output).
    (let [[names sources dirs] (record-sources out) srcset (set srcs)
          [gone olds] (loop [k 0 gone 0 olds []]
                        (if (< k (mp/buf-n names))
                          (if (contains? srcset (mp/buf-get sources k))
                            (let [d (mp/buf-get dirs k) rp (str d "/record")
                                  old (when (exists? rp) (file/read-file rp))]
                              (delete-tree! d)
                              (recur (inc k) (inc gone) (if (some? old) (conj olds [d old]) olds)))
                            (recur (inc k) gone olds))
                          [gone olds]))]
      (eprint "eve-mint: " gone " records of the list's sources removed from " out " before the write")
      (let [v (System/getenv "RECORDS_VANAMES")
            args (conj m "--forms" (str "--minter=" minter))]
        ;; the write's own arguments beside the dump (<work>/write-args, one a line), so another writer can be run over
        ;; the same session and its tree compared with this one's (the writers' comparison proof)
        (file/write-file (str w "/write-args") (apply str (map (fn [a] (str a "\n")) args)))
        (records/write tree ses (str w "/rows") out args (when (and v (not= v "")) v)))
      (let [kept (reduce (fn [n [d old]] (if (exists? (str d "/record")) (do (records/carry-provenance! d old) (inc n)) n)) 0 olds)]
        (eprint "eve-mint: provenance carried over " kept " re-written records")))
    (records/stamps tree out)
    (System/exit (records/check tree out nil))))

(defn run-sessions-with!
  "each spec {:argv :in :out :err} a process — stdin the file :in, stdout and stderr the files :out and :err — `jobs` at
   a time in the specs' order (vs.host proc); (done spec rc wall) as each ends"
  [jobs specs done]
  (let [n (count specs)]
    (loop [nx 0 running {}]
      (cond
        (and (< nx n) (< (count running) jobs))
        (let [spec (nth specs nx)
              id (host/proc-spawn (:argv spec) {:in :text :in-text (file/read-file (:in spec)) :out :file :out-file (:out spec) :err :file :err-file (:err spec)})]
          (recur (inc nx) (assoc running id [spec (now-s)])))
        (seq running)
        (let [r (host/proc-wait nil) [spec t0] (get running (:id r))]
          (done spec (:exit r) (secs t0))
          (recur nx (dissoc running (:id r))))
        :else nil))))

;; ── the eve family by parallel sessions (toolchain/eve-mint-par) ─────────────────────────────────────────────────

(defn- word-byte?
  "eve-mint-par's B, [\\w\\-*+!?<>=$]: a byte Python's \\w takes (alnum or _) or one of - * + ! ? < > = $"
  [c]
  (or (mp/alnum? c) (= c 95) (= c 45) (= c 42) (= c 43) (= c 33) (= c 63) (= c 60) (= c 62) (= c 61) (= c 36)))

(defn ns-form-text
  "eve-mint-par ns_form: the text of the first `(ns ` form, brackets matched outside strings and comments ('' when none)"
  [t]
  (let [i (mp/index-of t "(ns " 0) n (.-length t)]
    (if (< i 0)
      ""
      (loop [j i d 0 instr false]
        (if (>= j n)
          (.slice t i)
          (let [c (.charCodeAt t j)]
            (cond
              instr (cond (= c 92) (recur (+ j 2) d true) (= c 34) (recur (inc j) d false) :else (recur (inc j) d true))
              (= c 34) (recur (inc j) d true)
              (= c 59) (let [k (mp/index-of t "\n" j)] (if (< k 0) (.slice t i) (recur k d false)))
              (or (= c 40) (= c 91) (= c 123)) (recur (inc j) (inc d) false)
              (or (= c 41) (= c 93) (= c 125)) (if (= (dec d) 0) (.slice t i (inc j)) (recur (inc j) (dec d) false))
              :else (recur (inc j) d false))))))))

(defn- ns-name-of
  "re.search(r'\\(ns\\s+([^\\s()\\[\\]{}]+)', t): the first namespace name after `(ns` and whitespace, or nil"
  [t]
  (let [n (.-length t)
        stop? (fn [c] (or (mp/space? c) (= c 40) (= c 41) (= c 91) (= c 93) (= c 123) (= c 125)))]
    (loop [from 0]
      (let [i (mp/index-of t "(ns" from)]
        (if (< i 0)
          nil
          (let [a (loop [k (+ i 3)] (if (and (< k n) (mp/space? (.charCodeAt t k))) (recur (inc k)) k))
                e (loop [k a] (if (and (< k n) (not (stop? (.charCodeAt t k)))) (recur (inc k)) k))]
            (if (and (> a (+ i 3)) (> e a)) (.slice t a e) (recur (inc i)))))))))

(defn- names-ns?
  "an occurrence of name x in t not preceded by a B byte or `.`, and followed by `/` (slash?) or by no B byte"
  [t x slash?]
  (let [n (.-length t) m (.-length x)]
    (loop [from 0]
      (let [i (mp/index-of t x from)]
        (cond (< i 0) false
              (and (or (= i 0) (let [c (.charCodeAt t (dec i))] (not (or (word-byte? c) (= c 46)))))
                   (if slash?
                     (and (< (+ i m) n) (= (.charCodeAt t (+ i m)) 47))
                     (or (>= (+ i m) n) (not (word-byte? (.charCodeAt t (+ i m)))))))
              true
              :else (recur (inc i)))))))

(defn- reqs-files
  "a serial eve-mint work dir's reqs: request id -> its list file's index (from the e<i>_f<j>_ name)"
  [wdir]
  (let [d (file/read-file (str wdir "/reqs")) n (.-length d)]
    (loop [p 0 fof {}]
      (if (>= p n)
        fof
        (let [nl (mp/index-of d "\n" p) hdr (split-words (.slice d p nl)) id (parse-long (nth hdr 1)) k (parse-long (nth hdr 2))
              body (.slice d (inc nl) (+ nl 1 k))
              fi (when (and (mp/starts-with? body "e") (> (.-length body) 2))
                   (let [z (loop [q 1] (if (and (< q (.-length body)) (<= 48 (.charCodeAt body q) 57)) (recur (inc q)) q))]
                     (when (and (> z 1) (mp/starts-with? (.slice body z) "_f")
                                (let [y (loop [q (+ z 2)] (if (and (< q (.-length body)) (<= 48 (.charCodeAt body q) 57)) (recur (inc q)) q))]
                                  (and (> y (+ z 2)) (< y (.-length body)) (= (.charCodeAt body y) 95))))
                       (dec (parse-long (.slice body 1 z))))))]
          (recur (+ nl 1 k) (if fi (assoc fof id fi) fof)))))))

(defn- row-fields "line.split(' ')" [l] (let [n (.-length l)] (loop [p 0 out []] (let [e (let [i (mp/index-of l " " p)] (if (< i 0) n i))] (if (>= e n) (conj out (.slice l p)) (recur (inc e) (conj out (.slice l p e))))))))

(defn template-edges
  "eve-mint-par template_edges: file i -> the earlier files whose definitions a form of i inlined (J rows, by the V row
   that defined the name)"
  [wdir n]
  (let [fof (reqs-files wdir)
        [ends vdef js] (reduce (fn [[ends vdef js] l]
                                 (let [f (row-fields l)]
                                   (cond (and (= (first f) "D") (> (count f) 6)) [(conj ends [(parse-long (nth f 6)) (parse-long (nth f 1))]) vdef js]
                                         (and (= (first f) "V") (> (count f) 7) (mp/starts-with? (nth f 7) "#'")) [ends (assoc vdef (.slice (nth f 7) 2) (parse-long (nth f 1))) js]
                                         (and (= (first f) "J") (> (count f) 7)) [ends vdef (conj js [(parse-long (nth f 1)) (nth f 7)])]
                                         :else [ends vdef js])))
                               [[] {} []] (text-lines (file/read-file (str wdir "/rows"))))
        ends (b/sort-by-index (fn [x y] (or (< (first x) (first y)) (and (= (first x) (first y)) (< (second x) (second y))))) ends)]
    (reduce (fn [edges [r0 name]]
              (let [j (loop [j 0] (if (and (< j (count ends)) (<= (first (nth ends j)) r0)) (recur (inc j)) j))]
                (if (or (>= j (count ends)) (not (contains? vdef name)))
                  edges
                  (let [a (get fof (second (nth ends j))) b (get fof (get vdef name))]
                    (if (and (some? a) (some? b) (< b a) (< a n)) (update edges a (fn [s] (conj (or s #{}) b))) edges)))))
            {} js)))

(defn serial-weights
  "eve-mint-par serial_weights: each list file's share of a serial session's T rows (fields 3 + 5), by request"
  [wdir n]
  (let [fof (reqs-files wdir)]
    (reduce (fn [w l]
              (if (mp/starts-with? l "T ")
                (let [f (split-words l) i (get fof (parse-long (nth f 1)))]
                  (if (and (some? i) (< i n)) (update w i + (parse-long (nth f 3)) (parse-long (nth f 5))) w))
                w))
            (vec (repeat n 0)) (text-lines (file/read-file (str wdir "/rows"))))))

(defn- class-dep?
  "does the file of text t (ns form f) use the Java class shim whose namespace is x (java.* / javax.*: a shim's namespace
   is its class's name) by interop — its qualified name as a token (a constructor `x.`, a hint, a value), or its simple
   name as a token where that resolves bare (java.lang.*, auto-imported, or a name the ns form imports)? An interop use
   names no namespace and calls no `<ns>/`. MEASURED (2026-12-02 10:22 PM ET, eve-mint-par over toolchain/eve-closure.txt,
   2 groups): group g0 never loaded ConcurrentHashMap.vs or System.vs, and its session answered E rows at
   fast_proto.cljc's `(java.util.concurrent.ConcurrentHashMap.)` ('No matching ctor … taking 0 args') and atom.cljc's
   `(System/getProperty prop)`."
  [t f x]
  (and (or (mp/starts-with? x "java.") (mp/starts-with? x "javax."))
       (or (names-ns? t x false)
           (let [d (loop [k (dec (count x))] (if (or (< k 0) (= (.charCodeAt x k) 46)) k (recur (dec k))))
                 s (subs x (inc d))]
             (and (> (count s) 0)
                  (or (= (subs x 0 (inc d)) "java.lang.") (names-ns? f s false))
                  (names-ns? t s false))))))

(defn par-closures
  "eve-mint-par closures: each list file's closure (itself, the list's first, every earlier file whose namespace its ns
   form names or its body calls by `<ns>/`, and every earlier Java class shim it uses by interop (class-dep?); a template
   edge's file's too) and its byte count"
  [root lst edges]
  (let [txt (mapv (fn [p] (file/read-file (str root "/" p))) lst)
        nss (mapv ns-name-of txt)]
    [(reduce (fn [clos i]
               (let [t (nth txt i) f (ns-form-text t)
                     c (reduce (fn [c j] (let [x (nth nss j)]
                                           (if (and x (or (names-ns? f x false) (names-ns? t x true) (class-dep? t f x)))
                                             (into c (nth clos j))
                                             c)))
                               #{i 0} (range i))
                     c (reduce (fn [c j] (into c (nth clos j))) c (get edges i))]
                 (conj clos c)))
             [] (range (count lst)))
     (mapv count txt)]))

(defn par-plan
  "eve-mint-par plan: files owned largest closure first, each to the group whose loaded set grows the makespan least ->
   [[owned loaded] …] (both sorted) for the groups that own a file. cap (--max-load, 0 none): a group takes a file only
   while its loaded set stays at most cap files (an empty group takes any file) — the session's slab bounds how much one
   group loads, and makespan alone piles every overlapping closure into one group. MEASURED (2026-12-12 3:22 AM ET, pair
   95a011effe3a3f6b, toolchain/eve-closure.txt, no cap): g0 loaded 134 files and trapped at the 32,768-page cap after
   all 3,877 requests (rc 134, no dump); g1 loaded 125 and peaked at 25,297 pages"
  [clos w k cap]
  (let [cost (fn [s] (reduce + 0 (map (fn [j] (nth w j)) s)))
        order (b/sort-by-index (fn [a c] (let [ca (cost (nth clos a)) cc (cost (nth clos c))] (or (> ca cc) (and (= ca cc) (> a c))))) (vec (range (count clos))))
        [loads owned] (reduce (fn [[loads owned] i]
                                (let [best (reduce (fn [best g]
                                                     (if (and (> cap 0) (seq (nth loads g)) (> (count (into (nth loads g) (nth clos i))) cap))
                                                       best
                                                     (let [new (cost (into (nth loads g) (nth clos i)))
                                                           span (reduce max new (map (fn [h] (cost (nth loads h))) (remove (fn [h] (= h g)) (range k))))
                                                           key [span (- new (cost (nth loads g))) g]]
                                                       (if (or (nil? best) (let [[a1 a2 a3] key [b1 b2 b3] (first best)] (or (< a1 b1) (and (= a1 b1) (or (< a2 b2) (and (= a2 b2) (< a3 b3))))))) [key g] best))))
                                                   nil (range k))
                                      _ (when (nil? best)
                                          (fail (str "eve-mint-par: no group of " k " can load file " i " (closure " (count (nth clos i))
                                                     " files) within --max-load " cap ": raise --groups or the cap")))
                                      g (second best)]
                                  [(assoc loads g (into (nth loads g) (nth clos i))) (update owned g conj i)]))
                              [(vec (repeat k #{})) (vec (repeat k []))] order)]
    (vec (keep (fn [g] (when (seq (nth owned g)) [(vec (sort (nth owned g))) (vec (sort (nth loads g)))])) (range k)))))

(defn- par-reqs!
  "eve-mint-par stage: a group's request stream into <gd>/reqs and its form files into <gd>/r0 -> [mapping dump-id]"
  [root lst gd own-load slices g prefix]
  (let [ses (str gd "/r0") out (mp/buf) mapping (atom [])
        add (fn [op id body] (mp/buf-add! out (str op " " id " " (.-length body) "\n" body)))]
    (delete-tree! gd) (mkdirs! ses)
    (let [rid (if prefix
                (let [t (file/read-file prefix) [ss es] (mp/split-forms t)
                      r (loop [j 0 rid 0] (if (< j (mp/buf-n ss)) (do (add "eval" (inc rid) (.slice t (mp/buf-get ss j) (mp/buf-get es j))) (recur (inc j) (inc rid))) rid))]
                  (add "emit" (inc r) "") (inc r))
                0)
          [rid _] (reduce (fn [[rid d0] j]
                        (let [src (nth lst j) t (file/read-file (str root "/" src)) [ss es] (mp/split-forms t)
                              js (str (inc j)) pre (str "e" (apply str (repeat (- 3 (count js)) "0")) js)
                              d (mint-dialect src)
                              rid (mint-dialect-req! ses pre src d d0 rid add)]   ;; THE READ'S DIALECT (eve-requests!)
                          (loop [fi 0 rid rid]
                            (if (< fi (mp/buf-n ss))
                              (let [fs (str fi) nm (str pre "_f" (apply str (repeat (- 4 (count fs)) "0")) fs "_" (basename src)) rid (inc rid)]
                                (file/write-file (str ses "/" nm) (.slice t (mp/buf-get ss fi) (mp/buf-get es fi)))
                                (add "load" rid nm) (swap! mapping conj (str rid "=" src ":" nm))
                                (recur (inc fi) rid))
                              [rid d]))))
                      [rid "clj"] (second own-load))
          rid (inc rid)
          _ (if (> slices 0) (add "emit" rid (str g " " slices)) (add "emit" rid "0 1"))
          rid (inc rid)]
      (add "dump" rid "")
      (file/write-file (str gd "/reqs") (mp/buf-str out))
      [@mapping rid])))

(defn- py-names-list [xs] (str "[" (apply str (interpose ", " (map text/quote-str xs))) "]"))

(defn eve-mint-par
  "toolchain/eve-mint-par <list> <out-root> <work> [--groups K] [--jobs N] [--weights <serial-work>] [--root <tree>]
   [--minter <sha>] [--prefix <file>] [--slices M] [--max-load F] [--plan-only] [--sessions-only] [--write-only]: the plan printed as
   its EVE-PAR lines; the groups' sessions (vs.host proc, N at a time); the family replaced; each group written into its
   own copy of out-root, its owned sources' records taken (a closure's and a sliced copy's home rule), the cross-check,
   stamps, check (in process). --sessions-only stops after the sessions (their dumps checked) and --write-only is the
   rest over the same work dir: a mint whose sessions and write together outlast one process's run splits in two"
  [tool-tree cwd args]
  (when (< (count args) 3) (println "usage: eve-mint-par <list> <out-root> <work> [options]") (System/exit 2))
  (let [[lst out work] (mapv (fn [x] (normpath cwd x)) (take 3 args))
        o (loop [a (drop 3 args) o {"--groups" "4" "--jobs" "4" "--root" tool-tree}]
            (if (empty? a) o
                (let [x (first a)]
                  (cond (= x "--plan-only") (recur (rest a) (assoc o :plan-only true))
                        (= x "--write-only") (recur (rest a) (assoc o :write-only true))
                        (= x "--sessions-only") (recur (rest a) (assoc o :sessions-only true))
                        (contains? #{"--groups" "--jobs" "--weights" "--root" "--minter" "--prefix" "--slices" "--max-load"} x) (recur (drop 2 a) (assoc o x (second a)))
                        :else (fail (str "eve-mint-par: unknown option " x))))))
        root (normpath cwd (get o "--root")) k (parse-long (get o "--groups")) jobs (parse-long (get o "--jobs"))
        wdir (get o "--weights")
        L (vec (remove (fn [l] (= l "")) (map trimmed (text-lines (file/read-file lst)))))
        [clos sizes] (par-closures root L (when wdir (template-edges wdir (count L))))
        w (if wdir (serial-weights wdir (count L)) sizes)
        tot (reduce + 0 w)
        slices (if (get o "--slices") (parse-long (get o "--slices")) 0)
        groups (if (> slices 0)
                 (let [allf (vec (range (count L)))] (vec (repeat slices [allf allf])))
                 (par-plan clos w k (if (get o "--max-load") (parse-long (get o "--max-load")) 0)))
        cost (fn [s] (reduce + 0 (map (fn [j] (nth w j)) s)))]
    (doseq [g (range (count groups))]
      (let [[own load] (nth groups g)]
        (println (str "EVE-PAR plan g" g ": owns " (count own) " files · loads " (count load) " · cost "
                      (mp/py-fixed (/ (double (cost load)) tot) 3) " of the serial · owns " (py-names-list (map (fn [j] (basename (nth L j))) (take 6 own)))
                      (if (> (count own) 6) "…" "")))))
    (println (str "EVE-PAR plan: " (count groups) " groups · critical group " (mp/py-fixed (/ (double (reduce max 0 (map (fn [[_ l]] (cost l)) groups))) tot) 3)
                  " of the serial · total work " (mp/py-fixed (/ (double (reduce + 0 (map (fn [[_ l]] (cost l)) groups))) tot) 2) "x"))
    (when (:plan-only o) (System/exit 0))
    (let [img (System/getenv "VS_CLI_SESSION_IMAGE")
          _ (when (and (not (:write-only o)) (or (nil? img) (= img "") (not (exists? img)) (dir? img)))
              (fail "eve-mint-par: set VS_CLI_SESSION_IMAGE to the macro image (as eve-mint)"))
          minter (or (get o "--minter") (sha-file (str root "/src/vs/kernel/wasm/valuescript.wasm")))
          ;; THE EMBEDDER, as eve-mint picks it: VS_EMBED, else the native one beside the native launcher — the C
          ;; embedder (wasmtime) is built on no box that runs the native front, and only it takes a --cwasm. MEASURED
          ;; before (2026-12-10 10:53 PM ET, pair 95dacd8c): the serial mint's one session reached 31,921 of the
          ;; 32,768 pages by its emit and trapped in its dump's arms; this verb, which splits that session, named an
          ;; embedder this box does not have (no src/term/hosts/c/vs-embed)
          embed (let [e (System/getenv "VS_EMBED")] (if (and e (not= e "")) e (str tool-tree "/src/engine/aot/out/vs-embed-native")))
          home (or (System/getenv "HOME") "")
          cw (if (or (:write-only o) (not= embed (str tool-tree "/src/term/hosts/c/vs-embed"))) ""
                 (str home "/.cache/vs-hosts/vs-embed/" (subs (sha-file img) 0 16) ".cwasm"))
          cwa (if (and (not= cw "") (exists? cw)) ["--cwasm" cw] [])
          _ (mkdirs! work)
          _ (file/write-file (str work "/plan.json")
                             (str "{\"groups\": [" (apply str (interpose ", " (map (fn [[a c]] (str "[[" (apply str (interpose ", " a)) "], [" (apply str (interpose ", " c)) "]]")) groups)))
                                  "], \"list\": [" (apply str (interpose ", " (map mp/json-str L))) "]}"))
          t-all (now-s)
          order (b/sort-by-index (fn [a c] (> (cost (second (nth groups a))) (cost (second (nth groups c))))) (vec (range (count groups))))
          res (atom {})
          _ (if (:write-only o)
              (doseq [g (range (count groups))]
                (let [gd (str work "/g" g)
                      pre (if (get o "--prefix") (inc (mp/buf-n (first (mp/split-forms (file/read-file (get o "--prefix")))))) 0)
                      m (second (reduce (fn [[rid m] j]
                                          (let [src (nth L j) [ss _] (mp/split-forms (file/read-file (str root "/" src))) js (str (inc j))
                                                pre3 (str "e" (apply str (repeat (- 3 (count js)) "0")) js)]
                                            (reduce (fn [[rid m] fi] (let [fs (str fi) rid (inc rid)]
                                                                       [rid (conj m (str rid "=" src ":" pre3 "_f" (apply str (repeat (- 4 (count fs)) "0")) fs "_" (basename src)))]))
                                                    [rid m] (range (mp/buf-n ss)))))
                                        [pre []] (second (nth groups g))))]
                  (swap! res assoc g {:g g :rc 0 :wall 0.0 :e 0 :dumped true :gd gd :ses (str gd "/r0") :mp m})))
              (let [staged (into {} (map (fn [g] [g (par-reqs! root L (str work "/g" g) (nth groups g) slices g (get o "--prefix"))]) order))]
                (run-sessions-with! jobs
                                    (mapv (fn [g] (let [gd (str work "/g" g)]
                                                    {:g g :argv (-> [embed "--exec-load" "abi"] (into cwa) (into ["--dir" (str gd "/r0::/") img "session" "lazy" "macros" "library" "certs" "e000.vs"]))
                                                     :in (str gd "/reqs") :out (str gd "/rows") :err (str gd "/err")}))
                                          order)
                                    (fn [spec rc wall]
                                      (let [g (:g spec) gd (str work "/g" g) ses (str gd "/r0") [m dump] (get staged g)
                                            rows (text-lines (file/read-file (str gd "/rows")))
                                            e (filter (fn [r] (mp/starts-with? r "E ")) rows)
                                            dumped (and (exists? (str ses "/p.rec")) (some (fn [r] (mp/starts-with? r (str "D " dump " "))) rows) (> (mp/file-size (str ses "/p.rec")) 0))]
                                        (println (str "EVE-PAR g" g ": session rc " rc " · " (mp/py-fixed wall 0) " s · " (count m) " requests · E " (count e)
                                                      " · dump " (if dumped "ok" "MISSING")))
                                        (doseq [r (take 10 e)] (println (str "EVE-PAR g" g ": " (.slice r 0 (min 200 (.-length r))))))
                                        (swap! res assoc g {:g g :rc rc :wall wall :e (count e) :dumped (boolean dumped) :gd gd :ses ses :mp m}))))))
          t-ses (secs t-all)
          res (mapv (fn [g] (get @res g)) (range (count groups)))]
      (when (some (fn [r] (or (> (:e r) 0) (not= (:rc r) 0) (not (:dumped r)))) res)
        (println "EVE-PAR: REFUSED (E rows, a failed session or an unanswered dump)") (System/exit 1))
      (when (:sessions-only o)
        (println (str "EVE-PAR: sessions only — " (count res) " dumps in " work " (sessions " (mp/py-fixed t-ses 0) " s); the write is --write-only over it"))
        (System/exit 0))
      ;; the tree before the removal (records.py snapshot): each record's provenance is carried across it below
      (let [snap (records/snapshot out)
            srcs (set L) [names sources dirs] (record-sources out)
            gone (count (filter (fn [k2] (when (contains? srcs (mp/buf-get sources k2)) (delete-tree! (mp/buf-get dirs k2)) true)) (range (mp/buf-n names))))]
        (println (str "EVE-PAR: " gone " records of the list's sources removed from " out " before the write"))
        (reset! eve-snap snap))
      ;; the write: each group into its own copy of the tree, then its owned sources' records into out-root
      (let [t0 (now-s)
            van (str work "/vanames")
            _ (file/write-file van (apply str (for [r res
                                                    :let [pr (str (:ses r) "/p.rec")]
                                                    :when (exists? pr)
                                                    rec (first (records/parse-prec (file/read-file pr)))
                                                    :when (mp/starts-with? (:name rec) (str (char 1) "va"))]
                                                (str (:name rec) "\n"))))
            formix (atom {})
            lidx (into {} (map (fn [i] [(nth L i) i]) (reverse (range (count L)))))   ;; L.index: the first place wins
            home-key (fn [src rec]
                       (when (not (contains? @formix src))
                         (let [t (file/read-file (str root "/" src)) [ss es] (mp/split-forms t)]
                           (swap! formix assoc src (reduce (fn [m j] (let [h (sha/hex (.slice t (mp/buf-get ss j) (mp/buf-get es j)))] (assoc m h j)))
                                                           {} (range (mp/buf-n ss))))))
                       (let [sp (or (:span rec) "") c (mp/index-of sp ":" 0) sp (if (< c 0) sp (.slice sp (inc c)))
                             s2 (mp/index-of sp " " 0) sp (if (< s2 0) sp (.slice sp 0 s2))]
                         [(get lidx src) (get (get @formix src) sp 1073741824)]))
            key< (fn [[a b] [c d]] (or (< a c) (and (= a c) (< b d))))
            acc (reduce
                 (fn [acc r]
                   (let [g (:g r) own (set (map (fn [j] (nth L j)) (first (nth groups g))))
                         loaded (set (map (fn [j] (nth L j)) (second (nth groups g))))
                         groot (str (:gd r) "/root")
                         _ (delete-tree! groot)
                         _ (copy-tree! out groot)
                         [wrc log] (try [0 (with-out-str (records/write root (:ses r) (str (:gd r) "/rows") groot (conj (:mp r) "--forms" (str "--minter=" minter)) van))]
                                        (catch Exception e [1 (str (ex-message e) "\n")]))
                         _ (file/write-file (str (:gd r) "/write.log") log)
                         wl (first (filter (fn [l] (mp/starts-with? l "RECORDS-WRITE:")) (text-lines log)))
                         _ (println (str "EVE-PAR g" g ": write rc " wrc " · " (or wl "?")))
                         _ (when (not= wrc 0) (System/exit wrc))]
                     (reduce (fn [acc [rel d raw]]
                               (let [rec (records/read-record raw) src (:source rec)]
                                 (cond
                                   (and (mp/starts-with? (or (:name rec) "") "clo-") (contains? loaded src))
                                   (let [k (home-key src rec) cur (get (:clo acc) rel)]
                                     (if (or (nil? cur) (key< k (first cur))) (assoc-in acc [:clo rel] [k d]) acc))
                                   (and (> slices 0) (contains? loaded src))
                                   (let [nmod (loop [p 0 c 0] (let [i (mp/index-of raw "\nmodule " p)] (if (< i 0) c (recur (inc i) (inc c)))))
                                         cur (get (:framed acc) rel)]
                                     (if (or (nil? cur) (> nmod (first cur))) (assoc-in acc [:framed rel] [nmod d]) acc))
                                   (> slices 0) acc
                                   (contains? own src)
                                   (let [k (home-key src rec) cur (get (:taken-key acc) rel)]
                                     (if (or (nil? cur) (key< k cur)) (-> acc (assoc-in [:taken rel] d) (assoc-in [:taken-key rel] k)) acc))
                                   (contains? loaded src) (update-in acc [:copies g] (fn [v] (conj (or v []) rel)))
                                   :else acc)))
                             acc (records/all-defs groot))))
                 {:taken {} :taken-key {} :clo {} :framed {} :copies {}} res)
            taken (reduce (fn [t [rel [_ d]]] (assoc t rel d)) (:taken acc) (:clo acc))
            taken (reduce (fn [t [rel [_ d]]] (assoc t rel d)) taken (:framed acc))]
        (doseq [[rel d] taken]
          (let [dst (str out "/" rel)]
            (when (dir? dst) (delete-tree! dst))
            (mkdirs! (.slice dst 0 (last-byte-of dst "/")))
            (copy-tree! d dst)))
        ;; cross-check: a non-owned copy against its owner's (filecmp.dircmp: the entries' names, the files' bytes)
        (let [same-dir? (fn [a c] (let [la (set (mp/list-dir a)) lc (set (mp/list-dir c))]
                                    (and (= la lc) (every? (fn [f] (or (dir? (str a "/" f)) (= (file/read-file (str a "/" f)) (file/read-file (str c "/" f))))) la))))
              [xn xd] (reduce (fn [[xn xd] r]
                                (reduce (fn [[xn xd] rel]
                                          (let [a (str (:gd r) "/root/" rel) c (str out "/" rel)]
                                            [(inc xn) (if (or (not (dir? c)) (not (same-dir? a c))) (inc xd) xd)]))
                                        [xn xd] (get (:copies acc) (:g r))))
                              [0 0] res)]
          (println (str "EVE-PAR XCHECK: " xn " non-owned copies compared with their owners' · " xd " differ")))
        (carry-family-provenance! out @eve-snap (map (fn [[rel _]] rel) taken) minter "EVE-PAR")
        (let [t-write (secs t0)
              rc1 (records/stamps root out)
              rc2 (records/check root out nil)]
          (println (str "EVE-PAR: wall " (mp/py-fixed (secs t-all) 0) " s (sessions " (mp/py-fixed t-ses 0) " s, longest "
                        (mp/py-fixed (reduce max 0.0 (map :wall res)) 0) " s, summed " (mp/py-fixed (reduce + 0.0 (map :wall res)) 0)
                        " s · writes " (mp/py-fixed t-write 0) " s) · " (count taken) " records taken"))
          (System/exit (if (not= rc1 0) rc1 rc2)))))))

;; ── the partitioned path (pmint2.py plan2 → run2 → merge2, pmint.py verify; mint-records --partition) ──────────────

(def known-cid-defs #{"vs.analyzer/mx-fn-value"})

(defn probe-walls!
  "pmint2.py plan2's parse probes: every reference file's all-blanked input under <work>/parseprobe/<stem>, its session
   on the builder <work>/builder.txt names (pmint.py run_session), 4 at a time -> stem -> its wall (s)"
  [work]
  (let [b (trimmed (file/read-file (str work "/builder.txt")))
        fis (mp/reference-files work) walls (atom {})]
    (mkdirs! (str work "/parseprobe"))
    (doseq [fi fis]
      (let [d (str work "/parseprobe/" (:stem fi))]
        (mp/mkdir! d)
        (file/write-file (str d "/" (:base fi)) (first (mp/blanked-file fi (fn [_] false))))
        (file/write-file (str d "/in.txt") (mp/load-in-txt (:base fi)))))
    (run-sessions! 4 (mapv (fn [fi] {:builder b :dir (str work "/parseprobe/" (:stem fi)) :stem (:stem fi) :pre false}) fis)
                   (fn [spec rc wall] (swap! walls assoc (:stem spec) wall)))
    @walls))

(defn- tree-files
  "every file under d as [relative path, full path] (os.walk), the names `skip` left out"
  [d skip]
  (let [pre (str d "/") np (.-length pre)]
    (vec (keep (fn [p] (when (and (> (.-length p) np) (not (dir? p)) (not (contains? skip (basename p)))) [(.slice p np) p])) (rest (file-seq d))))))

(defn- dir-bytes "pmint.py dir_bytes: relative path -> sha256 of every file under d (but `skip`)" [d skip]
  (into {} (map (fn [[rel p]] [rel (sha-file p)]) (tree-files d skip))))

(defn- parse-pos
  "pmint.py parse_pos: a pos file's marks as [role fields macro] (the raw offset left out: no identity)"
  [p]
  (loop [ls (text-lines (file/read-file p)) role nil out []]
    (if (empty? ls)
      out
      (let [l (first ls)]
        (cond (mp/starts-with? l "== ") (recur (rest ls) (.slice l 3) out)
              (mp/starts-with? l "vs-pos") (recur (rest ls) role out)
              :else (let [f (row-fields l)]
                      (recur (rest ls) role (conj out [role (subvec f 1 (min 6 (count f))) (if (> (count f) 6) (nth f 6) "")]))))))))

(defn- pos-relation
  "pmint.py pos_relation: same | offset-only | structural | presence"
  [pa pb]
  (let [ea (exists? pa) eb (exists? pb)]
    (cond (and (not ea) (not eb)) "same"
          (not= ea eb) "presence"
          (= (file/read-file pa) (file/read-file pb)) "same"
          (= (parse-pos pa) (parse-pos pb)) "offset-only"
          :else "structural")))

(defn- defs-of
  "pmint.py MINT.all_defs as names: [name dir] of every definition directory with a record (`_` names bare)"
  [root]
  (mapv (fn [[rel d _]] (let [i (mp/index-of rel "/" 0) ns (records/unesc (.slice rel 0 i)) n (records/unesc (.slice rel (inc i)))]
                          [(if (= ns "_") n (str ns "/" n)) d]))
        (records/all-defs root)))

(defn run2!
  "pmint2.py do_run2: the plan's tasks, their sessions on the precompiled builder `jobs` at a time (longest predicted
   first), each task's records written into its scratch root (the write's lines kept from stdout) -> the results"
  [vsdir work planp builder jobs minter]
  (let [[cwasm built] (ensure-cwasm (str work "/cache") builder)
        _ (println (str "RUN2 builder: " cwasm " (precompile " (f1 built) "s, once per builder sha)"))
        tasks (mp/run2-tasks work planp jobs)
        results (atom [])]
    (run-sessions! jobs (mapv (fn [[tag src no nc sdir stem owned cset base]] {:builder cwasm :dir sdir :stem stem :pre true :tag tag :file src :owned owned :cset cset :base base}) tasks)
                   (fn [spec rc wall]
                     (let [sdir (:dir spec) d (.slice sdir 0 (- (.-length sdir) 4)) errs (count-rows sdir "E") scratch (str d "/root")
                           t0 (now-s)
                           ww (if (and (= rc 0) (= errs 0))
                                (do (with-out-str (records/write vsdir sdir (str sdir "/ses.out") scratch [(str "1=" (:file spec) ":" (:base spec)) (str "--minter=" minter)] nil))
                                    (secs t0))
                                0.0)]
                       (swap! results conj {:tag (:tag spec) :file (:file spec) :shard (:owned spec) :set (:cset spec) :rc rc :wall wall :write ww :errors errs :scratch scratch})
                       (println (str "RUN2 " (:tag spec) " " (:file spec) " owned " (count (:owned spec)) "+closure " (- (count (:cset spec)) (count (:owned spec)))
                                     ": rc " rc " · session " (f1 wall) "s · write " (f1 ww) "s · E " errs)))))
    (let [bad (filter (fn [r] (or (not= (:rc r) 0) (not= (:errors r) 0))) @results)]
      (when (seq bad) (fail (str (count bad) " worker sessions failed: " (py-str-list (map :tag bad))))))
    (write-json! (str work "/par2/results.json")
                 (mapv (fn [r] [:obj ["tag" (:tag r)] ["file" (:file r)] ["shard" (vec (:shard r))] ["set" (vec (:set r))] ["rc" (:rc r)]
                                ["wall" [:float (:wall r)]] ["write_wall" [:float (:write r)]] ["errors" (:errors r)] ["scratch" (:scratch r)]])
                       @results))
    @results))

(defn merge2!
  "pmint2.py do_merge2: every definition's scratch copies verified identical (pos offset-only allowed; the known cid def
   excepted), the owner's copy renamed into out-root (its provenance carried), the divergence marked, the stamps, the
   check"
  [vsdir out names results minter]
  (let [owner (into {} (for [r results n (:shard r)] [n r]))
        copies (reduce (fn [m r] (if (dir? (:scratch r)) (reduce (fn [m [nm dd]] (update m nm (fn [v] (conj (or v []) [(:tag r) dd])))) m (defs-of (:scratch r))) m))
                       {} results)
        t0 (now-s)
        [disagree npos] (reduce (fn [[dis npos] nm]
                                  (let [cs (get copies nm) ref (dir-bytes (second (first cs)) #{"pos"}) refpos (str (second (first cs)) "/pos")
                                        [diffs posbad np] (reduce (fn [[diffs posbad np] [tag dd]]
                                                                    (let [rel (pos-relation refpos (str dd "/pos"))]
                                                                      [(if (not= (dir-bytes dd #{"pos"}) ref) (conj diffs tag) diffs)
                                                                       (if (or (= rel "offset-only") (= rel "same")) posbad (conj posbad [tag rel]))
                                                                       (if (= rel "offset-only") (inc np) np)]))
                                                                  [[] [] 0] (rest cs))]
                                    [(if (or (seq diffs) (seq posbad)) (conj dis nm) dis) (+ npos np)]))
                                [[] 0] (b/sort-strings (vec (keys copies))))
        unexpected (remove (fn [n] (contains? known-cid-defs n)) disagree)]
    (when (seq unexpected)
      (fail (str "merge2: " (count unexpected) " definitions have non-identical scratch copies beyond the known cid def: " (py-str-list unexpected))))
    (doseq [nm disagree] (println (str "MERGE2-CID " nm ": copies disagree (known prefix-sensitive cid def) — owner copy wins")))
    (println (str "MERGE2: cross-copy identity verified for " (count copies) " definitions (" npos " pos offset-only) in " (f1 (secs t0)) "s"))
    (let [t0 (now-s)
          _ (mkdirs! out)
          snap (records/snapshot out)]
      (doseq [n names]
        (let [r (get owner n) src (str (:scratch r) "/" (records/def-rel n)) dst (str out "/" (records/def-rel n))
              rp (str dst "/record") old (when (exists? rp) (file/read-file rp))]
          (when (dir? dst) (delete-tree! dst))
          (mkdirs! (.slice dst 0 (last-byte-of dst "/")))
          (wasi/path-rename src dst)
          (when (some? old) (records/carry-provenance! dst old))))
      (let [marked (records/mark-divergence! out snap names minter)]
        (println (str "MERGE2: diverged " (count marked))))
      (let [rename-s (secs t0) t1 (now-s)
            _ (records/stamp-all vsdir out names)
            stamps-s (secs t1)
            nst (reduce + 0 (map (fn [[_ d]] (let [bd (str d "/built")] (if (dir? bd) (count (mp/list-dir bd)) 0))) (defs-of out)))
            _ (println (str "MERGE2: " nst " stamps over " (count names) " definitions in " (f1 stamps-s) "s"))
            t2 (now-s)
            chk (with-out-str (records/check vsdir out nil))
            _ (print chk)
            st (count-tag chk "RECORDS-STALE ") db (count-tag chk "RECORDS-DOUBLED ")]
        (println (str "MERGE2: renames " (f1 rename-s) "s · stamps " (f1 stamps-s) "s · check (serial) " (f1 (secs t2)) "s · tree at " out
                      " · stale " st " · doubled " db))
        (when (or (> st 0) (> db 0)) (fail "merged tree check failed"))))))

(defn do-verify
  "pmint.py do_verify: two records trees compared file by file (a record by its digest) -> [its printed lines, hard]"
  [a c]
  (let [tree (fn [root] (into {} (map (fn [[rel p]] (let [t (file/read-file p)] [rel (if (= (basename rel) "record") (records/record-digest t) (sha/hex t))])) (tree-files root #{}))))
        ta (tree a) tb (tree c)
        diffs (b/sort-strings (vec (filter (fn [p] (not= (get ta p) (get tb p))) (distinct (concat (keys ta) (keys tb))))))
        out (mp/buf)
        [hard posoff] (reduce (fn [[hard posoff] p]
                                (let [note (cond (not (contains? tb p)) " (only in A)" (not (contains? ta p)) " (only in B)" :else "")]
                                  (if (and (= (basename p) "pos") (= note ""))
                                    (let [rel (pos-relation (str a "/" p) (str c "/" p))]
                                      (if (= rel "offset-only")
                                        (do (mp/buf-add! out (str "POS-OFFSET-DIFF " p "\n")) [hard (inc posoff)])
                                        (do (mp/buf-add! out (str "DIFF " p " (pos: " rel ")\n")) [(inc hard) posoff])))
                                    (do (mp/buf-add! out (str "DIFF " p note "\n")) [(inc hard) posoff]))))
                              [0 0] diffs)]
    (mp/buf-add! out (str "VERIFY: " (count ta) " files vs " (count tb) " · " (count diffs) " differ · " hard " on the identity surface · " posoff " pos offset-only\n"))
    [(mp/buf-str out) hard]))

(defn- classify-verify
  "mint-records classify_verify -> [hard paths, the cid def's diffs, pos offset-only]"
  [text]
  (let [mx (str (records/esc "vs.analyzer") "/" (records/esc "mx-fn-value"))]
    (reduce (fn [[hard m posoff] l]
              (cond (mp/starts-with? l "POS-OFFSET-DIFF ") [hard m (inc posoff)]
                    (mp/starts-with? l "DIFF ")
                    (let [r (.slice l 5) i (mp/index-of r " (" 0) p (if (< i 0) r (.slice r 0 i))
                          caused (or (= p mx) (mp/starts-with? p (str mx "/"))
                                     (and (contains-text? p "/built/")
                                          (let [st (basename p) k (mp/index-of st "@" 0)]
                                            (and (>= k 0) (= (records/unesc (.slice st 0 k)) "vs.analyzer/mx-fn-value")))))]
                      (if caused [hard (inc m) posoff] [(conj hard p) m posoff]))
                    :else [hard m posoff]))
            [[] 0 0] (text-lines text))))

(defn partition!
  "mint-records' partitioned path: plan2 (its probes run), run2, merge2, verify against root-serial; the MINT-RECORDS
   lines"
  [{:keys [vsdir work out-root builder jobs minter t-all serial-s]}]
  (let [rf (let [e (System/getenv "PMINT2_RATE_FACTOR")] (mp/parse-float (if (and e (not= e "")) e (get {1 "1.0" 2 "1.03" 3 "1.38" 4 "1.68"} jobs "1.68"))))
        t (now-s)
        walls (probe-walls! work)
        per (mp/plan2 work jobs (str work "/plan2.json") rf (fn [stem] (get walls stem)))
        plan-s (secs t)
        names (vec (mapcat (fn [p] (let [fi (:fi p)] (map (fn [q] (aget (:names fi) q)) (range (:n fi))))) per))
        t (now-s)
        results (run2! vsdir work (str work "/plan2.json") builder jobs minter)
        _ (merge2! vsdir out-root names results minter)
        run-s (secs t)
        t (now-s)
        [vtext _] (do-verify (str work "/root-serial") out-root)
        [hard mx posoff] (classify-verify vtext)
        verify-s (secs t)]
    (when (seq hard)
      (print vtext) (flush)
      (fail (str "MINT-RECORDS-VERIFY: FAILED — " (count hard) " differing file(s) on the identity surface beyond the named exception, first: "
                 (py-str-list (take 5 hard)))))
    (when (> mx 0)
      (println (str "MINT-RECORDS-CID-EXCEPTION: " mx " file(s) differ, every one caused by vs.analyzer/mx-fn-value (the known "
                    "prefix-sensitive cid def) — owner copy accepted, as merge2 prints it")))
    (println (str "MINT-RECORDS-VERIFY: parallel tree identical to the serial tree (" mx " cid-caused diffs classified above, " posoff
                  " pos offset-only) in " (f1 verify-s) "s"))
    (println (str "MINT-RECORDS: wall " (f1 (/ (- (System/currentTimeMillis) t-all) 1000.0)) "s (serial reference " (f1 serial-s) "s · plan2 "
                  (f1 plan-s) "s · run2 " (f1 run-s) "s · verify " (f1 verify-s) "s) · tree at " out-root))))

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

;; the usage lives in vs.main.help (one source with `vs build --help`, which the front answers uncompiled)
(def usage help/build-usage)

(let [args (vec *command-line-args*) verb (first args) n (count args)]
  (cond
    (and (= verb "plan") (>= n 2) (<= n 3))
    (let [tree (if (= n 3) (nth args 2) ".")
          rows (plan tree (file/read-file (nth args 1)) true)]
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
    (and (= verb "eve-mint") (or (= n 4) (= n 5))) (eve-mint (nth args 1) (nth args 2) (nth args 3) (when (= n 5) (nth args 4)))
    (and (= verb "eve-mint-par") (>= n 3)) (eve-mint-par (nth args 1) (nth args 2) (vec (drop 3 args)))
    (and (= verb "build") (>= n 4) (= (nth args 2) "--install"))
    (let [a (vec (drop 4 args)) opt (fn [o d] (loop [i 0] (cond (>= (inc i) (count a)) d (= (nth a i) o) (nth a (inc i)) :else (recur (inc i)))))]
      (install-tail! (nth args 1) (nth args 3) (opt "--jobs" "4") (opt "--tests" nil)))
    (and (= verb "build") (>= n 5) (= (nth args 2) "--land-step"))
    (let [a (vec (drop 5 args)) opt (fn [o d] (loop [i 0] (cond (>= (inc i) (count a)) d (= (nth a i) o) (nth a (inc i)) :else (recur (inc i)))))]
      (land-step! (nth args 1) (nth args 3) (opt "--jobs" "4") (opt "--tests" nil) (nth args 4)))
    (and (= verb "build") (>= n 2)) (build (nth args 1) (vec (drop 2 args)))
    (and (= verb "tasks") (= n 4))
    (doseq [[tag src owned cset sdir stem] (mp/run2-tasks (nth args 1) (nth args 2) (parse-long (nth args 3)))]
      (println (str "SPAWN " tag " " src " owned " owned "+closure " (- cset owned) ": wasmtime run " wflags
                    " --allow-precompiled --dir " sdir "::/ <builder.cwasm> session " stem
                    " < in.txt > ses.out, then the records write into " sdir "/../root")))
    :else (do (println usage) (System/exit 2))))
