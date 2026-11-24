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

## 2. ValueScript against it — measured (dev image 013a4daf, tree ee676160, 2026-11-17)

Each row is a probe of `specs/macro/sem/`: a program JVM Clojure 1.12.0 loads as it stands (`sem.sh ref` writes its
`SEM` lines and exit status as `<probe>.want`), run here through THE SESSION route (`sem.sh vs`, `SEM_ENV` naming the
image). **7 of 12 equal Clojure**; the five that differ are two questions, named below.

| Clojure                                                                                                                                                                                                                                                          | ValueScript                                                                                                                                                                                                                                                                              | probe                                                                                                                                                                                      |
| ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| a top-level form's head is macroexpanded to its fixpoint, a `do` is unrolled, each subform compiled AND run before the next (`eval`, `compile1`) — so a macro may write macros, `(do (defmacro m …) (m))` works, macros may name each other before either exists | `vs.analyzer/ses-top-unroll`, asked by `boot.vs ses_unit` before each form's analysis: the same rule. The IR-shape test (`ses_fnblock_p`) is gone                                                                                                                                        | `top1` **OK** (a `do` of defmacro + use, a macro that writes two macros and a defn using them, `ev?`/`od?` naming each other, `(let [] (defmacro …))`, a macro that expands to a defmacro) |
| macro-ness is the Var's `:macro` metadata (`Var.isMacro`); expansion applies the Var's current fn; `bindRoot` clears the flag; `^:macro` on a def sets it                                                                                                        | `mx-macro-ref`: the Var of the running compiler, its metadata's `:macro`. No table of macros (`mx-table` keeps the arities of the defmacros this compile analyzed, for the arity message). A def over a macro's name and a `^:macro` def load before the next form (`mx-def-loads-now!`) | `var1` **OK** (flag, fn, `(@#'m nil nil)`, `macroexpand-1`, `defn` over a macro, `&form`, a local over a macro) · `var2` **OK** (`(def ^:macro m4 (fn [form env x] …))`)                   |
| a private macro of another namespace: `var: #'ns/name is not public`                                                                                                                                                                                             | the same message, from the Var's `:private`                                                                                                                                                                                                                                              | `priv1`: the error **equal**; its two earlier `SEM` lines are question A                                                                                                                   |
| a macro call's wrong argument count: `Wrong number of args (1) passed to: ns/name` (the two implicit arguments not counted)                                                                                                                                      | the same message                                                                                                                                                                                                                                                                         | `arity1`: the error **equal**; its earlier `SEM` line is question A                                                                                                                        |
| `&env`: a map of local symbol -> binding, nil with no locals                                                                                                                                                                                                     | a map of local symbol -> a binding record, nil with no locals; a fn's own name is not a local                                                                                                                                                                                            | `env1` **OK**                                                                                                                                                                              |
| syntax-quote is the reader's: a list `(seq (concat part…))`, a vector `(apply vector (seq (concat …)))`, a set `(apply hash-set …)`, a map `(apply hash-map …)`, `()` is `(list)`                                                                                | the same forms                                                                                                                                                                                                                                                                           | `sq1` **OK** · `sq2` **OK** (lists past five parts)                                                                                                                                        |
| code a macro runs at compile time is the program's own code: its literals are the values the program has                                                                                                                                                         | a form loaded at compile time is emitted for the loader, and the stream a link takes names a canonical keyword / char constant as its marked leaf                                                                                                                                        | `lit1` **OK** (a fn called by a macro and by the program, a def's keyword keys read by a macro, a Var's metadata read by a macro, eleven- and ten-argument calls)                          |
| **A.** compiling a file RUNS every top-level form, in order, before the next is compiled                                                                                                                                                                         | a compile loads a `defmacro`, a value `def`, a form that defines a macro, a def that makes or unmakes one — and what those reach. A top-level CALL (`(swap! reg conj :a)`, `(defmethod …)`, `(alter-meta! #'f assoc :macro true)`, a `println`) is not run by the compile                | `state1`, `alt1` **DIFF**; `arity1`, `priv1` DIFF in their output before the error only. See §3                                                                                            |
| **B.** a special form's name may be given to a macro or a def; the special form still wins at a call                                                                                                                                                             | `reserved name: if is a special form; choose another name`                                                                                                                                                                                                                               | `spec1` **DIFF** — the reserved-name rule also guards names the link and the emitter read by their tails; not traced past the defmacro check                                               |
| an unresolved symbol at analysis is an error unless a `def` earlier in the same top-level form interned it                                                                                                                                                       | the at-form rule and the unresolved-name ledger                                                                                                                                                                                                                                          | agrees (`probes/fwd1.vs`, plain and session, same message)                                                                                                                                 |

## 3. Question A — what "compile" runs (the operator's decision; nothing built)

Clojure has one model: load = compile and run each top-level form in order. `clojure file.clj` is that load;
`(compile 'ns)` is that load plus class files. ValueScript's session compile loads selectively and then runs the
linked program, so the program's top-level effects happen once, at run time.

Matching Clojure means the session loads EVERY top-level form. Then, for `vs run` of a source with macros, either

1. **the load is the run** (as `clojure file.clj`): the session's program output is the program's output and no linked
   program runs afterwards — one evaluation, Clojure's meaning; the program runs in the compiler image through loaded
   records (slower than a linked program; the image must carry the whole runtime, `probes/cc1.vs` shows it does not
   yet); or
2. **the load and then the linked run** (as AOT `compile`, then run): every top-level effect happens twice, the
   first time with its output hidden — a top-level `(start-server!)` would start during the compile.

This lane's recommendation is 1 for `vs run`, and Clojure's AOT meaning for `vs compile` (the load's effects happen at
compile, as `(compile 'ns)`'s do). Sources without macros keep today's path either way.
