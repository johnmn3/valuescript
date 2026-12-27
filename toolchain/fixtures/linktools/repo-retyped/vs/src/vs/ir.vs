;; ir.vs — Plan #24 side-by-side .vs port of src/vs/ir.js.
;;
;; STRATUM (CLAUDE.md §13): this is `src/vs/ir.vs` (language-impl port,
;; the Plans #22-27 layer), NOT `src/vs/kernel/wasm/ir.vs` (kernel
;; module, ir.wasm). The kernel stratum is out of this lane.
;;
;; The phase-by-phase port plan + per-fn strategies live in
;; src/vs/port-ir-inventory.md. The VS_IR_IMPL flag seam itself lives in
;; src/vs/ir.js (mirroring _vsCoreImplActive in core.js); this file is
;; the .vs port destination it routes to.
;;
;; ─── Phase status ────────────────────────────────────────────
;;
;; Phase A — ✅ inventory + audit (`port-ir-inventory.md`).
;; Phase B — ✅ THIS FILE bootstrap. `(ns vs.ir)` + the smoke fn that
;;            proves the seam (loader `_maybeWireVsIrImpl` + the
;;            `_vsIrImplDispatch` table + the `_inVsIrDispatch`
;;            re-entrancy guard) routes a real .vs fn. The default leg
;;            is `js`; FLIP-READY, NOT FLIPPED (the one-line flip is
;;            staged for Phase D, not taken).
;; Phase C — LIVE. emitIR's production dispatch IS switched to the vs
;;            leg: JS _emitIRInner routes to vs-emit-ir-inner under
;;            VS_IR_IMPL=vs (once wired). 23 of 27 analyzer ops route
;;            through .vs with deep recursion / RAW-vec / intern bridges;
;;            the remaining 4 fall back to the JS leg via :else with
;;            full parity. Default leg js — FLIP-READY, NOT FLIPPED.
;;            ✅ ported: var local var-ref (leaves) ; if throw set!
;;               js-await (ref-only, deep .vs recursion) ; do recur
;;               vector set call map (array-child) ; ns js-var new
;;               interop interop-prop js* (intern) ; def let letfn try
;;               (structural).
;;            ⏳ remaining (fall back to JS via :else, parity intact):
;;               literal (multi-kind: int/float64-pair/string/kw/regex/
;;               bigint/empty-coll) ; fn (multi-arity + meta) ; loop
;;               (carries _loopBudget JS-object state) ; quote
;;               (encodeQuotedForm + JSON.stringify). See
;;               port-ir-inventory.md §1 C.2b/C.4.
;;            Gates: v_ir_phase_c_{leaf,dispatch,corpus}_test.mjs +
;;               v_ir_phase_b_smoke + ir_test.js regression = 64/64
;;               under BOTH core legs (js-core and vs-core).
;; Phase D — pending. Flip-ready retire of `ir.js`.
;;
;; ─── RAW-ctor discipline (the load-bearing Phase-C hazard) ───
;;
;; When Phase C ports the emitters, IR-node children MUST be built with
;; the RAW eve constructors — the host bridges `__vs-eve-vector-raw` /
;; `__vs-eve-hash-map-raw` that `ir.js` attaches to the private runtime
;; (mirroring core.js:1448) — NEVER the public `(vector …)` /
;; `(hash-map …)`. Under `VS_WASM_RUNTIME=1` the public ctors flip to
;; kernel-native (knc) blocks, and a knc Ref stored as an IR child makes
;; the eve child-reader (`sio.readChildAddr`, used by irGet / hashNode /
;; jitEmit) misread it ("ExtCID inner-offset exceeds 48-bit cap"). See
;; ir.js:204-213 and port-ir-inventory.md §2c.

(ns vs.ir)

;; ── Phase B cover smoke ──────────────────────────────────────────
;;
;; smoke-ir — the trivial `(defn …)` the Phase B cover commit uses to
;; verify the loader + dispatch + re-entrancy seam routes a real .vs
;; fn. `test/v_ir_phase_b_smoke_test.mjs` calls it through
;; `_vsIrImplDispatchTable().smoke_ir()` and asserts it returns 42. If
;; this fn ever gets harder to call, the dispatcher seam is broken —
;; fix the seam, don't add complexity here (mirrors core.vs `smoke-c`).

(defn smoke-ir [] 42)

;; ── Phase C.2 — leaf emitters (single int field, no recursion) ───
;;
;; Each ports one analyzer `:op` arm of `_emitIRInner` (ir.js:289-323):
;;   var      → (IRSymRef.create analyzed.id)     [ir.js:294]
;;   local    → (IRLocal.create  analyzed.slot)   [ir.js:295]
;;   var-ref  → (IRVarRef.create analyzed.id)     [ir.js:318]
;;
;; The .vs body does the real work the port is about: read the field
;; off the (JS) analyzed AST via interop (`(.-id analyzed)`), then build
;; the node. Construction is bridged to the JS defType ctor through the
;; host runtime (`__vs-irSymRefCreate` etc., attached in ir.js's loader)
;; — the path-A shim contract; a kernel-native ctor replaces the bridge
;; when one lands. Parity (byte-identical IR node vs JS emitIR) is the
;; gate — see test/v_ir_phase_c_leaf_test.mjs.

(defn vs-emit-sym-ref [analyzed]
  (__vs-irSymRefCreate (.-id analyzed)))

(defn vs-emit-local [analyzed]
  (__vs-irLocalCreate (.-slot analyzed)))

(defn vs-emit-var-ref [analyzed]
  (__vs-irVarRefCreate (.-id analyzed)))

;; ── Phase C — emitIR dispatch switch (deep .vs recursion) ────────
;;
;; vs-emit-ir-inner is the .vs port of _emitIRInner's op switch
;; (ir.js). JS _emitIRInner routes here under VS_IR_IMPL=vs once the
;; wire has run. Ported ops build their node and recurse through
;; vs-emit-ir-inner ITSELF (deep .vs emission of ref-only subtrees).
;; IR-DELETE step 1 (2026-07-04): all 27 ops are ported and the :else no
;; longer delegates to the JS dispatcher — the only input that can reach
;; it is an UNKNOWN op, and the JS switch's default-throw for that is
;; ported natively (see the :else note below). ir.vs's ONE runtime
;; JS-delegation bridge is RETIRED (.vs-retired-surfaces). vs-ir-node
;; records the source position (parity with emitIR) and returns node.
;;
;; vs-op-matches is exposed so the gate can prove the JS-AST string
;; dispatch ((= (.-op analyzed) "…")) actually fires in .vs rather than
;; silently always falling to :else.
;;
;; ── ANODE-awareness (analyzer-op-slab STAGE 4/5, FLAG-GATED, default-OFF) ──
;; The analyzer's `{op:…}` intermediate can be a flat ANODE slab block (an
;; offset) instead of a JS object when the producer flag (VS_ANODE) is on.
;; This .vs leg consumes BOTH reps WITHOUT a per-emitter fork: emitIR wraps an
;; ANODE offset in a native-backed VIEW at its boundary (ir.js _anodeWrap,
;; gated) BEFORE _emitIRInner routes here, so `analyzed` arrives as that view —
;; a JS object whose `.op` getter is knc.anodeOp and whose field getters are
;; knc.anodeFieldX (a 'child' → a child view, 'children' → an array of child
;; views, 'bindings' → binding records {slot,name,init:<view>}). So every
;; (.-op analyzed) / (.-field analyzed) interop read below is satisfied
;; NATIVELY off the slab, and the .vs recursion stays on views (a child getter
;; yields a child view, never a raw offset). The vs-leg host bridges
;; (__vs-irFnParams/__vs-irFnMeta/__vs-metaEntries, etc.) read through the same
;; view contract. Default-OFF ⇒ _anodeWrap is identity ⇒ `analyzed` is the
;; plain `{op}` object ⇒ this leg is byte-identical (inert). The full-flip
;; round-trip (VS_IR_IMPL=vs + producer-on + consumer-on, irSha == all-off) is
;; pinned by test/v_vsinvs_anode_vsleg_consume_test.mjs. FLIP-READY, NOT FLIPPED.

(defn vs-op-matches [analyzed s]
  (= (.-op analyzed) s))

(defn vs-ir-node [analyzed node]
  (vs-record-ir-pos analyzed node)
  node)

;; ── Phase C/S4 — array-child emission, de-delegated to .vs ───────────
;;
;; vs-emit-children replaces the (retired) array-child JS-emit bridge. It maps
;; vs-emit-ir-inner over a JS array of analyzed children — the recursion
;; happens HERE, in .vs, called directly (in-frame, so the re-entrancy
;; guard never re-routes it to the JS arm) — then hands the JS array of
;; emitted Refs to the RAW-vec kernel primitive. This is the S4 move that
;; lets the array-child ops (do/recur/vector/set/call/map/new/interop/js*)
;; carry production with the JS arm forced off (S8): no emitIR re-entry,
;; no delegation back into the JS op dispatch.
(defn vs-emit-children [arr]
  (ir-refs-vec (__vs-arrMap arr (fn [a] (vs-emit-ir-inner a)))))

;; vs-emit-bindings / vs-emit-catches — S4 de-delegation of the let/letfn
;; binding-vec and try catch-vec. The RECURSION (emit each init / catch
;; body via vs-emit-ir-inner) happens here in .vs; the RAW layout
;; (interleaving slots, wrapping IRCatch) is the kernel primitive. So
;; let/letfn/try carry production with the JS arm off (no emitIR re-entry).
;; Elements can arrive as raw anode offsets (numbers): the jit.vs P7
;; Group B inline twins build plain parent nodes whose struct-array
;; children are producer-armed anode offsets. Wrap each element before
;; any field read (.init/.slot here, .body/.bindSlot in catches).
;;
;; WAVE 9 REMAINDER (2026-09-10) — THE LIST READ IS `__vs-arrMap`, NOT INTEROP
;; `.map`, at every children-list consumer in this file (the quoted-form
;; encoder below already says why for the `_type` tag; this is the REP half).
;; Lane A9 unit 2 (d1d29376f, reverted 529acdb8e) changed the analyzer's
;; children-list producer from a JS array to a slab FORM_VEC ahead of these
;; consumers, and `(.map …)` — Array.prototype.map — broke on the block
;; (`l0.map is not a function` in vs-emit-catches / vs-emit-children: try ×3
;; and js* on the JS leg, 2026-09-10 8:28 PM ET). `__vs-arrMap` is
;; form_runtime/pMap live: resolve an accumulator handle, walk a slab form
;; positionally through formCount/formNth, Array.prototype.map on a JS array —
;; so the consumer reads whatever rep the producer hands it. In-module it is
;; the same u.mcN map arm interop `.map` lowers to (jit_wasm.vs
;; w5-emit-arrmap reuses the import and funcidx), PROVIDED the lambda is the
;; shape w7i-wu-arrmap recognizes: ONE call to a named sibling (or the
;; enclosing self-slot) with the element among its operands and captures as
;; plain operands. An `if` or an interop field read INSIDE the lambda is not
;; that shape and would host-leg the whole map, so those per-element bodies
;; are the sibling members below, and the lambdas stay one call each.
(defn vs--anode-view-or-self [x] (if (__vs-isNumber x) (__vs-anodeViewOf x) x))
(defn vs--emit-binding-init [b] (vs-emit-ir-inner (.-init b)))
(defn vs--emit-catch-body [c] (vs-emit-ir-inner (.-body c)))

(defn vs-emit-bindings [bindings]
  (let [bindings (__vs-arrMap bindings (fn [b] (vs--anode-view-or-self b)))]
    (emit-bindings-raw bindings
      (__vs-arrMap bindings (fn [b] (vs--emit-binding-init b))))))

(defn vs-emit-catches [catches]
  (if catches
    (let [catches (__vs-arrMap catches (fn [c] (vs--anode-view-or-self c)))]
      (emit-catches-raw catches
        (__vs-arrMap catches (fn [c] (vs--emit-catch-body c)))))
    nil))

;; vs-emit-literal — the value-KIND dispatch in .vs. __vs-litKind is the
;; irreducible host type-inspection primitive; each arm builds its node
;; via a per-kind construction primitive (inlining emitLiteral's arms).
;; A leaf — no emitIR recursion — so S8-safe.
(defn vs-emit-literal [v]
  (let [kind (__vs-litKind v)]
    (cond
      (= kind "null")   (__vs-irLitNull)
      (= kind "true")   (__vs-irLitTrue)
      (= kind "false")  (__vs-irLitFalse)
      (= kind "bigint") (__vs-irLitBigint v)
      (= kind "float")  (__vs-irLitFloat v)
      (= kind "int")    (__vs-irLitInt v)
      ;; UNIT B (2026-09-04): an integer beyond the i32 slot rides the runtime-
      ;; built literal arm (the one ctor the js-emit does not inline) → LIT_NUMSTR.
      (= kind "wide-int") (__vs-irLitEmpty v)
      (= kind "string") (__vs-irLitString v)
      (= kind "kw")     (__vs-irLitKw v)
      (= kind "regex")  (__vs-irLitRegex v)
      (= kind "empty")  (__vs-irLitEmpty v)
      :else             (__vs-irLitOther v))))

;; vs-emit-fn / vs-emit-single-fn — fn dispatch + the body recursion in
;; .vs (S8-safe). Params + the fn meta-map are pure construction
;; primitives (no emitIR). Multi-arity maps the arities in .vs; each
;; arity inherits the outer fn's selfSlot.
(defn vs-emit-single-fn [analyzed outer-self-slot]
  (__vs-irFnCreate (__vs-irFnParams analyzed)
                   (vs-emit-ir-inner (.-body analyzed))
                   (__vs-irFnMeta analyzed outer-self-slot)))

(defn vs-emit-fn [analyzed]
  (if (.-multi analyzed)
    (let [ss (.-selfSlot analyzed)]
      (ir-fn-multi
        (__vs-arrMap (.-arities analyzed) (fn [a] (vs-emit-single-fn a ss)))
        ss))
    (vs-emit-single-fn analyzed nil)))

;; ── def-meta / quote — the two ops that secretly delegated to JS ──────
;;
;; Before this port, the `def` arm called `__vs-emitDefMeta` → JS
;; `emitMetaMap`, and the `quote` arm called `__vs-irQuoteFromForm` → JS
;; `encodeQuotedForm`. Both bypassed `_emitIRInnerJs`, so arming only the
;; JS switch left them silently JS-served while the S8 gate stayed green.
;; Now both JS twins are arm-gated; these .vs fns carry the logic so the
;; gate stays green WITH every emitter armed.

;; vs-emit-meta-val — the value-KIND dispatch of emitMetaMap (ir.js).
;; true/false/int build their literal node directly; everything else is
;; the String(v) intern node. (Parity: same kinds, same order.)
(defn vs-emit-meta-val [v]
  (cond
    (= v true)     (__vs-irLitTrue)
    (= v false)    (__vs-irLitFalse)
    (__vs-isInt v) (__vs-irLitInt v)
    :else          (__vs-metaStrNode v)))

;; vs-emit-meta-map — emitMetaMap de-delegated. Host primitive yields the
;; line/col-filtered {k,v} entries; the .vs body builds the kw-key vec +
;; the value vec (recursing per value through vs-emit-meta-val) and wraps
;; them in an IRMap. Empty meta → nil (parity with `keys.length === 0`).
(defn vs--meta-key-of [e] (__vs-metaKey (.-k e)))
(defn vs--meta-val-of [e] (vs-emit-meta-val (.-v e)))
(defn vs-emit-meta-map [meta]
  (let [entries (__vs-metaEntries meta)]
    (if (= (.-length entries) 0)
      nil
      (__vs-irMapCreate
        (ir-refs-vec (__vs-arrMap entries (fn [e] (vs--meta-key-of e))))
        (ir-refs-vec (__vs-arrMap entries (fn [e] (vs--meta-val-of e))))))))

;; vs-encode-quoted-form — encodeQuotedForm de-delegated. The cond
;; dispatch + the .map recursion over collection items run in .vs; host
;; primitives do the type-inspection (qIsNumber / qIsBigint / qIsArray /
;; …) and the JSON-safe marker construction (qNumMarker / qBigintMarker /
;; qFloatMarker / qCollWrap). The .vs op recurses through ITSELF for the
;; collection-item case, exactly as encodeQuotedForm's `form.map(...)`.
;;
;; THE MAP IS `__vs-arrMap`, NOT INTEROP `.map` — measured, not stylistic.
;; encodeQuotedForm's `form.map(...)` was Array.prototype.map: POSITIONAL and
;; blind to the form's `_type` tag. Interop `.map` is not — over a form tagged
;; `_type='map'` it dispatches to the collection map, which iterates the flat
;; k/v array AS a hash-map, finds no entries, and returns an EMPTY slab accum
;; HANDLE (Ref). Two failures fall out of that one substitution, and quoted
;; VECTORS/LISTS show neither (they stay JS arrays, so they took the
;; Array.prototype leg all along):
;;   1. OOM — irQuoteFromEncodedAbi JSON.stringify's the wrapper, so the Ref
;;      is walked Ref -> BlockAddr -> page descriptor (1 MB page, pageCID
;;      bytes, …) into a multi-GB string. `(def x '{:a 1})` alone aborts node
;;      rc=134; it is what killed the AOT floor on transpile.vs at form 45
;;      (`bin-arith-ops`, transpile.vs:1100) after ~5 GB.
;;   2. SILENT DATA LOSS — materializing that Ref yields `{"t":"m","i":[]}`,
;;      i.e. every quoted map compiles to an EMPTY map. The OOM was the only
;;      thing making this loud.
;; pMap (form_runtime.js:173) is the polymorphic form `.map` — Array.prototype
;; leg for a JS-array form, positional formCount/formNth walk for a slab form —
;; and `__vs-arrMap` is its already-registered bridge (form_runtime.js:283),
;; the same vocabulary analyzer.vs uses for `__vs-arrEvery`. No new bridge.
;; Pinned by test/v_ir_quoted_map_encode_test.mjs.
;; The encoded JS-safe form is stringified+interned+wrapped by the quote
;; arm's __vs-irQuoteFromEncoded.
(defn vs-encode-quoted-form [form]
  (cond
    (__vs-qNilish form)        nil
    (js-number? form)      (if (__vs-qFinite form) form (__vs-qNumMarker form))
    (__vs-qIsBigint form)      (__vs-qBigintMarker form)
    (__vs-qIsTaggedFloat form) (__vs-qFloatMarker form)
    (__vs-qNotObject form)     form
    (__vs-qIsKwOrSym form)     form
    (__vs-qIsArray form)       (quote-coll-wrap (__vs-qCollTag form)
                                 (__vs-arrMap form (fn [x] (vs-encode-quoted-form x))))
    :else                      form))

;; ── per-op emitters (one (defn) per ir.js emit* fn) ──────────────────
;;
;; Each is the .vs port of one _emitIRInnerJs arm / emitX helper. The
;; dispatch (vs-emit-ir-inner) wraps every result in vs-ir-node (the
;; source-pos recorder) — exactly as emitIR does. Ref-child recursion
;; goes through vs-emit-ir-inner; array children through vs-emit-children;
;; flat bindings / catch vectors through vs-emit-bindings / vs-emit-catches.
;; Construction + intern ride the kernel/host primitives. Forward refs to
;; vs-emit-ir-inner resolve within the namespace (same as vs-emit-children).

;; ref-only ops
(defn vs-emit-if [analyzed]
  (__vs-irIfCreate (vs-emit-ir-inner (.-test analyzed))
                   (vs-emit-ir-inner (.-then analyzed))
                   (vs-emit-ir-inner (.-else analyzed))))

(defn vs-emit-throw [analyzed]
  (__vs-irThrowCreate (vs-emit-ir-inner (.-expr analyzed))))

(defn vs-emit-set-bang [analyzed]
  (__vs-irSetBangCreate (vs-emit-ir-inner (.-target analyzed))
                        (vs-emit-ir-inner (.-val analyzed))))

(defn vs-emit-js-await [analyzed]
  (__vs-irJsAwaitCreate (vs-emit-ir-inner (.-expr analyzed))))

;; array-child ops
(defn vs-emit-do [analyzed]
  (__vs-irDoCreate (vs-emit-children (.-forms analyzed))))

(defn vs-emit-recur [analyzed]
  (__vs-irRecurCreate (vs-emit-children (.-args analyzed))))

(defn vs-emit-vector [analyzed]
  (__vs-irVectorCreate (vs-emit-children (.-items analyzed))))

(defn vs-emit-set [analyzed]
  (__vs-irSetCreate (vs-emit-children (.-items analyzed))))

(defn vs-emit-call [analyzed]
  (__vs-irCallCreate (vs-emit-ir-inner (.-fn analyzed))
                     (vs-emit-children (.-args analyzed))))

(defn vs-emit-map [analyzed]
  (__vs-irMapCreate (vs-emit-children (.-keys analyzed))
                    (vs-emit-children (.-vals analyzed))))

;; intern-dependent ops
(defn vs-emit-ns [analyzed]
  (__vs-irNsCreate (__vs-intern (.-name analyzed))))

(defn vs-emit-js-var [analyzed]
  (__vs-irSymRefCreate (intern-js-var (.-name analyzed))))

(defn vs-emit-new [analyzed]
  (__vs-irNewCreate (__vs-intern (.-class analyzed))
                    (vs-emit-children (.-args analyzed))))

(defn vs-emit-interop-prop [analyzed]
  (__vs-irInteropCreate 1
                        (vs-emit-ir-inner (.-target analyzed))
                        (intern-prop (.-prop analyzed))
                        nil))

(defn vs-emit-interop [analyzed]
  (__vs-irInteropCreate 0
                        (vs-emit-ir-inner (.-target analyzed))
                        (intern-method (.-method analyzed))
                        (vs-emit-children (.-args analyzed))))

(defn vs-emit-js-star [analyzed]
  (__vs-irJsStarCreate (__vs-irJsStarTemplate (.-template analyzed))
                       (vs-emit-children (.-args analyzed))))

;; structural ops
(defn vs-emit-def [analyzed]
  (__vs-irDefCreate (.-nameId analyzed)
                    (vs-emit-ir-inner (.-init analyzed))
                    (if (.-meta analyzed)
                      (vs-emit-meta-map (.-meta analyzed))
                      nil)))

(defn vs-emit-let [analyzed]
  (__vs-irLetCreate (vs-emit-bindings (.-bindings analyzed))
                    (vs-emit-ir-inner (.-body analyzed))))

(defn vs-emit-letfn [analyzed]
  (__vs-irLetfnCreate (vs-emit-bindings (.-bindings analyzed))
                      (vs-emit-ir-inner (.-body analyzed))))

(defn vs-emit-try [analyzed]
  (__vs-irTryCreate (vs-emit-ir-inner (.-body analyzed))
                    (vs-emit-catches (.-catches analyzed))
                    (if (.-finally analyzed)
                      (vs-emit-ir-inner (.-finally analyzed))
                      nil)))

;; loop: let-shaped bindings + body, plus an optional ^{:budget N}.
(defn vs-emit-loop [analyzed]
  (__vs-irLoopCreate (vs-emit-bindings (.-bindings analyzed))
                     (vs-emit-ir-inner (.-body analyzed))
                     (.-budget analyzed)))

;; quote: encoded by vs-encode-quoted-form, then stringify+intern+wrap.
;; B0 SCOPED-quote fix: decode the quoted datum at ENTRY (__vs-toJsForm —
;; the ir_host wire exposure over form_runtime's slab decode; identity for
;; non-slab forms, so the JS-array leg is byte-inert). A raw slab FORM
;; offset is a bare integer: without this decode it falls into the
;; encoder's qIsNumber/qNotObject scalar arms and the quoted data encodes
;; as the OFFSET (the ir_boundary SCOPED reds). The encode entry is the one
;; sound decode point — past it, a legit quoted int and a form offset are
;; indistinguishable (the litKind/irLitEmpty entry-decode precedent,
;; ir_host.vs).
(defn vs-emit-quote [analyzed]
  (__vs-irQuoteFromEncoded (vs-encode-quoted-form (__vs-toJsForm (.-form analyzed)))))

;; ── dispatch: route each :op to its named .vs emitter ────────────────
(defn vs-emit-ir-inner [analyzed]
  ;; F3: a raw anode OFFSET child (a plain special-form node — try/catch —
  ;; wraps anode children as numbers) gets the lazy view before the op
  ;; read; the vs1 wasm emit read offsets natively and never hit this.
  (let [analyzed (if (__vs-isNumber analyzed) (__vs-anodeViewOf analyzed) analyzed)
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
      ;; IR-DELETE step 1 (2026-07-04): the cond above covers ALL 27
      ;; analyzer ops the JS op switch handles (verified case-by-case
      ;; against ir.js's switch), so the ONLY input that reaches :else is
      ;; an UNKNOWN op — which the JS arm answers with its switch's
      ;; default case:
      ;;   throw new Error(`emitIR: unknown op "${analyzed.op}"`)
      ;; Ported here byte-identically (the runtime's ex-info is
      ;; `new Error(msg)`, so e.message matches the JS template exactly;
      ;; parity by execution: test/v_ir_delete_step1_parity_probe.mjs).
      ;; The former JS-dispatch delegation — ir.vs's ONE runtime
      ;; delegation back into the JS IR-build algorithm — is RETIRED
      ;; (.vs-retired-surfaces); the .vs spine carries dispatch +
      ;; recursion + the error path alone.
      :else (throw (ex-info (str "emitIR: unknown op \"" op "\"") nil)))))

;; ═══════════════════════════════════════════════════════════════════
;; SUPPORT SURFACE — the non-emitter ir.js fns ported into ir.vs.
;;
;; Construction (eve-vec), inspection (ir-get / ir-nth / type-name /
;; fn-zone / loop-budget), float bit-casts, the slab-backed intern table,
;; the source-position side table, type-registry init/check, and the
;; content-addressed hash. The control flow lives in .vs; the irreducible
;; host bits (RAW eve spread, V.typeOf/isRef/Ref, typed-array casts,
;; td.get, the intern Maps + runtime atom, createHasher) ride host
;; primitives — the same thin-wrapper discipline core.vs uses for its own
;; irreducible surface (vs-type-of -> __vs-typeOf). Production keeps the
;; JS twins (these are not wired as the production entry; compileNamespace
;; stays JS through the Phase-3 bootstrap fixed point — inventory §2c).
;; ═══════════════════════════════════════════════════════════════════

;; ── construction (RAW eve ctors — the load-bearing knc hazard) ──
(defn vs-eve-vec [items] (__vs-eveVectorRawArr items))
(defn vs-eve-map [kvs]   (__vs-eveHashMapRawArr kvs))
(defn vs-ir-vec [refs]   (vs-eve-vec refs))

;; ── inspection ──
(defn vs-ir-count [vec] (count vec))

;; irNth: nth, then null/undefined -> nil, Ref pass-through, positive
;; numeric offset -> wrap in a Ref, else nil. (ir.js:irNth.)
(defn vs-ir-nth [vec i]
  (let [val (nth vec i)]
    (cond
      (nil? val)        nil
      (__vs-isRef val)  val
      (__vs-posInt val) (__vs-mkRef val)
      :else             nil)))

(defn vs-ir-types [] (__vs-irTypesRegistry))

;; findTypeDef: match in the IR registry first, else V.lookupType.
(defn vs-find-type-def [type-id]
  (let [td (__vs-irTdFind type-id)]
    (if td td (__vs-lookupType type-id))))

;; irGet: isRef guard -> typeOf -> registry match -> td.get(node, field).
(defn vs-ir-get [node field]
  (if (__vs-isRef node)
    (let [td (__vs-irTdFind (__vs-typeOf node))]
      (if td (__vs-tdGet td node field) nil))
    nil))

;; irTypeName: isRef guard -> typeOf -> registry name.
(defn vs-ir-type-name [node]
  (if (__vs-isRef node)
    (__vs-irTypeNameByType (__vs-typeOf node))
    nil))

;; irFnZone: only IRFn nodes carry a zone; read it off the meta map.
(defn vs-ir-fn-zone [node]
  (if (__vs-isRef node)
    (if (= (__vs-typeOf node) (__vs-irFnTypeId))
      (let [meta (__vs-irFnGetMeta node)]
        (if (__vs-isRef meta)
          (let [zone (get meta "zone")]
            (if (__vs-isString zone) zone nil))
          nil))
      nil)
    nil))

;; irLoopBudget: the ^{:budget N} side value carried on the IRLoop node.
(defn vs-ir-loop-budget [node]
  (if node (__vs-loopBudget node) nil))

;; ── float bit-casts (irreducible — thin wrappers, core.vs pattern) ──
(defn vs-float64-to-int32-pair [f]  (__vs-f64ToI32Pair f))
(defn vs-int32-pair-to-float64 [lo hi] (__vs-i32PairToF64 lo hi))
(defn vs-float-to-int32 [f] (__vs-floatToI32 f))
(defn vs-int32-to-float [i] (__vs-i32ToFloat i))

;; ── intern table (slab-backed; the JS Maps + runtime atom are state) ──
(defn vs-seed-string-id [] (__vs-seedStringId))

;; ── defined? (ir_host.js:730) — PORTED. The step-4a §2 tranche's first
;; landing, and the reason it could not land before was mechanical, not
;; semantic: `ir.vs` is the only sha-coupled `.vs` file in the tree, so any
;; edit reddened `check-boot-artifact-provenance` while the clearing leg
;; (`node scripts/gen-ir-boot-artifact.mjs`) was dead. Both of that leg's
;; `vs.jit` blockers were fixed at their producers 2026-07-27 (CLOSING §2), the
;; leg is rc 0 bare, and the pre-commit hook now enforces the edit+regen
;; PAIRING rather than a freeze. So the derivation below — scripted and
;; R3-verified in the P24-26 step-4a §2 phase-two entry, deliberately unapplied
;; there — applies verbatim.
;;
;; HOST BODY: `runtime.defined = (v) => v !== undefined && v !== null`, whose
;; own comment states the contract — "nil-aware: a Map-miss crosses back from
;; vs1 as nil, not undefined". 200 MEASURED crossings, 2 caller pairs, `u.f1`
;; (P24-26 step-4a §2 phase-one work-list). It is the highest-crossing residual
;; `vs.ir` name whose body carries no host coupling at all: no `irT.*.create`,
;; no JS Map/Set state, no kernel ctx handle, no host-private helper.
;;
;; THE CROSSING IS REMOVED, NOT MOVED — the whole bar for this tranche. Both
;; call sites are in THIS file (`vs-intern-string` below, `vs-lookup-string`
;; after it), so the port converts a host crossing into a direct sibling call,
;; not merely an armable member. `__vs-qNilish` is `(x) => x == null` — the
;; exact host semantics, undefined AND nil in one test — and it is POSITIVELY
;; GROUNDED BOTH WAYS: a grounded-intrinsic arm (`jit_host.js:2645`) and a
;; member of `W6_BOOL_OPS` (`:5846`), i.e. the two arm families the phase-one
;; entry says to check instead of the `jit.vs` rope table. This file already
;; calls it at `vs-emit-literal` and `vs-hash-node-fields`, so the spelling is
;; proven in-frame, not assumed; it is absent from the residual, i.e. it does
;; not cross.
;;
;; REJECTED ALTERNATIVES, each MEASURED, each because it MOVES the crossing:
;;   `nil?`  — itself a `u.f1` callee at 38,040 crossings, and NO-BODY-FOUND
;;             (bare; vs1 exports zero bare-name fns, so no defn can serve it).
;;   `not`   — 13,849 crossings; its `W6_BOOL_OPS` membership does not cover
;;             every shape (measured), so it is not a free spelling either.
;;   `some?` — no call site in any `.vs` source in the tree, so it carries no
;;             evidence of being served; adopting it would be a guess.
;; `(if … false true)` adds no second name to the callee vocabulary, which is
;; why the spelling is the `if` and not `(not (__vs-qNilish v))`.
;;
;; INERT UNTIL THE vs1 REGEN, stated so the surface count is not misread: the
;; committed `vs1.wasm` still host-calls `vs.ir/defined?`, so hostless
;; `u:22` does not move in this commit and cannot. The step-3 collation cashes
;; it. What DOES move in this commit is `ir_boot_artifact.mjs`, regenerated in
;; the same commit per the hook.
(defn defined? [v] (if (__vs-qNilish v) false true))

;; ── tranche 1 (ir_host.js:840 / :772 / :773) — the same shape as
;; `defined?` above, and landed on the same terms. Round 2 reported these
;; three rows as breaking the `ir.vs` self-compile; the bisect at `ccc53cde`
;; EXECUTED that claim and it did not survive — all three compile together in
;; one tree, rc 0, and the real wall was the regen writing dynamic-band
;; intern-id fallbacks in place of every symbolic name. That producer is fixed
;; (the pre-emit intern-reverse flush, `vlj_precompile.js`), so the pairing the
;; hook enforces is satisfiable again and the rows land here.
;;
;; SPELLING, grounded both ways (the bar the `defined?` header sets):
;; `__vs-qNilish` and `__vs-isBoolean` are BOTH grounded-intrinsic resolver
;; arms (jit_host.js:2626-2627) AND `W6_BOOL_OPS` members (:5766-5767), i.e.
;; the two arm families that make a spelling free rather than a new crossing.
;; `eve-coll-type?` references NO host name at all — the type-ids are
;; decimal literals, matching the `(= type-id 18)` / `(= type-id 237)`
;; convention already used by `vs-hash-eve-collection` below.
;;
;; INERT UNTIL THE vs1 REGEN, measured this round rather than assumed:
;; `vs1.manifest.json` `calleeNames` carries `vs.ir/not-nil?`,
;; `vs.ir/bool?` and `vs.ir/eve-coll-type?`, and `_uniResolve`
;; (jit_host.js:2560-2600) resolves each by stripping to the bare name and
;; reading `ctx.hostFns.<bare>` — it never consults `$ns`, so a `.vs` defn
;; CANNOT serve a baked host-call. None of the three has a grounded-intrinsic
;; `case '__vs-<name>':` arm either (0 of 3). So the JS twins stay live and
;; load-bearing for leg 0 until the vs1 pair regen re-bakes this file; deleting
;; one now reddens `check-artifact-staleness`. What moves in this commit is
;; `ir_boot_artifact.mjs`, regenerated per the hook — the ratchet holds.
(defn not-nil? [v] (if (__vs-qNilish v) false true))
(defn bool? [v] (__vs-isBoolean v))
(defn eve-coll-type? [t]
  (or (= t 18) (= t 237) (= t 238) (= t 19)))   ;; 0x12 0xED 0xEE 0x13

;; ── tranche 2, and the ONLY member of the next inventory group that clears
;; the bar (ir_host.js:775). Same class as `eve-coll-type?` above: ZERO
;; host names, so it removes a crossing instead of moving one. The kind
;; literals are the `ir_host.js:62-71` LIT_* constants read verbatim —
;; STRING 4, KW 5, REGEX 7, NUMSTR 8, BIGINT 9 — and they match the jit.vs
;; arm's own inline (`_k===4||_k===5||_k===7||_k===9||_k===8`, jit.vs:2049).
;;
;; The `and`-chain is value-exact here rather than merely truthy-exact: the
;; sole caller passes `is-lit` = `(= (.-name td) "IRLiteral")`
;; (vs-hash-node-fields), a strict boolean from `=`, so the JS `&&`'s
;; return-the-falsy-operand behaviour and Clojure's coincide on every
;; reachable input. Verified over the general matrix anyway.
;;
;; THE REST OF THAT GROUP IS BLOCKED, and the blocker is named rather than
;; worked around: `isInt` `posInt` `posIntInteger` `isNumber` `irOff` all
;; need a `typeof x === 'number'` test, and NO such predicate is grounded
;; both ways — it is absent from `W6_BOOL_OPS` (jit_host.js:5766-5769) and
;; has no grounded-intrinsic resolver arm (:2620-2660; `isNaN`/`qFinite`
;; are there, number-ness is not). The only `typeof _v==='number'` in the
;; whole `.vs` corpus sits INSIDE the jit.vs arms for these five names
;; (:2013-2031) — they exist because the predicate is otherwise
;; inexpressible. Spelling them via `js-number?` would host-call an
;; unported `ir_host.js` member instead, i.e. MOVE the crossing — the exact
;; rejection the `defined?` header applies to `nil?` / `not` / `some?`.
;; `pos?`/`zero?`/`neg?` are grounded but cover only the comparison half.
;; `orZero` is blocked separately: `(v) => (v || 0)` is JS-falsy-based and
;; diverges from `(if v v 0)` on "" and NaN, with no grounded falsy test.
(defn lit-intern-value? [is-lit fname kind]
  (and is-lit
       (= fname "value")
       (or (= kind 4) (= kind 5) (= kind 7) (= kind 8) (= kind 9))))

;; internString: warm-seed, O(1) reverse-cache dedup, else allocate +
;; write-through. The dedup/alloc decision is .vs; the Map/slab ops are
;; the host state edge. (ir.js:internString.)
(defn vs-intern-string [s]
  (vs-seed-string-id)
  (let [existing (__vs-stringRevGet s)]
    (if (defined? existing)
      existing
      (__vs-internStringAlloc s))))

;; lookupString: local hot cache, else slab fallback.
(defn vs-lookup-string [id]
  (let [local (__vs-stringLocalGet id)]
    (if (defined? local)
      local
      (__vs-stringSlabGet id))))

(defn vs-reset-string-table [] (__vs-stringTableReset))

;; ── intern-field registry (Target B / B5 — grounded, hostless) ──
;; ir.js `_internFieldsByType` maps an IR type-name to the SET of its
;; intern-ID fields (fields hashed by RESOLVED NAME, not raw id, for
;; cross-resetGlobalTable stability). Every such set is a SINGLETON
;; (ir.js:1375-1382), so the grounded form returns the single field
;; NAME (or nil) instead of a Set: a pure string-cond that emits
;; IMPORT-FREE wasm — no __vs-* host leaf, no host-call (verified: the
;; fn module's import set is empty). This RETIRES the host leaves
;; runtime['__vs_internFieldsFor'] + runtime['__vs_internFieldHas']
;; (ir.js); the membership the hash walk needs is value-identical
;; (singleton set ⇒ `set.has(f)` ≡ `(= sole-elem f)`).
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

;; ── source-map side table (js-state edge — inventory C.7) ──
;; recordIRPos de-delegated: the loc/off guards run in .vs (matching ir.js
;; _recordIRPos); the irreducible edges are the IR-node slab-offset read
;; (__vs-irOff), the module-state source file (__vs-currentSourceFile), and
;; the Map.set (__vs-srcPosSet). No JS-logic bridge — the control flow is here.
(defn vs-record-ir-pos [analyzed ir-node]
  (let [loc (.-loc analyzed)]
    (if (and loc (not-nil? ir-node))
      (let [off (__vs-irOff ir-node)]
        (if (and (not-nil? off) (not= off 0))
          (__vs-srcPosSet off (.-line loc) (.-col loc) (__vs-currentSourceFile)
                          (.-structPath analyzed) (.-defName analyzed))
          nil))
      nil)))
(defn vs-get-ir-source-positions [] (__vs-srcPositions))
(defn vs-clear-ir-source-positions [] (__vs-srcClear))

;; ── type registry: init + init-check (bootstrap-bound — wrappers) ──
(defn vs-t [] (__vs-irT))
(defn vs-init-ir [] (__vs-initIR))

;; ── content-addressed hash (irSha + the tree walk) ──
;; irSha hashes an IR node's logical content: type-id byte + fields,
;; recursing on ref children. Intern-id fields hash by RESOLVED NAME (not
;; raw id) so same-source compiles match across resetGlobalTable. The
;; walk (hash-node / hash-eve-collection / hash-scalar / hash-field) lives
;; in .vs; the hasher ops, byte-packing, and the intern-name resolve are
;; host primitives. (ir.js irSha/hashNode/hashEveCollection/hashScalar.)

;; WAVE 8 lane Ii unit 1 — the walk now THREADS the buffer. Every
;; vs-hash-* fn takes the buffer and RETURNS it (the accumulator's push
;; returns the accumulator, and on the wasm legs a kernel transient-vec
;; conj may hand back a new root, so a discarded return would lose
;; bytes). The byte stream each arm feeds is unchanged, arm for arm.
(defn vs-hash-scalar [hash val]
  (cond
    (nil? val)          (ir-hashbuf-u8 hash 0)
    (__vs-isNumber val) (ir-hashbuf-f64 hash val)
    (__vs-isString val) (ir-hashbuf-str hash val)
    (bool? val)   (ir-hashbuf-u8 hash (if val 1 0))
    :else               (ir-hashbuf-str hash (__vs-strFull val))))

;; i32 → 4 little-endian bytes fed to the hasher. GROUNDED (Target B / B5):
;; replaces the __vs_hashI32 host leaf (ir.js `setInt32(0, v||0, true); update`)
;; with native i32 arithmetic + the sanctioned per-byte hasher feed __vs-hashU8
;; (the embedder's incremental-hash handle — B5 §carve-outs). The app-semantic
;; LE marshaling is now native i32.and / i32.shr_u; no __vs_hashI32 leg
;; remains. The byte sequence is byte-identical to setInt32(0, v||0, true)
;; across the full i32 range, so the digest is unchanged (R1, by execution).
;; (or v 0) matches the JS `v||0` nil→0 guard at the int32-field call site.
(defn vs-hash-i32 [hash v]
  (let [x (or v 0)]
    (ir-hashbuf-u8
      (ir-hashbuf-u8
        (ir-hashbuf-u8
          (ir-hashbuf-u8 hash (bit-and x 255))
          (bit-and (unsigned-bit-shift-right x 8) 255))
        (bit-and (unsigned-bit-shift-right x 16) 255))
      (bit-and (unsigned-bit-shift-right x 24) 255))))

;; one field of a built IR node: int32 (intern-name-resolved or raw) or
;; ref (0 byte for nil, else 1 byte + recurse).
(defn vs-hash-field [hash node td field is-literal kind intern-field]
  (let [fname (.-name field)]
    (cond
      (= (.-type field) "int32")
        (if (or (lit-intern-value? is-literal fname kind)
                (vs-intern-field-has intern-field fname))
          ;; intern-id field: hash by RESOLVED NAME (stable across
          ;; resetGlobalTable). The resolve/fallback control flow is .vs
          ;; (vs-lookup-string in-frame, then the intern reverse-lookup),
          ;; so the JS lookupString arm can be forced off (S8). Matches
          ;; ir.js `lookupString(id) || unintern(id) || ''`.
          (ir-hashbuf-str hash
            (let [id (__vs-i32 (__vs-tdGet td node fname))]
              (or (vs-lookup-string id) (__vs-unintern id) "")))
          (vs-hash-i32 hash (__vs-tdGet td node fname)))
      (= (.-type field) "ref")
        (let [child (__vs-tdGet td node fname)]
          (if (__vs-qNilish child)
            (ir-hashbuf-u8 hash 0)
            (vs-hash-node (ir-hashbuf-u8 hash 1) child)))
      :else hash)))

;; the declared-field walk. The interop `.map` it replaced discarded the
;; per-field result, which was correct only while the buffer was a
;; mutated handle; the indexed loop threads it.
(defn vs-hash-node-fields [hash node td]
  (let [is-literal (= (.-name td) "IRLiteral")
        kind (if is-literal (__vs-i32 (__vs-tdGet td node "kind")) -1)
        intern-field (vs-intern-fields-for (.-name td))
        fields (.-fields td)
        n (.-length fields)]
    (loop [i 0 acc hash]
      (if (< i n)
        (recur (+ i 1)
               (vs-hash-field acc node td (aget fields i) is-literal kind intern-field))
        acc))))

;; one item of a 0x12 eve vector: Ref child / numeric-offset-that-wraps-
;; to-a-known-IR-type / plain scalar (matches hashEveCollection's arms).
(defn vs-hash-vec-item [hash item]
  (cond
    (__vs-isRef item) (vs-hash-node (ir-hashbuf-u8 hash 1) item)
    (__vs-posIntInteger item)
      (let [wrapped (__vs-mkRef item)
            child-type (__vs-typeOf wrapped)]
        ;; child-type "known" ⇔ it resolves to a registered IR typedef.
        ;; Use the in-frame .vs vs-find-type-def (not the JS __vs-childTypeKnown
        ;; bridge) so the walk never re-enters the armed JS findTypeDef (S8).
        (if (vs-find-type-def child-type)
          (vs-hash-node (ir-hashbuf-u8 hash 1) wrapped)
          (vs-hash-scalar (ir-hashbuf-u8 hash 0) item)))
    :else (vs-hash-scalar (ir-hashbuf-u8 hash 0) item)))

(defn vs-hash-vec-items [hash ref n i]
  (if (< i n)
    (recur (vs-hash-vec-item hash (nth ref i)) ref n (+ i 1))
    hash))

(defn vs-hash-map-entry [hash entry]
  (let [h1 (vs-hash-scalar hash (first entry))
        v (nth entry 1)]
    (if (__vs-isRef v)
      (vs-hash-node (ir-hashbuf-u8 h1 1) v)
      (vs-hash-scalar (ir-hashbuf-u8 h1 0) v))))

(defn vs-hash-map-entries [hash s]
  (if s
    (recur (vs-hash-map-entry hash (first s)) (next s))
    hash))

(defn vs-hash-eve-collection [hash ref]
  (let [type-id (__vs-typeOf ref)
        h1 (ir-hashbuf-u8 hash (__vs-orZero type-id))]
    (cond
      (= type-id 18)  (let [n (count ref)]   ;; 0x12 — eve vector
                        (vs-hash-vec-items (vs-hash-i32 h1 n) ref n 0))
      (= type-id 237) (vs-hash-map-entries   ;; 0xED — eve map
                        (ir-hashbuf-u8 h1 237) (seq ref))
      :else h1)))

(defn vs-hash-node [hash node]
  (let [type-id (__vs-typeOf node)]
    (cond
      (nil? type-id)               (vs-hash-scalar hash node)
      (eve-coll-type? type-id) (vs-hash-eve-collection hash node)
      :else (let [h1 (ir-hashbuf-u8 hash type-id)
                  td (vs-find-type-def type-id)]
              (if td (vs-hash-node-fields h1 node td) h1)))))

;; WAVE 8 lane Ii unit 1: ONE walk. The retired two-pass shape (a
;; cap=-1 MEASURE buffer whose byte count pre-sized a real kernel
;; STRING_LEAF, then the same walk again) existed only because the
;; kernel buffer needed its capacity up front; the native accumulator
;; grows, so the measure pass and the capacity both go. Same walk, same
;; bytes, same digest — now with half the traversals.
(defn vs-ir-sha [node]
  (if (__vs-isRef node)
    (ir-sha-hex (vs-hash-node (ir-hashbuf-new -1) node))
    nil))

;; ══ Z4 MAP-RESULT CONSUMERS — the in-module slab-vec legs ═══════════════
;;
;; CLOSING §3 flip map (2026-09-01), the `u.m1 mc mn` row: the bake's
;; `--z4-map-remove` REFUSES rc 1 while these five names (plus
;; vs.analyzer/__vs-jsConcat) have no in-module owner — the grounding
;; test is `vs1Export.has(nm)` (p23-bake-boot.mjs UNGROUNDED_CONSUMERS).
;; An armed u.m1/mc/mn map arm returns a kernel SLAB VEC; the host legs
;; these names fetch were built for the JS handle `_mapArrRaw` returns,
;; so removing the imports without in-module owners routes a vec into a
;; handle-shaped JS leg — a silently wrong value where there is a loud
;; wall today. These defns are those owners, per the P24-26 step-4a
;; instruction ("take u.m1/mc/mn on the SAME regen where the map-result
;; consumers get their slab-vec legs — one landing") and the 2026-09-01
;; Q1 ruling (no kept-import table; in-module owners for every name).
;;
;; INERT-UNTIL-REGEN, twice over (stated so nobody reads this region as
;; a count movement at this tip):
;;   * LIVE leg: every existing call site of these names is intercepted
;;     at emit time by the jit.vs name-keyed arms (_emit-ir-pred-lit's
;;     `$.…Abi(` rows) — the emitter keys on the resolved FULL name,
;;     defn or no defn — so the live compiler keeps routing to the
;;     ir_host bodies byte-for-byte. These members are live dead code; a
;;     body that fetches a name with no live registration under the
;;     vs.ir spelling (`__vs-makeList` below) throws loudly IF ever
;;     invoked directly, never guesses.
;;   * WASM leg: the defns become vs1 members (exports) only at a pair
;;     regen; the bake's F1c member dispatch then grounds the fetched
;;     sites name→funcidx and `--z4-map-remove`'s refusal lifts. Until
;;     the keystone regen the committed pair carries neither — exactly
;;     the "one landing" the ledger instruction demands.
;;
;; VOCABULARY RULE (each row measured, this lane): bodies use only
;;   * core-native lowering (loop/if/arith, `nil?`, truthiness — u.tr
;;     is z4-resolved in-module),
;;   * runtime-global bridges that intern BARE and carry program-runtime.wat arms:
;;     `__vs-formCount` 'fc' / `__vs-formNth` 'fnth' (both accept a
;;     FORM block or a kernel T_VEC; live they are pCount/pNth, which
;;     `__vs-frResolveAccum` first),
;;   * the core-vocab accumulator pair reader-accum-new/-push (w5 arms
;;     → k.vc/k.vj native; live CORE_IMPLS),
;;   * the IR node-ctor arm family (`__vs-irLocalCreate` … — live
;;     `$.irNode`, wasm k.acN — both emitter-intercepted, never
;;     fetched),
;;   * `vs.reader/form-list-of` — the accumulator→'list'-form consume
;;     boundary as a NAMED reader member (qualified cross-ns member
;;     call, the jit_wasm.vs `vs.jit.wasm-builder/*` precedent). Its
;;     body is the reader's own `__vs-makeList` spelling — live the
;;     reader host wiring, hostless the f1 `ml` WAT arm (form_from_vec
;;     over a T_VEC, 'list' typekey). Chosen over a vs.ir-spelled
;;     `__vs-makeList` fetch because the ir boot-artifact generator's
;;     symres gate refuses a `__vs-` read with no live mirror row
;;     (measured 2026-09-01), and minting a FACADE_SEAMS row is
;;     forbidden growth; a member read resolves whenever the reader
;;     wire is up (production boots reader before ir), the exact
;;     cross-ns pattern the committed ir_host artifact already ships
;;     (`vs.core-host/*` reads),
;;   * fetched names ALREADY interned from this file (`__vs-irFnCreate`)
;;     — zero surface growth; hostless they stay the same loud
;;     kept-import wall until their own rows ground, and these bodies
;;     inherit that wall at exactly today's sites,
;;   * `(throw (ex-info …))` — the ported unknown-op wall idiom (the
;;     :else arm above) — for constructions that have NO slab
;;     vocabulary yet. Loud wall over silent guess (the Z4 domain-guard
;;     rule; the Z3-e fence).

;; ir-refs-vec — the children-list constructor. Slab leg: the input is
;; the armed map's kernel T_VEC of node refs (raw offsets); the
;; children rep every native reader uses (count@+16, slots@+24 — the
;; `ir-call-argc` loads, the k.acN RAW children slot) is the 'list'
;; FORM block, and form_from_vec over a T_VEC is exactly the f1 `ml`
;; body ($uzp is identity on a positive non-box, so the vec root passes
;; through untouched) — reached through the named reader member (see
;; the vocabulary rule above). Slots are stored VERBATIM — including a
;; NIL block where the JS leg's per-element nil→0 normalization saw a
;; JS null: the slab has no null, and verbatim storage is what the map
;; arms themselves do with member results.
(defn ir-refs-vec [refs]
  (vs.reader/form-list-of refs))

;; emit-bindings-raw — interleave IRLocal(slot_i) with emittedInits_i
;; into one children list (the ir_host body's exact structure, owned
;; in-module). The loop, the accumulation, the IRLocal construction and
;; the final list build are all native (see the region vocabulary rule).
;; The ONE read with no slab vocabulary is the binding record's `.-slot`
;; — binding records are the u.mp field-map rep, whose slab story
;; belongs to the mp lane (CLOSING §5.1: u.mp is a measured-not-total
;; wall) — so hostless that interop read is the same loud kept-import
;; wall the mp sites carry today, moved zero sites. The empty-bindings
;; case is fully native (an empty 'list' FORM block, = the JS leg's
;; formListCreate([])).
(defn emit-bindings-raw [bindings emittedInits]
  (loop [i 0 acc (reader-accum-new)]
    (if (< i (__vs-formCount bindings))
      (recur (+ i 1)
             (reader-accum-push
               (reader-accum-push acc
                 (__vs-irLocalCreate (.-slot (__vs-formNth bindings i))))
               (__vs-formNth emittedInits i)))
      (ir-refs-vec acc))))

;; emit-catches-raw — the try catch-vec builder. The nil/empty arms
;; are native and exact (host: nil catches or length 0 → nil). The
;; non-empty arm needs IRCatch construction — NODE_IRCATCH 'NCAT'
;; (kernel_collections.vs) has NO row in either emitter's ctor arm family (jit.vs
;; _ir-ctor-tk / jit_wasm.vs w5-ir-ctor-callee?), and minting a fetched
;; name for it would grow the host surface (the rule-16 disease). So
;; the construction is a LOUD WALL naming its mechanism: adding the
;; NCAT ctor row to both arm families is a small additive edit to the
;; emitters — a toolchain change, so it belongs to a wave that re-emits
;; the pair anyway (the ctor family's own extension pattern, k.ac2:
;; bindSlot i32 + body child, the irDefCreate operand idiom). Until
;; then a hostless catches build traps HERE, one frame past where the
;; mp-walled site traps today — loud, never a guessed rep.
;; Bug pass unit 16 (2026-09-19): the NCAT ctor row landed in jit_wasm.vs (w5-ir-ctor-callee? +
;; the w5-emit-ir-ctor ac2 arm: bindSlot i32 + body child, the irDefCreate operand idiom), so the
;; non-empty arm is native — the same accumulator walk as emit-bindings-raw above, one
;; IRCatch per catch over its emitted body. The `.-bindSlot` read is the binding record's
;; same-rep interop read (the mp wall the sibling's `.-slot` carries). MEASURED before: every
;; hostless `try` trapped HERE (probe p02 on the carry-#18 cut; analyzer.vs carries 8).
(defn emit-catches-raw [catches emittedBodies]
  (if catches
    (if (> (__vs-formCount catches) 0)
      (loop [i 0 acc (reader-accum-new)]
        (if (< i (__vs-formCount catches))
          (recur (+ i 1)
                 (reader-accum-push acc
                   (__vs-irCatchCreate (.-bindSlot (__vs-formNth catches i))
                                       (__vs-formNth emittedBodies i))))
          (ir-refs-vec acc)))
      nil)
    nil))

;; ir-fn-multi — the multi-arity IRFn wrapper: IRFn [params body meta selfSlot variadic] =
;; [none, irVec(arityNodes), outerMeta, ss|0, 0], through the `vs.ir/__vs-irFnCreate` name
;; (already interned from this file by vs-emit-single-fn — zero fetch surface) whose arm is f1's
;; `irfncreate`; it reads ss / variadic off outerMeta: nil for a nil selfSlot, else {selfSlot ss}
;; — on this leg a STRING-keyed 'map ' record (the `vs.reader-host/makeMap` re-brand over an
;; accumulator, macros.vs's -re-tag spelling), the SAME rep the f1 `irfnmeta` arm mints for every
;; single-arity fn (wave 9 Act 1 lane I9, 2026-09-14).
;;   * params is the 0 WORD, spelled `0`, never `nil` (L-FORM62, 2026-09-26). `irfncreate` stores
;;     `uzp` of its params operand, and a `nil` operand on the linked leg is a NIL block — its own,
;;     NON-zero offset — while f1's `$masplit` reads a non-zero params word as SINGLE-arity. So no
;;     multi-arity def was split per arity under `link`: def-module-for framed the whole fn in
;;     wmulti-module-for (MEASURED: `vs.wasm.transpile/build-module-ctx`, form 62 of the five
;;     phase_w test programs, gapped at wmulti-local-bytes on the generation 22b90bc4). The old cut
;;     never met this: its member-body redirect (p23-bake-boot MEMBER_BODY_REDIRECTS) forwarded this
;;     body to f1's `irfnmulti` arm, which stores params 0 — THE LINK links this body over that
;;     redirect. `0` unboxes to that word; `(nil? params)` stays true of it for every reader.
(defn ir-fn-multi [arityNodes selfSlot]
  (if (nil? selfSlot)
    (__vs-irFnCreate 0 (ir-refs-vec arityNodes) nil)
    (__vs-irFnCreate 0 (ir-refs-vec arityNodes)
                     (vs.reader-host/makeMap
                       (reader-accum-push (reader-accum-push (reader-accum-new) "selfSlot") selfSlot)))))

;; quote-coll-wrap — the encoded-quote collection wrapper ({t: tag, i:
;; items}). The wrapper is a JSON-shaped JS object consumed by
;; __vs-irQuoteFromEncoded (JSON.stringify + intern → the NQT node);
;; NEITHER the wrapper nor that consumer has a slab rep — the whole
;; encoded-quote pipeline hostless is the quote-encode lane (native
;; JSON of slab forms). Its q-predicate producers (__vs-qIsArray /
;; __vs-qCollTag / …) are themselves ungrounded fetches, so hostless
;; execution walls BEFORE this name today; this owner walls loudly AT
;; it, naming the lane. Note the host body is also half of a stateful
;; pair (qCollTag pushes the form, qCollWrap pops it — the stale-vs1
;; recovery leg); that pairing is a host-side recovery mechanism, not
;; part of the armed-native flow, and is NOT replicated here (rule 11:
;; no module state; the recovery leg dies with the host leg).
;;
;; wave 9 Act 1 lane I9 (2026-09-14): the quote-encode lane, landed. The
;; wrapper is a STRING-keyed 'map ' record {t tag, i items} (the
;; `vs.reader-host/makeMap` re-brand over an accumulator — macros.vs's -re-tag
;; spelling; the arm layer's own JS-object rep, $mobj2 / $mgget), and the
;; consumer `__vs-irQuoteFromEncoded` is the f1 `irquotefromenc` arm: a JSON
;; serializer over that tree writing the exact bytes JSON.stringify writes on
;; the Node leg, interned and wrapped IRQuote(IRLiteral(id, LIT_STRING)). On the
;; Node leg this defn is dead code — the js-emit inlines qCollWrap at the call
;; site (ir_boot_artifact.mjs vs_encode_quoted_form: `((_t,_i)=>({t:_t,i:_i}))`).
;; Until the bake emits this body the re-cut's member-body redirect
;; (p23-bake-boot MEMBER_BODY_REDIRECTS -> program/qcollwrap) carries the same rep.
(defn quote-coll-wrap [tag items]
  (vs.reader-host/makeMap
    (reader-accum-push (reader-accum-push (reader-accum-push (reader-accum-push (reader-accum-new) "t") tag) "i") items)))

;; ---- wave-8 lane Ii ----
;;
;; UNIT 1 — THE HASH BUFFER, NATIVE (wave-8 brief §3-Ii unit 1;
;; branch claude/brave-carson-umbrpx).
;;
;; WHAT WAS HERE. `ir-hashbuf-new / -len / -u8 / -f64 / -str` and
;; `ir-sha-hex` were six BARE runtime globals mounted by
;; runtime_host.vs's `hashPairs` block (:6801-6807) with the cid
;; `host:vs.ir/<name>` — that is why the census reads them as vs.ir's
;; host callees (u.f1/u.f2, 25 live sites). Their bodies are the
;; `runtime_hashbuf_*` WAT splice inside runtime.wasm
;; (scripts/splice-p22-hasher-buffer.mjs), reached through the wasm
;; runtime handle. The buffer IS a kernel STRING_LEAF: len@+16,
;; cap@+20, payload@+24; `cap = -1` is the MEASURE mode the
;; two-pass walk used to pre-size the real buffer.
;;
;; WHY NOT `(js/kr.sha256_stream_*)`. The brief names the kernel's
;; streaming sha256 as the substrate, but reaching a kernel export from
;; a corpus body is a `js/kr.` binding, and the operator's 2026-09-08
;; ruling (wave-8 brief §0) is "No JS-leg `kr` binding, ever". There is
;; also no slab byte-block read/write vocabulary in the corpus today
;; (K2's substrate rows), so the honest arm is rule 16 (a): the digest
;; is COMPUTATION, and it is written natively here. The kernel path
;; comes back for free the day K2 lands slab byte I/O — the six names
;; are then a body swap with no call-site edit.
;;
;; THE REP — a BYTE STRING: one code unit per byte, byte b held as the
;; code unit `b + 256` (U+0100..U+01FF). Appended with `str`/`char` and
;; read back with `.charCodeAt` / `.-length`, all four ARMED on every
;; leg (u.f2 `str`, u.f1 `char`, h.c1 `charCodeAt`, h.g `length`), so
;; the port adds no host name to this module's owner line. The value is
;; immutable, so the whole `vs-hash-*` walk now THREADS the buffer
;; instead of mutating a handle; every walk fn takes it and returns it.
;;
;; THE +256 IS LOAD-BEARING, MEASURED — a raw 0..255 code unit is NOT
;; safe: the runtime's `str` treats a leading U+0001 as a two-char type
;; tag and STRIPS it.
;;   $.str("\u0001\u0000", "\u0000") -> "\u0000"      (three chars in, one out)
;;   $.str("\u0002\u0000", "\u0000") -> "\u0002\u0000\u0000"  (unaffected)
;; It cost this unit a red parity run (`ir-hashbuf-f64` of 5e-324, whose
;; low word is 1, fed 6 bytes instead of 8). U+0100..U+01FF are ordinary
;; letters: no tag, no NUL, no surrogate, and one code unit per byte, so
;; `.-length` is the byte count. Round-trip verified over 300 bytes and
;; every leading byte value.
;;
;; WHY NOT THE core-vocab ACCUMULATOR (`reader-accum-new` /
;; `-push`), which was this unit's first rep: MEASURED — an accumulator
;; can be BUILT from ir.vs but not READ back. Its consume boundary is
;; `vs.reader/form-list-of`, and each wire is its own runtime, so the
;; ir wire's `$ns` carries no `vs.reader/*`:
;;   TypeError: $.$ns.vs.reader/__vs-makeList is not a function
;;     (node --test test/v_w8ii_ir_hashbuf_native_test.mjs, 7/8 red)
;; — the same wall this file's `ir-refs-vec` already documents as "live
;; dead code" in the Z4 region below. A byte string has no consume
;; boundary at all.
;;
;; THE BYTE STREAM IS UNCHANGED, per the splice's own spec
;; (splice-p22-hasher-buffer.mjs:9-13):
;;   u8   → one raw byte (i32.store8 truncates ⇒ `bit-and 255`)
;;   f64  → 8 LITTLE-endian bytes (f64.store) = LE(lo32) then LE(hi32)
;;          of float64ToInt32Pair, which is exactly setFloat64(le) read
;;          back as two LE i32s (ir_host.vs:235)
;;   str  → the STRING_LEAF payload verbatim = the string's UTF-8 bytes
;;          (the same WTF-safe encode runtime_host.vs:234 `-rh-utf8-encode`
;;          ports from TextEncoder: a lone surrogate is U+FFFD)
;;   digest → sha256 over exactly those bytes, lowercase hex
;;            (runtime_sha256 hashes bytes[0..string_length])
;; The MEASURE pass is gone with the capacity it existed to compute: an
;; accumulator grows. One walk, same bytes, same digest.
;;
;; NO MODULE STATE (rule 11): every function below is pure over its
;; arguments; the 34 loop bindings in `-ir-sha256-hex` are the message
;; schedule window + the working variables + the chaining state, so the
;; compression allocates nothing and is safe on any worker.

(defn ir-hashbuf-new
  "A fresh byte buffer. `cap` is the retired STRING_LEAF capacity — a
   byte string grows, so it is accepted and ignored (the call sites keep
   their arity)."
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

(defn ir-hashbuf-str [buf s]
  (let [n (.-length s)]
    (loop [i 0 acc buf]
      (if (< i n)
        (let [c (.charCodeAt s i)
              pair (and (>= c 55296) (<= c 56319) (< (+ i 1) n)
                        (let [c2 (.charCodeAt s (+ i 1))]
                          (and (>= c2 56320) (<= c2 57343))))
              cp (if pair
                   (+ 65536 (+ (* (- c 55296) 1024)
                               (- (.charCodeAt s (+ i 1)) 56320)))
                   (if (and (>= c 55296) (<= c 57343)) 65533 c))]
          (recur (+ i (if pair 2 1)) (-ir-hb-cp acc cp)))
        acc))))

(defn ir-hashbuf-len [buf] (.-length buf))

;; ── sha256, native (rule 16 arm (a) — arithmetic, no host call) ───────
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

;; each byte is MASKED to 0..255 before it is shifted in (2026-09-26). `-ir-hb-byte` answers
;; `(- (.charCodeAt buf i) 256)`: where a string is UTF-16 (the retired host) that is the byte b, but on
;; the wasm leg a string is UTF-8 — `.-length` counts bytes and `.charCodeAt` answers a byte, so each
;; hash byte's char U+0100+b arrives as two bytes 0xC4..0xC7 · 0x80..0xBF and every read came back
;; NEGATIVE. OR-ing four sign-extended bytes kept only the last one: MEASURED (gen/probe31, the cut and
;; gen-1 alike) word 0 of the buffer [77 1 2 3 4] read -127, its fourth byte alone, so the digest saw
;; one byte in four. Masked here — the pure-.vs word assembler every generation links (`-ir-hb-byte`'s
;; own module calls the host and is dropped for the template's) — the digest reads every byte of the
;; stream on either representation.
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
  ;; `wide-int` row, UNIT B 2026-09-04) — and MEASURED here, a wide-int
  ;; literal in this file makes the tip's compiler return NO MODULE for
  ;; ir.vs (`[seed-vscache] js-emit returned no module for ir.vs`).
  ;; U52 (2026-09-21): y is an f64 LOCAL — `(+ x 0.0)` reads the incoming box kind-aware — and the
  ;; sign test compares against 0.0, so the hostless emit compares every test as f64. With `(< y 0)`
  ;; the emitted body took the INT literal's type: f64.load → i32.trunc_f64_s → i32.lt_s, a trap for a
  ;; round sum ≥ 2^31 (mini37: every closure CID died at program/uzp < -ir-wrap32 < -ir-sha256-hex).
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
;; w5-emit-uni-call's >6-arg arm), which was this file's one h.Y site
;; (wave 9 Act 1 lane I9, 2026-09-14).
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

;; ══ UNIT 2 — the four host bodies that are COMPUTATION plus one already
;; ══ live call, split so the computation is native (brief §3-Ii; the
;; ══ residue is `__vs-intern`, unit 4's own name, at its existing sites)
;;
;; MEASURED, per name, from the serving body in `ir_host.vs`:
;;   qIsNumber   :1122  (js-number? f)                  → the ARMED twin
;;                                                        `__vs-isNumber`
;;                                                        (u.f1) has the
;;                                                        IDENTICAL body
;;                                                        (`ir_host.vs:726`)
;;   internJsVar :761   (core-intern-js (str "js/" n))   → `str` + intern
;;   internMethod:762   (core-intern-js (str "." m))     → `str` + intern
;;   internProp  :763   (core-intern-js (str ".-" p))    → `str` + intern
;; The three intern rows keep ONE host name where they had two: the string
;; build is native, `__vs-intern` stays the single named call and is unit
;; 4's row (the slab intern table). That is rule 16's shape, not a re-home:
;; nothing moves between JS files and no seam is minted.
;;
;; STATED, because it is the honest limit of this unit: on the NODE leg
;; these four never reached the host anyway — `jit.vs` intercepts the
;; resolved names at emit time and inlines them (`jit.vs:2102` →
;; `((_f)=>typeof _f==='number')(`, `:2169/:2171/:2173` →
;; `$.intern('js/'+` / `'.'+` / `'.-'+`). The pair is where they were
;; still host imports, and the pair is what the census reads. So: the
;; NAME leaves this module's host surface now, the wasm leg binds the
;; member at whatever background regen happens, and the Node leg is
;; byte-inert. Same shape as this file's Z4 region.

(defn js-number? [f] (__vs-isNumber f))

(defn intern-js-var [name] (__vs-intern (str "js/" name)))
(defn intern-method [m]   (__vs-intern (str "." m)))
(defn intern-prop [p]     (__vs-intern (str ".-" p)))

;; ---- end wave-8 lane Ii ----
