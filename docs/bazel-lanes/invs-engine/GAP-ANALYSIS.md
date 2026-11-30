# In-VS engine — gap analysis (W0-C scope: endive-in-TeaVM)

Lane: cohost · branch `claude/bazel-invs-engine`, cut from integration
`claude/zealous-lamport-t99phl` @ 3bfc095ecd.
Order: coordinator reply 180c89bed9 (2026-11-30 9:20 AM ET).

## Starting point (verified)

- Integration @ 3bfc095ecd has **no** in-VS engine: `rg invs-engine|invs_engine` over the tree
  returns nothing. Wave 7 is not on integration.
- The in-VS point lives only on the old lane `claude/bazel-w7-invs-runner` @ a6b4f236b5. It has TWO
  engines behind the same admission (`invs-runner/admit`):
  - `:vs-interp-standin` (`invs-runner/run-jar!`): the MVP i32 slice (locals, i32.const/add/sub/mul,
    div_u/rem_u, call, drop, return, end; preview1 `fd_write`). Everything else refused by opcode.
  - `vs.toolchain.invs-engine` (`invs-runner/run-compiled!`): a full core-module interpreter for
    `bin/vs compile` output (i32/i64/f64/f32 conversions, bulk memory, atomics single-thread,
    try_table/throw, call_indirect, br_table, globals, every preview1 import a compiled leg links).
- c2914f6695 carries both onto this branch unchanged (plus `build_jar.vs`, `invs_fixture.vs`, and the
  fib + mini.core legs). a4b75214fc adds `toolchain/invs-run.vs`, which packs a compiled leg as the
  miniature's `//src/mini:mini.core` `:vs` leg, admits it, runs it, and prints the result or the
  refusal by name.

## Gap list — captured, not guessed

Legs: fib = `test-fixtures/build/jit/bench/fib.wasm` (sha256 ad15fceb…63ff1f, 1,840,167 B,
`(println (fib 27))`); mini.core = `test-fixtures/build/w7-invs/mini-core-compiled.wasm`
(sha256 45d2534d…1eee41, 1,842,479 B).

### (1) The stand-in (`--engine standin`), run 2026-11-30 ~9:20 AM ET, box

```
VS_ENGINE=wasmtime bin/vs run toolchain/invs-run.vs --wasm /test-fixtures/build/jit/bench/fib.wasm \
  --lock /test-fixtures/build/mini/bazel.lock.edn --engine standin
REFUSED :invs-runner/unsupported-op op=2 … vs-interp-standin: opcode 2 is outside the stand-in slice   exit 3
```

mini.core: the same, `opcode 2` (`block`), exit 3. The stand-in stops at the first op, so the rest of
its gap is the static census below: of the 138 distinct instructions in each leg, the stand-in carries
11. Its gap is the whole compiled-leg surface: block/loop/if/else/br/br_if/br_table, i32 compare and
bitwise ops, i64 (31 ops), f64 (29 ops) + conversions, memory loads/stores, memory.size/grow/init/
copy/fill, global.get/set, select, call_indirect, try_table/throw, the 13 atomic ops, unreachable,
and 21 of the 22 preview1 imports (it serves only `fd_write`).

### (2) Static census (wasm2wat --enable-all, both legs)

- fib and mini.core use the **same 138 instructions** and the **same 22 preview1 imports**
  (`diff` of the two sets is empty). Top of fib's histogram: local.get 133,557 · i32.const 123,092 ·
  call 83,412 · if 42,325 · i32.load 21,520 · memory.init 964 · throw 197 · try_table 48 ·
  call_indirect 22 · br_table 4.
- invs-engine refuses only: legacy try/catch/rethrow/delegate, throw_ref, catch_ref/catch_all_ref,
  return_call(_indirect), call_ref, table.get/set, SIMD (0xfd), GC (0xfb), atomic wait/notify, and
  non-function types/imports. **None of these occurs in either leg.**
- So for invs-engine the op/import gap for fib and for mini.core is **empty**. mini.core already ran
  to `:mini.core/ok` exit 0 on it (old lane, invs_compiled_test 39/0, ~16 min).

### (3) The real gap is speed

wasmtime fuel (≈ wasm instructions), binary-searched on the box:
fib ≈ 568–571 M · mini.core ≈ 282–286 M (with no args/preopens). mini.core took ~16 min on invs-engine,
i.e. ~0.3 M instr/s, so fib needs ~30+ min at the in-VS point — "cannot be measured" in a 900 s
test wall, not refused. The fib run on invs-engine is the next receipt in this file.

## endive-in-TeaVM — scope

What exists:
- endive on Maven Central: `run.endive/{wasm,runtime,compiler,wasi}` 1.2.0 (pinned by
  spike/chicory-selfhost/pins.sha256 and hosts/jvm/deps.edn on the W7 lanes; jars in the box's ~/.m2:
  wasm 212K, runtime 192K, compiler 164K, wasi 60K). 1.3.0 is the latest release.
- TeaVM: upstream 0.17.0 on Central; the campaign's fork 0.14.1-c1 (in ~/.m2) with WasmGC and C
  targets. The fork's sources are on atom.broker `lane-m/teavm-*` branches, not in this tree.
- The W0-C spike (docs/chicory-selfhost/STATUS.md): endive's interpreter compiled by TeaVM to a
  **WasmGC image (3,927,672 B)** ran p.wasm under **Node** (V8): `_start` 107,681 ms; the AOT +
  LinearMemory images 6.6–10.9 MB at ~0.2–0.45 s. The TeaVM **C** target gives a native executable
  (46 MB). The build path is `spike/chicory-selfhost/build-runner.sh` / `aot-compile.sh` (bash).
- The teavm-driver lane (`claude/bazel-w7-jvm-runner`) runs endive on the **JVM** (JIT 339 ms /
  interpreter 12,720 ms on fib) — that is the JVM point, not in-VS.

How it would be hosted at the in-VS point, and why it is not the short route today:
1. In-guest (a VS program interpreting the image): the image is WasmGC; invs-engine refuses GC types
   by name. It would need the GC proposal in invs-engine, then run an interpreter inside an
   interpreter (endive interpreting fib inside invs-engine): strictly slower than invs-engine alone.
2. Beside the guest (the VS host instantiates the image): wasmtime 45 has GC behind `-W gc=y`, but
   TeaVM's WasmGC output imports JS-host shims (string builtins, `teavm` imports, which W0-C answered
   from Node); vs-embed / scripts/vs-wasm-leg would have to provide them. That is a host change
   (scripts/vs-wasm-leg is off-limits) and it is a host-run module, not an in-VS execution.
3. The image must be built: TeaVM fork + endive + runner, today only by the bash scripts above and
   the atom.broker fork branches — no `.vs` build exists, and the rules forbid bash.
Size: image 3.9–10.9 MB per build, plus the TeaVM fork toolchain. Risk: high (host change, bash-only
build, GC host shims, R14 stack/recursion row of SCOPE §1(c) still "unknown").

**Choice: close the in-VS engine's gap in VS (invs-engine) — its op gap for both legs is already
empty; the remaining gap is speed. endive-in-TeaVM stays scoped, not started.**

## Status at redirect (2026-11-30 9:57 AM ET)

- fib on invs-engine (`invs-run.vs --engine invs`, started 9:21:06 AM ET, box, load 10–30 from other
  lanes) printed nothing and was stopped by hand at **2,184,706 ms (36.4 min)**, exit 143: the
  interpreter is too slow to finish fib(27) in that window. `test/vs/invs_engine_fib_test.vs` is
  committed but not claimed green.
- John redirected the lane (9:54 AM ET "Slow was never the goal"; 9:57 AM ET "make JIT go fast"):
  stop building an in-VS engine, speed up endive's JIT (hosts/jvm `:endive-point`) on
  `claude/perf-endive-jit`. This branch stays as the record of the gap list.

## Stand-in removed (John 10:01 AM ET: "that fake interpreter needs to be removed completely")

Removed from this branch (all were carried in c2914f6695 / a4b75214fc / 6c566fd921; none is on integration):
`src/vs/toolchain/invs_engine.vs` (the pure-VS interpreter), `src/vs/toolchain/invs_runner.vs` (its
`:vs-interp-standin` slice and `run-compiled!`; its admission had no other caller here),
`src/vs/toolchain/invs_fixture.vs`, `src/vs/toolchain/build_jar.vs`, `toolchain/invs-run.vs`,
`test/vs/invs_engine_fib_test.vs`, and the legs carried only for them (`test-fixtures/build/jit/bench/fib.*`,
`test-fixtures/build/w7-invs/mini-core-compiled.wasm`, `mini_core_leg.vs`). Callers rewired: none — no other
file on this branch referenced them. build/targets.edn never listed them (integration has none), so it is
unchanged; outside docs/ this branch's tree is now byte-identical to 3bfc095ecd.
The same files still live on claude/bazel-w7-invs-runner (plus toolchain/invs-wasmtime.vs and the invs_*
tests) and, by merge, on claude/bazel-w7-gate (jolt-clj-body's). Those are outside this lane's push list.
The gap list above stays as the record.
