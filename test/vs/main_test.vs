;; vs-test-timeout: 600 — measured 2026-11-23: the file composes vs.main.build and vs.main.run now (groups 3-4); its compile walled the 180 s bound at load 13 (9:43 PM EST), and the front, the same libraries, compiled in 133-185 s at load 6-11
;; the front is compiled on VS's own core, and so is its test (2026-12-25: on the default core this file's compile took THE
;; SESSION and passed the 600 s bound; on VS's own it is THE WINDOWED COMPILE, as the front's)
;; vs-test-core: vs
(ns main-test
  "vs.main (src/vs/main.vs) is the `vs` command's front and vs.main.compose / .read / .fs its program composition,
   ported from scripts/vs-wasm-leg (BUILD-CUTOVER §5a groups 1 and 2). Every expected value here is the bash's own
   answer: the help texts are read out of scripts/vs-wasm-leg itself and compared byte for byte; the usage errors are
   the bash's words and exit codes; the composition answers on the fixtures under test/vs/main/fixtures/ are what the
   bash functions answered on them (sourced from scripts/vs-wasm-leg, VS_SOURCE_DIR the fixtures' directory,
   2026-11-23), and the reader answers on literal texts are scripts/cljs-ns's and the leg's awk's on the same bytes.
   The run preopens the tree at `/` (vs test runs from it), so the tree's root is \"\" and its paths are rooted."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.main :as main]
            [vs.main.build :as b]
            [vs.main.clj :as clj]
            [vs.main.compose :as c]
            [vs.main.fs :as fs]
            [vs.main.help :as help]
            [vs.main.java :as j]
            [vs.main.plan :as plan]
            [vs.main.read :as rd]
            [vs.main.run :as run]
            [vs.main.seslink :as seslink]
            [vs.main.test :as t]
            [vs.toolchain.serving :as serving]))

(def ctx (main/context "" "/" {}))

(def no-deps
  "A folder without a deps.edn. In a folder with one (the tree's own, at /) a call of the Clojure CLI's is a run over that
   project's class path, whatever its other words."
  (main/context "" "/test/vs/main/fixtures" {}))

(def on-vs-core
  "VS's own core, as scripts/vs-wasm-leg composes: on the default core a program's own file is on it too (2026-12-24), so
   its chain begins with cohost.core's."
  (main/context "" "/" {"VS_CORE" "vs"}))

(def fx "/test/vs/main/fixtures/app/core.vs")

(def fixtures "/test/vs/main/fixtures")

(defn- heredoc
  "The text of the shell function `fname`'s `cat <<'EOF'` in scripts/vs-wasm-leg."
  [fname]
  (let [src (fs/read-text "/scripts/vs-wasm-leg")
        start (str "\n" fname "() {\n  cat <<'EOF'\n")
        i (str/index-of src start)
        j (str/index-of src "\nEOF\n" i)]
    (str (subs src (+ i (count start)) j) "\n")))

(defn- err [m] (select-keys m [:exit :err]))

;; ── vs run ───────────────────────────────────────────────────────────────────────────────────────────────────────────

(deftest a-run-puts-the-program-itself-on-the-default-core
  ;; MEASURED before (2026-12-24): the run's harvest read the file's own bytes, so the program's definitions called VS's
  ;; own fns while its libraries called cohost's
  (is (str/includes? (run/program-text ctx fx) "#_:vs/default-core (:require [cohost.core :refer ["))
  (is (= (fs/read-text fx) (run/program-text (main/context "" "/" {"VS_CORE" "vs"}) fx))))

(deftest a-reported-program-carries-what-writes-its-error
  ;; the program a clojure.main run runs, and no other source of that run
  (let [c2 (assoc ctx :report-of fx)]
    (is (str/includes? (run/program-text c2 fx) "[vs.cohost.report]"))
    (is (not (str/includes? (run/program-text ctx fx) "vs.cohost.report")))
    (is (not (str/includes? (run/program-text (assoc ctx :report-of "/other.vs") fx) "vs.cohost.report")))
    (is (not= (c/core-surface-key ctx) (c/core-surface-key c2)))))

;; the compose reads the marker with other keys beside it (the number mode's switch, :vs/user-values): read as an exact
;; text, a file with a second key was a user namespace and got cohost's core
(deftest a-language-namespace-is-told-by-its-ns-form
  (doseq [s ["(ns a.b {:vs/lang true})\n" "(ns a.b \"doc\" {:vs/lang true}\n  (:require [c.d :as d]))\n"
             "(ns a.b {:vs/lang true :vs/user-values true})\n" "(ns a.b {:vs/user-values true :vs/lang true})\n"
             "(ns a.b\n  {:vs/user-values true,\n   :vs/lang true})\n"]]
    (is (true? (c/lang-ns-src? s)) s))
  (doseq [s ["(ns a.b)\n" "(ns a.b (:require [c.d :as d]))\n(def m {:vs/lang true})\n" ";; {:vs/lang true}\n(ns a.b)\n"
             "(ns a.b ; {:vs/lang true :vs/user-values true}\n  (:require [c.d :as d]))\n" "(ns a.b \"not {:vs/lang true} here\")\n"
             "(ns a.b {:vs/lang false})\n" "(ns a.b {:vs/user-values true})\n" "(ns a.b {:my.vs/lang true :vs/lang-x true})\n" "(def x 1)\n"]]
    (is (false? (c/lang-ns-src? s)) s)))

;; a carried namespace's value defs and multi-arity copies are compiled in the program under the line the compose writes:
;; without the switch there they kept the old numbers and characters
(deftest a-carried-namespace-keeps-its-number-mode
  (let [root (str fixtures "/carry")
        text (c/carried-data (assoc ctx :vsroot root :carried #{"num.both" "num.plain"} :memo nil) (str root "/use.vs"))
        body (str "\n(def half-of 2)\n")
        i (str/index-of text "(ns num.plain")
        both (subs text 0 i)
        plain (subs text i)]
    (is (str/starts-with? both (str "(ns num.both {:vs/lang true :vs/user-values true})" body)))
    (is (str/starts-with? plain (str "(ns num.plain {:vs/lang true})" body)))
    (doseq [t [both plain]]
      (is (str/includes? t "([] (/ 1 half-of))"))
      (is (str/includes? t "[(/ a b) (count \"héllo\")]")))))

;; the windowed compile's X row counts a failed form from 1 over the prelude's forms, then the program's; 0 names none
(deftest an-x-row-names-its-form
  (let [texts ["(ns pre)\n(def a 1) ; (def no 0)\n" "(println 1)\n(println zzz)\n"]
        row (fn [k] (b/row-form (str "X 2 " k " 945 Unable to resolve symbol: zzz in this context") texts))]
    (is (= "(println zzz)" (str/trim (row 4))))
    (is (= "(ns pre)" (str/trim (row 1))))
    (is (nil? (row 0)))
    (is (nil? (row 5)))
    (is (nil? (b/row-form "X 1 4 945 Unmatched delimiter: )" texts)))
    (is (= "(println 1)" (str/trim (b/row-form "X 3 1 9 no" [nil "(println 1)"]))))))

;; ── the front ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- help-blocks
  "{the block's first two words: its lines} of a usage text — a block is a line starting `  vs ` and the lines under it"
  [text]
  (loop [ls (str/split-lines text) k nil acc {}]
    (if (empty? ls)
      acc
      (let [l (first ls)]
        (if (str/starts-with? l "  vs ")
          (let [k2 (str/join " " (take 2 (str/split (str/trim l) #" ")))]
            (recur (rest ls) k2 (assoc acc k2 [l])))
          (recur (rest ls) k (if k (update acc k conj l) acc)))))))

(deftest help-and-version
  ;; one help source (R1 G1): vs.main.help holds every help text the front prints. The leg's `usage` heredoc
  ;; (scripts/vs-wasm-leg, frozen) is the other copy; it differs from the front's in exactly these blocks, each named:
  ;;   vs eval, vs -e — every run multi-threaded, a thread a core, no worker count (2026-11-27; operator
  ;;     2026-11-30: "--workers doesn't make sense … We might allow a max thread limit"): --max-threads N on the front
  ;;   vs compile — --aot and --print-sources named (R1 G20: both parsed, neither in the help)
  ;;   vs -V — the last block carries the help's closing lines, which name the exit codes' page (R1 G15)
  ;;   vs build, vs inspect — the front's only (G20: `vs build` is the front's verb; inspect was answered, unlisted)
  ;;   vs [clj-opt…] — the Clojure CLI's calls answered (K6 goal 3, 2026-12-24), in place of the leg's `vs -M`, which refused
  ;;     -Sdeps, -Spath, -X, -T and -m by name
  ;;   vs bench — the front's only (THE PERF TABLE, 2026-12-08)
  ;;   vs prove, vs recheck — the front's only (type-system unit 6: VsM's theorems and their Lean re-check)
  ;; and no mesh verb in either (operator 2026-11-27, 2026-11-30 "fix it"). Every other block is byte for byte the leg's.
  (let [usage main/usage-text
        leg (help-blocks (heredoc "usage"))
        front (help-blocks usage)
        changed #{"vs eval" "vs -e" "vs compile" "vs -V"}
        front-only #{"vs bench" "vs build" "vs inspect" "vs prove" "vs recheck" "vs [clj-opt…]"}]
    (is (str/starts-with? usage "usage:\n"))
    (is (not (contains? leg "vs mesh")))
    (is (not (contains? front "vs mesh")))
    (is (= changed (set (filter (fn [k] (not= (get leg k) (get front k))) (remove #{"vs -M"} (keys leg))))))
    (is (= front-only (set (remove (set (keys leg)) (keys front)))))
    (is (= #{"vs -M"} (set (remove (set (keys front)) (keys leg)))))
    (doseq [k (remove (conj changed "vs -M") (keys leg))] (is (= [k (get leg k)] [k (get front k)])))
    (is (str/includes? (str/join "\n" (get front "vs compile")) "[--aot]"))
    (is (str/includes? (str/join "\n" (get front "vs compile")) "[--print-sources]"))
    (is (str/includes? (str/join "\n" (get front "vs run")) "--max-threads N"))
    (is (not (str/includes? usage "--workers")))
    (is (str/includes? usage "docs/build.md, 'Exit codes'"))
    (is (= {:exit 0 :out usage} (main/plan ctx ["--help"])))
    (is (= {:exit 0 :out usage} (main/plan ctx ["-h"])))
    (is (= {:exit 0 :out usage} (main/plan ctx ["-?"])))
    (is (= {:exit 0 :out usage} (main/plan ctx ["-q" "--help"])))
    (is (= {:exit 0 :out (str (str/join "\n" help/clojure-main-lines) "\n")} (main/plan no-deps ["-M" "--help"]))))
  (is (= {:exit 0 :out (heredoc "test_usage")} (main/plan ctx ["test" "--help"])))
  (is (= {:exit 0 :out "vs 0.0.1\n"} (main/plan ctx ["-V"])))
  (is (= {:exit 0 :out "vs 0.0.1\n"} (main/plan ctx ["--version"]))))

(deftest help-without-a-compile
  (testing "R1 G5: `vs build --help` and `vs src --help` answer from vs.main.help, as plans with no work (:do absent)"
    (let [b (main/plan ctx ["build" "--help"])]
      (is (= 0 (:exit b)))
      (is (nil? (:do b)))
      (is (str/starts-with? (:out b) "  vs build [--plan]"))
      (is (str/includes? (:out b) "usage: vs-build plan")))
    (is (= (main/plan ctx ["build" "--help"]) (main/plan ctx ["build" "-h"])))
    (is (= :build (:do (main/plan ctx ["build" "--plan"]))))
    (doseq [argv [["src"] ["src" "--help"] ["src" "-h"] ["src!" "--help"] ["src!"]]]
      (let [p (main/plan ctx argv)]
        (is (= [argv 0 nil] [argv (:exit p) (:do p)]))
        (is (str/starts-with? (:out p) "vs src / vs src!"))))
    (is (= :src (:do (main/plan ctx ["src" "a.vs"]))))))

(deftest verbs-and-options
  (is (= {:exit 2 :err "vs: unknown verb 'bogus' (see `vs --help`)"} (main/plan ctx ["bogus"])))
  (is (= {:exit 2 :err "vs: unknown option '--bogus' (see `vs --help`)"} (main/plan ctx ["--bogus"])))
  (is (= {:exit 2 :err "vs: run: no program file (`vs run <file.vs>`)"} (main/plan ctx ["run"])))
  (is (= {:exit 2 :err "vs: unknown option '-x' (see `vs --help`)"} (main/plan ctx ["run" "-x" fx])))
  (is (= {:exit 2 :err "vs: no such program file: nope.vs"} (main/plan ctx ["run" "nope.vs"])))
  (is (= {:exit 2 :err "vs: no such program file: nope.txt — `vs eval` takes a .vs file"} (main/plan ctx ["eval" "nope.txt"])))
  (is (= {:exit 2 :err "vs: `vs count` takes one program file and no program arguments"} (main/plan ctx ["count" fx "a"])))
  (is (= {:exit 2 :err "vs: -e needs a form (`vs -e '(+ 1 2)'`)"} (main/plan ctx ["-e"])))
  (is (= {:exit 2 :err "vs: -e takes one form and no program arguments (program arguments follow `--`)"}
         (main/plan ctx ["-e" "(+ 1 2)" "x"])))
  (is (= {:exit 2 :err "vs: compile: no program file (`vs compile <file.vs> [-o <out.wasm>]`)"} (main/plan ctx ["compile"])))
  (is (= {:exit 2 :err "vs: compile: -o needs a path"} (main/plan ctx ["compile" fx "-o"])))
  (is (= {:exit 2 :err "vs: unknown option '--bogus' (see `vs --help`)"} (main/plan ctx ["compile" "--bogus" fx])))
  (is (= {:exit 2 :err (str "vs: compile: the output " fx " is the source " fx)} (main/plan ctx ["compile" fx "-o" fx])))
  (is (= {:exit 2 :err "vs: test: --jobs takes a positive number, not '0'"} (main/plan ctx ["test" "--jobs" "0"])))
  (is (= {:exit 2 :err "vs: test: -j needs a number (`vs test --jobs N`)"} (main/plan ctx ["test" "-j"])))
  (is (= {:exit 2 :err "vs: test: unknown option '--frob' (`vs test [-v] [--jobs N] [--rebank] [--list] [pattern…]`; --help)"}
         (main/plan ctx ["test" "--frob"])))
  (is (= {:exit 2 :err "vs: test: --rebank banks the whole suite — no pattern"} (main/plan ctx ["test" "--rebank" "x"])))
  (is (= {:exit 2 :err "vs: detranspile: one module (`vs detranspile <module.wasm> [-o <out>] [--map | --mappings | --dsl]`)"}
         (main/plan ctx ["detranspile"])))
  (is (= {:exit 2 :err "vs: dwarf: --comp-dir needs a directory"} (main/plan ctx ["dwarf" "x.wasm" "--comp-dir"])))
  (is (= {:exit 2 :err "vs: no such module: nope.wasm"} (main/plan ctx ["dwarf" "nope.wasm"])))
  (is (= {:exit 2 :err "vs: edit: no file (`vs edit [--browser | --dom] <file>`)"} (main/plan ctx ["edit"])))
  (is (= {:exit 2 :err "vs: edit: /test is a directory — `vs edit` edits one file"} (main/plan ctx ["edit" "/test"])))
  (is (= {:exit 2 :err "vs: edit: --port takes a number, not 'x'"} (main/plan ctx ["edit" "--port" "x" "f"])))
  (is (= {:exit 2 :err "vs: `vs inspect` takes no file (`vs inspect [--port <n>] [--no-open]`)"} (main/plan ctx ["inspect" "f"]))))

(deftest program-arguments
  (testing "every token after the file is the program's but -q, --quiet and `--`, which split_file_args drops there
            (the bash's code; its header's PROGRAM ARGUMENTS says verbatim — the code is what runs)"
    (let [p (main/plan ctx ["run" fx "a" "--" "--" "b" "-x"])]
      (is (= [:run "run" fx ["a" "b" "-x"]] [(:do p) (:verb p) (:file p) (:args p)])))
    (let [p (main/plan ctx [fx "-q" "--" "x" "--quiet"])]
      (is (= ["run" fx ["x"]] [(:verb p) (:file p) (:args p)])))
    (let [p (main/plan ctx ["-q" "eval" "-q" "--" fx "a"])]
      (is (= ["eval" fx ["a"]] [(:verb p) (:file p) (:args p)])))
    (let [p (main/plan ctx ["-e" "(+ 1 2)" "-q" "--" "a" "--" "b"])]
      (is (= ["(+ 1 2)" ["a" "--" "b"]] [(:form p) (:args p)])))
    (let [p (main/plan ctx ["eval" "--max-threads" "3" fx "a"])]
      (is (= [:eval "3" ["a"]] [(:do p) (:max-threads p) (:args p)])))
    (let [p (main/plan no-deps ["-M" fx "a" "--" "b"])]
      (is (= [:clj fx ["a" "--" "b"]] [(:do p) (:file p) (:args p)])))
    (let [p (main/plan no-deps ["--" fx "a"])]
      (is (= [fx ["a"]] [(:file p) (:args p)])))))

(deftest the-run-threads
  (testing "every program run of `vs` is multi-threaded: no mesh verb — a clear refusal naming `vs run` — and the help
            names no one-thread run (operator 2026-11-27: \"There's just no such thing as a 'mesh' verb in clojure
            world\"; 2026-11-30: \"fix it\")"
    (is (= {:exit 2 :err "vs: there is no `vs mesh`: every `vs run` is multi-threaded, a thread a core — run it with `vs run <file.vs>` (see `vs --help`)"}
           (err (main/plan ctx ["mesh" fx]))))
    (is (= 2 (:exit (main/plan ctx ["mesh"]))))
    (is (not (str/includes? main/usage-text "vs mesh")))
    ;; the frozen leg (scripts/vs-wasm-leg, edited for this one change, 2026-11-30 "fix it"): its verb refuses the same,
    ;; always (the run cache whose miss once reached it, VS_MESH_RUN_CACHE_SKIP=1, was deleted 2026-12-08)
    (let [leg (fs/read-text "/scripts/vs-wasm-leg")]
      (is (str/includes? leg "    mesh)           die \"there is no \\`vs mesh\\`: every \\`vs run\\` is multi-threaded, a thread a core — run it with \\`vs run <file.vs>\\` (see \\`vs --help\\`)\" 2 ;;\n"))
      (is (not (str/includes? leg "VS_MESH_RUN_CACHE")))
      (is (not (str/includes? leg "--cache-entry \"$md\"")))
      (is (not (str/includes? (heredoc "usage") "vs mesh"))))
    (is (not (str/includes? main/usage-text "on one thread"))))
  (testing "no worker count (operator 2026-11-30: \"--workers doesn't make sense … We might allow a max thread limit,
            which is different\"): the default takes no flag; --max-threads N before the file caps the threads"
    (let [p (main/plan ctx ["run" fx "a"])]
      (is (= [:run nil ["a"]] [(:do p) (:max-threads p) (:args p)])))
    (let [p (main/plan ctx ["run" "--max-threads" "4" fx "a"])]
      (is (= [:run "4" ["a"]] [(:do p) (:max-threads p) (:args p)])))
    (is (= "2" (:max-threads (main/plan ctx ["eval" "--max-threads" "2" fx]))))
    (is (= ["--max-threads" "2"] (:args (main/plan ctx ["run" fx "--max-threads" "2"]))))
    (is (= {:exit 2 :err "vs: run: --max-threads needs a count"} (err (main/plan ctx ["run" "--max-threads"]))))
    (is (= {:exit 2 :err "vs: run: --max-threads is a count >= 1, not '0'"} (err (main/plan ctx ["run" "--max-threads" "0" fx]))))
    (is (= {:exit 2 :err "vs: run: --max-threads is a count >= 1, not 'x'"} (err (main/plan ctx ["run" "--max-threads" "x" fx]))))
    (is (= {:exit 2 :err "vs: VS_MAX_THREADS is a count >= 1, not '1a'"}
           (err (main/plan (main/context "" "/" {"VS_MAX_THREADS" "1a"}) [fx]))))
    (is (= :run (:do (main/plan (main/context "" "/" {"VS_MAX_THREADS" "3"}) ["run" fx]))))
    (is (= {:exit 2 :err "vs: unknown option '--max-threads' (see `vs --help`)"} (err (main/plan ctx ["count" "--max-threads" "2" fx])))))
  (testing "the leg route (scripts/vs-wasm-leg, a fresh clone's default; John 2026-11-30 1:15 PM ET: --workers out of the
            leg too): `vs run --max-threads N` is the cap, `--workers` / `--workers=` / VS_WORKERS refuse with the front's words,
            and the leg's `vs run` help block is the front's"
    (let [leg (fs/read-text "/scripts/vs-wasm-leg")
          gone "is gone: a run takes a thread a core; cap the threads with --max-threads N (or VS_MAX_THREADS=N)"]
      (is (str/includes? leg "      --max-threads) [ \"$mode\" = run ] || unknown_option \"$a\"; wnext=1 ;;"))
      (is (str/includes? leg "      --workers|--workers=*) [ \"$mode\" = run ] || unknown_option \"$a\""))
      (is (str/includes? leg (str "die \"run: --workers " gone "\" 2 ;;")))
      (is (str/includes? leg (str "[ -z \"${VS_WORKERS:-}\" ] || die \"VS_WORKERS " gone "\" 2")))
      (is (str/includes? leg "  w=\"$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)\"\n  [ -z \"$m\" ] || [ \"$w\" -le \"$m\" ] || w=\"$m\"\n"))
      (is (not (str/includes? (heredoc "usage") "--workers")))
      (is (= (get (help-blocks (heredoc "usage")) "vs run") (get (help-blocks main/usage-text) "vs run")))))
  (testing "the old --workers and VS_WORKERS refuse, naming the new form"
    (let [gone "is gone: a run takes a thread a core; cap the threads with --max-threads N (or VS_MAX_THREADS=N)"]
      (is (= {:exit 2 :err (str "vs: run: --workers " gone)} (err (main/plan ctx ["run" "--workers" "4" fx]))))
      (is (= {:exit 2 :err (str "vs: eval: --workers " gone)} (err (main/plan ctx ["eval" "--workers=4" fx]))))
      (is (= {:exit 2 :err (str "vs: VS_WORKERS " gone)} (err (main/plan (main/context "" "/" {"VS_WORKERS" "3"}) ["run" fx]))))
      (is (= {:exit 2 :err (str "vs: VS_WORKERS " gone)} (err (main/plan (main/context "" "/" {"VS_WORKERS" "3"}) [fx])))))
    (is (= {:exit 2 :err "vs: unknown option '--workers' (see `vs --help`)"} (err (main/plan ctx ["count" "--workers" "2" fx]))))))

(deftest the-test-runner
  (testing "test_mode's argv planned as the runner's work: options, patterns, the job count as given"
    (let [p (main/plan ctx ["test" "-v" "--jobs" "2" "cli_test" "main_test"])]
      (is (= [:test {:verbose true :jobs "2"} ["cli_test" "main_test"] "/test" "2"]
             [(:do p) (:options p) (:patterns p) (:dir p) (:jobs p)])))
    (is (= "1" (:jobs (main/plan ctx ["test"])))))
  (testing "symbolize: a frame named by the names file's row, `function[N]` followed by `::<name>` (the bash's awk's
            answer on the same bytes)"
    (is (= "  0: 0x1 - vs.core/inc\nfunction[9]::user/f and function[3]\n<wasm function 4>\nfunction[9]:: kept"
           (t/symbolize-names "  0: 0x1 - <wasm function 7>\nfunction[9] and function[3]\n<wasm function 4>\nfunction[9]:: kept"
                              "7\tvs.core/inc\n9\tuser/f\n"))))
  (testing "the receipt's clock: `TZ=America/New_York date '+%Y-%m-%d %I:%M %p ET'` (EST and EDT, the DST edges)"
    (is (= "2026-11-24 12:25 AM ET" (t/et-stamp 1795497900000)))
    (is (= "2026-07-04 01:05 PM ET" (t/et-stamp 1783184700000)))
    (is (= "2026-03-08 01:59 AM ET" (t/et-stamp 1772953140000)))
    (is (= "2026-03-08 03:00 AM ET" (t/et-stamp 1772953200000)))
    (is (= "2026-11-01 01:59 AM ET" (t/et-stamp 1793512740000)))
    (is (= "2026-11-01 01:00 AM ET" (t/et-stamp 1793512800000)))))

(deftest the-macro-route
  (testing "macro_live: a (defmacro the read keeps — the bash's awk answers (2026-11-23, its rc 0 read as true) on
            the same texts, under the clj dialect and the vs one (VS_HOST_ROOTS)"
    (doseq [[text clj vs] [["(defmacro m [] 1)\n" true true]
                           [";; (defmacro x [])\n(def y 1)\n" false false]
                           ["(def s \"(defmacro x [])\")\n" false false]
                           ["#?(:clj (defmacro m [] 1))\n" true false]
                           ["#?(:vs (defmacro m [] 1))\n" true true]
                           ["#?(:cljs (defmacro m [] 1) :default (defmacro n [] 2))\n" true true]
                           ["#_(defmacro m [] 1)\n" true true]
                           ["#?(:clj\n (defmacro m [] 1))\n" true false]
                           ["#?(:cljs (defmacro m [] 1))\n" false false]
                           ["#?(:clj (do (defmacro m [] 1)))\n" true false]
                           ["#?(:cljs #_(x) (defmacro m [] 1) :clj 2)\n" false false]
                           ["(defmacro\n m [] 1)\n" true true]
                           ["(defmacrox m [] 1)\n" false false]
                           ["#?@(:clj [(defmacro m [] 1)])\n" true false]
                           ["#?(:cljs ^:x (defmacro m [] 1))\n" false false]]]
      (is (= clj (b/macro-live? text "clj")) (pr-str text))
      (is (= vs (b/macro-live? text "vs")) (pr-str text))))
  (testing "THE SESSION's dump renumbered (scripts/vs-session-renumber's walk): a tag-5 base, then each tag-1 record's
            module m<base+k>.wasm moved to its program position m<k>.wasm; a second run or an unknown tag refused"
    (let [bytes (fn [xs] (apply str (map char xs)))]
      ;; base 10; record 0: form 0, kind 0, name "a", one leaf (0, "x"), module 7 B; record 1: no name, no leaf, 100 B; end
      (is (= {:moves [[0 10 7] [1 11 100]] :base 10}
             (b/session-moves (bytes [5 10 1 0 0 1 97 1 0 1 120 7 1 0 0 0 0 100 0]))))
      (is (= {:moves [] :base 0} (b/session-moves "")))
      (is (= {:err "multi-run stream — out of scope"} (b/session-moves (bytes [5 3 0 5 3]))))
      (is (= {:err "unknown tag 9"} (b/session-moves (bytes [5 3 9])))))))

(deftest the-session-image-link
  (testing "the native link's preflight: bytes.vs is bake.vs's byte layer (byform-link's cmp over the two sed ranges)"
    (is (seslink/bytes-layer-equal? ""))
    (is (= ["boot" "slab-io" "vars" "program-runtime" "closures" "mesh"] seslink/ports)))
  (testing "THE SERVING TABLE's pieces (serving-table.py fn_type and file_sigs): a module's first function type, and
            a source's defn heads classified by the head only — `-` plain, `r` one arglist with a bare &, `m` multi"
    (let [bytes (fn [xs] (apply str (map char xs)))]
      ;; \0asm v1 · type section: one (i32 i32) -> (i32) · function section: one function of type 0
      (is (= [2 1] (serving/fn-type (bytes [0 97 115 109 1 0 0 0 1 7 1 96 2 127 127 1 127 3 2 1 0]))))
      (is (nil? (serving/fn-type (bytes [0 97 115 109 1 0 0 0 1 4 1 96 0 0]))))
      (is (nil? (serving/fn-type "not a module"))))
    (is (= {"a" "-" "b" "r" "c" "m" "d" "-" "e" "r" "f" "-"}
           (serving/file-sigs (str "(defn a [x] x)\n(defn b \"doc\" {:k 1} [x & r] r)\n(defn- c ([x] x) ([x y] y))\n"
                                   "(def d 1)\n(defn e ([x & ys] ys))\n(defn f [x&y] \"[a & b]\")\n"))))))

(deftest the-wait
  (testing "no verb in vs.main waits on §5a anymore; test pattern parsing holds"
    (is (= ["cli_test"] (:patterns (main/plan ctx ["test" "-v" "cli_test"]))))))

(deftest the-work
  (testing "the verbs groups 3 and 4 port are planned as work (vs.main.run/execute), not waited on"
    (doseq [[argv w] [[[] :repl] [["run" fx] :run] [["count" fx] :count] [["eval" fx] :eval] [[fx "a"] :run]
                      [["edit" fx] :edit] [["inspect" "--port" "8000"] :inspect]
                      [["compile" fx "--aot"] :compile] [["compile" fx "--print-sources"] :print-sources]
                      [["-e" "1"] :eval-form] [["src" "f.vs"] :src] [["dwarf" fx] :dwarf] [["detranspile" fx] :detranspile]
                      [["-M" fx] :clj] [["-M" "-e" "1"] :clj] [["-M" "-"] :clj]
                      [["test" "-v" "--jobs" "2" "cli_test"] :test]
                      [["--test-one" fx "/tmp/r" "/test" "60" "1"] :test-one]
                      [["--compile-windowed" fx] :compile-windowed] [["--compile-core" fx] :compile-windowed]]]
      (let [p (main/plan no-deps argv)]
        (is (= w (:do p)) (pr-str argv))
        (is (nil? (:exit p)) (pr-str argv)))))
  (is (= {:aot true :out "/tmp/o.wasm"} (:options (main/plan ctx ["compile" fx "--aot" "-o" "/tmp/o.wasm"]))))
  (is (= "src-eval" (:program (main/plan ctx ["src!" "f.vs" "x" "--eval"]))))
  (is (= "src" (:program (main/plan ctx ["src!" "f.vs" "x" "--" "--eval"]))))
  (is (= [[:eval "(+ 1 2)"] [:file fx]] (:inits (main/plan no-deps ["-M" "-e" "(+ 1 2)" "-i" fx fx]))))
  (testing "`vs compile <file> --print-sources`: what the bash's compose_argv composes for the file (2026-11-23, its
            pre.map's pieces, then the file; VS_SOURCE_DIR the file's directory, as compile sets it)"
    (is (= "/src/vs/cljs.vs\n/src/vs/cljs/string.vs\n/src/vs/cljs/seq.vs\n/test/vs/main/fixtures/app/web.cljs\n"
           (b/print-sources ctx "/test/vs/main/fixtures/app/web.cljs")))
    (is (= (str fx "\n") (b/print-sources on-vs-core fx)))))

(deftest the-library-stream
  (testing "the library part's bytes: the bash's pre.lib for web.cljs (2026-11-24 2:50 AM ET: pre.lib 54846, pre.vs
            54865 — the program's tail is its dialect line)"
    (let [web "/test/vs/main/fixtures/app/web.cljs"
          comp (b/compose (assoc-in ctx [:env "VS_SOURCE_DIR"] "/test/vs/main/fixtures/app") web false)]
      (is (= (- (.-length (:pre-text comp)) (.-length "#vs/dialect \"cljs\"\n")) (:lib-bytes comp)))
      (is (nil? (:lib-bytes (b/compose on-vs-core fx false))))))
  (testing "lib_stream_bytes: at most the prelude's size, nil under VS_LIB_STREAM_MIN (default 65536)"
    (let [leg "/scripts/vs-wasm-leg" n (fs/size leg)]
      (is (= 70000 (b/lib-stream-bytes ctx {:pre leg :lib-bytes 70000})))
      (is (= n (b/lib-stream-bytes ctx {:pre leg :lib-bytes (+ n 5)})))
      (is (nil? (b/lib-stream-bytes ctx {:pre leg :lib-bytes 65535})))
      (is (= 100 (b/lib-stream-bytes (main/context "" "/" {"VS_LIB_STREAM_MIN" "100"}) {:pre leg :lib-bytes 100})))
      (is (nil? (b/lib-stream-bytes (main/context "" "/" {"VS_LIB_STREAM_MIN" "x"}) {:pre leg :lib-bytes 100})))
      (is (nil? (b/lib-stream-bytes ctx {:pre nil :lib-bytes 70000})))))
  (testing "a stream stands whole only with its runs, forms, shapes and last run"
    (is (not (b/lib-stream-ready? "/test/vs/main/fixtures")))))

(deftest the-clj-grammar
  ;; the Clojure CLI's calls (John, 2026-12-24: "vs must answer the same calls clojure and cohost answer"): the script's
  ;; own option loop (vs.main.clj), its class path (vs.main.deps), its -M / -X / -T / -m / scripts. MEASURED before: each
  ;; of these was refused by name (parity rows P8–P34)
  (testing "a call over a class path is a run: the options are the script's"
    (let [o (fn [& argv] (let [p (main/plan ctx (vec argv))] (when (= :clojure (:do p)) (:o p))))]
      (is (:path (o "-Spath")))
      (is (= ["{}" true] ((juxt :sdeps :tree) (o "-Sdeps" "{}" "-Stree"))))
      (is (= [:exec ":run" ["a/b" ":k" "1"]] ((juxt :mode :aliases :args) (o "-X:run" "a/b" ":k" "1"))))
      (is (= [:tool "new" ["app"]] ((juxt :mode :tool-name :args) (o "-Tnew" "app"))))
      (is (= [:main ":dev" ["-r"]] ((juxt :mode :aliases :args) (o "-M:dev" "-r"))))
      (is (= [:repl ":dev:x"] ((juxt :mode :repl-aliases) (o "-A:dev" "-A:x"))))
      (is (= [:main ["-m" "foo.core" "1"]] ((juxt :mode :args) (o "-M" "-m" "foo.core" "1"))))
      (is (:prep (o "-P" "-M:dev")))))
  (testing "the script's own refusals"
    (is (= {:exit 1 :err "Invalid option: -Sbogus"} (main/plan ctx ["-Sbogus"])))
    (is (= {:exit 1 :err "-A requires an alias"} (main/plan ctx ["-A"]))))
  (testing "a JVM option is read, and nothing off a JVM" (is (= :repl (:do (main/plan no-deps ["-J-Xmx1g"])))))
  ;; clojure 1.12.1.1550 prints the same for each of these with and without a deps.edn (run 2026-12-26, no network)
  (testing "in a folder with a deps.edn the same words are a run over its class path, planned there as without one
            (the warning of a bare -e is that run's own: vs.main.run/class-path-run)"
    (doseq [argv [["-J-Xmx1g"] ["-M" fx "a" "--" "b"] ["--" fx "a"] ["-M" fx] ["-M" "-e" "1"] ["-M" "-"]
                  ["-M" "-e" "(+ 1 2)" "-i" fx fx] ["-M" "x.clj"] ["-M" "--nope"] ["-M" "-i" "nope.vs" fx]
                  ["-e" "1" "-e" "2"] ["-M" "-i" fx] ["-M" "-e" "1" "-i" fx "-r" "a"] ["-M" "--help"]]]
      (let [p (main/plan ctx argv)]
        (is (= :clojure (:do p)) (pr-str argv))
        (is (= (dissoc (main/plan no-deps argv) :warn) ((:plan p) ctx (clj/main-args (:o p) nil))) (pr-str argv)))))
  (testing "every spelling of the script's reaches it (MEASURED before, 2026-12-25: `-Tnew`, `-Ttools`, `-Mfoo`, `-R:a`, `-version`
            as the first word: \"unknown option\", exit 2)"
    (is (= ["new" "tools" "foo"] (map (fn [w] (let [o (:o (main/plan ctx [w "x"]))] (or (:tool-name o) (:aliases o)))) ["-Tnew" "-Ttools" "-Mfoo"])))
    (is (= {:exit 1 :err "-R is no longer supported, use -A with repl, -M for main, -X for exec, -T for tool"} (main/plan ctx ["-R:a"])))
    (is (= {:exit 0 :err "Clojure CLI version 1.12.1.1550"} (main/plan ctx ["-version"]))))
  (testing "what clojure.main throws before a program runs is an error it reports, exit 1"
    (let [thrown (fn [& argv] (select-keys (main/plan no-deps (vec argv)) [:do :class :message]))
          file (fn [f] {:do :thrown :class 'java.io.FileNotFoundException :message (str f " (No such file or directory)")})]
      (is (= (file "x.clj") (thrown "-M" "x.clj")))
      (is (= (file "--nope") (thrown "-M" "--nope")))
      (is (= (file "nope.vs") (thrown "-M" "-i" "nope.vs" fx)))))
  (testing "`-e` with more of clojure.main's line after it"
    (is (= [[:eval "1"] [:eval "2"]] (:inits (main/plan no-deps ["-e" "1" "-e" "2"]))))
    (is (= :eval-form (:do (main/plan ctx ["-e" "1" "-q"])))))
  (testing "-i with no main-opt runs the file and ends, as clojure.main does"
    (is (= [:clj "-M -i" [[:file fx]]] ((juxt :do :verb :inits) (main/plan no-deps ["-M" "-i" fx])))))
  (testing "a script by name; cohost's target in front; another target's program"
    (is (= [:clj "-M"] ((juxt :do :verb) (main/plan no-deps ["-M" fx]))))
    (is (= (main/plan no-deps ["-M" fx "a"]) (main/plan no-deps [":vs" "-M" fx "a"])))
    (is (= {:do :target :verb ":jvm" :prog "clojure" :args ["-Spath"]} (main/plan ctx [":jvm" "-Spath"])))
    (is (= {:do :target :verb ":jolt" :prog "cohost" :args [":jolt" "-e" "1"]} (main/plan ctx [":jolt" "-e" "1"]))))
  (testing "-i, -e and arguments with -r go to the session"
    (is (= [:repl [[:eval "1"] [:file fx]] ["a"]] ((juxt :do :inits :args) (main/plan no-deps ["-M" "-e" "1" "-i" fx "-r" "a"])))))
  (testing "-Sdescribe: the script's keys in the script's order, then the vs runtime's facts; the config folder is the script's"
    (let [d (:out (main/plan (main/context "/w" "/w" {"HOME" "/h"}) ["-Srepro" "-A:x" "-Sdescribe"]))]
      (is (str/starts-with? d (str "{:version \"1.12.1.1550\"\n :config-files []\n :config-user \"\"\n :config-project \"deps.edn\"\n"
                                   " :install-dir \"/w\"\n :config-dir \"/h/.clojure\"\n :cache-dir \"/h/.clojure/.cpcache\"\n"
                                   " :force false\n :repro true\n :main-aliases \"\"\n :repl-aliases \":x\"\n :artifact ")))
      (is (str/ends-with? d " :sister :unloaded\n :repl \"/w/src/repl/vs-repl\"}\n"))))
  ;; R1 G19, against the script on the same two folders (2026-12-25): its config files are its install folder's root
  ;; deps.edn, then the user's, then "deps.edn"; vs's root deps are built in (vs.main.deps), so it lists the last two, and
  ;; run in the vs folder itself the project's once
  (testing "-Sdescribe over a real project and a real user deps.edn, the vs folder another one and the working one"
    (let [proj "/test/vs/main/fixtures-deps/app" conf "/test/vs/main/fixtures-deps/lib-b" user (str conf "/deps.edn")]
      (doseq [vsroot ["/w" proj]]
        (let [d (:out (main/plan (main/context vsroot proj {"HOME" "/h" "CLJ_CONFIG" conf}) ["-Sdescribe"]))]
          (is (str/includes? d (str "\n :config-files [\"" user "\" \"deps.edn\"]\n :config-user \"" user "\"\n :config-project \"deps.edn\"\n"
                                    " :install-dir \"" vsroot "\"\n :config-dir \"" conf "\"\n :cache-dir \".cpcache\"\n"))
              vsroot))))))

;; ── composition: the bash's answers on the fixtures ──────────────────────────────────────────────────────────────────

;; on VS's own core, as the bash composes; the default core's chain is a case of its own below
(def cctx (-> (c/context "" "/" {"VS_SOURCE_DIR" fixtures "VS_CORE" "vs"})
              (c/with-table (fs/read-text "/src/vs/kernel/wasm/valuescript.symtab"))))

(defn- app [& names] (mapv (fn [n] (str fixtures "/app/" n)) names))

(deftest requires-and-chain
  (is (= ["app.util" "clojure.string" "app.jvm" "app.pre.one" "app.pre.two" "app.dual" "app.legacy" "app.extra"]
         (c/requires-of cctx fx)))
  (is (= (app "base.vs" "util.clj" "jvm.cljc" "pre/one.vs" "pre/two.vs" "dual.clj" "legacy.cljc" "extra.vs")
         (c/lib-chain cctx fx)))
  (let [cljs (c/with-env cctx "VS_CLJS_ROOTS" fixtures)]
    (is (= ["app.util" "clojure.string" "app.web" "app.pre.one" "app.pre.two" "app.dual" "app.legacy" "app.extra"]
           (c/requires-of cljs fx)))
    (is (= (app "base.vs" "util.clj" "web.cljs" "pre/one.vs" "pre/two.vs" "dual.cljs" "legacy.cljc" "extra.vs")
           (c/lib-chain cljs fx))))
  ;; the bash's answers on the same files with the default core's clause written into each .vs, .clj and .cljc ns form
  ;; (the read point's rule, docs/cohost-in-vs/PLAN.md K6; read 2026-12-26)
  (testing "on the default core: each file on it requires cohost.core at its ns form's end, and the chain begins with cohost.core's"
    (let [dflt (c/with-env cctx "VS_CORE" "")
          cljs (c/with-env dflt "VS_CLJS_ROOTS" fixtures)
          core ["/vendor/cohost/src/cohost/scan.cljc" "/vendor/cohost/src/cohost/adapter.cljc"
                "/vendor/cohost/src/cohost/hosts/vs_core_fns.vs" "/src/vs/interop.vs"
                "/vendor/cohost/src/cohost/hosts/vs.vs" "/vendor/cohost/src/cohost/memory.cljc"
                "/vendor/cohost/src/cohost/thread.cljc" "/vendor/cohost/src/cohost/atom.cljc"
                "/vendor/cohost/src/cohost/io.cljc" "/vendor/cohost/src/cohost/http.cljc"
                "/vendor/cohost/src/cohost/sql.cljc" "/vendor/cohost/src/cohost/unicode_ranges.cljc"
                "/vendor/cohost/src/cohost/hosts/auto.vs" "/vendor/cohost/src/cohost/shim.cljc"
                "/vendor/cohost-core/src/cohost/core.vs"]]
      (is (= ["app.util" "clojure.string" "app.jvm" "app.pre.one" "app.pre.two" "app.dual" "app.legacy" "cohost.core"
              "app.extra"]
             (c/requires-of dflt fx)))
      (is (= (into core (app "base.vs" "util.clj" "jvm.cljc" "pre/one.vs" "pre/two.vs" "dual.clj" "legacy.cljc" "extra.vs"))
             (c/lib-chain dflt fx)))
      (is (= ["app.util" "clojure.string" "app.web" "app.pre.one" "app.pre.two" "app.dual" "app.legacy" "cohost.core"
              "app.extra"]
             (c/requires-of cljs fx)))
      (is (= (into core (app "base.vs" "util.clj" "web.cljs" "pre/one.vs" "pre/two.vs" "dual.cljs" "legacy.cljc" "extra.vs"))
             (c/lib-chain cljs fx)))))
  (is (= ["/test/vs/main/fixtures" "/src"] (take 2 (c/lib-roots cctx))))
  (is (= "/test/vs/main/fixtures/app/dual.clj" (c/lib-path cctx "app.dual" "clj" fx)))
  (is (= "/test/vs/main/fixtures/app/dual.cljs" (c/lib-path cctx "app.dual" "cljs" fx)))
  (testing "THE INTERNAL EVE: eve.* resolves only for a requirer inside VS's own trees"
    (is (nil? (c/lib-path cctx "eve.map" "clj" "/tmp/user.vs")))
    (is (= "/vendor/eve/src/eve/map.cljc" (c/lib-path cctx "eve.map" "clj" fx))))
  (is (= ["--dir" "/test/vs/main/fixtures::/vs1-src" "--dir" "/::/vs1-cwd"] (c/foreign-dirs cctx)))
  (testing "prelude_of: the word after `test`, in a preopen after the first"
    (is (= "/test/vs/main/fixtures/app/core.vs"
           (c/prelude-of cctx ["wasmtime" "run" "--dir" "/x::/" "--dir" "/test/vs/main/fixtures/app::/vs1" "v.wasm"
                               "compile" "test" "core.vs" "f.vs"])))
    (is (nil? (c/prelude-of cctx ["a" "--dir" "/test/vs/main/fixtures/app::/" "--dir" "/nope::/b" "test" "core.vs"])))
    (is (nil? (c/prelude-of cctx ["a" "--dir" "x::/" "test"]))))
  (is (contains? (set (c/symtab-namespaces (:table cctx))) "clojure.string")))

(deftest git-aliases-defaults-and-java
  (testing "the 721 corpus files name no git dependency, js/ alias or default module; the fixture names each"
    (let [deps (str fixtures "/app/deps.clj")]
      (is (= [["lib.one" "https://example.com/r.git" "abc123"]
              ["lib.two" "../two" "v1"]
              ["io.github.someone.thing" "https://github.com/someone/thing" ""]]
             (c/git-deps cctx deps)))
      ;; the bash's alias_libs and default_libs on this fixture, read again 2026-12-25: js/fetch is vs.http's and the
      ;; default modules are vs.atom and vs.region (f2f8c71fd9d and 14aec19fca7, 2026-11-26; they were vs.fetch, vs.eve-disk
      ;; and vs.mmap)
      (is (= ["/src/vs/cljs/json.vs" "/src/vs/cap.vs" "/src/vs/host/err.vs" "/src/vs/host/lower.vs" "/src/vs/host/frame.vs"
              "/src/vs/host/wasi.vs" "/src/vs/host/roots.vs" "/src/vs/host.vs" "/src/vs/base/http.vs" "/src/vs/base/thread.vs"
              "/vendor/eve/adapters/core/vs/src/eve/host.vs" "/vendor/eve/src/eve/fast_proto.cljc"
              "/vendor/eve/src/eve/deftype_proto/data.cljc" "/vendor/eve/adapters/process/vs/src/eve/process.vs"
              "/vendor/eve/src/eve/deftype_proto/serialize.cljc" "/vendor/eve/adapters/http/vs/src/eve/http.vs" "/src/vs/http.vs"]
             (c/alias-libs cctx deps)))
      (is (= ["/src/vs/base/thread.vs" "/vendor/eve/adapters/core/vs/src/eve/host.vs"
              "/vendor/eve/adapters/encoding/vs/src/eve/encoding.vs"]
             (take 3 (c/default-libs cctx deps))))
      (is (= ["/src/vs/base/atom.vs" "/src/vs/atom.vs"] (take-last 2 (c/default-libs cctx deps))))
      (is (= 108 (count (c/default-libs cctx deps))))
      (is (= ["N" "R vs.atom" "M getName" (str "F java" ".io.File") "S Long parseLong"]
             (j/java-scan (fs/read-text deps))))
      (is (= ["/src/vs/interop.vs" "/src/java/io/IOException.vs" "/src/java/io/File.vs" "/src/java/lang/Character.vs"
              "/src/java/lang/Number.vs" "/src/java/lang/Double.vs" "/src/java/lang/Long.vs" "/src/clojure/lang/Symbol.vs"
              "/src/clojure/lang/Keyword.vs" "/src/java/lang/Object.vs" "/src/java/lang/Class.vs"
              "/src/java/net/URISyntaxException.vs" "/src/java/nio/file/InvalidPathException.vs"
              "/src/java/nio/file/Path.vs" "NS"]
             (j/java-libs cctx deps)))))
  (is (= ["/src/vs/cljs.vs" "/src/vs/cljs/string.vs" "/src/vs/cljs/seq.vs"]
         (j/cljs-libs cctx [(str fixtures "/app/web.cljs")])))
  (is (= [] (j/cljs-libs cctx [fx]))))

;; MEASURED before (2026-12-26, the installed front): `vs compile p.vs --print-sources` on the default core, then with
;; VS_CORE=vs on the unchanged file, composed vs.interop in front of a program of two lines that names no Java
(deftest a-scan-kept-on-disk-is-of-the-text-it-read
  ;; what is kept is the scan of the file's own text, one for both cores; what the default core's clause adds is no part of it
  (let [root "/.scan-scratch"
        kept (str root "/vs/scan-v2/java-scan-v2/%test%vs%main%fixtures%app%core.vs")
        at (fn [core] (j/scan-lines (main/context "" "/" {"XDG_CACHE_HOME" root "VS_CORE" core}) fx))
        ;; a scan with no word in it is told from one read off the disk by a line put into the kept file
        mark (fn [] (fs/write-file kept (str (fs/read-text kept) "\nK marked")))
        want (fn [core own] (if (= core "") (conj own "K surface") own))]
    (doseq [[a b] [["" "vs"] ["vs" ""]]]
      (fs/rm-rf root)
      (is (= (want a ["N"]) (at a)) (pr-str a))
      (mark)
      (is (= (want a ["N" "K marked"]) (at a)) "the file unchanged: read from the disk, not scanned again")
      (is (= (want b ["N" "K marked"]) (at b)) (pr-str a "then" b)))
    (fs/rm-rf root))
  (testing "without a home nothing is kept"
    (let [none (main/context "" "/" {"VS_CORE" "vs"})]
      (is (nil? (c/scan-home none)))
      (is (= ["N"] (j/scan-lines none fx)))
      (is (= ["N"] (c/disk-lines none "t-v1" fx (fn [] ["N"]))))
      (is (not (fs/directory? "/.cache/vs/scan-v2"))))))

(deftest the-reporter-is-loaded-before-the-programs-libraries
  ;; what an error in a library's own top-level form is reported by: y requires z, z requires x, and x's last form throws
  (let [dir "/test/vs/main/fixtures/report/"
        names (fn [file]
                (let [c1 (assoc (main/context "" "/" {"VS_SOURCE_DIR" "/test/vs/main/fixtures"}) :report-of (str dir file))]
                  (filterv #{"report.vs" "x.clj" "z.clj"} (map fs/basename (c/lib-chain c1 (str dir file))))))]
    (is (= ["report.vs" "x.clj" "z.clj"] (names "y.clj")))
    (is (= ["report.vs" "x.clj"] (names "z.clj")))))

(deftest a-files-requires-are-kept-for-the-text-it-was-read-as
  ;; x is a library of the reported program z, then the reported program itself
  (let [root "/.scan-scratch" dir "/test/vs/main/fixtures/report/"
        at (fn [program file]
             (c/requires-of (assoc (main/context "" "/" {"VS_SOURCE_DIR" "/test/vs/main/fixtures" "XDG_CACHE_HOME" root "VS_FRONT" "/src/vs/main/front.wasm"})
                                   :report-of (str dir program))
                            (str dir file)))]
    (fs/rm-rf root)
    (is (= ["cohost.core"] (at "z.clj" "x.clj")))
    (is (= ["vs.cohost.report" "cohost.core"] (at "x.clj" "x.clj")))
    (is (= ["cohost.core"] (at "z.clj" "x.clj")))
    (fs/rm-rf root)))

(deftest a-record-is-kept-while-its-names-mean-the-same
  (let [rd "/.scan-scratch" rec (str rd "/records")
        unit (fn [l n & forms] {:logical l :ns n :forms (vec forms)})
        g "(defn g [x] (f x))"
        a (unit "a.vs" "a" "(ns a (:require [liba :refer [f]]))" g)
        put! (fn [n] (fs/mkdirs (str rec "/" n "/g")) (fs/write-file (str rec "/" n "/g/record") "r"))
        held? (fn [n] (fs/file? (str rec "/" n "/g/record")))
        check (fn [c us] (run/meaning-check! c rd rec us (run/meanings c us)))
        ;; the units compiled again when `from` was kept and `to` is run
        moved (fn [c1 from c2 to] (fs/rm-rf rd) (fs/mkdirs rd) (check c1 from) (check c2 to))]
    (is (= [] (moved ctx [a] ctx [a])))
    (is (= [] (moved ctx [a] ctx [(update a :forms conj "(defn h [] 1)" "(println (h))")])) "another definition")
    (is (= [] (moved ctx [a] (assoc ctx :report-of "/a.vs") [(assoc-in a [:forms 0] "(ns a (:require [liba :refer [f]] [vs.cohost.report]))")]))
        "`vs run` and `vs -M`")
    (is (= ["a.vs"] (moved ctx [a] ctx [(assoc-in a [:forms 0] "(ns a (:require [libb :refer [f]]))")])) "another :require")
    (is (= ["a.vs"] (moved ctx [a] on-vs-core [a])) "another core")
    (is (= ["a.vs"] (moved ctx [(assoc-in a [:forms 0] "(ns a)
")] ctx [(assoc a :forms ["(ns a)
" "(require '[libb :refer [f]])" g])])) "a top-level require")
    ;; the names of a namespace count for a text that takes all of one it may mean, and for no other. MEASURED before (2026-12-31):
    ;; [hiccup.util] required besides, and selmer's files, which take all of selmer.util, were compiled again
    (let [more (unit "u.vs" "hiccup.util" "(ns hiccup.util)" "(defn esc [x] x)")
          with (fn [nsf] (let [b (unit "b.vs" "b" nsf "(defn g [x] (dec x))")] (filterv (fn [l] (= l "b.vs")) (moved ctx [b] ctx [b more]))))]
      (is (= [] (with "(ns b (:require [selmer.util :refer :all]))")))
      (is (= [] (with "(ns b \"hiccup.util's reader (usermanager's)\" (:require [hiccup.util :as u]))")) "`(use` is a word")
      (is (= ["b.vs"] (with "(ns b (:require [hiccup.util :refer :all]))")))
      (is (= ["b.vs"] (with "(ns b (:use hiccup.util))")))
      (is (= ["b.vs"] (with "(ns b (:require (hiccup [util :refer :all])))")) "by a prefix list"))
    (let [all (unit "b.vs" "b" "(ns b (:require [c :refer :all]))" "(defn g [x] (dec x))")
          c1 (unit "c.vs" "c" "(ns c)" "(defn other [] 1)")]
      (is (= ["b.vs"] (moved ctx [c1 all] ctx [(update c1 :forms conj "(defn dec [x] x)") all])) "a name more in a namespace taken whole")
      (is (= [] (moved ctx [c1 all] ctx [(assoc-in c1 [:forms 1] "(defn other [] 2)") all]))))
    ;; the records of the file that moved are gone, the others stand; a tree with no marks was made by an older front
    (moved ctx [a] ctx [a]) (put! "a") (put! "b")
    (check ctx [a (unit "b.vs" "b" "(ns b)" g)])
    (is (= [true false] [(held? "a") (held? "b")]))
    (put! "b")
    (is (= [] (check ctx [a])) "a file that is not in this launch keeps its mark")
    (is (= [] (check ctx [a (unit "b.vs" "b" "(ns b)" g)])))
    (is (= [true true] [(held? "a") (held? "b")]))
    ;; set aside, not gone: a launch whose compile never finished leaves them, and the text they were made of takes them back
    (let [b1 (unit "b.vs" "b" "(ns b)" g) b2 (unit "b.vs" "b" "(ns b (:require [libb :as l]))" g)
          empties (fn [] (fs/read-text (str rd "/empty")))]
      (fs/write-file (str rd "/empty") "d1 a.vs\nd2 b.vs\n")
      (is (= ["b.vs"] (check ctx [a b2])))
      (is (= [true false "d1 a.vs\n"] [(held? "a") (held? "b") (empties)]))
      (is (= [] (check ctx [a b1])) "the first text again: its records again")
      (is (= [true true "d1 a.vs\nd2 b.vs\n"] [(held? "a") (held? "b") (empties)]))
      ;; both kept, each under its own marks
      (check ctx [a b2]) (put! "b") (fs/write-file (str rec "/b/g/record") "second")
      (is (= [] (check ctx [a b1])))
      (is (= "r" (fs/read-text (str rec "/b/g/record"))))
      (is (= [] (check ctx [a b2])))
      (is (= "second" (fs/read-text (str rec "/b/g/record"))))
      ;; a launch stopped before the marks were written: records of no known mark are compiled again, never set aside as another's
      (fs/write-file (str rd "/meanings") (str (get (run/meanings ctx [a b2]) "a.vs") " a.vs\n"))
      (is (= ["b.vs"] (check ctx [a (unit "b.vs" "b" "(ns b (:require [libc :as l]))" g)])))
      (is (not (held? "b"))))
    ;; a file's records go together, whatever namespace a name of it is in, and come back together
    (let [b1 (unit "b.vs" "b" "(ns b)" g "(ns q)" "(defn h [] 1)") b2 (unit "b.vs" "b" "(ns b)" g "(ns q)" "(defn h [] 1)" "(in-ns 'q)")
          of! (fn [d src] (fs/mkdirs (str rec "/" d "/g")) (fs/write-file (str rec "/" d "/g/record") (str "vs-record 1\nname " d "/g\nsource " src "\n")))
          where (fn [] (filterv held? ["a" "b" "q" "%01vab" "%01vaa" "_"]))]
      (moved ctx [a b1] ctx [a b1])
      (doseq [[d src] [["a" "a.vs"] ["b" "b.vs"] ["q" "b.vs"] ["%01vab" "b.vs"] ["%01vaa" "a.vs"] ["_" "b.vs"]]] (of! d src))
      (fs/write-file (str rd "/empty") "d1 a.vs\nd2 b.vs\n")
      (is (= ["b.vs"] (check ctx [a b2])))
      (is (= ["a" "%01vaa" "_"] (where)))
      (is (= "d1 a.vs\n" (fs/read-text (str rd "/empty"))))
      (is (= [] (check ctx [a b1])))
      (is (= ["a" "b" "q" "%01vab" "%01vaa" "_"] (where)))
      (is (= "d1 a.vs\nd2 b.vs\n" (fs/read-text (str rd "/empty")))))
    (fs/rm-rf rd)))

(deftest a-kept-launch-is-of-one-overflow-mode
  (is (not= (run/launch-file ctx fx 4) (run/launch-file (assoc ctx :long-overflow "throw") fx 4)))
  (is (= (run/launch-file ctx fx 4) (run/launch-file (assoc ctx :long-overflow "wrap") fx 4))))

(deftest dialects
  (is (= ["clj" "cljs" "clj"] (mapv (fn [f] (c/file-dialect cctx f)) (app "core.vs" "web.cljs" "jvm.cljc"))))
  (is (= "cljs" (c/file-dialect (c/with-env cctx "VS_CLJS_ROOTS" fixtures) fx)))
  (is (= "clj" (c/file-dialect (-> cctx (c/with-env "VS_CLJS_ROOTS" fixtures) (c/with-env "VS_CLJ_ROOTS" (str fixtures "/app"))) fx)))
  (is (= "vs" (c/read-dialect (c/with-env cctx "VS_HOST_ROOTS" fixtures) fx)))
  (is (= "clj" (c/read-dialect cctx fx))))

;; ── the readers: scripts/cljs-ns's and the awk's answers on literal texts ────────────────────────────────────────────

(def t1 "(require (quote [x.y :as y]) 'z)\n(use 'w.v) ; (require 'no.c)\n\"(require 'no.s)\" (clojure.core/require 'k.l (f (g)))\n")
(def t2 ";; c\n\n  (ns a.b ; x\n  \"doc;\\\"\" (:require [c]))\n(ns later)\n")
(def t3 "#!/bin/x\n(ns a)\n")
(def t4 "(ns x (:require #?@(:clj [a.b c.d] :cljs [e.f]) [g.h :as h] (p [q :as q] r) #_[skip.me] ^:m [m.n]) (:use u.v))")

(deftest readers
  (is (= "(a \"\" \n   b)" (rd/strip-noise "(a \"s;x\" ; c\n \\( b)")))
  (is (= "(a \"s;x\" \n   b)" (rd/strip-noise "(a \"s;x\" ; c\n \\( b)" true)))
  (is (= ["a.b" "c.d" "g.h" "p.q" "p.r" "m.n" "u.v"] (rd/requires t4 "clj")))
  (is (= ["e.f" "g.h" "p.q" "p.r" "m.n" "u.v"] (rd/requires t4 "cljs")))
  (is (= ["g.h" "p.q" "p.r" "m.n" "u.v"] (rd/requires t4 "vs")))
  (is (= [] (rd/requires "(def x 1)" "clj")))
  ;; each answer is what Clojure 1.12.1 loads for the form
  (is (= ["clojure.string" "clojure.set" "clojure.walk"] (rd/requires "(ns a (:require [clojure [string :as s] [set :as t] walk]))" "clj")))
  (is (= ["clojure.string" "clojure.set"] (rd/requires "(ns a (:require (clojure [string :as s] set)))" "clj")))
  (is (= ["clojure.set"] (rd/requires "(ns a (:require [no.such :as-alias n] [clojure.set :as-alias t :as u]))" "clj")))
  (is (= ["b.c" "d"] (rd/requires "(ns a (:require [b.c] [d :refer [e]]))" "clj")))
  (is (= ["opt.lib"] (rd/guarded "(ns g (:require [a])) (try (require 'opt.lib) (catch Exception _ nil)) (try (require 'a) (catch Exception _ nil))" "clj")))
  (is (= ["(require (quote [x.y :as y]) 'z)" "(use 'w.v) " " (clojure.core/require 'k.l (f (g)))"] (rd/code-lines t1)))
  (is (= ["x.y" "z" "w.v"] (rd/top-level-requires t1)))
  (is (= ["" "" "  (ns a.b " "   (:require [c]))" "(ns later)"] (rd/code-lines t2)))
  (is (= ["(ns a.b " "  \"doc;\\\"\" (:require [c]))"] (rd/ns-form-src t2)))
  (is (= ["(ns a)"] (rd/ns-form-src t3)))
  (is (= [false true false] (mapv rd/first-form-is-ns? [t1 t2 t3])))
  (is (= ["c"] (rd/requires t2 "clj")))
  ;; THE DEFAULT CORE (PLAN.md K6): the emitter's `$` helpers are not core.clj's
  (is (= ["map" "x"] (rd/core-publics "(def map (fn [f] f)) (def is$clojure_lang_ISeq (fn [x] x)) (def x 1)")))
  ;; a name's last def or defonce decides: core.clj's *loaded-libs* is declared public, then defonce'd private
  (is (= ["x"] (rd/core-publics (str "(def ^{:dynamic true} *loaded-libs* nil) (def x 1)"
                                     " (clojure.core/defonce ^{:private true :dynamic true} *loaded-libs* (ref nil))")))))

(deftest the-compile-cache-keeps-receipts
  (testing "R1 G17: a compile cache entry keeps the compile's receipts (stdout, stderr), which a hit prints
            (vs.main.build/compile-file*); the entry's module and names as before"
    (let [root "/.r1-g17-scratch"
          kctx (main/context "" "/" {"XDG_CACHE_HOME" root})
          dest (str root "/m.wasm")
          names (str root "/m.names")
          e (str root "/vs/compile/k1")]
      (fs/rm-rf root)
      (fs/mkdirs root)
      (fs/write-file dest "module")
      (fs/write-file names "0 f\n")
      (b/compile-cache-put kctx "k1" dest names {:out "R 1 2 3\n" :err "L 10 2 0 0\n"})
      (is (= "R 1 2 3\n" (fs/read-text (str e "/receipts.out"))))
      (is (= "L 10 2 0 0\n" (fs/read-text (str e "/receipts.err"))))
      (is (= "module" (fs/read-text (str e "/out.wasm"))))
      (is (b/compile-cache-get kctx "k1" (str root "/n.wasm") (str root "/n.names")))
      (is (= "0 f\n" (fs/read-text (str root "/n.names"))))
      (b/compile-cache-put kctx "k2" dest names)
      (is (not (fs/file? (str root "/vs/compile/k2/receipts.out"))))
      (fs/rm-rf root)
      (is (not (fs/directory? root))))))

(deftest a-programs-own-exit-code-is-its-runs
  ;; MEASURED before (2026-12-25): `(System/exit 3)` in a `vs -M` run exited 1 (clojure: 3)
  (doseq [n [0 1 2 3 4 65 66 71 75 77 134 143 255]] (is (= n (run/clj-map-rc {:exit n :ran true}))))
  (doseq [n [3 4 65 66 71 75 77 134]] (is (= 1 (run/clj-map-rc {:exit n})))))

(deftest a-session-root-names-its-form
  (let [src "(ns a.b)\n(def x 1)\n(defn f [] x)\n(defn- g [] 2)\n(println (f))\n(zzz)\n(when x (yyy))\n(www)\n"]
    (is (= ["(ns a.b)" "(def x 1)" "(defn f [] x)" nil "(defn- g [] 2)" nil "(println (f))" "(zzz)" nil nil]
           (map (fn [k] (b/root-form src k)) (range 10))))
    (is (nil? (b/root-form "" 0)))
    ;; a definition answered from its records has as many roots as records, and a defn its Var's store after them
    (let [kept (b/kept-roots ["V 4 0 541 13276 8049 46283 -" "C 4 1 1 0 8049 12 a.b/x" "C 4 2 2 1 8049 12 a.b/f" "C 5 0 9 1 8049 12 c/d" "E 4 5 2 13279 8065 905 no"] "4")]
      (is (= {1 1 2 2} kept))
      (is (= ["(ns a.b)" "(def x 1)" "(defn f [] x)" nil nil "(defn- g [] 2)" nil "(println (f))"] (map (fn [k] (b/root-form src k kept)) (range 8)))))))

(deftest a-read-errors-place-is-counted-from-the-end
  (let [at (fn [line col & texts] (b/read-rest (str "X 1 0 785 Unmatched delimiter: ) (line " line ", col " col ")") texts))]
    (is (= "7 \") x\"" (at 4 4 "(p)\n(q)" "(ns a)\n(f)) x\n(g)")))
    (is (= "7 \") x\"" (at 2 4 nil "(ns a)\n(f)) x\n(g)")))
    (is (= "7 \") x\"" (at 4 4 "(p \"—é\")\n(q)" "(ns a)\n(f)) x\n(g)")) "a prelude with characters of several bytes")
    (is (= "7 \") x\"" (at 4 12 "(p)\n(q)" "(ns é)\n(f \"é—\")) x\n(g)")) "the wrong bracket's column is in bytes: é is two, — three")
    (is (= "0 \"\"" (at 5 4 "(p)\n(q)" "(ns a)\n(f)) x\n(g)")))
    (is (nil? (at 2 1 "(p)\n(q)" "(f)")) "in the prelude")
    (is (nil? (at 9 1 nil "(f)")))
    (is (nil? (b/read-rest "X 1 0 785 no place" ["(f)"])))))

(deftest a-test-file-names-vs-own-core-by-a-line-of-its-head
  (let [head (fn [n] (apply str (repeat n ";; a line\n")))]
    (is (= "vs" (t/marker-core ";; vs-test-core: vs\n(ns a.b)\n")))
    (is (= "vs" (t/marker-core (str (head 19) ";; vs-test-core: vs\n(ns a.b)\n"))))
    (doseq [s [(str (head 20) ";; vs-test-core: vs\n") "(ns a.b)\n" ";; vs-test-core: clojure\n" ";; vs-test-core: vsx\n"
               ";; as with ;; vs-test-core: vs\n" ""]]
      (is (nil? (t/marker-core s)) s))))

(deftest a-plan-asks-each-question-once
  ;; MEASURED before (2026-12-27, a pack's first launch of three lines over instaparse, 19 files loaded): 92.9 s of the plan, what
  ;; stands under a name asked at every mention of it (28.7 s) and the names of each of the 216 forms an eval may be handed looked
  ;; up apart, their file's ns form read again for each (25.3 s). Questions are counted here, not time
  (let [root "/.scan-once" rd (str root "/rd") lay (str root "/lay") eve (str root "/eve.vsrb")
        n (fn [flags nm deps code] (str "N\t" flags "\tdig\t5-11\t" nm "\t" nm "\n" (str/join (map (fn [x] (str "D " x "\n")) deps)) (when (seq code) (str "L " (str/join "\t" code) "\n"))))
        nsf "(ns p (:require [lib :as l]))"
        text (fn [k] (str nsf "\n(defmacro if-so [t a b] (if (eval t) a b))\n"
                          (str/join (map (fn [i] (str "(defn f" i " [] (if-so (resolve 'lib/used) (l/used " i ") (l/other)))\n")) (range k)))))
        ;; the plan's own count: with-redefs of a function of another file does not reach the calls in it (docs/semantics.md)
        counted (fn [k]
                  (fs/write-file (str lay "/p.vs") (text k))
                  (select-keys (#'run/inc-steps rd lay (str rd "/records") nil [{:logical "p.vs" :nsf nsf}] #{"p.vs"} {} {} eve [] []) [:asked :names]))]
    (fs/rm-rf root) (fs/mkdirs rd) (fs/mkdirs lay)
    (fs/write-file eve (str "VSRB" (char 1) "<used>" (char 0)))
    ;; a table with two statements that may change it, all of them through one function
    (fs/write-file (str eve ".names") (#'plan/grouped (str "\n" (n "f" "lib/used" ["lib/helper"] ["lib/helper" "lib/table"]) (n "f" "lib/helper" [] ["lib/table"]) (n "f" "lib/other" ["lib/used"] ["lib/used" "lib/helper"])
                                          (n "vrh" "lib/table" [] []) (n "f" "lib/put!" ["cohost.core/swap!"] ["lib/table" "cohost.core/swap!"])
                                          (n "-rh" "lib/__form5" ["lib/put!"] ["lib/put!"]) (n "-rh" "lib/__form6" ["lib/put!"] ["lib/put!" "lib/helper"]))))
    (let [two (counted 2) many (counted 12)]
      (is (pos? (or (:asked two) 0)) "the questions are counted")
      (is (= (:names many) (:asked many)) "what stands under a name is asked once")
      (is (= two many) "and no more often for more forms"))
    (fs/rm-rf root)))

(deftest a-first-launch-is-given-what-it-reaches-of-the-served-stream
  ;; MEASURED before (2026-12-27): where no file stood the session installed the whole stream, 13,078 modules for two lines that print
  (let [root "/.scan-first" rd (str root "/rd") lay (str root "/lay") eve (str root "/eve.vsrb")
        n (fn [flags nm span] (str "N\t" flags "\tdig\t" span "\t" nm "\t" nm "\n"))
        files [{:logical "p.vs" :nsf "(ns p)"}]
        steps (fn [text more]
                (fs/write-file (str lay "/p.vs") text)
                (#'run/inc-steps rd lay (str rd "/records") nil files #{"p.vs"} {} {} eve [] more))
        given (fn [text more] (subs (or (some-> (:stream (steps text more)) deref) "     no part of it") 5))
        deps (str "\n" (n "f" "lib/used" "5-11") "L lib/helper\n" (n "f" "lib/helper" "11-19") (n "f" "lib/other" "19-26") (n "vrh" "lib/table" "26-33"))]
    (fs/rm-rf root) (fs/mkdirs rd) (fs/mkdirs lay)
    (fs/write-file eve (str "VSRB" (char 1) "<used><helper><other><table>" (char 0)))
    (fs/write-file (str eve ".names") (#'plan/grouped deps))
    (is (= (str "<used>" (char 0)) (given "(ns p (:require [lib :as l]))\n(println (l/used 1))\n" [])) "the definition the program names, no other")
    (is (= (str (char 0)) (given "(ns p)\n(println 3)\n" [])) "none, when it names none")
    (is (= (str "<used><helper><other><table>" (char 0)) (given "(ns p)\n(println 3)\n" :all)) "all of it, when that is asked for")
    (testing "and a definition its records name and it was not told of is asked for"
      (do
        (fs/write-file (str eve ".names") (#'plan/grouped (str deps (n "fm" "lib/mac" "26-33"))))
        (is (= ["lib/mac"] ((:lacks (steps "(ns p (:require [lib :as l]))\n(println 3)\n" [])) ["lib/mac"])))
        (is (= [] ((:lacks (steps "(ns p (:require [lib :as l]))\n(println 3)\n" ["lib/mac"])) ["lib/mac"])))))
    (fs/rm-rf root)))

(deftest whose-names-a-file-takes-whole
  (let [t (fn [nsf] (run/taken-in-whole nsf ""))]
    (is (= ["a.b" "c"] (t "(ns p (:use [a.b :only (x y)] c) (:require [d :as e] [f :refer [g]]))")) "each of a :use")
    (is (= ["h"] (t "(ns p \"doc\" (:require [d :as e] [h :as i :refer :all] [f :refer [all]]))")) "of a :require, the one that says so")
    (is (= [] (t "(ns p (:require [d :as e]))")))
    (is (= ["q.r"] (run/taken-in-whole nil "(use 'q.r)\n(println 1)\n")) "a use at the top level")
    (is (= [] (run/taken-in-whole nil "(require 'q.r)\n")))))

(deftest what-a-session-was-given-is-kept-for-the-last-few
  ;; MEASURED before (2027-01-01): the fifth set of libraries used ended the launch, `RUN-TRIP … vs.main.fs/dir?`
  (let [top "/.ahead-scratch" keep! (fn [n] (run/ahead-keep! (str top "/" n) "eve" "takes" [[:inst "u.vsrb" n]] nil))]
    (fs/rm-rf top)
    (doseq [n ["a" "b" "c" "d"]] (keep! n))
    (keep! "b")
    (is (= ["a" "b" "c" "d"] (vec (sort (fs/list-names top)))) "one kept again is no more")
    (keep! "e")
    (is (= ["e"] (vec (fs/list-names top))) "a fifth starts over")
    (is (= ["e" "inst u.vsrb\n"] [(fs/read-text (str top "/e/u.vsrb")) (fs/read-text (str top "/e/steps"))]))
    (fs/rm-rf top)))
