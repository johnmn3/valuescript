| probe | operation | ns/op (min plain) | ns/op (min, -C inlining=y) | B allocated/op | B kept/op | blocks alloc/freed by class (first run) | result | plain runs | plain spread |
|---|---|---|---|---|---|---|---|---|---|
| defs | read of a def holding 7, nil-tested | 94.4 | 52.9 | 0.0 | 0.0 | c3:3/4 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 87% |
| defs | read of a def holding 100000, nil-tested | 488 | 371 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 57% |
| defs | read of a def holding 100000 + sum | 1376 | 1107 | 160 | 0.3 | c3:200001/200003 c4:4/4 c5:200016/200015 c7:4/6 c15:+65536B | 20000000000 | 3 | 4% |
| defs | read of a def holding 2.5, nil-tested | 475 | 323 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 6% |
| defs | read of a def holding a vector, nil-tested | 477 | 327 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 3% |
| defs | read of a def holding a map, nil-tested | 480 | 325 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 37% |
| defs | read of a def holding a string, nil-tested | 96.7 | 53.5 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 12% |
| defs | deref of an atom holding a vector, nil-tested | 2006 | 1656 | 448 | 0.0 | c3:3/5 c4:200004/200004 c5:600016/600014 c7:4/6 | 200000 | 3 | 3% |
| defs | deref of an atom holding 7, nil-tested | 1216 | 828 | 320 | 0.0 | c3:3/5 c4:200006/200006 c5:400017/400015 c7:4/6 | 200000 | 3 | 3% |
| defs | read of a parameter holding a vector, nil-tested | 18.1 | 12.2 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 4% |
| defs | the literal :score in a boxed sink | 17.9 | 12.1 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 1% |
| defs | the literal "station" in a boxed sink | 18.0 | 12.8 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 1% |
| defs | the literal 100000 in a boxed sink | 36.8 | 18.4 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 4% |
| defs | the literal 2.5 in a boxed sink | 853 | 510 | 192 | 0.0 | c3:400003/400005 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 10% |
| defs | the literal [1 2 3] in a boxed sink | 1498 | 1314 | 1280 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:400004/400006 | 200000 | 3 | 13% |
| defs | (nth g-vec 1) of a def'd vector, nil-tested | 650 | 486 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 11% |
| defs | (nth v 1) of a parameter vector, nil-tested | 160 | 109 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 3% |
