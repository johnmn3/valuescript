# W6-B live-gate rehearsal — a TeaVM action through host dispatch, in-guest, under its grant (teavm-driver)

Lane from the Coordinator replies of 2026-11-29 10:16 PM and 11:02 PM ET. Branch `claude/bazel-w6b-teavm-rehearsal`,
cut from `claude/bazel-w6-prep` @ `5247d77baf` (named at 10:16 PM), then merged forward to
`claude/bazel-w6-prep` @ `dcfde2f2b1` (the fold of vs.build-guest into vs.build-dispatch, 1772/0; named at 11:02 PM)
— no rewrite. The input is cohost's W4-A `teavm_library` output from `claude/bazel-w4-teavm-b` @ `1128747c21`.

Plan: run that TeaVM-built action directly; run it again through vs.host dispatch inside the guest under its grant;
assert identical output; add an out-of-grant fixture refused by capability name. Land nothing.


## Result (2026-11-29, box; no Bazel)

The direct run is `bin/vs run bazel/rules_vs/tools/teavm_shim.vs toolchain/fixtures/teavm-timefiles.wasm //:mini_java_teavm
src/vs/toolchain/build_tags_java.edn <shim> <caps>`. It printed `crossing 24 unattributed 0 inferred 3 findings 0`
and exited 0. Its outputs are shim `46f3087f5c8c130ea255b23eb66cbf00be25bb645ea1d6ef073306453e6efb99` and caps
`7ea8a0ac1d4feace99ac106e30000947f649f5ce82e26f03df406735729465cd`, byte-equal to cohost's
`examples/miniature/expected/`. The input wasm sha256 is `da4e62f8…` (cohost's fixture, fetched, not rebuilt).
Files are in `test-fixtures/build/w6b/direct/`.

The in-guest run is `test/vs/w6b_teavm_rehearsal_test.vs`, **29 passed / 0 failed**. It covers:
- **Dispatch.** The same tool code dispatched by `vs.build-dispatch/dispatch-action`'s `:guest` case, under the
  compile grant (`#{wasi:filesystem/types wasi:filesystem/preopens}`, host-ops `["fs"]`), gives outputs
  byte-identical to the direct run. The result is tier 1, route `:guest`, with no refusal notes. The run is
  deterministic, and Roots are restored afterwards.
- **Out-of-grant fixture 1.** The TeaVM program's world is its own inferred caps output, `{vsx:host
  wasi:cli/stdout wasi:clocks/wall-clock}`. It is refused at the session stage with the capability named
  `vsx:host`: "this action can't run in-guest: its tool needs vsx:host, session grant has none — dispatching to
  host Bazel". The body never runs. Through the dispatch it falls back to the host route (tier 3) with exactly
  one `:refused` note carrying that text.
- **Out-of-grant fixture 2.** The shim action under a session with no filesystem grant is refused naming
  `wasi:filesystem/…`.

Test runs (`VS_ENGINE=wasmtime`, `vs-test-1.log`) give `files=4 pass=3 fail=0 walled=1`:
- `build_dispatch` 98/0.
- `w6_convergence` 32/0.
- `w6b_teavm_rehearsal` 29/0.
- cohost's `build_tags_java` WALLED twice the same way: compile rc 124, the 60 s default compile timeout, with
  load1 11–15 (`vs-test-2-build_tags_java.log`). I did not change it; it ran 37/0 on cohost's quieter box run.
  I stopped there and report it. I did not raise its timeout.

Records check: definitions 18634 · stale 0 · doubled 0 (`records-check.log`).

Merge with cohost's branch: the only conflicts were in generated `bazel/gen/{keys.edn,gen.manifest}`. I resolved
them by regenerating at the producer: `build-gen.vs /` gave 530 targets, `build-starlark.vs /` gave 55 files
(stamp 320fbd58…), and `check-build-gen-fresh.vs /` gave PASS/PASS.

Scope: this is a rehearsal of the in-guest half only. The W6-B gate (a cache-missing TeaVM action through host
Bazel, with BEP events as session notifications) needs host Bazel, which never runs on this box. Nothing landed.
