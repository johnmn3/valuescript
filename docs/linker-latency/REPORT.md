# Linker latency: per-edit compile + relink (campaign item 10)

Branch `claude/bazel-linker-latency`, cut from `claude/bazel-w3-starlark` @ c3627760. Measured on the box on
2026-11-29, between 3:26 and 3:28 PM ET. The harness is `toolchain/link-latency.vs`; there is no Python or bash in it. Its `time` mode times whole legs, such as the static link.

## What is measured

This is the **dynamic** linker: THE FAST LOOP as procedure.md §1 defines it (steps 2 and 3). Each edit is ONE `eval`
request to THE SESSION, which runs in the **dev image** (`src/vs/kernel/wasm/valuescript-dev.wasm`, key
`f7a16406d0478f27-b5ccd216bf310933`, the landed `:redef` link) under the C embedder
(`term/hosts/c/vs-embed --exec-load abi`). For each edit:

1. The session compiles the edited defn to records.
2. The embedder installs those records into the **running** image, record by record (dynamic-link-abi.md §3–§4). There
   is no mint, no cut and no link.
3. A call in the same request must answer the new body.

Then comes a `stat` fence. Every body is distinct, so the session's per-definition cache always misses.

The harness opens the session on a pipe (`vs.host/proc-open`), the same way `toolchain/fast-loop` starts it.

| case | the edit | the call (must answer) |
|---|---|---|
| `mini` | the miniature's `mini.core/stamp` redefined as `(defn stamp [] :mini.core/e<k>)` | `(mini.app/go)`: a caller compiled **once**, which reaches the new body through the Var (the relink); it answers `:mini.core/e<k>` |
| `pathlast` | core.vs `prog-h-coll-pathlast?`, a leg-needing core form (also fast-loop's case), with `(+ i <k>)` edited | answers `true` for odd k and `false` for even k |

Each case sends one warm request that is not measured, then N edits. Every edit records three timings:

- **total**: the harness's monotonic clock (`System/nanoTime`) from the write to the fence's S row. This is the gated
  number, and it includes the pipe round trip.
- **answered**: the same clock, measured to the request's R row.
- **compile** and **load**: the session's own D row and the embedder's Q row.

## Machine and command

- Machine: the box `grok-bot-vm-524857728`, 8 CPUs (Intel Xeon), 16 GB RAM. Load average was 6.1 to 7.7 during the
  runs because other lanes were working (the `LL-MACHINE` row in each run).
- Tool build: `bin/vs compile toolchain/link-latency.vs -o <lane>/tools/link-latency.wasm` (~35 s).
- Embedder (corrected provenance): **not built from this branch**. `term/hosts/c/vs-embed` here is a byte copy of
  `/workspace/bazel-vs-impl/lanes/starlark-gen/work/term/hosts/c/vs-embed`; both copies have sha256
  `a07b7a2488263819910ee1f563cbc4fca1afc2a2fde96037afc26ad82cb81ed1`. That binary's mtime is 2026-11-28 9:13:35 PM ET.
  At that moment its worktree was at fd0e3e4a80d2695175abbbf15d74a0355552c666 (reflog: 9:11:39 PM, before the next
  commit at 9:15:36 PM). The four inputs in that tree have the same git blobs as at c3627760 and at this branch:
  - `vs-embed.c` b4d1810f05bbfc19e062ce10a29c5d39d3dfea71 (last changed in de7bfb594370e8642766bab9f674fcc3671e4035);
  - `bench.c` 7d038ecbfbba831d1fccdd54c810a14526bc3622;
  - `mesh.c` a1eba807be3c82bd8ab23c39bc9cce9f34a29b8a;
  - `build` b0ee6ba988fc5be04e96dd76abd2d14ee3c1eecd.

  Their worktree files have mtime 9:05:28 PM ET, before the binary. So the binary comes from the same source text,
  linked against the wasmtime 45.0.1 C API in `~/.cache/vs-hosts`. Rebuilding it here was not attempted. There is no
  .vs build route for vs-embed: `toolchain/build-census.vs` lists it as an input/output only, and the one build route
  is the bash script `term/hosts/c/build`, which this lane does not run.
- Launcher: `spike/chicory-selfhost/aot/out/vs-aot`, built by `aot/build.c` (~12 s).

```
flock /workspace/bigjob.lock spike/chicory-selfhost/aot/out/vs-aot --host --inherit-env --dir /::/ <tools>/link-latency.wasm \
  --root <tree> --embed <tree>/term/hosts/c/vs-embed --work <scratch>/ll --n 40 [--tsv <file>]
```

Each run is n = 40 edits per case, 80 edits in all. There were four runs, each in its own fresh session, and each takes
about 11–12 s of wall time including the embedder's start. The raw rows are in `runs/{run1,run2,run3,gate}.out`, with
one TSV row per edit in `runs/*.tsv`.

## Numbers (ms)

| run | case | n | min | median | p95 | max | session compile med | install (Q) med |
|---|---|---|---|---|---|---|---|---|
| 1 | mini | 40 | 102.9 | 106.3 | 108.5 | 108.8 | 92.6 | 3.3 |
| 1 | pathlast | 40 | 143.0 | 146.1 | 172.3 | 190.9 | 92.0 | 3.8 |
| 1 | **all** | 80 | 102.9 | 108.8 | **151.2** | 190.9 | 92.5 | 3.6 |
| 2 | mini | 40 | 103.3 | 106.9 | 116.4 | 146.4 | 92.6 | 3.5 |
| 2 | pathlast | 40 | 143.6 | 145.8 | 155.3 | 180.0 | 91.3 | 4.0 |
| 2 | **all** | 80 | 103.3 | 143.6 | **153.9** | 180.0 | 91.9 | 3.8 |
| 3 | mini | 40 | 103.9 | 107.0 | 122.4 | 145.0 | 92.8 | 3.5 |
| 3 | pathlast | 40 | 143.7 | 146.2 | 161.7 | 218.7 | 91.7 | 4.0 |
| 3 | **all** | 80 | 103.9 | 143.7 | **155.5** | 218.7 | 92.4 | 3.8 |
| gate (load 7.65) | **all** | 80 | 104.5 | 144.9 | **182.5** | 251.5 | 96.5 | 6.9 |
| gate re-run on the committed harness edbceb00, 3:43 PM ET (load 3.56) | **all** | 80 | 104.1 | 145.3 | **160.3** | 183.3 | 93.7 | 4.0 |
| final gate on fc115f69 (helpers in vs.toolchain.link-latency), 4:06 PM ET (load 2.81) | **all** | 80 | 102.3 | 139.9 | **152.3** | 180.9 | 92.3 | 3.6 |

All six runs answered **480/480 right**, with 0 E rows, 0 X rows and 0 trapped L rows.

Where the time goes in a single edit:

- **The session's compile of the form (~92 ms) dominates.**
- Installing the records into the running image takes ~3–4 ms (Q row). This includes the Cranelift compile of 2–3
  small record modules at ~0.6–1.2 ms each (L rows).
- The call itself takes microseconds.
- `pathlast` adds ~40 ms after the D row and before the R row, compared with `mini`. The next section breaks it down.

## Where pathlast's extra ~40 ms goes (measured)

Each row in `<work>/rows` now carries its arrival time, in µs after the request's write. I added diagnostic cases
(`--cases`, not in the gate's set): `runs/diag-cases.out` (n = 20 each) and `runs/diag-core-fresh2.out` with its
timed rows `runs/diag-core-fresh2.rows`. The gap measured is from the session's D row to the embedder's first L row:

| case (n = 20) | what the edit is | total med | compile med | D row → first L row |
|---|---|---|---|---|
| pathlast | core member `prog-h-coll-pathlast?` redefined and called | 149.6 | 93.7 | ~50–54 ms |
| pathlast-nocall | the same redefinition; the call names nothing of it, `(str k)` | 140.7 | 86.5 | ~49–51 ms |
| core-fresh2 | a **new** vs.core fn `ll-probe2 [sn i]` with pathlast's body | 147.4 | 92.8 | ~50 ms |
| core-fresh | a new vs.core fn `(defn ll-probe [] k)` | 96.4 | 82.1 | ~9 ms |
| user-fresh | the same new fn in `user` | 118.4 | 104.0 | ~9–11 ms |
| mini | `mini.core/stamp` (a constant body) | 117.2 | 102.5 | ~9 ms |

What this shows:
- **It is not install.** The Q row (the embedder's clock, starting at the delta frame) is ~3.5 ms in every case. The
  first L row compiles in ~1 ms.
- **It is not dependents.** Every case installs 3 records (the R row's fields). `pathlast-nocall` pays the gap with no
  caller in the request.
- **It is not redefinition, and not the namespace.** A brand-new vs.core fn with pathlast's body pays the same ~50 ms;
  a new constant fn in vs.core pays ~9 ms.
- **It tracks the body.** pathlast's body names four numeric legs, `num-ge`, `num-add`, `num-lt` and `num-sub` (its
  Y rows). core-fresh2's warm request has a two-leg body, `(>= (+ i -1) sn)`: 117.6 ms total against 90.2 ms compile,
  so ~24 ms beyond compile and install against ~50 ms for four legs. That is one request, so read it as consistent
  with a per-leg cost, not proof.
- **Where it sits.** The time falls inside THE SESSION, after it prints its D row and before its delta frame reaches
  the embedder (vs-embed.c starts Q's clock when it parses the frame). It is not the analyzer's compile, which the D
  row covers.

The work this points at is in the session or kernel's post-compile step, which emits the stream for a leg-needing body.
Those are kernel sources, so the analyzer, core and kernel were not changed here.

The **relink** is a Var publication. `mini.app/go` is never recompiled, yet it answers each new `stamp` body.

## The static leg: pair production (three runs)

The static link is `toolchain/vs-build.vs build <tree> --link <work>`. The tool was compiled with `bin/vs compile`
and run under `vs-aot --host`. The harness's `time` mode timed it (`runs/static-link{,-r2,-r3}.{time,out}`). Run 1 (times in ET):

| step | ET | s |
|---|---|---|
| start to plan: vs-aot's native build of vs-build.wasm (~29 s) plus the records check for the stale set | 3:33:35 to 3:35:19 PM | ~104 |
| records check: 18634 · stale 0 · doubled 0 | 3:35:19 to 3:36:25 PM | 66 |
| linkstream plus `toolchain/byform-link`: byform VALID 19,118,325 B, sha f7a16406d0478f27 | 3:36:25 to 3:43:12 PM | 407 |
| **total** (load 4.9) | | **577.2** |

All three runs, one at a time under `/workspace/bigjob.lock`, with `df -h` checked first (23 GB free, then 21 GB):

| run | ET | load | start + plan | records check | linkstream + byform-link | **total s** | byte check against the installed builder |
|---|---|---|---|---|---|---|---|
| 1 | 3:33:35–3:43:12 PM | 4.9 | ~104 (includes vs-aot's ~29 s native build of vs-build.wasm) | 66 | 407 | **577.2** | the link's own line only: `byform VALID 19118325 B sha f7a16406d0478f27` (the size and the 16-hex sha match `valuescript.wasm`); that run's output was removed before a full cmp |
| 2 | 3:45:56–3:52:21 PM | 3.8 | ~75 | 58 | 251 | **384.6** | **cmp: byte-identical**; sha256 f7a16406d0478f27f7740dc58af89b58665227478c30016310ecd5514be90a8b |
| 3 | 3:52:21–3:58:33 PM | 4.4 | ~73 | 51 | 248 | **372.5** | **cmp: byte-identical**; the same sha256 |

- The installed `src/vs/kernel/wasm/valuescript.wasm` has sha256
  f7a16406d0478f27f7740dc58af89b58665227478c30016310ecd5514be90a8b. **Every byte-for-byte check run (2 and 3) matched**;
  run 1 matched on size and sha prefix.
- Run 2 overlapped this lane's two short suite runs (~30 s and ~60 s, not under the lock), so it carries a little
  contention. The run-1 total includes the one-time native build.
- The static leg is seconds-scale, about 4,000× the dynamic edit, so it gets no millisecond gate. Its price-ledger rows
  are `link` 533 s and `probe-pair` 360 s.
- The harvest leg (session-start harvest of one edited form) was not re-measured. Its ledger figure is 22.3 s for one
  core.vs form.
- A builder-image session compiles the miniature's `stamp` edit to records (records only, no install) with a D row of
  36.2 ms (an exploratory `session-start exec` run, n = 2, not committed).

## Proposed gate

```
vs-aot --host --inherit-env --dir /::/ link-latency.wasm --root <tree> --embed <tree>/term/hosts/c/vs-embed --work <scratch> --n 40
```

The run is **GREEN** (exit 0) only when all of these hold:

- all 80 answers are right;
- there are no E, X or `ran-trapped` rows;
- the **p95 of the per-edit total is ≤ 250 ms**;
- **every edit is under 1000 ms**.

Anything else is RED (exit 1). The last line prints the verdict:
`LINK-LATENCY: <right>/<n> right · <b> bad rows · total p95 <ms> (gate <= 250) · max <ms> (gate < 1000) -> GREEN|RED`.

- **Why 250:** the measured p95 was 151–156 ms at load ~6–7, and 182.5 ms at load 7.65. 250 ms leaves roughly 35–60%
  headroom on a shared box, and catches a regression that adds ~70 ms or more to the typical edit.
- **Why 1000:** that is prices.tsv's existing t-edit bar (`t-edit` 0.556 s, bar < 1 s).

Both thresholds are flags (`--p95-ms`, `--max-ms`) if a quieter machine warrants a tighter number.

## Limits

- The dev image must already be present. Here it is the committed landing's image. `vs build --dev-image` (~618 s)
  makes it when it is missing.
- The embedder is built by `term/hosts/c/build`, which is outside this harness (see the corrected provenance above).
- The gate measures the dynamic path only. The static pair is seconds-scale and has no millisecond gate.
- The pure helpers now live in `src/vs/toolchain/link_latency.vs` (`vs.toolchain.link-latency`): `ms`, `rank`,
  `summary`, `stat-line`, `row-event`, `fold-event`, `read-request` and `verdict`.
  - Their suite is `test/vs/link_latency_test.vs`, **63 passed, 0 failed** (`VS_ENGINE=wasmtime bin/vs test -v`).
  - The namespace carries no records: the compiled-wasm records check reads definitions 18634 · stale 0 · doubled 0.
  - The new src file moved `build/targets.edn` to 522 targets and `bazel/gen` to stamp d6715891. Both were
    regenerated; check-build-gen-fresh passes both halves, and check-key-table reads generator = engine B 522/522.
  - The gate's 13-file suite reads 694 assertions, 13/13 pass.
