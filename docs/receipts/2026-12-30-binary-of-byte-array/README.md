# `binary` of a byte array: the time by size and by the kind of bytes (BINARY-SLOW-1)

2026-12-30, 4:50 to 5:11 AM ET, a 4-core box shared with three other jobs. One run each. Two trees: the release branch at
`3784f0e934d` (pair `a6564d81a53a08e6`) and main at `958fa00a9e2` (pair `7b174cfe60108016`). `prog-h-arr-bytes-str`
(`src/vs/core.vs`), which does the work, has the same text in both and in `5febf4addbf`.

## The program

```clojure
(ns bk)
(defn- arr [n f] (let [a (byte-array n)] (loop [i 0] (when (< i n) (aset a i (unchecked-byte (f i))) (recur (inc i)))) a))
(doseq [[what f] [["all 0" (fn [_] 0)] ["all 97" (fn [_] 97)] ["all 200" (fn [_] 200)] ["i * 31 mod 256" (fn [i] (mod (* i 31) 256))]]
        n [16384 32768 65536]]
  (let [a (arr n f) t0 (System/nanoTime) b (binary a) t1 (System/nanoTime)]
    (println what n (count b) "ms" (quot (- t1 t0) 1000000))))
```

## Milliseconds in `binary`

| bytes | release branch: 16,384 / 32,768 / 65,536 B | main `958fa00a9e2`: 16,384 / 32,768 / 65,536 B |
| --- | --- | --- |
| all 0 | 48 / 127 / 382 | 50 / 121 / 450 |
| all 97 | 38 / 122 / 372 | 46 / 137 / 430 |
| all 200 | 1,324 / 4,782 / 19,720 | 1,040 / 4,198 / 17,461 |
| `i * 31 mod 256` | 808 / 3,857 / 16,688 | 748 / 3,649 / 14,763 |

Twice the bytes take about four times as long where some are over 127, and about three times where none is.

## The two test files it stops

- `test/vs/tier_write_slots_test.vs` (the text of `9151cf930fb`), release branch, machine code. In the test runner: stopped at
  the limit of 3,600 s, no count. Its program by itself: two failures printed (a set of maps, WIRE-SET-1), then after 2,791 s
  "out of memory: no memory left in the slab, building a runtime block", in `rt-bytes` under `prog-h-arr-bytes-str` under
  `eve.bin/view-bytes` under `eve.net.bytes/from-b64`. Its value there has two pages of 1,048,064 and 1,011,712 B. By
  reading: each appended byte makes a new text, and a text over 983,040 B is not given back (BIG-TEXT-1), so a page of that
  size ends the program whatever the time limit is.
  Every sample of its stack, one each 30 s, was in this function.
- `test/vs/net_tree_test.vs`, release branch, machine code. In the test runner: stopped at the limit of 2,400 s, no count.
  Its program by itself, a sample of its stack each 46 s: 31 of the first 33 in this function, called by
  `eve.net.bytes/join`. It printed its first measure line after 1,159 s, and it came to its end: 15 passed, 0 failed after
  3,163 s (5:38:35 AM ET), 66 of 69 samples in this function. So the test holds; only the runner's limit stops it.

## Repaired, 2026-12-31

`16d022733fc` joins the bytes in one step. The same program on the pair `4f507b7cbcde4f69`, twice, beside four other jobs:

| bytes | 16,384 / 32,768 / 65,536 B, first run | second run |
| --- | --- | --- |
| all 0 | 4.0 / 13.0 / 17.8 ms | 3.7 / 12.3 / 21.0 ms |
| all 97 | 4.4 / 8.9 / 15.3 ms | 4.2 / 12.5 / 20.0 ms |
| all 200 | 3.9 / 7.9 / 15.9 ms | 7.9 / 12.1 / 15.1 ms |
| `i * 31 mod 256` | 4.2 / 8.4 / 17.0 ms | 3.8 / 7.9 / 16.5 ms |

1,200,000 bytes of 200 take 469 and 453 ms. `tier_write_slots_test` runs to its end: 76 passed, 3 failed (WIRE-SET-1).
`net_tree_test`: 15 passed, 0 failed; its program runs for less than 943 s. BINARY-SLOW-1 has left `docs/maintenance.md`.
