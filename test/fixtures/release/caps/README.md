# test/fixtures/release/caps — the release cap gate's fixtures (docs/release-model-PLAN.md §11)

`bundle.edn` is the caps set the tests check against: `fixture/pure` may reach nothing, `fixture/env` the
environment, `vs/core` nothing. `delta-unauth-cap/` is a NEGATIVE fixture (EXPECT-RED): a delta for `fixture/pure`
whose new `fixture.pure/f` names `System/getenv`. `test/vs/release_test.vs` holds that it is refused at delta cut
and — written past the cut, with a forged ok verdict — refused again at hydrate (`verify-release`).

`records-green/` and `records-red/` are whole fixture trees (a `records/` beside a `release/caps/` bundle) for the tree gates' RECORDS MODE
(`toolchain/check-caps-drift.vs --records <tree>`, docs/release-model-PLAN.md §11.2 G1). `records-green` holds records within their
libraries' caps and one module importing only the record ABI's own modules (`l u env`); it is GREEN, and tree mode over this directory
proves it as a nested records tree. `records-red` (EXPECT-RED) holds four findings: `fixture.pure/g` names `System/getenv` and so does
`fixture.pure/f` through it (fixture/pure may reach nothing), `fixture.pure/x` names `System/loadLibrary` (no host-name row), and
`fixture.pure/m`'s module imports `zz/y` (no capability table names it). `test/vs/release_test.vs` holds the same cases in memory
(`records-mode-green`, `records-mode-red`).
