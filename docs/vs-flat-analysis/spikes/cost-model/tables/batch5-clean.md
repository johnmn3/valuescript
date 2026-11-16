| probe | operation | ns/op (min plain) | ns/op (min, -C inlining=y) | B allocated/op | B kept/op | blocks alloc/freed by class (first run) | result | plain runs | plain spread |
|---|---|---|---|---|---|---|---|---|---|
| clean | baseline: rung loop with a let-bound index | 1.0 | 0.9 | 0.0 | 0.0 | c3:3/4 c4:4/4 c5:14/13 c7:4/6 | 102187360 | 3 | 0% |
| clean | baseline: (nil? j) test of a raw local | 23.8 | 17.8 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 9% |
| clean | real call/0 of a fn answering 7, nil-tested | 24.2 | 15.9 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 6% |
| clean | real call/1 identity, small int local arg, nil-tested | 24.2 | 16.0 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 10% |
| clean | real call/1, callee body opens a scope, nil-tested | 57.4 | 40.0 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 2% |
| clean | real call/1 identity, int arg past 4,096 (1 fresh box), nil-tested | 508 | 332 | 160 | 0.0 | c3:200003/200005 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 14% |
| clean | real call/1 (+ x 1), nil-tested | 68.7 | 47.2 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 14% |
| clean | real call/1 (+ x 100000) (fresh box in the callee), nil-tested | 1755 | 1270 | 320 | 0.0 | c3:400003/400005 c4:4/4 c5:400016/400014 c7:4/6 | 200000 | 3 | 13% |
| clean | real call/1 answering the double 1.5, nil-tested | 1954 | 1374 | 320 | 0.0 | c3:400006/400007 c4:4/4 c5:400016/400014 c7:4/6 | 200000 | 3 | 7% |
| clean | real call/1 (* 1.5 x), nil-tested | 2175 | 1727 | 352 | 0.0 | c3:600003/600005 c4:4/4 c5:400016/400014 c7:4/6 | 200000 | 3 | 4% |
| clean | real call/1 identity of 0 + boxed sum (no fresh box) | 42.8 | 26.2 | 0.0 | 0.0 | c3:2/5 c4:4/4 c5:15/14 c7:4/6 | 0 | 3 | 6% |
| clean | real call/1 identity + boxed sum | 1130 | 840 | 160 | 0.0 | c3:199911/199913 c4:4/4 c5:199925/199924 c7:4/6 | 102187360 | 3 | 3% |
| clean | real call of the u16 helper, let around the recur | 2048 | 1412 | 320 | 0.0 | c3:400003/400005 c4:4/4 c5:400015/400014 c7:4/6 | 20200000 | 3 | 9% |
| clean | real call of a fn reading an int32 field + sum | 1150 | 943 | 160 | 0.0 | c3:199417/199419 c4:4/4 c5:199431/199430 c7:4/6 | 1400000 | 3 | 29% |
| clean | real call of a fn reading an int32 field, nil-tested | 49.4 | 34.8 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 24% |
| clean | real call of a fn reading a float64 field, nil-tested | 1591 | 1121 | 288 | 0.0 | c3:200003/200005 c4:4/4 c5:400016/400014 c7:4/6 | 200000 | 3 | 24% |
| clean | closure (fn [x] x) through a param, local arg, nil-tested | 52.9 | 24.0 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 18% |
| clean | protocol method/0, nil-tested | 644 | 415 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 3% |
| clean | protocol method/1, local arg, nil-tested | 665 | 436 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 5% |
| clean | nth of a vector of longs, local index, nil-tested | 175 | 98.6 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 62% |
| clean | nth of a vector of longs, local index + boxed sum | 1422 | 1036 | 160 | 0.0 | c3:199911/199913 c4:4/4 c5:199925/199924 c7:4/6 | 102187360 | 3 | 9% |
| clean | (v j) vector as a fn, nil-tested | 534 | 299 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 7% |
| clean | (get v j) of a vector, nil-tested | 483 | 266 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 4% |
| clean | aget int-array, local index, nil-tested | 95.2 | 53.6 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 25% |
| clean | aget int-array, local index + boxed sum | 1224 | 912 | 160 | 0.0 | c3:199911/199913 c4:4/4 c5:199925/199924 c7:4/6 | 102187360 | 3 | 11% |
| clean | aget double-array, local index, nil-tested | 605 | 414 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 21% |
| clean | aget double-array, local index + double sum | 1612 | 1142 | 160 | 0.0 | c3:200003/200005 c4:4/4 c5:200016/200015 c7:4/6 | 1.5328104E8 | 3 | 16% |
| clean | aset int-array, small local value | 544 | 253 | 0.0 | 0.0 | c3:2/5 c4:4/4 c5:13/12 c7:4/6 | 0 | 3 | 26% |
| clean | aset int-array, local value past 4,096 | 2902 | 2013 | 448 | 31.9 | c3:400002/200005 c4:4/4 c5:600013/600012 c7:4/6 | 0 | 3 | 30% |
| clean | aset double-array, the literal 2.5 | 3282 | 2020 | 320 | 31.9 | c3:400002/200005 c4:4/4 c5:400013/400012 c7:4/6 | 0 | 3 | 14% |
| clean | first of a vector, nil-tested | 1248 | 726 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 29% |
| clean | count of a vector, nil-tested | 386 | 185 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 4% |
| clean | seq step: (first xs) + (next xs) over 20,000, nil-tested | 5072 | 4128 | 837 | 88.7 | c3:38282/38284 c4:31878/14394 c5:88418/87902 c7:3754/2726 | 20000 | 3 | 15% |
| clean | seq step: (first xs) + (rest xs) + (seq xs) over 20,000 | 5040 | 4025 | 773 | 88.7 | c3:39530/39532 c4:33126/15642 c5:77508/76992 c7:3754/2726 | 20000 | 3 | 9% |
