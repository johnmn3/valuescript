# U2 steps 4-6 · compile-only checks (2026-12-12, ET)

Tree 7e10aed990 (worktree), pair 95a011effe3a3f6b, under flock /workspace/bigjob.lock, 1:04-1:14 AM ET. No harvest,
no link.

| check | result | before (tree 1177260e56) |
| --- | --- | --- |
| corpus-emit jit/runtime_abi.vs | 178/182, 22 s | 178/182 |
| corpus-emit analyzer.vs | 1689/1760, 250 s | 1675/1744 |
| corpus-emit jit_wasm.vs | 1372/1430, 138 s | 1356/1414 |
| corpus-emit toolchain/records.vs | not a corpus file (rc 2) | - |
| scripts/dsl-port-gate boot | rc 1, 127 s: did not reach the boot port | - |
| TIER1 (push hook) | GREEN on every push | GREEN |

- corpus-emit: every form not reported is a declare (forms.tsv: 0 non-declare rows unreported, 0 trips). Every new
  form (w5-unboxed-*, w5-typed-*, ty-unboxed-*, ty-typed-*) emits. The two new unreported analyzer forms are the two
  new declares.
- dsl-port-gate boot failed in a toolchain tool's compile, before the gate read boot.vs: "LINK-TEMPLATE valuescript.wasm
  (the core does not carry 1 name(s) this program names: U 1)", then "the native engine's build exited 72 (left at
  /home/box/.cache/vs-tools/attach-sourcemap-713743e55a73b049.building.wasm)", "the tool .../toolchain/attach-sourcemap.vs
  did not compile". So the boot.vs X-row change has no gate result; the probe build's kernel leg checks it.
  Command: cd <tree> && scripts/dsl-port-gate boot
- Red tests (bin/vs test, the installed front of the pack, which does not carry these edits: "this tree's front sources
  are newer than the installed front; running the installed front (no compile)"):
  - u2_unboxed_claim_test 6/6 PASS
  - u2_protocol_call_test 6/6 PASS, after a fix to the test (a redefined Sq had shadowed the other rows; its row is now
    a separate type, Cube). The rows pin the answers; the arm isn't written.
  - u2_redef_f2_test 2 passed, 2 failed (the two 8-arg defined-twice rows, as measured)
