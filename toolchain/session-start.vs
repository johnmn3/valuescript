(ns vs.tool.session-start
  "session-start — THE SESSION started from records (vs.toolchain.session; the port of toolchain/session-start.py —
   build-as-library item 8, BUILD-CUTOVER C9). Run under a host that serves vs.host's :proc family, the environment
   passed through, `/` preopened as `/` (absolute paths):
     vs-aot --host --inherit-env --dir /::/ session-start.wasm --root <dir> [opts] <mode> …

     prepare
         PARTITION the startup set (every record of --ns, default vs.core) against the current sources by the records
         rules — installable, drop-hc (the template's member serves it), stale with its reason — select the install
         bundle for the fresh set from the cache by its key (built here, vs.toolchain.records bundle, when absent) and
         the builder's image (vs.toolchain.image: looked up, made once when absent; refused, the .wasm and the
         refusal); print the plan as JSON (session-start.py's, byte for byte but for total_s and a built bundle's
         temporary name). Starts nothing.
     harvest <path>=<logical>…
         THE LANE LOOP: refuse an eve-closure source, a file that defines a name twice or has no ns form; add every file
         the stamps' closure reaches (HARVEST-CLOSURE); lay out the work dir (the bundle as bundle.vsrb, each file under
         its base name); spawn THE SESSION as session-start.py does (`wasmtime run <flags> [--allow-precompiled] --dir
         <work>::/ [--wt] <image or builder> session [--word…] session.vs`), its whole request stream (`inst
         bundle.vsrb`, per file `eval` of its ns form and `load` of its base name, `dump`) on stdin and its rows into
         <work>/session.out; keep the rows session-start.py keeps (<work>/harvest.rows); refuse on any E row (a mint
         requires 0, the first ten printed); else records write · stamps · check in-process (vs.toolchain.records)
         and the HARVEST line. --split (with --work): stop after the rows, writing <work>/harvest.write (records
         write's arguments) and <work>/harvest.specs (the logical names), and print HARVEST-ROWS; `write` and then
         `close`, each a fresh process with the same --work, finish it (toolchain/vs-build runs them so).
     write
         the split harvest's records write, from --work's harvest.rows and harvest.write.
     close
         the split harvest's stamps, records check and HARVEST line, from --work's harvest.specs and harvest.write;
         exit 1 when a record is stale or doubled.
     stamp
         a harvest round's stamps (vs-build's corpus rounds): every definition's built/ stamps against the tree's
         current records but those of the files --work's harvest.pending names (the rounds still to come), which keep
         theirs and so stay stale for their own round; prints HARVEST-STAMP. --only (harvest): harvest exactly the
         files named, adding none of the stamps' closure, and recompile --restamp's names of those files only.
     exec <cmd>…
         THE SESSION started through a pipe (vs.host/proc-open) as start_session starts it — inst, every stale file's
         forms re-presented one at a time, a file whose form answers an E row loaded whole — START on stderr, then the
         commands — eval <form> · evalfile <path> · forms <path> [n] · load <name> · stat · dump · quit — one request at
         a time, each one's rows printed as session-start.py prints them (--quiet: E, D and S rows only), the SES line.
     serve
         THE SESSION started as for exec, START on stderr, then the caller's stream through untouched until either side
         ends. One guest reads both the caller's stdin and the bridge's answers on fd 0, and a read outstanding on the
         session's stdout makes fd 0 the bridge's, so the pump alternates by the protocol the caller speaks: one whole
         request in, its answer out through the row that ends it (a header that does not parse: the rest of the input
         passed, then the output to its end).

   Options: --builder <wasm> (default <root>/vs/src/vs/kernel/wasm/valuescript.wasm) · --records <dir> (default
   <root>/vs/records) · --ns <ns> (repeatable) · --cache <dir> (else VS_SESSION_CACHE, XDG_CACHE_HOME/vs-session,
   HOME/.cache/vs-session) · --work <dir> (else <cache>/work/work-<ms>) · --keep-work · --word <w> (repeatable: a
   posture word of the session) · --wt <words> (wasmtime flags) · --no-cwasm (the builder's .wasm, no image) ·
   --aot <vs-aot> (THE SESSION on the native launcher instead of wasmtime: `<vs-aot> --dir <work>::/ <builder> session
   [--word…] session.vs`, the builder's native object found or built by vs-aot's cache law; no precompiled image, no
   --wt; BUILD-CUTOVER §5 C4) · --quiet · --split (harvest: the write and the close left to `write` and `close`). <root> is the layout root holding vs/ (session-start.py's REPO). The work dir is removed unless --work or
   --keep-work keeps it.

   Exit 0 · 1 refused (the reason on stderr), the records check stale or the session's exit not 0 (serve: the session's
   own exit code) · 2 usage or an unknown exec command."
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.session :as s]
            [vs.toolchain.records :as records]
            [vs.toolchain.image :as image]
            [vs.toolchain.session-hook :as hook]
            [vs.host :as host]))

(defn- err [& xs] (binding [*out* *err*] (println (apply str xs))))

(defn- die
  "refuses: throws the message and the exit code to the one catch at the bottom, which prints and exits"
  [code & xs]
  (throw (ex-info (apply str xs) {:exit code})))

(defn- usage [] (die 2 "usage: session-start --root <dir> [--builder w] [--records d] [--ns n]… [--cache d] [--work d] [--keep-work] [--word w]… [--wt words] [--no-cwasm] [--aot vs-aot] [--restamp names] [--quiet] [--split] prepare | harvest <path>=<logical>… | write | close | exec <cmd>… | serve"))

(def value-opts #{"root" "builder" "records" "ns" "cache" "work" "word" "wt" "aot" "restamp"})

(def flag-opts #{"no-cwasm" "keep-work" "quiet" "split" "only"})

(defn- parse-args
  "{:opts {k v | k [v …] for ns} :pos [positional …]}: --k v, --k=v, flags; nil on an unknown option"
  [args]
  (loop [as args opts {} pos []]
    (if (empty? as)
      {:opts opts :pos pos}
      (let [a (first as)]
        (if (and (s/starts? a "--") (> (count a) 2))
          (let [body (subs a 2)
                eq (loop [i 0] (cond (>= i (vs.core/byte-count body)) -1 (= (.charCodeAt body i) 61) i :else (recur (inc i))))
                k (if (>= eq 0) (vs.core/byte-subs body 0 eq) body)]
            (cond
              (contains? flag-opts k) (recur (rest as) (assoc opts k true) pos)
              (contains? value-opts k)
              (let [[v more] (if (>= eq 0) [(vs.core/byte-subs body (inc eq)) (rest as)] [(second as) (rest (rest as))])
                    _ (when (nil? v) (usage))]
                (recur more (if (contains? #{"ns" "word"} k) (update opts k (fn [x] (conj (or x []) v))) (assoc opts k v)) pos))
              :else nil))
          (recur (rest as) opts (conj pos a)))))))

(defn- cache-dir
  "--cache, else VS_SESSION_CACHE, XDG_CACHE_HOME/vs-session, HOME/.cache/vs-session — made when absent"
  [o]
  (let [x (System/getenv "XDG_CACHE_HOME") h (System/getenv "HOME")
        d (or (get o "cache") (System/getenv "VS_SESSION_CACHE") (when x (s/join x "vs-session"))
              (when h (s/join h ".cache/vs-session")))]
    (when (nil? d) (die 2 "session-start: no cache directory (--cache, VS_SESSION_CACHE, XDG_CACHE_HOME or HOME)"))
    (s/mkdirs! d)
    d))

(defn- now [] (System/currentTimeMillis))

(defn- config [o]
  (let [root (get o "root")]
    (when (nil? root) (usage))
    {:root root
     :vsdir (s/join root "vs")
     :builder (or (get o "builder") (s/join root "vs/src/vs/kernel/wasm/valuescript.wasm"))
     :records (or (get o "records") (s/join root "vs/records"))
     :ns (or (get o "ns") ["vs.core"])
     :cache (cache-dir o)
     :work (get o "work")
     :keep-work (get o "keep-work")
     :wt (or (get o "wt") "")
     :word (or (get o "word") [])
     :no-cwasm (get o "no-cwasm")
     :aot (get o "aot")
     :restamp (get o "restamp")
     :quiet (get o "quiet")
     :split (get o "split")
     :only (get o "only")}))

(def wflags ["-W" "exceptions=y" "-W" "shared-memory=y" "-W" "threads=y" "-W" "max-wasm-stack=67108864"])

(defn- words "str.split(): the whitespace-separated words of t" [t]
  (vec (remove (fn [w] (= w "")) (mapcat (fn [x] (s/split-on x 9)) (s/split-on t 32)))))

(defn- find-wasmtime
  "session-start.py find_wasmtime: wasmtime on PATH, else ~/.local/bin/wasmtime when it exists, else the bare name"
  []
  (let [path (or (System/getenv "PATH") "") home (System/getenv "HOME")
        hit (some (fn [d] (let [f (s/join (if (= d "") "." d) "wasmtime")] (when (s/exists? f) f))) (s/split-on path 58))
        local (when home (s/join home ".local/bin/wasmtime"))]
    (or hit (when (and local (s/exists? local)) local) "wasmtime")))

(defn- partition! [c closure?] (s/partition-set (:records c) (:vsdir c) (:ns c) (:cache c) closure?))

(defn- bundle!
  "[path built?] of the install bundle for the partition's fresh set (session-start.py ensure_bundle): from the cache by
   its key, else built by vs.toolchain.records bundle into <out>.tmp-<ms> (its RECORDS-BUNDLE line on stdout, as
   records.py's) and renamed into place"
  [c p]
  (let [tool-sha (s/sha (slurp (s/join (:vsdir c) "toolchain/records.py")))
        templates? (s/builder-templates? (:builder c))
        types? (s/builder-types? (:builder c))   ;; THE TYPE TABLE (U1 §2.6): tag 11 only for a boot that reads it
        limit (when types? (s/type-limit (:builder c)))   ;; … and only texts its install holds (program/leg!stext)
        out (s/bundle-path (:cache c) (s/bundle-key tool-sha (:infos p) (:fresh p) types? limit) templates? types?)]
    (if (s/exists? out)
      [out false]
      (let [tmp (str out ".tmp-" (now))]
        (records/bundle (:vsdir c) (:records c) tmp tmp (:fresh p) {:templates templates? :types types? :type-limit limit})
        (s/rename! tmp out)
        [out true]))))

(defn- last-line [t] (last (remove (fn [l] (= l "")) (s/text-lines (or t "")))))

;; THE DIGEST MEMO: a file's sha256 is taken once in this process, kept by its stat (device, inode, size, mtime). A
;; compiled program gives no read back, and the harvest that first meets a builder read it whole four times (the image
;; lookup, the image's key, the lookup after the make, the minter) and its image twice (the key, THE CHECK). MEASURED
;; 2026-12-19 5:29 AM ET (builder a110cc08e1293196, 49,905,179 B, its image 231,526,048 B, this program compiled by that
;; builder): the round's session ended clean (0 E rows, harvest.rows written) and the tool died `out of memory: no memory
;; left in the slab, building a runtime block` at the minter's read. The same builder read alone in a loop: 38 reads
;; fit, the 39th died so.
(def ^:private shas (atom {}))

(defn- file-sha [p]
  (let [k (str p "|" (image/stat-key p)) h (get @shas k)]
    (if h h (let [d (s/sha (slurp p))] (swap! shas assoc k d) d))))

(defn- builder!
  "[path built? refused] — session-start.py ensure_builder_cwasm: the builder's precompiled image from THE IMAGE cache
   (vs.toolchain.image lookup); absent, made here once (image make!) and looked up again; refused or unbuildable, the
   builder's .wasm with the refusal. --no-cwasm: the .wasm, nothing looked up"
  [c]
  (if (or (:no-cwasm c) (:aot c))
    [(:builder c) false nil]
    (let [b (:builder c) r (image/lookup b file-sha nil)]
      (case (:rc r)
        0 [(:path r) false nil]
        2 [b false (:why r)]
        (let [m (image/make! b (file-sha b))]
          (if (:path m)
            (let [r (image/lookup b file-sha (:image m))]
              (case (:rc r) 0 [(:path r) true nil] 2 [b false (:why r)] [b false nil]))
            [b false (str "IMAGE-UNBUILT: " (or (last-line (:error m)) "wasmtime compile failed"))]))))))

(defn- session-argv
  "session-start.py start_session's command: wasmtime run <flags> [--allow-precompiled] --dir <work>::/ [--wt]
   <builder or image> session [--word…] session.vs — under --aot the native launcher's: <vs-aot> --dir <work>::/
   <builder> session [--word…] session.vs"
  [c work builder-path]
  (if-let [aot (:aot c)]
    (vec (concat [aot "--dir" (str work "::/") builder-path "session"] (:word c) ["session.vs"]))
    (vec (concat [(find-wasmtime) "run"] wflags (if (not= builder-path (:builder c)) ["--allow-precompiled"] [])
               ["--dir" (str work "::/")] (words (:wt c)) [builder-path "session"] (:word c) ["session.vs"]))))

(defn- run-session!
  "THE SESSION run once over a whole request stream (no interleaving): stdin the stream, stdout into <work>/session.out,
   stderr into <work>/session.err -> [proc-run's map, the stdout bytes]"
  [argv work stream]
  (let [r (host/proc-run argv {:in :text :in-text stream
                               :out :file :out-file (s/join work "session.out")
                               :err :file :err-file (s/join work "session.err")})]
    [r (slurp (s/join work "session.out"))]))

(defn- inst-refused? [inst] (or (some (fn [x] (s/starts? x "E")) inst) (not (some (fn [x] (s/starts? x "I")) inst))))

(defn- refuse-inst [inst work]
  (die 1 "inst refused: [" (apply str (interpose ", " (map (fn [x] (str "'" x "'")) inst)))
       "] (session stderr in " work "/session.err)"))

(defn- prepare [c]
  (let [t0 (now)
        p (partition! c false)
        [bundle built?] (bundle! c p)
        [bpath bbuilt refused] (builder! c)]
    (println (s/json [:object
                      "image_refused" refused
                      "fresh" (count (:fresh p))
                      "stale" (count (:stale p))
                      "builtin" (count (:builtin p))
                      "stale_names" (:stale p)
                      "stale_files" (:stale-files p)
                      "stale_why" (vec (cons :object (mapcat (fn [n] [n (get (:why p) n)]) (:stale p))))
                      "bundle" bundle
                      "bundle_built" built?
                      "builder" bpath
                      "builder_built" bbuilt
                      "total_s" [:seconds (- (now) t0)]]
                     1 0))))

(defn- base-name [p] (let [i (loop [i (dec (vs.core/byte-count p))] (cond (< i 0) -1 (= (.charCodeAt p i) 47) i :else (recur (dec i))))] (vs.core/byte-subs p (inc i))))

(defn- spec-parts "[path logical] of <path>=<logical>" [sp]
  (let [i (loop [i 0] (cond (>= i (vs.core/byte-count sp)) -1 (= (.charCodeAt sp i) 61) i :else (recur (inc i))))]
    (when (< i 0) (die 1 "session-start: harvest spec " sp " is not <path>=<logical>"))
    [(vs.core/byte-subs sp 0 i) (vs.core/byte-subs sp (inc i))]))

(defn- strip [t]
  (let [n (vs.core/byte-count t)
        ws? (fn [c] (or (= c 32) (<= 9 c 13) (<= 28 c 31)))
        a (loop [i 0] (if (and (< i n) (ws? (.charCodeAt t i))) (recur (inc i)) i))
        e (loop [i n] (if (and (> i a) (ws? (.charCodeAt t (dec i)))) (recur (dec i)) i))]
    (vs.core/byte-subs t a e)))

;; THE RESTAMP: a record whose source and stamps stand but whose minter the records check cannot verify (another
;; builder's, with no record of its file showing that builder reproducing the builder of record's output) is installed
;; from the bundle like any fresh record, so the harvest never compiled it and never wrote it: its minter line never
;; gained the builder of record as a cutoff and the check kept reading it stale. MEASURED 2026-12-10 4:43 PM ET
;; (collation landing, builder of record fcd4192b): the harvest re-stamped the 44 such records of analyzer, macros,
;; reader, jit_wasm and encode (recompiled whole: only vs.core is installed) and left all 50 of core.vs untouched
;; (stale 50). --restamp <file> names them, one a line: each leaves the fresh set and is compiled from its form, so the
;; write keeps its old minter with this builder as a cutoff when its output is byte-equal. Its dependents are not
;; added: they are built against its digest, which a byte-equal re-mint does not change, and the check after the
;; write reads them by it.
(defn- restamp [p file srcs root]
  (if (nil? file)
    p
    (let [names (set (remove (fn [l] (= l "")) (map strip (s/split-on (slurp file) 10))))
          ;; under --only (srcs, the round's logical names) a name of a later round's file stays fresh: its round
          ;; recompiles it, and until then it is installed from the bundle as the rounds before it need it
          mine? (fn [n] (or (nil? srcs)
                            (let [raw (slurp (s/join (s/join root (records/def-rel n)) "record"))]
                              (and (some? raw) (contains? srcs (:source (records/read-record raw)))))))
          moved (vec (filter (fn [n] (and (contains? names n) (mine? n))) (:fresh p)))]
      (when (seq moved) (err "HARVEST-RESTAMP: " (count moved) " installed definitions recompiled for their minter line"))
      (if (empty? moved)
        p
        (assoc p :fresh (vec (remove (fn [n] (contains? names n)) (:fresh p))) :stale (into (vec (:stale p)) moved))))))

(defn- write-tail!
  "the harvest's records write: <work>/harvest.rows into --records, each load's records under its
   <id>=<logical>:<base> argument and the minter's --minter= (wargs, records write's arguments; RECORDS_VANAMES the
   rest-arm names file)"
  [c work wargs]
  (let [vanames (System/getenv "RECORDS_VANAMES")]
    (records/write (:vsdir c) work (s/join work "harvest.rows") (:records c) wargs
                   (when (and vanames (not= vanames "")) vanames))))

(defn- close-tail!
  "the harvest's close: every definition's stamps, the records check printed, the HARVEST line over the logical names;
   the work dir removed unless kept -> dies 1 when a record is stale or doubled"
  [c work logicals minter]
  (records/stamps (:vsdir c) (:records c))
  (let [report (with-out-str (records/check (:vsdir c) (:records c) nil))
        lines (s/text-lines report)
        st (count (filter (fn [l] (s/starts? l "RECORDS-STALE ")) lines))
        db (count (filter (fn [l] (s/starts? l "RECORDS-DOUBLED ")) lines))]
    (print report)
    (println (str "HARVEST: " (apply str (interpose " " logicals))
                  " · minter " (subs minter 0 16) " · "
                  (if (and (= st 0) (= db 0)) "stale 0" (str "stale " st " doubled " db))))
    (when (and (not (:keep-work c)) (nil? (:work c))) (s/rm-tree! work))
    (when (not (and (= st 0) (= db 0))) (die 1))))

(defn- harvest [c specs]
  (when (empty? specs) (usage))
  (let [eve (set (remove (fn [l] (= l "")) (map strip (s/split-on (slurp (s/join (:vsdir c) "toolchain/eve-closure.txt")) 10))))
        bad (filter (fn [sp] (contains? eve (second (spec-parts sp)))) specs)
        _ (when (seq bad)
            (die 1 "harvest: " (apply str (interpose ", " (map (fn [sp] (second (spec-parts sp))) bad)))
                 " — eve-closure sources; mint them with toolchain/eve-mint (the whole closure, on the dev image), which"
                 " writes the loader flavor the install needs"))
        ;; one partition with the closure serves both the closure's files and the start (session-start.py computed it
        ;; twice; nothing is written between, so the second is the first)
        t0 (now)
        p (partition! c true)
        partition-ms (- (now) t0)
        closure-files (:stale-files p)
        p (restamp p (:restamp c) (when (:only c) (set (map (fn [sp] (second (spec-parts sp))) specs))) (:records c))
        ;; THE ROUNDS (--only, vs-build's corpus rounds): exactly the files named; the closure's other files are later
        ;; rounds' (MEASURED 2026-12-17 5:49 PM ET: one session over the collation's 2,856 stale corpus forms, every
        ;; form of 18 files, reached 31,761 of the builder's 32,768 pages and trapped at jit_wasm.vs, its 19th load)
        specs (if (:only c) (vec specs) (reduce (fn [specs src]
                        (if (some (fn [sp] (= (second (spec-parts sp)) src)) specs)
                          specs
                          (do (err "HARVEST-CLOSURE: " src " added (a definition there was built against one that recompiles)")
                              (conj specs (str (s/join (:vsdir c) src) "=" src)))))
                      (vec specs) closure-files))
        t1 (now)
        [bundle _] (bundle! c p)
        bundle-ms (- (now) t1)
        work (or (:work c) (s/join (s/join (:cache c) "work") (str "work-" (now))))
        _ (s/mkdirs! work)
        _ (spit (s/join work "bundle.vsrb") (slurp bundle))
        files (mapv (fn [sp]
                      (let [[path logical] (spec-parts sp)
                            base (base-name path)
                            raw (slurp path)
                            _ (spit (s/join work base) raw)
                            forms (s/split-forms-text (s/universal-newlines raw))
                            dup (s/duplicate-defs forms)
                            _ (when (seq dup)
                                (die 1 "harvest: " path " defines a name twice — "
                                     (apply str (interpose "; " (map (fn [[nm ix]] (str nm " at forms " (apply str (interpose ", " ix)))) dup)))))
                            ns (s/ns-form forms)
                            _ (when (nil? ns) (die 1 "harvest: " path " has no (ns …) form"))]
                        [base ns logical]))
                    specs)
        [stream mapping reqs] (s/harvest-requests files)
        _ (spit (s/join work "requests") stream)
        ;; THE SESSION, spawned as session-start.py start_session spawns it, the whole request stream on its stdin and its
        ;; rows into a file — no interleaving: every request is known before the first answer, as session-start.py also
        ;; sends each one whatever the last answered
        [bpath _ _] (builder! c)
        [r sout] (run-session! (session-argv c work bpath) work stream)
        {:keys [rows missing]} (s/answer-rows sout reqs)
        inst (first rows)
        _ (when (and missing (empty? rows))
            (die 1 "session ended during " (first missing) " " (second missing) " (rc=" (:exit r) ")"))
        _ (when (inst-refused? inst) (refuse-inst inst work))
        _ (err "START " (s/json [:object "fresh" (count (:fresh p)) "stale" (count (:stale p)) "builtin" (count (:builtin p))
                                 "partition_s" [:seconds partition-ms] "bundle_s" [:seconds bundle-ms]]
                                nil 0))
        _ (when missing (die 1 "session ended during " (first missing) " " (second missing) " (rc=" (:exit r) ")"))
        kept (vec (apply concat (rest rows)))
        out (s/join work "harvest.rows")
        _ (spit out (str (apply str (interpose "\n" kept)) "\n"))
        errs (s/e-rows kept)]
    (if (seq errs)
      (do (doseq [x (take 10 errs)] (println x))
          (println (str "HARVEST: REFUSED · " (count errs) " E rows (a mint requires 0) · rows " out))
          (die 1))
      (let [minter (file-sha (:builder c))
            logicals (mapv (fn [sp] (second (spec-parts sp))) specs)
            wargs (conj mapping (str "--minter=" minter))]
        (if (:split c)
          ;; THE SPLIT HARVEST: what the tail reads is on disk (the rows, the work dir), so the write and the close each
          ;; run in a fresh process of this tool (`write`, `close`): a compiled program frees only what an atom's write
          ;; replaces, and one process over every phase ran out of the slab. MEASURED 2026-12-14 (unit N's L1 pair,
          ;; 22,987 definitions): the harvest died `out of memory: no memory left in the slab` in its check, after
          ;; RECORDS-WRITE (5,923 units) and RECORDS-STAMPS; the same stamps and check alone took 51 → 178 → 586 of the
          ;; slab's 2,046 1 MB regions and read stale 0 · doubled 0
          (do (spit (s/join work "harvest.write") (str (apply str (interpose "\n" wargs)) "\n"))
              (spit (s/join work "harvest.specs") (str (apply str (interpose "\n" logicals)) "\n"))
              (println (str "HARVEST-ROWS: " (count kept) " rows · " out " · then `write` and `close` with this --work")))
          (do (write-tail! c work wargs)
              (close-tail! c work logicals minter)))))))

(defn- split-lines
  "the non-empty lines of <work>/<name>, written by harvest --split -> dies 2 without --work, 1 when the file is absent"
  [c mode name]
  (let [w (:work c)]
    (when (nil? w) (die 2 "session-start " mode ": --work <dir> is required (the work dir of harvest --split)"))
    (let [f (s/join w name)]
      (when (not (s/exists? f)) (die 1 "session-start " mode ": no " f " (run harvest --split with this --work first)"))
      (vec (remove (fn [l] (= l "")) (s/split-on (slurp f) 10))))))

(defn- split-minter [wargs]
  (let [m (first (filter (fn [a] (s/starts? a "--minter=")) wargs))]
    (if m (subs m 9) (die 1 "session-start: harvest.write names no --minter="))))

(defn- write-mode
  "write: the split harvest's records write, from <work>/harvest.rows and <work>/harvest.write"
  [c]
  (write-tail! c (:work c) (split-lines c "write" "harvest.write")))

(defn- close-mode
  "close: the split harvest's stamps, records check and HARVEST line (<work>/harvest.specs, the minter of
   <work>/harvest.write) -> dies 1 when a record is stale or doubled"
  [c]
  (close-tail! c (:work c) (split-lines c "close" "harvest.specs") (split-minter (split-lines c "close" "harvest.write"))))

(defn- stamp-mode
  "stamp: a round's stamps — every definition's but those whose source <work>/harvest.pending names"
  [c]
  (let [pending (set (split-lines c "stamp" "harvest.pending"))
        names (vec (keep (fn [[_ _ raw]] (let [r (records/read-record raw)] (when-not (contains? pending (:source r)) (:name r))))
                         (records/all-defs (:records c))))]
    (records/stamp-all (:vsdir c) (:records c) names)
    (println (str "HARVEST-STAMP: " (count names) " definitions stamped · " (count pending) " files pending"))))

(defn- exec-requests
  "the user's commands as [op payload] requests (session-start.py mode_exec's verbs): eval <form> · evalfile <path> ·
   forms <path> [n] (its top-level forms as ses.py splits its text, the first n) · load <name> · stat · dump · quit;
   [requests unknown-command-or-nil]"
  [cmds]
  (loop [i 0 out []]
    (if (>= i (count cmds))
      [out nil]
      (let [c (get cmds i) a (get cmds (inc i))]
        (cond
          (and (= c "eval") a) (recur (+ i 2) (conj out ["eval" a]))
          (and (= c "evalfile") a) (recur (+ i 2) (conj out ["eval" (slurp a)]))
          (and (= c "forms") a)
          (let [fs (s/split-forms-text (s/universal-newlines (slurp a)))
                k (get cmds (+ i 2))
                digit? (and k (> (vs.core/byte-count k) 0) (every? (fn [j] (<= 48 (vs.core/rt-str-byte-at k j) 57)) (range (vs.core/byte-count k))))
                n (if digit? (min (count fs) (reduce (fn [v j] (+ (* 10 v) (- (vs.core/rt-str-byte-at k j) 48))) 0 (range (vs.core/byte-count k)))) (count fs))]
            (recur (+ i (if digit? 3 2)) (into out (map (fn [f] ["eval" f]) (take n fs)))))
          (and (= c "load") a) (recur (+ i 2) (conj out ["load" a]))
          (contains? #{"stat" "dump" "quit"} c) (recur (inc i) (conj out [c ""]))
          :else [out c])))))

(defn- v-name
  "the name a V row compiled (session-start.py: r.split(None, 7) — seven fields, then the rest from its first
   non-space byte — the rest when it starts #'), or nil"
  [r]
  (let [n (vs.core/byte-count r)
        ws? (fn [i] (let [c (vs.core/rt-str-byte-at r i)] (or (= c 32) (<= 9 c 13))))
        skip (fn [i] (loop [i i] (if (and (< i n) (ws? i)) (recur (inc i)) i)))
        field-end (fn [i] (loop [i i] (if (and (< i n) (not (ws? i))) (recur (inc i)) i)))
        p (loop [k 0 i (skip 0)] (cond (= k 7) i (>= i n) nil :else (recur (inc k) (skip (field-end i)))))]
    (when (and p (< p n))
      (let [x (vs.core/byte-subs r p)] (when (s/starts? x "#'") (subs x 2))))))

(defn- latin1-utf8
  "row as session-start.py prints it: read as latin-1, written to a UTF-8 stdout — each byte from 0x80 its two-byte
   UTF-8 form"
  [row]
  (if (not (some (fn [i] (>= (vs.core/rt-str-byte-at row i) 128)) (range (vs.core/byte-count row))))
    row
    (b/join-bytes (vec (map (fn [i] (let [c (vs.core/rt-str-byte-at row i)]
                                      (if (< c 128) (vs.core/byte-subs row i (inc i))
                                          (b/join-bytes [(s/byte-string (+ 192 (quot c 64))) (s/byte-string (+ 128 (rem c 64)))]))))
                            (range (vs.core/byte-count row)))))))

(defn- out-bytes!
  "writes bytes to this program's stdout as they are"
  [x]
  (when (pos? (count x)) (print x)))

(defn- ses-chunk!
  "the next bytes of the session's stdout (handle h), nil at its end"
  [h]
  (let [x (host/net-read h 65536 :b64)] (when (some? x) (s/b64-decode x))))

(defn- ses-write! [h x] (host/net-write h (s/b64-encode x) :b64))

(defn- ends? [row tags rid]
  (and (> (count row) 0) (s/has-byte? tags (vs.core/rt-str-byte-at row 0) 0)
       (let [f (s/split-on row 32)] (and (> (count f) 1) (= (second f) (str rid))))))

(defn- stat-tags [c op] (if (and (= op "stat") (some #{"units"} (:word c))) "U" (s/term-tags-of op)))

(defn- ses-request!
  "one request through the pipe, its rows read back as session-start.py's Session.request reads them (a line each, its
   newline dropped, through the first row that ends it): the rows, or {:eof rows} when the output ended first. buf: an
   atom of the bytes read past the last row taken"
  [c ph buf op rid payload]
  (ses-write! (:in ph) (s/request op rid payload))
  (let [tags (stat-tags c op)]
    (loop [rows []]
      (let [b @buf i (s/index-of-byte b 10 0)]
        (if (>= i 0)
          (let [row (vs.core/byte-subs b 0 i)]
            (reset! buf (vs.core/byte-subs b (inc i)))
            (if (ends? row tags rid) (conj rows row) (recur (conj rows row))))
          (let [x (ses-chunk! (:out ph))]
            (if (nil? x)
              (if (and (pos? (count b)) (ends? b tags rid)) (do (reset! buf "") (conj rows b)) {:eof (if (pos? (count b)) (conj rows b) rows)})
              (do (swap! buf (fn [a] (b/join-bytes [a x]))) (recur rows)))))))))

(defn- stdin-chunk! [] (wasi/fd-read 0 65536))

(defn- next-request!
  "the caller's next whole request from its stdin (inb: an atom of the bytes read and not yet sent): [op rid bytes] —
   `<op> <id> <n>\\n` and its n bytes — or [nil nil bytes] for what is left at the end of input (none: \"\"), or [:raw
   nil bytes] for a header that does not parse (the bytes from it to the end of input, sent as they are)"
  [inb]
  (loop []
    (let [b @inb i (s/index-of-byte b 10 0)]
      (if (< i 0)
        (let [x (stdin-chunk!)] (if (nil? x) (do (reset! inb "") [nil nil b]) (do (swap! inb (fn [a] (b/join-bytes [a x]))) (recur))))
        (let [f (s/split-on (vs.core/byte-subs b 0 i) 32)
              n (when (= (count f) 3) (s/parse-uint (nth f 2)))]
          (if (or (nil? n) (nil? (s/parse-uint (nth f 1))))
            (loop [acc b] (let [x (stdin-chunk!)] (if (nil? x) (do (reset! inb "") [:raw nil acc]) (recur (b/join-bytes [acc x])))))
            (if (>= (vs.core/byte-count b) (+ i 1 n))
              (do (reset! inb (vs.core/byte-subs b (+ i 1 n))) [(first f) (s/parse-uint (second f)) (vs.core/byte-subs b 0 (+ i 1 n))])
              (let [x (stdin-chunk!)] (if (nil? x) (do (reset! inb "") [nil nil b]) (do (swap! inb (fn [a] (b/join-bytes [a x]))) (recur)))))))))))

(defn- pass-until!
  "passes the session's stdout through to this program's stdout as it comes — the bytes already read first — until the
   row that ends [op rid] has passed (tags nil: until the output ends); true while the output has not ended"
  [ph pend tags rid]
  (loop [pend pend]
    (let [ls (s/split-on pend 10)
          done? (when tags (some (fn [l] (ends? l tags rid)) (pop ls)))]   ; complete lines only
      (if done?
        true
        (let [x (ses-chunk! (:out ph))]
          (if (nil? x)
            false
            (do (out-bytes! x)
                ;; only the last, incomplete line is carried to the next test
                (let [all (b/join-bytes [(let [j (s/last-index-of-byte pend 10)] (if (>= j 0) (vs.core/byte-subs pend (inc j)) pend)) x])]
                  (recur all)))))))))

(defn- start-session!
  "session-start.py start_session through a pipe: partition, bundle, image, work dir; THE SESSION opened (proc-open, its
   stdin and stdout piped, its stderr into <work>/session.err); inst; every stale file's forms re-presented one at a
   time, a file whose form answers an E row loaded whole (its source copied into the work dir); START on stderr ->
   {:ph the child's handles :buf an atom of its output read past the last row taken :rid an atom of the last request id
   :req! one request, its rows (the session's end refuses) :work}"
  [c]
  (let [t0 (now)
        p (partition! c false)
        partition-ms (- (now) t0)
        t1 (now)
        [bundle bbuilt] (bundle! c p)
        bundle-ms (- (now) t1)
        t2 (now)
        [bpath built? refused] (builder! c)
        builder-ms (- (now) t2)
        plan (if (seq (:stale p)) (s/present-plan (:vsdir c) (:stale-files p) (set (:builtin p))) [])
        work (or (:work c) (s/join (s/join (:cache c) "work") (str "work-" (now))))
        _ (s/mkdirs! work)
        _ (spit (s/join work "bundle.vsrb") (slurp bundle))
        argv (session-argv c work bpath)
        ph (host/proc-open argv {:in :pipe :out :pipe :err :file :err-file (s/join work "session.err")})
        buf (atom "")
        rid (atom 0)
        req! (fn [op payload]
               (let [r (swap! rid inc) rows (ses-request! c ph buf op r payload)]
                 (if (map? rows)
                   (let [w (host/proc-wait (:id ph))]
                     (die 1 "session ended during " op " " r " (rc=" (:exit w) ")"))
                   rows)))
        t3 (now)
        inst (req! "inst" "bundle.vsrb")
        _ (when (inst-refused? inst) (refuse-inst inst work))
        inst-ms (- (now) t3)
        t4 (now)
        ;; the stale forms, as start_session presents them
        st (reduce (fn [st [src forms]]
                     (let [r (reduce (fn [st f]
                                       (let [rows (req! "eval" f)
                                             st (-> st (update :n inc) (update :rows into rows))]
                                         (if (some (fn [x] (s/starts? x "E")) rows) (reduced (assoc st :failed true)) st)))
                                     (assoc st :failed false) forms)]
                       (if (:failed r)
                         (let [dst (s/join work src)
                               _ (s/mkdirs! (vs.core/byte-subs dst 0 (s/last-index-of-byte dst 47)))
                               _ (spit dst (slurp (s/join (:vsdir c) src)))
                               rows (req! "load" src)
                               es (filter (fn [x] (s/starts? x "E")) rows)]
                           (when (seq es)
                             (die 1 "load of " src " answered errors at startup: [" (apply str (interpose ", " (map (fn [x] (str "'" x "'")) es))) "]"))
                           (-> r (update :rows into rows) (update :fallback conj src)))
                         r)))
                   {:n 0 :rows [] :fallback []} plan)
        load-ms (- (now) t4)
        prow (:rows st)
        counts (reduce (fn [[ks m] x] (if (= x "") [ks m] (let [k (subs x 0 1)] [(if (contains? m k) ks (conj ks k)) (update m k (fnil inc 0))])))
                       [[] {}] prow)
        report (vec (concat [:object "fresh" (count (:fresh p)) "stale" (count (:stale p)) "builtin" (count (:builtin p))
                             "stale_names" (:stale p) "stale_files" (:stale-files p) "partition_s" [:seconds partition-ms]
                             "bundle" bundle "bundle_built" bbuilt "bundle_s" [:seconds bundle-ms]
                             "builder" bpath "builder_built" built?]
                            (if refused ["image_refused" refused] [])
                            ["builder_s" [:seconds builder-ms] "cmd" (apply str (interpose " " argv))
                             "inst_row" (first (filter (fn [x] (s/starts? x "I")) inst)) "inst_s" [:seconds inst-ms]
                             "compile_counts" (vec (cons :object (mapcat (fn [k] [k (get (second counts) k)]) (first counts))))
                             "compiled" (vec (keep v-name (filter (fn [x] (s/starts? x "V")) prow)))
                             "presented" (:n st) "load_fallback_files" (:fallback st) "load_s" [:seconds load-ms]
                             "startup_total_s" [:seconds (- (now) t0)] "work" work]))
        _ (err "START " (s/json report nil 0))]
    {:ph ph :buf buf :rid rid :req! req! :work work :builder-path bpath}))

(defn- engine-handoff
  "§2.3's env handoff to engine B: the session's cache roots and its builder image's digest (the image's cache name is its
   content key; a bare .wasm is digested) — nil unless VS_ENGINE_B=1"
  [bpath]
  (when (= (System/getenv "VS_ENGINE_B") "1")
    (hook/open (hook/handoff-from-env (if (let [n (count bpath)] (and (> n 6) (= (subs bpath (- n 6)) ".cwasm"))) (base-name bpath) (s/sha (slurp bpath)))))))

(defn- exec-mode
  "session-start.py exec: THE SESSION started (start-session!), then the commands — eval <form> · evalfile <path> ·
   forms <path> [n] · load <name> · stat · dump · quit — one request at a time through the pipe, each one's rows
   printed as they are read (--quiet: E, D and S rows only); the session's stdin closed, the child reaped, the SES line"
  [c cmds]
  (let [{:keys [ph buf rid work builder-path]} (start-session! c)
        h (engine-handoff builder-path)
        t0 (now)
        [user unknown] (exec-requests cmds)
        ;; Session.request's own table: stat ends on its S row (the U row of `units`, unread, is printed with the next)
        cx (dissoc c :word)
        shown (reduce (fn [st [op payload]]
                        (let [r (swap! rid inc)
                              looked (when h (hook/lookups h (hook/plan! h op payload)))
                              tq (now)
                              rows (ses-request! cx ph buf op r payload)
                              eof? (map? rows)
                              rs (if eof? (:eof rows) rows)
                              st (reduce (fn [st x]
                                           (let [tag (if (= x "") "" (subs x 0 1))]
                                             (when (or (not (:quiet c)) (contains? #{"" "E" "D" "S"} tag)) (println (latin1-utf8 x)))
                                             (if (contains? #{"V" "N" "E" "C"} tag) (update st tag inc) st)))
                                         st rs)]
                          (when h (doseq [l (hook/done! h looked rs (- (now) tq))] (err l)))
                          (when (and eof? (not= op "quit"))
                            (die 1 "session ended during " op " " r " (rc=" (:exit (host/proc-wait (:id ph))) ")"))
                          (update st :requests inc)))
                      {"V" 0 "N" 0 "E" 0 "C" 0 :requests 0} user)]
    (when unknown
      (err "unknown command " unknown)
      (die 2))
    ;; stdin closed, the child reaped, then its stdout closed (session-start.py leaves the pipe open across the wait)
    (host/net-close (:in ph))
    (let [w (host/proc-wait (:id ph)) wall (- (now) t0)]
      (host/net-close (:out ph))
      (println (str "SES: requests=" (:requests shown) " V=" (get shown "V") " N=" (get shown "N") " E=" (get shown "E")
                    " C=" (get shown "C") " wall=" (let [d (quot (+ wall 50) 100)] (str (quot d 10) "." (rem d 10))) "s rc=" (:exit w)
                    (if h (let [m (hook/summary h)] (str " actions=" (:actions m) " built=" (:built m) " hit=" (:hit m) " t1=" (:t1 m) " t2=" (:t2 m) " t3=" (:t3 m) " diverged=" (:diverged m))) "")))
      (when (and (not (:keep-work c)) (nil? (:work c))) (s/rm-tree! work))
      (when (not= (:exit w) 0) (die 1)))))

(defn- serve-mode
  "session-start.py serve: THE SESSION started (start-session!), then the caller's stream through untouched until either
   side ends; the session's stdin closed, the rest of its output passed, the child reaped: its exit code. One guest reads
   both the caller's stdin and the bridge's answers on fd 0, and a read outstanding on the session's stdout makes fd 0
   the bridge's, so the pump alternates by the protocol the caller speaks: one whole request in (`<op> <id> <n>`, n
   bytes), its answer out through the row that ends it (session-start.py's table: inst I/E · stat S (U under `units`) ·
   eval load dump quit emit D · any other op its E row); after quit or dump the session's end ends the serve; a header
   that does not parse is passed with the rest of the input, then the output to its end"
  [c]
  (let [{:keys [ph buf work]} (start-session! c)
        ;; what the session wrote past the startup's last row is the caller's, first
        pend @buf
        _ (out-bytes! pend)
        inb (atom "")
        alive (loop [pend pend]
                (let [[op r x] (next-request! inb)]
                  (cond
                    (nil? op) (do (when (pos? (count x)) (ses-write! (:in ph) x)) true)
                    (= op :raw) (do (ses-write! (:in ph) x) (pass-until! ph pend nil nil))
                    :else (do (ses-write! (:in ph) x)
                              (cond (not (pass-until! ph "" (stat-tags c op) r)) false
                                    ;; the session ends after these: its exit, not the caller's input, ends the serve
                                    (contains? #{"quit" "dump"} op) true
                                    :else (recur ""))))))]
    (host/net-close (:in ph))
    (when alive (pass-until! ph "" nil nil))
    (host/net-close (:out ph))
    (let [w (host/proc-wait (:id ph))]
      (when (and (not (:keep-work c)) (nil? (:work c))) (s/rm-tree! work))
      (when (not= (:exit w) 0) (die (:exit w))))))

(defn- main [args]
  (let [parsed (parse-args args)
        _ (when (nil? parsed) (usage))
        {:keys [opts pos]} parsed
        mode (first pos)]
    (cond
      (= mode "prepare") (if (= (count pos) 1) (prepare (config opts)) (usage))
      (= mode "harvest") (harvest (config opts) (vec (rest pos)))
      (and (= mode "write") (= (count pos) 1)) (write-mode (config opts))
      (and (= mode "close") (= (count pos) 1)) (close-mode (config opts))
      (and (= mode "stamp") (= (count pos) 1)) (stamp-mode (config opts))
      (= mode "exec") (exec-mode (config opts) (vec (rest pos)))
      (and (= mode "serve") (= (count pos) 1)) (serve-mode (config opts))
      :else (usage))))

(let [code (try (main (vec *command-line-args*)) 0
                (catch Exception e
                  (let [m (ex-message e) x (or (:exit (ex-data e)) (:records/exit (ex-data e)))]
                    (when (and m (not= m "")) (err m))
                    (if (number? x) x 1))))]
  (when (not= code 0) (System/exit code)))
