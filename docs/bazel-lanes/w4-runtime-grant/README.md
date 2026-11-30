# W4 runtime-grant — grant-restricted instantiation, glj leg

Source orders: Coordinator 6:25 PM ET 2026-11-29 (NEW WORK), scoped to glj only by the 7:15 PM ET re-prioritize
(1brc owns python.wasm on claude/bazel-w4-basilisp-grant), shaped by John's 6:24 PM ET ruling:
runtime reach ∩ spawn grant ⊆ declared needs, enforced at spawn, with the ceiling mapped in full.

Branch `claude/bazel-w4-runtime-grant` was cut from integration `claude/zealous-lamport-t99phl` @ ae99ee3df7. It
merges `claude/bazel-cap-p1` @ 3f87217af5, a fast-forward that brings vs.host/check-world! with the explicit
instantiation grant (aeaa075888) and vs.host.roots.

- `src/vs/toolchain/glj_grant.vs`: `ceiling` (build_proof prove-module! over the unit's wasip1 module; no map
  means refuse) and `instantiate!`. Both inclusions are `vs.host/check-world!` calls, so there is no second
  checker: (1) the capabilities of imports the grant does not supply are checked against the spawn grant, which
  refuses by name and adds the import; (2) ceiling ∩ grant is checked against the budget. It answers the
  supplied imports, the shipped proven set and the wasmtime world (--dir / --env / --tcplisten only as granted).
- `test-fixtures/glj-grant/`: hello (prints) and tcp (sock_accept on fd 3), go1.27.3 GOOS=wasip1, with their
  grants in spawn-grant.edn. Sources are in src/.
- `test/vs/glj_grant_test.vs`: 31 assertions.
- Evidence: `evidence/hello-under-grant.log` (wasmtime run with the planned args prints "glj unit under its
  grant: 42", exit 0) and `evidence/SHA256SUMS`.

Box results 2026-11-29 ET: glj_grant_test 31/31; host_check_world_test 22/22; build_proof_test 19/19;
caps-ctor-check clean, 528 files. W4-D (jolt-clj-body) consumes `instantiate!`'s :proven as the shipped set.
