# DEFECT (Wave 6 landing on Wave 4): two `vs.host/check-world!` APIs collide

Found by jolt-clj-body (W4-D) 2026-11-29 23:10–23:26 ET, grok box, wasmtime 45.0.1, VS_ENGINE=wasmtime.

**Repro.** Start at `bazel-grok/jolt-clj-body-w6` @ 2921bb5c4b (= Wave 4 landing set: claude/bazel-w4-drift-tree
df6ca1c974, which carries compiled-hosts' preview 171dac67b1, plus claude/bazel-w4-runtime-grant e6f331f33e).
`git merge dcfde2f2b1` (claude/bazel-w6-prep) conflicts in `src/vs/host.vs` (plus the generated files). Neither side
can simply win:

- Wave 4 side, compiled-hosts aeaa075888 (18:25 ET, "Phase 1 W1: vs.host/check-world! takes an explicit instantiation
  grant for W4-D"): `(check-world! required grant)` / `(check-world! required grant served-ops)`. Callers:
  `src/vs/toolchain/glj_grant.vs` (W4 runtime-grant, ds-lanes) and `test/vs/host_check_world_test.vs`.
- Wave 6 side, eve-release 2d54f7e0ad (21:14 ET, "W6 convergence: vs.host §2.3"): `(check-world! required)` /
  `(check-world! required served-ops)` + `startup!`, `grant-ops`, `announce`, `launch-env`. Caller:
  `test/vs/w6_convergence_test.vs`.

Taking the W6 side (`git checkout --theirs src/vs/host.vs`) and running the three suites:

| suite | W4 set alone (2921bb5c4b) | W4 set + W6 prep |
|---|---|---|
| glj_grant_test | PASS 31/0 | WALLED: `glj-grant: ceiling ∩ spawn grant is not ⊆ budget — Wrong number of args (3) passed to a fn` |
| host_check_world_test | PASS 22/0 | WALLED: `ArityException Wrong number of args (3)` |
| w6_convergence_test | (not on this tree) | PASS 32/0 |

Logs: `w4set-checkworld-tests.txt`, `w6-on-w4-checkworld-tests.txt` (beside this file).

**Caps gates are not affected:** on the same W4+W6 tree, build-gen 542 · build-starlark stamp c1ddef40… · build-proof
--tree 0 unknown · `--package` PACKAGED 8/8 · check-caps-drift GREEN · check-build-lock GREEN · gen-fresh PASS both
halves (`w6-on-w4-caps-gates.txt`). W6 adds no wasm artifact; it is caps-neutral.

**Producers:** eve-release (W6 prep, lands second, so it rebases onto Wave 4) and compiled-hosts (the explicit-grant
arity W4-D asked for). W4-D needs ONE `check-world!` that takes an explicit grant (Roots or a §6.1 grant map) and the
served-ops set, so the spawn-grant enforcer for shared-runtime legs (runtime ceiling ∩ spawn grant ⊆ budget) can be
named as the W6 enforcer. Not forked here; the reconciliation is the producers'.
