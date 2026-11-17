# VS–CLJ PARITY SPEC — `vs` must answer everything `clj` answers

**Directive (John, 2026-11-13):** "Notice how cohost does everything that
`clj` can do. Our `vs` command needs to have all those features. All the
flags that `clj` answers too, `vs` should answer to the same way. And all
the debugging features should work. Cohost replicates them all."

**Nature of this document:** SPEC ONLY. Three measured censuses → one
flag-by-flag disposition table → a debugging chapter → sequencing against
the sister-seat phases → the acceptance harness shape. No implementation
is specified beyond owner and site; no tree was edited to produce it.

## Pins and evidence base

| Census | Subject | Pin / version | File |
|---|---|---|---|
| 1 — stock `clj` | Official Clojure CLI docs (clojure.org reference/guide/releases + `clojure.main` API) | Current docs as crawled 2026-11-13/14; newest named release **CLI 1.12.6.1673** (2026-09-02); worked examples illustrate Clojure 1.12.0; `clojure.main` API page is v1.12.4. The reference page itself stamps no version. | `~/workspace/teavm-coord/sister-impl/lane-k/census1-stock-clj.md` (110 rows) |
| 2 — cohost | `johnmn3/cohost.cljc` main | `51684c4222f587967f598c9909cf233d0f346e77` (2026-11-14T01:43Z, the V2 atom landing) | `~/workspace/teavm-coord/sister-impl/lane-k/census2-cohost.md` (32 rows) |
| 3 — `vs` | `johnmn3/atom.broker` main (`vs/` tree), REPL line, sister wiring on `lane-m/teavm-c1` | main `163cb656cf037cb659e84b9b58cd85cbfecb3664` (2026-11-11); `claude/vs-repl` `3d39baf46b` (fully absorbed into main — see §6); teavm-c1 `57c523ed14228d1818b455833251fba83ab15f39` | `~/workspace/teavm-coord/sister-impl/lane-k/census3-vs.md` (38 rows) |

Row references below are `C1 §n`, `C2 #n`, `C3 §n` into those files.

## 0. Headlines

1. **`vs` answers none of the Clojure CLI's flag vocabulary today.** Every
   `-S*`, `-M`, `-X`, `-T`, `-A`, `-J`, `-P` spelling hits the wasm leg's
   single refusal — `unknown option '<o>'`, exit 2 (C3 §0/§1, full-text
   verified). Of 46 parity rows: **5 answered, 23 gaps owned by cohost,
   11 gaps owned by the `vs` shell, 7 not-applicable-by-design.**
2. **The compatibility `vs` does have is its own invention, and parts of
   it are strong**: a merged-to-main REPL + nREPL server (12 ops) with
   completion, doc/arglists, `*1/*2/*3/*e`, journal-replay Ctrl-C —
   surface stock `clj` itself doesn't ship (nREPL is not stock). The gap
   is the *command grammar and the deps/main/exec machinery*, not the
   interactive core.
3. **Cohost is the parity substrate, and it is close but not complete.**
   On its native hosts cohost re-implements `clojure.main` /
   `clojure.run.exec` over vendored stock 1.12.0 sources: 14 FAITHFUL /
   10 DIVERGENT / 1 STUB / 7 ABSENT of 32 rows (C2). Its tools.deps
   resolution is deliberately *delegated* to the real `clojure` CLI —
   cohost reads only the basis `:argmap` and transforms the classpath
   into extracted source roots. `vs` parity for the resolver family means
   adopting exactly that design, not inventing a second resolver.
4. **No `vs` surface is answered through the `:clj` leg today — the count
   is 0** (C3 §4). The TeaVM sister is registered in cohost
   (`hosts/teavm.clj`, rankings `:teavm [:clj :default]`) and confined by
   ruling to the VS embedding (`ignored-clj-providers`), the one-thread
   transport primitives (`call-async`/`await`/`serve-turn`) are landed on
   teavm-c1, but VS has no leg table, no reader routing, no lazy load.
   Every parity row whose execution is `:clj` code therefore sequences
   behind sister Phases 3/4 (§5).
5. **Two of the seed list's flags do not exist in stock `clj`** —
   `-Sdeps-file` and `-Shelp` are third-party deps.clj extras (C1 §2.12,
   §2.13). Parity must not chase them. `-Spom` is legacy/removed in
   stock; the live target is `-X:deps mvn-pom`.

## 1. Disposition key

- **(a) ANSWERED** — `vs` answers today; evidence cited. Named divergences
  may be recorded without changing the disposition.
- **(b) GAP — COHOST** — the fix belongs in `johnmn3/cohost.cljc`
  (marriage rule: upstream first, then re-vendor). Site named.
- **(c) GAP — VS-LOCAL** — the fix belongs in the `vs` command shell
  itself (the leg / bin / artifact protocol — the mini-java-cohost
  caveat class: things that are neither Eve nor cohost).
- **(d) N/A BY DESIGN** — reason stated, plus what `vs` answers instead.

## 2. The parity table

### A. Invocation & grammar

| # | Surface | Stock `clj` | Cohost | `vs` today | Disposition |
|---|---|---|---|---|---|
| P1 | Bare invocation | Starts a REPL in `user`, greeting unless an eval init preceded (C1 §3.10) | FAITHFUL — bare/`-r` enters REPL (C2 #15) | Usage to stderr, **exit 2, no REPL**; the REPL is a separate launcher `vs/repl/vs-repl` (C3 §1) | **(c)** — bare `vs` routes into the existing REPL engine. The engine exists and is proven (PTY 21/21); this is shell routing in `bin/vs` / the leg's `cli_entry`. The single most visible divergence on the surface. |
| P2 | `clj` vs `clojure` two-command split; rlwrap line editing via `clj` | `clj` = `clojure` + external rlwrap (C1 §1.2–1.3); no JLine in stock (C1 §1.4) | One command, no editing; docs prescribe `rlwrap cohost` — matches `clojure`, not `clj` (C2 #32) | One command; the REPL carries a native in-wasm line editor + history (C3 §1) | **(d)** — the two-command split exists in stock only to bolt on rlwrap. `vs` answers the *intent* natively (editor + history in `vs-repl`). No second command is created. |
| P3 | Overall grammar: clj-opts (`-S*`, `-P`, `-J`, `-A`) precede exactly one exec-opt (`-M`/`-X`/`-T`/absent) | C1 §1.5 | FAITHFUL grammar on native hosts via `bin/cohost` `parse-args` (C2 §1) | No grammar: verbs + five dash-verbs; everything else `-`-shaped is refused (C3 §0) | **(c)** — the leg grows the clj grammar as a front layer over its verb set: parse clj-opts + one exec mode, dispatch to (b)-owned semantics below. VS-native verbs (`compile`, `test`, `mesh`, `src`, …) keep their grammar untouched. |
| P4 | `-h` / `--help` / `-?` | Prints help, exits (0 per 1.9-era script; current docs don't state the code — C1 §3.9, §7.2) | DIVERGENT — cohost's own usage text, exits **2** (C2 #18) | Native: full verb usage, exit 0 (C3 §1) | **(a)** — answered; `vs` is closer to stock than cohost here (exit 0). Rider: once P3 lands, help text must document the clj surface too — a (c) text update riding P3, not a separate gap. |
| P5 | `--version` | Prints the **CLI** version (C1 §1.9) | ABSENT natively (C2 #17) | Native: prints `vs 0.0.1` — the **package** version (C3 §1) | **(a)** — answered, divergence named: the string is the vs package version, not a CLI/language version. If a Clojure-version answer is ever wanted for the `:clj` surface it comes from the sister's booted core (`"1.12.0"`), via (b). |
| P6 | Exit codes | **Essentially undocumented at current versions** (C1 §7 — only 1.9.0-script evidence: help 0, invalid option / missing Java 1). The operative de-facto table is cohost's, validated SAME against the real CLI by `bb cli:check` | FAITHFUL to the de-facto table: uncaught → 1, `(System/exit n)` → n, bad option/target/host → 2, resolution failure → 1 (C2 #25) | Own deliberate table: 0 relayed, 1 trip/test-fail, 2 usage/unknown, 3 artifact absent, 4 wasmtime absent, 65/66/75/77 artifact-contract codes, 134 trap, 143 INT/TERM (C3 §1) | **(c)** — for clj-shaped invocations, `vs` adopts cohost's measured table (uncaught 1, bad option 2 — `vs` already exits 2 there; the work is the error/trip paths). VS-native verbs keep the vs table (65/66/75/77 are artifact-contract codes with no clj analogue). The standard is cohost's *measured* table, since stock docs specify none. |

### B. The `-S*` family (tools.deps front-end)

| # | Surface | Stock `clj` | Cohost | `vs` today | Disposition |
|---|---|---|---|---|---|
| P7 | `-Sdescribe` | Prints env + parse info as EDN; exists but undocumented-leaning in current docs (C1 §2.1) | DIVERGENT — delegated to real `clojure` on every target; REFUSED (exit 1) without it (C2 #2) | ABSENT (C3 §1) | **(c)** — the data describes the *vs* runtime (versions, cache dirs, artifact, leg state); there is no external CLI to delegate vs's own description to. Shell prints a describe EDN whose key shape mirrors stock's (`:version`, `:config-files`, …). |
| P8 | `-Sdeps <edn|file>` | Extra deps source, last in merge; file form since 1.12.0.1530 (C1 §2.2–2.3) | FAITHFUL — forwarded verbatim into the resolution command (C2 #3) | ABSENT — the CLI resolves nothing (C3 §1) | **(b)** — resolver family (see P35): parity = cohost's delegation design. `-Sdeps` is an input to that resolver; the mechanism (real-CLI resolution, argmap read) is cohost's `bin/cohost` `resolve-deps`, the reference implementation vs consumes. |
| P9 | `-Sverbose` | Prints env/path info used by the CLI (C1 §2.4) | **STUB** — parsed into `:verbose?`, never read; the working switch is env `COHOST_VERBOSE` (C2 #4) | ABSENT (C3 §1) | **(b)** — fix the stub in cohost first (wire `:verbose?` to the boot-report path the env var drives, `src/cohost/cli.cljc`); vs inherits the behavior through the resolver/boot family. A stub that silently no-ops is the one outcome parity must not copy. |
| P10 | `-Stree` | Prints the dependency tree (C1 §2.5) | ABSENT natively; works only by `:jvm` delegation (C2 #5) | ABSENT (C3 §1) | **(b)** — resolver family: the tree is a view of the delegated basis (`-X:deps tree` is stock's own fuller form, P32). Cohost gains a native answer or the delegation is made explicit in the output; vs consumes the same. |
| P11 | `-Scp <cp>` | Use the supplied classpath; skip computation (C1 §2.6) | ABSENT as a user flag (only jolt's internal launch uses the spelling) (C2 #6) | ABSENT (C3 §1) | **(d)** — `vs` computes no classpath in the clj sense; there is nothing for a supplied classpath to replace. What vs answers instead: library composition is namespace-driven (`lib_chain`, `VS_LIB_ROOTS`) and the REPL's classpath comes from the project's deps.edn (P35). |
| P12 | `-Spath` | Computes + prints the classpath, exits (C1 §2.7) | DIVERGENT by design — prints **source roots**: jars → extracted-sources dirs under `~/.cache/cohost/deps/`, clojure jar omitted; `cli:check` defines SAME exactly so (C2 #7) | ABSENT (C3 §1) | **(b)** — cohost's divergence *is* the parity definition for a source-consuming runtime: the sister consumes roots, not jars. `vs -Spath` prints source roots per cohost's `roots-of` semantics. |
| P13 | `-Sthreads <n>` | Threads for dep expansion (C1 §2.8) | FAITHFUL — forwarded verbatim into resolution; dropped only on the no-`clojure` jolt resolver path (C2 #8) | ABSENT (C3 §1) | **(b)** — resolver family: a forwarded knob of the delegated resolver, exactly as cohost forwards it. |
| P14 | `-Sforce` | Marks cached classpath stale, recomputes (C1 §2.9) | FAITHFUL — forwarded in `:resolve` (C2 #9) | ABSENT (C3 §1) | **(b)** — resolver family (forwarded). Note: vs's own artifact caches are content-keyed, so the vs-native surface needs no force; this row is purely the delegated resolver's cache. |
| P15 | `-Spom` | **Legacy/removed** from current help; replaced by `-X:deps mvn-pom` (C1 §2.10) | ABSENT (C2 #10) | ABSENT (C3 §1) | **(d)** — stock itself retired the flag. The live capability is P32's `mvn-pom` program, which arrives by delegation if ever needed; pom generation is a JVM-tooling act with no vs-native meaning. |
| P16 | `-Srepro` | Omits the user deps.edn (C1 §2.11) | FAITHFUL — forwarded; on champaca/jolt-resolver legs it is unconditionally in effect (C2 #11) | ABSENT (C3 §1) | **(b)** — resolver family: forwarded like cohost's; the REPL classpath builder (P35) honors it identically (user deps skipped). |
| P17 | `-Strace` | Writes `trace.edn` tracing dep expansion (C1 §2.14) | Not censused (not in C2's seed; no evidence either way at the pin) | ABSENT (C3 §1) | **(b)** — resolver family, lowest priority in it. Provenance note: cohost's state is UNMEASURED; the spec records the gap as vs-side + a cohost census debt, not a cohost verdict. |
| P18 | `-Sdeps-file` | **DOES NOT EXIST in stock** — a deps.clj (borkdude) extra; stock equivalent is `-Sdeps <file>` (C1 §2.12) | — | Refused as unknown option | **(d)** — correction row: parity must NOT implement it. Anyone scripting against deps.clj's extra gets stock's answer via P8's file form. |
| P19 | `-Shelp` | **DOES NOT EXIST as a stock flag**; help is `--help`/`-h`/`-?` (C1 §2.13) | — | Refused as unknown option | **(d)** — correction row, same as P18. |

### C. The `-M` family (clojure.main)

| # | Surface | Stock `clj` | Cohost | `vs` today | Disposition |
|---|---|---|---|---|---|
| P20 | `-M -e` / `--eval` | Eval init-opt; non-nil values printed; composes in order (C1 §3.2) | FAITHFUL (C2 #12) | PARTIAL — native `vs -e` exists (bb-style, final nil unprinted) but the `-M` spelling is refused (C3 §1) | **(c)** — accept the `-M -e` spelling in the leg and map it onto the native eval path for VS code. For `:clj` code the same spelling executes in the sister via cohost's FAITHFUL `-e` — that path is Phase-3-sequenced (§5), the spelling acceptance is not. |
| P21 | `-M -i` / `--init` | Load file/resource before the main-opt (C1 §3.3) | FAITHFUL (C2 #13) | PARTIAL — no `-i` flag; scoped equivalents only (`VS_REPL_ATTACH=1` stdin-after-program; session `load-file`) (C3 §1) | **(c)** — the leg loads the init file into the same engine/session before `-e`/main runs. The pieces exist (load-file in session, attach mode in the leg); the flag is shell work. |
| P22 | `-M -m` / `--main` | Calls `ns/-main` with remaining args as strings (C1 §3.4) | FAITHFUL — `run-main!`, missing `-main` throws by name (C2 #14) | ABSENT — execution is by file only; no main-ns concept (C3 §1) | **(b)** — main-namespace execution *is* cohost `cli.cljc`'s `run-main!`; inside VS it runs in the sister. Sequenced behind Phase 3 (§5): the vs command needs a route to a booted sister to answer it. |
| P23 | `-M -r` / `--repl` (explicit) | REPL after inits (C1 §3.5) | FAITHFUL (C2 #15) | PARTIAL — `vs --repl` refused; note the trap: `vs compile --repl` exists and means "bake the eval engine into the artifact" (C3 §1) | **(c)** — the explicit flag routes to the same REPL as P1. The spec records the `--repl` compile-mode collision explicitly: top-level `--repl` = start a REPL (stock meaning wins at the top level); the compile verb keeps its flag (different grammar position, no conflict once P3's grammar separates verb space from exec-mode space). |
| P24 | `--report <file\|stderr\|none>` | Init-opt since Clojure 1.10.1; overrides `clojure.main.report` (C1 §3.8) | ABSENT as a flag — mechanism exists as env `COHOST_MAIN_REPORT`, default `file` (C2 #16) | ABSENT — no report-file mechanism; errors to stderr (C3 §1) | **(b)** — give cohost's existing mechanism its flag form in `cli.cljc`/`bin/cohost` (the env var proves the plumbing); vs's `:clj` errors inherit it through the sister. VS-native error formats (P36) stay as they are — `--report` governs the clj-shaped surface. |
| P25 | `-J<opt>` | Prefixes a JVM option for the user program (C1 §3.11) | DIVERGENT — parsed and silently **dropped** off-JVM (C2 #19) | ABSENT — refused by name, exit 2 (C3 §1) | **(d)** — there is no JVM in vs's path (Node → bash → wasmtime); there is nothing to prefix. What vs answers instead: wasmtime/env knobs (`WASMTIME_BIN`, `VS_INLINING`, …). Parity note: vs's refuse-by-name is the honest behavior; cohost's silent swallow is the divergence not to copy. |
| P26 | `-P` (prepare) | Full expansion + download + cache, no execution (C1 §3.12) | FAITHFUL — resolves + extracts, exits; native wording differs, function identical (C2 #20) | ABSENT (C3 §1) | **(b)** — resolver family: prepare is the delegated resolver + cohost's extraction step, exactly cohost's `-P` arm. |
| P27 | Script execution `clojure -M script.clj` / bare path | Runs the script file; args after it are the script's (C1 §3.6) | FAITHFUL via `-m`/path main-opts on native hosts (C2 #14–15 substrate) | PARTIAL — `.vs` files native and primary; `.clj` refused: "vs run takes a .vs file", exit 2 (C3 §1) | **(b)** — running Clojure *source* is the sister's whole charter: a `.clj` path routes to the TeaVM body (stock core.clj booted via the cohost adapter — proven in-body by sister Lane A/F work), not to a new vs interpreter. Phase-3-sequenced (§5). The `.vs` half is (a) and stays. |
| P28 | Program arguments → `*command-line-args*` | Remaining args bound as a seq of strings; passed to `-main` (C1 §3.13) | FAITHFUL — set before inits run (C2 #13) | **Refused**: a second program argument dies exit 2 — the artifact protocol is last-arg-is-source; no `*command-line-args*` exists (C3 §0/§1) | **(c)** — the deepest shell gap: the leg + artifact argv protocol grows an args channel so scripts and `-m` mains receive args. Pure vs-local machinery (the caveat class names exactly this), sized L. Every script-parity row depends on it. |
| P29 | `--` separator | CLI level: stop parsing dep options, pass the rest to clojure.main (C1 §3.14, man-page evidence) | Not separately censused; rides cohost's main-args handling | None (C3 §1) | **(c)** — rides P3's grammar: after `--`, tokens are program args (feeding P28's channel). |
| P30 | `-` (stdin script) | Main-opt: run a script read from stdin (C1 §3.7) | Not separately censused | PARTIAL-adjacent — `VS_REPL_ATTACH` reads stdin forms after program forms; no stdin-script main-opt (C3 §1) | **(c)** — small: with P3's grammar, `-` as main-opt reads the script from stdin into the engine. |

### D. `-X` / `-T` / `-A` / deps machinery

| # | Surface | Stock `clj` | Cohost | `vs` today | Disposition |
|---|---|---|---|---|---|
| P31 | `-X` exec functions | Fn takes one map; merge order alias `:exec-args` → kpath pairs → trailing kv-map; `:ns-default`/`:ns-aliases` resolution; unqualified-without-default is an error (C1 §4) | FAITHFUL — full `clojure.run.exec` semantics re-implemented (C2 #21) | ABSENT (C3 §1) | **(b)** — the implementation already exists: cohost's exec port in `cli.cljc`. Inside VS it executes through the sister (a lib's exec fn is `:clj` code) → Phase-3-sequenced; the arg-merge/resolution semantics are cohost's to keep faithful, not vs's to re-derive. |
| P32 | `-X:deps` built-in programs (`list`, `tree`, `aliases`, `help/doc`, `help/dir`, `mvn-pom`, `mvn-install`, `find-versions`, `prep`, `basis`, `git-resolve-tags`) | Stock's own tool programs on the `:deps` alias (C1 §5.12–5.21) | Program level UNMEASURED in C2; the machinery that would run them (delegated basis + exec) exists, and on the `:jvm`/`:clj` leg they are the real CLI's (C2 §1 framing) | ABSENT (C3 §1) | **(b)** — these are resolver-family programs: they run against the delegated basis. Cohost-side census debt (program-by-program verdicts) is recorded in §6; the disposition stands because every route to them runs through cohost's resolver/exec machinery. |
| P33 | `-T` tools (incl. `-Ttools install/list/remove`, `-Tname`) | Tool mode: project classpath excluded; entry fn must be on the command line (C1 §5) | DIVERGENT — never native: delegated to real `clojure` on every target (+ cohost's template lib merged into `-Sdeps`); REFUSED exit 1 without `clojure` (C2 #22) | ABSENT (C3 §1) | **(b)** — cohost's answer *is* delegation, and it is the right shape for vs too: outside the embedding, `vs -T…` delegates like cohost; inside the embedding there is no external `-T` (the sister is not a tool host). The template-injection divergence is cohost's own and does not transfer. |
| P34 | `-A` alias composition + merge rules (merge/concat/replace key classes) | C1 §6.1–6.13 | FAITHFUL — merge replicates the CLI; undeclared aliases warn as tools.deps does; argmap normally from the real basis (C2 #23) | ABSENT — no alias system (C3 §1) | **(b)** — resolver family: aliases are inputs to the delegated basis; cohost's `combine-aliases` is the fallback implementation and the fidelity reference. |
| P35 | deps.edn resolution, source order (root → user → project → `-Sdeps`), basis construction + exposure (`clojure.java.basis`) | C1 §6.3–6.8 | DIVERGENT by design — resolution delegated to real `clojure -Sverbose -Spath`; basis read only for `:argmap`, never exposed; classpath → source roots; language pinned to vendored 1.12.0 whatever deps.edn names (C2 #24) | PARTIAL — the CLI resolves nothing; the REPL alone builds a classpath from a project's deps.edn (`:paths`, `:local/root`, pre-fetched gitlibs only — **never fetches**, unfetched git dep is named in the error) (C3 §1) | **(b)** — the parity design is cohost's: delegate resolution, consume roots + argmap. Two named divergences to close or explicitly accept in cohost's design, not in a vs fork of it: (i) fetch policy — cohost's resolver fetches via the real CLI; the vs REPL refuses to fetch; (ii) basis exposure — stock programs can read the basis; neither cohost nor vs exposes it today. |

### E. Debugging surface (summary — chapter in §3)

| # | Surface | Stock `clj` | Cohost | `vs` today | Disposition |
|---|---|---|---|---|---|
| P36 | Error headlines + triage (`Syntax error … at (file:line:col).`, `Execution error (Class) at fn (file:line).`, 8 phases) | C1 §8.1–8.8 | DIVERGENT — format ported; named divergences: `cohost-` report prefix, empty `:trace` on traceless hosts, root-cause trace with core-frame-skip, frame-name rewrite in display only (C2 #26) | Native own formats: leg `X` rows / `RUN-TRIP form k`, source-mapped trap frames; REPL prose `Execution error:` + `at` frames (C3 §1) | **(b)** — for the clj-shaped surface the report language is cohost's port; its four named divergences are the fix list in `src/cohost/cli.cljc`. VS-native formats are vs's own surface and stay. |
| P37 | Report file: EDN `{:clojure.main/message :clojure.main/triage :clojure.main/trace}` + `Full report at:` | C1 §8.5–8.6 | Same shape, `cohost-<millis>-<n>.edn` name (C2 #26) | ABSENT — no report files (C3 §1) | **(b)** — rides P24: the file exists in cohost today; the flag + the vs-side surfacing of the path are the work. |
| P38 | `*e` (and `*1`/`*2`/`*3`) | REPL vars; `*e` = last exception, results rotate (C1 §8.9) | FAITHFUL (C2 #27) | Native in REPL/nREPL sessions; rotation identical in shape (C3 §1) | **(a)** — answered on both sides of the house. Scoping matches stock: one-shot eval has no session, hence no `*e`, anywhere. |
| P39 | `clojure.repl/pst` | Prints `*e`'s trace (or a given exception's) (C1 §8.10) | FAITHFUL — stock pst over the adapter's `:ex-trace` (C2 #28) | PARTIAL — no `pst`; traces print automatically at the throw (C3 §1) | **(b)** — in the sister, pst arrives with cohost's vendored `clojure.repl` over `:ex-trace` (already FAITHFUL in cohost). Rider (c): bind the *name* `pst` in the vs REPL session to the already-printed trace machinery — cheap, and users will type it. |
| P40 | Socket REPL (`-Dclojure.server.*`, `clojure.core.server/repl`) | JVM-init property or `start-server`; `:port`/`:accept` required (C1 §8.11–8.12) | ABSENT — vendored stock tree has no `core/server.clj`; the `-J-D…` route is closed because `-J` is dropped (C2 #29) | ABSENT — no socket REPL; the only TCP server is the nREPL host (C3 §1) | **(b)** — the port belongs in cohost: vendor `clojure.core.server` into the stock tree + a start path through the adapter (the trace/report plumbing it needs already exists). Rider (c): a vs-side launch spelling on the `vs-nrepl` host pattern, since in VS the socket lives host-side by architecture. |
| P41 | prepl / io-prepl | Structured REPL, one `:ret` per eval, `:out`/`:err`/`:tap` tags (C1 §8.12) | ABSENT (C2 #30) | ABSENT — the structured niche is held by nREPL replies (C3 §1) | **(b)** — rides P40's port (prepl lives in `clojure.core.server`). Lower priority than P40: vs's structured-output story (nREPL) is already stronger than stock's; prepl parity matters for tooling that speaks prepl specifically. |
| P42 | Spec explain output (`… did not conform to spec.`, per-problem lines, `:clojure.error/spec`) | C1 §8.13 | DIVERGENT — spec *data* faithful (explain-data rides the report), rendered **explain text not ported**: the cause prints instead (C2 #31) | ABSENT — no spec surface reachable from CLI/REPL (C3 §1) | **(b)** — the single named unported piece in cohost's error stack: port the explain rendering in `cli.cljc`'s `ex-str`. Small, self-contained, high user visibility. |
| P43 | REPL prompt, accumulation, editing, history | Prompt `<ns>=> `, greeting, plain reader; editing only via `clj`'s rlwrap (C1 §8.15) | DIVERGENT — protocol faithful (banner, prompt, `complete?` accumulation), zero editing/history (C2 #32) | Native: ns prompt, in-wasm editor, history file, balanced multi-line (C3 §1) | **(a)** — vs's REPL meets stock `clojure`'s protocol and exceeds its editing (matches `clj`'s intent without rlwrap). |
| P44 | nREPL server + editor jack-in | **Not stock** — external tooling; stock's own answers are the socket REPL/prepl (C1 §8.11–8.12) | Explicitly not part of cohost (C2 #29) | Native: `vs/repl/vs-nrepl`, 12 ops advertised (`clone close complete completions describe eval info interrupt load-file lookup ls-sessions stdin`), wire-proven incl. independent clients (C3 §3) | **(a)** — answered beyond stock. Standing caveat, named not buried: Calva jack-in is **simulated byte-for-byte from Calva 2.0.600 source, never verified inside VS Code** (CALVA.md says so itself); cider-nrepl extras (`classpath`, `analyze-last-stacktrace`, `test-var-query`, …) are absent and degrade cleanly via `describe`. Closing the caveat is a verification task, not a build task. |
| P45 | Ctrl-C / interrupt semantics | SIGINT kills the JVM; the session is gone | (Host-process semantics; not a cohost surface row) | Native, by ruling: kill the engine, replay the input journal into a fresh engine, session rebuilt; side effects re-run — the accepted cost. Idle C-c edits the line (C3 §1/§3) | **(d)** — a designed divergence, strictly more capable than stock's lose-everything semantics. What vs answers instead is the rebuild protocol; its cost (side-effect replay) is recorded in REPL-DECISIONS ruling 2 and TRANSCRIPT.md, not hidden. |
| P46 | `user.clj` auto-load at startup | Loaded from classpath before main executes (C1 §8.15) | UNMEASURED (not in C2's seed) | UNMEASURED (not in C3's seed; no evidence of a user.clj load in the REPL session record) | **(c)** — recorded as a presumed-small shell/session gap with a census debt on both sides (§6): if parity wants it, the vs REPL session loads `user.clj` from its P35 classpath at session start. Do not treat as verified-absent. |

**Disposition totals (46 rows): (a) 5** — P4, P5, P38, P43, P44 ·
**(b) 23** — P8–P10, P12–P14, P16, P17, P22, P24, P26, P27, P31–P37,
P39–P42 · **(c) 11** — P1, P3, P6, P7, P20, P21, P23, P28–P30, P46 ·
**(d) 7** — P2, P11, P15, P18, P19, P25, P45.

**The (b) block decomposes into three workstreams**, which is how it
should be staffed: the **resolver family** (P8, P12–P14, P16, P26, P34,
P35, + P10/P17/P32 as its views/programs — adopt cohost's delegated
resolution wholesale), the **execution family** (P22, P27, P31 — cohost's
`cli.cljc` main/exec ports, reachable from `vs` only via the sister),
and the **debugging family** (P24, P36, P37, P39–P42 — §3). The (c)
block is one workstream: the leg's grammar + args channel (P3, P28
first; P1/P20/P21/P23/P29/P30 ride it), plus P6/P7/P46 as small
independents.

## 3. The debugging chapter

John's directive names debugging separately ("all the debugging features
should work"), so it gets a verdict of its own.

**Cohost's debug seam is real, named, and gated — and its PASS evidence
is stale.** In-tree it is "the debug seam": `doc/debug-seam-research.md`
(a 16-feature audit), `doc/debug-seam-impl-plan.md` (units U1–U8),
`doc/guide/11-debugging.md`, and the gate `bb debug-seam:check
<jvm|jank>` — 14 numbered checks with quoted evidence (C2 §5). Its
design is the right one for parity: *no new commands* — stock `pst`,
`clojure.stacktrace`, `.getStackTrace`, `*1/*2/*3/*e` all fed by one
data source, the host adapter's `:ex-trace`, elided at the data layer so
every consumer sees the same clean trace. But guide 11's PASS table was
measured **2026-11-05 on the collated `muse/debug-seam` tree
(be95bb2)**, not at the current main pin; C2's verdicts rest on the code
present at the pin (the U1/U2/U5 machinery is in `cli.cljc`), not on a
re-run gate. **First debugging action in the spec: re-run
`bb debug-seam:check` at cohost main and re-bank the table** — a
verification task that precedes any claim that cohost "replicates them
all" at the current pin.

**What's actually missing, concentrated in three places** (all (b)):

1. **Spec explain rendering** (P42) — the one piece cohost's own docs
   name as unported: explain-*data* is faithful and rides the report
   file, but the rendered text is replaced by the bare cause. Every
   spec-failing macro call in a user's face is this row.
2. **The `--report` flag** (P24/P37) — the mechanism exists
   (`COHOST_MAIN_REPORT`, report EDN in the clojure.main shape); only
   the flag form is missing. Cheapest row in the chapter.
3. **`clojure.core.server`** (P40/P41) — the vendored stock tree omits
   it, so socket REPL and prepl are absent together, and the stock
   `-J-Dclojure.server.*` route is closed by cohost's `-J` drop. This
   is the chapter's only real port.

Plus one cohost doc defect found by the census: guide 02's error text
("names its class and message, not where it was thrown, and writes no
report file") is **stale against cohost's own code at the pin** (C2 §6)
— the U1 work superseded it; the guide, not the code, is wrong.

**VS's native debugging is a different, partly stronger dialect.**
Source-mapped trap backtraces (frames re-printed through the program's
source map with macro provenance), always-printed interpreted call
stacks in the REPL (which is why `pst` was never missed — P39), bounded
ex-data printing, the nREPL wire surface (P44), and rebuild-on-interrupt
(P45). None of it speaks clojure.main's report language (`Syntax error …
at (…)`, triage phases, report EDN) — nor should the *native* surface
start to; parity binds the **clj-shaped** surface (the sister's), which
is cohost's port. The debugging verdict is therefore: **the interactive
debugging story is at or past stock on both sides of the house; the
*programmatic/report* story (explain text, --report, socket/prepl) is
three cohost work items away; and the seam's gate must be re-run at the
current pin before any of it is claimed verified.**

## 4. What `vs` answers that `clj` doesn't (for completeness)

Parity is a floor, not a ceiling. The leg's native verb set (C3 §1
bonus) — `compile` (AOT to wasm, validation by default), `count`,
`test` (PASS/FAIL/WALLED over `test/**/*.vs`), `mesh`, `detranspile`,
`dwarf`, `edit` (Veil), `inspect`, `src`/`src!` (sixteen structural
subcommands), `-q` — has no clj counterpart and is untouched by this
spec. Likewise the REPL engine baked into artifacts (`vs compile
--repl`) and the sister's own existence are vs-side capabilities stock
has no rows for.

## 5. Sequencing against the sister-seat phases

Reference points (sister IMPL-PLAN): **Phase 2** = the one-thread
binding (`call-async`/`await` landed; body rework + one-pump harness +
closing measurement in flight under Lane E2). **Phase 3** = VS leg
table `{:clj {:body :teavm :load :lazy}}`, Tier-B reader route hook,
miss-path escalation, sister invoke-member service + handle registry.
**Phase 4** = lazy state model (`:unloaded → :loading → :resident`),
instantiate-on-first-sister-call through the pump, snapshot boot +
manifest check. **R1** (reflection widening) bounds the sister's
reflective reach — currently the named-package set (Lane G in flight).

**Independent of the sister phases — can be staffed now:**
- All (c) shell rows: P3 grammar, P28 args channel, P1/P23 REPL
  routing, P20/P21 spellings for VS code, P29/P30, P6 exit alignment,
  P7 describe, P46. None of these needs the sister to exist.
- The (b) debugging family (P42, P24/P37, P40/P41) and the (b)
  resolver-family *cohost-side* work (P9 stub fix, P10/P17 native
  answers): these are cohost work on public main under the marriage
  rule, valuable to every cohost host, and they reach `vs` by
  re-vendor whenever the sister path opens.
- The debug-seam gate re-run at the current cohost pin (§3).

**Blocked on Phase 2's completion:** nothing in the table is *built*
on Phase 2 directly, but every sister-executed row's **interactive**
quality (a REPL-grade `:clj` eval from inside VS) presumes the
one-pump binding; batch-shaped rows (script, `-e`, `-m`) can tolerate
the process-harness shape longer. Treat Phase 2 as the quality gate,
not the existence gate, for §5's next class.

**Blocked on Phase 3 (leg table + reader hook + invoke service):**
P22 (`-m` on `:clj` code from `vs`), P27 (`.clj` script execution from
`vs`), P31 (`-X` on clj libs from `vs`), P20's `:clj` half, P39's
sister half, and P36/P37 *as experienced from a `vs` invocation* (the
report language exists in cohost; the vs→sister error path that would
surface it does not). Also bounded here: P35's basis exposure inside
the embedding.

**Blocked on Phase 4 (lazy load):** the *cost shape* of every
Phase-3 row — without lazy instantiation, each sister-dependent `vs`
invocation pays a full sister boot, which for `-e`-sized work is the
difference between parity-on-paper and parity-in-practice. Snapshot
boot (Lane F's deferred route (b), Phase 4's L-3) is the cold-start
mitigation. Spec position: Phase-3 rows may land before Phase 4, but
no sister-dependent row is declared *parity-complete* until its
cold-start cost is measured under the lazy model.

**Bounded by R1:** rows that execute arbitrary clj/jvm library code in
the sister (P22, P27, P31) inherit the reflection ceiling: the
named-package set is the sister's reflective reach until the widening
moves. A lib living entirely on the shimmed surface never wakes the
sister at all (John's shim-boundary rule) — those rows are unaffected;
the ceiling binds only the unshimmed remainder.

## 6. Corrections and census debts (claims that died or narrowed)

Under the phantom-defect doctrine, these are banked as corrections,
each naming its discriminator:

1. **"`-Sdeps-file` / `-Shelp` are clj flags" — DIED.** Absent from the
   CLI reference, the man page, and the releases changelog (C1 §2.12–
   2.13); they are deps.clj extras. Removed from the parity target
   (P18/P19).
2. **"`-Spom` is a live flag" — DIED.** Removed from current help;
   `-X:deps mvn-pom` is the live form (C1 §2.10).
3. **"Stock exit codes are specified" — DIED.** Current official docs
   specify almost no numeric codes (C1 §7). The parity standard is
   cohost's cli:check-measured table (P6).
4. **"The VS REPL is branch work at a pin" (goal record framing) —
   DIED.** `40dd4ddbd` was the branch's *base*; `claude/vs-repl` is
   0-ahead/8780-behind main — fully merged, present in main's tree
   (C3 §3).
5. **"The nREPL server carries 10 ops" (goal record) — NARROWED.**
   12 op names landed (`lookup` + `completions` alias added); describe
   advertises all 12 (C3 §3).
6. **"Calva jack-in works" — NARROWED to simulated.** Byte-for-byte
   replay of Calva 2.0.600's requests; never run inside VS Code
   (P44 caveat).
7. **"Cohost guide 02 describes its error behavior" — DIED.** Stale
   against cohost's own code at the pin (C2 §6); guide 11 + `doc/CLI.md`
   agree with the code.
8. **"JLine is part of the stock CLI's REPL" — DIED** (C1 §1.4).
   Stock line editing is `clj`'s external rlwrap only.
9. **Census debts recorded, not resolved:** cohost `-Strace` (P17),
   cohost `-X:deps` program-level verdicts (P32), `user.clj` on both
   cohost and vs (P46), `-X` with neither cmdline fn nor `:exec-fn`
   (stock error behavior undocumented, C1 §9). Each is marked
   UNMEASURED at its row rather than silently verdicted.

## 7. Acceptance shape — the parity harness (described, not built)

Following the two precedents cohost already has — `bb cli:check`
(SAME/ABSENT/DIFF per case against the real `clojure`) and
`bb debug-seam:check` (numbered checks with quoted evidence) — the
parity harness is **one invocation battery, three runners**:

- **Battery:** ~30 canonical invocations covering every table row at
  least once: each `-S*` mode against a fixture project; `-M` with
  `-e`/`-i`/`-m`/`-r`(scripted stdin)/script-path/`-`; `-X` with alias
  fn, cmdline fn, kpath pairs, trailing map; `-Ttools list` + an
  installed toy tool; `-A` compositions; bare invocation; `--help`;
  `--version`; deliberate failures (unresolved symbol, divide-by-zero,
  spec-failing macro call, throwing `-main`, throwing exec fn) for the
  debugging rows; REPL scripted sessions (eval, error, `*e`, `pst`,
  completion probe); socket-REPL connect where supported.
- **Runners:** stock `clojure` (reference; version pinned in the run
  manifest), `cohost` per native host, `vs`. Each run records stdout,
  stderr, exit code, and any report file, under a manifest naming all
  three pins — a run without pins is not evidence.
- **Normalization:** temp paths, report-file names (`clojure-…` vs
  `cohost-…` prefixes), timestamps/millis, version strings, and
  host-specific frame spellings are normalized by named rules; every
  normalization is part of the harness, not an edit after the fact.
- **Verdicts per row:** SAME / DIFF-named (the diff text is the
  deliverable) / ABSENT / N-A-by-spec (must cite the (d) row).
  The gate: **no row moves SAME → DIFF between runs without a named
  cause in the run record** — parity regressions are defects with
  provenance, per the standing doctrine.
- **Where it lives when built:** the battery is a manifest-fed driver
  (standing harness rules: one driver, manifest = the invocation list
  + expected verdicts per runner; miniature = the 6-case cli:check
  subset run locally first; resume by hash). Expected home: cohost's
  `dev/` beside `cli:check` for the cohost runners, with the vs runner
  driven from the teavm-c1 jobs tree — decided at build time, not here.

## 8. Provenance

Every stock row: Census 1 (official docs only; no live CLI exists on
this box — nothing in C1 is claimed from execution). Every cohost row:
Census 2 at `51684c4222f5`, fetched fresh via the GitHub API; the one
evidence class resting on pre-pin measurement is flagged where it
occurs (debug-seam PASS table, §3). Every vs row: Census 3 at
atom.broker main `163cb656cf03`, teavm-c1 `57c523ed1422`, with the
sister-wiring claims cross-read against the sister lanes' banked
records (Lanes A/B/E2/F). Dispositions and sequencing are this spec's
judgments on that evidence; where evidence ran out, the row says
UNMEASURED instead of guessing.
