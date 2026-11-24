# ZH: the Goose ownership method in ValueScript (zero-heap, item 4 of the 2026-11-24 order)

## What "the goose-lang method" is

Goose is Wouter van Oortmerssen's systems language (https://github.com/aardappel/goose). It has no heap allocator,
no GC, no reference counting and no destructors:

- Spec §1.2-1.3 (https://aardappel.github.io/goose/docs/goose_spec.html): memory is the native stack plus N *data
  stacks*, N computed by the compiler. Each data stack is a bump pointer. Values are pushed in lifetime order and
  popped together when the owning scope exits. At most one resizable value is live per stack, and it is always on
  top, so growth is a pointer bump that never moves anything.
- "Every dynamic value is owned by a variable", "scope exit is the free", "nothing moves", "values nest inline"
  (docs/Goose for C++ and Rust Programmers, https://github.com/aardappel/goose/blob/master/docs/).
- Results are built at their destination through any depth of calls (§4.3, §7.3). The compiler assigns stacks like
  registers (§10.3) and proves all of it statically, with no lifetime annotations.
- The prior-art survey (https://aardappel.github.io/goose/docs/design/prior_art.html) puts it closest to ML Kit
  region inference, GNU obstacks and arena idioms.

This is not MIT's Goose (the Go-to-Coq verifier, goose-lang on GitHub). That project has no allocation method.

## What VS takes from it here

There are two halves. The half that fits VS's memory model without a new mechanism is built here. The other half
needs a ruling and is not built (see the last section).

**Built: the owned value grows in place.** In Goose a value has one owner, and that owner's push writes in place. In
VS, a `reduce` / `reduce-kv` whose seed is an empty collection literal owns its accumulator: `(transient INIT)` is a
fresh copy nothing else can name. When the step uses that accumulator *linearly*, the analyzer rewrites the fold to
its transient twin, `(persistent! (reduce F! (transient INIT) C))`. Every update then becomes the kernel's in-place
write (hamt.vs `node_assoc_mut`, vec_transient.vs) instead of a path copy. The pass is `zh_block.vs` (analyzer.vs,
after F5 and before F1). Linearity is read off the step's AST:

- Every path returns the accumulator, updated by assoc / conj / dissoc / disj / update. The paths may run through
  if / if-let / if-some / let / do / cond with a keyword last test, or pass the accumulator as the seed of a nested
  reduce / reduce-kv whose own step is linear.
- Any other mention only reads the accumulator, through get / count / nth, before the update.
- The accumulator is never mentioned inside a fn, a lazy or deferred body, a quote or a user macro.

A named step (a unit defn with one arity and one body) is copied once per root form as `NAME__zh`. Its other callers
keep the persistent version. No 1BRC shape is matched: every step that passes the analysis is rewritten, and every
other step is left as written. `VS_ZH=0` turns the pass off, and vs-wasm-leg forwards that switch.

**Not built: data stacks / regions for non-escaping values.** VS already frees a form's intermediates at the form's
own scope close (memory-model.md, "every form is a scope", L24). That is Goose's "scope exit is the free", done with
counts. Goose's bump-pointer data stacks are an arena in VS's terms, and memory-model.md "No arenas, no scratch
buffers" (operator, 2026-10-29) forbids an arena outside rule 12's per-thread scratch. Building them needs John's
ruling on whether rule 12's "persistent scratch" (eve-shaped, copied in on escape) may carry non-escaping values.

## Files

- `zh_block.vs`: the analyzer block. `apply_zh.py`: the splice, plus VS_ZH in vs-wasm-leg's GUEST_SWITCHES.
- `zh-linux.sh`: the scoped analyzer mint, link and land on the pair 13 landing (wzh).
- `zh-checks-linux.sh`: the proof rows (allocation laps, plain vanilla_stream.vs, battery), each with VS_ZH=0 as the
  control on the same pair.
- `probes/`: allocation probes. `*_p` is the persistent step as a Clojure programmer writes it, and `*_t` is the
  hand-written transient twin. `vanilla_stream_lap.vs` is a measurement copy with memstat laps. `sem_q.vs` checks the
  transient semantics.
