# ValueScript: finish the seven parked items — implementation plan and three dispatches
Written Mon Dec 7 2026, 2:20 PM ET by eve-release (planning only: no repo changed, nothing pushed, no job started).
Files: `PLAN.md` (this), `agent-A.md`, `agent-B.md`, `agent-C.md` (each a self-contained prompt John pastes as-is).
Tags: VERIFIED = read from git / ran a read-only command today (2:00–2:20 PM ET); NOTES = from the task notes, not re-derived;
NOT VERIFIED = could not confirm. The task bodies ER-16/14/13/12/10/7/11 were not available to me verbatim; the state below is
re-derived from the repo, `docs/` and memory, so anything attributed only to "the notes" is marked.

## 1. Goal
Finish the seven parked items without more branch juggling: every finished piece reaches `main` (John, 2026-12-07: landed = main,
normal merge, no force, packs and pins valid), perf work follows John's rulings (no blanket thread-safety vetoes; whole-form escape
analysis enables fast paths per form; zero-copy views until a sink for bytes), and each user-visible claim is verified on John's Mac
cold-cache before anyone says "fixed".

## 2. Current state per item (re-derived)
Main is NOT where the dispatch brief says. `origin/main` = `8062c6b678` (pushed 2:08 PM ET today by "grok AB seat": pin.h darwin -> CI
run 47873985733 pack `a38f592ec17`, linux -> `coord/engine-native-linux dc14365008a`, both packs of `bbcb40f327f`, key
`dcc1e17d29594d57`; `check-pin.sh origin/main` -> OK, VERIFIED). It is `6d9f089554` + 167 commits (the maintenance landing: records for five
libraries, base 0.9.5, release 0.9.5.5 deltas, 9,347 files differ from 6d9f). `claude/amazing-dijkstra-uj6ahi` is still `6d9f089554`.
The launch-cost patch `e4b1f5f06b` is NOT on main (VERIFIED); it touches `toolchain/cc-wasm/cc-wasm-boot.c` (in the key) and
`src/engine/aot/vs-aot.c` (engine file), so it needs packs of the NEW key: the CI run 47882910544 started 12:47 PM was built from the
old base and cannot be pinned to this main.

| item | state at main 8062c6b678 | local-only work (where) |
|---|---|---|
| ER-16 whole-form escape analysis | steps a/b ON main (VERIFIED ancestors): `c8de6ee77c` `09541726d1` `1c34f97fec` `077bbf7b33` `a5d029d199` `490b643a54` `512e4674ed`; the q-mb7 pin is held open (carried loop did not fire on probe pair, 51,199 allocs). Step c (trace, TRY, case, declare fix) NOT on main | `esc-local` 6 commits `1a5af736a6 ea2d6ef83b f410290ccb b47deae58c 6bdb59ff7d` (+merge `4143dd778f`), `esc-trial` (5, `9f83a98122`) — repo `/workspace/image-runner-spike/vs`, worktree `/workspace/image-runner-spike/vs-esc`. No remote has them. Probe pairs gone |
| P5 seal | prototype pushed `perfc/p5-seal c620bb48be`; port NOT on main | `p5-local 21e0b315d7` = `c9633ab63d` + `b010429910` (+docs). `/scratch-esc` deleted (VERIFIED: ls fails); branch tips survive in the repo's `.git` (VERIFIED); P5 pair and baseline job gone |
| P4 data stack | `perfc/p4-scopes` pushed (`86f36b412c`; `5e63cc7b3c` is an ancestor); the landing work NOT on main | `p4-local c7d552a658` = `24a9824c41` + `e6ab4753ad` + P4-scopes §5 (never built). John ruled the arena allowed 7:13 PM Dec 6 |
| ER-13 hot spots + ModI/ModC | `src/engine/emit-c/modc-vs/{README.md,modi.vs}` on main (3,212/3,212 byte-identical; speed 186.7 s wasmtime / 257.0 s native vs Java 454 ms; profile: scope close 25%, vswap! 17–20%, values-equal 11%). Name-string `=` chains still in core.vs (VERIFIED present). `values-equal` is the KERNEL row `prog:values-equal` (VERIFIED: program_runtime.vs f597) | modc README work is on main (`8ce31a1eb6` is an ancestor). ModC port: not started (NOTES) |
| ER-12 image-runner | report `docs/image-runner-REPORT.md` + tools on main; static merge `b812a5dc73`, blocker 4 `12dcbce12d` on main. Unit 1 NOT done: no kernel source defines `ThreadUnsafeLoadScratch` (VERIFIED). Loader fixes (naming, arity, leaf relocation) only as scratch patch text in `docs/image-runner/b4/` | none unpushed that I can find |
| ER-14 binary migration | `docs/binary-migration-STATUS.md` + zero-copy archaeology `9c8da065b5` on main; V1 fixed, V3 builder/quadratic copy/eve.bin view arm OPEN and kernel-blocked | none |
| ER-10 first-run native vs | `claude/vs-first-run-native` tip `ed74bdf584` is an ANCESTOR of main (VERIFIED, ahead 0); R8 first run, Bazel engine targets (`ab4c19f6f2`), and fetched engine packs are on main | none. Open: the doc's Gate (fresh clone, no cc, `-e` twice <= 50 ms; Mac by John), unpinned hosts, ER-NE-3 |
| ER-7 run-cache key | `441f393f17` on main; one reading outstanding: `run_cache_key_test` on the NATIVE front (NOTES; no native receipt in tree: NOT VERIFIED) | none |
| ER-11 scoreboard | `7b6df7bfb4` on main (VERIFIED): `test/perf/scoreboard/{scoreboard.vs, prim_rows.clj, lever_rows.clj}`. Harness was verified Dec 4 (17/17); not re-run on today's main | none |
| ER-15 loader fix + receipt | loader fix scoped inside ER-12 (above). Refreeze fix `a0f5a53f4b` has the same patch-id as landed `5174a8692d` (VERIFIED): nothing to land. No unpushed receipt commit found (receipts `8502a45061`, `17a4014604`, `7ab6206482` are on main) | n/a |
Local-only commits that exist ONLY on the box (all in `/workspace/image-runner-spike/vs/.git`; losing it loses them): esc-local/esc-trial (ESC step c),
p5-local, p4-local, land-er19 `4d60cbcd69` + land-er20 `e4b1f5f06b` (launch-cost; worktree /var/tmp/vs-main is on land-er20), er18-no-system-compile
(`0cc659b44a`, `8c737c5adc`; equivalents landed as `9e3d98805f`/`cf9a720884`: NOT VERIFIED same patch). BACKUP FIRST (section 7).

## 3. The split (and why)
- **A — compiler perf**: ER-16 (ESC step c onto main, whole-form coverage, P5 seal source, P4 held), ER-13 hot spots (name-string chains, `values-equal`
  reject fast paths, eve handle equality as a patch), modi.vs rewrite + byte-identical gate, then ModC in `.vs`. Why together: ModI is ESC's benchmark ("whole
  modi slice"); A needs one same-day scoreboard baseline (from C).
- **B — loader/kernel landing + bytes**: ER-12/ER-15 loader fix, unit 1, K-1 (the ONE kernel landing: B's rows + A's P5/values-equal + ER-14's builder row), the
  new-body proof, units 2–7, then ER-14's kernel-blocked rows (builder, quadratic `binary`, eve.bin views). Why: John's 2026-12-06 ruling that the protected kernel set
  lands as one kernel landing; ER-14 waits on that same pair. ModI/ModC goes with **A** (not B): it is perf work gated by ESC and needs no loader; B only consumes the loader
  contract. If A saturates, ModC moves to C (D10).
- **C — build/release hygiene + Mac verification seat**: key tooling/audit (D2, D3), ER-10 gate, ER-7 native reading, ER-11 harness + baseline, the Mac cold-cache
  receipts, the ER-15 receipt question, and (optional) ER-14's library rows that need no kernel. Why: it is the lightest agent and the only one that must be on the Mac.
- **Integrator = eve-release** (the dispatching bot; D13 if John prefers another): batches key-touching branches into scheduled windows, builds both packs, pins, runs
  `git push origin HEAD:main`. Not C, because C is a verification seat that should be independent of the lander.

## 4. Cross-agent rules the plan settles
1. One writer to main (integrator). Agents land on `disp-1207/<a|b|c>-*` branches and append a READY line to their own file on branch `disp-1207/ready`
   (`A.md B.md C.md`; `INTEGRATOR.md` is the integrator's). Branch off current `origin/main`, merge main (never rebase pushed work).
2. The key: any change under `records/ src/vs/ test/ (incl. test/perf/) bin/ scripts/ vendor/ toolchain/ (except engine-prebuilt) bazel/` or any of the 18 files in
   `engine-sources.h` stales BOTH packs (key function VERIFIED in `check-pin.sh`; PIN.md's "records-only never moves the pin" is contradicted by it: D3).
   Docs-only changes (`docs/ bench/ specs/ spike/ release/ src/engine/` rest, `toolchain/engine-prebuilt/`, top-level `*.md`) are free. Darwin pack ~88 min on CI + linux on
   the box + the fresh-clone gate: so at most ONE key-touching main push per window, windows announced in `INTEGRATOR.md` with a freeze time.
3. Kernel changes (protected set) go in ONE pair per window (K-1, K-2): B composes `disp-1207/k1`, merges A's kernel branches, builds the pair once. Rows appended last, no index moves.
4. Heavy jobs: `flock /workspace/image-runner-spike/heavy.lock`; `df -h` and `df -i` first; at most half of the free space (13 GB free at 2:15 PM ET, 90% used, 1.9 M
   inodes free — the brief said 19 GB), `uptime` first (load1 7.8 at 2:14 PM). Agents on the Mac request heavy builds as `JOB` lines; the integrator runs them on the box.
5. Never delete without John's yes; never force-push, no PRs, no tags, never `--no-verify`; never write `claude/brave-davinci-qpb4s4` or `lane-m/davinci-rebase-pair1-mac`.
6. Fix at the producer, two same-way failures = stop and report; find existing work in git history first; VERIFIED/NOT VERIFIED tags; times ET.
7. A behavior is "fixed" only after C's cold-cache Mac receipt for the window that carries it.

## 5. Dependency order and integration schedule (proposal; the integrator confirms each window in INTEGRATOR.md)
Pack cost per window ~3–4 h wall (darwin 88 min CI, linux build, gate). Kernel pair K ~1 h (`landing-kernel` price ~41 min last recorded) + tests.
| window | freeze (ET) | contents | packs |
|---|---|---|---|
| W0 (in flight) | now | merge `e4b1f5f06b` onto `8062c6b678` (launch-cost memo, macOS unwind fix) | rebuild both packs, pin, land. (The 12:47 PM darwin run was of the old key; NOT VERIFIED whether reusable: it is not for key `dcc1e17d29594d57`.) Agents: setup, reading, A1/B1 source, C1–C4 |
| W1 Tue Dec 8 | 8:00 AM | A1 ESC step c + A2 (analyzer, one probe pair); B unit 7/10/11 (vs-build); C: `key-touch.sh` (docs-class), C3/C4 receipts, and the new key function IF John says yes to D2/D3 (put the key-function change in THIS window: it stales packs by itself) | rebuild both; land ~2 PM |
| K-1 cut-off | Tue 8:00 PM | all kernel SOURCE for K-1: B1 (unit 1, `ses_wrec`, loaders), B4a/b (builder, linear `binary`), A3 (P5), A4a (`values-equal` rejects) | — |
| W2 Wed Dec 9 | pair built by ~11 AM | K-1 pair + tests (A's P5 §4 list, binary tests, ARM-CHECK/UNRESOLVED-CALLEES clean), B3 new-body proof (box + Mac) | rebuild both; land by night; C5 Mac receipt Thu AM |
| W3 Fri Dec 11 | Thu 8 PM | B units 2–6 (6 is an ENGINE edit), A4b/A5 (core chains, modi rewrite + gate), C6 library rows, A2 residue | rebuild both |
| K-2 / W4 Mon Dec 14 | Fri 8 PM | B4c/d (eve.bin view arm, V3 host bytes, V6 toolchain files incl. a front-seed rebuild if John accepts the cost), A6 ModC, P4 (only if D1 = go) | rebuild both |
Order constraints: A1 before A2/A5; A3 and B1 both before K-1; K-1 pair before B3, A3's tests, A4a's profile; C4's same-day baseline before any A/B "before/after"; W0 before everything
(they all branch from the post-W0 main). Unit 8 waits on D4; unit 9 on units 2–6.

## 6. Decisions only John can make
- **D1 P4 data-stack arena.** The 7:13 PM Dec 6 ruling already ALLOWS it for ESC-proven-local temporaries. What is open (my reading of P4-scopes §5; I did not see the original "option 1 vs 2"
  wording): (1) land the kernel region + rows (source exists, `24a9824c41`/`e6ab4753ad`) into K-1 now, unused until frame lowering; or (2) hold all P4 until P5 + ESC step c are measured on the scoreboard, then
  start frame lowering (one pair per step). I recommend (2): K-1 is already large and P4 has no consumer yet.
- **D2** drop `test/perf/` from the source key (it stales packs for harness edits; it cannot affect any packed object). **D3** the bigger lever: `records/` and `src/vs/` are in the key, so every harvest moves it
  while PIN.md says it does not; C audits and proposes a precise key (the pack's own inputs). Either change moves the key function and costs one full pack rebuild; lands in W1 if yes.
- **D4** restore the S4 harness (`bench/perfc/fuse_rows.vs` from `ebbdac9e7`) into `test/perf/` (image-runner unit 8; blocks the go/no-go to retire link/land for records-only releases).
- **D5** is ER-NE-3 (committed per-platform prebuilts) still wanted now that fetched engine packs exist? and is a Bazel `:vs-up` first-run gate wanted (heavy; box only)? **D11** priority of packs for linux-aarch64, darwin-x86_64,
  windows-x86_64 (unpinned, VERIFIED), and whether the CI `macos-15` darwin build satisfies "the Mac binary is built only on a Mac, with the Mac's own SDK".
- **D6** delete scratch to buy room: `/workspace/er8-26794c` (9.1 GB, clean checkout at 3cdc3696e75) and `/var/tmp/er19` (6.8 GB) — frees ~16 GB; nothing is deleted without your yes.
- **D7** where A, B, C run. My recommendation: A and B on the box, one probe pair at a time in a shared dir, serialized by heavy.lock (the box cannot hold three agents' pairs in 6.5 GB); C on your Mac, verification only, capped. **D8** keep pushing
  `claude/amazing-dijkstra-uj6ahi` too (it is 167 behind main; docs/procedure.md says main only; I recommend main only).
- **D9** where eve-family producer edits (handle equality, eve.bin views, make-bytes) land: SeniorCareMarket/eve main, johnmn3/atom.broker `release/eve-0.9.3.2`, or a vendored mint only. **D10** ModC port: A (default) or C. **D12** modi.vs speed bar (proposed first bar: native 3,212-record batch <= 30 s vs 257 s; Java is 0.454 s). **D13** integrator = eve-release (default).
- Not asked: S4 restore is D4; "records/ and src/vs in the key" is D3.

## 7. Before you dispatch (integrator actions; each needs your go because they push to your repo)
1. Back up the local-only series as new branches (no force; new refs only): `git -C /workspace/image-runner-spike/vs push origin esc-local:disp-1207/a-esc-local esc-trial:disp-1207/a-esc-trial p5-local:disp-1207/a-p5-local p4-local:disp-1207/a-p4-local land-er20:disp-1207/i-launch-cost`.
2. Create `disp-1207/ready` with empty `A.md B.md C.md INTEGRATOR.md`.
3. Land W0 (launch-cost on the new main + packs). Agents may start reading and local source work now; they hand off only against the post-W0 main.
4. Answer D7 (where each runs), D2/D3 (so C knows whether to prepare the key edit), D6.
Environment each agent needs: A — JDK 21, wasmtime 45.0.1, `vs-embed` (src/term/hosts/c/build), native launcher, the dev image of pair 919a8118a56dc79c (`vs build --dev-image`), box + heavy.lock. B — the same plus workerd 1.20261203.1 (image-runner-spike/tools), node 24, endive jit, box.
C — John's Mac: git, a fresh clone dir, network to johnmn3/valuescript and SeniorCareMarket/valuescript pack mirrors for `bin/vs` fetch (no `gh` needed); on the box for C3/C4. `gh` auth for the SeniorCareMarket mirror CI is the integrator's (NOT VERIFIED on the box today).

## 8. Done criteria per item
- **ER-16**: `VS_ESC_TRACE=1` shows the carried loop firing on q-mb7; the q-mb7 pin falls from 51,199 to its pinned count, q-vdot reads 344 / 6,250 twice; try/case loop tails lose their CAS; the refusal fixtures still keep their cells; P5 §4 tests pass on the K-1 pair and the six WALLED ones are classified against the shipped pair; on main after W1/W2 with a C5 Mac receipt. P4: only if D1.
- **ER-13**: `values-equal` share on the 60-record modi native profile falls from 11% (report the new share); name chains replaced where on a runtime path; modi.vs rewrite byte-identical to Java ModI on all three sets (wasmtime + native) and faster (first bar D12); ModC `.c` identical on the 206-file sample, then a real tier compile.
- **ER-12/15**: `M bind refused 0` on core.manifest; the six §2m rows reproduced in-tree on the K-1 pair and on the Mac from a fresh clone; units 2–7 each with its bar; all on main.
- **ER-14**: builder row + linear `binary`/`binary--&`; eve.bin view arm; V3 host bytes not copied on the interop edge; each with a failing-then-passing test and a statement of the remaining sink; V6 toolchain files after a front seed decision.
- **ER-10**: the Gate on a Mac fresh clone (`-e '(+ 1 2 3)'` twice -> 6, second <= 50 ms) and on Linux; D5/D11 answered; no third-party compiler remnants (`rg zig`); ER-NE-3 retired or built.
- **ER-7**: `run_cache_key_test` pass/fail count read on the native front, with the builder-isolation A/B; receipt in `docs/receipts/`.
- **ER-11**: harness 17/17 + prim_rows DONE on today's main; same-day geomean (native, wasmtime) with uptime lines; pointer added to PERF-SCOREBOARD.md.
- **Launch cost (parent's, W0)**: fresh clone on the Mac, new darwin pack: compiled `-e` of fib 25 ~20 ms, no `cc-wasm-boot`/`wasmtime` in the process poll.

## 9. Things in the task notes that the repo contradicts (found while re-deriving)
1. `main` is `8062c6b678` (pushed 2:08 PM ET), not `6d9f089554`; amazing-dijkstra is 167 behind; `e4b1f5f06b` is not on main; packs now pin key `dcc1e17d29594d57`.
2. ER-10's "branch posted ready Dec 1, never merged" — the branch is an ancestor of main; R8 first run, Bazel engine targets and fetched packs landed.
3. `1b7440c805` is an EVE commit (SeniorCareMarket/eve main, Dec 1 3:14 PM), not `perfc/view-spike`; it is absent from the valuescript object store (VERIFIED: cat-file fails).
4. `a0f5a53f4b` and `5174a8692d` are the same patch (identical patch-id); "refreeze fix landed via 5174a8692d" holds.
5. No unpushed ER-15 receipt commit exists in the repo I can see; the receipts the brief names are on main.
6. ESC steps a/b (incl. the carried loop and collection-cell handoff) ARE on main; only step c is local. P5 and P4 landing work are local; their pushed prototypes are older.
7. `values-equal` is a kernel row, so ER-13's reject fast paths cannot ride the fast loop.
8. PIN.md ("records-only change never moves the pin") vs `check-pin.sh` (records/ is in the key).
9. Disk: 13 GB free, not 19 GB; `/scratch-esc` (pairs, worktrees) is gone; worktrees listed `prunable`.
10. `docs/procedure.md` says land on `main` only; the parent's rule also pushes `claude/amazing-dijkstra-uj6ahi` (now behind).
NOT VERIFIED: any merge/conflict outcome (I predicted conflicts from file overlap only: analyzer.vs, program_runtime.vs, core.vs, two docs); that the er18 commits equal their landed twins; the original task bodies; gh auth on the box; whether any pair exists anywhere for ESC step c / P5.
