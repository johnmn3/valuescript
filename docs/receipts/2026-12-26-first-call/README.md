# The first call of a new function: compile the function, not the system

John, 2026-12-26: "The first-call compile is 175 s vs the JVM's ~5 s. That's not acceptable. Before you touch anything,
you profile it and tell me what the 175 s is spent on … Then you name the single job that cuts it in half, and you prove
it with a before/after measurement on the same machine, same program, same starting point."

Machine: linux-x86_64, 4 CPUs, 15 GB. Install: a clone of `958fa00a9e` with the pinned Linux pack, `vs upgrade` run
once, no Java on PATH. Program:

    (defn up1 [n] (if (< n 2) n (+ (up1 (- n 1)) (up1 (- n 2))))) (up1 27)

Starting point: one copy of the cache directory as `vs upgrade` left it, restored before every run.

## What the time was spent on

One traced run, 191.3 s (180.7 s without the trace):

| stage | time | share |
|---|---|---|
| start, read and split the line | 4.6 s | 2% |
| compile the evaluator's 392 library forms from source | 29 s | 15% |
| first link of the whole program, and its source map | 28 s | 15% |
| **compile the user's function** | **1.9 s** | **1%** |
| second link of the whole program, and its source map | 16 s | 8% |
| write the whole program out as C (1,502 files) | 58.9 s | 31% |
| match 1,487 of those files to the pack's objects | 5 s | 3% |
| compile the 15 that match nothing | 42 s | 22% |
| native link | 1.3 s | 1% |

A line's definitions were compiled as a program: the evaluator that takes the rest of the line, the core and the
function, all linked and translated again for every new function.

## What does not halve it, and was not done

- Prebuild the evaluator's forms and their link: saves 62 s of 180.7 s.
- Write the C faster: at most 58.9 s.
- Compile the C faster: at most 42 s.

## The job

The evaluator's program is the same for every line. The pack carries it built (`prebuilt/defs-base`, written by `vs
compile --base`), and a line compiles its definitions alone (`vs compile --over`), as a small module the runner loads
beside it. `src/vs/main/build.vs` compile-base and compile-over, `src/vs/toolchain/over.vs`, `src/engine/aot/vs.c`
tier_over, `src/engine/aot/vs-embed-native-mesh.c` THE DEFINITIONS MODULE.

A line the base cannot serve compiles as before, with the reason in its build log: one that defines a macro, or whose
libraries are not the base's. `VS_E_OVER=0` turns the route off.

## Before and after

| | before (`958fa00a9e`) | after |
|---|---|---|
| first call, its compile in it | 180.7 s | 5.1 s, 5.1 s, 5.2 s (three runs) |
| the same line again, the median of 20 | 51 ms | 61 ms |
| answer | 196418 | 196418 |

After: the same install with this change's launcher, runner, front and `prebuilt/defs-base`, as the pack will carry them,
and the same cache directory with the new front in it. The base itself is built once a pack: 26 to 69 s to compile and link (69 s
beside another job), 480.9 s for its native object. It adds at
most 21.5 MB to the download (28 MB of wasm and an 86 MB object, compressed alone).

## The answers are the same

- 15 calls over five definitions, compiled by the old route (cap lifted, 186.0 s) and by the new one (4.8 s): 15 of 15 the
  same.
- 59 calls over 13 definitions: the old route spent 131.6 s, refused the program (115 C files, over the cap of 64) and ran
  every call interpreted; the new one compiled them in 10.3 s. 57 of 59 the same, but for the form number in an error's
  first line. The two others are where the interpreter and compiled code differ, on the old route too (calls 1 and 2 of
  the 15): `(#'up1 15)` is refused by the evaluator when `up1` is compiled, and `(do (def lim 3) (priv 4))` answers with
  the `lim` that `priv` was compiled with.
- A user's number is not taken for a text's address: 22 functions built from the addresses of two texts they use answer
  correctly, and the compiled code holds as many address constants with those numbers as with others (225 and 26).

- Ten more lines, one kind of definition each, answer as the interpreter does, compiled in 3.5 to 4.6 s each and the first in
  9.3 s, beside another job: `defprotocol` with `defrecord`, `defmulti`, `deftype`, an atom in a `def`, `clojure.string`,
  `clojure.set`, a regex, `format`, a bignum, `pmap` inside a function.

## The gate

`src/engine/aot/test/define-e.c`, run on every pack's fresh clone, timed each first call and bounded none, so 180 s passed. It now
fails one over 30 s. On this change's install: 9 of 9, the first calls 9.8, 5.0, 4.1 (no Java) and 4.2 s, beside another
job.

## What still compiles the whole program

A line with a `defmacro`, and one that names a Java library class (`java.util.UUID`): `vs compile --over` answers 75 and the old
route runs, as slow as before.

## Found on the way, on both routes, not changed here

- After a definition, the rest of the line cannot use `str` of two arguments, `get`, `nth`/`doseq`, `pmap` or `future`:
  "Unable to resolve symbol: vs.core/rt-str2-door" and the like. The evaluator's table (`src/vs/repl/vocab.vs`) lacks the names.
- A line of several definitions was never compiled: five went over the cap of 64 C files (70), so the old route spent 126 s,
  refused, and ran it interpreted.
- The runner writes a 17 MB start image for each distinct rest of a line (`mboot_env_key` hashes `VS_E_REST`), though the
  image is the same.
