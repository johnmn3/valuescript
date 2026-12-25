# The slow benchmark rows: where the time goes, and three fixes

2026-12-24, ET. Tree `359634db56`, pair `779e4339841e6054`, native mesh engine, a 4-core Linux box. JVM: OpenJDK 21.0.13.1,
Clojure 1.12.3. The baseline and the attribution come first, then two fixes in the emitter (§The two fixes together
holds the numbers from the engine's own compiler, which is what a user runs), then one in the kernel (2026-12-25).

## The board

`test/perf/scoreboard/prim_rows.clj` at n = 100,000, VS and the JVM in turn, three runs each. A cell is the median of the
three runs' medians, in ns an operation. Every answer agrees between the two sides.

```
long-add           vs       0.5 jvm     3.14 x0.2 
double-add         vs       0.7 jvm     0.65 x1.1 
double-mul-add     vs       2.3 jvm     2.37 x1.0 
double-cmp         vs       2.3 jvm     2.29 x1.0 
defn-call-long     vs       0.5 jvm     4.45 x0.1 
defn-call-double   vs       2.3 jvm     4.54 x0.5 
closure-call       vs       0.7 jvm    13.78 x0.0 
hof-call           vs       0.5 jvm     4.26 x0.1 
protocol-mono      vs       0.3 jvm     4.52 x0.1 
protocol-bi        vs       0.4 jvm     8.65 x0.1 
multimethod-call   vs     139.5 jvm    21.38 x6.5 
kw-lookup          vs      54.2 jvm    12.28 x4.4 
map-get-int        vs     128.6 jvm    24.72 x5.2 
map-assoc          vs      35.2 jvm   104.11 x0.3 
vec-nth            vs      28.2 jvm    11.79 x2.4 
vec-conj           vs      13.7 jvm    27.21 x0.5 
vec-assoc          vs     202.1 jvm    70.71 x2.9 
record-field       vs      24.3 jvm    13.09 x1.9 
record-new         vs       0.3 jvm    16.87 x0.0 
str-concat         vs     285.6 jvm    56.55 x5.1 
char-scan          vs       1.1 jvm     1.40 x0.8 
aget-long          vs       1.2 jvm     1.27 x0.9 
aset-long          vs       1.2 jvm     0.96 x1.3 
list-walk          vs       8.5 jvm    12.57 x0.7 
vec-seq-walk       vs       6.0 jvm    23.54 x0.3 
vec-reduce         vs       8.8 jvm    17.37 x0.5 
lazy-map-reduce    vs       0.5 jvm    36.07 x0.0 
atom-swap          vs       0.3 jvm    26.50 x0.0 
alloc-vec2         vs       0.3 jvm    16.00 x0.0 
alloc-map2         vs       0.3 jvm    41.57 x0.0 
kw-eq              vs       1.0 jvm     3.30 x0.3 
stored-record      vs    1447.8 jvm    15.03 x96.3 
stored-map2        vs    2338.4 jvm    43.66 x53.6 
stored-vec2        vs    1929.5 jvm    22.69 x85.1 
```

A Mac's board (John's, JDK 26) puts the stored rows at ×96.8 to ×109.1. This box's JVM is slower, so its ratios are lower.
`vec-reduce`, ×1.5 there, is ×0.5 here.

## stored-map2, `(reset! a {:a i :b i})`

A `perf` profile with unwind tables, 3,994 samples in the loop. In a separate run `(reset! a m)` of a map that already
exists cost 454 ns and stored-map2 2,608 ns: the write alone, with nothing built and nothing freed, is ×10 the JVM's row.

| phase | share |
| --- | --- |
| the flush: freeing the map the write replaced (`tally_flush_gated`) | 36 % |
| building the new map (`rt-kvmap-own/4`) | 30 % |
| hold, compare-and-set, drop (`kwrite`) | 18 % |
| closing the scope (`tally_scope_close`) | 7 % |
| boxing the number | 5 % |

The flush's own hot instructions are the count and flag updates, which stay atomic (ruled 2026-12-23), so do the two-epoch wait
and the persistent layout. Inside the build, a literal of constant keywords repeats work whose answer cannot change: it
hashes the keys, sorts them, finds the runs, sizes the node and writes the key slots each time. Read from the profile, that
is about 10 % of the row. It is a ceiling on the saving, not a measurement of one.

## The read rows

Each row in its own phase of one program, about 1,250 samples a row. `U_<n>` is a function of the linked module whose name
was not recovered.

| row | what holds the time |
| --- | --- |
| vec-nth | one function, `U_5242` (by its body `vnth_fast`, the fused vector read): 52 % |
| map-get-int | two functions of the map read, `U_5259` 39 % and `U_5257` 19 % |
| kw-lookup | the same two, 34 % and 13 % |
| multimethod-call | spread: the largest is 10 %; the same two are 15 % |
| record-field | `rt-rec-kw-get` 27 %, `rt-get-door` 11 %, `U_5257` 11 % |
| str-concat | closing the scope, which frees the last string: 42 %; the string itself 49 % |
| vec-assoc | the write 51 %, boxing 22 %, closing the scope 14 % |

Function names for the kernel come from matching bodies against `kernel.wasm`; a neighbour can be misnamed, so read a single small
entry with care. The phase totals rest on exported names.

## Instructions, not time

This box's clock moves a row by up to 40 % between two copies of one binary, so the causes below are counted, not timed: callgrind
runs the board at two sizes and the difference is a row's exact instructions an operation. A keyword lookup is 918 of them,
an integer map get 1,499, a vector `nth` 523, a multimethod call 1,776. No one function holds them: they are some twenty
small helpers (is this a keyword, is it a map root, how big is memory) called again and again across files.

## The first fix: the emitter (`src/engine/emit-c/spike/modc/ModC.java`)

The native build compiles each module as about 1,240 C files, so the C compiler could not inline a helper from another
file. Two changes, neither touching the compiler pair or the records:

1. A kernel file carries copies of the small functions it calls, as inline definitions (`VS_COPY`).
2. The memory's base address, which never moves, is a local of each function instead of a load at every access.

| row | instructions before | after | | time |
| --- | --- | --- | --- | --- |
| multimethod-call | 1,776 | 1,467 | -17 % | too noisy to say |
| kw-lookup | 918 | 833 | -9 % | -28 % |
| map-get-int | 1,499 | 1,262 | -16 % | -18 % |
| vec-nth | 523 | 470 | -10 % | -20 % |
| vec-assoc | 1,800 | 1,621 | -10 % | -25 % |
| record-field | 483 | 429 | -11 % | -9 % |
| str-concat | 3,677 | 3,226 | -12 % | -17 % |
| map-assoc | 250 | 179 | -28 % | -58 % |
| vec-conj | 136 | 95 | -30 % | -51 % |
| stored-record | 15,686 | 13,816 | -12 % | -14 % |
| stored-map2 | 24,125 | 20,761 | -14 % | -18 % |
| stored-vec2 | 19,775 | 17,667 | -11 % | -12 % |

Instructions: 14.0 % fewer over the 19 rows of 20 or more. Time: five interleaved boards at n = 50,000, medians, with a second
copy of the old binary as the control; the control moved multimethod-call by 28 % and kw-lookup by 9 %, every other row above
1 ns by 6 % or less. Every answer agrees. The object was built from the emitted C by the box's clang 18. CORRECTED 2026-12-25: with
the engine's own compiler (`cc-wasm-boot`), which is what a pack holds, the first fix is about 11 % fewer instructions, not 14.

Checks: `aot/test/run` 168 passed, 0 failed, with names files (`VS_TEST_NAMED=1`); an earlier version, which
copied into every file, passed the same 168 with names files and without. The module's full build takes 89 s against 72 s
(four cores, clang 18). A program's own file compiles in the time it did (1.9 s with `cc-wasm-boot`); copies in it
too made that 4.9 s, so they are left out.

## The second fix: test the encryption flag once (`ModC.java`, THE OPEN VERSIONS)

The slab can be encrypted while it runs, so the kernel asks "is encryption on?" at every load and store of a block: three
instructions each time, in a map write hundreds of times. It is off by default and can only be switched by three functions
(`ks_enable`, `ks_disable`, `ks_sync`). The emitter now finds the kernel functions that can reach none of the three, make no
indirect call and no import call, and never wait on another thread: the flag cannot change under them. Each gets a second
version with the tests folded to "off", which calls the second versions of what it calls. A long function chooses once at
its entry; one of 60 lines or fewer keeps its own body, because a choice in a helper that small cost more than it saved
(map-assoc 179 instructions, 269 with a choice everywhere). With encryption on, the original bodies run. 1,163 functions have
a second version and 517 choose at entry; the board's object is 21.2 MB against 20.6.

## The two fixes together

The shipped object against the new one, both by the engine's own compiler. Instructions: callgrind. Time: five interleaved
boards at n = 100,000, medians, ns an operation. Every answer agrees. Full tables: `raw/engine-compiler-*.txt`.

| row | instructions before | after | | time before | after | |
| --- | --- | --- | --- | --- | --- | --- |
| kw-lookup | 918 | 791 | -14 % | 60.9 | 55.9 | -8 % |
| map-get-int | 1,578 | 1,142 | -28 % | 144.8 | 128.7 | -11 % |
| vec-nth | 478 | 467 | -2 % | 30.4 | 31.2 | +3 % |
| multimethod-call | 1,737 | 1,416 | -18 % | 232.5 | 192.6 | -17 % |
| record-field | 466 | 460 | -1 % | 29.2 | 29.5 | +1 % |
| str-concat | 3,720 | 2,669 | -28 % | 319.2 | 205.2 | -36 % |
| vec-assoc | 1,755 | 1,408 | -20 % | 223.7 | 174.4 | -22 % |
| map-assoc | 284 | 180 | -37 % | 36.9 | 21.3 | -42 % |
| vec-conj | 139 | 91 | -34 % | 15.3 | 9.2 | -40 % |
| vec-reduce | 119 | 104 | -13 % | 9.5 | 8.7 | -9 % |
| stored-record | 15,471 | 10,943 | -29 % | 1,624.6 | 1,204.6 | -26 % |
| stored-map2 | 23,948 | 15,668 | -35 % | 2,614.0 | 1,788.8 | -32 % |
| stored-vec2 | 19,692 | 13,663 | -31 % | 2,182.2 | 1,553.7 | -29 % |
| aget-long | 25 | 26 | +4 % | 1.4 | 1.5 | +11 % |
| aset-long | 26 | 27 | +4 % | 1.4 | 1.6 | +11 % |

Instructions: 16.5 % fewer over the 19 rows of 20 or more. What did not get faster: vec-nth and record-field are flat, and
aget-long and aset-long run one instruction more. Rows under 1 ns are the C compiler's own folding and are not claimed.
An earlier timing of this fix, built by clang 18, had vec-nth 34 % slower with 11 % fewer instructions; one binary gave 28 and
47 ns on different runs, the previous one 29 and 49. It does not appear in the engine's build. Its cause was not found.

Checks: `aot/test/run` 172 passed, 0 failed, with names files and without. Four of the 172 are a new case, `flag.wat`: the flag
switched between and inside calls, directly and through a table. With the analysis broken on purpose it prints the old
flag, so it does catch the defect it is there for. On the new engine `ks_enable_flip_test`, `ks_migration_test`,
`ks_enable_fresh_box_test`, `ks_enable_refused_test` and `l04_c19_key_ring_test` pass. `blob_enc_test` was not run to an end (it
stopped at its compile limit in the last full suite too).

## Found on the way: encryption from boot is broken on main

`VS_SLAB_ENCRYPT=1` with the board (`vs-embed-native mesh r.threads.wasm --workers 4`) ends after 30 to 65 s with exit 1 and
no output, or with an `unreachable` trap. The shipped object does it (exit 1 twice in two runs), and so does the C of the
original emitter (one of each), so it is older than both fixes. The CLI itself does not start under it: `vs --help` ends in `trap: unreachable`, the shipped
engine after 154 and 236 s, the new one after 47 and 63. Its cause was not looked for, and it is not fixed. Switching
encryption on inside a running program, which the four `ks_*` tests above do, works.

## The third fix: one read instead of twenty helpers (`program_runtime.vs`, commit 9c4d0516b0)

What was left in a read was the kernel's own work repeated: each helper checked again that the value is a block, that it is
in memory, what kind it is. A map, vector, record or multimethod read now makes each check once, and hands anything that is
not the plain case to the old code, which is unchanged. A record is tested for first. A C prototype without that order had
made record-field 10 % slower.

The old kernel against the new one, both on the emitter with the first two fixes. Instructions: callgrind, exact. Time: two
separate runs of six rounds at n = 100,000, the two boards taking turns at going first, medians, ns an operation. Every
answer agrees. Full tables: `raw/kernel-read-*.txt`.

| row | instructions before | after | | time before | after | |
| --- | --- | --- | --- | --- | --- | --- |
| record-field | 460 | 414 | -10 % | 24.4, 24.3 | 21.1, 21.0 | -14 %, -14 % |
| kw-lookup | 791 | 557 | -30 % | 40.6, 40.7 | 33.0, 28.6 | -19 %, -30 % |
| map-get-int | 1,142 | 903 | -21 % | 110.8, 109.3 | 91.4, 92.3 | -18 %, -16 % |
| vec-nth | 467 | 385 | -18 % | 26.5, 25.7 | 19.5, 19.2 | -26 %, -25 % |
| multimethod-call | 1,416 | 1,193 | -16 % | 118.0, 99.5 | 80.7, 76.8 | -32 %, -23 % |

The record-field regression is gone. Four timing runs were made and the table holds the last two, chosen for their length, not
their result. The first two, at n = 50,000, are noisier. In the first the old board always went first: record-field read 10 %
slower, and rows running the very same instructions read up to 34 % slower (long-add 25 %). In the second, with the order
alternated, record-field read 15 % faster, vec-nth only 3 % faster, and vec-conj 37 % slower on an unchanged instruction count,
which neither longer run repeats. The instruction counts are the firm figure; read a time under 10 % as noise.

Not claimed: the stored rows run at most 1 % fewer instructions, and their times moved -7 to -18 % in one run and +7 to
+22 % in the other. map-assoc is 13 to 14 % quicker in both runs on the same instruction count, cause not found. str-concat
is 3 to 6 % slower in both on the same instruction count, cause not found. The other rows are unchanged.

### Its checks

Pair `1419dcc7c9b5e783`, linked from the records; builder of record `779e4339841e6054`. Records: 23,813
definitions, 0 stale, 0 doubled. The kernel file's functions match between the two encoders, 3,295 of 3,295. No eve record
and no compiler-library record went stale; the only eve records re-stamped were the 53 of `src/vs/base/bin.vs` that came
with the merge of main.

Thirteen test files were chosen around the reads and run on this pair. `test/vs/one_read_test.vs` (new, 366 checks) and ten
others pass. The rest:

| file | new pair | old pair |
| --- | --- | --- |
| `get_door` | 92 pass, 1 fails: `(= :nf ##NaN)` | the same check fails |
| `fin_u5_records` | traps, call stack exhausted | the same trap |

`net_record_adopt` gave no verdict beside other files and passes alone. The whole suite was not run on this pair.
`(get x :k)` on a `deftype` answers the field where Clojure answers nil; the old pair does the same, and `one_read_test`
leaves it out.

`scripts/gate-battery` on this pair: 18 gates pass, 2 fail, so it reads RED. Gate 10: hello-world is over its size bound of
797,000 B, 2,212,043 B compiled here and 2,210,446 B on the old pair. Gate 17 did not run: babashka was
not on the path. (It is in `~/.cache/bb-1.13.226`. Run with it on 2026-12-25, beside five other jobs, the check reached its own
900 s bound with no test failed so far: no verdict yet.)

## Tried and dropped

- Assuming equal-sized entries in the map node's walk: about 5 % of map-get-int.
- Hardware `popcnt`: under 1 % of the instructions once the copies are in, and it would need a newer CPU floor.
- Dropping the forced read after each load: it also keeps the loads in order, which the lock-free reads depend on.
- A whole-module link-time optimization: 12.4 % fewer instructions, less than the copies give, and a slower link.
