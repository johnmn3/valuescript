| row | n | ns/op: plain 1 · plain 2 · inliner | B alloc/op | B kept/op | blocks/op | answer |
|---|---:|---:|---:|---:|---:|---|
| construct: ONE leaf block of 10,000 16-B rows, the fill a called fn (alloc + fill) | 10,000 | 17.1 · 17.5 · 14.1 | 16.5 | 15.7 | 0.00 | 1 |
| construct: ONE leaf block of 600 16-B rows (9,600 B, class 14), the fill a called fn | 600 | 30.1 · 27.2 · 59.7 | 26.1 | 12.4 | 0.06 | 1 |
| construct: 40 leaf blocks of 256 rows in a persistent vector, the fill a called fn (per row) | 10,240 | 34.9 · 52.1 · 27.9 | 19.9 | 16.6 | 0.03 | 1 |
| scan over the spine: i32 field of every row, the leaf loop a called fn (per row) | 10,240 | 27.7 · 28.9 · 21.5 | 2.9 | -0.2 | 0.03 | 52423680 |
| point read through the spine: nth leaf, then the row's i32 field by a called fn | 20,000 | 3,113.3 · 3,432.1 · 2,237.8 | 464.3 | -0.1 | 7.00 | 20000 |
| edit through the spine, the base NOT yet sealed (per edit) | 200 | 716,268.3 · 1,010,690.3 · 728,047.7 | 11,093.6 | -13.4 | 52.12 | 200 |
| edit through the spine, the base sealed (per edit) | 500 | 778,958.8 · 775,749.2 · 738,708.6 | 11,080.6 | -5.3 | 52.04 | 500 |
| edit through a spine of 160 leaves of 1,024 B (64 rows), the base sealed (per edit) | 500 | 226,394.8 · 214,376.5 · 222,753.5 | 11,368.8 | -5.3 | 54.05 | 500 |
| assoc of a small int into a 160-long vector (per assoc) | 2,000 | 31,109.3 · 27,740.5 · 25,303.0 | 9,858.1 | -1.3 | 43.01 | 2000 |
| FIRST = of two separately built 10,000-map vectors that hold no double | 1 | 18,312.0 · 13,527.0 · 22,946.0 | 5,088.0 | -2,688.0 | 32.00 | 1 |
| SECOND = of the same two vectors | 1 | 3,851.0 · 2,718.0 · 3,683.0 | 4,544.0 | -2,720.0 | 25.00 | 1 |
| = of two separately built 10,000-map vectors that hold no double (after the first two) | 2,000 | 181.4 · 164.5 · 78.4 | 2.1 | -1.3 | 0.01 | 2000 |
| FIRST hash of a 10,000-map vector that holds no double | 1 | 198,713,033.0 · 155,040,297.0 · 156,590,398.0 | 54,289,856.0 | -2,528.0 | 370,177.00 | -2102575793 |
| alloc + free of SIXTEEN 10,000-B leaf blocks (class 14), per group of sixteen | 1,000 | 9,136.4 · 8,741.1 · 10,777.6 | 174,724.3 | -2.6 | 34.02 | 1000 |
| alloc + free of ONE 160,000-B leaf block (class 15) | 1,000 | 15,114.6 · 22,478.3 · 12,981.4 | 164.3 | -2.6 | 2.02 | 1000 |
