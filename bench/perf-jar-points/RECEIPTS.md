# TD-8 PERF — scoreboard rows 16 and 18 (jar execution points), with row 17 as the comparison point

2026-11-30, 05:24–05:26 ET, branch `claude/perf-jar-points`. The harness is at `efb8796860`, and the raw logs are in
`runs-2026-11-30/` (one file per process set; every REP line carries load1 at its start and end).

- **Machine (read firsthand, `machine.txt`):** the grok box `grok-bot-vm-524857728`, 8 cores (Intel Xeon), 16 GB,
  OpenJDK 21.0.13.1, wasmtime 45.0.1. It is **not** "M5, 10 cores", and it is not Perf-C's 4-core `vm`, so these
  numbers are not directly comparable to the §1 rows.
- **Load:** load1 was **8.5–11.6** throughout. The G0.1 pipeline (pid 270733) ran concurrently and was not
  touched. Treat every number as a loaded-box number; the shape (ratios) carries further than the absolutes.
- **Programs:**
  - *mini*: `test-fixtures/build/w7-invs/mini-core-print-42.jar` (jar sha256 b9e5326c…, leg 5169e7ba…).
    Its stdout is `42\n`.
  - *fib*: `test-fixtures/build/jit/bench/fib.wasm` (1,840,167 B, `(fib 27)`), packed as a jar by
    `jar-points pack`. That jar is fib.jar, sha256 190543d6…, leg ad15fceb…, under mini's caps.edn grant.
    Its stdout is `196418\n`.
- **Runs:** three separate processes per point. Each process does rep 0 (cold) plus 5 timed reps (warm). Each cell
  below gives the median of the three per-process medians, followed by the min–max over all reps of all three
  processes. Times are wall-clock ms.

## Commands (cwd shown)

```
# harness  (hosts/jvm)
clojure -M:jar-points machine
clojure -M:jar-points pack ../../test-fixtures/build/jit/bench/fib.wasm fib //test-fixtures/build/jit/bench:fib \
        ../../test-fixtures/build/w7-invs/mini-core-print-42.jar /workspace/perf-tmp/fib.jar
clojure -M:jar-points spawn <reps> <cwd> -- <argv…>          # every process below ran under this (load1, wall)

# row 16, in-VS: the stand-in, vs.toolchain.invs-runner/run-jar!  (/workspace/w6b)
bin/vs compile bench/perf-jar-points/invs_points.vs -o /workspace/perf-tmp/invs_points.wasm
wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --dir /::/ \
        /workspace/perf-tmp/invs_points.wasm <jar> 5

# row 17, wasmtime: the argv vs.toolchain.invs-runner/wasmtime-plan prints  (cwd = the leg's dir)
wasmtime run -S cli=y -S inherit-network=n -S tcp=n -S udp=n -S allow-ip-name-lookup=n -S http=n -S keyvalue=n \
        -S inherit-env=n -S inherit-stdin=y -S inherit-stdout=y -S inherit-stderr=y --dir .::/ print-42.wasm
#   fib: the same argv plus the four -W feature flags above (see the reach finding)

# row 18, JVM through the W7-B JIT cache: vs.host.endive-jit/run-jar --run-export _start  (hosts/jvm)
clojure -M:jar-points-1cpu jvm <jar> vs /workspace/perf-tmp/cache-<x>-<i> 6     # fresh cache per process
clojure -M:endive-jit <jar> --cache /workspace/perf-tmp/cache-<x>-1 --leg vs --run-export _start   # jvm-plan argv, fresh JVM, hit
clojure -M:endive-bench ../../test-fixtures/build/jit/bench/fib.wasm --mode jit --reps 6          # W7-B bench, no cache
```

## Rows

| point | program | cold (rep 0 / first run) | warm | process wall | output |
| --- | --- | --- | --- | --- | --- |
| **16 in-VS** (`:vs-interp-standin`, in-process) | mini | 21.7 (21.2–31.5) | **21.3** (20.6–26.4) | 370–409 (the probe hosted on wasmtime) | `42\n` ×18 |
| **16 in-VS** | fib | — | — | 553 to refusal | **REACH: refused**, `:invs-runner/unsupported-op`, opcode 2 outside the stand-in slice |
| **17 wasmtime** (a fresh process per run) | mini | 12.2–28.2 (first run in each set) | **6.2** (4.5–28.2) | same | `42\n` ×18 |
| **17 wasmtime** (+ `-W` features) | fib | 70.2–85.1 (first run in each set) | **72.2** (65.0–85.1) | same | `196418\n` ×18 |
| **18 JVM, JIT cache**, in-process | mini | 195.3 (193.4–217.0): MISS, compile + record | **7.5** (4.5–18.6): HIT | 1,154–1,401 | `42\n` ×18 |
| **18 JVM, JIT cache**, a fresh JVM per run | mini | — | **1,308** (986–2,667): HIT | same | `42\n` ×3 |
| **18 JVM, JIT cache**, in-process | fib | 3,625 (3,425–3,974): MISS | **1,271** (903–1,790): HIT | 10,059–12,012 | `196418\n` ×18 |
| **18 JVM, JIT cache**, a fresh JVM per run | fib | — | **2,418** (2,348–2,992): HIT | same | `196418\n` ×3 |
| 18, reference: endive-bench (no cache; parsed module and factory reused) | fib | 3,530 (3,239–4,691) | **237.6** (196.3–349.9) | 5,216–7,505 | reach true ×18 |

## What the rows say

1. **Row 16 (in-VS) is measured for the miniature jar only.**
   - It runs at ~21 ms a run: ~3.4× wasmtime's whole process (6.2 ms) and ~2.8× the JVM's in-process cache hit
     (7.5 ms).
   - Its reach is the stand-in's MVP i32 slice. fib, a `vs compile` leg, is refused by opcode (2 = `block`). That
     is reach, not performance; no timing is claimed for fib in-VS.
2. **Row 18 (JVM through the JIT cache) is measured.**
   - A cache hit removes the compile: fib MISS 3,625 → HIT 1,271 ms in-process; mini 195 → 7.5 ms.
   - The fib HIT is still ~5× endive-bench's warm 238 ms. `run-jar` re-parses the 1.8 MB module and reloads the
     artifact on every call, and the bench's cold parse alone was 656–848 ms. This is the likely remainder; I did
     **not** decompose it.
   - A fresh JVM per run adds ~1.1–1.3 s of JVM and Clojure start-up (mini 1,308 ms; fib 2,418 ms).
3. **Row 17 (wasmtime) is the fastest point** for both programs: mini 6.2 ms, fib 72.2 ms. That holds for any
   single run that starts a fresh process.
4. **Reach finding, not a fix:** for a compiled VS leg (fib), `invs-runner/wasmtime-plan`'s argv exits 1 with
   `failed to parse WebAssembly module` (`fib-wasmtime-planner-argv.txt`). The argv carries the grant flags but not
   the `-W threads/shared-memory/exceptions/max-wasm-stack` features those legs need. The mini leg needs none.
   The planner is cohost's and I have not touched it; this is reported for its owner.
5. **Pending:** the 4-core `vm` re-run at Perf-C's load (0.2–1.0), and the in-VS fib row, which needs an engine
   beyond the stand-in.
