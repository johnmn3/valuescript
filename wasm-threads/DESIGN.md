# Wasm Threading: Design and Implementation

## Summary

This work brings multithreading to the ValueScript wasm leg, following John's
directive: the cljs-thread model over workers (EVE's JS approach), with a
"core" thread launching a mesh, a "main" thread running the app, and wasm
threads sharing memory synchronously.

## Recovered Plans

Three prior designs were recovered from git history and docs:

1. **`pmap-sync`** (commits `fe8d1afda`, `0cc11c980`, `67a2cd0d4`):
   Sync-blocking parallel dispatch. Main thread partitions work, workers
   compute, main blocks on `Atomics.wait` until all chunks done. Key fixes:
   pool warming, core-fn reconstruction (functions by CID), worker-spread
   chunking. Achieved 4x speedup on 1BRC.

2. **E3 in-module chunked fold** (`vs/src/vs/thread.vs` header):
   The wasm leg's current state. wasi-threads was REJECTED (deprecated,
   hard error in wasmtime 47). Shared memory + atomics remain the contract.
   The "partition boundary" is the dispatch seam for future parallel spawn.

3. **cljs-thread model**:
   `(future body)`, `(spawn body)`, `(in target body)`, `(pmap f coll)`,
   `(yield val)`, binding conveyance. 11 test files ported.

4. **Cross-thread state plan** (`docs/cross-thread-state-plan.md`):
   7-phase plan for shared state across workers. Key: all cross-thread
   state lives in linear memory, never in globals.

## Architecture

### The Mesh

```
┌─────────────────────────────────────────────────────────┐
│ Node.js Host (core thread)                              │
│  - Creates shared WebAssembly.Memory                    │
│  - Transforms module (memory import)                    │
│  - Spawns N worker_threads                              │
└─────────────────────────────────────────────────────────┘
           │ shared memory
    ┌──────┼──────┐
    ▼      ▼      ▼
┌──────┐ ┌──────┐ ┌──────┐
│Main  │ │Worker│ │Worker│  (wasm instances)
│_start│ │loop  │ │loop  │
└──────┘ └──────┘ └──────┘
```

- **Core**: The Node.js host. Creates the shared memory, transforms the
  module, spawns workers, coordinates lifecycle.
- **Main**: Worker 0. Runs `_start` (the app). Spawns tasks via
  `thread-future`, joins via `thread-join`.
- **Workers**: Workers 1..N. Run the dispatch loop, executing tasks from
  the shared queue.

### Shared Memory Task Queue — TCB Placement (fixed 2026-10-09)

The Thread Control Block (TCB) must sit provably ABOVE the module's max
active data-segment end. Every worker instantiation re-executes the
module's ACTIVE data segments into the shared memory; a TCB placed inside
a data segment gets clobbered on every worker spawn (this was misdiagnosed
as a V8/Node platform bug — it was a TCB/data collision).

`transform.py` computes per module, dynamically (never hardcoded):

- `E` = max end of ACTIVE data segments (parsed from `wasm-objdump -x`;
  passive segments are ignored — instantiation doesn't write them).
- `TCB_BASE` = 16-aligned at `max(E, HEADER_SIZE) + 16384`.
- `vs_thread_init` atomically bumps `REGION_CTR` past the highest 1MB
  region the 64KB TCB touches, fencing it off from the allocator.
- The chosen address is written to `<out>.tcb.json`; the host reads it
  and refuses to guess (fails loudly if the sidecar is missing).

The ready/go ordering is load-bearing: workers instantiate → signal
ready → main runs `vs_thread_init()` → main signals go. Main's TCB init
must happen after the last pre-go instantiation.

TCB layout:

- `+0`: queue head (unused in v1)
- `+4`: tail (atomic) — next task slot index
- `+8`: reserved
- `+12`: shutdown flag (atomic)
- `+16`: task array (4095 slots × 16 bytes)
  - `+0`: state (0=empty, 1=ready, 2=running, 3=done)
  - `+4`: closure offset
  - `+8`: result
  - `+12`: padding

Protocol:

- **Spawn**: `idx = atomic_add(tail, 1); slot = idx % 4095;` wait for
  `state==0`; write closure; `atomic_store(state, 1)` (release).
- **Worker**: scan slots; `CAS(state, 1, 2)`; if success, invoke closure
  via the dispatcher; write result; `atomic_store(state, 3)` (release).
- **Join**: spin until `atomic_load(state)==3` (acquire); read result;
  `state=0` (free slot).

Value representation note: `vs_thread_spawn` returns the raw slot index
(0, 1, 2, …) as an i32. Future handles MUST be held in `let` bindings,
not `def` — `def` of slot 0 corrupts the handle (likely a nil/false
sentinel collision); `let` passes it through intact.

### Module Transform

The VS compiler emits modules with DEFINED shared memory. For workers to
share it, the host transforms the module:

1. **Memory import**: `(memory 0 ...)` → `(import "env" "memory" ...)`.
   The host creates one `WebAssembly.Memory({shared:true})` and supplies
   it to all instances.
2. **Thread primitives**: Appended WAT functions:
   - `vs_thread_init`: Reserves TCB region, initializes queue.
   - `vs_thread_spawn`: Enqueues a task, returns slot index.
   - `vs_thread_join`: Waits for task completion, returns result.
   - `vs_worker_loop`: Worker dispatch loop (exported).
3. **Rewiring**: `vs.thread/thread-future` → `vs_thread_spawn`;
   `vs.thread/thread-join` → `vs_thread_join`.

The transform is host-side (Python + wabt), preserving the base artifact's
ABI (which still exports only `memory` and `_start`).

### Closure Dispatch

Closures are slab-resident and immutable (per `closures.vs` thread-safety
notes). The worker invokes them via the module's existing dispatcher
(the function that `thread-future` originally called), which handles
multiple closure types ("cloc", "clo ", etc.) via magic-number checks.

All instances share the same module bytes, so function indices and the
funcref table are identical across workers. `call_indirect` works.

## Language API

`vs/src/vs/thread.vs` additions:

- `(thread-join fut)`: Blocks until the future completes, returns value.
  Serial path: identity (since `thread-future` returns the value directly).
  Threaded path: rewired to `vs_thread_join`.
- `(thread-worker-loop)`: Enters the worker dispatch loop. For workers.

`thread-future` is rewired by the host to spawn instead of executing inline.

`pmap` can be built on `thread-future` + `thread-join`:

```clojure
(defn pmap [f coll]
  (let [futs (mapv #(thread-future (fn [] (f %))) coll)]
    (mapv thread-join futs)))
```

## Status and Next Steps

**Working**:

- Module transform (memory import, primitives, rewiring).
- Node.js mesh host (shared memory, worker spawn).
- TCB and task queue protocol.
- Pure-WAT parallel benchmark: 4 workers sum 1M integers in 2ms
  (vs 46ms serial JS; 23x speedup; results bit-identical).

**In progress**:

- Worker closure dispatch: The worker loop correctly scans and claims
  tasks, but invoking the VS dispatcher from a worker instance throws.
  Root cause under investigation: likely the worker's runtime globals
  are not initialized (workers don't run `_start`).
- Solution path: Workers must run `_start` for initialization, with
  serialization to avoid races, then branch to the worker loop based on
  a flag. Alternatively, initialize worker globals by copying from main.

**v2**:

- Generic closure support (currently restricted).
- `future` macro + `deref` integration.
- Allocator-aware TCB placement (currently fixed offset).
- Work-stealing queue (currently simple array scan).

## Nursery Design

The multi-threaded persistent nursery must avoid thread-local arenas
(a standing constraint) and fit the non-thread-local allocation model.

**Design**: A shared nursery region in shared memory, managed via atomics:

- **Allocation**: Bump pointer with `atomic_rmw_add`. Threads allocate
  short-lived boxes (numeric temporaries, per-assoc garbage) from the
  shared nursery. No thread-locality; the bump is atomic.
- **Reclamation**: Epoch-based. Each thread publishes its epoch. When all
  threads advance past epoch E, the nursery region for E is reset (bump
  pointer rewound). No tracing; just reset.
- **Persistence**: Survivors (values that escape the nursery) are copied
  to the main slab. The "escape" is explicit: when a value is stored into
  a persistent structure, it's promoted.
- **Thread-safety**: All metadata (bump pointer, epochs) in shared memory,
  accessed via atomics. Fits the existing allocator's thread-safety model
  (which already uses `atomic_rmw_add` for region claims).

This is compatible with the non-thread-local model because the nursery
is SHARED, not per-thread. The bump pointer is global (atomic), not
thread-local.

**Status**: Design complete; implementation deferred to a follow-up work
pending the threading foundation.
