# SUPERSEDED — the patch is applied (`src/vs/toolchain/release.vs`, `toolchain/release.vs`, `test/vs/release_test.vs`)

This JOB banked `release-boot-manifest.patch` because tier 1's Python `check-release-pin` refused any commit that
edited the release tool's source without recompiling it. John, 2026-12-07: that refusal was a bug, an artifact of the
pin's first version. The pin's check now lives in ValueScript, `toolchain/release-pin.vs` (`keys`, `check [--strict]`,
`pin`), run at the landing by `scripts/gate-battery` gate 21 through `bin/vs run`; tier 1 compiles nothing and no
longer reads the pin. The patch file is kept as the record of what was banked.

VERIFIED 2026-12-07 ~6:17 PM ET on the pinned linux-x86_64 engine (receipt:
docs/receipts/2026-12-07-b-loader/release-pin-and-boot-manifest.txt): `release-pin.vs keys` prints the pin's keys on
8062c6b678's sources; `check`/`check --strict` OK on main, NOTE/FAILED (exit 1) on this branch; `release_test` passes
(44 assertions; a broken boot-manifest expectation fails it). Owed at the landing: compile the release tool,
`bin/vs run toolchain/release-pin.vs pin <release.wasm> <store>`, `bin/vs release push`, gate 21 green.

Named gap (not fixed here): vs.core's records carry no `arity=` (0 of 2,826), so a vs.core definition changed by a
delta boots loaded but UNNAMED; the arity comes from the session's `A` rows into `records write`
(`src/vs/toolchain/records.vs` ~1956) — the session's producer.
