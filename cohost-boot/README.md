# cohost on the VS kernel — the boot rig

`run.sh` builds `vs_cohost_boot.vs` (cohost's VS host adapter and policy compiled in; `cohost.rewrite`, `cohost.shim`
and `cohost.boot` loaded at run time by the REPL the program carries) and boots stock `clojure/core.clj` through
`cohost.boot/boot!`, then asks the booted core a few forms (`boot-all.repl`).

MEASURED 2026-11-17 (builder a15d96443f1e6ac3, cohost 45aa6bc8, valuescript 9deb325a9), whole core.clj 1.12.0, 721 forms:

    BOOT: {:ok 490, :replaced 61, :host 111, :native 0, :skipped 140, :error 8}   (5 m 13 s under wasmtime)
    the 8 errors: booleans bytes chars shorts floats ints doubles longs — "Wrong number of args (4) passed to a fn"
    13 of 13 checks answer (list, assoc, hash-map, a stock defn and its call, int?, map/filter, reduce, destructuring,
    when-let, str fns, update-in, for, loop)

The 40-form slice: `{:ok 29, :replaced 60, :host 17, :skipped 28, :error 0}`.

Stock core.clj is not vendored here: point `COHOST_CORE_CLJ` at cohost.cljc's
`resources/cohost/clojure-1.12.0/clojure/core.clj`.

Open VS defects this rig works around or still meets (repros are small `.vs` files, described in the commits that
name them): a rest-param fn read through its Var dispatches at exact counts up to three only; a rest arm of eight or
more fixed params does not dispatch by value; the session compile loads a user macro but does not expand its call.
