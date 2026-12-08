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
