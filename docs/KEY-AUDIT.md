# KEY-AUDIT — what the engine packs really read, and what the source key should be

Agent C, dispatch 1207 step C2 (`docs/dispatch-1207/agent-C.md`). Written 2026-12-07, ET. Read-only audit: no key, pack,
pin or workflow is changed here. Base `origin/main` `8062c6b678`, key `dcc1e17d29594d57` (`check-pin.sh --key`,
VERIFIED). Host: Agent C's cloud container (4 cores), with the pinned linux-x86_64 pack fetched by `bin/vs` (15.5 s).
Decisions this feeds: **D2** (drop `test/perf/`), **D3** (narrow `records/` / the key), both John's.

## 1. Answer first

- **PIN.md lines 3-4 are wrong, and the key is right about `records/`.** "A records-only change moves the release and
  never this pin" is false today: one packed program, `veil-page`, is compiled from `records/` (§3). Excluding
  `records/` from the key would make every records-only push leave the pinned pack's `veil-page` stale, and a user's
  `vs edit --dom` would then link a dev image from `records/` and compile the page natively on their machine — the
  Dec 1–3 incident shape (check-pin.sh's header). The fresh-clone gate would not catch it: `gate.sh` runs
  `edit --no-open`, never `edit --dom`. **Recommendation for D3: keep `records/` in the key; correct PIN.md.**
- **`test/` (all of it, not only `test/perf/`) and the repository's dev-only files are read by no pack artifact**
  (§2). Dropping them is safe. But measured on the pin history, it would have saved **1 of 3** mappable pack rebuilds
  since Dec 4 (D2 alone, `test/perf/`: **0 of 3**) (§4). Real landings carry `src/vs`, `toolchain`, the pair and records
  together.
- **The large lever is not the key: the CI pack never runs incrementally.** `build-and-pack.sh` keeps three stores so
  a pack "rebuilds only what changed" (its lines 93-110: vs-aot's object cache, the program caches, the tool memo). But
  `.github/workflows/engine-prebuilt.yml` has no `actions/cache` step (VERIFIED: `rg -i cache` finds only the cc-wasm
  path and a `git diff --cached`), so every CI pack — the darwin one, ~88 min — starts from empty stores and rebuilds
  everything, whatever the key-moving change was. Persisting `$XDG_CACHE_HOME/vs/aot` and
  `$XDG_CACHE_HOME/vs/pack-cache/<host>` between runs (per host) is option (iv) in practice, and it needs no key change.
  It is a workflow edit (the integrator's file); NOT measured here.

## 2. What each pack artifact reads (build-and-pack.sh, cited by line)

| path prefix | pack artifacts that read it | where | in key today |
|---|---|---|---|
| `src/engine/aot/` (the 18 `ENGINE_SOURCES` + win32 set) | `out/vs`, `vs-aot`, `vs-load`, `vs-term` | `:80` (`build.c`) | **no** — guarded instead by `engine.sources` (a standing engine exits 78); `key-touch.sh` prints it as `engine-sources` |
| `toolchain/cc-wasm/` | `cc-wasm-boot`, the clang.wasm/lld.wasm pins | engine build | yes |
| `src/vs/main/front.wasm` (+ `.names`, `.sources`) | the front's object; it is the compile driver of every program below | `:161` | yes |
| `src/vs/kernel/wasm/valuescript.wasm`, `valuescript-core.wasm`, `.names`, `.modules` | kernel, core, core+lib, core+rx, core+rx+lib objects; the builder and core of every program compiled below; `-e` tier-up objects | `:162-163`, `:231`, `:280-281`, `:677-689` | yes |
| `src/vs/kernel/wasm/valuescript-dev.{wasm,symtab,key}` | `veil-page` (THE SESSION's image, when its key names this pair and records tree) | `src/vs/main/build.vs` `landed-image` | yes |
| `toolchain/release.pin` | the release tool's object | `:172` | yes |
| `toolchain/{attach-sourcemap,eval-any,eval-snap,attach-names,detranspile,detranspile-wasm,dwarf,dist,vs-build}.vs` and their chains under `src/vs/` | the tools, eval-any/eval-snap and the `-e` snapshot's `instr.wasm`/`snap.wasm` | `:339-345`, `:404`, `:561-571` | yes |
| `scripts/eval-render.vs` | eval-any reads it at run time (`toolchain/eval-any.vs:15`), so it is in the snapshot the pack bakes | `:404` | yes |
| `src/repl/`, `src/edit/`, `src/term/hosts/browser/serve.vs`, `src/edit/src/veil/` (and `src/inspect/`, off by default) | REPL engine + host and their snapshot modules, editor, serve, veil-page, nrepl | `:474`, `:515`, `:574-586`, `:615` | yes |
| `vendor/eve/`, `vendor/eve-text/` | veil-page (eve, through the served stream), nrepl (eve-text, from source) | print-sources sweep (§3) | yes |
| `records/` | **veil-page only**: eve's served stream and THE SESSION's dev image (§3) | `build.vs` `eve-stream-dir`, `session-image-box`, `seslink.vs` | yes |
| `toolchain/eve-closure.txt`, `toolchain/records.py`, `toolchain/served-stream`, `vendor/eve/PIN`, `.dropdel-declared` | veil-page (the stream's key and mint; the dev image link's dropdel) | `build.vs`, `seslink.vs` | yes |
| `bin/vs` | every warm-up runs through it | throughout | yes |
| `deps.edn` | `compose.vs` reads a working directory's `deps.edn` `:paths` | `src/vs/main/compose.vs:353-360` | yes (keep) |
| `toolchain/engine-prebuilt/gate/hello.vs` | the gate fixture's object | `:462` | no — read only by the gate, which runs on the pack's own tree |
| **`test/`** | **nothing** | no `test/` path in `build-and-pack.sh`, `gate.sh`, `fetch.sh`, `pack.sh`, `gate-fresh-clone.sh` (the gate's `aot/test/repl-tty.c` is under `src/engine/`); no packed program's sources lie under `test/` | yes — moves the key for nothing |
| `.github/ .githooks/ .claude/ .clj-kondo/ .cljfmt.edn .splint.edn .carve dprint.json package*.json bb.edn .vs-test-receipt.json .gitignore` | nothing | lint, CI and agent configuration | yes — moves the key for nothing |
| other `scripts/`, `bazel/`, `build/`, `bazel.*.edn`, the `.core-roster-unserved`/`.import-dag-upcalls`/`.unresolved-callees` lists | nothing on the native pack path that I could find | — | yes; not proposed for removal (`scripts/vs-wasm-leg` is the wasmtime route's CLI; the lists are read by link-time checks; not proven unread) |

## 3. How `records/` reaches the pack (the heart of D3)

Measured with `bin/vs compile --print-sources <program>` on the native front for every program the pack compiles
(compose only; 2026-12-07 ~4:00 PM ET, this container). For each: sources in its chain, how many lie in
`toolchain/eve-closure.txt`, whether a vendored family (`vendor/eve/`, `vendor/cohost/`, `vendor/cohost-core/`:
`served-stream-reached?`, `build.vs:426`) is reached, and whether a file of the chain holds a `(defmacro` line.

| program | sources | in eve closure | reaches a served family | defmacro in chain |
|---|---|---|---|---|
| attach-sourcemap, eval-snap, attach-names, detranspile, detranspile-wasm, dwarf, dist, vs-build, edit, hello | 1-17 | 0 | no | no |
| eval-any, repl, host | 9-10 | 1 (`src/vs/interop.vs` or `src/vs/base/net/bytes.vs`) | no | no |
| nrepl | 19 | 2 | no (`vendor/eve-text/` is not a served family) | no |
| serve | 16 | 4 | no | no |
| **veil-page** (`src/edit/src/veil/app/page.vs`) | 30 | 8 | **yes** (`vendor/eve/adapters/...`, `vendor/eve/src/eve/dom/...`) | **yes** (`vendor/eve/adapters/core/vs/src/eve/host.vs:24,50,101,108`) |

The `.vs` programs that touch closure files compile them from source: the Java stream applies only to Clojure-dialect
files (`java-stream-decide`), and eve's stream only when a served family is reached. So **only veil-page reads
`records/`**, two ways:

1. **eve's served stream**: minted from `records/` (`served/records` over `<tree>/records`), its directory keyed by
   `git rev-parse HEAD:records` — the whole records tree's id (`eve-stream-dir`, `records-rid`).
2. **THE SESSION**: eve's macros (`eve.host`) send the compile through the session route (`session-route?`:
   `VS_EVE_STREAM_SESSION` with a stream in use). The session runs in the landed dev image only when
   `valuescript-dev.key` equals `<pair sha16>-<records tree id16>` (`landed-image`); otherwise it links a `:redef` dev
   image from the whole records tree in-process (`seslink.vs`: corpus records, the six kernel ports'
   `records/vs.kernel.wasm.*`, `.dropdel-declared`). The compile cache's key carries `session-image-id`, which is
   `dev:<pair sha16>-<records tree id16>` for that image.

Every records family feeds one of the two: the corpus (`vs.reader` … `vs.wasm.encode`, `vs.core`) and the kernel ports
feed the dev image; eve, java, clojure, `vs.interop` and `vs.base.*` feed the stream. A narrower "pack-relevant part of
`records/`" (option iii) is therefore all of `records/` with today's keys, and any records change moves veil-page's
cache keys even when its bytes would not change. To narrow it honestly the stream and the session image would first
have to be keyed by the records they read (a front change: `src/vs/main/build.vs`, a new front seed), and a corpus or
eve harvest would still legitimately change veil-page.

**Side finding (VERIFIED, read from git; consequence NOT measured):** main's landed dev image does not match main's
records tree. `src/vs/kernel/wasm/valuescript-dev.key` = `919a8118a56dc79c-6903b446b53ee72c`; the pair's sha16 is
`919a8118a56dc79c` (matches) but `git rev-parse origin/main:records` is `e9cacbe1de99a6c7`. `6903b446…` is the records
tree of `c5b555e4be` (the landing `743fe6ab8e` was "over c5b555e4bec"); three records commits followed (`9f213669d`,
`3a89b5d64`/`3197bc1ae`, `314a6e608`). So on main `landed-image` answers nil, and every session-route compile on a fresh
clone (a program that defines a macro or expands one of eve's; the pack's own veil-page warm-up included) links its own
dev image from `records/` first. The landing rule (a records landing re-lands the dev image and its key) belongs to the
landing (B / integrator); reported, not fixed here.

## 4. Candidate keys, measured on main's history

`keysim.py` (its text and output are in `docs/receipts/key-audit-2026-12-07.txt`): for every first-parent commit of `origin/main` since 2026-12-03 00:00 ET
(169), each candidate's key over `git ls-tree -r` (today's reproduces `check-pin.sh --key` at the tip: VERIFIED). Then the
source keys pin.h carried, mapped back to the first-parent commits whose tree has them. Three of the seven pinned keys
since Dec 3 map onto first-parent commits under today's key function (the others are of side-branch trees, or of trees
keyed before `release/` left the key on 2026-12-07 12:30 AM ET), giving three consecutive pinned transitions:

| transition (pinned sources) | today | (i) −`test/perf/` (D2) | (ii) −`test/` | (ii') −`test/` −dev-only files | (iii) (ii') −`records/` |
|---|---|---|---|---|---|
| `f1433a605c` → `ebbdac9e71` (Dec 4) | moved | moved | moved | **same** | same |
| `ebbdac9e71` → `26794c09ee` (Dec 4-5) | moved | moved | moved | moved | moved |
| `26794c09ee` → `8062c6b678` (Dec 5-7) | moved | moved | moved | moved | moved |
| **pack rebuilds needed** | **3** | **3** | **3** | **2** | **2** |

Upper bound if every first-parent commit had been pushed alone (distinct keys among 169 commits): today 140, (i) 139,
(ii) 133, (ii') 130, (iii) 112. And per commit since Dec 4 00:00 ET (113 first-parent commits): key-moving today 89,
(i) 88, (ii) 84, (ii') 81, (iii) 72.

**Failure each risks, and its guard.** (i)/(ii)/(ii'): none found — no pack artifact reads those paths (§2); the
fresh-clone gate (`gate-fresh-clone.sh`: every `bin/vs` path with compiles forbidden) would show a missed input as a
refused compile for the paths it exercises. (iii): veil-page stale after a records-only push (§1, §3); the gate does not
exercise `edit --dom`, so nothing would catch it.

**(iv) per-artifact keys.** The pack already keys every product by its inputs: vs-aot's objects by module bytes, the
programs by sources + chain + builder + core (`vs-tool-src`), the `-e` snapshot and REPL snapshot modules by their own
inputs (`:369-375`, `:491-500`), and a module the pack already holds is not rebuilt. What a records-only or library-only
change costs is therefore set by whether the stores survive between packs — and on CI they do not (§1). The key's job
(which pack a tree may run) is separate from the rebuild's cost.

## 5. Proposal for John (not landed)

- **D3: keep `records/` in the key.** Correct `toolchain/engine-prebuilt/PIN.md` lines 3-4 to say what is true: a records
  change moves the release AND, today, the pin (veil-page compiles from records); the integrator's file.
- **D2: drop `test/` (not only `test/perf/`) and the dev-only files of §2** if John wants the narrower key. The edit is one
  line, `check-pin.sh` `src_key`:
  `grep -Ev $'\t(docs|bench|specs|spike|src/engine|toolchain/engine-prebuilt|release|test|\\.github|\\.githooks|\\.claude|\\.clj-kondo)/|\t[^/]*\\.md$|\t(\\.cljfmt\\.edn|\\.splint\\.edn|\\.carve|dprint\\.json|package\\.json|package-lock\\.json|bb\\.edn|\\.vs-test-receipt\\.json|\\.gitignore)$'`
  It moves every rev's key, so it lands with rebuilt packs in one window (`key-touch.sh` prints `key-function: changed`).
  Measured value: 1 of 3 rebuilds since Dec 4. Prepared, not applied.
- **The bigger saving (integrator, not a decision of John's unless he wants it gated):** persist the pack stores on CI
  (`actions/cache` of `~/.cache/vs/aot` and `~/.cache/vs/pack-cache/<host>`, keyed per host with restore-keys), so a
  key-moving landing rebuilds only its changed products. Measure one darwin pack before/after.

## Receipts

- `toolchain/engine-prebuilt/key-touch.sh` (disp-1207/c-key-touch `eff88e94a9`) for per-branch key-touch.
- `docs/receipts/key-audit-2026-12-07.txt`: the print-sources sweep, the per-commit classes and the key simulation output,
  with the scripts.
