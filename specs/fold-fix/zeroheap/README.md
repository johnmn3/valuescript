# ZH: the Goose ownership method in ValueScript (zero-heap, item 4 of the 2026-11-24 order)

## What "the goose-lang method" is

Goose is Wouter van Oortmerssen's systems language (https://github.com/aardappel/goose). It has no heap allocator,
no GC, no reference counting and no destructors:

- Spec §1.2-1.3 (https://aardappel.github.io/goose/docs/goose_spec.html): memory is the native stack plus N _data
  stacks_, N computed by the compiler. Each data stack is a bump pointer. Values are pushed in lifetime order and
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

**Built: the owned value grows in place.** A Goose value has one owner whose push writes in place. In VS a seed that
is an empty collection literal is owned: `(transient INIT)` is a fresh copy nothing else can name. The ZH block in
`src/vs/analyzer.vs` (THE GOOSE OWNERSHIP section, run after F5 and before F1 in `auto-walk-analyze`) rewrites two
kinds of site, reading linearity off the AST — no shape is matched:

- a `reduce` / `reduce-kv` seeded by such a literal whose step is linear in its accumulator becomes
  `(persistent! (reduce F! (transient INIT) C))`;
- a `loop` binding seeded by such a literal whose every tail is a `recur` passing it on linearly, or an exit (which
  gets `persistent!` first), becomes a `(transient INIT)` binding.

LINEAR: every path returns the accumulator updated by assoc / conj / dissoc / disj (one-update arities), update,
assoc-in or update-in (the outer level in place, clojure.core's own definitions below it), through if / if-let /
if-some / let / do / cond with a keyword last test, or as the seed of a nested reduce / reduce-kv whose step is linear
again; any other mention only reads it (first argument of get / count / nth), never inside a fn, lazy or deferred
body, quote or user macro, and never after an update in the same expression. A named step (one-arity, one-body unit
defn) is copied per root form as `NAME__zh`. update's fn argument, when it is a core fn builder (fnil, partial, comp,
complement, constantly, juxt, every-pred, some-fn) of literals and core names, is built once as a def
`ROOT__zh-f<k>` (THE HOIST). `VS_ZH=0` turns all of it off (forwarded: scripts/mesh-fast GUEST_SWITCHES).

**Not built: data stacks / regions for non-escaping values.** VS already frees a form's intermediates at the form's
own scope close (memory-model.md, "every form is a scope", L24). That is Goose's "scope exit is the free", done with
counts. Goose's bump-pointer data stacks are an arena in VS's terms, and memory-model.md "No arenas, no scratch
buffers" (operator, 2026-10-29) forbids an arena outside rule 12's per-thread scratch. Building them needs John's
ruling on whether rule 12's "persistent scratch" (eve-shaped, copied in on escape) may carry non-escaping values.

## Files

- `src/vs/analyzer.vs` — the ZH block (zh-*) and its two dispatch lines; `scripts/mesh-fast` / `scripts/vs-wasm-leg`
  — VS_ZH among the compiler's switches.
- `zh-checks-linux.sh` — the proof rows of the first landing (allocation laps, plain vanilla_stream.vs, battery), each
  with VS_ZH=0 as the control on one builder (paths name that landing's work dir; stream 1 lands now).
- `probes/` — allocation probes: `*_p` the persistent step as written, `*_t` its hand transient twin;
  `vanilla_stream_lap.vs` a measurement copy with memstat laps; `sem_q.vs` the transient semantics.
