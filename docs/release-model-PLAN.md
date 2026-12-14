# Release model PLAN: a frozen records base + delta chains replaces the source-key engine pins

*Status: PLAN; §12 (the runtime atom's record set: the release model's direction) added 2026-12-13 11:20 PM ET; §11 (caps) added 14:05–14:30 ET; §9 decisions answered by John 14:11 ET, phase 2 authorized. Phase 1 written 2026-12-06 14:00–14:25 ET by eve-release on `claude/amazing-dijkstra-uj6ahi`
(worktree `/workspace/image-runner-spike/vs-rel`, cut at `d43c2b0ecd`). Phase 2 (the
non-protected parts, with tests, §10) is authorized; the protected parts (§8) land as one kernel landing after phase 2 is green (§9 D3).*

John, 2026-12-06 2:00 PM ET: "You'll be replacing the current pinning/upgrade system with this system. Once you've done
that, I can test on my mac here. Remember, very minor updates are delta jars. Larger minor updates are refreezes. The
build system should hydrate both and agents pulling deps and moving up to new dot releases should be able to
transparently move up to new jars easily."

**DIRECTION, 2026-12-13 (§12): a release is records in the runtime atom's record set.** John, 2026-12-13 ~11:00 PM
ET: "We should be able to compile all of VS in VS's repl, as a library of itself, making it super fast to release. It's
just a few ms and the image is updated." · "In VSv1, we stored all records in the 'heap atom of the runtime' … That was
super fast. And super fast to start. And super fast to update. And the runtime was stateless." · ~11:15 PM ET: "migrate
the current plan - keep the current requirements, but move things towards fast releases, based on records in the
runtime atom's record set, that is always there on bootup." Every requirement below stands (§9's decisions, §11's caps,
explicit upgrades, the Mac built without a Mac). What changes is the unit of release: §12 replaces the whole-tree engine
pack (P1/P2), the seed re-mint per release (P5) and the landing per records change (P4) with records put by content into
the store and swapped into the runtime atom's record set, which every boot finds already there.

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
 :native   {"darwin-aarch64" {"<toolchain id>" {:base "<sha of native-pack for the base>"}}}
 :caps     {:set {"vs/core" "<sha256 of release/caps/vs/core.caps.edn>" …} :set-sha "<hex>"}   ; §11
 :cap-changes []}                                                                                ; §11, append-only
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
3. **Overlay the chain**: `chain-check` (refuses a broken parent link or a collision, §5), then the **record cap
   proof** (§11: reach ⊆ each library's caps, caps.edn shas = `:caps :set`, recorded verdicts recompute; any failure
   refuses the release), then `overlay-chain` into
   `vs/layout/<base sha16>+<head sha16>/` (hardlink copy of the base layout + 1–2 ms per delta). The `current` symlink
   is switched atomically; old layouts are kept (nothing is deleted without John's yes; a `vs hydrate --gc` verb is
   listed for later and does nothing until then).
4. **Native cache** per host: `vs/native/<host>/<toolchain id>/<record module sha256>/module.{o,so}` — the existing
   vs-aot key law (`vs-aot.c:26`), so the front-store and the record store are one store. Filled in order: a fetched
   native pack for the base (built once by CI or by the cloud fill, §6); then a local compile of only the misses (the
   delta's records) with the pinned clang.wasm for the host CPU (83 ms/record arm64 Mach-O on the box, REPORT §2l-aa64).
5. **Boot** points the record loaders at the `current` layout's `META-INF/vs/image.manifest`. Since 2026-12-07 the
   manifest is built, not appended (`src/vs/toolchain/release.vs` boot-rows / base-manifest / fold): a base lists
   core.vs's record modules; each delta drops the rows of the entries and records it rewrote or deleted and appends
   its records' rows `<entry> <fn|form> <name> [<arm> [<fname>]]`, the arm and publication name read from the
   record's own `arity=`/`rest=1`/`fname=` (docs/dynamic-link-abi.md §4.5), so each changed definition loads once,
   its new body, named. (The earlier fold appended `<entry> fn <name>` for every entry a delta wrote — records, deps
   and stamps included — and named nothing.)

## 4. Upgrade: forward through deltas, or a jump to a new refreeze

`vs upgrade [<version>|--latest]` (extends today's `bin/vs upgrade`, `bin/vs:126–135`):
- **Same base, newer d:** fetch only the missing deltas (KBs), chain-check, overlay, switch `current`. Expected cost
  ~0.1–0.3 s plus a native compile of the touched records (REPORT §9 quiet-box: overlay 120–317 ms wall, compile only
  the changed records 0.8–1.8 s for 1–4 defs). No engine change, no pair landing.
- **New a.b.c (refreeze):** fetch the new base (one ~17–25 MB compressed blob, by analogy to the llvm .zst sizes; NOT
  VERIFIED for the records jar), its native pack for the host if published, lay out, switch. The old layout stays so a
  rollback is a pointer move.
- **Caps:** every upgrade re-runs §11's proof before `current` moves and refuses a release whose records reach an
  unauthorized capability or whose caps.edn moved without a `:cap-changes` row.
- **Engine moved** (`:engine <host> :sha256` differs from the installed stamp): refetch the engine pack as today.
- **Explicit, noticed (John 2026-12-06 2:11 PM ET, §9 D1):** `bin/vs` compares `release/RELEASE.edn`'s mtime with the
  hydrated stamp (no fork, the same trick as `pin.unpacked`, `bin/vs:108`). On a moved manifest after a `git pull` it
  only **says** so once on stderr (`vs: release 0.9.4.3 is pinned; installed 0.9.4.1 — \`bin/vs upgrade\` moves up`)
  and runs what is installed. Nothing upgrades on its own, records or engine ("UPGRADES ARE EXPLICIT", 2026-12-04,
  `bin/vs:109–110`, stands). "Transparent" means one verb does the whole move: `vs upgrade` takes deltas, a refreeze
  and a moved engine alike.
- **Agents pulling deps:** a dependent project names a VS release, `{:vs/release "0.9.4"}` (a line: any 0.9.4.d,
  newest wins) or `"0.9.4.3"` (exact). `vs hydrate` resolves it through `releases.edn`; moving to a new dot release is
  editing that one string (or `vs upgrade --latest`). No git sha of VS is needed by a consumer.

## 5. Parallel deltas: collision refusal, and a refreeze checked byte-identical

- **Writing a delta:** `vs release delta <files…>` harvests the changed records (session, §1 step 5 of procedure.md),
  writes `d/<a.b.c.(d+1)>.jar` with `:parent` = current head and each record's basis (`"base"` or the sha16 of the delta
  that last touched it), appends a row to `:chain`.
- **Two agents in parallel:** both append `:d 4`. The second to push loses the git race (fetch + merge), the tool re-cuts
  its delta on the new head (the cap proof, §11, runs at every cut, over the post-delta image and the reverse-deps of
  every redefined Var): if none of its records were touched by the winner, only `:parent` and `:d` change (re-cut,
  no recompile); if one was, `chain-check` refuses with `COLLISION at delta i: record X is edited from "base" but the
  stack's version is <sha16> (another delta touched it first: rebase onto it)` — already implemented and refusing in
  `image_jar.vs:344–362` (phase 2 adds the test). A rebase is a re-edit from the winner's version.
- **Refreeze:** `vs release refreeze` folds base + chain into a new full jar (`image_jar.vs:385–416`) and **checks it
  byte-identical** two ways before the manifest moves: (1) its extracted tree is `diff -r`-equal to
  `overlay-chain` of the same base + chain; (2) a second refreeze run gives the same sha256 (the STORE writer is
  deterministic). The new version is `a.b.(c+1)` (or `a.(b+1).0` when John says so), `:chain []`, `:refrozen {:from
  <old base> :deltas [...]}` recorded in caps.edn, after the whole image passes §11's cap re-proof. Coordination: a refreeze takes the chain head it folds; deltas pushed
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
- `scripts/check-tier1`: add `toolchain/release.vs check --caps` (manifest canonical, chain links, shas well-formed,
  caps set and verdicts consistent; no fetch).
- caps (§11): new `release/caps/**.caps.edn`, `src/vs/toolchain/record_caps.vs`, `toolchain/check-caps-drift.vs`
  (records mode), `src/vs/toolchain/build_proof.vs` (`l` handled as the leaf module), negative fixtures under
  `test/fixtures/release/caps/`, `docs/maintenance.md` (the cap gate joins tier 1).
- `scripts/check-tree-hygiene`: allow `release/RELEASE.edn`; jars stay on the artifacts branch.
- docs: `docs/release/DISTRIBUTION.md`, `docs/release/vs-first-run-native.md`, a new `docs/release/RELEASE-MODEL.md`.

**Engine sources (not protected, but each edit stales every host's engine — needs one new pack per host, darwin by CI):**
- `src/engine/aot/vs-boot.c`, `src/term/hosts/c/vs-embed.c`: read the image manifest's name and arity columns and
  publish a delta's function record through its Var (blocker 4's fix, proven in scratch `12dcbce12d`,
  `docs/image-runner/b4/vs-embed-b4.patch`). Without it a delta's new bodies are not called, so the release model
  depends on it. `src/term/hosts/node/vs-load-node.mjs` (host wrapper) gets the same (from `docs/image-runner/node_records.mjs`).

## 8. PROTECTED files this plan would touch (GO 2026-12-06 2:11 PM ET as one landing after phase 2 is green; `docs/procedure.md` and `records/**` still NOT authorized)

| File | Why it is protected | What would change |
|---|---|---|
| `src/vs/kernel/wasm/boot.vs` | in the shipped-pair directory (kernel port; `CLAUDE.md:83–84`, procedure §1 step 3 "a kernel port") — editing it needs a `--kernel` landing that re-lands the pair | `ses_wrec` (boot.vs:15877) emits `l.<bytes>` content imports for constant leaves instead of the producer's absolute heap addresses (blocker 4 part 3). Without it, *session-produced* deltas carry dead addresses; core-minted deltas work. |
| `src/vs/kernel/wasm/*` (the nine landed files) | the shipped pair | re-landed once with the boot.vs change; afterwards the pair is **derived from the base jar** (a refreeze is the landing's output), not a separately pinned thing |
| `src/vs/main/front.wasm`, `front.sources`, `front.names` | committed seed | the front gains `hydrate`/`upgrade`/`release` verbs → a new seed must be minted and committed |
| `toolchain/eval-entry.wasm`, `.sources` | committed seed | only if the -e entry learns the release layout (likely needed so `vs -e` runs on the hydrated records) |
| `records/**` | committed seed records (the pair's lineage) | phase 2 leaves them; the target is that `records/` becomes the base jar's content, so the tree stops carrying 100k record files — a later step, John's call |
| `docs/procedure.md` | spike rule | §1 step 5 (harvest) gains "then `vs release delta`"; §3 (the landing) becomes "a refreeze"; the price table gets `delta` / `refreeze` rows. Proposed text goes in RELEASE-MODEL.md until then. |

## 9. Decisions — answered by John, 2026-12-06 2:11 PM ET

1. **No auto-upgrade.** `vs upgrade` stays explicit; `bin/vs` only notices and reports a newer release (§4).
2. **A refreeze bumps to `a.b.(c+1)`** (§5).
3. **GO on the protected set** — boot.vs `ses_wrec`, the nine shipped-pair files, the `front.wasm` and
   `eval-entry.wasm` seeds — as ONE kernel landing, only after phase 2's tests are green, landed through the normal
   `docs/procedure.md` §3 landing steps. `records/**` stays alone. `docs/procedure.md` itself is still NOT authorized:
   its proposed text stays in `docs/release/RELEASE-MODEL.md`.
4. **The first base is `0.9.4`.**
5. **`r8-artifacts/records-image` for now**, with the blob store behind a small **fetch/put interface**
   (`vs.toolchain.blob-store`: `(fetch store sha256 dest)` verifying the sha, `(put! store path) -> sha256`,
   `(has? store sha256)`; backends `git-branch` (r8-artifacts/records-image), `file` (a local mirror, for tests) and
   later a workerd network-atom store) so the branch can be replaced. SeniorCareMarket's darwin CI is available for
   darwin packs.

## 10. Phase 2 order (on go), each step with its test, pushed separately

1. Promote image-jar to `toolchain/image-jar.vs`; tests: chain OK, broken parent, collision, rebase allowed, refreeze
   byte-identical (diff -r + double-run sha).
2. `release/RELEASE.edn` (0.9.4) + `toolchain/release.vs check` in tier 1; the blob-store interface (file backend).
2b. **The caps gate (§11):** `record_caps.vs`, `release/caps/**`, the cut-time and hydrate-time refusals, the negative
   fixtures under `test/fixtures/release/caps/` (a delta calling an unauthorized cap refused at cut and at hydrate).
3. `hydrate` against a local mirror (file://, then the artifacts branch): sha mismatch refused, idempotent, atomic switch.
4. `upgrade` same-base and new-base, rollback by pointer; `bin/vs` wrapper + moved-manifest check.
5. Engine-key narrowing in check-pin.sh / pin.h / fetch.sh. **2026-12-09 (Agent C, John: "Finish that"):** the pack key leaves out `records/` and every record's `source` file (check-pin.sh `src_key`; key-touch.sh reads the same), so a records-only delta needs no packs: the session loads it over the pair, with its natives per host (`vs release native`), and the `-e` / REPL evaluators take it as source before their snap points (`vs hydrate` writes `delta.forms`; `vs.repl.session/install-deltas!`; vs.c keys both snapshots by it). The pair stays in the key: a landing still moves it. NOT TESTED at this entry.
6. Native cache fill (box linux-x86_64 VERIFIED; darwin cross-pack built, load NOT VERIFIED until John's Mac).
7. The loader fix in vs-boot.c / vs-embed.c / vs-load-node.mjs (engine change; then one darwin CI pack), with the
   load-time cap refusal (§11).
8. The protected kernel landing (§9 D3): boot.vs `ses_wrec`, the pair, the front and eval-entry seeds — after 1–7 are green.
Heavy steps (base layout, native packs) run under `image-runner-spike/heavy.lock`, logs in `image-runner-spike/logs/`.

**2026-12-13:** what remains of this order (steps 5–8) is carried by §12's steps R1–R8, in their order; §12.7 maps
each old step to the R step that carries it. Nothing in 1–4 is undone.

## 11. Capabilities: the cap system inside the release model

John, 2026-12-06 2:08 PM ET: "Ensure the cap system (caps.edn, etc) is fully integrated into the new build/release
process. We enforce hard constraints on libraries and ensure they make no calls to unauthorized capabilities."

### 11.1 The current cap system, re-derived (VERIFIED by reading source at `d64a07936a`, 14:05–14:20 ET)

| Piece | Where | What it checks |
|---|---|---|
| **Registry** (the vocabulary) | `src/vs/cap.vs:14` `capabilities` (35 WASI 0.2 / vsx names), `:315` `protocols`, `:462` `*roots*` | name → descriptor; "tools read this, never source text" |
| **Layer 2 import proof** | `src/vs/toolchain/build_proof.vs:36` `preview1-caps`, `:85` `frame-caps` (vs.host families), `:103` `teavm-caps`, `:124` `link-modules`, `:138` `classify-import`, `:186` `prove-module!` (unknown import = refusal) | a built **module's import section** → proven set |
| **Drift + budget** | `build_proof.vs` `drift` / `check-drift!` (proven ⊆ inferred), `check-budget!` (D2: a library over its `:caps` budget fails at packaging), `:259` `package-leg!` | per target per leg |
| **Layer 1 (inferred)** | Go: `toolchain/build-tags-go.vs` (Bazel `rules_vs/caps/actions.bzl:5`); java/py taggers `src/vs/toolchain/build_tags_{java,py}.vs`; jank: the DECLARED set (`actions.bzl:7`); **VS leg: a fixed runtime baseline** — `toolchain/vs-lib.vs:78–84` `vs-baseline` (12 names incl. filesystem, environment, random), "the Layer-1 set until a VS analyzer tagger is on integration" | source → inferred set |
| **Lockfile** | `bazel.lock.edn :caps`, written by `toolchain/build-lock.vs caps`, verified by `build_model.vs:558` `verify-lock` / `:407` `lock-caps-problems` (D2 program gate) | lock = proven, program ⊆ budget |
| **caps.edn** (shipped) | `META-INF/vs/caps.edn` from `build_jar.vs:104` `caps-manifest` `{:vs/manifest 1 :label :caps :namespaces :aggregate-world :analyzers}`, read back by `:228` `jar-caps`; also `vs-install.vs:130` | the jar's proven set; consumers take it as LEAF FACTS without re-analysis (`test/vs/jar_consumer_caps_test.vs:3–6`) |
| **Tree gates** | `toolchain/check-caps-drift.vs` (every .wasm has a proven set; drift per caps root), `toolchain/check-build-lock.vs` | project/example trees |
| **Runtime grant** | `src/vs/host/roots.vs:204` / `src/vs/host.vs:180` `check-world!` (IMPL-PLAN §8.2): required ⊆ granted, refused by name at startup | opt-in: the program calls it |

**Where it runs today (VERIFIED by grep):** in `vs-lib build`, `build-jar`, `vs-install`, the Bazel caps rules and the
project gates. `docs/maintenance.md:120–129` lists `check-caps-drift` / `check-build-lock` as **outside the tiers**
("run them when `vs build` for user projects or an example changes"). **No** cap check in `scripts/check-tier1`,
`toolchain/vs-build.vs` (harvest/mint), `byform-link`, `byform-land`, the records check, `scripts/vendor.py`,
`check-pin.sh`, `bazel/rules_vs/vs/deps.bzl`, `.github/workflows/*`, or any record loader (`vs-embed.c`, `vs-boot.c`:
no `grant|caps|capabilit` hit).

### 11.2 Gaps against records and deltas (each VERIFIED unless tagged)

- **G1 — the tree gates skip records.** `check-caps-drift.vs:59` and `check-build-lock.vs:49`:
  `skip-dirs #{"records" ".git" "node_modules"}`. The 21,041 record modules (10,860 `fn.wasm`) are never proven.
  **Closed on `ts/release-g1g3`:** both gates search `records/`; `check-caps-drift` proves it in RECORDS MODE
  (`--records <tree>`, and tree mode when a `records/` is there) with `vs.toolchain.release/records-findings`, and
  `scripts/check-tier1` runs `bin/vs release check --caps` (`release-check-caps`).
- **G2 — import proof is blind on records.** A census of every record module's import section (14:15 ET, a 40-line
  reader over `records/**.wasm`): the only import modules are `l` (235,985), `u` (226,624), `r` (194,835), `h`
  (148,893), `k` (43,113), `env` (21,041). **Zero** `wasi_snapshot_preview1`, `wasi:*` or `vs.host` imports. A record
  reaches a host capability only by **naming a host-bound Var** that the pair resolves at load: `leaf fn` rows /
  `l.<name>` imports such as `System/getenv` (67 records), `System/currentTimeMillis` (57), `wasi/path-read`,
  `wasi/path-write`, `wasi/open`, `wasi/path-create-directory`, `System/exit` … (141 record files carry one). The
  call itself is `h.c0–c2` (call through a Var) or `u.d0–d6` (invoke a fn value: `call_indirect` underneath). So
  Layer 2 proves `{}` for every record — anything is "within budget".
- **G3 — `l` is not in `link-modules`** (`build_proof.vs:124–129`), so `prove-module!` on a record would refuse it as
  UNKNOWN rather than say anything useful (read from code; NOT VERIFIED by running the tool on a record).
  **Closed on `ts/release-g1g3`** (VERIFIED 2026-12-13 on a record's `fn.wasm`: 83 unknown imports, all `l/*`, before):
  `"l"` is in `link-modules`, and `release.vs`'s `module-caps` sends every import through `classify-import` (the
  `leaf-modules` bypass is gone).
- **G4 — the VS leg has no per-library constraint.** Its inferred set is the runtime baseline (`vs-lib.vs:78–84`), so a
  "pure" VS library is allowed filesystem, environment and random by construction.
- **G5 — dynamic reach.** Records name `resolve` (13), `alter-var-root` (8), `eval` / `find-var` / `intern` /
  `ns-resolve` (4 each), `load-string` (3), `requiring-resolve` (1). Any of these can reach any Var, including a
  host-bound one, by a runtime string. Core's own `vs.host/check-world!` uses `ns-resolve` (`host.vs:195–198`).
- **G6 — a Var redef in a delta widens callers silently.** Callers go through the Var (procedure §1 step 1: "Every
  cross-form call goes through the callee's Var"), so a delta that redefines `lib-a/f` to call `System/getenv` gives
  every caller of `f` — in any library — the environment, and no caller is recompiled or re-checked. A delta may also
  redefine **another library's** Var (nothing ties a record to an owner).
- **G7 — the spike's image jars claim an empty, unproven set.** `docs/image-runner/image_jar.vs` `chain-delta!` and
  `refreeze!` write `(jar/caps-manifest "image:delta" "vs.image" {:vs #{}})` — `{:vs #{}}` written, never proven.
- **G8 — consumers trust caps.edn as leaf facts** (`jar_consumer_caps_test.vs:3`); nothing re-proves a dependency's
  jar, and a dependency's caps.edn can change in a pull with no explicit entry.
- **G9 — the runtime grant is opt-in** (`check-world!` runs only when a program calls it); the loader enforces nothing.

### 11.3 Integration design

**Per-library caps files.** `release/caps/<group>/<lib>.caps.edn`, one per library in the image (vs.core and the
toolchain namespaces, eve.*, every vendored lib), in the existing caps.edn shape plus ownership:
`{:vs/manifest 1 :library "eve/net" :namespaces #{"eve.net.ed25519" "eve.net.sha512" …} :caps #{…}
:dynamic false}`. A record's library is the owner of its `name` line's namespace (unowned namespace = refusal).
`:dynamic true` is the only way a library may name `resolve`/`eval`/`intern`/`alter-var-root`/`load-string`/…, and a
dynamic library is treated as reaching the union of all host caps it is granted (G5).

**Record cap proof (Layer 2R, new, .vs).** `vs.toolchain.record-caps` (new `src/vs/toolchain/record_caps.vs`):
1. **Direct caps** of a record = map each host-bound name it references — `leaf fn` rows of `record`, the `l.<name>`
   imports of every module, its `deps` — through a **host-Var table** (data, like `preview1-caps`):
   `System/getenv` → `wasi:cli/environment`, `System/currentTimeMillis`/`nanoTime` → clocks, `System/exit` →
   `wasi:cli/exit`, `wasi/path-*`/`open`/`fd-*`/`close` → `wasi:filesystem/*`, the `vs.host` frame families →
   `frame-caps`. The import section is proven too: anything outside `l u r h k env` goes through `classify-import`
   (so a record that *does* import `wasi_snapshot_preview1` is proven, not ignored); an unknown host-looking name
   (`System/*`, `wasi/*`, `js/*`, `vs.host*/*` not in the table) is a refusal, never a pass (G2, G3).
2. **Reach** = direct caps ∪ reach of every callee Var (its `deps`), over the **post-chain image** (base + every delta
   up to this one): the closure is computed on the image the boot will actually run, so a redef is seen.
3. **Verdict** per record: reach ⊆ its library's `:caps`; else REFUSED naming record, capability and the path
   (`a/f → b/g → System/getenv`).

**At delta cut** (`vs release delta`, §5): prove every record in the delta **and every record whose closure contains
a redefined Var** (reverse-deps of the touched names, G6) against the post-delta image. A delta may only touch records
of libraries it declares in `:touches`; touching another library's Var is refused unless the delta carries an
explicit `:cap-change`/`:owner-grant` entry (G6). The delta's `caps.edn` carries the **proven** reach per touched
record — no more `{:vs #{}}` (G7) — and `:cap-verdict {:ok true :checked <n records> :against {lib sha256}}`.

**At refreeze:** the whole image is re-proven (every record, closure over the refrozen image) against the caps set;
the refrozen jar's caps.edn records the per-library reach and the caps.edn sha set. Byte-identity (§5) and the cap
re-proof must both pass before `RELEASE.edn` moves.

**The manifest** (§2) gains, per release: `:caps {:set {<lib> <sha256 of its caps.edn>} :set-sha <sha256 of the
sorted set>}` and per delta `:cap-verdict {:ok true :checked n :reach-widened #{…}}`, plus an append-only
`:cap-changes [{:at "0.9.4.3" :library "eve/net" :from <sha> :to <sha> :added #{…} :removed #{…} :by "<who>" :why "…"}]`.
A caps.edn whose sha moved between releases **without** a matching `:cap-changes` row is a refusal.

**vs hydrate / vs upgrade re-verify** (§3, §4): after sha-verifying the jars and before switching `current`, run the
record cap proof over the new image (per delta: only the touched records and their reverse-deps; per refreeze: all —
NOT VERIFIED cost; estimated from §9's per-record timings to be seconds, to be measured in phase 2) against the caps
set the manifest names, and refuse when (a) any record's reach ⊄ its library's caps, (b) a caps.edn sha differs from
`:caps :set` or moved without a `:cap-changes` row, (c) the recomputed verdict differs from the recorded one. The
refusal names the release, record, capability and path; `current` does not move.

**Dependent projects** (§4 "agents pulling deps"): a dependency library pulled by `{:vs/release …}` or by a jar is
proven the same way on the consumer's side — its records against its own caps.edn **and** against the consumer's
budget for it (`bazel.vs.edn :caps` / `build_model.vs` D2 gate) — rather than trusting its caps.edn as leaf facts (G8).
The consumer's `bazel.lock.edn` records the dependency's proven reach; a dependency update that widens it diffs there
and needs the consumer's own `:cap-changes` row.

**Gates wired in** (G1, G9): `scripts/check-tier1` gains `release.vs check --caps` (manifest + caps set consistent,
recorded verdicts recompute; no fetch); `check-caps-drift` stops skipping records via a records mode that calls the
record proof; the loaders (vs-embed.c / vs-boot.c, the engine change already in §7) refuse to bind a host-bound leaf
name for a record whose library's caps (passed from the hydrated manifest) do not hold it — enforcement at load, not
only at check time. Optional, John's call: the pair's kernel binding by name (boot.vs) could enforce the same; not in
this plan.

**Tests (phase 2, step 2b), with negative fixtures** under `test/fixtures/release/caps/` (EXPECT-RED):
- `delta-unauth-cap/`: a library `fixture/pure` with `:caps #{}` and a delta whose record names `System/getenv` →
  refused at **cut** (`CAP REFUSED … fixture/pure … wasi:cli/environment … path fixture.pure/f → System/getenv`) and,
  with the cut check bypassed by writing the jar directly, refused at **hydrate** and **upgrade**; `current` unchanged.
- `redef-widens/`: base `fixture.pure/f` calls `fixture.pure/g`; a delta redefines `g` to call `wasi/path-read` →
  refused, naming the caller path (G6).
- `foreign-redef/`: a delta from library A redefining B's Var with no owner grant → refused.
- `caps-moved-silently/`: caps.edn sha changed, no `:cap-changes` row → refused at hydrate; with the row → accepted.
- `dynamic-undeclared/`: a record naming `resolve` in a `:dynamic false` library → refused.
- positive: the same deltas inside their caps → accepted, verdict recorded and recomputed equal.

**Protected files:** the caps design touches **none** beyond §8's list (caps files live in `release/caps/`, the proof
in `src/vs/toolchain/`, the gates in `scripts/` and `toolchain/`). `docs/maintenance.md` (tier list) is not protected.

## 12. The runtime atom's record set: a release is a swap (direction, 2026-12-13)

The ruling is quoted at the top of this file. This section keeps every requirement above and changes the unit of
release. Everything here is measured or cited; what is not yet measured says so.

### 12.1 What VSv1 did (read in atom.broker at `2f3a123c99a`, 2026-12-13)

- **The runtime store.** `broker.atom/vs-runtime` (atom.broker `atom-broker/build-deploy/docs/phase-4-compile-cache-atom.md`
  P4.1) held `modules: HAMT CID → {…}`, `releases: HAMT semver → {manifest_cid …}`, `channels: HAMT name → semver`.
  An insert was idempotent ("same bytes → same cid → no-op", P4.2); a release was a manifest row plus a channel pointer
  moved by an aegis CAS (P4.3); clients cached modules by CID (`docs/packaging-deploy-strategy.md` §III.4).
- **The process's runtime atom held the program.** `:ns` held every def and `:fn-source` the function code by CID; a
  worker hydrated from it once, at creation, and wrote nothing back (this repo's `docs/scaling-solutions-design.md`,
  citing `1b37d45e:src/vs/runtime.js`). The warm-start root keeps its name today: `runtime-atom` (`docs/semantics.md`,
  the knobs, beside `cachePath`).
- So: compiled code addressed by its content, a release as a few inserts and one pointer move, and a runtime with no
  state of its own beyond its atom.

### 12.2 What this tree already has of it

- **Records** — one per definition, each naming its module by sha256 (`records/**/record`, the `module … sha256:` line):
  VSv1's `modules`.
- **The manifest and the store** — `release/RELEASE.edn` (at `5a06529ae95`: base 0.9.5, head 0.9.5.65, 66 cap
  verdicts, one per jar) and the records-image store by sha (§9 D5): VSv1's `releases` and `channels`.
- **Native code by content** — the vs-aot key law (§1): toolchain id + module sha256.
- **The measured per-change release** (`docs/image-runner-REPORT.md` §9/§11, VERIFIED there): produce the changed
  records, write a delta, compile only those, boot warm — 2.0–3.3 s for 1 definition, 2.8–2.9 s for 4, against
  landing-records' 637 s.

### 12.3 What makes a release slow today (measured 2026-12-12/13)

- **The engine pack carries the language.** P1's tarball holds the engine and the front, kernel and core/lib native
  objects, keyed by nearly the whole tree (P2, `check-pin.sh` `src_key`). A commit that changed only the three seed
  files moved the key from `6e56ec37c5c08544` to `cfadd924e871e41d` (`addd5ec0220` → `553096dc791`). So any front or
  core edit forces both packs: linux-x86_64 4,436 s and darwin-aarch64 about 1 h 46 min on 2026-12-12, both with empty
  object caches. With a warm cache, the Mac's last module was 52 C files in 40.7 s.
- **The seed is pack content** (P5), so it must be re-minted before the packs. At `5a06529ae95` it was stale on six
  front sources (`compose.vs`, `host.vs`, `session.vs`, `records.vs`, `run.vs`, `main.vs`), and packs built from that
  commit carried a key the hook refuses.
- **Every records change is a landing** (P4): landing-records 637 s, landing-kernel 2,472 s (`toolchain/prices.tsv`),
  and landings batch (`5a06529ae95` is 165 commits over main `3298335813a`).
- **Nothing measures a release's wall clock**, so every step added to the release path cost nothing to add.

### 12.4 The target

1. **The record set is the runtime atom's state.** The runtime atom (the `runtime-atom` root) holds the image as one
   map: definition name → its record (its module sha256, the arity and publication columns today's
   `image.manifest` rows carry, its library for §11), and per host the native object key of each module. Beyond that
   atom, the runtime holds no state: what it runs is what the atom holds.
2. **Always there at boot.** The record set persists in the slab under the cache path (VSv1's `cachePath`; the
   file-backed tier, `vs-eve-host --cache-path`, already refaults pages in place, `docs/semantics.md`). Boot maps it
   and derefs the root. It does not extract a jar (5.1 s cold, REPORT), dlopen the whole set (1.0–1.2 s, REPORT §3),
   or build anything. The first boot after an install or upgrade writes the set once from base + chain (§3); every
   boot after that is a warm start. The runtime atom stays local and never network-backed
   (`docs/contention-domains.md` §6): a release comes in as verified blobs, by deref, never as a shared remote atom.
3. **A release is content in, then one swap.**
   - Publish: put each changed record and its per-host native objects into the store by sha (idempotent, as VSv1's
     P4.2), and append one `:chain` row (§2).
   - Apply (`vs upgrade`, still explicit, §9 D1): fetch the missing blobs by sha and verify them. Run §11's cap proof
     over the record set as it will be after the swap. Then make ONE swap of the runtime atom, from the old set to
     the new.
   - Keep the old root: a rollback is a swap back.
   - No pair landing, no link, no pack.
4. **Native code per record, per host.** The store holds each record's native objects per host, keyed by the vs-aot
   key law, so a Mac fetches a release's objects and compiles nothing. A miss compiles locally, only for the changed
   records, with the pinned clang.wasm for the CPU (83 ms a record, arm64 Mach-O, §6).
5. **The engine pack is the launcher.** It carries the C launcher, loader and module compiler and nothing else. Its key
   is the engine key `check-pin.sh` already computes (`engine_key`, `ENGINE_PREBUILT_ENGINE_KEY`), so it rebuilds when
   `src/engine/` changes and never for a `.vs` edit. The front, the kernel and core objects and the seeds leave the
   pack. They are records of the set (the front's own forms included), so a front edit ships as a delta, not a repack.
6. **The first `vs -e` stays at 50 ms or less.** The evaluator snapshot (`vs.c` THE PREPARE) is keyed by the record
   set's head (the chain head's sha), so by the definitions it holds, never by command text. After a swap it is
   re-sealed once from the runtime atom, by `vs upgrade`, never by a launch.
7. **A kernel change is still a runner release** (landing-kernel 2,472 s, REPORT §9). The kernel is not a record. Such
   a release is rare, is the only one that rebuilds the pair, and ships with the launcher pack.

### 12.5 The release-time gate (new; a plain check)

- **The path:** a one-definition change goes edit → `vs release delta` → publish → `vs upgrade` on a fresh runtime →
  the new body answers.
- **The bound: 10 s** on this box for the whole path. Over the bound is red, like any red check.
  - Basis: 2.0–3.3 s measured for the cut-to-answer leg (REPORT §9).
  - The publish and fetch legs are not yet measured; the gate's first run measures them.
  - The bound may be tightened, never loosened.
- **And:** the first `vs -e` after `vs upgrade` answers in 50 ms or less (CLAUDE.md's fresh-install bar, applied to an
  upgrade).

### 12.6 Requirements kept, unchanged

- **§9's decisions, D1–D5:**
  - D1: upgrades stay explicit.
  - D2: a refreeze bumps `a.b.(c+1)`.
  - D3: the protected set lands as one kernel landing; boot.vs `ses_wrec` is still needed for session-produced deltas.
  - D4 stands.
  - D5: the blob store interface is the store this section puts records and native objects into.
- **All of §11, and its gates apply at the swap:** the cut-time and upgrade-time cap proof, the `:cap-changes` rows,
  and the loader refusal (G9). A record set whose proof fails is never swapped in.
- **The Mac is built without a Mac** (§6, `toolchain/engine-prebuilt/PIN.md`), now per record: a cross-compile with
  clang.wasm aarch64. Lesson of 2026-12-12: the cross vs-aot must be given `CC` explicitly. Given none, it falls back
  to the host cc without a word.
- **The standing rules:** users never rebuild sources after an upgrade; compiled code is keyed by definition; no bash
  or Python is added (the new verbs are `.vs`, the loader change C).

### 12.7 Steps, in dependency order

Each step has its test and its measured delta. Old §10 steps 5–8 map onto these as shown.

- **R1 — measure where the record boot stands** at the landing head. Check whether the image takes its own records
  (REPORT §11's condition: 3,128 of 3,212 refused at load on 2026-12-06), and report boot-to-first-answer from
  records per host. No build. This is the precondition old step 7 assumed.
- **R2 — the record set in the runtime atom** (carries old step 7, the loader). Hydrate writes the set into the runtime
  atom of a file-backed slab under the cache path, and boot warm-starts from it. Test: boot to first answer with the
  full set. Expected: from 1.0–1.2 s (loading the set) down toward the warm-start cost, which R2 measures.
- **R3 — `vs upgrade` is one swap**, with the cap proof before it and rollback by swapping back. Test: 0.9.x.d → d+1
  on a `file://` store; a cap-refused delta leaves the root unmoved (§11's negative fixtures, run at the swap).
- **R4 — per-record native objects in the store, per host** (carries old step 6). Test: a Mac upgrade of a
  one-definition delta fetches its objects and compiles nothing; the cross-built objects check as Mach-O arm64.
- **R5 — the engine pack narrows to the launcher** (carries old step 5). The `pin.h` / `check-pin.sh` pack key becomes
  the engine key; the front, the seeds and the core objects leave the pack. This changes the text of CLAUDE.md's "Main
  moves only with its packs and a current front seed", which is John's rule, so R5 lands with his yes. The rule's
  purpose (no user ever rebuilds) is kept, and R6 checks it.
- **R6 — the release-time gate** (§12.5) runs at every release; tier 2's `scripts/gate-battery` gains it.
- **R7 — retire the landing for records-only releases**, REPORT §11's own recommendation once R1's condition holds. A
  records change ships as a delta; linkstream, link and land remain only for kernel releases.
- **R8 — the protected kernel landing** (old step 8, §9 D3): `ses_wrec` and the pair. After it, the pair is derived
  from the base (§8), and a refreeze is the landing's output.

### 12.8 0.9.5.65 refused on John's Mac; refrozen to 0.9.6 (2026-12-14)

- **What John saw** (main `479f946a426`, his Mac, `bin/vs hydrate` and `bin/vs upgrade`): "RELEASE REFUSED 0.9.5.65:
  caps of eve/digest, … changed with no :cap-changes row". Replayed on C's box with installed = `3298335813a`'s
  RELEASE.edn: the pinned tool `d279b2033b29` refuses, and so does a tool built from main's release.vs.
- **Defect 1, `cap-change-refusals`:** it required ONE row per library, straight from the installed sha to the new
  one. The caps moved twice inside 0.9.5.65 (g1g3, then g4-caps-collate), so main led most libraries by two-row chains.
  Counted: 0 of the 63 new libraries had a direct `:from nil` row, and 44 of the 175 old libraries had no direct
  `:to nil` row. Fix: the rows are followed through the chain (unit 4's walk on `6165442389a`), keeping G4's nil ends
  for added and dropped libraries. Test: `caps-moves-are-never-silent`, chains part.
- **Defect 2, stale delta verdicts:** past the first fix, "delta 3's recorded cap verdict {:against 7e6f0482…
  :checked 6231} does not recompute (4439 checked)". `26e61ba701c` (12-13) narrowed the reach rule, but the 65 deltas
  were cut on 12-09 under the old rule and bundle. So every machine verifying 0.9.5.65 from an empty verified-cache was
  refused; the lane boxes passed only because their caches already held "verified before". It was also slow: 43 s and
  119 s for deltas 1-2 on this box. Fix, by §5's rule for a larger update: a **refreeze**, 0.9.5.65 → **0.9.6**, base
  `1c4857c463982296` (87,510,999 B, 19,247 records proven under bundle `31047acc…`, byte-identical to base + 65 deltas,
  reproducible; 14 min on C's box).
- **Defect 3, waste:** a chain of 0 deltas still built the base's record index, 27 s of a 29 s verify that checked
  nothing. Fix: `(zero? nd)` recomputes nothing. Test: `hydrate-reverifies`, no-deltas part.
- **Measured after the fixes** (C's box, wasmtime, tool `41e572d2b4e6`, installed = `3298335813a`'s RELEASE.edn, empty
  verified-cache): upgrade to 0.9.6 rc 0, fetch 2.8 s, verify 8.3 s (was 29.2 s), layout 9.4 s; a no-change hydrate
  after it verifies in 1.5 s (was 28.5 s).
- **The landing rule this adds:** a change to the reach rule or to the caps bundle lands with a refreeze, or with the
  chain re-cut, in the SAME landing. A landing replays an upgrade from the previous main's RELEASE.edn with an empty
  verified-cache before main moves. Until R6's gate carries that, the replay is the coordinator's step at landing.
