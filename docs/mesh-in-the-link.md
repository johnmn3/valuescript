# The mesh in the link

**Status: design, 2026-11-22 (L3 wave 1).** Today a program's first meshed run compiles it, then runs
`toolchain/wasm-threads/transform.py` (Python, ~3.5 s for hello, measured 3.56 s at load ~6) to rewrite the linked module for
threads, then `src/term/hosts/c/vs-embed mesh` runs it. This page moves the rewrite into THE LINK (`src/vs/kernel/wasm/boot.vs`
`$link`, the program flavor a `compile link` runs) so a compiled program is already a mesh module: no Python and no per-run
step. It names what the link can do, what it cannot, every edit (rule 22: enumerated before any build), and the check.

## What transform.py does (its main(), in order)

1. `wasm2wat` the module; read the names file.
2. **The globals image**: the mutable i32 globals only `_start` sets (the relocated leaves), less `ThreadUnsafe_` ones.
3. **The TCB**: `tcb_base` = (max(last ACTIVE data segment end, 64 KiB) + 16 KiB) 16-aligned (`wasm-objdump`); the bump
   target = one past the last 1 MB region the TCB touches; the size = the fixed TCB + 4 B per image global + the boot
   snapshot's 8 B per mutable global (+64 spare).
4. **The memory**: the defined `(memory 1 32768 shared)` becomes `(import "env" "memory" …)` with the same limits.
5. **The hooks-must-be-calls check** (`inlined_hooks`): a live caller of a hook that does not call it is fatal.
6. **Row lookups by name**: the closure dispatcher `leg:utility.apply-value-0`, `rt-unit-begin/-end/-end-hold`,
   `rt-take`, `rt-mesh-hold`, `leg:r.ls/so/sc`, `leg:runtime.box-i32`, `prog-h-future-cancelled-throw`, the `ks_sync`
   export, `alloc_release_thread_pages` (found through the `rt-alloc-release-pages` row's call graph).
7. **Appends the primitives** (`prims()`, `vfuture_box_prims()`: ~460 lines of WAT) with every TCB address, the bump
   target, the image count and the found indices baked in as constants.
8. **Rewires by name**: replaces the bodies of the 27 HOOKS (`vs.core/prog-h-*`, `vs.thread/mesh-*` and their `*`
   leaves) and of `prog-h-future-spawn/-join`, `prog-h-worker?`, `prog--available-processors--0`,
   `vs.thread/thread-worker-loop`, `vs.thread/thread-join` with a call of a primitive.
9. **The boot snapshot** (`boot_split`): `vs_boot` / `vs_run` / `vs_restore` exports cut from `_start` at its
   `run-begin` call, saving every mutable global at the TCB's snapshot area.
   The link's (`boot.vs` `$lk_mesh_snap`), under `boot <n>`: the forms before the program's own are one function,
   `vs_forms`, that runs the forms from START to STOP (two words of the snapshot area's spare slots). `vs_boot` runs them
   to the STOP the embedder set, the image keeps STOP, and `vs_run` runs the rest: a library form that needs the host
   afresh (a random key) stays out of the image. A STOP nobody set is 0, the cut at `run-begin`.
10. `wat2wasm`; write the sidecar `<out>.tcb.json` (tcb base/size, the memory limits, image count, the setters present,
    the snapshot entry) that `mesh.c` reads.

## What the link can do, and how

Every input transform.py recovers from the module text the link has first-hand: it writes the data section (3), the
globals and `_start` (2, 9), the memory section (4), and it resolves names to rows (6, 8).

| step             | in the link                                                                                                                                                                                                                                                                                                                                                                                                                                                |
| ---------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 7 the primitives | **A linked module of the mesh primitives**, `src/vs/kernel/wasm/mesh.vs` (a wasm-DSL port, layer 5 beside `boot`: it imports `program.*` rows downward, `kernel.*` and nothing above). Its per-program values are link inputs, not constants: three module globals the link writes the init of (`$vs_tcb_base`, `$vs_tcb_bump`, `$vs_image_n`), two functions the link writes (`link/image-publish`, `link/image-adopt`), and its rows imported by name.   |
| 8 the rewire     | **The re-point by name.** `mesh.vs` exports `mesh:<member>` for each hook (the HOOKS table moves out of Python into the module's export section). A mesh link re-points every template `call <member>` to the export, `$lk_repoint`'s rule (same name, same functype; a type mismatch keeps the old body, receipted). Today `$lk_repoint` runs only in a PAIR link (`stg+4040` set, boot.vs §5.6); the program flavor gains it for the `mesh:` names only. |
| 5 the check      | Falls out of 8: the re-point counts its re-pointed sites per name; a hook with a live caller and 0 sites is the inlined-hook defect, exit named (`X 5 …`, as the foreign-module refusals). `scripts/check-mesh-hooks` stays the source-order gate.                                                                                                                                                                                                         |
| 2 the image      | The link creates the relocated-leaf globals itself (one passive segment per leaf, the driver's `memory.init` of each: boot.vs, the program writer's §11 data); it writes `image-publish` (store each to TCB+IMAGE+4k) and `image-adopt` (load each back) over exactly those, less `ThreadUnsafe_` names, and `$vs_image_n`'s init.                                                                                                                         |
| 3 the TCB        | The link writes the active data runs (§5.9 trimmed data), so it knows their end; it writes `$vs_tcb_base` / `$vs_tcb_bump` and adds the TCB size (image + snapshot area) to the memory's minimum check.                                                                                                                                                                                                                                                    |
| 4 the memory     | The section writer (boot.vs §5 memory, `o_sec L 5`) writes an import entry instead in a mesh link.                                                                                                                                                                                                                                                                                                                                                         |
| 9 the snapshot   | The link writes `_start` (it places the `run-begin` call, L04 MF1); it writes `vs_boot` / `vs_run` / `vs_restore` beside it — the same split, from the writer instead of a regex over its text.                                                                                                                                                                                                                                                            |
| 10 the sidecar   | A receipt line `MESH <tcb_base> <tcb_size> <bump> <mem_min> <mem_max> <n_image> <n_snap> <snap_area>` on the link's stderr; `scripts/vs-wasm-leg` writes `<out>.tcb.json` from it (bash; `mesh.c` reads the file unchanged).                                                                                                                                                                                                                               |

## What the link cannot do, and why

- **The worker count, the threads, the shared memory itself.** Run-time and host-owned: `mesh.c` creates the memory,
  instantiates N+1 times, stamps the thread ids, calls `vs_thread_init(N)`. Unchanged.
- **One module for both runs.** An imported memory cannot run under the plain `wasmtime` CLI (WASI only), and the
  single-threaded contract stays (`--workers 1`, `VS_WORKERS=1`, `WASMTIME_BIN`, THE INLINER's run row). So a mesh link
  is a second output of the same link — sections 2 (+1 import), 5 (none), 3/10 (+the mesh module's functions), 7 (+the
  host exports), 11 (unchanged) — written in the same process, not a second link. Alternative kept open: `mesh.c` turns
  the defined memory into the import at load (a host byte edit, no program meaning); the link then writes one module.
- **Corpora older than the rows** (transform.py's optional branches: no `rt-take`, no `leg:r.so`, the one-argument
  claim, the legacy `thread-future` arities). The link links only the current corpus, so `mesh.vs` imports every row
  unconditionally; an absent row is the link's ordinary unresolved-callee error. transform.py keeps serving old builders.
- **Kernel names in the names file** (L05: none by design) — the link resolves `kernel.*` imports itself, so
  `resolve_release`'s call-graph inference is not needed: `mesh.vs` imports `kernel/alloc_release_thread_pages`.

## The change list (rule 22: all of it before the one kernel build)

1. `src/vs/kernel/wasm/mesh.vs` — the primitives as a DSL port (**this lane: written, no build**), from transform.py's own
   text by a one-off conversion (`prims()` with sentinels → a standalone WAT → `toolchain/wat-port-gen`).
2. `toolchain/bake-cut` — assemble `mesh` with the other ports (its DSL → WAT by `toolchain/dsl-emit`), layer 5, into
   the template; its functions are rooted only by a mesh link (its exports), so a one-thread link's walk drops them.
3. `scripts/dsl-port-gate` — a `mesh` row: the emitted module's exports ⊇ the port's `{:export …}` / `mesh:` names.
4. `scripts/check-import-dag` + `docs/import-dag.md` — the new module's edges (`--write-doc`); no upcall is added.
5. `boot.vs` `$link` — the mesh flavor flag (a `compile link` word, as `program`), read at `stg+…`.
6. `boot.vs` §5.6 — `$lk_repoint` in a program link over the `mesh:` names only; the per-name site count; the
   inlined-hook refusal.
7. `boot.vs` §5.9 / globals — `image-publish` / `image-adopt` written over the relocated leaves; the three globals' inits.
8. `boot.vs` §5 memory / §2 imports — the memory as `env.memory` in a mesh link.
9. `boot.vs` `_start` writer — `vs_boot` / `vs_run` / `vs_restore`.
10. `boot.vs` — the `MESH …` receipt.
11. `scripts/vs-wasm-leg` `cli_mesh` — `compile --mesh` writes `<stem>.threads.wasm` + `.tcb.json` from the receipt;
    transform.py only behind `VS_MESH_TRANSFORM=1` (kept for old builders; not deleted).
12. `toolchain/wasm-threads/transform.py` — `VS_MESH_PRIMS=<wat>`: append the port's emitted WAT (its three globals' inits and
    the two image functions written by the transform) instead of `prims()` — the port's parity check before the link
    absorbs it (below). Tooling, kept. (**This lane: written.**)
13. The one kernel build + landing that carries 2–10 (procedure.md §3), then the tests below.

### Where the list stands (L3 wave 2, 2026-11-22)

- **Written:** 1, 12 (wave 1); 2, 3, 4, 5-8, 10, 11 (wave 2) — the mesh link the default since probe pair 5. **Not written:** 9 (the boot snapshot: the receipt says
  `snap_globals=-`, the sidecar's `"snap": null`, and the host runs `_start`, mesh.c's existing branch) and the
  `ThreadUnsafe_` exclusion (no global of a linked program carries a name, so transform.py's B7 never fires either).
- **Item 2 (bake.vs):** `mesh` is the sixth port module (bake-cut emits it with dsl-emit; it has no records). Its
  `program/` rows bind to program-runtime's exports as the other ports' do; a `program/` row program-runtime does not
  export (`vs.core/prog-h-future-cancelled-throw`) and its `link/` inputs bind to THE LINK STUBS (synthesized bodies
  past the `bake.*` constants: void ones empty, others `unreachable`); its 8 globals follow the runtime's (the first
  three, the ones THE LINK writes, with a five-byte-LEB `i32.const 0` so the link writes them in place); its tag is
  tag 0. THE MESH ROWS (kind 3, `symtab-rows`): `mesh:<member>` per hook primitive, `mesh:<name>` per host export,
  `mesh-link:image-publish|adopt`, `mesh-global:vs_tcb_base|vs_tcb_bump|vs_image_n` (no function; the global's index
  at +20). A pair link roots every row, so the builder carries the module; the core's derivation drops it.
- **Item 4:** check-import-dag places `mesh.wat` in layer 3 (it imports `env`, `kernel`, `program` and the link
  stubs, `const`); no upcall, so `.import-dag-upcalls` gains no line; the doc's block is rewritten (`--write-doc`).
- **Items 5-8, 10 (boot.vs; its K1 records re-encoded by `ndefn.sh`):** the `mesh` word (stg+4176; `start` reads it,
  `core_main` zeroes it: a mesh link is over the builder). In `link`'s program flavor `$lk_mesh_begin` reads the rows
  into a block at L+1004 (none: `MESH-NONE`, the plain link). Each hook's BODY — the program's own def of the name
  (an L+64 entry: a library compiled with it, `vs.thread/…`) and the template's member — becomes a call of its
  primitive (`$lk_mesh_bodies`, before the walk; `MESH-REPOINT <member> 1`, 0 when the arities differ): a body forward,
  as transform.py's rewires are, not a call-site re-point, so an inlined copy is not reached (`scripts/check-mesh-hooks`
  stays the guard). The two link stubs' bodies become the globals image over every global `_start` sets by a leaf
  relocation (`$lk_mesh_imgscan`: `call <leaf.intern> · global.set g`, the driver's and the inlined template init's —
  transform.py's image; image global k <-> TCB + IMAGE + 4k); `$lk_mesh_roots` roots every mesh row's function; section 2 gains `env.memory` with the
  template's limits and section 5 is not written; the three globals' inits are written in place (`$lk_mesh_sec5`:
  tcb_base = max(min pages x 64 KiB, 64 KiB) + 16 KiB, 16-aligned; every active segment lies under the memory's
  minimum, so this clears the data end the transform measures, a little higher; the receipt's `max_data_end` is that
  bound); the host exports (`vs_thread_init` ...) are exported; the `MESH` receipt prints last.
- **The default (coordinator, 2026-11-22, flipped the same day):** the mesh link IS the default mesh path of `vs run`
  whenever the pair carries it; `transform.py` is the fallback for a pair without it and under `VS_MESH_LINK=0`. The
  bar it met: `scripts/check-mesh-link` over probe pair 5 (7d7968d3) read answers / repoint / no-python ok on every
  program (threading_qualified_heads_test exits 1 identically on both modules, "page … is not resident": a defect of
  its own). It was opt-in (`VS_MESH_LINK=1`) until then, for the reason below. Nothing at run time says a program's linked module is sound, and a linked module that is not
  (the second probe pair's scope_threads_test: a partial globals image) hangs `vs run`; the default must never hang or
  answer wrong; the check over probe pair 5 is that measurement. The mesh-run cache keys the choice (`mesh-link=` in its
  switches), so one path's module never answers the other's run.
- **Item 11 (the leg):** under `VS_LINK_MESH=1` (what `cli_mesh` sets unless `VS_MESH_LINK=0`), `link_stream` links the stream a second time over the BUILDER with
  the word (`mesh_link`: `pairlink <builder> program mesh <stem>.rec`), keeps `<stem>.threads.wasm`, writes the sidecar
  from the receipt (`mesh_link_outputs`), and puts the plain module back. A builder without the mesh rows prints
  `MESH-NONE` (or ignores the word) and `cli_mesh` runs `transform.py` (`VS_MESH_TRANSFORM=1` forces it).

The receipt, one line of `key=value` words in `transform.py`'s sidecar order:

    MESH tcb_base= tcb_size= max_data_end= region_ctr_target= mem_initial= mem_maximum= image_globals= setters=<a,b,...>
         queue_capacity= max_workers= ks_sync=<0|1> snap_globals=- snap_area=- header_size= region_size= hooks=<n>

`mesh_link_outputs` writes `<stem>.threads.wasm.tcb.json` from it (bash; the byte shape of `json.dump`); the outputs
travel with the module (`mesh_move`: the windowed, session and in-process compiles' moves, the compile cache, whose key
carries `mesh-link`).

**The link row's check**, `scripts/check-mesh-link` (run once by the landing, alone, in the background): per program
(hello, vanilla_main over `/home/user/work/nk1/v500k.txt`, `test/vs/*thread*_test.vs`) — the link wrote the threads
module; `transform.py` over the same module as the reference; `vs-embed mesh` of both at 1 and 4 workers, rc and stdout
identical; the sidecars equal on tcb base/size, memory limits, image count, setters, snap; every member the transform's
`rewired` lines name has a re-pointed site; an uncached `bin/vs run` under a logging `python3` makes 0 calls.
`--allow-transform` passes an old pair (rows 2–5 SKIP, the transform's one call allowed). Not run here: no pair carries
the mesh link.

## How it is verified

- **The port, before any build (12):** the same program transformed twice — `prims()` and `VS_MESH_PRIMS=<the port's
  WAT>` — run on `vs-embed mesh`: answer-identical at 1 and 4 workers, rc 0, the `rewired …` lines identical.
  MEASURED (L3, 2026-11-22, tree 19c244dc19 + this lane, load ~6 on 4 cores): `valuescript@ebbdac9e7:specs/fold-fix/probes/vanilla_main.vs`
  over 200,000 rows (60 stations, chunks of 20,000): stock w1 / w4 and port w1 / w4 all rc 0, one output
  (sha256 a81dbcd1672531ad…), 15 `rewired` lines each and identical; the port resolved 11 rows (one absent in this
  program, `prog-h-future-cancelled-throw`, whose only use is a dropped call) and carried 33 `mesh:` hooks. Run twice:
  on the standalone WAT the port was converted from, and on THE PORT ITSELF as `scripts/dsl-port-gate mesh` emits it
  (`DSL-PORT mesh EMITTED 4826 B sha256=f8812118…, exports=38 declared=33`, K1 on; every defn `:raw-memory`, so no
  TCB access takes the keystream lowering — the host writes TCB words). Still to run: `toolchain/wasm-threads/tests/` rows.
- **The port is the source from here.** It was converted once (transform.py's `prims()` text under sentinels → a
  standalone WAT → `toolchain/wat-port-gen`), with three changes of shape the DSL needs (its ns docstring names
  them); a change to the primitives is an edit of `mesh.vs`, and `prims()` stays transform.py's own until (11).
- **The link (after 13):** for each program of the mesh rows (hello, vanilla_main, the `toolchain/wasm-threads/tests/` programs,
  `test/vs/*thread*`): the transformed module and the linked mesh module run the same programs answer-identical at 1 and
  4 workers; the re-point's per-name site counts equal transform.py's `rewired …` lines (27 hooks + 6 by-shape, each
  with its call-site note); the `MESH` receipt's tcb base/size and image count equal the transform's sidecar; `vs run`
  of a new program spawns no `python3` (an `strace -f -e execve` count of 0).
- **Cost:** the first meshed run of a new program loses the transform (3.5–5.2 s measured, load 5–9) and the second
  `wat2wasm`; the link's extra writer work is the measure to report.
