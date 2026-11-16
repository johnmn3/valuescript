| function on the stack | fs_helper | fs_nth | fs_f64 | fs_kw | fs_box1 |
|---|---:|---:|---:|---:|---:|
| fuel for the whole run (400,000 iterations) | 4.3 G | 6.3 G | 6.0 G | 22.4 G | 4.8 G |
| `program/leg:r.sc` | 56% | 56% | 56% | 34% | 69% |
| `kernel/tally_scope_toss` | 56% | 56% | 53% | 22% | 69% |
| `kernel/tally_log_close` | 53% | 28% | 34% | 12% | 62% |
| `kernel/tally_flush` | — | 22% | 19% | 6% | — |
| `kernel/free_block_off` | 41% | 22% | 25% | 31% | 47% |
| `kernel/alloc_block` | 16% | 9% | 16% | 16% | 22% |
| `program/leg:r.cy` | — | 19% | 9% | — | — |
| `program/leg:runtime.box-i32` | 28% | 12% | — | — | 31% |
| `program/prog:vs.core/num-add/2` | 16% | — | 12% | — | 12% |
| `program/prog:vs.core/num-mul/2` | 16% | — | — | — | — |
| `vs.core/prog--nth--2` | — | 12% | — | — | — |
| `program/prog:vs.core/rt-field` | — | — | 22% | — | — |
| `vs.core/prog--get--2` | — | — | — | 81% | — |
| `vs.core/-c2-get3` | — | — | — | 72% | — |
| `program/leg:r.cp` | — | — | — | 22% | — |
| `program/leg:r.g` | — | — | — | 12% | — |
| `kernel/xxh3_128` | — | — | — | 12% | — |
| `leg:host.method-call-1` | 6% | — | — | — | — |
| `program/prog:vs.core/rt-map?` | 6% | — | — | — | — |
