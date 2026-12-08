# CLAUDE.md — the ValueScript language

This repository is the ValueScript language. Until 2026-11-17 it was nested in atom.broker as `vs/` (that
repository's `CLAUDE.md` governed it then), so older documents spell its paths `vs/…`. The port is finished and the
project is in maintenance mode (`docs/maintenance.md`): the checks guard what the language promises its users and the
invariants the build cannot see. Product documentation is `README.md` and `docs/` — read `docs/architecture.md` before
changing the compiler or the kernel.

## Working here

- **THE FAST LOOP is the dev flow** (`docs/procedure.md` §1; operator, 2026-11-18: "that needs to be the main dev
  flow and the other flows need to be decommissioned"). One session in the landing's dev image, for the whole lane:
  edit a form → send it as one `eval` → it loads into the RUNNING image → its `R` row answers the new body → run the
  form's own tests → `vs build` writes its records (the stale set's harvest through `toolchain/session-start.vs`; every
  build step is a `vs build` verb — `toolchain/vs-build.vs`, `docs/procedure.md`; MEASURED 2026-11-18, `core.vs`:
  22.3 s against a file mint's 228.1 s; the edited form's record and stamps byte-equal to the mint's, check stale 0;
  since 2026-11-18 it also recompiles every caller built against an edited form — the first version re-stamped an
  inlining caller without recompiling it). An edit is
  `t-edit` in `toolchain/prices.tsv` (0.556 s); a dev-image relink is `link` (347 s) and is refused per change —
  `byform-link` prints `DECOMMISSIONED: … use the fast path` and exits 4 for a `:redef` link over records other than
  the shipped pair's source commit. Not on the fast loop (§1 step 3): kernel ports, macros other code is compiled from,
  forms the session refuses — those take a probe pair. A program that defines macros runs through THE SESSION too
  (`vs run`): probe it there, never by relinking.
- **Memory is reclaimed by THE TALLY** (ruled 2026-10-20; `docs/memory-model.md` §THE TALLY, `src/vs/kernel/wasm/tally.vs`).
  Inside the runtime domain counts decide:
  - the writer holds what it stores and drops what it lets go;
  - a block reaching zero is queued under the epoch, and the flush frees it only while its count is still zero;
  - a lost CAS frees what it allocated and no holder took;
  - a free reclaims the descriptor and forgets the blob.

  VSv1's `collectRetireOffsets` walk — the operator's 2026-10-17 order to replicate it exactly — is the history the
  model came from. What survives of it is the frame-local positional diff: a frame's own last-use frees, only of blocks
  no holder counts, and its census. Never add a reachability scan, a visit budget, a journal reclaim or a collector
  beside them. `docs/memory-model.md` holds the model, its sources line by line, rule 12's per-thread scratch (four hard
  rules) and Act 1's two rules (compile data RUN-KEPT at creation; the builder initialises every field it reads) —
  read it before touching anything that frees.
  `docs/contention-domains.md` holds the frame the model sits in — atoms as contention domains, deref and swap as the
  only crossings — read it before designing anything that holds a value across atoms.
- **The CLI is the artifact.** Since C7's flip (2026-11-26) every verb runs on the native front —
  `src/engine/aot/out/vs` (`src/engine/aot/vs.c`), the native launcher over the front program `src/vs/main`. `bin/vs`
  is a stub (John 2026-12-08): it runs that launcher, or on a clone with none fetches this host's pinned engine pack
  once (`toolchain/engine-prebuilt/pin.h`, no compile). Everything else a launch does — `vs upgrade`, a stale engine's
  replacement, the run cache's hand-off, the pin and release notices — is `vs.c`'s, and `vs release` / `vs hydrate` are
  the front's (`src/vs/main/run.vs`); never grow `bin/vs` again. Its one added line (John 2026-12-08, "Yes", after his
  Mac exited 78 on a pull): when `pin.h` is newer than `out/pin.unpacked`, the stub runs `fetch.sh check`, since an
  engine installed before THE PREPARE cannot replace itself and only the stub runs before it. `VS_ENGINE=wasmtime` runs the wasmtime leg (`wasmtime …
  src/vs/kernel/wasm/valuescript.wasm <verb> …` through `scripts/vs-wasm-leg`; `--help` is its contract). Product
  code is `.vs` or WAT; the native launcher, loader and module compiler are C and Java. **No bash or Python in the
  pipeline** (operator, 2026-11-23 ~6:00 PM ET, verbatim: "I don't want any bash or python in our pipeline"; John 2026-12-08: "python and bash are
  illegal"; tooling is `.vs` or C): the bash
  and Python still in `scripts/`, `toolchain/` and `bin/` (measured 2026-12-08: bash 57 files / 13,690 lines, Python 60
  files / 23,308 lines, against 48 / 11,211 and 37 / 14,786 at the ruling) are being removed, and none is added.
  JavaScript is only the Node, browser and Cloudflare host wrappers (§Host capabilities).
- **A fresh install's first `vs -e` runs at full speed. Keep it that way.** John, 2026-12-07, said four times: "stop
  forcing users to compile what can already be pre-compiled, other than the expression or file itself, before they try
  on the first time." And: "This time, when you get it working, keep it that way." It went on and off for two weeks.
  An install or an upgrade (both manual) downloads the engine pack for the user's machine and prepares the `-e`
  evaluator from it, compiling nothing (`aot/vs.c` THE PREPARE: bin/vs stays a stub, "python and bash are illegal",
  John 2026-12-08); a launch compiles nothing but the
  user's own expression or file, and never builds anything before answering. What holds it, each pinned by
  `test/vs/eval_snap_pages_test.vs`: the evaluator's dump is one size on every machine (`toolchain/eval-snap.vs`
  SNAP-PAGES), so the pack's evaluator fits every machine; it is keyed without the working directory (`aot/vs.c`
  `snap_dir`, vs-e-snap-v2); a pack that misses is logged as the pack's defect, never compiled around. The measure is
  taken on a fresh clone and an empty cache: the FIRST `vs -e '(+ 1 2 3)'` prints 6 in 50 ms
  or less and starts no build. A change to the engine, the evaluator or the pack that fails that gate does not land.
- **Compiled code is keyed by definition, never by expression.** First ruled by John 2026-12-01 ~3 AM ET, after `(+ 1 2
  4)` following `(+ 1 2 3)` took 3.4 s on his Mac; the lane's receipt records it as "serving a repeat by its text is
  cheating" (`docs/release/vs-e-cache/fast-e/RECEIPT.md`; `test/vs-e-new/new-expr.vs` is the benchmark it set). No
  session read it before building on the text key. Again John, 2026-12-08, after `vs -e` compiled fib again
  for `(fib 26)` having compiled it for `(fib 25)`: "Creating two fns of the same name, since they're stable, shouldn't
  that hit the cache, by fn name/hash?" and "I've been trying to convince you to not key by expression for days and days
  and days now." A definition is compiled once, keyed by its own content and what it depends on; any expression that
  defines or calls an unchanged definition reuses it, whatever else the expression says. A cache keyed by the text of a
  whole command line or form (THE -e ENTRY's `vs-e-v1` key, `aot/vs.c` and `src/vs/main/run.vs`, is one) is the defect
  this rule names: replace it; never add another.
- **Main moves only with its packs and a current front seed.** John, 2026-12-08, after main 0bb9c5dbd42 changed two
  front sources with neither and his Mac's `vs upgrade` rebuilt the front: "We don't force users to rebuild sources in
  this way, after an upgrade." Before any push to main, `toolchain/engine-prebuilt/check-pin.sh <commit>` passes: every
  pinned host's pack is of that commit's sources and every `src/vs/main/front.sources` row hashes equal. The tracked
  `.githooks/pre-push` runs it on every push to main (`scripts/install-git-hooks` wires .githooks/ as `core.hooksPath`;
  the hook is outside the source key, so it needs no packs). Never push main with hooks off, from a clone without them,
  or through the API. Source that is not ready with its packs goes to a branch, and the pack builder
  lands it.
- **The corpus is pinned to the landing.** The thirteen corpus files (`docs/build.md`; the DSL-backend flip added
  `compiler_utils.vs`, `src/vs/wasm/backend.vs` and `src/vs/wasm/encode.vs`) are what the committed builder was compiled from; its
  manifest names that commit. `scripts/check-artifact-freshness` reads them by definition, against the records the
  pair was linked from: an edit inside a form names its definition and reads STALE until a new landing (the by-form
  build over the merged tree: recompile the affected forms in a session, write their records into `records/`, link
  the pair from the records tree, copy the nine landed files; `toolchain/core-set.tsv` is landed the same way); a
  comment or whitespace edit outside every form changes no definition and is no drift. The records tree itself is held
  by the provenance rule (`docs/procedure.md` §1.3; the records check `vs build` runs): each record is valid while its source span,
  its dependencies, its layout family and its minter are unchanged. Plan corpus edits as a landing.
- **The kernel modules are assembled from their `.vs` ports, not the hand WATs.** `bake-cut` emits each of
  `boot.vs`, `slab_io.vs`, `vars.vs`, `program_runtime.vs` and `closures.vs` through `toolchain/dsl-emit` and
  assembles that (bake-cut:7-12, 30-37). The hand-written `*.wat` mirrors the ports were generated from are deleted
  (`src/vs/kernel/wasm` holds no `.wat`, measured 2026-11-10): they were no build's input, and `scripts/dsl-port-gate`
  now checks what the port EMITS — each module's DSL → WAT by `toolchain/dsl-emit`, assembled by bake-cut's own wabt
  call, its exports a superset of the port's declared `{:export …}` names (the gate's header, "mirrors after
  retarget"). A port fix is an edit of the `.vs` and nothing else; it reaches an artifact through the port's re-encode
  (census k1, `kernel-encode-parity`, `kernel-records`) and the landing.
  There is no frozen pair on this tree: `vs1_node.wasm`, its manifest,
  `vs1_node.records`, `ground.json` and `leg-names.json` are gone (removed with (A)(ii), 2026-10-31), and the link
  builds its template from the records (procedure.md §3; U4.4 (i)); do not reintroduce them.
- **The kernel's imports are layered.** The memory ← `kernel.wasm` ← `runtime.wasm` ← the kernel WATs ← the corpus ←
  `boot.wat`, the driver: a module imports from the layers below it, the five kernel WATs also from each other. The six
  upcalls the kernel WATs keep into the corpus (`invoke.d0`–`d3`, `compiler.vs.core/-c2-get3`,
  `compiler.vs.core/vs--c1-nth-total`) are lines of `.import-dag-upcalls`, a plain allowlist where each line says why
  it is kept; a new upcall fails `scripts/check-import-dag` (`UPWARD`), as do a listed one the tree no longer makes
  (`STALE`), a line without its reason (`KEPT`) and a module the pinned wabt 1.0.39 or wasmtime 45.0.1
  (`toolchain/pins.tsv`) refuses. A
  changed edge is one `--write-doc` away from `docs/import-dag.md`; a dropped upcall's line goes in the same commit.
- **`vs.toolchain.bytes` is a copy.** `src/vs/toolchain/bytes.vs` must equal the `;; ── bytes` section of
  `src/vs/toolchain/bake.vs` byte for byte. Edit both together. (The check lived in the retired chain's cut stage, then
  in the retired cut step; `toolchain/byform-link` carries it now and refuses to link otherwise.)
- **Heavy jobs run alone.** The by-form build, the whole suite and the toolchain checks each load every core (their
  prices are rows of `toolchain/prices.tsv`, the only citable source of a build price); run one at a time, in the background, with a log, and judge each by its own lines (the battery's `RESULT:` line,
  `VS-TEST:`), never by an exit code alone. `toolchain_bake_test.vs` sits near its 20 s compile bound and walls under
  load.
- **No build outputs in the source tree** (John 2026-12-02: the checkout was 751 MB, 406 MB of it probe-round compiler
  pairs and modules under specs/fold-fix, read by nothing). A probe's `.wasm`, `.names`, `.symtab`, `.so` go to an
  artifacts branch, as `r8-artifacts/*` do, and its notes name them by commit and path; `scripts/check-tree-hygiene`
  (tier 1) fails a tracked build output outside its homes. The shipped pair and the committed seeds
  (`src/vs/kernel/wasm/`, `src/vs/main/front.wasm`) are the exception.
- **The top level holds the product, nothing else** (the 2026-12-04 cleanup; `README.md` §Layout is the map): `bin/`,
  `src/` (the language and everything that runs it: `src/vs`, `src/engine`, `src/term`, `src/repl`, `src/edit`,
  `src/inspect`, `src/hosts`), `test/` (every suite and fixture; `test/.vs-test-fixtures` keeps `test/xfail`,
  `test/hosts` and `test/kernels` out of the default suite), `toolchain/`, `scripts/`, `docs/`, `records/`,
  `vendor/`, and the build tools' own conventions `build/`, `bazel/`, `bazel.vs.edn`, `bazel.lock.edn`. A lane's
  plans, probes, spikes and bench runs get no top-level folder: notes go under `docs/`, receipts under
  `docs/receipts/`, binaries to an artifacts branch. specs/, lanes/, bench/, spike/ and tools/ were deleted on
  2026-12-04; their history is at `ebbdac9e7`.
- **Checks run by tier** (`docs/maintenance.md`). Tier 1 runs on every commit: `.githooks/pre-commit` lints staged
  Clojure and runs `scripts/check-tier1` (seconds, compiles nothing: links and paths, tree hygiene, tool pins, prices,
  the compiler's static invariants). `scripts/install-git-hooks` wires it and the SessionStart hook runs that; the Stop
  hook (`.claude/settings.json`) runs the same tier on a dirty tree before a turn ends. Tier 2 reads a landed pair
  before it is pushed, on a box with the pinned toolchain: `scripts/gate-battery` (the product contracts: WASI-only
  imports, the ABI, the import layers, the kernel modules) and `scripts/host-smoke` (the shared programs on every
  host). Tier 3 is `scripts/tier3`, run periodically: the whole suite, the fixed point, build-twice, the soak and the
  known-gap report.
- **Gates are plain checks.** Every gate passes or fails on a fixed rule; none keeps a shrink-only baseline to lower. A
  declared list (`.core-roster-unserved`, `.import-dag-upcalls`, `.unresolved-callees`, the homes in
  `scripts/check-tree-hygiene`) names exactly what exists, each entry with its reason, and fails when an entry goes
  stale. A red check is fixed at its producer, or the check is retired in a commit that says why — never weakened to
  pass. The JS-elimination ratchets (`check-wasm-ratchet`, `check-js`, the retired-surfaces list) retired with the
  port on 2026-12-04.

## Host capabilities: named import groups

Every genuine host capability is a **named wasm import group satisfied by an embedder for its target**, not a call out
of wasm into the host's language. A wasm module's only outward edges are its declared imports, filled by the embedder at
instantiation; the plain `wasmtime` CLI supplies only WASI, so a capability beyond WASI implies an embedder built on the
wasmtime embedding API (Rust or C). The shipped artifacts import `wasi_snapshot_preview1` only, with the memory defined
in-module.

Two populations look alike and go opposite ways:

|                                | what                                                                                                    | destination                                                                             |
| ------------------------------ | ------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------- |
| computation wearing a host API | objects, arrays, errors, numbers, strings, JSON, math, regexes, dates, byte arrays, maps, text encoding | native `.vs` (or WAT) inside the module — never an import                               |
| a genuine host capability      | file and process I/O beyond WASI, sockets, async host events, a cross-process memory map                | a named import group, with a `.vs` fallback that fails loudly where the group is absent |

**No Rust host** (operator, 2026-10-12, verbatim: "We have a wasmtime host. And we have a node host. For node, we can
use JS. For wastime, we don't want to pay the rust build/confusion cost."). On wasmtime the embedder is Python — the
stock CLI wrapped (`src/term/hosts/wasmtime/vs-term`, `src/repl/vs-nrepl`) or the published `wasmtime` package, which embeds
the same engine's C library with no Rust build; on Node, the browser and Cloudflare Workers and Durable Objects it is
a JavaScript wrapper ("we need a JS wrapper for the Worker and DO hosts"). A wrapper supplies imports and moves bytes;
it decides nothing a program means. The `u.d<n>` calling convention of a loaded record's call-direct import — the name
LAST — is the image's, never an embedder adapter: THE LINK writes the nine name-last `u.d0`–`u.d8` members into every pair,
`:direct` included, and the embedder binds the import to the row's function index, nothing more (operator ruling
2026-11-09 ~1:30 AM ET, quoted verbatim in `docs/dynamic-link-abi.md` §3; a measured embedder-side argument rotation was
rejected with it). atom.broker's `atom.broker@399c0d854:docs/port-gap-analysis/hosts.md` has the measurements.

Where a frame can carry the capability, it is an op of the **`vs.host` bridge** rather than an import group
(`src/vs/host.vs`, `docs/architecture.md` §Host capabilities): sockets, HTTP in and out, KV, SQL, timers and Durable
Object / service-binding fetches are frames on the program's stdout and answers on its stdin, so one program runs under
the stock `wasmtime` CLI (`src/term/hosts/wasmtime/vs-term --bridge`), Node (`src/term/hosts/node/vs-serve-node.mjs`), a Cloudflare
Worker or Durable Object (`src/hosts/cloudflare/`, built by `scripts/build-cf-worker`) and the browser page. The host
acceptance drivers are `test/hosts/`.

The file-backed, cross-process mmap tier (atomic CAS and futex wait over a mapped file) is the second kind and cannot
be expressed inside wasm at all — its shared state lives outside the module's memory. It is declared as an import
group; a native embedder provides it.
