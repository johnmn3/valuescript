| probe | operation | ns/op (min plain) | ns/op (min, -C inlining=y) | B allocated/op | B kept/op | blocks alloc/freed by class (first run) | result | plain runs | plain spread |
|---|---|---|---|---|---|---|---|---|---|
| hints | nth + boxed sum (plain) | 1632 | 1282 | 191 | 0.0 | c3:395815/395816 c4:4/4 c5:199925/199924 c7:4/6 | 102187360 | 3 | 32% |
| hints | nth + sum, (long (nth …)) | 1618 | 1302 | 191 | 0.0 | c3:395818/395819 c4:4/4 c5:199925/199924 c7:4/6 | 102187360 | 3 | 32% |
| hints | nth + sum, ^long (nth …) | 1589 | 1261 | 191 | 0.0 | c3:395815/395817 c4:4/4 c5:199925/199924 c7:4/6 | 102187360 | 3 | 5% |
| hints | nth + sum, (let [x (long (nth …))] …) around the recur | 1601 | 1224 | 191 | 0.0 | c3:395815/395817 c4:4/4 c5:199925/199924 c7:4/6 | 102187360 | 3 | 8% |
| hints | nth + sum, (let [^long x (nth …)] …) around the recur | 1560 | 1149 | 191 | 0.0 | c3:395815/395817 c4:4/4 c5:199925/199924 c7:4/6 | 102187360 | 3 | 8% |
| hints | nth + sum, unchecked-add | 1724 | 1302 | 191 | 0.0 | c3:395815/395817 c4:4/4 c5:199925/199924 c7:4/6 | 102187360 | 3 | 19% |
| hints | nth + sum, (int (nth …)) | 1761 | 1510 | 191 | 0.0 | c3:395815/395817 c4:4/4 c5:199925/199924 c7:4/6 | 102187360 | 3 | 17% |
| hints | nth + sum through a ^long-hinted helper fn | 6975 | 5699 | 1023 | 0.0 | c3:795632/795634 c4:4/4 c5:1399743/1399742 c7:4/6 | 102187360 | 3 | 7% |
| hints | nth + sum through a definline | 1583 | 1284 | 191 | 0.0 | c3:395815/395817 c4:4/4 c5:199925/199924 c7:4/6 | 102187360 | 3 | 5% |
| hints | nth + boxed sum kept under 1,024 (no fresh box) | 874 | 623 | 157 | 0.0 | c3:195906/195909 c4:4/4 c5:195919/195918 c7:4/6 | 352 | 3 | 4% |
| hints | nth + sum, loop locals (long 0) | 1590 | 1208 | 191 | 0.0 | c3:395815/395817 c4:4/4 c5:199925/199924 c7:4/6 | 102187360 | 3 | 25% |
| hints | nth of doubles + sum, (double (nth …)) | 2075 | 1645 | 191 | 0.0 | c3:395907/395909 c4:4/4 c5:200016/200015 c7:4/6 | 1.5328104E8 | 3 | 11% |
| hints | nth of doubles + sum (plain) | 2009 | 1454 | 191 | 0.0 | c3:395907/395909 c4:4/4 c5:200016/200015 c7:4/6 | 1.5328104E8 | 3 | 7% |
| hints | call0 real, nil-tested | 23.7 | 15.7 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 84% |
| hints | call0 real ^:pure, nil-tested | 23.5 | 16.1 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 11% |
| hints | real call, a small int argument (no fresh box) | 541 | 361 | 157 | 0.0 | c3:195907/195909 c4:4/4 c5:195920/195918 c7:4/6 | 200000 | 3 | 55% |
| hints | real call, one int argument past 4,096 (one fresh box) | 1031 | 681 | 223 | 0.0 | c3:595907/595909 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 47% |
| u16b | u16 helper fn (phase 1's row) | 1067 | - | 192 | 0.0 | c3:400003/400004 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 3 | 22% |
| u16b | u16 helper fn, its index argument a local | 17.4 | - | 0.0 | 0.0 | c3:6/7 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 3 | 3% |
| u16b | the same shape, value under 4,096 (no fresh box) | 189 | - | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20400000 | 3 | 27% |
| u16b | u16 helper fn, value let-bound inside it | 510 | - | 160 | 0.0 | c3:200003/200005 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 3 | 5% |
| u16b | u16 real call (multi-arity defn) | 1056 | - | 192 | 0.0 | c3:400003/400005 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 3 | 1% |
| u16b | u16 real call, value let-bound inside it | 513 | - | 160 | 0.0 | c3:200003/200005 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 3 | 0% |
| u16b | u16 helper with ^long / ^String hints | 7548 | - | 1055 | 0.0 | c3:995867/995869 c4:4/4 c5:1400017/1400016 c7:4/6 | 20200000 | 3 | 8% |
| u16b | u16 helper with unchecked-* math | 1047 | - | 192 | 0.0 | c3:400003/400005 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 3 | 3% |
| u16b | u16 written out as a macro would expand it (no let) | 17.6 | - | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 3 | 3% |
| u16b | u16 by hand, lets around the recur | 17.6 | - | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 3 | 3% |
| u16b | u16 helper fn called in a let around the recur | 17.6 | - | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 3 | 2% |
| u16b | mmap/u16 then mmap/u8 at the payload address, in place | 10.9 | - | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 3 | 2% |
| u16b | mmap arms behind helper fns, nested | 2475 | - | 320 | 0.0 | c3:1199962/1199964 c4:4/4 c5:200016/200015 c7:4/6 | 20200000 | 3 | 5% |
| u16b | mmap arms behind helper fns, let around the recur | 11.2 | - | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 3 | 23% |
| u16b | mmap/i32 + sum | 10.7 | - | 0.0 | 0.0 | c3:5/7 c4:4/4 c5:15/14 c7:4/6 | 343584173400000 | 3 | 40% |
| u16b | mmap/i64 (low byte) + sum | 10.3 | - | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 19400000 | 3 | 5% |
| u16b | mmap/f64 + double sum | 2759 | - | 335 | 0.0 | c3:1295750/1295751 c4:4/4 c5:200016/200015 c7:4/6 | 1.70817664461186E200 | 3 | 11% |
| u16b | mmap/u16 then mmap/u8, the address let-bound in the frame | 1431 | - | 255 | 0.0 | c3:795909/795911 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 3 | 20% |
| u16w | u16 helper fn (phase 1's row) | 1196 | - | 192 | 0.0 | c3:400003/400004 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 1 | 0% |
| u16w | u16 helper fn, its index argument a local | 19.7 | - | 0.0 | 0.0 | c3:6/7 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 1 | 0% |
| u16w | the same shape, value under 4,096 (no fresh box) | 188 | - | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20400000 | 1 | 0% |
| u16w | u16 helper fn, value let-bound inside it | 523 | - | 160 | 0.0 | c3:200003/200005 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 1 | 0% |
| u16w | u16 real call (multi-arity defn) | 1054 | - | 192 | 0.0 | c3:400003/400005 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 1 | 0% |
| u16w | u16 real call, value let-bound inside it | 553 | - | 160 | 0.0 | c3:200003/200005 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 1 | 0% |
| u16w | u16 helper with ^long / ^String hints | 7799 | - | 1055 | 0.0 | c3:995867/995869 c4:4/4 c5:1400017/1400016 c7:4/6 | 20200000 | 1 | 0% |
| u16w | u16 helper with unchecked-* math | 1110 | - | 192 | 0.0 | c3:400003/400005 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 1 | 0% |
| u16w | u16 written out as a macro would expand it (no let) | 19.2 | - | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 1 | 0% |
| u16w | u16 by hand, lets around the recur | 18.6 | - | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 1 | 0% |
| u16w | u16 helper fn called in a let around the recur | 17.7 | - | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 1 | 0% |
| u16w | mmap/u16 then mmap/u8 at the payload address, in place | 12.7 | - | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 1 | 0% |
| u16w | mmap arms behind helper fns, nested | 2543 | - | 320 | 0.0 | c3:1199962/1199964 c4:4/4 c5:200016/200015 c7:4/6 | 20200000 | 1 | 0% |
| u16w | mmap arms behind helper fns, let around the recur | 11.0 | - | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 1 | 0% |
| u16w | mmap/i32 + sum | 11.9 | - | 0.0 | 0.0 | c3:5/7 c4:4/4 c5:15/14 c7:4/6 | 343584173400000 | 1 | 0% |
| u16w | mmap/i64 (low byte) + sum | 10.5 | - | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 19400000 | 1 | 0% |
| u16w | mmap/f64 + double sum | 3172 | - | 335 | 0.0 | c3:1295750/1295751 c4:4/4 c5:200016/200015 c7:4/6 | 1.70817664461186E200 | 1 | 0% |
| u16w | mmap/u16 then mmap/u8, the address let-bound in the frame | 1349 | - | 255 | 0.0 | c3:795909/795911 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 1 | 0% |
