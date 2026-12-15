;; core_vars.vs — the analyzer's core-name ROSTER.
;;
;; It is a SIBLING of `intern.vs`, not a part of it: the two tables answer different questions and are unioned, never
;; merged — see "THE ROSTER IS A UNION OPERAND" below.
;;
;; The bake reads `core-var-table` (the one string literal on each of its
;; lines) into the template's core-name roster at header cell 508;
;; `scripts/check-intern-table` checks the roster extracts.
;;
;; ─── THE ROSTER IS A UNION OPERAND, NOT THE RESOLVER ───────────────
;;
;; Both consumer sites spell the same union:
;;
;;   runtime.isCoreVar = (name) => CORE_VARS.has(name) || isCore(name)
;;
;; where `isCore` is intern.vs's core-band predicate. MEASURED over the
;; 380-name table: 159 names are ALSO in the intern core band
;; and 221 are roster-only. For those 159, deleting the row changes
;; NOTHING observable — the intern predicate still answers true. Any
;; reasoning of the form "drop the name and the analyzer will reject it"
;; is therefore wrong for 42% of this table, and must be measured per
;; name, not assumed. (That mis-assumption is what made the derivation
;; gap below look self-guarding when it is not.)
;;
;; ─── DERIVED FROM CORE_IMPLS, THEN HAND-EXTENDED ───────────────────
;;
;; The roster was originally generated from `runtime_host.js`'s
;; CORE_IMPLS keyset and then extended by hand (the section comments in
;; the table below record that history). Nothing compared the two before
;; the measurement below, so a roster row whose impl had been cold-stubbed
;; (`_z5s`) or deleted would still make the analyzer answer
;; "resolvable".
;;
;; MEASURED against runtime_host.js's CORE_IMPLS (397 keys = 155 live +
;; 242 `_z5s`-stubbed):
;;
;;   roster -> LIVE CORE_IMPLS row      114
;;   roster -> STUBBED CORE_IMPLS row   203
;;   roster -> no CORE_IMPLS row         63   (arith wrappers, wasm
;;                                             helpers, macros, interop)
;;                                      ---
;;                                      380
;;
;; STUBBED NAMES STAY. Decided on measurement, not preference: a cold stub
;; throws a SELF-DESCRIBING error naming the missing var, whereas a name
;; absent from every surface fails opaquely at emit/run time. Removing
;; the 203 buys no analysis-time rejection (the union above defeats it
;; for the intern-core subset) and loses the good diagnostic.
;;
;; ─── BACKING: 376 OF 380 RESOLVE ON A BARE RUNTIME ─────────────────
;;
;; MEASURED across the four real resolution surfaces ($ direct, $.$ns,
;; the intern core band, the macro registry): 376 of 380 resolve. The
;; remaining FOUR are the `clojure.test` builtin's (`use-fixtures`,
;; `report-pass!`, `report-fail!`, `*test-results*`), installed by
;; installClojureTest (core_surface.vs) on Node and by browser_loader.vs
;; in the browser — so they resolve only once that builtin has run, which
;; is why the table flags them as "not in CORE_IMPLS".
;;
;; ─── WHY NOT vs1.manifest internedStrings ──────────────────────────
;;
;; A census of the tree named `vs1.manifest`'s `internedStrings` as the
;; likely wasm landing for this roster. MEASURED: it cannot host it.
;; `internedStrings` has 1490 entries, every key a NUMERIC wasm data
;; offset and every value a baked JS source literal; it is BYTE-IDENTICAL
;; to `calleeNames`, and the callee lookup merges the two
;; (`Object.assign({}, manifest.calleeNames, manifest.internedStrings)`).
;; It is an offset -> JS-literal remap for callee resolution, not a name
;; table. The roster's landing is therefore STAGED and GATED, not wired.
;;
;;─── THE TABLE IS A SET, BUT ORDER IS KEPT ─────────────────────────
;;
;;Unlike intern.vs's table this one carries no ids and no repeats
;; (MEASURED at 380 rows: 380 unique), so last-write-wins does not apply
;; and `set` is a safe derivation. Source ORDER is nonetheless kept: it is
;; the order of the JS twin the table was generated from (core_vars.js),
;; so the section provenance stays readable. Two invariants:
;;   1. Every row is a lone double-quoted string on its own line — that
;;      is the shape the gate's scrape matches. Prose lines all begin
;;      with a comment marker and so cannot be scraped as an extra name.
;;   2. Keep the rows in core_vars.js's order: the section comments sit
;;      between the rows they describe.

(ns vs.core-vars {:vs/lang true})

;; ── CV-02: the roster, AS DATA ──────────────────────────────────────
;;
;; Name rows in SOURCE ORDER, each a lone string on its own line (the
;; shape the gate scrapes — see invariant 1 above; the brackets sit on
;; their own lines so that EVERY row matches the same anchored pattern).
;; Generated mechanically from core_vars.js so the name list is identical
;; by construction; the per-section commentary is the JS file's own,
;; carried over verbatim because it records WHY each late addition exists.

(def core-var-table
  [
   "*"
   "*'"
   "+"
   "+'"
   "-"
   "-'"
   "/"
   "<"
   "<="
   "="
   "=="
   ">"
   ">="
   "abs"
   "aclone"
   "add-watch"
   "aget"
   "alength"
   "all-ns"
   "ancestors"
   "any?"
   "apply"
   "array-map"
   "aset"
   "assoc"
   "assoc-in"
   "associative?"
   "atom"
   "available-processors"
   "bigdec"
   "bigint"
   "bit-and"
   "bit-clear"
   "bit-flip"
   "bit-not"
   "bit-or"
   "bit-set"
   "bit-shift-left"
   "bit-shift-right"
   "bit-test"
   "bit-xor"
   "boolean"
   "boolean?"
   "booleans"
   "bound-fn"
   "bound-fn*"
   "bounded-count"
   "butlast"
   "byte"
   "bytes"
   "cat"
   "chunk"
   "chunk-append"
   "chunk-buffer"
   "chunk-cons"
   "chunk-first"
   "chunk-next"
   "chunk-rest"
   "chunked-seq?"
   "char"
   "char-escape-string"
   "char-name-string"
   "char?"
   "chars"
   "coll?"
   "comp"
   "compare"
   "compare-and-set!"
   "complement"
   "completing"
   "concat"
   "conj"
   "cons"
   "constantly"
   "contains?"
   "count"
   "counted?"
   "cycle"
   "dec"
   "dec'"
   "decimal?"
   "declare"
   "dedupe"
   "def"
   "defmethod-add"
   "defmulti-create"
   "delay"
   "delay*"
   "delay?"
   "deliver"
   "deref"
   "derive"
   "descendants"
   "disj"
   "dissoc"
   "distinct"
   "distinct?"
   "doall"
   "dorun"
   "double"
   "double?"
   "drop"
   "drop-last"
   "drop-while"
   "eduction"
   "empty"
   "empty?"
   "even?"
   "every-pred"
   "every?"
   "ex-cause"
   "ex-data"
   "ex-info"
   "ex-message"
   "false?"
   "file-seq"
   "filter"
   "filterv"
   "find"
   "find-keyword"
   "find-ns"
   "first"
   "flatten"
   "float"
   "float?"
   "fn?"
   "fnext"
   "fnil"
   "force"
   "format"
   "frequencies"
   "gensym"
   "get"
   "get-in"
   "get-method"
   "group-by"
   "halt-when"
   ;; sim-fixes-2 F14: a program's (hash x) — program-runtime.wat prog:hash, consistent with `=`
   "hash"
   "hash-map"
   "hash-set"
   "ident?"
   "identical?"
   "identity"
   "ifn?"
   "inc"
   "inc'"
   "instance?"
   "int"
   "int?"
   "integer?"
   "interleave"
   "intern"
   "ints"
   "interpose"
   "into"
   "into-array"
   "isa?"
   "iterate"
   "juxt"
   "keep"
   "keep-indexed"
   "key"
   "keys"
   "keyword"
   "keyword-identical?"
   "keyword?"
   "last"
   "lazy-seq"
   ;; The lazy-seq macro's helper — `(lazy-seq body)` is `(lazy-seq* (fn* [] body))`, and
   ;; core.vs `lazy-seq*` builds the delayed carrier; without this row the analyzer qualifies the bare
   ;; name into the program's ns (MEASURED: `RUN-TRIP form 0 user/lazy-seq*`). 381 rows from here.
   "lazy-seq*"
   "list"
   ;; sim-fixes-3 F24: `list*` — core.vs prog--list*--1..5 and apply's spread; without this row the analyzer
   ;; refused the bare name (MEASURED: `Unable to resolve symbol: list* in this context`, rc 75). 387 rows from here.
   "list*"
   "list?"
   "long"
   "longs"
   "make-array"
   "make-hierarchy"
   "map"
   "map-indexed"
   "map?"
   "mapcat"
   "mapv"
   "max"
   "max-key"
   "memoize"
   "merge"
   "merge-with"
   "meta"
   "methods"
   "min"
   "min-key"
   "mod"
   "name"
   "namespace"
   "neg-int?"
   "neg?"
   "newline"
   "next"
   "nfirst"
   "nil?"
   "nnext"
   "not"
   "not-any?"
   "not-empty"
   "not-every?"
   "not="
   "ns-publics"
   "nth"
   "num"
   "number?"
   "object?"
   "odd?"
   "parents"
   "partial"
   "partition"
   "partition-all"
   "partition-by"
   "peek"
   "pop"
   "pop-thread-bindings"
   "pos-int?"
   "pos?"
   "pr"
   "pr-str"
   "prefer-method"
   "print"
   "print-str"
   "printf"
   "println"
   "println-str"
   "prn"
   "prn-str"
   "promise"
   "push-thread-bindings"
   "qualified-ident?"
   "qualified-keyword?"
   "qualified-symbol?"
   "quot"
   "rand"
   "rand-int"
   "rand-nth"
   "random-sample"
   "random-uuid"
   "range"
   "ratio?"
   "rational?"
   "rationalize"
   "re-find"
   "re-groups"
   "re-matcher"
   "re-matches"
   "re-pattern"
   "re-seq"
   "read-string"
   "realized?"
   "reduce"
   "reduce-kv"
   "reduced"
   "reduced?"
   "reductions"
   "rem"
   "remove"
   "remove-method"
   "remove-watch"
   "repeat"
   "repeatedly"
   "replace"
   "reset!"
   "resolve"
   "rest"
   "reverse"
   "reversible?"
   "rseq"
   "satisfies?"
   "second"
   "select-keys"
   "seq"
   "seq?"
   "seqable?"
   "sequence"
   "sequential?"
   "set"
   "set?"
   "short"
   "shorts"
   "shuffle"
   "simple-ident?"
   "simple-keyword?"
   "simple-symbol?"
   "some"
   "some-fn"
   "some?"
   "sort"
   "sort-by"
   "sorted-map"
   "sorted-map-by"
   "sorted-map?"
   "sorted-set"
   "sorted-set-by"
   "sorted-set?"
   "sorted?"
   "special-symbol?"
   "split-at"
   "sleep"
   "str"
   "string?"
   "subs"
   "subvec"
   "swap!"
   "set-validator!"
   "get-validator"
   "symbol"
   "symbol?"
   "tagged-literal"
   "take"
   "take-last"
   "take-while"
   "thread-dispatch"
   "thread-future"
   "thread-pmap"
   "thread-pmap-chunks"
   "thread-spawn"
   "thread-pmap-sync"
   "thread-warm-pool!"
   "to-array"
   "trampoline"
   "transduce"
   "tree-seq"
   "true?"
   "truth_"
   "type"
   "undefined?"
   "underive"
   "unreduced"
   "unsigned-bit-shift-right"
   "update"
   "update-in"
   "uuid"
   "uuid?"
   "val"
   "vals"
   "var?"
   "vary-meta"
   "vec"
   "vector"
   "vector?"
   "volatile!"
   "vreset!"
   "vswap!"
   "with-meta"
   "with-out-str*"
   "with-precision*"
   "add-tap"
   "tap>"
   "remove-tap"
   "js->clj"
   "clj->js"
   "zero?"
   "zipmap"
   ;; :require-wasm runtime helpers
   "wasm-load-bytes"
   "wasm-load-exports"
   "wasm-get-instance"
   "wasm-call"
   "wasm-exports"
   ;; shared memory bridge
   "wasm-get-instance-with-memory"
   "wasm-alloc-memory"
   "wasm-memory-of"
   "wasm-memory-bytes"
   "wasm-memory-write-bytes"
   "wasm-memory-read-bytes"
   "wasm-memory-encode-utf8"
   "wasm-memory-decode-utf8"
   "wasm-memory-write-u32-array"
   "wasm-memory-read-u32-array"
   "wasm-memory-write-s32-array"
   "wasm-memory-read-s32-array"
   "wasm-memory-write-f64-array"
   "wasm-memory-read-f64-array"
   ;; scalar field r/w (option/result/record/variant).
   "wasm-memory-read-u32"
   "wasm-memory-read-s32"
   "wasm-memory-read-f64"
   "wasm-memory-write-u32"
   "wasm-memory-write-s32"
   "wasm-memory-write-f64"
   ;; Java class references used in instance? checks
   "clojure.lang.BigInt"
   ;; Added by clojure.test builtin (not in CORE_IMPLS)
   "report-pass!"
   "report-fail!"
   "*test-results*"
   "use-fixtures"
   ;; Functions added after RUNTIME_KEYS generation
   "NaN?"
   "infinite?"
   "parse-long"
   "parse-double"
   "parse-boolean"
   "parse-uuid"
   "ffirst"
   "nthnext"
   "nthrest"
   "bit-and-not"
   "transient"
   "persistent!"
   "conj!"
   "assoc!"
   "dissoc!"
   "disj!"
   "pop!"
   "int-array"
   "long-array"
   "double-array"
   "take-nth"
   ;; the exception model (UP1 A3): core.vs's EXCEPTIONS family
   "Throwable->map"
   ;; I/O and interop
   "slurp"
   "spit"
   "System/currentTimeMillis"
   ;; CLJS class references used by instance? in tests
   "cljs.core.UUID"
   ;; UP1 A5: vars as values (core.vs prog--var-get--1, the reference-meta rows)
   "var-get"
   "alter-meta!"
   "reset-meta!"
   ;; UP1 A5: dynamic vars (core.vs DYNAMIC VARS) and a namespace as a value
   "var-set"
   "bound?"
   "thread-bound?"
   "alter-var-root"
   "with-redefs-fn"
   "with-bindings*"
   "get-thread-bindings"
   "ns-name"
   "the-ns"
   ;; UP1 A5: clojure.core's dynamic vars (analyzer.vs core-dyn-kind: each read is the binding in force, else its root)
   "*print-length*"
   "*print-level*"
   "*print-meta*"
   "*print-readably*"
   "*print-dup*"
   "*print-namespace-maps*"
   "*flush-on-newline*"
   "*assert*"
   "*read-eval*"
   "*compile-files*"
   "*compile-path*"
   "*allow-unresolved-vars*"
   "*verbose-defrecords*"
   "*use-context-classloader*"
   "*suppress-read*"
   "*math-context*"
   "*data-readers*"
   "*default-data-reader-fn*"
   "*unchecked-math*"
   "*warn-on-reflection*"
   "*agent*"
   "*file*"
   "*source-path*"
   "*ns*"
   "*repl*"
   ;; UP1 C6: the IO vars (analyzer.vs core-dyn-kind 9-12; core.vs STREAMS), the REPL's result vars (nil outside one)
   "*out*"
   "*err*"
   "*in*"
   "*loaded-libs*"
   "*1"
   "*2"
   "*3"
   "*e"
   ;; UP1 C6: core.vs STREAMS — with-in-str's and time's fns (macros.vs), the reads of *in*, flush
   "with-in-str*"
   "time*"
   "read-line"
   "read"
   "read+string"
   "flush"
   ;; UP1 C6: core.vs THE STM — dosync / sync's fn (macros.vs) and the ref rows; ref? is jolt's predicate the corpus names
   "sync*"
   "ref"
   "ref?"
   "ref-set"
   "alter"
   "commute"
   "ensure"
   "ref-history-count"
   "ref-min-history"
   "ref-max-history"
   ;; UP1 C6: core.vs AGENTS
   "agent"
   "send"
   "send-off"
   "send-via"
   "await"
   "await-for"
   "agent-error"
   "agent-errors"
   "restart-agent"
   "clear-agent-errors"
   "set-error-handler!"
   "error-handler"
   "set-error-mode!"
   "error-mode"
   "shutdown-agents"
   "release-pending-sends"
   ;; UP1 C6: an atom's [old new] swaps; atom? is jolt's predicate the corpus names
   "swap-vals!"
   "reset-vals!"
   "atom?"
   ;; UP1 D1: core.vs NAMESPACES (find-ns all-ns ns-publics intern resolve the-ns ns-name are A5's / earlier rows)
   "create-ns"
   "remove-ns"
   "ns-interns"
   "ns-imports"
   "ns-refers"
   "ns-map"
   "ns-aliases"
   "alias"
   "ns-unalias"
   "ns-unmap"
   "find-var"
   "ns-resolve"
   ;; UP1 C2: the runtime compiler's names (core.vs family LIBS: an artifact compiled with the REPL runs them through
   ;; its engine, a static one raises UnsupportedOperationException naming the switch)
   "eval"
   "load-string"
   "load-file"
   "macroexpand"
   "macroexpand-1"
   ;; UP1 D5 (the literals + printer work): the instant — core.vs THE INSTANT (#inst reads to a java.util.Date)
   "inst?"
   "inst-ms"
   "inst-ms*"
   ;; UP1 FINISH unit 1: clojure.core names absent from the roster (core.vs "UP1 FINISH, unit 1"; *clojure-version* is
   ;; analyzer.vs core-dyn-kind 13; while memfn pvalues defstruct are macros.vs's built-in macros); regex? and
   ;; transient? are jolt's predicates the corpus names, as atom? and ref? above
   "*clojure-version*"
   "clojure-version"
   "munge"
   "namespace-munge"
   "test"
   "future?"
   "vfuture"
   "vfuture-resolve"
   "vfuture?"
   "yield"
   ;; L15 C24 (gap G6): the core's task loop (core.vs THE TASK LOOP) — VS's own names, the spellings the CLJS dialect
   ;; had for it (vs/src/vs/cljs.vs) and the L04 C16-C18 tests use
   "set-timer!"
   "clear-timer!"
   "queue-microtask!"
   "run-loop!"
   "waitable-set"
   "waitable-set?"
   "poll-any"
   "poll-all"
   "wait-any"
   "wait-all"
   "stream"
   "stream?"
   "closed?"
   "close!"
   "offer!"
   "poll!"
   ">!!"
   "<!!"
   "register-thread-provider!"
   "thread-provider"
   "worker-handle?"
   "async-iterable"
   "async-iterable?"
   "async-to-array"
   "future-done?"
   "future-cancel"
   "future-cancelled?"
   "future-call"
   "pcalls"
   "map-entry?"
   "update-keys"
   "update-vals"
   "volatile?"
   "regex?"
   "transient?"
   "split-with"
   "replicate"
   "run!"
   "comparator"
   "partitionv"
   "partitionv-all"
   "splitv-at"
   "->Eduction"
   "ensure-reduced"
   "init-proxy"
   "update-proxy"
   "uri?"
   "iterator-seq"
   "seque"
   "destructure"
   "seq-to-map-for-destructuring"
   "requiring-resolve"
   "create-struct"
   "struct-map"
   "struct"
   "accessor"
   ;; UP1 FINISH unit 3: the multimethod rows core.vs serves (prefer-method / get-method / methods are rows above)
   "prefers"
   "remove-all-methods"
   ;; UP1 FINISH unit 4: the reader-object rows core.vs serves
   "reader-conditional"
   "reader-conditional?"
   "tagged-literal?"
   ;; UP1 FINISH unit 5: records and protocols
   "record?"
   "extend"
   "extends?"
   "extenders"
   ;; UP1 FINISH unit 7: typed arrays (amap / areduce are macros: macros.vs)
   "byte-array"
   "short-array"
   "float-array"
   "char-array"
   "boolean-array"
   "object-array"
   "bytes?"
   ;; B1 (docs/binary-native.md §5): the binary value
   "binary"
   "binary?"
   "binary-ubyte"
   "slurp-bytes"
   "aset-byte"
   "aset-short"
   "aset-int"
   "aset-long"
   "aset-float"
   "aset-double"
   "aset-char"
   "aset-boolean"
   "vector-of"
   ;; UP1 FINISH unit 15: the hash API (program-runtime $coll_hash, $mm3_coll, $hash_combine)
   "hash-ordered-coll"
   "hash-unordered-coll"
   "mix-collection-hash"
   "hash-combine"
   ;; UP1 FINISH: indexed? (a body since UP1 B3, never in the roster)
   "indexed?"
   ;; UP1 FINISH unit 8: subseq / rsubseq over a sorted collection's order
   "subseq"
   "rsubseq"
   ;; UP1 FINISH: xml-seq (tree-seq over :content)
   "xml-seq"
   ;; CC-REN (2026-10-11): renamed builtins whose bare spellings must resolve.
   ;; Each has exactly one vs.* member with this tail, so the link's alias row
   ;; binds the bare name to it (boot.vs st_resolve step 3). The first round's
   ;; bare `map-file!` and `delete-prop!` rows are removed (L09 C17): neither is
   ;; a VSv1 or Clojure name (VSv1's were file-mmap and js-delete), their only
   ;; members are vs.mmap's and vs.cljs's, outside the corpus, and a program
   ;; names them qualified (the vs.mmap and vs.cljs aliases: map-file!, delete-prop!).
   "get-slab-census"
   "start-alloc-tracking"
   "stop-alloc-tracking"
   ;; CC-MEM (2026-10-11): the narrow wasm-memory scalar ops. The wide
   ;; u32/s32/f64 ops were already rostered (their defns are new).
   "wasm-memory-read-u8"
   "wasm-memory-write-u8"
   "wasm-memory-read-s8"
   "wasm-memory-write-s8"
   "wasm-memory-read-u16"
   "wasm-memory-write-u16"
   "wasm-memory-read-s16"
   "wasm-memory-write-s16"
   "wasm-memory-read-u64"
   "wasm-memory-write-u64"
   "wasm-memory-read-s64"
   "wasm-memory-write-s64"
   ;; CC-REN-08/09 (L09 C8): the binary32 pair, VSv1's _wasmMemoryReadF32 /
   ;; _wasmMemoryWriteF32 (1b37d45e:src/vs/runtime.js:2556, :2583)
   "wasm-memory-read-f32"
   "wasm-memory-write-f32"
   "file-bytes"
   ;; CC-MISC (2026-10-11): the misc builtins.
   "assert*"
   "array"
   "par-xf-apply"
   "set-defer-seal!"
   ;; W8/D22 (Landing E): the fold engine's two root names. `fold` and `split` are defined in
   ;; core.vs (prog--fold--2/3/4 and split) but were never rostered, so no program could resolve
   ;; them — the F6 door had no callable root and fold_par_test never compiled (venue 1BRC-FOLD-1,
   ;; rc=75 "Unable to resolve symbol: split"). Roster-only names: neither is in intern.vs's band.
   "fold"
   "split"
   ;; W12 (2026-11-13, roster row landed via W12FIX2): the content cache's arming
   ;; root. `fold-cache-arm!` is defined in core.vs (with prog-h-fold-cache and
   ;; the consult inside prog-h-fold-slices) but was never rostered, so no
   ;; compiled program could resolve it and the production core image dropped
   ;; the whole surface (pair-6 core names: fold-cache-arm! 0 hits, measured
   ;; W12FIX 2026-11-14). Roster-only name: not in intern.vs's band.
   "fold-cache-arm!"
   ;; CC-STREAM / CC-WAIT (2026-10-11): the stream and waitable-set names are rostered once, in the UP1 FINISH
   ;; block above (L13 C9, C11: one row, one definition, per name)
   ;; CC-POOL (2026-10-11): pool management.
   "thread-configure-pool"
   "thread-pcalls"
   "thread-shutdown"
   ])

;; ── the derived set + the operator vocabulary ───────────────────────
;;
;; `set` is safe here (no repeats — see the header); it matches the
;; deleted JS twin's `new Set(RUNTIME_KEYS)`.

(def core-vars
  (set core-var-table))

;; The roster half of `isCoreVar`. The CALLER unions this with
;; `vs-is-core` from vs.intern — this predicate deliberately does NOT
;; union it itself, so the two tables stay separately auditable and the
;; gate can attribute a resolution to exactly one of them.
(defn vs-is-core-var [nm]
  (contains? core-vars nm))

;; Row count, exposed so the bake and the gate can assert the same
;; number from either side of the port.
(defn vs-core-var-count []
  (count core-var-table))
