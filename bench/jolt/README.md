# bench/jolt — the jolt bench suite, ported to ValueScript

Imported 2026-11-20 (lane `bench/language-suites-port`) from
**jolt-lang/jolt @ `f4e82fc8eac874cae1658b7976518253027c4f6a`** (main,
2026-11-20), directory `bench/`. Upstream's own README, with its published
scorecard (jolt vs JVM Clojure, Apple M1 Max, 2026-10-06), is preserved as
`UPSTREAM-README.md`; upstream's driver as `upstream-run.sh`.

## Census

- 62 `.clj` files: 61 benchmark programs + `scorecard.clj` (upstream's
  README-rendering harness tool — requires `jolt.deps`/Selmer; NOT a bench
  and NOT ported).
- `cst_format.js` — the V8/Node reference implementation for cst_format.
- `dyn-binding/` and `fibers/` — Chez Scheme (`.ss`) host rows from
  upstream, copied for census completeness; not Clojure, not portable to
  the VS bench form.
- Every bench is portable-Clojure by upstream's design: an `(ns …)` form,
  self-timing `-main` (warmup + timed runs, prints `mean: … ms`), arguments
  via `-main`'s args.

## Port to present-day VS

Mechanical, one shape for all 61 benches: present-day `vs run` executes
top-level forms and does not call `-main`, so each file gained a footer:

```clojure
(apply -main *command-line-args*)
```

One bench needs a second line: `compile_forms.clj` calls `load-string`, which a
statically compiled VS artifact refuses by ruling (2026-10-06: static artifacts
carry no runtime compiler; `core.vs` prog-h-repl), so its ns name carries
`^{:vs/repl true}` — the switch that compiles the program with the REPL engine.
JVM Clojure reads it as metadata and ignores it; the measured work is unchanged.
Without it the bench exits 1 at its first `load-string` (`RUN-TRIP … load-string
needs the REPL`, the Nov 20/21 J sittings).

Bench bodies are otherwise byte-identical to upstream. Known host-surface
risks, to be confirmed per bench by running (not assumed): `jolt.ffi`
requires (byte_arrays, ffi_arenas, ffi_typed_arrays), `java.io` host IO
(host_io), threading/executor surfaces (executors, pool_tasks,
parallel_colls, lazy_threads), STM (stm), PNG/host image refs
(mandelbrot_png, image_refs), pagecache. Per-bench run state lives in
`bench/STATUS.md` and numbers in `bench/RESULTS-2026-11-20.md`.

## Reference numbers

For the geomean harness, the reference column for this suite is the JVM
(ms) column of upstream's published scorecard in `UPSTREAM-README.md`
(same portable source on JVM Clojure, M1 Max) — a different machine from
ours, so ratios here are indicative, not same-sitting. Upstream's own
doctrine (scorecard.clj header) is that ratios mean nothing across
sittings; we state coverage and machine alongside every geomean we bank.
