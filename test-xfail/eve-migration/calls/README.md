# eve-migration/calls — expected-fail tests

Lane EM1: a call costs what a call costs — the indexed protocol call
(EVM-7, C1), inlining across namespaces with result-position parameters unboxed (EVM-8, C2), and no silent gaps
(EVM-9, C3).

## Why test-xfail/

These files assert the contract the producer change delivers and fail on the landed builder by design. They live in
`vs/test-xfail/`, a sibling of `vs/test/`, so the main suite stays green; they move to `vs/test/vs/` when green on a
landed builder (landing B carries EM1).

```
VS_TEST_DIR=test-xfail/eve-migration/calls bin/vs test                                       # from vs/
VALUESCRIPT_PATH=<generation>.wasm VS_TEST_DIR=test-xfail/eve-migration/calls bin/vs test    # a builder carrying EM1
```

## Files

| file                      | constraint        | what it holds                                                                                                                                                                                                                                                                                                            |
| ------------------------- | ----------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `protocol_call_test.vs`   | C1                | a protocol call on a struct deftype in a defn's loop is within 2x the loop's direct defn call and keeps 0 B; the answers, and the miss path (String, nil, Object, Clojure's "No implementation of method" message) as before. The receiver is a parameter: p3's P3F row also reads its receiver from a def, 12 ns a read |
| `cross_ns_inline_test.vs` | C2                | eve.int32's leaf ops called from another namespace (two namespaces in one file) answer as Clojure (babashka v1.13.226), Murmur3 of a byte array answers as eve's, the mixing loop through the leaf namespace is within 2x the same loop written in place, and the hash keeps 0 B                                         |
| `silent_gap_test.vs`      | C3 (program half) | a call of a name `vs/.unresolved-callees` lists trips with the callee's own name, through every `try`; the GAP class's trip names `vs.jit-wasm/emit-gap`. The compile half (a frame meeting such a trip stops the compile, `X 4`, and the chain names it FATAL) is the chain's, read in the report                       |
