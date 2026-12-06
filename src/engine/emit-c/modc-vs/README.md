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
| all 3,212 core record `fn.wasm` (the image-runner spike's core.manifest), under wasmtime | 3,212 / 3,212 identical, 0 refused | 1:16 PM |

Found on the way: a table with no maximum is Endive's `TableLimits` default, 10,000,000 (not 2^32-1).

## Speed (open)

The port is correct but slow: about 37 ms a record in-process on wasmtime for the 964 B M2 record (Java ModI warm:
0.14 ms a record over core, parse included). It is written over persistent vectors, maps and string kinds; the
fast version keeps the same algorithm over int arrays and integer kinds.
