# STATUS — lane M: Eve flat objects in the VS language model (analysis only)

## Provenance (measured 2026-11-15 10:56 PM ET / 2026-11-16 03:56 UTC, by `git ls-remote origin` from this box)

| repo | role | main tip on remote | local checkout |
|---|---|---|---|
| johnmn3/valuescript | analysis base | `e62199fceb2da3d3bcd923637da617f4faf4091e` | same (shallow, depth 1) |
| johnmn3/atom.broker | Eve dev home (flat docs + `src/eve/flat`) | `e8b087ce309398d566d45e438706c292167aee0b` | same |
| johnmn3/cohost.cljc | stock Clojure on clj* hosts | `508d0e71862d5c4d536222e7a74f711b92252f7a` | same |
| SeniorCareMarket/eve | public releases, read-only | `4a921298168080c2af9f57fcfcdee2db570dec4c` | same |
| johnmn3/eve.db.ds | context only | `c4f4b41b0a8b9a529ad3e01fff7389383c949a4c` (HEAD) | not cloned |

Tools on the actual PATH: git 2.43.0 · node v24.22.1 · openjdk 21.0.12.1 · Clojure CLI 1.12.0.1530 ·
babashka 1.13.229 · wasmtime 45.0.1 · wat2wasm present · python3 present.

## Log

Clock note (correction): the first four entries below were stamped with guessed times. The box clock read 10:58:30 PM ET
(`TZ=America/New_York date`) AFTER all four; they all happened between 10:56 and 10:58 PM ET. Entries from here on carry the
measured clock.


- 10:56 PM — provenance recorded; branch `lane-m/vs-flat-analysis` cut from main `e62199fce`.
- 11:05 PM — read FLAT.md (atom.broker/doc/flat, NOT in public eve tree), VS architecture.md, abi.md, extcid-v3-format.md. Next: REFREEZE-REPORT, contention-domains, kernel sources, deftype path, wire, 1BRC.
- 11:15 PM — CORRECTION 1 (prompt claim dies): "compile.vs lowers to 32-byte slab blocks, eval_ir tree-walks it" names the
  kernel interpreter, DELETED 2026-10-31 (.vs-retired-surfaces:46-50; files absent). The one compiler's IR is src/vs/ir.vs.
  "z3d": zero hits in tree. CORRECTION 2: docs/REFREEZE-REPORT.md is about the frozen builder pair, unrelated to flat refreeze.
  FOUND: VS already has a fixed-layout struct genus (kernel sstruct.vs, ported from eve slab_struct.js) and deftype lowers to it
  (macros.vs:1914-1935). Reading that path next.
- 11:25 PM — found prior art: atom.broker doc/flat/census/VS-KERNEL{,-2}.md (pin 163cb656c, 2026-11-11), FORMAT-V1 §7/§9 kernel rows, IMPL-PLAN §3.5 Wave 3. Treating every claim as UNVERIFIED; re-deriving at valuescript e62199fce now.
- 11:00 PM ET (measured clock) — SMOKE 1 MEASURED: `bin/vs run s.vs` (3 forms: arithmetic, mapv, a hinted deftype field read)
  printed `3 10` / `3`, exit 0, 55.0 s wall (compile + link + run) on this box. Re-derived at e62199fce: struct blocks are
  never sealed (0 `seal_block` in sstruct.vs); page writer refuses class 15 (tier.vs:327) and lays unknown blocks out as
  `{:kind :value :slots []}` (tier.vs:248); atom CAS refuses a foreign-page value with -2 (tally.vs:1721-1723); largest bitmap
  class 10,240 B (alloc.vs:548); `EVS1` / `eve.flat`: zero hits in the valuescript tree. Running: memory-cost probe, then four
  suite files (fixed_layout_deftype, fixed_layout_struct, eve_wire, deftype_equals).
- 11:03 PM ET (measured clock; later entries likewise) — MEASURED on this box at valuescript e62199fce, wasmtime 45.0.1,
  fresh scratch dir each run (probe sources reproduced in REPORT appendix):
  - memory kept per element, 10,000 elements in a vector: longs 125 B · 4-key maps 1,568 B (21,449 B allocated per record
    while building) · hinted deftype (int32, float64, boolean) 391 B · unhinted 4-field deftype 730 B.
  - read time per element (nth + field read + float add, 200,000 reads): map keyword read 7,030 ns · struct field 2,064 ns.
  - DEFECT (measured, fresh repro): `(get {[(P. 1 2)] :hit} [(P. 1 3)])` answers `:hit` while `(= [(P. 1 2)] [(P. 1 3)])`
    answers false — a struct contributes nothing to its holder's digest, so the map-key canon collides. hash of the two
    holders is equal too.
  - MINIATURE SUITE: `vs test` over 4 files: eve_wire 105/0 PASS, fixed_layout_deftype 6/0 PASS, fixed_layout_struct 31/0
    PASS, deftype_equals 3/1 FAIL (reproduced twice; the test's own docstring says it is banked failing; not in the receipt's
    117 files). Not a new defect — a known open item, and relevant (declared equals is not consulted by `=`).
  - CORRECTIONS 3-4: "TeaVM lives inside VS" — at this pin TeaVM is three comment lines in scripts/vs-wasm-leg, no tree.
    "VS runs stock Clojure through cohost" — cohost appears only as a README dependency pin (33002018…, not cohost main 508d0e7).
- running: Eve's own `pack` on the JVM over the same 10,000 records (same box) for a like-for-like size and read figure.
- 11:08 PM ET — MEASURED, same box: Eve `eve.flat/pack` on the JVM (atom.broker e8b087ce, OpenJDK 21) over the same 10,000
  records: 101,440 B = 10.1 B/record; `=` to plain: true; read per element: heap 70 ns, flat row handles 1,877 ns (27x) —
  FLAT.md's asymmetry confirmed in shape. First attempt threw (`pack` answers a FlatBatch handle, not the byte array its
  docstring says) — banked as a doc/code disagreement. VS decomposition: bare loop 10 ns · inline byte read 15 ns · byte
  read behind one helper call 1,072 ns · struct f64 field 1,498 ns · nth long 1,679 ns · nth double 2,039 ns · struct
  int32 field 5,375 ns · map keyword 6,034 ns.
- 11:10 PM ET — REPORT.md written (six answers, six ranked opportunities, eight rejections, sequence, appendix). STATUS: COMPLETE
  pending push and remote read-back.

## Phase 2 — fixes, vendoring and measured spikes (operator direction received Nov 15 2026, ~11:30 PM ET)

Clock discipline (second correction): four phase-2 entries below were first stamped with guessed times up to 20 minutes
ahead of the box clock. They now carry times anchored to file modification times and clock reads. Every later entry is
stamped by `date` in the command that writes it.

The lane is no longer analysis-only. The operator's 18 points, as work:

| # | direction | unit |
|---|---|---|
| 1 | make flat objects 10x faster on VS | spikes: cost model, reader levels, compiler levers |
| 2 | not a side library — flat is in-band | everything below goes through Eve-in-VS (`toolchain/eve-kernel`), never a side lib |
| 3 | deftype generates two sister types | follows the Eve vendoring; VS deftype lowering |
| 4, 7, 10 | flat at every deref incl. in-memory atoms; a pure flat heap space; construction outside an atom is flat | flat-heap design + measurement under load |
| 5 | typed columns: yes | spike + measurement |
| 6 | kernel block copier: yes | kernel unit |
| 8 | measure "IR on a flat substrate" (current IR and a streamable/bytecode form) | IR census + flat-packing measurement |
| 9 | flat features measured in 1BRC, allocator out of the pipeline | 1BRC baseline + flat variant |
| 11 | fix the struct digest defect | kernel fix + regression test + probe pair |
| 15 | fix `eve.flat/pack` | Eve release lineage |
| 16 | a flat value may sit inside a VS collection: yes | design input |
| 17 | "VS says no? Are you sure?" — strong Merkle equality is the intent | re-derive, then the defect fix makes equal-field instances `=` by digest |
| 18 | VS vendors Eve from `release/eve-0.9.3.2` in atom.broker; all eve-deftype fixes come in | vendoring unit, measured |

### Phase-2 provenance (measured Nov 15 2026, 11:35–11:50 PM ET)

- `release/eve-0.9.3.2` on johnmn3/atom.broker: tip `67fbb79bfd1fff421aa3410d9eba2731fe4b06b0`, committed Nov 15 2026 11:27 PM ET — the
  branch is MOVING (twelve commits on Nov 15). It is an Eve-only tree (no `vs/`), and it carries `src/eve/flat` (16 files) and
  `doc/flat` (120 files). atom.broker `main` (`e8b087ce`) is the monorepo line; neither is an ancestor of the other within 300
  commits (main has 73 commits the release lacks; the release 129 main lacks).
- Work tree of the release tip: `/home/user/eve-0932`, on branch `claude/vibrant-brown-nkj1q4` (this session's atom.broker branch).
- TeaVM: 50 branches named `lane-m/teavm-*` on atom.broker (plus `public-rescue/lane-m/eve-teavm-adapters`); none named teavm
  among cohost's 165 branches (its integration branches are `release/cohost-on-eve-0932`, `release/eve-in-cohost`, …).
- valuescript branches on the remote: `main` = `release/vs` = `e62199fce`; `release/vs-collation`; two live 1BRC branches
  (`claude/1brc-fixed-costs-4xc6x4` tip Nov 15 11:24 PM ET, `grok/1brc-fold-fix` tip Nov 15 11:31 PM ET).
- HOW VS GETS EVE (read, `scripts/vs-wasm-leg:762-775`, `toolchain/eve-kernel:1-50`): the Eve tree is the directory BESIDE the VS
  tree (`<parent>/eve`, `VS_EVE_ROOT` overrides it in the launcher only); `toolchain/eve-kernel` compiles Eve's `.cljc` INTO
  kernel modules (sets: shipped = `eve.hamt-util`; test sets xxh3, codec, coll, atom, types). On this box `<parent>/eve` is the
  PUBLIC Eve at `4a92129`, which has no `eve.flat`. The README's dependency pin names that same public commit.
- `scripts/check-procedure-current` reads `PROCEDURE UNKNOWN` in the standalone repo: it resolves the repository as the parent
  directory (`REPO="$VS/.."`), which is not a git repository here. Tooling defect of the split, banked for a fix.
- Box: 4 cores, 15 GB RAM. Build prices (toolchain/prices.tsv): kernel-rebuild 1,236 s, link 347 s, land 435 s, probe pair 360 s.
- Helpers for this phase (outside the repos): `/home/user/lane-tools/bench.sh` (one exclusive lock for timing runs and heavy
  builds), `/home/user/lane-tools/bank.sh` (serialized add + commit + push of named paths).
- Nov 15, between 11:41 PM and 11:55 PM ET — operator messages received mid-work, each applied:
  - TeaVM lives on atom.broker `lane-m/teavm-u-repl-j6`, `lane-m/teavm-c1-j6`, `lane-m/teavm-c10-j6` (fetched: tips Nov 15
    11:25–11:29 PM ET; the tree is `multi-bodied/teavm/` — the TeaVM fork, its class library, conformance benches) and cohost
    `main` (`src/cohost/hosts/teavm.clj`: "stock Clojure 1.12 compiled to WasmGC by the campaign's TeaVM fork, running as a
    cohost sister … VS is the primary at all times"). CORRECTION to phase 1: the brief's TeaVM and cohost statements are TRUE on
    those branches; phase 1 only read valuescript `main`, where TeaVM is three comment lines.
  - A sibling lane fixed five layers of JVM-only shapes in portable flat code (release tip commit `aeea95040`); flat HANDLES are
    stubbed off on jank ("not available on this host yet"). Carried into the Eve-on-VS measurement.
  - "VS work belongs in the valuescript repo; VS changes merge to its release branch." MEASURED: valuescript `release/vs`
    (= `main`, `e62199fce`) and atom.broker `main`'s `vs/` hold the same 61,481 file names; exactly 3 files differ in content
    (README.md, repl/repl.vs, scripts/vs-wasm-leg — valuescript's three post-seed commits). Nothing in atom.broker main's `vs/`
    is missing from valuescript. This lane has no VS work in atom.broker: its atom.broker branch carries Eve work only.
- SPLIT-LAYOUT DEFECTS measured on valuescript `release/vs` `e62199fce` (fresh work tree `/home/user/vs-rel`):
  1. `scripts/check-procedure-current` resolved the repository as the VS tree's parent → `fatal: not a git repository`,
     `PROCEDURE UNKNOWN`. FIXED (layout read from git): reads `PROCEDURE CURRENT` standalone, nested (run inside atom.broker
     main's `vs/`) and through a symlinked path.
  2. `scripts/check-js` — one of the pre-commit hook's three fast gates — FAILED standalone: `js-files=75 violations=51`,
     every violation in the five directories the rule means to admit (bench 37, term/hosts 8, hosts/cloudflare 3, bin 2,
     wasm-threads 1), because its rows carry the `vs/` prefix. FIXED the same way: `js-files=75 all admitted -> OK` standalone.
  3. `toolchain/byform-link`, `byform-land`, `fast-loop`, `speed-gate`, `chain`, `eve-kernel` and the `.vs` link tools
     (`dropdel.vs`, `corpus.vs`, `manifest.vs`) assume `<repo>/vs/...`. The live 1BRC lane (`grok/1brc-fold-fix`, commit
     `d29818bbb`, not on `release/vs`) already serves both layouts for byform-land/chain/fast-loop/speed-gate with a
     `toolchain/git-layout` helper, and builds with the checkout directory NAMED `vs` under a parent. Not duplicated here;
     this lane's builds use the same convention (`<parent>/vs`).
- Nov 15, about 11:47 PM ET — round A launched: seven investigations (cost-model, struct-defect, eve-flat, eve-pin, baselines-1brc, ir-census,
  flat-heap), two at a time, every timing run behind one lock. Notes land under `docs/vs-flat-analysis/spikes/<id>/`.
- Nov 15, about 11:57 PM ET — MERGED TO `release/vs` (fast-forward `e62199fce` → `620dcabb8`, read back with `git ls-remote`): the two
  gate fixes (check-procedure-current, check-js). Nested behaviour unchanged: check-js reads `js-files=162 violations=1`
  inside atom.broker main before AND after (`bench/fill-atom.js` at the parent's root — pre-existing, not this lane's).
- PROVENANCE DRIFT measured on `release/vs`: `src/vs/kernel/wasm/kernel-provenance.json` names kernel `8a46f7a7…` (497,163 B)
  and pair `ee761ffa` / `38e0f3cb`; the committed files are kernel `950b8a43…` (386,174 B, `ks_lowered` present), builder
  `d96a5aa5…`, core `d05c7d28…` (the builder manifest's source commit is `498dadd0d`). The provenance file was not rewritten
  by the landings after Oct 31. Banked as a finding; not changed here.
- EVIDENCE for the operator's "VS says no? Are you sure?": yes, measured and coded. `src/vs/kernel/wasm/eve.vs:1141-1158`
  (the seal-equality bits: "IDENT a value not imaged by its content") and `eve.vs:4223-4225` ("… a transient, an instance)
  adds IDENT") make `=` walk and compare a deftype instance by identity; `test/vs/deftype_equals_test.vs` pins that as its
  third assertion. Maps, vectors, sets, records and scalars ARE under Merkle equality; instances are the one carve-out, and the
  map-key lookup does not honour the carve-out — that is the defect. The fix brings instances under Merkle equality.
- Nov 15, 11:59 PM ET (clock read) — queued behind the build lock, in `/home/user/kb/` (the checkout NAMED `vs` under a parent, the layout the link
  driver expects): (1) a control probe-pair link of the unmodified `release/vs` tree — must reproduce the committed builder
  `d96a5aa5…` byte for byte; (2) a control K1 kernel rebuild of the unmodified sources — must reproduce `950b8a43…`. They
  prove the recipes on this box before the kernel fix's one build depends on them.
- Nov 15, 11:59 PM ET — clock correction applied to the four phase-2 entries above (see the note under the phase-2 heading).
- Nov 16, 12:08 AM ET — CONTROL LINK MEASURED (log `/home/user/kb/ctl-link.log`; tree `620dcabb8`, checkout at `/home/user/kb/vs`):
  `records.py check`: definitions 9,247 · stale 0 · doubled 0. `linkstream`: 5,949 definitions, 6,389 modules. `byform-link`:
  template built from records in 262 s (sha `2b9bba51a6111fb0`, the manifest's own), one link round, `byform VALID: 13,984,277 B`,
  unresolved callees CLEAN, arm check CLEAN. **The linked builder is the committed builder byte for byte**
  (sha256 `d96a5aa51e72963b200d7ca76733c7f402c11c9f5b51b5d3085bbaf900b2dded` both). Wall clock 600 s (11:58:16 PM → 12:08:16 AM ET)
  against the ledger's 347 s — 1.73x, with first-time tool compiles and two investigations sharing the box; the two-times stop is
  694 s, so the kernel fix's link runs with the box quiet. The standalone repository builds its own shipped builder on this box
  when its checkout directory is named `vs` under a parent.
- Nov 16, 12:17 AM ET — CONTROL KERNEL REBUILD MEASURED (log `/home/user/kb/ctl-kernel.log`; tree `620dcabb8`, no dirty kernel source):
  `KERNEL_KEYSTREAM=1 scripts/kernel-rebuild` in a fresh rebuild dir, window 160 — 1,715 function bodies, 11 windows, rc 0 in
  324 s (12:12:14 → 12:17:38 AM ET; the ledger's row is 1,236 s, measured Oct 30 on an older, larger kernel); assembled with
  `wat2wasm --enable-threads --enable-exceptions --enable-multi-memory`, VALID, `ks_lowered` present (K1).
  **The rebuilt kernel is the committed kernel byte for byte** (sha256 `950b8a43a141e874a59be3ebce182b51e221aff7dccaa10e1579d398ca74f4b2`,
  386,174 B, both). Both recipes the kernel fix needs are now proven on this box: a difference in the fixed kernel is the patch's.

### Nov 16 2026, 3:03 AM ET — round A ended; everything stopped on the operator's cost concern

Nothing is running. No further agents are launched in this session without the operator's word.

How the seven investigations ended (read from the run's journal and each transcript's last entry):

| investigation | ran (ET) | how it ended | what is on disk |
|---|---|---|---|
| cost-model | 11:49 PM – 1:10 AM | finished | `spikes/cost-model/NOTES.md`, tables, proposed tests |
| struct-defect | 11:49 PM – 1:24 AM | finished | patch (6 commits, 19 files) in `spikes/struct-defect/patches/`; tree `/home/user/vs-kfix`; NOT built into a pair, NOT merged |
| eve-flat | 1:13 AM – 2:34 AM | killed by a server error (529 Overloaded) | two commits pushed to atom.broker `claude/vibrant-brown-nkj1q4` (`676922f23`, `dbe719244`); notes cover the fix and the baseline only |
| eve-pin | 1:24 AM – 2:35 AM | killed by the same server error | `spikes/eve-pin/NOTES.md` through §6; two rows of §6.2 still say PENDING |
| baselines-1brc | 2:34 AM | killed by the same error in its first minute | nothing |
| ir-census | 2:35 AM | killed by the same error in its first minute | nothing |
| flat-heap | 2:36 AM – 3:00 AM | stopped by the lane | three probes and their tables under `spikes/flat-heap/`; no write-up |

Token use, measured (every transcript of this session on the box, one row per model call, summed):
1,749 model calls, 855,098,096 tokens since the session began at 10:56 PM ET Nov 15 — 847,220,629 cached re-reads,
5,725,398 cache writes, 2,148,584 output, 3,485 fresh input. By who: eve-pin 233.9 M, cost-model 191.5 M,
struct-defect 185.7 M, eve-flat 139.4 M, flat-heap 37.2 M, the lane's own loop 67.4 M. The agents each re-read a
context of 390,000–540,000 tokens on every one of 93–430 calls; that is where the tokens went.

### Nov 16 2026, 4:22 AM ET — the struct value fix is built, tested and merged to release/vs

`release/vs` `620dcabb8` → `03afb7404` (fast-forward, twelve commits; read back by `git ls-remote`). The same commit
is `lane-m/vs-struct-value`. Done by the lane alone, no agents: scripts in `/home/user/lane-tools/struct-*.sh`, logs in
`/home/user/kb/struct-*.log` on the box.

- Build: kernel rebuild 315 s; core.vs harvest 257 s; the program-runtime port re-encoded 32 defns a process in 409 s
  (one a process ran at about 0.5 defn/s and was stopped); parity 2811/2811; records check stale 0 · doubled 0; link
  VALID in about 4.5 min (template 44 s); land 415 s after taking the 1BRC lane's layout fix `d29818bbb`.
- Tests on the built pair: kernel-direct 13/13, 8/8, 4/4, 29/0, 20/0; struct_value_test 119/0 and
  struct_value_digest_test 23/0 under `vs test`; flips 17/0; key operations 47 run, 1 trap (`.indexOf`, unchanged);
  30 related files pass; older reds unchanged (deftype_equals #39, fin_u15_hash, three files uncompilable here).
- Corrections banked the same night: the consolidated report first presented stand-in numbers as findings about
  flat, and called packing at deref unaffordable from a user-level loop. Both are corrected in REPORT.md.
- Not started: making Eve's flat objects fast on VS. Eve's flat code has not loaded on VS on this box.

### Nov 16 2026, 5:18 AM ET — Eve vendored into the valuescript repository; a correction about "Eve in VS"

- **Correction, banked.** Through the night the lane reported that VS held no Eve source. That was the valuescript
  repository only. Eve's source was vendored beside `vs/` in atom.broker as `eve/` until the extraction removed it
  (`201286bb6`, Nov 10: 2,307 files); the valuescript repository was seeded from `vs/` alone four days later
  (`040cea4ba`); atom.broker main has Eve, flat included, at its root again since `e8b087ce3` (Nov 14). The operator's
  own census (`docs/vs-eve-dup-census/CENSUS.md`, branch `lane-m/vs-eve-dup-census`, Nov 7) is the record of what is
  shared: collection storage and equality/hash are one implementation; STM, atom and sorted collections are divergent
  pairs; Eve's deftype, collections and atom are not functional on VS.
- **Vendored.** `release/vs` `03afb7404` → `5815b56d2`: `vendor/eve` = `release/eve-0.9.3.2` @ `e31a079875ff`, 141 files,
  manifest + `scripts/vendor-eve --check` (CURRENT); the launcher and `toolchain/eve-kernel` read VS_EVE_ROOT, else
  vendor/eve, else the tree beside vs/. Gates: wasm-ratchet OK, intern-table OK, check-js OK. Tests on it: eve_wire,
  fixed_layout_struct_test, struct_value_test pass. A program requiring `eve.flat.contract` loads it from vendor/eve.
- **User macros.** Reproduced: the CLI's session compile traps on any defmacro on `release/vs`. Cause measured (four
  combinations): it needs a `:redef` image and the C host's `--exec-load abi`. Launcher change on
  `lane-m/vs-session-macros` (`698bc7541`, not merged): a three-form macro program runs in 3 s. Eve's own adapter
  `eve.host` still traps under it (238 s); not root-caused.
