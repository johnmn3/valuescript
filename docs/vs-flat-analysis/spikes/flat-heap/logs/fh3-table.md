| row | n | ns/op: plain 1 · plain 2 · inliner | B alloc/op | B kept/op | blocks/op | answer |
|---|---:|---:|---:|---:|---:|---|
| construct: ONE leaf block, 16-B rows, every store operand a loop local | 10,000 | 6,662.4 · 4,240.7 · 3,340.6 | 304.5 | 15.7 | 6.00 | 1 |
| append: the same 16-B rows into an existing buffer (no allocation in the window) | 10,000 | 32.8 · 21.0 · 15.4 | 0.4 | -0.2 | 0.00 | 10000 |
| = of two 65,536-B leaf chunks, every byte written, equal | 400 | 1,925,523.5 · 2,064,943.3 · 1,193,963.0 | 11.0 | -6.6 | 0.06 | 400 |
| life of 10,000 maps in a vector: built, never published, dropped at the fn's close (the 4 atom writes after it took 39876 ns) | 10,000 | 52,901.8 · — · — | 21,379.0 | 7.3 | 58.43 | 1 |
| life of 10,000 maps in a vector: built, reset! into an atom, reset! nil, fn closes (the 4 atom writes after it took 38355 ns) | 10,000 | 34,711.0 · — · — | 21,443.2 | 1.2 | 59.50 | 1 |
| life of 10,000 rows in one leaf: built, never published, dropped at the fn's close (the 4 atom writes after it took 58595 ns) | 10,000 | 4,175.5 · — · — | 289.1 | -0.2 | 6.01 | 1 |
| life of 10,000 rows in one leaf: built, reset! into an atom, reset! nil, fn closes (the 4 atom writes after it took 18267 ns) | 10,000 | 4,312.1 · — · — | 289.3 | -0.2 | 6.01 | 1 |
| construct: 40 leaf blocks of 256 rows in a persistent vector (10,240 rows) | 10,240 | 4,089.8 · 4,137.7 · 3,238.7 | 309.3 | 16.6 | 6.06 | 1 |
| scan over the spine: i32 field of every row (per row) | 10,240 | 1,227.6 · 1,309.1 · 850.9 | 163.4 | -0.2 | 2.03 | 52423680 |
| point read through the spine: nth leaf, then the row's i32 field | 20,000 | 2,031.3 · 2,570.7 · 1,316.5 | 256.2 | -0.1 | 5.00 | 20000 |
| edit through the spine: copy one 4,096-B leaf, patch one field, assoc the leaf (per edit) | 500 | 731,085.2 · 1,030,151.3 · 824,639.1 | 11,080.6 | -5.3 | 52.04 | 500 |
| swap! of the same edit on the spine held by an atom (per swap!) | 500 | 93,610.3 · 89,212.3 · 107,220.9 | 11,323.7 | 96.0 | 49.10 | 500 |
| = of two separately built spines (40 leaves of 4,096 B each) | 200 | 517.6 · 156.5 · 90.5 | 21.6 | -13.4 | 0.12 | 200 |
| FIRST hash of a spine (40 leaves) | 1 | 2,928,055.0 · 2,862,859.0 · 1,635,181.0 | 200,256.0 | 672.0 | 194.00 | -1194625018 |
| hash of the spine (after the first) | 2,000 | 622.7 · 628.4 · 388.0 | 162.1 | -1.3 | 2.01 | 2000 |
| construct: one 16-B leaf block a record in a persistent vector | 10,000 | 12,009.1 · 11,506.7 · 9,093.3 | 1,564.7 | 167.2 | 19.31 | 1 |
| (reset! b @a): a value moved from one atom to another | 2,000 | 7,439.8 · 7,236.7 · 5,441.7 | 1,378.1 | -1.3 | 14.01 | 2000 |
| life of 10,000 maps in a vector: built, never published, dropped at the fn's close (the 4 atom writes after it took 36303 ns) | 10,000 | — · 41,461.8 · — | 21,379.0 | 7.3 | 58.43 | 1 |
| life of 10,000 maps in a vector: built, reset! into an atom, reset! nil, fn closes (the 4 atom writes after it took 34001 ns) | 10,000 | — · 36,623.1 · — | 21,443.2 | 1.2 | 59.50 | 1 |
| life of 10,000 rows in one leaf: built, never published, dropped at the fn's close (the 4 atom writes after it took 64893 ns) | 10,000 | — · 4,203.9 · — | 289.1 | -0.2 | 6.01 | 1 |
| life of 10,000 rows in one leaf: built, reset! into an atom, reset! nil, fn closes (the 4 atom writes after it took 18556 ns) | 10,000 | — · 4,195.0 · — | 289.3 | -0.2 | 6.01 | 1 |
| life of 10,000 maps in a vector: built, never published, dropped at the fn's close (the 4 atom writes after it took 51107 ns) | 10,000 | — · — · 30,112.9 | 21,379.0 | 7.3 | 58.43 | 1 |
| life of 10,000 maps in a vector: built, reset! into an atom, reset! nil, fn closes (the 4 atom writes after it took 33177 ns) | 10,000 | — · — · 28,986.7 | 21,443.2 | 1.2 | 59.50 | 1 |
| life of 10,000 rows in one leaf: built, never published, dropped at the fn's close (the 4 atom writes after it took 61783 ns) | 10,000 | — · — · 3,259.3 | 289.1 | -0.2 | 6.01 | 1 |
| life of 10,000 rows in one leaf: built, reset! into an atom, reset! nil, fn closes (the 4 atom writes after it took 15063 ns) | 10,000 | — · — · 3,309.5 | 289.3 | -0.2 | 6.01 | 1 |
