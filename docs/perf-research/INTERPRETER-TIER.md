# The interpreter tier — when it runs, for how long, and what would make it a short fallback (Q7)

Bench seat, 2026-12-02. RESEARCH-PLAN.md Q7 (John, 12-02): "make sure this interpreted mode is always a fallback, and
that interpreted mode is correctly hotspotting/nativizing just in time."

Every number: main 82d7f54737, session box `vm` (4-core Xeon 2.1 GHz), the pinned linux-x86_64 engine (pin.unpacked
129d671317a4), clang.wasm on wasmtime 45.0.1 as the C compiler, 4 compile jobs. Receipts:
`bench/perfc/runs-2026-12-02/e1/` (the four processes) and `engine-phases/phases.txt` (the phases). The source reads
are the engine analyst's, each re-read by a skeptic (`docs/perf-research/GEOMEAN-LEVERS.md` §6 has the method).

## 1. When the interpreter runs

- `vs run` asks for the interpreter tier by default: `src/vs/main/run.vs:113` passes `"interp"` to
  `build.vs` `program-argv` (205–241), which runs `vs-interp --promote 1000 --wasm <module>` unless
  `vs-aot --built` already finds the native object of THIS module.
- Kernel + core + the program are linked into one module, so every new or edited program is a new module and starts
  interpreted. Only a program run before, unchanged, on the same cache, starts native.

## 2. What "promotion" does today (`src/engine/aot/vs-interp.c`)

- A function counts its calls and its loop back-edges; at 1,000 it is hot (453, 467, 570).
- The FIRST hot function starts ONE background `vs-aot --build` of the WHOLE module (421–446, 332–394). Nothing is
  native until that build finishes and is loaded; then every function is swapped at once (397–417).
- A swap is one atomic store of the function's code pointer (249–266). A frame that is already running keeps
  interpreting: the loop op only counts (569–572). There is no on-stack replacement, so a loop that runs in one
  call is never promoted; only the function's NEXT call is native.

So it does hotspot — within the first millisecond of a hot loop — but what it then waits for is a whole-program
native build, and what it then swaps is the next call.

## 3. Measured

**E1** — `bin/vs run test/perf/scoreboard/prim_rows.clj 100000`, a fresh cache, four sequential processes (ns an operation):

| row (in run order) | process 1, fresh cache | process 2 | cold ÷ warm |
|---|---|---|---|
| 1 long-add | 29.9 | 0.37 | ×80 |
| 2 double-add | 25.7 | 0.62 | ×41 |
| 4 double-cmp | 60.8 | 1.99 | ×31 |
| 5 defn-call-long | 71.2 | 0.47 | ×152 |
| 8 hof-call | 42.7 | 0.42 | ×101 |
| 9 protocol-mono | 46,635 | 1,382 | ×34 |
| 10 protocol-bi | 1,485 | 1,414 | ×1.0 |
| 11 multimethod-call | 15,042 | 15,563 | ×1.0 |

Rows 1–9 ran interpreted, 18–152× slower than their compiled form; from row 10 on, native. Processes 2, 3 and 4
(the last forced `VS_RUN_ENGINE=native`) agree with each other to a few percent. Process 1 took 4 min 51 s, the
others 1 min 32–34 s. Rows whose time is in the runtime (multimethod, atom-swap, list-walk) cost the same in both
tiers: the kernel and core are native modules either way.

**The phases a new program pays** (`engine-phases/phases.txt`; the module is prim_rows: 2.4 MB of wasm → 563 C
files, 40.6 MB of C):

| phase | wall |
|---|---|
| the front compiles the program to wasm (the library stream warm) | **32.3 s** |
| the interpreter's IR for the module | 3.8 s |
| native build, every object cached: emit 2.9 s + compile 0.2 s + link 0.3 s | **3.4 s** |
| native build, cold cache: emit 2.7 s + compile of 563 files 43.6 s + link 0.3 s | **46.7 s** |
| native build of a DIFFERENT program (prof_rows) on a cache holding only prim_rows' objects: 452 of 563 files reused, 111 compiled (13.1 s) | **16.4 s** |

One more cost was seen but not instrumented: the first native build in a fresh cache ran 77.9 s where its own log
accounts for 3.4 s, with a `wasmtime compile` of the clang module on the process list — clang.wasm's one-time
precompile for that cache, about 74 s here. Unknown until timed on its own.

## 4. What the numbers say

1. **With the objects cached, building native (3.4 s) costs less than preparing the interpreter (3.8 s).** In
   that state interpreting first buys nothing, and it costs rows like protocol-mono a 34× slowdown for as long as
   they run before the swap.
2. **The cold case is a compile of 563 files of which 80 % are the same for another program** (452 reused). The
   pinned pack ships whole modules for the front, the kernel and core (`toolchain/engine-prebuilt/PIN.md`), not
   per-file objects, so a user's first program compiles all of them, on the cores the program is running on.
3. **The 111 files that differ between two programs are not the programs' own code** (a program's own functions are
   a handful of files). Their text depends on the program in some way — indexes or addresses; which, is unknown until
   two builds are diffed. Making that text program-independent turns every new program into the 3.4 s case.
4. **The longest wait is in neither tier: the front's compile of the program, 32.3 s** for a 100-line file. It is
   paid before the interpreter's first instruction as well. Where it goes is unknown until the front is profiled.
5. On-stack replacement is not what a cold run is missing. In E1 the swap landed between row 9's timed calls and
   row 10's (each row is 11 calls, so a swap takes effect at the next one); a faster build moves that point to before
   row 1.

## 5. Designs, in the order the numbers rank them

| # | design | what it buys (measured basis) | gate line | needs |
|---|---|---|---|---|
| A | **Native first when the build is cheap**: `vs run` builds before running when the module's shared objects are cached | rows 1–9 at their warm numbers on a program's first run; +3.4 s before first output in place of +3.8 s | a new program on a warm object cache: long-add ≤ 0.5 ns in its FIRST process | reverses the recorded default (BUILD-CUTOVER §5b R3: "the interpreter starts at once") — John's ruling |
| B | **Seed the object cache from the pinned pack** (the shared files' objects per host), and make the 111 program-dependent files program-independent | a first-ever program builds in seconds (46.7 s → 16.4 s with the seed alone; → 3.4 s with stable text) | fresh clone, fresh cache, a new program: `563 C files … ≥ 550 from the object cache`, build ≤ 5 s | the pack grows by the objects; the diff of two builds first |
| C | **The front's compile latency** | up to 32 s off every first run of a program, in either tier | `vs run` of a new 100-line file: first output ≤ 5 s | a profile of the front (not measured here) |
| D | Hot-first or per-file promotion, a cheap first native tier | only what remains of the cold case after B | — | cold compile time at -O1 is unmeasured: no basis yet |
| E | Loop-level tier-up (on-stack replacement) | one-invocation loops on a cold cache, after A and B | — | a large emitter change with a silent-miscompile failure mode; defer |

A and B together are what makes the interpreter "a short, self-ending fallback": after them it runs only on a
machine whose cache has never built this toolchain's objects, and for seconds.

None of this moves the scoreboard: its rows are measured warm (one untimed prime per engine). It is first-run
latency, which the scoreboard does not see — and which is what a user meets first.

## 6. Q7 built: native first when the build is cheap (design A)

1brc lane, 2026-12-06, the box (8-core Xeon, load 15-30 from parallel landings, so walls are long; the per-row ns are
the guest's own). Receipts: `bazel-grok/1brc` UPDATES.md, Q7 entry.

**What `vs run` does now.**

- **More than one worker (the default, a worker a core):** `mesh-run`. vs-embed-native builds the threads module's
  native object before the program's first instruction, so a cold run is native from row 1. This was already true on
  main c2b4803b580; E1 above predates it (or ran one worker).
- **One worker (`VS_MAX_THREADS=1`, a one-CPU machine):** `run-module-exec` asks `vs-aot --plan <module>`. The plan
  emits the module's C the way `--build` does, keeps it so the build does not emit it again, and prints
  `<to compile> <files>` against the object cache (`built` when the object is already there). At most
  `VS_NATIVE_FIRST_MISSES` files left (default 64): build, then run native. Otherwise the interpreter tier with
  promotion runs as before. `VS_RUN_ENGINE` still forces either tier.

**Measured, `bin/vs run test/perf/scoreboard/prim_rows.clj 100000` (ns per operation, median):**

| run | long-add | double-add | defn-call-long | hof-call | wall |
|---|---|---|---|---|---|
| fresh clone of main, fresh cache, default workers (mesh), process 1 | 0.566 | 0.565 | 0.550 | 0.536 | 541.6 s |
| same, process 2 | 0.509 | 0.552 | 0.606 | 0.509 | 90.0 s |
| fresh clone of main, one worker, interpreter first (old default), process 1 | 59.7 | 51.5 | 26.7 | 25.6 | 554.4 s |
| fresh clone of main, one worker, `VS_RUN_ENGINE=native`, process 1 | 0.342 | 0.508 | 0.508 | 0.509 | 513.4 s |
| Q7 tree, one worker, a NEW program on a warm object cache (plan: 1 of 563 to compile), process 1 | 0.343 | 0.509 | 0.508 | 0.508 | build 11 s (emit 7.6 + compile 1.4 + link 0.7) |

Most of a fresh clone's wall is the front's compile of the program (21 s to 374 s in the one-worker native run, under
load). Next is the first native build in a fresh cache: clang.wasm's one-time precompile plus 563 compiles, 73-100 s.
Neither cost is the interpreter's. The interpreter-first run spent 554 s for rows 1-8 at 26-60 ns, where native runs
them at 0.34-1.8 ns.
