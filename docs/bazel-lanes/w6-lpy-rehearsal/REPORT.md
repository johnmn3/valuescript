# W6-A gate rehearsal — mini :lpy install + reload (claude/bazel-w6-lpy-rehearsal)

Rehearsal only. Cut from eve-release's converged `claude/bazel-w6-prep` @ `2d54f7e0ada7cfd20ad364b7c3e7fec3531f2a5c` (Coordinator 2026-11-29 10:00 PM ET). Nothing landed.

This is the VS-side admit + `vs.build-install` install + `:wait-crossing` reload of the miniature `:lpy` unit, timed with the item-10 harness arithmetic (`vs.toolchain.link-latency`). It is not a claim of the full Wave 6 gate (a live vs-embed session whose `:lpy` leg is rebuilt by host Bazel).

## Scope

- Install and reload `test-fixtures/build/mini/py/mini_paths.py`'s unit (`mini.paths`, sister `:lpy`) into a session graph under the official 5-name spawn grant, with the `:wait-crossing` default (John's DP-3, `vs.build-install/default-policy`).
- Action-log proof: the dependent `mini.app` is the only reload; the unrelated namespace `mini.unused` is never touched.
- An out-of-grant import is refused by name.
- Measure n = 40 with `System/nanoTime`, folded through `ll/verdict` against the accepted item-10 bar (John, 2026-11-29 5:32 PM ET): p95 ≤ 250 ms, every edit < 1000 ms, all answers right.

## Grant

Official 5-name spawn grant (must not be widened):

```
#{"wasi:filesystem/types" "wasi:filesystem/preopens" "wasi:io/streams"
  "wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"}
```

`wasi:cli/environment` is not in the grant. The narrowed runtime pin recorded on the `:lpy` unit's `:tool` is sha256 `aa68165b1d7c34553b08fd1af85f3d87ee98877ccfee23e4ad4bb763a9b8acaf`. The blob is not in git.

## Refusal by name

The admitted fixture imports preview1 `clock_res_get`, which lowers to `wasi:clocks/wall-clock` and `wasi:clocks/monotonic-clock` (both in the grant). The refused fixture imports `sock_send`, which lowers to `wasi:sockets/tcp` and `wasi:sockets/udp`. Admission throws `:w6-lpy/refused` naming `wasi:sockets/tcp` (first extra cap, sorted) and is never installed.

## Tests

`VS_ENGINE=wasmtime bin/vs test w6_lpy_rehearsal_test` (2026-11-29 10:14 PM ET):

```
PASS    vs/w6_lpy_rehearsal_test.vs  (39 passed, 0 failed)
VS-TEST: files=1 pass=1 fail=0 walled=0
```

The optional live-blob prove of the narrowed `python.wasm` is skipped when the path is outside the wasmtime preopen (cwd). The pin itself is still asserted (64-hex).

## Item-10 measure (n = 40)

Box, ~10:21 PM ET. Each edit admits the same grant-fitting module and installs a fresh digest (an unchanged digest would be change-pruned and would not reload dependents), then runs a `:wait-crossing` crossing eval.

```
LINK-LATENCY: 40/40 right · 0 bad rows · total p95 25.9 ms (gate <= 250) · max 27.6 ms (gate < 1000) -> GREEN
LL-STAT lpy-wait-crossing n 40 total min 7.6 med 9.7 p95 25.9 max 27.6 mean 12.5 ms
```

compile/load columns are 0.0 ms because this rehearsal times in-process admit + install + eval planning, not a vs-embed compile of a rebuilt `:lpy` wasm.

## Pin

Assignment cut is `2d54f7e0ad`. `origin/claude/bazel-w6-prep` later moved to `5247d77baf` (suite + checks receipt on the same pin, `docs/w6-prep/runs` only). This branch stays on the assigned cut.
