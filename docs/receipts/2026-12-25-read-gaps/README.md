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
