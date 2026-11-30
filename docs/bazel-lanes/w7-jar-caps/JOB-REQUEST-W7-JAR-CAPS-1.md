# JOB REQUEST — W7-JAR-CAPS-1 — caps.edn equals the miniature lockfile's proven :caps

Lane: Wave 7 PREP, jar caps (Coordinator 12:14 AM ET, 2026-11-30). Preview / merge work is already on `claude/bazel-w7-jar-caps` @ `eeac2792a8`; this job only runs the new assertion. Land nothing.
Job id: W7-JAR-CAPS-1
To: Toby.

Please run this on **bilbo or frodo** (John, 9:12 PM ET: those venues are for the longest jobs). It is a cold `bin/vs test` of one suite after a large merge, expected over 60 s (a 60 s box attempt under load produced no output). Do not treat a later box receipt as a reason to skip filing — if the box path already posted a green result on `claude/bazel-w7-jar-caps` past `eeac2792a8`, this job is superseded; stop and say so.

## Pin

- Repo: `johnmn3/valuescript`
- Branch: `claude/bazel-w7-jar-caps-wip`
- **Sha (checkout this, not a later docs-only tip):** `4249fb0f94c10cbc19c0fb8c69cb2d8cbf61afa9`
- Verify: `git ls-remote https://github.com/johnmn3/valuescript.git refs/heads/claude/bazel-w7-jar-caps-wip` was this sha when the assertion was pushed (2026-11-30 00:36 ET). A later docs-only commit that only adds this job-request file does not change the tree under test; still run against `4249fb0f94c10cbc19c0fb8c69cb2d8cbf61afa9`.
- Parent: `claude/bazel-w7-jar-caps` @ `eeac2792a8e0259b793d8be6a58748a62a209132` (landing-preview @ `d8eb4779fe` + drift-tree @ `df6ca1c974` + the caps.edn assertion).

Checkout:

```
git fetch origin claude/bazel-w7-jar-caps-wip
git checkout --detach 4249fb0f94c10cbc19c0fb8c69cb2d8cbf61afa9
```

Work from the tree root.

## What runs

```
docs/bazel-lanes/w7-jar-caps/venue-jar-caps.sh
```

which is:

```
export VS_ENGINE=wasmtime
export VS_TEST_LEGS=0
bin/vs test -v build_jar_test
bin/vs run toolchain/print-jar-digests.vs
```

Both commands must exit 0. The test must report `0 failed` and `0 walled`. `print-jar-digests.vs` must print `equal=true` for each of `//src/mini:mini.core`, `//src/mini:mini.app`, and `//:mini_paths`, then `OK`.

## Needs

- `wasmtime` on PATH (box uses 45.0.1), `git`, the tree's `bin/vs`.
- 2+ cores. Cold compile of the test runner after the Wave 4 merge can take several minutes; budget **20 minutes** wall, 4G disk for the tree plus the wasmtime cache.
- Env: `VS_ENGINE=wasmtime`. No Bazel. No `records.py`. No writes from `toolchain/records.vs`.

## Outputs

Return the full command log (stdout+stderr), the `VS-TEST` / per-file pass line from `bin/vs test -v build_jar_test` (counts: N passed, 0 failed, 0 walled), and the three digest lines from `print-jar-digests.vs` (`label bytes=… sha=… sha2=… equal=true`). Do not commit back to the branch; the lane will fast-forward `claude/bazel-w7-jar-caps` from this SHA (plus a receipt/REPORT commit) after a green result.
