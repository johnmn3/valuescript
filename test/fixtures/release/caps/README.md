# test/fixtures/release/caps — the release cap gate's fixtures (docs/release-model-PLAN.md §11)

`bundle.edn` is the caps set the tests check against: `fixture/pure` may reach nothing, `fixture/env` the
environment, `vs/core` nothing. `delta-unauth-cap/` is a NEGATIVE fixture (EXPECT-RED): a delta for `fixture/pure`
whose new `fixture.pure/f` names `System/getenv`. `test/vs/release_test.vs` holds that it is refused at delta cut
and — written past the cut, with a forged ok verdict — refused again at hydrate (`verify-release`).
