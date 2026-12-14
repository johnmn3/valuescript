# -c2-assoc3 · member code's assoc with no host array (2026-12-12, ET)

Unit 7, carrying unit 2's lane while U2 waits on unit 1, on ts/unit-2 after `ec853fd44`. C's ruling (out/u2.md 8:29 AM
ET), verbatim: "Next piece for unit 7, while U2 waits on unit 1: -c2-assoc3 (core.vs 3456), a unit I was holding for
after L1. The defect: as member code (code linked into the builder), assoc onto a vector, or onto a hash map past eight
entries, traps host.construct-0. -c2-assoc3 hands assoc-slab-arm an empty (js/Array.) as its rest; type 22 (array map)
takes am-assoc-arm. Units 3 and 5 worked around it (eo-vset, rt-passoc). Ordinary programs are not affected (measured
7:02: a 34-entry map by assoc, and (assoc [1 2 3] 1 :x), both right). The fix: assoc with no host array. Maps through
rt-passoc (the kernel's $passoc, which core.vs's own map writes use); vectors through the kernel's vector assoc, with
Clojure's index rules (index = count appends, past it throws). Read assoc-slab-arm's and assoc-fallback's arms first and
name every case the old path served. Freeze the change list in U2's ledger before the edit; corpus-emit of core.vs alone;
a pin that runs as member code is only measurable on a pair, so the pin is a program pin plus the note. It joins the
landing after L1."

The change list was frozen in U2 §3.1 and pushed as `dda3f4ae5` (8:46:53 AM ET) before any code edit. This commit
carries exactly it.

## The old path, read

The arms' bodies are not `.vs`. `.unresolved-callees` classes `am-assoc-arm`, `assoc-fallback` and `assoc-slab-arm` as
HOST: "a retired JS-host primitive … no .vs defn or def of the name exists". Their JavaScript is in neither checkout here:
this clone's oldest commit is `01c11e11b`, and atom.broker's clone is shallow and has no object `19371a631`. So the
cases are read from `-c2-assoc3`'s own dispatch (core.vs:3456-3462 before the edit):

- `(type-byte coll)` 22 (VSv1's T_ARRAYMAP, core.vs:463) went to `am-assoc-arm`. The kernel's `$k7tb0`
  (program_runtime.vs:9499-9516) answers 22 for no value. It answers 237 / 238 for a map or set root at every size
  ("A knc map answers T_MAP at every size"), 18 for a vector, 19 for a list, 20 / 23 for sorted, 26 for a struct, and 0
  or -1 otherwise. So this arm could not be selected.
- Every other value evaluated `(js/Array.)` (host.construct-0) as `assoc-slab-arm`'s argument, which traps before the
  call. `assoc-fallback` would have run only on that arm's nil.

So by source, every value that reaches the member traps. The route by which C saw small maps work is not this member's.
The emitter's `w3` core-op table (jit_wasm.vs:1105, `assoc` at 3 args) is one candidate; it was not traced.

## What was written

- **`src/vs/core.vs` `-c2-assoc3`**: the body is `(prog--assoc--3 coll k v)`, and its comment is rewritten. The route
  for each kind of value:
  - a map: `rt-passoc`, which is `$passoc` (f1143, program_runtime.vs:30500). It mints a canonical key, answers the map
    itself when the value is identical, and keeps sorted and array-map order.
  - a vector or a tuple: `$passoc` → `$pvassoc`, Clojure's index rules (index = count appends; outside 0..count,
    IndexOutOfBoundsException; else `vec_assoc_n`).
  - nil: `{k v}`.
  - Before those, `prog--assoc--3` gives a deftype implementing Associative its own assoc, a line view its vector's, a
    set Clojure's ClassCastException, a record struct `prog-h-rec-assoc`, and a flat map its HAMT.
- **Why `prog--assoc--3` and not `rt-passoc` alone.** It is the route `vs-assoc`, the variadic member, already folds
  (core.vs:694). A fast path straight to `rt-passoc` for maps was weighed and dropped: `prog-h-iface-method` shows a
  deftype instance is a map with a typed kind, so it would lose its own assoc.
- **The callees.** None of `prog--assoc--3`'s callees calls a bare `assoc` (counted: `prog-h-throwable`,
  `prog-h-class-name`, `prog-h-rec-assoc`, `flat-promote`, `line-view-vec` and `prog-h-iface-method`, 0 each), so the
  alias cannot loop.
- **`test/vs/c2_assoc3_test.vs`** (new), a program pin of the answers the member now takes, each Clojure's:
  - a vector replaced, appended at its count, `(assoc [] 0 :a)`, and out of bounds;
  - a small map, a map of twelve entries built by assoc, and an identical value answering the map itself;
  - nil, a sorted map's order, and a set's ClassCastException.
- **U2 §3.1**: the frozen list (`dda3f4ae5`).

## For the landing (not this lane)

- `records/vs.core/-c2-assoc3` is rebuilt; its deps drop `am-assoc-arm`, `assoc-fallback`, `assoc-slab-arm`,
  `type-byte` and `nil?`.
- `.unresolved-callees` loses the three HOST lines `vs.core/am-assoc-arm`, `vs.core/assoc-fallback` and
  `vs.core/assoc-slab-arm`. Only `-c2-assoc3` calls them, so they read STALE against a builder carrying it. Deleting
  them now would fail gate 12 on today's pair, under the file's LANDING COUPLING note.
- `test/xfail/post-assoc-arm/swap_assoc_variadic_test.vs` (L18-M6) is the row `.unresolved-callees` names as reaching
  `assoc-slab-arm` "AT RUN TIME … through -c2-assoc3". The landing's suite should read it.

## Checks

- `timeout 3000 scripts/corpus-emit -j 1 --out <scratch>/ce-a3 core.vs`, alone, in the background with a log,
  8:47:04-8:51:18 AM ET (253 s), pair 95a011effe3a3f6b. The code commit `545a72caf` was pushed at 8:48:21, before it
  finished, at the Stop hook's request.
  - The tool printed `DIED` / exit 1, "died in emit at form 1 (declare rt-ptab-put!, line 34)". That is its known
    declare defect, so it is judged from `core.forms.tsv`.
  - The table: 3196 forms, 355 declares; every non-declare form has bytes (0 without), and 0 trips.
  - `-c2-assoc3` (form 506, line 3462): 343 B.
- The pin on today's pair 95a011ef, through the suite's runner: `timeout 400 bin/vs test -v c2_assoc3`, alone,
  8:54:14-8:54:36 AM ET. Output: `PASS vs/c2_assoc3_test.vs (12 passed, 0 failed)`, then
  `VS-TEST: files=1 pass=1 fail=0 walled=0`. That is green through `prog--assoc--3`, the route the member now takes.
- A finding outside this unit, reported to C and not fixed here. The same file under the run verb trips:
  `timeout 400 bin/vs run test/vs/c2_assoc3_test.vs`, 8:51:31-8:54:04 AM ET, printed `RUN-TRIP form 1 report-pass!`,
  exit 1.
  - The tree is ff59c8ac1 on ts/unit-2, with the shipped pair 95a011ef and the repo's bin/vs. Both runs were fresh and
    alone. They differ only in the verb.
  - Form 1 is the first deftest, which holds the file's first `thrown?`. `is`'s thrown? arm puts `(report-pass!)` inside
    a catch clause (macros.vs m08-thrown-body, 4696-4699). The u2 pins, which have no `thrown?`, ran under `bin/vs run`
    and printed their counts.
  - That points at the run verb's handling of a catch frame's call of the shim's `report-pass!`. This is reasoned from
    those two facts; the cause is not traced.
- Tier 1 (`scripts/check-tier1`, the pre-commit hook): `TIER1: GREEN`, 21 PASS, on `dda3f4ae5` and `545a72caf`.
- Not run: a probe pair or a link. The member-code leg is measurable only on a pair: the landing after L1.

## Lost time and errors

- A probe of calling `vs.core/-c2-assoc3` by its qualified name from a program
  (`/tmp/claude-0/s/579451352161/scratchpad/probe/c2a.vs`, `timeout 240 bin/vs run`, 8:41:59-8:46:00 AM ET) ended
  exit 124 with no output. A whole-file run took 3:23 at 7:28 AM ET, so it may have been compile time, not a hang;
  don't know. It was not retried (rule 7), and whether a program can name the member is unmeasured. Four minutes lost.
