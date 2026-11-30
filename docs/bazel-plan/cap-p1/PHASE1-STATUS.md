# Capability Phase 1 — status and proposed gate

Lane: close-out item 9, branch `claude/bazel-cap-p1`.
Plan of record: `toby/bazel-plan` @ `bd9325cd0ae0a4053fcd3e3d6dd1672b819e06f4`,
`docs/bazel-plan/wasi-capability-mapping-IMPL-PLAN.md`.
Base of this branch: integration `ae99ee3df7abb990b1cdf1fd6916c63868a435cf`.
This checklist is taken item-by-item from that plan (mainly §11 Phase 1, plus
the Phase 1-facing acceptance text in §1–§2, §1.4, §5.2, §6.3 and §8.2).
Snapshot of what was already on the branch at `21d4afd34c7` is recorded below;
later rows say when a remaining item landed.

## Proposed Phase 1 GATE

Quoted from the plan's own acceptance text, with section numbers:

> **§11 Phase 1 Gate:** "existing suites unchanged-green (carriers are
> additive; nothing re-routed yet)."
>
> **§11 Phase 1 Tests:** "per-protocol conformance tests run against *both*
> carrier families where the venue supports both (`vs test vs.cap-test`
> pattern per protocol); error-shape test (§1.4)."
>
> **§1.4:** every host error value crossing into the guest becomes
> `(ex-info msg {:capability <name> :interface <name> :code <wit-error-code> …})`.
> "Implemented once in the host-bridge layer (`vs.host` answer path and the
> WASI arm path), tested by a single conformance test per carrier."
>
> **§2 minting rule, as a gate:** "the census (§10) greps for carrier
> constructor references outside `vs.host.*` as a gate."

One line, for the lane's Gate field:

**Phase 1 GATE:** existing suites unchanged-green (carriers additive, nothing
re-routed) (§11); per-protocol conformance tests pass against both carrier
families where the venue supports both, plus the §1.4 error-shape test
(§11); constructor census greps source outside `vs.host.*` and is clean (§2).

The full Phase 0 census (`toolchain/caps-census.vs`, unclassified
dispositions) is a *different* phase (§11 Phase 0 / §10) and is not in this
gate. The constructor grep named in §2 is.

## Checklist

Status at `21d4afd34c7` is in the "at 21d4afd3" column. "now" is filled as
follow-up commits land on this branch.

### §11 Phase 1 files

| # | Item | Plan | at 21d4afd3 | now |
|---|---|---|---|---|
| F1 | `src/vs/cap.vs` — registry | §11, §1.1 (frozen W0-B; 30 standard + 3 provisional + 3 extensions) | **done.** Map byte-identical to blob `2d4d395dc9` on integration `ae99ee3df7`. `test/vs/cap_registry_test.vs` 206/0. | done |
| F2 | `src/vs/cap.vs` — ~30 protocols | §11, §1.2–§1.3, names only from the frozen registry | **done.** 29 defprotocols + `vs.cap/protocols` table + `vs.cap/wasi-version` "0.2.6" (§5.2). `test/vs/cap_test.vs` 411/0. | done |
| F3 | `src/vs/host/wasi.vs` — Family A carrier deftypes | §11, §2 Family A | **partial.** All named Family A types exist and implement the protocols, with private `mint-*`. They lower to in-memory handles, not yet to "existing arms" / preview1 fds (§2: "wraps a descriptor (component resource handle, or a preview1 fd integer in the arm path)"). | **done** as far as this seat can go without changing the kernel. Handles may carry a preview1 `:fd` or component `:resource`; `open-at` keeps them via `vs.host.lower/inherit`. In-memory remains the default (`vs test`). The WASI *kernel* arm path is not touched. |
| F4 | `src/vs/host/frame.vs` — Family B carrier deftypes | §11, §2 Family B | **partial.** FsDir, Net, HttpClient, TimerClock, FrameRandom, KvStore exist, with private `mint-*`. Ops are in-memory, not yet "lowered to frame families (`opfs`, plus a new `fs` family…)" / fetch / timer / random / kv (§2, §8.1). Browser-only `vsx:host` carriers (worker, prove) are not present. | **done** for existing vs.host families, additive, nothing re-routed. Default mint is still in-memory. A handle with `:backend :host` or `:stub` lowers FsDir to `opfs`/`fs`, HttpClient to `fetch`, FrameRandom to `random`, and KvStore to `kv`. TimerClock stays in-memory (the existing `timer` family is wait/count, not wall-clock `now`). Browser-only `vsx:host` (worker, prove) and a new descriptor-relative `fs` verb family are not added. |
| F5 | `src/vs/host/roots.vs` — Roots record + binding + startup check §8.2 | §11, §2, §6.3, §8.2 | **partial.** `Roots` record, `roots-from-grant`, `bind-roots!` as the root binding of `vs.cap/*roots*` (`:vs/host-bound`), and `vs.host.roots/check-world!` all exist; `test/vs/host_roots_test.vs` 48/0. Not yet named `vs.host/check-world!`, not called at instance start, and served-ops is not taken from `vs.host/served` / `VS_HOST_OPS` unless the caller passes them. | |

### §11 Phase 1 tests and gate

| # | Item | Plan | at 21d4afd3 | now |
|---|---|---|---|---|
| T1 | Per-protocol conformance tests against *both* carrier families, `vs test vs.cap-test` pattern per protocol | §11 | **partial.** One combined file `test/vs/host_carriers_test.vs` (241/0) covers both families for fs, clocks, streams, http, and net; some protocols (cli, pollable, preopens, kv, seed) are only on one family. Not split as a vs.cap-test pattern per protocol. | **done.** `test/vs/cap-test/conformance_test.vs` has one `deftest` per protocol, run against both families where the venue supports both; family-only protocols are tested on the family that implements them. `IHttpHandler` is not minted (incoming handler is a host role). `VS_ENGINE=wasmtime VS_TEST_TIMEOUT=180 bin/vs test -v 'cap-test/conformance_test\.vs$'` → files=1 pass=1 fail=0, 129 assertions. Combined `host_carriers_test` remains 241/0. |
| T2 | Error-shape test (§1.4), a single conformance test per carrier | §11, §1.4 | **partial.** Filesystem `no-entry` is tested on both families. There is not yet a conformance test *per carrier*, and the shape is implemented in each carrier ns's local `fail`, not once in the `vs.host` answer path. | **done** with E1. `test/vs/host_error_shape_test.vs` covers the `vs.host` answer path (20/0). `test/vs/host_carrier_error_shape_test.vs` is the per-family conformance test (WASI DirDescriptor + frame FsDir `no-entry`, 6/0). `host_carriers_test` still asserts the same shape on both families (241/0). |
| G1 | Existing suites unchanged-green (carriers additive; nothing re-routed) | §11 Gate | **not run** at 21d4afd3 against the integration receipt. Nothing in `src/` outside the new cap/host files was re-routed. | **met** (2026-11-29 19:05 ET). Same 119-file receipt suite on integration `ae99ee3df7` (no cap-p1 changes) and cap-p1 `aeaa0758`: both **pass=112 fail=5 walled=2** after timeout reruns. cap-p1 introduced **no** new failures or walls. See the classification table below. |

### §2 minting rule

| # | Item | Plan | at 21d4afd3 | now |
|---|---|---|---|---|
| M1 | Carrier constructors are not public vars; instances enter only via Roots, a protocol method, or an attenuation wrapper | §2 | **partial.** `mint-*` fns are private. VS `deftype` still emits public `->Type` / `Type--vs-new` factories (programs must not call them). | |
| M2 | Census greps for carrier constructor references outside `vs.host.*` as a gate | §2 (points at the §10 census) | **not done.** No grep tool or test existed at 21d4afd3. The full Phase 0 census is out of scope; this constructor grep is in the Phase 1 minting gate. | **done.** `src/vs/toolchain/caps_ctor_check.vs` + CLI `tools/caps-ctor-check.vs` + path list `tools/caps-ctor-src-files.txt` + `test/vs/caps_ctor_gate_test.vs`. Grep is over `src/**/*.vs` only, outside `vs.host.*`. Patterns: arrow factory, positional ctor form, and vs-new factory; CDP `Network.enable` is not a hit. `VS_ENGINE=wasmtime bin/vs test -v 'caps_ctor_gate_test\.vs$'` → files=1 pass=1 fail=0, 103 assertions. CLI: `VS_ENGINE=wasmtime bin/vs tools/caps-ctor-check.vs` → `caps-ctor-check: clean files=526`. |

### §1.4 / §8.2 wiring beyond the three files

| # | Item | Plan | at 21d4afd3 | now |
|---|---|---|---|---|
| E1 | Error shape implemented once in the host-bridge layer (`vs.host` answer path and the WASI arm path) | §1.4 | **not done** for the `vs.host` answer path (`value-of` still throws `ex-info` with only `{:answer m}`). The WASI *kernel* arm path is not touched (standing rule: do not change the kernel). WASI *carriers* already throw the §1.4 shape via a local `fail`. | **done.** `vs.host/raise` is the answer-path throw: `value-of`, `require-family!`, `closed!`, and `net-read` use it (additive §1.4 keys; `value-of` keeps `:answer`). The WASI *kernel* arm path is still not touched. Carriers delegate to `vs.host.err/raise` (same keys, tiny ns) so carrier compiles do not pull all of `vs.host`. `check-world!` is unchanged. |
| W1 | `vs.host/check-world!` at instance start, comparing required families to `VS_HOST_OPS` + preopens / Roots | §8.2 | **not done.** The check lives at `vs.host.roots/check-world!` and must be passed a served-ops set by the caller. | **done.** `vs.host/check-world!` takes the instantiation grant as an explicit argument (Roots, a grant map, or nil) so W4-D can call it without binding `vs.cap/*roots*`. Served-ops defaults to `(served)` (`VS_HOST_OPS`). Non-empty served-ops is a runtime ceiling (`:opfs` satisfies `:fs`). `vs.host.roots/check-world!` gained a 3-arity `[required roots served-ops]`; 1- and 2-arity still use bound `*roots*`. `VS_ENGINE=wasmtime VS_TEST_TIMEOUT=180 bin/vs test -v 'host_check_world_test\.vs$\|host_roots_test\.vs$'` → files=2 pass=2 fail=0, 22+48 assertions. |
| W2 | Required-families manifest baked into the program as a data literal at build time | §8.2 | **not done.** Tags/budgets are Phase 3. `check-world!` already accepts a set (keywords or registry names) so a later bake can pass it. | |
| W3 | `vs.core/eval` containment (eval takes an env whose capability content is the roots the caller passes) | §8.2 | **not in Phase 1, and blocked from this seat.** It would change the core, which this lane must not touch. It is recorded here so it is not silently dropped; it is not a Phase 1 file (§11). | |

### Deliberately not Phase 1

- Phase 0 full census and dispositions (§10, §11 Phase 0).
- Phase 2 facades (`vs.fs`, `vs.io`, …) and `clojure.*` root-resolved compat (§3, §11 Phase 2, §6.3).
- Phase 3 analyzer tagging, `:vs/host-bound` enforcement, budgets (§11 Phase 3). The analyzer is not changed.
- Phase 4 worlds, lockfiles, launcher, WASI-Virt (§11 Phase 4).
- Attenuation wrappers (§7) — a later library; Roots and protocol methods are the Phase 1 mint paths.
- `ISql` / wasi-sql (§8.1): not in the frozen `vs.cap/capabilities` registry; omitted on purpose.
- `IIoError` and `IHttpTypes` as dispatch protocols: the plan calls them data conventions (§1.3, §1.4).

### Readings already recorded at 21d4afd3 (unchanged)

- VS `defprotocol` emits a `defn` per method in one namespace, so method names cannot collide. Union methods live on the union protocol; language-level facets use a witness method; colliding WIT names are prefixed and `:wit` holds the WIT name.
- `IByteSource` is the §9 public byte-source surface over `wasi:io/streams`. `IPollable` is marked `:internal-to "vs.io"`.
- `satisfies?` on a cross-ns deftype is false even when the protocol table holds the impl under `:vs-type`; tests check the table and method results.

## Test counts at 21d4afd3

`VS_ENGINE=wasmtime bin/vs test -v 'cap_registry_test\.vs$|cap_test\.vs$|host_carriers_test\.vs$|host_roots_test\.vs$'`

- `cap_registry_test.vs` 206 passed, 0 failed
- `cap_test.vs` 411 passed, 0 failed
- `host_carriers_test.vs` 241 passed, 0 failed
- `host_roots_test.vs` 48 passed, 0 failed
- `VS-TEST: files=4 pass=4 fail=0 walled=0` (906 assertions)

## G1 run (2026-11-29 17:51–18:13 ET, America/New_York)

The banked existing suite is the `.vs-test-receipt.json` file list (command on the receipt: `VS_TEST_TIMEOUT=20 vs/bin/vs test -v`, 117 files dated 2026-10-04), not the current default 779-file `bin/vs test` tree (which includes cljs tests that are outside the receipt and already red for reasons such as `eve.host/defcore` not loaded). Discovery today lists **119** of the receipt paths; `src-editing/app.vs` and `helpers.vs` are fixtures and are correctly not run.

First pass, on `claude/bazel-cap-p1` @ `0efe6d33131`:

`VS_ENGINE=wasmtime VS_TEST_TIMEOUT=60 VS_TEST_JOBS=6 bin/vs test -v <receipt-path ERE>`

`VS-TEST: files=119 pass=96 fail=3 walled=20`

19 of the 20 walls were `compile rc 124: timeout 60s`. Those 19 were rerun with `VS_TEST_TIMEOUT=180 VS_TEST_JOBS=2`:

`VS-TEST: files=19 pass=13 fail=2 walled=4`

Combined receipt-suite result: **files=119 pass=109 fail=5 walled=5**.

Fails (none are cap-p1 tests; none require `vs.cap` or `vs.host.wasi` / `vs.host.frame`):

- `vs/intrinsic_callee_drift_test.vs` (5 passed, 1 failed)
- `vs/runtime_features_test.vs` (43 passed, 3 failed)
- `vs/str_bytes_test.vs` (54 passed, 5 failed)
- `vs/binary_abi_test.vs` (97 passed, 2 failed) — compiled on the 180s rerun
- `vs/wasm/phase_w4_roundtrip_test.vs` (196 passed, 1 failed) — compiled on the 180s rerun

Walls:

- `vs/fn_self_slot_test.vs` — compile rc 75: Unable to resolve symbol: `make-vector`
- `vs/threading/pool_api_test.vs`, `pool_shutdown_test.vs`, `thread_join_test.vs` — compile timeout at 180s on this box
- `vs/toolchain_bake_test.vs` — WALLED at run, form 364 `vs.toolchain.bake/json-text`

Carriers remain additive; nothing was re-routed.

### G1 triage vs integration `ae99ee3df7` (2026-11-29 18:26–19:05 ET)

The same 119 paths were run on a detached worktree at integration `ae99ee3df7abb990b1cdf1fd6916c63868a435cf` (no cap-p1 files) and compared to cap-p1 @ `aeaa0758887`. Protocol on both trees: first pass `VS_TEST_TIMEOUT=60 VS_TEST_JOBS=6`; compile-timeouts rerun at `VS_TEST_TIMEOUT=180 VS_TEST_JOBS=2`; remaining threading compile-timeouts rerun once at `VS_TEST_TIMEOUT=300 VS_TEST_JOBS=1`.

Final comparable counts: **both trees files=119 pass=112 fail=5 walled=2**. G1 is **met**: cap-p1 adds no new failures or walls relative to integration.

| File | cap-p1 @ aeaa0758 | integration @ ae99ee3df7 | Class |
|---|---|---|---|
| `vs/intrinsic_callee_drift_test.vs` | FAIL (5 passed, 1 failed) | FAIL (5 passed, 1 failed) | PRE-EXISTING |
| `vs/runtime_features_test.vs` | FAIL (43 passed, 3 failed) | FAIL (43 passed, 3 failed) | PRE-EXISTING |
| `vs/str_bytes_test.vs` | FAIL (54 passed, 5 failed) | FAIL (54 passed, 5 failed) | PRE-EXISTING |
| `vs/binary_abi_test.vs` | FAIL (97 passed, 2 failed) | FAIL (97 passed, 2 failed) | PRE-EXISTING |
| `vs/wasm/phase_w4_roundtrip_test.vs` | FAIL (196 passed, 1 failed) | FAIL (196 passed, 1 failed) | PRE-EXISTING |
| `vs/fn_self_slot_test.vs` | WALLED(compile rc 75: X 2 0 1649 Unable to resolve symbol: make-vector in this context) | same line | PRE-EXISTING |
| `vs/toolchain_bake_test.vs` | WALLED(run: form 364 vs.toolchain.bake/json-text) | same line | PRE-EXISTING |
| `vs/threading/pool_api_test.vs` | WALLED compile timeout at 60s and 180s; PASS (10 passed, 0 failed) at 300s | same: timeout/rc-1 at 180s, PASS (10/0) at 300s | PRE-EXISTING (timeout; not a cap-p1 regression) |
| `vs/threading/pool_shutdown_test.vs` | WALLED compile timeout at 60s and 180s; PASS (3 passed, 0 failed) at 300s | same: timeout 180s, PASS (3/0) at 300s | PRE-EXISTING (timeout; not a cap-p1 regression) |
| `vs/threading/thread_join_test.vs` | WALLED compile timeout at 60s and 180s; PASS (10 passed, 0 failed) at 300s | same: timeout/rc-1 at 180s, PASS (10/0) at 300s | PRE-EXISTING (timeout; not a cap-p1 regression) |

INTRODUCED by cap-p1: none. No cap-p1 fix was required.

## M2 run (2026-11-29 18:15 ET, America/New_York)

The first census test attempts walled on `Unmatched delimiter: )` at col 84 because the last assertion had one extra close paren after `(pr-str (:hits r))`. The library and a tiny test compiled; the extra `)` was the unbalanced form. Fixed, then:

- `VS_ENGINE=wasmtime bin/vs test -v 'caps_ctor_gate_test\.vs$'` → `VS-TEST: files=1 pass=1 fail=0 walled=0` (103 assertions)
- `VS_ENGINE=wasmtime bin/vs tools/caps-ctor-check.vs` → `caps-ctor-check: clean files=526` (exit 0)

## E1 run (2026-11-29 19:39 ET, America/New_York)

`VS_ENGINE=wasmtime VS_TEST_TIMEOUT=180 bin/vs test -v` over the host suites:

- `host_error_shape_test.vs` 20 passed, 0 failed
- `host_carrier_error_shape_test.vs` 6 passed, 0 failed
- `host_carriers_test.vs` 241 passed, 0 failed
- `host_bridge_test.vs` 11 passed, 0 failed
- `host_check_world_test.vs` 22 passed, 0 failed
- `host_roots_test.vs` 48 passed, 0 failed

`VS_ENGINE=wasmtime bin/vs tools/caps-ctor-check.vs` → `caps-ctor-check: clean files=527` (path list gained `src/vs/host/err.vs`).

`check-world!` with an explicit grant is unchanged (John's 18:24 ET ruling: it remains the enforcement point).

## T1 run (2026-11-29 19:44 ET, America/New_York)

`VS_ENGINE=wasmtime VS_TEST_TIMEOUT=180 bin/vs test -v 'cap-test/conformance_test\.vs$'`

`VS-TEST: files=1 pass=1 fail=0 walled=0` (129 assertions). One deftest per protocol in `test/vs/cap-test/conformance_test.vs`.

## F3/F4 run (2026-11-29 20:00 ET, America/New_York)

`VS_ENGINE=wasmtime bin/vs test -v 'host_lower_test\.vs$'` → files=1 pass=1 fail=0, 31 assertions.

`VS_ENGINE=wasmtime VS_TEST_TIMEOUT=180 bin/vs test -v` over the carrier + roots suites:

- `host_lower_carriers_test.vs` 16 passed, 0 failed
- `host_carriers_test.vs` 241 passed, 0 failed (in-memory path unchanged)
- `cap-test/conformance_test.vs` 129 passed, 0 failed
- `host_carrier_error_shape_test.vs` 6 passed, 0 failed
- `host_check_world_test.vs` 22 passed, 0 failed (`check-world!` API unchanged)
- `host_roots_test.vs` 48 passed, 0 failed

`VS-TEST: files=6 pass=6 fail=0 walled=0`

`VS_ENGINE=wasmtime bin/vs tools/caps-ctor-check.vs` → `caps-ctor-check: clean files=528`.

## Remaining work (from this checklist)


1. Name the Phase 1 GATE (this document) — done at `0efe6d33131`.
2. Constructor-grep gate over `src/` outside `vs.host.*` (M2) — done; see M2 row.
3. Implement the §1.4 shape once on the `vs.host` answer path; one error-shape conformance test per carrier (E1, T2) — done; see E1/T2 rows.
4. Wire `vs.host/check-world!` to `vs.host/served` (W1) — done; grant is an explicit argument for W4-D.
5. Per-protocol conformance tests, both families, `vs.cap-test` pattern (T1) — done; see T1 row.
6. Lower Family B (and A, where a handle names an arm/fd) to existing frames/arms, keeping the in-memory path for `vs test` (no host) (F3, F4) — done; see F3/F4 rows.
7. G1 — **met** (no new failures vs integration `ae99ee3df7`; both 112/5/2). W3 remains out of scope (core).

The proposed Phase 1 GATE (§11 unchanged-green relative to integration + §11 conformance/error-shape + §2 constructor census) is **met**. New stream-1 pin: `e19cedd37366940e025154ce5cdb084da073c20b` (the F3/F4 landing on `claude/bazel-cap-p1`). This supersedes the earlier item-9 pin `21d4afd34c7` for the completed Phase 1 follow-on.

Not remaining for this phase: W2 (Phase 3 bake), W3 (core, forbidden), Phase 0 census, ISql.
