# multimethod-call — `(mm x)`, dispatch fn `(fn [x] (:kind x))`, two methods, alternating receivers

## Result (instructions an operation, `/dev/shm/gap/bin/proto.sh multimethod`, ANSWERS AGREE each time)

| | now | A: kernel + emitter | B: A + one-call site (compiler change) |
|---|---|---|---|
| multimethod-call | 1,180 | **683 (-42 %)** | **616 (-48 %)** |
| with get_open at half cost (310 -> 155; arithmetic, not run) | | 528 | 461 |
| target 330 missed by, as it stands / halved read | | 353 / 198 | 286 / 131 |

The row makes ONE get_open read a call, not two: the dispatch fn is a closure, so only the reader keyword is read
(tree.py on the base and the B run, 1.00 calls of U_5307).

Where it goes (tree.py, n = 2000; run totals differ from the table by a few instructions):

| part | now | A | B | whose |
|---|---|---|---|---|
| lookup-value | 251 | 43 | - | mine |
| apply-value-1 .. mfn_call .. clo-invoke1, without the read | ~470 | 131 | 130 (all of the site's call) | mine |
| get_open | 310 | 310 | 310 | kw-lookup agent |
| the two method bodies, 58, of which box_i32 37 | 58 | 58 | 58 | shared (box) |
| r_esc 74.5, r_eso 5 | 80 | 80 | 80 | shared |
| loop | 47 | 47 | 44 | the row's own |

Mine: ~720 -> 174 (A) -> 130 (B). Everything that is not mine: ~495.
In B with halved reads, 330 needs another 131 out of r_esc + box + loop + method (182) and my 130.

ns (`time.sh`, 2 runs, 6 and 8 rounds): run 1 base 125, A 73, B 71; run 2 base 197, A 89, B 74. The box had load 6-8 on
4 cores from other work and rows whose code did not change moved by up to 83 %, so these show direction only. Take the
instruction counts; repeat the timing on a quiet box. The 72 ns and 17 ns in the task were not reproduced here.

## What changed

**A1 lookup-value (vars.vs `vr-cached`)**: the identity cache's checks in one body instead of five calls.
**A2 apply-value-1 (program_runtime.vs `leg_W1`)**: the tag is read once; a closure or a multimethod is told from it.
**A3 `mm_call1` (program_runtime.vs, appended)**: `mfn_call`'s own cache hit for one argument and a reader keyword. Same
table, same entries, same checks, and nothing new is remembered. The state word is read once: no program code runs between
the two places mfn_call reads it on this path.
**A4 clo-invoke1 (closures.vs)**: one tag read, one cid read, the indirect call. In C it is in line; if the engine keeps it
a call, A and B lose some of this (not measured).
**Emitter (ModC.java `aea`)**: an atomic LOAD tests its bounds by hand though VS_GUARD's guard pages already trap a plain
load. Prototype: only the alignment test stays, its failure goes to today's `aea`. Used only in the functions I rewrote;
its share alone was not measured. It applies to every atomic load the engine emits.

**B — FOR JOHN: something remembered per call name.** The compiler emits `(rt-vcall1 "ns/mm" x)` for `(mm x)` in place of
`(apply-value-1 (lookup-value "ns/mm") x)`. It is `rt-ptc-call1`'s shipped design (protocol calls) over a multimethod's
Var. The entry (this thread's table, never shared) holds the Var, the multimethod, its state, its state atom and the reader
keyword. Every call checks the Var's root and the state atom's word as they are now. Unlike A it holds one block: the state,
counted, dropped on overwrite, as every entry of that table does today. The prototype simulates the emission by editing the
loop's C (4 sites replaced), so no compiler code exists yet. Only valid when the argument is a local or a constant: Clojure
reads the callee before it evaluates the arguments. It saves 67 instructions over A.

## The questions

- **Why the callee is looked up each turn.** `mm` is a `def` whose value is an 'mfn ' block. The compiler emits a value read
  and a generic apply. A `defn` call is bound by the link to a function index once; a redefinition takes the Var route.
- **One compare against a version.** Already there: the state is one immutable vector in one atom. defmethod, remove-method,
  remove-all-methods and prefer-method swap it, so its word is the version. The entry holds the state it was filled under, so
  an equal word is the same state (no reuse of the address). A re-defmulti is defonce; def, alter-var-root and with-redefs
  move the Var's root, which is read on every call.
- **derive does not move the word and need not.** Only an exact keyword method under an empty prefer table is cached, and it
  wins whatever the hierarchy says. Clojure must reset its cache because it also stores isa? answers; VS reads the
  hierarchy on every such call.
- **Threads.** The table is per thread; the only shared reads are the Var's root and the state word, both under the atom's
  version. Another thread's write is seen at the next call. A cached method is permanent (mmc_fill), so it cannot be freed
  while it runs. No count, pin, epoch or flag rule changes.

## Fast path, and what falls through (from the start, to today's code)

Taken: encryption off, no write in progress on the atom, one argument, exact-door multimethod, reader keyword (`(defmulti m :k)`
and `(defmulti m (fn [x] (:k x)))`; the first form was not run), a plain map get_open answers, a canonical-keyword value with its own cached method that is a plain closure; A1 and B also need no `binding` in
force. Everything else falls through: first calls, an evicted entry, any other dispatch fn, more
arguments, nil / string / number / map dispatch values, isa?, :default, preferences, no method, records, sorted maps,
collisions, a non-closure method, a callee that is not a multimethod.

## Tests

`test/t.py` + `test/run.sh`: a driver inside the board's object calls each case through the old bodies, A and B, in rotation:
8,514 calls, 0 wrong. Covered: defmethod new and replaced, remove-method, :default on and off, own over :default, a
preference, nil / string / number / map / 16-byte keyword dispatch values, no method, nil and non-map arguments, derive and
underive after cached calls, mm rebound to another multimethod, a closure, a keyword, a map, a number, 3,000 method swaps
with no warm-up, 700 dispatch keywords through the 512 entries. derive, underive, remove and prefer were made by swapping
the same atoms by hand: the board's program has those functions removed.
It can fail: B without the Var check, 3 wrong; B without the state check, 1,349 wrong. No mutant was run on A.
NOT run: other threads writing, encryption on, `binding` in force, `vs test` (mm_cache_test.vs, mm_reader_kw_test.vs,
multimethod_atom_test.vs and the redef / with_redefs tests are the ones to run at the port).

## Where it goes

| part | source | needs |
|---|---|---|
| A1 / A2, A3 / A4 | vars.vs `vr-cached` / program_runtime.vs `leg_W1`, `mm_call1` / closures.vs `clo_invoke1` | kernel rebuild |
| atomic loads | src/engine/emit-c/spike/modc/ModC.java `aea`, `atomic()` | emitter only |
| B | program_runtime.vs `vcall1` + its caps.vs row; the pre-pass that emits lookup-value + apply-value-1 | kernel + corpus |

`changed/A`, `changed/B`: my C. `kernel.vs`: the same in the ports' DSL, NOT COMPILED.

## Other rows

Within 1 % on all, except stored-record 10,951 -> 10,772 (-2 %). Any program reading a def as a value or applying one
gains from A1 and A2.

## Left, and why

- Two seqlock reads (Var root, state) and two table probes are the check that a redefinition is seen; I would keep them.
- B adds an entry per multimethod to the 512-entry table shared with protocol calls. Two entries on one slot evict each
  other every call and take the old path: right answers, today's cost.
- isa? and :default answers stay uncached. They could be keyed by state plus hierarchy value; not on this row, not tried.
