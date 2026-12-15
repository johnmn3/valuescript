# The records release model

The records image ships as **one frozen base jar** (`a.b.c`) plus an ordered **chain of delta jars** (`a.b.c.d`).
`release/RELEASE.edn` pins them by sha256. The design and its evidence are in `docs/release-model-PLAN.md`
(§2 manifest, §3 hydrate, §4 upgrade, §5 parallel deltas and refreeze, §11 caps). The code lives in two places:
`src/vs/toolchain/release.vs` is the library and `toolchain/release.vs` is the CLI. `bin/vs` exposes the verbs.

John's decisions (2026-12-06, 2:00–2:51 PM ET):

- A very minor update is a **delta jar**. A larger minor update is a **refreeze**.
- A refreeze folds base + chain into the next base and bumps `a.b.c` to `a.b.(c+1)`.
- The first base is **0.9.4**. The current base is **0.9.5** (2026-12-06 11:50 PM ET: 0.9.4 + delta 0.9.4.1, ER-16's
  `vs.analyzer` harvest, refrozen; `503c5facaf94d0e8`, 85,837,078 B, caps checked 19,088). The swarm cuts its deltas on
  0.9.5: the first is 0.9.5.1.
- **No auto-upgrade.** A launch only *notices*, once per manifest. A tree with nothing installed (a fresh clone or a fresh cache,
  no `installed.edn`) is told that `vs hydrate` installs the pinned release; a tree with an older release installed is told
  that `vs upgrade` moves up. `bin/vs hydrate` installs, `bin/vs upgrade` (the engine pack, then `hydrate`) moves.
- The blob store sits behind fetch/put/has: today a file store mirrored to `r8-artifacts/records-image`
  (`toolchain/release-store`), later a workerd network-atom store.
- **Caps are enforced** at cut, at refreeze and at hydrate. A library's records may reach only the capabilities its
  `release/caps/<lib>.caps.edn` grants, and a delta may only redefine its own library's Vars (or carry an owner grant).

## The verbs

| verb | what it does |
|---|---|
| `bin/vs hydrate` | Pulls the store, fetches the pinned jars into the CAS (sha-verified), then re-verifies the chain, the caps bundle sha, every lib sha and the recomputed verdicts, and refuses a caps move that has no `:cap-changes` row. It lays out `~/.cache/vs/release/layout/<base16>-<head16>/` and moves `current` atomically. A refusal moves nothing. |
| `bin/vs upgrade` | The engine pack (as before), then `hydrate`. |
| `bin/vs release cut <library>` | Cuts the delta this tree implies: every `records/**` entry that differs from base + chain. Each row's basis is the delta that last touched that record. A tree behind the chain is refused, and so is a cap violation. |
| `bin/vs release refreeze` | Folds base + chain into base `a.b.(c+1)`, re-proves the whole image, and checks that the result is byte-reproducible and equal to base + chain. |
| `bin/vs release check` / `status` | Checks the manifest and caps bundle rules without fetching; `status` prints pinned vs installed. |
| `bin/vs release push` / `pull` | Mirrors the file store to and from `r8-artifacts/records-image` (fast-forward only). |
| `bin/vs release base <a.b.c>` | The first base only. It is refused when a `RELEASE.edn` exists. |
| `bin/vs release bootstrap-caps` | Writes the census of the current records as one caps file per namespace, grandfathered. |

Store: `$VS_RELEASE_STORE`, default `~/.cache/vs/release/store`. Set `VS_RELEASE_PULL=0` and the store is used as it is: `hydrate` and every `release` verb pull nothing, and a blob the command needs
that the store lacks (the pinned release tool's own blob included) is refused by name ("… is not in the store … VS_RELEASE_PULL=0 means
nothing is pulled"). `vs release pull` pulls on request.

## AGENTS quickstart: cut and push a delta

The base is 0.9.5; your first cut over it is 0.9.5.1 (the next, 0.9.5.2, and so on).

```sh
git fetch origin && git merge origin/main            # 1. start in sync on main: records/** and RELEASE.edn at the head
bin/vs hydrate                                       #    (fetches the pinned jars into your store)
$EDITOR src/vs/…                                     # 2. edit
bin/vs build …                                       # 3. rebuild your records (records/** in the tree changes)
bin/vs release cut <library>                         # 4. delta d+1: cap gate + chain check; RELEASE.edn gains a row
bin/vs release push                                  # 5. publish the jar (fast-forward to r8-artifacts/records-image)
scripts/check-tier1                                  # 6. TIER1: GREEN
git add release/RELEASE.edn <the records/** you changed> <your sources>
git commit && git push origin HEAD:main              # 7. landed = on main: a normal fast-forward push; verify with ls-remote
```

- **Collision.** Suppose two agents cut over the same head. Whoever pushes second gets a git conflict on
  `release/RELEASE.edn`. Do not hand-merge the manifest. Take theirs (`git checkout --theirs release/RELEASE.edn`
  after the merge), rebuild, and run `release cut` again. If your tree still carries a record their delta replaced,
  the cut is refused: "`… is the version before delta <sha16>` — the tree is behind". A delta whose row names a stale
  basis is refused at the chain check, both at cut and at hydrate. Nothing silently overwrites another agent's body.
- **Caps.** A cut that makes any record (yours, or any record whose callee closure reaches yours) reach a
  capability its library lacks is refused with the call path. Widening a library's caps is a reviewed edit to
  `release/caps/<lib>.caps.edn` plus a `:cap-changes` row; hydrate refuses a silent caps move.
- **Caps without records to cut.** A caps file added or edited when no records differ from the release (or before a
  cut can run) is recorded with `bin/vs release caps-change <tree>`: RELEASE.edn `:caps` is re-stamped and each moved
  library gets a `:cap-changes` row at the pinned version, its `:by` and `:why` read from the caps file (refused
  without them). A cut does the same on its first delta. `bin/vs release check --caps` then proves every record of the
  tree against the caps; a clean verdict is cached in `build/release-caps/<key>.edn`, the key sha256(the proof's
  sources, the records' content digest, the caps bundle sha), so an unchanged tree reads and digests its records and
  does not re-prove them.
- **Refreeze** is coordinated, one agent at a time, on a quiet chain: `bin/vs release refreeze`, push, commit
  `RELEASE.edn`. Everyone else merges and then runs `bin/vs hydrate`.
- **Upgrade** is always explicit. `bin/vs` prints a once-per-manifest notice when the pinned release is not installed
  (`bin/vs hydrate` installs it, the first step on a fresh clone) or is newer than the installed one (`bin/vs upgrade`).
