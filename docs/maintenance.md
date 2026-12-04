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
| `check-lowering-surface` | Every runtime row a compiler lowering can emit exists at the arity it is emitted at; an emitter intrinsic (`w5-intrinsic-callee?`) is its own provider. |
| `check-mesh-hooks` | The hooks the mesh's thread transform rewires by name are defined after every caller, and no `prog-h-*` fn row is named as a value. A `def` row is a value and is read through a link like any def. |
| `check-packed-literals` | Every name the kernel ports build from integers spells a name that exists, including the core vars a corpus file sets with `rt-var-set!`. |
| `check-dsl-backend-reuse` | The IR → wasm-DSL backend reuses the emitter's analysis by qualified name and copies none of it. |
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

**The soak.** Four futures swap one atom holding a map of at most 512 keys, 6,000 swaps a round, for 24 rounds.
Every swap supersedes a root and its path, and a lost CAS rebuilds. Live blocks (`vs.memstat`) are read between
top-level forms, so a form's own garbage is gone by then. The slab plateaus when the highest reading over rounds 14–23
is at most the highest over rounds 4–13 plus 5% (or 2,000 blocks). Nothing leaks when, after the atom is emptied, live
blocks are within 2,000 of the reading taken before the atom existed. The program's header holds the design.

**The known-gap report.** `scripts/known-gaps` prints `.unresolved-callees` by class, `.core-roster-unserved` by
verdict and `test/xfail/` by area, each entry with its reason, and `--counts` prints the totals. MEASURED 2026-12-04:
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

## Open defects

Measured and not fixed in this change, each with the reason:

| defect | measured | why it is open |
| --- | --- | --- |
| `(fold-cache-arm! false)`, the 1-arity, RUN-TRIPs through a link | `RUN-TRIP form 1 fold-cache-arm!` for both `false` and `nil`; the 0-arity answers `{}`. First recorded 2026-12-01 in `test/vs/xf_chunk_test.vs`. | The 1-arity is not linked. Finding why is a link investigation, outside these checks. |
| A record's bytes depend on which files share its harvest session | Before the harvest `1b87bb71d34`, 87 backend records inlined `jw/call-arg`; re-minted by the same builder in a session that loaded `backend.vs`, `runtime_abi.vs` and the `program_runtime` port, none do. That builder's harvest made no inline across namespaces (0 of 667); the landing C harvest, which loaded `macros.vs` beside `analyzer.vs`, inlined `vs.macros` callees into `vs.analyzer` forms. | The harvest loads the stale files and the files its closure adds (`toolchain/session-start.vs` `harvest`); a fresh namespace's definitions are installed from records, which carry no source body to inline. Either rule — load every namespace a record inlines, or inline only inside a namespace — re-mints every record that inlines across one, so it is its own landing. The tier-3 `fixed-point` leg reads the difference. |
| The shipped builder does not reproduce 200 of the tree's records | The tier-3 `fixed-point` leg at `85c2ecaca01` ([receipt](receipts/2026-12-04-maintenance/fixed-point.txt)). The shipped builder minted the universe serially into a copy of `records/`, and its provenance check refused 200 outputs: `RECORDS-STALE` (same span and dependencies, different output), and no record was written. The compare reads `defs 19,009 · equal 18,809 · disagree 200`. The 200, by their records and `wasm-objdump -d` of their modules: 85 lose a cross-namespace inline the record has (the row above: 70 by the record's `inline` lines, 15 in `vs.wasm.encode` by its leaves); 16 change an inline inside their own namespace (`vs.core/-c2-get3` now inlines `vs.core/tuple-get`); 96 have the same leaves, inlines and code, and declare more locals (`vs.core/-atom?`: an i64 and an i32 that its minter of record, `ff7d2555`, did not declare); 3 compile to different code (`vs.core/prog-h-count-num`, `prog-h-lzcount`, `prog-h-xfc-ops`, against the builder of record `4e1d8887`). | 101 of the 200 are the session row above. The other 99 are records the provenance rule holds valid by their minters ("shown equivalent per file"), which the shipped builder does not reproduce byte for byte. Re-minting them is a records landing; whether 96 extra locals mean a codegen change since those minters, and whether the 3 code changes are, is that landing's first measurement. Until it lands, tier 3 reads RED here. |
| SIMD-LINK-1: a program whose `rt-scan16` sits in a rung cannot link | `test/xfail/jit-backend/scan16_rung_test.vs`: `bin/vs compile` exits 81 (`boot.vs` `die 81`, an opcode the link's body scan does not know) on `ce42d7d8ed8610d0` and on `001bb6370871757b` before it. `lk_scan` and `lk_kscan` decode no 0xfd prefix, and a rung's `rt-scan16` is a 16-byte vector scan written into the program's body, by either emitter. | Two fixes, each its own landing: the link's scans learn the prefix (and THE HOIST's keyed twin, which routes each memory-0 access through a keystream leg, needs a v128 leg), or the emitters call `rt-scan16` instead of inlining the scan in a program's frame. |
| Gate 10's LINK: a program that swaps an atom links nearly the whole core | `(ns hello) (println "hi")` links at 2,028,345 B against the 797,000 B bound (788,973 B when the bound was set, 2026-10-27), and carries 7,703 of the core's 7,711 functions. Red since at least 2026-11-29 (1,823,945 B, [w4d-gate-battery.log](w4d-drift-budgets/drift-tree/battery/w4d-gate-battery.log)). Re-derived on `ce42d7d8ed8610d0`: `(println "hi")` alone is 581,684 B; the `ns` form adds a call of `prog-h-ns-load!`, whose `prog-h-ns-assoc-in!` updates the namespace db through `prog-h-place-swap!`; and `(def a (atom 0)) (swap! a inc)` is 2,021,218 B, `reset!` 2,021,041 B. Over the linked module's direct calls, the swap path adds 43 functions to the plain program's 1,536; the rest are arms of the by-name dispatchers (`leg:utility.call-by-name-<n>`) that the link's arm-precise walk keeps. | Which value on the swap path makes the walk arm every dispatcher row is not yet found; the fix is that producer, in the walk or in the swap path, and is its own landing. The bound is not re-based. A lead: the stage-4 pre-pass's `(identity x)` wrap reaches 882 records as a bare `identity` leaf, which a pair link routes through the by-name dispatcher (`boot.vs` `lk_disp_name`), so the builder and the core call `identity` by name at each of those sites. |
| Gate 17 does not finish on bb | With bb at its pin and eve's smoke classpath fixed (eve `claude/admiring-bohr-x0n6ql`: `apps/aegis/src` was missing, so no aegis namespace loaded), ten of the smoke set's eleven namespaces pass: 49 tests, 687 assertions, 0 failures. In `eve.aegis.rsabssa-test` the adapter rows pass, and the two portable-client rows (`rfc9474-vector-portable-client`, `pbrsa-vector-portable-client`: `eve.net.bignum` in bb's interpreter) each run past their bound (`timeout 120`); the whole set walled under `timeout 600`. | Eve's own bb suite leaves this namespace out for the same reason (eve `doc/platform-support.md`). The fix is in eve: those two rows off bb's smoke set, or a portable bignum fast enough under bb. It is not made from this tree. |
| The prebuilt engine cannot compile a program whose chain defines a macro | Host smoke on `ce42d7d8ed8610d0` with the pinned linux-x86_64 engine as `bin/vs` unpacks it: `blob_io.vs` and `page_tier.vs` end `vs: session compile … produced no p.rec` and `vs-embed-native: no jar.path beside this executable` ([receipt](receipts/2026-12-04-maintenance/host-smoke-wasmtime-1.txt)). A program whose file or library chain holds a `defmacro` compiles in THE SESSION (`src/vs/main/build.vs` `macro-source?`), on vs-embed-native (`embedder`), which starts its resident emitter — a JVM hosting the module compiler — before its first request (`src/engine/aot/vs-embed-native.c` `toolchain_init`). `aot/build.c` writes `out/jar.path` and `out/modc/`; the prebuilt pack carries neither, and `toolchain/engine-prebuilt/fetch.sh` makes neither. With the two built by hand on this box (`out/vs-aot --jar`, then javac of `emit-c/spike/modc/*.java` and the Endive patch into `out/modc/`), the same compile passes and links `blob_io.wasm` at 7,847,871 B ([receipt](receipts/2026-12-04-maintenance/blob-io-compile.txt)). Its first run on a box also builds the dev image's native object and installs eve's served stream into the interpreter's IR cache; later compiles reuse both. | The fix is in the engine's install: the pack carrying `modc/` (the jar is `vs-aot --jar`'s), `fetch.sh` making both where a JDK is present, or a JVM-free emitter for new records (`docs/bazel-lanes/no-java-newprog/DESIGN.md`). Each changes the pack or its pin, so it is its own landing. Until then tier 2's box builds the two by hand (the tier table). |
| `timers_core.vs` under the wasmtime bridge runs out of memory | `vs-term --bridge` runs a program with THE INLINER's serve flags (`-C inlining=y`). `timers_core.vs` requires `vs.http-server`, whose `eve.http-server` keeps eve in the link: the module is 32,159,899 B and 108,756 functions (`fetch.vs`'s is 10,162). Compiling it with inlining, wasmtime reached 13,774,584 kB anonymous memory and the kernel killed it (this box's limit is 14,338,465,792 B), so the driver read no line: 14 of its 28 checks fail. Its stock-CLI half, no inlining, passes all 14 ([receipt](receipts/2026-12-04-maintenance/host-smoke-wasmtime-1.txt)). The same happened at `92790327fcf`, with anon-rss 13,799,008 kB ([receipt](receipts/2026-12-04-maintenance/host-smoke.txt)). | The producer is the link's size, the family of gate 10's row above: a program that serves HTTP links all of eve. The bridge's inlining flag only makes the size fatal. It is the link investigation's landing. |
| eve's VS codec plugs answer byte arrays, so `eve.net.codec` matches no CID | Host smoke at `92790327fcf` ([receipt](receipts/2026-12-04-maintenance/host-smoke.txt)): `page_tier.vs`'s second run (`fetch_on_miss`, on wasmtime and Node) ends `Blob fetch failed: d1d0d0d0d0d0d0d0... -> 404`, after 287 GETs for 78 blobs. A probe with no network, over the 300-entry map's own encoding, shows the cause: for 74 of its 78 blocks, `eve.net.codec/child-keys` names keys that are not in the encoding. Each of those blocks is an inline INT32 band: the CID `d1d0…d4`, then the value. `vendor/eve/adapters/encoding/vs/src/eve/encoding.vs` (`6ac10c72cff`, U1b step 3) answers `hex->bytes` and `b64->bytes` as byte arrays of signed bytes. It also hands `bytes->b64`'s vector to `binary` as one piece. That file is a local edit: upstream eve's four slots are nil, and the commit says its runtime check waited on a mint. eve.net.bytes's contract is a byte vector of 0..255, held byte for byte to its portable reference. So `(= (subvec band 0 16) INT32-CID)` is false for every scalar band. | The fix is written and small: the two decoders build vectors, and the encoder takes `(apply binary b)`. But a change under `vendor/eve/` must land with a re-mint of eve's records (`docs/build.md`), and that mint is refused (next row). |
| eve's records cannot be re-minted on the shipped pair | `vs build eve-mint` on the shipped pair's dev image (`ce42d7d8ed8610d0`), carrying only the codec fix: `eve-mint: session rc 134 · V 4358 · E 43`, then `REFUSED (E rows)`, and no record is written ([receipt](receipts/2026-12-04-maintenance/eve-mint-refused.txt)). The 43 rows fall in eleven sources, and none is the edited one. 19 read `vs.core/eve-hamt-empty`; the first of these is eve.rseq's `ns` form, which carries `:refer-clojure :exclude`. The other 24 read `Unable to resolve symbol` for a type or constructor eve defines (`EveVector`, `->TransientEveHashMap`, `EveList`, `MmapAtom`, `->Future`, …). eve's records were minted by `4e1d888718e303f1` (3,497 records) and `f7a16406d0478f27` (29); the shipped pair has minted none. `vs.core/eve-hamt-empty` is a HOST row of `.unresolved-callees`: the builder binds it to a stub that throws by name, and three forms of `rseq.cljc` and `vec.cljc` reach it when they are minted. | Every change under `vendor/eve/` waits on this mint, the codec fix above included. The producer is whatever makes those forms reach `eve-hamt-empty`, or fail to resolve `->TransientEveVector`, on this pair. This landing's host smoke found it; it was not traced further here. |
| The soak leaks | Under plain wasmtime, 24 rounds: live blocks climb about 1,530 a round for 9 rounds, then about 35 a round; emptying the atom gives back almost nothing (12,343 → 25,166). Five variants give the same curve: serial instead of futures, no vector or string, boxed longs, unboxed longs, a constant keyword. So it is the `swap!`/`assoc`/`dissoc` path, not the values. On the mesh (`bin/vs run`, the tier-3 leg) the same: the plateau holds (late 57,598, early 57,969), and the end is 25,012 blocks over base ([receipt](receipts/2026-12-04-maintenance/soak.txt)). The end reading is not reclamation in flight. A probe ran the churn for 6 rounds, emptied the atom, then ran 10 forms of scratch swaps, through which the epoch advanced and the tally's flush ran 6 times. Emptying the atom gave back 60 blocks of the 15,620 over base, and the flushes after it gave back none ([receipt](receipts/2026-12-04-maintenance/settle.txt)). | Whether these are retained blocks or blocks an allocator cache holds and `vs.memstat` counts as live is not determined. It needs a memory-model investigation (`docs/memory-model.md`) with its own landing. The soak's thresholds stay as designed, so tier 3 reads RED until it is fixed. |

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
