| row | n | ns/op: plain 1 · plain 2 · inliner | B alloc/op | B kept/op | blocks/op | answer |
|---|---:|---:|---:|---:|---:|---|
| construct: vector of 4-key maps (persistent) | 10,000 | 33,412.5 · 41,346.8 · 29,279.9 | 21,445.6 | 1,565.2 | 59.49 | 1 |
| construct: vector of fixed-layout structs | 10,000 | 6,111.6 · 6,252.5 · 4,681.9 | 1,470.1 | 391.2 | 15.36 | 1 |
| construct: ONE leaf block, 16-B rows appended by memory arms | 10,000 | 1,943.9 · 1,960.8 · 1,525.3 | 272.5 | 15.7 | 5.00 | 1 |
| scan: i32 field of every row of the leaf chunk | 10,000 | 10.0 · 10.5 · 11.9 | 0.4 | -0.2 | 0.00 | 49995000 |
| scan: i64 field of every row of the leaf chunk | 10,000 | 10.8 · 10.1 · 7.0 | 0.4 | -0.2 | 0.00 | 149985000 |
| point read: i32 field of a pseudo-random row of the leaf chunk | 200,000 | 10.7 · 10.7 · 7.2 | 0.0 | 0.0 | 0.00 | 819021984 |
| alloc + free of one leaf block, payload 8 B | 4,000 | 527.3 · 521.7 · 341.9 | 193.5 | -0.6 | 2.01 | 4000 |
| alloc + free of one leaf block, payload 100 B | 4,000 | 532.9 · 524.6 · 414.9 | 257.5 | -0.6 | 2.01 | 4000 |
| alloc + free of one leaf block, payload 1000 B | 4,000 | 536.6 · 532.2 · 340.4 | 1,217.5 | -0.6 | 2.01 | 4000 |
| alloc + free of one leaf block, payload 4000 B | 4,000 | 535.6 · 539.8 · 374.5 | 4,353.5 | -0.6 | 2.01 | 4000 |
| alloc + free of one leaf block, payload 10000 B | 4,000 | 536.3 · 542.2 · 345.7 | 10,369.5 | -0.6 | 2.01 | 4000 |
| alloc + free of one leaf block, payload 16384 B | 2,000 | 14,377.8 · 14,397.8 · 4,363.1 | 131.1 | -1.2 | 1.02 | 2000 |
| alloc + free of one leaf block, payload 65536 B | 2,000 | 14,380.1 · 14,799.3 · 4,241.5 | 131.1 | -1.2 | 1.02 | 2000 |
| alloc + free of one leaf block, payload 262144 B | 1,000 | 27,594.0 · 25,837.7 · 7,214.6 | 134.2 | -2.4 | 1.04 | 1000 |
| alloc + free of one leaf block, payload 900000 B | 400 | 26,450.0 · 25,782.6 · 6,959.7 | 143.6 | -6.0 | 1.12 | 400 |
| memory.copy of 65,536 B (one chunk's bytes) | 2,000 | 3,171.2 · 3,142.7 · 2,590.0 | 290.3 | -1.3 | 6.01 | 2000 |
| deref of an atom holding the 160,000-B leaf chunk | 20,000 | 2,850.9 · 2,790.6 · 1,483.6 | 320.2 | -0.1 | 3.00 | 20000 |
| deref of an atom holding the 10,000-map vector | 20,000 | 1,906.8 · 1,335.0 · 987.8 | 320.2 | -0.1 | 3.00 | 20000 |
| deref of an atom holding a 7-byte string | 20,000 | 1,228.9 · 768.7 · 516.1 | 192.2 | -0.1 | 2.00 | 20000 |
