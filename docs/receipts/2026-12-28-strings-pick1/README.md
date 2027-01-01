# Strings, pick 1 — case mapping (A1) and `byte[]` decode (A3)

2026-12-28, branch `claude/modest-curie-iypk91`. Old pair `7b174cfe60108016`, new pair `7741c96927ecb319`; the kernel
(`8f37b6e82e2b1a13`) and the runtime (`cba89232d69736b6`) are byte-identical between them.

## Status

- **Evidence, not a landing** (ruled 2026-12-29). The pair `7741c96927ecb319` and its records do not go to main and are
  not merged into the release lane's. The release lane carries A1 and A3 in a pair of its own.
- **A1 and A3: done.** Pick 1 was A1, A2 and A3.
- **A2, a bounded cache of parsed literal format strings (`prog-h-fmt-run`): not built, deferred to the next release.**
  Its condition was a cache that holds no program values. A parsed format made in `core.vs` is itself strings and vectors
  in the slab, so a global that keeps it holds program values, and the count would have to know of it. It was stopped
  there. `format_pad` is therefore unchanged. Two other ways stay open, each a job of its own: the analyzer parses a
  literal format when it compiles the call, or a parser that allocates nothing. Either changes the compiler or the
  kernel, so it needs another link and re-stamp, and it is not started before the release has landed.

## The sources to take

Take the files at `3f085122560`, not at `e9bea18cf15`:

| file                                    | last changed in | blob           |
| --------------------------------------- | --------------- | -------------- |
| `src/vs/core.vs`                        | `e9bea18cf15`   | `d12880ee4a56` |
| `src/java/nio/charset/Charset.vs`       | `e9bea18cf15`   | `f96e110e2bcf` |
| `src/java/lang/String.vs`               | `7989e296cd8`   | `0e28f566b880` |
| `test/vs/string_case_ascii_test.vs`     | `e9bea18cf15`   |                |
| `test/vs/string_of_bytes_test.vs`       | `e9bea18cf15`   |                |
| `test/vs/pkt_a6b_charset_url_test.vs`   | `3f085122560`   |                |

`7989e296cd8` replaced the first `String.vs`, which had two faults. Its `byte-range` was a top-level form before the
method table, so the table's form moved from `__form43` to `__form44` and `release-check-caps` was RED (the caps file
names `java.lang.String/__form43`). It also checked the range before the charset; the JVM checks the charset first.

A1 is two independent changes: the ASCII shortcut in `prog-h-cs-case`, which also needs `rt-text-ascii-base` in the file's
`declare`, and the whole-character reader `prog-h-cs-char-at`. A tree that has a reader of its own keeps it and takes
only the shortcut. `emoji_readers.vs` compares this reader with one that answers an ASCII byte first: no difference.

## What changed

- `src/vs/core.vs`: `prog-h-cs-case` maps an all-ASCII string through the kernel's byte operation.
  `prog-h-cs-char-at` reads a whole code point, so `clojure.string` no longer throws on, or breaks, an emoji.
- `src/java/lang/String.vs`, `src/java/nio/charset/Charset.vs`: a `byte[]` is decoded from its own bytes, not through a
  persistent vector. A bad offset or length throws after the charset is checked, in the JVM's order and words.
- `test/vs/pkt_a6b_charset_url_test.vs`: one expectation was the old wrong emoji value. Both pairs answer
  `[104 233 12356 55357 56832]`, as JVM Clojure 1.12.0 on Java 21 does; the test expected `[104 233 12356 128512]` and
  failed the same way (47 passed, 1 failed) on both. The expectation now holds the JVM's answer.

## `(String. bytes 0 n "UTF-8")`, `a3.vs`

Medians of 14 (two rounds of 7) per pair; `raw/a3-and-trap.txt`.

| array bytes | range decoded | allocs old | allocs new | time old | time new |
| ----------: | ------------- | ---------: | ---------: | -------: | -------: |
|       1,000 | all           |      4,865 |         52 |  1.75 ms |  0.22 ms |
|       1,000 | half          |      2,502 |         56 |  0.93 ms |  0.12 ms |
|       1,000 | last 100      |        626 |         56 |  0.50 ms | 0.054 ms |
|      65,536 | all           |    374,824 |        163 |   152 ms |  15.0 ms |
|      65,536 | half          |    186,410 |        112 |    80 ms |   9.8 ms |
|      65,536 | last 100      |      2,709 |         57 |  6.28 ms | 0.043 ms |
|   1,000,000 | all           |  7,676,277 |      1,769 | 2,535 ms |   230 ms |
|   1,000,000 | half          |  3,785,656 |        919 | 1,525 ms |   149 ms |
|   1,000,000 | last 100      |     32,855 |        159 |   116 ms | 0.049 ms |

`docs/receipts/2026-12-27-c12-census/string_ctor_trap.vs` at n = 500,000: the old pair exits 134 in 3 of 3 runs, the new
one exits 0 in 3 of 3 with the right answer.

What it leaves undone is under Known gaps.

## Museum, `VS_F6=0`, one worker

Every hash matches. Allocations a unit; `raw/museum.txt`.

| probe          | size | old    | new    |
| -------------- | ---- | -----: | -----: |
| str_join_build | s    | 143.47 |  35.27 |
| str_join_build | m    | 165.15 |  42.90 |
| format_pad     | s    | 185.39 | 185.39 |
| format_pad     | m    | 190.26 | 190.26 |
| split_parse    | s    |  42.91 |  42.91 |
| split_parse    | m    |  45.01 |  45.01 |

`split_parse` reads 40.91 / 43.01 for both pairs when the tree is a copy without `.git`; compare it only within one kind
of checkout. Both pairs in such copies, alternated, median of 3 at size m (`raw/split-format-3x.txt`): `split_parse`
17,719 ns a unit old, 17,992 new; `format_pad` 117,975 old, 122,425 new. The runs of the two pairs overlap: no change
measured. `str_join_build` was timed once a cell: 28,424 to 10,642 ns at s, 34,463 to 14,100 at m.

## Scoreboard rows, instructions an operation (callgrind, 10,000 to 20,000)

| row             |      old |      new | allocs old and new |
| --------------- | -------: | -------: | -----------------: |
| multimethod     |    433.0 |    433.0 |                  0 |
| map-get-int     |    386.1 |    386.1 |                  0 |
| map-assoc       |    201.0 |    201.0 |                  0 |
| vec-assoc       |  1,329.9 |  1,329.9 |                  0 |
| str-concat      |  2,532.1 |  2,532.1 |                  1 |
| stored-record   |  9,064.1 |  9,244.7 |                  2 |
| stored-map2     | 13,688.1 | 13,663.7 |                  2 |
| stored-vec2     | 10,795.0 | 10,991.0 |                  2 |

The stored rows' difference (up to 2%) is all in the kernel's `tl_desc` (`tally.vs:398`), which this change does not
touch, at the same call counts: its cost depends on which of its eight memo slots a page falls in. The old pair moves by
215.8 between its own runs.

## The landing

One pair build, then the two re-stamps by the new pair. `raw/landing.txt`, `raw/eve-restamp.txt`.

- Speed gate: new 11.56 s, previous 12.89 s, ratio 0.90, PASS. Callees CLEAN.
- The universe: rc 0, 897 s. eve's closure (`vs build eve-mint`): rc 0. Its first two sessions were stopped at the
  2-hour job limit with nothing written; the third ran over their native compile cache and ended.
- Records check: definitions 23,839, stale 0, doubled 0, untagged 0, unpriced 0. The named definitions are the same set
  as before; 75 closures were replaced by 53, and no record names a removed one.
- `valuescript-dev.key` names the records tree the image was linked over (`eada9967c63c1a78`), not this commit's.

## Known gaps

- **Non-ASCII text past 65,535 bytes:** the UTF-8 walk still allocates about one block a byte.
- **`.getBytes`** (`-byte-array`) still walks byte by byte. A3 is the decode only.
- **`format`** is as it was: 185.39 and 190.26 allocations a unit (A2, above).
- **The definition count went from 23,861 to 23,839.** All of it is anonymous closures, named by content: 75 left and 53
  came. The named definitions are the same set, no record names a closure that left, and the check reads stale 0.
- **The stored rows read up to 2% more instructions** (stored-vec2 +1.8%, stored-record +2.0%, stored-map2 -0.2%). It is
  read as layout noise, for the reasons under the scoreboard table; it was not proved by a run with the layout held fixed.

## The slow rows on the new pair

`test/perf/scoreboard/prim_rows.clj`, n = 100,000, median of 3 processes (`raw/prim-rows-3x.txt`), against the JVM row
of 2026-12-27.

| row           | ns/op |  JVM | times the JVM |
| ------------- | ----: | ---: | ------------: |
| stored-map2   | 1,267 | 27.8 |            46 |
| stored-vec2   | 1,104 | 24.4 |            45 |
| stored-record |   835 | 24.8 |            34 |
| str-concat    | 152.9 | 55.6 |           2.8 |
| vec-assoc     | 134.2 | 63.8 |           2.1 |
| map-get-int   |  33.9 | 23.8 |           1.4 |
| multimethod   |  22.5 | 20.6 |           1.1 |
| map-assoc     |  14.8 | 125.5 |          0.12 |
