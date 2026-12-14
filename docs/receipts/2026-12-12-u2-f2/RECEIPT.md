# U2 · D10-19 F2 re-derivation (2026-12-12, ET)

Tree: ts/unit-2 @ ffdf60891d (origin/main 1a649fd6b56 merged; pair 95a011effe3a3f6b). Dev image, no link.
Red test: test/xfail/type-system/u2/u2_redef_f2_test.vs (TS-U2.9).

## Measured

| row (3..8 params) | bin/vs run | bin/vs test |
| --- | --- | --- |
| plain defn defined twice | right at 3-7; 8 -> [8 8] | fails (8) |
| ^:redef defn defined twice | right at 3-7; 8 -> [8000 8000] | fails (8) |
| with-redefs on ^:redef | right 3-8 | passes |
| alter-var-root on ^:redef | [n n] at every arity | passes |

Command: `VS_AOT_CACHE=/workspace/u2-scratch/aot VS_TEST_DIR=test/xfail/type-system/u2 bin/vs test -v u2_redef_f2_test`
-> FAIL (2 passed, 2 failed). Per-deftest split (scratch): f2_0 FAIL, f2_1 FAIL, f2_2 PASS, f2_3 PASS.

## Not as ruled

- The ruling (out/u2.md 12:15 AM) says 4-8 args. 4-7 already answer the new body; only 8 fails.
- The ruling names "lk_dredef's guard (boot.vs ~3205-3218)". 3205-3218 is lk_defbit / lk_defvar (the D9-16 opt-out
  map). lk_dredef's F2 guard is boot.vs 12370 (`(>= i 0) & (>u n 3) & (zero? (lk_defvar L i))` -> -1). It does not
  explain the 8-only failure: a ^:redef def is opted (lk_defvar 1), so the guard passes it.
- What 8 has that 3-7 doesn't: 8+ params is a WIDE fixed arm (program_runtime.vs 20219-20220: private 0x01"wa"+N+count
  leaf, framed six-plus-rest). Its site binds through boot.vs lk_wadef (4975-4995), which takes the FIRST wa leaf
  (`(when (< f 0) ...)`) and never consults st_override_n, the defined-twice check the 3-7 path runs (boot.vs ~5212).
  Likely producer: lk_wadef / its call site. Not fixed: it is not the ruled location, and a kernel change can't be
  checked without the held link.
