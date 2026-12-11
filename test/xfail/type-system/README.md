# The type-system plan — red-first test skeletons

The tests for units 1–8 and N of `docs/type-system/PLAN.md`. Each unit's skeleton lives in its own folder (`u1/` … `u8/`,
`un/`), beside its spec `docs/type-system/U<n>-*.md` (`UN-one-number-system.md` for unit N). They state what the unit must make true, written against the interfaces
the spec names. Until the unit lands they are red, or they do not compile because the interface does not exist yet. So
they live here, outside the default suite (`test/.vs-test-fixtures`), and each file's `;; gaps:` line names its unit's
gap ids (`TS-U<n>.<k>`, `TS-UN.<k>`) for `scripts/known-gaps`.

A test moves to `test/vs/` under the same file name, in the commit that turns it green. A skeleton that the unit's
implementation shows to be wrong is rewritten in the commit that says why, never weakened to pass (CLAUDE.md, "Gates
are plain checks").

Run one file with the test-dir override, for example:

```
bin/vs test test/xfail/type-system/u1/u1_type_table_test.vs
```
