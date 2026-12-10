# Milestone 2026-12-09 — handoff to the release agent

Three branches named `claude/milestone-1209`, one per repository, each 0 commits behind its `main` at the time of writing
(4:55 PM ET). Each is the session branch `claude/amazing-dijkstra-uj6ahi` plus the verified units below. Main moves only
by the release procedure (CLAUDE.md "Main moves only with its packs and a current front seed"): nothing here was pushed to
any main.

## valuescript — `claude/milestone-1209`

| commit | what | verified |
|---|---|---|
| session commits up to `8ec753d8668` | the session's pushed work (77 commits over main `a03a7af9dd8`) | as pushed |
| `a931b39386b` | eve.crypto records re-minted for `8ec753d8668`'s vendored xxh3-128 change (that commit left `RECORDS-EVESTREAM-STALE eve.crypto/xxh3-128`, so no program reaching eve linked from records) | `vs build eve-mint`: RECORDS-CHECK definitions 19195 · stale 0 · doubled 0 |
| `8aaa1a812e6`, `db3ea6a656a` (merge `f9142c99dd5`) | U1: HTTP bodies cross the `vs.host` bridge as raw bytes (`:as :bytes`, a binary `:body`); `:b64` unchanged | `test/hosts/{node,wasmtime}/fetch_test.py` checks=6 pass=6 each; the bridge test VS-TEST files=1 pass=1 fail=0; browser and native engine by probe; Cloudflare not run (no workerd on the box) |

What the release needs to build (the U1 commits change engine and front sources):

- **engine packs** for every pinned host: `src/engine/aot/vs-bridge.h` and `src/engine/aot/vs-bridge-net.h` changed (the
  launcher reports the local engine and the pinned engine stale on this tree).
- **front seed**: `src/vs/host.vs` is a `src/vs/main/front.sources` row.
- then `toolchain/engine-prebuilt/check-pin.sh <commit>` and the pre-push hook, as always.

## eve — `claude/milestone-1209` (tip `05958196`)

The session's pushed work (`2e14cf30`) plus the eve.bin migration: eve.net's blobs, blocks, codec images, crypto inputs
and outputs are `eve.bin` binaries, not vectors of ints (the unfuck plan, U2). Also: the presigned-URL cache and next-round
presign, a by-index JSON reader, `eve.digest` actually computing digests (its vector input was refused and the error
swallowed), and the six network tests that failed at `2e14cf30` passing.

- ClojureScript `all`: Ran 510 tests containing 35446 assertions. 0 failures, 0 errors.
- JVM network-atoms and aegis: 0 failures, 0 errors.
- JVM core: 11 failures, every one failing identically at `2e14cf30` (pre-existing; table in the session's
  u2-merge report): atom-repro-scanner ×2, dataset-batch, flat io ×3 (flag bit 1 means "digest trailer" to the checker
  and "recipe slot" to the writer — needs a format decision), bb-adapter vec ×2, requirements-covered, host-flat-suite
  (`:squint`, `:lpy-wasi` undispositioned), image-read-speed (a timing bar that fails under load at both commits).
- Not run: ValueScript (the VS side is a later milestone: vendoring this eve into valuescript), scittle, lpy, jank, and the
  nine adapters with no runtime on the box.

valuescript's `vendor/eve` still pins the pre-migration eve; this milestone does not change it.

## atom.broker — `claude/milestone-1209` (tip `076487b0641`)

| commit | what | verified |
|---|---|---|
| session commits up to `76fa2692c22` | the session's pushed work | as pushed |
| `f04b8bad210` | `test/tiered-atom/mirror-gets.pw.mjs`: every phase reports wall time; the click fails above `CLICK_MS` (default 3319 ms, mirror9's measured click) | `node --check`; the gate itself not run |
| `076487b0641` | mirror-v2 Worker: `/mirror/credentials` no longer relayed (the page never calls it; re-derived: it exposed no keys), asset cache policy pinned in `_headers` | Worker built (115 s), `wrangler deploy --dry-run` passes; not deployed |

## Not in this milestone (in flight)

- U5 sibling fetch per parent (`unfuck/u5-siblings`, valuescript): test running.
- U4 dead byte-layer deletions (`unfuck/u4-delete`, valuescript): five commits, tests not finished.
- U7 mirror page features (`unfuck/u7-parity`, atom.broker): never compiled (blocked by the stale eve records this
  milestone fixes).
- Vendoring the eve.bin eve into valuescript, the page build, the click measurement and the mirror-v2 redeploy.
