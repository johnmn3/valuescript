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
