# cohost on the VS kernel — the boot rig

`scripts/cohost-boot` (the tool `toolchain/cohost-boot.vs`, run natively) slices stock `clojure/core.clj`, builds
`vs_cohost_boot.vs` (cohost's VS host adapter and policy compiled in; `cohost.rewrite`, `cohost.shim` and `cohost.boot`
loaded at run time by the REPL the program carries) through the frozen `scripts/vs-wasm-leg` as THE SESSION, and boots
the core through `cohost.boot/boot!` on the native launcher, then asks the booted core a few forms (`boot-all.repl`).

    scripts/cohost-boot [slice|build|boot|bench|all] [N…]

`bench` boots, then runs `bench.repl`: [BENCH.md](BENCH.md).

MEASURED 2026-12-04 (valuescript bee40163c, pair 40da2138f0218288, native vs-aot), whole core.clj 1.12.0, 721 forms:

    BOOT-TIME: 144.898231254 s
    BOOT: {:ok 498, :replaced 61, :host 111, :native 0, :skipped 140, :error 0}
    13 of 13 checks answer (list, assoc, hash-map, a stock defn and its call, int?, map/filter, reduce, destructuring,
    when-let, str fns, update-in, for, loop)

Before (2026-11-17, builder a15d96443f1e6ac3, cohost 45aa6bc8, under wasmtime, 5 m 13 s):
`{:ok 490, :replaced 61, :host 111, :native 0, :skipped 140, :error 8}` — the 8 were booleans bytes chars shorts floats
ints doubles longs, "Wrong number of args (4) passed to a fn".

The stock core.clj is vendored at `vendor/cohost/resources/cohost/clojure-1.12.0/clojure/core.clj` (`COHOST_CORE_CLJ`
overrides).
