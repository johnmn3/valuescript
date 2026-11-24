# Allocator subsystem tests (`vs/test/alloc/`)

Implements `docs/test-plans/allocator-test-plan.md` — 14 tests (2 correctness,
8 perf benchmarks, 4 missing-feature conformance), plus the plan's new findings
NF-1/NF-2/NF-4/NF-5.

## How they run

```sh
vs/test/alloc/run.sh             # correctness + conformance + static checks
vs/test/alloc/run-benchmarks.sh  # P1..P8, 3x each, median, ratios only
```

Needs `node` (>= 22) on PATH; `static-checks.sh` needs `wasm-objdump`
(`WASMDUMP` overrides; `/home/john/.local/bin` is added to PATH by the runners).

## Design: why Node.js drivers, not `.vs` tests

The allocator lives in `kernel.wasm` (`vs/src/vs/kernel/wasm/kernel.wasm`,
rebuilt from `alloc.vs` et al), which exports every allocator function by plain
name (`alloc_block`, `alloc_page_for_thread`, `bitmap_alloc_in_page`,
`free_block_off`, `read_page_owner`, `rq_push`, `rq_read_write`, `rq_entry_at`,
`release_page_ownership`, `try_adopt_page`, `alloc_coalesc_page`,
`coalesc_alloc_in_page`, …) and imports only `env/memory` (shared).

PT-12 note: the page-CID salt is host-provisioned. `common.mjs`'s
`openSlab` writes `node:crypto.randomBytes(32)` to
`PAGE_CID_SALT_OFF` (592) after instantiation, so every test boot
mints salted-SHA CIDs exactly as the VSv1 JS host did. A zero salt
is legal (deterministic-but-non-sequential CIDs); production hosts
must provision 32 bytes of entropy before first allocation.

The test plan's fixture F2 ("kernel-export test bridge": `(wasm/import
kernel/alloc_block [:i32])` in a `.vs` test, pattern per
`program_runtime.vs:301-302`) **does not compile**: a linked `.vs` program is
standalone (the kernel is merged in; the program module imports only WASI), and
a top-level `(wasm/import …)` in program context binds nothing — verified:
`X 2 0 2689 Unable to resolve symbol: alloc_block in this context`. That import
pattern only works inside a quoted `(wasm/module …)` form describing a kernel
sub-module, as in `program_runtime.vs`'s `module-form`.

So these tests drive `kernel.wasm` directly from Node: one shared
`WebAssembly.Memory` per test, one wasm instance per worker thread
(`node:worker_threads`) for the threaded cases, barrier-synchronized. No
compiler involvement, no kernel source changes (tests-only), precise control of
ownership, bitmap bits, return-queue cursors, and `REGION_CTR`. Precedent for
non-`.vs` tests: `vs/test/src-cli/run` (bash-driven end-to-end).

## Files

- `common.mjs` — harness: kernel loading, slab layout constants, memory views,
  page/bitmap/return-queue readers, the class-15 `alloc_sized` lock protocol
  (mirrors `program_runtime.vs`), TAP-ish assertions, the threaded
  `runWorkers` barrier runner.
- `worker.mjs` — worker entry: ops `alloc`, `allocfree`, `freepre`,
  `pageclaim`, `class15`.
- `worker-c1.mjs`, `worker-m2.mjs` — dedicated workers for the C1/M2b
  concurrency variants.
- `test-c1-foreign-free.mjs` — ALLOC-C1 (single-threaded + 2-worker barrier
  variant). **Fails today.**
- `test-c2-owner-zero.mjs` — ALLOC-C2. **Fails today.**
- `test-m1-rq.mjs` — ALLOC-M1 `rq-push-then-drain-contract`,
  `rq-full-push-does-not-leak`. **Fail today.**
- `test-m2-orphan.mjs` — ALLOC-M2 `release-then-adopt-api` (passes in isolation;
  documents the contract), `adopt-before-claim-on-churn`. **Integration fails today.**
- `static-checks.sh` — binary/source structural assertions: zero-caller scans
  (P4, P6, M1), missing exports (M1 `rq_drain`, P3 `alloc_set_current_thread_id`),
  P5 free-path owner read, P3 signature, P7/NF-1 in-page body, NF-4 scan owner
  filter, NF-5 plain-load owner read. **Fail today.**
- `bench-p1.mjs` … `bench-p8.mjs` — the 8 perf benchmarks, one JSON line each.

## Current status (2026-10-11, j.slaa.us)

Correctness/conformance/static: all fail as expected except M2a's API-contract
half (passes — documents the working primitives). Benchmarks report "before"
numbers; see the implementation report for the table.

Known caveats:

- `kernel.wasm` in the tree was built at `95a97613f`; one later commit
  (`35c4d5b7e`) touched `compile.vs`'s retire path only — no allocator code
  changed, so allocator behavior is unaffected.
- P1's microbench measures the isolated bitmap-CAS convoy (~4.4x at 4 workers),
  not the 48x app-level figure from the research brief (which includes the other
  shared paths: `scan_pages_for_free` walks, `claim_region`, the write-window
  clock, the class-15 lock).
