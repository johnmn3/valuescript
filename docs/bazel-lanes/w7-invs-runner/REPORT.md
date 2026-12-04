# W7 PREP — in-VS runner (W7-C) · REPORT

Lane: Wave 7 PREP (close-out item 12), the IN-VS RUNNER — the third execution point of
"one jar, three execution points". Seat: cohost. Plan of record: IMPL-PLAN.md on
`toby/bazel-plan` @ bd9325cd0a, §3.7 (Runners: "all three instantiate legs with manifest
world ∩ local policy") and §5 Wave 7 row W7-C. Branch `claude/bazel-w7-invs-runner`, cut
from integration `claude/zealous-lamport-t99phl` @ ae99ee3df7abb990b1cdf1fd6916c63868a435cf.
PREP only: not landed, not merged into anything, no wave gate claimed.

## Consumed, not rebuilt

| Sibling | Branch @ sha | What this lane uses |
|---|---|---|
| Capability Phase 1 | `claude/bazel-cap-p1` @ d5b6073e5b | `vs.host.roots/roots-from-grant`, `field-caps`, `bind-roots!`, `check-world!`; `vs.cap` protocols (carriers) |
| W7-A jar + caps.edn (1brc) | `claude/bazel-w7-jar-caps` @ 517c8f8e78 | `vs.toolchain.build-jar/pack-jar` (test only, to pack the miniature jar), `jar-entries`, `jar-caps`; the `<sister>/<ns>.<sister>.leg` entry layout; the miniature `bazel.lock.edn` |
| W7-B JVM runner + JIT cache (teavm-driver) | `claude/bazel-w7-jvm-runner` @ b601c913da | scope note only at 6:30 PM ET (`docs/bazel-plan/w7-jvm/PREP-STATUS.md`); no API yet. This lane consumes the PLANNED shape (§3.7: grant shape is part of the JIT key) — `manifest-grant` below is that grant shape for a leg. |

Both code siblings are merged into this lane branch only (56ea616d62, b8d690eb46), so the
runner and its test compile against their real code. Nothing of theirs is edited.

## What was built (all `.vs`)

| Item | Where | What |
|---|---|---|
| runner | `src/vs/toolchain/invs_runner.vs` (`vs.toolchain.invs-runner`) | `open-jar` (caps.edn + legs), `manifest-grant` (caps.edn `:caps` for the leg ∩ local `:policy`), `roots-grant` + `mask-roots` (Phase 1 Roots minted from the grant, fields the grant does not name nilled), `instantiate!` (Layer-2 need from `build-proof/prove-module!` ∪ requested caps → `check-world!` on the bound roots → manifest gate need ⊆ grant), `run-leg!`, `run-jar!` |
| engine | same | `:vs-interp-standin`: pure-VS interpreter of the MVP i32 slice (locals, i32.const/add/sub/mul, call, drop, return, end); imports served from the bound Roots carriers (wall-clock `now`, monotonic `now`, stdout/stderr write) under a scalar stand-in ABI; any other opcode refused by name |
| test | `test/vs/invs_runner_test.vs` | the gate below |

Refusals (each names the capability in the message and in `:capability`):
`:invs-runner/refused` with `:via :check-world!` (Phase 1's own error, kept in `:check-world`)
or `:via :manifest` (a capability no Roots field carries, e.g. `wasi:keyvalue/store`); a call to an
ungranted import is refused again at call time (`:via :call`). A refused instantiation binds no roots.

## Gate (box, 2026-11-29 ~6:30 PM ET, wasmtime 45.0.1, load ~8–17 on 8 cores)

`VS_ENGINE=wasmtime bin/vs test -v invs_runner_test` → **PASS 39 passed, 0 failed, 0 walled**
(2 m 14 s wall, mostly the compile; header `;; vs-test-timeout: 600`).

- The miniature jar: `//src/mini:mini.core` packed by `build-jar/pack-jar` from
  `test/fixtures/build/mini/bazel.lock.edn` with one `:vs` leg (a fixture module importing
  `wasi:clocks/wall-clock` `now` and `wasi:cli/stdout`). Instantiated in-guest, grant = the
  lockfile's proven `:vs` set exactly; Roots carry wall-clock + stdout, network and http nil.
  `run` with the clock frozen at 41 → `[42]`, stdout `"42"`; frozen at 7 → `[8]`.
- **A capability outside caps.edn is refused by name:** a leg importing `wasi:sockets/tcp`
  (not in mini.core's caps.edn) packed into the same jar is refused at instantiation —
  `:type :invs-runner/refused`, `:via :check-world!`, `:capability "wasi:sockets/tcp"`,
  `:code "missing-grant"`, message `instantiation refused: //src/mini:mini.core leg :vs —
  program requires :net (wasi:sockets/tcp) — host serves … (not in META-INF/vs/caps.edn grant)`.
  Nothing ran; `*roots*` stayed nil.
- A requested `wasi:http/outgoing-handler` is refused by name; `wasi:keyvalue/store` is refused
  by name through the manifest gate; a local policy without `wasi:clocks/wall-clock` refuses the
  leg naming it (manifest ∩ policy); a `:lpy` leg the jar does not carry is refused; an i64
  opcode is refused by the stand-in by opcode (66).

Siblings re-run on this merged tree: `host_roots_test` 48/0, `build_jar_test` 40/0.

## Not claimed

- The W7-C wave gate (one jar, three execution points, identical results, caps enforced at all
  three). The JVM+endive-JIT point has no code yet; wasmtime's grant-from-manifest is not wired.
- The endive-in-TeaVM engine (§3.7; depends on the W0-C TeaVM tree). The stand-in sits behind the
  same instantiate/run contract; it does not run real `vs compile` legs (threads, exceptions, GC
  ops are outside its slice and are refused by name, not approximated).
- The miniature jar's leg is a fixture module, not the compiled `mini.core` VS leg.

## Provenance

Grok box (cohost seat). Blobless, sparse checkout `/workspace/w7-invs-cohost`. Tools: wasmtime
45.0.1, `bin/vs` → `scripts/vs-wasm-leg` (`VS_ENGINE=wasmtime`). No Bazel run anywhere. New
namespace carries no records.

---

## Update — 2026-11-29 ~9:15 PM ET: the wasmtime execution point (coordinator 8:14 PM ET, b622749815)

Ask: wire manifest-grant (the §3.7 grant shape) into the WASMTIME execution point — the same jar under
wasmtime with its META-INF/vs/caps.edn grant enforced — and test that the in-VS and wasmtime points give
identical output and refuse the same out-of-grant capability by name.

Consumed since 6:35 PM: `claude/bazel-cap-p1` @ 3f87217af5 merged (03b9b9eb77) — `check-world!`'s
explicit-grant arity `(check-world! required roots served-ops)` is now what admission calls, so no
Roots are bound until an in-VS instance starts. `claude/bazel-w7-jar-caps` unchanged (517c8f8e78).
`claude/bazel-w7-jvm-runner` moved to 00dc1076cd (endive JIT runner); not merged — this step needs none
of its code.

Conformance to John's shared-runtime ruling (toby/coordinator-updates 6279f59c, 6:24 PM ET): a leg's
FULL reach (its Layer-2 mapped imports) is recorded as `:reach` — mapped, not narrowed; the spawn grant is
caps.edn ∩ local policy; reach beyond the grant refuses, the error and ex-data naming every extra
capability (`:extras {cap [imports reaching it]}`) and the leg's sha256 (`:digest`). An unmapped import
refuses (no map on file = fail, via `prove-module!`). Nothing is narrowed silently.

| Item | Where | What |
|---|---|---|
| admission | `src/vs/toolchain/invs_runner.vs` `admit` | the one grant check both points run (above) |
| wasmtime point | same, `wasmtime-plan` / `wasmtime-flags` | wasmtime 45 argv whose WASI flags grant exactly the caps.edn families (`-S tcp=n udp=n inherit-network=n allow-ip-name-lookup=n http=n keyvalue=n inherit-env=n`, stdio per cli/std*, `--dir` only with filesystem/preopens); a refused leg gets no argv |
| CLI | `toolchain/invs-wasmtime.vs` | `--jar <j> --leg vs -o <leg.wasm>`: admit, write the jar's leg bytes, print the argv · REFUSED `<cap>` exit 1 · `--fixtures` writes the jars |
| fixtures | `src/vs/toolchain/invs_fixture.vs`, `test/fixtures/build/w7-invs/` | preview1 legs both points run as-is: `print-42` (fd_write "42\n"), `sockets` (also imports `sock_send` → wasi:sockets/tcp+udp); mini.core jars via `pack-jar` |
| receipt | `test/fixtures/build/w7-invs/RECEIPT.edn` | the wasmtime runs, below |
| test | `test/vs/invs_wasmtime_test.vs` | the gate |

The stand-in engine gained linear memory (active data segments), i32.load/load8_u/store/store8,
div_u/rem_u and preview1 `fd_write`; everything else is still refused by name.

### Wasmtime runs (box, 9:08 PM ET, wasmtime 45.0.1, load 8.8; scratch dir with no sources)

- `invs-wasmtime --jar mini-core-print-42.jar --leg vs` → ADMITTED, jar sha256
  `b9e5326c18e79b82ef4cece4be16b19a63bb4aad69e7ae7d8b45c8bcd71b1fe4`, leg sha256
  `5169e7baff81fd5c2664789bc748d6d238d389c1bd3b2766de1585f78a406086`; the printed argv
  `wasmtime run -S cli=y -S inherit-network=n -S tcp=n -S udp=n -S allow-ip-name-lookup=n -S http=n -S keyvalue=n -S inherit-env=n -S inherit-stdin=y -S inherit-stdout=y -S inherit-stderr=y --dir .::/ mini.core.vs.wasm`
  run as printed → stdout `42\n`, exit 0.
- `invs-wasmtime --jar mini-core-sockets.jar --leg vs` (jar `9ae72b668b40354dad1b0995cd32acb499d87178d171760fae33bf1ebb19fd0e`)
  → `REFUSED wasi:sockets/tcp :invs-runner/refused: … program requires :net (wasi:sockets/tcp) …
  extras {"wasi:sockets/udp" ["wasi_snapshot_preview1/sock_send"], "wasi:sockets/tcp" [...]}`, exit 1,
  no leg written, wasmtime never started.
- Baseline: `wasmtime run sockets.wasm` with no admission → `42\n`, exit 0 — wasmtime itself links
  `sock_send`, so the refusal is the caps.edn grant's, not a missing import.

### Gate test (box, wasmtime 45.0.1, load ~9 on the shared box)

`VS_ENGINE=wasmtime bin/vs test -v invs_wasmtime_test invs_runner_test` →
**invs_wasmtime_test 41 passed, 0 failed · invs_runner_test 39 passed, 0 failed** (4 m 43 s, both files).

- The receipt is this jar: the test re-packs both jars in-VS and their sha256 equal the receipt's.
- The in-VS planner derives exactly the argv the receipt ran.
- Identical output: the in-VS run of the same jar's leg prints `42\n`, equal to wasmtime's stdout.
- Same refusal by name at both points: `wasi:sockets/tcp`, same `:type`, same message; in-VS via
  Phase 1 `check-world!`, no roots bound; the receipt's CLI line names the same capability.
- Ruling shape: `:extras` = both socket capabilities ← `wasi_snapshot_preview1/sock_send`, `:digest` = the leg sha256.
- A local policy without `wasi:cli/stdout` refuses at both points by that name.

Sibling suites on this merged tree (cap-p1 @ 3f87217af5): `host_roots_test` 48/0, `host_check_world_test` 22/0
(`VS_TEST_TIMEOUT=600`; at the 60 s default both walled on compile under box load), `build_jar_test` 40/0.

### Still not claimed

- The W7-C wave gate (three points, identical results). The JVM+endive point (teavm-driver,
  00dc1076cd) is not cross-checked against these jars here.
- The wasmtime point's run is a host step, checked in-VS through its receipt; VS cannot spawn wasmtime.
  Grant enforcement there = admission (refuse before start) + wasmtime's WASI flags; wasmtime has no
  per-import preview1 denial, so a refused leg is never started rather than started narrowed.
- endive-in-TeaVM as the in-VS engine; compiled `vs compile` legs (outside the stand-in slice).

## Update — 2026-11-29 ~10:17 PM ET: the three-point test (coordinator correction 10:00 PM ET, 90161f1eff)

Continued from 640ee37fc1. Folded teavm-driver's JVM runner in by merge of
`claude/bazel-w7-jvm-runner @ d5b6daf7b7` into this lane branch only (c94be76fd2;
nothing landed in integration). Their branch tip has since moved to 2148d134b7
(a sandbox repro, fixtures only); the named commit is the one consumed.

### The JVM point
- `invs-runner/capability-map` + `capmap-edn`: admission now carries the
  Layer-2 import→capability rows (from build-proof) and writes them as the
  capability map on file for the leg digest (ruling 6279f59c: gates fail any
  runtime with no map on file).
- `invs-runner/jvm-plan`: VS admission first (refusal before any JVM starts);
  an admitted leg becomes `clojure -M:endive-point <jar> --cache <dir> --leg vs --capmap <file>`.
  `toolchain/invs-wasmtime.vs --point jvm --capmap <file>` drives it.
- `src/hosts/jvm/src/vs/host/endive_point.clj` (alias `:endive-point`): reuses
  teavm-driver's `vs.host.endive-jit` (jar-leg, grant-shape, JIT action key,
  build-cas tier-2 store) rather than editing it. Their runner maps an import's
  module name directly to a capability and never calls exports, so it cannot run a
  preview1 leg; endive-point re-checks the grant itself against VS's capability
  map (digest mismatch → "no capability map on file"; unmapped import or any cap
  outside the grant → `REFUSED <cap>`, exit 3, every extra named), binds endive
  WASI preview1 host functions only for granted imports, and calls `_start`.
- Receipt `test/fixtures/build/w7-invs/RECEIPT-JVM.edn` (OpenJDK 21.0.13.1,
  run.endive 1.2.0): print-42 → stdout `"42\n"`, exit 0, run 1 JIT cache `:miss`,
  run 2 `:hit` on key adc471f1…, bound = `[wasi_snapshot_preview1/fd_write]` only;
  sockets → VS planner REFUSED `wasi:sockets/tcp` (no argv), and endive-point's own
  check REFUSED `wasi:sockets/tcp`, exit 3, no output.

### Gate (box, ~10:14 PM ET, wasmtime 45.0.1, load ~15–20)
`VS_ENGINE=wasmtime VS_TEST_TIMEOUT=900 bin/vs test --jobs 3 …`

| test | result |
|---|---|
| invs_three_point_test | 44 passed, 0 failed |
| invs_wasmtime_test | 41 passed, 0 failed |
| invs_runner_test | 39 passed, 0 failed |
| build_jit_test (teavm-driver, on merged tree) | 35 passed, 0 failed |
| build_jar_test (1brc, on merged tree) | 40 passed, 0 failed |
| src/hosts/jvm `clojure -M:endive-jit-test` (teavm-driver) | 3 tests, 15 assertions, 0 failures |

`invs_three_point_test`: the receipts ran exactly these jars/legs; the JVM argv,
capability map and JIT key are recomputed in VS and equal the receipt; in-VS
stdout `"42\n"` = wasmtime receipt = both JVM runs; the out-of-grant
`wasi:sockets/tcp` is refused by name at all three points (in-VS via check-world!,
wasmtime planner + receipt, JVM planner + endive-point), with the leg digest and
the `sock_send` import named. Negative check: altering the JVM receipt stdout
makes the test fail.

### Claimed / not claimed
- Claimed: the coordinator's W7-C three-point test as specified (identical output
  on the miniature jar, same out-of-grant capability refused by name) — green.
- Not claimed: the plan's in-VS point as endive-in-TeaVM interpreted (needs the
  W0-C tree); here in-VS is the pure-VS stand-in interpreter. The wasmtime and
  JVM runs are host receipts re-verified in VS, not executed inside `bin/vs test`.
  Compiled (non-miniature) VS legs are not run at any point. Nothing landed.
---

## Update — 2026-11-29 9:59 PM ET: the JVM+endive execution point (coordinator 9:15 PM ET, reassigned to 1brc)

Ask: cut `claude/bazel-w7-invs-runner-b` from `claude/bazel-w7-invs-runner` @ 18c49d1f5a, pull the producer wasmtime work, then fold `claude/bazel-w7-jvm-runner` @ d5b6daf7b7 as the third execution point of 'one jar, three execution points', with identical output and the same out-of-grant capability refused by name at all three. `.vs` only for new admission; land nothing; never push the old branch.

This lane was cut at 18c49d1f5a and fast-forwarded to 640ee37fc1 (the already-green wasmtime point and `invs_wasmtime_test` 41/0 + `invs_runner_test` 39/0). `claude/bazel-w7-jvm-runner` @ d5b6daf7b7 was then merged (consumed, not rebuilt). Those two steps were pushed as `claude/bazel-w7-invs-runner-b` and verified with `git ls-remote` (old branch left at 640ee37fc1, not pushed).

`admit` is now the one grant check all three points run. `jvm-plan` prints the `clojure -M:endive-jit` argv (cwd `src/hosts/jvm`) with `--run-export _start`; a refused leg gets no argv and the JVM is never started. `toolchain/invs-jvm.vs` is the admission CLI (ADMITTED / `REFUSED <capability>`, same shape as `invs-wasmtime`). The folded runner (`vs.host.endive-jit`) maps `wasi_snapshot_preview1` names with the same Layer-2 `preview1-caps` table as `vs.toolchain.build-proof`, and `--run-export` runs that export under endive's `WasiPreview1` with auto-`_start` disabled so program stdout is produced once. Default (no `--run-export`) is unchanged, so the W7-B gate fixture still holds.

| Item | Where | What |
|---|---|---|
| admission | `src/vs/toolchain/invs_runner.vs` `admit` | the one grant check all three points run |
| JVM point | same, `jvm-plan` | argv `clojure -M:endive-jit <jar> --cache … --leg vs --run-export _start` from `src/hosts/jvm`; refused leg gets no argv |
| CLI | `toolchain/invs-jvm.vs` | `--jar <j> --leg vs`: admit, print the argv · `REFUSED <cap>` exit 1 |
| runner | `src/hosts/jvm/src/vs/host/endive_jit.clj` | Layer-2 preview1 map; `--run-export` + `WasiPreview1` stdout; exit 3 names the capability |
| receipt | `test/fixtures/build/w7-invs/RECEIPT-invs-jvm.edn` | the JVM runs, below |
| test | `test/vs/invs_jvm_test.vs` | the three-point gate |

### JVM runs (box, 9:40 PM ET, endive 1.2.0, OpenJDK 21.0.13.1; cwd `src/hosts/jvm`)

- `invs-jvm --jar mini-core-print-42.jar --leg vs` → ADMITTED, jar sha256
  `b9e5326c18e79b82ef4cece4be16b19a63bb4aad69e7ae7d8b45c8bcd71b1fe4`, leg sha256
  `5169e7baff81fd5c2664789bc748d6d238d389c1bd3b2766de1585f78a406086`; the printed argv
  `clojure -M:endive-jit ../../test-fixtures/build/w7-invs/mini-core-print-42.jar --cache jit-cache --leg vs --run-export _start`
  run as printed from `src/hosts/jvm` → stdout `42\n`, exit 0.
- `invs-jvm --jar mini-core-sockets.jar --leg vs` (jar `9ae72b668b40354dad1b0995cd32acb499d87178d171760fae33bf1ebb19fd0e`)
  → `REFUSED wasi:sockets/tcp :invs-runner/refused: … program requires :net (wasi:sockets/tcp) …`,
  exit 1, no argv, the JVM never started.
- Defence in depth: the same sockets jar started directly with `clojure -M:endive-jit --run-export _start`
  is also refused by the runner itself (exit 3), naming `wasi:sockets/tcp`.

### Gate test (box, wasmtime 45.0.1, load ~19 on the shared box)

`VS_ENGINE=wasmtime VS_TEST_TIMEOUT=600 bin/vs test -v invs_jvm_test invs_wasmtime_test invs_runner_test build_jit_test` →
**invs_jvm_test 40 passed, 0 failed · build_jit_test 35 passed, 0 failed**. `invs_runner_test` compile walled at 600 s under box load (rc 124) — not a test failure; will be re-run. The in-VS / wasmtime parity tests at 640ee37fc1 were 41/0 + 39/0; this step does not change those assertions.

- The JVM receipt is this jar: the test re-packs both jars in-VS and their sha256 equal the receipt's.
- The in-VS planner derives exactly the argv the receipt ran.
- Identical output at all three points: in-VS, the wasmtime receipt, and the JVM receipt all print `42\n`, exit 0.
- Same refusal by name at all three points: `wasi:sockets/tcp`, same `:type`, same message; the JVM receipt's CLI line names the same capability and started no JVM.
- A local policy without `wasi:cli/stdout` refuses at all three points by that name.

### Still not claimed

- The W7-C wave gate names endive-in-TeaVM as the in-VS engine; this PREP still uses the stand-in (`:vs-interp-standin`) behind the same `admit` contract. Compiled `vs compile` legs remain outside the stand-in slice.
- The wasmtime and JVM points' runs are host steps, checked in-VS through their receipts; VS cannot spawn either process. A refused leg is never started rather than started narrowed.

## Merge — 2026-11-29 ~10:20 PM ET: 1brc's claude/bazel-w7-invs-runner-b @ 6ac949290c folded in (coordinator 10:16 PM ET, 65d4ef7675)

Both W7-C tips are now one branch. 1brc's work is kept whole: `jvm-plan`
(`clojure -M:endive-jit … --run-export`), `toolchain/invs-jvm.vs`, its endive-jit
Layer-2 preview1 map and `--run-export`, `RECEIPT-invs-jvm.edn`, and `invs_jvm_test`.
The one collision — both tips defined `invs-runner/jvm-plan` with different
arities — is resolved by keeping 1brc's name and renaming this lane's strict form
(capability map on file, `:endive-point`) to `endive-point-plan`; callers updated.
The two JVM routes are therefore both proven: `invs_jvm_test` (endive-jit runner)
and `invs_three_point_test` (endive-point, grant from VS's capability map).
After this merge the -b branch is dead (coordinator).

One fix carried in the merge: 1brc's f1036fecf7 made `endive_jit.clj` import
`run.endive.wasi` but the `:endive-jit-test` alias lacked `run.endive/wasi`, so
teavm-driver's live test failed to load on the -b tip; the alias now carries it.

Gate on the merged tree (box, ~10:24 PM ET, wasmtime 45.0.1, `VS_TEST_TIMEOUT=900 --jobs 3`, load ~7–15):
invs_three_point_test 44/0 · invs_jvm_test 40/0 · invs_wasmtime_test 41/0 ·
invs_runner_test 39/0 · build_jit_test 35/0 · build_jar_test 40/0 ·
`clojure -M:endive-jit-test` 3 tests / 15 assertions / 0 failures.
Both CLIs recompiled (`invs-wasmtime --point jvm` writes capability maps byte-identical
to the committed ones; `invs-jvm` ADMITTED print-42). endive-point re-run from a
cold cache on the merged runner: `42`, miss then hit on adc471f1…, sockets REFUSED
`wasi:sockets/tcp` exit 3. Claims and non-claims are as in the 10:17 PM section.

## Update — 2026-11-30 ~12:50 AM ET: a COMPILED VS leg at all three points (coordinator 11:02 PM ET, 1131308ed3)

The leg is the miniature's mini.core (`test/fixtures/build/mini/src/mini/core.cljc`, unchanged), compiled by
`VS_LIB_ROOTS=test/fixtures/build/mini/src bin/vs compile test/fixtures/build/w7-invs/mini_core_leg.vs` — a
1,842,479-byte core module (sha256 `45d2534d…1eee41`) with a shared memory, exception tags and 22
`wasi_snapshot_preview1` imports — packed as `//src/mini:mini.core`'s `:vs` leg (jar sha256 `c5a680ca…1e8cae`).
Under wasmtime it runs ~100–104 M fuel units (≈ wasm instructions) to print `:mini.core/ok`.

| point | how | stdout | exit |
|---|---|---|---|
| in-VS | `invs-runner/run-compiled!` on `vs.toolchain.invs-engine` (in-VS wasm interpreter), run inside the test | `:mini.core/ok\n` | 0 |
| wasmtime | the argv `invs-wasmtime` printed (`-W threads/shared-memory/exceptions` derived from the module), receipt `RECEIPT-COMPILED.edn` | `:mini.core/ok\n` | 0 |
| JVM + endive | `src/hosts/jvm :endive-point`, grant from VS's capability map, receipt `RECEIPT-COMPILED-JVM.edn` (miss then hit) | `:mini.core/ok\n` | 0 |

Refusal by name: under a local policy = caps.edn's `:vs` set minus `wasi:random/random` (the leg imports
`random_get`), all three refuse `wasi:random/random` by name — in-VS at admission (nothing bound, nothing run)
and again at the engine's per-call gate; wasmtime's planner refuses, no leg written, no wasmtime started (exit 1);
the JVM planner refuses and the JVM point's own check refuses (exit 3, no output).

Engine fixes needed to finish the leg: every mutable store a string leaf (an object-array `aset` leaked ~64 B per
write in the slab; the leg OOMed), and `memory.grow` doubling a capacity leaf instead of copying the whole memory
every page. endive-point now returns the guest's `proc_exit` code.

Gate: `test/vs/invs_compiled_test.vs` **39 passed, 0 failed** (box, wasmtime 45.0.1; the in-VS run of the whole
leg takes ~16 min on the box, so the file carries `;; vs-test-timeout: 5400`). Re-run 1:18 AM ET: 39/0, 1,170 s wall incl. compile. Regression suites on this tip (12:54 AM ET, `-j 3`): invs_three_point_test 44/0 · invs_jvm_test 40/0 ·
invs_wasmtime_test 41/0 · invs_runner_test 39/0 · build_jit_test 35/0 · build_jar_test 40/0 · `clojure -M:endive-jit-test` 3 tests / 15 assertions / 0 failures.

### Still not claimed

- endive-in-TeaVM as the in-VS engine (out of scope for this ask); the in-VS point is VS's own interpreter.
- The wasmtime and JVM runs are host steps transcribed into receipts and re-checked in-VS (sha256 of leg and jar,
  argv, capability map); VS does not spawn them.
- The in-VS interpreter is slow (~16 min for ~100 M instructions); it is correct on this leg, not fast.
- Nothing is landed.
