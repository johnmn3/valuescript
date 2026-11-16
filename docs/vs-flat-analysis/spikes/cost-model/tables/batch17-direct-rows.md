# batch 17 — the kernel's reader rows called directly, beside the public fns (Nov 16 2026, 1:08–1:09 AM ET)

`t15/direct.vs`; minimum of three plain runs, of two with `-C inlining=y`; every index a let-bound raw local, every value nil-tested.

| probe | operation | ns/op (min plain) | ns/op (min, -C inlining=y) | B allocated/op | B kept/op | blocks alloc/freed by class (first run) | result | plain runs | plain spread |
|---|---|---|---|---|---|---|---|---|---|
| direct | (nth v j): small ints | 166 | 107 | 0.0 | 0.0 | c3:3/4 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 74% |
| direct | (vs.core/vector-nth2 v j): small ints | 91.9 | 56.3 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 56% |
| direct | (nth v j): stored boxes past 100,000 | 653 | 488 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 3% |
| direct | (vs.core/vector-nth2 v j): stored boxes past 100,000 | 90.9 | 57.1 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 3% |
| direct | (nth v j): stored doubles | 650 | 480 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 15% |
| direct | (vs.core/vector-nth2 v j): stored doubles | 92.4 | 55.0 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 5% |
| direct | (nth v j): one-item vectors | 671 | 486 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 16% |
| direct | (vs.core/vector-nth2 v j): one-item vectors | 93.3 | 55.0 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 4% |
| direct | (aget a j): int-array, small ints | 98.8 | 53.8 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 4% |
| direct | (vs.core/rt-aget1 a j): int-array, small ints | 53.7 | 24.2 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 5% |
| direct | (aget a j): double-array, stored doubles | 568 | 399 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 5% |
| direct | (vs.core/rt-aget1 a j): double-array, stored doubles | 52.4 | 24.5 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 3% |
| direct | (aget a j): byte-array, negative bytes | 561 | 422 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 2% |
| direct | (vs.core/rt-aget1 a j): byte-array, negative bytes | 52.8 | 26.5 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 3% |
