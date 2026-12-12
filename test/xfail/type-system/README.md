# The type-system plan — red-first test skeletons

The tests for units 1–8 and N of `docs/type-system/PLAN.md`. Each unit's skeleton lives in its own folder (`u1/` … `u8/`,
`un/`), beside its spec `docs/type-system/U<n>-*.md` (`UN-one-number-system.md` for unit N). They state what the unit must make true, written against the interfaces
the spec names. Until the unit lands they are red, or they do not compile because the interface does not exist yet. So
they live here, outside the default suite (`test/.vs-test-fixtures`), and each file's `;; gaps:` line names its unit's
gap ids (`TS-U<n>.<k>`, `TS-UN.<k>`) for `scripts/known-gaps`.

A test moves to `test/vs/` under the same file name, in the commit that turns it green. A skeleton that the unit's
implementation shows to be wrong is rewritten in the commit that says why, never weakened to pass (CLAUDE.md, "Gates
are plain checks").

Run a unit's folder, or one file of it, with the test-dir override (`VS_TEST_DIR`, the suite's root), for example:

```
VS_TEST_DIR="$PWD/test/xfail/type-system/u4" bin/vs test
VS_TEST_DIR="$PWD/test/xfail/type-system/u4" bin/vs test u4_redef
```

A path under `test/xfail` given to plain `bin/vs test` matches nothing, since `test/.vs-test-fixtures` keeps the folder
out of the default root (measured 2026-12-11: `bin/vs test test/xfail/type-system/u4/u4_static_test.vs` printed
`VS-TEST: files=0 pass=0 fail=0 walled=0 (no .vs test file matched under …/test)`, exit 1; the example here was that
form until then).
