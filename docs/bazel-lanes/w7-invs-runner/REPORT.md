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
  `test-fixtures/build/mini/bazel.lock.edn` with one `:vs` leg (a fixture module importing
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
