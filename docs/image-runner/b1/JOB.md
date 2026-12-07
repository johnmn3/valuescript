# SUPERSEDED — the patch is applied (`src/vs/toolchain/release.vs`, `toolchain/release.vs`, `test/vs/release_test.vs`)

This JOB banked `release-boot-manifest.patch` because tier 1's Python `check-release-pin` refused any commit that
edited the release tool's source without recompiling it. John, 2026-12-07: that refusal was a bug, an artifact of the
pin's first version. The pin's check now lives in ValueScript, `toolchain/release-pin.vs` (`keys`, `check [--strict]`,
`pin`), run at the landing by `scripts/gate-battery` gate 21 through `bin/vs run`; tier 1 compiles nothing and no
longer reads the pin. The patch file is kept as the record of what was banked.

Owed at the landing (NOT VERIFIED where this was written: no VS runner): `bin/vs test test/vs/release_test.vs`;
`bin/vs run toolchain/release-pin.vs keys` must print the pin's keys on 8062c6b678's sources (source c3c121d2…,
direct 290528d4…); then compile the release tool, `bin/vs run toolchain/release-pin.vs pin <release.wasm> <store>`,
`bin/vs release push`, and gate 21 green.

Named gap (not fixed here): vs.core's records carry no `arity=` (0 of 2,826), so a vs.core definition changed by a
delta boots loaded but UNNAMED; the arity comes from the session's `A` rows into `records write`
(`src/vs/toolchain/records.vs` ~1956) — the session's producer.
