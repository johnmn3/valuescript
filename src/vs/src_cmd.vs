;; src_cmd.vs — the `vs src` / `vs src!` command line (ns vs.src-cmd): the sixteen subcommands of the retired
;; src_cmd.js (dd4001732^:bin/lib/src_cmd.js) — their argument shapes, output lines and exit codes — over vs.src-api.
;;
;;   vs src  <file>                                   list the defs
;;   vs src  <file> <name> [path…]                    print a def, or the node at a path inside it
;;   vs src  <file> [<name> [path…]] --json           the same as JSON ([{name, kind}…] / {name, source})
;;   vs src  find <pattern> [paths…]                  names (symbols, keywords) holding a pattern
;;   vs src  refs <ns/name> [paths…]                  references
;;   vs src  callers <ns/name> [paths…]               call sites
;;   vs src  overview [paths…]                        defs per namespace: type, arity, line, docstring
;;   vs src  history <ns|file> [name]                 the version history (of one def)
;;   vs src! <file> <name> [path…] -- <src>           replace
;;   vs src! <file> <name> [path…] --remove           remove
;;   vs src! <file> assoc-in <name> [path…] -- <src>  replace at a path
;;   vs src! <file> dissoc <name> [path…]             remove at a path
;;   vs src! <file> update-in <name> [path…] -- <fn>  (fn (read-string <node>)) printed back
;;   vs src! <file> --eval '<expr>'                   evaluate with src / src! / src-defs / src-raw in scope
;;   vs src! rename! <ns/old> <new> [paths…]          rename a def and its references
;;   vs src! insert! <ns/anchor> <position> -- <src>  insert before / after / body-start / body-end
;;   vs src! undo! <file>                             restore the previous version
;;   vs src! <file> save [--force] · revert · eval [<name> [path…]]   the buffer: write it, discard it, evaluate it
;;   vs src  status                                   the files with unsaved buffers
;; A write reaches the file's buffer (vs.src-api THE BUFFER), not the file; `--save` on a write saves what it changed.
;; The work's file-first spellings are accepted beside them where the two cannot be confused: `find <file> <pattern>`,
;; `refs|callers <file> <name>`, `history <file> [name]`, `src! <file> <name> [path…] assoc-in|dissoc|update-in …`,
;; `src! <file> <old> rename! <new>`, `src! <file> insert! [<anchor> [path…] <position>] -- <src>` (no anchor: at
;; the end; a path: before / after the node there, inside the anchor def), `src! <file> undo!`.
;;
;; `run` takes the arguments and a context {:cwd :out :err :eval :work} — :out / :err take one line at a time, :eval
;; the evaluator (vs.src-eval; nil in the program without it), :work the launcher's scratch directory — and answers
;; the exit code: 0 done · 1 usage, or nothing to do (src_cmd.js's 1s) · 2 the edit or read failed · 100 the
;; launcher must index the files listed in <work>/stale first (more source than one process parses).
(ns vs.src-cmd {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.cst :as cst]
            [vs.src-api :as api]))

(def read-subs ["find" "refs" "callers" "overview" "history" "status"])
(def write-subs ["rename!" "insert!" "undo!"])
(def verbs ["assoc-in" "dissoc" "update-in"])
(def positions ["before" "after" "body-start" "body-end"])

(defn -in? [xs x] (some (fn [y] (= y x)) xs))

(def help-lines
  ["vs src / vs src! — structural reads and edits of Clojure-family source (.vs .clj .cljc .cljs .edn)."
   ""
   "  vs src  <file>                                  list all defs"
   "  vs src  <file> <name> [path...]                 print a def, or the node at a path inside it"
   "  vs src  <file> [<name> [path...]] --json        the same as JSON: [{name, kind}...] / {name, source}"
   "  vs src  find <pattern> [paths...]               symbols and keywords whose text holds <pattern>"
   "  vs src  refs <ns/name> [paths...]               references (aliases, :refer, same-namespace names)"
   "  vs src  callers <ns/name> [paths...]            call sites"
   "  vs src  overview [paths...]                     each namespace's defs: type, arity, line, docstring"
   "  vs src  history <ns|file> [name]                the version history of a file (or of one def)"
   ""
   "  vs src! <file> <name> [path...] -- <src>        replace a def or the node at a path"
   "  vs src! <file> <name> [path...] --remove        remove a def or the node at a path"
   "  vs src! <file> assoc-in <name> [path...] -- <src>"
   "  vs src! <file> dissoc <name> [path...]"
   "  vs src! <file> update-in <name> [path...] -- <fn>   (fn <the node, read>), printed back"
   "  vs src! <file> --eval '<expr>'                  evaluate with src, src!, src-defs, src-raw in scope"
   "  vs src! rename! <ns/old-name> <new-name> [paths...]"
   "  vs src! insert! <ns/anchor> <position> -- <src>  position: before | after | body-start | body-end"
   "  vs src! undo! <file>                            restore the version before the last write"
   "  vs src! <file> save [--force]                   write the file's buffer to the file (--force: over a file"
   "                                                  changed on disk since it was read)"
   "  vs src! <file> revert                           discard the buffer: the file's bytes again"
   "  vs src! <file> eval [<name> [path...]]          evaluate a def of the buffer (after its ns form), or all of it"
   "  vs src  status                                  the files whose buffers hold unsaved edits"
   ""
   "A write reaches the file's buffer, not the file: the registry keeps it (a version, at once), reads see it, and"
   "save writes it (--save on any write saves what it changed). VS_SRC_EVAL_ON_SAVE=1: save evaluates the file too."
   ""
   "Also accepted: find <file> <pattern> · refs|callers <file> <name> · history <file> [name] ·"
   "  src! <file> <name> [path...] assoc-in|dissoc|update-in ... · src! <file> <old> rename! <new> ·"
   "  src! <file> insert! [<anchor> [path...] <position>] -- <src> (no anchor: at the end of the file; a path: before/after the node there) · src! <file> undo! ·"
   "  src! save|revert <file> · src! eval <file> [<name> [path...]]"
   ""
   "A path segment is a form index (0 = the head) or a map key (:host). [paths...] default to the working directory."
   "Every file read is kept in the registry (VS_SRC_CACHE, default ${XDG_CACHE_HOME:-~/.cache}/vs-src/registry): a later"
   "command reads it from there while the file is unchanged; every write is a version (vs src history), undone by"
   "vs src! undo!."
   ""
   "Examples:"
   "  vs src  app.vs                               # list all defs"
   "  vs src  app.vs create-user                   # print the def"
   "  vs src  app.vs config 2 :host                # :host value in config map"
   "  vs src! app.vs create-user 3 -- '[name contact]'"
   "  vs src! app.vs old-fn --remove"])

(defn -help! [ctx] (doseq [l help-lines] ((:out ctx) l)) 0)

(defn -seg
  "a path segment: an integer form index, or a map key (src_cmd.js parseSeg)"
  [s]
  (let [v (api/-int s)] (if (nil? v) s v)))

(defn -abs [ctx p] (api/abs-path (:cwd ctx) p))
(defn -rel [ctx abs] (api/rel-path (:cwd ctx) abs))

(defn -err! [ctx & parts] ((:err ctx) (apply str parts)))
(defn -out! [ctx s] ((:out ctx) s))

(defn -index-needed [files] (ex-info "index needed" {:vs.src/index-needed files}))

(defn load-all!
  "loads the files into the registry — fresh cache entries at once, the rest parsed here unless they come to more
   than the registry's budget and a launcher is there to index them (:work), in which case it throws index-needed.
   Answers their keys, in order"
  [reg files ctx]
  (let [stale (make-array 0)
        keys (make-array (count files))]
    (doseq [[i f] (map-indexed vector files)]
      (let [k (api/load-cached! reg f)]
        (if (nil? k) (conj! stale i) (aset keys i k))))
    (let [total (reduce + 0 (map (fn [i] (let [s (api/stat (nth files i))] (if (nil? s) 0 (:size s)))) (vec stale)))]
      (if (and (not (nil? (:work ctx))) (> (alength stale) 1) (> total (:budget reg)))
        (throw (-index-needed (vec (map (fn [i] (nth files i)) (vec stale)))))
        nil)
      (doseq [i (vec stale)] (aset keys i (api/load-file! reg (nth files i))))
      (vec keys))))

(defn -search-keys
  "the registry keys of the files under the paths (default: the working directory), plus `extra` (a file)"
  [reg ctx paths extra]
  (let [abs (vec (map (fn [p] (-abs ctx p)) (if (empty? paths) [(:cwd ctx)] paths)))
        files (api/walk-files abs)
        files (if (or (nil? extra) (-in? files extra)) files (conj files extra))]
    (load-all! reg files ctx)))

(defn -ns-of-file
  "the ns of a loaded file's entry, or nil"
  [reg key]
  (:ns (api/entry reg key)))

(defn -def-suffix [d] (if (nil? d) "" (str " (in " d ")")))

(defn -rel-memo
  "-rel with the last file's answer kept (a result run names one file many times over)"
  [ctx]
  (let [last (atom nil)]
    (fn [abs]
      (let [l @last]
        (if (and (not (nil? l)) (= (nth l 0) abs))
          (nth l 1)
          (let [r (-rel ctx abs)] (reset! last [abs r]) r))))))

(defn -loc
  "<rel>:<line>:<col> of a result [file line col …]"
  [rel r]
  (str (rel (nth r 0)) ":" (nth r 1) ":" (nth r 2)))

;; ── reads ─────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn -script-refused
  "a JavaScript / TypeScript file named to a read or a write is refused, with its message: vs.cst's grammar reads
   Clojure-family source, and the retired tools read these through the JS-era language adapters (src/vs/lang/), which
   are not carried. Answers the exit code, or nil for any other file"
  [ctx abs]
  (if (api/script-file? abs)
    (do (-err! ctx "vs src: " (-rel ctx abs)
               ": a JavaScript/TypeScript file — vs src reads Clojure-family source (.vs .clj .cljc .cljs .edn)")
        1)
    nil))

(defn -hex-digit [d] (.slice "0123456789abcdef" d (inc d)))

(defn -json-str
  "s as a JSON string literal, as JSON.stringify writes one: \" \\ and the control characters escaped (\\b \\f \\n
   \\r \\t, else \\u00xx), every other byte as it is"
  [s]
  (let [out (make-array 0) n (.-length s)]
    (conj! out "\"")
    (loop [i 0 run 0]
      (if (>= i n)
        (do (conj! out (.slice s run n)) (conj! out "\"") (api/-join out))
        (let [c (.charCodeAt s i)
              rep (cond (= c 34) "\\\"" (= c 92) "\\\\" (= c 10) "\\n" (= c 13) "\\r" (= c 9) "\\t"
                        (= c 8) "\\b" (= c 12) "\\f"
                        (< c 32) (str "\\u00" (if (< c 16) "0" "1") (-hex-digit (mod c 16)))
                        :else nil)]
          (if (nil? rep)
            (recur (inc i) run)
            (do (conj! out (.slice s run i)) (conj! out rep) (recur (inc i) (inc i)))))))))

(defn -cmd-read
  "list (no name) or read; json? — src_cmd.js's --json: the list as [{name, kind}…] (vs.cst/list-defs-with-kind),
   the read as {name, source}"
  [reg ctx file name path json?]
  (let [abs (-abs ctx file)]
    (cond
      (not (api/file? abs)) (do (-err! ctx "vs src: file not found: " abs) 1)
      (api/script-file? abs) (-script-refused ctx abs)
      :else
      (let [k (api/load-file! reg abs)]
        (if (nil? name)
          (let [defs (api/list-defs reg k)]
            (cond
              (and (empty? defs) json?) (do (-out! ctx "[]") 0)
              (empty? defs) (do (-err! ctx "(no defs in " abs ")") 0)
              json?
              (do (-out! ctx (str "["
                                  (str/join "," (map (fn [m] (str "{\"name\":" (-json-str (get m "name"))
                                                                  ",\"kind\":" (-json-str (get m "kind")) "}"))
                                                     (vec (cst/list-defs-with-kind (api/entry-cst reg k)))))
                                  "]"))
                  0)
              :else (do (doseq [d defs] (-out! ctx d)) 0)))
          (let [r (try (api/read-at reg k name path)
                       (catch :default e (-err! ctx "vs src: " (ex-message e)) ::failed))]
            (cond
              (= r ::failed) 2
              (nil? r)
              (let [avail (api/list-defs reg k)
                    shown (str/join ", " (take 10 avail))
                    more (if (> (count avail) 10) (str ", ... (" (count avail) " total)") "")]
                (-err! ctx "vs src: no def '" name "' in " (-rel ctx abs) ". Available: " shown more)
                1)
              json? (do (-out! ctx (str "{\"name\":" (-json-str name) ",\"source\":" (-json-str r) "}")) 0)
              :else (do (-out! ctx r) 0))))))))

(defn -cmd-find [reg ctx args]
  (if (empty? args)
    (do (-err! ctx "vs src find: need a <pattern>") 1)
    (let [lane? (and (= (count args) 2) (api/file? (-abs ctx (nth args 0))) (nil? (api/stat (-abs ctx (nth args 1)))))
          pattern (if lane? (nth args 1) (nth args 0))
          paths (if lane? [(nth args 0)] (vec (rest args)))
          keys (-search-keys reg ctx paths nil)
          rel (-rel-memo ctx)
          n (atom 0)]
      (api/find-each reg keys pattern
                     (fn [r] (swap! n inc) (-out! ctx (str (-loc rel r) (-def-suffix (nth r 3)) "  " (nth r 4)))))
      (if (= @n 0) (-err! ctx "(no matches)") nil)
      0)))

(defn -target-and-keys
  "[target keys] of refs / callers / rename!: `<ns/name> [paths…]`, or the work's `<file> <name>` (the file's ns, the
   working directory's files and the file itself)"
  [reg ctx args]
  (let [f (-abs ctx (nth args 0))]
    (if (and (>= (count args) 2) (api/file? f))
      (let [fk (api/load-file! reg f)
            nsn (-ns-of-file reg fk)
            keys (-search-keys reg ctx [] f)]
        [(if (nil? nsn) (nth args 1) (str nsn "/" (nth args 1))) keys (vec (drop 2 args))])
      [(nth args 0) (-search-keys reg ctx (vec (rest args)) nil) []])))

(defn -cmd-refs [reg ctx args]
  (if (empty? args)
    (do (-err! ctx "vs src refs: need a <ns/name>") 1)
    (let [[target keys] (-target-and-keys reg ctx args)
          rel (-rel-memo ctx)
          n (atom 0)]
      (api/refs-each reg keys target
                     (fn [r] (swap! n inc)
                       (-out! ctx (str (-loc rel r) (-def-suffix (nth r 3)) (if (nth r 4) " [qualified]" "")))))
      (if (= @n 0) (-err! ctx "(no references found)") nil)
      0)))

(defn -cmd-callers [reg ctx args]
  (if (empty? args)
    (do (-err! ctx "vs src callers: need a <ns/name>") 1)
    (let [[target keys] (-target-and-keys reg ctx args)
          rel (-rel-memo ctx)
          n (atom 0)]
      (api/callers-each reg keys target
                        (fn [r] (swap! n inc) (-out! ctx (str (-loc rel r) (-def-suffix (nth r 3)) "  " (nth r 4)))))
      (if (= @n 0) (-err! ctx "(no callers found)") nil)
      0)))

(defn -cmd-overview [reg ctx args]
  (let [keys (-search-keys reg ctx args nil)]
    (doseq [k keys]
      (let [e (api/entry reg k)
            rel (-rel ctx (:file e))
            rows (api/form-rows reg k)]
        (-out! ctx "")
        (-out! ctx (str (or (:ns e) (api/ns-from-path rel)) " (" rel ")"))
        (loop [i 0]
          (if (< i (alength rows))
            (let [r (aget rows i) arity (aget r 6) doc (aget r 7)]
              (-out! ctx (str "  " (aget r 0) " " (aget r 1)
                              (if (= arity "~") "" (str " [" arity "]"))
                              "  :" (aget r 5)
                              (if (or (nil? doc) (= doc "")) "" (str "  \"" (api/-u16-prefix doc 60) "\""))))
              (recur (inc i)))
            nil))))
    (if (empty? keys) (-err! ctx "(no namespaces found)") nil)
    0))

(defn -key-of-ns
  "the key of the file under the working directory that declares ns `nsn`, or nil"
  [reg ctx nsn]
  (let [keys (-search-keys reg ctx [] nil)]
    (some (fn [k] (if (= (:ns (api/entry reg k)) nsn) k nil)) keys)))

(defn -cmd-history [reg ctx args]
  (if (empty? args)
    (do (-err! ctx "vs src history: need a <ns> name") 1)
    (let [f (-abs ctx (nth args 0))
          k (cond (api/script-file? f) nil
                  (api/file? f) (api/load-file! reg f)
                  :else (-key-of-ns reg ctx (nth args 0)))
          name (if (and (api/file? f) (>= (count args) 2)) (nth args 1) nil)
          rows (if (nil? k) [] (api/history-of reg k name))]
      (if (empty? rows)
        (do (-err! ctx "(no edit history for " (nth args 0) (if (nil? name) "" (str " " name)) ")") 0)
        (do (doseq [r rows]
              (-out! ctx (str "  v" (:version r) "  " (api/et-time (:at r)) "  " (:cause r) "  " (:preview r))))
            0)))))

;; ── writes ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn -split-dashdash
  "[before after-or-nil] of args around the first `--`; after joined with spaces (src_cmd.js joined argv with ' ')"
  [args]
  (let [i (loop [i 0] (if (< i (count args)) (if (= (nth args i) "--") i (recur (inc i))) -1))]
    (if (< i 0) [args nil] [(vec (take i args)) (str/join " " (drop (inc i) args))])))

(defn -target-label [name path]
  (if (empty? path) name (str name " at [" (api/path-str path) "]")))

(defn -load-for-write
  "the key of the file to edit, or an exit code (after its message)"
  [reg ctx file]
  (let [abs (-abs ctx file)]
    (cond
      (not (api/file? abs)) (do (-err! ctx "vs src: file not found: " abs) 1)
      (api/script-file? abs) (-script-refused ctx abs)
      :else (api/load-file! reg abs))))

(defn -update-in! [reg ctx key name path fn-src]
  (if (nil? (:eval ctx))
    (throw (ex-info "update-in needs the evaluator (vs src! runs the src-eval program for update-in)" {}))
    (let [current (api/read-raw-at reg key name path)
          new-src ((:update-in (:eval ctx)) current fn-src)]
      (api/write-at! reg key name path new-src
                     (str "src! update-in " (-target-label name path))))))

(defn -cmd-edit
  "replace / remove / assoc-in / dissoc / update-in on <file> <name> [path…]; p is -parse-edit's answer (one map: a
   fn of eight parameters whose body holds a try is an emit gap on the compiled path, MEASURED 2026-10-06)"
  [reg ctx file p]
  (let [verb (:verb p) name (:name p) path (:path p) new-src (:src p) remove? (:remove p)
        k (-load-for-write reg ctx file)]
    (if (number? k)
      k
      (let [abs (:file (api/entry reg k))
            label (or verb (if remove? "remove" "replace"))]
        (try
          (cond
            (= verb "update-in")
            (if (nil? new-src)
              (throw (ex-info "update-in: need '-- <fn-expr>'" {::usage true}))
              (if (nil? (-ns-of-file reg k))
                (throw (ex-info "update-in: file has no (ns ...) declaration" {::usage true}))
                (-update-in! reg ctx k name path new-src)))
            (or (= verb "dissoc") remove?)
            (api/write-at! reg k name path nil (str "src! " label " " (-target-label name path)))
            :else
            (api/write-at! reg k name path new-src (str "src! " label " " (-target-label name path))))
          (-err! ctx "vs src! " label ": updated " (-target-label name path) " in " (-rel ctx abs))
          0
          (catch :default e
            (if (::usage (ex-data e))
              (do (-err! ctx "vs src! " (ex-message e)) 1)
              (do (-err! ctx (if (= verb "update-in") "vs src! update-in: " "vs src!: ") (ex-message e)) 2))))))))

(defn -cmd-eval [reg ctx file expr]
  (let [k (-load-for-write reg ctx file)]
    (if (number? k)
      k
      (let [abs (:file (api/entry reg k))]
        (cond
          (or (nil? expr) (= (str/trim expr) "")) (do (-err! ctx "vs src!: --eval needs an expression") 1)
          (nil? (-ns-of-file reg k)) (do (-err! ctx "vs src!: file has no (ns ...) declaration") 1)
          (nil? (:eval ctx)) (do (-err! ctx "vs src!: eval failed: --eval needs the evaluator (vs src! runs the src-eval program for it)") 2)
          :else
          (let [r ((:eval-expr (:eval ctx)) reg ctx expr)]
            (if (nil? r)
              (do (-err! ctx "vs src!: evaluated expression against " (-rel ctx abs)) 0)
              (do (-err! ctx "vs src!: eval failed: " r) 2))))))))

(defn -cmd-rename [reg ctx args]
  (if (< (count args) 2)
    (do (-err! ctx "vs src! rename!: need <ns/old-name> <new-name> [files...]") 1)
    (let [[target keys] [(nth args 0) (-search-keys reg ctx (vec (drop 2 args)) nil)]
          r (api/rename-in! reg keys target (nth args 1))]
      (-err! ctx "vs src! rename!: renamed " (:renamed r) " occurrences across " (count (:keys r)) " file(s)")
      (doseq [k (:keys r)] (-err! ctx "  " (-rel ctx (:file (api/entry reg k)))))
      0)))

(defn -cmd-rename-lane
  "src! <file> <old> rename! <new>: the def of <file>'s ns, renamed across the working directory's files and <file>"
  [reg ctx file old new-name]
  (let [k (-load-for-write reg ctx file)]
    (if (number? k)
      k
      (let [abs (:file (api/entry reg k))
            nsn (-ns-of-file reg k)
            keys (-search-keys reg ctx [] abs)
            r (api/rename-in! reg keys (if (nil? nsn) old (str nsn "/" old)) new-name)]
        (-err! ctx "vs src! rename!: renamed " (:renamed r) " occurrences across " (count (:keys r)) " file(s)")
        (doseq [k (:keys r)] (-err! ctx "  " (-rel ctx (:file (api/entry reg k)))))
        0))))

(defn -insert! [reg ctx k anchor path position src]
  (let [abs (:file (api/entry reg k))
        at (if (nil? anchor)
             "at the end"
             (str position " " anchor
                  (if (empty? path) "" (str " [" (str/join " " path) "]"))))]
    (try
      (if (empty? path)
        (api/insert-at! reg k anchor position src (str "src! insert! " at))
        (api/insert-in! reg k anchor path position src (str "src! insert! " at)))
      (-err! ctx "vs src! insert!: inserted " at " in " (-rel ctx abs))
      0
      (catch :default e (-err! ctx "vs src! insert!: " (ex-message e)) 2))))

(defn -cmd-insert
  "src! insert! <ns/anchor> <position> [files…] -- <src>"
  [reg ctx args]
  (let [[before src] (-split-dashdash args)]
    (cond
      (< (count args) 2)
      (do
        (-err! ctx
               "vs src! insert!: need <ns/anchor> <position> -- <new-source>")
        1)
      (nil? src)
      (do
        (-err! ctx "vs src! insert!: need -- <new-source>")
        1)
      (= (str/trim src) "")
      (do
        (-err! ctx "vs src! insert!: empty source after --")
        1)
      (< (.lastIndexOf (nth args 0) "/") 0)
      (do
        (-err! ctx "vs src! insert!: anchor must be \"ns/name\"")
        1)
      :else
      (let [anchor (nth args 0)
            slash (.lastIndexOf anchor "/")
            nsn (.slice anchor 0 slash)
            dname (.slice anchor (inc slash))
            targets (vec (drop 2 before))
            keys (if (and (> (count targets) 0)
                          (not (nil? (api/stat (-abs ctx (nth targets 0))))))
                   (-search-keys reg ctx targets nil)
                   (-search-keys reg ctx [] nil))
            k (some (fn [k] (if (= (:ns (api/entry reg k)) nsn) k nil)) keys)]
        (if (nil? k)
          (do
            (-err! ctx "vs src! insert!: namespace \"" nsn "\" not found")
            1)
          (-insert! reg ctx k dname [] (nth args 1) src))))))

(defn -cmd-insert-lane
  "src! <file> insert! [<anchor> [path…] <position>] -- <src> · src! <file> insert! <src>"
  [reg ctx file args]
  (let [[before src] (-split-dashdash args)
        k (-load-for-write reg ctx file)]
    (cond
      (number? k) k
      (and (nil? src) (= (count args) 1))
      (-insert! reg ctx k nil [] nil (nth args 0)) (nil? src)
      (do
        (-err! ctx "vs src! insert!: need -- <new-source>")
        1)
      (= (str/trim src) "")
      (do
        (-err! ctx "vs src! insert!: empty source after --")
        1)
      (= (count before) 0) (-insert! reg ctx k nil [] nil src)
      (= (count before) 2)
      (-insert! reg ctx k (nth before 0) [] (nth before 1) src)
      (> (count before) 2)
      (-insert! reg ctx k (nth before 0)
                (vec (map -seg (subvec before 1 (dec (count before)))))
                (nth before (dec (count before))) src)
      :else
      (do
        (-err! ctx
               "vs src! insert!: need [<anchor> [path…] <position>] -- <new-source>")
        1))))

(defn -cmd-undo [reg ctx file]
  (if (nil? file)
    (do (-err! ctx "vs src! undo!: need a <file>") 1)
    (let [k (-load-for-write reg ctx file)]
      (if (number? k)
        k
        (let [e (api/entry reg k)
              who (or (:ns e) (-rel ctx (:file e)))]
          (try
            (api/undo! reg k)
            (-err! ctx "vs src! undo!: restored " who " to previous version in " (-rel ctx (:file e)))
            0
            (catch :default x
              (if (:vs.src/no-undo (ex-data x))
                (do (-err! ctx "vs src! undo!: " (ex-message x)) 1)
                (do (-err! ctx "vs src! undo!: " (ex-message x)) 2)))))))))

;; ── the buffer: save, revert, eval, status ───────────────────────────────────────────────────────────────────────
;; A write reaches the file's buffer in the registry (vs.src-api THE BUFFER), not the file: `save` writes it, `revert`
;; discards it, `eval` evaluates a def of it (or all of it) before either, `status` lists the unsaved ones.

(defn -eval-text!
  "evaluates text with the evaluator, its output to :out; answers nil, or the error's text. at?: text is the buffer,
   then the form at point — only the form's error is the evaluation's; the buffer's forms that failed are a note"
  ([ctx text] (-eval-text! ctx text false))
  ([ctx text at?]
   (if (nil? (:eval ctx))
     "the evaluator is not in this program (vs src! runs the src-eval program for eval, and for save when VS_SRC_EVAL_ON_SAVE is set)"
     (let [r ((:eval-text (:eval ctx)) ctx text at?)
           n (or (:skipped r) 0)]
       (if (nil? (:error r))
         (do (if (pos? n)
               (-err! ctx "vs src! eval: " n (if (= n 1) " other form" " other forms")
                      " of the buffer did not evaluate (the first: "
                      (first (str/split (:skipped-error r) #"\n")) ")")
               nil)
             (if (nil? (:value r)) nil (-out! ctx (:value r)))
             nil)
         (:error r))))))

(defn -save-key!
  "saves entry k (force?: over a file changed on disk); then, when the context asks (VS_SRC_EVAL_ON_SAVE), evaluates the
   saved file. Answers the exit code"
  [reg ctx k force?]
  (let [e (api/entry reg k)
        rel (-rel ctx (:file e))]
    (try
      (let [r (api/save! reg k force?)]
        (if (:saved? r)
          (-err! ctx "vs src! save: wrote " rel " (v" (:version r) ")")
          (-err! ctx "vs src! save: " rel " has no unsaved edits"))
        (if (and (:saved? r) (:eval-on-save ctx))
          (let [err (-eval-text! ctx (api/entry-source reg k))]
            (if (nil? err)
              (do (-err! ctx "vs src! save: evaluated " rel) 0)
              (do (-err! ctx "vs src! save: eval failed: " err) 2)))
          0))
      (catch :default x
        (-err! ctx "vs src! save: " (ex-message x))
        2))))

(defn -cmd-save [reg ctx file force?]
  (if (nil? file)
    (do (-err! ctx "vs src! save: need a <file>") 1)
    (let [k (-load-for-write reg ctx file)]
      (if (number? k) k (-save-key! reg ctx k force?)))))

(defn -cmd-revert [reg ctx file]
  (if (nil? file)
    (do (-err! ctx "vs src! revert: need a <file>") 1)
    (let [k (-load-for-write reg ctx file)]
      (if (number? k)
        k
        (let [rel (-rel ctx (:file (api/entry reg k)))
              r (api/revert! reg k)]
          (if (:reverted? r)
            (-err! ctx "vs src! revert: " rel " is its file's bytes again (vs src! undo! restores the discarded edits)")
            (-err! ctx "vs src! revert: " rel " has no unsaved edits"))
          0)))))

(defn -cmd-eval-buffer
  "eval [<name> [path…]]: the whole buffer evaluated (a fresh process holds none of the file's defs), then the def (or
   the node at a path in it) in the buffer's namespace — its value printed, the buffer's forms that failed a note (the
   form at point needs only the ones it uses); with no name, the buffer as a file loads: its last value, or its error"
  [reg ctx file args]
  (let [k (if (nil? file) 1 (-load-for-write reg ctx file))]
    (cond
      (nil? file) (do (-err! ctx "vs src! eval: need a <file>") 1)
      (number? k) k
      :else
      (let [name (if (empty? args) nil (nth args 0))
            path (vec (map -seg (drop 1 args)))]
        (try
          (let [buffer (api/entry-source reg k)
                err (if (nil? name)
                      (-eval-text! ctx buffer)
                      (-eval-text! ctx (str buffer "\n" (api/read-raw-at reg k name path)) true))]
            (if (nil? err)
              0
              (do (-err! ctx "vs src! eval: " err) 2)))
          (catch :default x (-err! ctx "vs src! eval: " (ex-message x)) 2))))))

(defn -cmd-status
  "the files whose unsaved buffers the registry's cache holds (any process's), relative to the working directory"
  [reg ctx args]
  (doseq [rel (sort (map (fn [f] (-rel ctx f)) (api/dirty-files reg)))] (-out! ctx (str "M " rel)))
  0)

(defn -save-touched!
  "--save: saves every entry this command made dirty (an edit made at or after `t0`); answers the exit code"
  [reg ctx t0]
  (loop [ks (seq (api/dirty-keys reg)) rc 0]
    (if (nil? ks)
      rc
      (let [e (api/entry reg (first ks))]
        (recur (next ks) (if (>= (or (:at e) 0) t0) (max rc (-save-key! reg ctx (first ks) false)) rc))))))

(defn -unsaved-note!
  "after a write without --save: says which touched files hold unsaved edits"
  [reg ctx t0]
  (doseq [rel (sort (keep (fn [k] (let [e (api/entry reg k)] (if (>= (or (:at e) 0) t0) (-rel ctx (:file e)) nil)))
                          (api/dirty-keys reg)))]
    (-err! ctx "vs src!: " rel " has unsaved edits (vs src! " rel " save writes them)")))

;; ── dispatch ──────────────────────────────────────────────────────────────────────────────────────────────────────

(defn -parse-edit
  "src! <file> … after the file: {:verb :name :path :src :remove} or {:error}"
  [rest-args]
  (let [[before src] (-split-dashdash rest-args)
        remove? (-in? before "--remove")
        before (vec (remove (fn [a] (= a "--remove")) before))
        ;; src_cmd.js: a verb right after the file; this port: a verb after <name> [path…]
        lead (if (and (> (count before) 0) (-in? verbs (nth before 0))) (nth before 0) nil)
        before (if (nil? lead) before (vec (rest before)))
        vi (if (nil? lead) (loop [i 1] (if (< i (count before)) (if (-in? verbs (nth before i)) i (recur (inc i))) -1)) -1)
        verb (or lead (if (>= vi 0) (nth before vi) nil))
        before (if (>= vi 0) (vec (concat (take vi before) (drop (inc vi) before))) before)
        name (if (> (count before) 0) (nth before 0) nil)
        path (vec (map -seg (drop 1 before)))]
    (cond
      (nil? name) {:error "src! needs a <name>"}
      (or (= verb "dissoc") remove?) {:verb verb :name name :path path :src nil :remove true}
      (nil? src) {:error "src! needs `-- <source>` or `--remove`"}
      :else {:verb verb :name name :path path :src src :remove false})))

(defn -strip-json
  "args without their --json words (src_cmd.js's parseArgs took them out wherever they stood)"
  [args]
  (vec (remove (fn [a] (= a "--json")) args)))

(defn -write-1 [reg ctx args0]
  (let [sub0 (nth args0 0)
        args (if (-in? ["rename!" "insert!" "undo!"] sub0) args0 (-strip-json args0))
        sub (if (empty? args) "-" (nth args 0))
        force? (-in? args "--force")
        a1 (if (> (count args) 1) (nth args 1) nil)]
    (cond
      (= sub "save") (-cmd-save reg ctx a1 force?)
      (= sub "revert") (-cmd-revert reg ctx a1)
      (= sub "eval") (-cmd-eval-buffer reg ctx a1 (vec (drop 2 args)))
      (= a1 "save") (-cmd-save reg ctx sub force?)
      (= a1 "revert") (-cmd-revert reg ctx sub)
      (= a1 "eval") (-cmd-eval-buffer reg ctx sub (vec (drop 2 args)))
      (= sub "rename!") (-cmd-rename reg ctx (vec (rest args)))
      (= sub "insert!") (-cmd-insert reg ctx (vec (rest args)))
      (= sub "undo!") (-cmd-undo reg ctx (if (> (count args) 1) (nth args 1) nil))
      (= (.indexOf sub "-") 0) (do (-err! ctx "vs src!: missing <file>") (-help! ctx) 1)
      (and (> (count args) 1) (= (nth args 1) "undo!")) (-cmd-undo reg ctx sub)
      (and (> (count args) 1) (= (nth args 1) "insert!")) (-cmd-insert-lane reg ctx sub (vec (drop 2 args)))
      (and (= (count args) 4) (= (nth args 2) "rename!")) (-cmd-rename-lane reg ctx sub (nth args 1) (nth args 3))
      (and (> (count args) 1) (= (nth args 1) "--eval"))
      (-cmd-eval reg ctx sub (str/trim (str/join " " (drop 2 args))))
      :else
      (let [p (-parse-edit (vec (rest args)))]
        (if (:error p)
          (do (-err! ctx "vs src!: " (:error p)) (-help! ctx) 1)
          (-cmd-edit reg ctx sub p))))))

(defn -write
  "src! args: a write, an edit's --save (the touched files saved after it), or a buffer verb"
  [reg ctx args0]
  (let [dd (loop [i 0] (if (< i (count args0)) (if (= (nth args0 i) "--") i (recur (inc i))) (count args0)))
        head (vec (take dd args0))
        save? (-in? head "--save")
        args (vec (concat (remove (fn [a] (= a "--save")) head) (drop dd args0)))
        t0 (api/-now)
        buffer-verb? (or (-in? ["save" "revert" "eval"] (first args))
                         (and (> (count args) 1) (-in? ["save" "revert" "eval"] (nth args 1))))
        rc (-write-1 reg ctx args)]
    (cond
      buffer-verb? rc
      (not (= rc 0)) rc
      save? (-save-touched! reg ctx t0)
      :else (do (-unsaved-note! reg ctx t0) rc))))

(defn -read [reg ctx args]
  (let [sub (nth args 0)]
    (cond
      (= sub "find") (-cmd-find reg ctx (vec (rest args)))
      (= sub "refs") (-cmd-refs reg ctx (vec (rest args)))
      (= sub "callers") (-cmd-callers reg ctx (vec (rest args)))
      (= sub "overview") (-cmd-overview reg ctx (vec (rest args)))
      (= sub "history") (-cmd-history reg ctx (vec (rest args)))
      (= sub "status") (-cmd-status reg ctx (vec (rest args)))
      :else
      (let [json? (-in? args "--json")
            a (-strip-json args)
            file (if (empty? a) "-" (nth a 0))]
        (if (= (.indexOf file "-") 0)
          (do (-err! ctx "vs src: missing <file>") (-help! ctx) 1)
          (-cmd-read reg ctx file (if (> (count a) 1) (nth a 1) nil) (vec (map -seg (drop 2 a))) json?))))))

(defn index-batch!
  "the launcher's index batch: every file listed (one absolute path a line) in list-file loaded into the cache"
  [reg ctx list-file]
  (doseq [f (str/split (api/read-file list-file) #"\n")]
    (if (= f "")
      nil
      (try (api/load-file! reg f)
           (catch :default e (-err! ctx "vs src: cannot index " f ": " (ex-message e))))))
  0)

(defn run
  "the command line: argv is [\"src\" args…] or [\"src!\" args…] (or [\"--index-batch\" <list>]); answers the exit code"
  [argv ctx]
  (let [reg (api/make-registry {:cache (:cache ctx) :cwd (:cwd ctx) :budget (:budget ctx)})
        mode (first argv)
        args (vec (rest argv))]
    (try
      (cond
        (= mode "--index-batch") (index-batch! reg ctx (nth args 0))
        (or (empty? args) (-in? ["-h" "--help" "-?"] (nth args 0))) (-help! ctx)
        (= mode "src!") (-write reg ctx args)
        :else (-read reg ctx args))
      (catch :default e
        (let [d (ex-data e)]
          (cond
            (:vs.src/index-needed d)
            (do (api/write-file! (str (:work ctx) "/stale") (str (str/join "\n" (:vs.src/index-needed d)) "\n")) 100)
            (:vs.src/not-found d) (do (-err! ctx "vs src: file not found: " (:vs.src/not-found d)) 1)
            :else (do (-err! ctx (if (= mode "src!") "vs src!: " "vs src: ") (ex-message e)) 2)))))))
