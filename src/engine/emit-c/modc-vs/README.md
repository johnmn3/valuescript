# modc-vs — ModI and ModC in .vs (BUILD-CUTOVER §5b R7 / P2)

Spike files (not wired into `vs-aot`; nothing here replaces `emit-c/spike/modc/*.java`).

- `modi.vs` — ModI (`../spike/modc/ModI.java`) ported: one wasm module in, the interpreter tier's `.vsi` IR out,
  read by `aot/vs-interp.c`. It reuses `vs.toolchain.wasm` (`parse`, `instr-end`, `section`, the accessors) and reads
  what that reader leaves (tables, memories, tags, data and element segments, operands, 64-bit constants) itself,
  in a user namespace, so constants are 64-bit longs. Usage: `modi <module.wasm> <out.vsi>` or
  `modi --batch <list>` (`in out` a line, one process).

## Gate (byte-identical .vsi against the Java ModI, wasm-1.2.0 + the Endive patch), 2026-12-06 ET

| set | result | when |
| --- | --- | --- |
| M2 record `records/eve.crypto/modinv/fn.wasm` (964 B -> 7,592 B) | identical | 1:05 PM |
| WAT fixture (imports of every kind, tags, try_table, multi-value, atomics, table.init/copy, data/elem of every flag, f32 NaN payload, i64 extremes, a refused v128 function) | identical | 1:16 PM |
| all 3,212 core record `fn.wasm` (the image-runner spike's core.manifest), under wasmtime 45 | 3,212 / 3,212 identical, 0 refused | 1:16 PM |
| the same 3,212, natively (`vs-load` over the module's `vs-aot` build) | 3,212 / 3,212 identical | 1:40 PM |

Found on the way: a table with no maximum is Endive's `TableLimits` default, 10,000,000 (not 2^32-1).

## Speed (open)

All under load 10-15 on the shared 8-core box (not quiet), one process per run, `--batch` over the list:

| translator | all 3,212 core records | per record |
| --- | --- | --- |
| Java ModI, warm JVM (5th pass, Endive parse included) | 454 ms | 0.14 ms |
| modi.vs on wasmtime 45 | 186.7 s | 58 ms |
| modi.vs native (vs-load) | 257.0 s | 80 ms |

Where the time goes (a micro-benchmark in a `{:vs/lang true}` namespace on wasmtime, 3M iterations, load 13): a loop
iteration ~15 ns, a call ~100 ns, but `.charCodeAt` ~790 ns, a leaf byte write (`__vs-rt-strput`) ~480 ns, an
`int-array` aset + aget ~2.1 us; a map lookup or a vector conj/pop is microseconds. A translator reads every byte and
touches a stack and a code buffer per instruction, so in today's runtime its floor is milliseconds a record whatever
its data layout. ModI at Java's speed in .vs needs those reads and writes compiled inline (unboxed array and byte
access) — a compiler/kernel change, outside this spike's new-files-only rule.

## The binary path, and where modi.vs's time goes (2026-12-06, 1:48–2:12 PM ET)

**Correction to the per-op costs above.** The `.charCodeAt` ~790 ns and leaf-write ~480 ns figures were each timed in a
loop that indexed with `(rem i 1000)`; `rem` was that cost, not the access. Re-measured with `(bit-and i 511)`
(wasmtime, 2 M iterations minus 1 k, `work/modvs/t/mb4.vs`, load 3.7):

| op (language namespace)                          | ns/op |
| ------------------------------------------------ | ----: |
| loop + `bit-and` + add                           |    10 |
| `vs.core/rt-bin-ubyte` on a binary (B1)          |    35 |
| `.charCodeAt` on a string leaf                   |    57 |
| inner loop of `rt-bin-ubyte`                     |    30 |
| a call to a one-line defn                        |    25 |
| loop with `(rem i 1000)`                         |   399 |

In a **user** namespace (modi.vs's) the same loop costs ~750 ns an iteration whatever the access (`mb5_user`, load 5.6):
`rt-bin-ubyte` 669, `binary-ubyte` 770, `nth` on a binary 862, `.charCodeAt` 687, `by/put8` 855, byte-array `aset` 815,
long-array `aset` 1991, transient `conj!` 1122, `vswap!` 2943, map `get` 1085, persistent `conj` 5169 — the loop's own
long arithmetic is ~150–300 ns an op (`mb6`: `+` 283, `bit-and` 289, `bit-shift-left` 313, `==` 502; load 20–25).

**The binary read is not materially faster than the leaf read** (35 vs 57 ns), and **neither is modi.vs's bottleneck**:
modi.vs recompiled as a language namespace (`{:vs/lang true}`, cheap i32/f64 arithmetic; output not exact for i64
constants, timing only) translates the first 200 core records in 17.5 / 20.5 s against the user namespace's
15.7 / 19.4 s (wasmtime, load 14–20). There is no transient binary builder; the byte-output builders measured
(`by/put8` into a leaf, byte-array `aset`, transient `conj!`, `(apply bytes …)`) are all within 1.5x of each other.

**Where the time goes** (native, `vs-load` of modi's module.so, 60 records, `perf record --call-graph dwarf`, inclusive):
`leg:r.sc` — the L24 scope close (`tally_scope_close`: frees what a let / loop iteration / fn body allocated) — **25%**;
`vswap!` → `prog-h-state-guarded-apply` / `state-commit-loop!` / `state-swap-loop!` (a volatile goes through the atom CAS
path) **17–20%**, of it `rt-atom-retire!` 9%; `values-equal` 11%; `conj` / `vconj` 10%; `get` / `hm-get3` 4–6%;
`assoc` 5%; lazy-seq forcing (`mapv`, `apply`, `into`) 7%. Self time is in the allocator/tally kernel's unnamed
functions (the top one, 10%, is a block validity / page-of check whose header loads go through the decode helper when
global 461 is set). The wasm reader `vs.toolchain.wasm/parse` is 5.4%, `read-module` 7.9%.

So the next speedup is not a byte representation: it is fewer allocating forms an instruction (state in loop locals,
not volatiles; `case` over opcode numbers, not `=` chains) — a rewrite of modi.vs's state model — or, in the
compiler/kernel, a volatile that is not an atom and cheaper scope close. NOT started (per instruction: binary path not
materially faster).
