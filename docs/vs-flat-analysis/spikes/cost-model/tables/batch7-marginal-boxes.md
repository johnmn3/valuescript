| probe | operation | ns/op (min plain) | ns/op (min, -C inlining=y) | B allocated/op | B kept/op | blocks alloc/freed by class (first run) | result | plain runs | plain spread |
|---|---|---|---|---|---|---|---|---|---|
| marg | real call, 1 small int local arg: no fresh box | 24.5 | 16.3 | 0.0 | 0.0 | c3:3/4 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 7% |
| marg | real call, 2 small int local args: no fresh box | 30.8 | 21.0 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 2% |
| marg | real call, 1 int local arg past 4,096: 1 fresh box | 547 | 327 | 160 | 0.0 | c3:200003/200005 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 8% |
| marg | real call, 2 int local args past 4,096: 2 fresh boxes | 844 | 496 | 192 | 0.0 | c3:400003/400005 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 38% |
| marg | real call, 3 int local args past 4,096: 3 fresh boxes | 1139 | 655 | 224 | 0.0 | c3:600006/600007 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 10% |
| marg | real call, 4 int local args past 4,096: 4 fresh boxes | 1414 | 800 | 256 | 0.0 | c3:800003/800005 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 8% |
| marg | the loop counter as the argument, 50 x 4,000 (never past 4,095) | 24.4 | 16.1 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 200000 | 3 | 23% |
| marg | the loop counter as the argument, 200,000 at once | 552 | 321 | 157 | 0.0 | c3:195907/195909 c4:4/4 c5:195920/195918 c7:4/6 | 200000 | 3 | 15% |
| marg | the same number 100,000 boxed every iteration | 563 | 327 | 160 | 0.0 | c3:200003/200005 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 11% |
| marg | real call, 1 double local arg | 898 | 553 | 192 | 0.0 | c3:398637/398639 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 3% |
