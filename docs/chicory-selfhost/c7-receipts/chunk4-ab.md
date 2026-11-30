# Chunk 4 A/B comparison & non-timeout DIFF re-derive (2026-11-24 22:38–23:02 ET)

Source: `frodo` `RESULT #4` (`lane-m/frodo-mailbox` tip `204474d` / `2976fc5`, `results/c7-chunk4/{wasmtime,native}.log`, tree `345921aaaa`).

## Whole-chunk verdict diff (`verdict-diff.py`)

`VERDICT-DIFF: files=185 same=177 differ=8 only-native=0 only-wasmtime=0 | wasmtime {'PASS': 129, 'FAIL': 19, 'WALLED': 37} | native {'PASS': 126, 'FAIL': 22, 'WALLED': 37}`

- 4 of the 8 DIFFs are 60s compile walls (`read_string_errors_test`, `retire_oracle_pins_test`, `toolchain_wasm_test`, `wide_literal_test`).
- 4 of the 8 DIFFs are non-compile-wall diffs, re-derived alone (`--jobs 1`, back to back on this box, private caches `/workspace/c7-cache/{wasmtime,native}`, 22:54–23:02 ET):

| file | `bin/vs test -v --jobs 1` (load 2.80->1.67) | `aot/out/vs test -v --jobs 1` (load 1.67->3.25) | standalone / root cause |
| --- | --- | --- | --- |
| `test/vs/up1_value_model_test.vs` | **WALLED(`run trap: <unknown>!vs.core/num-range`)** | **WALLED(`run trap: <unknown>!<wasm function 931>`)** | **Disappears (SAME trap):** frodo's 60s native timeout was load; alone both engines hit the exact same runtime trap (`vs-interp` / `vs-aot`). |
| `test/vs/wasm_interop_i64_test.vs` | **PASS** (15 passed, 0 failed) | **FAIL(rc 70)** | **Survives alone (producer defect):** `vs-interp` exits 70 (`function 9911 is not interpretable (its signature has no adapter) and there is no compiled build (--so)`). Under `vs-aot` directly, the module **PASSES** (15 passed, 0 failed, `rc=0`). |
| `test/vs/wasm_polyglot_raw_test.vs` | **PASS** (15 passed, 0 failed) | **FAIL(rc 70)** | **Survives alone (producer defect):** `vs-interp` exits 70 (`function 10553 is not interpretable (its signature has no adapter) and there is no compiled build (--so)`). Under `vs-aot` directly, the module **PASSES** (15 passed, 0 failed, `rc=0`). |
| `test/vs/wasm_polyglot_wide_test.vs` | **PASS** (3 passed, 0 failed) | **FAIL(rc 70)** | **Survives alone (producer defect):** `vs-interp` exits 70 (`function 10535 is not interpretable (its signature has no adapter) and there is no compiled build (--so)`). Under `vs-aot` directly, it traps `vs-load: trap: unaligned atomic` (`rc=134`) from the `:require-wasm` multi-memory bug (`ModC.java` / `vs-load.c` single `I->mem`, same root cause as `host_interop_g11_test`). |
