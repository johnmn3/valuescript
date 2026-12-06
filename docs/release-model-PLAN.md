# Release model PLAN: a frozen records base + delta chains replaces the source-key engine pins

*Status: PLAN (phase 1), written 2026-12-06 14:00–14:25 ET by eve-release on `claude/amazing-dijkstra-uj6ahi`
(worktree `/workspace/image-runner-spike/vs-rel`, cut at `d43c2b0ecd`). Nothing below is built yet. Phase 2 (the
non-protected parts, with tests) starts only on John's go; the protected parts (§8) wait for his separate go.*

John, 2026-12-06 2:00 PM ET: "You'll be replacing the current pinning/upgrade system with this system. Once you've done
that, I can test on my mac here. Remember, very minor updates are delta jars. Larger minor updates are refreezes. The
build system should hydrate both and agents pulling deps and moving up to new dot releases should be able to
transparently move up to new jars easily."

## 1. The current system, re-derived from source (VERIFIED by reading the files at `d43c2b0ecd`, 14:02 ET)

There is no single "version". Six independent mechanisms pin six things:

| # | What is pinned | Where (file:line) | How a checkout moves forward |
|---|---|---|---|
| P1 | **The per-host native engine pack** (vs, vs-aot, vs-load, AOT objects of front + kernel + core/lib, packed tool caches): one tarball per host on `r8-artifacts/engine-native` (darwin-aarch64 on the `SeniorCareMarket/valuescript` mirror) | `toolchain/engine-prebuilt/pin.h:9–29` (darwin-aarch64 block: PIN_REPO, PIN_COMMIT `3b0ad25c58b`, ZST/GZ sha256, raw tar sha256 `c8ffb77b…`, `ENGINE_PREBUILT_SOURCE_KEY c5c062b58504468f`), `:79` (linux-x86_64, same key) | first run: `bin/vs:92–124` `vs_fetch` → `toolchain/engine-prebuilt/fetch.sh` (digest-verified, unpacks into `src/engine/aot/out` + `prebuilt/`, stamps `out/pin.unpacked`). A moved pin: `bin/vs:108–118` only *warns* ("UPGRADES ARE EXPLICIT", John 2026-12-04); `bin/vs upgrade` (`bin/vs:126–135`) refetches |
| P2 | **The source key** that ties P1 to a tree: sha256-16 of `git ls-tree -r` minus docs/, bench/, specs/, spike/, src/engine/, toolchain/engine-prebuilt/, top-level *.md | `toolchain/engine-prebuilt/check-pin.sh:9–26` (`src_key`), pre-push hook for main `:4`, `:32–35` | any tracked change outside those dirs needs a **new pack for every pinned host** (darwin-aarch64: macos-15 CI run, 1 h 24 m 44 s, `pin.h:11–17`) before main may move |
| P3 | **Engine staleness**: the engine records its own C sources; a pull that changes one makes `out/vs` exit 78 | `src/engine/aot/vs.c:1949–1966` (`engine_stale`, `return 78`); `bin/vs:142–159` (78 → refetch the pin, never compile; 69 when no pin fits) | refetch P1 |
| P4 | **The shipped pair + dev image**: nine landed files in `src/vs/kernel/wasm/` (valuescript.wasm/.manifest.json/.names/.symtab, valuescript-core.*, kernel*.wasm, valuescript-dev.*), linked from `records/` | `docs/procedure.md:108–120` (§3 the landing: `vs build --land` … "the nine landed files installed into `src/vs/kernel/wasm/`"); `CLAUDE.md:82–84` (the pair and seeds are the only tracked build outputs) | a landing commit (link ~1,500 s + land ~435 s, `toolchain/prices.tsv`); git pull |
| P5 | **Committed seeds**: the front and the -e entry tool, adopted while their `.sources` manifest holds | `src/vs/main/front.wasm` + `front.sources` + `front.names`; `toolchain/eval-entry.wasm` + `.sources`; `toolchain/cc-wasm.wasm`; adoption `src/engine/aot/vs.c:364` (`seed_adopt`), `:2086–2097` | a pull bringing a current seed; else the cached front rebuilds itself (minutes; 2359 s on John's Mac, `vs.c:2086–2093`) |
| P6 | **Toolchain + deps**: tool versions (wasmtime =45.0.1, wabt =1.0.39, node ≥22, javac ≥21, clj-kondo, cljfmt, bb); clang.wasm/lld.wasm per CPU (x86_64 `7050f451…`, aarch64 `3d268142…`) on `r8-artifacts/llvm-wasm`; Bazel lock; cohost vendor tool; Maven pins | `toolchain/pins.tsv:16–23` + `scripts/check-pins:28–107` (tier 1); `toolchain/cc-wasm/pin.h` + `PIN.md:40–54`, fetched by `bin/vs:37–76`; `bazel.lock.edn:1–3` + `toolchain/build-lock.vs` / `check-build-lock.vs`; `deps.edn` `:cohost/vendor-tool` + `scripts/vendor.py`; `bazel/rules_vs/vs/deps.bzl:1–13` (http_jar per sha) | a pin commit (pins.tsv: "one commit: this row, every literal check-pins names, and the measurement", `pins.tsv:3`) |

Native object caches already have the right shape: `vs-aot`'s key law is
`key = sha256("toolchain:<id>\nmodule:<sha256 of the module>\n")`, the toolchain id hashing every C input
(`src/engine/aot/vs-aot.c:19–26`), with a content store tried before emit/compile (`docs/release/FRONT-STORE.md` §1–2).

**Why it is slow and brittle (VERIFIED 14:03 ET):** `check-pin.sh HEAD` on this branch prints
`darwin-aarch64 is pinned to a pack of other sources (pack c5c062b58504468f, HEAD 9f76eee3473377d1)` and the same for
linux-x86_64. P2 keys a whole engine pack to the whole tree, so any `scripts/` or `.vs` edit orphans every host's pack
until CI rebuilds it; a records change also needs a full P4 landing. There is no notion of "version a.b.c.d", nothing
small to ship, and an agent's only forward move is `git pull` + `bin/vs upgrade`.

## 2. The replacement: one release manifest, a frozen base and an ordered delta chain

**Versions.** Four parts `a.b.c.d`:
- `a.b.c` is a **refreeze**: a full records-image jar (the spike's ZIP64 STORE jar, `docs/image-runner/image_jar.vs`
  `pack-tree` / `refreeze`, 85,466,845 B for the full set, REPORT §9). `a.b.c` ≡ `a.b.c.0`.
- `a.b.c.d` (d ≥ 1) is **delta d** over base `a.b.c`: a small classic STORE jar of only the changed records,
  `caps.edn :image {:delta true :base <base sha> :parent <previous jar sha> :touches {record basis}}`
  (`image_jar.vs` `delta-chain`; 974 B for 1 record, 4,069 B for 4, written in 3–7 ms, REPORT §9, VERIFIED there).
- The engine (C launcher) gets its own pin, decoupled from records: `engine <host> <sha>` rows, moved only when
  `src/engine/` sources change (P3 stays the trigger), not on every tree edit (P2 goes away).

**The manifest** — `release/RELEASE.edn`, the one tracked pin file (append-only rows; canonical text, written by the
tool, never by hand, like `bazel.lock.edn`):

```clojure
{:version  "0.9.4.3"                          ; = base version + (count chain)
 :base     {:version "0.9.4" :sha256 "<64 hex>" :bytes 85466845 :at "r8-artifacts/records-image@<commit>:base-0.9.4.jar"}
 :chain    [{:d 1 :sha256 "<hex>" :parent "<base sha>"  :touches {"vs.core/foo" "base"} :at "…:d/0.9.4.1.jar"}
            {:d 2 :sha256 "<hex>" :parent "<d1 sha>"    :touches {"vs.core/bar" "base"} :at "…"}
            {:d 3 :sha256 "<hex>" :parent "<d2 sha>"    :touches {"vs.core/foo" "<d1 sha16>"} :at "…"}]
 :engine   {"linux-x86_64"   {:sha256 "<hex>" :engine-key "<sha16 of src/engine>" :at "…"}
            "darwin-aarch64" {:sha256 "<hex>" :engine-key "<sha16>" :at "SeniorCareMarket/valuescript r8-artifacts/engine-native@…"}}
 :toolchain {:cc-wasm {"x86_64" "7050f451…" "aarch64" "3d268142…"} :pins-tsv "<sha256 of toolchain/pins.tsv>"}
 :native   {"darwin-aarch64" {"<toolchain id>" {:base "<sha of native-pack for the base>"}}}}
```

Artifacts live on a new artifacts branch `r8-artifacts/records-image` (CLAUDE.md:82: build outputs go to artifacts
branches): `base-<a.b.c>.jar.zst`, `d/<a.b.c.d>.jar`, `native/<host>/<toolchain-id>/<base-sha16>.tar.zst`. A release
index `releases.edn` there maps every version to its manifest sha (append-only), so an agent can name any version.

## 3. Hydrate: a content-addressed cache, sha-verified, plus per-host native caches

`vs hydrate [<version>]` (a `.vs` tool, `toolchain/release.vs`, run by the front; `bin/vs` gets only the call):
1. **Fetch** each jar the manifest names into `${XDG_CACHE_HOME:-~/.cache}/vs/cas/sha256/<sha>` (same fetch order as
   `bin/vs:51–53` g(): `$VS_RELEASE_URL` mirror → `GH_TOKEN` API → `gh api` → raw URL), verify sha256 before rename; a
   blob already present is not refetched. A mismatch is a hard stop naming both shas.
2. **Lay out** the base once per base sha: `vs/layout/<base sha16>/` via `extract-tree` (6.6–6.7 s for the full set,
   REPORT §9, VERIFIED there), written to `…tmp` then renamed (atomic; `mkdir` lock as `bin/vs` already uses).
3. **Overlay the chain**: `chain-check` (refuses a broken parent link or a collision, §5), then `overlay-chain` into
   `vs/layout/<base sha16>+<head sha16>/` (hardlink copy of the base layout + 1–2 ms per delta). The `current` symlink
   is switched atomically; old layouts are kept (nothing is deleted without John's yes; a `vs hydrate --gc` verb is
   listed for later and does nothing until then).
4. **Native cache** per host: `vs/native/<host>/<toolchain id>/<record module sha256>/module.{o,so}` — the existing
   vs-aot key law (`vs-aot.c:26`), so the front-store and the record store are one store. Filled in order: a fetched
   native pack for the base (built once by CI or by the cloud fill, §6); then a local compile of only the misses (the
   delta's records) with the pinned clang.wasm for the host CPU (83 ms/record arm64 Mach-O on the box, REPORT §2l-aa64).
5. **Boot** points the record loaders at the `current` layout's `META-INF/vs/image.manifest` (base rows + appended delta
   rows, later rows win per name).

## 4. Upgrade: forward through deltas, or a jump to a new refreeze

`vs upgrade [<version>|--latest]` (extends today's `bin/vs upgrade`, `bin/vs:126–135`):
- **Same base, newer d:** fetch only the missing deltas (KBs), chain-check, overlay, switch `current`. Expected cost
  ~0.1–0.3 s plus a native compile of the touched records (REPORT §9 quiet-box: overlay 120–317 ms wall, compile only
  the changed records 0.8–1.8 s for 1–4 defs). No engine change, no pair landing.
- **New a.b.c (refreeze):** fetch the new base (one ~17–25 MB compressed blob, by analogy to the llvm .zst sizes; NOT
  VERIFIED for the records jar), its native pack for the host if published, lay out, switch. The old layout stays so a
  rollback is a pointer move.
- **Engine moved** (`:engine <host> :sha256` differs from the installed stamp): refetch the engine pack as today.
- **Transparent:** `bin/vs` compares `release/RELEASE.edn`'s mtime with the hydrated stamp (no fork, the same trick as
  `pin.unpacked`, `bin/vs:108`). On a moved manifest after a `git pull`, it hydrates deltas and refreezes before running
  the command (said once on stderr). **Decision for John (§9 Q1):** this reverses "UPGRADES ARE EXPLICIT" (John
  2026-12-04, `bin/vs:109–110`) for records; the plan keeps the engine pack explicit unless he says otherwise.
- **Agents pulling deps:** a dependent project names a VS release, `{:vs/release "0.9.4"}` (a line: any 0.9.4.d,
  newest wins) or `"0.9.4.3"` (exact). `vs hydrate` resolves it through `releases.edn`; moving to a new dot release is
  editing that one string (or `vs upgrade --latest`). No git sha of VS is needed by a consumer.

## 5. Parallel deltas: collision refusal, and a refreeze checked byte-identical

- **Writing a delta:** `vs release delta <files…>` harvests the changed records (session, §1 step 5 of procedure.md),
  writes `d/<a.b.c.(d+1)>.jar` with `:parent` = current head and each record's basis (`"base"` or the sha16 of the delta
  that last touched it), appends a row to `:chain`.
- **Two agents in parallel:** both append `:d 4`. The second to push loses the git race (fetch + merge), the tool re-cuts
  its delta on the new head: if none of its records were touched by the winner, only `:parent` and `:d` change (re-cut,
  no recompile); if one was, `chain-check` refuses with `COLLISION at delta i: record X is edited from "base" but the
  stack's version is <sha16> (another delta touched it first: rebase onto it)` — already implemented and refusing in
  `image_jar.vs:344–362` (phase 2 adds the test). A rebase is a re-edit from the winner's version.
- **Refreeze:** `vs release refreeze` folds base + chain into a new full jar (`image_jar.vs:385–416`) and **checks it
  byte-identical** two ways before the manifest moves: (1) its extracted tree is `diff -r`-equal to
  `overlay-chain` of the same base + chain; (2) a second refreeze run gives the same sha256 (the STORE writer is
  deterministic). The new version is `a.b.(c+1)` (or `a.(b+1).0` when John says so), `:chain []`, `:refrozen {:from
  <old base> :deltas [...]}` recorded in caps.edn. Coordination: a refreeze takes the chain head it folds; deltas pushed
  after it are refused against the old base and re-cut onto the new one (same re-cut as above).

## 6. How the Mac gets its build

1. **Engine:** the darwin-aarch64 engine pack, pinned by `:engine "darwin-aarch64"`, built by the SeniorCareMarket
   macos-15 CI as today (`pin.h:11–17`) — but only when `src/engine/` changes, not every tree edit. Note: the record
   loader fix (§7, vs-boot.c / vs-embed.c) *is* an engine change, so **one** new darwin pack is needed after it lands.
2. **Records:** the base jar and deltas are host-agnostic `fn.wasm` — the same blobs as Linux.
3. **Native records:** a `native/darwin-aarch64/<toolchain id>/<base sha16>.tar.zst` pack, produced either by the macos CI
   alongside the engine or cross-compiled on the box with the aarch64 clang.wasm (`3d268142…`, VERIFIED sha 13:5x ET;
   compiled 60/60 records to Mach-O arm64 at 83 ms/record — but against 3 stub headers with no SDK, so loadable output
   needs the real SDK sysroot: **link/load on macOS NOT VERIFIED**). Deltas are compiled on the Mac itself with the
   same clang.wasm (already fetched by `bin/vs` for the Mac's CPU, `bin/vs:44–50`), using `xcrun --show-sdk-path`
   as `bin/vs:61` does.
4. John's test: `git pull && bin/vs --version` (hydrates the base, prints the release version), then
   `bin/vs -e '(...)'`, then pull a commit that only appends a delta and see `vs: release 0.9.4.1 → 0.9.4.2
   (1 delta, 974 B)` with the new body answering.

## 7. Files that change

**Not protected (phase 2):**
- new `release/RELEASE.edn`, `toolchain/release.vs` (the verbs `hydrate`, `upgrade`, `delta`, `refreeze`, `check`),
  promoted from `docs/image-runner/image_jar.vs` into `toolchain/image-jar.vs` (+ `vs.toolchain.image-jar` lib under
  `src/vs/toolchain/`), tests under `test/vs/release_*_test.vs` (chain-check OK/broken/collision, refreeze
  byte-identity, hydrate sha mismatch refused, upgrade same-base and new-base on a local file:// mirror).
- `bin/vs`: the `upgrade` case and the moved-manifest check (wrapper only, bash).
- `toolchain/engine-prebuilt/check-pin.sh` + `pin.h`: the source key narrows to `src/engine/` (engine-key), the
  per-host rows move into `RELEASE.edn :engine`; `fetch.sh` reads the new row. `gate-fresh-clone.sh` gains the
  hydrate step.
- `scripts/check-tier1`: add `toolchain/release.vs check` (manifest canonical, chain links, shas well-formed; no fetch).
- `scripts/check-tree-hygiene`: allow `release/RELEASE.edn`; jars stay on the artifacts branch.
- docs: `docs/release/DISTRIBUTION.md`, `docs/release/vs-first-run-native.md`, a new `docs/release/RELEASE-MODEL.md`.

**Engine sources (not protected, but each edit stales every host's engine — needs one new pack per host, darwin by CI):**
- `src/engine/aot/vs-boot.c`, `src/term/hosts/c/vs-embed.c`: read the image manifest's name and arity columns and
  publish a delta's function record through its Var (blocker 4's fix, proven in scratch `12dcbce12d`,
  `docs/image-runner/b4/vs-embed-b4.patch`). Without it a delta's new bodies are not called, so the release model
  depends on it. `src/term/hosts/node/vs-load-node.mjs` (host wrapper) gets the same (from `docs/image-runner/node_records.mjs`).

## 8. PROTECTED files this plan would touch (need John's go; not changed in phase 2)

| File | Why it is protected | What would change |
|---|---|---|
| `src/vs/kernel/wasm/boot.vs` | in the shipped-pair directory (kernel port; `CLAUDE.md:83–84`, procedure §1 step 3 "a kernel port") — editing it needs a `--kernel` landing that re-lands the pair | `ses_wrec` (boot.vs:15877) emits `l.<bytes>` content imports for constant leaves instead of the producer's absolute heap addresses (blocker 4 part 3). Without it, *session-produced* deltas carry dead addresses; core-minted deltas work. |
| `src/vs/kernel/wasm/*` (the nine landed files) | the shipped pair | re-landed once with the boot.vs change; afterwards the pair is **derived from the base jar** (a refreeze is the landing's output), not a separately pinned thing |
| `src/vs/main/front.wasm`, `front.sources`, `front.names` | committed seed | the front gains `hydrate`/`upgrade`/`release` verbs → a new seed must be minted and committed |
| `toolchain/eval-entry.wasm`, `.sources` | committed seed | only if the -e entry learns the release layout (likely needed so `vs -e` runs on the hydrated records) |
| `records/**` | committed seed records (the pair's lineage) | phase 2 leaves them; the target is that `records/` becomes the base jar's content, so the tree stops carrying 100k record files — a later step, John's call |
| `docs/procedure.md` | spike rule | §1 step 5 (harvest) gains "then `vs release delta`"; §3 (the landing) becomes "a refreeze"; the price table gets `delta` / `refreeze` rows. Proposed text goes in RELEASE-MODEL.md until then. |

## 9. Decisions for John

1. **Transparent upgrade on pull** for records (reverses "UPGRADES ARE EXPLICIT", 2026-12-04)? Plan: yes for records
   (deltas and refreezes), engine stays explicit.
2. **Where refreeze bumps:** `a.b.(c+1)` by default? (John's words: "larger minor updates are refreezes".)
3. **The protected set in §8:** go for boot.vs + one pair re-land + new front seed, as one landing, after phase 2's
   tests are green.
4. **Starting version:** `0.9.4` for the first base? (`package.json` says 0.0.1; nothing else carries a version.)
5. Artifacts branch `r8-artifacts/records-image` on johnmn3/valuescript (and the SeniorCareMarket mirror for darwin CI).

## 10. Phase 2 order (on go), each step with its test, pushed separately

1. Promote image-jar to `toolchain/image-jar.vs`; tests: chain OK, broken parent, collision, rebase allowed, refreeze
   byte-identical (diff -r + double-run sha).
2. `release/RELEASE.edn` + `toolchain/release.vs check` in tier 1.
3. `hydrate` against a local mirror (file://, then the artifacts branch): sha mismatch refused, idempotent, atomic switch.
4. `upgrade` same-base and new-base, rollback by pointer; `bin/vs` wrapper + moved-manifest check.
5. Engine-key narrowing in check-pin.sh / pin.h / fetch.sh.
6. Native cache fill (box linux-x86_64 VERIFIED; darwin cross-pack built, load NOT VERIFIED until John's Mac).
7. The loader fix in vs-boot.c / vs-embed.c / vs-load-node.mjs (engine change; then one darwin CI pack).
Heavy steps (base layout, native packs) run under `image-runner-spike/heavy.lock`, logs in `image-runner-spike/logs/`.
