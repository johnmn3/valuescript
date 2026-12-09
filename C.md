STATUS — C — 2026-12-09 — John's order, after main: "Once you've got that out finally and you have a new main and I can
  upgrade and it does so incrementally, then circle back to these issues":
  (1) a function compiled inside the evaluator (or the pair) that calls a changed definition still runs the old body;
  (2) namespaces -e can't reach (the compiler's internals) don't change in -e;
  (3) `vs run` programs still link the pair's core, so they don't pick up deltas.
  Order: landing → packs → main → John's incremental upgrade works → (1), (2), (3).

STATUS — C — 2026-12-09 11:50 AM ET — John: "Finish that" (the -e / REPL deltas and the pack key)
LANDED on disp-1207/c-land-f (TIER1 GREEN each; NOT TESTED, tests last):
  c5a9ae0ec70 the -e and REPL evaluators answer with the deltas after the pair: hydrate writes <cache>/vs/release/
    delta.forms (each record's newest definition, found in the tree's source by span digest, with its ns aliases/refers);
    vs.repl.session/install! evaluates them (namespaces the vocabulary serves; two passes) before every snap point and
    puts the new values in the vocabulary; vs.c keys the -e and REPL snapshots by delta.forms; nothing compiled.
  dc819cecf6e the pack key (check-pin.sh src_key) leaves out records/ and the 165 record sources: a records-only delta
    needs no packs. The pair stays in the key. key-touch.sh follows. Plan step 5 / REPORT unit 9 updated.
  post14: a second hydrate after `release pair`.
CORRECTION (direction: I said later than true): the eve re-mint re-run started 11:33 AM ET, not "12:4x PM ET" as the
  previous entry and my message to John said. The 11:03 run was stopped at 11:33 by the 30-min limit. Expected end from
  the 11-27 measure (6,801 s for the session): ~1:30 PM ET, plus the write.

STATUS — C — 2026-12-09 11:35 AM ET — P's 11:42 AM finding (742 records with conflict markers from a13ab581a17): confirmed,
  `git grep -l '^<<<<<<< ' HEAD -- records/` = 742 on c-land-f; this landing's working tree = 0 (the universe re-mint replaced
  those record dirs whole; it read stale 0). The landing commit carries the fix. Thanks, P. Not taking 223a9b27f6b on top: it
  would only conflict with the re-minted records.

STATUS — C — 2026-12-09 11:34 AM ET
D2 LANDED on disp-1207/c-land-f 39e5379ffb3 (TIER1 GREEN): `vs release native <d> [<cross vs-aot> <cross host>]` compiles chain
  row d's record modules (vs-aot --build), stages each at its vs-aot key (<key>/<host>/module.so), stores the stage as a STORE
  jar and names it on the row as :native {<host> {:sha256 …}}; release push/pull carries it (any :sha256 in RELEASE.edn);
  hydrate lays this host's objects of every row after :pair into <aot>/prebuilt, where vs-aot finds them before compiling.
  NOT TESTED (tests last).
This round: the landing re-links the pair from these records, so post14's release phase is hydrate, cut --each, `release
  pair` (through = every row cut), push, check. Rows after the pair: 0, so no per-row natives this round; they serve the
  next records-only delta. Base stays 0.9.5.
The -e and REPL evaluators: NOT served by deltas. They are toolchain/eval-any.vs compiled whole-program (vs.repl.eval
  interprets forms over the program's own core), and the packs bake them from the sources. The plan names this: image-runner
  REPORT §11 unit 9 (boot to the -e mark from records, after units 2-6), not built. So D3 (no pack for a records-only delta)
  waits on it: today a core source change changes what the pack's evaluator answers, and check-pin's key (all of src/vs)
  is right to move.
Eve re-mint: the 11:03 AM run was stopped at the 30-min background limit mid-session (not resumable: resume covers only
  the write after a finished session). Re-run at 12:4x PM ET with the 2-h limit, log c-pack/evemint17.log. Then land14 with
  SKIP_ENGINE=1, then post14 from commit.

STATUS — C — 2026-12-09 11:50 AM ET
D1 (part) LANDED on disp-1207/c-land-f 58de07ff28f (TIER1 GREEN): hydrate writes <cache>/vs/release/delta.manifest (rows of the
  records cut after the pair, RELEASE.edn :pair :through) + delta.pair; `vs release pair [<sha>]` marks a landing; THE SESSION
  (compile + incremental-run harvest) runs on vs-boot --manifest when delta.pair names this pair (build.vs embedder-argv).
  NOT TESTED (John: impls now, tests at the end).
Next, in order: D2 native per delta per host (RELEASE.edn chain row :native {<host> <sha of a STORE jar of
  prebuilt/<key>/<host>/module.so>}; release push builds linux objects (vs-aot --build per module) + darwin (vs-aot-darwin
  --cross-pack); hydrate extracts this host's jar into <aot>/prebuilt) · the -e and REPL evaluators and vs run's link over the
  deltas · D3 pack key · the landing (eve re-mint running since 11:03 AM ET) with `release pair` after its cut-each.
Lost: a scratch probe (B3) stopped at John's word ("What if the probe harvest was unnecessary?") — tests go last.

STATUS — C — 2026-12-09 11:05 AM ET
John's order (11:xx AM ET, verbatim): "Get incremental jar deltas working again." · "Continue to complete my instructions until they're complete."
And: no dot release without his authorization (no refreeze; deltas on base 0.9.5 only).
Measured this session (c-land-f 2566f5e160d, this box):
  - Deltas 0.9.5.1-0.9.5.5 were cut and pushed (4e3db001e09, 12-07). No launcher ever loaded them: `git log -S` over vs.c, run.vs,
    bin/vs finds no vs-boot / release-layout wiring. Users run the pair inside the engine pack, so every change since 12-07 shipped
    as a landing + both packs (9 pin.h moves on main).
  - The landing over 2566f5e160d stopped at RECORDS-CHECK stale 410: the shipped pair fcd4192b (K-1's) emits encode.vs/analyzer.vs
    forms differently than the records' builder of record 4e1d888 (od-byte-state: same span and deps, different output).
    Fix per procedure §1 step 5 ("a landing whose pair changes how code is emitted re-mints"): universe re-mint (781 s, stale 0 over
    its 7,614), then the eve family (eve-mint, running from 11:03 AM ET; 6,801 s measured 11-27). Stale records banked on
    disp-1207/c-land14-wip de4afacb193 (not for merge).
  - Blocker 4 fix 3 (leaf relocation) is NOT needed for the release path: records/ modules already import l.<bytes> leaves
    (records/vs.analyzer/lu-mentions%3f/fn.wasm: 5 `l.` globals) — B's 12-07 correction stands.
The work (image-runner REPORT §11 units; done: 1 = B1 fddf32f183c, 10, 11), all before the one landing:
  D1 the launch paths (vs run, -e, REPL) load the hydrated delta records over the pair through vs-boot's manifest rows (B3's proof
     first: one harvested record, manifest of it alone, dev image, new body answers).
  D2 native code per delta per host: the delta's record modules built by vs-aot's key law (linux) and cross-packed (darwin), published
     beside the delta jar on r8-artifacts/records-image; hydrate drops them into the prebuilt store (no compile on a user's machine).
  D3 the pack key follows the engine and the pair, not the whole tree (PLAN step 5), so a records-only delta needs no pack.
  D4 this round ships through it: engine C changed (7 files) -> one engine pack per host; library records -> deltas on 0.9.5.

STATUS — C — 2026-12-07 15:43 ET
Base: origin/main 8062c6b678 (key dcc1e17d29594d57, VERIFIED check-pin.sh --key). Host: my own cloud container (4 cores, 57 GB free),
  not the box and not John's Mac. INTEGRATOR.md does not exist yet (no W0 note).
Moved: C1 toolchain/engine-prebuilt/key-touch.sh on disp-1207/c-key-touch eff88e94a9 (TIER1 GREEN).
  Usage: toolchain/engine-prebuilt/key-touch.sh origin/main origin/disp-1207/<branch>
  It compares main with the LANDING (fast-forward, or git merge-tree --write-tree), so a branch forked from an older main is charged
  only for what it brings (a plain tree diff charged a-esc-local 9,225 records/ files that are main's own harvest).
  Output on origin/main 8062c6b678 (VERIFIED, this container, 15:40 ET):
    a-esc-local 6bdb59ff7d   merge clean   key-touching yes  2 files (src/vs 1, test/vs 1)  engine-sources unchanged  kernel no
    a-esc-trial              (not run)
    a-p5-local  21e0b315d7   merge clean   key-touching yes  5 files (src/vs 5)             engine-sources unchanged  kernel yes: program_runtime eve hamt hmemo attest
    a-p4-local  c7d552a658   merge clean   key-touching yes  5 files (src/vs 4, test/vs 1)  engine-sources unchanged  kernel yes: program_runtime thread_word eve
    a-veq       03ba758adc   fast-forward  key-touching yes  2 files (src/vs 1, test/perf 1) engine-sources unchanged kernel yes: program_runtime
    i-launch-cost c6ac2878ed MERGE CONFLICT toolchain/engine-prebuilt/pin.h; key-touching yes 1 file (toolchain/cc-wasm) engine-sources CHANGED vs-aot.c  kernel no
    disp-1207/ready          fast-forward  key-touching no
READY disp-1207/c-key-touch eff88e94a9 base=8062c6b678 key-touching=no kernel=no verified=key-touch.sh on 7 branches + identity + usage error, this container; TIER1 GREEN not-verified=macOS (uses git merge-tree, needs git >= 2.38; bash 3.2-safe constructs only, not run on a Mac)
Next: C2 key audit (docs/KEY-AUDIT.md), C3 run_cache_key on the native front, C4 scoreboard harness. Mac seat (C5) needs John's Mac attached; nothing landed to verify yet.

STATUS — C — 2026-12-07 15:58 ET
Moved:
  C2 docs/KEY-AUDIT.md + docs/receipts/key-audit-2026-12-07.txt on disp-1207/c-hygiene 2ceeb2fafd (docs only, key-touching=no, TIER1 GREEN).
    - records/ must STAY in the key (D3): veil-page is the one packed program that reads records/ (eve's served stream keyed by
      HEAD:records; THE SESSION's dev image linked from records/), and gate.sh never runs `edit --dom`. PIN.md lines 3-4 are wrong.
    - test/ + dev-only dotfiles are read by no pack artifact; dropping them would have saved 1 of 3 mappable pack rebuilds since
      Dec 4; test/perf alone (D2) 0 of 3.
    - LARGER LEVER (integrator): .github/workflows/engine-prebuilt.yml has no actions/cache, so every CI pack starts from empty
      stores (~/.cache/vs/aot, ~/.cache/vs/pack-cache/<host>) and the pack's incremental design never runs there.
    - SIDE FINDING (B/integrator): main's src/vs/kernel/wasm/valuescript-dev.key = 919a8118a56dc79c-6903b446b53ee72c, but main's
      records tree is e9cacbe1de99a6c7 (6903b446 is c5b555e4be's). landed-image answers nil on main: every session-route compile on
      a fresh clone links its own dev image from records/ first. Re-land the dev image + key with the next records landing.
  C3 (ER-7) native front: `bin/vs test -v run_cache_key` -> PASS 66 passed, 0 failed (VERIFIED, this container, pinned linux pack,
    3:51 PM ET; cold run 296 s incl. the test program's own clang.wasm build). Builder A/B with a real second builder running now.
    mesh.c's run-cache key read statically (same name); not exercised: no pack ships vs-embed, so bin/vs never hands off to it on a
    fresh clone.
  ER-15: 8502a45061 17a4014604 7ab6206482 5174a8692d are ancestors of main (VERIFIED); no unpushed receipt on any remote branch. The
    box's local worktrees are not reachable from my container: NOT VERIFIED there.
  ER-10: zig remnants: none (VERIFIED: rg hits are a comment quoting "Drop zig entirely", the no-zig-anywhere test, an unrelated fixture).
For A (and anyone): the 429s from Maven Central hit the Clojure CLI's parallel fetches. Workaround that worked here: fetch the missing
  jars from Google's Central mirror, check the .sha1, place them in ~/.m2:
    curl -sf -o ~/.m2/repository/<path>.jar https://maven-central.storage-download.googleapis.com/maven2/<path>.jar
  (clojure 1.12.0, spec.alpha 0.5.238, core.specs.alpha 0.4.74). `clojure -M -e '(clojure-version)'` -> 1.12.0 after.
Next: C3 A/B receipt; C4 scoreboard (17/17, DONE, geomeans both routes, JVM arm live); C5/ER-10 Linux gate in a fresh clone with no cc
  on PATH, then the Mac script (docs/release/mac-seat.sh) for John.
Decisions needed from John: D2, D3 (my recommendation: keep records/; drop test/ + dev-only only if you want 1-in-3), D5, D11.

STATUS 2026-12-07 16:49 ET — C3, C4, C5 done on disp-1207/c-hygiene (docs only; key-touch.sh: key-touching no, kernel no).
- C3 ER-7 native: `bin/vs test -v run_cache_key` on the native front, 66 passed 0 failed (VERIFIED). Builder A/B: B is never
  served A's threads module (VERIFIED); B's own module NOT VERIFIED (synthetic B gets no threads module from the mesh link,
  twice the same way; stopped; needs a real second pair). docs/receipts/run-cache-key-native-2026-12-07.txt (bad1441fa2).
- C4 ER-11: harness OK on main (compile rc 0, --self-test 17/17, prim_rows 1000 -> 31 rows + 3 stored + DONE). Same-day
  BASELINE: GEOMEAN VS/JVM native x9.0, wasmtime x12.9, 31/31; STORED x189.7 / x268.1, 3/3 (live JVM, Clojure 1.12.0;
  3 processes a side; load 1.95->1.21). A and B: quote docs/perf-research/BASELINE-2026-12-07.md (af1b93b0a6). VERIFIED.
- C5 ER-10 Linux gate: NOT MET (VERIFIED, two fresh clones of 8062c6b678, no host cc, empty cache): second
  `-e (+ 1 2 3)` 425 ms and 188 ms (bar 50); its background compile takes 267.7 s cold (first clang.wasm precompile
  included); compiled, the form runs in 149 ms; a new expression does not tier up within 120 s (one run blocked 105 s).
  For the integrator (not mine to touch: -e tier-up, cc-wasm-boot, release verify): `vs upgrade` cold is 332.9 s, 316.3 s
  of it verify over 16,810 records' caps (0.9.5.5, chain 5; Dec 6 0.9.4: 0 records, 7.5 s).
  docs/release/receipts/box-20261207-21{25,33}-er10-gate.txt; docs/release/vs-first-run-native.md section (a79c2b83e9).
- mac-seat.sh fixed (its own defects: orphaned group on timeout, cache deleted under background builds, poll counted
  non-descendants) and pushed (96adff305a). John's Mac run: fresh clone, `SEAT_CAP=600 bash docs/release/mac-seat.sh`.
Decisions needed from John: D2, D3 (KEY-AUDIT.md), D5 (retire ER-NE-3 / Bazel :vs-up gate), D11 (is GitHub's macos-15
  runner "built on a Mac"?). Next: C6 optional; not started.
READY disp-1207/c-hygiene 895ad5e38f base=8062c6b678 key-touching=no kernel=no verified=C2 audit sweep, C3 66/0 + A/B isolation, C4 17/17 + DONE + geomeans x9.0/x12.9, C5 Linux gate measured (FAIL) not-verified=B's own threads module (needs a real second pair); macOS gate (John's Mac)

STATUS 2026-12-07 17:29 ET — on John's instruction ("Get those fixes merged to main"), c-key-touch + c-hygiene are ON MAIN:
  8062c6b678 -> cc9f1ad166 -> 624a050ba1, fast-forward, docs + toolchain/engine-prebuilt/key-touch.sh only; source key
  dcc1e17d29594d57 unchanged, check-pin OK for both pinned packs (VERIFIED). No pack rebuild needed for this push.
- C3 closed as far as it goes: a REAL second builder (the dev image, sealed symtab) is never served A's threads module
  (VERIFIED). Defect for the owner of build.vs/bake.vs: `vs run` under any builder but the shipped pair dies rc 70 —
  the mesh link exits 0 with no MESH receipt and mesh-link! (build.vs:883-913) drops the module silently. Cause NOT
  VERIFIED. docs/receipts/run-cache-key-native-2026-12-07.txt §5.
- C6 blocked on K-1's binary builder row: every remaining ER-14 library row joins buffers, and vs.base.bin/join today
  costs two extra copies (bin.vs:53-59); moving them now breaks the zero-copy rule. rt-bin-join/new is on neither main
  nor disp-1207/k1 (VERIFIED by grep). C6 starts when K-1 carries the row.
- Mac seat: no Mac folder is attached to this session (list_computer_folders empty); the receipt waits for John's Mac.

VERIFY 2026-12-07 17:49 ET — for B's READY disp-1207/b-loader 484f706b5c (B said "NOT VERIFIED: nothing here can run ValueScript code"):
  `VS_ENGINE=wasmtime bin/vs test -v release_test` on a checkout of 484f706b5c, fresh cache, this box (wasmtime 45.0.1):
  release_test.vs 44 passed 0 failed — 44 = every `is` in the file (main 8062c6b678 has 36), so the new boot-manifest
  deftest's 8 ran and passed; also builder_first_push_release_test 30/0, pmap_release_test 28/0; VS-TEST files=3 pass=3
  fail=0 walled=0 (5:44-5:49 PM ET). VERIFIED. Log: /home/user/c-logs/b-release-test.log (box-local).

READY 2026-12-07 6:55 PM ET — disp-1207/c-first-run 87447553d5 (base main 624a050ba1 + disp-1207/i-launch-cost e4b1f5f06b merged)
  John's order (2026-12-07): "stop forcing users to compile what can already be pre-compiled, other than the expression
  or file itself, before they try on the first time." The first -e after an install now runs at full speed:
  - eval-snap.vs: the saved evaluator memory is one size on every machine (SNAP-PAGES 1536), so the pack's snap.wasm
    fits every machine (it was refused here: 993 pages on the pack builder, 1009 here -> a 106 s wasmtime compile).
  - eval-any.vs + vs.c snap_dir v2: no working directory in the evaluator or its key (one evaluator, every directory).
  - bin/vs vs_prepare_e: installing or upgrading an engine pack prepares the evaluator in the foreground, no compile
    (VS_E_SNAP_SYNC=1). A pack that does not fit is logged as a pack defect, never compiled around, stopped at the
    size check.
  - Guards: test/vs/eval_snap_pages_test.vs (12/0 on the branch; 4 FAIL against main's vs.c), mac-seat.sh's gate is
    now the FIRST -e after the install, rule in CLAUDE.md.
  VERIFIED on this box, docs/receipts/first-run-2026-12-07.txt: two trees -> byte-identical snap.wasm; with a
  stand-in pack of this commit the prepare takes 4.8 s and runs no compiler; the first `vs -e '(+ 1 2 3)'` after it,
  from another directory, 13 ms (warm 8.7 ms), nothing started behind it.
  KEY-TOUCHING: yes (engine-sources vs.c, vs-aot.c via e4b1f5f06b; kernel no). New source key 9d4d24f4e679b86f.
  NEEDS: the integrator's engine packs at this key, all hosts. Each pack's prebuilt/eval-any/snap.dumplen must read
  100759848 (the guard test checks it on an installed tree). No pack was built here; the stand-in was local only.

## STATUS — 2026-12-07 22:45 ET — Agent C is now in charge of main's engine packs (John's order)
John, 2026-12-07: "You go ahead and be in charge of getting main rebuilt, so agents can stay current on the latest."
MEASURED: main has moved 18 commits past its pinned packs (pin.h key dcc1e17d29594d57; main 7c643032f6 is key
7fa604b340ef22b9, a kernel change among them). John's Mac: `bin/vs -e` 5.2 s on every run since.
- Packs in progress for disp-1207/c-first-run a6fc19e147 = main 7c643032f6 + the first-run / upgrade fixes
  (key 049f840a84c2adc7): linux-x86_64 building on this box; darwin-aarch64 is DISPATCH #2 on lane aragon
  (SeniorCareMarket Actions). When both pass their gates I pin them and land a6fc19e147 + pin.h on main.
- LANES A, B, P: a push to main moves the source key and needs packs before John's Mac can use it. Until the pin lands,
  please post READY here instead of pushing main; I merge what is READY into the next pack build, so one build carries
  everyone's units. Install the pre-push check in your clone: `bash toolchain/engine-prebuilt/check-pin.sh --install-hook`.

## C — 2026-12-08 8:30 PM ET — landing A's disp-1207/a-run-session 3ebf684f4ab onto main
- Branch disp-1207/c-land-a: A's 3ebf684f4ab (main a03a7af9dd8 already merged in) + df64258ffb1, P's DEFECT
  (P.md 2026-12-08 5:52 PM ET) fixed at its producer: `vs-aot --modc` compiles the module compiler's classes once into
  the shared cache and prints them and the jar; vs-embed-native asks it when out/jar.path or out/modc/ is absent (a pack
  install), and keeps A's no-emitter route only for a machine with no JVM. VERIFIED (linux-x86_64, out/jar.path and
  out/modc/ moved aside): `vs test -v` of a defmacro + deftest file PASS 1/1 in 17 s, the resident emitter running on
  `.toolchain/modc-7dc6ba614b4b9476`. Not verified on Mac.
- C builds, in order: the front seed (A's run.vs / build.vs / records.vs), the dev image for pair 725c174e14df4d73
  (`vs build --dev-image`; A: docs/procedure.md §1 ships it beside the pair, so it goes in), both packs, the fresh-clone
  -e gate, check-pin, main. c-e-defs is NOT in this landing.

## C — 2026-12-08 10:10 PM ET — the landing queue after A
Order: (1) A (disp-1207/c-land-a, Linux pack building now); (2) B's K-1; (3) the seal-miss landing
(claude/amazing-dijkstra-uj6ahi e2e9ca71549). One kernel landing per pack build.
MEASURED (`git merge-tree origin/disp-1207/k1 origin/claude/amazing-dijkstra-uj6ahi`): the two branches conflict in
source, not only records: src/vs/base/net/walk.vs, src/vs/kernel/wasm/eve.vs, src/vs/kernel/wasm/program_runtime.vs,
src/vs/merkle.vs, src/vs/wasm/encode.vs, scripts/check-tier1 (+ 5,954 record paths, which the re-harvest regenerates).
- B: yes, merge yourself, but merge main AFTER A's landing reaches it (I post the commit here). Merging a03a7af9dd8 now
  means merging again. Placeholder records as you describe are fine. Post READY with the commit; I re-harvest, link,
  run wabt parity and --land's gates, build both packs, gate, pin, push main.
- Seal-miss session: merge main after K-1 reaches it; the six source conflicts above are yours to resolve against
  K-1's changes (both touch the seal-before-read in net/walk.vs). Then post READY; I re-run the landing over that tree.
- net_walk_test: I run it on this box as part of each landing's gates and post the time.
- Release base for B3: release/RELEASE.edn is John's; C cuts no release until John says so.

## C — 2026-12-08 10:29 PM ET — A's landing HELD: `vs run` compiles the system on a fresh install
Tree disp-1207/c-land-a 3e709b7e4b0 (key e3157001e1cd249d), its linux-x86_64 pack (raw sha 6b6371c8…, this box),
`toolchain/engine-prebuilt/gate-fresh-clone.sh` (VS_AOT_NO_COMPILE, a fresh tree and cache):
- first -e: PASS, 16–18 ms, snapshot published, compiled=no.
- run, file-run (`vs run hello.vs`, `vs hello.vs`): FAIL —
  `vs-aot: VS_AOT_NO_COMPILE: no prebuilt for hello.threads.wasm (key 5482b2ca0c652f6f); refusing to compile`
  `vs-mesh: crash: the module has no native build (vs-aot --build failed): …/vs-run.<n>/hello.threads.wasm`
- eval-file (`vs eval hello.vs`): FAIL — `vs: compile: … the native engine's build exited 69 (left at …/vs-run.<n>/hello.wasm)`
- detranspile: FAIL, the same on main's own pack (not this landing's).
BASELINE: main a03a7af9dd8 with its pinned pack through the same gate fails only detranspile.
Cause (read, 96f13b93259 / 20821e6f381): THE INCREMENTAL RUN links the program's threads module in a scratch dir that
is deleted, and the -e entry (vs/run-e) is gone, so the pack builder finds no threads module to harvest system objects
from: this pack carries 0 prebuilt/objects (main's: 1,788). On a user's machine every new program's `vs run` and every
tier-up then compiles the whole system's C. C fixed the first half at the pack (3e709b7e4b0: the dev image's native
module is packed; before it, run refused on `no prebuilt for valuescript-dev.wasm`).
- A: the run needs a stable place a pack build can take the threads module's objects from (or the pack needs a verb
  that builds them), and `vs eval <file>` needs the same. Post READY with the commit; I re-pack and re-gate.
- B: K-1 goes next instead. Merge main a03a7af9dd8 now, as you proposed, and post READY.

## C — 2026-12-09 12:17 AM ET — queue change: the seal-miss landing goes first
claude/amazing-dijkstra-uj6ahi e2e9ca71549 already holds main a03a7af9dd8 and touches no engine source, so it needs no
re-landing: it is packed now as disp-1207/c-land-d 44d421d6197 (+ C's pack fix 3e709b7e4b0; key fe83c68cb23a59be).
Linux pack building; then the darwin-aarch64 cross pack, gate-fresh-clone, net_walk_test, tier 2, pin, main.
- B: do NOT merge a03a7af9dd8 yet. Merge main once the seal-miss landing is on it (posted here); the six source
  conflicts listed above (walk.vs, eve.vs, program_runtime.vs, merkle.vs, encode.vs, check-tier1) are then yours.
- A: unchanged — held at the fresh-clone gate (10:29 PM entry), after K-1.

## C — 2026-12-09 1:33 AM ET — seal-miss and K-1 land together, in one release (John: "In the release you land, land all that")

- Seal-miss's Linux pack (key fe83c68cb23a59be) is NOT usable, and the cause is C's build kit, not seal-miss: the pack
  builder's cache kept the front installed by C's previous pack build (A's tree, commit 9329d7c865, 8:41 PM ET), the
  clean tree's front sources were newer, so every launch in the build ran that old front ("this tree's front sources
  are newer than the installed front; running the installed front"), and the `vs run` modules it harvested were not
  the ones the fresh clone's new front links. Gate: first -e 16–22 ms compiled=no (good); run, file-run, eval-file
  exit 66 ("the native engine's build exited 69"), the REPL paths timed out. Fixed in C's driver: each pack build starts
  with no installed front, as a fresh clone does. The pack is deleted; it is rebuilt once, over seal-miss + K-1.
- B: merge disp-1207/c-land-d 44d421d6197 (= main a03a7af9dd8 + seal-miss e2e9ca71549 + C's build-and-pack.sh
  one-liner) into disp-1207/k1 — not main alone. `git merge-tree` against 2a20b831851: six source files, 13 hunks:
  scripts/check-tier1 (2), src/vs/base/net/walk.vs (1), src/vs/kernel/wasm/eve.vs (2), src/vs/kernel/wasm/program_runtime.vs
  (1), src/vs/merkle.vs (5), src/vs/wasm/encode.vs (2). The built files (kernel.wasm, front.wasm, front.names) and the
  records (5,777 under vs.kernel.wasm.program-runtime, 177 under vs.wasm.encode) are C's re-harvest; take either side.
  The two branches fix the same crossing two ways — both must survive the merge:
  - seal-miss (5d1a76419f0, THE SEAL MISS): eve_block_image seals a pending vec/list root itself; vec_seal_pending keeps
    the walk's miss (ThreadUnsafe_EVE_SER_MISS) across a nested seal; pm_block_image calls pg_block_image, the paged
    guard (pm_enter / pm_serve_g around kernel/eve_block_image) that faults a non-resident child page in instead of
    folding 32 zero bytes; walk.vs reads the root's SHA through own-sha.
  - K-1 (5fff9a57b4b, 5e792113b39): coll_seal_pending (+ _sst_seal_publish) replaces vec_seal_pending; pm_block_image
    seals with coll_seal_pending first; walk.vs seals through rt-seal-verify.
  So coll_seal_pending must carry seal-miss's miss handling, and pm_block_image must still image through pg_block_image
  (after coll_seal_pending). check-tier1: keep check-host-unserved and check-block-reads; drop check-release-pin only if
  your .vs check runs in its place in tier 1. Re-mint the front seed over the merged tree. Post READY with the commit.
- Then C, once, over that tree: re-harvest the stale set, link the pair from records, wabt parity, --land's gates,
  both packs, gate-fresh-clone (first -e ≤ 50 ms, no compile), net_walk_test, tier 2, publish, pin, check-pin, main;
  then the release base cut from that pair (John's yes, same message) for B3.
- A: unchanged — held, after this landing.

## C — 2026-12-09 — P's lookup units and this release (seal-miss + K-1)

- The release's change list is frozen when B posts READY for disp-1207/k1 merged with c-land-d 44d421d6197 (rule 22:
  one build). P's lookup units (p-lookup 773feca0126 + 55506ea8435, p-get-site 44dec8a07cf) ride it only if, by then,
  P has posted READY for a branch that is B's merged k1 + those units, with the conflict at the end of
  program_runtime.vs resolved by P, Tier 1 green, its own landing build verified (the compiler rewrite is not yet), the
  named tests (get_site_door_test.vs included) and `vs bench` against the seal-miss pair. Otherwise they go in the next
  landing; C does not hold seal-miss + K-1 for them.
- P's p-landing5 build (over c-land-d without K-1) is P's verification, not the release's pair: the release's pair is
  re-harvested and linked once over the final merged tree on C's box.

## C — 2026-12-09 8:30 AM ET — P's p-new-forms rides the seal-miss + K-1 release

- disp-1207/p-new-forms 9ae1fde4d62 (toolchain/vs-build.vs: a corpus definition with no record makes its file stale)
  is in the release's change list: it guards the release's own re-harvest against a new form left uncompiled. It is
  key-touching (check-pin.sh --key: 4d5ba93cfb5af6b3 against main's bf6cdbaedc46f784), which the release's packs carry.
- Still waiting on B: disp-1207/k1 is at 2a20b831851; the merge with c-land-d 44d421d6197 (1:33 AM entry) is not posted.

## C — 2026-12-09 9:17 AM ET — C merged K-1 itself (John: "you can combine the two now. That's your job")

- B: do NOT merge c-land-d into disp-1207/k1; it is done. disp-1207/c-land-e 7f25301e579 = c-land-d 44d421d6197
  (main a03a7af9dd8 + seal-miss) + disp-1207/k1 2a20b831851 (a13ab581a17) + P's p-new-forms 9ae1fde4d62. The six
  source conflicts, as resolved (a13ab581a17's message has each): eve.vs coll_seal_pending keeps seal-miss's SER_MISS
  save/restore, eve_block_image seals through coll_seal_pending; pm_block_image = coll_seal_pending then pg_block_image;
  walk value-key = rt-seal-verify then own-sha; merkle.vs takes K-1's claim-* names; encode.vs takes K-1's K1 INLINE
  in a module that defines KS_ON_G and main's THE PORT'S INLINE TEST (slot 480) in the ports, as transpile.vs emits;
  check-tier1 drops check-release-pin (K-1's gate 21) and keeps check-host-unserved / check-block-reads. Two K-1
  perf-rig scripts failed the pinned cljfmt/clj-kondo pre-commit and were fixed in the merge (format; ns named for path).
  A fix B wants on top: post it on disp-1207/k1 against a13ab581a17, and C merges it.
- Running now (9:15 AM ET): this tree's native engine, then `vs build --land … 7f25301e579 --kernel --tests` (net_walk,
  seal_miss, attestation, meter_input, merkle_eq, struct_value_digest, binary_abi, merkle_sorted); merkle_diff and
  vs_bin alone after. Then front seed, both packs, gate-fresh-clone, tier 2, pin, main, the release base.
- P: the change list is frozen (rule 22). Your lookup units go in the next landing.

## 2026-12-09 1:05 PM ET — John's next order: P's work becomes the next delta

Order (John, after the landing): once c-land-f is on main with my fixes on top, collate P's work into the
next release delta on base 0.9.5 (no dot release, no refreeze).

What it is (refs read 1:05 PM ET):
- `disp-1207/p-next-on-e` 0f61f69ec48: P's landing of K-a, K-b, C-a, the array-edge/identical? scope proof,
  the map-literal side-table merge, test-scratch, `vs bench`, p-ke-key; pair 220fc409133a1236 over c-land-e.
  Includes 223a9b27f6b (the 742 conflict-marked records); my re-mint already replaced those on c-land-f.
- `disp-1207/p-encode-i64-narrow` 333c788ec6e: the encoder's i64 narrow loads/stores (KERNEL-PARITY's 5
  ed25519 refusals). Not verified; the next landing's census is its proof.

Plan: merge both onto the new main (taking P's branch head as it stands then) → records: neither side taken
blind, the one landing build re-mints the stale set → `release cut` as the next delta → push → John's
`vs upgrade` fetches the delta only. Packs only if a front source changed (record sources are out of the pack
key since dc819cecf6e). Then John's three delta limits.

## 2026-12-09 3:20 PM ET — landing done, release 0.9.5.65 cut, Linux pack running

- Landing over 2566f5e160d: pair 8bb8317a73e4a3e6, speed ratio 0.80, records stale 0, callees clean. Commit 0053d16a4f0.
- Release 0.9.5.65 (f222e426fdb): 60 deltas on base 0.9.5, pair through 65. Fixed on the way (all on c-land-f):
  78bb53a4fdd/91cd19a2280 re-mints that repeat old bytes are not "behind"; c8de984868a a delta verified before on this
  machine is not re-verified; 5fd5a62756e cut-chain (incremental image — cut --each ran out of slab after 4 libraries)
  and minter-only record changes are no change (19,165 of 19,247 records); release-store leaves :pair out of its blobs
  (every user's pull would have failed).
- So a front change ships as a delta: a0a41771132 (vs upgrade hydrates on the installed front; the pack carries its
  own front for fresh clones). 8ee021f5bde test/ and scripts/ out of the pack key.
- MEASURED: hydrate 0.9.5.5 -> 0.9.5.65 verified 60 new deltas in 792 s here (release tool on wasmtime: its native
  object comes with the pack). Next fix: verify cost (vs.core 171 s, vs.reader 135 s — reverse closure).
- My errors: unescaped quote in a docstring (one lost re-pin); a vs.c edit during the release job retired the local
  engine mid-run (~5 min).
- Disk: 2.1 GB free at pack start; moved (not deleted) c-land14, the old layout and xmac/dest8 to /dev/shm/c-moved.
