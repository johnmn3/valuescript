;; src_cmd_test.vs — `vs src` / `vs src!`: the sixteen subcommands of the retired src_cmd.js through vs.src-cmd/run
;; (the program the launcher runs, minus the process), on a scratch copy of vs/test/src-editing.
;;
;; Expected values are the RETIRED implementation's own (dd4001732^, run as an oracle on 2026-10-06, Node v24.21.0):
;; its CLI for the single-file reads (stdout, stderr and exit code byte for byte), its library — src_api.js's
;; findInEntries / refsInEntries / callersInEntries / overviewOfEntries / writeAt / insertAt / renameInEntries,
;; booted as test/src_verbs_test.js booted them — for the cross-file verbs and the writes, because at that commit the
;; CLI's cross-file verbs threw before reading (the vs.cst surface read before init) and its writes never reached the
;; file (_getFs reached node:fs through `require`, absent in an ES module). Where the new tool differs on purpose the
;; test says so: `insert! … after` (the old one landed below the next form's comments), the persistent registry
;; (history, undo!). Paths are the scratch project's, relative to its root, as src_cmd.js printed them.
(ns src-cmd-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.src-api :as api]
            [vs.src-cmd :as cmd]
            [java.io.File :as jf]))

(defn fixture [rel]
  (try (slurp (str "vs/test/src-editing/" rel))
       (catch Exception e (slurp (str "test/src-editing/" rel)))))

(def app-src (fixture "app.vs"))
(def helpers-src (fixture "helpers.vs"))
(def weird-src (fixture "weird.vs"))

;; the scratch tree, under the run's preopened directory (the working directory); removed by every test that makes it
(def root "/.vs-src-test/cmd")
(def proj (str root "/proj"))

(defn rm-rf! [p]
  (let [st (api/stat p)]
    (cond (nil? st) nil
          (= 3 (:type st)) (do (doseq [n (or (api/list-dir p) [])] (rm-rf! (str p "/" n))) (jf/-hrmdir p))
          :else (api/delete-file! p))))

(defn fresh! []
  (rm-rf! root)
  (api/mkdirs! (str proj "/src/test"))
  (api/write-file! (str proj "/src/test/app.vs") app-src)
  (api/write-file! (str proj "/src/test/helpers.vs") helpers-src)
  (api/write-file! (str proj "/src/test/weird.vs") weird-src))

(defn vs
  "[exit stdout-lines stderr-lines] of `vs <argv…>` in the scratch project (registry: <root>/reg)"
  [& argv]
  (let [out (atom []) err (atom [])
        rc (cmd/run (vec argv) {:cwd proj :cache (str root "/reg")
                                :out (fn [s] (swap! out conj s)) :err (fn [s] (swap! err conj s))})]
    [rc @out @err]))

(defn file
  "the file at rel once its buffer is saved: a write reaches the file's buffer (vs.src-api THE BUFFER), `vs src! <rel>
   save` the file"
  [rel]
  (vs "src!" rel "save")
  (slurp (str proj "/" rel)))

(defn swap-text
  "s with the one occurrence of old replaced by new"
  [s old new]
  (let [i (str/index-of s old)] (str (subs s 0 i) new (subs s (+ i (count old))))))

;; the defs as the fixtures hold them
(def create-user-0
  "(defn create-user\n  \"Create a new user from a name and email.\"\n  [name email]\n  {:name name\n   :email email\n   :id (str (random-uuid))\n   :created-at (js/Date.now)})")
(def config-0
  "(def config\n  {:host \"localhost\"\n   :port 8080\n   :debug true\n   :tags #{:web :api}})")
(def with-conditions-0
  "(defn with-conditions\n  \"Function with :pre/:post.\"\n  [x y]\n  {:pre [(number? x) (number? y)]\n   :post [(number? %)]}\n  (+ x y))")
(def multi-arity-0
  "(defn multi-arity\n  \"Function with multiple arities.\"\n  ([] (multi-arity \"default\"))\n  ([x] (multi-arity x nil))\n  ([x y]\n   (println \"x:\" x \"y:\" y)\n   [x y]))")
(def data-0 "(def data ; inline comment\n  [1 2 ;; mid-vector comment\n   3 4])")

;; ── 1 · vs src <file> ─────────────────────────────────────────────────────────────────────────────────────────────

(deftest list-defs
  (fresh!)
  (is (= [0 ["config" "create-user" "validate-user" "process-users" "summarize" "secret-key" "multi-arity"
             "with-conditions" "data" "deeply-nested"] []]
         (vs "src" "src/test/app.vs")))
  (is (= [0 ["pattern" "newline-char" "space-char" "pipeline" "destructure-all" "*binding-var*" "hidden-thing"
             "inc-all" "doubled" "add-pair" "long-string" "my-set" "empty-things" "format-date" "create-error"] []]
         (vs "src" "src/test/weird.vs")))
  (is (= [0 ["format-user" "create-admin" "validate-and-create" "summarize-team"] []]
         (vs "src" "src/test/helpers.vs")))
  (testing "a missing file"
    (is (= [1 [] [(str "vs src: file not found: " proj "/nofile.vs")]] (vs "src" "nofile.vs"))))
  (testing "a file with no defs"
    (api/write-file! (str proj "/empty.vs") ";; nothing\n")
    (is (= [0 [] [(str "(no defs in " proj "/empty.vs)")]] (vs "src" "empty.vs"))))
  (testing "a JavaScript / TypeScript file: refused (the JS-era language adapters are not carried)"
    (api/write-file! (str proj "/src/x.js") "export function f() { return 1; }\n")
    (let [msg "vs src: src/x.js: a JavaScript/TypeScript file — vs src reads Clojure-family source (.vs .clj .cljc .cljs .edn)"]
      (is (= [1 [] [msg]] (vs "src" "src/x.js")))
      (is (= [1 [] [msg]] (vs "src!" "src/x.js" "f" "--" "(x)")))
      (is (= "export function f() { return 1; }\n" (file "src/x.js")))))
  (testing "--json: [{name, kind}…] (the oracle's bytes)"
    (is (= [0 ["[{\"name\":\"config\",\"kind\":\"def\"},{\"name\":\"create-user\",\"kind\":\"defn\"},{\"name\":\"validate-user\",\"kind\":\"defn\"},{\"name\":\"process-users\",\"kind\":\"defn\"},{\"name\":\"summarize\",\"kind\":\"defn\"},{\"name\":\"secret-key\",\"kind\":\"def\"},{\"name\":\"multi-arity\",\"kind\":\"defn\"},{\"name\":\"with-conditions\",\"kind\":\"defn\"},{\"name\":\"data\",\"kind\":\"def\"},{\"name\":\"deeply-nested\",\"kind\":\"defn\"}]"] []]
           (vs "src" "src/test/app.vs" "--json")))
    (is (= [0 ["[]"] []] (vs "src" "empty.vs" "--json"))))
  (rm-rf! root))

;; ── 2 · vs src <file> <name> [path…] ──────────────────────────────────────────────────────────────────────────────

(deftest read-def
  (fresh!)
  (is (= [0 [create-user-0] []] (vs "src" "src/test/app.vs" "create-user")))
  (is (= [0 ["[name email]"] []] (vs "src" "src/test/app.vs" "create-user" "3")))
  (is (= [0 ["\"localhost\""] []] (vs "src" "src/test/app.vs" "config" "2" ":host")))
  (is (= [0 ["[users]"] []] (vs "src" "src/test/app.vs" "summarize" "3")))
  (is (= [0 ["[{:keys [a b]\n    :as whole\n    {:keys [x y]} :nested\n    [first-item & rest-items] :items}]"] []]
         (vs "src" "src/test/weird.vs" "destructure-all" "2")))
  (is (= [0 ["(def ^:private secret-key \"sk_live_abc123\")"] []] (vs "src" "src/test/app.vs" "secret-key")))
  (testing "no such def: the available ones"
    (is (= [1 [] ["vs src: no def 'nope' in src/test/app.vs. Available: config, create-user, validate-user, process-users, summarize, secret-key, multi-arity, with-conditions, data, deeply-nested"]]
           (vs "src" "src/test/app.vs" "nope"))))
  (testing "--json: {name, source}, wherever the flag stands (the oracle's bytes)"
    (is (= [0 ["{\"name\":\"config\",\"source\":\"(def config\\n  {:host \\\"localhost\\\"\\n   :port 8080\\n   :debug true\\n   :tags #{:web :api}})\"}"] []]
           (vs "src" "--json" "src/test/app.vs" "config")))
    (is (= [0 ["{\"name\":\"config\",\"source\":\"\\\"localhost\\\"\"}"] []]
           (vs "src" "src/test/app.vs" "config" "2" ":host" "--json")))
    (is (= 1 (first (vs "src" "src/test/app.vs" "nope" "--json")))))
  (testing "a path out of range"
    (is (= [2 [] ["vs src: src: path [9] out of range — config has 3 children"]]
           (vs "src" "src/test/app.vs" "config" "9"))))
  (rm-rf! root))

;; ── 3 · vs src find ───────────────────────────────────────────────────────────────────────────────────────────────

(deftest find-names
  (fresh!)
  (is (= [0 ["src/test/app.vs:14:7 (in create-user)  create-user"
             "src/test/helpers.vs:13:15 (in create-admin)  app/create-user"
             "src/test/helpers.vs:19:15 (in validate-and-create)  app/create-user"] []]
         (vs "src" "find" "create-user" "src")))
  (is (= [0 ["src/test/app.vs:22:7 (in validate-user)  validate-user"
             "src/test/helpers.vs:16:7 (in validate-and-create)  validate-and-create"
             "src/test/helpers.vs:20:16 (in validate-and-create)  app/validate-user"] []]
         (vs "src" "find" "valid" "src")))
  (testing "keywords too, case-insensitively"
    (is (= [0 ["src/test/app.vs:18:4 (in create-user)  :email" "src/test/helpers.vs:8:27 (in format-user)  :email"] []]
           (vs "src" "find" ":EMAIL" "src"))))
  (is (= [0 [] ["(no matches)"]] (vs "src" "find" "nomatchzz" "src")))
  (is (= [1 [] ["vs src find: need a <pattern>"]] (vs "src" "find")))
  (testing "the file-first spelling: find <file> <pattern>"
    (is (= [0 ["src/test/app.vs:18:4 (in create-user)  :email"] []] (vs "src" "find" "src/test/app.vs" ":email"))))
  (rm-rf! root))

;; ── 4 · vs src! <file> <name> [path…] -- <src> ────────────────────────────────────────────────────────────────────

(deftest replace-def
  (fresh!)
  (is (= [0 [] ["vs src! replace: updated create-user at [3] in src/test/app.vs" "vs src!: src/test/app.vs has unsaved edits (vs src! src/test/app.vs save writes them)"]]
         (vs "src!" "src/test/app.vs" "create-user" "3" "--" "[name contact]")))
  (is (= (swap-text app-src create-user-0
                    "(defn create-user\n  \"Create a new user from a name and email.\"\n  [name contact]\n  {:name name :email email :id (str (random-uuid)) :created-at (js/Date.now)})")
         (file "src/test/app.vs")))
  (testing "a whole def, formatted (a --json among a write's words is dropped, as src_cmd.js's parseArgs dropped it)"
    (is (= [0 [] ["vs src! replace: updated data in src/test/app.vs" "vs src!: src/test/app.vs has unsaved edits (vs src! src/test/app.vs save writes them)"]]
           (vs "src!" "src/test/app.vs" "data" "--json" "--" "(def   data   [10 20 30])")))
    (is (= [0 ["(def data [10 20 30])"] []] (vs "src" "src/test/app.vs" "data")))
    (fresh!)
    (vs "src!" "src/test/app.vs" "create-user" "--" "(defn   create-user  [] nil)")
    (is (= (swap-text app-src create-user-0 "(defn create-user []\n  nil)") (file "src/test/app.vs"))))
  (testing "inside a threading form"
    (vs "src!" "src/test/weird.vs" "pipeline" "3" "--" "(->> data (map inc))")
    (is (= [0 ["(defn pipeline [data]\n  (->> data (map inc)))"] []] (vs "src" "src/test/weird.vs" "pipeline"))))
  (testing "errors"
    (is (= [2 [] ["vs src!: src!: def \"nope\" not found"]] (vs "src!" "src/test/app.vs" "nope" "--" "(def nope 1)")))
    (is (= [2 [] ["vs src!: src!: path [3 0 1] not found in summarize"]]
           (vs "src!" "src/test/app.vs" "summarize" "3" "0" "1" "--" "(count users)")))
    (is (= [2 [] ["vs src!: src! fragment must be a single form, got 2"]]
           (vs "src!" "src/test/app.vs" "config" "--" "(a) (b)")))
    (is (= 1 (first (vs "src!" "src/test/app.vs" "config")))))
  (rm-rf! root))

;; ── 5 · vs src! <file> <name> [path…] --remove ────────────────────────────────────────────────────────────────────

(deftest remove-def
  (fresh!)
  (is (= [0 [] ["vs src! remove: updated with-conditions at [3 1] in src/test/app.vs" "vs src!: src/test/app.vs has unsaved edits (vs src! src/test/app.vs save writes them)"]]
         (vs "src!" "src/test/app.vs" "with-conditions" "3" "1" "--remove")))
  (is (= (swap-text app-src with-conditions-0
                    "(defn with-conditions\n  \"Function with :pre/:post.\"\n  [x]\n  {:pre [(number? x) (number? y)] :post [(number? %)]}\n  (+ x y))")
         (file "src/test/app.vs")))
  (testing "a whole def: it and the blank lines after it"
    (fresh!)
    (is (= [0 [] ["vs src! remove: updated multi-arity in src/test/app.vs" "vs src!: src/test/app.vs has unsaved edits (vs src! src/test/app.vs save writes them)"]]
           (vs "src!" "src/test/app.vs" "multi-arity" "--remove")))
    (is (= (swap-text app-src (str multi-arity-0 "\n\n") "") (file "src/test/app.vs"))))
  (rm-rf! root))

;; ── 6 · vs src! <file> assoc-in <name> [path…] -- <src> ───────────────────────────────────────────────────────────

(deftest assoc-in-path
  (fresh!)
  (is (= [0 [] ["vs src! assoc-in: updated config at [2 :host] in src/test/app.vs" "vs src!: src/test/app.vs has unsaved edits (vs src! src/test/app.vs save writes them)"]]
         (vs "src!" "src/test/app.vs" "assoc-in" "config" "2" ":host" "--" "\"example.com\"")))
  (is (= (swap-text app-src config-0 "(def config {:host \"example.com\" :port 8080 :debug true :tags #{:web :api}})")
         (file "src/test/app.vs")))
  (testing "the file-first spelling: <file> <name> [path…] assoc-in -- <src>"
    (fresh!)
    (vs "src!" "src/test/app.vs" "create-user" "3" "1" "assoc-in" "--" "greeting")
    (is (= [0 ["[name greeting]"] []] (vs "src" "src/test/app.vs" "create-user" "3"))))
  (rm-rf! root))

;; ── 7 · vs src! <file> dissoc <name> [path…] ──────────────────────────────────────────────────────────────────────

(deftest dissoc-path
  (fresh!)
  (is (= [0 [] ["vs src! dissoc: updated config at [2 :debug] in src/test/app.vs" "vs src!: src/test/app.vs has unsaved edits (vs src! src/test/app.vs save writes them)"]]
         (vs "src!" "src/test/app.vs" "dissoc" "config" "2" ":debug")))
  (is (= (swap-text app-src config-0 "(def config {:host \"localhost\" :port 8080 :tags #{:web :api}})")
         (file "src/test/app.vs")))
  (testing "a whole def"
    (fresh!)
    (vs "src!" "src/test/app.vs" "dissoc" "multi-arity")
    (is (= (swap-text app-src (str multi-arity-0 "\n\n") "") (file "src/test/app.vs"))))
  (rm-rf! root))

;; ── 10 · vs src! rename! <ns/old> <new> [paths…] ──────────────────────────────────────────────────────────────────

(deftest rename-def
  (fresh!)
  (is (= [0 [] ["vs src! rename!: renamed 3 occurrences across 2 file(s)" "  src/test/app.vs" "  src/test/helpers.vs" "vs src!: src/test/app.vs has unsaved edits (vs src! src/test/app.vs save writes them)" "vs src!: src/test/helpers.vs has unsaved edits (vs src! src/test/helpers.vs save writes them)"]]
         (vs "src!" "rename!" "test.app/create-user" "make-user" "src")))
  (is (= (str/replace app-src "(defn create-user" "(defn make-user") (file "src/test/app.vs")))
  (is (= (str/replace helpers-src "(app/create-user name email)" "(app/make-user name email)")
         (file "src/test/helpers.vs")))
  (is (= weird-src (file "src/test/weird.vs")))
  (testing "the file-first spelling: <file> <old> rename! <new> (the working directory's files)"
    (fresh!)
    (is (= [0 [] ["vs src! rename!: renamed 2 occurrences across 2 file(s)" "  src/test/app.vs" "  src/test/helpers.vs" "vs src!: src/test/app.vs has unsaved edits (vs src! src/test/app.vs save writes them)" "vs src!: src/test/helpers.vs has unsaved edits (vs src! src/test/helpers.vs save writes them)"]]
           (vs "src!" "src/test/app.vs" "summarize" "rename!" "summarise")))
    (is (= (str/replace helpers-src "(app/summarize users)" "(app/summarise users)") (file "src/test/helpers.vs"))))
  (is (= [1 [] ["vs src! rename!: need <ns/old-name> <new-name> [files...]"]] (vs "src!" "rename!" "x")))
  (rm-rf! root))

;; ── 11 · vs src! insert! <ns/anchor> <position> -- <src> ──────────────────────────────────────────────────────────

(deftest insert-form
  (fresh!)
  (is (= [0 [] ["vs src! insert!: inserted before create-user in src/test/app.vs" "vs src!: src/test/app.vs has unsaved edits (vs src! src/test/app.vs save writes them)"]]
         (vs "src!" "insert!" "test.app/create-user" "before" "src" "--" "(def user-defaults {:active true})")))
  (is (= (swap-text app-src "(defn create-user" "(def user-defaults {:active true})\n\n(defn create-user")
         (file "src/test/app.vs")))
  (fresh!)
  (vs "src!" "insert!" "test.app/create-user" "body-end" "src" "--" "(println \"created!\")")
  (is (= (swap-text app-src create-user-0
                    "(defn create-user\n  \"Create a new user from a name and email.\"\n  [name email]\n  {:name name :email email :id (str (random-uuid)) :created-at (js/Date.now)}\n  (println \"created!\"))")
         (file "src/test/app.vs")))
  (fresh!)
  (vs "src!" "insert!" "test.app/create-user" "body-start" "src" "--" "(println \"start\")")
  (is (= (swap-text app-src create-user-0
                    "(defn create-user\n  \"Create a new user from a name and email.\"\n  [name email]\n  (println \"start\")\n  {:name name :email email :id (str (random-uuid)) :created-at (js/Date.now)})")
         (file "src/test/app.vs")))
  (testing "after: right after the anchor (the old one landed below the next form's comments — a deviation)"
    (fresh!)
    (vs "src!" "insert!" "test.app/config" "after" "src" "--" "(def config-v2 {:new true})")
    (is (= (swap-text app-src config-0 (str config-0 "\n\n(def config-v2 {:new true})")) (file "src/test/app.vs"))))
  (testing "the file-first spelling, and no anchor: the end of the file"
    (fresh!)
    (is (= [0 [] ["vs src! insert!: inserted at the end in src/test/app.vs" "vs src!: src/test/app.vs has unsaved edits (vs src! src/test/app.vs save writes them)"]]
           (vs "src!" "src/test/app.vs" "insert!" "--" "(def tail 1)")))
    (is (= (str app-src "\n(def tail 1)\n") (file "src/test/app.vs"))))
  (testing "errors"
    (is (= [2 [] ["vs src! insert!: src! insert!: anchor def \"nonexistent\" not found"]]
           (vs "src!" "insert!" "test.app/nonexistent" "after" "src" "--" "(def x 1)")))
    (is (= [2 [] ["vs src! insert!: src! insert!: unknown position \"middle\" (use before/after/body-start/body-end)"]]
           (vs "src!" "insert!" "test.app/config" "middle" "src" "--" "(def x 1)")))
    (is (= [1 [] ["vs src! insert!: need -- <new-source>"]] (vs "src!" "insert!" "test.app/config" "after")))
    (is (= [1 [] ["vs src! insert!: anchor must be \"ns/name\""]] (vs "src!" "insert!" "config" "after" "--" "(x)"))))
  (rm-rf! root))

;; ── 12 · vs src! undo! <file> — versions persist in the registry (src_cmd.js's were per-session) ─────────────────

(deftest undo-writes
  (fresh!)
  (is (= [1 [] ["vs src! undo!: no undo history for test.app"]] (vs "src!" "undo!" "src/test/app.vs")))
  (vs "src!" "src/test/app.vs" "data" "--" "(def data [10 20 30])")
  (vs "src!" "src/test/app.vs" "multi-arity" "--remove")
  (is (= [0 [] ["vs src! undo!: restored test.app to previous version in src/test/app.vs" "vs src!: src/test/app.vs has unsaved edits (vs src! src/test/app.vs save writes them)"]]
         (vs "src!" "undo!" "src/test/app.vs")))
  (is (= (swap-text app-src data-0 "(def data [10 20 30])") (file "src/test/app.vs")))
  (testing "a second undo! goes one further back; the file-first spelling"
    (is (= 0 (first (vs "src!" "src/test/app.vs" "undo!"))))
    (is (= app-src (file "src/test/app.vs"))))
  (is (= 1 (first (vs "src!" "undo!" "src/test/app.vs"))))
  (rm-rf! root))

;; ── 13 · vs src refs ──────────────────────────────────────────────────────────────────────────────────────────────

(deftest refs-of
  (fresh!)
  (is (= [0 ["src/test/app.vs:14:7 (in create-user)"
             "src/test/helpers.vs:13:15 (in create-admin) [qualified]"
             "src/test/helpers.vs:19:15 (in validate-and-create) [qualified]"] []]
         (vs "src" "refs" "test.app/create-user" "src")))
  (testing "a bare name: every symbol so named, never [qualified]"
    (is (= [0 ["src/test/app.vs:41:7 (in summarize)" "src/test/helpers.vs:26:18 (in summarize-team)"] []]
           (vs "src" "refs" "summarize" "src"))))
  (is (= [0 ["src/test/app.vs:41:7 (in summarize)" "src/test/helpers.vs:26:18 (in summarize-team) [qualified]"] []]
         (vs "src" "refs" "test.app/summarize" "src")))
  (testing "the file-first spelling: refs <file> <name>"
    (is (= [0 ["src/test/app.vs:41:7 (in summarize)" "src/test/helpers.vs:26:18 (in summarize-team) [qualified]"] []]
           (vs "src" "refs" "src/test/app.vs" "summarize"))))
  (is (= [0 [] ["(no references found)"]] (vs "src" "refs" "test.app/nothing" "src")))
  (is (= [1 [] ["vs src refs: need a <ns/name>"]] (vs "src" "refs")))
  (rm-rf! root))

;; ── 14 · vs src callers ───────────────────────────────────────────────────────────────────────────────────────────

(deftest callers-of
  (fresh!)
  (is (= [0 ["src/test/helpers.vs:13:14 (in create-admin)  (app/create-user name email)"
             "src/test/helpers.vs:19:14 (in validate-and-create)  (app/create-user name email)"] []]
         (vs "src" "callers" "test.app/create-user" "src")))
  (is (= [0 ["src/test/helpers.vs:26:17 (in summarize-team)  (app/summarize users)"] []]
         (vs "src" "callers" "test.app/summarize" "src")))
  (testing "a call inside #(…) is a call too (src_cmd.js missed it)"
    (api/write-file! (str proj "/src/test/anon.vs") "(ns test.anon (:require [test.app :as app]))\n(def f #(app/summarize %))\n")
    (is (= [0 ["src/test/anon.vs:2:8 (in f)  #(app/summarize %)"
               "src/test/helpers.vs:26:17 (in summarize-team)  (app/summarize users)"] []]
           (vs "src" "callers" "test.app/summarize" "src"))))
  (is (= [0 [] ["(no callers found)"]] (vs "src" "callers" "test.app/nothing" "src")))
  (rm-rf! root))

;; ── 15 · vs src overview ──────────────────────────────────────────────────────────────────────────────────────────

(deftest overview-of
  (fresh!)
  (is (= [0 [""
             "test.app (src/test/app.vs)"
             "  ns test.app  :1"
             "  def config  :6"
             "  defn create-user [2]  :14  \"Create a new user from a name and email.\""
             "  defn validate-user [1]  :22  \"Validate user data. Returns nil or error string.\""
             "  defn process-users [1]  :32  \"Process a batch of users through the pipeline.\""
             "  defn summarize [1]  :41  \"Produce a summary map from processed users.\""
             "  def secret-key  :54"
             "  defn multi-arity [0 1 2]  :56  \"Function with multiple arities.\""
             "  defn with-conditions [2]  :64  \"Function with :pre/:post.\""
             "  def data  :72"
             "  defn deeply-nested [1]  :80"
             ""
             "test.helpers (src/test/helpers.vs)"
             "  ns test.helpers  :1"
             "  defn format-user [1]  :5  \"Format a user for display.\""
             "  defn create-admin [2]  :10  \"Create an admin user using app/create-user.\""
             "  defn validate-and-create [2]  :16  \"Validate then create a user.\""
             "  defn summarize-team [1]  :23  \"Summarize a team of users.\""] []]
         (let [[rc out err] (vs "src" "overview" "src/test/app.vs" "src/test/helpers.vs")] [rc out err])))
  (is (= [0 ["" "test.weird (src/test/weird.vs)" "  ns test.weird  :1" "  def pattern  :4" "  def newline-char  :5"
             "  def space-char  :6" "  defn pipeline [1]  :9" "  defn destructure-all [1]  :20"
             "  def *binding-var*  :31" "  def hidden-thing  :32" "  def inc-all  :35" "  def doubled  :36"
             "  def add-pair  :37" "  def long-string  :40" "  def my-set  :46" "  def empty-things  :47"
             "  defn format-date [1]  :50" "  defn create-error [1]  :53"] []]
         (vs "src" "overview" "src/test/weird.vs")))
  (rm-rf! root))

;; ── 16 · vs src history ───────────────────────────────────────────────────────────────────────────────────────────

(defn -strip-time
  "a history row with its timestamp cut out: `  v<N>  <cause>  <preview>`"
  [row]
  (let [i (str/index-of row " ET  ")] (str (subs row 0 (str/index-of row "  " 3)) (subs row (+ i 3)))))

(deftest history-of
  (fresh!)
  (vs "src!" "src/test/app.vs" "data" "--" "(def data [10 20 30])")
  (vs "src!" "src/test/app.vs" "create-user" "3" "--" "[name contact]")
  (vs "src!" "src/test/app.vs" "data" "--" "(def data [1])")
  (testing "one def's versions, newest first: only where it changed"
    (let [[rc out err] (vs "src" "history" "src/test/app.vs" "data")]
      (is (= 0 rc))
      (is (= ["  v3  src! replace data  (def data [1])"
              "  v1  src! replace data  (def data [10 20 30])"
              "  v0  registered  (def data ; inline comment\\n  [1 2 ;; mid-vector comment\\n   3 4])"]
             (vec (map -strip-time out))))))
  (testing "a namespace's versions (src_cmd.js's history <ns>): every version, its source's first 120 characters"
    (let [[rc out err] (vs "src" "history" "test.app")]
      (is (= 0 rc))
      (is (= 4 (count out)))
      (is (str/starts-with? (-strip-time (first out)) "  v3  src! replace data  (ns test.app\\n"))))
  (testing "the time is US Eastern"
    (is (str/includes? (first (nth (vs "src" "history" "test.app") 1)) " ET  ")))
  (is (= [0 [] ["(no edit history for test.none)"]] (vs "src" "history" "test.none")))
  (is (= [1 [] ["vs src history: need a <ns> name"]] (vs "src" "history")))
  (rm-rf! root))

;; ── the registry is the cache ─────────────────────────────────────────────────────────────────────────────────────

(deftest index-batches
  (testing "a cross-file verb over more unindexed source than the budget asks the launcher to index it (exit 100)"
    (fresh!)
    (api/mkdirs! (str root "/work"))
    (let [out (atom []) err (atom [])
          rc (cmd/run ["src" "refs" "test.app/summarize" "src"]
                      {:cwd proj :cache (str root "/reg") :work (str root "/work") :budget 1000
                       :out (fn [s] (swap! out conj s)) :err (fn [s] (swap! err conj s))})]
      (is (= 100 rc))
      (is (= (str proj "/src/test/app.vs\n" proj "/src/test/helpers.vs\n" proj "/src/test/weird.vs\n")
             (slurp (str root "/work/stale")))))
    (testing "an index batch; then the verb reads the cache"
      (is (= 0 (cmd/run ["--index-batch" (str root "/work/stale")]
                        {:cwd proj :cache (str root "/reg") :out (fn [s] nil) :err (fn [s] nil)})))
      (let [out (atom [])
            rc (cmd/run ["src" "refs" "test.app/summarize" "src"]
                        {:cwd proj :cache (str root "/reg") :work (str root "/work") :budget 1000
                         :out (fn [s] (swap! out conj s)) :err (fn [s] nil)})]
        (is (= 0 rc))
        (is (= 2 (count @out))))))
  (rm-rf! root))

(deftest help-and-usage
  (let [[rc out err] (vs "src" "--help")]
    (is (= 0 rc))
    (is (str/includes? (first out) "vs src / vs src!")))
  (is (= 0 (first (vs "src!"))))
  (let [[rc out err] (vs "src!" "app.vs" "x")]
    (is (= 1 rc))
    (is (= "vs src!: src! needs `-- <source>` or `--remove`" (first err)))))

;; ── the buffer: a write reaches the file's buffer; save / revert / status / --save (vs.src-api THE BUFFER) ─────────

(defn raw [rel] (slurp (str proj "/" rel)))

(deftest buffer-save-revert
  (fresh!)
  (testing "a write reaches the buffer, not the file; reads see the buffer; status lists the file"
    (vs "src!" "src/test/app.vs" "data" "--" "(def data [10 20 30])")
    (is (= app-src (raw "src/test/app.vs")) "the file is untouched")
    (is (= [0 ["(def data [10 20 30])"] []] (vs "src" "src/test/app.vs" "data")))
    (is (= [0 ["M src/test/app.vs"] []] (vs "src" "status"))))
  (testing "a second write in another process edits the same buffer"
    (vs "src!" "src/test/app.vs" "config" "2" ":port" "--" "9090")
    (is (= app-src (raw "src/test/app.vs")))
    (is (= [0 ["(def data [10 20 30])"] []] (vs "src" "src/test/app.vs" "data"))))
  (testing "save writes the buffer; then nothing is unsaved"
    (is (= [0 [] ["vs src! save: wrote src/test/app.vs (v2)"]] (vs "src!" "src/test/app.vs" "save")))
    (is (= (swap-text (swap-text app-src data-0 "(def data [10 20 30])")
                      config-0 "(def config {:host \"localhost\" :port 9090 :debug true :tags #{:web :api}})")
           (raw "src/test/app.vs")))
    (is (= [0 [] []] (vs "src" "status")))
    (is (= [0 [] ["vs src! save: src/test/app.vs has no unsaved edits"]] (vs "src!" "save" "src/test/app.vs"))))
  (testing "revert discards the buffer; undo! brings the discarded edit back"
    (vs "src!" "src/test/app.vs" "data" "--" "(def data [])")
    (is (= [0 [] ["vs src! revert: src/test/app.vs is its file's bytes again (vs src! undo! restores the discarded edits)"]]
           (vs "src!" "src/test/app.vs" "revert")))
    (is (= [0 ["(def data [10 20 30])"] []] (vs "src" "src/test/app.vs" "data")))
    (is (= 0 (first (vs "src!" "undo!" "src/test/app.vs"))))
    (is (= [0 ["(def data [])"] []] (vs "src" "src/test/app.vs" "data")))
    (is (= [0 ["M src/test/app.vs"] []] (vs "src" "status"))))
  (testing "a file changed on disk under an unsaved buffer: save refuses, save --force overwrites"
    (api/write-file! (str proj "/src/test/app.vs") "(ns test.app)\n\n(def data :external)\n")
    (is (= [0 ["(def data [])"] []] (vs "src" "src/test/app.vs" "data")) "the buffer is still the truth")
    (let [[rc out err] (vs "src!" "src/test/app.vs" "save")]
      (is (= 2 rc))
      (is (str/includes? (first err) "changed on disk since it was read")))
    (is (= "(ns test.app)\n\n(def data :external)\n" (raw "src/test/app.vs")))
    (is (= 0 (first (vs "src!" "src/test/app.vs" "save" "--force"))))
    (is (str/includes? (raw "src/test/app.vs") "(def data [])")))
  (testing "--save: a write and its save in one command"
    (is (= [0 [] ["vs src! replace: updated data in src/test/app.vs" "vs src! save: wrote src/test/app.vs (v6)"]]
           (vs "src!" "src/test/app.vs" "data" "--save" "--" "(def data #{1})")))
    (is (str/includes? (raw "src/test/app.vs") "(def data #{1})"))
    (is (= [0 [] []] (vs "src" "status"))))
  (testing "a source holding --save after -- is source, not the flag"
    (vs "src!" "src/test/app.vs" "data" "--" "(def data '--save)")
    (is (= [0 ["(def data '--save)"] []] (vs "src" "src/test/app.vs" "data")))
    (is (= [0 ["M src/test/app.vs"] []] (vs "src" "status"))))
  (testing "eval needs the evaluator (the src-eval program)"
    (is (= 2 (first (vs "src!" "src/test/app.vs" "eval" "data")))))
  (rm-rf! root))
