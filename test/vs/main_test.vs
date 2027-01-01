;; vs-test-timeout: 600 — measured 2026-11-23: the file composes vs.main.build and vs.main.run now (groups 3-4); its compile walled the 180 s bound at load 13 (9:43 PM EST), and the front, the same libraries, compiled in 133-185 s at load 6-11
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
            [vs.main.compose :as c]
            [vs.main.fs :as fs]
            [vs.main.java :as j]
            [vs.main.read :as rd]
            [vs.main.seslink :as seslink]
            [vs.main.test :as t]
            [vs.toolchain.serving :as serving]))

(def ctx (main/context "" "/" {}))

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
  ;;   vs prove, vs recheck — the front's only (type-system unit 6: VsM's theorems and their Lean re-check)
  ;;   vs bench — the front's only (the perf table in one command, 2026-12-09, fd96927fc5b)
  ;; and no mesh verb in either (operator 2026-11-27, 2026-11-30 "fix it"). Every other block is byte for byte the leg's.
  (let [usage main/usage-text
        leg (help-blocks (heredoc "usage"))
        front (help-blocks usage)
        changed #{"vs eval" "vs -e" "vs compile" "vs -V"}
        front-only #{"vs bench" "vs build" "vs inspect" "vs prove" "vs recheck"}]
    (is (str/starts-with? usage "usage:\n"))
    (is (not (contains? leg "vs mesh")))
    (is (not (contains? front "vs mesh")))
    (is (= changed (set (filter (fn [k] (not= (get leg k) (get front k))) (keys leg)))))
    (is (= front-only (set (remove (set (keys leg)) (keys front)))))
    (is (= #{} (set (remove (set (keys front)) (keys leg)))))
    (doseq [k (remove changed (keys leg))] (is (= [k (get leg k)] [k (get front k)])))
    (is (str/includes? (str/join "\n" (get front "vs compile")) "[--aot]"))
    (is (str/includes? (str/join "\n" (get front "vs compile")) "[--print-sources]"))
    (is (str/includes? (str/join "\n" (get front "vs run")) "--max-threads N"))
    (is (not (str/includes? usage "--workers")))
    (is (str/includes? usage "docs/build.md, 'Exit codes'"))
    (is (= {:exit 0 :out usage} (main/plan ctx ["--help"])))
    (is (= {:exit 0 :out usage} (main/plan ctx ["-h"])))
    (is (= {:exit 0 :out usage} (main/plan ctx ["-?"])))
    (is (= {:exit 0 :out usage} (main/plan ctx ["-q" "--help"])))
    (is (= {:exit 0 :out usage} (main/plan ctx ["-M" "--help"]))))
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
    (let [p (main/plan ctx ["-M" fx "a" "--" "b"])]
      (is (= [:clj fx ["a" "--" "b"]] [(:do p) (:file p) (:args p)])))
    (let [p (main/plan ctx ["--" fx "a"])]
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
  (testing "marker-host: `;; vs-test-host: native` in the first 20 lines gives a file's run a host; it is the one value, and a
            line that says another is named"
    (is (= :native (t/marker-host ";; vs-test-timeout: 60\n;; vs-test-host: native\n(ns a)\n")))
    (is (= :native (t/marker-host (str (apply str (repeat 19 "\n")) ";; vs-test-host: native"))))
    (is (nil? (t/marker-host (str (apply str (repeat 20 "\n")) ";; vs-test-host: native"))))
    (is (nil? (t/marker-host "(ns a \"`;; vs-test-host: native` is a comment's\")\n;; vs-test-hosts: all\n")))
    (doseq [l [";; vs-test-host: jvm" ";; vs-test-host: native proc" ";; vs-test-host native" ";; vs-test-host:"]]
      (is (= {:bad (str "line 2, `" l "`: the one value is `;; vs-test-host: native`")}
             (t/marker-host (str "(ns a)\n" l "\n"))))))
  (testing "checks-verdict: a file with no host in which nothing passed and every failed check is a refused op is walled and told
            of the line, though `is` caught the throw and the run came to its end; one other failed check, or one that passed,
            and it is FAIL"
    (let [refused (fn [form op] (str "ERROR: " form " threw no host serves op family " op "\n"))
          one (refused "(= 0 (:exit (h/proc-run [\"true\"])))" ":proc")
          two (str one (refused "(some? (h/fetch u))" ":fetch"))
          other "FAIL: (= 1 2)\n"
          walled (fn [ops] (str "WALLED(run: " ops "; " t/ask-for-a-host ")"))
          verdict (fn [host out summary] (t/checks-verdict host (str out summary "\n") summary))]
      (is (= ["no host serves op family :proc" "no host serves op family :fetch"] (t/refused-ops two)))
      (is (= (walled "no host serves op family :proc") (verdict nil one "0 passed, 1 failed")))
      (is (= (walled "no host serves op family :proc") (verdict nil (str one one) "0 passed, 2 failed")))
      (is (= (walled "no host serves op family :proc, no host serves op family :fetch") (verdict nil two "0 passed, 2 failed")))
      (is (= "FAIL" (verdict nil two "7 passed, 2 failed")) "a check that passed says the file ran")
      (is (= "FAIL" (verdict nil (str one other) "0 passed, 2 failed")))
      (is (= "FAIL" (verdict nil other "0 passed, 1 failed")))
      (is (= "FAIL" (verdict :native one "0 passed, 1 failed")) "a file that has its host")
      (is (= "FAIL" (verdict nil "ERROR: (f) threw it said no host serves op family :proc today\n" "0 passed, 1 failed")))
      (is (= "PASS" (verdict nil "" "3 passed, 0 failed")))
      (is (= "PASS" (t/checks-verdict nil "" nil)))))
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
      (let [p (main/plan ctx argv)]
        (is (= w (:do p)) (pr-str argv))
        (is (nil? (:exit p)) (pr-str argv)))))
  (is (= {:aot true :out "/tmp/o.wasm"} (:options (main/plan ctx ["compile" fx "--aot" "-o" "/tmp/o.wasm"]))))
  (is (= "src-eval" (:program (main/plan ctx ["src!" "f.vs" "x" "--eval"]))))
  (is (= "src" (:program (main/plan ctx ["src!" "f.vs" "x" "--" "--eval"]))))
  (is (= [[:eval "(+ 1 2)"] [:file fx]] (:inits (main/plan ctx ["-M" "-e" "(+ 1 2)" "-i" fx fx]))))
  (testing "`vs compile <file> --print-sources`: what the bash's compose_argv composes for the file (2026-11-23, its
            pre.map's pieces, then the file; VS_SOURCE_DIR the file's directory, as compile sets it)"
    (is (= "/src/vs/cljs.vs\n/src/vs/cljs/string.vs\n/src/vs/cljs/seq.vs\n/test/vs/main/fixtures/app/web.cljs\n"
           (b/print-sources ctx "/test/vs/main/fixtures/app/web.cljs")))
    (is (= (str fx "\n") (b/print-sources ctx fx)))))

(deftest the-library-stream
  (testing "the library part's bytes: the bash's pre.lib for web.cljs (2026-11-24 2:50 AM ET: pre.lib 54846, pre.vs
            54865 — the program's tail is its dialect line)"
    (let [web "/test/vs/main/fixtures/app/web.cljs"
          comp (b/compose (assoc-in ctx [:env "VS_SOURCE_DIR"] "/test/vs/main/fixtures/app") web false)]
      (is (= (- (.-length (:pre-text comp)) (.-length "#vs/dialect \"cljs\"\n")) (:lib-bytes comp)))
      (is (nil? (:lib-bytes (b/compose ctx fx false))))))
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
  (is (= {:exit 2 :err "vs: '-Spath' is not answered by the vs shell — parity row P12: the classpath print needs dependency resolution, which the vs shell does not perform — the resolver family owns it"}
         (main/plan ctx ["-Spath"])))
  (is (= {:exit 2 :err "vs: -Sdeps needs an EDN string"} (main/plan ctx ["-Sdeps"])))
  (is (= {:exit 2 :err "vs: unknown option '-Sbogus' (see `vs --help`)"} (main/plan ctx ["-Sbogus"])))
  (is (= {:exit 2 :err "vs: '-J-Xmx1g' is not answered by the vs shell — parity row P25: a JVM option: no JVM stands in vs's path, and vs refuses it by name rather than swallowing it silently"}
         (main/plan ctx ["-J-Xmx1g"])))
  (is (= "vs: '-X:deps' is not answered by the vs shell — parity row P31: an exec function from a clj lib runs through the sister — the execution family owns it (Phase 3)"
         (:err (main/plan ctx ["-X:deps"]))))
  (is (str/includes? (:err (main/plan ctx ["-M:dev"])) "parity row P34: aliases on -M"))
  (is (str/includes? (:err (main/plan ctx ["-A:dev"])) "parity row P34: aliases are inputs"))
  (is (= "vs: '-m foo.core' is not answered by the vs shell — parity row P22: a main namespace is clj code and runs through the sister — the execution family owns it (Phase 3)"
         (:err (main/plan ctx ["-M" "-m" "foo.core"]))))
  (is (str/includes? (:err (main/plan ctx ["-M" "x.clj"])) "parity row P27"))
  (is (= {:exit 2 :err "vs: no such program file: x.txt — a clj-shaped invocation takes a .vs file"} (main/plan ctx ["-M" "x.txt"])))
  (is (= {:exit 2 :err "vs: -i x.vs with no main-opt would continue into a REPL in stock clj; a vs REPL session cannot inherit init state in this build — refused rather than silently dropped (give the inits a script to run with)"}
         (main/plan ctx ["-M" "-i" "x.vs"])))
  (is (= {:exit 2 :err "vs: -i: no such file or resource: nope.vs"} (main/plan ctx ["-M" "-i" "nope.vs" fx])))
  (is (= 2 (:exit (main/plan ctx ["-M" "-r" "a"]))))
  (let [d (:out (main/plan ctx ["-Sdescribe"]))]
    (is (str/starts-with? d "{:version \"0.0.1\"\n :config-files [\"/deps.edn\" \"/.config/clojure/deps.edn\" \"//deps.edn\"]\n"))
    (is (str/ends-with? d " :sister :unloaded\n :repl \"/src/repl/vs-repl\"}\n")))
  ;; R1 G19: run in the tree (the vs dir and the cwd one) the project deps.edn is listed once, not twice
  (is (str/includes? (:out (main/plan (main/context "/w" "/w" {"HOME" "/h"}) ["-Sdescribe"]))
                     ":config-files [\"/w/deps.edn\" \"/h/.config/clojure/deps.edn\"]\n")))

;; ── composition: the bash's answers on the fixtures ──────────────────────────────────────────────────────────────────

(def cctx (-> (c/context "" "/" {"VS_SOURCE_DIR" fixtures})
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
      ;; js/fetch is vs.http/fetch since vs.fetch became vs.base.http behind vs.http (2026-11-26, f2f8c71fd9d), and
      ;; vs.host's file roots came with vs.cap (2026-12): the bash's alias_libs on this fixture, re-read 2026-12-25
      (is (= ["/src/vs/cljs/json.vs" "/src/vs/cap.vs" "/src/vs/host/err.vs" "/src/vs/host/lower.vs" "/src/vs/host/frame.vs"
              "/src/vs/host/wasi.vs" "/src/vs/host/roots.vs" "/src/vs/host.vs" "/src/vs/base/http.vs" "/src/vs/base/thread.vs"
              "/vendor/eve/adapters/core/vs/src/eve/host.vs" "/vendor/eve/src/eve/fast_proto.cljc"
              "/vendor/eve/src/eve/deftype_proto/data.cljc" "/vendor/eve/adapters/process/vs/src/eve/process.vs"
              "/vendor/eve/src/eve/deftype_proto/serialize.cljc" "/vendor/eve/adapters/http/vs/src/eve/http.vs"
              "/src/vs/http.vs"]
             (c/alias-libs cctx deps)))
      ;; THE DEFAULT MODULES are the public names, vs.atom and vs.region, since 2026-11-26 (14aec19fca7; vs.eve-disk
      ;; and vs.mmap have no source): the fixture spells vs.atom/named-atom, and the module composed is vs.atom's chain,
      ;; then vs.atom. Held as that rule: the chain's length moves with every re-vendor of eve
      (let [libs (c/default-libs cctx deps)]
        (is (= "/src/vs/atom.vs" (last libs)))
        (is (some #{"/vendor/eve/src/eve/atom.cljc"} libs))
        (is (= (conj (vec (c/lib-chain cctx "/src/vs/atom.vs")) "/src/vs/atom.vs") (vec libs)))
        (is (= (count libs) (count (distinct libs)))))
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
  (is (= ["opt.lib"] (rd/guarded "(ns g (:require [a])) (try (require 'opt.lib) (catch Exception _ nil)) (try (require 'a) (catch Exception _ nil))" "clj")))
  (is (= ["(require (quote [x.y :as y]) 'z)" "(use 'w.v) " " (clojure.core/require 'k.l (f (g)))"] (rd/code-lines t1)))
  (is (= ["x.y" "z" "w.v"] (rd/top-level-requires t1)))
  (is (= ["" "" "  (ns a.b " "   (:require [c]))" "(ns later)"] (rd/code-lines t2)))
  (is (= ["(ns a.b " "  \"doc;\\\"\" (:require [c]))"] (rd/ns-form-src t2)))
  (is (= ["(ns a)"] (rd/ns-form-src t3)))
  (is (= [false true false] (mapv rd/first-form-is-ns? [t1 t2 t3])))
  (is (= ["c"] (rd/requires t2 "clj"))))
;; (rd/core-publics, THE DEFAULT CORE's reader, had two checks here. 83a067328da, 2026-12-11, took it out of the front with
;; the rest of K6 and left them behind, so this file stopped at them: `vs.main.read/core-publics`. They come back with K6.)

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
