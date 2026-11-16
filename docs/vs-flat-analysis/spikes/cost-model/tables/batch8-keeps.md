# batch 8 — keeps: when a read materializes its caller's scope (Nov 16 2026, 12:46–12:49 AM ET)

`t9/keep.vs`, `t9/batch8.log`; minimum of three plain runs, of two with `-C inlining=y`. The last three rows are the single runs of the fuel-profile programs (400,000 iterations).

| probe | operation | ns/op (min plain) | ns/op (min, -C inlining=y) | B allocated/op | B kept/op | blocks alloc/freed by class (first run) | result | plain runs | plain spread |
|---|---|---|---|---|---|---|---|---|---|
| keep | nth: elements 0..1023 (the table's boxes) | 170 | 101 | 0.0 | 0.0 | c3:3/4 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 73% |
| keep | nth: elements past 100,000 (stored boxes) | 661 | 484 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 9% |
| keep | nth: elements doubles (stored boxes) | 662 | 487 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 24% |
| keep | nth: elements built strings | 669 | 473 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 8% |
| keep | nth: elements the keyword :k | 179 | 101 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 51% |
| keep | nth: elements the literal string "station" | 175 | 99.1 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 59% |
| keep | nth: elements one-item vectors | 675 | 483 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 3% |
| keep | real call answering its argument: a small int | 18.4 | 12.0 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 4% |
| keep | real call answering its argument: a stored box (100000) | 18.6 | 12.3 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 9% |
| keep | real call answering its argument: a vector | 18.4 | 11.9 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 1% |
| keep | real call answering its argument: a keyword | 18.3 | 11.8 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 2% |
| keep | kernel row answering a stored vector: a struct's ref field | 36.8 | 25.9 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 3% |
| keep | (:a m) of a one-key map holding a vector | 4628 | 3258 | 992 | 0.0 | c3:1000003/1000005 c4:600004/600004 c5:1000016/1000014 c7:4/6 | 200000 | 3 | 7% |
| fs_keep | fs_keep | 728 | - | 128 | 0.0 | c3:3/4 c4:4/4 c5:400016/400014 c7:4/6 | 400000 | 1 | 0% |
| fs_onebox | fs_onebox | 538 | - | 160 | 0.0 | c3:400003/400004 c4:4/4 c5:400016/400014 c7:4/6 | 400000 | 1 | 0% |
| fs_proto | fs_proto | 685 | - | 128 | 0.0 | c3:3/4 c4:4/4 c5:400016/400014 c7:4/6 | 400000 | 1 | 0% |

## Fuel-sampling profiles (32 samples each; `t9/batch8.named.log`)

| function on the stack | fs_keep | fs_onebox | fs_proto |
|---|---:|---:|---:|
| fuel for the whole run (400,000 iterations) | 2.9 G | 2.6 G | 2.8 G |
| `program/leg:r.sc` | 97% | 66% | 47% |
| `kernel/tally_scope_toss` | 44% | 66% | 38% |
| `kernel/tally_log_close` | 28% | 59% | 22% |
| `kernel/free_block_off` | 25% | 41% | 19% |
| `kernel/alloc_block` | 6% | 25% | 9% |
| `program/leg:runtime.box-i32` | — | 34% | — |
