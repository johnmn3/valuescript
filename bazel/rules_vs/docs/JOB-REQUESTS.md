# W3-C PREP — JOB REQUESTs (format: toby/bazel-plan docs/bazel-plan/JOB-QUEUE.md)

Monorepo layout (John, 2026-11-29 07:22 ET): rules_vs is `bazel/rules_vs/` in johnmn3/valuescript; the fixture is
`bazel/rules_vs/examples/mini/` and points `@vs` at the checkout it sits in (`vs.tree(path = "../../../..")`), so the
venue stages ONE checkout and needs no `--repo_env=VS_TREE`. W3C-1 is filed in the mailbox (bazel-grok/compiled-hosts
UPDATES.md) with the staged sha; this file carries the text. No key-equality comparison runs (W3 hold).

---

## JOB REQUEST W3C-1 — vs_library on the fixture under venue Bazel (rule emits artifact + manifest stub; worker reuse under Bazel; @deps fetch; engine-A key outputs collected, not compared)

To: Toby. Lane: W3-C (rules_vs core). One heavy leg.

1. **What runs** (`<R>` = the venue checkout of the staged sha):
   ```
   cd <R> && VS_ENGINE=wasmtime bin/vs run bazel/rules_vs/tools/key_harness.vs --check   # warm-up: builds term/hosts/c/vs-embed once, BEFORE Bazel hashes the tree
   cd <R>/bazel/rules_vs/examples/mini && mkdir -p ../../docs/evidence/venue
   bazel build --action_env=HOME --action_env=PATH --strategy=VsLibrary=worker \
     --worker_verbose --worker_max_instances=VsLibrary=1 --worker_max_multiplex_instances=VsLibrary=1 \
     --output_groups=+vs_keys,+vs_units //src/... //:deps_probe 2>&1 | tee ../../docs/evidence/venue/build1.log
   bazel build --action_env=HOME --action_env=PATH --strategy=VsLibrary=worker \
     --output_groups=+vs_keys,+vs_units //src/... //:deps_probe 2>&1 | tee ../../docs/evidence/venue/build2.log
   ls -la "$(bazel info output_base)/bazel-workers/" > ../../docs/evidence/venue/workers.txt
   cp -rL bazel-bin/src ../../docs/evidence/venue/bin
   ```
2. **Staged from**: johnmn3/valuescript, branch `bazel-grok/compiled-hosts-rules-vs`, the full sha given in the
   mailbox filing (ls-remote verified at filing).
3. **Needs**: W3-A's venue: Bazelisk + Bazel 8.x on PATH, output base on the big disk; 2+ cores, 4 GB; network at
   fetch (rules_java 8.6.1 — placeholder pin, W3-A may substitute its venue pin; 4 Maven jars sha256-pinned in
   examples/mini/build/deps/deps_lock.json; a remote JDK); on PATH: wasmtime 45.0.1, gcc, node, git.
   Expected: 10–20 min first build (the `@vs//:vs_tree` glob hashes ~100k tree files once; the worker's first VS
   compile ~30–40 s), seconds for the second.
4. **Outputs** (committed back to the lane branch under `bazel/rules_vs/docs/evidence/venue/`): build1.log (expect 5
   `VsLibrary` actions, one worker start, every `INFO: From VS leg …` line carrying ONE `vs-worker@<stamp>` with
   req#1..5; the 4 `deps_*` jars fetched), build2.log (0 actions executed), workers.txt, bin/** (5 targets'
   `.vsjar/` trees with `META-INF/vs/{artifact,caps}.edn`, `.vs.unit`, `.vs.key.edn`). Unit digests should equal the
   box's (docs/evidence/worker-pid-responses-monorepo.jsonl). Keys are collected only: the three-way comparison is
   the W3 gate, after Wave 2 is green.

---

## JOB REQUEST W3C-2 (after the hold; only if W2-C has not already staged it) — THE SESSION as the worker backend

Purpose: host worker.vs's action in `session-start.vs serve` (IMPL-PLAN §3.5 "the fast-loop session is the
worker"). Needs the dev image: `vs build --dev-image <work>` (a `:redef` link; the tree's own price line says
618 s on a 4-core box). Draft held until W2-C names its session seam for engine B, so the worker and engine B
share one backend rather than two. No command is drafted yet on purpose: the seam is W2-C's to name.
