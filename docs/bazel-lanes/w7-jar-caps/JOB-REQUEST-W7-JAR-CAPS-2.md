# JOB REQUEST — W7-JAR-CAPS-2 — caps.edn equals the landed miniature lock proven :caps

Lane: Wave 7 PREP, jar caps, after Wave 4 landed on integration.
Job id: W7-JAR-CAPS-2
To: Toby.

Please run this on **bilbo or frodo**. The pre-landing job W7-JAR-CAPS-1 is superseded. If `claude/bazel-w7-jar-caps` has already moved past `eeac2792a8` with a green receipt, this job is also superseded; stop and say so.

## Pin

- Repo: `johnmn3/valuescript`
- Branch: `claude/bazel-w7-jar-caps-wip`
- **Sha:** `1c5a59a5150a3d11babdd212b48feffd2ae19035`
- Verify: `git ls-remote https://github.com/johnmn3/valuescript.git refs/heads/claude/bazel-w7-jar-caps-wip` was this sha (or a later docs-only descendant) when filed. A later docs-only commit that only adds this request does not change the tree under test; still run against `1c5a59a5150a3d11babdd212b48feffd2ae19035`.
- This merge is integration `claude/zealous-lamport-t99phl` @ `9c8cd101530a7775335d9b72e726eb58833d9148` plus the caps.edn assertion `4249fb0f94`. The miniature lock is the landed lock (`79fd73d240e42847a242ccebf7df5138422a87c1`).

Checkout:

```
git fetch origin claude/bazel-w7-jar-caps-wip
git checkout --detach 1c5a59a5150a3d11babdd212b48feffd2ae19035
```

Work from the tree root.

## What runs

```
docs/bazel-lanes/w7-jar-caps/venue-jar-caps.sh
```

Both `bin/vs test -v build_jar_test` and `bin/vs run toolchain/print-jar-digests.vs` must exit 0, with 0 failed, 0 walled, and `equal=true` for the three miniature jars.

## Needs

- `wasmtime` on PATH (box uses 45.0.1), `git`, the tree's `bin/vs`.
- 2+ cores. Cold compile after the Wave 4 merge can take several minutes; budget **20 minutes** wall, 4G disk.
- Env: `VS_ENGINE=wasmtime`. No Bazel. No `records.py`.

## Outputs

Full command log, the test counts (N passed, 0 failed, 0 walled), and the three digest lines. Do not commit back; the lane will fast-forward `claude/bazel-w7-jar-caps` after the first green.
