STATUS — B — 2026-12-07 15:55 ET
Base: origin/main 8062c6b678 (VERIFIED, fetch 15:47 ET). Host: my own cloud container (4 cores, 15 GB, 59 GB free), not the box:
  no wasmtime, no wabt, no native launcher, no heavy.lock here. John (15:20 ET): source edits here, the K-1 pair and its wasmtime
  checks on the box; INTEGRATOR.md does not exist yet (no W0 note) — this READY is against 8062c6b678 and merges main when W0 lands.
Moved: B1 source on disp-1207/b-loader fddf32f183 (the branch name John gave; the brief said b-k1).
  Kernel (program_runtime.vs, four rows APPENDED LAST after bin_of_key, no index moves), each a `prog:` export = a symtab
  override row (kind 3), found by name as f<i> in a :direct or :redef pair:
    ThreadUnsafeLoadScratch(n) -> a block of n bytes (leg!buf; a call temporary of the calling thread, rule 12 a-d)
    vs.load.intern(block, n)   -> the leaf (leg!intern), the block freed
    vs.load.rowname(k, name)   -> rowname, RAW k (kernel_rowname's uzp reads vs-boot's KBASE+line >= 64 KiB as a block)
    vs.load.rowarity(k, a)     -> rowarity_put
  DEVIATION from the ABI's first text (now rewritten in docs/dynamic-link-abi.md §3, §4.5 added): the scratch is a FUNCTION, not an
    exported global — a port global has no symtab row outside a :redef link, a global read before the image ran is 0 (the native
    leaf arm wrote at it unchecked), and program_runtime.vs owns no globals (a global would also move kernel.wasm/thread_word.vs).
    Same pattern as the shipped `__vs-lit-intern` (leg!buf -> leg!intern -> free_sized).
  Loaders: vs-embed-native.c load_leaf/load_name + leaf arm (ENGINE); vs-boot.c --write-manifest writes
    `<path> <fn|form> <name> [<arm> [<fname>]]` (arm = the record's arity= | 65536 for rest=1), the boot names each fn line with an
    arm before its load, --measure counts a leaf resolvable with no guest call (ENGINE); vs-embed.c leaf arm + --manifest/--root
    (the b4 patch's manifest boot, spike env switches replaced by the columns); docs/image-runner/node_records.mjs same contract.
  VERIFIED here: TIER1 GREEN (pre-commit hook); cc -fsyntax-only -Wall: vs-boot.c + vs-embed-native.c clean (4 errors, all in
    vs-interp.c against a stub vs-interp-adapters.h, = the unedited tree's 4), vs-embed.c 0 errors 0 warnings against the
    wasmtime 45.0.1 C API headers (crates.io wasmtime-c-api-impl 45.0.1); node --check; key-touch.sh (C's) on b-loader:
    fast-forward, key-touching yes (src/vs 1, src/term 1), engine-sources changed (vs-boot.c, vs-embed-native.c), kernel yes;
    git merge-tree b-loader x a-veq 523b…: clean.
  NOT VERIFIED: nothing built or run — no pair, no census, no boot. Unit 1's bar and the new-body rows are K-1's.
CORRECTION (phantom rule 3) — blocker 4 fix 3 "ses_wrec emits leaves as l.<bytes> imports" is NOT made, and should not be in the kernel:
  - the session's m<k>.wasm are its WORKING form, read for their raw i32.const leaf addresses by three consumers: ses_leaves w 2
    (lazy install's ses_inc, boot.vs), THE LINK's delta flavor (the (address · len · bytes) list ses_wrec writes), and
    records.py canonical() (asserts a session module imports no global). Rewriting them breaks all three plus the fast loop.
  - the portable form already has its producer: records.py canonical() (address -> global.get of an `l`.<bytes> import), which
    every records/ entry passes through (write_unit :913), so every `vs release delta/cut` record (delta-from-tree reads records/**)
    is already position-independent. reloc.py was a stand-in for canonical() on the spike's raw-module route (b4.sh fed the
    producer session's m<k>.wasm straight to the loader).
  - consequence: the per-change release route (REPORT §9) must mint the changed records through canonical() (or harvest), never
    ship m<k>.wasm. B3 proves the new bodies on the real path (records/ -> delta -> manifest), not on raw session modules.
  If John wants the session itself to emit canonical modules, that is a design decision (it changes the fast loop and the delta
  link), not a K-1 row: ask before building it.
For K-1 on the box (one pair, after the cut-off; commands, not a JOB yet — the pair is K-1's, rule 22):
  vs-boot --write-manifest records src/vs/core.vs > core.manifest
  vs-boot --measure --manifest core.manifest --dir <h>::/ valuescript-dev.wasm   -> want `M bind refused 0`, `M bind leaf-interned 24867`
  vs-boot --exec-load abi --manifest core.manifest --dir <h>::/ valuescript-dev.wasm session exec lazy session.vs <<< 'eval 1 13 (str (+ 1 2))'
    -> want 0 `X … UNRESOLVED` rows, `M named 0 · not named 0` (core has no arity=), R row `3`
  then B3's six rows (REPORT §2m) with a harvested delta's records (arity= present -> named).
READY disp-1207/b-loader fddf32f183 base=8062c6b678 key-touching=yes kernel=yes engine=yes(vs-boot.c vs-embed-native.c: needs packs) verified=TIER1 GREEN, cc -fsyntax-only -Wall (vs-boot.c, vs-embed-native.c, vs-embed.c vs wasmtime 45.0.1 headers), node --check, key-touch.sh, merge-tree with a-veq clean — this container not-verified=no pair built, no census, no boot, no new-body proof (all K-1/B3 on the box); ses_wrec fix 3 not made (CORRECTION above)
Next: compose disp-1207/k1 = main(post-W0) + b-loader + a-veq (+ a-p5 when it exists on origin) for the Tue 8:00 PM ET cut-off; B4a
  (binary builder rows) and B4b (linear `binary`) source for K-1 next, here.
Decision for John: none blocking. Confirm (or overrule) the ses_wrec correction above.

STATUS — B — 2026-12-07 15:53 ET
CORRECTION (my own, two items) — disp-1207/b-loader 95e6cd1e47 (docs/comments only, no code change):
  1. My 15:55 note and fddf32f183 named toolchain/records.py canonical() as the minter of portable (l.<bytes>) leaves. Wrong
     citation: docs/procedure.md:27 — no Python or bash records tool is a step of the procedure; vs build's minter is
     src/vs/toolchain/records.vs `canonical` (:1732, called by `records write` :1928). The ses_wrec argument stands on the
     .vs port unchanged; ABI §4.5 and my loader comments now cite it.
  2. I said records.py "arrived" in 42a917811 (2026-12-04): a shallow-clone artifact (that commit is this clone's boundary,
     no parent). GitHub history (43 commits on the path): it came in with the valuescript seed 040cea4ba5 (2026-11-15, the vs/
     tree from atom.broker), last touched 2026-11-24.
  Python still live on main (found, not changed — not B's scope): toolchain/session-start.vs:135 hashes records.py's bytes
  into the install bundle's cache key; scripts/vs-wasm-leg:925/1026 hashes records.py + served-stream (Python, which imports
  records.py) for the served stream; toolchain/kernel-records is Python. 165 .py files on main.
READY disp-1207/b-loader 95e6cd1e47 base=8062c6b678 key-touching=yes kernel=yes engine=yes verified=as 15:55 + TIER1 GREEN on 95e6cd1e47 not-verified=as 15:55
STATUS 2026-12-07 (ET, after 16:37) — disp-1207/b-loader 72e7216da (on 95e6cd1e47). John's direction: finish "fix the record loader
  and the kernel at their producers"; ses_wrec is the other agent's (not touched by B). New: the PRODUCER of the boot manifest a
  hydrated release walks. Found (static, src/vs/toolchain/release.vs at 8062c6b678): `fold` appended `<entry> fn <name>` for EVERY
  entry a delta wrote (record, deps, built/ stamps; all `fn`, no arm) and `release base` wrote no boot manifest — so the real
  path (`vs release` cut + hydrate) never gives the loaders a row they can name. Fix written (boot-rows / base-manifest / fold, +
  release_test `boot-manifest`), banked as docs/image-runner/b1/release-boot-manifest.patch + JOB.md: it edits both release.vs
  files, which stales toolchain/release.pin, and tier 1 refuses the commit until the tool is recompiled + re-pinned (box: apply,
  `bin/vs test test/vs/release_test.vs`, `bin/vs compile toolchain/release.vs`, toolchain/release-pin, commit; `release push` is
  the integrator's). NOT VERIFIED (no VS runner here; `git apply --check` clean).
  Named gap (not fixed): vs.core records carry no `arity=` (0/2,826), so a changed vs.core def boots loaded but unnamed; the arity
  comes from the session's `A` rows into `records write` (records.vs ~1956) — the session's producer.
READY disp-1207/b-loader 72e7216da base=8062c6b678 key-touching=yes kernel=yes engine=yes verified=TIER1 GREEN on 72e7216da not-verified=release patch untested (JOB), K-1 pair not built
STATUS 2026-12-07 (ET) — K-1 SOURCE COMPOSED: disp-1207/k1 dc6bfc121a = main 8062c6b678 + b-loader 72e7216da (fast-forward)
  + a-veq 03ba758adc + a-p5-seal 1424c0db6f; all merges clean (program_runtime.vs auto-merged), TIER1 GREEN on dc6bfc121a.
  Flag for the pair build (A's design, not changed by B): a-p5-seal adds a FUNCTION IMPORT to program_runtime.vs
  (`kernel/coll_seal_pending`, line ~150), which shifts the index of every function the module defines by one; B's rows are
  appended last. ARM-CHECK / UNRESOLVED-CALLEES judge it.
  Not in k1 yet: ER-14 B4a–c (not written; cut-off per INTEGRATOR.md, which does not exist yet — proposed Tue Dec 8 8:00 PM ET);
  the release boot-manifest patch (box JOB, docs/image-runner/b1/, not kernel). k1 is re-composed (normal merge, no force) if
  B4 rows land before the cut-off.
JOB (box, heavy.lock, one pair): build the K-1 pair from disp-1207/k1 (docs/procedure.md; [price:landing-kernel] ~2,472 s last
  recorded, TWO-TIMES STOP); prove ARM-CHECK + UNRESOLVED-CALLEES CLEAN; vs test of the touched kernel rows; run_cache_key_test,
  escape_analysis_test, A's P5 §4 list, vs_bin_test 35/35, u1b_crypto_binary_test, binary_*; `vs build` records check stale 0 ·
  doubled 0; then unit 1's bar: `vs-boot --measure --manifest core.manifest` prints `M bind refused 0`, 0 `X … UNRESOLVED` rows.
  The front seed is untouched (no front.sources file edited on k1).
READY disp-1207/k1 dc6bfc121a base=8062c6b678 key-touching=yes kernel=yes engine=yes verified=TIER1 GREEN, clean merges not-verified=no pair built; every runtime claim of b-loader, a-veq, a-p5-seal
STATUS 2026-12-07 (ET) — CORRECTION of my previous STATUS: I banked the release boot-manifest fix as a patch + box JOB because
  tier 1 refused a release-tool edit without a recompile; John: that refusal is a bug, an artifact of the pin's first version.
  Fixed at its producer: scripts/check-release-pin (now bash; same keys, VERIFIED against the pin of 8062c6b678) keeps RED on
  every commit only what guards a user (bin/vs's runner compiles nothing; the wasm row is well formed — negative cases VERIFIED on
  a scratch copy); a pin older than the sources is a NOTE; the landing gates it (scripts/gate-battery gate 21, --strict) and
  re-pins there. The release fix itself is now committed (src/vs/toolchain/release.vs boot-rows / base-manifest / fold;
  toolchain/release.vs base!; release_test boot-manifest — NOT VERIFIED, no VS runner here). JOB.md marked superseded.
  K-1: disp-1207/k1 fb92222d3 = previous k1 + b-loader 484f706b5 (normal merge). At K-1's landing: compile the release tool,
  toolchain/release-pin, bin/vs release push (gate 21).
READY disp-1207/b-loader 484f706b5 base=8062c6b678 key-touching=yes kernel=yes engine=yes verified=TIER1 GREEN; pin-check port keys and RED rules not-verified=release_test boot-manifest; K-1 pair not built
READY disp-1207/k1 fb92222d3 base=8062c6b678 key-touching=yes kernel=yes engine=yes verified=TIER1 GREEN, clean merges not-verified=no pair built; release tool not re-pinned (landing step, gate 21)
CORRECTION 2026-12-07 (ET) — my previous STATUS called a bash port of check-release-pin a fix. Bash and Python are not the
  project's languages; that was fake work. Now: toolchain/release-pin.vs (ValueScript: `keys`, `check [--strict]`, `pin`)
  replaces scripts/check-release-pin (Python, then my bash) and toolchain/release-pin (bash), both deleted. Gate 21 runs it at the
  landing via `bin/vs run`; tier 1 compiles nothing and no longer reads the pin. NOT VERIFIED (no VS runner here): at the landing,
  `keys` must print source c3c121d2… / direct 290528d4… on 8062c6b678's release.vs files, then gate 21.
READY disp-1207/b-loader 74738be0d base=8062c6b678 key-touching=yes kernel=yes engine=yes verified=TIER1 GREEN not-verified=release-pin.vs, release_test boot-manifest, K-1 pair
READY disp-1207/k1 bd83b5c78c base=8062c6b678 key-touching=yes kernel=yes engine=yes verified=TIER1 GREEN, clean merges not-verified=no pair built; release tool re-pin is a landing step (gate 21)
STATUS 2026-12-07 6:20 PM ET — VERIFIED on this box with main's pinned linux-x86_64 engine (bin/vs fetched it; vs-aot rebuilds on
  the host cc, VS_HOST_CC=1, since wasmtime is absent here): toolchain/release-pin.vs `keys` prints the committed pin's keys on
  8062c6b678's sources (c3c121d2… / 290528d4…); check/--strict OK on main, NOTE/FAILED exit 1 on b-loader; release_test with
  b-loader's release sources passes (44 assertions; a broken boot-manifest expectation fails it). Receipt:
  docs/receipts/2026-12-07-b-loader/release-pin-and-boot-manifest.txt. Not yet run: the K-1 pair, the loaders (vs-boot, vs-embed).
READY disp-1207/b-loader d686cf4311 base=8062c6b678 key-touching=yes kernel=yes engine=yes verified=release-pin.vs, release_test (receipt) not-verified=K-1 pair; loader C on a pair
READY disp-1207/k1 2ecb757f35 base=8062c6b678 key-touching=yes kernel=yes engine=yes verified=TIER1 GREEN, clean merges, release-pin.vs + release_test not-verified=no pair built; release tool re-pin is a landing step (gate 21)
STATUS 2026-12-08 1:50 PM ET — K-1 rebased on main 0bb9c5dbd42 (merge 39f198b5985; main has not moved since, so the
  landing is a fast-forward). Probe pair 86ef35511f77301e: kernel 480ad4dcd2efab17. VERIFIED on this box with the merged
  engine built from source (VS_HOST_CC=1):
  - RECORDS-CHECK definitions 19180 · stale 0 · doubled 0;
  - ARM-CHECK sites=28010 … unserved=9 -> CLEAN; UNRESOLVED-CALLEES sites=1110 … stale=0 -> CLEAN;
  - SPEED-GATE (the gate's method, by hand): new 16.40 s, main 358502 16.16 s, ratio 1.014 (tol 1.036) -> PASS;
  - 22/22 named files PASS, among them vs_bin 35/35, attestation, meter_input, net_walk 334, struct_value_digest 23,
    merkle_sorted 142, merkle_eq, merkle_diff 3198 and binary_abi 101;
  - unit 1's bar: `vs-boot --measure --manifest core.manifest` gives `M bind refused 0` and 0 X UNRESOLVED rows;
  - the front seed re-minted, 28/28 current (1aa15a1720c).
  Fixed on the way:
  - P5 crossing #11 (rt-block-image, the meter opening, walk value-key, attestation_test);
  - vs.merkle's three twice-defined fns;
  - merkle_sorted's first ns form;
  - binary_abi_test brought to docs/abi.md.
  Receipt: docs/receipts/2026-12-07-k1-probe-b/README.md. NOT VERIFIED here:
  - wabt parity of the WAT-free kernel (no wat2wasm on this box), so `vs build --land` refuses by its own gate;
  - the packs: engine sources changed (vs-boot.c, vs-embed-native.c), so main moves only with new linux-x86_64 and
    darwin-aarch64 packs. That is the pack builder's: K-1 waits on its branch.
READY disp-1207/k1 c05d6947f47 base=0bb9c5dbd42 key-touching=yes kernel=yes engine=yes verified=probe 86ef3551: records stale 0 doubled 0, ARM+UNRESOLVED CLEAN, speed 1.014 PASS, 22/22 named files, unit-1 M bind refused 0, front seed current not-verified=wabt parity (no wat2wasm here; --land refuses); packs (pack builder)
STATUS 2026-12-08 2:55 PM ET — units 10 and 11 on `disp-1207/b-u1011`, merged with main 49a4d2467ce (67248cebc8a, Tier 1
  GREEN). Bars measured on this box (receipt: docs/receipts/2026-12-08-b-u1011/README.md):
  - unit 11: three cached full-set packs (112,020 records, 87,019,032 B) 9.20 / 9.39 / 9.35 s against the 10 s bar; every
    jar sha256 2757a97c…, the uncached pack's before the change; build_jar_test 90 passed, 0 failed. The first cut met
    identity and missed time (46–47 s): the fix is a one-leaf zip64-store and the cache walked beside the sorted entries.
  - unit 10: the probe (a `timeout`-grouped grandchild under `vs-aot --host`, killed by `flock L timeout 15`) leaves no
    orphan and frees L; the control engine without THE TREE leaves both. `flock L timeout 60 bin/vs build --link
    <scratch>` (warm) leaves nothing, L free. NOT reached: a kill while byform-link runs (the records check alone is
    ~3.5 min here). ENGINE edit: rides the engine pack.
READY disp-1207/b-u1011 67248cebc8a base=49a4d2467ce key-touching=yes kernel=no engine=yes verified=unit 11 bar (sha256 equal ×4, cached 9.20–9.39 s), build_jar_test 90/0, unit 10 probe + control + warm 60 s build kill, Tier 1 GREEN not-verified=darwin (unit 10 is a Linux-only no-op there); kill during byform-link; packs (pack builder)
STATUS 2026-12-08 3:45 PM ET — K-1 follows main 49a4d2467ce (merge 2a20b831851, Tier 1 GREEN). Main's move brought no
  source or records change (the pair, the front seed, pin.h, check-pin, the tracked pre-push, CLAUDE.md), so probe
  86ef3551's verification stands for the merged tree. The one conflict was the front seed: K-1 changes run.vs and
  seslink.vs, so main's seed read them stale; re-minted from the merged tree with its committed pair, 7,342,522 B sha
  0757c48fc8c80a36, 28/28 rows current, adopted byte-identical by a fresh cache (`vs count` 0.71 s).
READY disp-1207/k1 2a20b831851 base=49a4d2467ce key-touching=yes kernel=yes engine=yes verified=probe 86ef3551: records stale 0 doubled 0, ARM+UNRESOLVED CLEAN, speed 1.014 PASS, 22/22 named files, unit-1 M bind refused 0; front seed current over 49a4d2467ce not-verified=wabt parity (no wat2wasm here; --land refuses); packs (pack builder)
