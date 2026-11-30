# Wave 7 on integration — bazel-grok/jolt-clj-body-w7-int (2026-11-30, grok box, ET)

Base: integration claude/zealous-lamport-t99phl @ 3bfc095ecd. Merges: claude/bazel-w7-gate @ b687ca58a0 (9bc8a40600; bazel/gen/{gen.manifest,keys.edn} conflicts kept the W7 side), census fix 0557ea0a29 (8359995ffb). Producer regen 3d31e385d6 (build-starlark; build-gen 548 targets and build-proof --tree 383 unchanged).

Checks @ 3d31e385d6 (tools compiled from this tree with bin/vs compile, wasmtime 45.0.1):
- check-build-gen-fresh: FAIL x2 before regen (gen-fresh-before.txt — the code claude/bazel-w7-landing-preview3 1d7baa93d0 carries), PASS x2 after (gen-fresh.txt)
- records check records: definitions 18745 · stale 0 · doubled 0
- check-caps-drift (tree): GREEN 379 wasm artifacts
- check-build-lock (tree): GREEN, 2 lockfiles
- build-proof --tree: 383 artifacts · 3961 imports · 0 unknown · 23 refused (no staged out/)
- build-proof --package mini: PACKAGED 8/8, :lpy PROVEN (python.narrowed aa68165b staged from drift-budgets/vs, removed after; caps.proof.edn unchanged)
- Named suites, 18/18 PASS across two runs. Run A (suites.txt, 60 s bound): 5 compile walls (rc 124) under box load 16–81 on 8 cores. Run B (suites-b.txt, VS_TEST_TIMEOUT=300) passed all 5 and the W6 four: wave2_gate 19/0, build_dispatch 157/0, build_drift 98/0, build_engine 135/0, build_model 51/0, build_proof 27/0, host_check_world 22/0, build_jar 72/0, build_jit 35/0, invs_compiled 39/0, invs_jvm 40/0, invs_runner 39/0, invs_three_point 44/0, invs_wasmtime 41/0, lpy_w6_enforcer 15/0, w6_convergence 39/0, w6_lpy_rehearsal 39/0, w6b_teavm_rehearsal 29/0.

Compared with preview3 1d7baa93d0: the code matches before the regen. The only difference is the -w7gate job/run docs that preview3 carries through 9112d4b844. preview3 has no regen, so gen-fresh FAILs on it. This branch adds the producer regen.
