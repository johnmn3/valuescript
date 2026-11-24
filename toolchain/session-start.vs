(ns vs.tool.session-start
  "session-start — the build side of THE SESSION's start, from records (vs.toolchain.session; the port of
   toolchain/session-start.py's partition, caches and harvest — build-as-library item 8, BUILD-CUTOVER C9). Run
   compiled, with `/` preopened as `/` (absolute paths):

     session-start --root <dir> [opts] prepare
         PARTITION the startup set (every record of --ns, default vs.core) against the current sources by the records
         rules — installable, drop-hc (the template's member serves it), stale with its reason — and select the install
         bundle for the fresh set from the cache by its key; print the plan as JSON (session-start.py's `--no-cwasm
         prepare`, byte for byte but for total_s). Starts nothing.
     session-start --root <dir> [opts] harvest <path>=<logical>…
         THE LANE LOOP's build side: refuse an eve-closure source, a file that defines a name twice or has no ns form;
         add every file the stamps' closure reaches (HARVEST-CLOSURE); select the bundle; lay out the work dir (the
         bundle as bundle.vsrb, each file under its base name) and write <work>/requests — the bytes THE SESSION reads on
         its stdin: `inst bundle.vsrb`, per file `eval` of its ns form and `load` of its base name, `dump` — and
         <work>/harvest.plan, the records sequence its rows then go through (write · stamps · check).
     session-start harvest-check <work> [<stale> <doubled>]
         <work>/harvest.rows, THE SESSION's answer: REFUSED on any E row (a mint requires 0, the first ten printed);
         else the records sequence, and with the records check's counts the HARVEST line.

   Options: --builder <wasm> (default <root>/vs/src/vs/kernel/wasm/valuescript.wasm) · --records <dir> (default
   <root>/vs/records) · --ns <ns> (repeatable) · --cache <dir> (else VS_SESSION_CACHE, XDG_CACHE_HOME/vs-session,
   HOME/.cache/vs-session) · --work <dir> (else <cache>/work/work-<ms>) · --no-cwasm (accepted: the builder's image
   is the boot's, not this tool's). <root> is the layout root holding vs/ (session-start.py's REPO).

   NOT HERE — host capabilities, named for the host that provides them (BUILD-CUTOVER C2, the C launcher): starting
   THE SESSION (`<builder> session session.vs`, <work> preopened as `/`, stdin <work>/requests, stdout rows into
   <work>/harvest.rows), the builder's precompiled image, the exec / serve modes; and the records verbs the plan names
   (records.py bundle / write / stamps / check — vs.toolchain.records once records.vs lands). A bundle absent from the
   cache is named with the exact records call that builds it (exit 3). Exit 0 · 1 refused (the reason on stderr) ·
   2 usage · 3 a host step is needed (named on stderr)." {:vs/lang true}
  (:require [vs.toolchain.session :as s]))

(defn- err [& xs] (binding [*out* *err*] (println (apply str xs))))

(defn- die
  "refuses: throws the message and the exit code to the one catch at the bottom, which prints and exits"
  [code & xs]
  (throw (ex-info (apply str xs) {:exit code})))

(defn- usage [] (die 2 "usage: session-start --root <dir> [--builder w] [--records d] [--ns n]… [--cache d] [--work d] prepare | harvest <path>=<logical>… · session-start harvest-check <work> [<stale> <doubled>]"))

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
     :work (get o "work")}))

(defn- partition! [c closure?] (s/partition-set (:records c) (:vsdir c) (:ns c) (:cache c) closure?))

(defn- bundle!
  "[path built?] of the install bundle for the partition's fresh set; absent, the records call that builds it is named
   (exit 3): records.py bundle <records> <out> <fresh names…> [--templates], the names in <out>.names one a line"
  [c p]
  (let [tool-sha (s/sha (slurp (s/join (:vsdir c) "toolchain/records.py")))
        templates? (s/builder-templates? (:builder c))
        out (s/bundle-path (:cache c) (s/bundle-key tool-sha (:infos p) (:fresh p)) templates?)]
    (when-not (s/exists? out)
      (let [names (str out ".names")]
        (spit names (apply str (map (fn [n] (str n "\n")) (:fresh p))))
        (die 3 "session-start: NEEDS records bundle " (:records c) " " out " <the " (count (:fresh p)) " names in " names ">"
             (if templates? " --templates" "") " (records.py's verb; vs.toolchain.records once records.vs lands)")))
    [out false]))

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
        closure-files (:stale-files (partition! c true))
        specs (reduce (fn [specs src]
                        (if (some (fn [sp] (= (second (spec-parts sp)) src)) specs)
                          specs
                          (do (err "HARVEST-CLOSURE: " src " added (a definition there was built against one that recompiles)")
                              (conj specs (str (s/join (:vsdir c) src) "=" src)))))
                      (vec specs) closure-files)
        t0 (now)
        p (partition! c true)
        partition-ms (- (now) t0)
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
        [stream mapping] (s/harvest-requests files)
        minter (s/sha (slurp (:builder c)))
        rows (s/join work "harvest.rows")
        steps [(apply str "write " work " " rows " " (:records c) (concat (map (fn [m] (str " " m)) mapping) [(str " --minter=" minter)]))
               (str "stamps " (:records c))
               (str "check " (:records c))]]
    (spit (s/join work "requests") stream)
    (spit (s/join work "harvest.plan")
          (apply str (str "files " (apply str (interpose " " (map (fn [sp] (second (spec-parts sp))) specs))) "\n")
                 (str "minter " minter "\n") (map (fn [x] (str "records " x "\n")) steps)))
    (println (str "SESSION: " (:builder c) " session session.vs · " work " as / · stdin " (s/join work "requests") " ("
                  (+ 2 (* 2 (count files))) " requests, " (count stream) " B) · stdout rows -> " rows))
    (doseq [x steps] (println (str "RECORDS: " x)))))

(defn- harvest-check [work counts]
  (let [plan (s/text-lines (slurp (s/join work "harvest.plan")))
        field (fn [k] (some (fn [l] (when (s/starts? l (str k " ")) (subs l (inc (count k))))) plan))
        out (s/join work "harvest.rows")
        errs (s/e-rows (s/text-lines (slurp out)))]
    (if (seq errs)
      (do (doseq [r (take 10 errs)] (println r))
          (println (str "HARVEST: REFUSED · " (count errs) " E rows (a mint requires 0) · rows " out))
          (die 1))
      (if (empty? counts)
        (doseq [l plan] (when (s/starts? l "records ") (println (str "RECORDS: " (subs l 8)))))
        (let [[st db] (map (fn [x] (reduce (fn [v i] (+ (* 10 v) (- (.charCodeAt x i) 48))) 0 (range (count x)))) counts)]
          (println (str "HARVEST: " (field "files") " · minter " (subs (field "minter") 0 16) " · "
                        (if (and (= st 0) (= db 0)) "stale 0" (str "stale " st " doubled " db))))
          (when (not (and (= st 0) (= db 0))) (die 1)))))))

(defn- main [args]
  (let [parsed (parse-args args)
        _ (when (nil? parsed) (usage))
        {:keys [opts pos]} parsed
        mode (first pos)]
    (cond
      (= mode "prepare") (if (= (count pos) 1) (prepare (config opts)) (usage))
      (= mode "harvest") (harvest (config opts) (vec (rest pos)))
      (and (= mode "harvest-check") (or (= (count pos) 2) (= (count pos) 4))) (harvest-check (second pos) (vec (drop 2 pos)))
      :else (usage))))

(let [code (try (main (vec *command-line-args*)) 0
                (catch Exception e
                  (let [m (ex-message e) x (:exit (ex-data e))]
                    (when (and m (not= m "")) (err m))
                    (if (number? x) x 1))))]
  (when (not= code 0) (System/exit code)))
