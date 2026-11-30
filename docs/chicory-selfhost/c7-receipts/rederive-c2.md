# Chunk 2 non-timeout DIFF re-derive (2026-11-24 22:40–22:46 ET)

Re-derived alone (`--jobs 1`, back to back on this box, private caches `/workspace/c7-cache/{wasmtime,native}`) from `results/c7-chunk2/` (`lane-m/bilbo-mailbox` `7eaa1c791fa3`):

| file | `bin/vs test -v --jobs 1` | `aot/out/vs test -v --jobs 1` | standalone / root cause |
| --- | --- | --- | --- |
| `test/vs/jit_perf_gate_test.vs` | **PASS** (15 passed, 0 failed, load 1.11->1.91, 39 s) | **FAIL** (13 passed, 2 failed, load 1.91->2.89, 35 s) | **Load-bound perf gate:** standalone `aot/out/vs run` & `VS_RUN_ENGINE=native` & `aot/out/vs test -v --jobs 1` at 22:43 ET all **PASS** (15/0). File requires load < 1.5; load spiked to 3.50 during the 22:41 test run. |
| `test/vs/host_interop_g11_test.vs` | **PASS** (8 passed, 0 failed, load 0.86->1.11, 6 s) | **WALLED(`run trap: <unknown>!<wasm function 2142>`)**, rc 1 (load 1.91->3.50, 16 s) | **Survives alone (producer defect):** `bin/vs compile` and `aot/out/vs compile` emit **byte-identical** `.wasm` (1,637,117 B) and `.names` (216,778 B). `wasmtime` runs it `8 passed, 0 failed`; `vs-aot` / `vs-load` (default & `VS_INTERP=1`) traps `out of bounds memory access` in `U_2142`. Module has **2 memories** (`mem[0]` shared + `mem[1]` unshared via `:require-wasm` `counter.wasm`), and `ModC.java` / `vsmod.h` / `vs-load.c` only support a single memory `I->mem` — so `ctr/mem-write-i32! 512 0x04030201` overwrites `mem[0]` offset `0x200` (`global[461]` allocator slab root), trapping the next allocation in `U_2142`. |
