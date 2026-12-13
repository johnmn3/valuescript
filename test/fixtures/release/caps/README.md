# test/fixtures/release/caps — the release cap gate's fixtures (docs/release-model-PLAN.md §11)

`bundle.edn` is the caps set the tests check against: `fixture/pure` may reach nothing, `fixture/env` the
environment, `vs/core` nothing. `delta-unauth-cap/` is a NEGATIVE fixture (EXPECT-RED): a delta for `fixture/pure`
whose new `fixture.pure/f` names `System/getenv`. `test/vs/release_test.vs` holds that it is refused at delta cut
and — written past the cut, with a forged ok verdict — refused again at hydrate (`verify-release`).
## The negative fixtures (each one's EXPECT-RED holds the lines the refusal must say)

- `delta-unauth-cap/` — fixture/pure's `f` names `System/getenv`: refused at cut, and forged past the cut, at hydrate.
- `redef-widens/` — `fixture.pure/g` redefined to name `wasi/path-read`: refused, naming the caller path
  `fixture.pure/f -> fixture.pure/g -> wasi/path-read` (the refused record is the CALLER f, found by the reverse closure; G6).
- `foreign-redef/` — a fixture/pure delta redefining fixture/env's `h`: refused with no owner grant; accepted with
  `owner-grants` (G6).
- `caps-moved-silently/` — `bundle-moved.edn` is the caps set with fixture/pure's caps moved: refused at hydrate (the
  manifest names the other bundle sha) and at upgrade with no `:cap-changes` row; accepted with `cap-change-row.edn`.
- `dynamic-undeclared/` — a record naming `resolve` in the `:dynamic false` library fixture/pure: refused; the same
  record in `fixture/dyn` (`dynamic-lib.edn`, `:dynamic true`) is accepted (G5).

Each is wired into `test/vs/release_test.vs`; each goes red when its check in `src/vs/toolchain/release.vs` is removed
(`reverse-closure`, the owner-grant test in `delta-touches`, `cap-change-refusals`, the :dynamic test in `verdict`).
