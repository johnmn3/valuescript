# Maintenance mode

The port is finished: the compiler, the runtime and the kernel run in wasm, and the shipped artifacts import WASI
only. The checks that held the port's direction, the JS-elimination ratchets, retired with it on 2026-12-04. The
checks that remain guard two things:

- what the language promises its users: WASI-only artifacts, the ABI, a build that reproduces itself, and hosts that
  agree;
- the invariants the build and the tests cannot see until a program hits them, such as a lowering that calls a
  runtime row nobody defines, or a kernel module that imports upward.

Every check is a plain pass/fail rule with no baseline. A declared list names exactly what exists, each entry with
its reason, and fails when an entry goes stale. A red check is fixed at its producer, or retired in a commit that
says why. It is never weakened to pass.

## The three tiers

| tier | when | what it may need | how it runs |
| --- | --- | --- | --- |
| 1 | every commit, and before an agent ends a turn with uncommitted changes | python3, bash, git; seconds; compiles nothing | `.githooks/pre-commit` → `scripts/check-tier1`; the Stop hook in `.claude/settings.json` |
| 2 | after a landing installs the new pair, before it is pushed | the pinned toolchain (`toolchain/pins.tsv`: wasmtime 45.0.1, wabt 1.0.39, bb), Node 24, workerd, Playwright's Chromium, and a JDK: the native engine's module compiler (`out/jar.path`, `out/modc/`), which the prebuilt engine does not carry (open defects, below) | `scripts/gate-battery`, then `scripts/host-smoke` |
| 3 | periodically, on the box | the toolchain; [price:tier3] | `scripts/tier3` |

### Wiring

- `scripts/install-git-hooks` sets `core.hooksPath` to `.githooks`. The hooks are tracked files, so every clone runs
  the same ones. The installer is idempotent.
- `.githooks/pre-commit` runs in two steps. First, it runs cljfmt and clj-kondo on staged Clojure; if those tools are
  missing it refuses the commit rather than skipping the lint. Then it runs `scripts/check-tier1`.
- `.claude/settings.json` registers two hooks:
  - SessionStart (`.claude/hooks/session-start`) runs the installer, then `scripts/check-procedure-current`, which
    prints CURRENT, STALE with the commits to merge, or UNKNOWN when offline.
  - Stop (`.claude/hooks/stop-tier1`) runs tier 1 when the working tree is dirty. When tier 1 is RED, the hook
    returns the failing checks to the agent and keeps the turn going once. It honours `stop_hook_active`, so it
    never loops.

## Tier 1 — `scripts/check-tier1`

The checks run in parallel. The tier takes [price:tier1] on this box; the slowest check is `check-compiler-lints`.

| check | the rule |
| --- | --- |
| `check-refs` | Every relative markdown link in a tracked `.md` file names a file in the tree. In the entry documents, every backticked root-anchored path exists, or is a build output that git ignores. The agent and hook config names real files. A path in another repository is written qualified (`eve:src/…`, `atom.broker@<commit>:…`) and is not read. |
| `check-tree-hygiene` | Build outputs (`.wasm .names .symtab .so …`) are tracked only in their named homes: the records tree, the shipped pair and seeds, the fixtures, and 14 dated bench-run files. |
| `check-pins` | A pinned tool on PATH reports its pin. An absent tool is printed, not failed. Every version literal in the tooling and the entry docs equals the pin. A line that carries a date is a measurement and keeps its version. |
| `check-prices` | `toolchain/prices.tsv` is well formed and every row has a receipt. A receipt left in atom.broker at the split is cited pinned: `atom.broker@<commit>:<path>`. `docs/procedure.md` and this file write durations only as `[price:<leg>]`. |
| `check-imports` | The shipped builder and core import `wasi_snapshot_preview1` and nothing else. The bytes, the manifests and `docs/abi.md` agree. |
| `check-header-map` | Every region-0 header word the kernel and the mesh use is registered in `header-map.vs`, with no overlap; a word THE MESH LINK writes (`mesh-global:` in `bake.vs`) is read from the link and is not region 0. Tier 2 runs it `--strict`. |
| `check-lowering-surface` | Every runtime row a compiler lowering can emit exists at the arity it is emitted at; an emitter intrinsic (`w5-intrinsic-callee?`) is its own provider. Every live `vs.core` name is also served by the evaluator behind `vs -e` and the REPL (`src/vs/repl/vocab.vs`, a generated file) or is a line of `.vocab-unserved` with its reason; a stale line fails. |
| `check-mesh-hooks` | The hooks the mesh's thread transform rewires by name are defined after every caller, and no `prog-h-*` fn row is named as a value. A `def` row is a value and is read through a link like any def. |
| `check-packed-literals` | Every name the kernel ports build from integers spells a name that exists, including the core vars a corpus file sets with `rt-var-set!`. |
| host-smoke: eve's codec plugs answer byte arrays, so `eve.net.codec` matches no CID | Host smoke at `92790327fcf` ([receipt](receipts/2026-12-04-maintenance/host-smoke.txt)): `page_tier.vs`'s second run (`fetch_on_miss`, on wasmtime and Node) ends `Blob fetch failed: d1d0d0d0d0d0d0d0... -> 404`, after 287 GETs for 78 blobs. A probe with no network, over the 300-entry map's own encoding, shows the cause: for 74 of its 78 blocks, `eve.net.codec/child-keys` names keys that are not in the encoding. Each of those blocks is an inline INT32 band: the CID `d1d0…d4`, then the value. `vendor/eve/adapters/encoding/vs/src/eve/encoding.vs` (`6ac10c72cff`, U1b step 3) answers `hex->bytes` and `b64->bytes` as byte arrays of signed bytes. It also hands `bytes->b64`'s vector to `binary` as one piece. That file is a local edit: upstream eve's four slots are nil, and the commit says its runtime check waited on a mint. eve.net.bytes's contract is a byte vector of 0..255, held byte for byte to its portable reference. So `(= (subvec band 0 16) INT32-CID)` is false for every scalar band. | The CF lane fixed it at the producer: `eve.encoding`'s `hex->bytes` and `b64->bytes` return byte values, and `bytes->b64` takes `(apply binary b)` (`d62349d6908`), with the eve closure re-minted whole over the fix (`915a4c842e8`). |
| `vs build eve-mint` refused on the shipped pair (43 E rows) | `vs build eve-mint` on the shipped pair's dev image (`ce42d7d8ed8610d0`), carrying only the codec fix: `eve-mint: session rc 134 · V 4358 · E 43`, then `REFUSED (E rows)`, and no record is written ([receipt](receipts/2026-12-04-maintenance/eve-mint-refused.txt)). The 43 rows fall in eleven sources, and none is the edited one. 19 read `vs.core/eve-hamt-empty`; the first of these is eve.rseq's `ns` form, which carries `:refer-clojure :exclude`. The other 24 read `Unable to resolve symbol` for a type or constructor eve defines (`EveVector`, `->TransientEveHashMap`, `EveList`, `MmapAtom`, `->Future`, …). eve's records were minted by `4e1d888718e303f1` (3,497 records) and `f7a16406d0478f27` (29); the shipped pair has minted none. `vs.core/eve-hamt-empty` is a HOST row of `.unresolved-callees`: the builder binds it to a stub that throws by name, and three forms of `rseq.cljc` and `vec.cljc` reach it when they are minted. | The CF lane killed the 19 `eve-hamt-empty` rows at their producer: the empty-HAMT seed is the literal `{}` in `core.vs` (`83e79054409`, records `7508f81718f`), and the eve closure was re-minted whole (`915a4c842e8`). The remaining constructor rows were the same mint's business, closed by that re-mint. |
| `check-dsl-backend-reuse` | The IR → wasm-DSL backend reuses the emitter's analysis by qualified name and copies none of it. |
| `check-host-unserved` | Every vs.host op a program can name (an op vector in `src/vs`) that a host does not serve is a line of `.host-unserved` with its reason: a family the host does not announce, a verb its op table has no arm for, a carrier method no op serves. Each host's announcement and table are read from its wrapper (vs-term, vs-serve-node.mjs, the Cloudflare Worker and object over wasi.mjs, dom.js, vs-aot's bridge). A row a wrapper now serves is STALE, a row without its reason KEPT, a `vs.host.dispatch` verb without a live arm UNARMED (W4). Added 2026-12-08 (atom.broker GAPS G0): before it no list named a host capability, and the missing `ws` family went unnoticed. |
| `check-block-reads` | Every app reads its atom with `get` / `nth`, and the atom library fetches what the reads reach (`atom.broker:docs/vsv2-cutover/GAPS.md`, "The reader's half"). Outside the library (`src/vs/atom.vs`, `src/vs/base/net/`, `src/vs/net/`, `src/vs/kernel/`, `vendor/eve/`) no product source calls a block-level fetch, page read, prefetch or snapshot decode, requires a block-level namespace, or hand-rolls a presigned read. A kept caller is a line of `.block-read-callers` with its reason; an unlisted hit is REFUSED, a listed file with none left is STALE. atom.broker carries the same check over its own tree. |
| `release-check-caps` | The one tier-1 row that runs the vs front: `bin/vs release check --caps` (docs/release-model-PLAN.md §11.2 G1). `RELEASE.edn` and the caps bundle `release/caps/*.caps.edn` agree (the plain `release check`), and the record proof over `records/**`: every record's module imports, host-bound names and callee-closure reach within its library's caps, every finding listed (`vs.toolchain.release/records-findings`). It runs the PINNED release tool (`toolchain/release.pin`), so a release-tool edit reaches it at the landing's re-pin; a tree with no `records/` (a sparse checkout) prints SKIPPED. A clean verdict is cached in `build/release-caps/` keyed by the proof's sources, the records' content digest and the caps bundle sha, so an unchanged tree is not re-proven; but that key is made by reading all of `records/` (2026-12-25: about nine tenths of a commit's time on a loaded box, for commits that touched no record). So `scripts/check-tier1` asks git first: when `records/`, `release/` and `toolchain/release.pin` (it names the tool by its sha256) are by git's ids what the proof was green over on this box, with no file of them changed, missing, untracked, ignored or hidden from git's status, the proof is not run. The verdict is an empty file named by that id in `~/.cache/vs/release-caps-proven/`, written after a green proof only and shared by the box's checkouts. `check-tier1 --whole` and the landing's battery (row 24) run the proof whatever was proven. `toolchain/check-caps-drift.vs` (tree mode and `--records <tree>`) and `toolchain/check-build-lock.vs` no longer skip `records/`. |
| `check-intern-table`, `check-core-roster`, `check-member-arity`, `check-compiler-lints`, `check-extcid-consts`, `check-keep-list`, `check-dsl-one-definition`, `check-symbol-fence`, `check-js-roster` | The compiler's static invariants. Each script's header states its rule. |

## Tier 2 — after a landing

A landing (`docs/procedure.md` §3) installs the new pair and runs its own checks: the records check, the land's checks
and THE SPEED GATE, and the change's tests. Tier 2 then reads the installed pair before it is pushed, with two
runners, one after the other: `scripts/gate-battery` ([price:battery]), then `scripts/host-smoke`
([price:host-smoke]).

### `scripts/gate-battery`

One row per gate, then `RESULT: GREEN` or `RESULT: RED`, and the freshness line. Gate numbers are names; 1, 4 and 11
are retired and not reused.

| gate | the promise or invariant |
| --- | --- |
| 2 `check-intern-table`, 3 `check-imports`, 6 `check-symbol-fence`, 9 `check-dsl-one-definition`, 14 `check-mesh-hooks`, 15 `check-js-roster` | Shared with tier 1, and read again over the installed pair. |
| 5 `check-abi` | The shipped artifact exports `memory` and `_start` and carries no custom section. Its table is not a probe's. |
| 8 `dsl-port-gate`, 7 `check-import-dag` | Each kernel module is emitted from its DSL port and assembled by bake-cut's own wabt call (gate 8, which writes what gate 7 reads). The kernel's imports keep their layers, and each module stays inside the pinned wabt and wasmtime. |
| 10 `check-core-minimal` | The shipped core carries no member of the compiler's namespaces, and a one-form program links over it within its bound. |
| 12 `check-unresolved-callees` | The call sites the builder binds to a name-throwing stub are exactly `.unresolved-callees`. |
| 13 `kernel-module-build --check runtime field_bn254` | Each standalone kernel module with a committed artifact is byte-identical to a fresh build from its source. |
| 16 `check-scaling` | The mesh's scaling ratio holds (INVALID, not a verdict, when the box is loaded). |
| 17 `check-crypto-smoke` | The claim evaluator, ring signatures and blind ballots refuse forgeries (eve's smoke set, on babashka). |
| 18 `check-alloc-surface` | The allocator's free-list and retire bodies are the ones the memory model names. |
| 19 `scan-reserved-names` | No tracked `.vs` file defines a name the language reserves, asked of the builder's own analyzer. |
| 21 `release-pin check --strict` | `toolchain/release.pin` is the build of the release tool's sources, its `wasm` row is well formed, and `bin/vs`'s release runner runs the pinned tool and compiles nothing (`toolchain/release-pin.vs`, run by `bin/vs`). A release-tool edit commits without a compile; its landing compiles the tool, runs `bin/vs run toolchain/release-pin.vs pin <release.wasm> <store>` and `bin/vs release push`. (Tier 1 compiles nothing and does not read the pin: the per-commit refusal it held, and the Python check that held it, were retired 2026-12-07.) |
| 22 `check-cost-certs` | Every definition's record under `records/` (every record but a kernel port's `layout kernel` body, a closure's `clo-<16 hex>` record and a statement's `<ns>/__form<n>` record, each skipped kind counted on the gate's line) carries a `cost v1` certificate that `vs.cost.check` accepts from the record's bytes, every `cost claim` line proved; every `cost callee` bound equals the callee's own record's; `src/vs/cost/check.vs` is at most 400 lines and requires only `clojure.string` and `vs.cost.axioms`; every scoreboard row's `(defn` line in its copy (`test/xfail/type-system/u7/u7_scoreboard_claims_test.vs`, under `test/vs/` once green) is byte-equal to the board's (`toolchain/check-cost-certs.vs`; docs/type-system/U7-cost-certificates.md §2.9, §3 step 7). |
| 23 cost pins | The scoreboard rows' claims and the axiom table, pinned: `bin/vs test test/vs/u7_scoreboard_claims_test.vs test/vs/u7_axiom_pins_test.vs` (U7 §2.9, §3 step 8). |
| 24 `release check --caps` | Tier 1's `release-check-caps`, always run: it looks at no kept verdict. |
| 20 `check-header-map --strict` | Tier 1's rule, and no RESERVED header row is left without its def. |

The freshness line (`scripts/check-artifact-freshness`) is printed, not gated: the installed pair is the build of the
tree's records, by definition. Run the script with `--require-fresh` to gate on it.

### `scripts/host-smoke`

The shared host programs (`test/hosts/progs/*.vs`) run under the installed pair on every host that runs them, each
through its host's own acceptance driver, one at a time. The hosts agree when every driver of a program passes,
because the drivers of one program check the same cases against the same answers.

| program | hosts |
| --- | --- |
| `timers_core.vs` | wasmtime, Node, workerd, the browser |
| `blob_io.vs`, `fetch.vs`, `page_tier.vs` | wasmtime, Node |
| `ring_hello.vs` | Node, workerd |

A host whose runtime is missing is a FAIL that names it, never a skip.

## Tier 3 — `scripts/tier3`

One leg at a time, each judged by its own line. The tier's price is [price:tier3], the sum of its legs.

| leg | passes when |
| --- | --- |
| `suite` | `bin/vs test --rebank` ends `fail=0 walled=0` ([price:suite]). A green run rewrites `.vs-test-receipt.json`; commit it. |
| `fixed-point` | The shipped builder mints the universe into a copy of the records tree, and every definition compares equal: `FIXED-POINT: … disagree 0 · only-a 0 · only-b 0` ([price:fixed-point]). |
| `build-twice` | Each `test/hosts/progs/*.vs`, compiled twice by its own path from two scratch working directories, gives byte-equal modules ([price:build-twice]). |
| `soak` | `bin/vs run test/perf/soak.vs` prints `SOAK: … -> PASS` ([price:soak]). |
| `known-gaps` | Always: `scripts/known-gaps` is a report, not a verdict. |

**The suite under the other overflow mode.** `+ - * inc dec` on longs wrap by default and throw under
`--long-overflow throw`, a compile option ([semantics.md](semantics.md), Numbers; type-system unit N). The `suite` leg
is the default mode's. The same files run once more under the other mode, by hand, alone, after the tier:
`bin/vs test --long-overflow throw -j 3`, which passes when its line ends
`fail=0 walled=0 long-overflow=throw`. That run has no legs and banks no receipt (`--rebank` refuses the mode).
`scripts/tier3` is bash and gains no leg for it (CLAUDE.md: no bash is added); the leg joins the tier when the tier
is ported.

**The soak.** Four futures swap one atom holding a map of at most 512 keys, 6,000 swaps a round, for 24 rounds.
Every swap supersedes a root and its path, and a lost CAS rebuilds. Live blocks (`vs.memstat`) are read between
top-level forms, so a form's own garbage is gone by then. The slab plateaus when the highest reading over rounds 14–23
is at most the highest over rounds 4–13 plus 5% (or 2,000 blocks). Nothing leaks when, after the atom is emptied, live
blocks are within 2,000 of the reading taken before the atom existed. The program's header holds the design.

**The known-gap report.** `scripts/known-gaps` prints `.unresolved-callees` by class, `.core-roster-unserved` by
verdict, `test/xfail/` by area and `.host-unserved` by host, each entry with its reason, and `--counts` prints the
totals. Every `test/xfail/` file names its gap on a `;; gaps:` line in its first 15 lines: the id its own header or its
area's README already cited (the 94 that had none were labeled 2026-12-08). MEASURED 2026-12-08, after that labeling:
`unresolved-callees=45 (GAP 1 HOST 42 INTRINSIC 2) · core-roster-unserved=59 (no-member 23 resolves 36) ·
test/xfail=130 files in 20 areas, 99 gap ids · host-unserved=98 (CARRIER 18 FAMILY 63 VERB 17) over 6 hosts`; before
it the same day, `… 30 gap ids …`. Before that: MEASURED 2026-12-04:
`unresolved-callees=48 (GAP 1 HOST 45 INTRINSIC 2) · core-roster-unserved=59 (no-member 23 resolves 36) ·
test-xfail=130 files in 20 areas, 30 gap ids` (after SIMD-LINK-1, below).

**Kept outside the tiers, run when their leg changes.** Each checks a leg the tiers do not build:

- `toolchain/cc-wasm-gate.vs`: R8's native front, built by clang.wasm and lld.wasm, for Linux and Windows. Run it when
  the cc-wasm toolchain or the launcher's C changes.
- `toolchain/check-go-caps.vs` and `toolchain/check-lpy-determinism.vs`: the Go and lpy sister legs. Run them when those
  legs change.
- The `vs build` project gates: `toolchain/check-examples.vs`, `check-project-paths.vs`, `check-link-latency.vs`,
  `check-build-lock.vs`, `check-build-gen-fresh.vs`, `check-caps-drift.vs`, `check-action-key-determinism.vs`. Run
  them when `vs build` for user projects or an example changes.

## Fixed 2026-12-04

The five reds measured when maintenance mode began, each fixed at its producer:

| check | the red | the fix |
| --- | --- | --- |
| `check-header-map` | R5: `vs_tcb_base` read as a region-0 address used unregistered at 12 sites of `mesh.vs`. | The three words are written by THE MESH LINK (`bake.vs`'s `mesh-global:` list), not region 0. The check now reads that list (R13): each name must be a link-written global of value 0, and it leaves the region-0 rules. |
| `check-lowering-surface` | `frame-slot-offset`/2 and `frame-count`/1 read as calls with no provider. | Both are emitter intrinsics (`jit_wasm.vs` `w5-intrinsic-callee?`), which provide themselves. The check reads that predicate, gated arities included (rule 3). |
| `check-mesh-hooks` | 20 value uses of `prog-h-*` rows in `core.vs`. | All 20 were `def` rows: values, read correctly through a link (MEASURED: the script's header names each row with its program and answer). The rule now reads fn rows only, and still refuses a planted fn row used as a value. |
| `check-dsl-backend-reuse` | NO-COPY: `gap-why?` copied `uni-frame-bytes?`'s read of `VS_UNI_FRAME`. QUALIFIED: `d-rung-scan16` named `call-arg` unqualified, and put its operands' IR nodes where their emitted forms belong. | `runtime_abi.vs` reads `VS_UNI_FRAME` once (`uni-frame-env-mode`, 3 = why) and `backend.vs`'s `gap-why?` asks it. `d-rung-scan16` emits each operand as a proven long, as its twin `w5-emit-rung-scan16` does. Landed in `d4bc65fed6d`. Its behaviour test cannot link (SIMD-LINK-1, below). |
| `check-packed-literals` | REFUSED: it read `GUEST_SWITCHES` from `vs-wasm-leg`, which no longer holds it. | It reads `scripts/mesh-fast`, and the core vars a corpus file sets with `rt-var-set!`. Re-pointed, it found three wrong words in `program_runtime.vs` (`nth`, `get` and `rt-supersede` spelled "hti", "log" and "rt-supersude") and a dead `char-subs` arm in `bw_is_subs`. Fixed in the port. Landed in `d4bc65fed6d`. |

Also measured, and fixed:

- `scan-reserved-names` could not compile its checker: requiring `vs.analyzer` compiles `analyzer.vs` from source, whose
  host-bound declares (`make-vector`) a user program cannot resolve. The checker now names
  `vs.analyzer/reserved-name-message` by its qualified name, and the call links to the builder's own analyzer. The
  scan then read 6 false refusals: four in a file that opens `(in-ns 'vs.core)`, and two special names a namespace
  excludes with `:refer-clojure :exclude`. The lister now reads both, as the analyzer does. CLEAN: 2,912 files, 68,871
  definitions, 0 refused.
- `check-artifact-freshness` assumed the nested `vs/` layout. It reads the layout from `git rev-parse --show-prefix`.
- `gate-battery` ran `check-import-dag` before `dsl-port-gate`, which writes the modules it reads. Gate 8 now runs
  first.
- The front's committed seed (`src/vs/main/front.wasm`, `.names`, `.sources`) was stale against `main.vs` and
  `build.vs`, so every fresh box rebuilt it before its first verb. Re-minted.
- The landing's first pair (`b1bb25f03f8d9968`, over the harvest `1b87bb71d34`) stopped at THE SPEED GATE: it trapped
  `out of bounds memory access` compiling `toolchain/speed-probe.vs`, in `vs.wasm.backend/d-idoor-test`. The harvest
  had re-minted that form with the shipped pair in a session without `jit_wasm.vs`, so `(jw/call-arg init 0)` took the
  emitter's by-name arm, which trusts a flat node (IRCall's args at +28). Its `init` comes from `jw/-vnth`, which
  answers the node as an INT32 box. MEASURED on the shipped pair: the same block is not a number, is one through
  `-vnth`, and its type key reads IRCall through the box, so the door's checks pass and the folded load reads the
  box's +28. `d-idoor-test` now opens the box first (`98f75a48d4c`); it is the backend's only `call-arg` operand that
  comes from `-vnth`. `test/vs/int_loop_door_test.vs` runs with the landing.
- Host smoke's first runs on the landed pair (`ce42d7d8ed8610d0`) found four producers that changes since 2026-11-23
  had left behind:
  - The Worker shim (`src/hosts/cloudflare/wasi.mjs`) and the page's main-thread runner (`src/term/hosts/browser/jspi.js`) had
    no `fd_pwrite`. `boot.vs` has imported it since `3314983067f` (2026-11-23, the mesh link's TCB patch). Without
    it, no module the builder emits could instantiate on workerd (`Import #6 "wasi_snapshot_preview1" "fd_pwrite":
    function import requires a callable`), and the sim's blob store answered 500 to every request. So `blob_io` and
    `fetch_on_miss` failed on wasmtime and Node, and every workerd driver failed. Neither host has a file system, so
    `fd_pwrite` answers BADF, as `fd_pread` does (`3042fe2d307`).
  - `test/hosts/progs/blob_io.vs` and `test/hosts/workerd/progs/blob_io_worker.vs` read their values with the
    byte-string API (`vs.base.net.bytes`). Since `99f3ed55453`, `string-blob` answers a binary. `.-length` of a binary
    takes the h.g `length` arm for a non-string receiver (`program_runtime.vs` `flen`), which traps on it. Both programs
    now require `vs.base.bin` (`7ed61525979`).
  - The browser driver started `e00a09069:term/hosts/browser/serve.py`, which `2712bdb7d22` deleted (`serve.vs` replaced it).
    It also read the program's lines from the page's file edge, which a vs.dom page does not offer (`dom.js` posts its
    Worker `file: false`). It now serves through `serve.vs` on the native launcher's host. It reads the lines from the
    page's console, where `dom.js` writes the program's stdout, and leaves out the page's own `[exit <code>]` report
    (`7ed61525979`, `20510e8d889`, `92790327fcf`).
  - The kit had three faults:
    - `hostlib.Proc.wait_line` waited its full timeout for every line after the output had ended.
    - The browser driver's Chromium glob missed Playwright's `chrome-linux64/` (`3042fe2d307`).
    - `blob_io` and `fetch_on_miss` started the store before compiling, so a failed compile left a workerd running
      (`b6075f5389f`).

### The tier-3 suite's reds

The suite leg at `35c8fc3e0f6` read 860 files: 606 PASS, 49 FAIL, 205 WALLED
([receipt](receipts/2026-12-04-maintenance/suite.txt)). Each red was re-derived on the shipped pair and fixed where
its cause lives. The language fixes landed in `320033857d2` (builder `fedb195d8906a697`, core `2c4ebb3c4e05e0f9`; its dev
image in `c372b977df6`). The 23 files they name read 20 PASS on the landing's run; with `reader_apply_tag`'s test fixed
and `dec_bigint` run again, 22 ([receipt](receipts/2026-12-04-maintenance/landing-tests.txt)).

**The runner.**

- 180 of the 205 walls were compiles stopped at the run's bound. `vs test` gave a file's compile `VS_TEST_TIMEOUT`, and
  `--jobs 3` on 4 CPUs ran up to twelve compile windows at once. A compile now has its own bound,
  `VS_TEST_COMPILE_TIMEOUT` (default 600), which a file's `;; vs-test-timeout:` marker raises (`src/vs/main/test.vs`,
  `scripts/vs-wasm-leg`), and each compile child gets its share of the CPUs (`516bfb584d9`).
- A compile that took THE SESSION (a file that defines or requires a macro) was reported with the session's prelude row
  (`V 5 0 858 … #'user/-vs-test-pass`) instead of its own error. The why-line now reads the session's `E` row or its
  missing `p.rec` first.
- A run timeout printed the suite's bound, not the bound the run had, for a file whose marker raised it.
- A REPL-mode file's native object was built inside the run's bound. It is built under the compile's.

**Fixed in the language** (`abf5d943108`, `df3532265f0`, `c13b7fbe968`, `1a087f20d48`; landed in `320033857d2`):

| file | the red | the fix |
| --- | --- | --- |
| `cljs/js_string_test` | `(.split "héllo=wörld" "=")` answered `["héll" "" "wörld"]`: js.String's `.indexOf` took the char route beside its byte `subs`. | `analyzer.vs`: the String dot-forms (`.indexOf`, `.lastIndexOf`, `.substring`, `.charAt`) count chars in a user namespace (D69, c6283) and bytes in a language one. |
| `fin_u8_sorted_by`, `gap_coll_c1_comparator_rows`, `gap_coll_c4_sorted_enumeration`, `gap_coll_sorted_semantics`, `mm_p2_value_words` | `(seq (sorted-map-by > 1 2 3 4))` threw a Keyword cast; `mm_p2_value_words` walled on `Cannot compare`. | `program_runtime.vs` `pitems` and `throwablep`: a sorted collection is no `java.util` shim, so its `:vs-type` is not probed. |
| `binding_lang_ns_refusal`, `mm_g1_box_table` | `(binding [clojure.core/inc dec] (inc 1))` answered 2: a bare core name was exempt from the refusal. | `program_runtime.vs` `bcheck`: past `:dynamic` and the image's own vars, a language var is refused; a bare `clojure.core` name with earmuffs, or `*1 *2 *3 *e`, binds (each is `^:dynamic`). |
| `vector_invoke` | `([10 20 30] 9)` answered nil. | `program_runtime.vs` `leg_W1`: a vector called on one argument is its bounds-checked `nth`, as `APersistentVector.invoke`. |
| `pkt_c1_format`, `up1_value_model` | `(format "%x" 10N)` answered `a`. | `core.vs` `prog-h-fmt-print`: `%d %o %x` refuse a BigInt, as the JDK does (`IllegalFormatConversionException`). The overlay's c6010 re-expects `:throws`. |
| `cap_test` | `(satisfies? cap/IWallClock c)` answered false for a record of another namespace. | `core.vs` `prog-h-proto-key`: a record (P1's fixed-layout struct) keys its protocol by its type. |
| `intrinsic_callee_drift` | `= not= identical? throw-error` were missing from the emitter's intrinsic list. | `jit_wasm.vs` `w5-intrinsic-callee?` names them. |
| `core_template_calls` | Seven `vs.core` functions that kept code calls were dropped from the core (`-c2-vector0`, `-c2-hash-set0`, `take-while`/2, `constantly`/1, `complement`/1, `frequencies`/1, `group-by`/2), so the shipped core carried each as an `unreachable` stub. | `toolchain/core-set.tsv` keeps them. |
| `reader_apply_tag` | A direct `#inst` application threw `#inst is not supported`. | `program_runtime.vs`: the `u.f3` leg row for `vs.reader/vs-apply-tag` bound ahead of `reader.vs`'s compiled member; the row and its `$vat` body are deleted. The test then read the arm's answer as a value. It is the reader's map form, and the test converts it as `read-string` does (`prog-h-misc-form-val`, `a71eeb3605d`). |
| `dec_bigint` | A macro handed `9223372036854775808` returned `9223372036854776000N`. | `core.vs` `prog-h-misc-form-val0`: the compiler's reading of an integer past a long reaches a macro as its BigInt, the value Clojure's reader gives. On the landing's run the file walled at its compile's bound; run again on the same pair it passed 41 of 41. The wall was not reproduced. |
| `up1_value_model` (`range-bigint-class`) | `(take 3 (range 0 (bigint "9999…9")))` built the whole range first and trapped. | `core.vs` `num-range`: lazy, 32 numbers a chunk, as `clojure.lang.Range`. |
| `macro_parity` | A macro calling a function the file defines twice stopped the session: `E 1 36 2 147 1809 25175 macro-parity-test/mp-ver`. | `boot.vs` and `program_runtime.vs` `rdroot`: THE SESSION loads such a def at its own form, as Clojure has loaded every earlier form, so the expansion reads its Var (`"x-v2"`). |
| `ks_enable_flip`, `ks_enable_fresh_box`, `ks_migration` | Each trapped `unaligned atomic` on the first wide box after `ks_enable`. | `program_runtime.vs` `bc_wide`: the wide table's publish word and slots go through `ks_atomic_load32` / `ks_atomic_cas32`, as `ks.vs` requires for an atomic word in an encrypted span. |
| `jit_nested_redef` | `(let [] (defn s2 [x] [x]) (defn s2 [x] [x x x]) (s2 1))` answered `[1]`. | Two parts. `program_runtime.vs` `lf_walk` (landed): a nested fn def whose name the unit defines twice is not hoisted under its public name; its body is lifted under a private one, its binding stays at its site and its calls go through the var, as a top-level one's (`lf_top`). The landed pair still read 3 passed, 1 failed: the reader-form def-index never counted an unsplit nested def (`dfs_skip_def`), so its name took no `rp:` mark and the arm never ran. Pass 1 now counts it (`77ef3b890cb`, records `a0ccf31d707`). On a probe pair (`c912e9b881515bc4`) the file passes 4 of 4, and four more shapes the landed pair answers wrongly read as Clojure's: such a def called from a fn literal, used as a value, recursing through its name, and a top-level def redefined by a nested one ([receipt](receipts/2026-12-04-maintenance/nested-redef-probe.txt)). It ships with the next landing. |

One build was lost (rule 22): the first landing run was refused at the harvest, `Unable to resolve symbol: rt-litkind in
this context`. The `dec_bigint` fix called two kernel rows from `core.vs` without `core.vs`'s `declare` rows for them;
its probe had called them qualified from a user program, so it did not exercise the corpus's own resolution. The declares
were added (`1a087f20d48`) and the same change list built again.

**Fixed in the tests.** Each cause was measured on the shipped pair; none of these was a product defect.

- THE WIDE TABLE (2026-11-22, `program_runtime.vs` `bc_wide`) boxes each integer of 4,096..65,535 once, into a
  permanent slot. Four tests counted those first boxes as their own:
  - `kcas_displaced_old`: the test's own run counter crossed 4,096. The `:equal` row grew 4,004 blocks with the
    counter and 2 without it.
  - The soak: its keys did. With keys under 4,096 it ends at 13,169 blocks against a base of 12,334, inside its 2,000.
    So "The soak leaks", which this file listed as Open, was the test.
  - `aset_retention`: its stored values started at 5,000. They start past 65,535.
  - `scope_per_form`'s drain: its epochs pass 4,096 before the first window, so both windows box the same count.
- The tally's toss flush is batched (2026-11-13): up to 1,024 zero-count blocks wait for the next flush, and a census
  read before it counts them as used. `fixed_layout_deftype` read 2,357 then 4,002 for the same arms back to back, and
  3,997 and 3,997 settled. `scope_per_form`'s windows read 401, 1,862 and 665 blocks for 1, 100 and 1,000 repetitions
  (no growth with repetitions) and its 0-repetition base after a drain. Both settle before each census.
- `retire_stride`: under THE TALLY a scope keeps every value handed out in it, so both swaps in the deftest's scope
  kept v1. Each swap runs in an iteration's scope.
- `lazy_throw_restore_race`: off the mesh a future runs when it is made, so the first spun 100,000,000 rounds for a
  gate only the second moves. The spin is capped off the mesh. NOT YET PASSING: the re-run on `fedb195d8906a697` gets past the spin and then
  walls, `No implementation of method: :-entry of protocol: #'eve.thread.future/IFuture found for class:
  clojure.lang.LazySeq` (the deftest passes `realized?` as a value to `every?`). Open; not traced.
- `memstat`: a 32-slot vector leaf is class 12's since the slot narrowed (3,200 B, 164 blocks measured), not class 14's.
- `meter_schedule`: the encoder writes `memory.grow` (`0x40`) itself since its kernel arms; the test asserted it absent. NOT YET SEEN PASSING: on `fedb195d8906a697` its run hits the suite's run
  bound under `--jobs 3`. Open until a run alone answers.
- `def_elision_world`: it calls `eval`, so its namespace is REPL mode. It goes from WALLED to FAIL 7/2, its two
  runtime bars (Open, below).
- Fifteen files expected what the language or Clojure had moved past: eight in `8d439024295` (CAS by identity, D75;
  char `indexOf`, D69; `Throwable.toString`; a `lazy-seq`'s body; the encoder's `call_indirect`, `meter_schedule` above
  among them), two in `4117f54f6e3` (string units after D69, text led by U+0001 after B1) and five in `f6d73618c59`.
  Five files the compiler refused, each refusal Clojure's own, were fixed in the test, and the `auto-par>>` checks
  retired with their macro (`adade5a069c`).

**The up1 smoke leg.** 21 rows of `test/up1-conformance/receipts/finish-11a577fe.tsv` expected a verdict for cases the
overlay excludes (`vendor/jolt-conformance-overlay/corpus.edn.d/exclusions.edn`, the 2026-10-26 dispositions, each
with its reason). They read `skip:overlay-excluded`.

## Open defects

Measured and not fixed in this change, each with the reason:

| defect | measured | why it is open |
| --- | --- | --- |
| `(fold-cache-arm! false)`, the 1-arity, RUN-TRIPs through a link | `RUN-TRIP form 1 fold-cache-arm!` for both `false` and `nil`; the 0-arity answers `{}`. First recorded 2026-12-01 in `test/vs/xf_chunk_test.vs`. | The 1-arity is not linked. Finding why is a link investigation, outside these checks. |
| A record's bytes depend on which files share its harvest session | Before the harvest `1b87bb71d34`, 87 backend records inlined `jw/call-arg`; re-minted by the same builder in a session that loaded `backend.vs`, `runtime_abi.vs` and the `program_runtime` port, none do. That builder's harvest made no inline across namespaces (0 of 667); the landing C harvest, which loaded `macros.vs` beside `analyzer.vs`, inlined `vs.macros` callees into `vs.analyzer` forms. | The harvest loads the stale files and the files its closure adds (`toolchain/session-start.vs` `harvest`); a fresh namespace's definitions are installed from records, which carry no source body to inline. Either rule — load every namespace a record inlines, or inline only inside a namespace — re-mints every record that inlines across one, so it is its own landing. The tier-3 `fixed-point` leg reads the difference. |
| The shipped builder does not reproduce 200 of the tree's records | The tier-3 `fixed-point` leg at `85c2ecaca01` ([receipt](receipts/2026-12-04-maintenance/fixed-point.txt)). The shipped builder minted the universe serially into a copy of `records/`, and its provenance check refused 200 outputs: `RECORDS-STALE` (same span and dependencies, different output), and no record was written. The compare reads `defs 19,009 · equal 18,809 · disagree 200`. The 200, by their records and `wasm-objdump -d` of their modules: 85 lose a cross-namespace inline the record has (the row above: 70 by the record's `inline` lines, 15 in `vs.wasm.encode` by its leaves); 16 change an inline inside their own namespace (`vs.core/-c2-get3` now inlines `vs.core/tuple-get`); 96 have the same leaves, inlines and code, and declare more locals (`vs.core/-atom?`: an i64 and an i32 that its minter of record, `ff7d2555`, did not declare); 3 compile to different code (`vs.core/prog-h-count-num`, `prog-h-lzcount`, `prog-h-xfc-ops`, against the builder of record `4e1d8887`). | 101 of the 200 are the session row above. The other 99 are records the provenance rule holds valid by their minters ("shown equivalent per file"), which the shipped builder does not reproduce byte for byte. Re-minting them is a records landing; whether 96 extra locals mean a codegen change since those minters, and whether the 3 code changes are, is that landing's first measurement. Until it lands, tier 3 reads RED here. |
| SIMD-LINK-1: a program whose `rt-scan16` sits in a rung cannot link | `test/xfail/jit-backend/scan16_rung_test.vs`: `bin/vs compile` exits 81 (`boot.vs` `die 81`, an opcode the link's body scan does not know) on `ce42d7d8ed8610d0` and on `001bb6370871757b` before it. `lk_scan` and `lk_kscan` decode no 0xfd prefix, and a rung's `rt-scan16` is a 16-byte vector scan written into the program's body, by either emitter. | Two fixes, each its own landing: the link's scans learn the prefix (and THE HOIST's keyed twin, which routes each memory-0 access through a keystream leg, needs a v128 leg), or the emitters call `rt-scan16` instead of inlining the scan in a program's frame. |
| Gate 10's LINK: a program that swaps an atom links nearly the whole core | `(ns hello) (println "hi")` links at 2,028,345 B against the 797,000 B bound (788,973 B when the bound was set, 2026-10-27), and carries 7,703 of the core's 7,711 functions. Red since at least 2026-11-29 (1,823,945 B, [w4d-gate-battery.log](w4d-drift-budgets/drift-tree/battery/w4d-gate-battery.log)). Re-derived on `ce42d7d8ed8610d0`: `(println "hi")` alone is 581,684 B; the `ns` form adds a call of `prog-h-ns-load!`, whose `prog-h-ns-assoc-in!` updates the namespace db through `prog-h-place-swap!`; and `(def a (atom 0)) (swap! a inc)` is 2,021,218 B, `reset!` 2,021,041 B. Over the linked module's direct calls, the swap path adds 43 functions to the plain program's 1,536; the rest are arms of the by-name dispatchers (`leg:utility.call-by-name-<n>`) that the link's arm-precise walk keeps. | Which value on the swap path makes the walk arm every dispatcher row is not yet found; the fix is that producer, in the walk or in the swap path, and is its own landing. The bound is not re-based. On landing #20's pair `84d843e7bb4b9a9b` (2026-12-17): hello 2,193,571 B (#19's pair: 2,168,805 B) over a core of 4,154,313 B and 9,123 functions (#19's: 3,750,212 B). A lead: the stage-4 pre-pass's `(identity x)` wrap reaches 882 records as a bare `identity` leaf, which a pair link routes through the by-name dispatcher (`boot.vs` `lk_disp_name`), so the builder and the core call `identity` by name at each of those sites. On landing #21's pair `3c962a81719309be` (2026-12-20): hello 2,195,194 B over a core of 4,165,343 B and 9,172 functions. |
| Gate 17 does not finish on bb | With bb at its pin and eve's smoke classpath fixed (eve `claude/admiring-bohr-x0n6ql`: `apps/aegis/src` was missing, so no aegis namespace loaded), ten of the smoke set's eleven namespaces pass: 49 tests, 687 assertions, 0 failures. In `eve.aegis.rsabssa-test` the adapter rows pass, and the two portable-client rows (`rfc9474-vector-portable-client`, `pbrsa-vector-portable-client`: `eve.net.bignum` in bb's interpreter) each run past their bound (`timeout 120`); the whole set walled under `timeout 600`. | Eve's own bb suite leaves this namespace out for the same reason (eve `doc/platform-support.md`). The fix is in eve: those two rows off bb's smoke set, or a portable bignum fast enough under bb. It is not made from this tree. Unbounded, the gate held the battery past its harness's limit with no row printed (pair `fedb195d8906a697`); it is bounded now (`CRYPTO_SMOKE_BOUND`, `7a01a736b60`) and fails as WALLED. 2026-12-16, on eve's main `068d85e1` (the merge of that branch): the smoke set no longer loads at all. bb 1.13.231 refuses `eve/flat/chunk.cljc:4217` at analysis, "Can't have 2 overloads with same arity": `deftype FlatMap` implements both `IMapSource`'s `-lookup [_ k nf]` and `ecore/ILookup`'s `-lookup [_ k nf]`, two protocols' methods on the JVM and one name's two 3-arity overloads to sci. The fix is in eve: one of the two methods renamed, or the bb branch implementing one. The same refusal on landing #20's battery (2026-12-17). On landing #21's battery (2026-12-20, bb 1.13.226, eve `068d85e`): the set loaded and ran through `eve.aegis.clsag-test` (ring 64 verified), then walled at its bound (`CRYPTO_SMOKE_BOUND`) in `eve.aegis.rsabssa-test`, the portable-client rows of the first paragraph ([receipt](receipts/landing-21-tier2-2026-12-20.txt)). |
| The prebuilt engine cannot compile a program whose chain defines a macro | Host smoke on `ce42d7d8ed8610d0` with the pinned linux-x86_64 engine as `bin/vs` unpacks it: `blob_io.vs` and `page_tier.vs` end `vs: session compile … produced no p.rec` and `vs-embed-native: no jar.path beside this executable` ([receipt](receipts/2026-12-04-maintenance/host-smoke-wasmtime-1.txt)). A program whose file or library chain holds a `defmacro` compiles in THE SESSION (`src/vs/main/build.vs` `macro-source?`), on vs-embed-native (`embedder`), which starts its resident emitter — a JVM hosting the module compiler — before its first request (`src/engine/aot/vs-embed-native.c` `toolchain_init`). `aot/build.c` writes `out/jar.path` and `out/modc/`; the prebuilt pack carries neither, and `toolchain/engine-prebuilt/fetch.sh` makes neither. With the two built by hand on this box (`out/vs-aot --jar`, then javac of `emit-c/spike/modc/*.java` and the Endive patch into `out/modc/`), the same compile passes and links `blob_io.wasm` at 7,847,871 B ([receipt](receipts/2026-12-04-maintenance/blob-io-compile.txt)). Its first run on a box also builds the dev image's native object and installs eve's served stream into the interpreter's IR cache; later compiles reuse both. | The fix is in the engine's install: the pack carrying `modc/` (the jar is `vs-aot --jar`'s), `fetch.sh` making both where a JDK is present, or a JVM-free emitter for new records (`docs/bazel-lanes/no-java-newprog/DESIGN.md`). Each changes the pack or its pin, so it is its own landing. Until then tier 2's box builds the two by hand (the tier table). On landing #21 (pair `3c962a81719309be`, 2026-12-20/21) the pack engine compiles a record natively when no emitter is beside it (`vs-embed-native.c` `toolchain_init`: `rec_tier_interp = 0`), and a record whose native object is cached loads natively even with the emitter there (`rec_add`: the interpreter tier takes only a miss). So a box that once compiled blob_io.vs without `modc/` dlopens one `module.so` per record ever after: 17,047 records of four LOAD segments each, past Linux's default `vm.max_map_count` 65,530, and the session refuses form 17,713 with `E 5 17713 … "error":"dlopen"` (QUIET_TRAPS hides the dlerror). With `modc/` built by hand the refusal is the same (`emitter ready`, 0 interp, 17,047 native hits); with `sysctl vm.max_map_count=262144` the same compile passes (rc 0, `blob_io.wasm` 34,695,838 B; [receipt](receipts/landing-21-tier2-2026-12-20.txt)). A user on the pack engine has no emitter, so every eve-reaching program meets this. The fix is the engine's: records loaded without a mapping each (one object for the bundle, or the interpreter tier without a JVM); it changes the engine key, so it is its own landing. |
| `timers_core.vs` under the wasmtime bridge runs out of memory | `vs-term --bridge` runs a program with THE INLINER's serve flags (`-C inlining=y`). `timers_core.vs` requires `vs.http-server`, whose `eve.http-server` keeps eve in the link: the module is 32,159,899 B and 108,756 functions (`fetch.vs`'s is 10,162). Compiling it with inlining, wasmtime reached 13,774,584 kB anonymous memory and the kernel killed it (this box's limit is 14,338,465,792 B), so the driver read no line: 14 of its 28 checks fail. Its stock-CLI half, no inlining, passes all 14 ([receipt](receipts/2026-12-04-maintenance/host-smoke-wasmtime-1.txt)). The same happened at `92790327fcf`, with anon-rss 13,799,008 kB ([receipt](receipts/2026-12-04-maintenance/host-smoke.txt)). | The producer is the link's size, the family of gate 10's row above: a program that serves HTTP links all of eve. The bridge's inlining flag only made the size fatal: since 2026-12-08 a bare `vs-term --bridge` run is one-shot and takes no inliner (THE INLINER's `run` row; `--serve` takes the `serve` row up to a 6,000,000 B module, `src/term/hosts/wasmtime/NOTES.md`), so this driver's run no longer compiles with it. Re-measured 2026-12-16 on landing #18's pair `db4409a6cbc846e7` (`scripts/host-smoke`, HS-RC=0): `wasmtime/timers_core_test.py` checks=28 pass=28 fail=0, so the out-of-memory no longer reproduces. The link's size stays the link investigation's landing (gate 10's row). |
| A record made by a small defn is built again where the view door used to read through it | `test/vs/view_door_test.vs`: 47 passed, 7 failed on `ce42d7d8ed8610d0`; each failing row is an allocation pin (`(:a (mk i))` 1,000 times: 2,009 allocations, bound 100); every value row passes. Bisected over landed pairs: 54 passed on `87094f05d35` (12-02), 47/7 on `070ac2e0671` (12-03 12:04), so the change is P1 record-struct (`f775a231e10`, 12-03 04:15): a record's constructor became `(let [s__ (rt-struct-alloc-t R--vs-shape tw lid 32)] (rt-struct-set-mut s__ 0 a) … s__)`, and the view door (`program_runtime.vs` `dvw_rec`) recognises only the old `(rt-typed-t M 1 w)` over a map literal. | To read `(:a r)` through the struct construction the door needs the field names, and the inlined constructor carries only slot indexes; the names live in the `R--vs-shape` def's `prog-h-rec-shape!` call. Either the macro writes the names where the door can read them, or the door reads the shape def's IR. Both change P1's construction or the door's contract, and P1's commit leaves its rulings open. Its own landing. |
| A call through a var with four or more args throws when the var's value is read as a value | `(apply #'g4 [1 2 3 4])`, `((deref #'g5) 1 2 3 4 5)`, `(map #'g4 [1] [2] [3] [4])`: `Wrong number of args (4) passed to a fn`; the same calls through `g4` itself, or `(let [f g4] (f 1 2 3 4))`, answer. `test/vs/jit_varcall_test.vs` 4 passed, 3 failed. `(#'g4 1 2 3 4)` written as a call answers (`$sv_callv` rewrites it by name). | A var miss mints the defn's value as a closure whose cid is its name leaf, and `$calln` (`program_runtime.vs`) gates every such closure out of the packed 4–8-arg road (`clo_core`), because a core fn value's one-param entry would take the pack as its argument. The link arms a packed entry for a program def's name (`boot.vs` `lk_pkarm`), but the runtime cannot tell the two closures apart at the call. The fix is in how a var miss mints the value (the def's row closure, as a symbol reference gets) or a mark the call can read: its own landing. |
| `with-redefs` of a defn with eight or more params does not reach its callers | `test/vs/with_redefs_caller_test.vs` 4 passed, 2 failed: `r9` and `r12` answer the original body; 1, 3, 4 params and the variadic row answer the redefinition (red at every arity when the file was written, 2026-10-31). A probe on `ce42d7d8ed8610d0`: 5, 6 and 7 params reach the caller, 8 does not. | Declared in `program_runtime.vs` (THE REDEFINITION PATH, `rp_wide`): a def with a fixed arm of eight or more params is not lifted, because a call through the var has no frame at eight arguments (`NCAL`, the code's own words), and the packed road it would take stops at eight (`$calln`, `lk_pkarm`'s counts 4–8). Lifting it needs that road widened toward Clojure's twenty, in the runtime and the link: its own landing. |
| A rest defn called through its var throws `2` inside one test file | `test/vs/var_call_arity_test.vs` 9 passed, 2 failed: `(#'r2 1 2 3)` and `(#'r2 1 2 3 4 5)` in the `var-call-rest-defn` deftest each throw the value `2`. The same call answers `[:r2 1 (2 3)]` as a top-level form of the same file, and every subset of the file passes: r2 with any one or two of its other defs and deftests (14 variants, probe receipts in the commit). Red on the landed pairs of 11-26 (`c34724fdb18`), 12-02 (`87094f05d35`) and 12-03 (`070ac2e0671`); older pairs cannot compile the file under today's prelude (`binary?` unresolved). | It depends on the whole file, not on one construct, which points at a table the unit fills (a lifted closure's row, a by-name arm) rather than at the var-call rewrite the file was written for. Finding which one needs the link's arm tables dumped for the failing and a passing variant; not done here. |
| `retire_parity`'s `a-reader-one-ring-behind` walls | The deftest holds a pin across `(dotimes [_ 262144] (kr.retire_epoch_inc))`. MEASURED on `ce42d7d8ed8610d0`, interpreter ([receipt](receipts/2026-12-04-maintenance/retire-parity-cliff.txt)): 262,144 increments unpinned run quickly, and so do the first 10,000 and the next 20,000 under a held pin; the next 40,000 take about 680 times as long as those 20,000. Past 65,535 each increment's result is a fresh box the flush cannot free under the test's own pin; once the zero queue passes half its cap (`TALLY_ZQ_CAP`/2 = 65,535), `tl_toss_flush_due`'s pressure arm runs the flush at every toss, each a walk of the whole queue. | The pin is the test's, but the cliff is the tally's: under a held pin every toss past CAP/2 re-walks a queue it cannot shrink. Not re-walking while the minimum safe epoch has not moved is a change to THE TALLY's flush, which `docs/memory-model.md` governs: its own landing. |
| `def_elision_world`'s two runtime bars | With its namespace in REPL mode (it calls `eval`), 7 passed, 2 failed: re-running the fold after `eval` adds at most one live block, and stays under its time bar ([receipt](receipts/2026-12-04-maintenance/def-elision-world.txt)). | The bars are the acceptance of L-ENGINE's F6 door serving the fold from the view on pair 3 (`valuescript@ebbdac9e7:bench/runs-2026-11-06/u2/u2.2-plan/lanes/L-HOOKFWD-REPORT.md`), never observed: under the REPL an `eval` compiles its form at run time. Whether the door is to be built or the bars retired is the F6 plan's question, not a test fix. |
| `splice_real_site`'s capture-def row | Passes on CP28 (`c34724fdb18`, 11-26), fails on Release 3 (`e2ef4c873d2`, 12-01); 2 passed, 1 failed. | Suspected from the source only: the keyed-state rewrite (`2f67551a76d`, first landed in CP33 `c8a335c05e6`) rebuilds every `reduce` root before the splice pass reads it (`analyzer.vs` 14158–14171, 12087–12092). The `VS_KSR=0` run and the bisect's last steps were not run. |
| `rung_param_arm`'s allocation rows | 8 passed, 3 failed on every landed pair tested (`69edad06a21`, `c34724fdb18`, `e2ef4c873d2`): the test's tracking around a closure call reads one block per iteration (`fill-u8` 95,905; two variants 50,002 and 50,001), while `m/lap!` around a later direct call of `fill-u8` reads about 12. | The two readings disagree on the same kernel counters: the first call against a later one, or a closure call against a direct one. The probe that separates them was not run. |
| A fn def nested in a `let` that reads one of the let's locals does not compile | `(let [k 5] (defn c1 [x] (+ x k)) (defn c1 [x] (* x k)) (c1 2))`: `G 2 NCAL probe-jnr/c1`, exit 77, on the landed pair `fedb195d8906a697` and on the probe pair beside it ([receipt](receipts/2026-12-04-maintenance/nested-redef-probe.txt)). Clojure answers 10. No suite file covers it; the nested-redef probe found it. | The gap is the call: the emitter could not serve the IRCall of `probe-jnr/c1` (`NCAL`). `program_runtime.vs` `lf_walk` leaves a def whose init reads a local where it is ("gaps as before", its note), so no program def of that name is hoisted for the call to link to. Why the call does not go through the var, as the redefinition road's calls do, was not traced: its own landing. |
| `u2_unroll_ns_test` does not pass on #17's, #18's or #19's pair | `bin/vs test test/vs/u2_unroll_ns_test.vs`: on `55fcc91c9ae8edbf` FAIL, 4 passed and 1 failed (`call-ver` answers 1); on `db4409a6cbc846e7` WALLED at the suite's per-file bound, `VS_TEST_TIMEOUT` (2026-12-16, run beside other jobs; not re-run alone); on landing #19's `a0388bd686e1352b` FAIL again, 4 passed and 1 failed (2026-12-16); on landing #20's `84d843e7bb4b9a9b` FAIL again, 4 passed and 1 failed (2026-12-17). A redefinition a macro writes does not reach a caller compiled between the two definitions. | Read from the source, unverified: under the `macros` posture THE INLINER stays on (`boot.vs` ~17799), and `defindex` counts reader forms only, so the caller keeps the first body. A fix must keep the session and the file mint answering alike; its first step is `call-ver`'s record on the pair and on a file mint. Its own landing. |
| In a session, a redefined form that calls an image member with four or more arguments throws `ArityException` | Measured by unit 3 on #18's dev image (`in/u3.md` on ts/mailbox, `f57af1210c`, with the repro `fl-arity.sh` and its rows): two arguments answer; a session definition calling a session definition with four answers. | Suspected from the rows only: the redefined form's call into the image takes the `invoke.d0`–`d3` road, which stops at three arguments. Not traced: its own landing. |
| A cost certificate can prove an allocation bound of 0 for a recursion that boxes its argument | Measured by unit 7 on its probe pair `8f583ced2c4e2f53` (ts/unit-7 `cc6e40182ee`, the unit 7 tree landing #19 carries; `in/u7.md` on ts/mailbox, `c341971ed31`): `(defn down3 [n] (if (< n 1) 0 (let [m (dec n)] (down3 m))))` gets a certificate that checks with bound 0, and `(down3 100000)` allocates 68,899 blocks (class 3: 34,464, all freed; class 5: 34,435). A `^:no-alloc` on it would be proved and false. It predates landing #19 and was not introduced by it. | A raw number passed as a call's argument is boxed at the callee's generic entry (one box per value past 65,535), and no rule charges it (U7 §2.4b lists it as unit 2's ground, not read). The fix is unit 7's, on ts/unit-7: a call charges `scope/box` for each argument that may be a raw number, in infer and check alike, with a deftest pinning `down3` refused. It changes every certificate whose definition passes a raw number to a call, so it is the next landing's. Fixed on ts/unit-7 `8b9dca7a614` (S7, U7 §2.4b) and rides #20: on unit 7's probe pair `539bb5c138da0107` (pmt5, 2026-12-16) `test/vs/u7_call_arg_box_test.vs` reads 16 passed, 0 failed (`down3`'s certificate is `cost none :recursion`, its measure past 0, a `^:no-alloc` copy refused), and gate 22 reads certified 13,261, absent 0, refused 0. |
| The performance scoreboard does not compile: `prim_rows.clj` exits 75 | `bin/vs run test/perf/scoreboard/prim_rows.clj 1` on landing #19's `a0388bd686e1352b` and on #18's `db4409a6cbc846e7`, measured by unit 7 (`in/u7.md` on ts/mailbox, `7e094e9b632`): the same 12 rows, then `vs.cost: scoreboard.prim-rows/double-add does not prove its claim balanced: any`, rc 75. Unit 7's `ae06058d92d` put `^:balanced` on all 34 rows before they proved; on unit 7's probe pair 8 of the 34 prove, 22 are refused `:any`, 2 `:no-bound` and 2 throw under eval. | Fixed on main `b937b8ffc88` (2026-12-16): unit 7's `74c698c596f` board, keeping only the claims that prove on pair `a0388bd686e1352b` (long-add, atom-swap, alloc-vec2, alloc-map2); `bin/vs bench` rc 0, answers 31/31, gate 22 GREEN. The other four (double-add, double-mul-add, double-cmp, vec-conj) prove with `8b9dca7a614`, a compiler change, and return with landing #20. My earlier line here said the whole fix had to wait for a landing; only those four claims do. ts/unit-7 carries them, and six more measured on unit 7's probe pair `0de2ab7cfb2f7f65` (pmt6, `d479939a960`: f1, fd, defn-call-long, defn-call-double, protocol-mono, record-new). On unit 7's probe pair `84d843e7bb4b9a9b` (pmt8, `96db8c89b67`), defn-call-long and protocol-mono prove on main `775cfae3270`'s new bodies, and four more prove: kw-eq, protocol-bi, str-concat, map-assoc. All fourteen ride #20. |
| A test's first run on a box can wall: the suite's run bound times the program's native build | `u3_effect_rows_test` on `a0388bd686e1352b`, measured by unit 3 alone on a 4-CPU box (`in/u3.md` on ts/mailbox, `86bc9b3e17`, its cold/warm table) with the suite's bound raised: warm and cold compile alike, but the cold run part is about 45 times the warm one. Cold, the run on the interpreter tier promotes and its background native build (513 C texts, 418 objects, a 27.8 MB module) runs inside the run bound, so the suite's `VS_TEST_TIMEOUT` walls a first run. `u1_live_test` walled at that bound on this release's first run here, beside the Linux pack. | `src/vs/main/test.vs` pre-builds a native module under the compile bound only for the vs-aot tier (test.vs:298). Fixed on ts/unit-3 `ed613d92888`: the pre-build runs on every tier, so a cold run is native from its start. `test.vs` is a front source, so the fix changes the packs and rides the next landing. |
| On landing #19's pair, a bundle with a type text past 10,216 B trips at `inst` (the harvest of `vs build`, and `vs run`'s incremental run) | Reproduced 2026-12-16 on `8a26d0e5f3d` (pair `a0388bd686e1352b`, wasmtime 45.0.1, a fresh bundle): one edited form in `src/vs/meter/schedule.vs`, `bin/vs build --jobs 2` → `VS-BUILD FAILED (kernel rc 0 · corpus rc 1)`, `session ended during inst 1`, `session.err` `RUN-TRIP form 0 throw … block 0000…0000 is a block by content`. The same with `VS_TYPES=0`: the bundle carries its type table either way. Unit 7 localized it (`in/u7.md` on ts/mailbox): `boot.vs` `ses_install` interns each type summary of tag 11 with `kernel/string_intern`, which has no size class past 10,216 payload bytes and answers -1; 32 of the bundle's 13,337 summaries are longer (up to 65,498 B; eve's chunk fns, `java.lang.Math` trig, `vs.analyzer/ty-instances`), and a synthetic entry installs at 10,216 B and trips at 10,217 B. #18's bundle (5.2 MB) held no text that long; landing #19's typed analyzer made them. A program that defines a macro runs (`bin/vs run`, rc 0) and builds no bundle; host smoke, the named tests and the pack's gates pass, so the user paths do not install it. | Fixed in this release for the trip (`218faa6c26d`, unit 7's text): a bundle leaves out of tag 11 each text the builder's install cannot hold (`src/vs/toolchain/session.vs` `type-limit`, `records.vs`, `toolchain/session-start.vs` and the three bundle sites of `src/vs/main/run.vs`), so the harvest and `vs run` answer: the one-form harvest passes (RECORDS-CHECK stale 0), and `bin/vs run` of unit 7's one-defn `longsum2.vs` (a ~20 KB summary; before the fix it tripped the same way) answers `f 2874624638389013988`. Open: callers of the 32 left-out summaries infer `[:any [:no-summary nm]]`, sound and less precise, until the install holds a long text (`leg!stext` in `boot.vs` and `program_runtime.vs`, ts/unit-7 `b32915a4f3a`), which changes the pair and rides landing #20; its builder's names then turn the limit off. On unit 7's probe pair pmt6 (`0de2ab7cfb2f7f65`, ts/unit-7 `b32915a4f3a`, 2026-12-16) `test/hosts/session/type_text_install.vs` reads 4 of 4 (texts of 10,216, 10,217 and 65,498 B and the tree's whole table, `eve.atom/jlog-checkpoint!` in it, install), where #19's pair reads 1 of 4. |
| Gate 16 (`check-scaling`) refuses every program: `SCALING: FAIL transform` | Measured 2026-12-17 on landing #20's pair `84d843e7bb4b9a9b` (tree `41f42cafa21`). `toolchain/wasm-threads/transform.py` exits 3: "the program's corpus inlined 4 mesh hook(s) into their callers". Nothing is inlined. In `wasm2wat` of `test/perf/scaling_fold.vs`'s module, the caller `vs.core/prog-h-vfuture-deref-slot` (funcs 7276 and 7277) calls `vs.core/prog-h-vfuture-slot-poll` at func 10573. But the names file lists that hook twice, 10573 and 10574. 10574 is the record's `typed 0 any>long` entry, a bare `unreachable` stub of type `(result i32 i64)` that nothing calls. `find_func` takes the highest index as the live definition (its rule for a member-replaced row), so it reads the typed entry: the check misfires, and a forced rewire (`VS_MESH_ALLOW_INLINED_HOOKS=1`) would rewire the stub. The same holds with `VS_TYPES=0`, because the typed entries are in the core's records. Landing #19's records carry them too (`typed` lines in `records/vs.core/prog-h-vfuture-slot-poll/record` at `775cfae3270`), so the gate has been red since then. It read PASS on #19's and #20's first battery runs only because the script ran `vs` from PATH, which on the build box was another checkout of 2026-12-12 (`3298335813a`) with no typed entries. | The PATH half is fixed in landing #20's pin commit: `scripts/check-scaling` runs `$VS/bin/vs`. The producer is `find_func`, which must not read a typed entry as the live definition. Fixed in landing #21 (`transform.py` `note_typed_instances`): a typed instance answers two values, the tag and the result's valtype (`src/vs/jit/runtime_abi.vs`, THE INSTANCES), and every def entry and leg answers one, so the names lookups leave out each function of two results. Re-derived first on #21's pair `3c962a81719309be`: the transform exited 3 on the same four hooks (`prog-h-vfuture-slot-poll` at 10612 `(result i32)` and its instance at 10613 `(result i32 i64)`); the module's 763 two-result functions are all under names listed twice. With the fix the transform writes `sf.threads.wasm` (rc 0). `toolchain/` is in the pack's source key, so it rides #21's packs. The gate then read `FAIL mesh trap ()`: a phantom, the mesh host's `wasmtime` Python package absent from the box (vs-mesh's stderr says so; installed, the mesh answers the serial checksum 20003035), and `check-scaling` now exits 2 for it. At 100k rows two runs then read 1.63 and 1.46: the fold is 5.5x faster than when the invariant was set (its serial time is in the [receipt](receipts/landing-21-tier2-2026-12-20.txt)), so the mesh's fixed start was timed; at 500k 2.12, at 1M 2.42, and the row's default is 500k. The gate reads PASS at ratio 1.92 (min 1.6; rows 500000, best of 3, load 0.37; the SCALING line is in the [receipt](receipts/landing-21-tier2-2026-12-20.txt)). |

`build/census.edn` (the Wave 0 build-step census) named 9 files deleted since it was written. Regenerated by
`toolchain/build-census.vs` at `642c9e2a983`: 258 steps, those 9 gone and 76 files added since its last base in;
`bazel.lock.edn` was rewritten over it: `bin/vs run toolchain/build-lock.vs write /`, then `verify /` (PASS). A
program run by `vs run` sees the working directory at `/` (the RUN CONTRACT), so its root is `/`, not `.`.

## Retired 2026-12-04

Each is cited at the last commit that has it; `git show <commit>:<path>` reads it.

| retired | what it held | why it is gone |
| --- | --- | --- |
| `8ad17c601:scripts/check-wasm-ratchet` | no JavaScript under `src/vs`, no `__vs_*` bridge | a JS-elimination ratchet; the port it held is finished |
| `8ad17c601:scripts/check-js` | where JavaScript may live in the tree | a JS-elimination ratchet; what remains is the host wrappers, bench harnesses and browser tests |
| `8ad17c601:toolchain/check-retired.vs`, `8ad17c601:.vs-retired-surfaces` | retired JS surfaces stay retired | a JS-elimination ratchet |
| `8ad17c601:.js-census-baseline` | nothing (no reader since 2026-10-19) | dead file |
| `8ad17c601:scripts/check-tl04-mapping`, `8ad17c601:test/test-ledger/tl-04f-mapping.sh`, `8ad17c601:test/test-ledger/tl-04-mapping.tsv` | VSv1 → VSv2 test mapping | a port campaign's one-shot |
| `8ad17c601:scripts/gap-scoreboard` and its fixture | the port-gap-closure scoreboard | a port campaign's one-shot |
| `8ad17c601:scripts/check-mesh-link` | one landing's verification | it says it runs once |
| `8ad17c601:toolchain/vs1-freeze-check.vs` | the VS1 frozen pair | the pair was deleted 2026-10-31 |
| `8ad17c601:toolchain/w6-gate.vs`, `8ad17c601:toolchain/check-key-table.vs` | Wave 6's gate filing; Wave 3's key-equality proof | campaign one-shots |
| `bdf6185b5:scripts/check-lang-marker` | every `vs.`/`clojure.`/`js.`/… namespace carries `{:vs/lang true}` | the marker's migration census (L10 C4). The marker is the whole rule and the name decides nothing (`docs/semantics.md`), so a `clojure.*` namespace without it is a user namespace by design: the census read 173 such files, and 43 marked files outside the prefixes, as defects |
| `bdf6185b5:scripts/check-suite-hygiene` | no red-by-design marker under `test/`; a green receipt; a `;; gaps:` header on every test-xfail file and every test file added since the L16 audit | the header clauses fed the gap scoreboard, retired above, and their base is an atom.broker commit (`f3ce8ab3c`) this repository does not hold (978 of 1,083 test files carry no header). The marker clause grepped prose: 20 comment lines, path arguments and JS tests. The promise it guarded, a green discovered suite, is the suite run itself: `vs test --rebank` writes the receipt only from a green run (tier 3) |
| `ebbdac9e7:specs/` | lane plans, probe notes, the fold-fix and race-nk probe pairs, the museum's README | a lane's notes; its live inputs moved (the sister probes to `test/hosts/sister/probes/`, the lpy build kit to `src/hosts/lpy/`, the museum's README to `test/perf/museum/`) |
| `ebbdac9e7:lanes/` | per-lane plans and reports | a lane's notes; the CAS stand-in rules_vs reads moved to `bazel/cas-standin/` |
| `ebbdac9e7:bench/` | dated bench runs and their binaries; the museum | dated runs; the museum moved to `test/perf/museum/`, today's maintenance receipts to `docs/receipts/2026-12-04-maintenance/`, and `toolchain/prices.tsv` cites the older receipts pinned (`valuescript@ebbdac9e7:…`, which `scripts/check-prices` opens) |
| `ebbdac9e7:spike/` (but `chicory-selfhost`) | `atom-domain`, `l24`, `native-snap`, `no-java-modc`; `endive-jit-teavm` | spikes; the native engine (`chicory-selfhost`) moved to `src/engine/`, `endive-jit-teavm` (the engine's `vs_module_test` reads it) to `src/engine/endive-jit-teavm/`, the atom-domain spike the mesh tests import to `toolchain/wasm-threads/tests/atom-domain/` |
| `ebbdac9e7:tools/` | the caps constructor gate's CLI and file list | moved to `toolchain/caps-ctor-check.vs` and `toolchain/caps-ctor-src-files.txt` |
| `ebbdac9e7:test-browser/`, `ebbdac9e7:test-cljs-thread/` | the JavaScript-era browser and cljs-thread harnesses | no runner reads them |
| `ebbdac9e7:STATUS.md`, `ebbdac9e7:CENSUS.md`, `ebbdac9e7:RETRO.md`, `ebbdac9e7:.vscode/`, `ebbdac9e7:.github/workflows/no-java-newprog.yml` | campaign status pages, editor settings, a lane's workflow over the deleted spikes | campaign one-shots |

The same landing moved the rest of the top level under `src/`, `test/`, `toolchain/` and `docs/` (`README.md` §Layout):
`inspect/ veil/ term/ repl/ hosts/ cohost-boot/` → `src/inspect/ src/edit/ src/term/ src/repl/ src/hosts/
src/hosts/cohost-boot/`; `spike/chicory-selfhost/` → `src/engine/`; `wasm-threads/` → `toolchain/wasm-threads/`;
`ex/` → `docs/examples/`; `test-xfail/ test-hosts/ test-kernels/ test-fixtures/` → `test/xfail/ test/hosts/
test/kernels/ test/fixtures/`; `PERF-SCOREBOARD.md` → `docs/`. A line of a `.vs-test-fixtures` may now name a
directory, which `vs test` walks past (`test/.vs-test-fixtures`: `xfail hosts kernels`), so the default suite is the
same 860 files. `bazel.vs.edn`'s `:paths` names `src/`'s namespace roots, since `src/` now also holds programs whose
namespaces repeat a library's (`src/edit/src/veil/` and `src/veil/`). The engine's source key moved with the tree:
main needs `engine-prebuilt` packs of the new tree before the pre-push `check-pin` passes.
