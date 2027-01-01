#!/usr/bin/env python3
"""gen-vocab.py — writes vs/src/vs/repl/vocab.vs, the REPL's vocabulary of runtime functions.

    python3 vs/repl/gen-vocab.py              (paths are relative to this file)
    python3 vs/repl/gen-vocab.py --arglists   (first re-reads vs/repl/arglists.tsv from babashka's clojure.core)

The REPL's evaluator calls runtime functions through a table of function values: a function value only dispatches
for names the program references in its source (vs/repl/REPL-DECISIONS.md §1.4), so every name the REPL can call
must appear in vocab.vs as a value. The names come from three tables the artifact itself carries:

  * the analyzer's core-name roster, `core-var-table` in vs/src/vs/core_vars.vs (minus special forms, the JS and
    wasm interop helpers, the test reporters — EXCLUDED below);
  * the builder's sealed symbol table (src/vs/kernel/wasm/valuescript.symtab, read with the symtab tool's `rows`,
    toolchain/symtab.vs — compiled with vs/bin/vs, run by wasmtime): every `override` row's name
    (`clojure.string/upper-case/1` …);
  * the analyzer's char rows (`text-full-name` in vs/src/vs/analyzer.vs, UP1 A1): in a user namespace `count`,
    `subs`, clojure.string/index-of and last-index-of compile to vs.core/char-count … (strings in chars), so a REPL
    input names those — each keyed by its full name at its declared arity set (core.vs `;;@arity`), `doc` showing
    the arglists of the Clojure name it serves;
  * the namespaces the core carries (UP1 C3): core.vs's `prog--clojure-<ns>--<name>[--<n>|--&]` members —
    clojure.string's .vs rows (capitalize, trim-newline, last-index-of/3 …), clojure.set, clojure.walk, clojure.edn — each
    keyed `clojure.<ns>/<name>` at its declared arity set (core.vs `;;@arity`), `doc` showing Clojure's arglists;
  * the analyzer's num rows (`num-name` and the defns it falls through to, UP1 A2): in a user namespace `+`, `=`,
    `<`, `bit-and`, the casts, the predicates … compile to vs.core/num-add, num-equals … (the numeric tower), keyed
    and declared the same way. MEASURED without them (the A2 builder, 8a7d041cb9650b2f): `(+ 1 2)` in the REPL
    answered `Unable to resolve symbol: vs.core/num-add` (vs/repl/test/session_test.vs 96 passed, 53 failed).

Each entry is a COMPILED WRAPPER making direct calls, one arm per arity — not the runtime function's value.
Measured (vs/repl/REPL-DECISIONS.md E11): 85 runtime functions trap (`unreachable`) when called through their
function value even with correct arguments — `(def f not) (f false)` traps in a compiled program too — and every
wrong-arity call through a value traps (the instance ends), where a compiled function's wrong-arity call is a
catchable "Wrong number of args" trip. The arities are Clojure's (`:arglists` of clojure.core / clojure.string in
babashka, kept in vs/repl/arglists.tsv); a variadic arglist is expanded to EXPAND more fixed arms of direct calls
before its `& more` arm (which applies the value to one consed seq). Names with no Clojure arglists stay values (KEPT_VALUES) or are
internal helpers left out (EXCLUDED).

The builder carries no docstrings for its runtime functions; `doc` shows the arglists (vocab `arglists`), the REPL's
own defs and every namespace loaded from source keep their real docstrings and arglists (vs.repl.session).
"""
import os, re, subprocess, sys, json, tempfile

HERE = os.path.dirname(os.path.realpath(__file__))
VS = os.path.normpath(os.path.join(HERE, "..", ".."))
ROSTER = os.path.join(VS, "src/vs/core_vars.vs")
ANALYZER = os.path.join(VS, "src/vs/analyzer.vs")
CORE = os.path.join(VS, "src/vs/core.vs")
SYMTAB = os.path.join(VS, "src/vs/kernel/wasm/valuescript.symtab")
WASMTIME = ["wasmtime", "run", "-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y",
            "-W", "max-wasm-stack=67108864"]
OUT = os.path.join(VS, "src/vs/repl/vocab.vs")
ARGLISTS = os.path.join(HERE, "arglists.tsv")
EXPAND = 5
VS_MAX_FIXED = 7
# char-escape-string / char-name-string are clojure.core's maps (UP1 A1), values with no arglists
KEPT_VALUES = {"System/currentTimeMillis", "sleep", "uuid", "vswap!", "char-escape-string", "char-name-string"}
# VS's own arities where they differ from Clojure's: `bytes` builds a byte string from any number of parts (bytes and
# strings — vs/docs/abi.md, Bytes); Clojure's is a one-argument cast to byte[]. Names babashka does not carry:
# find-keyword (clojure.core's, absent from babashka) and keyword-identical? (ClojureScript's) — UP1 A1's keyword fns;
# with-precision* (VS's own)
VS_ARGLISTS = {"bytes": [["&", "parts"]], "defmethod-add": [["mf", "v", "f"]], "find-keyword": [["name"], ["ns", "name"]],
               "keyword-identical?": [["x", "y"]],
               # the function `with-precision` expands to (macros.vs with-precision-core): the body as a thunk under
               # a MathContext (UP1 A2; a pass-through before it, left out of the vocabulary then)
               "with-precision*": [["precision", "rounding", "f"]],
               # the function `delay` expands to (macros.vs, 2026-12-03): `(delay* (fn* [] body…))`, core.vs prog--delay*.
               # MEASURED without it (cohost boot, 2026-12-04, pair e81074905acf6c40): loading cohost.shim stopped with
               # `Unable to resolve symbol: delay* in this context`
               "delay*": [["thunk"]],
               # with-out-str and time (macros.vs: `(with-out-str* (fn [] …))`, `(time* (fn* [] …))`)
               "with-out-str*": [["thunk"]], "time*": [["thunk"]],
               # eve.bin's byte strings (landing #23): core.vs prog--binary--*, --binary?--1, --binary-ubyte--2, --slurp-bytes--1
               "binary": [[], ["&", "parts"]], "binary?": [["x"]], "binary-ubyte": [["b", "i"]], "slurp-bytes": [["f"]],
               # L15 C24: the core's task loop (core.vs THE TASK LOOP), VS's own names
               "set-timer!": [["f", "ms", "repeat?"]], "clear-timer!": [["id"]], "queue-microtask!": [["f"]],
               "run-loop!": [[]]}
# The core rows the analyzer's own rewrites call — not in the roster, so neither the roster nor the symbol table's
# override names bring them, yet the evaluator runs the IR the analyzer leaves: a statement `swap!` of 2–4 operands is
# `(vs.core/prog-h-state-swap-stmt<N> (vs.core/rt-win-open) (vs.core/rt-win-q1) (vs.core/rt-win-q2) a f …)`
# (analyzer.vs vs-stmt-form; vs/docs/semantics.md, Atoms). MEASURED without them: every statement `swap!` the REPL
# evaluated stopped with `Unable to resolve symbol: vs.core/prog-h-state-swap-stmt2` (vs/repl/test/output_test.vs).
# Their wrappers call the qualified name: the analyzer does not resolve these bare.
ANALYZER_EMITTED = {
    "prog-h-state-swap-stmt2": [["q0", "q1", "q2", "a", "f"]],
    "prog-h-state-swap-stmt3": [["q0", "q1", "q2", "a", "f", "x"]],
    "prog-h-state-swap-stmt4": [["q0", "q1", "q2", "a", "f", "x", "y"]],
    "rt-win-open": [[]], "rt-win-close": [[]], "rt-win-q1": [[]], "rt-win-q2": [[]],
    # a statement swap! whose write needs no window (analyzer.vs stmt-swap-window?; added to vocab.vs by hand in 90e0ceb2307)
    "prog-h-state-swap-plain2": [["a", "f"]], "prog-h-state-swap-plain3": [["a", "f", "x"]],
    "prog-h-state-swap-plain4": [["a", "f", "x", "y"]], "prog-h-split-pays?": [["slice-fn", "coll"]],
    # `(catch <Class> e …)` asks `(vs.core/prog-h-catch? "<fqcn>" e)` whether the clause takes the thrown value (UP1 A3,
    # analyzer.vs catch-test). MEASURED without it: `(try (throw (ex-info "x" {})) (catch Exception e …))` in the REPL
    # stopped with `Unable to resolve symbol: vs.core/prog-h-catch?` (vs/repl/test/session_test.vs).
    "prog-h-catch?": [["cls", "x"]],
    # vs-cohost (2026-11-06): the rows the analyzer emits for ordinary program shapes the REPL evaluates — a set or
    # map literal, a `str` of literals, `(var x)` and a dynamic var's read, `defonce`/`defmulti`/a def's metadata, the
    # numeric and char predicates, `.indexOf`, `(type x)`, record fields — found by the set difference between the
    # names analyzer.vs / macros.vs emit (`"vs.core/<row>"` and `(vs.reader-host/sym "<row>" "vs.core")`) and this
    # table; each arity is the emission site's. MEASURED without them: `(load-string …)` of cohost.rewrite stopped
    # with `Unable to resolve symbol: vs.core/rt-setof-own` (a set literal), and a fn value minted for the name by
    # rt-var-of-fn tripped (a row no compiled code of the program references is not in the link's dispatch).
    "rt-setof-own": [["v"]], "rt-kvmap-own": [["v"]], "rt-scat": [["a", "b"]], "rt-dyn": [["nm", "root"]],
    "rt-var-of": [["nm"]], "rt-var-of-as": [["nm", "routed"]], "rt-var-of-root": [["nm", "root"]],
    "rt-var-set!": [["nm", "v"]], "rt-var?": [["x"]], "rt-regex?": [["x"]],
    # L21 A2 (analyzer.vs, THE SUPERSESSION): a loop local's recur argument `(conj acc i)` is `(vs.core/rt-supersede
    # acc (conj acc i))`, the kernel row `prog:vs.core/rt-supersede` [old new] -> new (program_runtime.vs
    # rk_supersede). MEASURED without it (D72, pairs c0ed2a39 and 756da5f9): `(loop [i 0 acc []] (if (< i 3) (recur (inc
    # i) (conj acc i)) acc))` in the REPL answered `Unable to resolve symbol: vs.core/rt-supersede in this context`.
    "rt-supersede": [["old", "new"]],
    # a protocol method's one signature of 1-3 params (macros.vs defprotocol): the kernel's call by the method's name.
    # MEASURED without them (2026-12-25): `(do (defprotocol Q (q [x])) (extend-type String Q (q [x] 1)) (q "a"))` answered
    # `Unable to resolve symbol: vs.core/rt-ptc-call1 in this context`.
    "rt-ptc-call1": [["name", "x"]], "rt-ptc-call2": [["name", "x", "a"]], "rt-ptc-call3": [["name", "x", "a", "b"]],
    "prog-h-throwable":[["cls", "msg"]], "prog-h-defonce": [["v", "f"]], "prog-h-defmulti": [["v", "nm", "d", "dflt", "h"]],
    "prog-h-def-meta!": [["v", "m"]], "prog-h-def-var!": [["v"]], "prog-h-def-unbound": [["v"]],
    "prog-h-type-object": [["qname"]], "prog-h-vs-type": [["x"]], "prog-h-jindex-of": [["s", "x", "from"]],
    "prog-h-jlast-index-of": [["s", "x", "from"]], "prog-h-jreplace": [["s", "t", "r"]], "prog-h-var-field-miss!": [["v", "mname"]],
    "prog-h-field-get": [["inst", "k"]], "prog-h-field-set!": [["inst", "k", "nm", "v"]], "prog-h-raw-get": [["inst", "k"]],
    "prog-h-fieldable?": [["x"]], "prog-h-field-cell": [["v"]], "prog-h-cell-get": [["c"]], "prog-h-cell-put!": [["c", "v"]],
    "prog-h-io!": [["msg"]], "prog-h-clojure-version": [[]], "prog-h-loaded-libs": [[]], "prog-h-local-var": [[]],
    "num-even?": [["x"]], "num-odd?": [["x"]], "num-zero?": [["x"]], "num-pos?": [["x"]], "num-neg?": [["x"]],
    "num-float?": [["x"]], "num-integer?": [["x"]], "num-nat-int?": [["x"]], "num-neg-int?": [["x"]],
    "num-pos-int?": [["x"]], "num-rational?": [["x"]],
    "char-blank?": [["s"]], "char-ends-with?": [["s", "x"]], "char-includes?": [["s", "x"]], "char-starts-with?": [["s", "x"]],
    # UP1 A2: a user namespace's float literal is `(vs.core/rt-dbl-bits hi lo)` and its long literal past the int range
    # `(vs.core/rt-lng-bits hi lo)` (analyzer.vs num-literal-node). MEASURED without them (the A2 builder,
    # 8a7d041cb9650b2f): `(< 5 1e9)` in the REPL answered `Unable to resolve symbol: vs.core/rt-dbl-bits`.
    "rt-dbl-bits": [["hi", "lo"]], "rt-lng-bits": [["hi", "lo"]],
    # The vanilla speed unit (2026-11-10, analyzer.vs subs-call-name): a user namespace's `subs` called with 2 or 3
    # operands is `(vs.core/rt-text-subs2 s b)` / `(vs.core/rt-text-subs3 s b e)`, the rows char-subs's own bodies call.
    # MEASURED without them (pair 756da5f9, the REPL engine compiled from this tree and given the node the route makes):
    # `(vs.core/rt-text-subs2 "héllo" 2)` answered `Unable to resolve symbol: vs.core/rt-text-subs2 in this context`.
    "rt-text-subs2": [["s", "start"]], "rt-text-subs3": [["s", "start", "end"]],
    # Gap 3 (host interop): `(.m x ...)` of a served m on a symbol receiver is
    # `(if (vs.core/rt-map? x) ...)` (analyzer.vs java-served-node). MEASURED without it:
    # `(.toLowerCase "ABC")` in the REPL answered `Unable to resolve symbol: vs.core/rt-map?`.
    "rt-map?": [["x"]],
    # A deftype / defrecord's constructor is `(vs.core/rt-typed {:vs-type "<qname>" …} <kind>)` (macros.vs
    # expand-deftype-leg-k*). MEASURED without it (L15 round 2, the C3 control `(do (deftype T [a]) (.-a (T. 1)))` in
    # the REPL): `Unable to resolve symbol: vs.core/rt-typed in this context`.
    "rt-typed": [["m", "kind"]],
    # P1 record-struct (macros.vs expand-deftype-leg-kh*, 2026-12-03): a type's binding is `(def T
    # (vs.core/prog-h-type-def! "<qname>"))`, a record's block is built over its shape (prog-h-type-shape!,
    # prog-h-rec-shape!, rt-typed-t, rt-struct-get / rt-struct-set-mut), its fields read through rt-field and its map
    # view through prog-h-rec-ext, prog-h-type-key and prog-h-pr-install!. MEASURED without them (cohost boot,
    # 2026-12-04, on the landed pair e81074905acf6c40): `(defrecord R [a b])` in the REPL answered `Unable to resolve
    # symbol: vs.core/prog-h-type-def! in this context`, and loading cohost.io stopped there.
    "prog-h-type-def!": [["qname"]], "prog-h-type-shape!": [["qname", "names", "types"]],
    "prog-h-rec-shape!": [["qname", "names", "types", "mk"]], "rt-typed-t": [["m", "k", "w"]],
    "rt-struct-get": [["s", "i"]], "rt-struct-set-mut": [["s", "i", "v"]], "rt-field": [["x", "lid", "ak", "kw"]],
    "prog-h-rec-ext": [["r", "m", "e"]], "prog-h-type-key": [["t"]], "prog-h-pr-install!": [[]],
    # The rest of the rows analyzer.vs / macros.vs emit (the set difference above, re-taken 2026-12-04): the fold and
    # c9 sites, the protocol table, the line and window views, the field reads, the tuple shapes, the predicates. The
    # namespace rows (prog-h-in-ns, prog-h-ns-load!, prog-h-ns-load-libs!, prog-h-use!, prog-h-load-ns, rt-ns-cur) are
    # the session's own (vs.repl.session's ns form, in-ns, require), and rt-drop-own is the evaluator's (vs.repl.eval:
    # it frees nothing there). MEASURED without them (cohost boot, 2026-12-04): loading cohost.boot stopped with
    # `Unable to resolve symbol: vs.core/rt-kvec? in this context`.
    "prog-h-c9-loop-src?": [["b"]], "prog-h-c9-site": [["code", "rf", "xf", "init", "coll", "rerun"]],
    "prog-h-c9-site-e": [["code", "rf", "xf", "init", "coll", "sl", "env"]], "prog-h-c9-vsum": [["init", "v"]],
    "prog-h-c9-xsum": [["init", "v", "ops", "ns"]], "prog-h-dot-get": [["x", "k"]], "prog-h-fold-deopt!": [[]],
    "prog-h-fold-site": [["rf", "slice-fn", "slices", "init", "rerun"]], "prog-h-fold-slices-of": [["n", "coll"]],
    "prog-h-force-tuple": [["v"]], "prog-h-iface-method": [["c", "iface", "mn"]], "prog-h-lift-install!": [[]],
    "prog-h-line-chunk": [["leaf", "lo", "end"]], "prog-h-line-parts": [["s"]], "prog-h-lzpvcells": [["v", "j",
    "e"]], "prog-h-pp-formatter": [["fmt"]], "prog-h-pp-formatter-out": [["fmt"]], "prog-h-proto-find": [["t",
    "x"]], "prog-h-proto-type!": [["p", "tk", "inline"]], "prog-h-ptab-put!": [["p", "mn", "tk", "f"]],
    "prog-h-ptab-reg!": [["p", "mn", "tab"]], "prog-h-rec-extmap": [["r"]], "prog-h-set-prop!": [["o", "k", "v"]],
    "prog-h-sr-nokv": [["k"]], "prog-h-tuple-shape": [["n", "c"]], "rt-accnew": [[]], "rt-addr": [["x"]],
    "rt-field2": [["x", "l1", "a1", "l2", "a2", "kw"]], "rt-hof-at": [["it", "hi", "lo"]], "rt-indexed?": [["x"]],
    "rt-int32?": [["x"]], "rt-kvec?": [["x"]], "rt-ns-of": [["s"]], "rt-ptc-fn": [["name", "x"]], "rt-range-parts":
    [["c"]], "rt-stream-std": [["k"]], "rt-struct-alloc-t": [["shape", "w", "lay", "flags"]], "rt-window-parts":
    [["c"]],
    # The doors at the call (analyzer.vs gd-*, sd-*, td-*, rd-*, ac-*, 2026-12-09 … 12-23): a user namespace's `(get c k)`,
    # `(:k c)`, `(nth v i)`, `(str a b)`, `conj!`, `assoc!`, a chain of `assoc`s and a map destructure ask a kernel row at
    # the site, tell its "no door" answer by rt-same? and then call core's member. MEASURED without them (2026-12-25, the
    # packed evaluator of 5febf4addbf): 33 of 69 everyday lines went unanswered, most of them with `Unable to resolve symbol:
    # vs.core/rt-get-door` (rt-nth-door, rt-str2-door, prog-h-ac-last …) — `vs -e '(get {:a 1} :a)'` on a fresh install then
    # compiled for minutes. test/vs/hi_repl_vocab_current_test.vs fails when a lowering writes a row this file does not serve.
    "rt-same?": [["a", "b"]], "rt-get-door": [["c", "k", "nf"]], "rt-nth-door": [["v", "i"]],
    "rt-str2-door": [["a", "b"]], "rt-conj-door": [["t", "x"]], "rt-assoc-door": [["t", "k", "v"]],
    "rt-reset-door": [["a", "v"]], "prog--get--2": [["c", "k"]], "prog--get--3": [["c", "k", "nf"]],
    "prog--nth--2": [["v", "i"]], "prog--str--2": [["a", "b"]], "prog--conj!--2": [["t", "x"]],
    "prog--assoc!--3": [["t", "k", "v"]], "prog--reset!--2": [["a", "v"]], "prog--string?--1": [["x"]],
    # `(defmulti area :shape)` (macros.vs -mm-reader-kw), `(declare x) … (def x)`, and clojure.repl's three printers
    "prog-h-defmulti-kwr": [["v", "nm", "d", "dflt", "h", "kr"]], "rt-var-root": [["v"]],
    "prog-h-repl-doc": [["sym"]], "prog-h-repl-dir": [["ns"]], "prog-h-repl-source": [["n"]],
    # clojure.core's values that are rows (analyzer.vs core-value-fn): print-method, print-dup, default-data-readers, Inst; an
    # extend-type / extend-protocol of Inst (macros.vs expand-extend-type-leg*); a line-seq reduced or doseq'd over (ls-source).
    # MEASURED without them (2026-12-25): `(defmethod print-method …)`, `(satisfies? Inst (java.util.Date.))` and
    # `default-data-readers` answered `Unable to resolve symbol: vs.core/print-method-mfn` (inst-protocol …) in this context
    "print-method-mfn": [[]], "print-dup-mfn": [[]], "default-data-readers-map": [[]], "inst-protocol": [[]],
    "core-proto-extend!": [["p", "tk", "mname", "f"]], "vs.interop/line-source": [["rdr"]],
    "prog-h-ac-open": [["m", "k", "v"]], "prog-h-ac-step": [["t", "k", "v"]], "prog-h-ac-last": [["t", "k", "v"]],
    # L15 C6/C8/C11/C14 (host interop): the Java model's lowerings (analyzer.vs java-core-name, java-invoke-node,
    # java-io-form, the `C.` constructor) call vs.interop by its qualified name; the REPL engine composes vs.interop
    # (vs.repl.embed requires it). MEASURED without them: `(.toUpperCase "abc")`, `(type 1)`, `(class "a")`,
    # `(slurp f :encoding "UTF-8")` in the REPL answered `Unable to resolve symbol: vs.interop/invoke` (type-of,
    # class-of, -slurp …) in this context.
    "vs.interop/invoke": [["x", "m", "&", "args"]],
    "vs.interop/construct": [["c", "&", "args"]],
    "vs.interop/type-of": [["x"]], "vs.interop/class-of": [["x"]], "vs.interop/class-for": [["fqcn"]],
    "vs.interop/for-name": [["nm"]], "vs.interop/instance-of?": [["c", "x"]], "vs.interop/class?*": [["x"]],
    "vs.interop/cast": [["c", "x"]], "vs.interop/bases": [["c"]], "vs.interop/supers": [["c"]],
    "vs.interop/line-seq": [["rdr"]], "vs.interop/java-hash": [["x"]], "vs.interop/java-str": [["&", "xs"]],
    # a deftype or reify with a host interface's methods registers its class (macros.vs expand-deftype / expand-reify). MEASURED
    # without them (2026-12-25): `(str (reify Object (toString [_] "me")))` went to a compile of the whole program
    "vs.interop/register-class!": [["fqcn", "info"]], "vs.interop/known-class?": [["fqcn"]],
    "vs.interop/-slurp": [["f"], ["f", "opts"]], "vs.interop/-spit": [["f", "content"], ["f", "content", "opts"]],
}


def roster_reader():
    """scripts/check-js-roster, imported: the ONE reader of the js/ rows and the HOST-ARITIES block both legs use"""
    import importlib.machinery, importlib.util
    path = os.path.join(VS, "scripts", "check-js-roster")
    loader = importlib.machinery.SourceFileLoader("check_js_roster", path)
    spec = importlib.util.spec_from_loader("check_js_roster", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


def js_tables():
    """the REPL evaluator's interop tables (L15 C1/C2/C4/C5/C7), generated from the sources the compiled path is: every
    js/ row the artifact serves as a compiled direct call at exactly its arities (`js-arms`), the HOST-ARITIES block's
    served method arities (`served-methods` — a collection method is core count / nth / get, charAt core nth as the
    analyzer lowers it, any other a direct `.m` call), and the collection methods (`coll-methods`)"""
    r = roster_reader()
    sv = r.served()
    arms = []
    for n in sorted(sv):
        als = sorted(sv[n][0])
        arms.append('"%s" (fn %s)' % (n, " ".join(
            "([%s] (js/%s%s))" % (" ".join("a%d" % i for i in range(k)), n, "".join(" a%d" % i for i in range(k)))
            for k in als)))
    ar, coll = r.host_arities()
    meths = []
    for m in sorted(ar):
        arms_m = []
        for k in sorted(ar[m]):
            ps = "".join(" a%d" % i for i in range(k))
            if m in coll:
                body = "(%s t%s)" % (m, ps)
            elif m == "charAt":
                body = "(nth t%s)" % ps
            elif m == "replace":   # Java's, as the compiled path's (analyzer.vs java-served-node); the host leg is JavaScript's
                body = "(vs.core/prog-h-jreplace t%s)" % ps
            else:
                body = "(.%s t%s)" % (m, ps)
            arms_m.append("%d (fn [t%s] %s)" % (k, ps, body))
        meths.append('"%s" {%s}' % (m, " ".join(arms_m)))
    return arms, meths, sorted(coll), r.aliases()


def head(name):
    """the call head a wrapper writes: an analyzer-emitted row by its qualified name (a name that carries its namespace
    as it is, any other in vs.core), any other name as it is"""
    if name in ANALYZER_EMITTED and "/" not in name:
        return "vs.core/" + name
    return name
BB_ARGLISTS = r"""
(require '[clojure.string] '[clojure.set] '[clojure.walk] '[clojure.edn])
(doseq [n (line-seq (java.io.BufferedReader. *in*))]
  (let [s (symbol n)
        v (try (if (namespace s) (resolve s) (ns-resolve 'clojure.core s)) (catch Exception _ nil))
        m (when (var? v) (meta v))
        al (:arglists m)]
    (println (str n "\t" (if (and al (not (:macro m)))
                            (pr-str (vec (map (fn [a] (vec (map (fn [p] (if (symbol? p) (str p) "_")) a))) al)))
                            "-")))))
"""

EXCLUDED = {
    # special forms and macros the analyzer owns, and names that are not functions
    "def", "declare", "delay", "lazy-seq", "lazy-seq*", "clojure.lang.BigInt",
    "drop the name and the analyzer will reject it", "resolvable not in CORE_IMPLS", "truth_",
    # host interop with no meaning in a wasm guest, and the test runner's internals (Java arrays are core's own since UP1 A2:
    # left out until 2026-12-25, `(aget (int-array [1 2]) 0)`, areduce and every defprotocol went unanswered here)
    "js->clj", "clj->js",
    "available-processors", "*test-results*", "report-pass!", "report-fail!", "use-fixtures",
    "thread-dispatch", "thread-future", "thread-pmap", "thread-spawn", "thread-pmap-sync", "thread-warm-pool!",
    "push-thread-bindings", "pop-thread-bindings", "defmulti-create",
    # the REPL provides its own (output capture, namespaces, require — vs.repl.session)
    "println", "print", "prn", "pr", "printf", "newline", "resolve", "find-ns", "all-ns", "ns-publics", "intern",
    "read-string",
    # the runtime's internal helpers (no Clojure name): not a user's vocabulary
    # — the kernel's key service (L04 C19, the per-epoch key ring: ks_enable / ks_disable / ks_enabled / ks_sync), rows of
    # the 2026-10-25 builder's table (5a97a72a80) the generator read as override names: no Clojure arglists, not vocabulary
    "ks_enable", "ks_disable", "ks_enabled", "ks_sync",
    "array-push", "bound-fn", "cljs.core.UUID", "frame-create", "greater-or-equal", "greater-than",
    "less-or-equal", "less-than", "lookup-value", "make-arity-fn", "make-fn-value", "make-variadic-fn",
    "object-assign", "parse-number", "seq-rest", "throw-error", "values-equal", "values-not-equal",
    "vs--neg-zero",
}
EXCLUDED_PREFIXES = ("wasm-",)


def roster():
    text = open(ROSTER).read()
    body = text[text.index("(def core-var-table"):]
    body = body[: body.index("(set core-var-table)")] if "(set core-var-table)" in body else body
    return [m for m in re.findall(r'"([^"\n]+)"', body)]


def defn_body(text, name):
    body = text[text.index("(defn %s " % name):]
    return body[: body.index("\n(defn ", 1)]


def arity_decls():
    """core.vs's declared arity sets (`;;@arity <name> <spec> …`, the spec fixed counts comma-separated, the last
    `N+` for any count from N on) -> {name: arglists of placeholder params}"""
    out = {}
    for line in open(CORE):
        if not line.startswith(";;@arity "):
            continue
        toks = line.split()[1:]
        for name, spec in zip(toks[0::2], toks[1::2]):
            als = []
            for k in spec.split(","):
                n = int(k.rstrip("+"))
                als.append(["a%d" % i for i in range(n)] + (["&", "more"] if k.endswith("+") else []))
            out[name] = als
    return out


def carried_members():
    """the namespaces the core carries: {"clojure.<ns>/<name>"} for every core.vs member
    `(defn prog--clojure-<ns>--<name>[--<n>|--&] …` (boot.vs st_resolve step 0b links a qualified call to one)"""
    names = set()
    for m in re.finditer(r"^\(defn prog--clojure-(string|set|walk|edn)--(\S+?)(?:--(?:\d+|&))?\s", open(CORE).read(), re.M):
        names.add("clojure.%s/%s" % (m.group(1), m.group(2)))
    if not names:
        sys.exit("gen-vocab: no carried-namespace members in %s" % os.path.relpath(CORE, VS))
    return names


def char_rows():
    """the analyzer's char rows: {row: the Clojure name whose arglists `doc` shows} — `(= full "clojure.core/count")
    "vs.core/char-count"` in text-full-name is "count\""""
    text = open(ANALYZER).read()
    rows = {row: (clj[len("clojure.core/"):] if clj.startswith("clojure.core/") else clj)
            for clj, row in re.findall(r'\(= full "([^"]+)"\) "([^"]+)"', defn_body(text, "text-full-name"))}
    if not rows:
        sys.exit("gen-vocab: no char rows in %s" % os.path.relpath(ANALYZER, VS))
    return rows


def num_rows():
    """the analyzer's num rows: {row: the Clojure name whose arglists `doc` shows} — `(= nm "+") "vs.core/num-add"` in
    num-name, num-arith-name, num-unchecked-name and num-cmpbit-name is "+" (a row two names reach keeps the first)"""
    text = open(ANALYZER).read()
    rows = {}
    for fn in ("num-name", "num-arith-name", "num-unchecked-name", "num-cmpbit-name"):
        for clj, row in re.findall(r'\(= nm "([^"]+)"\) "([^"]+)"', defn_body(text, fn)):
            rows.setdefault(row, clj)
    if not rows:
        sys.exit("gen-vocab: no num rows in %s" % os.path.relpath(ANALYZER, VS))
    return rows


def symtab_rows():
    """the builder's table, one row a line (kind key n funcidx typeidx params sig flags extra): the symtab tool's `rows`,
    compiled into a scratch directory and run with `/` preopened (its paths absolute)"""
    with tempfile.TemporaryDirectory() as d:
        tool = os.path.join(d, "symtab.wasm")
        c = subprocess.run([os.path.join(VS, "bin/vs"), "compile", os.path.join(VS, "toolchain/symtab.vs"), "-o", tool],
                           capture_output=True, text=True)
        if c.returncode != 0 or not os.path.exists(tool):
            sys.exit("gen-vocab: vs compile toolchain/symtab.vs exited %d: %s" % (c.returncode, (c.stdout + c.stderr)[-400:]))
        r = subprocess.run(WASMTIME + ["--dir", "/::/", tool, "rows", SYMTAB], capture_output=True, text=True)
        if r.returncode != 0:
            sys.exit("gen-vocab: symtab rows %s exited %d: %s" % (SYMTAB, r.returncode, (r.stdout + r.stderr)[-400:]))
    return [line.split("\t") for line in r.stdout.splitlines() if line]


def edn_vectors(s):
    """a nested vector of strings in EDN ([["x" "y"] []]) -> Python lists"""
    stack, cur = [], None
    for tok in re.findall(r'\[|\]|"(?:[^"\\]|\\.)*"', s):
        if tok == "[":
            stack.append([])
        elif tok == "]":
            cur = stack.pop()
            if stack:
                stack[-1].append(cur)
        else:
            stack[-1].append(json.loads(tok))
    return cur


def read_arglists(names, refresh):
    if refresh:
        r = subprocess.run(["bb", "-e", BB_ARGLISTS], input="\n".join(names) + "\n", capture_output=True, text=True,
                           check=True)
        open(ARGLISTS, "w").write(r.stdout)
    out = {}
    for line in open(ARGLISTS):
        n, _, al = line.rstrip("\n").partition("\t")
        out[n] = None if al == "-" else edn_vectors(al)
    return out


# `apply` itself: its own positional arguments are limited (above), so past 4 of them they fold into the final seq
SPECIAL = {
    "apply": "(fn ([f args] (apply f args)) ([f x args] (apply f x args)) ([f x y args] (apply f x y args)) "
             "([f x y z args] (apply f x y z args)) ([f a b c d e & more] "
             "(let [xs (cons a (cons b (cons c (cons d (cons e more)))))] (apply f (concat (butlast xs) (last xs))))))",
}


def wrapper(name, arglists):
    """a compiled fn: one arm of direct calls per arity; a variadic arglist expands EXPAND more fixed arms first"""
    if name in SPECIAL:
        return SPECIAL[name]
    fixed = sorted({len(a) for a in arglists if "&" not in a})
    var = [a.index("&") for a in arglists if "&" in a]
    arities = list(fixed)
    rest_at = None
    if var:
        r = min(var)
        # the `& more` arm's fixed params stay within VS_MAX_FIXED, the most a variadic fn VALUE is served with
        # (program_runtime.vs vfn_acc packs its fixed args and the rest into one 4-8-slot pack: nf <= 7). MEASURED before
        # (2026-11-20, pair 96a3910fdc): the arm at EXPAND alone reached 8 fixed params for 42 names (`concat`, `str`,
        # `list` …), and every call of those with 8 or more args — a syntax-quote of 8 parts calls `concat` — threw
        # `Wrong number of args (8) passed to a fn` (stock core.clj's assert-args, so its if-let, when-let …).
        top = max([min(r + EXPAND, VS_MAX_FIXED - 1)] + fixed + [r - 1])
        arities = sorted(set(fixed) | set(range(r, top + 1)))
        rest_at = top + 1
    arms = []
    for n in arities:
        ps = " ".join("a%d" % i for i in range(n))
        arms.append("([%s] (%s%s))" % (ps, head(name), (" " + ps) if ps else ""))
    if rest_at is not None:
        # `apply` takes at most 5 arguments before its seq (measured: 6 trips, 7 or more trap): the arm conses
        # its fixed arguments onto the rest and applies ONE seq
        ps = ["a%d" % i for i in range(rest_at)]
        seq = "more"
        for p in reversed(ps):
            seq = "(cons %s %s)" % (p, seq)
        arms.append("([%s & more] (apply %s %s))" % (" ".join(ps), head(name), seq))
    return "(fn " + " ".join(arms) + ")"


def main():
    arities = {}
    override_names = set()
    for row in symtab_rows():
        kind, key = row[0], row[1]
        if kind == "override":
            m = re.match(r"^(.*)/(\d+|any)$", key)
            name, ar = (m.group(1), m.group(2)) if m else (key, "any")
            if "/" in name and not name.startswith(("clojure.string/", "clojure.set/")):
                continue
            if name.startswith(("vs.", "js/", "__")) or name.startswith("-"):
                continue
            override_names.add(name)
    # a roster name the artifact carries no row for — no arity row, no override, no core member `prog--<name>--` — is
    # one the source tree adds and this artifact does not yet serve: a wrapper calling it would not compile on this
    # builder (THE REPL MODE compiles vocab.vs with it), so it is left out until a landing carries it (L15 C22/C24:
    # the task loop's names land with the core that defines them)
    carried = set()
    for row in symtab_rows():
        k = re.sub(r"/(\d+|any)$", "", row[1])
        carried.add(k)
        m = re.match(r"^vs\.core/prog--(.*?)(?:--(?:\d+|&))?$", row[1])
        if m:
            carried.add(m.group(1))
    uncarried = set(n for n in roster() if n not in carried)
    later = sorted(n for n in uncarried if n in VS_ARGLISTS)
    names = (set(roster()) - uncarried) | override_names
    names = sorted(n for n in names
                   if n not in EXCLUDED and not n.startswith(EXCLUDED_PREFIXES) and " " not in n and n)
    rows = char_rows()
    rows.update({row: clj for row, clj in num_rows().items() if row not in rows})
    served = sorted({clj for clj in rows.values() if clj} - set(names))
    # the carried namespaces' .vs members a WAT row does not already serve (their arglists read for `doc` alone)
    carried = sorted(n for n in carried_members() if n not in names and n not in EXCLUDED)
    als = read_arglists(sorted(set(names) | set(served) | set(carried)), "--arglists" in sys.argv)
    als.update({n: al for n, al in VS_ARGLISTS.items() if n in als})
    missing = [n for n in names + served if n not in als]
    if missing:
        sys.exit("gen-vocab: no arglists row for %s (re-run with --arglists)" % ", ".join(missing))
    names = [n for n in names if als[n] is not None or n in KEPT_VALUES]
    als.update(ANALYZER_EMITTED)
    names = sorted(set(names) | set(ANALYZER_EMITTED))
    decls = arity_decls()
    undeclared = [r for r in rows if r not in decls]
    if undeclared:
        sys.exit("gen-vocab: no ;;@arity row in %s for %s" % (os.path.relpath(CORE, VS), ", ".join(undeclared)))
    # a row's wrapper arms are its declared arity set; `doc` shows the Clojure name's arglists where it serves one
    doc = {row: (als.get(clj) if clj else None) or decls[row] for row, clj in rows.items()}
    als.update({row: decls[row] for row in rows})
    # the carried members' wrapper arms are their declared arity sets, `doc` Clojure's arglists (a babashka row when
    # there is one)
    undeclared = [n for n in carried if n not in decls]
    if undeclared:
        sys.exit("gen-vocab: no ;;@arity row in %s for %s" % (os.path.relpath(CORE, VS), ", ".join(undeclared)))
    doc.update({n: als.get(n) or decls[n] for n in carried})
    als.update({n: decls[n] for n in carried})
    names = sorted(set(names) | set(ANALYZER_EMITTED) | set(rows) | set(carried))

    def q(s):
        return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'

    def shown(al):
        return "(" + " ".join("[" + " ".join(a) + "]" for a in al) + ")"

    entries = [(n, wrapper(n, als[n]) if als[n] else n) for n in names]

    def single_arities(n):
        """the single-arity wrappers of n's fixed arities 0..3, and of every arity of a row the analyzer writes itself
        (its call sites are hot whatever their count: prog-h-c9-site's six, rt-field2's six, added by hand until
        2026-12-25); a call site with k arguments compiles to one"""
        al = als[n]
        if not al or n in SPECIAL:
            return []
        fixed = {len(a) for a in al if "&" not in a}
        var = [a.index("&") for a in al if "&" in a]
        ks = sorted(k for k in range(4) if k in fixed or (var and k >= min(var)))
        if n in ANALYZER_EMITTED:
            ks = sorted(set(ks) | fixed)
        out = []
        for k in ks:
            ps = " ".join("a%d" % i for i in range(k))
            out.append("%d (fn [%s] (%s%s))" % (k, ps, head(n), (" " + ps) if ps else ""))
        return out
    js_arms, js_meths, js_coll, js_al = js_tables()
    lines = [
        ";; GENERATED by vs/repl/gen-vocab.py — do not edit; re-run the generator after a landing.",
        "(ns vs.repl.vocab",
        '  "vs.repl.vocab — the runtime functions the REPL can call: compiled wrappers making direct calls at',
        "   Clojure's arities (vs/repl/gen-vocab.py says why). %d names: the analyzer's core-name roster + the symbol"
        % len(names),
        '   table\'s override names + the rows the analyzer\'s rewrites call + the analyzer\'s char and num rows + the',
        '   members of the namespaces the core carries." {:vs/lang true}',
        "  (:require [clojure.string] [clojure.set] [clojure.walk] [clojure.edn] [vs.interop]))",
        "",
        "(def fns",
        "  {" + "\n   ".join("%s %s" % (q(n), w) for n, w in entries) + "})",
        "",
        ";; one single-arity wrapper per fixed arity 0..3: calling a multi-arity fn VALUE costs ~12 us in this",
        ";; runtime (a single-arity one ~0.04 us, measured), so a call site whose callee is statically a runtime",
        ";; function with k arguments calls the k-arity wrapper (vs.repl.eval c-call)",
        "(def by-arity",
        "  {" + "\n   ".join("%s {%s}" % (q(n), " ".join(single_arities(n))) for n in names if single_arities(n)) + "})",
        "",
        ";; THE INTEROP TABLES (L15 C1/C2/C4/C5/C7): generated from the compiled path's own sources (scripts/check-js-roster's",
        ";; readers: the prog:js/ exports, ground.json's js/ rows, core.vs's prog--js-- rows, analyzer_scope.vs's HOST-ARITIES), so",
        ";; the REPL's evaluator serves exactly what a compiled program does; check-js-roster holds them equal",
        "(def js-arms",
        "  {" + "\n   ".join(js_arms) + "})",
        "",
        "(def served-methods",
        "  {" + "\n   ".join(js_meths) + "})",
        "",
        "(def coll-methods #{" + " ".join(q(c) for c in js_coll) + "})",
        "",
        "(def js-aliases {" + " ".join("%s %s" % (q(a), q(b)) for a, b in js_al) + "})",
        "",
        "(def arglists",
        "  {" + "\n   ".join("%s %s" % (q(n), q(shown(doc.get(n) or als[n]))) for n in names if als[n]) + "})",
        "",
    ]
    open(OUT, "w").write("\n".join(lines))
    print("wrote %s: %d functions (%d wrapped)%s" % (os.path.relpath(OUT, VS), len(names), sum(1 for n in names if als[n]),
          ("; left out until the artifact carries them: " + " ".join(later)) if later else ""))


if __name__ == "__main__":
    main()
