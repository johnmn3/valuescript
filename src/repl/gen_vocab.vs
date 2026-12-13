(ns gen-vocab
  "gen_vocab.vs — writes src/vs/repl/vocab.vs, the REPL's vocabulary of runtime functions (the VS port of the former
   src/repl/gen-vocab.py; its output byte for byte).

     src/repl/gen-vocab               (bash: runs this program from the repository root)
     src/repl/gen-vocab --arglists    (first re-reads src/repl/arglists.tsv from babashka's clojure.core, with
                                      src/repl/arglists.clj: a program cannot start another, so the driver runs bb)
     bin/vs run src/repl/gen_vocab.vs [--root <dir>] [names]
                                      (names: print the names whose arglists the refresh reads, one a line; --root:
                                      read and write under <dir>, a tree of the inputs as of a commit)

   The REPL's evaluator calls runtime functions through a table of function values: a function value only dispatches
   for names the program references in its source (src/repl/REPL-DECISIONS.md §1.4), so every name the REPL can call
   must appear in vocab.vs as a value. The names come from the tables the artifact itself carries:

     * the analyzer's core-name roster, core-var-table in src/vs/core_vars.vs (minus special forms, the JS and wasm
       interop helpers, the test reporters — excluded below);
     * the builder's sealed symbol table (src/vs/kernel/wasm/valuescript.symtab, read with vs.toolchain.symtab, the
       reader toolchain/symtab.vs's rows verb prints): every override row's name (clojure.string/upper-case/1 …);
     * the analyzer's char rows (text-full-name in src/vs/analyzer.vs, UP1 A1): in a user namespace count, subs,
       clojure.string/index-of and last-index-of compile to vs.core/char-count … (strings in chars), so a REPL input
       names those — each keyed by its full name at its declared arity set (core.vs ;;@arity), doc showing the
       arglists of the Clojure name it serves;
     * the namespaces the core carries (UP1 C3): core.vs's prog--clojure-<ns>--<name>[--<n>|--&] members —
       clojure.string's .vs rows, clojure.set, clojure.walk, clojure.edn — each keyed clojure.<ns>/<name> at its
       declared arity set, doc showing Clojure's arglists;
     * the analyzer's num rows (num-name and the defns it falls through to, UP1 A2): in a user namespace +, =, <,
       bit-and, the casts, the predicates … compile to vs.core/num-add, num-equals … (the numeric tower), keyed and
       declared the same way. MEASURED without them (the A2 builder, 8a7d041cb9650b2f): (+ 1 2) in the REPL answered
       Unable to resolve symbol: vs.core/num-add.

   Each entry is a COMPILED WRAPPER making direct calls, one arm per arity — not the runtime function's value.
   Measured (src/repl/REPL-DECISIONS.md E11): 85 runtime functions trap (unreachable) when called through their
   function value even with correct arguments, and every wrong-arity call through a value traps (the instance ends),
   where a compiled function's wrong-arity call is a catchable Wrong number of args trip. The arities are Clojure's
   (:arglists of clojure.core / clojure.string in babashka, kept in src/repl/arglists.tsv); a variadic arglist is
   expanded to expand more fixed arms of direct calls before its & more arm (which applies the value to one consed
   seq). Names with no Clojure arglists stay values (kept-values) or are internal helpers left out (excluded).

   The builder carries no docstrings for its runtime functions; doc shows the arglists (vocab arglists), the REPL's
   own defs and every namespace loaded from source keep their real docstrings and arglists (vs.repl.session).
   Run from the repository root (its paths are relative; the program's files are its working directory's)."
  (:require [vs.file :as file]
            [clojure.string :as str]
            [clojure.edn :as edn]
            [vs.toolchain.symtab :as tab]))

(def roster-path "src/vs/core_vars.vs")
(def analyzer-path "src/vs/analyzer.vs")
(def analyzer-scope-path "src/vs/analyzer_scope.vs")
(def program-runtime-path "src/vs/kernel/wasm/program_runtime.vs")
(def ground-record-path "records/vs.kernel.wasm.program-runtime/module-form/record")
(def core-path "src/vs/core.vs")
(def symtab-path "src/vs/kernel/wasm/valuescript.symtab")
(def out-path "src/vs/repl/vocab.vs")
(def arglists-path "src/repl/arglists.tsv")
(def generator-name "src/repl/gen_vocab.vs")
(def expand 5)
(def vs-max-fixed 7)

;; the directory every path above is read and written under: the repository root (the working directory), or the
;; --root <dir> a check runs it on (a tree of these inputs as of a commit, the output written there)
(def root (atom ""))
(defn- at [p] (str @root p))

(defn- die [msg] (println (str "gen-vocab: " msg)) (System/exit 1))

;; char-escape-string / char-name-string are clojure.core's maps (UP1 A1), values with no arglists
(def kept-values
  #{"System/currentTimeMillis", "sleep", "uuid", "vswap!", "char-escape-string", "char-name-string"})

;; VS's own arities where they differ from Clojure's: `bytes` builds a byte string from any number of parts (bytes and
;; strings — vs/docs/abi.md, Bytes); Clojure's is a one-argument cast to byte[]. Names babashka does not carry:
;; find-keyword (clojure.core's, absent from babashka) and keyword-identical? (ClojureScript's) — UP1 A1's keyword fns;
;; with-precision* (VS's own)
(def vs-arglists
  {"bytes" [["&", "parts"]], "find-keyword" [["name"], ["ns", "name"]],
               "keyword-identical?" [["x", "y"]],
               ;; the function `with-precision` expands to (macros.vs with-precision-core): the body as a thunk under
               ;; a MathContext (UP1 A2; a pass-through before it, left out of the vocabulary then)
               "with-precision*" [["precision", "rounding", "f"]],
               ;; the function `delay` expands to (macros.vs, 2026-12-03): `(delay* (fn* [] body…))`, core.vs prog--delay*.
               ;; MEASURED without it (cohost boot, 2026-12-04, pair e81074905acf6c40): loading cohost.shim stopped with
               ;; `Unable to resolve symbol: delay* in this context`
               "delay*" [["thunk"]],
               ;; L15 C24: the core's task loop (core.vs THE TASK LOOP), VS's own names
               "set-timer!" [["f", "ms", "repeat?"]], "clear-timer!" [["id"]], "queue-microtask!" [["f"]],
               "run-loop!" [[]]})

;; The core rows the analyzer's own rewrites call — not in the roster, so neither the roster nor the symbol table's
;; override names bring them, yet the evaluator runs the IR the analyzer leaves: a statement `swap!` of 2–4 operands is
;; `(vs.core/prog-h-state-swap-stmt<N> (vs.core/rt-win-open) (vs.core/rt-win-q1) (vs.core/rt-win-q2) a f …)`
;; (analyzer.vs vs-stmt-form; vs/docs/semantics.md, Atoms). MEASURED without them: every statement `swap!` the REPL
;; evaluated stopped with `Unable to resolve symbol: vs.core/prog-h-state-swap-stmt2` (vs/repl/test/output_test.vs).
;; Their wrappers call the qualified name: the analyzer does not resolve these bare.
(def analyzer-emitted
  {
    "prog-h-state-swap-stmt2" [["q0", "q1", "q2", "a", "f"]],
    "prog-h-state-swap-stmt3" [["q0", "q1", "q2", "a", "f", "x"]],
    "prog-h-state-swap-stmt4" [["q0", "q1", "q2", "a", "f", "x", "y"]],
    "rt-win-open" [[]], "rt-win-q1" [[]], "rt-win-q2" [[]],
    ;; `(catch <Class> e …)` asks `(vs.core/prog-h-catch? "<fqcn>" e)` whether the clause takes the thrown value (UP1 A3,
    ;; analyzer.vs catch-test). MEASURED without it: `(try (throw (ex-info "x" {})) (catch Exception e …))` in the REPL
    ;; stopped with `Unable to resolve symbol: vs.core/prog-h-catch?` (vs/repl/test/session_test.vs).
    "prog-h-catch?" [["cls", "x"]],
    ;; vs-cohost (2026-11-06): the rows the analyzer emits for ordinary program shapes the REPL evaluates — a set or
    ;; map literal, a `str` of literals, `(var x)` and a dynamic var's read, `defonce`/`defmulti`/a def's metadata, the
    ;; numeric and char predicates, `.indexOf`, `(type x)`, record fields — found by the set difference between the
    ;; names analyzer.vs / macros.vs emit (`"vs.core/<row>"` and `(vs.reader-host/sym "<row>" "vs.core")`) and this
    ;; table; each arity is the emission site's. MEASURED without them: `(load-string …)` of cohost.rewrite stopped
    ;; with `Unable to resolve symbol: vs.core/rt-setof-own` (a set literal), and a fn value minted for the name by
    ;; rt-var-of-fn tripped (a row no compiled code of the program references is not in the link's dispatch).
    "rt-setof-own" [["v"]], "rt-kvmap-own" [["v"]], "rt-scat" [["a", "b"]], "rt-dyn" [["nm", "root"]],
    "rt-var-of" [["nm"]], "rt-var-of-as" [["nm", "routed"]], "rt-var-of-root" [["nm", "root"]],
    "rt-var-set!" [["nm", "v"]], "rt-var?" [["x"]], "rt-regex?" [["x"]],
    ;; L21 A2 (analyzer.vs, THE SUPERSESSION): a loop local's recur argument `(conj acc i)` is `(vs.core/rt-supersede
    ;; acc (conj acc i))`, the kernel row `prog:vs.core/rt-supersede` [old new] -> new (program_runtime.vs
    ;; rk_supersede). MEASURED without it (D72, pairs c0ed2a39 and 756da5f9): `(loop [i 0 acc []] (if (< i 3) (recur (inc
    ;; i) (conj acc i)) acc))` in the REPL answered `Unable to resolve symbol: vs.core/rt-supersede in this context`.
    "rt-supersede" [["old", "new"]],
    "prog-h-throwable" [["cls", "msg"]], "prog-h-defonce" [["v", "f"]], "prog-h-defmulti" [["v", "nm", "d", "dflt", "h"]],
    "prog-h-def-meta!" [["v", "m"]], "prog-h-def-var!" [["v"]], "prog-h-def-unbound" [["v"]],
    "prog-h-type-object" [["qname"]], "prog-h-vs-type" [["x"]], "prog-h-jindex-of" [["s", "x", "from"]],
    "prog-h-jlast-index-of" [["s", "x", "from"]], "prog-h-var-field-miss!" [["v", "mname"]],
    "prog-h-field-get" [["inst", "k"]], "prog-h-field-set!" [["inst", "k", "nm", "v"]], "prog-h-raw-get" [["inst", "k"]],
    "prog-h-fieldable?" [["x"]], "prog-h-field-cell" [["v"]], "prog-h-cell-get" [["c"]], "prog-h-cell-put!" [["c", "v"]],
    "prog-h-io!" [["msg"]], "prog-h-clojure-version" [[]], "prog-h-loaded-libs" [[]], "prog-h-local-var" [[]],
    "num-even?" [["x"]], "num-odd?" [["x"]], "num-zero?" [["x"]], "num-pos?" [["x"]], "num-neg?" [["x"]],
    "num-float?" [["x"]], "num-integer?" [["x"]], "num-nat-int?" [["x"]], "num-neg-int?" [["x"]],
    "num-pos-int?" [["x"]], "num-rational?" [["x"]],
    "char-blank?" [["s"]], "char-ends-with?" [["s", "x"]], "char-includes?" [["s", "x"]], "char-starts-with?" [["s", "x"]],
    ;; UP1 A2: a user namespace's float literal is `(vs.core/rt-dbl-bits hi lo)` and its long literal past the int range
    ;; `(vs.core/rt-lng-bits hi lo)` (analyzer.vs num-literal-node). MEASURED without them (the A2 builder,
    ;; 8a7d041cb9650b2f): `(< 5 1e9)` in the REPL answered `Unable to resolve symbol: vs.core/rt-dbl-bits`.
    "rt-dbl-bits" [["hi", "lo"]], "rt-lng-bits" [["hi", "lo"]],
    ;; The vanilla speed unit (2026-11-10, analyzer.vs subs-call-name): a user namespace's `subs` called with 2 or 3
    ;; operands is `(vs.core/rt-text-subs2 s b)` / `(vs.core/rt-text-subs3 s b e)`, the rows char-subs's own bodies call.
    ;; MEASURED without them (pair 756da5f9, the REPL engine compiled from this tree and given the node the route makes):
    ;; `(vs.core/rt-text-subs2 "héllo" 2)` answered `Unable to resolve symbol: vs.core/rt-text-subs2 in this context`.
    "rt-text-subs2" [["s", "start"]], "rt-text-subs3" [["s", "start", "end"]],
    ;; Gap 3 (host interop): `(.m x ...)` of a served m on a symbol receiver is
    ;; `(if (vs.core/rt-map? x) ...)` (analyzer.vs java-served-node). MEASURED without it:
    ;; `(.toLowerCase "ABC")` in the REPL answered `Unable to resolve symbol: vs.core/rt-map?`.
    "rt-map?" [["x"]],
    ;; A program namespace's (str a b) is one kernel row at the site, (vs.core/rt-str2-door a b), its answer checked by
    ;; (vs.core/rt-same? r a) (analyzer.vs sd-str-form, 2026-12-10). MEASURED without them (eve.db.ds from source on
    ;; main 1a649fd6b56's eval-any, 2026-12-12): (str a b) in the evaluator answered Unable to resolve symbol:
    ;; vs.core/rt-str2-door in this context.
    "rt-str2-door" [["a", "b"]], "rt-same?" [["x", "y"]],
    ;; A deftype / defrecord's constructor is `(vs.core/rt-typed {:vs-type "<qname>" …} <kind>)` (macros.vs
    ;; expand-deftype-leg-k*). MEASURED without it (L15 round 2, the C3 control `(do (deftype T [a]) (.-a (T. 1)))` in
    ;; the REPL): `Unable to resolve symbol: vs.core/rt-typed in this context`.
    "rt-typed" [["m", "kind"]],
    ;; P1 record-struct (macros.vs expand-deftype-leg-kh*, 2026-12-03): a type's binding is `(def T
    ;; (vs.core/prog-h-type-def! "<qname>"))`, a record's block is built over its shape (prog-h-type-shape!,
    ;; prog-h-rec-shape!, rt-typed-t, rt-struct-get / rt-struct-set-mut), its fields read through rt-field and its map
    ;; view through prog-h-rec-ext, prog-h-type-key and prog-h-pr-install!. MEASURED without them (cohost boot,
    ;; 2026-12-04, on the landed pair e81074905acf6c40): `(defrecord R [a b])` in the REPL answered `Unable to resolve
    ;; symbol: vs.core/prog-h-type-def! in this context`, and loading cohost.io stopped there.
    "prog-h-type-def!" [["qname"]], "prog-h-type-shape!" [["qname", "names", "types"]],
    "prog-h-rec-shape!" [["qname", "names", "types", "mk"]], "rt-typed-t" [["m", "k", "w"]],
    "rt-struct-get" [["s", "i"]], "rt-struct-set-mut" [["s", "i", "v"]], "rt-field" [["x", "lid", "ak", "kw"]],
    "prog-h-rec-ext" [["r", "m", "e"]], "prog-h-type-key" [["t"]], "prog-h-pr-install!" [[]],
    ;; The rest of the rows analyzer.vs / macros.vs emit (the set difference above, re-taken 2026-12-04): the fold and
    ;; c9 sites, the protocol table, the line and window views, the field reads, the tuple shapes, the predicates. The
    ;; namespace rows (prog-h-in-ns, prog-h-ns-load!, prog-h-ns-load-libs!, prog-h-use!, prog-h-load-ns, rt-ns-cur) are
    ;; the session's own (vs.repl.session's ns form, in-ns, require), and rt-drop-own is the evaluator's (vs.repl.eval:
    ;; it frees nothing there). MEASURED without them (cohost boot, 2026-12-04): loading cohost.boot stopped with
    ;; `Unable to resolve symbol: vs.core/rt-kvec? in this context`.
    "prog-h-c9-loop-src?" [["b"]], "prog-h-c9-site" [["code", "rf", "xf", "init", "coll", "rerun"]],
    "prog-h-c9-site-e" [["code", "rf", "xf", "init", "coll", "sl", "env"]], "prog-h-c9-vsum" [["init", "v"]],
    "prog-h-c9-xsum" [["init", "v", "ops", "ns"]], "prog-h-dot-get" [["x", "k"]], "prog-h-fold-deopt!" [[]],
    "prog-h-fold-site" [["rf", "slice-fn", "slices", "init", "rerun"]], "prog-h-fold-slices-of" [["n", "coll"]],
    "prog-h-force-tuple" [["v"]], "prog-h-iface-method" [["c", "iface", "mn"]], "prog-h-lift-install!" [[]],
    "prog-h-line-chunk" [["leaf", "lo", "end"]], "prog-h-line-parts" [["s"]], "prog-h-lzpvcells" [["v", "j",
    "e"]], "prog-h-pp-formatter" [["fmt"]], "prog-h-pp-formatter-out" [["fmt"]], "prog-h-proto-find" [["t",
    "x"]], "prog-h-proto-type!" [["p", "tk", "inline"]], "prog-h-ptab-put!" [["p", "mn", "tk", "f"]],
    "prog-h-ptab-reg!" [["p", "mn", "tab"]], "prog-h-rec-extmap" [["r"]], "prog-h-set-prop!" [["o", "k", "v"]],
    "prog-h-sr-nokv" [["k"]], "prog-h-tuple-shape" [["n", "c"]], "rt-accnew" [[]], "rt-addr" [["x"]],
    "rt-field2" [["x", "l1", "a1", "l2", "a2", "kw"]], "rt-hof-at" [["it", "hi", "lo"]], "rt-indexed?" [["x"]],
    "rt-int32?" [["x"]], "rt-kvec?" [["x"]], "rt-ns-of" [["s"]], "rt-ptc-fn" [["name", "x"]], "rt-range-parts"
    [["c"]], "rt-stream-std" [["k"]], "rt-struct-alloc-t" [["shape", "w", "lay", "flags"]], "rt-window-parts"
    [["c"]],   ;; L15 C6/C8/C11/C14 (host interop): the Java model's lowerings (analyzer.vs java-core-name, java-invoke-node,
    ;; java-io-form, the `C.` constructor) call vs.interop by its qualified name; the REPL engine composes vs.interop
    ;; (vs.repl.embed requires it). MEASURED without them: `(.toUpperCase "abc")`, `(type 1)`, `(class "a")`,
    ;; `(slurp f :encoding "UTF-8")` in the REPL answered `Unable to resolve symbol: vs.interop/invoke` (type-of,
    ;; class-of, -slurp …) in this context.
    "vs.interop/invoke" [["x", "m", "&", "args"]],
    "vs.interop/construct" [["c", "&", "args"]],
    "vs.interop/type-of" [["x"]], "vs.interop/class-of" [["x"]], "vs.interop/class-for" [["fqcn"]],
    "vs.interop/for-name" [["nm"]], "vs.interop/instance-of?" [["c", "x"]], "vs.interop/class?*" [["x"]],
    "vs.interop/cast" [["c", "x"]], "vs.interop/bases" [["c"]], "vs.interop/supers" [["c"]],
    "vs.interop/line-seq" [["rdr"]], "vs.interop/java-hash" [["x"]], "vs.interop/java-str" [["&", "xs"]],
    "vs.interop/-slurp" [["f"], ["f", "opts"]], "vs.interop/-spit" [["f", "content"], ["f", "content", "opts"]],
})

(def excluded
  #{
    ;; special forms and macros the analyzer owns, and names that are not functions
    "def", "declare", "delay", "lazy-seq", "lazy-seq*", "with-out-str*", "clojure.lang.BigInt",
    "drop the name and the analyzer will reject it", "resolvable not in CORE_IMPLS", "truth_",
    ;; host interop with no meaning in a wasm guest, and the test runner's internals
    ;; (into-array, to-array, make-array, aclone, aget, aset, alength left this list 2026-12-12: the core serves arrays now,
    ;; and eve.deftype-proto.data's aset stopped Unable to resolve symbol: clojure.core/aset in the evaluator)
    "js->clj", "clj->js",
    "available-processors", "*test-results*", "report-pass!", "report-fail!", "use-fixtures",
    "thread-dispatch", "thread-future", "thread-pmap", "thread-spawn", "thread-pmap-sync", "thread-warm-pool!",
    "push-thread-bindings", "pop-thread-bindings",
    ;; (defmethod-add and defmulti-create left this list 2026-12-13: macros.vs's defmethod expands to (defmethod-add n v
    ;; (fn …)), and eve.flat.chunk's (defmethod print-method FlatList …) stopped Unable to resolve symbol: defmethod-add)
    ;; the REPL provides its own (output capture, namespaces, require — vs.repl.session)
    "println", "print", "prn", "pr", "printf", "newline", "resolve", "find-ns", "all-ns", "ns-publics", "intern",
    "read-string",
    ;; the runtime's internal helpers (no Clojure name): not a user's vocabulary
    ;; — the kernel's key service (L04 C19, the per-epoch key ring: ks_enable / ks_disable / ks_enabled / ks_sync), rows of
    ;; the 2026-10-25 builder's table (5a97a72a80) the generator read as override names: no Clojure arglists, not vocabulary
    "ks_enable", "ks_disable", "ks_enabled", "ks_sync",
    "array-push", "bound-fn", "cljs.core.UUID", "frame-create", "greater-or-equal", "greater-than",
    "less-or-equal", "less-than", "lookup-value", "make-arity-fn", "make-fn-value", "make-variadic-fn",
    "object-assign", "parse-number", "seq-rest", "throw-error", "values-equal", "values-not-equal",
    "vs--neg-zero",
})

(def excluded-prefixes ["wasm-"])

;; apply itself: its own positional arguments are limited, so past 4 of them they fold into the final seq
(def special
  {"apply" (str "(fn ([f args] (apply f args)) ([f x args] (apply f x args)) ([f x y args] (apply f x y args)) "
                "([f x y z args] (apply f x y z args)) ([f a b c d e & more] "
                "(let [xs (cons a (cons b (cons c (cons d (cons e more)))))] (apply f (concat (butlast xs) (last xs))))))")})

;; ── the readers ───────────────────────────────────────────────────────────────────────────────────────────────────

(defn- slurp-src [p] (try (file/read-file (at p)) (catch Exception e (die (ex-message e)))))

;; the emitted rows (emitted-rows below) a wrapper calls by their qualified name, as analyzer-emitted's
(def qualified (atom #{}))

(defn- head
  "the call head a wrapper writes: an analyzer-emitted row by its qualified name (a name that carries its namespace
   as it is, any other in vs.core); a core member row prog--<name>--<n> the analyzer emits by the core name it is
   (session.vs served prog--string?--1 so by hand); any other name as it is"
  [nm]
  (let [m (re-matches #"prog--(.+)--(?:\d+|&)" nm)]
    (cond
      (and m (contains? @qualified nm)) (nth m 1)
      (and (or (contains? analyzer-emitted nm) (contains? @qualified nm)) (not (str/includes? nm "/"))) (str "vs.core/" nm)
      :else nm)))

(defn- roster
  "core-var-table's names: every quoted run of core_vars.vs from (def core-var-table up to (set core-var-table)"
  []
  (let [text (slurp-src roster-path)
        body (subs text (str/index-of text "(def core-var-table"))
        cut (str/index-of body "(set core-var-table)")
        body (if cut (subs body 0 cut) body)]
    (mapv second (re-seq #"\"([^\"\n]+)\"" body))))

(defn- defn-body [text nm]
  (let [body (subs text (str/index-of text (str "(defn " nm " ")))
        end (str/index-of body "\n(defn " 1)]
    (subs body 0 end)))

(defn- has-amp? [a] (boolean (some #(= % "&") a)))
(defn- amp-at [a] (first (keep-indexed (fn [i p] (when (= p "&") i)) a)))
(defn- params [n] (mapv #(str "a" %) (range n)))

(defn- arity-decls
  "core.vs's declared arity sets (;;@arity <name> <spec> …, the spec fixed counts comma-separated, the last N+ for any
   count from N on) -> {name arglists of placeholder params}"
  []
  (reduce
   (fn [out line]
     (if-not (str/starts-with? line ";;@arity ")
       out
       (let [toks (vec (rest (remove str/blank? (str/split line #"\s+"))))]
         (reduce (fn [o [nm spec]]
                   (assoc o nm (mapv (fn [k]
                                       (let [n (parse-long (str/replace k "+" ""))]
                                         (into (params n) (when (str/ends-with? k "+") ["&" "more"]))))
                                     (str/split spec #","))))
                 out (partition 2 toks)))))
   {} (str/split-lines (slurp-src core-path))))

(defn- carried-members
  "the namespaces the core carries: #{clojure.<ns>/<name>} for every core.vs member
   (defn prog--clojure-<ns>--<name>[--<n>|--&] … (boot.vs st_resolve step 0b links a qualified call to one)"
  []
  (let [names (set (keep (fn [line]
                           (when-let [m (re-find #"^\(defn prog--clojure-(string|set|walk|edn)--(\S+?)(?:--(?:\d+|&))?\s"
                                                 (str line "\n"))]
                             (str "clojure." (nth m 1) "/" (nth m 2))))
                         (str/split-lines (slurp-src core-path))))]
    (when (empty? names) (die (str "no carried-namespace members in " core-path)))
    names))

(defn- char-rows
  "the analyzer's char rows: {row the Clojure name whose arglists doc shows} — (= full \"clojure.core/count\")
   \"vs.core/char-count\" in text-full-name is \"count\""
  []
  (let [rows (into {} (map (fn [[_ clj row]]
                             [row (if (str/starts-with? clj "clojure.core/") (subs clj (count "clojure.core/")) clj)])
                           (re-seq #"\(= full \"([^\"]+)\"\) \"([^\"]+)\""
                                   (defn-body (slurp-src analyzer-path) "text-full-name"))))]
    (when (empty? rows) (die (str "no char rows in " analyzer-path)))
    rows))

(defn- num-rows
  "the analyzer's num rows: {row the Clojure name whose arglists doc shows} — (= nm \"+\") \"vs.core/num-add\" in
   num-name, num-arith-name, num-unchecked-name and num-cmpbit-name is \"+\" (a row two names reach keeps the first)"
  []
  (let [text (slurp-src analyzer-path)
        rows (reduce (fn [m [_ clj row]] (if (contains? m row) m (assoc m row clj)))
                     {}
                     (mapcat #(re-seq #"\(= nm \"([^\"]+)\"\) \"([^\"]+)\"" (defn-body text %))
                             ["num-name" "num-arith-name" "num-unchecked-name" "num-cmpbit-name"]))]
    (when (empty? rows) (die (str "no num rows in " analyzer-path)))
    rows))

(defn- symtab-rows
  "the builder's table: [kind key] a row, as the symtab tool's rows verb prints them (toolchain/symtab.vs)"
  []
  (let [t (try (tab/read-table (at symtab-path)) (catch Exception e (die (str "symtab " symtab-path ": " (ex-message e)))))]
    (mapv (fn [r] [(tab/kind-name (tab/row-kind t r)) (tab/row-key t r)]) (range (:nrows t)))))

(defn- read-arglists
  "src/repl/arglists.tsv: {name arglists, or nil for a name with none (-)}"
  []
  (into {} (keep (fn [line]
                   (when (seq line)
                     (let [i (str/index-of line "\t")
                           n (if i (subs line 0 i) line)
                           al (if i (subs line (inc i)) "")]
                       [n (if (= al "-") nil (edn/read-string al))])))
                 (str/split-lines (slurp-src arglists-path)))))

;; ── the interop tables: scripts/check-js-roster's readers (served, aliases, host_arities), the same sources ─────────

(defn- block [path nm]
  (let [text (slurp-src path)
        b (str/index-of text (str "BEGIN " nm "\n"))]
    (when b
      (let [from (+ b (count (str "BEGIN " nm "\n")))
            e (str/index-of text (str "END " nm) from)]
        (when e (subs text from e))))))

(defn- served
  "{name sorted arities} for every js/ name a row serves (kr.* rows included): the program runtime's
   prog:js/<name>/<n> exports, the ground rows of program_runtime's context record (link ground u.f<n> js/<name> …),
   and core.vs's prog--js--<name>--<n> rows (. spelled -)"
  []
  (let [prog (map (fn [[_ n k]] [n (parse-long k)])
                  (re-seq #"\{:export \"prog:js/([^\"]+?)/(\d+)\"\}" (slurp-src program-runtime-path)))
        ground (keep (fn [line]
                       (let [f (remove str/blank? (str/split (first (str/split line #"#" 2)) #"\s+"))]
                         (when (and (>= (count f) 4) (= (take 2 f) ["link" "ground"]))
                           (let [n (nth f 3) m (re-matches #"u\.f(\d)" (nth f 2))]
                             (when (and (str/starts-with? n "js/") m)
                               [(subs n 3) (parse-long (nth m 1))])))))
                     (str/split-lines (slurp-src ground-record-path)))
        core (keep (fn [line]
                     (when-let [m (re-find #"^\(defn prog--js--([A-Za-z0-9_$.-]+?)--(\d+) " line)]
                       [(str/replace (nth m 1) "-" ".") (parse-long (nth m 2))]))
                   (str/split-lines (slurp-src core-path)))]
    (reduce (fn [out [n k]] (update out n (fnil conj #{}) k)) {} (concat prog ground core))))

(defn- mmap-rows
  "{\"mmap/<name>\" arglists} for every prog:mmap/<name>/<n> export of the program runtime: the memory rows a program
   names directly (eve.host, eve.region, eve.thread-host: reserve!, i32, cas-i32!, wait-i32, notify! …), which the full
   compiler inlines or calls by that name and the evaluator reaches only through a wrapper. MEASURED without them
   (eve.db.ds from source on main 1a649fd6b56's eval-any, 2026-12-12): loading eve.host answered Unable to resolve
   symbol: mmap/reserve!"
  []
  (reduce (fn [m [_ n k]] (update m (str "mmap/" n) (fnil conj []) (params (parse-long k))))
          {} (re-seq #"\{:export \"prog:mmap/([^\"]+?)/(\d+)\"\}" (slurp-src program-runtime-path))))

;; THE LIBRARIES THE EVALUATOR HOLDS COMPILED: a namespace whose names the vocabulary keys (vs.interop) is built in to
;; the evaluator (session.vs builtin-ns?), so a require of it loads nothing and every public fn of it a source names
;; must be a vocabulary row. MEASURED with only the lowering's rows (eve.db.ds from source on the eval-any evaluator,
;; 2026-12-12): loading java.util.NoSuchElementException (src/java, through java.util.concurrent.ConcurrentHashMap)
;; stopped Unable to resolve symbol: vs.interop/register-class! — the src/java class files call register-class!,
;; new-object, throw!, find-method …
(def compiled-libraries [["vs.interop" "src/vs/interop.vs"]])

(defn- skip-form
  "the index just past the form that starts at i of s (a list, vector, map, string, character or token), comments
   inside skipped"
  [s i]
  (let [n (count s) c (nth s i)]
    (cond
      (= c \") (loop [j (inc i)] (cond (>= j n) n (= (nth s j) \\) (recur (+ j 2)) (= (nth s j) \") (inc j) :else (recur (inc j))))
      (= c \\) (loop [j (+ i 2)] (if (and (< j n) (not (contains? #{\space \newline \tab \) \] \}} (nth s j)))) (recur (inc j)) j))
      (contains? #{\( \[ \{} c)
      (loop [j (inc i)]
        (cond (>= j n) n
              (contains? #{\) \] \}} (nth s j)) (inc j)
              (= (nth s j) \;) (recur (or (str/index-of s "\n" j) n))
              (contains? #{\space \newline \tab \,} (nth s j)) (recur (inc j))
              :else (recur (skip-form s j))))
      :else (loop [j i] (if (and (< j n) (not (contains? #{\space \newline \tab \, \( \) \[ \] \{ \} \"} (nth s j)))) (recur (inc j)) j)))))

(defn- skip-blank [s i]
  (let [n (count s)]
    (loop [j i]
      (cond (>= j n) n
            (contains? #{\space \newline \tab \,} (nth s j)) (recur (inc j))
            (= (nth s j) \;) (recur (or (str/index-of s "\n" j) n))
            :else j))))

(defn- param-names
  "a parameter vector's text -> its names, a destructuring parameter as \"_\""
  [v]
  (loop [j (skip-blank v 1) out []]
    (if (or (>= j (count v)) (= (nth v j) \]))
      out
      (let [e (skip-form v j) t (subs v j e)]
        (recur (skip-blank v e) (conj out (if (contains? #{\[ \{} (nth t 0)) "_" t)))))))

(defn- defn-arglists
  "the arglists of the defn whose name ends at i of s: a docstring and an attribute map skipped, then one parameter
   vector or one (params body) list per arity"
  [s i]
  (let [j (skip-blank s i)
        j (if (= (nth s j) \") (skip-blank s (skip-form s j)) j)
        j (if (= (nth s j) \{) (skip-blank s (skip-form s j)) j)]
    (if (= (nth s j) \[)
      [(param-names (subs s j (skip-form s j)))]
      (loop [k j out []]
        (if (and (< k (count s)) (= (nth s k) \())
          (let [v (skip-blank s (inc k))]
            (recur (skip-blank s (skip-form s k))
                   (if (= (nth s v) \[) (conj out (param-names (subs s v (skip-form s v)))) out)))
          out)))))

(defn- library-rows
  "{\"<ns>/<name>\" arglists} for every public defn (a top-level (defn <name>, not defn-) of compiled-libraries"
  []
  (into {} (for [[nsn path] compiled-libraries
                 :let [s (slurp-src path)]
                 at (loop [from 0 out []]
                      (let [i (str/index-of s "\n(defn " from)]
                        (if (nil? i) out (recur (inc i) (conj out (+ i (count "\n(defn ")))))))
                 :let [e (skip-form s at) nm (subs s at e)]
                 :when (and (seq nm) (not (str/starts-with? nm "^")))
                 :let [als (defn-arglists s e)]
                 :when (seq als)]
             [(str nsn "/" nm) als])))

;; THE REST OF THE EMITTED ROWS, read rather than listed: every vs.core row analyzer.vs and macros.vs emit
;; ((vs.reader-host/sym "<row>" "vs.core") and "vs.core/<row>", the set difference analyzer-emitted's comment took by
;; hand) that no table above carries, its arity the program runtime's export ({:export "prog:vs.core/<row>"} [params]),
;; else core.vs's defn, else a core member row's own --<n>. The session's own rows (namespaces, rt-drop-own) and a type
;; name are not calls. MEASURED without them (eve.db.ds from source on the eval-any evaluator, 2026-12-12): loading
;; eve.deftype-proto.data stopped Unable to resolve symbol: vs.core/rt-get-door — the door rows (get, nth, assoc!,
;; conj!, reset!) the analyzer emits since 2026-12-10, and the member rows prog--get--2 …
(def session-owned #{"prog-h-in-ns" "prog-h-load-ns" "prog-h-ns-load!" "prog-h-ns-load-libs!" "prog-h-use!" "rt-ns-cur"
                     "rt-drop-own"})

(defn- vector-at [s i] (let [j (skip-blank s i)] (when (and (< j (count s)) (= (nth s j) \[)) (param-names (subs s j (skip-form s j))))))

(defn- emitted-rows
  "{row arglists} for the vs.core rows the analyzer and macros emit, every one but known (the names already carried)"
  [known]
  (let [src (str (slurp-src analyzer-path) (slurp-src "src/vs/macros.vs"))
        prt (slurp-src program-runtime-path)
        core (slurp-src core-path)
        rows (sort (set (concat (map second (re-seq #"\(vs\.reader-host/sym \"([^\"]+)\" \"vs\.core\"\)" src))
                                (map second (re-seq #"\"vs\.core/([^\"/ ]+)\"" src))
                                ;; a row the emitter names under a condition ((sym (if declared? "rt-var-root" …) "vs.core")):
                                ;; any string of theirs that is a program runtime vs.core export
                                (let [lits (set (map second (re-seq #"\"([^\"\s]+)\"" src)))]
                                  (filter lits (map second (re-seq #"\{:export \"prog:vs\.core/([^\"/]+)\"\}" prt))))
                                ;; a row the emitter names by a computed suffix ((sym (str "rt-ptc-call" ar) "vs.core")): every
                                ;; program runtime vs.core export that starts with the literal prefix. MEASURED without (eval-any
                                ;; evaluator, 2026-12-13): (-q0 (->R0 1 2) 3), a protocol method of 2 params, stopped Unable to
                                ;; resolve symbol: vs.core/rt-ptc-call2
                                (let [pfx (map second (re-seq #"\(vs\.reader-host/sym \(str \"([^\"]+)\"" src))
                                      exs (map second (re-seq #"\{:export \"prog:vs\.core/([^\"/]+)\"\}" prt))]
                                  (filter (fn [e] (some (fn [x] (str/starts-with? e x)) pfx)) exs))
                                ;; THE CORE VALUES: the vs.core fn of no args core-value-fn reads a bare name as
                                ;; (print-method -> (vs.core/print-method-mfn)). MEASURED without (eval-any evaluator,
                                ;; 2026-12-13): (defmethod print-method String …) stopped Unable to resolve symbol:
                                ;; vs.core/print-method-mfn
                                (let [i (str/index-of src "(defn core-value-fn")
                                      e (when i (str/index-of src ":else nil" i))]
                                  (when e (map second (re-seq #"\(= nm \"[^\"]+\"\) \"([^\"]+)\"" (subs src i e))))))))
        found (for [n rows
                    :when (and (not (contains? known n)) (not (contains? session-owned n))
                               (re-matches #"[a-z].*" n))]
                (let [m (re-matches #"prog--(.+)--(\d+|&)" n)
                      ex (str "{:export \"prog:vs.core/" n "\"}")
                      ei (str/index-of prt ex)
                      d (or (str/index-of core (str "\n(defn " n " ")) (str/index-of core (str "\n(defn " n "\n")))]
                  [n (cond
                       m (if (= (nth m 2) "&") [["&" "more"]] [(params (parse-long (nth m 2)))])
                       ei (when-let [v (vector-at prt (+ ei (count ex)))] [v])
                       d (defn-arglists core (+ d (count (str "\n(defn " n))))
                       :else nil)]))
        none (map first (remove second found))]
    (when (seq none) (die (str "no arity for the emitted rows " (str/join ", " none))))
    (into {} found)))

(defn- aliases []
  (mapv (fn [[_ a b]] [a b]) (re-seq #"\(= nm \"([^\"]+)\"\) \"([^\"]+)\"" (or (block analyzer-scope-path "JS-ALIASES") ""))))

(defn- host-arities []
  (let [b (block analyzer-scope-path "HOST-ARITIES")]
    (when-not b (die (str "no HOST-ARITIES block in " analyzer-scope-path)))
    (let [ar (reduce (fn [m [_ meth k]] (update m meth (fnil conj #{}) (parse-long k)))
                     {} (re-seq #"\(and \(= m \"([^\"]+)\"\) \(= k (\d+)\)\)" b))
          i (str/index-of b "host-coll-method?")
          coll (if i (set (map second (re-seq #"\(= m \"([^\"]+)\"\)" (subs b (+ i (count "host-coll-method?")))))) #{})]
      [ar coll])))

(defn- js-tables []
  (let [sv (served)
        arms (for [n (sort (keys sv))]
               (str "\"" n "\" (fn "
                    (str/join " " (for [k (sort (get sv n))]
                                    (str "([" (str/join " " (params k)) "] (js/" n (apply str (map #(str " " %) (params k))) "))")))
                    ")"))
        [ar coll] (host-arities)
        meths (for [m (sort (keys ar))]
                (str "\"" m "\" {"
                     (str/join " " (for [k (sort (get ar m))]
                                     (let [ps (apply str (map #(str " " %) (params k)))
                                           body (cond (contains? coll m) (str "(" m " t" ps ")")
                                                      (= m "charAt") (str "(nth t" ps ")")
                                                      :else (str "(." m " t" ps ")"))]
                                       (str k " (fn [t" ps "] " body ")"))))
                     "}"))]
    [arms meths (sort coll) (aliases)]))

;; ── the wrappers ──────────────────────────────────────────────────────────────────────────────────────────────────

(defn- call-arm [nm n]
  (let [ps (str/join " " (params n))]
    (str "([" ps "] (" (head nm) (if (seq ps) (str " " ps) "") "))")))

(defn- wrapper
  "a compiled fn: one arm of direct calls per arity; a variadic arglist expands expand more fixed arms first"
  [nm arglists]
  (or (get special nm)
      (let [fixed (sort (set (map count (remove has-amp? arglists))))
            var (map amp-at (filter has-amp? arglists))
            r (when (seq var) (apply min var))
            ;; the & more arm's fixed params stay within vs-max-fixed, the most a variadic fn VALUE is served with
            ;; (program_runtime.vs vfn_acc packs its fixed args and the rest into one 4-8-slot pack: nf <= 7). MEASURED
            ;; before (2026-11-20, pair 96a3910fdc): the arm at expand alone reached 8 fixed params for 42 names
            ;; (concat, str, list …), and every call of those with 8 or more args threw Wrong number of args (8)
            top (when r (apply max (concat [(min (+ r expand) (dec vs-max-fixed))] fixed [(dec r)])))
            arities (if r (sort (into (set fixed) (range r (inc top)))) fixed)
            arms (mapv #(call-arm nm %) arities)
            ;; apply takes at most 5 arguments before its seq (measured: 6 trips, 7 or more trap): the arm conses its
            ;; fixed arguments onto the rest and applies ONE seq
            arms (if r
                   (let [ps (params (inc top))
                         sq (reduce (fn [s p] (str "(cons " p " " s ")")) "more" (reverse ps))]
                     (conj arms (str "([" (str/join " " ps) " & more] (apply " (head nm) " " sq "))")))
                   arms)]
        (str "(fn " (str/join " " arms) ")"))))

;; by-arity rows past arity 3: written by hand into vocab.vs with the rows they serve (25bebf54989 rt-field; 014502dd47b
;; the c9 / fold sites, the protocol table, the record shape, rt-field2, rt-struct-alloc-t), never by the former
;; gen-vocab.py (its arities 0..3 only), and kept so the generated file is the one main carries. eval.vs static-fn asks
;; by-arity for k <= 3 alone, so a call never reaches these.
(def wide-by-arity
  #{"prog-h-c9-site" "prog-h-c9-site-e" "prog-h-c9-xsum" "prog-h-fold-site" "prog-h-ptab-put!" "prog-h-rec-shape!"
    "rt-field" "rt-field2" "rt-struct-alloc-t"})

(defn- single-arities
  "the single-arity wrappers of nm's fixed arities 0..3 (a call site with k arguments compiles to one), and a
   wide-by-arity row's fixed arities past 3"
  [nm al]
  (if (or (empty? al) (contains? special nm))
    []
    (let [fixed (set (map count (remove has-amp? al)))
          var (map amp-at (filter has-amp? al))
          ks (concat (filter #(or (contains? fixed %) (and (seq var) (>= % (apply min var)))) (range 4))
                     (when (contains? wide-by-arity nm) (sort (filter #(> % 3) fixed))))]
      (mapv (fn [k] (let [ps (str/join " " (params k))]
                      (str k " (fn [" ps "] (" (head nm) (if (seq ps) (str " " ps) "") "))")))
            ks))))

(defn- q [s] (str "\"" (-> s (str/replace "\\" "\\\\") (str/replace "\"" "\\\"")) "\""))

(defn- shown [al] (str "(" (str/join " " (map #(str "[" (str/join " " %) "]") al)) ")"))

;; ── the names ─────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- excluded? [n] (or (contains? excluded n) (some #(str/starts-with? n %) excluded-prefixes)))

(defn- macro-core-rows
  "{name arglists} for the bare core names macros.vs writes into an expansion ((-sym \"defmethod-add\") …) that core.vs
   serves as member rows prog--<name>--<n> and the vocabulary does not carry yet (not in known): their arities the rows'.
   MEASURED without (eve.db.ds from source on the eval-any evaluator, 2026-12-12): eve.flat.chunk's
   (defmethod print-method FlatList …) stopped Unable to resolve symbol: defmethod-add"
  [known]
  (let [core (slurp-src core-path)
        arities (reduce (fn [m [_ n k]] (update m n (fnil conj #{}) k)) {}
                        (re-seq #"\n\(defn prog--([^\s]+?)--(\d+|&) " core))]
    (into {} (for [n (sort (set (map second (re-seq #"\(-sym \"([^\"/ ]+)\"\)" (slurp-src "src/vs/macros.vs")))))
                   :when (and (not (contains? known n)) (contains? arities n) (re-matches #"[a-z].*" n))]
               [n (vec (for [k (sort (get arities n))] (if (= k "&") ["&" "more"] (params (parse-long k)))))]))))

(defn- vocabulary
  "{:names :als :doc :later :refresh}: the names the vocabulary carries, their wrappers' arglists and doc's, the roster
   names left out until the artifact carries them, and the names whose arglists a refresh reads (names-only?: just :refresh,
   before arglists.tsv is read or checked, as the refresh needs it)"
  [names-only?]
  (let [rows (symtab-rows)
        override-names (set (keep (fn [[kind k]]
                                    (when (= kind "override")
                                      (let [m (re-matches #"(.*)/(\d+|any)" k)
                                            nm (if m (nth m 1) k)]
                                        (when-not (or (and (str/includes? nm "/")
                                                           (not (or (str/starts-with? nm "clojure.string/")
                                                                    (str/starts-with? nm "clojure.set/"))))
                                                      (some #(str/starts-with? nm %) ["vs." "js/" "__" "-"]))
                                          nm))))
                                  rows))
        ;; a roster name the artifact carries no row for — no arity row, no override, no core member prog--<name>-- —
        ;; is one the source tree adds and this artifact does not yet serve: a wrapper calling it would not compile on
        ;; this builder (THE REPL MODE compiles vocab.vs with it), so it is left out until a landing carries it (L15
        ;; C22/C24: the task loop's names land with the core that defines them)
        carried (reduce (fn [s [_ k]]
                          (let [s (conj s (str/replace k #"/(\d+|any)$" ""))
                                m (re-matches #"vs\.core/prog--(.*?)(?:--(?:\d+|&))?" k)]
                            (if m (conj s (nth m 1)) s)))
                        #{} rows)
        ros (roster)
        uncarried (set (remove carried ros))
        later (sort (filter #(contains? vs-arglists %) uncarried))
        names (sort (filter #(and (not (excluded? %)) (not (str/includes? % " ")) (seq %))
                            (into (apply disj (set ros) uncarried) override-names)))
        rws (merge (num-rows) (char-rows))
        served-names (sort (apply disj (set (filter seq (vals rws))) names))
        ;; the carried namespaces' .vs members a WAT row does not already serve (their arglists read for doc alone)
        cm (sort (remove #(or (contains? (set names) %) (contains? excluded %)) (carried-members)))
        refresh (sort (into (into (set names) served-names) cm))
        als (if names-only? {} (read-arglists))
        als (merge als (into {} (filter #(contains? als (key %)) vs-arglists)))
        missing (remove #(contains? als %) (concat names served-names))
        _ (when (and (not names-only?) (seq missing)) (die (str "no arglists row for " (str/join ", " missing) " (re-run with --arglists)")))
        ;; a name babashka has no arglists for (a VS name: binary, binary?, slurp-bytes …) takes its declared arity set,
        ;; core.vs's ;;@arity row, when it has one. MEASURED without (eve.db.ds from source on the eval-any evaluator,
        ;; 2026-12-12): loading eve.flat.chunk stopped Unable to resolve symbol: binary — eve.flat-io's chunk calls it
        decls (arity-decls)
        als (reduce (fn [m n] (if (and (nil? (get m n)) (seq (get decls n))) (assoc m n (get decls n)) m)) als names)
        names (filter #(or (some? (get als %)) (contains? kept-values %)) names)
        als (merge als analyzer-emitted)
        mm (merge (library-rows) (mmap-rows))
        als (merge als (apply dissoc mm (keys analyzer-emitted)))
        undeclared (remove #(contains? decls %) (keys rws))
        _ (when (and (not names-only?) (seq undeclared)) (die (str "no ;;@arity row in " core-path " for " (str/join ", " undeclared))))
        ;; a row's wrapper arms are its declared arity set; doc shows the Clojure name's arglists where it serves one
        doc (into {} (map (fn [[row clj]] (let [a (when (seq clj) (get als clj))] [row (if (seq a) a (get decls row))])) rws))
        als (merge als (into {} (map (fn [row] [row (get decls row)]) (keys rws))))
        ;; the carried members' wrapper arms are their declared arity sets, doc Clojure's arglists (a babashka row when
        ;; there is one)
        undeclared (remove #(contains? decls %) cm)
        _ (when (and (not names-only?) (seq undeclared)) (die (str "no ;;@arity row in " core-path " for " (str/join ", " undeclared))))
        doc (merge doc (into {} (map (fn [n] (let [a (get als n)] [n (if (seq a) a (get decls n))])) cm)))
        als (merge als (into {} (map (fn [n] [n (get decls n)]) cm)))
        known (-> (set names) (into (keys analyzer-emitted)) (into (keys mm)) (into (keys rws)) (into cm)
                  (into (keys vs-arglists)) (into excluded))
        known (into known (map #(str/replace % #"^vs\.core/" "") known))
        er (if names-only? {} (emitted-rows known))
        _ (reset! qualified (set (keys er)))
        als (merge als er)
        mc (if names-only? {} (macro-core-rows (into known (keys er))))
        als (merge als mc)
        names (sort (-> (set names) (into (keys analyzer-emitted)) (into (keys mm)) (into (keys rws)) (into cm)
                        (into (keys er)) (into (keys mc))))]
    {:names names :als als :doc doc :later later :refresh refresh}))

(defn- write-vocab []
  (let [{:keys [names als doc later]} (vocabulary false)
        entries (map (fn [n] [n (let [a (get als n)] (if (seq a) (wrapper n a) n))]) names)
        [js-arms js-meths js-coll js-al] (js-tables)
        lines [(str ";; GENERATED by " generator-name " — do not edit; re-run the generator after a landing.")
               "(ns vs.repl.vocab"
               "  \"vs.repl.vocab — the runtime functions the REPL can call: compiled wrappers making direct calls at"
               (str "   Clojure's arities (" generator-name " says why). " (count names) " names: the analyzer's core-name roster + the symbol")
               "   table's override names + the rows the analyzer's rewrites call + the analyzer's char and num rows + the"
               "   members of the namespaces the core carries.\" {:vs/lang true}"
               "  (:require [clojure.string] [clojure.set] [clojure.walk] [clojure.edn] [vs.interop]))"
               ""
               "(def fns"
               (str "  {" (str/join "\n   " (map (fn [[n w]] (str (q n) " " w)) entries)) "})")
               ""
               ";; one single-arity wrapper per fixed arity 0..3: calling a multi-arity fn VALUE costs ~12 us in this"
               ";; runtime (a single-arity one ~0.04 us, measured), so a call site whose callee is statically a runtime"
               ";; function with k arguments calls the k-arity wrapper (vs.repl.eval c-call)"
               "(def by-arity"
               (str "  {" (str/join "\n   " (keep (fn [n] (let [s (single-arities n (get als n))]
                                                           (when (seq s) (str (q n) " {" (str/join " " s) "}"))))
                                                 names)) "})")
               ""
               ";; THE INTEROP TABLES (L15 C1/C2/C4/C5/C7): generated from the compiled path's own sources (scripts/check-js-roster's"
               ";; readers: the prog:js/ exports, ground.json's js/ rows, core.vs's prog--js-- rows, analyzer_scope.vs's HOST-ARITIES), so"
               ";; the REPL's evaluator serves exactly what a compiled program does; check-js-roster holds them equal"
               "(def js-arms"
               (str "  {" (str/join "\n   " js-arms) "})")
               ""
               "(def served-methods"
               (str "  {" (str/join "\n   " js-meths) "})")
               ""
               (str "(def coll-methods #{" (str/join " " (map q js-coll)) "})")
               ""
               (str "(def js-aliases {" (str/join " " (map (fn [[a b]] (str (q a) " " (q b))) js-al)) "})")
               ""
               "(def arglists"
               (str "  {" (str/join "\n   " (keep (fn [n] (let [a (get als n)]
                                                           (when (seq a) (str (q n) " " (q (shown (let [d (get doc n)] (if (seq d) d a))))))))
                                                 names)) "})")
               ""]]
    (file/write-file (at out-path) (str/join "\n" lines))
    (println (str "wrote " out-path ": " (count names) " functions (" (count (filter #(seq (get als %)) names)) " wrapped)"
                  (if (seq later) (str "; left out until the artifact carries them: " (str/join " " later)) "")))))

(let [args (vec *command-line-args*)
      args (if (= (first args) "--root") (do (reset! root (nth args 1)) (vec (drop 2 args))) args)]
  (cond
    (empty? args) (write-vocab)
    (= args ["names"]) (doseq [n (:refresh (vocabulary true))] (println n))
    :else (die "usage: bin/vs run src/repl/gen_vocab.vs [--root <dir>] [names]")))
