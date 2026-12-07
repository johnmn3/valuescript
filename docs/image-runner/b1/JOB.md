# SUPERSEDED — applied in the commit that adds this note

This JOB banked `release-boot-manifest.patch` because tier 1's `check-release-pin` refused any commit that edited the
release tool's source without recompiling it. John, 2026-12-07: that limitation was a bug, an artifact of the pin's
first version. Fixed at its producer the same day (`scripts/check-release-pin`, now bash): a stale pin is a NOTE on
every commit and RED only at the landing (`scripts/gate-battery` gate 21, `--strict`), where the tool is compiled,
`toolchain/release-pin` run and `bin/vs release push` published. The patch is applied in the same commit: the
boot-manifest fix lives in `src/vs/toolchain/release.vs` (boot-rows, base-manifest, fold) and `toolchain/release.vs`
(base!), with `test/vs/release_test.vs` `boot-manifest`. The patch file is kept as the record of what was banked.

Still owed at the landing: `bin/vs test test/vs/release_test.vs` (NOT VERIFIED: no VS runner where it was written),
then the re-pin.

Named gap (not fixed here): vs.core's records carry no `arity=` (0 of 2,826), so a vs.core definition changed by a
delta boots loaded but UNNAMED; the arity comes from the session's `A` rows into `records write`
(`src/vs/toolchain/records.vs` ~1956) — the session's producer.
