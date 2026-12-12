;; ir.vs — the IR emitter: analyzer output → IR nodes (ns vs.ir).
;;
;; LAYER: this is `src/vs/ir.vs` (the compiler's IR builder), NOT
;; `src/vs/kernel/wasm/ir.vs` (the kernel module compiled to ir.wasm).
;;
;; WHAT IT DOES. `vs-emit-ir-inner` takes one analyzed node and returns
;; its IR node. The input may be the analyzer's `{op …}` record, an ANODE
;; view over a slab block, or a raw ANODE offset (wrapped in a view on
;; entry); every field read below is an interop read that all three reps
;; answer. The fn dispatches on the `op` string to one named emitter per
;; op (all 27 analyzer ops), and an unknown op throws
;; `emitIR: unknown op "<op>"`. Emitters build their node through the
;; `__vs-ir*Create` node constructors; ref children recurse through
;; `vs-emit-ir-inner` itself, children lists through `vs-emit-children`,
;; bindings / catch vectors through `vs-emit-bindings` / `vs-emit-catches`.
;; Every result passes through `vs-ir-node`, which records its source
;; position.
;;
;; Beyond the emitters the file holds the IR support surface:
;;   * construction + inspection (vs-eve-vec, vs-ir-get, vs-ir-nth,
;;     vs-ir-type-name, vs-ir-fn-zone, vs-ir-loop-budget)
;;   * float bit-casts and the slab-backed string intern table
;;   * the intern-field registry and the source-position side table
;;   * the content-addressed IR hash (vs-ir-sha) over a native byte-string
;;     buffer and a native sha256
;;   * the in-module children-list / binding / catch / multi-arity builders
;;     (ir-refs-vec, emit-bindings-raw, emit-catches-raw, ir-fn-multi)
;;   * the quoted-form encoder (vs-encode-quoted-form, quote-coll-wrap).
;;
;; Host primitives (`__vs-*`) supply the irreducible pieces — node
;; construction, type inspection of host values, typed-array casts, the
;; intern Maps — and the control flow around them is .vs.
;;
;; ─── RAW-ctor discipline ───────────────────────────────────────
;;
;; IR-node children MUST be built with the RAW eve constructors —
;; `vs-eve-vec` / `vs-eve-map` over the `__vs-eveVectorRawArr` /
;; `__vs-eveHashMapRawArr` host bridges — NEVER the public `(vector …)` /
;; `(hash-map …)`. Where the public ctors produce kernel-native (knc)
;; blocks, a knc Ref stored as an IR child makes the eve child-reader
;; (`sio.readChildAddr`, used by irGet / hashNode / the JIT) misread it
;; ("ExtCID inner-offset exceeds 48-bit cap").
;;
;; ─── Two legs ──────────────────────────────────────────────────
;;
;; On the Node leg the `__vs-*` names resolve to host bridges. On the
;; wasm leg this file's defns are module members and a `__vs-*` name is
;; served by a program-runtime.wat arm where one exists; a name with no
;; arm is a loud trap, never a guess. Several defns below (the slab-vec
;; builders, the hash buffer, sha256) exist so the wasm leg can run them
;; without any host bridge.

(ns vs.ir {:vs/lang true})

;; ── smoke-ir ─────────────────────────────────────────────────────
;;
;; smoke-ir — a trivial fn (returns 42) that proves a call into this
;; namespace reaches a real .vs defn. If it ever gets harder to call,
;; the call path is broken — fix that, don't add complexity here
;; (analyzer_scope.vs carries the same probe).

;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare
  vs-record-ir-pos ir-refs-vec vs-emit-ir-inner js-number? emit-bindings-raw emit-catches-raw ir-fn-multi
  vs-encode-quoted-form quote-coll-wrap intern-js-var intern-prop intern-method ir-hashbuf-f64
  ir-hashbuf-u8 ir-hashbuf-new ir-sha-hex)

;; Chain-extension declarations (per-form phase 2, gen2 evidence 2026-10-18): names the
;; migration census could not see — it only tracked names with a definition later in the
;; file. reader-accum-new / reader-accum-push are defined by the template ground
;; (program_runtime.vs, prog:vs.ir/*). The rest are defined NOWHERE: the landed builder
;; binds their call sites to name-throwing stubs (TRIP!vs.ir/* in its names file) — dead
;; port-era helpers whose arms never run. Declaring them states exactly that: the vars
;; exist, no definition is coming, and a call still throws by name, as before.
(declare reader-accum-new reader-accum-push
  ir-fn-meta quote-coll-tag host-type-of type-def-get loop-budget string-local-get string-slab-get)

(defn smoke-ir [] 42)

;; ── leaf emitters (single int field, no recursion) ───────────────
;;
;; Each handles one analyzer `:op`:
;;   var      → (IRSymRef.create analyzed.id)
;;   local    → (IRLocal.create  analyzed.slot)
;;   var-ref  → (IRVarRef.create analyzed.id)
;;
;; Each reads its field off the analyzed node via interop
;; (`(.-id analyzed)`) and builds the node through the host node
;; constructor (`ir-symbol-ref-create` etc.).

(defn vs-emit-sym-ref [analyzed]
  (ir-symbol-ref-create (.-id analyzed)))

(defn vs-emit-local [analyzed]
  (ir-local-create (.-slot analyzed)))

(defn vs-emit-var-ref [analyzed]
  (ir-var-ref-create (.-id analyzed)))

;; ── dispatch: vs-emit-ir-inner ───────────────────────────────────
;;
;; vs-emit-ir-inner is the op switch (defined below the per-op
;; emitters). Each op builds its node and recurses through
;; vs-emit-ir-inner ITSELF for ref-only subtrees. The cond covers all
;; 27 analyzer ops; the :else arm throws for an unknown op. vs-ir-node
;; records the source position and returns the node.
;;
;; vs-op-matches tests an analyzed node's op string
;; ((= (.-op analyzed) "…")), the same comparison the dispatch makes.
;;
;; ── ANODE-awareness ──
;; The analyzer's `{op:…}` intermediate can be a flat ANODE slab block (an
;; offset) instead of a JS object. This file consumes BOTH reps WITHOUT a
;; per-emitter fork: an ANODE offset is wrapped in a native-backed VIEW
;; (`__vs-anodeViewOf`) before the op read, so `analyzed` arrives as that
;; view — an object whose `.op` getter is knc.anodeOp and whose field getters are
;; knc.anodeFieldX (a 'child' → a child view, 'children' → an array of child
;; views, 'bindings' → binding records {slot,name,init:<view>}). So every
;; (.-op analyzed) / (.-field analyzed) interop read below is satisfied
;; NATIVELY off the slab, and the recursion stays on views (a child getter
;; yields a child view, never a raw offset). The host bridges
;; (__vs-irFnParams/ir-fn-meta/__vs-metaEntries, etc.) read through the same
;; view contract. For a plain `{op}` object the wrap is skipped and the
;; emitted IR is identical.

(defn vs-op-matches [analyzed s]
  (= (.-op analyzed) s))

(defn vs-ir-node [analyzed node]
  (vs-record-ir-pos analyzed node)
  node)

;; ── array-child emission ─────────────────────────────────────────────
;;
;; map-form — the native form map (D6-69 item 2, the u.mn decision): map-array's leg body is
;; COMPUTATION — a positional walk over the rep (form-count / form-nth, which read a slab form
;; or a JS array alike) applying one sibling call per element into an accumulator — so the
;; callers go native here and the u.mn leg is deleted (bake.vs slab-io-map-legs). The shape is
;; the one emit-bindings-raw / emit-catches-raw already build with; the result is the
;; accumulator, exactly what map-array's consumers read (form-count / form-nth) and finalize
;; (ir-refs-vec = vs.reader/form-list-of).
(defn map-form [arr f]
  (loop [i 0 acc (reader-accum-new)]
    (if (< i (form-count arr))
      (recur (+ i 1) (reader-accum-push acc (f (form-nth arr i))))
      acc)))

;; vs-emit-children maps vs-emit-ir-inner over an analyzed children list —
;; the recursion happens HERE, in .vs, called directly — then hands the
;; list of emitted node Refs to ir-refs-vec (the children-list
;; constructor). The array-child ops (do/recur/vector/set/call/map/new/
;; interop/js*) all build their children through it.
(defn vs-emit-children [arr]
  (ir-refs-vec (map-form arr (fn [a] (vs-emit-ir-inner a)))))

;; vs-emit-bindings / vs-emit-catches — the let/letfn binding-vec and the
;; try catch-vec. The RECURSION (emit each init / catch body via
;; vs-emit-ir-inner) happens here in .vs; the RAW layout (interleaving
;; slots, wrapping IRCatch) is emit-bindings-raw / emit-catches-raw.
;;
;; Elements can arrive as raw anode offsets (numbers): a plain parent node
;; built inline can carry producer-armed anode offsets as its struct-array
;; children. Each element is wrapped (anode-view-or-self) before
;; any field read (.init/.slot here, .body/.bindSlot in catches).
;;
;; THE LIST READ IS `map-form`, NOT INTEROP `.map`, at every
;; children-list consumer in this file (the quoted-form encoder below says
;; why for the `_type` tag; this is the rep half). The analyzer's
;; children-list producer may hand over a slab FORM_VEC rather than a JS
;; array, and `(.map …)` — Array.prototype.map — breaks on the block
;; (measured: `l0.map is not a function` in vs-emit-catches /
;; vs-emit-children, on try and js*). `map-form` (above) is the polymorphic
;; form map as a native loop: form-count / form-nth read either rep, so
;; the consumer reads whatever the producer hands it — no leg, no host
;; call. (It replaces `map-array`, which lowered to the u.mn map arm;
;; that arm's body was this same walk, i.e. computation — D6-69 item 2.)
;; The per-element bodies stay the sibling members below, and the lambdas
;; stay one call each: an `if` or an interop field read inside a lambda
;; belongs in the sibling, not the walk.
;;
(defn anode-view-or-self [x] (if (js-number? x) (__vs-anodeViewOf x) x))
(defn emit-binding-init [b] (vs-emit-ir-inner (.-init b)))
(defn emit-catch-body [c] (vs-emit-ir-inner (.-body c)))

(defn vs-emit-bindings [bindings]
  (let [bindings (map-form bindings (fn [b] (anode-view-or-self b)))]
    (emit-bindings-raw bindings
      (map-form bindings (fn [b] (emit-binding-init b))))))

(defn vs-emit-catches [catches]
  (if catches
    (let [catches (map-form catches (fn [c] (anode-view-or-self c)))]
      (emit-catches-raw catches
        (map-form catches (fn [c] (emit-catch-body c)))))
    nil))

;; vs-emit-literal — the value-KIND dispatch in .vs. __vs-litKind is the
;; irreducible host type-inspection primitive; each arm builds its node
;; via a per-kind construction primitive. A leaf — no
;; vs-emit-ir-inner recursion.
(defn vs-emit-literal [v]
  (let [kind (__vs-litKind v)]
    (cond
      (= kind "null")   (__vs-irLitNull)
      (= kind "true")   (__vs-irLitTrue)
      (= kind "false")  (__vs-irLitFalse)
      (= kind "bigint") (__vs-irLitBigint v)
      (= kind "float")  (__vs-irLitFloat v)
      (= kind "int")    (__vs-irLitInt v)
      ;; an integer beyond the i32 slot is built by the runtime-built
      ;; literal arm (the one ctor the js-emit does not inline) → LIT_NUMSTR.
      (= kind "wide-int") (__vs-irLitEmpty v)
      (= kind "string") (__vs-irLitString v)
      (= kind "kw")     (__vs-irLitKw v)
      ;; a CHAR (UP1 A1: program-runtime.wat $litkind answers "char" for its 'chlf' block) → LIT_CHAR, kind 10
      (= kind "char")   (vs.core/rt-irlitchar v)
      (= kind "regex")  (__vs-irLitRegex v)
      (= kind "empty")  (__vs-irLitEmpty v)
      :else             (__vs-irLitOther v))))

;; vs-emit-fn / vs-emit-single-fn — fn dispatch + the body recursion in
;; .vs. Params + the fn meta-map are pure construction
;; primitives (no IR recursion). Multi-arity maps the arities in .vs; each
;; arity inherits the outer fn's selfSlot.
(defn vs-emit-single-fn [analyzed outer-self-slot]
  (__vs-irFnCreate (__vs-irFnParams analyzed)
                   (vs-emit-ir-inner (.-body analyzed))
                   (ir-fn-meta analyzed outer-self-slot)))

(defn vs-emit-fn [analyzed]
  (if (.-multi analyzed)
    (let [ss (.-selfSlot analyzed)]
      (ir-fn-multi
        (map-form (.-arities analyzed) (fn [a] (vs-emit-single-fn a ss)))
        ss))
    (vs-emit-single-fn analyzed nil)))

;; ── def-meta / quote ──────────────────────────────────────────────────
;;
;; The `def` op's meta map and the `quote` op's encoded datum are built
;; here in .vs (vs-emit-meta-map, vs-encode-quoted-form); the host
;; supplies only type inspection and node/marker construction, so every
;; op's IR-building logic lives in this file.

;; vs-emit-meta-val — the value-KIND dispatch for one meta value.
;; true/false/int build their literal node directly; everything else is
;; the String(v) intern node.
(defn vs-emit-meta-val [v]
  (cond
    (= v true)     (__vs-irLitTrue)
    (= v false)    (__vs-irLitFalse)
    (__vs-isInt v) (__vs-irLitInt v)
    ;; a collection — reitit's ^{:see-also ["reitit.core/match->path"]}, an :arglists — is its quoted datum (CLJSJ;
    ;; MEASURED before, main's builder too: `(defn ^{:see-also ["a/b"]} f [] 1)` trapped the compiler in the String(v)
    ;; node, program/irlitother, rc 134)
    ;; a set too — stock core.clj's `:inline-arities #{2 3}` on every :inline defn, and type-system unit 4's declared
    ;; ceiling `^{:vs/caps #{"wasi:cli/stdout"}}` (docs/type-system/U4-capabilities.md §2.4). MEASURED before
    ;; (vs-cohost, 2026-11-07; again 2026-12-11, test/xfail/type-system/u4/u4_redef_test.vs): `(defn ^{:x #{2}} w [] 1)` trapped the
    ;; compiler the same way, rc 134, because this arm named form-list? / form-vector? / form-map? and the intern table
    ;; (intern.vs) has no form-set?. It has quote-array? (0x007a: LIST|VEC|MAP|SET), which vs-encode-quoted-form below
    ;; already dispatches on, and the kernel's quote tag (qcolltag, coll_tag_byte) writes a set's 's'.
    (quote-array? v)
                   (__vs-irQuoteFromEncoded (vs-encode-quoted-form (__vs-toJsForm v)))
    :else          (__vs-metaStrNode v)))

;; vs-emit-meta-map — host primitive yields the line/col-filtered {k,v}
;; entries; the .vs body builds the kw-key vec + the value vec (recursing
;; per value through vs-emit-meta-val) and wraps them in an IRMap. Empty
;; meta → nil.
(defn meta-key-of [e] (__vs-metaKey (.-k e)))
(defn meta-val-of [e] (vs-emit-meta-val (.-v e)))
(defn vs-emit-meta-map [meta]
  (let [entries (__vs-metaEntries meta)]
    (if (= (.-length entries) 0)
      nil
      (ir-map-create
        (ir-refs-vec (map-form entries (fn [e] (meta-key-of e))))
        (ir-refs-vec (map-form entries (fn [e] (meta-val-of e))))))))

;; vs-encode-quoted-form — encodes a quoted datum into a JSON-safe form.
;; The cond dispatch + the recursion over collection items run in .vs; host
;; primitives do the type-inspection (qIsNumber / qIsBigint / qIsArray /
;; …) and the JSON-safe marker construction (qNumMarker / qBigintMarker /
;; qFloatMarker / qCollWrap). The fn recurses through ITSELF for each
;; collection item.
;;
;; THE MAP IS `map-array`, NOT INTEROP `.map` — measured, not stylistic.
;; The walk must be POSITIONAL and blind to the form's `_type` tag
;; (Array.prototype.map is). Interop `.map` is not — over a form tagged
;; `_type='map'` it dispatches to the collection map, which iterates the flat
;; k/v array AS a hash-map, finds no entries, and returns an EMPTY slab accum
;; HANDLE (Ref). Two failures fall out of that one substitution, and quoted
;; VECTORS/LISTS show neither (they stay JS arrays, so they take the
;; Array.prototype leg anyway):
;;   1. OOM — the quote arm JSON.stringify's the wrapper, so the Ref
;;      is walked Ref -> BlockAddr -> page descriptor (1 MB page, pageCID
;;      bytes, …) into a multi-GB string. `(def x '{:a 1})` alone aborts node
;;      rc=134 (measured: the AOT compile of transpile.vs died at form 45,
;;      `bin-arith-ops`, after ~5 GB).
;;   2. SILENT DATA LOSS — materializing that Ref yields `{"t":"m","i":[]}`,
;;      i.e. every quoted map compiles to an EMPTY map. The OOM was the only
;;      thing making this loud.
;; `map-array` is the polymorphic form map — Array.prototype leg for a
;; JS-array form, positional formCount/formNth walk for a slab form — the
;; same vocabulary analyzer.vs uses for `__vs-arrEvery`.
;;
;; The encoded JS-safe form is stringified+interned+wrapped by the quote
;; arm's __vs-irQuoteFromEncoded.
;;
(defn vs-encode-quoted-form [form]
  (cond
    (quote-nilish? form)        nil
    (js-number? form)      (if (quote-finite? form) form (__vs-qNumMarker form))
    (__vs-qIsBigint form)      (__vs-qBigintMarker form)
    (__vs-qIsTaggedFloat form) (__vs-qFloatMarker form)
    (quote-not-object? form)     form
    (quote-keyword-or-symbol? form)     form
    (quote-array? form)       (quote-coll-wrap (quote-coll-tag form)
                                 (map-form form (fn [x] (vs-encode-quoted-form x))))
    :else                      form))

;; ── per-op emitters (one defn per analyzer op) ───────────────────────
;;
;; Each builds the IR node for one op. The
;; dispatch (vs-emit-ir-inner) wraps every result in vs-ir-node (the
;; source-pos recorder). Ref-child recursion
;; goes through vs-emit-ir-inner; array children through vs-emit-children;
;; flat bindings / catch vectors through vs-emit-bindings / vs-emit-catches.
;; Construction + intern ride the kernel/host primitives. Forward refs to
;; vs-emit-ir-inner resolve within the namespace (same as vs-emit-children).

;; ref-only ops
(defn vs-emit-if [analyzed]
  (ir-if-create (vs-emit-ir-inner (.-test analyzed))
                   (vs-emit-ir-inner (.-then analyzed))
                   (vs-emit-ir-inner (.-else analyzed))))

(defn vs-emit-throw [analyzed]
  (ir-throw-create (vs-emit-ir-inner (.-expr analyzed))))

(defn vs-emit-set-bang [analyzed]
  (ir-set-bang-create (vs-emit-ir-inner (.-target analyzed))
                        (vs-emit-ir-inner (.-val analyzed))))

(defn vs-emit-js-await [analyzed]
  (ir-js-await-create (vs-emit-ir-inner (.-expr analyzed))))

;; array-child ops
(defn vs-emit-do [analyzed]
  (ir-do-create (vs-emit-children (.-forms analyzed))))

(defn vs-emit-recur [analyzed]
  (ir-recur-create (vs-emit-children (.-args analyzed))))

(defn vs-emit-vector [analyzed]
  (ir-vector-create (vs-emit-children (.-items analyzed))))

(defn vs-emit-set [analyzed]
  (ir-set-create (vs-emit-children (.-items analyzed))))

(defn vs-emit-call [analyzed]
  (ir-call-create (vs-emit-ir-inner (.-fn analyzed))
                     (vs-emit-children (.-args analyzed))))

(defn vs-emit-map [analyzed]
  (ir-map-create (vs-emit-children (.-keys analyzed))
                    (vs-emit-children (.-vals analyzed))))

;; intern-dependent ops
(defn vs-emit-ns [analyzed]
  (ir-ns-create (__vs-intern (.-name analyzed))))

(defn vs-emit-js-var [analyzed]
  (ir-symbol-ref-create (intern-js-var (.-name analyzed))))

(defn vs-emit-new [analyzed]
  (ir-new-create (__vs-intern (.-class analyzed))
                    (vs-emit-children (.-args analyzed))))

(defn vs-emit-interop-prop [analyzed]
  (ir-interop-create 1
                        (vs-emit-ir-inner (.-target analyzed))
                        (intern-prop (.-prop analyzed))
                        nil))

(defn vs-emit-interop [analyzed]
  (ir-interop-create 0
                        (vs-emit-ir-inner (.-target analyzed))
                        (intern-method (.-method analyzed))
                        (vs-emit-children (.-args analyzed))))

(defn vs-emit-js-star [analyzed]
  (ir-js-star-create (__vs-irJsStarTemplate (.-template analyzed))
                       (vs-emit-children (.-args analyzed))))

;; structural ops
(defn vs-emit-def [analyzed]
  (ir-def-create (.-nameId analyzed)
                    (vs-emit-ir-inner (.-init analyzed))
                    (if (.-meta analyzed)
                      (vs-emit-meta-map (.-meta analyzed))
                      nil)))

(defn vs-emit-let [analyzed]
  (ir-let-create (vs-emit-bindings (.-bindings analyzed))
                    (vs-emit-ir-inner (.-body analyzed))))

(defn vs-emit-letfn [analyzed]
  (ir-letfn-create (vs-emit-bindings (.-bindings analyzed))
                      (vs-emit-ir-inner (.-body analyzed))))

(defn vs-emit-try [analyzed]
  (ir-try-create (vs-emit-ir-inner (.-body analyzed))
                    (vs-emit-catches (.-catches analyzed))
                    (if (.-finally analyzed)
                      (vs-emit-ir-inner (.-finally analyzed))
                      nil)))

;; loop: let-shaped bindings + body, plus an optional ^{:budget N}.
(defn vs-emit-loop [analyzed]
  (ir-loop-create (vs-emit-bindings (.-bindings analyzed))
                     (vs-emit-ir-inner (.-body analyzed))
                     (.-budget analyzed)))

;; quote: encoded by vs-encode-quoted-form, then stringify+intern+wrap.
;; The quoted datum is decoded at ENTRY (__vs-toJsForm — the slab-form
;; decode; identity for non-slab forms, so a JS-array datum is
;; unchanged). A raw slab FORM
;; offset is a bare integer: without this decode it falls into the
;; encoder's qIsNumber/qNotObject scalar arms and the quoted data encodes
;; as the OFFSET. The encode entry is the one
;; sound decode point — past it, a legit quoted int and a form offset are
;; indistinguishable, so the decode happens once, here, before any
;; type test.
(defn vs-emit-quote [analyzed]
  (__vs-irQuoteFromEncoded (vs-encode-quoted-form (__vs-toJsForm (.-form analyzed)))))

;; ── dispatch: route each :op to its named .vs emitter ────────────────
(defn vs-emit-ir-inner [analyzed]
  ;; a raw anode OFFSET (a plain special-form node — try/catch —
  ;; carries anode children as numbers) gets the lazy view before the op
  ;; read; the wasm emit reads offsets natively and never takes this arm.
  (let [analyzed (if (js-number? analyzed) (__vs-anodeViewOf analyzed) analyzed)
        op (.-op analyzed)]
    (cond
      (= op "var")          (vs-ir-node analyzed (vs-emit-sym-ref analyzed))
      (= op "local")        (vs-ir-node analyzed (vs-emit-local analyzed))
      (= op "var-ref")      (vs-ir-node analyzed (vs-emit-var-ref analyzed))
      (= op "if")           (vs-ir-node analyzed (vs-emit-if analyzed))
      (= op "throw")        (vs-ir-node analyzed (vs-emit-throw analyzed))
      (= op "set!")         (vs-ir-node analyzed (vs-emit-set-bang analyzed))
      (= op "js-await")     (vs-ir-node analyzed (vs-emit-js-await analyzed))
      (= op "do")           (vs-ir-node analyzed (vs-emit-do analyzed))
      (= op "recur")        (vs-ir-node analyzed (vs-emit-recur analyzed))
      (= op "vector")       (vs-ir-node analyzed (vs-emit-vector analyzed))
      (= op "set")          (vs-ir-node analyzed (vs-emit-set analyzed))
      (= op "call")         (vs-ir-node analyzed (vs-emit-call analyzed))
      (= op "map")          (vs-ir-node analyzed (vs-emit-map analyzed))
      (= op "ns")           (vs-ir-node analyzed (vs-emit-ns analyzed))
      (= op "js-var")       (vs-ir-node analyzed (vs-emit-js-var analyzed))
      (= op "new")          (vs-ir-node analyzed (vs-emit-new analyzed))
      (= op "interop-prop") (vs-ir-node analyzed (vs-emit-interop-prop analyzed))
      (= op "interop")      (vs-ir-node analyzed (vs-emit-interop analyzed))
      (= op "js*")          (vs-ir-node analyzed (vs-emit-js-star analyzed))
      (= op "def")          (vs-ir-node analyzed (vs-emit-def analyzed))
      (= op "let")          (vs-ir-node analyzed (vs-emit-let analyzed))
      (= op "letfn")        (vs-ir-node analyzed (vs-emit-letfn analyzed))
      (= op "try")          (vs-ir-node analyzed (vs-emit-try analyzed))
      (= op "loop")         (vs-ir-node analyzed (vs-emit-loop analyzed))
      (= op "quote")        (vs-ir-node analyzed (vs-emit-quote analyzed))
      (= op "literal")      (vs-ir-node analyzed (vs-emit-literal (.-value analyzed)))
      (= op "fn")           (vs-ir-node analyzed (vs-emit-fn analyzed))
      ;; the cond above covers ALL 27 analyzer ops, so the ONLY input
      ;; that reaches :else is an UNKNOWN op. It throws
      ;;   emitIR: unknown op "<op>"
      ;; (ex-info's message is the Error message, so e.message reads
      ;; exactly that). There is no fallback dispatcher: dispatch,
      ;; recursion and the error path all live in this fn.
      :else (throw (ex-info (str "emitIR: unknown op \"" op "\"") nil)))))

;; ═══════════════════════════════════════════════════════════════════
;; SUPPORT SURFACE — the non-emitter IR fns.
;;
;; Construction (eve-vec), inspection (ir-get / ir-nth / type-name /
;; fn-zone / loop-budget), float bit-casts, the slab-backed intern table,
;; the source-position side table, type-registry init/check, and the
;; content-addressed hash. The control flow lives in .vs; the irreducible
;; host bits (RAW eve spread, V.typeOf/isRef/Ref, typed-array casts,
;; td.get, the intern Maps + runtime atom) ride host
;; primitives — the same thin-wrapper discipline core.vs uses for its own
;; irreducible surface (vs-type-of -> host-type-of).
;;
;; ═══════════════════════════════════════════════════════════════════
;;

;; ── construction (RAW eve ctors — the load-bearing knc hazard) ──
(defn vs-eve-vec [items] (__vs-eveVectorRawArr items))
(defn vs-eve-map [kvs]   (__vs-eveHashMapRawArr kvs))
(defn vs-ir-vec [refs]   (vs-eve-vec refs))

;; ── inspection ──
(defn vs-ir-count [vec] (count vec))

;; irNth: nth, then null/undefined -> nil, Ref pass-through, positive
;; numeric offset -> wrap in a Ref, else nil.
(defn vs-ir-nth [vec i]
  (let [val (nth vec i)]
    (cond
      (nil? val)        nil
      (ref-instance? val)  val
      (__vs-posInt val) (__vs-mkRef val)
      :else             nil)))

(defn vs-ir-types [] (__vs-irTypesRegistry))

;; findTypeDef: match in the IR registry first, else V.lookupType.
(defn vs-find-type-def [type-id]
  (let [td (__vs-irTdFind type-id)]
    (if td td (__vs-lookupType type-id))))

;; irGet: isRef guard -> typeOf -> registry match -> td.get(node, field).
(defn vs-ir-get [node field]
  (if (ref-instance? node)
    (let [td (__vs-irTdFind (host-type-of node))]
      (if td (type-def-get td node field) nil))
    nil))

;; irTypeName: isRef guard -> typeOf -> registry name.
(defn vs-ir-type-name [node]
  (if (ref-instance? node)
    (__vs-irTypeNameByType (host-type-of node))
    nil))

;; irFnZone: only IRFn nodes carry a zone; read it off the meta map.
(defn vs-ir-fn-zone [node]
  (if (ref-instance? node)
    (if (= (host-type-of node) (__vs-irFnTypeId))
      (let [meta (__vs-irFnGetMeta node)]
        (if (ref-instance? meta)
          (let [zone (get meta "zone")]
            (if (js-string? zone) zone nil))
          nil))
      nil)
    nil))

;; irLoopBudget: the ^{:budget N} side value carried on the IRLoop node.
(defn vs-ir-loop-budget [node]
  (if node (loop-budget node) nil))

;; ── float bit-casts (irreducible — thin wrappers, core.vs pattern) ──
(defn vs-float64-to-int32-pair [f]  (__vs-f64ToI32Pair f))
(defn vs-int32-pair-to-float64 [lo hi] (__vs-i32PairToF64 lo hi))
(defn vs-float-to-int32 [f] (__vs-floatToI32 f))
(defn vs-int32-to-float [i] (__vs-i32ToFloat i))

;; ── intern table (slab-backed; the JS Maps + runtime atom are state) ──
(defn vs-seed-string-id [] (__vs-seedStringId))

;; ── defined? — `v` is neither undefined nor nil ──────────────────────
;;
;; Contract: nil-aware — a Map-miss crosses back from the wasm module as
;; nil, not undefined, so both must read as "absent". Both call sites are
;; in THIS file (`vs-intern-string` and `vs-lookup-string` below), so
;; defining it here makes each one a direct sibling call rather than a
;; host crossing.
;;
;; SPELLING. `quote-nilish?` is `(x) => x == null` — undefined AND nil in
;; one test — and it is grounded both ways: it has a grounded-intrinsic
;; emitter arm and it is one of the emitter's native boolean ops, so the
;; call compiles in-module and does not cross to the host. This file
;; already calls it at `vs-emit-literal` and `vs-hash-node-fields`.
;;
;; REJECTED ALTERNATIVES, each MEASURED, each because it adds a crossing:
;;   `nil?`  — itself a `u.f1` callee at 38,040 crossings, and NO-BODY-FOUND
;;             (bare; the module exports zero bare-name fns, so no defn can
;;             serve it).
;;   `not`   — 13,849 crossings; its native-boolean-op membership does not
;;             cover every shape (measured), so it is not a free spelling.
;;   `some?` — no call site in any `.vs` source in the tree, so it carries no
;;             evidence of being served; adopting it would be a guess.
;; `(if … false true)` adds no second name to the callee vocabulary, which is
;; why the spelling is the `if` and not `(not (quote-nilish? v))`.
(defn defined? [v] (if (quote-nilish? v) false true))

;; ── not-nil? / bool? / eve-coll-type? — the same shape as `defined?`
;; above: small predicates defined in this file so their call sites here
;; are sibling calls, not host crossings.
;;
;; SPELLING, grounded both ways (the bar the `defined?` header sets):
;; `quote-nilish?` and `js-boolean?` are BOTH grounded-intrinsic arms
;; AND native boolean ops of the emitter, i.e. the two arm families that
;; make a spelling free rather than a new crossing. `eve-coll-type?`
;; references NO host name at all — the type-ids are decimal literals,
;; matching the `(= type-id 18)` / `(= type-id 237)` convention used by
;; `vs-hash-eve-collection` below:
;;   18 = 0x12 eve vector · 237 = 0xED eve map · 238 = 0xEE · 19 = 0x13.
(defn not-nil? [v] (if (quote-nilish? v) false true))
(defn bool? [v] (js-boolean? v))
(defn eve-coll-type? [t]
  (or (= t 18) (= t 237) (= t 238) (= t 19)))   ;; 0x12 0xED 0xEE 0x13

;; ── lit-intern-value? — is this IRLiteral field an intern id? Same class
;; as `eve-coll-type?` above: ZERO host names. The kind literals are the
;; IRLiteral LIT_* constants —
;; STRING 4, KW 5, REGEX 7, NUMSTR 8, BIGINT 9, CHAR 10 — the literal kinds whose
;; `value` field holds an intern id (so the hash resolves it by name).
;;
;; The `and`-chain is value-exact here rather than merely truthy-exact: the
;; sole caller passes `is-lit` = `(= (.-name td) "IRLiteral")`
;; (vs-hash-node-fields), a strict boolean from `=`, so the JS `&&`'s
;; return-the-falsy-operand behaviour and Clojure's coincide on every
;; reachable input.
;;
;; The number-shaped helpers (`__vs-isInt`, `__vs-posInt`, `js-number?`)
;; stay host primitives: each needs a
;; `typeof x === 'number'` test, which has no grounded-both-ways spelling
;; (`pos?`/`zero?`/`neg?` are grounded but cover only the comparison half).
;; `__vs-orZero` `(v) => (v || 0)` is not respelled either: it is
;; JS-falsy-based and diverges from `(if v v 0)` on "" and NaN.
(defn lit-intern-value? [is-lit fname kind]
  (and is-lit
       (= fname "value")
       (or (= kind 4) (= kind 5) (= kind 7) (= kind 8) (= kind 9) (= kind 10))))

;; internString: warm-seed, O(1) reverse-cache dedup, else allocate +
;; write-through. The dedup/alloc decision is .vs; the Map/slab ops are
;; the host state edge.
(defn vs-intern-string [s]
  (vs-seed-string-id)
  (let [existing (__vs-stringRevGet s)]
    (if (defined? existing)
      existing
      (__vs-internStringAlloc s))))

;; lookupString: local hot cache, else slab fallback.
(defn vs-lookup-string [id]
  (let [local (string-local-get id)]
    (if (defined? local)
      local
      (string-slab-get id))))

(defn vs-reset-string-table [] (__vs-stringTableReset))

;; ── intern-field registry (grounded, hostless) ──
;; Maps an IR type-name to its intern-ID field (fields hashed by RESOLVED
;; NAME, not raw id, for stability across resetGlobalTable). Each type
;; has at most ONE such field, so the fn returns the single field NAME
;; (or nil) rather than a Set: a pure string-cond that emits
;; IMPORT-FREE wasm — no __vs-* host leaf, no host-call (verified: the
;; fn module's import set is empty). The membership the hash walk needs
;; is vs-intern-field-has: `(= sole-field f)` (≡ `set.has(f)` over a
;; singleton set).
(defn vs-intern-fields-for [type-name]
  (cond
    (= type-name "IRNs")      "nameId"
    (= type-name "IRDef")     "nameId"
    (= type-name "IRSymRef")  "internId"
    (= type-name "IRVarRef")  "internId"
    (= type-name "IRInterop") "nameId"
    (= type-name "IRNew")     "classId"
    :else                     nil))

(defn vs-intern-field-has [intern-field field-name]
  (if intern-field (= intern-field field-name) false))

;; ── source-map side table ──
;; vs-record-ir-pos: the IR node takes its analyzed node's source-location
;; record — program-runtime THE SOURCE-LOCATION TABLE, in-module: __vs-irOff
;; is the node's own offset, __vs-srcPosSet places it (nothing when the
;; analyzed node has no record). The emitter's position marks read the IR
;; node's record (vs.jit-wasm/rt-pos-enter). vs-get-ir-source-positions
;; answers the IR nodes' records in the order they were placed, each
;; [line col end-line end-col macro file]; the compile driver (boot.vs) calls
;; vs-clear-ir-source-positions once stage 4 has read them. The compiled
;; source's name is __vs-currentSourceFile (the driver's, per compile).
(defn vs-record-ir-pos [analyzed ir-node]
  (if (not-nil? ir-node)
    (__vs-srcPosSet (__vs-irOff ir-node) analyzed)
    nil))
(defn vs-get-ir-source-positions [] (__vs-srcPositions))
(defn vs-clear-ir-source-positions [] (__vs-srcClear))
(defn vs-current-source-file [] (__vs-currentSourceFile))

;; ── type registry: init + init-check (bootstrap-bound — wrappers) ──
(defn vs-t [] (__vs-irT))
(defn vs-init-ir [] (__vs-initIR))

;; ── content-addressed hash (irSha + the tree walk) ──
;; irSha hashes an IR node's logical content: type-id byte + fields,
;; recursing on ref children. Intern-id fields hash by RESOLVED NAME (not
;; raw id) so same-source compiles match across resetGlobalTable. The
;; walk (hash-node / hash-eve-collection / hash-scalar / hash-field) and
;; the byte packing live in .vs; the buffer and sha256 are native too
;; (ir-hashbuf-* / ir-sha-hex, at the end of this file).

;; i32 → 4 little-endian bytes fed to the hasher: native i32 arithmetic
;; (bit-and / unsigned-bit-shift-right) feeding ir-hashbuf-u8 one byte
;; at a time. The byte sequence equals that of a little-endian
;; `setInt32(0, v||0, true)` across the full i32 range (verified by
;; execution).
;;
;; (or v 0) is the nil→0 guard for the int32-field call site.
;;
(defn vs-hash-i32 [hash v]
  (let [x (or v 0)]
    (ir-hashbuf-u8
      (ir-hashbuf-u8
        (ir-hashbuf-u8
          (ir-hashbuf-u8 hash (bit-and x 255))
          (bit-and (unsigned-bit-shift-right x 8) 255))
        (bit-and (unsigned-bit-shift-right x 16) 255))
      (bit-and (unsigned-bit-shift-right x 24) 255))))

;; ══ MAP-RESULT CONSUMERS — the in-module slab-vec legs ══════════════════
;;
;; ir-refs-vec, emit-bindings-raw, emit-catches-raw, ir-fn-multi and
;; quote-coll-wrap are the in-module owners of the names that CONSUME a
;; map result (the u.m1 / mc / mn map arms). An in-module map arm returns
;; a kernel SLAB VEC, while a host body for these names expects the JS
;; handle a host-side map returns; routing a vec into that handle-shaped
;; leg would yield a silently wrong value. These defns build the result
;; from the slab vec directly, so the wasm leg needs no host body for
;; them.
;;
;; VOCABULARY RULE (each row measured): bodies use only
;;   * core-native lowering (loop/if/arith, `nil?`, truthiness — u.tr
;;     resolves in-module),
;;   * runtime-global bridges that intern BARE and carry program-runtime.wat arms:
;;     `form-count` 'fc' / `form-nth` 'fnth' (both accept a
;;     FORM block or a kernel T_VEC; on the Node leg they resolve an
;;     accumulator handle first),
;;   * the core-vocab accumulator pair reader-accum-new/-push (w5 arms
;;     → k.vc/k.vj native),
;;   * the IR node-ctor arm family (`ir-local-create` … — `$.irNode`
;;     on the Node leg, wasm k.acN — both emitter-intercepted, never
;;     fetched),
;;   * `vs.reader/form-list-of` — the accumulator→'list'-form consume
;;     boundary as a NAMED reader member (qualified cross-ns member
;;     call, the jit_wasm.vs `vs.jit.wasm-builder/*` precedent). Its
;;     body is the reader's own `make-list` spelling — on the Node leg
;;     the reader host wiring, hostless the program-runtime.wat `ml` arm
;;     (form_from_vec over a T_VEC, 'list' typekey). A member read
;;     resolves whenever the reader is up (the reader boots before ir),
;;     so no new `__vs-` name is needed in this namespace.
;;   * fetched names ALREADY interned from this file (`__vs-irFnCreate`)
;;     — zero surface growth; hostless they stay a loud kept-import
;;     wall until they ground, and these bodies inherit that wall at
;;     the same sites,
;;   * `(throw (ex-info …))` — the same loud wall vs-emit-ir-inner's
;;     :else uses — for any construction that has NO slab
;;     vocabulary. Loud wall over silent guess.

;; ir-refs-vec — the children-list constructor. Slab leg: the input is
;; the map arm's kernel T_VEC of node refs (raw offsets); the
;; children rep every native reader uses (count@+16, slots@+24 — the
;; `ir-call-argc` loads, the k.acN RAW children slot) is the 'list'
;; FORM block, and form_from_vec over a T_VEC is exactly the
;; program-runtime.wat `ml` body ($uzp is identity on a positive non-box,
;; so the vec root passes through untouched) — reached through the named
;; reader member (see the vocabulary rule above). Slots are stored
;; VERBATIM — including a NIL block where the Node leg normalizes a JS
;; null to 0: the slab has no null, and verbatim storage is what the map
;; arms themselves do with member results.
(defn ir-refs-vec [refs]
  (vs.reader/form-list-of refs))

;; emit-bindings-raw — interleave IRLocal(slot_i) with emittedInits_i
;; into one children list, owned in-module. The loop, the accumulation,
;; the IRLocal construction and the final list build are all native (see
;; the region vocabulary rule). The ONE read with no slab vocabulary is
;; the binding record's `.-slot` — binding records are the u.mp
;; field-map rep (u.mp is not yet total), so hostless that interop read
;; is the same loud kept-import wall the other u.mp sites carry. The
;; empty-bindings case is fully native (an empty 'list' FORM block).
(defn emit-bindings-raw [bindings emittedInits]
  (loop [i 0 acc (reader-accum-new)]
    (if (< i (form-count bindings))
      (recur (+ i 1)
             (reader-accum-push
               (reader-accum-push acc
                 (ir-local-create (.-slot (form-nth bindings i))))
               (form-nth emittedInits i)))
      (ir-refs-vec acc))))

;; emit-catches-raw — the try catch-vec builder. nil catches or an empty
;; list → nil. Otherwise the same accumulator walk as emit-bindings-raw
;; above: one IRCatch per catch over its emitted body, built through
;; `ir-catch-create` — node-ircatch 'NCAT' (kernel_collections.vs),
;; which jit_wasm.vs's ctor arm family covers (w5-ir-ctor-callee? + the
;; w5-emit-ir-ctor ac2 arm: bindSlot i32 + body child, the irDefCreate
;; operand idiom), so the build is native. The `.-bindSlot` read is the
;; binding record's interop read (the same u.mp wall the sibling's
;; `.-slot` carries).
(defn emit-catches-raw [catches emittedBodies]
  (if catches
    (if (> (form-count catches) 0)
      (loop [i 0 acc (reader-accum-new)]
        (if (< i (form-count catches))
          (recur (+ i 1)
                 (reader-accum-push acc
                   (ir-catch-create (.-bindSlot (form-nth catches i))
                                       (form-nth emittedBodies i))))
          (ir-refs-vec acc)))
      nil)
    nil))

;; ir-fn-multi — the multi-arity IRFn wrapper: IRFn [params body meta selfSlot variadic] =
;; [none, irVec(arityNodes), outerMeta, ss|0, 0], through the `vs.ir/__vs-irFnCreate` name
;; (already interned from this file by vs-emit-single-fn — zero fetch surface) whose arm is
;; program-runtime.wat's `irfncreate`; it reads ss / variadic off outerMeta: nil for a nil
;; selfSlot, else {selfSlot ss} — on this leg a STRING-keyed 'map ' record (the
;; `vs.reader-host/makeMap` re-brand over an accumulator, macros.vs's -re-tag spelling), the SAME
;; rep the `irfnmeta` arm mints for every single-arity fn.
;;   * params is the 0 WORD, spelled `0`, never `nil`. `irfncreate` stores
;;     `uzp` of its params operand, and a `nil` operand on the linked leg is a NIL block — its own,
;;     NON-zero offset — while `$masplit` reads a non-zero params word as SINGLE-arity. With `nil`,
;;     no multi-arity def was split per arity under `link`: def-module-for framed the whole fn in
;;     wmulti-module-for (MEASURED: `vs.wasm.transpile/build-module-ctx`, form 62 of the five
;;     phase_w test programs, gapped at wmulti-local-bytes on generation 22b90bc4). The
;;     `irfnmulti` arm also stores params 0, so both builders agree.
;;     `0` unboxes to that word; `(nil? params)` stays true of it for every reader.
;;
(defn ir-fn-multi [arityNodes selfSlot]
  (if (nil? selfSlot)
    (__vs-irFnCreate 0 (ir-refs-vec arityNodes) nil)
    (__vs-irFnCreate 0 (ir-refs-vec arityNodes)
                     (vs.reader-host/makeMap
                       (reader-accum-push (reader-accum-push (reader-accum-new) "selfSlot") selfSlot)))))

;; quote-coll-wrap — the encoded-quote collection wrapper {t tag, i items}:
;; a STRING-keyed 'map ' record (the `vs.reader-host/makeMap` re-brand over
;; an accumulator — macros.vs's -re-tag spelling; the arm layer's own
;; JS-object rep, $mobj2 / $mgget). Its consumer `__vs-irQuoteFromEncoded`
;; is the program-runtime.wat `irquotefromenc` arm: a JSON serializer over
;; that tree writing the exact bytes JSON.stringify writes on the Node leg,
;; interned and wrapped IRQuote(IRLiteral(id, LIT_STRING)).
;;
;; The host body of qCollWrap is half of a stateful pair (qCollTag pushes
;; the form, qCollWrap pops it); that pairing is a host-only recovery
;; mechanism and is NOT replicated here: this defn keeps no module state
;; (CLAUDE.md rule 11), so it is safe on any worker.
(defn quote-coll-wrap [tag items]
  (vs.reader-host/makeMap
    (reader-accum-push (reader-accum-push (reader-accum-push (reader-accum-push (reader-accum-new) "t") tag) "i") items)))

;; ── the hash buffer, native ──────────────────────────────────────────
;;
;; `ir-hashbuf-new / -u8 / -f64 / -str / -len` and `ir-sha-hex` are the
;; byte buffer and digest the vs-hash-* walk above feeds. All six are
;; plain .vs: the buffer is a byte string and the digest is a native
;; sha256 (below), so the IR hash makes no host call.
;;
;; WHY NATIVE. The digest is COMPUTATION, so it is written here rather
;; than reached through a host or kernel binding. There is also no slab
;; byte-block read/write vocabulary in the corpus; if one is added, a
;; kernel streaming sha256 can replace these six bodies with no call-site
;; edit.
;;
;; THE REP — a BYTE STRING: one code unit per byte, byte b held as the
;; code unit `b + 256` (U+0100..U+01FF). Appended with `str`/`char` and
;; read back with `.charCodeAt` / `.-length`, all four ARMED on every
;; leg (u.f2 `str`, u.f1 `char`, h.c1 `charCodeAt`, h.g `length`), so
;; the buffer adds no host name to this module's owner line. The value is
;; immutable, so the whole `vs-hash-*` walk THREADS the buffer
;; instead of mutating a handle; every walk fn takes it and returns it.
;;
;; THE +256 IS LOAD-BEARING, MEASURED — a raw 0..255 code unit is NOT
;; safe: the runtime's `str` treats a leading U+0001 as a two-char type
;; tag and STRIPS it.
;;   $.str("\u0001\u0000", "\u0000") -> "\u0000"      (three chars in, one out)
;;   $.str("\u0002\u0000", "\u0000") -> "\u0002\u0000\u0000"  (unaffected)
;; Without the offset `ir-hashbuf-f64` of 5e-324 (whose low word is 1)
;; fed 6 bytes instead of 8. U+0100..U+01FF are ordinary
;; letters: no tag, no NUL, no surrogate, and one code unit per byte, so
;; `.-length` is the byte count. Round-trip verified over 300 bytes and
;; every leading byte value.
;;
;; WHY NOT THE core-vocab ACCUMULATOR (`reader-accum-new` /
;; `-push`): MEASURED — an accumulator
;; can be BUILT from ir.vs but not READ back. Its consume boundary is
;; `vs.reader/form-list-of`, and each wire is its own runtime, so the
;; ir wire's `$ns` carries no `vs.reader/*`:
;;   TypeError: $.$ns.vs.reader/__vs-makeList is not a function
;;
;; A byte string has no consume
;; boundary at all.
;;
;; THE BYTE STREAM:
;;
;;   u8   → one raw byte (`bit-and 255`)
;;   f64  → 8 LITTLE-endian bytes = LE(lo32) then LE(hi32)
;;          of float64ToInt32Pair, which is exactly setFloat64(le) read
;;          back as two LE i32s
;;   str  → the string's UTF-8 bytes (WTF-safe: a lone surrogate encodes
;;          as U+FFFD, as TextEncoder does)
;;
;;   digest → sha256 over exactly those bytes, lowercase hex
;;
;; One walk, no measuring pass: the byte string grows, so no capacity is
;; computed up front.
;;
;; NO MODULE STATE (CLAUDE.md rule 11): every function below is pure over its
;; arguments; the 34 loop bindings in `-ir-sha256-hex` are the message
;; schedule window + the working variables + the chaining state, so the
;; compression allocates nothing and is safe on any worker.

(defn ir-hashbuf-new
  "A fresh byte buffer (an empty byte string). `cap` is accepted and
   ignored — a byte string grows, so no capacity is needed; callers pass
   one (vs-ir-sha passes -1)."
  [cap]
  "")

(defn ir-hashbuf-u8 [buf b]
  (str buf (char (+ 256 (bit-and b 255)))))

(defn -ir-hb-i32le
  "w's four LITTLE-endian bytes (the f64.store byte order)."
  [buf w]
  (ir-hashbuf-u8
    (ir-hashbuf-u8
      (ir-hashbuf-u8
        (ir-hashbuf-u8 buf w)
        (unsigned-bit-shift-right w 8))
      (unsigned-bit-shift-right w 16))
    (unsigned-bit-shift-right w 24)))

(defn ir-hashbuf-f64 [buf v]
  (let [p (vs-float64-to-int32-pair v)]
    (-ir-hb-i32le (-ir-hb-i32le buf (aget p 0)) (aget p 1))))

(defn -ir-hb-cp
  "one Unicode code point as its 1-4 UTF-8 bytes."
  [buf cp]
  (cond
    (< cp 128)   (ir-hashbuf-u8 buf cp)
    (< cp 2048)  (ir-hashbuf-u8
                   (ir-hashbuf-u8 buf (+ 192 (unsigned-bit-shift-right cp 6)))
                   (+ 128 (bit-and cp 63)))
    (< cp 65536) (ir-hashbuf-u8
                   (ir-hashbuf-u8
                     (ir-hashbuf-u8 buf (+ 224 (unsigned-bit-shift-right cp 12)))
                     (+ 128 (bit-and (unsigned-bit-shift-right cp 6) 63)))
                   (+ 128 (bit-and cp 63)))
    :else        (ir-hashbuf-u8
                   (ir-hashbuf-u8
                     (ir-hashbuf-u8
                       (ir-hashbuf-u8 buf (+ 240 (unsigned-bit-shift-right cp 18)))
                       (+ 128 (bit-and (unsigned-bit-shift-right cp 12) 63)))
                     (+ 128 (bit-and (unsigned-bit-shift-right cp 6) 63)))
                   (+ 128 (bit-and cp 63)))))

(defn ir-hashbuf-len [buf] (.-length buf))

;; ── sha256, native (arithmetic, no host call) ─────────────────────────
;; FIPS 180-4. Every add is wrapped to i32 by `-ir-wrap32`, which is
;; ARITHMETIC (the kernel's bit ops box each operand into an INT32
;; block, so an out-of-range sum must never reach one); the addends are
;; i32 each and at most five of them, so the double sum is exact. The padded message is READ, never built:
;; `-ir-hb-byte` answers byte i of the padded stream from the raw byte
;; string, so no second buffer exists.

(defn -ir-pad-len
  "the SHA-256 padded length of an n-byte message: ceil((n+9)/64)*64."
  [n]
  (bit-shift-left (unsigned-bit-shift-right (+ n 72) 6) 6))

(defn -ir-hb-byte [buf n i]
  (let [total (-ir-pad-len n)]
    (cond
      (< i n)             (- (.charCodeAt buf i) 256)
      (= i n)             128
      (< i (- total 8))   0
      ;; the 64-bit big-endian BIT length: high word = n >>> 29, low
      ;; word = n << 3 (both exact i32 for any n a form list can hold).
      (< i (- total 4))   (bit-and (unsigned-bit-shift-right
                                     (unsigned-bit-shift-right n 29)
                                     (* 8 (- (- total 5) i))) 255)
      :else               (bit-and (unsigned-bit-shift-right
                                     (bit-shift-left n 3)
                                     (* 8 (- (- total 1) i))) 255))))

;; each byte is MASKED to 0..255 before it is shifted in. `-ir-hb-byte` answers
;; `(- (.charCodeAt buf i) 256)`: where a string is UTF-16 (the Node leg) that is the byte b, but on
;; the wasm leg a string is UTF-8 — `.-length` counts bytes and `.charCodeAt` answers a byte, so each
;; hash byte's char U+0100+b arrives as two bytes 0xC4..0xC7 · 0x80..0xBF and every read came back
;; NEGATIVE. OR-ing four sign-extended bytes kept only the last one: MEASURED (probe31) word 0 of
;; the buffer [77 1 2 3 4] read -127, its fourth byte alone, so the digest saw
;; one byte in four. Masking here — in the pure-.vs word assembler every build links (`-ir-hb-byte`'s
;; own module calls the host and is replaced by the template's) — makes the digest read every byte of
;; the stream on either representation.
(defn -ir-hb-w
  "big-endian word j of the 64-byte block at `base`."
  [buf n base j]
  (let [p (+ base (bit-shift-left j 2))]
    (bit-or (bit-shift-left (bit-and (-ir-hb-byte buf n p) 255) 24)
            (bit-or (bit-shift-left (bit-and (-ir-hb-byte buf n (+ p 1)) 255) 16)
                    (bit-or (bit-shift-left (bit-and (-ir-hb-byte buf n (+ p 2)) 255) 8)
                            (bit-and (-ir-hb-byte buf n (+ p 3)) 255))))))

(defn -ir-wrap32
  "x, an exact integer with |x| < 2^53, reduced mod 2^32 to a SIGNED
   i32 — by ARITHMETIC only. The bit ops are the kernel's
   `runtime_bit_*`, which box each operand into an INT32 block, so a
   sum outside the i32 range must never reach one; the round sums here
   are up to five i32 addends (|x| < 2^35), which this loop brings home
   in at most five steps."
  [x]
  ;; 2^32 and 2^31 are spelled as PRODUCTS: an integer literal beyond the
  ;; i32 slot lowers through the runtime-built LIT_NUMSTR arm — the one
  ;; literal ctor the js-emit does not inline (ir.vs vs-emit-literal's
  ;; `wide-int` row) — and MEASURED here, a wide-int
  ;; literal in this file makes the compiler return NO MODULE for
  ;; ir.vs (`[seed-vscache] js-emit returned no module for ir.vs`).
  ;; y is an f64 LOCAL — `(+ x 0.0)` reads the incoming box kind-aware — and the
  ;; sign test compares against 0.0, so the hostless emit compares every test as f64. With `(< y 0)`
  ;; the emitted body took the INT literal's type: f64.load → i32.trunc_f64_s → i32.lt_s, a trap for a
  ;; round sum ≥ 2^31 (measured: every closure CID died at program/uzp < -ir-wrap32 < -ir-sha256-hex).
  (let [two32 (* 65536 65536)
        two31 (* 65536 32768)]
    (loop [y (+ x 0.0)]
      (cond
        (< y 0.0)    (recur (+ y two32))
        (>= y two32) (recur (- y two32))
        (>= y two31) (- y two32)
        :else        y))))

(defn -ir-rotr [x k]
  (bit-or (unsigned-bit-shift-right x k) (bit-shift-left x (- 32 k))))

(defn -ir-hb-k [i]
  (cond
    (= i 0) 1116352408 (= i 1) 1899447441 (= i 2) -1245643825 (= i 3) -373957723
    (= i 4) 961987163 (= i 5) 1508970993 (= i 6) -1841331548 (= i 7) -1424204075
    (= i 8) -670586216 (= i 9) 310598401 (= i 10) 607225278 (= i 11) 1426881987
    (= i 12) 1925078388 (= i 13) -2132889090 (= i 14) -1680079193 (= i 15) -1046744716
    (= i 16) -459576895 (= i 17) -272742522 (= i 18) 264347078 (= i 19) 604807628
    (= i 20) 770255983 (= i 21) 1249150122 (= i 22) 1555081692 (= i 23) 1996064986
    (= i 24) -1740746414 (= i 25) -1473132947 (= i 26) -1341970488 (= i 27) -1084653625
    (= i 28) -958395405 (= i 29) -710438585 (= i 30) 113926993 (= i 31) 338241895
    (= i 32) 666307205 (= i 33) 773529912 (= i 34) 1294757372 (= i 35) 1396182291
    (= i 36) 1695183700 (= i 37) 1986661051 (= i 38) -2117940946 (= i 39) -1838011259
    (= i 40) -1564481375 (= i 41) -1474664885 (= i 42) -1035236496 (= i 43) -949202525
    (= i 44) -778901479 (= i 45) -694614492 (= i 46) -200395387 (= i 47) 275423344
    (= i 48) 430227734 (= i 49) 506948616 (= i 50) 659060556 (= i 51) 883997877
    (= i 52) 958139571 (= i 53) 1322822218 (= i 54) 1537002063 (= i 55) 1747873779
    (= i 56) 1955562222 (= i 57) 2024104815 (= i 58) -2067236844 (= i 59) -1933114872
    (= i 60) -1866530822 (= i 61) -1538233109 (= i 62) -1090935817 (= i 63) -965641998
    :else 0))

(defn -ir-hex-digit [d]
  (cond
    (= d 0) "0" (= d 1) "1" (= d 2) "2" (= d 3) "3"
    (= d 4) "4" (= d 5) "5" (= d 6) "6" (= d 7) "7"
    (= d 8) "8" (= d 9) "9" (= d 10) "a" (= d 11) "b"
    (= d 12) "c" (= d 13) "d" (= d 14) "e" :else "f"))

(defn -ir-hex32 [w]
  (loop [k 7 acc ""]
    (if (< k 0)
      acc
      (recur (- k 1)
             (str acc (-ir-hex-digit (bit-and (unsigned-bit-shift-right w (* k 4)) 15)))))))

;; Two 4-word halves rather than one 8-word call: a call with more than six
;; operands lowers to the spread-apply host leg (h.Y, jit_wasm.vs
;; w5-emit-uni-call's >6-arg arm), so splitting keeps this file free of
;; h.Y sites.
(defn -ir-hex4 [a b c d]
  (str (str (str (-ir-hex32 a) (-ir-hex32 b)) (-ir-hex32 c)) (-ir-hex32 d)))

;; The compression, as ONE flat loop so the 8 chaining words and the 8
;; working variables can both live in loop bindings (a `.vs` fn returns
;; one value, so a nested per-block loop could not hand 8 words back).
;;   i = -1  → load the block's 16 words, seed a..h from h0..h7
;;   0..63   → one round, sliding the 16-word schedule window by one
;;   64      → fold a..h into h0..h7 and step to the next block
;; The window holds W[i..i+15]; round i uses w0 = W[i] and appends
;; W[i+16] = W[i] + s0(W[i+1]) + W[i+9] + s1(W[i+14]) (FIPS 180-4 6.2.2
;; with t = i+16).
(defn -ir-sha256-hex [buf n]
  (let [nb (unsigned-bit-shift-right (-ir-pad-len n) 6)]
    (loop [blk 0 i -1
           w0 0 w1 0 w2 0 w3 0 w4 0 w5 0 w6 0 w7 0
           w8 0 w9 0 w10 0 w11 0 w12 0 w13 0 w14 0 w15 0
           a 0 b 0 c 0 d 0 e 0 f 0 g 0 h 0
           h0 1779033703 h1 -1150833019 h2 1013904242 h3 -1521486534
           h4 1359893119 h5 -1694144372 h6 528734635 h7 1541459225]
      (cond
        (>= blk nb) (str (-ir-hex4 h0 h1 h2 h3) (-ir-hex4 h4 h5 h6 h7))
        (< i 0)
          (let [base (bit-shift-left blk 6)]
            (recur blk 0
                   (-ir-hb-w buf n base 0) (-ir-hb-w buf n base 1)
                   (-ir-hb-w buf n base 2) (-ir-hb-w buf n base 3)
                   (-ir-hb-w buf n base 4) (-ir-hb-w buf n base 5)
                   (-ir-hb-w buf n base 6) (-ir-hb-w buf n base 7)
                   (-ir-hb-w buf n base 8) (-ir-hb-w buf n base 9)
                   (-ir-hb-w buf n base 10) (-ir-hb-w buf n base 11)
                   (-ir-hb-w buf n base 12) (-ir-hb-w buf n base 13)
                   (-ir-hb-w buf n base 14) (-ir-hb-w buf n base 15)
                   h0 h1 h2 h3 h4 h5 h6 h7
                   h0 h1 h2 h3 h4 h5 h6 h7))
        (< i 64)
          (let [s1 (bit-xor (bit-xor (-ir-rotr e 6) (-ir-rotr e 11)) (-ir-rotr e 25))
                ch (bit-xor (bit-and e f) (bit-and (bit-xor e -1) g))
                t1 (-ir-wrap32 (+ (+ (+ (+ h s1) ch) (-ir-hb-k i)) w0))
                s0 (bit-xor (bit-xor (-ir-rotr a 2) (-ir-rotr a 13)) (-ir-rotr a 22))
                mj (bit-xor (bit-xor (bit-and a b) (bit-and a c)) (bit-and b c))
                t2 (-ir-wrap32 (+ s0 mj))
                q0 (bit-xor (bit-xor (-ir-rotr w1 7) (-ir-rotr w1 18))
                            (unsigned-bit-shift-right w1 3))
                q1 (bit-xor (bit-xor (-ir-rotr w14 17) (-ir-rotr w14 19))
                            (unsigned-bit-shift-right w14 10))
                nw (-ir-wrap32 (+ (+ (+ w0 q0) w9) q1))]
            (recur blk (+ i 1)
                   w1 w2 w3 w4 w5 w6 w7 w8 w9 w10 w11 w12 w13 w14 w15 nw
                   (-ir-wrap32 (+ t1 t2)) a b c (-ir-wrap32 (+ d t1)) e f g
                   h0 h1 h2 h3 h4 h5 h6 h7))
        :else
          (recur (+ blk 1) -1
                 w0 w1 w2 w3 w4 w5 w6 w7 w8 w9 w10 w11 w12 w13 w14 w15
                 a b c d e f g h
                 (-ir-wrap32 (+ h0 a)) (-ir-wrap32 (+ h1 b))
                 (-ir-wrap32 (+ h2 c)) (-ir-wrap32 (+ h3 d))
                 (-ir-wrap32 (+ h4 e)) (-ir-wrap32 (+ h5 f))
                 (-ir-wrap32 (+ h6 g)) (-ir-wrap32 (+ h7 h)))))))

(defn ir-sha-hex
  "the buffer's bytes, sha256, lowercase hex."
  [buf]
  (-ir-sha256-hex buf (.-length buf)))

;; ══ js-number? / intern-js-var / intern-method / intern-prop — the
;; ══ computation is native; only the intern stays a named call
;; ══
;;
;; Each is COMPUTATION plus at most one named call:
;;   js-number?                                     → `__vs-isNumber`
;;                                                    (u.f1), an armed
;;                                                    name with the
;;                                                    same semantics
;;
;;   intern-js-var  (core-intern-js (str "js/" n))  → `str` + intern
;;   intern-method  (core-intern-js (str "." m))    → `str` + intern
;;   intern-prop    (core-intern-js (str ".-" p))   → `str` + intern
;; The three intern rows make ONE host call where they had two: the string
;; build is native and `__vs-intern` (the slab intern table) stays the
;; single named call.
;;
;; On the Node leg the emitter inlines these resolved names at emit
;; time (`typeof _f==='number'`, `$.intern('js/'+…)` / `'.'+` /
;; `'.-'+`), so they never reach the host there; the defns matter for
;; the wasm leg, where they are module members instead of host imports.
;; The defn's body keeps the primitive's ground spelling, `__vs-isNumber`: the rename table maps it to
;; `js-number?`, this defn's own name, so the renamed call would be the defn calling itself.

(defn js-number? [f] (__vs-isNumber f))

(defn intern-js-var [name] (__vs-intern (str "js/" name)))
(defn intern-method [m]   (__vs-intern (str "." m)))
(defn intern-prop [p]     (__vs-intern (str ".-" p)))

;; ---- end of the hash buffer / sha256 / intern helpers ----
