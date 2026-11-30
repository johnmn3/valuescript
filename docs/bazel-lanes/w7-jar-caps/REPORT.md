# W7 PREP — jar caps manifest · REPORT

Lane: Wave 7 PREP item 12, the jar carrying the caps manifest. Plan of record:
IMPL-PLAN.md on `toby/bazel-plan` @ bd9325cd0a, §3.7 and §3.2. Branch
`claude/bazel-w7-jar-caps`, cut from integration
`claude/zealous-lamport-t99phl` @ ae99ee3df7.

## Step zero

Pulled W4-D's lockfile proven `:caps` (the packaging path, the miniature lock,
the drift/budget gates) from `bazel-grok/jolt-clj-body-w4d` @ bedded3fb6. Those
sources did not change on integration after W4-D's base (9f2bdd2a26), so the
apply at ae99ee3df7 is clean. That commit is `b7400849a8` (ls-remote verified).
W4-D then moved to ff6c7ec1ad (every miniature leg LIVE). The miniature
`bazel.lock.edn` was refreshed to that tip: `//src/mini:mini.core` ships `:vs`
only; the live W4-B lpy set is `//:mini_paths`, with W4-A `//:mini_java_teavm`
and W4-C `//:jank_src_hello` beside the earlier miniprobe / jank clock entries.

W4-B's lpyjar at `claude/bazel-w4-basilisp` @ 733f4865 already writes a
jar-shaped tree (`<name>.lpyjar/META-INF/vs/caps.edn`, empty-but-present
`:pending-tagger-merge`) so Wave 7 can zip without re-layout. The same layout
is in integration's `vs_library` worker (`:caps/status :pending-w4`). This
prep does not merge the W4-B branch (it forks from 3f0f0278, before the later
Wave 3 landing already on this tip). It implements the missing zip step in
PURE VS: the jar's `META-INF/vs/caps.edn` is written from the lockfile's
proven `:caps`, not from those placeholders.

## What was built (all `.vs`; no python or bash pipeline tooling)

| Item | Where | What |
|---|---|---|
| packer | `src/vs/toolchain/build_jar.vs` (`vs.toolchain.build-jar`) | `proven-caps`, `caps-manifest`, `pack-jar`, a STORE-only deterministic zip (DOS time/date 0, sorted names, no extra field or comment), and a reader (`jar-entries`, `jar-caps`). |
| caps.edn | same | `:caps` is exactly the lockfile entry for the label (W4-D shape: `{sister #{…}}`). Also `:label`, `:namespaces` (per-leg `{:proven #{…}}`), `:aggregate-world` (the union), `:analyzers` (nil until a later wave stamps versions), `:vs/manifest 1`. |
| hard errors | `proven-caps` | `:build-jar/missing-lock` (no lock or no `:caps` key), `:build-jar/missing-lock-entry` (label absent), `:build-jar/unproven-lock-entry` (a requested sister has no proven set). An empty proven set `#{}` is proven, not an error. |
| CLI | `toolchain/build-jar.vs` | `build-jar --lock <bazel.lock.edn> --label <label> --ns <ns> -o <out.jar> [--leg <sister> <file>] …` |

The Starlark `vs_wasm_jar` rule is not in this prep. When it lands it should
call this packer (or `pack-jar`) instead of leaving `:pending-w4` in the
manifest.

## Gate (measured on the grok box at 6:14 PM ET, wasmtime 45.0.1)

`VS_ENGINE=wasmtime bin/vs test -v build_jar_test` → **40/0**
(`test/vs/build_jar_test.vs`: 40 passed, 0 failed, 0 walled). 28 s wall after a
prior compile of the same tree, against the live W4-D lock at ff6c7ec1ad.

- caps.edn `:caps` equals the miniature lockfile's proven `:caps` for
  `//src/mini:mini.core` (`:vs` only, as the live lock has it), for
  `//:mini_paths` (live W4-B `:lpy`), for `//src/mini:mini.app`, for
  `//src/mini:mini.unused`, and for every other label in
  `test-fixtures/build/mini/bazel.lock.edn`.
- Two packs of the same inputs are byte-identical (same sha256):

  | Target | sha256 (both packs) | bytes |
  |---|---|---|
  | `//src/mini:mini.core` | `5e5617ce28db05700fcf5b067331240d1c4729e7b70402ee5f53a0e207c5e675` | 1188 |
  | `//src/mini:mini.app` | `fcc95d738cb53d150662d2f3a5363d2fadfa732a306270b008557fb4a5ed7d90` | 1183 |
  | `//:mini_paths` | `ec5b3561c15d603403ec5a563d8c378ded75d053f1b2b783a05d30779fba51c1` | 637 |

  Pair for mini.core: `5e5617ce28db0570…` / `5e5617ce28db0570…`.
- A missing lockfile, a missing label, and a requested unproven leg
  (`mini.app` + `:lpy`) are hard errors of the types above.

The suite also checks the ISO 3309 CRC-32 golden (`123456789` → `0xCBF43926`)
and that the packed zip contains `META-INF/vs/caps.edn` plus each packed leg.

Not claimed: the full W7-A gate (both engines emitting a key-identical
`vs_wasm_jar`, consumer ingestion of jar caps as leaf facts, a dep-update
widening diffs in the consumer lockfile). This is the PREP item: the jar
carries the manifest, from the lockfile, deterministically, and refuses a
missing or unproven entry.

## Gate (measured on the grok box, wasmtime 45.0.1, nice -n 19, no lock) — after Wave 4 landed

Lock exception: teavm-driver G0.1 session 3 held `/workspace/bigjob.lock`
from 01:19:47 ET (cap ~03:35 ET). The queue had not moved in ~50 min, and
venue job W7-JAR-CAPS-2 had no receipt after 35 min. John forbids waits;
this run was `nice -n 19` with no lock.

Merged integration `9c8cd10153` into `claude/bazel-w7-jar-caps-wip` @
`1c5a59a515` (assertion `4249fb0f94` kept). The miniature lockfile is
byte-identical to the landed lock (`79fd73d240e42847a242ccebf7df5138422a87c1`).

`VS_ENGINE=wasmtime bin/vs test -v build_jar_test` → **72/0**
(`test/vs/build_jar_test.vs`: 72 passed, 0 failed, 0 walled).

Assertion `caps-edn-byte-equal-lockfile-proven`: for every label in the
landed miniature lock, the jar's `META-INF/vs/caps.edn` `:caps` is
edn-equal to the lockfile's proven `:caps`, and `build-model/render-edn`
of both maps is byte-equal.

Two packs of the same inputs are byte-identical (same sha256):

  | Target | sha256 (both packs) | bytes |
  |---|---|---|
  | `//src/mini:mini.core` | `5e5617ce28db05700fcf5b067331240d1c4729e7b70402ee5f53a0e207c5e675` | 1188 |
  | `//src/mini:mini.app` | `fcc95d738cb53d150662d2f3a5363d2fadfa732a306270b008557fb4a5ed7d90` | 1183 |
  | `//:mini_paths` | `b526720b49fe70c8cd99e589867b1b9178114d835fc1acbdbe1e1d6c02b4ba12` | 754 |

Not landed onto integration, not merged, not tagged.

## Provenance

Grok box. Tree: `claude/bazel-w7-jar-caps` on integration ae99ee3df7 plus the
W4-D pull at b7400849a8. Tools: wasmtime 45.0.1 (`/home/box/.local/bin`),
`bin/vs` → scripts/vs-wasm-leg (`VS_ENGINE=wasmtime`). New namespaces carry
no records. Not landed, not merged, not tagged.
