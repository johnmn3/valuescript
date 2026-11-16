| probe | operation | ns/op (min plain) | ns/op (min, -C inlining=y) | B allocated/op | B kept/op | blocks alloc/freed by class (first run) | result | plain runs | plain spread |
|---|---|---|---|---|---|---|---|---|---|
| u16 | u16 helper fn (phase 1's row) | 1032 | 663 | 192 | 0.0 | c3:400003/400004 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 3 | 9% |
| u16 | u16 helper fn, its index argument a local | 17.7 | 13.4 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 3 | 1% |
| u16 | the same shape, value under 4,096 (no fresh box) | 177 | 106 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20400000 | 3 | 2% |
| u16 | u16 helper fn, value let-bound inside it | 505 | 346 | 160 | 0.0 | c3:200003/200005 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 3 | 14% |
| u16 | u16 real call (multi-arity defn) | 1022 | 665 | 192 | 0.0 | c3:400003/400005 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 3 | 43% |
| u16 | u16 real call, value let-bound inside it | 499 | 340 | 160 | 0.0 | c3:200006/200007 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 3 | 7% |
| u16 | u16 helper with ^long / ^String hints | 7766 | 5492 | 1055 | 0.0 | c3:995867/995869 c4:4/4 c5:1400017/1400016 c7:4/6 | 20200000 | 3 | 7% |
| u16 | u16 helper with unchecked-* math | 1031 | 645 | 192 | 0.0 | c3:400003/400005 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 3 | 16% |
| u16 | u16 written out as a macro would expand it (no let) | 17.2 | 13.6 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 3 | 9% |
| u16 | u16 by hand, lets around the recur | 17.7 | 13.4 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 3 | 8% |
| u16 | u16 helper fn called in a let around the recur | 17.6 | 13.4 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 3 | 11% |
| u16 | mmap/u16 then mmap/u8 at the payload address, in place | 11.0 | 7.4 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 3 | 51% |
| u16 | mmap arms behind helper fns, nested | 2394 | 1734 | 320 | 0.0 | c3:1199962/1199964 c4:4/4 c5:200016/200015 c7:4/6 | 20200000 | 3 | 7% |
| u16 | mmap arms behind helper fns, let around the recur | 10.9 | 7.4 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20200000 | 3 | 61% |
| u16 | mmap/i32 + sum | 10.5 | 6.8 | 0.0 | 0.0 | c3:5/7 c4:4/4 c5:15/14 c7:4/6 | 343584173400000 | 3 | 9% |
| u16 | mmap/i64 (low byte) + sum | 10.9 | 6.7 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 19400000 | 3 | 8% |
| u16 | mmap/f64 + double sum | 2709 | 1917 | 335 | 0.0 | c3:1295750/1295751 c4:4/4 c5:200016/200015 c7:4/6 | 1.70817664461186E200 | 3 | 22% |
| u16 | mmap/u16 then mmap/u8, the address let-bound in the frame | 1314 | 1072 | 255 | 0.0 | c3:795909/795911 c4:4/4 c5:200015/200014 c7:4/6 | 20200000 | 3 | 50% |
