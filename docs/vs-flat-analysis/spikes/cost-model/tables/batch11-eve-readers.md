# batch 11 — Eve's flat byte readers compiled by VS (Nov 16 2026, 12:58–1:01 AM ET)

`t12/everead.vs` (the JVM branch of eve `src/eve/flat/chunk.cljc:63-67` at 67fbb79bf, verbatim; n = 20,000), `t12/everead2.vs` (respellings; n = 200,000). Minimum of three plain runs, of two with `-C inlining=y`. `t12/everead_f64.vs` did not compile: `t12/everead_f64.compile.err.refused`.

| probe | operation | ns/op (min plain) | ns/op (min, -C inlining=y) | B allocated/op | B kept/op | blocks alloc/freed by class (first run) | result | plain runs | plain spread |
|---|---|---|---|---|---|---|---|---|---|
| everead | Eve ru8, JVM branch verbatim: bytes 0..127 | 3110 | 2344 | 697 | -0.1 | c3:35839/35840 c4:4/4 c5:99949/99948 c7:4/6 | 1269776 | 3 | 7% |
| everead | Eve ru8, JVM branch verbatim: bytes -128..-1 | 3883 | 2891 | 858 | -0.1 | c3:55885/55887 c4:4/4 c5:119995/119994 c7:4/6 | 3829776 | 3 | 13% |
| everead | Eve ru16, JVM branch verbatim | 8978 | 7594 | 2030 | -0.1 | c3:88406/88408 c4:4/4 c5:295016/295015 c7:4/6 | 326357008 | 3 | 26% |
| everead | Eve ru32, JVM branch verbatim | 21708 | 15978 | 4836 | -0.1 | c3:200916/200917 c4:4/4 c5:705335/705334 c7:4/6 | 21391693041680 | 3 | 8% |
| everead | Eve ri32, JVM branch verbatim | 26059 | 19209 | 5700 | -0.1 | c3:260913/260915 c4:4/4 c5:825335/825334 c7:4/6 | 21391693041680 | 3 | 14% |
| everead | Eve ri64, JVM branch verbatim (low 16 bits summed) | 52468 | 40185 | 10640 | -0.1 | c3:447513/447515 c4:4/4 c5:1550652/1550651 c7:4/6 | 326357008 | 3 | 17% |
| everead2 | (aget b j) of a byte-array, nil-tested: bytes 0..127 | 113 | 54.9 | 0.0 | 0.0 | c3:3/4 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 53% |
| everead2 | (aget b j) of a byte-array, nil-tested: bytes -128..-1 | 598 | 412 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 42% |
| everead2 | unhinted ru8: bytes 0..127 | 1229 | 919 | 160 | 0.0 | c3:199934/199936 c4:4/4 c5:199948/199947 c7:4/6 | 12699680 | 3 | 6% |
| everead2 | unhinted ru8: bytes -128..-1 | 1432 | 1103 | 160 | 0.0 | c3:199983/199984 c4:4/4 c5:200016/200015 c7:4/6 | 38299680 | 3 | 17% |
| everead2 | unhinted ru16 | 1919 | 1359 | 216 | 0.0 | c3:549999/550001 c4:4/4 c5:200015/200014 c7:4/6 | 3263834144 | 3 | 26% |
| everead2 | unhinted ru32 | 3438 | 2820 | 336 | 0.0 | c3:1300002/1300004 c4:4/4 c5:200016/200015 c7:4/6 | 213904054167584 | 3 | 16% |
| everead2 | unhinted ri64 (low 16 bits summed) | 6573 | 4494 | 636 | 0.0 | c3:3175004/3175006 c4:4/4 c5:200016/200015 c7:4/6 | 3263834144 | 3 | 3% |
| everead2 | CLJS-branch spelling ru8 | 1227 | 1084 | 160 | 0.0 | c3:199934/199936 c4:4/4 c5:199948/199947 c7:4/6 | 12699680 | 3 | 6% |
| everead2 | CLJS-branch spelling ru16 | 1862 | 1394 | 216 | 0.0 | c3:549999/550001 c4:4/4 c5:200015/200014 c7:4/6 | 3263834144 | 3 | 5% |
| everead2 | CLJS-branch spelling ru32 | 3389 | 2429 | 368 | 0.0 | c3:1500002/1500004 c4:4/4 c5:200016/200015 c7:4/6 | 213904054167584 | 3 | 4% |
| everead2 | memory arm u8 | 9.8 | 6.4 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 12699680 | 3 | 76% |
| everead2 | memory arm u16 | 9.7 | 6.4 | 0.0 | 0.0 | c3:4/6 c4:4/4 c5:15/14 c7:4/6 | 3263834144 | 3 | 95% |
| everead2 | memory arm i32 (the u32) | 9.7 | 6.3 | 0.0 | 0.0 | c3:5/7 c4:4/4 c5:15/14 c7:4/6 | 213904054167584 | 3 | 73% |
| everead2 | memory arm i64 (low 16 bits summed) | 9.6 | 6.2 | 0.0 | 0.0 | c3:4/6 c4:4/4 c5:15/14 c7:4/6 | 3263834144 | 3 | 51% |
