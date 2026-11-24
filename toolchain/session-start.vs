(ns vs.tool.session-start
  "session-start — THE SESSION started from records (vs.toolchain.session; the port of toolchain/session-start.py —
   build-as-library item 8, BUILD-CUTOVER C9). Run under a host that serves vs.host's :proc family, the environment
   passed through, `/` preopened as `/` (absolute paths, no `..`):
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
         and the HARVEST line.
     exec <cmd>…
         THE SESSION driven in batch: inst, every stale file's forms re-presented (drop-hc names left out), then the
         commands — eval <form> · evalfile <path> · forms <path> [n] · load <name> · stat · dump · quit — as one request
         stream; each command's rows printed (--quiet: E, D and S rows only), START on stderr, the SES line. A
         re-presented form answered with an E row is refused (session-start.py then loads its file whole, on that
         answer: an interleaved pipe).

   Options: --builder <wasm> (default <root>/vs/src/vs/kernel/wasm/valuescript.wasm) · --records <dir> (default
   <root>/vs/records) · --ns <ns> (repeatable) · --cache <dir> (else VS_SESSION_CACHE, XDG_CACHE_HOME/vs-session,
   HOME/.cache/vs-session) · --work <dir> (else <cache>/work/work-<ms>) · --keep-work · --word <w> (repeatable: a
   posture word of the session) · --wt <words> (wasmtime flags) · --no-cwasm (the builder's .wasm, no image) ·
   --quiet. <root> is the layout root holding vs/ (session-start.py's REPO). The work dir is removed unless --work or
   --keep-work keeps it.

   NOT HERE: `serve` — session-start.py's proxy writes `inst` (and the stale forms) into the session's stdin and reads
   their rows off its stdout before it pumps the caller's streams through: a live stdin prefix and stdout filter, which
   vs.host's proc family (a stream in as text or a file, out to a file or inherited) does not express. Exit 0 · 1
   refused (the reason on stderr), the records check stale or the session's exit not 0 · 2 usage or an unknown exec
   command." {:vs/lang true}
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.session :as s]
            [vs.toolchain.records :as records]
            [vs.toolchain.image :as image]
            [vs.host :as host]))

(defn- err [& xs] (binding [*out* *err*] (println (apply str xs))))

(defn- die
  "refuses: throws the message and the exit code to the one catch at the bottom, which prints and exits"
  [code & xs]
  (throw (ex-info (apply str xs) {:exit code})))

(defn- usage [] (die 2 "usage: session-start --root <dir> [--builder w] [--records d] [--ns n]… [--cache d] [--work d] [--keep-work] [--word w]… [--wt words] [--no-cwasm] [--quiet] prepare | harvest <path>=<logical>… | exec <cmd>…"))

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
     :word (or (get o "word") [])
     :no-cwasm (get o "no-cwasm")
     :quiet (get o "quiet")}))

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

(defn- last-line [t] (last (remove (fn [l] (= l "")) (s/text-lines (or t "")))))

(defn- builder!
  "[path built? refused] — session-start.py ensure_builder_cwasm: the builder's precompiled image from THE IMAGE cache
   (vs.toolchain.image lookup); absent, made here once (image make!) and looked up again; refused or unbuildable, the
   builder's .wasm with the refusal. --no-cwasm: the .wasm, nothing looked up"
  [c]
  (if (:no-cwasm c)
    [(:builder c) false nil]
    (let [b (:builder c) r (image/lookup b)]
      (case (:rc r)
        0 [(:path r) false nil]
        2 [b false (:why r)]
        (let [m (image/make! b (s/sha (slurp b)))]
          (if (:path m)
            (let [r (image/lookup b)]
              (case (:rc r) 0 [(:path r) true nil] 2 [b false (:why r)] [b false nil]))
            [b false (str "IMAGE-UNBUILT: " (or (last-line (:error m)) "wasmtime compile failed"))]))))))

(defn- session-argv
  "session-start.py start_session's command: wasmtime run <flags> [--allow-precompiled] --dir <work>::/ [--wt]
   <builder or image> session [--word…] session.vs"
  [c work builder-path]
  (vec (concat [(find-wasmtime) "run"] wflags (if (not= builder-path (:builder c)) ["--allow-precompiled"] [])
               ["--dir" (str work "::/")] (words (:wt c)) [builder-path "session"] (:word c) ["session.vs"])))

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
                digit? (and k (> (count k) 0) (every? (fn [j] (<= 48 (vs.core/rt-str-byte-at k j) 57)) (range (count k))))
                n (if digit? (min (count fs) (reduce (fn [v j] (+ (* 10 v) (- (vs.core/rt-str-byte-at k j) 48))) 0 (range (count k)))) (count fs))]
            (recur (+ i (if digit? 3 2)) (into out (map (fn [f] ["eval" f]) (take n fs)))))
          (and (= c "load") a) (recur (+ i 2) (conj out ["load" a]))
          (contains? #{"stat" "dump" "quit"} c) (recur (inc i) (conj out [c ""]))
          :else [out c])))))

(defn- v-name
  "the name a V row compiled (session-start.py: r.split(None, 7) — seven fields, then the rest from its first
   non-space byte — the rest when it starts #'), or nil"
  [r]
  (let [n (count r)
        ws? (fn [i] (let [c (vs.core/rt-str-byte-at r i)] (or (= c 32) (<= 9 c 13))))
        skip (fn [i] (loop [i i] (if (and (< i n) (ws? i)) (recur (inc i)) i)))
        field-end (fn [i] (loop [i i] (if (and (< i n) (not (ws? i))) (recur (inc i)) i)))
        p (loop [k 0 i (skip 0)] (cond (= k 7) i (>= i n) nil :else (recur (inc k) (skip (field-end i)))))]
    (when (and p (< p n))
      (let [x (subs r p)] (when (s/starts? x "#'") (subs x 2))))))

(defn- exec-mode
  "session-start.py exec, batch: THE SESSION started (inst, every stale file's forms re-presented) and the user's
   commands, one request stream; each command's rows printed (--quiet: E, D, S rows only), START on stderr, the SES
   line. A re-presented form answered with an E row is refused: session-start.py then loads that file whole before the
   next request — a choice made on the session's answer, which a request stream written before the first answer
   cannot make"
  [c cmds]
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
        [user unknown] (exec-requests cmds)
        plan-reqs (vec (mapcat (fn [[_ forms]] (map (fn [f] ["eval" f]) forms)) plan))
        all (vec (concat [["inst" "bundle.vsrb"]] plan-reqs user))
        reqs (vec (map-indexed (fn [i [op _]] [op (inc i)]) all))
        stream (b/join-bytes (vec (map-indexed (fn [i [op x]] (s/request op (inc i) x)) all)))
        _ (spit (s/join work "requests") stream)
        argv (session-argv c work bpath)
        t3 (now)
        [r sout] (run-session! argv work stream)
        wall (- (now) t3)
        {:keys [rows missing rest]} (s/answer-rows sout reqs)
        np (count plan-reqs)
        inst (first rows)
        dead (fn [[op rid]] (die 1 "session ended during " op " " rid " (rc=" (:exit r) ")"))
        _ (when (and missing (empty? rows)) (dead missing))
        _ (when (inst-refused? inst) (refuse-inst inst work))
        plan-rows (subvec (vec (rest rows)) 0 (min np (count (rest rows))))
        _ (when (and missing (< (count rows) (+ 1 np))) (dead missing))
        _ (when (some (fn [g] (some (fn [x] (s/starts? x "E")) g)) plan-rows)
            (die 1 "exec: a re-presented stale form answered an E row; session-start.py then loads its file whole before the"
                 " next request, on the session's answer — an interleaved request/answer pipe, which this batch mode does"
                 " not build"))
        prow (vec (apply concat plan-rows))
        counts (reduce (fn [[ks m] x] (if (= x "") [ks m] (let [k (subs x 0 1)] [(if (contains? m k) ks (conj ks k)) (update m k (fnil inc 0))])))
                       [[] {}] prow)
        report (vec (concat [:object "fresh" (count (:fresh p)) "stale" (count (:stale p)) "builtin" (count (:builtin p))
                             "stale_names" (:stale p) "stale_files" (:stale-files p) "partition_s" [:seconds partition-ms]
                             "bundle" bundle "bundle_built" bbuilt "bundle_s" [:seconds bundle-ms]
                             "builder" bpath "builder_built" built?]
                            (if refused ["image_refused" refused] [])
                            ["builder_s" [:seconds builder-ms] "cmd" (apply str (interpose " " argv))
                             "inst_row" (first (filter (fn [x] (s/starts? x "I")) inst)) "inst_s" [:seconds wall]
                             "compile_counts" (vec (cons :object (mapcat (fn [k] [k (get (second counts) k)]) (first counts))))
                             "compiled" (vec (keep v-name (filter (fn [x] (s/starts? x "V")) prow)))
                             "presented" np "load_fallback_files" [] "load_s" [:seconds 0]
                             "startup_total_s" [:seconds (- (now) t0)] "work" work]))
        _ (err "START " (s/json report nil 0))
        ;; the user's requests: each one's rows, through the first that ends it; a quit the output ends before is answered
        ;; by what was left (session-start.py: `quit` reads to the end of the output)
        ugroups (vec (drop (+ 1 np) rows))
        ugroups (if (and missing (= (first missing) "quit")) (conj ugroups rest) ugroups)
        shown (reduce (fn [st x]
                        (let [tag (if (= x "") "" (subs x 0 1))]
                          (when (or (not (:quiet c)) (contains? #{"" "E" "D" "S"} tag)) (println x))
                          (if (contains? #{"V" "N" "E" "C"} tag) (update st tag inc) st)))
                      {"V" 0 "N" 0 "E" 0 "C" 0} (apply concat ugroups))
        _ (when (and missing (< (count ugroups) (count user)))
            (dead (nth reqs (+ 1 np (count ugroups)))))]
    (when unknown
      (err "unknown command " unknown)
      (die 2))
    (println (str "SES: requests=" (count user) " V=" (get shown "V") " N=" (get shown "N") " E=" (get shown "E")
                  " C=" (get shown "C") " wall=" (let [d (quot (+ wall 50) 100)] (str (quot d 10) "." (rem d 10))) "s rc=" (:exit r)))
    (when (and (not (:keep-work c)) (nil? (:work c))) (s/rm-tree! work))
    (when (not= (:exit r) 0) (die 1))))

(defn- main [args]
  (let [parsed (parse-args args)
        _ (when (nil? parsed) (usage))
        {:keys [opts pos]} parsed
        mode (first pos)]
    (cond
      (= mode "prepare") (if (= (count pos) 1) (prepare (config opts)) (usage))
      (= mode "harvest") (harvest (config opts) (vec (rest pos)))
      (= mode "exec") (exec-mode (config opts) (vec (rest pos)))
      :else (usage))))

(let [code (try (main (vec *command-line-args*)) 0
                (catch Exception e
                  (let [m (ex-message e) x (or (:exit (ex-data e)) (:records/exit (ex-data e)))]
                    (when (and m (not= m "")) (err m))
                    (if (number? x) x 1))))]
  (when (not= code 0) (System/exit code)))
