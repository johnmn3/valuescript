# U1M — Unit 1 measured: each piece, and the operator's three tradeoffs (2026-11-05 19:12–19:38 ET)

- **Program:** 1BRC vanilla, 500k rows, serial.
- **Pairs:**
  - old: 7ef0932c706badf9, the pre-Unit-1 pair on this branch;
  - new: 6dfaae213161917f / core fa0d7b98983b2324, Unit 1 plus its per-item switches (d896b7465f).
- **Box:** quiet, with nothing else running. Each row is the median of 3 runs.
- **Output:** byte-identical to the C reference in every run.
- **Units:** maxrss is in MiB.

## Inliner off (the `run` row's default)

| setting                                                              | median      | vs old     | vs new   | maxrss      |
| -------------------------------------------------------------------- | ----------- | ---------- | -------- | ----------- |
| old pair                                                             | 50.78 s     | —          | +17.54 s | 1138 MiB    |
| **new pair, everything on (strict flush, key draw on)**              | **33.23 s** | **−34.5%** | —        | **874 MiB** |
| new, lazy-seq frame OFF                                              | 43.34 s     | −14.7%     | +10.10 s | 1138 MiB    |
| new, scope handover OFF                                              | 35.82 s     | −29.4%     | +2.59 s  | 874 MiB     |
| new, log staging OFF                                                 | 35.14 s     | −30.8%     | +1.91 s  | 874 MiB     |
| new, look-up-once (derive) OFF                                       | 34.52 s     | −32.0%     | +1.28 s  | 874 MiB     |
| new, flush gate OFF                                                  | 33.83 s     | −33.4%     | +0.60 s  | 874 MiB     |
| new, all five OFF (= the two unswitched cleanups only)               | 50.51 s     | −0.5%      | +17.28 s | 1138 MiB    |
| **batched flush** (`VS_TALLY_FLUSH=batched`)                         | **30.28 s** | −40.4%     | −2.96 s  | 877 MiB     |
| **key draw skipped while keystream off** (`VS_EEK=skip-when-ks-off`) | **31.50 s** | −38.0%     | −1.74 s  | 874 MiB     |
| batched + key draw skipped                                           | 30.16 s     | −40.6%     | −3.08 s  | 876 MiB     |

### Each piece's own share (leave-one-out against "everything on")

| piece                                                            | share                                               |
| ---------------------------------------------------------------- | --------------------------------------------------- |
| lazy-seq state as a frame, no SHA-256                            | 10.10 s, and the whole memory drop (1138 → 874 MiB) |
| scope handover                                                   | 2.59 s                                              |
| log staging                                                      | 1.91 s                                              |
| look-up-once                                                     | 1.28 s                                              |
| flush gate                                                       | 0.60 s                                              |
| allocator cleanup + inlined `ks_on` (unswitched; old vs all-off) | 0.27 s                                              |

The pieces sum to 16.75 s, against a measured total of 17.54 s; the pieces overlap slightly. Two OFF arms (handover, derive) still pass through one or two extra calls that Unit 1 introduced. Their shares may be overstated by that call cost.

## Counters (one run each with `VS_TALLY_STATS=1`; not timed)

|                          | everything on | batched   | key skip                 | all five OFF     |
| ------------------------ | ------------- | --------- | ------------------------ | ---------------- |
| tally holds              | 13.73 M       | 13.73 M   | 13.73 M                  | 30.75 M          |
| tally drops              | 31.87 M       | 29.72 M   | 31.87 M                  | 51.89 M          |
| zeros                    | 9.06 M        | 7.15 M    | 9.06 M                   | 10.57 M          |
| blocks freed             | 12.07 M       | 10.15 M   | 12.07 M                  | 13.57 M          |
| flush calls (empty ones) | 2.00 M (138)  | 3,041 (5) | 2.00 M (138)             | 11.57 M (9.57 M) |
| flush rounds             | 6.47 M        | 1.32 M    | 6.47 M                   | 7.97 M           |
| won CAS (eek_issue)      | 1.00 M        | 1.00 M    | 1.00 M                   | 1.00 M           |
| key-pool refills         | 124,666       | 16,096    | 0 (1.00 M draws skipped) | 165,487          |

You were right about the bookkeeping. Unit 1 cuts tally holds by 55% (30.7 M → 13.7 M) and drops by 39% (51.9 M → 31.9 M) for the same output. Of the old build's 11.6 M flushes, 9.6 M freed nothing.

## The three tradeoffs

### 1. Batched flush vs strict flush

- **Gain:** −2.96 s (−8.9% on top of Unit 1). Flush calls fall from 2.0 M to 3,041, and key-pool refills from 125 k to 16 k, because fewer flushes advance the epoch. Peak memory +2.5 MiB.
- **Cost:**
  - **Reclamation latency.** Up to T = 1,024 zero-count blocks per thread wait for the unit's toss (or the T-th zero) instead of their own scope's end. For 1BRC that is about 2.5 MiB; for a program whose loop drops large blocks it is up to 1,024 × that block size per thread.
  - **The memory-model text.** It relaxes docs/memory-model.md's per-form freeing (the L24 design of 2026-10-24) for counted-then-dropped intermediates.
  - **Open item, not yet understood:** batched frees 1.9 M fewer blocks over the run (10.15 M vs 12.07 M) and reaches zero 1.9 M fewer times, with the same peak memory. That must be explained before batched becomes a default.

### 2. Skip the key draw while the keystream is off

- **Gain:** −1.74 s (−5.2%). Refills fall to 0, and 1.00 M draws are skipped. The epoch still advances once per won CAS, so reclamation is unchanged: freed and zeros counts are identical.
- **Cost:**
  - When the keystream is off, nothing consumes the key (program_runtime.vs:17681).
  - **Risk:** turning the keystream ON mid-run after skipped draws is not yet tested with the skip armed. The ks_enable tests pass in the default mode only.
  - **Combined with batched it adds only −0.12 s,** because batched already removes most refills.

### 3. Inliner off vs on

Medians of 3 runs. Run 1 with the inliner on pays the Cranelift compile (no code cache yet), which is why its peak memory is higher.

| setting                 | inliner off | inliner on  | change |
| ----------------------- | ----------- | ----------- | ------ |
| old pair                | 50.78 s     | 49.51 s     | −2.5%  |
| new pair, everything on | 33.23 s     | 30.44 s     | −8.4%  |
| new, batched + key skip | 30.16 s     | **27.39 s** | −9.2%  |

- **Gain:** −2.8 s on the new pair, up from −1.3 s on the old one. Unit 1 removed real work, so the call overhead the inliner removes is now a larger share of the run.
- **Cost:**
  - **First run:** it compiles for about 3 s (U0: 0.64 → 3.33 s, 120 MiB → 1.17 GB peak), and the first run peaks at 2.0 GB instead of 0.9 GB.
  - **Code size:** compiled code is about 3× larger (6.6 → 19.4 MB).
  - **Later runs:** they hit wasmtime's code cache and pay neither cost.

## Best measured setting

New pair, batched flush, key draw skipped, inliner on: **27.39 s, 0.88 GiB, output identical to C**, against the starting 50.78 s / 1.11 GiB (−46% time, −21% peak memory). C is 20 ms, so the vanilla program is still ~1,370× slower than C.
