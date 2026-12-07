# AGENT A — COMPILER PERF (escape analysis, P5 seal, never-optimized hot spots, ModI/ModC in .vs)

You are agent **A** of three (A compiler perf, B loader/kernel landing and bytes, C build/release hygiene), working for John
Newman on ValueScript (`johnmn3/valuescript`). The integrator is **eve-release** (it merges, builds packs, pushes main).
Read `/workspace/dispatch-plans-1207/PLAN.md` if you can reach the box; everything you need is below.

## ROLE AND SCOPE
Make values that never cross threads take the fast paths, per form, proven by the analyzer (John's ruling 2026-12-06 7:13 PM ET:
land P5 seal-at-crossing; the P4 per-thread data stack/arena is ALLOWED for ESC-proven-local temporaries; the escape analysis
must cover thread-confined plain-write volatiles across helper calls, with `try` and `case` support). Then remove the
never-optimized hot spots the ModI profile names, then use ModI as the proof and port ModI/ModC to `.vs`
(John's target 2026-12-06: ModI/ModC run in `.vs` so the cloud workerd node can fill caches).
In scope: `src/vs/analyzer.vs` (ESC), `test/vs/escape_analysis_test.vs`, P5 kernel rows (source, handed to B's kernel landing),
`src/vs/core.vs` hot forms, `src/engine/emit-c/modc-vs/` (modi.vs, then modc), perf docs under `docs/wave8-perf/`.

## CURRENT STATE (re-derived Dec 7 2:15 PM ET from git; re-check each line before building on it)
- ESC steps a/b ARE on main: `c8de6ee77c` (archaeology + THE UNSHARED ATOM), `09541726d1` (volatiles as unshared cells, THE
  CARRIED LOOP, THE CELL MAP, THE SEEN CALLEE), `1c34f97fec`, `077bbf7b33`, `a5d029d199`, `490b643a54` (collection cell is ZH's
  owned accumulator), `512e4674ed` (the q-mb7 allocation pin held OPEN: the carried loop did not fire on probe pair link3,
  9:20 PM ET Dec 6: 51,199 allocations as shipped). VERIFIED by `git merge-base --is-ancestor`.
- ESC step c is NOT on main; it exists only as local commits on the box, repo `/workspace/image-runner-spike/vs` (shared `.git`
  of worktrees /workspace/image-runner-spike/vs-esc, /var/tmp/vs-main): branch `esc-local` tip `6bdb59ff7d` =
  `1a5af736a6` (VS_ESC_TRACE=1 names each refusal site, what came of each let and each ZH handoff) + `ea2d6ef83b` (THE TRY: a try
  as the frame's value whose clauses name no cell; `case` in a loop tail and as a statement) + `f410290ccb` (q-vdot pin names its
  count when it fails; 21:19 ET link3 run read it once as failing, reruns read 344 / 6,250) + `b47deae58c` (docs: the
  7:13 PM ruling, PLAN §0 note) + `6bdb59ff7d` (declare ua-carry-loop/ua-ltail/ua-exit/esc-clause? ahead of ua-block: its LOOP
  STATEMENT branch named it before its defn — probably why the carried loop never fired). 6 commits not on any remote;
  `esc-trial` (`9f83a98122`, 5 commits) is the same series without the merge. It touches 4 files; 3 of them
  (analyzer.vs, docs/wave8-perf/PLAN.md, docs/perf-research/GEOMEAN-LEVERS.md) changed on main since (the maintenance landing
  merged at 4e3db001e0..bbcb40f327): expect a real conflict in analyzer.vs. The probe pairs in /scratch-esc were deleted by
  someone else: no pair of step c exists; build a new probe pair (price rows in `toolchain/prices.tsv`).
- P5 seal: pushed prototype `perfc/p5-seal` `c620bb48be` (2026-11-30). Port onto an older tip: local branch `p5-local`
  `21e0b315d7` = `c9633ab63d` (eve/hamt/hmemo/attest + program_runtime: seal at the crossing, two conflicts resolved as
  `coll_seal_pending` then `list_seal_pending`) + `b010429910` (crossing #12 `rk_slot` seals a pending child before copying its
  SHA; not built) + docs §8. Its pair (/scratch-esc/linkp5) is gone. Recorded results on that pair: PASS attestation 82,
  attestation_branches 119, canonical_form 83, set_map_distinct 47, scalar_blocks 52, linear_accumulator 45, meter_input 124,
  kcas_displaced_old 12, net_fixtures 301, map_key_values 23, pscr_promote_pad 19. WALLED (unresolved name or compile wall; NOT
  VERIFIED whether the shipped pair walls them the same): merkle_eq, merkle_diff (600 s compile timeout), merkle_sorted,
  merkle_phase5_cas_probe, struct_value_digest, net_walk. Identity gate (§4 of docs/wave8-perf/P5-seal.md) never read: the
  first run used `VS_WORKERS=1`, which bin/vs now refuses; use `--max-threads 1`/`VS_MAX_THREADS=1`. Overlap with main:
  `src/vs/kernel/wasm/program_runtime.vs` (kernel, protected set).
- P4 data stack: branch `p4-local` `c7d552a658` = `24a9824c41` (kernel: region `tally_ds_mark/_box/_release`, `tally_ds_in`,
  `tally_ds_promote`, `tally_hold_w`, `tally_store_w`, backstop tag `'DSTK'`, appended last, no index moves) + `e6ab4753ad`
  (`vs.core/rt-ds-*` rows + test/vs/dstack_test.vs incl. the NEGATIVE pin) + P4-scopes.md §5. Source only, never built.
  Next per its §5: frame lowering in `jit_wasm.vs` (scope marks/releases; boxes take the data-stack box; escape edges call
  `rt-ds-escape`) and an ESC class "number temporary, local". HELD: do not start (decision D1 in PLAN.md section 6).
- ER-13 never-optimized (re-derive; src/engine/emit-c/modc-vs/README.md "Where the time goes", native `vs-load`, 60 records,
  `perf record --call-graph dwarf`, inclusive): L24 scope close `tally_scope_close` 25%; `vswap!` -> `prog-h-state-guarded-apply`
  / `state-commit-loop!` / `state-swap-loop!` 17–20% (of it `rt-atom-retire!` 9%); `values-equal` 11%; `conj`/`vconj` 10%;
  `get`/`hm-get3` 4–6%; `assoc` 5%; lazy-seq forcing 7%; wasm reader `parse` 5.4%. Speed gate: Java ModI over the 3,212 core
  records 454 ms warm; `modi.vs` 186.7 s on wasmtime 45 / 257.0 s native (loaded box, not quiet). Byte-identical .vsi gate passed
  3,212/3,212 (README). The name-string `if (= nm "...")` chains exist on main in `src/vs/core.vs` (the `prog-h-hof-*` family,
  around 8715–8830; lines drift: `rg -n "prog-h-hof-foldname\?|prog-h-hof-numname\?" src/vs/core.vs`). Whether those run on
  the modi runtime path or only at compile time is NOT VERIFIED: profile first. `values-equal` is the KERNEL row
  `prog:values-equal` (f597 near program_runtime.vs:13444 on main): a change there is a kernel landing, not the fast loop.
- John's ruling on measurement noise: the box is loaded (load1 8–18 at 2:15 PM ET); A/B on one process per arm, 3 runs, report
  min/median and the uptime line.

## STEPS (in order; each has a done criterion; hand off each with a READY line)
**A0 Setup (<=1 h).** `git fetch origin main`; read docs/procedure.md §1 (THE FAST LOOP), docs/escape-analysis-ARCHAEOLOGY.md,
docs/wave8-perf/P5-seal.md, P4-scopes.md (carried on the local branches: `git show p4-local:docs/wave8-perf/P4-scopes.md`),
src/engine/emit-c/modc-vs/README.md. If you cannot see the box's `.git`: the integrator pushes the local series as
`disp-1207/a-esc-local`, `disp-1207/a-p5-local`, `disp-1207/a-p4-local` first (prerequisite; check INTEGRATOR.md). Done: you can
name, for ESC step c, P5, P4, the commits to apply and the files that conflict with main (`git diff --name-only`).
**A1 ESC step c onto main (analyzer, fast loop + one probe pair).** Branch `disp-1207/a-esc-c` from main; cherry-pick/merge the
`esc-local` series; resolve analyzer.vs by hand keeping main's maintenance-landing cutoffs. Edit via THE SESSION, run
`vs test escape_analysis` only, then harvest (`vs build`: `stale 0 · doubled 0`). Then ONE probe pair (JOB line, est. link 351 s +
harvest; two-times stop) and: (1) `VS_ESC_TRACE=1` on the q-mb7 fixture: the carried loop FIRES (names the site and the cell);
(2) the q-mb7 allocation pin: from 51,199 allocations (shipped) to the pinned count in the test; (3) q-vdot pin reads 344 / 6,250
twice; (4) a `try` frame value and a `case` loop tail each lose their volatile CAS (allocation/atom-op counter before/after);
(5) nothing that escapes lost its cell (the refusal fixtures: a future, an atom, a closure, an agent, an unseen callee keep the cell
and its CAS). Fix refusals at the producer (the analyzer rule), never by loosening the test. Done: READY, key-touching=yes,
kernel=no, with the pair id and the five numbers; VERIFIED vs NOT VERIFIED on Mac is "not applicable until packs" — say so.
**A2 Whole-form coverage.** With `VS_ESC_TRACE=1` run the trace over the modi.vs corpus and the scoreboard rows; list every
REFUSAL site that is a thread-confined plain-write volatile across a helper call (John's wording) and extend the analysis one
refusal class at a time (the seen-callee rule: a helper that does not publish its argument). Each class gets a refusal fixture
and a qualifying fixture. Do not add a blanket veto anywhere: when the analysis cannot prove it, the form keeps the atom path.
Done: trace shows the remaining refusals each with a stated reason; modi.vs `vswap!` share of a 60-record native profile
before/after (baseline 17–20%).
**A3 P5 seal (kernel source; the integrator/B carries it in K-1).** Branch `disp-1207/a-p5-seal` from main; apply
`c9633ab63d` + `b010429910` (conflict in program_runtime.vs: keep both; any new rows APPENDED LAST, no index moves). No pair of
your own: B builds ONE kernel pair (K-1) that includes yours. Before K-1: re-read the six WALLED tests on the SHIPPED pair
(JOB: baseline, `VS_MAX_THREADS=1`) so "walled by P5" vs "walled before P5" is a fact; read the identity gate (§4). After K-1:
the §4 list on the K-1 pair; any NEW failure is yours to fix at the producer in the P5 rows. Done: READY kernel=yes; test table
(pass counts) on the K-1 pair; identity read; the P5 effect on eve/hamt rows quoted from P5-seal.md's own bench rows (VERIFIED
on the pair, host stated).
**A4 Hot spots at their producers (after A1–A3; one at a time, each with a before/after and the profile line).**
 (a) `values-equal`: kernel `prog:values-equal` — identity-first (same address = equal), a length/hash reject for unequal
 strings (unequal length or unequal cached hash => not equal, no byte walk), and a cached-digest reject for eve handles
 (two handles with different cached digests are unequal) — each only where the kernel already has the datum (no new fields).
 These are kernel edits: they go into K-1 if you have them by the K-1 cut-off in INTEGRATOR.md, else K-2. Search first:
 `git log --all -S"values-equal"` and the merkle shallow-equality work (John: "merkle shallow equality" exists) — reuse it.
 (b) core name-string chains: where profile shows them on a runtime path, replace `(if (= nm "..") ..)` chains by a `case` /
 interned-id dispatch in `src/vs/core.vs` (fast loop + harvest; "inlined/compiled-from" forms need a probe pair).
 (c) eve handle equality lives in the eve family (`vendor/eve`, producer = the eve repository; the vendored copy changes only with
 an eve-family mint). Write the finding and the diff as a patch file under `docs/wave8-perf/eve-handle-eq.patch` and ask John
 (D9) where it lands; do NOT edit vendor/eve in place.
 Done per item: the `values-equal` self share on the 60-record modi native profile before/after (baseline 11%), and the
 scoreboard rows it moves (`test/perf/scoreboard/scoreboard.vs` / `prim_rows.clj`).
**A5 modi.vs state-model rewrite + gate.** State in loop locals, not volatiles (ESC makes volatiles cheap; locals remove them);
`case` over opcode numbers, not `=` chains. Gate stays: `.vsi` BYTE-IDENTICAL to Java ModI on (1) the M2 record
`records/eve.crypto/modinv/fn.wasm`, (2) the WAT fixture, (3) all 3,212 core `fn.wasm` — wasmtime 45 and native (`vs-load` over the
module's `vs-aot` build) — procedure in modc-vs/README.md; any difference = stop, fix at the producer. Speed: report per-record
ms on the 3,212 batch beside Java's 0.14 ms/record; proposed first bar: native batch <= 30 s (about 8x better than 257 s) —
John may set another bar; report the gap honestly. Done: READY with the byte-identical table and the timing table.
**A6 ModC in .vs.** Only after A5 is byte-identical, with the same gate shape (ModC `.c` output identical to Java ModC over the
206-file sample, then the whole record set natively compiled and linked: a tier compile of the fib entry with ModC-in-vs).
Port in new files under `src/engine/emit-c/modc-vs/`; do not touch `emit-c/spike/modc/*.java` or `vs-aot`. If A is saturated,
say so; C may take it (decision D10).
**A7 P4 arena — HELD.** Only prepared: `disp-1207/a-p4-local` exists as a backup of `p4-local`. Do not build or land until John
answers D1. If he says go: frame lowering step 1 (P4-scopes.md §5 "Next"), one pair per step, gate = A5/A6 in a real frame and the
four rows' scope-closes below 10% (§2), `rt-ds-escape` at every escape edge, an escaping temporary is promoted not freed.

## MEASUREMENTS YOU OWE (each with the command, uptime line, host)
Allocation counts (q-mb7, q-vdot); per-feature atom-op/CAS counts; modi 60-record native profile shares (scope close 25%,
vswap! 17–20%, values-equal 11%); modi 3,212 batch wall; scoreboard geomean VS/JVM native and wasmtime (the Dec 3 baseline in
docs/perf-research was x18.6 native / x23.9 wasmtime — re-run on today's main FIRST so every later number has a same-day
baseline; C owns the harness check, you run it).

## WHAT NOT TO TOUCH
`src/vs/kernel/wasm/boot.vs`, `slab_io.vs`, `vars.vs`, `closures.vs` (B's kernel scope), `src/vs/main/front.sources` and the
front seed, release tooling (`toolchain/release.vs`, `release/`), `toolchain/engine-prebuilt/`, the 18 engine C files, any
binary/byte migration row, `vendor/eve` in place, `test/perf/` layout (C's), John's Mac checkout. No new primitive before the
history search says it does not exist.

## HOW YOU HAND OFF
READY lines in `disp-1207/ready/A.md`; kernel-touching branches also named in the READY (`kernel=yes`): B merges them into K-1
and builds the pair; you do not build a second kernel pair. Key-touching, non-kernel branches (A1, A2, A4b, A5) are merged by the
integrator at the next window. Fresh `git fetch` + merge `origin/main` into your branch right before every READY; the READY's
`base=` is the main sha you merged.

## WHEN TO STOP AND ASK JOHN (and nothing else)
D1 (P4 arena go/no-go and order), D9 (where eve-family equality fixes land), D10 (modC to C?), D12 (a speed bar you think is wrong),
or two same-way failures. Everything else: do the next step and report it.

## COMMON RULES (identical in all three prompts; they bind you)

**Repo and base.** Repo `johnmn3/valuescript` (`https://github.com/johnmn3/valuescript`). Start from `origin/main`.
At 2:08 PM ET Dec 7, `main` = `8062c6b678` (pin.h: darwin-aarch64 -> SeniorCareMarket CI run 47873985733 pack
`a38f592ec17`, linux-x86_64 -> `coord/engine-native-linux dc14365008a`, both packs of `bbcb40f327f`, source key
`dcc1e17d29594d57`; `check-pin.sh origin/main` printed OK). `main` moves: `git fetch origin main` first, always, and
re-read the head you are on. The launch-cost patch `e4b1f5f06b` (vs-aot cc-version memo + macOS `cc-wasm-boot`
`-C native-unwind-info=n`) is NOT on main yet; the integrator is landing it with new packs. Wait for the integrator's
note in `INTEGRATOR.md` (below) before you make a branch you intend to hand off; scouting and reading are fine now.
`claude/amazing-dijkstra-uj6ahi` is stale (6d9f089554, 167 commits behind main): never base on it.
The checkout is a partial clone (`--filter=blob:none`): `git grep <rev>` and `git show` fetch blobs one at a time and
are slow; use `rg` in a checked-out worktree. Read `docs/procedure.md` first (it governs where it disagrees with this).

**Landing = main, and ONLY the integrator (eve-release) pushes main.** You land on your own branch and write a READY
note; the integrator merges, builds the packs, pins, and runs
`git push origin HEAD:main` (no force) plus the pre-push hook (`check-pin.sh HEAD` must print OK; TIER1 GREEN).
Never push to `main` or `claude/amazing-dijkstra-uj6ahi`. Never write to `claude/brave-davinci-qpb4s4` or
`lane-m/davinci-rebase-pair1-mac`. Never force-push, never `--no-verify`, no PRs, no tags. Merge `origin/main` into your
branch (do not rebase a branch you have pushed). Branch names: `disp-1207/<a|b|c>-<topic>`.

**Why one integrator.** The source key (`toolchain/engine-prebuilt/check-pin.sh src_key`) hashes every tracked file
EXCEPT `docs/ bench/ specs/ spike/ src/engine/ toolchain/engine-prebuilt/ release/` and top-level `*.md`. So `records/`,
`src/vs/`, `test/` (including `test/perf/`), `bin/`, `scripts/`, `vendor/`, `toolchain/` (except engine-prebuilt) are all
in the key: ANY change to them stales BOTH engine packs. Separately, the 18 files named in
`src/engine/aot/engine-sources.h` (build.c vs.c vs-aot.c vs-load.c vs-term.c vs-interp.c vs-interp.sigs vs-embed-native.c
vs-embed-native-mesh.c vs-boot.c sha256.h engine-sources.h vsmod.h vs-bridge.h vs-bridge-net.h vs-bridge-sql.h vs-term.h
vs-module.h; plus the win32 set) make a standing engine exit 78 and need a new pack. A darwin-aarch64 pack is about 88 min
on SeniorCareMarket CI (`engine-prebuilt.yml`, macos-15); the linux-x86_64 pack builds on the box; a fresh-clone gate
follows. Therefore main takes at most ONE key-touching landing per pack cycle, in scheduled windows the integrator
announces. Docs-only changes (under `docs/`, `bench/`, `specs/`, `spike/`, `src/engine/` other than the 18 files, `release/`,
`toolchain/engine-prebuilt/`) do not move the key; they ride any window.

**Handoff protocol.** Branch `disp-1207/ready` holds three append-only files you read and one you write:
`A.md`, `B.md`, `C.md` (each agent writes ONLY its own) and `INTEGRATOR.md` (written only by eve-release; read it every
cycle: it names the open window, its freeze time, the current main sha, and JOB receipts). To write: `git fetch`, check out
`disp-1207/ready`, append, commit, `git push origin disp-1207/ready` (if it is rejected: fetch, rebase your one commit,
push again; never force). Verify with `git ls-remote origin disp-1207/ready`. A note starts with the line
`STATUS — <A|B|C> — YYYY-MM-DD HH:MM ET`, then: what moved (sha, RESULT/receipt), what is running where, next step,
blocker with the exact failing command. A hand-off is a line `READY <branch> <tip-sha> base=<main-sha> key-touching=<yes|no>
kernel=<yes|no> verified=<what, on which host> not-verified=<what>`. A heavy-build request is a line
`JOB <name>: <exact command> | host=box | est=<minutes> | needs=<disk GB>`; the integrator runs it on the box and answers in
`INTEGRATOR.md` with the log path. Write a STATUS at least every 60 minutes of working time and at every READY, JOB, or block.

**Heavy work and the box.** If you run on the shared box: `flock /workspace/image-runner-spike/heavy.lock <cmd>` for
anything over about 5 min or 2 cores (pair links, pack builds, full test suites, `records check`); run
`df -h /workspace; df -i /workspace` first and use at most HALF the free space (the box had 13 GB free at 2:15 PM ET,
90% used, 1.9 M inodes free; one checkout is about 0.7 GB, one probe pair or cache a few GB); `uptime` first; if load1 is
over 12, wait or do reading work. Wrap every maybe-long command in `timeout`. Never delete files you did not create,
never kill processes you did not start; ask John before deleting anything outside your own scratch.
If you run on John's Apple Silicon Mac (~/src/valuescript is his checkout; use your OWN clone/worktree elsewhere, never his
working copy): NEVER start a pair link, engine/pack build, records check over the whole tree, bazel, or any job over
60 s CPU; `timeout 20` on probes; at most 2 parallel processes; `nice -n 10`; no loops that keep running; kill only what
you started. Mac runs are for VERIFICATION of landed or READY work, cold cache, as a user runs it (below); requests for
heavy builds go to the integrator as JOB lines.

**Method rules (John's, binding).**
- Fix bugs at their PRODUCER, then re-run. Two failures the same way = STOP and report (exact command, exit, log tail).
- Re-derive every inherited claim in this prompt before you build on it; this prompt is from Dec 7 2:15 PM ET.
- Find existing work first. Before you propose a primitive or call a cost inherent, search git history across ALL branches
  (`git log --all -S<name>`, `git branch -a --contains`, `git cherry`): built / merged / regressed / never wired. Archaeology
  already written: `docs/zero-copy-ARCHAEOLOGY.md`, `docs/escape-analysis-ARCHAEOLOGY.md`, `docs/binary-migration-STATUS.md`.
- John rejects blanket thread-safety vetoes (plain-write `vswap!`, transients, data-stack scope frees, zero-copy views):
  most values never cross threads, so the compiler does WHOLE-FORM escape and destination analysis and enables the fast
  path per form; the atom/CAS path stays only for values proven (or not disproven) shared. Do not propose "never".
- Byte interop is zero-copy VIEWS until a sink. Never convert or copy a binary to a string/array on an interop edge.
- Never tell John a behavior is "fixed" or "ready" until it is verified on his Mac (cold cache, the way a user runs it,
  `bin/vs ...` from a fresh clone + fetched pack) where the behavior is user-visible. Tag every claim VERIFIED (what you
  ran, host, where the log is) or NOT VERIFIED. Time stamps in ET with the label ET. No progress promises in place of
  results; report landings (READY with sha), not waits.
- Gate work (rules, fixtures, tests, harness, report) runs now on the machine you have. Acceptable blockers are only:
  something that exists nowhere, a real merge conflict, or a decision that is John's alone (list in PLAN.md section 6).
- Frugal: no fan-out, no sub-agents, no speculative builds. A receipt for every number.

**Report format** (your final message, and each READY): `DONE/NOT DONE per step` (step id, sha, measurement with
before/after, host, log path), `VERIFIED vs NOT VERIFIED`, `what I did not touch`, `decisions I need from John`, `next`.
