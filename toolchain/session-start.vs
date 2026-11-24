(ns vs.tool.session-start
  "session-start — the build side of THE SESSION's start, from records (vs.toolchain.session; the port of
   toolchain/session-start.py's partition, caches and harvest — build-as-library item 8, BUILD-CUTOVER C9). Run
   compiled, with `/` preopened as `/` (absolute paths):

     session-start --root <dir> [opts] prepare
         PARTITION the startup set (every record of --ns, default vs.core) against the current sources by the records
         rules — installable, drop-hc (the template's member serves it), stale with its reason — and select the install
         bundle for the fresh set from the cache by its key, built here (vs.toolchain.records bundle) when absent; print
         the plan as JSON (session-start.py's `--no-cwasm prepare`, byte for byte but for total_s and the bundle's
         temporary name). Starts nothing.
     session-start --root <dir> [opts] harvest <path>=<logical>…
         THE LANE LOOP (session-start.py `--no-cwasm harvest`): refuse an eve-closure source, a file that defines a name
         twice or has no ns form; add every file the stamps' closure reaches (HARVEST-CLOSURE); select the bundle; lay
         out the work dir (the bundle as bundle.vsrb, each file under its base name); spawn THE SESSION as
         session-start.py does (`wasmtime run <flags> --dir <work>::/ [--wt] <builder> session [--word…] session.vs`)
         through vs.host's proc family, its request stream (`inst bundle.vsrb`, per file `eval` of its ns form and
         `load` of its base name, `dump`) on stdin and its rows into <work>/session.out; keep the rows session-start.py
         keeps (<work>/harvest.rows); refuse on any E row (a mint requires 0, the first ten printed); else records
         write · stamps · check in-process (vs.toolchain.records) and the HARVEST line. The work dir is removed unless
         --work or --keep-work names it kept.

   Options: --builder <wasm> (default <root>/vs/src/vs/kernel/wasm/valuescript.wasm) · --records <dir> (default
   <root>/vs/records) · --ns <ns> (repeatable) · --cache <dir> (else VS_SESSION_CACHE, XDG_CACHE_HOME/vs-session,
   HOME/.cache/vs-session) · --work <dir> (else <cache>/work/work-<ms>) · --keep-work · --word <w> (repeatable: a
   posture word of the session) · --wt <words> (wasmtime flags) · --no-cwasm (accepted; the builder's .wasm always
   runs: THE IMAGE, its precompiled form, is looked up by scripts/wasm-image, not ported). <root> is the layout root
   holding vs/ (session-start.py's REPO). Run under a host that serves vs.host's :proc family:
   `vs-aot --host --dir /::/ session-start.wasm …`.

   NOT HERE: the exec / serve modes (an interactive session) and THE IMAGE lookup. Exit 0 · 1 refused (the reason on
   stderr) or the records check stale · 2 usage." {:vs/lang true}
  (:require [vs.toolchain.session :as s]
            [vs.toolchain.records :as records]
            [vs.host :as host]))

(defn- err [& xs] (binding [*out* *err*] (println (apply str xs))))

(defn- die
  "refuses: throws the message and the exit code to the one catch at the bottom, which prints and exits"
  [code & xs]
  (throw (ex-info (apply str xs) {:exit code})))

(defn- usage [] (die 2 "usage: session-start --root <dir> [--builder w] [--records d] [--ns n]… [--cache d] [--work d] [--keep-work] [--word w]… [--wt words] prepare | harvest <path>=<logical>…"))

(def value-opts #{"root" "builder" "records" "ns" "cache" "work" "word" "wt"})

(def flag-opts #{"no-cwasm" "keep-work" "quiet"})

(defn- parse-args
  "{:opts {k v | k [v …] for ns} :pos [positional …]}: --k v, --k=v, flags; nil on an unknown option"
  [args]
  (loop [as args opts {} pos []]
    (if (empty? as)
      {:opts opts :pos pos}
      (let [a (first as)]
        (if (and (s/starts? a "--") (> (count a) 2))
          (let [body (subs a 2)
                eq (loop [i 0] (cond (>= i (count body)) -1 (= (.charCodeAt body i) 61) i :else (recur (inc i))))
                k (if (>= eq 0) (subs body 0 eq) body)]
            (cond
              (contains? flag-opts k) (recur (rest as) (assoc opts k true) pos)
              (contains? value-opts k)
              (let [[v more] (if (>= eq 0) [(subs body (inc eq)) (rest as)] [(second as) (rest (rest as))])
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
     :word (or (get o "word") [])}))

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
        out (s/bundle-path (:cache c) (s/bundle-key tool-sha (:infos p) (:fresh p)) templates?)]
    (if (s/exists? out)
      [out false]
      (let [tmp (str out ".tmp-" (now))]
        (records/bundle (:vsdir c) (:records c) tmp tmp (:fresh p) {:templates templates?})
        (s/rename! tmp out)
        [out true]))))

(defn- prepare [c]
  (let [t0 (now)
        p (partition! c false)
        [bundle built?] (bundle! c p)]
    (println (s/json [:object
                      "image_refused" nil
                      "fresh" (count (:fresh p))
                      "stale" (count (:stale p))
                      "builtin" (count (:builtin p))
                      "stale_names" (:stale p)
                      "stale_files" (:stale-files p)
                      "stale_why" (vec (cons :object (mapcat (fn [n] [n (get (:why p) n)]) (:stale p))))
                      "bundle" bundle
                      "bundle_built" built?
                      "builder" (:builder c)
                      "builder_built" false
                      "total_s" [:seconds (- (now) t0)]]
                     1 0))))

(defn- base-name [p] (let [i (loop [i (dec (count p))] (cond (< i 0) -1 (= (.charCodeAt p i) 47) i :else (recur (dec i))))] (subs p (inc i))))

(defn- spec-parts "[path logical] of <path>=<logical>" [sp]
  (let [i (loop [i 0] (cond (>= i (count sp)) -1 (= (.charCodeAt sp i) 61) i :else (recur (inc i))))]
    (when (< i 0) (die 1 "session-start: harvest spec " sp " is not <path>=<logical>"))
    [(subs sp 0 i) (subs sp (inc i))]))

(defn- strip [t]
  (let [n (count t)
        ws? (fn [c] (or (= c 32) (<= 9 c 13) (<= 28 c 31)))
        a (loop [i 0] (if (and (< i n) (ws? (.charCodeAt t i))) (recur (inc i)) i))
        e (loop [i n] (if (and (> i a) (ws? (.charCodeAt t (dec i)))) (recur (dec i)) i))]
    (subs t a e)))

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
        specs (reduce (fn [specs src]
                        (if (some (fn [sp] (= (second (spec-parts sp)) src)) specs)
                          specs
                          (do (err "HARVEST-CLOSURE: " src " added (a definition there was built against one that recompiles)")
                              (conj specs (str (s/join (:vsdir c) src) "=" src)))))
                      (vec specs) closure-files)
        t1 (now)
        [bundle _] (bundle! c p)
        bundle-ms (- (now) t1)
        work (or (:work c) (s/join (s/join (:cache c) "work") (str "work-" (now))))
        _ (s/mkdirs! work)
        _ (spit (s/join work "bundle.vsrb") (slurp bundle))
        _ (err "START " (s/json [:object "fresh" (count (:fresh p)) "stale" (count (:stale p)) "builtin" (count (:builtin p))
                                 "partition_s" [:seconds partition-ms] "bundle_s" [:seconds bundle-ms]]
                                nil 0))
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
        ;; THE SESSION, spawned as session-start.py start_session spawns it (the builder's .wasm: --no-cwasm), the whole
        ;; request stream on its stdin and its rows into a file — no interleaving: every request is known before the first
        ;; answer, as session-start.py also sends each one whatever the last answered
        r (host/proc-run (vec (concat [(find-wasmtime) "run"] wflags ["--dir" (str work "::/")] (words (:wt c))
                                      [(:builder c) "session"] (:word c) ["session.vs"]))
                         {:in :text :in-text stream
                          :out :file :out-file (s/join work "session.out")
                          :err :file :err-file (s/join work "session.err")})
        {:keys [rows missing]} (s/answer-rows (slurp (s/join work "session.out")) reqs)
        inst (first rows)
        _ (when (and missing (empty? rows))
            (die 1 "session ended during " (first missing) " " (second missing) " (rc=" (:exit r) ")"))
        _ (when (or (some (fn [x] (s/starts? x "E")) inst) (not (some (fn [x] (s/starts? x "I")) inst)))
            (die 1 "inst refused: [" (apply str (interpose ", " (map (fn [x] (str "'" x "'")) inst)))
                 "] (session stderr in " work "/session.err)"))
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
      (let [minter (s/sha (slurp (:builder c)))
            vanames (System/getenv "RECORDS_VANAMES")
            _ (records/write (:vsdir c) work out (:records c) (conj mapping (str "--minter=" minter))
                             (when (and vanames (not= vanames "")) vanames))
            _ (records/stamps (:vsdir c) (:records c))
            report (with-out-str (records/check (:vsdir c) (:records c) nil))
            lines (s/text-lines report)
            st (count (filter (fn [l] (s/starts? l "RECORDS-STALE ")) lines))
            db (count (filter (fn [l] (s/starts? l "RECORDS-DOUBLED ")) lines))]
        (print report)
        (println (str "HARVEST: " (apply str (interpose " " (map (fn [sp] (second (spec-parts sp))) specs)))
                      " · minter " (subs minter 0 16) " · "
                      (if (and (= st 0) (= db 0)) "stale 0" (str "stale " st " doubled " db))))
        (when (and (not (:keep-work c)) (nil? (:work c))) (s/rm-tree! work))
        (when (not (and (= st 0) (= db 0))) (die 1))))))

(defn- main [args]
  (let [parsed (parse-args args)
        _ (when (nil? parsed) (usage))
        {:keys [opts pos]} parsed
        mode (first pos)]
    (cond
      (= mode "prepare") (if (= (count pos) 1) (prepare (config opts)) (usage))
      (= mode "harvest") (harvest (config opts) (vec (rest pos)))
      :else (usage))))

(let [code (try (main (vec *command-line-args*)) 0
                (catch Exception e
                  (let [m (ex-message e) x (or (:exit (ex-data e)) (:records/exit (ex-data e)))]
                    (when (and m (not= m "")) (err m))
                    (if (number? x) x 1))))]
  (when (not= code 0) (System/exit code)))
