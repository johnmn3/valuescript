# jolt-conformance-overlay — VS-specific splits over the vendored Jolt assets

`vendor/jolt-conformance/` is a byte-faithful, SHA-pinned copy of upstream
(jolt-lang/jolt). NEVER edit it in place. When ValueScript needs a
dialect-specific expectation — a case VS intentionally answers differently,
a namespace the suite can't run, a corpus row that needs a VS-specific
reading — the split lives HERE, mirroring the upstream path it overrides.

## Layout

Mirror the relative path of the vendored file you are splitting, e.g.:

- `corpus.edn.d/exclusions.edn` — corpus case labels VS excludes or re-expects,
  one map per row: `{:label "..." :status :excluded|:re-expect :expected ... :reason "..."}`
- `clojure-test-suite.d/<namespace>.edn` — per-namespace splits for the
  cross-dialect suite: `{:namespace foo.bar :exclude [...] :reason "..."}`
- `known-divergences.d/vs.edn` — VS's own classified divergences, same shape as
  upstream's `test-conformance/known-divergences.edn`, for the cases where VS
  deliberately differs from JVM Clojure (each needs an operator ruling to become
  permanent — agents may not mint intentional divergences).

A future harness (UP2's job) reads the vendored asset, then applies the overlay
entries on top. The overlay never shadows a vendored file wholesale.

## Re-pinning upstream

1. Re-fetch jolt-lang/jolt at the new SHA (see UPSTREAM for the recipe).
2. Replace `vendor/jolt-conformance/` wholesale; update UPSTREAM (SHAs, dates,
   inventory counts).
3. Re-diff old pin vs new pin; walk every overlay entry and confirm it still
   applies — drop or update the ones upstream fixed or obsoleted.
4. Commit the vendor replacement and the overlay updates together.
