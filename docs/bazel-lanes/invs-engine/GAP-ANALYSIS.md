# In-VS engine — gap analysis (W0-C scope: endive-in-TeaVM)

Lane: cohost · branch `claude/bazel-invs-engine`, cut from integration
`claude/zealous-lamport-t99phl` @ 3bfc095ecd.
Order: coordinator reply 180c89bed9 (2026-11-30 9:20 AM ET).

## Starting point (verified)

- Integration @ 3bfc095ecd has **no** in-VS engine: `rg invs-engine|invs_engine`
  over the tree returns nothing. Wave 7 is not on integration.
- The stand-in lives only on the old lane `claude/bazel-w7-invs-runner` @ a6b4f236b5
  (merge base with integration 3f87217af5):
  `src/vs/toolchain/invs_engine.vs` (1122 lines, pure-VS wasm interpreter),
  `src/vs/toolchain/invs_runner.vs` (614), `src/vs/toolchain/invs_fixture.vs` (74),
  plus the fixtures under `test-fixtures/build/w7-invs/` and
  `test-fixtures/build/jit/bench/fib.wasm`.

## Gap list

To be filled from captured refusals (fib, then mini.core), not by inspection.

## endive-in-TeaVM scope

To be filled: what exists (repo, Maven Central, teavm-driver lane), hosting route
in VS, size, risk.
