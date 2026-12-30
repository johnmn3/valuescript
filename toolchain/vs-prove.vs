(ns vs-prove
  "vs-prove — `vs prove`'s program (docs/type-system/U6-vsm-model.md §2.5, §3): VsM's theorems, checked by the .vs
   kernel (vs.vsm.kernel) in this process. No foreign program runs here; the Lean re-check is `vs recheck`.
     vs prove            builds the checked environment (vs.vsm.theorems/env: every declaration goes through the
                         kernel's add-decl), then reads each theorem of PLAN §6's five groups: stated or not, and the
                         axioms it rests on. One line a theorem, then
                           VSM-PROVE: declarations <n> groups 5 proved <g> theorems <t> stated <s> proved <p> other-axioms <names | none>
                         Exit 0 iff every group is proved: each theorem stated, accepted, resting on no axiom.
                         Before it, what the typing judgment the theorems quantify over has a rule for:
                           VSM-COVERAGE: hastype-rules <n> e-forms <k>/<E's constructors> ops <m>/<VsM.Op's>
                             rules-applying <r>/<VsM.Rule's> hascost-rules <c> unit1 mirrored <m> partial <p> gap <g>
                             unmodelled <u> algorithmic <a> of <unit 1's rules>
                         A theorem over HasType is exactly as strong as HasType's rules.
     vs prove --diff <rows.edn>
                         the differential check (§2.6) over the rows in the file (a vector of row maps, read as data:
                         :form rows and :def rows). Their fns must be compiled, and a program holds only what it links
                         (no eval), so this writes a program that links vs.vsm.check and every namespace a :def row
                         names, with each :form row's fn compiled beside its quoted form (vs.vsm.check/driver-source),
                         under <cache home>/vs/prove/<its sha256>/, and runs it with `<tree>/bin/vs run`. It prints a
                         line per model bug and cost bug, then
                           VSM-DIFF: rows <n> agree <a> throws <t> no-claim <c> model-bug <m> cost-bug <k> resource <r>
                         and exits 0 iff the check passes. An eve.* :def row is refused: the front links eve.* only
                         into a program under src/, test/ or eve's own tree (compose.vs eve-internal-requirer?), so
                         such a row belongs in a test.
     vs prove --census [<ns> …]
                         what the translator does with the recorded definitions of the namespaces named (every
                         namespace under records/ when none is): one line,
                           VSM-CENSUS: ops <VsM.Op's> ruled <with a rule> defs <n> translated <t> refused <r> <reason> <k> …
                         records/ and the sources its records name are read under the tree (the first word). Each
                         namespace is read in parts of 256 record directories, each part in a process of its own,
                         `vs prove --census-part <ns-dir> <from> <n>`, which prints `VSM-CENSUS-PART: <its counts>`:
                         a compiled program frees only what an atom's write replaces, and one process over records/
                         runs out of slab. A part that gives no line is split in two; one definition that still gives
                         none is counted refused `no-answer`.
     vs prove --diff-corpus [<ns>[@<from>-<to>] …]
                         the differential over the recorded definitions of the namespaces named (the thirteen corpus
                         namespaces, docs/build.md, when none is), or over a namespace's rows from index <from> up to
                         (not including) <to>, so a namespace too large for one run is read in slices; a slice counts
                         its namespace's defs and unmapped only when it starts at 0, so slices that cover the rows add
                         up to the whole: each definition whose unit-1 type (its record's
                         `type` line) gives every parameter an input kind is a :def row (vs.vsm.check/def-row). A
                         compiled program does not intern a definition the core carries as a var (resolve answers nil
                         for it, MEASURED 2026-12-17), so each namespace's rows are a program of their own that calls
                         each definition directly (vs.vsm.check/corpus-driver-source), written under <cache home>/vs/
                         prove/<its key>/ (its text, the vs.vsm sources, the pair's and the engine's stat signatures),
                         compiled there once by `<tree>/bin/vs compile` and built native once by
                         `vs-aot --build` (a program that does not build is split in two, down to one row, counted a
                         :resource `no-program`). It is run by vs-aot in parts of 64 rows, a process a part and three
                         at once (VS_PROVE_JOBS), each namespace's bugs printed when it ends (its words
                         <tree> <from> <n>, its line `VSM-DIFF-PART: {…}`), split in two when a part gives no line, as
                         the census is. A line per model bug, cost bug and no-claim detail, then
                           VSM-ROWS: defs <n> rows <r> unmapped <u>
                           VSM-DIFF: rows <n> agree <a> throws <t> no-claim <c> model-bug <m> cost-bug <k> resource <r>
                           VSM-DIFF-UNIT-N: model-bug <m'> of <m> cost-bug <k'> of <k>
                         the last naming the bugs that wait on unit N (vs.vsm.check/unit-n?): a marked definition's
                         disagreement about numbers. Exit 0 iff no model bug, no cost bug, and some agreement.
   Run by the front (`vs prove …`) on the native launcher, the bridge on: its first word the tree, then the words above.
   Exit 0 proved (--diff: the check passes; --census: the census ran) · 1 not every group is proved, the environment
   was refused (named), the check failed, or the census could not read records/ · 2 usage."
  (:require [clojure.string :as str]
            [vs.base.crypto :as crypto]
            [vs.host :as h]
            [vs.main.fs :as fs]
            [vs.vsm.check :as chk]
            [vs.vsm.theorems :as thms]
            [vs.vsm.translate :as tr]
            [vs.vsm.typing :as typing]))

(defn- usage! []
  (binding [*out* *err*] (println "usage: vs prove [--diff <rows.edn> | --census [<ns> …] | --diff-corpus [<ns>[@<from>-<to>] …]]"))
  2)

(defn- prove []
  (let [t0 (System/currentTimeMillis)
        env (thms/env)
        r (thms/report env)]
    (doseq [g (:groups r) t (:theorems g)]
      (println (str "group " (:group g) " (" (:title g) ") " (:name t) ": "
                    (cond (not (:stated? t)) "not stated"
                          (:proved? t) "proved"
                          :else (str "rests on " (str/join " " (:axioms t)))))))
    (println (typing/coverage-line (typing/coverage env)))
    (println (str "VSM-PROVE: declarations " (:declarations r) " groups " (count (:groups r)) " proved " (:groups-proved r)
                  " theorems " (count (thms/theorem-names)) " stated " (:stated r) " proved " (:proved r)
                  " other-axioms " (if (empty? (:other (:axioms r))) "none" (str/join "," (:other (:axioms r))))))
    (binding [*out* *err*] (println (str "prove: " (- (System/currentTimeMillis) t0) " ms")))
    (if (= (:groups-proved r) (count (:groups r))) 0 1)))

(defn- errln [& parts] (binding [*out* *err*] (println (apply str "prove: " parts))))

(defn- cache-home [] (or (System/getenv "XDG_CACHE_HOME") (str (or (System/getenv "HOME") "") "/.cache")))

(defn- absolute
  "path as written, or under the caller's directory (PWD) when relative"
  [path]
  (if (str/starts-with? path "/") path (str (or (System/getenv "PWD") ".") "/" path)))

(defn- diff
  "`--diff <rows.edn>`: the rows' program written and run; its exit code"
  [root path]
  (let [path (absolute path)
        text (fs/read-text path)
        _ (when (nil? text) (throw (ex-info (str "no rows file " path) {})))
        rows (read-string text)
        _ (when-not (and (vector? rows) (every? map? rows))
            (throw (ex-info (str path " is not a vector of row maps") {})))
        eve (filterv (fn [n] (or (= n "eve") (str/starts-with? n "eve."))) (chk/row-namespaces rows))
        _ (when (seq eve)
            (throw (ex-info (str "the rows name eve.* definitions (" (str/join " " eve) "): the front links eve.* only into "
                                 "a program under src/, test/ or eve's tree, so these rows belong in a test") {})))
        src (chk/driver-source rows)
        dir (str (cache-home) "/vs/prove/" (subs (crypto/sha256-hex src) 0 16))
        driver (str dir "/vsm_diff_driver.vs")]
    (when-not (and (fs/mkdirs dir) (fs/write-file driver src))
      (throw (ex-info (str "cannot write " driver) {})))
    (errln "diff: " (count rows) " rows, the program " driver)
    (:exit (h/proc-run [(str root "/bin/vs") "run" driver] {:in :inherit :out :inherit :err :inherit}))))

(defn- dir-name
  "a name as a directory of records/ (vs.vsm.translate's record-dir-name): every character outside [a-z0-9._-] is %xx"
  [nm]
  (apply str (map (fn [ch]
                    (let [c (int ch)]
                      (if (or (<= 97 c 122) (<= 48 c 57) (= c 46) (= c 95) (= c 45))
                        (str ch)
                        (str "%" (nth "0123456789abcdef" (quot c 16)) (nth "0123456789abcdef" (rem c 16))))))
                  nm)))

(defn- record-names
  "the names (\"ns/name\") of the records in the directories dds of the namespace directory nd under rd"
  [rd nd dds]
  (vec (for [dd dds
             :let [t (fs/read-text (str rd "/" nd "/" dd "/record"))
                   l (when (some? t) (some (fn [l] (when (str/starts-with? l "name ") l)) (str/split-lines t)))]
             :when (some? l)]
         (subs l 5))))

(defn- record-dirs
  "the record directories of the namespace directory nd under rd, sorted"
  [rd nd]
  (vec (sort (or (fs/list-names (str rd "/" nd)) []))))

(defn- census-part
  "`--census-part <ns-dir> <from> <n>`: the census of record directories [from, from + n) of one namespace directory,
   as one line `VSM-CENSUS-PART: {:defs … :translated … :refused {…}}`. The parent runs it in a process of its own: a
   compiled program frees only what an atom's write replaces, and translate-def translates a definition with every
   definition it calls, so one process over records/ runs out of slab (MEASURED 2026-12-14, 11:35-11:38 AM ET: \"out
   of memory: no memory left in the slab\", rc 134)"
  [root nd from n]
  (let [rd (str root "/records")
        dds (record-dirs rd nd)
        from (min from (count dds))]
    (tr/set-tree! root)
    (println (str "VSM-CENSUS-PART: " (pr-str (chk/census (record-names rd nd (subvec dds from (min (count dds) (+ from n))))))))
    0))

(defn- census-merge [a b]
  {:defs (+ (:defs a) (:defs b)) :translated (+ (:translated a) (:translated b))
   :refused (merge-with + (:refused a) (:refused b))})

(def ^:private part-size
  "record directories a part process takes (a part that dies is split in two and run again)"
  256)

(defn- census-run-part
  "the census of the part, from a process of its own; a part whose process gives no line is split in two, and one
   definition that still gives none is counted refused :no-answer (its exit and last line of stderr on this stderr)"
  [root nd from n]
  (let [r (h/proc-run [(str root "/bin/vs") "prove" "--census-part" nd (str from) (str n)]
                      {:in :null :out :capture :err :capture})
        l (some (fn [l] (when (str/starts-with? l "VSM-CENSUS-PART: ") l)) (str/split-lines (or (:out r) "")))]
    (cond (and (= 0 (:exit r)) (some? l)) (read-string (subs l 17))
          (> n 1) (let [h (quot n 2)]
                    (census-merge (census-run-part root nd from h) (census-run-part root nd (+ from h) (- n h))))
          :else (do (errln "census: " nd " record " from ": its process exited " (:exit r) ", "
                           (last (str/split-lines (or (:err r) ""))))
                    {:defs 1 :translated 0 :refused {:no-answer 1}}))))

(defn- census
  "`--census`: records/ and the sources its records name read under the tree (this launcher opens only `/`, so a
   relative path would read under `/`), each namespace in parts of part-size record directories, a process a part"
  [root nss]
  (let [rd (str root "/records")]
    (when-not (fs/directory? rd)
      (throw (ex-info (str "no records/ in the tree " root) {})))
    (let [t0 (System/currentTimeMillis)
          dirs (if (empty? nss) (vec (sort (fs/list-names rd))) (mapv dir-name nss))
          c (reduce (fn [acc nd]
                      (let [k (count (record-dirs rd nd))
                            t1 (System/currentTimeMillis)
                            cn (reduce (fn [a from] (census-merge a (census-run-part root nd from (min part-size (- k from)))))
                                       {:defs 0 :translated 0 :refused {}}
                                       (range 0 k part-size))]
                        (errln "census: " nd " defs " (:defs cn) " translated " (:translated cn)
                               (apply str (map (fn [kv] (str " " (name (key kv)) " " (val kv)))
                                               (sort-by (fn [kv] (name (key kv))) (:refused cn))))
                               ", " (- (System/currentTimeMillis) t1) " ms")
                        (census-merge acc cn)))
                    {:defs 0 :translated 0 :refused {}}
                    dirs)]
      (println (chk/census-line c))
      (errln "census: " (count dirs) " namespaces, " (- (System/currentTimeMillis) t0) " ms")
      0)))

;; ── --diff-corpus: the differential over the corpus's recorded definitions ───────────────────────────────────────────

(def ^:private corpus-namespaces
  "the thirteen corpus files' namespaces (docs/build.md; toolchain/vs-build.vs's corpus list)"
  ["vs.reader" "vs.ir" "vs.analyzer-scope" "vs.macros" "vs.analyzer" "vs.core" "vs.jit.wasm-numtype"
   "vs.jit.wasm-builder" "vs.jit-wasm" "vs.jit.runtime-abi" "vs.compiler-utils" "vs.wasm.backend" "vs.wasm.encode"])

(def ^:private diff-part-size
  "rows a part process checks: each row's definition is translated with its callees and run up to 20 times on both
   sides, and a compiled program frees only what an atom's write replaces (census-part)"
  64)

(defn- record-entry
  "{:name :type :source} of the record in directory dd of namespace directory nd: its type unit 1's `type 1 <type>`,
   read, or nil when it has none"
  [rd nd dd]
  (let [t (fs/read-text (str rd "/" nd "/" dd "/record"))
        ls (if (some? t) (str/split-lines t) [])
        field (fn [k] (some (fn [l] (when (str/starts-with? l (str k " ")) (subs l (inc (count k))))) ls))
        ty (field "type")
        sp (when (some? ty) (str/index-of ty " "))]
    (when (some? (field "name"))
      {:name (field "name") :source (field "source")
       :type (when (some? sp) (try (read-string (subs ty (inc sp))) (catch :default _ nil)))})))

(defn- marked-source?
  "does the source at path (under root) carry the language marker in its ns form (read up to its first :require).
   The marker's text is built at run time: no source file spells it (UN §4, un_no_marker_test)"
  [root path]
  (let [text (or (fs/read-text (str root "/" path)) "")
        p (str/index-of text "(ns ")]
    (if (nil? p)
      false
      (let [q (or (str/index-of text "(:require" p) (min (count text) (+ p 65536)))]
        (str/includes? (subs text p q) (str ":vs" "/lang true"))))))

(defn- ns-rows
  "the rows of a namespace directory's records: {:defs n :unmapped u :rows [row …]}, a row for each definition whose
   unit-1 type gives every parameter an input kind (vs.vsm.check/def-row), :marked when its source carries the
   language marker (marked-source?)"
  [root rd nd]
  (let [es (vec (keep (fn [dd] (record-entry rd nd dd)) (record-dirs rd nd)))
        marks (atom {})
        marked? (fn [src] (if (contains? @marks src)
                            (get @marks src)
                            (let [m (and (some? src) (marked-source? root src))] (swap! marks assoc src m) m)))
        rows (vec (keep (fn [e] (chk/def-row (:name e) (:type e) (marked? (:source e)))) es))]
    {:defs (count es) :unmapped (- (count es) (count rows)) :rows rows}))

(defn- driver-key
  "the key of a part program: its text, the text of every vs.vsm source it links, and the stat signatures of the pair
   it is linked against and of the engine that builds it, so an edit of the model or a new pair compiles it again. A
   key of its text alone reused the program linked against the translator before a97ce23faf (MEASURED 2026-12-17,
   12:54-12:59 PM ET: the namespace's parts ran in 664 ms and read its :stale-record no-claims unchanged)"
  [root src]
  (let [vd (str root "/src/vs/vsm")]
    (crypto/sha256-hex
     (str src
          (apply str (map (fn [nm] (str "\n;; " nm "\n" (or (fs/read-text (str vd "/" nm)) "")))
                          (sort (or (fs/list-names vd) []))))
          (apply str (map (fn [p] (str "\n;; " p " " (fs/stat-sig (str root "/" p))))
                          ["src/vs/kernel/wasm/valuescript.wasm" "src/vs/kernel/wasm/valuescript-core.wasm"
                           "src/engine/aot/out/vs-aot"]))))))

(defn- driver-for
  "the namespace's part program (vs.vsm.check/corpus-driver-source), under <cache home>/vs/prove/<driver-key>/,
   compiled there once (`<tree>/bin/vs compile`, VS_SOURCEMAP=0) and built native once (`vs-aot --build`), a file
   `built` marking both done: {:wasm :names} or {:failed <the step> :tail <its last lines>}"
  [root rows]
  (let [src (chk/corpus-driver-source rows)
        dir (str (cache-home) "/vs/prove/" (subs (driver-key root src) 0 16))
        drv (str dir "/vsm_corpus_driver.vs")
        wasm (str dir "/vsm_corpus_driver.wasm")
        names (str dir "/vsm_corpus_driver.names")
        built (str dir "/built")
        tail (fn [r] (str/join " | " (take-last 6 (str/split-lines (str (or (:out r) "") "\n" (or (:err r) ""))))))
        opts {:in :null :out :capture :err :capture :env {"VS_SOURCEMAP" "0"}}]
    (when-not (and (fs/mkdirs dir) (fs/write-file drv src))
      (throw (ex-info (str "cannot write " drv) {})))
    (if (fs/file? built)
      {:wasm wasm :names names}
      (let [t0 (System/currentTimeMillis)
            c (h/proc-run [(str root "/bin/vs") "compile" drv "-o" wasm] opts)]
        (if-not (and (= 0 (:exit c)) (fs/file? wasm))
          {:failed "compile" :tail (tail c)}
          (let [b (h/proc-run [(str root "/src/engine/aot/out/vs-aot") "--build" wasm] opts)]
            (if-not (= 0 (:exit b))
              {:failed "build" :tail (tail b)}
              (do (fs/write-file built "")
                  (errln "diff-corpus: " (count rows) " rows, the program " drv " compiled and built in "
                         (- (System/currentTimeMillis) t0) " ms")
                  {:wasm wasm :names names}))))))))

(def ^:private diff-zero
  (merge (zipmap chk/part-keys (repeat 0)) {:model-bugs [] :cost-bugs [] :no-claims {}}))

(defn- diff-merge [a b]
  (merge (merge-with + (select-keys a chk/part-keys) (select-keys b chk/part-keys))
         {:model-bugs (into (:model-bugs a) (:model-bugs b))
          :cost-bugs (into (:cost-bugs a) (:cost-bugs b))
          :no-claims (merge-with + (:no-claims a) (:no-claims b))}))

(defn- unanswered
  "n rows no process answered: each a :resource call, its detail named"
  [n detail]
  (merge diff-zero {:rows n :calls n :resource n :no-claims {detail n}}))

(def ^:private diff-jobs
  "part processes run at once (VS_PROVE_JOBS, else 3): a part runs on one core, and serially the corpus did not fit a
   two-hour job (MEASURED 2026-12-17, 1:05-1:13 PM ET: vs.reader's 113 rows took 500 s, 149 s of it the program's
   compile and build, one part at a time on a box of 4 cores)"
  (let [v (System/getenv "VS_PROVE_JOBS")
        n (when (some? v) (parse-long v))]
    (if (and (some? n) (pos? n)) n 3)))

(defn- part-answer
  "a part process's summary (its `VSM-DIFF-PART: ` line, read), or nil when it exited otherwise or gave none"
  [r]
  (let [l (some (fn [l] (when (str/starts-with? l "VSM-DIFF-PART: ") l)) (str/split-lines (or (:out r) "")))]
    (when (and (= 0 (:exit r)) (some? l)) (read-string (subs l 15)))))

(defn- diff-run-parts
  "the differential of the program's rows [0, total), in parts of diff-part-size rows, diff-jobs processes at once (a
   part's words <tree> <from> <n>). A part whose process gives no line is split in two and both halves queued; one row
   that still gives none is counted a :resource no-answer (its exit and last line of stderr here)"
  [root d total]
  (let [argv0 [(str root "/src/engine/aot/out/vs-aot") "--names" (:names d) "--dir" "/::/" (:wasm d) root]
        opts {:in :null :out :capture :err :capture :env {"VS_SOURCEMAP" "0"}}]
    (loop [queue (vec (map (fn [from] [from (min diff-part-size (- total from))]) (range 0 total diff-part-size)))
           running {}
           acc diff-zero]
      (cond
        (and (seq queue) (< (count running) diff-jobs))
        (let [[from n] (first queue)
              id (h/proc-spawn (conj argv0 (str from) (str n)) opts)]
          (recur (subvec queue 1) (assoc running id [from n]) acc))
        (seq running)
        (let [r (h/proc-wait nil)
              part (get running (:id r))
              running (dissoc running (:id r))
              a (when (some? part) (part-answer r))]
          (cond (nil? part) (recur queue running acc)
                (some? a) (recur queue running (diff-merge acc a))
                (> (nth part 1) 1) (let [[from n] part
                                         h (quot n 2)]
                                     (recur (conj queue [from h] [(+ from h) (- n h)]) running acc))
                :else (do (errln "diff-corpus: row " (nth part 0) " of " (:wasm d) ": its process exited " (:exit r)
                                 ", " (last (str/split-lines (or (:err r) ""))))
                          (recur queue running (diff-merge acc (unanswered 1 "no-answer"))))))
        :else acc))))

(defn- diff-rows
  "the differential of a namespace's rows: its program built (driver-for), then run (diff-run-parts). A program that
   does not build is split in two and each half built, down to one row, which is counted a :resource `no-program` (the
   failing step and its last lines here)"
  [root rows]
  (if (empty? rows)
    diff-zero
    (let [d (driver-for root rows)]
      (cond (nil? (:failed d)) (diff-run-parts root d (count rows))
            (> (count rows) 1)
            (let [h (quot (count rows) 2)]
              (errln "diff-corpus: the program of " (count rows) " rows failed its " (:failed d) " (" (:tail d)
                     "), split in two")
              (diff-merge (diff-rows root (subvec rows 0 h)) (diff-rows root (subvec rows h))))
            :else (do (errln "diff-corpus: " (:def (first rows)) " has no program: its " (:failed d) " failed, " (:tail d))
                      (unanswered 1 "no-program"))))))

(defn- ns-word
  "a namespace word of --diff-corpus: `<ns>`, all its rows, or `<ns>@<from>-<to>`, its rows from index from up to (not
   including) to → {:ns :dir :label :from :to} (:to nil for all); a word otherwise spelled is refused (ex-info)"
  [w]
  (let [at (str/index-of w "@")]
    (if (nil? at)
      {:ns w :dir (dir-name w) :label (dir-name w) :from 0 :to nil}
      (let [r (subs w (inc at))
            dash (str/index-of r "-")
            from (when (some? dash) (parse-long (subs r 0 dash)))
            to (when (some? dash) (parse-long (subs r (inc dash))))]
        (when-not (and (some? from) (some? to) (<= 0 from to))
          (throw (ex-info (str "diff-corpus: " w " is not <ns>@<from>-<to> with 0 <= from <= to") {})))
        {:ns (subs w 0 at) :dir (dir-name (subs w 0 at)) :label (str (dir-name (subs w 0 at)) "@" from "-" to)
         :from from :to to}))))

(defn- word-rows
  "a namespace's rows (ns-rows) cut to a word's slice (ns-word): its defs and unmapped kept only when the slice starts
   at 0, so the slices that cover a namespace add up to it"
  [nr w]
  (let [rows (:rows nr)
        n (count rows)
        to (if (nil? (:to w)) n (min n (:to w)))
        from (min (:from w) to)]
    (if (= 0 from)
      (assoc nr :rows (subvec rows 0 to))
      {:defs 0 :unmapped 0 :rows (subvec rows from to)})))

(defn- diff-corpus
  "`--diff-corpus [<ns>[@<from>-<to>] …]`: the differential over the recorded definitions of the namespaces named (the
   thirteen corpus namespaces when none is), or over a slice of a namespace's rows (ns-word), a program a word
   (driver-for). Each word's bugs are printed when it ends (and its line and its ten most frequent no-claims on stderr),
   so a run stopped part-way keeps them; the totals last"
  [root nss]
  (let [rd (str root "/records")]
    (when-not (fs/directory? rd)
      (throw (ex-info (str "no records/ in the tree " root) {})))
    (let [t0 (System/currentTimeMillis)
          words (mapv ns-word (if (empty? nss) corpus-namespaces nss))
          c (reduce (fn [acc w]
                      (let [t1 (System/currentTimeMillis)
                            nd (:label w)
                            nr (word-rows (ns-rows root rd (:dir w)) w)
                            cn (merge (diff-rows root (:rows nr)) (select-keys nr [:defs :unmapped]))]
                        (doseq [b (:model-bugs cn)] (println "model-bug" (pr-str b)))
                        (doseq [b (:cost-bugs cn)] (println "cost-bug" (pr-str b)))
                        (errln "diff-corpus: " nd " defs " (:defs cn) " rows " (:rows cn) " " (chk/verdict-line cn)
                               " " (chk/unit-n-line cn) ", " (- (System/currentTimeMillis) t1) " ms")
                        (doseq [kv (take 10 (sort-by (fn [kv] (- (val kv))) (:no-claims cn)))]
                          (errln "diff-corpus: " nd " no-claim " (val kv) " " (key kv)))
                        (merge (diff-merge acc cn) {:defs (+ (:defs acc) (:defs cn)) :unmapped (+ (:unmapped acc) (:unmapped cn))})))
                    (merge diff-zero {:defs 0 :unmapped 0})
                    words)]
      (doseq [kv (sort-by (fn [kv] (- (val kv))) (:no-claims c))] (println "no-claim" (val kv) (key kv)))
      (println (str "VSM-ROWS: defs " (:defs c) " rows " (:rows c) " unmapped " (:unmapped c)))
      (println (chk/verdict-line c))
      (println (chk/unit-n-line c))
      (errln "diff-corpus: " (count words) " words, " (- (System/currentTimeMillis) t0) " ms")
      (if (and (= 0 (:model-bug c)) (= 0 (:cost-bug c)) (pos? (:agree c))) 0 1))))

(defn- run [args]
  (let [[root & words] args
        go (fn [f] (try (f) (catch :default e (errln (ex-message e)) 1)))]
    (cond
      (empty? words) (go prove)
      (and (= "--diff" (first words)) (= 2 (count words))) (go (fn [] (diff root (second words))))
      (= "--census" (first words)) (go (fn [] (census root (vec (rest words)))))
      (and (= "--census-part" (first words)) (= 4 (count words)))
      (go (fn [] (census-part root (nth words 1) (parse-long (nth words 2)) (parse-long (nth words 3)))))
      (= "--diff-corpus" (first words)) (go (fn [] (diff-corpus root (vec (rest words)))))
      :else (usage!))))

(System/exit (run (vec *command-line-args*)))
