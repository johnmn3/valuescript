| probe | operation | ns/op (min plain) | ns/op (min, -C inlining=y) | B allocated/op | B kept/op | blocks alloc/freed by class (first run) | result | plain runs | plain spread |
|---|---|---|---|---|---|---|---|---|---|
| fields | int32 field (small) + sum | 11.2 | 7.5 | 0.0 | 0.0 | c3:3/4 c4:4/4 c5:15/14 c7:4/6 | 1400000 | 3 | 93% |
| fields | int32 field (small), nil-tested | 25.8 | 17.1 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 99% |
| fields | int32 field (100000) + sum | 11.4 | 8.0 | 0.3 | 0.3 | c3:4/6 c4:4/4 c5:15/14 c7:4/6 c15:+65536B | 20000000000 | 3 | 93% |
| fields | int32 field (100000), nil-tested | 617 | 332 | 160 | 0.0 | c3:200003/200005 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 27% |
| fields | float64 field + double sum | 1496 | 1037 | 192 | 0.0 | c3:400003/400005 c4:4/4 c5:200016/200015 c7:4/6 | 500000.0 | 3 | 22% |
| fields | float64 field, nil-tested | 581 | 354 | 160 | 0.0 | c3:200003/200005 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 11% |
| fields | boolean field as an if test | 50.4 | 24.4 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 23% |
| fields | ref field, nil-tested | 37.1 | 24.4 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 10% |
| fields | (:px r) keyword read of a struct, nil-tested | 4356 | 2816 | 512 | 0.0 | c3:400003/400005 c4:200004/200004 c5:600016/600014 c7:4/6 | 200000 | 3 | 7% |
| fields | int32 field NAMED id + sum (phase 1's row) | 5440 | 4091 | 672 | 0.0 | c3:599417/599419 c4:200004/200004 c5:799431/799430 c7:4/6 | 1400000 | 3 | 11% |
| fields | int32 field NAMED id, nil-tested | 4145 | 2888 | 512 | 0.0 | c3:400003/400005 c4:200004/200004 c5:600016/600014 c7:4/6 | 200000 | 3 | 13% |
| fields | float64 field named score + double sum (phase 1's row) | 1475 | 1021 | 192 | 0.0 | c3:400003/400005 c4:4/4 c5:200016/200015 c7:4/6 | 500000.0 | 3 | 16% |
| fields | int32 field whose name two types share + sum | 1126 | 813 | 160 | 0.0 | c3:199417/199419 c4:4/4 c5:199431/199430 c7:4/6 | 1400000 | 3 | 9% |
| fields | int32 field through a helper fn + sum | 11.0 | 7.4 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 1400000 | 3 | 17% |
| fields | float64 field through a helper fn + double sum | 1492 | 1032 | 192 | 0.0 | c3:400003/400005 c4:4/4 c5:200016/200015 c7:4/6 | 500000.0 | 3 | 3% |
| fields | protocol method answering an int32 field + sum | 1486 | 1172 | 160 | 0.0 | c3:199417/199419 c4:4/4 c5:200016/200015 c7:4/6 | 1400000 | 3 | 9% |
| fields | protocol method answering an int32 field, nil-tested | 630 | 449 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 1% |
| fields | protocol method answering a float64 field + double sum | 3252 | 2745 | 448 | 0.0 | c3:400003/400005 c4:4/4 c5:600016/600015 c7:4/6 | 500000.0 | 3 | 8% |
| fields | int32 field of (nth v i) + sum | 1019 | 686 | 159 | 0.0 | c3:195907/195909 c4:4/4 c5:200015/200014 c7:4/6 | 102187360 | 3 | 13% |
| fields | float64 field of (nth v i) + double sum | 2319 | 1746 | 223 | 0.0 | c3:595907/595909 c4:4/4 c5:200016/200015 c7:4/6 | 1.5328104E8 | 3 | 24% |
| fields | int32 field of (nth v i) through a helper fn + sum | 1856 | 1493 | 191 | 0.0 | c3:395815/395817 c4:4/4 c5:200016/200015 c7:4/6 | 102187360 | 3 | 20% |
| fields | (Pt. …) one struct built and dropped | 6058 | 4275 | 1152 | 0.0 | c3:2800003/2800005 c4:4/4 c5:200016/200014 c7:200004/200006 | 200000 | 3 | 8% |
