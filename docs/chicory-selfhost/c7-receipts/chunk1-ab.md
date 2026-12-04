# C7 gate 1, chunk 1 — native vs wasmtime on one box (Grok Bot box, 2026-11-24, ET)

Tree `claude/zealous-lamport-t99phl` at 07b062060d (sparse: no `records/`, `bench/`, `specs/` — the box's inodes; so
neither front can link a macro image, and both refuse it the same way). `VSROOT` unset, `VS_CLI_SESSION_IMAGE` unset,
private `XDG_CACHE_HOME` / `TMPDIR` (native also `VS_AOT_CACHE`), `--jobs 3`, default 60 s compile bound. 8 cores shared
with other agents. `--list` on both: the same 210 files.

| run | when (ET) | load (1-min) | VS-TEST |
| --- | --- | --- | --- |
| native `aot/out/vs test -v` | 17:57:45–18:27 | 12.9 at start | files=210 pass=177 fail=9 walled=24 |
| wasmtime `bin/vs test -v` | 19:15:52–19:40:30 (1,478 s) | 4.0 → 10.3 | files=210 pass=172 fail=9 walled=29 |

`verdict-diff.py --a wasmtime --b native`: **files 210 · same 203 · differ 7 · one-sided 0** (`chunk1-verdict-diff.txt`).
The 9 FAILs are the same 9 files on both (b1_text_u0001 and b1_text_utf16 included), so none of them is C7 work.
All 7 DIFFs are `WALLED(compile rc 124: timeout 60s)` on one side and PASS on the other:

| file | wasmtime (chunk) | native (chunk) | wasmtime alone, `--jobs 1` 19:45–19:51, load 5–7 | native alone, `--jobs 1` 20:00–20:08, load 13–17 |
| --- | --- | --- | --- | --- |
| cljs/cljs_struct_fields_test.cljs | WALLED 124 | PASS | PASS | PASS |
| cljs/core_async_test.cljs | WALLED 124 | PASS | PASS | PASS |
| cljs/fin_u7_cljs_arrays_test.cljs | WALLED 124 | PASS | PASS | PASS |
| src/edit/text_render_test.vs | WALLED 124 | PASS | **WALLED 124** | PASS (125/0) |
| vs/wasm/parse_dead_type_elim_test.vs | PASS | WALLED 124 | PASS | PASS |
| vs/wasm/parse_l3c_rename_test.vs | WALLED 124 | PASS | PASS | **WALLED 124** |
| vs/wasm/phase_w3_simd_test.vs | WALLED 124 | PASS | PASS (86/0) | PASS (86/0) |

Read: no verdict differs other than as a 60 s compile wall, and every file but two passes on both when run alone. The two
that remain walled alone (text_render on wasmtime, parse_l3c_rename on native) are compile-time-versus-bound, not
output — both pass on the other engine. They belong with the 21 `compile rc 124` files (`chunk1-walls124.txt`) in the
quiet-hour rerun with one equal `VS_TEST_TIMEOUT` (STATUS handoff 3). Chunks 1–4 A/B on dedicated boxes:
bilbo (#1, #2) and frodo (#3, #4), `c7-tools/suite-ab.sh` at f86f75bf3b.
