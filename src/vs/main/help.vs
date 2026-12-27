;; help.vs — the `vs` command's help texts, in one place (ns vs.main.help; release R1 G1, 2026-11-30). Every text a
;; `--help` prints lives here and nowhere else in .vs: `vs --help` and `vs test --help` (vs.main), `vs src --help`
;; (the src program, vs.src-cmd, and vs.main, which answers it without compiling the program: G5) and `vs build --help`
;; (toolchain/vs-build.vs's usage, answered the same way). The frozen leg (scripts/vs-wasm-leg) keeps its own heredocs;
;; test/vs/main_test.vs names every block in which this text differs from the leg's, and why.
;; A user namespace (Clojure's model); it requires nothing, so every program that prints help can carry it.

(ns vs.main.help
  "The `vs` command's help texts: one source for vs.main, vs.src-cmd and toolchain/vs-build.vs.")

(def usage-text
  "`vs --help`. The leg's usage was its first copy; the blocks that differ from it are named in test/vs/main_test.vs:
   every run multi-threaded with no worker count (operator 2026-11-30: a thread a core, capped by --max-threads),
   no mesh verb (2026-11-27), `vs build` and `vs inspect`, compile's --aot and --print-sources, the exit codes' page,
   the overflow mode (type-system unit N, 2026-12-11: --long-overflow, in compile's block and the closing lines)."
  "usage:
  vs run [--max-threads N] <file.vs> [args…]
                                        compile and link the program through valuescript.wasm, then run it
                                        multi-threaded over one shared memory, a thread a core (--max-threads N
                                        or VS_MAX_THREADS caps the threads; 1 runs it on one core); the working
                                        directory preopened at /; the args are the program's own, bound to
                                        *command-line-args*
  vs <file.vs>                          the same
  vs eval [--max-threads N] <file.vs>   run the program (as vs run), then print its last value
  vs -e | --eval '<form>' [-q]          eval an inline form (as vs run: multi-threaded)
  vs count <file.vs>                    print the number of top-level forms
  vs compile <file.vs> [-o | --out <out.wasm>] [--aot] [--sourcemap] [--debug] [--validate]
             [--repl | --no-repl] [--print-sources] [--long-overflow wrap|throw]
                                        the artifact's compile verb (contract: scripts/vs-wasm-leg --help);
                                        the module carries its source map; --sourcemap embeds the source's text;
                                        --debug attaches the program's <stem>.names as a name section;
                                        every compile has wasmtime validate the linked module (the default,
                                        since 2026-10-14; --validate is accepted) and names a refused
                                        function (exit 66; VS_COMPILE_VALIDATE=0 turns the check off); --repl (or VS_REPL=1, or
                                        ^{:vs/repl true} on the ns name) carries the REPL: eval, load-string,
                                        load-file, macroexpand at run time, and a REPL on stdin after the
                                        program's forms when run with VS_REPL_ATTACH=1; --no-repl (VS_REPL=0)
                                        compiles the same source static
                                        --aot also builds the module's native object (vs-aot --build);
                                        --print-sources lists every source the compile composes, the file last,
                                        and compiles nothing; --long-overflow: the overflow mode (below)
  vs detranspile <module.wasm> [-o <out>] [--map | --mappings | --dsl]
                                        a compiled module read back through its source map: the source's text
                                        (a --sourcemap compile), the map's JSON, or its mappings one a line;
                                        a module that embeds no text (any wasm) as wasm DSL (wasm2wat on PATH)
  vs dwarf <module.wasm> [-o <out.wasm>] [--comp-dir <dir>]
                                        DWARF line tables derived from the module's source map
  vs test [-v] [--jobs N] [--rebank] [--list] [pattern…]
                                        the .vs suite under test/, one artifact run per file; --jobs N files at
                                        a time; no pattern = the suite plus two legs (up1-smoke, eval-parity);
                                        --rebank rewrites the receipt from a full green run (vs test --help)
  vs bench [--runs N] [--out <rows.tsv>]
                                        the perf table (test/perf/scoreboard): its rows run by `vs run` and by
                                        `clojure`, N processes a side (3); each row's ns VS ÷ JVM, then one
                                        geomean; `clojure` on PATH
  vs build [--plan] [--jobs N] [--link <work>] [--land <work> <commit>] [--kernel] [--tests <names>]
                                        THE BUILD (toolchain/vs-build.vs, on the native launcher): the records'
                                        stale set re-minted (kernel ports, the corpus harvest), the check, the
                                        link and the land; `vs build mint|eve-mint …` its other verbs
  vs prove [--diff <rows.edn> | --census [<ns> …]]
                                        VsM's theorems (docs/type-system/U6-vsm-model.md), checked by the .vs
                                        kernel vs.vsm.kernel: a line a theorem, then `VSM-PROVE: …`; exit 0 iff
                                        every theorem group is stated, accepted and rests on no axiom. --diff: the
                                        rows' fns compiled and run beside VsM's answers, `VSM-DIFF: …`, exit 0 iff
                                        the check passes; --census: what VsM's translator does with the recorded
                                        definitions, `VSM-CENSUS: …`
  vs recheck [--ansatz] [--keep <dir>] | fetch | pin <ansatz commit> [--hosts h1,h2,…]
                                        the one foreign step: the same terms exported (lean4export NDJSON) and
                                        replayed by Lean 4's own kernel, fetched by toolchain/recheck.pin into
                                        the cache home, and with --ansatz by ansatz's Java kernel too (a JDK and
                                        the Clojure CLI); `VSM-RECHECK: …`; exit 0 iff each accepted every one
  vs edit [--debug] [--browser | --dom] [--port <n>] [--no-open] <file>
                                        edit <file> in Veil, the code editor: on this terminal, or in a browser
                                        (xterm.js); every edit is saved as it is made · C-q quit · C-z undo;
                                        --debug runs the editor with its names attached (named backtraces);
                                        --dom: Veil's own page instead (Ctrl+S saves) — it runs out of memory
                                        within a few dozen keystrokes
  vs inspect [--port <n>] [--no-open]  the local network (broker, store) and its dashboard in the browser
  vs src <file> [<name> [path…]]        list a file's defs, print one (or the node at a path in it);
  vs src find|refs|callers|overview|history …   search, references, call sites, namespaces, versions
  vs src! <file> <name> [path…] -- <src> | --remove   replace or remove; also assoc-in, dissoc, update-in,
                                        --eval, rename!, insert!, undo! (vs src --help: all sixteen)
  vs                                    start the REPL (the engine under vs/repl/); so do `vs -M -r` and `vs --repl`
  vs -Sdescribe                         print the shell's describe EDN — versions, config files, cache dirs,
                                        the artifact, the sister's load state — without booting anything
  vs [clj-opt…] [-M | -X | -T | -A | -P …]   the Clojure CLI's calls, over the deps.edn of the working directory:
                                        `vs` answers what `clojure` and `cohost` answer, argument for argument
      vs -M[:aliases] [-i <file> | -e '<form>']… [-m <ns> | -r | <file> | -] [args…]
                                        clojure.main: the init files and forms in order, then the namespace's
                                        -main, the REPL, the script, or a script read from stdin
      vs -X[:aliases] [a/fn] [k v]… [map]   a function called with a map of its arguments
      vs -T[name | :aliases] a/fn [k v]…  a tool, installed by `vs -Ttools install-latest :lib <lib> :as <name>`;
                                        `vs -Tnew create :template cohost/app :name acme/myapp` makes a project
      vs -X:deps list | tree | aliases | find-versions | prep | mvn-pom | mvn-install | git-resolve-tags | help/doc
      vs -A:aliases                     the REPL with the aliases' libraries
      vs -P …                           resolves and fetches the libraries, runs nothing
      -Sdeps EDN|file  -Spath  -Stree  -Scp CP  -Srepro  -Sforce  -Sverbose  -Sthreads N  -Strace  -Spom  -Jopt
                                        as `clojure --help` says them; of -J, a -Dname=value is the program's property
      vs :<target> …                    the call as cohost makes it on another host (:jvm, :cljs, :jolt, :lpy …):
                                        given to the `clojure` or `cohost` on PATH; `:vs` is this one
  vs -h | --help | -?                   this text
  vs -V | --version                     the version
Every verb executes through src/vs/kernel/wasm/valuescript.wasm. Any other verb or option exits 2; every exit
code: docs/build.md, 'Exit codes'.
The overflow mode, a compile option of run, eval, -e, compile, test and bench (before the file; after the form
for -e): --long-overflow wrap (the default) has + - * inc dec wrap past the long range, as the wasm instruction
does; --long-overflow throw has them throw ArithmeticException \"long overflow\", as JVM Clojure does, in the
program compiled and the libraries composed in front of it (docs/semantics.md, Numbers).
")

(def test-usage-text
  "`vs test --help`: vs-wasm-leg test_usage, byte for byte."
  "usage: vs test [-v | --verbose] [-j N | --jobs N] [--rebank] [--list] [pattern…]
  the .vs suite under test/ (VS_TEST_DIR overrides), one artifact run per file; patterns are ERE over the path
  -v, --verbose   print every file's verdict line (default: every one but PASS)
  -j N, --jobs N  run N files at a time (default VS_TEST_JOBS, else 1); the verdict lines print in discovery order and
                  every file's verdict is the serial run's
  --list          print the files the suite would run, one a line, and exit 0
  --rebank        run the WHOLE suite (no pattern) and, only when it ends fail=0 walled=0 with both legs PASS, rewrite
                  the receipt (vs/.vs-test-receipt.json, VS_TEST_RECEIPT overrides) from that run; a red run exits 1
                  and leaves the receipt as it was
  a run with no pattern over the tree's own suite (VS_TEST_DIR unset; VS_TEST_LEGS=0 skips, =1 forces over VS_TEST_DIR) ends
  with two LEGS after the files, named in the summary:
    up1-smoke     test/up1-conformance/run --smoke, its verdicts checked against the pinned receipt
    eval-parity   vs/test/eval-parity/run, `vs -e` / `vs eval` against the banked answers (diff = 0)
  summary: VS-TEST: files=N pass=P fail=F walled=W [up1-smoke=PASS|FAIL eval-parity=PASS|FAIL]; exit 0 only when
  F = W = 0, N > 0 and every leg that ran is PASS
")

(def src-help-lines
  "`vs src --help` / `vs src! --help`, a line each (vs.src-cmd prints them; vs.main answers --help with them uncompiled)."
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

(def clojure-main-lines
  "clojure.main's own --help (1.12.1)."
  ["Usage: java -cp clojure.jar clojure.main [init-opt*] [main-opt] [arg*]"
   ""
   "  With no options or args, runs an interactive Read-Eval-Print Loop"
   ""
   "  init options:"
   "    -i, --init path     Load a file or resource"
   "    -e, --eval string   Evaluate expressions in string; print non-nil values"
   "    --report target     Report uncaught exception to \"file\" (default), \"stderr\","
   "                        or \"none\", overrides System property clojure.main.report"
   ""
   "  main options:"
   "    -m, --main ns-name  Call the -main function from a namespace with args"
   "    -r, --repl          Run a repl"
   "    path                Run a script from a file or resource"
   "    -                   Run a script from standard input"
   "    -h, -?, --help      Print this help message and exit"
   ""
   "  operation:"
   ""
   "    - Establishes thread-local bindings for commonly set!-able vars"
   "    - Enters the user namespace"
   "    - Binds *command-line-args* to a seq of strings containing command line"
   "      args that appear after any main option"
   "    - Runs all init options in order"
   "    - Calls a -main function or runs a repl or script if requested"
   ""
   "  The init options may be repeated and mixed freely, but must appear before"
   "  any main option. The appearance of any eval option before running a repl"
   "  suppresses the usual repl greeting message: \"Clojure ~(clojure-version)\"."
   ""
   "  Paths may be absolute or relative in the filesystem or relative to"
   "  classpath. Classpath-relative paths have prefix of @ or @/"])

(def build-usage
  "toolchain/vs-build.vs's usage (its own and `vs build --help`'s, which vs.main answers without compiling the build)."
  (str "usage: vs-build plan <check-out> [<tree>]\n"
       "       vs-build mint <tree> <cwd> <work-dir> <out-root> [--builder <wasm>] [--jobs N] [--serial] [--fresh]"
       " [--into-existing] [--partition] core|universe|<path>=<logical> ...\n"
       "       vs-build probes <work>\n"
       "       vs-build plan2 <work> <jobs> <plan2.json>\n"
       "       vs-build tasks <work> <plan2.json> <jobs>\n"
       "       vs-build eve-mint <tree> <list> <out-root> [<work>]\n"
       "       vs-build eve-mint-par <tool-tree> <cwd> <list> <out-root> <work> [--groups K] [--jobs N] [--weights <dir>] [--root <tree>] [--minter <sha>] [--prefix <file>] [--slices M] [--plan-only] [--write-only]\n"
       "       vs-build build <tree> [--plan] [--jobs N] [--link <work>] [--land <work> <source-commit>] [--kernel] [--tests <names>]"))
