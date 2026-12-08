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

## The WAT-free kernel leg (`vs-build.vs` `kernel-wasm-leg`; not usable for K-1)

`vs-to-wat.vs census` writes the kernel module's context and defns (MEASURED: items 2755 · defns 1838 · context 113566 B
· lossy 0 · multi-line 0 · one memory data, dropped 2772; 13 s), then the census encodes them with `kernel-encode.vs`
and `kernel-assemble.vs` writes the module. A trial encode of all 1838 defns (four processes) found:

- **23 defns refused** by the served `vs.wasm.encode` — heads it has no arm for (nor has the tree's encode.vs source):
  atomic-rmw-or ×6, atomic-rmw-and ×6, atomic-rmw-xchg ×4, atomic-fence ×3, rotr, i32-popcnt, i32-extend8-s, i32-clz.
- **rb_assoc (defn 532) traps the encoder** (`vs-load: trap: unreachable`, rc 134) where a refusal is expected. Repro:
  `vs-aot --host --dir <tree>::/ .work/vs-build/ke.wasm .work/kw-probe/context <[the defn's line]> 532 k1`.

A census encoder is the installed pair's `vs.wasm.encode` (a compile links the served namespace: `ke.wasm` recompiled
over an edited encode.vs still refused — MEASURED), so an encoder arm reaches this leg only with the landing that
serves it. Until then `--kernel` builds the kernel with kernel-rebuild where wasmtime and wabt exist (the WAT-free leg
not run there, named), and the WAT-free leg only where they do not.

## A producer defect found on the way

A windowed program's call of a served library fn at 7 or 8 arguments throws `Wrong number of args` (the pair has no
dispatcher at 7 or 8, `docs/dynamic-link-abi.md`). Repro (tree `disp-1207/k1` `79ab9547c`, vs-aot native, fresh):
a probe compiled past `VS_COMPILE_WINDOW_BYTES` calling `vs.toolchain.records/kernel-records` (8 args) threw, direct
and by apply; the same call unwindowed wrote 3179 defns + context. `vs-build.vs` runs `toolchain/kernel-records.vs`
(compiled whole) as its own process instead.
