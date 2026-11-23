# U3 — eve on VS, then flat-io/vs and eve's flat layer on VS (wave 2; PLAN.md unit 3)

**Repos / worktrees / branches:** valuescript `/home/user/w/wt/u3` local branch `flat-u3` (from 1brc-race-nice-keller at
the R8 landing), and eve (atom.broker) `/home/user/w/eve-u3` local branch `flat-u3` (from claude/nice-keller-r7n2fz at
the wave-1 collation, 036644a5c8). Read first: the parent `/home/user/atom.broker/CLAUDE.md` conduct rules (its
"Phantom defects" section above all), `lanes/README.md` (your rules), `CONTRACT-flat-io.md`, `../PLAN.md`, the race-nk
LOG entries "EVE IN VS, first measurements" (2026-11-16 ~6:10 PM ET) and the two after it, and eve's
`doc/flat/FLAT-IO.md` + `doc/flat/lanes/status/COLLATION.md`.

## Where it stands

- **Eve does not yet run on VS.** Measured 2026-11-16 (LOG): `flat1.vs` (requires eve.flat.chunk; a 720 KB prelude of 69
  namespaces) compiled in THE SESSION in the R4 `:redef` dev image (`/home/user/w/wt/dev4`; the route needs
  `VS_CLI_HOST=embed VS_CLI_COMPILE=session VS_COMPILE_WINDOW_BYTES=1`, `VALUESCRIPT_PATH` = the dev image) loads 746
  prelude forms, then (a) 4 E rows `vs.core/cons-cell` — the compiler image's by-name cons that no member serves, the
  same trip analyzer.vs:6034 documents for a defn past eight params (a nine-param defn's tail is packed through it) — and
  (b) the image's `unreachable` trap compiling form 749 (eve.host's lock-slot, adapters/core/vs), a form that compiles
  ALONE in 4 s: the trap is the session's state after 748 forms (~272 MB of addresses reached), not the form.
- The coordinator links the R8 dev image before this lane starts (`/home/user/w/wt/dev8`, BYFORM_LINK_POLICY=redef over
  R8's records); its path is in your first ledger entry's provenance.
- `adapters/flat-io/vs/src/eve/flat_io.vs` is a stub (`(ns eve.flat-io)`); host_suite's `:vs` row says no-suite.
- VS core already carries the primitives the root needs (R7/R8, `src/vs/core.vs` section `RACE-NK VSF: THE FLAT MAP`):
  a chunk is a string leaf (`vs.core/rt-strleaf`, payload at `vs.core/rt-blob-off`), loads `mmap/u8 u16 i32 i64`, and
  the FlatMap (a full citizen since R8 — U1's arms).

## The work, in order

1. **Re-derive (a) and (b) on the R8 dev image** (TREE, TOOLS, FRESHNESS: fresh scratch, the printed wasmtime and pair
   shas). A defect that does not reproduce is banked as a CORRECTION with its discriminator.
2. **Fix (a) at its producer.** Find the eve forms that reach the by-name cons (a defn past eight params, or a variadic
   call the image packs) — `VS_SESSION_KEEP=1` keeps the failing rows. The fix is in the compiler (analyzer.vs /
   macros.vs re-framing, or the image's member set), never an eve rewrite to dodge it: eve is the customer here.
3. **Fix (b) at its producer.** Measure what the session holds after N forms (addresses reached, per-form growth) and
   where the trap is (`wasmtime` backtrace with the image's names). The memory model is rule 12 / vs `docs/memory-model.md`
   (THE TALLY) — read it before touching anything that frees; a reachability scan or a collector beside the tally is
   not a fix.
4. **eve.flat-io on VS** — `adapters/flat-io/vs/src/eve/flat_io.vs`: the contract's functions over VS's primitives
   (chunk = string leaf; reads = mmap loads at rt-blob-off; the writer = a leaf written in place, R7's `__row-flat`
   builder the pattern; `tuple` = a VS row / vector of the column's elements). Wire `:vs` in eve's hosts.edn ahead of
   portable, as the JVM and JS roots are.
5. **Eve's flat tests on VS**: the conformance test (`adapters/flat-io/test`, the golden chunks both directions), then
   chunk-test and contract-test, through the session route above. Then xp/flatx on VS beside JVM / Node / bb
   (`bench/flat-io/run-bench`).
6. **One handle**: a KMAP chunk eve's writer made on VS reads through VS core's FlatMap forms (flat-map-get /
   flat-map-count), and a FlatMap VS's ROW fold made reads through eve's `fc/` reader on VS — the same value both ways.

## Done bar (gate lines)

- (a) and (b) fixed: flat1.vs compiles in the session on the R8 dev image with 0 E rows and no trap, every prelude form
  loaded (the count printed).
- The conformance test, chunk-test and contract-test on VS: N tests / M assertions, 0 failures (the same N/M as bb's
  portable run, 11 / 264 for conformance — or the difference named).
- flatx on VS: pack, get ×407, seq, format, `equal?` true, in the table beside the three hosts.
- Expected scoreboard delta: host_suite `:vs` flat row from no-suite to green; eve-on-VS prelude forms 746/748+trap →
  all loaded.
- Deliverable: commits on both flat-u3 branches; compiler fixes as `.vs` source (the coordinator mints and lands);
  your ledger `status/U3.md` (valuescript worktree) with every measurement's provenance.

## Not this lane

The ROW fold's helpers (`__row-*`, `rt-row-map`) are the other race lane's (COOP rule 2) — read, do not edit. U4b owns
the record-valued flat fold; U4a owns eve's sisters on the JVM / JS / bb.
