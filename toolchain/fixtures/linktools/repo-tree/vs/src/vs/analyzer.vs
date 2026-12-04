;; analyzer.vs — Plan #25: the language-implementation analyzer port.
;;
;; STRATUM (CLAUDE.md rule 13): src/vs/analyzer.vs — the lang-impl
;; port of src/vs/analyzer.js. There is no kernel analyzer module;
;; name this layer in every commit subject anyway.
;;
;; ARCHITECTURE (Lane 0 scaffold — wave-7 fan-out):
;;   - analyzer.js keeps the public entry (`analyze`) and the
;;     special-form switch. When VS_ANALYZER_IMPL=vs and a form's
;;     `.vs` body is registered, the switch routes here; a body that
;;     returns nil signals "fall back" and the JS arm runs from the
;;     original arguments (the core.vs G6 convention).
;;   - Scope, interning, IR-node construction, macro expansion, and
;;     the type registries stay JavaScript for now: each `.vs` body
;;     calls them through `__vs-*` host bridges registered in
;;     analyzer.js's wire function. What moves here is the per-form
;;     ANALYSIS LOGIC — the dispatch, the shape checks, the
;;     recursion — exactly the ir-port Phase-C shape.
;;   - Seven append-only regions, one per fan-out lane. Append inside
;;     your own region only. Every defn takes [form scope ns opts]
;;     unless its JS counterpart differs.
;;
;; PARITY BAR: each ported form must produce output deep-equal to the
;; JS analyzer's for the same input, proven under BOTH explicit legs
;; (test/helpers/analyzer_parity.mjs). Never rely on the default leg.

(ns vs.analyzer)

;; ── Lane 0 — smoke (proves the wire end-to-end; keep first) ──────
;; Routes through the dispatch table and returns a recognizable
;; sentinel the smoke gate asserts on. Not a real analyzer body.
(defn vs-analyzer-smoke [form scope ns opts]
  :vs-analyzer-smoke-ok)

;; ══ REGION 1 — A25-1 leaves & collections ═══════════════════════
;; analyzeSymbol, analyzeVector, analyzeMap, analyzeSet, literals,
;; withLoc / location-metadata propagation.
;;
;; PORT SHAPE (mirrors ir.vs Phase C): each .vs body OWNS the analyzer
;; dispatch / shape-check / iteration logic; everything JS-coupled rides
;; a `__vs-*` host bridge registered in analyzer.js's A25-1 wire block —
;; symbol/ns/scope reads, intern, child recursion through the
;; re-entrancy-guarded `analyze`, and node construction. Constructed
;; nodes MUST be PLAIN JS objects (built by the bridges) so they
;; deep-equal the JS analyzer's output — a VS hash-map would fail the
;; parity bar. A body returning nil = "fall back to the JS arm" (the
;; core.vs G6 convention).

;; ── analyzeSymbol ────────────────────────────────────────────────
;; Ports analyzer.js analyzeSymbol: js/ interop, .method / .-prop
;; markers, qualified ns/name (before the local check, per the JS
;; comment), then bare resolution (local → referred → core → current-ns
;; def → allowUnresolved). The unresolved-and-not-allowed case returns
;; nil so the JS arm throws the "Unable to resolve symbol" error — a
;; deliberate, documented fall-back (the throw + extractLoc message stay
;; JS rather than re-deriving them through a bridge).
(defn vs-analyze-symbol [sym scope ns opts]
  (let [nm  (__vs-symName sym)
        sNs (__vs-symNs sym)]
    (cond
      (= sNs "js")
        (__vs-nodeJsVar nm)

      (and (not sNs)
           (__vs-startsWith nm ".")
           (> (__vs-strLen nm) 1))
        (if (__vs-startsWith nm ".-")
          (__vs-nodeInteropProp (__vs-substr nm 2))
          (__vs-nodeInteropMethod (__vs-substr nm 1)))

      sNs
        (let [resolvedNs (vs.analyzer-scope/nsc-resolve-alias ns sNs)
              fullName (if resolvedNs
                         (__vs-strConcat3 resolvedNs "/" nm)
                         (__vs-strConcat3 sNs "/" nm))]
          (__vs-nodeVar (__vs-internId fullName) fullName))

      :else
        (let [localObj (scope-local scope nm)]
          (if localObj
            (__vs-nodeLocal (vs.analyzer-scope/bind-slot localObj) nm)
            (let [referred (vs.analyzer-scope/nsc-resolve ns nm)]
              (if referred
                (__vs-nodeVar (__vs-internId referred) referred)
                (if (__vs-isCoreVar nm)
                  (__vs-nodeVar (__vs-internId nm) nm)
                  (let [qualified (__vs-strConcat3 (vs.analyzer-scope/nsc-name ns) "/" nm)]
                    (if (vs.analyzer-scope/nsc-defs-has? ns nm)
                      (__vs-nodeVar (__vs-internId qualified) qualified)
                      (if (opt-allow-unresolved opts)
                        (__vs-nodeVar (__vs-internId qualified) qualified)
                        nil)))))))))))

;; ── literal path ─────────────────────────────────────────────────
;; Ports analyze()'s inline literal cases. Predicates exactly mirror the
;; JS type checks (number incl. bigint/Number, string, boolean, regexp,
;; keyword, nil). Returns nil for symbols / collections / anything the JS
;; arm sends to its catch-all literal, so that dispatch runs unchanged.
;; Nodes are built with _attachStructPath INSIDE the bridge, exactly as
;; the JS literal branches do.
(defn vs-analyze-literal [form scope ns opts]
  (cond
    (null-form? form)    (__vs-mkLiteralNode nil)
    (__vs-isNumberForm form)  (__vs-mkLiteralNode form)
    ;; Symbols are tag-prefixed STRINGS under the vs substrate, so the
    ;; string clause below would mis-claim them. Mirror analyze()'s order
    ;; (isSym at :234 is checked BEFORE the string case at :237): bail to
    ;; nil so the JS isSym arm routes to analyzeSymbol.
    (__vs-isSymForm form)     nil
    (__vs-isStringForm form)  (__vs-mkLiteralNode form)
    (__vs-isBooleanForm form) (__vs-mkLiteralNode form)
    (__vs-isRegExpForm form)  (__vs-mkLiteralNode form)
    ;; P7 Bounce-3: literalNode/literalNullNode/literalKwNode consolidated onto the
    ;; grounded __vs-mkLiteralNode ctor. The value is the literal form itself (the
    ;; keyword value == the keyword form, as literalKwNode used it); the `id` field
    ;; literalKwNode carried is inert (ANODE_LITERAL has no `id` slot, fromAnode drops
    ;; it, and no consumer reads a literal node's `.id` — the ir.vs `.id` reads are on
    ;; var/var-ref). structPath/defName aux is now attached by vs-with-loc (vs-analyze),
    ;; the same source opts the deleted bridges read via _anodeAttachAux.
    (__vs-isKeywordForm form) (__vs-mkLiteralNode form)
    :else nil))

;; ── analyzeVector / analyzeMap / analyzeSet ──────────────────────
;; Children recurse through `analyze` (the __vs-analyzeChild bridge,
;; which applies _childOpts(i)); the re-entrancy guard keeps that subtree
;; on the JS leg so parity holds at every increment (the ir.vs
;; __vs-emitChildren precedent). Accumulators are JS arrays end-to-end
;; (never VS→JS marshaled) but the .vs owns the index loop + the map's
;; keys/vals split.
(defn vs-analyze-vector [form scope ns opts]
  (let [n (__vs-formCount form)
        items (reader-accum-new)]
    (loop [i 0]
      (if (< i n)
        (do
          (reader-accum-push items (vs-analyze-child (__vs-formNth form i) scope ns opts i))
          (recur (+ i 1)))
        ;; #30 B6-U6b (wave-2): wrap the children accumulator in __vs-mkFormVec (as
        ;; vs-analyze-children does) so under the analyzer-as-wasm cluster the `items`
        ;; operand reaches __vs-nodeVector as a slab FORM_VEC offset (not a tv-crossing
        ;; newArray handle) — enabling the native ANODE_VECTOR ctor arm. Byte-inert in the
        ;; default path (this .vs body runs only under VS_ANALYZER_WASM; mkFormVec returns
        ;; the plain JS array when the producer gate is off, so nodeVector sees the same value).
        (__vs-nodeVector (vs--form-vec items))))))

(defn vs-analyze-map [form scope ns opts]
  (let [n (__vs-formCount form)
        kacc (reader-accum-new)
        vacc (reader-accum-new)]
    (loop [i 0]
      (if (< i n)
        (do
          (reader-accum-push kacc (vs-analyze-child (__vs-formNth form i) scope ns opts i))
          (reader-accum-push vacc (vs-analyze-child (__vs-formNth form (+ i 1)) scope ns opts (+ i 1)))
          (recur (+ i 2)))
        ;; #30 B6-U6d (wave-2): wrap BOTH children accumulators in __vs-mkFormVec (as
        ;; vs-analyze-vector/-children do) so under the cluster nodeMap gets two slab FORM_VEC
        ;; offsets (keys, vals) → the native ANODE_MAP ac2 arm. Byte-inert default.
        (__vs-nodeMap (vs--form-vec kacc) (vs--form-vec vacc))))))

(defn vs-analyze-set [form scope ns opts]
  (let [n (__vs-formCount form)
        items (reader-accum-new)]
    (loop [i 0]
      (if (< i n)
        (do
          (reader-accum-push items (vs-analyze-child (__vs-formNth form i) scope ns opts i))
          (recur (+ i 1)))
        ;; #30 B6-U6b (wave-2): see vs-analyze-vector — wrap items in __vs-mkFormVec so the
        ;; __vs-nodeSet operand is a slab FORM_VEC under the cluster (native ANODE_SET arm).
        (__vs-nodeSet (vs--form-vec items))))))

;; ── withLoc — location / structPath / defName propagation ────────
;; Ports analyze()'s withLoc. Mutates the (JS) analyzed node in place via
;; the __vs-setProp bridge, exactly as the JS arm assigns node.loc /
;; node.structPath / node.defName, then returns the node. A nil node
;; (never produced in practice) returns nil → the JS arm returns null too.
(defn vs-with-loc [node loc opts]
  (when (and node loc)
    (__vs-setProp node "loc" loc))
  (when (and node opts)
    (let [sp (opt-struct-path opts)]
      (when sp (__vs-setProp node "structPath" sp)))
    (let [dn (opt-def-name opts)]
      (when dn (__vs-setProp node "defName" dn))))
  node)

;; ══ REGION 2 — A25-2 control & sequencing ═══════════════════════
;; Port of analyzeIf / analyzeDo / analyzeLet / analyzeLetfn /
;; analyzeLoop / analyzeRecur (analyzer.js) + the regular
;; function-call path of analyzeList.
;;
;; ALTITUDE (the ir.vs Phase-C shape): each .vs body owns the dispatch,
;; the shape checks, the binding/body recursion structure, and the
;; slot/scope sequencing. The leaves — recursing into the (JS) analyze,
;; reading the reader form (a JS array), scope/slot mutation, mutable
;; child-array building, and {op …} node construction — ride __vs-*
;; host bridges registered in analyzer.js's A25-2 block (bridge style:
;; ir.js:120-208). A bridge symbol `__vs-foo` resolves through the $ns
;; proxy to `$['__vs_foo']` (munge fallback), exactly as ir.vs's do.
;;
;; FALL-BACK (core.vs G6): a nil return tells analyzeSpecial to run the
;; JS arm from the original args. Used here for
;;   (a) let/let* with a destructuring (non-symbol) binding — the
;;       expandDestructure path stays JS (A25-3 owns that bridge); and
;;   (b) any structurally-invalid let/loop/letfn — so the JS arm throws
;;       the exact same Error rather than this lane duplicating it.
;;
;; ROUTING: if/do/let/let*/loop/loop*/letfn/recur route from the
;; analyzeSpecial hook by form name. The function-call path is NOT a
;; special form and the Lane-0 scaffold installs no analyzeList hook for
;; it, so vs-analyze-call is harvested + parity-proven by a direct
;; dispatch-table call (gate) — wiring it into analyzeList is a reported
;; scaffold gap (outside the A25-2 file scope).

;; ---- shared helpers (harvested, never dispatched) ------------------

;; vs-body — analyze a let/loop/letfn body or a letfn fn body spanning
;; coll[startidx:]. One form analyzes bare; many wrap in {op:'do'}.
;; let/loop pass usechildopts=true (structPath extends by child index,
;; matching analyzeLet/analyzeLoop); letfn + fn bodies pass opts through
;; unchanged (usechildopts=false, matching analyzeLetfn).
;; #30 L-ANALYZER Increment B: re-entry calls target the vs-* SIBLINGS
;; (vs-analyze / vs-analyze-children / vs-analyze-child), NOT the __vs-* host
;; bridges, so when this member co-resides in the hot-path wic cluster the
;; recursion lowers to intra-module `call <funcidx>` and __vs-analyze* drops
;; from the cluster's host-call set (R2). On the interpreted JS leg the vs-*
;; siblings resolve through $ns to the SAME compiled .vs fns the __vs-* bridges
;; dispatch to (via _vsDispatch / the dispatch table), so behavior is unchanged.
(defn vs-body [coll scope nsc opts startidx usechildopts]
  (let [n (- (__vs-len coll) startidx)]
    (if (= n 1)
      (vs-analyze (__vs-nth coll startidx) scope nsc
                  (if usechildopts (vs-child-opts opts startidx) opts))
      (__vs-mkDo (vs-analyze-children coll scope nsc opts startidx usechildopts)))))

;; vs-let-bind! — analyze each (target init) pair, then bind, pushing
;; {slot name init} onto acc. Init is analyzed BEFORE the binding is added,
;; so (let [x x] …) sees the outer x — analyzeLet's loop order. Init opts are
;; always childOpts(opts,1) (the bindings vector lives at form[1]). btype tags
;; the scope entry ("let"/"loop").
;;
;; #30 L-ANALYZER Lane A step 1 — let DESTRUCTURING carried (was a JS-arm
;; fallthrough). A SYMBOL target binds directly (analyzeLet:2400-2403). A
;; NON-symbol target (vector/map) is expanded via expand-destructure into
;; flat (sym expr) pairs — each expr re-analyzed, each sym bound in order —
;; mirroring analyzeLet:2404-2412. The init at loop top is analyzed
;; UNCONDITIONALLY, matching analyzeLet:2398 (which computes `expr` for both
;; arms then discards it in the destructure arm) so the gensym counter advances
;; identically across legs. Only vs-let reaches the destructure arm: vs-loop
;; pre-filters to simple-bindings, so a non-symbol loop binding still falls
;; to the JS arm's exact "loop bindings must be symbols" throw (analyzeLoop:2511).
(defn vs-let-bind! [bindings scope nsc opts acc btype]
  (let [blen (__vs-len bindings)]
    (loop [i 0]
      (if (< i blen)
        (let [target (__vs-nth bindings i)
              ;; #30 L-ANALYZER B-LOC: re-enter via the vs-analyze SIBLING (not the
              ;; __vs-analyze bridge) so the init node's offset stays on the wasm
              ;; stack — preserving its vs-with-loc structPath/defName aux. A bridge
              ;; call would cross tv/fv and drop the decoration (same rule as 350).
              ;; Analyzed for BOTH arms (analyzeLet:2398 computes `expr` uncondition-
              ;; ally); the symbol arm keeps it, the destructure arm re-analyzes the
              ;; expanded pairs (whose first expr IS this init form) — same as the JS.
              init (vs-analyze (__vs-nth bindings (+ i 1)) scope nsc (vs-child-opts opts 1))]
          (if (__vs-isSym target)
            ;; simple binding (analyzeLet:2400-2403)
            (let [bname (__vs-symName target)
                  slot (scope-bind scope bname btype)]
              ;; #30 B2/B6 let-path: pushChild (FORM_VEC accumulator) not push (JS-array).
              ;; __vs-mkBinding now returns an ANODE_BINDING offset under VS_ANODE_LIST, so
              ;; acc collects all-offset → mkFormVec (at the mkLet/mkLoop call site) builds a
              ;; slab FORM_VEC the parent's 'bindings' passthrough stores raw. Byte-inert off
              ;; (pushChild/newArray degrade to arr.push/[]; mkBinding returns the record).
              (reader-accum-push acc (__vs-mkBinding slot bname init)))
            ;; destructuring binding (analyzeLet:2404-2412): expand to flat
            ;; (sym expr) pairs; re-analyze each expr, bind each sym in order.
            ;; expand-destructure is the SAME macros.js path fn-param destruc-
            ;; turing rides (vs-fn-arity:558), so gensym temps (vec__/map__) match.
            ;; wave-7 lane A unit 3a: `pairs` is an ACCUMULATOR handle now (the
            ;; ed-family's records are positional slab records), so the length
            ;; read must RESOLVE — `__vs-len` is `.length` with no resolve and
            ;; answers undefined on a handle. `__vs-jsLen` is the same body plus
            ;; `resolve-accum-js`; `__vs-jsNth` below already resolved.
            (let [pairs (expand-destructure target (__vs-nth bindings (+ i 1)))
                  plen  (__vs-jsLen pairs)]
              (loop [j 0]
                (when (< j plen)
                  (let [pair  (__vs-jsNth pairs j)
                        dinit (vs-analyze (__vs-jsNth pair 1) scope nsc (vs-child-opts opts 1))
                        dname (__vs-symName (__vs-jsNth pair 0))
                        dslot (scope-bind scope dname btype)]
                    (reader-accum-push acc (__vs-mkBinding dslot dname dinit))
                    (recur (+ j 1)))))))
          (recur (+ i 2)))
        nil))))

;; vs-fn-params! — bind a letfn fn's parameter vector. Only symbols are
;; bound; non-symbols (incl. &) are skipped silently — analyzeLetfn's
;; quirk, faithfully preserved. Pushes {slot name} (no :init) onto acc.
(defn vs-fn-params! [scope paramvec acc]
  (let [plen (__vs-len paramvec)]
    (loop [j 0]
      (if (< j plen)
        (let [p (__vs-nth paramvec j)]
          (when (__vs-isSym p)
            (let [pname (__vs-symName p)
                  slot (scope-bind scope pname "param")]
              ;; #30 B2/B6 letfn-path: pushChild (FORM_VEC accumulator) not push (JS-array).
              ;; __vs-mkSlotName returns an ANODE_BINDING offset under VS_ANODE_LIST, so acc
              ;; collects all-offset → mkFormVec (wrapped at the mkFnNode call site) builds a
              ;; slab FORM_VEC. Byte-inert off (pushChild degrades to arr.push; mkSlotName
              ;; returns the {slot,name} record).
              (reader-accum-push acc (__vs-mkSlotName slot pname))))
          (recur (+ j 1)))
        nil))))

;; ---- if / do -------------------------------------------------------

;; #30 L-ANALYZER B-IF: the multi-FIXED-child ANODE ctor (__vs-mkIf test/then/else).
;; Re-entry MUST target the vs-* SIBLING (vs-analyze), NOT the __vs-analyze host
;; bridge — exactly the rule vs-body (line 217) already follows for vs-analyze-
;; children. When this member co-resides in the hot-path wic cluster, a sibling
;; call lowers to intra-module `call <funcidx>` and its result is a RAW ANODE
;; offset on the wasm stack (w6-mt-host); w5-emit-anode-ctor's __vs-mkIf arm then
;; stores each arm's offset straight into the test/then/else child slot via ac3
;; (no tv/fv, no negative-handle box). The bridge path crossed `tv`, boxing a JS
;; {op} node into a NEGATIVE uni-handle that fromAnode deref'd OOB
;; (`0x41494620`/'AIF ' throw — B-IF blocker). The else FALLBACK builds a
;; nil literal via the grounded __vs-mkLiteralNode ctor (leaf ANODE, no recursion).
(defn vs-if [form scope nsc opts]
  (__vs-mkIf (vs-analyze (__vs-nth form 1) scope nsc (vs-child-opts opts 1))
             (vs-analyze (__vs-nth form 2) scope nsc (vs-child-opts opts 2))
             (if (> (__vs-len form) 3)
               (vs-analyze (__vs-nth form 3) scope nsc (vs-child-opts opts 3))
               (__vs-mkLiteralNode nil))))

(defn vs-do [form scope nsc opts]
  (__vs-mkDo (vs-analyze-children form scope nsc opts 1 true)))

;; ---- let / let* ----------------------------------------------------

;; #30 L-ANALYZER Lane A step 1 — the guard widens from simple-bindings
;; (symbols-only) to "vector of EVEN length" so DESTRUCTURING bindings are
;; carried too (vs-let-bind! now expands them). This is exactly analyzeLet's
;; own precondition (analyzeLet:2388 `isVector(bindings) && length % 2 === 0`);
;; a non-vector / odd-length binding vector still returns nil → the JS arm
;; throws the byte-identical "let requires a vector of even number of forms".
;; (bit-and len 1) == 0 is the even test; bit-and is a native arm — see ir.vs:569.
(defn vs-let [form scope nsc opts]
  (let [bindings (__vs-nth form 1)]
    (if (and (__vs-isVector bindings) (= 0 (bit-and (__vs-len bindings) 1)))
      (let [letscope (scope-child scope)
            acc (reader-accum-new)]
        (vs-let-bind! bindings letscope nsc opts acc "let")
        ;; #30 B2/B6 let-path: wrap the binding accumulator in mkFormVec (as vs-analyze-
        ;; vector wraps items) so mkLet's 'bindings' slot gets a slab FORM_VEC offset raw.
        ;; Byte-inert off (mkFormVec returns the JS array; mkLet re-marshals as before).
        ;; A9 u2: `__vs-mkFormVec` KEPT here — these children are Node-leg binding/param OBJECTS while B6 (VS_ANODE_LIST) is off; see vs--form-vec.
        (__vs-mkLet (__vs-mkFormVec acc) (vs-body form letscope nsc opts 2 true)))
      nil)))

(defn vs-let* [form scope nsc opts]
  (vs-let form scope nsc opts))

;; ---- loop / loop* --------------------------------------------------

(defn vs-loop [form scope nsc opts]
  (let [bindings (__vs-nth form 1)]
    (if (simple-bindings bindings)
      (let [loopscope (scope-loop-child scope)
            acc (reader-accum-new)]
        (vs-let-bind! bindings loopscope nsc opts acc "loop")
        ;; #30 B2/B6 let-path: same mkFormVec wrap as vs-let (mkLoop 'bindings' slot).
        ;; A9 u2: `__vs-mkFormVec` KEPT here — these children are Node-leg binding/param OBJECTS while B6 (VS_ANODE_LIST) is off; see vs--form-vec.
        (__vs-mkLoop (__vs-mkFormVec acc) (vs-body form loopscope nsc opts 2 true) (__vs-loopBudget form)))
      nil)))

(defn vs-loop* [form scope nsc opts]
  (vs-loop form scope nsc opts))

;; ---- letfn ---------------------------------------------------------
;; Two passes: bind every fn name first (mutual recursion in scope),
;; then analyze each fn body in a fnChild scope sharing fnstart so the
;; fns' params collide with neither the letfn binding slots nor each
;; other. bindings[i].init is filled in pass 2. Malformed specs fall
;; back so the JS arm throws the precise message.
(defn vs-letfn [form scope nsc opts]
  (let [specs (__vs-nth form 1)]
    (if (letfn-specs-valid specs)
      (let [letfnscope (scope-child scope)
            ;; #30 B2/B6 letfn-path: FORM_VEC accumulator (newArray/pushChild) — the slot-name
            ;; results are ANODE_BINDING offsets, so mkFormVec builds a slab FORM_VEC the mkLetfn
            ;; arm pushes RAW. Byte-inert off (newArray degrades to []; mkSlotName → record).
            bindings (reader-accum-new)
            nspecs (__vs-len specs)]
        (loop [i 0]
          (if (< i nspecs)
            (let [spec (__vs-nth specs i)
                  nm (__vs-symName (__vs-nth spec 0))
                  slot (scope-bind letfnscope nm "letfn")]
              (reader-accum-push bindings (__vs-mkSlotName slot nm))
              (recur (+ i 1)))
            nil))
        (let [fnstart (vs.analyzer-scope/sc-next-slot letfnscope)]
          (loop [i 0]
            (if (< i nspecs)
              (let [spec (__vs-nth specs i)
                    paramvec (__vs-nth spec 1)
                    fnscope (scope-fn-child letfnscope fnstart)
                    ;; #30 B2/B6 letfn-path: FORM_VEC params accumulator (newArray/pushChild in
                    ;; vs-fn-params!) → mkFormVec-wrapped so the mkFnNode arm pushes params RAW.
                    params (reader-accum-new)]
                (vs-fn-params! fnscope paramvec params)
                ;; setInit is offset-aware (in-place anodeBindingSetInit): (nth bindings i) is an
                ;; ANODE_BINDING offset (active), the mkFnNode result an ANODE_FN offset — the init
                ;; slot is back-filled in place. Off ⇒ b.init = init (record path).
                ;; WALL-4 letfn: __vs-jsNth, NOT __vs-nth — on the vs1 boot leg `bindings` is a
                ;; vec-accum HANDLE and ures('__vs-nth') resolves to core nth (registry order),
                ;; which is not accum-aware → null b → setInit throws. Both __vs-jsNth
                ;; registrations (_resolveAccum(arr)[i] / pNth) resolve the handle; the emitted
                ;; folded arm (jit_wasm.vs B2/S3 nth/jsNth) is IDENTICAL for both names, and on
                ;; the JS-array leg jsNth ≡ nth (arr[i]) — committed behavior unchanged.
                (__vs-setInit (__vs-jsNth bindings i)
                              ;; A9 u2: `__vs-mkFormVec` KEPT here — these children are Node-leg binding/param OBJECTS while B6 (VS_ANODE_LIST) is off; see vs--form-vec.
                              (__vs-mkFnNode (__vs-mkFormVec params)
                                             (vs-body spec fnscope nsc opts 2 false)))
                (recur (+ i 1)))
              nil)))
        ;; #30 B2/B6 letfn-path: wrap the bindings accumulator in mkFormVec (as vs-let wraps its
        ;; binding acc) so mkLetfn's 'bindings' slot gets a slab FORM_VEC offset raw.
        ;; A9 u2: `__vs-mkFormVec` KEPT here — these children are Node-leg binding/param OBJECTS while B6 (VS_ANODE_LIST) is off; see vs--form-vec.
        (__vs-mkLetfn (__vs-mkFormVec bindings) (vs-body form letfnscope nsc opts 2 false)))
      nil)))

;; ---- recur ---------------------------------------------------------
;; Recur-target bookkeeping rides one bridge whole (per the lane brief):
;; recur-validate walks the scope chain for a loop/fn ancestor and
;; throws the exact analyzer.js Error when none is found.
(defn vs-recur [form scope nsc opts]
  (recur-validate scope)
  (__vs-mkRecur (vs-analyze-children form scope nsc opts 1 true)))

;; ---- the regular function-call path of analyzeList -----------------
;; (head arg…) → {op:'call', fn, args}. Reached only after analyzeList
;; has ruled out .. threading / special forms / macros / interop /
;; constructors / keyword-as-fn, so this body assumes a plain call and
;; does not re-test those. head uses childOpts 0; args use i+1.
(defn vs-analyze-call [form scope nsc opts]
  ;; #30 L-ANALYZER B-LOC: the call HEAD re-enters via the vs-analyze SIBLING
  ;; (intra-module `call <funcidx>` when this member co-resides in the hot-path
  ;; wic cluster), NOT the __vs-analyze host bridge. A bridge call crosses the uni
  ;; dispatcher tv/fv, which re-boxes/re-decodes the returned node into a DIFFERENT
  ;; offset (or a boxed int) — so the structPath/defName aux written by vs-with-loc
  ;; against the original offset is lost on the head node (the args already use the
  ;; sibling-based __vs-analyzeChildren, which preserves aux). Same rule vs-if (252)
  ;; and vs-body (217) already follow.
  (__vs-mkCall (vs-analyze (__vs-nth form 0) scope nsc (vs-child-opts opts 0))
               (vs-analyze-children form scope nsc opts 1 true)))

;; ══ REGION 3 — A25-3 functions & defs ═══════════════════════════
;; fn/fn*, def, set!, var; parameter destructuring at binding sites
;; (expandDestructure rides a __vs-* bridge).
;;
;; PORT SHAPE (mirrors ir.vs Phase C): each body owns the per-form
;; DISPATCH + SHAPE CHECKS + the param/binding RECURSION; the JS-side
;; atomics ride __vs-* host bridges registered in analyzer.js's wire
;; (the A25-3 block). What rides a bridge: form indexing, reader
;; predicates (isSym/isList/…), intern, the analyze recursion (the
;; dispatch guard pins it to the JS leg so nested forms analyze
;; exactly as on the js leg), scope/ns mutation, expandDestructure,
;; the let-wrap reader-form construction, and plain-JS-object node
;; construction (mk*). The analyzer runs single-threaded at compile
;; time, so the mutating array/scope bridges are main-thread only
;; (CLAUDE.md §11 governs the auto-par RUNTIME, not the compiler).
;;
;; FALL-BACK: a nil return routes analyzeSpecial back to the JS arm.
;; Used ONLY for malformed inputs, and ONLY before any side effect, so
;; the JS arm re-runs from clean scope/ns state and throws the original
;; error (var/def non-symbol head; fn with no param vector). The two
;; fresh-id generators these forms touch — gensym destructuring temps
;; and the named-fn self-slot counter — are JS module state SHARED by
;; both legs, so their absolute values differ between the sequential
;; legs; the parity gate canonicalises them (see test normalizeFresh).

;; ── set! ─────────────────────────────────────────────────────────
;; (set! target val) / (set! (.-prop obj) val). Ports analyzeSetBang
;; (analyzer.js:1042): val is analyzed first (JS evaluation order),
;; then the interop-prop target shape is special-cased.
(defn vs-set! [form scope ns opts]
  (let [target (__vs-formNth form 1)
        val (vs-analyze (__vs-formNth form 2) scope ns opts)]
    (if (and (__vs-isList target)
             (__vs-isSym (__vs-formNth target 0))
             (__vs-strStartsWith (__vs-symName (__vs-formNth target 0)) ".-"))
      (__vs-mkSetBang (__vs-mkInteropProp (__vs-substr (__vs-symName (__vs-formNth target 0)) 2)
                                          (vs-analyze (__vs-formNth target 1) scope ns opts))
                      val)
      (__vs-mkSetBang (vs-analyze target scope ns opts) val))))

;; ── var ──────────────────────────────────────────────────────────
;; (var sym) → {op:'var-ref', id, name}. Ports analyzeVar
;; (analyzer.js:2910): the whole name-resolution cond lives here; the
;; ns lookups + intern ride bridges. A non-symbol head returns nil
;; (JS throws 'var requires a symbol') BEFORE any intern side effect.
(defn vs-var [form scope ns opts]
  (let [var-sym (__vs-formNth form 1)]
    (if (not (__vs-isSym var-sym))
      nil
      (let [v-ns (__vs-symNs var-sym)
            v-name (__vs-symName var-sym)
            name (cond
                   v-ns
                   (let [resolved (vs.analyzer-scope/nsc-resolve-alias ns v-ns)]
                     (str (or resolved v-ns) "/" v-name))
                   ns
                   (let [referred (vs.analyzer-scope/nsc-resolve ns v-name)]
                     (cond
                       referred referred
                       (__vs-isCoreVar v-name) (str "cljs.core/" v-name)
                       (vs.analyzer-scope/nsc-defs-has? ns v-name) (str (vs.analyzer-scope/nsc-name ns) "/" v-name)
                       :else (let [nm (vs.analyzer-scope/nsc-name ns)]
                               (if nm (str nm "/" v-name) v-name))))
                   :else v-name)]
        (__vs-mkVarRef (__vs-internId name) name)))))

;; ── def ──────────────────────────────────────────────────────────
;; (def name) / (def name init) / (def name "doc" init). Ports
;; analyzeDef (analyzer.js:582). A non-symbol name returns nil (JS
;; throws) BEFORE ns.addDef. The struct-path opts threaded into the
;; init analysis are rebuilt by __vs-defOpts/__vs-childOpts so the init
;; node carries the identical defName/structPath the js arm attaches.
(defn vs-def [form scope ns opts]
  (let [name-sym (__vs-formNth form 1)]
    (if (not (__vs-isSym name-sym))
      nil
      (let [name (__vs-symName name-sym)
            _ (__vs-nsAddDef ns name)
            qualified (str (vs.analyzer-scope/nsc-name ns) "/" name)
            name-id (__vs-internId qualified)
            len (__vs-formCount form)
            doc? (and (= len 4) (__vs-isString (__vs-formNth form 2)))
            init-idx (if doc? 3 2)
            docstring (if doc? (__vs-formNth form 2) nil)
            def-opts (__vs-defOpts opts qualified)
            ;; #30 L-ANALYZER (fn-multibody seam): the def INIT re-enters via the
            ;; vs-analyze SIBLING (intra-module `call <funcidx>`), NOT the
            ;; __vs-analyze host bridge — the same rule vs-if(268)/vs-body(217)/
            ;; vs-analyze-call(354) follow. A bridge call crosses the uni
            ;; dispatcher tv/fv, which boxes the analyzed init OFFSET; the
            ;; result-boundary un-box decodes a fn node WITHOUT its `finalized`
            ;; slab flag intact (the box loses the on-slab fn block identity for
            ;; the fn-multibody name/selfSlot read). Keeping it a sibling call
            ;; leaves the init fn's ANODE offset on the wasm stack so fromAnode
            ;; reads its `finalized` flag from the real block.
            init (if (> len init-idx)
                   (vs-analyze (__vs-formNth form init-idx) scope ns
                               (vs-child-opts def-opts init-idx))
                   (__vs-mkLiteralNode nil))
            meta (__vs-defMeta (__vs-symMeta name-sym) docstring)]
        (__vs-mkDef qualified name-id init meta)))))

;; ── fn arity (the binding-site engine — Phase C lives here) ──────
;; Ports analyzeFnArity (analyzer.js:682): open a fn child scope, bind
;; the self name for named fns (fixed negative slot, set directly so it
;; consumes no regular slot), then walk the param vector binding each
;; param and expanding destructured params/rest through expandDestructure.
;; The collected destructuring pairs wrap the body in a synthetic (let …)
;; exactly as the JS arm does. Returns the bare arity node
;; {op:'fn', params, body, variadic, closedOver}; the single-arity caller
;; stamps name/selfSlot/zone afterward (multi-arity keeps the bare node).
(defn vs-fn-arity [param-vec body-forms parent-scope ns opts fn-name self-slot]
  ;; Explicit nil startSlot: the 2-ary defn (analyzer.vs "scope reads") maps
  ;; nil -> the zero-arg (.fnChild s) branch, value-identical to the JS
  ;; bridge's under-application — and argc now matches the member's arity, so
  ;; the regen lowers this site to a direct sibling call instead of the u.fN
  ;; host route the arity gate holds a 1-arg spelling to (F0 fn#251).
  (let [fn-scope (scope-fn-child parent-scope nil)
        ;; #30 B2/B6 fn-path: params is a FORM_VEC accumulator (newArray/pushChild) — its
        ;; __vs-mkParam/__vs-mkParamRest elements are ANODE_BINDING offsets under VS_ANODE_LIST,
        ;; so acc collects all-offset → mkFormVec (at the mkFnArity call) builds a slab FORM_VEC
        ;; the mkFnArity 'bindings' passthrough stores raw. Byte-inert off (newArray/pushChild
        ;; degrade to []/arr.push; the ctors return records). destruct stays a plain JS-array
        ;; (newArr/push) — it feeds expand-destructure, a DIFFERENT path, untouched.
        params (reader-accum-new)
        destruct (reader-accum-new)
        variadic
        (do
          (when (and fn-name (not (nil? self-slot)))
            (scope-bind-self fn-scope fn-name self-slot))
          (loop [i 0]
            (if (>= i (__vs-formCount param-vec))
              false
              (let [p (__vs-formNth param-vec i)]
                (cond
                  (and (__vs-isSym p) (= (__vs-symName p) "&"))
                  (let [rest-param (__vs-formNth param-vec (inc i))]
                    (cond
                      (and rest-param (__vs-isSym rest-param))
                      (let [rp-name (__vs-symName rest-param)
                            slot (scope-bind-rest fn-scope rp-name)]
                        (reader-accum-push params (__vs-mkParamRest slot rp-name)))
                      rest-param
                      (let [tmp (str "rest__" i)
                            slot (scope-bind-rest fn-scope tmp)
                            tmp-sym (__vs-sym tmp)
                            source (if (__vs-isMap rest-param)
                                     (vs--rest-map-source tmp-sym)
                                     tmp-sym)]
                        (reader-accum-push params (__vs-mkParamRest slot tmp))
                        (vs--acc-push-all destruct (expand-destructure rest-param source)))
                      :else nil)
                    true)
                  (__vs-isSym p)
                  (let [p-name (__vs-symName p)
                        slot (scope-bind-param fn-scope p-name)]
                    (reader-accum-push params (__vs-mkParam slot p-name))
                    (recur (inc i)))
                  :else
                  (let [tmp (str "p__" i)
                        slot (scope-bind-param fn-scope tmp)]
                    (reader-accum-push params (__vs-mkParam slot tmp))
                    (vs--acc-push-all destruct (expand-destructure p (__vs-sym tmp)))
                    (recur (inc i))))))))
        eff (effective-body destruct body-forms)
        ;; #30 LANE B6-BINDINGS (fn-body seam — the vs-def:486 rule): the arity BODY
        ;; re-enters via the vs-analyze / vs-analyze-all SIBLINGS (intra-module
        ;; `call <funcidx>`), NOT the __vs-analyze/__vs-analyzeAll host bridges. A
        ;; bridge call crosses the uni dispatcher tv/fv, which boxes the analyzed
        ;; body OFFSET; for a body that is ITSELF a fn (a nested fn), the
        ;; result-boundary un-box decodes the fn node WITHOUT its `finalized` slab
        ;; flag intact — the re-marshaled block then reads back WITHOUT name/selfSlot
        ;; (fromAnode keys them on `finalized`), diverging from the JS arm. Keeping
        ;; the sibling call leaves the body's ANODE offset on the wasm stack so the
        ;; fn block's identity (and its finalized flag) survives verbatim.
        body (if (= (__vs-formCount eff) 1)
               (vs-analyze (__vs-formNth eff 0) fn-scope ns opts)
               (__vs-mkDo (vs-analyze-all eff fn-scope ns opts)))]
    ;; #30 B2/B6 fn-path: wrap the params accumulator in mkFormVec (as vs-let wraps its
    ;; binding acc) so mkFnArity's 'bindings' slot gets a slab FORM_VEC offset raw. Byte-inert
    ;; off (mkFormVec returns the JS array; mkFnArity re-marshals via v.map as before).
    ;; closedOver ALSO wrapped in mkFormVec: scope-closed-over returns a JS array of capture
    ;; SLOT ints — INTEGERS OF EITHER SIGN: regular captures are ≥0 (Scope.nextSlot), but a
    ;; nested fn capturing the ENCLOSING named fn's self-name carries the fixed NEGATIVE fnself
    ;; slot (WALL-4). mkFormVec accepts any-int, so it ALWAYS builds a real slab FORM_VEC —
    ;; never the JS-array handle (whose off+16 operand unbox in the compiled arm would OOB).
    ;; The mkFnArity arm pushes it RAW into ANODE_FN.closedOver (an 'i32-children' field —
    ;; typeKey-agnostic FORM-list of inline ints, sign-preserving, like 'bindings'). Byte-
    ;; inert off: mkFormVec degrades to the JS array; host-routed __vs-mkFnArity stores it as
    ;; `closedOver` unchanged, and the 'i32-children' reader is number/array-both, so read-parity
    ;; holds. (This REPLACES the prior false-green that dropped closedOver to const-0 — it now
    ;; carries a CAPTURING fn's slots through the wasm arm intact.)
    ;; A9 u2: `__vs-mkFormVec` KEPT here — these children are Node-leg binding/param OBJECTS while B6 (VS_ANODE_LIST) is off; see vs--form-vec.
    (__vs-mkFnArity (__vs-mkFormVec params) body variadic (vs--form-vec (scope-closed-over fn-scope)))))

;; ── fn arity-shape pre-validation (multi-arity) ──────────────────
;; Pure, side-effect-free: lets vs-fn choose nil fall-back BEFORE
;; binding any params, so a malformed arity hands a clean scope to the
;; throwing JS arm (no half-mutated scope under the fallback).
(defn vs-fn-arities-valid? [form idx]
  (loop [i idx]
    (if (>= i (__vs-formCount form))
      true
      (let [arity (__vs-formNth form i)]
        (if (and (__vs-isList arity) (__vs-isVector (__vs-formNth arity 0)))
          (recur (inc i))
          false)))))

;; ── fn / fn* ─────────────────────────────────────────────────────
;; Ports analyzeFn (analyzer.js:631): optional self-name, then either
;; multi-arity (((params) body …) lists) or a single param vector. The
;; self-slot rides the shared JS counter bridge (negative, normalized by
;; the parity gate). A malformed head (neither list nor vector) returns
;; nil before any slot/scope mutation, so the JS arm throws cleanly.
(defn vs-fn [form scope ns opts]
  (let [named (__vs-isSym (__vs-formNth form 1))
        fn-name (if named (__vs-symName (__vs-formNth form 1)) nil)
        idx (if named 2 1)
        head (__vs-formNth form idx)]
    (cond
      (__vs-isList head)
      (if (vs-fn-arities-valid? form idx)
        (let [self-slot (if fn-name (__vs-allocSelfSlot) nil)
              ;; #30 B2/B6: FORM_VEC accumulator (newArray/pushChild) — the vs-fn-arity results
              ;; are fn-arity ANODE offsets, so mkFormVec builds a slab FORM_VEC the mkFnMulti
              ;; arm pushes RAW into ANODE_FN.arities. Byte-inert off (mkFormVec returns the JS
              ;; array; host-routed __vs-mkFnMulti re-marshals via the 'children' kind).
              arities (reader-accum-new)]
          (loop [i idx]
            (if (>= i (__vs-formCount form))
              (__vs-mkFnMulti fn-name (vs--form-vec arities) self-slot)
              (let [arity (__vs-formNth form i)]
                (reader-accum-push arities (vs-fn-arity (__vs-formNth arity 0)
                                                     (vs--form-slice arity 1)
                                                     scope ns opts fn-name self-slot))
                (recur (inc i))))))
        nil)
      (__vs-isVector head)
      (let [self-slot (if fn-name (__vs-allocSelfSlot) nil)
            arity (vs-fn-arity head (vs--form-slice form (inc idx))
                               scope ns opts fn-name self-slot)]
        (__vs-finalizeSingleFn arity fn-name self-slot form))
      :else nil)))

;; fn* shares analyzeFn's logic (both are the same SPECIAL_FORMS arm in
;; analyzer.js:553-554); route the fn* key to the same body.
(defn vs-fn* [form scope ns opts]
  (vs-fn form scope ns opts))

;; ══ REGION 4 — A25-4 quoting & macros ═══════════════════════════
;; quote, syntax-quote, the macro-expansion entry (lookupMacro bridge).
;;
;; Ported from src/vs/analyzer.js: analyzeQuote (analyzer.js:914),
;; analyzeSyntaxQuote (923) + _syntaxQuoteExpand (929), and the
;; analyzeList macro-expansion entry (436-451). The .vs bodies own the
;; per-form ANALYSIS DISPATCH; reader-form indexing, plain-object node
;; construction, the array-heavy syntax-quote reader-form expander (the
;; ir.vs __vs-emitChildren precedent), macro lookup/application, and the
;; recursive re-analysis ride __vs-* host bridges (analyzer.js A25-4
;; block). __vs-analyze is guard-pinned to the JS leg during dispatch
;; (_inVsAnalyzerDispatch > 0 — the core.vs / ir.vs re-entrancy rule), so
;; the re-analyzed expansion is byte-identical to the JS arm.

;; quote — (quote datum) → {op:"quote", form: datum}. The .vs owns the
;; "read element 1, wrap as a quote node" shape; construction is bridged
;; because analyzer nodes are plain JS objects (a .vs map literal would
;; not deep-equal the JS arm). Always non-nil ⇒ never falls back.
(defn vs-quote [form scope ns opts]
  (__vs-mkQuoteNode (__vs-formNth form 1)))

;; syntax-quote — (syntax-quote inner) → analyze(_syntaxQuoteExpand inner).
;; The .vs owns the analyzer flow (read inner, drive expansion, re-analyze);
;; the expander (unquote / ~@ splice / vector / list recursion that builds
;; (list…)/(vec…)/(apply concat…) reader forms) rides one bridge, exactly
;; as ir.vs bridges __vs-emitChildren / __vs-emitBindings. Always non-nil.
(defn vs-syntax-quote [form scope ns opts]
  ;; P6 Slice-D: repointed from the __vs-syntaxQuoteExpand host bridge to the
  ;; already-native sibling vs-syntax-quote-expand (:2251); the bridge is deleted.
  (vs-analyze (vs-syntax-quote-expand (__vs-formNth form 1) scope ns opts)
                scope ns opts))

;; macro-expansion entry — the analyzeList branch (analyzer.js:436-451):
;; for an unqualified-symbol head, resolve a macro fn (current-ns macros →
;; :refer'd macros → JS BUILTIN_MACROS via lookupMacro), apply it to the
;; arg forms, re-analyze the expansion. nil ⇒ "not an unqualified-symbol
;; head / not a macro" ⇒ fall back to the JS arm.
;;
;; SCOPE GAP (reported, not worked around): this body is NOT yet reachable
;; in production. The Lane-0 dispatch hook lives only in analyzeSpecial
;; (analyzer.js:546); analyzeList — where macros expand — has no routing
;; seam, and analyzeList is the shared call-spine (A25-2 / integrator),
;; outside this lane's files. The port is staged here and proven by direct
;; invocation (test/v_analyzer_a25_4_quoting_test.mjs); wiring the route is
;; a one-line analyzeList hook for the integrator (see the lane report).
;; ── nsReferMacro (analyzer_host.vs:721) — the :refer'd-macro lookup ─────
;;   qualified = nsCtx && nsCtx.resolveRefer ? nsCtx.resolveRefer(name) : null
;;   slash = qualified.lastIndexOf('/');  if (slash <= 0) return null
;;   sourceNs = getRegisteredNs(qualified.slice(0, slash))
;;   return sourceNs ? (sourceNs.macros.get(qualified.slice(slash+1)) || null) : null
;; WAVE 9 LANE A9 unit 1 (2026-09-10). MEASURED on the landed pair's armed
;; cut: this was the REAL analyze row's crossing on the finish-line program
;; (`(defn f [x] (+ x 1))` — `defn` is a macro head — with ns = nil from the
;; boot driver: `REAL analyze TRIPS vs.analyzer/__vs-nsReferMacro`). The refer
;; RESOLUTION is native: the nil guard, `nsc-resolve-refer` (analyzer_scope.vs
;; — the same NSCTX slot-3 read the view's `resolveRefer` routes to), and the
;; `ns/name` split check. The TAIL — the registered-namespace lookup and the
;; macro-table read — stays on the `__vs-nsReferMacro` host body BEHIND the
;; native guard and is reached only when a refer actually resolved: that
;; table holds fn values (a JS Map on the Node view by ruling, scope_host.vs
;; :791-793; in-module it is the z3e 'clo ' table, Lane Z's row — .work/
;; status.md 2026-09-09 PERMANENT EXCEPTIONS), and the registry
;; (`_nsRegistry`, scope_host.vs:993-1000) is written only by the Node program
;; driver's finalize (analyzer_host.vs:1064). Neither exists in-module yet; a
;; native read of them would answer nil on every leg and break every :refer'd
;; macro on the Node leg. On the boot driver's path ns is nil, and every
;; corpus file's (ns …) carries no refer, so the crossing is gone where it was
;; measured; the residue is named here, not hidden.

;; `s.lastIndexOf("/")` natively — a scan from the end over the string
;; intrinsics this file already lowers in-module (`__vs-strLen`, 2-arg
;; `__vs-substr`, `__vs-strStartsWith`); -1 when absent.
(defn vs--str-last-slash [s]
  (loop [i (- (__vs-strLen s) 1)]
    (if (< i 0)
      -1
      (if (__vs-strStartsWith (__vs-substr s i) "/")
        i
        (recur (- i 1))))))

(defn vs--ns-refer-macro [ns head-name]
  (if (nil? ns)
    nil
    (let [qualified (vs.analyzer-scope/nsc-resolve-refer ns head-name)]
      (if (nil? qualified)
        nil
        (if (> (vs--str-last-slash qualified) 0)
          (__vs-nsReferMacro ns head-name)
          nil)))))

;; ══ M9 — the built-in macro expander, by NAME ══════════════════════
;;
;; The JS leg resolved a built-in macro to a FUNCTION VALUE
;; (`__vs-lookupMacro` → the generated `_VS_PORTED` registry → `_K(fnName)`)
;; and applied it through `__vs-applyMacro` (`macroFn(...form.slice(1))`).
;; Both instruments stopped here: on real input and on all eight corpus
;; files, analyze tripped `vs.analyzer/__vs-lookupMacro` at the first
;; `defn`. In-module the same table is NAME dispatch, which needs no fn
;; values to cross the boundary:
;;
;;   vs--lookup-macro  — membership over the 60 built-in names, returning
;;                       the name itself (truthy) or nil. Exact-match
;;                       string-set membership is the shape jit_wasm.vs
;;                       already lowers natively for `__vs-isSpecialForm`
;;                       (`w5-emit-strset-pred`, :4827), and the `cond` of
;;                       `(= name "…")` rows is `vs-dispatch-special`'s own
;;                       (:1277). vs.macros/builtin-macro-name? is the same
;;                       list in the module that owns the expanders;
;;                       test/vs/macros_by_name_test.vs pins the two.
;;   vs--apply-macro   — `(vs.macros/expand-by-name name form)`, the plain
;;                       cross-module member call, which applies the split
;;                       the JS spread performed.
;;
;; The comparison family (`<` `<=` `>` `>=` `=` `not=`; w9 lane
;; wall-simd-le, 2026-09-27) makes the table 66 rows. Those names expand only
;; off two operands (macros.vs `compare-core`: the pairwise, short-circuiting
;; chain, and Clojure's arity 1), so before applying a built-in the call asks
;; `vs.macros/builtin-macro-form?`, which answers false for a comparison at
;; operand count 2 or 0 — a form that is its own expansion, which re-analysis
;; would expand forever. Nil from here sends it on as the call it is.
;;
;; The USER-macro table is untouched and still consulted FIRST: rule 11's
;; fn-value path is `__vs-nsMacroGet` (m1) then `vs--ns-refer-macro` (m2),
;; both still applied through `__vs-applyMacro`. Only the BUILT-IN arm —
;; the one with a fixed, closed, 60-row table — becomes NAME dispatch.
(defn vs--lookup-macro [nm]
  (cond
    (= nm "->") nm                     (= nm "->>") nm
    (= nm "as->") nm                   (= nm "some->") nm
    (= nm "some->>") nm                (= nm "cond->") nm
    (= nm "cond->>") nm                (= nm "when") nm
    (= nm "when-not") nm               (= nm "when-let") nm
    (= nm "lazy-seq") nm               (= nm "when-first") nm
    (= nm "when-some") nm              (= nm "if-not") nm
    (= nm "if-let") nm                 (= nm "if-some") nm
    (= nm "cond") nm                   (= nm "condp") nm
    (= nm "case") nm                   (= nm "and") nm
    (= nm "or") nm                     (= nm "defn") nm
    (= nm "defn-") nm                  (= nm "defonce") nm
    (= nm "doto") nm                   (= nm "dotimes") nm
    (= nm "assert") nm                 (= nm "declare") nm
    (= nm "bound-fn") nm               (= nm "binding") nm
    (= nm "time") nm                   (= nm "async") nm
    (= nm "no-fuse") nm                (= nm "auto-explain") nm
    (= nm "comment") nm                (= nm "for") nm
    (= nm "doseq") nm                  (= nm "defmulti") nm
    (= nm "defmethod") nm              (= nm "defrecord") nm
    (= nm "extend-protocol") nm        (= nm "in") nm
    (= nm "future") nm                 (= nm "spawn") nm
    (= nm "pmap") nm                   (= nm "pmap-sync") nm
    (= nm "with-out-str") nm           (= nm "with-precision") nm
    (= nm "+>") nm                     (= nm "+>>") nm
    (= nm "x>") nm                     (= nm "x>>") nm
    (= nm "=>") nm                     (= nm "=>>") nm
    (= nm "deftest") nm                (= nm "testing") nm
    (= nm "is") nm                     (= nm "are") nm
    (= nm "when-var-exists") nm        (= nm "p/thrown?") nm
    (= nm "<") nm                      (= nm "<=") nm
    (= nm ">") nm                      (= nm ">=") nm
    (= nm "=") nm                      (= nm "not=") nm
    :else nil))

(defn vs--apply-macro [nm form]
  (vs.macros/expand-by-name nm form))

(defn vs-analyze-macro-call [form scope ns opts]
  (let [head-name (macro-head-name form)]
    (if head-name
      (let [m1 (__vs-nsMacroGet ns head-name)
            user-fn (if m1 m1 (vs--ns-refer-macro ns head-name))]
        ;; #30 L-ANALYZER (vs-read-until / do-child macro seam): re-analyze the
        ;; macroexpansion via the vs-analyze SIBLING, NOT the __vs-analyze host
        ;; bridge — the same rule vs-if(268)/vs-body(217) follow. A macro form
        ;; (cond/when/…) appearing as a do/let/loop body CHILD is re-entered
        ;; through vs-analyze-children→vs-analyze→vs-analyze-list→here; routing
        ;; the expansion back through the __vs-analyze bridge crossed the uni
        ;; dispatcher `tv`, boxing the expanded node's ANODE offset into a
        ;; NEGATIVE uni-handle. __vs-pushChild then stored that handle into the
        ;; FORM_VEC slot, and the later fromAnode deref read it as a raw slab
        ;; offset → getInt32(negative) → `memory access out of bounds`. The
        ;; sibling call lowers to intra-module `call <funcidx>`, so the
        ;; expansion's ANODE offset stays a RAW i32 on the wasm stack (no tv/fv).
        (if user-fn
          (vs-analyze (__vs-applyMacro user-fn form) scope ns opts)
          (let [bn (vs--lookup-macro head-name)]
            (if bn
              (if (vs.macros/builtin-macro-form? bn form)
                (vs-analyze (vs--apply-macro bn form) scope ns opts)
                nil)
              nil))))
      nil)))

;; ══ REGION 5 — A25-5 errors & host ══════════════════════════════
;; throw, try, new, js*, js-await, case, ns.
;;
;; Each body is the .vs port of the same-named arm of analyzeSpecial
;; (analyzer.js). It owns the dispatch (routed by form name), the shape
;; checks, the control flow, and the child-analysis recursion; node
;; construction, child analysis (`__vs-analyze` = the JS `analyze`),
;; intern, scope ops, and `parseNsForm` ride __vs-* host bridges
;; registered in analyzer.js's A25-5 wire block (style: ir.js:120-208).
;; Children analyzed through `__vs-analyze` re-enter the JS analyzer
;; under the re-entrancy guard, so every subtree stays on the JS leg in
;; both legs — only the top form's analysis logic moves here, which is
;; exactly what makes the per-form parity bar hold (the ir-port shape).

;; (throw expr) → {op:'throw', expr}. The single child rides
;; _childOpts(opts,1) (the ONLY A25-5 form that does; the rest pass opts
;; straight through). analyzer.js:976.
(defn vs-throw [form scope ns opts]
  (__vs-mkThrow (vs-analyze (__vs-formNth form 1)
                              scope ns (vs-child-opts opts 1))))

;; (try body* (catch T e cbody*)* (finally fbody*)?) → {op:'try', body,
;; catches, finally}. Walks the clauses: catch opens a child scope and
;; binds the exception (name 'e' / slot from '__e' when the binder is
;; absent — the JS asymmetry at analyzer.js:998-1002 is preserved);
;; finally and ordinary body forms accumulate in order. doWrap collapses
;; a single-form body to that form, else wraps {op:'do'}. analyzer.js:980.
;;
;; #30 B6 CATCH-WALL FIX (the `catches` accumulator migration). `catches` was
;; the LAST ANODE-children accumulator still on the legacy `__vs-arrNew` /
;; `__vs-arrPush` pair; every sibling children-producer (vs-analyze-vector
;; :132, -map :148, -set :163, vs-let-bind! :349, vs-letfn :388, vs-fn-params!
;; :576, vs-fn :678, vs-new :851) had already migrated to `__vs-newArray` /
;; `__vs-pushChild`. The emit side ALREADY assumed the migration had happened
;; here too — jit_wasm.vs:8692 and :9709 both read "catches is the
;; mkFormVec-wrapped vs-try accumulator … pushed RAW (0x7f)" — so the contract
;; was documented as true while the producer never honoured it.
;;
;; WHY IT TRAPPED (MEASURED, not inferred — probe transcript in the lane doc).
;; `__vs-arrPush` rides the GENERIC u.f2 arm, which `fv`-decodes its child: the
;; inline-emitted `__vs-mkCatch` ANODE OFFSET became a plain JS node object, so
;; the accumulator went MIXED. `__vs-mkFormVec`'s allOff check (jit_host.js:1708)
;; then failed, and the non-allOff fall-through returns a bare NEGATIVE handle
;; instead of a box_i32. But the ANODE_TRY `catches` slot is a `children` slot,
;; which `w5-emit-as … 0x7f` (jit_wasm.vs:9709) lowers with the INLINE @+16
;; unbox (`w5-uni-unbox-i32`, :2970) — so the emitted `i32.load` addressed
;; `handle + 16` ≈ 4.29 GB and trapped. Measured at the faulting instruction:
;;   u.f1 __vs-mkFormVec a0=-16101 -> r=-16116 (0xffffc10c), r+16=4294951196,
;;   memLen=111214592  ⇒  vs1.wasm funcidx 228 `vs.analyzer/vs-try` +0x191b2.
;; With `finally` alone the accumulator is EMPTY, allOff is vacuously true, and
;; mkFormVec returns a real FORM_VEC offset — which is exactly why
;; `(try 1 (finally 2))` passed while EVERY catch form (including an
;; empty-body catch) trapped.
;;
;; THE FIX IS THE MIGRATION, NOT A GUARD. `__vs-pushChild` normalizes the child
;; to a node/form offset at the ABI seam (`_normChildOff` → `knc.anodeChildOff`,
;; jit_host.js:1560) instead of `fv`-decoding it, so the accumulator stays
;; all-offset, allOff succeeds, and mkFormVec returns `tv(formVecCreate …)` — a
;; box_i32 whose @+16 payload IS the FORM_VEC offset the children slot wants.
;; That is the same seam contract the sibling producers already ride, and the
;; same failure family jit_host.js:1719-1729 records for `_childListRet`
;; ("returned -895 and vs-analyze-call trapped … at vs1 funcidx 208 +0x1649a —
;; the i32.load two instructions after this bridge's u.f6").
;;
;; WAVE-9 A9: `body` MOVED TOO, and `__vs-arrNew` is retired with it. The
;; stanza that stood here said `body` had to stay on the JS array because
;; `__vs-doWrap` reads `.length` and `[0]` off one. That named a property of
;; the CONSUMER and then treated it as a property of the producer. The consumer
;; was the unit.
;;
;; `vs--do-wrap` (:4901) turned out to need NO port: its `__vs-isNumber`
;; discriminant already carries a NEGATIVE-handle arm, and `vs--analyze-tail`
;; (:4880) already hands it a `reader-accum-new`. So the accumulator arm has
;; been serving EVERY catch body and EVERY `finally` leg of this same function
;; all along — the JS-array arm existed only because `body` alone still fed it
;; one. `body` now takes the path its own siblings already ran; the empty-body
;; case is the finally-alone case, where mkFormVec's allOff is vacuously true.
;; (`vs-case`'s `clauses` moved in the same change; its consumer
;; `case-build` :1438 DID need the port — see the disposition at :3460.)
(defn vs-try [form scope ns opts]
  (let [body    (reader-accum-new)
        catches (reader-accum-new)
        n       (__vs-formCount form)]
    (loop [i 1 fin nil]
      (if (>= i n)
        (__vs-mkTry (vs--do-wrap body) (vs--form-vec catches) fin)
        (let [f (__vs-formNth form i)]
          (if (and (__vs-isList f) (__vs-isSym (__vs-formNth f 0)))
            (let [h (__vs-symName (__vs-formNth f 0))]
              (cond
                (= h "catch")
                (let [exType   (__vs-formNth f 1)
                      bindSym  (__vs-formNth f 2)
                      cScope   (scope-child scope)
                      bindName (if (__vs-isSym bindSym) (__vs-symName bindSym) "e")
                      bindSlot (if (__vs-isSym bindSym)
                                 (scope-bind-catch cScope (__vs-symName bindSym))
                                 (scope-bind-catch cScope "__e"))
                      cType    (cond
                                 (__vs-isKeyword exType) (name exType)   ;; P40: core name (KO/slab/KS) — retires __vs-kwName
                                 (__vs-isSym exType)     (__vs-symName exType)
                                 :else "default")
                      cBody    (vs--analyze-tail f 3 cScope ns opts)]
                  ;; #30 B6 CATCH-WALL FIX: pushChild (offset-preserving), NOT
                  ;; arrPush (fv-decodes the ANODE offset into a JS object and
                  ;; breaks mkFormVec's allOff check). See the vs-try header.
                  (reader-accum-push catches
                    (__vs-mkCatch cType bindName bindSlot (vs--do-wrap cBody)))
                  (recur (inc i) fin))

                (= h "finally")
                (recur (inc i) (vs--do-wrap (vs--analyze-tail f 1 scope ns opts)))

                :else
                (do (reader-accum-push body (vs-analyze f scope ns opts))
                    (recur (inc i) fin))))
            (do (reader-accum-push body (vs-analyze f scope ns opts))
                (recur (inc i) fin))))))))

;; (new C args*) → {op:'new', class, args}. class is the qualified-or-bare
;; symbol name, else String(form[1]); symNs returns nil (not "") for the
;; bare case so the VS truthiness matches JS. analyzer.js:1030.
(defn vs-new [form scope ns opts]
  (let [classSym (__vs-formNth form 1)
        leg      (if (__vs-isSym classSym) (vs--leg-class (__vs-symNs classSym) (__vs-symName classSym) ns) nil)]
    (if leg
      (vs--leg-new leg form 2 scope ns opts)                 ;; 2026-09-26 (S8): a deftype / js/Error (vs--leg-class)
      (vs--host-new form scope ns opts))))
(defn vs--host-new [form scope ns opts]
  (let [classSym  (__vs-formNth form 1)
        className (if (__vs-isSym classSym)
                    (if (__vs-symNs classSym)
                      (str (__vs-symNs classSym) "/" (__vs-symName classSym))
                      (__vs-symName classSym))
                    (__vs-toStr classSym))
        ;; #30 B6-U6e (wave-4): collect the ctor args via newArray+pushChild+mkFormVec
        ;; (the offset-preserving accumulator — pushChild un-boxes each child) instead of
        ;; __vs-analyzeTail (which returns a .map'd JS-array HANDLE that crosses tv). Same
        ;; semantics as analyzeTail (plain opts, from index 2) so it matches the JS arm; under
        ;; the cluster the args operand now reaches __vs-mkNew as a slab FORM_VEC → the native
        ;; ANODE_NEW ac2 arm. Byte-inert default (this .vs body runs only under VS_ANALYZER_WASM).
        n         (__vs-formCount form)
        args      (reader-accum-new)]
    (loop [i 2]
      (if (< i n)
        (do (reader-accum-push args (vs-analyze (__vs-formNth form i) scope ns opts))
            (recur (+ i 1)))
        (__vs-mkNew className (vs--form-vec args))))))

;; (ns name clauses*) → {op:'ns', name, context}. analyzeNs ignores
;; scope/opts — so do we. analyzer.js:1065.
;;
;; WAVE 9 LANE A9 unit 1 (2026-09-10): the ns-form parse is NATIVE here.
;; `__vs-parseNsForm` was a u.f1 host call whose body (analyzer_host.vs:740
;; → scope_host.vs parseNsFormE) ROUTES to `vs.analyzer-scope/parse-ns-form`
;; — native end to end since wave 6 lane R unit 2 — throws "Expected (ns ...)
;; form" when that returns nil, and on the Node leg wraps the NSCTX offset in
;; the Node-side view (`nsctxMintFrom`). MEASURED on the landed pair's armed
;; cut (z-selfcompile-wasmtime --armed --real, 2026-09-10 ~3:58 PM ET): this
;; call was the FIRST host crossing of `vs-analyze-all` on all 8 bake-corpus
;; files (`analyze TRIPS vs.analyzer/__vs-parseNsForm`). `vs--parse-ns-form`
;; is the member call the pair compiles in-module, keeping the throw through
;; the `__vs-throwErr` spelling every other throw in this file uses
;; (vs-unported-throw). `__vs-mkNs` is the in-module ANODE_NS ctor
;; (intern.vs:254; the census carries no host site for it). On the Node leg
;; the jit.vs twin (:1412) reads `_c.name` off its operand, so this node's
;; `name` is populated only where the operand is the view — `vs-analyze-ns`,
;; the program driver, unchanged below; `vs-ns` is reached on the Node leg
;; only by a direct `analyze` of a top-level (ns …) form outside
;; analyzeProgram, and no shipped path does that (bin/lib and the .vs tests:
;; measured, zero).
(defn vs--parse-ns-form [form]
  (let [ctx (vs.analyzer-scope/parse-ns-form form)]
    (if (nil? ctx)
      (__vs-throwErr "Expected (ns ...) form")
      ctx)))

(defn vs-ns [form scope ns opts]
  (__vs-mkNs (vs--parse-ns-form form)))

;; (js* template args*) → {op:'js*', template, args}. The template
;; (form[1]) is carried VERBATIM, never analyzed. analyzer.js:2936.
(defn vs-js* [form scope ns opts]
  (__vs-mkJsStar (__vs-formNth form 1)
                 (vs--form-vec (vs--analyze-tail form 2 scope ns opts))))

;; (js-await expr) → {op:'js-await', expr}. analyzer.js:2942.
(defn vs-js-await [form scope ns opts]
  (__vs-mkJsAwait (vs-analyze (__vs-formNth form 1) scope ns opts)))

;; (case expr v r ... default?) lowered to a nested if/= chain — NO new
;; IR node (analyzer.js:2946). DORMANT in the live path: `case` is a
;; BUILTIN_MACRO (macros.js:4352) and not a SPECIAL_FORM (analyzer.js:
;; 59-68), so analyze() never routes here; this arm is reachable only via
;; a direct analyzeSpecial('case') / dispatch-table call. Ported for
;; faithful parity with the surviving switch arm; the nested-if fold is
;; bridged (case-build) the way ir.vs bridges its array folds, while
;; the clause-collection walk (the real parse) stays here.
(defn vs-case [form scope ns opts]
  (let [expr    (vs-analyze (__vs-formNth form 1) scope ns opts)
        n       (__vs-formCount form)
        clauses (reader-accum-new)]
    (loop [i 2 dflt nil]
      (if (>= i n)
        (case-build expr clauses (if dflt dflt (__vs-mkLiteralNode nil)))
        (if (= i (- n 1))
          (recur n (vs-analyze (__vs-formNth form i) scope ns opts))
          (let [testVal (vs-analyze (__vs-formNth form i) scope ns opts)
                then    (vs-analyze (__vs-formNth form (inc i)) scope ns opts)]
            (reader-accum-push clauses (clause-pair testVal then))
            (recur (+ i 2) dflt)))))))

;; ══ REGION 6 — types & protocols on the wasm leg ═════════════════
;; 2026-09-26 (S8): defprotocol / deftype / extend-type LOWER to ordinary .vs through the macros.vs
;; expanders (`expand-defprotocol-leg` / `expand-deftype-leg` / `expand-extend-type-leg`, the design
;; note above them) and are analyzed as the forms they expand to. The A25-6 bodies that stood here
;; built `($.defprotocol …)` / `($.deftype …)` / `($.extend_type …)` call nodes and a `js*` dispatch
;; body for the JS runtime's registries (the G8 decision) — a runtime deleted at the flip, so on this
;; leg those forms gapped or tripped; they, the ->Type factory builder and the field-metadata readers
;; that fed `$.deftype` are removed with it. A bad-shape form still returns nil → the canonical error.

(defn vs-defprotocol [form scope ns opts]
  ;; 2026-09-26 (S8): the wasm leg's lowering (macros.vs expand-defprotocol-leg) — an atom registry and
  ;; one dispatch defn per method, analyzed as ordinary forms. Was a `($.defprotocol …)` def plus a
  ;; `js*` dispatch body per method over the deleted JS runtime (the emit gapped on it: MEASURED
  ;; `V 9 0 3649 vs.jit-wasm/__vs-w-gap`, compiler_bugs_test on the base fixed point cf09c12b).
  (let [name-sym (__vs-jsNth form 1)]
    (if (not (__vs-isSym name-sym))
      nil
      (let [proto-name (__vs-symName name-sym)]
        (vs-analyze (vs.macros/expand-defprotocol-leg (str (vs.analyzer-scope/nsc-name ns) "/" proto-name) proto-name form)
                    scope ns opts)))))

(defn vs-deftype [form scope ns opts]
  ;; 2026-09-26 (S8): the wasm leg's lowering (macros.vs expand-deftype-leg) — the type's key, a map-
  ;; building `T--vs-new`, `->T`, and an extend-type for inline impls. Was `($.deftype …)` over the
  ;; deleted JS runtime (MEASURED `RUN-TRIP form 1 deftype` on the base fixed point cf09c12b). Each
  ;; field name is noted in the ns (`--vs-field/<name>`) for the property rule (vs--prop-get-node).
  (let [name-sym (__vs-jsNth form 1)]
    (if (not (__vs-isSym name-sym))
      nil
      (let [type-name (__vs-symName name-sym)
            field-vec (__vs-jsNth form 2)]
        (if (not (__vs-isVector field-vec))
          nil
          (let [n (__vs-formCount field-vec)]
            (loop [i 0]
              (when (< i n)
                (let [f (__vs-formNth field-vec i)]
                  (when (__vs-isSym f)
                    (vs.analyzer-scope/nsc-add-def! ns (str "--vs-field/" (__vs-symName f)))))
                (recur (inc i))))
            (vs-analyze (vs.macros/expand-deftype-leg (str (vs.analyzer-scope/nsc-name ns) "/" type-name) type-name form)
                        scope ns opts)))))))

;; ── extend-type ─────────────────────────────────────────────────
(defn vs--leg-builtin-key [k] (if (or (= k "object") (= k "default")) "default" k))
;; the extend-type type spec as a type-key FORM (2026-09-26, S8): a deftype of this ns is its own
;; symbol (its var holds the key string), as is a qualified symbol (another ns's deftype); js/X and a
;; bare built-in name are the key string of the value's kind (`vs--js-type-key`: String -> "string"…);
;; Object / default / a non-symbol spec (nil) are "default" — analyzeExtendType's rule.
(defn vs--leg-type-key [type-spec ns]
  (if (__vs-isSym type-spec)
    (let [ts-ns (__vs-symNs type-spec)
          ts-name (__vs-symName type-spec)]
      (cond
        (= ts-ns "js") (vs--leg-builtin-key (vs--js-type-key ts-name))
        ts-ns type-spec
        (vs.analyzer-scope/nsc-defs-has? ns (str ts-name "--vs-new")) type-spec
        :else (vs--leg-builtin-key (vs--js-type-key ts-name))))
    "default"))

(defn vs-extend-type [form scope ns opts]
  ;; 2026-09-26 (S8): the wasm leg's lowering (macros.vs expand-extend-type-leg) — one swap! per method
  ;; into the protocol's atom. Was `($.extend_type …)` over the deleted JS runtime.
  (vs-analyze (vs.macros/expand-extend-type-leg (vs--leg-type-key (__vs-jsNth form 1) ns) form) scope ns opts))

;; ══ REGION 7 — reserved (scope-module integration) ══════════════
;; A25-7 ports analyzer_scope.js in ITS OWN file (analyzer_scope.vs).
;; This region exists only for any thin glue that proves necessary
;; at integration; lanes do not write here.

;; ══ REGION S8 — the self-host dispatch spine (vs-in-vs lane) ════════
;;
;; The analog of ir.vs's vs-emit-ir-inner: the SINGLE .vs entry the JS
;; analyze() routes to at depth 0, and the target the de-delegating
;; recursion bridges (vs-analyze / __vs-analyzeChild / __vs-analyzeChildren
;; / __vs-analyzeTail / __vs-analyzeAll / __vs-analyzeFnArity) re-enter. It
;; ports analyze()'s form-kind dispatch + analyzeList()'s head dispatch +
;; analyzeSpecial()'s switch, calling the REGION 1-6 bodies IN-FRAME and
;; recursing through ITSELF — so a ported subtree never bounces to the JS
;; arm (that is exactly what the S8 armed gate catches). Node construction
;; stays on the host bridges (analyzer nodes are plain JS objects — the
;; parity bar; a VS map literal would not deep-equal the JS arm).
;;
;; NOT carried (fall to __vs-analyzeJs, like ir.vs's :else): the (.. obj …)
;; threading sugar and the WIT/WASM (ns …) synthesis — neither is reached
;; from the S8 corpus (the analyzer analog of ir's empty-collection note).
;; Direct let/loop DESTRUCTURING bindings also fall back (the
;; expandDestructure path is JS — REGION 2's documented fence); fn-param
;; destructuring IS carried (it rides expand-destructure + a synthetic
;; (let …) re-analyzed in .vs).

;; vs-dispatch-special — analyzeSpecial()'s switch (analyzer.js:1051). A
;; nil from a ported body (malformed input / unported binding shape) falls
;; the form back to the JS arm, exactly as analyzeSpecial's Lane-0 hook
;; does (core.vs G6). `case` is intentionally absent — it is a macro, not a
;; SPECIAL_FORM, so analyzeList never routes it here (vs-case is exercised
;; by direct dispatch-table call only).
(defn vs-dispatch-special [name form scope ns opts]
  (let [r (cond
            (= name "def")          (vs-def form scope ns opts)
            (= name "fn")           (vs-fn form scope ns opts)
            (= name "fn*")          (vs-fn* form scope ns opts)
            (= name "let")          (vs-let form scope ns opts)
            (= name "let*")         (vs-let* form scope ns opts)
            (= name "if")           (vs-if form scope ns opts)
            (= name "do")           (vs-do form scope ns opts)
            (= name "loop")         (vs-loop form scope ns opts)
            (= name "loop*")        (vs-loop* form scope ns opts)
            (= name "recur")        (vs-recur form scope ns opts)
            (= name "quote")        (vs-quote form scope ns opts)
            (= name "syntax-quote") (vs-syntax-quote form scope ns opts)
            (= name "throw")        (vs-throw form scope ns opts)
            (= name "try")          (vs-try form scope ns opts)
            (= name "new")          (vs-new form scope ns opts)
            (= name "set!")         (vs-set! form scope ns opts)
            (= name "ns")           (vs-ns form scope ns opts)
            (= name "var")          (vs-var form scope ns opts)
            (= name "js*")          (vs-js* form scope ns opts)
            (= name "js-await")     (vs-js-await form scope ns opts)
            (= name "letfn")        (vs-letfn form scope ns opts)
            (= name "defprotocol")  (vs-defprotocol form scope ns opts)
            (= name "deftype")      (vs-deftype form scope ns opts)
            (= name "extend-type")  (vs-extend-type form scope ns opts)
            :else nil)]
    (if (nil? r)
      (vs-unported-throw form)
      r)))

;; ══ 2026-09-26 (S8) — the constructor and property forms the wasm leg lowers ══════════════════════
;; `(T. a …)` / `(new T a …)` of a deftype of this ns → `(T--vs-new a …)` (macros.vs expand-deftype-leg);
;; three JS host classes, computation wearing a host API (vs/CLAUDE.md pile A), are .vs here:
;;   `(js/Error. msg)` → `(ex-info msg {})` — the error value this leg throws and catches (MEASURED
;;     `(throw (js/Error. "boom"))` traps `LEG!h.n1` in a linked program; `(throw (ex-info "boom" {}))`
;;     is caught with its message);
;;   a Date on this leg is its EPOCH MILLIS: `(js/Date.)` → `(System/currentTimeMillis)`; `(js/Date. x)`
;;     → x when x is a number, UTC ISO-8601 text parsed to millis, anything else a throw (macros.vs
;;     expand-js-date-leg);
;;   `(js/URL. s)` → the parsed field map (macros.vs expand-js-url-leg).
;; Else nil: the host `new` stays.
(defn vs--leg-class [sns c ns]
  (cond
    (and (nil? sns) (vs.analyzer-scope/nsc-defs-has? ns (str c "--vs-new"))) c
    (and (= sns "js") (or (= c "Error") (= c "Date") (= c "URL"))) (str "js/" c)
    :else nil))
;; (no method interop here: a member that calls h.c0-2 is dropped by THE LINK's DROP_HC rule and keeps
;; the template's body — a new member has none, so it would not exist: MEASURED, a gen-1 with the
;; `.endsWith` / `.slice` spelling tripped `X 2 0 1745 vs.analyzer/vs--leg-ctor-name` on every program)
(defn vs--leg-ctor-name [head ns]       ;; the head `T.` / `js/Error.` of a constructor call the leg lowers
  (let [nm (__vs-symName head)
        n  (__vs-strLen nm)]
    (if (and (> n 1) (__vs-strEndsWith nm ".") (not (__vs-strStartsWith nm ".")))
      (vs--leg-class (__vs-symNs head) (subs nm 0 (- n 1)) ns)
      nil)))
(defn vs--leg-new [cname form start scope ns opts]
  (let [arg? (> (__vs-formCount form) start)]
    (cond
      (and (= cname "js/Date") (not arg?))
        (__vs-mkCall (__vs-nodeVar (__vs-internId "System/currentTimeMillis") "System/currentTimeMillis")
                     (vs--form-vec (reader-accum-new)))
      (= cname "js/Date") (vs-analyze (vs.macros/expand-js-date-leg (__vs-formNth form start)) scope ns opts)
      (= cname "js/URL") (vs-analyze (vs.macros/expand-js-url-leg (__vs-formNth form start)) scope ns opts)
      :else
        (vs-analyze
          (if (= cname "js/Error")
            (__vs-makeList (vs--acc3 (__vs-sym "ex-info")
                                     (if arg? (__vs-formNth form start) "")
                                     (__vs-makeList (vs--acc1 (__vs-sym "hash-map")))))
            (__vs-makeList (__vs-jsConcat (vs--acc1 (__vs-sym (str cname "--vs-new"))) (vs--form-slice form start))))
          scope ns opts))))

;; the property names the leg's host property read (`h.g`) serves besides the `_`-prefixed builder
;; slots — the bake's 'h.g' table (vs/scripts/p23-bake-boot.mjs:2954-3099, 114 names: these 56 plus
;; 58 beginning `_`), which the bake drew from the corpus's own `.-` sites.
(defn vs--hg-served? [k]
  (or (__vs-strStartsWith k "_")
    (= k "allowUnresolved") (= k "args") (= k "arities") (= k "bind") (= k "bindSlot") (= k "bindings")
    (= k "body") (= k "budget") (= k "catches") (= k "class") (= k "closedOver") (= k "defName") (= k "doc")
    (= k "else") (= k "expr") (= k "fields") (= k "finalized") (= k "finally") (= k "fn") (= k "form")
    (= k "forms") (= k "id") (= k "impure") (= k "init") (= k "items") (= k "k") (= k "keys") (= k "length")
    (= k "loc") (= k "macros") (= k "meta") (= k "method") (= k "multi") (= k "name") (= k "nameId")
    (= k "ns") (= k "op") (= k "params") (= k "prop") (= k "pure") (= k "readCond") (= k "rest")
    (= k "selfSlot") (= k "slot") (= k "structPath") (= k "target") (= k "template") (= k "test")
    (= k "then") (= k "type") (= k "v") (= k "val") (= k "vals") (= k "value") (= k "variadic") (= k "zone")))
;; `(.-k x)`: a property `h.g` does not serve is a MAP KEY on this leg — `(get x :k)` (MEASURED: `.-age`
;; of a map tripped `RUN-TRIP … ?`; compiler_bugs_test's bug4 asks `(.-foo m)` = `(:foo m)`). A served
;; name stays the host read — unless it is a field of a deftype of this ns (Person's `name`,
;; compiler_bugs's MyType `length`): then a map reads its key and anything else the host property
;; (`h.g`'s `name` arm traps on a map). A compound target is bound once first.
(defn vs--prop-get-node [k tform scope ns opts]
  (cond
    (not (vs--hg-served? k))
      (__vs-mkCall (__vs-nodeVar (__vs-internId "get") "get")
                   (vs--form-vec (vs--acc2 (vs-analyze-child tform scope ns opts 1)
                                           (__vs-mkLiteralNode (__vs-keyword k)))))
    (not (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-field/" k)))
      (__vs-mkInteropProp k (vs-analyze-child tform scope ns opts 1))
    (__vs-isSym tform)
      (__vs-mkIf (vs-analyze (__vs-makeList (vs--acc2 (__vs-sym "map?") tform)) scope ns opts)
                 (vs-analyze (__vs-makeList (vs--acc3 (__vs-sym "get") tform (__vs-keyword k))) scope ns opts)
                 (__vs-mkInteropProp k (vs-analyze-child tform scope ns opts 1)))
    :else
      (vs-analyze (__vs-makeList (vs--acc3 (__vs-sym "let")
                                           (__vs-makeVector (vs--acc2 (__vs-sym "o__") tform))
                                           (__vs-makeList (vs--acc2 (__vs-sym (str ".-" k)) (__vs-sym "o__")))))
                  scope ns opts)))

;; A wide call of four variadic core fns, nested into the widths the leg serves (2026-09-26, S8). A linked
;; program reaches `assoc` / `conj` / `dissoc` / `hash-map` through per-arity rows; past them the call
;; falls into a JS-era core.vs arm or gaps. MEASURED on the S8 gen-1: `(assoc m :a 1 :b 2 :c 3)` trips
;; `RUN-TRIP … vs.core/__vs-assocSlabArm`, 9 arguments gap the emit; `(conj [] 1 2 3 4)` trips
;; `__vs-conjSlabArm`; `(dissoc m :a :b)` trips `__vs-hmDissocArm`; `(hash-map …)` of 10 arguments gaps;
;; 5 / 3 / 2 / 8 arguments run. So `(assoc m k1 v1 k2 v2 k3 v3 …)` → `(assoc (assoc m k1 v1 k2 v2) k3 v3 …)`
;; (and on, recursively), `(conj c a b c …)` → `(conj (conj c a b) c …)`, `(dissoc m a b …)` →
;; `(dissoc (dissoc m a) b …)`, `(hash-map k1 v1 … k5 v5 …)` → `(assoc (hash-map k1 v1 … k4 v4) k5 v5 …)`,
;; `(vector a … f g …)` → `(conj (vector a … f) g …)` (7 arguments trip `__vs-eveVectorRaw`; 6 run).
;; Not `list`: 9 arguments gap (8 run), and no fold at these widths keeps a LIST (a cons chain is a seq,
;; not `list?`) — a named remainder, as is a defn of 9 fixed params (MEASURED: gaps; 8 run).
;; Arguments evaluate in the same left-to-right order. Only the core fns: a local or a def of this ns of
;; the same name is called as written.
(defn vs--leg-nest-cut [nm]              ;; forms kept in the inner call (head + args), 0 = not nested
  (cond (= nm "assoc") 6 (= nm "conj") 4 (= nm "dissoc") 3 (= nm "hash-map") 9 (= nm "vector") 7 :else 0))
(defn vs--leg-nest? [head form scope ns]
  (let [nm (__vs-symName head)
        cut (vs--leg-nest-cut nm)]
    (and (> cut 0) (> (__vs-formCount form) cut) (not (__vs-symNs head))
         (nil? (scope-local scope nm)) (not (vs.analyzer-scope/nsc-defs-has? ns nm)))))
(defn vs--leg-nest-form [head form]
  (let [nm  (__vs-symName head)
        cut (vs--leg-nest-cut nm)
        inner (loop [i 0 acc (reader-accum-new)]
                (if (< i cut) (recur (+ i 1) (reader-accum-push acc (__vs-formNth form i))) acc))]
    (__vs-makeList (__vs-jsConcat (vs--acc2 (cond (= nm "hash-map") (__vs-sym "assoc")
                                                  (= nm "vector") (__vs-sym "conj")
                                                  :else head)
                                            (__vs-makeList inner))
                                  (vs--form-slice form cut)))))

;; vs-analyze-list-tail — analyzeList()'s post-special tail: keyword-as-fn,
;; interop (.method / .-prop), constructor (Foo. / js/Foo.), regular call
;; (analyzer.js:984-1046). Children recurse via the de-delegating bridges
;; (so they carry on the .vs leg). A qualified-symbol head that is not a
;; constructor falls to the call path — the self-contained S8 corpus carries
;; no qualified macros, so this matches analyzeList's outcome.
(defn vs-analyze-list-tail [head form scope ns opts]
  (cond
    (__vs-isKeyword head)
      ;; P18 survivor fix (keyword-as-fn wasm OOB): args ride the SANCTIONED
      ;; newArray/pushChild accumulator (the vs-new/recur migration template) —
      ;; __vs-arr2 produced a JS-array HANDLE whose negative i32 the native
      ;; __vs-mkFormVec arm loaded as a slab offset (the fn[265] memory-OOB
      ;; trap). pushChild threads the accumulator; mkFormVec sees the raw
      ;; kernel-vec offset on both legs.
      (let [target (vs-analyze-child (__vs-formNth form 1) scope ns opts 1)
            args (reader-accum-push (reader-accum-push (reader-accum-new) target)
                                 (__vs-mkLiteralNode head))
            args (if (> (__vs-formCount form) 2)
                   (reader-accum-push args (vs-analyze-child (__vs-formNth form 2) scope ns opts 2))
                   args)]
        (__vs-mkCall (__vs-nodeVar (__vs-internId "get") "get") (vs--form-vec args)))
    (and (__vs-isSym head) (not (__vs-symNs head))
         (__vs-strStartsWith (__vs-symName head) ".")
         (> (__vs-strLen (__vs-symName head)) 1))
      (let [hn (__vs-symName head)]
        (if (__vs-strStartsWith hn ".-")
          (vs--prop-get-node (__vs-substr hn 2) (__vs-formNth form 1) scope ns opts)
          (__vs-mkInterop (__vs-substr hn 1) (vs-analyze-child (__vs-formNth form 1) scope ns opts 1)
            (vs-analyze-children form scope ns opts 2 true))))
    (and (__vs-isSym head) (vs--leg-ctor-name head ns))
      (vs--leg-new (vs--leg-ctor-name head ns) form 1 scope ns opts)
    (and (__vs-isSym head) (vs--leg-nest? head form scope ns))
      (vs-analyze (vs--leg-nest-form head form) scope ns opts)
    (and (__vs-isSym head) (__vs-ctorClassName head ns))
      (__vs-mkNew (__vs-ctorClassName head ns)
        (vs-analyze-children form scope ns opts 1 true))
    :else
      (vs-analyze-call form scope ns opts)))

;; ══ P6 Slice-C — native unported-form throw (porting-but-for-real-this-time) ══
;; Replaces the retired __vs-analyzeJs bridge (which threw via _describeForm).
;; The message must carry the form head name so analyzer_test's "error from
;; unresolved symbol includes location" (asserts the symbol name is in e.message)
;; stays green: a symbol form → its own name; a list form → its head's name.
(defn vs-unported-throw [form]
  ;; P18 survivor fix (error-loc): route through the __vs-throwErr HOST bridge
  ;; instead of (throw (ex-info …)) — the wasm value-position IRThrow arm is a
  ;; deliberate `unreachable` trap (P17c Lane 3-C: "the thrown value is
  ;; unobservable absent a handler"), but analyzer_test's resolve-error case
  ;; OBSERVES the message host-side. A plain host call throws a real JS Error
  ;; carrying the form-head name on BOTH legs; message text unchanged.
  (__vs-throwErr
    (str "vs-analyze: unported form "
         (let [h (if (__vs-isList form) (__vs-formNth form 0) form)]
           (if (__vs-isSym h) (__vs-symName h) "?")))))

;; ══ P6 Slice-E — case fold (clausePair + caseBuild) ═══════════════════════
;; clausePair's ONLY consumer is caseBuild (proven whole-tree), so the pair
;; representation is free to change from the JS `{test,then}` object (a HAMT in
;; .vs, not a JS object) to a positional 2-element record via vs--acc2 (was
;; __vs-jsArr — wave-7 lane A unit 3a);
;; caseBuild reads it with __vs-formNth 0/1 (the rep-aware twin —
;; `__vs-nth` is core nth and does NOT resolve an accumulator handle).
;; WAVE-9 A9: the OUTER `clauses` now reads through the same twins
;; (`vs--acc-count` / `__vs-formNth`, was `__vs-len` / `__vs-nth`). This
;; function held two representations at once — rep-aware on the inner clause,
;; handle-blind on the outer list — and that asymmetry was the single thing
;; pinning vs-case's producer to a `js/Array.of`. The twins already served JS
;; arrays, so the swap is strictly widening. caseBuild builds the same nested if/=
;; node fold the JS bridge did, via the plain-JS-object node ctors __vs-mkIf /
;; __vs-mkCall / __vs-nodeVar + __vs-internId (all already .vs-callable). Byte-parity
;; with A('if',{test:A('call',{fn:A('var',{id:intern('='),name:'='}),args:[expr,test]}),then,else}).
(defn clause-pair [test then]
  (vs--acc2 test then))

(defn case-build [expr clauses defaultExpr]
  (loop [j (- (vs--acc-count clauses) 1) result defaultExpr]
    (if (>= j 0)
      (let [clause (__vs-formNth clauses j)]
        (recur (- j 1)
               (__vs-mkIf
                 ;; the node ctors' `args`/`children` argument stays a REAL JS
                 ;; array (`__vs-arr2` = `js/Array.of`): `-childArr` resolves a
                 ;; handle for the ARITY check, but `mkCall` then stores the raw
                 ;; value on the node's `args` field and `_mkAnodeNode` pushes it
                 ;; as a slot. `__vs-jsArr` built READER FORMS (mk-list/mk-vec
                 ;; consumers, all resolving) — the node-children builders were
                 ;; always `__vs-newArray`/`__vs-pushChild` (unit 2), so this is
                 ;; the one place the two populations met.
                 (__vs-mkCall (__vs-nodeVar (__vs-internId "=") "=")
                              (vs--acc2 expr (__vs-formNth clause 0)))
                 (__vs-formNth clause 1)
                 result)))
      result)))

;; ══ P6 Slice-G — recurValidate (scope loop/fn-ancestor walk) ═══════════════
;; Ports analyzer_host.js:959 `__vs_recurValidate` (called at vs-recur:425).
;; The JS walks `scope.parent` while neither isLoop nor isFn, and throws
;; `recur outside of loop or fn` when the chain runs out. It reads scope.isLoop /
;; scope.isFn / scope.parent — the SAME JS-object interop reads analyzer_scope.vs
;; scope-lookup already performs natively (`(.-isFn scope)` :80, `(.-parent scope)`
;; :77) and ns-resolve does over NsContext (`(.-name ctx)`), so this is "reading
;; through" the EXISTING .vs-callable surface, NOT a new bridge (rule 16): no
;; `__vs-scopeParent`/`__vs-scopeIsLoop`/`__vs-scopeIsFn` bridge is introduced.
;; The isLoop/isFn getters return real booleans (scope_host.js:872-873 JS backing
;; false/false; the slab-primary wrapper returns `_slot… !== 0` — also boolean),
;; so `(not …)` is faithful. `(and s …)` short-circuits before the interop read
;; when s is nil (root's `.-parent` is nil), matching `while (s && …)`. Side
;; effect only (the throw); nil return on the found-ancestor branch is parity-safe
;; (the call site `(recur-validate scope)` discards the value).
(defn recur-validate [scope]
  (loop [s scope]
    (if (and s (not (vs.analyzer-scope/sc-loop? s)) (not (vs.analyzer-scope/sc-fn? s)))
      (recur (vs.analyzer-scope/sc-parent s))
      (when (nil? s)
        (throw (ex-info "recur outside of loop or fn" nil))))))

;; ══ P6 Slice-H — effectiveBody (destructure → synthetic let-wrap) ══════════
;; Ports analyzer_host.js:1017 `__vs_effectiveBody` (called at vs-fn-arity:604).
;; JS: if no destructuring pairs → return bodyForms; else flatten the pairs into a
;; reader `[s0 e0 s1 e1 …]` vector, wrap the body (single form as-is, else
;; `(do …bodyForms)`) in a synthetic `(let bindVec letBody)`, and return it as a
;; 1-element form array. The `_resolveAccum` the JS does defensively is subsumed by
;; the resolve-aware substrate: `__vs-jsLen`/`__vs-jsNth` (form_runtime resolveAccum),
;; `__vs-makeVector`/`__vs-makeList` (`_itemsArray` resolves handles), `__vs-jsConcat`
;; (resolveAccum both args). `destruct` (vs-fn-arity:565 `__vs-newArr`) is a vec-accum
;; handle only when the producer is active; `body-forms` (vs-fn-arity:672/677
;; `__vs-formSlice`) is always a plain array — both are read resolve-aware, so this
;; is byte-inert on the accum-off (VS_BOOT_ARTIFACTS) leg and correct on either.
;; `__vs-makeVector` brands `_type='vector'` exactly like the JS `bindVec._type`
;; (form_runtime.js:117 `_jsBrand`) / builds a slab FORM_VEC when slab-forms are
;; live — the SAME polymorphic shape mkFormVec produces elsewhere in this file; the
;; caller re-analyzes the let-form to an ANODE so representation is parity-inert.
(defn effective-body [destruct-bindings body-forms]
  (if (= (__vs-jsLen destruct-bindings) 0)
    body-forms
    (let [flat (reader-accum-new)]
      (loop [i 0]
        (when (< i (__vs-jsLen destruct-bindings))
          (let [pair (__vs-jsNth destruct-bindings i)]
            (vs--acc-push flat (__vs-jsNth pair 0))
            (vs--acc-push flat (__vs-jsNth pair 1)))
          (recur (+ i 1))))
      (let [bind-vec (__vs-makeVector flat)
            let-body (if (= (__vs-jsLen body-forms) 1)
                       (__vs-jsNth body-forms 0)
                       (__vs-makeList (__vs-jsConcat (vs--acc1 (__vs-sym "do")) body-forms)))]
        (vs--acc1 (__vs-makeList (vs--acc3 (__vs-sym "let") bind-vec let-body)))))))

;; ══ P6 Slice-B — pure-logic helper ports (porting-but-for-real-this-time) ══
;; Native .vs bodies for three consumer-read helpers whose JS bridges
;; (analyzer_host.js __vs_simpleBindings :1014, __vs_letfnSpecsValid :1016,
;; __vs_isThreadingDots :1519) are pure shape checks over already-native
;; substrate (isVector/isList/isSym/len/nth/symName/symNs/formNth/formCount).
;; Defining them here makes the $ns Proxy resolve `vs.analyzer/__vs-X` to these
;; siblings instead of the munged runtime bridge, so the three registrations
;; become dead and are deleted+banked (−3) IN THE SAME COMMIT that regens this
;; artifact. Bodies mirror the JS verbatim; only used inside `if` guards, so
;; the nil-vs-false false-branch return is parity-safe.
(defn simple-bindings [b]
  (if (and (__vs-isVector b) (= 0 (bit-and (__vs-len b) 1)))
    (loop [i 0]
      (if (< i (__vs-len b))
        (if (__vs-isSym (__vs-nth b i))
          (recur (+ i 2))
          false)
        true))
    false))

(defn letfn-specs-valid [specs]
  (if (__vs-isVector specs)
    (loop [i 0]
      (if (< i (__vs-len specs))
        (let [spec (__vs-nth specs i)]
          (if (and (__vs-isList spec)
                   (__vs-isSym (__vs-nth spec 0))
                   (__vs-isVector (__vs-nth spec 1)))
            (recur (+ i 1))
            false))
        true))
    false))

(defn threading-dots? [form]
  (let [head (__vs-formNth form 0)]
    (and (__vs-isSym head)
         (not (__vs-symNs head))
         (= (__vs-symName head) "..")
         (>= (__vs-formCount form) 3))))

;; ══ P6 Slice-G — expandDestructure port (onto reader-form ctors + a threaded
;; per-call temp counter) ═══════════════════════════════════════════════════
;; Ports macros.js expandDestructure / expandSeqDestructure / expandMapDestructure
;; (:488-606) into native .vs, retiring the __vs_expandDestructure bridge
;; (analyzer_host.js:1015 + form_runtime.js:290 _wrapForm0 list). Mirrors the
;; Slice-B/C/D/E precedent: the body OWNS the control flow / dispatch / iteration;
;; only the reader-form ctors ride already-callable ctors (__vs-sym / __vs-keyword /
;; __vs-makeList / __vs-makeVector — all grounded, no NEW bridge, rule 16 clean).
;;
;; GENSYM: the JS uses a process-global gensym('vec__'/'map__'/'or__') counter;
;; there is NO __vs-gensym bridge (adding one is rule-16-forbidden). Instead we
;; thread a PER-CALL counter (start 0) through the nested recursion so temps stay
;; distinct WITHIN one expandDestructure call (the only place nesting collides —
;; e.g. seq-nested [[a b] c] → outer vec__0 + inner vec__1). The destructure-
;; PARITY gate (v_vsinvs_analyzer_let_destructure_parity) canonicalizes gensym
;; temps matching /^(?:vec|map|or)__\d+$/ by FIRST-APPEARANCE ORDER, and the temp
;; binding is emitted BEFORE recursing (matching the JS gensym CALL order), so
;; per-call numbering is alpha-equivalent to the JS global numbering — proven by
;; execution (parity 2/2, analyzer 72/72, s8 3/3, e2e 0-DIFFER all green; the e2e
;; corpus has no destructuring so its committed golden — only `or__` from the `or`
;; MACRO, untouched here — is unaffected). Across SEPARATE calls in one scope the
;; effectiveBody let is SEQUENTIAL and scopeBind mints a fresh slot per binding,
;; so a name reuse (two same-prefix destructures in one scope) is functionally
;; correct in production regardless; no gate exercises that edge.
;;
;; OUTPUT: an ACCUMULATOR of [sym,expr] pairs, built via vs--acc2 / vs--acc-cat
;; (wave-7 lane A unit 3a: was `__vs-jsArr` / `__vs-jsConcat`, the JS
;; `[...]`/`push(...)` spread). The consumers all read through the armed form
;; twins or a resolving host row (vs-let-bind! __vs-len/__vs-jsNth; vs-fn-arity
;; vs--acc-push-all; effective-body destructure-of-pair), so they read it
;; to the JS bridge's return.

;; :keys / :strs / :syms — push a direct (sym, getExpr) pair per element; no
;; recursion, no counter change. keys→(get tmp (keyword nm)); strs→(get tmp nm)
;; [nm a raw string]; syms→(get tmp (quote (sym nm))).
(defn ed-simple-keys [pairs tmp v kind]
  (if (__vs-isVector v)
    (let [n (__vs-len v)]
      (loop [j 0 out pairs]
        (if (< j n)
          (let [s  (__vs-nth v j)
                nm (if (__vs-isSym s) (__vs-symName s) (str s))
                getExpr (cond
                          (= kind "keys")
                            (__vs-makeList (vs--acc3 (__vs-sym "get") tmp (__vs-keyword nm)))
                          (= kind "strs")
                            (__vs-makeList (vs--acc3 (__vs-sym "get") tmp nm))
                          :else
                            (__vs-makeList (vs--acc3 (__vs-sym "get") tmp (__vs-makeList (vs--acc2 (__vs-sym "quote") (__vs-sym nm))))))]
            (recur (+ j 1)
                   (__vs-jsConcat out (vs--acc1 (vs--acc2 (__vs-sym nm) getExpr)))))
          out)))
    pairs))

;; :or default — does a binding named defName already exist in pairs?
(defn ed-has? [pairs defName]
  (let [n (__vs-jsLen pairs)]
    (loop [j 0]
      (if (< j n)
        (let [s (__vs-jsNth (__vs-jsNth pairs j) 0)]
          (if (and (__vs-isSym s) (= (__vs-symName s) defName))
            true
            (recur (+ j 1))))
        false))))

;; :or default — rebuild pairs, replacing the FIRST binding named defName
;; (JS findIndex) with [defName (let [orSym oldExpr] (if (nil? orSym) defVal orSym))].
(defn ed-replace [pairs defName defVal orSym]
  (let [n (__vs-jsLen pairs)]
    (loop [j 0 out (reader-accum-new) done false]
      (if (< j n)
        (let [pair (__vs-jsNth pairs j)
              s    (__vs-jsNth pair 0)]
          (if (and (not done) (__vs-isSym s) (= (__vs-symName s) defName))
            (let [oldExpr (__vs-jsNth pair 1)
                  wrapped (__vs-makeList (vs--acc3 (__vs-sym "let") (__vs-makeVector (vs--acc2 orSym oldExpr)) (__vs-makeList (vs--acc4 (__vs-sym "if") (__vs-makeList (vs--acc2 (__vs-sym "nil?") orSym)) defVal orSym))))]
              (recur (+ j 1)
                     (__vs-jsConcat out (vs--acc1 (vs--acc2 (__vs-sym defName) wrapped)))
                     true))
            (recur (+ j 1) (__vs-jsConcat out (vs--acc1 pair)) done)))
        out))))

;; :or block — walk the {name default …} map; gensym('or__') is called (and the
;; counter bumped) ONLY when a matching binding exists (JS: inside `if existingIdx>=0`).
;; Returns (jsArr pairs nextCtr).
(defn ed-apply-or [pairs v ctr]
  (if (__vs-isMap v)
    (let [n (__vs-len v)]
      (loop [j 0 ps pairs c ctr]
        (if (< j n)
          (let [dsym    (__vs-nth v j)
                defName (if (__vs-isSym dsym) (__vs-symName dsym) (str dsym))
                defVal  (__vs-nth v (+ j 1))]
            (if (ed-has? ps defName)
              (recur (+ j 2)
                     (ed-replace ps defName defVal (__vs-sym (str "or__" c)))
                     (+ c 1))
              (recur (+ j 2) ps c)))
          (vs--acc2 ps c))))
    (vs--acc2 pairs ctr)))

;; seq destructure — tmp=vec__<ctr>, then (nth tmp idx nil) per element, & rest
;; via (drop idx tmp), :as via tmp. Returns (jsArr pairs nextCtr).
(defn ed-seq [binding expr ctr]
  (let [tmp (__vs-sym (str "vec__" ctr))
        len (__vs-len binding)]
    (loop [i 0 idx 0
           pairs (vs--acc1 (vs--acc2 tmp expr))
           c (+ ctr 1)]
      (if (< i len)
        (let [b (__vs-nth binding i)]
          (cond
            (and (__vs-isSym b) (= (__vs-symName b) "&"))
              (let [restSym (__vs-nth binding (+ i 1))
                    st (if restSym
                         (let [restExpr (__vs-makeList (vs--acc3 (__vs-sym "drop") idx tmp))
                               r (ed-go restSym restExpr c)]
                           (vs--acc2 (__vs-jsConcat pairs (__vs-jsNth r 0)) (__vs-jsNth r 1)))
                         (vs--acc2 pairs c))
                    pairs1 (__vs-jsNth st 0)
                    c1     (__vs-jsNth st 1)
                    asKw   (__vs-nth binding (+ i 2))]
                (if (and asKw (__vs-isKeyword asKw) (= (name asKw) "as"))
                  (let [r2 (ed-go (__vs-nth binding (+ i 3)) tmp c1)]
                    (recur (+ i 4) idx
                           (__vs-jsConcat pairs1 (__vs-jsNth r2 0)) (__vs-jsNth r2 1)))
                  (recur (+ i 2) idx pairs1 c1)))
            (and (__vs-isKeyword b) (= (name b) "as"))
              (let [r (ed-go (__vs-nth binding (+ i 1)) tmp c)]
                (recur (+ i 2) idx
                       (__vs-jsConcat pairs (__vs-jsNth r 0)) (__vs-jsNth r 1)))
            :else
              (let [nthExpr (__vs-makeList (vs--acc4 (__vs-sym "nth") tmp idx nil))
                    r (ed-go b nthExpr c)]
                (recur (+ i 1) (+ idx 1)
                       (__vs-jsConcat pairs (__vs-jsNth r 0)) (__vs-jsNth r 1)))))
        (vs--acc2 pairs c)))))

;; map destructure — tmp=map__<ctr>, then :keys/:strs/:syms/:as/:or/default.
;; Returns (jsArr pairs nextCtr).
(defn ed-map [binding expr ctr]
  (let [tmp (__vs-sym (str "map__" ctr))
        len (__vs-len binding)]
    (loop [i 0
           pairs (vs--acc1 (vs--acc2 tmp expr))
           c (+ ctr 1)]
      (if (< i len)
        (let [k (__vs-nth binding i)
              v (__vs-nth binding (+ i 1))]
          (cond
            (and (__vs-isKeyword k) (= (name k) "keys"))
              (recur (+ i 2) (ed-simple-keys pairs tmp v "keys") c)
            (and (__vs-isKeyword k) (= (name k) "strs"))
              (recur (+ i 2) (ed-simple-keys pairs tmp v "strs") c)
            (and (__vs-isKeyword k) (= (name k) "syms"))
              (recur (+ i 2) (ed-simple-keys pairs tmp v "syms") c)
            (and (__vs-isKeyword k) (= (name k) "as"))
              (let [r (ed-go v tmp c)]
                (recur (+ i 2)
                       (__vs-jsConcat pairs (__vs-jsNth r 0)) (__vs-jsNth r 1)))
            (and (__vs-isKeyword k) (= (name k) "or"))
              (let [st (ed-apply-or pairs v c)]
                (recur (+ i 2) (__vs-jsNth st 0) (__vs-jsNth st 1)))
            ;; {target lookup-key}: the KEY of the binding map is the binding target, its VALUE the
            ;; key looked up — Clojure's `{a :a}` binds a to (get m :a), `{{:keys [x]} :n}` destructures
            ;; (get m :n). F9 unit 3c: this arm had them swapped (it destructured the lookup key and got
            ;; with the target), so `(let [{a :a} {:a 7}] a)` threw "Cannot destructure: :a" (MEASURED on
            ;; the compiled path, 2026-09-24: test/src-editing/weird.vs's destructure-all trapped here).
            :else
              (let [getExpr (__vs-makeList (vs--acc3 (__vs-sym "get") tmp v))
                    r (ed-go k getExpr c)]
                (recur (+ i 2)
                       (__vs-jsConcat pairs (__vs-jsNth r 0)) (__vs-jsNth r 1)))))
        (vs--acc2 pairs c)))))

;; dispatch — symbol → single [[binding expr]] pair; vector → seq; map → map.
;; Returns (jsArr pairs nextCtr) so callers can thread the counter.
(defn ed-go [binding expr ctr]
  (cond
    (__vs-isSym binding)
      (vs--acc2 (vs--acc1 (vs--acc2 binding expr)) ctr)
    (__vs-isVector binding)
      (ed-seq binding expr ctr)
    (__vs-isMap binding)
      (ed-map binding expr ctr)
    :else
      (throw (ex-info (str "Cannot destructure: " binding) nil))))

;; The bridge replacement (2-arg entry the consumers call): drop the threaded
;; counter, return the plain pairs array.
(defn expand-destructure [binding expr]
  (__vs-jsNth (ed-go binding expr 0) 0))

;; vs-analyze-list — analyzeList()'s head dispatch (analyzer.js:866). Empty
;; list → literal; (.. …) threading → JS arm; unqualified head → special
;; form (vs-dispatch-special) then macro expansion (vs-analyze-macro-call,
;; nil ⇒ not a macro); otherwise the tail.
(defn vs-analyze-list [form scope ns opts]
  (if (= (__vs-formCount form) 0)
    (__vs-mkLiteralNode form)
    (let [head  (__vs-formNth form 0)
          uname (if (and (__vs-isSym head) (not (__vs-symNs head)))
                  (__vs-symName head)
                  nil)]
      (cond
        (threading-dots? form)
          (vs-unported-throw form)
        (and uname (__vs-isSpecialForm uname))
          (vs-dispatch-special uname form scope ns opts)
        uname
          (let [m (vs-analyze-macro-call form scope ns opts)]
            (if m m (vs-analyze-list-tail head form scope ns opts)))
        :else
          (vs-analyze-list-tail head form scope ns opts)))))

;; vs-analyze — the .vs analyze() entry (analyzer.js:691). Literal kinds
;; (via vs-analyze-literal, which screens symbols out FIRST because they are
;; tag-prefixed strings) → symbol → list / vector / map / set, each wrapped
;; in vs-with-loc exactly as analyze() wraps withLoc / _attachStructPath. A
;; nil from vs-analyze-symbol (unresolved + not allowed) and any
;; non-collection fall-through route to the JS arm (which throws the resolve
;; error, or — when the S8 gate arms it — the not-self-hosted error).
(defn vs-analyze [form scope ns opts]
  (let [lit (vs-analyze-literal form scope ns opts)]
    (cond
      ;; P7 Bounce-3: the literal ctors no longer bake structPath/defName in (they
      ;; consolidated onto __vs-mkLiteralNode, which takes no opts). Wrap in vs-with-loc
      ;; (loc=nil, exactly as the symbol arm below) so the def-context structPath/defName
      ;; ride the aux side table — inert for non-def literals (opts._structPath/_defName
      ;; nil ⇒ no setProp). On the wasm-cluster leg the setProp write survives via the
      ;; option (i) __anodeOff mutate-through (analyzer_host.js __vs_setProp).
      lit (vs-with-loc lit nil opts)
      (__vs-isSym form)
        (let [sn (vs-analyze-symbol form scope ns opts)]
          (if sn
            (vs-with-loc sn nil opts)
            (vs-unported-throw form)))
      (__vs-isList form)
        (vs-with-loc (vs-analyze-list form scope ns opts) (__vs-extractLoc form) opts)
      (__vs-isVector form)
        (vs-with-loc (vs-analyze-vector form scope ns opts) (__vs-extractLoc form) opts)
      (__vs-isMap form)
        (vs-with-loc (vs-analyze-map form scope ns opts) (__vs-extractLoc form) opts)
      (__vs-isSet form)
        (vs-with-loc (vs-analyze-set form scope ns opts) (__vs-extractLoc form) opts)
      :else
        (vs-unported-throw form))))

;; ── vs-analyze-children / vs-analyze-child / vs-analyze-all ───────────
;; The recursion-bridge keystone (#30 L-ANALYZER A-completion, Increment A).
;; These port the JS bridges at analyzer.js:1059-1065 into NATIVE .vs fns so
;; that when they co-reside in a wic cluster with vs-analyze, the analyze
;; recursion is INTRA-MODULE (a direct `call <funcidx>` to the vs-analyze
;; sibling, not a `u.fi-c*` host call to the __vs-analyze* bridge). The
;; per-call recursion goes through vs-analyze (the sibling) — NOT the
;; __vs-analyze bridge — which is exactly what drops __vs-analyze* from the
;; cluster's host-call set (the R2 import-absence criterion).
;;
;; SEMANTICS (mirror the JS bridges EXACTLY):
;;   analyzeChildren = coll.slice(startIdx).map((f,i) =>
;;       analyze(f, scope, ns, useChildOpts ? childOpts(opts, i+startIdx) : opts))
;;   analyzeChild    = analyze(form, scope, ns, childOpts(opts, i))
;;   analyzeAll      = forms.map(f => analyze(f, scope, ns, opts))
;;
;; CHILDREN RESULT: built as a slab FORM_VEC via the B6 native list producer
;; (__vs-mkFormVec → formVecCreate over the analyzed-child offsets), so the
;; result offset STAYS on the wasm stack and never crosses tv/fv when the
;; consumer (mkDo/mkRecur/mkCall) is also a native sibling arm. When the
;; producer gate is OFF, __vs-mkFormVec returns a plain JS array (the JS-bridge
;; fallback shape) — so off-path callers (mkDo over a JS array) are unchanged.
;; The accumulator + index loop are owned in .vs (the vs-analyze-vector shape);
;; only the child recursion (vs-analyze sibling), the form read (__vs-nth /
;; __vs-len), childOpts, and the FORM_VEC build ride bridges.
(defn vs-analyze-children [coll scope ns opts startidx usechildopts]
  (let [n (__vs-len coll)
        acc (reader-accum-new)]
    (loop [i startidx]
      (if (< i n)
        (let [co (if usechildopts (vs-child-opts opts i) opts)
              child (vs-analyze (__vs-nth coll i) scope ns co)]
          (reader-accum-push acc child)
          (recur (+ i 1)))
        (vs--form-vec acc)))))

(defn vs-analyze-child [form scope ns opts i]
  (vs-analyze form scope ns (vs-child-opts opts i)))

(defn vs-analyze-all [forms scope ns opts]
  (let [n (__vs-len forms)
        acc (reader-accum-new)]
    (loop [i 0]
      (if (< i n)
        (do
          (reader-accum-push acc (vs-analyze (__vs-nth forms i) scope ns opts))
          (recur (+ i 1)))
        (vs--form-vec acc)))))

;; ══ REGION 8 — WIT/WASM binding synthesis (analyzeNs :wit/:wasm) ══════
;; Port of analyzer.js's _synthesize{Wasm,Wit}Bindings tree — the
;; (ns … :wit "…" / :wasm …) binding synthesizer. Like REGION 1-6 each .vs
;; body OWNS the control flow / dispatch / iteration; the WIT sig + type
;; objects are read through interop (.-kind / .-name / .-params / …) and the
;; reader-form constructors (mkList / mkVec / symFn) are PASSED IN as args
;; (exactly the JS shape), so these need almost no new bridges. _WIT_PRIMITIVES
;; membership and the reader keyword/list/map ctors ride __vs-* host bridges.
;; These ops are NOT on the S8 corpus hot path (no :wit ns form there), so the
;; JS arm stays armed for them — they are harvested for the self-host coverage
;; surface and faithfully reproduce the JS synthesis op-for-op.

;; ── primitive read/write/size selectors (pure) ──────────────────────
(defn vs-prim-read-fn [prim-name]
  (cond
    (or (= prim-name "u32") (= prim-name "u8") (= prim-name "u16")
        (= prim-name "bool") (= prim-name "char")) "wasm-memory-read-u32"
    (or (= prim-name "s32") (= prim-name "s8") (= prim-name "s16")) "wasm-memory-read-s32"
    (= prim-name "f64") "wasm-memory-read-f64"
    (= prim-name "f32") "wasm-memory-read-f64"
    :else "wasm-memory-read-u32"))

(defn vs-prim-write-fn [prim-name]
  (cond
    (or (= prim-name "u32") (= prim-name "u8") (= prim-name "u16")
        (= prim-name "bool") (= prim-name "char")) "wasm-memory-write-u32"
    (or (= prim-name "s32") (= prim-name "s8") (= prim-name "s16")) "wasm-memory-write-s32"
    (or (= prim-name "f64") (= prim-name "f32")) "wasm-memory-write-f64"
    :else "wasm-memory-write-u32"))

(defn vs-prim-size [prim-name]
  (if (= prim-name "f64") 8 4))

(defn vs-list-write-fn [prim-name]
  (cond
    (= prim-name "u32") "wasm-memory-write-u32-array"
    (= prim-name "s32") "wasm-memory-write-s32-array"
    (= prim-name "f64") "wasm-memory-write-f64-array"
    :else "wasm-memory-write-u32-array"))

(defn vs-list-read-fn [prim-name]
  (cond
    (= prim-name "u32") "wasm-memory-read-u32-array"
    (= prim-name "s32") "wasm-memory-read-s32-array"
    (= prim-name "f64") "wasm-memory-read-f64-array"
    :else "wasm-memory-read-u32-array"))

;; ── WIT type predicates ─────────────────────────────────────────────
(defn vs-is-wit-primitive [t]
  (and t (= (vs--wt-kind t) "prim") (__vs-witPrimHas (vs--wt-name t))))

(defn vs-is-wit-string [t]
  (and t (= (vs--wt-kind t) "prim") (= (vs--wt-name t) "string")))

(defn vs-is-wit-numeric-list [t]
  (if (or (not t) (not (= (vs--wt-kind t) "list")))
    false
    (let [it (vs--wt-item t)]
      (if (or (not it) (not (= (vs--wt-kind it) "prim")))
        false
        (let [nm (vs--wt-name it)]
          (or (= nm "u32") (= nm "s32") (= nm "f64")))))))

;; ── unsupported-signature diagnostics ───────────────────────────────
(defn vs-wit-type-unsupported [t]
  (cond
    (not t) nil
    (and (= (vs--wt-kind t) "prim") (__vs-witPrimHas (vs--wt-name t))) nil
    (and (= (vs--wt-kind t) "prim") (= (vs--wt-name t) "string")) "string (follow-up)"
    (= (vs--wt-kind t) "list")   "list<T> (follow-up)"
    (= (vs--wt-kind t) "option") "option<T> (follow-up)"
    (= (vs--wt-kind t) "result") "result<T, E> (follow-up)"
    (= (vs--wt-kind t) "tuple")  "tuple (follow-up)"
    (= (vs--wt-kind t) "ref")    (str "user-defined type \"" (vs--wt-name t) "\" (follow-up)")
    :else                   (str "unsupported type kind \"" (vs--wt-kind t) "\"")))

(defn vs-wit-sig-unsupported [f]
  (let [params (vs--wt-params f)
        n (__vs-formCount params)]
    (loop [i 0]
      (if (< i n)
        (let [p (__vs-formNth params i)
              why (vs-wit-type-unsupported (vs--wt-type p))]
          (if why
            (str "param " (vs--wt-name p) ": " why)
            (recur (+ i 1))))
        (let [r (vs--wt-result f)]
          (if r
            (let [why (vs-wit-type-unsupported r)]
              (if why (str "result: " why) nil))
            nil))))))

;; ── trivial passthroughs / keyword ──────────────────────────────────
;; _memOptsToMap hands the reader map form back verbatim (analyzer handles
;; map literals); the two ctor args are unused, mirroring the JS arity.
(defn vs-mem-opts-to-map [mk-list mk-vec mem-form]
  mem-form)

(defn vs-kw [text]
  (let [nm (if (__vs-strStartsWith text ":") (__vs-substr text 1) text)]
    (__vs-keyword nm)))

;; ── synth form-builders (mkList/mkVec/symFn are the call's args) ─────
;; `vs--acc1..7` build the positional record mkList/mkVec consume (wave-7 lane A
;; unit 3a — was `__vs-jsArr`, a host array primitive; both ctors resolve the
;; handle, `_twinMkList`/`_twinMkVec`); `__vs-jsConcat` appends the variadic
;; `…params` tail (it resolves both sides). Each body reproduces the JS reader
;; form the synth emits, node-for-node.

;; primitive params → (defn NAME [a0 …] (wasm-call INST "NAME" a0 …))
(defn vs-synth-primitive-fn [mk-list mk-vec sym-fn f inst-getter]
  (let [nparams (__vs-formCount (vs--wt-params f))
        params (reader-accum-new)
        _ (loop [i 0]
            (when (< i nparams)
              (vs--acc-push params (sym-fn (str "a" i)))
              (recur (+ i 1))))
        body (mk-list (__vs-jsConcat
                        (vs--acc3 (sym-fn "wasm-call") inst-getter (vs--wt-name f))
                        params))]
    (mk-list (vs--acc4 (sym-fn "defn") (sym-fn (vs--wt-name f)) (mk-vec params) body))))

;; list<T>-in → primitive: write the array to scratch, then wasm-call.
(defn vs-synth-list-in-fn [mk-list mk-vec sym-fn f inst-getter item-type]
  (let [a0 (sym-fn "a0") inst (sym-fn "_inst") mem (sym-fn "_mem")
        in-ptr (sym-fn "_inPtr") in-cnt (sym-fn "_inCnt")
        write-fn (vs-list-write-fn item-type)
        binds (mk-vec (vs--acc-cat (vs--acc7 inst inst-getter mem (mk-list (vs--acc2 (sym-fn "wasm-memory-of") inst)) in-ptr 1024 in-cnt) (vs--acc1 (mk-list (vs--acc4 (sym-fn write-fn) mem in-ptr a0)))))
        body (mk-list (vs--acc3 (sym-fn "let") binds (mk-list (vs--acc5 (sym-fn "wasm-call") inst (vs--wt-name f) in-ptr in-cnt))))]
    (mk-list (vs--acc4 (sym-fn "defn") (sym-fn (vs--wt-name f)) (mk-vec (vs--acc1 a0)) body))))

;; primitive → list<T>-out: wasm-call writes the array to scratch, then read.
(defn vs-synth-list-out-fn [mk-list mk-vec sym-fn f inst-getter item-type]
  (let [a0 (sym-fn "a0") inst (sym-fn "_inst") mem (sym-fn "_mem")
        out-ptr (sym-fn "_outPtr") out-cnt (sym-fn "_outCnt")
        read-fn (vs-list-read-fn item-type)
        binds (mk-vec (vs--acc-cat (vs--acc7 inst inst-getter mem (mk-list (vs--acc2 (sym-fn "wasm-memory-of") inst)) out-ptr 1024 out-cnt) (vs--acc1 (mk-list (vs--acc5 (sym-fn "wasm-call") inst (vs--wt-name f) a0 out-ptr)))))
        body (mk-list (vs--acc3 (sym-fn "let") binds (mk-list (vs--acc4 (sym-fn read-fn) mem out-ptr out-cnt))))]
    (mk-list (vs--acc4 (sym-fn "defn") (sym-fn (vs--wt-name f)) (mk-vec (vs--acc1 a0)) body))))

;; string-in / string-out marshaling through scratch memory.
(defn vs-synth-string-fn [mk-list mk-vec sym-fn f inst-getter wm]
  (let [a0 (sym-fn "a0") inst (sym-fn "_inst") mem (sym-fn "_mem")
        in-ptr (sym-fn "_inPtr") in-len (sym-fn "_inLen")
        out-ptr (sym-fn "_outPtr") out-len (sym-fn "_outLen")
        binds (mk-vec (vs--acc-cat (vs--acc7 inst inst-getter mem (mk-list (vs--acc2 (sym-fn "wasm-memory-of") inst)) in-ptr 1024 in-len) (vs--acc5 (mk-list (vs--acc4 (sym-fn "wasm-memory-encode-utf8") mem in-ptr a0)) out-ptr (mk-list (vs--acc4 (sym-fn "+") in-ptr in-len 16)) out-len (mk-list (vs--acc6 (sym-fn "wasm-call") inst (vs--wt-name f) in-ptr in-len out-ptr)))))
        body (mk-list (vs--acc3 (sym-fn "let") binds (mk-list (vs--acc4 (sym-fn "wasm-memory-decode-utf8") mem out-ptr out-len))))]
    (mk-list (vs--acc4 (sym-fn "defn") (sym-fn (vs--wt-name f)) (mk-vec (vs--acc1 a0)) body))))

;; reader-map builder: pairs is a JS array of [stringKey value] pairs;
;; the key is keyword-ified, the value passed through (analyzer.js _kwMap).
(defn vs-kw-map [mk-list mk-vec pairs]
  (let [flat (reader-accum-new)
        n (__vs-formCount pairs)]
    (loop [i 0]
      (when (< i n)
        (let [pair (__vs-formNth pairs i)]
          (vs--acc-push flat (vs-kw (__vs-formNth pair 0)))
          (vs--acc-push flat (__vs-formNth pair 1)))
        (recur (+ i 1))))
    (__vs-readerMap flat)))

;; option<P> result, primitive params: scratch out-ptr, disc 0 => nil.
(defn vs-synth-option-prim-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (__vs-formCount (vs--wt-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (vs--acc-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem") out-ptr (sym-fn "_outPtr")
        u (sym-fn "_") disc (sym-fn "_disc")
        read-fn (vs-prim-read-fn (vs--wt-inner-type shape))
        call-form (mk-list (__vs-jsConcat (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f))
                                          (__vs-jsConcat params (vs--acc1 out-ptr))))
        binds (mk-vec (vs--acc-cat (vs--acc7 inst inst-getter mem (mk-list (vs--acc2 (sym-fn "wasm-memory-of") inst)) out-ptr 1024 u) (vs--acc3 call-form disc (mk-list (vs--acc3 (sym-fn "wasm-memory-read-s32") mem out-ptr)))))
        if-form (mk-list (vs--acc4 (sym-fn "if") (mk-list (vs--acc3 (sym-fn "=") disc 0)) nil (mk-list (vs--acc3 (sym-fn read-fn) mem (mk-list (vs--acc3 (sym-fn "+") out-ptr 8))))))
        body (mk-list (vs--acc3 (sym-fn "let") binds if-form))]
    (mk-list (vs--acc4 (sym-fn "defn") (sym-fn (vs--wt-name f)) (mk-vec params) body))))

;; option<string> result, single string param.
(defn vs-synth-option-string-fn [mk-list mk-vec sym-fn f inst-getter]
  (let [a0 (sym-fn "a0") inst (sym-fn "_inst") mem (sym-fn "_mem")
        in-ptr (sym-fn "_inPtr") in-len (sym-fn "_inLen") out-ptr (sym-fn "_outPtr")
        u (sym-fn "_") disc (sym-fn "_disc") str-len (sym-fn "_strLen")
        binds (mk-vec (vs--acc-cat (vs--acc-cat (vs--acc7 inst inst-getter mem (mk-list (vs--acc2 (sym-fn "wasm-memory-of") inst)) in-ptr 1024 in-len) (vs--acc7 (mk-list (vs--acc4 (sym-fn "wasm-memory-encode-utf8") mem in-ptr a0)) out-ptr (mk-list (vs--acc4 (sym-fn "+") in-ptr in-len 16)) u (mk-list (vs--acc6 (sym-fn "wasm-call") inst (vs--wt-name f) in-ptr in-len out-ptr)) disc (mk-list (vs--acc3 (sym-fn "wasm-memory-read-s32") mem out-ptr)))) (vs--acc2 str-len (mk-list (vs--acc3 (sym-fn "wasm-memory-read-s32") mem (mk-list (vs--acc3 (sym-fn "+") out-ptr 4)))))))
        if-form (mk-list (vs--acc4 (sym-fn "if") (mk-list (vs--acc3 (sym-fn "=") disc 0)) nil (mk-list (vs--acc4 (sym-fn "wasm-memory-decode-utf8") mem (mk-list (vs--acc3 (sym-fn "+") out-ptr 8)) str-len))))
        body (mk-list (vs--acc3 (sym-fn "let") binds if-form))]
    (mk-list (vs--acc4 (sym-fn "defn") (sym-fn (vs--wt-name f)) (mk-vec (vs--acc1 a0)) body))))

;; result<P,Q> primitive: disc 1 => ok read; else (throw (ex-info …)).
(defn vs-synth-result-prim-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (__vs-formCount (vs--wt-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (vs--acc-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem") out-ptr (sym-fn "_outPtr")
        u (sym-fn "_") disc (sym-fn "_disc")
        ok-read (vs-prim-read-fn (vs--wt-ok-type shape))
        err-read (vs-prim-read-fn (vs--wt-err-type shape))
        call-form (mk-list (__vs-jsConcat (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f))
                                          (__vs-jsConcat params (vs--acc1 out-ptr))))
        value-pos (mk-list (vs--acc3 (sym-fn "+") out-ptr 8))
        ok-branch (mk-list (vs--acc3 (sym-fn ok-read) mem value-pos))
        err-payload (mk-list (vs--acc3 (sym-fn err-read) mem value-pos))
        err-map (vs-kw-map mk-list mk-vec
                  (vs--acc2 (vs--acc2 ":tag" (vs-kw ":err")) (vs--acc2 ":payload" err-payload)))
        err-branch (mk-list (vs--acc2 (sym-fn "throw") (mk-list (vs--acc3 (sym-fn "ex-info") "wit error" err-map))))
        if-form (mk-list (vs--acc4 (sym-fn "if") (mk-list (vs--acc3 (sym-fn "=") disc 1)) ok-branch err-branch))
        binds (mk-vec (vs--acc-cat (vs--acc7 inst inst-getter mem (mk-list (vs--acc2 (sym-fn "wasm-memory-of") inst)) out-ptr 1024 u) (vs--acc3 call-form disc (mk-list (vs--acc3 (sym-fn "wasm-memory-read-s32") mem out-ptr)))))
        body (mk-list (vs--acc3 (sym-fn "let") binds if-form))]
    (mk-list (vs--acc4 (sym-fn "defn") (sym-fn (vs--wt-name f)) (mk-vec params) body))))

;; result<string,string> single string param.
(defn vs-synth-result-string-fn [mk-list mk-vec sym-fn f inst-getter wm]
  (let [a0 (sym-fn "a0") inst (sym-fn "_inst") mem (sym-fn "_mem")
        in-ptr (sym-fn "_inPtr") in-len (sym-fn "_inLen") out-ptr (sym-fn "_outPtr")
        u (sym-fn "_") disc (sym-fn "_disc") str-len (sym-fn "_strLen") payload (sym-fn "_payload")
        binds (mk-vec (vs--acc-cat (vs--acc-cat (vs--acc7 inst inst-getter mem (mk-list (vs--acc2 (sym-fn "wasm-memory-of") inst)) in-ptr 1024 in-len) (vs--acc7 (mk-list (vs--acc4 (sym-fn "wasm-memory-encode-utf8") mem in-ptr a0)) out-ptr (mk-list (vs--acc4 (sym-fn "+") in-ptr in-len 16)) u (mk-list (vs--acc6 (sym-fn "wasm-call") inst (vs--wt-name f) in-ptr in-len out-ptr)) disc (mk-list (vs--acc3 (sym-fn "wasm-memory-read-s32") mem out-ptr)))) (vs--acc4 str-len (mk-list (vs--acc3 (sym-fn "wasm-memory-read-s32") mem (mk-list (vs--acc3 (sym-fn "+") out-ptr 4)))) payload (mk-list (vs--acc4 (sym-fn "wasm-memory-decode-utf8") mem (mk-list (vs--acc3 (sym-fn "+") out-ptr 8)) str-len)))))
        err-map (vs-kw-map mk-list mk-vec
                  (vs--acc2 (vs--acc2 ":tag" (vs-kw ":err")) (vs--acc2 ":payload" payload)))
        err-branch (mk-list (vs--acc2 (sym-fn "throw") (mk-list (vs--acc3 (sym-fn "ex-info") "wit error" err-map))))
        if-form (mk-list (vs--acc4 (sym-fn "if") (mk-list (vs--acc3 (sym-fn "=") disc 1)) payload err-branch))
        body (mk-list (vs--acc3 (sym-fn "let") binds if-form))]
    (mk-list (vs--acc4 (sym-fn "defn") (sym-fn (vs--wt-name f)) (mk-vec (vs--acc1 a0)) body))))

;; tuple<P,…> result, primitive items lifted to a vector (natural align).
(defn vs-synth-tuple-prim-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (__vs-formCount (vs--wt-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (vs--acc-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem") out-ptr (sym-fn "_outPtr") u (sym-fn "_")
        call-form (mk-list (__vs-jsConcat (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f))
                                          (__vs-jsConcat params (vs--acc1 out-ptr))))
        binds (mk-vec (vs--acc-cat (vs--acc7 inst inst-getter mem (mk-list (vs--acc2 (sym-fn "wasm-memory-of") inst)) out-ptr 1024 u) (vs--acc1 call-form)))
        items (vs--wt-items shape)
        nitems (__vs-formCount items)
        field-reads (reader-accum-new)
        _2 (loop [i 0 off 0]
             (when (< i nitems)
               (let [tname (__vs-formNth items i)
                     sz (vs-prim-size tname)
                     off2 (__vs-alignUp off sz)
                     read-fn (vs-prim-read-fn tname)]
                 (vs--acc-push field-reads
                   (mk-list (vs--acc3 (sym-fn read-fn) mem (mk-list (vs--acc3 (sym-fn "+") out-ptr off2)))))
                 (recur (+ i 1) (+ off2 sz)))))
        tuple-vec (mk-vec field-reads)
        body (mk-list (vs--acc3 (sym-fn "let") binds tuple-vec))]
    (mk-list (vs--acc4 (sym-fn "defn") (sym-fn (vs--wt-name f)) (mk-vec params) body))))

;; ── keyword/enum/flags lowering & lifting (pure VS-side) ────────────
;; enum keyword <-> i32 tag, flags set <-> i32 bitmask, prim pass-through.
;; The if-chains are folded bottom-up exactly as analyzer.js _kwLowerForm /
;; _kwLiftForm (enum iterates members backward; flags forward).
(defn vs-kw-lower-form [mk-list mk-vec sym-fn val-sym spec]
  (let [kind (vs--wt-kind spec)]
    (cond
      (or (= kind "prim") (= kind "void")) val-sym
      (= kind "enum")
        (let [members (vs--wt-members spec)
              nmem (__vs-formCount members)]
          (loop [i (- nmem 1)
                 chain (mk-list (vs--acc2 (sym-fn "throw") (mk-list (vs--acc2 (sym-fn "js/Error.") (str "enum " (vs--wt-name spec) ": invalid keyword")))))]
            (if (>= i 0)
              (recur (- i 1)
                (mk-list (vs--acc4 (sym-fn "if") (mk-list (vs--acc3 (sym-fn "=") val-sym (vs-kw (str ":" (__vs-formNth members i))))) i chain)))
              chain)))
      (= kind "flags")
        (let [members (vs--wt-members spec)
              nmem (__vs-formCount members)]
          (loop [i 0 acc 0]
            (if (< i nmem)
              (let [bit (__vs-shl 1 i)]
                (recur (+ i 1)
                  (mk-list (vs--acc4 (sym-fn "if") (mk-list (vs--acc3 (sym-fn "contains?") val-sym (vs-kw (str ":" (__vs-formNth members i))))) (mk-list (vs--acc3 (sym-fn "bit-or") acc bit)) acc))))
              acc)))
      :else val-sym)))

(defn vs-kw-lift-form [mk-list mk-vec sym-fn ret-sym spec]
  (let [kind (vs--wt-kind spec)]
    (cond
      (= kind "prim") ret-sym
      (= kind "void") nil
      (= kind "enum")
        (let [members (vs--wt-members spec)
              nmem (__vs-formCount members)]
          (loop [i (- nmem 1)
                 chain (mk-list (vs--acc2 (sym-fn "throw") (mk-list (vs--acc2 (sym-fn "js/Error.") (str "enum " (vs--wt-name spec) ": invalid tag")))))]
            (if (>= i 0)
              (recur (- i 1)
                (mk-list (vs--acc4 (sym-fn "if") (mk-list (vs--acc3 (sym-fn "=") ret-sym i)) (vs-kw (str ":" (__vs-formNth members i))) chain)))
              chain)))
      (= kind "flags")
        (let [members (vs--wt-members spec)
              nmem (__vs-formCount members)]
          (loop [i 0 acc (mk-list (vs--acc1 (sym-fn "hash-set")))]
            (if (< i nmem)
              (let [bit (__vs-shl 1 i)]
                (recur (+ i 1)
                  (mk-list (vs--acc4 (sym-fn "if") (mk-list (vs--acc2 (sym-fn "not") (mk-list (vs--acc2 (sym-fn "zero?") (mk-list (vs--acc3 (sym-fn "bit-and") ret-sym bit)))))) (mk-list (vs--acc3 (sym-fn "conj") acc (vs-kw (str ":" (__vs-formNth members i))))) acc))))
              acc)))
      :else ret-sym)))

;; kw-prim: lower each param (kw/enum/flags->i32), wasm-call, lift the result.
(defn vs-synth-kw-prim-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (__vs-formCount (vs--wt-params f))
        params (reader-accum-new)
        lowered (reader-accum-new)
        _ (loop [i 0]
            (when (< i nparams)
              (vs--acc-push params (sym-fn (str "a" i)))
              (vs--acc-push lowered (sym-fn (str "_lo" i)))
              (recur (+ i 1))))
        inst (sym-fn "_inst") ret (sym-fn "_ret")
        param-specs (vs--wt-param-specs shape)
        let-bindings (reader-accum-new)
        _2 (do (vs--acc-push let-bindings inst) (vs--acc-push let-bindings inst-getter))
        _3 (loop [i 0]
             (when (< i nparams)
               (vs--acc-push let-bindings (__vs-formNth lowered i))
               (vs--acc-push let-bindings (vs-kw-lower-form mk-list mk-vec sym-fn
                                         (__vs-formNth params i) (__vs-formNth param-specs i)))
               (recur (+ i 1))))
        call-form (mk-list (__vs-jsConcat (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f)) lowered))
        _4 (do (vs--acc-push let-bindings ret) (vs--acc-push let-bindings call-form))
        lifted-ret (vs-kw-lift-form mk-list mk-vec sym-fn ret (vs--wt-result-spec shape))
        body (mk-list (vs--acc3 (sym-fn "let") (mk-vec let-bindings) lifted-ret))]
    (mk-list (vs--acc4 (sym-fn "defn") (sym-fn (vs--wt-name f)) (mk-vec params) body))))

;; ── type classifiers (return plain {kind …} descriptors) + helpers ──
(defn vs-type-defs-by-name [iface]
  (let [types (if (nil? iface) nil (vs--wt-types iface))]
    (if (nil? types) (reader-accum-new) types)))

(defn vs-record-layout [td]
  (let [fields-arr (vs--wt-fields td)
        nf (__vs-formCount fields-arr)
        out-fields (reader-accum-new)]
    (loop [i 0 off 0]
      (if (< i nf)
        (let [fld (__vs-formNth fields-arr i)
              tname (vs--wt-name (vs--wt-type fld))
              sz (vs-prim-size tname)
              off2 (__vs-alignUp off sz)]
          (vs--acc-push out-fields (vs--acc5 "lfield" (vs--wt-name fld) tname off2 sz))
          (recur (+ i 1) (+ off2 sz)))
        (let [off3 (if (= off 0) 8 (__vs-alignUp off 8))]
          (vs--acc4 "layout" nil out-fields off3))))))

(defn vs-classify-rec-param [t tdefs]
  (cond
    (not t) (vs--acc1 "void")
    (vs-is-wit-primitive t) (vs--acc2 "prim" (vs--wt-name t))
    (= (vs--wt-kind t) "ref")
      (let [td (vs--w7-td-find tdefs (vs--wt-name t))]
        (if (and td (= (vs--wt-kind td) "record")
                 (vs--acc-every? (vs--wt-fields td) (fn [fld] (vs-is-wit-primitive (vs--wt-type fld)))))
          (vs--acc3 "record" (vs--wt-name t) (vs-record-layout td))
          (vs--acc1 "other")))
    :else (vs--acc1 "other")))

(defn vs-classify-kw-param [t tdefs]
  (cond
    (not t) (vs--acc1 "void")
    (and (= (vs--wt-kind t) "prim") (__vs-witPrimHas (vs--wt-name t))) (vs--acc2 "prim" (vs--wt-name t))
    (= (vs--wt-kind t) "ref")
      (let [td (vs--w7-td-find tdefs (vs--wt-name t))]
        (cond
          (and td (= (vs--wt-kind td) "enum"))  (vs--acc3 "enum" (vs--wt-name t) (vs--wt-members td))
          (and td (= (vs--wt-kind td) "flags")) (vs--acc3 "flags" (vs--wt-name t) (vs--wt-members td))
          :else (vs--acc1 "other")))
    :else (vs--acc1 "other")))

(defn vs-classify-option-param [type-or-pair]
  (let [t (vs--wt-type-or-bare type-or-pair)]
    (cond
      (not t) (vs--acc1 "void")
      (vs-is-wit-primitive t) (vs--acc2 "prim" (vs--wt-name t))
      (and (= (vs--wt-kind t) "option") (vs-is-wit-primitive (vs--wt-inner t)))
        (vs--acc2 "option-prim" (vs--wt-name (vs--wt-inner t)))
      :else (vs--acc1 "other"))))

(defn vs-classify-result-param [type-or-pair]
  (let [t (vs--wt-type-or-bare type-or-pair)]
    (cond
      (not t) (vs--acc1 "void")
      (vs-is-wit-primitive t) (vs--acc2 "prim" (vs--wt-name t))
      (and (= (vs--wt-kind t) "result")
           (vs--wt-ok t) (vs-is-wit-primitive (vs--wt-ok t))
           (vs--wt-err t) (vs-is-wit-primitive (vs--wt-err t)))
        (vs--acc3 "result-prim" (vs--wt-name (vs--wt-ok t)) (vs--wt-name (vs--wt-err t)))
      :else (vs--acc1 "other"))))

(defn vs-classify-variant-param [type-or-pair tdefs]
  (let [t (vs--wt-type-or-bare type-or-pair)]
    (cond
      (not t) (vs--acc1 "void")
      (vs-is-wit-primitive t) (vs--acc2 "prim" (vs--wt-name t))
      (= (vs--wt-kind t) "ref")
        (let [td (vs--w7-td-find tdefs (vs--wt-name t))]
          (if (and td (= (vs--wt-kind td) "variant")
                   (vs--acc-every? (vs--wt-cases td)
                     (fn [c] (let [p (vs--wt-payload c)]
                               (or (nil? p) (vs-is-wit-primitive p) (vs-is-wit-string p))))))
            (vs--acc3 "variant" (vs--wt-name td)
              (vs--acc-map (vs--wt-cases td)
                        (fn [c] (let [p (vs--wt-payload c)]
                                  (vs--acc3 "case" (vs--wt-name c)
                                    (cond
                                                (nil? p) (vs--acc1 "void")
                                                (vs-is-wit-string p) (vs--acc1 "string")
                                                :else (vs--acc2 "prim" (vs--wt-name p))))))))
            (vs--acc1 "other")))
      :else (vs--acc1 "other"))))

(defn vs-classify-tuple-param [type-or-pair]
  (let [t (vs--wt-type-or-bare type-or-pair)]
    (cond
      (not t) (vs--acc1 "void")
      (vs-is-wit-primitive t) (vs--acc2 "prim" (vs--wt-name t))
      (and (= (vs--wt-kind t) "tuple") (not (nil? (vs--wt-items t)))
           (vs--acc-every? (vs--wt-items t) (fn [it] (vs-is-wit-primitive it))))
        (let [items (vs--wt-items t)
              nitems (__vs-formCount items)
              fields (reader-accum-new)]
          (loop [i 0 off 0]
            (if (< i nitems)
              (let [it (__vs-formNth items i)
                    sz (vs-prim-size (vs--wt-name it))
                    off2 (__vs-alignUp off sz)]
                (vs--acc-push fields (vs--acc5 "lfield" nil (vs--wt-name it) off2 nil))
                (recur (+ i 1) (+ off2 sz)))
              (vs--acc3 "tuple-prim" (vs--acc-map items (fn [x] (vs--wt-name x)))
                (vs--acc4 "layout" nil fields off)))))
      :else (vs--acc1 "other"))))

(defn vs-bind-sig-arity [sig]
  (cond
    (__vs-isNumber sig) sig
    (or (not sig) (not (__vs-isJsArray sig))) 0
    :else (let [n (__vs-formCount sig)]
            (loop [i 0]
              (if (< i n)
                (let [item (__vs-formNth sig i)]
                  (if (and (__vs-isSym item) (= (__vs-symName item) "->"))
                    i
                    (recur (+ i 1))))
                n)))))

;; ══ LANE wit-subtree-port · A16 residue — the signature classifier ═══
;; Port of analyzer_host.js:2034-2228 `_classifyWitSig`. The census/brief
;; call it "14-arm"; MEASURED at this tip it is **17 return arms** — 16
;; named shape kinds plus the `unsupported` fallback. Arm ORDER is
;; load-bearing (a signature can satisfy two arms; the first wins), so the
;; cond below is in the JS's exact order:
;;   primitive-only · string-to-string · list-to-primitive ·
;;   primitive-to-list · option-prim · option-string · option-canon ·
;;   result-prim · result-canon · result-string · tuple-prim ·
;;   tuple-canon · kw-prim · record-prim · variant-result ·
;;   variant-canon · unsupported
;;
;; ONE deliberate divergence, and it is not observable: the JS computes
;; the option/result/tuple/kw/rec/variant spec arrays inside per-arm
;; blocks, i.e. lazily. Here they are hoisted into the opening `let` so
;; the arms stay expressions. Every classifier they call is PURE and
;; TOTAL (each guards its own shape before touching a layout), so eager
;; evaluation yields the same values — it only does more work on the
;; early-return paths. Verified by the form/shape parity battery, which
;; compares the returned descriptor on both legs for every fixture fn.

;; the shared canon test: every param spec lowerable, the result spec
;; lowerable, and at least one PARAM of the canon kind. Collapses the
;; four structurally identical guards (option/result/tuple/variant
;; -canon). Note kw-prim and record-prim do NOT use this — their
;; "has one" test includes the RESULT spec, so they stay inline.
(defn vs-wit-canon-ok [param-specs result-spec inner-kind]
  (let [lowerable (fn [s] (let [k (vs--wt-kind s)]
                            (or (= k "prim") (= k inner-kind) (= k "void"))))]
    (and (vs--acc-every? param-specs lowerable)
         (lowerable result-spec)
         (vs--acc-some? param-specs (fn [s] (= (vs--wt-kind s) inner-kind))))))

(defn vs-classify-wit-sig [f iface]
  (let [params (vs--wt-params f)
        nparams (__vs-formCount params)
        result (vs--wt-result f)
        p0t (if (> nparams 0) (vs--wt-type (__vs-formNth params 0)) nil)
        all-params-prim (vs--acc-every? params (fn [p] (vs-is-wit-primitive (vs--wt-type p))))
        tdefs (vs-type-defs-by-name iface)
        void-spec (vs--acc1 "void")
        opt-param-specs (vs--acc-map params (fn [p] (vs-classify-option-param p)))
        opt-result-spec (if result (vs-classify-option-param result) void-spec)
        res-param-specs (vs--acc-map params (fn [p] (vs-classify-result-param p)))
        res-result-spec (if result (vs-classify-result-param result) void-spec)
        tup-param-specs (vs--acc-map params (fn [p] (vs-classify-tuple-param p)))
        tup-result-spec (if result (vs-classify-tuple-param result) void-spec)
        kw-param-specs (vs--acc-map params (fn [p] (vs-classify-kw-param (vs--wt-type p) tdefs)))
        kw-result-spec (if result (vs-classify-kw-param result tdefs) void-spec)
        rec-param-specs (vs--acc-map params (fn [p] (vs-classify-rec-param (vs--wt-type p) tdefs)))
        rec-result-spec (if result (vs-classify-rec-param result tdefs) void-spec)
        var-param-specs (vs--acc-map params (fn [p] (vs-classify-variant-param p tdefs)))
        var-result-spec (if result (vs-classify-variant-param result tdefs) void-spec)
        ;; variant-result's type-def, resolved once; nil unless the result
        ;; is a ref to a variant whose every case payload is void/prim/string.
        vr-td (if (and result (= (vs--wt-kind result) "ref") all-params-prim)
                (let [td (vs--w7-td-find tdefs (vs--wt-name result))]
                  (if (and td (= (vs--wt-kind td) "variant")
                           (vs--acc-every? (vs--wt-cases td)
                             (fn [c] (let [p (vs--wt-payload c)]
                                       (or (nil? p) (vs-is-wit-primitive p) (vs-is-wit-string p))))))
                    td
                    nil))
                nil)]
    (cond
      ;; 1. every param and the result (if any) is a WIT primitive
      (and all-params-prim (or (not result) (vs-is-wit-primitive result)))
        (vs--acc1 "primitive-only")

      ;; 2. single string param, string result
      (and (= nparams 1) (vs-is-wit-string p0t) result (vs-is-wit-string result))
        (vs--acc1 "string-to-string")

      ;; 3. list<u32|s32|f64> -> primitive (aggregate/reduction)
      (and (= nparams 1) (vs-is-wit-numeric-list p0t) result (vs-is-wit-primitive result))
        (vs--acc2 "list-to-primitive" (vs--wt-name (vs--wt-item p0t)))

      ;; 4. primitive -> list<u32|s32|f64> (generator)
      (and (= nparams 1) (vs-is-wit-primitive p0t) result (vs-is-wit-numeric-list result))
        (vs--acc2 "primitive-to-list" (vs--wt-name (vs--wt-item result)))

      ;; 5. option<P> result with primitive P, primitive params
      (and result (= (vs--wt-kind result) "option") (vs-is-wit-primitive (vs--wt-inner result))
           all-params-prim)
        (vs--acc2 "option-prim" (vs--wt-name (vs--wt-inner result)))

      ;; 6. option<string> result, single string param
      (and result (= (vs--wt-kind result) "option") (vs-is-wit-string (vs--wt-inner result))
           (= nparams 1) (vs-is-wit-string p0t))
        (vs--acc1 "option-string")

      ;; 7. option-canon — >=1 option<prim> param, rest prim; result prim,
      ;;    option<prim>, or void
      (vs-wit-canon-ok opt-param-specs opt-result-spec "option-prim")
        (vs--acc3 "option-canon" opt-param-specs opt-result-spec)

      ;; 8. result<T,E> both primitive, primitive params
      (and result (= (vs--wt-kind result) "result")
           (vs--wt-ok result) (vs-is-wit-primitive (vs--wt-ok result))
           (vs--wt-err result) (vs-is-wit-primitive (vs--wt-err result))
           all-params-prim)
        (vs--acc3 "result-prim" (vs--wt-name (vs--wt-ok result)) (vs--wt-name (vs--wt-err result)))

      ;; 9. result-canon — >=1 result<prim,prim> param
      (vs-wit-canon-ok res-param-specs res-result-spec "result-prim")
        (vs--acc3 "result-canon" res-param-specs res-result-spec)

      ;; 10. result<string,string>, single string param
      (and result (= (vs--wt-kind result) "result")
           (vs--wt-ok result) (vs-is-wit-string (vs--wt-ok result))
           (vs--wt-err result) (vs-is-wit-string (vs--wt-err result))
           (= nparams 1) (vs-is-wit-string p0t))
        (vs--acc1 "result-string")

      ;; 11. tuple<P,Q,…> result with primitive items, primitive params
      (and result (= (vs--wt-kind result) "tuple") (not (nil? (vs--wt-items result)))
           (vs--acc-every? (vs--wt-items result) (fn [t] (vs-is-wit-primitive t)))
           all-params-prim)
        (vs--acc3 "tuple-prim" (vs--acc-map (vs--wt-items result) (fn [t] (vs--wt-name t))) nil)

      ;; 12. tuple-canon — >=1 tuple<prim,…> param
      (vs-wit-canon-ok tup-param-specs tup-result-spec "tuple-prim")
        (vs--acc3 "tuple-canon" tup-param-specs tup-result-spec)

      ;; 13. kw-prim (enum-or-flags) — every param/result prim | enum-ref |
      ;;     flags-ref, at least one enum/flags ANYWHERE (params OR result)
      (let [lowerable (fn [s] (let [k (vs--wt-kind s)]
                                (or (= k "prim") (= k "enum") (= k "flags") (= k "void"))))
            kw? (fn [s] (let [k (vs--wt-kind s)] (or (= k "enum") (= k "flags"))))]
        (and (vs--acc-every? kw-param-specs lowerable)
             (lowerable kw-result-spec)
             (vs--acc-some? (__vs-jsConcat kw-param-specs (vs--acc1 kw-result-spec)) kw?)))
        (vs--acc3 "kw-prim" kw-param-specs kw-result-spec)

      ;; 14. record-prim — prim | record-ref-of-prim-fields, at least one
      ;;     record ANYWHERE (params OR result)
      (let [lowerable (fn [s] (let [k (vs--wt-kind s)]
                                (or (= k "prim") (= k "record") (= k "void"))))]
        (and (vs--acc-every? rec-param-specs lowerable)
             (lowerable rec-result-spec)
             (vs--acc-some? (__vs-jsConcat rec-param-specs (vs--acc1 rec-result-spec))
                           (fn [s] (= (vs--wt-kind s) "record")))))
        (vs--acc3 "record-prim" rec-param-specs rec-result-spec)

      ;; 15. variant-result — result is a ref to an all-void/prim/string-case
      ;;     variant, params all prim
      vr-td
        (vs--acc3 "variant-result" (vs--wt-name vr-td)
          (vs--acc-map (vs--wt-cases vr-td)
                    (fn [c] (let [p (vs--wt-payload c)]
                              (vs--acc3 "case" (vs--wt-name c)
                                (cond
                                            (nil? p) (vs--acc1 "void")
                                            (vs-is-wit-string p) (vs--acc1 "string")
                                            :else (vs--acc2 "prim" (vs--wt-name p))))))))

      ;; 16. variant-canon — >=1 variant param
      (vs-wit-canon-ok var-param-specs var-result-spec "variant")
        (vs--acc3 "variant-canon" var-param-specs var-result-spec)

      ;; 17. nothing matched — the diagnostic names the first offending
      ;;     param/result type, else the generic reason
      :else
        (vs--acc2 "unsupported" (let [w (vs-wit-sig-unsupported f)] (if w w "complex shape"))))))
;; ══ end LANE wit-subtree-port · A16 residue ══════════════════════════

;; ── canon synthesizers (mixed prim + option/result/tuple params) ────
;; letBindings + callArgs are mutable JS arrays the loop pushes into;
;; scratchOff/writeIdx thread through the loop accumulators. Reproduces
;; analyzer.js _synth*CanonFn node-for-node.
(defn vs-synth-option-canon-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (__vs-formCount (vs--wt-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (vs--acc-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem")
        let-bindings (reader-accum-new)
        call-args (reader-accum-new)
        param-specs (vs--wt-param-specs shape)
        _2 (do (vs--acc-push let-bindings inst) (vs--acc-push let-bindings inst-getter)
               (vs--acc-push let-bindings mem)
               (vs--acc-push let-bindings (mk-list (vs--acc2 (sym-fn "wasm-memory-of") inst))))
        scratch-end
        (loop [i 0 scratch-off 1024 write-idx 0]
          (if (>= i nparams)
            scratch-off
            (let [spec (__vs-formNth param-specs i)
                  kind (vs--wt-kind spec)]
              (cond
                (= kind "prim")
                  (do (vs--acc-push call-args (__vs-formNth params i))
                      (recur (+ i 1) scratch-off write-idx))
                (= kind "option-prim")
                  (let [ptr-sym (sym-fn (str "_p" i))
                        write-fn (vs-prim-write-fn (vs--wt-inner-type spec))
                        write-none (mk-list (vs--acc4 (sym-fn "wasm-memory-write-s32") mem ptr-sym 0))
                        write-some-disc (mk-list (vs--acc4 (sym-fn "wasm-memory-write-s32") mem ptr-sym 1))
                        write-some-val (mk-list (vs--acc4 (sym-fn write-fn) mem (mk-list (vs--acc3 (sym-fn "+") ptr-sym 8)) (__vs-formNth params i)))
                        branch (mk-list (vs--acc4 (sym-fn "if") (mk-list (vs--acc2 (sym-fn "nil?") (__vs-formNth params i))) write-none (mk-list (vs--acc3 (sym-fn "do") write-some-disc write-some-val))))]
                    (vs--acc-push let-bindings ptr-sym) (vs--acc-push let-bindings scratch-off)
                    (vs--acc-push let-bindings (sym-fn (str "_w" write-idx)))
                    (vs--acc-push let-bindings branch)
                    (vs--acc-push call-args ptr-sym)
                    (recur (+ i 1) (+ scratch-off 16) (+ write-idx 1)))
                :else (recur (+ i 1) scratch-off write-idx)))))
        rs (vs--wt-result-spec shape)
        rs-kind (vs--wt-kind rs)
        result-expr
        (cond
          (= rs-kind "option-prim")
            (let [out-ptr (sym-fn "_outPtr")
                  _ (do (vs--acc-push let-bindings out-ptr) (vs--acc-push let-bindings scratch-end)
                        (vs--acc-push call-args out-ptr)
                        (vs--acc-push let-bindings (sym-fn "_"))
                        (vs--acc-push let-bindings (mk-list (__vs-jsConcat
                                                          (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f))
                                                          call-args))))
                  disc (sym-fn "_disc")
                  _2 (do (vs--acc-push let-bindings disc)
                         (vs--acc-push let-bindings (mk-list (vs--acc3 (sym-fn "wasm-memory-read-s32") mem out-ptr))))
                  read-fn (vs-prim-read-fn (vs--wt-inner-type rs))]
              (mk-list (vs--acc4 (sym-fn "if") (mk-list (vs--acc3 (sym-fn "=") disc 0)) nil (mk-list (vs--acc3 (sym-fn read-fn) mem (mk-list (vs--acc3 (sym-fn "+") out-ptr 8)))))))
          (= rs-kind "prim")
            (mk-list (__vs-jsConcat (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f)) call-args))
          :else
            (do (vs--acc-push let-bindings (sym-fn "_"))
                (vs--acc-push let-bindings (mk-list (__vs-jsConcat
                                                   (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f))
                                                   call-args)))
                nil))
        body (mk-list (vs--acc3 (sym-fn "let") (mk-vec let-bindings) result-expr))]
    (mk-list (vs--acc4 (sym-fn "defn") (sym-fn (vs--wt-name f)) (mk-vec params) body))))

;; tuple-canon — tuple<prim,…> params written packed to scratch (8-byte
;; padded between slots), tuple result lifted to a vector.
(defn vs-synth-tuple-canon-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (__vs-formCount (vs--wt-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (vs--acc-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem")
        let-bindings (reader-accum-new)
        call-args (reader-accum-new)
        param-specs (vs--wt-param-specs shape)
        _2 (do (vs--acc-push let-bindings inst) (vs--acc-push let-bindings inst-getter)
               (vs--acc-push let-bindings mem)
               (vs--acc-push let-bindings (mk-list (vs--acc2 (sym-fn "wasm-memory-of") inst))))
        scratch-end
        (loop [i 0 scratch-off 1024 write-idx 0]
          (if (>= i nparams)
            scratch-off
            (let [spec (__vs-formNth param-specs i) kind (vs--wt-kind spec)]
              (cond
                (= kind "prim")
                  (do (vs--acc-push call-args (__vs-formNth params i)) (recur (+ i 1) scratch-off write-idx))
                (= kind "tuple-prim")
                  (let [ptr-sym (sym-fn (str "_p" i))
                        fields (vs--wt-fields (vs--wt-layout spec))
                        nfields (__vs-formCount fields)
                        _3 (do (vs--acc-push let-bindings ptr-sym) (vs--acc-push let-bindings scratch-off))
                        wi2 (loop [j 0 wi write-idx]
                              (if (< j nfields)
                                (let [fld (__vs-formNth fields j)
                                      write-fn (vs-prim-write-fn (vs--wt-type fld))
                                      addr (if (= (vs--wt-offset fld) 0) ptr-sym
                                             (mk-list (vs--acc3 (sym-fn "+") ptr-sym (vs--wt-offset fld))))
                                      elt (mk-list (vs--acc3 (sym-fn "nth") (__vs-formNth params i) j))]
                                  (vs--acc-push let-bindings (sym-fn (str "_w" wi)))
                                  (vs--acc-push let-bindings (mk-list (vs--acc4 (sym-fn write-fn) mem addr elt)))
                                  (recur (+ j 1) (+ wi 1)))
                                wi))
                        so2 (+ scratch-off (vs--wt-total-size (vs--wt-layout spec)))]
                    (vs--acc-push call-args ptr-sym)
                    (recur (+ i 1) (__vs-alignUp so2 8) wi2))
                :else (recur (+ i 1) scratch-off write-idx)))))
        rs (vs--wt-result-spec shape)
        rs-kind (vs--wt-kind rs)
        result-expr
        (cond
          (= rs-kind "tuple-prim")
            (let [out-ptr (sym-fn "_outPtr")
                  _ (do (vs--acc-push let-bindings out-ptr) (vs--acc-push let-bindings scratch-end)
                        (vs--acc-push call-args out-ptr)
                        (vs--acc-push let-bindings (sym-fn "_"))
                        (vs--acc-push let-bindings (mk-list (__vs-jsConcat
                                                          (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f)) call-args))))
                  fields (vs--wt-fields (vs--wt-layout rs))
                  nfields (__vs-formCount fields)
                  field-reads (reader-accum-new)]
              (loop [j 0]
                (when (< j nfields)
                  (let [fld (__vs-formNth fields j)
                        read-fn (vs-prim-read-fn (vs--wt-type fld))
                        addr (if (= (vs--wt-offset fld) 0) out-ptr
                               (mk-list (vs--acc3 (sym-fn "+") out-ptr (vs--wt-offset fld))))]
                    (vs--acc-push field-reads (mk-list (vs--acc3 (sym-fn read-fn) mem addr))))
                  (recur (+ j 1))))
              (mk-vec field-reads))
          (= rs-kind "prim")
            (mk-list (__vs-jsConcat (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f)) call-args))
          :else
            (do (vs--acc-push let-bindings (sym-fn "_"))
                (vs--acc-push let-bindings (mk-list (__vs-jsConcat
                                                   (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f)) call-args)))
                nil))
        body (mk-list (vs--acc3 (sym-fn "let") (mk-vec let-bindings) result-expr))]
    (mk-list (vs--acc4 (sym-fn "defn") (sym-fn (vs--wt-name f)) (mk-vec params) body))))

;; record-prim — record params (keyword-keyed maps) written field-by-field
;; to scratch at natural offsets; record result lifted to a {:field …} map.
(defn vs-synth-record-prim-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (__vs-formCount (vs--wt-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (vs--acc-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem")
        let-bindings (reader-accum-new)
        call-args (reader-accum-new)
        param-specs (vs--wt-param-specs shape)
        _2 (do (vs--acc-push let-bindings inst) (vs--acc-push let-bindings inst-getter)
               (vs--acc-push let-bindings mem)
               (vs--acc-push let-bindings (mk-list (vs--acc2 (sym-fn "wasm-memory-of") inst))))
        scratch-end
        (loop [i 0 scratch-off 1024 write-idx 0]
          (if (>= i nparams)
            scratch-off
            (let [spec (__vs-formNth param-specs i) kind (vs--wt-kind spec)]
              (cond
                (= kind "prim")
                  (do (vs--acc-push call-args (__vs-formNth params i)) (recur (+ i 1) scratch-off write-idx))
                (= kind "record")
                  (let [ptr-sym (sym-fn (str "_p" i))
                        fields (vs--wt-fields (vs--wt-layout spec))
                        nfields (__vs-formCount fields)
                        _3 (do (vs--acc-push let-bindings ptr-sym) (vs--acc-push let-bindings scratch-off))
                        wi2 (loop [j 0 wi write-idx]
                              (if (< j nfields)
                                (let [fld (__vs-formNth fields j)
                                      write-fn (vs-prim-write-fn (vs--wt-type fld))
                                      field-val (mk-list (vs--acc3 (sym-fn "get") (__vs-formNth params i) (vs-kw (str ":" (vs--wt-name fld)))))
                                      addr (if (= (vs--wt-offset fld) 0) ptr-sym
                                             (mk-list (vs--acc3 (sym-fn "+") ptr-sym (vs--wt-offset fld))))]
                                  (vs--acc-push let-bindings (sym-fn (str "_w" wi)))
                                  (vs--acc-push let-bindings (mk-list (vs--acc4 (sym-fn write-fn) mem addr field-val)))
                                  (recur (+ j 1) (+ wi 1)))
                                wi))]
                    (vs--acc-push call-args ptr-sym)
                    (recur (+ i 1) (+ scratch-off (vs--wt-total-size (vs--wt-layout spec))) wi2))
                :else (recur (+ i 1) scratch-off write-idx)))))
        rs (vs--wt-result-spec shape)
        rs-kind (vs--wt-kind rs)
        result-expr
        (cond
          (= rs-kind "record")
            (let [out-ptr (sym-fn "_outPtr")
                  _ (do (vs--acc-push let-bindings out-ptr) (vs--acc-push let-bindings scratch-end)
                        (vs--acc-push call-args out-ptr)
                        (vs--acc-push let-bindings (sym-fn "_"))
                        (vs--acc-push let-bindings (mk-list (__vs-jsConcat
                                                          (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f)) call-args))))
                  fields (vs--wt-fields (vs--wt-layout rs))
                  nfields (__vs-formCount fields)
                  map-pairs (reader-accum-new)]
              (loop [j 0]
                (when (< j nfields)
                  (let [fld (__vs-formNth fields j)
                        read-fn (vs-prim-read-fn (vs--wt-type fld))
                        addr (if (= (vs--wt-offset fld) 0) out-ptr
                               (mk-list (vs--acc3 (sym-fn "+") out-ptr (vs--wt-offset fld))))]
                    (vs--acc-push map-pairs (vs--acc2 (str ":" (vs--wt-name fld)) (mk-list (vs--acc3 (sym-fn read-fn) mem addr)))))
                  (recur (+ j 1))))
              (vs-kw-map mk-list mk-vec map-pairs))
          (= rs-kind "prim")
            (mk-list (__vs-jsConcat (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f)) call-args))
          :else
            (do (vs--acc-push let-bindings (sym-fn "_"))
                (vs--acc-push let-bindings (mk-list (__vs-jsConcat
                                                   (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f)) call-args)))
                nil))
        body (mk-list (vs--acc3 (sym-fn "let") (mk-vec let-bindings) result-expr))]
    (mk-list (vs--acc4 (sym-fn "defn") (sym-fn (vs--wt-name f)) (mk-vec params) body))))

(defn vs-synth-result-canon-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (__vs-formCount (vs--wt-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (vs--acc-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem")
        let-bindings (reader-accum-new)
        call-args (reader-accum-new)
        param-specs (vs--wt-param-specs shape)
        nth0 (fn [v] (mk-list (vs--acc3 (sym-fn "nth") v 0)))
        is-err-expr (fn [v] (mk-list (vs--acc3 (sym-fn "and") (mk-list (vs--acc2 (sym-fn "vector?") v)) (mk-list (vs--acc3 (sym-fn "=") (nth0 v) (vs-kw ":err"))))))
        payload-expr (fn [v] (mk-list (vs--acc4 (sym-fn "if") (mk-list (vs--acc3 (sym-fn "and") (mk-list (vs--acc2 (sym-fn "vector?") v)) (mk-list (vs--acc3 (sym-fn "or") (mk-list (vs--acc3 (sym-fn "=") (nth0 v) (vs-kw ":ok"))) (mk-list (vs--acc3 (sym-fn "=") (nth0 v) (vs-kw ":err"))))))) (mk-list (vs--acc3 (sym-fn "nth") v 1)) v)))
        _2 (do (vs--acc-push let-bindings inst) (vs--acc-push let-bindings inst-getter)
               (vs--acc-push let-bindings mem)
               (vs--acc-push let-bindings (mk-list (vs--acc2 (sym-fn "wasm-memory-of") inst))))
        scratch-end
        (loop [i 0 scratch-off 1024 write-idx 0]
          (if (>= i nparams)
            scratch-off
            (let [spec (__vs-formNth param-specs i)
                  kind (vs--wt-kind spec)]
              (cond
                (= kind "prim")
                  (do (vs--acc-push call-args (__vs-formNth params i))
                      (recur (+ i 1) scratch-off write-idx))
                (= kind "result-prim")
                  (let [ptr-sym (sym-fn (str "_p" i))
                        is-err-sym (sym-fn (str "_isErr" i))
                        payload-sym (sym-fn (str "_pl" i))
                        ok-write (vs-prim-write-fn (vs--wt-ok-type spec))
                        err-write (vs-prim-write-fn (vs--wt-err-type spec))
                        payload-addr (mk-list (vs--acc3 (sym-fn "+") ptr-sym 8))
                        write-payload (if (= ok-write err-write)
                                        (mk-list (vs--acc4 (sym-fn ok-write) mem payload-addr payload-sym))
                                        (mk-list (vs--acc4 (sym-fn "if") is-err-sym (mk-list (vs--acc4 (sym-fn err-write) mem payload-addr payload-sym)) (mk-list (vs--acc4 (sym-fn ok-write) mem payload-addr payload-sym)))))]
                    (vs--acc-push let-bindings ptr-sym) (vs--acc-push let-bindings scratch-off)
                    (vs--acc-push let-bindings is-err-sym) (vs--acc-push let-bindings (is-err-expr (__vs-formNth params i)))
                    (vs--acc-push let-bindings payload-sym) (vs--acc-push let-bindings (payload-expr (__vs-formNth params i)))
                    (vs--acc-push let-bindings (sym-fn (str "_w" write-idx)))
                    (vs--acc-push let-bindings (mk-list (vs--acc4 (sym-fn "wasm-memory-write-s32") mem ptr-sym (mk-list (vs--acc4 (sym-fn "if") is-err-sym 0 1)))))
                    (vs--acc-push let-bindings (sym-fn (str "_w" (+ write-idx 1))))
                    (vs--acc-push let-bindings write-payload)
                    (vs--acc-push call-args ptr-sym)
                    (recur (+ i 1) (+ scratch-off 16) (+ write-idx 2)))
                :else (recur (+ i 1) scratch-off write-idx)))))
        rs (vs--wt-result-spec shape)
        rs-kind (vs--wt-kind rs)
        result-expr
        (cond
          (= rs-kind "result-prim")
            (let [out-ptr (sym-fn "_outPtr")
                  _ (do (vs--acc-push let-bindings out-ptr) (vs--acc-push let-bindings scratch-end)
                        (vs--acc-push call-args out-ptr)
                        (vs--acc-push let-bindings (sym-fn "_"))
                        (vs--acc-push let-bindings (mk-list (__vs-jsConcat
                                                          (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f))
                                                          call-args))))
                  disc (sym-fn "_disc")
                  _2 (do (vs--acc-push let-bindings disc)
                         (vs--acc-push let-bindings (mk-list (vs--acc3 (sym-fn "wasm-memory-read-s32") mem out-ptr))))
                  ok-read (vs-prim-read-fn (vs--wt-ok-type rs))
                  err-read (vs-prim-read-fn (vs--wt-err-type rs))
                  value-pos (mk-list (vs--acc3 (sym-fn "+") out-ptr 8))
                  ok-branch (mk-list (vs--acc3 (sym-fn ok-read) mem value-pos))
                  err-payload (mk-list (vs--acc3 (sym-fn err-read) mem value-pos))
                  err-map (vs-kw-map mk-list mk-vec
                            (vs--acc2 (vs--acc2 ":tag" (vs-kw ":err")) (vs--acc2 ":payload" err-payload)))
                  err-branch (mk-list (vs--acc2 (sym-fn "throw") (mk-list (vs--acc3 (sym-fn "ex-info") "wit error" err-map))))]
              (mk-list (vs--acc4 (sym-fn "if") (mk-list (vs--acc3 (sym-fn "=") disc 1)) ok-branch err-branch)))
          (= rs-kind "prim")
            (mk-list (__vs-jsConcat (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f)) call-args))
          :else
            (do (vs--acc-push let-bindings (sym-fn "_"))
                (vs--acc-push let-bindings (mk-list (__vs-jsConcat
                                                   (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f))
                                                   call-args)))
                nil))
        body (mk-list (vs--acc3 (sym-fn "let") (mk-vec let-bindings) result-expr))]
    (mk-list (vs--acc4 (sym-fn "defn") (sym-fn (vs--wt-name f)) (mk-vec params) body))))

;; variant-result: read disc, dispatch a nested-if chain over cases
;; (void => [:tag], prim => [:tag v], string => [:tag (decode …)]).
(defn vs-synth-variant-result-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (__vs-formCount (vs--wt-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (vs--acc-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem") out-ptr (sym-fn "_outPtr") u (sym-fn "_") disc (sym-fn "_disc")
        let-bindings (mk-vec (vs--acc-cat (vs--acc7 inst inst-getter mem (mk-list (vs--acc2 (sym-fn "wasm-memory-of") inst)) out-ptr 1024 u) (vs--acc3 (mk-list (__vs-jsConcat (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f))
                                            (__vs-jsConcat params (vs--acc1 out-ptr)))) disc (mk-list (vs--acc3 (sym-fn "wasm-memory-read-s32") mem out-ptr)))))
        cases (vs--wt-cases shape)
        ncases (__vs-formCount cases)
        chain (loop [i (- ncases 1)
                     chain (mk-list (vs--acc2 (sym-fn "throw") (mk-list (vs--acc2 (sym-fn "js/Error.") (str "variant " (vs--wt-name shape) ": invalid disc")))))]
                (if (>= i 0)
                  (let [c (__vs-formNth cases i)
                        pk (vs--wt-kind (vs--wt-payload c))
                        case-form (cond
                                    (= pk "void") (mk-vec (vs--acc1 (vs-kw (str ":" (vs--wt-name c)))))
                                    (= pk "prim")
                                      (let [read-fn (vs-prim-read-fn (vs--wt-name (vs--wt-payload c)))
                                            payload-val (mk-list (vs--acc3 (sym-fn read-fn) mem (mk-list (vs--acc3 (sym-fn "+") out-ptr 8))))]
                                        (mk-vec (vs--acc2 (vs-kw (str ":" (vs--wt-name c))) payload-val)))
                                    (= pk "string")
                                      (let [len-sym (sym-fn (str "_l" i))
                                            str-read (mk-list (vs--acc3 (sym-fn "let") (mk-vec (vs--acc2 len-sym (mk-list (vs--acc3 (sym-fn "wasm-memory-read-s32") mem (mk-list (vs--acc3 (sym-fn "+") out-ptr 4)))))) (mk-list (vs--acc4 (sym-fn "wasm-memory-decode-utf8") mem (mk-list (vs--acc3 (sym-fn "+") out-ptr 8)) len-sym))))]
                                        (mk-vec (vs--acc2 (vs-kw (str ":" (vs--wt-name c))) str-read)))
                                    :else nil)]
                    (recur (- i 1)
                      (mk-list (vs--acc4 (sym-fn "if") (mk-list (vs--acc3 (sym-fn "=") disc i)) case-form chain))))
                  chain))
        body (mk-list (vs--acc3 (sym-fn "let") let-bindings chain))]
    (mk-list (vs--acc4 (sym-fn "defn") (sym-fn (vs--wt-name f)) (mk-vec params) body))))

;; ══ LANE wit-subtree-port · A18 residue — variant-canon ══════════════
;; Port of analyzer_host.js:3346-3508 `_synthVariantCanonFn`: the ONE
;; synthesizer family REGION 8 was missing (the other 15 A18 rows were
;; already here). Same arg shape, same node-for-node bar as the canon
;; synthesizers above. Two constants are inlined the way this region
;; already inlines `_WIT_SCRATCH_BASE` as the literal 1024:
;; `_VARIANT_STRING_BUDGET` = 4096 and its header-deducted payload
;; budget 4096-8 = 4088. Split into three fns because the lower-chain
;; and lift-chain are pure form-builders — the JS keeps them inline, but
;; the emitted forms are identical either way and the seams give the
;; parity battery per-chain granularity.

;; max payload bytes over a variant's cases; floor 8 (the disc+payload
;; header), strings claim the whole header-deducted scratch budget.
(defn vs-variant-payload-max [spec]
  (let [cases (vs--wt-cases spec)
        ncases (__vs-formCount cases)]
    (loop [i 0 m 8]
      (if (>= i ncases)
        m
        (let [c (__vs-formNth cases i)
              pk (vs--wt-kind (vs--wt-payload c))
              sz (cond
                   (= pk "prim") (vs-prim-size (vs--wt-name (vs--wt-payload c)))
                   (= pk "string") 4088
                   :else 0)]
          (recur (+ i 1) (if (> sz m) sz m)))))))

;; lowering chain for ONE variant param: (if (= tag :case) <write> …),
;; innermost branch = the invalid-tag throw. Branch writes are
;; [disc:i32 @+0] plus the case payload ([value:P @+8] for prim,
;; [len:i32 @+4][bytes @+8] for string, nothing for void). The string
;; branch emits a post-encode overflow guard so a too-large payload
;; throws before the corrupted memory reaches the wasm-call.
(defn vs-variant-lower-chain [mks spec mem ptr-sym tag-sym param-sym pi]
  ;; mks packs [mk-list mk-vec sym-fn]: the wuni frame admits at most 7 params
  ;; and this member had 9 (the vs-synth-dispatch pattern, ledger 53/X-1).
  (let [mk-list (nth mks 0)
        mk-vec  (nth mks 1)
        sym-fn  (nth mks 2)
        cases (vs--wt-cases spec)
        ncases (__vs-formCount cases)]
    (loop [ci (- ncases 1)
           chain (mk-list (vs--acc2 (sym-fn "throw") (mk-list (vs--acc2 (sym-fn "js/Error.") (str "variant " (vs--wt-name spec) ": invalid tag")))))]
      (if (>= ci 0)
        (let [c (__vs-formNth cases ci)
              pk (vs--wt-kind (vs--wt-payload c))
              write-disc (mk-list (vs--acc4 (sym-fn "wasm-memory-write-s32") mem ptr-sym ci))
              branch-expr
              (cond
                (= pk "void") write-disc
                (= pk "prim")
                  (let [write-fn (vs-prim-write-fn (vs--wt-name (vs--wt-payload c)))
                        payload-val (mk-list (vs--acc3 (sym-fn "nth") param-sym 1))]
                    (mk-list (vs--acc3 (sym-fn "do") write-disc (mk-list (vs--acc4 (sym-fn write-fn) mem (mk-list (vs--acc3 (sym-fn "+") ptr-sym 8)) payload-val)))))
                :else
                  (let [payload-val (mk-list (vs--acc3 (sym-fn "nth") param-sym 1))
                        len-sym (sym-fn (str "_sL" pi "_" ci))
                        overflow-guard
                        (mk-list (vs--acc4 (sym-fn "if") (mk-list (vs--acc3 (sym-fn ">") len-sym 4088)) (mk-list (vs--acc2 (sym-fn "throw") (mk-list (vs--acc2 (sym-fn "js/Error.") (str "variant " (vs--wt-name spec) "/:" (vs--wt-name c)
                                                              ": string payload exceeds "
                                                              4088 "-byte scratch budget"))))) nil))]
                    (mk-list (vs--acc3 (sym-fn "let") (mk-vec (vs--acc2 len-sym (mk-list (vs--acc4 (sym-fn "wasm-memory-encode-utf8") mem (mk-list (vs--acc3 (sym-fn "+") ptr-sym 8)) payload-val)))) (mk-list (vs--acc4 (sym-fn "do") overflow-guard write-disc (mk-list (vs--acc4 (sym-fn "wasm-memory-write-s32") mem (mk-list (vs--acc3 (sym-fn "+") ptr-sym 4)) len-sym))))))))]
          (recur (- ci 1)
            (mk-list (vs--acc4 (sym-fn "if") (mk-list (vs--acc3 (sym-fn "=") tag-sym (vs-kw (str ":" (vs--wt-name c))))) branch-expr chain))))
        chain))))

;; lifting chain for a variant RESULT: (if (= disc N) [:case payload] …).
;; Mirrors vs-synth-variant-result-fn's chain but over the canon slot
;; symbols (out-ptr / _disc) and with the `_rL<ci>` string len binding
;; the JS uses here (the result-fn spells it `_l<i>`).
(defn vs-variant-lift-chain [mk-list mk-vec sym-fn rs mem out-ptr disc-sym]
  (let [cases (vs--wt-cases rs)
        ncases (__vs-formCount cases)]
    (loop [ci (- ncases 1)
           chain (mk-list (vs--acc2 (sym-fn "throw") (mk-list (vs--acc2 (sym-fn "js/Error.") (str "variant " (vs--wt-name rs) ": invalid disc")))))]
      (if (>= ci 0)
        (let [c (__vs-formNth cases ci)
              pk (vs--wt-kind (vs--wt-payload c))
              case-form
              (cond
                (= pk "void") (mk-vec (vs--acc1 (vs-kw (str ":" (vs--wt-name c)))))
                (= pk "prim")
                  (let [read-fn (vs-prim-read-fn (vs--wt-name (vs--wt-payload c)))]
                    (mk-vec (vs--acc2 (vs-kw (str ":" (vs--wt-name c))) (mk-list (vs--acc3 (sym-fn read-fn) mem (mk-list (vs--acc3 (sym-fn "+") out-ptr 8)))))))
                :else
                  (let [len-sym (sym-fn (str "_rL" ci))]
                    (mk-vec (vs--acc2 (vs-kw (str ":" (vs--wt-name c))) (mk-list (vs--acc3 (sym-fn "let") (mk-vec (vs--acc2 len-sym (mk-list (vs--acc3 (sym-fn "wasm-memory-read-s32") mem (mk-list (vs--acc3 (sym-fn "+") out-ptr 4)))))) (mk-list (vs--acc4 (sym-fn "wasm-memory-decode-utf8") mem (mk-list (vs--acc3 (sym-fn "+") out-ptr 8)) len-sym))))))))]
          (recur (- ci 1)
            (mk-list (vs--acc4 (sym-fn "if") (mk-list (vs--acc3 (sym-fn "=") disc-sym ci)) case-form chain))))
        chain))))

;; variant-canon — variant params lowered to scratch slots (8-byte
;; aligned between slots), variant result lifted back to a [:tag payload]
;; vector. Prim params pass straight through.
(defn vs-synth-variant-canon-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (__vs-formCount (vs--wt-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (vs--acc-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem")
        let-bindings (reader-accum-new)
        call-args (reader-accum-new)
        param-specs (vs--wt-param-specs shape)
        _2 (do (vs--acc-push let-bindings inst) (vs--acc-push let-bindings inst-getter)
               (vs--acc-push let-bindings mem)
               (vs--acc-push let-bindings (mk-list (vs--acc2 (sym-fn "wasm-memory-of") inst))))
        scratch-end
        (loop [i 0 scratch-off 1024 write-idx 0]
          (if (>= i nparams)
            scratch-off
            (let [spec (__vs-formNth param-specs i) kind (vs--wt-kind spec)]
              (cond
                (= kind "prim")
                  (do (vs--acc-push call-args (__vs-formNth params i)) (recur (+ i 1) scratch-off write-idx))
                (= kind "variant")
                  (let [ptr-sym (sym-fn (str "_p" i))
                        tag-sym (sym-fn (str "_tag" i))
                        _3 (do (vs--acc-push let-bindings ptr-sym) (vs--acc-push let-bindings scratch-off)
                               (vs--acc-push let-bindings tag-sym)
                               (vs--acc-push let-bindings (mk-list (vs--acc3 (sym-fn "nth") (__vs-formNth params i) 0))))
                        chain (vs-variant-lower-chain [mk-list mk-vec sym-fn] spec mem ptr-sym tag-sym
                                                      (__vs-formNth params i) i)
                        _4 (do (vs--acc-push let-bindings (sym-fn (str "_w" write-idx)))
                               (vs--acc-push let-bindings chain)
                               (vs--acc-push call-args ptr-sym))
                        so2 (+ scratch-off (+ 8 (vs-variant-payload-max spec)))]
                    (recur (+ i 1) (__vs-alignUp so2 8) (+ write-idx 1)))
                :else (recur (+ i 1) scratch-off write-idx)))))
        rs (vs--wt-result-spec shape)
        rs-kind (vs--wt-kind rs)
        result-expr
        (cond
          (= rs-kind "variant")
            (let [out-ptr (sym-fn "_outPtr")
                  _ (do (vs--acc-push let-bindings out-ptr) (vs--acc-push let-bindings scratch-end)
                        (vs--acc-push call-args out-ptr)
                        (vs--acc-push let-bindings (sym-fn "_"))
                        (vs--acc-push let-bindings (mk-list (__vs-jsConcat
                                                           (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f))
                                                           call-args))))
                  disc (sym-fn "_disc")
                  _2 (do (vs--acc-push let-bindings disc)
                         (vs--acc-push let-bindings (mk-list (vs--acc3 (sym-fn "wasm-memory-read-s32") mem out-ptr))))]
              (vs-variant-lift-chain mk-list mk-vec sym-fn rs mem out-ptr disc))
          (= rs-kind "prim")
            (mk-list (__vs-jsConcat (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f)) call-args))
          :else
            (do (vs--acc-push let-bindings (sym-fn "_"))
                (vs--acc-push let-bindings (mk-list (__vs-jsConcat
                                                   (vs--acc3 (sym-fn "wasm-call") inst (vs--wt-name f)) call-args)))
                nil))
        body (mk-list (vs--acc3 (sym-fn "let") (mk-vec let-bindings) result-expr))]
    (mk-list (vs--acc4 (sym-fn "defn") (sym-fn (vs--wt-name f)) (mk-vec params) body))))
;; ══ end LANE wit-subtree-port · A18 residue ══════════════════════════

;; type companions for a primitive-field record: a positional make-NAME
;; constructor and a NAME? map predicate. Returns [{name form} …].
(defn vs-synth-type-companions [mk-list mk-vec sym-fn t]
  (if (or (not (= (vs--wt-kind t) "record"))
          (not (vs--acc-every? (vs--wt-fields t) (fn [fld] (vs-is-wit-primitive (vs--wt-type fld))))))
    (reader-accum-new)
    (let [fields (vs--wt-fields t)
          nfields (vs--acc-count fields)
          out (reader-accum-new)
          field-syms (reader-accum-new)
          _ (loop [i 0] (when (< i nfields)
                          (vs--acc-push field-syms (sym-fn (vs--wt-name (__vs-jsNth fields i))))
                          (recur (+ i 1))))
          ctor-pairs (reader-accum-new)
          _2 (loop [i 0] (when (< i nfields)
                           (vs--acc-push ctor-pairs (vs--acc2 (str ":" (vs--wt-name (__vs-jsNth fields i))) (__vs-jsNth field-syms i)))
                           (recur (+ i 1))))
          ctor-map (vs-kw-map mk-list mk-vec ctor-pairs)
          mk-name (str "make-" (vs--wt-name t))
          _3 (vs--acc-push out (vs--acc3 "companion" mk-name
                              (mk-list (vs--acc4 (sym-fn "defn") (sym-fn mk-name) (mk-vec field-syms) ctor-map))))
          arg (sym-fn "_m")
          checks (reader-accum-new)
          _4 (vs--acc-push checks (mk-list (vs--acc2 (sym-fn "map?") arg)))
          _5 (loop [i 0] (when (< i nfields)
                           (vs--acc-push checks (mk-list (vs--acc3 (sym-fn "contains?") arg (vs-kw (str ":" (vs--wt-name (__vs-jsNth fields i)))))))
                           (recur (+ i 1))))
          pred-name (str (vs--wt-name t) "?")]
      (vs--acc-push out (vs--acc3 "companion" pred-name
                       (mk-list (vs--acc4 (sym-fn "defn") (sym-fn pred-name) (mk-vec (vs--acc1 arg)) (mk-list (__vs-jsConcat (vs--acc1 (sym-fn "and")) checks))))))
      out)))

;; ── syntax-quote expander + form printer + bind-map helper ──────────
;; vs-syntax-quote-expand ports _syntaxQuoteExpand: unquote passthrough,
;; bare-symbol qualify/quote, ~@ splice via (apply concat …), recursive
;; list/vector rebuild. Recurses through itself; reader forms built with
;; the global makeList/sym bridges.
(defn vs-syntax-quote-expand [form scope ns opts]
  (cond
    (and (__vs-isList form) (= (__vs-formCount form) 2)
         (__vs-isSym (__vs-formNth form 0)) (= (__vs-symName (__vs-formNth form 0)) "unquote"))
      (__vs-formNth form 1)
    (__vs-isSym form)
      (let [n (__vs-symName form) sn (__vs-symNs form)]
        (if (and (not sn) (not (__vs-isSpecialForm n)) (not (vs.analyzer-scope/sc-lookup scope n)))
          (__vs-makeList (vs--acc2 (__vs-sym "quote") (__vs-sym (str (vs.analyzer-scope/nsc-name ns) "/" n))))
          (__vs-makeList (vs--acc2 (__vs-sym "quote") form))))
    (and (not (__vs-isList form)) (not (__vs-isVector form)))
      (__vs-makeList (vs--acc2 (__vs-sym "quote") form))
    :else
      (let [has-splice (and (__vs-isList form)
                            (vs--acc-some? form (fn [el] (and (__vs-isList el) (= (__vs-formCount el) 2)
                                                             (__vs-isSym (__vs-formNth el 0))
                                                             (= (__vs-symName (__vs-formNth el 0)) "unquote-splicing")))))]
        (cond
          has-splice
            (let [parts (reader-accum-new)
                  n (__vs-formCount form)]
              (loop [i 0]
                (when (< i n)
                  (let [el (__vs-formNth form i)]
                    (if (and (__vs-isList el) (= (__vs-formCount el) 2)
                             (__vs-isSym (__vs-formNth el 0)) (= (__vs-symName (__vs-formNth el 0)) "unquote-splicing"))
                      (vs--acc-push parts (__vs-formNth el 1))
                      (vs--acc-push parts (__vs-makeList (vs--acc2 (__vs-sym "list") (vs-syntax-quote-expand el scope ns opts))))))
                  (recur (+ i 1))))
              (__vs-makeList (vs--acc3 (__vs-sym "apply") (__vs-sym "concat") (__vs-makeList (__vs-jsConcat (vs--acc1 (__vs-sym "list")) parts)))))
          (__vs-isVector form)
            (let [expanded (vs--acc-map form (fn [el] (vs-syntax-quote-expand el scope ns opts)))]
              (__vs-makeList (vs--acc2 (__vs-sym "vec") (__vs-makeList (__vs-jsConcat (vs--acc1 (__vs-sym "list")) expanded)))))
          :else
            (let [expanded (vs--acc-map form (fn [el] (vs-syntax-quote-expand el scope ns opts)))]
              (__vs-makeList (__vs-jsConcat (vs--acc1 (__vs-sym "list")) expanded)))))))

;; vs-form-to-string — formToString: a reader form rendered back to text.
(defn vs-form-to-string [form]
  (cond
    (nil? form) "nil"
    (__vs-isStr form) (__vs-jsonStringify form)
    (or (__vs-isNumber form) (__vs-isBoolean form)) (__vs-jsToString form)
    (__vs-isSym form) (str (if (.-ns form) (str (.-ns form) "/") "") (__vs-symName form))
    (__vs-isKeyword form) (str ":" (if (.-ns form) (str (.-ns form) "/") "") (.-name form))
    (and (__vs-isJsArray form) (= (.-_type form) "list"))
      (str "(" (.join (.map form vs-form-to-string) " ") ")")
    (and (__vs-isJsArray form) (= (.-_type form) "vector"))
      (str "[" (.join (.map form vs-form-to-string) " ") "]")
    :else (__vs-jsToString form)))

;; vs-bind-map-entries — _bindMapEntries: reader map (flat [k v …]) or a
;; plain object → [{key sig} …]; _type/_meta keys skipped.
(defn vs-bind-map-entries [bind-map]
  (let [out (reader-accum-new)]
    (cond
      (or (not bind-map) (not (__vs-isObject bind-map))) out
      (__vs-isJsArray bind-map)
        (let [n (vs--acc-count bind-map)]
          (loop [i 0]
            (if (< (+ i 1) n)
              (do (vs--acc-push out (vs--acc3 "bind-entry" (__vs-jsNth bind-map i) (__vs-jsNth bind-map (+ i 1))))
                  (recur (+ i 2)))
              out)))
      :else
        (let [ks (__vs-objKeys bind-map)
              n (vs--acc-count ks)]
          (loop [i 0]
            (if (< i n)
              (let [k (__vs-jsNth ks i)]
                (when (and (not (= k "_type")) (not (= k "_meta")))
                  (vs--acc-push out (vs--acc3 "bind-entry" (__vs-sym k) (__vs-objGet bind-map k))))
                (recur (+ i 1)))
              out))))))

;; ── WIT orchestration leaves + loc/childOpts atoms + macro-template ─
;; small WIT orchestrator helpers (parser ref, node-fs probe, interface pick).
(defn vs-get-wit-parser [] (fn [src fname] (vs-wit-parse src fname)))

(defn vs-node-fs-for-wit [] (vs--wt-node-fs))

(defn vs-pick-interface [ast wm]
  (let [ifaces (vs--wt-interfaces ast)]
    (if (or (not ifaces) (= (vs--acc-count ifaces) 0))
      nil
      (if (vs.analyzer-scope/nsmod-interface wm)
        (vs--acc-find ifaces (fn [i] (= (vs--wt-name i) (vs.analyzer-scope/nsmod-interface wm))))
        (__vs-jsNth ifaces 0)))))

;; extractLoc / _childOpts / _attachStructPath ported as .vs (the *Raw JS
;; bodies remain the de-delegation bridges; these are the .vs counterparts
;; on the self-host surface, faithful to analyzer.js).
(defn vs-extract-loc [form]
  (if (and form (__vs-isObject form))
    (let [m (.-_meta form)]
      (if (and m (not (nil? (.-line m))))
        (__vs-jsObj "line" (.-line m) "col" (.-col m) "endLine" (.-endLine m) "endCol" (.-endCol m))
        (let [sm (.-meta form)]
          (if (and sm (not (nil? (.-line sm))))
            (__vs-jsObj "line" (.-line sm) "col" (.-col sm))
            nil))))
    nil))

(defn vs-child-opts [opts child-idx]
  (if (or (not opts) (not (.-_defName opts)))
    opts
    ;; wave-7 lane A unit 3a: the structPath seed stays a REAL JS array
    ;; (`__vs-arr1` = `js/Array.of`), NOT a `vs--acc1` handle — its own reader
    ;; `__vs-arrPush2` is `(.concat arr (js/Array.of x))`, and `.concat` on a
    ;; handle (a number) has no method. structPath's rep moves when its
    ;; consumers do (setProp -> anodeSetAux, and the IR/emit side), which is a
    ;; later unit; it is NOT part of the node spine this unit moved.
    (let [path (if (.-_structPath opts)
                 (__vs-arrPush2 (.-_structPath opts) child-idx)
                 (__vs-arr1 child-idx))]
      (__vs-objAssign opts "_structPath" path))))

(defn vs-attach-struct-path [node opts]
  (when (and node opts)
    (when (.-_structPath opts) (__vs-setProp node "structPath" (.-_structPath opts)))
    (when (.-_defName opts) (__vs-setProp node "defName" (.-_defName opts))))
  node)

;; expandTemplate / expandSyntaxQuote — the defmacro template engine.
(defn vs-expand-template [template bindings]
  (cond
    (__vs-isSym template)
      (let [t-name (__vs-symName template)]
        (if (vs--w7-b-has? bindings t-name) (vs--w7-b-get bindings t-name) template))
    (not (__vs-isList template)) template
    (and (= (__vs-formCount template) 2) (__vs-isSym (__vs-formNth template 0))
         (= (__vs-symName (__vs-formNth template 0)) "syntax-quote"))
      (vs-expand-syntax-quote (__vs-formNth template 1) bindings)
    (and (= (__vs-formCount template) 2) (__vs-isSym (__vs-formNth template 0))
         (= (__vs-symName (__vs-formNth template 0)) "unquote"))
      (let [inner (__vs-formNth template 1)]
        (if (and (__vs-isSym inner) (vs--w7-b-has? bindings (__vs-symName inner)))
          (vs--w7-b-get bindings (__vs-symName inner))
          inner))
    :else
      ;; wave-7 lane A unit 3b: `vs--acc-map` yields an ACCUMULATOR, so the
      ;; `_type` brand must come back through `__vs-setProp`'s RETURN — its plain
      ;; branch is `(let [o (if (js-number? obj) (resolve-accum-js obj) obj)]
      ;; (aset o key val) o)`, i.e. it resolves and hands back the branded array.
      ;; Discarding that return and yielding `result` only worked while
      ;; `__vs-arrMap` returned a real array; the returned VALUE is the same
      ;; branded array either way.
      (let [result (vs--acc-map template (fn [item] (vs-expand-template item bindings)))]
        (__vs-setProp result "_type" (.-_type template)))))

(defn vs-expand-syntax-quote [form bindings]
  (cond
    (or (nil? form) (not (__vs-isObject form))) form
    (__vs-isSym form) form
    (or (__vs-isList form) (__vs-isVector form))
      (if (and (__vs-isList form) (= (__vs-formCount form) 2) (__vs-isSym (__vs-formNth form 0))
               (= (__vs-symName (__vs-formNth form 0)) "unquote"))
        (let [inner (__vs-formNth form 1)]
          (if (and (__vs-isSym inner) (vs--w7-b-has? bindings (__vs-symName inner)))
            (vs--w7-b-get bindings (__vs-symName inner))
            inner))
        (let [result (reader-accum-new)
              n (__vs-formCount form)]
          (loop [i 0]
            (when (< i n)
              (let [item (__vs-formNth form i)]
                (if (and (__vs-isList item) (= (__vs-formCount item) 2) (__vs-isSym (__vs-formNth item 0))
                         (= (__vs-symName (__vs-formNth item 0)) "unquote-splicing"))
                  (let [inner (__vs-formNth item 1)
                        val (if (and (__vs-isSym inner) (vs--w7-b-has? bindings (__vs-symName inner)))
                              (vs--w7-b-get bindings (__vs-symName inner))
                              inner)]
                    (if (__vs-isJsArray val)
                      (vs--acc-push-all result val)
                      (vs--acc-push result val)))
                  (vs--acc-push result (vs-expand-syntax-quote item bindings))))
              (recur (+ i 1))))
          (__vs-setProp result "_type" (.-_type form))
          result))
    :else form))

;; ══ Z2 — fetched-209 leaf ports, batch A (same-name-defn conversion) ═════
;; P24–26 host-collapse lane, package Z2. Universe = the liveness census's
;; `fetched-209.txt` (the names the wasm ACTUALLY host-calls) minus Z1's 93
;; pinned collection/seq names. Recipe: the P24-irGet / P25 WP-4 precedent —
;; the kebab name STAYS and becomes a pure `.vs` defn in its owning namespace,
;; so the analyzer resolves it to a local def instead of emitting a host call.
;; The analyzer_host.js `runtime.<name> = …` mirrors are UNTOUCHED by this
;; commit (additive; the committed vs1 artifact still host-calls them, so
;; `check-artifact-staleness` stays 405/0). They are deleted — with the line
;; ratchet re-banked in the same commit — on regen day, per the staged patch
;; in the lane doc.
;;
;; Every body below is VALUE-IDENTICAL to the JS it replaces; the JS source
;; line is cited per defn. Idioms are restricted to ones already live INSIDE
;; the compiler cluster: property interop `(.-p x)` (analyzer.vs:512), method
;; interop `(.m x …)` (analyzer.vs:72/82/88), zero-arg method interop
;; (jit_wasm.vs:886, reader.vs:347), `(throw (ex-info …))` (analyzer.vs:1267),
;; and implicit-do bodies with a trailing nil (jit_wasm.vs:70). No new
;; `__vs-` vocabulary is introduced, so the ref universe does not grow.

;; ── scope constructors/mutators (analyzer_host.js:834-836, 881, 887) ──
;; s.child() / s.loopChild() are argument-free forwards. fnChild carries the
;; P18 nil-pad fidelity note verbatim: the wasm 1-arg call pads startSlot with
;; nil, and `isDef(null)` read that as an EXPLICIT start (nextSlot=null → slot
;; 0), so the JS bridge maps null/undefined back to a zero-arg call. The
;; zero-arg `(.fnChild s)` branch below IS that mapping — arguments.length is
;; 0, so the JS default runs, byte-identically.
(defn scope-child [s] (vs.analyzer-scope/sc-child s))
(defn scope-loop-child [s] (vs.analyzer-scope/sc-loop-child s))
(defn scope-fn-child [s startSlot]
  ;; WAVE 8 LANE A2 unit 1: `sc-fn-child` IS the nil-pad mapping — its body is
  ;; `(when (not (nil? start-slot)) (sc-set-next-slot! c start-slot))`, so the
  ;; two-branch `if` above collapsed into one call with no fidelity loss.
  (vs.analyzer-scope/sc-fn-child s startSlot))

;; analyzer_host.js:881 — `(scope, name, slot) => { scope.bindSelf(name, slot); }`
;; Statement body: the JS arrow's block returns undefined, so the trailing nil
;; is the value-identical VS spelling (the jit_wasm.vs:70 uni-mark shape).
(defn scope-bind-self [scope name slot]
  (vs.analyzer-scope/sc-bind-self! scope name slot)
  nil)

;; analyzer_host.js:887 — `(scope) => scope.closedOverAll()`
(defn scope-closed-over [scope]
  ;; WAVE 8 LANE A2 unit 1: the SFRAME closedOver SET, read natively in
  ;; insertion order (sc-closed-over-count / -at) into the core-vocab
  ;; accumulator every consumer of this value already takes — its one caller
  ;; hands it straight to `__vs-mkFormVec`, whose body resolves an accumulator
  ;; handle (`resolve-accum-js`) before the all-ints scan. Signs preserved:
  ;; `sc-closed-over-at` is an i32 slot read, so a negative fnself slot
  ;; (WALL-4) arrives verbatim.
  (let [n (vs.analyzer-scope/sc-closed-over-count scope)]
    (loop [i 0 acc (reader-accum-new)]
      (if (< i n)
        (recur (+ i 1) (reader-accum-push acc (vs.analyzer-scope/sc-closed-over-at scope i)))
        acc))))

;; analyzer_host.js:724 — lookup, then keep it only when it is a LOCAL.
;;   const l = scope.lookup(name);
;;   return (l && l.scope === 'local') ? l : null;
;; `l` is a binding-entry object or undefined; the JS truthiness test is a
;; nil test on that domain, so `nil?` is exact.
(defn scope-local [scope name]
  (let [l (vs.analyzer-scope/sc-lookup scope name)]
    (if (nil? l)
      nil
      (if (= (vs.analyzer-scope/bind-scope l) "local") l nil))))

;; ── ns-context reads/writes (analyzer_host.js:891, 947) ──
;; nsAddDef is a statement bridge (returns undefined) — trailing nil.
(defn __vs-nsAddDef [nsCtx name]
  (vs.analyzer-scope/nsc-add-def! nsCtx name)
  nil)

;; analyzer_host.js:947 — `(nsCtx && nsCtx.macros && nsCtx.macros[name]) || null`
;; The `|| null` normalizes a MISS (undefined) to null; a hit is a macro
;; function, always truthy, so the guard chain is exactly a nil chain.
;; .macros is a real host Map — scope_host mints (js/globalThis.Map.);
;; the vs1.wasm baked analyzer pins the Map shape until the rebake.
(defn __vs-nsMacroGet [nsCtx name]
  (if (nil? nsCtx)
    nil
    (let [ms (.-macros nsCtx)]
      (if (nil? ms)
        nil
        (let [m (.get ms name)]
          (if (nil? m) nil m))))))

;; ── opts reads (analyzer_host.js:730, 807, 808) ──
;; `!!(opts && opts.allowUnresolved)` — a strict boolean out of a flag field.
(defn opt-allow-unresolved [opts]
  (if (nil? opts)
    false
    (if (.-allowUnresolved opts) true false)))

;; `(opts ? opts._defName : undefined)` / `_structPath` — absent opts yields the
;; JS-boundary nil (LIT_NULL, per the Z6-e/jit.vs convention recorded in
;; CLAUDE.md §Session notes); every consumer tests nil-ness, not undefined-ness.
(defn opt-def-name [opts] (if (nil? opts) nil (.-_defName opts)))
(defn opt-struct-path [opts] (if (nil? opts) nil (.-_structPath opts)))

;; ── string / error leaves (analyzer_host.js:723, 755) ──
;; `(s, p) => s.startsWith(p)` — direct method interop, no new vocabulary.
(defn __vs-startsWith [s p] (.startsWith s p))

;; `__vs-throwErr` is deliberately NOT ported (Z2 batch A tried; the F0 leg-0
;; location-loss fix reverted it): it is EFFECT-ABI-special — its contract is
;; "throw a JS-OBSERVABLE Error carrying msg" (the P18 survivor fix at
;; vs-unported-throw exists because analyzer_test's resolve-error case OBSERVES
;; the message host-side). A .vs defn frames as a vs1 MEMBER, and then BOTH
;; routes trap message-less: the direct `call <fx>` (w_call_funcidx name+arity
;; match — refused since the F0 fix, the c73/c74 license class), AND the u.fN
;; host route itself — the boot's installModule binds the member wrapper under
;; munge(bare), which the hostFns proxy scan hits BEFORE any bare-strip
;; (jit_host.js hostFns get, module-runtime munged scan), so u.f1 lands back on
;; the member, whose (throw (ex-info …)) is the value-position IRThrow
;; `unreachable` trap (P17c Lane 3-C, jit_wasm.vs w5-emit-value NTHR arm).
;; MEASURED on the F0 fix-1 pair (1d1ccf50…): direct call gone, still
;; RuntimeError "unreachable" via wrap←f1. The name stays a HOST bridge: bare
;; `throwErr` registrations (analyzer_host.js runtime.throwErr, scope_host.js
;; mirror) — the committed pair's live route, message intact on every leg.

;; ── loop-budget read (analyzer_host.js:830) — YIELDED, NOT PORTED ──
;; `__vs-loopBudget` is in Z2's owned set but is NOT portable as a leaf, on two
;; independent counts found by auditing its call sites (recorded here so the
;; next session does not re-derive it):
;;   (1) LEG-LAYERED CROSS-NS ALIAS. analyzer_host.js:824-832 states it: the
;;       committed vs1 host-calls BOTH `vs.analyzer/__vs-loopBudget` (the FORM
;;       producer, analyzer.vs:369) and `vs.ir/__vs-loopBudget` (the NODE
;;       consumer, ir.vs:468), and the bare `__vs-`-strip resolves ONE name per
;;       proxy order — so the single JS body is deliberately UNIFIED over both
;;       input shapes. Only the vs.analyzer half is Z2's; the vs.ir half is not
;;       in the fetched-209 name-shaped set at all. Porting one half re-layers a
;;       multi-leg last-wins surface, which the lane fences forbid without an
;;       execution proof that the other leg is dead.
;;   (2) PRIMITIVE-TARGET PROPERTY READ. The JS reads `x._loopBudget` / `x._meta`
;;       raw, which is `undefined` on a non-object. The `.-p` spelling can lower
;;       to `$.propOrGet` (jit.vs:3078), whose `prop in target` THROWS on a
;;       primitive — the exact trap analyzer_scope.vs's parse-import header
;;       documents. At analyzer.vs:369 the argument is a FORM, which is a bare
;;       integer offset under the slab-form/ANODE posture.
;; It belongs with the registry-coupled tail, behind an execution census of both
;; legs — not in a leaf batch.
;;
;; ── THE BOTH-LEGS EXECUTION CENSUS IS NOW EXECUTED (2026-07-25). ──────────
;; Method: env-gated interposition at `_uniResolve` (the per-fetch choke point
;; every u.fN host call rides — the liveness-census method), keyed by the FULL
;; QUALIFIED name so the two legs of this alias are recorded SEPARATELY.
;; Working-tree-only, reverted post-run, never committed. Three legs: flag0
;; (vs1/source boot) · flag1 (VS_BOOT_ARTIFACTS=1) · the eval leg. A/B control
;; executed: instrument-on and instrument-off output byte-identical on both
;; boot legs, so the census is non-perturbing.
;;
;; MEASURED, 9 calls total (flag0 4 · flag1 4 · eval 1):
;;   · `vs.analyzer/__vs-loopBudget` RESOLVED + CALLED on all three legs.
;;   · `vs.ir/__vs-loopBudget`       NEVER RESOLVED on ANY leg.
;;   · argument rep on EVERY observed call: `array:list` — a JS array form.
;;     argPrimitive=false on 9/9. NEVER a bare integer, never a slab offset.
;;   · branch taken on EVERY observed call: the null fall-through. Neither
;;     `_loopBudget` nor `_meta.budget` was ever present.
;;
;; VERDICT — blocker count drops 2 → 1; the name STAYS HELD:
;;   (2) PRIMITIVE-TARGET PROPERTY READ is **REFUTED on the measured corpus**.
;;       The claim above that "at analyzer.vs:369 the argument is a FORM, which
;;       is a bare integer offset under the slab-form/ANODE posture" does NOT
;;       reproduce: the form reaching vs-loop is a JS array on every observed
;;       call, so `$.propOrGet`'s `prop in target` cannot trap. Corrected here
;;       rather than left standing.
;;   (1) LEG-LAYERED CROSS-NS ALIAS **STANDS**. This header's own bar is "an
;;       execution proof that the other leg is dead", and the census does NOT
;;       clear it: BOTH `vs.ir/__vs-loopBudget` and `vs.analyzer/__vs-loopBudget`
;;       are present in the FRESH 382-ref manifest's `calleeNames`, so the
;;       committed artifact carries both call sites. The ir half is UNEXERCISED
;;       by this corpus, which is not the same as dead — the collation-65
;;       `splice-marker?` lesson (never-fetched-by-this-fleet ≠ dead) applies
;;       directly. Porting the analyzer half alone would still re-layer a
;;       live multi-leg last-wins surface.
;; To clear (1) a future session needs a workload that REACHES ir.vs:468 (the
;; node consumer, guarded by `node` on the emit path) and shows the two shapes
;; are separable — or a ruling that the ir half may be re-layered.

;; ── ctor class name (analyzer_host.js:1209) ──
;;   const nm = symNs(head) ? `${symNs(head)}/${symName(head)}` : symName(head);
;;   if (!nm.endsWith('.')) return null;
;;   let className = nm.slice(0, -1);
;;   if (!className.includes('/') && className !== 'js' && nsCtx.defsHas(className))
;;     className = `${nsCtx.name}/${className}`;
;;   return className;
;; The nsCtx.defsHas + `${nsCtx.name}/…` qualification pair is the SAME shape
;; already compiled in-cluster at analyzer.vs:512 and :1093, so no new lowering
;; is needed. String ops ride method interop (.endsWith/.slice/.includes)
;; rather than new `__vs-str*` refs, keeping the ref universe flat.
(defn __vs-ctorClassName [head nsCtx]
  (let [sNs (__vs-symNs head)
        nm  (if (nil? sNs)
              (__vs-symName head)
              (str sNs "/" (__vs-symName head)))]
    (if (not (.endsWith nm "."))
      nil
      (let [className (.slice nm 0 -1)]
        (if (and (not (.includes className "/"))
                 (not (= className "js"))
                 (vs.analyzer-scope/nsc-defs-has? nsCtx className))
          (str (vs.analyzer-scope/nsc-name nsCtx) "/" className)
          className)))))

;; ══ Z2 — fetched-209 leaf ports, batch E ═════════════════════════════════
;; Same recipe and same ADDITIVE posture as batch A above.

;; ── scope bind family (analyzer_host.js:837, 882, 883, 989) ──
;;   scopeBind      (s, name, type) => s.bind(name, { type }).slot
;;   scopeBindParam (scope, name)   => scope.bind(name, { type: 'param' }).slot
;;   scopeBindRest  (scope, name)   => scope.bind(name, { type: 'param', rest: true }).slot
;;   scopeBindCatch (sc, name)      => sc.bind(name, { type: 'catch' }).slot
;; `js-obj` builds the same verbatim-key object literal (core_host.js:4058) and
;; is already compiled in-cluster (core.vs:1074/2326). `.bind` resolves to the
;; Scope instance's OWN method, not Function.prototype.bind, because the
;; receiver is a Scope. `.-slot` reads off the returned binding ENTRY — an
;; object — so there is no primitive-target hazard on the property read.
(defn scope-bind [s name type]
  (vs.analyzer-scope/sc-bind! s name type false))
(defn scope-bind-param [scope name]
  (vs.analyzer-scope/sc-bind! scope name "param" false))
(defn scope-bind-rest [scope name]
  (vs.analyzer-scope/sc-bind! scope name "param" true))
(defn scope-bind-catch [sc name]
  (vs.analyzer-scope/sc-bind! sc name "catch" false))

;; ── isNullForm (jit_host.js:2623, the grounded-intrinsic body) ──
;; `(f) => f === null || f === undefined` — precisely what `nil?` decides, and
;; it reads NO property off `f`, so it is safe on the bare-integer form offsets
;; the slab-form/ANODE posture produces. The five sibling isXForm predicates are
;; NOT ported with it: isStringForm/isBooleanForm/isSymForm need a raw `typeof`
;; (no in-cluster spelling), isRegExpForm needs `instanceof`, and
;; isKeywordForm/isRegExpForm additionally read `f._type` off an UNGUARDED
;; argument — the `.-p` spelling can lower to $.propOrGet, whose
;; `prop in target` THROWS on the bare-integer form offset that a type TEST is
;; by definition unguarded against. isNumberForm is separately pinned host-side
;; by jit.vs:1258-1262 (a slab form is a bare integer, so a guard-less
;; typeof===number would misclassify every form).
;; → THE FIVE SIBLINGS ARE RESOLVED BY ARM (Z2 UNIT-1): the typeof/instanceof
;; family arm in jit_wasm.vs (w5-emit-jstype-pred + the isSymForm alias on the
;; isSym arm) lowers isStringForm/isBooleanForm/isKeywordForm/isRegExpForm/
;; isSymForm natively at every uni-frame call site, TOTAL-or-host-leg. The
;; NATIVE test is a slab type-key read — it reads NO JS property, so the
;; $.propOrGet in-trap never exists on that path; the host leg (handles,
;; ropes for isStringForm) resolves via the jit_host.js grounded intrinsics
;; (:2624-2628), which STAY (no leaf defns, no mirror deletion at regen —
;; the eqStrict terminal state). isNumberForm is NOT in the family: its live
;; body carries the !isSlabForm(f) state-guard (form_runtime.js:250), whose
;; offset-collision behavior a pure type-key arm cannot reproduce — HELD,
;; reason unchanged.
(defn null-form? [f] (nil? f))

;; ── defMeta (analyzer_host.js:905) ──
;;   let meta = symMetaObj || null;
;;   if (docstring != null) {
;;     if (meta) { if (meta.doc == null) meta = { ...meta, doc: docstring }; }
;;     else      { meta = { doc: docstring }; }
;;   }
;;   return meta;
;; symMetaObj is a meta OBJECT or null/undefined, so `|| null` is a nil
;; normalization and `if (meta)` is a nil test; `meta.doc == null` is the loose
;; test `nil?` decides. `.-doc` is read only on the non-nil object branch. The
;; spread reproduces through Object.assign, which keeps both the collision
;; winner and the key order (meta's keys first, then doc).
(defn __vs-defMeta [symMetaObj docstring]
  (let [meta symMetaObj]
    (if (nil? docstring)
      (if (nil? meta) nil meta)
      (if (nil? meta)
        (js-obj "doc" docstring)
        (if (nil? (.-doc meta))
          ;; Act 1 closing batch (2026-09-12): Object.assign({}, meta, {doc}) IS
          ;; __vs-objAssign meta "doc" docstring — analyzer_host.vs:890 copies o then
          ;; sets the one key; same collision winner, same key order. js/Object.assign
          ;; rode a u.f3 host leg on the pair (the census's one analyzer.vs site).
          (__vs-objAssign meta "doc" docstring)
          meta)))))

;; ── macroHeadName (analyzer_host.js:943) ──
;;   const h = f[0];
;;   return (isSym(h) && !symNs(h)) ? symName(h) : null;
;; The index is RAW `f[0]`, not a form accessor — `aget` lowers to exactly that
;; (jit.vs's argc-2 arm) and `aget` is already a live callee in the fetched set.
;; The rawness is the point: on a bare-integer form offset JS `f[0]` yields
;; undefined and isSym(undefined) is false, and the ported body reproduces that
;; same undefined rather than "fixing" it. `symNs` returns null or a non-empty
;; string, so `!symNs(h)` is exactly a nil test.
(defn macro-head-name [f]
  (let [h (aget f 0)]
    (if (and (__vs-isSym h) (nil? (__vs-symNs h)))
      (__vs-symName h)
      nil)))

;; ══ Z2 — fetched-209 leaf ports, step-6 tranche (2026-07-27) ══════════════
;; Dispatch: docs/vs-in-vs/closing-briefs/step-6-route-or-throw.md, PORT half.
;; Same ADDITIVE recipe and posture as batches A/E above: the kebab name stays,
;; the analyzer_host.js mirror is UNTOUCHED, the committed vs1 artifact still
;; host-calls the name, staleness stays 382/0, and the mirror dies on regen day.
;;
;; The whole fetched-209 port surface was audited to close in this tranche —
;; 152 name-shaped rows, 31 already defn-ported, 121 not, and of those 121
;; exactly ONE is reachable by a leaf port. The per-name mechanism for the
;; other 120 is in the P24-26 ledger entry of this date; do not re-derive it.

;; ── arrNew (analyzer_host.js:988) — RETIRED, the js/Array leaves the analyzer ──
;; `__vs-arrNew` was `(js/Array.of)`: a real JS array, minted into the
;; analyzer's live path and mutated through the host `__vs-arrPush`. Wave-9
;; lane A9 removed it. Its three call sites (vs-try `body`, vs-case `clauses`,
;; and this defn) are gone; `body` and `clauses` are `reader-accum-new` /
;; `reader-accum-push` like every sibling children-producer, so the analyzer no
;; longer mints a host array anywhere.
;;
;; The earlier disposition kept here claimed `body` and `clauses` COULD NOT
;; move, because their consumers read a real JS array. That was a description
;; of the consumers, not a property of the producers, and it is what the port
;; had to fix rather than record:
;;   · `vs--do-wrap` (:4901) needed NO port. Its `__vs-isNumber` discriminant
;;     already carries a NEGATIVE-handle arm, and `vs--analyze-tail` (:4880)
;;     already returns a `reader-accum-new` — so every `finally` leg and every
;;     catch body has been driving the accumulator arm all along. `body` now
;;     joins the path its siblings already ran.
;;   · `case-build` (:1438) WAS the unported consumer, and is the one thing
;;     this lane had to change: it read the outer `clauses` with core
;;     `__vs-len` / `__vs-nth`, which do not resolve an accumulator handle,
;;     while reading each inner `clause` with the rep-aware `__vs-formNth` —
;;     two representations in one function. It now reads both with
;;     `vs--acc-count` / `__vs-formNth`. That is strictly widening: those twins
;;     already served JS arrays (that is what do-wrap's array arm calls), so
;;     the pre-existing rep still reads correctly and the handle rep now does
;;     too, under either state of `vecAccumProducerActive`.
;;
;; `accumPush` returns `acc` and the handle is stable across in-place spill,
;; fall-over and demote (kernel_collections.vs:3977), so the statement-position pushes in
;; vs-try / vs-case re-read correctly at the end of the loop — the same
;; contract `catches` has ridden since the #30 B6 catch-wall fix.

;; ── __vs-jsConcat (analyzer_host.js:1204) — REFUTED BY EXECUTION, NOT PORTED ──
;; CLOSING §3 step 4(a)'s NO-DEFERMENTS PIN names this among the map-result
;; consumers whose grounding releases the built-and-fenced u.m1/mc/mn arms, and
;; it is the ONLY one of the bake's six refusal rows outside frozen `ir.vs`
;; (`p23-bake-boot.mjs:474-475` — the array is SIX names; the `.join` in the
;; :406-407 prose is not a row). So it is the whole reachable surface of that
;; pin, and it does not ground. Recorded here so the next session does not
;; re-derive it — the derivation is cheap to reach and wrong to trust.
;;
;; THE PORT THAT LOOKS RIGHT. Host body is
;; `(a, b) => [..._resolveAccum(a), ..._resolveAccum(b)]`, sole registration
;; (jsConcat is NOT in `installFormBridges`' last-wins list, form_runtime.js
;; :275-290 — jsNth/jsLen/agetSlab/arrSome/arrEvery/arrFind/arrMap are, this is
;; not), so no last-wins hazard. `(.concat a b)` is a SHIPPED in-module idiom in
;; a framed member body — core.vs:494 and :3497, the latter documented at :3486
;; — i.e. the same class of precedent that licensed `__vs-arrNew` above. It
;; returns a fresh array, like the spread. Every box on the arrNew checklist
;; ticks.
;;
;; WHY IT IS WRONG. `_resolveAccum` is LOAD-BEARING, not defensive. Of the 37
;; call sites, the destructure family (:1396-:1517) DID pass plain `__vs-jsArr`
;; arrays — which is all the OUTPUT header at :1370-1375 ("never the vec-accum
;; handle path") claimed, and that scope was the trap: it did not cover
;; the synth-form-builder family. There the SECOND argument is seeded by
;; `(reader-accum-new)` (wave-7 lane A unit 2 rewrote the two host spellings
;; `(__vs-newArr)` / `(__vs-newArray)` onto the core-vocab row — the SAME
;; `knc.accumNew` they always called) and filled with `__vs-push` =
;; `_accumPush` (:854/:897/:1018):
;;   · `checks`  analyzer.vs:2564 → :2573      · `params`   :1753 → :1829, :1875,
;;   · `parts`   :2600 → :2611                 ::1929, :2506
;;   · `lowered` :2025 → :2041
;; With the vec-accum producer active those are HANDLES (negative ints from
;; -0x40000000, `vec_accum_native.js` HANDLE_BASE), and the gate is DEFAULT ON
;; (`vecAccumEnabled`, :75-85 — `VS_VEC_ACCUM=0` opts out) with the kernel ctx
;; wired on the live compile path at `jit_host.js:3804` and `:6067`. (Those two
;; call sites' trailing "default OFF" comments are stale — the re-flip landed;
;; `vecAccumEnabled()` measures `true`.)
;;
;; MEASURED, not reasoned — `a.concat(handle)` appends the integer where the
;; host splices the accumulator:
;;   host  [...a, ...resolve(h)] → ["and-sym","c1","c2"]
;;   .vs   (.concat a h)         → ["and-sym",-1073741824]
;; and `[...h]` on a bare handle THROWS TypeError, which is what proves the
;; resolve is doing work rather than passing through. That is a SILENTLY WRONG
;; VALUE at analyzer.vs:2573 — exactly the failure mode `--z4-map-remove`'s own
;; refusal text names ("a silently wrong value where there is a loud wall
;; today", p23-bake-boot.mjs:479-484). Reproduce:
;;   node -e "const a=['and-sym'],h=-0x40000000; console.log(a.concat(h))"
;;
;; REJECTED ALTERNATIVES, each because it MOVES the crossing rather than
;; removing it (the defined? bar):
;;   · `__vs-pushAll` loop  → `_accumPushAll`, a host bridge.
;;   · `__vs-jsLen`/`__vs-jsNth` index loop → both host bridges, and `__vs-jsLen`
;;     is itself a measured residual at 169 crossings (u.f1(25)).
;;   · `(js/Array.from …)` → `js/Array.from` is one of the 31 `js/…` callees
;;     riding u.f0-f3 (CLOSING §5.7), and it does not resolve a handle either.
;; There is no `.vs`-visible accumulator resolver: every `_resolveAccum` caller
;; in the tree is host JS (`analyzer_host.js:1019-1021,:1204`, `form_runtime.js
;; :145-158`). Grounding this name therefore requires the accum registry itself
;; to be slab-resident — which IS "the consumers' slab-vec legs" that CLOSING
;; §3 step 3 already names as the owning regen. The bake's refusal is correct
;; and now carries a per-name mechanism.
;;
;; INERT-UNTIL-REGEN, stated so no one reads a port here as a count movement:
;; the refusal's grounding test is `vs1Export.has(nm)` (p23-bake-boot.mjs:476),
;; so even a correct defn changes nothing until a regen bakes it into vs1's
;; export table.
;;
;; ADDENDUM 2026-09-01 (the z4 map-arms consumer-grounding lane) — PORTED
;; BELOW, and the port does NOT contradict the refutation above; it routes
;; around it. What the refutation killed is the `.concat`/JS-array-arm body
;; ("an in-module `(.concat a b)` serves the JS-array arm only"), because
;; `_resolveAccum` is load-bearing on the synth-form-builder family. The
;; body below never touches `.concat` or element identity by rep: it walks
;; both inputs through `__vs-formCount`/`__vs-formNth`, and the LIVE
;; registration of those names is pCount/pNth (form_runtime.vs), whose
;; FIRST act is `__vs-frResolveAccum` — so the accum-handle family the
;; refutation measured (`checks`/`params`/`parts`/`lowered` seeded by
;; `__vs-newArr` and filled by `__vs-push`) resolves exactly as the host
;; spread's `_resolveAccum` does, and the "no `.vs`-visible accumulator
;; resolver" clause is superseded: pCount/pNth ARE that resolver, already
;; registered, already the last-wins body. On the WASM leg both names ride
;; the f1 `fc`/`fnth` arms, which accept a FORM block or a kernel T_VEC —
;; the rep the armed u.m1/mc/mn arms return (the map-result flow this
;; grounding exists for: CLOSING §3 flip map, the `u.m1 mc mn` row).
;; Result rep: the core-vocab accumulator (kernel T_VEC on the wasm leg;
;; the B2 accum registry live) — every downstream consumer of these sites
;; (`__vs-makeList`/mk-list/the p* family) resolves accumulators at its
;; boundary, which is what makes the accumulator the one rep valid on both
;; legs. Existing call sites keep routing to the host body until a regen
;; (the interception + INERT-UNTIL-REGEN notes above); this member exists
;; so `--z4-map-remove`'s `vs1Export.has` bar is met at that regen, in the
;; same landing as the arms (the P24-26 step-4a "one landing" instruction).
(defn __vs-jsConcat [a b]
  (loop [i 0 acc (reader-accum-new)]
    (if (< i (__vs-formCount a))
      (recur (+ i 1) (reader-accum-push acc (__vs-formNth a i)))
      (loop [j 0 acc2 acc]
        (if (< j (__vs-formCount b))
          (recur (+ j 1) (reader-accum-push acc2 (__vs-formNth b j)))
          acc2)))))

;; ── __vs-arrFind (u.pc's host callee) — NOT PORTED, two independent counts ──
;; Also a CLOSING §3 step 4(a) NO-DEFERMENTS PIN row. `vs.analyzer/__vs-arrFind`
;; per `vs1.manifest.json`, so analyzer.vs is the owning file and the `ir.vs`
;; freeze does not reach it. It still does not ground:
;;   (1) LAST-WINS IS THE POLYMORPHIC BODY. Two registrations —
;;       analyzer_host.js:1238 `(arr, pred) => arr.find(p) || null` and
;;       form_runtime.js:282 `(x, p) => pFind(x, p)`. `installFormBridges` is
;;       "called at the END of each layer wire (last-wins over the scattered
;;       registrations)" (form_runtime.js:~200), so :282 WINS, and `pFind`
;;       (:165-171) is neither a `.find`: it `_resolveAccum`s first, then
;;       branches on `isSlabForm` and walks `knc.formCount`/`_nthSlab`. An
;;       in-module `(.find coll pred)` serves the JS-array arm only — the same
;;       accum-handle and slab-form holes derived for `__vs-jsConcat` above.
;;       Auditing the naive :1238 body and porting THAT is the trap this note
;;       exists to stop; it is not the body that runs.
;;   (2) PORTING THE NAME CANNOT RETIRE u.pc ANYWAY. The leg carries a host
;;       callee AND a constructed fn VALUE (CLOSING §1's step-4a §1 row). The
;;       value half is the `u.W0-W3` mechanism — opaque, name→funcidx does not
;;       reach it — so u.pc needs step 3, not this name. `runtime_find` remains
;;       refuted as a twin: it is `find(coll,key)`, not `find(coll,pred)`.
;; Sole `.vs` call site is :2669, `(__vs-arrFind ifaces (fn [i] …))`.

;; ══ REGION 9 — L5-TWINS: the prelude / driver / synthesizer set ═══════
;; Twins for the seven analyzer_host.js bodies the A2-round-3 final named as
;; "structurally regen-gated (no `.vs` twin exists)" — ledger 44's owed-to-regen
;; list, ~530L:
;;
;;   _synthesizeWitBindings 120 · analyzeProgramPrelude 166 · analyzeOne 97 ·
;;   _synthesizeWasmBindings 67 · buildMacroFn 38 · buildSingleArity 37 ·
;;   analyzeNs 5
;;
;; The gate was never "unportable" — it was "no twin exists", so the regen had
;; nothing to bake. These are the twins. NOTHING IS DELETED BY THIS REGION: the
;; seven JS bodies stay load-bearing until a regen carries these members
;; in-module, exactly as ledger 44 scheduled. This region only removes the
;; STRUCTURAL half of the gate.
;;
;; CONVENTION, inherited verbatim from REGION 8's header. Each body OWNS the
;; control flow / dispatch / iteration. Everything that is genuinely a HOST
;; LEAF — a reader-form constructor, a `new`, an `instanceof`, a `typeof`, a
;; still-unported JS walker — is PASSED IN as an argument, exactly the way
;; REGION 8 already takes `mk-list` / `mk-vec` / `sym-fn`. That is what keeps
;; this region at BRIDGES 0 → 0 and adds ZERO lines to the JS ratchet surface:
;; no new `runtime.<name>` mirror is registered for any of it.
;;
;; The host bundle `h` is a plain JS object read through `.-` interop. Its
;; fields, and the JS each one is (the caller passes its own locals — the same
;; locals the JS bodies close over today):
;;
;;   toJsForm            _toJsForm                    (slab form → JS array)
;;   inferPurity         inferPurity
;;   newNsContext        (n) => n == null ? new NsContext() : new NsContext(n)
;;   isNsContext         (x) => x instanceof NsContext
;;   newScope            () => new Scope()
;;   walkForShapes       _walkForShapes
;;   synthDeftypeForms   _synthDeftypeForms
;;   autoDeftypeEnv      () => process.env.VS_AUTO_DEFTYPE === '1'
;;   autoWalkForm        autoWalkForm
;;   isString            (x) => typeof x === 'string'
;;   isFn                (x) => typeof x === 'function'
;;   classifyWitSig      _classifyWitSig             (E-1: stays JS, ledger 44)
;;   readWitFile         the try//catch-wrapped fs.readFileSync
;;
;; (synthVariantCanonFn was a 14th field until X-1 CLOSED at the 709-pair
;; swap: the variant-canon arm calls the vs-synth-variant-canon-fn SIBLING
;; directly; the hook, its seam closure, and the JS `_synthVariantCanonFn`
;; body are deleted — ledger 59.)
;;
;; WHY `readWitFile` IS A NAMED LEAF AND NOT AN OVERSIGHT. MEASURED at this
;; tip: `(try … (catch :default e …))` does not compile — `compileNamespace`
;; returns null for a namespace containing one, under BOTH `(ns vs.analyzer)`
;; and a neutral ns, while all fourteen other constructs this region needs
;; (variadic defn, closure return, variadic closure return, `.indexOf` /
;; `.slice` string interop, host-fn-out-of-a-bundle, `__vs-jsObj` carrying a
;; fn, `vec` + `__vs-jsSlice` over rest args, `count` / `nth` over rest args,
;; loop/when, a 16-arm cond, `__vs-newMap` / `__vs-mapSet`) compile AND
;; execute green. The two JS lines behind `readWitFile` are the error-wrap
;; `catch` — porting them needs the compiler fixed first, not the body
;; rewritten, so the leaf is named rather than the semantics quietly dropped.
;;
;; RULE 11: none of the seven carries call-site, module-level, or
;; closure-shared state. Every accumulator (`out`, `params`, `bindings`,
;; the three prelude caches) is created per call and either returned or
;; threaded through the returned object, so there is nothing here to make
;; slab-resident as a VS atom (the jit.vs:676-694 idiom). The two closures
;; `vs-build-single-arity` returns each own a FRESH `__vs-newMap` per
;; expansion — the JS originals do too.

;; ── analyzeNs (analyzer_host.js:1438-1442) ──────────────────────────
;; const ctx = parseNsForm(form);
;; return { op: 'ns', name: ctx.name, context: ctx };
;; `ns` is accepted and ignored, exactly as the JS does.
;;
;; WAVE 9 LANE A9 unit 1 (2026-09-10): the parse itself is native on the
;; `vs-ns` path (`vs--parse-ns-form`) — the path `_start compile` takes
;; (`vs-analyze-all` → `vs-analyze` → `vs-ns`). THIS site keeps the
;; `__vs-parseNsForm` host call on purpose: it is the Node program driver
;; (`vs-analyze-one` → here), whose consumers hold the Node-side VIEW that
;; scope_host.vs `nsctxMintFrom` mints over the NSCTX offset — `.addMacro`
;; (vs-analyze-one: the fn-valued macro table stays a JS Map on the view by
;; ruling, scope_host.vs:791-793), `analyzeProgramFinalize`'s `registerNs` /
;; `.-name` (analyzer_host.vs:1064-1067), build/graph and the loaders. A raw
;; offset here breaks every one of them on the Node leg (read, not run:
;; `.addMacro` on a number is a TypeError; `registerNs` on a number registers
;; nothing). The wasm driver never enters this path, so the site is not a
;; terminal crossing; it dies with the Node leg at the flip alongside the
;; rest of this driver's h.g/h.c reads.
(defn vs-analyze-ns [form ns]
  (let [ctx (__vs-parseNsForm form)]
    (__vs-jsObj "op" "ns" "name" (vs.analyzer-scope/nsc-name ctx) "context" ctx)))

;; ── _synthesizeWasmBindings (analyzer_host.js:1462-1526) ────────────
;; W5 — one `(defn <export> [a0 …] (wasm-call <inst> "<export>" a0 …))` per
;; `:bind` entry of every `:require-wasm` module. Iteration, the alias filter,
;; the `.`-split, arity, and the addDef side effect are all owned here;
;; `vs-bind-map-entries` / `vs-bind-sig-arity` / `vs-mem-opts-to-map` are the
;; REGION 8 leaves the JS calls at the same three points.
(defn vs-synthesize-wasm-bindings [mk-list mk-vec sym-fn ns]
  (let [out (reader-accum-new)
        mods (vs.analyzer-scope/nsc-wasm-modules ns)
        nmods (vs.analyzer-scope/nsmod-count mods)]
    (loop [mi 0]
      (if (>= mi nmods)
        out
        (let [wm (vs.analyzer-scope/nsmod-at mods mi)]
          (if (not (vs.analyzer-scope/nsmod-bind wm))
            (recur (+ mi 1))
            (let [entries (vs-bind-map-entries (vs.analyzer-scope/nsmod-bind wm))
                  nents (__vs-jsLen entries)]
              (loop [ei 0]
                (when (< ei nents)
                  (let [ent (__vs-jsNth entries ei)
                        k (vs--w7-be-key ent)
                        key-name (if (__vs-isSym k) (__vs-symName k) (__vs-jsToString k))
                        dot-idx (.indexOf key-name ".")
                        alias-part (if (< dot-idx 0) nil (.slice key-name 0 dot-idx))]
                    (when (and (>= dot-idx 0)
                               (not (and (vs.analyzer-scope/nsmod-alias wm) (not (= alias-part (vs.analyzer-scope/nsmod-alias wm))))))
                      (let [export-name (.slice key-name (+ dot-idx 1))
                            arity (vs-bind-sig-arity (vs--w7-be-sig ent))
                            params (reader-accum-new)
                            _ (loop [i 0]
                                (when (< i arity)
                                  (vs--acc-push params (sym-fn (str "a" i)))
                                  (recur (+ i 1))))
                            inst-getter
                            (if (vs.analyzer-scope/nsmod-memory wm)
                              (mk-list (vs--acc4 (sym-fn "wasm-get-instance-with-memory") (vs.analyzer-scope/nsmod-ns wm) (vs.analyzer-scope/nsmod-from wm) (vs-mem-opts-to-map mk-list mk-vec (vs.analyzer-scope/nsmod-memory wm))))
                              (mk-list (vs--acc3 (sym-fn "wasm-get-instance") (vs.analyzer-scope/nsmod-ns wm) (vs.analyzer-scope/nsmod-from wm))))
                            body (mk-list (__vs-jsConcat
                                            (vs--acc3 (sym-fn "wasm-call") inst-getter export-name)
                                            params))]
                        (vs--acc-push out (mk-list (vs--acc4 (sym-fn "defn") (sym-fn export-name) (mk-vec params) body)))
                        (__vs-nsAddDef ns export-name))))
                  (recur (+ ei 1))))
              (recur (+ mi 1)))))))))

;; ── the 16-arm family dispatch (analyzer_host.js:1624-1656) ─────────
;; The JS spells this as a `_VS_FAMILY` name table plus a `_tailOf` tail-arg
;; table and then a `_vsMemberOrThrow(name)(…)` indirect. In `.vs` the members
;; are in scope, so the dispatch IS the call — which is what makes this a port
;; and not a re-hosting. `variant-canon` is a direct sibling call since X-1
;; closed (the 9-param vs-variant-lower-chain reshaped to the mks pack, so the
;; family frames whole and left the artifact's clusterExcluded list).
(defn vs-synth-dispatch [mks h f inst-getter shape wm]
  ;; mks packs [mk-list mk-vec sym-fn]: the wuni frame admits at most 7 params
  ;; (runtime_abi.vs wuni-arity-typeidx -> -1 past typeidx 8) and this member had
  ;; 8 -- the one twin outside the frozen ABI (the drive8 gap-throw producer,
  ;; bisected + gap-traced 2026-08-04). Callee arities are untouched: direct
  ;; member calls ride the callee's own functype.
  (let [mk-list (nth mks 0)
        mk-vec  (nth mks 1)
        sym-fn  (nth mks 2)
        kind (vs--wt-kind shape)]
    (cond
      (= kind "primitive-only")    (vs-synth-primitive-fn mk-list mk-vec sym-fn f inst-getter)
      (= kind "string-to-string")  (vs-synth-string-fn mk-list mk-vec sym-fn f inst-getter wm)
      (= kind "list-to-primitive") (vs-synth-list-in-fn mk-list mk-vec sym-fn f inst-getter (vs--wt-item-type shape))
      (= kind "primitive-to-list") (vs-synth-list-out-fn mk-list mk-vec sym-fn f inst-getter (vs--wt-item-type shape))
      (= kind "option-prim")       (vs-synth-option-prim-fn mk-list mk-vec sym-fn f inst-getter shape)
      (= kind "option-string")     (vs-synth-option-string-fn mk-list mk-vec sym-fn f inst-getter)
      (= kind "option-canon")      (vs-synth-option-canon-fn mk-list mk-vec sym-fn f inst-getter shape)
      (= kind "result-prim")       (vs-synth-result-prim-fn mk-list mk-vec sym-fn f inst-getter shape)
      (= kind "result-canon")      (vs-synth-result-canon-fn mk-list mk-vec sym-fn f inst-getter shape)
      (= kind "result-string")     (vs-synth-result-string-fn mk-list mk-vec sym-fn f inst-getter wm)
      (= kind "kw-prim")           (vs-synth-kw-prim-fn mk-list mk-vec sym-fn f inst-getter shape)
      (= kind "tuple-prim")        (vs-synth-tuple-prim-fn mk-list mk-vec sym-fn f inst-getter shape)
      (= kind "tuple-canon")       (vs-synth-tuple-canon-fn mk-list mk-vec sym-fn f inst-getter shape)
      (= kind "record-prim")       (vs-synth-record-prim-fn mk-list mk-vec sym-fn f inst-getter shape)
      (= kind "variant-result")    (vs-synth-variant-result-fn mk-list mk-vec sym-fn f inst-getter shape)
      (= kind "variant-canon")     (vs-synth-variant-canon-fn mk-list mk-vec sym-fn f inst-getter shape)
      :else nil)))

;; the unsupported-shape stub (analyzer_host.js:1658-1667) — a defn whose whole
;; body is `(throw (js/Error. "<ns>/<fn>: unsupported WIT signature shape (…)"))`.
(defn vs-synth-unsupported-stub [mk-list mk-vec sym-fn f shape wm]
  (let [nparams (__vs-formCount (vs--wt-params f))
        params (reader-accum-new)
        _ (loop [i 0]
            (when (< i nparams)
              (vs--acc-push params (sym-fn (str "a" i)))
              (recur (+ i 1))))
        msg (str (vs.analyzer-scope/nsmod-ns wm) "/" (vs--wt-name f) ": unsupported WIT signature shape ("
                 (vs--wt-why shape) "). Pending W7 Canonical ABI follow-up.")]
    (mk-list (vs--acc4 (sym-fn "defn") (sym-fn (vs--wt-name f)) (mk-vec params) (mk-list (vs--acc2 (sym-fn "throw") (mk-list (vs--acc2 (sym-fn "js/Error.") msg))))))))

;; ── _synthesizeWitBindings (analyzer_host.js:1540-1670) ─────────────
;; W7 — per `:require-wit` module: read + parse the .wit, pick the interface,
;; emit the type companions, emit `ok`/`err` when any fn takes a result<*,*>,
;; then one binding defn per interface fn. The arm SELECTION stays on the JS
;; `_classifyWitSig` (E-1, ledger 44 — the baked `vs-classify-wit-sig` traps
;; on 33/33 fixtures), so it comes in through the host bundle.
(defn vs-synthesize-wit-bindings [mk-list mk-vec sym-fn h ns]
  (let [out (reader-accum-new)
        fs (vs--wt-node-fs)
        mods (vs.analyzer-scope/nsc-wit-modules ns)
        nmods (vs.analyzer-scope/nsmod-count mods)]
    (loop [mi 0]
      (if (>= mi nmods)
        out
        (let [wm (vs.analyzer-scope/nsmod-at mods mi)]
          (when (nil? fs)
            (__vs-throwErr (str ":require-wit " (vs.analyzer-scope/nsmod-ns wm)
                                " — node:fs not available in this runtime; "
                                ".wit files can currently only be loaded on Node.")))
          (let [wit-src (vs-wit-read-file (vs.analyzer-scope/nsmod-wit wm) (vs.analyzer-scope/nsmod-ns wm))
                ast (vs-wit-parse wit-src (vs.analyzer-scope/nsmod-wit wm))
                iface (vs-pick-interface ast wm)]
            (when (nil? iface)
              (__vs-throwErr (str ":require-wit " (vs.analyzer-scope/nsmod-ns wm) " — no interface found in " (vs.analyzer-scope/nsmod-wit wm)
                                  (if (vs.analyzer-scope/nsmod-interface wm) (str " (looking for \"" (vs.analyzer-scope/nsmod-interface wm) "\")") ""))))
            ;; companion fns for every user-defined type in the interface
            (let [types (vs--wt-types iface)
                  ntypes (if (nil? types) 0 (__vs-jsLen types))]
              (loop [ti 0]
                (when (< ti ntypes)
                  (let [companions (vs-synth-type-companions mk-list mk-vec sym-fn (__vs-jsNth types ti))
                        ncomp (__vs-jsLen companions)]
                    (loop [ci 0]
                      (when (< ci ncomp)
                        (let [c (__vs-jsNth companions ci)]
                          (vs--acc-push out (vs--wt-form c))
                          (__vs-nsAddDef ns (vs--wt-name c)))
                        (recur (+ ci 1)))))
                  (recur (+ ti 1)))))
            ;; result<T,E> input constructors — emitted once per interface that
            ;; has any result-typed PARAM.
            (let [fns (vs--wt-functions iface)
                  nfns (__vs-jsLen fns)
                  has-result-param
                  (vs--acc-some? fns (fn [f]
                                      (vs--acc-some? (vs--wt-params f)
                                                    (fn [p] (let [t (vs--wt-type p)]
                                                              (and t (= (vs--wt-kind t) "result")))))))]
              (when has-result-param
                (let [x-sym (sym-fn "x")]
                  (vs--acc-push out (mk-list (vs--acc4 (sym-fn "defn") (sym-fn "ok") (mk-vec (vs--acc1 x-sym)) (mk-vec (vs--acc2 (vs-kw ":ok") x-sym)))))
                  (__vs-nsAddDef ns "ok"))
                (let [e-sym (sym-fn "e")]
                  (vs--acc-push out (mk-list (vs--acc4 (sym-fn "defn") (sym-fn "err") (mk-vec (vs--acc1 e-sym)) (mk-vec (vs--acc2 (vs-kw ":err") e-sym)))))
                  (__vs-nsAddDef ns "err")))
              ;; one binding defn per interface fn
              (loop [fi 0]
                (when (< fi nfns)
                  (let [f (__vs-jsNth fns fi)
                        shape (vs-classify-wit-sig f iface)
                        inst-getter (if (vs.analyzer-scope/nsmod-memory wm)
                                      (mk-list (vs--acc4 (sym-fn "wasm-get-instance-with-memory") (vs.analyzer-scope/nsmod-ns wm) (vs.analyzer-scope/nsmod-from wm) (vs.analyzer-scope/nsmod-memory wm)))
                                      (mk-list (vs--acc3 (sym-fn "wasm-get-instance") (vs.analyzer-scope/nsmod-ns wm) (vs.analyzer-scope/nsmod-from wm))))
                        syn (vs-synth-dispatch [mk-list mk-vec sym-fn] h f inst-getter shape wm)]
                    (vs--acc-push out (if (nil? syn)
                                     (vs-synth-unsupported-stub mk-list mk-vec sym-fn f shape wm)
                                     syn))
                    (__vs-nsAddDef ns (vs--wt-name f)))
                  (recur (+ fi 1)))))
            (recur (+ mi 1))))))))

;; ── buildSingleArity (analyzer_host.js:2959-2999) ───────────────────
;; Returns `{ fixed, hasRest, expander }` or nil. The expander is a variadic
;; closure that binds params by position into a FRESH map per expansion (no
;; shared accumulator — rule 11) and hands the template to the already-ported
;; `vs-expand-template` (analyzer.vs:3053).
;; the arity SHAPE — params → {pn, nfixed, restParam, body} or nil. Split out of
;; the expander so `vs-build-macro-fn`'s multi-arity dispatcher can reach the
;; expansion core WITHOUT `(apply ex args)`: MEASURED, applying a `_wrapFn`-wrapped
;; variadic `.vs` closure trips its declared-arity check ("Wrong arity: 1"). The
;; JS spells the forward as `expander(...args)`; this keeps the SAME single code
;; path for both callers instead, so the two legs cannot drift.
(defn vs--single-arity-shape [params body-forms]
  (if (or (not (__vs-isVector params)) (= (__vs-jsLen body-forms) 0))
    nil
    (let [np (__vs-formCount params)
          param-names (reader-accum-new)
          rest-param (loop [i 0]
                       (if (>= i np)
                         nil
                         (let [p (__vs-formNth params i)]
                           (if (and (__vs-isSym p) (= (__vs-symName p) "&"))
                             (let [nxt (if (< (+ i 1) np) (__vs-formNth params (+ i 1)) nil)]
                               (if (and nxt (__vs-isSym nxt)) (__vs-symName nxt) nil))
                             (do (when (__vs-isSym p) (vs--acc-push param-names (__vs-symName p)))
                                 (recur (+ i 1)))))))
          body (if (= (__vs-jsLen body-forms) 1) (__vs-jsNth body-forms 0) nil)]
      (if (nil? body)
        nil
        (vs--acc5 "macro-shape" param-names (__vs-jsLen param-names) rest-param body)))))

;; the expansion core (analyzer_host.js:2977-2996's `macroExpander` body), taking
;; the args as a JS array rather than as a rest list.
;; wave-7 lane A unit 5: `bindings` is the positional assoc (alternating k/v)
;; instead of the string-keyed JS dict, so it THREADS through the fold rather
;; than being mutated in place the way `__vs-mapSet` allowed — the same shape
;; `reader.vs`'s own accumulator folds use ("push RETURNS the accumulator", the
;; wave-6 vocabulary note). Every binding key here is distinct (one per fixed
;; param name, plus the rest-param), which is the invariant that lets a
;; first-match scan stand in for a dict's last-write-wins.
(defn vs--expand-with-shape [shape argv]
  (let [pn (vs--w7-ms-pn shape)
        nfixed (vs--w7-ms-nfixed shape)
        rest-param (vs--w7-ms-rest-param shape)
        nargs (__vs-jsLen argv)
        fixed-bound (loop [i 0 b (vs--w7-b-new)]
                      (if (< i nfixed)
                        (recur (+ i 1)
                               (vs--w7-b-put b (__vs-jsNth pn i)
                                             (if (< i nargs) (__vs-jsNth argv i) nil)))
                        b))
        ;; JS: `const restList = [...args.slice(fixed)]; restList._type='list'`
        ;; — `__vs-jsSlice … 0` resolves the accumulator handle to a plain array
        ;; first, which is what `__vs-makeList` (reader_host makeList,
        ;; `_type='list'`) consumes.
        bindings (if (nil? rest-param)
                   fixed-bound
                   (let [rest-arr (loop [i nfixed acc (reader-accum-new)]
                                    (if (< i nargs)
                                      (recur (+ i 1) (vs--acc-push acc (__vs-jsNth argv i)))
                                      acc))]
                     (vs--w7-b-put fixed-bound rest-param
                                   (__vs-makeList (vs--form-slice rest-arr 0)))))]
    (vs-expand-template (vs--w7-ms-body shape) bindings)))

;; rest-seq → JS array. `(vec args)` is NOT a JS array, and `__vs-jsSlice` needs
;; one; `count`/`nth` over the rest seq is the shape both probes measured green.
(defn vs--args-array [args]
  (let [n (count args)
        a (reader-accum-new)]
    (loop [i 0]
      (when (< i n)
        (vs--acc-push a (nth args i))
        (recur (+ i 1))))
    (vs--form-slice a 0)))

(defn vs-build-single-arity [params body-forms]
  (let [shape (vs--single-arity-shape params body-forms)]
    (if (nil? shape)
      nil
      (__vs-jsObj "fixed" (vs--w7-ms-nfixed shape)
                  "hasRest" (if (vs--w7-ms-rest-param shape) true false)
                  "expander" (fn [& args] (vs--expand-with-shape shape (vs--args-array args)))))))

;; ── buildMacroFn (analyzer_host.js:2920-2957) ───────────────────────
;; (defmacro name [params] body) — single arity; or
;; (defmacro name ([p1] b1) ([p1 p2] b2)) — multi arity, first-match dispatch
;; with a last-arity fallback, exactly as the JS `multiArityMacro` does.
(defn vs-build-macro-fn [form]
  (let [n (__vs-jsLen form)
        i1 (if (__vs-isString (__vs-jsNth form 2)) 3 2)
        idx (if (__vs-isMap (__vs-jsNth form i1)) (+ i1 1) i1)
        first-f (__vs-jsNth form idx)]
    (if (and (__vs-isList first-f) (> (__vs-formCount first-f) 0)
             (__vs-isVector (__vs-formNth first-f 0)))
      (let [arities (reader-accum-new)]
        (loop [a idx]
          (when (< a n)
            (let [ar (__vs-jsNth form a)]
              (when (and (__vs-isList ar) (__vs-isVector (__vs-formNth ar 0)))
                (let [built (vs--single-arity-shape (__vs-formNth ar 0) (vs--form-slice ar 1))]
                  (when built (vs--acc-push arities built)))))
            (recur (+ a 1))))
        ;; first arity whose fixed count matches (or whose &-rest covers it);
        ;; else the LAST arity — the JS `multiArityMacro` fallback, verbatim.
        ;;
        ;; The closure is LET-BOUND rather than returned straight out of the
        ;; `if` branch, and that is load-bearing, not style. MEASURED: a variadic
        ;; `(fn [& args] …)` emitted directly AS an `if`-branch value loses its
        ;; whole body — the emitter writes
        ;;   (function(...args) { switch(args.length) {
        ;;      default: throw new Error("Wrong arity: " + args.length); } })
        ;; i.e. a multi-arity dispatch switch with NO arity case, so every call
        ;; throws `Wrong arity: N`. The identical closure let-bound (as in
        ;; `vs-build-single-arity` above) emits and runs correctly. Reported, not
        ;; fixed here — it is the emitter's, and a fix adds JS lines to a ratchet
        ;; this lane must not raise.
        (let [multi
              (fn [& args]
                (let [argv (vs--args-array args)
                      nargs (__vs-jsLen argv)
                      na (__vs-jsLen arities)
                      hit (loop [k 0]
                            (if (>= k na)
                              nil
                              (let [ar (__vs-jsNth arities k)]
                                (if (or (and (vs--w7-ms-rest-param ar) (>= nargs (vs--w7-ms-nfixed ar)))
                                        (and (not (vs--w7-ms-rest-param ar)) (= nargs (vs--w7-ms-nfixed ar))))
                                  ar
                                  (recur (+ k 1))))))
                      chosen (if (nil? hit) (__vs-jsNth arities (- na 1)) hit)]
                  (vs--expand-with-shape chosen argv)))]
          (if (= (__vs-jsLen arities) 0) nil multi)))
      (if (not (__vs-isVector first-f))
        nil
        (let [built (vs-build-single-arity first-f (vs--form-slice form (+ idx 1)))]
          (if (nil? built) nil (.-expander built)))))))

;; ── analyzeProgramPrelude (analyzer_host.js:2617-2782) ──────────────
;; The once-per-program half of the #30 streaming split: seed the ns, mint the
;; scope + resolveOpts, run the optional auto-deftype pre-pass, then the W6
;; two-pass purity harvest over every top-level form. Returns the `threaded`
;; object `vs-analyze-one` consumes.

;; W6 pass 1 (analyzer_host.js:2634-2661) — provisionally cache 'pure' for
;; every (defn …) / (def name (fn …)); an explicit ^:impure always wins.
(defn vs--w6-cache-name [cache name-sym]
  (let [meta (__vs-symMeta name-sym)
        nm (__vs-symName name-sym)]
    (if (and meta (.-impure meta))
      (__vs-mapSet cache nm "impure")
      (when (not (__vs-mapHas cache nm)) (__vs-mapSet cache nm "pure")))
    nil))

(defn vs--w6-is-fn-form [val-form]
  (and (__vs-isList val-form) (>= (__vs-jsLen val-form) 2)
       (__vs-isSym (__vs-jsNth val-form 0))
       (let [h (__vs-symName (__vs-jsNth val-form 0))]
         (or (= h "fn") (= h "fn*")))))

(defn vs-w6-collect-defn-names [form cache]
  (when (and (__vs-isList form) (>= (__vs-jsLen form) 3))
    (let [head (__vs-jsNth form 0)]
      (when (__vs-isSym head)
        (let [head-name (__vs-symName head)
              name-sym (__vs-jsNth form 1)]
          (cond
            (or (= head-name "defn") (= head-name "defn-"))
              (when (__vs-isSym name-sym) (vs--w6-cache-name cache name-sym))
            (and (= head-name "def") (= (__vs-jsLen form) 3))
              (when (and (__vs-isSym name-sym) (vs--w6-is-fn-form (__vs-jsNth form 2)))
                (vs--w6-cache-name cache name-sym))
            :else nil)))))
  nil)

;; W6 pass 2 (analyzer_host.js:2663-2721) — run inferPurity per defn body with
;; the provisional cache visible; ^:pure / ^:impure short-circuit it.
(defn vs--w6-meta-verdict [cache name-sym]
  (let [meta (__vs-symMeta name-sym)]
    (cond
      (and meta (.-pure meta))   (do (__vs-mapSet cache (__vs-symName name-sym) "pure") true)
      (and meta (.-impure meta)) (do (__vs-mapSet cache (__vs-symName name-sym) "impure") true)
      :else false)))

(defn vs-w6-infer-defn-purity [mk-list sym-fn h form cache]
  (let [infer-purity (.-inferPurity h)]
    (when (and (__vs-isList form) (>= (__vs-jsLen form) 3))
      (let [head (__vs-jsNth form 0)]
        (when (__vs-isSym head)
          (let [head-name (__vs-symName head)
                name-sym (__vs-jsNth form 1)
                n (__vs-jsLen form)]
            (cond
              (or (= head-name "defn") (= head-name "defn-"))
                (let [i (loop [k 2]
                          (if (>= k n)
                            k
                            (let [fk (__vs-jsNth form k)]
                              (if (or (__vs-isVector fk)
                                      (and (__vs-isList fk) (> (__vs-formCount fk) 0)
                                           (__vs-isVector (__vs-formNth fk 0))))
                                k
                                (recur (+ k 1))))))]
                  (when (< i n)
                    (let [args-form (__vs-jsNth form i)
                          body-start (+ i 1)]
                      (when (and (__vs-isSym name-sym) (>= body-start 0))
                        (when (not (vs--w6-meta-verdict cache name-sym))
                          (let [fn-form (mk-list (__vs-jsConcat
                                                   (vs--acc2 (sym-fn "fn") args-form)
                                                   (vs--form-slice form body-start)))
                                verdict (infer-purity fn-form (__vs-jsObj "cache" cache))]
                            (__vs-mapSet cache (__vs-symName name-sym) verdict)))))))
              (and (= head-name "def") (= n 3))
                (let [val-form (__vs-jsNth form 2)]
                  (when (vs--w6-is-fn-form val-form)
                    (let [vn (__vs-jsLen val-form)
                          i (if (and (< 1 vn) (__vs-isSym (__vs-jsNth val-form 1))) 2 1)]
                      (when (< i vn)
                        (when (not (vs--w6-meta-verdict cache name-sym))
                          (let [verdict (infer-purity val-form (__vs-jsObj "cache" cache))]
                            (__vs-mapSet cache (__vs-symName name-sym) verdict)))))))
              :else nil))))))
  nil)

(defn vs-analyze-program-prelude [mk-list sym-fn h forms opts]
  (let [new-ns-context (.-newNsContext h)
        is-ns-context (.-isNsContext h)
        new-scope (.-newScope h)
        to-js-form (.-toJsForm h)
        walk-for-shapes (.-walkForShapes h)
        synth-deftype-forms (.-synthDeftypeForms h)
        auto-deftype-env (.-autoDeftypeEnv h)
        initial-ns (if (nil? opts) nil (.-initialNs opts))
        ns (cond
             (and opts (is-ns-context initial-ns))    initial-ns
             (and opts (__vs-isString initial-ns))    (new-ns-context initial-ns)
             :else                                    (new-ns-context nil))
        scope (new-scope)
        resolve-opts (__vs-objAssign opts "allowUnresolved" true)
        user-auto-walk (let [u (if (nil? opts) nil (.-autoWalk opts))]
                         (if (nil? u) (__vs-jsObj) u))
        shared-pipeline-cache (let [c (.-pipelineCache user-auto-walk)]
                                (if (nil? c) (__vs-newMap) c))
        shared-shape-cache (let [c (.-shapeCache user-auto-walk)]
                             (if (nil? c) (__vs-newMap) c))
        auto-deftype (or (= (.-autoDeftype user-auto-walk) true) (auto-deftype-env))
        forms2 (if auto-deftype
                 (let [nf (__vs-jsLen forms)]
                   (loop [i 0]
                     (when (< i nf)
                       (walk-for-shapes (__vs-jsNth forms i) shared-shape-cache)
                       (recur (+ i 1))))
                   (let [min-occ (let [m (.-autoDeftypeMinOccurrences user-auto-walk)]
                                   (if (nil? m) 2 m))
                         synth-forms (synth-deftype-forms shared-shape-cache
                                                          (__vs-jsObj "minOccurrences" min-occ))]
                     (__vs-jsConcat synth-forms forms)))
                 forms)
        shared-purity-cache (let [c (.-purityCache user-auto-walk)]
                              (if (nil? c) (__vs-newMap) c))
        nf2 (__vs-jsLen forms2)
        _ (loop [i 0]
            (when (< i nf2)
              (vs-w6-collect-defn-names (to-js-form (__vs-jsNth forms2 i)) shared-purity-cache)
              (recur (+ i 1))))
        _ (loop [i 0]
            (when (< i nf2)
              (vs-w6-infer-defn-purity mk-list sym-fn h
                                       (to-js-form (__vs-jsNth forms2 i)) shared-purity-cache)
              (recur (+ i 1))))]
    ;; U45′ companion (2026-09-21): three pairs in the ctor, the other six added one at a time with __vs-objAssign
    ;; (Object.assign into a fresh object + the key; hostless $objasg) — no frame lowers an 18-arg named call.
    (__vs-objAssign
      (__vs-objAssign
        (__vs-objAssign
          (__vs-objAssign
            (__vs-objAssign
              (__vs-objAssign
                (__vs-jsObj "ns" ns "scope" scope "resolveOpts" resolve-opts)
                "userAutoWalk" user-auto-walk)
              "sharedPipelineCache" shared-pipeline-cache)
            "sharedShapeCache" shared-shape-cache)
          "sharedPurityCache" shared-purity-cache)
        "autoDeftype" auto-deftype)
      "forms" forms2)))

;; ── analyzeOne (analyzer_host.js:2788-2884) ─────────────────────────
;; The per-form half of the #30 streaming split. Three arms: an `(ns …)` head
;; (re-thread `threaded.ns`, then the W5/W7 synthesis), a `(defmacro …)` head
;; (register the expander, emit the properly-TAGGED def form — WALL-4), and
;; everything else (auto-walk, carry `_meta` over, analyze).
;; The head CLASSIFICATION is poly-read straight off the (possibly slab) form,
;; as the JS does; only the raw rebuilders get a decoded JS array.
;; WAVE 8 LANE A2 unit 2 — the guard shape U3 step-3-FINAL preserved, natively.
;; The JS was `(typeof ns.wasmModulesAll === 'function' ? ns.wasmModulesAll() :
;; ns.wasmModules || []).length`: BOTH arms read the same NSCTX slot (the view's
;; method and its getter are `nsctxWasmModules ctx off` / `_readModList` over
;; slot 7), so ONE native count over `nsc-wasm-modules` is both arms and the
;; `typeof` fork has nothing left to choose between. `ns` here is an NsContext by
;; construction — `vs-analyze-program-prelude` threads `initial-ns` only when
;; `is-ns-context` accepted it and otherwise a fresh `nsc-new` — and a
;; non-NsContext now walls loudly in `-nx` instead of counting 0 (vs/CLAUDE.md
;; §THE TRAP pile B: loud wall over silent guess). The `h` param goes with the
;; `.-isFn` read it existed to carry.
(defn vs--wasm-mod-count [ns]
  (vs.analyzer-scope/nsmod-count (vs.analyzer-scope/nsc-wasm-modules ns)))

(defn vs--wit-mod-count [ns]
  (vs.analyzer-scope/nsmod-count (vs.analyzer-scope/nsc-wit-modules ns)))

(defn vs-analyze-one [mk-list mk-vec sym-fn h form threaded]
  (let [to-js-form (.-toJsForm h)
        auto-walk-form (.-autoWalkForm h)
        infer-purity (.-inferPurity h)
        scope (.-scope threaded)
        resolve-opts (.-resolveOpts threaded)
        user-auto-walk (.-userAutoWalk threaded)
        shared-pipeline-cache (.-sharedPipelineCache threaded)
        shared-shape-cache (.-sharedShapeCache threaded)
        shared-purity-cache (.-sharedPurityCache threaded)
        auto-deftype (.-autoDeftype threaded)
        analyzed (reader-accum-new)
        head-name (if (and (__vs-isList form) (> (__vs-formCount form) 0)
                           (__vs-isSym (__vs-formNth form 0)))
                    (__vs-symName (__vs-formNth form 0))
                    nil)]
    (cond
      (= head-name "ns")
        (let [ns-node (vs-analyze-ns (to-js-form form) (.-ns threaded))
              ns (.-context ns-node)]
          (__vs-setProp threaded "ns" ns)
          (vs--acc-push analyzed ns-node)
          (when (> (vs--wasm-mod-count ns) 0)
            (let [syns (vs-synthesize-wasm-bindings mk-list mk-vec sym-fn ns)
                  n (__vs-jsLen syns)]
              (loop [i 0]
                (when (< i n)
                  (vs--acc-push analyzed (vs-analyze (__vs-jsNth syns i) scope ns resolve-opts))
                  (recur (+ i 1))))))
          (when (> (vs--wit-mod-count ns) 0)
            (let [syns (vs-synthesize-wit-bindings mk-list mk-vec sym-fn h ns)
                  n (__vs-jsLen syns)]
              (loop [i 0]
                (when (< i n)
                  (vs--acc-push analyzed (vs-analyze (__vs-jsNth syns i) scope ns resolve-opts))
                  (recur (+ i 1))))))
          analyzed)

      (and (= head-name "defmacro") (> (__vs-formCount form) 2))
        ;; 2026-09-26 (wave-9-tail FRESH): the `(.addMacro ns name fn)` registration is gone. Its table was the
        ;; fn-valued JS Map on the Node program driver's ns VIEW (scope_host.vs, deleted with that driver); the ns
        ;; context on the wasm leg (analyzer_scope.vs `nsc-new`) has no macro slot, so there is nothing to register
        ;; into. The interop method call it compiled to (h.c2) kept this member on the template's body under THE
        ;; LINK's DROP_HC rule, so the shipped artifact never carried this source.
        (let [ns (.-ns threaded)
              jform (to-js-form form)]
          ;; WALL-4: a properly-TAGGED reader list, not a bare slice.
          (vs--acc-push analyzed
                     (vs-analyze (mk-list (__vs-jsConcat (vs--acc1 (sym-fn "def"))
                                                           (vs--form-slice jform 1)))
                                   scope ns resolve-opts))
          analyzed)

      :else
        (let [ns (.-ns threaded)
              purity-fn (let [p (.-purityFn user-auto-walk)]
                          (if (nil? p) (fn [f] (infer-purity f (__vs-jsObj "cache" shared-purity-cache))) p))
              ;; `{ ...userAutoWalk, purityFn, pipelineCache, purityCache,
              ;;    shapeCache, autoDeftype }` — spelled as nested
              ;; `__vs-objAssign` (`{...o, [k]: v}`) rather than `(-> …)`:
              ;; MEASURED, `(-> …)` cannot be auto-walked at this tip.
              ;; `macros.js:2267` `auto_thread_first` calls `_pathFirst`, which
              ;; the L6 macros flip (`f2126a8a`, family F5) DELETED — it is in
              ;; `.vs-retired-surfaces:2057` — so every non-xf thread-first step
              ;; throws `ReferenceError: _pathFirst is not defined`. A survivor
              ;; reference to a retired surface; reported, not fixed here (it is
              ;; L6's family, and a fix adds JS lines to a ratchet this lane must
              ;; not raise).
              auto-walk-opts (__vs-objAssign
                               (__vs-objAssign
                                 (__vs-objAssign
                                   (__vs-objAssign
                                     (__vs-objAssign user-auto-walk "purityFn" purity-fn)
                                     "pipelineCache" shared-pipeline-cache)
                                   "purityCache" shared-purity-cache)
                                 "shapeCache" shared-shape-cache)
                               "autoDeftype" auto-deftype)
              jform (to-js-form form)
              walked (auto-walk-form jform auto-walk-opts)]
          ;; IDENTITY compare, not (=): autoWalkForm often rebuilds a value-EQUAL
          ;; form; (=) skipped the copy and lost reader locations (battery
          ;; "nested forms preserve correct locations", ledger 56).
          (when (and walked (not (identical? walked form)) form (.-_meta form) (not (.-_meta walked)))
            (__vs-setProp walked "_meta" (.-_meta form)))
          (vs--acc-push analyzed (vs-analyze walked scope ns resolve-opts))
          analyzed))))

;; ---- wave-6 lane A ----
;; WIT records are positional slab vectors built with the reader accumulator
;; pair (kernel vec on the wasm leg, the B2 accumulator on the JS leg) and read
;; with the armed __vs-formNth / __vs-formCount twins; slot 0 is the kind.
;; Type nodes: [prim name] [ref name] [list item] [option inner] [result ok err]
;; [tuple items] [generic name args]. Defs: [record name fields] [variant name
;; cases] [enum name members] [flags name members] [alias name target]; [field
;; name type] [case name payload]. [param name type] [func name params result]
;; [iface name types functions] [ast package interfaces]. Classifier specs share
;; the slot roles: name@1 item@1 inner@1 ok@1 items@1 innerType@1 itemType@1
;; okType@1 paramSpecs@1 why@1 package@1 · type@2 fields@2 members@2 cases@2
;; params@2 target@2 err@2 errType@2 resultSpec@2 form@2 interfaces@2 types@2
;; args@2 payload@2 layout@2 · result@3 offset@3 functions@3 totalSize@3 · size@4.
(defn vs--acc1 [a] (reader-accum-push (reader-accum-new) a))
(defn vs--acc2 [a b] (reader-accum-push (vs--acc1 a) b))
(defn vs--acc3 [a b c] (reader-accum-push (vs--acc2 a b) c))
(defn vs--acc4 [a b c d] (reader-accum-push (vs--acc3 a b c) d))
(defn vs--acc5 [a b c d e] (reader-accum-push (vs--acc4 a b c d) e))
(defn vs--acc6 [a b c d e f] (reader-accum-push (vs--acc5 a b c d e) f))
(defn vs--acc7 [a b c d e f g] (reader-accum-push (vs--acc6 a b c d e f) g))
(defn vs--acc-count [a] (if (nil? a) 0 (__vs-formCount a)))
(defn vs--acc-cat [a b]
  (let [na (vs--acc-count a)
        nb (vs--acc-count b)]
    (loop [i 0 acc (reader-accum-new)]
      (if (< i na)
        (recur (+ i 1) (reader-accum-push acc (__vs-formNth a i)))
        (loop [j 0 acc2 acc]
          (if (< j nb)
            (recur (+ j 1) (reader-accum-push acc2 (__vs-formNth b j)))
            acc2))))))
(defn vs--acc-push [acc x] (reader-accum-push acc x))

(defn vs--wt-kind [r] (__vs-formNth r 0))
(defn vs--wt-kind? [r k] (if (nil? r) false (= (__vs-formNth r 0) k)))
(defn vs--wt-name [r] (__vs-formNth r 1))
(defn vs--wt-item [r] (__vs-formNth r 1))
(defn vs--wt-inner [r] (__vs-formNth r 1))
(defn vs--wt-ok [r] (__vs-formNth r 1))
(defn vs--wt-items [r] (__vs-formNth r 1))
(defn vs--wt-inner-type [r] (__vs-formNth r 1))
(defn vs--wt-item-type [r] (__vs-formNth r 1))
(defn vs--wt-ok-type [r] (__vs-formNth r 1))
(defn vs--wt-param-specs [r] (__vs-formNth r 1))
(defn vs--wt-why [r] (__vs-formNth r 1))
(defn vs--wt-package [r] (__vs-formNth r 1))
(defn vs--wt-type [r] (__vs-formNth r 2))
(defn vs--wt-fields [r] (__vs-formNth r 2))
(defn vs--wt-members [r] (__vs-formNth r 2))
(defn vs--wt-cases [r] (__vs-formNth r 2))
(defn vs--wt-params [r] (__vs-formNth r 2))
(defn vs--wt-target [r] (__vs-formNth r 2))
(defn vs--wt-err [r] (__vs-formNth r 2))
(defn vs--wt-err-type [r] (__vs-formNth r 2))
(defn vs--wt-result-spec [r] (__vs-formNth r 2))
(defn vs--wt-form [r] (__vs-formNth r 2))
(defn vs--wt-interfaces [r] (__vs-formNth r 2))
(defn vs--wt-types [r] (__vs-formNth r 2))
(defn vs--wt-args [r] (__vs-formNth r 2))
(defn vs--wt-payload [r] (__vs-formNth r 2))
(defn vs--wt-layout [r] (__vs-formNth r 2))
(defn vs--wt-result [r] (__vs-formNth r 3))
(defn vs--wt-offset [r] (__vs-formNth r 3))
(defn vs--wt-functions [r] (__vs-formNth r 3))
(defn vs--wt-total-size [r] (__vs-formNth r 3))
(defn vs--wt-size [r] (__vs-formNth r 4))
(defn vs--wt-type-or-bare [x]
  (if (nil? x) x (if (= (vs--wt-kind x) "param") (vs--wt-type x) x)))
(defn vs--wt-type-def [iface name]
  (let [types (if (nil? iface) nil (vs--wt-types iface))
        n (vs--acc-count types)]
    (loop [i 0]
      (if (< i n)
        (let [t (__vs-formNth types i)]
          (if (= (vs--wt-name t) name) t (recur (+ i 1))))
        nil))))

;; ── the WIT tokenizer (wasm/wit_parser.js tokenize): tokens are
;;    [kind text line col]; kinds arrow punct string number ident eof ──
(defn vs--wt-tk-kind [t] (__vs-formNth t 0))
(defn vs--wt-tk-text [t] (__vs-formNth t 1))
(defn vs--wt-tk-line [t] (__vs-formNth t 2))
(defn vs--wt-tk-col [t] (__vs-formNth t 3))
(defn vs--wt-tok [toks pos] (__vs-formNth toks pos))
(defn vs--wt-fn-name [filename] (if (nil? filename) "<wit>" filename))
(defn vs--wt-ws? [c] (or (= c 32) (= c 9) (= c 10) (= c 13)))
(defn vs--wt-digit? [c] (and (>= c 48) (<= c 57)))
(defn vs--wt-alpha? [c] (or (and (>= c 65) (<= c 90)) (and (>= c 97) (<= c 122)) (= c 95)))
(defn vs--wt-ident-char? [c] (or (vs--wt-alpha? c) (vs--wt-digit? c) (= c 45)))
(defn vs--wt-punct? [c]
  (or (= c 123) (= c 125) (= c 40) (= c 41) (= c 91) (= c 93) (= c 44)
      (= c 58) (= c 59) (= c 61) (= c 60) (= c 62) (= c 64) (= c 46)))
;; advance one char: [i+1 line' col'] (newline → line+1, col 1)
(defn vs--wt-step [src i line col]
  (if (= (.charCodeAt src i) 10)
    (vs--acc3 (+ i 1) (+ line 1) 1)
    (vs--acc3 (+ i 1) line (+ col 1))))
;; skip to end of line (a // comment) → [i line col]
(defn vs--wt-skip-line [src i line col]
  (let [n (.-length src)]
    (loop [i i line line col col]
      (if (and (< i n) (not (= (.charCodeAt src i) 10)))
        (let [s (vs--wt-step src i line col)]
          (recur (__vs-formNth s 0) (__vs-formNth s 1) (__vs-formNth s 2)))
        (vs--acc3 i line col)))))
;; skip a /* block */ comment (i at the opening slash) → [i line col]
(defn vs--wt-skip-block [src i line col]
  (let [n (.-length src)]
    (loop [i (+ i 2) line line col (+ col 2)]
      (if (and (< i n) (not (and (= (.charCodeAt src i) 42) (< (+ i 1) n) (= (.charCodeAt src (+ i 1)) 47))))
        (let [s (vs--wt-step src i line col)]
          (recur (__vs-formNth s 0) (__vs-formNth s 1) (__vs-formNth s 2)))
        (if (< i n) (vs--acc3 (+ i 2) line (+ col 2)) (vs--acc3 i line col))))))
;; a "string" literal body (i at the opening quote) → [i line col text]
(defn vs--wt-read-string [src i line col]
  (let [n (.-length src)]
    (loop [i (+ i 1) line line col (+ col 1) s ""]
      (if (and (< i n) (not (= (.charCodeAt src i) 34)))
        (if (and (= (.charCodeAt src i) 92) (< (+ i 1) n))
          (let [s1 (vs--wt-step src i line col)
                s2 (vs--wt-step src (__vs-formNth s1 0) (__vs-formNth s1 1) (__vs-formNth s1 2))]
            (recur (__vs-formNth s2 0) (__vs-formNth s2 1) (__vs-formNth s2 2)
                   (str s (.slice src (+ i 1) (+ i 2)))))
          (let [s1 (vs--wt-step src i line col)]
            (recur (__vs-formNth s1 0) (__vs-formNth s1 1) (__vs-formNth s1 2)
                   (str s (.slice src i (+ i 1))))))
        (if (< i n)
          (vs--acc4 (+ i 1) line (+ col 1) s)
          (vs--acc4 i line col s))))))
;; a run of chars satisfying the class starting at i (no newlines) → end index
(defn vs--wt-run-end [src i digits?]
  (let [n (.-length src)]
    (loop [j i]
      (if (and (< j n)
               (if digits? (vs--wt-digit? (.charCodeAt src j)) (vs--wt-ident-char? (.charCodeAt src j))))
        (recur (+ j 1))
        j))))
(defn vs-wit-tokenize [src filename]
  (let [n (.-length src)
        fnm (vs--wt-fn-name filename)]
    (loop [i 0 line 1 col 1 toks (reader-accum-new)]
      (if (>= i n)
        (reader-accum-push toks (vs--acc4 "eof" "" line col))
        (let [c (.charCodeAt src i)]
          (cond
            (vs--wt-ws? c)
              (let [s (vs--wt-step src i line col)]
                (recur (__vs-formNth s 0) (__vs-formNth s 1) (__vs-formNth s 2) toks))
            (and (= c 47) (< (+ i 1) n) (= (.charCodeAt src (+ i 1)) 47))
              (let [s (vs--wt-skip-line src i line col)]
                (recur (__vs-formNth s 0) (__vs-formNth s 1) (__vs-formNth s 2) toks))
            (and (= c 47) (< (+ i 1) n) (= (.charCodeAt src (+ i 1)) 42))
              (let [s (vs--wt-skip-block src i line col)]
                (recur (__vs-formNth s 0) (__vs-formNth s 1) (__vs-formNth s 2) toks))
            (and (= c 45) (< (+ i 1) n) (= (.charCodeAt src (+ i 1)) 62))
              (recur (+ i 2) line (+ col 2) (reader-accum-push toks (vs--acc4 "arrow" "->" line col)))
            (vs--wt-punct? c)
              (recur (+ i 1) line (+ col 1)
                     (reader-accum-push toks (vs--acc4 "punct" (.slice src i (+ i 1)) line col)))
            (= c 34)
              (let [s (vs--wt-read-string src i line col)]
                (recur (__vs-formNth s 0) (__vs-formNth s 1) (__vs-formNth s 2)
                       (reader-accum-push toks (vs--acc4 "string" (__vs-formNth s 3) line col))))
            (vs--wt-digit? c)
              (let [j (vs--wt-run-end src i true)]
                (recur j line (+ col (- j i))
                       (reader-accum-push toks (vs--acc4 "number" (.slice src i j) line col))))
            (vs--wt-alpha? c)
              (let [j (vs--wt-run-end src i false)]
                (recur j line (+ col (- j i))
                       (reader-accum-push toks (vs--acc4 "ident" (.slice src i j) line col))))
            :else
              (__vs-throwErr (str "WIT parse error at " fnm ":" line ":" col
                                  ": unexpected character '" (.slice src i (+ i 1)) "'"))))))))

;; ── the WIT parser (wasm/wit_parser.js WitParser): every parse fn takes the
;;    token vector + position and returns [node pos'] ──
(defn vs--wt-pr [node pos] (vs--acc2 node pos))
(defn vs--wt-pr-node [p] (__vs-formNth p 0))
(defn vs--wt-pr-pos [p] (__vs-formNth p 1))
(defn vs--wt-at? [toks pos kind text]
  (let [t (vs--wt-tok toks pos)]
    (if (not (= (vs--wt-tk-kind t) kind))
      false
      (if (nil? text) true (= (vs--wt-tk-text t) text)))))
(defn vs--wt-error [fnm t what]
  (__vs-throwErr (str "WIT parse error at " fnm ":" (vs--wt-tk-line t) ":" (vs--wt-tk-col t) ": " what)))
(defn vs--wt-expect [toks pos kind text fnm]
  (if (vs--wt-at? toks pos kind text)
    (+ pos 1)
    (let [t (vs--wt-tok toks pos)]
      (vs--wt-error fnm t (str "expected " kind (if (nil? text) "" (str " \"" text "\""))
                              ", got " (vs--wt-tk-kind t) " \"" (vs--wt-tk-text t) "\"")))))
(defn vs--wt-match [toks pos kind text]
  (if (vs--wt-at? toks pos kind text) (+ pos 1) pos))
(defn vs--wt-prim-name? [s]
  (or (= s "bool") (= s "char") (= s "string")
      (= s "u8") (= s "u16") (= s "u32") (= s "u64")
      (= s "s8") (= s "s16") (= s "s32") (= s "s64")
      (= s "f32") (= s "f64")))
(defn vs--wt-kw? [s] (or (= s "interface") (= s "world") (= s "use") (= s "package")))
;; a type, possibly parameterized: list<T> option<T> result<T,E> tuple<A,B> → [node pos]
(defn vs--wt-parse-type [toks pos fnm]
  (let [t (vs--wt-tok toks pos)]
    (if (not (= (vs--wt-tk-kind t) "ident"))
      (vs--wt-error fnm t (str "expected type, got " (vs--wt-tk-kind t) " \"" (vs--wt-tk-text t) "\""))
      (let [nm (vs--wt-tk-text t)
            pos1 (+ pos 1)]
        (if (vs--wt-at? toks pos1 "punct" "<")
          (let [argsp (vs--wt-parse-type-args toks (+ pos1 1) fnm)
                args (vs--wt-pr-node argsp)
                pos2 (vs--wt-expect toks (vs--wt-pr-pos argsp) "punct" ">" fnm)
                nargs (vs--acc-count args)
                a0 (if (> nargs 0) (__vs-formNth args 0) nil)
                a1 (if (> nargs 1) (__vs-formNth args 1) nil)]
            (cond
              (= nm "list")   (vs--wt-pr (vs--acc2 "list" a0) pos2)
              (= nm "option") (vs--wt-pr (vs--acc2 "option" a0) pos2)
              (= nm "result") (vs--wt-pr (vs--acc3 "result" a0 a1) pos2)
              (= nm "tuple")  (vs--wt-pr (vs--acc2 "tuple" args) pos2)
              :else           (vs--wt-pr (vs--acc3 "generic" nm args) pos2)))
          (if (vs--wt-prim-name? nm)
            (vs--wt-pr (vs--acc2 "prim" nm) pos1)
            (vs--wt-pr (vs--acc2 "ref" nm) pos1)))))))
;; the comma list inside < … > (an `_` argument is nil) → [args pos]
(defn vs--wt-parse-type-args [toks pos fnm]
  (if (vs--wt-at? toks pos "punct" ">")
    (vs--wt-pr (reader-accum-new) pos)
    (let [p0 (vs--wt-parse-type-or-underscore toks pos fnm)]
      (loop [pos (vs--wt-pr-pos p0) args (vs--acc1 (vs--wt-pr-node p0))]
        (if (vs--wt-at? toks pos "punct" ",")
          (let [p (vs--wt-parse-type-or-underscore toks (+ pos 1) fnm)]
            (recur (vs--wt-pr-pos p) (reader-accum-push args (vs--wt-pr-node p))))
          (vs--wt-pr args pos))))))
(defn vs--wt-parse-type-or-underscore [toks pos fnm]
  (if (vs--wt-at? toks pos "ident" "_")
    (vs--wt-pr nil (+ pos 1))
    (vs--wt-parse-type toks pos fnm)))
;; record NAME { f: T, … } → [[record name fields] pos]
(defn vs--wt-parse-record [toks pos fnm]
  (let [name (vs--wt-tk-text (vs--wt-tok toks pos))
        pos1 (vs--wt-expect toks (vs--wt-expect toks pos "ident" nil fnm) "punct" "{" fnm)]
    (loop [pos pos1 fields (reader-accum-new)]
      (if (or (vs--wt-at? toks pos "punct" "}") (vs--wt-at? toks pos "eof" nil))
        (vs--wt-pr (vs--acc3 "record" name fields) (vs--wt-expect toks pos "punct" "}" fnm))
        (let [fname (vs--wt-tk-text (vs--wt-tok toks pos))
              pos2 (vs--wt-expect toks (vs--wt-expect toks pos "ident" nil fnm) "punct" ":" fnm)
              tp (vs--wt-parse-type toks pos2 fnm)
              pos3 (vs--wt-match toks (vs--wt-pr-pos tp) "punct" ",")]
          (recur pos3 (reader-accum-push fields (vs--acc3 "field" fname (vs--wt-pr-node tp)))))))))
;; variant NAME { case(T), case, … } → [[variant name cases] pos]
(defn vs--wt-parse-variant [toks pos fnm]
  (let [name (vs--wt-tk-text (vs--wt-tok toks pos))
        pos1 (vs--wt-expect toks (vs--wt-expect toks pos "ident" nil fnm) "punct" "{" fnm)]
    (loop [pos pos1 cases (reader-accum-new)]
      (if (or (vs--wt-at? toks pos "punct" "}") (vs--wt-at? toks pos "eof" nil))
        (vs--wt-pr (vs--acc3 "variant" name cases) (vs--wt-expect toks pos "punct" "}" fnm))
        (let [cname (vs--wt-tk-text (vs--wt-tok toks pos))
              pos2 (vs--wt-expect toks pos "ident" nil fnm)]
          (if (vs--wt-at? toks pos2 "punct" "(")
            (let [tp (vs--wt-parse-type toks (+ pos2 1) fnm)
                  pos3 (vs--wt-expect toks (vs--wt-pr-pos tp) "punct" ")" fnm)
                  pos4 (vs--wt-match toks pos3 "punct" ",")]
              (recur pos4 (reader-accum-push cases (vs--acc3 "case" cname (vs--wt-pr-node tp)))))
            (let [pos4 (vs--wt-match toks pos2 "punct" ",")]
              (recur pos4 (reader-accum-push cases (vs--acc3 "case" cname nil))))))))))
;; enum / flags NAME { a, b, … } → [[kind name members] pos]
(defn vs--wt-parse-members [toks pos fnm kind]
  (let [name (vs--wt-tk-text (vs--wt-tok toks pos))
        pos1 (vs--wt-expect toks (vs--wt-expect toks pos "ident" nil fnm) "punct" "{" fnm)]
    (loop [pos pos1 members (reader-accum-new)]
      (if (or (vs--wt-at? toks pos "punct" "}") (vs--wt-at? toks pos "eof" nil))
        (vs--wt-pr (vs--acc3 kind name members) (vs--wt-expect toks pos "punct" "}" fnm))
        (let [m (vs--wt-tk-text (vs--wt-tok toks pos))
              pos2 (vs--wt-match toks (vs--wt-expect toks pos "ident" nil fnm) "punct" ",")]
          (recur pos2 (reader-accum-push members m)))))))
;; type NAME = T; → [[alias name target] pos]
(defn vs--wt-parse-alias [toks pos fnm]
  (let [name (vs--wt-tk-text (vs--wt-tok toks pos))
        pos1 (vs--wt-expect toks (vs--wt-expect toks pos "ident" nil fnm) "punct" "=" fnm)
        tp (vs--wt-parse-type toks pos1 fnm)
        pos2 (vs--wt-match toks (vs--wt-pr-pos tp) "punct" ";")]
    (vs--wt-pr (vs--acc3 "alias" name (vs--wt-pr-node tp)) pos2)))
;; NAME: func(p: T, …) -> R; → [[func name params result] pos]
(defn vs--wt-parse-function [toks pos fnm]
  (let [name (vs--wt-tk-text (vs--wt-tok toks pos))
        pos1 (vs--wt-expect toks (vs--wt-expect toks (vs--wt-expect toks (vs--wt-expect toks pos "ident" nil fnm)
                                                                         "punct" ":" fnm)
                                                        "ident" "func" fnm)
                            "punct" "(" fnm)
        pp (loop [pos pos1 params (reader-accum-new)]
             (if (or (vs--wt-at? toks pos "punct" ")") (vs--wt-at? toks pos "eof" nil))
               (vs--wt-pr params pos)
               (let [pname (vs--wt-tk-text (vs--wt-tok toks pos))
                     pos2 (vs--wt-expect toks (vs--wt-expect toks pos "ident" nil fnm) "punct" ":" fnm)
                     tp (vs--wt-parse-type toks pos2 fnm)
                     pos3 (vs--wt-match toks (vs--wt-pr-pos tp) "punct" ",")]
                 (recur pos3 (reader-accum-push params (vs--acc3 "param" pname (vs--wt-pr-node tp)))))))
        pos2 (vs--wt-expect toks (vs--wt-pr-pos pp) "punct" ")" fnm)
        rp (if (vs--wt-at? toks pos2 "arrow" nil)
             (vs--wt-parse-type toks (+ pos2 1) fnm)
             (vs--wt-pr nil pos2))
        pos3 (vs--wt-match toks (vs--wt-pr-pos rp) "punct" ";")]
    (vs--wt-pr (vs--acc4 "func" name (vs--wt-pr-node pp) (vs--wt-pr-node rp)) pos3)))
;; interface NAME { types… functions… } → [[iface name types functions] pos]
(defn vs--wt-parse-interface [toks pos fnm]
  (let [name (vs--wt-tk-text (vs--wt-tok toks pos))
        pos1 (vs--wt-expect toks (vs--wt-expect toks pos "ident" nil fnm) "punct" "{" fnm)]
    (loop [pos pos1 types (reader-accum-new) functions (reader-accum-new)]
      (if (or (vs--wt-at? toks pos "punct" "}") (vs--wt-at? toks pos "eof" nil))
        (vs--wt-pr (vs--acc4 "iface" name types functions) (vs--wt-expect toks pos "punct" "}" fnm))
        (let [t (vs--wt-tok toks pos)]
          (if (not (= (vs--wt-tk-kind t) "ident"))
            (vs--wt-error fnm t (str "expected interface member, got " (vs--wt-tk-kind t) " \"" (vs--wt-tk-text t) "\""))
            (let [w (vs--wt-tk-text t)]
              (cond
                (= w "record")  (let [p (vs--wt-parse-record toks (+ pos 1) fnm)]
                                  (recur (vs--wt-pr-pos p) (reader-accum-push types (vs--wt-pr-node p)) functions))
                (= w "variant") (let [p (vs--wt-parse-variant toks (+ pos 1) fnm)]
                                  (recur (vs--wt-pr-pos p) (reader-accum-push types (vs--wt-pr-node p)) functions))
                (= w "enum")    (let [p (vs--wt-parse-members toks (+ pos 1) fnm "enum")]
                                  (recur (vs--wt-pr-pos p) (reader-accum-push types (vs--wt-pr-node p)) functions))
                (= w "flags")   (let [p (vs--wt-parse-members toks (+ pos 1) fnm "flags")]
                                  (recur (vs--wt-pr-pos p) (reader-accum-push types (vs--wt-pr-node p)) functions))
                (= w "type")    (let [p (vs--wt-parse-alias toks (+ pos 1) fnm)]
                                  (recur (vs--wt-pr-pos p) (reader-accum-push types (vs--wt-pr-node p)) functions))
                :else           (let [p (vs--wt-parse-function toks pos fnm)]
                                  (recur (vs--wt-pr-pos p) types (reader-accum-push functions (vs--wt-pr-node p))))))))))))
;; package ns:name@maj.min.patch → [text pos]
(defn vs--wt-parse-package-ref [toks pos]
  (loop [pos pos s ""]
    (let [t (vs--wt-tok toks pos)
          k (vs--wt-tk-kind t)
          x (vs--wt-tk-text t)]
      (cond
        (= k "eof") (vs--wt-pr s pos)
        (and (= k "punct") (= x ";")) (vs--wt-pr s pos)
        (and (= k "ident") (vs--wt-kw? x)) (vs--wt-pr s pos)
        (or (= k "ident") (= k "number")) (recur (+ pos 1) (str s x))
        (and (= k "punct") (or (= x ":") (= x "@") (= x "."))) (recur (+ pos 1) (str s x))
        :else (vs--wt-pr s pos)))))
;; skip a balanced { … } body (pos just past the opening brace) → pos
(defn vs--wt-skip-balanced [toks pos]
  (loop [pos pos depth 1]
    (if (or (vs--wt-at? toks pos "eof" nil) (<= depth 0))
      pos
      (let [t (vs--wt-tok toks pos)
            k (vs--wt-tk-kind t)
            x (vs--wt-tk-text t)]
        (recur (+ pos 1)
               (if (and (= k "punct") (= x "{")) (+ depth 1)
                 (if (and (= k "punct") (= x "}")) (- depth 1) depth)))))))
;; the whole file → [ast package interfaces]
(defn vs-wit-parse [src filename]
  (let [fnm (vs--wt-fn-name filename)
        toks (vs-wit-tokenize src filename)
        pkgp (if (vs--wt-at? toks 0 "ident" "package")
               (let [p (vs--wt-parse-package-ref toks 1)]
                 (vs--wt-pr (vs--wt-pr-node p) (vs--wt-match toks (vs--wt-pr-pos p) "punct" ";")))
               (vs--wt-pr nil 0))]
    (loop [pos (vs--wt-pr-pos pkgp) ifaces (reader-accum-new)]
      (if (vs--wt-at? toks pos "eof" nil)
        (vs--acc3 "ast" (vs--wt-pr-node pkgp) ifaces)
        (cond
          (vs--wt-at? toks pos "ident" "interface")
            (let [p (vs--wt-parse-interface toks (+ pos 1) fnm)]
              (recur (vs--wt-pr-pos p) (reader-accum-push ifaces (vs--wt-pr-node p))))
          (vs--wt-at? toks pos "ident" "use")
            (let [p2 (loop [p (+ pos 1)]
                       (if (or (vs--wt-at? toks p "eof" nil) (vs--wt-at? toks p "punct" ";")) p (recur (+ p 1))))]
              (recur (vs--wt-match toks p2 "punct" ";") ifaces))
          (vs--wt-at? toks pos "ident" "world")
            (let [p1 (vs--wt-match toks (+ pos 1) "ident" nil)
                  p2 (vs--wt-expect toks p1 "punct" "{" fnm)]
              (recur (vs--wt-skip-balanced toks p2) ifaces))
          :else
            (let [t (vs--wt-tok toks pos)]
              (vs--wt-error fnm t (str "unexpected \"" (vs--wt-tk-text t) "\""))))))))

;; ── the one host reach of the WIT path (rule 16 arm b): node:fs through
;;    process.getBuiltinModule; hostless this call site walls loudly ──
(defn vs--wt-node-fs []
  (let [p (.-process js/globalThis)]
    (if (nil? p) nil (.getBuiltinModule p "node:fs"))))
(defn vs-wit-read-file [path ns]
  (let [fs (vs--wt-node-fs)]
    (if (nil? fs)
      (__vs-throwErr (str ":require-wit " ns " — node:fs not available in this runtime; "
                          ".wit files can currently only be loaded on Node."))
      (if (not (.existsSync fs path))
        (__vs-throwErr (str ":require-wit " ns " — failed to read " path
                            ": ENOENT: no such file or directory, open '" path "'"))
        (.readFileSync fs path "utf-8")))))
;; ---- end wave-6 lane A ----

;; ---- wave-7 lane A ----
;; UNIT 1 — the WIT record rep AT EVERY SITE. Wave 6's lane A landed the
;; positional slab records (`vs--accN` ctors, `vs--wt-*` accessors, slot roles
;; in that block's header) and the native tokenizer/parser, but REGION 8 kept
;; reading JS objects through `.-kind` / `.-name` / … and minting them with
;; `__vs-jsObj`, so the h.g reads and the JS-object ctors stayed live. This
;; unit moves the SITES: every WIT type/def/param/func/iface/ast record, every
;; classifier spec, every layout/field/case/companion/bind-entry record is the
;; positional rep, read with native accessors; the parse / classify / node:fs /
;; read-file entries call the in-module natives instead of host-bundle fields.
;;
;; Slot roles are wave 6's, unchanged: 0 = kind · name@1 item@1 inner@1 ok@1
;; items@1 innerType@1 itemType@1 okType@1 paramSpecs@1 why@1 package@1 ·
;; type@2 fields@2 members@2 cases@2 params@2 target@2 err@2 errType@2
;; resultSpec@2 form@2 interfaces@2 types@2 args@2 payload@2 layout@2 ·
;; result@3 offset@3 functions@3 totalSize@3 · size@4. Records this unit adds
;; to that table: [layout _ fields totalSize] · [lfield name type offset size]
;; · [case name payload] · [companion name form] · [bind-entry key sig].

;; the accumulator HOFs — native loops over the positional rep. They replace
;; `__vs-arrMap` / `__vs-arrEvery` / `__vs-arrSome` / `__vs-arrFind`, whose
;; host bodies were `.length`/`aget` walks (arrMap additionally resolved the
;; accum handle in AND out, minting a real JS array — the leak ledger 41
;; documents; over the rep there is nothing to resolve).
(defn vs--acc-map [a f]
  (let [n (vs--acc-count a)]
    (loop [i 0 out (reader-accum-new)]
      (if (< i n)
        (recur (+ i 1) (reader-accum-push out (f (__vs-formNth a i))))
        out))))
(defn vs--acc-every? [a f]
  (let [n (vs--acc-count a)]
    (loop [i 0]
      (if (< i n)
        (if (f (__vs-formNth a i)) (recur (+ i 1)) false)
        true))))
(defn vs--acc-some? [a f]
  (let [n (vs--acc-count a)]
    (loop [i 0]
      (if (< i n)
        (if (f (__vs-formNth a i)) true (recur (+ i 1)))
        false))))
;; arrFind normalized a not-found to nil via a nil?-of-result read; the scan
;; below is that body over the rep (a nil ELEMENT still answers nil, exactly
;; as the host row did).
(defn vs--acc-find [a f]
  (let [n (vs--acc-count a)]
    (loop [i 0]
      (if (< i n)
        (let [x (__vs-formNth a i)]
          (if (f x) (if (nil? x) nil x) (recur (+ i 1))))
        nil))))

;; the interface's type-def table: `vs-type-defs-by-name` now hands back the
;; interface's positional `types` list and the name lookup is a scan over it
;; (`vs--wt-type-def`'s body, taking the list rather than the interface), so
;; the string-keyed JS dict — __vs-newMap / __vs-mapSet / __vs-mapGet — leaves
;; the WIT path entirely.
(defn vs--w7-td-find [tds nm]
  (let [n (vs--acc-count tds)]
    (loop [i 0]
      (if (< i n)
        (let [t (__vs-formNth tds i)]
          (if (= (vs--wt-name t) nm) t (recur (+ i 1))))
        nil))))

;; UNIT 2 — `__vs-pushAll` was `knc.accumPushAll`; there is no core-vocab row
;; for it, so it is a native append over the rep (the items side reads through
;; the armed form twins, so a JS array and an accumulator handle both work,
;; exactly as the host row accepted both).
(defn vs--acc-push-all [acc items]
  (let [n (vs--acc-count items)]
    (loop [i 0 out acc]
      (if (< i n)
        (recur (+ i 1) (reader-accum-push out (__vs-formNth items i)))
        out))))

;; the bind-entry record [bind-entry key sig] — `vs-bind-map-entries`' element.
(defn vs--w7-be-key [e] (__vs-formNth e 1))
(defn vs--w7-be-sig [e] (__vs-formNth e 2))

;; UNIT 5 — the two remaining records that are PRIVATE to this file.
;; Probed before touching either: no `*_host.vs` reader, no test pin (the
;; `v_l5_analyzer_twins_parity_test.mjs` twin asserts on `buildSingleArity`'s
;; OUTER `{fixed hasRest expander}` record, which is therefore left alone —
;; that record also carries a CLOSURE, which belongs to z3e's `'clo '` blocks,
;; not to a positional slab record).

;; the macro-arity shape: [macro-shape pn nfixed restParam body].
;; `pn` is itself an accumulator of param-name strings and `restParam` may be
;; nil, which occupies its slot exactly as wave 6's rep does.
(defn vs--w7-ms-pn [r] (__vs-formNth r 1))
(defn vs--w7-ms-nfixed [r] (__vs-formNth r 2))
(defn vs--w7-ms-rest-param [r] (__vs-formNth r 3))
(defn vs--w7-ms-body [r] (__vs-formNth r 4))

;; the macro-template bindings dict: a POSITIONAL ASSOC, alternating k/v, with a
;; first-match index scan. It replaces `__vs-newMap`'s `js/Object.create nil`
;; plus `aset`/`aget`/`js/Object.hasOwn`. Keys here are param-name strings and
;; are DISTINCT by construction (one per fixed param, plus the rest-param), so a
;; first-match scan is equivalent to the dict's last-write-wins; the scan is
;; O(params) over a macro's parameter list, which is the same order the dict's
;; own key hashing walked.
;; `-idx` answers nil rather than a -1 sentinel: nil is the value the js-emit leg
;; lowers a loop-exit literal to correctly (the `false`-in-a-loop gap this lane
;; filed for Lane Z bites the `false` literal specifically).
(defn vs--w7-b-new [] (reader-accum-new))
(defn vs--w7-b-put [b k v] (reader-accum-push (reader-accum-push b k) v))
(defn vs--w7-b-idx [b k]
  (let [n (vs--acc-count b)]
    (loop [i 0]
      (if (< i n)
        (if (= (__vs-formNth b i) k) i (recur (+ i 2)))
        nil))))
(defn vs--w7-b-has? [b k] (not (nil? (vs--w7-b-idx b k))))
(defn vs--w7-b-get [b k]
  (let [i (vs--w7-b-idx b k)]
    (if (nil? i) nil (__vs-formNth b (+ i 1)))))

;; ---- end wave-7 lane A ----

;; vs--form-slice — the ONE native behind `__vs-jsSlice` (7 sites) and
;; `__vs-formSlice` (2). Host rows: `(.slice (resolve-accum-js arr) i)` and
;; `(.slice (to-js-form-js f) s)`; both are "drop the first i, keep the order".
;; `__vs-formCount` / `__vs-formNth` are the ARMED poly form readers, so this
;; body is leg-identical over a slab FORM offset and over a JS array, and its
;; result is the accumulator every consumer of both names already resolves.
(defn vs--form-slice [f i]
  (let [n (vs--acc-count f)]
    (loop [k i acc (reader-accum-new)]
      (if (< k n)
        (recur (+ k 1) (reader-accum-push acc (__vs-formNth f k)))
        acc))))

;; ── FAMILY F (brief §3-A2 unit 6) — `__vs-doWrap` + `__vs-analyzeTail`, over a
;;    TYPED DISCRIMINANT that keeps the u4 blocker's contract verbatim.
;; `vs--analyze-tail` is `analyzer_host.vs:837` `analyzeTail` with the JS array
;; replaced by the core-vocab accumulator: `(.slice (to-js-form-js listForm) start)`
;; then `_vsDispatch` per element is a `__vs-formNth` walk (the ARMED poly reader,
;; so leg-identical over a slab FORM offset and a JS array) plus a SIBLING
;; `vs-analyze` call — `_vsDispatch` from in-module IS `vs-analyze`, the pure-hop
;; class this lane's u4 row named for `__vs-analyzeChild`. Its three consumers all
;; take the rep: `vs--do-wrap` below, and `__vs-mkFormVec` at :921 (which
;; `resolve-accum-js`es first).
(defn vs--analyze-tail [list-form start scope ns opts]
  (let [n (vs--acc-count list-form)]
    (loop [i start acc (reader-accum-new)]
      (if (< i n)
        (recur (+ i 1) (reader-accum-push acc (vs-analyze (__vs-formNth list-form i) scope ns opts)))
        acc))))

;; `vs--do-wrap` — `analyzer_host.vs:626` `doWrap` / `:634` `-doWrapAnode`:
;;   if (typeof a === 'number')      -> {op:'do', forms:a}      // ALWAYS wraps
;;   else if (a.length === 1)        -> a[0]                      // unwrap
;;   else                            -> {op:'do', forms:a}
;; THE BLOCKER, kept: "the number branch never takes the 1-element unwrap"
;; (u4's row). The discriminant is `__vs-isNumber`, which is ARMED ON EVERY LEG
;; on the committed pair (measured: `vs.analyzer/__vs-isNumber` is in
;; `p23-bake-boot --emit-arms`'s armed set), so it costs the scoreboard nothing.
;; Under it the sign splits the two number reps the corpus actually produces:
;;   · POSITIVE — a slab FORM_VEC offset: wraps unconditionally, the contract.
;;   · NEGATIVE — a core-vocab accumulator handle (the `-childArr` discriminant
;;     at `analyzer_host.vs:423` is exactly `(and (js-number? v) (< v 0))`):
;;     this is the ARRAY case wearing a handle, so it unwraps at count 1 —
;;     which PRESERVES the observable behaviour, because the value that reaches
;;     here from `vs--analyze-tail` is the same catch/finally body list that
;;     used to arrive as a real array of `.length === 1` and unwrap.
;; The non-number arm is `vs-try`'s `body`, still a real JS array by the lane's
;; own fence (`analyzer.vs:839-846`), read through the same poly count.
;; 2026-09-09 (coordinator, found by the twin-provenance gate): the NEGATIVE arm's
;; count≠1 case handed the RAW accumulator handle to `__vs-mkDo`. The host side
;; stores a number into a `children` slot AS-IS (`-anodePushSlot!` "children":
;; `(if (js-number? v) v …)`), so a `catch`/`finally` body of two or more forms
;; left a negative handle where the IR walk expects a FORM_VEC, and
;; `anodeChildCountX` → `formCount` read out of bounds (wasm trap, kernel fn 944).
;; MEASURED: every `(try … (catch :default e A B))` failed — sqlite.vs make-driver,
;; src/edit/app/boot.vs, script/broker/server.vs, the three generator targets that
;; returned null — while single-form, `let`, and explicit-`do` bodies passed
;; (nine-variant bisect, .work/status.md 2026-09-09). The six corpus files carry
;; only two catch clauses, both single-form, so the bake never saw it. The fix is
;; the producer `vs-try` already uses for `catches`: `__vs-mkFormVec` resolves the
;; accumulator to a FORM_VEC offset (`resolve-accum-js` → `formVecCreate`), the
;; POSITIVE-arm contract this function's header states.
(defn vs--do-wrap [a]
  (if (__vs-isNumber a)
    (if (< a 0)
      (if (= 1 (vs--acc-count a)) (__vs-formNth a 0) (__vs-mkDo (vs--form-vec a)))
      (__vs-mkDo a))
    (if (= 1 (vs--acc-count a)) (__vs-formNth a 0) (__vs-mkDo a))))

;; ── vs--form-vec — the children-list producer, native (WAVE 9 LANE A9 unit 2,
;;    2026-09-10) ─────────────────────────────────────────────────────────
;; `__vs-mkFormVec` (analyzer_host.vs:813) was a u.f1 host call at 28 sites in
;; this file — the nil-protocol crossing of `vs-analyze-all` on the landed
;; pair's armed cut (`TRIPS analyze vs.analyzer/vs-analyze-all
;; vs.analyzer/__vs-mkFormVec`, 2026-09-10). Its body: resolve the
;; accumulator; when the ANODE list producer is live AND every child is an
;; integer offset, `formVecCreate` over the children (a 'vec ' FORM block);
;; otherwise hand back the resolved JS array.
;;
;; `vs--form-vec` IS that block, minted natively over the accumulator by
;; `vs.analyzer-scope/form-vec-from-acc` (the same frame primitives the
;; scope producers use; exactly the block `$mv` / `formVecCreate` mint).
;; Hostless there is one rep — every analyzed child is an i32 — so the
;; block is always right, and the nil-protocol row (an EMPTY accumulator)
;; becomes a 0-slot block, as the host's allOff loop vacuously did under
;; the producer.
;;
;; WHICH SITES, and why 22 of 28 (measured in the source, not assumed). The
;; Node leg is a HYBRID rep today: the ANODE producer is on by default
;; (jit_host.vs `_wireAnode`; VS_ANODE=0 opts out), so analyzed NODES are
;; offsets, but the LIST producer (B6, analyzer_host.vs `anodeListActive`)
;; reads VS_ANODE_LIST or a test force only — off by default — so
;; `__vs-mkBinding` / `__vs-mkSlotName` / `__vs-mkParam` / `__vs-mkParamRest`
;; hand back JS OBJECTS there, and `__vs-mkFormVec` hands back arrays
;; everywhere. The ANODE ctors normalize both children reps for OFFSETS
;; (`-childArr` decodes a positive number as a FORM block; `-anodePushSlot!`
;; kinds children / i32-children / bindings pass a number through and
;; `formListCreate` an array; the closedOver site's own note: "number/
;; array-both"), so the 22 sites whose children are analyzed nodes, slot
;; ints or nothing take the native block on both legs. A block cannot carry
;; a binding OBJECT, and a `.vs` body has no leg to branch on
;; (`__vs-isNumber`'s arm is the FORM predicate `isnumf`, false for an ANODE
;; offset; `__vs-isObject`'s is true for one), so the SIX binding/param
;; sites — vs-let, vs-loop, the two letfn sites, vs-fn-arity's params,
;; vs-defprotocol's dispatch params — keep `__vs-mkFormVec` and say so at
;; the site. They go native the day B6 flips on the Node leg (bindings
;; become ANODE_BINDING offsets there too, as they already are hostless);
;; until then they are this name's live sites (28 -> 6), and the params
;; site is what any `fn` reaches hostless. Not served: VS_ANODE=0 (nodes as
;; JS objects) — the vs-to-wat tooling path measured dead 2026-06-28
;; (kernel/wasm/set_module.vs:43-52).
;;
;; ── THE PRODUCER FLIP IS HELD. READ THIS BEFORE CHANGING THE BODY ───────
;; Determined from source on this tree (2026-09-13), not inherited: the
;; repoints below are landed, but `vs--form-vec`'s BODY is still the host
;; call, because flipping it to `vs.analyzer-scope/form-vec-from-acc`
;; re-creates the exact regression `529acdb8e` reverted this unit for
;; (`TypeError: l0.map is not a function` in ir.vs's vs-emit-catches /
;; vs-emit-children — try ×3 and js* on the JS leg). The consumer half of
;; the fix LANDED (`0c98c9607`: ir.vs's children-list consumers read
;; through `__vs-arrMap`, zero live interop `.map`) — but it is not
;; sufficient, and here is the chain that says why, read end to end:
;;
;;   1. `form-vec-from-acc` mints with `__vs-frameCreate`
;;      (analyzer_scope.vs:755).
;;   2. `__vs-frameCreate` on the Node leg is `scope_host.vs:1190-1192`:
;;      `(.formCreate (.-knc ctx) ctx tk (js/Array. n))` — and it does
;;      NOT `(.add frOffsets off)`.
;;   3. `frOffsets` (form_runtime.vs:57) has exactly ONE writer in the
;;      whole tree: `form_runtime.vs:130`, inside `build-slab-form`
;;      (grepped `.vs`/`.js`/`.mjs`; every other hit is a comment or the
;;      boot artifact's own copy of these two bodies).
;;   4. `isSlabForm` (form_runtime.vs:67) is
;;      `frIsNumType x && frOffsets.has x`.
;;   5. `__vs-arrMap` IS `pMap` (form_runtime.vs:339 -> :250):
;;      `(let [x (__vs-frResolveAccum x0)] (if (isSlabForm x) <slab walk>
;;      (.map x f)))`, and `__vs-frResolveAccum` is knc's `resolveAccum`
;;      (kernel_collections.vs:4030), which resolves only NEGATIVE vec-accum handles — a
;;      positive FORM-block offset passes through untouched.
;;   ⇒ a `frameCreate`-minted block reaches `(.map <number> f)`. Same
;;     TypeError, same two forms, one file further down.
;;
;; `scope_host.vs:1193-1199` already records this exact defect class for
;; the sibling read — "a MAP-form minted by frameCreate reads as 'not a
;; form' on the Node leg … and pCount would have answered `.length` of a
;; number next" — and works around it with a `frameCount` that bypasses
;; `isSlabForm`. There is no such bypass for `pMap`, and ir.vs's
;; consumers are `__vs-arrMap` by design.
;;
;; Not every consumer is exposed: an ANODE node's `children` field decodes
;; to a plain JS array in the view getter (core_host.vs:4421 `-anode-def-field`,
;; kind "children", walks anode-child-count/child-at into `arr0-js`), so
;; the sites whose product lands in an ANODE block are safe either way.
;; The exposed ones are the PLAIN special-form nodes — ir.vs:423 names
;; them: "a raw anode OFFSET child (a plain special-form node — try/catch
;; — wraps anode children as numbers)". That is precisely the try/js* pair
;; the revert measured, and it is why this cannot be flipped per-site by
;; inspection.
;;
;; WHAT UNBLOCKS IT — one of these, none of them writable from here:
;;   (a) a `frOffsets` writer reachable as a bridge: owner is
;;       `form_runtime.vs`, PAIRED with `form_runtime_boot_artifact.mjs`;
;;   (b) `__vs-frameCreate` registering FORM-shaped typekeys (and ONLY
;;       those — the SBIND/SFRAME/NSCTX/NSMOD mints must not): owner is
;;       `scope_host.vs`, PAIRED with `scope_host_boot_artifact.mjs`;
;;   (c) an `anodeListActive` bridge so this body can reproduce the host
;;       guard natively: owner is `analyzer_host.vs`, PAIRED with
;;       `analyzer_host_boot_artifact.mjs`, and the predicate is private
;;       there (analyzer_host.vs:134, no bridge row).
;; All three owners are paired, and a paired regen needs an analyzer
;; `.vscache` seed that does not mint on a cold checkout
;; (`bash scripts/bootstrap-vscache` -> "PARTIAL … epoch could not mint:
;; analyzer.vs", measured here). `VS_ALLOW_STALE_BOOT_ARTIFACT` is never
;; the answer. Doing it in `analyzer_scope.vs` instead is not available
;; either: that file has ONE `js/` reach in 1000+ lines (`js/Error.` at
;; :717) and zero cross-namespace reads, `frOffsets` is a `def` rather
;; than a bridged fn so it carries no hostless alias row, and minting one
;; is a bake.
;;
;; ── (a) HAS LANDED, AND THE FLIP STILL FAILS. 2026-09-14. ──────────────
;; `vs.form-runtime/registerSlabForm` + `vs.scope-host/frameCreateForm`
;; shipped with both paired artifacts regenerated, so a `form-vec-from-acc`
;; block DOES enter `frOffsets` now. The flip was then landed on a fully
;; seeded box and run against the §4 battery. It is still held, for a
;; DIFFERENT and deeper reason than the three above — do not re-derive it:
;;
;;   9/12 PASS, and exactly the three CATCH-BEARING rows red:
;;     (try 1 (catch :default e 2))                                  -> no stdout
;;     (try (throw (js/Error. "b")) (catch :default e 7) (finally 9)) -> no stdout
;;     (try (throw (js/Error. "z")) (catch js/Error e (.-message e)) (finally 1)) -> no stdout
;;   `(try 1 (finally 2))` — a try with NO catch — passes, as do js*,
;;   defprotocol, deftype, defn, vector, loop/recur and the fn literal.
;;
;;   Error: fromVal: unknown value type key 0x41434154
;;     at knc_boot_artifact.mjs  Module.fromVal
;;     at form_runtime_boot_artifact.mjs  vs.form-runtime/nth-slab
;;
;;   0x41434154 is 'ACAT' — a catch ANODE's typekey.
;;
;; THE CHAIN, which inverts this note's own premise: registration is
;; necessary but NOT sufficient. Once the block is in `frOffsets`,
;; `isSlabForm` answers true, so `__vs-arrMap`/`pMap` stop falling to
;; `(.map <number> f)` — the reverted TypeError is genuinely gone — and
;; take the SLAB WALK instead. That walk DECODES each child through
;; `nth-slab` -> `knc.fromVal`. But the children of this block are RAW
;; (form-vec-from-acc's own header says so: "Slots hold the child values
;; RAW — an ANODE offset, a slot int"), and a raw catch-ANODE offset is
;; not a knc value. So the failure moves from "cannot map it" to "cannot
;; decode it", one layer deeper, on exactly the forms ir.vs:423 predicted:
;; the PLAIN special-form nodes that wrap anode children as numbers.
;;
;; ── LANDED. MEASURED 2026-09-14 (integration lane). This supersedes BOTH
;;    diagnoses above: neither the `fromVal` read nor a "storage-shape change
;;    in the anode children ABI" was the gap. ─────────────────────────────
;;
;; First, the corrections. The 9/12 recorded above was scored against a
;; POISONED `.vscache` seed (a killed seeder left the pre-flip module under the
;; patched source's key; fixed at the producer in b292fb0de). And "an ANODE's
;; `children` field is N SPLATTED CHILD SLOTS" is refuted by the constructor
;; itself: `-anodePushSlot!` (analyzer_host.vs) stores a `children` field as
;; ONE slot holding a FORM-list offset — a number is pushed AS-IS — and
;; `anodeChildCountX` / `anodeChildAtX` (kernel_collections.vs) read `formCount` / `formNth`
;; of that slot. A 'vec ' block from `form-vec-from-acc` therefore reads back
;; exactly as `__vs-mkFormVec`'s FORM_VEC did. The flip IS the one line below.
;;
;; What was actually wrong, probed at load time on every relevant primitive
;; (a Node loader hook rewriting the committed artifacts' text — no regen,
;; no source edit; the flip itself applied the same way to the cached
;; analyzer module), on `(js* "1+1")` under `vs -q -e`:
;;
;;   [P fcreForm]      tk='vec ' n=1 -> off=19419536 count@16=1     (count right)
;;   [P setSlotOff]    abs=19419536 i=0 off=[object Object] t=object op=quote
;;   [P push children] f=args v=19419536 cnt=1 s0=0
;;   [P atX]           anode=19419792 f=args k=0 raw=0 -> 0          (nil child)
;;
;; The element `form-vec-from-acc` copies out of the accumulator is a PLAIN JS
;; `{op}` OBJECT, not an anode offset, and `frameSetSlotOff`'s `(bit-or obj 0)`
;; stores it as 0. The failing call is not the js* at all — it is the -e
;; preload's own `(require '[clojure.string :as str])`, whose one arg is a
;; quote node; `(js* "1+1")` has zero args, reads count 0, and prints 2. The
;; object's producer is the JS-text leg's `_tryEmitIntrinsic` twin for
;; `__vs-mkQuoteNode` (jit.vs, P7 Bounce-4), which inlined
;; `({op:'quote',form:_f})`; the twins for `__vs-mkTry`, `__vs-mkJsStar`,
;; `__vs-nodeInteropProp` and `__vs-nodeInteropMethod` inlined the same
;; "producer-OFF" plain shape. Under `__vs-mkFormVec` that was harmless: the
;; constructor received a JS ARRAY and `_anodeCoerceChild` minted every plain
;; object lazily inside `formListCreate`. A native block has no coercion
;; point, so the flip needs the JS-text leg to be bottom-up ANODE like the
;; wasm leg already is (w5-emit-anode-ctor mints all five).
;;
;; THE FIX, landed with this flip: the five twins emit calls to analyzer_host
;; ctor rows (`mkTry` existed since F3; `mkJsStar` / `mkQuoteNode` /
;; `nodeInteropProp` / `nodeInteropMethod` added) that mint through
;; `_mkAnodeNode` — producer-inactive ⇒ `-plainNode`, byte-identical to the
;; retired literals. `__vs-mkNs`'s twin stays, and it is the ONE plain-object
;; node left on the JS-text leg: an `ns` node reaches a children list only
;; inside `(do (ns …) …)`, which fails on the pre-flip tree for an unrelated
;; reason (`$.lookupString is not a function`) and, under the flip, EARLIER
;; and for this chain (`emitIR: unknown op ""` — its plain node stores as 0).
;; A `mkNs` row on the same pattern is the follow-up if `ns` inside `do` is
;; ever meant to work; both measured 2026-09-14.
;;
;; Two consequences worth knowing. (1) The raw-slot read path in
;; form_runtime.vs (`frRawOffsets`, `nth-slab`, `toJsForm`) IS load-bearing:
;; a block minted here holds raw anode offsets, and every `__vs-arrMap` /
;; `pMap` walk over it must answer them without `fromVal`. (2) The JS-leg
;; `VS_ANODE=0` opt-out (jit_host.vs `_wireAnode`) is retired by this flip: a
;; slab block cannot hold the plain objects that mode produces, and `pMap`
;; over one is exactly the `[null]` chain above.
;;
;; Hostless: `vs.analyzer/__vs-mkFormVec` keeps its `mkfv` alias row for the
;; committed pair; in-module this body is `form-vec-from-acc` over `$fcre` /
;; `$fnth` / `$fc`, the same FORM block by typekey — no registry to write.
(defn vs--form-vec [acc]
  (vs.analyzer-scope/form-vec-from-acc acc))

;; ── two leaves that are pure computation and were the last of their kind ──
;; `vs--rest-map-source` — `analyzer_host.vs:703` `restMapSource`, verbatim:
;;   (tmpSym) => makeList([sym('apply'), sym('hash-map'), tmpSym])
;; Nothing host about it: it is a three-element reader LIST built from the
;; analyzer's OWN mint vocabulary, which is what `__vs-makeList` / `__vs-sym`
;; already are at 25 and 14 other sites in this file. Those two are family-D
;; names (still live, blocked on lane R2's mint), so this port ADDS three sites
;; to names already on this lane's owner line and removes one name — stated
;; here rather than netted away.
(defn vs--rest-map-source [tmp-sym]
  (__vs-makeList (vs--acc3 (__vs-sym "apply") (__vs-sym "hash-map") tmp-sym)))


;; ---- wave-8 lane A2 ----
;; FAMILY I (brief §3-A2 unit 7) — the three names the wave calls DEAD, ported
;; instead of deleted. Each pre-Z5 JS body below is quoted from the commit that
;; stubbed it (`git show e8f5b20b8`), so this is port-direction recovery of an
;; existing algorithm, never invention. The `__vs-` spellings keep their Z5-COLD
;; stubs in analyzer_host.vs (the committed vs1_node.wasm host-calls all three by
;; name — gate 7 arm N) and now have ZERO live corpus sites.

;; vs--js-type-key — `extend-type js/*` type-key mapping (analyzeExtendType:3311-3318).
;;   const JS_TYPE_KEYS = { String:'string', Number:'number', Boolean:'boolean',
;;     Function:'function', Object:'object', Array:'array', Symbol:'symbol',
;;     BigInt:'bigint' };
;;   return JS_TYPE_KEYS[tsName] || tsName.toLowerCase();
;; The table is a cond (a JS object literal used as a static lookup IS a cond —
;; rule 16 arm (a): computation wearing a host API). The `|| tsName.toLowerCase()`
;; tail keeps ONE interop read: this module's string vocabulary
;; (`__vs-strLen` / `__vs-substr` 2-arg / `__vs-strConcat3` / `__vs-strStartsWith`)
;; carries no char-code reader, so a native ASCII lower-case needs a
;; `__vs-strLower`-class row from whoever owns the string family. The spelling is
;; the corpus's own (`reader.vs:347`, `:472`), and the site is named in this
;; lane's ledger row as a `toLowerCase` site for that owner — not hidden.
(defn vs--js-type-key [ts-name]
  (cond
    (= ts-name "String")   "string"
    (= ts-name "Number")   "number"
    (= ts-name "Boolean")  "boolean"
    (= ts-name "Function") "function"
    (= ts-name "Object")   "object"
    (= ts-name "Array")    "array"
    (= ts-name "Symbol")   "symbol"
    (= ts-name "BigInt")   "bigint"
    :else (.toLowerCase ts-name)))


;; ---- end wave-8 lane A2 ----
