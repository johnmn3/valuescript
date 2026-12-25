# Where a first launch's time goes (2026-12-25, branch `claude/dreamy-meitner-3h03ct`, pair e355e094286b03a7)

Box: 4 cores. usermanager's first launch on VS: 963 s (`src/hosts/cohost-boot/BENCH.md`). The JVM: 7.4 s.

## A program with one line of its own

`(ns n) (println (+ k 1))`, `vs run`, first launch: 84.1 s (sampled once a second, 2:38 PM UTC). About 16 s in the compile
session, 8 s in the link, 23 s making C, 17 s in cc, 4 s in ld. Its linked module: 30,931,331 bytes, 130,929 functions; by
namespace the largest are vs.analyzer (6.5 MB), vs.macros (3.1 MB), vs.core (2.5 MB), vs.jit-wasm (1.5 MB).

## usermanager's compile, sampled

The session's first 145 requests of this launch, replayed into the dev image with a 5 ms CPU sampler: 35,019 samples. The
launch was stopped after those requests, by a mistake in the measuring script, so the later libraries are not in it.

- First run: 153.2 s for 145 requests, 1,913 top-level forms: 80 ms a form. 79.2 s of the 148.9 s of library loads is VS's
  own source (vs.cap 15.6 s, vs.host.wasi 10.2 s, vs.host.frame 8.8 s, vs.host 8.8 s, javax.crypto.Cipher 5.4 s …).
- In the whole launch, 48 of 144 files and 5,335 of 22,280 lines are VS's own.
- The cost of a form of one size grows from 84 ms to 142 ms over the run (medians, modules of 512-1023 bytes).

| kernel work under the compiler       | share |
| ------------------------------------ | ----- |
| counting and freeing memory          | 37.3% |
| comparing and hashing values         | 18.2% |
| finding a function by its text       | 10.4% |
| writing the session's rows           | 5.2%  |
| sha256                               | 3.8%  |
| everything else                      | 25.2% |

| phase (innermost compiler frame)           | share |
| ------------------------------------------ | ----- |
| emit (vs.jit-wasm, vs.wasm.*)              | 44.7% |
| no compiler frame (session, link, records) | 29.6% |
| analyze, macro lookup, macros, ir          | 24.5% |
| read                                       | 1.3%  |

Atomic instructions: 4.8% of the samples in the 70 hottest functions. Functions compiled at -O0: 0.0% of the samples.

Names: the dev image carries none for kernel functions; they are matched to the shipped builder's by position (a constant
shift of 55, checked by comparing function bodies). A stack is cut at 48 frames, so the inclusive shares in
`functions.txt` are lower bounds.
