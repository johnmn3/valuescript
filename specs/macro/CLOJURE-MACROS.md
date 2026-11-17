# How Clojure implements macros — read from its source, and what it means here

Read 2026-11-16 ~11:35 PM ET from Clojure **1.12.0** (github.com/clojure/clojure, tag `clojure-1.12.0`):
`src/jvm/clojure/lang/Compiler.java`, `Var.java`, `LispReader.java`, `src/clj/clojure/core.clj`. Line numbers are that
tag's. Every statement in §1 is the code's; §2 is this lane's reading of the gap.

## 1. The architecture

**A macro is a fn in a Var whose metadata says `:macro true`.** Nothing else: no macro table, no second namespace.
- `Var.setMacro()` is `alterMeta(assoc, :macro true)`; `Var.isMacro()` reads it (Var.java:245-251).
- `Var.bindRoot` **clears the flag** ("binding root always clears macro flag", Var.java:279-286), so every definition
  of the var makes it a plain fn again until `setMacro` runs after it.
- `defmacro` is itself such a fn (core.clj:454-493): it rewrites each arity `[params]` to `[&form &env params…]`
  (`add-implicit-args`) and expands to
  `(do (defn name …) (. (var name) (setMacro)) (var name))`. Its own var is flagged by the next top-level form,
  `(. (var defmacro) (setMacro))` (core.clj:496).

**Which forms are macro calls** — `Compiler.isMacro(op)` (Compiler.java:7427-7442): `op` is a Symbol or a Var; a symbol
that names a LOCAL is never a macro (`referenceLocal`, "no local macros"); otherwise the symbol resolves to its Var the
ordinary way (`lookupVar`: an alias or namespace for a qualified symbol, the current namespace's mappings — interns and
refers — for a bare one, :7988-); the Var must have `:macro`; a non-public macro of another namespace throws
`var: … is not public`.

**One expansion step** — `Compiler.macroexpand1(form)` (:7509-7595), for a seq form only:
1. a SPECIAL FORM's head is returned untouched (`isSpecial(op)` first: a macro cannot shadow a special form);
2. a macro: `checkSpecs`, then **`v.applyTo(cons(form, cons(LOCAL_ENV, args)))`** — the Var's current fn, called in the
   compiler's own process, with the whole call form as `&form` and the map of local symbol -> LocalBinding as `&env`
   (LOCAL_ENV, a dynamic var the analyzer keeps, :199, :7259). An ArityException is rethrown with 2 subtracted; any
   other throwable is wrapped in a `CompilerException` with phase `:macro-syntax-check` or `:macroexpansion`;
3. otherwise the interop sugar: `(.m x …)` -> `(. x m …)`, `(C. …)` -> `(new C …)`.
`macroexpand` (:7597-7602) repeats step 1-3 on the result until the form is returned unchanged (identity).

**Where expansion happens** — in the ANALYZER, at every seq form: `analyzeSeq` (:7604-7645) calls `macroexpand1`; if the
form changed it analyzes the new form (so the fixpoint is the recursion); only an unchanged form goes on to the inline
check (`isInline`), then `fn*`, the special-form parsers (`specials`), then `InvokeExpr`. Subforms are never expanded
ahead of time: each is expanded when the analyzer reaches it.

**The unit is the top-level form, and a top-level `do` is unrolled BEFORE analysis** — `Compiler.eval` (:7658-7711):
```
form = macroexpand(form);                       // the head, to its fixpoint
if (form is a seq whose first is `do`)          // each subform is a top-level form of its own:
    for each s: eval(s)                         //   macroexpanded, analyzed, compiled and RUN before the next
else analyze(form) … eval()                     // (wrapped in a (fn [] form) unless it is a def…)
```
`load` (:8130-8180) is `read one form; eval it; repeat` — a form is read only after the one before it has run (the
reader itself depends on that: `*ns*`, reader conditionals, `#=`). `compile1`, the AOT path (:8232-8262), has the same
shape — `macroexpand`, unroll a `do` into `compile1` of each subform — and for every other form it **emits AND evals**
(`expr.emit(…); expr.eval();`): compiling a file in Clojure also loads it, form by form.

So `(do (defmacro a …) (a))`, and a macro whose expansion is `(do (defmacro a …) (defmacro b …))`, work for one
reason: the `do` never reaches the analyzer as one form. Each `defmacro` subform is expanded, compiled and run —
`defn` binds the root, `setMacro` flags the var — before the next subform is even macroexpanded.

**`def` interns at analysis, binds at run** — `DefExpr.Parser.parse` (:524-, the intern at :539-546) calls `lookupVar(sym, true)` /
`currentNS().intern(sym)`: the Var exists, unbound, as soon as the `def` is ANALYZED, which is why a later subform of
the same top-level form can name it; `DefExpr.eval` (:456-475) does `var.bindRoot(init.eval())` and `setMeta`. A
symbol that resolves to nothing at analysis is the compile error `Unable to resolve symbol: x in this context`
(:7860, :7944).

**Syntax-quote is the READER's** — `LispReader.SyntaxQuoteReader.syntaxQuote` (LispReader.java:1008-1133), not the
compiler's: a symbol becomes `(quote ns/sym)` resolved at READ time (a class to its full name, an alias to its
namespace, a var to its var's namespace, anything else to the current namespace; `x#` to one gensym per syntax-quote,
GENSYM_ENV; a special form's name stays bare); a list becomes `(clojure.core/seq (clojure.core/concat part…))` — a
DIRECT call of `concat` — where `sqExpandList` (:1135-1148) makes each part `(list <quoted item>)`, `(list x)` for
`~x`, and `x` itself for `~@x`; a vector `(apply vector (seq (concat …)))`, a map `(apply hash-map (seq (concat …)))`,
a set `(apply hash-set (seq (concat …)))`; an empty list `(list)`; metadata other than line / column is carried by
`with-meta`. `~@` outside a collection is `splice not in list`.

## 2. What this says about ValueScript's macro path (this lane's reading)

| Clojure | ValueScript at bb6eac12 | gap |
|---|---|---|
| a top-level form is `macroexpand`ed, a `do` unrolled, each subform compiled AND run before the next (`eval`, `compile1`) | THE MACROS POSTURE analyzes a top-level form whole, then decides from its shape whether to load it: the reader form's rule (`vs.analyzer/ses-load-now?`: a literal `defmacro`, a value `def`) and, since 3dbc297a … bb6eac12, an IR-shape test for "a `do` of defmacros" (`boot.vs ses_fnblock_p`) | **Architectural.** The shape test is a heuristic standing where Clojure has a rule: it loads the block AFTER the whole form compiled, so the block's second macro cannot use its first, a block mixing a defmacro with any other form is not loaded, and each new shape needs a new test (four texts missed). The Clojure-shaped fix is at the form level: expand the top-level form's head to its fixpoint, and hand a `do`'s subforms to the per-form loop as top-level forms of their own — then `(defcore)` IS a sequence of `defmacro` forms and the existing reader-form rule loads each before the next. |
| compiling a file runs every top-level form | a compile loads only defmacros, value defs and what a macro's fn reaches (lazy install); "a compile runs none of its program" | **Deliberate, and a real difference**: a macro body that reads state an earlier top-level CALL made (`(swap! registry …)`, a `defmethod`, an `extend-protocol`) sees it in Clojure and not here. Not measured in eve yet; named so it is not rediscovered as a bug. |
| macro-ness is the Var's `:macro` meta; expansion calls the Var's current fn | a table beside the vars (`analyzer.vs mx-table`: qname -> stamp) plus the fn in the Var, matched by THE STAMP ARITY | Same observable behavior for a defmacro; differs for `(. (var f) (setMacro))` / `alter-meta!` on a plain fn (not a macro here) and for a `defn` over a macro's name (Clojure un-macros it: `bindRoot` clears the flag). |
| a private macro of another namespace: `var: … is not public` | not checked (not measured) | to measure |
| `&env`: local symbol -> binding | `mx-env-map`: local name -> nil | keys agree; values differ (a macro that only tests `(contains? &env 'x)` agrees) |
| syntax-quote's list is `(seq (concat part…))`, a direct call | `analyzer.vs sq-concat`: `(seq (apply concat (list part…)))` | same value; the `apply` form reads `concat` as a VALUE, which is what exposed the loaded value-read defect (fixed generally, b7ca915c). The reader's exact form is the direct call. |
| a special form's head is never expanded; a local shadows a macro | `special-form-name?` first; `local-head?` | agrees (read, not measured) |
| an unresolved symbol at analysis is an error unless a `def` earlier in the same top-level form interned it | the at-form rule and the unresolved-name ledger | agrees (measured: `fwd1.vs`, plain and session, same message) |
