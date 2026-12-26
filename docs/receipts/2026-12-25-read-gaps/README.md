# The five read rows against the JVM: five prototypes, and what is built

2026-12-25, ET. Lane commit `346225a5f5`, pair `1419dcc7c9b5e783`, 4-core Linux box. John: "We want to bring those gaps down to
zero. Fan out each across sub agents." One agent a row, each with a C prototype over the same native object. Their reports are
beside this file (`<row>.md`), with their kernel source drafts, which were never compiled (`<row>.kernel-draft.txt`).

Instructions: callgrind, exact, native clang 18. Time: six rounds, order alternating, the box otherwise idle
(`quiet-time.txt`), n = 100,000. JVM: OpenJDK 21, six runs in two sittings; a cell is their median, then the range.

| row | instructions now | prototype | ns now | prototype | JVM ns |
| --- | --- | --- | --- | --- | --- |
| record-field | 407 | 116 | 20.5 | 9.4 | 7.0 (5.1-9.9) |
| vec-nth | 381 | 184 | 19.5 | 9.5 | 10.2 (9.1-12.0) |
| kw-lookup | 539 | 323 | 34.8 | 15.6 | 30.6 (10.1-31.4) |
| map-get-int | 942 | 399 | 96.3 | 43.9 | 23.3 (18.6-45.8) |
| multimethod-call | 1,180 | 616 | 76.4 | 34.6 | 16.8 (15.0-19.8) |

**Each prototype was measured alone. They have not been put together**, and they overlap: every row but record-field still pays the
shared cost of about 75 to 125 instructions (a turn's memory scope, boxing) that the record-field prototype removes. vec-nth's
figure is its agent's code with that shared part added. map-get-int read 30.0 ns in its agent's own run.

## Built here: two emitter changes (`ModC.java`)

1. A read of an immutable global filled by a constant is the constant, not a load.
2. An atomic load of the module's memory leaves the bounds to the guard pages, as a plain load does, and tests its alignment. Atomic
   stores and updates keep their check.

Every row together 6.1 % fewer instructions: stored-record -14 %, stored-map2 -15 %, stored-vec2 -16 %, vec-assoc -11 %, str-concat
-8 %, map-get-int -8 %, record-field and vec-nth -5 %, kw-lookup -3 %. In time stored-record -12 %, stored-map2 -11 % and stored-vec2
-16 %; the short loops read 7 to 11 % either way, which is this box's noise.

`aot/test/run`: 180 passed, 0 failed, with names files and without. Two of its cases are new (`traps-u`, `traps-v`): an atomic load past
memory whose value is dropped must still trap. The same 458 of 585 C files are shared between two programs before and after, so
no object cache is lost. No kernel, record or pair changes.

## A figure that must not be used

vec-nth at 162 instructions (8.3 ns) opened the loop turn's memory scope late, by hand. It opens after a call that can allocate, so a
block of one turn would live until the loop ends. Found by the record-field agent by reading; not run.

## The merged build: the change list, frozen before the build

John, 2026-12-25, on the three things a thread remembers between reads: "Yes, approved on all 3". Not in this build, and not
approved: the late scope above, and dropping nth's page-magic test.

| where | change |
| --- | --- |
| `program_runtime.vs` | `rt-get-door` answers a record's field by (type, keyword), a plain map's keyword by its remembered hash and its integer without a key block; not-found 0 is nil, its block made on a miss alone. New rows `rt-get-long` (key as two raw words), `rt-nth-ix` (index as one raw word), `rt-vcall1` (a def'd value read and applied, a multimethod found by name). `rt-nth-door`, `vnth_fast`, `apply-value-1`, `box-i32`: each question once. `rt-read-tracking!` empties the thread's keyword table |
| `vars.vs` | `vr-cached` in one pass |
| `thread_word.vs`, `kernel.vs` | the keyword table's per-thread word (`thw_memo` 9) |
| `tally.vs` | `tally_scope_close`: its plainest case alone, the rest in `tally_scope_close_body` |
| `jit_wasm.vs`, `wasm/backend.vs` | the four call sites: a rung long as key, as index, the literal nil not-found, a def'd value called on one argument |
| `ModC.java`, `vsmod.h` | a program's own file copies kernel rows of at most 32 lines in line; `popcnt` where the CPU has it |

Left out on purpose: `clo-invoke1` in one pass (THE LINK trusts a closure's id only as `clo-cid`'s result, `closures.vs`), and testing
an INT32 box first when a number is unboxed (about four instructions, and it moves two compiler twins).

## The merged build, measured

Pair `3029e8ac49d1755b`, lane commit `7dcdcb2f83`, against pair `1419dcc7c9b5e783` with the engine of `0096ed8af2`. Six rounds,
order alternating, n = 100,000, the box otherwise idle (`raw/merged-ns.txt`); JVM three runs the same hour, median and range
(`raw/merged-jvm.txt`); instructions by callgrind (`raw/merged-insns.txt`). Every answer agrees.

| row | instructions | now | ns | now | JVM ns |
| --- | --- | --- | --- | --- | --- |
| record-field | 395 | 148 | 17.9 | 8.3 | 9.5 (8.2-9.9) |
| vec-nth | 367 | 193 | 16.8 | 9.3 | 10.0 (9.5-11.7) |
| kw-lookup | 540 | 217 | 25.8 | 9.6 | 30.0 (10.9-30.2) |
| map-get-int | 866 | 386 | 82.3 | 34.7 | 23.3 (23.0-23.7) |
| multimethod-call | 1,132 | 599 | 58.6 | 33.0 | 16.4 (16.0-19.6) |

Three rows are level with the JVM or past it. map-get-int is 1.5 times it and multimethod-call 2.0 times. A row's time moves by up to
about 35 % between rounds here, so a difference of 10 % is not a result; the instructions are exact.

**One row got worse: map-assoc, 180 to 201 instructions (+12 %)**, inside its own loop; 11.0 to 14.3 ns, the JVM 103.8. str-concat and
stored-vec2 read 11 and 12 % slower in time and take 1 and 5 % fewer instructions: noise.

`rt-vcall1` **does not serve the multimethod row** on this pair: the compiler never emits it, for a reason found with the second build
(below). The var is read (79 instructions) and applied as before.

Tests, 61 files on this pair: 54 pass. The other seven (door_tuple, fin_u5_records, get_door, scope_per_form, var_call_arity, view_door,
with_redefs_caller) give the same counts on the installed pair. On threads (`read_door_contention_test` through `vs run`): 5 passed, 0
failed, about 25,000 rounds of calls while the method was redefined 400 times.

## Found on the way: a new program's first `vs run` waits on one C file

`vs run` of any new program compiles `link-stub/link-image-publish` and `-adopt`, one function of about 38,700 C lines each, and
`vs--restore` of 39,400: over 90 s for the first file with the bundled compiler on this box. main's emitter writes the same file for the same
program (2,778,502 B against 2,780,191 B), so it is not this lane's. By hand, with native clang: 28.6 s as emitted, 9.6 s without
optimization, 4.1 s cut into functions of 400 lines, the same object size.

## The second build: the change list, frozen before it

| where | change |
| --- | --- |
| `jit_wasm.vs`, `wasm/backend.vs` | `w5-vcall1?` takes any argument that calls nothing (`w5-sc-pure?`), so `(mm (if (even? i) a b))` is served |
| `ModC.java` | a straight body of 128,000 characters of C or more is written as static functions of about 400 lines, cut where the stack is empty |
| `aot/test/run.c` | the case `straight`: 6,000 statements in one function, and a trap out of a middle part. 188 passed, 0 failed, both ways |

The kernel does not change.

**The second build did not serve the row either, and the reason given above was wrong.** Measured on pair `3d1d899ea4d4ce5f`:
multimethod-call 34.4 ns, as before. Five call shapes compiled alone show that even `(mm x)`, x a local, never reached the rule.
`vs.analyzer` `value-call-form` writes a call of a def that holds no `fn` form as `(let [callee__v mm] (callee__v x))`, so no call
node has the name's read as its callee.

## The third build: the change list, frozen before it

| where | change |
| --- | --- |
| `jit_wasm.vs`, `wasm/backend.vs` | `w5-vcall1?` matches that `let` where a let is emitted for its value: one binding, the name's read; the body its call on one argument that calls nothing and does not read the binding. The arm in the call emitters, which never ran, is gone |

Measured on pair `79a9817e387f6093`: the rule fires (five call shapes compiled, each calls `rt-vcall1`, none `lookup-value`) and the row
is no faster: 614 instructions a call against 599. The cached path itself cost 555: each of its reads, some fifteen, asked again whether
the slab is encrypted.

## The fourth build: the change list, frozen before it

| where | change |
| --- | --- |
| `program_runtime.vs` | `vcall1`, `mm_call1` and `mm_method` ask that once and read raw; a set flag takes the old call. `at_now` reads an atom's value under its version word, tried once; an atom a writer holds takes the old call |

Prototyped first on the compiled board, the function's body replaced in its wasm: 614 to 422 instructions, 28.1 to 17.6 and 21.6 ns.

Pair `7b174cfe60108016`, lane commit `9cd3700db8`. Records check: 23,852 definitions, stale 0, doubled 0. Three rounds, old pair, new
pair and JVM alternating, n = 100,000, medians (`raw/fourth-ns.txt`, every row); instructions by callgrind (`raw/fourth-insns.txt`). Every
answer agrees.

| row | instructions, installed | now | ns, installed | now | JVM ns | now to JVM |
| --- | --- | --- | --- | --- | --- | --- |
| vec-nth | 367 | 193 | 18.1 | 9.1 | 12.4 | 0.73 |
| kw-lookup | 540 | 217 | 27.4 | 10.4 | 10.6 | 0.98 |
| record-field | 395 | 148 | 19.4 | 9.7 | 9.0 | 1.08 |
| multimethod-call | 1,132 | 433 | 62.5 | 22.1 | 18.0 | 1.23 |
| map-get-int | 866 | 386 | 89.8 | 31.7 | 23.5 | 1.35 |

**Two rows are still behind the JVM**: multimethod-call and map-get-int. In map-get-int some 280 of the 386 instructions are the key's
hash and the tree walk; no change here touches them. map-assoc keeps its 12 % more instructions (12.4 to 13.0 ns; the JVM 136.0).

Tests, the same 61 files: 53 pass; the seven above fail with the same counts; `jit_varcall_test` read `WALLED(compile rc 3)`. That is not
its code: the file defines a macro, its compile links this builder's macro image when the box has none, and several compiles did so at
once. This one's link stopped at `FATAL compile …/wat-port.vs`. The same step stopped three links on 2026-12-25, before the multimethod
change. With the image present the test passes, and 60 of 60 compiles of it, four at a time, succeeded. The race is not fixed here. On
threads (`read_door_contention_test` through `vs run`): 5 passed, 0 failed.

A new small program's first `vs run`, three programs a pair, alternating, both with this lane's engine: 26.2, 24.2, 24.9 s on the installed
pair, 24.1, 23.6, 24.3 s on this one; the second run of a program about 3 s. By hand on a quiet box, `module.c` is 14.0 s of it at
-O2; `module.big0.c` and `module.big1.c` are 5.5 and 7.8 s at -O0, 3.6 and 4.5 s cut in parts. Not changed here.

Installed on the lane 2026-12-26. gate-battery: 18 pass; check-core-minimal (hello 2,201,877 B, bound 797,000 B) and check-crypto-smoke
(no babashka on this box) fail as on the pair before. No engine pack is built for this pair: the first `vs -e` in this checkout compiled
the builder and took 310 s, the next two 131 and 124 ms with the evaluator still building behind them. A fresh install's first `vs -e`
is not measured; it needs the pack.

## gcc does not finish the emitter's kernel files (2026-12-26)

The Linux pack, built with gcc 13.3 as before, stopped on `front.wasm`: `module.n._28unnamed_29.103.c` and `.104.c` ran past the 900 s stall
limit. Main's emitter writes the first in a form gcc compiles in 0.27 s. The cause is the copied helpers (`VS_COPY`): 268 in that file, and
a function of 160 calls (`U_4692_k`) that does not finish with them compiles in 0.33 s without. The whole file: clang 2.2 s; gcc 0.8 s with no
copies; gcc did not finish in 45 to 50 s with `-fno-thread-jumps`, with `noinline` on the copies, or with the inliner's limits lowered. The
packs are built with the bundled clang from here on, the compiler every number above was measured with. gcc stays open (docs/maintenance.md).
