# K-1 probe pair — agent B's run on the session box (2026-12-07 ET)

Tree: `disp-1207/k1` (vs-aot native front, VS_HOST_CC=1). Box: 4 cores, 15 GB, no wasmtime, no wabt
(`which wasmtime wat2wasm wasm-objdump` empty). Times US Eastern.

## What ran, and its own lines (VERIFIED here)

| step | command / where | result |
| --- | --- | --- |
| kernel census, program_runtime.vs | `vs build build <tree> --jobs 4 --link <work>`, `vs-build.vs` `kernel-leg` | `KERNEL-CENSUS: src/vs/kernel/wasm/program_runtime.vs k1 · defns 3179 · written 3179 · refused 0 · failed 0` (7:25–7:43 PM, 18 min) |
| kernel records | the same build, `toolchain/kernel-records.vs` as its own process | `KERNEL-RECORDS: vs.kernel.wasm.program-runtime 3179 defns + context` (records committed `52696e4ec`) |
| parity | — | NOT RUN: no wat2wasm on this box; `--land` refuses the port until it runs |
| records check | the same build | `RECORDS-CHECK: definitions 19089 · stale 0 · doubled 0` (8:02:18 PM) |
| link | `vs.main.seslink/link-stream!` | FAILED at the template (8:05:52 PM): `bake: kernel.coll_seal_pending not a kernel export` |

## Why the link stopped

A's P5 seal (`be83b90bc`, `3aaac48db`) changed the kernel module's sources (eve.vs, hamt.vs, hmemo.vs, attest.vs;
also tally.vs and header-map.vs since `c3e865e49c6`), and program_runtime.vs's port now imports
`kernel/coll_seal_pending`. The installed `kernel.wasm` (sha16 `6a2635761dd132a6`) predates them. The pair needs
`vs build … --kernel`, whose kernel leg is `scripts/kernel-rebuild` (wasmtime) + `wat2wasm` + `wasm-objdump`: none on
this box. `runtime.vs` has no net change since `c3e865e49c6`; the installed (K1) `runtime.wasm` stays.

**The K-1 pair is built on the box with the pinned toolchain:**

```
VS_HOST_CC=1 bin/vs build build <tree> --jobs 4 --link <work> --kernel
```

(the census above is kept: `.work/vs-build-k/program_runtime/encode.key` — the port's sha, ke.wasm's sha, k1 —
reuses `encode.out` on an exact match.)

## The WAT-free kernel leg (`vs-build.vs` `kernel-wasm-leg`) — the K-1 kernel, 2026-12-07 ET

`vs-to-wat.vs census` writes the kernel module's context and defns (MEASURED: items 2755 · defns 1838 · context 113566 B
· lossy 0 · multi-line 0 · one memory data, dropped 2772; 13 s).

The served `vs.wasm.encode` (a compiled census tool links the pair's, `compose.vs` `art-has-ns?`) refused 23 defns —
atomic-rmw-or ×6, atomic-rmw-and ×6, atomic-rmw-xchg ×4, atomic-fence ×3, rotr, i32-popcnt, i32-extend8-s, i32-clz —
and trapped on rb_assoc (defn 532). Fixed at the producer, `src/vs/wasm/encode.vs`:

- the atomic rmw and/or/xchg arms and atomic.fence; i32/i64 rotr; i32 clz, popcnt, extend8_s (`a0e3b39f1e9` …
  `545508a96e3`);
- rb_assoc's trap was the untyped one-armed `wasm/if` (if-type read `form-nth 3`); it emits `0x04 0x40` now;
- i64.store32 (0x3e; under K1 `ks_store32` over the wrapped value, transpile.vs `$ks_store64:32`) and the f32/i32
  reinterprets 0xbe/0xbc (`9f9746ddb23`).

The census runs in the dev image's session (THE FAST LOOP), so it uses the tree's encoder, not the served one:
`vs-build.vs` `session-census!` loads encode.vs, bytes.vs and kencode.vs (`vs.toolchain.kencode`, kernel-encode's
helpers) into `valuescript-dev.wasm`'s session, then 100 defns a request. MEASURED: written 1838 · refused 0 · failed 0,
19 chunks, 1 m 55 s.

`kernel-assemble.vs` needed the kernel's global literals: an i64 one is a BigInt (`PRIME32_1 2654435761N`), an i32 one
can be past 2^31 (`H1_INIT 3144134277`) (`988bd35176c`). The module (`6a387ce4311`): 325,471 B · types 60 · imports 1
· funcs 1839 · exports 967 · K1; `toolchain/validate.vs` reads it valid; it exports `ks_lowered` and
`coll_seal_pending` (VERIFIED). Its parity with kernel-rebuild + wabt is NOT RUN (no wabt here); the shipped
kernel.wasm is 405,728 B, so the two are not the same bytes, cause not yet known.

## A producer defect found on the way

A windowed program's call of a served library fn at 7 or 8 arguments throws `Wrong number of args` (the pair has no
dispatcher at 7 or 8, `docs/dynamic-link-abi.md`). Repro (tree `disp-1207/k1` `79ab9547c`, vs-aot native, fresh):
a probe compiled past `VS_COMPILE_WINDOW_BYTES` calling `vs.toolchain.records/kernel-records` (8 args) threw, direct
and by apply; the same call unwindowed wrote 3179 defns + context. `vs-build.vs` runs `toolchain/kernel-records.vs`
(compiled whole) as its own process instead.

## The K-1 link over the WAT-free kernel (2026-12-07 9:16–9:38 PM ET, `1e48d128a83`)

- The corpus harvest of encode.vs's 14 records died `proc: wasmtime: No such file or directory`: `vs build` started
  session-start's SESSION under wasmtime. Fixed: `harvest-argv` passes `--aot` (the native launcher) where wasmtime is
  absent (`1e48d128a83`). Then `HARVEST: src/vs/wasm/encode.vs · stale 0` and `RECORDS-CHECK: definitions 19089 ·
  stale 0 · doubled 0` (VERIFIED); the records committed as `a741ae6a228`.
- The link over kernel.wasm `ebe0484bc334187e`: the template assembled (`TEMPLATE: built from records … 1855745 B sha
  8c539e363a69bc4d`; the `kernel.coll_seal_pending not a kernel export` failure is gone), `pairlink rc=0`, DROPDEL-VERIFY
  OK, `link round 1 … verify rc=0` (+609 s) (VERIFIED). Then `STOP link: ran 720s, past 2x its ledger price (351 s)`,
  during the final validate of byform.wasm (20,383,495 B).
- Diagnosis: the priced window held five tool compiles from source into a fresh `<work>/tools` (wat-port 02:26:59,
  kernel-assemble 02:27:21, bake 02:28:56, dropdel 02:30:21, validate 02:36:39 UTC, each with its first native build);
  the template's native build alone was outside the price. Fixed at the guard (`3b18a1d86ca`): a tool's compile and a
  module's first native build are outside the price, the deadline moved by their wall, as the template's was. A
  helper's compile ran beside the link from 02:26 UTC (a 65 MB native build); the rerun runs alone.

## THE SPEED GATE: K1 INLINE (2026-12-07 10:35 PM – 2026-12-08 3:50 AM ET)

Box: 4 cores, no wasmtime / wat2wasm; vs-aot native, engine built from the tree with host cc (`VS_HOST_CC=1`).

- Run 7's land (VS port, `0a4ffdc3a35`) passed every step through SYMTAB-VERIFY, then `SPEED-GATE: new 1e7a37172cb1e8d1
  23.69 s · previous 919a8118a56dc79c 19.38 s · ratio 1.22 (tolerance 1.036) -> STOP` (VERIFIED; three rounds agreed).
- Merged origin/main (`730a7b73611`: its pair 358502397c1a0ff0 carries the finished ESC analyzer, speed 1.01 PASS) and
  disp-1207/c-first-run (`bb04e3bcbe3`). Probe pair 0194eab351deda84 against 358502397c1a0ff0, both whole-builder
  templates, the gate's probe and input: 21.74 s vs 19.24 s, ratio 1.13 (VERIFIED) — the slowdown is K-1's own.
- Callgrind over a 2 MB slice: the probe's own `hex` costs 911,793,170 Ir in both; `U_916` (ks_load32) 733,750,650 vs
  58,583,466, called 8,875,247 times from one kernel row (`U_1030`) that main's pair reads inline. The generated C:
  main's row tests the `KS_ON_G` global and loads plainly; K-1's calls the shim on every access.
- Cause: transpile.vs's K1 INLINE (2026-10-29: in a module that defines KS_ON_G a lowered access reads the flag
  inline) was never carried into encode.vs, the WAT-free census's encoder. The K1-INLINE-less kernel ebe0484bc334187e
  was 325,471 B against main's 405,728 B. Fixed in `b9652ab0230`: the load / store arms emit transpile's block, temps
  `__ksp` / `__ksp<k>` / `__ksv<k>` declared after the locals in its registration order. Kernel 480ad4dcd2efab17,
  405,886 B, valid (VERIFIED). Wabt parity: NOT RUN (no wat2wasm here) — the byte check of these bodies is the box's.
- Probe pair 4c3a68352a636fcf (`2b0fb9adec0` records) against 358502397c1a0ff0: new 18.58 / 17.30 / 17.96 s, previous
  17.70 / 17.61 / 18.44 s — fastest 17.30 vs 17.61, ratio 0.98, PASS by the gate's rule (VERIFIED). Its link:
  `ARM-CHECK: sites=27018 names=59 arms=561 unserved=9 -> CLEAN`, `UNRESOLVED-CALLEES: sites=1110 names=45
  allowed=1110 stale=0 -> CLEAN` (VERIFIED).
- `vs build --land` here REFUSES: `kernel parity NOT RUN for program_runtime (no wat2wasm on this box)` — the merge
  re-encoded seven program_runtime bodies (f1184 leaf_of_buf leaf_seal mfn_call mfn_calln mfn_door pconcat_tab,
  `80861ce9eff`) that no wabt has checked. The landing runs on a box with wabt 1.0.39.

## After main (0bb9c5dbd42): the probe pair 86ef35511f77301e (2026-12-08 10:43 AM – 12:50 PM ET)

Provenance:
- Tree: `disp-1207/k1` at `a4a62687a17`, which carries the merge `39f198b5985` of origin/main 0bb9c5dbd42, the
  `rt-block-image` seal `5fff9a57b4b`, the meter opening `235fe74fb08` and the attestation test `58a0fb467f8`.
- Engine: built from the merged `src/engine/aot` with `VS_HOST_CC=1`. Main's pinned pack is older than K-1's
  `vs-embed-native.c`, so the launcher refuses that pack on this branch (exit 69).
- Box: 4 cores, no wasmtime and no wat2wasm.

The build: `bin/vs build build <tree> --jobs 4 --kernel --link …`, 10:43–11:14 AM ET.
- `VS-BUILD stale set: 2 records in 1 files` (program_runtime).
- program_runtime: `defns 3189 · written 3189 · refused 0 · failed 0 · parity NOT RUN`.
- `RECORDS-CHECK: definitions 19180 · stale 0 · doubled 0`.
- `KERNEL-LEG: kernel.wasm 480ad4dcd2efab17 405886 B · defns 1838 · valid · K1`. The kernel is unchanged: this round's
  edits are in program_runtime.
- `VS-BUILD linked …/byform.wasm 86ef35511f77301e`.
- `ARM-CHECK: sites=28010 names=59 arms=561 unserved=9 -> CLEAN`.
- `UNRESOLVED-CALLEES: sites=1110 names=45 allowed=1110 stale=0 -> CLEAN`.

THE SPEED GATE: the gate's method run by hand (`vs-build.vs` land), 11:18–11:20 AM ET. The probe was compiled by each
pair and run 3 times each, alternating, over the known 162,000,000-byte input; both pairs printed `d8d7883ef49a240c`.
- New 86ef3551: 16.41, 16.56, 16.40 s.
- Previous 358502 (main): 16.51, 16.16, 16.32 s.
- Fastest 16.40 / 16.16 = **ratio 1.014 (tolerance 1.036) → PASS**.

The 22 named tests, core-less on the probe (`VALUESCRIPT_PATH`, `VS_TEST_TIMEOUT=600`), 11:20 AM – 12:29 PM ET:
`VS-TEST: files=22 pass=16 fail=4 walled=2`. Before the merge it was `pass=14 fail=3 walled=5`. Since then:
- vs_bin_test timed out in the suite and passes alone through `bin/vs test`: `PASS (35 passed, 0 failed)`, 2 min 19 s.
- net_walk (2 failures) and struct_value_digest (4) were fixed at `5e792113b39` (below). Rerun on the probe:
  `PASS net_walk (334 passed, 0 failed)` and `PASS struct_value_digest (23 passed, 0 failed)`.

The baseline: the same eight files on main's pair 358502, same setup, 10:01–10:25 AM ET.
`files=8 pass=2 fail=1 walled=5`; attestation and meter_input pass there.

| file | main 358502 | K-1 4c3a6835 (before) | K-1 86ef3551 (now) |
| --- | --- | --- | --- |
| attestation | PASS | 80/2 | PASS 82 |
| meter_input | PASS | 103/21 | PASS |
| merkle_eq | WALLED `java.lang.Long/parseLong` | same | PASS |
| net_walk | WALLED compile rc 1 | WALLED "its SHA is 0000…" | PASS 334 |
| struct_value_digest | WALLED `vs.base.net.bytes/from-b64` | same | PASS 23 |
| binary_abi | 97/2 | 97/2 | 97/2 |
| merkle_sorted | WALLED form 433 `eve.net.bytes/unhex` | same | WALLED form 24 `vs.net.blobs/walk-all` |
| merkle_diff | WALLED compile rc 1 | WALLED compile timeout 600 s | same |

What was fixed, each at its producer:
- **P5 crossing #11** (P5-seal.md §6, open until now). Three readers read a pending block's own SHA raw:
  - `rt-block-image` seals first (`5fff9a57b4b`);
  - meter's `opening` fills deferred bands from the kernel image (`235fe74fb08`);
  - walk's `value-key` seals through `rt-seal-verify` (`5e792113b39`);
  - attestation_test reads through `h/seal-verify` (`58a0fb467f8`).
- **`vs.merkle` defined `map-diff!`, `vec-diff!` and `vchild` twice.** The claim checker's later definitions replaced
  the diff's: 'Wrong number of args (4)', and a silently wrong `vchild`. The claim checker's are now `claim-*`
  (`5e792113b39`). Main has the same defect.

Not K-1's, still red:
- **binary_abi 97/2.** A ruling conflict. The analyzer lowers a user namespace's `.substring` to `vs.core/char-subs`, char
  indexes (UP1 host-surface c6283). The test asserts UP1 A1's byte span. It fails identically on main.
- **merkle_sorted.** Both pairs compile the same 23 unresolved callees, all names of the `vs.net.blobs` facade (`walk-all`
  14, `walk` 6, `value-key` 3; `(def walk-all b1/walk-all)` …). They differ only in which form trips first.
- **merkle_diff.** Walls at compile on both pairs.

NOT VERIFIED here:
- wabt parity of the WAT-free kernel (no wabt on this box), so `--land` refuses, by its own gate.
- The engine pins: K-1 changes `vs-boot.c` and `vs-embed-native.c`, so `toolchain/engine-prebuilt/` needs new packs at
  the landing.

## The remaining reds fixed, unit 1's bar, the front (2026-12-08 12:41 PM – 1:41 PM ET)

The named tests on probe 86ef3551, each failing file rerun after its fix (core-less, `VALUESCRIPT_PATH`):

| file | was | fix | now |
| --- | --- | --- | --- |
| net_walk | 332/2, `value-key` "0000…" | walk `value-key` seals through `rt-seal-verify` (`5e792113b39`) | PASS 334 |
| struct_value_digest | 19/4, 'Wrong number of args (4)' | `vs.merkle`'s claim-checker defs renamed `claim-*` (`5e792113b39`) | PASS 23 |
| merkle_sorted | WALLED form 24 `vs.net.blobs/walk-all`, 23 unresolved callees (the same 23 on main's pair) | the first ns form names `vs.net.blobs`, which the launcher composes (`11494a2af98`) | PASS 142 |
| binary_abi | 97/2 (on main too) | the byte span through `.slice`, `.substring`'s char answers, per docs/abi.md (`b9bbc65b0b9`) | PASS 101 |
| merkle_diff | WALLED, compile timeout 600 s in the 22-file run | none: alone its compile is 7 min 39 s, exit 0 | PASS 3198 |
| vs_bin | timeout 600 s in the 22-file run | none | PASS 35 alone |

All 22 named files pass on this probe. Load is a real limit, though:
- In the 22-file parallel run, merkle_diff and vs_bin hit the 600 s bound.
- merkle_diff's compile alone is longer than its header's `vs-test-timeout: 300`.

Unit 1's bar (`vs-boot --measure --manifest core.manifest`, pair 86ef3551, 1:09–1:10 PM ET):
- `vs-boot: manifest: 2833 definitions, 3217 modules from 1 sources`.
- `M build 3217 modules … failed 0`.
- `M instantiate 3217 modules · … with a refused import 0 · failed 0`.
- `M bind leaf-interned 24981`.
- **`M bind refused 0`**, and 0 `X … UNRESOLVED` rows.

The front: the committed seed was stale on 4 of its 28 sources.
- `main/seslink.vs` and `main/run.vs` were K-1's.
- `toolchain/records.vs` and `main/test.vs` were stale on main already.
- It was re-minted with the installed pair (`1aa15a1720c`, front.wasm 7,341,452 B, sha256 6d0a172b6b7c41b9). 28/28 rows
  are current, and a fresh cache adopts it byte-identical in 0.45 s.

Main, by its own key report (`toolchain/engine-prebuilt/key-touch.sh origin/main HEAD`):
- `landing fast-forward`, `key-touching: yes`.
- `engine-sources: changed` (vs-boot.c, vs-embed-native.c).
- `kernel: yes` (program_runtime, eve, hamt, hmemo, attest).

So main moves only with new linux-x86_64 and darwin-aarch64 packs, which are the pack builder's. K-1 stays on
`disp-1207/k1` for the pack builder to land.
