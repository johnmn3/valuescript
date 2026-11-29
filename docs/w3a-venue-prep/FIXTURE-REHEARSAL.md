# Fixture rehearsal on the grok box — 2026-11-29 11:49–11:55 ET

REHEARSAL only. Not venue proof. Job W3-A-VENUE-INSTALL-2026-11-29 stays
queued with Toby. This write-up is the box run of the miniature fixture
(`claude/bazel-w3-fixture` @ `773b899840df003b7b93ebabad780344fab10043`,
workspace root `test-fixtures/build/mini`) plus the key comparison John
asked for. The Bazel build of `//bazel/gen/src/mini:mini.core` and
`:mini.app` failed twice the same way; per instructions the build was
stopped and is not claimed.

## 1. rules_vs location (read-only; not modified, not pushed by this seat)

Live package (monorepo, John 07:22 ET: no separate repo):

- Path: `/workspace/bazel-vs-impl/lanes/rules-vs/vs-int/bazel/rules_vs`
  (defs at `vs/defs.bzl`)
- Checkout root: `/workspace/bazel-vs-impl/lanes/rules-vs/vs-int`
- Branch: `bazel-grok/compiled-hosts-rules-vs`
- HEAD: `18af9626e387b4b222ee45bc14eb3bd9ead9fba4`
  (`W3-C: harness with ds-lanes' engine-B key table ...`, 2026-11-29
  11:42:31 -0500)
- Owner / author: compiled-hosts (W3-C) `<w3c-prep@box.local>`
- Remote: `https://github.com/johnmn3/valuescript.git`
- Pushed: yes. `git ls-remote origin refs/heads/bazel-grok/compiled-hosts-rules-vs`
  → `18af9626e387b4b222ee45bc14eb3bd9ead9fba4` (matches HEAD; no upstream
  was configured locally, but the ref is on origin).
- Working tree was clean. This seat did not edit, commit, or push it.

An older prototype also exists at
`/workspace/bazel-vs-impl/lanes/rules-vs/proto/rules_vs` (not the live
tree). Fixture source bytes at 773b899 and in this checkout are
identical (`core.cljc` `13b74982…`, `app.vs` `e422ddec…`, `unused.vs`
`0f77cf43…`). `term/hosts/c/vs-embed` is already built in the W3-C
checkout (32,225,360 bytes, 07:11 ET).

## 2. Box setup

- Disk / load at 11:43 ET: `/dev/vdc` 128G, 119G free; load 5.54 / 4.46 /
  3.91 on 8 cpus. At the first fixture build (11:49) load was 2.22 / 3.72
  / 3.83.
- Pins: Bazelisk v1.31.0, Bazel 8.9.0 (`Build label: 8.9.0`), already
  installed user-local under `/var/tmp/w3a-venue-bazel/bazel-out`.
- Workspace: `/var/tmp/w3a-venue-bazel/ws-fixture` — `git archive` of
  `test-fixtures/build/mini` at 773b899, plus this lane's
  `MODULE.bazel` / `BUILD.bazel` / `.bazelrc` (exports `//:src/mini/…`,
  inlines `bazel/gen/deps.MODULE.bazel` which currently has no
  `bazel_dep` lines, `local_path_override` to the rules_vs path above,
  `vs.tree` → the W3-C checkout, `--incompatible_strict_action_env`,
  pinned `PATH` including `/home/box/.local/bin` (wasmtime 45.0.1),
  pinned `HOME=/home/box`, `TMPDIR=/tmp`, `--disk_cache` on
  `/var/tmp/w3a-venue-bazel/bazel-out/disk-cache-fixture`, output base
  `…/ob-fixture`).
- Staged copies of that skeleton (J path placeholders) live in
  `docs/w3a-venue-prep/fixture-skeleton/`.

## 3. Build attempts — stopped after two failures of the same shape

`bazel version` was green (8.9.0). Analysis of the two targets succeeded
(8 packages, 1485 configured). Execution of the VS leg did not.

1. First `bazel build //bazel/gen/src/mini:mini.core :mini.app` (default
   multiplex worker): `vs-wasm-leg: line 909: HOME: unbound variable`.
   Cause: `--incompatible_strict_action_env` does not inherit `HOME`, and
   the launcher runs under `set -u`. Fixed in *our* `.bazelrc` with
   `--action_env=HOME=/home/box` (not a rules_vs edit).
2. Retry with HOME pinned, still as a multiplex worker:
   `vs-worker@… req#1 ERROR src/mini/core.cljc (No such file or directory)`.
   The file was present in the execroot at
   `execroot/_main/src/mini/core.cljc`. Params passed `--src src/mini/core.cljc`.
3. Second attempt of the source-not-found failure, with
   `--strategy=VsLibrary=standalone` (non-worker fallback): the same
   error, `ERROR src/mini/core.cljc (No such file or directory)`.
   Elapsed 0.225s. Build did not complete.

A manual run of the same worker command from the execroot, with the
source sitting in `$PWD/src/mini/core.cljc`, failed the same way. A
wasmtime argv trace showed the preopens:

```
--dir /tmp/vs-windows.<tmp>::/
--dir <VS tree>/src/vs/kernel/wasm::/vs1
--dir /tmp/vs1-prelude-<id>::/vs1-lib
--dir <execroot>/external/rules_vs+/tools::/vs1-src
--dir <execroot>::/vs1-cwd
```

The execroot is preopened as `/vs1-cwd`, not as `/`. The worker's
`slurp` of the relative path `src/mini/core.cljc` therefore looks under
the temporary `/` window, not the execroot. That is why the file is
invisible to the VS guest even though it exists on the host. This seat
did not modify rules_vs or the VS launcher to work around it. Logs:
`rehearsal-logs/fixture/`.

Because the VS leg never completed, there is no execution-log spawn
digest and no `<name>.vs.key.edn` from host Bazel, and the clean /
fresh-output-base disk-cache-hit proof could not be run.

## 4. Which key engine B computes (apples to apples)

John's comparison targets, from the fixture tests at 773b899
(`test/vs/build/w3_fixture_keys_test.vs`):

- mini.core `54dd4395e477920aae73be3c31135d333a32ea86ee17da340a2b40209844b9bb`
- mini.app  `82f95ed6265183d1e5cdfdbca023379eaa20b16645de9fff16431ecfb864aba0`

Those are **not** host-Bazel spawn digests, and they are **not** keys of
the real fixture source bytes. They are `vs.toolchain.build-keys/action-key`
over a *synthetic* `eng/edit` graph whose unit digests are the literal
strings `"core-1"` and `"app-1"`, with **no `set-action`**. `action-key`
coerces a missing tool/cmd/env to `{:id nil :digest nil}`, `[]`, and
`{}`. The canonical EDN that hashes to those values is:

```
mini.core:
{:cmd [] :env {} :grant nil :inputs ["core-1"] :rule nil :sister :vs
 :tool {:digest nil :id nil} :unit :ns}
  → 54dd4395e477920aae73be3c31135d333a32ea86ee17da340a2b40209844b9bb

mini.app:
{:cmd [] :env {} :grant nil :inputs ["app-1" "core-1"] :rule nil :sister :vs
 :tool {:digest nil :id nil} :unit :ns}
  → 82f95ed6265183d1e5cdfdbca023379eaa20b16645de9fff16431ecfb864aba0
```

(`action-key` sorts `:inputs`, so app's key-inputs `["core-1" "app-1"]`
become `["app-1" "core-1"]` in the hash.)

The apples-to-apples key for the *real* miniature — the one engine B
computes when `repl-build` `open!`/`build!` (or `plan`) is run over
`test-fixtures/build/mini`, and the one the rules_vs worker writes to
`<name>.vs.key.edn` — is `action-key` of the **vs-leg-1** map, with
real unit digests (`bk/unit-digest` of
`{:unit :ns :sister :vs :records [] :srcs [<sha256 of source bytes>]}`)
and `:cmd ["vs-leg" <project-relative src path>]`. Independently
recomputed from the fixture bytes (and matching W3-C / ds-lanes'
published engine-B table at
`bazel/rules_vs/docs/evidence/w3/ds-lanes-ENGINE-B-key-table.edn`,
sha256-checked by W3-C, keys also in `engine-b.edn`):

```
mini.core unit 448f3ed00c665b1f6b640eefb2c8dd4239444f0defbea0e7fc3e4571dc50935b
  (srcs [13b749829f6ddb3b99cd914b595be968a51f317c3741c55e8794fd8673923d6f])
mini.app  unit 82b63ef7e9838152996f0728eaa8396f0eb9b63ff4c0d2ce2b492d26570bb8bc
  (srcs [e422ddec39494b0b48e94c6ecc516e6e6f2d59a9e61c5be0f06a5605f798c91a])

mini.core action key
  {:cmd ["vs-leg" "src/mini/core.cljc"] :env {} :grant nil
   :inputs ["448f3ed00c665b1f6b640eefb2c8dd4239444f0defbea0e7fc3e4571dc50935b"]
   :rule :vs.build/vs-leg-1 :sister :vs
   :tool {:digest "vs-leg-1" :id "vs.toolchain.repl-build"} :unit :ns}
  → 685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379

mini.app action key
  {:cmd ["vs-leg" "src/mini/app.vs"] :env {} :grant nil
   :inputs ["448f3ed00c665b1f6b640eefb2c8dd4239444f0defbea0e7fc3e4571dc50935b"
            "82b63ef7e9838152996f0728eaa8396f0eb9b63ff4c0d2ce2b492d26570bb8bc"]
   :rule :vs.build/vs-leg-1 :sister :vs
   :tool {:digest "vs-leg-1" :id "vs.toolchain.repl-build"} :unit :ns}
  → 4df24fa7c05c115bfcbe2e4c43bee7045960d3eaed3804dc088b3adde813d970
```

(mini.unused, not requested but in the same table:
`afce5592e8478535124ccb5354025f298a39754f2bd05295861d8f607022ec2b`.)

A third, different number is host Bazel's *spawn* digest in the
execution log (`digest.hash` on the `VsLibrary` action). That key
includes the worker command line, the exec-root-relative inputs, and the
pinned action env (PATH/HOME). It will not equal either 54dd4395… or
685f3ee9…. The three-way proof compares the **vs-leg action key**
(engine A column = `<name>.vs.key.edn` `:key`, engine B column = the
engine's action-log `:key`, generator column = the same map hashed by
build-keys). Compare 685f3ee9… / 4df24fa7… for that. Compare 54dd4395… /
82f95ed6… only with another synthetic `eng/edit` of placeholder
digests.

## 5. What remains

- Prep gate and the Wave-3 fixture build on a venue: not done.
- Draft (not filed) job prompt for Toby:
  `docs/w3a-venue-prep/jobs/J-FIXTURE-JOB.md`.
- If J hits the same slurp/preopen failure, return the worker log and
  wasmtime `--dir` lines; do not claim disk-cache hits or engine-A
  execution-log digests.
