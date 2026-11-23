# vs-hot-path — expected-fail tests

Lane L20: protocol dispatch by a durable type id (C1–C3), fields as
slot loads (C4), the memory arms inline (C5).

**Moved (EM0 landing A, 2026-10-19 ET).** The five test files (`extensible_dispatch`, `host_frame_literal`, `mmap_arms`, `rung_bit_ops`, `type_word`) now live in `vs/test/vs/`: they PASS on the builder landing A lands (fixed point `60ae551b`, chain from `a5e3038b8`; read on its candidate gen-2 `f8c470d8`: 23/0, 20/0, 29/0, 26/0, 36/0). The table below is their history.

## Why test-xfail/

These files assert the contract the producer change delivers and fail (or wall) on the landed builder by design. They
live in `vs/test-xfail/`, a sibling of `vs/test/`, so the main suite stays green; they move to `vs/test/vs/` when green
on a landed builder.

```
VS_TEST_DIR=test-xfail/vs-hot-path bin/vs test                                       # from vs/
VALUESCRIPT_PATH=<generation>.wasm VS_TEST_DIR=test-xfail/vs-hot-path bin/vs test    # a builder carrying the work
```

## Files

| file                          | constraint   | status on the landed builder                                                                                                                                                                                                                        | gate                                                                                                                                                                                                                                                                                                                                                            |
| ----------------------------- | ------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `extensible_dispatch_test.vs` | C2           | PASS 23/0 on the landed builder `1f5f7bc3` (2026-10-17 ET): today's string-keyed dispatch already answers these semantics, slowly; the file pins them so the fast tables cannot change them. JVM Clojure 1.12.0: 6 tests, 23 assertions, 0 failures | a protocol extended after its first call, re-extended, extended to `String` and nil, defined after its types, reached through extend / defrecord / inline impls answers the newest impl, Clojure's precedence and miss message unchanged                                                                                                                        |
| `type_word_test.vs`           | C1, C3, C4   | WALLS on the landed builder: its kernel has no `prog:vs.core/rt-type-word` (unresolved callee)                                                                                                                                                      | the type word of `ns/Name` is eve's (FORMAT-DECISIONS §7: `0x40 + hash mod 173` in the low byte, the name hash's 24 bits above it; `hash` is Clojure's of the string, literals computed on the JVM); a method table answers the impl stored under a type's word; a field read through the layout answers the field                                              |
| `mmap_arms_test.vs`           | C5           | PASS 23/0 on the landed builder (every arm a call)                                                                                                                                                                                                  | the memory arms compiled inline answer what the arms answer by name: loads are program integers, a store answers nil and lands, cas answers the witness, add the value before; read in a rung frame, a boxed frame and a top-level form; a store as a statement keeps the defn's own answer (`(if … (do (mmap/store-i32! w n) :x) :done)` answers `:x`/`:done`) |
| `host_frame_literal_test.vs`  | (found here) | FAIL 5/15 on the landed builder `f1be9b6e8`: `lp` answers 5 for `:done`, `kw` 2 and 5, `st` 3 and 2, `nb` 1 and 0, `cd` 4 for `:two` and 0 for nil                                                                                                  | a literal answered from the host-call frame (an 8-param defn, the def framer) is the literal: keywords, strings, chars, nil, true and false, through `if`, `let`, `cond`, `when` and a `loop` exit                                                                                                                                                              |

On L20's unit-3 scratch gen-2 (`505b789a`, chain from `910a424`, 2026-10-17 4:55 PM ET) all four PASS:
type_word 36/0, extensible_dispatch 23/0, mmap_arms 23/0, host_frame_literal 20/0. On unit 7's (`df1ca987`, the store arms
inline again and the DSL frame's memory arms no longer gapping) all four PASS, mmap_arms 29/0 with its store-answer pins. C3 reads `C3 JVM PASS` and
`C3 PASS`.

C3 across processes and runtimes is `../vs-hot-path-c3/c3-cross-process.sh <work-dir>`. It sits outside this suite
because the runner compiles every `.vs` under the suite's directory. It runs on L19's VS adapter: eve's own mmap domain
files, with `vs-eve-host` from `vs/hosts/eve-mmap/build`.

- VS process A (`c3_a.vs`) defines T1 T2 T3 and writes one `[word · n]` block per instance.
- The JVM (`c3_jvm.clj`, eve's JVM path) checks each block's word against `eve.deftype.registry`.
- VS process B (`c3_b.vs`) defines T4 T3 T2 T1, the opposite order, rebuilds each instance by its word and calls the
  protocol.

The script prints `C3 JVM PASS` and `C3 PASS`, and fails unless both appear. Run it as
`VALUESCRIPT_PATH=<generation>.wasm C3_JVM_CP=<clojure 1.12 jars> bash ../vs-hot-path-c3/c3-cross-process.sh <setup.sh's tree>`.
Without `C3_JVM_CP` it asks `clojure -Spath` for the classpath. It needs bb and java.
