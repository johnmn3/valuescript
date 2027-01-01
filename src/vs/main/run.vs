;; run.vs — the run (ns vs.main.run), BUILD-CUTOVER §5a group 4, and the verbs over groups 3 and 4: scripts/vs-wasm-leg's
;; run_program, eval_source and last_form (the EVAL CONTRACT), run_eval_file_bb and cli_eval_form (`-e`), exec_leg's
;; `count`, the clj grammar's runs (clj_main's staging), cli_detranspile, cli_dwarf and cli_src / src_program / src_run
;; / src_index, ported. vs.main parses a verb; `execute` does its work and answers the exit code.
;;
;; A linked program runs on the native engine as the bash ran it under wasmtime: `<aot> --dir <PWD>::/ <module>
;; <args…>`, stdin, stdout and stderr the front's own (vs.main.build/run-module; its native object built first, the
;; build's messages captured). Differences, each named: a trap is the native engine's report, not wasmtime's, so the
;; bash's trap_frames (which reads wasmtime's `wasm backtrace` through the module's source map) has nothing to read and
;; prints nothing; `--inline-flags` (Cranelift's inliner) has no native counterpart and drops; `vs detranspile --dsl`
;; (wasm2wat's reading, lifted in windows) is not ported — exit 69, named — where wasm2wat is on PATH (absent, the bash's
;; own exit 4 is answered).
;; A user namespace (Clojure's model); text is read by byte through .charCodeAt, .-length and .slice.

(ns vs.main.run
  "The `vs` front's run, eval, -e, count, the clj grammar's runs, detranspile, dwarf and src, in ValueScript, on the
   native engine (BUILD-CUTOVER §5a groups 3 and 4)."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.build :as b]
            [vs.main.clj :as clj]
            [vs.main.compose :as c]
            [vs.main.deps :as deps]
            [vs.main.fs :as fs]
            [vs.main.java :as j]
            [vs.main.library-store :as libstore]
            [vs.main.plan :as plan]
            [vs.main.read :as rd]
            [vs.main.seat :as seat]
            [vs.main.test :as t]
            [vs.toolchain.records :as records]
            [vs.toolchain.session :as ses]))

(defn- memo1 [f] (let [a (atom {})] (fn [x] (let [m @a] (if (contains? m x) (get m x) (let [v (f x)] (swap! a assoc x v) v))))))

(defn- env [ctx k] (c/env ctx k))

(defn- die [msg code] (b/die msg code))

;; ── last_form, eval_source (THE EVAL CONTRACT): vs.main.read's (moved 2026-11-30; see there), named here as before

(def last-form rd/last-form)
(def eval-source rd/eval-source)
;; ── run_program ──────────────────────────────────────────────────────────────────────────────────────────────────────

;; ── NO WHOLE-PROGRAM RUN CACHE (John 2026-12-08: caching by the hash of a whole program or an exact expression is
;; ruled illegal; "Yes" to deleting them once THE INCREMENTAL RUN stood). vs/run-fast (by the program's stat signature),
;; vs/run (by compile-cache-key's SHA-256), vs/run-mesh and THE -e ENTRY's vs/run-e are gone with aot/vs.c's hand-off
;; to them: a program is reused by its definitions' records (THE INCREMENTAL RUN below), nothing else. VS_RUN_CACHE=0
;; still turns off THE REPL ENTRY (the host's command line, not a compile).

(defn- run-cache-on? [ctx]
  (and (not= "0" (env ctx "VS_RUN_CACHE")) (not= "0" (env ctx "VS_COMPILE_CACHE"))))

(declare mesh-run mesh-exec run-workers with-scratch repl-run none-of)

;; THE JAVA CLASSES OF A RUN (vs.main.seat) are compiled beside its plan and its session; nothing of a launch is kept before
;; they are there, and nothing of one whose classes could not be compiled: such a program is compiled again without them, a use
;; of one being an error, as where no builder could begin
(defn- seat-there? "waits for the seat ctx runs with (seat/whole!): true, or false where the run goes without; a build that ended without its seat ends this pass (run-program begins the next)" [ctx]
  (cond (seat/whole! ctx) true
        (:seat-failed ctx) false
        :else (throw (ex-info "the run's Java classes were not compiled" {:vs.main/seat-gone true}))))

(defn- seated "ctx with the seat of the program file, its build begun when none is kept" [ctx file] (seat/native! (seat/with-seat ctx file)))

(defn- seat-or-without "a compile's: ctx with the seat of the program file, whole, or without it" [ctx file]
  (let [c (seat/with-seat ctx file)] (if (seat/whole! c) c ctx)))

;; ── THE INCREMENTAL RUN (2026-12-08) ─────────────────────────────────────────────────────────────────────────────────
;; `vs run <file.vs>` through THE SESSION, per definition: the program's records live in its own records tree
;; (<cache>/vs/run-records/<image key>/<the file's path>/records, the corpus's layout: vs.toolchain.records), split
;; against the source by the records rules (vs.toolchain.session partition-set: a span gone, a stamp older); a changed
;; or new definition is compiled by a harvest session (`lazy macros library`, the fresh records installed so only what
;; changed compiles) and written in.
;; THE RECORDS' RUN (2026-12-27): where the ready-made core stands (build.vs run-core), the program is then started from
;; those records as they are: the native engine is handed the run list — every definition of the served stream and of the
;; program that the core does not hold, in load order (vs.toolchain.records run-list) — builds the objects it lacks
;; (vs-aot --records) and starts the core with them (vs-embed-native mesh --records). Nothing is linked, and a file that
;; did not change is no request of the harvest's session: its records are installed in load order, each doing what its
;; own compile did (bundle :loads). A program whose records are not whole says so and is linked, as below, as is one of
;; another core, or where no ready-made core stands.
;; THE LINK: the program compiles as THE SESSION compiles it (build.vs compile-session)
;; with its fresh definitions installed first (:inst-bundle) — each answers its C row from the session's cache, only the
;; rest compiles — and its dump is linked once, as the mesh's threads module (:mesh-only), and run on a thread a core
;; (mesh-exec). No whole-program key: a definition is reused by its own span and dependencies, nothing else.

(defn- inc-defs
  "the names the records tree may install ahead of the program's source (ses/run-installs)"
  [p]
  (ses/run-installs p))

;; THE STEPS of a first launch and when each ended: <rd>/steps, a line `<ms since 1970> <step>`. MEASURED before (2026-12-28, a
;; first launch of 662,598 ms): told from the times of the files it left, 96 s of it stood between two steps nobody could name
(def ^:private steps-ended (atom []))

(declare build-next!)

(defn- step!
  "the step `nm` of this launch ends now; said in the tree rd once there is one (rd nil: not yet)"
  [rd nm]
  (swap! steps-ended conj (str (System/currentTimeMillis) " " nm "\n"))
  (when rd (fs/write-file (str rd "/steps") (str/join @steps-ended)))
  (build-next!)
  nil)

(def ^:private beside "work that waits for nothing, done while the next session runs: a function, or nil" (atom nil))

(defn- session-argv "the command of THE SESSION, `work` its first preopen" [ctx img work words]
  (vec (concat (b/embedder-argv ctx) ["--exec-load" "abi" "--dir" (str work "::/") img "session"] words ["session.vs"])))

(def ^:private session-words ["lazy" "macros" "library"])

;; THE SESSION AHEAD: a launch after an edit starts its session before it has planned what that is given, with what the harvest after the
;; last edit of the same files gave its own before the first file it compiled (<rd>/ahead/<those files>/): the served stream's bundle
;; (eve.vsrb; takes says what is in it), the type table, the bundles of the files that stand and the texts that are analysed again. The
;; harvest gives it what the plan asks of the stream besides (plan/takes-lacking); more than the plan asks for changes no record, as
;; everything would not (reach-harvest!). A plan whose other steps are not the same, or that asks a definition to run that was given as a
;; fact, ends it, and the harvest starts its own. MEASURED before (2026-12-31, usermanager, one line of a controller edited): the
;; session's 3.4 s began when the plan was made; 0.2 s of them went to the file itself
;; A NEW PROGRAM starts one too, with what the last new program over the same library roots was given of the libraries
;; (<cache>/vs/library-ahead/<session image, roots>/): another text asks for other definitions of them, so its plan is not held
;; against what was given but asked what that lacks (library-lacking), which the session is given besides. MEASURED before
;; (2026-12-31, usermanager's files as a new program over stored libraries): the session's 19.4 s began when the plan was
;; made, 20 s into the launch; 15 s of them went to the libraries
(def ^:private ahead "the session started ahead: {:w :had :given :before :ph :asked}, or nil; :asked is a new program's" (atom nil))

(def ^:private carried
  "the file before all others, of the resources a program's libraries name (build.vs carried-resources), and its ns form: no library's
   file, so a new program compiles it, but its text is theirs: a session started ahead is given it too. MEASURED before (2026-12-31,
   usermanager's files as a new program): being the first file compiled it ended what was given ahead at the type table, 5 s of 20"
  ["libvs%carried-resources" "(ns vs.carried-resources)"])

(defn- ahead-end! "ends the session started ahead, if one runs" []
  (when-let [{:keys [w ph]} @ahead]
    (reset! ahead nil)
    (try (h/net-close (:in ph)) (h/proc-kill (:id ph)) (h/proc-wait (:id ph)) (catch :default _ nil))
    (fs/rm-rf w)
    nil))

(defn- mine
  "the folders of the project itself: a library's file is under none of them (THE LIBRARY STORE, library_store.vs)" [ctx]
  (vec (concat (when-let [d (env ctx "VS_SOURCE_DIR")] [(fs/strip-one-slash (b/path ctx d))]) (c/project-paths ctx))))

(defn- asked-of "{name text} of what library-asked wrote" [t]
  (loop [p 0 out {}]
    (let [e (records/find-bytes t "\n" p)]
      (if (neg? e) out
          (let [l (.slice t p e) i (.lastIndexOf l " ") z (+ e 1 (parse-long (.slice l (inc i) (.-length l))))]
            (recur z (assoc out (.slice l 0 i) (.slice t (inc e) z))))))))

(defn- file-tag "a file's bundle and its facts are named by the file: its place is another's in another program" [l] (.slice (ses/sha l) 0 12))

(defn- library-asked "what a new program's session was asked for, {name text}, as one text" [asked]
  (str/join (map (fn [[k t]] (str k " " (.-length t) "\n" t)) asked)))

(defn- library-lacking
  "what the session started ahead for a new program is still given, [[op name bytes] …], so that it has all of start (the steps before
   the first file it compiles, [[op name bytes] …]), in start's order: or nil when it does not serve. a: the session (ahead); asked: what
   start was asked for ({name text}: \"files\", a line `<mark> <file>` a library that stands; \"types\", a line a part of the type table;
   a bundle's its takes'), of: a bundle's bytes of what of it is lacking ({name (fn [that text] …)}). It serves a program that reads
   every library it was given something of, each as it was then, or whose own text cannot name one it does not read (other?: of a file)
   and of which no statement was run; whose resources are the same (carried); and that asks for half of it at least: less is sooner
   given than waited for"
  [a start asked of other?]
  (let [had (:asked a) given (into {} (map (fn [[_ f b]] [f b]) (:given a))) size (fn [steps] (reduce + 0 (map (fn [[_ _ b]] (.-length b)) steps)))
        lines (fn [t] (remove (fn [l] (= l "")) (str/split-lines (or t ""))))
        files (set (lines (get asked "files"))) text (fn [steps] (some (fn [[op _ b]] (when (= op :file) b)) steps))
        same? (fn [l] (or (contains? files l)
                          (let [f (subs l (inc (.indexOf l " ")))]
                            (and (other? f) (not-any? (fn [x] (and (str/starts-with? x "run ") (str/includes? x "/__form"))) (lines (get had (str "unit-" (file-tag f) ".vsrb"))))))))]
    (when (and had (= (text (:given a)) (text start)) (every? same? (lines (get had "files"))) (>= (* 2 (size start)) (size (:given a))))
      (loop [ss start out []]
        (if (empty? ss)
          out
          (let [[op f b] (first ss) old (get given f) values? (and (= op :load) (str/includes? f "v."))
                hadf (when values? (get given (str/replace f "v." ".")))
                whole [[op f b]]
                part (fn [t] (when t (if (= t "") [] [[(if (= op :load) :load :inst) (str "more-" f) t]])))
                more (cond (= old b) []
                           values? (if (or old hadf) (part (plan/values-lacking old hadf b)) whole)
                           (nil? old) whole
                           (= op :load) (part (plan/facts-lacking old b))
                           :else (part ((get of f) (get had f))))]
            (when more (recur (rest ss) (into out more)))))))))

(defn- library-ahead-dir "where what the last new program over this one's library roots was given is kept; key: the session image's (run-tree)" [ctx key]
  (let [ds (mine ctx)]
    (str (b/cache-home ctx) "/vs/library-ahead/" key "-"
         (.slice (ses/sha (str/join "\n" (remove (fn [r] (some (fn [d] (or (= r d) (fs/under? r d))) ds)) (c/lib-roots ctx)))) 0 16))))

(defn- ahead-dir "where what is given a harvest after an edit of files (their names) is kept" [rd files]
  (str rd "/ahead/" (.slice (ses/sha (str/join "\n" (sort files))) 0 16)))

(defn- ahead-start!
  "starts the session of the harvest to come into the tree rd, when one before left in the folder d what it was given (ahead-keep!)"
  [ctx img rd d]
  (when (empty? (b/ovf-words ctx))
    (let [d (str d "/") eve (fs/read-text (str d "eve.vsrb")) had (fs/read-text (str d "takes"))
          given (mapv (fn [l] (let [i (.indexOf l " ") f (.slice l (inc i) (.-length l))] [(get {"load" :load "file" :file} (.slice l 0 i) :inst) f (fs/read-text (str d f))]))
                      (remove (fn [l] (= l "")) (str/split-lines (or (fs/read-text (str d "steps")) ""))))
          w (str rd "/work")]
      (when (and eve had (seq given) (every? (fn [[_ _ b]] (some? b)) given))
        (fs/rm-rf w)
        (fs/mkdirs w)
        (when (every? (fn [[_ f b]] (fs/write-file (str w "/" f) b)) (cons [:inst "eve.vsrb" eve] given))
          (let [before (ses/run-requests (into [[:inst "eve.vsrb"]] (map (fn [[op f]] (if (= op :file) [:file f (second carried) f] [op f])) given)) nil false)
                ph (h/proc-open (session-argv ctx img w session-words) {:in :pipe :out :capture :err :capture})]
            (reset! ahead {:w w :had had :given given :before before :ph ph :asked (when (fs/file? (str d "asked")) (asked-of (fs/read-text (str d "asked"))))})
            (h/net-write (:in ph) (:stream before) :text)))))
    nil))

(defn ahead-keep!
  "keeps in the folder d what a session was given before the first file it compiled, for ahead-start!: the stream's bundle eve, its
   takes (plan/takes-text), the steps after it, [[op name bytes] …], and a new program's asked (library-asked). Four such folders
   stand beside each other at most"
  [d eve takes given asked]
  (let [all (or (fs/list-names (fs/dirname d)) [])]
    (if (and (> (count all) 3) (not (fs/directory? d))) (fs/rm-rf (fs/dirname d)) (fs/rm-rf d))
    (fs/mkdirs d)
    (when (every? (fn [[_ f b]] (fs/write-file (str d "/" f) b))
                  (concat [[:inst "eve.vsrb" eve] [:text "takes" takes]] (when asked [[:text "asked" (library-asked asked)]]) given))
      (fs/write-file (str d "/steps") (str/join (map (fn [[op f]] (str (name op) " " f "\n")) given))))))

(defn- inc-session!
  "THE SESSION over a request stream, `work` its first preopen -> proc-run's map, rows in :out. To one started ahead in `work` the
   stream is what it was not given yet. meanwhile: done while it runs, nothing of it asked of the session"
  [ctx img work words stream meanwhile]
  (let [a @ahead
        id (if a
             (do (reset! ahead nil)
                 (h/net-write (:in (:ph a)) stream :text)
                 (h/net-close (:in (:ph a)))
                 (:id (:ph a)))
             (h/proc-spawn (session-argv ctx img work words) {:in :text :in-text stream :out :capture :err :capture}))]
    (when-let [f @beside] (reset! beside nil) (f))
    (meanwhile)
    (h/proc-wait id)))

(defn- lost-lines
  "the lines of a records write's report that say a unit has no record: placed at no form, unnamed, refused"
  [report]
  (filterv (fn [l] (some (fn [h] (str/starts-with? l h)) ["RECORDS-UNPLACED " "RECORDS-SKIPPED " "RECORDS-REFUSED "])) (str/split-lines report)))

(defn- lines-of-files
  "the file f's lines but those of the sources in gone (each line `<word> <source>`), then more; written back, or removed
   when none is left"
  [f gone more]
  (when (or (seq gone) (seq more))
   (let [ls (vec (concat (remove (fn [l] (or (= l "") (contains? gone (subs l (inc (.indexOf l " ")))))) (str/split-lines (or (fs/read-text f) ""))) more))]
    (if (seq ls)
      (when (fs/write-file (str f ".tmp") (str (str/join "\n" ls) "\n")) (fs/rename (str f ".tmp") f))
      (fs/unlink f)))))

(defn- closures-of "a record's name -> the lifted closures it names that have a record, over the tree rec" [rec]
  (let [at (second (records/named-records rec []))]
    (memo1 (fn [n] (if-let [[_ r] (at n)] (filterv at (records/leaf-clos r)) [])))))

(defn- fresh-bundle!
  "the bundle of a file's fresh fn definitions (names), deps first, with the closures they name that have (an atom) does
   not hold, for the session image img -> its file under rd, or nil for none"
  [rd lay rec img logical names have taken]
  (when (seq names)
    (let [all (records/with-closures (vec names) @have (closures-of rec))
          f (str rd "/bundle-fresh-" (.slice (ses/sha logical) 0 16) ".vsrb")]
      (swap! have into all)
      (with-out-str (records/bundle lay rec f f all {:templates (when (ses/builder-templates? img) @taken) :keep-drophc true}))
      f)))

(defn- type-bundle!
  "the tree's type table alone as a bundle (records/bundle :types), or nil for an image that reads none"
  [w lay rec img]
  (when (ses/builder-types? img)
    (let [f (str w "/types.vsrb")]
      (with-out-str (records/bundle lay rec f f [] {:types true :type-limit (ses/type-limit img)}))
      f)))

(defn- taken-whole
  "the files whose namespaces' names the files loaded take whole, and those the ns forms of these take so: alls, {logical [logical …]}"
  [alls loaded]
  (loop [work (vec (mapcat alls loaded)) seen #{}]
    (if (empty? work)
      seen
      (let [l (peek work)] (recur (into (pop work) (when-not (contains? seen l) (alls l))) (conj seen l))))))

(defn- names-given
  "a file that stands as its records, whose names a loaded file may take whole (:refer :all, :use, refer: unit-marks' :all):
   the evals that make its namespace known to the session with the names its definitions have, before anything is installed:
   a declare is a definition, and one after a fact (plan/needs) drops what may be taken in whole of it. The compiler notes in
   the same table what the ns form imports and which names are private, and the order the names are written in is the table's.
   The compiler takes such names from a namespace it has compiled, and an installed record compiles nothing.
   MEASURED before (2026-12-27, usermanager): an edit of one of four selmer files was refused, `Unable to resolve symbol:
   parse-accessor in this context`, and the program was linked whole"
  [rd rec logical nsf n]
  (let [at (second (records/named-records rec []))
        is? (fn [x k] (some (fn [nm] (let [r (second (at nm))] (and r (<= 0 (records/find-bytes (:raw r) (str "\"\\x02:" k "\"") 0)))))
                            [(str n "/" x) (records/va-name (str n "/" x))]))
        names (map (fn [x] (str (when (is? x "dynamic") "^:dynamic ") (when (is? x "private") "^:private ") x))
                   (filter (fn [x] (re-matches #"[A-Za-z*+!_?<>=&%$|.'-][A-Za-z0-9*+!_?<>=&%$|.'#-]*" x)) (plan/names-made (plan/deps-part rd logical) n)))]
    (when (seq names) [[:eval nsf] [:eval (str "(declare " (str/join " " names) ")")]])))

(declare word-in?)
(defn taken-in-whole
  "the namespaces whose names a file takes whole, by its ns form nsf (or nil): each of a (:use …) clause, and of a (:require …)
   one each spec with `:refer :all`; and by its text t, each it requires or uses at the top level where such a word stands.
   MEASURED (2027-01-01, usermanager's 150 files): every ns form split for it took 0.9 s of a first launch, so only one with such a word is"
  [nsf t]
  (let [inner (fn [x] (let [x (str/trim x)] (ses/split-forms (.slice x 1 (dec (.-length x))))))
        named (fn [c] (rd/requires (str "(ns x " c ")") "clj"))
        all? (fn [x] (some? (re-find #":refer\s+:all" x)))]
    (vec (distinct (concat (when (and nsf (or (word-in? nsf "(:use") (word-in? nsf ":all"))) (mapcat (fn [c] (cond (str/starts-with? c "(:use") (named c)
                                                           (and (str/starts-with? c "(:require") (all? c)) (mapcat (fn [x] (when (all? x) (named (str "(:require " x ")")))) (inner c))))
                                             (map str/trim (inner nsf))))
                           (when (or (<= 0 (records/find-bytes t "(use " 0)) (<= 0 (records/find-bytes t ":refer :all" 0))) (rd/top-level-requires t)))))))

(defn- served-names-given
  "names-given for those of the namespaces ns that the served stream holds (its bundle's file eve): the evals that make their
   public names known before the stream's records are installed. The private ones are read from the source the stream was
   compiled from (its files.sha256, under root). MEASURED before (2027-01-01): `(:use [clojure.java.io :only (as-file copy)])`,
   clojure.java.shell's, and `:refer :all` of it took no name, `Unable to resolve symbol: copy in this context`"
  [root eve ns]
  (let [text (if (seq ns) (plan/stream-part eve (fs/read-text eve)) "")
        files (delay (map (fn [l] (last (str/split l #"  "))) (str/split-lines (or (fs/read-text (str (fs/dirname eve) "/files.sha256")) ""))))]
    (vec (mapcat (fn [n]
                   (let [path (str "/" (str/replace (str/replace n "." "/") "-" "_")) lead (str "\nG " n "\n") i (records/find-bytes text lead 0)]
                     (when-let [f (when (<= 0 i) (first (filter (fn [f] (some (fn [x] (str/ends-with? f (str path x))) [".vs" ".cljc" ".clj"])) @files)))]
                       (let [ends (filter pos? [(records/find-bytes text "\nG " (inc i)) (records/find-bytes text "\nE\n" (inc i))])
                             private (into #{} (keep (fn [x] (when (re-find #"^\((defn-|\S+\s+\^(:private|\{[^}]*:private true))" x) (ses/def-head x)))
                                                     (ses/split-forms (or (fs/read-text (str root "/" f)) ""))))
                             names (remove private (plan/names-made (.slice text i (if (empty? ends) (.-length text) (reduce min ends))) n))]
                         (when (seq names) [[:eval (str "(ns " n ")")] [:eval (str "(declare " (str/join " " names) ")")]])))))
                 ns))))

(defn- inc-steps
  "a harvest over files ({:logical :nsf} …, the program last), of which those named in changed are loaded and any other
   stands as its records -> {:steps (ses/run-requests) :types :stream :lacks}. Of the files that stand, and of the served
   stream (eve: its bundle's file, or nil), the session is given what the loaded ones reach (plan/reach), a bundle a file;
   :stream is the stream's (its bytes), nil when there is none. MEASURED before (2026-12-27, a pack's install, two lines that
   print): where no file stood, as in every first launch, all of the stream was installed, 13,078 modules, of which 2,171 had
   been compiled for the user when the run was ended at 900 s; it reaches none of them. more: names given besides, or :all for everything
   (reach-harvest!); :lacks says of a harvest's records which definitions they name that a compile asks something of and
   that were not given; :asked how often the reach asked what stands under a name, :names of how many names. classes: the built-in classes' names (java.vs java-builtin). A changed file's fresh fns (fns: {logical names}) are installed before it. The files past the last
   changed one are no part of the harvest. whole: {logical namespace} of the files that stand whose names a loaded file may
   take whole; :first is what makes them known (names-given). :types is the bundle that comes first: every file's part of the
   type table (a summary never depends on which records a session installed), and which definitions of the files that stand are
   analysed again from their texts (plan/needs), whose sources are loaded once the records are installed, before the loaded file;
   nil where no file stands, whose parts may not be kept (type-bundle! then)"
  [rd lay rec img files changed fns whole eve classes more]
  (let [part (vec (reverse (drop-while (fn [f] (not (contains? changed (:logical f)))) (reverse files))))
        stand (remove (fn [l] (contains? changed l)) (map :logical part))
        have (atom #{})
        at (into {} (map-indexed (fn [i f] [(:logical f) (inc i)]) part))
        tag (memo1 file-tag)
        stream (when eve (fs/read-text eve))
        ix (when (or stream (seq stand)) (plan/index (into [["" (if stream (plan/stream-part eve stream) "\n")]] (map (fn [f] [(:logical f) (plan/deps-part rd (:logical f))]) part))))
        stand? (into #{} (concat (when stream [0]) (map at stand)))
        text-of (fn [l] (or (fs/read-text (str lay "/" l)) ""))
        loaded (filter (fn [f] (contains? changed (:logical f))) part)
        ;; each loaded file is read once, and each of its words asked once what it may name
        reads (into {} (when ix (map (fn [f] [(:logical f) (plan/said (text-of (:logical f)))]) loaded)))
        ix (when ix (plan/knowing ix))
        _ (step! rd "  index")
        used (when ix (lazy-seq (distinct (mapcat (fn [f] (plan/names-in ix (get reads (:logical f)))) loaded))))   ;; asked by the first that wants it
        need (when (seq stand) (plan/needs ix (fn [i] (text-of (:logical (nth part (dec i))))) (set (map (fn [f] (get at (:logical f))) loaded)) used))
        _ (step! rd "  needs")
        r (when ix
            (if (= more :all)
              (plan/everything ix)
              (let [runs (keep (fn [f] (let [l (:logical f)]
                                         (when-let [t (plan/macro-text (get reads l) (plan/part-defs ix (get at l)))] [(:nsf f) t])))
                               loaded)
                    said (plan/look-ups-listed (map second runs) (map (fn [f] [(:nsf f) (get reads (:logical f))]) loaded))]
                (plan/reach ix (concat more used (:names need))
                            (-> (vec more)
                                (into (plan/names-in-parts ix (concat runs (:runs said))))
                                (into (:names said)))
                            classes (fn [d] (= 0 (:part d))) (boolean said)))))
        _ (step! rd "  reach")
        given (when ix (plan/install-parts rd rec ix r stand? stream))
        ;; what any record takes in whole, for the bundles of the loaded files' own: their parts say it. MEASURED before (2026-12-31,
        ;; usermanager, one line edited): every record of the tree was read for it, 0.23 s
        taken (delay (if (seq stand)
                       (let [in? (set (map :logical part))] (plan/taken-in ix (keep (fn [f] (when-not (in? (:logical f)) (plan/deps-part rd (:logical f)))) files)))
                       true))
        ;; the type table, a part a file, and which definitions are templates: [[what a line says of it, its bytes] …]
        type-parts (delay (vec (concat (when (ses/builder-types? img)
                                           (keep (fn [f] (let [t (plan/types-part rd (:logical f))] (when-not (= t "") [(str "t " (ses/sha t) " " (:logical f)) t]))) files))
                                         (when (ses/builder-templates? img) (map (fn [n] [(str "m " n) (records/template-entries [n])]) (:marks need))))))
        types-of (fn [had] (records/install-bundle (keep (fn [[k b]] (when-not (and had (contains? had k)) b)) @type-parts)))
        _ (step! rd "  install parts")]
    {:stream (when stream (delay (plan/stream-bundle-of stream (:takes given))))   ;; made when asked for: a session started ahead has it
     :takes (when-not (= more :all) (:takes given)) :bundle-of (fn [takes] (plan/stream-bundle-of stream takes))
     :lacks (when (and ix (not= more :all)) (fn [names] (plan/lacking ix r stand? names)))
     :asked (:asked (meta r)) :names (:names (meta r))
     :types (when (seq stand) (types-of nil))
     ;; for the next new program's session (library-lacking)
     :asks (when (seq stand)
              (delay (into {"files" (str/join (map (fn [f] (str (:mark f) " " (:logical f) "\n")) (take-while (fn [f] (not (contains? changed (:logical f)))) (remove (fn [f] (= (first carried) (:logical f))) part))))
                            "types.vsrb" (str/join (map (fn [[k _]] (str k "\n")) @type-parts))}
                           (map (fn [[i takes]] [(str "unit-" (tag (:logical (nth part (dec i)))) ".vsrb") (plan/asked-text takes)]) (:units given)))))
     ;; a file this program does not read and no text it compiles can name
     :other? (fn [l] (and (not (contains? at l)) (not-any? (fn [f] (plan/names-file? (text-of (:logical f)) l)) loaded)))
     :lacking (when (seq stand)
                (into {"types.vsrb" (fn [t] (let [had (set (str/split-lines t))] (if (every? (fn [[k _]] (contains? had k)) @type-parts) "" (types-of had))))}
                      (map (fn [[i takes]] [(str "unit-" (tag (:logical (nth part (dec i)))) ".vsrb")
                                            (fn [t] (when-let [m (plan/asked-lacking t takes)] (if (empty? m) "" (plan/unit-bundle-of rd rec m))))]) (:units given))))
     :first (vec (mapcat (fn [f] (let [l (:logical f)] (when-not (contains? changed l) (when-let [n (get whole l)] (names-given rd rec l (:nsf f) n))))) part))
     :taken (when stream (vec (distinct (mapcat (fn [f] (taken-in-whole (:nsf f) (text-of (:logical f)))) loaded))))   ;; of the stream's namespaces or another's
     :steps (loop [i 0 facts [] out []]
              (if (>= i (count part))
                out
                (let [f (nth part i) l (:logical f)]
                  (if (contains? changed l)
                    (recur (inc i) []
                           (-> (into out facts)
                               (into (when-let [b (fresh-bundle! rd lay rec img l (get fns l) have taken)] [[:inst b]]))
                               (conj [:file l (:nsf f) l])))
                    (recur (inc i)
                           (into facts (keep (fn [[k t]] (when t [:load (str "facts-" (tag l) k ".src") t])) (map vector ["v" ""] (get-in need [:facts (inc i)]))))
                           (if-let [b (get given (inc i))] (conj out [:body (str "unit-" (tag l) ".vsrb") b]) out))))))}))

(defn- made-names "the names the last harvest's write left with each source: {source [name …]}" [rd]
  (reduce (fn [m l] (let [i (.indexOf l "\t")] (if (pos? i) (update m (subs l 0 i) (fn [v] (conj (or v []) (subs l (inc i))))) m)))
          {} (str/split-lines (or (fs/read-text (str rd "/made")) ""))))

;; THE OBJECTS AHEAD: the native code of records that are written is built while the front goes on, on the cores it leaves
;; free. MEASURED (2026-12-29, usermanager's first launch, 4 cores, two sessions): the front waited 51.8 s for the build of all
;; objects with one core busy in the 100 s before it; built beside those, 0.1 s
(def ^:private building (atom nil))

(defn- built! "waits for the build ahead! started, if one runs" []
  (when-let [[id tmp] @building]
    (reset! building nil)
    (try (h/proc-wait id) (catch :default _ nil))
    (doseq [x ["" ".list"]] (fs/unlink (str tmp x)))))

(def ^:private waiting "the objects to build once no build runs: {:ctx :rd :rec :lines}, or nil" (atom nil))
(defn- building? "does the build started last still run (it writes its run list as it ends)" [] (boolean (when-let [[_ tmp] @building] (not (fs/file? tmp)))))

(defn- build-next!
  "starts the build that waits, unless one runs: two at a time would compile a definition both lack twice. A build that ended with
   nothing written lets none follow it: run-list! makes what is missing, or says why not"
  []
  (when (and @waiting (not (building?)))
    (built!)
    (let [{:keys [ctx rd rec lines]} @waiting tmp (str rd "/ahead." (fs/unique))]
      (reset! waiting nil)
      (when (fs/write-file (str tmp ".list") (str "root " rec "\n" lines))
        (reset! building [(h/proc-spawn [(b/aot ctx) "--records" (str tmp ".list") tmp] {:in :null :out :null :err :null}) tmp])))))

(defn- ahead!
  "the native objects of lines (a text of run-lines or object-lines), whose records are under rec, are built beside what follows. They
   are kept by content, so the program's run list (run-list!, which waits for this) finds them"
  [ctx rd rec lines]
  (reset! waiting {:ctx ctx :rd rd :rec rec :lines lines})
  (build-next!))

(def ^:private batch "the modules a build is started for while the records after them are still written" 800)

(defn- as-written!
  "what records/write is to tell of each definition it has written (its :wrote): their objects are built while it writes the others.
   MEASURED before (2027-01-01, usermanager's first launch, 4 cores): three stood idle for the 48 s of the write, and the program
   waited 25 s for its objects at the end"
  [ctx rd rec]
  (let [lines (atom [])]
    (fn [rel raw]
      (swap! lines into (records/object-lines rel raw))
      (when (and (>= (count @lines) batch) (not (building?)) (b/run-core ctx))
        (let [ls @lines] (reset! lines []) (ahead! ctx rd rec (str/join ls)))))))

(defn- writing "the file that names the callers (plan/callers) a harvest writes anew; it is there while it writes" [rd] (str rd "/writing"))
(defn- cut-off "what a run that was ended while it wrote had left to be written anew: names with their namespace, since every file has a __form0" [rd] (vec (remove str/blank? (str/split-lines (or (fs/read-text (writing rd)) "")))))

(defn- shown-path
  "the file `f` as clojure.main names a source: under a library root its path there, else under the working directory"
  [ctx f]
  (let [f (b/path ctx f)
        under (fn [r] (let [r (str (b/path ctx r) "/")] (when (str/starts-with? f r) (subs f (count r)))))]
    (or (some under (c/lib-roots ctx)) (under (:pwd ctx)) f)))

(defn- script-name
  "the program's own file `f` as clojure.main names a script: its path under the working directory, not under the library root that its folder is"
  [ctx f]
  (let [f (b/path ctx f) d (str (:pwd ctx) "/")] (if (str/starts-with? f d) (subs f (count d)) f)))

(defn- as-clojure
  "what clojure.main says of the compile error a compile's `log` holds (clj/compile-error), its place in one of `sources`, or nil"
  [log sources]
  (try (when-let [t (clj/compile-error log sources)] (first (clj/error-report t))) (catch :default _ nil)))

(defn- refused-at
  "the first of the session's E rows (`E <request> <root> <stage> ...`) that is of a file it was given, as clojure.main says it, with the
   file, line and column, or nil. mapping: run-requests'. A library's logical name is its path (run-incremental's libs), the
   program's own path is its folder's name (run-tree)"
  [ctx rd lay mapping rows erows]
  (let [files (into {} (map (fn [m] (let [i (.indexOf m "=")] [(.slice m 0 i) (.slice m (inc i) (str/last-index-of m ":"))])) mapping))]
    (some (fn [row]
            (let [[_ req root stage] (re-find #"^E ([0-9]+) ([0-9]+) ([^ ]+) " row) l (get files req)]
              (when l
                (let [path (str/replace (if (str/starts-with? l "lib") (subs l 3) (fs/basename rd)) "%" "/")
                      form (when-not (= stage "1") (b/root-form (or (fs/read-text (str lay "/" l)) "") (parse-long root) (b/kept-roots rows req)))]
                  (as-clojure (str "vs: compile: session: E row fails the compile: " row "\n" (if form (str "vs: compile: session: form " (pr-str form) "\n") ""))
                              [{:name ((if (str/starts-with? l "lib") shown-path script-name) ctx path) :text (fs/read-text path)}])))))
          erows)))

(defn- inc-harvest!
  "the program's changed and new definitions compiled and their records written into rec -> the session's directory,
   its dump the whole program (the caller links it, build.vs session-link!, and removes it), or true when the dump is no
   whole program's (a file stood as its records, a part of the served stream was given, or an X row of stages 0-3: the run
   session compiles it); false when the
   harvest session refused a form (the run session then compiles the file whole and reports it), the refusal written
   to <rec>/../harvest.refused (its E rows, unanswered requests, the session's exit and the tail of its stderr, or
   what threw). `steps` (inc-steps) are the bundles installed and the files loaded, in load order; before them the served
   stream's bundle `eve` (its eve.vsrb, or nil) as the compile installs it (build.vs compile-session) and the tree's type
   table. whole?: every file of the program is loaded. Under `--long-overflow throw` (the context's :long-overflow) the
   harvest session is launched in the mode — the word `ovfthrow` among its launch words (build.vs ovf-words) — and each
   record written says so (`overflow throw`). types: the type table's bundle, when the caller has it (its bytes); stamp!:
   stamps the records once they are written; <rec>/../made says then which names the write left with each source, a line each
   (made-names).
   Kept beside the records: <rec>/../empty, the forms that made no code (`<digest> <source>`), and
   <rec>/../harvest.unplaced, the writer's lines for the units it kept no record of: the records do not hold the whole
   program, so it is said, and a launch does not start from them. MEASURED before (2026-12-26): the writer's lines were
   discarded with the rest of its report, 102 of usermanager's 144 files among them"
  [ctx img key lay rec {:keys [steps types stream takes bundle-of lacks callers edited asks lacking other? keep-in taken] own :first} eve whole? stamp!]
  (let [known (into (served-names-given (:vsroot ctx) eve taken) own)
        rd (fs/dirname rec) w (str rd "/work") dumped (str rd "/dumped")
        base stream   ;; the stream's bundle; `stream` is the requests' below
        ;; what comes before the first file it compiles, after the stream's bundle: the session started ahead was given these of the
        ;; launch before, and stands when they are the first of this one's
        start (when (and types takes (empty? known) (seq edited))
                (into [[:inst "types.vsrb" types]] (map (fn [[op f b]] (case op :body [:inst f b] :file [op f (fs/read-text (str lay "/" f))] [op f b]))
                                                        (take-while (fn [[op f]] (or (= op :body) (= op :load) (and (= op :file) (= f (first carried))))) steps))))
        given (when (and @ahead start (= w (:w @ahead))) (:given @ahead))
        asked (when (and keep-in asks) @asks)   ;; as the tree is now: the write below changes it
        besides (when (and given asked) (library-lacking @ahead start asked lacking other?))   ;; a new program's
        more (when (and given (or besides (and (<= (count given) (count start)) (every? true? (map = given start)))))
               (plan/takes-lacking (:had @ahead) (fs/stat-sig eve) takes))
        before (when more (:before @ahead))
        has (if more (into (set (map second given)) (when besides (map second start))) #{})]   ;; besides is all of start it lacks
    (when-not more
      (ahead-end!)
      (fs/rm-rf w))
    (fs/rm-rf dumped)
    (fs/mkdirs w)
    (try
      (let [used (set (keep (fn [[op f]] (when (= op :inst) (fs/basename f))) steps))]
        (doseq [o (or (fs/list-names rd) [])] (when (and (str/starts-with? o "bundle-") (not (contains? used o))) (fs/rm-rf (str rd "/" o)))))
      (doseq [[op f b] steps]
        (when (and (= op :file) (not (contains? has f))) (fs/copy-file (str lay "/" f) (str w "/" f)))
        (when (and (or (= op :body) (= op :load)) (not (contains? has f))) (when-not (fs/write-file (str w "/" f) b) (throw (ex-info (str "cannot write " w "/" f) {})))))
      (let [ovf (b/ovf-words ctx)
            ;; the served stream's bundle first, as the compile's session installs it ahead of the program's
            pre (concat known
                        (when (and eve (not more) (cond stream (fs/write-file (str w "/eve.vsrb") @stream) :else (fs/copy-file eve (str w "/eve.vsrb")))) [[:inst "eve.vsrb"]])
                        (when (seq more) (fs/write-file (str w "/eve-more.vsrb") (bundle-of more)) [[:inst "eve-more.vsrb"]])
                        (when more (mapv (fn [[op f b]] (when-not (fs/write-file (str w "/" f) b) (throw (ex-info (str "cannot write " w "/" f) {}))) [(if (= op :load) :load :inst) f]) besides))
                        (if types
                          (when (and (not more) (fs/write-file (str w "/types.vsrb") types)) [[:inst "types.vsrb"]])
                          (when-let [t (type-bundle! w lay rec img)] [[:inst (fs/basename t)]])))
            steps (vec (concat pre (map (fn [[op f & more :as s]]
                                          (case op
                                            :inst (do (fs/copy-file f (str w "/" (fs/basename f))) [:inst (fs/basename f)])
                                            :body [:inst f]
                                            s))
                                        (remove (fn [[_ f]] (contains? has f)) steps))))
            ;; `lazy` with an `emit` before the dump, as the compile's session runs (build.vs compile-session) and a
            ;; mint does: without them a library's form compiled against a closure the session had not yet emitted.
            ;; MEASURED (2026-12-19 10:30 AM ET, usermanager's 143 libraries): `macros library` answered E rows
            ;; `E 25 … clo-a92dc7ba3a65ee5f` at javax/crypto/Cipher's load and the harvest was refused; the same
            ;; stream under `lazy macros library` with the emit answered none
            {:keys [stream mapping reqs insts]} (ses/run-requests steps before true)
            _ (step! rd (str "session's input written" (when more ", to the one started ahead")))
            heads (atom nil)   ;; of the records as they are: nothing writes one until this session's answers are read
            r (inc-session! ctx img w (into session-words ovf) stream (fn [] (reset! heads (records/heads rec))))
            _ (step! rd "session")
            {:keys [rows missing]} (ses/answer-rows (or (:out r) "") reqs)
            bad? (or missing (seq (ses/e-rows (vec (apply concat rows)))))
            prec (delay (records/parse-prec (or (fs/read-text (str w "/p.rec")) "")))
            ;; a session given only what is reached is believed when nothing it made names a definition it was not told of
            again (when lacks
                    (if bad?
                      :all
                      (seq (lacks (records/names-made @prec (apply concat rows) (map (fn [m] (parse-long (.slice m 0 (.indexOf m "=")))) mapping))))))]
       (step! rd "session's answers read")
       (if again
        {:more again}
        (if (or missing (seq (ses/e-rows (vec (apply concat rows)))))
          (do ;; said at once: MEASURED before (2026-12-31, a defn of usermanager's without parameters): the session knew the reason after
              ;; 20 s, and the file compiled whole after it said none 95 s later
              (when-let [t (let [rs (vec (apply concat rows))] (refused-at ctx rd lay mapping rs (ses/e-rows rs)))]
                (b/err! ctx (str (str/trim t) "\nvs: compiling the whole program to be sure\n")))
              (fs/write-file (str rd "/harvest.refused")
                             (str (if missing (str "unanswered requests: " (pr-str missing) "\n") "")
                                  (str/join "\n" (ses/e-rows (vec (apply concat rows)))) "\n"
                                  "session exit " (:exit r) (if (:signal r) (str " signal " (:signal r)) "") "\n"
                                  (let [e (or (:err r) "")] (subs e (max 0 (- (count e) 4000))))))
              false)
          (do (fs/write-file (str w "/harvest.rows") (str (str/join "\n" (apply concat rows)) "\n"))
              (plan/aside! rd)
              ;; a run ended between two of these writes would leave a caller's old record beside the new one of what it copied
              (when (seq callers) (fs/write-file (writing rd) (str/join "\n" callers)))
              (let [report (with-out-str (records/write lay w (str w "/harvest.rows") rec
                                                        (cond-> (into (conj mapping (str "--minter=" key) (str "--made=" rd "/made") "--load") (map (fn [i] (str "--inst=" i)) insts))
                                                          (seq ovf) (conj "--overflow=throw"))
                                                        nil (assoc (or @heads {}) :prec @prec :wrote (as-written! ctx rd rec))))
                    _ (step! rd "records written")
                    lost (lost-lines report)
                    gone (filterv (fn [l] (str/starts-with? l "RECORDS-LOST ")) (str/split-lines report))
                    loaded (set (keep (fn [[op f]] (when (= op :file) f)) steps))
                    none (keep (fn [l] (when (str/starts-with? l "RECORDS-EMPTY ") (subs l 14))) (str/split-lines report))]
               (if (seq gone)
                ;; the records stand as they were, and the launch says which would have gone
                (do (plan/back! rd)
                    (fs/write-file (str rd "/harvest.refused") (str (str/join "\n" gone) "\n"))
                    (b/err! ctx (str (str/join "\n" gone) "\n"))
                    false)
                (do
                 (lines-of-files (str rd "/empty") loaded none)
                 (if (seq lost)
                   (do (fs/write-file (str rd "/harvest.unplaced") (str (str/join "\n" lost) "\n"))
                       (b/err! ctx (str (str/join "\n" lost) "\n")))
                   (fs/unlink (str rd "/harvest.unplaced")))
                 (fs/unlink (str rd "/plan.aside"))
                 (stamp!)
                 (fs/unlink (writing rd))
                 (fs/unlink (str rd "/harvest.refused"))
                 (step! rd "records stamped")
                 ;; kept as asked for, not as given: it grows with no edit
                 (when (and start (not whole?) (or (nil? more) (seq more) (seq besides) (not= (count given) (count start))))
                   (ahead-keep! (or keep-in (ahead-dir rd edited)) @base (plan/takes-text (fs/stat-sig eve) takes) start asked))
                 ;; takes: the session was given a part of the served stream, and its dump lacks the rest. MEASURED before (2027-01-01, a
                 ;; two-file program with no ready-made core): such a dump was linked, 23,816 functions of 126,197, and every launch of
                 ;; the program ended at RUN-TRIP cohost.core/nary-inline
                 (if (and whole? (nil? takes) (pos? (or (fs/size (str w "/p.rec")) 0))
                          (not-any? b/session-bad-row? (concat (apply concat rows) (str/split-lines (or (:err r) ""))))
                          (fs/rename w dumped))
                   dumped
                   true))))))))
      (catch :default e
        (fs/write-file (str rd "/harvest.refused") (str "threw: " (ex-message e) "\n"))
        false)
      (finally (fs/rm-rf w)))))

(defn- reach-harvest!
  "inc-harvest! with what the loaded files reach (steps-of: given the names to give besides, inc-steps); asked again with a
   definition it named and was not told of, and once more with everything when a form was refused: a reach too small costs
   time, never another record. MEASURED before (2026-12-27, usermanager.controllers.user with nothing installed): its
   render-page compiled to other code, a call's rest arguments not packed, and the session said nothing"
  [ctx img key lay rec steps-of eve whole? stamp!]
  (loop [more []]
    (let [given (steps-of more) _ (step! (fs/dirname rec) "plan")
          r (inc-harvest! ctx img key lay rec given eve whole? stamp!) m (when (map? r) (:more r))]
      (if m (recur (if (or (= m :all) (every? (set more) m)) :all (into more m))) r))))

(def ^:private silent-heads
  "the heads whose forms make no code whatever the files before them say"
  #{"ns" "comment" "declare" "require" "use" "refer" "refer-clojure" "alias" "import" "in-ns" "set!" "quote" "var" "fn" "gen-class"})

(defn- silent-by-macro?
  "may form f, which made no code, make some once a file before it changes: a call of anything but silent-heads, or a
   reader conditional with a branch this dialect takes"
  [f]
  (let [f (str/triml f)]
    (cond (str/starts-with? f "#?") (or (str/includes? f ":clj ") (str/includes? f ":clj\n") (str/includes? f ":default"))
          (str/starts-with? f "(") (let [n (.-length f)
                                         e (loop [i 1] (if (and (< i n) (not (contains? #{32 9 10 13 12 40 41} (.charCodeAt f i)))) (recur (inc i)) i))]
                                     (not (contains? silent-heads (.slice f 1 e))))
          :else false)))

(defn- quiet? "has a file a form that made no code (empty: their digests) and may make some once a file before it changes" [forms empty]
  (boolean (some (fn [f] (and (silent-by-macro? f) (contains? empty (ses/sha f)))) forms)))

(defn- changed-files
  "the logical names of files ({:logical :forms} …, in load order) a harvest is to load: one with a stale record (of
   partition p), one with a form its records do not hold (run: records/program-run's), and, past the first of these, one
   with a form that made no code and may now (empty: the digests of such forms)"
  [files p run empty]
  (let [moved (into (set (map (fn [n] (:source (:record (get (:infos p) n)))) (:stale p))) (map first (:missing run)))]
    (loop [fs files out #{}]
      (if (empty? fs)
        out
        (let [{:keys [logical forms]} (first fs)]
          (recur (rest fs)
                 (if (or (contains? moved logical)
                         (and (seq out) (quiet? forms empty)))
                   (conj out logical)
                   out)))))))

(defn- run-list!
  "the program's run list made ready: the served stream's lines (stream: its file, or nil), those of the program's files
   before its own (libs) and its own (own: texts of run-lines, paths under rec), less the ready-made core's and its
   statements numbered, the objects it lacks built and no other (vs-aot --records) -> {:run its file, :core the core's
   module}, or nil when the core holds what the program does not (a program of another core)"
  [ctx rd core stream rec libs own]
  (let [f (str rd "/program.run") tmp (str f "." (fs/unique))]
    (when-not (fs/write-file (str tmp ".list")
                             (str "core " (:run core) "\n"
                                  (when stream (str "root " (:vsroot ctx) "/records\n" (or (fs/read-text stream) "") "\n"))
                                  "root " rec "\n" libs "program\n" own))
      (die (str "run: cannot write " tmp ".list") 74))
    (reset! waiting nil)
    (built!)
    (let [r (h/proc-run [(b/aot ctx) "--records" (str tmp ".list") tmp] {:in :null :out :capture :err :capture})]
      (fs/unlink (str tmp ".list"))
      (when-not (= 68 (:exit r))
        (when-not (and (= 0 (:exit r)) (fs/rename tmp f))
          (fs/unlink tmp)
          (die (str (:out r) (:err r) "vs: the program's records make no native code (vs-aot --records, exit " (:exit r) ")") (if (= 0 (:exit r)) 74 (:exit r))))
        {:run f :core (:wasm core)}))))

(defn- run-objects "the native objects a run list names" [f]
  (let [t (or (fs/read-text f) "")]
    (loop [p 0 out []]   ;; its first lines
      (if (= "objects " (subs t p (min (+ p 8) (.-length t))))
        (let [e (str/index-of t "\n" p)] (recur (inc e) (conj out (subs t (+ p 8) e))))
        out))))

;; THE LAUNCH: a program whose kept link stands runs it, deciding nothing. Composing the libraries, choosing the stream
;; and keying the link over every form are the compile's decisions; a launch whose inputs are the ones the kept link
;; was decided from (each file's stat signature: the program, every source its compose read and their directories, the
;; session image, the front, the served stream's bundle, the threads module itself) runs it at once, and any other
;; launch decides as before. MEASURED before (2026-12-20 7:57 AM ET, usermanager at a0ba3842b82, its link kept): the
;; second launch answered on 8080 after 44 s, of it ~22 s the front deciding again (two composes 6.4 s, the stream
;; choice ~4 s, the link's key over every form ~7 s) before the kept threads module ran.
(defn- front-vars "the variables this front reads, `<name>=<value>` in order" [ctx]
  (sort (keep (fn [[k v]]
                (when (and v (not= v "")
                           (not= k "VS_RUN_LAUNCH_AT")
                           (or (str/starts-with? k "VS_") (str/starts-with? k "XDG_") (= k "HOME") (= k "TMPDIR")))
                  (str k "=" v)))
              (:env ctx))))

(defn launch-file
  "THE LAUNCH's record for `abs`: <cache>/vs/run-launch/<key>, the key the launcher looked for and handed over
   (VS_RUN_LAUNCH_AT: `<key> <workers> <file>`, aot/vs.c run_fast) when it is this file's at these workers; else (no
   launcher in front, or a host whose launcher keeps none) a sha16 of the file, the workers, the tree and the variables
   this front reads"
  [ctx abs workers]
  (let [[at w f] (when-let [a (env ctx "VS_RUN_LAUNCH_AT")] (str/split a #" " 3))
        e (front-vars ctx)
        ;; a reported run's module carries vs.cohost.report, whose frame only a reported run takes out: `vs run x.vs` and
        ;; `vs -M x.vs` never serve each other's
        e (if (:report ctx) (conj (vec e) "reported") e)
        ;; `--long-overflow throw` is another program of the same file (its launch is never the launcher's: aot/vs.c
        ;; run_fast takes a file alone)
        e (if (= "throw" (:long-overflow ctx)) (conj (vec e) "long-overflow throw") e)]
    (str (b/cache-home ctx) "/vs/run-launch/"
         (if (and at (not (:report ctx)) (= w (str workers)) (= f abs))
           at
           (.slice (ses/sha (str "vs-run-launch 3\n" abs "\n" workers "\n" (:vsroot ctx) "\n" (str/join "\n" e))) 0 16)))))

(defn- dir-sig
  "a source folder's signature: the names a require can find in it, its folders' and its source files' (aot/vs.c
   run_dir_sig, the same names), or \"-\" when it cannot be listed"
  [p]
  (if-let [ns (fs/list-names p)]
    (.slice (ses/sha (str/join (map (fn [n] (str n "\n"))
                                    (sort (filter (fn [n] (and (not (str/starts-with? n "."))
                                                               (or (some (fn [x] (and (> (.-length n) (.-length x)) (str/ends-with? n x)))
                                                                         [".vs" ".clj" ".cljc" ".cljs" ".edn" ".java" ".class" ".jar"])
                                                                   (fs/directory? (str p "/" n)))))
                                                  ns)))))
            0 16)
    "-"))

(defn found-dirs
  "the folders whose listings decide where each of the source files `srcs` was found over `roots` (compose.vs lib-path:
   the first root that holds the name): a source's own folder, and in every root before its own the folder it would be
   in, or, where that is absent, the nearest one above it that exists (dir-sig lists a folder's folders too) up to the
   root itself. MEASURED before (2026-12-26): lx/a.vs written beside the program, whose library lx.a a later root held,
   and the next launch still ran the later root's"
  [roots srcs]
  (let [root-of (fn [p] (some (fn [r] (when (str/starts-with? p (str r "/")) r)) (sort-by (fn [r] (- (count r))) roots)))
        rels (distinct (map (fn [p] (let [r (root-of p)] [r (if r (fs/dirname (subs p (inc (count r)))) (fs/dirname p))])) srcs))
        near (fn [r rel] (loop [d (if (= rel ".") r (str r "/" rel))]
                           (if (or (= d r) (fs/directory? d)) d (recur (fs/dirname d)))))]
    (vec (distinct (mapcat (fn [[r rel]]
                             (if r (map (fn [x] (near x rel)) (concat (take-while (fn [x] (not= x r)) roots) [r])) [rel]))
                           rels)))))

(defn- launch-put!
  "THE LAUNCH's record written: how the program starts — from its records (run-list!'s {:run :core}), or the kept link
   {:dir :stem :rec :lay} (the records and sources its trap map reads) — the stat signature of every input and of what
   is started: the run list, the core and the objects, or the threads module (`f`; `-` for one that is not there, so a
   file that appears is noticed), and that of each folder an input's name was looked up in (`d`, dir-sig: found-dirs).
   sig-of, dir-of: the inputs' and the folders' signatures as they were when the inputs were read"
  [lf {:keys [run core dir stem rec lay]} inputs dirs sig-of dir-of]
  (let [ran (if run (into [run core] (run-objects run)) [(str dir "/" stem ".threads.wasm")])
        t (str "vs-run-launch 3\n" (if run (str "run " run "\ncore " core "\n") (str "dir " dir "\nstem " stem "\nrec " rec "\nlay " lay "\n"))
               (str/join "\n" (concat (map (fn [p] (str "f " (sig-of p) " " p)) (distinct inputs))
                                      (map (fn [p] (str "f " (or (fs/stat-sig p) "-") " " p)) ran)
                                      (map (fn [p] (str "d " (dir-of p) " " p)) dirs)))
               "\n")]
    (fs/mkdirs (fs/dirname lf))
    (when (fs/write-file (str lf ".tmp") t) (fs/rename (str lf ".tmp") lf))))

(defn- launch-hit
  "THE LAUNCH's record at `lf` when every file it names has the stat signature it recorded -> {:run :core}, or
   {:dir :stem :rec :lay}"
  [lf]
  (when-let [t (fs/read-text lf)]
    (let [ls (str/split-lines t)
          kv (fn [k] (some (fn [l] (when (str/starts-with? l (str k " ")) (subs l (inc (count k))))) ls))
          fl (filter (fn [l] (or (str/starts-with? l "f ") (str/starts-with? l "d "))) ls)]
      (when (and (= (first ls) "vs-run-launch 3") (seq fl) (or (and (kv "run") (kv "core")) (and (kv "dir") (kv "stem")))
                 (every? (fn [l] (let [r (subs l 2) i (.indexOf r " ")]
                                   (and (pos? i) (= (subs r 0 i) (let [p (subs r (inc i))]
                                                             (if (str/starts-with? l "d ") (dir-sig p) (or (fs/stat-sig p) "-")))))))
                         fl))
        {:run (kv "run") :core (kv "core") :dir (kv "dir") :stem (kv "stem") :rec (kv "rec") :lay (kv "lay")}))))

(declare trap-frames)

(defn- run-exec
  "the program started as `how` says (launch-put!): the ready-made core with its run list, or its kept link"
  [ctx {:keys [run core dir stem rec lay]} workers args capture]
  (if run
    (mesh-exec (assoc ctx :records run) core nil workers args capture)
    (mesh-exec ctx (str dir "/" stem ".threads.wasm") (str dir "/" stem ".threads.names") workers args capture
               (fn [] (b/mesh-link-map (assoc ctx :map-records rec :map-vsroot lay) dir stem)))))

(defn- launch-trapped
  "THE LAUNCH's trap: the kept link `h` ran from the launcher (aot/vs.c run_fast) and left a wasm backtrace. `tr` is its
   exit code and the file its stderr is kept in: the link's map attached and the frames printed, as mesh-exec does. A
   records' run has no map, and its backtrace already names each function"
  [ctx h tr]
  (let [i (.indexOf tr " ")
        ef (subs tr (inc i))
        p (str (:dir h) "/" (:stem h) ".threads")]
    (when-not (:run h)
      (b/mesh-link-map (assoc ctx :map-records (:rec h) :map-vsroot (:lay h)) (:dir h) (:stem h))
      (trap-frames ctx (str p ".wasm") ef (str p ".names")))
    {:exit (parse-long (subs tr 0 i)) :out ""}))

(defn- launch-run
  "THE LAUNCH of `file` (above) -> {:exit :out}, or nil when no kept link stands for its inputs (VS_RUN_LAUNCH=0 asks
   nothing)"
  [ctx file workers args capture]
  (let [abs (fs/abs-file (:pwd ctx) file)]
    (when (and (str/ends-with? abs ".vs") (not= "0" (env ctx "VS_RUN_SESSION")) (not= "0" (env ctx "VS_RUN_LAUNCH")))
      (when-let [h (launch-hit (launch-file ctx abs workers))]
        (if-let [tr (env ctx "VSRUN_TRAPPED")]
          (launch-trapped ctx h tr)
          (run-exec ctx h workers args capture))))))

(defn program-text
  "the program `abs` as THE INCREMENTAL RUN harvests and compiles it: as the compose reads it, on THE DEFAULT CORE with
   cohost.core's publics referred into its namespace (vs.main.compose core-surface-text); off the surface, the file's own
   text. MEASURED before (2026-12-24, pair 7f39dc69ba6be0c3): the harvest read the file's bytes, so the program's
   definitions called VS's own fns — its record of (def vfirst first) names the leaf `first` — while its libraries and
   every whole compile were on cohost's: (mod k 1200) 100 ns under `vs run`, 4,872 under VS_RUN_SESSION=0"
  [ctx abs]
  (c/core-surface-text ctx abs (or (fs/read-text abs) "")))

(defn- not-compiled
  "a run of `file` whose compile `c` ({:exit :log}) failed. A reported run's error is the compile's, as clojure.main
   reports it (clj/compile-error), and what the compile's session wrote goes to <cache>/vs/compile-error.log; any other
   run prints the log and then the same error's text. MEASURED before (2026-12-31, `vs run` of a file whose defn has no
   parameters): `X 2 0 881 defn expects parameter vector or arity list` was all it said, no file and no line. MEASURED before (2026-12-25): `vs -M -e '(+ 1 undefined-sym)'` printed the session's rows, about
   12,000 lines"
  [ctx cctx file c]
  (let [log (or (:log c) "") f (str (b/cache-home ctx) "/vs/compile-error.log")
        ;; lib-chain leaves the file itself out; a reported run's is in :sources
        sources (concat (or (:sources ctx) [{:name (script-name ctx file) :text (fs/read-text (b/path cctx file))}])
                        (map (fn [p] {:name (shown-path cctx p) :text (fs/read-text (b/path cctx p))}) (c/lib-chain cctx (b/path cctx file))))]
    (if-not (:report ctx)
     (let [mark? (fn [l] (or (str/starts-with? l "vs: compile: session: form ") (str/starts-with? l "vs: compile: session: rest ")))]
      (b/err! ctx (str (str/join "\n" (remove mark? (str/split log "\n" -1)))
                       (if-let [t (as-clojure log sources)] (str (str/trim t) "\n") "")))
      {:exit (:exit c) :out ""})
     (do
      (fs/mkdirs (fs/dirname f))
      (fs/write-file f log)
      (if-let [t (clj/compile-error log sources)]
        (reset! (:report ctx) t)
        (b/err! ctx (str (str/join (map (fn [l] (str l "\n")) (filter (fn [l] (str/starts-with? l "vs: ")) (str/split-lines log))))
                         "vs: the compile's log is " f "\n")))
      {:exit 1 :out ""}))))

(def ^:private names-forms
  "the top-level forms that say what a name means, beside the definitions"
  ["(ns" "(require" "(use" "(refer" "(refer-clojure" "(alias" "(import" "(in-ns"])

(defn- names-text
  "the forms of a unit that say what its names mean (names-forms). The reporter's require (vs.cohost.report, compose.vs)
   names nothing and is left out: `vs run x.vs` and `vs -M x.vs` share records"
  [forms]
  (let [head? (fn [f h] (and (str/starts-with? f h) (> (.-length f) (.-length h)) (contains? #{32 9 10 12 13 41} (.charCodeAt f (.-length h)))))]
    (str/replace (str/join "\n" (filter (fn [f] (some (fn [h] (head? f h)) names-forms)) (map str/triml forms))) " [vs.cohost.report]" "")))

(defn- heads-mark "of the names a unit's forms define" [forms] (ses/sha (str/join "\n" (sort (keep ses/def-head forms)))))

(defn- word-in? "is w in the text t with no more of a word after it: `(use` is not in `(user`" [t w]
  (let [n (.-length w)]
    (loop [p 0]
      (let [i (records/find-bytes t w p)]
        (cond (neg? i) false
              (and (< (+ i n) (.-length t)) (not (contains? #{32 9 10 12 13 34 39 40 41 44 59 91 93 123 125} (.charCodeAt t (+ i n))))) (recur (inc i))   ;; space and " ' ( ) , ; [ ] { }
              :else true)))))

(defn- unit-marks
  "what the names in each unit's definitions mean, as far as the unit's own text and the core say it -> {logical {:mark :nt
   :all}}. A unit is {:logical :ns :forms}, its text as the compose reads it. A mark is of the core, of the unit's ns form
   with the requires this front wrote into it, of its other top-level require, use, refer, alias and import forms (:nt, their
   digest), and, when one of them takes every name of a namespace (:refer :all, use), of all the names defined by the units
   it may mean (:all, their logical names)"
  [ctx units]
  (let [core (c/core-surface-key (dissoc ctx :report-of))
        ;; the names of the units a text may name: by the last part of the namespace and what stands before it, so a prefix list
        ;; names it too; a unit with no ns form is a part of another's namespace, and counts for every text. MEASURED before
        ;; (2026-12-31, usermanager's files with [hiccup.util] required besides): by its last part alone a namespace was meant by
        ;; every text with the word util in it, and `(use` was seen in the words `(usermanager's`: 261 files were compiled again
        every (memo1 (fn [seen] (str/join "\n" (sort (keep (fn [[n f]] (when-let [d (ses/def-head f)] (str n "/" d)))
                                                             (mapcat (fn [u] (map (fn [f] [(:ns u) f]) (:forms u))) (filter (fn [u] (contains? seen (:logical u))) units)))))))
        named-in (fn [t] (set (map :logical (filter (fn [u] (let [n (:ns u)] (or (= n "user") (let [i (.lastIndexOf n ".")] (and (str/includes? t (subs n (inc i))) (or (neg? i) (str/includes? t (subs n 0 i)))))))) units))))]
    (into {} (map (fn [u]
                    (let [t (names-text (:forms u))
                          all (when (some (fn [x] (word-in? t x)) [":all" "(:use" "(use"]) (named-in t))]
                      [(:logical u) {:mark (ses/sha (str core "\n" t (when all (str "\n" (every all))))) :nt (ses/sha t) :all all}]))
                  units))))

(defn meanings "each unit's mark (unit-marks): {logical mark}" [ctx units]
  (into {} (map (fn [[l m]] [l (:mark m)]) (unit-marks ctx units))))

(defn- record-files "the files the records in the folder d say they come from, a set" [d]
  (set (keep (fn [n] (some (fn [l] (when (str/starts-with? l "source ") (subs l 7)))
                           (butlast (str/split (or (fs/read-text (str d "/" n "/record")) "") #"\n" 5))))
             (or (fs/list-names d) []))))

(defn meaning-check!
  "The records of every unit whose mark (meanings) is not the one they were compiled under are set aside, and the marks kept
   beside them (<rd>/meanings, `<mark> <logical>` lines) -> the logical names of the units that have none now. A record is
   reused by its form's text and by the records it was built against (ses/partition-set); neither says that a name in it now
   means something else. A whole file's definitions are compiled again, and those built against them. MEASURED before
   (2026-12-26): a program run on the default core, then unchanged on VS's own, was refused with the first run's records in
   it (`E 7 230 … cohost.core/merge`).
   Set aside is one step back, not gone: <rd>/moved/<namespace> with <rd>/moved/<namespace>.marks (the marks it was compiled
   under, then the namespace's lines of <rd>/empty), and what lies there comes back when its marks are the ones of this
   launch. MEASURED before (2026-12-27, usermanager): the records were deleted before the compile that replaces them had
   succeeded; it was refused, and the old text's 272 definitions were compiled again too.
   A file's records are those that say it is their source, in whatever folder: it may define names in a second namespace, and
   a rest arm or a body of its own has a marked name (`%01va<ns>`, `%01hb<ns>`), a folder beside. The closures (`_`) stay:
   each is named by its content. MEASURED before (2026-12-30): the folder of the file's own namespace alone was set aside; of a
   file that makes q/h after `(ns q)` and got a second (in-ns 'q), q/h stood and its form's other record was gone, and the
   write that followed was refused at every launch (RECORDS-LOST d.vs q/h)
   The marks of these units are taken out first and written last, and records with no mark are never set aside: a launch
   stopped between compiles them again and never reads one under another's mark"
  [ctx rd rec units now]
  (let [f (str rd "/meanings") aside (str rd "/moved") empties (str rd "/empty")
        said (fn [l] (let [i (.indexOf l " ")] (when (pos? i) [(subs l (inc i)) (subs l 0 i)])))
        old (into {} (keep said (str/split-lines (or (fs/read-text f) ""))))
        moved (filterv (fn [u] (not= (get old (:logical u)) (get now (:logical u)))) units)
        put! (fn [m] (when (fs/write-file (str f ".tmp") (str/join (map (fn [[l m]] (str m " " l "\n")) (sort-by first m))))
                       (fs/rename (str f ".tmp") f)))
        ;; the units of a folder, found once for all. MEASURED before (2026-12-30, usermanager's first launch, 155 files): each
        ;; folder asked every unit for its folder's name, 8,266 and 11,460 ms to lay the files out; 2,816 to 3,480 before that
        by-dir (delay (group-by (fn [u] (ses/esc (:ns u))) units))
        own (fn [d] (map :logical (get @by-dir d)))
        marks (fn [m ls] (when (every? m ls) (str/join (map (fn [l] (str (m l) " " l "\n")) ls))))
        back (when (seq moved)
               (put! (apply dissoc old (map :logical moved)))
               (fs/mkdirs aside)
               (let [went (set (map :logical moved))
                     from (into {} (map (fn [d] [d (record-files (str rec "/" d))]) (remove (fn [d] (= d "_")) (or (fs/list-names rec) []))))
                     notes (into {} (keep (fn [x] (when (str/ends-with? x ".marks")
                                                    [(subs x 0 (- (count x) 6)) (str/split (or (fs/read-text (str aside "/" x)) "") #"--\n" 2)]))
                                          (or (fs/list-names aside) [])))
                     dirs (sort (into (set (map (fn [u] (ses/esc (:ns u))) moved))
                                      (concat (keep (fn [[d ls]] (when (some went ls) d)) from)
                                              (keep (fn [[d [was]]] (when (some went (map first (keep said (str/split-lines was)))) d)) notes))))
                     none (remove (fn [l] (= l "")) (str/split-lines (or (fs/read-text empties) "")))
                     of-files (fn [ls lines] (filter (fn [l] (contains? ls (subs l (inc (.indexOf l " "))))) lines))
                     gone (into went (mapcat own dirs))
                     again (vec (keep (fn [n]
                                        (let [d (str rec "/" n) a (str aside "/" n) note (str a ".marks") t (str a ".tmp")
                                              ls (sort (into (get from n #{}) (own n)))
                                              [was were] (get notes n)
                                              kept (into {} (keep said (str/split-lines (or was ""))))
                                              back? (and (some? were) (every? kept (own n)) (every? (fn [[l m]] (= m (get now l))) kept) (fs/directory? a))
                                              here (when (fs/directory? d) (marks old ls))]
                                          (fs/unlink note)
                                          (fs/rm-rf t)
                                          (if here (fs/rename d t) (fs/rm-rf d))
                                          (when back? (fs/rename a d))
                                          (when here
                                            (fs/rm-rf a)
                                            (when (fs/rename t a) (fs/write-file note (str here "--\n" (str/join (map (fn [l] (str l "\n")) (of-files (set ls) none)))))))
                                          (when back? [(own n) (str/split-lines were)])))
                                      dirs))]
                 (lines-of-files empties gone (distinct (of-files gone (mapcat second again))))
                 (mapcat first again)))]
    (when (seq moved) (put! (merge old now)))
    (vec (remove (set back) (map :logical moved)))))

(defn- run-tree
  "the records tree of the program abs under the session image img -> {:key :rd :lay :rec :long-overflow}.
   THE OVERFLOW MODE (build.vs ovf-words): a `--long-overflow throw` program's records live in a tree of their own (the
   mode joins the key's hashed text; nothing for the default, so its key is what it was). A session serves an installed
   record by its form's span, whatever mode compiled it, so the two modes' records must never share a tree; partition-set
   also reads each record's own `overflow` line"
  [ctx img abs]
  (let [long-overflow (when (= "throw" (:long-overflow ctx)) "throw")
        key (.slice (ses/sha (str img "\n" (fs/stat-sig img) (if long-overflow "\nlong-overflow throw" "")
                                  ;; THE WRITER'S RULE: raised with every change to what records.vs writes of a record's
                                  ;; dependencies, so no record of an older writer is trusted (2: what its load was;
                                  ;; 3: the copies an unhoisted definition holds)
                                  "\nrecords 3")) 0 16)
        rd (str (b/cache-home ctx) "/vs/run-records/" key "/" (str/replace abs "/" "%"))]
    {:key key :rd rd :lay (str rd "/src") :rec (str rd "/records") :long-overflow long-overflow}))

(defn- plan-vars "what a plan was decided under beside its files: the variables this front reads, the core's surface, a reported run's file" [ctx]
  (ses/sha (str (str/join "\n" (front-vars ctx)) "\n" (:vsroot ctx) "\n" (:pwd ctx) "\n" (c/core-surface-key ctx) "\n" (or (:report-of ctx) "-"))))

(defn- run-inputs
  "the files beside a program's sources that decide how it starts: itself, the working directory's deps.edn (it names roots:
   compose.vs project-paths), the session image, the served stream's bundle, the front"
  [ctx abs img eve]
  (concat [abs img (fs/absolute (:pwd ctx) "deps.edn")] (when eve [eve]) (when-let [f (env ctx "VS_FRONT")] [(b/path ctx f)])))

(defn- stream-bundle [ctx]
  (let [u (env ctx "VS_EVE_STREAM_USE")] (when (and u (pos? (or (fs/size (str u "/eve.vsrb")) 0))) (str u "/eve.vsrb"))))

(defn- start-list!
  "the run list of a program's files (units: their {:clos :run}, in load order, its own the last), made ready (run-list!)"
  [ctx rd rec core units]
  (let [have (atom #{}) libs (records/run-order (butlast units) have) own (records/run-order [(last units)] have)]
    (run-list! ctx rd core (when-let [u (env ctx "VS_EVE_STREAM_USE")] (str u "/run")) rec libs own)))

(defn- none-of "the digests of the forms of the tree rd that make no code" [rd]
  (set (keep (fn [l] (let [i (.indexOf l " ")] (when (pos? i) (subs l 0 i)))) (str/split-lines (or (fs/read-text (str rd "/empty")) "")))))

(defn- give-store!
  "the files us ({:logical :mark :text :forms}) given to the library store: the program has its own records, so a store that
   cannot be written costs the next program a compile, not this one its start"
  [ctx key rec empty us]
  (try (libstore/give! (str (b/cache-home ctx) "/vs/library-records/" key) rec empty (str (fs/dirname rec) "/units") us)
       (catch :default e (b/err! ctx (str "vs: the library store was not written: " (ex-message e) "\n")))))

(defn- from-parts
  "THE INCREMENTAL RUN of a program from its files' parts (plan.vs keep-unit!) -> {:exit :out}, or nil, as planned-run's: pl is its
   plan; edited, {logical file}, the files whose text is not the one their parts are of (:text :forms :nsf :digs :nt :heads,
   :old the text they are of): those of a plan that stands (planned-run), or the files of a program that is new, whose
   libraries stand in the store (run-incremental) and whose own have no parts, so that all they define is new. seat?: may what
   this launch decides be kept (seat-there?). ahead?: is there enough to build that it starts beside what follows (ahead!).
   keep-in: of a new program, where what its session is given of the libraries is kept (ahead-keep!)"
  [{:keys [ctx0 ctx abs key rd lay rec img core pl edited moved none sig-of dir-of seat? ahead? keep-in]} workers args capture]
  (let [units (:units pl) own (:logical (peek units))
        parts (if (seq edited) (mapv (fn [u] [(:logical u) (plan/deps-part rd (:logical u))]) units) [])
        part-of (into {} parts)
        _ (when (seq edited) (step! rd "parts read"))
        gone (vec (mapcat (fn [[l u]] (let [now (set (:digs u))] (map :name (remove (fn [d] (contains? now (:dig d))) (plan/defs-in (get part-of l)))))) edited))
        callers (into #{} (mapcat (fn [[l u]] (let [ds (group-by :dig (plan/defs-in (get part-of l))) now (set (:digs u))]
                                                (plan/callers (:forms u) (fn [f] (map :name (get ds (ses/sha f))))
                                                              (into (vec (mapcat (fn [[d vs]] (when-not (contains? now d) (map :name vs))) ds))
                                                                    (keep (fn [f] (when-not (contains? ds (ses/sha f)) (ses/def-head f)))) (:forms u))))))
                      edited)
        against (if (or (seq gone) (seq callers)) (plan/dependents parts (into gone callers) true) {})
        ;; and those a form added or taken away above them, or above what they call, makes to be built otherwise
        turned (let [now (fn [l] (or (fs/read-text (str lay "/" l)) ""))]
                 (plan/turned parts (set (keys edited)) (fn [l] (if-let [u (get edited l)] (:old u) (now l))) (fn [l] (if-let [u (get edited l)] (:text u) (now l)))))
        _ (when (seq edited) (step! rd "what the edits reach"))
        stale (-> (set gone) (into callers) (into (keys against)) (into (keys turned)))
        had (fn [l] (into none (map :dig (plan/defs-in (get part-of l)))))
        new? (fn [[l u]] (some (complement (had l)) (:digs u)))
        first-loaded (-> (into (set (vals against)) (vals turned))
                         (into (map first (filter new? edited)))
                         (into (keep (fn [[l u]] (when (some (fn [d] (contains? stale (:name d))) (plan/defs-in (get part-of l))) l)) edited)))
        loaded (loop [us units out #{}]
                 (if (empty? us) out
                     (let [u (first us) l (:logical u) quiet (if-let [e (get edited l)] (quiet? (:forms e) none) (:quiet u))]
                       (recur (rest us) (if (or (contains? first-loaded l) (and (seq out) quiet)) (conj out l) out)))))
        texts-mark (ses/sha (str/join "\n" (map (fn [u] (if-let [e (get edited (:logical u))] (ses/sha (:text e)) (:tsha u))) units)))
        lim (when (ses/builder-types? img) (ses/type-limit img))
        stamped (atom nil)]
    (when-not (and (seq loaded) (= texts-mark (fs/read-text (str rd "/partial"))))
      (doseq [[l u] edited]
        (fs/mkdirs (str rd "/units"))
        (fs/write-file (str rd "/units/" l ".src") (:old u))
        (fs/write-file (str lay "/" l) (:text u)))
      (let [;; the files that stand and whose names a loaded one may take whole: their ns form is needed too (names-given).
            ;; MEASURED before (2026-12-30): it was nil, the names were declared in no namespace, and the edit of a file with
            ;; `:refer :all` was refused, `Unable to resolve symbol: twice in this context`, and the program linked whole
            whole (let [taken (taken-whole (into {} (map (fn [u] [(:logical u) (:all u)]) units)) loaded)]
                    (into {} (keep (fn [u] (when (and (contains? taken (:logical u)) (not (contains? loaded (:logical u))) (not= "user" (:ns u))) [(:logical u) (:ns u)])) units)))
            files (mapv (fn [u] (let [l (:logical u)]
                                  {:logical l :mark (:mark u) :nsf (when (or (contains? loaded l) (contains? whole l))
                                                     (or (:nsf (get edited l)) (ses/ns-form (ses/split-forms (fs/read-text (str lay "/" l))))))})) units)
            fns (into {} (map (fn [l] [l (let [now (some-> (get edited l) :digs set)
                                               twice (ses/twice-defined (or (:forms (get edited l)) (ses/split-forms (or (fs/read-text (str lay "/" l)) ""))))]
                                           (keep (fn [d] (when (and (= "f" (:kind d)) (not (contains? stale (:name d))) (not (contains? twice (:dig d))) (or (nil? now) (contains? now (:dig d)))) (:name d)))
                                                 (plan/defs-in (get part-of l))))]) loaded))
            _ (step! rd "files to load")
            ;; the names each loaded file has now; every definition built against a name that came, went or came
            ;; out other than it was is stamped again
            stamp! (fn []
                     (let [made (made-names rd)
                           had (into {} (mapcat (fn [l] (map (fn [d] [(:name d) (:sha d)]) (plan/defs-in (get part-of l)))) loaded))
                           has (set (mapcat (fn [l] (get made l)) loaded))
                           came (remove (fn [n] (contains? had n)) has)
                           at (second (records/named-records rec []))
                           sha12 (fn [n] (when-let [[_ r] (at n)] (subs (records/record-digest (:raw r)) 0 12)))
                           other (vec (remove (fn [n] (= (get had n) (sha12 n))) (keys had)))
                           touched (plan/dependents parts (into other came) false)]
                       (reset! stamped {:made made :outside (remove (fn [[n l]] (contains? loaded l)) (plan/dependents parts other false))})
                       (records/stamp-some lay rec (vec (into has (filter (fn [n] (some? (at n))) (keys touched)))))))
            hv (if (empty? loaded) (do (ahead-end!) true)
                   (do (fs/write-file (str rd "/harvest.loaded") (str/join (map (fn [l] (str (if-let [e (get edited l)] (count (remove (had l) (:digs e))) 0) " " l "\n"))
                                                                             (filter loaded (map :logical units)))))
                       (reach-harvest! ctx img key lay rec (fn [more] (assoc (inc-steps rd lay rec img files loaded fns whole (stream-bundle ctx) (j/java-builtin ctx) more) :callers callers :edited (keys edited) :keep-in keep-in)) (stream-bundle ctx) (= (count loaded) (count units)) stamp!)))
            _ (when (string? hv) (fs/rm-rf hv))
            _ (when-not hv (fs/write-file (str rd "/partial") texts-mark))
            none (none-of rd)
            text-of (fn [l] (or (:text (get edited l)) (fs/read-text (str lay "/" l))))
            names-of (fn [l] (if (contains? loaded l) (get-in @stamped [:made l]) (map :name (plan/defs-in (get part-of l)))))
            redone (when (and hv (empty? (:outside @stamped)) (not (fs/file? (str rd "/harvest.unplaced"))))
                     (into {} (map (fn [l] (let [[rs at] (records/named-records rec (names-of l))]
                                             [l [(records/file-unit rs (text-of l) none at) at]]))
                                   (into loaded (keys edited)))))]
        (when (and redone (every? (fn [[_ [u _]]] (empty? (:missing u))) redone))
          (let [units (mapv (fn [u] (let [l (:logical u)]
                                      (if-let [e (get edited l)]
                                        (assoc u :heads (:heads e) :tsha (ses/sha (:text e)) :quiet (quiet? (:forms e) none))
                                        u))) units)
                shared (let [ds (when (seq loaded) (mine ctx))]
                         (filterv (fn [u] (and (contains? loaded (:logical u)) (not= own (:logical u)) (str/starts-with? (:path u) "/")
                                               (not-any? (fn [d] (fs/under? (:path u) d)) ds))) units))
                _ (when ahead? (ahead! ctx rd rec (records/run-order (keep (fn [u] (first (get redone (:logical u)))) units) (atom #{}))))
                _ (doseq [[l [u at]] redone] (build-next!) (plan/keep-unit! rd rec l u at (fn [_] nil) lim (not (contains? loaded l))))
                _ (step! rd "parts of the files kept")
                keep? (seat?)
                run-units (mapv (fn [u] (or (first (get redone (:logical u))) (plan/run-part rd (:logical u)))) units)
                how (when (every? some? run-units) (start-list! ctx rd rec core run-units))
                _ (step! rd "objects and run list")]
            (when (seq shared)
              (give-store! ctx key rec none (map (fn [u] (let [t (text-of (:logical u))] (assoc u :text t :forms (ses/split-forms t)))) shared)))
            (when how
              (when (and keep? (or (seq moved) (seq loaded)))
                (plan/write! rd (assoc pl :units units :files (map (fn [[_ f]] [(sig-of f) f]) (:files pl)) :dirs (map (fn [[s _ d]] [s (sig-of d) d]) (:dirs pl)))))
              (fs/unlink (str rd "/partial"))
              (when keep? (launch-put! (launch-file ctx0 abs workers) how (map second (:files pl)) (map peek (:dirs pl)) sig-of dir-of))
              (run-exec ctx how workers args capture))))))))

(defn- planned-run
  "THE INCREMENTAL RUN of a program whose plan stands (plan.vs) -> {:exit :out}, or nil: decide it as a first launch does.
   Nothing whose inputs did not change is decided again, and no file's text or records are read but those of a file that
   changed: its text is read, is of the facts the choice of the program's files read in it before (plan/facts) and gives
   its names the same meaning (unit-marks), so the files, their order and the served stream stand; the definitions gone
   from it, and those of any file built against them (plan/dependents), say which files the harvest loads (changed-files'
   rule); every other file stands as its kept install entries. The harvest's records are then judged as they are written:
   each form of a loaded file has one, and no file that was not loaded was built against a definition that came out other
   than it was. Anything else — a folder that lists another name, a moved image, front or stream, a file of new facts, a
   refused harvest — is nil"
  [ctx0 file workers args capture]
  (let [_ (step! nil "front started") abs (fs/abs-file (:pwd ctx0) file) img0 (when (and (str/ends-with? abs ".vs") (not= "0" (env ctx0 "VS_RUN_SESSION"))) (b/session-image ctx0))
        img (when img0 (b/path ctx0 img0))
        {:keys [key rd lay rec]} (when (and img (fs/file? img) (fs/file? abs)) (run-tree ctx0 img abs))
        pl (when (and rd (not (fs/file? (str rd "/session.unfit"))) (not (fs/file? (str rd "/harvest.unplaced")))) (plan/read-plan rd (plan-vars ctx0)))
        core (when pl (b/run-core ctx0))]
    (when pl (step! nil "plan read"))
    (when core
      (let [ctx (plan/context (b/table-ctx ctx0) pl)
            sig-of (memo1 (fn [p] (or (fs/stat-sig p) "-")))
            ;; a folder is listed only when it is not the one the plan listed: a name that comes or goes changes its own
            ;; signature. MEASURED before (2026-12-31, usermanager, one line edited): its 172 folders were listed, 0.7 s
            listed (into {} (map (fn [[s t d]] [d [s t]]) (:dirs pl)))
            dir-of (memo1 (fn [d] (let [now (sig-of d) [s t] (get listed d)] (if (= t now) s (dir-sig d)))))
            units (:units pl)
            by-path (into {} (map (fn [u] [(fs/absolute (:pwd ctx0) (:path u)) u]) units))
            moved (mapv second (remove (fn [[s f]] (= s (sig-of f))) (:files pl)))
            own (:logical (peek units))
            none (none-of rd)
            ;; a file as this launch reads it, or as the plan did
            read-unit (fn [u]
                        (let [own? (= own (:logical u)) p (:path u)
                              t (if own? (program-text ctx abs)
                                    (str (if (:dial pl) (str "#vs/dialect \"" (c/read-dialect ctx p) "\"\n") "") (or (c/read-source ctx p) "") "\n"))]
                          (when-not (= (:tsha u) (ses/sha t)) (assoc u :text t))))
            old-text (fn [u] (some (fn [f] (let [t (fs/read-text f)] (when (and t (= (:tsha u) (ses/sha t))) t)))
                                   [(str lay "/" (:logical u)) (str rd "/units/" (:logical u) ".src")]))]
        (when (and (seq moved) (every? (fn [f] (contains? by-path f)) moved)) (ahead-start! ctx img rd (ahead-dir rd (map (fn [f] (:logical (get by-path f))) moved))))
        (when (and (every? (fn [f] (and (contains? by-path f) (fs/file? f))) moved) (every? (fn [[s _ d]] (= s (dir-of d))) (:dirs pl)))
          (let [_ (step! nil "files and folders looked at") edited (into {} (keep (fn [f] (when-let [u (read-unit (get by-path f))]
                                                (let [fs (ses/split-forms (:text u)) nsf (ses/ns-form fs)]
                                                  [(:logical u) (assoc u :forms fs :nsf (or nsf (when (= own (:logical u)) "(ns user)")) :digs (mapv ses/sha fs)
                                                                       :nt (ses/sha (names-text fs)) :heads (heads-mark fs) :old (old-text u) :was u)])))
                                      moved))
                was (into {} (map (fn [u] [(:logical u) u]) units))
                same? (fn [u]
                        (let [w (get was (:logical u)) p (:path u)]
                          (and (:old u) (:nsf u) (= (:nt u) (:nt w))
                               (or (= (:heads u) (:heads w)) (not-any? (fn [x] (some (fn [l] (= l (:logical u))) (:all x))) units))
                               (let [f (plan/facts ctx p (:text u) (:java pl))] (and f (= f (plan/facts ctx p (:old u) (:java pl)))))
                               ;; a program that called no macro of its served stream, and calls one now, takes the stream another way
                               (or (:session pl) (nil? (:use pl)) (not (b/calls-served-macro? (:use pl) (fs/absolute (:pwd ctx0) p)))))))]
            (when (every? same? (vals edited))
              (when (seq edited) (step! rd "changed files read"))
              (from-parts {:ctx0 ctx0 :ctx ctx :abs abs :key key :rd rd :lay lay :rec rec :img img :core core :pl pl :edited edited :none none
                           :moved moved :sig-of sig-of :dir-of dir-of :seat? (fn [] true)} workers args capture))))))))

(defn- ours?
  "is the library of this path one of vs's own, whose requires are not looked up (build.vs missing-ns)"
  [ctx]
  (fn [p] (boolean (some (fn [d] (str/starts-with? p (str (:vsroot ctx) d))) ["/src/" "/vendor/"]))))

(defn- run-incremental
  "THE INCREMENTAL RUN of `file` (above) -> {:exit :out}, or nil when it does not serve this run (no session image, a
   file that is not .vs, a program whose prelude is more than its libraries, VS_RUN_SESSION=0): the caller runs it
   whole. A prelude is what the whole compile links ahead of the file (build.vs compose's :pre): clojure.test's
   runtime (src/vs/kernel/wasm/vs1_clojure_test.vs, for a file that names clojure.test), carried data, eve's shapes.
   A prelude of libraries alone (compose :lib-pieces) is served: each library's definitions are records of the
   program's tree, harvested in load order before the program's, and installed with them (2026-12-19).
   THE SESSION's harvest and compile here read the file alone, so a served run of such a file lost them. MEASURED
   before (2026-12-12 8:38-8:43 PM ET, pair 3d8cfced6b2864da): `vs run test/vs/c2_assoc3_test.vs` and a probe file
   whose first deftest is (is (= 1 1)) each read `RUN-TRIP form 1 report-pass!` (exit 1) — report-pass! is the runtime's —
   while `vs test` (the whole compile, the runtime linked) passed them, and VS_RUN_SESSION=0 runs printed 12 passed and
   2 passed."
  [ctx file workers args capture]
  (let [_ (step! nil "front started") ctx0 ctx
        ;; where what its session is given of the libraries is kept, when it is a new program; and its session, started with what stands there
        keep-in (when-let [img (when (and (str/ends-with? file ".vs") (fs/file? (fs/abs-file (:pwd ctx) file))) (b/session-image ctx))]
                  (let [img (b/path ctx img) {:keys [key rd rec]} (run-tree ctx img (fs/abs-file (:pwd ctx) file))]
                    (when (empty? (or (fs/list-names rec) []))
                      (let [d (library-ahead-dir ctx key)] (when-not (= "0" (env ctx "VS_RUN_SESSION")) (ahead-start! ctx img rd d)) d))))
        ctx (if (str/ends-with? file ".vs") (seated ctx file) ctx)   ;; ctx0: the caller's: a program no session holds is compiled whole with it (mesh-run, as run-program would)
        _ (step! nil "seat")
        img (b/session-image ctx)
        abs (fs/abs-file (:pwd ctx) file)
        ;; each input's signature from before its text is read: one edited meanwhile is seen by the next launch
        sig-of (memo1 (fn [p] (or (fs/stat-sig p) "-")))
        dir-of (memo1 (fn [d] (sig-of d) (dir-sig d)))
        _ (sig-of abs)
        ;; the compile's own decision (build.vs served-ctx, as compile-here makes it): the libraries the served stream
        ;; carries leave the composed chain, and its bundle is installed instead. MEASURED before (2026-12-19 7:30 AM ET,
        ;; a two-line program requiring one library): composed without it, the chain held 165 libraries — the Java
        ;; prelude and clojure.lang the stream serves — and the harvest session compiled them all, 28 min, unfinished
        ctx (if (and img (str/ends-with? abs ".vs") (fs/file? abs)) (b/served-ctx ctx abs) ctx)
        _ (step! nil "stream chosen")
        cm (when (and img (str/ends-with? abs ".vs") (not= "0" (env ctx "VS_RUN_SESSION"))
                      (fs/file? (b/path ctx img)) (fs/file? abs))
             (b/compose ctx abs false))
        _ (step! nil "composed")
        ;; a required namespace nothing serves ends the run with its name (located). MEASURED before (2026-12-28): (ns m (:require
        ;; [k.c :as c])) (println (c/u 1)) with no k/c anywhere was compiled and ran, "Attempting to call unbound fn: #'k.c/u"
        missing? (boolean (and cm (b/missing-ns ctx abs (ours? ctx))))
        _ (when missing? (ahead-end!))
        _ (step! nil "requires looked up")
        eve (when-not missing? (stream-bundle ctx))]
    (if missing? :missing
    ;; no prelude, or one of libraries alone (and the stream's shapes): :lib-pieces, empty when no library is left
    (when (and cm (or (nil? (:pre cm)) (some? (:lib-pieces cm))))
      (let [img (b/path ctx img)
            ;; the program's libraries (build.vs compose :lib-pieces), each kept in the records tree as its own
            ;; source: the prelude's piece for it, under its path with `/` spelled `%` — so a library's definitions are
            ;; records of this run's tree, reused by their spans as the program's own are
            libs (mapv (fn [[l text]] (let [fs0 (ses/split-forms text)]
                                         {:logical (str "lib" (str/replace l "/" "%")) :path l :text text
                                          :nsf (ses/ns-form fs0) :forms fs0}))
                       (:lib-pieces cm))
            raw (program-text ctx abs)
            forms (ses/split-forms raw)
            nsf0 (ses/ns-form forms)
            nsn (or (rd/form-ns-name nsf0) "user")
            lib-ns (vec (distinct (keep (fn [l] (rd/form-ns-name (:nsf l))) libs)))
            nsf (or nsf0 "(ns user)")
            {:keys [key rd lay rec long-overflow]} (run-tree ctx img abs)
            logical (fs/basename abs)
            _ (fs/mkdirs lay)
            _ (fs/mkdirs rec)
            _ (when-not (= raw (fs/read-text (str lay "/" logical))) (fs/write-file (str lay "/" logical) raw))
            _ (doseq [l libs] (when-not (= (:text l) (fs/read-text (str lay "/" (:logical l)))) (fs/write-file (str lay "/" (:logical l)) (:text l))))
            ;; every file in load order, the program last
            units (conj libs {:logical logical :text raw :nsf nsf :forms forms})
            named (set (map :logical units))
            ;; the tree as it stands: its records split by the source (a definition of a file this program no longer reads is
            ;; none of its own), and what they hold of the program
            twice (delay (reduce into #{} (map (fn [u] (ses/twice-defined (:forms u))) units)))
            part (fn []
                   (let [p (ses/partition-set rec lay (conj (vec (remove (fn [n] (= n nsn)) lib-ns)) nsn) rd true (or long-overflow "wrap") true)
                         own? (fn [n] (boolean (some (fn [i] (contains? named (:source (:record i)))) [(get (:infos p) n)])))]
                     (let [fresh (filterv own? (:fresh p))] (assoc p :fresh fresh :stale (filterv own? (:stale p)) :twice (if (seq fresh) @twice #{})))))
            none (fn [] (none-of rd))
            ;; defs: the tree's records where they are read already (records/stamp-read), or nil
            held (fn [defs] (records/program-run rec (mapv (fn [u] [(:logical u) (:text u)]) units) (none) defs))
            srcs (mapv (fn [p] (fs/absolute (:pwd ctx0) p)) (:sources cm))
            inputs (vec (distinct (concat (run-inputs ctx0 abs img eve) srcs)))
            dirs (vec (distinct (concat (map fs/dirname inputs) (found-dirs (c/lib-roots ctx) srcs))))
            _ (doseq [p inputs] (sig-of p))
            core (when (every? :nsf libs) (b/run-core ctx))
            ;; A PROGRAM NO SESSION HOLDS (below): its records are not read — the whole compile links it from source
            unfit (str rd "/session.unfit")
            unfit? (fs/file? unfit)
            munits (conj (mapv (fn [l] {:logical (:logical l) :ns (or (rd/form-ns-name (:nsf l)) "user") :forms (:forms l)}) libs)
                         {:logical logical :ns nsn :forms forms})
            marks+ (when-not unfit? (unit-marks ctx munits))
            marks (into {} (map (fn [[l m]] [l (:mark m)]) marks+))
            ;; THE LIBRARY STORE (library_store.vs): the files that are no part of the project, by their mark
            ds (mine ctx)
            shared (when marks+
                     (mapv (fn [l] (assoc l :mark (get marks (:logical l))))
                           (filter (fn [l] (and (str/starts-with? (:path l) "/") (not-any? (fn [d] (fs/under? (:path l) d)) ds))) libs)))
            shelf (str (b/cache-home ctx) "/vs/library-records/" key)
            took! (fn [taken empties]
                    (when (seq taken)
                      (lines-of-files (str rd "/empty") (set taken) empties)
                      (lines-of-files (str rd "/meanings") (set taken) (map (fn [l] (str (get marks l) " " l)) taken))))
            ;; the plan of the program as it is read now, units with their marks (unit-marks)
            planned (fn [none]
                      {:vars (plan-vars ctx0) :use (env ctx "VS_EVE_STREAM_USE") :session (some? (env ctx "VS_EVE_STREAM_SESSION"))
                       :java (let [j (env ctx "VS_JAVA_ROOTS")] (when-not (= j (env ctx0 "VS_JAVA_ROOTS")) j)) :dial (:dial cm)
                       :files (map (fn [f] [(sig-of f) f]) inputs) :dirs (map (fn [d] [(dir-of d) (sig-of d) d]) dirs)
                       :units (mapv (fn [u l]
                                      (let [m (get marks+ (:logical u))]
                                        {:mark (:mark m) :nt (:nt m) :all (:all m) :heads (heads-mark (:forms u)) :tsha (ses/sha (:text u))
                                         :quiet (quiet? (:forms u) none) :ns (:ns l) :logical (:logical u) :path (or (:path u) abs)}))
                                    units munits)})
            ;; A NEW PROGRAM WHOSE LIBRARIES STAND in the store, each whole (library_store.vs): it is started as one whose own files
            ;; were all edited (from-parts), so nothing is read, judged or made again of what no part of it is
            stands (when (and core marks+ (seq shared) (empty? (or (fs/list-names rec) [])))
                     (libstore/whole shelf shared))
            ran (when (seq stands)
                  (took! (map :logical (filter (fn [l] (contains? stands (:logical l))) shared)) (libstore/lay! stands rec (str rd "/units")))
                  (meaning-check! ctx rd rec munits marks)
                  (step! rd "library files laid out")
                  (reset! beside (fn [] (try (libstore/entries! stands rec)
                                             (catch :default e (b/err! ctx (str "vs: the library store was not written: " (ex-message e) "\n"))))))
                  (let [none (none) pl (planned none)]
                    (from-parts {:ctx0 ctx0 :ctx ctx :abs abs :key key :rd rd :lay lay :rec rec :img img :core core :pl pl :moved inputs :none none
                                 :edited (into {} (keep (fn [[u p]]
                                                          (when-not (contains? stands (:logical u))
                                                            [(:logical u) (assoc p :text (:text u) :old (:text u) :forms (:forms u) :nsf (:nsf u) :digs (mapv ses/sha (:forms u)))]))
                                                        (map vector units (:units pl))))
                                 :sig-of sig-of :dir-of dir-of :seat? (fn [] (seat-there? ctx)) :ahead? true :keep-in keep-in}
                                workers args capture)))
            _ (when-not ran (ahead-end!))
            unread? (or (some? ran) unfit?)   ;; the records are not read: it ran, or no session holds it
            _ (when (and (seq shared) (not unread?))
                (let [has (set (map (fn [l] (subs l (inc (.indexOf l " ")))) (str/split-lines (or (fs/read-text (str rd "/meanings")) ""))))
                      got (libstore/take! shelf rec (remove (fn [l] (contains? has (:logical l))) shared))]
                  (took! (:taken got) (:empty got))))
            _ (when-not unread?
                (meaning-check! ctx rd rec munits marks))
            anew (fn [p names] (if (empty? names) p (assoc p :fresh (filterv (fn [n] (not (contains? names n))) (:fresh p)) :stale (into (vec (:stale p)) names))))
            cut (set (cut-off rd))
            p0 (when-not unread? (let [p (part)] (anew p (set (filter cut (:fresh p))))))
            h0 (when p0 (held nil))
            changed (when p0 (changed-files units p0 h0 (none)))
            _ (when-not ran (step! rd "files laid out, records read"))
            ;; a program its records did not hold after a harvest of these very texts is not harvested for it again
            texts (delay (ses/sha (str/join "\n" (map (fn [u] (ses/sha (:text u))) units))))
            partial (str rd "/partial")
            partial? (and (seq changed) (= (fs/read-text partial) @texts))
            need? (and (seq changed) (not partial?))
            callers (if (and need? (seq (:fresh p0)))
                      (let [of (fn [n] (:record (get (:infos p0) n)))
                            stale (group-by (fn [n] (:source (of n))) (:stale p0)) fresh (group-by (fn [n] (:source (of n))) (:fresh p0))]
                        (into #{} (mapcat (fn [u] (let [l (:logical u) ds (group-by (fn [n] (let [s (or (:span (of n)) "")] (.slice s (inc (.indexOf s ":")) (.-length s)))) (get fresh l))]
                                                    (when (seq ds)
                                                      (plan/callers (:forms u) (fn [f] (get ds (ses/sha f)))
                                                                    (into (vec (get stale l)) (keep (fn [f] (when-not (contains? ds (ses/sha f)) (ses/def-head f)))) (:forms u)))))))
                              (filter (fn [u] (contains? changed (:logical u))) units)))
                      #{})
            p0 (anew p0 callers)
            stem (fs/stem logical)
            ;; THE LINKED PROGRAM, reused: the link is a function of the fresh records it installs (bkey), each definition
            ;; no installed record holds (its own content: a value definition, or one the harvest refused, is compiled by
            ;; the run's session), the forms that are no definition (the ns forms, the program's top-level calls), the
            ;; session image (key), the served stream and the front — so a launch whose inputs all match a launch that linked runs the threads
            ;; module it linked: no harvest, no session, no mesh link. Asked first, of the records as they stand
            ;; (a refused harvest leaves them as they were, so its program is reused without the harvest run again).
            ;; Keyed by definitions, never by the program's text: whitespace or a comment between forms changes no key.
            ;; MEASURED before (2026-12-19 2:50 PM ET, the probe program — main.vs requiring mylib/util.vs, pair
            ;; 5cbb6b1ce857d283): its second launch, nothing changed, took 73.6 s, its session and the mesh link of the
            ;; stream's 12,257 records run again
            all-forms (concat (mapcat :forms libs) forms)
            bkey-of (fn [p] (ses/bundle-key "vs-run-incremental 1" (:infos p) (inc-defs p) (ses/builder-types? img)
                                            (when (ses/builder-types? img) (ses/type-limit img))))
            lkey-of (fn [p]
                      (let [spans1 (set (keep (fn [n] (when-let [s (:span (:record (get (:infos p) n)))] (.slice s (inc (.indexOf s ":")))))
                                              (inc-defs p)))
                            unrecorded (keep (fn [f] (when (ses/def-head f) (let [h (ses/sha f)] (when-not (contains? spans1 h) h)))) all-forms)]
                        (.slice (ses/sha (str "vs-run-linked 2\n" key "\n" (bkey-of p) "\n" stem "\n" (str/join " " unrecorded) "\n"
                                              (or (when-let [f (env ctx "VS_FRONT")] (fs/stat-sig (b/path ctx f))) "-") "\n"
                                              (or eve "-") " " (or (when eve (fs/stat-sig eve)) "-") "\n"
                                              (str/join "\n" (remove (fn [f] (ses/def-head f)) all-forms))))
                                0 16)))
            ;; a program compiled whole (session.unfit) is linked from its forms alone: its link is keyed by each form's
            ;; content, the session image, the served stream and the front, and reused without its records read.
            ;; MEASURED before (2026-12-19 4:28 PM ET, usermanager's third launch): 1,779 record files read, ~6 s
            whole-key (fn [] (.slice (ses/sha (str "vs-run-linked-whole 1\n" key "\n" stem "\n"
                                                   (str/join " " (map ses/sha all-forms)) "\n"
                                                   (or (when-let [f (env ctx "VS_FRONT")] (fs/stat-sig (b/path ctx f))) "-") "\n"
                                                   (or eve "-") " " (or (when eve (fs/stat-sig eve)) "-")))
                                     0 16))
            linked (fn [k] (let [d (str rd "/linked-" k) tw (str d "/" stem ".threads.wasm")]
                             (when (and (pos? (or (fs/size tw) 0)) (pos? (or (fs/size (str tw ".tcb.json")) 0))) d)))
            ;; THE LAUNCH's record of a link run or kept (launch-put!): what the next launch checks before deciding
            launch! (fn [how] (when (seat-there? ctx) (launch-put! (launch-file ctx0 abs workers) how inputs dirs sig-of dir-of)))
            link-of (fn [ldir] {:dir ldir :stem stem :rec rec :lay lay})
            ;; a file's parts are written once a launch while its records stay: kept-of says of each file kept what its parts were
            ;; made of, its records' digests and its closures' records; the harvest's files are taken out of it (below)
            kept-of (atom {})
            ;; THE RECORDS' RUN of what the tree holds, when it holds the whole program: h is held's
            keep-units! (fn [p h]
                          (let [at (:closures h) lim (when (ses/builder-types? img) (ses/type-limit img))   ;; at: as held read them
                                sha-of (fn [n] (:record-sha (get (:infos p) n)))
                                made-of (fn [unit] (let [shas (mapv sha-of (:names unit))]
                                                     (when (every? some? shas) [(:names unit) shas (mapv (fn [[c _]] [c (:raw (second (at c)))]) (:clos unit))])))]
                            (every? (fn [u] (build-next!) (let [l (:logical u) unit (get (:units h) l) now (made-of unit)]
                                              (or (and (some? now) (= now (get @kept-of l)))
                                                  (when (plan/keep-unit! rd rec l unit at sha-of lim true) (swap! kept-of assoc l now) true))))
                                    units)))
            keep-plan! (fn [kept?]
                         (let [none (none)]
                           (when kept?
                             (plan/write! rd (planned none)))))
            start! (fn [p h]
                     (when (and core (empty? (:missing h)) (not (fs/file? (str rd "/harvest.unplaced"))))
                       (let [kept? (and (seat-there? ctx) (keep-units! p h))]   ;; while ahead! builds
                        (when-let [how (start-list! ctx rd rec core (map (fn [u] (get (:units h) (:logical u))) units))]
                         (step! rd "objects and run list")
                         (keep-plan! kept?)
                         (launch! how)
                         (step! rd "plan kept")
                         (run-exec ctx how workers args capture)))))
            ;; A PROGRAM NO SESSION HOLDS: one whose session ran out of the slab (its harvest, or its compile) is noted in
            ;; session.unfit, and compiled whole (mesh-run, the run THE INCREMENTAL RUN replaces) from then on, its link kept
            ;; as a session's is — so its second launch reuses it. The note lives with the records, under the session
            ;; image's key: another image is asked again. MEASURED before (2026-12-19 3:38 PM ET, usermanager, pair
            ;; 5cbb6b1ce857d283): its harvest ran out of the slab at load 231 of 289 (9 min), then the session compile ran
            ;; out at record 24,509 and the launch exited 1 — the whole compile serves it (4/4 probes, 29 min)
            ;; or past the memory: $pair_dump's arena found under 512 pages below the 32,768-page maximum (die 120) or
            ;; could not grow it (die 121). MEASURED before (2026-12-20 6:28-6:39 AM ET, usermanager, pair
            ;; 8881f3d3ecef8c1a): its harvest compiled every form, then the dump exited 120; no note was written, so each
            ;; launch harvested again (11 min) before compiling whole
            slab? (fn [t] (let [t (or t "")]
                            (or (str/includes? t "no memory left in the slab")
                                (str/includes? t "\nsession exit 120\n") (str/includes? t "\nsession exit 121\n"))))
            keep-link! (fn [ldir]
                         (fn [t stem]
                          (when (seat-there? ctx)
                           (doseq [o (or (fs/list-names rd) [])] (when (str/starts-with? o "linked-") (fs/rm-rf (str rd "/" o))))
                           (let [tmp (str ldir ".tmp")]
                             (fs/rm-rf tmp)
                             (fs/mkdirs tmp)
                             (doseq [n [(str stem ".threads.wasm") (str stem ".threads.wasm.tcb.json") (str stem ".threads.names")]]
                               (when (fs/file? (str t "/" n)) (fs/copy-file (str t "/" n) (str tmp "/" n))))
                             (fs/rename tmp ldir)
                             (launch! (link-of ldir))))))
            whole! (fn [] (mesh-run ctx0 file workers args capture (keep-link! (str rd "/linked-" (whole-key)))))
            ;; THE LINK of the program over the partition p; dump: the harvest's own dump is this program, so no bundle and no
            ;; second session
            link! (fn [p dump]
              (let [defs (inc-defs p)
                  bkey (bkey-of p)
                  bundle (str rd "/bundle-" (.slice bkey 0 16) ".vsrb")
                  _ (when (and (seq defs) (not dump) (not (fs/file? bundle)))
                      (doseq [o (or (fs/list-names rd) [])] (when (str/starts-with? o "bundle-") (fs/rm-rf (str rd "/" o))))
                      (let [tmp (str bundle ".tmp-" ((or (:now ctx) (fn [] 0))))]
                        (with-out-str (records/bundle lay rec tmp tmp (records/with-closures defs #{} (closures-of rec)) {:templates (ses/builder-templates? img) :types (ses/builder-types? img) :type-limit (when (ses/builder-types? img) (ses/type-limit img))}))
                        (fs/rename tmp bundle)))
                  ldir (str rd "/linked-" (lkey-of p))]
              (with-scratch ctx "vs-run"
                (fn [t]
                  (let [src (str t "/" logical)
                        _ (when-not (fs/write-file src raw) (die (str "run: cannot copy " file " into " t) 1))
                        cout (atom "") cerr (atom "")
                        cctx (-> ctx (assoc :inst-bundle (when (seq defs) bundle) :mesh-only true :sink-out cout :sink-err cerr)
                                 (assoc-in [:env "VS_CLI_HOST"] "embed") (assoc-in [:env "VS_CLI_COMPILE"] "session")
                                 (assoc-in [:env "VS_PROGRAM_COPY"] src) (assoc-in [:env "VS_PROGRAM_SOURCE"] abs)
                                 (assoc :placed true) (assoc-in [:env "VS_LINK_MESH"] "1") (assoc-in [:env "VS_SOURCEMAP_SOURCE"] logical))
                        rc (try (if dump (b/session-link! cctx dump src) (b/compile-here cctx src))
                                (catch :default e
                                  (if-let [x (:vs.main/exit (ex-data e))] (do (swap! cerr str (ex-message e) "\n") x) (throw e))))
                        c {:exit rc :log @cerr}
                        tw (str t "/" stem ".threads.wasm")]
                    (cond
                      ;; the session ran out of the slab: noted, and this launch compiles the program whole
                      (and (not= 0 (:exit c)) (slab? (:log c)))
                      (do (fs/write-file unfit "the compile's session ran out of the slab\n")
                          (whole!))
                      (not= 0 (:exit c)) (not-compiled ctx cctx file c)
                      (not (and (pos? (or (fs/size tw) 0)) (pos? (or (fs/size (str tw ".tcb.json")) 0))))
                      (do (b/err! ctx (:log c))
                          (die (str "vs: cannot run " file " multi-threaded: the build's mesh link wrote no threads module (its stderr above) — a defect, not a mode") 70))
                      :else (do ((keep-link! ldir) t stem)
                                (mesh-exec ctx tw (str t "/" stem ".threads.names") workers args capture
                                           (fn [] (b/mesh-link-map (assoc cctx :map-records rec :map-vsroot lay) t stem))))))))))
            hit (when-not (or ran (and core (not unfit?) (not partial?))) (linked (if unfit? (whole-key) (lkey-of p0))))]
        (or
         ran
         (when hit (launch! (link-of hit)) (run-exec ctx (link-of hit) workers args capture))
         (when (and p0 (empty? changed)) (start! p0 h0))
         (let [;; a library without an ns form would load in its predecessor's namespace: the whole harvest is refused
               files (when (every? :nsf libs) units)
               ;; without the ready-made core the dump is what is linked, so every file is loaded
               loaded (if core changed named)
               ;; what this harvest is to compile, a line a file: `<its forms no record holds> <logical>`
               _ (when (and need? files (not unfit?))
                   (let [gap (frequencies (map first (:missing h0)))]
                     (fs/write-file (str rd "/harvest.loaded") (str/join (map (fn [l] (str (get gap l 0) " " l "\n")) (filter loaded (map :logical units)))))))
               ;; the files that stand and whose names the loaded ones may take whole
               whole-of (fn [loaded]
                          (let [taken (taken-whole (fn [l] (:all (get marks+ l))) loaded)]
                            (into {} (keep (fn [u] (let [l (:logical u)] (when (and (contains? taken l) (not (contains? loaded l)) (not= "user" (:ns u))) [l (:ns u)]))) munits))))
               steps-for (fn [loaded] (fn [more] (assoc (inc-steps rd lay rec img files loaded (group-by (fn [n] (:source (:record (get (:infos p0) n)))) (inc-defs p0))
                                                                   (whole-of loaded) eve (j/java-builtin ctx) more)
                                                        :callers (into callers cut))))
               ;; ONE SESSION compiles them all. MEASURED (2026-12-29, usermanager's first launch, 4 cores, one run each): three sessions
               ;; at once 460,982 ms to the first page, one 444,321: what the sessions won, writing records twice and a second plan lost
               stamped (atom nil)   ;; the records as their stamping read them, after the last of them was written
               hv (when (and need? files (not unfit?))
                    (when-not (= loaded named)
                      (keep-units! p0 h0)
                      (swap! kept-of (fn [m] (reduce dissoc m loaded)))   ;; their records are written anew
                      (step! rd "parts of the files that stand"))
                    (reach-harvest! ctx img key lay rec (steps-for loaded) eve (= loaded named) (fn [] (reset! stamped (records/stamp-read lay rec)))))
               dump (when (string? hv) hv)
               _ (when (and (false? hv) (slab? (fs/read-text (str rd "/harvest.refused"))))
                   (fs/write-file unfit "the harvest's session ran out of the slab (harvest.refused)\n"))
               out? (fs/file? unfit)
               h1 (when (and hv core (not out?)) (held @stamped))
               _ (reset! stamped nil)
               _ (when (and h1 (not (fs/file? (str rd "/harvest.unplaced")))) (ahead! ctx rd rec (records/run-order (keep (fn [u] (get (:units h1) (:logical u))) units) (atom #{}))))
               _ (step! rd "records read again")
               p (when-not out? (if hv (part) p0))
               _ (step! rd "stale ones looked for")
               ;; the store takes each file's parts with its records (library_store.vs), so they are made first
               _ (when (and h1 (empty? (:missing h1)) (empty? (:stale p)) (seq shared) (not (fs/file? (str rd "/harvest.unplaced"))) (seat-there? ctx)) (keep-units! p h1))
               _ (step! rd "parts of the files kept")
               _ (when (and h1 (not (fs/file? (str rd "/harvest.unplaced"))))
                   (let [gap (into (set (map first (:missing h1))) (map (fn [n] (:source (:record (get (:infos p) n)))) (:stale p)))]
                     (give-store! ctx key rec (none) (filter (fn [l] (and (contains? loaded (:logical l)) (not (contains? gap (:logical l))))) shared))))
               _ (step! rd "library store")
               rest1 (when h1 (changed-files units p h1 (none)))
               ran (when (and h1 (empty? rest1)) (start! p h1))
               kept (when-not (or out? ran dump) (linked (lkey-of p)))]
           (when (and core (not out?) (not ran))
             (when (or h1 (false? hv)) (fs/write-file partial @texts))
             ;; a refused file is compiled again below, and that compile says what is wrong with it
             (when-not (or (false? hv) (and partial? (fs/file? (str rd "/harvest.refused"))))
               (b/err! ctx (str "vs: " file " is linked whole: "
                                (cond (or (seq rest1) partial?) (str "its records do not hold it (" (str/join ", " (take 3 (or (seq rest1) (seq changed)))) ")")
                                      (fs/file? (str rd "/harvest.unplaced")) (str "a unit of it has no record (" rd "/harvest.unplaced)")
                                      :else "the ready-made core is not the core it runs on") "\n"))))
           (cond out? (whole!)
                 ran (do (fs/unlink partial) (when dump (fs/rm-rf dump)) ran)
                 kept (do (launch! (link-of kept)) (run-exec ctx (link-of kept) workers args capture))
                 :else (link! p dump)))))))))

(defn- eval-text
  "`eval`'s program: the file's text with eval-render.vs's print of the last value"
  [ctx text]
  (eval-source text (or (fs/read-text (str (:vsroot ctx) "/scripts/eval-render.vs")) "")))

(defn- located
  "the run `go` of a context; when it answers :missing (run-incremental: a namespace that nothing serves), the git libraries are
   fetched and it runs once more, or the run ends as the whole compile ends it (build.vs missing-ns-row: the row, 75),
   {:exit :out}"
  [ctx file go]
  (let [r (go ctx)]
    (if-not (= :missing r)
      r
      (let [abs (fs/abs-file (:pwd ctx) file) ctx (b/table-ctx (b/git-prefetch ctx abs)) said (atom "")]
        (if-let [x (b/missing-ns-row (assoc ctx :sink-err said) abs (ours? ctx))]
          (not-compiled ctx ctx abs {:exit x :log @said})
          (let [r (go ctx)] (when-not (= :missing r) r)))))))

(defn run-program
  "run_program: the CLI's `run` (and with `mode` :eval its `eval` / `-e`, and the clj grammar's runs) — every program
   run of `vs`, multi-threaded on a thread a core (run-workers; EVERY RUN IS MULTI-THREADED, below). A `run` of a .vs
   file THE SESSION serves is THE INCREMENTAL RUN (its definitions' records reused, only a changed one compiled); every
   other run compiles (mesh-run) — there is no whole-program run cache."
  [ctx file mode args capture]
  (try
  (let [ctx (b/table-ctx ctx)
        _ (b/check-env* ctx)
        ;; `reported`: this program is the one whose uncaught error is written down (compose.vs core-surface-text)
        report-of (fn [ctx p] (cond-> ctx (:report ctx) (assoc :report-of (b/path ctx p))))
        ctx (report-of ctx file)
        sdir (or (env ctx "VS_SOURCE_DIR") (fs/cd-pwd (:pwd ctx) (fs/dirname file)))
        cctx (assoc-in ctx [:env "VS_SOURCE_DIR"] sdir)
        workers (run-workers ctx)
        ir (when (= mode :run) (or (launch-run cctx file workers args capture) (planned-run cctx file workers args capture) (ahead-end!)
                                    (located cctx file (fn [ctx] (run-incremental ctx file workers args capture)))))]
    (cond
      ir ir
      (= mode :eval)
      (with-scratch ctx "vs-eval"
        (fn [t]
          (let [bn (fs/basename file)
                src (str t "/" (if (or (str/ends-with? bn ".vs") (str/ends-with? bn ".cljs")) bn (str bn ".vs")))]
            (when-not (fs/write-file src (eval-text ctx (or (fs/read-text (b/path ctx file)) "")))
              (die (str "eval: cannot write the program into " t) 1))
            (mesh-run (report-of cctx src) src workers args capture))))
      :else (mesh-run cctx file workers args capture)))
    (catch :default e
      (if (:vs.main/seat-gone (ex-data e)) (run-program ctx file mode args capture) (throw e)))   ;; once: with-seat knows it failed
    (finally (seat/finish!))))

(defn- eval-bb-out!
  "`-e`'s printing of a captured run `r` ({:exit :out}) as the bash's $(…) reads it (trailing newlines dropped) and a
   final `nil` line dropped (bb-style); the run's exit code. aot/vs.c's THE -e ENTRY prints a hit's run the same way."
  [ctx r]
  (let [out (loop [o (:out r)] (if (str/ends-with? o "\n") (recur (.slice o 0 (dec (.-length o)))) o))]
    (if (= 0 (:exit r))
      (cond (or (= out "nil") (= out "")) nil
            (str/ends-with? out "\nnil") (b/out! ctx (str (.slice out 0 (- (.-length out) 4)) "\n"))
            :else (b/out! ctx (str out "\n")))
      (when (not= out "") (b/out! ctx (str out "\n"))))
    (:exit r)))

(defn run-eval-file-bb
  "run_eval_file_bb: `-e`'s run of an already-written file — run_program's eval with its output read as the bash's
   $(…) reads it (trailing newlines dropped) and a final `nil` line dropped (bb-style); the run's exit code."
  [ctx file args]
  (eval-bb-out! ctx (run-program ctx file :eval args true)))

(defn- with-scratch
  "Runs (f dir) with a new scratch directory under TMPDIR (`prefix`), removed after."
  [ctx prefix f]
  (let [t (or (fs/temp-dir (b/tmpdir ctx) prefix) (die "no scratch directory" 1))]
    (try (f t) (finally (fs/rm-rf t)))))

(defn clj-map-rc
  "a clj-shaped run's exit code, of run-program's {:exit :ran}: the program's own (:ran, mesh-exec's), as it is; what `vs`
   itself ended the run with (its own table: no compiler, a refused compile, a crashed runtime), folded to 1.
   MEASURED before (2026-12-25): told apart by the number alone, `(System/exit 3)` in a `vs -M` run exited 1"
  [{:keys [exit ran]}]
  (if (and (not ran) (contains? #{3 4 65 66 71 75 77 134} exit)) 1 exit))

(defn- read-stdin
  "The front's stdin, whole (wasi/fd-read until its end)."
  []
  (loop [acc []] (if-let [b (wasi/fd-read 0 65536)] (recur (conj acc b)) (str/join acc))))

(defn- init-file
  "the file -i `v` names: where it is, else under the library roots (an @ or @/ before it names a class path's file)"
  [ctx v]
  (let [v (if (str/starts-with? v "@") (subs v (if (str/starts-with? v "@/") 2 1)) v)]
    (some (fn [f] (when (fs/file? (b/path ctx f)) f)) (cons v (map (fn [r] (str r "/" v)) (c/lib-roots ctx))))))

(defn- own-sources
  "the texts a clj-shaped run's program is made of, in their order ({:name :text :own true}, not-compiled's :sources), read
   when they are asked for: its -e texts (:eval) and stdin, which have no name, its -i files and its script"
  [ctx inits main stdin?]
  (let [here (fn [f] (let [d (str (:pwd ctx) "/") p (b/path ctx f)] (if (str/starts-with? p d) (subs p (count d)) p)))
        source (fn [f name] {:name name :text (fs/read-text (b/path ctx f)) :own true})]
    (concat (map (fn [[k v]] (if (= k :eval) {:text v :own true :eval true} (let [f (init-file ctx v)] (source f (here f))))) inits)
            (map (fn [f] (source f (when-not stdin? (here f)))) (when main [main])))))

(defn- stage-inits
  "clj_main's staging of the init opts in front of the main: each -e's forms, printed as clojure.main prints them
   (vs.main.read/printed-forms), each -i file's text (found where it is, else under the library roots); the text."
  [ctx inits]
  (str/join
   (map (fn [[k v]]
          (if (= k :eval)
            (rd/printed-forms v)
            (str (fs/read-text (b/path ctx (init-file ctx v))) "\n")))
        inits)))

(defn clj-run
  "clj_main's runs: a script / stdin main-opt, or none, with its inits staged in front of it (run_program, the program's
   arguments bound); clj_map_rc's exit code."
  [ctx p]
  (let [inits (:inits p)]
    (clj-map-rc
     (with-scratch ctx "vs-clj"
       (fn [t]
         (let [stdin? (= (:verb p) "-M -")
               main (if stdin? (str t "/stdin.vs") (:file p))
               ctx (assoc ctx :sources (own-sources ctx inits main stdin?))
               ctx (if (or stdin? (nil? main)) (assoc-in ctx [:env "VS_SOURCE_DIR"] (:pwd ctx)) ctx)]
           (when stdin? (fs/write-file main (read-stdin)))
           (if (and main (empty? inits))
             (run-program ctx main :run (:args p) false)
             (let [prog (str t "/prog.vs")
                   ctx (if (or stdin? (nil? main)) ctx (assoc-in ctx [:env "VS_SOURCE_DIR"] (fs/cd-pwd (:pwd ctx) (fs/dirname main))))]
               (fs/write-file prog (str (stage-inits ctx inits) (when main (fs/read-text (b/path ctx main)))))
               (run-program ctx prog :run (:args p) false)))))))))

;; ── the Clojure CLI's runs (vs.main.clj) ────────────────────────────────────

(defn- jar-root
  "the folder a jar of the class path is read from: extracted once per jar (its path, size and time) under
   <cache>/vs/deps; the name's `.done` marks a whole one"
  [ctx jar]
  (let [name (let [b (fs/basename jar)] (if (str/ends-with? b ".jar") (.slice b 0 (- (.-length b) 4)) b))
        dir (str (b/cache-home ctx) "/vs/deps/" name "-" (.slice (ses/sha (str jar "\n" (fs/stat-sig jar))) 0 8))]
    (when-not (fs/file? (str dir "/.done"))
      (let [t (str dir "." (fs/unique))]
        (fs/mkdirs t)
        (let [r (h/proc-run ["unzip" "-q" "-o" jar "-d" t] {:in :null :out :capture :err :capture})]
          ;; 1: unzip's warnings (a jar whose names differ by case alone, a stripped header), every file written
          (when-not (contains? #{0 1} (:exit r))
            (fs/rm-rf t)
            (die (str "cannot read " jar ": " (str/trim (or (:err r) ""))) 1)))
        (fs/write-file (str t "/.done") "")
        (when-not (fs/rename t dir) (fs/rm-rf t))))
    dir))

(defn- clojure-roots
  "the class path `cp` as this front's library roots: a folder as it is, a jar extracted, an entry that is not there
   dropped (the JVM's rule)"
  [ctx cp]
  (vec (keep (fn [e]
               (let [p (if (str/starts-with? e "/") e (str (:pwd ctx) "/" e))]
                 (cond (str/ends-with? p ".jar") (when (fs/file? p) (jar-root ctx p))
                       (fs/directory? p) p)))
             cp)))

(defn- with-class-path [ctx cp]
  (let [rs (clojure-roots ctx cp)
        add (fn [ctx k] (assoc-in ctx [:env k] (str/join ":" (concat rs (remove (fn [x] (= x "")) (fs/colon-fields (or (env ctx k) "")))))))]
    (if (seq rs) (-> ctx (add "VS_CLJ_ROOTS") (add "VS_JAVA_ROOTS")) ctx)))

(defn- kept-program
  "the generated program `text`, kept beside the class path under its text's name, so a repeat is the same file"
  [ctx r text]
  (let [d (if (:file r) (fs/dirname (:file r)) (str (b/cache-home ctx) "/vs/clj"))
        p (str d "/vs-" (.slice (ses/sha text) 0 16) ".vs")]
    (fs/mkdirs d)
    (when-not (= text (fs/read-text p)) (fs/write-file p text))
    p))

(defn- generated
  "a run of the generated program `text` (kept-program) with `args`; clj_map_rc's exit code"
  [ctx r text args]
  (clj-map-rc (run-program ctx (kept-program ctx r text) :run args false)))

(defn- pprint-run
  "`v` as clojure.pprint prints it (vs.main.clj/pretty): on stdout, or to `opts`'s :file"
  [ctx v opts]
  (let [s (clj/pretty v opts)]
    (if-let [f (:file opts)]
      (when-not (fs/write-file (b/path ctx f) s) (die (str "cannot write " f) 1))
      (b/out! ctx s))))

(defn- report!
  "clojure.main's report of an error (clj/error-report's [message report]): on stderr the message, and where the whole
   report was written (`target` \"file\"), or the report itself (any other word, as clojure.main has it)"
  [ctx target [message report]]
  (if (= target "file")
    (let [file (str (b/tmpdir ctx) "/clojure-" (fs/unique) ".edn")]
      (pprint-run ctx report {:file file})
      (b/errln! ctx (str message "\nFull report at:\n" file)))
    (b/errln! ctx (str (clj/pretty report nil) "\n" message))))

(defn- thrown
  "a run clojure.main ends before a program does (its plan's :class and :message), reported to `target`: exit 1"
  [ctx target {:keys [class message]}]
  (when-not (= target "none") (report! ctx target (clj/error-report (clj/thrown-text class message))))
  1)

(defn- reported
  "(run ctx) — a generated program's — with clojure.main's report of the error that ended it (report!); nothing for
   \"none\""
  [ctx target run]
  (let [said (atom nil)   ; run-teeing's: the frame vs.cohost.report left on the program's stderr
        rc (try (run (assoc ctx :report said))
                (catch :default e
                  (if-let [x (:vs.main/exit (ex-data e))]
                    (do (b/errln! ctx (ex-message e)) (clj-map-rc {:exit x}))
                    (throw e))))]
    ;; a run that ends 1 with no frame said why itself (vs.cohost.report own-words), or called exit. A frame that is no
    ;; report, or whose run did not end as an uncaught error does, is the program's own text: printed as it is
    (when-let [text @said]
      (if-let [r (when (= rc 1) (try (clj/error-report text) (catch :default _ nil)))]
        (when-not (= target "none") (report! ctx target r))
        (b/err! ctx (str clj/report-opens text clj/report-closes))))
    rc))

(defn- target-of [ctx q] (clj/report-target (:report q) (:java-props ctx) (:env ctx)))

(defn- clj-reported
  "clj-run's script, stdin, -i files or -e forms, with clojure.main's report of the error that ended it"
  [ctx q]
  (let [ctx (cond-> ctx (:java-props q) (assoc :java-props (:java-props q)))]
    (if (= :thrown (:do q))
      (thrown ctx (target-of ctx q) q)
      (reported ctx (target-of ctx q) (fn [ctx] (clj-run ctx q))))))

(defn- on-path?
  "is the namespace `n` one a program of this run can require: a source on its class path or the library roots, or one
   the core carries. The working folder's own deps.edn is not asked: its :paths are on the class path already, unless a
   tool run took them off (MEASURED before, 2026-12-25: `-T:tl go` compiled the project's demo.main; `clojure` answers
   \"Namespace could not be found on classpath: demo.main\")"
  [ctx n]
  (or (= n "clojure.core")
      (some? (c/lib-path (update (assoc ctx :pwd (:vsroot ctx)) :env dissoc "VS_SOURCE_DIR") n))
      (let [ctx (b/table-ctx ctx)] (or (c/art-has-ns? ctx n) (c/core-serves-ns? ctx n)))))

(defn- main-ns-run
  "`-m n`: its -i and -e first, then n's -main"
  [ctx r q]
  (let [n (:main-ns q) f (str/replace (str/replace n "-" "_") "." "/")]
    (if (on-path? ctx n)
      (reported ctx (target-of ctx q) (fn [ctx] (generated ctx r (str (stage-inits ctx (:inits q)) (clj/main-program n)) (:args q))))
      (thrown ctx (target-of ctx q)
              {:class 'java.io.FileNotFoundException
               :message (str "Could not locate " f "__init.class, " f ".clj or " f ".cljc on classpath."
                             (when (str/includes? n "-") " Please check that namespaces with dashes use underscores in the Clojure file name."))}))))

(defn- class-path-run
  "a run over its class path: what the options print of it, a function (-X, -T), a program (-M), or the REPL"
  [ctx p {:keys [stdin roots-ctx pprint]}]
  (let [o (:o p)
        r (if (:scp o) {:roots (str/split (:scp o) #":")} (clj/resolve! ctx o))
        ctx (let [ps (if (:error r) "" (clj/java-props o r))] (cond-> ctx (not= ps "") (assoc :java-props ps)))]
    (doseq [l (:err r)] (b/errln! ctx l))
    (cond
      (:error r) (do (b/errln! ctx (str "Error building classpath. " (:error r))) 1)
      (:tree o) (do (b/out! ctx (str/join (map (fn [l] (str l "\n")) (deps/tree-lines (:trace r))))) 0)
      (:prep o) 0
      (:path o) (do (b/out! ctx (str (str/join ":" (:roots r)) "\n")) 0)
      (:trace o) (do (pprint (:trace r) {:file "trace.edn"}) (b/errln! ctx "Wrote trace.edn") 0)
      (contains? #{:exec :tool} (:mode o))
      (let [c (clj/exec-call o r stdin)]
        (if (:error c)
          (do (b/errln! ctx (:error c)) 1)
          (let [ctx (roots-ctx ctx (:roots r)) n (namespace (:fn c))]
            (if (on-path? ctx n)
              (reported ctx (target-of ctx nil)
                        (fn [ctx] (generated ctx r (clj/exec-program (:fn c)) [(pr-str (:args c)) (pr-str (:nss c))])))
              (do (b/errln! ctx (str "Namespace could not be found on classpath: " n)) 1)))))
      :else
      (let [args (clj/main-args o r)
            ctx (roots-ctx ctx (:roots r))]
        (when (and (= :repl (:mode o)) (seq (:args o)))
          (b/errln! ctx (clj/implicit-main-warning o)))
        (let [q ((:plan p) ctx args)]
          (cond (:exit q) (do (when (:out q) (b/out! ctx (:out q))) (when (:err q) (b/errln! ctx (:err q))) (:exit q))
                (= :repl (:do q)) (repl-run ctx (assoc q :roots true))
                (:main-ns q) (main-ns-run ctx r q)
                :else (clj-reported ctx q)))))))

(defn clojure-run
  "`clojure`'s runs: the class path (kept, or resolved), then what the options ask of it; `plan` parses
   clojure.main's arguments (vs.main/clj-main)"
  [ctx p]
  (let [o (:o p)
        stdin (let [t (atom nil)] (fn [] (or @t (reset! t (read-stdin)))))
        roots-ctx (fn [ctx roots] (assoc-in (with-class-path ctx roots) [:env "VS_SOURCE_DIR"] (:pwd ctx)))
        pprint (fn [v opts] (pprint-run ctx v opts))
        own (clj/own-run ctx o
              {:out (fn [s] (b/out! ctx s)) :err (fn [l] (b/errln! ctx l)) :stdin stdin
               :pprint pprint
               :exec (fn [dir alias f args]
                       (let [ctx (assoc ctx :pwd dir :err (fn [l] (b/errln! ctx l))) c (clj/prep-call ctx alias f)]
                         (generated (roots-ctx ctx (:roots c)) nil (clj/exec-program (:fn c)) [(pr-str args) "{}"])))})]
    (if (some? own) own (class-path-run ctx p {:stdin stdin :roots-ctx roots-ctx :pprint pprint}))))

(defn- target-run
  "`vs :<target> …` of a target this program is not: the program that runs it, with this run's streams"
  [ctx {:keys [verb prog args]}]
  (let [r (try (h/proc-run (into [prog] args) {:cwd (:pwd ctx)}) (catch :default _ nil))]
    (if r
      (:exit r)
      (do (b/errln! ctx (str "vs: " verb " runs on `" prog "`, which is not on PATH (this program is the target :vs)")) 1))))

;; ── count, detranspile, dwarf ────────────────────────────────────────────────────────────────────────────────────────

(defn count-forms
  "exec_leg count: the builder's `count` of the file, run on the native engine with the file's directory at /; its
   output and exit code relayed."
  [ctx file]
  (b/check-env* ctx)
  (:exit (b/run-module ctx (concat (b/guest-env-args ctx) ["--dir" (str (fs/cd-pwd (:pwd ctx) (fs/dirname file)) "::/")])
                       (b/artifact ctx) ["count" (fs/basename file)] {:in :inherit :out :inherit :err :inherit})))

(defn- tool-run
  "A toolchain program (vs_tool) run with / preopened over absolute paths."
  [ctx tool args opts]
  (b/run-module ctx ["--dir" "/::/"] tool args opts))

(defn detranspile
  "cli_detranspile: the module read back through its source map (toolchain/detranspile.vs): --map / --mappings
   relayed; the source's text when the map embeds it (to -o, else stdout); a module with no embedded text (or --dsl)
   as wasm DSL — wasm2wat's, not ported (exit 69) where wasm2wat is on PATH, the bash's exit 4 where it is not."
  [ctx p]
  (b/check-env* ctx)
  (let [o (:options p)
        mode (cond (:map o) "--map" (:mappings o) "--mappings" (:dsl o) "--dsl" :else nil)
        at (b/path ctx (:file p))
        out (when (:out o) (b/path ctx (:out o)))
        dsl (fn []
              (if (some (fn [d] (fs/file? (b/path ctx (str d "/wasm2wat")))) (fs/colon-fields (env ctx "PATH")))
                (die "detranspile: the wasm DSL reading (wasm2wat, lifted by toolchain/detranspile-wasm.vs in windows) is not ported to the native front — waits on §5a group 4" 69)
                (die (str "detranspile: " at " embeds no source text, and reading it as wasm DSL needs wasm2wat (wabt) on PATH") 4)))]
    (if (= mode "--dsl")
      (dsl)
      (let [tool (or (b/vs-tool ctx "detranspile") (die "the tool toolchain/detranspile.vs did not compile" 1))
            args (vec (concat [at] (when out ["-o" out]) (when mode [mode])))]
        (if mode
          (:exit (tool-run ctx tool args {:in :inherit :out :inherit :err :inherit}))
          (let [tmp (when-not out (str (b/tmpdir ctx) "/vs-detranspile." (fs/unique)))
                r (tool-run ctx tool (if out args [at "-o" tmp]) {:in :inherit :out :capture :err :inherit})
                o (loop [o (or (:out r) "")] (if (str/ends-with? o "\n") (recur (.slice o 0 (dec (.-length o)))) o))]
            (if (= 0 (:exit r))
              (do (if out
                    (when (not= o "") (b/out! ctx (str o "\n")))
                    (do (b/out! ctx (or (fs/read-text tmp) "")) (fs/unlink tmp)))
                  0)
              (do (when tmp (fs/unlink tmp))
                  (if (or (str/includes? o "carries no embedded source map") (str/includes? o "embeds no source text"))
                    (dsl)
                    (do (b/out! ctx (str o "\n")) (:exit r)))))))))))

(defn dwarf
  "cli_dwarf: DWARF derived from the module's source map (toolchain/dwarf.vs), its output and exit code relayed."
  [ctx p]
  (b/check-env* ctx)
  (let [o (:options p)
        tool (or (b/vs-tool ctx "dwarf") (die "the tool toolchain/dwarf.vs did not compile" 1))]
    (:exit (tool-run ctx tool (vec (concat [(b/path ctx (:file p))] (when (:out o) ["-o" (b/path ctx (:out o))])
                                           (when (:comp-dir o) ["--comp-dir" (:comp-dir o)])))
                     {:in :inherit :out :inherit :err :inherit}))))

;; ── src, src! ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- src-program
  "src_program: scripts/<which>.vs compiled once per key into <cache>/vs-src (the program, its chain and Java
   prelude, the builder, the core, this front); its module's path. The first compile says so on stderr."
  [ctx which]
  (let [src (str (:vsroot ctx) "/scripts/" which ".vs")
        _ (when-not (fs/file? (b/path ctx src)) (die (str "src: the program is absent: " src) 3))
        cache (str (b/cache-home ctx) "/vs-src")
        files (concat [src (b/artifact ctx) (b/core ctx)] (c/lib-chain (b/table-ctx ctx) src))
        key (.slice (b/sha256-hex (str "vs-main-src\n" (b/launcher-id ctx) "\n" (str/join (map (fn [f] (str (b/file-sha ctx f) "\n")) files)))) 0 16)
        out (str cache "/" which "-" key ".wasm")]
    (when-not (fs/file? out)
      (fs/mkdirs cache)
      (b/errln! ctx (str "vs src: compiling the " which " program (once per build) ..."))
      (let [tmp (str cache "/" which "-" key ".building.wasm")
            r (b/compile-file ctx src {:out tmp :quiet true})]
        (when-not (and (= 0 (:exit r)) (fs/file? tmp))
          (b/err! ctx (:log r)) (fs/unlink tmp)
          (die (str "src: the " which " program did not compile (" src ")") 1))
        (fs/unlink (str (.slice tmp 0 (- (.-length tmp) 5)) ".names"))
        (when-not (fs/rename tmp out) (die (str "src: cannot write " out) 1))))
    out))

(defn- src-route
  "src_run's routing of the program's stdout: a line led by 0x1E to stderr (without the byte), every other to stdout,
   each with its newline."
  [ctx text]
  (doseq [l (rd/source-lines text)]
    (if (and (pos? (.-length l)) (= 30 (.charCodeAt l 0)))
      (b/err! ctx (str (.slice l 1 (.-length l)) "\n"))
      (b/out! ctx (str l "\n")))))

(defn- src-run-argv [ctx prog work reg args]
  (vec (concat ["--dir" "/::/" "--env" (str "PWD=" (:pwd ctx)) "--env" (str "VS_SRC_CACHE=" reg) "--env" (str "VS_SRC_WORK=" work)]
               (when-let [v (env ctx "VS_SRC_INDEX_BUDGET")] ["--env" (str "VS_SRC_INDEX_BUDGET=" v)])
               (when-let [v (env ctx "VS_SRC_EVAL_ON_SAVE")] ["--env" (str "VS_SRC_EVAL_ON_SAVE=" v)]))))

(defn- src-run [ctx prog work reg args]
  (let [r (b/run-module ctx (src-run-argv ctx prog work reg args) prog args {:in :inherit :out :capture :err :inherit})]
    (src-route ctx (or (:out r) ""))
    (:exit r)))

(defn- src-index
  "src_index: the files the program listed in <work>/stale indexed in batches of about VS_SRC_INDEX_BUDGET bytes,
   VS_SRC_INDEX_JOBS (default 2) at a time, each a fresh process; true when every batch passed."
  [ctx prog work reg]
  (let [budget (or (when-let [v (env ctx "VS_SRC_INDEX_BUDGET")] (parse-long v)) 1500000)
        jobs (or (when-let [v (env ctx "VS_SRC_INDEX_JOBS")] (parse-long v)) 2)
        stale (remove (fn [l] (= l "")) (rd/source-lines (or (fs/read-text (str work "/stale")) "")))]
    (when (empty? stale) (die "src: the program asked for an index and listed no file" 1))
    (let [batches (reduce (fn [bs f]
                            (let [s (or (fs/size (b/path ctx f)) 0) [cur sz] (peek bs)]
                              (if (and (pos? sz) (> (+ sz s) budget)) (conj bs [[f] s]) (conj (pop bs) [(conj cur f) (+ sz s)]))))
                          [[[] 0]] stale)
          total (reduce + 0 (map (fn [f] (or (fs/size (b/path ctx f)) 0)) stale))]
      (b/errln! ctx (str "vs src: indexing " (count stale) " file(s), " (quot total 1024) " KB, in " (count batches) " batch(es) ..."))
      (doseq [[i [files _]] (map-indexed vector batches)]
        (fs/write-file (str work "/batch." i) (str/join (map (fn [f] (str f "\n")) files))))
      (b/native-build! ctx prog)
      (let [ok (loop [todo (range (count batches)) running #{} ok true]
                 (cond
                   (and (seq todo) (< (count running) jobs))
                   (let [i (first todo)
                         id (h/proc-spawn (vec (concat [(b/aot ctx)] (src-run-argv ctx prog work reg []) [prog "--index-batch" (str work "/batch." i)]))
                                          {:in :null :out :capture :err :inherit})]
                     (recur (rest todo) (conj running id) ok))
                   (seq running)
                   (let [r (h/proc-wait nil)] (src-route ctx (or (:out r) "")) (recur todo (disj running (:id r)) (and ok (= 0 (:exit r)))))
                   :else ok))]
        (fs/unlink (str work "/stale"))
        (doseq [i (range (count batches))] (fs/unlink (str work "/batch." i)))
        ok))))

(defn src
  "cli_src: `vs src` / `vs src!` — the program (src, or src-eval) run with the arguments, an index asked for (exit
   100) made and the command run again, up to three passes; the program's exit code."
  [ctx p]
  (b/check-env* ctx)
  (let [prog (src-program ctx (:program p))
        reg (or (env ctx "VS_SRC_CACHE") (str (b/cache-home ctx) "/vs-src/registry"))]
    (with-scratch ctx "vs-src"
      (fn [work]
        (loop [pass 1]
          (let [rc (src-run ctx prog work reg (cons (:verb p) (:args p)))]
            (if (and (= rc 100) (< pass 3))
              (if (src-index ctx prog work reg) (recur (inc pass)) 1)
              rc)))))))

;; ── execute ──────────────────────────────────────────────────────────────────────────────────────────────────────────

;; ── THE RUN'S WORKERS (the multi-threaded run every program run of `vs` is; see mesh-run) ─────────────────────────
;; The program compiled with THE MESH LINK's threads module beside it (VS_LINK_MESH=1: the link writes
;; <stem>.threads.wasm and its .tcb.json) and run by the native embedder, vs-embed-native (aot/build.c builds it beside
;; the launcher), on one shared memory, a worker a core. toolchain/wasm-threads/transform.py (Python) is not run: a build whose link
;; writes no threads module is an error. mesh-host-argv's other hosts (the C embedder over wasmtime, node) are the
;; embedders' interfaces for the wasmtime leg and the tests, not a choice the CLI offers.

(defn- embed-dir [ctx] (str (:vsroot ctx) "/src/term/hosts/c"))

(defn- native-embedder
  "vs-embed-native, beside the native launcher (aot/build.c builds both)."
  [ctx]
  (str (fs/dirname (b/aot ctx)) "/vs-embed-native"))

(defn mesh-host-argv
  "cli_mesh's host run: the threads module `threads` (the mesh link's) on `workers` workers, the program's `args` after
   `--`. embed (the default) is the native embedder, vs-embed-native mesh (src/engine/aot: vs-embed mesh's
   protocol over the module's native object); wasmtime is the C embedder over wasmtime's C library, src/term/hosts/c/vs-embed
   mesh (the bash's embed host; the Python host vs-mesh that named it is retired); node is toolchain/wasm-threads/mesh.mjs.
   The context's :records is a run list the native embedder starts the module with (THE RECORDS' RUN)."
  [ctx host threads workers args]
  (let [tail (if (seq args) (into ["--"] args) [])
        w (str workers)]
    (case host
      "node" (into ["node" (str (:vsroot ctx) "/toolchain/wasm-threads/mesh.mjs") threads "--workers" w] tail)
      "wasmtime" (into [(str (embed-dir ctx) "/vs-embed") "mesh" threads "--workers" w] tail)
      (into (into [(native-embedder ctx) "mesh" threads "--workers" w] (when-let [f (:records ctx)] ["--records" f])) tail))))

(defn embed-build!
  "src/term/hosts/c/build --if-stale: true when vs-embed exists and no source beside it (a .c file, `build`) is newer, else
   when it is built now — cc against the wasmtime C API (WASMTIME_C_API, else ~/.cache/vs-hosts/wasmtime-v45.0.1-x86_64-
   linux-c-api), written beside and renamed into place, `built …` on stderr as the bash's build says it. false, the
   reason on stderr, when it cannot be."
  [ctx]
  (let [d (embed-dir ctx) e (str d "/vs-embed")
        et (fs/mtime e)
        srcs (filter (fn [n] (or (= n "build") (str/ends-with? n ".c"))) (or (fs/list-names d) []))
        stale (or (nil? et) (not (fs/file? e)) (some (fn [n] (let [t (fs/mtime (str d "/" n))] (and t (> t et)))) srcs))]
    (if-not stale
      true
      (let [api (or (env ctx "WASMTIME_C_API") (str (env ctx "HOME") "/.cache/vs-hosts/wasmtime-v45.0.1-x86_64-linux-c-api"))
            lib (str api "/lib/libwasmtime.a")]
        (if-not (fs/file? lib)
          (do (b/errln! ctx (str "vs: the wasmtime C API is absent (" lib "): src/term/hosts/c/build fetches its release once; the native front does not"))
              false)
          (let [tmp (str e "." (fs/unique))
                r (h/proc-run ["cc" "-O2" "-Wall" "-Wextra" "-Wno-unused-parameter" (str "-I" api "/include") "-o" tmp
                               (str d "/vs-embed.c") (str d "/bench.c") (str d "/mesh.c") lib "-lpthread" "-ldl" "-lm"]
                              {:in :null :out :capture :err :capture})]
            (b/err! ctx (str (:out r) (:err r)))
            (if (and (= 0 (:exit r)) (fs/rename tmp e))
              (do (b/errln! ctx (str "built " e " against " api " (" (.slice (b/file-sha ctx lib) 0 16) " libwasmtime.a)")) true)
              (do (fs/unlink tmp) false))))))))

(defn trap-frames
  "trap_frames: when the stderr text `err` holds a wasm backtrace and the module `m` its map, the frames read through
   it (toolchain/detranspile.vs --trace) on stderr; otherwise nothing. Never fails."
  [ctx m err-file names]
  (when (and (str/includes? (or (fs/read-text err-file) "") "wasm backtrace")
             (str/includes? (or (fs/read-text m) "") "sourceMappingURL"))
    (when-let [tool (b/vs-tool ctx "detranspile")]
      (let [r (b/run-module ctx ["--dir" "/::/"] tool
                            (concat [m "--trace" err-file] (when (and names (fs/file? names)) ["--names" names]))
                            {:in :null :out :capture :err :null})
            out (str/trimr (or (:out r) ""))]
        (when (and (= 0 (:exit r)) (not= out ""))
          (b/err! ctx (str "vs: the trap's frames in the source:\n"
                           (str/join (map (fn [l] (str "  " l "\n")) (rd/source-lines out))))))))))

(defn- run-teeing
  "Runs `argv` with stdin and stdout the front's and its stderr streamed to the front's stderr as it comes and kept in
   `err-file` (the bash's `2> >(tee <file> >&2)`); its exit code. A reported run's frame is not streamed: it goes to the
   atom ctx's :report is (clj/report-split)."
  [ctx argv env-over err-file]
  (let [ph (h/proc-open argv {:in :inherit :out :inherit :err :pipe :env env-over})]
    (fs/write-file err-file "")
    (loop [held ""]
      (if-let [chunk (h/net-read (:err ph) 65536 :text)]
        (let [[now held] (if (:report ctx) (clj/report-split (str held chunk)) [chunk ""])]
          (b/err! ctx now) (fs/append-file err-file chunk) (recur held))
        (when (:report ctx)
          (let [[text more] (clj/report-take held)]
            (when text (reset! (:report ctx) text))
            (b/err! ctx more)))))
    (h/net-close (:err ph))
    (:exit (h/proc-wait (:id ph)))))

(defn- mesh-exec
  "The threads module `tw` run by the native embedder on `workers` workers over one shared memory, the working directory
   preopened at / (the run contract every `vs` run keeps). With `capture` its stdout is read ({:exit :out}, `-e`'s
   reading); else stdout is the front's and stderr is streamed and kept, so a trap's frames are read through the threads
   module's map — attached first by `map!` when one is given and the run left a wasm backtrace (THE INCREMENTAL RUN
   maps only a trapped run). {:exit :out}."
  ([ctx tw tn workers args capture] (mesh-exec ctx tw tn workers args capture nil))
  ([ctx tw tn workers args capture map!]
   (seat-there? ctx)
   ;; VS_RUN_KEEP=<dir> (the pack builder's, toolchain/engine-prebuilt/build-and-pack.sh): the threads module, its
   ;; .tcb.json and .names copied into a fresh <dir>/<n>/ before the run, so the pack can carry its per-file objects
   ;; (vs-aot --pack-objects) — the scratch dir is removed after the run. MEASURED before (C, 2026-12-08 10:29 PM ET):
   ;; a fresh install's `vs run` / `vs <file>` / `vs eval` compiled the whole system (exit 69 under VS_AOT_NO_COMPILE).
   (when-let [k (when-not (:records ctx) (env ctx "VS_RUN_KEEP"))]
     (let [d (str k "/" (fs/unique))]
       (fs/mkdirs d)
       ;; and the module the compile validated beside it (<stem>.wasm, build.vs validate-module: its own native build,
       ;; 528 C files the threads module's objects do not cover — the fresh-clone gate of d25ca77c5b4's pack, 2026-12-10,
       ;; failed file-run, run and eval-file on that build alone, "exited 69")
       (let [pw (when (str/ends-with? tw ".threads.wasm") (str (.slice tw 0 (- (.-length tw) 13)) ".wasm"))]
         (doseq [p [tw (str tw ".tcb.json") tn pw]]
           (when (and p (fs/file? p)) (fs/copy-file p (str d "/" (fs/basename p))))))))
   (let [argv (mesh-host-argv ctx "embed" tw workers args)
         envo (cond-> {"VS_MESH_PREOPEN" (:pwd ctx)} (:java-props ctx) (assoc "VS_JAVA_PROPS" (:java-props ctx)))]
     (if capture
       (let [r (h/proc-run argv {:in :inherit :out :capture :err :inherit :env envo})]
         {:exit (:exit r) :out (or (:out r) "")})
       (let [ef (str (b/tmpdir ctx) "/vs-run-err." (fs/unique))]
         (try
           (let [rc (run-teeing ctx argv envo ef)]
             (when (not= rc 0)
               (when (and map! (str/includes? (or (fs/read-text ef) "") "wasm backtrace")) (map!))
               (trap-frames ctx tw ef tn))
             ;; :ran: the exit code is the program's own. The embedder's are 71 and 134 with its crash line on stderr
             {:exit rc :out ""
              :ran (not (and (contains? #{71 134} rc) (str/includes? (or (fs/read-text ef) "") "vs-mesh: crash: ")))})
           (finally (fs/unlink ef))))))))

(defn run-workers
  "The run's thread count: a thread a core — the online CPUs (`getconf _NPROCESSORS_ONLN`), else 1 — capped by
   VS_MAX_THREADS (`--max-threads N` sets it). A count of 1 is a one-core run (a cap of 1, or a one-CPU machine) — never
   a fallback. There is no worker count to give (operator 2026-11-30: \"In Clojure/Java we don't specify thread count;
   it's implied\"): VS_WORKERS is refused, naming the cap."
  [ctx]
  (when-let [w (env ctx "VS_WORKERS")]
    (die (str "VS_WORKERS (" w ") is gone: a run takes a thread a core; cap the threads with VS_MAX_THREADS=N (or --max-threads N)") 2))
  (let [c (or (let [r (h/proc-run ["getconf" "_NPROCESSORS_ONLN"] {:out :capture :err :null :in :null})]
                (when (= 0 (:exit r)) (str/trim (or (:out r) ""))))
              "1")
        c (if (and (re-matches #"[0-9]+" c) (pos? (parse-long c))) (parse-long c) 1)
        m (env ctx "VS_MAX_THREADS")]
    (when (and m (not (and (re-matches #"[0-9]+" m) (pos? (parse-long m)))))
      (die (str "VS_MAX_THREADS is a count >= 1, not '" m "'") 2))
    (if m (min c (parse-long m)) c)))

;; EVERY RUN IS MULTI-THREADED (operator, 2026-11-22: "Nobody wants a single threaded thing that for multi threaded
;; requires `clj mesh`"; 2026-11-27: "There's just no such thing as a \"mesh\" verb in clojure world. Nor a \"make it
;; better than single threaded\" verb."). `vs run`, `vs <file>`, `vs eval`, `-e` and the clj grammar's runs all come
;; here (run-program): the program compiled with THE MESH LINK's threads module and run on the workers over one shared
;; memory. There is no mesh verb and no one-thread fallback: a program the build cannot give a threads module is an
;; error naming why. MEASURED before (2026-11-27): the fallback ("… running on one thread", one stderr line) hid the
;; native loader's missing fd_pwrite from C7's flip on — every native `vs run` ran on one thread for days, and THE
;; REFUSAL KEPT cached that answer so a warm run reached it faster.
(defn mesh-run
  "The program `file` compiled with THE MESH LINK's threads module, then run on `workers` workers with `args`;
   {:exit :out}. No whole-program cache: the compile cache is off for it (VS_COMPILE_CACHE=0). Dies when the program
   cannot be given its threads module. `keep`, when given, is called with the scratch directory and the stem before the
   run: THE INCREMENTAL RUN keeps the threads module it linked (run-incremental, a program no session holds)."
  ([ctx file workers args capture] (mesh-run ctx file workers args capture nil))
  ([ctx file workers args capture keep]
  (let [no-mt (fn [why] (die (str "vs: cannot run " file " multi-threaded: " why) 70))]
    (when-not (fs/file? (native-embedder ctx))
      (no-mt (str "the native embedder is absent (" (native-embedder ctx) "): src/engine/aot/out/build")))
    (let [base (fs/basename file)
          ctx (seated ctx file)
          stem (if (str/ends-with? base ".vs") (.slice base 0 (- (.-length base) 3)) base)]
      (with-scratch ctx "vs-run"
        (fn [t]
          ;; VS_COMPILE_VALIDATE=0: the run loads the threads module, whose own native build (mesh-exec) refuses what the
          ;; engine cannot load; validating the plain <stem>.wasm as well was a second native build of the same code
          ;; (528 C files). MEASURED 2026-12-10 (fresh clone, the pack of cec0f2b7a38): file-run, run, eval-file and
          ;; the -e tier-up each failed on that build alone ("does not validate ... exited 69"; the tier-up "refused").
          (let [cctx (-> ctx (assoc :placed true) (assoc-in [:env "VS_LINK_MESH"] "1") (assoc-in [:env "VS_SOURCEMAP_SOURCE"] base)
                         (assoc-in [:env "VS_COMPILE_CACHE"] "0") (assoc-in [:env "VS_COMPILE_VALIDATE"] "0"))
                c (b/compile-file cctx file {:out (str t "/" stem ".wasm") :quiet true})
                tw (str t "/" stem ".threads.wasm")
                tn (str t "/" stem ".threads.names")]
            (cond
              (not= 0 (:exit c)) (not-compiled ctx cctx file c)
              (not (and (pos? (or (fs/size tw) 0)) (pos? (or (fs/size (str tw ".tcb.json")) 0))))
              (do (b/err! ctx (:log c))
                  (no-mt "the build's mesh link wrote no threads module (its stderr above) — a defect, not a mode"))
              :else (do (when keep (keep t stem)) (mesh-exec ctx tw tn workers args capture))))))))))

;; ── vs edit / vs inspect / hosts (cli_edit, edit_program, edit_page, serve_program, inspect_program, cli_inspect) ────
;; edit_compile caches each compiled UI/host program once per key in <cache>/vs-edit. For `inspect`, inspect-program
;; compiles src/inspect/dashboard.vs (over THE SERVED STREAM) and inspect-run launches src/inspect/launch.vs natively (no python3);
;; eve's network itself is bb's (`bb net:local`), started by the host. For `edit`, edit-run launches vs-term, or serve.vs
;; on vs-aot --host (`--browser` / `--dom`).

(defn- edit-files
  "The files edit_compile's key names for the program `src`: it, the builder, the core, the running front (VS_FRONT:
   the bash keyed on its own script) and the sources lib_chain composes in front of it."
  [ctx src]
  (concat [src (b/artifact ctx) (b/core ctx)] (when-let [f (env ctx "VS_FRONT")] [f]) (c/lib-chain ctx src)))

(defn edit-compile
  "edit_compile: the program `src` compiled once per key into <cache>/vs-edit as <stem>-<key>.wasm (its .names beside)
   — the key the SHA-256 of the program, the builder, the core, the running front (VS_FRONT: the bash keyed on its own
   script), the sources lib_chain composes in front of it and any `extra-texts` (e.g. Veil's composed prelude) —
   `say` on stderr while it compiles; its path. A program that does not compile: its compile output on stderr, then
   `what` named, exit 1."
  ([ctx src stem say what] (edit-compile ctx src stem say what nil))
  ([ctx src stem say what extra-texts]
   (let [cache (str (b/cache-home ctx) "/vs-edit")
         files (edit-files ctx src)
         key (.slice (b/sha256-hex
                      (str (str/join (map (fn [f] (str (or (b/file-sha ctx f) "-") "\n")) files))
                           (when (seq extra-texts)
                             (str "extra\n" (str/join (map (fn [t] (str (b/sha256-hex (or t "")) "\n")) extra-texts))))))
                     0 16)
         out (str cache "/" stem "-" key ".wasm")]
     (if (and (fs/size out) (pos? (fs/size out)))
       out
       (do (fs/mkdirs cache)
           (b/errln! ctx (str say " (once per build) ..."))
           ;; THE NATIVE WARM-UP first (build.vs warm-natives!): the builder's, the core's and its variants' objects and
           ;; the source map's tool, each a cache hit once built. MEASURED before (2026-11-26 7:40 AM ET, the CP25 pair
           ;; fresh on this box): `vs inspect`'s first compile built the new builder's native object (~266 MB of C) and
           ;; the core+lib variant inside its compile, and the run's 300 s bound expired before the dashboard compiled
           (b/warm-natives! ctx)
           ;; .building.wasm is deterministic (not a timestamp): vs-aot's module name and the packed
           ;; prebuilt lookup must match the client's (John 2026-12-01: repl-<key>.<ts>-2.wasm compiled 1273 files).
           ;; THE SOURCE MAP NAMES THE PROGRAM AS THE TREE DOES (src/repl/host.vs; its libraries' entries already read
           ;; src/vs/…), not as the output's folder reaches it: that folder is this user's cache, so every machine's
           ;; module differed. MEASURED before (2026-12-02 11:26-11:31 PM ET, 70eb378ed41, linux-x86_64, one tree):
           ;; src/repl/host.vs compiled into a fresh cache was 4,504,161 B against the pack's 4,504,141 B and src/repl/repl.vs
           ;; 15,435,465 B against 15,435,445 B, the first byte apart the map's "../../../home/user/wt-f28/repl/host.vs";
           ;; another sha is another vs-aot key, so the pack's object missed (John's Mac: 60 of 1,339 C files, 148 s).
           (let [tmp (str cache "/" stem "-" key ".building.wasm")
                 tn (str (.slice tmp 0 (- (.-length tmp) 5)) ".names")
                 root (str (:vsroot ctx) "/")
                 cctx (if (and (nil? (env ctx "VS_SOURCEMAP_SOURCE")) (str/starts-with? src root))
                        (assoc-in ctx [:env "VS_SOURCEMAP_SOURCE"] (.slice src (.-length root) (.-length src)))
                        ctx)
                 r (b/compile-file cctx src {:out tmp :quiet true})]
             (if (and (= 0 (:exit r)) (fs/file? tmp))
               (do (fs/rename tmp out)
                   (when (fs/file? tn) (fs/rename tn (str (.slice out 0 (- (.-length out) 5)) ".names")))
                   out)
               (do (b/err! ctx (:log r)) (fs/unlink tmp) (fs/unlink tn) (die what 1)))))))))

(defn edit-host-argv
  "cli_edit's exec: `vs edit`'s host. `edit` is the compiled program (the editor's .wasm — its debug copy
   <stem>.debug.wasm under --debug, whose names are <stem>.names — or, under --dom, Veil's page), `serve` the browser
   host's server (serve.vs compiled; --browser and --dom), `file` the edited file's absolute path, `options` the
   parsed options."
  [ctx {:keys [edit serve file options]}]
  (let [port (or (:port options) "0")
        open (if (:no-open options) [] ["--open"])
        served [(b/aot ctx) "--host" "--inherit-env" "--dir" "/::/" serve
                (str (:vsroot ctx) "/src/term/hosts/browser") edit port]
        names (str (if (str/ends-with? edit ".debug.wasm")
                     (.slice edit 0 (- (.-length edit) (.-length ".debug.wasm")))
                     (.slice edit 0 (- (.-length edit) (.-length ".wasm"))))
                   ".names")]
    (cond
      (:dom options) (into served (concat ["--project" file "--css" (str (:vsroot ctx) "/src/edit/src/veil/app/veil.css")] open))
      (:browser options) (into served (concat ["--file" file] open))
      :else [(str (:vsroot ctx) "/src/engine/aot/out/vs-term")
             "--names" names "--dir" (str (fs/dirname file) "::/") edit (fs/basename file)])))

(defn repl-host-argv
  "launch_repl's exec: the REPL's host (src/repl/host.vs compiled: `host`) on vs-aot with the bridge and the terminal on,
   over the engine (src/repl/repl.vs compiled, or VS_REPL_ENGINE: `engine`), VS's library sources its classpath's tail."
  [ctx host engine]
  [(b/aot ctx) "--host" "--term" "--inherit-env" "--dir" "/::/" host (b/aot ctx)
   (str (:vsroot ctx) "/src") "--engine" engine])

(defn edit-program
  "edit_program: src/edit/edit.vs linked once per key into <cache>/vs-edit; with `debug?` true, its .names attached as
   <stem>.debug.wasm. Its path."
  [ctx debug?]
  (let [src (str (:vsroot ctx) "/src/edit/edit.vs")]
    (when-not (fs/file? src)
      (die (str "edit: the editor's program is absent: " src) 3))
    (let [out (edit-compile ctx src "edit" "vs edit: compiling the editor"
                            (str "edit: the editor did not compile (" src ")"))]
      (if debug?
        (let [stem (.slice out 0 (- (.-length out) 5))
              dbg (str stem ".debug.wasm")
              names (str stem ".names")]
          (when-not (fs/file? dbg)
            (when-not (fs/file? names)
              (die (str "edit --debug: the editor's names are absent (" names ")") 1))
            (b/errln! ctx "vs edit: attaching the editor's names (once per build) ...")
            (b/attach-names ctx "edit --debug" out names dbg))
          dbg)
        out))))

(defn edit-page
  "edit_page: THE VEIL PAGE (src/edit/src/veil/app/page.vs over the CLJS shims) linked once per key into <cache>/vs-edit;
   its path."
  [ctx]
  (let [veil-src (str (:vsroot ctx) "/src/edit/src")
        src (str veil-src "/veil/app/page.vs")]
    (when-not (fs/file? src)
      (die (str "edit: Veil's page is absent: " src " (`vs edit --browser` serves the text editor)") 3))
    (let [cur (env ctx "VS_CLJS_ROOTS")
          ctx2 (assoc-in ctx [:env "VS_CLJS_ROOTS"] (if cur (str veil-src ":" cur) veil-src))
          comp (b/compose ctx2 src false)]
      (edit-compile ctx2 src "veil-page" "vs edit: compiling the editor"
                    (str "edit: the editor did not compile (" src ")")
                    [(:pre-text comp)]))))

(defn serve-program
  "serve_program: the browser host's server (src/term/hosts/browser/serve.vs) linked once per key into <cache>/vs-edit;
   its path."
  [ctx]
  (let [src (str (:vsroot ctx) "/src/term/hosts/browser/serve.vs")]
    (when-not (fs/file? src)
      (die (str "edit: the browser host's server is absent: " src) 3))
    (edit-compile ctx src "serve" "vs edit: compiling the browser host's server"
                  (str "edit: the editor did not compile (" src ")"))))

(defn edit-run
  "cli_edit: check env and native hosts (`vs-term`, `vs-aot`), compile the editor (or Veil's page under `--dom`)
   and serve.vs (`--browser` / `--dom`), then run the host with stdio inherited; its exit code."
  [ctx file options]
  (let [root (:vsroot ctx)
        nterm (str root "/src/engine/aot/out/vs-term")
        naot (b/aot ctx)
        abs (fs/abs-file (:pwd ctx) file)]
    (b/check-env* ctx)
    (when-not (and (fs/file? nterm) (fs/file? naot))
      (die (str "edit: the native hosts are not built (" nterm ", " naot "): cc -o "
                root "/src/engine/aot/out/build " root "/src/engine/aot/build.c && "
                root "/src/engine/aot/out/build") 4))
    (let [argv (cond
                 (:dom options)
                 (let [wasm (edit-page ctx)
                       _ (b/errln! ctx "vs edit --dom: Veil's page runs out of memory within a few dozen keystrokes on a real file — measured 2026-10-13: the 40th on the 141-line src/edit/src/veil/app/page.vs, none in the 80 tried on a 5-line file (a compiled program has no collector: src/term/SCOPE-DECISIONS.md, decision 9); Ctrl+S saves, and what is unsaved is lost then")
                       srv (serve-program ctx)]
                   (edit-host-argv ctx {:edit wasm :serve srv :file abs :options options}))
                 (:browser options)
                 (let [wasm (edit-program ctx (:debug options))
                       srv (serve-program ctx)]
                   (edit-host-argv ctx {:edit wasm :serve srv :file abs :options options}))
                 :else
                 (let [wasm (edit-program ctx (:debug options))]
                   (edit-host-argv ctx {:edit wasm :file abs :options options})))]
      (:exit (h/proc-run argv {:in :inherit :out :inherit :err :inherit})))))

(defn inspect-program
  "inspect_program: the dashboard (src/inspect/dashboard.vs) linked, once per key, into the edit cache; its path."
  [ctx]
  (let [src (str (:vsroot ctx) "/src/inspect/dashboard.vs")]
    (when-not (fs/file? src)
      (die (str "inspect: the dashboard's program is absent: " src) 3))
    ;; the dashboard composes the vendored eve: THE SERVED STREAM serves it (build.vs eve-stream-decide) — eve's records,
    ;; not its sources. MEASURED before: with the stream off (this line's VS_EVE_STREAM=0, when the native front refused
    ;; eve programs) all of eve's sources compiled in THE SESSION, past a 300 s bound (2026-11-26 8:15 AM ET)
    (edit-compile ctx src "inspect" "vs inspect: compiling the dashboard"
                  (str "edit: the editor did not compile (" src ")"))))

(defn- inspect-broker
  "the atom broker program the simulator runs (atom.broker's broker/main.vs — the same program as on Cloudflare):
   VS_INSPECT_BROKER, else the atom.broker checkout beside <vsroot>; [main.vs its-source-root] or nil"
  [ctx]
  (let [m (or (env ctx "VS_INSPECT_BROKER")
              (str (fs/dirname (:vsroot ctx)) "/atom.broker/atom-broker/services/atom-broker/src/broker/main.vs"))]
    (when (fs/file? m) [m (fs/dirname (fs/dirname m))])))

(defn inspect-run
  "cli_inspect: `vs inspect` — the SIMULATOR (INSPECT-SIMULATOR-PLAN U6, John 2026-11-26: \"vs inspect is a simulator
   launcher … pure vs … an atom broker, a blob broker, and one or more runtimes hosting threads\"; no bb, no Python):
   check env; compile the dashboard, its host (src/inspect/launch.vs) and the simulator's programs — src/inspect/cf_sim.vs (the
   Cloudflare side: Worker and Durable Objects), src/inspect/blob_broker.vs (the object store), src/inspect/thread_runtime.vs
   (a thread runtime), and atom.broker's broker program (inspect-broker) with its source root on the library roots —
   each once per key (edit-compile); then the host on the native launcher with the bridge on, `/` preopened:
   <vsroot> <dashboard.wasm> <port> [--open], the simulator's programs in its environment (VS_INSPECT_CF_SIM,
   VS_INSPECT_BLOB, VS_INSPECT_THREAD, VS_INSPECT_BROKER_WASM, VS_AOT) and VS_BIN the native `vs` unless set; the host's
   exit code."
  [ctx options]
  (let [root (:vsroot ctx)
        dash (str root "/src/inspect/dashboard.vs")
        hsrc (str root "/src/inspect/launch.vs")
        sim (fn [n] (str root "/src/inspect/" n ".vs"))
        brk (inspect-broker ctx)]
    (b/check-env* ctx)
    (cond
      (not (fs/file? dash)) (die (str "inspect: the dashboard's program is absent: " dash) 3)
      (not (fs/file? hsrc)) (die (str "inspect: the dashboard's host is absent: " hsrc) 3)
      (nil? brk) (die (str "inspect: the atom broker's program is absent — set VS_INSPECT_BROKER to atom.broker's "
                           "atom-broker/services/atom-broker/src/broker/main.vs") 3)
      :else
      (let [wasm (inspect-program ctx)
            host (edit-compile ctx hsrc "inspect-host" "vs inspect: compiling the dashboard's host"
                               (str "inspect: the dashboard's host did not compile (" hsrc ")"))
            prog (fn [n say] (edit-compile ctx (sim n) (str "inspect-" n) say
                                           (str "inspect: the simulator's " n " did not compile (" (sim n) ")")))
            cf (prog "cf_sim" "vs inspect: compiling the simulator's Cloudflare side")
            blob (prog "blob_broker" "vs inspect: compiling the simulator's blob broker")
            thr (prog "thread_runtime" "vs inspect: compiling the simulator's thread runtime")
            bw (edit-compile (c/with-env ctx "VS_LIB_ROOTS" (second brk)) (first brk) "inspect-broker"
                             "vs inspect: compiling the atom broker"
                             (str "inspect: the atom broker did not compile (" (first brk) ")"))
            argv (into [(b/aot ctx) "--host" "--inherit-env" "--dir" "/::/" host root wasm (or (:port options) "0")]
                       (if (:no-open options) [] ["--open"]))]
        (:exit (h/proc-run argv {:in :inherit :out :inherit :err :inherit
                                 :env {"VS_BIN" (or (env ctx "VS_BIN") (str (fs/dirname (b/aot ctx)) "/vs"))
                                       "VS_AOT" (b/aot ctx)
                                       "VS_INSPECT_CF_SIM" cf "VS_INSPECT_BLOB" blob "VS_INSPECT_THREAD" thr
                                       "VS_INSPECT_BROKER_WASM" bw}}))))))

;; THE REPL ENTRY (John 2026-12-01 11:21 PM ET: "Starting the repl is still super slow"): what a start of the REPL
;; decided — the host's command line — kept in <cache home>/vs/repl-entry/<sha256 of `vs-repl-v1\n<tree>\n<cwd>`>/ as
;; THE -e ENTRY keeps a form's module: `argv` (an argument a line), `env` (NAME=VALUE a line: every variable this front
;; reads but PATH and TMPDIR, an unset one empty), `paths` (every file the decision read: the two programs, the
;; builder, the core and its module index, the launcher's vs-aot and vs-load, this front, both lib_chains, and the two
;; compiled modules) and `stats` (their stat signatures, a line each). It stands while every variable is this
;; process's and every file stats as kept — the run cache's rule (run-stats-hit?) — and aot/vs.c reads the same entry
;; and execs the host before this front boots (repl_fast). MEASURED before (2026-12-02 12:38 AM ET, 0e7d1e1c37,
;; linux-x86_64, 4 cores, load 0.2, everything compiled): `printf ':exit\n' | vs` 2.50-2.69 s; the same host command
;; line run directly 0.27-0.31 s; the front alone (`vs --help`) 0.29-0.31 s. Not kept with the run cache off
;; (VS_RUN_CACHE=0 or VS_COMPILE_CACHE=0), nor when an argument or a value holds a line break.
(def ^:private repl-entry-env-skip #{"PATH" "TMPDIR"})

(defn- repl-entry-env-text
  "THE REPL ENTRY's `env`, or nil when the context carries no list of the front's variables or a value holds a newline."
  [ctx]
  (when-let [names (seq (:env-names ctx))]
    (let [vs (map (fn [n] [n (or (env ctx n) "")]) (remove repl-entry-env-skip names))]
      (when-not (some (fn [[_ v]] (str/includes? v "\n")) vs)
        (str/join (map (fn [[n v]] (str n "=" v "\n")) vs))))))

(defn repl-entry-put!
  "THE REPL ENTRY kept: the host's command line `argv` and the `files` its choice read."
  [ctx argv files]
  (when (run-cache-on? ctx)
    (when-let [et (repl-entry-env-text ctx)]
      (let [dst (str (b/cache-home ctx) "/vs/repl-entry/" (b/sha256-hex (str "vs-repl-v1\n" (:vsroot ctx) "\n" (:pwd ctx))))
            tmp (str dst ".tmp." (fs/unique))
            ps (vec (distinct (map (fn [f] (b/path ctx f)) (remove nil? files))))
            ss (mapv (fn [p] (or (fs/stat-sig p) "-")) ps)]
        (when (and (str/starts-with? dst "/")
                   (not-any? (fn [a] (str/includes? a "\n")) (concat argv ps)))
          (fs/rm-rf tmp)
          (if (and (fs/mkdirs tmp)
                   (fs/write-file (str tmp "/argv") (str (str/join "\n" argv) "\n"))
                   (fs/write-file (str tmp "/env") et)
                   (fs/write-file (str tmp "/paths") (str (str/join "\n" ps) "\n"))
                   (fs/write-file (str tmp "/stats") (str (str/join "\n" ss) "\n")))
            (do (fs/rm-rf dst)
                (when-not (fs/rename tmp dst) (fs/rm-rf tmp)))
            (fs/rm-rf tmp)))))))

(defn- repl-init-text
  "the user.clj of a REPL given -i, -e or arguments (`clojure -M -i f.clj -r a b`): the class path's own, which it stands
   in front of, then the arguments bound, then the inits"
  [ctx {:keys [inits args]}]
  (str (some (fn [r] (fs/read-text (b/path ctx (str r "/user.clj")))) (c/lib-roots ctx)) "\n(in-ns 'user)\n"
       (when (seq args) (str "(alter-var-root #'*command-line-args* (constantly '" (pr-str (seq args)) "))\n"))
       (stage-inits ctx inits)))

(defn repl-run
  "launch_repl: compile src/repl/host.vs and src/repl/repl.vs (or VS_REPL_ENGINE) into <cache>/vs-edit and exec the REPL host
   (repl-host-argv) on vs-aot --host --term; its exit code. What it decided is kept (THE REPL ENTRY) for the next
   start. `q` is the plan: its :inits and :args run first (repl-init-text); with :roots the session's class path is the
   run's (VS_CLJ_ROOTS). Neither is kept."
  [ctx q]
  (let [own? (or (:roots q) (seq (:inits q)) (seq (:args q)))
        root (:vsroot ctx)
        hsrc (str root "/src/repl/host.vs")
        eng-env (env ctx "VS_REPL_ENGINE")
        esrc (or eng-env (str root "/src/repl/repl.vs"))]
    (b/check-env* ctx)
    (when-not (fs/file? hsrc)
      (die (str "repl: the REPL's host is absent: " hsrc) 3))
    (let [wasm? (and eng-env (str/ends-with? eng-env ".wasm") (fs/file? (b/path ctx eng-env)))
          engine (if wasm?
                   (b/path ctx eng-env)
                   (do (when-not (fs/file? esrc)
                         (die (str "repl: the REPL's engine is absent: " esrc) 3))
                       (edit-compile ctx esrc "repl" "vs: compiling the REPL's engine"
                                     (str "repl: the engine did not compile (" esrc ")"))))
          host (edit-compile ctx hsrc "repl-host" "vs: compiling the REPL's host"
                             (str "repl: the host did not compile (" hsrc ")"))
          ;; the command line's Java properties (`vs -J-Dk=v`) are this session's alone: given to the engine, never kept
          argv (cond-> (repl-host-argv ctx host engine)
                 (:java-props ctx) (into ["--env" (str "VS_JAVA_PROPS=" (:java-props ctx))]))]
      (when-not (or own? (:java-props ctx))
       (repl-entry-put! ctx argv
                       (concat [engine host (b/aot ctx) (str (fs/dirname (b/aot ctx)) "/vs-load") (b/core-modules-file ctx)]
                               (edit-files ctx hsrc)
                               (when-not wasm? (edit-files ctx esrc)))))
      (let [run (fn [dir]
                  (let [roots (remove (fn [x] (or (nil? x) (= x ""))) [dir (when (:roots q) (env ctx "VS_CLJ_ROOTS")) (env ctx "VS_REPL_PATH")])]
                    (:exit (h/proc-run argv (cond-> {:in :inherit :out :inherit :err :inherit}
                                              own? (assoc :env {"VS_REPL_PATH" (str/join ":" roots)}))))))]
        (if (or (seq (:inits q)) (seq (:args q)))
          (with-scratch ctx "vs-repl" (fn [t] (fs/write-file (str t "/user.clj") (repl-init-text ctx q)) (run t)))
          (run nil))))))

(defn build-run
  "`vs build` — THE BUILD in the language (BUILD-CUTOVER §5c; the landing lane's cutover, 2026-11-27): toolchain/vs-build.vs
   compiled once per key (edit-compile), then run on the native launcher with the bridge on and `/` preopened — the build
   spawns its sessions, the kernel census and the link through vs.host's proc family, which `vs run` does not serve. Its
   words: `vs build [--plan] [--jobs N] [--link <work>] [--land <work> <commit>] [--kernel] [--tests <names>]` runs
   `vs-build build <vsroot> …` over this tree; `vs build <verb> …` for another of vs-build.vs's verbs (mint, eve-mint, plan,
   plan2, probes, tasks) passes its words as written. The build's exit code."
  [ctx args]
  (let [root (:vsroot ctx)
        src (str root "/toolchain/vs-build.vs")]
    (b/check-env* ctx)
    (if (not (fs/file? src))
      (die (str "build: the build's program is absent: " src) 3)
      (let [;; THE BUILD IS THE LANGUAGE'S PROGRAM, as a tool is (build.vs vs-tool-src): it compiles on the language's
            ;; core (VS_CORE=vs), whatever core the programs it builds run on. Its sessions still get the caller's
            ;; environment (proc-run below). "core=vs" joins the key (edit-compile's extra-texts), so a build tool
            ;; compiled on the default core is never served for it. MEASURED before (2026-12-11 ET, this box, the K6
            ;; tree with the markers reverted, VS_CORE unset): the default core's vs-build was a 29.6 MB module with 4,551
            ;; C files, and its giant invoke/d1 was 690,692 lines of C. Under gcc's O1 pragma (ModC wrapBig), cc1 was
            ;; OOM-killed in probes 2 and 4, and in probe 3 it ran past VS_AOT_STALL_S at 7.5 GB, so every
            ;; `vs build` exited 73.
            wasm (edit-compile (c/with-env ctx "VS_CORE" "vs") src "vs-build" "vs: compiling the build (toolchain/vs-build.vs)"
                               (str "build: the build did not compile (" src ")") ["core=vs"])
            words (vec args)
            words (if (or (empty? words) (str/starts-with? (first words) "-"))
                    (into ["build" root] words)
                    words)]
        ;; VS_HOST_CMD: the build spawns its own sessions (session-start, the eve mint's) on the native launcher; it is
        ;; named by path here, so a box whose PATH lacks src/engine/aot/out builds as well (MEASURED before,
        ;; 2026-11-27: `proc: vs-aot: No such file or directory` at the harvest's spawn)
        (:exit (h/proc-run (into [(b/aot ctx) "--host" "--inherit-env" "--dir" "/::/" wasm] words)
                           {:in :inherit :out :inherit :err :inherit
                            :env {"VS_HOST_CMD" (str (b/aot ctx) " --host --inherit-env --dir /::/")}}))))))

(defn dist-run
  "`vs dist static|dynamic|jvm <app> -o <out>` — THE DISTRIBUTION SHAPES (docs/release/DISTRIBUTION.md, R4):
   toolchain/dist.vs compiled once (vs-tool), then run on the native launcher with the bridge on and `/` preopened —
   it spawns the compile, vs-aot and cc through vs.host's proc family, which `vs run` does not serve. Its first word
   the tree, then the words as written. The tool's exit code."
  [ctx args]
  (b/check-env* ctx)
  ;; THE BENCH TOOL SHIPS WITH DIST (C, 12:37 PM ET 2026-12-14, option b): dist is the verb that makes what ships, and the
  ;; engine pack already runs `bin/vs dist`, so the board test/perf/scoreboard/scoreboard.vs is built here through
  ;; vs-tool-src into <cache>/vs-tools, which build-and-pack.sh harvests (harvest_dir vs-tools, with its AOT object); a
  ;; tree whose pack carries it copies it instead (vs-tool-src). MEASURED before (John's Mac, 0f57675ede0, the first
  ;; bin/vs bench): "vs-aot: building module scoreboard-0001a028df2e3eff.building.wasm … 167 to compile", 49 s. The
  ;; board's compile failing does not fail dist (bench reports it).
  (b/vs-tool-src ctx "scoreboard" (str (:vsroot ctx) "/test/perf/scoreboard/scoreboard.vs"))
  ;; and THE BOARD'S PROGRAM (C, 1:13 PM ET 2026-12-14): its untimed first run (scoreboard.vs measure: `bin/vs run
  ;; test/perf/scoreboard/prim_rows.clj <n>` from the tree), once a cache, with VS_RUN_KEEP at <cache>/vs/bench-keep, so
  ;; mesh-exec keeps the threads module and the module its compile validated, and build-and-pack.sh's vs/ harvest AOTs
  ;; both whole (install_obj, keyed by the module's bytes). MEASURED (lane box, b9050b44bd6, one AOT cache): a second
  ;; checkout at another path ran prim_rows with no vs-aot build at all (41 s, against 40 s warm), so its modules are
  ;; content-keyed across paths. MEASURED before (John's Mac, 0f57675ede0, the first bin/vs bench): prim_rows, 217 C files
  ;; compiled in 44 s. Its failure does not fail dist either.
  (let [keep (str (b/cache-home ctx) "/vs/bench-keep")]
    (when (empty? (or (fs/list-names keep) []))
      (fs/mkdirs keep)
      (h/proc-run [(str (:vsroot ctx) "/bin/vs") "run" "test/perf/scoreboard/prim_rows.clj" "1"]
                  {:cwd (:vsroot ctx) :in :null :out :null :err :null :env {"VS_RUN_KEEP" keep}})))
  (let [tool (or (b/vs-tool ctx "dist") (die "dist: the tool toolchain/dist.vs did not compile" 1))]
    (:exit (h/proc-run (into [(b/aot ctx) "--host" "--inherit-env" "--dir" "/::/" tool (:vsroot ctx)] args)
                       {:in :inherit :out :inherit :err :inherit}))))

(defn bench-run
  "`vs bench [--runs N] [--out <rows.tsv>] …` — THE PERF TABLE, one command (John, 2026-12-08, of the compile-then-host
   recipe it replaces: \"It should be more like `vs test blah`\"): test/perf/scoreboard/scoreboard.vs compiled once
   (vs-tool-src: keyed by its sources, the builder and the core), then run on the native launcher with the bridge on and
   `/` preopened — the board runs `vs run` and `clojure` through vs.host's proc family, which `vs run` does not serve —
   over this tree, the words as written after it. The board's exit code."
  [ctx args]
  (b/check-env* ctx)
  (let [root (:vsroot ctx)
        tool (or (b/vs-tool-src ctx "scoreboard" (str root "/test/perf/scoreboard/scoreboard.vs"))
                 (die "bench: the board test/perf/scoreboard/scoreboard.vs did not compile" 1))]
    (:exit (h/proc-run (into [(b/aot ctx) "--host" "--inherit-env" "--dir" "/::/" tool "--root" root] args)
                       {:in :inherit :out :inherit :err :inherit}))))

(defn prove-run
  "`vs prove` — VsM's THEOREMS, checked by the .vs kernel (docs/type-system/U6-vsm-model.md §2.5): toolchain/vs-prove.vs
   compiled once (vs-tool: keyed by the program, the vs.vsm.* namespaces it requires, the builder and the core), then
   run on the native launcher with the bridge on and `/` preopened, its first word the tree, then the words as
   written. Bare, it spawns nothing; `--diff <rows.edn>` writes the rows' program and runs it with `<tree>/bin/vs run`,
   and `--census [<ns> …]` reads records/. The tool's exit code: 0 iff every theorem group is proved (--diff: iff the
   check passes)."
  [ctx args]
  (b/check-env* ctx)
  (let [tool (or (b/vs-tool ctx "vs-prove") (die "prove: the tool toolchain/vs-prove.vs did not compile" 1))]
    (:exit (h/proc-run (into [(b/aot ctx) "--host" "--inherit-env" "--dir" "/::/" tool (:vsroot ctx)] args)
                       {:in :inherit :out :inherit :err :inherit}))))

(defn recheck-run
  "`vs recheck [--ansatz] [--keep <dir>] | fetch | pin <ansatz commit>` — THE ONE FOREIGN STEP (docs/type-system/U6-vsm-model.md
   §2.7): toolchain/vs-recheck.vs compiled once (vs-tool), then run on the native launcher with the bridge on and `/`
   preopened — it spawns git, curl, unzip, lake and Lean's replay (with --ansatz also javac and the Clojure CLI)
   through vs.host's proc family, which `vs run` does not serve. Its first word the tree, then the words as written.
   The tool's exit code: 0 iff every checker that ran accepted every exported declaration."
  [ctx args]
  (b/check-env* ctx)
  (let [tool (or (b/vs-tool ctx "vs-recheck") (die "recheck: the tool toolchain/vs-recheck.vs did not compile" 1))]
    (:exit (h/proc-run (into [(b/aot ctx) "--host" "--inherit-env" "--dir" "/::/" tool (:vsroot ctx)] args)
                       {:in :inherit :out :inherit :err :inherit}))))

(defn- with-max-threads
  "ctx with VS_MAX_THREADS the parsed `--max-threads N` when one was given"
  [ctx m]
  (if m (assoc-in ctx [:env "VS_MAX_THREADS"] m) ctx))

(defn- with-overflow
  "ctx with THE OVERFLOW MODE of the parsed `--long-overflow MODE` (vs.main overflow-spec): :long-overflow \"throw\" for
   throw, absent for wrap and for no option — what build.vs's launches, keys and compile read (ovf-words)"
  [ctx m]
  (if (= m "throw") (assoc ctx :long-overflow "throw") (dissoc ctx :long-overflow)))

(defn- eval-form-run
  "cli_eval_form's run: `vs -e '<form>'` — the form written to a scratch e.vs and run as run_eval_file_bb runs it
   (mesh-run; no entry kept by the form's text: caching by an exact expression is ruled illegal). The run's exit code."
  [ctx p]
  (with-scratch ctx "vs-e"
    (fn [t] (fs/write-file (str t "/e.vs") (str (:form p) "\n"))
      (run-eval-file-bb ctx (str t "/e.vs") (:args p)))))

;; ── THE RECORDS RELEASE's verbs (docs/release/RELEASE-MODEL.md; John 2026-12-06 2:00 / 2:11 / 2:51 PM ET) — bin/vs's
;; bash until John 2026-12-08 (bin/vs is a stub: the launcher takes less, the front and the records more) ──────────────
;; release/RELEASE.edn pins a frozen base jar (a.b.c) + an ordered delta chain (a.b.c.d) by sha256; toolchain/release.vs
;; does the work; its blob store is a file store mirrored from r8-artifacts/records-image by toolchain/release-store.
;;   vs hydrate                 fetch + verify + lay out the pinned release (refused: nothing moves)
;;   vs release cut <library>   the delta this tree implies (records/** that differ from the pinned release); --each
;;   vs release <verb> …        refreeze / base <a.b.c> / check / status / delta … / any other release.vs verb
;;   vs release push | pull     the store's blobs to / from r8-artifacts/records-image
;;   vs release native <d> [<cross vs-aot> <cross host>]   chain row d's native objects, per host, put on its row
;;   vs release pair [<sha>]    the landing's mark: the chain so far is in this pair (default the shipped pair)

(defn- release-store [ctx] (or (env ctx "VS_RELEASE_STORE") (str (b/cache-home ctx) "/vs/release/store")))
(defn- release-cache [ctx] (str (b/cache-home ctx) "/vs/release"))

(defn release-pull-off?
  "VS_RELEASE_PULL=0: the release store is used as it is, nothing is pulled from the network"
  [ctx]
  (= (env ctx "VS_RELEASE_PULL") "0"))

(defn release-tool-pull?
  "whether the pinned release tool's blob is to be pulled before it runs: it is missing from the store and pulling is
   not off (VS_RELEASE_PULL=0: the store is used as it is; MEASURED 2026-12-13 at 3298335813a, a fresh store pulled all
   67 blobs, 150 MB, under VS_RELEASE_PULL=0 because this pull ignored it)"
  [ctx have-tool?]
  (and (not have-tool?) (not (release-pull-off? ctx))))

(defn release-tool-missing
  "the refusal when the pinned release tool's blob (sha256 `want`) is not in the store `st`"
  [ctx want st]
  (str "vs: the pinned release tool " (subs want 0 16) " is not in the store " st
       (when (release-pull-off? ctx)
         " and VS_RELEASE_PULL=0 means nothing is pulled; run `vs release pull`, or unset VS_RELEASE_PULL")))

(defn- release-pin-field
  "the second word of the line of toolchain/release.pin whose first word is `k`"
  [text k]
  (some (fn [line] (let [ws (str/split (str/trim line) #"\s+")] (when (= (first ws) k) (second ws))))
        (str/split-lines text)))

(defn- release-store-run
  "toolchain/release-store <verb> <tree> <store>: its output on stderr when `quiet` (a step of another verb)"
  [ctx verb quiet]
  (let [r (h/proc-run [(str (:vsroot ctx) "/toolchain/release-store") verb (:vsroot ctx) (release-store ctx)]
                      {:in :inherit :out (if quiet :capture :inherit) :err :inherit})]
    (when quiet (b/err! ctx (:out r)))
    (:exit r)))

(defn- release-tool
  "The PINNED, precompiled toolchain/release.vs (toolchain/release.pin), run with `words`: never compiled here (John's
   M5 receipt docs/release/receipts/mac-20261206-1702.txt: compiling it on first use AOT-built the front, 1216 C files).
   Its module is a blob of the release store, fetched with the release and sha256-verified, run on the engine's vs-aot
   when that answers from a prebuilt object (VS_AOT_NO_COMPILE=1: 69 otherwise), else on wasmtime, else refused; `/`
   preopened as `/`. {:exit n :out s}: :out the tool's stdout when `capture`, else it is passed through. With `lock`,
   each process runs under it (c/heavy-locked)."
  [ctx words capture lock]
  (let [r (:vsroot ctx)
        st (release-store ctx)
        pinf (str r "/toolchain/release.pin")
        fail (fn [msg] (b/errln! ctx msg) {:exit 1})
        outm (if capture :capture :inherit)]
    (if-not (fs/file? pinf)
      (fail (str "vs: no toolchain/release.pin in " r " (the release tool is not pinned)"))
      (let [pin (fs/read-text pinf)
            want (release-pin-field pin "wasm")
            t (str st "/sha256/" want)]
        (when (release-tool-pull? ctx (fs/file? t)) (release-store-run ctx "pull" true))
        (cond
          (not (fs/file? t)) (fail (release-tool-missing ctx want st))
          (not= (b/file-sha ctx t) want)
          (fail (str "vs: REFUSED: the release tool in " st " has sha256 " (subs (b/file-sha ctx t) 0 16) ", the pin "
                     (subs want 0 16)))
          :else
          (let [k (subs (b/sha256-hex (str (fs/read-text (str r "/toolchain/release.vs"))
                                           (fs/read-text (str r "/src/vs/toolchain/release.vs"))))
                        0 16)
                a (b/aot ctx)]
            (when (not= k (release-pin-field pin "direct"))
              (b/errln! ctx "vs: note: toolchain/release.pin predates your edit of release.vs; running the pinned tool (the landing re-pins: bin/vs run toolchain/release-pin.vs pin …)"))
            (let [n (when (fs/file? a)
                      (h/proc-run (c/heavy-locked (into [a "--host" "--dir" "/::/" t] words) lock)
                                  {:in :inherit :out outm :err :capture
                                   :env {"VS_AOT_NO_COMPILE" "1" "VS_AOT_PROGRESS" "0"}}))]
              (if (and n (not= 69 (:exit n)))
                (do (b/err! ctx (:err n)) {:exit (:exit n) :out (:out n)})
                (let [w (try (h/proc-run (c/heavy-locked (into ["wasmtime" "run" "-W" "threads=y" "-W" "shared-memory=y" "-W" "exceptions=y"
                                                              "-W" "max-wasm-stack=67108864" "--dir" "/::/" t] words) lock)
                                         {:in :inherit :out outm :err :inherit})
                             (catch :default _ nil))]
                  (if (and w (not= 127 (:exit w)))
                    {:exit (:exit w) :out (:out w)}
                    (fail "vs: REFUSED: no way to run the release tool without compiling — install wasmtime 45.0.1 (docs/build.md), or use an engine pack that carries its object")))))))))))

(defn- release-run!
  "the tool run with `words`, its exit code (stdout passed through)"
  [ctx words]
  (:exit (release-tool ctx words false nil)))

(defn- aot-law
  "vs-aot --law: [toolchain-id host] — the host is the host-recipe directory's name before its first `.`"
  [ctx]
  (let [r (h/proc-run [(b/aot ctx) "--law"] {:in :inherit :out :capture :err :capture})
        ls (str/split-lines (str/trim (or (:out r) "")))
        hr (nth ls 2 "")]
    (when (and (= 0 (:exit r)) (= 64 (count (first ls))))
      [(first ls) (first (str/split hr #"\."))])))

(defn- release-prebuilt [ctx] (str (fs/dirname (fs/dirname (b/aot ctx))) "/prebuilt"))

(defn- release-native!
  "`vs release native <d> [<cross vs-aot> <cross host>]` — THE DELTA'S NATIVE CODE, built where the release is cut: chain
   row d's record modules (the release tool's delta-modules), each built by this engine's vs-aot (`--build`, the cache
   law) and staged as <key>/<host>/module.so; then, with a cross vs-aot, the same stage cross-packed for that host
   (`--cross-pack`); each host's stage put as one jar on row d (native-put). A user's hydrate lays its host's objects
   into <aot>/prebuilt, so a delta's records load with no compile. The exit code."
  [ctx d cross xhost]
  (let [r (:vsroot ctx)
        st (release-store ctx)
        [tid host] (or (aot-law ctx) (die "vs: release native: vs-aot --law answered nothing" 1))
        w (str (release-cache ctx) "/native-build/" d)
        mods (str w "/modules")
        stage (str w "/" host)
        _ (fs/rm-rf w)
        _ (fs/mkdirs stage)
        p (release-tool ctx ["delta-modules" r st d mods] true nil)
        paths (when (= 0 (:exit p)) (remove (fn [l] (= "" (str/trim l))) (str/split-lines (or (:out p) ""))))]
    (cond
      (not= 0 (:exit p)) 1
      (empty? paths) (do (b/errln! ctx (str "vs: release native: delta " d " has no record module")) 1)
      :else
      (let [bad (keep (fn [m]
                        (let [o (h/proc-run [(b/aot ctx) "--build" m]
                                           ;; with a cross host, every module's C kept for --cross-pack (vs-aot keep_c)
                                           (cond-> {:in :inherit :out :capture :err :capture}
                                             cross (assoc :env {"VS_AOT_KEEP_C" "1"})))
                              so (str/trim (or (:out o) ""))
                              msha (fs/stem (fs/basename m))
                              key (b/sha256-hex (str "toolchain:" tid "\nmodule:" msha "\n"))
                              dst (str stage "/" key "/" host)]
                          (if (and (= 0 (:exit o)) (fs/file? so))
                            (do (fs/mkdirs dst) (fs/copy-file so (str dst "/module.so")) nil)
                            (str m ": " (str/trim (or (:err o) ""))))))
                      paths)]
        (if (seq bad)
          (do (doseq [x bad] (b/errln! ctx (str "vs: release native: build failed " x))) 1)
          (let [rc (release-run! ctx ["native-put" r st d host stage])]
            (if (or (not= 0 rc) (not cross))
              rc
              (let [xs (str w "/" xhost)
                    _ (fs/mkdirs xs)
                    x (h/proc-run [cross "--cross-pack" stage xs] {:in :inherit :out :inherit :err :inherit})]
                (if (not= 0 (:exit x))
                  (do (b/errln! ctx (str "vs: release native: " cross " --cross-pack failed")) 1)
                  (release-run! ctx ["native-put" r st d xhost xs]))))))))))

(defn hydrate-prepare-plan
  "what `vs hydrate` runs after it lays a release, so the first `vs -e` is hot: the install's own prepare step 1 (vs.c
   prepare: `-e (+ 1 2)` under VS_E_SNAP_SYNC=1 and VS_E_TIER=0) through this tree's bin/vs. The prepared -e snapshot's key
   holds <cache>/vs/release/delta.forms (vs.c snap_key_deltas), which a hydrate rewrites, so the snapshot the first launch
   prepared before it is orphaned and the first -e after the hydrate ran on the packed interpreter (MEASURED 2026-12-13 at
   3298335813a: median 134 ms of 20 fresh processes, vs 18 ms with the evaluator prepared again). nil when `vs upgrade`
   runs this hydrate (VS_UPGRADE_HYDRATE: vs.c prepares after it) or VS_E_SNAP=0 (no snapshot)."
  [ctx]
  (when-not (or (env ctx "VS_UPGRADE_HYDRATE") (= (env ctx "VS_E_SNAP") "0"))
    {:argv [(str (:vsroot ctx) "/bin/vs") "-e" "(+ 1 2)"]
     :env {"VS_E_SNAP_SYNC" "1" "VS_E_TIER" "0"}}))

(defn- hydrate-prepare!
  "runs hydrate-prepare-plan, saying so; a failure is a note, never a failed hydrate (the release is laid)"
  [ctx]
  (when-let [{:keys [argv env]} (hydrate-prepare-plan ctx)]
    (b/errln! ctx "vs: preparing the -e evaluator for the release just laid ...")
    (let [r (h/proc-run argv {:env env :in :null :out :null :err :null})]
      (when-not (= 0 (:exit r))
        (b/errln! ctx (str "vs: the -e evaluator was not prepared (exit " (:exit r) "); the first -e builds it"))))))

(defn hydrate-run
  "`vs hydrate` (and `vs upgrade`'s second step, vs.c): the store pulled (VS_RELEASE_PULL=0 skips it), then the pinned
   release fetched, verified and laid out; a refusal moves nothing. The exit code."
  [ctx]
  (let [r (:vsroot ctx)
        st (release-store ctx)
        ok (and (or (release-pull-off? ctx) (= 0 (release-store-run ctx "pull" true)))
                (= 0 (release-run! ctx (into ["hydrate" r st (release-cache ctx)]
                                             ;; this host's delta objects into the engine's prebuilt store (no compile)
                                             (when-let [[_ host] (aot-law ctx)] [(release-prebuilt ctx) host])))))]
    (if ok
      (do (hydrate-prepare! ctx) 0)
      (do (b/errln! ctx "vs: the release was NOT upgraded (refused or not fetched; the installed release stays)") 1))))

(defn- release-cut-each!
  "`vs release cut --each`: one process per phase, as the refreeze (toolchain/release.vs THE CUT IN ONE PROCESS PER
   DELTA: one process ran the 2 GiB slab out after one delta over main's records, 2026-12-13): cut-plan, then
   cut-group 0…n-1, each its own process and slab. Each group appends its delta to RELEASE.edn as it is cut (as
   cut-each did); the first refusal stops the cut there, and cut --each again re-plans over the chain as it stands.
   VS_HEAVY_LOCK (heavy-lock): each process takes the lock and drops it when it exits — the cut never holds it between
   groups, so other heavy jobs run in its gaps (flock is not FIFO: a waiting job may go first)."
  [ctx r st]
  (let [lock (c/heavy-lock ctx)
        p1 (if (and lock (not= 0 (:exit (try (h/proc-run ["flock" "--version"] {:in :inherit :out :capture :err :capture})
                                              (catch :default _ {:exit 127})))))
             (do (b/errln! ctx (str "vs: REFUSED: VS_HEAVY_LOCK is " lock " and there is no flock(1) on PATH")) {:exit 1})
             (release-tool ctx ["cut-plan" r st] true lock))
        o (or (:out p1) "")]
    (b/out! ctx o)
    (if (not= 0 (:exit p1))
      1
      (let [n (some (fn [line] (let [ws (str/split (str/trim line) #"\s+")]
                                 (when (and (= (first ws) "RELEASE") (= (second ws) "cut-plan")
                                            (re-matches #"[0-9]+" (nth ws 2 "")))
                                   (parse-long (nth ws 2)))))
                    (str/split-lines o))]
        (if (nil? n)
          (do (b/errln! ctx "vs: release cut --each: phase 1 printed no group count") 1)
          (loop [i 0]
            (cond (>= i n) 0
                  (not= 0 (:exit (release-tool ctx ["cut-group" r st (str i)] false lock))) 1
                  :else (recur (inc i)))))))))

(defn release-run
  "`vs release <verb> …`, the tree and the store filled in; the exit code"
  [ctx args]
  (let [r (:vsroot ctx)
        st (release-store ctx)
        [v & more] args
        a1 (first more)]
    (case v
      "cut" (cond (= a1 "--each") (release-cut-each! ctx r st)
                  a1 (release-run! ctx ["cut" r st a1])
                  :else (do (b/errln! ctx "vs: release cut <library>|--each") 1))
      "delta" (release-run! ctx (into ["delta" r st] more))
      ;; three processes, one image each (toolchain/release.vs THE REFREEZE IN THREE PHASES: one process ran the 2 GiB
      ;; slab out, 2026-12-06); a refusal in any phase moves nothing (RELEASE.edn is written by the last)
      "refreeze" (let [p1 (release-tool ctx ["refreeze-put" r st] true nil)
                       o (or (:out p1) "")]
                   (b/out! ctx o)
                   (if (not= 0 (:exit p1))
                     1
                     (let [h (some (fn [line] (let [ws (str/split (str/trim line) #"\s+")]
                                                (when (and (= (first ws) "RELEASE") (= (second ws) "refreeze-put"))
                                                  (nth ws 2 nil))))
                                   (str/split-lines o))]
                       (cond
                         (not h) (do (b/errln! ctx "vs: release refreeze: phase 1 printed no sha") 1)
                         (not= 0 (release-run! ctx ["refreeze-again" r st h])) 1
                         :else (release-run! ctx ["refreeze-commit" r st h])))))
      "base" (if a1 (release-run! ctx ["base" r a1 st]) (do (b/errln! ctx "vs: release base <a.b.c>") 1))
      "check" (release-run! ctx (if (= a1 "--caps") ["check" r "--caps"] ["check" r]))
      "status" (release-run! ctx ["status" r (release-cache ctx)])
      ;; the landing's mark: deltas 1…n are in this pair (default: the tree's shipped pair)
      "pair" (release-run! ctx ["pair" r (or a1 (b/file-sha ctx (b/artifact ctx)))])
      "native" (if a1 (release-native! ctx a1 (second more) (nth more 2 nil))
                   (do (b/errln! ctx "vs: release native <d> [<cross vs-aot> <cross host>]") 1))
      ("push" "pull") (release-store-run ctx v false)
      (release-run! ctx (vec args)))))

(defn execute
  "The work of a verb vs.main parsed (its plan's :do): compile, run, eval, -e, count, the clj grammar's runs,
   detranspile, dwarf, src; the exit code. A die anywhere below ends it with its message on stderr."
  [ctx p]
  (try
    (case (:do p)
      :print-sources (do (b/out! ctx (b/print-sources ctx (:file p))) 0)
      :compile (:exit (b/compile-file (seat-or-without (with-overflow ctx (:long-overflow (:options p))) (:file p)) (:file p) (assoc (:options p) :out (:out (:options p)))))
      :run (:exit (run-program (with-overflow (with-max-threads ctx (:max-threads p)) (:long-overflow p)) (:file p) :run (:args p) false))
      :repl (repl-run (cond-> ctx (:java-props p) (assoc :java-props (:java-props p))) p)
      :edit (edit-run ctx (:file p) (:options p))
      :inspect (inspect-run ctx (:options p))
      :build (build-run ctx (:args p))
      :dist (dist-run ctx (:args p))
      :bench (bench-run ctx (:args p))
      :prove (prove-run ctx (:args p))
      :recheck (recheck-run ctx (:args p))
      :release (release-run ctx (:args p))
      :hydrate (hydrate-run ctx)
      :eval (:exit (run-program (with-overflow (with-max-threads ctx (:max-threads p)) (:long-overflow p)) (:file p) :eval (:args p) false))
      :eval-form (eval-form-run (with-overflow ctx (:long-overflow p)) p)
      :count (count-forms ctx (:file p))
      (:clj :thrown) (clj-reported ctx p)
      :clojure (clojure-run ctx p)
      :target (target-run ctx p)
      :detranspile (detranspile ctx p)
      :dwarf (dwarf ctx p)
      :src (src ctx p)
      :test (t/test-mode (with-overflow ctx (:long-overflow (:options p))) p)
      ;; a sixth word, `throw`, is the parent run's overflow mode (vs.main: the mode is a word of the command line)
      :test-one (let [[f res dir tmo core ovf] (:args p)]
                  (t/test-one-to (with-overflow (b/table-ctx ctx) ovf) f res dir (parse-long tmo) (= core "1")))
      :compile-windowed (let [ctx (with-overflow (b/table-ctx ctx) (:long-overflow p))]
                          (when (and (:single p) (not (b/core-usable? ctx)))
                            (die (str "compile: no core to link over — " (b/core ctx) " with a manifest naming " (b/artifact ctx)
                                      " (VS_LINK_CORE=0 turns it off)") 3))
                          (b/compile-windowed ctx (:file p) (:single p))))
    (catch :default e
      (if-let [x (:vs.main/exit (ex-data e))]
        (do (b/errln! ctx (ex-message e)) x)
        (throw e)))))
