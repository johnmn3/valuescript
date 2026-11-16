# Parity addendum — Lane O: the vs shell's own rows, implemented

Companion to VS-CLJ-PARITY-SPEC.md (same directory). The spec's (c)
rows — P1, P3, P6, P7, P20, P21, P23, P28, P29, P30, P46 — are
implemented on branch `lane-o/vs-shell-parity` in johnmn3/atom.broker,
based on main @ 163cb656cf037cb659e84b9b58cd85cbfecb3664 (the spec's
census-3 pin, re-verified as main's tip at lane start). Banks:
ba136650 (vs/scripts/vs-wasm-leg, vs/repl/repl.vs) and a597d25d
(the self-test item-3 probe move, test text only), both read-back
verified. No other files change: bin/vs and bin/valuescript.js relay
argv and exit codes verbatim and needed nothing.

Proof substrate (provenance): a stage tree extracted from the repo
tarball AT THE PIN (leg 44bed47b, artifact 64e6dbd4, core 8ee7fea8,
session.vs 16aaf478 — hash-verified), wasmtime from
/home/hatch/.local/bin, Node v24 via bin/vs. The battery
(battery.sh + fixtures, banked beside this addendum under
lane-o-battery/) ran the same 32 invocations before and after:
before, every clj-shaped row exited 2 (usage / unknown option / the
P28 refusal), exactly as census 3 recorded; after, the table below.
First-pass rows that hit the 120 s battery timeout under fleet load
(rc 124: N1, N2, N8, C3–C7) were re-run warm with a 600 s leash and
passed; their values are the rerun's (results-rerun.txt).

## Per-row verdicts

- **P1 — bare `vs` starts the REPL: DONE.** cli_entry's zero-arg arm
  execs vs/repl/vs-repl. Battery C1: piped `(+ 40 2)` answers 42,
  rc 0.
- **P3 — the clj grammar as a front layer: DONE.** cli_clj parses
  clj-opts (-S*, -P, -A, -J), then exactly one exec-opt (-M / -X /
  -T / absent), then clj_main parses clojure.main's opts. Native
  verbs and dash-verbs keep priority and their grammar untouched;
  the layer claims only shapes that previously died as unknown
  option/verb. Spellings owned by the resolver family or the
  sister are parsed, then refused BY NAME with their row (exit 2 —
  cohost's own precedent for a known-but-absent flag): -Sdeps (P8),
  -Stree (P10), -Spath (P12), -Sthreads (P13), -Sforce (P14),
  -Srepro (P16), -Strace (P17), -Scp (P11, by-design text), -P
  (P26), -A*/-M:aliases (P34), -X (P31), -T (P33), -m (P22),
  --report (P24, value validated first), -J* (P25), and the (d)
  corrections -Sdeps-file (P18), -Shelp (P19), -Spom (P15). A
  silently-no-op parse — the outcome the spec forbids — occurs
  nowhere. usage() documents the grammar (the P4 rider).
- **P6 — clj-shaped exit codes adopt cohost's measured table:
  DONE.** clj_main runs its program in a subshell and exits through
  clj_map_rc: 0, 1 (incl. uncaught RUN-TRIP), 2 and 143 relayed;
  the shell's environment/compile-stage codes 3, 4, 65, 66, 75, 77,
  134 fold to 1. Battery: C18 (-M -e throw) rc 1; C19 (-M bad.vs,
  compile refusal) rc 1 (native table: 75); native N8 keeps rc 1
  and native verbs keep the full vs table.
- **P7 — `-Sdescribe`: DONE.** The shell prints its describe EDN
  and boots nothing: stock's key shape first (:version,
  :config-files, :config-user, :config-project, :install-dir,
  :cache-dir), then the vs facts (:artifact, :artifact-present,
  :core, :wasmtime, :sister :unloaded, :repl). :sister is honest —
  nothing in the shell loads the sister today. It answers with the
  artifact absent (no check_env on the path). Battery C2: rc 0.
  `-Sverbose` prints the same block to stderr and the invocation
  proceeds (C20: block on stderr, 3 on stdout, rc 0) — its full
  resolver fidelity belongs to the resolver family.
- **P20 — `-M -e` onto the native eval path: DONE, with one named
  divergence.** With a script main-opt, each -e segment passes
  through eval_source (its last value prints — the native eval
  semantics the spec accepts for this row) and composes in front of
  the script (C9: prints 3, then the script runs). With NO main-opt,
  pure -e inits compose into one program, run through the native
  eval path and EXIT (C3: 3, rc 0). Divergence, named: stock
  continues into a REPL after such inits; the vs REPL is a separate
  engine process and cannot inherit one-shot eval state, so the
  shell exits instead. -i inits with no main-opt refuse by name for
  the same reason.
- **P21 — `-M -i` load-file before main: DONE.** Init files compose
  in order in front of the script (a literal path loads as-is;
  otherwise the name resolves as a resource over the leg's
  lib_roots). C8: -i init.vs usesinit.vs prints 42. A .clj init
  refuses by name (P27).
- **P23 — `-r` / `--repl`: DONE.** Top-level --repl and -M -r route
  to the REPL (C11, C12: 42, rc 0). `vs compile --repl` keeps its
  bake-the-engine meaning — a different grammar position, untouched.
  Two named refusals at the boundary: program arguments after -r,
  and -e/-i inits before a REPL, refuse by name (exit 2) rather
  than being silently dropped — a session's *command-line-args* has
  no channel from the shell (vs/repl/engine.py's wasmtime line ends
  at the engine module, and the journal replays only on rebuild).
  Wiring that channel is a follow-on row for the REPL line.
- **P28 — the program-args channel: DONE, and smaller than sized.**
  The premise was re-derived at the pin before designing (battery
  B0): a program compiled by the pin leg, run directly under
  wasmtime with trailing argv, prints ("one" "-x" "two words") —
  the runtime already binds *command-line-args* from the program's
  WASI argv. The missing piece was only the leg: split_file_args
  now collects program arguments (every token after the file,
  verbatim; `--` is consumed as the separator), run_program appends
  them after the linked module's path, and the builder artifact's
  own last-arg-is-source protocol is untouched. `vs count` runs no
  program and still refuses them. Native -e accepts `-- args...`
  the same way. Battery C4/C5/C6/C7/C23 all deliver. The leg's
  self-test item 6, which asserted the old refusal, now asserts the
  delivery.
- **P29 — `--`: DONE** in both grammars: in split_file_args (native
  run/eval/bare-path) and in clj_main (after `--`, the first token
  is the script main-opt and the rest are program args, as
  clojure.main receives them). C6: run args.vs -- one -x prints
  ("one" "-x").
- **P30 — `-` stdin script: DONE.** clj_main captures stdin to a
  staged .vs file (VS_SOURCE_DIR = the working directory) and runs
  it as a script main-opt, inits and args composing as for a file.
  C10: prints from-stdin, rc 0.
- **P46 — user.clj: DONE for interactive sessions.** Census at the
  pin: absent on both sides (no user.clj/user.vs load in
  session.vs, repl.vs or engine.py). repl.vs now loads the first
  user.clj (then user.vs) found on (rs/project-classpath) between
  install! and the ready mark — a file-kind eval-input with live
  output; an error in it prints and the session still starts.
  Battery C24: a project whose src/user.clj defines user-marker
  answers 99 at the first prompt. Not covered, named: nREPL server
  sessions boot through the server program, not repl.vs; they
  share vs.repl.session but do not get this load.

## The battery (before -> after; stdout trimmed)

Native (must not regress — all identical): N1 -e '(+ 1 2)' 3/0;
N2 run hello.vs hello/0; N3 hello.vs hello/0; N4 --help 0;
N5 --version "vs 0.0.1"/0; N6 unknown verb 2; N7 no such file 2;
N8 -e throw RUN-TRIP/1.

Clj-shaped: C1 bare vs 2 -> REPL 42/0 · C2 -Sdescribe 2 -> EDN/0 ·
C3 -M -e 2 -> 3/0 · C4 run args.vs one two 2 -> ("one" "two")/0 ·
C5 bare path + args 2 -> ("one" "two")/0 · C6 -- separator 2 ->
("one" "-x")/0 · C7 -M script + args 2 -> ("one" "two")/0 ·
C8 -M -i 2 -> 42/0 · C9 -M -e + script 2 -> 3 + ("z")/0 ·
C10 - stdin 2 -> from-stdin/0 · C11 --repl 2 -> 42/0 ·
C12 -M -r 2 -> 42/0 · C13 -X 2 -> 2 (refused by name, P31) ·
C14 -Spath 2 -> 2 (P12) · C15 -J 2 -> 2 (P25) · C16 -Spom 2 ->
2 (P15) · C17 -M -m 2 -> 2 (P22) · C18 -M -e throw 2 -> 1 ·
C19 -M bad.vs 2 -> 1 · C20 -Sverbose 2 -> 3/0 ·
C21 -T 2 -> 2 (P33) · C22 -A 2 -> 2 (P34) ·
C23 -e -- args 2 -> ("x" "y")/0 · C24 user.clj 2 -> 99/0.

The leg's own --self-test, updated (item 6 = the args delivery;
item 6b = describe shape, -Spath/-X refusals, -M -e; item 3's
unknown-option probe moved before the program file — after the
file, tokens are the program's by design): the suite never ran
to completion on this box — two detached runs were killed by an
external SIGTERM (run 1 at ~42 min: 64 ok / 5 FAIL; run 2, with
the item-3 fix, at ~113 min: 81 ok / 2 FAIL) — but every Lane O
item is green in run 2 (items 3, 6, 6b), run 1's three load
timeouts did not recur, and run 2 passed items run 1 never
reached, including the --repl / VS_REPL_ATTACH items adjacent
to this change. Logs: lane-o-battery/work/self-test.log and
self-test2.log, banked beside this addendum.
Two self-test items are NOT this lane's to green — both were
re-derived against the unedited pin leg in the same tree and
fail identically there, so neither is a parity regression:
`-e '(= 1 1)'` (rc 77, `V 0 0 1377 vs.jit-wasm/emit-gap` — a
pre-existing artifact gap on this substrate) and the user-macro
breadcrumb item (rc 75, `X 2 0 1393 macroexpand: the macro
user/inc2 is not loaded` — the fixture's compile wants the
session compile route, which this substrate's plain compile
does not engage; it passed in run 1's environment and failed
in run 2's, with the leg's functional code unchanged between
them).

## Dispositions that changed under measurement

- P28 was sized L as "leg + artifact argv protocol". At the pin
  the protocol already exists on the runtime side (B0 above); the
  delivered change is leg-only.
- P46's census debt is discharged: absent at the pin on the cohost
  side's terms too — the vs session simply never had the load; the
  fix is one boot file (repl.vs), not session machinery.
- Nothing else in the (c) block changed disposition. The (b) rows
  named above remain (b): this lane gives them their clj-surface
  spellings and loud refusals, not their semantics.
