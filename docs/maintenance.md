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
| 2 | every landing (the shipped pair changes) | the pinned toolchain (`toolchain/pins.tsv`: wasmtime 45.0.1, wabt 1.0.39) | by hand today; `scripts/gate-battery` runs a subset |
| 3 | periodically, on the box | the toolchain, and minutes to hours | not wired yet (see [Next](#next)) |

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

The checks run in parallel. The tier takes 6.7 s on this box; the slowest check is `check-compiler-lints`, at about
4.5 s.

| check | the rule |
| --- | --- |
| `check-refs` | Every relative markdown link in a tracked `.md` file names a file in the tree. In the entry documents, every backticked root-anchored path exists, or is a build output that git ignores. The agent and hook config names real files. A path in another repository is written qualified (`eve:src/…`, `atom.broker@<commit>:…`) and is not read. |
| `check-tree-hygiene` | Build outputs (`.wasm .names .symtab .so …`) are tracked only in their named homes: the records tree, the shipped pair and seeds, the fixtures, and 14 dated bench-run files. |
| `check-pins` | A pinned tool on PATH reports its pin. An absent tool is printed, not failed. Every version literal in the tooling and the entry docs equals the pin. A line that carries a date is a measurement and keeps its version. |
| `check-prices` | `toolchain/prices.tsv` is well formed and every row has a receipt. A receipt left in atom.broker at the split is cited pinned: `atom.broker@<commit>:<path>`. `docs/procedure.md` writes durations only as `[price:<leg>]`. |
| `check-imports` | The shipped builder and core import `wasi_snapshot_preview1` and nothing else. The bytes, the manifests and `docs/abi.md` agree. |
| `check-intern-table`, `check-core-roster`, `check-member-arity`, `check-compiler-lints`, `check-extcid-consts`, `check-keep-list`, `check-dsl-one-definition`, `check-symbol-fence`, `check-js-roster` | The compiler's static invariants. Each script's header states its rule. |

## Tier 2 — at a landing

These checks need wasmtime or wabt, or they compile with the shipped builder.

| check | the promise or invariant |
| --- | --- |
| `check-abi` | The shipped artifact exports `memory` and `_start` and carries no custom section. Its table is not a probe's. |
| `check-artifact-freshness` | The shipped wasm is the build of the current sources. |
| `check-import-dag`, `dsl-port-gate` | The kernel's imports keep their layers. Each module stays inside the pinned wabt and wasmtime. `dsl-port-gate` produces the modules that `check-import-dag` reads. |
| `kernel-module-build --check` | Each standalone kernel module with a committed artifact is byte-identical to a fresh build from its source. |
| `check-core-minimal`, `check-unresolved-callees`, `check-alloc-surface`, `scan-reserved-names` | The shipped core and builder: no compiler members in the core; only the declared stub-bound callees; the allocation surface; reserved names. |
| `check-header-map`, `check-lowering-surface`, `check-mesh-hooks`, `check-packed-literals`, `check-dsl-backend-reuse` | Python only, but each is RED today (see [Open reds](#open-reds)). Each one moves to tier 1 when it is green. |
| `toolchain/fixed-point`, `toolchain/speed-gate`, `check-scaling`, `toolchain/check-link-latency.vs` | The compiler rebuilds itself to the same pair, and there is no speed, scaling or link-latency regression. |
| `toolchain/check-examples.vs`, `toolchain/check-project-paths.vs`, `check-crypto-smoke` | Every example README runs as written, and `deps.edn :paths` work. The claim evaluator, ring signatures and blind ballots refuse forgeries. |
| `toolchain/check-build-twice.vs`, `check-build-lock.vs`, `check-build-gen-fresh.vs`, `check-caps-drift.vs`, `check-action-key-determinism.vs` | `vs build` for user projects is deterministic. |
| `check-suite-hygiene` | The suite's hygiene. It needs history back to its base commit (`f3ce8ab3c`), which a shallow clone lacks. |

Build steps, not drift checks, so they stay where they are:

- `toolchain/kernel-census` and `toolchain/kernel-encode-parity`: `vs build` calls both itself.
- `toolchain/price-guard`: stops a build leg that runs past 2× its ledger price.
- The records check: `vs build` ends `stale 0 · doubled 0`.

## Open reds

Measured 2026-12-04 on `claude/admiring-bohr-x0n6ql` (base `8ad17c601`), with python3 3.13 and no wasmtime on the
box. All five are corpus or tool edits, so each one reaches the shipped pair through a landing (`docs/procedure.md`
§3). None was fixed in the change that wrote this file.

| check (command) | finding |
| --- | --- |
| `bash scripts/check-header-map` | R5: `vs_tcb_base` is a region-0 address used unregistered at `mesh.vs:134` … `:459` (12 sites). |
| `python3 -I scripts/check-lowering-surface` | 1 failing name. `vs.ThreadUnsafePscr/deopt` and `/promote` are dead sites with no export, reported for when a lowering reaches them. |
| `python3 -I scripts/check-mesh-hooks` | `core.vs` names `prog-h-*` rows as fn values: `prog-h-fold-deopt-mark`, `prog-h-fold-cache`, `prog-h-c9-lim52`, `prog-h-c9-nlim52` and `prog-h-vsum-floor` (lines 18551-19650). Through a link, each is a nil fn. |
| `python3 -I scripts/check-dsl-backend-reuse` | NO-COPY: `gap-why?` is a copy of `uni-frame-bytes?`. QUALIFIED: `d-rung-scan16` names `jw/call-arg` without its namespace. |
| `python3 -I scripts/check-packed-literals` | REFUSED: `vs-wasm-leg` no longer has the `GUEST_SWITCHES=( … )` array the check reads. This is tool drift; the check needs its reader re-pointed. |

Also measured, and fixed in the same change:

- `check-imports` read no `| imports |` row, because a formatter had padded the cell. Fixing the reader showed that
  the shipped pair imports 22 WASI functions (`fd_pwrite`, from THE MESH LINK's TCB patch) while `docs/abi.md` said
  21. The contract row now says 22.
- `check-prices` died standalone, reading `../CLAUDE.md`. Running again, it found 10 receipts left in atom.broker and
  2 bare durations in `docs/procedure.md`.
- `check-symbol-fence` assumed the nested layout.
- `check-core-roster` carried a stale `nthrest` row.

`build/census.edn` (the Wave 0 build-step census) still names files deleted since it was written. It is
digest-locked by `bazel.lock.edn`, so it is regenerated with `toolchain/build-lock.vs` on a box with the toolchain,
never edited by hand.

## Retired 2026-12-04

Each is cited at the last commit that has it; `git show 8ad17c601:<path>` reads it.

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

Kept until someone decides whether the feature still ships: `toolchain/check-go-caps.vs`,
`toolchain/check-lpy-determinism.vs` (the Go and lpy legs), `toolchain/cc-wasm-gate.vs`, `scripts/check-lang-marker`.

## Next

1. **Fix the open reds.** Then move the five python-only checks from tier 2 into `scripts/check-tier1`.
2. **Tier 2 runner.** Write one script, run at a landing, covering the tier 2 table. Price it into
   `toolchain/prices.tsv` as a ledger row before it becomes a landing step.
3. **Host smoke (tier 2).** Run `test-hosts/progs` under the new pair on every host, with outputs compared. The
   price is not measured yet.
4. **Tier 3, on the box.** A scheduled session runs the whole suite, the fixed point, build-twice determinism, and a
   soak under the shipped pair. The soak passes when the slab plateaus under churn and no block leaks at the end. It
   needs a measurement design first.
5. **Known-gap report (tier 3).** Report `.unresolved-callees`, `.core-roster-unserved` and `test-xfail/`, each entry
   with its reason. This is a report to burn down, not a gate.
