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
