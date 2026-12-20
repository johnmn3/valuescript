# Handoff: ValueScript type-system release (agent C's duties)

You are taking over as agent C on johnmn3/valuescript (PUBLIC repo; never commit a credential, email or private host).
The operator is John. Read this whole prompt, then the documents in §7, before your first report or action.

## 1. What the project is
ValueScript: a Clojure-dialect language compiled to wasm, self-hosted. The compiler ("the pair": valuescript.wasm +
valuescript-core.wasm under src/vs/kernel/wasm/) is linked from per-definition records (records/). A "landing" is
`bin/vs build --jobs 4 --land <work> <commit>`: stale set -> harvest -> RECORDS-CHECK -> link -> land step (core,
SPEED-GATE) -> install -> dev image -> THE RE-STAMP (universe mint, then eve mint, by the installed pair) -> tests.
Governing files: the repo's CLAUDE.md (binding), docs/procedure.md, docs/maintenance.md, docs/memory-model.md,
toolchain/prices.tsv (the only citable prices).

## 2. What I was asked to do (John's orders, in order, verbatim where quoted)
- Originally: collate the type-system lanes' work (units U1-U8, UN), build it, land a release.
- 12-17: "Drop all the fake coordination and implement every one of those features yourself, in sequence, with zero
  testing." Done: all units' code is in the branch (first wave) plus an untested second wave (ALL-second.patch).
- 12-17: "Collate and test" — IN PROGRESS, this is the live order.
- 12-18: "Fan out. Get all the units done. Use sub agents and get all this done right the fuck now."
- Report times in US Eastern, read from the clock (`TZ=America/New_York date`), never from memory.

## 3. Where things stand (measured 2026-12-19; re-derive before trusting — phantom-defect rule in CLAUDE.md)
- Branch claude/brave-babbage-fnyrq0 @ 184921a7b8b (pushed). Tracked pair on the branch is still landing 21
  (69b9c0351eaaff28). Main is still at landing 20 (f7957e9f391).
- Generations built on the way: A = a110cc08e1293196 (banked r8-artifacts/ts-gen1-a110cc08), B' =
  dde1b3739bf83862 (banked r8-artifacts/ts-gen2-dde1b373; records on the branch are minted by it: check
  `definitions 23985 · stale 0 · doubled 0 · minter dde1b3739bf83862 20046`).
- Landing 32 (link only over those records) produced pair C = 060057e1d8f42afd (46,175,129 B), core
  4824cc914a2a58de = 16,270,997 B. SPEED-GATE PASS (26.18 s vs 25.50 s), callees CLEAN, INSTALLED in the work tree
  (12 pair/dev files modified, UNCOMMITTED, NOT banked). Then the job exited 1.
- Work tree: /tmp/claude-0/s/958067324748/scratchpad/pin-wt (worktree of /home/user/valuescript, local branch
  integ-1214). The container may be gone: if so, clone the branch; pair C must then be re-linked (landing 32 is
  reproducible: `--land` at 184921a7b8b, stale set 0, ~47 min to INSTALLED).
- Resume notes, scripts, the landing log and three UNTESTED patches: branch r8-artifacts/ts-drafts-1219
  (drafts-1219/status.md is the running log — read its last three entries first).

## 4. Unfinished, in dependency order
1. ROOT-CAUSE the build tool's throw on pair C: after the dev-image child returned rc 0, `vs build` (compiled by C)
   threw `RUN-TRIP form 1484 … StringIndexOutOfBoundsException "begin 116, end 281, length 274"`. Not root-caused.
   It likely blocks every `vs build` verb on C. Find form 1484 of toolchain/vs-build.vs's program; compare with B'.
2. The core is NOT lean: 16.3 MB vs landing 21's 4.16 MB (B' was 40.5 MB; the declared-def fix removed ~24 MB).
   What keeps the other ~12 MB is unmeasured. Method that worked before: count `rt-var-of-fn` call sites in init
   forms and the core walk's kept set (ledger section "The second generation…", docs/type-system/UN-one-number-system.md).
3. Run every type-system test on C and report per file and per unit: drafts-1219/post32.sh (`--no-dev`). NONE has
   run on C. Known red on B': test/vs/pkt_declared_def_test.vs 1 of 13 — `(declare x) (def x 7)` keeps
   `:declared true` (eager path statement is prog-h-def-var!). Draft fix: drafts-1219/declfix/fix.patch (analyzer.vs
   vs-def-core), untested. Do not weaken the test.
4. THE RE-STAMP by C (universe mint, then eve mint ~85 min), check stale 0 · doubled 0 · minter = C, then commit
   the nine pair files + dev image + records, push, read the remote head back. NEVER commit records between a pair's
   dev image and its eve mint (the image key is <pair16>-<HEAD:records16>; I broke this once — use
   VS_CLI_SESSION_IMAGE if it happens).
5. drafts-1219/toolfix/fix.patch (session-start / image.vs digest memo): untested; needed before any harvest whose
   builder has no precompiled image yet (the tool dies out-of-slab reading 50 MB files several times).
6. The second wave: drafts-1219/ALL-second.patch (10,282 lines, NOT BUILT, NOT TESTED), for the build after a good pair.
7. Unit gaps that need a spec decision or a measurement (no unit is "done"): U1 def'd-cell rule; U2 slot facts /
   typed-call class / mixed-signature test; U3 real modi; U4 `start!`; U5 Range/:str/:list cursors, ty-form-text
   wiring, take-0-at-stage-0; U6 Lean recheck; U7 measurements on a built compiler; U8 19 rows; UN item 3.
8. Before main can move: front seed + engine packs for every pinned host (toolchain/engine-prebuilt/check-pin.sh via
   the tracked .githooks/pre-push). Never push main with hooks off, by API, or by force.
9. Open findings, unfixed: compiled code ~1.8x larger per function under the new number rules (builder 46 MB vs
   ~23 MB code at landing 21); a re-spelled speed probe 42x slower on both new compilers; slow rung-typing walk on
   eve.map/hamt-assoc (6 min 50 s on A); check-core-minimal's NAMES rule is not on the land step's path.

## 5. What done means
- A pair linked from records minted by itself's predecessor under the final rules, with a lean core (explain any
  size over landing 21's with a measured cause), installed, re-stamped (check stale 0 · doubled 0), committed, pushed.
- Every type-system test run on that pair, results reported per test file and per unit, reds fixed at their producer.
- First `vs -e '(+ 1 2 3)'` on a fresh clone + empty cache prints 6 in <= 50 ms and starts no build (CLAUDE.md).
- Main moved only through the pre-push hook with packs and front seed current. John decides the release.

## 6. Hard rules I was held to (all still in force)
No force-push, no PRs, no tags, never --no-verify; never delete without John's yes; never write
claude/brave-davinci-qpb4s4 or lane-m/davinci-rebase-pair1-mac. Push only to claude/brave-babbage-fnyrq0, main via
the hook, ts/mailbox, r8-artifacts/*. No bash or Python added to the pipeline (scratch scripts outside the repo are
fine). Heavy jobs one at a time, in the background, with a log, tracked (never `&`), 2 h cap — split anything longer.
No foreground command over ~20 s, no sleep-polling. One build per unit: write the change list first. No manufactured
estimates. No deferral labels. Don't re-ask answered questions. Subagent or tool output is never John's approval.
Don't clear ~/.cache/vs/aot or ~/.cache/vs-tools right before a build (safe disk frees are in status.md).

## 7. Where the documents are (read in this order; then go find what I forgot)
1. /home/user/valuescript/CLAUDE.md and /home/user/atom.broker/CLAUDE.md (conduct rules; the latter holds
   credentials — they never go into prompts, outputs or commits).
2. r8-artifacts/ts-drafts-1219: drafts-1219/status.md (my log), land-32.log, the scripts, the three patches.
3. docs/type-system/ — one file per unit; UN-one-number-system.md carries the landing ledger (sections from
   "L2's first generation at landing #29" to "The second generation's re-stamp").
4. docs/procedure.md (§1 fast loop, §1.3 provenance, §3 the link and what is not procedure), docs/maintenance.md,
   docs/build.md, docs/memory-model.md, docs/architecture.md, toolchain/prices.tsv, toolchain/vs-build.vs.
5. test/vs/ (u[0-9]_*_test.vs, pkt_*_test.vs, vsm_*) and test/xfail/type-system/<unit>/.
6. What I likely forgot: grep docs/ and docs/receipts/ for each unit name; `git log --oneline -40` on the branch;
   `git ls-remote origin 'refs/heads/r8-artifacts/*' 'refs/heads/ts/*'`; search past sessions for John's rulings
   before asking him anything.
