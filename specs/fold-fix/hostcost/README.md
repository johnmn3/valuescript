# The mesh host's own cost

A mesh run's wall clock starts before the program does. On pair 9 the ledger put the host at 61 ms of a 221 ms
m5/4w run (`../PROGRESS.md`, 8:05 PM ET entry: python boot 11, `import wasmtime` and config 18, `Module()` from the
cache 21, instantiate and spawn 4, plus ~15 after `_start`). This directory is that cost taken apart, cut, and
measured again. Branch `claude/1brc-fixed-costs-4xc6x4`, cut from `grok/1brc-fold-fix` at `ebad5194`.

Nothing here touches the pair: the host is tooling, and every figure below is on programs the pair already built.

## The four bars on pair 9, with and without it

Pair 9's landed files are banked on atom.broker `claude/upbeat-fermi-4xc6x4` (`specs/fold-fix/pair9/pair`: builder
9bbdffd5, core dca2fa35, kernel b8e2bf4c). Installed in a work tree here, `vanilla_main.vs` and `bench_stream.vs`
compiled with it, and timed by `ab.py` on this box (4 cores, load1 about 1, its own 500k- and 5M-row inputs — not the
pinned files, which are not reproducible; every answer checked against cfast's on the same file). Best of 9, launch
to exit; `bars-pair9-2026-11-15.txt` is the log.

| vanilla | old host | Python host | C host | cfast |
|---|---|---|---|---|
| m5, 1 worker | 412.9 ms, 82.6 ns/row | 298.1, 59.6 | **271.6, 54.3** | 96.3 |
| m5, 4 workers | 308.8 ms, 61.8 ns/row | 225.7, 45.1 | **201.3, 40.3** | 38.4 |
| v500k, 1 worker | 238.8 ms | 165.0 | **147.4** | 11.0 |
| v500k, 4 workers | 228.9 ms | 167.4 | **139.8** | 9.5 |

| bar | on the C host, this box | |
|---|---|---|
| 1: at most 113 ns/row at 1 worker, 30 at 4 | m5: 54.3 and 40.3 | 1 worker passes; 4 workers does not (it was 61.8) |
| 2: vanilla's fold at most 1.1 times bench_stream's | m5: 156 vs 242 ms at 1 worker, 78 vs 102 at 4; v500k: 31 vs 28, 27 vs 14 | passes at 5M rows; 1.11 and 1.9 times at 500k |
| 3: C's speed at 5M rows | 271.6 vs 96.3 ms, 201.3 vs 38.4 | 2.8 and 5.2 times |
| 4: a repeat faster than C cold | no reuse is in effect | no |

Of the 201 ms at 4 workers, the fold is 78 and the host 5. A hello on the same pair is 40 ms, and vanilla's format
phase reads 54–68 ms here on pair 9: start-up and formatting are about 90 ms of the 201.

## What was cut

Measured 2026-11-15 on an idle 4-core box (load1 under 1), Python 3.13.18, wasmtime 45.0.0 (the wheel) and 45.0.1 (the
c-api tarball), best of 12 unless a table says otherwise.

| step | before | after | how |
|---|---|---|---|
| the engine's Python layer | `import wasmtime` 41 ms | 6.7 ms | `term/hosts/wasmtime/vs_wt.py` binds the wheel's own library directly: `import ctypes` 5.2 ms, the load 1.5 ms, the ~45 calls the host makes |
| the compiled module | `Module()` through the compile cache, 15–21 ms | 0.8 ms | the module's compiled form mapped from a file the host keeps (`load_module`, `aot_path`) |
| five instances | 5–9 ms, made by five threads at once | 2 ms | made and stamped one after another by main's thread, from one linker |
| the sidecar | `import json` 8 ms | under 0.1 ms | `parse_sidecar` reads the flat object transform.py writes |
| the host's own bytecode | 3.6 ms, compiled from source every run | 0.3 ms | the body is a module (`vs_mesh_host.py`); `vs-mesh` only starts it |
| `threading` | 3.8 ms | 0 | plain locks |
| `site` | 3.6 ms | 0 with `python3 -S` | the host finds the library without it |
| the interpreter itself | 8 ms | 2 ms | `term/hosts/c/vs-mesh`: the same host in C, over the prebuilt libwasmtime, as `vs-embed` already is |

The five-thread row is the one that is not obvious. Each instance costs 0.2–0.5 ms made alone. Made by five threads at
once, each took 1.3–1.9 ms and its five id calls another 3.3–4.0 ms: every short call into the engine releases
Python's lock, and with five threads doing sixty such calls each, every one of them waits for a turn to take it back.

Two things looked like cost and were not:

- **Teardown.** The host's own exit, from `_start` returning to the process ending, is 0.4–0.6 ms plus about 1.5 ms of
  the kernel unmapping. The ledger's "~15 ms after `_start`" is mostly the ladder's clock: `pair7-ladder.sh` reads the
  time with `python3 -c 'import time; print(time.time())'`, and the second read's interpreter start (8–12 ms) lands
  inside every row, cfast's included. `ab.py` here times with one clock in one process.
- **Thread spawn.** Four 128 MiB-stack threads are 0.3 ms.

One was a dead end: the stock `wasmtime` CLI can run threads by itself (`-S threads`), which would need no host at
all, but 45.0.1 prints that the flag "will be a hard error in Wasmtime 47.0.0". Not built on.

## The result

`ab.py`, whole runs launch to exit, the ladder's environment, hosts taking turns, a run counted only when it exits 0
with the answer's hash equal to cfast's. Programs compiled by pair 8 (this box has no pair 9 or 10).
`ab-python-host-2026-11-15.txt` and `ab-four-hosts-2026-11-15.txt` are the logs.

| row | old host | Python host | Python host, `-S` | C host | cfast |
|---|---|---|---|---|---|
| hello 1w | 112.7 ms | 54.7 | 53.9 | **36.7** |  |
| hello 4w | 115.4 ms | 57.9 | 53.5 | **38.7** |  |
| vanilla v500k 1w | 250.7 ms | 177.3 | 178.4 | **157.8** | 11.6 |
| vanilla v500k 4w | 234.2 ms | 167.9 | 156.6 | **148.5** | 10.8 |
| vanilla m5 1w | 537.8 ms | 481.4 | 438.1 | **434.0** | 93.4 |
| vanilla m5 4w | 344.6 ms | 250.4 | 258.1 | **260.9** | 32.3 |

Best of 11, in ms. Against the old host the C host is 76–104 ms less on every row and the Python host 56–94. On
m5 at 4 workers the two new hosts read the same (250–261): that row's own spread on this box (4 cores, about 2.4 of
them real) is wider than the 15 ms between them, which the hello rows show cleanly.

`VS_MESH_TIMES=1` prints where a run's host time went, on either host. A hello at 4 workers on the C host:

```
vs-mesh: times native workers=4 from=2.0 bind=0.0 engine=0.2 module[aot]=0.8 inst=1.0 run=37.4 end=0.4
```

`from` is the launcher's clock to `main` (given as `VS_MESH_T0=$EPOCHREALTIME`), `run` is `vs_thread_init` and
`_start`. Four milliseconds of host, and 33–37 of a program that prints one line: what is left is the program's own
start, which is the pair's.

## To time the bars with it

In the bars' tree (`$W/tree/vs`), with this branch merged:

```bash
term/hosts/c/build
```

```bash
VL_HOST=c PFX=10c bash specs/fold-fix/pair9/bars-p9v.sh
```

The ladder takes the C host by itself once it is built (`VL_HOST=python` asks for the other); so does `vs mesh`
(`VS_MESH_HOST=python`). Each row prints `host=` and `clock=`.

## How to use it

Nothing changes for a caller: `python3 term/hosts/wasmtime/vs-mesh <module> --workers N -- args` is the same command,
with the same exit codes and crash lines. The first run of a module that has sat for two seconds compiles it and keeps
the compiled form under `~/.cache/vs-mesh/`; later runs map it.

- `VS_MESH_DIRECT=0` — the `wasmtime` package's own layer instead of the direct binding (also what runs when the
  installed library is not the pinned 45.0.0, and off Linux unless `VS_MESH_DIRECT=1`).
- `VS_MESH_NO_AOT=1` — compile through the engine's cache every run, as before.
- `python3 -S` — 3.6 ms less.
- The C host: `term/hosts/c/build` once (cc and the c-api tarball it fetches and checks; no Rust), then
  `term/hosts/c/vs-mesh <module> --workers N -- args`.

On a Mac (`../mac/run-bars-mac.sh`): the Python host runs there as it is. The direct binding is off by default off
Linux, where it has not been run, so the host takes the package path and still keeps the compiled module, makes the
instances on one thread and reads the sidecar itself; `VS_MESH_DIRECT=1` asks for the binding. Under `python3 -S` in
a venv the host calls `site` itself when the package is not on the path. bash 3.2 has no `$EPOCHREALTIME`, so the
ladder's rows there stay `clock=python`. `term/hosts/c/build` fetches the Linux x86_64 c-api tarball only; the C host
is not built on a Mac by it.

## What holds it

`test-hosts/wasmtime/mesh_host_test.py`: the host's contract on hand-written modules — twelve ways a run ends or is
handed its ids, argv and stdout, a missing sidecar, a file that is no module, and the kept compiled form (not kept
while young, kept once settled, reused, never used for a module rewritten under the same path, replaced, off). It runs
every case on the direct binding, the package path and the C host. PASS on all three here; the host before this work
passes the same protocol cases.

## The kept compiled form

A compiled module is native code, so the file is one the host wrote itself, in the user's cache directory, never one
found beside the module. Its name is `<who>-<stamp>.cwasm`: `<who>` hashes the module's path, the engine and the
settings that change code (so the two hosts, on two engine versions, never read or evict each other's); `<stamp>`
hashes device, inode, size, mtime and ctime in nanoseconds. That stamp is what git's index trusts for "unchanged", and
it has git's blind spot — two writes inside one timestamp tick carry one stamp — so, like git, the host does not trust
it for a file written a moment ago: a module younger than two seconds is compiled through the engine's own cache and
not kept. Keeping a form removes this module's forms of earlier stamps, a killed run's partial file, and any form
nobody has read for thirty days.

## The direct read

Reading the input was the other cost that was the host's. The engine's WASI answers a read into a shared memory
64 KiB at a time, each through its blocking pool: m5.txt (68.5 MB) took the row fold 1,046 `pread64` calls of 65,536
bytes and 20,214 futex calls (strace), about 60 ms of a 204 ms one-worker fold. `fd_pread` asks for bytes at an
offset and nothing else, so the host answers it itself (both hosts, the same design), one read for each buffer the
program hands it — for a file it can show is the same one: the path the engine's own `path_open` opened under the preopen,
opened again here read-only, a regular file whose size and mtime to the nanosecond are what the engine's
`fd_filestat_get` says of its fd. Anything else, and every other call, is the engine's, unchanged.
`VS_MESH_DIRECT_READ=0` turns it off.

On and off taking turns, best of 11, m5, every answer equal to cfast's (`ab-direct-read-2026-11-15.txt`):

| program | workers | wall off | wall on | fold-ms off | fold-ms on |
|---|---|---|---|---|---|
| v2d8 (the scope-free row helpers, by hand, pair 8) | 1 | 303.4 | **278.1** | 194 | 158 |
| | 4 | 210.2 | **182.9** | 95 | 66 |
| vanls (pair 8's emitted path) | 1 | 447.7 | **407.2** | 320 | 285 |
| | 4 | 256.2 | **233.4** | 140 | 110 |

25–40 ms off every 5M-row run, at either worker count (the table is the C host; the Python host's fold-ms on the
same program read 214–223 off and 181–184 on at one worker, 103–110 and 93–94 at four). It needs no pair:
`wasi/pread!` is what the row fold and bench_stream already call.

## The bars' ladder

`../pair7/pair7-ladder.sh run` takes `VL_HOST=python` (the default, now started with `-S`) or `VL_HOST=c`, and prints
which on the row. Its clock is bash's `$EPOCHREALTIME` where bash has one; the row says `clock=bash` or
`clock=python`. Rows timed with the old clock carry an interpreter's start (8–12 ms here) that these do not, on the
cfast rows as well as the program's, so a row from before this change and a row after it are not the same measure.

## What is left: the program's own start

With the host at 4 ms, a program that prints one line still takes 33–37 ms, all of it inside `_start`. The C host can
say where (`VS_MESH_PROFILE=<file>`, the engine's guest profiler; `profile_top.py` names the frames through the
program's `.names` and the kernel module's exports). `boot-profile-hello-pair8.txt` is hello on pair 8:

| where | share of `_start` |
|---|---|
| `program/leg!intern` → `string_intern`: the 851 names the linked code refers to, interned one at a time before the first form | 64% |
| … of which `hm_assoc`'s path copy sealing each node it writes (`seal_block`, SHA-256 of the node's image) | 54% |
| … of which the SHA-256 compression function itself | 44% self |
| the kernel's own boot (`vr-set`, `kcas`) | 10% |
| `leg:def.set`, 117 vars (again `hm_assoc` and its seals) | 10% |
| the first forms' scope closes (`tally_flush`) | 9% |

One intern is cheap to describe and expensive to do: the table is a persistent HAMT in an atom, so each new name
path-copies the root and one child, and each of those two nodes is sealed whole — about 2 KB through SHA-256 a name,
1.7 MB for the 851.

A what-if, not a change: the same module with `seal_block`'s body emptied (wasm2wat, edit, wat2wasm) starts in
22–25 ms instead of 34–37, and still prints its line. So the seal is 12 ms of the 33; the other 21 are the copies,
the atom swaps and the tally's work for the same 851 inserts and 117 defs.

The same profile on vanilla (pair 8, v500k, 1 worker) puts `leg:r.sc` (scope close, `tally_scope_close` and
`tally_flush`) at 35% of the run, `string_intern` at 15% and `seal_block` at 13%.

Neither is the host's to fix. They are named here with their receipts because they are what stands between the
pair and Bars 3 and 4 once the host is out of the way: every `assoc` that writes a node pays the node's SHA-256 at
once, whether or not anything ever reads the digest.
