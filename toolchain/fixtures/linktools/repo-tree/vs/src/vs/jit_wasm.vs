;; jit_wasm.vs — Plan #27 WASM-emission target: the IR→wasm emitters.
;;
;; STRATUM (CLAUDE.md rule 13): src/vs/jit_wasm.vs — host-side lang-impl,
;; ns vs.jit-wasm. Sibling to src/vs/jit.vs (the JS-text emitter) and
;; src/vs/jit/wasm_builder.vs (the byte substrate). Name this layer in
;; every commit subject.
;;
;; ROLE — the WASM analog of jit.vs's emit-* family. When VS_JIT_TARGET
;; =wasm, jit.js routes emitNode per IR type into the SECOND harvest
;; table (_vsJitWasmDispatch) to these emit-wat-* defns, passing a
;; WasmBuf module builder as `rope`. They write wasm bytes through the
;; wasm_builder.vs primitives (called by qualified $ns symbol) and read
;; the IR node through purpose-built __vs-w-* bridges (jit.js owns the
;; IR-accessor + intrinsic-op-map logic, exactly as jit.vs reads IR
;; through __vs-j* bridges). Children recurse via (__vs-w-emit-node mb
;; child) → emitNode's wasm branch → this table. An unsupported shape
;; calls (__vs-w-gap) which THROWS the per-form :wasm-gap sentinel;
;; jitEval catches it and falls back to the JS-emission path. There is
;; NO per-node JS fallback (you can't splice JS text into a wasm module
;; — design §3, the fallback-granularity flip).
;;
;; LANE-0 SCOPE: the §3 ABI-free i32 slice — IRLiteral{int,true,false},
;; IRIf, IRCall{i32 binary intrinsic}. W27-1/3/5/7 expand each emit-wat-*
;; with the full shape coverage (their regions below). module-for frames
;; the import-free ()→i32 acceptance module.
;;
;; GATE: execution parity, never byte-equality (design §6). Same source →
;; same VALUE under js-arm jitEval vs wasm-arm jitEval, both legs
;; explicit, under Node WebAssembly + hostless wasmtime.

(ns vs.jit-wasm)

(declare w1-emit-interned)              ;; slice-strings: string/keyword slab-intern leaf

;; ── WP-0 (P25) spine node-accessors — pure .vs over the bare-mirrored kernel
;; reads (irGet/irNth/irCount). Same-name defns SHADOW the deleted __vs_* JS
;; registrations: every call site below is unchanged; the JS-text (AOT) leg
;; resolves the local defn (callable-slab-hit / localFnCache precedes the
;; munged-registration lookup), and the wasm leg still grounds through the
;; cn-keyed native arms (w5-value-mt / w5-emit-call match on the callee NAME
;; before member resolution) — i32.load speed preserved. Field slots per
;; kernel_native_coll.js NODE_SHAPES. See the P25 lane doc, WP-0 section.
(defn call-arg [node i] (__vs-irNth (__vs-irGet node "args") i))
(defn ir-call-argc [node] (let [a (__vs-irGet node "args")] (if (nil? a) 0 (ir-count a))))
(defn ir-body [node] (__vs-irGet node "body"))
(defn forms-count [node] (let [f (__vs-irGet node "forms")] (if (nil? f) 0 (ir-count f))))
(defn forms-nth [node i] (__vs-irNth (__vs-irGet node "forms") i))
(defn param-count [node] (let [p (__vs-irGet node "params")] (if (nil? p) 0 (ir-count p))))
(defn ir-if-test [node] (__vs-irGet node "test"))
(defn ir-if-then [node] (__vs-irGet node "then"))
(defn ir-if-else [node] (__vs-irGet node "else"))
(defn ir-lit-int [node] (__vs-irGet node "value"))
(defn ir-lit-kind [node] (__vs-irGet node "kind"))
;; State-heavy / host-primitive spine names ride rule-6 exact-body bare
;; mirrors (jit_host.js wasm-wire block): w5-expr-mt (memoized W27-7
;; inference driver + _w7Project), w5-call-name (intern-module CORE_NAMES
;; state — rule 11). Their `__vs_w5-*` spelling cannot ride the $ns
;; `__vs-`→bare strip (the strip only fires for `__vs-`), so these same-name
;; delegates forward to camelCase kebab names — camelCase because
;; `__vs-w5-expr-mt` and `expr-machine-type` munge to the SAME key (a
;; same-munge delegate would resolve to itself and recurse).
(declare w13-expr-mt)                   ;; unit 13: the native numeric-type read (defined with its projection at the end of this file)
(defn expr-machine-type [node env-vec] (w13-expr-mt node env-vec))   ;; was the __vs-w5ExprMt host bridge (the cut's $w5mt answers -1)
(defn call-core-name [node]
  (if (-slab-leg?) (-u5-core-name node) (__vs-w5CallName node)))   ;; E9 r6 unit 5
;; ── WP-0 mb-scratch pilot (the WP-5a/5b pattern): the wu_mark ⇐ / wu_flag ⇒
;; state pair over mb._uniCall. The state stays mb-resident (a host WasmBuf
;; field — census: NO mark/read pair has any wasm-leg consumer; the wire
;; namespaces execute only as AOT JS), and the ACCESS migrates to .vs
;; host-interop accessor defns. No bridge, no mirror, no representation
;; migration required. Pairs convert ATOMICALLY (setter + reader together).
(defn -wbh-wu-mark [mb] (set! (.-_uniCall mb) true) nil)   ;; JS leg: the host WasmBuf field (gaps the wasm emitter; dies with the leg)
(defn uni-mark [mb] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 43 true) (-wbh-wu-mark mb)) nil)   ;; E9 r4: 'WBUF' slot 43
(defn uni-flag [mb] (if (.-_uniCall mb) true false))
;; ── WP-3 (P25) uni-arm interned-offset seams — pure .vs over the wire-block
;; wasmInternStr vocab mirror (the emit-time STRING_LEAF interner; -1 when no
;; slab is wired / over knc's cap, exactly the JS seam bodies' contract). The
;; kebab call `(__vs-wasmInternStr s)` resolves through the `__vs-`→bare strip
;; to runtime.wasmInternStr (live-runtime collision probe run per the
;; collation-29 mandate). Same-name defns SHADOW the deleted __vs_wu_*
;; registrations; every call site below is unchanged.
(defn uni-nsctx-abs-off [] (__vs-wasmInternStr "__vs-nsctxAbs"))
(defn uni-eq-off [] (__vs-wasmInternStr "="))
(defn uni-neq-off [] (__vs-wasmInternStr "not="))
(defn uni-set-off [] (__vs-wasmInternStr "set"))
(defn uni-zipmap-off [] (__vs-wasmInternStr "zipmap"))
;; WP-3: post-recognition operand reads (WP-0 w-call-arg style). Reached ONLY
;; behind their recognizer guards (w6-emit-interop's wu-reduce-kind arm /
;; w5-emit-uni-call's wu-arrmap-kind arm), which verified args exists with
;; count 2 — the deleted JS bodies' defensive try was unreachable there.
(defn uni-reduce-init [node] (__vs-irNth (-ir-args node) 1))   ;; the (.reduce …) IRInterop node: args @+36 — -ir-args, never the +28 fold
(defn uni-arrmap-arr [node] (__vs-irNth (__vs-irGet node "args") 0))

;; ── WP-6 (P25) w6 try/catch/interop/new tail readers — same-name pure .vs
;; shadow defns over the WP-0 substrate (irGet/irNth/irCount), zero call-site
;; edits. IRThrow{expr} / IRTry{body,catches,finally} / IRCatch{bindSlot,body}
;; (ir.js:265,283-284) and IRInterop{kind,target,args,nameId} / IRNew{classId,
;; args}. The try/catch call sites are UNDERSCORE-spelled (`__vs_w6-…`) and the
;; interop/new sites KEBAB (`__vs-w6-…`); each defn matches its call site's
;; spelling EXACTLY (same-name defns need no `__vs-`→bare strip, so the mixed
;; spelling is irrelevant to resolution). The cn-keyed native arms (w5-value-mt
;; / w6-emit-*) keep the wasm leg at i32.load speed — this completes the arms
;; already live for w6_try_body / w6_interop_kind (census task 5). The three
;; host-vocabulary readers (name-off / class-off / interop-target-is-runtime)
;; ride rule-6 exact-body bare mirrors (jit_host.js wire block: unintern /
;; getTypeName / _wasmInternString are absent from the fresh wire runtime),
;; reached via the `__vs-`→bare strip on their kebab call sites.
(defn ir-throw-expr [node] (__vs-irGet node "expr"))
(defn ir-try-body [node] (__vs-irGet node "body"))
(defn try-catches [node] (__vs-irGet node "catches"))
(defn try-finally [node] (__vs-irGet node "finally"))
(defn catch-count [node] (let [c (__vs-irGet node "catches")] (if (nil? c) 0 (ir-count c))))
(defn catch-nth [node i] (__vs-irNth (__vs-irGet node "catches") i))
(defn ir-catch-bind-slot [cnode] (__vs-irGet cnode "bindSlot"))
(defn catch-body [cnode] (__vs-irGet cnode "body"))
(defn ir-interop-kind [node] (__vs-irGet node "kind"))
(defn ir-interop-target [node] (__vs-irGet node "target"))
;; -ir-args — the typekey-dispatched `args` read (IRCall/IRJsStar/IRNew slot 1 @+28 · IRRecur slot 0 @+24 ·
;; IRInterop slot 3 @+36), spelled WITHOUT `__vs-irGet` on purpose. MEASURED 2026-09-25 (the generator's U3, the
;; first pair to RUN this file's members as wasm): w5-emit-irget's caller-trust fold grounds every
;; `(__vs-irGet x "args")` in a host/UNI-frame body to `i32.load offset=28` — IRCall's slot — so the shipped
;; `interop-argc` (func[1408] of the 2026-09-25 cut) read an IRInterop's TARGET as its args list
;; (count 0) and every `(.m x a …)` in the corpus emitted as h.c0 + the name (`TRIP!startsWith` from the new
;; reader's vs-read-number). The fold's "args" row is gone below (-u5-irget-field-for), which fixes the
;; spelling from the NEXT generation on; this helper fixes it in the generation the shipped pair emits
;; (its emitter still folds), so every IRInterop / IRRecur receiver reads through it. Same body as
;; `__vs-irGet`'s slab arm.
(defn -ir-args [n] (if (-ir-node-block? n) (-ir-slab-get n "args") nil))
(defn interop-argc [node] (let [a (-ir-args node)] (if (nil? a) 0 (ir-count a))))
(defn interop-arg [node i] (__vs-irNth (-ir-args node) i))
(defn new-argc [node] (let [a (__vs-irGet node "args")] (if (nil? a) 0 (ir-count a))))
(defn new-arg [node i] (__vs-irNth (__vs-irGet node "args") i))
;; ── WP-5b (P25): base/scratch/frame/abi/self mb-scratch state — the WP-0
;; mb-scratch pattern (wu-mark/wu-flag pilot above), pairs ATOMIC, scalar
;; fields only per WP-2's Map/Set correction (every field below is an
;; int/bool WasmBuf scalar). Same-name defns SHADOW the deleted jit_host.js
;; registrations; call sites (unqualified here, ns-qualified from
;; runtime_abi.vs's *-module-for framers) are unchanged. Readers mirror each
;; deleted JS body's default EXACTLY (typeof-number guard → nil? guard;
;; `|| 0` → truthy-else-0; `!!` → if-true-false); setters take int args at
;; every call site so the JS `| 0` is a no-op. The two non-scalar readers of
;; this package (w-whp-call-leaf: node read over irGet/getTypeName/unintern/
;; _wasmInternString + the _WHP_CORE_LEAF Set; wu-self-name-off: _selfName
;; string + _funcEnv Map reverse-iteration + _wasmInternString) stay
;; host-side as rule-6 exact-body bare mirrors (probed clean), reached via
;; the $ns `__vs-`→bare strip.
;; _hostAbi flag pair (whost/wext/wic framers ⇐ / w5-emit-typed interop arms ⇒)
(defn -wbh-w6-mark-host-abi [mb] (set! (.-_hostAbi mb) true) nil)   ;; JS leg: the host WasmBuf field (gaps the wasm emitter; dies with the leg)
(defn mark-host-abi [mb] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 18 true) (-wbh-w6-mark-host-abi mb)) nil)   ;; E9 r4: 'WBUF' slot 18
(defn host-abi [mb] (if (.-_hostAbi mb) true false))
;; _hostCallAbi flag pair (wext framers ⇐ / external-call + coerce arms ⇒)
(defn -wbh-w6-mark-host-call-abi [mb] (set! (.-_hostCallAbi mb) true) nil)   ;; JS leg: the host WasmBuf field (gaps the wasm emitter; dies with the leg)
(defn mark-host-call-abi [mb] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 19 true) (-wbh-w6-mark-host-call-abi mb)) nil)   ;; E9 r4: 'WBUF' slot 19
(defn host-call-abi [mb] (if (.-_hostCallAbi mb) true false))
;; _recurCounterFrame flag pair
(defn -wbh-w6-mark-recur-counter [mb] (set! (.-_recurCounterFrame mb) true) nil)   ;; JS leg: the host WasmBuf field (gaps the wasm emitter; dies with the leg)
(defn mark-recur-counter [mb] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 31 true) (-wbh-w6-mark-recur-counter mb)) nil)   ;; E9 r4: 'WBUF' slot 31
(defn recur-counter [mb] (if (.-_recurCounterFrame mb) true false))
;; _selfFuncidx (int, default 0) — setter w6-mark-self-funcidx; readers
;; w-self-funcidx here + the host-framer-written _selfSlot via wu-self-slot
(defn -wbh-w6-mark-self-funcidx [mb idx] (set! (.-_selfFuncidx mb) idx) nil)   ;; JS leg: the host WasmBuf field (gaps the wasm emitter; dies with the leg)
(defn mark-self-funcidx [mb idx] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 35 idx) (-wbh-w6-mark-self-funcidx mb idx)) nil)   ;; E9 r4: 'WBUF' slot 35
(defn self-funcidx [mb] (if (nil? (.-_selfFuncidx mb)) 0 (.-_selfFuncidx mb)))
(defn uni-self-slot [mb] (if (nil? (.-_selfSlot mb)) 0 (.-_selfSlot mb)))
;; _scanBase (int, default 0) / _scanActive (bool) pairs — the ns-scan arms
(defn -wbh-w-mark-scan-base [mb base] (set! (.-_scanBase mb) base) nil)   ;; JS leg: the host WasmBuf field (gaps the wasm emitter; dies with the leg)
(defn mark-scan-base [mb base] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 34 base) (-wbh-w-mark-scan-base mb base)) nil)   ;; E9 r4: 'WBUF' slot 34
(defn scan-base [mb] (if (nil? (.-_scanBase mb)) 0 (.-_scanBase mb)))
(defn -wbh-w-mark-scan-active [mb b] (set! (.-_scanActive mb) (if b true false)) nil)   ;; JS leg: the host WasmBuf field (gaps the wasm emitter; dies with the leg)
(defn mark-scan-active [mb b] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 33 (if b true nil)) (-wbh-w-mark-scan-active mb b)) nil)   ;; E9 r4: 'WBUF' slot 33
(defn scan-active [mb] (if (.-_scanActive mb) true false))
;; _numboxScratch (int, default -1) pair — the numbox f64 scratch local index
(defn -wbh-w-mark-numbox-scratch [mb idx] (set! (.-_numboxScratch mb) idx) nil)   ;; JS leg: the host WasmBuf field (gaps the wasm emitter; dies with the leg)
(defn mark-numbox-scratch [mb idx] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 25 idx) (-wbh-w-mark-numbox-scratch mb idx)) nil)   ;; E9 r4: 'WBUF' slot 25
(defn numbox-scratch [mb] (if (nil? (.-_numboxScratch mb)) -1 (.-_numboxScratch mb)))
;; _refslotNilNorm (bool, default FALSE) pair — THE b12-gen20 FENCE, now ARMED.
;; Arms w5-anode-push-ref-n's nil→0 normalization for nullable 'ref' NODE slots
;; (see that fn for the defect and the design). ARMED 2026-08-12 (wall-3
;; re-bake lane): both framers call the mark side beside their
;; wuni-mark-numbox-scratch lines (jit/runtime_abi.vs), exactly the one-line
;; arming this comment always specified for "whoever runs the un-walled
;; build". Consumers: IRDef.meta (b12-gen20) and ANODE_TRY.finally (census
;; §7.13 wall 3 — a nil fin crossed as the canonical NIL block address and
;; decoded as a truthy shape-less {op:null} view on the vs.ir leg). The
;; normalizer's semantics are pinned by execution in
;; test/v_ir_refslot_nil_pusher_test.mjs stage B; the end-to-end gate is the
;; post-bake catch acceptance (anode-catch-emit-fix.md §7).
(defn -wbh-w-mark-refslot-nilnorm [mb b] (set! (.-_refslotNilNorm mb) (if b true false)) nil)   ;; JS leg: the host WasmBuf field (gaps the wasm emitter; dies with the leg)
(defn mark-refslot-nilnorm [mb b] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 32 (if b true nil)) (-wbh-w-mark-refslot-nilnorm mb b)) nil)   ;; E9 r4: 'WBUF' slot 32
(defn refslot-nilnorm [mb] (if (.-_refslotNilNorm mb) true false))
;; _whpFrame setter (its reader is the rule-6-mirrored w-whp-call-leaf above)
(defn -wbh-w-mark-whp-frame [mb] (set! (.-_whpFrame mb) true) nil)   ;; JS leg: the host WasmBuf field (gaps the wasm emitter; dies with the leg)
(defn mark-whp-frame [mb] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 48 true) (-wbh-w-mark-whp-frame mb)) nil)   ;; E9 r4: 'WBUF' slot 48
;; _collBase (int, `|| 0` default) pair — coll-ABI funcidx base
(defn coll-base [mb] (if (.-_collBase mb) (.-_collBase mb) 0))
(defn -wbh-w-set-coll-base [mb b] (set! (.-_collBase mb) b) nil)   ;; JS leg: the host WasmBuf field (gaps the wasm emitter; dies with the leg)
(defn set-coll-base [mb b] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 9 b) (-wbh-w-set-coll-base mb b)) nil)   ;; E9 r4: 'WBUF' slot 9
;; _readerBase (int, default -1) pair — kernel-reader funcidx base
(defn reader-base [mb] (if (nil? (.-_readerBase mb)) -1 (.-_readerBase mb)))
(defn -wbh-w-set-reader-base [mb b] (set! (.-_readerBase mb) b) nil)   ;; JS leg: the host WasmBuf field (gaps the wasm emitter; dies with the leg)
(defn set-reader-base [mb b] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 29 b) (-wbh-w-set-reader-base mb b)) nil)   ;; E9 r4: 'WBUF' slot 29
;; _applyArrFi (int, default -1) pair — the applyArr spread-call funcidx
(defn applyarr-fi [mb] (if (nil? (.-_applyArrFi mb)) -1 (.-_applyArrFi mb)))
(defn -wbh-w-set-applyarr-fi [mb fi] (set! (.-_applyArrFi mb) fi) nil)   ;; JS leg: the host WasmBuf field (gaps the wasm emitter; dies with the leg)
(defn set-applyarr-fi [mb fi] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 3 fi) (-wbh-w-set-applyarr-fi mb fi)) nil)   ;; E9 r4: 'WBUF' slot 3
;; _defStoreFuncIdx (int, default -1) pair — emit-wat-def's def_store target
(defn def-store-funcidx [mb] (if (nil? (.-_defStoreFuncIdx mb)) -1 (.-_defStoreFuncIdx mb)))
(defn -wbh-w-set-def-store-funcidx [mb idx] (set! (.-_defStoreFuncIdx mb) idx) nil)   ;; JS leg: the host WasmBuf field (gaps the wasm emitter; dies with the leg)
(defn set-def-store-funcidx [mb idx] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 12 idx) (-wbh-w-set-def-store-funcidx mb idx)) nil)   ;; E9 r4: 'WBUF' slot 12
;; _kernelFrame / _applyBase — WRITTEN by the jit_host.js w5k framer routing
;; (not by any bridge); read-only accessors here (defaults false / 0)
(defn kernel-frame [mb] (if (.-_kernelFrame mb) true false))
(defn apply-base [mb] (if (nil? (.-_applyBase mb)) 0 (.-_applyBase mb)))

;; ── WP-1 (P25): megazone node/emission readers — same-name pure .vs
;; shadow defns over the WP-0 substrate (pattern (a), zero call-site
;; edits). Node-field one-liners ride the bare-mirrored __vs-irGet/
;; __vs-irNth/ir-count; type gates ride __vs-w-type-key (the WP-0
;; rule-6 mirror) with the same NODE type-key constants the emit arms
;; use (0x4e4c4f43 IRLocal); mb-env reads ride the wu-pilot host-interop
;; idiom (.-_field mb / Map .has/.get). Spellings match each call site
;; EXACTLY (`__vs_w2-*` / `__vs_w5-*` cannot ride the `__vs-`→bare strip
;; — same-name defns need no strip).
(defn ir-local-slot [node] (__vs-irGet node "slot"))
(defn ir-vec-count [node] (ir-count (__vs-irGet node "items")))
(defn vec-item [node i] (__vs-irNth (__vs-irGet node "items") i))
(defn map-count [node] (ir-count (__vs-irGet node "keys")))
(defn map-key [node i] (__vs-irNth (__vs-irGet node "keys") i))
(defn map-val [node i] (__vs-irNth (__vs-irGet node "vals") i))
(defn ir-set-count [node] (ir-count (__vs-irGet node "items")))
(defn set-item [node i] (__vs-irNth (__vs-irGet node "items") i))
(defn nbinds [node] (let [b (__vs-irGet node "bindings")] (if (nil? b) 0 (bit-shift-right (ir-count b) 1))))
(defn ir-bind-slot [node i] (__vs-irGet (__vs-irNth (__vs-irGet node "bindings") (* 2 i)) "slot"))
(defn bind-init [node i] (__vs-irNth (__vs-irGet node "bindings") (+ (* 2 i) 1)))
(defn __vs-w-setbang-target [node] (__vs-irGet node "target"))
(defn __vs-w-setbang-val [node] (__vs-irGet node "val"))
(defn def-name-id [node] (__vs-irGet node "nameId"))
(defn def-init [node] (__vs-irGet node "init"))
(defn letfn-count [node] (let [b (__vs-irGet node "bindings")] (if (nil? b) 0 (bit-shift-right (ir-count b) 1))))
(defn letfn-slot [node i] (__vs-irGet (__vs-irNth (__vs-irGet node "bindings") (* 2 i)) "slot"))
(defn letfn-fn [node i] (__vs-irNth (__vs-irGet node "bindings") (+ (* 2 i) 1)))
(defn __vs-w-call-fn [node] (__vs-irGet node "fn"))
(defn call-fn-node [node] (__vs-irGet node "fn"))
;; self-slot of a DIRECT self-call: callee is an IRLocal with a NEGATIVE
;; slot (the analyzer's fn self-slot stamp); 0 = the safe sentinel.
(defn call-self-slot [node]
  (let [f (__vs-irGet node "fn")]
    (if (= (__vs-w-type-key f) 0x4e4c4f43)
      (let [slot (__vs-irGet f "slot")]
        (if (< slot 0) slot 0))
      0)))
;; is the callee a fn VALUE (IRLocal, slot >= 0)? negative slot = self-ref.
(defn callee-is-value [node]
  (let [f (__vs-irGet node "fn")]
    (if (= (__vs-w-type-key f) 0x4e4c4f43)
      (if (>= (__vs-irGet f "slot") 0) true false)
      false)))
;; mb-env reads (INERT when the field is absent on mb — mirror each JS
;; default exactly: -1 / 0 / slot-passthrough).
;; slot tables are null-proto dicts since the jit_host js/Map port
;;
;; WAVE 8 LANE Ij UNIT 3 — the six `js/Object.hasOwn` key-present tests are
;; `(nil? (aget d k))` now. `js/Object.hasOwn` is COMPUTATION over the rep
;; (brief §3-Ij unit 5 says so in as many words), not a host call.
;; WAVE 9 LANE E9 (E9-4, the rep): `_slotFnEnv` / `_arityType` / `_slotRemap`
;; are VS MAPS (int slot → int) and `_funcrefParamSlots` is a VS SET — the
;; same-name native writers at the end of this file mint them with `{}` /
;; `#{}` and write with `assoc` / `conj`; the `js/Object.create nil` dicts and
;; the `js/Set.` (pile A, jit_host.vs:1622-1641) are gone. EVERY writer still
;; stores `(bit-or x 0)`, so an absent key reads nil ⇒ the default, and a
;; present key reads its int32 ⇒ the same `bit-or` as before. The readers
;; below read the map (`get` / `contains?`); :1624 / :1699-class field nulls
;; are caught by the `(and r …)` / `(if e …)` guards as before.
(defn windex [mb slot]
  (if (.-_wbSlab mb)
    (vs.jit.wasm-builder/wasm-buffer-map-get-or (.-_slotRemap mb) slot slot)   ;; E9 r4: the 'WBMP' rep
    (let [r (.-_slotRemap mb)]
      (if (and r (not (nil? (get r slot)))) (bit-or (get r slot) 0) slot))))
(defn arity-typeidx [mb argc]
  (if (.-_wbSlab mb)
    (vs.jit.wasm-builder/wasm-buffer-map-get-or (.-_arityType mb) argc -1)
    (let [t (.-_arityType mb)]
      (if (and t (not (nil? (get t argc)))) (bit-or (get t argc) 0) -1))))
(defn __vs-w-symref-const-mt [mb node]
  (let [e (.-_constEnv mb)]
    (if (and e (.has e (__vs-irGet node "internId"))) 0x7f -1)))
(defn __vs-w-symref-const-i32 [mb node]
  (let [e (.-_constEnv mb)]
    (bit-or (if e (.get e (__vs-irGet node "internId")) 0) 0)))
(defn __vs-w-symref-fnidx [mb node]
  (let [e (.-_fnTableEnv mb)]
    (if e
      (let [id (__vs-irGet node "internId")]
        (if (.has e id) (bit-or (.get e id) 0) -1))
      -1)))
(defn local-fnidx [mb node]
  (if (.-_wbSlab mb)
    (vs.jit.wasm-builder/wasm-buffer-map-get-or (.-_slotFnEnv mb) (__vs-irGet node "slot") -1)
    (let [e (.-_slotFnEnv mb)]
      (if e
        (let [slot (__vs-irGet node "slot")]
          (if (not (nil? (get e slot))) (bit-or (get e slot) 0) -1))
        -1))))
(defn local-windex [mb node]
  (let [slot (__vs-irGet node "slot")
        r (.-_slotRemap mb)]
    (if (.-_wbSlab mb)
      (vs.jit.wasm-builder/wasm-buffer-map-get-or r slot slot)   ;; E9 r4: the 'WBMP' rep
      (if (and r (not (nil? (get r slot)))) (bit-or (get r slot) 0) slot))))
(defn call-indirect-idx [mb node]
  (let [f (__vs-irGet node "fn")]
    (if (= (__vs-w-type-key f) 0x4e4c4f43)
      (let [slot (__vs-irGet f "slot")]
        (if (.-_wbSlab mb)
          (let [v (vs.jit.wasm-builder/wasm-buffer-map-get-or (.-_slotFnEnv mb) slot -1)]   ;; E9 r4: the 'WBMP' / 'WBST' reps
            (if (>= v 0) v (if (vs.jit.wasm-builder/wasm-buffer-set-has (.-_funcrefParamSlots mb) slot) -2 -1)))
          (let [e (.-_slotFnEnv mb)]
            (if (and e (not (nil? (get e slot))))
              (bit-or (get e slot) 0)
              (let [fp (.-_funcrefParamSlots mb)]
                (if (and fp (contains? fp slot)) -2 -1))))))
      -1)))
(defn call-callee-slot [mb node]
  (let [f (__vs-irGet node "fn")]
    (if (= (__vs-w-type-key f) 0x4e4c4f43)
      (let [slot (__vs-irGet f "slot")
            r (.-_slotRemap mb)]
        (if (.-_wbSlab mb)
          (vs.jit.wasm-builder/wasm-buffer-map-get-or r slot slot)   ;; E9 r4: the 'WBMP' rep
          (if (and r (not (nil? (get r slot)))) (bit-or (get r slot) 0) slot)))
      0)))

;; ── WP-2 (P25): fn-prologue / closure-env / multi-arity reads + mb-env
;; state. Same-name pure-.vs shadow defns (node reads, WP-0 substrate a)
;; and mb-scratch host-interop accessors (WP-0 substrate b — the JS Map/Set
;; representation stays mb-resident; only ACCESS migrates to .vs). Bodies are
;; byte-faithful ports of the deleted jit_host.js registrations. Reads use the
;; proven jit.vs walk vocabulary (getTypeName / irFieldCount / irFieldChild /
;; isVecRef, cf. contains-recur/j-closed-count). selfSlot/variadic are the flat
;; slab i32 fields (jit.vs emit-fn reads them flat @+36/+40); closedOver rides
;; meta (get meta "closedOver", = V.get the JS bridge used). ──────────────────

;; -- w4 node/meta reads --
(defn ir-params-nil? [node] (nil? (__vs-irGet node "params")))
(defn __vs-w4-param-slot [node i]
  (__vs-irGet (__vs-irNth (__vs-irGet node "params") i) "slot"))
(defn ir-variadic? [node] (= 1 (__vs-irGet node "variadic")))
(defn ir-self-slot [node]
  (let [s (__vs-irGet node "selfSlot")] (if (nil? s) 0 s)))

;; WP-2 (P25), SUPERSEDED IN PART by wave 7 lane I (2026-09-09) — read the
;; end-of-file `wave-7 lane I` block, not this paragraph, for four of these six.
;; WP-2's reason for keeping them host-side was that "their walks need isRef /
;; getTypeName / irField* vocab that the wire runtime doesn't carry". That was
;; true of the GENERIC walk, which asked (irTypes)[typeName].fields for a node's
;; ref fields and then probed irIsSeq per field. Both reads are unnecessary: the
;; field set is static per node type and so is each ref field's arity, so lane I
;; put the table in this file (w7i-node-refs / w7i-seq-refs) and the four walks
;; over it. NATIVE HERE NOW: w4_contains_recur · w4_body_has_coll ·
;; w4_body_uses_self_slot · w4_body_has_value_self_ref.
;; STILL host-side, and each for a NAMED reason, not for this paragraph's:
;;   w4_closed_count      — needs a genuine isRef (lane K's twin), because
;;                          meta.closedOver has two live reps and the raw JS
;;                          capture array must read 0. MEASURED: the jit-wasm
;;                          runtime carries no `isRef` row.
;;   w4_self_call_arity_ok — a 290-line arity walk, not yet ported.
;; WP-2 (P25): the mb fn-env state (w_mb_* setters, w_multi_maxarity,
;; w_func_multimax) are rule-6 exact-body bare mirrors in jit_host.js (wire
;; block). Native JS Map/Set state is unconstructible in .vs — emit-new routes
;; (new js/Map) → $.slabMap() (a slab-backed persistent map), which breaks
;; in-place mutation and WP-1's native-Map readers; the JS bodies stay host-side.

;; ── WP-5a (P25): funcidx marker state pairs — the WP-0 mb-scratch pattern
;; (wu-mark/wu-flag pilot), pair by pair. ALL fields are SCALAR (per-module-
;; build funcidx ints + three booleans) — the WP-2 Map/Set exclusion hits
;; none. State stays mb-resident (host WasmBuf fields); only ACCESS migrates.
;; Readers mirror each deleted JS body's default/coercion EXACTLY:
;; |0-on-read for eq/wcall/mkclo only; boxnil/boxbool default 23/24 (the wext
;; fixed funcidxs, NOT -1); boolbox-abi has NO mb guard (JS `!!mb._boolBox`);
;; w-mark-eq-frame is the only guarded setter (JS `if (mb)`). The four
;; setters here (boolbox/boxfi/eq-frame/str-frame) have ns-QUALIFIED-only
;; call forms (`vs.jit-wasm/…` in runtime_abi.vs) — they resolve to THIS
;; namespace's copies; the 14 unqualified-called setters live in
;; runtime_abi.vs. Vocabulary is wire-proven only (if/nil?/and/bit-or/set!).
(defn mkclo-fi [mb]
  (if mb (if (nil? (.-_mkcloFi mb)) -1 (bit-or (.-_mkcloFi mb) 0)) -1))
(defn wcall-fi [mb]
  (if mb (if (nil? (.-_wcallFi mb)) -1 (bit-or (.-_wcallFi mb) 0)) -1))
(defn eq-funcidx [mb]
  (if mb (if (nil? (.-_eqFuncidx mb)) -1 (bit-or (.-_eqFuncidx mb) 0)) -1))
(defn objmodel-arm-fi [mb]
  (if mb (if (nil? (.-_objmodelArmFi mb)) -1 (.-_objmodelArmFi mb)) -1))
(defn corename-fi [mb]
  (if mb (if (nil? (.-_coreNameFi mb)) -1 (.-_coreNameFi mb)) -1))
(defn slabform-fi [mb]
  (if mb (if (nil? (.-_slabFormFi mb)) -1 (.-_slabFormFi mb)) -1))
(defn unintern-fi [mb]
  (if mb (if (nil? (.-_uninternFi mb)) -1 (.-_uninternFi mb)) -1))
(defn symslice-fi [mb]
  (if mb (if (nil? (.-_symsliceFi mb)) -1 (.-_symsliceFi mb)) -1))
(defn anode-ctor-fi [mb]
  (if mb (if (nil? (.-_anodeCtorFi mb)) -1 (.-_anodeCtorFi mb)) -1))
(defn fn-ctor-fi [mb]
  (if mb (if (nil? (.-_fnCtorFi mb)) -1 (.-_fnCtorFi mb)) -1))
(defn reader-ctor-fi [mb]
  (if mb (if (nil? (.-_readerCtorFi mb)) -1 (.-_readerCtorFi mb)) -1))
(defn str-fi [mb]
  (if mb (if (nil? (.-_strFi mb)) -1 (.-_strFi mb)) -1))
(defn str-frame [mb]
  (if (and mb (.-_strFrame mb)) true false))
(defn uni-r1-fi [mb]
  (if mb (if (nil? (.-_r1Fi mb)) -1 (.-_r1Fi mb)) -1))
(defn uni-mcn-fi [mb]
  (if mb (if (nil? (.-_mcnFi mb)) -1 (.-_mcnFi mb)) -1))
(defn uni-predcall-fi [mb]
  (if mb (if (nil? (.-_pcFi mb)) -1 (.-_pcFi mb)) -1))
(defn boxnil-fi [mb]
  (if mb (if (nil? (.-_boxNilFi mb)) 23 (.-_boxNilFi mb)) 23))
(defn boxbool-fi [mb]
  (if mb (if (nil? (.-_boxBoolFi mb)) 24 (.-_boxBoolFi mb)) 24))
(defn boolbox-abi [mb]
  (if (.-_boolBox mb) true false))
(defn -wbh-w6-mark-boolbox [mb] (set! (.-_boolBox mb) true) nil)   ;; JS leg: the host WasmBuf field (gaps the wasm emitter; dies with the leg)
(defn mark-boolbox [mb] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 6 true) (-wbh-w6-mark-boolbox mb)) nil)   ;; E9 r4: 'WBUF' slot 6
(defn -wbh-w6-mark-boxfi [mb nilfi boolfi]   ;; JS leg (host fields; dies with the leg)
  (set! (.-_boxNilFi mb) (bit-or nilfi 0))
  (set! (.-_boxBoolFi mb) (bit-or boolfi 0))
  nil)
(defn mark-boxfi [mb nilfi boolfi]
  (if (.-_wbSlab mb)
    (do (__vs-frameSetSlotOff mb 8 (bit-or nilfi 0))      ;; E9 r4: 'WBUF' _boxNilFi
        (__vs-frameSetSlotOff mb 7 (bit-or boolfi 0)))    ;;        _boxBoolFi
    (-wbh-w6-mark-boxfi mb nilfi boolfi))
  nil)
(defn -wbh-w-mark-eq-frame [mb fx] (when mb (set! (.-_eqFuncidx mb) (bit-or fx 0))) nil)   ;; JS leg
(defn mark-eq-frame [mb fx]
  (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 13 (bit-or fx 0)) (-wbh-w-mark-eq-frame mb fx))   ;; E9 r4: 'WBUF' _eqFuncidx
  nil)
(defn -wbh-w-mark-str-frame [mb] (set! (.-_strFrame mb) true) nil)   ;; JS leg: the host WasmBuf field (gaps the wasm emitter; dies with the leg)
(defn mark-str-frame [mb] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 41 true) (-wbh-w-mark-str-frame mb)) nil)   ;; E9 r4: 'WBUF' slot 41

;; ── emit-wat-literal → IRLiteral ─────────────────────────────────────
;; W27-1 OWNS this (Lane-0's i32/bool version was §3 scaffolding). All
;; LIT_* kinds (ir.js:309-318):
;;   0 LIT_INT · 1 LIT_NULL · 2 LIT_TRUE · 3 LIT_FALSE · 4 LIT_STRING
;;   5 LIT_KW  · 6 LIT_FLOAT · 7 LIT_REGEX · 8 LIT_NUMSTR · 9 LIT_BIGINT
;; The raw-i32/f64 scalars (int, nil, bool, float) emit directly; the
;; slab-resident scalars (string/kw/regex/numstr/bigint) GAP per-form
;; until the slab-interning bridge lands — gapped, never an invented
;; interning scheme (design §4, the §3 ABI-free slice).
;;   nil → i32 0: in the raw-i32 slice nil≡false≡0 are the falsy value
;;   (emit-wat-if branches on nonzero⇒then, so 0⇒else — Clojure-correct);
;;   the boxed rep that distinguishes nil from false/0 is slice-2+ (§4).
;;   float → f64.const via the builder's f64 surface (operator Q3). NB:
;;   module-for frames ()→i32 today, so a TOP-LEVEL float module is
;;   ill-typed (f64 body, i32 result) and falls back per-form (validate
;;   fail → JS arm, value-correct); the f64 result-type framing is the
;;   W27-7 dependency. This leaf emits the right bytes regardless, so it
;;   composes the moment W27-7 frames f64 results.
(defn emit-wat-literal [mb node pos]
  (let [kind (ir-lit-kind node)]
    (cond
      (= kind 0) (vs.jit.wasm-builder/i32-const-int mb (ir-lit-int node))    ;; LIT_INT (a leaf-like value split: wasm_builder.vs i32-const-int)
      (= kind 1) (vs.jit.wasm-builder/i32-const mb 0)                        ;; LIT_NULL → i32 0
      (= kind 2) (vs.jit.wasm-builder/i32-const mb 1)                        ;; LIT_TRUE
      (= kind 3) (vs.jit.wasm-builder/i32-const mb 0)                        ;; LIT_FALSE
      (= kind 4) (w1-emit-interned mb node)                                  ;; LIT_STRING (slice-strings intern)
      (= kind 5) (w1-emit-interned mb node)                                  ;; LIT_KW     (slice-strings intern)
      (= kind 6) (vs.jit.wasm-builder/f64-const mb (lit-float node)) ;; LIT_FLOAT
      :else      (__vs-w-gap)))            ;; regex/numstr/bigint → per-form JS
  :emitted)

;; w1-emit-interned (W27-1 / slice-strings) — a string or keyword literal is a
;; slab-resident VALUE (design §4 "Strings"): intern it at COMPILE TIME into
;; the kernel slab via the host bridge (__vs-w1-intern-str → knc.toVal,
;; DEDUPED so equal literals share one offset — comparable by offset) and
;; emit its STRING_LEAF block offset as an i32 const. The value decodes back
;; via knc.fromVal on return (jit.js _wasmDispatchVal). A keyword is the
;; ':'-prefixed string form (the JS arm's __vs_j1LitKw is unintern(value)),
;; so both ride one STRING_LEAF arm and value-parity the JS arm. Gaps (→ JS)
;; ONLY when no kernel slab is wired (-1 sentinel: the §3 hostless scalar
;; slice has no slab to intern into — never an invented in-module UTF-8 blob).
(defn w1-emit-interned [mb node]
  (let [off (-w1istr node)]
    (if (< off 0)
      (__vs-w-gap)
      (vs.jit.wasm-builder/i32-const mb off)))
  :emitted)

;; ── emit-wat-if → IRIf ───────────────────────────────────────────────
;; Stack-machine if/else with an i32 block result. test leaves an i32;
;; nonzero ⇒ then. (Clojure truthiness — $.truth_ — is the boxed slice;
;; the i32 slice tests boolean/int directly, matching _isBooleanExpr.)
(defn emit-wat-if [mb node pos]
  (__vs-w-emit-node mb (ir-if-test node))
  (vs.jit.wasm-builder/if-result-i32 mb)
  (__vs-w-emit-node mb (ir-if-then node))
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (__vs-w-emit-node mb (ir-if-else node))
  (vs.jit.wasm-builder/wasm-buffer-end mb)
  :emitted)

;; ── emit-wat-call → IRCall (W27-3 OWNS this) ─────────────────────────
;; The IRCall harvest entry. The Lane-0 binary-i32 slice (__vs-w-call-op)
;; was scaffolding; W27-3 owns the real call lowering and it lives in
;; REGION calls below. This entry just delegates to w3-emit-call with a fresh
;; (empty) value-env — the same shape emit-wat-do/-let/-loop use to enter
;; the control-region typed walk — and reports :emitted so emitNode does not gap. The
;; machine-type byte w3-emit-call returns is discarded here; the untyped
;; w5-module-for frame already derived the matching ()→i32 result type from
;; w5-value-mt for this same node (predicates / numeric =,not= all yield an
;; i32 0/1, so they compose with the i32 frame).
(declare w3-emit-call)
(defn emit-wat-call [mb node pos]
  (w3-emit-call mb node (w5-env-empty))
  :emitted)

;; ── module-for — frame the complete import-free module ───────────────
;; The acceptance entry: jit.js's tryJitEvalWasm calls this with a fresh
;; WasmBuf, then materializes mb→Uint8Array, instantiates, invokes $entry.
;;
;; W27-5 EXTENSION (locals + result framing). Lane-0 framed a fixed ()→i32
;; with ZERO locals — which is correct ONLY for a scalar-i32 root with no
;; let/loop. The control forms NEED (a) a function frame that declares the
;; let/loop locals (wasm locals are pre-declared in the code section, BEFORE
;; the body — the body walk cannot add them later) and (b) the right result
;; signature (a loop returning an f64 accumulator is ()→f64). So module-for
;; now delegates to w5-module-for (REGION control), which derives both from the
;; node via the W27-7 numeric inference + the control-region binding/loop analysis, and
;; stays BYTE-IDENTICAL to Lane-0 for a 0-local i32 root. Numeric-root scalar
;; forms are framed by W27-7's module-for-typed first (the typed-first seam);
;; module-for is the untyped path the control/do/loop forms reach.
(declare w5-module-for w3-call-intrinsic?)
;; ── the ROOT dispatch (wave 9 Act 2 / lane E9, 2026-09-18) ───────────────────
;; MEASURED on this box (the armed cut of 145116c56: `z-selfcompile-wasmtime --real`
;; plus a per-input replay of `_start compile` under wasmtime): the three REAL rows —
;; `(println (f 41))`, `(ns user) (defn f …) (println (f 41))`, `(println (+ 1 2))` —
;; all trip `TRIP!__vs-w-gap <- w3-emit-call <- emit-wat-call <- __vs-w-emit-node <-
;; w5-module-for <- module-for <- _start`, and jit.vs's first `(def x (call …))` init
;; trips the same arm under emit-wat-def. The construct is a NON-INTRINSIC CALL as a
;; top-level ROOT: w5-module-for frames an import-FREE ()→T module, so its dispatch
;; entry (w3-emit-call's `:else`) has no host-call import to lower the call against
;; and correctly gaps there (slice-kernel-calls). The fn-shaped frames already lower exactly this
;; call shape — under the wext host-call ABI, w5-emit-call's host-call `:else` emits
;; u.d{argc}(arg_offs…, nameOff) with boxed operands and a w6-mt-host result
;; (runtime_abi.vs wext-module-for, the reader/scope spine's frame). A root has no
;; params — it IS the body — so its frame is wext at arity 0 with the root as the
;; body: `vs.jit.runtime-abi/wext-root-module-for` (same imports at the same
;; funcidxs, same flags, the same w5-emit-as walk to a w6-mt-host result; $entry
;; ()→i32 returns the value's slab offset). Routed HERE, at the entry boot.wat's
;; stage 4 calls for every non-def root, on exactly the shape w3-emit-call gaps on
;; (w3-root-host-call?); every other root keeps the import-free w5-module-for path
;; byte-identically (fixed-point safe). On the JS leg this entry is reached only
;; under the opt-in wasm wire (jit_host.vs _emitWasmModuleBytesImpl's untyped
;; fallback, where the gap fell to the JS arm), so the default JS leg is unchanged.
(defn w3-root-host-call? [node]
  (and (= (__vs-w-type-key node) 0x4e43414c)                                      ;; an IRCall root …
       (not (w3-call-intrinsic? (call-core-name node) (ir-call-argc node)))))  ;; … with no inline w3 arm
;; U41 (fix session, 2026-09-20): the declare shape — an IRDo whose every form is an IRDef with NO init (macros.vs
;; declare-core: `(declare a b)` → `(do (def a) (def b))`). Framed as a value root it reached w5-emit-typed's :else on the
;; IRDef (10 of the 11 w5-emit-typed#6 gaps on the mini32 pair); it is a def-store root, so runtime_abi.vs
;; decl-module-for frames it with def_store like any def root. Slab leg only — the JS leg's module-for is the wire's
;; untyped fallback, left byte-identical.
(defn -u41-no-init? [i]                                  ;; U41b: a bare `(def a)` has an IRLiteral init of kind LIT_NULL 1 (ir_host.vs irLitNull), not a 0 slot — MEASURED (JS-leg probe)
  (if (nil? i) true (if (= (__vs-w-type-key i) 0x4e4c4954) (= (bit-or (__vs-irGet i "kind") 0) 1) false)))
(defn -u41-declare-root? [node]
  (if (= (__vs-w-type-key node) 0x4e444f20)
    (let [n (vs.jit-wasm/forms-count node)]
      (if (= n 0)
        false
        (loop [i 0]
          (if (< i n)
            (let [d (forms-nth node i)]
              (if (and (= (__vs-w-type-key d) 0x4e444546) (-u41-no-init? (def-init d)))   ;; U41b: nil OR the analyzer's IRLiteral null (kind 1)
                (recur (inc i))
                false))
            true))))
    false))
(defn module-for [mb node]
  (if (w3-root-host-call? node)
    (vs.jit.runtime-abi/wext-root-module-for mb node)
    (if (if (-slab-leg?) (-u41-declare-root? node) false)
      (vs.jit.runtime-abi/decl-module-for mb node)              ;; U41: the declare root → the def_store frame
      (w5-module-for mb node))))

;; ══ REGION leaves — leaves & quoting (W27-1) ═════════════════════════
;; Owns: full emit-wat-literal kinds (above, extended in place) + the four
;; reference/leaf emitters below. APPEND-ONLY past this header.
;;
;; SLICE REALITY (design §2, §4): the §3 target is the raw-i32/f64 ABI-free
;; slice — no slab, no runtime-ABI imports. A reference whose VALUE lives
;; in the runtime/slab (a resolved symbol → fn/var, a var object, quoted
;; data) is NOT a scalar and has no representation here, so its emitter
;; GAPS per-form (→ JS fallback) WITH A REASON. These defns are the
;; designated owners for when the slab-interning + runtime-ABI bridges
;; land (W27-2/W27-3 + kernel exports); the gaps are reported, never
;; worked around (no invented interning — CLAUDE.md / brief).

;; ── emit-wat-sym-ref → IRSymRef ──────────────────────────────────────
;; A symbol reference resolves to a runtime binding — a core fn, a $ns var
;; value, or a js-interop name (the JS arm's emit-sym-ref branches: core-name
;; / $.$ns[…] / js/ / $.<munged>). The GENERAL value is a boxed/slab value
;; reached through the runtime-ABI imports (§2) — for that case still a gap.
;;
;; CLOSURE-ABI pilot (value-position resolution). Two import-free reps ARE
;; representable when the caller attaches a resolution env to `mb`:
;;   • const env (mb._constEnv): a symref to a compile-time INT/bool/nil
;;     constant → inline i32.const (the import-free "var → module global"
;;     rep; a cross-form module global collapses to its inlined constant);
;;   • funcref-table env (mb._fnTableEnv): a symref to a fn registered in the
;;     module's LOCAL funcref table → i32.const <table-index> (the import-free
;;     "fn → funcref-table entry" closure rep, zero captures — then applied
;;     via call_indirect, see wfr-module-for).
;; PRODUCTION mb carries neither env → both probes return -1 → gap, EXACTLY
;; byte-identical to the prior unconditional gap (fixed-point safe). The
;; residual (core fns / $ns var values / js-interop heap values) needs the
;; slab block + kernel-import path (GAP-W1 / W27-4, the wasmtime lane).
(defn emit-wat-sym-ref [mb node pos]
  (let [cm (__vs-w-symref-const-mt mb node)]
    (if (= cm 0x7f)
      (do (vs.jit.wasm-builder/i32-const mb (__vs-w-symref-const-i32 mb node)) :emitted)
      (let [fx (__vs-w-symref-fnidx mb node)]
        (if (>= fx 0)
          (do (vs.jit.wasm-builder/i32-const mb fx) :emitted)
          (__vs-w-gap))))))

;; ── emit-wat-local → IRLocal ─────────────────────────────────────────
;; local.get over an ALREADY-DECLARED local; the slot mirrors the JS arm's
;; l<slot> so the analyzer's slot bookkeeping transfers unchanged (§4b).
;; SIGNATURE DEPENDENCY (W27-5 / W27-4): a local is only declared by an
;; enclosing let (W27-5) or fn params (W27-4); until those land and frame
;; the (local …) decls in the function signature, a bare local has no
;; top-level form — it rides inside a (currently gapping) parent, so the
;; whole form falls back. This leaf emits the correct local.get regardless,
;; composing the moment W27-5/W27-4 declare the slot. A negative slot is
;; _fnself (the closure self-reference, W27-4 closure block) → gap.
(defn emit-wat-local [mb node pos]
  (let [fx (local-fnidx mb node)]                ;; Lane 2-E: a fn-binding slot in VALUE position
    (if (>= fx 0)
      (vs.jit.wasm-builder/i32-const mb fx)             ;; first-class fn value = its funcref-table index (i32)
      (let [slot (ir-local-slot node)]
        (if (< slot 0)
          (__vs-w-gap)
          (vs.jit.wasm-builder/local-get mb (local-windex mb node))))))  ;; remapped wasm index (= slot in production)
  :emitted)

;; ── emit-wat-var-ref → IRVarRef ──────────────────────────────────────
;; (var x) builds a var OBJECT ({_type:"var", name, _ns, _meta} on the JS
;; arm) — a heap/slab value, not a scalar. The VALUE-position arm lives in
;; w5-emit-typed (Lane 2-F); this emitNode-dispatch entry stays a gap with the
;; same disposition (a top-level/recursed var-ref has no env-bearing path here).
(defn emit-wat-var-ref [mb node pos]
  (__vs-w-gap))   ;; DISPOSITION slab-only: (var x) builds a var OBJECT (name/ns/meta) — slab-resident, no scalar rep; needs the slab-alloc bridge (GAP-W1). See w5-emit-typed IRVarRef arm.

;; ── emit-wat-quote → IRQuote ─────────────────────────────────────────
;; '(…) reconstructs quoted DATA — symbols, lists, collections — via
;; $._rtr(JSON.parse(…)) on the JS arm; all slab-resident. The VALUE-position
;; arm lives in w5-emit-typed (Lane 2-F); this entry stays a gap with the same
;; disposition.
(defn emit-wat-quote [mb node pos]
  (__vs-w-gap))   ;; DISPOSITION slab-only: '(…) quoted DATA (symbols/lists/colls) is slab-resident; needs the slab-interning bridge (out of scope — "do NOT invent an interning scheme"). See w5-emit-typed IRQuote arm.

;; ══ REGION collections — collections & ns (W27-2) ════════════════════
;; Owns: emit-wat-vector / -map / -set (the slice-2 collection constructors)
;; + emit-wat-ns (the no-op/null declaration). APPEND-ONLY past this header.
;;
;; emit-wat-ns SHIPS NOW (hostless, §3 slice). A namespace declaration has no
;; runtime value — the JS arm's emit-ns (jit.vs:279) emits the literal `null`
;; — so in the §4 raw-i32 slice it is nil ≡ i32 0, byte-identical to
;; emit-wat-literal's LIT_NULL (jit_wasm.vs:55). It composes through the
;; EXISTING w5-module-for framing (a non-numeric scalar root → ()→i32, zero
;; locals — no control-region edit) and value-parities under norm(null→0) across both
;; executors, exactly like the W27-1 nil leaf.
;;
;; emit-wat-vector / -map / -set GAP per-form today (→ JS fallback,
;; value-correct), for the SAME reason W27-1's sym-ref/var-ref/quote gap
;; (jit_wasm.vs:122-163): their VALUE is slab-resident (a HAMT/vec root i32
;; offset, design §4 slice-2), NOT an ABI-free scalar — and the slice-2 seam
;; they need is NOT yet wired. The intended lowering is documented per emitter
;; so the switch-on is mechanical once the seam lands; the gap is reported,
;; never an invented representation (CLAUDE.md / brief).
;;
;; ── NAMED DEMANDS (all OUTSIDE the collections region — "not your work", per brief) ──
;; Each of vector/map/set needs ALL of these before it can construct + return
;; a collection on the wasm arm. Verified at this fork; none is present:
;;
;;   (a) GAP-W1 — the JIT importObject. jit.js _wasmImportObject (jit.js:913)
;;       binds ONLY { tbl: { fns } }; the comment there already flags env.memory
;;       + the kernel namespaces as the wasmtime-lane prerequisite, NOT wired.
;;       A collection module must instantiate against the kernel's SHARED
;;       env.memory (= kernelSlab._data) with the kernel collection-export
;;       namespaces (vec / hamt / alloc / eve) bound — the proven precedent is
;;       core.js _maybeWireWasmRuntime (core.js:493-503: `env:{memory:
;;       kernelSlab._data}, alloc:kx, eve:kx, vec:kx, hamt:kx, …`). Owned by the
;;       wasmtime-acceptance lane / integrator (design §2b, §7 matrix; Q1).
;;
;;   (b) per-element scalar BOXERS. A scalar element arrives UNBOXED on the
;;       wasm stack (W27-7's i32 / f64). Crossing into a collection boxes it to
;;       a slab block (i32 → INT32 eve block, f64 → TAG_FLOAT64 block — §4).
;;       There is NO single-call boxer export (box_i32 / box_f64): core.js
;;       boxes an int by JS-side allocateInClass(3) + eve_int32_cid(off) + a
;;       manual i32 store (core.js:509-514). Inlining alloc_block(3)+eve_int32_cid
;;       +i32.store IN-MODULE needs a scratch local to hold the block offset
;;       (it is read 3×), and w5-module-for (REGION control) does NOT declare one for
;;       a collection root. So: a box_i32 / box_f64 kernel export (preferred —
;;       keeps the element walk stack-only, no frame change) OR a control-region root-frame
;;       scratch-local extension. NAMED KERNEL DEMAND.
;;
;;   (c) native set_* exports. emit-wat-set has NO native kernel op: there is
;;       no set_create / set_add / set_contains (verified — only hm_*/vec_*/
;;       list_*). A set is "a HAMT with 0-byte values" (dispatch.js:154;
;;       runtime.js:1013-1024 setAdd = hmAssoc(key, EMPTY_BYTES)). So emit-wat-set
;;       routes through hm_create + hm_assoc_off(root, itemOff, NIL) with an
;;       empty/nil value-block convention. NAMED KERNEL DEMAND (a set_* group,
;;       or the set-as-HAMT empty-value convention formalised as an export).
;;
;;   (d) collection DECODE-on-return. The brief names _decodeSerialAt as the
;;       decode path — but _decodeSerialAt (kernel/wasm/runtime.js:820) is
;;       SCALAR-ONLY (tags nil/false/true/i32/f64/fn/error/bytes); serial.vs has
;;       NO collection-ref tag (serial.vs:11: "collection-ref tags land in slice
;;       8-ii" — unshipped). A returned HAMT/vec root i32 decodes via
;;       kernel_native_coll.js fromVal (kernel_native_coll.js:280), NOT
;;       _decodeSerialAt. And tryJitEvalWasm (jit.js:1272) returns the raw
;;       $entry() scalar with NO decode branch. So the seam needs a
;;       root-IR-type-keyed collection decode (knc.fromVal) on return — OR a
;;       collection-ref serial tag + a _decodeSerialAt extension. NAMED DEMAND
;;       (integrator/seam) + a correction to the brief's stated decode path.
;;
;; ── intended lowering (lands WITH the seam above; gaps cleanly until then) ──
;; emit-wat-vector : (call $vec_create) → for each item, w5-emit-as the item at
;;   its machine type then box it (i32→box_i32, f64→box_f64) — a NESTED
;;   collection item is already an i32 offset (no box) — then (call
;;   $vec_conj_off); the running root threads on the stack underneath. Return
;;   the final root. A string/keyword item GAPS the whole form per-form (W27-1's
;;   emit-wat-literal gaps string/kw — no slab interning; the brief's "your
;;   nested cases gap per-form" — lockdown-tested, not worked around).
;; emit-wat-map : (call $hm_create) → for each pair, box+push key, box+push val,
;;   (call $hm_assoc_off). Return root.
;; emit-wat-set : (call $hm_create) → for each item, box+push item, push the NIL
;;   value-block, (call $hm_assoc_off) (set-as-HAMT, demand (c)). Return root.

;; ── emit-wat-ns → IRNs (no-op / null) ────────────────────────────────
;; ns has no runtime value → nil. In the raw-i32 slice nil ≡ i32 0 (§4); the
;; boxed rep distinguishing nil from 0 is slice-2+. Ignores nameId (the JS
;; arm's emit-ns ignores it too). Composes hostlessly; value-parities norm.
(defn emit-wat-ns [mb node pos]
  (vs.jit.wasm-builder/i32-const mb 0)
  :emitted)

;; SLICE-2 SWITCHED ON. The four demands the W27-2 gap report named are now
;; resolved by the wasmtime + import-surface lane: (a) the import-bearing frame
;; (runtime_abi.vs coll-module-for) + jit.js importObject (shared env.memory +
;; the kernel k.*/r.* namespaces); (b) the box_i32/box_f64 kernel exports
;; (runtime.vs); (d) the knc collection decode-on-return (jit.js). So
;; emit-wat-vector/map/set now EMIT the construction body — wasm-buffer-call to the
;; CANONICAL collection-ABI funcidxs (runtime_abi.vs declares the matching
;; imports in this exact order; do NOT renumber one side alone):
;;   0 vec_create · 1 vec_conj_off · 2 hm_create · 3 hm_assoc_off
;;   4 box_i32 · 5 box_f64 · 6 box_key_i32 · 7 box_key_str   [6,7 = slice-strings]
;; The running collection ROOT threads on the wasm stack underneath each
;; element; a nested VECTOR element recurses (leaving its OWN root offset,
;; already a value-block — no box). A string/keyword element interns (slice-strings
;; / W27-1) and pushes its STRING_LEAF offset (no box — already a block).
;; NESTED-COLLECTION FRONTIER (W27-2): a nested MAP/SET element/value now also
;; recurses (w2-emit-elem / w2-emit-val), leaving its HAMT root offset like a
;; nested vector. The decode (_matNode in jit.js) walks the root IR TREE: it
;; reads map-vs-set off the IRMap/IRSet node (a JIT set is a T_MAP HAMT, so the
;; slab tag alone can't tell them apart) and pulls each nested value's raw
;; block via knc.kncGetOff, materializing deep-equal to the JS arm. A float/
;; bool/nil/nested-coll KEY still gaps (w2-emit-key — needs a box_key_* the
;; ABI doesn't carry yet), as does a runtime (non-coll-non-scalar) value.

;; w2-str-lit? — is `item` a string (LIT_STRING 4) or keyword (LIT_KW 5)
;; literal? Both intern to a STRING_LEAF value block (w1-emit-interned).
(defn w2-str-lit? [item]
  (and (= (__vs-w-type-key item) 0x4e4c4954)
       (let [k (ir-lit-kind item)] (or (= k 4) (= k 5)))))

;; w2-emit-elem — leave one slab value-block offset for a VECTOR ELEMENT on the
;; stack: boxed scalar / interned string|keyword / nested VECTOR|MAP|SET root.
;; W27-2 nested-collection frontier: a nested vector/map/set recurses through
;; __vs-w-emit-node, leaving its OWN root offset (already a value-block — no
;; box, like the nested-vector case), and the decode (_matNode in jit.js)
;; materializes it all the way down (map-vs-set off the IR node). A runtime/
;; non-coll-non-scalar value still gaps the whole form per-form.
(declare emit-wat-map emit-wat-set)
(defn w2-emit-elem [mb item]
  (let [tn (__vs-w-type-key item)]
    (cond
      (= tn 0x4e564543)  (__vs-w-emit-node mb item)    ;; nested vector → root offset (already a block)
      (= tn 0x4e4d4150)     (__vs-w-emit-node mb item)    ;; nested map   → HAMT root offset (already a block)
      (= tn 0x4e534554)     (__vs-w-emit-node mb item)    ;; nested set   → HAMT root offset (already a block)
      (w2-str-lit? item) (__vs-w-emit-node mb item)    ;; string/keyword → interned STRING_LEAF (emit-wat-literal)
      :else
      (let [m (expr-machine-type item (w5-env-empty))]               ;; strict numeric type (-1 ⇒ non-numeric)
        (cond
          (= m 0x7f) (do (__vs-w-emit-node mb item) (vs.jit.wasm-builder/wasm-buffer-call mb 4))   ;; i32 → box_i32
          (= m 0x7c) (do (__vs-w-emit-node mb item) (vs.jit.wasm-builder/wasm-buffer-call mb 5))   ;; f64 → box_f64
          :else      (__vs-w-gap)))))                  ;; runtime value → gap whole form
  :ok)

;; w2-emit-key (slice-strings) — leave one toKey-CANONICAL STRING_LEAF on the stack
;; for a map KEY / set ELEMENT: an int → box_key_i32 (funcidx 6); a string/
;; keyword → intern then box_key_str (funcidx 7). knc's key vocabulary is
;; int/string/keyword/bool/nil; a float / nested-coll / runtime-value key
;; gaps the whole form (→ JS fallback, value-correct). The box_key form is
;; what makes a knc decode (kncKeys/kncGet → toKey) FIND the in-module entry
;; — the verified key-ABI demand (runtime.vs TIER slice-strings).
(defn w2-emit-key [mb item]
  (if (w2-str-lit? item)
    (do (__vs-w-emit-node mb item)                     ;; interned STRING_LEAF offset
        (vs.jit.wasm-builder/wasm-buffer-call mb 7))            ;; box_key_str(leaf)
    (let [m (expr-machine-type item (w5-env-empty))]
      (if (= m 0x7f)
        (do (__vs-w-emit-node mb item)                 ;; i32 scalar
            (vs.jit.wasm-builder/wasm-buffer-call mb 6))        ;; box_key_i32(val)
        (__vs-w-gap))))
  :ok)

;; w2-emit-val — a MAP VALUE: boxed scalar / interned string|keyword / nested
;; VECTOR|MAP|SET root. W27-2 nested-collection frontier: the map decode now
;; gets the value-block OFFSET via knc.kncGetOff (not kncGet's pre-decoded knc
;; Ref) and recurses _matNode, materializing a nested vec/map/set deep-equal to
;; the JS arm — so a nested-collection map value no longer gaps. The value's
;; map-vs-set kind is read off the IR value node at decode (a JIT set is a
;; T_MAP HAMT). A runtime/non-coll-non-scalar value still gaps the whole form.
(defn w2-emit-val [mb item]
  (let [tn (__vs-w-type-key item)]
    (cond
      (= tn 0x4e564543)  (__vs-w-emit-node mb item)    ;; nested vector value → root offset (block)
      (= tn 0x4e4d4150)     (__vs-w-emit-node mb item)    ;; nested map value   → HAMT root offset (block)
      (= tn 0x4e534554)     (__vs-w-emit-node mb item)    ;; nested set value   → HAMT root offset (block)
      (w2-str-lit? item) (__vs-w-emit-node mb item)    ;; interned STRING_LEAF
      :else
      (let [m (expr-machine-type item (w5-env-empty))]
        (cond
          (= m 0x7f) (do (__vs-w-emit-node mb item) (vs.jit.wasm-builder/wasm-buffer-call mb 4))   ;; i32 → box_i32
          (= m 0x7c) (do (__vs-w-emit-node mb item) (vs.jit.wasm-builder/wasm-buffer-call mb 5))   ;; f64 → box_f64
          :else      (__vs-w-gap)))))                  ;; runtime value → gap whole form
  :ok)

;; ── emit-wat-vector → IRVector ───────────────────────────────────────
;; vec_create, then per item: box → vec_conj_off. Returns the final root.
(defn emit-wat-vector [mb node pos]
  (vs.jit.wasm-builder/wasm-buffer-call mb 0)                   ;; vec_create → [root]
  (let [n (ir-vec-count node)]
    (loop [i 0]
      (when (< i n)
        (w2-emit-elem mb (vec-item node i))    ;; [root, elemOff]
        (vs.jit.wasm-builder/wasm-buffer-call mb 1)             ;; vec_conj_off(root, elem) → [root]
        (recur (inc i)))))
  :emitted)

;; ── emit-wat-map → IRMap / emit-wat-set → IRSet — SWITCHED ON (slice-strings) ─
;; The verified key-ABI demand is now resolved: w2-emit-key routes KEYS through
;; box_key_i32 / box_key_str (funcidx 6/7), which mint the toKey CANONICAL
;; STRING_LEAF (runtime.vs TIER slice-strings) — the SAME bytes knc mints — so a HAMT
;; built in-module is FOUND by the knc decode (kncKeys/kncGet → toKey). The
;; earlier gap (box_i32 INT32 keys NEVER content-match toKey → kncGet missed →
;; wrong decoded value) is closed; round-trip proven both directions by
;; test/v_runtime_box_key_roundtrip_test.mjs. A non-encodable key (float /
;; nested-coll / runtime value) still GAPS the whole form per-form (w2-emit-key
;; → JS fallback, value-correct), never a wrong value.

;; emit-wat-map: hm_create, then per pair box_key the key + box the val +
;; hm_assoc_off. Returns the final HAMT root (decoded → V.hashMap by jit.js).
(defn emit-wat-map [mb node pos]
  (vs.jit.wasm-builder/wasm-buffer-call mb 2)                   ;; hm_create → [root]
  (let [n (map-count node)]
    (loop [i 0]
      (when (< i n)
        (w2-emit-key mb (map-key node i))      ;; [root, keyBlk]
        (w2-emit-val mb (map-val node i))      ;; [root, keyBlk, valBlk]
        (vs.jit.wasm-builder/wasm-buffer-call mb 3)             ;; hm_assoc_off(root,key,val) → [root]
        (recur (inc i)))))
  :emitted)

;; emit-wat-set: set-as-HAMT (REGION collections demand (c)) — hm_create, then per item
;; box_key the item (the HAMT key) + push a DUMMY value (box_i32 0 — the set
;; decode reads only kncKeys, never the values) + hm_assoc_off. Returns the
;; root (decoded → V.hashSet by jit.js).
(defn emit-wat-set [mb node pos]
  (vs.jit.wasm-builder/wasm-buffer-call mb 2)                   ;; hm_create → [root]
  (let [n (ir-set-count node)]
    (loop [i 0]
      (when (< i n)
        (w2-emit-key mb (set-item node i))     ;; [root, keyBlk]
        (vs.jit.wasm-builder/i32-const mb 0)           ;; [root, keyBlk, 0]
        (vs.jit.wasm-builder/wasm-buffer-call mb 4)             ;; box_i32(0) dummy value → [root, keyBlk, valBlk]
        (vs.jit.wasm-builder/wasm-buffer-call mb 3)             ;; hm_assoc_off → [root]
        (recur (inc i)))))
  :emitted)

;; ══ REGION calls — calls & intrinsics (W27-3) ════════════════════════
;; emit-wat-call (the IRCall harvest entry, above) delegates here. This
;; region OWNS the call lowering: the inline-intrinsic table beyond the control-region
;; typed arith/compare/bitwise set, value-equality routing, and the
;; non-intrinsic call_indirect fabric. APPEND-ONLY past this header.
;;
;; COMPOSITION. Operands are emitted through the W27-5 typed VALUE walk
;; (w5-emit-as), so nested arithmetic / locals / control type-check and
;; coerce exactly as inside a let/loop body; this region adds only the
;; OUTER call dispatch the control-region walk itself gaps on (predicates, =/not=,
;; non-intrinsic). STRICT numeric typing comes from __vs_w5_expr_mt (the
;; W27-7 inference; -1 ⇒ non-numeric), NOT w5-value-mt (which defaults
;; :unknown to i32 and would mis-type a string operand as i32) — equality
;; and predicates MUST gap on a non-numeric operand to preserve the JS
;; arm's $._valEq / Clojure-truthiness semantics.
;;
;; SEED. The Lane-0 jeu_fn_id_to_op map (jit.js _WASM_I32_BINOP →
;; wasm_builder opcodes) is realised by the control-region typed emitters
;; (w5-emit-arith/-compare/-bitwise, i32/f64-selected per W27-7); W27-3
;; delegates those and adds the predicate / equality opcodes (i32.eqz
;; 0x45 has no named builder defn → composed from the public wasm-buffer-byte,
;; like the control region's w5-loop-open/w5-br; reported for promotion into the builder).
;;
;; REACHABILITY. emit-wat-call is the IRCall dispatch only for forms the
;; W27-7 typed-first framing (module-for-typed) does NOT claim — the
;; :unknown-fn roots (zero?/pos?/neg?/=/not=/aget/… and non-intrinsic
;; callees). Numeric arith/compare roots are framed+emitted by W27-7
;; upstream and never reach here; the control-region-covered delegation below is the
;; defensive path for an arith call that slips through untyped.
;;
;; SLICE GAPS (reported, never worked around — design §4 value-rep is
;; slice-2+, owned by W27-2 collections / W27-4 closures):
;;   * aget/aset/alength — need the slab/collection ABI (kernel vec_*).
;;   * general (non-numeric) =/not= — needs slab value-rep to reach the
;;     Q2 kernel _valEq export (merged 50fa616a) through the JIT
;;     importObject (env.memory + $-ops — the wasmtime-lane prerequisite,
;;     GAP-W1). The numeric case ships inline (i32.eq/f64.eq), which IS
;;     value-correct: this runtime's $._valEq is JS === on the number
;;     domain (NaN≠NaN, -0=0 both hold under f64.eq).
;;   * non-intrinsic calls — call_indirect (wasm-buffer-call-indirect) needs the
;;     callee registered in the shared funcref table (W27-4 fn-table
;;     registration) AND value-rep'd args/result. The table fabric itself
;;     (jit.js _wasmTable) IS built and exercised by the cache slot
;;     dispatch (Decision 5), but no i32-slice IR emits an in-module
;;     call_indirect, so this gaps with reason here.

(declare w3-emit-call w3-emit-pred w3-emit-eq
         w5-emit-as w5-emit-call w5-compare? w5-arith? w5-bitwise? w5-env-get)

;; predicates against 0 (kind 0=zero? 1=pos? 2=neg?). Operand emitted at its
;; strict numeric type; result is an i32 0/1.
;;
;; THE tagFloat HAZARD (verified 2026-06-12). The JS arm models a float
;; literal as a TAGGED object — `$.tagFloat(n)` — and float arithmetic
;; *untags* to a plain JS number. Ops that COERCE their operand (`>`,`<`)
;; are tagFloat-safe (a tagged float coerces to its number; the control region's green f64
;; compare gate proves this against the same JS arm), so pos?/neg? lower to
;; f64.gt/f64.lt directly. Ops that DON'T coerce — `===` (zero?) and
;; `$._valEq` (=,not=) — would diverge on an f64 (`tagFloat(0) === 0` is
;; false, but f64.eq(0,0) is 1), so the f64 case of zero?/= gaps to the JS
;; arm, which owns the authoritative tagFloat semantics. i32 is never
;; tagged → i32.eqz/eq/ne match the JS arm exactly. (Re-tagging the wasm
;; value on return to unblock f64 zero?/= is the W27-7 boxed-float boundary,
;; r8a box/unbox — slice-2+.)
(defn w3-emit-pred [mb node env kind]
  (let [a0 (call-arg node 0)
        m0 (expr-machine-type a0 env)]
    (if (= m0 -1)                               ;; non-numeric → JS arm (truthiness)
      (__vs-w-gap)
      (do
        (w5-emit-as mb a0 env m0)
        (cond
          ;; zero? is NUMERIC on both legs (the JS arm compares +x === 0 since
          ;; 2026-09-10; before, an f64 gapped here to match its tagFloat `===`,
          ;; which answered false for 0.0): i32 → i32.eqz, f64 → f64.eq 0.0.
          (= kind 0)
          (if (= m0 0x7c)
            (do (vs.jit.wasm-builder/f64-const mb 0.0) (vs.jit.wasm-builder/f64-eq mb))
            (vs.jit.wasm-builder/wasm-buffer-byte mb 0x45))
          (= kind 1)                                            ;; pos?  (x > 0) — coercing compare
          (if (= m0 0x7c)
            (do (vs.jit.wasm-builder/f64-const mb 0.0) (vs.jit.wasm-builder/f64-gt mb))
            (do (vs.jit.wasm-builder/i32-const mb 0) (vs.jit.wasm-builder/i32-gt-s mb)))
          :else                                                 ;; neg?  (x < 0) — coercing compare
          (if (= m0 0x7c)
            (do (vs.jit.wasm-builder/f64-const mb 0.0) (vs.jit.wasm-builder/f64-lt mb))
            (do (vs.jit.wasm-builder/i32-const mb 0) (vs.jit.wasm-builder/i32-lt-s mb))))
        0x7f))))                                ;; predicate result is i32 0/1

;; =/not= on i32 NUMBERS → inline i32.eq/ne (value-correct: integers are not
;; tagFloat'd, so $._valEq is plain === on them). A non-numeric OR f64 operand
;; gaps to the JS arm's $._valEq — f64 because of the tagFloat hazard above
;; (`_valEq((1.0+1.0), tagFloat(2))` is false), non-numeric because $._valEq
;; is deep equality on collections/strings (design §4; the kernel _valEq
;; export, merged 50fa616a, is value-rep-blocked for the JIT importObject).
(defn w3-emit-eq [mb node env negate]
  (let [a0 (call-arg node 0)
        a1 (call-arg node 1)
        m0 (expr-machine-type a0 env)
        m1 (expr-machine-type a1 env)]
    ;; uni frame: a HOST-typed operand (a let-bound string/offset, a sibling-call
    ;; result) must NOT take the inline i32.eq path — that compares slab OFFSETS by
    ;; identity, so a RUNTIME string (a let-bound `(.-name head)` interned to a fresh
    ;; offset) fails `=` against a compile-time literal's offset (the parse-ns-form
    ;; `(= hn "require")` clause-dispatch mis-branch). expr-machine-type is NUMERIC-only
    ;; and mis-types such a host local as non-(-1) i32, so the inline path wrongly
    ;; fires; w5-value-mt KNOWS host. Route a host operand to the offset/value-eq path
    ;; (where the uni string-= arm lowers to u.f2 → V._EQ_ value comparison). Gated on
    ;; the uni flag, so every NON-uni frame's gate is byte-identical (fixed-point safe).
    (if (or (= m0 -1) (= m1 -1) (= m0 0x7c) (= m1 0x7c)
            (and (uni-flag mb)
                 (or (= (w5-value-mt a0 env) (w6-mt-host))
                     (= (w5-value-mt a1 env) (w6-mt-host)))))   ;; not the inline-i32.eq path
      ;; ── W4 (non-dense / interop-through-ops): `=`/`not=` whose operands ride the
      ;; slab as OFFSETS (an interop `.peek`/`.-length` result, a sibling-call
      ;; result, a string/keyword literal, or an offset-typed param). The W27-7
      ;; inferer expr-machine-type cannot type these (→ -1), so the inline i32.eq path
      ;; below never fires — but the slab-offset ABI CAN value-compare them. This is
      ;; the NON-LOOP analog of W3's w5-coerce offset→raw unbox for `<`/`>`: there an
      ;; offset feeds a wasm compare opcode; here it feeds host value-equality (heq)
      ;; or a numeric i32.eq over the unboxed operands. GATED on a host-call frame so
      ;; NO other frame's bytes change — every non-host frame keeps gapping here
      ;; byte-identically, and the (m0=m1=0x7f) inline path below is untouched.
      (cond
        ;; wext: each operand → a slab offset (w6-emit-host-operand boxes a raw
        ;; scalar / interns a string-kw / passes a nested call-or-interop offset),
        ;; h.eq value-compares (knc.fromVal both, _wextEq) → i32 0/1 (not= inverts
        ;; via i32.eqz). GENERAL — serves string (`(= (.peek r) "@")`), numeric
        ;; (`(= (w6-value-mt n e) 0x7c)`), and offset-vs-offset (`(= b (w6-mt-host))`).
        (host-call-abi mb)
        (do (w6-emit-host-operand mb a0 env)
            (w6-emit-host-operand mb a1 env)
            (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-eq))
            (if negate (vs.jit.wasm-builder/i32-eqz mb) :ok)
            0x7f)
        ;; uni: a NUMERIC equality (an INT-LITERAL operand proves the comparison
        ;; numeric — `(= (.-length entries) 0)`, `(= (w6-value-mt n e) 0x7c)`) lowers
        ;; to i32.eq over the UNBOXED operands (the offset rides w5-coerce's uni
        ;; offset→i32 unbox; the int-lit is already i32). A string/keyword `=` (no
        ;; int-lit operand) is NOT numeric → keeps gapping here → falls to the wext
        ;; frame's h.eq.
        ;; #30 L-ANALYZER Increment B (vs-body): the operands ride w5-emit-idx, NOT
        ;; w5-emit-as…0x7f. w5-emit-idx narrows an f64 operand via i32.trunc_f64_s
        ;; (0xaa) — EXACT for a whole-number f64, exactly as the bitwise arm narrows a
        ;; shift operand — while keeping the i32 / host-offset fast path byte-identical
        ;; (it delegates to w5-emit-as…0x7f for a non-f64). This closes vs-body's
        ;; `(= n 1)` where n = `(- (__vs-len coll) startidx)`: w5-arith-rt types that
        ;; difference f64 (neither operand is a fold-safe int-LITERAL — __vs-len is a
        ;; form count, startidx an int param), and the old `w5-emit-as a0 0x7f` then hit
        ;; w5-coerce's `:else` gap on the f64→i32 narrow. The count difference is always
        ;; a whole number, so the trunc is value-exact (the JS arm's `len-startidx===1`).
        (and (uni-flag mb)
             (or (and (= (__vs-w-type-key a0) 0x4e4c4954) (= (ir-lit-kind a0) 0))
                 (and (= (__vs-w-type-key a1) 0x4e4c4954) (= (ir-lit-kind a1) 0))))
        (do (w5-emit-idx mb a0 env)
            (w5-emit-idx mb a1 env)
            (if negate (vs.jit.wasm-builder/i32-ne mb) (vs.jit.wasm-builder/i32-eq mb))
            0x7f)
        ;; uni: a STRING/keyword/offset `=`/`not=` (no int-literal operand → not numeric)
        ;; → operands as slab offsets, then u.f2(<"="/"not="> a b): _uniResolve maps the
        ;; op name to V._EQ_, so it compares by VALUE (the JS arm's semantics). Reuses the
        ;; base u.f2 import (funcidx 11) → NO new import → existing uni modules byte-identical.
        ;; Result is a boxed-bool offset (w6-mt-host): u.tr decodes it for an if-test; a
        ;; cap passes it through. Unblocks vs-hash-node-fields / vs-find-max-arg / vs-pick-interface.
        ;; W1 eq-arm (w1-eq-bool-arms): under an eq-arm frame (r.qe imported) with
        ;; idempotent operands, the typekey-dispatch arm serves the INT/STRING/
        ;; BOOL/NIL classes natively and keeps this u.f2 leg as its host fallback
        ;; — same w6-mt-host result, so inference (w5-call-mt ~2100) is unchanged.
        (uni-flag mb)
        (if (and (>= (w5-eq-arm-fi env) 0) (str-idem-arg? a0) (str-idem-arg? a1))
          (w5-emit-eq-typekey mb node env negate
                              (if negate (uni-neq-off) (uni-eq-off)) false)
          (do (w6-emit-host-operand mb a0 env)
              (w6-emit-host-operand mb a1 env)
              (w5-emit-dcall mb (if negate (uni-neq-off) (uni-eq-off)) (wu-fi-d2))   ;; Phase 3a: the name last
              (w6-mt-host)))
        :else (__vs-w-gap))
      (do
        (w5-emit-as mb a0 env 0x7f)
        (w5-emit-as mb a1 env 0x7f)
        (if negate (vs.jit.wasm-builder/i32-ne mb) (vs.jit.wasm-builder/i32-eq mb))
        0x7f))))

;; the calls-region call dispatch. Extended predicates / equality first; then DELEGATE
;; the control-region-covered numeric intrinsics (+,-,*,/,compare,bitwise,inc,dec) to the
;; typed walk (w5-emit-call lowers them per W27-7 without gapping); else the
;; non-intrinsic case → the call_indirect fabric, which gaps on value-rep in
;; the i32 slice (the gap is reported, not worked around).
;; the control-region-covered numeric intrinsics w3-emit-call delegates to the typed walk — ONE
;; list, read by w3-emit-call's dispatch below and by w3-call-intrinsic? (the root
;; router's question), so the two cannot drift apart.
(defn w3-call-w5-intrinsic? [name argc]
  (or (and (= argc 2) (w5-compare? name))
      (and (= argc 2) (= name "/"))
      (and (= argc 2) (w5-bitwise? name))
      (and (>= argc 2) (w5-arith? name))       ;; UNIT 33 (2026-09-20): n-ary +,-,* (left fold of the binary arm)
      (and (= argc 1) (or (= name "inc") (= name "dec")))
      (and (= argc 1) (= name "-"))              ;; wave-6 lane K: unary minus
      (and (= argc 1) (= name "__vs-i32"))      ;; Target-B B4: ToInt32 (i32 identity)
      (and (= argc 2) (= name "__vs-max"))      ;; Target-B B4: Math.max via f64.max
      (and (= argc 1) (= name "__vs-isNaN"))    ;; Target-B B4: isNaN via f64.ne(x,x)
      (and (= argc 1) (= name "__vs-qFinite")))) ;; Target-B B4: finite via (x-x)==0
;; does w3-emit-call have an INLINE arm for this (name, argc)? The five pred/eq arms
;; of its cond plus the control-region list above; anything else reaches its `:else` gap. The root
;; router (w3-root-host-call? → module-for) asks this BEFORE the import-free frame is
;; written, so these five names move together with w3-emit-call's first five arms.
(defn w3-call-intrinsic? [name argc]
  (or (and (= argc 1) (or (= name "zero?") (= name "pos?") (= name "neg?")))
      (and (= argc 2) (or (= name "=") (= name "not=")))
      (w3-call-w5-intrinsic? name argc)))
(defn w3-emit-call [mb node env]
  (let [name (call-core-name node)
        argc (ir-call-argc node)]
    (cond
      (and (= argc 1) (= name "zero?")) (w3-emit-pred mb node env 0)
      (and (= argc 1) (= name "pos?"))  (w3-emit-pred mb node env 1)
      (and (= argc 1) (= name "neg?"))  (w3-emit-pred mb node env 2)
      (and (= argc 2) (= name "="))     (w3-emit-eq mb node env false)
      (and (= argc 2) (= name "not="))  (w3-emit-eq mb node env true)
      ;; control-region-covered numeric intrinsics — defensive delegation (W27-7 usually
      ;; claims these upstream; reached only if an arith root slips untyped).
      (w3-call-w5-intrinsic? name argc)
      (w5-emit-call mb node env)
      ;; aget/aset/alength + general =/not= + non-intrinsic → slice gap.
      ;; KNOWN core ops (count/first/next/nth/get/conj/assoc/seq) DO lower —
      ;; but only inside the import-bearing call-module-for frame (runtime_abi.vs),
      ;; which invokes w3-emit-coreop DIRECTLY. The dispatch ENTRY (here) has no
      ;; imports in scope, so emitting a kernel call would be malformed in an
      ;; import-free w5-module-for root frame — it correctly gaps here. (slice-kernel-calls.)
      ;; A non-intrinsic call as the ROOT never reaches this arm any more: module-for
      ;; routes it to vs.jit.runtime-abi/wext-root-module-for (2026-09-18, above);
      ;; a nested one under a def_store / import-free frame still gaps here.
      :else (__vs-w-gap))))

;; ══ REGION calls (slice-kernel-calls) — core-op kernel-call lowering (§10.4) ══
;; APPEND-ONLY past the REGION calls header. The §10.4 demand: 685 distinct
;; non-intrinsic call ops, headlined by str/nth/not/nil?/first/next/count/
;; apply/conj/seq/get/assoc. This block lowers the value-representable
;; SEQ-NAV + WRITE ops (count/first/next/nth/get/conj/assoc/seq) to a direct
;; `call` against the runtime.wasm reader exports — MAP, don't build: every
;; one is an EXISTING export (runtime_count/first/next/nth/get/conj/assoc/seq,
;; verified in the committed runtime.wasm). No new kernel export ships.
;;
;; INVOKED BY call-module-for ONLY (runtime_abi.vs), never the dispatch entry:
;; lowering a kernel call requires the import frame that declares funcidx 8-15.
;; A nested KNOWN core-op ARG recurses w3-emit-coreop (stays in the import
;; frame); a collection / string-literal / boxed-scalar arg rides the collections-region boxers.
;;
;; CANONICAL FUNCIDX (MUST match runtime_abi.vs call-module-for import order;
;; 0-7 = slice-strings coll/box ABI, FROZEN):
;;   8 count · 9 first · 10 nth · 11 get · 12 conj · 13 assoc · 14 seq
;;
;; DEFERRED (gap, REPORTED — never a wrong value):
;;   • next — NOT in the analyzer's CORE_NAMES core-symbol table (intern.js);
;;     call-core-name returns '' for it → gaps. (rest IS in CORE_NAMES, but
;;     runtime_rest is LIST-only and traps on a vector — also deferred.) Serving
;;     next needs a CORE_NAMES entry (intern.js, out of lane scope).
;;   • nil?/not — predicates: args are symref-dominated in the compiler corpus
;;     (gap at arg-emit until the symref value-rep lands) AND eve_is_nil /
;;     runtime_truth_ return a RAW i32 (not a value block), needing a distinct
;;     decode path; + the 127-B import-section cap.
;;   • contains?/str — 127-B cap; str is VARIADIC (runtime_str is 2-arg concat).
;;   • apply / HOF shapes — fn-valued (slice-fns b2/b4 territory, not this lane).
;;   • a core op nested as a COLLECTION element — w2-emit-elem gaps a non-numeric
;;     element before recursion reaches here (the collections region's posture, unchanged).

;; w3-coreop-funcidx — canonical import funcidx for a KNOWN core op at this
;; arity, or -1 (unknown / deferred → caller gaps). Arity-checked: a wrong-arity
;; call (e.g. (nth v) 1-arg) returns -1 and gaps rather than mis-lowering.
(defn w3-coreop-funcidx [name argc]
  (cond
    (and (= argc 1) (= name "count")) 8
    (and (= argc 1) (= name "first")) 9
    (and (= argc 2) (= name "nth"))   10
    (and (= argc 2) (= name "get"))   11
    (and (= argc 2) (= name "conj"))  12
    (and (= argc 3) (= name "assoc")) 13
    (and (= argc 1) (= name "seq"))   14
    :else -1))

;; w3-emit-arg-off — leave ONE slab value-block OFFSET on the stack for a
;; core-op ARG. Mirrors w2-emit-elem: a collection root (recurse), an interned
;; string/keyword literal, a nested KNOWN core-op call (recurse the importing
;; lowering), or a boxed scalar (i32 → box_i32 funcidx 4, f64 → box_f64 funcidx
;; 5). A non-representable arg (symref / var-ref / runtime value / nested
;; map|set) gaps the WHOLE form (reported, value-safe).
(declare w3-emit-coreop)
(defn w3-emit-arg-off [mb item env]
  (let [tn (__vs-w-type-key item)]
    (cond
      ;; W1 wxc (collBase>0): emit ANY reader-op arg via the control-region typed walk under the
      ;; wxc bases — a vector/map/set builds through w5-emit-vector (collBase), a
      ;; string/kw interns, a coreop recurses, a host/sibling-call result or host-
      ;; typed local is ALREADY a slab offset (w6-mt-host → no box; the reader takes
      ;; it directly, e.g. w4-scalar-native?'s `(count (w5-collect-pairs …))`), and a
      ;; raw scalar boxes through collBase. Reached ONLY in wxc; the kernel frames
      ;; (collBase=0) keep the original arms below byte-identically (fixed-point safe).
      (> (coll-base mb) 0)
      (let [mt (w5-emit-typed mb item env) cb (coll-base mb)]
        (cond
          (= mt (w6-mt-host)) :ok
          (= mt 0x7f) (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 4))   ;; box_i32
          (= mt 0x7c) (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 5))   ;; box_f64
          :else       (__vs-w-gap)))
      (or (= tn 0x4e564543) (= tn 0x4e4d4150) (= tn 0x4e534554)) (__vs-w-emit-node mb item)
      (w2-str-lit? item) (__vs-w-emit-node mb item)
      (and (= tn 0x4e43414c)
           (>= (w3-coreop-funcidx (call-core-name item) (ir-call-argc item)) 0))
      (w3-emit-coreop mb item env)
      :else
      (let [m (expr-machine-type item (w5-env-empty))]
        (cond
          (= m 0x7f) (do (__vs-w-emit-node mb item) (vs.jit.wasm-builder/wasm-buffer-call mb 4))  ;; box_i32
          (= m 0x7c) (do (__vs-w-emit-node mb item) (vs.jit.wasm-builder/wasm-buffer-call mb 5))  ;; box_f64
          :else      (__vs-w-gap)))))                  ;; non-representable → gap whole form
  :ok)

;; w3-emit-key-off — leave a toKey-CANONICAL key block on the stack for a
;; MAP-KEY arg position (get/assoc). A map's HAMT keys are box_key (the toKey
;; STRING_LEAF — emit-wat-map / w2-emit-key), and hm_get_off/hm_assoc_off hash
;; the key block's CANONICAL SPAN; a bare INT32 (box_i32) NEVER content-matches
;; a toKey key (runtime.vs:3948), so the key MUST be box_key_i32 (funcidx 6) /
;; box_key_str (funcidx 7). Mirrors w2-emit-key. A float/coll/runtime key gaps.
(defn w3-emit-key-off [mb item]
  (cond
    (w2-str-lit? item)
    (do (__vs-w-emit-node mb item) (vs.jit.wasm-builder/wasm-buffer-call mb 7))   ;; box_key_str
    ;; a PARAM key (IRLocal) — the cfn-module-for / w5k path: a fn-def's get/assoc
    ;; over its params (e.g. (defn g [m k] (get m k))). The key arrives as a raw
    ;; i32 (the wrapper marshals scalar args / the control-region walk holds params as i32) →
    ;; local.get<slot> + box_key_i32 (funcidx 6), the toKey canonical form so it
    ;; CONTENT-matches the HAMT's box_key keys (a bare box_i32 never would —
    ;; runtime.vs:3948). Mirrors w3-emit-coreop's IRLocal scalar arm, but box_KEY
    ;; for a KEY position. A root call (call-module-for) has no IRLocal args, so
    ;; this arm never fires there → those bytes are unchanged (fixed-point safe).
    (= (__vs-w-type-key item) 0x4e4c4f43)
    (do (vs.jit.wasm-builder/local-get mb (ir-local-slot item))
        (vs.jit.wasm-builder/wasm-buffer-call mb 6))                             ;; box_key_i32
    :else
    (let [m (expr-machine-type item (w5-env-empty))]
      (if (= m 0x7f)
        (do (__vs-w-emit-node mb item) (vs.jit.wasm-builder/wasm-buffer-call mb 6))  ;; box_key_i32
        (__vs-w-gap))))
  :ok)

;; w3-coreop-keypos — the arg INDEX that is a MAP KEY (→ box_key), or -1. get
;; (map key) and assoc (map key) take a keyed lookup/store; their key arg must
;; ride box_key to content-match the HAMT's toKey keys. Every other arg (coll,
;; nth index, conj/assoc value) rides w3-emit-arg-off's plain box.
(defn w3-coreop-keypos [name]
  (cond (= name "get") 1 (= name "assoc") 1 :else -1))

;; w3-emit-coreop — lower a KNOWN core-op IRCall to its runtime.wasm reader
;; call. Emits each arg as a slab offset (the key arg via w3-emit-key-off, the
;; rest via w3-emit-arg-off), then `call funcidx`. The reader RESULT is an i32
;; slab-offset value block (jit.js knc-decodes it on $entry return). Returns
;; 0x7f (the i32 result byte; emit-wat-call discards it, the ()→i32 frame
;; matches). An unknown op throws WASM_GAP (clean per-form gap).
(defn w3-emit-coreop [mb node env]
  (let [tn   (__vs-w-type-key node)
        name (call-core-name node)
        argc (ir-call-argc node)
        fx   (w3-coreop-funcidx name argc)
        kp   (w3-coreop-keypos name)
        cb   (coll-base mb)                          ;; coll/box funcidx base (0 in kernel frames; 23 in wxc)
        rb   (reader-base mb)                        ;; reader funcidx base (-1 in kernel frames → absolute 8-14; 31 in wxc)
        rfx  (if (>= rb 0) (+ rb (- fx 8)) fx)              ;; the reader call funcidx, rebased for wxc
        crt  (if (> cb 0) (w6-mt-host) 0x7f)]               ;; result machine-type: a reader/coll root is a slab OFFSET in wxc (w6-mt-host → NOT re-boxed by the $entry coerce), 0x7f in kernel frames (byte-identical)
    (cond
      ;; ── §10.4a — COLLECTION-LITERAL body ([…] / {…} / #{…}) ──
      ;; A cfn-module-for ROOT body that is a collection LITERAL (e.g. (defn
      ;; w5-env-empty [] [])) routes to the collections-region constructor emitters (emit-wat-
      ;; vector/map/set) through the recursion bridge, riding the SAME frozen 0-7
      ;; coll/box ABI. Reached ONLY as a root body: call-module-for's node is
      ;; always an IRCall, and a nested collection ARG is handled by w3-emit-arg-off
      ;; — so no existing converted fn's bytes change (fixed-point safe).
      (or (= tn 0x4e564543) (= tn 0x4e4d4150) (= tn 0x4e534554))
      (do (__vs-w-emit-node mb node) crt)
      ;; ── §10.4a — `(vector e …)` CONSTRUCTOR (the count-mover for smoke-d) ──
      ;; vector is variadic and has NO single reader funcidx: it is a constructor,
      ;; lowered EXACTLY like the IRVector literal `[e …]` (emit-wat-vector) —
      ;; vec_create (funcidx 0), then per element box + vec_conj_off (funcidx 1)
      ;; via the EXISTING collections-region element emitter (w2-emit-elem: int→box_i32, float→
      ;; box_f64, string/kw→interned leaf, nested vector→root). It rides the FROZEN
      ;; 0-7 coll/box ABI already imported by call-module-for / cfn-module-for — no
      ;; new reader, no CORE_NAMES entry (`vector` is core 0x008E). Result = the vec
      ;; root offset, knc-decoded to the SAME V.vector the JS arm builds (value
      ;; parity). A non-emittable element (param / runtime value) gaps the whole
      ;; form through w2-emit-elem (value-safe, never a wrong vector). Placed FIRST
      ;; so a non-`vector` op falls through to the IDENTICAL reader-call path below
      ;; (the cond's other two arms == the prior `if` — fixed-point safe).
      (= name "vector")
      (do
        (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 0))          ;; vec_create → [root]
        (loop [i 0]
          (when (< i argc)
            (w2-emit-elem mb (call-arg node i))     ;; [root, elemOff]
            (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 1))      ;; vec_conj_off(root,elem) → [root]
            (recur (inc i))))
        crt)
      (< fx 0)
      (__vs-w-gap)
      :else
      (do
        (loop [i 0]
          (when (< i argc)
            (let [arg (call-arg node i)]
              (cond
                (= i kp) (w3-emit-key-off mb arg)
                ;; a PARAM operand (IRLocal) — the cfn-module-for path (a fn-def
                ;; body's served-op call over its params). The COLLECTION arg
                ;; (i=0 for every served op) is already a slab value-block offset
                ;; → local.get, no box; a SCALAR arg (i>0) is a raw i32 → local.get
                ;; + box_i32 (funcidx 4). A root call (call-module-for) has NO
                ;; IRLocal args (literals/collections only) → this arm never fires
                ;; there, so its bytes are unchanged (fixed-point safe).
                (= (__vs-w-type-key arg) 0x4e4c4f43)
                ;; box a SCALAR param/local arg (i>0). The boxer MUST match the
                ;; local's DECLARED machine type: a loop/let local widened to f64
                ;; by W27-7 (e.g. an induction var `i` whose `(inc i)` is overflow-
                ;; unprovable) sits on the stack as f64, so an unconditional box_i32
                ;; (funcidx 4) is a type-mismatch → INVALID module (the conj-loopvar
                ;; gap: (conj v i) emitted local.get<f64>; call box_i32). Consult env
                ;; (the slot→mt map w5/w4 thread) and pick box_f64 (5) for an f64
                ;; local. A param / cfn-root IRLocal is i32 (w5-env-get defaults i32),
                ;; so every currently-emitting module keeps box_i32 — bytes unchanged,
                ;; fixed-point safe; only the previously-INVALID f64-local case moves.
                (do (vs.jit.wasm-builder/local-get mb (ir-local-slot arg))
                    (when (> i 0)
                      (let [lt (w5-env-get env (ir-local-slot arg))]
                        (cond
                          ;; W1 wxc: a HOST-typed param (w6-mt-host) is ALREADY a slab
                          ;; offset — the reader takes it directly, NO box (boxing it
                          ;; would double-box, e.g. `(conj [a] b)`'s scalar param b).
                          ;; Never arises in the kernel frames (params are raw i32/f64).
                          (= lt (w6-mt-host)) :ok
                          (= lt 0x7c) (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 5))   ;; f64 local → box_f64
                          :else       (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 4)))))) ;; i32 local → box_i32 (close cond/let/when/do)
                :else (w3-emit-arg-off mb arg env)))
            (recur (inc i))))
        (vs.jit.wasm-builder/wasm-buffer-call mb rfx)
        crt))))

;; ══ REGION functions — fns, defs & closures (W27-4) ══════════════════
;; (lane appends: emit-wat-fn, multi-arity, def, closure blocks, fnself)
;;
;; THE ARCHITECTURAL PIVOT (design §4b, §1d, §5). The JS arm lowers a fn to a
;; heap closure `$._wrapFn(cid, function(l0,…){…}, closureVec, slotIdx)`
;; (jit.vs REGION 4). The WASM analog (§4b) is a first-class fn VALUE = the
;; i32 offset of a slab closure block `[CID:16][table-index:i32][captured…]`,
;; the body a wasm func registered in the shared funcref table, dispatch a
;; `call_indirect`. That value rep is design SLICE-4+ and rides three pieces
;; that are NOT in the §3 i32/f64 slice and live OUTSIDE this region:
;;   (1) slab allocation + the uniform-i32 slab value-rep (slice-2; the
;;       W27-2 collections / W27-4 closure-block work — NOT built);
;;   (2) the runtime-ABI imports — env.memory + $._wrapFn / $.invoke (the Q2
;;       kernel exports EXIST, 50fa616a, but are NOT wired into a JIT module's
;;       importObject — GAP-W1, the wasmtime lane's §2 work; jit.js:907-915
;;       confirms `tbl.fns` is provided yet unused, modules import-free);
;;   (3) builder framing for an IMPORT section + a multi-func / elem section
;;       so a module can import `tbl.fns` AND host a registered fn func —
;;       wasm_builder.vs frames an import-free SINGLE-func module today
;;       (header/type-section-*/func-section-ONE/export-entry); W-SUB owns it.
;; So fn-as-value, closure-capture, fnself, multi-arity-dispatch, letfn mutual
;; recursion, and table-dispatched application all GAP per-form to the JS arm
;; here, each with its reason + unblock. They are REPORTED, never worked around
;; (docs/vs-in-vs/fanout/w27-4-fns-report.md); the JS arm evaluates every one
;; value-correctly under VS_JIT_TARGET=wasm (the lockdown half of the gate).
;;
;; THE ONE NATIVE SLICE THAT NEEDS NONE OF (1)-(3) — w4-module-for. A fixed-
;; arity, no-capture, no-recur, non-variadic, non-self-ref fn with a SCALAR
;; body lowers to a real `(i32^n)→result` wasm module with NO slab, table, or
;; import: the fn's params ARE the wasm func's params (locals 0..n-1, via the
;; builder's type-section-one — the §1d multi-param signature, already shipped),
;; and the body reuses the W27-5/W27-7 typed value walk (w5-emit-as) verbatim.
;; $entry IS the fn; you invoke it WITH ARGS (the gate does). This is the
;; "fixed-arity no-capture fn first — gate it" slice, and the foundation the
;; full closure path grows on once (1)-(3) land. It is NOT in the
;; _emitWasmModuleBytes routing yet (a bare-IRFn root still gaps through the
;; ()→result module-for, jit.js:1110-1121); the integrator wires
;; _emitWasmModuleBytes → w4-module-for for that root shape (deliverable-3,
;; the report). The gate drives it directly — exactly as Lane-0's parity
;; helper drives wasm_builder.vs directly (test/helpers/jit_wasm_parity.mjs).

(declare w4-module-for w4-fixed-native? w4-scalar-native? w4-params-dense? w4-param-env
         w4-param-slots w4-body-local-bytes
         w5-env-empty w5-env-put w5-value-mt w5-emit-as w5-collect-pairs
         w5-pairs-get w5-code-begin w5-tail-result-mt w5-loop-open w5-emit-tail)

;; ── emit-wat-fn → IRFn (VALUE position) ───────────────────────────────
;; A fn in value position is a first-class closure (§4b's slab block). The
;; params==null branch is MULTI-ARITY (arity-dispatch — needs the table + a
;; value rep for the dispatched fn); a closed-count>0 fn CAPTURES (captured
;; slots load as leading args from the closure block — needs the block); a
;; self-slot<0 fn is NAMED-RECURSIVE (fnself = the closure's own table index
;; passed as a hidden leading param, §4b — needs the table); a recur body
;; loops. EVERY one needs (1)-(3) above → GAP. (The fixed-arity scalar fn IS
;; emittable, but as a MODULE ROOT via w4-module-for, reached through the
;; integrator's _emitWasmModuleBytes routing — not this expression-position
;; dispatch. A fn literal in true value position — a call argument, a
;; collection element — is genuinely a closure value and correctly gaps until
;; the block ABI lands.)
(defn emit-wat-fn [mb node pos]
  (__vs-w-gap))

;; ── emit-wat-def → IRDef ──────────────────────────────────────────────
;; (def x init) stores init into $ns AND $.<munged> — always global (emit-def,
;; jit.vs:893-902 emits `($ns[name] = $.jsVar = <init>)`). The wasm mirror: a
;; value-position store that leaves the init value on the stack as the def
;; expression's result AND calls the $ns runtime-ABI STORE IMPORT for the side
;; effect (a later ref must resolve, so the store cannot be dropped).
;;
;; The store import is funcidx mb._defStoreFuncIdx, declared by the FRAMER
;; (vs.jit.runtime-abi/def-module-for) which imports "d"/"s"
;; def_store(i32 nameId, i32 val)→i32 (returns val so the value stays on the
;; stack). emit-wat-def is reached as a MODULE ROOT only through that framer; in
;; any other framing (no def_store import declared → funcidx < 0) it GAPS so the
;; wasm-buffer-call never mis-targets a foreign funcidx. The body is:
;;   i32.const <nameId>     ;; the name's intern id (host uninterns it)
;;   <emit init>            ;; init value on the stack (gaps if non-scalar-i32)
;;   call <def_store>       ;; ($ns[name] = $.<munged> = val) ; leaves val
;; A non-scalar init (a collection / a fn value) makes (__vs-w-emit-node init)
;; gap → the whole def gaps to the JS arm (the integrator falls back to the
;; bare init-value module / the w4-fn module for an IRFn init — deliverable-3).
(defn emit-wat-def [mb node pos]
  (let [fidx (def-store-funcidx mb)]
    (if (< fidx 0)
      (__vs-w-gap)                                        ;; no def_store import in this frame → JS arm
      (do
        (vs.jit.wasm-builder/i32-const mb (def-name-id node))  ;; push name intern id
        (__vs-w-emit-node mb (def-init node))                  ;; push init value (gaps if non-scalar)
        (vs.jit.wasm-builder/wasm-buffer-call mb fidx)                         ;; def_store(nameId,val) → val
        :emitted))))

;; ── emit-wat-set-bang → IRSetBang ─────────────────────────────────────
;; (set! target val). The REAL lowering is the VALUE-position w5-emit-set-bang
;; (Lane 2-F), reached from the control-region body walk WITH a slot→machine-type env: a
;; LOCAL-target rebind emits the rhs + `local.tee <slot>` (ABI-free, the only
;; register-representable target). This emitNode-dispatch entry has NO env (it
;; is reached only by a top-level/recursed set! through __vs-w-emit-node), so it
;; cannot type the local.tee and stays a gap. A NON-local target (property store
;; (set! (.-p x) v) / var rebind) reaches a slab/heap object through the runtime
;; ABI — absent from the JIT import surface — and is dispositioned in
;; w5-emit-set-bang's comment. Unblock for the non-local case: slice-2 value-rep
;; + a runtime property/var store import.
(defn emit-wat-set-bang [mb node pos]
  (__vs-w-gap))

;; ── emit-wat-letfn → IRLetfn ──────────────────────────────────────────
;; (letfn [(f …) (g …)] body): mutual recursion = PRE-ALLOCATE a table slot
;; per fn-binding, emit each fn, PATCH the slots, then the body (§4b). Every
;; piece is the closure-block + shared-table + slab work of (1)-(3). → GAP
;; per-form to the JS arm, which evaluates letfn correctly (the JS-arm
;; emit-letfn is emitLet verbatim, jit.vs:798-799). Unblock: table-slot
;; pre-allocation + closure blocks + the body's emit-let (W27-5 owns IRLet).
(defn emit-wat-letfn [mb node pos]
  (__vs-w-gap))

;; ── w4-module-for — the native fixed-arity-fn module (the slice) ──────
;; Frame `(i32^n)→result` and emit the body as $entry. Reached by the gate
;; directly (and by the integrator's _emitWasmModuleBytes IRFn-root routing,
;; deliverable-3), NOT by emitNode dispatch (that's emit-wat-fn, above, which
;; gaps). A shape outside the native slice calls (__vs-w-gap), which THROWS
;; :wasm-gap so the caller falls back to JS — same control structure as
;; w5-module-for's body-emit gap.
;;
;; PARAM ABI. Params are call-site-untyped (the JS arm is all JS numbers), so
;; each is declared i32 and the body coerces per W27-7 (i32→f64 widen inside
;; w5-emit-as) — INTEGER args invoke value-exactly vs the JS arm. The param's
;; analyzer slot MUST equal its wasm param index (0..n-1) for the body's
;; local.get<slot> to address the right param — w4-params-dense? verifies (the
;; JS arm flags letfn params "may not be 0-based", jit.js:2233). The body must
;; have NO let/loop locals (slice-1: 0 declared locals, params only — a body
;; with inner bindings needs the param/local index SPLIT, deferred to the next
;; slice → gap). A non-numeric or nested-fn body gaps naturally (w5-emit-as →
;; w5-emit-typed → __vs-w-gap).
;;
;; SELF-SLOT FENCE — b1 (UNUSED-SELFSLOT DETECTION). The analyzer allocates a
;; NEGATIVE selfSlot to EVERY named fn (`fnName ? -(++counter) : null`,
;; analyzer.js) — whether or not the body ever calls itself. A self-reference
;; lowers to an IRLocal whose `slot` == that selfSlot (emit-local, jit.vs:185;
;; `(foo x)` is IRCall{fn: IRLocal(selfSlot)}). The OLD fence `(>= selfSlot 0)`
;; rejected EVERY named fn — 459/503 of the compiler's fns gap here first (the
;; measured Stage-3 blocker), even pure `(defn f [x] (+ x 1))` that never
;; recurses. b1 made the fence a BODY-USAGE check; b2 refines it to a
;; POSITION check. A self-reference in CALL position — `(foo x)` is
;; IRCall{fn: IRLocal(selfSlot)} — is pure self-recursion: it lowers to a
;; direct `call <own funcidx>` (call 0 in the single-func module root — NO
;; table, NO hidden param, determinism-safe; the design §4b machinery is
;; exclusively for fn-as-VALUE). A self-reference in VALUE position (the bare
;; slot passed/stored/returned) is a first-class closure → still gaps to the
;; fn-as-value row (b4). So the fence now admits a body whose self-refs are ALL
;; call-position (body-has-value-self-ref = false) and gaps a body with
;; ANY value-position self-ref. Anon / no-self-ref fns (b1) trivially pass.
;; Safety net unchanged: a VALUE-position self-ref reaches w5-emit-typed's
;; IRLocal slot<0 arm, which gaps — the fence is a precise early classify, not
;; a correctness dependency. A call-position self-recursive fn declares its
;; params f64 (w4-module-for, below) and emits the self-call via w5-emit-self-call.
;; W27-5 CONTROL INTEGRATION ("the next slice" the param-ABI note above
;; anticipated). The body-locals fence and the fn-level-recur fence are LIFTED:
;; a native fn may now carry let/loop locals AND a fn-level recur (the fn head
;; acting as an implicit loop over its params). w4-module-for declares the
;; body's locals (slots n.., dense after the n params — verified) via
;; w5-code-begin and, when a fn-level recur is present, wraps the body in a
;; `loop`/`br 0` back-edge driven by the control-region tail walk. The control-region walk
;; (w5-emit-as / w5-emit-tail) gaps NATURALLY on any non-scalar body part, so an
;; un-emittable shape still falls to the JS arm (validate-or-gap, the bundle
;; checks WebAssembly.validate before binding). NOTE containsRecur stops at
;; IRLoop/IRFn (jit.js:3399-3400), so a recur INSIDE a body loop is the loop's
;; own (handled by w5-emit-loop-value) — only a recur to the FN head reaches the
;; recur path here.
(defn w4-fixed-native? [node]
  (and (not (ir-params-nil? node))           ;; fixed-arity (not multi-arity)
       (= (closed-count node) 0)              ;; no closure capture
       (not (ir-variadic? node))                  ;; not variadic (no rest-arg)
       (not (__vs-w4-body-has-coll node))             ;; Lane-2B: a collection-CONSTRUCTING body calls the kernel coll ABI (vec_create/conj/…) → needs imports → the import-BEARING cfn-module-for frame, never the import-free w4/wfr/wmf framers
       (not (body-has-value-self-ref node))   ;; no VALUE-position self-ref (b1: none at all; b2: call-position only)
       (self-call-arity-ok node)              ;; b2: every self-call is monomorphic (argc==params); cross-arity (multi-arity body) gaps
       (w4-params-dense? node)))                       ;; param slot i == wasm param index i

;; STRICT native check for the funcref / cluster framers (wfr-module-for,
;; wmf-module-for). They declare 0 body locals and have NO loop back-edge — so,
;; unlike w4-module-for (which now declares body locals + wraps a fn-level recur
;; in a loop), they additionally require a body with NO let/loop locals and NO
;; fn-level recur. This is the EXACT predicate w4-fixed-native? was before the
;; W27-5 control integration above (the two extra fences moved here, where the
;; 0-locals / no-back-edge assumption still holds).
(defn w4-scalar-native? [node]
  (and (w4-fixed-native? node)
       (not (__vs-w4-contains-recur node))             ;; no fn-level recur (no loop wrapper here)
       (= (-vcount (w5-collect-pairs (ir-body node) (w5-env-empty) (-vempty))) 0)))  ;; no body let/loop locals

;; param slots are dense 0..n-1 (so a body local.get<slot> hits the right param)
(defn w4-params-dense? [node]
  (let [n (param-count node)]
    (loop [i 0]
      (if (< i n)
        (if (= (__vs-w4-param-slot node i) i) (recur (inc i)) false)
        true))))

;; env: each param slot → pbyte. Non-self-recursive: i32 (call-site-untyped;
;; the body widens as W27-7 proves — b1). Self-recursive: f64 (b2 — see
;; w4-module-for for why the self-call arg ABI forces f64).
(defn w4-param-env [node pbyte]
  (let [n (param-count node)]
    (loop [i 0 e (w5-env-empty)]
      (if (< i n)
        (recur (inc i) (w5-env-put e (__vs-w4-param-slot node i) pbyte))
        e))))

;; param slots 0..n-1 as a vector — the loop-var slots a fn-level recur feeds.
(defn w4-param-slots [n]
  (loop [i 0 v []] (if (< i n) (recur (inc i) (-vconj v i)) v)))

;; body let/loop locals as an indexed type-byte vector for wasm local indices
;; n..maxslot. Params occupy 0..n-1 (declared as function parameters); declared
;; locals start at wasm index n, so the analyzer's body slots (dense from n)
;; map 1:1. [] when the body has no let/loop bindings → w5-code-begin then emits
;; 0 local groups, BYTE-IDENTICAL to the old (code-begin mb 0). `pairs` is
;; w5-collect-pairs over the body (slots all ≥ n); a stray gap in the range gets
;; an unused i32 (w5-pairs-get default) — harmless, still validates.
(defn w4-body-local-bytes [pairs n]
  (let [np (-vcount pairs)]
    (if (= np 0)
      []
      (let [maxslot (loop [i 0 m (- n 1)]
                      (if (< i np)
                        (recur (inc i) (let [s (-vnth (-vnth pairs i) 0)] (if (> s m) s m)))
                        m))]
        (loop [s n v []] (if (<= s maxslot) (recur (inc s) (-vconj v (w5-pairs-get pairs s))) v))))))

(defn w4-module-for [mb node]
  (if (not (w4-fixed-native? node))                          ;; b3: RELAXED — admits body let/loop locals
    (__vs-w-gap)                                       ;; non-native fn shape → JS arm (lockdown)
    (let [n      (param-count node)
          body   (ir-body node)
          ;; recur? = a FN-LEVEL recur (recur targeting the fn head). containsRecur
          ;; stops at body loops, so this is NEVER a loop's own recur — only the
          ;; fn-as-implicit-loop case, where the params ARE the loop vars.
          recur? (__vs-w4-contains-recur node)
          ;; b2: a CALL-position self-recursive fn declares its params f64. A
          ;; countdown feed `(dec n)` / `(- n k)` is structurally f64 (W27-7
          ;; overflow-soundness widen), so i32 params would gap on the self-call
          ;; arg coercion (f64→i32 narrow); f64 accepts the integer call-site
          ;; arg AND every self-call arg (everything widens) and matches the JS
          ;; arm's double semantics exactly → value parity. The SAME reasoning
          ;; holds for a fn-level recur's arg feeds → params f64 when recur? too.
          self?  (body-uses-self-slot node)
          pbyte  (if (or self? recur?) 0x7c 0x7f)
          env0   (w4-param-env node pbyte)
          ;; rbyte: a recur fn's value is the JOIN of its NON-recur tail exits
          ;; (the loop result, recur arms → -1 skipped), exactly as
          ;; w5-emit-loop-value frames it; a plain fn's value is its body type.
          ;; A self-call SEEDS i32 (w5-call-mt's :else → -1 → i32) to break the
          ;; inference cycle; arith result is structural (fold-safe-lit), so the
          ;; seed JOINs away whenever a real f64 path reaches the result.
          rbyte  (let [r (if recur? (w5-tail-result-mt body env0) (w5-value-mt body env0))]
                   (if (= r -1) 0x7f r))
          ;; thread {selfSlot → rbyte} so the control-region self-call emitter returns the
          ;; fn's ACTUAL declared result type (self-recursion is monomorphic
          ;; with itself; selfSlot is negative so it never collides with a param).
          env    (if self? (w5-env-put env0 (ir-self-slot node) rbyte) env0)
          ;; body let/loop locals → wasm locals n..maxslot (see w4-body-local-bytes).
          pairs  (w5-collect-pairs body env0 (-vempty))
          lb     (w4-body-local-bytes pairs n)
          ptypes (loop [i 0 v []] (if (< i n) (recur (inc i) (-vconj v pbyte)) v))]
      (vs.jit.wasm-builder/header mb)
      (vs.jit.wasm-builder/type-section-one mb ptypes rbyte)   ;; §1d multi-param signature
      (vs.jit.wasm-builder/func-section-one mb)
      (vs.jit.wasm-builder/export-section-entry mb)            ;; $entry = the fn itself
      (let [positions (w5-code-begin mb lb)]                   ;; params + body let/loop locals
        (if recur?
          (do (w5-loop-open mb rbyte)                          ;; loop (result rbyte): br 0 ⇒ re-enter the fn head
              (w5-emit-tail mb body env rbyte 0 (w4-param-slots n))  ;; recur → local.set params (reverse) + br 0
              (vs.jit.wasm-builder/wasm-buffer-end mb))                 ;; fall through ⇒ the fn's value
          (w5-emit-as mb body env rbyte))                     ;; body via the W27-5/W27-7 typed walk
        (vs.jit.wasm-builder/code-end mb positions))
      :emitted)))

;; ── wfr-module-for — self-contained (IMPORT-FREE, HOSTLESS) funcref dispatch ─
;; The FOUNDATION of the §4b closure value-rep, proven WITHOUT the slab/import
;; pieces (1)-(3) of REGION functions. Frames a 2-func module where func0 = a
;; fixed-arity native ref-fn and func1 = $entry that takes the SAME params,
;; materializes ref-fn as a first-class VALUE — its LOCAL funcref-table index
;; (the import-free closure rep, zero captures) — and APPLIES it via
;; call_indirect against that table. PROVES the two halves the corpus's
;; value-position symrefs need: (a) fn → funcref-table entry (elem-section
;; installs func0 at table[0]); (b) value-call → call_indirect. No kernel
;; import, no slab: it runs under bare WebAssembly with an EMPTY importObject
;; (value-parity with the JS arm, see v_jit_wasm_symref_test). A non-native
;; ref-fn (multi-arity / capture / recur / variadic / body-locals) gaps —
;; those need the full closure block (the named residual). The integrator
;; generalizes $entry's synthesized forwarder into a real value-position
;; symref lowering (emit-wat-sym-ref's mb._fnTableEnv arm, the identical
;; i32.const <index> encoding) once whole-program funcidx assignment lands.
(defn wfr-module-for [mb ref-fn]
  (if (not (w4-scalar-native? ref-fn))                 ;; STRICT: 0 body locals, no fn-level recur (this framer declares neither)
    (__vs-w-gap)                                       ;; non-native ref-fn → JS arm
    (let [n      (param-count ref-fn)
          self?  (body-uses-self-slot ref-fn)
          pbyte  (if self? 0x7c 0x7f)
          env0   (w4-param-env ref-fn pbyte)
          body   (ir-body ref-fn)
          rbyte  (let [r (w5-value-mt body env0)] (if (= r -1) 0x7f r))
          env    (if self? (w5-env-put env0 (ir-self-slot ref-fn) rbyte) env0)
          ptypes (loop [i 0 v []] (if (< i n) (recur (inc i) (-vconj v pbyte)) v))]
      (vs.jit.wasm-builder/header mb)
      ;; ONE functype (i32^n)→rbyte, shared by func0 (ref-fn) and func1 ($entry
      ;; forwards the same signature). Result vec is [rbyte] (single result).
      (vs.jit.wasm-builder/type-section-many mb [[ptypes [rbyte]]])
      (vs.jit.wasm-builder/func-section-many mb [0 0])         ;; func0:type0, func1:type0
      (vs.jit.wasm-builder/table-section mb 1)                 ;; LOCAL funcref table, min 1
      (vs.jit.wasm-builder/export-func-at mb 1)                ;; $entry = func1
      (vs.jit.wasm-builder/elem-section mb 0 [0])              ;; table[0] = func0 (ref-fn)
      (let [cs (vs.jit.wasm-builder/code-section-begin mb 2)]
        ;; func0 — the ref-fn body (its params are locals 0..n-1).
        (let [b0 (vs.jit.wasm-builder/func-body-begin mb 0)]
          (w5-emit-as mb body env rbyte)
          (vs.jit.wasm-builder/func-body-end mb b0))
        ;; func1 — $entry: forward params, push ref-fn's funcref VALUE (table
        ;; index 0), call_indirect (type 0)(table 0). The i32.const 0 IS the
        ;; emit-wat-sym-ref fn-value rep; here synthesized (no whole-program
        ;; funcidx map yet), identical encoding.
        (let [b1 (vs.jit.wasm-builder/func-body-begin mb 0)]
          (loop [i 0] (when (< i n) (vs.jit.wasm-builder/local-get mb i) (recur (inc i))))
          (vs.jit.wasm-builder/i32-const mb 0)                 ;; funcref value = table index 0
          (vs.jit.wasm-builder/wasm-buffer-call-indirect mb 0 0)        ;; call_indirect (type 0)(table 0)
          (vs.jit.wasm-builder/func-body-end mb b1))
        (vs.jit.wasm-builder/code-section-end mb cs))
      :emitted)))

;; ── wmf-module-for — multi-func module + whole-program funcidx (the IRDef
;; framing KEYSTONE) ─────────────────────────────────────────────────────────
;; Frames ONE module hosting MANY native fns under a STABLE name→funcidx map.
;; The caller assigns funcidxs (sets mb._funcEnv = {name → idx}) with funcidx i
;; == fns[i]; the IRDef root drives that assignment (the integrator collects a
;; def's transitive sibling closure, sorts it stably, and exports the def as
;; $entry). A body call to a SIBLING — a name in mb._funcEnv — lowers to a DIRECT
;; `call <funcidx>` (w5-emit-call's funcEnv arm: NO table, NO call_indirect, NO
;; import), the closed-cluster lowering the callee-other census needs (W-B). The
;; cluster ABI is UNIFORM (f64^arity_i)→f64: every value widens to f64 (w5-coerce
;; i32→f64), so a sibling call's f64 result composes in arithmetic and in
;; float-literal-base mutual recursion WITHOUT an f64→i32 narrow (w5-coerce gaps
;; that). $entry = fns[entry-idx]. A NON-native fn, a DIRECT self-recursive fn
;; (its `call 0` self-emit mis-targets at idx≠0 — w4-single-func only), or a body
;; whose calls are not all sibling/intrinsic/native GAPS the whole cluster to the
;; JS arm. NAMED RESIDUAL: i32-result clusters + integer-`=`-base mutual recursion
;; (the if/compare arm infers i32 for a sibling call but it produces f64 → the
;; branch coercion gaps) — they need per-fn result inference with sibling seeding,
;; the follow-up the funcidx map now makes mechanical.
(declare wmf-module-for wmf-functypes wmf-typeidxs wmf-all-native?)

;; every fn must be a w4-native SCALAR fn AND non-(direct-)self-recursive (a
;; self-call emits `call 0`, correct only at funcidx 0 — a cluster places fns at
;; arbitrary indices, so direct self-recursion stays w4-single-func; MUTUAL
;; recursion uses sibling calls and is fine).
(defn wmf-all-native? [fns]
  (let [k (-vcount fns)]
    (loop [i 0]
      (if (< i k)
        (let [f (-vnth fns i)]
          (if (and (w4-scalar-native? f)               ;; STRICT: 0 body locals, no fn-level recur (cluster framer declares neither)
                   (not (body-uses-self-slot f)))
            (recur (inc i))
            false))
        true))))

;; one functype per fn: (f64^arity)→f64 (the uniform cluster ABI).
(defn wmf-functypes [fns]
  (let [k (-vcount fns)]
    (loop [i 0 out []]
      (if (< i k)
        (let [n  (param-count (-vnth fns i))
              ps (loop [j 0 v []] (if (< j n) (recur (inc j) (-vconj v 0x7c)) v))]
          (recur (inc i) (-vconj out [ps [0x7c]])))
        out))))

;; func i references type i.
(defn wmf-typeidxs [k]
  (loop [i 0 v []] (if (< i k) (recur (inc i) (-vconj v i)) v)))

(defn wmf-module-for [mb fns entry-idx]
  (if (not (wmf-all-native? fns))
    (__vs-w-gap)                                            ;; any non-native member → JS arm (cluster)
    (let [k (-vcount fns)]
      (vs.jit.wasm-builder/header mb)
      (vs.jit.wasm-builder/type-section-many mb (wmf-functypes fns))  ;; id 1
      (vs.jit.wasm-builder/func-section-many mb (wmf-typeidxs k))     ;; id 3
      (vs.jit.wasm-builder/export-func-at mb entry-idx)              ;; id 7 — $entry = fns[entry-idx]
      (let [cs (vs.jit.wasm-builder/code-section-begin mb k)]        ;; id 10
        (loop [i 0]
          (when (< i k)
            (let [f    (-vnth fns i)
                  env  (w4-param-env f 0x7c)                ;; all params f64
                  body (ir-body f)
                  b    (vs.jit.wasm-builder/func-body-begin mb 0)]   ;; 0 declared locals (params only)
              (w5-emit-as mb body env 0x7c)                 ;; body via the W27-5/7 typed walk, coerced f64
              (vs.jit.wasm-builder/func-body-end mb b))
            (recur (inc i))))
        (vs.jit.wasm-builder/code-section-end mb cs))
      :emitted)))

;; ══ REGION functions (wclo) — first-class closures as VALUES (Lane 2-E) ══
;; Extends wfr-module-for's IMPORT-FREE funcref dispatch (zero-capture) to the
;; three §4b shapes the BODY walk gapped (emit-wat-fn / -letfn / the IRLocal
;; slot<0 and IRSymRef funcidx<0 arms): (1) a fn applied as a VALUE inside a
;; body — a funcref param dispatched by call_indirect (apply2); (2) a CAPTURING
;; closure returned then applied — its captured slots ride as LEADING params of
;; the inner wasm func, supplied at the application site (adder); (3) letfn
;; mutual recursion — each binding PRE-ALLOCATED a funcref-table slot, a sibling
;; reference lowering to its compile-time table index, the call to call_indirect.
;;
;; ALL THREE STAY HOSTLESS — no slab, no kernel import, no linear memory. The key
;; observation that removes the design's (1)-(3) dependency for these shapes: a
;; runtime funcref is zero-capture (apply2's arg is a closed fn); a capture is
;; supplied at the STATICALLY-KNOWN application site ($entry pushes it as a
;; leading arg); and letfn sibling indices are compile-time constants. So the
;; whole closure value-rep collapses to (table-index + leading-capture-args),
;; which the existing LOCAL funcref table + active elem segment + call_indirect
;; (wasm_builder.vs, the wfr keystone) already express.
;;
;; The shared control-region walk emits the bodies (w5-emit-as); this region frames the
;; type/func/table/elem structure + the $entry orchestration and threads the
;; closure envs onto mb: mb._slotFnEnv (binding-slot → table index, a fn VALUE),
;; mb._funcrefParamSlots (a param holding a funcref → local.get + call_indirect),
;; mb._slotRemap (analyzer slot → dense wasm local index), mb._arityType (argc →
;; the structural (f64^argc)→f64 functype). EVERY one is absent on a production
;; WasmBuf → the control-region-walk probes return -1/false → emission is byte-identical to
;; the prior unconditional gap, so the Stage-3 fixed point is untouched.
(declare wclo-module-for wclo-apply-module-for wclo-capture-module-for
         wclo-letfn-module-for wclo-uniform-functypes wclo-emit-fn-body
         wclo-param-env wclo-dense-env wclo-letfn-typeidxs wclo-capture-dense?
         wclo-apply-maxar wclo-ho-ptypes wclo-apply-typeidxs wclo-ho-env)

;; uniform functypes for arities 0..maxar: (f64^k)→f64 at index k. call_indirect
;; checks STRUCTURAL functype equality at runtime, so a uniform table fn declared
;; (f64^k)→f64 links against any call_indirect of the same arity (wmf's ABI).
(defn wclo-uniform-functypes [maxar]
  (loop [k 0 out []]
    (if (<= k maxar) (recur (inc k) (-vconj out [(w5-vec-fill k 0x7c) [0x7c]])) out)))

;; emit one func body (0 declared locals — params only; uniform f64 result).
(defn wclo-emit-fn-body [mb fnode env]
  (let [b (vs.jit.wasm-builder/func-body-begin mb 0)]
    (w5-emit-as mb (ir-body fnode) env 0x7c)
    (vs.jit.wasm-builder/func-body-end mb b)))

;; declare a fn's params at f64 + remap analyzer param-slot i → dense wasm idx i
;; (so a non-0-based body — e.g. a letfn fn whose param is slot 2 — addresses
;; the right local). Returns the slot→f64 TYPE env (keyed by analyzer slot).
(defn wclo-param-env [mb fnode]
  (__vs-w-mb-fn-begin mb)
  (let [n (param-count fnode)]
    (loop [i 0 e (w5-env-empty)]
      (if (< i n)
        (let [s (__vs-w4-param-slot fnode i)]
          (__vs-w-mb-set-remap mb s i)
          (recur (inc i) (w5-env-put e s 0x7c)))
        e))))

;; identity env for slots 0..total-1 (the capture inner fn: captures ++ params
;; are ALREADY dense from 0, so no remap — slot == wasm local index).
(defn wclo-dense-env [mb total]
  (__vs-w-mb-fn-begin mb)
  (loop [i 0 e (w5-env-empty)] (if (< i total) (recur (inc i) (w5-env-put e i 0x7c)) e)))

;; dense HOST env for a returned closure's $clo body: captures at slots 0..capc-1
;; typed as slab offsets (w6-mt-host), + the uni sentinel so a host-call body types
;; as offsets. No remap (captures dense from 0). Used by wretclo-module-for.
(defn wretclo-cap-env [mb capc]
  (__vs-w-mb-fn-begin mb)
  (loop [i 0 e (w5-env-put (w5-env-empty) (w5-uni-sentinel) (w6-mt-host))]
    (if (< i capc) (recur (inc i) (w5-env-put e i (w6-mt-host))) e)))

;; ── (3) letfn — pre-allocated mutual-recursion table slots ───────────────
;; type index per fn = its param count (the uniform (f64^p)→f64); $entry → 0.
(defn wclo-letfn-typeidxs [node k]
  (loop [i 0 v []]
    (if (< i k) (recur (inc i) (-vconj v (param-count (letfn-fn node i)))) (-vconj v 0))))

(defn wclo-letfn-module-for [mb node]
  (let [k (letfn-count node)]
    (if (= k 0)
      (__vs-w-gap)
      (let [maxar (loop [i 0 m 0]
                    (if (< i k)
                      (let [p (param-count (letfn-fn node i))] (recur (inc i) (if (> p m) p m)))
                      m))]
        (mb-clo-init mb)
        (loop [i 0] (when (< i k) (mb-set-slot-fn mb (letfn-slot node i) i) (recur (inc i))))  ;; binding slot i → table index i (the PRE-ALLOCATION)
        (loop [a 0] (when (<= a maxar) (mb-set-arity-type mb a a) (recur (inc a))))
        (vs.jit.wasm-builder/header mb)
        (vs.jit.wasm-builder/type-section-many mb (wclo-uniform-functypes maxar))
        (vs.jit.wasm-builder/func-section-many mb (wclo-letfn-typeidxs node k))
        (vs.jit.wasm-builder/table-section mb k)
        (vs.jit.wasm-builder/export-func-at mb k)                  ;; $entry = func k (after the k fn bindings)
        (vs.jit.wasm-builder/elem-section mb 0 (w4-param-slots k)) ;; table[0..k-1] = func 0..k-1 (all installed BEFORE any body runs ⇒ mutual recursion)
        (let [cs (vs.jit.wasm-builder/code-section-begin mb (+ k 1))]
          (loop [i 0]
            (when (< i k)
              (let [fnode (letfn-fn node i) e (wclo-param-env mb fnode)]
                (wclo-emit-fn-body mb fnode e))
              (recur (inc i))))
          (let [b (vs.jit.wasm-builder/func-body-begin mb 0)]      ;; $entry: the letfn body (a call to a binding)
            (__vs-w-mb-fn-begin mb)
            (w5-emit-as mb (ir-body node) (w5-env-empty) 0x7c)
            (vs.jit.wasm-builder/func-body-end mb b))
          (vs.jit.wasm-builder/code-section-end mb cs))
        :emitted))))

;; ── (2) capturing closure — captured slots ride as LEADING params ────────
;; verify adder's params are slots 0..capc-1 and the inner fn's params are
;; capc..capc+pcount-1 — so the inner wasm func's params (captures ++ params)
;; are DENSE 0..total-1 and the body's local.get<slot> addresses them directly.
(defn wclo-capture-dense? [adder innerfn capc pcount]
  (and
    (loop [i 0] (if (< i capc) (if (= (__vs-w4-param-slot adder i) i) (recur (inc i)) false) true))
    (loop [j 0] (if (< j pcount) (if (= (__vs-w4-param-slot innerfn j) (+ capc j)) (recur (inc j)) false) true))))

(defn wclo-capture-module-for [mb node]
  (let [inner-call (__vs-w-call-fn node)               ;; (adder capArgs…)
        adder      (__vs-w-call-fn inner-call)          ;; the IRFn that RETURNS a closure
        innerfn    (ir-body adder)                 ;; adder's body = the returned closure
        capc       (param-count adder)          ;; # captured params (adder's params)
        appc       (ir-call-argc node)                  ;; # application args
        capargc    (ir-call-argc inner-call)]           ;; # capture args
    (if (or (not (= (__vs-w-type-key adder) 0x4e464e20))
            (not (= (__vs-w-type-key innerfn) 0x4e464e20))
            (ir-params-nil? innerfn) (ir-variadic? innerfn)
            (not (= capargc capc)))
      (__vs-w-gap)
      (let [pcount (param-count innerfn) total (+ capc pcount)]
        (if (or (not (= appc pcount)) (not (wclo-capture-dense? adder innerfn capc pcount)))
          (__vs-w-gap)
          (do
            (mb-clo-init mb)
            (mb-set-arity-type mb total total)
            (vs.jit.wasm-builder/header mb)
            (vs.jit.wasm-builder/type-section-many mb (wclo-uniform-functypes total))
            (vs.jit.wasm-builder/func-section-many mb [total 0])  ;; func0=inner closure (type total), func1=$entry (type 0 ()→f64)
            (vs.jit.wasm-builder/table-section mb 1)
            (vs.jit.wasm-builder/export-func-at mb 1)
            (vs.jit.wasm-builder/elem-section mb 0 [0])            ;; table[0] = the inner closure
            (let [cs (vs.jit.wasm-builder/code-section-begin mb 2)]
              (let [e (wclo-dense-env mb total)] (wclo-emit-fn-body mb innerfn e))   ;; the closure body: (captures ++ params)→result
              (let [b (vs.jit.wasm-builder/func-body-begin mb 0)]  ;; $entry: push captureArgs ++ appArgs, then table[0], call_indirect
                (__vs-w-mb-fn-begin mb)
                (loop [i 0] (when (< i capc) (w5-emit-as mb (call-arg inner-call i) (w5-env-empty) 0x7c) (recur (inc i))))
                (loop [i 0] (when (< i appc) (w5-emit-as mb (call-arg node i) (w5-env-empty) 0x7c) (recur (inc i))))
                (vs.jit.wasm-builder/i32-const mb 0)
                (vs.jit.wasm-builder/wasm-buffer-call-indirect mb total 0)
                (vs.jit.wasm-builder/func-body-end mb b))
              (vs.jit.wasm-builder/code-section-end mb cs))
            :emitted))))))

;; ── (1) higher-order application — a fn applied as a VALUE (funcref param) ─
(defn wclo-apply-maxar [node argc]                      ;; max param count over the fn-args (covers the call_indirect arities)
  (loop [i 0 m 0]
    (if (< i argc)
      (let [arg (call-arg node i)]
        (recur (inc i) (if (= (__vs-w-type-key arg) 0x4e464e20) (let [p (param-count arg)] (if (> p m) p m)) m)))
      m)))
(defn wclo-ho-ptypes [node argc]                        ;; the higher-order fn's param types: i32 for a fn-arg position, f64 else
  (loop [i 0 v []]
    (if (< i argc) (recur (inc i) (-vconj v (if (= (__vs-w-type-key (call-arg node i)) 0x4e464e20) 0x7f 0x7c))) v)))
(defn wclo-apply-typeidxs [node argc maxar]             ;; table fns by param count, then ho (type maxar+1), then $entry (type 0)
  (let [tfns (loop [i 0 v []]
               (if (< i argc)
                 (let [arg (call-arg node i)]
                   (if (= (__vs-w-type-key arg) 0x4e464e20) (recur (inc i) (-vconj v (param-count arg))) (recur (inc i) v)))
                 v))]
    (-vconj (-vconj tfns (+ maxar 1)) 0)))
(defn wclo-ho-env [mb ho node argc]                     ;; mark funcref params (i32) on the higher-order fn; identity remap
  (__vs-w-mb-fn-begin mb)
  (loop [i 0 e (w5-env-empty)]
    (if (< i argc)
      (let [s (__vs-w4-param-slot ho i) fn? (= (__vs-w-type-key (call-arg node i)) 0x4e464e20)]
        (when fn? (mb-set-funcref-param mb s))
        (recur (inc i) (w5-env-put e s (if fn? 0x7f 0x7c))))
      e)))
(defn wclo-apply-module-for [mb node]
  (let [ho (__vs-w-call-fn node) argc (ir-call-argc node) pc (param-count ho)]
    (if (or (not (= (__vs-w-type-key ho) 0x4e464e20))
            (ir-params-nil? ho) (ir-variadic? ho)
            (not (= argc pc)) (body-uses-self-slot ho))
      (__vs-w-gap)
      (let [tcount (loop [i 0 c 0]
                     (if (< i argc) (recur (inc i) (if (= (__vs-w-type-key (call-arg node i)) 0x4e464e20) (inc c) c)) c))]
        (if (= tcount 0)
          (__vs-w-gap)                                  ;; no fn-arg → not a higher-order application
          (let [maxar (wclo-apply-maxar node argc)]
            (mb-clo-init mb)
            (loop [a 0] (when (<= a maxar) (mb-set-arity-type mb a a) (recur (inc a))))
            (vs.jit.wasm-builder/header mb)
            (vs.jit.wasm-builder/type-section-many mb
              (-vconj (wclo-uniform-functypes maxar) [(wclo-ho-ptypes node argc) [0x7c]]))   ;; + the ho functype at index maxar+1
            (vs.jit.wasm-builder/func-section-many mb (wclo-apply-typeidxs node argc maxar))
            (vs.jit.wasm-builder/table-section mb tcount)
            (vs.jit.wasm-builder/export-func-at mb (+ tcount 1))      ;; $entry = func (tcount+1)
            (vs.jit.wasm-builder/elem-section mb 0 (w4-param-slots tcount))  ;; table[0..tcount-1] = the fn-args
            (let [cs (vs.jit.wasm-builder/code-section-begin mb (+ tcount 2))]
              (loop [i 0]                               ;; the fn-arg table funcs, in arg order
                (when (< i argc)
                  (when (= (__vs-w-type-key (call-arg node i)) 0x4e464e20)
                    (let [fa (call-arg node i) e (wclo-param-env mb fa)]
                      (wclo-emit-fn-body mb fa e)))
                  (recur (inc i))))
              (let [e (wclo-ho-env mb ho node argc)] (wclo-emit-fn-body mb ho e))  ;; the higher-order fn (call_indirect on its funcref params)
              (let [b (vs.jit.wasm-builder/func-body-begin mb 0)]    ;; $entry: push each arg (fn-arg → its table index; value → f64), wasm-buffer-call ho
                (__vs-w-mb-fn-begin mb)
                (loop [i 0 ti 0]
                  (when (< i argc)
                    (let [arg (call-arg node i)]
                      (if (= (__vs-w-type-key arg) 0x4e464e20)
                        (do (vs.jit.wasm-builder/i32-const mb ti) (recur (inc i) (inc ti)))
                        (do (w5-emit-as mb arg (w5-env-empty) 0x7c) (recur (inc i) ti))))))
                (vs.jit.wasm-builder/wasm-buffer-call mb tcount)
                (vs.jit.wasm-builder/func-body-end mb b))
              (vs.jit.wasm-builder/code-section-end mb cs))
            :emitted))))))

;; ── dispatcher (reached by _emitWasmModuleBytes for closure-bearing roots) ─
(defn wclo-module-for [mb node]
  (let [tn (__vs-w-type-key node)]
    (cond
      (= tn 0x4e4c464e) (wclo-letfn-module-for mb node)
      (= tn 0x4e43414c)
      (let [f (__vs-w-call-fn node)]
        (cond
          (and (= (__vs-w-type-key f) 0x4e43414c) (= (__vs-w-type-key (__vs-w-call-fn f)) 0x4e464e20))
          (wclo-capture-module-for mb node)            ;; ((adder cap…) app…) — nested-IIFE capture
          (= (__vs-w-type-key f) 0x4e464e20)
          (wclo-apply-module-for mb node)              ;; ((fn […] …) fn-arg val-arg) — higher-order apply
          :else (__vs-w-gap)))
      :else (__vs-w-gap))))

;; ══ REGION control — control, loops & statements (W27-5) ═════════════
;; emit-wat-do / -let / -loop / -recur, the typed control walk, and the
;; locals+result-aware framing (w5-module-for). APPEND-ONLY past this header.
;;
;; THE WALK. Two recursive functions mirror jit.vs's J27-5 split but emit
;; wasm bytes, NOT JS text, and — per the design's observation — wasm is
;; SIMPLER than the JS while+recur-flag lowering, so this does NOT replicate
;; jit.js's statement machinery (no _recur flag, no temp arrays, no IIFE):
;;   * w5-emit-typed [mb node env]  — VALUE position: leaves one value on the
;;     stack and RETURNS its machine-type byte (0x7f i32 / 0x7c f64).
;;   * w5-emit-tail  [mb node env rmt depth slots] — TAIL position of a loop:
;;     a recur lowers to (push args)·(local.set in REVERSE = simultaneous
;;     update, no temps)·(br <depth>) back to the loop head; a non-recur tail
;;     leaves the loop-result value and falls through `end` (the loop exit).
;; `depth` is the relative br index to the enclosing loop (0 directly inside
;; it, +1 per nested if/block) — threaded as a PARAM (like emitLoopTail's
;; depth), so NO jit.js module state is needed (recur is reached only through
;; this walk, never a bare emitNode dispatch; emit-wat-recur gaps).
;;
;; TYPES (the W27-5↔W27-7 integration). Every machine type comes from W27-7's
;; pure inference via the __vs_w5_*_mt bridges (root-machine-type / infer-type
;; over _w7Project), NOT a re-derived control-region inference. A loop binding's local
;; type is JOIN(init-type, recur-feed-types) — because W27-7 SOUNDLY widens an
;; unprovable int `+`/`inc` to f64 (overflow fidelity vs JS), a counter fed by
;; (+ i 1) is f64, while a pass-through bound (recur passes it unchanged) keeps
;; its i32 — so one loop carries genuinely mixed i32/f64 locals, the proof
;; that W27-7's unboxed ABI reaches loops. local idx == analyzer slot (dense
;; from 0, verified). Non-numeric shapes (collections/strings/value-= etc.)
;; have no register representation here → (__vs-w-gap) per-form to the JS arm.

(declare w5-module-for w5-form-result-byte w5-local-bytes w5-code-begin
         w5-emit-local-decls w5-runs w5-collect-pairs w5-pairs-get
         w5-env-empty w5-env-get w5-env-put w5-env-vec w5-vec-fill w5-vec-join-at
         w5-value-mt w5-tail-result-mt w5-let-env w5-loop-mts w5-loop-env
         w5-collect-recur-feeds w5-join-pos w5-join-skip
         w5-loop-open w5-br w5-coerce w5-emit-as w5-emit-typed w5-emit-literal
         w5-emit-call w5-emit-self-call w5-emit-if-value w5-emit-do-value w5-emit-let-value
         w5-emit-loop-value w5-loop-slots w5-emit-tail w5-emit-recur w5-emit-test
         w5-emit-compare w5-emit-arith w5-emit-bitwise w5-compare? w5-arith? w5-bitwise?
         w5-fold-safe-int-lit? w5-arith-rt w5-arith-rt-n w5-unary-rt w5-call-mt w5-emit-set-bang
         w5-typekey-call? w5-typekey-marker w5-typekey-slot? w5-typename-eq? w5-emit-typename-eq
         w5-emit-vector w5-emit-map w5-emit-set w5-emit-coll-item w5-emit-coll-key
         whp-emit whp-emit-call whp-node-native? whp-call-native? whp-body-native?
         whp-body-local-count whp-fi-g whp-fi-eq whp-fi-tr whp-fi-ls whp-fi-li
         whp-fi-lc whp-fi-p0 whp-fi-pn whp-fi-nt)

;; ── REGION host forward decls (the import-bearing interop/new ABI) ─────
;; w6-mt-host is the OFFSET sentinel machine-type (a slab value-block offset,
;; wasm-typed i32). w5-emit-typed's IRInterop/IRNew arms produce it; w5-value-mt
;; reports it. See the "host-interop ABI" sub-region (below emit-wat-interop)
;; for the full contract + the wh-fi-* funcidx map shared with runtime_abi.vs.
(declare w6-mt-host w6-mt-host-f64 w6-valtype w6-emit-interop w6-emit-new w6-emit-host-operand
         w6-string-literal? whost-param-env whost-local-bytes
         wh-fi-box-i32 wh-fi-box-f64 wh-fi-ic0 wh-fi-ic1 wh-fi-ic2
         wh-fi-ig wh-fi-in0 wh-fi-in1 wh-fi-in2)

;; ── wave 9 Act 2, lane E9 r6 unit 4 (2026-09-15): THE SLAB VECTOR BUILDER on this leg ──
;; ONE representation for the analyzer's accumulators and the emitter's vectors — the f1
;; block of the same name (program-runtime.wat: $accnew / $accpush / $accconj / $acc_seal,
;; serving every cut today) and kernel_collections.vs's `-acc-*` twins spell exactly this layout:
;;   HANDLE  'ACCB' 0x42434341 @0 · 2 @16 · data @24 (slot 0) · len @28 (slot 1)
;;   DATA    'vec ' 0x76656320 @0 · fill @16 (slot -2) · cap @20 (slot -1) · elements @24+4i
;; The data block IS a 'vec ' FORM whose count word is the FILL (slots written); a handle
;; sees len ≤ fill of them. `-acc-conj` is core's PERSISTENT conj on this rep: the receiver
;; is never written — a fresh handle shares the data block when the append fits in place
;; (len == fill, room left) and copies the first len slots otherwise — so a parent env two
;; sibling scopes extend (w5-env-put) keeps its own length. Growth doubles (10 → 2(n+1) …);
;; the old block is forgotten, never zeroed (rule 12). Every read and write is the frame
;; family (`__vs-frameCreate` / `__vs-frameSlotInt` / `__vs-frameSetSlotInt` — unit 3's
;; slot -6 / -2 precedent for the header words), so the twins run on the JS leg over a real
;; slab too (test/vs/slab_vec_builder_test.vs pins them against kernel_collections.vs's). On the JS leg the
;; emitter's vectors stay JS vectors: every vector site in this file goes through `-vempty` /
;; `-vconj` / `-vnth` / `-vcount`, which branch on `(-slab-leg?)` — the JS path verbatim.
;; MEASURED: the finish-line program's fourth stage stopped at core's `conj` from
;; `w5-env-put` (the alias fence refuses `conj`); the compile arm's memory on jit_wasm.vs
;; was 1,236 MiB of 10,240-B tail leaves and 832-B roots — one per accumulator.
(declare -slab-leg?)
(def -ACCB-TK 0x42434341)      ;; 'ACCB'
(def -ACC-VEC-TK 0x76656320)   ;; 'vec ' — the FORM_VEC typekey
(def -ACC-CAP0 10)             ;; 24 + 40 = 64 B: class 4 exactly
(defn -acc-handle? [x]
  ;; 2026-09-25 (THE LINK, gen-1): no `(< x 65536)` guard — a numeric compare on a HOST-typed operand takes
  ;; the coercion prelude, and the shipped (baked) emitter's prelude read a non-box as an INT32 box
  ;; (`i32.load(x+16)`: an ACCB handle's +16 word is 2, so every handle answered `< 65536` → false; MEASURED
  ;; probe8/11 under gen-1: `-vempty`'s block had the typekey, `-acc-handle?` said false, `-vnth` fell to
  ;; `nth`). Fixed at the root in w5-uni-unbox-f64 (this file, the 11:58 AM row) for the next generation's
  ;; emitter; this member's own body avoids the arm. A small raw int reads the slab header at +0 (in
  ;; bounds) and never equals 'ACCB'.
  (if (nil? x) false (if (= 0 x) false (= (__vs-frameSlotInt x -6) -ACCB-TK))))
(defn -acc-len [h] (__vs-frameSlotInt h 1))
(defn -acc-data [h] (__vs-frameSlotOff h 0))
(defn -acc-cap-for [m] (if (< (* m 2) -ACC-CAP0) -ACC-CAP0 (* m 2)))
;; a fresh data block: 'vec ' · fill 0 · cap · slots stale (written before read — fill bounds the reads)
(defn -acc-data-new [cap]
  (let [d (__vs-frameCreate -ACC-VEC-TK cap)]
    (__vs-frameSetSlotInt d -2 0)          ;; fill @+16 (frameCreate wrote cap there)
    (__vs-frameSetSlotInt d -1 cap)        ;; cap  @+20
    d))
;; a fresh handle over data d with length n
(defn -acc-handle-new [d n]
  (let [h (__vs-frameCreate -ACCB-TK 2)]
    (__vs-frameSetSlotOff h 0 d)
    (__vs-frameSetSlotInt h 1 n)
    h))
;; the first n slots of src (a data block or any FORM: slots @+24 either way) into a fresh
;; data block of capacity cap, fill n
(defn -acc-data-copy [src n cap]
  (let [d (-acc-data-new cap)]
    (loop [i 0]
      (when (< i n)
        (__vs-frameSetSlotInt d i (__vs-frameSlotInt src i))
        (recur (inc i))))
    (__vs-frameSetSlotInt d -2 n)
    d))
;; append x as element n: in place when d is a live 'vec ' data block whose fill is exactly n
;; with room left; else into a copy of the first n slots (doubled). Answers the data block
;; that now holds n+1 elements.
(defn -acc-append [d n x]
  (let [d2 (if (or (not (= (__vs-frameSlotInt d -6) -ACC-VEC-TK))
                   (not (= (__vs-frameSlotInt d -2) n))
                   (>= n (__vs-frameSlotInt d -1)))
             (-acc-data-copy d n (-acc-cap-for (inc n)))
             d)]
    (__vs-frameSetSlotInt d2 n x)
    (__vs-frameSetSlotInt d2 -2 (inc n))
    d2))
(defn -acc-empty [] (-acc-handle-new (-acc-data-new -ACC-CAP0) 0))
;; the PERSISTENT conj: a fresh handle; the receiver is never written
(defn -acc-conj [h x]
  (let [n (-acc-len h)]
    (-acc-handle-new (-acc-append (-acc-data h) n x) (inc n))))
;; element i, RAW (the slot ABI: the element's own word) — outside len is a gap, never a
;; silent read of a neighbour's slot.
;; 2026-09-25 (THE LINK, gen-1): the index takes a NUMERIC form before the frame read. The shipped
;; (baked) emitter's frame-read unbox knows ONE box kind (word0 = box_i32 -> @+16, else the value
;; itself), and a caller's loop counter that lives as a BOXED f64 under that emitter
;; (w4-body-local-bytes's `(loop [i 0 m (- n 1)] …)`: `r.bf` per iteration, passed by name through
;; -vnth) reached `__vs-frameSlotInt` as its box ADDRESS, so the load ran off linear memory
;; (MEASURED: `mini/nlet.vs` under gen-1 — ACC-NTH-H … i=0, then `out of bounds memory access`;
;; the corpus the same under w5-collect-pairs; the linked bytes decoded: `call r.bf · local.set 3`
;; in the caller, `word0 == box_i32 ? @+16 : the value` in this body). `(+ i 0.0)` takes the
;; coercion prelude, which has BOTH box arms (f64 @+16 / i32 @+16), and `bit-or` truncates to a
;; raw i32 index (probe21 nth-c's shape, decoded). Fixed at the root for the next generation's
;; emitter by w5-uni-unbox-i32's FLOAT64 arm (unit 30); this member's own body carries the form so
;; gen-1 — emitted by the baked emitter — reads the right slot too. Same form in -ir-slab-nth.
(defn -acc-nth [h i]
  (if (if (< i 0) true (>= i (-acc-len h)))
    (__vs-w-gap)
    (__vs-frameSlotInt (-acc-data h) (bit-or (+ i 0.0) 0))))
;; seal: the vector as a FORM of typekey tk — the data block itself when len == fill
;; (re-tagged; cap zeroed so no later push writes a sealed FORM), else an exact copy
(defn -acc-seal [h tk]
  (let [d (-acc-data h)
        n (-acc-len h)]
    (if (and (= (__vs-frameSlotInt d -2) n) (= (__vs-frameSlotInt d -6) -ACC-VEC-TK))
      (do (__vs-frameSetSlotInt d -6 tk)
          (__vs-frameSetSlotInt d -1 0)
          d)
      (let [b (-acc-data-copy d n n)]
        (__vs-frameSetSlotInt b -6 tk)
        (__vs-frameSetSlotInt b -1 0)
        b))))
;; the leg-branching vector vocabulary of this file — the JS path VERBATIM; on the slab leg a
;; builder handle takes the twins and any other rep (a sealed FORM, a kernel vec) core's own
;; op, which the f1 arms serve
(defn -vempty [] (if (-slab-leg?) (-acc-empty) []))
(defn -vconj [v x] (if (-slab-leg?) (if (-acc-handle? v) (-acc-conj v x) (conj v x)) (conj v x)))
(defn -vcount [v] (if (-slab-leg?) (if (-acc-handle? v) (-acc-len v) (count v)) (count v)))
(defn -vnth [v i] (if (-slab-leg?) (if (-acc-handle? v) (-acc-nth v i) (nth v i)) (nth v i)))
;; U31 (fix session, 2026-09-20): small SEQUENCES for the emitter's own data, leg-aware — an accumulator handle on the slab
;; leg (32 B handle + 64 B data, in-place append; f1's $fc / $fnth carry the 'ACCB' rung so `count` / `nth` read them),
;; a vector on the JS leg. A `[a b c]` LITERAL in emitter code lowers to vec_create + vec_conj_off — a kernel T_VEC whose
;; first conj allocates a 10 KB leaf — which is what made unit 13's inference (w13-project, w13-env-from-vec) allocate
;; hundreds of MB per form once unit 29's direct calls let it run.
(defn -v1 [a] (-vconj (-vempty) a))
(defn -v2 [a b] (-vconj (-vconj (-vempty) a) b))
(defn -v3 [a b c] (-vconj (-vconj (-vconj (-vempty) a) b) c))
(defn -v4 [a b c d] (-vconj (-vconj (-vconj (-vconj (-vempty) a) b) c) d))

;; ══ U39 (§5 Layer 1, fix session 2026-09-20): the per-member memo of the frame's param env and its body pairs ══════════
;; MEASURED (loop32 / eq64 on the mini32 pair, this box): wext-module-for computes wext-param-env FOUR times per member
;; (mark-scan-base, local-bytes, the two emit calls) and wuni-module-for wuni-param-env FIVE times; each is a w5-demote-env
;; fixpoint = two or more full-body w5-collect-pairs walks, each walk a w5-value-mt → expr-machine-type inference per binding;
;; local-bytes and mark-scan-base then walk the body AGAIN for the same [slot mt] pairs. Both are pure over the fn node, so
;; one computation per member is exact. The memo lives in the mb: four 'WBUF' slots (50 _w39ParamEnvFn · 51 _w39ParamEnv ·
;; 52 _w39PairsFn · 53 _w39Pairs) on the slab leg — the key is the fn node offset, the value an ACCB handle; -acc-conj is
;; PERSISTENT (a fresh handle, the receiver never written), so every consumer may w5-env-put onto the memoized env. The JS
;; leg memoizes the same values as host fields on the WasmBuf (U39b, the -wbh-w39-* twins): its emit is byte-for-byte the
;; old computation. A 50-slot frame (a cut over an older f1 $wbnew) answers nil → the old path.
;; U39b: the key is the fn node itself (an offset on the slab leg, the node on the JS leg); nil → 0, and 0 is never stored
;; and never matches — a fresh frame's slot 50/52 reads 0, so an unguarded 0 key would have "hit" slot 51/53's 0 as the env.
(defn -w39-key [fn] (if (nil? fn) 0 fn))
;; U39b: the JS-leg memo — the same four values as HOST FIELDS on the WasmBuf, identity-keyed by the fn node; the bake's
;; JS-leg emit gets the once-per-member saving too. JS-only (host property access): verdict-log gap rows keep them out of
;; the roster (the -wbh-* precedent); dies with the leg.
(defn -wbh-w39-get-param-env [mb fn] (if (identical? (.-_w39ParamEnvFn mb) fn) (.-_w39ParamEnv mb) nil))
(defn -wbh-w39-put-param-env [mb fn v] (set! (.-_w39ParamEnvFn mb) fn) (set! (.-_w39ParamEnv mb) v) v)
(defn -wbh-w39-get-pairs [mb fn] (if (identical? (.-_w39PairsFn mb) fn) (.-_w39Pairs mb) nil))
(defn -wbh-w39-put-pairs [mb fn v] (set! (.-_w39PairsFn mb) fn) (set! (.-_w39Pairs mb) v) v)
;; kslot 50 = the param env (vslot 51), kslot 52 = the body pairs (vslot 53); the JS leg dispatches on kslot to its twin
(defn -w39-memo-get [mb kslot vslot key0]
  (let [key (-w39-key key0)]
    (if (.-_wbSlab mb)
      (if (= key 0)
        nil
        (if (> (__vs-frameCount mb) 53)
          (let [k (__vs-frameSlotOff mb kslot)]
            (if (if (nil? k) false (if (= k 0) false (= k key))) (__vs-frameSlotOff mb vslot) nil))
          nil))
      (if (nil? key0)
        nil
        (if (= kslot 50) (-wbh-w39-get-param-env mb key0) (-wbh-w39-get-pairs mb key0))))))
(defn -w39-memo-put [mb kslot vslot key0 v]
  (let [key (-w39-key key0)]
    (if (.-_wbSlab mb)
      (when (if (= key 0) false (> (__vs-frameCount mb) 53))
        (__vs-frameSetSlotOff mb kslot key)
        (__vs-frameSetSlotOff mb vslot v))
      (when (not (nil? key0))
        (if (= kslot 50) (-wbh-w39-put-param-env mb key0 v) (-wbh-w39-put-pairs mb key0 v))))
    v))
;; the body's [slot mt] pairs under the frame's param env, once per member (env = that fn's memoized param env)
(defn -w39-body-pairs [mb fn env]
  (let [m (-w39-memo-get mb 52 53 fn)]
    (if (nil? m)
      (-w39-memo-put mb 52 53 fn (w5-collect-pairs (ir-body fn) env (-vempty)))
      m)))

;; ── env: a flat vector [slot byte slot byte …] (slot→machine-type) ───
(defn w5-env-empty [] (-vempty))
(defn w5-env-put [env slot byte] (-vconj (-vconj env slot) byte))
(defn w5-env-get [env slot]
  (let [n (-vcount env)]
    (loop [i 0]
      (if (< i n)
        (if (= (-vnth env i) slot) (-vnth env (+ i 1)) (recur (+ i 2)))
        0x7f))))                         ;; default i32 (a slot not in scope)
(defn w5-env-vec [env] env)              ;; already the flat shape the bridge wants

;; vs-in-vs uni-frame marker. wuni-module-for seeds the body env with this
;; sentinel slot → w6-mt-host so the type-INFERENCE (w5-value-mt / w5-call-mt)
;; agrees with the uni-frame EMISSION: every non-scalar-intrinsic call lowers to
;; call_named and produces a slab OFFSET, so its let-binding / if-join type must
;; be w6-mt-host (else w5-emit-as coerces 0xF0→0x7f and gaps the whole let body).
;; A negative slot far from selfSlot(-1)/_fnself; never collides with a real
;; param/let slot (≥0). Absent in every OTHER frame → w5-uni-env? false →
;; inference unchanged → those modules' bytes are byte-identical (fixed-point).
(defn w5-uni-sentinel [] -999)
(defn w5-uni-env? [env] (= (w5-env-get env (w5-uni-sentinel)) (w6-mt-host)))

;; P50 — the wic value-position IRSymRef arm's funcidx channel. The conditional
;; h.V getvar import's funcidx rides the member emit ENV under this sentinel key
;; (pure .vs — a new __vs_w_mark_* mb bridge is ratchet-blocked, rule 16).
;; ENCODING: value = (- -2 fi), always ≤ -2, because w5-env-get's absent-default
;; is 0x7f = 127 — a VALID funcidx; a raw fi in the env would make every keyless
;; module's symref arm emit `call 127`. Key -7020: clear of real slots (≥0),
;; selfSlot (small negatives), the -999 uni / -7000 host-frame sentinels, the
;; -8000.. demote range and the -2000000/-4000000 marker bases.
(defn w5-getvar-key [] -7020)
(defn w5-getvar-fi [env]
  (let [v (w5-env-get env (w5-getvar-key))]
    (if (<= v -2) (- -2 v) -1)))
(defn w5-getvar-env [env fi]
  (if (>= fi 0) (w5-env-put env (w5-getvar-key) (- -2 fi)) env))

;; W1/W2 keystone — the cursor-block funcidx channel (r.pb = curbase, r.ab =
;; curbase+1; conditional import, wic-cond idx 17 / the wuni cur? flag). Same
;; env-carried negative encoding + key discipline as the P50 getvar channel
;; above (key -7021: clear of real slots, selfSlot, -999/-7000 sentinels, the
;; -8000.. demote range and the marker bases).
(defn w5-cursor-key [] -7021)
(defn w5-cursor-fi [env]
  (let [v (w5-env-get env (w5-cursor-key))]
    (if (<= v -2) (- -2 v) -1)))
(defn w5-cursor-env [env fi]
  (if (>= fi 0) (w5-env-put env (w5-cursor-key) (- -2 fi)) env))

;; ── U45′ wide-call channel: u.d7's funcidx (u.d8 = +1; the conditional wuni import pair, the w7? flag). Same
;; env-carried negative encoding + key discipline as getvar (-7020) / cursor (-7021) / eq (-7022). Key -7023.
(defn w5-wide-key [] -7023)
(defn w5-wide-fi-d [env]
  (let [v (w5-env-get env (w5-wide-key))]
    (if (<= v -2) (- -2 v) -1)))
(defn w5-wide-env [env fi]
  (if (>= fi 0) (w5-env-put env (w5-wide-key) (- -2 fi)) env))

;; ── W1 eq-arm channel (w1-eq-bool-arms): the r.qe comparator funcidx ─────────
;; r.qe = runtime_str_eq_p (STRING_LEAF content-eq → raw 0/1; the conditional
;; import at eqbase, wic-cond idx 18 / the wuni eq? flag). Same env-carried
;; negative encoding + key discipline as the P50 getvar (-7020) / W1 cursor
;; (-7021) channels (a new mb-marker bridge is ratchet-blocked). Key -7022:
;; clear of real slots, selfSlot, -999/-7000 sentinels, the -8000.. demote
;; range and the -2000000/-4000000 marker bases.
(defn w5-eq-arm-key [] -7022)
(defn w5-eq-arm-fi [env]
  (let [v (w5-env-get env (w5-eq-arm-key))]
    (if (<= v -2) (- -2 v) -1)))
(defn w5-eq-arm-env [env fi]
  (if (>= fi 0) (w5-env-put env (w5-eq-arm-key) (- -2 fi)) env))

;; ── SLOT-REUSE COUNTER DEMOTION (recur-cluster fix) ──────────────────────────
;; The analyzer reuses a DEAD loop-counter slot for a later let binding. An f64
;; counter and an i32-valtype binding (e.g. a boxed-bool offset the loop returns)
;; cannot share one wasm local. The fix DEMOTES such a counter to a FLOAT-box
;; offset (w6-mt-host-f64) so the shared local is i32-valtype and BOTH accesses are
;; valid: the counter rides box_f64/f64.load (its `(+ i 1)` feed is f64 per
;; w5-arith-rt, so a float box is the CONSISTENT rep — never the box_i32-init /
;; box_f64-feed mix a plain w6-mt-host would give); the colliding binding stays its
;; own type; disjoint lifetimes ⇒ no corruption. The demote-set rides the env (a
;; per-slot sentinel at key range -8000.. — clear of real slots ≥0 and the
;; -999/-7000 sentinels); w5-loop-mts consults it, the frame's param-env embeds it
;; (so local-bytes AND emit agree). See docs/vs-in-vs/recur-cluster-slot-collision.md.
(defn w5-demote-marker [slot] (- -8000 slot))
(defn w5-demote? [env slot] (= (w5-env-get env (w5-demote-marker slot)) 1))
(defn w5-mark-demotes [env slots]
  (loop [i 0 e env]
    (if (< i (-vcount slots)) (recur (inc i) (w5-env-put e (w5-demote-marker (-vnth slots i)) 1)) e)))
;; demote an f64 binding on a collision slot → FLOAT-box offset. box_f64 is LOSSLESS
;; for EVERY f64 value (int counters AND float accumulators), so no counter-safety
;; restriction is needed — any f64 binding sharing a slot with an i32-valtype binding
;; is demoted. Non-f64 / non-demote-slot types pass through unchanged.
(defn w5-demote-type [env slot t]
  (if (and (= t 0x7c) (w5-demote? env slot)) (w6-mt-host-f64) t))

;; ── __vs-getTypeName grounding (B7): TYPE-KEY provenance tag ──────────────────
;; A node whose value is a NODE TYPE-KEY (the i32 @+0) comes from exactly two reads:
;; (__vs-w-type-key x) and (__vs-getTypeName x). The type-name `=` fold (w5-emit-call)
;; lowers (= <type-key> "<TypeName>") → i32.eq(key, NODE_<NAME>) ONLY for such a
;; type-key operand — NEVER for an arbitrary i32 that happens to be `=`-compared to a
;; node-name string (e.g. ir.vs vs-intern-fields-for's string PARAM `type-name`, which
;; is NOT a type-key and must stay host value-equality). w5-typekey-call? recognizes the
;; DIRECT call; for a let-bound `tn`, w5-let-env stamps the binding slot with an additive
;; env marker (w5-typekey-marker — based at -2000000-slot, far below the -999/-7000 fixed
;; sentinels AND the -8000-slot demote range, so it never collides for any realistic slot
;; count) that w5-typekey-slot? reads. The marker carries NO machine
;; type (the slot's type stays the 0x7f from the type recipe), so no existing env consumer
;; sees it → emission for every other binding is byte-identical (fixed-point safe).
(defn w5-typekey-call? [node]
  (and (= (__vs-w-type-key node) 0x4e43414c)            ;; IRCall
       (let [cn (-wcnm node)]
         (or (= cn "__vs-w-type-key") (= cn "__vs-getTypeName")))))
(defn w5-typekey-marker [slot] (- -2000000 slot))
(defn w5-typekey-slot? [env slot] (= (w5-env-get env (w5-typekey-marker slot)) 1))
;; iterate the demote-set to a FIXPOINT. Demoting an f64 binding can change a
;; DEPENDENT binding's inferred type, exposing a NEW f64/i32-valtype collision the
;; single pass missed (the large analyzer synth-*-fn bodies hit this cascade).
;; Re-mark from `base` with the accumulated slots until no collision remains
;; (bounded). A body with NO cascade stabilizes in one pass → the returned env is
;; byte-identical to the single-pass result, so every already-clean form is
;; unchanged (fixed-point safe).
(defn w5-vec-concat [a b]
  (loop [i 0 v a] (if (< i (-vcount b)) (recur (inc i) (-vconj v (-vnth b i))) v)))
(defn w5-demote-env [base body]
  (loop [m (w5-demote-slots body base) iter 0]
    (let [e  (w5-mark-demotes base m)
          m2 (w5-demote-slots body e)]            ;; collisions REMAINING under demote m (the cascade)
      (if (or (= (-vcount m2) 0) (>= iter 5))
        e
        (recur (w5-vec-concat m m2) (inc iter))))))

;; small vector helpers (no reliance on reduce-kv / max)
(defn w5-vec-fill [n x] (loop [i 0 v (-vempty)] (if (< i n) (recur (inc i) (-vconj v x)) v)))
(defn w5-vec-join-at [v i mt]
  (loop [k 0 out (-vempty)]
    (if (< k (-vcount v))
      (recur (inc k) (-vconj out (if (= k i) (w5-join-skip (-vnth v k) mt) (-vnth v k))))
      out)))
;; both VALUE arms present → equal keeps, else widen to f64.
;; join two value-position machine types. An OFFSET (w6-mt-host) joined with
;; anything → OFFSET: a scalar co-branch boxes (w5-coerce) so a mixed
;; offset/scalar `cond` types as a single offset result. Safe to apply
;; unconditionally — w6-mt-host only ever EMITS under a host frame (interop/new/
;; host-call); a non-host frame that infers it gaps the branch at emit anyway, so
;; no existing module's bytes change. Otherwise unchanged (equal → that type;
;; differ → f64 widen).
(defn w5-join-pos [a b]
  (cond (= a b) a
        ;; W3 — propagate a FLOAT-box offset (a normalized counter used in an
        ;; if-VALUE) so it does not collapse to raw f64 (the :else). Does NOT
        ;; change the offset+f64 → offset behavior for a plain (non-f64host) if.
        (or (= a (w6-mt-host-f64)) (= b (w6-mt-host-f64))) (w6-mt-host-f64)
        (or (= a (w6-mt-host)) (= b (w6-mt-host))) (w6-mt-host)
        :else 0x7c))
;; -1 == "no value here" (a recur arm); skip it in the join.
(defn w5-join-skip [a b] (cond (= a -1) b (= b -1) a (= a b) a
                               ;; W3 — a FLOAT-box offset absorbs an offset/f64/i32
                               ;; co-arm (the loop var stays a single FLOAT box).
                               (or (= a (w6-mt-host-f64)) (= b (w6-mt-host-f64))) (w6-mt-host-f64)
                               ;; W3 — offset + f64 → a FLOAT-box offset: the boxed-
                               ;; counter case (an offset init/feed mixed with an
                               ;; `(+ i 1)` f64 feed). Was w6-mt-host → unbox_i32
                               ;; misread the f64 box; now normalized so reads use
                               ;; f64.load. Only fires when an offset is present, so
                               ;; no scalar module is affected.
                               (and (= a (w6-mt-host)) (= b 0x7c)) (w6-mt-host-f64)
                               (and (= a 0x7c) (= b (w6-mt-host))) (w6-mt-host-f64)
                               (or (= a (w6-mt-host)) (= b (w6-mt-host))) (w6-mt-host)
                               :else 0x7c))

;; ── control-flow opcodes not in the Lane-0 builder (composed from the
;; public wb-byte/wasm-buffer-uleb — wasm_builder.vs is W-SUB-owned; see the gap
;; report: these belong promoted into the builder alongside if/else/end) ──
(defn w5-loop-open [mb result-byte]      ;; loop (result T): 0x03 <T>
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x03)
  (vs.jit.wasm-builder/wasm-buffer-byte mb result-byte) :ok)
(defn w5-br [mb depth]                   ;; br <relative-label>: 0x0c <uleb>
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x0c)
  (vs.jit.wasm-builder/wasm-buffer-uleb mb depth) :ok)

;; ── numeric typing (delegated to W27-7) ──────────────────────────────
;; VALUE-position machine type of any node, recursing through control so a
;; let/do/loop/if reports the type of the value it ultimately produces.
;; ── P50 — value-position IRSymRef recognizer (wic-cond idx 16) ────────────
;; Does this body contain an IRSymRef the control-region VALUE walk would reach? Gates the
;; conditional h.V getvar import in wic-module-for-impl. Traversal mirrors the
;; EMIT walk exactly: IRCall/IRRecur visit ARGS ONLY (a callee symref rides
;; w5-emit-call's static path, never the value walk); IRFn is SKIPPED (a value-
;; position closure lowers to u.mkclo — its body is reconstructed host-side,
;; never emitted in-module); IRThrow is SKIPPED (the value arm emits
;; `unreachable` without descending into the thrown expr). A symref in a shape
;; this walk skips leaves that member gapping exactly as today (fixed-point
;; safe); a hit only ever ADDS the one h.V import to a module containing a
;; member the arm serves. Members with no hit contribute nothing → every
;; existing module without the leaf is byte-identical.
(defn w5-valsym-scan [node]
  (let [tn (__vs-w-type-key node)]
    (cond
      (= tn 0x4e53594d) true                                     ;; IRSymRef in a visited (value) position
      (= tn 0x4e4c4554) (let [nb (nbinds node)]           ;; IRLet: bind inits + body
                          (if (loop [i 0]
                                (if (< i nb)
                                  (if (w5-valsym-scan (bind-init node i)) true (recur (inc i)))
                                  false))
                            true
                            (w5-valsym-scan (ir-body node))))
      (= tn 0x4e4c5020) (let [nb (nbinds node)]           ;; IRLoop: bind inits + body
                          (if (loop [i 0]
                                (if (< i nb)
                                  (if (w5-valsym-scan (bind-init node i)) true (recur (inc i)))
                                  false))
                            true
                            (w5-valsym-scan (ir-body node))))
      (= tn 0x4e494620) (or (w5-valsym-scan (ir-if-test node))   ;; IRIf
                            (w5-valsym-scan (ir-if-then node))
                            (w5-valsym-scan (ir-if-else node)))
      (= tn 0x4e444f20) (let [n (forms-count node)]        ;; IRDo forms
                          (loop [i 0]
                            (if (< i n)
                              (if (w5-valsym-scan (forms-nth node i)) true (recur (inc i)))
                              false)))
      (= tn 0x4e43414c) (let [n (ir-call-argc node)]               ;; IRCall: args ONLY (callee skipped)
                          (loop [i 0]
                            (if (< i n)
                              (if (w5-valsym-scan (call-arg node i)) true (recur (inc i)))
                              false)))
      (= tn 0x4e524543) (let [n (ir-call-argc node)]               ;; IRRecur args
                          (loop [i 0]
                            (if (< i n)
                              (if (w5-valsym-scan (call-arg node i)) true (recur (inc i)))
                              false)))
      (= tn 0x4e564543) (let [n (ir-vec-count node)]          ;; IRVector items
                          (loop [i 0]
                            (if (< i n)
                              (if (w5-valsym-scan (vec-item node i)) true (recur (inc i)))
                              false)))
      (= tn 0x4e534554) (let [n (ir-set-count node)]          ;; IRSet items
                          (loop [i 0]
                            (if (< i n)
                              (if (w5-valsym-scan (set-item node i)) true (recur (inc i)))
                              false)))
      (= tn 0x4e4d4150) (let [n (map-count node)]          ;; IRMap keys + vals
                          (loop [i 0]
                            (if (< i n)
                              (if (or (w5-valsym-scan (map-key node i))
                                      (w5-valsym-scan (map-val node i)))
                                true (recur (inc i)))
                              false)))
      (= tn 0x4e494e54) (if (w5-valsym-scan (ir-interop-target node))   ;; IRInterop: target + args
                          true
                          (let [n (interop-argc node)]
                            (loop [i 0]
                              (if (< i n)
                                (if (w5-valsym-scan (interop-arg node i)) true (recur (inc i)))
                                false))))
      (= tn 0x4e4e4557) (let [n (new-argc node)]           ;; IRNew args
                          (loop [i 0]
                            (if (< i n)
                              (if (w5-valsym-scan (new-arg node i)) true (recur (inc i)))
                              false)))
      (= tn 0x4e534221) (w5-valsym-scan (__vs-w-setbang-val node)) ;; IRSetBang: val (a symref TARGET gaps regardless)
      :else false)))

;; the per-fn recognizer over the body (wic-cond-recog idx 16).
(defn w5-body-has-valsym [f]
  (w5-valsym-scan (ir-body f)))

;; ── the VALUE-POSITION CLOSURE recognizer, native (wic-cond-recog idx 6 / wuni cl?) ──
;; Does this body materialize a closure that w5-emit-mkclo must emit — an IRFn in ANY
;; value position the typed walk reaches (tail / if / let / loop / do positions, call /
;; recur / new args, set! values, AND interop args)? Ported 2026-09-10 from jit_host.vs
;; wBodyHasValuefnBridge (the WP-3 unit) with ONE correction. The host walk skipped
;; EVERY IRInterop's args, on the grounds that a `.map`/`.reduce` lambda is host-built
;; by name and mkclo-ing it would import an unused u.C. But w6-emit-interop serves
;; exactly three shapes by name (uni-map-kind / uni-reduce-kind /
;; uni-mcn-kind ≥ 0) and emits every OTHER interop arg through
;; w6-emit-host-operand → w5-emit-typed, whose IRFn arm fires only with u.mkclo
;; imported — so a body like vs-asyncToVec's `(.then p (fn [items] …))` or
;; vs--set-disj-deep1's `(.filter arr (fn [m] …))` framed ONLY when a sibling body in
;; the same module carried the import: masked in every cluster and 96-wide S3 window,
;; exposed alone. MEASURED (clean bake 2026-09-10 3:45 AM ET): 8 core members gap
;; alone for this reason, the Tier-1.5 promote pass spent 25.9 min re-admitting them
;; in a 358-body cluster, and a one-body window promote disagreed 8→0. The rule here
;; mirrors the emit arm exactly — skip an interop's args ONLY where the emitter serves
;; the lambda by name — so the import decision and the emit decision agree per module
;; build (the WP-3 unit's own invariant). predcall / arrmap IRCalls (lambdas host-built
;; by name in w5-emit-uni-call) are skipped whole, as the host walk did. One
;; self-recursive walk over the w7i ref tables (the w7i-contains? shape); an IRFn is a
;; hit before descent, so its meta is never read.
(defn w5-valuefn-scan [node]
  (if (nil? node)
    false
    (let [tk (__vs-w-type-key node)]
      (cond
        (= tk 0) false
        (= tk 0x4e464e20) true                                     ;; IRFn in value position → u.mkclo
        (= tk 0x4e494e54)                                          ;; IRInterop
        (if (or (>= (uni-map-kind node) 0)
                (>= (uni-reduce-kind node) 0)
                (>= (uni-mcn-kind node) 0))
          (w5-valuefn-scan (ir-interop-target node))          ;; by-name HOF: its lambda is host-built
          (if (w5-valuefn-scan (ir-interop-target node))
            true
            (let [n (interop-argc node)]                   ;; every other interop: args are mkclo'd
              (loop [i 0]
                (if (< i n)
                  (if (w5-valuefn-scan (interop-arg node i)) true (recur (inc i)))
                  false)))))
        (and (= tk 0x4e43414c)                                     ;; IRCall served by name → skip whole
             (or (>= (uni-predcall-kind node) 0) (>= (uni-arrmap-kind node) 0)))
        false
        :else
        (let [nr (w7i-node-refs tk)
              hit (loop [i 0]
                    (if (>= i (-vcount nr))
                      false
                      (let [c (__vs-irGet node (-vnth nr i))]
                        (if (nil? c)
                          (recur (inc i))
                          (if (w5-valuefn-scan c) true (recur (inc i)))))))]
          (if hit
            true
            (let [sr (w7i-seq-refs tk)]
              (loop [i 0]
                (if (>= i (-vcount sr))
                  false
                  (let [c (__vs-irGet node (-vnth sr i))]
                    (if (nil? c)
                      (recur (inc i))
                      (let [k (ir-count c)
                            h (loop [j 0]
                                (if (>= j k)
                                  false
                                  (if (w5-valuefn-scan (__vs-irNth c j)) true (recur (inc j)))))]
                        (if h true (recur (inc i)))))))))))))))
;; the per-fn recognizer over the body (wic-cond-recog idx 6 / wuni cl?).
(defn w5-body-has-valuefn [f]
  (w5-valuefn-scan (ir-body f)))

;; ── W1/W2 keystone — cursor-op recognizer (wic-cond idx 17 / wuni cur?) ──────
;; Does this body contain a cursor core-call the r.pb/r.ab arms serve? Gates the
;; conditional cursor import block. Traversal mirrors w5-valsym-scan exactly
;; (IRFn skipped — a value-position closure body reconstructs host-side, where
;; CORE_IMPLS serves the cursor ops; IRThrow skipped). The IRCall arm checks the
;; CALLEE NAME (the op itself) then descends into args.
(defn w5-cursor-callee? [node]
  (let [cn (-wcnm node)]
    (or (= cn "cursor-peek-byte") (= cn "cursor-advance-byte")
        (= cn "cursor-pos") (= cn "cursor-at-end?")
        ;; loc/attach ride the same block gate (their dual-leg arms only need
        ;; curfi ≥ 0 as the flag; the r.pb/ab imports are harmless if unused —
        ;; the ac? precedent).
        (= cn "cursor-loc") (= cn "attach-loc"))))
(defn w5-cursor-scan [node]
  (let [tn (__vs-w-type-key node)]
    (cond
      (= tn 0x4e4c4554) (let [nb (nbinds node)]           ;; IRLet: bind inits + body
                          (if (loop [i 0]
                                (if (< i nb)
                                  (if (w5-cursor-scan (bind-init node i)) true (recur (inc i)))
                                  false))
                            true
                            (w5-cursor-scan (ir-body node))))
      (= tn 0x4e4c5020) (let [nb (nbinds node)]           ;; IRLoop: bind inits + body
                          (if (loop [i 0]
                                (if (< i nb)
                                  (if (w5-cursor-scan (bind-init node i)) true (recur (inc i)))
                                  false))
                            true
                            (w5-cursor-scan (ir-body node))))
      (= tn 0x4e494620) (or (w5-cursor-scan (ir-if-test node))   ;; IRIf
                            (w5-cursor-scan (ir-if-then node))
                            (w5-cursor-scan (ir-if-else node)))
      (= tn 0x4e444f20) (let [n (forms-count node)]        ;; IRDo forms
                          (loop [i 0]
                            (if (< i n)
                              (if (w5-cursor-scan (forms-nth node i)) true (recur (inc i)))
                              false)))
      (= tn 0x4e43414c) (if (w5-cursor-callee? node)               ;; IRCall: callee name + args
                          true
                          (let [n (ir-call-argc node)]
                            (loop [i 0]
                              (if (< i n)
                                (if (w5-cursor-scan (call-arg node i)) true (recur (inc i)))
                                false))))
      (= tn 0x4e524543) (let [n (ir-call-argc node)]               ;; IRRecur args
                          (loop [i 0]
                            (if (< i n)
                              (if (w5-cursor-scan (call-arg node i)) true (recur (inc i)))
                              false)))
      (= tn 0x4e564543) (let [n (ir-vec-count node)]          ;; IRVector items
                          (loop [i 0]
                            (if (< i n)
                              (if (w5-cursor-scan (vec-item node i)) true (recur (inc i)))
                              false)))
      (= tn 0x4e534554) (let [n (ir-set-count node)]          ;; IRSet items
                          (loop [i 0]
                            (if (< i n)
                              (if (w5-cursor-scan (set-item node i)) true (recur (inc i)))
                              false)))
      (= tn 0x4e4d4150) (let [n (map-count node)]          ;; IRMap keys + vals
                          (loop [i 0]
                            (if (< i n)
                              (if (or (w5-cursor-scan (map-key node i))
                                      (w5-cursor-scan (map-val node i)))
                                true (recur (inc i)))
                              false)))
      (= tn 0x4e494e54) (if (w5-cursor-scan (ir-interop-target node))   ;; IRInterop: target + args
                          true
                          (let [n (interop-argc node)]
                            (loop [i 0]
                              (if (< i n)
                                (if (w5-cursor-scan (interop-arg node i)) true (recur (inc i)))
                                false))))
      (= tn 0x4e4e4557) (let [n (new-argc node)]           ;; IRNew args
                          (loop [i 0]
                            (if (< i n)
                              (if (w5-cursor-scan (new-arg node i)) true (recur (inc i)))
                              false)))
      (= tn 0x4e534221) (w5-cursor-scan (__vs-w-setbang-val node)) ;; IRSetBang val
      :else false)))

;; the per-fn recognizer over the body (wic-cond-recog idx 17 / wuni cur?).
(defn w5-body-has-cursor [f]
  (w5-cursor-scan (ir-body f)))

;; ── W1 eq-arm recognizer (wic-cond-recog idx 18 / the wuni eq? flag) ─────────
;; A 2-arg `=` / `not=` / `__vs-eqStrict` call anywhere in the body → import
;; r.qe (the STRING content-eq leg of w5-emit-eq-typekey). SUPERSET of arm
;; firing by construction: the arm additionally gates on the uni flag + idem
;; operands + eq-arm-fi ≥ 0; a recognized-but-unfired site leaves r.qe as a
;; harmless unused import (the ac? precedent). Walker mirrors w5-cursor-scan.
(defn w5-eq-arm-callee? [node]
  (and (= (ir-call-argc node) 2)
       (let [nm (call-core-name node)]
         (or (= nm "=") (= nm "not=")
             (= (-wcnm node) "__vs-eqStrict")))))
(defn w5-eq-arm-scan [node]
  (let [tn (__vs-w-type-key node)]
    (cond
      (= tn 0x4e4c4554) (let [nb (nbinds node)]           ;; IRLet: bind inits + body
                          (if (loop [i 0]
                                (if (< i nb)
                                  (if (w5-eq-arm-scan (bind-init node i)) true (recur (inc i)))
                                  false))
                            true
                            (w5-eq-arm-scan (ir-body node))))
      (= tn 0x4e4c5020) (let [nb (nbinds node)]           ;; IRLoop: bind inits + body
                          (if (loop [i 0]
                                (if (< i nb)
                                  (if (w5-eq-arm-scan (bind-init node i)) true (recur (inc i)))
                                  false))
                            true
                            (w5-eq-arm-scan (ir-body node))))
      (= tn 0x4e494620) (or (w5-eq-arm-scan (ir-if-test node))   ;; IRIf
                            (w5-eq-arm-scan (ir-if-then node))
                            (w5-eq-arm-scan (ir-if-else node)))
      (= tn 0x4e444f20) (let [n (forms-count node)]        ;; IRDo forms
                          (loop [i 0]
                            (if (< i n)
                              (if (w5-eq-arm-scan (forms-nth node i)) true (recur (inc i)))
                              false)))
      (= tn 0x4e43414c) (if (w5-eq-arm-callee? node)               ;; IRCall: callee name + args
                          true
                          (let [n (ir-call-argc node)]
                            (loop [i 0]
                              (if (< i n)
                                (if (w5-eq-arm-scan (call-arg node i)) true (recur (inc i)))
                                false))))
      (= tn 0x4e524543) (let [n (ir-call-argc node)]               ;; IRRecur args
                          (loop [i 0]
                            (if (< i n)
                              (if (w5-eq-arm-scan (call-arg node i)) true (recur (inc i)))
                              false)))
      (= tn 0x4e564543) (let [n (ir-vec-count node)]          ;; IRVector items
                          (loop [i 0]
                            (if (< i n)
                              (if (w5-eq-arm-scan (vec-item node i)) true (recur (inc i)))
                              false)))
      (= tn 0x4e534554) (let [n (ir-set-count node)]          ;; IRSet items
                          (loop [i 0]
                            (if (< i n)
                              (if (w5-eq-arm-scan (set-item node i)) true (recur (inc i)))
                              false)))
      (= tn 0x4e4d4150) (let [n (map-count node)]          ;; IRMap keys + vals
                          (loop [i 0]
                            (if (< i n)
                              (if (or (w5-eq-arm-scan (map-key node i))
                                      (w5-eq-arm-scan (map-val node i)))
                                true (recur (inc i)))
                              false)))
      (= tn 0x4e494e54) (if (w5-eq-arm-scan (ir-interop-target node))   ;; IRInterop: target + args
                          true
                          (let [n (interop-argc node)]
                            (loop [i 0]
                              (if (< i n)
                                (if (w5-eq-arm-scan (interop-arg node i)) true (recur (inc i)))
                                false))))
      (= tn 0x4e4e4557) (let [n (new-argc node)]           ;; IRNew args
                          (loop [i 0]
                            (if (< i n)
                              (if (w5-eq-arm-scan (new-arg node i)) true (recur (inc i)))
                              false)))
      (= tn 0x4e534221) (w5-eq-arm-scan (__vs-w-setbang-val node)) ;; IRSetBang val
      :else false)))
(defn w5-body-has-eqarm [f]
  (w5-eq-arm-scan (ir-body f)))

(defn w5-value-mt [node env]
  (let [tn (__vs-w-type-key node)]
    (cond
      (= tn 0x4e444f20)   (let [n (forms-count node)]
                        (if (= n 0) 0x7f (w5-value-mt (forms-nth node (- n 1)) env)))
      (= tn 0x4e4c4554)  (w5-value-mt (ir-body node) (w5-let-env node env))
      (= tn 0x4e4c5020) (let [mts (w5-loop-mts node env)
                            e   (w5-loop-env node env mts)
                            r   (w5-tail-result-mt (ir-body node) e)]
                        (if (= r -1) 0x7f r))
      (= tn 0x4e494620)   (w5-join-pos (w5-value-mt (ir-if-then node) env)
                                    (w5-value-mt (ir-if-else node) env))
      ;; an IRLocal bound to a slab OFFSET (a host-typed let/loop local, or a host
      ;; param) reports w6-mt-host — w5-emit-typed reads the same env type, so
      ;; inference and emission agree (else expr-mt, which has no offset m-type,
      ;; mis-reports it i32 → coerce gaps the value-position read). Falls through
      ;; to expr-mt for a scalar local, so a non-host frame is byte-identical.
      (= tn 0x4e4c4f43) (let [et (w5-env-get env (ir-local-slot node))]
                         (cond (= et (w6-mt-host)) (w6-mt-host)
                               (= et (w6-mt-host-f64)) (w6-mt-host-f64)   ;; W3: a FLOAT-box counter local
                               :else (let [m (expr-machine-type node (w5-env-vec env))] (if (= m -1) 0x7f m))))
      (= tn 0x4e43414c) (w5-call-mt node env)        ;; control-operand-aware (mirrors w5-emit-call)
      ;; (set! <local> val) leaves the assigned value (local.tee), so its
      ;; value-position type IS the local's declared machine type (env lookup);
      ;; a non-local target gaps at emit, so the type is moot → i32 default.
      (= tn 0x4e534221) (let [target (__vs-w-setbang-target node)]
                           (if (= (__vs-w-type-key target) 0x4e4c4f43)
                             (w5-env-get env (ir-local-slot target))
                             0x7f))
      (= tn 0x4e494e54) (w6-mt-host)              ;; method/.-prop result rides the slab as an offset
      (= tn 0x4e4e4557)     (w6-mt-host)              ;; constructed value rides the slab as an offset
      ;; vs-in-vs uni frame: a value-position closure (IRFn → u.mkclo) materializes
      ;; as a slab OFFSET (the reconstructed-closure handle), so its machine type IS
      ;; w6-mt-host — exactly what w5-emit-mkclo produces. WITHOUT this, an IRFn falls
      ;; to expr-mt (0x7f i32); a closure-returning `if` (vs-comp: (if … (fn …) (fn …)))
      ;; then types its result i32, and w5-emit-if-value coerces each mkclo OFFSET
      ;; branch w6-mt-host→0x7f → w5-uni-unbox-i32 loads @handle+16 (handle ≥ HBASE) →
      ;; memory-access-OOB trap. Typing it w6-mt-host makes the if-JOIN + branch
      ;; coercion a no-op (= produced target). Gated on uni-env so every other frame
      ;; keeps the expr-mt path byte-for-byte (an IRFn value gaps there anyway).
      ;; LANE B4 (the M5-S3 SEVENTH wall): a value-position VECTOR literal in the
      ;; uni frame materializes as a slab ROOT offset (wuni-emit-vector → w6-mt-host),
      ;; so its machine type IS w6-mt-host — the same inference/emission agreement
      ;; rule as the IRFn/IRLocal/literal arms around this one. Without it the
      ;; vector fell to expr-mt (0x7f): a loop whose EXIT is a vector literal
      ;; (gsm res-loop's `[lines cur]`) typed rmt=0x7f — the recur co-arm is -1,
      ;; so no host join rescues it — the exit coerce host→0x7f i32.load@+16'd
      ;; the vec BLOCK and the fn boundary re-boxed that field via box_i32 → the
      ;; host decoded a NUMBER where a vec was built (`nth: can't apply to
      ;; number`, MEASURED by probe C/D 2026-07-02; a fn-body if-else vector is
      ;; unaffected — its self-call co-branch already joined to host, probe B).
      ;; Also corrects a let-BOUND vector literal (slot was typed 0x7f → the init
      ;; coerce unboxed the block). Declared local bytes are unchanged (w6-valtype
      ;; maps host→0x7f). Uni-env-gated: every other frame keeps expr-mt.
      ;; 2026-09-26 (S8): the MAP and SET literals take the same arm — wuni-emit-map / wuni-emit-set
      ;; return the root offset as w6-mt-host exactly as wuni-emit-vector does, and without the arm
      ;; they fell to expr-mt (0x7f). MEASURED on the base fixed point cf09c12b and the S8 gen-1:
      ;; `(let [u (let [a 1] {:x a})] u)` printed the map's ADDRESS as a number (107171488), and
      ;; `(:x u)` read nil — the init coerce took the offset for an i32 and the local re-boxed it.
      (and (or (= tn 0x4e564543) (= tn 0x4e4d4150) (= tn 0x4e534554)) (w5-uni-env? env)) (w6-mt-host)
      (and (= tn 0x4e464e20) (w5-uni-env? env)) (w6-mt-host)
      ;; P50: a VALUE-position symref under the wic getvar frame materializes as
      ;; a slab offset (the h.V result) — inference must agree with the
      ;; w5-emit-typed arm. Gated on the env's getvar funcidx key (only the wic
      ;; member env carries it, seeded from the module's idx-16 recognizer), so
      ;; every other frame keeps the expr-mt path byte-for-byte.
      (and (= tn 0x4e53594d) (>= (w5-getvar-fi env) 0)) (w6-mt-host)
      ;; vs-in-vs uni frame: a local (param / let-bound) is an offset, and a
      ;; nil/bool/string/keyword literal lowers to a boxed-or-interned offset
      ;; (w5-emit-literal). Typing them w6-mt-host makes the if-JOIN + let-binding
      ;; agree with emission. Gated on uni-env so EVERY other frame keeps the
      ;; original expr-machine-type path byte-for-byte (no inference drift).
      (and (= tn 0x4e4c4f43) (w5-uni-env? env)) (w5-env-get env (ir-local-slot node))
      (and (= tn 0x4e4c4954) (w5-uni-env? env)
           (let [k (ir-lit-kind node)] (or (= k 1) (= k 2) (= k 3) (= k 4) (= k 5)))) (w6-mt-host)
      ;; weq lane: a string/keyword literal is an interned slab offset (i32) — match
      ;; w5-emit-literal so inference and emission agree. Other literal kinds delegate
      ;; to the existing expr-mt path UNCHANGED (no byte change for int/float roots).
      ;; Reached only for NON-uni-env literals (the uni arm above takes uni-env first).
      (= tn 0x4e4c4954) (let [k (ir-lit-kind node)]
                           (if (or (= k 4) (= k 5)) 0x7f
                             (let [m (expr-machine-type node (w5-env-vec env))] (if (= m -1) 0x7f m))))
      :else           (let [m (expr-machine-type node (w5-env-vec env))]
                        (if (= m -1) 0x7f m)))))

;; the machine type of a call, derived the SAME way w5-emit-call emits it, so
;; inference (feeds/result/let-binding typing) and emission never disagree.
;; Crucially this does NOT route arith/unary operands through _w7Project (which
;; flattens an operand IRLoop/IRDo to :unknown) — it consults each operand via
;; w5-value-mt, so a nested-loop result feeding outer arithmetic types right.
(defn w5-call-mt [node env]
  (let [ss (call-self-slot node)]
    (if (< ss 0)
      ;; b2: a self-call's value type is the fn's declared result, threaded onto
      ;; the selfSlot env key by w4-module-for. During rbyte COMPUTATION the key
      ;; is absent → w5-env-get defaults i32 (the seed that breaks the cycle);
      ;; during EMISSION it is present → rbyte, so inference agrees with what
      ;; w5-emit-self-call produces (e.g. gcd's innermost if joins two self-calls
      ;; — both must read f64, not the i32 seed, or the branch coercion gaps).
      (w5-env-get env ss)
      (let [name (call-core-name node) cn (-wcnm node)]
        ;; the inference table lives in the four chain links below (split 2026-09-17, lane D)
        (w5-call-mt-num node env name cn)))))

;; ── w5-call-mt chain link 1/4: numeric / compare / arith / cursor-scalar / NaN-finite rows — arms 0..12 of the pre-split cond ──
;; Split 2026-09-17 (wave 9 Act 2, lane D): the one 320-line cond exceeded a jit_wasm window's
;; slab budget alone (A's demotion line). Arm ORDER and text are byte-preserved; a miss here
;; falls to the next link exactly as the original cond fell through. `argc` is re-read (a pure
;; irGet+irCount) so its raw-i32 typing is unchanged; `name`/`cn` ride in as the same offsets.
(defn w5-call-mt-num [node env name cn]
  (let [argc (ir-call-argc node)]
    (cond
      (and (= argc 2) (w5-compare? name)) 0x7f
      ;; = / not= produce an i32 0/1 (Lane WB typed-equality arm in
      ;; w5-emit-call); the result byte is i32 regardless of operand types so
      ;; loop-result / let-binding inference agrees with emission. (When the
      ;; operands aren't both i32 the emit arm gaps — but a gapped emit also
      ;; gaps the whole module, so the inferred type is moot.)
      ;; = / not= produce an i32 0/1 (w3-emit-eq) EXCEPT a uni-frame STRING/offset
      ;; `=` (no inline-i32 path, no int-literal operand) which w3-emit-eq lowers to
      ;; u.f2(<"="> a b) → a BOXED-BOOL offset (w6-mt-host). The inferred type MUST
      ;; match that emit (else a let-bound string-= reads as a raw i32 = its nonzero
      ;; offset = always-truthy — a value bug). Same condition as the emit arm. [W5]
      (and (= argc 2) (or (= name "=") (= name "not=")))
      (if (w5-uni-env? env)
        (let [a0 (call-arg node 0) a1 (call-arg node 1)
              m0 (expr-machine-type a0 env) m1 (expr-machine-type a1 env)
              ;; inline-i32? EXCLUDES a host-typed operand (w5-value-mt knows host;
              ;; expr-mt mis-reads a let-bound host local as i32) so inference
              ;; AGREES with the w3-emit-eq host→u.f2 routing above (a let-bound
              ;; string-= now types w6-mt-host, not 0x7f → no raw-offset misread).
              inline-i32? (and (not (= m0 -1)) (not (= m1 -1)) (not (= m0 0x7c)) (not (= m1 0x7c))
                               (not (= (w5-value-mt a0 env) (w6-mt-host)))
                               (not (= (w5-value-mt a1 env) (w6-mt-host))))
              int-lit? (or (and (= (__vs-w-type-key a0) 0x4e4c4954) (= (ir-lit-kind a0) 0))
                           (and (= (__vs-w-type-key a1) 0x4e4c4954) (= (ir-lit-kind a1) 0)))]
          (if (or inline-i32? int-lit?) 0x7f (w6-mt-host)))
        0x7f)
      ;; (not x): a RAW operand → i32 0/1 (Lane WB i32.eqz arm, 0x7f). A host
      ;; OFFSET operand (a predicate/interop result) → the wext/uni not-arm boxes
      ;; the result CANONICALLY (htruthy+eqz+boxBool → BOOL_FALSE/TRUE), so it
      ;; types w6-mt-host — letting it propagate through an `and`/`or` let-join
      ;; with another host-bool as an offset (not box_i32'd → htruthy-truthy). [W6]
      (and (= argc 1) (= name "not"))
      (if (= (w5-value-mt (call-arg node 0) env) (w6-mt-host)) (w6-mt-host) 0x7f)
      (and (= argc 2) (= name "/"))       0x7c
      (and (= argc 2) (w5-bitwise? name)) 0x7f
      (and (>= argc 2) (w5-arith? name))  (w5-arith-rt-n node argc env)   ;; UNIT 33: i32 iff EVERY operand is a fold-safe int literal
      (and (= argc 1) (or (= name "inc") (= name "dec"))) (w5-unary-rt (call-arg node 0) env)
      (and (= argc 1) (= name "-")) (w5-unary-rt (call-arg node 0) env)   ;; wave-6 lane K: unary minus
      (and (= argc 1) (= name "__vs-i32")) 0x7f   ;; Target-B B4: ToInt32 result is always i32
      ;; W1/W2 keystone: the cursor byte ops produce RAW i32 scalars (byte |
      ;; -1 | pos | 0/1) under a cursor-block frame — gated IDENTICALLY to
      ;; the emit arms (w5-cursor-fi ≥ 0 AND an idempotent reader operand;
      ;; a non-idem operand falls BOTH sides to the generic named-call →
      ;; w6-mt-host) so inference and emission agree.
      (and (>= (w5-cursor-fi env) 0)
           (str-idem-arg? (call-arg node 0))
           (or (and (or (= argc 1) (= argc 2)) (= cn "cursor-peek-byte"))
               (and (= argc 1) (or (= cn "cursor-advance-byte")
                                   (= cn "cursor-pos")
                                   (= cn "cursor-at-end?"))))) 0x7f
      (and (= argc 2) (= name "__vs-max")) 0x7f   ;; Target-B B4: Math.max → i32 (trunc of f64.max)
      ;; Target-B B4: NaN/finite test. A RAW-numeric operand → raw i32 0/1 (0x7f);
      ;; a HOST-OFFSET operand (boxed slab number at the reader/ir call sites) → the
      ;; emit arm boxes the i32 result to a BOOL offset, so inference matches
      ;; (w6-mt-host), exactly like the `not`/`__vs-isSym` arms above.
      (and (= argc 1) (= name "__vs-isNaN"))
      (if (= (w5-value-mt (call-arg node 0) env) (w6-mt-host)) (w6-mt-host) 0x7f)
      (and (= argc 1) (= name "__vs-qFinite"))
      (if (= (w5-value-mt (call-arg node 0) env) (w6-mt-host)) (w6-mt-host) 0x7f)
      :else (w5-call-mt-pred node env name cn))))

;; ── w5-call-mt chain link 2/4: the boxed-BOOL predicate + string-leaf rows (uni/host-frame → offset, else raw i32) — arms 13..31 of the pre-split cond ──
;; Split 2026-09-17 (wave 9 Act 2, lane D): the one 320-line cond exceeded a jit_wasm window's
;; slab budget alone (A's demotion line). Arm ORDER and text are byte-preserved; a miss here
;; falls to the next link exactly as the original cond fell through. `argc` is re-read (a pure
;; irGet+irCount) so its raw-i32 typing is unchanged; `name`/`cn` ride in as the same offsets.
(defn w5-call-mt-pred [node env name cn]
  (let [argc (ir-call-argc node)]
    (cond
      ;; Target-B B0: symbol test. In a uni/wext host-call frame the emit arm BOXES
      ;; the raw i32 0/1 → a canonical BOOL offset (so it propagates through an and/or
      ;; let-join as an offset, not box_i32'd → htruthy mis-read — the multi-operand
      ;; `and` mis-branch), so inference must AGREE (w6-mt-host). Any other frame keeps
      ;; the raw 0x7f. Mirrors the frame-aware `not` arm at 1750-1751.
      (and (= argc 1) (= name "__vs-isSym")) (if (or (w5-uni-env? env) (w5-host-frame? env)) (w6-mt-host) 0x7f)
      ;; Target-B B1: isStringLit boxes its raw i32 0/1 → BOOL offset in a host frame (like isSym).
      (and (= argc 1) (= name "__vs-isStringLit")) (if (or (w5-uni-env? env) (w5-host-frame? env)) (w6-mt-host) 0x7f)
      ;; Target-B B1: isGitPrefixNs — same boxed-BOOL result-type as isStringLit/isSym.
      (and (= argc 1) (= name "__vs-isGitPrefixNs")) (if (or (w5-uni-env? env) (w5-host-frame? env)) (w6-mt-host) 0x7f)
      ;; Target-B B1: isSpecialForm — same boxed-BOOL result-type.
      (and (= argc 1) (= name "__vs-isSpecialForm")) (if (or (w5-uni-env? env) (w5-host-frame? env)) (w6-mt-host) 0x7f)
      ;; Target-B B3 WAVE-9: strLen → boxed INT offset in a uni/host frame (the widened arm
      ;; boxes via r.bi funcidx 0; the host-route also returns an offset) — inference must
      ;; AGREE (w6-mt-host), mirroring isSym. Other frames keep raw 0x7f (they gap anyway;
      ;; the strfn path has its own str-groundable inference and never consults this).
      (and (= argc 1) (= name "__vs-strLen")) (if (or (w5-uni-env? env) (w5-host-frame? env)) (w6-mt-host) 0x7f)
      ;; Target-B B3-C1 tk-SPLIT: toStr/jsToString → offset in a uni/host frame whether the
      ;; discriminant arm fires (STRING → identity offset; else host-leg u.d1 → offset) or
      ;; the generic dispatcher serves the call (host results are offsets there) — same
      ;; posture as strLen. Other frames keep raw 0x7f (they gap; the strfn identity path
      ;; has its own str-groundable inference and never consults this). NB keyed on cn (the
      ;; RAW callee name): toStr/jsToString are NOT CORE_NAMES entries (intern.js), so
      ;; `name` (call-core-name) is '' for them.
      (and (= argc 1) (or (= cn "__vs-toStr") (= cn "__vs-jsToString")))
      (if (or (w5-uni-env? env) (w5-host-frame? env)) (w6-mt-host) 0x7f)
      ;; Target-B B3 WAVE-9: the str-block leaves → offsets in a uni/host frame whether the
      ;; widened arm fires (native reader call → STRING/BOOL offset) or the generic
      ;; dispatcher serves them (host results are offsets in these frames) — same posture
      ;; as strLen/isNaN. Other frames keep raw 0x7f (they gap).
      (and (= argc 1) (= name "__vs-mungeMethod")) (if (or (w5-uni-env? env) (w5-host-frame? env)) (w6-mt-host) 0x7f)
      (and (= argc 2) (or (= name "__vs-strStartsWith") (= name "__vs-j6StartsWith"))) (if (or (w5-uni-env? env) (w5-host-frame? env)) (w6-mt-host) 0x7f)
      (and (= argc 2) (= name "__vs-substr")) (if (or (w5-uni-env? env) (w5-host-frame? env)) (w6-mt-host) 0x7f)
      ;; WAVE-9 stage 3: the remaining str-block leaves — same posture (offsets either way).
      (and (= argc 3) (= name "__vs-strConcat3")) (if (or (w5-uni-env? env) (w5-host-frame? env)) (w6-mt-host) 0x7f)
      (and (= argc 3) (= name "__vs-strSlice")) (if (or (w5-uni-env? env) (w5-host-frame? env)) (w6-mt-host) 0x7f)
      (and (= argc 2) (or (= name "__vs-strEndsWith") (= name "__vs-strIncludes"))) (if (or (w5-uni-env? env) (w5-host-frame? env)) (w6-mt-host) 0x7f)
      (and (= argc 1) (or (= name "__vs-jsonStringify") (= name "__vs-j6Json"))) (if (or (w5-uni-env? env) (w5-host-frame? env)) (w6-mt-host) 0x7f)
      (and (= argc 1) (= name "__vs-symName")) (w6-mt-host) ;; Target-B B0: symbol NAME → STRING_LEAF/NIL offset
      (and (= argc 1) (= name "__vs-symNs"))   (w6-mt-host) ;; Target-B B0: symbol NS → STRING_LEAF/NIL offset
      (and (= argc 1) (= cn "__vs-kwName"))    (w6-mt-host) ;; Target-B P38: keyword NAME → STRING_LEAF offset (slab) or host-leg (cn: not a core id)

      ;; Target-B B1: pure-scalar type/coll predicates. The w5-emit-call arm
      ;; BOXES the raw i32 0/1 → a canonical BOOL offset in a uni/wext host frame
      ;; (so it propagates through an and/or let-join as an offset), so inference
      ;; must AGREE (w6-mt-host); any other frame keeps raw 0x7f. Mirrors isSym.
      (and (= argc 1) (or (= name "__vs-qNilish") (= name "__vs-isString") (= name "__vs-isStr")
                          (= name "__vs-isBoolean") (= name "__vs-qNotObject")))
      (if (or (w5-uni-env? env) (w5-host-frame? env)) (w6-mt-host) 0x7f)
      ;; Target-B B0 forms: isList/isVector box to a BOOL offset in host frames (like B1).
      ;; formCount: raw i32 ONLY when native arm fires (slab forms active); without,
      ;; the host bridge returns a slab offset (w6-mt-host) — gated to match.
      ;; formNth: slab offset in both paths (w6-mt-host). isList/isVector: bool slab.
      (and (= argc 1) (or (= name "__vs-isList") (= name "__vs-isVector")))
      (if (or (w5-uni-env? env) (w5-host-frame? env)) (w6-mt-host) 0x7f)
      ;; Target-B B1 form/keyword predicates: same boxed-BOOL-offset result-type as
      ;; isList/isVector (the native arm boxes; the host-call fallback also returns an
      ;; offset bool in uni/host frames — so w6-mt-host is correct either way).
      (and (= argc 1) (or (= name "__vs-isKeyword") (= name "__vs-isMap") (= name "__vs-isObject")
                          (= name "__vs-isJsArray") (= name "__vs-qIsArray") (= name "__vs-isArray")
                          (= name "__vs-qIsKwOrSym")))
      (if (or (w5-uni-env? env) (w5-host-frame? env)) (w6-mt-host) 0x7f)
      :else (w5-call-mt-node node env name cn))))

;; ── w5-call-mt chain link 3/4: the __vs-w-* IR-node accessor rows (scalar reads → i32, child reads → offset) — arms 32..41 of the pre-split cond ──
;; Split 2026-09-17 (wave 9 Act 2, lane D): the one 320-line cond exceeded a jit_wasm window's
;; slab budget alone (A's demotion line). Arm ORDER and text are byte-preserved; a miss here
;; falls to the next link exactly as the original cond fell through. `argc` is re-read (a pure
;; irGet+irCount) so its raw-i32 typing is unchanged; `name`/`cn` ride in as the same offsets.
(defn w5-call-mt-node [node env name cn]
  (let [argc (ir-call-argc node)]
    (cond
      ;; __vs-jsLen shares formCount's lowering (same pCount bridge) → same raw-i32 count
      ;; result-type, gated identically on slab-forms-active. B2 read leaf, #30 keystone.
      ;; __vs-len / __vs-alen are FOLDED IN (B2 SCALAR-READ cluster, #30): over a slab FORM
      ;; block they equal the form's element count == formCount (form_runtime.js wires
      ;; __vs_len → pCount; analyzer_scope.js wires __vs_alen → _scopePCount). Same raw-i32
      ;; count result-type, gated identically on slab-forms-active — inference MUST agree with
      ;; the emit arm (else the count leaf emits 0x7f but the let/if coerces it as w6-mt-host).
      ;; P25 purge: the form-read gate is HARD-WIRED ON (operator ruling 2026-07-23) —
      ;; the conjunct is deleted here AND in the sf?/r.sf import decision AND the
      ;; w_body_has_formread recognizer (jit.js), the same constant TRUE on all three.
      (and (= argc 1) (or (= name "__vs-formCount") (= name "__vs-jsLen")
                          (= name "__vs-len") (= name "__vs-alen"))) 0x7f
      ;; __vs-w-type-key / __vs-getTypeName → raw i32 type-key@+0 (so
      ;; (= (__vs-w-type-key x) NODE_<OP>) and (= (__vs-getTypeName x) "IRCall") type i32
      ;; and the typed-i32 type-name = arm lowers them to native i32.eq). Issue 2 / B7
      ;; node-read arm. __vs-getTypeName semantically returns a NODE-name STRING, but it is
      ;; consumed SOLELY as (= … "<TypeName>") type dispatch in jit.vs (audited: all 25
      ;; sites), so typing its result as the i32 type-key + folding the comparison string
      ;; to its NODE key is value-equivalent (a non-type-name string never folds — bridge
      ;; returns 0 — so it stays host-routed). Gated identically to __vs-w-type-key.
      (and (= argc 1) (or (= cn "__vs-w-type-key") (= cn "__vs-getTypeName"))) 0x7f
      ;; IRLiteral scalar slots — value@+24, kind@+28 (raw i32, like type-key@+0).
      (and (= argc 1) (or (= cn "ir-lit-int") (= cn "ir-lit-kind"))) 0x7f
      ;; B7 scalar (B5-independent) — IRCatch.bindSlot@+24 / IRInterop.kind@+24 /
      ;; IRLocal.slot@+24 → raw i32. IRLocal is a single-field shape [['slot' 'i32']]
      ;; (NODE_SHAPES), so its sole scalar is slot 0 @+24 — same offset/helper.
      (and (= argc 1) (or (= cn "__vs-w-catch-bindslot") (= cn "__vs-w-interop-kind")
                          (= cn "__vs-w-local-slot")
                          ;; B07 META migration: IRFn dedicated compile-time-meta scalars
                          ;; selfSlot@+36 / variadic@+40 → raw i32.
                          (= cn "__vs-w-fn-selfslot") (= cn "__vs-w-fn-variadic"))
                     ) 0x7f
      ;; single-child reads return a child node OFFSET (w6-mt-host, like __vs-formNth).
      ;; __vs-w-coll0 (B7-2) reads the slot-0 forms-list off → also w6-mt-host.
      ;; B7R-SINGLECHILD: __vs-w-throw-expr (IRThrow.expr@+24) / __vs-w-try-body (IRTry.body@+24,
      ;; the slot-0 body the @+28 let-body accessor could NOT serve) / __vs-w-interop-target
      ;; (IRInterop.target@+28) — always-present single-child refs → child OFFSET (w6-mt-host).
      (and (= argc 1) (or (= cn "ir-if-test") (= cn "ir-if-then") (= cn "ir-if-else")
                          (= cn "__vs-w-call-fn") (= cn "__vs-w-setbang-target")
                          (= cn "__vs-w-setbang-val") (= cn "__vs-w-let-body") (= cn "ir-body")
                          (= cn "__vs-w-throw-expr") (= cn "__vs-w-try-body")
                          (= cn "__vs-w-interop-target") (= cn "__vs-w-jsawait-expr")
                          (= cn "__vs-w-coll0"))) (w6-mt-host)
      ;; counts — ir-call-argc (IRCall.args@+28) / param-count (IRFn.params@+24) /
      ;; __vs-w-coll0-count (slot-0@+24): forms-list count@+16 → raw i32.
      ;; B7-3: __vs-w-coll1-count (slot-1@+28) / __vs-w-interop-args-count (slot-3@+36) — same count→i32.
      (and (= argc 1) (or (= cn "ir-call-argc") (= cn "param-count") (= cn "__vs-w-coll0-count")
                          (= cn "__vs-w-coll1-count") (= cn "__vs-w-interop-args-count"))) 0x7f
      ;; call-arg(node,i): IRCall.args[i] — args forms-list @+28 then formNth(i). w6-mt-host.
      ;; __vs-w-coll0-at(node,i) (B7-2): slot-0 forms-list[i] — same, field @+24. w6-mt-host.
      ;; B7-3: __vs-w-coll1-at (slot-1@+28) / __vs-w-interop-args-at (slot-3@+36) — same element→offset.
      (and (= argc 2) (or (= cn "call-arg") (= cn "__vs-w-coll0-at")
                          (= cn "__vs-w-coll1-at") (= cn "__vs-w-interop-args-at"))) (w6-mt-host)
      ;; Lane I / Lane Z (2026-09-10): the node-word primitive. nodeWord is a RAW i32 only where
      ;; its arm fires (a host-call/uni frame — the emit arm's mb-flag gate, mirrored env-side
      ;; exactly as the __vs-typeByte row below does); nodeWordRef is a slab offset either way
      ;; (the arm or the u.f2 decode), like the coll0-at rows above.
      (and (= argc 2) (= cn "__vs-nodeWord")
           (or (w5-uni-env? env) (w5-host-frame? env))) 0x7f
      (and (= argc 2) (= cn "__vs-nodeWordRef")) (w6-mt-host)
      ;; B13-1: __vs-w4-param-slot(node,i) = irGet(irNth(irGet(node,'params'),i),'slot') —
      ;; IRFn.params slot-0 forms-list @+24, element[i] (an IRLocal), then IRLocal.slot@+24.
      ;; A SCALAR i32 (the slot int), unlike coll0-at which returns the element OFFSET. 0x7f.
      (and (= argc 2) (= cn "__vs-w4-param-slot")) 0x7f
      :else (w5-call-mt-uni node env name cn))))

;; ── w5-call-mt chain link 4/4: the uni/host-frame primitive rows (typeByte … dt*), formNth, =/pred, the frame arms and the :else expr-mt fallback — arms 42..61 of the pre-split cond ──
;; Split 2026-09-17 (wave 9 Act 2, lane D): the one 320-line cond exceeded a jit_wasm window's
;; slab budget alone (A's demotion line). Arm ORDER and text are byte-preserved; a miss here
;; falls to the next link exactly as the original cond fell through. `argc` is re-read (a pure
;; irGet+irCount) so its raw-i32 typing is unchanged; `name`/`cn` ride in as the same offsets.
(defn w5-call-mt-uni [node env name cn]
  (let [argc (ir-call-argc node)]
    (cond
      ;; slab-Ref keystone (s2): __vs-typeByte → RAW i32 (the eve type-byte@+0) ONLY when
      ;; the native arm actually fires (a host-call/uni frame; hard-wired, P25 close). The
      ;; (= tb K) dispatch then lowers via the EXISTING typed-i32 = arm (native i32.eq) —
      ;; the b09 gate confirms `tb` rides as a raw i32. When the gate is OFF the arm does
      ;; NOT match here → falls through to the (w5-uni-env? env)/host-call arms below →
      ;; w6-mt-host (the uni host-call decode returns a slab offset), byte-identical to
      ;; production. The env-side frame check (w5-host-frame?/w5-uni-env?) mirrors the
      ;; emit arm's mb-flag gate (host-call-abi / uni-flag) so inference and
      ;; emission never disagree (mb is NOT in scope here — see w5-value-mt's signature).
      ;; P25 purge: the typebyte gate is HARD-WIRED ON (operator ruling 2026-07-23;
      ;; production-ON since B9-2c.5, VS_TYPEBYTE_ARM=0 opt-out retired) — the
      ;; conjunct is deleted here and in the emit arm, same flag both sides.
      (and (= argc 1) (= cn "__vs-typeByte")
           (w5-uni-env? env)) 0x7f   ;; wave-6 lane K: uni-only, mirrors w6k-arm-ok?
      ;; P25 close: the s2 __vs-isRef mt-parity clause RETIRED with its emit arm
      ;; (never-production — the gate it consulted is deleted; w1r owns isRef, and
      ;; its heapclass arm infers/boxes BOOL identically to the host-call decode).
      ;; B8-frame keystone (S4): __vs-scopeNextSlot → RAW i32 (the SFRAME nextSlot@+28)
      ;; ONLY when the native arm fires (a host-call/uni frame; the scope-frame gate
      ;; is HARD-WIRED ON at P25 purge).
      ;; When OFF the arm does NOT match here → falls through to the host-call arm →
      ;; w6-mt-host (the uni host-call decode returns the JS counter as an offset),
      ;; byte-identical to production. Mirrors the __vs-typeByte inference arm exactly;
      ;; the env-side frame check mirrors the emit arm's mb-flag gate so inference and
      ;; emission never disagree (mb is NOT in scope here — see w5-value-mt's signature).
      (and (= argc 1) (= cn "__vs-scopeNextSlot")
           (w5-uni-env? env)) 0x7f   ;; wave-6 lane K: uni-only, mirrors the emit arm
      ;; wave-6 lane Z: Lane R's slab-frame primitives — __vs-frameSlotInt / __vs-frameCount
      ;; are RAW i32 reads (their emit arms in w5-emit-uni-call return 0x7f); the other six
      ;; return offsets (the default host-call inference). Same env guard as the rows above
      ;; so inference and emission never disagree.
      (and (= argc 2) (= cn "__vs-frameSlotInt")
           (or (w5-uni-env? env) (w5-host-frame? env))) 0x7f
      (and (= argc 1) (= cn "__vs-frameCount")
           (or (w5-uni-env? env) (w5-host-frame? env))) 0x7f
      ;; B8-frame keystone: __vs-nsName → a slab STRING_LEAF OFFSET (w6-mt-host), NOT a
      ;; raw scalar (unlike scopeNextSlot's nextSlot) — the NSCTX name slot holds a
      ;; STRING_LEAF off (scope_native.js _str→anodeStr). ONLY when the native arm fires
      ;; (a uni/host-call frame; gate hard-wired ON); else → falls to the host-call arm →
      ;; w6-mt-host (the uni host-call decode returns the JS name boxed as an offset), so
      ;; on/off agree on the machine type. Mirrors the __vs-isRef inference arm (a
      ;; boxed-offset result), gated identically to the emit arm so the two never disagree.
      (and (= argc 1) (= cn "__vs-nsName")
           (or (w5-uni-env? env) (w5-host-frame? env))) (w6-mt-host)
      ;; ── Target-B B11/B9 (pure leaves) — alignUp RAW i32 / witPrimHas boxed-bool ──
      ;; __vs-alignUp → RAW i32 (the i32-arithmetic round-up result) in a host-call/uni
      ;; frame. P25 purge: the b11b9 gate is HARD-WIRED ON after the W27-7-fence
      ;; coercion fix (the emit arm's operands ride w5-emit-idx — see the emit arm);
      ;; inference and emission agree on 0x7f under the same frame conditions.
      (and (= argc 2) (= cn "__vs-alignUp")
           (or (w5-uni-env? env) (w5-host-frame? env))) 0x7f
      ;; __vs-witPrimHas → a boxed BOOL offset (w6-mt-host), like the B1 predicates: the
      ;; arm boxes the len/byte-compare disjunction. GROUNDED + RETIRED: fires unconditionally
      ;; in a uni/host frame (matching the unconditional emit arm), so inference and emission
      ;; always agree on the w6-mt-host boxed-bool result type.
      (and (= argc 1) (= cn "__vs-witPrimHas")
           (or (w5-uni-env? env) (w5-host-frame? env))) (w6-mt-host)
      ;; ── Target-B B12 (source-map) — SM_SEG reads ──
      ;; __vs-smCount + the 4 position readers (smGenLine/-GenCol/-SrcLine/-SrcCol)
      ;; return a RAW i32 (count@+16 / the record's position i32) ONLY when the native
      ;; arm fires (sm-active AND a host-call/uni frame). The op then uses these in
      ;; arithmetic (`(- gc pgc2)`, the loop counter), so 0x7f is correct. When OFF the
      ;; arm does NOT match → falls through to the host-call arm → w6-mt-host (the JS
      ;; bridge returns a boxed number offset), byte-identical to production. Env-side
      ;; frame check mirrors the emit arm's mb gate (mb not in scope here).
      ;; WP-7 (P25): the sm gate is HARD-WIRED ON — the flag was production-
      ;; constant true (62f3e854 flipped the default 2026-06-25; no env
      ;; opt-out, no test forces it off), so the conjunct is deleted here
      ;; and the __vs_w6_sm_active bridge + flag + setter are banked.
      (and (= argc 1) (= cn "__vs-smCount")
           (or (w5-uni-env? env) (w5-host-frame? env))) 0x7f
      (and (= argc 2) (or (= cn "__vs-smGenLine") (= cn "__vs-smGenCol")
                          (= cn "__vs-smSrcLine") (= cn "__vs-smSrcCol"))
           (or (w5-uni-env? env) (w5-host-frame? env))) 0x7f
      ;; __vs-smSrcFile → a STRING_LEAF OFFSET (w6-mt-host), like call-arg. The
      ;; op consumes it as a string (sources-dedup `=` + the sources-json builder), so
      ;; an offset is correct. Same w6-mt-host the OFF host-call path infers.
      (and (= argc 3) (= cn "__vs-smSrcFile")
           (or (w5-uni-env? env) (w5-host-frame? env))) (w6-mt-host)
      ;; ── Target-B B9 (STAGE-2c) — DTREG / DTSHAPE shape-registry reads ──
      ;; __vs-dregLookup → a DTSHAPE OFFSET (w6-mt-host), like __vs-smSrcFile / call-arg:
      ;; a slab block offset the dt* readers index off. __vs-dtTypeId/-dtFieldCount → RAW i32
      ;; (0x7f), the inline typeId@+16 / fieldCount@+20 fields. __vs-dtName / __vs-dtFieldName →
      ;; a STRING_LEAF OFFSET (w6-mt-host). All gated on a uni/host frame; inference
      ;; and emission agree by construction (the typeByte/sm* discipline). Env-side
      ;; frame check mirrors the emit arm's mb gate.
      ;; P25 purge: the b9-dreg gate is HARD-WIRED ON (operator ruling 2026-07-23;
      ;; production-ON since B9-2c.4, VS_B9_DREG_ARM=0 opt-out retired) — the
      ;; conjunct is deleted here and in the emit arms, same flag both sides.
      (and (= argc 2) (= cn "__vs-dregLookup")
           (or (w5-uni-env? env) (w5-host-frame? env))) (w6-mt-host)
      (and (= argc 1) (or (= cn "__vs-dtTypeId") (= cn "__vs-dtFieldCount"))
           (or (w5-uni-env? env) (w5-host-frame? env))) 0x7f
      (and (= argc 1) (= cn "__vs-dtName")
           (or (w5-uni-env? env) (w5-host-frame? env))) (w6-mt-host)
      (and (= argc 2) (= cn "__vs-dtFieldName")
           (or (w5-uni-env? env) (w5-host-frame? env))) (w6-mt-host)
      ;; __vs-nth / __vs-jsNth share formNth's lowering over a slab FORM block (element slab
      ;; offset @+24+i*4 → w6-mt-host); B2 SCALAR-READ cluster (#30). When the native arm is
      ;; OFF they fall to the uni/host host-call path, which ALSO returns a slab offset in
      ;; those frames (the (w5-uni-env? env)/(w5-host-frame? env) arms below already infer
      ;; w6-mt-host) — so this is value-type-stable on or off. Listed explicitly for parity
      ;; with __vs-formNth so inference and the emit arm never disagree. NB __vs-aget is NOT
      ;; here: it is polymorphic (numeric-index-over-form vs string-key-over-object) and does
      ;; NOT fold cleanly — see the emit-arm note + B02-status (deferred to the object-model
      ;; migration, hm_get_off).
      (and (= argc 2) (or (= name "__vs-formNth") (= name "__vs-nth")
                          (= name "__vs-jsNth")))   (w6-mt-host)
      ;; =/not=/zero?/pos?/neg? — an i32 0/1 (w3-emit-eq/-pred), matching the
      ;; new w5-emit-call arms so inference and emission never disagree.
      ;; (weq lane's =/not= arm is subsumed here — same arm, same 0x7f.)
      (and (= argc 2) (or (= name "=") (= name "not="))) 0x7f
      (and (= argc 1) (or (= name "zero?") (= name "pos?") (= name "neg?"))) 0x7f
      ;; vs-in-vs uni frame: any non-scalar-intrinsic call (host import /
      ;; sibling / core op routed through call_named) produces a slab OFFSET,
      ;; so inference must agree (w6-mt-host) — else the let/if coercion gaps.
      (w5-uni-env? env) (w6-mt-host)
      ;; wext host-call frame ONLY: an EXTERNAL call (host primitive / sibling /
      ;; core op — everything w5-emit-call's host-call arm lowers to u.d{argc})
      ;; yields a slab OFFSET. Gated on the env sentinel so cluster (wmf, f64
      ;; ABI) / kernel (w5k) / import-free inference is untouched.
      (and (w5-host-frame? env) (call-external node)) (w6-mt-host)
      :else (let [m (expr-machine-type node (w5-env-vec env))] (if (= m -1) 0x7f m)))))


;; TAIL-position result type of a loop body: the join of the NON-recur exits
;; (recur arms produce no value → -1 → skipped). Drives the loop result sig.
(defn w5-tail-result-mt [node env]
  (let [tn (__vs-w-type-key node)]
    (cond
      (= tn 0x4e524543) -1
      (= tn 0x4e494620)    (w5-join-skip (w5-tail-result-mt (ir-if-then node) env)
                                      (w5-tail-result-mt (ir-if-else node) env))
      (= tn 0x4e444f20)    (let [n (forms-count node)]
                         (if (= n 0) 0x7f (w5-tail-result-mt (forms-nth node (- n 1)) env)))
      (= tn 0x4e4c4554)   (w5-tail-result-mt (ir-body node) (w5-let-env node env))
      ;; W6 host-frame: a value-position tail exit (an IRLocal bound to an offset,
      ;; a host/sibling call, an interop) types as the host OFFSET (w6-mt-host) —
      ;; match w5-value-mt so the loop RESULT type agrees with the value the body
      ;; emits. Without this an offset exit (parse-ns-form's loop returns `ctx`;
      ;; parse-require's inner loop returns the add* result) is mis-typed i32 and
      ;; coerced offset→i32 via runtime_unbox → an OOB / garbage value-position
      ;; read. Gated on the host frame (only wext/uni set it), so every non-host
      ;; loop keeps the exact expr-machine-type byte path (fixed-point safe); a loop
      ;; whose exit was previously mis-typed was valid-but-WRONG, now corrected.
      (or (w5-host-frame? env) (w5-uni-env? env)) (w5-value-mt node env)
      :else            (let [m (expr-machine-type node (w5-env-vec env))]
                         (if (= m -1) 0x7f m)))))

;; env extended with a let's bindings (sequential: each init sees the prior).
;; B7: when a binding's init is a type-key read (w5-typekey-call?), ALSO stamp the
;; slot's type-key marker (additive — the machine-type put is unchanged), so the
;; type-name `=` fold recognizes a let-bound `tn` (the dominant getTypeName idiom:
;; (let [tn (__vs-getTypeName node)] … (= tn "IRCall") …)). The extra pair is a fresh
;; sentinel key no other consumer reads → byte-identical for every non-type-key let.
(defn w5-let-env [node env]
  (let [nb (nbinds node)]
    (loop [i 0 e env]
      (if (< i nb)
        (let [slot (ir-bind-slot node i)
              init (bind-init node i)
              e1   (w5-env-put e slot (w5-demote-type e slot (w5-value-mt init e)))
              e2   (if (w5-typekey-call? init) (w5-env-put e1 (w5-typekey-marker slot) 1) e1)]
          (recur (inc i) e2))
        e))))

;; a loop's per-binding FINAL machine types = JOIN(init-type, recur-feeds).
(defn w5-loop-mts [node env]
  (let [nb (nbinds node)
        p  (loop [i 0 e env inits (-vempty)]        ;; pass 1: init types + provisional env
             (if (< i nb)
               (let [mt (w5-value-mt (bind-init node i) e)]
                 (recur (inc i) (w5-env-put e (ir-bind-slot node i) mt) (-vconj inits mt)))
               (-v2 e inits)))
        prov  (-vnth p 0)
        inits (-vnth p 1)
        feeds (w5-collect-recur-feeds (ir-body node) nb prov (w5-vec-fill nb -1))]
    (loop [i 0 v (-vempty)]
      (if (< i nb)
        ;; DEMOTE an f64 loop var whose slot is reused by an i32-valtype binding →
        ;; FLOAT-box offset, so the shared wasm local is i32-valtype (see w5-demote-type).
        (recur (inc i) (-vconj v (w5-demote-type env (ir-bind-slot node i)
                                               (w5-join-skip (-vnth inits i) (-vnth feeds i)))))
        v))))

;; env extended with a loop's bindings at their FINAL (joined) types.
(defn w5-loop-env [node env mts]
  (let [nb (nbinds node)]
    (loop [i 0 e env]
      (if (< i nb) (recur (inc i) (w5-env-put e (ir-bind-slot node i) (-vnth mts i))) e))))

;; scan a loop body's tail positions for recurs; join each recur arg i's type
;; into feeds[i]. Does NOT descend into a nested IRLoop (its recurs are ITS
;; own); recur is tail-only, so only tail positions are scanned.
(defn w5-collect-recur-feeds [node bcount env feeds]
  (let [tn (__vs-w-type-key node)]
    (cond
      (= tn 0x4e524543)
      (loop [i 0 f feeds]
        (if (< i bcount)
          (recur (inc i) (w5-vec-join-at f i (w5-value-mt (call-arg node i) env)))
          f))
      (= tn 0x4e494620)
      (w5-collect-recur-feeds (ir-if-else node) bcount env
        (w5-collect-recur-feeds (ir-if-then node) bcount env feeds))
      (= tn 0x4e444f20)
      (let [n (forms-count node)]
        (if (= n 0) feeds (w5-collect-recur-feeds (forms-nth node (- n 1)) bcount env feeds)))
      (= tn 0x4e4c4554)
      (w5-collect-recur-feeds (ir-body node) bcount (w5-let-env node env) feeds)
      :else feeds)))

;; ── locals collection (for the frame) ────────────────────────────────
;; Walk the whole tree threading env; record [slot type] for every let/loop
;; binding (loop types via the same JOIN as emission → frame == emit).
(defn w5-collect-pairs [node env acc]
  (let [tn (__vs-w-type-key node)]
    (cond
      (= tn 0x4e4c4554)
      (let [nb (nbinds node)
            r  (loop [i 0 e env a acc]
                 (if (< i nb)
                   (let [slot (ir-bind-slot node i)
                         init (bind-init node i)
                         mt   (w5-demote-type e slot (w5-value-mt init e))]   ;; demote f64 on a collision slot
                     (recur (inc i) (w5-env-put e slot mt)
                            (-vconj (w5-collect-pairs init e a) (-v2 slot mt))))
                   (-v2 e a)))]
        ;; 2026-09-25 (THE LINK, gen-1): the packed env / accumulator come back out of the -v2 as OFFSETS (a raw
        ;; __vs-frameSlotOff of the pack's data), not through -vnth — whose i32 read boxes an offset element as
        ;; `r.bi(offset)`, an INT32 box around the handle that the twins see through and core's `count` refused
        ;; (MEASURED: gen-2's core.vs, `program/cnt < wmulti-max-slot`, the pairs handle arriving boxed). -v2 always
        ;; answers a handle on the slab leg; a vector (no slab) keeps nth.
        (w5-collect-pairs (ir-body node)
                          (if (-acc-handle? r) (__vs-frameSlotOff (-acc-data r) 0) (nth r 0))
                          (if (-acc-handle? r) (__vs-frameSlotOff (-acc-data r) 1) (nth r 1))))
      (= tn 0x4e4c5020)
      (let [nb  (nbinds node)
            mts (w5-loop-mts node env)
            e2  (w5-loop-env node env mts)
            a1  (loop [i 0 a acc]
                  (if (< i nb) (recur (inc i) (-vconj a (-v2 (ir-bind-slot node i) (-vnth mts i)))) a))
            a2  (loop [i 0 a a1]
                  (if (< i nb) (recur (inc i) (w5-collect-pairs (bind-init node i) env a)) a))]
        (w5-collect-pairs (ir-body node) e2 a2))
      (= tn 0x4e494620)
      (w5-collect-pairs (ir-if-else node) env
        (w5-collect-pairs (ir-if-then node) env
          (w5-collect-pairs (ir-if-test node) env acc)))
      (= tn 0x4e444f20)
      (let [n (forms-count node)]
        (loop [i 0 a acc] (if (< i n) (recur (inc i) (w5-collect-pairs (forms-nth node i) env a)) a)))
      (= tn 0x4e43414c)
      (let [n (ir-call-argc node)]
        (loop [i 0 a acc] (if (< i n) (recur (inc i) (w5-collect-pairs (call-arg node i) env a)) a)))
      (= tn 0x4e524543)
      (let [n (ir-call-argc node)]
        (loop [i 0 a acc] (if (< i n) (recur (inc i) (w5-collect-pairs (call-arg node i) env a)) a)))
      :else acc)))

(defn w5-pairs-get [pairs slot]
  (loop [i 0]
    (if (< i (-vcount pairs))
      (if (= (-vnth (-vnth pairs i) 0) slot) (-vnth (-vnth pairs i) 1) (recur (inc i)))
      0x7f)))

;; Like w5-pairs-get but returns -1 (not the 0x7f i32 default) when `slot` is
;; ABSENT — so a caller can tell "no binding at this slot" from "an i32 binding".
;; Returns the FIRST match (the same binding w5-pairs-get / the local-decl picks).
(defn w5-pairs-get-opt [pairs slot]
  (loop [i 0]
    (if (< i (-vcount pairs))
      (if (= (-vnth (-vnth pairs i) 0) slot) (-vnth (-vnth pairs i) 1) (recur (inc i)))
      -1)))

;; Coerced machine type for a let/loop binding's local.set, accounting for SLOT
;; REUSE. The analyzer reuses a DEAD slot (e.g. a loop var, dead after its loop)
;; for a later binding. When `slot` is ALSO bound INSIDE `init` (a loop/let var)
;; with a DIFFERENT machine type, the wasm local was DECLARED at that inner
;; binding's type (w5-collect-pairs visits it BEFORE this binding, w5-pairs-get
;; first-wins) — e.g. an f64 counter. THIS binding's value (the loop's i32 result)
;; must then be coerced to that declared type or the module is invalid
;; ("local.set expected f64, found i32"). i32→f64 is lossless across the boolean/
;; offset range, so the read-back coercion is value-safe. Returns the binding's
;; own type when there is NO collision, so every non-colliding binding is
;; byte-identical (fixed-point safe).
;; the coercion target for a let binding: its value type, DEMOTED to a FLOAT-box
;; offset when its slot is a demote slot AND the binding is f64 (a colliding f64
;; let binding — e.g. an arith/let-result reusing a dead slot a non-f64 binding
;; also uses). An i32 binding on a demote slot is unchanged (it already fits the
;; i32-valtype local the demoted f64 binding's box made). See w5-demote-type.
(defn w5-binding-mt [init slot e]
  (w5-demote-type e slot (w5-value-mt init e)))

;; indexed vector of type-bytes, one per local slot 0..maxslot ([] if none).
(defn w5-local-bytes [node]
  (let [pairs (w5-collect-pairs node (w5-env-empty) (-vempty))
        np    (-vcount pairs)]
    (if (= np 0)
      []
      (let [maxslot (loop [i 0 m -1]
                      (if (< i np) (recur (inc i) (let [s (-vnth (-vnth pairs i) 0)] (if (> s m) s m))) m))]
        (loop [s 0 v []] (if (<= s maxslot) (recur (inc s) (-vconj v (w5-pairs-get pairs s))) v))))))

(defn w5-form-result-byte [node] (w5-value-mt node (w5-env-empty)))

;; ── typed local-decls + a code-begin whose positions code-end accepts ──
;; wasm_builder.vs/code-begin only declares homogeneous i32 locals; mixed
;; i32/f64 (the typed loop) needs a per-type decl vector. Compose it from the
;; public wb-* writers and return the SAME [sec-size content-start body-size
;; body-start] positions vector so vs.jit.wasm-builder/code-end backpatches it
;; unchanged. (Inherits Lane-0's single-byte size cap → :overflow on large
;; bodies; reported, not worked around.)
(defn w5-runs [bytes]                    ;; run-length: [[count type] …]
  (let [n (-vcount bytes)]
    (loop [i 0 acc []]
      (if (< i n)
        (let [b   (-vnth bytes i)
              end (loop [j (+ i 1)] (if (and (< j n) (= (-vnth bytes j) b)) (recur (+ j 1)) j))]
          (recur end (-vconj acc [(- end i) b])))
        acc))))
(defn w5-emit-local-decls [mb local-bytes]
  (if (= (-vcount local-bytes) 0)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)        ;; 0 local-decl groups
    (let [groups (w5-runs local-bytes)]
      (vs.jit.wasm-builder/wasm-buffer-uleb mb (-vcount groups))
      (loop [i 0]
        (when (< i (-vcount groups))
          (vs.jit.wasm-builder/wasm-buffer-uleb mb (-vnth (-vnth groups i) 0))    ;; count
          (vs.jit.wasm-builder/wasm-buffer-byte mb (-vnth (-vnth groups i) 1))    ;; type
          (recur (inc i))))))
  :ok)
;; FIXED-WIDTH 5-byte size placeholders, consistent with
;; wasm_builder.vs/code-begin — the SAME positions vector is consumed by
;; vs.jit.wasm-builder/code-end, which now backpatches both as 5-byte LEBs.
;; Lifts the single-byte 127-byte cap for the typed (mixed-locals) framing.
(defn w5-code-begin [mb local-bytes]
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x0a)          ;; code section id
  (let [sec-size-pos (wasm-buffer-length mb)]
    (vs.jit.wasm-builder/wasm-buffer-fixed5 mb)           ;; sec-size placeholder (5B)
    (let [content-start (wasm-buffer-length mb)]
      (vs.jit.wasm-builder/wasm-buffer-byte mb 0x01)      ;; func vec count = 1
      (let [body-size-pos (wasm-buffer-length mb)]
        (vs.jit.wasm-builder/wasm-buffer-fixed5 mb)       ;; body-size placeholder (5B)
        (let [body-start (wasm-buffer-length mb)]
          (w5-emit-local-decls mb local-bytes)
          [sec-size-pos content-start body-size-pos body-start])))))

;; WIDE code-section framing (5-byte backpatched sizes) — for a frame whose fn
;; body can exceed 127 B (the wext host-call frame: the reader/scope spine has
;; large nested-cond bodies). Identical layout to w5-code-begin but each size is
;; a fixed 5-byte ULEB128 placeholder, so code-end-wide can patch ANY u32 size
;; instead of gapping the whole module at 128 B. Only wext-module-for uses these.
(defn w5-code-begin-wide [mb local-bytes]
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x0a)          ;; code section id
  (let [sec-size-pos (wasm-buffer-length mb)]
    (vs.jit.wasm-builder/wasm-buffer-uleb5-ph mb)         ;; 5-byte sec-size placeholder
    (let [content-start (wasm-buffer-length mb)]
      (vs.jit.wasm-builder/wasm-buffer-byte mb 0x01)      ;; func vec count = 1
      (let [body-size-pos (wasm-buffer-length mb)]
        (vs.jit.wasm-builder/wasm-buffer-uleb5-ph mb)     ;; 5-byte body-size placeholder
        (let [body-start (wasm-buffer-length mb)]
          (w5-emit-local-decls mb local-bytes)
          [sec-size-pos content-start body-size-pos body-start])))))
(defn code-end-wide [mb positions]
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x0b)          ;; end opcode
  (let [end-pos       (wasm-buffer-length mb)
        sec-size-pos  (-vnth positions 0)
        content-start (-vnth positions 1)
        body-size-pos (-vnth positions 2)
        body-start    (-vnth positions 3)
        body-size     (- end-pos body-start)
        sec-size      (- end-pos content-start)]
    (vs.jit.wasm-builder/patch-uleb5 mb body-size-pos body-size)
    (vs.jit.wasm-builder/patch-uleb5 mb sec-size-pos sec-size)
    :ok))

;; ── the framing entry (module-for delegates here) ────────────────────
(defn w5-module-for [mb node]
  (let [result-byte (w5-form-result-byte node)
        local-bytes (w5-local-bytes node)]
    (vs.jit.wasm-builder/header mb)
    (vs.jit.wasm-builder/type-section-void mb result-byte)
    (vs.jit.wasm-builder/func-section-one mb)
    (vs.jit.wasm-builder/export-section-entry mb)
    (let [positions (w5-code-begin mb local-bytes)]
      (__vs-w-emit-node mb node)
      (vs.jit.wasm-builder/code-end mb positions))
    :emitted))

;; ── coercion + emit-as (mirror wasm_numtype.vs coerce/emit-as) ────────
;; w5-uni-unbox-i32 — INLINE unbox of a boxed-INT32 slab offset (on the stack) to
;; a raw i32: the payload sits at off+16 (runtime.vs), so it is one i32.load — NO
;; import (the same idiom w5-emit-apply-fold uses for its loop bound). Lets a host
;; number (an offset) feed a raw numeric op (< / + / loop bound) in the uni frame.
;;
;; BUG PASS UNIT 12 (wave 9 Act 2, 2026-09-19) — the unbox is DISCRIMINATED. The plain
;; off+16 read assumed every host-mt value feeding a raw i32 is a box_i32: true while a
;; sibling's result crossed a host trampoline that boxed it, FALSE on the baked pair where
;; a sibling is a direct `call <funcidx>` returning its raw offset — vs.ir/vs-emit-children's
;; FORM list fed __vs-irCallCreate through this read and its COUNT (2) landed in the IRCall's
;; args slot (peeked at the cut: node+28 = 2), so every `=` / `not=` read argc 0 and gapped
;; "variadic". Now: value >= memory.size*65536 -> the value (a raw scalar never faults);
;; word0 = box_i32 -> the payload @+16 (the old read, exactly); anything else (a list / node
;; / NIL / string block) -> its offset. Holds the value in the derived i32 truthiness scratch
;; (numbox+1, the w5-anode-push-ref-n / w5-emit-test slot — straight-line, never interleaved:
;; the operand is already on the stack when this runs). An unmarked frame (s < 1) keeps the
;; old six bytes. The cut-time twin for pairs emitted before this is p23-bake-boot's
;; uzp-unbox rewrite (`i32.const 16 ; i32.add ; i32.load 2 0` -> `call program/uzp ; nop`).
;;
;; BUG PASS UNIT 30 (wave 9 Act 2, 2026-09-20) — the FLOAT64 arm. Unit 12's discriminator knew
;; ONE box kind: word0 = box_i32 -> @+16, anything else -> the offset. A loop counter that lives
;; as a BOXED f64 (the uni frame's `f64.lt · f64.add · box ctor` idiom, tag 0xf6f6f6f6) fell to
;; the "anything else" arm, so the box POINTER became the index and `forms-nth`'s load
;; ran off the end of linear memory (the carry-#26 pair: corpus-emit 0/10, every corpus file
;; dying in `w5-forms-nth < w5-collect-pairs < w5-demote-slots < w5-demote-env`). The shadowed
;; pairs never showed it because their by-name handoffs went through `$uzp`, which has both
;; arms. Now the inline unbox mirrors `$uzp` (program-runtime.wat) exactly: word0 = box_i32 ->
;; i32 @+16 · word0 = box_f64 (TYPEKEY-FLOAT64, -151587082) -> i32.trunc_f64_s (f64 @+16) ·
;; anything else -> the offset. The trunc traps on NaN / out-of-range like $uzp's: this is the
;; INDEX / COUNT seam, its domain is the caller's, and a trap there is a correct loud wall.
;; p23-bake-boot's unit-30a rewrite matched the ONE-arm shape; the two-arm shape below no
;; longer matches it, which is the point — the arm lives in the producer.
(defn w5-uni-unbox-i32 [mb]
  (let [s (+ (numbox-scratch mb) 1)]         ;; derived i32 scratch (numbox+1)
    (if (< s 1)
      (do (vs.jit.wasm-builder/i32-const mb 16)      ;; unmarked frame → the plain payload read
          (vs.jit.wasm-builder/i32-add mb)
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x28)      ;; i32.load
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x02)      ;;   align = 2 (4-byte)
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00))     ;;   offset = 0
      (do (vs.jit.wasm-builder/local-tee mb s)                  ;; [v]            s := v
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                     ;; [v >= memory.size*65536]
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/local-get mb s)                  ;; not a slab address → the value itself
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (vs.jit.wasm-builder/local-get mb s)
          (vs.jit.wasm-builder/i32-load mb 2 0)                 ;; word0 = the block's tag
          (vs.jit.wasm-builder/i32-const mb -791621423)         ;; box_i32
          (vs.jit.wasm-builder/i32-eq mb)
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/local-get mb s)
          (vs.jit.wasm-builder/i32-load mb 2 16)                ;; the INT32 payload @+16
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (vs.jit.wasm-builder/local-get mb s)
          (vs.jit.wasm-builder/i32-load mb 2 0)                 ;; word0 again (unit 30)
          (vs.jit.wasm-builder/i32-const mb -151587082)         ;; box_f64 (TYPEKEY-FLOAT64)
          (vs.jit.wasm-builder/i32-eq mb)
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/local-get mb s)
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x2b)                 ;; f64.load
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x03)                 ;;   align = 3 (8-byte)
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x10)                 ;;   offset = 16 — the FLOAT64 payload
          (vs.jit.wasm-builder/i32-trunc-f64-s mb)              ;; → raw i32, $uzp's trunc
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (vs.jit.wasm-builder/local-get mb s)                  ;; a slab block (list / node / NIL …) → its offset
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (vs.jit.wasm-builder/wasm-buffer-end mb)))))

;; W3 — INLINE unbox of a boxed-FLOAT64 slab offset (on the stack) to a raw f64:
;; the f64 payload sits at off+16 (runtime_box_f64), so it is one f64.load — NO
;; import (the f64 sibling of w5-uni-unbox-i32, same idiom). This is the
;; value-EXACT read of a FLOAT box: it returns the actual f64 value, never the
;; i32 bit-cast that misreads a whole number's all-zero low 32 bits.
;; 2026-09-25 (the generator's gen-1): the f64 twin of the unbox above, for a HOST value already on the stack
;; that a raw-f64 target needs (w5-coerce's host → 0x7c case). The prior coercion was unbox_i32 + convert —
;; an F64 box read through `i32.trunc_f64_s` (MEASURED: the shipped wasm-buffer-f64-bits traps `integer overflow` on
;; -2^31, its normalize loop's init `a` being that coercion; the `/` arm's operands the same class). Mirrors
;; w5-emit-num-f64's kinds: box_i32 -> i32@+16 converted · box_f64 -> f64@+16 · anything else -> the value
;; itself as a number. An unmarked frame (no scratch) keeps the prior bytes.
(defn w5-uni-unbox-f64 [mb]
  (let [s (+ (numbox-scratch mb) 1)]
    (if (< s 1)
      (do (w5-uni-unbox-i32 mb) (vs.jit.wasm-builder/f64-convert-i32-s mb))
      (do (vs.jit.wasm-builder/local-tee mb s)                  ;; [v]            s := v
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                     ;; [v >= memory.size*65536]
          (vs.jit.wasm-builder/if-result-f64 mb)
          (vs.jit.wasm-builder/local-get mb s)                  ;; not a slab address → the value itself
          (vs.jit.wasm-builder/f64-convert-i32-s mb)
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (vs.jit.wasm-builder/local-get mb s)
          (vs.jit.wasm-builder/i32-load mb 2 0)                 ;; word0 = the block's tag
          (vs.jit.wasm-builder/i32-const mb -791621423)         ;; box_i32
          (vs.jit.wasm-builder/i32-eq mb)
          (vs.jit.wasm-builder/if-result-f64 mb)
          (vs.jit.wasm-builder/local-get mb s)
          (vs.jit.wasm-builder/i32-load mb 2 16)                ;; the INT32 payload @+16
          (vs.jit.wasm-builder/f64-convert-i32-s mb)
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (vs.jit.wasm-builder/local-get mb s)
          (vs.jit.wasm-builder/i32-load mb 2 0)
          (vs.jit.wasm-builder/i32-const mb -151587082)         ;; box_f64 (TYPEKEY-FLOAT64)
          (vs.jit.wasm-builder/i32-eq mb)
          (vs.jit.wasm-builder/if-result-f64 mb)
          (vs.jit.wasm-builder/local-get mb s)
          (w5-unbox-f64-inline mb)                              ;; the f64 payload @+16
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (vs.jit.wasm-builder/local-get mb s)
          (vs.jit.wasm-builder/f64-convert-i32-s mb)            ;; anything else → the value itself
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (vs.jit.wasm-builder/wasm-buffer-end mb)))))

(defn w5-unbox-f64-inline [mb]
  (vs.jit.wasm-builder/i32-const mb 16)
  (vs.jit.wasm-builder/i32-add mb)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x2b)   ;; f64.load
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x03)   ;;   align = 3 (8-byte)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00))  ;;   offset = 0

;; ── LANE B4 — runtime-discriminated numeric boxing (the uni-frame box discipline) ──
;; A raw f64 crossing into a GENERIC w6-mt-host slot boxes by VALUE KIND, not by
;; machine type: an integral in-i32-range value → box_i32 (the INT box every uni
;; raw reader assumes — w5-uni-unbox-i32 @+16 in the compare/idx/anode/arith-operand
;; arms), anything else (fraction, NaN, ±Inf, |v|>2³¹) → box_f64 (the FLOAT box the
;; typekey-guarded f64 arms read). This is the __vs-max write-side precedent
;; (f64 compute → i32.trunc_f64_s → box_i32, "int domain") generalized with a
;; RUNTIME integral test, because a general (+ x 1) cannot know int-vs-float at
;; emit time (w5-arith-rt types any non-literal-operand arith 0x7c). Without it
;; the (recur (+ pgl 1)) feed box_f64's an integral counter while (< pgl gl)
;; reads INT32@+16 → the M5-S3 sixth wall (_sm-advance never terminates, MEASURED).
;; Matches the JS arm's value semantics exactly: JS has no int/float distinction,
;; so an integral double IS the int — the box kind is representation, and the
;; uni-frame representation invariant is "integral values ride INT boxes".
;; Needs the f64 twice (test + box) → the ONE f64 scratch local the wuni/wic/wmulti
;; framers reserve (appended LAST, after the scanread scratches; index marked on
;; mb). An UNMARKED frame (numbox-scratch < 0: wext/whost/scalar, or any framer
;; not wired) keeps the old unconditional box_f64 — byte-identical outside the
;; uni frames. NaN fails f64.eq; ±Inf fail the range compares; i32.trunc_f64_s
;; only executes on an in-range integral → it can never trap. The full i32 range
;; is covered (>= -2^31 via f64.ge, <= 2^31-1 via f64.le), so INT32_MIN boxes int.
(defn w5-emit-box-num-runtime [mb]
  (let [s (numbox-scratch mb)]
    (if (< s 0)
      (do (vs.jit.wasm-builder/wasm-buffer-call mb (wh-fi-box-f64)) :ok)   ;; unmarked frame → old shape
      (do
        (vs.jit.wasm-builder/local-set mb s)                      ;; v → scratch
        (vs.jit.wasm-builder/local-get mb s)
        (vs.jit.wasm-builder/local-get mb s)
        (vs.jit.wasm-builder/wasm-buffer-byte mb 0x9d)                     ;; f64.trunc
        (vs.jit.wasm-builder/f64-eq mb)                           ;; integral? (NaN → 0)
        (vs.jit.wasm-builder/local-get mb s)
        (vs.jit.wasm-builder/f64-const mb -2147483648)
        (vs.jit.wasm-builder/f64-ge mb)                           ;; >= INT32_MIN (NaN/-Inf → 0)
        (vs.jit.wasm-builder/i32-and mb)
        (vs.jit.wasm-builder/local-get mb s)
        (vs.jit.wasm-builder/f64-const mb 2147483647)
        (vs.jit.wasm-builder/f64-le mb)                           ;; <= INT32_MAX (+Inf → 0)
        (vs.jit.wasm-builder/i32-and mb)
        (vs.jit.wasm-builder/if-result-i32 mb)
        (vs.jit.wasm-builder/local-get mb s)
        (vs.jit.wasm-builder/i32-trunc-f64-s mb)                  ;; exact: integral, in-range
        (vs.jit.wasm-builder/wasm-buffer-call mb (wh-fi-box-i32))          ;; → INT box
        (vs.jit.wasm-builder/wasm-buffer-else mb)
        (vs.jit.wasm-builder/local-get mb s)
        (vs.jit.wasm-builder/wasm-buffer-call mb (wh-fi-box-f64))          ;; → FLOAT box
        (vs.jit.wasm-builder/wasm-buffer-end mb)
        :ok))))

(defn w5-coerce [mb produced target]
  (cond
    (= produced target) :ok
    (and (= produced 0x7f) (= target 0x7c)) (vs.jit.wasm-builder/f64-convert-i32-s mb)
    ;; vs-in-vs uni frame: a host-value OFFSET feeding a raw numeric target is
    ;; UNBOXED inline (boxed-INT32 payload @off+16). Lets (< i (count node)),
    ;; (= n 0), (- n 1) — a count/size compared or arithmetic'd against a raw
    ;; loop counter — emit. Gated on _uniCall so every other frame's coercion
    ;; is byte-identical (a host offset → raw still gaps there).
    (and (uni-flag mb) (= produced (w6-mt-host)) (= target 0x7f))
      (do (w5-uni-unbox-i32 mb) :ok)
    (and (uni-flag mb) (= produced (w6-mt-host)) (= target 0x7c))
      (do (w5-uni-unbox-f64 mb) :ok)                         ;; 2026-09-25: box-kind-aware (see w5-uni-unbox-f64)
    ;; uni frame: a RAW scalar used where a slab OFFSET is needed — BOX it (box_i32/
    ;; box_f64 are funcidx 0/1 in the uni frame too). This is the reverse of the unbox
    ;; above: a mixed if/cond joins a RAW-i32 branch (e.g. a literal -1) with an OFFSET
    ;; branch (a host-call result) → the join type is w6-mt-host, so the raw branch boxes
    ;; here; likewise a raw scalar captured/passed where an offset is expected. Gated on
    ;; _uniCall so every other frame is byte-identical. Unblocks vs-hash-node-fields /
    ;; vs-find-max-arg (their kind/cond branches mix a host-call offset with a raw int).
    (and (uni-flag mb) (= produced 0x7f) (= target (w6-mt-host)))
      (do (vs.jit.wasm-builder/wasm-buffer-call mb (wh-fi-box-i32)) :ok)
    ;; LANE B4: raw f64 → GENERIC host slot boxes by VALUE KIND (integral in-range
    ;; → box_i32, else box_f64) — the runtime-discriminated box. The recur/self-call/
    ;; sibling-arg/return chokepoint every (+ x 1)-class feed crosses; keeps an
    ;; integral counter an INT box so the raw @+16 readers (compare/idx/anode) stay
    ;; sound. The STATIC w6-mt-host-f64 target below stays unconditional box_f64
    ;; (its readers are the f64.load arms — a deliberate FLOAT slot).
    (and (uni-flag mb) (= produced 0x7c) (= target (w6-mt-host)))
      (w5-emit-box-num-runtime mb)
    ;; ── wext host-call frame: a RAW scalar used where a slab OFFSET is needed
    ;; (a scalar `cond`/`if` branch joined with an offset branch, or a scalar
    ;; arg to a host call) is boxed into a slab value-block — ALWAYS sound (the
    ;; box imports are funcidx 0/1 in every host frame). GATED on the host-call
    ;; ABI so no other frame (w4 import-free, cfn/w5k kernel, plain whost) ever
    ;; reaches it → their bytes + the Stage-3 fixed point are byte-identical.
    ;; The REVERSE (offset→raw) is NOT done: runtime_unbox only reads an INT
    ;; payload, so a string/object offset would unbox to garbage — those bodies
    ;; stay a gap (the named residual: numeric ops over an interop result).
    (and (host-call-abi mb) (= target (w6-mt-host)) (= produced 0x7f))
    (vs.jit.wasm-builder/wasm-buffer-call mb (wh-fi-box-i32))
    (and (host-call-abi mb) (= target (w6-mt-host)) (= produced 0x7c))
    (vs.jit.wasm-builder/wasm-buffer-call mb (wh-fi-box-f64))
    ;; the REVERSE — a slab OFFSET used where a raw i32 is needed (a host result
    ;; fed to a numeric `<`/`+`/`>=` etc., e.g. `(< k (__vs-alen rv))`). The host
    ;; value IS a boxed int in such a numeric context (an unsound non-int operand
    ;; would be a compare-string-with-< bug the JS arm shares); runtime_unbox_i32
    ;; reads the i32 payload. f64-result unbox (runtime_unbox_f64) is the named
    ;; follow-up; an offset→f64 stays a gap.
    (and (host-call-abi mb) (= produced (w6-mt-host)) (= target 0x7f))
    (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-unbox))
    ;; offset → f64: a boxed-INT host result fed to an f64 numeric context (a loop
    ;; counter fed by `(inc k)` widens to f64 by the fold-safe rule, then compares
    ;; against an int-valued host result like `(__vs-alen rv)` / `.length`). Unbox
    ;; the int payload then convert i32→f64 — sound for the int-box case that
    ;; arises here (a genuine float-box host operand in a numeric `<` is not in the
    ;; corpus; it would need a box-tag check, the named follow-up).
    (and (host-call-abi mb) (= produced (w6-mt-host)) (= target 0x7c))
    (do (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-unbox)) (vs.jit.wasm-builder/f64-convert-i32-s mb))
    ;; ════ W3 — FLOAT-box offset (w6-mt-host-f64) round-trip, VALUE-SAFE ════════
    ;; A loop-carried counter that mixes an offset init/feed with an `(+ i 1)` f64
    ;; feed is NORMALIZED by w5-join-skip to a single FLOAT64 box, tagged
    ;; w6-mt-host-f64 — so every read decodes the f64 payload DIRECTLY (f64.load
    ;; @off+16) and is NEVER the unbox_i32 bit-cast the prior agent diagnosed
    ;; (runtime_unbox_i32(runtime_box_f64(k)) == 0 for whole k — the all-zero low
    ;; 32 bits). box_f64 is funcidx 1 (wh-fi-box-f64) in BOTH the uni and wext
    ;; frames; the f64.load is import-free (inline). These arms are APPENDED (no
    ;; existing arm rewritten/reordered) and the new tag arises ONLY under a host
    ;; frame (an offset is in the join), so NO scalar module's bytes change.
    ;;
    ;; box an f64 value INTO a FLOAT-box offset (the `(+ i 1)` recur feed → the
    ;; normalized loop var). The first `(= produced target)` arm already covers
    ;; w6-mt-host-f64 → w6-mt-host-f64.
    (and (or (uni-flag mb) (host-call-abi mb)) (= produced 0x7c) (= target (w6-mt-host-f64)))
    (do (vs.jit.wasm-builder/wasm-buffer-call mb (wh-fi-box-f64)) :ok)
    ;; box a raw i32 value INTO a FLOAT-box offset (widen i32→f64, then box_f64) —
    ;; e.g. an `i 0` init coerced to the f64-normalized loop var.
    (and (or (uni-flag mb) (host-call-abi mb)) (= produced 0x7f) (= target (w6-mt-host-f64)))
    (do (vs.jit.wasm-builder/f64-convert-i32-s mb) (vs.jit.wasm-builder/wasm-buffer-call mb (wh-fi-box-f64)) :ok)
    ;; read a FLOAT-box offset back as a raw f64 — the f64 payload DIRECTLY (no
    ;; convert; EXACT for a genuine float too). This is the offset→f64 path for a
    ;; genuine f64 loop var the deliverable calls out.
    (and (or (uni-flag mb) (host-call-abi mb)) (= produced (w6-mt-host-f64)) (= target 0x7c))
    (do (w5-unbox-f64-inline mb) :ok)
    ;; read a FLOAT-box offset back as a raw i32 — f64 payload then truncate toward
    ;; zero (EXACT for a whole-number counter; the `(< i n)` / `(= n 0)` raw use).
    (and (or (uni-flag mb) (host-call-abi mb)) (= produced (w6-mt-host-f64)) (= target 0x7f))
    (do (w5-unbox-f64-inline mb) (vs.jit.wasm-builder/i32-trunc-f64-s mb) :ok)
    ;; a FLOAT-box offset IS a valid generic slab offset (both i32 at the wasm
    ;; level): passing it where a generic offset is expected (a host-call ARG, the
    ;; wext body result coerced to w6-mt-host) is a no-op — the host knc-decodes
    ;; the FLOAT box to its number all the same.
    (and (= produced (w6-mt-host-f64)) (= target (w6-mt-host))) :ok
    ;; NORMALIZE a generic (INT-box) offset INTO a FLOAT-box offset: unbox the int
    ;; payload, widen to f64, re-box via box_f64 — so the loop var ALWAYS holds a
    ;; FLOAT box (no INT/FLOAT mixing across iterations). uni: inline unbox; wext:
    ;; runtime_unbox_i32 import. (Assumes an INT-box source — the same int-box
    ;; assumption the existing offset→raw arms above make; a genuine-float host
    ;; result re-box is the named residual, needing a runtime box-tag check.)
    (and (uni-flag mb) (= produced (w6-mt-host)) (= target (w6-mt-host-f64)))
    (do (w5-uni-unbox-i32 mb) (vs.jit.wasm-builder/f64-convert-i32-s mb) (vs.jit.wasm-builder/wasm-buffer-call mb (wh-fi-box-f64)) :ok)
    (and (host-call-abi mb) (= produced (w6-mt-host)) (= target (w6-mt-host-f64)))
    (do (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-unbox)) (vs.jit.wasm-builder/f64-convert-i32-s mb) (vs.jit.wasm-builder/wasm-buffer-call mb (wh-fi-box-f64)) :ok)
    :else (__vs-w-gap)))
;; ── W6 canonical nil/bool box ──────────────────────────────────────────────
;; w5-nilbool-node? — does the node produce a nil or a boolean? A nil/true/false
;; literal, or a compare / = / not= / zero?/pos?/neg? / not call. Such a value
;; boxed to a host offset via box_i32(0) is indistinguishable from the INT 0
;; (fromVal→0, htruthy reads truthy → mis-branch); these must box CANONICALLY
;; (r.bn/r.bb → kernel NIL / BOOL_FALSE/TRUE block, fromVal→null/false/true).
(defn w5-nilbool-node? [node]
  (let [tn (__vs-w-type-key node)]
    (cond
      (= tn 0x4e4c4954) (let [k (ir-lit-kind node)] (or (= k 1) (= k 2) (= k 3)))
      (= tn 0x4e43414c)
      (let [nm (call-core-name node) argc (ir-call-argc node)]
        (or (and (= argc 2) (or (= nm "=") (= nm "not=")
                                (= nm "<") (= nm ">") (= nm "<=") (= nm ">=")))
            (and (= argc 1) (or (= nm "not") (= nm "zero?") (= nm "pos?") (= nm "neg?")))))
      :else false)))
(defn w5-nil-literal? [node]
  (and (= (__vs-w-type-key node) 0x4e4c4954) (= (ir-lit-kind node) 1)))
;; the raw i32 (nil's 0 / a bool's 0|1) is already on the stack — replace the
;; box_i32 coercion with the canonical boxer. boxNil ignores its arg (consumes
;; the 0); boxBool maps 0|1 → BOOL_FALSE/TRUE.
(defn w5-canon-box [mb node]
  ;; frame-specific box funcidx: wext defaults 23/24 (byte-identical); the uni frame
  ;; sets its own (after u.pc + the conditional trampolines) via mark-boxfi.
  (if (w5-nil-literal? node)
    (vs.jit.wasm-builder/wasm-buffer-call mb (boxnil-fi mb))
    (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))))

;; ── BOOL-PROVENANCE env marker (and/or/cond let-temp fix) ────────────────────
;; `and`/`or` macroexpand to (let [G <first>] (if G <rest> G)) (macros.js and_/or_).
;; When <first> is a nilbool value that lowers to a RAW i32 0/1 (e.g. (= argc 1) —
;; w3-emit-eq's int-lit arm) the temp G binds at machine-type 0x7f. If the if-JOIN
;; is host-typed (the <rest> branch is a boxed-bool host offset), the raw-i32 G is
;; coerced 0x7f→host by box_i32 — an INT box that htruthy reads TRUTHY (Clojure
;; 0-is-truthy), so the enclosing cond/if mis-branches (a bare (+ 1 2) took
;; emit-call's `@x`→syncify deref clause because (= argc 1)=false boxed as int 0).
;; The DIRECT-node arm in w5-emit-as already boxes such a value CANONICALLY; this
;; carries the same provenance THROUGH the let-temp. Mark the binding slot with the
;; value KIND (1=bool, 2=nil) at emission time; w5-emit-as boxes a marked IRLocal
;; via r.bb/r.bn instead of box_i32. Additive sentinel (based at -4000000-slot,
;; clear of the -999 uni / -7000 / -8000 demote / -2000000 typekey ranges), carries
;; NO machine type → every non-bool binding is byte-identical (fixed-point safe).
(defn w5-boolmark [slot] (- -4000000 slot))
(defn w5-boolmark-kind [env slot] (w5-env-get env (w5-boolmark slot)))
;; the KIND (0 = not a nilbool init) of a binding init that lowers to a RAW i32.
(defn w5-bool-init-kind [init]
  (if (w5-nilbool-node? init) (if (w5-nil-literal? init) 2 1) 0))
;; the marked bool KIND for an IRLocal node (0 = not a marked bool-local).
;; NB: w5-env-get defaults to 0x7f for an ABSENT slot, so a bare read cannot
;; stand in for "marked" — accept only the two stamped kinds (1=bool, 2=nil).
(defn w5-boollocal-kind [env node]
  (if (and (= (__vs-w-type-key node) 0x4e4c4f43) (>= (ir-local-slot node) 0))
    (let [k (w5-boolmark-kind env (ir-local-slot node))]
      (if (or (= k 1) (= k 2)) k 0))
    0))
;; canonical box, KIND-aware: kind 2 = nil, kind 1 = bool; kind 0 = a DIRECT
;; nilbool node → defer to w5-nil-literal? (preserves w5-canon-box's behavior).
(defn w5-canon-box-kind [mb node kind]
  (if (if (= kind 0) (w5-nil-literal? node) (= kind 2))
    (vs.jit.wasm-builder/wasm-buffer-call mb (boxnil-fi mb))
    (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))))

(defn w5-emit-as [mb node env target]
  (let [produced (w5-emit-typed mb node env)
        blk (w5-boollocal-kind env node)]   ;; a marked bool/nil let-temp local (0 if not)
    ;; W6: a nil/bool VALUE coerced to a host offset boxes CANONICALLY (kernel
    ;; NIL/BOOL block), not box_i32(0) — which fromVal reads as int 0 and htruthy
    ;; reads truthy (the parse-* clause/opt mis-branch). Gated on the wext boolbox
    ;; frame (r.bn/r.bb imported) + VALUE position (this fn; the if-TEST path
    ;; w5-emit-test stays raw 0=false) + produced 0x7f + a nil/bool node OR a marked
    ;; bool/nil let-temp local (the and/or short-circuit temp). Every other frame /
    ;; non-nilbool value keeps the exact w5-coerce path → byte-safe.
    (if (and (boolbox-abi mb) (= target (w6-mt-host)) (= produced 0x7f)
             (or (w5-nilbool-node? node) (> blk 0)))
      (w5-canon-box-kind mb node blk)
      (w5-coerce mb produced target))
    target))

;; ── w5-emit-set-bang (Lane 2-F) — IRSetBang (set! target val) ──────────
;; The set! form's VALUE is the assigned rhs (the JS arm's `(lN = val)` /
;; `(o.p = val)` expression evaluates to val, emit-set-bang jit.vs). The ONLY
;; register-representable target in the §3/§4 scalar slice is a LOCAL rebind:
;;   (set! <local> val) → produce val coerced to the local's machine type, then
;;   `local.tee <slot>` (opcode 0x22 — write the local AND leave the value on
;;   the stack, so the form's value is available exactly like the JS assignment
;;   expression). ABI-FREE: a let/param local is a wasm `local`, settable in
;;   place; no slab, no import. In a (do …) statement position the control-region do-walk
;;   drops the left-behind value (wasm-buffer-drop); in value/tail position it is the
;;   result (w5-value-mt types it at the local's type, above).
;; DISPOSITION — every NON-LOCAL target gaps to the JS arm, and genuinely needs
;; a runtime-ABI store this JIT does not import:
;;   • a property store (set! (.-p x) v) → IRInterop target: x must be a heap
;;     object with a settable property; the JIT import surface has only the
;;     vec/map kernel ctors (io.k) + boxers/readers (io.r) — NO property store —
;;     and such a body almost always RETURNS the mutated object (a fn-result the
;;     i32/f64 ABI + _wasmDispatchVal cannot decode). A scalar arg can't witness
;;     parity either: a strict-mode property-set on a primitive THROWS, so the
;;     JS arm and a no-op wasm arm would diverge.
;;   • a var rebind (set! some-var v) → IRSymRef/IRVarRef target: reaches the
;;     $ns registry (embedder-side during coexistence, the §2b boundary) — the
;;     same missing $ns store the IRDef def-store path needs.
;; A negative slot (selfSlot / _fnself) is not a settable data local → gap.
(defn w5-emit-set-bang [mb node env]
  (let [target (__vs-w-setbang-target node)
        val    (__vs-w-setbang-val node)]
    (if (= (__vs-w-type-key target) 0x4e4c4f43)
      (let [slot (ir-local-slot target)]
        (if (< slot 0)
          (__vs-w-gap)                                  ;; selfSlot/_fnself — not a settable data local
          (let [st (w5-env-get env slot)]               ;; the local's declared machine type
            (w5-emit-as mb val env st)                  ;; rhs coerced to the local's type (gaps on f64→i32 narrow)
            (vs.jit.wasm-builder/local-tee mb slot)     ;; set local + leave value (the set! form's value)
            st)))
      ;; Bug pass unit 18 (2026-09-19): a PROPERTY target `(set! (.-field obj) v)` under the host-call
      ;; ABI is a host call like any other non-intrinsic callee the wext frame lowers —
      ;; u.d3(obj, field-leaf, val, "__vs-setProp") → the value's offset — instead of a gap. The 57
      ;; corpus sites (jit_wasm.vs 32, runtime_abi.vs 15, core.vs 5, wasm_builder.vs 3, macros /
      ;; analyzer 1 each) are mostly the JS-leg-only -wbh-* field setters, dead on the hostless leg
      ;; (their callers branch on (.-_wbSlab mb) first); this lets their FORMS emit, exactly as the
      ;; bake left them (host legs, never executed hostlessly), so a whole-file emit no longer stops
      ;; at the first one. Executed hostlessly, the callee is a named trap until an arm exists.
      (if (and (host-call-abi mb)
               (= (__vs-w-type-key target) 0x4e494e54)        ;; IRInterop …
               (= (ir-interop-kind target) 1))           ;; … of PROP kind
        (let [noff (-w6noff target) soff (__vs-wasmInternStr "__vs-setProp")]
          (if (or (< noff 0) (< soff 0))
            (__vs-w-gap)                                   ;; un-internable name → JS arm
            (do (w6-emit-host-operand mb (ir-interop-target target) env)       ;; obj → offset
                (vs.jit.wasm-builder/i32-const mb noff)                             ;; the field name leaf
                (w6-emit-host-operand mb val env)                                   ;; the value → offset
                (w5-emit-dcall mb soff (wext-fi-d3))                                ;; d3(obj, key, val, <the host set-prop leg>) → off
                (w6-mt-host))))
        (__vs-w-gap)))))                                  ;; var / other target → slab/heap store (DISPOSITION)

;; ── value-position closure → u.mkclo<capc> (first-class closure-as-value) ──
;; node is a value-position IRFn. Push its CID (slab STRING_LEAF) then each
;; captured outer local (closedOver, remapped windex), then call u.mkclo<capc>:
;; the host reconstructs the inner fn from the cid's registered source bound to
;; this fresh captured env, returns the closure (a slab offset). capc ≤ 4.
(defn w5-emit-mkclo [mb node env]
  (let [capc (closed-count node)
        cid  (__vs-w-intern-cid node)]
    (if (or (< capc 0) (> capc 4) (< cid 0))
      (__vs-w-gap)
      (do
        (vs.jit.wasm-builder/i32-const mb cid)                       ;; the inner fn's CID (slab offset)
        (loop [i 0]
          (when (< i capc)
            (let [slot (closed-at node i)]
              ;; P49 (Tier-2 negative-local-index fix): a NEGATIVE captured slot is the
              ;; enclosing def's SELF-SLOT — the closure captures the def itself, the
              ;; lazy-seq family shape `(vs-lazy-seq (fn [] … (SELF …)))`. There is no
              ;; wasm local for it (the old unconditional local.get emitted the raw
              ;; negative slot → "invalid local index: 42949659xx" u32-wrap, the
              ;; permanent vs-map-lazy/…/vs-cycle--walk cluster exclusion). Capture it
              ;; BY NAME instead (the P37 wu-map/reduce/arrmap discipline): push the
              ;; def's self-name STRING_LEAF; the host mkclo resolves a string capture
              ;; bound to a negative _closureSlots entry via the host-fn registry, so
              ;; _fnselfN is the live def fn. wic frame (self-slot 0 = per-member slot
              ;; unknown) trusts the reverse-funcEnv-derived soff; standalone keeps the
              ;; exact self-slot match (a nested-named-fn self-ref can't mis-resolve).
              (if (< slot 0)
                (let [soff (uni-self-name-off mb) sslot (uni-self-slot mb)]
                  (if (and (>= soff 0) (or (= slot sslot) (= 0 sslot)))
                    (vs.jit.wasm-builder/i32-const mb soff)          ;; self capture → def name (by-name)
                    (__vs-w-gap)))                                   ;; unresolvable negative capture → JS arm
                (vs.jit.wasm-builder/local-get mb (windex mb slot))))  ;; captured outer local
            (recur (inc i))))
        (vs.jit.wasm-builder/wasm-buffer-call mb (+ (mkclo-fi mb) capc))   ;; u.mkclo<capc>: base + capc
        (w6-mt-host)))))

;; ── the VALUE-position typed walk ────────────────────────────────────
(defn w5-emit-typed [mb node env]
  (let [tn (__vs-w-type-key node)]
    (cond
      (= tn 0x4e4c4954) (if (and (host-abi mb) (w6-string-literal? node))
                           (do (w1-emit-interned mb node) (w6-mt-host))  ;; string/kw in VALUE position → STRING_LEAF offset
                           (w5-emit-literal mb node))
      (= tn 0x4e4c4f43)   (let [fx (local-fnidx mb node)]   ;; Lane 2-E: a fn-binding slot in VALUE position
                           (if (>= fx 0)
                             (do (vs.jit.wasm-builder/i32-const mb fx) 0x7f)  ;; first-class fn value = its funcref-table index (i32)
                             (let [slot (ir-local-slot node)]
                               (if (< slot 0)
                                 (__vs-w-gap)            ;; VALUE-position self-ref → fn-as-value (b4); stays a gap
                                 (do (vs.jit.wasm-builder/local-get mb (local-windex mb node))  ;; remapped wasm index (= slot in production)
                                     (w5-env-get env slot))))))
      (= tn 0x4e43414c)    (let [ss (call-self-slot node)]
                           (if (< ss 0)
                             (w5-emit-self-call mb node env)   ;; b2: direct self-recursion → call 0
                             (w5-emit-call mb node env)))
      (= tn 0x4e494620)      (w5-emit-if-value mb node env)
      (= tn 0x4e444f20)      (w5-emit-do-value mb node env)
      (= tn 0x4e4c4554)     (w5-emit-let-value mb node env)
      (= tn 0x4e4c5020)    (w5-emit-loop-value mb node env)
      ;; ── value-position CLOSURE (first-class fn-value) → u.mkclo ──
      ;; A (fn […] …) appearing as a VALUE (a returned closure, an if-branch result,
      ;; a HOF arg like (reduce (fn …) …)) materializes as a closure: push the inner
      ;; fn's CID + the captured outer locals, call u.mkclo<capc> (the host
      ;; reconstructs the closure from the cid's registered source + this fresh env).
      ;; Gated on the uni frame + a marked u.mkclo import (mkclo-fi≥0) → other frames
      ;; gap an IRFn value byte-identically (fixed-point safe).
      (and (= tn 0x4e464e20) (uni-flag mb) (>= (mkclo-fi mb) 0))
      (w5-emit-mkclo mb node env)
      ;; ── slice-fns Lane-2B — VALUE-position collection construction ──
      ;; A fn body that CONSTRUCTS a collection — `(defn mk [a b] [a b (+ a b)])`,
      ;; `(defn m [k v] {k v})`, `(defn s [x] #{x})` — lowers here. Unlike the
      ;; TOP-LEVEL emit-wat-vector/map/set (W27-2, reached via emitNode for a
      ;; literal ROOT), these elements/keys/vals may be PARAMS (IRLocal) or
      ;; CALLS (`(+ a b)`), so each rides the control-region typed walk (w5-emit-coll-item/
      ;; -key → w5-emit-typed) under the param `env` then box, reusing the SAME
      ;; frozen 0-7 coll/box ABI (vec_create/hm_create + box + conj/assoc). The
      ;; build calls those imports, so the enclosing module MUST be import-bearing
      ;; — w4-fixed-native? gaps a collection body out of the import-FREE frames,
      ;; and cfn-module-for (runtime_abi.vs) routes such defns here. Returns the
      ;; collection ROOT offset (i32); jit.js _materializeColl decodes it.
      (= tn 0x4e564543)  (if (w5-uni-env? env) (wuni-emit-vector mb node env) (w5-emit-vector mb node env))
      (= tn 0x4e4d4150)  (if (w5-uni-env? env) (wuni-emit-map mb node env) (w5-emit-map mb node env))
      (= tn 0x4e534554)  (if (w5-uni-env? env) (wuni-emit-set mb node env) (w5-emit-set mb node env))
      (= tn 0x4e53594d)  (let [cm (__vs-w-symref-const-mt mb node)]  ;; closure-ABI: const / funcref value-rep
                           (if (= cm 0x7f)
                             (do (vs.jit.wasm-builder/i32-const mb (__vs-w-symref-const-i32 mb node)) 0x7f)
                             (let [fx (__vs-w-symref-fnidx mb node)]
                               (if (>= fx 0)
                                 (do (vs.jit.wasm-builder/i32-const mb fx) 0x7f)  ;; fn value = its table index (i32)
                                 ;; P50 — wic/uni cluster frame: a VALUE-position symref to a HOST value
                                 ;; (a `__vs-*` apply-fallback helper, a `js/` interop fn/object, a const
                                 ;; var) → push the FULL analyzed name (interned STRING_LEAF,
                                 ;; callee-off-sym = unintern(internId)) and fetch the live value
                                 ;; via the conditional h.V getvar import. The funcidx rides the member
                                 ;; env (w5-getvar-fi; seeded by wic-emit-member iff the module's union
                                 ;; recognizer wic-cond idx 16 fired). The host resolves 3 kinds — $ns
                                 ;; defs, __vs-* bridges, js/ globals (the P48 var registry,
                                 ;; _wextResolveVar) — an unresolved name throws → the call traps → the
                                 ;; JS arm (the io contract). Without the key (every non-wic frame, every
                                 ;; module whose recognizer never fired) gfi is -1 → the prior gap path,
                                 ;; byte-identical.
                                 (let [gfi (w5-getvar-fi env)]
                                   (if (and (uni-flag mb) (>= gfi 0))
                                     (let [voff (callee-off-sym node)]
                                       (if (< voff 0)
                                         (__vs-w-gap)
                                         (do (vs.jit.wasm-builder/i32-const mb voff)
                                             (vs.jit.wasm-builder/wasm-buffer-call mb gfi)
                                             (w6-mt-host))))
                                     ;; wext host frame: a VALUE-position symref to a top-level def (e.g. the
                                     ;; reader's `vs-digit-chars` char-class consts) → fetch the $ns var value
                                     ;; by interned name via h.V. Any other frame keeps the prior gap.
                                     (if (host-call-abi mb)
                                       (let [voff (callee-off-sym node)]
                                         (if (< voff 0)
                                           (__vs-w-gap)
                                           (do (vs.jit.wasm-builder/i32-const mb voff)
                                               (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-getvar))
                                               (w6-mt-host))))
                                       (__vs-w-gap))))))))
      (= tn 0x4e534221) (w5-emit-set-bang mb node env)   ;; Lane 2-F: local rebind → local.tee (see helper); non-local → gap
      ;; DISPOSITION (Lane 2-F) — (var x) builds a heap var OBJECT
      ;; {_type:"var", name, _ns, _meta} (emit-var-ref, jit.vs). It has no
      ;; scalar/register rep, the JIT import surface has NO var-object
      ;; constructor (io.k = vec/map ctors only), and _wasmDispatchVal has no
      ;; var-object decode at the fn-result boundary — so a body returning it
      ;; cannot round-trip. Genuinely needs the var-object slab-alloc + decode
      ;; ABI (GAP-W1). → gap.   [SUPERSEDED by Lane 3-A]
      (= tn 0x4e565246)  (__vs-w-gap)
      ;; DISPOSITION (Lane 2-F) — '(…) is slab-resident quoted DATA
      ;; (symbols/lists/colls; the JS arm reconstructs via $._rtr(JSON.parse …)).
      ;; A quoted SCALAR self-evaluates and never reaches IRQuote, so every
      ;; IRQuote value is a non-scalar.   [SUPERSEDED by Lane 3-B]
      (= tn 0x4e515420)   (__vs-w-gap)
      (= tn 0x4e494e54) (w6-emit-interop mb node env)   ;; (.m x …)/(.-p x) → host import (gated on a host-ABI frame)
      (= tn 0x4e4e4557)     (w6-emit-new mb node env)       ;; (new T …)        → host import (gated on a host-ABI frame)
      ;; ── P17c Lane 3-C — VALUE-position uncaught IRThrow → unreachable ──
      ;; A (throw …) in VALUE position (a cond/if tail arm, e.g. vs-emit-ir-inner's
      ;; :else unknown-op throw, or vs-peek / vs-_asIFn's error tail) has no scalar
      ;; result — but `unreachable` (0x00) is STACK-POLYMORPHIC, so it satisfies any
      ;; result type the enclosing block demands. This is EXACTLY the host-region documented
      ;; convention for an uncaught throw (lines 6194-6197): the form traps, BOTH-THROW
      ;; parity vs the JS arm (the thrown value is unobservable absent a handler; the
      ;; slab error block is the GAP-W1 path for a caught/observed throw). We do NOT
      ;; descend into the thrown expr — an uncaught throw's value is unobserved, and
      ;; evaluating it would re-import a gap on a non-native ex-info builder. Returns
      ;; the uniform-i32 mt (0x7f); every currently-framing member returns i32 offsets,
      ;; so a cond mixing this arm with them stays type-consistent. This arm is reached
      ;; ONLY by a node that previously hit :else → __vs-w-gap, so it is byte-identical
      ;; for all 508 already-framing members (additive, never a re-route).
      (= tn 0x4e544852) (do (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00) 0x7f)   ;; IRThrow ("NTHR") value-position → unreachable
      :else              (__vs-w-gap))))

(defn w5-emit-literal [mb node]
  (let [kind (ir-lit-kind node)]
    (cond
      (= kind 0) (let [v (ir-lit-int node)]            ;; LIT_INT
                   (if (and (>= v -2147483648) (<= v 2147483647))
                     (do (vs.jit.wasm-builder/i32-const-int mb v) 0x7f)
                     (do (vs.jit.wasm-builder/f64-const mb v) 0x7c)))   ;; out-of-i32 → f64 (W27-7 fidelity)
      ;; vs-in-vs uni frame: a nil/true/false VALUE-position literal (an if-branch
      ;; joining an offset branch, a let/loop-init, a tail, a host-call arg) BOXES to
      ;; a slab offset so it types w6-mt-host uniformly. With the canonical nil/bool
      ;; box imported (boolbox-abi → r.bn/r.bb, set by wuni-module-for whenever the
      ;; body has a nil/bool literal — has-nilbool detects THIS very literal, so the
      ;; import is guaranteed present here), emit the CANONICAL box: nil→r.bn (kernel
      ;; NIL block, fromVal→null), true/false→r.bb (BOOL_TRUE/FALSE, fromVal→true/
      ;; false). This is the fix for the box_i32(0) defect: a value-position nil/false
      ;; previously round-tripped as the INT 0 (u.tr / htruthy read it TRUTHY, and a
      ;; loop-carried `bind nil` reached a host call as 0 not null — the parse-require-
      ;; wasm `bind:0`/`memory:0` mis-record). The per-frame boxfi (__vs-w6-box{nil,
      ;; bool}-fi) is set TOGETHER with boolbox-abi, so the funcidx matches the import
      ;; layout (21/22 + ncond in the uni frame; 23/24 default in wext). Falls back to
      ;; box_i32 only when boolbox-abi is somehow unset (no behavior change there).
      (= kind 1) (if (uni-flag mb)
                   (do (vs.jit.wasm-builder/i32-const mb 0)
                       (if (boolbox-abi mb)
                         (vs.jit.wasm-builder/wasm-buffer-call mb (boxnil-fi mb))
                         (vs.jit.wasm-builder/wasm-buffer-call mb (wh-fi-box-i32)))
                       (w6-mt-host))
                   (do (vs.jit.wasm-builder/i32-const mb 0) 0x7f))      ;; nil → 0
      (= kind 2) (if (uni-flag mb)
                   (do (vs.jit.wasm-builder/i32-const mb 1)
                       (if (boolbox-abi mb)
                         (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))
                         (vs.jit.wasm-builder/wasm-buffer-call mb (wh-fi-box-i32)))
                       (w6-mt-host))
                   (do (vs.jit.wasm-builder/i32-const mb 1) 0x7f))      ;; true
      (= kind 3) (if (uni-flag mb)
                   (do (vs.jit.wasm-builder/i32-const mb 0)
                       (if (boolbox-abi mb)
                         (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))
                         (vs.jit.wasm-builder/wasm-buffer-call mb (wh-fi-box-i32)))
                       (w6-mt-host))
                   (do (vs.jit.wasm-builder/i32-const mb 0) 0x7f))      ;; false
      (= kind 6) (do (vs.jit.wasm-builder/f64-const mb (lit-float node)) 0x7c)  ;; LIT_FLOAT
      ;; vs-in-vs uni frame: a string/keyword literal interns to a STRING_LEAF
      ;; slab offset (the one knc-encodable LEAF) — gated on _uniCall so the
      ;; scalar slices (w4/cfn/whost/w5k) keep gapping it byte-identically.
      (and (= kind 4) (uni-flag mb)) (do (w1-emit-interned mb node) (w6-mt-host))
      (and (= kind 5) (uni-flag mb)) (do (w1-emit-interned mb node) (w6-mt-host))
      ;; weq / wb / wext lanes: a STRING (4) / KEYWORD (5) literal in VALUE position
      ;; interns to a slab STRING_LEAF (the W27-1 / slice-strings deduped bridge, fixed-point-
      ;; proven) and leaves its block offset as an i32. Decodes back via knc.fromVal at
      ;; the result boundary — value-parity the JS arm. Gaps (off<0) when no slab is
      ;; wired. Reached only for NON-uni-frame literals (the uni arms above take wu-flag
      ;; first); subsumes the wasm-buffer-frame arm (same w1-emit-interned + 0x7f emission).
      (or (= kind 4) (= kind 5)) (do (w1-emit-interned mb node) 0x7f)
      ;; L-ACT2-GAPS: LIT_NUMSTR — an integer past the i32 slot (ir.vs `wide-int`) is its decimal TEXT as an interned
      ;; leaf (f1 $irlitempty). Slab leg: read in place (the -cid-leaf read) → the f64 it denotes, the out-of-i32
      ;; LIT_INT rule above. An optional '-' then ≤15 digits (exact in f64); any other text gaps as before.
      (and (= kind 8) (-slab-leg?))
      (let [s (vs.ir/vs-lookup-string (ir-lit-int node))
            n (if (nil? s) 0 (__vs-frameCount s))
            neg (if (> n 1) (= (bit-and (__vs-frameSlotInt s 0) 255) 45) false)
            i0 (if neg 1 0)]
        (if (or (<= n i0) (> (- n i0) 15))
          (__vs-w-gap)
          (let [v (loop [i i0 acc 0.0]
                    (if (>= i n)
                      acc
                      (let [b (bit-and (unsigned-bit-shift-right (__vs-frameSlotInt s (bit-or (+ (bit-shift-right i 2) 0.0) 0))
                                                                 (* 8 (bit-and i 3))) 255)]
                        (if (and (>= b 48) (<= b 57))
                          (recur (inc i) (+ (* acc 10.0) (- b 48)))
                          (__vs-w-gap)))))]
            (do (vs.jit.wasm-builder/f64-const mb (if neg (- 0.0 v) v)) 0x7c))))
      :else      (__vs-w-gap))))                            ;; regex/bigint (and numstr off the slab leg) → slab (gap)

;; ── VALUE-position collection element / key / value (env-aware) ───────
;; The control-region analogue of w2-emit-elem / w2-emit-key (W27-2), but each item rides
;; the control-region typed walk under `env` so a PARAM (IRLocal) / CALL (`(+ a b)`) item
;; lowers correctly — the top-level w2-emit-* path types items with an EMPTY env
;; (expr-machine-type … []) and so gaps on any param. Leaves exactly ONE slab
;; value-block offset on the stack (the conj/assoc operand).
;;
;; w5-emit-coll-item — a vector element / map value / set dummy slot:
;;   nested coll → its root offset (already a block, no box); string/keyword →
;;   the interned STRING_LEAF (no box); else the scalar boxed by produced m-type
;;   (box_i32 / box_f64). A non-representable item gaps the whole form.
(defn w5-emit-coll-item [mb item env]
  (let [tn (__vs-w-type-key item)]
    (cond
      (or (= tn 0x4e564543) (= tn 0x4e4d4150) (= tn 0x4e534554))
      (w5-emit-typed mb item env)                          ;; nested coll root → block, no box
      (w2-str-lit? item)
      (__vs-w-emit-node mb item)                           ;; interned STRING_LEAF, no box
      :else
      (let [mt (w5-emit-typed mb item env)                 ;; scalar value on the stack
            cb (coll-base mb)]
        (cond
          (= mt 0x7f) (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 4))   ;; box_i32
          (= mt 0x7c) (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 5))   ;; box_f64
          ;; W1: a HOST value (w6-mt-host) — an interop/call result or a host-typed
          ;; let/param local (the wxc frame types these w6-mt-host) — is ALREADY a
          ;; slab value-block offset, so conj/assoc takes it DIRECTLY, no box (the
          ;; same disposition as the nested-collection arm above). e.g. w6-collect-
          ;; pairs's `[cslot tmt]` where cslot/tmt are host-typed locals. Reached
          ;; only when a coll item types w6-mt-host — never in the scalar coll/cfn/
          ;; w5k frames (items are i32/f64/literal there) → byte-identical, fixed-pt.
          (= mt (w6-mt-host)) :ok
          ;; U50 (2026-09-21): a FLOAT-box offset item (w6-mt-host-f64) — a let binding demoted by
          ;; w5-demote-type (an f64 on a collision slot) local-gets its box_f64 OFFSET, which is a
          ;; slab value block exactly like the W1 host arm's; conj takes it directly, no box.
          (= mt (w6-mt-host-f64)) :ok
          :else       (__vs-w-gap)))))                     ;; non-numeric runtime value → gap
  :ok)

;; w5-emit-coll-key — a map KEY / set ELEMENT: must ride box_key (the toKey
;; CANONICAL STRING_LEAF — funcidx 6/7) so the in-module HAMT entry is FOUND by
;; the knc decode (kncKeys/kncGet → toKey), exactly as w2-emit-key. A float /
;; nested-coll / runtime-value key gaps the whole form (value-safe).
(defn w5-emit-coll-key [mb item env]
  (let [cb (coll-base mb)]
    (if (w2-str-lit? item)
      (do (__vs-w-emit-node mb item) (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 7)))   ;; box_key_str(leaf)
      (let [mt (w5-emit-typed mb item env)]
        (if (= mt 0x7f)
          (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 6))         ;; box_key_i32(val)
          (__vs-w-gap)))))
  :ok)

;; ── w5-emit-vector / -map / -set — VALUE-position constructors ────────
;; Mirror emit-wat-vector/-map/-set (REGION collections) byte-for-byte on the build ABI
;; (vec_create/hm_create + box + conj/assoc), but emit each item via the env-
;; aware w5-emit-coll-item/-key so PARAM / CALL items lower. Each leaves the
;; collection ROOT on the stack and returns 0x7f (the i32 root offset). For an
;; arg-less literal (`[]`) the loop is empty → just vec_create, byte-identical
;; to the prior cfn `w3-emit-coreop` IRVector arm (fixed-point safe).
;; the collection ROOT is a slab value-block offset. In the scalar coll/cfn/w5k
;; frames it is returned as 0x7f (the caller — _materializeColl / a kernel reader —
;; knows it is a coll root) → BYTE-IDENTICAL. In a host-call frame (collBase>0, the
;; wxc frame) the root must type w6-mt-host so the $entry result-coerce / a host-op
;; arg treats it as the OFFSET it is (NOT a raw i32 to re-box — the double-box bug).
(defn w5-coll-root-mt [mb] (if (> (coll-base mb) 0) (w6-mt-host) 0x7f))

(defn w5-emit-vector [mb node env]
;; 2026-09-25 (THE LINK, gen-2): a HOST-CALL frame that never marked a coll base (wext, whose imports start r.bi h.c0 …) has
  ;; no hm_create / vec_create to call — the default base 0 named funcidx 2 = h.c0 and the bytes were INVALID (MEASURED: the
  ;; all-linked gen-2 failed validation at exactly one member, `-wbh-w-mb-clo-init`'s `(set! (.-_slotFnEnv mb) {})`: a bare
  ;; `call 2` ate the two operands of the four-argument hc3 store). A loud gap instead — the driver's next rung or the
  ;; template's member; the wxc frame appends the coll ABI and marks its base, the plain w5 frame's base 0 is real.
  (if (and (host-call-abi mb) (= (coll-base mb) 0))
    (__vs-w-gap)
    (do
      (let [cb (coll-base mb)]                          ;; coll ABI funcidx base (0 in coll/wb-vec/w5k; nonzero in the wext-coll frame)
        (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 0))              ;; vec_create → [root]
        (let [n (ir-vec-count node)]
          (loop [i 0]
            (when (< i n)
              (w5-emit-coll-item mb (vec-item node i) env)  ;; [root, elemOff]
              (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 1))       ;; vec_conj_off → [root]
              (recur (inc i))))))
      (w5-coll-root-mt mb))))

(defn w5-emit-map [mb node env]
;; 2026-09-25 (THE LINK, gen-2): a HOST-CALL frame that never marked a coll base (wext, whose imports start r.bi h.c0 …) has
  ;; no hm_create / vec_create to call — the default base 0 named funcidx 2 = h.c0 and the bytes were INVALID (MEASURED: the
  ;; all-linked gen-2 failed validation at exactly one member, `-wbh-w-mb-clo-init`'s `(set! (.-_slotFnEnv mb) {})`: a bare
  ;; `call 2` ate the two operands of the four-argument hc3 store). A loud gap instead — the driver's next rung or the
  ;; template's member; the wxc frame appends the coll ABI and marks its base, the plain w5 frame's base 0 is real.
  (if (and (host-call-abi mb) (= (coll-base mb) 0))
    (__vs-w-gap)
    (do
      (let [cb (coll-base mb)]
        (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 2))              ;; hm_create → [root]
        (let [n (map-count node)]
          (loop [i 0]
            (when (< i n)
              (w5-emit-coll-key mb (map-key node i) env)   ;; [root, keyBlk]
              (w5-emit-coll-item mb (map-val node i) env)  ;; [root, keyBlk, valBlk]
              (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 3))       ;; hm_assoc_off → [root]
              (recur (inc i))))))
      (w5-coll-root-mt mb))))

(defn w5-emit-set [mb node env]
;; 2026-09-25 (THE LINK, gen-2): a HOST-CALL frame that never marked a coll base (wext, whose imports start r.bi h.c0 …) has
  ;; no hm_create / vec_create to call — the default base 0 named funcidx 2 = h.c0 and the bytes were INVALID (MEASURED: the
  ;; all-linked gen-2 failed validation at exactly one member, `-wbh-w-mb-clo-init`'s `(set! (.-_slotFnEnv mb) {})`: a bare
  ;; `call 2` ate the two operands of the four-argument hc3 store). A loud gap instead — the driver's next rung or the
  ;; template's member; the wxc frame appends the coll ABI and marks its base, the plain w5 frame's base 0 is real.
  (if (and (host-call-abi mb) (= (coll-base mb) 0))
    (__vs-w-gap)
    (do
      (let [cb (coll-base mb)]
        (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 2))              ;; hm_create → [root]
        (let [n (ir-set-count node)]
          (loop [i 0]
            (when (< i n)
              (w5-emit-coll-key mb (set-item node i) env)  ;; [root, keyBlk]
              (vs.jit.wasm-builder/i32-const mb 0)            ;; [root, keyBlk, 0]
              (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 4))       ;; box_i32(0) dummy value
              (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 3))       ;; hm_assoc_off → [root]
              (recur (inc i))))))
      (w5-coll-root-mt mb))))

;; call classification (string names from __vs_w5_call_name; = / not= omitted —
;; Clojure value-equality, not i32.eq, so they gap to JS exactly as jit.js does)
(defn w5-compare? [name] (or (= name "<") (= name ">") (= name "<=") (= name ">=")))
(defn w5-arith?   [name] (or (= name "+") (= name "-") (= name "*")))
(defn w5-bitwise? [name] (or (= name "bit-and") (= name "bit-or") (= name "bit-xor")
                             (= name "bit-shift-left") (= name "bit-shift-right")
                             (= name "unsigned-bit-shift-right")
                             (= name "__vs-shl")))   ;; Target-B B4: __vs-shl ≡ bit-shift-left (i32 n<<i)
;; weq lane — a (= a b)/(not= a b) string-equality SHAPE: each operand is an
;; interned STRING/KEYWORD literal (a slab leaf offset) or an IRLocal param (a
;; slab value-block offset by the weq ABI contract), and at least one is a
;; string/kw literal (so the comparison is provably string-typed — a purely
;; numeric = stays a gap, NOT mis-served). Both operands then emit as i32 slab
;; offsets and the weq `eq` import (knc.fromVal compare) decides equality.
(defn w5-str-or-local? [x] (or (w2-str-lit? x) (= (__vs-w-type-key x) 0x4e4c4f43)))
(defn w5-streq-operands? [a b]
  (and (w5-str-or-local? a) (w5-str-or-local? b) (or (w2-str-lit? a) (w2-str-lit? b))))
;; arith/unary result type WITHOUT projecting operands (matches W27-7's
;; fold-safe-literal rule: i32 ONLY when every operand is a |v|<=32768 int
;; literal — provably no i32 overflow — else f64, the JS-fidelity widen). This
;; is what lets a nested-loop f64 result feeding outer (+ …) type as f64 (its
;; operand isn't a literal) instead of the projection's flattened :unknown.
(defn w5-fold-safe-int-lit? [node]
  (if (= (__vs-w-type-key node) 0x4e4c4954)
    (if (= (ir-lit-kind node) 0)
      (let [v (ir-lit-int node)] (and (>= v -32768) (<= v 32768)))
      false)
    false))
(defn w5-arith-rt [a0 a1 env]
  (if (and (w5-fold-safe-int-lit? a0) (w5-fold-safe-int-lit? a1)) 0x7f 0x7c))
;; UNIT 33: the n-ary reading of w5-arith-rt — i32 iff EVERY operand is a fold-safe int literal.
(defn w5-arith-rt-n [node argc env]
  (loop [i 0]
    (if (< i argc)
      (if (w5-fold-safe-int-lit? (call-arg node i)) (recur (+ i 1)) 0x7c)
      0x7f)))
(defn w5-unary-rt [a0 env]
  (if (w5-fold-safe-int-lit? a0) 0x7f 0x7c))
;; W2 host-frame recur-counter helpers. A counter-step is (+ X lit)/(- X lit)
;; (either operand order) where X is an IRLocal (a loop-carried param/local) and
;; lit a small int literal — the (+ i 1) shape. In a host-frame fn-level recur it
;; must stay RAW i32 so it round-trips through the offset slot as a boxed INT
;; (box_i32 + unbox_i32), never an f64 box the loop test's i32 unbox would misread.
;; a counter operand is an IRLocal that is NOT a float accumulator. A body-loop
;; binding typed f64 (init/non-step feed f64 — w5-loop-mts) is a float
;; accumulator: i32-forcing its (+ acc 1) step would truncate it. Such an operand
;; is EXCLUDED here so the step falls through to the generic f64 arith arm (a
;; raw-f64 body-loop local handles it correctly). A host-frame fn-level recur
;; PARAM types as an OFFSET (w6-mt-host, != 0x7c), so it is admitted — its
;; integer-ness is separately PROVEN by w5-fn-recur-safe? (index usage) before
;; the wext frame agrees to emit it at all.
(defn w5-counter-operand? [x env]
  (and (= (__vs-w-type-key x) 0x4e4c4f43)
       (not (= (w5-value-mt x env) 0x7c))))
(defn w5-counter-step? [node env]
  (let [a0 (call-arg node 0) a1 (call-arg node 1)]
    (or (and (w5-fold-safe-int-lit? a1) (w5-counter-operand? a0 env))
        (and (w5-fold-safe-int-lit? a0) (w5-counter-operand? a1 env)))))

;; ── demote-set computation (slot-reuse fix; see w5-demote-type) ───────────────
;; A slot needs demotion when it carries BOTH an f64 binding AND an i32-valtype
;; (non-f64) binding — the analyzer reused a dead slot across incompatible wasm
;; valtypes. box_f64 (w6-mt-host-f64) is LOSSLESS for any f64 (int counters AND
;; float accumulators), so no counter-safety check is needed: the f64 binding(s)
;; at the slot demote to a FLOAT-box offset, the i32 binding fits the i32-valtype
;; local. Computed from the MARKER-FREE base env so the inner collect-pairs sees
;; raw f64 types (w5-demote-type only fires once markers are present → no
;; circularity). Duplicate slots in the result are harmless (mark is idempotent).
(defn w5-has-nonf64? [pairs slot]
  (loop [i 0]
    (if (< i (-vcount pairs))
      (if (and (= (-vnth (-vnth pairs i) 0) slot) (not (= (-vnth (-vnth pairs i) 1) 0x7c))) true (recur (inc i)))
      false)))
(defn w5-demote-slots [body env]
  (let [pairs (w5-collect-pairs body env (-vempty))
        n     (-vcount pairs)]
    (loop [i 0 v (-vempty)]
      (if (< i n)
        (let [p (-vnth pairs i) s (-vnth p 0)]
          (recur (inc i) (if (and (= (-vnth p 1) 0x7c) (w5-has-nonf64? pairs s)) (-vconj v s) v)))
        v))))
;; W2 value-safety GATE for the wext fn-level-recur wrap. A host-frame fn-level
;; recur i32-forces its counter step (a (+ p int-lit) over an OFFSET param) so it
;; round-trips as a boxed INT — value-safe for an INTEGER counter. A FLOAT
;; accumulator carried through the offset slot would become box_f64, which the
;; wext frame's int-only unbox MISREADS (a valid-but-wrong module). So the frame
;; is admitted ONLY when every recur FEED is integer-safe: a passthrough, a pure
;; int-step ((+/- p int-lit) / (inc/dec p)), or a non-arith offset value. A
;; fractional-producing feed ((+ acc 1.5) / (* i 2) / (/ x 2) / (+ a b)) is
;; REFUSED → the fn gaps to the JS arm rather than emit a wrong module. (The
;; structural feed walk lives in jit.js fn-recur-feed-unsafe, an IR-read.)
(defn w5-fn-recur-safe? [fn]
  (not (fn-recur-feed-unsafe fn)))
(defn w5-emit-compare [mb mt name]
  (if (= mt 0x7f)
    (cond (= name "<") (vs.jit.wasm-builder/i32-lt-s mb) (= name ">") (vs.jit.wasm-builder/i32-gt-s mb)
          (= name "<=") (vs.jit.wasm-builder/i32-le-s mb) :else (vs.jit.wasm-builder/i32-ge-s mb))
    (cond (= name "<") (vs.jit.wasm-builder/f64-lt mb) (= name ">") (vs.jit.wasm-builder/f64-gt mb)
          (= name "<=") (vs.jit.wasm-builder/f64-le mb) :else (vs.jit.wasm-builder/f64-ge mb))))
(defn w5-emit-arith [mb mt name]
  (if (= mt 0x7f)
    (cond (= name "+") (vs.jit.wasm-builder/i32-add mb) (= name "-") (vs.jit.wasm-builder/i32-sub mb)
          :else (vs.jit.wasm-builder/i32-mul mb))
    (cond (= name "+") (vs.jit.wasm-builder/f64-add mb) (= name "-") (vs.jit.wasm-builder/f64-sub mb)
          :else (vs.jit.wasm-builder/f64-mul mb))))
;; ── Target-B B4: emit a NUMERIC operand at f64, BOX-KIND-AWARE — the w5-coerce
;; offset→f64 arm's own "named follow-up" (its comment: "a genuine float-box host
;; operand … would need a box-tag check"). A raw i32/f64 (or w6-mt-host-f64-tagged)
;; operand emits via w5-emit-as — byte-identical to before. A plain HOST-OFFSET
;; operand (a boxed slab number of UNKNOWN kind: an INT box, or a FLOAT box now
;; that the generic arith arm's f64 results box via box_f64) reads by its
;; type-key@+0: FLOAT64 → the f64 payload @+16 directly; else the INT32 payload
;; @+16, converted. Closes the measured M5-S3 sixth wall: a NAME-self-recursive
;; counter PARAM ((+ pgl 1) → a FLOAT box fed back as the param — no recur, so
;; the W3 w6-mt-host-f64 loop-var normalization never applies) misread through
;; the int-only unbox and (< pgl gl) never terminated (_sm-advance, jit.vs:2145,
;; hand-decoded infinite recursion). Same dual-shape discipline as the grounded
;; isNaN/qFinite arms; operand DUP by idempotent re-emit (the isNaN technique —
;; params/locals re-emit free). No HANDLE guard: a handle reaching numeric
;; arith/compare traps exactly as the prior int-only unbox did (i32.load at a
;; negative offset) — no new exposure, and a numeric op over a handle is a bug
;; on the JS arm too.
;; 2026-09-28 (wave 10, L-DOUBLE-EVAL): the DUP-by-re-emit above holds only for an
;; idempotent operand (str-idem-arg?: a param/local or a literal). A CALL operand
;; was emitted three times — the tag test and both arms — so it RAN twice. MEASURED
;; on the shipped 59b7a14b: `(inc (swap! a inc))` → 3 with @a 2 (Clojure: 2, 1);
;; `(if (< (swap! e inc) 100) …)` saw @e 2; `(loop … (< i (cnt)) …)` ran (cnt)
;; twice per test; 506 of the artifact's 2,381 tag-test sites re-emitted a call.
;; Now a non-idempotent operand, in a frame with the derived i32 scratch (numbox+1,
;; the wuni/wmulti/wic reservation — w6-emit-host-operand-unboxed's gate), is
;; emitted ONCE and tee'd into the scratch; the tag test and both payload reads
;; come off the local (w5-uni-unbox-f64's shape). An idempotent operand, and a frame
;; without the scratch, keep the exact former bytes.
(defn w5-emit-num-f64 [mb a env]
  (if (= (w5-value-mt a env) (w6-mt-host))
    (let [s (+ (numbox-scratch mb) 1)]                ;; the derived i32 scratch (numbox+1)
      (if (and (>= s 1) (not (str-idem-arg? a)))
        (do (w6-emit-host-operand mb a env)           ;; off — emitted ONCE
            (vs.jit.wasm-builder/local-tee mb s)      ;; s := off
            (vs.jit.wasm-builder/i32-load mb 2 0)     ;; type-key@+0
            (vs.jit.wasm-builder/i32-const mb -151587082) ;; TYPEKEY-FLOAT64
            (vs.jit.wasm-builder/i32-eq mb)
            (vs.jit.wasm-builder/if-result-f64 mb)
            (vs.jit.wasm-builder/local-get mb s)
            (w5-unbox-f64-inline mb)                  ;; FLOAT box → f64@+16
            (vs.jit.wasm-builder/wasm-buffer-else mb)
            (vs.jit.wasm-builder/local-get mb s)
            (vs.jit.wasm-builder/i32-load mb 2 16)    ;; INT box → i32@+16
            (vs.jit.wasm-builder/f64-convert-i32-s mb)
            (vs.jit.wasm-builder/wasm-buffer-end mb))
        (do (w6-emit-host-operand mb a env)           ;; off (for the tag test)
            (vs.jit.wasm-builder/i32-load mb 2 0)     ;; type-key@+0
            (vs.jit.wasm-builder/i32-const mb -151587082) ;; TYPEKEY-FLOAT64
            (vs.jit.wasm-builder/i32-eq mb)
            (vs.jit.wasm-builder/if-result-f64 mb)
            (w6-emit-host-operand mb a env)
            (w5-unbox-f64-inline mb)                  ;; FLOAT box → f64@+16
            (vs.jit.wasm-builder/wasm-buffer-else mb)
            (w6-emit-host-operand mb a env)
            (vs.jit.wasm-builder/i32-load mb 2 16)    ;; INT box → i32@+16
            (vs.jit.wasm-builder/f64-convert-i32-s mb)
            (vs.jit.wasm-builder/wasm-buffer-end mb))))
    (w5-emit-as mb a env 0x7c)))
(defn w5-emit-bitwise [mb name]
  (cond (= name "bit-and") (vs.jit.wasm-builder/i32-and mb) (= name "bit-or") (vs.jit.wasm-builder/i32-or mb)
        (= name "bit-xor") (vs.jit.wasm-builder/i32-xor mb) (= name "bit-shift-left") (vs.jit.wasm-builder/i32-shl mb)
        (= name "bit-shift-right") (vs.jit.wasm-builder/i32-shr-s mb)
        (= name "__vs-shl") (vs.jit.wasm-builder/i32-shl mb)   ;; Target-B B4: same opcode as bit-shift-left
        :else (vs.jit.wasm-builder/i32-shr-u mb)))

;; ── (apply <add-op> rest-seq) fold lowering (Lane 2-C) ────────────────
;; w5-apply-fold-fx — the runtime fold funcidx for (apply <op> seq)'s op arg,
;; or -1 (unsupported → caller gaps). + → runtime_add (funcidx 16). *,−,/ are
;; DEFERRED: the 127-B import-section cap fits exactly ONE extra reader past the
;; frozen 0-15, and −/÷ are not an identity-0 fold (a NAMED demand, not a wrong
;; value). The op arg is the bare IRSymRef callee of the apply form.
(defn w5-apply-fold-fx [op]
  (if (= (__vs-w-type-key op) 0x4e53594d)
    (if (= (-wsrn op) "+") 15 -1)    ;; 15 = runtime_add in the w5k import frame
    -1))

;; w5-emit-apply-fold — lower (apply + seq) to a counted fold over the seq's
;; elements: acc = box_i32(0); n = unbox(count seq); for i in 0..n-1:
;;   acc = runtime_add(acc, nth(seq, box_i32 i)); leave acc (boxed offset) on the
;; stack as the i32 ()→i32 result (knc-decoded to the SAME number the JS arm's
;; (apply + xs) yields). The seq is the rest param (an IRLocal slab offset);
;; scratch locals acc/i/n are the 3 i32 locals w5k-emit-apply-module declares at
;; base = mb._applyBase. The boxed-INT32 payload sits at off+16 (runtime.vs), so
;; the loop-bound unbox is an inline i32.load — NO extra import beyond add@16.
(defn w5-emit-apply-fold [mb node env]
  (let [seqslot (ir-local-slot (call-arg node 1))
        base    (apply-base mb)
        sacc    base
        si      (+ base 1)
        sn      (+ base 2)]
    (vs.jit.wasm-builder/i32-const mb 0)                 ;; acc = box_i32(0)
    (vs.jit.wasm-builder/wasm-buffer-call mb 4)
    (vs.jit.wasm-builder/local-set mb sacc)
    (vs.jit.wasm-builder/local-get mb seqslot)           ;; n = i32.load((-vcount seq)+16)
    (vs.jit.wasm-builder/wasm-buffer-call mb 8)                   ;; runtime_count → boxed int
    (vs.jit.wasm-builder/i32-const mb 16)
    (vs.jit.wasm-builder/i32-add mb)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x28)               ;; i32.load
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x02)               ;;   align = 2 (4-byte)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)               ;;   offset = 0
    (vs.jit.wasm-builder/local-set mb sn)
    (vs.jit.wasm-builder/i32-const mb 0)                 ;; i = 0
    (vs.jit.wasm-builder/local-set mb si)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x02)               ;; block (void)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x40)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x03)               ;; loop  (void)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x40)
    (vs.jit.wasm-builder/local-get mb si)                ;; if i >= n → br_if done (depth 1)
    (vs.jit.wasm-builder/local-get mb sn)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x4e)               ;; i32.ge_s
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x0d)               ;; br_if
    (vs.jit.wasm-builder/wasm-buffer-uleb mb 1)
    (vs.jit.wasm-builder/local-get mb sacc)              ;; acc = runtime_add(acc, nth(seq, box_i32 i))
    (vs.jit.wasm-builder/local-get mb seqslot)
    (vs.jit.wasm-builder/local-get mb si)
    (vs.jit.wasm-builder/wasm-buffer-call mb 4)                  ;; box_i32(i)
    (vs.jit.wasm-builder/wasm-buffer-call mb 10)                 ;; runtime_nth → boxed elem
    (vs.jit.wasm-builder/wasm-buffer-call mb 15)                 ;; runtime_add → boxed sum
    (vs.jit.wasm-builder/local-set mb sacc)
    (vs.jit.wasm-builder/local-get mb si)                ;; i = i + 1
    (vs.jit.wasm-builder/i32-const mb 1)
    (vs.jit.wasm-builder/i32-add mb)
    (vs.jit.wasm-builder/local-set mb si)
    (w5-br mb 0)                                         ;; br 0 → re-enter loop
    (vs.jit.wasm-builder/wasm-buffer-end mb)                      ;; end loop
    (vs.jit.wasm-builder/wasm-buffer-end mb)                      ;; end block
    (vs.jit.wasm-builder/local-get mb sacc)              ;; result = acc (boxed offset)
    0x7f))

;; ── w5k-module-for shape classifiers (Lane 2-C) — consumed by runtime_abi.vs ──
;; w5k-apply-fold? — a variadic (defn vs-X [& a] (apply <foldop> a)) whose body
;; folds a supported op (+) over the single rest param. The variadic arm of the
;; count-mover: $entry takes the rest seq as ONE i32 slab offset.
(defn w5k-apply-fold? [fn]
  (and (ir-variadic? fn)
       (let [body (ir-body fn)]
         (and (= (__vs-w-type-key body) 0x4e43414c)
              (= (call-core-name body) "apply")
              (= (ir-call-argc body) 2)
              (>= (w5-apply-fold-fx (call-arg body 0)) 0)
              (= (__vs-w-type-key (call-arg body 1)) 0x4e4c4f43)))))

;; w5k-coreop-native? — a FIXED-arity fn (no capture, NOT variadic, NO self-ref,
;; NO fn-level recur, dense params) — the control-region-walk-over-kernel native slice. Its
;; body may MIX core ops (served by w5-emit-call's kernel arm) with let/loop/if/
;; arith (the control-region typed walk). Self-ref is rejected because w5-emit-self-call emits
;; `call 0`, which in the import frame hits vec_create (funcidx 0), NOT $entry
;; (funcidx 16) — so a self-recursive kernel fn gaps to the JS arm (the named
;; residual: thread $entry's funcidx into the self-call). A body LOOP (its own
;; recur) is fine — __vs-w4-contains-recur is the FN-LEVEL recur (it stops at
;; IRLoop), which needs the loop wrapper w5k does not frame.
(defn w5k-coreop-native? [fn]
  (and (not (ir-params-nil? fn))
       (= (closed-count fn) 0)
       (not (ir-variadic? fn))
       (not (body-uses-self-slot fn))
       (not (__vs-w4-contains-recur fn))
       (w4-params-dense? fn)))

;; ── Lane WB — wasm-buffer-leaf-native? : the host-bridge byte-writer LEAF slice ────────
;; The self-host of src/vs/jit/wasm_builder.vs's own leaf byte-writers — fns
;; whose body is a flat sequence of wb-put-byte/len/patch host-bridge calls
;; ending in a keyword/scalar sentinel (`:ok`), e.g. (defn i32-add [mb]
;; (wasm-buffer-put-byte mb 0x6a) :ok) or (defn if-result [mb ty] (wasm-buffer-put-byte mb 0x04)
;; (wasm-buffer-put-byte mb ty) :ok). wasm-buffer-host-module-for (runtime_abi.vs) frames these.
;; PRECISE (no validate-failure reliance): accept ONLY arity 1-2 dense-param fns
;; whose body is a do (or single expr) of i32-bridge calls + an i32-arg/literal
;; tail. A sibling call (i32-const→wasm-buffer-sleb), a let/loop, an wasm-buffer-put-f64 (f64
;; param), or a core op (nth over `positions`) fails a clause → the richer
;; frames / the JS arm serve it (named residuals). Each bridge arg is an i32
;; local or i32 literal (int/nil/true/false); an f64 literal arg → reject.
(defn wasm-buffer-leaf-arg-ok? [arg]
  (let [tn (__vs-w-type-key arg)]
    (cond
      (= tn 0x4e4c4f43)   true
      (= tn 0x4e4c4954) (let [k (ir-lit-kind arg)]
                           (or (= k 0) (= k 1) (= k 2) (= k 3)))   ;; int/nil/true/false ⇒ i32
      :else              false)))

(defn wasm-buffer-leaf-call? [node]
  (and (= (__vs-w-type-key node) 0x4e43414c)
       (>= (wasm-buffer-bridge-funcidx node) 0)                      ;; byte/len/patch only
       (let [argc (ir-call-argc node)]
         (loop [i 0]
           (if (< i argc)
             (if (wasm-buffer-leaf-arg-ok? (call-arg node i)) (recur (inc i)) false)
             true)))))

(defn wasm-buffer-leaf-tail? [node]
  (or (= (__vs-w-type-key node) 0x4e4c4954)                           ;; the sentinel return (:ok / a byte)
      (wasm-buffer-leaf-call? node)))

(defn wasm-buffer-leaf-body? [body]
  (if (= (__vs-w-type-key body) 0x4e444f20)
    (let [n (forms-count body)]
      (if (= n 0)
        false
        (loop [i 0]
          (if (< i (- n 1))
            (if (wasm-buffer-leaf-call? (forms-nth body i)) (recur (inc i)) false)
            (wasm-buffer-leaf-tail? (forms-nth body (- n 1)))))))
    (wasm-buffer-leaf-tail? body)))                                         ;; single-expr body

(defn wasm-buffer-leaf-native? [fn]
  (let [pc (param-count fn)]
    (and (>= pc 1) (<= pc 2)
         (= (closed-count fn) 0)
         (not (ir-variadic? fn))
         (w4-params-dense? fn)
         (wasm-buffer-leaf-body? (ir-body fn)))))

;; ── Lane WB — wasm-buffer-host-native? : the host-bridge byte-writer slice, BROADENED ──
;; The count-mover PAST wb-leaf-native?. wasm-buffer-leaf-native? accepts ONLY a flat do
;; of bridge calls + a literal tail (the 34 zero-control-flow leaves). The
;; loop-capable wb frame (wasm-buffer-host-module-for now declares the body's let/loop
;; locals via w5-code-begin) admits a body that MIXES the byte/len/patch bridges
;; with intrinsic arithmetic / bit ops and let/loop/if control — exactly the
;; shape of wasm-buffer-uleb / wasm-buffer-sleb (a loop building each LEB byte with bit-and /
;; shift / typed = ). The control-region typed walk owns the control flow; w5-emit-call's
;; Lane-WB bridge arm serves each __vs-wb-* call over the imported bridges, and
;; the new typed i32 =/not= arm + the bitwise/arith arms serve the operators.
;;
;; The predicate widens the body test from wasm-buffer-leaf-body? to wasm-buffer-body-native
;; (jit.js IR-walker): ≥1 wb bridge call AND every IRCall is a wb bridge OR a
;; recognised i32 intrinsic AND no collection / interop / new / fn / set! /
;; var / quote / throw / try / await node (those need the kernel/host frames or
;; gap). The arity/capture/variadic/dense fences stay (only (mb) / (mb,x) leaf
;; shapes — wasm-buffer-host-module-for frames at most a 2-param $entry). A SIBLING call
;; (e.g. i32-const → wasm-buffer-sleb) is NOT a bridge and NOT an intrinsic → the body
;; test fails → the JS arm serves it (the named residual: a wb writer that
;; composes another wb writer needs the sibling-call funcidx, out of this lane).
(defn wasm-buffer-host-native? [fn]
  (and (>= (param-count fn) 1)
       (<= (param-count fn) 2)
       (= (closed-count fn) 0)
       (not (ir-variadic? fn))
       (w4-params-dense? fn)
       (wasm-buffer-body-native (ir-body fn))))

;; ── Lane WB-f64 — wasm-buffer-f64-native? : the f64 host-bridge writer slice ───────────
;; The DEDICATED predicate for f64-const-shaped writers: arity EXACTLY 2 ([mb x]),
;; dense params, no capture/variadic, AND a LEAF do whose calls are the byte/len/
;; patch bridges + the wasm-buffer-put-f64 bridge with a literal tail, with wasm-buffer-put-f64's
;; 2nd arg being the f64 param (slot 1). wasm-buffer-f64-leaf (jit.js IR-walker)
;; enforces the body shape. Disjoint from wasm-buffer-host-native? (which REJECTS the f64
;; bridge via wasm-buffer-body-native): an i32-only writer has no wasm-buffer-put-f64 call →
;; fails wasm-buffer-f64-native? → stays on the wb-host path (byte-identical fixed point);
;; f64-const fails wasm-buffer-host-native? (the f64 bridge is FORBIDDEN there) → routed
;; here. Mutually exclusive, so the routing order in w5k-module-for is safe.
(defn wasm-buffer-f64-native? [fn]
  (and (= (param-count fn) 2)
       (= (closed-count fn) 0)
       (not (ir-variadic? fn))
       (w4-params-dense? fn)
       (wasm-buffer-f64-leaf (ir-body fn))))

;; ── P25 WP-4 — wb frame state + bridge classifier + byte-op delegates ─────────
;; Former __vs_w_* wasm-wire bridges, now this-ns .vs defns (WP-0 same-name-defn
;; + mb-scratch patterns). The _wbFrame/_wbBridgeBase state stays mb-resident
;; (census: no wasm-leg consumer); only the ACCESS migrates. Readers mirror the
;; deleted JS bodies' defaults exactly (jit_host.js wire block, pre-WP-4).
;; The mark half of the _wbFrame pair also serves runtime_abi.vs's ns-QUALIFIED
;; call site ((vs.jit-wasm/mark-wb-frame mb), wic-module-for-impl).
(defn -wbh-w-mark-wb-frame [mb] (when mb (set! (.-_wbFrame mb) true)) nil)   ;; JS leg
(defn mark-wb-frame [mb]
  (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 46 true) (-wbh-w-mark-wb-frame mb))   ;; E9 r4: 'WBUF' _wbFrame
  nil)

(defn wasm-buffer-frame [mb]
  (if mb (if (.-_wbFrame mb) true false) false))

;; reader of mb._wbBridgeBase (set to 8 by the host wb-vec-cluster glue; unset
;; everywhere else → 0 → fx+0 byte-identical). The deleted JS body's
;; typeof-number guard collapses to nil?: the field's only writer stores 8.
(defn wasm-buffer-bridge-base [mb]
  (let [b (if mb (.-_wbBridgeBase mb) nil)]
    (if (nil? b) 0 (bit-or b 0))))

;; bridge id of an IRCall whose callee is a bare/ns-qualified __vs-wb-* symref:
;; byte→0, len→1, patch→2, f64→3, else -1 (:else gap). __vs-w-callee-name
;; already returns the ns-STRIPPED short callee name ('' for non-symref /
;; failed unintern), so the classification is a pure name cond. wasm-buffer-u8
;; stays out (returns a Uint8Array — the named residual, as before).
(defn wasm-buffer-bridge-funcidx [node]
  (let [nm (-wcnm node)]
    (cond
      (= nm "wasm-buffer-put-byte")  0
      (= nm "wasm-buffer-length")   1
      (= nm "wasm-buffer-patch-byte") 2
      (= nm "wasm-buffer-put-f64")   3
      :else -1)))

;; byte-op delegates: this ns's unqualified (wasm-buffer-put-byte …)/(wasm-buffer-length …)
;; call sites resolve here; the implementation lives in wasm_builder.vs (the
;; slab-resident byte store). Qualified targets resolve to THAT ns's defns —
;; no self-munge recursion (the WP-0 trap needs an UNQUALIFIED same-key target).
(defn wasm-buffer-put-byte [mb b] (vs.jit.wasm-builder/wasm-buffer-put-byte mb b))
(defn wasm-buffer-length [mb] (vs.jit.wasm-builder/wasm-buffer-length mb))

;; ── b2 (slice-fns) — DIRECT self-recursion: `call <own funcidx>` ───────
;; A self-call `(f args)` has callee IRLocal(selfSlot), slot<0. Pure self-
;; recursion lowers to `call 0` — the single module-root func is its own
;; index 0, so NO table, NO hidden param, determinism-safe (the index is the
;; constant 0; design §4b's table machinery is exclusively for fn-as-VALUE).
;; Args are emitted at the PARAM types (param slot i → env type i; f64 for a
;; self-recursive fn, so `(dec n)`'s f64 result coerces cleanly), and the
;; produced type is the fn's declared result rbyte — threaded onto the
;; selfSlot env key by w4-module-for (self-recursion is monomorphic with
;; itself). A TAIL self-call is NOT recur: it flows here via w5-emit-tail's
;; :else → w5-emit-as → w5-emit-typed and stack-recurses exactly as the JS
;; arm does (no TCO either side — the parity the gate asserts). The negative-
;; slot IRLocal arm of w5-emit-typed stays a gap: that is the VALUE-position
;; self-ref (a first-class closure → fn-as-value, b4).
(defn w5-emit-self-call [mb node env]
  (let [ss   (call-self-slot node)
        rb   (w5-env-get env ss)                 ;; fn result type (threaded by w4-module-for); default i32
        argc (ir-call-argc node)
        mm   (multi-maxarity mb)]          ;; ≥0 ⇒ MULTI-ARITY frame: $entry takes (argc + maxArity) → redispatch
    (if (>= mm 0)
      ;; multi-arity redispatch: prepend the new argc, push the args as slab
      ;; offsets, PAD to maxArity (the target arity reads only its own params),
      ;; then call $entry (the wmulti dispatcher) — re-entering the matching arm.
      (do
        (vs.jit.wasm-builder/i32-const mb argc)               ;; leading argc
        (loop [i 0]
          (when (< i argc)
            (w5-emit-as mb (call-arg node i) env (w6-mt-host))  ;; args as slab offsets (nil/bool canonical-boxed)
            (recur (inc i))))
        (loop [i argc]
          (when (< i mm)
            (vs.jit.wasm-builder/i32-const mb 0)               ;; pad unused params to maxArity
            (recur (inc i))))
        (vs.jit.wasm-builder/wasm-buffer-call mb (self-funcidx mb))
        (w6-mt-host))
      ;; fixed-arity self-call (UNCHANGED → byte-identical, fixed-point safe)
      (do
        (loop [i 0]                                  ;; args coerced to each param's declared type
          (when (< i argc)
            (w5-emit-as mb (call-arg node i) env (w5-env-get env i))
            (recur (inc i))))
        (vs.jit.wasm-builder/wasm-buffer-call mb (self-funcidx mb))  ;; self = the module-root fn ($entry; funcidx 0 in w4, after-imports in wext)
        rb))))

;; ── =/not= over STRING operands — interned-offset identity ─────────────
;; A string/keyword literal interns (DEDUPED) to ONE slab offset (w1-emit-interned
;; "comparable by offset"); the JS arm's $._valEq on two strings is value
;; equality, which — under dedup — is EXACTLY offset identity. So a string-keyed
;; dispatch — `(defn w5-compare? [name] (or (= name "<") (= name ">") …))`,
;; `(cond (= name "count") 8 …)` — lowers to i32.eq over each operand's i32 rep:
;; a string/kw LITERAL → its interned offset (w1-emit-interned), a string-typed
;; VALUE (a param/local held as its offset) → its i32 directly. Gated by
;; w5-str-eq? so it fires ONLY when an operand is a string/kw literal (the clear
;; "string comparison" signal) and BOTH operands are i32-representable; anything
;; else falls through to the numeric w3-emit-eq arm (which gaps a string operand
;; at expr-machine-type=-1) — so a computed-string / collection `=` still gaps to
;; the JS $._valEq, value-parity intact. Numeric `=` (both i32 numbers) is
;; unchanged: w5-str-eq? needs a literal, a number isn't one.
(defn w5-emit-str-operand [mb item env]
  (if (w2-str-lit? item)
    (w1-emit-interned mb item)                   ;; string/kw literal → interned slab offset (i32 const)
    (w5-emit-as mb item env 0x7f)))              ;; an i32-typed value (a string held as its offset)
(defn w5-str-operand-ok? [item env]
  (or (w2-str-lit? item)                          ;; a string/kw literal interns to an offset
      (= (expr-machine-type item (w5-env-vec env)) 0x7f)))  ;; an i32-typed value (param string-offset)
(defn w5-str-eq? [node env]
  (let [a0 (call-arg node 0)
        a1 (call-arg node 1)]
    (and (or (w2-str-lit? a0) (w2-str-lit? a1))   ;; at least one string/kw literal ⇒ a string comparison
         (w5-str-operand-ok? a0 env)
         (w5-str-operand-ok? a1 env))))
(defn w5-emit-str-eq [mb node env negate]
  (w5-emit-str-operand mb (call-arg node 0) env)
  (w5-emit-str-operand mb (call-arg node 1) env)
  (if negate (vs.jit.wasm-builder/i32-ne mb) (vs.jit.wasm-builder/i32-eq mb))
  0x7f)

;; ── __vs-getTypeName grounding (B7): TYPE-NAME `=` fold ───────────────────────
;; (= <type-key> "<TypeName>") / (= "<TypeName>" <type-key>) lowers to a native
;; i32.eq(type-key, NODE_<NAME>) — the type-dispatch idiom that makes jit.vs's
;; (= (getTypeName node) "IRCall") / (= tn "IRSymRef") hostless. TWO gates, BOTH
;; required (the ir.vs vs-intern-fields-for hazard: a string PARAM `=` against a
;; node-name string must NOT fold):
;;   (1) one operand is a node-NAME string literal — __vs-w-node-key-for-lit > 0
;;       (a non-node-name string like "require" ⇒ 0 ⇒ no fold ⇒ host value-equality);
;;   (2) the OTHER operand is a genuine type-key — a DIRECT (__vs-w-type-key x) /
;;       (__vs-getTypeName x) call (w5-typekey-call?) OR an IRLocal whose binding
;;       was such a call (w5-typekey-slot?, stamped by w5-let-env).
;; w5-tk-operand? picks the type-key side; __vs-w-node-key-for-lit returns its
;; partner's NODE key. The type-key operand emits at i32 (w5-emit-as 0x7f → the type-key
;; load for a direct call, or local.get for the tagged local), then [i32.const
;; NODE_<NAME>] + i32.eq/ne. Result i32 0/1 (0x7f) — exactly w3-emit-eq's i32 path.
;; (P25 purge: the former __vs-w-nodes-flat caller gate is HARD-WIRED ON — flat
;; IR is the only node representation, so the arm is unconditional in its frame.)
(defn w5-tk-operand? [item env]
  (or (w5-typekey-call? item)
      (and (= (__vs-w-type-key item) 0x4e4c4f43)         ;; IRLocal
           (w5-typekey-slot? env (ir-local-slot item)))))
(defn w5-typename-eq? [node env]
  (let [a0 (call-arg node 0)
        a1 (call-arg node 1)]
    (or (and (w5-tk-operand? a0 env) (> (-wnkfl a1) 0))
        (and (w5-tk-operand? a1 env) (> (-wnkfl a0) 0)))))
(defn w5-emit-typename-eq [mb node env negate]
  (let [a0  (call-arg node 0)
        a1  (call-arg node 1)
        tk  (if (w5-tk-operand? a0 env) a0 a1)            ;; the type-key operand
        lit (if (w5-tk-operand? a0 env) a1 a0)            ;; its node-name string-literal partner
        key (-wnkfl lit)]
    (w5-emit-as mb tk env 0x7f)                           ;; type-key i32 (native load / local.get)
    (vs.jit.wasm-builder/i32-const-int mb key)                ;; NODE_<NAME>
    (if negate (vs.jit.wasm-builder/i32-ne mb) (vs.jit.wasm-builder/i32-eq mb))
    0x7f))

;; ── Target-B B1: pure-scalar type/coll predicate over the slab block ──────────
;; The operand of qNilish/isBoolean/isString/isStr/qNotObject is a slab PRIMITIVE
;; (number/string/nil/bool), so the predicate is a native type-key read: the i32
;; type-key @+0 of the operand block (kernel_native_coll.js _typeKey) equals one
;; of `keys` (the TYPEKEY_* constants verified by execution against the live slab,
;; scratchpad/typekey_probe.mjs). Shared shape with the isSym arm (~2937):
;;   • a memory.size out-of-slab HANDLE guard — a knc HANDLE (keyword/coll/float/
;;     bigint/sentinel — anything not slab-encodable) is an out-of-slab offset, so
;;     the predicate returns 0 (false) instead of trapping on the load. False IS
;;     the JS answer for every pure-scalar pred over a non-scalar handle (a keyword
;;     is not nil/bool/string; and is an object so qNotObject→false), so the guard
;;     makes the native pred TOTAL, matching JS.
;;   • box the raw i32 0/1 → a canonical BOOL offset (frame-aware: uni r.bb /
;;     pure-wext frozen 24) so it propagates through an and/or let-join AS AN
;;     OFFSET (the isSym coercion lesson, B0-status §"Attempt 2 FIX" — a non-final
;;     `and` operand left raw 0x7f gapped the join). Result-type w6-mt-host
;;     (w5-call-mt agrees, ~1766).
(defn w5-emit-typekey-pred [mb operand env keys]
  (w6-emit-host-operand mb operand env)                    ;; off  [guard test]
  (vs.jit.wasm-builder/memory-size mb)
  (vs.jit.wasm-builder/i32-const-int mb 65536)
  (vs.jit.wasm-builder/i32-mul mb)
  (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536 ?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb 0)                     ;; HANDLE → predicate false
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (loop [i 0]                                              ;; in-slab: (tk==k0)|(tk==k1)|…
    (when (< i (-vcount keys))
      (w6-emit-host-operand mb operand env)                ;; off
      (vs.jit.wasm-builder/i32-load mb 2 0)                ;; type-key i32@+0
      (vs.jit.wasm-builder/i32-const-int mb (-vnth keys i))  ;; TYPEKEY_<k> (never a leaf: i32-const-int)
      (vs.jit.wasm-builder/i32-eq mb)
      (when (> i 0) (vs.jit.wasm-builder/i32-or mb))       ;; OR with the running disjunction
      (recur (inc i))))
  (vs.jit.wasm-builder/wasm-buffer-end mb)                          ;; end if (result i32 0/1)
  (if (uni-flag mb)
    (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))
    (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-box-bool)))
  (w6-mt-host))                                            ;; boxed BOOL offset

;; B2/S3 discriminant-guarded type-key predicate (the UNSAFE preds isObject/isArray,
;; which the bridge returns TRUE for over a runtime-array HANDLE — Array.isArray /
;; typeof==='object' — while a bare native type-key test says false → divergence). Folds
;; the S3 discriminant: runtime_is_slab_form(off) ? (tk==k0)|… box-bool : host-leg
;; u.f1(name, off) [the JS bridge → boxed BOOL]. Both legs → boxed BOOL offset (w6-mt-host),
;; matching the isObject/isArray inference. Separate from w5-emit-typekey-pred so the SAFE
;; preds (isList/isVector/isKeyword/isMap, B1-flipped) stay byte-identical.
(defn w5-emit-typekey-pred-sf [mb node env keys sffi noff]
  (w6-emit-host-operand mb (call-arg node 0) env)  ;; off  [discriminant test]
  (vs.jit.wasm-builder/wasm-buffer-call mb sffi)                    ;; runtime_is_slab_form(off) → 1|0
  (vs.jit.wasm-builder/if-result-i32 mb)
  (loop [i 0]                                              ;; THEN slab FORM: (tk==k0)|…
    (when (< i (-vcount keys))
      (w6-emit-host-operand mb (call-arg node 0) env)
      (vs.jit.wasm-builder/i32-load mb 2 0)                ;; type-key i32@+0
      (vs.jit.wasm-builder/i32-const-int mb (-vnth keys i))  ;; never a leaf: i32-const-int
      (vs.jit.wasm-builder/i32-eq mb)
      (when (> i 0) (vs.jit.wasm-builder/i32-or mb))
      (recur (inc i))))
  (if (uni-flag mb)
    (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))
    (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-box-bool)))   ;; raw 0/1 → boxed BOOL offset
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6-emit-host-operand mb (call-arg node 0) env)         ;; ELSE handle: d1(off, name)
  (w5-emit-dcall mb noff (wu-fi-d1))                      ;; → boxed BOOL offset (JS bridge)
  (vs.jit.wasm-builder/wasm-buffer-end mb)
  (w6-mt-host))                                            ;; boxed BOOL offset

;; ── port3/vocab: nil? / not — TOTAL native decode over the uni value rep ─────
;; The two highest-crossing bare NO-BODY-FOUND callees (u.f-leg census: nil?
;; 38,040 · not 13,849 runtime crossings; 149 · 64 static call sites across
;; 107 · 50 members of the committed vs1.wasm). Bare names can never match an
;; F1(c) member arm (vs1 exports zero bare-name fns), so the only path to zero
;; is a name-keyed native arm — this one. Semantics are the JS defs verbatim:
;;   nil? (runtime_host.js `'nil?':`)  x === null || x === undefined
;;   not  (runtime_host.js `'not':`)   x === null || x === undefined || x === false
;; Over the uni rep both are pure reads (the w1r native-truthiness decode's own
;; value universe, w5-emit-test-generic):
;;   · off == 0            — the fv nil sentinel                    → nil?/not true
;;   · the NIL block       — CID LO word 0xEAEAEAEA @+0 AND @+4     → nil?/not true
;;   · the BOOL_FALSE block — 0x88888888 @+0 AND @+4                → not true (nil? false)
;;   · an out-of-slab HANDLE — null/undefined/false are knc-encodable and NEVER
;;     ride the handle table (w1r decode's argument)                → both false
;;   · every other in-slab block (INT/FLOAT/STRING/FORM/…)          → both false
;; The operand is emitted ONCE and held in the derived truthiness scratch
;; (numbox+1 — reserved unconditionally by wuni/wmulti-local-bytes; the
;; w5-anode-push-ref-n tee precedent), so a non-idempotent operand (a nested
;; call) is NEVER re-emitted — no idem gate needed, unlike the re-emitting
;; typekey preds above. Result boxes via the frame's CONDITIONAL r.bb
;; (boxbool-fi) → canonical BOOL offset (w6-mt-host; the uni named-call
;; inference default, so no w5-call-mt row is needed). The arms are gated on
;; (boolbox-abi mb): r.bb is planned by the has-nilbool recognizer
;; (jit_host.js W6_BOOL_OPS — 'not' was already a member; 'nil?' added with
;; this arm), and the gate makes an unplanned r.bb call impossible even if the
;; set edit is reverted — the un-planned body keeps its u.fN host leg.
;; Sequence proven by execution over live-slab toVal values + handles + the 0
;; sentinel: test/v_vsinvs_vocab_nilnot_arm_test.mjs.
(defn w5-emit-nilnot-pred [mb operand env nil-only?]
  (let [ts (+ (numbox-scratch mb) 1)]                ;; derived truthiness scratch
    (w6-emit-host-operand mb operand env)                   ;; [off] — emitted ONCE
    (vs.jit.wasm-builder/local-tee mb ts)                   ;; [off]  ts := off
    (vs.jit.wasm-builder/i32-eqz mb)                        ;; off == 0 (fv nil sentinel)?
    (vs.jit.wasm-builder/if-result-i32 mb)
    (vs.jit.wasm-builder/i32-const mb 1)                    ;; 0 → true
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (vs.jit.wasm-builder/local-get mb ts)
    (vs.jit.wasm-builder/memory-size mb)
    (vs.jit.wasm-builder/i32-const-int mb 65536)
    (vs.jit.wasm-builder/i32-mul mb)
    (vs.jit.wasm-builder/i32-ge-u mb)                       ;; out-of-slab HANDLE?
    (vs.jit.wasm-builder/if-result-i32 mb)
    (vs.jit.wasm-builder/i32-const mb 0)                    ;; handle → live object → false
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (vs.jit.wasm-builder/local-get mb ts)                   ;; NIL? (both CID halves)
    (vs.jit.wasm-builder/i32-load mb 2 0)
    (vs.jit.wasm-builder/i32-const mb -353703190)           ;; NIL_VALUE_CID_LO 0xEAEAEAEA
    (vs.jit.wasm-builder/i32-eq mb)
    (vs.jit.wasm-builder/local-get mb ts)
    (vs.jit.wasm-builder/i32-load mb 2 4)
    (vs.jit.wasm-builder/i32-const mb -353703190)
    (vs.jit.wasm-builder/i32-eq mb)
    (vs.jit.wasm-builder/i32-and mb)
    (when (not nil-only?)                                   ;; not: | BOOL_FALSE
      (vs.jit.wasm-builder/local-get mb ts)
      (vs.jit.wasm-builder/i32-load mb 2 0)
      (vs.jit.wasm-builder/i32-const mb -2004318072)        ;; BOOL_FALSE_CID_LO 0x88888888
      (vs.jit.wasm-builder/i32-eq mb)
      (vs.jit.wasm-builder/local-get mb ts)
      (vs.jit.wasm-builder/i32-load mb 2 4)
      (vs.jit.wasm-builder/i32-const mb -2004318072)
      (vs.jit.wasm-builder/i32-eq mb)
      (vs.jit.wasm-builder/i32-and mb)
      (vs.jit.wasm-builder/i32-or mb))
    (vs.jit.wasm-builder/wasm-buffer-end mb)                         ;; end handle-if
    (vs.jit.wasm-builder/wasm-buffer-end mb)                         ;; end zero-if (raw i32 0/1)
    (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb)) ;; → canonical BOOL offset
    (w6-mt-host)))

;; ── port3/vocab: STAGED-NOT-ARMED owners for the bare-JS NUMBER trio ─────────
;; js/Math.trunc · js/Number.isFinite · js/Number.isInteger (u.f0–f3 residents,
;; owner design at core.vs vs--subvec-coerce). NO dispatch arm calls these yet
;; — arming is gated on pinning the consumers' i32 result domain (a finite
;; |x| ≥ 2^31 clamps under trunc_sat where the JS leg carries the full double).
;; Sequences execution-proven over the live slab by
;; test/v_vsinvs_vocab_nilnot_arm_test.mjs. Raw opcodes via wasm-buffer-byte where the
;; builder has no writer (the i32.eqz precedent): f64.eq 0x61 · f64.ne 0x62 ·
;; f64.abs 0x99 · f64.trunc 0x9d · i32.trunc_sat_f64_s 0xFC 0x02.
;;
;; w5-emit-f64-int-cast — consumes one f64 (stack), leaves the i32 int-cast:
;; the (if (js/Number.isFinite x) (js/Math.trunc x) 0) cluster, exactly.
;; `fs` is the frame's f64 numbox scratch (numboxScratch — f64-typed by
;; wuni-local-bytes; reserved unconditionally in uni/wmulti frames).
(defn w5-emit-f64-int-cast [mb]
  (let [fs (numbox-scratch mb)]
    (vs.jit.wasm-builder/local-tee mb fs)                   ;; [x]      fs := x
    (vs.jit.wasm-builder/local-get mb fs)                   ;; [x, x]
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x61)                   ;; f64.eq → not-NaN
    (vs.jit.wasm-builder/local-get mb fs)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x99)                   ;; f64.abs
    (vs.jit.wasm-builder/f64-const mb 1.7976931348623157e308) ;; DBL_MAX
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x65)                   ;; f64.le → finite magnitude (|x| ≤ DBL_MAX; +Inf fails)
    (vs.jit.wasm-builder/i32-and mb)                        ;; finite = notNaN & |x|≤MAX
    (vs.jit.wasm-builder/if-result-i32 mb)
    (vs.jit.wasm-builder/local-get mb fs)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0xFC)                   ;; i32.trunc_sat_f64_s
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x02)
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (vs.jit.wasm-builder/i32-const mb 0)                    ;; NaN/±Inf → 0 (the JS contract)
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    0x7f))

;; w5-emit-f64-isinteger — consumes one f64, leaves the raw i32 0/1 verdict:
;; js/Number.isInteger ≡ finite & (f64.trunc(x) == x). Verdict-only (no int
;; conversion), so it has NO i32-range caveat, unlike the int-cast above.
(defn w5-emit-f64-isinteger [mb]
  (let [fs (numbox-scratch mb)]
    (vs.jit.wasm-builder/local-tee mb fs)                   ;; [x]      fs := x
    (vs.jit.wasm-builder/local-get mb fs)                   ;; [x, x]
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x61)                   ;; f64.eq → not-NaN
    (vs.jit.wasm-builder/local-get mb fs)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x99)                   ;; f64.abs
    (vs.jit.wasm-builder/f64-const mb 1.7976931348623157e308)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x65)                   ;; f64.le → finite magnitude
    (vs.jit.wasm-builder/i32-and mb)
    (vs.jit.wasm-builder/local-get mb fs)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x9d)                   ;; f64.trunc
    (vs.jit.wasm-builder/local-get mb fs)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x61)                   ;; f64.eq → trunc(x)==x
    (vs.jit.wasm-builder/i32-and mb)                        ;; integer = finite & integral
    0x7f))

;; w5-emit-f64-pow2 — port3/vocab tranche 2: STAGED-NOT-ARMED owner for the
;; js/Math.pow POWER-OF-TWO slice. Consumes one i32 exponent k (stack), leaves
;; the f64 2^k. The ONLY live js/Math.pow call sites in the compiled .vs
;; sources are jit.vs j-lit-float:588/591/592 — every one is (js/Math.pow 2 k)
;; with integer k (2^32 · 2^52 · 2^-1074 · 2^(exp-1075), exp ∈ [1,2046] ⇒
;; k ∈ [-1074, 971]) reconstructing an IEEE-754 double from its LE bit pair.
;; The owner is TOTAL over all i32 k anyway (the trio's totality discipline):
;;   · k ≥ 1024          → +Inf            (2^1024 overflows the double)
;;   · -1022 ≤ k ≤ 1023  → NORMAL: bits = (k+1023) << 52, f64.reinterpret_i64
;;   · -1074 ≤ k < -1022 → SUBNORMAL: bits = 1 << (k+1074)  (k=-1074 ⇒ bit 0,
;;     the minimum subnormal 5e-324; boundary CONSISTENT with the normal arm:
;;     both spell 2^-1022 identically — (1<<52) == ((−1022+1023)<<52))
;;   · k < -1074         → +0.0            (underflow-to-zero; ROUND-TO-EVEN
;;     agreement with js/Math.pow(2,-1075)==0 proven by execution, not assumed)
;; Semantics == js/Math.pow(2, k) for EVERY i32 k — Math.pow on radix 2 with
;; integer exponent is exact IEEE construction, no libm approximation caveat
;; (proven over the full boundary corpus incl. ±1 off every band edge by
;; test/v_vsinvs_vocab_pow2_owner_test.mjs — the trio's walled-emitter model).
;; i64 appears ONLY transiently on the operand stack (no i64 local — the
;; scratch is the derived-truthiness i32 slot numbox+1, the nilnot precedent;
;; frames without that reservation must not arm this, same gate as the trio).
;; NO dispatch arm calls this yet — arming is gated on the integrator's
;; re-emit + stitch, exactly like the int-cast/isinteger owners above.
;; Raw opcodes via wasm-buffer-byte where the builder has no writer (the trio's
;; precedent): i32.ge_s 0x4e · if(result f64) 0x04 0x7c · i64.const 0x42 ·
;; i64.extend_i32_s 0xac · i64.shl 0x86 · f64.reinterpret_i64 0xbf.
;; port3/vocab-3: the two f64 CONSTANTS (+Inf, +0.0) were respelled from
;; (f64-const mb js/Infinity) / (f64-const mb 0.0) to raw 0x44 + wasm-buffer-bytes —
;; byte-identical (wasm-buffer-put-f64 writes IEEE-754 LE bytes, jit_host.js:4111),
;; re-proven by this owner's own gate 2/2. Two reasons, both from the
;; w5-emit-f64-ieee-special header below: `js/Infinity` here MOVED the very
;; bare-JS crossing the family exists to remove into the emitter's own source,
;; and f64-const routes through the wasm-buffer-put-f64 bridge that the native wb-body
;; path forbids (jit_host.js:7752). pow2 is now pure i32 byte writes.
(defn w5-emit-f64-pow2 [mb]
  (let [ts (+ (numbox-scratch mb) 1)]                ;; i32 scratch (nilnot slot)
    (vs.jit.wasm-builder/local-tee mb ts)                   ;; [k]      ts := k
    (vs.jit.wasm-builder/i32-const mb 1024)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x4e)                   ;; i32.ge_s → overflow band?
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x04)                   ;; if
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x7c)                   ;;   (result f64)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x44)                   ;; k ≥ 1024 → +Inf
    (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x00 0x00 0x00 0x00 0x00 0x00 0xf0 0x7f])
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (vs.jit.wasm-builder/local-get mb ts)
    (vs.jit.wasm-builder/i32-const mb -1022)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x4e)                   ;; i32.ge_s → normal band?
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x04)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x7c)
    (vs.jit.wasm-builder/local-get mb ts)                   ;; bits = (k+1023) << 52
    (vs.jit.wasm-builder/i32-const mb 1023)
    (vs.jit.wasm-builder/i32-add mb)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0xac)                   ;; i64.extend_i32_s
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x42)                   ;; i64.const 52
    (vs.jit.wasm-builder/wasm-buffer-byte mb 52)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x86)                   ;; i64.shl
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0xbf)                   ;; f64.reinterpret_i64
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (vs.jit.wasm-builder/local-get mb ts)
    (vs.jit.wasm-builder/i32-const mb -1074)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x4e)                   ;; i32.ge_s → subnormal band?
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x04)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x7c)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x42)                   ;; i64.const 1
    (vs.jit.wasm-builder/wasm-buffer-byte mb 1)
    (vs.jit.wasm-builder/local-get mb ts)                   ;; bits = 1 << (k+1074)
    (vs.jit.wasm-builder/i32-const mb 1074)
    (vs.jit.wasm-builder/i32-add mb)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0xac)                   ;; i64.extend_i32_s
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x86)                   ;; i64.shl
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0xbf)                   ;; f64.reinterpret_i64
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x44)                   ;; k < -1074 → +0.0
    (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x00 0x00 0x00 0x00 0x00 0x00 0x00 0x00])
    (vs.jit.wasm-builder/wasm-buffer-end mb)                         ;; end subnormal-if
    (vs.jit.wasm-builder/wasm-buffer-end mb)                         ;; end normal-if
    (vs.jit.wasm-builder/wasm-buffer-end mb)                         ;; end overflow-if
    0x7c))

;; w5-emit-f64-ieee-special — port3/vocab-3 tranche 3: STAGED-NOT-ARMED owner
;; for the LAST bare-JS number-family names left in the compiled .vs sources,
;; js/Infinity and js/NaN. Consumes one f64 mantissa (stack), leaves the f64
;; IEEE special value: the (if (= mant 0) js/Infinity js/NaN) cluster at
;; jit.vs j-lit-float:590, exactly — the exp==2047 band of the very same
;; IEEE-754 decode whose other two bands w5-emit-f64-pow2 already owns
;; (js/Math.pow at :588/:591/:592) and whose integer test
;; w5-emit-f64-isinteger owns (js/Number.isInteger at :594). With this the
;; f64 builtin-owner family covers j-lit-float's ENTIRE bare-JS vocabulary.
;;   · mant == 0 (either sign of zero) → +Inf  (0x7FF0000000000000)
;;   · mant != 0, INCLUDING NaN        → NaN   (0x7FF8000000000000, canonical)
;; TOTAL over the whole f64 operand universe, and the totality rests on
;; f64.eq's own semantics rather than on any consumer range:
;;   · -0.0 → f64.eq(-0.0, 0.0) == 1 → +Inf, agreeing with JS (-0 === 0)
;;   · NaN  → f64.eq(NaN,  0.0) == 0 → NaN,  agreeing with JS (NaN === 0 false)
;; so unlike w5-emit-f64-int-cast this owner has NO i32-result-domain caveat and
;; nothing to pin on its consumers — it is verdict-free f64 → f64. It also needs
;; NO scratch local (unlike the pow2/int-cast/isinteger owners): the operand is
;; consumed exactly once by the f64.eq, so nothing is re-emitted and no numbox
;; slot has to be reserved — this owner is safe in a frame that reserves none.
;; The sign bit is NOT applied here: j-lit-float negates at :593 itself, so the
;; owner must leave +Inf (proven, not assumed — see the test's third leg).
;; ALL THREE f64 constants are written as RAW bytes (wasm-buffer-byte 0x44 + wasm-buffer-bytes)
;; rather than via f64-const, for two independent reasons:
;;   (1) (f64-const mb js/Infinity) would MOVE this very crossing into
;;       jit_wasm.vs instead of removing it — a bare-JS global read in the
;;       emitter's own source. Raw bytes keep the owner bare-JS-free, which is
;;       the point of the tranche. (pow2 was respelled the same way in this
;;       tranche, retiring the last avoidable live js/Infinity in the tree.)
;;   (2) f64-const calls the wasm-buffer-put-f64 bridge, which the native wb-body path
;;       FORBIDS (jit_host.js:7752 WB_F64 reject set — "f64-param bridge →
;;       reject"). Raw bytes make the whole owner pure i32 byte writes, so no
;;       f64 bridge and no .vs LIT_FLOAT appears in it at all.
;; Byte-identical either way (wasm-buffer-put-f64 writes IEEE-754 LE bytes,
;; jit_host.js:4111), and the byte vectors are pinned by a dedicated test leg.
;; Sequence execution-proven 3/3 over both signed zeros, both infinities, NaN,
;; the full j-lit-float mantissa range and the f64 extremes:
;; test/v_vsinvs_vocab_ieee_special_owner_test.mjs (the tranche-1/2
;; walled-emitter model; pure module, zero imports, zero locals).
;; NO dispatch arm calls this yet — arming is gated on the integrator's re-emit
;; + stitch, exactly like the int-cast / isinteger / pow2 owners above.
(defn w5-emit-f64-ieee-special [mb]
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x44)                   ;; f64.const +0.0
  (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x00 0x00 0x00 0x00 0x00 0x00 0x00 0x00])
  (vs.jit.wasm-builder/f64-eq mb)                         ;; [mant == 0]
  (vs.jit.wasm-builder/if-result-f64 mb)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x44)                   ;; f64.const +Inf
  (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x00 0x00 0x00 0x00 0x00 0x00 0xf0 0x7f])
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x44)                   ;; f64.const NaN
  (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x00 0x00 0x00 0x00 0x00 0x00 0xf8 0x7f])
  (vs.jit.wasm-builder/wasm-buffer-end mb)
  0x7c)

;; w5-emit-kwsym-pred — qIsKwOrSym (ir.js: (f._type==='keyword')||isSym(f)). Not a pure
;; type-key OR (the sym disjunct needs the STRING byte-pattern), so a dedicated arm: the
;; same memory.size HANDLE guard + box-bool as w5-emit-typekey-pred, but the in-slab body is
;;   (tk==KEYWORD) | ((tk==STRING) & (len>1) & (byte0==0x01))   ;; isKeyword | isSym
;; The operand is a local/param or a pure read (idempotent), re-emitted per disjunct via
;; w6-emit-host-operand (same as isSym @3033 / w5-emit-typekey-pred).
(defn w5-emit-kwsym-pred [mb operand env]
  (w6-emit-host-operand mb operand env)                    ;; off  [guard test]
  (vs.jit.wasm-builder/memory-size mb)
  (vs.jit.wasm-builder/i32-const-int mb 65536)
  (vs.jit.wasm-builder/i32-mul mb)
  (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536 ?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb 0)                     ;; HANDLE → false
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6-emit-host-operand mb operand env)                    ;; (tk == KEYWORD)
  (vs.jit.wasm-builder/i32-load mb 2 0)
  (vs.jit.wasm-builder/i32-const mb 1801812343)            ;; TYPEKEY_KEYWORD 0x6b657977
  (vs.jit.wasm-builder/i32-eq mb)
  (w6-emit-host-operand mb operand env)                    ;; (tk == STRING)
  (vs.jit.wasm-builder/i32-load mb 2 0)
  (vs.jit.wasm-builder/i32-const mb -1684234958)           ;; TYPEKEY_STRING
  (vs.jit.wasm-builder/i32-eq mb)
  (w6-emit-host-operand mb operand env)                    ;; & (len > 1)
  (vs.jit.wasm-builder/i32-load mb 2 16)
  (vs.jit.wasm-builder/i32-const mb 1)
  (vs.jit.wasm-builder/i32-gt-s mb)
  (vs.jit.wasm-builder/i32-and mb)
  (w6-emit-host-operand mb operand env)                    ;; & (byte0 == 0x01)
  (vs.jit.wasm-builder/i32-load8-u mb 0 24)
  (vs.jit.wasm-builder/i32-const mb 1)
  (vs.jit.wasm-builder/i32-eq mb)
  (vs.jit.wasm-builder/i32-and mb)
  (vs.jit.wasm-builder/i32-or mb)                          ;; isKeyword | isSym
  (vs.jit.wasm-builder/wasm-buffer-end mb)                          ;; end if (result i32 0/1)
  (if (uni-flag mb)
    (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))
    (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-box-bool)))
  (w6-mt-host))                                            ;; boxed BOOL offset

;; ── Z2 UNIT-1 — the typeof/instanceof family arm ─────────────────────────
;; The Z2-held "raw typeof/instanceof has no in-cluster spelling" family
;; (jsTypeof · charCode0 · isStringForm · isBooleanForm · isKeywordForm ·
;; isRegExpForm; isSymForm rides the shipped isSym arm by alias at its
;; dispatch row), resolved the eqStrict way: NATIVE CID/type-key dispatch at
;; every call site, TOTAL-or-host-leg (never silently wrong), NO leaf defn —
;; the arm IS the port and the JS mirror stays as the host-leg resolution
;; surface (the W1 eq-typekey / heapclass-pred discipline verbatim; mirrors:
;; core_host.js:3281-3282 bare `runtime.jsTypeof`/`charCode0`, jit_host.js
;; _uniHostCall grounded intrinsics for the isXForm five — both are named
;; staleness-gate resolution surfaces and MUST NOT be deleted at regen).
;;
;; Shared guard shape (w5-eq-emit-bad? reused): x == 0 (the fv nil sentinel)
;; or an out-of-slab HANDLE → the value-correct host leg u.f1(name, x).
;; Unlike the B1 guard-to-false preds, the handle leg here must ASK, not
;; assume: a JS string > KNC_STRING_BYTE_CAP (8192, kernel_native_coll.js)
;; rides a handle (toVal throws → JS fallback), so isStringForm(long-string)
;; is TRUE only via the host leg. In-slab, a ROPE block (kernel CID
;; 0xbdbdbea9 = -1111638359, the eq-arm's non-admitted class) IS a string
;; value no type-key test can see → rope-host? routes it to the host leg for
;; the two string-answering members (isStringForm/charCode0); every other
;; member maps a rope to its correct FALSE / -1 natively (a rope decodes to
;; a JS string — not a boolean, keyword, regex, or symbol).
;; Every leg yields a boxed offset → w6-mt-host = the named-call inference
;; default (the heapclass-pred argument) — NO w5-call-mt arm needed.
;; isNumberForm is NOT in the family (deliberate): its live body carries the
;; !isSlabForm(f) state-guard (form_runtime.js:250, last-wins layer) whose
;; offset-collision behavior a pure type-key arm cannot reproduce — it stays
;; host-routed with its recorded reason (jit.vs:1258 pins the JS-text leg).
(defn w5-emit-jstype-host-leg [mb node env]                ;; d1(x, name) → boxed offset
  (w6-emit-host-operand mb (call-arg node 0) env)
  (w5-emit-dcall mb (-wcoff node) (wu-fi-d1)))

;; `typeof x === '<class>'`-style predicate: bad → host; in-slab rope (when
;; rope-host?) → host; else (tk==k0)|(tk==k1)|… → box-bool → BOOL offset.
;; Value-parity per member (JS twin = the fv-decoded host body):
;;   isStringForm  [STRING]        a STRING_LEAF decodes to a JS string —
;;                                 marker symbols included, and JS says true
;;                                 for them too (analyze-literal tests
;;                                 isSymForm FIRST, analyzer.vs:109).
;;   isBooleanForm [BOOL_T|BOOL_F] only BOOL blocks decode to booleans.
;;   isKeywordForm [KEYWORD]       only a KEYWORD block decodes to the
;;                                 {_type:'keyword'} carrier (knc
;;                                 _keywordCreate). The NATIVE test reads NO
;;                                 property, so the $.propOrGet in-trap that
;;                                 held the LEAF port never exists here.
;;   isRegExpForm  [REGEX]         TYPEKEY_REGEX 0x72677870 = 1919383664
;;                                 (computed from the authoritative hex;
;;                                 kernel_native_coll.js:621's inline decimal
;;                                 "1919318128" is a typo'd comment) decodes
;;                                 to the {_type:'regex'} carrier; a live
;;                                 RegExp is JS-heap-only → handle → host.
(defn w5-emit-jstype-pred [mb node env keys rope-host?]
  (let [x (call-arg node 0)]
    (w5-eq-emit-bad? mb x env)                             ;; x==0 | out-of-slab HANDLE ?
    (vs.jit.wasm-builder/if-result-i32 mb)
    (w5-emit-jstype-host-leg mb node env)                  ;; THEN: host → boxed BOOL
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (when rope-host?
      (w5-eq-emit-word-eq mb x env -1111638359)            ;; tk == ROPE 0xbdbdbea9 ?
      (vs.jit.wasm-builder/if-result-i32 mb)
      (w5-emit-jstype-host-leg mb node env)                ;; THEN: a rope IS a string → host
      (vs.jit.wasm-builder/wasm-buffer-else mb))
    (loop [i 0]                                            ;; (tk==k0)|(tk==k1)|…
      (when (< i (-vcount keys))
        (w5-eq-emit-word-eq mb x env (-vnth keys i))
        (when (> i 0) (vs.jit.wasm-builder/i32-or mb))
        (recur (inc i))))
    (if (uni-flag mb)                                  ;; raw 0/1 → canonical BOOL offset
      (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))
      (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-box-bool)))
    (when rope-host? (vs.jit.wasm-builder/wasm-buffer-end mb))
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (w6-mt-host)))                                         ;; boxed BOOL offset, every leg

;; jsTypeof(x) → the typeof STRING, natively for the four PROVEN decode
;; classes only (the W1 eq-typekey admission discipline): INT32 → "number" ·
;; STRING_LEAF → "string" · BOOL_T/BOOL_F → "boolean" · NIL → "object"
;; (typeof null). EVERYTHING else in-slab (FLOAT box, BIGINT, rope, regex,
;; forms, keywords, colls) and every handle/0 → the host leg — value-correct
;; for "bigint"/"function"/"undefined"/"symbol" without enumerating them.
;; Results are emit-time-interned STRING_LEAF constants (__vs-wasmInternStr,
;; the same fixed-point-proven dedup the weq leaves ride); the dispatch row
;; gates all four offsets ≥ 0 so a slab-less frame falls to the generic call.
(defn w5-emit-jstypeof [mb node env]
  (let [x (call-arg node 0)]
    (w5-eq-emit-bad? mb x env)                             ;; x==0 | HANDLE ?
    (vs.jit.wasm-builder/if-result-i32 mb)
    (w5-emit-jstype-host-leg mb node env)                  ;; THEN: host typeof → STRING offset
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (w5-eq-emit-word-eq mb x env -791621423)               ;; INT32 box 0xd0d0d0d1 ?
    (vs.jit.wasm-builder/if-result-i32 mb)
    (vs.jit.wasm-builder/i32-const mb (__vs-wasmInternStr "number"))
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (w5-eq-emit-word-eq mb x env -1684234958)              ;; STRING_LEAF 0x9b9c9d32 ?
    (vs.jit.wasm-builder/if-result-i32 mb)
    (vs.jit.wasm-builder/i32-const mb (__vs-wasmInternStr "string"))
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (w5-eq-emit-word-eq mb x env -1414812757)              ;; BOOL_TRUE 0xabababab ?
    (w5-eq-emit-word-eq mb x env -2004318072)              ;; BOOL_FALSE 0x88888888 ?
    (vs.jit.wasm-builder/i32-or mb)
    (vs.jit.wasm-builder/if-result-i32 mb)
    (vs.jit.wasm-builder/i32-const mb (__vs-wasmInternStr "boolean"))
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (w5-eq-emit-word-eq mb x env -353703190)               ;; NIL 0xeaeaeaea ?
    (vs.jit.wasm-builder/if-result-i32 mb)
    (vs.jit.wasm-builder/i32-const mb (__vs-wasmInternStr "object"))
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (w5-emit-jstype-host-leg mb node env)                  ;; float/bigint/rope/… → host
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (w6-mt-host)))                                         ;; STRING offset, every leg

;; charCode0(x) → INT offset: `typeof x==='string' && x.length>0 ?
;; x.charCodeAt(0) : -1` (core_host.js:3282). Native ONLY where the slab
;; byte IS the UTF-16 code unit: a STRING_LEAF with len>0 whose byte0
;; (u8@+24, UTF-8) < 0x80 — ASCII, where UTF-8 byte == charCodeAt(0). A
;; byte0 >= 0x80 leads a multi-byte sequence (UTF-8 byte != UTF-16 unit) →
;; host leg. Empty string / any non-STRING in-slab block (decodes to a
;; non-string) → -1. Rope → host (a rope IS a string with a real
;; charCodeAt(0) the leaf test can't see). box_i32 = r.bi = funcidx 0
;; UNCONDITIONALLY in every wu-flag frame (the strLen arm's proven constant,
;; runtime_abi.vs wuni:1272) → boxed INT offset on every leg = w6-mt-host =
;; the named-call inference default, exactly what the generic u.f1 returns
;; today — downstream consumers are byte-level unchanged.
(defn w5-emit-charcode0 [mb node env]
  (let [x (call-arg node 0)]
    (w5-eq-emit-bad? mb x env)                             ;; x==0 | HANDLE ?
    (vs.jit.wasm-builder/if-result-i32 mb)
    (w5-emit-jstype-host-leg mb node env)                  ;; THEN: host → boxed INT
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (w5-eq-emit-word-eq mb x env -1684234958)              ;; STRING_LEAF ?
    (vs.jit.wasm-builder/if-result-i32 mb)
    (w6-emit-host-operand mb x env)                        ;; len i32@+16 > 0 ?
    (vs.jit.wasm-builder/i32-load mb 2 16)
    (vs.jit.wasm-builder/i32-const mb 0)
    (vs.jit.wasm-builder/i32-gt-s mb)
    (vs.jit.wasm-builder/if-result-i32 mb)
    (w6-emit-host-operand mb x env)                        ;; byte0 u8@+24 < 0x80 ?
    (vs.jit.wasm-builder/i32-load8-u mb 0 24)
    (vs.jit.wasm-builder/i32-const mb 128)
    (vs.jit.wasm-builder/i32-lt-u mb)
    (vs.jit.wasm-builder/if-result-i32 mb)
    (w6-emit-host-operand mb x env)                        ;; ASCII: byte0 IS charCodeAt(0)
    (vs.jit.wasm-builder/i32-load8-u mb 0 24)
    (vs.jit.wasm-builder/wasm-buffer-call mb 0)                     ;; box_i32 (r.bi = funcidx 0) → INT offset
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (w5-emit-jstype-host-leg mb node env)                  ;; non-ASCII lead byte → host
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (vs.jit.wasm-builder/i32-const mb -1)                  ;; empty string → -1
    (vs.jit.wasm-builder/wasm-buffer-call mb 0)                     ;; box_i32 → INT offset
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (w5-eq-emit-word-eq mb x env -1111638359)              ;; ROPE 0xbdbdbea9 ?
    (vs.jit.wasm-builder/if-result-i32 mb)
    (w5-emit-jstype-host-leg mb node env)                  ;; a rope is a string → host
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (vs.jit.wasm-builder/i32-const mb -1)                  ;; non-string block → -1
    (vs.jit.wasm-builder/wasm-buffer-call mb 0)                     ;; box_i32 → INT offset
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (w6-mt-host)))                                         ;; boxed INT offset, every leg

;; w5-emit-stringlit-pred — isStringLit (analyzer_scope.js: typeof x==='string' && !isSym(x)).
;; A plain string LITERAL = a slab STRING block that is NOT a symbol marker. The composite
;; reuses the EXACT isSym byte-logic, inverted and conjoined with isString:
;;   (tk==STRING) & !((len>1) & (byte0==0x01))     ;; isString & NOT isSym-bytes
;; Same memory.size out-of-slab HANDLE guard + frame-aware box-bool as the isSym arm / the
;; B1 helpers (a non-slab handle → false; a string is always slab-encodable so never a handle,
;; so the native answer matches the JS ref over every representation). The operand re-emits per
;; read via w6-emit-host-operand (a local/param or a pure read — idempotent). Both component
;; arms (isString 0x6d, isSym 0x68) are already grounded; this is their conjunction.
(defn w5-emit-stringlit-pred [mb operand env]
  (w6-emit-host-operand mb operand env)                    ;; off  [guard test]
  (vs.jit.wasm-builder/memory-size mb)
  (vs.jit.wasm-builder/i32-const-int mb 65536)
  (vs.jit.wasm-builder/i32-mul mb)
  (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536 ?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb 0)                     ;; HANDLE → false (not a string literal)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6-emit-host-operand mb operand env)                    ;; (tk == STRING)
  (vs.jit.wasm-builder/i32-load mb 2 0)
  (vs.jit.wasm-builder/i32-const mb -1684234958)           ;; TYPEKEY_STRING
  (vs.jit.wasm-builder/i32-eq mb)
  (w6-emit-host-operand mb operand env)                    ;; (len > 1)
  (vs.jit.wasm-builder/i32-load mb 2 16)
  (vs.jit.wasm-builder/i32-const mb 1)
  (vs.jit.wasm-builder/i32-gt-s mb)
  (w6-emit-host-operand mb operand env)                    ;; & (byte0 == 0x01)
  (vs.jit.wasm-builder/i32-load8-u mb 0 24)
  (vs.jit.wasm-builder/i32-const mb 1)
  (vs.jit.wasm-builder/i32-eq mb)
  (vs.jit.wasm-builder/i32-and mb)                         ;; (len>1)&(byte0==0x01) = isSym-bytes
  (vs.jit.wasm-builder/i32-eqz mb)                         ;; NOT isSym-bytes
  (vs.jit.wasm-builder/i32-and mb)                         ;; (tk==STRING) & !isSym-bytes
  (vs.jit.wasm-builder/wasm-buffer-end mb)                          ;; end if (result i32 0/1)
  (if (uni-flag mb)
    (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))
    (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-box-bool)))
  (w6-mt-host))                                            ;; boxed BOOL offset

;; w5-emit-gitprefix-pred — isGitPrefixNs (analyzer_scope.js: /^io\.github\./ || /^io\.gitlab\./).
;; A PREFIX test over a STRING ns: starts with the 10-byte "io.github." OR "io.gitlab.". Because
;; it is a prefix (len >= 10), ALL 10 prefix bytes are within the block — no stale-byte mask / OOB
;; concern (unlike an exact-len set). The two prefixes share word0 "io.g" (@+24), byte8 'b' (@+32)
;; and byte9 '.' (@+33); they differ ONLY at word1 (@+28): "ithu" vs "itla". So:
;;   (len>=10) & (w0==1731096425) & ((w1==1969779817)|(w1==1634497641)) & (b8=='b') & (b9=='.')
;; LE byte-packs verified by /tmp/gen_consts.mjs. memory.size HANDLE guard + box-bool as usual.
(defn w5-emit-gitprefix-pred [mb operand env]
  (w6-emit-host-operand mb operand env)                    ;; off  [guard test]
  (vs.jit.wasm-builder/memory-size mb)
  (vs.jit.wasm-builder/i32-const-int mb 65536)
  (vs.jit.wasm-builder/i32-mul mb)
  (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536 ?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb 0)                     ;; HANDLE → false
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6-emit-host-operand mb operand env)                    ;; (len > 9)  i.e. len >= 10
  (vs.jit.wasm-builder/i32-load mb 2 16)
  (vs.jit.wasm-builder/i32-const mb 9)
  (vs.jit.wasm-builder/i32-gt-s mb)
  (w6-emit-host-operand mb operand env)                    ;; & (w0 @+24 == "io.g")
  (vs.jit.wasm-builder/i32-load mb 2 24)
  (vs.jit.wasm-builder/i32-const mb 1731096425)
  (vs.jit.wasm-builder/i32-eq mb)
  (vs.jit.wasm-builder/i32-and mb)
  (w6-emit-host-operand mb operand env)                    ;; & ((w1 @+28 == "ithu") | (w1 == "itla"))
  (vs.jit.wasm-builder/i32-load mb 2 28)
  (vs.jit.wasm-builder/i32-const mb 1969779817)            ;; "ithu" (github)
  (vs.jit.wasm-builder/i32-eq mb)
  (w6-emit-host-operand mb operand env)
  (vs.jit.wasm-builder/i32-load mb 2 28)
  (vs.jit.wasm-builder/i32-const mb 1634497641)            ;; "itla" (gitlab)
  (vs.jit.wasm-builder/i32-eq mb)
  (vs.jit.wasm-builder/i32-or mb)
  (vs.jit.wasm-builder/i32-and mb)
  (w6-emit-host-operand mb operand env)                    ;; & (byte8 @+32 == 'b' 98)
  (vs.jit.wasm-builder/i32-load8-u mb 0 32)
  (vs.jit.wasm-builder/i32-const mb 98)
  (vs.jit.wasm-builder/i32-eq mb)
  (vs.jit.wasm-builder/i32-and mb)
  (w6-emit-host-operand mb operand env)                    ;; & (byte9 @+33 == '.' 46)
  (vs.jit.wasm-builder/i32-load8-u mb 0 33)
  (vs.jit.wasm-builder/i32-const mb 46)
  (vs.jit.wasm-builder/i32-eq mb)
  (vs.jit.wasm-builder/i32-and mb)
  (vs.jit.wasm-builder/wasm-buffer-end mb)                          ;; end if (result i32 0/1)
  (if (uni-flag mb)
    (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))
    (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-box-bool)))
  (w6-mt-host))                                            ;; boxed BOOL offset

;; w5-emit-strset-pred — EXACT-match string-set membership (isSpecialForm). Generalizes
;; w9-emit-witprim-pred to >4-byte constants: each constant is a fixed 7-int row
;;   [len  pat0 mask0  pat1 mask1  pat2 mask2]   (words @+24/@+28/@+32, LE byte-pack, signed)
;; and the per-constant term is
;;   (len==L) & ((w0&m0)==p0) [& ((w1&m1)==p1) if m1≠0] [& ((w2&m2)==p2) if m2≠0]
;; OR-folded over all constants. A word is emitted only when its mask≠0 (so a ≤4-byte constant
;; never loads @+28). Masks zero stale bytes ≥len in a partial trailing word (rule 12 — eve never
;; zeros). LE packs verified by /tmp/gen_consts.mjs. memory.size HANDLE guard + box-bool as usual.
;; (NB: a >8-byte constant's term loads @+32 on EVERY operand incl. short ones — the slab's
;; page-slack makes that read in-bounds, same precedent as w9's @+24 load on a 2-byte WIT scalar;
;; the wired gate over 2-byte operands ("fn"/"do"/"if") is the OOB safety test, by execution.)
;; A MEMBER, not a def (bug pass unit 22, 2026-09-19): the slab leg's var registry holds only
;; int-literal defs and member fns (p23-bake-boot.mjs Z3-d / Z3-v), so a vector def read as a
;; VALUE is a vr-get miss and the whole emit gaps at w5-emit-strset-pred; a member returning
;; the vector literal compiles and runs hostlessly (measured on the carry-#20 cut: rc 0).
(defn w5-special-form-consts []
  ;; the 26 SPECIAL_FORMS (analyzer.js:69). len pat0 mask0 pat1 mask1 pat2 mask2
  [3 6710628 16777215 0 0 0 0          ;; "def"
   2 28262 65535 0 0 0 0               ;; "fn"
   3 2780774 16777215 0 0 0 0          ;; "fn*"
   3 7628140 16777215 0 0 0 0          ;; "let"
   4 712271212 -1 0 0 0 0              ;; "let*"
   2 26217 65535 0 0 0 0               ;; "if"
   2 28516 65535 0 0 0 0               ;; "do"
   4 1886351212 -1 0 0 0 0             ;; "loop"
   5 1886351212 -1 42 255 0 0          ;; "loop*"
   5 1969448306 -1 114 255 0 0         ;; "recur"
   5 1953461617 -1 101 255 0 0         ;; "quote"
   5 1869768820 -1 119 255 0 0         ;; "throw"
   3 7959156 16777215 0 0 0 0          ;; "try"
   5 1668571491 -1 104 255 0 0         ;; "catch"
   7 1634625894 -1 7957612 16777215 0 0 ;; "finally"
   3 7824750 16777215 0 0 0 0          ;; "new"
   4 561276275 -1 0 0 0 0              ;; "set!"
   2 29550 65535 0 0 0 0               ;; "ns"
   3 7496054 16777215 0 0 0 0          ;; "var"
   3 2782058 16777215 0 0 0 0          ;; "js*"
   8 1630368618 -1 1953063287 -1 0 0   ;; "js-await"
   7 1952867684 -1 6647929 16777215 0 0 ;; "deftype"
   11 1885758820 -1 1869901682 -1 7106403 16777215  ;; "defprotocol"
   11 1702131813 -1 1949131886 -1 6647929 16777215  ;; "extend-type"
   5 1718904172 -1 110 255 0 0         ;; "letfn"
   12 1953397107 -1 1898805345 -1 1702129525 -1])   ;; "syntax-quote"
(defn w5-emit-strset-pred [mb operand env consts]
  (w6-emit-host-operand mb operand env)                    ;; off  [guard test]
  (vs.jit.wasm-builder/memory-size mb)
  (vs.jit.wasm-builder/i32-const-int mb 65536)
  (vs.jit.wasm-builder/i32-mul mb)
  (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536 ?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb 0)                     ;; HANDLE → not in the set
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (let [n (-vcount consts)]
    (loop [i 0 first true]
      (when (< i n)
        (let [L  (-vnth consts i)       p0 (-vnth consts (+ i 1)) m0 (-vnth consts (+ i 2))
              p1 (-vnth consts (+ i 3)) m1 (-vnth consts (+ i 4))
              p2 (-vnth consts (+ i 5)) m2 (-vnth consts (+ i 6))]
          (w6-emit-host-operand mb operand env)            ;; (len == L)
          (vs.jit.wasm-builder/i32-load mb 2 16)
          (vs.jit.wasm-builder/i32-const mb L)
          (vs.jit.wasm-builder/i32-eq mb)
          (w6-emit-host-operand mb operand env)            ;; & ((w0 & m0) == p0)
          (vs.jit.wasm-builder/i32-load mb 2 24)
          (vs.jit.wasm-builder/i32-const-int mb m0)
          (vs.jit.wasm-builder/i32-and mb)
          (vs.jit.wasm-builder/i32-const-int mb p0)
          (vs.jit.wasm-builder/i32-eq mb)
          (vs.jit.wasm-builder/i32-and mb)
          (when (not= m1 0)                                ;; & ((w1 & m1) == p1)  [bytes 4-7]
            (w6-emit-host-operand mb operand env)
            (vs.jit.wasm-builder/i32-load mb 2 28)
            (vs.jit.wasm-builder/i32-const-int mb m1)
            (vs.jit.wasm-builder/i32-and mb)
            (vs.jit.wasm-builder/i32-const-int mb p1)
            (vs.jit.wasm-builder/i32-eq mb)
            (vs.jit.wasm-builder/i32-and mb))
          (when (not= m2 0)                                ;; & ((w2 & m2) == p2)  [bytes 8-11]
            (w6-emit-host-operand mb operand env)
            (vs.jit.wasm-builder/i32-load mb 2 32)
            (vs.jit.wasm-builder/i32-const-int mb m2)
            (vs.jit.wasm-builder/i32-and mb)
            (vs.jit.wasm-builder/i32-const-int mb p2)
            (vs.jit.wasm-builder/i32-eq mb)
            (vs.jit.wasm-builder/i32-and mb))
          (when (not first) (vs.jit.wasm-builder/i32-or mb)) ;; OR with the running disjunction
          (recur (+ i 7) false)))))
  (vs.jit.wasm-builder/wasm-buffer-end mb)                          ;; end if (result i32 0/1)
  (if (uni-flag mb)
    (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))
    (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-box-bool)))
  (w6-mt-host))                                            ;; boxed BOOL offset

;; ── Target-B B9: w9-emit-witprim-pred — constant WIT-scalar set membership ─────
;; Emits the native body for (__vs-witPrimHas name): is the operand STRING_LEAF one
;; of the 12 frozen WIT scalars? Every primitive is ≤4 ASCII bytes, so a SINGLE
;; i32.load@+24 holds its chars; per constant the test is
;;   (len@+16 == L_i) & ((i32@+24 & mask_i) == pat_i)
;; OR'd over the 12. pat_i is the little-endian byte pattern (signed-i32 form) and
;; mask_i zeroes bytes ≥ L_i — MANDATORY because eve never zeros reused blocks (rule
;; 12): a STRING_LEAF reused for a longer string then sliced shorter could carry stale
;; trailing bytes at +24. The constant table is a flat vec [L pat mask L pat mask …];
;; the masks/patterns were computed from the live STRING_LEAF layout (verified by a
;; scratchpad probe: typekey -1684234958@+0, len@+16, bytes@+24 little-endian).
;;   bool/char are L4 (mask -1 = 0xFFFFFFFF); the rest are L2/L3.
;; Shares the memory.size out-of-slab HANDLE guard + the frame-aware box-bool with
;; w5-emit-typekey-pred (a non-slab handle → false; result is a canonical BOOL offset
;; so it propagates through an and/or let-join). The operand re-emits per read via
;; w6-emit-host-operand (a local/param or a pure interop result — idempotent).
;; a MEMBER, not a def — the same var-registry class as w5-special-form-consts (unit 22)
(defn w9-wit-consts []
  ;; L  pattern(LE byte-pack, signed-i32)  mask   (verified from the live STRING_LEAF
  ;; layout — bytes@+24 little-endian: pat = b0 | b1<<8 | b2<<16 [| b3<<24])
  [4 1819242338 -1            ;; "bool" 0x6c6f6f62
   4 1918986339 -1            ;; "char" 0x72616863
   2       14453 65535        ;; "u8"  0x00003875
   3     3551605 16777215     ;; "u16" 0x00363175
   3     3289973 16777215     ;; "u32" 0x00323375
   3     3421813 16777215     ;; "u64" 0x00343675
   2       14451 65535        ;; "s8"  0x00003873
   3     3551603 16777215     ;; "s16" 0x00363173
   3     3289971 16777215     ;; "s32" 0x00323373
   3     3421811 16777215     ;; "s64" 0x00343673
   3     3289958 16777215     ;; "f32" 0x00323366
   3     3421798 16777215])   ;; "f64" 0x00343666
(defn w9-emit-witprim-pred [mb operand env]
  (w6-emit-host-operand mb operand env)                    ;; off  [guard test]
  (vs.jit.wasm-builder/memory-size mb)
  (vs.jit.wasm-builder/i32-const-int mb 65536)
  (vs.jit.wasm-builder/i32-mul mb)
  (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536 ?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb 0)                     ;; HANDLE → not a WIT primitive
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (let [consts (w9-wit-consts)
        n      (-vcount consts)]
    (loop [i 0]                                            ;; 12 constants, 3 ints each
      (when (< i n)
        (let [L    (-vnth consts i)
              pat  (-vnth consts (+ i 1))
              mask (-vnth consts (+ i 2))]
          (w6-emit-host-operand mb operand env)            ;; (len == L)
          (vs.jit.wasm-builder/i32-load mb 2 16)           ;; length i32@+16
          (vs.jit.wasm-builder/i32-const mb L)
          (vs.jit.wasm-builder/i32-eq mb)
          (w6-emit-host-operand mb operand env)            ;; & ((bytes & mask) == pat)
          (vs.jit.wasm-builder/i32-load mb 2 24)           ;; bytes i32@+24 (LE)
          (vs.jit.wasm-builder/i32-const-int mb mask)
          (vs.jit.wasm-builder/i32-and mb)                 ;; mask off stale bytes ≥ len (rule 12)
          (vs.jit.wasm-builder/i32-const-int mb pat)
          (vs.jit.wasm-builder/i32-eq mb)
          (vs.jit.wasm-builder/i32-and mb)                 ;; (len==L) & (bytes==pat)
          (when (> i 0) (vs.jit.wasm-builder/i32-or mb))   ;; OR with the running disjunction
          (recur (+ i 3))))))
  (vs.jit.wasm-builder/wasm-buffer-end mb)                          ;; end if (result i32 0/1)
  (if (uni-flag mb)
    (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))
    (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-box-bool)))
  (w6-mt-host))                                            ;; boxed BOOL offset

;; ── Target-B B3 — strfn frame body gate (runtime_abi.vs strfn-module-for) ──────
;; str-groundable-body? — is `body` a PURE string-on-strings leaf tree the
;; dispatcher-free strfn frame can lower natively? The grounded leaves: 1-arg
;; __vs-strLen / __vs-mungeMethod, 2-arg __vs-strStartsWith / __vs-j6StartsWith /
;; __vs-substr. Args are a param/local (offset), a string/keyword literal (interned
;; offset), an int literal (substr's index), or a NESTED grounded leaf call (recurse).
;; Narrow BY DESIGN — a body with ANY non-grounded op returns false, strfn gaps, and
;; the def falls through to wuni UNCHANGED (the _emitWasmDefBundle validate-guard +
;; fall-through → fixed-point safe, no Target-A corpus form regresses).
(declare str-groundable-call?)
;; an ARG to a grounded leaf is representable as a stack value (offset / boxed int).
(defn str-arg-ok? [arg]
  (let [tn (__vs-w-type-key arg)]
    (cond
      (= tn 0x4e4c4f43) true                                       ;; param/local → offset
      (w2-str-lit? arg) true                                      ;; string/kw lit → interned offset
      (and (= tn 0x4e4c4954) (= (ir-lit-kind arg) 0)) true   ;; int literal (substr index)
      (and (= tn 0x4e43414c) (str-groundable-call? arg)) true       ;; nested grounded call
      :else false)))
;; an IDEMPOTENT (safely re-emittable) arg — a param/local or a literal. substr
;; re-emits its STRING arg (once for the slice, once for the length), so that arg
;; must NOT be a call (which would double-execute / double-allocate).
(defn str-idem-arg? [arg]
  (or (= (__vs-w-type-key arg) 0x4e4c4f43) (w2-str-lit? arg)))
;; ── W1 host-cut (w1r): JS-HEAP-CLASS predicate over a slab-or-handle operand ──
;; __vs-isCons / __vs-isLazySeq / __vs-isRef test `x instanceof <JS class>`
;; (core_host.js Cons/LazySeq/Ref). Those classes are JS-heap-only: knc/toVal
;; cannot encode them (they ride the uni handle table as NEGATIVE i32), and
;; fv/fromVal NEVER decodes an in-slab block into one (kernel_native_coll has
;; no Cons/LazySeq/Ref producer; the fv cursor-view/anode/passthrough legs
;; yield ReaderBase/plain objects/numbers). So an IN-SLAB operand answers
;; FALSE natively (boxed canonical BOOL_FALSE — the isSym/B1 join lesson);
;; an out-of-slab operand (a handle — the ONLY carrier a Cons can ride) falls
;; to the value-correct host leg u.f1(name, off) → boxed BOOL. Both legs are
;; boxed BOOL offsets → w6-mt-host (the named-call inference default — no
;; w5-call-mt arm needed). Contrast the s2 __vs-isRef arm (~4983): it
;; hard-codes FALSE on the handle side (why it is coll-refs-gated); this one
;; keeps the host leg, so it is TOTAL and value-correct over every rep.
;; MEASURED motive (.work/w1r/io-count-probe.mjs, 1179B/50-defn read): these
;; three names crossed u.f1 11,250x ON SLAB-OFFSET ARGS (isCons:o 4500 +
;; isLazySeq:o 4500 + isRef:o 2250) = the dominant per-form host surface.
;; raw?=false: VALUE position — both legs a boxed canonical BOOL offset
;; (byte-identical to the pre-fusion emitter). raw?=true: pred-in-TEST fusion
;; (w1-eq-bool-arms) — the `if` consumes a RAW i32 0/1, NO box call at all:
;; the host leg's boxed BOOL unboxes inline via the pinned BOOL_FALSE CID
;; word (@+0 != 0x88888888 → 1; the pred host leg returns strictly a BOOL
;; block, so the one-word compare is total); the in-slab leg is i32.const 0
;; directly. Kills BOTH the r.bb box crossing AND the inline-truthiness
;; decode bytes at every test site (the +80KB vs1 growth clawback).
(defn w5-emit-heapclass-pred-x [mb node env raw?]
  (w6-emit-host-operand mb (call-arg node 0) env)   ;; off  [guard test]
  (vs.jit.wasm-builder/memory-size mb)
  (vs.jit.wasm-builder/i32-const-int mb 65536)
  (vs.jit.wasm-builder/i32-mul mb)
  (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536 ?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (w6-emit-host-operand mb (call-arg node 0) env)   ;; THEN handle: host leg
  (w5-emit-dcall mb (-wcoff node) (wu-fi-d1))       ;; d1 → boxed BOOL (JS bridge)
  (when raw?
    (vs.jit.wasm-builder/i32-load mb 2 0)                  ;; boxed BOOL → raw: @+0 != BOOL_FALSE CID word
    (vs.jit.wasm-builder/i32-const mb -2004318072)         ;; 0x88888888
    (vs.jit.wasm-builder/i32-ne mb))
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (vs.jit.wasm-builder/i32-const mb 0)                     ;; ELSE in-slab: NEVER a JS-heap Cons/LazySeq/Ref
  (when (not raw?)
    (if (uni-flag mb)
      (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))
      (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-box-bool)))) ;; → canonical BOOL_FALSE offset
  (vs.jit.wasm-builder/wasm-buffer-end mb)
  (if raw? 0x7f (w6-mt-host)))                             ;; raw 0/1 | boxed BOOL offset
(defn w5-emit-heapclass-pred [mb node env]
  (w5-emit-heapclass-pred-x mb node env false))

;; ── W1 eq typekey arm (w1-eq-bool-arms): =/not=/__vs-eqStrict over slab pairs ──
;; MEASURED motive (.work/w1r/io-count-probe.mjs, 1179B/50-defn read): eqStrict:oo
;; 2,401 + =:oo 2,250 u.f2 crossings — the largest surviving u.f2 class. THE TRAP
;; (w1r status, verified): runtime_val_eq's structural eq DIVERGES from these call
;; sites' `===`-over-fv-decode semantics (two fv decodes of the SAME coll offset
;; are fresh JS objects → NOT ===), so the sound arm is CID-word typekey dispatch,
;; TOTAL-or-fallback (never silently wrong):
;;   · both INT32 boxes (@+0 word 0xd0d0d0d1)   → payload i32.eq @+16 (fv gives
;;     the payload numbers; ===/V._EQ_ both compare them numerically).
;;   · both STRING_LEAF (@+0 word 0x9b9c9d32)   → r.qe runtime_str_eq_p content-eq
;;     (fv gives JS strings; === and V._EQ_ are both content equality). Ropes
;;     (0xbdbdbea9) are NOT admitted → host.
;;   · both ∈ {BOOL_FALSE 0x88888888, BOOL_TRUE 0xabababab, NIL 0xeaeaeaea}
;;     → the @+0 CID word alone determines the decoded primitive (false/true/
;;     null), so word-eq IS value-eq under both semantics.
;;   · ANYTHING else — FLOAT box (5 === 5.0 crosses the INT/FLOAT typekey line),
;;     colls/FORM/ANODE/SYM (identity-vs-structural divergence), rope, mixed —
;;     → the value-correct host leg u.f2(name, a, b), the EXACT pre-arm path.
;;   · same-offset ⇒ true is SUBSUMED within the admitted classes (equal payload/
;;     content/word); a blanket same-offset→true was REJECTED: under eqStrict a
;;     coll offset compared to itself decodes to two fresh objects → false today.
;; Guard: operand==0 (the fv nil sentinel) or out-of-slab HANDLE → host leg.
;; Operands are re-emitted per push → gated str-idem-arg? (param/local/lit; the
;; heapclass/cursor-arm discipline). raw?=false: every leg yields a boxed BOOL
;; offset (host leg boxes via u.f2's tv; native legs via boxbool-fi — live
;; because =/not=/__vs-eqStrict are all in W6_BOOL_OPS → nb? imports r.bn/r.bb).
;; raw?=true (pred-in-test fusion): native legs leave raw 0/1; the host leg
;; unboxes inline via the BOOL_FALSE CID word (strictly-BOOL result). name-off
;; picks the host resolver: "="/"not=" (u.f2 → V._EQ_; not= host leg is already
;; negated by name) or the interned __vs-eqStrict callee; `negate` inverts ONLY
;; the native legs (i32.eqz), keeping host/native leg values aligned.
(defn w5-eq-emit-bad? [mb x env]
  (w6-emit-host-operand mb x env)
  (vs.jit.wasm-builder/i32-eqz mb)                         ;; x == 0 (fv nil sentinel)
  (w6-emit-host-operand mb x env)
  (vs.jit.wasm-builder/memory-size mb)
  (vs.jit.wasm-builder/i32-const-int mb 65536)
  (vs.jit.wasm-builder/i32-mul mb)
  (vs.jit.wasm-builder/i32-ge-u mb)                        ;; x >= memory.size*65536 → handle
  (vs.jit.wasm-builder/i32-or mb))
(defn w5-eq-emit-word-eq [mb x env w]
  (w6-emit-host-operand mb x env)
  (vs.jit.wasm-builder/i32-load mb 2 0)                    ;; @+0 CID word
  (vs.jit.wasm-builder/i32-const-int mb w)
  (vs.jit.wasm-builder/i32-eq mb))
(defn w5-eq-emit-safe? [mb x env]                          ;; @+0 ∈ {BOOL_F, BOOL_T, NIL}
  (w5-eq-emit-word-eq mb x env -2004318072)                ;; BOOL_FALSE 0x88888888
  (w5-eq-emit-word-eq mb x env -1414812757)                ;; BOOL_TRUE  0xabababab
  (vs.jit.wasm-builder/i32-or mb)
  (w5-eq-emit-word-eq mb x env -353703190)                 ;; NIL        0xeaeaeaea
  (vs.jit.wasm-builder/i32-or mb))
(defn w5-eq-emit-host-leg [mb node env name-off raw?]
  (w6-emit-host-operand mb (call-arg node 0) env)
  (w6-emit-host-operand mb (call-arg node 1) env)
  (w5-emit-dcall mb name-off (wu-fi-d2))                   ;; d2 → boxed BOOL offset
  (when raw?
    (vs.jit.wasm-builder/i32-load mb 2 0)                  ;; strictly-BOOL result → raw via CID word
    (vs.jit.wasm-builder/i32-const mb -2004318072)
    (vs.jit.wasm-builder/i32-ne mb)))
(defn w5-eq-emit-finish [mb negate raw?]                   ;; native-leg tail: negate + box
  (when negate (vs.jit.wasm-builder/i32-eqz mb))
  (when (not raw?)
    (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))))
(defn w5-emit-eq-typekey [mb node env negate name-off raw?]
  (let [a (call-arg node 0)
        b (call-arg node 1)]
    (w5-eq-emit-bad? mb a env)                             ;; a nil-sentinel/handle?
    (w5-eq-emit-bad? mb b env)                             ;; b nil-sentinel/handle?
    (vs.jit.wasm-builder/i32-or mb)
    (vs.jit.wasm-builder/if-result-i32 mb)
    (w5-eq-emit-host-leg mb node env name-off raw?)        ;; THEN: host (value-correct)
    (vs.jit.wasm-builder/wasm-buffer-else mb)                       ;; ELSE: both in-slab
    (w5-eq-emit-word-eq mb a env -791621423)               ;; INT32 box 0xd0d0d0d1
    (w5-eq-emit-word-eq mb b env -791621423)
    (vs.jit.wasm-builder/i32-and mb)
    (vs.jit.wasm-builder/if-result-i32 mb)
    (w6-emit-host-operand mb a env)                        ;; THEN: payload i32.eq @+16
    (vs.jit.wasm-builder/i32-load mb 2 16)
    (w6-emit-host-operand mb b env)
    (vs.jit.wasm-builder/i32-load mb 2 16)
    (vs.jit.wasm-builder/i32-eq mb)
    (w5-eq-emit-finish mb negate raw?)
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (w5-eq-emit-word-eq mb a env -1684234958)              ;; STRING_LEAF 0x9b9c9d32
    (w5-eq-emit-word-eq mb b env -1684234958)
    (vs.jit.wasm-builder/i32-and mb)
    (vs.jit.wasm-builder/if-result-i32 mb)
    (w6-emit-host-operand mb a env)                        ;; THEN: r.qe content-eq → raw 0/1
    (w6-emit-host-operand mb b env)
    (vs.jit.wasm-builder/wasm-buffer-call mb (w5-eq-arm-fi env))
    (w5-eq-emit-finish mb negate raw?)
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (w5-eq-emit-safe? mb a env)                            ;; both ∈ {BOOL_F,BOOL_T,NIL}?
    (w5-eq-emit-safe? mb b env)
    (vs.jit.wasm-builder/i32-and mb)
    (vs.jit.wasm-builder/if-result-i32 mb)
    (w6-emit-host-operand mb a env)                        ;; THEN: CID-word eq IS value eq
    (vs.jit.wasm-builder/i32-load mb 2 0)
    (w6-emit-host-operand mb b env)
    (vs.jit.wasm-builder/i32-load mb 2 0)
    (vs.jit.wasm-builder/i32-eq mb)
    (w5-eq-emit-finish mb negate raw?)
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (w5-eq-emit-host-leg mb node env name-off raw?)        ;; ELSE: FLOAT/coll/sym/rope/mixed → host
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (if raw? 0x7f (w6-mt-host))))
;; every arg [i, argc) of a grounded call is a representable stack value? Used by
;; the variadic-arity B3 concat arms ((str …) / strConcat3 / strSlice) where each
;; operand is emitted ONCE (no idempotency constraint — no re-emit).
(defn str-args-all-ok? [node argc]
  (loop [i 0]
    (cond (>= i argc) true
          (not (str-arg-ok? (call-arg node i))) false
          :else (recur (+ i 1)))))
(defn str-groundable-call? [node]
  (and (= (__vs-w-type-key node) 0x4e43414c)
       (let [cn (-wcnm node) argc (ir-call-argc node)]
         (cond
           (and (= argc 1) (or (= cn "__vs-strLen") (= cn "__vs-mungeMethod")))
           (str-arg-ok? (call-arg node 0))
           ;; __vs-toStr(s) / __vs-jsToString(s) — B3-C1 STRING arm. String(s)===s is a
           ;; native IDENTITY only when s is a STRING; admit ONLY a param/local (a trusted
           ;; string under the string-on-strings frame contract) or a string/kw literal
           ;; (str-idem-arg?) — NOT an int literal nor a nested non-string call (String(5)
           ;; ="5" ≠ identity; strLen/startsWith/etc return non-strings). The number arm
           ;; (needs runtime_num_to_str) + object/symbol/keyword arm (objmodel/print lane)
           ;; stay host — the C1 split (B03-status.md "toStr/jsToString split").
           (and (= argc 1) (or (= cn "__vs-toStr") (= cn "__vs-jsToString")))
           (str-idem-arg? (call-arg node 0))
           ;; __vs-jsonStringify(s) / __vs-j6Json(s) — B3-C2a. JSON.stringify(s) for a
           ;; STRING s = runtime_json_str_escape (quote + escape) → STRING. Admit ONLY a
           ;; string operand (str-idem-arg?: param/local trusted-string under the frame
           ;; contract, or string/kw literal); a non-string operand reaches JS coercion
           ;; rules the escaper does not mirror → stays host. The self-hosted callers all
           ;; pass strings (JS-literal escaping + source-map; B03-status.md).
           (and (= argc 1) (or (= cn "__vs-jsonStringify") (= cn "__vs-j6Json")))
           (str-idem-arg? (call-arg node 0))
           (and (= argc 2) (or (= cn "__vs-strStartsWith") (= cn "__vs-j6StartsWith")))
           (and (str-arg-ok? (call-arg node 0)) (str-arg-ok? (call-arg node 1)))
           (and (= argc 2) (= cn "__vs-substr"))                  ;; arg0 re-emitted → must be idempotent
           (and (str-idem-arg? (call-arg node 0)) (str-arg-ok? (call-arg node 1)))
           ;; ── B3 string-CONSTRUCTOR/predicate leaves (this lane) ──
           ;; (str a b) / (str a b c …): associative concat → runtime_str / nested
           ;; runtime_str. Each operand emitted ONCE (no re-emit) → str-arg-ok? suffices.
           (and (>= argc 2) (= cn "str"))
           (str-args-all-ok? node argc)
           ;; __vs-strConcat3(a,b,c): nested runtime_str(a, runtime_str(b,c)).
           (and (= argc 3) (= cn "__vs-strConcat3"))
           (str-args-all-ok? node argc)
           ;; __vs-strSlice(s,start,end): runtime_subs(s, box start, box end). s emitted
           ;; ONCE (NOT re-emitted, unlike substr) → arg0 needs only str-arg-ok?.
           (and (= argc 3) (= cn "__vs-strSlice"))
           (str-args-all-ok? node argc)
           ;; __vs-strEndsWith(s,x) / __vs-strIncludes(s,sub): BOOL-returning readers.
           (and (= argc 2) (or (= cn "__vs-strEndsWith") (= cn "__vs-strIncludes")))
           (and (str-arg-ok? (call-arg node 0)) (str-arg-ok? (call-arg node 1)))
           :else false))))
(defn str-groundable-body? [body]
  (str-groundable-call? body))

;; ── w5-emit-idx — a node emitted as a RAW i32 ARRAY INDEX (native-read arms) ──
;; The native node-read arms (call-arg / __vs-formNth, REGION below) read a
;; slab element at `base + 24 + i*4`, so the index `i` MUST be a raw i32. A loop
;; counter `i` (init 0, fed `(inc i)`) infers f64 (w5-unary-rt: a non-literal
;; operand widens — the W27-7 overflow-soundness rule), and w5-emit-as 0x7f then
;; GAPS (w5-coerce has no f64→i32 narrow). But an ARRAY INDEX is always a whole
;; number — i32.trunc_f64_s is EXACT for it (the JS arm's `arr[i]` truncates too),
;; the same value-safe trunc the __vs-max arm uses. So emit the index AT ITS OWN
;; machine type, then narrow to i32:
;;   • i32  → as-is (byte-identical to the prior `w5-emit-as … 0x7f`, so every
;;            already-clean native-read keeps its exact bytes — fixed-point safe).
;;   • f64  → i32.trunc_f64_s (the loop-counter index case this fix unblocks).
;;   • host/host-f64 OFFSET → w5-emit-as to i32 (the existing host→raw unbox arms).
;; Gaps only a genuinely non-narrowable index (a non-scalar that even w5-emit-as
;; 0x7f would have gapped) — never silently wrong.
(defn w5-emit-idx [mb node env]
  (let [mt (w5-value-mt node env)]
    (if (= mt 0x7c)
      (do (w5-emit-as mb node env 0x7c)                  ;; index at f64
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0xaa))         ;; i32.trunc_f64_s → exact for a whole index
      (w5-emit-as mb node env 0x7f))                     ;; i32 / host-offset → raw i32 (prior path)
    :ok))

;; ── B3 strfn-frame nested string concat — (str a0 a1 … a_{k-1}) / __vs-strConcat3 ──
;; The strfn-frame analogue of w5-emit-uni-str-fold (uni frame), but calling the
;; runtime.wasm runtime_str EXPORT (strfn funcidx 4) instead of the host u.f2. str
;; is associative + each operand is already a STRING block (slab offset), so a
;; k-ary concat folds RIGHT into nested 2-arg runtime_str: str(a0, str(a1, …,
;; str(a_{k-2}, a_{k-1}))) — value-equal, stack-natural (no temps), and emits with
;; only the 2-arg import. argc==2 bottoms out to a single runtime_str(a0,a1).
;; Operands ride w6-emit-host-operand (params/string-lits → STRING offsets; the
;; gate's str-args-all-ok? already proved every arg representable).
(defn w5-emit-strfn-concat [mb node env i argc]
  (w6-emit-host-operand mb (call-arg node i) env)        ;; a_i  → STRING offset
  (if (= i (- argc 2))
    (w6-emit-host-operand mb (call-arg node (+ i 1)) env) ;; a_{k-1} (the fold tail)
    (w5-emit-strfn-concat mb node env (+ i 1) argc))            ;; str(rest…) → STRING offset
  ;; strfn frame: runtime_str@4 (rope OK — rope-safe consumers). WAVE-9 uni/wic firing:
  ;; r.scf (runtime_str_flat, the rope→leaf splice) at str-fi+3 — LEAF results only, so the
  ;; leaf-only uni consumers (fromVal, downstream reads) decode; leaf-in ⇒ leaf-out keeps
  ;; the nested fold leaf-domain (proven: v_vsinvs_b3_str_flat_substrate_test R1b).
  (vs.jit.wasm-builder/wasm-buffer-call mb (if (str-frame mb) 4 (+ (str-fi mb) 3)))
  (w6-mt-host))

;; ── native node-read operand normalization (Issue 2 / value-ABI) ──────────────
;; The native flat-block read arms (type-key@+0, scalar slots, single-child fields)
;; assume the operand is a RAW flat-node offset, so a bare i32.load[off+field] reads
;; the field. But a node can ALSO reach a leaf through the generic value-ABI as a
;; knc INT32-BOX (knc.toVal int-boxes a flat-node offset — it is just an i32), whose
;; @+0 is the INT32 CID (TYPEKEY_INT32 = -791621423 / 0xd0d0d0d1) and whose real
;; offset lives at the box's i32 payload @+16. The HOST-routed reads already see
;; through this (fromVal unboxes); the native reads must agree or the leaf reads the
;; box CID as the type-key (proven by execution: contains-recur on a value-ABI
;; IRRecur misread the INT32 CID for the type-key → the IRRecur dispatch never fired
;; → FALSE for a TRUE subtree; the recur value-parity loop-body(recur) case). The
;; helper leaves i32.load[node'+field] on the stack where node' is NORMALIZED:
;; out-of-slab HANDLE → 0 (the existing guard, unchanged); an INT32-box → its @+16
;; payload (the real node off); a raw flat offset → itself (the @+0 != INT32-CID
;; else-branch reproduces the prior bytes EXACTLY, so every raw-offset caller —
;; b0_nodes STAGE 8 layout, gettypename_emit_fires structural asserts — is value-
;; and structure-identical). The operand re-emits per push via w6-emit-host-operand
;; (a local/param/child-read — idempotent), matching the other native read arms.
(defn w6-emit-guarded-node-i32-read [mb operand env field]
  (w6-emit-host-operand mb operand env)                    ;; off  [outer HANDLE guard test]
  (vs.jit.wasm-builder/memory-size mb)
  (vs.jit.wasm-builder/i32-const-int mb 65536)
  (vs.jit.wasm-builder/i32-mul mb)
  (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536 ?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb 0)                    ;; out-of-slab HANDLE → 0
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6-emit-host-operand mb operand env)                    ;; off  [int-box test]
  (vs.jit.wasm-builder/i32-load mb 2 0)                    ;; @+0 CID
  (vs.jit.wasm-builder/i32-const mb -791621423)            ;; TYPEKEY_INT32 (0xd0d0d0d1)
  (vs.jit.wasm-builder/i32-eq mb)                          ;; @+0 == INT32-box CID ?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (w6-emit-host-operand mb operand env)                    ;; off
  (vs.jit.wasm-builder/i32-load mb 2 16)                   ;; INT32-box payload @+16 = real node off
  (vs.jit.wasm-builder/i32-load mb 2 field)               ;;   → field of the unboxed node
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6-emit-host-operand mb operand env)                    ;; raw flat offset
  (vs.jit.wasm-builder/i32-load mb 2 field)               ;;   → field directly (prior bytes)
  (vs.jit.wasm-builder/wasm-buffer-end mb)                          ;; end int-box if
  (vs.jit.wasm-builder/wasm-buffer-end mb)                          ;; end HANDLE-guard if
  0x7f)

;; ── B07 top-level-call residual grounding (M5-S4 §5.4-V3) ────────────────────
;; The W2 spine's last two host-import consumers on the bare-top-level-call shape
;; (`(+ 1 2)`): emit-call's `(__vs-irGet node "args")` (jit.vs:953) and
;; _tryEmitIntrinsic's `(__vs-irGet fnNode "internId")` (:455) + `(__vs-irNth args i)`
;; (:463…). Ground them by CALLER-TRUST over the jit.vs emitter spine (the ONLY
;; corpus the W2 cluster ever frames), mirroring call-arg / __vs-w-coll0-at.
;;
;; The groundable field offset of an (__vs-irGet receiver KEY) call node comes from
;; the __vs-w-irget-field host bridge (jit.js — mirrors __vs-w-node-key-for-lit: it
;; reads the 2nd call-arg string literal and maps the caller-trusted field name to a
;; slab offset). Only two KEYS ground (verified: exhaustive grep of __vs-irGet
;; receivers across jit.vs):
;;   "internId" → 24 — read ONLY on IRSymRef/IRVarRef (sole int32 field @+24) →
;;                SCALAR raw i32 (0x7f); consumers isCoreId/j3IsCoreId take the int.
;;   "args"     → 28 — read ONLY on IRCall (args forms-list @+28; both sites —
;;                emit-call :953 and the ta-nth interop fusion :1958 — gate the
;;                receiver to IRCall) → forms-list slab offset (w6-mt-host),
;;                formNth'd downstream. Every other KEY (meta/params/nameId/init/
;;                catches/finally/classId/template/value) returns -1 → host import.
(defn w5-emit-irget [mb node env off]
  (if (= off 24)
    (w6-emit-guarded-node-i32-read mb (call-arg node 0) env 24)   ;; internId scalar → 0x7f
    (do (w6-emit-guarded-node-i32-read mb (call-arg node 0) env off) ;; args forms-list @+28
        (w6-mt-host))))                                                     ;; ref → forms-list slab offset
;; w5-emit-irnth: (irNth list i) over an IR forms-list OFFSET → formNth
;; i32.load[list + 24 + i*4]. IDENTICAL to __vs-w-coll0-at's INNER load (that arm
;; first loads the slot-0 forms-list from a NODE; here the operand IS already the
;; forms-list offset — args passed to _tryEmitIntrinsic, the isVecRef `child` in
;; contains-await, `aritiesVec` in emit-multi-arity-fn, IRTry.catches). Every jit.vs
;; irNth operand is an IR forms-list (verified), so formNth is value-identical to the
;; host irNth. HANDLE list → 0 (out-of-slab guard, matching coll0-at). w6-mt-host.
(defn w5-emit-irnth [mb node env]
  (w6-emit-host-operand mb (call-arg node 0) env)   ;; list off  [guard test]
  (vs.jit.wasm-builder/memory-size mb)
  (vs.jit.wasm-builder/i32-const-int mb 65536)
  (vs.jit.wasm-builder/i32-mul mb)
  (vs.jit.wasm-builder/i32-ge-u mb)                        ;; list off >= memory.size*65536?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → 0
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6-emit-host-operand mb (call-arg node 0) env)   ;; list off
  (vs.jit.wasm-builder/i32-const mb 24)
  (vs.jit.wasm-builder/i32-add mb)                         ;; list + 24
  (w5-emit-idx mb (call-arg node 1) env)            ;; i (raw i32 index; f64 counter trunc'd)
  (vs.jit.wasm-builder/i32-const mb 4)
  (vs.jit.wasm-builder/i32-mul mb)                         ;; i * 4
  (vs.jit.wasm-builder/i32-add mb)                         ;; list + 24 + i*4
  (vs.jit.wasm-builder/i32-load mb 2 0)                    ;; element (child node) offset
  (vs.jit.wasm-builder/wasm-buffer-end mb)
  (w6-mt-host))                                            ;; child node slab offset

(defn w5-emit-call [mb node env]
  (let [name (call-core-name node)
        cn   (-wcnm node)]
    ;; the emission table lives in the ten chain links below (split 2026-09-17, lane D):
    ;; cmp → pred → node → meta → w6k → cursor → str → arith → eq → tail, the pre-split arm order.
    (w5-emit-call-cmp mb node env name cn)))

;; ── w5-emit-call chain link 1/10: numeric compare, typename/host `=`, `not` — arms 0..5 of the pre-split cond ──
;; Split 2026-09-17 (wave 9 Act 2, lane D): the one 2,106-line cond (109 arms) killed a fresh
;; 2 GiB slab in its frame-alone probe (A's measurement). Arm ORDER and text are byte-preserved;
;; a miss falls to the next link exactly as the original cond fell through. `argc` is re-read (a
;; pure irGet+irCount) so its raw-i32 typing is unchanged; `name`/`cn` ride in as the same offsets.
(defn w5-emit-call-cmp [mb node env name cn]
  (let [argc (ir-call-argc node)]
    (cond
      (and (= argc 2) (w5-compare? name))                  ;; → i32; operands at common numeric type
      ;; B4 dual-shape: a HOST-OFFSET operand in a uni/host frame compares at f64
      ;; through the box-kind-aware read (w5-emit-num-f64) — the int-only
      ;; unbox_i32 misread FLOAT boxes (the M5-S3 _sm-advance wall). An INT box
      ;; at f64 is exact (i32 ⊂ f64), so int-only sites stay value-identical.
      (let [a0 (call-arg node 0) a1 (call-arg node 1)
            m0 (w5-value-mt a0 env) m1 (w5-value-mt a1 env)
            host? (and (or (uni-flag mb) (host-call-abi mb))
                       (or (= m0 (w6-mt-host)) (= m1 (w6-mt-host))))
            opmt (if (or host? (= m0 0x7c) (= m1 0x7c)) 0x7c 0x7f)]
        (if (= opmt 0x7c)
          (do (w5-emit-num-f64 mb a0 env) (w5-emit-num-f64 mb a1 env))
          (do (w5-emit-as mb a0 env opmt) (w5-emit-as mb a1 env opmt)))
        (w5-emit-compare mb opmt name) 0x7f)
      ;; ── __vs-getTypeName grounding (B7): TYPE-NAME `=`/not= → native i32.eq ──
      ;; (= (__vs-getTypeName x) "IRCall") / (= tn "IRSymRef") → i32.eq(type-key,
      ;; NODE_<NAME>): no host call, no string. Fires ONLY for the genuine type-
      ;; dispatch idiom (w5-typename-eq?: a node-NAME string literal vs a real type-
      ;; key operand). A non-node-name string (ir.vs's `(= type-name "IRNs")` over a
      ;; string PARAM) does NOT match — the operand isn't a type-key — so it stays
      ;; host value-equality (value-correct). Gated on the type-key read frame
      ;; (host ABI / uni) + emitIR-flat — identical to the __vs-w-type-key read arm,
      ;; so OFF ⇒ this never fires ⇒ byte-identical. Placed before the generic typed-
      ;; i32 = arm (which can't fire here anyway — the string operand isn't 0x7f).
      (and (= argc 2) (or (= name "=") (= name "not="))
           (or (host-abi mb) (host-call-abi mb) (uni-flag mb))
           (w5-typename-eq? node env))
      (w5-emit-typename-eq mb node env (= name "not="))
      ;; ── TYPED i32 = / not= (Lane WB) — value-EQUALITY narrowed to i32.eq/ne ──
      ;; = / not= are intentionally gapped in general (Clojure value-equality is a
      ;; runtime kernel call, not a wasm compare). But when BOTH operands type i32
      ;; (the loop-counter / byte arithmetic in wb-uleb/wasm-buffer-sleb: `(= more 0)`),
      ;; i32 numeric equality IS Clojure value-equality — so lower it to i32.eq /
      ;; i32.ne (result is an i32 0/1). If either operand is NOT i32 the AND fails,
      ;; the arm does NOT fire, and the form falls through to the :else gap —
      ;; preserving value-equality semantics for non-i32 operands (floats, colls,
      ;; runtime values). i32-eq (0x46) / i32-ne (0x47) are in wasm_builder.vs.
      (and (= argc 2) (or (= name "=") (= name "not="))
           (= (w5-value-mt (call-arg node 0) env) 0x7f)
           (= (w5-value-mt (call-arg node 1) env) 0x7f))
      (do (w5-emit-as mb (call-arg node 0) env 0x7f)
          (w5-emit-as mb (call-arg node 1) env 0x7f)
          (if (= name "=") (vs.jit.wasm-builder/i32-eq mb) (vs.jit.wasm-builder/i32-ne mb))
          0x7f)
      ;; ── TYPED i32 (not x) (Lane WB) — i32.eqz over an i32 truthiness flag ──
      ;; (not x) negates a boolean. For an i32 0/1 flag (the result of an i32
      ;; =/not=/compare — e.g. wasm-buffer-sleb's `(not sign-set)` where sign-set is an
      ;; i32 not=) `(not x)` is exactly `x == 0` → i32.eqz (0x45), result i32 0/1.
      ;; GATED on the operand typing i32: a non-i32 operand (f64 / a slab offset /
      ;; an arbitrary runtime value) is NOT a wasm boolean, so the arm does NOT
      ;; fire and the form falls through to the :else gap (preserving Clojure
      ;; truthiness semantics — only nil/false are falsey there, an offset is
      ;; truthy — which i32.eqz cannot model). Emitted as the raw 0x45 byte (no
      ;; i32-eqz writer in wasm_builder.vs; w5-emit-apply-fold emits raw bytes
      ;; the same way), so wasm_builder.vs's form census is unchanged.
      (and (= argc 1) (= name "not")
           (= (w5-value-mt (call-arg node 0) env) 0x7f))
      (do (w5-emit-as mb (call-arg node 0) env 0x7f)
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x45)            ;; i32.eqz
          0x7f)
      ;; port3/vocab: (not x) under the UNI frame — TOTAL native falsiness decode,
      ;; ZERO host calls (kills the per-site u.tr crossing the arm below keeps).
      ;; Wins over the u.tr arm below in every uni frame ('not' ∈ W6_BOOL_OPS ⇒
      ;; nb? ⇒ r.bb planned + scratch reserved, so the gates below always hold
      ;; there); the pure-wext frame keeps the u.tr arm byte-identically. The raw
      ;; i32.eqz arm above still takes raw operands first (cond order). Contract +
      ;; execution proof at w5-emit-nilnot-pred.
      (and (= argc 1) (= name "not") (uni-flag mb)
           (boolbox-abi mb) (>= (numbox-scratch mb) 0))
      (w5-emit-nilnot-pred mb (call-arg node 0) env false)
      ;; W6: (not <OFFSET>) — a host value (a predicate result / nil / interop).
      ;; w5-call-mt types EVERY (not x) as i32 0/1 (0x7f); the i32.eqz arm above
      ;; only fires for a raw operand, so an OFFSET operand previously fell to the
      ;; host-call `not` import → a w6-mt-host result that DISAGREES with the
      ;; inferred 0x7f (corrupting a let-bound `(not …)` in an `and`/`cond` — the
      ;; parse-ns-form metadata mis-branch). Decode the operand to a raw truthiness
      ;; (htruthy) then invert (i32.eqz) → raw i32 0/1 (0x7f), matching inference.
      ;; Gated on the host-call ABI; a non-host frame keeps the prior gap.
      (and (= argc 1) (= name "not") (host-call-abi mb))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; operand → slab offset
          (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-truthy))       ;; htruthy: offset → raw 0/1
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x45)                   ;; i32.eqz: invert → raw 0/1
          (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-box-bool))     ;; → canonical BOOL_FALSE/TRUE offset
          (w6-mt-host))                                           ;; so it propagates as an offset (matches w5-call-mt)
      :else (w5-emit-call-pred mb node env name cn))))

;; ── w5-emit-call chain link 2/10: the type/coll/form predicate arms (isSym … charCode0) — arms 6..29 of the pre-split cond ──
;; Split 2026-09-17 (wave 9 Act 2, lane D): the one 2,106-line cond (109 arms) killed a fresh
;; 2 GiB slab in its frame-alone probe (A's measurement). Arm ORDER and text are byte-preserved;
;; a miss falls to the next link exactly as the original cond fell through. `argc` is re-read (a
;; pure irGet+irCount) so its raw-i32 typing is unchanged; `name`/`cn` ride in as the same offsets.
(defn w5-emit-call-pred [mb node env name cn]
  (let [argc (ir-call-argc node)]
    (cond
      ;; ── Target-B B0: (__vs-isSym x) — NATIVE symbol test over the slab block ──
      ;; A symbol is a marker string \x01<ns>\x00<name> (reader.js:77/97) that
      ;; knc.toVal encodes as a STRING_LEAF block: type-key i32@+0 == TYPEKEY_STRING
      ;; (-1684234958), length i32@+16, byte0 u8@+24 (== 0x01 SYM_PREFIX iff a symbol).
      ;; isSym(off) reads them natively → a RAW i32 0/1 (result-type 0x7f, like B4's
      ;; __vs-i32): the host-call frames' coercion layer (w5-coerce: 0x7f→w6-mt-host,
      ;; lines ~2069/2082) boxes it to a BOOL offset only where a consumer needs one,
      ;; so this is frame-agnostic across BOTH host-call frames. A knc HANDLE
      ;; (keyword/coll — anything not slab-encodable) is an out-of-slab offset → the
      ;; memory.size guard returns 0 (false), matching JS isSym(non-string)==false,
      ;; NOT a trap on the load. GATED on a host-call frame (wext OR uni — both import
      ;; env.memory; the W6 self-host forms use the uni frame) so every NON-host frame
      ;; is byte-identical. __vs-isSym is a CORE symbol (intern.js 0x0068) so name
      ;; resolves bare here AND the JS arm inlines it (jit.js/jit.vs) — both legs
      ;; hostless. Sequence proven by execution (test/v_vsinvs_b0_symbol_test.mjs).
      ;; Operand re-emits idempotently (every call site is a local/param or a pure
      ;; formNth/jsNth/aget read; w6-emit-host-operand serves both frames, line 589).
      ;; Z2 UNIT-1 alias: __vs-isSymForm (vs.analyzer) is BYTE-IDENTICAL to
      ;; __vs-isSym on both host bodies (jit_host.js:2615/2628) — it rides
      ;; this arm. cn-keyed (analyzer vocab interns qualified → `name` is '');
      ;; idem-gated for the alias only (isSym's own call-site domain is the
      ;; audited local/param corpus; isSymForm's callers are not pre-audited).
      ;; guard→false on a handle matches the SHIPPED isSym semantics the twin
      ;; bodies define — a marker symbol is a STRING_LEAF, never a handle.
      ;; W6_BOOL_OPS carries __vs-isSymForm (jit_host.js:5829) so a calling
      ;; body imports r.bb for the box below — the has-nilbool lesson. The
      ;; alias is UNI-only (its inference rides the generic named-call
      ;; default, proven w6-mt-host for the uni frame — the eqStrict
      ;; argument; isSym's own w5-call-mt row covers isSym in both frames).
      (and (= argc 1)
           (or (= name "__vs-isSym")
               (and (= cn "__vs-isSymForm") (uni-flag mb)
                    (str-idem-arg? (call-arg node 0))))
           (or (host-call-abi mb) (uni-flag mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; off  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536 ?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → not a symbol
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; off
          (vs.jit.wasm-builder/i32-load mb 2 0)                   ;; type-key i32@+0
          (vs.jit.wasm-builder/i32-const mb -1684234958)          ;; TYPEKEY_STRING
          (vs.jit.wasm-builder/i32-eq mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; off
          (vs.jit.wasm-builder/i32-load mb 2 16)                  ;; length i32@+16
          (vs.jit.wasm-builder/i32-const mb 1)
          (vs.jit.wasm-builder/i32-gt-s mb)                       ;; length > 1
          (vs.jit.wasm-builder/i32-and mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; off
          (vs.jit.wasm-builder/i32-load8-u mb 0 24)              ;; byte0 u8@+24
          (vs.jit.wasm-builder/i32-const mb 1)
          (vs.jit.wasm-builder/i32-eq mb)                        ;; == 0x01 SYM_PREFIX
          (vs.jit.wasm-builder/i32-and mb)
          (vs.jit.wasm-builder/wasm-buffer-end mb)                        ;; end if (result i32 0/1)
          ;; Box the raw i32 0/1 → a canonical BOOL_FALSE/TRUE offset so it propagates
          ;; through an and/or let-join AS AN OFFSET (mirrors the `not` arm above). Without
          ;; this, isSym as a non-final operand of a >=3-operand `and` left a raw i32 where
          ;; the let-join expected an offset-bool → coercion gap → wrong cond-branch
          ;; (vs-syntax-quote-expand/vs-expand-template). Frame-aware: uni → its CONDITIONAL
          ;; r.bb (boxbool-fi; imported because __vs-isSym now sets has-nilbool, jit.js); a
          ;; pure-wext frame → the frozen r.bb at funcidx 24. (uni sets BOTH abi flags, so
          ;; test wu-flag first.) Result-type w6-mt-host now matches w5-call-mt (~1758).
          (if (uni-flag mb)
            (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))
            (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-box-bool)))
          (w6-mt-host))                                          ;; boxed BOOL offset
      ;; ── Target-B B1: pure-scalar type/coll predicates — NATIVE type-key reads ──
      ;; qNilish/isString/isStr/isBoolean/qNotObject ground via w5-emit-typekey-pred
      ;; (slab type-key @+0 vs the TYPEKEY_* set + the memory.size HANDLE guard,
      ;; boxed to a BOOL offset — the helper above). Gated on a host-call frame
      ;; (wext OR uni — both import env.memory) so every NON-host frame is
      ;; byte-identical. Each is a CORE symbol (intern.js 0x6b-0x6f) so the name
      ;; resolves bare here AND the JS arm inlines it (jit.js/jit.vs). NO JS leg.
      ;; TYPEKEY_* verified by execution (scratchpad/typekey_probe.mjs). qNotObject's
      ;; domain in vs-encode-quoted-form (ir.vs:222) is reached only after nil/number/
      ;; bigint/tagged-float are ruled out → it sees only string/sym/bool (→true) and
      ;; keyword/coll handles (→false), hence the scalar set {INT32,STRING,BOOL_T/F};
      ;; nil/float never reach it (and a float rides a HANDLE anyway — guard → false).
      ;; port3/vocab: (nil? x) — the highest-crossing bare callee in the whole
      ;; u.f-leg census (38,040 crossings / 149 sites / 107 members), grounded by
      ;; the same decode as `not` above minus the BOOL_FALSE disjunct. NOT folded
      ;; into the qNilish arm below: qNilish re-emits its (audited-idempotent)
      ;; operand and tests @+0 only; nil?'s 107-member operand domain is un-audited,
      ;; so it takes the tee'd single-emission + the 0-sentinel + the double-word
      ;; CID compare. Contract + execution proof at w5-emit-nilnot-pred.
      (and (= argc 1) (= name "nil?") (uni-flag mb)
           (boolbox-abi mb) (>= (numbox-scratch mb) 0))
      (w5-emit-nilnot-pred mb (call-arg node 0) env true)
      (and (= argc 1) (= name "__vs-qNilish")
           (or (host-call-abi mb) (uni-flag mb)))
      (w5-emit-typekey-pred mb (call-arg node 0) env [-353703190])           ;; NIL
      (and (= argc 1) (= name "__vs-isString")
           (or (host-call-abi mb) (uni-flag mb)))
      (w5-emit-typekey-pred mb (call-arg node 0) env [-1684234958])          ;; STRING
      (and (= argc 1) (= name "__vs-isStr")
           (or (host-call-abi mb) (uni-flag mb)))
      (w5-emit-typekey-pred mb (call-arg node 0) env [-1684234958])          ;; STRING (analyzer alias)
      (and (= argc 1) (= name "__vs-isBoolean")
           (or (host-call-abi mb) (uni-flag mb)))
      (w5-emit-typekey-pred mb (call-arg node 0) env [-1414812757 -2004318072]) ;; BOOL_TRUE|BOOL_FALSE
      (and (= argc 1) (= name "__vs-qNotObject")
           (or (host-call-abi mb) (uni-flag mb)))
      (w5-emit-typekey-pred mb (call-arg node 0) env [-791621423 -1684234958 -1414812757 -2004318072]) ;; INT32|STRING|BOOL_T|BOOL_F
      ;; isStringLit(x): typeof x==='string' && !isSym(x) — a STRING block that is NOT a symbol
      ;; marker. Unconditional like isString/isSym (string-bytes domain, operand never a handle).
      ;; The composite needs a dedicated arm (w5-emit-stringlit-pred): (tk==STRING)&!isSym-bytes.
      (and (= argc 1) (= name "__vs-isStringLit")
           (or (host-call-abi mb) (uni-flag mb)))
      (w5-emit-stringlit-pred mb (call-arg node 0) env)
      ;; isGitPrefixNs(ns): ns starts with "io.github." or "io.gitlab." — a native 10-byte
      ;; prefix compare over the STRING block. Unconditional (string-bytes domain) like isString.
      (and (= argc 1) (= name "__vs-isGitPrefixNs")
           (or (host-call-abi mb) (uni-flag mb)))
      (w5-emit-gitprefix-pred mb (call-arg node 0) env)
      ;; isSpecialForm(name): SPECIAL_FORMS.has(name) — native exact string-set membership over
      ;; the 26 constants (w5-emit-strset-pred). Unconditional (string-bytes domain) like isString.
      (and (= argc 1) (= name "__vs-isSpecialForm")
           (or (host-call-abi mb) (uni-flag mb)))
      (w5-emit-strset-pred mb (call-arg node 0) env (w5-special-form-consts))
      ;; ── Target-B B0 forms: isList/isVector/formCount/formNth — NATIVE FORM block reads ──
      ;; A FORM block is a flat slab block: type-key i32@+0 (FORM_LIST 0x6c697374 =
      ;; 1819047796 / FORM_VEC 0x76656320 = 1986622752), count i32@+16, element[i]
      ;; i32@+24+i*4. Precondition (B0 phase-2+3 done): every value reaching these
      ;; operations is a slab FORM block — keywords/maps/sets/floats are slab-encoded
      ;; (phase-2) and RUNTIME arrays (.-interfaces, .-fields, Object.keys) use
      ;; .-length / __vs-jsNth (phase-3). The memory.size HANDLE guard is kept for
      ;; totality (non-slab offset → 0/false, not a trap). These are CORE ids 0x72-0x75
      ;; (intern.js); NO JS leg (both host legs hostless). R3 census: integrator-gated
      ;; (jit_wasm.vs edit → chunked emit-lister census exits 124 here, rule 8). The
      ;; exact byte-sequences proven by execution (v_vsinvs_b0_forms_test.mjs 8/8).
      ;;
      ;; isList(off): guard + (i32.load[off+0] == FORM_LIST) → box-bool → w6-mt-host
      ;; P25 purge (operator ruling 2026-07-23): the form-pred gate is HARD-WIRED ON —
      ;; the producer-off (handles) coexistence leg is retired; every supported boot
      ;; has slab forms active (verified by execution), so every reaching value is a
      ;; slab FORM block and the memory.size guard covers strays.
      (and (= argc 1) (= name "__vs-isList")
           (or (host-call-abi mb) (uni-flag mb)))
      (w5-emit-typekey-pred mb (call-arg node 0) env [1818850164])  ;; FORM_LIST 0x6c697374
      ;; isVector(off): guard + (i32.load[off+0] == FORM_VEC) → box-bool → w6-mt-host
      (and (= argc 1) (= name "__vs-isVector")
           (or (host-call-abi mb) (uni-flag mb)))
      (w5-emit-typekey-pred mb (call-arg node 0) env [1986356000])  ;; FORM_VEC 0x76656320
      ;; ── Target-B B1 FORM/KEYWORD predicates — UNBLOCKED by B0, NATIVE type-key reads ──
      ;; Mirror isList/isVector EXACTLY: gate (host-call-abi|uni); P25 purge hard-wired,
      ;; emit via w5-emit-typekey-pred (guard + (tk==k0)|… + box-bool → w6-mt-host). Each
      ;; operand is a slab block post-B0 (keyword→KEYWORD, map→FORM_MAP, coll→FORM_*); the
      ;; memory.size HANDLE guard returns false for a non-slab operand (matches JS). The JS
      ;; bridge coexists for non-native frames + the JS-emit leg (decode-on-host-call); NOT
      ;; retired (same posture as isList/isVector — full retire is gated on #30 ._type unify).
      ;; isKeyword(off): KEYWORD block type-key@+0 == TYPEKEY_KEYWORD.
      (and (= argc 1) (= name "__vs-isKeyword")
           (or (host-call-abi mb) (uni-flag mb)))
      (w5-emit-typekey-pred mb (call-arg node 0) env [1801812343])  ;; TYPEKEY_KEYWORD 0x6b657977
      ;; isMap(off): FORM_MAP block type-key@+0 == FORM_MAP.
      (and (= argc 1) (= name "__vs-isMap")
           (or (host-call-abi mb) (uni-flag mb)))
      (w5-emit-typekey-pred mb (call-arg node 0) env [1835102240])  ;; FORM_MAP 0x6d617020
      ;; isObject(off): an OBJECT-kind slab block — FORM_LIST|VEC|MAP|SET|KEYWORD (JS:
      ;; (!!x&&typeof==='object')||isSlabForm; scalar/string/nil → false; only object blocks).
      ;; wave-6 lane K (2026-09-08): TOTAL native — w6k-emit-is-object (end of file); the
      ;; S3 discriminant + host leg u.f1(__vs-isObject) are gone (a handle traps loudly).
      (and (= argc 1) (= cn "__vs-isObject") (w6k-arm-ok? mb))   ;; cn: the ns-stripped callee (a probe ns qualifies an unresolved __vs- name)
      (w6k-emit-is-object mb (call-arg node 0) env)
      ;; isJsArray/qIsArray/isArray(off): a FORM array block — FORM_LIST|VEC|MAP|SET (JS:
      ;; Array.isArray(x)[||isSlabForm]; a KEYWORD is not an array → excluded). One arm, same
      ;; type-key set — the three are reader/analyzer/ir aliases of Array.isArray over forms.
      (and (= argc 1) (or (= name "__vs-isJsArray") (= name "__vs-qIsArray") (= name "__vs-isArray"))
           (or (host-call-abi mb) (uni-flag mb))
           (>= (slabform-fi mb) 0))                  ;; B2/S3 FLIP: discriminant-guarded
      (w5-emit-typekey-pred-sf mb node env [1818850164 1986356000 1835102240 1936028704] (slabform-fi mb) (callee-off node))
      ;; qIsKwOrSym(off): keyword-OR-symbol union — KEYWORD type-key OR the isSym byte
      ;; pattern; composite, so the dedicated w5-emit-kwsym-pred (not w5-emit-typekey-pred).
      (and (= argc 1) (= name "__vs-qIsKwOrSym")
           (or (host-call-abi mb) (uni-flag mb)))
      (w5-emit-kwsym-pred mb (call-arg node 0) env)
      ;; ── Z2 UNIT-1 dispatch: the typeof/instanceof family (helpers ~4147) ──
      ;; Keyed on cn: analyzer-vocab (vs.analyzer/…) and core-vocab (vs.core/…)
      ;; names intern QUALIFIED, so `name` ('' unless CORE_NAMES) never matches
      ;; — the toStr/kwName/nsDefsHas precedent. Uni-gated: the host leg IS
      ;; u.d1 at the uni layout's funcidx 10 (wu-fi-d1) — the heapclass/
      ;; eqStrict gate; wext frames keep the generic path, byte-identical.
      ;; callee-off ≥ 0: the host leg embeds the interned name leaf.
      ;; Idempotent operand: re-emitted per type-key read (str-idem-arg?, the
      ;; eq-arm gate; a non-idem operand falls to the generic host call —
      ;; correct, just not native). The five bool members are W6_BOOL_OPS
      ;; entries (jit_host.js:5829) so a calling body imports r.bb and
      ;; boxbool-fi is live — the isSym has-nilbool lesson. NO leaf
      ;; defns exist for these names; the arm intercepts by name (a future
      ;; same-name defn would be shadowed at these argc/frame conditions).
      (and (= argc 1) (= cn "__vs-isStringForm")
           (uni-flag mb) (>= (-wcoff node) 0)
           (str-idem-arg? (call-arg node 0)))
      (w5-emit-jstype-pred mb node env [-1684234958] true)       ;; TYPEKEY_STRING (rope → host)
      (and (= argc 1) (= cn "__vs-isBooleanForm")
           (uni-flag mb) (>= (-wcoff node) 0)
           (str-idem-arg? (call-arg node 0)))
      (w5-emit-jstype-pred mb node env [-1414812757 -2004318072] false)  ;; BOOL_TRUE|BOOL_FALSE
      (and (= argc 1) (= cn "__vs-isKeywordForm")
           (uni-flag mb) (>= (-wcoff node) 0)
           (str-idem-arg? (call-arg node 0)))
      (w5-emit-jstype-pred mb node env [1801812343] false)       ;; TYPEKEY_KEYWORD 0x6b657977
      (and (= argc 1) (= cn "__vs-isRegExpForm")
           (uni-flag mb) (>= (-wcoff node) 0)
           (str-idem-arg? (call-arg node 0)))
      (w5-emit-jstype-pred mb node env [1919383664] false)       ;; TYPEKEY_REGEX 0x72677870 'rgxp'
      ;; Z2 UNIT-2 (the sweep's one dissolve): __vs-isSet — `Array.isArray(x)
      ;; && x._type === 'set'` (reader_host.js:142 via analyzer_host.js:1179)
      ;; is a PURE type test: an in-slab FORM_SET decodes to exactly the
      ;; _type:'set' array-form (TRUE); every other in-slab block decodes to a
      ;; non-array or a different _type (FALSE — rope→string, FORM_LIST→'list',
      ;; …). The HOST leg is load-bearing here, not defensive: a set form with
      ;; a non-encodable child (e.g. a regex) is DEMOTED to a JS array by
      ;; form_runtime and rides a HANDLE — guard-to-false would misclassify
      ;; it; u.f1 answers with the real JS body. Completes the native
      ;; isList/isVector/isMap/isSet dispatch chain at analyzer.vs:1577-1584.
      (and (= argc 1) (= cn "__vs-isSet")
           (uni-flag mb) (>= (-wcoff node) 0)
           (str-idem-arg? (call-arg node 0)))
      (w5-emit-jstype-pred mb node env [1936028704] false)       ;; FORM_SET 0x73657420 'set '
      (and (= argc 1) (= cn "__vs-jsTypeof")
           (uni-flag mb) (>= (-wcoff node) 0)
           (str-idem-arg? (call-arg node 0))
           (>= (__vs-wasmInternStr "number") 0) (>= (__vs-wasmInternStr "string") 0)
           (>= (__vs-wasmInternStr "boolean") 0) (>= (__vs-wasmInternStr "object") 0))
      (w5-emit-jstypeof mb node env)
      (and (= argc 1) (= cn "__vs-charCode0")
           (uni-flag mb) (>= (-wcoff node) 0)
           (str-idem-arg? (call-arg node 0)))
      (w5-emit-charcode0 mb node env)
      :else (w5-emit-call-node mb node env name cn))))

;; ── w5-emit-call chain link 3/10: the __vs-w-* / nodeWord / irGet IR-node accessor arms — arms 30..45 of the pre-split cond ──
;; Split 2026-09-17 (wave 9 Act 2, lane D): the one 2,106-line cond (109 arms) killed a fresh
;; 2 GiB slab in its frame-alone probe (A's measurement). Arm ORDER and text are byte-preserved;
;; a miss falls to the next link exactly as the original cond fell through. `argc` is re-read (a
;; pure irGet+irCount) so its raw-i32 typing is unchanged; `name`/`cn` ride in as the same offsets.
(defn w5-emit-call-node [mb node env name cn]
  (let [argc (ir-call-argc node)]
    (cond
      ;; formCount(off): guard + i32.load[off+16] → raw i32 count (0x7f)
      ;; __vs-jsLen is FOLDED IN here (Target-B B2, #30 keystone): over a slab FORM block
      ;; (__vs-jsLen form) == the form's element count == formCount — form_runtime.js wires
      ;; BOTH to the same pCount bridge, so the lowering is byte-identical (count@+16). The
      ;; arm is gated on slab-forms-active, so when arms are off jsLen falls through to the
      ;; host-call fallback (the polymorphic pCount, which also serves node-arrays) → inert.
      ;; __vs-len / __vs-alen are ALSO FOLDED IN (B2 SCALAR-READ cluster, #30): over a slab
      ;; FORM block both == the element count == formCount (form_runtime.js wires __vs_len →
      ;; pCount; analyzer_scope.js wires __vs_alen → _scopePCount). Same count@+16 lowering,
      ;; same slab-forms-active gate → inert when off (falls to the polymorphic pCount bridge).
      ;; B2/S3 FLIP: discriminant-guarded count read. runtime_is_slab_form(off) ? native
      ;; count@+16 : host-leg u.f1(name, off) (so a runtime-array HANDLE — .-interfaces/
      ;; .-fields — falls to the polymorphic pCount bridge, value-parity restored). Gated on
      ;; the frame having imported r.sf (sf? ⇔ body has a form-read leaf), default-on.
      (and (= argc 1) (or (= name "__vs-formCount") (= name "__vs-jsLen")
                          (= name "__vs-len") (= name "__vs-alen"))
           (or (host-call-abi mb) (uni-flag mb))
           (>= (slabform-fi mb) 0))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; off  [discriminant test]
          (vs.jit.wasm-builder/wasm-buffer-call mb (slabform-fi mb)) ;; runtime_is_slab_form(off) → 1|0
          (vs.jit.wasm-builder/if-result-i32 mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; THEN slab FORM: native
          (vs.jit.wasm-builder/i32-load mb 2 16)                  ;; count i32@+16
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; ELSE handle: d1(off, name)
          (w5-emit-dcall mb (callee-off node) (wu-fi-d1))  ;; → boxed count offset
          (w5-uni-unbox-i32 mb)                                  ;; → raw i32 count
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          0x7f)                                                    ;; raw i32 count
      ;; __vs-w-type-key(node) / __vs-getTypeName(node): guard + i32.load[node+0] → raw i32
      ;; type-key (0x7f) — the node's flat-block NODE_<OP>. The composing typed-i32 type-name =
      ;; arm turns (= (__vs-w-type-key x) NODE_<OP>) and (= (__vs-getTypeName x) "IRCall") into a
      ;; native i32.eq dispatch: no host call, no string compare (Issue 2 / B7 / emitter-as-wasm).
      ;; __vs-getTypeName rides the SAME read because its result is consumed only as `=`-against-a-
      ;; type-name (jit.vs audited): the i32 type-key IS the dispatch discriminant the string-name
      ;; stands for. Mirrors __vs-formCount EXACTLY (offset 0 not 16; both are flat-block i32 reads);
      ;; the byte-sequence is proven for ALL ~26 shapes by v_vsinvs_b0_nodes_test STAGE 8. Gated on a
      ;; host-call frame (env.memory imported) AND emitIR-flat (operand is a flat node, not a Ref).
      ;; Routes through w6-emit-guarded-node-i32-read (field 0) so a value-ABI INT32-boxed node
      ;; operand is unboxed to its real offset before the @+0 read (a raw flat offset is unchanged,
      ;; byte-for-byte — see the helper); without this the type-name dispatch reads the box CID and
      ;; never matches any NODE key (the recur value-parity loop-body(recur) failure).
      (and (= argc 1) (or (= cn "__vs-w-type-key") (= cn "__vs-getTypeName"))
           (or (host-abi mb) (host-call-abi mb) (uni-flag mb)))
      (w6-emit-guarded-node-i32-read mb (call-arg node 0) env 0)   ;; type-key i32@+0 (int-box normalized)
      ;; ir-lit-int / ir-lit-kind: IRLiteral scalar slots — value@+24, kind@+28. Same
      ;; guarded i32.load as type-key (offset 24/28 not 0); raw i32 (0x7f). The emitter reads
      ;; these to emit `i32.const <value>` / branch on kind. Byte-proven by b0 STAGE 1 (scalar
      ;; slot read). Gated on a host-call frame (env.memory) + emitIR-flat (operand is a flat
      ;; IRLiteral). ir-lit-int → slot 0 (@+24); ir-lit-kind → slot 1 (@+28).
      (and (= argc 1) (or (= cn "ir-lit-int") (= cn "ir-lit-kind"))
           (or (host-abi mb) (host-call-abi mb) (uni-flag mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; off  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → 0
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; off
          (vs.jit.wasm-builder/i32-load mb 2 (if (= cn "ir-lit-int") 24 28))  ;; value@+24 | kind@+28
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          0x7f)                                                    ;; raw i32 scalar
      ;; B7 scalar (B5-INDEPENDENT): IRCatch.bindSlot@+24 / IRInterop.kind@+24 — raw i32 node-field
      ;; reads via w6-emit-guarded-node-i32-read (HANDLE-guard + int-box normalize + i32.load@+24),
      ;; the EXACT shape as __vs-w-type-key (field 0) / ir-lit-int. TYPE-NAMED (not a generic
      ;; slot-0 reader) so the caller-trust contract is safe by construction: @+24 is i32 for
      ;; IRCatch.bindSlot (slot 0 of [bindSlot,body]) and IRInterop.kind (slot 0 of [kind,target,
      ;; nameId,args]) — a generic @+24-i32 reader would mis-read a ref-slot-0 node (IRIf.test).
      ;; Both consumed DIRECTLY (the bindSlot int → `catch(l<n>)`, the kind enum → branch); NO
      ;; unintern/coreName, so B5-independent (unlike nameId/classId/internId). Gated on a
      ;; host-call frame + nodes-flat (default-on, no separate flag — the B7-2/B7-3 posture).
      ;; B7R-SCALAR: IRLocal.slot@+24 joins the same @+24 raw-i32 read. IRLocal's NODE_SHAPES
      ;; shape is [['slot' 'i32']] — its sole field is slot 0 @+24 — and `slot` is a pure slot
      ;; index consumed directly (the `var l<slot>`/`l<slot> =` emit + __vs-j3FnBoundSlot lookup),
      ;; with NO nil/kind value semantics (unlike IRLiteral.value), so it is B5-independent and
      ;; safe to ground as a raw i32. TYPE-NAMED (callers gate on `(= tn "IRLocal")` / even-index
      ;; binding position), so the caller-trust contract is safe — @+24 is i32 for IRLocal but a
      ;; ref for e.g. IRIf.test.
      (and (= argc 1) (or (= cn "__vs-w-catch-bindslot") (= cn "__vs-w-interop-kind")
                          (= cn "__vs-w-local-slot"))
           (or (host-abi mb) (host-call-abi mb) (uni-flag mb)))
      (w6-emit-guarded-node-i32-read mb (call-arg node 0) env 24)   ;; bindSlot/kind/slot i32@+24
      ;; B07 META migration: IRFn dedicated compile-time-meta scalars — selfSlot is slot 3 @+36,
      ;; variadic is slot 4 @+40 (NODE_SHAPES IRFn [params,body,meta,selfSlot,variadic]). Same
      ;; guarded raw-i32 read as bindSlot, offset by field. The producer (ir.js IRFn.create) fills
      ;; them from the analyzed fn; meta (ref-handle@+32) stays for closedOver/zone/user-meta.
      (and (= argc 1) (= cn "__vs-w-fn-selfslot")
           (or (host-abi mb) (host-call-abi mb) (uni-flag mb)))
      (w6-emit-guarded-node-i32-read mb (call-arg node 0) env 36)   ;; IRFn.selfSlot i32@+36
      (and (= argc 1) (= cn "__vs-w-fn-variadic")
           (or (host-abi mb) (host-call-abi mb) (uni-flag mb)))
      (w6-emit-guarded-node-i32-read mb (call-arg node 0) env 40)   ;; IRFn.variadic i32@+40
      ;; single-child field reads — IRIf.test@+24/.then@+28/.else@+32, IRCall.fn@+24,
      ;; IRSetBang.target@+24/.val@+28, IRLet.body@+28. Each returns the CHILD NODE's slab
      ;; OFFSET (consumed as a node by recursive emit / __vs-w-type-key), so result-type is
      ;; w6-mt-host — exactly like __vs-formNth (a slab element offset). Same guarded i32.load,
      ;; offset by field. Byte-proven by b0 STAGE 1 (KEYSTONE single-child read). Gated on a
      ;; host-call frame + emitIR-flat (operand is a flat node).
      ;; __vs-w-coll0 (B7-2): the ref field at SLOT 0 (@+24) read as a forms-list
      ;; OFFSET — the sole-collection emitters' field (IRDo.forms / IRVector.items
      ;; / IRSet.items / IRMap.keys are all slot 0). Same single-child @+24 load as
      ;; __vs-w-call-fn; result is a forms-list off (w6-mt-host). CONTRACT: the
      ;; caller GUARANTEES node's slot-0 holds a ref forms-list (the call sites are
      ;; gated on the node's IR type — emit-do/vector/set/map). Misuse on a node
      ;; whose slot-0 is a scalar would read the scalar as an offset — same caller-
      ;; trust contract as call-arg (assumes IRCall). Slot per NODE_SHAPES.
      (and (= argc 1)
           (or (= cn "ir-if-test") (= cn "ir-if-then") (= cn "ir-if-else")
               (= cn "__vs-w-call-fn") (= cn "__vs-w-setbang-target")
               (= cn "__vs-w-setbang-val") (= cn "__vs-w-let-body") (= cn "ir-body")
               (= cn "__vs-w-throw-expr") (= cn "__vs-w-try-body") (= cn "__vs-w-interop-target")
               (= cn "__vs-w-jsawait-expr")
               (= cn "__vs-w-coll0"))
           (or (host-abi mb) (host-call-abi mb) (uni-flag mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; off  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → 0 (nil child)
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; off
          (vs.jit.wasm-builder/i32-load mb 2
            ;; B7R-SINGLECHILD: throw-expr (IRThrow.expr slot 0) + try-body (IRTry.body slot 0)
            ;; read @+24; interop-target (IRInterop.target slot 1) reads @+28 (the :else default).
            (cond (or (= cn "ir-if-test") (= cn "__vs-w-call-fn") (= cn "__vs-w-setbang-target")
                      (= cn "__vs-w-throw-expr") (= cn "__vs-w-try-body") (= cn "__vs-w-jsawait-expr")
                      (= cn "__vs-w-coll0")) 24
                  (= cn "ir-if-else") 32
                  :else 28))                                       ;; child slot offset by field
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (w6-mt-host))                                            ;; child node slab offset
      ;; ir-call-argc / param-count: COUNT of a forms-list field — IRCall.args@+28 /
      ;; IRFn.params@+24 → guard + i32.load[node+fieldoff] (forms-list off) + i32.load[+16]
      ;; (count). Chained, like b0 STAGE 2's childCount; IRCall/IRFn-only (args/params always
      ;; set → no inner null-guard). Raw i32 (0x7f).
      ;; __vs-w-coll0-count (B7-2): COUNT of the slot-0 forms-list (@+24 → count@+16),
      ;; mirroring param-count's params@+24 path. Same caller-trust contract
      ;; as __vs-w-coll0 (node's slot-0 is a ref forms-list). Raw i32 (0x7f).
      (and (= argc 1) (or (= cn "ir-call-argc") (= cn "param-count") (= cn "__vs-w-coll0-count"))
           (or (host-abi mb) (host-call-abi mb) (uni-flag mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; node off  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; node off >= memory.size*65536?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → 0
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; node off
          (vs.jit.wasm-builder/i32-load mb 2 (if (= cn "ir-call-argc") 28 24))  ;; args@+28 | params/coll0@+24 → forms-list off
          (vs.jit.wasm-builder/i32-load mb 2 16)                  ;; forms-list count@+16
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          0x7f)                                                    ;; raw i32 count
      :else (w5-emit-call-node-idx mb node env name cn))))

;; ── w5-emit-call chain link 3b/10: the INDEXED IR reads — call-arg, coll0-at, nodeWord/nodeWordRef,
;; w4-param-slot, irGet/irNth, coll1-count/-at, interop-args — the second half of link 3's cond.
;; Split 2026-09-20 (wave 9 Act 2, carry #24, unit 28): link 3 whole measured 498 MB frame-alone in
;; S1, and a JS-bake S3 window over jit_wasm's 1,370 MB base walls at ~440-480 MB of member emit
;; (that run: every window summing <= 404 MB emitted, every one >= 482 MB hit the 2 GiB slab wall),
;; so the link could not emit even alone. Arm ORDER and text are byte-preserved; a miss falls to
;; link 4 (w5-emit-call-meta) exactly as before; `argc` is re-read (a pure irGet+irCount).
(defn w5-emit-call-node-idx [mb node env name cn]
  (let [argc (ir-call-argc node)]
    (cond
      ;; call-arg(node, i): IRCall.args[i] — args forms-list@+28, then formNth(i). Two
      ;; chained guarded loads: i32.load[node+28] → args forms-list off; i32.load[args+24+i*4] →
      ;; element (child) offset. IRCall-only (verified: every operand is a call whose args are
      ;; read; IRRecur uses tail/param-slots, IRInterop __vs-w6-interop-*, IRJsStar its own). The
      ;; meta uses (call-arg node 0/1) inside this arm run as the JS bridge during emission
      ;; (unaffected). Byte-proven by b0 STAGE 2 (children-ARRAY native read). Result w6-mt-host.
      (and (= argc 2) (= cn "call-arg")
           (or (host-abi mb) (host-call-abi mb) (uni-flag mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; IRCall node off  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; node off >= memory.size*65536?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → 0
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; node off
          (vs.jit.wasm-builder/i32-load mb 2 28)                  ;; IRCall.args forms-list @+28
          (vs.jit.wasm-builder/i32-const mb 24)
          (vs.jit.wasm-builder/i32-add mb)                        ;; args + 24
          (w5-emit-idx mb (call-arg node 1) env)           ;; i (raw i32 index; f64 counter trunc'd)
          (vs.jit.wasm-builder/i32-const mb 4)
          (vs.jit.wasm-builder/i32-mul mb)                        ;; i * 4
          (vs.jit.wasm-builder/i32-add mb)                        ;; args + 24 + i*4
          (vs.jit.wasm-builder/i32-load mb 2 0)                   ;; element (child node) offset
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (w6-mt-host))                                            ;; child node slab offset
      ;; __vs-w-coll0-at(node, i) (B7-2): the i-th element of the SLOT-0 forms-list —
      ;; i32.load[node+24] → forms-list off; i32.load[off+24+i*4] → element offset.
      ;; IDENTICAL to call-arg except the field slot is @+24 (slot 0) not @+28.
      ;; Covers IRDo.forms[i] / IRVector.items[i] / IRSet.items[i] / IRMap.keys[i].
      ;; Same caller-trust contract (node's slot-0 is a ref forms-list). w6-mt-host.
      (and (= argc 2) (= cn "__vs-w-coll0-at")
           (or (host-abi mb) (host-call-abi mb) (uni-flag mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; node off  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; node off >= memory.size*65536?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → 0
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; node off
          (vs.jit.wasm-builder/i32-load mb 2 24)                  ;; slot-0 forms-list @+24
          (vs.jit.wasm-builder/i32-const mb 24)
          (vs.jit.wasm-builder/i32-add mb)                        ;; forms-list + 24
          (w5-emit-idx mb (call-arg node 1) env)           ;; i (raw i32 index)
          (vs.jit.wasm-builder/i32-const mb 4)
          (vs.jit.wasm-builder/i32-mul mb)                        ;; i * 4
          (vs.jit.wasm-builder/i32-add mb)                        ;; forms-list + 24 + i*4
          (vs.jit.wasm-builder/i32-load mb 2 0)                   ;; element (child node) offset
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (w6-mt-host))                                            ;; child node slab offset
      ;; ── WAVE 6 LANE I, the Lane Z row (2026-09-10): (__vs-nodeWord x j) / (__vs-nodeWordRef x j) ──
      ;; THE ONE PRIMITIVE jit.vs's native IR-read vocabulary composes (jit.vs "THE ONE PRIMITIVE
      ;; THIS FAMILY NEEDS"): raw i32 word j of the flat block at x. HANDLE-guarded (x beyond
      ;; linear memory → 0) and WITHOUT the INT32-box normalization w6-emit-guarded-node-i32-read
      ;; applies — the read may deliberately target a value block's own words. A LITERAL j is the
      ;; constant-index shape, i32.load@+4j; any other j is __vs-w-coll0-at's inner address compute
      ;; through w5-emit-idx (x + j*4 → i32.load@0). Both byte shapes, and the guard, are pinned by
      ;; test/v_w6_lane_i_node_word_abi_test.mjs against the live slab. nodeWord leaves the RAW i32
      ;; (0x7f); nodeWordRef leaves the same word AS A SLAB OFFSET (w6-mt-host; 0 ⇒ nil at the host
      ;; boundary, the -ir-ref-slot contract). Until this arm both names were ordinary u.f2 host calls
      ;; that NO host resolves — the S8 staleness gate's two stale names on the 2026-09-10 bake
      ;; (2/332), live since bbe7de46d landed the bodies with the arm deliberately deferred.
      (and (= argc 2) (or (= cn "__vs-nodeWord") (= cn "__vs-nodeWordRef"))
           (or (host-abi mb) (host-call-abi mb) (uni-flag mb)))
      (let [x (call-arg node 0)
            j (call-arg node 1)
            lit-j (if (and (= (__vs-w-type-key j) 0x4e4c4954) (= (ir-lit-kind j) 0))
                    (ir-lit-int j)
                    -1)]
        (w6-emit-host-operand mb x env)                            ;; x  [guard test]
        (vs.jit.wasm-builder/memory-size mb)
        (vs.jit.wasm-builder/i32-const-int mb 65536)
        (vs.jit.wasm-builder/i32-mul mb)
        (vs.jit.wasm-builder/i32-ge-u mb)                          ;; x >= memory.size*65536 ?
        (vs.jit.wasm-builder/if-result-i32 mb)
        (vs.jit.wasm-builder/i32-const mb 0)                      ;; HANDLE → 0
        (vs.jit.wasm-builder/wasm-buffer-else mb)
        (w6-emit-host-operand mb x env)                            ;; x
        (if (>= lit-j 0)
          (vs.jit.wasm-builder/i32-load mb 2 (* 4 lit-j))         ;; constant j: word @+4j
          (do (w5-emit-idx mb j env)                               ;; j (raw i32)
              (vs.jit.wasm-builder/i32-const mb 4)
              (vs.jit.wasm-builder/i32-mul mb)                     ;; j*4
              (vs.jit.wasm-builder/i32-add mb)                     ;; x + j*4
              (vs.jit.wasm-builder/i32-load mb 2 0)))              ;; word j
        (vs.jit.wasm-builder/wasm-buffer-end mb)
        (if (= cn "__vs-nodeWord") 0x7f (w6-mt-host)))
      ;; __vs-w4-param-slot(node, i) (B13-1): IRFn.params[i].slot —
      ;; irGet(irNth(irGet(node,'params'),i),'slot'). IDENTICAL element-address compute to
      ;; __vs-w-coll0-at (params is slot-0 @+24, element[i] = IRLocal child offset), then ONE
      ;; MORE i32.load@+24 for IRLocal.slot (its sole field, like IRLiteral.value@+24). Returns
      ;; the SCALAR slot i32 (0x7f), not the element offset. Caller-trust: emit-fn gates on a
      ;; non-multi-arity IRFn (params is a ref forms-list of IRLocal). HANDLE → slot-0 sentinel
      ;; (never fires for a real IRFn node; matches the coll0-at handle→0 convention). The extra
      ;; slot load is INSIDE the else branch so it never dereferences the handle-sentinel 0.
      (and (= argc 2) (= cn "__vs-w4-param-slot")
           (or (host-abi mb) (host-call-abi mb) (uni-flag mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; node off  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; node off >= memory.size*65536?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → slot-0 sentinel
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; node off
          (vs.jit.wasm-builder/i32-load mb 2 24)                  ;; params slot-0 forms-list @+24
          (vs.jit.wasm-builder/i32-const mb 24)
          (vs.jit.wasm-builder/i32-add mb)                        ;; forms-list + 24
          (w5-emit-idx mb (call-arg node 1) env)           ;; i (raw i32 index)
          (vs.jit.wasm-builder/i32-const mb 4)
          (vs.jit.wasm-builder/i32-mul mb)                        ;; i * 4
          (vs.jit.wasm-builder/i32-add mb)                        ;; forms-list + 24 + i*4
          (vs.jit.wasm-builder/i32-load mb 2 0)                   ;; element (IRLocal child) offset
          (vs.jit.wasm-builder/i32-load mb 2 24)                  ;; IRLocal.slot @+24 (sole field)
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          0x7f)                                                    ;; raw i32 slot
      ;; ── B07 §5.4-V3: generic (__vs-irGet receiver KEY) — the last host-import
      ;; consumer of __vs_irGet on the bare-top-level-call spine (emit-call args read
      ;; :953; _tryEmitIntrinsic internId read :455). Grounded by caller-trust to a
      ;; native i32.load: "internId"@+24 (scalar) / "args"@+28 (IRCall forms-list ref).
      ;; See w5-emit-irget above. Other keys fall through to the host import unchanged.
      (and (= argc 2) (= cn "__vs-irGet")
           (or (host-abi mb) (host-call-abi mb) (uni-flag mb))
           (>= (-wirgf node) 0))
      (w5-emit-irget mb node env (-wirgf node))
      ;; ── B07 §5.4-V3: generic (__vs-irNth list i) over an IR forms-list offset —
      ;; the last host-import consumer of __vs_irNth on the spine (_tryEmitIntrinsic
      ;; binop args :463/:465). Grounded to formNth i32.load[list+24+i*4]; see
      ;; w5-emit-irnth above (every jit.vs irNth operand is an IR forms-list).
      (and (= argc 2) (= cn "__vs-irNth")
           (or (host-abi mb) (host-call-abi mb) (uni-flag mb)))
      (w5-emit-irnth mb node env)
      ;; ── Target-B B7-3: slot-1 (@+28) + IRInterop-args (@+36) collection reads ──
      ;; The non-body B7 IR-read field accesses (B07-status §B7-3): IRMap.vals / IRNew.args /
      ;; IRJsStar.args are all the SLOT-1 ref forms-list (@+28, NODE_SHAPES-verified) — the
      ;; slot-1 analog of __vs-w-coll0* (slot 0). IRInterop is the 4-field outlier: its args is
      ;; SLOT 3 (@+36), so it gets its OWN offset (NOT the @+28 path — that is the valid-but-
      ;; wrong risk the IRRecur lesson warns of; IRRecur.args is slot 0 @+24, host-routed). Same
      ;; caller-trust contract as coll0/call-arg: the call sites (emit-map/new/js-star/interop)
      ;; are gated on the node's IR type.
      ;; __vs-w-coll1-count (@+28) / __vs-w-interop-args-count (@+36): COUNT of the slot's
      ;; forms-list. UNLIKE ir-call-argc/coll0-count, the inner ref CAN be null (IRJsStar /
      ;; IRInterop args are optional — emit-js-star/emit-interop null-guard with `(if args …)`),
      ;; so a NULL-REF guard (slot ref == 0 → count 0) is added, matching the JS bridge
      ;; (a == null ? 0 : irCount(a)). Raw i32 (0x7f).
      (and (= argc 1) (or (= cn "__vs-w-coll1-count") (= cn "__vs-w-interop-args-count"))
           (or (host-abi mb) (host-call-abi mb) (uni-flag mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; node off  [node-handle guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; node off >= memory.size*65536?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE node → 0
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; node off
          (vs.jit.wasm-builder/i32-load mb 2 (if (= cn "__vs-w-interop-args-count") 36 28))  ;; slot ref (may be 0/null)
          (vs.jit.wasm-builder/i32-eqz mb)                         ;; slot ref == 0 (null forms-list)?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; null → count 0
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; node off
          (vs.jit.wasm-builder/i32-load mb 2 (if (= cn "__vs-w-interop-args-count") 36 28))  ;; slot forms-list off
          (vs.jit.wasm-builder/i32-load mb 2 16)                  ;; forms-list count@+16
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          0x7f)                                                    ;; raw i32 count
      ;; __vs-w-coll1-at(node, i) (@+28) / __vs-w-interop-args-at(node, i) (@+36): the i-th
      ;; element of the slot-1 / slot-3 forms-list. IDENTICAL to call-arg / __vs-w-coll0-at
      ;; except the field slot offset. Only called when i < count (the count arm null-guards), so
      ;; no inner null-guard needed. Covers IRMap.vals[i] / IRNew.args[i] / IRJsStar.args[i]
      ;; (@+28) and IRInterop.args[i] (@+36). Result is a child node slab offset (w6-mt-host).
      (and (= argc 2) (or (= cn "__vs-w-coll1-at") (= cn "__vs-w-interop-args-at"))
           (or (host-abi mb) (host-call-abi mb) (uni-flag mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; node off  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; node off >= memory.size*65536?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → 0
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; node off
          (vs.jit.wasm-builder/i32-load mb 2 (if (= cn "__vs-w-interop-args-at") 36 28))  ;; slot forms-list off
          (vs.jit.wasm-builder/i32-const mb 24)
          (vs.jit.wasm-builder/i32-add mb)                        ;; forms-list + 24
          (w5-emit-idx mb (call-arg node 1) env)           ;; i (raw i32 index; f64 counter trunc'd)
          (vs.jit.wasm-builder/i32-const mb 4)
          (vs.jit.wasm-builder/i32-mul mb)                        ;; i * 4
          (vs.jit.wasm-builder/i32-add mb)                        ;; forms-list + 24 + i*4
          (vs.jit.wasm-builder/i32-load mb 2 0)                   ;; element (child node) offset
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (w6-mt-host))                                            ;; child node slab offset
      :else (w5-emit-call-meta mb node env name cn))))

;; ── w5-emit-call chain link 4/10: the source-map (sm*), DTREG (dreg/dt*) reads — arms 46..52 of the pre-split cond ──
;; Split 2026-09-17 (wave 9 Act 2, lane D): the one 2,106-line cond (109 arms) killed a fresh
;; 2 GiB slab in its frame-alone probe (A's measurement). Arm ORDER and text are byte-preserved;
;; a miss falls to the next link exactly as the original cond fell through. `argc` is re-read (a
;; pure irGet+irCount) so its raw-i32 typing is unchanged; `name`/`cn` ride in as the same offsets.
(defn w5-emit-call-meta [mb node env name cn]
  (let [argc (ir-call-argc node)]
    (cond
      ;; ══ Target-B B12 (source-map): native SM_SEG reads ══════════════════════════
      ;; The .vs generate-source-map op (jit.vs) reads mapping records off the
      ;; mappings arg. The B12 producer flip (jit.js generateSourceMap → smSegCreate)
      ;; delivers that arg as a FLAT SM_SEG block (sourcemap_native.js): type-key@+0
      ;; 'smsg', count@+16, sources-list@+20, then N records at fixed 20-byte stride
      ;; from @+24, each [genLine genCol srcLine srcCol srcFileIdx] = 5×i32 at
      ;; +0/+4/+8/+12/+16. Each sm* reader → a single fixed-offset i32.load, the EXACT
      ;; call-arg / __vs-w-coll0-count pattern (guarded HANDLE-vs-in-slab). The
      ;; offsets are byte-proven env.memory-only in v_vsinvs_b12_sourcemap_test ("R2 —
      ;; native i32.load reader"). GATED on a host-call/uni frame; the sm-active
      ;; conjunct was hard-wired ON at WP-7 (P25) — the flag had been production-
      ;; constant true; the op runs in the uni frame, uni-flag. The old
      ;; "default-OFF" note was stale, corrected 2026-06-28 B12 wave-2). NB R4 (retire
      ;; the JS sm* defs) is STAGED: the production generate-source-map runs as the
      ;; bridge-calling JS-text vs-leg and still calls runtime['__vs_sm*'] via JS-interop
      ;; (the dual-mode bridges) — proven by execution on BOTH legs, 32+32 hits, in
      ;; test/v_vsinvs_b12_r4_precond_probe.mjs — so the defs stay (rule 13; B7-1
      ;; __vs-getTypeName precedent). R4 fires on the jit/emitter-as-wasm flip (VS_JIT_IMPL
      ;; run as wasm). __vs-smSorted + __vs-ropeWrite stay host (boundary; see B12-status).
      ;;
      ;; __vs-smCount(off): guard + i32.load[off+16] → raw i32 count (0x7f). nil/handle
      ;; → 0 (the HANDLE guard), matching `mappings ? mappings.length : 0`.
      ;; WP-7 (P25): sm-active HARD-WIRED ON (see the w5-call-mt inference note).
      (and (= argc 1) (= cn "__vs-smCount")
           (or (host-call-abi mb) (uni-flag mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; off  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → 0 (nil/array count fallback)
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; off
          (vs.jit.wasm-builder/i32-load mb 2 16)                  ;; count i32@+16
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          0x7f)                                                    ;; raw i32 count
      ;; __vs-smGenLine/-GenCol/-SrcLine/-SrcCol(off, i): the i-th record's position
      ;; field — guard + i32.load[off + (24+fieldOff) + i*20] → raw i32 (0x7f). Address
      ;; compute mirrors call-arg (base i32.add + w5-emit-idx i + i32.const 20 +
      ;; i32.mul + i32.add), stride 20 not 4, and the field baked into the base const.
      (and (= argc 2) (or (= cn "__vs-smGenLine") (= cn "__vs-smGenCol")
                          (= cn "__vs-smSrcLine") (= cn "__vs-smSrcCol"))
           (or (host-call-abi mb) (uni-flag mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; off  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → 0
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; off
          (vs.jit.wasm-builder/i32-const mb
            (cond (= cn "__vs-smGenLine") 24      ;; 24 + 0
                  (= cn "__vs-smGenCol")  28      ;; 24 + 4
                  (= cn "__vs-smSrcLine") 32      ;; 24 + 8
                  :else                   36))    ;; __vs-smSrcCol: 24 + 12
          (vs.jit.wasm-builder/i32-add mb)                         ;; off + (24+fieldOff)
          (w5-emit-idx mb (call-arg node 1) env)            ;; i (raw i32; f64 counter trunc'd)
          (vs.jit.wasm-builder/i32-const mb 20)
          (vs.jit.wasm-builder/i32-mul mb)                         ;; i * 20 (SM_REC_STRIDE)
          (vs.jit.wasm-builder/i32-add mb)                         ;; off + (24+fieldOff) + i*20
          (vs.jit.wasm-builder/i32-load mb 2 0)                    ;; the position i32
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          0x7f)                                                    ;; raw i32 position
      ;; __vs-smSrcFile(off, i, dflt): the i-th record's source file. srcFileIdx is at
      ;; record +16 → byte addr off+(24+16)+i*20 = off+40+i*20. Resolve via the sources
      ;; FORM-list @+20: element = sources + 24 + srcFileIdx*4 → STRING_LEAF offset
      ;; (w6-mt-host). CONTRACT: the op only calls smSrcFile inside the count>0 loop, so
      ;; sources is always present (the empty-mappings → dflt leg is dead here); the
      ;; HANDLE guard covers a non-SM_SEG operand. Two chained reads (idx, then formNth).
      (and (= argc 3) (= cn "__vs-smSrcFile")
           (or (host-call-abi mb) (uni-flag mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; off  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → 0 (nil string off)
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; off → sources list base
          (vs.jit.wasm-builder/i32-load mb 2 20)                  ;; sources FORM-list off @+20
          (vs.jit.wasm-builder/i32-const mb 24)
          (vs.jit.wasm-builder/i32-add mb)                         ;; sources + 24 (FORM_ELEM0_OFF)
          ;; index into sources = srcFileIdx = i32.load[off + 40 + i*20]
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; off (re-emit for the idx read)
          (vs.jit.wasm-builder/i32-const mb 40)                   ;; 24 + 16 (record base + srcFileIdx slot)
          (vs.jit.wasm-builder/i32-add mb)                         ;; off + 40
          (w5-emit-idx mb (call-arg node 1) env)            ;; i
          (vs.jit.wasm-builder/i32-const mb 20)
          (vs.jit.wasm-builder/i32-mul mb)                         ;; i * 20
          (vs.jit.wasm-builder/i32-add mb)                         ;; off + 40 + i*20
          (vs.jit.wasm-builder/i32-load mb 2 0)                    ;; srcFileIdx
          (vs.jit.wasm-builder/i32-const mb 4)
          (vs.jit.wasm-builder/i32-mul mb)                         ;; srcFileIdx * 4
          (vs.jit.wasm-builder/i32-add mb)                         ;; sources + 24 + srcFileIdx*4
          (vs.jit.wasm-builder/i32-load mb 2 0)                    ;; STRING_LEAF element offset
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (w6-mt-host))                                            ;; STRING_LEAF slab offset
      ;; ══ Target-B B9 (STAGE-2c): native DTREG / DTSHAPE shape-registry reads ══════
      ;; A `.vs` consumer (the worker-side shape lookup, deftype.vs §"REGISTER → READ
      ;; symmetry") resolves a registered deftype shape off the slab-resident DTREG
      ;; directory + a DTSHAPE block (registry_native.js). Each reader → a single /
      ;; chained fixed-offset i32.load, the EXACT SM_SEG (B12 sm*) record-stride pattern
      ;; — guarded HANDLE-vs-in-slab. The offsets are byte-proven env.memory-only in
      ;; v_vsinvs_b9_registry_test ("R1+R2 KEYSTONE"). GATED on a host-call/uni frame
      ;; (P25 purge: the b9-dreg gate hard-wired ON per the operator ruling — the
      ;; conjunct deleted in all four arms). The dreg/shape operands are ABS
      ;; offsets (NOT handles — the SM_SEG operand-reality, NOT the collRefAbs handle leg),
      ;; so the arm is value-correct when it fires. rule 12: the dregLookup HANDLE guard
      ;; returns 0 (= unregistered) for a non-slab dreg; a `slot==0` DTSHAPE-off is the
      ;; consumer's contract to guard (never read DTSHAPE fields off off==0). NB R4 (the
      ;; defType producer-as-.vs + JS-mirror retire) is STAGED after these read arms.
      ;;
      ;; __vs-dregLookup(dreg,tid): i32.load[dreg + 24 + tid*4] → a DTSHAPE OFFSET (or 0).
      ;; tid is DYNAMIC (a runtime typeId, NOT a const immediate like the gate baked), so
      ;; the arm address-computes (×4 +24 +base) — the SM_SEG record-stride. w6-mt-host.
      (and (= argc 2) (= cn "__vs-dregLookup")
           (or (host-call-abi mb) (uni-flag mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; dreg  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; dreg >= memory.size*65536?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → 0 (unregistered)
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; dreg base
          (vs.jit.wasm-builder/i32-const mb 24)                   ;; DTREG_SLOT0_OFF
          (vs.jit.wasm-builder/i32-add mb)                         ;; dreg + 24
          (w5-emit-idx mb (call-arg node 1) env)            ;; tid (raw i32; f64 trunc'd)
          (vs.jit.wasm-builder/i32-const mb 4)
          (vs.jit.wasm-builder/i32-mul mb)                         ;; tid * 4
          (vs.jit.wasm-builder/i32-add mb)                         ;; dreg + 24 + tid*4
          (vs.jit.wasm-builder/i32-load mb 2 0)                    ;; DTSHAPE off (0 ⇒ unregistered)
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (w6-mt-host))                                            ;; DTSHAPE slab offset
      ;; __vs-dtTypeId(off): i32.load[off+16] → raw i32 typeId (0x7f). __vs-dtFieldCount(off):
      ;; i32.load[off+20] → raw i32 N. The exact SM_SEG smCount@+16 inline-i32 shape.
      (and (= argc 1) (or (= cn "__vs-dtTypeId") (= cn "__vs-dtFieldCount"))
           (or (host-call-abi mb) (uni-flag mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; shape-off  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → 0
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; shape-off
          (vs.jit.wasm-builder/i32-load mb 2 (if (= cn "__vs-dtTypeId") 16 20))  ;; typeId@+16 | fieldCount@+20
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          0x7f)                                                    ;; raw i32
      ;; __vs-dtName(off): i32.load[off+24] → the nameLeaf STRING_LEAF OFFSET (w6-mt-host),
      ;; the SAME shape smSrcFile returns (a STRING_LEAF slab offset, not the decoded string).
      (and (= argc 1) (= cn "__vs-dtName")
           (or (host-call-abi mb) (uni-flag mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; shape-off  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → 0 (nil string off)
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; shape-off
          (vs.jit.wasm-builder/i32-load mb 2 24)                  ;; nameLeaf STRING_LEAF off @+24
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (w6-mt-host))                                            ;; STRING_LEAF slab offset
      ;; __vs-dtFieldName(off, k): i32.load[off+28] (fieldsList FORM-list) → formNth(list, k)
      ;; → STRING_LEAF OFFSET. The chained smSrcFile shape exactly: element = fieldsList + 24
      ;; (FORM_ELEM0_OFF) + k*4 → i32.load → STRING_LEAF. CONTRACT: k < fieldCount (the
      ;; consumer's loop guards it), so no inner count guard — same as smSrcFile/smGenLine.
      (and (= argc 2) (= cn "__vs-dtFieldName")
           (or (host-call-abi mb) (uni-flag mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; shape-off  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → 0
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; shape-off → fieldsList base
          (vs.jit.wasm-builder/i32-load mb 2 28)                  ;; fieldsList FORM-list off @+28
          (vs.jit.wasm-builder/i32-const mb 24)
          (vs.jit.wasm-builder/i32-add mb)                         ;; fieldsList + 24 (FORM_ELEM0_OFF)
          (w5-emit-idx mb (call-arg node 1) env)            ;; k (raw i32; f64 trunc'd)
          (vs.jit.wasm-builder/i32-const mb 4)
          (vs.jit.wasm-builder/i32-mul mb)                         ;; k * 4
          (vs.jit.wasm-builder/i32-add mb)                         ;; fieldsList + 24 + k*4
          (vs.jit.wasm-builder/i32-load mb 2 0)                    ;; STRING_LEAF element offset
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (w6-mt-host))                                            ;; STRING_LEAF slab offset
      :else (w5-emit-call-w6k mb node env name cn))))

;; ── w5-emit-call chain link 5/10: typeByte / isRef / heapclass / eqStrict / scopeNextSlot / ns* / formNth / alignUp / witPrimHas — arms 53..64 of the pre-split cond ──
;; Split 2026-09-17 (wave 9 Act 2, lane D): the one 2,106-line cond (109 arms) killed a fresh
;; 2 GiB slab in its frame-alone probe (A's measurement). Arm ORDER and text are byte-preserved;
;; a miss falls to the next link exactly as the original cond fell through. `argc` is re-read (a
;; pure irGet+irCount) so its raw-i32 typing is unchanged; `name`/`cn` ride in as the same offsets.
(defn w5-emit-call-w6k [mb node env name cn]
  (let [argc (ir-call-argc node)]
    (cond
      ;; ── slab-Ref keystone (s2): __vs-typeByte / __vs-isRef — NATIVE @+0 byte read + Ref test ──
      ;; __vs-typeByte(coll) (core.js:1703): JS is
      ;;   if (!coll || !isRef(coll) || !coll.off) return -1; eve.readU8(s(), coll.off, 0)
      ;; → the COLLECTION's slab type-byte @+0 (eve hdr: MAP 0xED/VEC 0x12/SET 0xEE/LIST
      ;; 0x13/STRUCT 0x1A), or -1 for the non-Ref / unresolvable bail. The native arm: a
      ;; memory.size HANDLE guard, then a bare i32.load8_u offset=0 over the operand → RAW
      ;; i32 (0x7f). The HANDLE branch returns i32.const -1 — the EXACT sentinel
      ;; __vs-typeByte returns (NOT 0 like formCount: typeByte's bail is -1). The (= tb K)
      ;; dispatch then lowers via the existing typed-i32 = arm (native i32.eq), exactly as
      ;; the b09 operand-safety gate asserts for the production dispatch shape.
      ;;
      ;; OPERAND REALITY (history): the ORIGINAL s2 form read a BYTE at the raw operand
      ;; offset, value-correct only for an abs operand — in production the collection
      ;; crosses the host-call ABI as a knc HANDLE, so that form stayed gated off. The
      ;; S3 collRefAbs re-target below made the arm handle-safe; it is HARD-WIRED ON
      ;; (the coll-refs gate is deleted, P25 close). Gated on a host-call/uni frame
      ;; (where the operand is emitted as an offset by w6-emit-host-operand).
      ;; slab-Ref S3 (B10 selector GROUNDING): resolve the coll Ref → abs slab
      ;; offset via the `__vs-collRefAbs` host bridge (the guarded `absOf`), then
      ;; read the eve header byte @+0 NATIVELY when in-slab; else fall back to the
      ;; value-safe host `__vs-typeByte`. This SUPERSEDES the prior memory.size
      ;; guard (which was value-correct ONLY for an already-abs operand; the real
      ;; dispatch operand is a knc HANDLE that collRefAbs decodes). collRefAbs is a
      ;; PURE read (no side effects), so it is recomputed in the THEN branch rather
      ;; than spilled to a scratch local — no uni-frame local-decl surgery. The
      ;; 1-arg call-direct import u.d1 is funcidx 10 in BOTH the uni (wu-fi-d1)
      ;; and wext (wext-fi-d1) import layouts, so a single funcidx serves
      ;; both frames; each host result is a BOXED-int offset → w5-uni-unbox-i32
      ;; (off+16 load) yields the raw i32 (abs, or the type byte). Result stays
      ;; RAW i32 (0x7f) so the `(= tb K)` dispatch lowers via the existing typed-i32
      ;; `=` arm (native i32.eq) — the type-inference arm (w5-value-mt ~1858) is
      ;; gated identically, so inference and emission agree. Selector safety: the
      ;; dispatch keys {18,19,26,237,238} cannot alias a deftype @+0 (the defType
      ;; allocator reserves every eve header byte, core.js _RESERVED_TYPE_IDS).
      ;; HARD-WIRED ON (P25: the typebyte conjunct dropped at the purge, the coll-refs
      ;; gate deleted at the close). R1+R2 proven by execution under useKernelSlab.
      ;; gate IDENTICAL to the type-inference arm (w5-value-mt ~1858): argc/cn/frame —
      ;; so inference (0x7f raw i32) and emission never disagree.
      ;; The collRefAbs leaf interns successfully whenever this fires (the frame flag is
      ;; set by wuni-module-for, which only runs with a live kernel ctx → _wasmInternString
      ;; has its slab); a -1 leaf is therefore unreachable here (and would trap the host
      ;; resolve → JS arm, never a wrong value).
      ;; wave-6 lane K (2026-09-08): TOTAL native classifier — w6k-emit-type-byte (end of
      ;; file). The `__vs-collRefAbs` host resolve and the host `__vs-typeByte` fallback
      ;; are DELETED: every slab class answers in-module (map/set/vec/list/sorted roots,
      ;; structs, and -1 for every non-collection value and every handle).
      (and (= argc 1) (= cn "__vs-typeByte") (w6k-arm-ok? mb))
      (w6k-emit-type-byte mb (call-arg node 0) env)
      ;; P25 close: the s2 __vs-isRef memory.size arm RETIRED (never-production
      ;; scaffolding — its in-slab⇒true discrimination held only under the test-forced
      ;; s2 regime where colls cross as abs offsets; the production ABI keeps colls as
      ;; knc HANDLES, so the gate it consulted was always false and is now deleted).
      ;; w1r's heapclass arm below OWNS isRef.
      ;; ── W1 host-cut (w1r): __vs-isCons / __vs-isLazySeq / __vs-isRef — the
      ;; JS-heap-class predicates (w5-emit-heapclass-pred: in-slab → canonical
      ;; BOOL_FALSE, handle → value-correct host leg u.d1). Uni-frame only (the
      ;; host leg is wu-fi-d1 = the uni layout). isRef is OWNED here (P25 close:
      ;; the s2 exclusion conjunct retired with the s2 arm — the production ABI
      ;; keeps colls as knc HANDLES, so const-false for in-slab stays value-correct).
      ;; W6_BOOL_OPS lists every name here (jit_host.js body-has-nilbool) so a
      ;; body calling one imports r.bn/r.bb and boxbool-fi is always live here.
      ;; The READER SENTINEL preds are the same JS-heap family (runtime_host.js
      ;; CORE_IMPLS: eof/skip-sentinel? = `x === Symbol(…)` — a Symbol is never
      ;; knc-encodable → handle-only; splice-marker? = `!!(x && x._splice &&
      ;; isArray(x))` — the ._splice flag lives only on the JS-heap array, and
      ;; an in-slab offset's fv decode is a FRESH array without it, so FALSE is
      ;; value-identical to today's host answer for every in-slab operand). If
      ;; a future lane flips the sentinel rep to the dormant P2a/P31 slab
      ;; blocks (runtime_eof/skip_sentinel/splice_wrap), this arm must become
      ;; the pinned-CID compare instead of const-false.
      ;; wave-6 lane K (2026-09-08): __vs-isRef TOTAL native — w6k-emit-is-ref (end of
      ;; file): a kernel collection root or a flat NODE/ANODE block → true; scalars,
      ;; strings, keywords, reader forms, nil and handles → false. The heapclass arm's
      ;; in-slab⇒false answer was WRONG for every kernel root (kernel_collections.vs fromVal kinds
      ;; 16-18 decode to a Ref) — the host leg it kept is gone with it.
      (and (= argc 1) (= cn "__vs-isRef") (w6k-arm-ok? mb))
      (w6k-emit-is-ref mb (call-arg node 0) env)
      (and (= argc 1)
           (or (= cn "__vs-isCons") (= cn "__vs-isLazySeq")
               (= cn "eof-sentinel?") (= cn "skip-sentinel?") (= cn "splice-marker?"))
           (uni-flag mb)
           (str-idem-arg? (call-arg node 0)))
      (w5-emit-heapclass-pred mb node env)
      ;; ── W1 eq-arm (w1-eq-bool-arms): __vs-eqStrict — CID-word typekey dispatch ──
      ;; `===` over fv-decoded values (core_host.js:3228). MEASURED 2,401 u.f2
      ;; crossings per 1179B read (the w1r table's largest u.f2 name). Served by
      ;; w5-emit-eq-typekey (INT payload / STRING content via r.qe / BOOL-NIL CID
      ;; word), host-leg u.f2(__vs-eqStrict, a, b) for everything else — TOTAL,
      ;; value-correct over every rep (see the arm's header for the val_eq trap).
      ;; Gated on the eq-arm frame (r.qe imported ⇒ w5-eq-arm-fi ≥ 0), uni flag,
      ;; an internable callee (the host leg needs the name leaf), and idempotent
      ;; operands (re-emitted per push). w6-mt-host result = the generic named-
      ;; call default this arm replaces → inference unchanged. boxbool-fi is live
      ;; here: __vs-eqStrict is in W6_BOOL_OPS (jit_host.js) → nb? imports r.bb.
      (and (= argc 2) (= cn "__vs-eqStrict")
           (uni-flag mb) (>= (w5-eq-arm-fi env) 0)
           (>= (-wcoff node) 0)
           (str-idem-arg? (call-arg node 0))
           (str-idem-arg? (call-arg node 1)))
      (w5-emit-eq-typekey mb node env false (-wcoff node) false)
      ;; ── B8-frame keystone (S4): __vs-scopeNextSlot — NATIVE SFRAME scalar field read ──
      ;; __vs-scopeNextSlot(scope) (analyzer.js:336 `s.nextSlot`): the Scope's next local slot
      ;; counter. Under the scope-frame producer (VS_SCOPE_FRAME, S5 — wired ON at ctx-acquire
      ;; by jit.js _wireScopeFrame:2709) the Scope's slab shadow is an SFRAME block
      ;; (scope_native.js): nextSlot is field slot 1 → byte offset 24 + 1*4 = 28.
      ;;
      ;; OPERAND-AS-OFFSET DELIVERY (the substrate that unblocks the flip, 9e716496): the
      ;; `scope` operand crosses the host-call ABI as a JS Scope HANDLE (negative i32), NOT an
      ;; abs SFRAME offset — so a memory.size HANDLE guard never tripped (a handle is negative)
      ;; and the old arm read garbage off the handle int. SUPERSEDED, mirroring the slab-Ref s3
      ;; __vs-typeByte/collRefAbs arm EXACTLY: resolve the handle → abs SFRAME offset via the
      ;; `__vs-scopeFrameAbs` host bridge (analyzer_scope.js:364 — returns scope._sframe ONLY
      ;; after isSframe validates 'SFRM'@+0, else -1), guard on `abs >= 0`, THEN read
      ;; i32.load[abs+28] NATIVELY; ELSE (abs == -1: producer inactive / no shadow / non-SFRAME)
      ;; fall to the value-safe host __vs-scopeNextSlot(scope). scopeFrameAbs is a PURE read, so
      ;; it is recomputed in the THEN branch (no scratch-local), exactly like collRefAbs. The
      ;; 1-arg call-direct import is funcidx wu-fi-d1 in both the uni + wext layouts; each
      ;; host result is a BOXED-int offset → w5-uni-unbox-i32 → raw i32. Result stays RAW i32
      ;; (0x7f); the inference arm (w5-value-mt ~1875) is gated identically so emit/inference
      ;; never disagree. -1 routes to the host-leg → value-correct; the arm is now TOTAL over a
      ;; real production handle. R1: v_vsinvs_b8_scope_consumer_flip_test (constructed abs) +
      ;; v_vsinvs_b8_scope_nextslot_handle_live_test (production handle path). Gated on a
      ;; host-call/uni frame (P25 purge: the scope-frame gate is HARD-WIRED ON — the
      ;; producer is unconditionally wired at ctx-acquire, opt-outs retired).
      (and (= argc 1) (= cn "__vs-scopeNextSlot") (w6k-arm-ok? mb))   ;; wave-6 lane K: uni-only (the marshal needs the scratch)
      (do (w6k-emit-sframe-abs mb (call-arg node 0) env)  ;; wave-6 lane K: native scopeFrameAbs → raw abs (-1 / the SFRAME itself)
          (vs.jit.wasm-builder/i32-const mb 0)
          (vs.jit.wasm-builder/i32-ge-s mb)                       ;; abs >= 0 ?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (w6k-emit-sframe-abs mb (call-arg node 0) env)  ;; THEN: recompute abs (pure)
          (vs.jit.wasm-builder/i32-load mb 2 28)                  ;; native SFRAME nextSlot i32@+28
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          ;; B8 U3 part-2: host-leg REMOVED → `unreachable` (0x00). The arm is gated on
          ;; producer-active (unconditional at ctx-acquire, P25 purge) + scopeFrameAbs lazy-builds the
          ;; shadow, so abs>=0 is invariant whenever this arm fires; the abs<0 ELSE is dead
          ;; code (loud trap if ever reached, never silent garbage). The __vs-scopeNextSlot
          ;; leaf callee-off is no longer emitted → R2 import-absence holds (bar part-2).
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)                  ;; unreachable
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          0x7f)                                                    ;; raw i32 nextSlot
      ;; ── B8-frame keystone: __vs-nsName — NATIVE NSCTX name (str) field read ──────────
      ;; __vs-nsName(ns) (analyzer.js:758/936 `nsCtx.name`): the NsContext's name string. The
      ;; EXACT NsContext sibling of the __vs-scopeNextSlot arm above — same resolve-via-bridge
      ;; + `abs >= 0` guard + host-fallback shape, differing only in three places:
      ;;   (a) the resolve bridge is __vs-nsctxAbs (returns ns._nsctx validated 'NCTX'@+0,
      ;;       analyzer_scope.js) reached by the uni-nsctx-abs-off name-leaf (jit.js);
      ;;   (b) the field offset is the NSCTX name slot 0 → byte 24 (scope_native.js:560), not 28;
      ;;   (c) the result MACHINE TYPE is w6-mt-host, NOT 0x7f: the name slot holds a STRING_LEAF
      ;;       offset (the producer interns ns.name via _str→anodeStr), so the THEN branch leaves
      ;;       a slab string offset (returned DIRECTLY, the __vs-symName precedent ~4095) and the
      ;;       ELSE host-leg leaves the boxed string offset (the generic uni host-call result) —
      ;;       both w6-mt-host slab offsets jit.js fromVal-decodes to the same JS string. So the
      ;;       ELSE does NOT w5-uni-unbox-i32 (that would mis-read a string block's @+16 length);
      ;;       only the nsctxAbs RESOLVE result (a boxed INT32) is unboxed, for the guard/address.
      ;; -1 from nsctxAbs (handle with no shadow) routes to the host __vs-nsName
      ;; → value-correct; the arm is TOTAL over a real production NsContext handle.
      ;; P25 purge: the shared B8-frame producer gate is HARD-WIRED ON — _wireScopeFrame
      ;; wires BOTH the SFRAME and the NSCTX shadow unconditionally at ctx-acquire. R1:
      ;; v_vsinvs_b8_nsname_handle_live_test (production handle path, cloned from scopeNextSlot).
      (and (= argc 1) (= cn "__vs-nsName")
           (or (host-call-abi mb) (uni-flag mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; ns → handle/offset
          (w5-emit-dcall mb (uni-nsctx-abs-off) (wu-fi-d1)) ;; abs = nsctxAbs(ns) [boxed INT32]
          (w5-uni-unbox-i32 mb)                                   ;; → raw i32 abs (-1 / ≥0)  [guard test]
          (vs.jit.wasm-builder/i32-const mb 0)
          (vs.jit.wasm-builder/i32-ge-s mb)                       ;; abs >= 0 ?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; THEN: recompute abs (pure)
          (w5-emit-dcall mb (uni-nsctx-abs-off) (wu-fi-d1))
          (w5-uni-unbox-i32 mb)                                   ;; raw i32 abs
          (vs.jit.wasm-builder/i32-load mb 2 24)                  ;; native NSCTX name slot0 STRING_LEAF off@+24
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          ;; B8 U3 part-2: host-leg REMOVED → `unreachable` (NsContext sibling of scopeNextSlot).
          ;; abs>=0 invariant (producer-gated arm + nsctxAbs lazy-build); the __vs-nsName leaf
          ;; callee-off is no longer emitted → R2 import-absence (bar part-2).
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)                  ;; unreachable
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (w6-mt-host))                                            ;; STRING_LEAF offset (knc-decoded → JS str)
      ;; ── B8-frame scan-read: __vs-nsDefsHas — native NSCTX defs SET-form membership ──
      ;; The SET-scan sibling of nsName: resolve ns→abs (nsctxAbs), guard abs>=0, native
      ;; SET-form byte-compare scan over defs@+32 (members are NON-interned STRING_LEAFs →
      ;; per-byte compare, w5-emit-leaf-byte-eq), box the 0/1 verdict → BOOL. abs<0 → host
      ;; u.f2 leg (value-correct). Gated on the scan-read recognizer (body-has-scanread
      ;; reserved the scratch locals) + the shared B8-frame producer gate + a uni/host frame.
      (and (= argc 2) (= cn "__vs-nsDefsHas")
           (or (host-call-abi mb) (uni-flag mb))
           (scan-active mb))
      (w5-emit-nsdefshas-arm mb node env (scan-base mb))
      ;; ── B8-frame scan-read: __vs-nsResolveAlias — native NSCTX aliases MAP-form scan ──
      ;; aliases@+28 (NSCTX slot1); MAP-scan → the matching value STRING_LEAF or NIL.
      (and (= argc 2) (= cn "__vs-nsResolveAlias")
           (or (host-call-abi mb) (uni-flag mb))
           (scan-active mb))
      (w5-emit-nsresolve-arm mb node env (scan-base mb) 28)
      ;; ── B8-frame scan-read: __vs-nsResolveRefer — native NSCTX refers MAP-form scan ──
      ;; refers@+36 (NSCTX slot3); same MAP-scan shape as resolveAlias.
      (and (= argc 2) (= cn "__vs-nsResolveRefer")
           (or (host-call-abi mb) (uni-flag mb))
           (scan-active mb))
      (w5-emit-nsresolve-arm mb node env (scan-base mb) 36)
      ;; formNth(off, i): guard + i32.load[off+24+i*4] → element slab offset (w6-mt-host)
      ;; __vs-nth / __vs-jsNth are FOLDED IN (B2 SCALAR-READ cluster, #30, mirroring jsLen→
      ;; formCount): over a slab FORM block (__vs-nth form i) / (__vs-jsNth form i) == the i-th
      ;; element == formNth — form_runtime.js wires __vs_nth/__vs_jsNth → pNth (= _nthSlab =
      ;; formNth over a slab form). The index is ALWAYS numeric for nth/jsNth (array indexing),
      ;; so w5-emit-idx is correct. Gated identically on slab-forms-active → inert when off
      ;; (falls to the polymorphic pNth bridge). SAME operand-reality posture as jsLen: value-
      ;; correct over a slab FORM; over a runtime-array handle the HANDLE guard returns 0 (the
      ;; integrator's census on the global flip owns that non-form-operand divergence, exactly
      ;; as for jsLen — the slab-FORM path is the safe, proven one). NB __vs-aget is NOT here:
      ;; it is polymorphic (numeric-index-over-form = formNth vs string-key-over-object = o[k]),
      ;; the string-key index mis-emits via w5-emit-idx, and the op differs (hm_get not vec_nth)
      ;; — deferred to the object-model migration (see B02-status.md).
      ;; B2/S3 FLIP: discriminant-guarded element read. runtime_is_slab_form(off) ? native
      ;; element@+24+i*4 : host-leg u.f2(name, off, i) (a runtime-array HANDLE falls to the
      ;; polymorphic pNth bridge → correct element). Gated on the frame's r.sf import (sf?).
      (and (= argc 2) (or (= name "__vs-formNth") (= name "__vs-nth") (= name "__vs-jsNth"))
           (or (host-call-abi mb) (uni-flag mb))
           (>= (slabform-fi mb) 0))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; off  [discriminant test]
          (vs.jit.wasm-builder/wasm-buffer-call mb (slabform-fi mb)) ;; runtime_is_slab_form(off) → 1|0
          (vs.jit.wasm-builder/if-result-i32 mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; THEN slab FORM: native
          (vs.jit.wasm-builder/i32-const mb 24)
          (vs.jit.wasm-builder/i32-add mb)                        ;; off + 24
          (w5-emit-idx mb (call-arg node 1) env)           ;; i (raw i32 index; f64 counter trunc'd)
          (vs.jit.wasm-builder/i32-const mb 4)
          (vs.jit.wasm-builder/i32-mul mb)                        ;; i * 4
          (vs.jit.wasm-builder/i32-add mb)                        ;; off + 24 + i*4
          (vs.jit.wasm-builder/i32-load mb 2 0)                   ;; element slab offset
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; ELSE handle: d2(off, i, name)
          (w6-emit-host-operand mb (call-arg node 1) env)
          (w5-emit-dcall mb (callee-off node) (wu-fi-d2))  ;; → element slab offset
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (w6-mt-host))                                           ;; slab offset (may be sub-form or leaf)
      ;; ── Target-B B11: (__vs-alignUp off sz) — NATIVE i32 natural-align round-up ──
      ;; __vs-alignUp(off, sz) (analyzer.js:1117): `off % sz === 0 ? off : ceil(off/sz)*sz`.
      ;; Over NON-NEGATIVE integers (the only domain — byte offsets + alignments), that
      ;; is EXACTLY the unsigned-div round-up `((off + sz - 1) / sz) * sz`:
      ;;   off=0  sz=8  → (0+7)/8=0  *8=0   (JS 0%8==0 → 0)            ✓
      ;;   off=3  sz=8  → (3+7)/8=1  *8=8   (JS ceil(3/8)*8 = 8)       ✓
      ;;   off=8  sz=4  → (8+3)/4=2  *4=8   (JS 8%4==0 → 8)            ✓
      ;;   off=15 sz=16 → (15+15)/16=1 *16=16 (JS ceil(15/16)*16=16)  ✓
      ;; A pure i32-arithmetic arm — NO operand-rep dependency, NO slab read, NO host call.
      ;; Both operands emit AS RAW i32 (w5-emit-as … 0x7f): a boxed-INT offset (the uni/host
      ;; frame's int local) is UNBOXED inline by w5-coerce (@off+16 load); a raw i32 passes
      ;; through. `sz` is re-emitted 3× — each call site is a local/param/int-literal (a pure,
      ;; idempotent read), exactly as the typekey-pred / formCount arms re-emit their operand.
      ;; Result raw i32 (0x7f); the `off2 (__vs-alignUp off sz)` binding feeds arithmetic, so
      ;; 0x7f is the right machine type (w5-value-mt agrees, gated identically below). div_u is
      ;; opcode 0x6e — emitted as a RAW byte via wasm-buffer-byte (no i32-div writer in wasm_builder.vs;
      ;; w5-emit-apply-fold's i32.eqz 0x45 sets the raw-byte precedent → wasm_builder.vs census
      ;; unchanged). GATED on __vs-w-b11-b9-pure-active (DEFAULT-OFF) AND a host-call/uni frame:
      ;; OFF ⇒ this never fires ⇒ the call falls to the uni host-call decode (__vs-alignUp via
      ;; u.f2), byte-identical to today. cn-keyed (alignUp is NOT a CORE id, like __vs-typeByte).
      ;; P25 purge — THE W27-7-FENCE COERCION FIX (the reverted-flip regression,
      ;; 62f3e854 → b9cd3c71; F-B11 §4): the operands emit via w5-emit-idx, NOT
      ;; `w5-emit-as … 0x7f`. In the field-layout loops (vs-record-layout /
      ;; vs-classify-tuple-param) the loop-carried `off` var f64-normalizes (its
      ;; `(+ off2 sz)` feed types 0x7c under the W27-7 generic-arith rule), and
      ;; w5-coerce has NO f64→i32 narrow arm (deliberate) — so the old raw-i32
      ;; operand target gap-threw the whole form. w5-emit-idx handles exactly this
      ;; edge (f64 → i32.trunc_f64_s, exact for the integral byte offsets/sizes of
      ;; alignUp's domain — the dregLookup dynamic-tid precedent); i32/host-offset
      ;; operands keep the prior path, so previously-clean callers are unchanged.
      (and (= argc 2) (= cn "__vs-alignUp")
           (or (host-call-abi mb) (uni-flag mb)))
      (do (w5-emit-idx mb (call-arg node 0) env)            ;; off  (raw i32; f64 trunc'd)
          (w5-emit-idx mb (call-arg node 1) env)            ;; sz   (raw i32; f64 trunc'd)
          (vs.jit.wasm-builder/i32-add mb)                         ;; off + sz
          (vs.jit.wasm-builder/i32-const mb 1)
          (vs.jit.wasm-builder/i32-sub mb)                         ;; off + sz - 1
          (w5-emit-idx mb (call-arg node 1) env)            ;; sz
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x6e)                    ;; i32.div_u → (off+sz-1)/sz
          (w5-emit-idx mb (call-arg node 1) env)            ;; sz
          (vs.jit.wasm-builder/i32-mul mb)                         ;; * sz
          0x7f)                                                    ;; raw i32 aligned offset
      ;; ── Target-B B9: (__vs-witPrimHas name) — NATIVE constant WIT-scalar membership ──
      ;; __vs-witPrimHas(name) (analyzer.js:1106): `_WIT_PRIMITIVES.has(name)` over the frozen
      ;; 12-element set {bool char u8 u16 u32 u64 s8 s16 s32 s64 f32 f64}. The operand is a slab
      ;; STRING_LEAF (the `(.-name t)` interop result): type-key@+0, len@+16, bytes@+24. EVERY
      ;; WIT primitive is ≤4 ASCII bytes, so a single i32.load@+24 holds the chars; membership
      ;; is `(len == L_i) & ((i32@24 & mask_i) == P_i)` OR'd over the 12 constants, where L_i /
      ;; P_i (little-endian byte pattern, masked) / mask_i are COMPILE-TIME constants. The
      ;; len-check + mask are MANDATORY (rule 12: eve never zeros — a reused STRING_LEAF block
      ;; can carry stale bytes ≥ len at +24; mask_i zeroes them so the compare is exact). The
      ;; memory.size out-of-slab HANDLE guard makes the pred TOTAL: a non-slab operand (a knc
      ;; handle, e.g. a non-string) → false, matching JS `.has(non-string)` == false. Result is
      ;; boxed to a canonical BOOL offset (frame-aware r.bb) so it propagates through an and/or
      ;; let-join as an offset (the isSym/B1-pred lesson) — w6-mt-host. STRING_LEAF byte layout
      ;; + non-dedup verified by execution (scratchpad probe). cn-keyed; GROUNDED + RETIRED:
      ;; the arm fires UNCONDITIONALLY in a host-call/uni frame (the consumer vs-is-wit-primitive
      ;; always has host-ABI via the `.-name`/`.-kind` interop), the JS-text leg inlines via
      ;; _tryEmitIntrinsic, and the JS def runtime['__vs_witPrimHas'] is retired. No host import.
      (and (= argc 1) (= cn "__vs-witPrimHas")
           (or (host-call-abi mb) (uni-flag mb)))
      (w9-emit-witprim-pred mb (call-arg node 0) env)
      :else (w5-emit-call-cursor mb node env name cn))))

;; ── w5-emit-call chain link 6/10: the reader cursor + reader-accum arms — arms 65..72 of the pre-split cond ──
;; Split 2026-09-17 (wave 9 Act 2, lane D): the one 2,106-line cond (109 arms) killed a fresh
;; 2 GiB slab in its frame-alone probe (A's measurement). Arm ORDER and text are byte-preserved;
;; a miss falls to the next link exactly as the original cond fell through. `argc` is re-read (a
;; pure irGet+irCount) so its raw-i32 typing is unchanged; `name`/`cn` ride in as the same offsets.
(defn w5-emit-call-cursor [mb node env name cn]
  (let [argc (ir-call-argc node)]
    (cond
      ;; ── W1/W2 keystone — NATIVE slab-cursor byte ops (the reader's per-char
      ;; path). Gated on the cursor block (w5-cursor-fi env ≥ 0 — wic-cond idx
      ;; 17 / wuni cur? imported r.pb = curbase, r.ab = curbase+1) + an
      ;; idempotent reader operand (param/local — emitted twice across the
      ;; guard). DUAL-REP (the kwName shape): an in-slab reader is the P30
      ;; slab CURSOR (io-selected make-reader) → native call, RAW i32 result,
      ;; ZERO allocs; an out-of-slab reader (a ReaderBase HANDLE — negative i32
      ;; ⇒ unsigned ≥ memory.size*64K) falls to the host leg u.fN → CORE_IMPLS
      ;; byte ops → boxed-int result inline-unboxed @+16 (at-end?: u.tr) —
      ;; value-identical. Results are RAW i32 (mt 0x7f; the w5-call-mt arm is
      ;; gated identically): byte compares + the at-end test lower to native
      ;; i32 ops — no per-char host `=`, no per-peek 1-char STRING alloc.
      ;; (cursor-peek-byte reader [off]) → byte | -1
      (and (or (= argc 1) (= argc 2)) (= cn "cursor-peek-byte")
           (>= (w5-cursor-fi env) 0) (str-idem-arg? (call-arg node 0)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; reader  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                       ;; out-of-slab handle?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; THEN: host leg
          (if (= argc 2)
            (do (w5-emit-idx mb (call-arg node 1) env)     ;; raw off
                (vs.jit.wasm-builder/wasm-buffer-call mb 0)                ;; box_i32 (r.bi) for the host ABI
                (w5-emit-dcall mb (-wcoff node) (wu-fi-d2)))               ;; d2(reader, boxed-off, name)
            (w5-emit-dcall mb (-wcoff node) (wu-fi-d1)))                   ;; d1(reader, name)
          (w5-uni-unbox-i32 mb)                                   ;; boxed int → raw i32
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; ELSE: native r.pb
          (if (= argc 2)
            (w5-emit-idx mb (call-arg node 1) env)
            (vs.jit.wasm-builder/i32-const mb 0))
          (vs.jit.wasm-builder/wasm-buffer-call mb (w5-cursor-fi env))     ;; r.pb = curbase
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          0x7f)                                                    ;; RAW i32 byte | -1
      ;; (cursor-advance-byte reader) → byte | -1; mutates pos/line/col in place
      (and (= argc 1) (= cn "cursor-advance-byte")
           (>= (w5-cursor-fi env) 0) (str-idem-arg? (call-arg node 0)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; reader  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)
          (vs.jit.wasm-builder/if-result-i32 mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; THEN: host leg
          (w5-emit-dcall mb (-wcoff node) (wu-fi-d1))
          (w5-uni-unbox-i32 mb)
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; ELSE: native r.ab
          (vs.jit.wasm-builder/wasm-buffer-call mb (+ (w5-cursor-fi env) 1)) ;; r.ab = curbase+1
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          0x7f)
      ;; (cursor-pos reader) → raw pos (native: i32 @cursor+16 — no import)
      (and (= argc 1) (= cn "cursor-pos")
           (>= (w5-cursor-fi env) 0) (str-idem-arg? (call-arg node 0)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; reader  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)
          (vs.jit.wasm-builder/if-result-i32 mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; THEN: host leg
          (w5-emit-dcall mb (-wcoff node) (wu-fi-d1))
          (w5-uni-unbox-i32 mb)
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; ELSE: native field read
          (vs.jit.wasm-builder/i32-load mb 2 16)                  ;; pos i32 @+16
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          0x7f)
      ;; (cursor-loc reader) — on the SLAB-cursor leg the loc is DEAD WEIGHT:
      ;; its only consumer is attach-loc, whose arm below reduces to form
      ;; identity (loc meta is dropped by toJsForm on the wasm legs — the P31
      ;; adjudication), so the native leg emits the NIL offset 0 (fv's nil
      ;; sentinel) with ZERO host calls / allocs. The host leg (ReaderBase
      ;; handle) keeps the real {line,col} — the SAME guard drives the
      ;; attach-loc arm, so loc/attach always take the SAME leg (coherent).
      ;; Result mt = w6-mt-host (the generic default — no inference arm).
      (and (= argc 1) (= cn "cursor-loc")
           (>= (w5-cursor-fi env) 0) (str-idem-arg? (call-arg node 0)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; reader  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)
          (vs.jit.wasm-builder/if-result-i32 mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; THEN: host leg (real loc)
          (w5-emit-dcall mb (-wcoff node) (wu-fi-d1))
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; ELSE: NIL offset (dropped downstream)
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (w6-mt-host))
      ;; (attach-loc reader form start) — slab-cursor leg: FORM IDENTITY (the
      ;; CORE_IMPLS impl is a no-op over offset forms and loc meta is dropped
      ;; by toJsForm regardless); host leg: the real attach. Same guard as the
      ;; cursor-loc arm above ⇒ the legs pair coherently.
      (and (= argc 3) (= cn "attach-loc")
           (>= (w5-cursor-fi env) 0)
           (str-idem-arg? (call-arg node 0))
           (str-idem-arg? (call-arg node 1))
           (str-idem-arg? (call-arg node 2)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; reader  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)
          (vs.jit.wasm-builder/if-result-i32 mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; THEN: host leg d3
          (w6-emit-host-operand mb (call-arg node 1) env)
          (w6-emit-host-operand mb (call-arg node 2) env)
          (w5-emit-dcall mb (-wcoff node) (wu-fi-d3))
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 1) env)  ;; ELSE: the form, untouched
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (w6-mt-host))
      ;; (cursor-at-end? reader) → raw 0/1 (native: r.pb(reader,0) < 0)
      (and (= argc 1) (= cn "cursor-at-end?")
           (>= (w5-cursor-fi env) 0) (str-idem-arg? (call-arg node 0)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; reader  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)
          (vs.jit.wasm-builder/if-result-i32 mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; THEN: host leg
          (w5-emit-dcall mb (-wcoff node) (wu-fi-d1))      ;; boxed BOOL offset
          (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-tr))             ;; u.tr → raw 0/1
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; ELSE: peek(0) < 0
          (vs.jit.wasm-builder/i32-const mb 0)
          (vs.jit.wasm-builder/wasm-buffer-call mb (w5-cursor-fi env))     ;; r.pb
          (vs.jit.wasm-builder/i32-const mb 0)
          (vs.jit.wasm-builder/i32-lt-s mb)
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          0x7f)
      ;; ── P1 reader accumulator — RETIRED 2026-09-26: `reader-accum-new` / `-push` (and the
      ;; macro expander's `vs.kernel-collections/reader_accum_new` / `_push`) are ordinary named calls, which
      ;; THE LINK binds to f1's ACCB builder through its `prog:` rows ($accnew / $accpush — the
      ;; representation kernel_collections.vs's accumNew / accumPush and the pair's own accumulators have had
      ;; since E9 r6 unit 4). This arm lowered them to k.vc / k.vj, the kernel's persistent vec:
      ;; an 832-B root and a 10,240-B tail leaf per accumulator, and an SHA-256 re-seal of the
      ;; 8,200-B leaf and the root on every push. MEASURED (24 timed samples of the fixed-point
      ;; gen-2 compiling parse_l3b_recur_test.vs): 18 samples inside that push, 15 of them from
      ;; accumulator code (vs-analyze-children, emit-bindings-raw, the macro expander's -accN
      ;; and -acc-onto, the analyzer's vs--accN); the compile walled at form 78 of 203. Every
      ;; consumer seals or reads the builder through f1's arms ($form_from_vec / $fnth / $fc).
      :else (w5-emit-call-str mb node env name cn))))

;; ── w5-emit-call chain link 7/10: symName/symNs/kwName + the str-frame string-leaf arms — arms 73..87 of the pre-split cond ──
;; Split 2026-09-17 (wave 9 Act 2, lane D): the one 2,106-line cond (109 arms) killed a fresh
;; 2 GiB slab in its frame-alone probe (A's measurement). Arm ORDER and text are byte-preserved;
;; a miss falls to the next link exactly as the original cond fell through. `argc` is re-read (a
;; pure irGet+irCount) so its raw-i32 typing is unchanged; `name`/`cn` ride in as the same offsets.
(defn w5-emit-call-str [mb node env name cn]
  (let [argc (ir-call-argc node)]
    (cond
      ;; ── Target-B B0: (__vs-symName s) / (__vs-symNs s) — NATIVE symbol marker split ──
      ;; runtime_sym_name / runtime_sym_ns (runtime.vs) split a marker STRING_LEAF
      ;; "\x01<ns>\x00<name>" over the shared slab → a fresh STRING_LEAF (or NIL) offset
      ;; (result-type w6-mt-host). Imported r.sn (symbase) / r.sx (symbase+1) by the
      ;; wuni CONDITIONAL frame (runtime_abi.vs, gated on __vs-w-body-has-symslice). Same
      ;; memory.size HANDLE guard as isSym: a knc HANDLE (out-of-slab offset) → i32.const
      ;; 0 (= nil), never a trap on the kernel load. GATED on the uni frame ONLY (where
      ;; r.sn/r.sx are imported); symName/symNs are CORE symbols (intern.js 0x0069/0x006a)
      ;; so the name resolves bare AND the JS leg inlines them (jit.js/jit.vs) — both legs
      ;; hostless. Operand re-emits idempotently (a local/param or pure read).
      (and (= argc 1) (= name "__vs-symName") (uni-flag mb))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; off  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536 ?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → nil (offset 0)
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; off
          (vs.jit.wasm-builder/wasm-buffer-call mb (symslice-fi mb)) ;; runtime_sym_name → STRING_LEAF off | NIL
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (w6-mt-host))                                            ;; result is a slab offset
      (and (= argc 1) (= name "__vs-symNs") (uni-flag mb))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; off  [guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536 ?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → nil (offset 0)
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; off
          (vs.jit.wasm-builder/wasm-buffer-call mb (+ (symslice-fi mb) 1)) ;; runtime_sym_ns = r.sn funcidx + 1
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (w6-mt-host))                                            ;; result is a slab offset
      ;; ── Target-B P38 F-name/eq/print: (__vs-kwName k) — NATIVE keyword NAME read ──
      ;; runtime_kw_name (runtime.vs, r.kn = symslice funcidx + 2) reads the KEYWORD slab
      ;; block's name bytes → a fresh STRING_LEAF. Polymorphic (B0 pNth pattern): an
      ;; out-of-slab HANDLE (a KO keyword {_type:'keyword'} marshaled as a handle offset
      ;; >= memory.size*65536) falls to the host leg u.f1(__vs-kwName, k) =
      ;; runtime['__vs_kwName'] = k.name — value-correct over BOTH reps until F-ctor-flip
      ;; stops _fromKeyword (then keywords are always slab; host leg + JS def die at
      ;; F-retire). Imported r.kn by the wuni CONDITIONAL symslice block (recognizer
      ;; __vs-w-body-has-symslice now matches __vs-kwName too). Gated on symslice-fi>=0.
      ;; Result w6-mt-host (slab STRING offset, both legs). Sole consumer analyzer.vs:795.
      (and (= argc 1) (= cn "__vs-kwName") (uni-flag mb)
           (>= (symslice-fi mb) 0))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; off  [discriminant test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                        ;; off >= memory.size*65536 ? (out-of-slab HANDLE)
          (vs.jit.wasm-builder/if-result-i32 mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; THEN HANDLE → host leg d1(off, __vs-kwName)
          (w5-emit-dcall mb (callee-off node) (wu-fi-d1))   ;; runtime['__vs_kwName'] → k.name
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)   ;; ELSE in-slab KEYWORD → native
          (vs.jit.wasm-builder/wasm-buffer-call mb (+ (symslice-fi mb) 2)) ;; runtime_kw_name = r.sn funcidx + 2
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (w6-mt-host))                                            ;; result is a slab STRING offset
      ;; ── Target-B B3: string-on-strings leaves — NATIVE over the slab (strfn frame) ──
      ;; The strfn-module-for frame (runtime_abi.vs) imports env.memory + the runtime.wasm
      ;; string readers (box_i32@0 / subs@1 / starts_with_p@2 / munge@3) — NO host-call
      ;; import (u.d*). These arms fire ONLY under that frame (str-frame
      ;; mb), so EVERY other frame is byte-identical (fixed-point safe — the flag is checked
      ;; first, short-circuiting __vs-w-callee-name elsewhere). The callee rides its RAW name
      ;; (__vs-w-callee-name) — no CORE_NAMES entry needed (w5-call-name returns '' for it).
      ;; All results are slab offsets (w6-mt-host); the body's $entry returns the offset, the
      ;; gate knc-decodes it. R1 (value-parity) + R2 (no-dispatcher import) proven by
      ;; execution: test/v_vsinvs_target_b_b03_string_json_test.mjs.
      ;; __vs-toStr(s) / __vs-jsToString(s) — B3-C1 STRING arm: String(s)===s for a STRING
      ;; operand is a native IDENTITY (the operand offset IS the result; NO kernel call, NO
      ;; funcidx, NO dispatcher import). The str-groundable-call? gate admits only a
      ;; param/local (trusted string under the frame contract) or a string/kw literal via
      ;; str-idem-arg? — so identity is value-correct (== JS String(s) for a string s). The
      ;; number arm (runtime_num_to_str, absent) + object/symbol/keyword arm (objmodel) stay
      ;; host. R1/R2 proven by execution: test/v_vsinvs_b3_string_emit_test.mjs.
      (and (str-frame mb) (= argc 1)
           (let [cn (-wcnm node)] (or (= cn "__vs-toStr") (= cn "__vs-jsToString"))))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; s offset == result (identity)
          (w6-mt-host))
      ;; __vs-toStr(x) / __vs-jsToString(x) — B3-C1 tk-SPLIT arm for the MIXED-op uni/host
      ;; frames (the strfn arm above stays identity-only; it matches FIRST in a str frame, so
      ;; its bytes are untouched). Unlike the strfn frame there is NO string contract on the
      ;; operand here (vs-form-to-string's number branch passes a NUMBER), so identity is a
      ;; runtime DISCRIMINANT, not a static fact:
      ;;   in-slab(off) && tk@+0 == TYPEKEY_STRING  →  identity (the offset IS String(s))
      ;;   else                                     →  host-leg u.d1(x, <callee leaf>) — the
      ;;       1-arg call-direct slot (funcidx 10 = u.d1 in BOTH layouts, the
      ;;       __vs-typeByte arm's shape) reaches runtime __vs_toStr/__vs_jsToString =
      ;;       String(x), exactly the non-arm route. The memory.size guard keeps an
      ;;       out-of-slab HANDLE off the i32.load (w5-emit-typekey-pred's shape); a handle is
      ;;       never a slab STRING → host-leg, value-correct. The operand is emitted 3× (guard
      ;;       test / tk load / result-or-dispatch arg) → str-idem-arg? REQUIRED (param/local/
      ;;       string-lit; the corpus callers pass params). callee-off >= 0 required (an
      ;;       un-internable callee gaps to the generic uni :else — same host route). Result
      ;;       is an offset either way → w6-mt-host; the inference entry (w5-call-mt ~1816)
      ;;       is gated on the same uni/host frames so emit and inference agree.
      (and (= argc 1)
           (or (= cn "__vs-toStr") (= cn "__vs-jsToString"))
           (or (uni-flag mb) (host-call-abi mb))
           (str-idem-arg? (call-arg node 0))
           (>= (-wcoff node) 0))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; off  [in-slab guard test]
          (vs.jit.wasm-builder/memory-size mb)
          (vs.jit.wasm-builder/i32-const-int mb 65536)
          (vs.jit.wasm-builder/i32-mul mb)
          (vs.jit.wasm-builder/i32-ge-u mb)                       ;; off >= memory.size*65536 ?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (vs.jit.wasm-builder/i32-const mb 0)                    ;; HANDLE → not a slab STRING
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; off
          (vs.jit.wasm-builder/i32-load mb 2 0)                   ;; type-key i32@+0
          (vs.jit.wasm-builder/i32-const mb -1684234958)          ;; TYPEKEY_STRING
          (vs.jit.wasm-builder/i32-eq mb)
          (vs.jit.wasm-builder/wasm-buffer-end mb)                         ;; i32: operand is a slab STRING?
          (vs.jit.wasm-builder/if-result-i32 mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; THEN: identity — s offset IS String(s)
          (vs.jit.wasm-builder/wasm-buffer-else mb)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; ELSE: host d1(x, name) = String(x)
          (w5-emit-dcall mb (-wcoff node) (wu-fi-d1))
          (vs.jit.wasm-builder/wasm-buffer-end mb)
          (w6-mt-host))                                            ;; STRING offset either way
      ;; __vs-jsonStringify(s) / __vs-j6Json(s) — B3-C2a: runtime_json_str_escape(s) →
      ;; quoted+escaped STRING offset (== JS JSON.stringify(s) for a string s). reader
      ;; strfn@7 / uni str-fi+6 (WAVE-9). The C2a sanction (B03-impl-plan §7, by execution):
      ;; every live caller passes a STRING dynamically (analyzer.vs vs-form-to-string's
      ;; string branch; jit.vs j6Json ×11 = method/prop names, sources, mappings) — the same
      ;; operand posture as the landed substr/strStartsWith uni arms. NO dispatcher.
      (and (= argc 1)
           (let [cn (-wcnm node)] (or (= cn "__vs-jsonStringify") (= cn "__vs-j6Json")))
           (or (str-frame mb) (>= (str-fi mb) 0)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; s offset
          (vs.jit.wasm-builder/wasm-buffer-call mb (if (str-frame mb) 7 (+ (str-fi mb) 6)))  ;; runtime_json_str_escape → STRING offset
          (w6-mt-host))
      ;; strLen: length i32@+16 of the STRING block → box_i32 → INT offset (== JS s.length).
      ;; Fires in the strfn frame AND — Target-B B3 WAVE-9, so mixed-op corpus callers ground
      ;; instead of host-routing — in the uni/wmulti/wic (wu-flag) and wext/wxc (host-call-abi)
      ;; frames. box_i32 = r.bi = funcidx 0 UNCONDITIONALLY in every one of those frames
      ;; (frozen first import: runtime_abi.vs strfn:589 / wext:812 / wxc:918 / wuni:1272 /
      ;; wmulti:1582 / wic:2525). The WAVE-8 GAP was calling cb+4 (=h.c2, wrong signature) in
      ;; wuni; the fix is the constant 0. strfn path stays byte-identical (same funcidx 0).
      ;; Result-type inference agrees: w6-mt-host (a boxed INT offset) in every firing frame.
      (and (= argc 1) (= (-wcnm node) "__vs-strLen")
           (or (str-frame mb) (uni-flag mb) (host-call-abi mb)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; s offset
          (vs.jit.wasm-builder/i32-load mb 2 16)                  ;; length i32@+16 (raw i32)
          (vs.jit.wasm-builder/wasm-buffer-call mb 0)                      ;; box_i32 (r.bi = funcidx 0 in ALL firing frames) → INT offset
          (w6-mt-host))
      ;; mungeMethod: runtime_munge_method over the slab STRING block → munged STRING offset
      ;; (== JS _mungeMethodRaw: '-'→'_', trailing '?'→_QMARK_ / '!'→_BANG_).
      ;; WAVE-9: also fires in a uni/wic frame that imported the str block (str-fi ≥ 0 —
      ;; r.mm at str-fi+2); strfn keeps its literal funcidx 3 (byte-identical).
      (and (= argc 1) (= (-wcnm node) "__vs-mungeMethod")
           (or (str-frame mb) (>= (str-fi mb) 0)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; m offset
          (vs.jit.wasm-builder/wasm-buffer-call mb (if (str-frame mb) 3 (+ (str-fi mb) 2)))  ;; runtime_munge_method → STRING offset
          (w6-mt-host))
      ;; strStartsWith(s,p) / j6StartsWith(s,p): runtime_starts_with_p(s,p) → boxed BOOL
      ;; offset (== JS s.startsWith(p), normalized). Both operands are slab string offsets.
      ;; WAVE-9: also fires in a uni/wic frame with the str block (r.sw at str-fi+1).
      (and (= argc 2)
           (let [cn (-wcnm node)] (or (= cn "__vs-strStartsWith") (= cn "__vs-j6StartsWith")))
           (or (str-frame mb) (>= (str-fi mb) 0)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; s offset
          (w6-emit-host-operand mb (call-arg node 1) env)  ;; p offset
          (vs.jit.wasm-builder/wasm-buffer-call mb (if (str-frame mb) 2 (+ (str-fi mb) 1)))  ;; runtime_starts_with_p → BOOL offset
          (w6-mt-host))
      ;; substr(s,i): runtime_subs(s, box_i32(i), box_i32(len s)) → STRING offset (== JS
      ;; s.slice(i); the JS dispatcher shapes the suffix slice as subs(s, i, count s)).
      ;; arg0 (s) is RE-EMITTED for the length read → must be idempotent (param/local/
      ;; string-lit): guaranteed by str-groundable-call? in the strfn frame, CHECKED
      ;; explicitly (str-idem-arg?) for the WAVE-9 uni/wic firing. box_i32 = funcidx 0 in
      ;; BOTH frames (strfn bi@0 / uni r.bi@0); subs = strfn 1 / uni str-fi+0.
      (and (= argc 2) (= (-wcnm node) "__vs-substr")
           (or (str-frame mb)
               (and (>= (str-fi mb) 0) (str-idem-arg? (call-arg node 0)))))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; s offset
          (w6-emit-host-operand mb (call-arg node 1) env)  ;; box_i32(start) offset (raw int → box via funcidx 0)
          (w6-emit-host-operand mb (call-arg node 0) env)  ;; s offset (re-emit; idempotent)
          (vs.jit.wasm-builder/i32-load mb 2 16)                  ;; len i32@+16 (raw i32)
          (vs.jit.wasm-builder/wasm-buffer-call mb 0)                      ;; box_i32(len) → INT offset (funcidx 0 both frames)
          (vs.jit.wasm-builder/wasm-buffer-call mb (if (str-frame mb) 1 (str-fi mb)))  ;; runtime_subs(s, startOff, lenOff) → STRING offset
          (w6-mt-host))
      ;; ── B3 string CONSTRUCTOR/predicate leaves (this lane) — strfn frame only ──
      ;; Same posture as the substr/startsWith arms above: str-frame gated
      ;; (checked first → every other frame byte-identical, fixed-point safe), all
      ;; results are slab offsets (w6-mt-host), NO host-call dispatcher import. The
      ;; new runtime.wasm exports: runtime_str@4, runtime_ends_with_p@5,
      ;; runtime_includes_p@6 (runtime_subs@1 carries strSlice). R1/R2 proven by
      ;; execution: test/v_vsinvs_b3_string_emit_test.mjs.
      ;;
      ;; (str a b …): associative concat → runtime_str / nested runtime_str (funcidx
      ;; 4). == JS '' + a + b + … (operands are already STRING blocks; str-coerce is
      ;; identity here — the gate only admits STRING-typed args). `name` (core) = "str".
      (and (str-frame mb) (>= argc 2) (= name "str"))
      (w5-emit-strfn-concat mb node env 0 argc)
      ;; __vs-strConcat3(a,b,c): the analyzer's 3-arg concat helper (== JS '' + a+b+c).
      ;; Right-fold via the helper: strfn frame → runtime_str@4 (rope OK there); uni/wic
      ;; frames (WAVE-9) → r.scf = runtime_str_flat at str-fi+3, the rope→leaf splice that
      ;; resolved the stage-3 rope boundary (the earlier widen leaked a STRING_ROPE into
      ;; leaf-only consumers — "fromVal: unknown value type key 0xbdbdbea9" in the sc3mix
      ;; probe + live in the e2e cluster; runtime_str_flat returns a LEAF, leaf-in⇒leaf-out).
      (and (= argc 3) (= (-wcnm node) "__vs-strConcat3")
           (or (str-frame mb) (>= (str-fi mb) 0)))
      (w5-emit-strfn-concat mb node env 0 argc)
      ;; __vs-strSlice(s,start,end): runtime_subs(s, box_i32(start), box_i32(end)) →
      ;; STRING offset (== JS s.slice(start,end)). Unlike substr, s is emitted ONCE
      ;; (end is an explicit arg, not derived from len s) → no idempotency need.
      ;; box_i32 (funcidx 0) supplied by w6-emit-host-operand for a raw-int arg;
      ;; subs = strfn 1 / uni str-fi+0 (WAVE-9).
      (and (= argc 3) (= (-wcnm node) "__vs-strSlice")
           (or (str-frame mb) (>= (str-fi mb) 0)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; s offset
          (w6-emit-host-operand mb (call-arg node 1) env)  ;; box_i32(start) offset
          (w6-emit-host-operand mb (call-arg node 2) env)  ;; box_i32(end) offset
          (vs.jit.wasm-builder/wasm-buffer-call mb (if (str-frame mb) 1 (str-fi mb)))  ;; runtime_subs(s, startOff, endOff) → STRING offset
          (w6-mt-host))
      ;; __vs-strEndsWith(s,x): runtime_ends_with_p(s,x) → boxed BOOL offset (== JS
      ;; s.endsWith(x), normalized). Both operands slab string offsets; reader strfn@5 /
      ;; uni str-fi+4 (WAVE-9).
      (and (= argc 2) (= (-wcnm node) "__vs-strEndsWith")
           (or (str-frame mb) (>= (str-fi mb) 0)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; s offset
          (w6-emit-host-operand mb (call-arg node 1) env)  ;; x offset
          (vs.jit.wasm-builder/wasm-buffer-call mb (if (str-frame mb) 5 (+ (str-fi mb) 4)))  ;; runtime_ends_with_p → BOOL offset
          (w6-mt-host))
      ;; __vs-strIncludes(s,sub): runtime_includes_p(s,sub) → boxed BOOL offset (== JS
      ;; s.includes(sub)). Both operands slab string offsets; reader strfn@6 / uni
      ;; str-fi+5 (WAVE-9).
      (and (= argc 2) (= (-wcnm node) "__vs-strIncludes")
           (or (str-frame mb) (>= (str-fi mb) 0)))
      (do (w6-emit-host-operand mb (call-arg node 0) env)  ;; s offset
          (w6-emit-host-operand mb (call-arg node 1) env)  ;; sub offset
          (vs.jit.wasm-builder/wasm-buffer-call mb (if (str-frame mb) 6 (+ (str-fi mb) 5)))  ;; runtime_includes_p → BOOL offset
          (w6-mt-host))
      :else (w5-emit-call-arith mb node env name cn))))

;; ── w5-emit-call chain link 8/10: `/`, bitwise, +/- counter, arith, unary, inc/dec, __vs-i32, __vs-max, isNaN, qFinite — arms 88..97 of the pre-split cond ──
;; Split 2026-09-17 (wave 9 Act 2, lane D): the one 2,106-line cond (109 arms) killed a fresh
;; 2 GiB slab in its frame-alone probe (A's measurement). Arm ORDER and text are byte-preserved;
;; a miss falls to the next link exactly as the original cond fell through. `argc` is re-read (a
;; pure irGet+irCount) so its raw-i32 typing is unchanged; `name`/`cn` ride in as the same offsets.
(defn w5-emit-call-arith [mb node env name cn]
  (let [argc (ir-call-argc node)]
    (cond
      (and (= argc 2) (= name "/"))                        ;; → always f64
      ;; 2026-09-25 (the generator's gen-1): the operands read box-kind-aware (w5-emit-num-f64, the arith
      ;; arm's B4 rule) — `w5-emit-as … 0x7c` took a HOST operand through the int unbox (an F64 box →
      ;; `i32.trunc_f64_s`, then convert), so `(/ m (wasm-buffer-pow2 32))` on m ≈ 2^52 trapped `integer overflow`
      ;; in the first pair whose wasm-buffer-f64-bits was emitted by the wasm leg (the JS-leg bake read it at f64).
      (do (w5-emit-num-f64 mb (call-arg node 0) env)
          (w5-emit-num-f64 mb (call-arg node 1) env)
          (vs.jit.wasm-builder/f64-div mb) 0x7c)
      (and (= argc 2) (w5-bitwise? name))                  ;; → i32 (sound bit domain)
      ;; operands via w5-emit-idx: an f64 loop-counter / shift-amount operand
      ;; (e.g. (__vs-shl 1 i) where i infers f64) narrows i32.trunc_f64_s — EXACT
      ;; for the small-int bit domain these ops use (a flag mask / member index;
      ;; the JS arm's bitwise ToInt32 truncates identically here). An i32 operand
      ;; keeps the prior w5-emit-as 0x7f bytes (w5-emit-idx fast path) → every
      ;; already-clean bitwise form is byte-identical (fixed-point safe).
      (do (w5-emit-idx mb (call-arg node 0) env)
          (w5-emit-idx mb (call-arg node 1) env)
          (w5-emit-bitwise mb name) 0x7f)
      ;; ── W2 host-frame recur counter (+ i 1)/(- i 1) → RAW i32 (value-safe) ──
      ;; In wext's fn-level-recur wrap (the recur-counter mb flag set), a counter
      ;; step over an OFFSET param emits as i32 (unbox the operand, i32.add/sub the
      ;; literal). The recur back-edge then box_i32's it into the offset slot and
      ;; the loop test unbox_i32's it — a CONSISTENT integer round-trip. Without
      ;; this the step types f64 → box_f64 → the i32 unbox misreads the float bits
      ;; (a valid-but-WRONG module). APPENDED before the generic arith arm and
      ;; gated on the recur-counter flag (only wext's recur wrap sets it, and those
      ;; bodies all GAP today), so no currently-emitting module's bytes change.
      (and (= argc 2) (or (= name "+") (= name "-")) (recur-counter mb) (w5-counter-step? node env))
      (do (w5-emit-as mb (call-arg node 0) env 0x7f)
          (w5-emit-as mb (call-arg node 1) env 0x7f)
          (w5-emit-arith mb 0x7f name) 0x7f)
      (and (>= argc 2) (w5-arith? name))                   ;; +,-,* result type from W27-7
      ;; B4 dual-shape: f64-typed arith reads HOST-OFFSET operands box-kind-aware
      ;; (w5-emit-num-f64) — see the compare arm note. i32-typed arith unchanged.
      ;; UNIT 33 (fix session, 2026-09-20): argc >= 3 is a LEFT FOLD of the binary arm —
      ;; (+ a b c) → a b add c add. MEASURED on the carry-#26 pair (census v3, 2026-09-20):
      ;; only argc 2 was admitted here, so every n-ary sum went BY NAME — u.f3..u.f6 to p23's
      ;; add3..add6 kernel arms, and past six operands to the variadic h.Y leg, which has no
      ;; `+` arm: TRIP!+ < HOST-LEG!h.Y < wuni-module-for (its own 7..16-operand import-base
      ;; sums), the 6 `+` gaps of ir.vs. argc 2 emits byte-identical bytes.
      (let [rt (w5-value-mt node env)]
        (if (= rt 0x7c)
          (w5-emit-num-f64 mb (call-arg node 0) env)
          (w5-emit-as mb (call-arg node 0) env rt))
        (loop [i 1]
          (when (< i argc)
            (if (= rt 0x7c)
              (w5-emit-num-f64 mb (call-arg node i) env)
              (w5-emit-as mb (call-arg node i) env rt))
            (w5-emit-arith mb rt name)
            (recur (+ i 1))))
        rt)
      ;; wave-6 lane K (2026-09-08): unary minus (- x) → 0 - x / f64.neg. The JS leg is
      ;; runtime_host.vs u1d_mkSubOp's 1-arg arm, runtime_nsub(0, x) (throws on a
      ;; non-number; here a non-numeric operand gaps/traps at w5-emit-as, never coerces).
      ;; Callers: jit.vs's four self-slot / vlq negations.
      (and (= argc 1) (= name "-"))
      (let [rt (w5-value-mt node env)]
        (if (= rt 0x7f)
          (do (vs.jit.wasm-builder/i32-const mb 0)
              (w5-emit-as mb (call-arg node 0) env rt)
              (vs.jit.wasm-builder/i32-sub mb))
          (do (w5-emit-num-f64 mb (call-arg node 0) env)
              (vs.jit.wasm-builder/wasm-buffer-byte mb 0x9a)))            ;; f64.neg
        rt)
      (and (= argc 1) (or (= name "inc") (= name "dec")))  ;; unary ±1
      (let [rt (w5-value-mt node env)]
        (if (= rt 0x7c)
          (w5-emit-num-f64 mb (call-arg node 0) env)
          (w5-emit-as mb (call-arg node 0) env rt))
        (if (= rt 0x7f)
          (do (vs.jit.wasm-builder/i32-const mb 1)
              (if (= name "inc") (vs.jit.wasm-builder/i32-add mb) (vs.jit.wasm-builder/i32-sub mb)))
          (do (vs.jit.wasm-builder/f64-const mb 1.0)
              (if (= name "inc") (vs.jit.wasm-builder/f64-add mb) (vs.jit.wasm-builder/f64-sub mb))))
        rt)
      ;; ── Target-B B4: (__vs-i32 x) — (v|0) ToInt32, grounded via w5-emit-as ──
      ;; Emit the operand AT i32: identity on a raw i32; UNBOXES a uni/host boxed-INT
      ;; offset (w5-coerce host→i32 — the (__vs-i32 (__vs-tdGet …)) real call site in
      ;; the uni frame, which re-boxes the i32 result at its boundary). An f64 /
      ;; >2^31-literal operand has no f64→i32 / oob-literal path → w5-emit-as GAPS →
      ;; the JS arm owns the full ToInt32 (truncate + mod-2^32 wrap; i32.trunc_f64_s
      ;; would TRAP on the >2^31 wrap, diverging from `|0`). So __vs-i32 NEVER routes
      ;; to a host import — neither the scalar slice nor the uni frame (R2 holds), and
      ;; the runtime['__vs_i32'] def is safely retired.
      (and (= argc 1) (= name "__vs-i32"))
      (do (w5-emit-as mb (call-arg node 0) env 0x7f) 0x7f)
      ;; ── Target-B B4: (__vs-max a b) — Math.max via f64.max (a NATIVE binary op,
      ;; no operand-dup / locals, unlike a select-based i32 max). Emit both operands
      ;; at f64 (w5-emit-as: i32→f64 convert / uni boxed-INT offset unbox+convert),
      ;; f64.max, then i32.trunc_f64_s → an INT result, so box_i32 at the uni
      ;; boundary keeps a reduce accumulator an INT-box across iterations (a
      ;; float-box would misread under the int-only host→i32 unbox). The call domain
      ;; is integer arg-counts (reader.vs vs-find-max-arg); a >2^31 operand would
      ;; trap, but none occurs there. No host import → R2 holds, def retired.
      (and (= argc 2) (= name "__vs-max"))
      (do (w5-emit-as mb (call-arg node 0) env 0x7c)   ;; a → f64
          (w5-emit-as mb (call-arg node 1) env 0x7c)   ;; b → f64
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0xa5)               ;; f64.max
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0xaa)               ;; i32.trunc_f64_s
          0x7f)
      ;; ── Target-B B4: (__vs-isNaN n) — NaN test, two grounded shapes (NO JS leg) ──
      ;; RAW-NUMERIC operand (w5-value-mt 0x7c f64 / 0x7f i32, e.g. the gate's literal
      ;; corpus / a top-level slice): f64.ne(x,x) — true iff NaN (the one f64 not equal
      ;; to itself). Emit x at f64 TWICE (idempotent re-emit, as isSym does) → raw i32
      ;; 0/1 (0x7f). HOST-OFFSET operand (the boxed slab number at reader.vs's
      ;; (__vs-isNaN num) sites, num = parseFloat/parseRadix result) in a host frame:
      ;; read the eve box NATIVELY — type-key@+0 == TYPEKEY-FLOAT64 ? f64@+16 != f64@+16
      ;; : 0 (an INT box is never NaN); a memory.size HANDLE guard → 0 (a non-slab
      ;; handle never reaches isNaN — only the number branch calls it). Box the i32 0/1
      ;; → a BOOL offset (w6-mt-host) so the enclosing if-test reads it via htruthy,
      ;; exactly like the isSym arm. NO host call, NO retired-def reference → R2 holds;
      ;; the boxed value-parity is proven by execution (v_jit_wasm_uni_exec_test
      ;; vs-encode-quoted-form / vfm). Non-host frame + non-raw operand → gap (JS inline).
      (and (= argc 1) (= name "__vs-isNaN"))
      (let [a0 (call-arg node 0)
            mt (w5-value-mt a0 env)]
        (cond
          (or (= mt 0x7c) (= mt 0x7f))
          (do (w5-emit-as mb a0 env 0x7c)              ;; x → f64
              (w5-emit-as mb a0 env 0x7c)              ;; x → f64 (re-emit; idempotent)
              (vs.jit.wasm-builder/f64-ne mb)          ;; x != x → 1 iff NaN
              0x7f)
          (or (host-call-abi mb) (uni-flag mb))
          (do (w6-emit-host-operand mb a0 env)         ;; off  [HANDLE guard]
              (vs.jit.wasm-builder/memory-size mb)
              (vs.jit.wasm-builder/i32-const-int mb 65536)
              (vs.jit.wasm-builder/i32-mul mb)
              (vs.jit.wasm-builder/i32-ge-u mb)
              (vs.jit.wasm-builder/if-result-i32 mb)
              (vs.jit.wasm-builder/i32-const mb 0)     ;; HANDLE → not NaN
              (vs.jit.wasm-builder/wasm-buffer-else mb)
              (w6-emit-host-operand mb a0 env)         ;; off
              (vs.jit.wasm-builder/i32-load mb 2 0)    ;; type-key@+0
              (vs.jit.wasm-builder/i32-const mb -151587082) ;; TYPEKEY-FLOAT64
              (vs.jit.wasm-builder/i32-eq mb)
              (vs.jit.wasm-builder/if-result-i32 mb)
              (w6-emit-host-operand mb a0 env)         ;; off → f64 payload @+16
              (w5-unbox-f64-inline mb)
              (w6-emit-host-operand mb a0 env)
              (w5-unbox-f64-inline mb)
              (vs.jit.wasm-builder/f64-ne mb)          ;; x != x → 1 iff NaN (float box)
              (vs.jit.wasm-builder/wasm-buffer-else mb)
              (vs.jit.wasm-builder/i32-const mb 0)     ;; INT box → not NaN
              (vs.jit.wasm-builder/wasm-buffer-end mb)
              (vs.jit.wasm-builder/wasm-buffer-end mb)
              (if (uni-flag mb)                    ;; box i32 0/1 → BOOL offset
                (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))
                (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-box-bool)))
              (w6-mt-host))
          :else (__vs-w-gap)))                          ;; non-host, non-raw → JS arm inlines isNaN
      ;; ── Target-B B4: (__vs-qFinite f) — Number.isFinite, two grounded shapes ──
      ;; (x - x) == 0: finite x → 0 → true; ±Inf → Inf-Inf = NaN → NaN==0 false; NaN →
      ;; NaN-NaN = NaN → false. RAW-NUMERIC operand → emit x at f64 TWICE, f64.sub,
      ;; f64.const 0, f64.eq → raw i32 0/1 (0x7f). HOST-OFFSET operand (the boxed slab
      ;; number at ir.vs's (__vs-qFinite form) site, form in the qIsNumber branch) in a
      ;; host frame: read the eve box NATIVELY — type-key@+0 == TYPEKEY-FLOAT64 ?
      ;; (f64@+16 - f64@+16) == 0 : 1 (an INT box is always finite); HANDLE guard → 0.
      ;; Box the i32 → a BOOL offset (w6-mt-host), like isSym/isNaN. NO host call, NO
      ;; retired-def reference → R2 holds; boxed value-parity proven by execution
      ;; (v_jit_wasm_uni_exec_test vs-encode-quoted-form). Non-host non-raw → gap.
      (and (= argc 1) (= name "__vs-qFinite"))
      (let [a0 (call-arg node 0)
            mt (w5-value-mt a0 env)]
        (cond
          (or (= mt 0x7c) (= mt 0x7f))
          (do (w5-emit-as mb a0 env 0x7c)              ;; x → f64
              (w5-emit-as mb a0 env 0x7c)              ;; x → f64 (re-emit; idempotent)
              (vs.jit.wasm-builder/f64-sub mb)         ;; x - x  (0 if finite, NaN if Inf/NaN)
              (vs.jit.wasm-builder/f64-const mb 0.0)
              (vs.jit.wasm-builder/f64-eq mb)          ;; (x-x) == 0 → 1 iff finite
              0x7f)
          (or (host-call-abi mb) (uni-flag mb))
          (do (w6-emit-host-operand mb a0 env)         ;; off  [HANDLE guard]
              (vs.jit.wasm-builder/memory-size mb)
              (vs.jit.wasm-builder/i32-const-int mb 65536)
              (vs.jit.wasm-builder/i32-mul mb)
              (vs.jit.wasm-builder/i32-ge-u mb)
              (vs.jit.wasm-builder/if-result-i32 mb)
              (vs.jit.wasm-builder/i32-const mb 0)     ;; HANDLE → not finite
              (vs.jit.wasm-builder/wasm-buffer-else mb)
              (w6-emit-host-operand mb a0 env)         ;; off
              (vs.jit.wasm-builder/i32-load mb 2 0)    ;; type-key@+0
              (vs.jit.wasm-builder/i32-const mb -151587082) ;; TYPEKEY-FLOAT64
              (vs.jit.wasm-builder/i32-eq mb)
              (vs.jit.wasm-builder/if-result-i32 mb)
              (w6-emit-host-operand mb a0 env)         ;; off → f64 payload @+16
              (w5-unbox-f64-inline mb)
              (w6-emit-host-operand mb a0 env)
              (w5-unbox-f64-inline mb)
              (vs.jit.wasm-builder/f64-sub mb)         ;; (x - x)
              (vs.jit.wasm-builder/f64-const mb 0.0)
              (vs.jit.wasm-builder/f64-eq mb)          ;; == 0 → 1 iff finite (float box)
              (vs.jit.wasm-builder/wasm-buffer-else mb)
              (vs.jit.wasm-builder/i32-const mb 1)     ;; INT box → finite
              (vs.jit.wasm-builder/wasm-buffer-end mb)
              (vs.jit.wasm-builder/wasm-buffer-end mb)
              (if (uni-flag mb)                    ;; box i32 0/1 → BOOL offset
                (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))
                (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-box-bool)))
              (w6-mt-host))
          :else (__vs-w-gap)))                          ;; non-host non-raw → JS arm inlines Number.isFinite
      :else (w5-emit-call-eq mb node env name cn))))

;; ── w5-emit-call chain link 9/10: str-eq, w3 =/not=/zero?/pos?/neg?, kernel/reader coreop, apply-fold, streq, wb-bridge — arms 98..107 of the pre-split cond ──
;; Split 2026-09-17 (wave 9 Act 2, lane D): the one 2,106-line cond (109 arms) killed a fresh
;; 2 GiB slab in its frame-alone probe (A's measurement). Arm ORDER and text are byte-preserved;
;; a miss falls to the next link exactly as the original cond fell through. `argc` is re-read (a
;; pure irGet+irCount) so its raw-i32 typing is unchanged; `name`/`cn` ride in as the same offsets.
(defn w5-emit-call-eq [mb node env name cn]
  (let [argc (ir-call-argc node)]
    (cond
      ;; ── =/not= and zero?/pos?/neg? — the calls-region predicate lowering, in the control-region walk ──
      ;; The top-level call ROOT path (emit-wat-call → w3-emit-call) has served
      ;; =/not=/zero?/pos?/neg? since W27-3, but the control-region BODY walk never did (the
      ;; "= / not= omitted" note at w5-emit-call's classification comment + the
      ;; ":else → =,not= → JS arm" residual). So a fn body whose value/test is a
      ;; NUMERIC equality or zero-pred — `(defn w5-join-pos [a b] (if (= a b) a …))`,
      ;; a `(cond (= argc 1) …)` dispatch — gapped even though w3-emit-eq/-pred
      ;; already emit the exact i32 opcodes. Delegate to them VERBATIM: each gates
      ;; itself on operand machine-type (expr-machine-type under env), so a non-numeric
      ;; or f64 operand still gaps to the JS arm's $._valEq / tagFloat `===` (the
      ;; same boundary the calls-region path draws) — value-parity preserved, no new opcode.
      ;; The STRING arm runs FIRST (its condition is the more specific one): a
      ;; string-literal operand makes the numeric w3-emit-eq gap, so route it to
      ;; the interned-offset identity (w5-emit-str-eq) instead.
      ;; w5-emit-str-eq compares two INTERNED slab offsets by i32 IDENTITY — sound
      ;; only for compile-time-interned literals (deduped to one offset). In a
      ;; host-call frame an operand may be a RUNTIME host string (a let-bound
      ;; (.-name head), toVal'd to a FRESH offset) whose offset ≠ the literal's →
      ;; identity gives a false negative. So under the host-call ABI, defer =/not=
      ;; to W4's h.eq VALUE comparison (the arm reached via the host-call :else)
      ;; instead of offset identity. Non-host frames keep w5-emit-str-eq unchanged.
      ;; The UNI frame ALSO carries runtime host strings (a let-bound `(.-name head)`
      ;; interned to a FRESH offset — `expr-machine-type` mis-types the host local 0x7f
      ;; so w5-str-eq? wrongly matches), so it is excluded TOO: every uni `=`/`not=`
      ;; routes to w3-emit-eq, whose uni arm lowers a string/offset compare to u.f2
      ;; (V._EQ_ value equality) and a numeric one to inline i32.eq. This is the fix
      ;; for the parse-ns-form `(= hn "require")` clause-dispatch mis-branch (offset
      ;; identity gave false → the :require clause was skipped → empty aliases).
      (and (= argc 2) (or (= name "=") (= name "not="))
           (not (host-call-abi mb)) (not (uni-flag mb))
           (w5-str-eq? node env))
      (w5-emit-str-eq mb node env (= name "not="))
      (and (= argc 2) (= name "="))     (w3-emit-eq mb node env false)
      (and (= argc 2) (= name "not="))  (w3-emit-eq mb node env true)
      (and (= argc 1) (= name "zero?")) (w3-emit-pred mb node env 0)
      (and (= argc 1) (= name "pos?"))  (w3-emit-pred mb node env 1)
      (and (= argc 1) (= name "neg?"))  (w3-emit-pred mb node env 2)
      ;; ── S10-C (Lane 2-C) — a KNOWN core op over the kernel readers ──────
      ;; A non-intrinsic core op (conj/get/count/first/nth/assoc/seq + the
      ;; `vector` constructor) inside a w5k-module-for frame (mb._kernelFrame set)
      ;; lowers via the SAME w3-emit-coreop reader-call path call-module-for /
      ;; cfn-module-for use (the 0-7 coll/box ABI + funcidx 8-15 readers). This is
      ;; what lets a defn body that MIXES core ops with let/loop/if/arith emit:
      ;; the control-region walk owns the control flow, this arm serves the core ops over the
      ;; kernel slab. The result is a slab value-block OFFSET → i32 (0x7f), the
      ;; same byte w3-emit-coreop returns. GATED on the kernel frame: w4-module-for
      ;; (import-free) and wmf-module-for (cluster) and production modules carry NO
      ;; _kernelFrame → this arm never fires → their bytes are byte-identical to
      ;; before (the Stage-3 fixed point + every existing module untouched).
      (and (or (kernel-frame mb) (>= (reader-base mb) 0))   ;; W1: the wxc frame (readerBase≥0) ALSO serves core ops, via its appended readers
           (or (>= (w3-coreop-funcidx name argc) 0) (= name "vector")))
      (w3-emit-coreop mb node env)
      ;; ── (apply <add-op> rest-seq) — the variadic fold (Lane 2-C) ─────────
      ;; The target set: (defn vs-X [& a] (apply <core> a)). The rest param `a`
      ;; arrives as ONE seq value-block (a slab vector offset); (apply + a) folds
      ;; runtime_add (funcidx 16) over its elements from a boxed-0 seed. Reuses
      ;; the kernel readers (count=8, nth=10, box_i32=4) + an inline unbox
      ;; (i32.load of the boxed-INT32 payload at off+16) for the loop bound — no
      ;; extra import. SCOPED to + (associative, identity 0; *,−,/ deferred: the
      ;; 127-B import cap fits ONE extra reader, and −/÷ are not a 0-seed fold).
      (and (kernel-frame mb) (= name "apply") (= argc 2)
           (>= (w5-apply-fold-fx (call-arg node 0)) 0)
           (= (__vs-w-type-key (call-arg node 1)) 0x4e4c4f43))
      (w5-emit-apply-fold mb node env)
      ;; ── weq lane — string equality (= a b) / (not= a b) → the `eq` import ──
      ;; In the weq frame (mb._eqFuncidx ≥ 0) a string-equality SHAPE lowers to the
      ;; `eq` import (knc.fromVal compare → i32 0/1); not= inverts via i32.eqz. Each
      ;; operand emits as an i32 slab offset (string/kw literal → its interned leaf;
      ;; IRLocal → local.get). GATED on the eq frame so NO other frame's bytes change.
      (and (>= (eq-funcidx mb) 0) (= argc 2)
           (or (= name "=") (= name "not="))
           (w5-streq-operands? (call-arg node 0) (call-arg node 1)))
      (do
        (w5-emit-as mb (call-arg node 0) env 0x7f)
        (w5-emit-as mb (call-arg node 1) env 0x7f)
        (vs.jit.wasm-builder/wasm-buffer-call mb (eq-funcidx mb))
        (if (= name "not=") (vs.jit.wasm-builder/i32-eqz mb) :ok)
        0x7f)
      ;; ── Lane WB — a __vs-wb-* HOST-BRIDGE call (byte/len/patch/f64) ──────
      ;; A wasm-builder byte-writer's body calls the bridges that write to the
      ;; host WasmBuf. In a wb frame (mb._wbFrame) they lower to `call <funcidx>`
      ;; against the imported bridges (0 byte / 1 len / 2 patch — wasm-buffer-host-module-for;
      ;; 3 f64 — wasm-buffer-f64-module-for ONLY). mb (arg 0) is always the i32 handle param.
      ;; For the byte/len/patch bridges (fx 0/1/2) EVERY arg is i32 (the i32-arg
      ;; writers). For the f64 bridge (fx 3) arg 1 (x) is f64 (0x7c) — its functype
      ;; is (i32,f64)→i32, so the operand MUST be pushed at f64 or the module is
      ;; ill-typed. The f64 funcidx is emitted ONLY in the wb-f64 frame (which
      ;; imports it at 3); the wb-host / wb-cluster frames REJECT a body with
      ;; wasm-buffer-put-f64 (wasm-buffer-host-native? / the cluster closure both forbid it), so a
      ;; non-f64 frame never reaches fx=3 here → its bytes are unchanged.
      ;; The bridge result is i32 (the do-walk drops it; the writer's value is the
      ;; tail :ok). GATED on _wbFrame so no other frame emits these funcidxs.
      ;;
      ;; ── WAVE 9 E9 — the arm ALSO fences on (not _uniCall). A GUARD, and the
      ;; limits of its evidence are stated here rather than implied.
      ;;
      ;; WHAT IS PROVEN, from the committed pair's own disassembly: `_wbFrame` is
      ;; set by FIVE framers with TWO meanings. Four import the wb bridges at
      ;; 0/1/2(/3) — wasm-buffer-host-module-for (runtime_abi.vs:1170), wasm-buffer-f64-module-for
      ;; (:1239), -f4LegWb (jit_host.vs:5111), -f4LegWbVec (:5145, base 8). The
      ;; FIFTH, wic-module-for-impl (runtime_abi.vs:2860), sets it to mean
      ;; "sibling call -> i32 host-ABI member path, not f64" (its own comment) and
      ;; imports r.box_i32 / r.box_f64 / h.c0 / h.c1 at 0/1/2/3. When the arm fires
      ;; in a wic frame, `(wasm-buffer-put-byte mb K)` lowers to `call 0` = BOX_I32, arity 1
      ;; against an arity-2 call site: arg 0 (the unboxed mb) is orphaned and the
      ;; byte is never written. vs1_node.wasm func[1445] = vs.jit.wasm-builder/wasm-buffer-bytes
      ;; carries exactly that — `local.get 0 / i32.const 16 / i32.add / i32.load`,
      ;; the (aget bs i) call, `call 2240`, `drop` — and func[2240] IS box_i32
      ;; (alloc class-3; store param at block+16). That member VALIDATES and appends
      ;; no bytes. 72 of wasm_builder.vs's 73 bridge-callers and 8 of 8 of this
      ;; file's are absent from that pair (bake #6 S4: "72 body(ies) INVALID in
      ;; isolation"; bake #5: jit_wasm "+8 invalid").
      ;;
      ;; WHAT IS NOT ESTABLISHED, and must not be read into this arm: that the arm
      ;; still fires on the current tip. MEASURED 2026-09-13 under the bake's own
      ;; GENV (byte-identical 7 vars, artifact-seedfree-bake.sh:108): frame-alone cluster
      ;; emits are byte-identical WITH and WITHOUT this conjunct (md5 over i32-add,
      ;; i32-sub, wasm-buffer-bytes), and both spellings emit the CORRECT nested
      ;; u.f2("wasm-buffer-put-byte", mb, u.f2("aget", bs, i)) with mb raw — the uni path,
      ;; not this arm. So on the tip the wb classifier declines these nodes (the
      ;; callee analyzes ns-QUALIFIED, "vs.jit.wasm-builder/wasm-buffer-put-byte", while
      ;; wasm-buffer-bridge-funcidx tests the ns-STRIPPED "wasm-buffer-put-byte"); WHY it
      ;; declines is not yet root-caused, and the three wb suites cannot arbitrate
      ;; it on this box (55 tests, pass 0, "module bytes must be non-null" —
      ;; an environment floor, identical on both spellings).
      ;;
      ;; So this conjunct changes no emitted byte today. It is kept as a guard: wic
      ;; is the ONLY framer setting both flags, the four true wb framers never set
      ;; _uniCall (the sibling-ABI split at :7236 already relies on exactly that),
      ;; so it is byte-identical for them and it makes the wic frame's fall-through
      ;; to the sibling/uni path explicit rather than accidental.
      (and (wasm-buffer-frame mb) (not (uni-flag mb))
           (>= (wasm-buffer-bridge-funcidx node) 0))
      (let [fx (wasm-buffer-bridge-funcidx node)]                   ;; RAW offset (byte 0 / len 1 / patch 2 / f64 3)
        (loop [i 0]
          (when (< i argc)
            (if (and (= fx 3) (= i 1))
              (w5-emit-as mb (call-arg node i) env 0x7c)   ;; f64 bridge's 2nd arg → f64
              (w5-emit-as mb (call-arg node i) env 0x7f))  ;; mb + all byte/len/patch args → i32
            (recur (inc i))))
        ;; Lane WB-vecret: emit the bridge at BASE+offset. The wb-host/f64/cluster
        ;; frames leave _wbBridgeBase unset → base 0 → byte-identical (fixed point).
        ;; The combined coll+bridge frame sets base 8 (bridges follow the 8 coll
        ;; imports), so byte/len/patch lower to call 8/9/10 there.
        (vs.jit.wasm-builder/wasm-buffer-call mb (+ fx (wasm-buffer-bridge-base mb)))
        0x7f)
      :else (w5-emit-call-tail mb node env name cn))))

;; ── w5-emit-call chain link 10/10: the pre-split :else — call_indirect on a fn VALUE, else the
;; cluster sibling call (wic offset-ABI / wb i32 / wmf f64), else uni-call / wext host-call / gap ──
;; (pre-split `:else` line comment: Lane 2-E call_indirect on a funcref value, ELSE the cluster sibling-call)
;; Split 2026-09-17 (wave 9 Act 2, lane D); body text byte-preserved.
(defn w5-emit-call-tail [mb node env name cn]
  (let [argc (ir-call-argc node)]
      (let [iidx (call-indirect-idx mb node)]        ;; ≥0 = sibling/fn-arg table index; -2 = funcref param; -1 = not indirect
        (cond
          (or (>= iidx 0) (= iidx -2))                      ;; the callee is a first-class fn VALUE → call_indirect
          (let [ti (arity-typeidx mb argc)]          ;; the structural (f64^argc)→f64 functype the framer pre-declared
            (if (< ti 0)
              (__vs-w-gap)                                  ;; no functype framed for this arity → JS arm
              (do
                (loop [i 0]                                 ;; args at the uniform f64 ABI (pushed BEFORE the table index)
                  (when (< i argc)
                    (w5-emit-as mb (call-arg node i) env 0x7c)
                    (recur (inc i))))
                (if (>= iidx 0)
                  (vs.jit.wasm-builder/i32-const mb iidx)    ;; fn value = its compile-time table index (sibling / fn-arg)
                  (vs.jit.wasm-builder/local-get mb (call-callee-slot mb node)))  ;; funcref param → its wasm local
                (vs.jit.wasm-builder/wasm-buffer-call-indirect mb ti 0)
                0x7c)))                                     ;; uniform table funcs are (f64^n)→f64
          :else                                             ;; non-intrinsic call: a SIBLING in a multi-func
          (let [fx (-wcfi mb node)]                          ;; cluster (mb._funcEnv) → direct `call <funcidx>` (leg-picked, unit 29)
            (if (>= fx 0)
              ;; THEN (fx≥0): a sibling call. wb-cluster frame → i32 members; else
              ;; the f64 (wmf) cluster ABI. GATED on _wbFrame so the f64 path is
              ;; byte-unchanged.
              (if (wasm-buffer-frame mb)
                ;; ── #30 L-ANALYZER wic cluster — a SIBLING in the OFFSET-ABI uni frame ──
                ;; The wic frame (wic-module-for) marks BOTH _wbFrame AND _uniCall: its
                ;; members are (i32^arity)→i32 where every i32 is a SLAB OFFSET
                ;; (w6-mt-host) — params typed w6-mt-host by wuni-param-env, body
                ;; coerced to w6-mt-host by wic-emit-member. So a sibling call here
                ;; pushes its args AS OFFSETS and its RESULT is an offset (w6-mt-host),
                ;; matching w5-call-mt's uni-frame inference (the (w5-uni-env? env)
                ;; arm → w6-mt-host). The true wb-cluster frame (wasm-buffer-cluster-module-for)
                ;; does NOT set _uniCall — it keeps the raw-i32 byte-writer ABI below.
                ;; WITHOUT this split a wic sibling result was typed 0x7f while inference
                ;; said w6-mt-host → w5-emit-as box_i32'd the returned OFFSET (the nil
                ;; that vs-analyze-literal returns came back as box_i32(nilOff), which
                ;; u.tr reads as the truthy INTEGER nilOff → vs-analyze's (cond lit …)
                ;; mis-took the lit arm and never dispatched the form). MEASURED 2026-06-28.
                (if (uni-flag mb)
                  ;; #30 multi-arity grounding: a sibling that is a MULTI-ARITY
                  ;; member is framed as an arity-DISPATCHER at fx (taking argc +
                  ;; maxArity value params). func-multimax mb fx ≥0 ⇒ such a
                  ;; callee: prepend argc, push the args as offsets, PAD to maxArity
                  ;; (the matched arm reads only its own params), then call fx — the
                  ;; SAME redispatch shape w5-emit-self-call's multi arm uses. A
                  ;; single-arity sibling (multimax = -1) keeps the plain argc-args
                  ;; direct call (byte-identical for the all-single-arity cluster).
                  (let [mm (func-multimax mb fx)]
                    ;; ── P13: SINGLE-ARITY VARIADIC sibling (a `[& rest]` member) with the
                    ;; WRONG arg count → uni-call ──────────────────────────────────────────
                    ;; A `[& rest]` member is framed by wuni as a FIXED (i32^pc)→i32 fn whose
                    ;; declared params ARE the fixed+rest args (params-is-null is false — it is
                    ;; ONE arity). A sibling call whose argc = pc validates (and is what every
                    ;; currently-framing caller emits — kept BYTE-IDENTICAL below). A call with
                    ;; argc ≠ pc cannot: `(vs-hash-map)` (argc 0, pc 1) underflows the functype
                    ;; ("need 1, got 0"); `(vs-vector a b)` (argc 2, pc 1) overflows it
                    ;; ("found 2" at the enclosing fallthru) — the vs-assoc-in/vs-first/vs-mapv/
                    ;; vs-filterv offenders. The rest ABI can't pass a variable arg count as
                    ;; fixed params. The pre-pass marks a variadic member with the sentinel
                    ;; `-100 - pc`; ONLY when argc ≠ pc do we route the call to the universal
                    ;; call_named path (the HOST resolves the member by name and COLLECTS the
                    ;; args into the rest coll — the same execution-correct path a call to an
                    ;; UNRESOLVED variadic already takes). argc = pc, multi-arity (mm ≥ 0), and
                    ;; non-variadic (mm = -1) callees ALL fall through byte-identical.
                    (if (and (<= mm -100) (not (= argc (- (- 0 mm) 100))))
                      (w5-emit-uni-call mb node env)
                      (if (>= mm 0)
                        (do
                          (vs.jit.wasm-builder/i32-const mb argc)        ;; leading argc
                          (loop [i 0]
                            (when (< i argc)
                              (w5-emit-as mb (call-arg node i) env (w6-mt-host))
                              (recur (inc i))))
                          (loop [i argc]
                            (when (< i mm)
                              (vs.jit.wasm-builder/i32-const mb 0)       ;; pad unused params to maxArity
                              (recur (inc i))))
                          (vs.jit.wasm-builder/wasm-buffer-call mb fx)
                          (w6-mt-host))
                        (if (<= mm -100)
                          ;; ── Z1: VARIADIC sibling at argc == pc — PACK the trailing arg ──
                          ;; The pre-Z1 emit passed the FINAL argument RAW into the callee's
                          ;; rest slot (`(vs-conj acc x)` delivered vals = x, not vals = [x]) —
                          ;; proven by binary decode as the root of the mapv/filterv/group-by
                          ;; container band ("vals is not iterable": the JS arms iterate the
                          ;; bare element). Fixed by building the rest coll the callee's
                          ;; contract requires: fixed args 0..pc-2 raw, then a fresh 1-element
                          ;; slab vec (k.vc + k.vj — the vector-literal pair, always-present
                          ;; funcidx 17/18) around the trailing arg. The uni leg (argc ≠ pc,
                          ;; host-collected JS-array rest) is untouched, so member bodies see
                          ;; a JS array (uni) or a slab vec (sibling) — both reps are handled
                          ;; by the Z1 core.vs bodies + the conjSlabArm arm.
                          (do
                            (loop [i 0]                           ;; fixed args 0..pc-2 as offsets
                              (when (< i (- argc 1))
                                (w5-emit-as mb (call-arg node i) env (w6-mt-host))
                                (recur (inc i))))
                            (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-vc))   ;; vec_create() → rest root
                            (w5-emit-as mb (call-arg node (- argc 1)) env (w6-mt-host))
                            (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-vj))   ;; vec_conj_off(root, elem) → packed rest
                            (vs.jit.wasm-builder/wasm-buffer-call mb fx)   ;; direct call, rest slot = a REAL rest coll
                            (w6-mt-host))
                          (do
                            (loop [i 0]                           ;; args AS OFFSETS (the wic member offset-ABI)
                              (when (< i argc)
                                (w5-emit-as mb (call-arg node i) env (w6-mt-host))
                                (recur (inc i))))
                            (vs.jit.wasm-builder/wasm-buffer-call mb fx)   ;; direct call to the sibling's assigned funcidx
                            (w6-mt-host))))))                      ;; wic members return a slab OFFSET
                ;; ── Lane WB-cluster — a SIBLING wasm_builder.vs byte-writer ──
                ;; In a wb-cluster frame (mb._wbFrame) the members are (i32^arity)→i32,
                ;; so args push at i32 and the result is i32 (0x7f). The funcidx the
                ;; integrator assigned (member i → i+3, past the 3 bridges) is direct.
                ;; This is the i32 analog of the f64 wmf cluster path below — same
                ;; `call <funcidx>`, different operand/result type. GATED on _wbFrame
                ;; so the f64 (wmf) cluster path is byte-unchanged.
                (do
                  (loop [i 0]                               ;; args at i32 (the (i32^n)→i32 member ABI)
                    (when (< i argc)
                      (w5-emit-as mb (call-arg node i) env 0x7f)
                      (recur (inc i))))
                  (vs.jit.wasm-builder/wasm-buffer-call mb fx)       ;; direct call to the sibling's assigned funcidx
                  0x7f))                                    ;; wb-cluster funcs are (i32^n)→i32
                (do
                  (loop [i 0]                               ;; args coerced to the uniform f64 cluster ABI
                    (when (< i argc)
                      (w5-emit-as mb (call-arg node i) env 0x7c)
                      (recur (inc i))))
                  (vs.jit.wasm-builder/wasm-buffer-call mb fx)       ;; direct call to the sibling's assigned funcidx
                  0x7c))                                    ;; cluster funcs are (f64^n)→f64
              ;; ELSE (fx<0): uni-call → wext host-call → gap.
              ;; vs-in-vs UNIVERSAL host-call frame: an unresolved-var call (a
              ;; host import __vs-* / a sibling vs-* fn) lowers to the generic
              ;; call_named(nameOff, arg_offs…) ABI when wuni-module-for set
              ;; _uniCall. Else fall through to the wext host-call frame; EVERY
              ;; other frame leaves both flags unset → the original gap.
              (if (uni-flag mb)
                (w5-emit-uni-call mb node env)
                ;; ── wext host-call frame: NO cluster funcEnv here → lower the call to
                ;; a host IMPORT. `=`/`not=` ride the value-equality dispatcher (h.eq);
                ;; every other external callee (host primitive / sibling / core op)
                ;; rides u.d{argc} with its bare name interned, passed last. GATED on the
                ;; host-call ABI, so a non-wext frame keeps the exact prior gap.
                (if (not (host-call-abi mb))
                  (__vs-w-gap)
                  (cond
                    (or (= name "=") (= name "not="))
                    (if (= argc 2)
                      (do (w6-emit-host-operand mb (call-arg node 0) env)
                          (w6-emit-host-operand mb (call-arg node 1) env)
                          (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-eq))
                          (when (= name "not=") (vs.jit.wasm-builder/i32-eqz mb))
                          0x7f)
                      (__vs-w-gap))                            ;; (= a b c …) variadic → JS arm
                    :else
                    (let [noff (callee-off node)       ;; callee bare-name STRING_LEAF offset (-1 = un-internable)
                          hf   (wext-d-funcidx argc)]          ;; Phase 3a: the call-direct slot (-1 = >8 args)
                      (if (or (< noff 0) (< hf 0))
                        (cond
                          ;; W1 >8-arg SPREAD: a STATIC host call wider than u.d8
                          ;; (vs-synth-*-fn's `(__vs-jsArr a0..a11)`) — no fixed-arity
                          ;; dispatcher. In the wxc frame (applyArr-fi≥0) build an args
                          ;; VECTOR (vec_create + conj each, via collBase) and call
                          ;; applyArr(nameOff, vec): the host resolves the name + SPREADS
                          ;; the vector as the call args (value-equal to a fixed u.d{argc},
                          ;; just arity-uncapped). Gated on applyArr-fi≥0, so a plain wext
                          ;; >8-arg call keeps gapping (no args-vector ABI there).
                          ;; U47 (2026-09-21): `str` wider than u.d8 (vs-wit-tokenize's 9-arg parse-error message) — an
                          ;; associative concat folds as nested 2-arg `str` host calls through u.d2 (the w5-emit-uni-str-fold
                          ;; shape), value-identical to one wide call and arity-uncapped; no applyArr import needed.
                          (and (>= noff 0) (= name "str") (> argc 8) (-slab-leg?))   ;; slab leg only: the JS leg keeps its JS arm for this member (byte-identical JS bake)
                          (w5-emit-wext-str-fold mb node env noff 0 argc)
                          ;; L-ZF2 Defect B: a >8-arg js-obj folds pairwise through u.d2 / u.d3 (w5-emit-jsobj-fold), ahead of
                          ;; applyArr — h.Y has no link leg (MEASURED: an 18-arg js-obj root linked through wxc's h.Y and
                          ;; trapped in `LEG!h.Y`); no member of the pair makes a >8-arg js-obj call, so no pair byte moves
                          (and (>= noff 0) (w5-wide-jsobj? node argc))
                          (w5-emit-jsobj-fold mb node env noff (wext-fi-d1) (wext-fi-d2) (wext-fi-d3))
                          (and (>= noff 0) (>= (applyarr-fi mb) 0))
                          (let [cb (coll-base mb)]
                            (vs.jit.wasm-builder/i32-const mb noff)        ;; [nameOff]
                            (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 0))      ;; vec_create → [nameOff, vec]
                            (loop [i 0]
                              (when (< i argc)
                                (w6-emit-host-operand mb (call-arg node i) env)  ;; [nameOff, vec, argOff]
                                (vs.jit.wasm-builder/wasm-buffer-call mb (+ cb 1))  ;; vec_conj_off → [nameOff, vec]
                                (recur (inc i))))
                            (vs.jit.wasm-builder/wasm-buffer-call mb (applyarr-fi mb))   ;; applyArr(nameOff, vec) → off
                            (w6-mt-host))
                          ;; callee is NOT a static symref (noff<0) → a DYNAMIC fn-VALUE
                          ;; callee applied via h.W: the fn value + the 1 arg as offsets.
                          (and (= argc 1) (callee-is-value node))
                          (do (w6-emit-host-operand mb (call-fn-node node) env)
                              (w6-emit-host-operand mb (call-arg node 0) env)
                              (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-applyval1))
                              (w6-mt-host))
                          :else (__vs-w-gap))
                        (do
                          (loop [i 0]                               ;; each operand as a slab offset
                            (when (< i argc)
                              (w6-emit-host-operand mb (call-arg node i) env)
                              (recur (inc i))))
                          (w5-emit-dcall mb noff hf)                ;; Phase 3a: then the fn-name leaf, then d<argc>
                          (w6-mt-host)))))))))))))
              ;; wb-cluster / uni-call / wext host import; else JS arm

;; ── W1 pred-in-test FUSION (w1-eq-bool-arms) ─────────────────────────────────
;; A predicate consumed DIRECTLY by an `if` test skips boxing entirely: the
;; pred arm emits its raw i32 verdict straight into the if (no r.bb box call,
;; no inline-truthiness decode of the boxed offset — the two halves of the
;; r.bb 17,642-crossing class + the +80KB truthiness-bytes clawback). Value-
;; identical by construction: the boxed leg's truthiness decode of a strictly-
;; BOOL offset ≡ (@+0 != BOOL_FALSE CID word) ≡ the raw verdict.
;; Fusible: (a) the heapclass/sentinel pred family — EXACTLY the value-arm's
;; gate (uni flag + idem operand); (b) the eq
;; family (=/not=/__vs-eqStrict, 2-arg) — EXACTLY the value-arms' gates, and
;; for =/not= ONLY the host-routed (string/offset) shape: the inline-i32 and
;; int-literal paths (w3-emit-eq) are already raw + cheaper, so they keep the
;; generic walk byte-identically.
(defn w5-heapclass-test-fusible? [mb test env]
  (and (= (__vs-w-type-key test) 0x4e43414c)
       (= (ir-call-argc test) 1)
       (uni-flag mb)
       (str-idem-arg? (call-arg test 0))
       (let [cn (-wcnm test)]
         (or (= cn "__vs-isCons") (= cn "__vs-isLazySeq")
             (= cn "eof-sentinel?") (= cn "skip-sentinel?") (= cn "splice-marker?")))
       (>= (-wcoff test) 0)))
(defn w5-eq-test-fusible? [mb test env]
  (and (= (__vs-w-type-key test) 0x4e43414c)
       (= (ir-call-argc test) 2)
       (uni-flag mb)
       (>= (w5-eq-arm-fi env) 0)
       (str-idem-arg? (call-arg test 0))
       (str-idem-arg? (call-arg test 1))
       (if (= (-wcnm test) "__vs-eqStrict")
         (>= (-wcoff test) 0)
         (let [nm (call-core-name test)]
           (and (or (= nm "=") (= nm "not="))
                (let [a0 (call-arg test 0) a1 (call-arg test 1)
                      m0 (expr-machine-type a0 env) m1 (expr-machine-type a1 env)]
                  ;; mirror w3-emit-eq's routing: host-routed AND NOT int-literal.
                  (and (not (or (and (= (__vs-w-type-key a0) 0x4e4c4954) (= (ir-lit-kind a0) 0))
                                (and (= (__vs-w-type-key a1) 0x4e4c4954) (= (ir-lit-kind a1) 0))))
                       (or (= m0 -1) (= m1 -1) (= m0 0x7c) (= m1 0x7c)
                           (= (w5-value-mt a0 env) (w6-mt-host))
                           (= (w5-value-mt a1 env) (w6-mt-host))))))))))
(defn w5-eq-test-name-off [test negate]
  (if (= (-wcnm test) "__vs-eqStrict")
    (-wcoff test)
    (if negate (uni-neq-off) (uni-eq-off))))

;; if-test → an i32 truthiness flag (an f64 test is x≠0.0; an i32 compare/bool
;; is already 0/1). NOTE: matches W27-7 — a raw int test treats 0 as false,
;; which diverges from Clojure 0-is-truthy; the corpus tests are compares.
(defn w5-emit-test [mb test env]
  (cond
    ;; W1 pred-in-test fusion (see the header above): raw verdict, no box.
    (w5-heapclass-test-fusible? mb test env)
    (do (w5-emit-heapclass-pred-x mb test env true) :ok)
    ;; ── WALL-7 f-2 (B7 type-name dispatch × W1 eq fusion) ────────────────────
    ;; (= tn "<TypeName>") / (= (__vs-getTypeName x) "<TypeName>") in TEST
    ;; position. The W1 eq fusion below captures this shape (both operands
    ;; str-idem: a local + a string literal) and routes it to the generic
    ;; eq-typekey arm — but the type-key operand is a RAW i32 NODE key (the B7
    ;; read arm lowers __vs-getTypeName to i32.load@+0), so the generic arm's
    ;; host leg compares the raw key against the name STRING → false for EVERY
    ;; dispatch arm. Execution-proven on the committed vs1 (lane
    ;; claude-wall7-gettypename-anode, 2026-07-14): emit-node host-called
    ;; __vs-eqStrict(0x4e4c4954 'NLIT', "IRLiteral") → false ×26 → :else wrote
    ;; "undefined/*unknown IR*/" on BOTH probe legs (all 25 jit.vs getTypeName
    ;; consumers sit in cond/if TEST position, so the value-position fold at
    ;; w5-emit-call never fired post-W1). Route the shape to the B7 type-name
    ;; fold FIRST — i32.eq(type-key, NODE_<NAME>), the same lowering as
    ;; w5-emit-call's value-position arm — whose raw 0/1 verdict is exactly the
    ;; test's i32 (no box; the fusion's crossing win is preserved, natively).
    ;; Gated IDENTICALLY to that arm (host/uni frame + nodes-flat +
    ;; w5-typename-eq?): the fold needs a genuine type-key operand AND a
    ;; node-NAME string literal — __vs-w-node-key-for-lit maps ALL 26
    ;; NODE_SHAPES names; a non-type-name string returns 0 ⇒ this arm never
    ;; fires ⇒ the fusion/generic path is byte-identical. Gate OFF (no
    ;; nodes-flat / other frames) ⇒ byte-identical (fixed-point safe).
    (and (= (__vs-w-type-key test) 0x4e43414c)
         (= (ir-call-argc test) 2)
         (let [nm (call-core-name test)] (or (= nm "=") (= nm "not=")))
         (or (host-abi mb) (host-call-abi mb) (uni-flag mb))
         (w5-typename-eq? test env))
    (do (w5-emit-typename-eq mb test env (= (call-core-name test) "not=")) :ok)
    (w5-eq-test-fusible? mb test env)
    (let [negate (and (not (= (-wcnm test) "__vs-eqStrict"))
                      (= (call-core-name test) "not="))]
      (w5-emit-eq-typekey mb test env negate (w5-eq-test-name-off test negate) true)
      :ok)
    :else (w5-emit-test-generic mb test env)))
(defn w5-emit-test-generic [mb test env]
  (let [tmt (w5-emit-typed mb test env)]
    (cond
      (= tmt 0x7c) (do (vs.jit.wasm-builder/f64-const mb 0.0) (vs.jit.wasm-builder/f64-ne mb))
      ;; an offset (w6-mt-host) is a slab ADDRESS — always non-zero, so it cannot
      ;; double as a raw truthiness flag (a boxed false/nil would test truthy).
      ;; vs-in-vs uni frame — W1 host-cut (w1r): NATIVE truthiness decode, ZERO
      ;; host calls. u.tr's falsy set is exactly {null, undefined, false} after
      ;; fv (jit_host io.u.tr; Clojure 0-is-truthy). On the wasm leg those ride:
      ;;   · off == 0        — the fv nil sentinel               → falsy
      ;;   · the NIL block   — LO CID word 0xEAEAEAEA×2 (eve.vs NIL_VALUE_CID_LO,
      ;;     pinned; toVal(null/undefined) → NIL)                → falsy
      ;;   · the BOOL_FALSE block — LO CID word 0x88888888×2 (BOOL_FALSE_CID_LO,
      ;;     pinned; toVal(false) → canonical BOOL)              → falsy
      ;;   · an out-of-slab HANDLE — null/false/undefined are knc-encodable, so
      ;;     they NEVER ride the handle table; a handle derefs to a live JS
      ;;     object/fn                                           → truthy
      ;;   · every other in-slab block (INT/FLOAT/STRING/FORM/…) → truthy
      ;; (Clojure: 0, "", NaN are all truthy — matching u.tr's explicit check.)
      ;; The LO CID word alone discriminates (the P2a sentinel precedent: no
      ;; shipped value-block CID shares the pinned repeated-byte patterns);
      ;; compared as two i32 halves (the builder has no i64 ops). Scratch local
      ;; = numbox+1 (reserved unconditionally by wuni/wmulti-local-bytes; no new
      ;; mark bridge). An UNMARKED frame (numbox < 0) keeps the u.tr host call.
      ;; MEASURED motive: u.tr ×23,474 / 1179B read = the largest host surface
      ;; after the heapclass-pred cut (.work/w1r/io-count-probe.mjs).
      (or (= tmt (w6-mt-host)) (= tmt (w6-mt-host-f64))) (if (w5-uni-env? env)
                             (if (>= (numbox-scratch mb) 0)
                               (let [ts (+ (numbox-scratch mb) 1)]
                                 (vs.jit.wasm-builder/local-tee mb ts)
                                 (vs.jit.wasm-builder/i32-eqz mb)          ;; off == 0 → falsy
                                 (vs.jit.wasm-builder/if-result-i32 mb)
                                 (vs.jit.wasm-builder/i32-const mb 0)
                                 (vs.jit.wasm-builder/wasm-buffer-else mb)
                                 (vs.jit.wasm-builder/local-get mb ts)
                                 (vs.jit.wasm-builder/memory-size mb)
                                 (vs.jit.wasm-builder/i32-const-int mb 65536)
                                 (vs.jit.wasm-builder/i32-mul mb)
                                 (vs.jit.wasm-builder/i32-ge-u mb)         ;; out-of-slab handle?
                                 (vs.jit.wasm-builder/if-result-i32 mb)
                                 (vs.jit.wasm-builder/i32-const mb 1)      ;; handle → truthy
                                 (vs.jit.wasm-builder/wasm-buffer-else mb)
                                 (vs.jit.wasm-builder/local-get mb ts)     ;; BOOL_FALSE?
                                 (vs.jit.wasm-builder/i32-load mb 2 0)
                                 (vs.jit.wasm-builder/i32-const mb -2004318072)  ;; 0x88888888
                                 (vs.jit.wasm-builder/i32-eq mb)
                                 (vs.jit.wasm-builder/local-get mb ts)
                                 (vs.jit.wasm-builder/i32-load mb 2 4)
                                 (vs.jit.wasm-builder/i32-const mb -2004318072)
                                 (vs.jit.wasm-builder/i32-eq mb)
                                 (vs.jit.wasm-builder/i32-and mb)
                                 (vs.jit.wasm-builder/local-get mb ts)     ;; NIL?
                                 (vs.jit.wasm-builder/i32-load mb 2 0)
                                 (vs.jit.wasm-builder/i32-const mb -353703190)   ;; 0xEAEAEAEA
                                 (vs.jit.wasm-builder/i32-eq mb)
                                 (vs.jit.wasm-builder/local-get mb ts)
                                 (vs.jit.wasm-builder/i32-load mb 2 4)
                                 (vs.jit.wasm-builder/i32-const mb -353703190)
                                 (vs.jit.wasm-builder/i32-eq mb)
                                 (vs.jit.wasm-builder/i32-and mb)
                                 (vs.jit.wasm-builder/i32-or mb)
                                 (vs.jit.wasm-builder/i32-eqz mb)          ;; truthy = !(FALSE | NIL)
                                 (vs.jit.wasm-builder/wasm-buffer-end mb)
                                 (vs.jit.wasm-builder/wasm-buffer-end mb)
                                 :ok)
                               (do (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-tr)) :ok))
                             ;; Under the wext host-call frame, h.T (htruthy) knc-DECODES
                             ;; the offset and returns its Clojure truthiness (nil/false →
                             ;; 0, else 1) — exactly what the JS arm's `if`/`cond` does.
                             (if (host-call-abi mb)
                               (do (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-truthy)) :ok)
                               (__vs-w-gap)))
      :else :ok)))

(defn w5-emit-if-value [mb node env]
  (let [rt (w5-value-mt node env)]
    (w5-emit-test mb (ir-if-test node) env)
    (if (= rt 0x7c) (vs.jit.wasm-builder/if-result-f64 mb) (vs.jit.wasm-builder/if-result-i32 mb))
    (w5-emit-as mb (ir-if-then node) env rt)
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    ;; B13: a ONE-ARMED if in VALUE position has a nil else — emit the nil rep
    ;; (i32/host nil = 0, the same 0-is-nil contract the wic 'u'-flag map-miss
    ;; decode and w5-emit-do-value's empty case ride) instead of dispatching on
    ;; the nil node (type-key 0 → the designed-gap :else; b13-gen6 ring probe:
    ;; w5-emit-if-value → w5-emit-as → w5-emit-typed(nil) → gap). The f64 join
    ;; keeps the gap — 0.0 is NOT nil and the JS arm must serve that shape.
    (let [els (ir-if-else node)]
      (if (nil? els)
        (if (= rt 0x7c)
          (__vs-w-gap)
          (vs.jit.wasm-builder/i32-const mb 0))
        (w5-emit-as mb els env rt)))
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    rt))

(defn w5-emit-do-value [mb node env]
  (let [n (forms-count node)]
    (if (= n 0)
      (do (vs.jit.wasm-builder/i32-const mb 0) 0x7f)       ;; empty do → nil → 0
      (do
        (loop [i 0]
          (when (< i (- n 1))
            (w5-emit-typed mb (forms-nth node i) env)  ;; non-tail: produce…
            (vs.jit.wasm-builder/wasm-buffer-drop mb)                   ;; …and drop (the do drop semantics)
            (recur (inc i))))
        (w5-emit-typed mb (forms-nth node (- n 1)) env)))))   ;; tail value

(defn w5-emit-let-value [mb node env]
  (let [nb (nbinds node)
        e2 (loop [i 0 e env]
             (if (< i nb)
               (let [slot (ir-bind-slot node i) init (bind-init node i)
                     mt   (w5-binding-mt init slot e)]   ;; slot-reuse aware (see w5-binding-mt)
                 (w5-emit-as mb init e mt)
                 (vs.jit.wasm-builder/local-set mb (windex mb slot))   ;; remapped wasm index (= slot in production; slot+1 under wmulti)
                 ;; B7: thread the type-key provenance marker (matches w5-let-env's
                 ;; INFERENCE-side stamp) so the body emission env sees that `tn` is a
                 ;; type-key → the type-name `=` fold fires on (= tn "IRCall"). Additive
                 ;; sentinel pair only; byte-identical for every non-type-key binding.
                 ;; and/or/cond let-temp: a RAW-i32 (0x7f) nilbool binding must box
                 ;; CANONICALLY when later coerced to a host offset (see w5-boolmark).
                 ;; Bool provenance ALSO inherits through an IRLocal ALIAS init
                 ;; (the `and` temp `(let [and__N isVariadic] …)`): without the
                 ;; inherit, the alias loses the mark, its host coercion emits
                 ;; box_i32 (an INT box), and u.tr reads box_i32(0) TRUTHY — the
                 ;; emit-fn double-rest miscompile (`(function(...l0, ...l1)`).
                 (let [e1 (w5-env-put e slot mt)
                       bk (let [d (w5-bool-init-kind init)]
                            (if (> d 0) d (w5-boollocal-kind e init)))
                       e1b (if (and (= mt 0x7f) (> bk 0))
                             (w5-env-put e1 (w5-boolmark slot) bk) e1)]
                   (recur (inc i) (if (w5-typekey-call? init) (w5-env-put e1b (w5-typekey-marker slot) 1) e1b))))
               e))]
    (w5-emit-typed mb (ir-body node) e2)))

(defn w5-loop-slots [node]
  (let [nb (nbinds node)]
    (loop [i 0 v (-vempty)] (if (< i nb) (recur (inc i) (-vconj v (ir-bind-slot node i))) v))))

(defn w5-emit-loop-value [mb node env]
  (let [nb    (nbinds node)
        mts   (w5-loop-mts node env)
        e2    (w5-loop-env node env mts)
        slots (w5-loop-slots node)
        rmt   (let [r (w5-tail-result-mt (ir-body node) e2)] (if (= r -1) 0x7f r))]
    ;; init each loop local: emit init coerced to its FINAL (joined) type, set.
    (loop [i 0 e env]
      (if (< i nb)
        (do (w5-emit-as mb (bind-init node i) e (-vnth mts i))
            (vs.jit.wasm-builder/local-set mb (windex mb (-vnth slots i)))   ;; remapped (slot+1 under wmulti; = slot otherwise)
            (recur (inc i) (w5-env-put e (-vnth slots i) (-vnth mts i))))
        :ok))
    (w5-loop-open mb (w6-valtype rmt))             ;; loop (result rmt) — w6-valtype maps an offset/FLOAT-box rmt → i32 (W3); identity for scalars
    (w5-emit-tail mb (ir-body node) e2 rmt 0 slots)
    (vs.jit.wasm-builder/wasm-buffer-end mb)                ;; falling through ⇒ loop value
    rmt))

;; ── the TAIL-position walk (recur → br; everything else → loop value) ──
(defn w5-emit-tail [mb node env rmt depth slots]
  (let [tn (__vs-w-type-key node)]
    (cond
      (= tn 0x4e524543)
      (w5-emit-recur mb node env depth slots)
      (= tn 0x4e494620)
      (do
        (w5-emit-test mb (ir-if-test node) env)
        (if (= rmt 0x7c) (vs.jit.wasm-builder/if-result-f64 mb) (vs.jit.wasm-builder/if-result-i32 mb))
        (w5-emit-tail mb (ir-if-then node) env rmt (inc depth) slots)   ;; +1: inside the if block
        (vs.jit.wasm-builder/wasm-buffer-else mb)
        (w5-emit-tail mb (ir-if-else node) env rmt (inc depth) slots)
        (vs.jit.wasm-builder/wasm-buffer-end mb) :tail)
      (= tn 0x4e444f20)
      (let [n (forms-count node)]
        (if (= n 0)
          (w5-emit-as mb node env rmt)
          (do
            (loop [i 0]
              (when (< i (- n 1))
                (w5-emit-typed mb (forms-nth node i) env)
                (vs.jit.wasm-builder/wasm-buffer-drop mb) (recur (inc i))))
            (w5-emit-tail mb (forms-nth node (- n 1)) env rmt depth slots))))
      (= tn 0x4e4c4554)
      (let [nb (nbinds node)
            e2 (loop [i 0 e env]
                 (if (< i nb)
                   (let [slot (ir-bind-slot node i) init (bind-init node i)
                         mt   (w5-binding-mt init slot e)]   ;; slot-reuse aware (see w5-binding-mt)
                     (w5-emit-as mb init e mt)
                     (vs.jit.wasm-builder/local-set mb (windex mb slot))   ;; remapped wasm index (= slot in production; slot+1 under wmulti)
                     ;; B7: thread the type-key provenance marker (matches w5-let-env /
                     ;; w5-emit-let-value) so a TAIL-position let-bound `tn` (the emit-node
                     ;; dispatch idiom) folds (= tn "IRCall"). Additive sentinel pair only.
                     ;; and/or/cond let-temp: a RAW-i32 (0x7f) nilbool binding must box
                     ;; CANONICALLY when later coerced to a host offset (see w5-boolmark).
                     ;; Bool provenance also inherits through an IRLocal ALIAS init —
                     ;; see w5-emit-let-value (the emit-fn double-rest miscompile).
                     (let [e1 (w5-env-put e slot mt)
                           bk (let [d (w5-bool-init-kind init)]
                                (if (> d 0) d (w5-boollocal-kind e init)))
                           e1b (if (and (= mt 0x7f) (> bk 0))
                                 (w5-env-put e1 (w5-boolmark slot) bk) e1)]
                       (recur (inc i) (if (w5-typekey-call? init) (w5-env-put e1b (w5-typekey-marker slot) 1) e1b))))
                   e))]
        (w5-emit-tail mb (ir-body node) e2 rmt depth slots))
      :else                                         ;; loop exit: leave the value, fall to `end`
      (do (w5-emit-as mb node env rmt) :tail))))

;; recur: evaluate ALL args (left→right, onto the stack), then local.set in
;; REVERSE (stack is LIFO) so every arg is read at its old value before any
;; local is overwritten — simultaneous update with NO temps — then br to head.
(defn w5-emit-recur [mb node env depth slots]
  (let [argc (ir-call-argc node)]
    (loop [i 0]
      (when (< i argc)
        (w5-emit-as mb (call-arg node i) env (w5-env-get env (-vnth slots i)))
        (recur (inc i))))
    (loop [i (- argc 1)]
      (when (>= i 0)
        (vs.jit.wasm-builder/local-set mb (windex mb (-vnth slots i)))   ;; remapped (slot+1 under wmulti; = slot otherwise)
        (recur (- i 1))))
    (w5-br mb depth)
    :recur))

;; ── dispatch entries (emitNode routes IR types here via the harvest) ──
(defn emit-wat-do [mb node pos]
  (w5-emit-do-value mb node (w5-env-empty)) :emitted)
(defn emit-wat-let [mb node pos]
  (w5-emit-let-value mb node (w5-env-empty)) :emitted)
(defn emit-wat-loop [mb node pos]
  (w5-emit-loop-value mb node (w5-env-empty)) :emitted)
;; DISPOSITION (structural, NOT host-only): recur is a tail-only LOOP BACK-EDGE
;; and DOES emit — a LOOP recur via w5-emit-tail/w5-emit-recur (w5-emit-loop-value),
;; and a FN-LEVEL recur via w4-module-for's loop-wrapped frame. The per-node
;; dispatch gaps because its [mb node pos] signature carries NEITHER the relative
;; br-depth, the loop-var slot vector, NOR the loop result-type the back-edge
;; needs (those are threaded only by the tail walk), and a recur reached in
;; EXPRESSION position has no structured target at all. So this stub is correct:
;; recur emits through its structured entries, never a bare emitNode dispatch.
(defn emit-wat-recur [mb node pos]
  (__vs-w-gap))

;; ══ REGION WHP — handle-table host-object walk (whp lane) ════════════════
;; A SELF-CONTAINED VALUE walk for the analyzer's host-object predicates/builders,
;; framed by runtime_abi.vs/whp-module-for. UNLIKE the control-region typed walk (which threads
;; per-node machine types and gaps on mixed/interop types via w5-coerce — finding
;; #3), every node here produces ONE uniform machine type: an i32 HANDLE (a host-
;; table index). So there is NO coercion, NO machine-type inference, NO w5-value-mt
;; — the walk is type-free. It NEVER calls a w5 arm; the only runtime help is the
;; whp `w.*` import set (the handle ABI). GATED on mb._whpFrame: a production mb
;; (no _whpFrame) never reaches these (the routing only enters whp-module-for, which
;; sets the flag) → no existing module's bytes change (fixed-point safe).
;;
;; The funcidx map MUST match runtime_abi.vs/whp-* AND jit.js _wasmImportObject's
;; `w` block. (Named, not magic numbers, so a re-layout is one edit.)
(defn whp-fi-g  [] 0)    ;; g  prop-get
(defn whp-fi-eq [] 1)    ;; eq equality → handle
(defn whp-fi-tr [] 2)    ;; tr truthiness → raw i32
(defn whp-fi-ls [] 3)    ;; ls string-leaf → handle
(defn whp-fi-li [] 4)    ;; li int-literal → handle
(defn whp-fi-lc [] 5)    ;; lc const-tag → handle
(defn whp-fi-p0 [] 6)    ;; p0 apply 0 args
;; p{n} funcidx = 6 + n (p0=6 … p5=11). The apply-by-name family.
(defn whp-fi-pn [n] (+ 6 n))
(defn whp-fi-nt [] 12)   ;; nt (not h) → handle
;; ── handle-int arithmetic imports (13-18) — the LOOP slice. Each derefs its
;; operand handle(s) HOST-side, computes, wraps the result into a NEW handle.
;; lt/le/gt/ge return a BOOL handle (the loop test feeds tr); ad/sb return an
;; INT handle (counter step). funcidx 13-18; all (i32,i32)→i32 (functype 2).
(defn whp-fi-lt [] 13)   ;; lt(ah,bh) → bool-handle : deref(a) <  deref(b)
(defn whp-fi-le [] 14)   ;; le(ah,bh) → bool-handle : deref(a) <= deref(b)
(defn whp-fi-gt [] 15)   ;; gt(ah,bh) → bool-handle : deref(a) >  deref(b)
(defn whp-fi-ge [] 16)   ;; ge(ah,bh) → bool-handle : deref(a) >= deref(b)
(defn whp-fi-ad [] 17)   ;; ad(ah,bh) → int-handle  : deref(a) +  deref(b)
(defn whp-fi-sb [] 18)   ;; sb(ah,bh) → int-handle  : deref(a) -  deref(b)
;; $entry funcidx = 19 (after the 19 func imports). Kept named so a re-layout
;; is one edit; MUST match runtime_abi.vs whp-module-for AND jit.js's `w` block.

;; whp-emit — leave ONE i32 handle on the stack for `node`. Gaps (→ JS arm) on any
;; shape outside the handle slice; the gap propagates up through whp-module-for and
;; is caught per-form by jit.js, exactly as the weq/whost frames gap.
(defn whp-emit [mb node]
  (let [tn (__vs-w-type-key node)]
    (cond
      ;; ── IRLocal — a param / let-binding slot already holds a handle ──
      (= tn 0x4e4c4f43)
      (let [slot (ir-local-slot node)]
        (if (< slot 0)
          (__vs-w-gap)                                     ;; self-ref slot — not a data handle
          (do (vs.jit.wasm-builder/local-get mb (local-windex mb node)) :ok)))
      ;; ── IRLiteral — wrap the literal into a handle host-side ──
      (= tn 0x4e4c4954)
      (let [k (ir-lit-kind node)]
        (cond
          (or (= k 4) (= k 5))                             ;; string / keyword → interned leaf, ls→handle
          (let [off (-w1istr node)]
            (if (< off 0)
              (__vs-w-gap)
              (do (vs.jit.wasm-builder/i32-const mb off)
                  (vs.jit.wasm-builder/wasm-buffer-call mb (whp-fi-ls)) :ok)))
          (= k 0)                                          ;; int literal (i32 range) → li→handle
          (let [v (ir-lit-int node)]
            (if (and (>= v -2147483648) (<= v 2147483647))
              (do (vs.jit.wasm-builder/i32-const-int mb v)
                  (vs.jit.wasm-builder/wasm-buffer-call mb (whp-fi-li)) :ok)
              (__vs-w-gap)))                               ;; out-of-i32 int → JS arm (no f64 handle wrap)
          (= k 1) (do (vs.jit.wasm-builder/i32-const mb 0) (vs.jit.wasm-builder/wasm-buffer-call mb (whp-fi-lc)) :ok)  ;; nil
          (= k 2) (do (vs.jit.wasm-builder/i32-const mb 1) (vs.jit.wasm-builder/wasm-buffer-call mb (whp-fi-lc)) :ok)  ;; true
          (= k 3) (do (vs.jit.wasm-builder/i32-const mb 2) (vs.jit.wasm-builder/wasm-buffer-call mb (whp-fi-lc)) :ok)  ;; false
          :else   (__vs-w-gap)))                           ;; float/regex/numstr/bigint → JS arm
      ;; ── IRInterop kind=1 (.-prop x) — host prop-get → handle ──
      (= tn 0x4e494e54)
      (if (not (= (ir-interop-kind node) 1))
        (__vs-w-gap)                                       ;; method call (kind 0) — not in this slice
        (let [noff (-w6noff node)]                ;; interned bare prop name (-1 if un-internable)
          (if (< noff 0)
            (__vs-w-gap)
            (do (whp-emit mb (ir-interop-target node)) ;; target handle
                (vs.jit.wasm-builder/i32-const mb noff)
                (vs.jit.wasm-builder/wasm-buffer-call mb (whp-fi-g)) :ok))))
      ;; ── IRIf — handle test via tr→i32, both arms produce handles ──
      (= tn 0x4e494620)
      (do
        (whp-emit mb (ir-if-test node))                ;; test handle
        (vs.jit.wasm-builder/wasm-buffer-call mb (whp-fi-tr))       ;; → raw i32 truthiness (Clojure: not nil/false)
        (vs.jit.wasm-builder/if-result-i32 mb)             ;; both arms leave a handle (i32)
        (whp-emit mb (ir-if-then node))
        (vs.jit.wasm-builder/wasm-buffer-else mb)
        (whp-emit mb (ir-if-else node))
        (vs.jit.wasm-builder/wasm-buffer-end mb) :ok)
      ;; ── IRLet — bind each init handle to its slot, body handle is the value ──
      (= tn 0x4e4c4554)
      (let [nb (nbinds node)]
        (loop [i 0]
          (when (< i nb)
            (whp-emit mb (bind-init node i))
            (vs.jit.wasm-builder/local-set mb (ir-bind-slot node i))
            (recur (inc i))))
        (whp-emit mb (ir-body node)))
      ;; ── IRDo — drop non-tail handles, tail handle is the value ──
      (= tn 0x4e444f20)
      (let [n (forms-count node)]
        (if (= n 0)
          (do (vs.jit.wasm-builder/i32-const mb 0) (vs.jit.wasm-builder/wasm-buffer-call mb (whp-fi-lc)) :ok)  ;; empty do → nil handle
          (do
            (loop [i 0]
              (when (< i (- n 1))
                (whp-emit mb (forms-nth node i))
                (vs.jit.wasm-builder/wasm-buffer-drop mb)
                (recur (inc i))))
            (whp-emit mb (forms-nth node (- n 1))))))
      ;; ── IRLoop — handle-mode loop: init each loop var (handle) into its slot,
      ;; open a `loop (result i32-handle)`, walk the body in TAIL position (recur →
      ;; br back-edge; a non-recur tail leaves the loop-value handle). Mirrors
      ;; w5-emit-loop-value but TYPE-FREE: every value is an i32 handle, so the
      ;; result sig is always 0x7f — NO machine-type inference, NO coercion. The
      ;; loop-var slots are dense after the params (w4-params-dense? gate); slot ==
      ;; wasm local index (no remap on a whp frame), so local-set takes the slot. ──
      (= tn 0x4e4c5020)
      (let [nb    (nbinds node)
            slots (w5-loop-slots node)]
        (loop [i 0]
          (when (< i nb)
            (whp-emit mb (bind-init node i))            ;; init handle
            (vs.jit.wasm-builder/local-set mb (-vnth slots i))
            (recur (inc i))))
        (w5-loop-open mb 0x7f)                                  ;; loop (result i32-handle); br 0 ⇒ restart
        (whp-emit-tail mb (ir-body node) 0 slots)
        (vs.jit.wasm-builder/wasm-buffer-end mb) :ok)                    ;; falling through ⇒ loop value handle
      ;; ── IRRecur — tail-only back-edge; never legal in VALUE position. Reached
      ;; here only via a malformed tree → gap (the structured entry is whp-emit-tail).
      (= tn 0x4e524543)
      (__vs-w-gap)
      ;; ── IRCall — string equality (= / not=), arith (loop slice), apply-by-name ──
      (= tn 0x4e43414c)
      (whp-emit-call mb node)
      :else (__vs-w-gap))))

;; whp-emit-tail — the TAIL-position handle walk (recur → br; everything else →
;; loop-value handle). The handle-mode twin of w5-emit-tail: same loop/br/if-result
;; machinery, but TYPE-FREE — the loop result is ALWAYS an i32 handle (0x7f), so
;; if-result is always i32 and recur never coerces. `depth` is the relative label
;; distance from the recur to the loop head (each enclosing if-block adds 1; a
;; let/do is not a block ⇒ no +1); `slots` is the loop-var slot vector.
(defn whp-emit-tail [mb node depth slots]
  (let [tn (__vs-w-type-key node)]
    (cond
      (= tn 0x4e524543)
      (whp-emit-recur mb node depth slots)
      (= tn 0x4e494620)
      (do
        (whp-emit mb (ir-if-test node))                    ;; test handle
        (vs.jit.wasm-builder/wasm-buffer-call mb (whp-fi-tr))           ;; → raw i32 truthiness
        (vs.jit.wasm-builder/if-result-i32 mb)                 ;; both arms leave a handle (i32)
        (whp-emit-tail mb (ir-if-then node) (inc depth) slots)  ;; +1: inside the if block
        (vs.jit.wasm-builder/wasm-buffer-else mb)
        (whp-emit-tail mb (ir-if-else node) (inc depth) slots)
        (vs.jit.wasm-builder/wasm-buffer-end mb) :tail)
      (= tn 0x4e444f20)
      (let [n (forms-count node)]
        (if (= n 0)
          (whp-emit mb node)                                   ;; empty do → nil handle (loop value)
          (do
            (loop [i 0]
              (when (< i (- n 1))
                (whp-emit mb (forms-nth node i))       ;; non-tail: produce…
                (vs.jit.wasm-builder/wasm-buffer-drop mb)               ;; …and drop
                (recur (inc i))))
            (whp-emit-tail mb (forms-nth node (- n 1)) depth slots))))
      (= tn 0x4e4c4554)
      (do
        (let [nb (nbinds node)]
          (loop [i 0]
            (when (< i nb)
              (whp-emit mb (bind-init node i))         ;; init handle
              (vs.jit.wasm-builder/local-set mb (ir-bind-slot node i))
              (recur (inc i)))))
        (whp-emit-tail mb (ir-body node) depth slots))
      :else                                                    ;; loop exit: leave the value handle, fall to `end`
      (do (whp-emit mb node) :tail))))

;; whp-emit-recur — evaluate ALL recur args (handles, left→right onto the stack),
;; then local.set in REVERSE (stack is LIFO) so every arg is read at its OLD value
;; before any loop local is overwritten (simultaneous update, no temps), then br to
;; the head. Handle-mode twin of w5-emit-recur: NO per-slot type coercion (all i32).
(defn whp-emit-recur [mb node depth slots]
  (let [argc (ir-call-argc node)]
    (loop [i 0]
      (when (< i argc)
        (whp-emit mb (call-arg node i))                 ;; new value handle
        (recur (inc i))))
    (loop [i (- argc 1)]
      (when (>= i 0)
        (vs.jit.wasm-builder/local-set mb (-vnth slots i))
        (recur (- i 1))))
    (w5-br mb depth)
    :recur))

;; whp-arith2 — a binary handle-int op: emit both operand handles, call the import
;; (deref-compute-wrap). fi is the arith funcidx (lt/le/gt/ge/ad/sb).
(defn whp-arith2 [mb node fi]
  (whp-emit mb (call-arg node 0))
  (whp-emit mb (call-arg node 1))
  (vs.jit.wasm-builder/wasm-buffer-call mb fi) :ok)
;; whp-step1 — (inc x)/(dec x): emit x (handle), push a literal-1 HANDLE (via li),
;; then ad/sb. The 1 rides the SAME li import int literals use, so the operand the
;; arith import derefs is a real int handle (not a raw i32).
(defn whp-step1 [mb node fi]
  (whp-emit mb (call-arg node 0))
  (vs.jit.wasm-builder/i32-const mb 1)
  (vs.jit.wasm-builder/wasm-buffer-call mb (whp-fi-li))
  (vs.jit.wasm-builder/wasm-buffer-call mb fi) :ok)

;; whp-emit-call — the two call shapes the handle slice serves:
;;   (= a b)/(not= a b) → eq import (handle of a bool). not= can't invert a handle
;;     in-module (the negation must wrap a NEW bool host-side), so not= GAPS for now
;;     (named follow-up: an `ne` import). = is the corpus's dominant predicate.
;;   (__vs-foo a0 … a{argc-1}) argc<=5 → p{argc}(nameLeaf, argh…). The bare callee
;;     name is interned to a leaf the host munges + dispatches on the live runtime.
;;     Any OTHER callee (core ops, non-__vs sym, indirect) gaps to the JS arm.
(defn whp-emit-call [mb node]
  (let [name (call-core-name node)                      ;; CORE name ("" if not a core sym)
        argc (ir-call-argc node)]
    (cond
      (and (= name "=") (= argc 2))
      (do (whp-emit mb (call-arg node 0))
          (whp-emit mb (call-arg node 1))
          (vs.jit.wasm-builder/wasm-buffer-call mb (whp-fi-eq)) :ok)
      (and (= name "not=") (= argc 2))
      (__vs-w-gap)                                         ;; in-module handle negation needs an `ne` import
      (and (= name "not") (= argc 1))                      ;; (not x) → nt import (wrap !truthy)
      (do (whp-emit mb (call-arg node 0))
          (vs.jit.wasm-builder/wasm-buffer-call mb (whp-fi-nt)) :ok)
      ;; ── handle-int arithmetic (the LOOP slice): emit operand handle(s), call the
      ;; deref-compute-wrap import. compares (< <= > >=) → bool-handle (feeds tr);
      ;; +/- (2-arg) → int-handle; inc/dec → +/- against a li(1) handle. Operands
      ;; are themselves handles (a counter local, a literal, or an (.-x) length). ──
      (and (= name "<") (= argc 2))  (whp-arith2 mb node (whp-fi-lt))
      (and (= name "<=") (= argc 2)) (whp-arith2 mb node (whp-fi-le))
      (and (= name ">") (= argc 2))  (whp-arith2 mb node (whp-fi-gt))
      (and (= name ">=") (= argc 2)) (whp-arith2 mb node (whp-fi-ge))
      (and (= name "+") (= argc 2))  (whp-arith2 mb node (whp-fi-ad))
      (and (= name "-") (= argc 2))  (whp-arith2 mb node (whp-fi-sb))
      (and (= name "inc") (= argc 1)) (whp-step1 mb node (whp-fi-ad))  ;; (inc x) = x + 1
      (and (= name "dec") (= argc 1)) (whp-step1 mb node (whp-fi-sb))  ;; (dec x) = x - 1
      :else
      (let [leaf (whp-call-leaf node)]              ;; bare __vs-* callee name → interned leaf (-1 otherwise)
        (if (or (< leaf 0) (> argc 5))
          (__vs-w-gap)
          (do
            (vs.jit.wasm-builder/i32-const mb leaf)        ;; nameLeaf FIRST (p{n} arg 0)
            (loop [i 0]
              (when (< i argc)
                (whp-emit mb (call-arg node i))
                (recur (inc i))))
            (vs.jit.wasm-builder/wasm-buffer-call mb (whp-fi-pn argc)) :ok))))))

;; ── whp body classification + local count (consumed by runtime_abi.vs) ────────
;; whp-body-native? — does the WHOLE body lower under the handle walk? A bounded
;; structural scan mirroring whp-emit's accepted shapes; a single un-handleable
;; node makes it false → whp-module-for gaps (so emission never half-builds then
;; traps mid-body — the validate-or-gap posture). Conservative: unknown → false.
(defn whp-node-native? [node]
  (let [tn (__vs-w-type-key node)]
    (cond
      (= tn 0x4e4c4f43)   (>= (ir-local-slot node) 0)
      (= tn 0x4e4c4954) (let [k (ir-lit-kind node)]
                           (or (= k 1) (= k 2) (= k 3) (= k 4) (= k 5)
                               (and (= k 0) (let [v (ir-lit-int node)]
                                              (and (>= v -2147483648) (<= v 2147483647))))))
      (= tn 0x4e494e54)  (and (= (ir-interop-kind node) 1)
                               (>= (-w6noff node) 0)
                               (whp-node-native? (ir-interop-target node)))
      (= tn 0x4e494620)       (and (whp-node-native? (ir-if-test node))
                               (whp-node-native? (ir-if-then node))
                               (whp-node-native? (ir-if-else node)))
      (= tn 0x4e4c4554)      (let [nb (nbinds node)]
                            (and (loop [i 0]
                                   (if (< i nb)
                                     (if (whp-node-native? (bind-init node i)) (recur (inc i)) false)
                                     true))
                                 (whp-node-native? (ir-body node))))
      (= tn 0x4e444f20)       (let [n (forms-count node)]
                            (loop [i 0]
                              (if (< i n)
                                (if (whp-node-native? (forms-nth node i)) (recur (inc i)) false)
                                true)))
      ;; IRLoop — every binding init AND the body must be handle-native. The body
      ;; is scanned the SAME way (recurs inside it route to the IRRecur arm), so a
      ;; recur with a non-handle arg makes the loop gap as a whole (validate-or-gap).
      (= tn 0x4e4c5020)     (let [nb (nbinds node)]
                            (and (loop [i 0]
                                   (if (< i nb)
                                     (if (whp-node-native? (bind-init node i)) (recur (inc i)) false)
                                     true))
                                 (whp-node-native? (ir-body node))))
      ;; IRRecur — each arg must be handle-native (the back-edge sets each loop slot
      ;; from an arg handle). Reached via the loop-body scan; classification is
      ;; structural (the emit-side tail walk owns the actual back-edge).
      (= tn 0x4e524543)    (let [argc (ir-call-argc node)]
                            (loop [i 0]
                              (if (< i argc)
                                (if (whp-node-native? (call-arg node i)) (recur (inc i)) false)
                                true)))
      (= tn 0x4e43414c)     (whp-call-native? node)
      :else false)))
;; whp-arith2-native? — both operands of a binary handle-int op handle-native.
(defn whp-arith2-native? [node]
  (and (whp-node-native? (call-arg node 0)) (whp-node-native? (call-arg node 1))))
(defn whp-call-native? [node]
  (let [name (call-core-name node) argc (ir-call-argc node)]
    (cond
      (and (= name "=") (= argc 2))
      (and (whp-node-native? (call-arg node 0)) (whp-node-native? (call-arg node 1)))
      (and (= name "not=") (= argc 2)) false               ;; gap (no in-module handle negation yet)
      (and (= name "not") (= argc 1)) (whp-node-native? (call-arg node 0))
      ;; handle-int arithmetic (the loop slice) — operands must be handle-native.
      (and (= name "<") (= argc 2))  (whp-arith2-native? node)
      (and (= name "<=") (= argc 2)) (whp-arith2-native? node)
      (and (= name ">") (= argc 2))  (whp-arith2-native? node)
      (and (= name ">=") (= argc 2)) (whp-arith2-native? node)
      (and (= name "+") (= argc 2))  (whp-arith2-native? node)
      (and (= name "-") (= argc 2))  (whp-arith2-native? node)
      (and (= name "inc") (= argc 1)) (whp-node-native? (call-arg node 0))
      (and (= name "dec") (= argc 1)) (whp-node-native? (call-arg node 0))
      :else
      (and (>= (whp-call-leaf node) 0) (<= argc 5)
           (loop [i 0]
             (if (< i argc)
               (if (whp-node-native? (call-arg node i)) (recur (inc i)) false)
               true))))))
(defn whp-body-native? [fn] (whp-node-native? (ir-body fn)))

;; whp-arith-call? — does this IRCall lower to a handle-int arith import (the
;; ad/sb/lt/le/gt/ge funcidx 13-18 family)? Matches whp-emit-call's arith arms.
(defn whp-arith-call? [node]
  (let [name (call-core-name node) argc (ir-call-argc node)]
    (or (and (= argc 2) (or (= name "<") (= name "<=") (= name ">") (= name ">=")
                            (= name "+") (= name "-")))
        (and (= argc 1) (or (= name "inc") (= name "dec"))))))

;; whp-node-uses-arith? — does ANY node in this subtree need an arith import? An
;; IRLoop ALWAYS does (its loop var counter steps via ad/sb in practice, but more
;; to the point loops are the slice these imports were added for; counting them in
;; keeps the predicate's intent legible) OR an arith IRCall, OR a child that does.
;; The scan covers exactly whp-emit's recursion shapes (a NON-arith body returns
;; false → the frame emits the ORIGINAL 13-import section, byte-identical to before
;; the loop slice landed → the verified leaf fns' bytes do not change).
(defn whp-node-uses-arith? [node]
  (let [tn (__vs-w-type-key node)]
    (cond
      (= tn 0x4e4c5020)    true
      (= tn 0x4e524543)   (let [argc (ir-call-argc node)]
                           (loop [i 0] (if (< i argc)
                                         (if (whp-node-uses-arith? (call-arg node i)) true (recur (inc i)))
                                         false)))
      (= tn 0x4e43414c)    (if (whp-arith-call? node) true
                           (let [argc (ir-call-argc node)]
                             (loop [i 0] (if (< i argc)
                                           (if (whp-node-uses-arith? (call-arg node i)) true (recur (inc i)))
                                           false))))
      (= tn 0x4e494620)      (or (whp-node-uses-arith? (ir-if-test node))
                             (whp-node-uses-arith? (ir-if-then node))
                             (whp-node-uses-arith? (ir-if-else node)))
      (= tn 0x4e4c4554)     (let [nb (nbinds node)]
                           (if (loop [i 0] (if (< i nb)
                                             (if (whp-node-uses-arith? (bind-init node i)) true (recur (inc i)))
                                             false))
                             true
                             (whp-node-uses-arith? (ir-body node))))
      (= tn 0x4e444f20)      (let [n (forms-count node)]
                           (loop [i 0] (if (< i n)
                                         (if (whp-node-uses-arith? (forms-nth node i)) true (recur (inc i)))
                                         false)))
      (= tn 0x4e494e54) (whp-node-uses-arith? (ir-interop-target node))
      :else false)))
(defn whp-body-needs-arith? [fn] (whp-node-uses-arith? (ir-body fn)))

;; whp-body-local-count — # of i32 body locals to declare past the params (the
;; let/loop binding slots; all i32 handles). Reuses w5-collect-pairs to find the
;; max binding slot; nloc = maxslot - arity + 1, or 0 when the body has no bindings.
;; Slots are dense after the params (w4-params-dense? gate + analyzer slot order).
(defn whp-body-local-count [fn]
  (let [arity (param-count fn)
        pairs (w5-collect-pairs (ir-body fn) (w5-env-empty) (-vempty))
        np    (-vcount pairs)]
    (if (= np 0)
      0
      (let [maxslot (loop [i 0 m (- arity 1)]
                      (if (< i np)
                        (recur (inc i) (let [s (-vnth (-vnth pairs i) 0)] (if (> s m) s m)))
                        m))]
        (- (+ maxslot 1) arity)))))

;; ══ REGION host — errors & host (W27-6) ══════════════════════════════
;; emit-wat-throw / -try / -catch (errors) + emit-wat-new / -interop /
;; -js-await / -js-star (host bridge). APPEND-ONLY past this header.
;;
;; Q4 IS BINDING (design §9 Q4, probe test/v_jit_wasm_q4_eh_probe.mjs):
;; RESULT-TAGGED UNWINDING, never the wasm EH proposal — wasmtime REJECTS
;; the id-13 tag section by default. NOTHING in this region emits a tag
;; section; the lowering is base wasm (local / drop / unreachable) that
;; validates on every target.
;;
;; THE CONVENTION (defined once below as host-region substrate; documented in the
;; design doc §4 amendment, integrator-reviewed at merge). An erring
;; expression yields a TAGGED RESULT. The full (slice-2+) form:
;;   * error block — reuse the kernel's EXISTING `error` serial tag (the
;;     one _decodeSerialAt already decodes, runtime.js:820): a slab block
;;     [16B TAG_ERROR CID][i32 thrown-value-block-off]. No new gadget.
;;   * sentinel — the uniform-i32 result's HIGH BIT (w6-error-tag-bit,
;;     0x80000000) is the error flag. A normal result is a slab offset
;;     (< 2^31) or a raw scalar; an error result is (errblock-off | bit).
;;     "is-error" = (i32.and r bit); "unwrap" = (i32.and r 0x7fffffff) —
;;     one mask, the cheap check-and-branch the brief asks for.
;;   * propagation — a callee returns the uniform-i32; each call site
;;     checks the tag and re-returns on error: result-tagged unwinding
;;     THROUGH call_indirect (the §4b uniform-i32 result). try is the only
;;     CATCH: mask-test → branch → unwrap+bind+catch / else passthrough.
;;   * finally — a single block+br epilogue both paths flow through (with
;;     the static fold below it degenerates to a sequential drop'd tail).
;;
;; WHAT SHIPS HOSTLESSLY (this lane, no slab, both executors) — the
;; STATICALLY-RESOLVED specialization, where the tag check folds to a
;; compile-time constant so NO runtime tag / slab block is needed:
;;   * unconditional direct throw, caught → the throw+immediate-catch
;;     degenerates to (let [e <thrown>] <catch>): bind the thrown scalar,
;;     run the catch. VALUE parity.
;;   * uncaught throw (IRThrow root, or a throwing body with only finally)
;;     → `unreachable`. The form traps; BOTH-THROW parity vs the JS arm
;;     (the thrown value is unobservable absent a handler — carrying it is
;;     the slab path above).
;;   * non-throwing body → just the body (the catch is dead → omitted).
;;   * nested try → composition (each try resolves its own throw).
;;   Reached through w6-module-for (the sole real entry) — the gate drives
;;   it directly and the integrator routes _emitWasmModuleBytes →
;;   w6-module-for for IRTry/IRThrow roots (deliverable, see the report),
;;   exactly as W27-4's w4-module-for native-fn slice.
;;
;; WHAT GAPS (reported, never worked around — the tag convention is the
;; documented unblock target for each):
;;   * the RUNTIME check-and-branch (a conditional / nested-control throw
;;     inside a try body) — needs block+br with the catch-block depth
;;     threaded into the control-region walk (control-region-OWNED, not this lane), OR the
;;     slab tag. → __vs-w-gap (case 4 below).
;;   * a non-scalar thrown value — needs the slab error block (box the
;;     value) → GAP-W1 (env.memory + kernel alloc imports, the
;;     wasmtime-acceptance lane). w5-emit-as gaps on it naturally.
;;   * throw ACROSS a fn boundary — the tag must ride call_indirect; W27-4
;;     shipped the native slice with ZERO table registrations, so there is
;;     no in-module call to propagate through. COORDINATED with W27-4: the
;;     convention can't carry it yet → REPORTED, not hacked (brief).
;;   * catch type-dispatch on the exception class — IRCatch carries only a
;;     bindSlot (NO class; the JS arm itself emits ONLY catches[0] as a
;;     catch-all, jit.vs:1356), and a class object is slab-resident →
;;     GAP-W1. Parity rides the JS arm's first-catch-only behaviour.
;;   * host bridge — new / interop / js-await / js* ALL need the host (the
;;     JS runtime, the slab, $ns). Interop by definition needs the host;
;;     hostless interop is not a thing this wave → the boundary list.

;; ── host-region builder-substrate (composed from public wb-*; wasm_builder.vs is
;; W-SUB-owned per the §7 matrix, so — exactly like the control region's w5-loop-open /
;; w5-br — these compose here from the PUBLIC primitives and are REPORTED
;; for promotion into wasm_builder.vs alongside if/else/end). The sentinel
;; helpers are the slice-2+ runtime-path substrate, shipped ahead of use
;; (the builder's own "PER-TYPE FROM DAY ONE" style — local-tee / wasm-buffer-call /
;; i32-trunc-f64-s ship unused too). ──
(defn w6-unreachable [mb]                          ;; `unreachable` (0x00): trap
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00) :ok)
(defn w6-error-tag-bit [] -2147483648)             ;; 0x80000000 as a signed i32
(defn w6-tag-error [mb]                            ;; OR the error bit into a result
  (vs.jit.wasm-builder/i32-const mb (w6-error-tag-bit))
  (vs.jit.wasm-builder/i32-or mb) :ok)
(defn w6-is-error [mb]                              ;; result → i32 0/1 (tag test)
  (vs.jit.wasm-builder/i32-const mb (w6-error-tag-bit))
  (vs.jit.wasm-builder/i32-and mb) :ok)
(defn w6-untag [mb]                                 ;; strip the tag → error-block off
  (vs.jit.wasm-builder/i32-const mb 2147483647)    ;; 0x7fffffff
  (vs.jit.wasm-builder/i32-and mb) :ok)

(declare w6-emit-try-value w6-emit-try-value-i32 w6-emit-value w6-value-mt
         w6-collect-pairs w6-tail-throw-expr w6-no-throw? w6-emit-finally
         w6-local-bytes w6-module-for)

;; ── emit-wat-throw / -try / -catch (per-node dispatch) → GAP ─────────
;; The correct EH lowering needs the w6-module-for frame (the catch-binding
;; local is declared in the code section BEFORE the body — a bare per-node
;; dispatch cannot add it) or, for a throw, the enclosing-try context the
;; w6 walk owns. So these gap in per-node dispatch exactly as emit-wat-fn /
;; emit-wat-recur do (the real entry is w6-module-for); the JS arm
;; evaluates each value-correctly under the per-form fallback.
(defn emit-wat-throw [mb node pos] (__vs-w-gap))   ;; reached uncaught → w6-module-for traps it
(defn emit-wat-try   [mb node pos] (__vs-w-gap))   ;; real entry = w6-module-for
(defn emit-wat-catch [mb node pos] (__vs-w-gap))   ;; a catch is only meaningful inside a try

;; ── emit-wat-new / -interop (per-node dispatch) → GAP; real entry = the
;;    VALUE walk (w5-emit-typed IRInterop/IRNew arms) under an IMPORT-BEARING
;;    host-ABI frame (whost-module-for, runtime_abi.vs) ────────────────────
;; Lane 2-D un-gapped the host boundary for the EMITTABLE subset. An interop /
;; new no longer reaches `(__vs-w-gap)` blindly: w5-emit-typed lowers it to a
;; `host/*` import call over the slab (the host-interop ABI below), the SAME
;; import-bearing posture cfn-module-for uses for kernel-served ops. The
;; per-node dispatch entries below STILL gap — like emit-wat-fn / emit-wat-recur,
;; they carry neither the host-ABI frame flag nor the value-position env the
;; lowering needs; the real entry is w5-emit-typed + whost-module-for (driven by
;; _emitWasmDefBundle's host-fn path / the _whostModuleBytesForTest seam). A
;; root-position or collections/calls-region child interop has no host frame, so it correctly gaps.
;;   * js-await — `(await x)` needs the JS async runtime. → genuine host-only gap.
;;   * js*      — raw JS template substitution — JS source, no wasm. → host-only gap.
(defn emit-wat-new       [mb node pos] (__vs-w-gap))   ;; real entry = w5-emit-typed IRNew arm under whost-module-for
(defn emit-wat-interop   [mb node pos] (__vs-w-gap))   ;; real entry = w5-emit-typed IRInterop arm under whost-module-for
(defn emit-wat-js-await  [mb node pos] (__vs-w-gap))   ;; DISPOSITION host-only: (await x) needs the JS async runtime — no wasm lowering
(defn emit-wat-js-star   [mb node pos] (__vs-w-gap))   ;; DISPOSITION host-only: js* is raw JS source substitution — JS text, not wasm

;; ══ REGION host — host-interop ABI (Lane 2-D) ════════════════════════════
;; The import-bearing lowering for IRInterop (`(.m x args)` method call, `(.-p x)`
;; property get) and IRNew (`(new T args)`). Sibling to the kernel-served core-op
;; ABI (slice-kernel-calls): same shared env.memory slab + the runtime.wasm boxers, PLUS a
;; small `host/*` import family the embedder provides. Values cross the wasm
;; boundary as SLAB VALUE-BLOCK OFFSETS (i32) — the knc round-trippable vocabulary
;; (nil / bool / int / string / collection); the host import knc.fromVal's its
;; operands, performs the real JS interop, and knc.toVal's the result back to an
;; offset. jit.js decodes the returned offset (the same boundary collections ride).
;;
;; THE OFFSET MACHINE-TYPE (w6-mt-host). w5-emit-typed produces 0x7f (raw i32),
;; 0x7c (raw f64), and now w6-mt-host = an i32 that is a SLAB OFFSET, not a raw
;; scalar. It is NEVER written as a wasm valtype (it IS i32 in the module); it is
;; a SEMANTIC tag carried in the control-region env / return-byte space so the walk gaps an
;; offset used where a raw scalar is needed (w5-coerce's `:else` rejects
;; w6-mt-host→0x7f / →0x7c, falling to the JS arm) and boxes a raw scalar used
;; where an offset is needed (w6-emit-host-operand). 0xF0 is outside the wasm
;; type space (valtypes 0x7c-0x7f, reftypes 0x6f-0x70) so it can never collide.
(defn w6-mt-host [] 0xF0)

;; W3 — THE FLOAT-BOX OFFSET MACHINE-TYPE (w6-mt-host-f64). A w6-mt-host offset
;; whose slab block is specifically a FLOAT64 box (runtime_box_f64: a FLOAT64-CID
;; header + an f64 payload @off+16), NOT an INT32 box. Same as w6-mt-host it is an
;; i32 at the wasm level (a slab address → w6-valtype maps it to 0x7f); it is a
;; SEMANTIC tag in the control-region env / return-byte space that tells the coercion how to
;; DECODE the block: read the f64 payload (f64.load @off+16), NEVER the i32 payload
;; (i32.load), because a small whole number's f64 bit pattern has all-zero low 32
;; bits — runtime_unbox_i32(runtime_box_f64(k)) == 0 for every k (verified). It
;; arises when a loop-carried counter MIXES an offset init/feed with an `(+ i 1)`
;; f64 feed (w5-join-skip): the var is NORMALIZED to a single FLOAT box so every
;; read decodes via f64.load and is value-exact, never the bit-cast the prior
;; agent diagnosed. 0xF1 is outside the wasm type space (0x7c-0x7f / 0x6f-0x70)
;; and distinct from w6-mt-host (0xF0) so it never collides.
(defn w6-mt-host-f64 [] 0xF1)

;; THE FROZEN host-ABI funcidx MAP — MUST match the import order in
;; runtime_abi.vs whost-module-for (the integrator wires the importObject field
;; names h.c0/c1/c2/g/n0/n1/n2 + r.bi/bf in _wasmImportObject):
;;   funcidx 0  r.bi  box_i32  (i32)→i32              raw int  → slab offset
;;   funcidx 1  r.bf  box_f64  (f64)→i32              raw f64  → slab offset
;;   funcidx 2  h.c0  ic0 (i32,i32)→i32               (.m t)            : t[m]()
;;   funcidx 3  h.c1  ic1 (i32,i32,i32)→i32           (.m t a0)         : t[m](a0)
;;   funcidx 4  h.c2  ic2 (i32,i32,i32,i32)→i32       (.m t a0 a1)      : t[m](a0,a1)
;;   funcidx 5  h.g   ig  (i32,i32)→i32               (.-p t)           : t[p]
;;   funcidx 6  h.n0  in0 (i32)→i32                   (new C)           : new C()
;;   funcidx 7  h.n1  in1 (i32,i32)→i32               (new C a0)        : new C(a0)
;;   funcidx 8  h.n2  in2 (i32,i32,i32)→i32           (new C a0 a1)     : new C(a0,a1)
;;   funcidx 9  $entry  (i32^arity)→i32  (AFTER 9 imports; params are slab offsets)
(defn wh-fi-box-i32 [] 0)
(defn wh-fi-box-f64 [] 1)
(defn wh-fi-ic0 [] 2)
(defn wh-fi-ic1 [] 3)
(defn wh-fi-ic2 [] 4)
(defn wh-fi-ig  [] 5)
(defn wh-fi-in0 [] 6)
(defn wh-fi-in1 [] 7)
(defn wh-fi-in2 [] 8)

;; ── REGION host (wext) — the GENERAL host-CALL ABI (wext-module-for) ──────
;; whost serves a SINGLE interop / new expression body. wext extends the SAME
;; host frame with four call-direct imports + a value-equality import,
;; so a fn body that MIXES control flow (let/loop/cond/if/do) with EXTERNAL calls
;; (the `__vs-*` host primitives, sibling fns, the kernel core ops) AND interop
;; AND string/keyword literals lowers end-to-end. Each external callee's bare
;; symbol NAME is interned to a STRING_LEAF (the SAME mechanism the interop
;; method name rides) and passed LAST; THE LINK resolves each call site once
;; (docs/kernel-abi-surface.md §5.3a). funcidxs 9-13 EXTEND the frozen whost 0-8
;; (so the interop arm's wh-fi-* still point at 2-8).
;;   funcidx 9   u.d0 (i32)→i32                     (f)        : name
;;   funcidx 10  u.d1 (i32,i32)→i32                 (f a0)     : a0, name
;;   funcidx 11  u.d2 (i32,i32,i32)→i32             (f a0 a1)  : a0 a1, name
;;   funcidx 12  u.d3 (i32,i32,i32,i32)→i32         (f a0 a1 a2)
;;   funcidx 13  h.E  heq (i32,i32)→i32             (= a b)    : value-equal → 0/1
(defn wext-fi-eq  [] 13)
(defn wext-fi-truthy [] 14)   ;; h.T : (off)→i32  — knc-decode → Clojure truthiness (0/1)
(defn wext-fi-unbox  [] 15)   ;; r.u : (off)→i32  — runtime_unbox_i32 (a boxed-INT host result → raw i32)
;; W6 canonical nil/bool box — funcidx 23/24, imported (by wext-module-for) ONLY
;; when the body has a nil/bool value; w5-canon-box calls these only under the
;; boolbox frame, so the funcidxs are always valid when emitted.
(defn wext-fi-box-nil  [] 23) ;; r.bn : (i32)→off — canonical NIL (ignores arg, consumes the raw 0)
(defn wext-fi-box-bool [] 24) ;; r.bb : (i32 0|1)→off — canonical BOOL_FALSE/TRUE
(defn wext-fi-getvar [] 21)   ;; h.V : (nameOff)→off — fetch a $ns var value by interned name
(defn wext-fi-applyval1 [] 22) ;; h.W : (fnOff,argOff)→off — apply a dynamic fn VALUE to 1 arg

;; the wext frame's call-direct slots u.d0-8: 9-12, then 16-20 — after unbox, BEFORE $entry (21) — whose wider
;; functypes T6..T10 (5..9 i32 params) carry the reader/scope spine's calls of up to 8 args (e.g. `(str a b c d)`,
;; `(__vs-addGitDepRepo ctx ns alias refers sha tag branch …)`); and the slot for an argc (0..8), -1 past 8
(defn wext-fi-d0 [] 9)
(defn wext-fi-d1 [] 10)
(defn wext-fi-d2 [] 11)
(defn wext-fi-d3 [] 12)
(defn wext-fi-d4 [] 16)
(defn wext-fi-d5 [] 17)
(defn wext-fi-d6 [] 18)
(defn wext-fi-d7 [] 19)
(defn wext-fi-d8 [] 20)
(defn wext-d-funcidx [argc]
  (cond (= argc 0) (wext-fi-d0) (= argc 1) (wext-fi-d1)
        (= argc 2) (wext-fi-d2) (= argc 3) (wext-fi-d3)
        (= argc 4) (wext-fi-d4) (= argc 5) (wext-fi-d5)
        (= argc 6) (wext-fi-d6) (= argc 7) (wext-fi-d7)
        (= argc 8) (wext-fi-d8) :else -1))

;; the env-sentinel key marking "this body is emitted under the wext host-call
;; frame" — a slot no real local uses (slots are >=0 or small negative self-slots).
;; Seeded by wext-param-env; read by w5-call-mt so an EXTERNAL call infers as a
;; slab offset (w6-mt-host) ONLY under wext — every other frame's inference is
;; byte-identical (the cluster/kernel/import-free arms gap such a call anyway).
(defn w5-host-frame-key [] -7000)
(defn w5-host-frame? [env] (= (w5-env-get env (w5-host-frame-key)) 1))

;; A string/keyword literal — its slab rep is a STRING_LEAF (w1-emit-interned),
;; the one knc-encodable LEAF the control-region value walk otherwise gaps (w5-emit-literal
;; kinds 4/5). The interop operand path interns it directly so a string-literal
;; target / arg becomes a slab offset without routing through w5-emit-typed.
(defn w6-string-literal? [node]
  (and (= (__vs-w-type-key node) 0x4e4c4954)
       (let [k (ir-lit-kind node)] (or (= k 4) (= k 5)))))

;; Leave a SLAB VALUE-BLOCK OFFSET on the stack for `node` (an interop target /
;; arg / new arg). string/kw literal → intern (offset). Else emit via the control-region
;; typed walk: an offset (nested interop/new, or an offset-typed param) passes
;; through; a raw i32/f64 scalar is BOXED into a slab block (box_i32 / box_f64);
;; anything else (a collection-typed sub-expr, an un-emittable shape) gaps — its
;; reason is the cluster disposition, never a silent skip.
(defn w6-emit-host-operand [mb node env]
  (if (w6-string-literal? node)
    (do (w1-emit-interned mb node) :ok)            ;; STRING_LEAF offset (gaps internally if no slab)
    (let [mt (w5-emit-typed mb node env)]
      (cond
        (= mt (w6-mt-host)) :ok                                          ;; already a slab offset
        (= mt (w6-mt-host-f64)) :ok                                      ;; W3: a FLOAT-box offset is a valid slab offset too
        (= mt 0x7f) (do (vs.jit.wasm-builder/wasm-buffer-call mb (wh-fi-box-i32)) :ok)   ;; raw int → box
        ;; LANE B4: raw f64 → the runtime-discriminated box in a uni frame (an arith
        ;; operand here otherwise box_f64's an integral value that w5-anode-push-i32
        ;; and the other raw @+16 readers then misread). Non-uni frames (no scratch
        ;; reserved) keep the plain box_f64 — byte-identical.
        (= mt 0x7c) (do (if (uni-flag mb)
                          (w5-emit-box-num-runtime mb)
                          (vs.jit.wasm-builder/wasm-buffer-call mb (wh-fi-box-f64))) :ok)   ;; raw f64 → box
        :else       (__vs-w-gap)))))               ;; non-offset, non-scalar operand → JS arm

;; IRInterop → a `host/*` import call. kind 1 = property get (host.ig); kind 0 =
;; method call (host.ic{argc}). The bare method/prop name is interned at compile
;; time into a STRING_LEAF (__vs-w6-name-off, the '.'/'.−' stripped exactly as the
;; JS arm's emit-interop does) and passed as an offset the host reads. GATED on a
;; host-ABI frame (mb._hostAbi, set by whost-module-for) — an interop reached
;; WITHOUT that frame (w4 import-free native slice, a bare root) gaps, so the
;; import-free hostless modules stay hostless. >2 method args gap (no functype;
;; the ic3+ extension is the named follow-up).
(defn w6-emit-interop [mb node env]
  (if (not (host-abi mb))
    (__vs-w-gap)                                   ;; not an import-bearing host frame → JS arm
    (cond
      (and (uni-flag mb) (>= (uni-map-kind node) 0))
      (w6-emit-uni-map mb node env)                ;; (.map arr (fn [p] …)) → host map-trampoline
      (and (uni-flag mb) (>= (uni-reduce-kind node) 0))
      (w6-emit-uni-reduce mb node env)             ;; (.reduce arr (fn [acc el] (reducer acc (pre el))) init) → reduce-trampoline
      (and (uni-flag mb) (>= (uni-mcn-kind node) 0))
      (w6-emit-uni-mcN mb node env)                ;; (.map arr (fn [el] (g … el@pos …))) → positional N-cap trampoline
      :else
    (let [noff (-w6noff node)]            ;; STRING_LEAF offset of the bare name (-1 if un-internable)
      (if (< noff 0)
        (__vs-w-gap)
        ;; ── js/$.<method>(args) → NAMED host call u.d<argc>(args, "<method>") ──
        ;; The interop target `js/$` IS the `$` runtime the JS emitter hands every
        ;; module; `$.<method>` is a runtime method. So a method call ON js/$ is
        ;; equivalent to the named host call u.d<argc>(args, methodName) — resolveHost
        ;; <method> → the rt method, applied to the args. Routing it this way (uni
        ;; frame, where u.d0..d4 are the frozen base imports) avoids an ic3 import +
        ;; a js/$-handle operand, and closes the whole `(.<m> js/$ …)` cluster
        ;; (vs-assoc-bang, vs-transient-*, vs-is-transient-*; argc ≤ 4). A property
        ;; GET on js/$ is not in the corpus, so it keeps the ig path below.
        (if (and (uni-flag mb) (not (= (ir-interop-kind node) 1))
                 (interop-target-is-runtime node))
          (let [argc (interop-argc node)]
            (if (> argc 4)
              (__vs-w-gap)                          ;; >4 args: this arm routes argc ≤ 4 only (u.d0..d4)
              (do
                (loop [i 0]
                  (when (< i argc)
                    (w6-emit-host-operand mb (interop-arg node i) env)
                    (recur (inc i))))
                (w5-emit-dcall mb noff (cond (= argc 0) (wu-fi-d0)          ;; Phase 3a: then the bare method name
                                             (= argc 1) (wu-fi-d1)
                                             (= argc 2) (wu-fi-d2)
                                             (= argc 3) (wu-fi-d3)
                                             :else      (wu-fi-d4)))
                (w6-mt-host))))
        (if (= (ir-interop-kind node) 1)
          ;; property GET: host.ig(target_off, name_off) → result_off
          (do (w6-emit-host-operand mb (ir-interop-target node) env)
              (vs.jit.wasm-builder/i32-const mb noff)
              (vs.jit.wasm-builder/wasm-buffer-call mb (wh-fi-ig))
              (w6-mt-host))
          ;; method CALL: host.ic{argc}(target_off, name_off, arg_offs…) → result_off
          (let [argc (interop-argc node)]
            (if (> argc 2)
              (__vs-w-gap)                          ;; DISPOSITION: >2 args needs ic3+ functype/import
              (do
                (w6-emit-host-operand mb (ir-interop-target node) env)
                (vs.jit.wasm-builder/i32-const mb noff)
                (loop [i 0]
                  (when (< i argc)
                    (w6-emit-host-operand mb (interop-arg node i) env)
                    (recur (inc i))))
                (vs.jit.wasm-builder/wasm-buffer-call mb (cond (= argc 0) (wh-fi-ic0)
                                                      (= argc 1) (wh-fi-ic1)
                                                      :else      (wh-fi-ic2)))
                (w6-mt-host)))))))))))

;; IRNew → host.in{argc}(class_off, arg_offs…) → result_off. The resolvable class
;; name is interned (__vs-w6-class-off; -1 for a class shape outside the emittable
;; subset — a $ns-qualified / Heap* / slab-fn class, dispositioned). GATED on a
;; host-ABI frame; >2 ctor args gap. NB many constructions return a host OBJECT
;; (Map/Error/RegExp …) that knc cannot encode — emission succeeds, but execution
;; traps in toVal and falls to the JS arm (the honest execution disposition).
(defn w6-emit-new [mb node env]
  (if (not (host-abi mb))
    (__vs-w-gap)
    (let [coff (-w6co node)
          argc (new-argc node)]
      (if (or (< coff 0) (> argc 2))
        ;; UNIT 34 (fix session, 2026-09-20): on the SLAB leg a `new` whose class the slab cannot resolve — Heap*,
        ;; a $ns-qualified or slab-fn class (-w6co-slab answers −1) — is a host-only construct that lives in the JS
        ;; leg's branch of a leg pick (wasm_builder's -wasm-buffer-host-byte `(HeapUint8Array. 8192)` via JS interop: dead on the slab).
        ;; Gapping it gapped the whole member (2 of the 89 real gaps on the landed carry #26 pair); an in-module
        ;; `unreachable` is the honest execution disposition (a reach traps loudly) and lets the member emit.
        ;; The JS leg keeps the gap: there the host arm serves the construction.
        (if (and (-slab-leg?) (< coff 0))
          (do (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00) (w6-mt-host))       ;; unreachable; the value slot's host mt
          (__vs-w-gap))
        (do
          (vs.jit.wasm-builder/i32-const mb coff)
          (loop [i 0]
            (when (< i argc)
              (w6-emit-host-operand mb (new-arg node i) env)
              (recur (inc i))))
          (vs.jit.wasm-builder/wasm-buffer-call mb (cond (= argc 0) (wh-fi-in0)
                                                (= argc 1) (wh-fi-in1)
                                                :else      (wh-fi-in2)))
          (w6-mt-host))))))

;; ── REGION host (wuni) — the UNIVERSAL host-call lowering ─────────────────
;; The generic call ABI funcidxs, APPENDED past the frozen 0-8 host-interop
;; map (wh-fi-*). wuni-module-for (runtime_abi.vs) imports box_i32/box_f64 +
;; ic0/ic1/ic2/ig/in0/in1/in2 (funcidx 0-8, identical to whost so w6-emit-interop
;; / -new are reused verbatim) THEN u.d0..u.d4 (a call-direct of arity 0-4):
;;   funcidx 9   u.d0  direct0 (i32 nameOff)                 → i32
;;   funcidx 10  u.d1  direct1 (i32 a0, i32 nameOff)         → i32
;;   funcidx 11  u.d2  direct2 (i32 a0, i32 a1, i32 nameOff) → i32
;;   funcidx 12  u.d3  direct3 (a0..a2, i32 nameOff)         → i32
;;   funcidx 13  u.d4  direct4 (a0..a3, i32 nameOff)         → i32
;;   funcidx 14  u.tr  truthy(i32 offset)                    → i32 0/1
;;   funcidx 15  u.d5  direct5 (a0..a4, i32 nameOff)         → i32   [wide-import]
;;   funcidx 16  u.d6  direct6 (a0..a5, i32 nameOff)         → i32   [wide-import]
;;   funcidx 17  $entry (i32^arity)→i32  (AFTER 17 func imports + 1 mem import)
;; THE CALL-DIRECT SLOTS (docs/kernel-abi-surface.md §5.3a): every frame imports `u.d<n>` for a call to another def —
;; the wext frames at 9-12 / 16-20 — of type (i32 × (n+1)) → i32. A call through one is emitted NAME-LAST — the args,
;; then the callee's name leaf, then the call (w5-emit-dcall) — so THE LINK takes the pair whole and resolves it ONCE,
;; at link time: a direct `call F`, or an adapter.
(defn wu-fi-tr [] 14)   ;; u.tr  truthy(offset)→i32 0/1 — decode a host-value if-test
(defn wu-fi-d0 [] 9)
(defn wu-fi-d1 [] 10)
(defn wu-fi-d2 [] 11)
(defn wu-fi-d3 [] 12)
(defn wu-fi-d4 [] 13)
(defn wu-fi-d5 [] 15)
(defn wu-fi-d6 [] 16)
;; the direct call's tail: the callee's name leaf, then `call fi` — the args already pushed
(defn w5-emit-dcall [mb noff fi]
  (vs.jit.wasm-builder/i32-const mb noff)
  (vs.jit.wasm-builder/wasm-buffer-call mb fi))
(defn wu-fi-vc [] 17)   ;; k.vc  vec_create ()→i32         [wide-import collection]
(defn wu-fi-vj [] 18)   ;; k.vj  vec_conj_off (i32,i32)→i32
(defn wu-fi-map1 []    19)  ;; u.m1  map1(arr, gname)→arr        — (.map a (fn [p] (g p)))
(defn wu-fi-mapprop [] 20)  ;; u.mp  mapprop(arr, gname, field)→arr — (.map a (fn [p] (g (.-f p))))
(defn wu-fi-mapcap []  21)  ;; u.mc  mapcap(arr, gname, cap)→arr — (.map a (fn [el] (g el CAP))) capturing.
                            ;; CONDITIONAL import (only when the body has a kind-3 map) so a non-mapcap
                            ;; uni module is byte-identical; reached ⇒ the import is present at funcidx 21.

;; w6-emit-uni-map — (.map arr (fn [p] …)) → a host map-trampoline keyed by the
;; named fn (and field). The host maps g over each element (kind 1) or over a
;; property of each element (kind 2); the lambda needs no wasm funcref/table.
;; Returns the result-array offset. Only reached from w6-emit-interop in a uni
;; frame when uni-map-kind ≥ 0 (a recognized non-capturing shape).
(defn w6-emit-uni-map [mb node env]
  (let [k (uni-map-kind node)]
    (w6-emit-host-operand mb (ir-interop-target node) env)   ;; the source array → offset
    (if (= k 3)
      ;; CAPTURING map (fn [el] (g el CAP)) → u.mc(arr, gname, cap): arr.map(el => g(el, cap)).
      ;; CAP is element-INDEPENDENT (verified in _wuMap), so emitting it ONCE here in the
      ;; outer env (where its captured locals live, as offsets) is value-equal to the JS
      ;; arm's per-element evaluation. The captured value rides as the trampoline's 3rd arg.
      (do
        (vs.jit.wasm-builder/i32-const mb (uni-map-g-off node))   ;; the named sibling g
        (w6-emit-host-operand mb (uni-map-cap node) env)         ;; CAP → slab offset (w6-mt-host)
        (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-mapcap)))
      (do
        (let [goff (uni-map-g-off node)]                         ;; named-fn g name offset (-1 ⇒ self-recursive)
          (if (>= goff 0)
            (vs.jit.wasm-builder/i32-const mb goff)
            ;; SELF-RECURSIVE map (closure recurses into the enclosing def): map BY the
            ;; def's self-name IFF the closure's captured self-slot == mb's self-slot (so
            ;; a nested-named-fn self-ref can't mis-resolve). The captured "env" is the
            ;; recursive fn, resolved by name = the JS arm's recursive arr.map.
            (let [sslot (uni-map-self-slot node) soff (uni-self-name-off mb)]
              ;; P37: the wic cluster frame doesn't stash mb._selfSlot per member (only the
              ;; standalone wuni path does), so uni-self-slot is 0 there. A real self-slot
              ;; is always NEGATIVE, so 0 unambiguously means "self-slot unknown (wic frame)" —
              ;; trust the reverse-funcEnv-derived self-name (soff). Standalone keeps the exact
              ;; match (safety vs a nested-named-fn self-ref mis-resolving).
              (if (and (< sslot 0) (>= soff 0)
                       (or (= sslot (uni-self-slot mb)) (= 0 (uni-self-slot mb))))
                (vs.jit.wasm-builder/i32-const mb soff)
                (__vs-w-gap)))))
        (if (= k 2)
          (do (vs.jit.wasm-builder/i32-const mb (uni-map-field-off node))  ;; field name offset
              (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-mapprop)))
          (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-map1)))))
    (w6-mt-host)))

;; w6-emit-uni-reduce — (.reduce arr (fn [acc el] (reducer acc (pre el))) init) → the
;; host u.r1 trampoline: push arr, the reducer name, the pre name (named, or the def
;; self-name when pre is the enclosing fn's self-slot — self-recursive reduce), the
;; init operand, then call u.r1 (funcidx set per-frame on mb: 21 if u.mc absent, 22 if
;; present). Result is a slab/handle offset (w6-mt-host).
(defn w6-emit-uni-reduce [mb node env]
  (w6-emit-host-operand mb (ir-interop-target node) env)        ;; arr → offset
  (vs.jit.wasm-builder/i32-const mb (uni-reduce-reducer-off node))  ;; reducer name
  (let [poff (uni-reduce-pre-off node)]
    (if (>= poff 0)
      (vs.jit.wasm-builder/i32-const mb poff)                        ;; named pre
      (let [sslot (uni-reduce-pre-slot node) soff (uni-self-name-off mb)]
        (if (and (< sslot 0) (>= soff 0)                             ;; P37: wic frame (self-slot 0) trusts soff; standalone keeps the match
                 (or (= sslot (uni-self-slot mb)) (= 0 (uni-self-slot mb))))
          (vs.jit.wasm-builder/i32-const mb soff)                    ;; pre = the def self-name
          (__vs-w-gap)))))
  (w6-emit-host-operand mb (uni-reduce-init node) env)           ;; init → offset
  (vs.jit.wasm-builder/wasm-buffer-call mb (uni-r1-fi mb))
  (w6-mt-host))

;; w6-emit-uni-mcN — the POSITIONAL N-capture map (vs-hash-node-fields' shape):
;; push arr, the named g, the element position, then BUILD the caps slab vec
;; (vec_create + conj each cap operand via the existing vc/vj — a cap that is a
;; handle stores its negative i32 fine), then call u.mcN (per-frame funcidx on mb).
(defn w6-emit-uni-mcN [mb node env]
  (w6-emit-host-operand mb (ir-interop-target node) env)        ;; arr → offset
  (vs.jit.wasm-builder/i32-const mb (uni-mcn-gname-off node))    ;; g name
  (vs.jit.wasm-builder/i32-const mb (uni-mcn-elempos node))      ;; element arg position
  (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-vc))                        ;; vec_create → capsVec
  (let [nc (uni-mcn-ncaps node)]
    (loop [i 0]
      (when (< i nc)
        (w6-emit-host-operand mb (uni-mcn-cap-node node i) env)  ;; cap i → offset (handle or slab)
        (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-vj))                  ;; vec_conj_off → capsVec
        (recur (inc i)))))
  (vs.jit.wasm-builder/wasm-buffer-call mb (uni-mcn-fi mb))
  (w6-mt-host))

;; w5-emit-arrmap — (__vs-arrMap arr (fn [el] (SELF/g … el@pos …))) → u.mcN over a
;; NAMED host HOF. The SAME trampoline as w6-emit-uni-mcN (u.mcN = arr.map(el =>
;; g(…caps-with-el@pos…))), but the source is the host call's arr OPERAND (not an
;; interop target) and the callee is the enclosing def's self-name (a self-slot
;; callee — the vs-expand-template / vs-syntax-quote-expand shape) or a sibling g.
;; Reuses the u.mcN import + funcidx (wuni-module-for ORs body-has-arrmap into mcN?),
;; so no NEW import is added and a body without an arrmap is byte-identical. This
;; closes the shape w5-emit-mkclo gaps on — a lambda capturing the enclosing fn's
;; NEGATIVE self-slot (local.get of a non-local) — by mapping BY NAME host-side,
;; value-equal to the JS arm's recursive arr.map(el => self(el, …)).
(defn w5-emit-arrmap [mb node env]
  (w6-emit-host-operand mb (uni-arrmap-arr node) env)            ;; arr → offset
  (let [goff (uni-arrmap-gname-off node)]                        ;; sibling g (-1 ⇒ self-recursive)
    (if (>= goff 0)
      (vs.jit.wasm-builder/i32-const mb goff)
      ;; self-recursive: map BY the def's self-name IFF the lambda's captured self-slot
      ;; == mb's self-slot (a nested-named-fn self-ref can't mis-resolve), mirroring
      ;; w6-emit-uni-map's self arm. The captured "env" is the recursive fn, by name.
      (let [sslot (uni-arrmap-self-slot node) soff (uni-self-name-off mb)]
        (if (and (< sslot 0) (>= soff 0)                             ;; P37: wic frame (self-slot 0) trusts soff; standalone keeps the match
                 (or (= sslot (uni-self-slot mb)) (= 0 (uni-self-slot mb))))
          (vs.jit.wasm-builder/i32-const mb soff)
          (__vs-w-gap)))))
  (vs.jit.wasm-builder/i32-const mb (uni-arrmap-elempos node))   ;; element arg position
  (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-vc))                        ;; capsVec = vec_create
  (let [nc (uni-arrmap-ncaps node)]
    (loop [i 0]
      (when (< i nc)
        (w6-emit-host-operand mb (uni-arrmap-cap-node node i) env)  ;; cap i → offset (handle or slab)
        (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-vj))                     ;; vec_conj_off → capsVec
        (recur (inc i)))))
  (vs.jit.wasm-builder/wasm-buffer-call mb (uni-mcn-fi mb))               ;; REUSE the u.mcN funcidx
  (w6-mt-host))

;; wuni-emit-vector — a VECTOR LITERAL [a b …] in a uni body (e.g. emit-new's
;; `plan`). vec_create then conj each element (a uni value — w6-emit-host-operand
;; boxes a raw scalar / interns a string / passes an offset). Returns the vec ROOT
;; offset (w6-mt-host). Uni-SPECIFIC (the shared w5-emit-vector hardcodes the
;; coll-layout funcidx 0/1 = vc/vj, which in the uni layout are box_i32/box_f64) —
;; so the coll/cfn/w5k frames keep w5-emit-vector untouched, byte-identical.
(defn wuni-emit-vector [mb node env]
  (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-vc))               ;; vec_create → [root]
  (let [n (ir-vec-count node)]
    (loop [i 0]
      (when (< i n)
        (w6-emit-host-operand mb (vec-item node i) env)  ;; element → slab offset
        (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-vj))         ;; vec_conj_off → [root]
        (recur (inc i)))))
  (w6-mt-host))

;; wuni-emit-set — a SET LITERAL #{e0 e1 …} in a uni body. The generic w5-emit-set
;; hardcodes the coll ABI at (+ cb 2) = hm_create, which in the UNI layout (cb=0)
;; is ic0 (a 2-param host import) — the "need 2, got {0|1}" poison that held munge/
;; coreJsName out of the W2 cluster. Fix: build an element VECTOR (vec_create + conj
;; each — the wuni-emit-vector pattern), then ONE host call set(<vec>) via u.f1. No
;; hm_create/hm_assoc import needed (the uni + wic frames have NEITHER) — reuses the
;; ALWAYS-present k.vc/k.vj (17/18) + u.f1 (10). The "set" callee NAME offset is
;; pushed FIRST (buried at stack bottom, never disturbed by the conj loop), so u.f1's
;; (nameOff, vec) ABI is satisfied. Returns the set ROOT offset (w6-mt-host); the knc
;; decode is value-equal to a real #{…} ($.set assoc's each element via the SAME toKey
;; canonicalization the box_key literal path uses). Empty #{} → set([]) → #{}.
(defn wuni-emit-set [mb node env]
  (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-vc))                ;; vec_create → [vec]
  (let [n (ir-set-count node)]
    (loop [i 0]
      (when (< i n)
        (w6-emit-host-operand mb (set-item node i) env)  ;; [vec, elemOff]
        (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-vj))             ;; vec_conj_off → [vec]
        (recur (inc i)))))
  (w5-emit-dcall mb (uni-set-off) (wu-fi-d1))                         ;; Phase 3a: d1(vec, setNameOff)=set(vec) → [setOff]
  (w6-mt-host))

;; wuni-emit-map — a MAP LITERAL {k0 v0 …} in a uni body. Same uni-frame bug as the
;; set (the generic w5-emit-map's (+ cb 2) hm_create hits ic0). Fix: build a KEYS
;; vector and a VALS vector (each vec_create + conj), then ONE host call
;; zipmap(<keys>,<vals>) via u.f2. zipmap is the clean zero-spread map builder —
;; hash-map/apply/into all need a spread or an empty-map arg0 the uni frame cannot
;; construct. Reuses k.vc/k.vj (17/18) + u.f2 (11); no hm_create/hm_assoc. The zipmap
;; NAME offset is pushed FIRST (buried; the two conj loops touch only the vecs above
;; it), so u.f2's (nameOff, a0, a1) ABI is satisfied → zipmap(keys, vals), keys paired
;; to vals index-wise. Returns the map ROOT offset (w6-mt-host); value-equal to {…}
;; (zipmap assoc's each key toKey-canonical). Empty {} → zipmap([],[]) → {}.
(defn wuni-emit-map [mb node env]
  (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-vc))                ;; vec_create → [keysVec]
  (let [n (map-count node)]
    (loop [i 0]
      (when (< i n)
        (w6-emit-host-operand mb (map-key node i) env)   ;; [keysVec, keyOff]
        (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-vj))             ;; vec_conj_off → [keysVec]
        (recur (inc i))))
    (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-vc))               ;; vec_create → [keysVec, valsVec]
    (loop [i 0]
      (when (< i n)
        (w6-emit-host-operand mb (map-val node i) env)   ;; [keysVec, valsVec, valOff]
        (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-vj))             ;; vec_conj_off → [keysVec, valsVec]
        (recur (inc i)))))
  (w5-emit-dcall mb (uni-zipmap-off) (wu-fi-d2))                      ;; Phase 3a: d2(keysVec,valsVec,zmNameOff)=zipmap → [mapOff]
  (w6-mt-host))

;; w5-emit-uni-call — an unresolved-var CALL `(f a0 a1 …)` (f = a host import
;; __vs-* or a sibling vs-* fn) → push the callee's interned NAME offset, then
;; each arg as a SLAB OFFSET (w6-emit-host-operand boxes a raw scalar / interns a
;; string-kw / passes a nested-call-or-interop offset through), then call the
;; arity-matched generic import. Result is a slab offset (w6-mt-host); jit.js
;; knc-decodes it. argc>4 or a non-internable callee gaps. GATED: only reached
;; from w5-emit-call's :else when wuni-module-for set _uniCall.
;; w5-emit-uni-str-fold — an associative (str a0 a1 … a_{k-1}) folded RIGHT into
;; nested 2-arg call_named: str(a0, str(a1, …, str(a_{k-2}, a_{k-1}))). Stack-
;; natural (no temps): push name, emit a_i, recurse for the tail, call u.f2. Lets
;; a string template with >4 parts emit with NO >4-arity import (str is
;; associative + str-coerces each operand, so the nesting is value-equal).
(defn w5-emit-wext-str-fold [mb node env noff i argc]   ;; U47: the wext twin of w5-emit-uni-str-fold — d2(a, b, nameOff) → off
  (w6-emit-host-operand mb (call-arg node i) env)
  (if (= i (- argc 2))
    (w6-emit-host-operand mb (call-arg node (+ i 1)) env)   ;; the fold's tail value
    (w5-emit-wext-str-fold mb node env noff (+ i 1) argc))         ;; nested str(rest…)
  (w5-emit-dcall mb noff (wext-fi-d2))              ;; Phase 3a: the "str" name offset last
  (w6-mt-host))
(defn w5-emit-uni-str-fold [mb node env noff i argc]
  (w6-emit-host-operand mb (call-arg node i) env)
  (if (= i (- argc 2))
    (w6-emit-host-operand mb (call-arg node (+ i 1)) env)   ;; the fold's tail value
    (w5-emit-uni-str-fold mb node env noff (+ i 1) argc))          ;; nested str(rest…)
  (w5-emit-dcall mb noff (wu-fi-d2))                ;; Phase 3a: the "str" name offset last
  (w6-mt-host))

;; ── L-ZF2 Defect B (wave 9, 2026-09-26): a WIDE `js-obj` (more than 8 args) FOLDS pairwise ───────────────
;; MEASURED on the committed valuescript.wasm (4b2e4e6e): `(defn h [a] (js-obj a a a a a a a a a))` compiles to rc 77,
;; `V 0 0 1841 vs.jit-wasm/__vs-w-gap`, where 8 args link. The ceiling is the call-by-name ABI, not a frame: the UNI frame
;; (tried first under `link`, boot.wat stage 4 (1b)) stops at u.f8 (w5-emit-uni-call's `(> argc 6)` gap),
;; the wext frame after it at hc8 (w5-emit-call-tail's host-call `:else`, the arm the verdict names — a
;; --gap-site-index cut reads it as w5-emit-call-tail#3), and THE LINK fills one trampoline per arity 0..8
;; ($lk_trampfill), so no by-name call can carry a ninth operand; applyArr (h.Y) has no link leg, and
;; `(apply js-obj …)` invokes a name closure at three args at most (f1 $papply).
;; A js-obj IS a left fold over its pairs: the JS leg's js_obj was obj0 + one oset per pair (and threw "js-obj:
;; odd number of args"); hostless it is the 'map ' kv block — js-obj/2 = f1 mobj2, `__vs-objAssign` = f1 objasg
;; ($map_concat of one fresh pair; lookups are last-pair-wins). So
;;   (js-obj k1 v1 k2 v2 … kn vn)  ≡  (__vs-objAssign (… (__vs-objAssign (js-obj k1 v1) k2 v2) …) kn vn)
;; — the shape analyzer.vs's U45′ companion writes by hand for the same wall ("no frame lowers an 18-arg named
;; call") — every call of 2 or 3 args, the operands evaluated left to right, for any N. The objAssign leaf is
;; spelled in the CALLEE's namespace (`vs.analyzer/js-obj` → `vs.analyzer/__vs-objAssign`, the bake's objasg
;; row; `user/js-obj` → `user/__vs-objAssign`, the link's `__vs-` tail lookup): what `(__vs-objAssign …)`
;; written in that ns analyzes to. An ODD count evaluates every operand in order and ends in `(js-obj <last>)`,
;; a 1-arg js-obj — its value never exists (the JS leg threw), so the throw stays js-obj's own. Gated to a
;; static callee whose short name is `js-obj`, past 8 args: every call of 8 args or fewer keeps its bytes. Both
;; arms sit AHEAD of the applyArr spread, the one frame path that took such a call before (wxc/wic): h.Y has no
;; link leg (MEASURED: an 18-arg js-obj root linked through wxc's h.Y and trapped in `LEG!h.Y`), and no member
;; of the pair makes a >8-arg js-obj call, so no pair byte moves. A program's own `[& xs]` js-obj never arrives
;; this wide (f1 $va_call packs its rest before stage 4); a fixed-arity def cannot take nine params in any frame.
(defn w5-wide-jsobj? [node argc]
  (and (> argc 8) (-slab-leg?) (= (-wcnm node) "js-obj")))
(defn -w5-objasg-off [node]                                   ;; "<callee ns>/__vs-objAssign" interned; -1 = not
  (let [nm0  (uni-callee-name node)
        tail (w7i-tail-after-slash nm0)]
    (__vs-wasmInternStr (str (subs nm0 0 (- (-vcount nm0) (-vcount tail))) "__vs-objAssign"))))
;; fi1 / fi2 / fi3: the frame's 1- / 2- / 3-operand call-direct slots (u.d1-d3 in the uni and the wext frame),
;; each (operand offsets…, nameOff) → offset
(defn w5-emit-jsobj-fold [mb node env noff fi1 fi2 fi3]
  (let [argc (ir-call-argc node)]
    (if (= (bit-and argc 1) 1)
      (do
        (loop [i 0]                                            ;; every operand but the last, in order, for effect
          (when (< i (- argc 1))
            (w6-emit-host-operand mb (call-arg node i) env)
            (vs.jit.wasm-builder/wasm-buffer-drop mb)
            (recur (inc i))))
        (w6-emit-host-operand mb (call-arg node (- argc 1)) env)   ;; (js-obj <last>) — the odd count's own throw
        (w5-emit-dcall mb noff fi1)
        (w6-mt-host))
      (let [aoff (-w5-objasg-off node)]
        (if (< aoff 0)
          (__vs-w-gap)                                         ;; un-internable name → the prior gap
          (do
            (w6-emit-host-operand mb (call-arg node 0) env)    ;; (js-obj k1 v1) — Phase 3a: each name after its args,
            (w6-emit-host-operand mb (call-arg node 1) env)    ;; so no objAssign name is pushed ahead
            (w5-emit-dcall mb noff fi2)
            (loop [i 2]                                        ;; (__vs-objAssign acc k v), pair by pair
              (when (< i argc)
                (w6-emit-host-operand mb (call-arg node i) env)
                (w6-emit-host-operand mb (call-arg node (+ i 1)) env)
                (w5-emit-dcall mb aoff fi3)
                (recur (+ i 2))))
            (w6-mt-host)))))))

;; ── Target-B B6: native ANODE construction in the wuni frame ────────────────────
;; A FIRST-SLICE __vs-mk*/__vs-node* bridge call (recognized by name) constructs its
;; ANODE block NATIVELY via k.ac1/ac2/ac3 (anodeCtor1/2/3 on the kernel-native-coll
;; substrate) instead of routing u.fN(<bridge-name>, args…) through the JS bridge. The
;; arm pushes the typeKey FIRST, then each field by KIND (child/val/str via
;; w6-emit-host-operand; an i32 field — var/var-ref/local's id/slot — operand THEN an
;; INLINE unbox, since the operand arrives as a BOXED-int offset but the ANODE slot
;; stores a RAW i32), then wb-calls the fixed-arity ctor. typeKeys mirror ANODE_SHAPE_BY_OP /
;; the ANODE_* constants in kernel_native_coll.js; field ORDER mirrors ANODE_SHAPES
;; (and the bridge arg order, which matches it). Value-parity proven by execution in
;; v_vsinvs_b6_arm_r1_parity_test. GATED on (anode-ctor-fi mb) ≥ 0 (the frame
;; imported the ctors); a non-ANODE wuni body never reaches here → byte-identical.
;;
;; acbase = the k.ac1 funcidx; k.ac2 = acbase+1, k.ac3 = acbase+2. The i32-field unbox
;; uses the INLINE w5-uni-unbox-i32 idiom (off+16 load), so no r.u import is needed.
;; B15 C4: the tk constants are COMPUTED (hi<<16|lo), not written as one
;; 0x41xxxxxx literal — a bare int literal in slab-offset range rides a
;; value-block through the build pipeline, and the ND-family reuse class
;; nondeterministically recycled those blocks between analyze and emit
;; (measured: the wire's compiled anode-tk fn bodies dropped to `return ;`,
;; a DIFFERENT 1-2 of these 28 per warm — jsvar under the gen23 boot,
;; set+jsawait under gen15, deterministic per layout across 6 same-env
;; warms). Sub-literals stay < 0x10000 (below the slab base — never a live
;; block address, so the value/offset ambiguity cannot engage); the shift/or
;; computes at wire runtime to the identical i32, and the emitted member
;; bytes are unchanged (fn-diff-verified against gen23).
(defn anode-tk-literal [] (bit-or (bit-shift-left 0x414c 16) 0x4954))   ;; 'ALIT'
(defn anode-tk-local [] (bit-or (bit-shift-left 0x414c 16) 0x4f43))   ;; 'ALOC'
(defn anode-tk-if [] (bit-or (bit-shift-left 0x4149 16) 0x4620))   ;; 'AIF '
(defn anode-tk-setbang [] (bit-or (bit-shift-left 0x4153 16) 0x4221))   ;; 'ASB!'
(defn anode-tk-interopprp [] (bit-or (bit-shift-left 0x4149 16) 0x5052))   ;; 'AIPR'
(defn anode-tk-jsvar [] (bit-or (bit-shift-left 0x414a 16) 0x5652))   ;; 'AJVR'
(defn anode-tk-var [] (bit-or (bit-shift-left 0x4156 16) 0x4152))   ;; 'AVAR'
(defn anode-tk-varref [] (bit-or (bit-shift-left 0x4156 16) 0x5246))   ;; 'AVRF'
(defn anode-tk-do [] (bit-or (bit-shift-left 0x4144 16) 0x4f20))   ;; 'ADO ' — ANODE_DO (kernel_native_coll.js)
(defn anode-tk-throw [] (bit-or (bit-shift-left 0x4154 16) 0x4852))   ;; 'ATHR' — ANODE_THROW (kernel_native_coll.js:980)
(defn anode-tk-quote [] (bit-or (bit-shift-left 0x4151 16) 0x5420))   ;; 'AQT ' — ANODE_QUOTE (kernel_collections.vs:2930)
(defn anode-tk-jsawait [] (bit-or (bit-shift-left 0x4141 16) 0x5754))   ;; 'AAWT' — ANODE_JSAWAIT (kernel_native_coll.js:978)
(defn anode-tk-catch [] (bit-or (bit-shift-left 0x4143 16) 0x4154))   ;; 'ACAT' — ANODE_CATCH (kernel_native_coll.js:995); 4 slots → ac4
(defn anode-tk-recur [] (bit-or (bit-shift-left 0x4152 16) 0x4543))   ;; 'AREC' — ANODE_RECUR (kernel_native_coll.js:990); [args(children)] → ac1 (mkDo template)
(defn anode-tk-vector [] (bit-or (bit-shift-left 0x4156 16) 0x4543))   ;; 'AVEC' — ANODE_VECTOR (kernel_native_coll.js:987); [items(children)] → ac1
(defn anode-tk-set [] (bit-or (bit-shift-left 0x4153 16) 0x4554))   ;; 'ASET' — ANODE_SET (kernel_native_coll.js:988); [items(children)] → ac1
(defn anode-tk-call [] (bit-or (bit-shift-left 0x4143 16) 0x414c))   ;; 'ACAL' — ANODE_CALL (kernel_native_coll.js:745); [fn(child),args(children)] → ac2
(defn anode-tk-interop [] (bit-or (bit-shift-left 0x4149 16) 0x4e54))   ;; 'AINT' — ANODE_INTEROP (kernel_native_coll.js:982); [method(str),target(child),args(children)] → ac3
(defn anode-tk-map [] (bit-or (bit-shift-left 0x414d 16) 0x4150))   ;; 'AMAP' — ANODE_MAP (kernel_native_coll.js:986); [keys(children),vals(children)] → ac2
(defn anode-tk-new [] (bit-or (bit-shift-left 0x414e 16) 0x4557))   ;; 'ANEW' — ANODE_NEW (kernel_native_coll.js:984); [class(str),args(children)] → ac2
(defn anode-tk-def [] (bit-or (bit-shift-left 0x4144 16) 0x4546))   ;; 'ADEF' — ANODE_DEF (kernel_native_coll.js:996); [name(str),nameId(i32),init(child),meta(metamap),defName(str)] → ac5 (+amc for meta)
(defn anode-tk-binding [] (bit-or (bit-shift-left 0x4142 16) 0x494e))   ;; 'ABIN' — ANODE_BINDING (kernel_native_coll.js:1014); [slot(i32),name(str),init(child),rest(0)] → ac4 (anodeBindingCreate ≡ anodeCtor4)
(defn anode-tk-let [] (bit-or (bit-shift-left 0x414c 16) 0x4554))   ;; 'ALET' — ANODE_LET (kernel_native_coll.js:1005); [bindings(FORM_VEC),body(child)] → ac2
(defn anode-tk-loop [] (bit-or (bit-shift-left 0x414c 16) 0x5020))   ;; 'ALP ' — ANODE_LOOP (kernel_native_coll.js:1006); [bindings(FORM_VEC),body(child),budget(i32n)] → ac3 (budget via k.uz nil-safe)
(defn anode-tk-letfn [] (bit-or (bit-shift-left 0x414c 16) 0x464e))   ;; 'ALFN' — ANODE_LETFN (kernel_native_coll.js:1007); [bindings(FORM_VEC),body(child)] → ac2 (IDENTICAL to ANODE_LET)
(defn anode-tk-try [] (bit-or (bit-shift-left 0x4154 16) 0x5259))   ;; 'ATRY' — ANODE_TRY (kernel_native_coll.js:1237); [body(child),catches(children),finally(child)] → ac3 (P7 Group B)
(defn anode-tk-jsstar [] (bit-or (bit-shift-left 0x414a 16) 0x5320))   ;; 'AJS ' — ANODE_JSSTAR (kernel_native_coll.js:1222); [template(str),args(children)] → ac2 (P7 Group B)
(defn anode-tk-iprsym [] (bit-or (bit-shift-left 0x4149 16) 0x5053))   ;; 'AIPS' — ANODE_IPRSYM (kernel_native_coll.js); [prop(str)] → ac1 (P7 Slice-2)
(defn anode-tk-imsym [] (bit-or (bit-shift-left 0x4149 16) 0x4d53))   ;; 'AIMS' — ANODE_IMSYM (kernel_native_coll.js); [method(str)] → ac1 (P7 Slice-2)

;; the recognized first-slice bridge names → native ANODE construction. Mirrors the JS
;; _ANODE_CTOR_CALLEES set (jit.js) — both MUST agree (the recognizer decides the import,
;; this arm decides the emit). No-unbox (child/val/str) + the i32-bearing trio.
(defn w5-anode-ctor-callee? [name]
  (or (= name "__vs-mkIf") (= name "__vs-mkSetBang") (= name "__vs-mkLiteralNode")
      (= name "__vs-mkInteropProp") (= name "__vs-nodeJsVar")
      (= name "__vs-nodeVar") (= name "__vs-mkVarRef") (= name "__vs-nodeLocal")
      ;; #30 L-ANALYZER Increment B (vs-body): the FIRST list-bearing ANODE ctor —
      ;; __vs-mkDo [forms(children)]. Its sole arg is ALREADY a FORM_VEC offset (built
      ;; by the co-resident vs-analyze-children sibling, raw i32 on the wasm stack), so
      ;; the arm stores it DIRECTLY as ANODE_DO slot 0 (anodeCtor1) — no formVecCreate,
      ;; no tv/fv round-trip. See w5-emit-anode-ctor's __vs-mkDo arm.
      (= name "__vs-mkDo")
      ;; #30 B6-U4: no-list single-child shapes (throw/js-await) — expr arrives as a
      ;; bottom-up ANODE child offset (the (__vs-analyze …) sibling, RAW i32 on stack),
      ;; the SAME operand class as the already-firing mkIf children. No list operand →
      ;; no §3a wall. ac1, expr pushed via w5-anode-push-field (child kind).
      (= name "__vs-mkThrow") (= name "__vs-mkJsAwait")
      ;; Act 1 closing batch (2026-09-12): quote [form(aux)] — the one analyzer ctor still
      ;; riding a u.f1 host leg on the pair (vs-quote, analyzer.vs:724). The FORM offset goes
      ;; in slot 0 (the aux placeholder slot the Node leg pushes as 0); kernel_collections.vs's decode reads
      ;; the slot when the JS side table has no entry.
      (= name "__vs-mkQuoteNode")
      ;; #30 B6-U5b: catch [type(str),bind(str),bindSlot(i32),body(child)] — 4 FIXED slots,
      ;; NO list field (analyzer.vs:694 passes 4 direct args, the 4th a co-resident doWrap
      ;; child). Grounds via the fixed-arity ac4 (acbase+3), NOT acs/§3a-list. bindSlot is
      ;; unboxed inline (w5-anode-push-i32) like var/local; type/bind str + body child via
      ;; w5-anode-push-field.
      (= name "__vs-mkCatch")
      ;; #30 B6-U6a (wave-2): recur [args(children)] — the EXACT mkDo template. Its sole arg
      ;; is the co-resident vs-analyze-children FORM_VEC offset (analyzer.vs:346 →
      ;; vs-analyze-children ends in __vs-mkFormVec, a raw i32 on the wasm stack), pushed
      ;; DIRECTLY into ANODE_RECUR slot 0 (ac1) via 0x7f (RAW — never the field-marshal that
      ;; boxes). Unblocked by M1+M3 (analyzer-as-wasm: VS_ANALYZER_WASM=1, init-cheap + R1-correct).
      (= name "__vs-mkRecur")
      ;; #30 B6-U6b (wave-2): vector/set [items(children)] — same single-children-slot mkDo
      ;; template. Operand is the co-resident vs-analyze-vector/-set FORM_VEC (analyzer.vs now
      ;; wraps `items` in __vs-mkFormVec), pushed RAW (0x7f) into ANODE_VECTOR/SET slot 0 (ac1).
      (= name "__vs-nodeVector") (= name "__vs-nodeSet")
      ;; #30 B6-U6c (wave-2): args-bearing shapes call/interop. The args/children slot is the
      ;; co-resident analyzeChildren FORM_VEC (call analyzer.vs:370, interop :1028), pushed RAW
      ;; (0x7f); the non-list slots are a child (fn/target) or str (method) via w5-anode-push-field.
      ;; call → ac2 [fn(child), args(FORM_VEC)]; interop → ac3 [method(str), target(child), args(FORM_VEC)].
      (= name "__vs-mkCall") (= name "__vs-mkInterop")
      ;; #30 B6-U6d (wave-2): map [keys(children), vals(children)] — TWO children FORM_VEC slots.
      ;; vs-analyze-map now mkFormVec-wraps BOTH kacc/vacc, so the arm pushes both FORM_VECs RAW
      ;; (0x7f) into ANODE_MAP via ac2.
      (= name "__vs-nodeMap")
      ;; #30 B6-U6e (wave-4): new [class(str), args(children)] — args-bearing like mkCall.
      ;; vs-new now collects args via newArray+pushChild+mkFormVec → the args operand is a
      ;; co-resident FORM_VEC (pushed RAW); class is a str via w5-anode-push-field. ac2.
      (= name "__vs-mkNew")
      ;; #30 B6-U6f (wave-4): def [name(str), nameId(i32), init(child), meta(metamap), defName(str)].
      ;; The meta operand is a JS-object handle → the arm calls `amc` (anodeMetaCreate) to convert it
      ;; to a flat FORM-map slot; defName = name (pushed twice). 5 ready offsets → ac5.
      (= name "__vs-mkDef")
      ;; #30 B2/B6 let-path: binding record [slot(i32),name(str),init(child),rest=0] → ac4
      ;; (anodeBindingCreate ≡ anodeCtor4(ANODE_BINDING,…)). Used by vs-let-bind! (let/loop); the
      ;; migrated newArray/pushChild+mkFormVec accumulator makes its result a slab FORM_VEC.
      (= name "__vs-mkBinding")
      ;; #30 B2/B6 fn-path: fn-parameter binding records → ac4. Params have NO init (init=0 const):
      ;; mkParam [slot(i32),name(str),init=0,rest=0]; mkParamRest [...,rest=1]. Used by vs-fn-arity;
      ;; the migrated newArray/pushChild+mkFormVec params accumulator makes its result a slab FORM_VEC.
      (= name "__vs-mkParam")
      (= name "__vs-mkParamRest")
      ;; #30 B2/B6 let-path CONSUMER: let [bindings(FORM_VEC), body(child)] → ac2. The bindings
      ;; operand is the mkFormVec-wrapped vs-let-bind! accumulator (a slab FORM_VEC, pushed RAW).
      (= name "__vs-mkLet")
      ;; #30 B2/B6 loop CONSUMER: loop [bindings(FORM_VEC), body(child), budget(i32n)] → ac3;
      ;; budget nil-safe via k.uz. bindings already FORM_VEC-migrated (WAVE-7).
      (= name "__vs-mkLoop")
      ;; #30 B2/B6 fn-multi: mkFnMulti [name(str), arities(FORM_VEC), selfSlot(i32n)] → k.fnm;
      ;; selfSlot nil-safe via k.uz; arities = the mkFormVec-wrapped vs-fn accumulator.
      (= name "__vs-mkFnMulti")
      ;; #30 B2/B6 fn-arity: mkFnArity [params(FORM_VEC), body(child), variadic(bool),
      ;; closedOver(i32-children)] → k.fna (fncbase+1). params + closedOver both mkFormVec-
      ;; migrated in vs-fn-arity (analyzer.vs); closedOver's slot ints are ANY-SIGN (the
      ;; fixed negative fnself slot rides along — WALL-4) and mkFormVec accepts all-int, so
      ;; it ALWAYS builds a real slab FORM_VEC (pushed RAW). variadic is a kernel BOOL
      ;; block decoded to raw 0/1 via u.tr (w5-anode-push-bool). Single-arity + each multi-
      ;; arity arity BOTH flow through here (vs-fn-arity is the sole producer).
      (= name "__vs-mkFnArity")
      ;; #30 B2/B6 letfn-path: slot-name binding [slot(i32), name(str), init=0, rest=0] → ac4
      ;; (IDENTICAL to __vs-mkParam). vs-letfn back-fills init via __vs-setInit (pass 2). Its
      ;; bindings accumulator migrates to newArray/pushChild+mkFormVec (a slab FORM_VEC).
      (= name "__vs-mkSlotName")
      ;; #30 B2/B6 letfn-path: fn-node [params(FORM_VEC), body(child)] → k.fnn (ANODE_FN family,
      ;; typeKey IMPLICIT). params = the mkFormVec-wrapped vs-fn-params! accumulator, pushed RAW.
      ;; The arm already exists in w5-emit-anode-ctor (WAVE-9); now wired into the recognizer with
      ;; the letfn lane, which migrates vs-fn-params! to the FORM_VEC path.
      (= name "__vs-mkFnNode")
      ;; #30 B2/B6 letfn CONSUMER: letfn [bindings(FORM_VEC), body(child)] → ac2 — IDENTICAL to
      ;; mkLet. bindings is the mkFormVec-wrapped vs-letfn accumulator (a slab FORM_VEC).
      (= name "__vs-mkLetfn")
      ;; P7 Group B: try [body(child), catches(children FORM_VEC), finally(child)] → ac3.
      ;; catches is the mkFormVec-wrapped vs-try accumulator (analyzer.vs), pushed RAW (0x7f);
      ;; body/finally are bottom-up ANODE child offsets via w5-anode-push-field.
      (= name "__vs-mkTry")
      ;; P7 Group B: js* [template(str), args(children FORM_VEC)] → ac2 (mkNew template).
      ;; args is the mkFormVec-wrapped vs-js* accumulator, pushed RAW (0x7f); template a str.
      (= name "__vs-mkJsStar")
      ;; P7 Slice-2: interop-prop-sym [prop(str)] / interop-method-sym [method(str)] → ac1.
      (= name "__vs-nodeInteropProp")
      (= name "__vs-nodeInteropMethod")))

;; Target-B B14 (reader-control ctors): the recognized reader construction leaves →
;; native slab construction via the rdc block (k.kw/ws/wd → knc keywordCreateOff/
;; wrapSymOff/wrapDerefAwaitOff). MUST agree with the JS _READER_CTOR_CALLEES set
;; (jit.js) — the recognizer decides the import (rdc? in wuni-module-for / wic-cond 14),
;; this name set decides the emit. __vs-keyword (1-arg analyzer / 2-arg reader) → k.kw;
;; __vs-wrapSym → k.ws; __vs-wrapDerefAwait → k.wd. The JS defs are R4-retired
;; (reader.js + analyzer.js; .vs-retired-surfaces) — the JS-emit leg inlines via the
;; _tryEmitIntrinsic twins (jit.js/jit.vs).
(defn w5-reader-ctor-callee? [name]
  (or (= name "__vs-keyword") (= name "__vs-wrapSym") (= name "__vs-wrapDerefAwait")))

;; Target-B B14: emit a native reader-control ctor call. Every operand is a host
;; offset (STRING_LEAF name / NIL-or-STRING ns / FORM-or-leaf form) pushed via
;; w6-emit-host-operand (the w5-anode-push-field idiom — that alias is defined
;; later in the file, so the arm calls the underlying emitter directly); the ctor
;; import returns the new KEYWORD / FORM_LIST block offset (w6-mt-host). The
;; 1-arg __vs-keyword call (analyzer.vs vs-kw) lowers to k.kw with ns =
;; i32.const 0 — keywordCreateOff treats 0 as absent-ns (the retired def's
;; `ns: ns || null`, B14-keyword-handshake ns-default contract:
;; keyword(name) ≡ keyword(name, null)).
(defn w5-emit-reader-ctor [mb node env name rdcbase]
  (let [kwfi rdcbase wsfi (+ rdcbase 1) wdfi (+ rdcbase 2)
        argc (ir-call-argc node)
        a0   (call-arg node 0)]
    (cond
      (= name "__vs-keyword")                 ;; keyword [name(str), ns(str|nil; optional)]
      (do (w6-emit-host-operand mb a0 env)
          (if (= argc 2)
            (w6-emit-host-operand mb (call-arg node 1) env)
            (vs.jit.wasm-builder/i32-const mb 0))
          (vs.jit.wasm-builder/wasm-buffer-call mb kwfi) (w6-mt-host))
      (= name "__vs-wrapSym")                 ;; wrapSym [name(str), form] → (sym form) LIST
      (do (w6-emit-host-operand mb a0 env)
          (w6-emit-host-operand mb (call-arg node 1) env)
          (vs.jit.wasm-builder/wasm-buffer-call mb wsfi) (w6-mt-host))
      :else                                    ;; wrapDerefAwait [form] → (js-await (deref form)) LIST
      (do (w6-emit-host-operand mb a0 env)
          (vs.jit.wasm-builder/wasm-buffer-call mb wdfi) (w6-mt-host)))))

;; Target-B B7: the recognized intern/core-name leaves → native runtime_core_name /
;; runtime_is_core_id call. MUST agree with the JS _CORENAME_CALLEES set (jit.js) — the
;; recognizer decides the import (cn? in wuni-module-for), this name set decides the emit.
;; coreName/j3CoreName → r.cn (cnbase); isCoreId/j3IsCoreId → r.ci (cnbase+1).
(defn w5-corename-callee? [name]
  (or (= name "__vs-coreName") (= name "__vs-j3CoreName")
      (= name "__vs-isCoreId") (= name "__vs-j3IsCoreId")))

;; Target-B B5: the intern reverse-table reader. (__vs-unintern id) → runtime_unintern
;; (id_off → STRING|NIL block offset, the exact coreName shape). MUST agree with the JS
;; _UNINTERN_CALLEES set (jit.js).
(defn w5-unintern-callee? [name]
  (or (= name "__vs-unintern") (= name "__vs-j6Unintern")))

;; Target-B B5: emit a BAND-GUARDED unintern. Operand off → core band ? native
;; runtime_unintern : host-leg u.f1(name, id_off) → STRING|NIL offset → w6-mt-host
;; (no rebox on either leg, the runtime_unintern ABI; same as the corename arm).
;;
;; ── P24-26 seventeenth entry, producer (a) — WHY THE GUARD ────────────────────
;; This arm used to emit the native call UNCONDITIONALLY, and that is the defect
;; that zeroed the campaign's whole-corpus Level-A measurement for weeks. The
;; reverse table `runtime_unintern` reads (the two-level page table at slab-header
;; abs 256) serves the CORE band and misses every PROCESS-DYNAMIC id, while the
;; live host table demonstrably holds them. Measured boundary (seventeenth entry,
;; five probes, re-reproduced at this branch's base): in the dumped JS every
;; successful lookup has id ≤ 255 and every miss is ≥ 256 — def-name 257, interop
;; 363/365/366. The IR is EXONERATED: the IRInterop nodes carry the correct
;; nameIds and the live table resolves all three in the same process.
;;
;; Downstream, that miss became `""` at jit.vs's interop-name sites, i.e. the
;; invalid JS (`$.propOrGet(l0, "")`, `(l0. = …)`, `l3.(new …)`) that killed the
;; whole wire at `new Function`. jit.vs `j-interned-name` now makes that miss
;; LOUD (producer (b)); THIS is the fix that stops it happening at all.
;;
;; ── WHY BAND-GUARD AND NOT RESULT-GUARD ──────────────────────────────────────
;; Guarding on the RESULT (call, test for NIL, re-route) is the more general
;; shape, but it needs the id AND the result live at once — two scratch locals.
;; wuni-local-bytes reserves exactly ONE i32 truthiness scratch (numbox+1); a
;; second would move every declared local index and change the bytes of every
;; uni module. The band test needs only the one, and it keys on the boundary that
;; was actually measured. RESIDUAL, recorded honestly: if the reverse table were
;; EMPTY rather than core-band-only (header slot abs 256 still 0), core-band ids
;; would take the native leg and still miss. That is not the measured state — the
;; entry measured core-band lookups SUCCEEDING — but a result-guard would cover it
;; and this does not. Revisit if a second scratch ever becomes free.
;;
;; ── SHAPE ────────────────────────────────────────────────────────────────────
;; The native-guard/host-else fold is w5-emit-typekey-pred-sf's shape verbatim
;; (the B2/S3 discriminant arm): `if-result-i32` … `wasm-buffer-else` … operand +
;; `i32-const noff` + `wu-fi-d1` (w5-emit-dcall) … `wasm-buffer-end`, both legs typed w6-mt-host. The operand is
;; emitted ONCE and held in the derived truthiness scratch — the
;; w5-anode-push-ref-n tee precedent — so a non-idempotent operand (a nested call
;; producing the id) is never re-emitted. An UNMARKED frame (numbox-scratch < 0 ⇒
;; s < 1: wext/whost/scalar, or any framer that did not mark) has nowhere to hold
;; the id twice, so it takes the PURE HOST leg: always value-correct, never the
;; silently-wrong native one. This arm's bytes change for every frame that calls
;; it — that is the point; the old bytes were the bug.
(defn w5-emit-unintern-arm [mb node env unfi noff]
  (let [s (+ (numbox-scratch mb) 1)]         ;; derived truthiness scratch
    (if (< s 1)
      ;; unmarked frame → no scratch → pure host leg (correct for every band)
      (do (w6-emit-host-operand mb (call-arg node 0) env)      ;; id INT32 block offset
          (w5-emit-dcall mb noff (wu-fi-d1))                   ;; d1(id_off, name) → STRING|NIL
          (w6-mt-host))
      (do
        (w6-emit-host-operand mb (call-arg node 0) env)        ;; [id_off] — emitted ONCE
        (vs.jit.wasm-builder/local-tee mb s)                          ;; [id_off]   s := id_off
        (vs.jit.wasm-builder/i32-load mb 2 16)                        ;; [id]       payload @+16
        (vs.jit.wasm-builder/i32-const mb 256)                        ;; 0x0100 — the core-band edge
        (vs.jit.wasm-builder/i32-lt-s mb)                             ;; [id < 256]
        (vs.jit.wasm-builder/if-result-i32 mb)
        (vs.jit.wasm-builder/local-get mb s)                          ;; THEN core band → native
        (vs.jit.wasm-builder/wasm-buffer-call mb unfi)                         ;; runtime_unintern(id_off)
        (vs.jit.wasm-builder/wasm-buffer-else mb)
        (vs.jit.wasm-builder/local-get mb s)                          ;; ELSE dynamic band → host
        (w5-emit-dcall mb noff (wu-fi-d1))                            ;; d1(id_off, name)
        (vs.jit.wasm-builder/wasm-buffer-end mb)
        (w6-mt-host)))))

;; ── Target-B B8 scan-read leaves (NSCTX MAP/SET byte-compare scans) ──────────
;; __vs-nsDefsHas / __vs-nsResolveAlias / __vs-nsResolveRefer SCAN a slab SET/MAP
;; form, byte-comparing the operand string against each stored key (the keys are NOT
;; interned — scope_native.js:292/641/660 decode+string-compare — so a leaf-offset
;; compare is WRONG; a per-byte compare is required). The scan needs DECLARED i32
;; scratch locals (the counted compare loop), reserved CONDITIONALLY by the wuni frame
;; (wuni-local-bytes appends _SCANREAD_SCRATCH only when body-has-scanread). MUST
;; agree with the JS _SCANREAD_CALLEES set (jit.js).
(defn w5-scanread-callee? [name]
  (or (= name "__vs-nsDefsHas") (= name "__vs-nsResolveAlias") (= name "__vs-nsResolveRefer")))

;; emit a byte-compare of two STRING_LEAF offsets held in locals la/lb, leaving i32 0/1
;; on the stack (1 == equal bytes). Uses scratch locals jl (byte index) — a SUB-loop of
;; the outer scan. len-eq guard first (i32.load[+16]), then per-byte i32.load8_u[+24+j].
;; Layout: STRING_LEAF len@+16, content@+24 (string.vs), confirmed scope_native census.
;; depth-relative: emitted inside the caller's block/loop nest; uses its OWN block+loop.
;; byte-compare two STRING_LEAF offsets in locals la/lb, writing the 0/1 verdict to the
;; OUTPUT local sout (sj = scratch byte index). VOID blocks only (no result-block stack
;; fallthru — the w5-emit-apply-fold discipline: drive the loop, leave the result in a
;; local, read it after). len-eq guard first (i32.load[+16]), then per-byte i32.load8_u
;; [+24+j]. The caller reads sout. Leaves NOTHING on the stack.
(defn w5-emit-leaf-byte-eq [mb la lb sj sout]
  (vs.jit.wasm-builder/i32-const mb 0) (vs.jit.wasm-builder/local-set mb sout)   ;; verdict = 0
  (vs.jit.wasm-builder/wasm-buffer-block mb 0x40)                 ;; block (void) — done target
  (vs.jit.wasm-builder/local-get mb la)
  (vs.jit.wasm-builder/i32-load mb 2 16)                 ;; len(la)
  (vs.jit.wasm-builder/local-get mb lb)
  (vs.jit.wasm-builder/i32-load mb 2 16)                 ;; len(lb)
  (vs.jit.wasm-builder/i32-ne mb)
  (vs.jit.wasm-builder/wasm-buffer-br-if mb 0)                    ;; lengths differ → verdict stays 0, done
  (vs.jit.wasm-builder/i32-const mb 0) (vs.jit.wasm-builder/local-set mb sj)     ;; j = 0
  (vs.jit.wasm-builder/wasm-buffer-loop mb 0x40)                  ;; loop (void) — byte scan
  (vs.jit.wasm-builder/local-get mb sj)                  ;; if j >= len → all equal → verdict 1, done
  (vs.jit.wasm-builder/local-get mb la)
  (vs.jit.wasm-builder/i32-load mb 2 16)
  (vs.jit.wasm-builder/i32-ge-s mb)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x04) (vs.jit.wasm-builder/wasm-buffer-byte mb 0x40)    ;; if (j>=len) void
  (vs.jit.wasm-builder/i32-const mb 1) (vs.jit.wasm-builder/local-set mb sout)
  (vs.jit.wasm-builder/wasm-buffer-br mb 2)                       ;;   → done (exit loop+block)
  (vs.jit.wasm-builder/wasm-buffer-end mb)                        ;; end if
  (vs.jit.wasm-builder/local-get mb la)                  ;; la[24+j]
  (vs.jit.wasm-builder/local-get mb sj) (vs.jit.wasm-builder/i32-add mb)
  (vs.jit.wasm-builder/i32-load8-u mb 0 24)
  (vs.jit.wasm-builder/local-get mb lb)                  ;; lb[24+j]
  (vs.jit.wasm-builder/local-get mb sj) (vs.jit.wasm-builder/i32-add mb)
  (vs.jit.wasm-builder/i32-load8-u mb 0 24)
  (vs.jit.wasm-builder/i32-ne mb)
  (vs.jit.wasm-builder/wasm-buffer-br-if mb 1)                    ;; bytes differ → verdict stays 0, done (exit loop+block)
  (vs.jit.wasm-builder/local-get mb sj)                  ;; j++
  (vs.jit.wasm-builder/i32-const mb 1) (vs.jit.wasm-builder/i32-add mb)
  (vs.jit.wasm-builder/local-set mb sj)
  (vs.jit.wasm-builder/wasm-buffer-br mb 0)                       ;; re-loop
  (vs.jit.wasm-builder/wasm-buffer-end mb)                        ;; end loop
  (vs.jit.wasm-builder/wasm-buffer-end mb)                        ;; end done block
  :ok)

;; emit the NSCTX resolve→abs→unbox sequence, leaving a raw i32 abs (-1 / >=0) on the
;; stack (the guard test value). Same shape as the nsName/scopeNextSlot arm preamble.
(defn w5-emit-nsctx-abs [mb node env]
  (w6-emit-host-operand mb (call-arg node 0) env)         ;; ns → handle/offset
  (w5-emit-dcall mb (uni-nsctx-abs-off) (wu-fi-d1))       ;; abs = nsctxAbs(ns) [boxed INT32]
  (w5-uni-unbox-i32 mb))                                         ;; → raw i32 abs

;; the host-leg call for a 2-arg scan leaf: d2(ns, name, calleeOff) → boxed result.
(defn w5-emit-scan-host-leg [mb node env]
  (w6-emit-host-operand mb (call-arg node 0) env)         ;; ns
  (w6-emit-host-operand mb (call-arg node 1) env)         ;; name/alias/sym
  (w5-emit-dcall mb (-wcoff node) (wu-fi-d2)))            ;; the __vs-ns* callee name leaf last → boxed result offset

;; __vs-nsDefsHas(ns, name) — native NSCTX defs SET-form membership → boxed BOOL.
;; abs = nsctxAbs(ns); abs>=0 ? <native SET scan over defs@+32, byte-compare each member
;; key vs name> : <host u.f2>. Scratch locals at base B: B+0 setoff, B+1 n, B+2 i,
;; B+3 argleaf, B+5 keyleaf, B+6 byte-eq verdict, B+7 byte index, B+8 match. Result is a
;; boxed BOOL (w6-mt-host).
(defn w5-emit-nsdefshas-arm [mb node env base]
  (let [sset (+ base 0) sn (+ base 1) si (+ base 2) sarg (+ base 3)
        skey (+ base 5) sout (+ base 6) sj (+ base 7) sm (+ base 8)]
    (w5-emit-nsctx-abs mb node env)                              ;; raw abs
    (vs.jit.wasm-builder/i32-const mb 0)
    (vs.jit.wasm-builder/i32-ge-s mb)                            ;; abs >= 0 ?
    (vs.jit.wasm-builder/if-result-i32 mb)                       ;; THEN/ELSE both leave a raw i32 0/1
    ;; THEN — native SET scan
    (w5-emit-nsctx-abs mb node env)                              ;; raw abs (recompute, pure)
    (vs.jit.wasm-builder/i32-load mb 2 32)                       ;; setoff = defs slot2 @+32
    (vs.jit.wasm-builder/local-set mb sset)
    (w6-emit-host-operand mb (call-arg node 1) env)       ;; argleaf = name (STRING_LEAF off)
    (vs.jit.wasm-builder/local-set mb sarg)
    (vs.jit.wasm-builder/i32-const mb 0)                         ;; match = 0
    (vs.jit.wasm-builder/local-set mb sm)
    (vs.jit.wasm-builder/local-get mb sset)                     ;; if setoff == 0 (empty) → skip scan
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x45)                       ;; i32.eqz
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x04) (vs.jit.wasm-builder/wasm-buffer-byte mb 0x40)  ;; if (empty) void
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (vs.jit.wasm-builder/local-get mb sset)
    (vs.jit.wasm-builder/i32-load mb 2 16)                      ;; n = count @+16
    (vs.jit.wasm-builder/local-set mb sn)
    (vs.jit.wasm-builder/i32-const mb 0) (vs.jit.wasm-builder/local-set mb si)   ;; i = 0
    (vs.jit.wasm-builder/wasm-buffer-block mb 0x40)                       ;; block (void) — scan exit
    (vs.jit.wasm-builder/wasm-buffer-loop mb 0x40)                        ;; loop (void)
    (vs.jit.wasm-builder/local-get mb si)
    (vs.jit.wasm-builder/local-get mb sn)
    (vs.jit.wasm-builder/i32-ge-s mb)
    (vs.jit.wasm-builder/wasm-buffer-br-if mb 1)                          ;; i >= n → exit scan
    (vs.jit.wasm-builder/local-get mb sset)                     ;; keyleaf = setoff[24 + i*4]
    (vs.jit.wasm-builder/local-get mb si)
    (vs.jit.wasm-builder/i32-const mb 4) (vs.jit.wasm-builder/i32-mul mb)
    (vs.jit.wasm-builder/i32-add mb)
    (vs.jit.wasm-builder/i32-load mb 2 24)
    (vs.jit.wasm-builder/local-set mb skey)                    ;; keyleaf → B+5
    (w5-emit-leaf-byte-eq mb skey sarg sj sout)                ;; sout = (key == name?) 0/1
    (vs.jit.wasm-builder/local-get mb sout)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x04) (vs.jit.wasm-builder/wasm-buffer-byte mb 0x40)  ;; if (match) void
    (vs.jit.wasm-builder/i32-const mb 1) (vs.jit.wasm-builder/local-set mb sm)   ;; match = 1
    (vs.jit.wasm-builder/wasm-buffer-br mb 2)                            ;; break out of scan
    (vs.jit.wasm-builder/wasm-buffer-end mb)                             ;; end if
    (vs.jit.wasm-builder/local-get mb si)
    (vs.jit.wasm-builder/i32-const mb 1) (vs.jit.wasm-builder/i32-add mb)
    (vs.jit.wasm-builder/local-set mb si)                      ;; i++
    (vs.jit.wasm-builder/wasm-buffer-br mb 0)                            ;; re-loop
    (vs.jit.wasm-builder/wasm-buffer-end mb)                            ;; end loop
    (vs.jit.wasm-builder/wasm-buffer-end mb)                            ;; end scan block
    (vs.jit.wasm-builder/wasm-buffer-end mb)                            ;; end empty-guard if
    (vs.jit.wasm-builder/local-get mb sm)                      ;; THEN result = match (raw 0/1)
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    ;; B8 U3 part-2: host-leg REMOVED → `unreachable`. abs>=0 invariant (producer-gated arm +
    ;; nsctxAbs lazy-build); the __vs-nsDefsHas leaf callee-off is no longer emitted → part-2.
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)                       ;; unreachable
    (vs.jit.wasm-builder/wasm-buffer-end mb)                            ;; end abs guard if (i32 0/1)
    (if (uni-flag mb)
      (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))
      (vs.jit.wasm-builder/wasm-buffer-call mb (wext-fi-box-bool)))
    (w6-mt-host)))                                              ;; boxed BOOL offset

;; __vs-nsResolveAlias / __vs-nsResolveRefer (ns, key) — native NSCTX MAP-form scan →
;; the matching VALUE (a STRING_LEAF offset) or NIL. mapoff = aliases@+28 (resolveAlias)
;; / refers@+36 (resolveRefer). Entry stride 8 bytes (k@+24+8e, v@+28+8e). count@+16 is
;; 2*entries. abs<0 / not-found → host leg / NIL. Result w6-mt-host (string|NIL offset).
(defn w5-emit-nsresolve-arm [mb node env base mapfieldoff]
  (let [smap (+ base 0) sn (+ base 1) si (+ base 2) sarg (+ base 3)
        sval (+ base 4) skey (+ base 5) sout (+ base 6) sj (+ base 7)]
    (w5-emit-nsctx-abs mb node env)
    (vs.jit.wasm-builder/i32-const mb 0)
    (vs.jit.wasm-builder/i32-ge-s mb)
    (vs.jit.wasm-builder/if-result-i32 mb)
    ;; THEN — native MAP scan; result is a STRING|NIL offset (w6-mt-host)
    (w5-emit-nsctx-abs mb node env)
    (vs.jit.wasm-builder/i32-load mb 2 mapfieldoff)            ;; mapoff = the MAP-form field
    (vs.jit.wasm-builder/local-set mb smap)
    (w6-emit-host-operand mb (call-arg node 1) env)     ;; argleaf = key
    (vs.jit.wasm-builder/local-set mb sarg)
    (vs.jit.wasm-builder/i32-const mb 0) (vs.jit.wasm-builder/local-set mb sval)  ;; val = 0 (NIL sentinel)
    (vs.jit.wasm-builder/local-get mb smap)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x45)                      ;; i32.eqz (empty map?)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x04) (vs.jit.wasm-builder/wasm-buffer-byte mb 0x40)
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (vs.jit.wasm-builder/local-get mb smap)
    (vs.jit.wasm-builder/i32-load mb 2 16)                     ;; n = 2*entries
    (vs.jit.wasm-builder/local-set mb sn)
    (vs.jit.wasm-builder/i32-const mb 0) (vs.jit.wasm-builder/local-set mb si)
    (vs.jit.wasm-builder/wasm-buffer-block mb 0x40)
    (vs.jit.wasm-builder/wasm-buffer-loop mb 0x40)
    (vs.jit.wasm-builder/local-get mb si)
    (vs.jit.wasm-builder/local-get mb sn)
    (vs.jit.wasm-builder/i32-ge-s mb)
    (vs.jit.wasm-builder/wasm-buffer-br-if mb 1)                        ;; i >= n → exit
    (vs.jit.wasm-builder/local-get mb smap)                   ;; keyleaf = map[24 + i*4]
    (vs.jit.wasm-builder/local-get mb si)
    (vs.jit.wasm-builder/i32-const mb 4) (vs.jit.wasm-builder/i32-mul mb)
    (vs.jit.wasm-builder/i32-add mb)
    (vs.jit.wasm-builder/i32-load mb 2 24)
    (vs.jit.wasm-builder/local-set mb skey)
    (w5-emit-leaf-byte-eq mb skey sarg sj sout)
    (vs.jit.wasm-builder/local-get mb sout)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x04) (vs.jit.wasm-builder/wasm-buffer-byte mb 0x40)  ;; if (key == arg)
    (vs.jit.wasm-builder/local-get mb smap)                   ;; val = map[24 + (i+1)*4] = map[28 + i*4]
    (vs.jit.wasm-builder/local-get mb si)
    (vs.jit.wasm-builder/i32-const mb 4) (vs.jit.wasm-builder/i32-mul mb)
    (vs.jit.wasm-builder/i32-add mb)
    (vs.jit.wasm-builder/i32-load mb 2 28)
    (vs.jit.wasm-builder/local-set mb sval)
    (vs.jit.wasm-builder/wasm-buffer-br mb 2)                          ;; found → break
    (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end if
    (vs.jit.wasm-builder/local-get mb si)
    (vs.jit.wasm-builder/i32-const mb 2) (vs.jit.wasm-builder/i32-add mb)        ;; i += 2 (k,v stride)
    (vs.jit.wasm-builder/local-set mb si)
    (vs.jit.wasm-builder/wasm-buffer-br mb 0)
    (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end loop
    (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end scan block
    (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end empty-map if
    ;; val == 0 (not found) → boxNil; else val is the STRING_LEAF offset (already host).
    (vs.jit.wasm-builder/local-get mb sval)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x45)                      ;; i32.eqz
    (vs.jit.wasm-builder/if-result-i32 mb)
    (vs.jit.wasm-builder/i32-const mb 0)                       ;; consumed by boxNil
    (vs.jit.wasm-builder/wasm-buffer-call mb (if (uni-flag mb) (boxnil-fi mb) (wext-fi-box-nil)))
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (vs.jit.wasm-builder/local-get mb sval)                   ;; the value STRING_LEAF offset (host)
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    ;; B8 U3 part-2: host-leg REMOVED → `unreachable` (resolveAlias/resolveRefer). abs>=0
    ;; invariant; the __vs-nsResolve* leaf callee-off is no longer emitted → part-2.
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)                    ;; unreachable
    (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end abs guard if
    (w6-mt-host)))

;; ── object-model keystone (B10 GET-family reader-op grounding) ──────────────
;; The wuni arms for the reader-served GET-family arms — SIBLINGS of the s3
;; __vs-typeByte arm (same frame, same collRefAbs resolve + abs>=0 guard + host
;; fallback). The reader BUNDLE funcidxs (object-model-keystone.md §6 STAGE 2-3,
;; the runtime_abi.vs wuni import): r.cp=ombase, r.g=ombase+1, r.t=ombase+2,
;; r.c=ombase+3. Helper accessors below name them off `ombase`.
;;
;; SHARED IDIOM (all arms): collRefAbs / toKeyOff / toIntOff are PURE host marshals
;; (u.f1(<leaf>, x) [boxed] → INLINE-unbox @+16 → raw i32), so a value needed more
;; than once is RECOMPUTED rather than spilled to a scratch local — the wuni frame
;; declares no spare locals (w5-collect-pairs derives them from the body's lets), and
;; reserving one is the local-decl surgery the s3 arm deliberately avoids. The
;; recomputed marshals allocate transient slab blocks (eve forgets them); a later
;; grounding can add a scratch local to dedup. Every reader RETURNS a slab value-block
;; offset → NO box (w6-mt-host): jit.js knc-decodes it (fromVal), value-identical to
;; the JS arm. GATED on (objmodel-arm-fi mb) ≥ 0 (the frame imported the bundle
;; ⇔ wuni's om? was true, gate-guarded DEFAULT-OFF) AND a uni/host-call frame.
;;
;; ARMS (object-model-keystone.md §3.5/§4.3/§4.4):
;;   hmHasArm (coll k)        → r.cp(abs, toKey(k))                 [BOOL block]
;;   hmGetArm (coll k nf)     → u.tr(r.cp(abs,toKey(k))) ? r.g(abs,toKey(k)) : nf
;;                              (2-call present-nil discriminant = the kncGet oracle:
;;                               contains_p FIRST, get only on a hit — r.g returns NIL
;;                               for a stored-nil too, but contains_p's found flag is
;;                               authoritative so a stored nil → NIL value, an absent
;;                               key → notFound. NO `runtime_find`: find would need an
;;                               INT32-block-for-1 + an entry-tag check + r.t to extract
;;                               element 1; the 2-call path IS what kncGet does, so
;;                               parity is by construction and the emit is simpler.)
;;   vecNthArm (coll idx nf)  → (idx <u cnt) ? r.t(abs, toInt(idx))
;;                                           : u.f2(__vs-nthOOBResolve, idx, nf)
;;                              (`idx <u cnt` [unsigned] folds the JS arm's
;;                               `idx<0 || idx>=c` into ONE compare; OOB → the host
;;                               bridge that IS the JS arm's tail: notFound-or-RangeError
;;                               with the byte-identical message, §4.4.)
;;   vecGetArm (coll k nf)    → kb = vecKeyInt(k);
;;                              (kb >= 0) ? ((idx <u cnt) ? r.t(abs, toInt(k)) : nf)
;;                                        : nf
;;                              (vecKeyInt is -1 for a NON-numeric key — the §4.4
;;                               `typeof key === 'number'` screen, run-time so a dynamic
;;                               non-int key is value-safe; OOB → notFound, NEVER throws.)
(defn objmodel-emit-coll-abs [mb node env]                  ;; wave-6 lane K: abs = the coll itself when a kernel root, else -1 (native, w6k-emit-coll-abs)
  (w6k-emit-coll-abs mb (call-arg node 0) env))
(defn objmodel-emit-key-off [mb node env]                  ;; wave-6 lane K: keyOff native (w6k-emit-key-off over k.tkn/tks/tkb/tkz/tkr)
  (w6k-emit-key-off mb (call-arg node 1) env (objmodel-arm-fi mb)))
(defn objmodel-emit-int-off [mb node env]                  ;; wave-6 lane K: idxBlock native (w6k-emit-int-off) — INT32 box itself / FLOAT64 → box_i32(trunc) / else trap
  (w6k-emit-int-off mb (call-arg node 1) env))
(defn objmodel-emit-veckey-int-off [mb node env]           ;; wave-6 lane K: kb native (w6k-emit-veckey-int) — INT32 box / FLOAT64 → box_i32(trunc) / else -1
  (w6k-emit-veckey-int mb (call-arg node 1) env))
;; raw index/count for a bounds compare: w5-uni-unbox-i32 reads the INT32 block's
;; payload @+16 (the toInt/vecKeyInt/runtime_count marshal already left the BLOCK
;; offset on the stack). It is the value-EXACT off+16 i32.load idiom (same as the
;; collRefAbs/toKey unbox the other arms use).
;; Target-B B7: emit a native core-name reader call. The operand is an INT32 id_off (the
;; uni frame boxes the internId to a slab block), passed DIRECTLY to r.cn/r.ci
;; (offset→offset, no unbox — the readers take id_off). coreName/j3CoreName → r.cn
;; (cnbase) → STRING|NIL block offset; isCoreId/j3IsCoreId → r.ci (cnbase+1) → BOOL block
;; offset. Both results are slab value-block offsets → w6-mt-host (jit.js fromVal-decodes),
;; value-identical to the JS leaf. No guard (an internId is always a valid INT32 operand).
(defn w5-emit-corename-arm [mb node env name cnbase]
  (do
    (w6-emit-host-operand mb (call-arg node 0) env)   ;; id INT32 block offset
    (vs.jit.wasm-builder/wasm-buffer-call mb (if (or (= name "__vs-isCoreId") (= name "__vs-j3IsCoreId"))
                                      (+ cnbase 1) cnbase))   ;; r.ci = cnbase+1 / r.cn = cnbase
    (w6-mt-host)))

;; arity screen for the objmodel-arm dispatch: only the JS-arm arities are
;; native-served (hmHasArm 2 · hmGetArm/vecGetArm 3 · vecNthArm 2|3 — the 2-arg
;; form is the throw-on-OOB variant at seven core.vs seq/printer sites · *Count 1).
;; Any other shape falls through to the generic u.fN host call (JS-arm semantics)
;; instead of gapping: an unconditional arg-2 read on a 2-arg vecNthArm call
;; gap-threw the whole 631-member cluster emit (ND continuation arc, 2026-07-23).
(defn w5-objmodel-arm-argc-ok? [name argc]
  (cond (= name "__vs-hmHasArm")  (= argc 2)
        (= name "__vs-hmGetArm")  (= argc 3)
        (= name "__vs-vecGetArm") (= argc 3)
        (= name "__vs-vecNthArm") (or (= argc 2) (= argc 3))
        (= name "__vs-conjSlabArm") (= argc 2)
        :else                     (= argc 1)))

;; ── Z1 conj write arm: __vs-conjSlabArm (coll vals) — native vec×vec conj loop ──
;; The JS arm (core_host.js runtime.conjSlabArm) iterates `vals` as a JS array; a
;; sibling-call rest coll is a SLAB VEC (the P13 variadic packing), which the JS
;; arm cannot iterate — the mapv/filterv/group-by container band. The native leg
;; serves EXACTLY the coll=T_VEC ∧ vals=T_VEC case: root = collAbs, then per
;; element root = k.vj(root, r.t(valsAbs, box_i32(i))) — the same kernel chain
;; the vector-literal emit uses (wuni-emit-vector: vec_create + box + vec_conj_off
;; per element, no retirement — that leak class is the shipped literal-path
;; precedent). Elements of a slab vec are slab-resident by construction, so the
;; JS arm's storability screen is vacuously satisfied on this leg. Every other
;; shape (set/list/map coll, JS-array vals, handle operands) → host u.f2 leg,
;; byte-identical semantics to today. Operands are emitted ONCE into scratch
;; locals (no re-emission — safe for a CALL operand like (__vs-eveVectorRaw)).
;; Scratch: the B8 scanread block (base B, 9 i32 — __vs-conjSlabArm is in
;; _SCANREAD_CALLEES): B+0 scoll · B+1 svals · B+2 scollabs · B+3 svalsabs ·
;; B+4 sn · B+5 si · B+6 sroot. Result: the new root offset (a value offset —
;; colls ARE their offsets) / the host leg's boxed result → w6-mt-host either way.
(defn w5-emit-conjslab-hostleg [mb node scoll svals]
  (vs.jit.wasm-builder/local-get mb scoll)
  (vs.jit.wasm-builder/local-get mb svals)
  (w5-emit-dcall mb (-wcoff node) (wu-fi-d2)))
(defn w5-emit-conjslab-arm [mb node env ombase base]
  (let [scoll (+ base 0) svals (+ base 1) scollabs (+ base 2) svalsabs (+ base 3)
        sn (+ base 4) si (+ base 5) sroot (+ base 6)]
    (w6-emit-host-operand mb (call-arg node 0) env)     ;; coll operand, emitted ONCE
    (vs.jit.wasm-builder/local-set mb scoll)
    (w6-emit-host-operand mb (call-arg node 1) env)     ;; vals operand, emitted ONCE
    (vs.jit.wasm-builder/local-set mb svals)
    (w6k-emit-coll-abs-of-local mb scoll)                      ;; wave-6 lane K: native collRefAbs(coll) → raw abs (-1 / root)
    (vs.jit.wasm-builder/local-set mb scollabs)                ;; raw abs (-1 / ≥0)
    (w6k-emit-coll-abs-of-local mb svals)                      ;; wave-6 lane K: native collRefAbs(vals)
    (vs.jit.wasm-builder/local-set mb svalsabs)
    (vs.jit.wasm-builder/local-get mb scollabs)                ;; both resolvable?
    (vs.jit.wasm-builder/i32-const mb 0)
    (vs.jit.wasm-builder/i32-ge-s mb)
    (vs.jit.wasm-builder/local-get mb svalsabs)
    (vs.jit.wasm-builder/i32-const mb 0)
    (vs.jit.wasm-builder/i32-ge-s mb)
    (vs.jit.wasm-builder/i32-and mb)
    (vs.jit.wasm-builder/if-result-i32 mb)
    ;; THEN — abs pair valid: both eve type-bytes T_VEC (18)?
    (vs.jit.wasm-builder/local-get mb scollabs)
    (vs.jit.wasm-builder/i32-load8-u mb 0 0)
    (vs.jit.wasm-builder/i32-const mb 18)
    (vs.jit.wasm-builder/i32-eq mb)
    (vs.jit.wasm-builder/local-get mb svalsabs)
    (vs.jit.wasm-builder/i32-load8-u mb 0 0)
    (vs.jit.wasm-builder/i32-const mb 18)
    (vs.jit.wasm-builder/i32-eq mb)
    (vs.jit.wasm-builder/i32-and mb)
    (vs.jit.wasm-builder/if-result-i32 mb)
    ;; THEN — NATIVE conj loop: n = unbox(r.c(valsAbs)); root = collAbs
    (vs.jit.wasm-builder/local-get mb svalsabs)
    (vs.jit.wasm-builder/wasm-buffer-call mb (+ ombase 3))              ;; r.c(valsAbs) → INT32 count block
    (w5-uni-unbox-i32 mb)
    (vs.jit.wasm-builder/local-set mb sn)
    (vs.jit.wasm-builder/local-get mb scollabs)
    (vs.jit.wasm-builder/local-set mb sroot)
    (vs.jit.wasm-builder/i32-const mb 0)
    (vs.jit.wasm-builder/local-set mb si)
    (vs.jit.wasm-builder/wasm-buffer-block mb 0x40)                     ;; block (void) — loop exit
    (vs.jit.wasm-builder/wasm-buffer-loop mb 0x40)                      ;; loop (void)
    (vs.jit.wasm-builder/local-get mb si)
    (vs.jit.wasm-builder/local-get mb sn)
    (vs.jit.wasm-builder/i32-ge-s mb)
    (vs.jit.wasm-builder/wasm-buffer-br-if mb 1)                        ;; i >= n → exit
    (vs.jit.wasm-builder/local-get mb sroot)                   ;; root
    (vs.jit.wasm-builder/local-get mb svalsabs)                ;; valsAbs
    (vs.jit.wasm-builder/local-get mb si)
    (vs.jit.wasm-builder/wasm-buffer-call mb 0)                         ;; box_i32(i) → INT32 block (uni frozen funcidx 0)
    (vs.jit.wasm-builder/wasm-buffer-call mb (+ ombase 2))              ;; r.t(valsAbs, idxBlock) → element block offset
    (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-vj))                ;; vec_conj_off(root, elem) → root'
    (vs.jit.wasm-builder/local-set mb sroot)
    (vs.jit.wasm-builder/local-get mb si)
    (vs.jit.wasm-builder/i32-const mb 1)
    (vs.jit.wasm-builder/i32-add mb)
    (vs.jit.wasm-builder/local-set mb si)                      ;; i++
    (vs.jit.wasm-builder/wasm-buffer-br mb 0)                           ;; re-loop
    (vs.jit.wasm-builder/wasm-buffer-end mb)                            ;; end loop
    (vs.jit.wasm-builder/wasm-buffer-end mb)                            ;; end exit block
    (vs.jit.wasm-builder/local-get mb sroot)                   ;; native result: the new root offset
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (w5-emit-conjslab-hostleg mb node scoll svals)             ;; non-vec shapes → host u.f2
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (vs.jit.wasm-builder/wasm-buffer-else mb)
    (w5-emit-conjslab-hostleg mb node scoll svals)             ;; handle/JS-array operands → host u.f2
    (vs.jit.wasm-builder/wasm-buffer-end mb)
    (w6-mt-host)))
(defn w5-emit-objmodel-arm [mb node env name ombase]
  (cond
    (= name "__vs-conjSlabArm")                               ;; (coll vals) → Z1 conj write arm
    (if (scan-active mb)
      (w5-emit-conjslab-arm mb node env ombase (scan-base mb))
      ;; recognizer drift (no scratch reserved) → plain generic host call, value-correct
      (do (w6-emit-host-operand mb (call-arg node 0) env)
          (w6-emit-host-operand mb (call-arg node 1) env)
          (w5-emit-dcall mb (-wcoff node) (wu-fi-d2))
          (w6-mt-host)))

    (= name "__vs-hmHasArm")                                  ;; (coll k) → contains?
    (do (objmodel-emit-coll-abs mb node env)              ;; abs (-1 / ≥0)  [guard test]
        (vs.jit.wasm-builder/i32-const mb 0)
        (vs.jit.wasm-builder/i32-ge-s mb)                       ;; abs >= 0 ?
        (vs.jit.wasm-builder/if-result-i32 mb)
        ;; THEN — native reader: r.cp(abs, toKey(k)) → BOOL block offset
        (objmodel-emit-coll-abs mb node env)              ;; recompute abs  [coll_off arg]
        (objmodel-emit-key-off mb node env)               ;; toKey(k)       [key_off arg]
        (vs.jit.wasm-builder/wasm-buffer-call mb ombase)                 ;; r.cp(abs, keyOff) → BOOL block offset
        (vs.jit.wasm-builder/wasm-buffer-else mb)
        ;; ELSE — host *Arm fallback: u.f2(__vs-hmHasArm, coll, k) [boxed → result offset]
        (w6-emit-host-operand mb (call-arg node 0) env)
        (w6-emit-host-operand mb (call-arg node 1) env)
        (w5-emit-dcall mb (-wcoff node) (wu-fi-d2))
        (vs.jit.wasm-builder/wasm-buffer-end mb)
        (w6-mt-host))                                            ;; BOOL block offset (knc-decoded → JS bool)

    ;; P13 count arms (2026-07-17; hard-wired ON at P25 close).
    ;; (coll) → count. Native reader r.c(abs) (ombase+3) → INT32 count block;
    ;; w6-mt-host → jit.js fromVal-decodes to a raw JS number, value-identical to
    ;; eve.vecCount/hmCount. Arity-1 + monomorphic (vec/map, each natively
    ;; total in runtime_count). abs<0 → host *Arm fallback (wu-fi-d1).
    ;; Z1 (2026-07-25): __vs-listCount REMOVED from the trio — LAYOUT-UNSOUND.
    ;; runtime_count's T_LIST leg reads the KERNEL list layout (list.vs:
    ;; LIST_COUNT_OFF 257 after the LIST_CPS 256 cell region), but every list
    ;; Ref that can reach this arm is EVE-layout (eve/list.js: count@+4,
    ;; head ExtCID@+8) — kernel-list Refs never exist JS-side by design
    ;; (rt-wall8: knc has no list kind; kncToEve throws for lists). Measured
    ;; under the arms-on posture (VS_SLAB_ENCRYPT=0, this container):
    ;; count(list(1 2 3)) read +257 past the eve header → 0, cascading
    ;; first/pop nil (core flag1 encrypt=0: 'list first/conj' + 'pop on list
    ;; returns rest'). vec/map stay — their kernel modules ARE eve-layout
    ;; twins (verified by execution: hmGetArm/vecNth/count green under the
    ;; same posture). The eve list host arm (eve.listCount, count@+4) is the
    ;; correct total serving for every reachable operand; T4/hostless is
    ;; unaffected (this arm's guard is itself a host call — no hostless path
    ;; ever runs it). Takes effect at the next regen (slice-1 pattern: the
    ;; committed artifact is untouched by this commit).
    (or (= name "__vs-vecCount") (= name "__vs-hmCount"))
    (do (objmodel-emit-coll-abs mb node env)
        (vs.jit.wasm-builder/i32-const mb 0)
        (vs.jit.wasm-builder/i32-ge-s mb)
        (vs.jit.wasm-builder/if-result-i32 mb)
        (objmodel-emit-coll-abs mb node env)
        (vs.jit.wasm-builder/wasm-buffer-call mb (+ ombase 3))          ;; r.c(abs) → INT32 block
        (vs.jit.wasm-builder/wasm-buffer-else mb)
        (w6-emit-host-operand mb (call-arg node 0) env)
        (w5-emit-dcall mb (-wcoff node) (wu-fi-d1))
        (vs.jit.wasm-builder/wasm-buffer-end mb)
        (w6-mt-host))

    (= name "__vs-hmGetArm")                                  ;; (coll k notFound) → get, present-nil 2-call
    (do (objmodel-emit-coll-abs mb node env)              ;; abs (-1 / ≥0)  [guard test]
        (vs.jit.wasm-builder/i32-const mb 0)
        (vs.jit.wasm-builder/i32-ge-s mb)                       ;; abs >= 0 ?
        (vs.jit.wasm-builder/if-result-i32 mb)
        ;; THEN — native: present? = u.tr(r.cp(abs, toKey(k)))
        (objmodel-emit-coll-abs mb node env)              ;; abs  [coll_off arg to r.cp]
        (objmodel-emit-key-off mb node env)               ;; toKey(k)  [key_off arg to r.cp]
        (vs.jit.wasm-builder/wasm-buffer-call mb ombase)                 ;; r.cp(abs, keyOff) → BOOL block offset
        (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-tr))             ;; u.tr → raw 0/1 (present?)  [authoritative present-nil flag]
        (vs.jit.wasm-builder/if-result-i32 mb)
        ;; THEN — present: r.g(abs, toKey(k)) → value block offset (stored-nil → NIL block)
        (objmodel-emit-coll-abs mb node env)              ;; abs  [coll_off arg to r.g]
        (objmodel-emit-key-off mb node env)               ;; toKey(k)  [key_off arg to r.g]
        (vs.jit.wasm-builder/wasm-buffer-call mb (+ ombase 1))          ;; r.g(abs, keyOff) → value block offset
        (vs.jit.wasm-builder/wasm-buffer-else mb)
        ;; ELSE — absent: the notFound operand (boxed offset; via vs-get it is nil or a
        ;; real value, never JS undefined — vs-get's 2-arity normalizes to nil)
        (w6-emit-host-operand mb (call-arg node 2) env)
        (vs.jit.wasm-builder/wasm-buffer-end mb)
        (vs.jit.wasm-builder/wasm-buffer-else mb)
        ;; ELSE (abs<0) — host *Arm fallback: u.f3(__vs-hmGetArm, coll, k, notFound)
        (w6-emit-host-operand mb (call-arg node 0) env)
        (w6-emit-host-operand mb (call-arg node 1) env)
        (w6-emit-host-operand mb (call-arg node 2) env)
        (w5-emit-dcall mb (-wcoff node) (wu-fi-d3))
        (vs.jit.wasm-builder/wasm-buffer-end mb)
        (w6-mt-host))                                            ;; value block offset (knc-decoded)

    (= name "__vs-vecNthArm")                                 ;; (coll idx notFound?) → nth; 2-arg = throw-on-OOB
    (let [argc (ir-call-argc node)]                            ;; 2|3 (dispatch-screened); legs differ ONLY at OOB + fallback
      (do
        (objmodel-emit-coll-abs mb node env)              ;; abs (-1 / ≥0)  [guard test]
        (vs.jit.wasm-builder/i32-const mb 0)
        (vs.jit.wasm-builder/i32-ge-s mb)                       ;; abs >= 0 ?
        (vs.jit.wasm-builder/if-result-i32 mb)
        ;; THEN — bounds: (idx <u cnt) folds idx<0 || idx>=cnt into ONE unsigned compare
        (objmodel-emit-int-off mb node env)               ;; toInt(idx) block off
        (w5-uni-unbox-i32 mb)                        ;; raw idx  [lhs of <u]
        (objmodel-emit-coll-abs mb node env)              ;; abs  [coll_off arg to r.c]
        (vs.jit.wasm-builder/wasm-buffer-call mb (+ ombase 3))          ;; r.c(abs) → INT32 count block
        (w5-uni-unbox-i32 mb)                        ;; raw cnt  [rhs of <u]
        (vs.jit.wasm-builder/i32-lt-u mb)                       ;; idx <u cnt ?  (in-bounds)
        (vs.jit.wasm-builder/if-result-i32 mb)
        ;; THEN — in-bounds: r.t(abs, toInt(idx)) → element block offset
        (objmodel-emit-coll-abs mb node env)              ;; abs  [vec_off arg to r.t]
        (objmodel-emit-int-off mb node env)               ;; toInt(idx) block  [i_off arg to r.t]
        (vs.jit.wasm-builder/wasm-buffer-call mb (+ ombase 2))          ;; r.t(abs, idxBlock) → element block offset
        (vs.jit.wasm-builder/wasm-buffer-else mb)
        ;; ELSE — OOB: u.f2(__vs-nthOOBResolve, idx, notFound); 2-arg → u.f1(…, idx)
        ;; (ONE host arg ⇒ notFound === undefined ⇒ the byte-identical RangeError throw)
        ;; wave-6 lane K: OOB → the notFound operand itself (3-arg); the 2-arg form's JS
        ;; leg ALWAYS throws RangeError (jit_host.vs -uniNthOOBResolve) → `unreachable`.
        (if (= argc 3)
          (w6-emit-host-operand mb (call-arg node 2) env)  ;; notFound
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00))                   ;; unreachable
        (vs.jit.wasm-builder/wasm-buffer-end mb)
        (vs.jit.wasm-builder/wasm-buffer-else mb)
        ;; ELSE (abs<0) — host *Arm fallback: u.f{argc+1}(__vs-vecNthArm, coll, idx[, notFound])
        (w6-emit-host-operand mb (call-arg node 0) env)
        (w6-emit-host-operand mb (call-arg node 1) env)
        (if (= argc 3)
          (do (w6-emit-host-operand mb (call-arg node 2) env)
              (w5-emit-dcall mb (-wcoff node) (wu-fi-d3)))
          (w5-emit-dcall mb (-wcoff node) (wu-fi-d2)))
        (vs.jit.wasm-builder/wasm-buffer-end mb)
        (w6-mt-host)))                                           ;; element block offset (knc-decoded)

    (= name "__vs-vecGetArm")                                 ;; (coll k notFound) → numeric-key get
    (do (objmodel-emit-coll-abs mb node env)              ;; abs (-1 / ≥0)  [guard test]
        (vs.jit.wasm-builder/i32-const mb 0)
        (vs.jit.wasm-builder/i32-ge-s mb)                       ;; abs >= 0 ?
        (vs.jit.wasm-builder/if-result-i32 mb)
        ;; THEN — key-type guard: kb = vecKeyInt(k) (-1 for a NON-numeric key)
        (objmodel-emit-veckey-int-off mb node env)        ;; kb (INT32 block off, or -1)
        (vs.jit.wasm-builder/i32-const mb 0)
        (vs.jit.wasm-builder/i32-ge-s mb)                       ;; kb >= 0 ?  (numeric key)
        (vs.jit.wasm-builder/if-result-i32 mb)
        ;; THEN — numeric key, bounds: (idx <u cnt)
        (objmodel-emit-veckey-int-off mb node env)        ;; kb block off
        (w5-uni-unbox-i32 mb)                        ;; raw idx  [lhs of <u]
        (objmodel-emit-coll-abs mb node env)              ;; abs  [coll_off arg to r.c]
        (vs.jit.wasm-builder/wasm-buffer-call mb (+ ombase 3))          ;; r.c(abs) → INT32 count block
        (w5-uni-unbox-i32 mb)                        ;; raw cnt  [rhs of <u]
        (vs.jit.wasm-builder/i32-lt-u mb)                       ;; idx <u cnt ?
        (vs.jit.wasm-builder/if-result-i32 mb)
        ;; THEN — in-bounds: r.t(abs, vecKeyInt(k)) → element block offset
        (objmodel-emit-coll-abs mb node env)              ;; abs  [vec_off arg to r.t]
        (objmodel-emit-veckey-int-off mb node env)        ;; kb block  [i_off arg to r.t]
        (vs.jit.wasm-builder/wasm-buffer-call mb (+ ombase 2))          ;; r.t(abs, kbBlock) → element block offset
        (vs.jit.wasm-builder/wasm-buffer-else mb)
        ;; ELSE — OOB int key: notFound (vecGetArm NEVER throws — OOB → notFound)
        (w6-emit-host-operand mb (call-arg node 2) env)
        (vs.jit.wasm-builder/wasm-buffer-end mb)
        (vs.jit.wasm-builder/wasm-buffer-else mb)
        ;; ELSE — NON-numeric key: notFound (without touching the vec)
        (w6-emit-host-operand mb (call-arg node 2) env)
        (vs.jit.wasm-builder/wasm-buffer-end mb)
        (vs.jit.wasm-builder/wasm-buffer-else mb)
        ;; ELSE (abs<0) — host *Arm fallback: u.f3(__vs-vecGetArm, coll, k, notFound)
        (w6-emit-host-operand mb (call-arg node 0) env)
        (w6-emit-host-operand mb (call-arg node 1) env)
        (w6-emit-host-operand mb (call-arg node 2) env)
        (w5-emit-dcall mb (-wcoff node) (wu-fi-d3))
        (vs.jit.wasm-builder/wasm-buffer-end mb)
        (w6-mt-host))                                            ;; element block offset (knc-decoded)

    :else (vs.jit-wasm/__vs-w-gap)))                            ;; unreachable (callee? gated) — defensive

;; push an ANODE field operand: child/val/str ride the slab as an offset (intern a
;; string-literal, box a raw int, pass an offset through) — exactly w6-emit-host-operand.
(defn w5-anode-push-field [mb node env]
  (w6-emit-host-operand mb node env))

;; push a NULLABLE 'ref' NODE slot (IRDef.meta today): the operand is a child
;; NODE offset OR nil, and the slot's null encoding is the SCALAR 0 —
;; kernel_native_coll.js:944-957 `nodeField`, which reads a 'ref' slot as
;; absent IFF it is 0. Executed, not cited: test #4 of
;; test/v_ir_child_slot_garble_test.mjs builds both shapes with knc.nodeCreate
;; and measures nodeField(meta) → null on slot 0, → the offset on a NIL-box
;; address (i.e. the def reads as HAVING meta).
;;
;; THE DEFECT (b12-gen20, MEASURED on C★ b4057385: 5 boxed slots / 5 IRDefs).
;; The plain push above is a bare w6-emit-host-operand, which has no nil
;; normalization, so an in-wasm `nil` reaches the slot as a BLOCK ADDRESS:
;; a nil literal emits i32.const 0 at mt 0x7f (:383), and coercing that into a
;; host slot under a boolbox frame mints the CANONICAL NIL block rather than
;; box_i32(0) (w5-emit-as, :3204 arm) — the 0xeaeaeaea the probe found. The
;; other two nullable slot KINDS already normalize (i32n → k.uz "NIL/0 → 0",
;; below; bool → u.tr "nil/false → 0"); the nullable REF kind had no pusher at
;; all. That absence IS the bug — not ir.vs, which passes literal `nil` and is
;; semantically right.
;;
;; WHY THIS MECHANISM (the choice, recorded at the line). Two were available:
;;   (a) THIS — normalize at the slot push, holding the operand in a scratch
;;       local. Blast radius = the slots that opt in.
;;   (b) a per-branch RAW target in the IF emitter. Rejected: it changes type
;;       propagation for every conditional in every module, and the join rule
;;       it would have to special-case (host ∨ 0x7f → host) is the same rule
;;       three other emit arms depend on.
;; Rewriting the value in ir.vs is NOT a third option — a literal 0 there is
;; box_i32'd by w6-emit-host-operand (:7924) into an INT32 box, a second wrong
;; shape; and k.uz cannot serve a ref slot because unbox_i32n_off returns 0 for
;; ANY non-INT32 block (kernel_native_coll.js:1770), which would zero a live
;; IRMap.
;;
;; NO NEW LOCAL, NO NEW MARK BRIDGE. wasm has no `dup`, so testing the operand
;; and still storing it needs it twice — but wuni-local-bytes ALREADY reserves
;; "ONE i32 truthiness scratch AFTER the numbox (index = numbox+1, derived — no
;; new mark bridge)" for w5-emit-test's native decode. This reuses that slot at
;; the same derived index, so no framer declares anything new and no local
;; index moves. The two uses cannot interleave: w6-emit-host-operand below
;; RETURNS with the operand on the stack — any w5-emit-test inside it (the
;; `(if meta …)` test itself) has finished with the scratch before the tee.
;; A frame that never marked numbox reads -1 ⇒ s = 0 ⇒ the (< s 1) guard keeps
;; the old shape, exactly as w5-emit-box-num-runtime does.
;;
;; SEQUENCE (armed): operand → [off]; tee/get → [off, off]; i32.load @+0 →
;; [off, word0]; const NIL, i32.ne → [off, notNil∈{0,1}]; i32.mul → the offset
;; when it is a real node, 0 when it is the NIL block. off = 0 is safe: address
;; 0 is in-bounds linear memory (garbage read), and 0 * anything is 0.
;; Semantics proven by EXECUTION against a hand-assembled module carrying this
;; exact opcode sequence — stage B of v_ir_refslot_nil_pusher_test.mjs — which
;; is what "proven-where-provable" means while the emitter itself is walled.
(defn w5-anode-push-ref-n [mb node env]
  (let [s (+ (numbox-scratch mb) 1)]         ;; derived truthiness scratch
    (if (or (not (refslot-nilnorm mb)) (< s 1))
      (w5-anode-push-field mb node env)             ;; FENCE / unmarked frame → byte-identical
      (do
        (w6-emit-host-operand mb node env)                        ;; [off]
        (vs.jit.wasm-builder/local-tee mb s)                      ;; [off]        s := off
        (vs.jit.wasm-builder/local-get mb s)                      ;; [off, off]
        (vs.jit.wasm-builder/i32-load mb 2 0)                     ;; [off, word0]
        (vs.jit.wasm-builder/i32-const mb -353703190)             ;; NIL 0xeaeaeaea
        (vs.jit.wasm-builder/i32-ne mb)                           ;; [off, notNil]
        (vs.jit.wasm-builder/i32-mul mb)                          ;; [off | 0]
        :ok))))

;; push an i32 ANODE field (var/var-ref/local id/slot): emit the operand (a boxed-int
;; offset), then INLINE-unbox (off+16 i32.load) → raw i32 the ANODE slot stores (the gap
;; the R1 test proves; value-identical to runtime_unbox_i32, no import).
(defn w5-anode-push-i32 [mb node env]
  (w6-emit-host-operand mb node env)
  (w5-uni-unbox-i32 mb))

;; push a NULLABLE i32 (i32n) ANODE field (mkLoop budget / mkFnMulti selfSlot): the operand
;; is a box_i32 OR a NIL block (or 0). The inline off+16 unbox (w5-anode-push-i32) is NOT
;; nil-safe (loads garbage on NIL → a spurious nonzero i32n → reads back as a bogus number
;; instead of null). Route through k.uz (unbox_i32n_off, funcidx fncbase+3): box_i32 → @+16,
;; NIL/0 → 0 (the i32n null sentinel). GATED: fn-ctor-fi ≥ 0 means the fnc block (incl. k.uz)
;; is imported (a body with any anode-ctor). Emit the operand offset, then call k.uz.
(defn w5-anode-push-i32n [mb node env]
  (w6-emit-host-operand mb node env)
  (vs.jit.wasm-builder/wasm-buffer-call mb (+ (fn-ctor-fi mb) 3)))

;; push a BOOL ANODE field (mkFnArity variadic) as a RAW 0/1. The operand is a kernel BOOL
;; slab block (or NIL) — NOT a box_i32 — so w5-anode-push-i32's off+16 unbox would read the
;; wrong word. Route the offset through u.tr (wu-fi-tr, the truthy import): nil/false → 0,
;; anything else → 1 — exactly the `bool` slot's 0/1 domain. This mirrors w5-emit-test's
;; host-offset truthiness decode (jit_wasm.vs:5277). Used by the mkFnArity arm.
(defn w5-anode-push-bool [mb node env]
  (w6-emit-host-operand mb node env)
  (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-tr)))

;; ── #30 P24 Wave-A: IR-node ctor recognizer + emit (the wasm-leg mirror of the
;; jit.vs $.irNode twins). REUSES the ANODE ac-import machinery: ac1-5 are
;; typeKey-agnostic (jit_host.js io.k), so an IR ctor is `k.acN(<NODE typeKey>,
;; slots…)` — same acbase/anode-ctor-fi as ANODE. Operand idioms mirror the proven
;; w5-emit-anode-ctor arms EXACTLY: child → w5-anode-push-field; FORM_VEC (list) →
;; w5-emit-as 0x7f (RAW, never box); scalar i32 → w5-anode-push-i32 (inline @+16
;; unbox). The IR names ALSO live in jit_host.js _ANODE_CTOR_CALLEES so the
;; import-decision (__vs_w_body_has_anode_ctor) trips for ir.vs bodies.
(defn w5-ir-ctor-callee? [name]
  (or (= name "__vs-irThrowCreate") (= name "__vs-irJsAwaitCreate")
      (= name "__vs-irDoCreate") (= name "__vs-irRecurCreate")
      (= name "__vs-irVectorCreate") (= name "__vs-irSetCreate")
      (= name "__vs-irLocalCreate") (= name "__vs-irSymRefCreate")
      (= name "__vs-irVarRefCreate") (= name "__vs-irIfCreate")
      (= name "__vs-irSetBangCreate") (= name "__vs-irCallCreate")
      (= name "__vs-irMapCreate") (= name "__vs-irLetCreate")
      (= name "__vs-irLetfnCreate") (= name "__vs-irJsStarCreate")
      (= name "__vs-irNsCreate") (= name "__vs-irNewCreate")
      (= name "__vs-irInteropCreate") (= name "__vs-irDefCreate")
      (= name "__vs-irTryCreate") (= name "__vs-irLoopCreate")
      (= name "__vs-irCatchCreate")))   ;; unit 16: IRCatch [bindSlot(i32), body(child)]

(defn w5-emit-ir-ctor [mb node env name acbase]
  (let [ac1 acbase ac2 (+ acbase 1) ac3 (+ acbase 2) ac4 (+ acbase 3)
        a0  (call-arg node 0)]
    (cond
      ;; ── ac1 single-child (expr) — mirror mkThrow/mkJsAwait ──
      (= name "__vs-irThrowCreate")            ;; IRThrow [expr(child)]
      (do (vs.jit.wasm-builder/i32-const mb 0x4e544852)
          (w5-anode-push-field mb a0 env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      (= name "__vs-irJsAwaitCreate")          ;; IRJsAwait [expr(child)]
      (do (vs.jit.wasm-builder/i32-const mb 0x4e415754)
          (w5-anode-push-field mb a0 env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      ;; ── ac1 single FORM_VEC (children list) — mirror mkDo/mkRecur/nodeVector/nodeSet ──
      (= name "__vs-irDoCreate")               ;; IRDo [forms(children)]
      (do (vs.jit.wasm-builder/i32-const-int mb 0x4e444f20)
          (w5-emit-as mb a0 env 0x7f)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      (= name "__vs-irRecurCreate")            ;; IRRecur [args(children)]
      (do (vs.jit.wasm-builder/i32-const mb 0x4e524543)
          (w5-emit-as mb a0 env 0x7f)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      (= name "__vs-irVectorCreate")           ;; IRVector [items(children)]
      (do (vs.jit.wasm-builder/i32-const mb 0x4e564543)
          (w5-emit-as mb a0 env 0x7f)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      (= name "__vs-irSetCreate")              ;; IRSet [items(children)]
      (do (vs.jit.wasm-builder/i32-const mb 0x4e534554)
          (w5-emit-as mb a0 env 0x7f)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      ;; ── ac1 single scalar i32 — mirror nodeLocal/nodeVar/mkVarRef i32 slot ──
      (= name "__vs-irLocalCreate")            ;; IRLocal [slot(i32)]
      (do (vs.jit.wasm-builder/i32-const mb 0x4e4c4f43)
          (w5-anode-push-i32 mb a0 env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      (= name "__vs-irSymRefCreate")           ;; IRSymRef [internId(i32)]
      (do (vs.jit.wasm-builder/i32-const mb 0x4e53594d)
          (w5-anode-push-i32 mb a0 env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      (= name "__vs-irVarRefCreate")           ;; IRVarRef [internId(i32)]
      (do (vs.jit.wasm-builder/i32-const mb 0x4e565246)
          (w5-anode-push-i32 mb a0 env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      ;; ── ac3 three children — mirror mkIf ──
      (= name "__vs-irIfCreate")               ;; IRIf [test(child), then(child), else(child)]
      (do (vs.jit.wasm-builder/i32-const-int mb 0x4e494620)
          (w5-anode-push-field mb a0 env)
          (w5-anode-push-field mb (call-arg node 1) env)
          (w5-anode-push-field mb (call-arg node 2) env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac3) (w6-mt-host))
      ;; ── ac2 two children — mirror mkSetBang ──
      (= name "__vs-irSetBangCreate")          ;; IRSetBang [target(child), val(child)]
      (do (vs.jit.wasm-builder/i32-const mb 0x4e534221)
          (w5-anode-push-field mb a0 env)
          (w5-anode-push-field mb (call-arg node 1) env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      ;; ── ac2 i32 + child — IRCatch (bug pass unit 16, 2026-09-19): the NCAT row ir.vs's catch-vec
      ;; builder needed (emit-catches-raw); bindSlot is a raw i32 slot like IRDef's nameId ──
      (= name "__vs-irCatchCreate")            ;; IRCatch [bindSlot(i32), body(child)]
      (do (vs.jit.wasm-builder/i32-const mb 0x4e434154)
          (w5-anode-push-i32 mb a0 env)
          (w5-anode-push-field mb (call-arg node 1) env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      ;; ── ac2 child + FORM_VEC — mirror mkCall ──
      (= name "__vs-irCallCreate")             ;; IRCall [fn(child), args(children)]
      (do (vs.jit.wasm-builder/i32-const mb 0x4e43414c)
          (w5-anode-push-field mb a0 env)
          (w5-emit-as mb (call-arg node 1) env 0x7f)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      (= name "__vs-irJsStarCreate")           ;; IRJsStar [template(child), args(children)]
      (do (vs.jit.wasm-builder/i32-const-int mb 0x4e4a5320)
          (w5-anode-push-field mb a0 env)
          (w5-emit-as mb (call-arg node 1) env 0x7f)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      ;; ── ac2 two FORM_VEC — mirror nodeMap ──
      (= name "__vs-irMapCreate")              ;; IRMap [keys(children), vals(children)]
      (do (vs.jit.wasm-builder/i32-const-int mb 0x4e4d4150)
          (w5-emit-as mb a0 env 0x7f)
          (w5-emit-as mb (call-arg node 1) env 0x7f)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      ;; ── ac2 FORM_VEC + child — bindings(FORM_VEC), body(child) ──
      (= name "__vs-irLetCreate")              ;; IRLet [bindings(children), body(child)]
      (do (vs.jit.wasm-builder/i32-const mb 0x4e4c4554)
          (w5-emit-as mb a0 env 0x7f)
          (w5-anode-push-field mb (call-arg node 1) env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      (= name "__vs-irLetfnCreate")            ;; IRLetfn [bindings(children), body(child)]
      (do (vs.jit.wasm-builder/i32-const mb 0x4e4c464e)
          (w5-emit-as mb a0 env 0x7f)
          (w5-anode-push-field mb (call-arg node 1) env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      ;; ── ac1 single scalar i32 — ns [nameId(i32)] ──
      (= name "__vs-irNsCreate")               ;; IRNs [nameId(i32)]
      (do (vs.jit.wasm-builder/i32-const-int mb 0x4e4e5320)
          (w5-anode-push-i32 mb a0 env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      ;; ── ac2 i32 + FORM_VEC — new [classId(i32), args(children)] ──
      (= name "__vs-irNewCreate")              ;; IRNew [classId(i32), args(children)]
      (do (vs.jit.wasm-builder/i32-const mb 0x4e4e4557)
          (w5-anode-push-i32 mb a0 env)
          (w5-emit-as mb (call-arg node 1) env 0x7f)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      ;; ── ac3 i32 + child + ref — def [nameId(i32), init(child), meta(ref = IRMap node)] ──
      (= name "__vs-irDefCreate")              ;; IRDef [nameId(i32), init(child), meta(ref)]
      (do (vs.jit.wasm-builder/i32-const mb 0x4e444546)
          (w5-anode-push-i32 mb a0 env)
          (w5-anode-push-field mb (call-arg node 1) env)
          ;; b12-gen20: meta is the NULLABLE ref (ir.vs:348-350 passes literal
          ;; nil when the def carries none). FENCED — unarmed this reduces to
          ;; w5-anode-push-field, so these bytes are unchanged at this tip.
          (w5-anode-push-ref-n mb (call-arg node 2) env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac3) (w6-mt-host))
      ;; ── ac4 i32 + child + i32 + FORM_VEC — interop [kind(i32), target(child), nameId(i32), args(children)] ──
      (= name "__vs-irInteropCreate")          ;; IRInterop [kind(i32), target(child), nameId(i32), args(children)]
      (do (vs.jit.wasm-builder/i32-const mb 0x4e494e54)
          (w5-anode-push-i32 mb a0 env)
          (w5-anode-push-field mb (call-arg node 1) env)
          (w5-anode-push-i32 mb (call-arg node 2) env)
          (w5-emit-as mb (call-arg node 3) env 0x7f)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac4) (w6-mt-host))
      ;; ── ac3 body(child) + catches(FORM_VEC) + finally(child) — try ──
      (= name "__vs-irTryCreate")              ;; IRTry [body(child), catches(children), finally(child)]
      (do (vs.jit.wasm-builder/i32-const mb 0x4e545259)
          (w5-anode-push-field mb a0 env)
          (w5-emit-as mb (call-arg node 1) env 0x7f)
          (w5-anode-push-field mb (call-arg node 2) env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac3) (w6-mt-host))
      ;; ── ac3 bindings(FORM_VEC) + body(child) + budget(i32) — loop (budget i32n; number from analyzer) ──
      (= name "__vs-irLoopCreate")             ;; IRLoop [bindings(children), body(child), budget(i32n)]
      (do (vs.jit.wasm-builder/i32-const-int mb 0x4e4c5020)
          (w5-emit-as mb a0 env 0x7f)
          (w5-anode-push-field mb (call-arg node 1) env)
          (w5-anode-push-i32 mb (call-arg node 2) env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac3) (w6-mt-host))
      :else (w6-mt-host))))

;; push a FORM_VEC ANODE slot (children / items / keys / vals / args / catches /
;; bindings / arities): ONE slot holding the FORM-list offset. The operand reaches
;; this push in one of two reps, decided by the PRODUCER's leg, never by this site:
;;   * a RAW FORM offset — the .vs producer of the Act 1 A9 unit-2 flip
;;     (vs--form-vec = vs.analyzer-scope/form-vec-from-acc, 45c40da98 + 1134e2540):
;;     in a wic frame a sibling result types as the host OFFSET, and the former
;;     `w5-emit-as … 0x7f` coercion here unboxed it at +16 — the FORM block's COUNT
;;     word. MEASURED 2026-09-14 on the bake-#9 pair (the first pair to EMIT the
;;     flipped analyzer): every children slot held the child count (Node WASI dump
;;     of the analyzed tree: ('LACA' [fn, 2]) for (+ x 1)), so vs-emit-children
;;     handed 2 to the u.mn map dispatcher, whose totality tail trapped `unreachable`
;;     on every corpus file and the finish-line program — the whole ir stage.
;;   * a box_i32 whose payload is the vector — the u-leg __vs-mkFormVec arm ($mkfv,
;;     box_i32(mv …)) the pre-flip analyzer called at these sites (mkFnArity's params
;;     still does), which the unconditional +16 unbox served by construction.
;; Discriminate at runtime on the +0 word — the box marker, exactly as
;; w6-emit-host-operand-unboxed does — box → payload@+16, anything else → itself,
;; holding the operand in the frame's derived scratch local so it is EVALUATED ONCE
;; (the children producer analyzes its forms; the re-emitting helper above would
;; analyze them three times). Same gate as w5-anode-push-ref-n: a frame without the
;; derived scratch keeps the exact former bytes.
(defn w5-anode-push-fv [mb node env]
  (let [s (+ (numbox-scratch mb) 1)]         ;; derived scratch (the ref-n precedent)
    (if (or (not (refslot-nilnorm mb)) (< s 1))
      (w5-emit-as mb node env 0x7f)                 ;; unmarked frame → byte-identical
      (let [mt (w5-emit-typed mb node env)]         ;; [v]
        (if (= mt 0x7f)
          :ok                                       ;; already the raw offset (wb-cluster ABI)
          (do
            (w5-coerce mb mt (w6-mt-host))                    ;; [off]
            (vs.jit.wasm-builder/local-tee mb s)              ;; [off]        s := off
            (vs.jit.wasm-builder/i32-load mb 2 0)             ;; [word0]
            (vs.jit.wasm-builder/i32-const mb -791621423)     ;; 0xd0d0d0d1 (signed): box marker
            (vs.jit.wasm-builder/i32-eq mb)                   ;; [isBox]
            (vs.jit.wasm-builder/if-result-i32 mb)
            (vs.jit.wasm-builder/local-get mb s)
            (vs.jit.wasm-builder/i32-load mb 2 16)            ;; box → payload (the vector)
            (vs.jit.wasm-builder/wasm-buffer-else mb)
            (vs.jit.wasm-builder/local-get mb s)              ;; the raw FORM offset
            (vs.jit.wasm-builder/wasm-buffer-end mb)
            :ok))))))

(defn w5-emit-anode-ctor [mb node env name acbase]
  (let [ac1 acbase ac2 (+ acbase 1) ac3 (+ acbase 2) ac4 (+ acbase 3) ac5 (+ acbase 4) amc (+ acbase 5)
        a0  (call-arg node 0)]
    (cond
      ;; ── no-unbox shapes (child/val/str fields only) ──
      (= name "__vs-mkLiteralNode")           ;; literal [value(val)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-literal))
          (w5-anode-push-field mb a0 env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      ;; Act 1 closing batch (2026-09-12): quote [form(aux -> slot 0)]. The operand is the
      ;; reader FORM (a slab offset on this leg — (__vs-formNth form 1)); it rides the slot
      ;; the Node leg leaves as the aux placeholder, so the record layout is unchanged.
      (= name "__vs-mkQuoteNode")              ;; quote [form(aux -> slot 0)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-quote))
          (w5-anode-push-field mb a0 env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      ;; ── list-bearing shape: do [forms(children = a FORM_VEC offset)] ──
      ;; #30 L-ANALYZER Increment B (vs-body). The `forms` operand is ALREADY a slab
      ;; FORM_VEC offset — the co-resident vs-analyze-children sibling returns it as a
      ;; RAW i32 (the wb-cluster member ABI is (i32^arity)→i32, so the offset stays a
      ;; bare i32 on the wasm stack). It is the children-LIST slot itself (ANODE_DO's
      ;; single 'children' field is ONE slot holding the FORM-list offset, NOT spread),
      ;; so push it RAW (w5-emit-as … 0x7f — NOT w5-anode-push-field, which would box a
      ;; raw int into a fresh INT32 block and destroy the FORM_VEC identity) and hand it
      ;; straight to anodeCtor1 as slot 0. No formVecCreate (the list is pre-built), no
      ;; tv/fv (the offset never leaves the wasm stack) — the exact §STATUS wall seam.
      (= name "__vs-mkDo")                     ;; do [forms(children)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-do))
          (w5-anode-push-fv mb a0 env)         ;; the FORM_VEC offset (raw form, or a box's payload)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      ;; #30 B6-U6a (wave-2): recur [args(children)] — IDENTICAL to mkDo. Sole arg is the
      ;; co-resident vs-analyze-children FORM_VEC offset (analyzer.vs:346), pushed RAW (0x7f
      ;; — NEVER the boxing field-marshal) into ANODE_RECUR slot 0 (ac1). Unblocked by M1+M3.
      (= name "__vs-mkRecur")                  ;; recur [args(children)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-recur))
          (w5-anode-push-fv mb a0 env)         ;; the FORM_VEC offset (raw form, or a box's payload)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      ;; #30 B6-U6b (wave-2): vector/set [items(children)] — same mkDo template, ac1. The
      ;; items operand is a co-resident FORM_VEC (vs-analyze-vector/-set now mkFormVec-wrap it),
      ;; pushed RAW into ANODE_VECTOR/SET slot 0.
      (= name "__vs-nodeVector")               ;; vector [items(children)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-vector))
          (w5-anode-push-fv mb a0 env)         ;; the FORM_VEC offset (raw form, or a box's payload)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      (= name "__vs-nodeSet")                  ;; set [items(children)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-set))
          (w5-anode-push-fv mb a0 env)         ;; the FORM_VEC offset (raw form, or a box's payload)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      ;; #30 B6-U6c (wave-2): args-bearing call/interop. The args slot is the co-resident
      ;; analyzeChildren FORM_VEC pushed RAW (0x7f); the non-list slots via w5-anode-push-field.
      (= name "__vs-mkCall")                   ;; call [fn(child), args(children)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-call))
          (w5-anode-push-field mb a0 env)                      ;; fn (child)
          (w5-anode-push-fv mb (call-arg node 1) env)   ;; args FORM_VEC
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      (= name "__vs-mkInterop")                ;; interop [method(str), target(child), args(children)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-interop))
          (w5-anode-push-field mb a0 env)                      ;; method (str)
          (w5-anode-push-field mb (call-arg node 1) env) ;; target (child)
          (w5-anode-push-fv mb (call-arg node 2) env)   ;; args FORM_VEC
          (vs.jit.wasm-builder/wasm-buffer-call mb ac3) (w6-mt-host))
      ;; #30 B6-U6d (wave-2): map [keys(children), vals(children)] — TWO FORM_VEC slots, ac2.
      (= name "__vs-nodeMap")                  ;; map [keys(children), vals(children)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-map))
          (w5-anode-push-fv mb a0 env)                         ;; keys FORM_VEC
          (w5-anode-push-fv mb (call-arg node 1) env)   ;; vals FORM_VEC
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      ;; #30 B6-U6e (wave-4): new [class(str), args(children)] — args-bearing, ac2 (like mkCall).
      (= name "__vs-mkNew")                    ;; new [class(str), args(children)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-new))
          (w5-anode-push-field mb a0 env)                      ;; class (str)
          (w5-anode-push-fv mb (call-arg node 1) env)   ;; args FORM_VEC
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      ;; P7 Group B: try [body(child), catches(children FORM_VEC), finally(child)] → ac3.
      ;; WALL 3 (census §7.13; measured 2026-08-12): `finally` is NULLABLE —
      ;; analyzer.vs vs-try passes literal nil when the form has no finally
      ;; clause, and the plain push-field stored the canonical NIL BLOCK
      ;; address (nonzero) in the child slot. The decode side (core_host
      ;; _anodeChildView / knc -faChild) treats only 0 as absent, so the nil
      ;; fin decoded as a truthy shape-less view {op:null} and the vs.ir leg
      ;; threw `emitIR: unknown op ""`. Same class + same cure as IRDef.meta
      ;; (b12-gen20): route through the nullable-ref pusher (NIL → 0).
      (= name "__vs-mkTry")                    ;; try [body(child), catches(children), finally(child)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-try))
          (w5-anode-push-field mb a0 env)                      ;; body (child)
          (w5-anode-push-fv mb (call-arg node 1) env)   ;; catches FORM_VEC
          ;; WALL 3 (2026-08-13, MEASURED against the seed-free re-baked pair):
          ;; finally is the NULLABLE ref (analyzer.vs:846 loops `fin` from
          ;; literal nil; a no-finally catch form leaves it nil). The bare
          ;; push-field stored the CANONICAL NIL block (0xeaeaeaea @+0) in the
          ;; slot; the view side treats absent as slot==0 only, so the truthy
          ;; NIL view crossed into vs-emit-ir-inner → `emitIR: unknown op ""`.
          ;; Same b12-gen20 class + fix as IRDef.meta (:9613).
          (w5-anode-push-ref-n mb (call-arg node 2) env) ;; finally (nullable ref: nil→0)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac3) (w6-mt-host))
      ;; P7 Group B: js* [template(str), args(children FORM_VEC)] → ac2 (mkNew template).
      (= name "__vs-mkJsStar")                 ;; js* [template(str), args(children)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-jsstar))
          (w5-anode-push-field mb a0 env)                      ;; template (str)
          (w5-anode-push-fv mb (call-arg node 1) env)   ;; args FORM_VEC
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      ;; P7 Slice-2: interop-prop-sym [prop(str)] → ac1.
      (= name "__vs-nodeInteropProp")          ;; interop-prop-sym [prop(str)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-iprsym))
          (w5-anode-push-field mb a0 env)                      ;; prop (str)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      ;; P7 Slice-2: interop-method-sym [method(str)] → ac1.
      (= name "__vs-nodeInteropMethod")        ;; interop-method-sym [method(str)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-imsym))
          (w5-anode-push-field mb a0 env)                      ;; method (str)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      ;; #30 B6-U6f (wave-4): def [name(str), nameId(i32), init(child), meta(metamap), defName(str)].
      ;; meta operand (JS-object handle / nil) → amc → flat FORM-map slot; defName = name (pushed
      ;; twice — arg 0 reused as slot 4). 5 ready offsets → ac5.
      (= name "__vs-mkDef")                    ;; def (5-slot, meta via amc)
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-def))
          (w5-anode-push-field mb a0 env)                       ;; name (str)        — slot 0
          (w5-anode-push-i32   mb (call-arg node 1) env) ;; nameId (i32 unbox) — slot 1
          (w5-anode-push-field mb (call-arg node 2) env) ;; init (child)       — slot 2
          (w5-emit-as mb (call-arg node 3) env 0x7f)     ;; meta operand (handle/nil), RAW
          (vs.jit.wasm-builder/wasm-buffer-call mb amc)                  ;; → FORM-map offset  — slot 3
          (w5-anode-push-field mb a0 env)                       ;; defName = name     — slot 4
          (vs.jit.wasm-builder/wasm-buffer-call mb ac5) (w6-mt-host))
      (= name "__vs-nodeJsVar")               ;; js-var [name(str)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-jsvar))
          (w5-anode-push-field mb a0 env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      (= name "__vs-mkSetBang")               ;; set! [target(child), val(child)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-setbang))
          (w5-anode-push-field mb a0 env)
          (w5-anode-push-field mb (call-arg node 1) env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      (= name "__vs-mkInteropProp")           ;; interop-prop [prop(str), target(child)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-interopprp))
          (w5-anode-push-field mb a0 env)
          (w5-anode-push-field mb (call-arg node 1) env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      (= name "__vs-mkIf")                    ;; if [test(child), then(child), else(child)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-if))
          (w5-anode-push-field mb a0 env)
          (w5-anode-push-field mb (call-arg node 1) env)
          (w5-anode-push-field mb (call-arg node 2) env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac3) (w6-mt-host))
      ;; ── i32-bearing shapes (arg0 = id/slot → inline unbox; arg1 = name(str)) ──
      (= name "__vs-nodeVar")                 ;; var [id(i32), name(str)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-var))
          (w5-anode-push-i32 mb a0 env)
          (w5-anode-push-field mb (call-arg node 1) env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      (= name "__vs-mkVarRef")                ;; var-ref [id(i32), name(str)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-varref))
          (w5-anode-push-i32 mb a0 env)
          (w5-anode-push-field mb (call-arg node 1) env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      (= name "__vs-nodeLocal")               ;; local [slot(i32), name(str)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-local))
          (w5-anode-push-i32 mb a0 env)
          (w5-anode-push-field mb (call-arg node 1) env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      ;; ── B6-U4: no-list single-child shapes (expr arrives as a bottom-up ANODE child
      ;; offset — same operand class as mkIf's children; NO list operand, no §3a wall) ──
      (= name "__vs-mkThrow")                  ;; throw [expr(child)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-throw))
          (w5-anode-push-field mb a0 env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      (= name "__vs-mkJsAwait")                ;; js-await [expr(child)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-jsawait))
          (w5-anode-push-field mb a0 env)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac1) (w6-mt-host))
      ;; ── B6-U5b: catch [type(str), bind(str), bindSlot(i32), body(child)] — 4 fixed
      ;; slots, NO list. ac4 = acbase+3 (the conditional 4th k.ac import, runtime_abi.vs).
      ;; bindSlot unboxed inline (w5-anode-push-i32, off+16) like var/local; the rest are
      ;; str-leaf / child offsets (w5-anode-push-field). ──
      (= name "__vs-mkCatch")                  ;; catch [type(str), bind(str), bindSlot(i32), body(child)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-catch))
          (w5-anode-push-field mb a0 env)                      ;; type (str)
          (w5-anode-push-field mb (call-arg node 1) env) ;; bind (str)
          (w5-anode-push-i32   mb (call-arg node 2) env) ;; bindSlot (i32, unbox)
          (w5-anode-push-field mb (call-arg node 3) env) ;; body (child)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac4) (w6-mt-host))
      ;; ── #30 B2/B6 let-path: binding record [slot(i32), name(str), init(child), rest(0)]
      ;; — the ANODE_BINDING 4-slot block. anodeBindingCreate ≡ anodeCtor4(ANODE_BINDING,…)
      ;; (both formCreate over 4 raw i32 slots, byte-identical), so this grounds via the SAME
      ;; fixed ac4 as mkCatch. slot unboxed inline (off+16); name a STRING_LEAF via push-field
      ;; (same class as mkCatch type/bind); init a child offset via push-field — vs-let-bind!'s
      ;; `init (vs-analyze …)` is a CALL result → box_i32(offset) at the slot, NORMALIZED on read
      ;; by anodeBindingInit→_anodeChildOff (the 'child'-kind rule; the WAVE-6 wall, fixed
      ;; read-side); rest a const 0. Used ONLY by vs-let-bind! (let/loop) → pushChild/mkFormVec acc.
      (= name "__vs-mkBinding")                ;; binding [slot(i32), name(str), init(child), rest=0]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-binding))
          (w5-anode-push-i32   mb a0 env)                       ;; slot (i32, unbox off+16)
          (w5-anode-push-field mb (call-arg node 1) env) ;; name (str-leaf)
          (w5-anode-push-field mb (call-arg node 2) env) ;; init (child; box_i32(off) normalized on read via anodeBindingInit→_anodeChildOff)
          (vs.jit.wasm-builder/i32-const mb 0)                  ;; rest = 0 (const)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac4) (w6-mt-host))
      ;; ── #30 B2/B6 fn-path: fn-PARAMETER binding records → the SAME ANODE_BINDING ac4 as
      ;; mkBinding, but params have NO init (init=0 const) so the box_i32-of-offset init issue
      ;; (the WAVE-6 wall) does NOT apply — the init slot is a plain const 0. mkParam is
      ;; [slot(i32), name(str), init=0, rest=0]; mkParamRest is the same with rest=1. slot
      ;; unboxed inline (off+16); name a STRING_LEAF via push-field (same class as mkBinding's
      ;; name — push-FIELD, not push-child); init/rest const i32. Used ONLY by vs-fn-arity →
      ;; pushChild/mkFormVec params accumulator. ──
      (= name "__vs-mkParam")                  ;; param [slot(i32), name(str), init=0, rest=0]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-binding))
          (w5-anode-push-i32   mb a0 env)                       ;; slot (i32, unbox off+16)
          (w5-anode-push-field mb (call-arg node 1) env) ;; name (str-leaf)
          (vs.jit.wasm-builder/i32-const mb 0)                  ;; init = 0 (const; params have no init)
          (vs.jit.wasm-builder/i32-const mb 0)                  ;; rest = 0 (const)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac4) (w6-mt-host))
      (= name "__vs-mkParamRest")              ;; rest-param [slot(i32), name(str), init=0, rest=1]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-binding))
          (w5-anode-push-i32   mb a0 env)                       ;; slot (i32, unbox off+16)
          (w5-anode-push-field mb (call-arg node 1) env) ;; name (str-leaf)
          (vs.jit.wasm-builder/i32-const mb 0)                  ;; init = 0 (const; params have no init)
          (vs.jit.wasm-builder/i32-const mb 1)                  ;; rest = 1 (const)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac4) (w6-mt-host))
      ;; ── #30 B2/B6 letfn-path: slot-name binding [slot(i32), name(str), init=0, rest=0] → the
      ;; SAME ANODE_BINDING ac4 as mkParam — IDENTICAL emit. A letfn slot-name has no init yet
      ;; (init=0 const; back-filled by __vs-setInit pass 2, an in-place anodeBindingSetInit on the
      ;; interpreter leg). slot unboxed inline (off+16); name a STRING_LEAF via push-field; init/rest
      ;; const i32. Used ONLY by vs-letfn → pushChild/mkFormVec bindings accumulator. ──
      (= name "__vs-mkSlotName")               ;; slot-name [slot(i32), name(str), init=0, rest=0]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-binding))
          (w5-anode-push-i32   mb a0 env)                       ;; slot (i32, unbox off+16)
          (w5-anode-push-field mb (call-arg node 1) env) ;; name (str-leaf)
          (vs.jit.wasm-builder/i32-const mb 0)                  ;; init = 0 (const; back-filled by setInit)
          (vs.jit.wasm-builder/i32-const mb 0)                  ;; rest = 0 (const)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac4) (w6-mt-host))
      ;; ── #30 B2/B6 fn-node ctor: mkFnNode [params(FORM_VEC), body(child)] → k.fnn (the
      ;; ANODE_FN family, typeKey IMPLICIT — fnn builds the full 10-slot ANODE_FN with
      ;; variadic=0/closedOver=0/no-multi defaults). params is the mkFormVec-wrapped
      ;; vs-fn-params! accumulator (a slab FORM_VEC, pushed RAW 0x7f like mkDo's forms);
      ;; body a child. fnn funcidx = fncbase (fn-ctor-fi). Unblocks letfn. ──
      (= name "__vs-mkFnNode")                 ;; fn-node [params(FORM_VEC), body(child)]
      (do (w5-anode-push-fv mb a0 env)                          ;; params FORM_VEC (raw form, or a box's payload)
          (w5-anode-push-field mb (call-arg node 1) env) ;; body (child)
          (vs.jit.wasm-builder/wasm-buffer-call mb (fn-ctor-fi mb)) (w6-mt-host))  ;; k.fnn = fncbase
      ;; ── #30 B2/B6 fn-arity ctor: mkFnArity [params(FORM_VEC), body(child), variadic(bool),
      ;; closedOver(i32-children)] → k.fna (fncbase+1, builds the full 10-slot ANODE_FN with
      ;; multi/arities/selfSlot defaults). params the mkFormVec-wrapped vs-fn-arity params
      ;; accumulator (slab FORM_VEC, RAW 0x7f); body a child; variadic a kernel BOOL block
      ;; decoded to raw 0/1 via u.tr (w5-anode-push-bool — NOT the off+16 unbox); closedOver
      ;; the mkFormVec-wrapped scopeClosedOver slot-int FORM_VEC (all-ints ANY-SIGN — the
      ;; negative fnself slot included (WALL-4) — always a real slab FORM_VEC), pushed RAW
      ;; 0x7f like params — the 'i32-children' slot reads it via formCount/formNth
      ;; (typeKey-agnostic, sign-preserving). Fires for single- AND multi-arity fns. ──
      (= name "__vs-mkFnArity")                ;; fn-arity [params(FORM_VEC), body(child), variadic(bool), closedOver(i32-children)]
      (do (w5-anode-push-fv mb a0 env)                          ;; params FORM_VEC (raw form, or a box's payload)
          (w5-anode-push-field mb (call-arg node 1) env) ;; body (child)
          (w5-anode-push-bool  mb (call-arg node 2) env) ;; variadic (bool, raw 0/1 via u.tr)
          (w5-anode-push-fv mb (call-arg node 3) env)    ;; closedOver FORM_VEC (vs--form-vec since the A9 unit-2 flip)
          (vs.jit.wasm-builder/wasm-buffer-call mb (+ (fn-ctor-fi mb) 1)) (w6-mt-host))  ;; k.fna = fncbase+1
      ;; ── #30 B2/B6 let-path CONSUMER arm: let reads a pre-built bindings FORM_VEC (the
      ;; vs-let-bind! accumulator, wrapped in mkFormVec at the vs-let call site) — pushed RAW
      ;; (0x7f) like mkDo's forms — plus a body child. The bindings FORM_VEC's ANODE_BINDING
      ;; elements are read via the 'bindings' kind (formCount/formNth + anodeBindingInit→
      ;; _anodeChildOff), so grounding is value-identical to the host-routed passthrough
      ;; (analyzer.js:217). ──
      (= name "__vs-mkLet")                    ;; let [bindings(FORM_VEC), body(child)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-let))
          (w5-anode-push-fv mb a0 env)                          ;; bindings FORM_VEC (raw form, or a box's payload)
          (w5-anode-push-field mb (call-arg node 1) env) ;; body (child)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      ;; ── #30 B2/B6 letfn CONSUMER: letfn [bindings(FORM_VEC), body(child)] → ac2 — IDENTICAL
      ;; to mkLet (ANODE_LETFN shape ≡ ANODE_LET: [bindings(FORM_VEC), body(child)]). bindings is
      ;; the mkFormVec-wrapped vs-letfn accumulator; its ANODE_BINDING elements carry the setInit-
      ;; back-filled fn-node init (read via the 'bindings' kind, anodeBindingInit→_anodeChildOff). ──
      (= name "__vs-mkLetfn")                  ;; letfn [bindings(FORM_VEC), body(child)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-letfn))
          (w5-anode-push-fv mb a0 env)                          ;; bindings FORM_VEC (raw form, or a box's payload)
          (w5-anode-push-field mb (call-arg node 1) env) ;; body (child)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac2) (w6-mt-host))
      ;; ── #30 B2/B6 loop CONSUMER: loop [bindings(FORM_VEC), body(child), budget(i32n)] → ac3.
      ;; Same as mkLet + a budget slot. budget is an i32n that __vs-loopBudget returns NULL for
      ;; (analyzer.js:822) → route through the nil-safe k.uz unbox (w5-anode-push-i32n), NOT the
      ;; plain off+16 unbox. loop's bindings accumulator is already FORM_VEC-migrated (WAVE-7). ──
      (= name "__vs-mkLoop")                   ;; loop [bindings(FORM_VEC), body(child), budget(i32n)]
      (do (vs.jit.wasm-builder/i32-const-int mb (anode-tk-loop))
          (w5-anode-push-fv mb a0 env)                          ;; bindings FORM_VEC (raw form, or a box's payload)
          (w5-anode-push-field mb (call-arg node 1) env) ;; body (child)
          (w5-anode-push-i32n  mb (call-arg node 2) env) ;; budget (i32n, nil-safe via k.uz)
          (vs.jit.wasm-builder/wasm-buffer-call mb ac3) (w6-mt-host))
      ;; ── #30 B2/B6 fn-node ctor: mkFnMulti [name(str), arities(FORM_VEC), selfSlot(i32n)] → k.fnm.
      ;; multi-arity fn. name a str-leaf; arities the mkFormVec-wrapped vs-fn arities accumulator
      ;; (a slab FORM_VEC of fn-arity nodes, pushed RAW); selfSlot an i32n (NIL for anonymous fns)
      ;; → nil-safe k.uz. k.fnm funcidx = fncbase+2 (implicit typeKey ANODE_FN). ──
      (= name "__vs-mkFnMulti")                ;; fn-multi [name(str), arities(FORM_VEC), selfSlot(i32n)]
      (do (w5-anode-push-field mb a0 env)                       ;; name (str-leaf)
          (w5-anode-push-fv mb (call-arg node 1) env)    ;; arities FORM_VEC (vs--form-vec since the A9 unit-2 flip)
          (w5-anode-push-i32n  mb (call-arg node 2) env) ;; selfSlot (i32n, nil-safe via k.uz)
          (vs.jit.wasm-builder/wasm-buffer-call mb (+ (fn-ctor-fi mb) 2)) (w6-mt-host))  ;; k.fnm = fncbase+2
      :else (__vs-w-gap))))                    ;; unreachable (callee? gated) — defensive

;; B15 C4: emit a host operand normalized through the box_i32-of-offset guard
;; (+0 word == INT32 CID low word 0xd0d0d0d1 → @+16 payload, else raw) — the
;; anodeChildOff twin the setInit VALUE leg carried inline. Shared by ALL THREE
;; setInit legs now: the ADDR leg's b operand is the __vs-jsNth HANDLE-leg
;; return, which crosses the u.fN boundary tv-BOXED — the un-normalized b+32
;; store landed inside the box block and every letfn binding init stayed 0
;; (the C4 `emitIR: unknown op ""` at reader.vs form 57 / vs-apply-tag;
;; probe-grounded: host jsNth returned correct ANODE_BINDING offsets 5/5 while
;; every rawInit word read 0). A NIL 0 reads addr 0 in-bounds and never matches
;; the CID word.
;; 2026-09-26 (S8): in a frame with the derived scratch the operand is EVALUATED
;; ONCE and unboxed by w5-uni-unbox-i32 — both box arms, $uzp's. MEASURED: the
;; former one-arm shape re-emitted the operand per branch, so
;; `(__vs-frameSlotInt (__vs-frameCreate …) …)` allocated three blocks, and it knew
;; only the INT32 box, so a loop counter living as a boxed FLOAT64 was stored as
;; the box's ADDRESS: wbuf_record_test's keys 10..39 / 100..119 (passed by name
;; from `(loop [k 10] …)` into wasm-buffer-map-put / wasm-buffer-set-add) all read absent. A
;; frame without the scratch keeps the exact former bytes.
(defn w6-emit-host-operand-unboxed [mb arg env]
  (if (>= (+ (numbox-scratch mb) 1) 1)
    (do (w6-emit-host-operand mb arg env)                 ;; [v]  (once)
        (w5-uni-unbox-i32 mb))                            ;; box_i32 → @+16 · box_f64 → trunc · else v
    (do
      (w6-emit-host-operand mb arg env)                   ;; [guard test]
      (vs.jit.wasm-builder/i32-load mb 2 0)               ;; +0 word
      (vs.jit.wasm-builder/i32-const mb -791621423)       ;; 0xd0d0d0d1 (signed)
      (vs.jit.wasm-builder/i32-eq mb)
      (vs.jit.wasm-builder/if-result-i32 mb)
      (w6-emit-host-operand mb arg env)                   ;; boxed → payload
      (vs.jit.wasm-builder/i32-load mb 2 16)
      (vs.jit.wasm-builder/wasm-buffer-else mb)
      (w6-emit-host-operand mb arg env)                   ;; raw offset / 0
      (vs.jit.wasm-builder/wasm-buffer-end mb))))

(defn w5-emit-uni-call [mb node env]
  (let [noff (-wcoff node)
        argc (ir-call-argc node)
        name (uni-callee-name node)
        ;; STRIPPED callee name (tail after the last '/') — the form the ANODE-ctor
        ;; recognizer (__vs-w-body-has-anode-ctor) keys on. An unresolved bridge is
        ;; ns-qualified (vs.x/__vs-mkIf) so the full `name` would miss; cname matches.
        cname (-wcnm node)]
    (cond
      (< noff 0)
      ;; no static callee name → a PARAM/LOCAL fn-value call (f acc x). When the frame
      ;; imported the u.W applyval family (wcall-fi≥0, set by wmulti/wuni when the body
      ;; has a param-call) and argc≤3, emit u.W<argc>(fOff, arg_offs…): push the callee
      ;; local's offset, push each arg as a slab offset, call u.W<argc> (the host applies
      ;; the fn-value to the args). Else gap (computed callee / no u.W import → JS arm).
      (if (and (<= argc 3) (>= (wcall-fi mb) 0))
        (do
          ;; the CALLEE fn-value: a param/local (IRLocal → local.get) OR a COMPUTED
          ;; expression (((first fns) x) → emit (first fns) to its offset). w5-emit-as
          ;; serves both (a self-ref never reaches here — w5-emit-typed routes self-calls
          ;; to w5-emit-self-call first). Gaps naturally if the callee is not a value.
          (w5-emit-as mb (call-fn-node node) env (w6-mt-host))                ;; fOff
          (loop [i 0]
            (when (< i argc)
              (w6-emit-host-operand mb (call-arg node i) env)             ;; arg → slab offset
              (recur (inc i))))
          (vs.jit.wasm-builder/wasm-buffer-call mb (+ (wcall-fi mb) argc))         ;; u.W<argc>: base+argc
          (w6-mt-host))
        (__vs-w-gap))                                  ;; >3 args / no u.W import → JS arm
      (and (= name "str") (> argc 2))                 ;; associative concat → fold (any arity)
      (w5-emit-uni-str-fold mb node env noff 0 argc)
      ;; L-ZF2 Defect B: a >8-arg js-obj folds pairwise through u.d2 / u.d3 (w5-emit-jsobj-fold), ahead of the
      ;; applyArr spread below (h.Y has no link leg; no member of the pair makes a >8-arg js-obj call)
      (w5-wide-jsobj? node argc)
      (w5-emit-jsobj-fold mb node env noff (wu-fi-d1) (wu-fi-d2) (wu-fi-d3))
      ;; ── P34 args-VECTOR spread — a >6-arg static `__vs-*` helper call ──────────
      ;; The u.d0..d6 slots cap at 6 args; a wider STATIC call (vs-synth-*-fn's 8..18-arg
      ;; __vs-jsArr, parse-require's 8-arg __vs-addGitDepRepo, __vs-jsObj/8) builds its
      ;; args into a slab VECTOR (vc + vj per arg) and calls applyArr(nameOff, vec) — the
      ;; host resolves the callee by name and SPREADS the vector (value-equal to a fixed
      ;; u.d{argc}, arity-uncapped; the wxc >8-arg applyArr precedent). Gated on the frame
      ;; having imported h.Y (applyarr-fi≥0, set by wic when bc?); a frame without it keeps
      ;; the gap below (byte-identical). vc/vj are the uni funcidx 17/18.
      (and (> argc 6) (>= (applyarr-fi mb) 0))
      (do
        (vs.jit.wasm-builder/i32-const mb noff)                  ;; [nameOff]
        (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-vc))              ;; vec_create → [nameOff, vec]
        (loop [i 0]
          (when (< i argc)
            (w6-emit-host-operand mb (call-arg node i) env)  ;; [nameOff, vec, argOff]
            (vs.jit.wasm-builder/wasm-buffer-call mb (wu-fi-vj))          ;; vec_conj_off → [nameOff, vec]
            (recur (inc i))))
        (vs.jit.wasm-builder/wasm-buffer-call mb (applyarr-fi mb)) ;; applyArr(nameOff, vec) → off
        (w6-mt-host))
      ;; U45′: a 7- or 8-arg static named call through the conditional u.d7 / u.d8 imports (w7base rides the env).
      (and (or (= argc 7) (= argc 8)) (>= (w5-wide-fi-d env) 0))
      (do
        (loop [i 0]
          (when (< i argc)
            (w6-emit-host-operand mb (call-arg node i) env)  ;; arg → slab offset
            (recur (inc i))))
        (w5-emit-dcall mb noff (+ (w5-wide-fi-d env) (- argc 7)))   ;; Phase 3a: the callee NAME leaf last, then d7 / d8
        (w6-mt-host))
      (> argc 6) (__vs-w-gap)                         ;; >8-arg call (or no u.d7/d8 in frame) → JS arm
      ;; (g arr (fn [el] (= (.-field el) CAP))) → u.pc(g, arr, field, cap): a host
      ;; higher-order call with a PROP-EQ predicate closure (vs-pick-interface's
      ;; __vs-arrFind). The host builds the predicate over field+cap; CAP is emitted here.
      (>= (uni-predcall-kind node) 0)
      (do (vs.jit.wasm-builder/i32-const mb noff)                     ;; gname (the host fn)
          (w6-emit-host-operand mb (call-arg node 0) env)      ;; arr
          (vs.jit.wasm-builder/i32-const mb (uni-predcall-field-off node))  ;; field name
          (w6-emit-host-operand mb (uni-predcall-cap node) env)   ;; CAP (element-independent)
          (vs.jit.wasm-builder/wasm-buffer-call mb (uni-predcall-fi mb))
          (w6-mt-host))
      ;; (__vs-arrMap arr (fn [el] (SELF/g el cap…))) → u.mcN: a self/capturing map lambda
      ;; over a NAMED host HOF. w5-emit-mkclo gaps this (the lambda closes over the
      ;; enclosing fn's negative self-slot, which has no wasm local); w5-emit-arrmap maps
      ;; BY NAME host-side instead, reusing u.mcN. Closes vs-expand-template /
      ;; vs-syntax-quote-expand.
      (>= (uni-arrmap-kind node) 0)
      (w5-emit-arrmap mb node env)
      ;; Target-B B6: a FIRST-SLICE ANODE bridge → construct the ANODE block NATIVELY
      ;; (k.ac1/ac2/ac3) instead of u.fN(<bridge>, …). GATED on the frame having imported
      ;; the ctors (anode-ctor-fi ≥ 0 ⇔ wuni-module-for's ac? was true) AND the
      ;; callee being a recognized grounded bridge. A non-ANODE body never marks the fi →
      ;; this clause is skipped → the :else generic-call path is byte-identical.
      (and (>= (anode-ctor-fi mb) 0) (w5-anode-ctor-callee? cname))
      (w5-emit-anode-ctor mb node env cname (anode-ctor-fi mb))
      ;; #30 P24 Wave-A: an IR-node ctor → construct the NODE block NATIVELY
      ;; (k.acN(<NODE typeKey>, slots…)) instead of u.fN(<__vs-ir*Create bridge>, …).
      ;; Same acbase/import gate as the ANODE ctors (ac1-5 are typeKey-agnostic; the
      ;; IR names live in _ANODE_CTOR_CALLEES so __vs_w_body_has_anode_ctor marks the fi).
      ;; A non-IR-ctor body never trips w5-ir-ctor-callee? → skipped → :else byte-identical.
      (and (>= (anode-ctor-fi mb) 0) (w5-ir-ctor-callee? cname))
      (w5-emit-ir-ctor mb node env cname (anode-ctor-fi mb))
      ;; Target-B B14: a grounded reader-control ctor (__vs-keyword / __vs-wrapSym /
      ;; __vs-wrapDerefAwait) → construct the KEYWORD / FORM_LIST block NATIVELY
      ;; (k.kw/ws/wd) instead of u.fN(<leaf>, …). GATED on the frame having imported
      ;; the rdc block (reader-ctor-fi ≥ 0 ⇔ rdc? was true) AND the callee
      ;; being recognized. A non-reader-ctor body never marks the fi → skipped →
      ;; the :else generic-call path is byte-identical (fixed-point safe).
      (and (>= (reader-ctor-fi mb) 0) (w5-reader-ctor-callee? cname))
      (w5-emit-reader-ctor mb node env cname (reader-ctor-fi mb))
      ;; B15 J2 (+ C4 addr/result normalization): (__vs-setInit b init) — the letfn
      ;; pass-2 back-fill is a RAW in-place i32 store of the binding's init child
      ;; slot @ b+32 (FORM_ELEM0_OFF 24 + _ABIND_INIT_I(2)*4; kernel_native_coll
      ;; anodeBindingSetInit — "a fresh, unsealed per-compile ANODE_BINDING block",
      ;; rules 11/12 safe). ALL THREE legs (addr b, value init, result b) normalize
      ;; a box_i32-of-offset via w6-emit-host-operand-unboxed: b is the __vs-jsNth
      ;; HANDLE-leg return, tv-boxed at the u.fN boundary — J2's raw b+32 store
      ;; landed inside the box block and every letfn init stayed 0 (the C4 wall).
      ;; Result = b (setInit returns its binding). NO import, NO name operand —
      ;; the registration's cluster demand dies here.
      (and (= argc 2) (= cname "__vs-setInit"))
      (do
        (w6-emit-host-operand-unboxed mb (call-arg node 0) env)  ;; b (unboxed)
        (vs.jit.wasm-builder/i32-const mb 32)
        (vs.jit.wasm-builder/i32-add mb)                          ;; addr = b + 32
        (w6-emit-host-operand-unboxed mb (call-arg node 1) env)  ;; init (unboxed)
        (wasm-buffer-put-byte mb 0x36)                                    ;; i32.store
        (vs.jit.wasm-builder/wasm-buffer-uleb mb 2)                        ;; align
        (vs.jit.wasm-builder/wasm-buffer-uleb mb 0)                        ;; offset
        (w6-emit-host-operand-unboxed mb (call-arg node 0) env)  ;; result = b (unboxed)
        (w6-mt-host))
      ;; ---- wave-6 lane Z: Lane R's slab-frame primitives (P24-26 ledger row 2026-09-08
      ;; 12:56 AM ET, lane R unit 1 — "the eight slab-frame primitives it rests on are Lane
      ;; Z's arm rows"). FORM layout @+0 tk · @+16 count · @+24+4i slots (kernel_native_coll
      ;; formCreate — the B8 SFRAME/SBIND/NSCTX/NSMOD blocks and their MAP/SET/LIST
      ;; sub-forms). INTEGER operands (abs, i, n) normalize a box_i32-of-offset via
      ;; w6-emit-host-operand-unboxed (the __vs-setInit precedent: a tv-boxed operand at a
      ;; u.fN boundary); a LITERAL slot index folds to a constant address. Off/Str operands
      ;; are slab OFFSETS (a string IS its STRING_LEAF offset in-module — R's Node body
      ;; interns; the arm stores the operand) with NIL normalized to 0 (R's Node body:
      ;; `(if (nil? off) 0 off)`) through the w1r truthiness scratch — the b12-gen20
      ;; refslot-nilnorm idiom, w5-anode-push-ref-n. Results: SlotInt / Count are RAW i32
      ;; (0x7f, the w5-value-mt rows agree), the rest are offsets (SlotOff/Str: 0 ⇒ nil, the
      ;; seam ABI's NIL sentinel). NO import, NO name operand — the u.f2/u.f3 sites for these
      ;; eight names die here. Proven by test/v_wave6_lane_z_frame_arms_test.mjs.
      (and (= argc 2) (or (= cname "__vs-frameSlotInt") (= cname "__vs-frameSlotOff") (= cname "__vs-frameSlotStr")))
      (do (w6z-emit-frame-slot-addr mb node env)                              ;; [abs+24+4i]
          (vs.jit.wasm-builder/i32-load mb 2 0)                               ;; [slot]
          (if (= cname "__vs-frameSlotInt") 0x7f (w6-mt-host)))
      (and (= argc 3) (or (= cname "__vs-frameSetSlotInt") (= cname "__vs-frameSetSlotOff") (= cname "__vs-frameSetSlotStr"))
           ;; the Off/Str store needs the truthiness scratch for the NIL→0 normalization;
           ;; an unmarked frame (never a uni frame today) keeps the host route, byte-identical
           (or (= cname "__vs-frameSetSlotInt") (>= (+ (numbox-scratch mb) 1) 1)))
      (do (w6z-emit-frame-slot-addr mb node env)                              ;; [addr]
          (if (= cname "__vs-frameSetSlotInt")
            (w6-emit-host-operand-unboxed mb (call-arg node 2) env)     ;; [addr, n]
            (w6z-emit-frame-store-off mb (call-arg node 2) env))       ;; [addr, off|0]
          (wasm-buffer-put-byte mb 0x36)                                              ;; i32.store
          (vs.jit.wasm-builder/wasm-buffer-uleb mb 2)                                  ;; align
          (vs.jit.wasm-builder/wasm-buffer-uleb mb 0)                                  ;; offset
          (w6-emit-host-operand-unboxed mb (call-arg node 0) env)       ;; result = abs
          (w6-mt-host))
      (and (= argc 1) (= cname "__vs-frameCount"))
      (do (w6-emit-host-operand-unboxed mb (call-arg node 0) env)       ;; [abs]
          (vs.jit.wasm-builder/i32-load mb 2 16)                              ;; count @+16
          0x7f)
      ;; ---- end wave-6 lane Z (frame primitives) ----
      ;; object-model keystone (B10 GET arm): a reader-served GET arm (__vs-hmHasArm,
      ;; first slice) → NATIVE reader-op call (runtime_contains_p) over the collRefAbs-
      ;; resolved coll + a toKey-marshaled key, instead of u.f2(<arm>, coll, k). GATED on
      ;; the frame having imported the reader (objmodel-arm-fi ≥ 0 ⇔ wuni's om? was
      ;; true, gate-guarded DEFAULT-OFF) AND the callee being a recognized arm. A non-
      ;; objmodel body never marks the fi → skipped → the :else path is byte-identical.
      (and (>= (objmodel-arm-fi mb) 0) (= (objmodel-arm-callee-p cname) 1)
           (w5-objmodel-arm-argc-ok? cname argc))              ;; arity screen — off-shape → generic u.fN, never gap
      (w5-emit-objmodel-arm mb node env cname (objmodel-arm-fi mb))
      ;; Target-B B7: a core-name leaf (coreName/j3CoreName/isCoreId/j3IsCoreId) →
      ;; NATIVE runtime_core_name/is_core_id call over the INT32 id operand. GATED on the
      ;; frame having imported r.cn/r.ci (corename-fi ≥ 0 ⇔ wuni's cn? was true) AND
      ;; the callee being recognized. A non-core-name body never marks the fi → skipped →
      ;; the :else generic-call path is byte-identical.
      (and (>= (corename-fi mb) 0) (w5-corename-callee? cname))
      (w5-emit-corename-arm mb node env cname (corename-fi mb))
      ;; Target-B B5: __vs-unintern → native runtime_unintern call. GATED on the frame
      ;; having imported r.un (unintern-fi ≥ 0 ⇔ wuni's un? was true). A non-unintern
      ;; body never marks the fi → skipped → :else byte-identical.
      (and (>= (unintern-fi mb) 0) (w5-unintern-callee? cname))
      ;; producer (a): `noff` threads through so the arm's dynamic-band leg can
      ;; emit the host call u.f1(name, id_off). Safe here — the (< noff 0)
      ;; branch is this cond's FIRST arm, so noff ≥ 0 by the time we reach this.
      (w5-emit-unintern-arm mb node env (unintern-fi mb) noff)
      :else
      (do
        (loop [i 0]
          (when (< i argc)
            (w6-emit-host-operand mb (call-arg node i) env)  ;; arg → slab offset
            (recur (inc i))))
        (w5-emit-dcall mb noff (cond (= argc 0) (wu-fi-d0)        ;; Phase 3a: the callee NAME leaf last, then d<argc>
                                     (= argc 1) (wu-fi-d1)
                                     (= argc 2) (wu-fi-d2)
                                     (= argc 3) (wu-fi-d3)
                                     (= argc 4) (wu-fi-d4)
                                     (= argc 5) (wu-fi-d5)
                                     :else      (wu-fi-d6)))
        (w6-mt-host)))))

;; uni-frame param env = the whost offset-param env PLUS the uni sentinel, so the
;; body's let/if type inference (w5-call-mt) types every call as an offset.
(defn -wuni-param-env-compute [fn]                     ;; U39: the computation; wuni-param-env memoizes it per member
  (let [e (w5-env-put (whost-param-env fn) (w5-uni-sentinel) (w6-mt-host))
    ;; seed the self-slot → host so a self-call's RESULT types as a slab offset
    ;; (w5-emit-self-call reads rb = env[selfSlot]; an unseeded slot defaults i32,
    ;; which mistypes the offset result and double-boxes it downstream — the
    ;; vs--comp-step ((first fns) (SELF …)) bug). A uni fn's value is always a host
    ;; offset, so the self result is host too.
        e2 (if (body-uses-self-slot fn)
             (w5-env-put e (ir-self-slot fn) (w6-mt-host))
             e)]
    ;; embed the slot-reuse demote-set (marker-free e2 → no circularity; see wext).
    ;; w5-demote-env iterates the set to a fixpoint — a demote can expose a cascade
    ;; collision the single pass misses (the large synth-*-fn bodies); a body with no
    ;; cascade stabilizes in one pass → byte-identical to the old single-pass result.
    (w5-demote-env e2 (ir-body fn))))
(defn wuni-param-env [mb fn]                            ;; U39: once per member ('WBUF' 50/51); the JS leg recomputes
  (let [m (-w39-memo-get mb 50 51 fn)]
    (if (nil? m) (-w39-memo-put mb 50 51 fn (-wuni-param-env-compute fn)) m)))

;; uni-frame body let/loop local type-bytes — whost-local-bytes computed under the
;; SENTINEL env (so a let-bound call result types w6-mt-host → i32 valtype), not
;; the bare whost env (which would mis-type it 0x7f and the declared local would
;; disagree with the value stored). Mirrors whost-local-bytes otherwise.
;; B8 scan-read: a body that calls a scan-read leaf (__vs-nsDefsHas/...) needs DECLARED
;; i32 scratch locals for the MAP/SET byte-compare loop. scanread-scratch-count
;; returns _SCANREAD_SCRATCH (when the recognizer + flip are ON) else 0 ⇒ a body WITHOUT
;; a scan-read appends NOTHING ⇒ byte-identical (the load-bearing safety invariant). The
;; scratch i32 are appended AFTER all body locals, so existing local indices are UNCHANGED;
;; the scan arm reads them at base = scan-base mb (= n + #body-locals, marked below).
(defn -wuni-local-bytes-from [fn pairs]              ;; U39: the byte vector from the body pairs (shared by both entries)
  (let [n     (param-count fn)
        raw   (w4-body-local-bytes pairs n)
        body  (loop [i 0 v []]
                (if (< i (-vcount raw)) (recur (inc i) (-vconj v (w6-valtype (-vnth raw i)))) v))
        scr   (scanread-scratch-count fn)
        wsc   (loop [i 0 v body] (if (< i scr) (recur (inc i) (-vconj v 0x7f)) v))]
    ;; LANE B4: the ONE f64 numbox scratch (w5-emit-box-num-runtime), appended LAST
    ;; (after the scanread i32 scratches) so every existing local index — including
    ;; the scan base — is UNCHANGED. Reserved unconditionally: predicting "will a
    ;; raw f64 cross to w6-mt-host" statically would replicate the whole mt walk,
    ;; and a miss is an invalid module; +3 decl bytes per uni module is the cost
    ;; ("Uni modules are NEW — no parity gate locks their bytes", wuni-code-begin).
    ;; W1 host-cut (w1r): + ONE i32 truthiness scratch AFTER the numbox (index =
    ;; numbox+1, derived — no new mark bridge) for w5-emit-test's NATIVE decode.
    (-vconj (-vconj wsc 0x7c) 0x7f)))
(defn wuni-local-bytes [mb fn]                          ;; U39: memoized pairs ('WBUF' 52/53)
  (-wuni-local-bytes-from fn (-w39-body-pairs mb fn (wuni-param-env mb fn))))
(defn -wuni-local-bytes-compute [fn]                    ;; U39: the old unmemoized entry (wic-member-local-bytes has no mb)
  (-wuni-local-bytes-from fn (w5-collect-pairs (ir-body fn) (-wuni-param-env-compute fn) (-vempty))))

;; the scratch base local index for the scan arm = paramCount + #body-locals (the scratch
;; i32 begin THERE, after params + all declared body locals). Marked on mb by the framer
;; right before wuni-code-begin so the scan arm reads the right local indices (mirrors the
;; mb._applyBase mechanism). A no-scan body still marks it (harmless — no arm reads it).
(defn wuni-mark-scan-base [mb fn]
  (let [n     (param-count fn)
        pairs (-w39-body-pairs mb fn (wuni-param-env mb fn))   ;; U39
        raw   (w4-body-local-bytes pairs n)]
    (mark-scan-base mb (+ n (-vcount raw)))
    (mark-scan-active mb (body-has-scanread fn))))

;; LANE B4: mark the numbox f64 scratch index = paramCount + #body-locals +
;; #scanread-scratches (the LAST declared local — wuni-local-bytes appends it
;; there). Marked by the same framers that declare via wuni-local-bytes
;; (wuni-module-for + wic single-arity members), right before body emit, so
;; w5-emit-box-num-runtime reads a live index. A frame that never marks reads
;; -1 → the helper keeps the old unconditional box_f64.
(defn wuni-mark-numbox-scratch [mb fn]
  (let [n     (param-count fn)
        pairs (-w39-body-pairs mb fn (wuni-param-env mb fn))   ;; U39
        raw   (w4-body-local-bytes pairs n)
        scr   (scanread-scratch-count fn)]
    ;; ARMED 2026-08-13 (wall 3): the b12-gen20 fence falls with its named
    ;; consumer measured — the mkTry finally slot minted the NIL block and a
    ;; no-finally catch form died at `emitIR: unknown op ""` (see the
    ;; w5-anode-push-ref-n header + v_ir_refslot_nil_pusher_test.mjs). Both
    ;; framers that declare via wuni-local-bytes route here, so this one line
    ;; arms exactly the frames whose numbox scratch the pusher's tee reuses.
    (mark-refslot-nilnorm mb true)
    (mark-numbox-scratch mb (+ n (+ (-vcount raw) scr)))))

;; ── WIDE code framing for uni modules (lift the 127-byte body cap) ──────────
;; w5-code-begin/code-end reserve a SINGLE byte for the code-section-size and the
;; body-size → :overflow above 127 B, which gaps a large body (a 27-branch cond
;; dispatcher like vs-emit-ir-inner). wuni-code-begin reserves a FIXED 5-byte
;; padded-LEB placeholder for each, and wuni-code-end backpatches via wasm-buffer-patch5
;; (no buffer shift). Uni modules are NEW (no parity gate locks their bytes), so
;; widening them is fixed-point-safe (still deterministic); the §3 scalar lanes
;; keep w5-code-begin/code-end's byte-stable 1-byte path untouched.
(defn wuni-reserve5 [mb]
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00) (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00) (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00))

(defn wuni-code-begin [mb local-bytes]
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x0a)              ;; code section id
  (let [sec-size-pos (wasm-buffer-length mb)]
    (wuni-reserve5 mb)                               ;; sec-size placeholder (5 bytes)
    (let [content-start (wasm-buffer-length mb)]
      (vs.jit.wasm-builder/wasm-buffer-byte mb 0x01)          ;; func vec count = 1
      (let [body-size-pos (wasm-buffer-length mb)]
        (wuni-reserve5 mb)                           ;; body-size placeholder (5 bytes)
        (let [body-start (wasm-buffer-length mb)]
          (w5-emit-local-decls mb local-bytes)
          [sec-size-pos content-start body-size-pos body-start])))))

(defn wuni-code-end [mb positions]
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x0b)              ;; end opcode
  (let [end-pos   (wasm-buffer-length mb)
        body-size (- end-pos (-vnth positions 3))
        sec-size  (- end-pos (-vnth positions 1))]
    (vs.jit.wasm-builder/wasm-buffer-patch5 mb (-vnth positions 2) body-size)
    (vs.jit.wasm-builder/wasm-buffer-patch5 mb (-vnth positions 0) sec-size)
    :ok))

;; param env for the host-ABI fn frame: every param is a SLAB OFFSET (w6-mt-host).
;; A caller marshals each arg via knc.toVal; the body reads it with local.get and
;; treats it as an offset (so an interop target that IS a param composes). Slots
;; must be dense 0..n-1 (w4-params-dense?) — whost-module-for verifies.
(defn whost-param-env [node]
  (let [n (param-count node)]
    (loop [i 0 e (w5-env-empty)]
      (if (< i n)
        (recur (inc i) (w5-env-put e (__vs-w4-param-slot node i) (w6-mt-host)))
        e))))

;; wext frame param env = the whost param env (params are slab offsets) PLUS the
;; host-frame sentinel, so w5-call-mt infers an external call as an offset under
;; THIS frame only (every other frame's env lacks the key → inference unchanged).
(defn -wext-param-env-compute [node]                   ;; U39: the computation; wext-param-env memoizes it per member
  (let [base (w5-env-put (whost-param-env node) (w5-host-frame-key) 1)
        base2 (if (body-uses-self-slot node)
                (w5-env-put base (ir-self-slot node) (w6-mt-host))  ;; self-call returns an offset ($entry result)
                base)]
    ;; embed the slot-reuse demote-set, computed from the MARKER-FREE base2 (so the
    ;; inner collect-pairs sees raw f64 counters → no circularity); local-bytes AND
    ;; emit both route through this env, so declaration and emission agree.
    ;; w5-demote-env iterates to a fixpoint (see wuni-param-env) — fixed-point safe.
    (w5-demote-env base2 (ir-body node))))
(defn wext-param-env [mb node]                          ;; U39: once per member ('WBUF' 50/51); the JS leg recomputes
  (let [m (-w39-memo-get mb 50 51 node)]
    (if (nil? m) (-w39-memo-put mb 50 51 node (-wext-param-env-compute node)) m)))

;; w6-mt-host (an i32 slab offset) is never a wasm valtype — translate it to
;; 0x7f wherever a machine-type byte becomes a wasm type in a host frame (the
;; body's let/loop local declarations). Scalars pass through unchanged.
(defn w6-valtype [b] (if (or (= b (w6-mt-host)) (= b (w6-mt-host-f64))) 0x7f b))

;; body let/loop local type-bytes for the host frame, params seeded as offsets so
;; an init that references a param types right. Reuses w4-body-local-bytes (slots
;; n..maxslot, dense after the n params) then translates each offset sentinel to
;; the i32 wasm valtype. [] when the body has no let/loop bindings (a direct
;; interop body) → code-begin emits 0 local groups, exactly as the cfn frame does.
(defn whost-local-bytes [fn]
  (let [n     (param-count fn)
        pairs (w5-collect-pairs (ir-body fn) (whost-param-env fn) [])
        raw   (w4-body-local-bytes pairs n)]
    (loop [i 0 v []]
      (if (< i (-vcount raw)) (recur (inc i) (-vconj v (w6-valtype (-vnth raw i)))) v))))

;; W3 — wext body local type-bytes computed under the SENTINEL'd wext-param-env
;; (the SAME env wext-module-for emits with), so a let/loop binding whose init is
;; an EXTERNAL CALL types as an offset (w6-mt-host / w6-mt-host-f64 → i32 valtype)
;; in BOTH the declaration and the emission. The bare whost-param-env (no host-
;; frame sentinel) mis-types such an init via expr-mt (e.g. f64), so the declared
;; local would DISAGREE with the value the body stores ("local.set expected f64,
;; found i32"). This is the wext analogue of wuni-local-bytes (the uni frame
;; already does this); a sentinel-INDEPENDENT body declares identical bytes, so no
;; existing wext module changes (a sentinel-DEPENDENT loop/let binding was invalid
;; before — declaration≠emission — and is corrected to a single consistent type).
;; B8 scan-read: a wext body that calls a scan-read leaf needs the SAME conditional
;; scratch-local reservation as the wuni frame (the MAP/SET byte-compare loop). The
;; corpus consumers (vs-ctor-class-name, analyzer.vs ns* resolution) route HERE (wext),
;; not wuni, so the reservation must live in BOTH frames. scanread-scratch-count
;; appends _SCANREAD_SCRATCH i32 (or 0 when off / no scan-read) AFTER all body locals ⇒
;; a non-scan body is byte-identical.
(defn wext-local-bytes [mb fn]                          ;; U39: memoized pairs
  (let [n     (param-count fn)
        pairs (-w39-body-pairs mb fn (wext-param-env mb fn))   ;; U39
        raw   (w4-body-local-bytes pairs n)
        body  (loop [i 0 v []]
                (if (< i (-vcount raw)) (recur (inc i) (-vconj v (w6-valtype (-vnth raw i)))) v))
        scr   (scanread-scratch-count fn)]
    (loop [i 0 v body] (if (< i scr) (recur (inc i) (-vconj v 0x7f)) v))))

;; the scratch base + scan-active mark for the wext frame (the wext sibling of
;; wuni-mark-scan-base; same paramCount + #body-locals base, same scan-active flag).
(defn wext-mark-scan-base [mb fn]
  (let [n     (param-count fn)
        pairs (-w39-body-pairs mb fn (wext-param-env mb fn))   ;; U39
        raw   (w4-body-local-bytes pairs n)]
    (mark-scan-base mb (+ n (-vcount raw)))
    (mark-scan-active mb (body-has-scanread fn))))

;; ── the ROOT variants (module-for → vs.jit.runtime-abi/wext-root-module-for) ────
;; A non-def root framed under the wext host-call ABI has NO params: its env is the
;; host-frame sentinel alone (so w5-call-mt infers every external call as an offset,
;; exactly as under wext-param-env) plus the slot-reuse demote-set computed over the
;; root itself; its let/loop locals start at wasm index 0 (no params precede them).
;; No scan-read scratch reservation and no scan-active mark: the fn frames take those
;; from host-read recognizers over the fn's `body` field, which a root does not have;
;; without the mark the scan arms never fire, so a scan-read leaf in a root takes the
;; generic host-call path — value-correct, never a wrong module.
(defn wext-root-env [node]
  (w5-demote-env (w5-env-put (w5-env-empty) (w5-host-frame-key) 1) node))
(defn wext-root-local-bytes [node]
  (let [pairs (w5-collect-pairs node (wext-root-env node) [])
        raw   (w4-body-local-bytes pairs 0)]
    (loop [i 0 v []] (if (< i (-vcount raw)) (recur (inc i) (-vconj v (w6-valtype (-vnth raw i)))) v))))

;; ── the EH value walk (driven by w6-module-for; recurses for nested try) ─

;; thrown expr IF body is an UNCONDITIONAL DIRECT throw (a bare IRThrow, or
;; a 1-form IRDo wrapping one), else nil. A multi-form do or a throw under
;; control is NOT direct → nil → the conditional path (case 4 below) gaps.
(defn w6-tail-throw-expr [body]
  (let [tn (__vs-w-type-key body)]
    (cond
      (= tn 0x4e544852) (ir-throw-expr body)
      (= tn 0x4e444f20)    (if (= (forms-count body) 1)
                         (let [f0 (forms-nth body 0)]
                           (if (= (__vs-w-type-key f0) 0x4e544852) (ir-throw-expr f0) nil))
                         nil)
      :else nil)))

;; true IF node provably never throws (no IRThrow except inside a nested
;; IRTry that catches it). Bounded scan over the value-walk shapes; an
;; IRCall is conservatively assumed to throw (a fn body may throw — the
;; cross-fn tag path, gapped), so a try whose body is a call gaps to the
;; runtime catch path rather than dropping the catch as dead.
(defn w6-no-throw? [node]
  (let [tn (__vs-w-type-key node)]
    (cond
      (= tn 0x4e544852) false
      (= tn 0x4e43414c)  false                       ;; a call may throw → conservative
      (= tn 0x4e545259)   (let [catches (try-catches node)
                             fin     (try-finally node)
                             has-catch (and catches (> (catch-count node) 0))
                             inner-ok (if has-catch
                                        (w6-no-throw? (catch-body (catch-nth node 0)))
                                        (w6-no-throw? (ir-try-body node)))]
                         (and inner-ok (if fin (w6-no-throw? fin) true)))
      (= tn 0x4e494620)    (and (w6-no-throw? (ir-if-test node))
                            (w6-no-throw? (ir-if-then node))
                            (w6-no-throw? (ir-if-else node)))
      (= tn 0x4e444f20)    (let [n (forms-count node)]
                         (loop [i 0]
                           (if (< i n)
                             (if (w6-no-throw? (forms-nth node i)) (recur (inc i)) false)
                             true)))
      (= tn 0x4e4c4554)   (let [nb (nbinds node)]
                         (and (loop [i 0]
                                (if (< i nb)
                                  (if (w6-no-throw? (bind-init node i)) (recur (inc i)) false)
                                  true))
                              (w6-no-throw? (ir-body node))))
      :else true)))

;; VALUE-position machine type of a node, EH-aware (a try reports the type
;; of the value it produces). Mirrors w6-emit-try-value's structure so the
;; frame result-type / local decls and the emission never disagree.
(defn w6-value-mt [node env]
  (if (= (__vs-w-type-key node) 0x4e545259)
    (let [body      (ir-try-body node)
          catches   (try-catches node)
          has-catch (and catches (> (catch-count node) 0))
          texpr     (w6-tail-throw-expr body)]
      (cond
        (and texpr has-catch)
        (let [cnode (catch-nth node 0)
              cslot (ir-catch-bind-slot cnode)
              tmt   (w5-value-mt texpr env)]
          (w6-value-mt (catch-body cnode) (w5-env-put env cslot tmt)))
        (w6-no-throw? body) (w6-value-mt body env)
        :else 0x7f))                               ;; gapped shapes — type irrelevant
    (w5-value-mt node env)))

;; emit a node in VALUE position, returning its machine type; an IRTry
;; recurses into the EH walk (nested try), everything else rides the control-region
;; typed walk (and gaps naturally on a non-scalar).
(defn w6-emit-value [mb node env]
  (if (= (__vs-w-type-key node) 0x4e545259)
    (w6-emit-try-value mb node env)
    (let [mt (w5-value-mt node env)]
      (w5-emit-as mb node env mt)
      mt)))

;; finally: a single drop'd epilogue after the (folded) try value — runs
;; on every reaching path. nil finally → no-op. A throwing finally gaps
;; (w6-emit-value → w5-emit-as on a throw has no value rep → __vs-w-gap).
(defn w6-emit-finally [mb fin env]
  (if fin
    (do (w6-emit-value mb fin env) (vs.jit.wasm-builder/wasm-buffer-drop mb) :ok)
    :ok))

;; the EH lowering proper (static fold — see the region header).
;; THE tagFloat FENCE (the calls region's verified hazard, jit_wasm.vs:323): the JS arm
;; models a float as a TAGGED object ($.tagFloat), so a caught-and-returned
;; float would be tagFloat(x) on the JS arm but a plain f64 here → value
;; divergence. An f64-typed try RESULT therefore gaps to the JS arm, which
;; owns the authoritative tagFloat semantics (re-tagging on return is the
;; W27-7 boxed-float boundary). i32 is never tagged → the i32 slice is exact.
(defn w6-emit-try-value [mb node env]
  (if (= (w6-value-mt node env) 0x7c)
    (__vs-w-gap)                                   ;; f64 result → tagFloat fence
    (w6-emit-try-value-i32 mb node env)))
(defn w6-emit-try-value-i32 [mb node env]
  (let [body      (ir-try-body node)
        catches   (try-catches node)
        fin       (try-finally node)
        has-catch (and catches (> (catch-count node) 0))
        cnode     (if has-catch (catch-nth node 0) nil)
        cslot     (if cnode (ir-catch-bind-slot cnode) -1)
        cbody     (if cnode (catch-body cnode) nil)
        texpr     (w6-tail-throw-expr body)]
    (cond
      ;; (1) unconditional direct throw, CAUGHT → (let [e thrown] catch).
      ;; The tag check folds away: the throw is statically known, immediately
      ;; caught → bind the thrown scalar to the catch local, run the catch.
      (and texpr has-catch)
      (let [tmt (w6-emit-value mb texpr env)]      ;; thrown scalar → stack (gaps if non-scalar)
        (vs.jit.wasm-builder/local-set mb cslot)   ;; bind catch var e
        (let [t (w6-emit-value mb cbody (w5-env-put env cslot tmt))]
          (w6-emit-finally mb fin env)
          t))
      ;; (2) unconditional direct throw, NO catch (finally-only) → run
      ;; finally, then propagate uncaught (trap). Both-throw parity.
      (and texpr (not has-catch))
      (do (w6-emit-finally mb fin env) (w6-unreachable mb) 0x7f)
      ;; (3) non-throwing body → just the body (catch is dead → omitted),
      ;; then the finally epilogue.
      (w6-no-throw? body)
      (let [t (w6-emit-value mb body env)]
        (w6-emit-finally mb fin env)
        t)
      ;; (4) conditional / nested-control throw → the RUNTIME check-and-branch
      ;; (needs block+br depth into the control-region walk, or the slab tag) → gap.
      :else (__vs-w-gap))))

;; ── locals for the frame (catch bindings + control-region locals, recursively) ──
;; w5-collect-pairs does NOT descend IRTry/IRThrow/IRCatch, so this walks
;; the EH structure: records each catch's [bindSlot thrown-type] and
;; recurses (nested try, thrown expr, catch body, finally).
(defn w6-collect-pairs [node env acc]
  (let [tn (__vs-w-type-key node)]
    (cond
      (= tn 0x4e545259)
      (let [body      (ir-try-body node)
            catches   (try-catches node)
            fin       (try-finally node)
            has-catch (and catches (> (catch-count node) 0))
            cnode     (if has-catch (catch-nth node 0) nil)
            texpr     (w6-tail-throw-expr body)
            tmt       (if texpr (w5-value-mt texpr env) 0x7f)
            cslot     (if cnode (ir-catch-bind-slot cnode) -1)
            envc      (if cnode (w5-env-put env cslot tmt) env)
            a1        (if cnode (-vconj acc [cslot tmt]) acc)
            a2        (if texpr (w5-collect-pairs texpr env a1) (w6-collect-pairs body env a1))
            a3        (if cnode (w6-collect-pairs (catch-body cnode) envc a2) a2)
            a4        (if fin (w6-collect-pairs fin env a3) a3)]
        a4)
      (= tn 0x4e544852) (w5-collect-pairs (ir-throw-expr node) env acc)
      :else            (w5-collect-pairs node env acc))))

;; indexed type-byte vector 0..maxslot (mirrors w5-local-bytes; seeded with
;; the catch pairs). [] when there are no locals.
(defn w6-local-bytes [node]
  (let [pairs (w6-collect-pairs node (w5-env-empty) [])
        np    (-vcount pairs)]
    (if (= np 0)
      []
      (let [maxslot (loop [i 0 m -1]
                      (if (< i np) (recur (inc i) (let [s (-vnth (-vnth pairs i) 0)] (if (> s m) s m))) m))]
        (loop [s 0 v []] (if (<= s maxslot) (recur (inc s) (-vconj v (w5-pairs-get pairs s))) v))))))

;; ── w6-module-for — the EH framing entry (the slice's real entry) ────
;; Reached by the gate directly (and by the integrator's _emitWasmModuleBytes
;; IRTry/IRThrow-root routing, deliverable), NOT by emitNode per-node dispatch
;; (emit-wat-try/-throw gap there). A shape outside the static-fold slice
;; calls (__vs-w-gap) → :wasm-gap → the JS arm (the lockdown half of the gate).
(defn w6-module-for [mb node]
  (let [tn (__vs-w-type-key node)]
    (cond
      ;; uncaught throw as a ROOT → ()→i32 trap module (both-throw parity)
      (= tn 0x4e544852)
      (do (vs.jit.wasm-builder/header mb)
          (vs.jit.wasm-builder/type-section-void mb 0x7f)
          (vs.jit.wasm-builder/func-section-one mb)
          (vs.jit.wasm-builder/export-section-entry mb)
          (let [positions (w5-code-begin mb [])]
            (w6-unreachable mb)
            (vs.jit.wasm-builder/code-end mb positions))
          :emitted)
      ;; try root → frame ()→T with all (catch + body) locals, emit the value
      (= tn 0x4e545259)
      (let [t (w6-value-mt node (w5-env-empty))]
        (when (= t 0x7c) (__vs-w-gap))             ;; f64 result → tagFloat fence (pre-frame)
        (let [lb (w6-local-bytes node)]
          (vs.jit.wasm-builder/header mb)
          (vs.jit.wasm-builder/type-section-void mb t)
          (vs.jit.wasm-builder/func-section-one mb)
          (vs.jit.wasm-builder/export-section-entry mb)
          (let [positions (w5-code-begin mb lb)]
            (w6-emit-try-value mb node (w5-env-empty))
            (vs.jit.wasm-builder/code-end mb positions))
          :emitted))
      :else (__vs-w-gap))))

;; ══ REGION numbers — numeric typing & unboxed ABI (W27-7) ════════════
;;
;; W27-7 SHIPPED (this region is intentionally code-FREE — see "STAGED
;; SEAM" below for why the executable surface lives elsewhere):
;;   * src/vs/jit/wasm_numtype.vs — a STANDALONE, PURE pass. infer-type
;;     proves a per-node type in {:int32 :float64 :mixed :unknown} over a
;;     normalized IR tree (literals, arithmetic closure, comparisons,
;;     bitwise, if-join widening, let-binding propagation), generalizing
;;     _isBooleanExpr (jit.js:2151). Plus the typed-emission walk
;;     (emit-node / emit-as / module-for-typed) that drives the
;;     wasm_builder.vs typed primitives off the inference: f64.* when the
;;     pass proves monomorphic float, i32 when int, f64.convert_i32_s at a
;;     mixed if-join, ()→i32 vs ()→f64 framing per the proven root type.
;;   * src/vs/jit/wasm_builder.vs — the W27-7 typed-opcode surface
;;     (f64-convert-i32-s/u, f64-ne, the i32 bitwise family, i32-trunc).
;;   * SOUNDNESS ANCHOR: every number here is an f64 (JS double), so
;;     :float64 is the always-correct unboxed type; :int32 is sound only
;;     in the JS-int32 domain (bitwise, compare results, in-range
;;     literals, fold-proven arithmetic). Unprovable int `+ - *` widens to
;;     f64 — that is the "integer overflow into float" fidelity decision
;;     (verified: v_jit_wasm_w7_test.mjs §3 asserts the i32 path WOULD
;;     wrap 2^31-1+1 to -2^31 while the f64 path returns 2147483648 = JS).
;;
;; STAGED SEAM — the integrator lands at merge (the wave-8 analyzeList
;; hook pattern: lanes STAGE + REPORT, integrator wires). wasm_numtype.vs
;; reads a PURE plain-data tree, not live IR — so it needs no host bridge
;; and never loads in the production _maybeWireVsJitWasm path (which only
;; requires wasm-builder + jit-wasm). The two integration hooks:
;;
;;   (a) __vs_w7-project (node) → normalized tree. A jit.js bridge that
;;       projects a live IR node into wasm_numtype.vs's vector shape, using
;;       the SAME accessors _isBooleanExpr/_wCallOp already use
;;       (getTypeName, irGet, isCoreId, CORE_NAMES.get, jit.js:2151/838):
;;         IRLiteral{kind 0 int}        → [:literal :int   value]
;;         IRLiteral{kind 2/3 bool}     → [:literal :bool  true/false]
;;         IRLiteral{else}              → [:literal :other nil]
;;         IRCall{core fn → fn-key}     → [:call <fn-key> [projected args]]
;;             (+ - * → :+ :- :* ; / → :divide ; < > <= >= → :lt/:gt/:le/:ge ;
;;              bit-and/or/xor/shift → :bit-* ; inc/dec → :inc/:dec ;
;;              = not= / non-core → :unknown-fn)
;;         IRIf                         → [:if test then else]
;;         IRLet{single bindings}       → [:let [[sym-kw init]…] body]
;;         IRSymRef{local slot}         → [:local-ref sym-kw]
;;         else                         → [:unknown]
;;       The fn-key table is the keyword image of jit.js's _WASM_I32_BINOP
;;       widened with the f64/bitwise families.
;;
;;   (b) :num-type fact attachment. Cache infer-type's result on the IR
;;       node (the type-fact attachment point) so emit doesn't re-infer.
;;       This is the IR/analyzer hook the integrator pre-lands (DO NOT edit
;;       ir.js/analyzer.js from this lane — charter); until then the pass
;;       re-derives per node (cheap; the tree is small).
;;
;;   (c) routing. module-for (jit.js's framing entry, the always-()→i32
;;       Lane-0 default) consults wasm_numtype.vs/root-machine-type to pick
;;       the result signature and routes the body through emit-node when
;;       the root proves numeric; else it keeps the uniform-i32 slab path.
;;       Equivalent alt: emit-wat-literal/call/if consult the attached
;;       :num-type. The integrator picks the wiring (both are one-liners
;;       over the staged surface).
;;
;; BOUNDARY BOXING (charter part 3) — box to a TAG_FLOAT64 slab block ONLY
;; when a value crosses a call boundary, enters a collection, or returns to
;; the uniform-i32 slab ABI. A scalar f64 RETURN-to-JS needs no box (the
;; WebAssembly boundary converts f64→Number). The box/unbox REUSES r8a's
;; runtime_box_f64 / runtime_unbox_f64 (runtime.vs:2994/3005 — they EXIST;
;; 24-byte [16 CID][8 f64] block, r8a-float64-abi.md §1). NAMED KERNEL
;; DEMAND: those exports are not yet reachable as imports from a JIT module
;; — the gap is import-wiring (shared env.memory + import object, the §2
;; runtime ABI owned by the wasmtime lane), NOT the pair. During
;; coexistence the box/unbox is a JS shim behind the numbers-region fence (Q2 ruling);
;; test/helpers/jit_wasm_w7_parity.mjs SlabF64 models that exact cost as
;; the bench's boxed baseline.

;; ---- wave-6 lane K ----
;; The slab-value CLASSIFIER the K arms share (wave-6 lane K, 2026-09-08).
;; One scratch local (the w1r i32 truthiness scratch, numbox+1 — reserved
;; unconditionally by wuni/wmulti-local-bytes) holds the operand, emitted
;; ONCE (so a nested-call operand is never re-emitted); every class test is
;; a pure re-load of the CID word @+0 through that scratch. The vocabulary
;; is the kernel's own `fvk` (k_val: kval.vs) plus the collection-root CIDs
;; kncKind dispatches on:
;;   MAP root  0x99999999 (-1717986919)  VEC root 0x55555555 (1431655765)
;;   LIST root 0x11111111 (286331153)    RB root  0xFFFFFFFF (-1; tag@+256 20 map / 23 set)
;;   INT32 -791621423 · FLOAT64 -151587082 · STRING -1684234958 · BOOL_TRUE
;;   -1414812757 · BOOL_FALSE -2004318072 · NIL -353703190 · forms 'list'
;;   'vect' 'map ' 'set ' 'keyw' 'rgxp' 'bign' 'bdec' 'rato' · NODE 'N???' /
;;   ANODE 'A???' (kernel_collections.vs NODE_*/ANODE_* — every key's top byte is 'N' or
;;   'A'; no other CID or form key carries either) · SFRM / SBND.
;; A kernel block initialised through eve.vs init_block_extcid has CID word 0
;; and its type TAG @+256 (T_SSTRUCT 0x1A / T_SSHAPE 0x1D / …). A kernel SET is
;; a MAP root with KNC_FLAG_SET (bit 1) at hamt.vs ROOT_FLAGS_OFF 517.
;; HANDLES (an offset ≥ memory.size*64K — the negative uni handle read
;; unsigned) are the JS-heap classes; hostless they cannot exist (kernel_collections.vs
;; fromVal names it), on Node the surviving ones (Cons/LazySeq/Scope/NsContext,
;; the analyzer's JS records) are never Refs — so typeByte answers -1 and
;; isRef false for them exactly as the JS legs do; the one class where that
;; would be wrong, an eve-heap Ref, is deleted (core_host.vs:5041).
(defn w6k-scratch [mb] (+ (numbox-scratch mb) 1))
(defn w6k-arm-ok? [mb] (and (uni-flag mb) (>= (numbox-scratch mb) 0)))
;; [ ] → [lo] the CID word @+0 of the scratch operand
(defn w6k-emit-lo [mb]
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/i32-load mb 2 0))
;; [ ] → [0/1] lo == k
(defn w6k-emit-lo-eq [mb k]
  (w6k-emit-lo mb)
  (vs.jit.wasm-builder/i32-const-int mb k)
  (vs.jit.wasm-builder/i32-eq mb))
;; [ ] → [byte] the type tag @+256 of the scratch operand
(defn w6k-emit-tag [mb]
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/i32-load8-u mb 0 256))
;; [ ] → [0/1] the scratch operand is an out-of-slab HANDLE (or 0)
(defn w6k-emit-handle-p [mb]
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/memory-size mb)
  (vs.jit.wasm-builder/i32-const-int mb 65536)
  (vs.jit.wasm-builder/i32-mul mb)
  (vs.jit.wasm-builder/i32-ge-u mb))
;; [ ] → [0/1] lo is a kernel COLLECTION root CID (map / vec / list / rb)
(defn w6k-emit-coll-root-p [mb]
  (w6k-emit-lo-eq mb -1717986919)
  (w6k-emit-lo-eq mb 1431655765)
  (vs.jit.wasm-builder/i32-or mb)
  (w6k-emit-lo-eq mb 286331153)
  (vs.jit.wasm-builder/i32-or mb)
  (w6k-emit-lo-eq mb -1)
  (vs.jit.wasm-builder/i32-or mb))
;; [ ] → [0/1] lo's top byte is 'N' (NODE) or 'A' (ANODE) — a flat IR / analyzer node
(defn w6k-emit-node-p [mb]
  (w6k-emit-lo mb)
  (vs.jit.wasm-builder/i32-const mb 24)
  (vs.jit.wasm-builder/i32-shr-u mb)
  (vs.jit.wasm-builder/local-tee mb (w6k-scratch mb))   ;; scratch := top byte (operand no longer needed)
  (vs.jit.wasm-builder/i32-const mb 0x4e)
  (vs.jit.wasm-builder/i32-eq mb)
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/i32-const mb 0x41)
  (vs.jit.wasm-builder/i32-eq mb)
  (vs.jit.wasm-builder/i32-or mb))
;; Emit `operand` ONCE into the scratch: [ ] → [ ]
(defn w6k-emit-operand-to-scratch [mb operand env]
  (w6-emit-host-operand mb operand env)
  (vs.jit.wasm-builder/local-set mb (w6k-scratch mb)))

;; __vs-typeByte (core_host.vs -wcw-type-byte), TOTAL over slab values → RAW i32:
;;   nil (0) / HANDLE / any non-collection block → -1 (the JS bail)
;;   MAP root → 238 when the SET flag is set, else 237 (a knc map answers T_MAP
;;             for every size — the JS leg folds T_AM back to T_MAP)
;;   VEC root → 18 · LIST root → 19 · RB root → its tag (20 sorted-map / 23
;;             sorted-set; any other tag on an RB CID is a corrupt block → trap)
;;   CID 0 (init_block_extcid) → 26 when tag@+256 is T_SSTRUCT 0x1A (the JS
;;             `-ss-is?` arm), else 0 (the JS `eve-read-u8` of that zero header byte)
(defn w6k-emit-type-byte [mb operand env]
  (w6k-emit-operand-to-scratch mb operand env)
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/i32-eqz mb)                          ;; off == 0 (nil sentinel)?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb -1)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-handle-p mb)                                    ;; out-of-slab handle?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb -1)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-lo-eq mb -1717986919)                           ;; MAP root?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/i32-load8-u mb 0 517)               ;; ROOT_FLAGS_OFF
  (vs.jit.wasm-builder/i32-const mb 1)                      ;; KNC_FLAG_SET
  (vs.jit.wasm-builder/i32-and mb)
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb 238)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (vs.jit.wasm-builder/i32-const mb 237)
  (vs.jit.wasm-builder/wasm-buffer-end mb)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-lo-eq mb 1431655765)                            ;; VEC root?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb 18)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-lo-eq mb 286331153)                             ;; LIST root?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb 19)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-lo-eq mb -1)                                    ;; RB (sorted) root?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (w6k-emit-tag mb)
  (vs.jit.wasm-builder/i32-const mb 20)
  (vs.jit.wasm-builder/i32-eq mb)
  (w6k-emit-tag mb)
  (vs.jit.wasm-builder/i32-const mb 23)
  (vs.jit.wasm-builder/i32-eq mb)
  (vs.jit.wasm-builder/i32-or mb)
  (vs.jit.wasm-builder/if-result-i32 mb)
  (w6k-emit-tag mb)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)                    ;; unreachable — an RB CID with a foreign tag
  (vs.jit.wasm-builder/wasm-buffer-end mb)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-lo mb)
  (vs.jit.wasm-builder/i32-eqz mb)                          ;; CID 0: an init_block_extcid block?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (w6k-emit-tag mb)
  (vs.jit.wasm-builder/i32-const mb 0x1a)
  (vs.jit.wasm-builder/i32-eq mb)
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb 26)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (vs.jit.wasm-builder/i32-const mb 0)
  (vs.jit.wasm-builder/wasm-buffer-end mb)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (vs.jit.wasm-builder/i32-const mb -1)
  (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end cid-0
  (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end rb
  (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end list
  (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end vec
  (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end map
  (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end handle
  (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end zero
  0x7f)

;; __vs-collRefAbs (kernel_collections.vs collRefAbs): the operand ITSELF when it is a kernel
;; collection root (the reader ops r.cp/r.g/r.t/r.c take that abs), else -1 —
;; the objmodel arms' host-fallback signal. [ ] → [abs | -1] raw i32.
(defn w6k-emit-coll-abs-scratch [mb]
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/i32-eqz mb)
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb -1)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-handle-p mb)
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb -1)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-coll-root-p mb)
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (vs.jit.wasm-builder/i32-const mb -1)
  (vs.jit.wasm-builder/wasm-buffer-end mb)
  (vs.jit.wasm-builder/wasm-buffer-end mb)
  (vs.jit.wasm-builder/wasm-buffer-end mb))
(defn w6k-emit-coll-abs [mb operand env]
  (w6k-emit-operand-to-scratch mb operand env)
  (w6k-emit-coll-abs-scratch mb))
;; the same over a value already held in wasm local `slot` (the conjSlab arm's locals)
(defn w6k-emit-coll-abs-of-local [mb slot]
  (vs.jit.wasm-builder/local-get mb slot)
  (vs.jit.wasm-builder/local-set mb (w6k-scratch mb))
  (w6k-emit-coll-abs-scratch mb))

;; __vs-isRef (core_host.vs -isRefV — `x instanceof Ref`; every kernel collection
;; root decodes to a Ref (kernel_collections.vs fromVal kinds 16-18 → registerKnc/refOf), and
;; so does every flat IR / analyzer NODE the jit/ir readers guard with it
;; (jit_host.vs isRefBridge: a flat node with a type name)). [ ] → [0/1] raw.
;; Scalars, strings, keywords, reader FORMS, nil, handles → 0.
(defn w6k-emit-is-ref-raw [mb operand env]
  (w6k-emit-operand-to-scratch mb operand env)
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/i32-eqz mb)
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb 0)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-handle-p mb)
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb 0)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-coll-root-p mb)
  (w6k-emit-node-p mb)                                      ;; (consumes the scratch last)
  (vs.jit.wasm-builder/i32-or mb)
  (vs.jit.wasm-builder/wasm-buffer-end mb)
  (vs.jit.wasm-builder/wasm-buffer-end mb))
;; boxed canonical BOOL offset (the named-call inference default, w6-mt-host)
(defn w6k-emit-is-ref [mb operand env]
  (w6k-emit-is-ref-raw mb operand env)
  (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))
  (w6-mt-host))

;; __vs-isObject (analyzer_host.vs isObject: `(!!x && typeof x === 'object')`, a fn
;; → false; the S3 arm's `|| isSlabForm`): TOTAL over slab values → boxed BOOL.
;;   nil → false · INT32 / FLOAT64 / STRING / BOOL / NIL / 'bign' → false
;;   reader FORMS 'list' 'vect' 'map ' 'set ' 'keyw' → true (the folded arm's set)
;;   'rgxp' 'bdec' 'rato' (JS RegExp / bigdec / ratio records) → true
;;   kernel collection roots · NODE / ANODE blocks · SFRM / SBND · CID-0 kernel
;;   blocks (structs, shapes) → true
;;   a HANDLE → unreachable: a JS-heap object answers true and a JS fn value false,
;;   and the two cannot be told apart in-module — a loud trap, never a guess.
(defn w6k-emit-is-object [mb operand env]
  (w6k-emit-operand-to-scratch mb operand env)
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/i32-eqz mb)
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb 0)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-handle-p mb)
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)                    ;; unreachable — a JS-heap receiver
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-lo-eq mb 1818850164)                            ;; 'list'
  (w6k-emit-lo-eq mb 1986356000)                            ;; 'vect'
  (vs.jit.wasm-builder/i32-or mb)
  (w6k-emit-lo-eq mb 1835102240)                            ;; 'map '
  (vs.jit.wasm-builder/i32-or mb)
  (w6k-emit-lo-eq mb 1936028704)                            ;; 'set '
  (vs.jit.wasm-builder/i32-or mb)
  (w6k-emit-lo-eq mb 1801812343)                            ;; 'keyw'
  (vs.jit.wasm-builder/i32-or mb)
  (w6k-emit-lo-eq mb 1919383664)                            ;; 'rgxp'
  (vs.jit.wasm-builder/i32-or mb)
  (w6k-emit-lo-eq mb 1650746723)                            ;; 'bdec'
  (vs.jit.wasm-builder/i32-or mb)
  (w6k-emit-lo-eq mb 1918989423)                            ;; 'rato'
  (vs.jit.wasm-builder/i32-or mb)
  (w6k-emit-lo-eq mb 1397117517)                            ;; 'SFRM'
  (vs.jit.wasm-builder/i32-or mb)
  (w6k-emit-lo-eq mb 1396854340)                            ;; 'SBND'
  (vs.jit.wasm-builder/i32-or mb)
  (w6k-emit-lo mb)
  (vs.jit.wasm-builder/i32-eqz mb)                          ;; CID 0 (struct / shape / kernel record)
  (vs.jit.wasm-builder/i32-or mb)
  (w6k-emit-coll-root-p mb)
  (vs.jit.wasm-builder/i32-or mb)
  (w6k-emit-node-p mb)                                      ;; (consumes the scratch last)
  (vs.jit.wasm-builder/i32-or mb)
  (vs.jit.wasm-builder/wasm-buffer-end mb)
  (vs.jit.wasm-builder/wasm-buffer-end mb)
  (vs.jit.wasm-builder/wasm-buffer-call mb (boxbool-fi mb))
  (w6-mt-host))

;; __vs-toIntOff (jit_host.vs -uniToIntOff: knc.toInt(idx|0) → an INT32 block):
;; an INT32 box IS that block (identity); a FLOAT64 box → box_i32(trunc); any
;; other class → unreachable (the JS `|0` coerces a non-number to 0 silently —
;; a recorded narrowing, never reproduced). [ ] → [INT32 block off].
(defn w6k-emit-int-off [mb operand env]
  (w6k-emit-operand-to-scratch mb operand env)
  (w6k-emit-lo-eq mb -791621423)                            ;; INT32?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-lo-eq mb -151587082)                            ;; FLOAT64?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (w5-unbox-f64-inline mb)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0xfc)                    ;; i32.trunc_sat_f64_s
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x02)
  (vs.jit.wasm-builder/wasm-buffer-call mb 0)                        ;; box_i32 (uni frozen funcidx 0)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)                    ;; unreachable — a non-numeric index
  (vs.jit.wasm-builder/wasm-buffer-end mb)
  (vs.jit.wasm-builder/wasm-buffer-end mb))

;; __vs-vecKeyInt (jit_host.vs -uniVecKeyInt: `typeof key === 'number'` ? toInt :
;; -1): INT32 box → itself · FLOAT64 box → box_i32(trunc) · else -1 (the
;; vecGetArm's not-found signal, never a throw). [ ] → [INT32 block off | -1].
(defn w6k-emit-veckey-int [mb operand env]
  (w6k-emit-operand-to-scratch mb operand env)
  (w6k-emit-lo-eq mb -791621423)
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-lo-eq mb -151587082)
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (w5-unbox-f64-inline mb)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0xfc)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x02)
  (vs.jit.wasm-builder/wasm-buffer-call mb 0)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (vs.jit.wasm-builder/i32-const mb -1)
  (vs.jit.wasm-builder/wasm-buffer-end mb)
  (vs.jit.wasm-builder/wasm-buffer-end mb))

;; __vs-scopeFrameAbs (scope_host.vs scopeFrameAbs: the SFRAME abs when 'SFRM'@+0,
;; else -1): the operand itself when it is an in-slab SFRAME block. [ ] → [abs | -1].
(defn w6k-emit-sframe-abs [mb operand env]
  (w6k-emit-operand-to-scratch mb operand env)
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/i32-eqz mb)
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb -1)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-handle-p mb)
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb -1)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-lo-eq mb 1397117517)                            ;; 'SFRM'
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (vs.jit.wasm-builder/i32-const mb -1)
  (vs.jit.wasm-builder/wasm-buffer-end mb)
  (vs.jit.wasm-builder/wasm-buffer-end mb)
  (vs.jit.wasm-builder/wasm-buffer-end mb))
;; __vs-toKeyOff (kernel_collections.vs toKey — the kernel MAP-KEY codec, kmap.vs): the key leaf the
;; reader ops r.cp / r.g take, built in-module from the slab VALUE:
;;   INT32 / FLOAT64 box → k.tkn(f64)   [the JS leg: tkn over the number; box_key_i32 spells
;;                                       the same prefix-0 + f64 bytes]
;;   STRING_LEAF          → k.tks(bytes@+24, len@+16)   [a keyword LITERAL interns as the
;;                          STRING_LEAF of its ':'-text (jit_host.vs w1InternStrBridge), so
;;                          `(get m :k)` keys exactly as `{:k v}` was built]
;;   BOOL_TRUE / BOOL_FALSE → k.tkb(1 / 0) · nil (0 or the NIL block) → k.tkz()
;;   a kernel collection root → k.tkr(abs)   [the composite-key leaf]
;;   anything else (a 'keyw' VALUE block, a form, a node, a handle) → unreachable — the
;;   JS leg throws "unsupported knc key" for every one of these too (a 'keyw' value's ':'
;;   spelling would need a fresh byte buffer; recorded, never guessed).
;; `ombase` is the objmodel bundle base: tkn = +4, tks = +5, tkb = +6, tkz = +7, tkr = +8.
(defn w6k-emit-key-off [mb operand env ombase]
  (w6k-emit-operand-to-scratch mb operand env)
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/i32-eqz mb)                          ;; nil sentinel 0?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/wasm-buffer-call mb (+ ombase 7))              ;; tkz()
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-handle-p mb)
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)                    ;; unreachable — a JS-heap key
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-lo-eq mb -791621423)                            ;; INT32?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (w5-uni-unbox-i32 mb)
  (vs.jit.wasm-builder/f64-convert-i32-s mb)
  (vs.jit.wasm-builder/wasm-buffer-call mb (+ ombase 4))              ;; tkn(f64)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-lo-eq mb -151587082)                            ;; FLOAT64?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (w5-unbox-f64-inline mb)
  (vs.jit.wasm-builder/wasm-buffer-call mb (+ ombase 4))              ;; tkn(f64)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-lo-eq mb -1684234958)                           ;; STRING_LEAF?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/i32-const mb 24)
  (vs.jit.wasm-builder/i32-add mb)                          ;; bytes @+24
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/i32-load mb 2 16)                    ;; len @+16
  (vs.jit.wasm-builder/wasm-buffer-call mb (+ ombase 5))              ;; tks(src, len)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-lo-eq mb -1414812757)                           ;; BOOL_TRUE?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb 1)
  (vs.jit.wasm-builder/wasm-buffer-call mb (+ ombase 6))              ;; tkb(1)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-lo-eq mb -2004318072)                           ;; BOOL_FALSE?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/i32-const mb 0)
  (vs.jit.wasm-builder/wasm-buffer-call mb (+ ombase 6))              ;; tkb(0)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-lo-eq mb -353703190)                            ;; NIL block?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/wasm-buffer-call mb (+ ombase 7))              ;; tkz()
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (w6k-emit-coll-root-p mb)                                 ;; a kernel collection root?
  (vs.jit.wasm-builder/if-result-i32 mb)
  (vs.jit.wasm-builder/local-get mb (w6k-scratch mb))
  (vs.jit.wasm-builder/wasm-buffer-call mb (+ ombase 8))              ;; tkr(abs)
  (vs.jit.wasm-builder/wasm-buffer-else mb)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)                    ;; unreachable — an unkeyable class
  (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end coll
  (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end nil-block
  (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end false
  (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end true
  (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end string
  (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end float
  (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end int
  (vs.jit.wasm-builder/wasm-buffer-end mb)                           ;; end handle
  (vs.jit.wasm-builder/wasm-buffer-end mb))                          ;; end zero
;; ---- end wave-6 lane K ----
;; ---- wave-6 lane Z ----
;; Lane R's slab-frame primitive arms — the two halves the eight arms in w5-emit-uni-call
;; share (the arm block there carries the contract).
(defn w6z-emit-frame-slot-addr [mb node env]
  ;; [abs + 24 + 4*i]: abs unboxed (a tv-boxed INT32 normalizes to its payload, a raw
  ;; offset passes through — the __vs-setInit idiom); a LITERAL int index folds to ONE
  ;; i32.const; a dynamic index is unboxed and shifted.
  (let [a1 (call-arg node 1)]
    (do (w6-emit-host-operand-unboxed mb (call-arg node 0) env)          ;; [abs]
        (if (and (= (__vs-w-type-key a1) 0x4e4c4954) (= (ir-lit-kind a1) 0))
          (do (vs.jit.wasm-builder/i32-const mb (+ 24 (* 4 (ir-lit-int a1))))
              (vs.jit.wasm-builder/i32-add mb))                                 ;; [abs+24+4*lit]
          (do (w6-emit-host-operand-unboxed mb a1 env)                          ;; [abs, i]
              (vs.jit.wasm-builder/i32-const mb 2)
              (vs.jit.wasm-builder/i32-shl mb)                                  ;; [abs, 4i]
              (vs.jit.wasm-builder/i32-add mb)                                  ;; [abs+4i]
              (vs.jit.wasm-builder/i32-const mb 24)
              (vs.jit.wasm-builder/i32-add mb)))                                ;; [abs+4i+24]
        :ok)))
(defn w6z-emit-frame-store-off [mb node env]
  ;; the Off/Str store operand: a slab offset with NIL normalized to 0 (R's Node body
  ;; `(if (nil? off) 0 off)`). The b12-gen20 refslot-nilnorm idiom verbatim (w5-anode-
  ;; push-ref-n): hold the operand ONCE in the w1r truthiness scratch (numbox+1), multiply
  ;; by (word0 != NIL). A 0 operand reads addr 0 in-bounds and never matches → 0*1 = 0.
  (let [s (+ (numbox-scratch mb) 1)]
    (do (w6-emit-host-operand mb node env)                        ;; [off]
        (vs.jit.wasm-builder/local-tee mb s)                      ;; [off]        s := off
        (vs.jit.wasm-builder/local-get mb s)                      ;; [off, off]
        (vs.jit.wasm-builder/i32-load mb 2 0)                     ;; [off, word0]
        (vs.jit.wasm-builder/i32-const mb -353703190)             ;; NIL 0xeaeaeaea
        (vs.jit.wasm-builder/i32-ne mb)                           ;; [off, notNil]
        (vs.jit.wasm-builder/i32-mul mb)                          ;; [off | 0]
        :ok)))
;; ---- end wave-6 lane Z ----

;; ---- wave-7 lane I ----
;; The IR ref-field WALK SUBSTRATE, native.
;;
;; WHY THIS EXISTS. The generic IR walks the emitter needs (does this body
;; reference the self slot? does it emit a collection literal? does it contain
;; an IRRecur?) lived in jit_host.vs as `-cwWalk` / `-w4Refs` / `-w4ValRef` /
;; `-w4HasColl`, each reading `(aget (irTypes) typeName).fields` — a JS-heap
;; type-descriptor array — and branching on a DYNAMIC `irIsSeq` test per field.
;; Both of those are JS-heap reads the hostless leg cannot make, so every
;; caller in this file went out through a host row (`__vs-w4-*`).
;;
;; THE REP. The field descriptor is STATIC per node type: ir_host.vs's
;; IR_TYPE_SHAPES fixes, for all 26 IR node types, which fields are `"ref"`
;; and (by the ctor that builds them, ir.vs vs-emit-*) whether each ref field
;; holds ONE node or a SEQ of nodes. So the table is expressed here as two
;; typekey-keyed field-name vectors — node-valued refs and seq-valued refs —
;; and the dynamic `irIsSeq` probe disappears. The typekeys are the same
;; four-byte tags this file already compares against everywhere
;; (0x4e4c4f43 = 'NLOC' = IRLocal, …; ir.vs:938 names 'NCAT' for IRCatch).
;;
;; VALUE-IDENTITY OF THE SPLIT. Every walk below is a pure `any?` predicate
;; that short-circuits on the first hit, so visiting node-refs before seq-refs
;; rather than in IR_TYPE_SHAPES declaration order cannot change the result.
;; The two fields whose runtime value is a MAP rather than a node or a seq
;; (IRDef `meta`, IRFn `meta`) are classified node-valued: the JS walk's
;; `irIsSeq` said false for them too and then read a type name off a map,
;; getting nil and returning false — here `__vs-w-type-key` of a map is 0 and
;; the walk returns false at the same edge, same value.
;;
;; THE GUARDED READ. `-w4CollFields` / `-wcsFields` used `guardedIrGet` (a
;; try/catch that treats a throwing field read as absent) because the JS walk
;; asked EVERY declared field of a type for its value, and a flat/headerless
;; child could make a read throw. The static table only ever asks for a field
;; the node's own type declares, so that edge does not arise and the walk needs
;; no catch arm — which is what makes it emittable at all (kernel_collections.vs has no try).
(defn w7i-node-refs [tk]                                   ;; ref fields holding ONE node
  (cond
    (= tk 0x4e515420) ["form"]                             ;; IRQuote
    (= tk 0x4e534221) ["target" "val"]                     ;; IRSetBang
    (= tk 0x4e434154) ["body"]                             ;; IRCatch
    (= tk 0x4e4a5320) ["template"]                         ;; IRJsStar
    (= tk 0x4e43414c) ["fn"]                               ;; IRCall
    (= tk 0x4e444546) ["init" "meta"]                      ;; IRDef
    (= tk 0x4e464e20) ["body" "meta"]                      ;; IRFn
    (= tk 0x4e4c4554) ["body"]                             ;; IRLet
    (= tk 0x4e494620) ["test" "then" "else"]               ;; IRIf
    (= tk 0x4e4c5020) ["body"]                             ;; IRLoop
    (= tk 0x4e544852) ["expr"]                             ;; IRThrow
    (= tk 0x4e545259) ["body" "finally"]                   ;; IRTry
    (= tk 0x4e494e54) ["target"]                           ;; IRInterop
    (= tk 0x4e415754) ["expr"]                             ;; IRJsAwait
    (= tk 0x4e4c464e) ["body"]                             ;; IRLetfn
    :else []))
(defn w7i-seq-refs [tk]                                    ;; ref fields holding a SEQ of nodes
  (cond
    (= tk 0x4e4d4150) ["keys" "vals"]                      ;; IRMap
    (= tk 0x4e564543) ["items"]                            ;; IRVector
    (= tk 0x4e534554) ["items"]                            ;; IRSet
    (= tk 0x4e4a5320) ["args"]                             ;; IRJsStar
    (= tk 0x4e43414c) ["args"]                             ;; IRCall
    (= tk 0x4e464e20) ["params"]                           ;; IRFn
    (= tk 0x4e4c4554) ["bindings"]                         ;; IRLet
    (= tk 0x4e444f20) ["forms"]                            ;; IRDo
    (= tk 0x4e4c5020) ["bindings"]                         ;; IRLoop
    (= tk 0x4e524543) ["args"]                             ;; IRRecur
    (= tk 0x4e545259) ["catches"]                          ;; IRTry
    (= tk 0x4e494e54) ["args"]                             ;; IRInterop
    (= tk 0x4e4e4557) ["args"]                             ;; IRNew
    (= tk 0x4e4c464e) ["bindings"]                         ;; IRLetfn
    :else []))

;; ── walk 1: does the tree reference the self slot `s`? (-w4Refs) ──────
;; An IRLocal at slot s is the hit; every other node recurses through its ref
;; fields. No fn-boundary prune: the JS row had none either (an inner closure
;; that closes over the self local IS a use).
(defn w7i-refs-slot? [n s]
  (let [tk (__vs-w-type-key n)]
    (cond
      (= tk 0) false
      (= tk 0x4e4c4f43) (= (__vs-irGet n "slot") s)
      :else
      (let [nr (w7i-node-refs tk)
            hit (loop [i 0]
                  (if (>= i (-vcount nr))
                    false
                    (let [c (__vs-irGet n (-vnth nr i))]
                      (if (nil? c)
                        (recur (inc i))
                        (if (w7i-refs-slot? c s) true (recur (inc i)))))))]
        (if hit
          true
          (let [sr (w7i-seq-refs tk)]
            (loop [i 0]
              (if (>= i (-vcount sr))
                false
                (let [c (__vs-irGet n (-vnth sr i))]
                  (if (nil? c)
                    (recur (inc i))
                    (let [k (ir-count c)
                          h (loop [j 0]
                              (if (>= j k)
                                false
                                (if (w7i-refs-slot? (__vs-irNth c j) s)
                                  true
                                  (recur (inc j)))))]
                      (if h true (recur (inc i))))))))))))))

;; ── walk 2: a self-ref in VALUE position (-w4ValRef) ──────────────────
;; Same walk, one exception: an IRCall's `fn` field that IS the self local is a
;; direct self-call, not a value reference, and is skipped. `fn` is the only
;; node-valued ref IRCall declares, so the skip is expressed as "for an IRCall,
;; do not descend node-refs at all when `fn` is the self local".
(defn w7i-self-local? [n s]
  (if (= (__vs-w-type-key n) 0x4e4c4f43) (= (__vs-irGet n "slot") s) false))
(defn w7i-val-ref? [n s]
  (let [tk (__vs-w-type-key n)]
    (cond
      (= tk 0) false
      (= tk 0x4e4c4f43) (= (__vs-irGet n "slot") s)
      :else
      (let [nr (w7i-node-refs tk)
            call? (= tk 0x4e43414c)
            hit (loop [i 0]
                  (if (>= i (-vcount nr))
                    false
                    (let [fname (-vnth nr i)
                          c (__vs-irGet n fname)]
                      (if (nil? c)
                        (recur (inc i))
                        (if (and call? (= fname "fn") (w7i-self-local? c s))
                          (recur (inc i))                  ;; direct self-CALL, not a value ref
                          (if (w7i-val-ref? c s) true (recur (inc i))))))))]
        (if hit
          true
          (let [sr (w7i-seq-refs tk)]
            (loop [i 0]
              (if (>= i (-vcount sr))
                false
                (let [c (__vs-irGet n (-vnth sr i))]
                  (if (nil? c)
                    (recur (inc i))
                    (let [k (ir-count c)
                          h (loop [j 0]
                              (if (>= j k)
                                false
                                (if (w7i-val-ref? (__vs-irNth c j) s)
                                  true
                                  (recur (inc j)))))]
                      (if h true (recur (inc i))))))))))))))

;; ── walk 3: does the tree contain a node of typekey `target`? (-cwWalk) ─
;; Prunes at IRFn (an inner fn owns its own recurs/awaits) and at `loop-stop`
;; (an IRLoop captures its own recurs). `loop-stop` 0 = no loop prune.
;; The JS row's `_jitArmGuard` call is deliberately absent: that guard is the
;; S8 tripwire that throws when the JS arm runs while disabled, and this walk
;; IS the not-JS arm.
(defn w7i-contains? [n target loop-stop]
  (let [tk (__vs-w-type-key n)]
    (cond
      (= tk 0) false
      (= tk target) true
      (= tk 0x4e464e20) false                              ;; IRFn — do not cross fn boundaries
      (and (not (= loop-stop 0)) (= tk loop-stop)) false
      :else
      (let [nr (w7i-node-refs tk)
            hit (loop [i 0]
                  (if (>= i (-vcount nr))
                    false
                    (let [c (__vs-irGet n (-vnth nr i))]
                      (if (nil? c)
                        (recur (inc i))
                        (if (w7i-contains? c target loop-stop) true (recur (inc i)))))))]
        (if hit
          true
          (let [sr (w7i-seq-refs tk)]
            (loop [i 0]
              (if (>= i (-vcount sr))
                false
                (let [c (__vs-irGet n (-vnth sr i))]
                  (if (nil? c)
                    (recur (inc i))
                    (let [k (ir-count c)
                          h (loop [j 0]
                              (if (>= j k)
                                false
                                (if (w7i-contains? (__vs-irNth c j) target loop-stop)
                                  true
                                  (recur (inc j)))))]
                      (if h true (recur (inc i))))))))))))))

;; ── walk 4: does the tree emit a collection literal? (-w4HasColl) ─────
;; IRVector / IRMap / IRSet are the hit; IRFn prunes (a nested closure emits
;; its own body).
(defn w7i-has-coll? [n]
  (let [tk (__vs-w-type-key n)]
    (cond
      (= tk 0) false
      (or (= tk 0x4e564543) (= tk 0x4e4d4150) (= tk 0x4e534554)) true
      (= tk 0x4e464e20) false                              ;; IRFn
      :else
      (let [nr (w7i-node-refs tk)
            hit (loop [i 0]
                  (if (>= i (-vcount nr))
                    false
                    (let [c (__vs-irGet n (-vnth nr i))]
                      (if (nil? c)
                        (recur (inc i))
                        (if (w7i-has-coll? c) true (recur (inc i)))))))]
        (if hit
          true
          (let [sr (w7i-seq-refs tk)]
            (loop [i 0]
              (if (>= i (-vcount sr))
                false
                (let [c (__vs-irGet n (-vnth sr i))]
                  (if (nil? c)
                    (recur (inc i))
                    (let [k (ir-count c)
                          h (loop [j 0]
                              (if (>= j k)
                                false
                                (if (w7i-has-coll? (__vs-irNth c j)) true (recur (inc j)))))]
                      (if h true (recur (inc i))))))))))))))

;; ── the shared meta/selfSlot head (-w4SelfSlot) ───────────────────────
;; nil meta, or a non-negative / absent selfSlot, means "anon — no self slot";
;; returns nil in that case, else the NEGATIVE slot.
;;
;; The JS row spelled its guard `typeof s !== 'number' || s >= 0`. The typeof
;; half is NOT reproduced with a number predicate here, on purpose: no such
;; predicate is resolvable inside vs.jit-wasm — `js-number?` is a jit_host /
;; core-host name and MEASURED 2026-09-09 by execution it does not resolve
;; ("TypeError: $.$ns.vs.jit-wasm/js-number? is not a function"), and
;; `__vs-isNumber` is not defined by any of the eight corpus files, so naming it
;; would ADD a host name to this module's surface to remove others. The two
;; reachable cases are covered without it: an ABSENT key reads nil and is caught
;; by the `nil?` arm, and a PRESENT selfSlot is written by the analyzer as an
;; integer slot (analyzer.vs finalizeSingleFn) — the only producer of the key —
;; so the typeof arm has no reachable input the `< 0` test mis-answers.
(defn w7i-self-slot [node]
  (let [m (__vs-irGet node "meta")]
    (if (nil? m)
      nil
      (let [s (get m "selfSlot")]
        (if (nil? s) nil (if (< s 0) s nil))))))

;; ── the four w4 body predicates, same-name native defns ──────────────
(defn body-uses-self-slot [node]
  (let [s (w7i-self-slot node)]
    (if (nil? s) false (w7i-refs-slot? (__vs-irGet node "body") s))))
(defn body-has-value-self-ref [node]
  (let [s (w7i-self-slot node)]
    (if (nil? s) false (w7i-val-ref? (__vs-irGet node "body") s))))
(defn __vs-w4-contains-recur [node]
  (w7i-contains? (__vs-irGet node "body") 0x4e524543 0x4e4c5020))   ;; IRRecur, stop at IRLoop
(defn __vs-w4-body-has-coll [node]
  (w7i-has-coll? (__vs-irGet node "body")))

;; closed-count is NOT ported here, and the reason is MEASURED, not a
;; preference (2026-09-09, by execution on this tree):
;;
;;   const rt = createRuntime(); _installJitWasmBridges(rt);
;;   typeof rt.isRef  →  "undefined"        (irGet / irNth / irCount /
;;                                           wasmInternStr / w_symref_name are
;;                                           all "function" after the same call)
;;
;; `__vs-isRef` munges to `runtime.isRef`, which the jit-wasm wire does NOT
;; register — not in _installJitWasmBridges and not in -jwwStep1's residue
;; rows — so a native body naming it resolves to
;; `$ns["vs.jit-wasm/__vs-isRef"]` and throws. Wave-7 §3 says to CALL lane K's
;; twin rather than port a second one; the twin is not reachable from this
;; runtime yet, and that is lane K's row to land.
;;
;; The guard is load-bearing, so it cannot simply be dropped: the JS row is
;; `(c && V.isRef(c)) ? V.count(c) : 0`, and `meta.closedOver` has TWO live
;; reps — a form-vec Ref (count it) and the RAW JS capture array
;; scope-closed-over returns (analyzer.vs:633-642), which must read 0. A
;; `(if (nil? c) 0 (count c))` would count the raw array instead. So the name
;; stays OPEN with its blocker named, and `w4ClosedCountBridge` stays in
;; jit_host.vs — see the WAVE 7 lane I unit 1 ledger row.

;; ── the w6 interned-offset rows ──────────────────────────────────────
;; `__vs-w-symref-name` is the intern-table read for a STATIC IRSymRef node
;; ('' when the node is not one, or the id does not resolve) and
;; `__vs-wasmInternStr` is the emit-time STRING_LEAF interner (-1 when no slab
;; is wired) — both already this module's own vocabulary, so these rows carry
;; no new crossing.
(defn w7i-tail-after-slash [nm]                            ;; nm.slice(nm.lastIndexOf('/') + 1)
  (subs nm (+ (.lastIndexOf nm "/") 1)))
(defn callee-off-sym [node]
  (let [nm (-wsrn node)]
    (if (= nm "") -1 (__vs-wasmInternStr nm))))
(defn interop-target-is-runtime [node]
  (= (-wsrn (__vs-irGet node "target")) "js/$"))
;; the bare callee name of an external IRCall → STRING_LEAF offset, or -1.
;; The three name REWRITES are the B15 J2 read-trio bank plus wave-6 lane K's
;; string-table row, carried verbatim: __vs-len → __vs-jsLen, __vs-nth and
;; __vs-formNth → __vs-jsNth (the host legs bake the js-twin's name), and
;; __vs-j6LookupString → the native ir.vs member `vs.ir/vs-lookup-string`.
;; `__vs-j4IrSha` is deliberately NOT rewritten (its native digest differs —
;; MEASURED, v_wave6_lane_k_unit3_test — and the cid is a cross-leg identity).
(defn callee-off [node]
  (let [nm0 (-wsrn (__vs-irGet node "fn"))]
    (if (= nm0 "")
      -1
      (let [tail (w7i-tail-after-slash nm0)
            head (subs nm0 0 (- (-vcount nm0) (-vcount tail)))
            nm (cond
                 (= tail "__vs-len")            (str head "__vs-jsLen")
                 (or (= tail "__vs-nth")
                     (= tail "__vs-formNth"))   (str head "__vs-jsNth")
                 (= tail "__vs-j6LookupString") "vs.ir/vs-lookup-string"
                 :else                          nm0)]
        (__vs-wasmInternStr nm)))))
;; is this IRCall an EXTERNAL call (the host-call arm lowers it to u.d{argc})?
;; A static IRSymRef callee, argc <= 3, and neither the full name nor its
;; post-slash tail is one of the w5 scalar ops (those lower inline).
(defn w7i-scalar-op? [nm]
  (or (= nm "+") (= nm "-") (= nm "*") (= nm "/") (= nm "inc") (= nm "dec")
      (= nm "<") (= nm ">") (= nm "<=") (= nm ">=") (= nm "=") (= nm "not=")
      (= nm "bit-and") (= nm "bit-or") (= nm "bit-xor")
      (= nm "bit-shift-left") (= nm "bit-shift-right")
      (= nm "unsigned-bit-shift-right")))
(defn call-external [node]
  (let [nm (-wsrn (__vs-irGet node "fn"))]
    (if (= nm "")
      false
      (let [a (__vs-irGet node "args")
            argc (if (nil? a) 0 (ir-count a))]
        (if (> argc 3)
          false
          (not (or (w7i-scalar-op? nm)
                   (w7i-scalar-op? (w7i-tail-after-slash nm)))))))))

;; the object-model GET-arm callee whitelist (jit_host OBJMODEL_ARM_CALLEES —
;; the P13 count arms and the Z1 conj write arm are hard-wired ON at P25
;; close; __vs-listCount stays out, T_LIST leg layout-unsound).
(defn objmodel-arm-callee-p [name]
  (if (or (= name "__vs-hmHasArm") (= name "__vs-hmGetArm")
          (= name "__vs-vecNthArm") (= name "__vs-vecGetArm")
          (= name "__vs-vecCount") (= name "__vs-hmCount")
          (= name "__vs-conjSlabArm"))
    1 0))
;; ---- end wave-7 lane I ----

;; ---- wave-7 lane I unit 3 ----
;; THE UNI-PATTERN RECOGNIZERS, native — the `wu*` family minus its map arm.
;;
;; WHAT THESE ARE. w5-emit-uni-call lowers four recognisable closure shapes to
;; trampoline calls instead of minting a closure: a `.reduce` with a named
;; reducer and a named-or-self `pre`, a `.map` whose lambda calls a named `g`
;; with the element at one argument position and pure captures elsewhere, a
;; `(g arr (fn [el] (= (.-field el) CAP)))` predicate call, and the same
;; element-at-a-position shape under `__vs-arrMap`. Each recognizer either
;; matches and yields a record, or answers nil and the arm gaps.
;;
;; THE REP. The JS rows built a `js/Object.` per match and the projections read
;; its props back — the classic pile-A "record wearing a JS object". Here each
;; recognizer answers a native VECTOR at fixed positions (nil when it does not
;; match), and the projections read it with `nth`. Positions are named by the
;; w7i-*-@ accessors below so no call site indexes by a bare integer.
;;
;; THE VOCABULARY, and why it adds NOTHING to this module's host surface. The
;; JS rows reached for `getTypeName` (a string type name), `guardedUnintern` (an
;; intern-id → string read) and `wasmInternString`. Each has an exact stand-in
;; already on this module's surface:
;;   getTypeName n  == "IRFoo"      ->  (= (__vs-w-type-key n) 0x4e...)
;;   unintern(symref.internId)      ->  (__vs-w-symref-name symref), '' when the
;;                                      node is not a static IRSymRef or the id
;;                                      does not resolve — the same two nil
;;                                      edges the JS `string?` guard caught
;;   wasmInternString(strip(interop.nameId))
;;                                  ->  (__vs-w6-name-off interop), -1 on a
;;                                      non-string, and the '.-'/'.' sigil strip
;;                                      is byte-identical to -wuField's
;;   the method-name tests ("map" / "reduce")
;;                                  ->  (= (__vs-w6-name-off node)
;;                                         (__vs-wasmInternStr "map")), because
;;                                      interning is a fixed point per string.
;;                                      For a `.-f` nameId the two spellings
;;                                      disagree ('-f' vs 'f') and BOTH miss
;;                                      "map"/"reduce", so the answer is equal.
;; `w7i-refs-slot?` (the lane-I walk substrate above) IS `-refsSlot`: same
;; IRLocal-at-slot test, same ref-field recursion, and the `guardedIrGet` the JS
;; row needed is unnecessary over the static field table.
;;
;; NOT PORTED HERE, and the reason is MEASURED (2026-09-09): the `wu_map_*`
;; five. `-wuMap` branches on `nclosed`, the COUNT of the fn's
;; `meta.closedOver`, behind a `v-is-ref-js` guard — the same guard that keeps
;; `closed-count` open, and for the same reason: `closedOver` has two
;; live reps (a form-vec Ref to count, and the raw JS capture array
;; scope-closed-over returns, which must read 0) and the jit-wasm runtime
;; carries no `isRef` row (`typeof rt.isRef === "undefined"` after
;; `_installJitWasmBridges(createRuntime())`). Owner: lane K.

;; ── record accessors ─────────────────────────────────────────────────
;; reduce:   [reducerName preName preSelf preSlot init]
(defn w7i-rd-reducer [r] (-vnth r 0))
(defn w7i-rd-pre-name [r] (-vnth r 1))
(defn w7i-rd-pre-self [r] (-vnth r 2))
(defn w7i-rd-pre-slot [r] (-vnth r 3))
;; mcn:      [gname elemPos capNodes]
(defn w7i-mc-gname [r] (-vnth r 0))
(defn w7i-mc-elempos [r] (-vnth r 1))
(defn w7i-mc-caps [r] (-vnth r 2))
;; predcall: [fieldOff capNode]
(defn w7i-pc-field-off [r] (-vnth r 0))
(defn w7i-pc-cap [r] (-vnth r 1))
;; arrmap:   [selfSlot gname elemPos capNodes]
(defn w7i-am-self-slot [r] (-vnth r 0))
(defn w7i-am-gname [r] (-vnth r 1))
(defn w7i-am-elempos [r] (-vnth r 2))
(defn w7i-am-caps [r] (-vnth r 3))

;; ── the shared little readers ────────────────────────────────────────
;; is `n` a PURE capture expr — value-equal whether evaluated once at the call
;; site or per element? Only a local / literal / var-ref, or a property-GET
;; chain over such. NOTE the JS returns TRUE for a NON-node (`if
;; (!getTypeName(n)) return true`) — the OPPOSITE default from -refsSlot. Kept.
(defn w7i-pure-cap? [n]
  (let [tk (__vs-w-type-key n)]
    (cond
      (= tk 0) true                                        ;; non-node — JS default
      (or (= tk 0x4e4c4f43) (= tk 0x4e4c4954) (= tk 0x4e565246)) true  ;; Local/Literal/VarRef
      (= tk 0x4e494e54) (if (= (ir-interop-kind n) 1)  ;; Interop, property GET only
                          (w7i-pure-cap? (__vs-irGet n "target"))
                          false)
      :else false)))
;; the single-param IRFn shape every recognizer opens with: the param slot, or
;; nil when the shape does not match.
(defn w7i-sole-param-slot [fn-node]
  (let [params (__vs-irGet fn-node "params")]
    (if (nil? params)
      nil
      (if (= (ir-count params) 1)
        (__vs-irGet (__vs-irNth params 0) "slot")
        nil))))
;; is `n` the element local (an IRLocal at the lambda's param slot)?
(defn w7i-is-el? [n pslot]
  (if (= (__vs-w-type-key n) 0x4e4c4f43) (= (__vs-irGet n "slot") pslot) false))
;; the arg scan _wuMcN and _wuArrMap share: EXACTLY one arg must BE the element;
;; every other must be element-independent AND pure. Returns elemPos, or -1 to
;; REJECT (both of the JS's null paths). The JS threaded a `caps` array it
;; pushed onto; here the caps are collected by w7i-scan-caps in the same
;; argument order, so the scan itself stays a pure function of (ba, k, pslot).
(defn w7i-scan-elempos [ba k i pslot elem-pos]
  (if (>= i k)
    elem-pos
    (let [ai (__vs-irNth ba i)]
      (if (w7i-is-el? ai pslot)
        (if (>= elem-pos 0)
          -1                                               ;; a second element arg → reject
          (w7i-scan-elempos ba k (+ i 1) pslot i))
        (if (or (w7i-refs-slot? ai pslot) (not (w7i-pure-cap? ai)))
          -1
          (w7i-scan-elempos ba k (+ i 1) pslot elem-pos))))))
(defn w7i-scan-caps [ba k i pslot acc]
  (if (>= i k)
    acc
    (let [ai (__vs-irNth ba i)]
      (if (w7i-is-el? ai pslot)
        (w7i-scan-caps ba k (+ i 1) pslot acc)
        (w7i-scan-caps ba k (+ i 1) pslot (-vconj acc ai))))))

;; ── _wuReduce: (.reduce arr (fn [acc el] (reducer acc (pre el))) init) ──
;; reducer is a named sibling; pre is named OR the enclosing fn's self-slot (a
;; NEGATIVE local → self-recursive reduce).
(defn w7i-method-is? [node name]
  ;; the method-name test, by interned OFFSET. Requires a LIVE intern: in the
  ;; cold regime (no kernel ctx wired) wasmInternStr answers -1 for EVERY
  ;; string, and without the `>= 0` arm a -1 == -1 compare would match any
  ;; method name. With it, a cold read answers "no match" — the arm then GAPS
  ;; to the JS emitter, which is the safe direction (a gap cannot emit wrong
  ;; bytes) and is unreachable during a real emit, where the ctx is always
  ;; wired (MEASURED 2026-09-09: interning LIVE, real offsets).
  (let [off (-w6noff node)]
    (if (< off 0) false (= off (__vs-wasmInternStr name)))))

(defn w7i-wu-reduce [node]
  (if (not (= (ir-interop-kind node) 0))
    nil                                                    ;; method call only
    (if (not (w7i-method-is? node "reduce"))
      nil
      (let [a (-ir-args node)]
        (if (if (nil? a) true (not (= (ir-count a) 2)))
          nil
          (let [fn- (__vs-irNth a 0)]
            (if (not (= (__vs-w-type-key fn-) 0x4e464e20))
              nil
              (let [params (__vs-irGet fn- "params")]
                (if (if (nil? params) true (not (= (ir-count params) 2)))
                  nil
                  (let [acc-slot (__vs-irGet (__vs-irNth params 0) "slot")
                        el-slot (__vs-irGet (__vs-irNth params 1) "slot")
                        body (__vs-irGet fn- "body")]
                    (if (not (= (__vs-w-type-key body) 0x4e43414c))
                      nil
                      (let [rfn (__vs-irGet body "fn")]
                        (if (not (= (__vs-w-type-key rfn) 0x4e53594d))
                          nil
                          (let [reducer-name (-wsrn rfn)
                                ba (__vs-irGet body "args")]
                            (if (if (nil? ba) true (not (= (ir-count ba) 2)))
                              nil
                              (let [a0 (__vs-irNth ba 0)
                                    a1 (__vs-irNth ba 1)]
                                (if (not (w7i-is-el? a0 acc-slot))
                                  nil
                                  (if (not (= (__vs-w-type-key a1) 0x4e43414c))
                                    nil
                                    (let [pfn (__vs-irGet a1 "fn")
                                          pba (__vs-irGet a1 "args")]
                                      (if (if (nil? pba) true (not (= (ir-count pba) 1)))
                                        nil
                                        (let [parg (__vs-irNth pba 0)]
                                          (if (not (w7i-is-el? parg el-slot))
                                            nil
                                            (let [ptk (__vs-w-type-key pfn)]
                                              (cond
                                                (= ptk 0x4e53594d)
                                                (let [pre-name (-wsrn pfn)]
                                                  (if (if (= pre-name "") true (= reducer-name ""))
                                                    nil
                                                    [reducer-name pre-name false 0]))
                                                (= ptk 0x4e4c4f43)
                                                (let [ps (__vs-irGet pfn "slot")]
                                                  (if (if (nil? ps) true
                                                        (if (< ps 0) (= reducer-name "") true))
                                                    nil
                                                    [reducer-name nil true ps]))
                                                :else nil))))))))))))))))))))))))

;; ── _wuMcN: (.map arr (fn [el] (g a0 … el@pos … ak))) ────────────────
;; a named g, EXACTLY one arg is the element, every other element-independent
;; and pure. k == 2 with elemPos == 0 is the kind-3 (u.mc) domain _wuMap owns.
(defn w7i-wu-mcn [node]
  (if (not (= (ir-interop-kind node) 0))
    nil
    (if (not (w7i-method-is? node "map"))
      nil
      (let [a (-ir-args node)]
        (if (if (nil? a) true (not (= (ir-count a) 1)))
          nil
          (let [fn- (__vs-irNth a 0)]
            (if (not (= (__vs-w-type-key fn-) 0x4e464e20))
              nil
              (let [pslot (w7i-sole-param-slot fn-)]
                (if (nil? pslot)
                  nil
                  (let [body (__vs-irGet fn- "body")]
                    (if (not (= (__vs-w-type-key body) 0x4e43414c))
                      nil
                      (let [gfn (__vs-irGet body "fn")]
                        (if (not (= (__vs-w-type-key gfn) 0x4e53594d))
                          nil
                          (let [gname (-wsrn gfn)
                                ba (__vs-irGet body "args")
                                k (if (nil? ba) 0 (ir-count ba))]
                            (if (= gname "")
                              nil
                              (if (< k 2)
                                nil
                                (let [elem-pos (w7i-scan-elempos ba k 0 pslot -1)]
                                  (if (< elem-pos 0)
                                    nil
                                    (if (and (= k 2) (= elem-pos 0))
                                      nil                  ;; kind-3 domain — _wuMap's
                                      [gname elem-pos (w7i-scan-caps ba k 0 pslot [])])))))))))))))))))))

;; ── _wuPredcall: (g arr (fn [el] (= (.-field el) CAP))) ──────────────
(defn w7i-wu-predcall [node]
  (if (not (= (__vs-w-type-key node) 0x4e43414c))
    nil
    (let [fn- (__vs-irGet node "fn")]
      (if (not (= (__vs-w-type-key fn-) 0x4e53594d))
        nil
        (let [args (__vs-irGet node "args")]
          (if (if (nil? args) true (not (= (ir-count args) 2)))
            nil
            (let [pred (__vs-irNth args 1)]
              (if (not (= (__vs-w-type-key pred) 0x4e464e20))
                nil
                (let [pslot (w7i-sole-param-slot pred)]
                  (if (nil? pslot)
                    nil
                    (let [body (__vs-irGet pred "body")]
                      (if (not (= (__vs-w-type-key body) 0x4e43414c))
                        nil
                        (let [bfn (__vs-irGet body "fn")]
                          (if (not (= (-wsrn bfn) "="))
                            nil
                            (let [bargs (__vs-irGet body "args")]
                              (if (if (nil? bargs) true (not (= (ir-count bargs) 2)))
                                nil
                                (let [lhs (__vs-irNth bargs 0)
                                      cap (__vs-irNth bargs 1)]
                                  (if (not (= (__vs-w-type-key lhs) 0x4e494e54))
                                    nil
                                    (if (not (= (ir-interop-kind lhs) 1))
                                      nil                  ;; property GET
                                      (let [tgt (__vs-irGet lhs "target")]
                                        (if (not (w7i-is-el? tgt pslot))
                                          nil
                                          ;; NO `field-off < 0` gate here. The JS row gates on the
                                          ;; nameId RESOLVING to a string and interns it in the
                                          ;; PROJECTION, so a cold intern must still MATCH and let
                                          ;; wu_predcall_field_off answer -1 — which is exactly what
                                          ;; the JS projection answers in the same regime. An IRInterop
                                          ;; whose nameId does not resolve at all is not reachable: the
                                          ;; analyzer interns every interop name at construction.
                                          (let [field-off (-w6noff lhs)]
                                            (if (if (w7i-refs-slot? cap pslot) true
                                                  (not (w7i-pure-cap? cap)))
                                              nil
                                              [field-off cap])))))))))))))))))))))))

;; ── _wuArrMap: (__vs-arrMap arr (fn [el] (SELF/g … el … caps))) ──────
;; the callee is either a NEGATIVE self-slot local or a named SymRef.
(defn w7i-wu-arrmap [node]
  (if (not (= (__vs-w-type-key node) 0x4e43414c))
    nil
    (let [fn- (__vs-irGet node "fn")
          cn (-wsrn fn-)]
      (if (= cn "")
        nil
        (if (not (= (w7i-tail-after-slash cn) "__vs-arrMap"))
          nil
          (let [args (__vs-irGet node "args")]
            (if (if (nil? args) true (not (= (ir-count args) 2)))
              nil
              (let [lam (__vs-irNth args 1)]
                (if (not (= (__vs-w-type-key lam) 0x4e464e20))
                  nil
                  (let [pslot (w7i-sole-param-slot lam)]
                    (if (nil? pslot)
                      nil
                      (let [body (__vs-irGet lam "body")]
                        (if (not (= (__vs-w-type-key body) 0x4e43414c))
                          nil
                          (let [cfn (__vs-irGet body "fn")
                                ctk (__vs-w-type-key cfn)
                                self-slot (if (= ctk 0x4e4c4f43) (__vs-irGet cfn "slot") 0)
                                gname (if (= ctk 0x4e53594d) (-wsrn cfn) nil)]
                            (if (cond
                                  (= ctk 0x4e4c4f43) (if (nil? self-slot) true (>= self-slot 0))
                                  (= ctk 0x4e53594d) (= gname "")
                                  :else true)
                              nil
                              (let [ba (__vs-irGet body "args")
                                    k (if (nil? ba) 0 (ir-count ba))]
                                (if (< k 1)
                                  nil
                                  (let [elem-pos (w7i-scan-elempos ba k 0 pslot -1)]
                                    (if (< elem-pos 0)
                                      nil
                                      [self-slot gname elem-pos
                                       (w7i-scan-caps ba k 0 pslot [])])))))))))))))))))))

;; ── the projection rows, each against its JS one-liner EXACTLY. The guards
;; differ per row and the differences are load-bearing: reduce_pre_off is gated
;; on `!preSelf`, reduce_pre_slot on `preSelf`, arrmap_self_slot on
;; `gname == null`, and the two cap_node readers carry an explicit
;; `0 <= i < ncaps` bounds test.
(defn uni-reduce-kind [node] (if (nil? (w7i-wu-reduce node)) -1 1))
(defn uni-reduce-reducer-off [node]
  (let [r (w7i-wu-reduce node)]
    (if (nil? r) -1 (__vs-wasmInternStr (w7i-rd-reducer r)))))
(defn uni-reduce-pre-off [node]
  (let [r (w7i-wu-reduce node)]
    (if (nil? r) -1
      (if (w7i-rd-pre-self r) -1 (__vs-wasmInternStr (w7i-rd-pre-name r))))))
(defn uni-reduce-pre-slot [node]
  (let [r (w7i-wu-reduce node)]
    (if (nil? r) 0 (if (w7i-rd-pre-self r) (w7i-rd-pre-slot r) 0))))

(defn uni-mcn-kind [node] (if (nil? (w7i-wu-mcn node)) -1 1))
(defn uni-mcn-gname-off [node]
  (let [m (w7i-wu-mcn node)]
    (if (nil? m) -1 (__vs-wasmInternStr (w7i-mc-gname m)))))
(defn uni-mcn-elempos [node]
  (let [m (w7i-wu-mcn node)] (if (nil? m) -1 (w7i-mc-elempos m))))
(defn uni-mcn-ncaps [node]
  (let [m (w7i-wu-mcn node)] (if (nil? m) 0 (-vcount (w7i-mc-caps m)))))
(defn uni-mcn-cap-node [node i]
  (let [m (w7i-wu-mcn node)]
    (if (nil? m)
      nil
      (let [caps (w7i-mc-caps m)]
        (if (if (>= i 0) (< i (-vcount caps)) false) (-vnth caps i) nil)))))

(defn uni-predcall-kind [node] (if (nil? (w7i-wu-predcall node)) -1 1))
(defn uni-predcall-field-off [node]
  (let [m (w7i-wu-predcall node)] (if (nil? m) -1 (w7i-pc-field-off m))))
(defn uni-predcall-cap [node]
  (let [m (w7i-wu-predcall node)] (if (nil? m) nil (w7i-pc-cap m))))

(defn uni-arrmap-kind [node] (if (nil? (w7i-wu-arrmap node)) -1 1))
;; gated on gname == null, NOT on the slot being a number: an arrmap with a
;; NAMED callee reports 0 even though its selfSlot field is 0 anyway.
(defn uni-arrmap-self-slot [node]
  (let [m (w7i-wu-arrmap node)]
    (if (nil? m) 0 (if (nil? (w7i-am-gname m)) (w7i-am-self-slot m) 0))))
(defn uni-arrmap-gname-off [node]
  (let [m (w7i-wu-arrmap node)]
    (if (nil? m) -1
      (let [g (w7i-am-gname m)] (if (nil? g) -1 (__vs-wasmInternStr g))))))
(defn uni-arrmap-elempos [node]
  (let [m (w7i-wu-arrmap node)] (if (nil? m) -1 (w7i-am-elempos m))))
(defn uni-arrmap-ncaps [node]
  (let [m (w7i-wu-arrmap node)] (if (nil? m) 0 (-vcount (w7i-am-caps m)))))
(defn uni-arrmap-cap-node [node i]
  (let [m (w7i-wu-arrmap node)]
    (if (nil? m)
      nil
      (let [caps (w7i-am-caps m)]
        (if (if (>= i 0) (< i (-vcount caps)) false) (-vnth caps i) nil)))))

;; the FULL ns-qualified callee name of an IRCall (contrast __vs-w-callee-name,
;; which strips to the short name), '' when the callee is not a static symref
;; or the id does not resolve.
(defn uni-callee-name [node] (-wsrn (__vs-irGet node "fn")))
;; ---- end wave-7 lane I unit 3 ----

;; ---- wave-8 lane Ij ----
;; UNIT 1 — THE IR-READ HELPERS, NATIVE (`__vs-irGet` 118 · `__vs-irNth` 34 ·
;; `ir-count` 27 = 179 of this module's 554 host sites).
;;
;; WHAT THEY WERE. `jit_host.vs`'s `irGetBridge` / `irNthBridge` /
;; `irCountBridge` (:1093-1095), registered on the jit-wasm runtime as
;; `runtime.irGet` / `irNth` / `irCount` (:1558-1560), each a one-line
;; forward to `vs.ir-host/irGet` / `irNth` / `irCount`. Those `ir_host.vs`
;; bodies are TWO-ARMED:
;;   · the FLAT arm — `(.nodeField (.-knc ctx) ctx off field)` /
;;     `(.formNth …)` / `(.formCount …)` over the kernel slab, plus the B12
;;     box-follow on the operand and on the result;
;;   · the NON-FLAT arm — `_fullRoute "ir-get"` else `irTdFind(typeOf(node))`
;;     then `td.get(node, field)`: a JS-HEAP type-descriptor read over a
;;     V.defType node.
;;
;; THE REP. `.knc` on the ctx IS the object `vs.kernel-collections` built — jit_host.vs:122
;; states the contract ("Must be THE object vs.knc built, not a copy: shape
;; identity is the walker's classification"), so `(.nodeField (.-knc ctx) ctx
;; off f)` and `(vs.knc/nodeField ctx off f)` are the SAME function on the
;; same arguments. The flat arm therefore ports by NAMING the native:
;; `vs.knc/nodeField` · `vs.knc/formNth` · `vs.knc/formCount` ·
;; `vs.knc/isNodeBlock` · `vs.knc/formIsList` are all native `.vs` over the
;; slab (kernel_collections.vs:1141-1144, :3069, :3111), riding `vs.kernel-k-twins/*`.
;; No new host name enters this module: `vs.knc/*` and
;; `vs.form-runtime/slabFormsCtx` are qualified corpus calls, not `__vs-`
;; heads.
;;
;; THE NON-FLAT ARM IS THE RETIRED REPRESENTATION, and it gaps. core_host.vs
;; :13910 says so in its own error text — "flat is the only node
;; representation (call V.init so _enableEmitIRFlatEarly runs; V.defType
;; nodes are retired)". A JS-heap `td.get` cannot exist on the hostless leg,
;; so this is `vs/CLAUDE.md` §THE TRAP's "a function whose hostless leg walls
;; loudly" — and in THIS module the loud wall is already designed and named:
;; `(__vs-w-gap)` throws the per-form :wasm-gap sentinel and jitEval falls
;; back to the JS-emission path (file header, §3 "the fallback-granularity
;; flip"). An unwired ctx gapped the wasm emit before this unit too (every
;; read would have taken the td path against nodes the wasm arm cannot
;; frame), so the reachable behaviour is unchanged and the JS-heap arm is
;; gone rather than re-homed.
;;
;; NO NUMBER PREDICATE, on purpose (the measured constraint at :11246 —
;; `js-number?` does not resolve inside `vs.jit-wasm`). `ir_host.vs` spells
;; its operand test `(if (js-number? x) (> x 0) false)`; bare `(> x 0)` is
;; value-equal on every input this module can produce: `null > 0`,
;; `undefined > 0` and `object > 0` are all false, and a positive offset is a
;; number. Same for the result test in `w8j-unbox-result`.

;; ── IS IT A NUMBER? without a number predicate ────────────────────────
;; `js-number?` does not resolve inside `vs.jit-wasm` (the measured note at
;; :11246) and naming `__vs-isNumber` would ADD a host name to remove others.
;;
;; NOT `(or (> x 0) (<= x 0))`, which was this unit's first draft: a relational
;; operator forces ToPrimitive, and the A/B caught it by execution —
;; `__vs-irGet(<IRFn>, "meta")` threw `Cannot convert object to primitive
;; value` (2026-09-09, test/v_wave8_lane_ij_test.mjs). `meta` is a `ref-handle`
;; field, so `vs.knc/nodeField` answers `loadRefHandle`'s stored OBJECT, and
;; `ir_host.vs` guards its own equivalent read with `js-number?` for exactly
;; this reason (:429-447).
;;
;; The constructor's NAME is a property read: it converts nothing and cannot
;; throw on any value the reps produce. `5 .constructor.name` is "Number";
;; a string / boolean / Ref / form handle answers its own name, and a
;; `js/Object.create nil` dict answers nil at `.-constructor`. Realm-safe
;; (a worker's Number is a different binding with the same name), which an
;; identity compare against `js/Number` would not be — and which would have
;; added a `js/` head to this module's surface besides.
;; ── wave 9 Act 2, lane E9 r5 unit 3 (2026-09-15): THE IR-NODE ACCESSOR LAYER — ONE REPRESENTATION ──
;; On the hostless leg an IR node IS a slab node block (the analyzer's flip — I9 r2 plus the
;; 2026-09-14 slot fix — produces them natively; ir.vs's receipts are their offsets) and the
;; node-read ctx IS the kernel memory: there is one slab. The eight natives below branch on
;; the LEG: the slab path is native .vs over the frame family (`__vs-frameSlotInt` /
;; `__vs-frameSlotOff` / `__vs-frameCount` — the primitives E9 r4's 'WBUF' twins run on; a
;; real slab on the JS leg too, and the emitter lowers them inline), the JS-leg path is
;; VERBATIM (its ctx / DataView reads — `.-constructor`, `slabFormsCtx` → `.-knc`/`.-slab`,
;; `._refreshViews`/`.-_view`/`.-byteLength`, `.getInt32` — are arm-(b) interop sites that
;; die with the leg). The leg test is `-slab-leg?`: `(.-_slabLeg :slab)` — the h.g arm
;; `hgtrue` answers BOOL_TRUE on the hostless leg (p23 row `_slabLeg`), the JS leg reads an
;; absent property (E9 r4's `_wbSlab` idiom). The shape table `ir-node-shapes` is ONE list
;; with kernel_collections.vs NODE_SHAPES and the f1 arms' SHAPE TABLE (program-runtime.wat, the unit-3 block;
;; both spelled from kernel_collections.vs); test/vs/ir_node_accessor_test.vs pins the three and the slab
;; reads against a node the JS leg's own analyzer produced. Until a bake carries these
;; twins the pair's bodies are forwarded to the f1 arms (p23 MEMBER_BODY_REDIRECTS,
;; self-retiring on `-ir-slab-get`'s presence).
;; NODE LAYOUT: typekey @+0 · count @+16 · slots @+24 — the frame family's slot i is
;; @+24+4i, so a block's typekey is its slot -6 and an INT32 box's payload (@+16) its slot -2;
;; scope_host's `_slot` and the emitter's inline lowering both compute the address without
;; an index guard, so the two header reads are exact on both legs.
(def ir-node-shapes
  ;; [typekey name [[field kind] …]] — kernel_collections.vs NODE_SHAPES row for row; test/vs/ir_node_accessor_test.vs pins the two
  [[0x4e4c4954 "IRLiteral" [["value" "i32"] ["kind" "i32"] ["valueHi" "i32"]]]
   [0x4e4c4f43 "IRLocal" [["slot" "i32"]]]
   [0x4e53594d "IRSymRef" [["internId" "i32"]]]
   [0x4e565246 "IRVarRef" [["internId" "i32"]]]
   [0x4e4e5320 "IRNs" [["nameId" "i32"]]]
   [0x4e43414c "IRCall" [["fn" "ref"] ["args" "ref"]]]
   [0x4e494620 "IRIf" [["test" "ref"] ["then" "ref"] ["else" "ref"]]]
   [0x4e444f20 "IRDo" [["forms" "ref"]]]
   [0x4e4d4150 "IRMap" [["keys" "ref"] ["vals" "ref"]]]
   [0x4e564543 "IRVector" [["items" "ref"]]]
   [0x4e534554 "IRSet" [["items" "ref"]]]
   [0x4e515420 "IRQuote" [["form" "ref"]]]
   [0x4e534221 "IRSetBang" [["target" "ref"] ["val" "ref"]]]
   [0x4e434154 "IRCatch" [["bindSlot" "i32"] ["body" "ref"]]]
   [0x4e4a5320 "IRJsStar" [["template" "ref"] ["args" "ref"]]]
   [0x4e444546 "IRDef" [["nameId" "i32"] ["init" "ref"] ["meta" "ref"]]]
   [0x4e464e20 "IRFn" [["params" "ref"] ["body" "ref"] ["meta" "ref-handle"] ["selfSlot" "i32"] ["variadic" "i32"]]]
   [0x4e4c4554 "IRLet" [["bindings" "ref"] ["body" "ref"]]]
   [0x4e4c5020 "IRLoop" [["bindings" "ref"] ["body" "ref"] ["budget" "i32n"]]]
   [0x4e4c464e "IRLetfn" [["bindings" "ref"] ["body" "ref"]]]
   [0x4e524543 "IRRecur" [["args" "ref"]]]
   [0x4e544852 "IRThrow" [["expr" "ref"]]]
   [0x4e415754 "IRJsAwait" [["expr" "ref"]]]
   [0x4e545259 "IRTry" [["body" "ref"] ["catches" "ref"] ["finally" "ref"]]]
   [0x4e494e54 "IRInterop" [["kind" "i32"] ["target" "ref"] ["nameId" "i32"] ["args" "ref"]]]
   [0x4e4e4557 "IRNew" [["classId" "i32"] ["args" "ref"]]]])
(def ir-node-shape-count 26)
;; the shape INDEX of a typekey (the table's row), -1 when the typekey is not an IR node's
(defn ir-node-shape-index [tk]
  (cond
    (= tk 0x4e4c4954) 0  ;; IRLiteral
    (= tk 0x4e4c4f43) 1  ;; IRLocal
    (= tk 0x4e53594d) 2  ;; IRSymRef
    (= tk 0x4e565246) 3  ;; IRVarRef
    (= tk 0x4e4e5320) 4  ;; IRNs
    (= tk 0x4e43414c) 5  ;; IRCall
    (= tk 0x4e494620) 6  ;; IRIf
    (= tk 0x4e444f20) 7  ;; IRDo
    (= tk 0x4e4d4150) 8  ;; IRMap
    (= tk 0x4e564543) 9  ;; IRVector
    (= tk 0x4e534554) 10 ;; IRSet
    (= tk 0x4e515420) 11 ;; IRQuote
    (= tk 0x4e534221) 12 ;; IRSetBang
    (= tk 0x4e434154) 13 ;; IRCatch
    (= tk 0x4e4a5320) 14 ;; IRJsStar
    (= tk 0x4e444546) 15 ;; IRDef
    (= tk 0x4e464e20) 16 ;; IRFn
    (= tk 0x4e4c4554) 17 ;; IRLet
    (= tk 0x4e4c5020) 18 ;; IRLoop
    (= tk 0x4e4c464e) 19 ;; IRLetfn
    (= tk 0x4e524543) 20 ;; IRRecur
    (= tk 0x4e544852) 21 ;; IRThrow
    (= tk 0x4e415754) 22 ;; IRJsAwait
    (= tk 0x4e545259) 23 ;; IRTry
    (= tk 0x4e494e54) 24 ;; IRInterop
    (= tk 0x4e4e4557) 25 ;; IRNew
    :else -1))
;; (typekey, field name) -> (slot << 2) | kind (0 i32 · 1 ref · 2 ref-handle · 3 i32n), -1 when the shape has no such field
(defn ir-node-field [tk name]
  (cond
    (= tk 0x4e4c4954) (cond (= name "value") 0 (= name "kind") 4 (= name "valueHi") 8 :else -1)   ;; IRLiteral
    (= tk 0x4e4c4f43) (cond (= name "slot") 0 :else -1)   ;; IRLocal
    (= tk 0x4e53594d) (cond (= name "internId") 0 :else -1)   ;; IRSymRef
    (= tk 0x4e565246) (cond (= name "internId") 0 :else -1)   ;; IRVarRef
    (= tk 0x4e4e5320) (cond (= name "nameId") 0 :else -1)   ;; IRNs
    (= tk 0x4e43414c) (cond (= name "fn") 1 (= name "args") 5 :else -1)   ;; IRCall
    (= tk 0x4e494620) (cond (= name "test") 1 (= name "then") 5 (= name "else") 9 :else -1)   ;; IRIf
    (= tk 0x4e444f20) (cond (= name "forms") 1 :else -1)   ;; IRDo
    (= tk 0x4e4d4150) (cond (= name "keys") 1 (= name "vals") 5 :else -1)   ;; IRMap
    (= tk 0x4e564543) (cond (= name "items") 1 :else -1)   ;; IRVector
    (= tk 0x4e534554) (cond (= name "items") 1 :else -1)   ;; IRSet
    (= tk 0x4e515420) (cond (= name "form") 1 :else -1)   ;; IRQuote
    (= tk 0x4e534221) (cond (= name "target") 1 (= name "val") 5 :else -1)   ;; IRSetBang
    (= tk 0x4e434154) (cond (= name "bindSlot") 0 (= name "body") 5 :else -1)   ;; IRCatch
    (= tk 0x4e4a5320) (cond (= name "template") 1 (= name "args") 5 :else -1)   ;; IRJsStar
    (= tk 0x4e444546) (cond (= name "nameId") 0 (= name "init") 5 (= name "meta") 9 :else -1)   ;; IRDef
    (= tk 0x4e464e20) (cond (= name "params") 1 (= name "body") 5 (= name "meta") 10 (= name "selfSlot") 12 (= name "variadic") 16 :else -1)   ;; IRFn
    (= tk 0x4e4c4554) (cond (= name "bindings") 1 (= name "body") 5 :else -1)   ;; IRLet
    (= tk 0x4e4c5020) (cond (= name "bindings") 1 (= name "body") 5 (= name "budget") 11 :else -1)   ;; IRLoop
    (= tk 0x4e4c464e) (cond (= name "bindings") 1 (= name "body") 5 :else -1)   ;; IRLetfn
    (= tk 0x4e524543) (cond (= name "args") 1 :else -1)   ;; IRRecur
    (= tk 0x4e544852) (cond (= name "expr") 1 :else -1)   ;; IRThrow
    (= tk 0x4e415754) (cond (= name "expr") 1 :else -1)   ;; IRJsAwait
    (= tk 0x4e545259) (cond (= name "body") 1 (= name "catches") 5 (= name "finally") 9 :else -1)   ;; IRTry
    (= tk 0x4e494e54) (cond (= name "kind") 0 (= name "target") 5 (= name "nameId") 8 (= name "args") 13 :else -1)   ;; IRInterop
    (= tk 0x4e4e4557) (cond (= name "classId") 0 (= name "args") 5 :else -1)   ;; IRNew
    :else -1))

(defn -slab-leg? [] (if (.-_slabLeg :slab) true false))
(defn -ir-slab-type-key [blk] (__vs-frameSlotInt blk -6))                  ;; typekey @+0
(defn -ir-node-block? [x]
  (if (nil? x) false (if (= 0 x) false (>= (ir-node-shape-index (-ir-slab-type-key x)) 0))))
(defn -ir-slab-list? [x]
  (if (nil? x) false (if (= 0 x) false (= (-ir-slab-type-key x) 0x6c697374))))   ;; 'list' FORM
;; 2026-09-26 (S8): an INT32 box is found by `number?` (the U37 CID idiom below), not by its typekey. The frame family
;; operand unbox (w6-emit-host-operand-unboxed) reads THROUGH a box_i32, so
;; `(-ir-slab-type-key box)` answers the PAYLOAD's typekey and the former `(= tk -791621423)`
;; arms could never fire on this leg (MEASURED on the base fixed point cf09c12b: a box around a
;; node came back as the box — ir_node_accessor_test `(= node (unbox-node box))` false). The
;; payload becomes a reference by storing it in a one-word cell and reading the word back with
;; `__vs-frameSlotOff`; only the boxed case pays the cell ('CEL1', odd: never leaf-like).
(defn -ir-slab-box-ref [b]
  (let [c (__vs-frameCreate 0x43454c31 1)]
    (__vs-frameSetSlotInt c 0 b)                                         ;; the operand unbox stores the payload word
    (__vs-frameSlotOff c 0)))                                            ;; ... read back as a reference
;; w8j-unbox-result on the slab: an INT32 box around a node block -> the node (the b12-gen20
;; boxed-slot class); a NIL block -> nil; anything else is itself
(defn -ir-slab-unbox-node [v]
  (if (or (nil? v) (= 0 v))
    nil
    (if (number? v)
      (let [inner (-ir-slab-box-ref v)] (if (-ir-node-block? inner) inner v))
      (if (= (-ir-slab-type-key v) -353703190) nil v))))
;; w8j-unbox on the slab: an INT32 box around a 'list' form or a node block -> the payload
(defn -ir-slab-unbox-form [x]
  (if (or (nil? x) (= 0 x))
    x
    (if (number? x)
      (let [inner (-ir-slab-box-ref x)]
        (if (or (-ir-slab-list? inner) (-ir-node-block? inner)) inner x))
      x)))
;; nodeField + w8j-unbox-result on the slab: the kind column decides the read — i32 raw,
;; i32n 0 = nil, ref / ref-handle the offset or nil (on this leg the IRFn meta slot already
;; holds a slab offset or 0 — I9 r2's `__vs-irFnMeta` row)
(defn -ir-slab-get [node field]
  (let [p (ir-node-field (-ir-slab-type-key node) field)]
    (if (< p 0)
      nil
      (let [k (bit-and p 3)
            i (bit-shift-right p 2)]
        (cond
          (= k 0) (__vs-frameSlotInt node i)
          (= k 3) (let [v (__vs-frameSlotInt node i)] (if (= 0 v) nil v))
          :else (-ir-slab-unbox-node (__vs-frameSlotOff node i)))))))
(defn -ir-slab-nth [vec0 i]
  (let [v (-ir-slab-unbox-form vec0)]
    (if (-ir-slab-list? v)
      (if (and (>= i 0) (< i (__vs-frameCount v)))
        (let [x (__vs-frameSlotOff v (bit-or (+ i 0.0) 0))] (if (= 0 x) nil x))   ;; the index form of -acc-nth (gen-1's one-arm frame-read unbox)
        nil)
      nil)))
(defn -ir-slab-count [vec0]
  (let [v (-ir-slab-unbox-form vec0)]
    (if (-ir-slab-list? v) (__vs-frameCount v) 0)))

;; ══ UNIT 37 (fix session, 2026-09-20): the two host wire builtins the wuni closure path calls BY NAME ══════════════════
;; MEASURED on the mini32 pair (census-u32): after U32 routed value-position closures to the wuni frame, 59 corpus forms
;; (44 core.vs, 15 analyzer.vs) trip `vs.jit-wasm/__vs-w-intern-cid` and 1 (ir.vs#20) `uni-self-name-off` — both
;; documented un-armed (program-runtime.wat:7715-7718, p23:2540-2543); their bodies are jit_host's -wInternCid /
;; -wuSelfNameOff (the residue rows of artifact-freeze-lib.mjs). Dual-shape here: the slab leg is native, the JS leg keeps its
;; exact host body through a -wbh-* twin reached by its vs.jit-host name (browser_loader.vs:338's jitEvalProgram idiom).
;;
;; w-intern-cid, the JS body: `wasmInternString(vs.ir-host/irSha(node))` (+ a mint-log push the gen's mkclo collector
;; reads — a JS-bake concern with no hostless twin yet). irSha on a FLAT node is ir_host's hashFlatNode: ONE byte = the
;; registry typeId (IR_TYPE_SHAPES order + 64, MEASURED 2026-09-20 with V.init + irReg()), then every IR_TYPE_SHAPES field
;; in order — an int32 as 4 LE bytes, an intern-id field (vs-intern-fields-for; an IRLiteral `value` of kind 4/5/7/8/9)
;; as the RESOLVED name's UTF-8, a ref as 0 (nil) or 1 + the child: a node block recurses, anything else is
;; hashFlatChildren (18 · count LE · per element 1 + the element's node hash when it is a node block, nothing otherwise),
;; the IRFn meta handle as 1 + hashNode (typeOf + the eve-collection walk = vs.ir/vs-hash-node). A ref slot holding an
;; INT32 box whose payload is a list form or a node block reads as the payload (_unboxIrSlotB12). Then sha256 → hex →
;; $strid: the interned CID STRING_LEAF offset closures.wat's 'clo ' block carries at +20 and the z3x chains compare.
;; vs.ir/vs-ir-sha is NOT used: its walk keys the registry off `__vs-typeOf`, which is nil for a node block on this leg
;; (f1 $k7typeof answers kernel collections only), so it would hash the node OFFSET as a scalar. The byte stream here is
;; the JS one arm for arm; parity is MEASURED post-bake by membership of the emitted cids in the JS bake's mkcloSources.
;; ── THE CLOSURE CID, deterministic and streaming (2026-09-26) ────────────────────────────────────────────────────
;; The walk below is the JS leg's hashFlatNode arm for arm (the comment above); what it FEEDS changed. It fed a byte
;; STRING (one `(str buf (char …))` per byte) that vs.ir's sha256 digested, and three defects made two different
;; closures share one cid — the cut hid them behind the `__vs-w-intern-cid` -> f1 `cidfix` member-body redirect, and
;; every generation links this body instead (MEASURED 2026-09-26):
;;   * the digest read one byte in four (vs.ir `-ir-hb-w` over sign-extended UTF-8 bytes): gen/probe30's four
;;     thunks (+ 1 1) · (+ 1 2) · (+ 2 2) · (+ 10 20) had four different buffers and ONE digest, so every `future`
;;     thunk in parallel_futures_test.vs ran the first one's body (`(= 2 3)`, `(= 1225 4950)`);
;;   * a keyword's text never entered (its name lookup answered ""), and a list element that is not a node wrote
;;     nothing (a raw slot, a string, a boxed number in quoted data);
;;   * the byte string is quadratic — every append copies it — so a large closure trapped in the allocator
;;     (cidfix's own note: vs.wasm.parse form 112; the suite's wasm/parse_* compiles under gen-2).
;; Now: FNV-1a-64 over the same walk, the state a 4-limb block updated in place (16-bit limbs, low first, so every
;; intermediate of the multiply by 0x100000001b3 stays below 2^31 — exact and i32-safe); a name is its leaf's bytes
;; read in place (an intern id IS the canonical leaf on this leg: MEASURED gen/probe32, a keyword literal's id is
;; the STRING leaf ":abc"); a list element that is not a node is hashed by what it is. Nothing hashes an ADDRESS, so
;; one closure has one cid in every process — gen-2's and gen-3's must agree for THE LINK's fixed point (cidfix's
;; hash is per-compile only: it takes a string literal's raw intern id and an unknown block's address). The cid is
;; "clo-" + 16 hex digits, cidfix's shape.
(defn -cid-new []                                        ;; the FNV-1a-64 offset basis 0xcbf29ce484222325, limbs low first
  (let [st (__vs-frameCreate 0x43494431 4)]              ;; 'CID1' (odd: never leaf-like)
    (__vs-frameSetSlotInt st 0 0x2325)
    (__vs-frameSetSlotInt st 1 0x8422)
    (__vs-frameSetSlotInt st 2 0x9ce4)
    (__vs-frameSetSlotInt st 3 0xcbf2)
    st))
(defn -cid-byte [st b]                                   ;; h ^= b; h *= 0x100000001b3 = 2^40 + 435 (mod 2^64)
  (let [a0 (bit-xor (__vs-frameSlotInt st 0) (bit-and b 255))
        a1 (__vs-frameSlotInt st 1)
        a2 (__vs-frameSlotInt st 2)
        a3 (__vs-frameSlotInt st 3)
        t0 (* a0 435)
        t1 (+ (* a1 435) (unsigned-bit-shift-right t0 16))
        t2 (+ (+ (* a2 435) (unsigned-bit-shift-right t1 16)) (bit-shift-left (bit-and a0 255) 8))       ;; h<<40: a0's low byte -> limb 2
        t3 (+ (+ (+ (* a3 435) (unsigned-bit-shift-right t2 16)) (unsigned-bit-shift-right a0 8))       ;;        a0's high byte -> limb 3
              (bit-shift-left (bit-and a1 255) 8))]                                                    ;;        a1's low byte  -> limb 3
    (__vs-frameSetSlotInt st 0 (bit-and t0 65535))
    (__vs-frameSetSlotInt st 1 (bit-and t1 65535))
    (__vs-frameSetSlotInt st 2 (bit-and t2 65535))
    (__vs-frameSetSlotInt st 3 (bit-and t3 65535))
    st))
(defn -cid-i32 [st v]                                    ;; an i32 as its four little-endian bytes (nil reads 0)
  (let [w (if (nil? v) 0 (bit-or v 0))]
    (-cid-byte (-cid-byte (-cid-byte (-cid-byte st (bit-and w 255))
                                     (bit-and (unsigned-bit-shift-right w 8) 255))
                          (bit-and (unsigned-bit-shift-right w 16) 255))
               (unsigned-bit-shift-right w 24))))
(defn -cid-leaf? [x]                                     ;; a STRING / KEYWORD / SYMBOL leaf — one block shape: type word @+0,
  (let [tw (__vs-frameSlotInt x -6)]                     ;; length @+16, bytes from +24 (kernel string.vs)
    (or (= tw -1684234958) (= tw -572662307) (= tw 2004318071))))
(defn -cid-leaf [st x]                                   ;; the leaf's type word, length and bytes; the last word masked to the length
  (let [n (__vs-frameCount x)]
    (-cid-i32 (-cid-i32 st (__vs-frameSlotInt x -6)) n)
    (loop [k 0]
      (when (< (* k 4) n)
        (let [w (__vs-frameSlotInt x (bit-or (+ k 0.0) 0))
              m (- n (* k 4))]
          (-cid-byte st (bit-and w 255))
          (when (> m 1) (-cid-byte st (bit-and (unsigned-bit-shift-right w 8) 255)))
          (when (> m 2) (-cid-byte st (bit-and (unsigned-bit-shift-right w 16) 255)))
          (when (> m 3) (-cid-byte st (unsigned-bit-shift-right w 24))))
        (recur (+ k 1))))
    st))
(defn -cid-hex4 [x]                                      ;; four lowercase hex digits of a 16-bit limb
  (str (vs.ir/-ir-hex-digit (bit-and (unsigned-bit-shift-right x 12) 15))
       (vs.ir/-ir-hex-digit (bit-and (unsigned-bit-shift-right x 8) 15))
       (vs.ir/-ir-hex-digit (bit-and (unsigned-bit-shift-right x 4) 15))
       (vs.ir/-ir-hex-digit (bit-and x 15))))
(defn -cid-hex [st]                                      ;; "clo-" + the 64-bit hash, high limb first
  (str "clo-" (-cid-hex4 (__vs-frameSlotInt st 3)) (-cid-hex4 (__vs-frameSlotInt st 2))
       (-cid-hex4 (__vs-frameSlotInt st 1)) (-cid-hex4 (__vs-frameSlotInt st 0))))
(defn -u37-lit-intern-kind? [kind]                       ;; ir.vs lit-intern-value?: LIT_STRING 4 · KW 5 · REGEX 7 · NUMSTR 8 · BIGINT 9
  (or (= kind 4) (= kind 5) (= kind 7) (= kind 8) (= kind 9)))
(defn -u37-hash-name [hash id]                           ;; an intern id IS the canonical leaf: its text, read in place (a keyword's
  (if (< id 65536)                                       ;; included — the name lookup answered "" for it); anything else its value
    (-cid-i32 hash id)
    (if (-cid-leaf? id) (-cid-leaf hash id) (-cid-i32 hash (__vs-frameSlotInt id -6)))))
(defn -u37-hash-i32-field [hash node fname] (-cid-i32 hash (__vs-irGet node fname)))
(defn -u37-hash-intern-field [hash node fname] (-u37-hash-name hash (bit-or (__vs-irGet node fname) 0)))
;; a 'ref' slot's word after _unboxIrSlotB12: nil for 0 · the INT32 box's payload when that is a list form or a node
;; block · else the word itself (a NIL box or a foreign block included — the JS leg hashes those as children)
(defn -u37-off? [hash x]                                 ;; U37c: non-nil and non-zero — NO numeric compare on an untyped word: the emitter
  (if (nil? x) false (if (= 0 x) false true)))            ;; compiles `(< x hash)` as a boxed-number arm (an unguarded i32.load at x / x+16), which is the mini34 OOB death; `=` is the raw idiom
(defn -u37-ref-word [hash node fname]
  (let [p (ir-node-field (-ir-slab-type-key node) fname)]
    (if (< p 0)
      nil
      (let [w (__vs-frameSlotOff node (bit-shift-right p 2))]
        (if (not (-u37-off? hash w))
          nil                                            ;; 0 / nil / an out-of-heap word: the JS leg's null slot
          (let [tk (-ir-slab-type-key w)]
            (cond
              (= tk -353703190) nil                        ;; U37b: a NIL box is this leg's null slot (the JS leg stores 0 there)
              (= tk -791621423) (let [q (__vs-frameSlotInt w -2)]                     ;; U37c: q is :int32 → raw compare; below the
                                  (if (< q 65536)                                    ;; 64 KiB slab-meta header it is a plain number, not a block
                                    w
                                    (if (= (-ir-slab-type-key q) -353703190)         ;; U37c2: a boxed NIL = this leg's null slot → nil → u8 0 (the JS leg's 0)
                                      nil
                                      (if (or (-ir-slab-list? q) (-ir-node-block? q)) q w))))
              :else w)))))))
(defn -u37-form-block? [c]                              ;; U37e: any L4 FORM tag — the JS leg's hashFlatChildren reads fvc/fve of ANY form (list/vec/map/set), e.g. a quoted vector in a closure
  (if (nil? c) false (if (= 0 c) false (let [tk (-ir-slab-type-key c)] (or (= tk 0x6c697374) (= tk 0x76656320) (= tk 0x6d617020) (= tk 0x73657420))))))
(defn -u37-children-block? [hash c]                     ;; U37c: a real FORM only (U37b's count-in-range test accepted any block with a small +16 word — the garbage walk
  (-u37-form-block? c))                                     ;; that died); U37e: every L4 FORM tag, as the JS leg's hashFlatChildren reads; other classes → -u37-ref-other's named gaps
(defn -u37-ref-other [hash w]                           ;; a ref / element the walk does not frame: a number by its text (a boxed
  (cond                                                  ;; number in quoted data — tested FIRST: a frame read through a box's base
    (number? w) (-cid-leaf (-cid-byte hash 5) (__vs-wasmInternStr (str w)))   ;; reads at its payload), a leaf by its bytes, else its
    (-cid-leaf? w) (-cid-leaf (-cid-byte hash 4) w)      ;; type word — never its address (U37b gapped here; the cid answers for every class)
    :else (-cid-i32 (-cid-byte hash 6) (__vs-frameSlotInt w -6))))
(declare -u37-hash-flat-node)
(defn -u37-hash-children [hash c]                        ;; ir_host hashFlatChildren: 18 · fvc LE · per element 1 (+ node hash)
  (let [n (__vs-frameCount c)                            ;; U37d: `i32.load offset=16` — NOT (frameSlotInt c -2), whose `i32.const 16/i32.add/i32.load` the p23 cut rewrites into the B12 payload read (a raw list's ADDRESS became the count: the mini33–35 deaths)
        h1 (-cid-i32 (-cid-i32 (-cid-byte hash 18) (__vs-frameSlotInt c -6)) n)]
    (loop [i 0 acc h1]
      (if (< i n)
        (recur (inc i) (let [a1 (-cid-byte acc 1)
                             raw (__vs-frameSlotInt c (bit-or (+ i 0.0) 0))
                             ch (__vs-frameSlotOff c (bit-or (+ i 0.0) 0))]
                         (cond
                           (< raw 65536) (-cid-i32 a1 raw)                        ;; 0 / a raw immediate (a negative self slot included)
                           (number? ch) (-u37-ref-other a1 ch)                    ;; a boxed number: before any frame read through it
                           (-ir-node-block? ch) (-u37-hash-flat-node a1 ch)
                           (-u37-form-block? ch) (-u37-hash-children (-cid-byte a1 3) ch)   ;; a nested FORM (quoted data)
                           :else (-u37-ref-other a1 ch))))
        acc))))
(defn -u37-hash-ref-field [hash node fname]
  (let [w (-u37-ref-word hash node fname)]
    (if (nil? w)
      (-cid-byte hash 0)
      (let [h1 (-cid-byte hash 1)]
        (cond                                              ;; a number (before any frame read through it) · node → flat · a FORM → children · else by class
          (number? w) (-u37-ref-other h1 w)
          (-ir-node-block? w) (-u37-hash-flat-node h1 w)
          (-u37-children-block? h1 w) (-u37-hash-children h1 w)
          :else (-u37-ref-other h1 w))))))
(defn -u37-hash-handle-field [hash node fname]           ;; IRFn meta: the slot IS the kernel map offset here (f1 $irfncreate) — hashNode's typeOf walk
  (let [p (ir-node-field (-ir-slab-type-key node) fname)
        w (if (< p 0) nil (__vs-frameSlotOff node (bit-shift-right p 2)))]
    (if (if (not (-u37-off? hash w)) true (= (-ir-slab-type-key w) -353703190))   ;; U37b: 0 / out-of-heap / a NIL box = no meta
      (-cid-byte hash 0)
      (-cid-byte (-cid-byte hash 1) 22))))   ;; U37e: the JS leg's meta is a Ref of typeOf 22 (kernel HAMT map: not nil, not an eve-coll type, no type-def) → hashNode writes ONE byte 0x16 — MEASURED (probe-meta.mjs); here the slot is the 'map ' FORM $irfncreate stored ($k7typeof 0), whose typeOf walk fell to the scalar arm → $st1 `unreachable` (census-u45's 59)
(defn -u37-hash-flat-node [hash node]                    ;; ir_host hashFlatNode over the slab node; a non-node writes nothing (the type-name miss)
  (let [tk (-ir-slab-type-key node)]
    (cond
      (= tk 0x4e4d4150) (let [h1 (-cid-byte hash 64)
                        h2 (-u37-hash-ref-field h1 node "keys")
                        h3 (-u37-hash-ref-field h2 node "vals")] h3)   ;; IRMap 64
      (= tk 0x4e564543) (let [h1 (-cid-byte hash 65)
                        h2 (-u37-hash-ref-field h1 node "items")] h2)   ;; IRVector 65
      (= tk 0x4e534554) (let [h1 (-cid-byte hash 66)
                        h2 (-u37-hash-ref-field h1 node "items")] h2)   ;; IRSet 66
      (= tk 0x4e515420) (let [h1 (-cid-byte hash 67)
                        h2 (-u37-hash-ref-field h1 node "form")] h2)   ;; IRQuote 67
      (= tk 0x4e534221) (let [h1 (-cid-byte hash 68)
                        h2 (-u37-hash-ref-field h1 node "target")
                        h3 (-u37-hash-ref-field h2 node "val")] h3)   ;; IRSetBang 68
      (= tk 0x4e4e5320) (let [h1 (-cid-byte hash 69)
                        h2 (-u37-hash-intern-field h1 node "nameId")] h2)   ;; IRNs 69
      (= tk 0x4e434154) (let [h1 (-cid-byte hash 70)
                        h2 (-u37-hash-i32-field h1 node "bindSlot")
                        h3 (-u37-hash-ref-field h2 node "body")] h3)   ;; IRCatch 70
      (= tk 0x4e4a5320) (let [h1 (-cid-byte hash 71)
                        h2 (-u37-hash-ref-field h1 node "template")
                        h3 (-u37-hash-ref-field h2 node "args")] h3)   ;; IRJsStar 71
      (= tk 0x4e4c4954) (let [h1 (-cid-byte hash 72)
                        kind (bit-or (__vs-irGet node "kind") 0)
                        h2 (if (-u37-lit-intern-kind? kind) (-u37-hash-intern-field h1 node "value") (-u37-hash-i32-field h1 node "value"))
                        h3 (-u37-hash-i32-field h2 node "kind")
                        h4 (-u37-hash-i32-field h3 node "valueHi")] h4)   ;; IRLiteral 72
      (= tk 0x4e53594d) (let [h1 (-cid-byte hash 73)
                        h2 (-u37-hash-intern-field h1 node "internId")] h2)   ;; IRSymRef 73
      (= tk 0x4e4c4f43) (let [h1 (-cid-byte hash 74)
                        h2 (-u37-hash-i32-field h1 node "slot")] h2)   ;; IRLocal 74
      (= tk 0x4e43414c) (let [h1 (-cid-byte hash 75)
                        h2 (-u37-hash-ref-field h1 node "fn")
                        h3 (-u37-hash-ref-field h2 node "args")] h3)   ;; IRCall 75
      (= tk 0x4e444546) (let [h1 (-cid-byte hash 76)
                        h2 (-u37-hash-intern-field h1 node "nameId")
                        h3 (-u37-hash-ref-field h2 node "init")
                        h4 (-u37-hash-ref-field h3 node "meta")] h4)   ;; IRDef 76
      (= tk 0x4e464e20) (let [h1 (-cid-byte hash 77)
                        h2 (-u37-hash-ref-field h1 node "params")
                        h3 (-u37-hash-ref-field h2 node "body")
                        h4 (-u37-hash-handle-field h3 node "meta")
                        h5 (-u37-hash-i32-field h4 node "selfSlot")
                        h6 (-u37-hash-i32-field h5 node "variadic")] h6)   ;; IRFn 77
      (= tk 0x4e4c4554) (let [h1 (-cid-byte hash 78)
                        h2 (-u37-hash-ref-field h1 node "bindings")
                        h3 (-u37-hash-ref-field h2 node "body")] h3)   ;; IRLet 78
      (= tk 0x4e494620) (let [h1 (-cid-byte hash 79)
                        h2 (-u37-hash-ref-field h1 node "test")
                        h3 (-u37-hash-ref-field h2 node "then")
                        h4 (-u37-hash-ref-field h3 node "else")] h4)   ;; IRIf 79
      (= tk 0x4e444f20) (let [h1 (-cid-byte hash 80)
                        h2 (-u37-hash-ref-field h1 node "forms")] h2)   ;; IRDo 80
      (= tk 0x4e4c5020) (let [h1 (-cid-byte hash 81)
                        h2 (-u37-hash-ref-field h1 node "bindings")
                        h3 (-u37-hash-ref-field h2 node "body")
                        h4 (-u37-hash-i32-field h3 node "budget")] h4)   ;; IRLoop 81
      (= tk 0x4e524543) (let [h1 (-cid-byte hash 82)
                        h2 (-u37-hash-ref-field h1 node "args")] h2)   ;; IRRecur 82
      (= tk 0x4e544852) (let [h1 (-cid-byte hash 83)
                        h2 (-u37-hash-ref-field h1 node "expr")] h2)   ;; IRThrow 83
      (= tk 0x4e545259) (let [h1 (-cid-byte hash 84)
                        h2 (-u37-hash-ref-field h1 node "body")
                        h3 (-u37-hash-ref-field h2 node "catches")
                        h4 (-u37-hash-ref-field h3 node "finally")] h4)   ;; IRTry 84
      (= tk 0x4e494e54) (let [h1 (-cid-byte hash 85)
                        h2 (-u37-hash-i32-field h1 node "kind")
                        h3 (-u37-hash-ref-field h2 node "target")
                        h4 (-u37-hash-intern-field h3 node "nameId")
                        h5 (-u37-hash-ref-field h4 node "args")] h5)   ;; IRInterop 85
      (= tk 0x4e4e4557) (let [h1 (-cid-byte hash 86)
                        h2 (-u37-hash-intern-field h1 node "classId")
                        h3 (-u37-hash-ref-field h2 node "args")] h3)   ;; IRNew 86
      (= tk 0x4e415754) (let [h1 (-cid-byte hash 87)
                        h2 (-u37-hash-ref-field h1 node "expr")] h2)   ;; IRJsAwait 87
      (= tk 0x4e565246) (let [h1 (-cid-byte hash 88)
                        h2 (-u37-hash-intern-field h1 node "internId")] h2)   ;; IRVarRef 88
      (= tk 0x4e4c464e) (let [h1 (-cid-byte hash 89)
                        h2 (-u37-hash-ref-field h1 node "bindings")
                        h3 (-u37-hash-ref-field h2 node "body")] h3)   ;; IRLetfn 89
      :else hash)))
(defn -u37-intern-cid-slab [node]
  (__vs-wasmInternStr (-cid-hex (-u37-hash-flat-node (-cid-new) node))))
(defn -wbh-w-intern-cid [node] (__vs-w_intern_cid_host node))   ;; JS leg: irSha + the mint log + wasmInternString (dies with the leg). U37f: an UNRESOLVED __vs- spelling — the $ns proxy (runtime_host.vs -mnt-nmGetVsArm) falls back to rt[munge(tail)]; U37g: the tail is a NEW registration `w_intern_cid_host` (jit_host.vs) because `w_intern_cid`'s munged member key `__vs_w_intern_cid` is the .vs body itself (the first fallback → the mini37 stack overflow); `vs.jit-host/…` is never installed in the S3 emitter
(defn __vs-w-intern-cid [node]
  (if (-slab-leg?) (-u37-intern-cid-slab node) (-wbh-w-intern-cid node)))
;;
;; wu-self-name-off, the JS body: intern mb._selfName (the def's qualified name, stamped by the wuni framer leg) else a
;; reverse scan of mb._funcEnv for _selfFuncidx. This leg's frame has neither; runtime_abi.vs def-module-for stamps the
;; def's nameId — on this leg the name's canonical STRING_LEAF offset, exactly what $strid answers for the name — into
;; 'WBUF' slot 49 `_selfNameOff` (new; the record grows 49 → 50 slots in f1's $wbnew and wasm_builder.vs's wasm-buf-new).
;; A 49-slot frame (a cut over an older f1) answers -1 instead of tripping $fslot's guard.
(defn -wbh-wu-self-name-off [mb] (__vs-wu_self_name_off_host mb))   ;; JS leg: _selfName / the _funcEnv reverse scan (dies with the leg). U37f/U37g: the runtime key wu_self_name_off_host through the proxy's __vs- fallback (see -wbh-w-intern-cid)
(defn uni-self-name-off [mb]
  (if (.-_wbSlab mb)
    (if (> (__vs-frameCount mb) 49)
      (let [v (__vs-frameSlotOff mb 49)] (if (nil? v) -1 (if (= 0 v) -1 v)))   ;; UNIT 37: 'WBUF' slot 49 _selfNameOff
      -1)
    (-wbh-wu-self-name-off mb)))
;; ── end UNIT 37 ──

(defn w8j-number? [x]
  (if (nil? x)
    false
    (if (-slab-leg?)
      true                                       ;; unit 3: every value on this leg is an i32 (a box_i32 included)
      (let [c (.-constructor x)]
        (if (nil? c) false (= (.-name c) "Number"))))))

;; the live node-read ctx, or nil (see form_runtime.vs's wave-8 block)
(defn w8j-ctx []
  (if (-slab-leg?)
    :slab                                        ;; unit 3: the kernel memory — one slab, never nil
    (let [c (vs.form-runtime/slabFormsCtx)]
      (if (nil? c) nil (if (nil? (.-knc c)) nil (if (nil? (.-slab c)) nil c))))))

;; byteLength of the slab view the reads run through, after a refresh —
;; ir_host.vs's own bound (`(.-byteLength (.-_view (.-slab ctx)))`).
(defn w8j-view-len [ctx]
  (if (-slab-leg?)
    ;; unit 3: the slab's own bounds trap is the check on this leg (a read past memory is a
    ;; named trap, never a RangeError to fend off), so the bound is i32 max. The f1 arm
    ;; (`w8jvlen`) answers the exact memory.size × 65536; .vs has no memory.size intrinsic.
    2147483647
    (let [slab (.-slab ctx)]
      (._refreshViews slab)
      (let [v (.-_view slab)]
        (if (nil? v) 0 (let [bl (.-byteLength v)] (if (nil? bl) 0 bl)))))))

;; signed i32 at `off` — the B12 header's SIGNED read (ir_host.vs:358 note).
;; `_view` DELIBERATELY, not knc's `-kview` (which prefers `-k1-view` when
;; `slab.__k1` is set): the parity target is `ir_host.vs`'s irGet /
;; _unboxIrSlotB12, and both spell their B12 reads `(.-_view (.-slab ctx))`
;; directly. Reading a different view here would answer differently from the
;; leg this unit is measured against.
(defn w8j-i32 [ctx off]
  (if (-slab-leg?)
    (__vs-frameSlotInt (- off 24) 0)             ;; unit 3: i32.load off — slot 0 of the block 24 bytes back
    (.getInt32 (.-_view (.-slab ctx)) off true)))

;; is `off` a readable flat block in this ctx? (`_flatOffInBounds`: a positive
;; offset whose 32-byte header is inside the view). The `w8j-number?` guard is
;; first for the same reason ir_host.vs:266 leads with `js-int?` — a relational
;; operator on a handle object forces ToPrimitive and can throw.
(defn w8j-off-in-bounds? [ctx off]
  (and (w8j-number? off) (> off 0) (<= (+ off 32) (w8j-view-len ctx))))

;; ── B12 operand unbox (`_unboxIrSlotB12`) ────────────────────────────
;; A genuine box carries its payload at +16..+20 and its tag -791621423 at
;; +0; follow it when the inner offset is itself a form list or a node block,
;; else keep the raw slot. The JS body's try/catch is the bounds pre-check
;; (+20 <= byteLength) — kernel_collections.vs has no try arm.
(def w8j-box-tag -791621423)
(def w8j-nil-tag -353703190)
(defn w8j-unbox [x]
  (let [ctx (w8j-ctx)]
    (if (nil? ctx)
      x
      (if (not (and (w8j-number? x) (> x 0)))
        x
        (if (> (+ x 20) (w8j-view-len ctx))
          x
          (if (not (= (w8j-i32 ctx x) w8j-box-tag))
            x
            (let [inner (w8j-i32 ctx (+ x 16))]
              (if (and (> inner 0)
                       (or (vs.knc/formIsList ctx inner)
                           (vs.knc/isNodeBlock ctx inner)))
                inner
                x))))))))

;; ── B12 result unbox (the tail of `ir_host.vs`'s irGet flat arm) ──────
;; -791621423 → follow to a NODE block (a form list is NOT followed here:
;; the JS row's inner test is `isNodeBlock` only) · -353703190 → nil.
(defn w8j-unbox-result [ctx res]
  (if (not (and (w8j-number? res) (> res 0)))
    res
    (if (> (+ res 20) (w8j-view-len ctx))
      res
      (let [w0 (w8j-i32 ctx res)]
        (cond
          (= w0 w8j-box-tag)
          (let [inner (w8j-i32 ctx (+ res 16))]
            (if (and (> inner 0) (vs.knc/isNodeBlock ctx inner)) inner res))
          (= w0 w8j-nil-tag) nil
          :else res)))))

;; ── the three same-name natives (zero call-site edits) ────────────────
;; ARM ORDER MIRRORS `ir_host.vs`'s, MEASURED against it (the JS leg is still
;; callable — `irGetBridge` and friends keep their `ir_host.vs` bodies for
;; jit.vs — so test/v_wave8_lane_ij_test.mjs A/Bs every arm below):
;;   nil                         -> nil        (`ref?(nil)` is false; the JS
;;                                              non-flat arm returns undefined)
;;   a NUMBER that is a flat node -> the knc read
;;   any other NUMBER            -> nil        (`ref?(number)` is false — this
;;                                              is the arm a FORM-LIST offset
;;                                              handed to irGet takes, and the
;;                                              first draft of this unit GAPPED
;;                                              it, which the A/B caught)
;;   a non-number, non-nil        -> `(__vs-w-gap)`: the only remaining input is
;;                                  the retired V.defType OBJECT rep, whose JS
;;                                  arm is `irTdFind(typeOf(node)).get(...)` —
;;                                  a JS-heap type-descriptor read that cannot
;;                                  exist on the hostless leg, so it walls
;;                                  loudly through this module's own designed
;;                                  gap rather than answering.
(defn __vs-irGet [node fieldName]
  (cond
    (nil? node) nil
    (-slab-leg?) (if (-ir-node-block? node) (-ir-slab-get node fieldName) nil)   ;; unit 3: the node IS the block
    (w8j-number? node)
    (let [ctx (w8j-ctx)]
      (if (nil? ctx)
        nil
        (if (and (w8j-off-in-bounds? ctx node) (vs.knc/isNodeBlock ctx node))
          (w8j-unbox-result ctx (vs.knc/nodeField ctx node fieldName))
          nil)))
    :else (__vs-w-gap)))

;; irNth / irCount: the JS non-flat arm is `vs.core-host/nth` / `count` over a
;; JS-heap collection — the retired rep again. A NUMBER that is not a form
;; list reaches it as a non-collection and answers nil / 0 there; anything
;; else is the object rep and gaps.
(defn __vs-irNth [vec0 i]
  (cond
    (nil? vec0) nil
    (-slab-leg?) (-ir-slab-nth vec0 i)                                          ;; unit 3
    (w8j-number? vec0)
    (let [ctx (w8j-ctx)]
      (if (nil? ctx)
        nil
        (let [v (w8j-unbox vec0)]
          (if (and (w8j-off-in-bounds? ctx v) (vs.knc/formIsList ctx v))
            (vs.knc/formNth ctx v i)
            nil))))
    :else (__vs-w-gap)))

(defn ir-count [vec0]
  (cond
    (nil? vec0) 0
    (-slab-leg?) (-ir-slab-count vec0)                                          ;; unit 3
    (w8j-number? vec0)
    (let [ctx (w8j-ctx)]
      (if (nil? ctx)
        0
        (let [v (w8j-unbox vec0)]
          (if (and (w8j-off-in-bounds? ctx v) (vs.knc/formIsList ctx v))
            (vs.knc/formCount ctx v)
            0))))
    :else (__vs-w-gap)))
;; -- wave 9 Act 2, lane E9 r6 unit 5 (2026-09-16): THE INTERN-TABLE FAMILY, the .vs twins --
;; The f1 block (kernel/wasm/program-runtime.wat, the unit-5 section) states the representation
;; and its three collapses; these are the same seven reads in .vs, branching on the leg. The
;; JS path is the host bridge VERBATIM -- jit_host.vs's guardedUnintern (:262),
;; w5CallNameBridge (:3856), wSymrefNameBridge, wCalleeNameBridge, -wuCalleeOff,
;; w6NameOffBridge, w1InternStrBridge and wIrgetFieldBridge are UNTOUCHED and keep serving
;; the Node leg (the live parity oracle; no *_host.vs line moved in this unit).
;;
;; WHY THE SITES ARE RESPELLED rather than the names shadowed: a same-name defn munges to the
;; bridge's own key and would resolve to itself and recurse -- the note at the head of this
;; file (`__vs-w5-expr-mt` / `expr-machine-type` munge to the SAME key). So the six rows get
;; `-` names and every call site in this file is spelled onto them, the `-vconj` / `-vnth`
;; precedent (unit 4): -wsrn 18 . -wcnm 22 . -wcoff 31 . -w6noff 6 . -w1istr 2 . -wirgf 2.
;; `call-core-name` is the one row that ALREADY had a camelCase delegate (:63), so it
;; branches in place and its 15 call sites are unchanged.
;;
;; The slab arms are built only out of this module's own armed vocabulary: `__vs-irGet` /
;; `__vs-irNth` (unit 3), `-ir-slab-type-key`, `__vs-wasmInternStr` (the emit-time interner
;; this file already uses at :80-84), `w7i-tail-after-slash` (:11668) and
;; the two ARMED intern reads `__vs-stringLocalGet` / `__vs-stringSlabGet` -- ir.vs's own
;; `vs-lookup-string` (:671) is exactly those two steps, and spelling them HERE rather than
;; calling that member keeps the read inside this module's vocabulary (2026-09-19: the
;; cross-namespace spelling was a late-bound registry read and died in every bake window
;; that reached it -- see -u5-strget below). Note what is NOT needed: an
;; unintern TABLE. An id here IS the canonical STRING_LEAF offset, so the read is a guard.
;;
;; The one primitive with no .vs spelling is the CORE-NAME BAND test. `__vs-isCoreVar` is the
;; UNION (core_vars.vs core-var-table U the band) and would answer a NAME where the JS leg
;; answers '' for a core var outside the band -- observable, because w5-call-mt's callers
;; branch on '' (:1071). `__vs-w5-core-name?` is therefore a new ARMED row (f1 `$u5corep`,
;; reading the same cell-508 band prefix `$w5cn` reads), inert until a bake interns the name
;; -- the E9 r4 `wasm-buf-new` precedent.
(def -U5-IRSYMREF 0x4e53594d)                         ;; 'NSYM' -- the SHAPE TABLE's IRSymRef row
;; the PURE shaping each row does around the two intern reads, factored out so the deftest
;; can execute it directly (unit 3's `-ir-slab-get` precedent: the branch dispatches, the
;; named arm is the thing under test).
(defn -u5-strip-dot [nm]                              ;; w6NameOffBridge's ".-" / "." strip
  (cond
    (= (subs nm 0 2) ".-") (subs nm 2)
    (= (subs nm 0 1) ".")  (subs nm 1)
    :else                  nm))
(defn -u5-callee-off-name [nm]                        ;; -wuCalleeOff's ONE rewrite, verbatim
  (if (= (w7i-tail-after-slash nm) "__vs-j6LookupString") "vs.ir/vs-lookup-string" nm))
(defn -u5-irget-field-for [s]                         ;; wIrgetFieldBridge's ONE surviving key
  ;; "args" (28) was the second key until 2026-09-25: it is IRCall's slot, and the fold fired on EVERY
  ;; `(__vs-irGet x "args")` in a host/UNI-frame body — IRInterop (@+36) and IRRecur (@+24) receivers
  ;; included (see -ir-args). A `(__vs-irGet x "args")` now compiles as the member call (typekey-dispatched);
  ;; the IRCall hot path keeps its own inline arms (ir-call-argc / call-arg, by callee name).
  (cond (= s "internId") 24 :else -1))
(defn -u5-w1-text [k s]                               ;; w1InternStrBridge's two -orStr defaults
  (if (nil? s) (if (= k 5) ":unknown" "") s))
(defn -u5-symref? [node]                              ;; getTypeName(n) == "IRSymRef", in-module
  (if (-ir-node-block? node) (= (-ir-slab-type-key node) -U5-IRSYMREF) false))
;; $strget: an id IS the canonical leaf — and after unit 27 this row is reached ONLY
;; on the slab leg (its callers are the `-wbh-*-slab` walkers and the leg-gated
;; `-wsrn` / `-w6noff` / `-w1istr` / `-wirgf` rows), where `vs.ir/vs-lookup-string`
;; is an in-artifact member call. Unit 5's original spelling was therefore right
;; for the leg that matters, and the three-spelling chase of 2026-09-19 was a
;; SYMPTOM of the shadowing, not a defect here:
;;   (a) this spelling died in carry #21 only because the ported recognizers ran on
;;       the JS leg, where nothing installs vs.ir;
;;   (b) `__vs-stringLocalGet` / `__vs-stringSlabGet` died in carry #22 — the
;;       `__vs-`→bare strip applies but resolves to `runtime.stringLocalGet`, absent;
;;   (c) `__vs-j6LookupString` died in carry #23 — it strips to `$.lookupString`,
;;       also absent. MEASURED: the emitter's runtime has 776 keys and NOT ONE
;;       id→string read. No spelling could have worked on that leg; unit 27 stops
;;       the walkers from reaching it instead.
(defn- -u5-strget [id]
  (if (nil? id) nil (vs.ir/vs-lookup-string id)))
(defn -u5-symref-name-slab [node]
  (if (-u5-symref? node)
    (let [s (-u5-strget (-ir-slab-get node "internId"))] (if (nil? s) "" s))
    ""))
;; __vs-w-symref-name: the FULL ns-qualified name of a STATIC IRSymRef node, '' otherwise
(defn -wsrn [node]
  (if (-slab-leg?) (-u5-symref-name-slab node) (__vs-w-symref-name node)))
;; __vs-w-callee-name: the SHORT name after the last '/' of an IRCall's callee, '' otherwise
(defn -wcnm [node]
  (if (-slab-leg?)
    (let [nm (-wsrn (__vs-irGet node "fn"))]
      (if (= nm "") "" (w7i-tail-after-slash nm)))
    (__vs-w-callee-name node)))
;; __vs-w5CallName: the CORE name of an IRCall's callee, '' otherwise (the delegate at :63)
(defn -u5-core-name [node]
  (let [nm (-wsrn (__vs-irGet node "fn"))]
    (if (= nm "") "" (if (__vs-w5-core-name? nm) nm ""))))
;; __vs-wu-callee-off: the callee name's interned offset, -1 otherwise. -wuCalleeOff's ONE
;; rewrite is carried verbatim; its pre-wire reverse-dir recovery has no meaning on this leg
;; (the intern IS the table, so an id either resolves or is not a string).
(defn -wcoff [node]
  (if (-slab-leg?)
    (let [nm (-wsrn (__vs-irGet node "fn"))]
      (if (= nm "") -1 (__vs-wasmInternStr (-u5-callee-off-name nm))))
    (__vs-wu-callee-off node)))
;; __vs-w6-name-off: the node's nameId with a leading ".-" or "." stripped, interned; -1 when
;; nameId does not resolve. `(subs nm 0 2)` on a 1-char name answers the whole name, which is
;; exactly what `.startsWith(".-")` answers there.
(defn -w6noff [node]
  (if (-slab-leg?)
    (let [nm (-u5-strget (__vs-irGet node "nameId"))]
      (if (nil? nm) -1 (__vs-wasmInternStr (-u5-strip-dot nm))))
    (__vs-w6-name-off node)))
;; __vs-w1-intern-str: the literal's string, interned. kind 5 (a symbol id) misses to
;; ":unknown", kind 4 (a string id) to '' -- w1InternStrBridge's two -orStr defaults. Its
;; `kernelCtx nil -> -1` guard has no arm here: unit 3's statement is that the node-read ctx
;; IS the kernel memory, never nil.
(defn -w1istr [node]
  (if (-slab-leg?)
    (__vs-wasmInternStr
      (-u5-w1-text (__vs-irGet node "kind") (-u5-strget (__vs-irGet node "value"))))
    (__vs-w1-intern-str node)))
;; __vs-w-irget-field: the field offset an __vs-irGet call names -- 24 "internId" ("args" retired 2026-09-25: see -u5-irget-field-for)
(defn -wirgf [node]
  (if (-slab-leg?)
    (let [args (__vs-irGet node "args")]
      (if (nil? args)
        -1
        (let [k (__vs-irNth args 1)]
          (if (nil? k)
            -1
            (if (= (__vs-irGet k "kind") 4)
              (-u5-irget-field-for (-u5-strget (__vs-irGet k "value")))
              -1)))))
    (__vs-w-irget-field node)))
;; __vs-w-node-key-for-lit: the NODE typekey a string / keyword LITERAL node NAMES ("IRCall" →
;; 0x4e43414c), 0 for any other node, kind or text — wNodeKeyForLitBridge's contract (kind 4 a
;; string id, kind 5 a keyword id; both resolve through $strget here, -w1istr's read). The fold
;; it gates (w5-typename-eq?) fires on EVERY `=` whose partner is a type-key call, so this was the
;; #1 gap cause of jit_wasm.vs's own hostless compile (127 of 177, carry-#19 cut). The name table
;; is a cond BY NAME like ir-node-shape-index — never a value read of `ir-node-shapes` (unit 22).
(defn -u5-node-key-for-name [s]
  (cond
    (= s "IRLiteral") 0x4e4c4954
    (= s "IRLocal") 0x4e4c4f43
    (= s "IRSymRef") 0x4e53594d
    (= s "IRVarRef") 0x4e565246
    (= s "IRNs") 0x4e4e5320
    (= s "IRCall") 0x4e43414c
    (= s "IRIf") 0x4e494620
    (= s "IRDo") 0x4e444f20
    (= s "IRMap") 0x4e4d4150
    (= s "IRVector") 0x4e564543
    (= s "IRSet") 0x4e534554
    (= s "IRQuote") 0x4e515420
    (= s "IRSetBang") 0x4e534221
    (= s "IRCatch") 0x4e434154
    (= s "IRJsStar") 0x4e4a5320
    (= s "IRDef") 0x4e444546
    (= s "IRFn") 0x4e464e20
    (= s "IRLet") 0x4e4c4554
    (= s "IRLoop") 0x4e4c5020
    (= s "IRLetfn") 0x4e4c464e
    (= s "IRRecur") 0x4e524543
    (= s "IRThrow") 0x4e544852
    (= s "IRJsAwait") 0x4e415754
    (= s "IRTry") 0x4e545259
    (= s "IRInterop") 0x4e494e54
    (= s "IRNew") 0x4e4e4557
    :else 0))
(defn -wnkfl [node]
  (if (-slab-leg?)
    (if (-ir-node-block? node)
      (if (= (-ir-slab-type-key node) 0x4e4c4954)                ;; IRLiteral only
        (let [k (__vs-irGet node "kind")]
          (if (or (= k 4) (= k 5))
            (let [s (-u5-strget (__vs-irGet node "value"))]
              (if (nil? s) 0 (-u5-node-key-for-name s)))
            0))
        0)
      0)
    (__vs-w-node-key-for-lit node)))
;; -- end wave-9 Act 2, lane E9 r6 unit 5 (the .vs twins) --

;;
;; UNIT 2 — `__vs-w-type-key` (102 sites), NATIVE over the same knc reads.
;;
;; WHAT IT WAS. `jit_host.vs`'s `-wTypeKey` (:11286, registered at :11798 as
;; `runtime.w_type_key` and reached from NOWHERE else in that file — the whole
;; defn dies with this unit). Two paths:
;;   · the NAME path — `getTypeName node` (= `vs.ir-host/irTypeName`) then
;;     `(.-typeKey (aget (.-NODE_SHAPE_BY_NAME (.-knc c)) tn))`;
;;   · the B13 headerless RAW path when the name misses — read the unsigned
;;     i32 @+0 and trust it iff it is a KNOWN node-shape key, memoising that
;;     key set on `js/globalThis.__b13KeySet`; anything else keeps 0.
;;
;; WHY THE NATIVE IS THE SAME VALUE. `-build-shape-by` (kernel_collections.vs:2978-2992)
;; builds NODE_SHAPE_BY_NAME by walking NODE_SHAPES and setting
;; `e.typeKey = Number(k)` under `s.name` — so
;; `NODE_SHAPE_BY_NAME[nodeTypeName(ctx, off)].typeKey` IS
;; `nodeOpKey(ctx, off)`, the raw i32 @+0. And the B13 key set is built from
;; those same `typeKey`s, which is precisely `-node-key-set` — the set
;; `vs.knc/isNodeBlock` tests. So both of the JS paths collapse to ONE native
;; expression: the raw key when the block is a known node block, else 0.
;; The `js/globalThis` memo disappears with them (knc built the set once at
;; module load).
;;
;; SIGNED vs UNSIGNED: the JS raw path reads `getUint32`, `vs.kernel-collections/_typeKey`
;; reads `getInt32`. Every node key is `0x4e……` ('N…'), top byte 0x4e < 0x80,
;; so the two reads agree on the whole node-key domain and disagree only where
;; the answer is 0 either way.
;;
;; THE BOUND: `+32`, not the JS's implicit `+4`. The JS had no pre-check and
;; relied on try/catch around the DataView read; a node BLOCK is 32 bytes, and
;; `+32 <= byteLength` is the bound `_flatOffInBounds` (ir_host.vs:266) already
;; applies to every flat node read — including the reads unit 1 above ports.
;; An offset readable at +0 but not at +32 cannot be a node block.
;;
;; THE RETIRED-REP EDGE, stated: for a V.defType node the JS name path
;; answered a real key (`irTypeNameByType(typeOf(node))`). This native answers
;; 0, because a JS-heap type-descriptor read cannot exist on the hostless leg.
;; Unobservable: unit 1 makes every `__vs-irGet` on that rep `(__vs-w-gap)`,
;; so no emit reaches a second read of it.
(defn __vs-w-type-key [node]
  (if (-slab-leg?)
    (if (-ir-node-block? node) (-ir-slab-type-key node) 0)                     ;; unit 3: typekey @+0 of a node block, else 0
    (let [ctx (w8j-ctx)]
      (if (nil? ctx)
        0
        (if (not (w8j-off-in-bounds? ctx node))
          0                                        ;; non-number / non-node ⇒ 0, as the JS row's raw path kept 0
          (if (vs.knc/isNodeBlock ctx node) (vs.knc/nodeOpKey ctx node) 0))))))
;;
;; UNIT 4 — the three remaining rows this lane can close WITHOUT another
;; lane's rep (3 names / 3 sites). Everything else on the surface is gated,
;; and each gate is a measured row in the ledger, not a label:
;;   · the intern table (Ii unit 4) gates `__vs-wasmInternStr` 20 ·
;;     `__vs-w-callee-name` 22 · `__vs-wu-callee-off` 31 ·
;;     `__vs-w-symref-name` 12 · `__vs-w6-name-off` 5 ·
;;     `uni-self-name-off` 4 · `__vs-w-node-key-for-lit` 3 ·
;;     `body-has-scanread` 2 + `-scanread-scratch-count` 3 ·
;;     `whp-call-leaf` 2 · `__vs-w1-intern-str` 2 ·
;;     `__vs-w-irget-field` 2 · `__vs-w-intern-cid` 1 · `__vs-w6-class-off` 1
;;     · `__vs-w5CallName` 1 · `__vs-w-call-funcidx` 1 — every one of those
;;     bodies reaches `guardedUnintern` / `lookupString`.
;;   · K2 unit 1's `isRef` row gates `closed-count` 6 + the five
;;     `wu_map_*` 7 (re-measured unchanged this wave).
;;   · K2's f64/i32 reinterpret arms gate `lit-float` 2, whose body is
;;     an ArrayBuffer aliased as Int32Array + Float64Array.
;;   · `jit/runtime_abi.vs` gates the six `__vs-w-mb-*` (16 sites): their dicts
;;     are `js/Object.create nil` + `js/Set.`, both pile A, so a same-name
;;     native here would have to MINT them and trade six host names for two
;;     `js/` heads doing computation — rule 16 forbids exactly that. The honest
;;     port is a native dict rep, and `jit/runtime_abi.vs` reads `_slotRemap`
;;     at three sites; that file belongs to no wave-8 lane.
;;   · `__vs-w-gap` 91 is the sentinel-identity row (see the ledger).

;; the mb multi-arity frame reads — plain property reads, no dict
(defn multi-maxarity [mb]
  (if (if (nil? mb) false (.-_multiArity mb))
    (bit-or (.-_multiMaxArity mb) 0)
    -1))

;; the per-funcidx multi-arity max. Same rep and the same key-present test as
;; unit 3's six: `_funcMultiMax` is a `js/Object.create nil` dict whose only
;; writer stores `(bit-or maxArity 0)` (jit_host.vs:1701-1706), so an absent
;; key reads undefined and `nil?` IS `hasOwn` on it.
(defn func-multimax [mb funcidx]
  (let [m (if (nil? mb) nil (.-_funcMultiMax mb))
        k (bit-or funcidx 0)]
    (if (if (nil? m) true (nil? (aget m k)))
      -1
      (bit-or (aget m k) 0))))

;; the i-th captured OUTER slot of an IRFn — `meta.closedOver[i]`, -1 when the
;; node carries no meta, no closedOver, or no i-th entry. The JS row wrapped
;; both reads in try/catch and answered -1 on either throw; over the flat rep
;; the two throw sources are gone (`__vs-irGet` answers nil for a node with no
;; meta — unit 1's arm order, A/B'd — and the `nil?` guards below cover the
;; rest), which is the same edge `w7i-self-slot` (:11246 note) already relies
;; on for `meta.selfSlot`. The out-of-range read keeps its guard: `count`
;; first, so `nth` is never asked past the end.
;;
;; 2026-09-26 — NATIVE OVER THE META'S OWN REP (the suite's `closures/clo-cap-at` walls). The meta is a
;; 'map ' FORM block — f1 $irfnmeta's [key value] pairs from slot 0, STRING keys — and core's `get`
;; does not read that rep: MEASURED (gen/probe28) `(get m "closedOver")` nil for every fn under gen-1
;; and gen-2, so this read answered -1 and `closed-count` 0 for every closure, a generation
;; minted every closure with NO captures, and a capturing closure trapped reading capture 0
;; (async_primitives / atom_transfer / binding_conveyance under gen-1 and gen-2; the cut passes them).
;; The cut hid it by forwarding both bodies to f1's $w4ca / $w4cc (p23-bake-boot MEMBER_BODY_REDIRECTS);
;; this body is that arm's read, so every generation frames closures as the cut does:
;;   * the pair whose key is "closedOver" (`=` is content equality: $irfnmeta's key is a fresh string);
;;   * the value is a kernel VEC ($kvec_from_form_i32) whose elements are each BOXED TWICE — the
;;     AFN's closedOver FORM already carries INT32 boxes and the vec boxes each word again — so the
;;     slot is the payload of the payload (the one numeric unbox leaves the inner box's address);
;;   * only LOCAL captures count (slot >= 0): a negative slot is the P49 self-name capture, which the
;;     hostless mint cannot resolve (f1 $w4c_local's MEASURED fault at address -1) — i is an index
;;     into the local captures, as $w4ca_raw's;
;;   * a FORM value (no producer on this leg writes one) answers its raw slot i, as $w4ca_raw's.
(defn closed-at [node i]
  (let [m (__vs-irGet node "meta")
        n (if (w9e-none? m) 0 (if (= (-ir-slab-type-key m) 0x6d617020) (__vs-frameCount m) 0))
        c (loop [p 0]
            (if (< (+ p 1) n)
              (if (= (__vs-frameSlotOff m (bit-or (+ p 0.0) 0)) "closedOver")
                (__vs-frameSlotOff m (bit-or (+ p 1.0) 0))
                (recur (+ p 2)))
              nil))]
    (cond
      (w9e-none? c) -1
      (< i 0) -1
      (-u37-form-block? c) (if (< i (__vs-frameCount c)) (__vs-frameSlotInt c (bit-or (+ i 0.0) 0)) -1)
      :else
      (let [cnt (-vcount c)]
        (loop [j 0 k i]
          (if (< j cnt)
            (let [a (bit-or (-vnth c (bit-or (+ j 0.0) 0)) 0)
                  s (if (< a 65536) a (if (= (-ir-slab-type-key a) -791621423) (__vs-frameSlotInt a -2) a))]
              (if (< s 0)
                (recur (+ j 1) k)
                (if (= k 0) s (recur (+ j 1) (- k 1)))))
            -1))))))
;; ---- end wave-8 lane Ij ----

;; ═══════════════════════════════════════════════════════════════════════════
;; WAVE 9 LANE E9 — the emitter's own host surface toward zero (wave-9 keystone
;; §2 Act 1 row E9; wave-8-close.md §3 Lane Ij's five gates, re-measured on the
;; landed pair 2026-09-10: HOST SURFACE 36 names / 268 sites). Same-name natives,
;; zero call-site edits — except the ONE rep change (E9-4, the mb dicts), whose
;; readers in this file and in jit/runtime_abi.vs are edited in the same unit.
;; No jit_host.vs edit and no boot-artifact regen (keystone §2 consequence 2):
;; every host row below stays registered on the wire and is SHADOWED by the
;; native at every call site in this file (the WP-0 same-name rule this file
;; has used since P25). Helper names carry the `w9e-` prefix.
;;
;; Node-leg read substrate: this file's own wave-8 natives (__vs-irGet /
;; __vs-irNth / ir-count / __vs-w-type-key over vs.knc) and the wave-7 w7i
;; walk tables (w7i-node-refs / w7i-seq-refs by type key). Type keys are the
;; raw i32 @+0 of the flat node — the rows of vs.jit/ir-type-name.
;; ═══════════════════════════════════════════════════════════════════════════

;; `-nodeFalsy?` (jit_host.vs:2301): nil / 0 / false all read as "no child".
(defn w9e-none? [x]
  (if (nil? x) true (if (= x 0) true (= x false))))

;; ── E9-1 — the dispatcher recursion: `__vs-w-emit-node` (28 sites) ─────────
;; WHAT IT WAS. jit_host.vs `wEmitNodeBridge` → `emitNode` (:6882), whose wasm
;; branch (depth > 0 — always true under an emit-wat-* body, the only callers)
;; looks the node's TYPE NAME up in `JIT_WIRE_STATE.wasmDispatch`, a table that
;; `_maybeWireVsJitWasm` (-jwwStep3) fills from THIS module's emit-wat-* defns
;; through `_VS_JIT_WASM_EMITTER_NAMES` (26 rows), calls `(wfn mb node nil)`, and
;; throws WASM_GAP when the type has no emitter or the emitter answers nil.
;; NATIVE. The same 26 rows as a `cond` on the type KEY, the same two gap arms
;; (unknown type · nil result) through this module's `__vs-w-gap`, nil result.
;; NOT CARRIED, and why: the host row also bumped `wasmStats.dispatch`, a
;; JIT_WIRE_STATE diagnostics counter (per-node reachability), not an emit
;; decision. The host `emitNode` is still the entry for every FRAMER body that
;; reaches it through jit/runtime_abi.vs (:201, its own unqualified call rides
;; the `__vs-`→bare strip to the host row), so the counter keeps moving there;
;; only the recursion UNDER an emit-wat-* body is native now.
(defn __vs-w-emit-node [mb node]
  (let [tk (__vs-w-type-key node)
        r (cond
            (= tk 0x4e4c4954) (emit-wat-literal mb node nil)   ;; IRLiteral
            (= tk 0x4e494620) (emit-wat-if mb node nil)        ;; IRIf
            (= tk 0x4e43414c) (emit-wat-call mb node nil)      ;; IRCall
            (= tk 0x4e53594d) (emit-wat-sym-ref mb node nil)   ;; IRSymRef
            (= tk 0x4e4c4f43) (emit-wat-local mb node nil)     ;; IRLocal
            (= tk 0x4e565246) (emit-wat-var-ref mb node nil)   ;; IRVarRef
            (= tk 0x4e515420) (emit-wat-quote mb node nil)     ;; IRQuote
            (= tk 0x4e444f20) (emit-wat-do mb node nil)        ;; IRDo
            (= tk 0x4e4c4554) (emit-wat-let mb node nil)       ;; IRLet
            (= tk 0x4e4c5020) (emit-wat-loop mb node nil)      ;; IRLoop
            (= tk 0x4e524543) (emit-wat-recur mb node nil)     ;; IRRecur
            (= tk 0x4e564543) (emit-wat-vector mb node nil)    ;; IRVector
            (= tk 0x4e4d4150) (emit-wat-map mb node nil)       ;; IRMap
            (= tk 0x4e534554) (emit-wat-set mb node nil)       ;; IRSet
            (= tk 0x4e4e5320) (emit-wat-ns mb node nil)        ;; IRNs
            (= tk 0x4e464e20) (emit-wat-fn mb node nil)        ;; IRFn
            (= tk 0x4e444546) (emit-wat-def mb node nil)       ;; IRDef
            (= tk 0x4e534221) (emit-wat-set-bang mb node nil)  ;; IRSetBang
            (= tk 0x4e4c464e) (emit-wat-letfn mb node nil)     ;; IRLetfn
            (= tk 0x4e544852) (emit-wat-throw mb node nil)     ;; IRThrow
            (= tk 0x4e545259) (emit-wat-try mb node nil)       ;; IRTry
            (= tk 0x4e434154) (emit-wat-catch mb node nil)     ;; IRCatch
            (= tk 0x4e4e4557) (emit-wat-new mb node nil)       ;; IRNew
            (= tk 0x4e494e54) (emit-wat-interop mb node nil)   ;; IRInterop
            (= tk 0x4e415754) (emit-wat-js-await mb node nil)  ;; IRJsAwait
            (= tk 0x4e4a5320) (emit-wat-js-star mb node nil)   ;; IRJsStar
            :else (__vs-w-gap))]                                ;; no emitter for the shape
    (if (nil? r) (__vs-w-gap) nil)))                           ;; the emitter declined

;; ── E9-2 — the LIT_FLOAT decode: `lit-float` (2 sites) ─────────────
;; WHAT IT WAS. jit_host.vs `w1LitFloatBridge` (:3897): the literal's two i32
;; halves (`value` = lo, `valueHi` = hi, `|| 0` on hi) written into an
;; ArrayBuffer aliased as Int32Array + Float64Array, the double read back.
;; NATIVE. IEEE-754 binary64 reassembled by arithmetic (rule 16 arm a: a typed
;; array is computation wearing a host API): sign = bit 31 of hi, exponent =
;; bits 20-30 of hi, mantissa = (hi & 0xfffff) · 2^32 + lo(unsigned). Every step
;; is EXACT — the mantissa integer is < 2^53, and scaling by a power of two
;; never rounds while the result is representable, which the encoding
;; guarantees by construction. `w9e-pow2` builds 2^k by repeated doubling /
;; halving from 1.0 (each intermediate a power of two, exact down to 2^-1074);
;; 2^1024 overflows to +Infinity the same way the encoding does, which is how
;; the exp=0x7ff arms spell ±Infinity and NaN without a literal.
(defn w9e-pow2 [k]
  (if (>= k 0)
    (loop [i 0 acc 1.0] (if (< i k) (recur (inc i) (* acc 2.0)) acc))
    (loop [i 0 acc 1.0] (if (< i (- 0 k)) (recur (inc i) (* acc 0.5)) acc))))

(defn lit-float [node]
  (let [lo0 (__vs-irGet node "value")
        hi0 (__vs-irGet node "valueHi")
        lo (if (nil? lo0) 0 lo0)
        hi (if (nil? hi0) 0 hi0)
        sign (if (< hi 0) -1.0 1.0)
        exp (bit-and (bit-shift-right hi 20) 0x7ff)
        mhi (bit-and hi 0xfffff)
        lou (if (< lo 0) (+ lo (w9e-pow2 32)) lo)
        mant (+ (* mhi (w9e-pow2 32)) lou)]
    (cond
      (= exp 0x7ff) (if (= mant 0)
                      (* sign (w9e-pow2 1024))                          ;; ±Infinity
                      (- (w9e-pow2 1024) (w9e-pow2 1024)))              ;; NaN
      (= exp 0)     (* sign (* mant (w9e-pow2 -1074)))                  ;; subnormal (and ±0)
      :else         (* sign (* (+ mant (w9e-pow2 52)) (w9e-pow2 (- exp 1075)))))))

;; ── E9-3 — the closed-over count: `closed-count` (6 sites) ─────────
;; WHAT IT WAS. jit_host.vs `w4ClosedCountBridge` (:1745): meta.closedOver's
;; count when it is a Ref (`isRef`), else 0 — the row wave 8 filed BLOCKED on
;; K2 unit 1's `isRef` (landed: `_installJitWasmBridges` :4794).
;; NATIVE. The same reads unit 4's `closed-at` already makes over the
;; flat rep (`__vs-irGet` meta → `get` closedOver → `count`), A/B'd there. The
;; `isRef` guard is the discrimination between a form-vec Ref and the analyzer's
;; RAW capture array; over the IR the analyzer wraps closedOver in mkFormVec
;; (analyzer.vs:638), so the IR meta's closedOver is a form vec and `count` is
;; the Ref arm. A nil meta / nil closedOver answers 0 as the JS row did.
;; 2026-09-26: the count of LOCAL captures is the first index `closed-at` answers -1 for —
;; one read of the meta's own rep (see there), f1 $w4cc's answer (the cut's redirect of this body).
(defn closed-count [node]
  (loop [k 0]
    (if (< (closed-at node k) 0) k (recur (+ k 1)))))

;; ── E9-4 — the mb fn-env dicts: the six `__vs-w-mb-*` writers (16 sites) ────
;; WHAT THEY WERE. jit_host.vs :1621-1646: `_slotFnEnv` / `_arityType` /
;; `_slotRemap` minted as `js/Object.create nil` dicts and `_funcrefParamSlots`
;; as a `js/Set.` — pile A (vs/CLAUDE.md "THE TRAP"), so a same-name native
;; that kept the rep would trade six host names for two js/ heads doing
;; computation (unit 4's gate 3, verbatim). THE HONEST PORT IS THE REP: the
;; three dicts are VS maps (int slot → int) and the slot set is a VS set, held
;; on the same mb fields, written with `assoc` / `conj` + `set!`. Emit-scoped
;; ephemeral colls (#30) keep them GC-heap during an emit exactly as the dicts
;; were. Every writer stores `(bit-or x 0)` as before.
;; READERS repointed in the same unit (the only ones — measured by grep over
;; jit_host.vs / jit_wasm.vs / jit/runtime_abi.vs / scripts/gen-artifact.mjs):
;; this file's `windex` / `arity-typeidx` / `local-fnidx`
;; / `local-windex` / `call-indirect-idx` / `__vs-w-call-callee-
;; slot` (`aget` → `get`, `.has` → `contains?`) and runtime_abi.vs:80's own
;; `windex` copy, which read `_slotRemap` as a Map (`.has`/`.get`) while
;; this file read it as a dict — the pre-existing mismatch v_j2d1's four
;; instanceof-Map reds measure (unit 4's row); ONE rep now. jit_host.vs's only
;; other touch is `wMbClearRemapBridge` :1695 nulling the field, rep-neutral.
;; E9 r4 (wave 9 Act 2, 2026-09-15): each writer branches on the mb's REP. On the
;; hostless leg the mb is wasm_builder.vs's 'WBUF' slab record and the four
;; collection fields hold its int-keyed 'WBMP' / 'WBST' blocks
;; (`vs.jit.wasm-builder/wasm-buffer-map-put` / `wasm-buffer-set-add`, native .vs over the
;; frame family — core's `{}` / `assoc` / `#{}` / `conj` are not hostless on the
;; landed pair); the JS leg keeps the VS maps / set above in `-wbh-*` bodies of
;; their own (their `set!`s of a host field gap the wasm emitter — isolating them
;; is what lets these writers frame as MEMBERS at the next bake; on the landed
;; pair they are ABSENT and their sites are served by f1's arms of the same
;; layout). Slots: _slotFnEnv 38 · _arityType 5 · _slotRemap 39 · _funcrefParamSlots 17.
(defn -wbh-w-mb-clo-init [mb]
  (set! (.-_slotFnEnv mb) {})
  (set! (.-_arityType mb) {})
  (set! (.-_slotRemap mb) nil)
  (set! (.-_funcrefParamSlots mb) nil)
  nil)
(defn mb-clo-init [mb]
  (if (.-_wbSlab mb)
    (do (__vs-frameSetSlotOff mb 38 (vs.jit.wasm-builder/-wasm-buffer-map-new 4))
        (__vs-frameSetSlotOff mb 5 (vs.jit.wasm-builder/-wasm-buffer-map-new 4))
        (__vs-frameSetSlotOff mb 39 nil)
        (__vs-frameSetSlotOff mb 17 nil))
    (-wbh-w-mb-clo-init mb))
  nil)
(defn -wbh-w-mb-set-slot-fn [mb slot idx]
  (let [e (.-_slotFnEnv mb)]
    (set! (.-_slotFnEnv mb) (assoc (if (nil? e) {} e) slot (bit-or idx 0)))
    nil))
(defn mb-set-slot-fn [mb slot idx]
  (if (.-_wbSlab mb)
    (vs.jit.wasm-builder/wasm-buffer-map-put mb 38 slot (bit-or idx 0))
    (-wbh-w-mb-set-slot-fn mb slot idx))
  nil)
(defn -wbh-w-mb-set-arity-type [mb argc ti]
  (let [t (.-_arityType mb)]
    (set! (.-_arityType mb) (assoc (if (nil? t) {} t) argc (bit-or ti 0)))
    nil))
(defn mb-set-arity-type [mb argc ti]
  (if (.-_wbSlab mb)
    (vs.jit.wasm-builder/wasm-buffer-map-put mb 5 argc (bit-or ti 0))
    (-wbh-w-mb-set-arity-type mb argc ti))
  nil)
(defn -wbh-w-mb-fn-begin [mb]
  (set! (.-_slotRemap mb) {})
  (set! (.-_funcrefParamSlots mb) #{})
  nil)
(defn __vs-w-mb-fn-begin [mb]
  (if (.-_wbSlab mb)
    (do (__vs-frameSetSlotOff mb 39 (vs.jit.wasm-builder/-wasm-buffer-map-new 8))
        (__vs-frameSetSlotOff mb 17 (vs.jit.wasm-builder/-wasm-buffer-set-new 4)))
    (-wbh-w-mb-fn-begin mb))
  nil)
(defn -wbh-w-mb-set-remap [mb slot idx]
  (let [r (.-_slotRemap mb)]
    (set! (.-_slotRemap mb) (assoc (if (nil? r) {} r) slot (bit-or idx 0)))
    nil))
(defn __vs-w-mb-set-remap [mb slot idx]
  (if (.-_wbSlab mb)
    (vs.jit.wasm-builder/wasm-buffer-map-put mb 39 slot (bit-or idx 0))
    (-wbh-w-mb-set-remap mb slot idx))
  nil)
(defn -wbh-w-mb-set-funcref-param [mb slot]
  (let [fp (.-_funcrefParamSlots mb)]
    (set! (.-_funcrefParamSlots mb) (-vconj (if (nil? fp) #{} fp) slot))
    nil))
(defn mb-set-funcref-param [mb slot]
  (if (.-_wbSlab mb)
    (vs.jit.wasm-builder/wasm-buffer-set-add mb 17 slot)
    (-wbh-w-mb-set-funcref-param mb slot))
  nil)

;; ── E9-5 — the `.map` recognizer and its five readers (`uni-map-kind` 3 ·
;; `-g-off` 2 · `-cap` 1 · `-self-slot` 1 · `-field-off` 1) ────────────────────
;; WHAT THEY WERE. jit_host.vs `-wuMap` (:3182) and the five `wuMap*Bridge`
;; readers (:3446-3466) over its result record — filed BLOCKED in wave 8 on the
;; `isRef` row because the closed-over count sits in the middle of the shape
;; ladder (E9-3 above closes that). The sibling recognizers `w7i-wu-reduce /
;; -mcn / -predcall / -arrmap` went native in wave 7 unit 3; this is the one the
;; ladder left behind, ported in their vocabulary: the method test by interned
;; offset (`w7i-method-is?`), the element / pure-capture tests (`w7i-is-el?` /
;; `w7i-refs-slot?` / `w7i-pure-cap?`), the sole-param slot, the symref name.
;; The record is a 5-vector [kind gname field-off self-slot cap-node]; `field`
;; is held as its interned OFFSET (`__vs-w6-name-off` strips the sigil and
;; interns in one read — the same value the JS row computed at read time).
;; Five accepted shapes in the JS row's own order: a bare SymRef / negative-slot
;; Local fn-value (kind 1), the self-recursive single-capture closure (kind 1,
;; selfSlot), the capturing single-named-callee closure (kind 3, cap), the plain
;; (g p) / (g (.-f p)) closures (kinds 1 / 2).
;; ONE deliberate divergence, safe-direction: the JS `-wuMapPlain` accepted an
;; EMPTY callee name (its guard was `string?`, not `> 0` like its two siblings)
;; and would have emitted a map call to ""; every arm here requires a non-empty
;; name, so that shape gaps instead. Unreachable with a live intern table.
(defn w9e-wu-map-obj [kind gname field-off self-slot cap-node]
  [kind gname field-off self-slot cap-node])

;; closedOver count, -1 when the fn carries no meta / no closedOver (the JS
;; row's `-1` for "not a Ref").
(defn w9e-closed-count-or-neg [fn-node]
  (let [m (__vs-irGet fn-node "meta")]
    (if (w9e-none? m)
      -1
      (let [c (get m "closedOver")]
        (if (nil? c) -1 (-vcount c))))))

(defn w9e-wu-map-bare-fn [fn-]
  (let [tk (__vs-w-type-key fn-)]
    (if (= tk 0x4e53594d)                                        ;; IRSymRef → its name
      (let [gn (-wsrn fn-)]
        (if (= gn "") nil (w9e-wu-map-obj 1 gn nil nil nil)))
      (if (= tk 0x4e4c4f43)                                      ;; IRLocal → a NEGATIVE self slot
        (let [sl (__vs-irGet fn- "slot")]
          (if (if (nil? sl) false (< sl 0)) (w9e-wu-map-obj 1 nil nil sl nil) nil))
        nil))))

(defn w9e-wu-map-self-rec [fn- pslot]
  (let [body (__vs-irGet fn- "body")]
    (if (not (= (__vs-w-type-key body) 0x4e43414c))
      nil
      (let [gfn (__vs-irGet body "fn")]
        (if (not (= (__vs-w-type-key gfn) 0x4e4c4f43))
          nil
          (let [gslot0 (__vs-irGet gfn "slot")
                gslot (if (nil? gslot0) 0 gslot0)
                ba (__vs-irGet body "args")
                barg (if (if (w9e-none? ba) false (= (ir-count ba) 1)) (__vs-irNth ba 0) nil)]
            (if (< gslot 0)
              (if (if (nil? barg) false (w7i-is-el? barg pslot))
                (w9e-wu-map-obj 1 nil nil gslot nil)
                nil)
              nil)))))))

(defn w9e-wu-map-capturing [fn- pslot]
  (let [body (__vs-irGet fn- "body")]
    (if (not (= (__vs-w-type-key body) 0x4e43414c))
      nil
      (let [gfn (__vs-irGet body "fn")]
        (if (not (= (__vs-w-type-key gfn) 0x4e53594d))
          nil
          (let [gname (-wsrn gfn)
                ba (__vs-irGet body "args")]
            (if (= gname "")
              nil
              (if (not (if (w9e-none? ba) false (= (ir-count ba) 2)))
                nil
                (let [a0 (__vs-irNth ba 0)
                      a1 (__vs-irNth ba 1)]
                  (if (w7i-is-el? a0 pslot)
                    (if (if (w7i-refs-slot? a1 pslot) false (w7i-pure-cap? a1))
                      (w9e-wu-map-obj 3 gname nil nil a1)
                      nil)
                    nil))))))))))

(defn w9e-wu-map-plain [fn- pslot]
  (let [body (__vs-irGet fn- "body")]
    (if (not (= (__vs-w-type-key body) 0x4e43414c))
      nil
      (let [gfn (__vs-irGet body "fn")]
        (if (not (= (__vs-w-type-key gfn) 0x4e53594d))
          nil
          (let [gname (-wsrn gfn)
                bargs (__vs-irGet body "args")]
            (if (= gname "")
              nil
              (if (not (if (w9e-none? bargs) false (= (ir-count bargs) 1)))
                nil
                (let [barg (__vs-irNth bargs 0)
                      btk (__vs-w-type-key barg)]
                  (if (w7i-is-el? barg pslot)
                    (w9e-wu-map-obj 1 gname nil nil nil)                 ;; (g p)
                    (if (if (= btk 0x4e494e54) (= (ir-interop-kind barg) 1) false)
                      (if (not (w7i-is-el? (__vs-irGet barg "target") pslot))
                        nil
                        (let [foff (-w6noff barg)]              ;; (g (.-f p)) → the field's interned offset
                          (if (< foff 0) nil (w9e-wu-map-obj 2 gname foff nil nil))))
                      nil)))))))))))

(defn w9e-wu-map [node]
  (if (not (= (ir-interop-kind node) 0))                        ;; method call only
    nil
    (if (not (w7i-method-is? node "map"))
      nil
      (let [a (-ir-args node)]
        (if (not (if (w9e-none? a) false (= (ir-count a) 1)))
          nil
          (let [fn- (__vs-irNth a 0)
                ftk (__vs-w-type-key fn-)]
            (if (or (= ftk 0x4e53594d) (= ftk 0x4e4c4f43))
              (w9e-wu-map-bare-fn fn-)
              (if (not (= ftk 0x4e464e20))
                nil
                (let [pslot (w7i-sole-param-slot fn-)]
                  (if (nil? pslot)
                    nil
                    (let [nclosed (w9e-closed-count-or-neg fn-)]
                      (if (= nclosed 1)
                        (let [r (w9e-wu-map-self-rec fn- pslot)]
                          (if (nil? r) (w9e-wu-map-capturing fn- pslot) r))
                        (if (> nclosed 0)
                          (w9e-wu-map-capturing fn- pslot)
                          (w9e-wu-map-plain fn- pslot))))))))))))))

(defn uni-map-kind [node]
  (let [m (w9e-wu-map node)] (if (nil? m) -1 (-vnth m 0))))
(defn uni-map-g-off [node]
  (let [m (w9e-wu-map node)]
    (if (nil? m) -1 (let [g (-vnth m 1)] (if (nil? g) -1 (__vs-wasmInternStr g))))))
(defn uni-map-field-off [node]
  (let [m (w9e-wu-map node)]
    (if (nil? m) -1 (let [f (-vnth m 2)] (if (nil? f) -1 f)))))
;; gated on the record's slot being a number, as the JS row (`js-number?`); a
;; named-callee map reports 0 even though its selfSlot field is 0 anyway.
(defn uni-map-self-slot [node]
  (let [m (w9e-wu-map node)]
    (if (nil? m) 0 (let [sl (-vnth m 3)] (if (nil? sl) 0 sl)))))
(defn uni-map-cap [node]
  (let [m (w9e-wu-map node)] (if (nil? m) nil (-vnth m 4))))

;; ── E9-6 — self-call arity agreement: `self-call-arity-ok` (1 site) ──
;; WHAT IT WAS. jit_host.vs `w4SelfCallArityOkBridge` (:1950) + `-w4ArityWalk`
;; / `-w4ArityFields` / `-w4AritySeq`: every direct self-call (an IRCall whose
;; `fn` is the IRLocal at the fn's negative self slot) passes exactly the
;; declared param count; false on the first mismatch. No fn-boundary prune (an
;; inner closure's direct call to the OUTER self slot is still a self-call).
;; NATIVE. The same conjunction over the w7i ref tables (node refs, then seq
;; refs — a conjunction is order-independent). `pc` is -1 when params is nil,
;; as the JS row; the self slot is `w7i-self-slot` (= `-w4SelfSlot`).
(defn w9e-arity-walk [n s pc]
  (let [tk (__vs-w-type-key n)]
    (if (= tk 0)
      true
      (if (if (= tk 0x4e43414c) (w7i-self-local? (__vs-irGet n "fn") s) false)
        (let [a (__vs-irGet n "args")
              argc (if (w9e-none? a) 0 (ir-count a))]
          (if (not (= argc pc)) false (w9e-arity-fields n tk s pc)))
        (w9e-arity-fields n tk s pc)))))
(defn w9e-arity-fields [n tk s pc]
  (let [nr (w7i-node-refs tk)
        ok1 (loop [i 0]
              (if (>= i (-vcount nr))
                true
                (let [c (__vs-irGet n (-vnth nr i))]
                  (if (w9e-none? c)
                    (recur (inc i))
                    (if (w9e-arity-walk c s pc) (recur (inc i)) false)))))]
    (if (not ok1)
      false
      (let [sr (w7i-seq-refs tk)]
        (loop [i 0]
          (if (>= i (-vcount sr))
            true
            (let [c (__vs-irGet n (-vnth sr i))]
              (if (w9e-none? c)
                (recur (inc i))
                (let [k (ir-count c)
                      okk (loop [j 0]
                            (if (>= j k)
                              true
                              (if (w9e-arity-walk (__vs-irNth c j) s pc) (recur (inc j)) false)))]
                  (if okk (recur (inc i)) false))))))))))
(defn self-call-arity-ok [node]
  (let [s (w7i-self-slot node)]
    (if (nil? s)
      true
      (let [params (__vs-irGet node "params")
            pc (if (w9e-none? params) -1 (ir-count params))]
        (w9e-arity-walk (__vs-irGet node "body") s pc)))))

;; ── E9-7 — the wb (byte-writer) leaf recognizers: `wasm-buffer-body-native` (1)
;; and `wasm-buffer-f64-leaf` (1) ───────────────────────────────────────────────
;; WHAT THEY WERE. jit_host.vs `wWbBodyNativeBridge` (:3696) + `-wbnWalk`: a
;; tristate fold over the body — -1 a forbidden shape (the WB_FORBIDDEN types)
;; or a call that is neither a wb bridge nor a scalar intrinsic; 1 saw a wb
;; bridge call; 0 neutral — true iff the fold is 1. `wWbF64LeafBridge` (:3754)
;; + `-wbfPrefix` / `-wbfTail` / `-wbfBridgeCall`: an IRDo whose non-tail forms
;; are ALL well-typed wb-bridge calls and whose tail is a literal or a wb call,
;; at least one being `wasm-buffer-put-f64` with (i32-ok, the f64 param at slot 1).
;; NATIVE. The same folds over the w7i ref tables; the callee's bare name is the
;; tail of `__vs-w-symref-name` (= `-wbCalleeBare`), the three sets are `or`
;; chains (WB_BRIDGES / WB_INTRINSICS / WB_FORBIDDEN by type key).
(defn w9e-tri-or [a b]
  (if (< a 0) -1 (if (< b 0) -1 (if (or (= a 1) (= b 1)) 1 0))))
(defn w9e-wb-callee-bare [n]
  (let [nm (-wsrn (__vs-irGet n "fn"))]
    (if (= nm "") "" (w7i-tail-after-slash nm))))
(defn w9e-wb-bridge? [bare]
  (or (= bare "wasm-buffer-put-byte") (= bare "wasm-buffer-length") (= bare "wasm-buffer-patch-byte")))
(defn w9e-wb-intrinsic? [bare]
  (or (= bare "+") (= bare "-") (= bare "*") (= bare "/") (= bare "inc") (= bare "dec")
      (= bare "<") (= bare ">") (= bare "<=") (= bare ">=") (= bare "=") (= bare "not=")
      (= bare "not") (= bare "zero?") (= bare "pos?") (= bare "neg?")
      (= bare "bit-and") (= bare "bit-or") (= bare "bit-xor")
      (= bare "bit-shift-left") (= bare "bit-shift-right") (= bare "unsigned-bit-shift-right")))
(defn w9e-wb-forbidden? [tk]
  (or (= tk 0x4e564543) (= tk 0x4e4d4150) (= tk 0x4e534554)       ;; IRVector IRMap IRSet
      (= tk 0x4e494e54) (= tk 0x4e4e4557) (= tk 0x4e464e20)       ;; IRInterop IRNew IRFn
      (= tk 0x4e534221) (= tk 0x4e565246) (= tk 0x4e515420)       ;; IRSetBang IRVarRef IRQuote
      (= tk 0x4e544852) (= tk 0x4e545259) (= tk 0x4e434154)       ;; IRThrow IRTry IRCatch
      (= tk 0x4e415754) (= tk 0x4e4a5320)))                        ;; IRJsAwait IRJsStar
(defn w9e-wbn-walk [n]
  (let [tk (__vs-w-type-key n)]
    (if (= tk 0)
      0                                                            ;; a non-node contributes nothing
      (if (w9e-wb-forbidden? tk)
        -1
        (let [self (if (= tk 0x4e43414c)
                     (let [bare (w9e-wb-callee-bare n)]
                       (if (w9e-wb-bridge? bare) 1 (if (w9e-wb-intrinsic? bare) 0 -1)))
                     0)]
          (if (< self 0) -1 (w9e-wbn-fields n tk self)))))))
(defn w9e-wbn-fields [n tk acc0]
  (let [nr (w7i-node-refs tk)
        a1 (loop [i 0 acc acc0]
             (if (or (< acc 0) (>= i (-vcount nr)))
               acc
               (let [c (__vs-irGet n (-vnth nr i))]
                 (if (w9e-none? c)
                   (recur (inc i) acc)
                   (recur (inc i) (w9e-tri-or acc (w9e-wbn-walk c)))))))]
    (if (< a1 0)
      -1
      (let [sr (w7i-seq-refs tk)]
        (loop [i 0 acc a1]
          (if (or (< acc 0) (>= i (-vcount sr)))
            acc
            (let [c (__vs-irGet n (-vnth sr i))]
              (if (w9e-none? c)
                (recur (inc i) acc)
                (let [k (ir-count c)
                      a2 (loop [j 0 acc2 acc]
                           (if (or (< acc2 0) (>= j k))
                             acc2
                             (recur (inc j) (w9e-tri-or acc2 (w9e-wbn-walk (__vs-irNth c j))))))]
                  (recur (inc i) a2))))))))))
(defn wasm-buffer-body-native [body]
  (= (w9e-wbn-walk body) 1))

;; an i32-OK arg: an IRLocal, or an int / nil / true / false literal (kinds 0-3)
(defn w9e-wbf-arg-i32-ok? [a]
  (let [tk (__vs-w-type-key a)]
    (if (= tk 0)
      false
      (if (= tk 0x4e4c4f43)
        true
        (if (= tk 0x4e4c4954)
          (let [k (__vs-irGet a "kind")] (or (= k 0) (= k 1) (= k 2) (= k 3)))
          false)))))
(defn w9e-wbf-args-i32-ok? [args i argc]
  (if (>= i argc)
    true
    (if (w9e-wbf-arg-i32-ok? (__vs-irNth args i)) (w9e-wbf-args-i32-ok? args (inc i) argc) false)))
;; tristate: -1 not a well-typed wb-bridge call · 0 ok · 1 ok AND f64
(defn w9e-wbf-bridge-call [n]
  (if (not (= (__vs-w-type-key n) 0x4e43414c))
    -1
    (let [bare (w9e-wb-callee-bare n)
          args (__vs-irGet n "args")
          argc (if (w9e-none? args) 0 (ir-count args))]
      (if (w9e-wb-bridge? bare)
        (if (w9e-wbf-args-i32-ok? args 0 argc) 0 -1)
        (if (= bare "wasm-buffer-put-f64")
          (if (not (= argc 2))
            -1
            (if (not (w9e-wbf-arg-i32-ok? (__vs-irNth args 0)))
              -1
              (let [a1 (__vs-irNth args 1)]
                (if (not (= (__vs-w-type-key a1) 0x4e4c4f43))
                  -1
                  (if (= (__vs-irGet a1 "slot") 1) 1 -1)))))
          -1)))))
(defn w9e-wbf-tail [n]
  (if (= (__vs-w-type-key n) 0x4e4c4954) 0 (w9e-wbf-bridge-call n)))
(defn w9e-wbf-prefix [forms i k acc]
  (if (< acc 0)
    -1
    (if (>= i (- k 1))
      acc
      (w9e-wbf-prefix forms (inc i) k (w9e-tri-or acc (w9e-wbf-bridge-call (__vs-irNth forms i)))))))
(defn wasm-buffer-f64-leaf [body]
  (if (= (__vs-w-type-key body) 0x4e444f20)                       ;; IRDo
    (let [forms (__vs-irGet body "forms")
          k (if (w9e-none? forms) 0 (ir-count forms))]
      (if (= k 0)
        false
        (let [pre (w9e-wbf-prefix forms 0 k 0)]
          (if (< pre 0)
            false
            (= (w9e-tri-or pre (w9e-wbf-tail (__vs-irNth forms (- k 1)))) 1)))))
    (= (w9e-wbf-tail body) 1)))

;; ── E9-8 — the W2 recur-feed guard: `fn-recur-feed-unsafe` (1 site) ──
;; WHAT IT WAS. jit_host.vs `-wFnRecurFeedUnsafe` (:11455) + `-w2RecurScan` /
;; `-w2FeedUnsafe` / `-w2OpTail`: a wext fn-level recur is admitted only when
;; every recur FEED is integer-safe — `(inc l)` / `(dec l)` of a local, `(+ l
;; int)` / `(- l int)` / `(+ int l)` / `(- int l)`; `*` and `/` feed f64;
;; anything else that is not an arith call is a passthrough and safe. The scan
;; stops at IRLoop / IRFn (those own their recurs). A body read that threw made
;; the row answer true (unsafe); the flat reads here never throw.
;; NATIVE. Same predicate, same prune, first unsafe feed wins; the op is the
;; tail of `__vs-w-symref-name` (= `-w2OpTail`'s unintern + slice).
(defn w9e-w2-op-tail [n]
  (if (not (= (__vs-w-type-key n) 0x4e43414c))
    nil
    (let [f (__vs-irGet n "fn")]
      (if (w9e-none? f)
        nil
        (if (not (= (__vs-w-type-key f) 0x4e53594d))
          nil
          (let [s (-wsrn f)]
            (if (= s "") nil (w7i-tail-after-slash s))))))))
(defn w9e-w2-args-of [n]                                             ;; an IRRecur's (@+24) or an arith IRCall's (@+28) args: -ir-args
  (let [a (-ir-args n)] (if (w9e-none? a) nil a)))
(defn w9e-w2-local? [n] (= (__vs-w-type-key n) 0x4e4c4f43))
(defn w9e-w2-int-lit? [n]
  (if (= (__vs-w-type-key n) 0x4e4c4954) (= (__vs-irGet n "kind") 0) false))
(defn w9e-w2-feed-unsafe? [arg]
  (let [op (w9e-w2-op-tail arg)]
    (if (nil? op)
      false                                                        ;; not an arith call → safe
      (let [a (w9e-w2-args-of arg)
            ac (if (nil? a) -1 (ir-count a))]
        (if (or (= op "inc") (= op "dec"))
          (not (if (= ac 1) (w9e-w2-local? (__vs-irNth a 0)) false))
          (if (or (= op "+") (= op "-"))
            (if (not (= ac 2))
              true
              (let [a0 (__vs-irNth a 0)
                    a1 (__vs-irNth a 1)]
                (not (or (if (w9e-w2-local? a0) (w9e-w2-int-lit? a1) false)
                         (if (w9e-w2-int-lit? a0) (w9e-w2-local? a1) false)))))
            (if (or (= op "*") (= op "/"))
              true                                                 ;; mul/div → f64 → unsafe
              false)))))))                                         ;; other core op → not a counter feed
(defn w9e-w2-recur-scan [n]
  (let [tk (__vs-w-type-key n)]
    (if (= tk 0)
      false
      (if (= tk 0x4e524543)                                        ;; IRRecur — test its feeds
        (let [a (w9e-w2-args-of n)]
          (if (nil? a)
            false
            (let [k (ir-count a)]
              (loop [i 0]
                (if (>= i k)
                  false
                  (if (w9e-w2-feed-unsafe? (__vs-irNth a i)) true (recur (inc i))))))))
        (if (or (= tk 0x4e464e20) (= tk 0x4e4c5020))               ;; IRFn / IRLoop own their recurs
          false
          (let [nr (w7i-node-refs tk)
                hit (loop [i 0]
                      (if (>= i (-vcount nr))
                        false
                        (let [c (__vs-irGet n (-vnth nr i))]
                          (if (w9e-none? c)
                            (recur (inc i))
                            (if (w9e-w2-recur-scan c) true (recur (inc i)))))))]
            (if hit
              true
              (let [sr (w7i-seq-refs tk)]
                (loop [i 0]
                  (if (>= i (-vcount sr))
                    false
                    (let [c (__vs-irGet n (-vnth sr i))]
                      (if (w9e-none? c)
                        (recur (inc i))
                        (let [k (ir-count c)
                              h (loop [j 0]
                                  (if (>= j k)
                                    false
                                    (if (w9e-w2-recur-scan (__vs-irNth c j)) true (recur (inc j)))))]
                          (if h true (recur (inc i))))))))))))))))
(defn fn-recur-feed-unsafe [fn-node]
  (let [body (__vs-irGet fn-node "body")]
    (if (w9e-none? body) false (w9e-w2-recur-scan body))))

;; ── E9-9 — the whp (host-pred) call leaf: `whp-call-leaf` (2 sites) ──
;; WHAT IT WAS. jit_host.vs `wWhpCallLeafBridge` (:2611): the BARE callee name
;; of an IRCall whose head is a static IRSymRef, interned into the slab as a
;; STRING_LEAF, when it is a `__vs-*` bridge, a `vs-*` sibling, or one of the
;; three allowlisted core fns `not` / `str` / `nil?`; -1 otherwise.
;; NATIVE. Same name read (`__vs-w-symref-name` + tail), same allowlist, same
;; intern (`__vs-wasmInternStr`). `subs`-based prefix tests, no host string API.
(defn w9e-starts-with? [s p]
  (if (< (-vcount s) (-vcount p)) false (= (subs s 0 (-vcount p)) p)))
(defn whp-call-leaf [node]
  (let [f (__vs-irGet node "fn")]
    (if (not (= (__vs-w-type-key f) 0x4e53594d))
      -1
      (let [nm (-wsrn f)]
        (if (= nm "")
          -1
          (let [bare (w7i-tail-after-slash nm)]
            (if (or (w9e-starts-with? bare "__vs-") (w9e-starts-with? bare "vs-")
                    (= bare "not") (= bare "str") (= bare "nil?"))
              (__vs-wasmInternStr bare)
              -1)))))))
;; ---- end wave-9 lane E9 ----


;; ══ wave 9 Act 2, bug pass unit 6 (2026-09-19): -wbh-nilbool-slab, PORTED ══════
;; MEASURED at the carry-#15 landing (12:05–12:08 AM ET, the armed cut of 41d11c730): nine
;; of ten corpus files' emit rows trip at `vs.jit.runtime-abi/-wbh-nilbool-slab`
;; inside wext-module-for — the W6 decision "does the IRFn body have a nil/bool VALUE"
;; (a nil/true/false literal or a boolean-producing call), on which the fn frame imports
;; the canonical boxers r.bn/r.bb (funcidx 23/24) and shifts $entry 23 → 25. Its body was
;; jit_host.vs's w6BodyHasNilboolBridge / -w6nbWalk / -w6nbHit / -w6nbFields / -w6nbSeq
;; (deleted at the flip); this is that walk over the slab IR, membership-identical:
;;   • a HIT is an IRLiteral of kind 1/2/3 (emit-wat-literal's LIT_NULL / LIT_TRUE /
;;     LIT_FALSE), or an IRCall whose callee is a STATIC IRSymRef whose full name or its
;;     short name (after the last '/') is in W6_BOOL_OPS_SCAN — the 46-name set: the 43
;;     base names plus the three scan-read names; the scan-read flip (wArmFlips .sr)
;;     defaults ON (VS_SCANREAD_ARM unset), so the SCAN set is the production set and
;;     the only one carried here;
;;   • the walk descends every `ref` field of every type in ir_host.vs IR_TYPE_SHAPES, a
;;     seq-valued field element by element (one level, as -w6nbSeq did); an element or
;;     field value that is not a typed IR node (a let/loop/letfn binding entry, a param
;;     descriptor, a quoted form, a meta map, nil) answers false exactly as getTypeName →
;;     nil did on the JS leg — so a let INIT is NOT walked (its value is emitted typed,
;;     never canonical-boxed) and a body without a value-position nil/bool imports
;;     nothing (byte-identical frames — the fixed-point property this decision guards);
;;   • __vs-irGet is total (nil for a non-node or an absent field), ir-count /
;;     __vs-irNth are total over an IR list (0 / nil otherwise), __vs-w-type-key answers
;;     0 for a non-node, __vs-w-symref-name answers "" for a non-static callee — the walk
;;     needs no guard beyond the typekey dispatch.
;; The name set is a defn returning a literal (like wext-functypes), NOT a def: a
;; collection-valued def has no hostless framing. Consumers: runtime_abi.vs
;; wext-module-for (the frame's `nb`), through the cut's f1-alias of the bare name to
;; this member — the route param-count already takes from the same call site.
(defn w6-bool-op-names []
  ["=" "not=" "__vs-eqStrict" "<" ">" "<=" ">=" "zero?" "pos?" "neg?" "not" "nil?"
   "__vs-isNaN"   ;; 2026-09-25: its UNI arm boxes through boxbool-fi — unrecognized, the frame stayed unmarked and the member called the default 24 (reader.vs vs-number-finish, OOB on the pair link)
   "__vs-isSym" "__vs-qNilish" "__vs-isBoolean" "__vs-isString" "__vs-isStr" "__vs-qNotObject"
   "__vs-isList" "__vs-isVector" "__vs-isCons" "__vs-isLazySeq" "eof-sentinel?" "skip-sentinel?"
   "splice-marker?" "__vs-isKeyword" "__vs-isMap" "__vs-isObject" "__vs-isJsArray" "__vs-qIsArray"
   "__vs-isStringForm" "__vs-isBooleanForm" "__vs-isKeywordForm" "__vs-isRegExpForm" "__vs-isSymForm"
   "__vs-isSet" "__vs-isArray" "__vs-qIsKwOrSym" "__vs-witPrimHas" "__vs-isStringLit"
   "__vs-isGitPrefixNs" "__vs-isSpecialForm" "__vs-isRef"
   "__vs-nsDefsHas" "__vs-nsResolveAlias" "__vs-nsResolveRefer"])
;; The predicate tests the names in place — the SAME set as w6-bool-op-names above, kept in step by
;; hand — instead of building the list: w6nb-call-hit? asks twice per call node, and in a generation
;; the list is a kernel persistent vec whose 47 pushes each re-seal an 8,200-B leaf (MEASURED
;; 2026-09-26, 12 timed samples of the fix12 gen-2 compiling parse_l3b_recur_test.vs: 4 inside
;; w6-bool-op-names). A string compare per name allocates nothing.
(defn w6-bool-op-name? [nm]
  (cond (= nm "=") true (= nm "not=") true (= nm "__vs-eqStrict") true (= nm "<") true (= nm ">") true
        (= nm "<=") true (= nm ">=") true (= nm "zero?") true (= nm "pos?") true (= nm "neg?") true
        (= nm "not") true (= nm "nil?") true (= nm "__vs-isNaN") true (= nm "__vs-isSym") true
        (= nm "__vs-qNilish") true (= nm "__vs-isBoolean") true (= nm "__vs-isString") true
        (= nm "__vs-isStr") true (= nm "__vs-qNotObject") true (= nm "__vs-isList") true
        (= nm "__vs-isVector") true (= nm "__vs-isCons") true (= nm "__vs-isLazySeq") true
        (= nm "eof-sentinel?") true (= nm "skip-sentinel?") true (= nm "splice-marker?") true
        (= nm "__vs-isKeyword") true (= nm "__vs-isMap") true (= nm "__vs-isObject") true
        (= nm "__vs-isJsArray") true (= nm "__vs-qIsArray") true (= nm "__vs-isStringForm") true
        (= nm "__vs-isBooleanForm") true (= nm "__vs-isKeywordForm") true (= nm "__vs-isRegExpForm") true
        (= nm "__vs-isSymForm") true (= nm "__vs-isSet") true (= nm "__vs-isArray") true
        (= nm "__vs-qIsKwOrSym") true (= nm "__vs-witPrimHas") true (= nm "__vs-isStringLit") true
        (= nm "__vs-isGitPrefixNs") true (= nm "__vs-isSpecialForm") true (= nm "__vs-isRef") true
        (= nm "__vs-nsDefsHas") true (= nm "__vs-nsResolveAlias") true (= nm "__vs-nsResolveRefer") true
        :else false))
;; the IRCall arm of the hit: a STATIC IRSymRef callee whose full or short name is a bool op
(defn w6nb-call-hit? [node]
  (let [f (__vs-irGet node "fn")]
    (if (= (__vs-w-type-key f) 0x4e53594d)                       ;; IRSymRef
      (or (w6-bool-op-name? (__vs-w-symref-name f))              ;; the full ns-qualified name …
          (w6-bool-op-name? (-wcnm node)))                       ;; … or the short name after the last '/'
      false)))
(declare w6nb-walk)
;; a ref field's value: an IR list → its elements one level deep (each as a node); a single
;; node → itself; anything else (nil, a form, a binding entry) → false through w6nb-walk's :else
;; w6nb-seq is deliberately POLYMORPHIC: its callers hand it both a SEQ field
;; (bindings / body / args / items / keys / vals) and a SINGLE-NODE field (fn /
;; test / then / else / expr / target / val / init / form / template), and the
;; shape is "count it; no elements ⇒ walk it as one node". That needs a TOTAL
;; count. On the slab leg `ir-count` IS total — `-ir-slab-count` answers 0 for
;; a non-list — but its JS-leg `:else` arm is `(__vs-w-gap)`, so a field that is
;; neither nil nor a number ABORTS THE WHOLE EMIT instead of answering "not a
;; seq".
;;
;; MEASURED 2026-09-19 (bug pass unit 26): `ir/vs-emit-children` gap-throws ALONE
;; under the full funcEnv — bisected out of window 64:48, which died identically
;; in carry #21 and carry #22 — while Tier-1 frames all 112 ir members
;; ("framable-alone total: 112 (gap-alone: 0)"), so the gap appears only where a
;; sibling resolves to a direct call. VS_WASM_GAP_TRACE names the chain:
;; wic-cond-recog → -wbh-nilbool-slab → w6nb-walk → w6nb-seq →
;; ir-count → __vs-w-gap. Its body is
;; `(ir-refs-vec (__vs-arrMap arr (fn [a] (vs-emit-ir-inner a))))`, so the walk
;; reaches the IRCall's single-node `fn` field.
;;
;; The totality belongs HERE, not in `ir-count`, whose gap stays load-bearing
;; for the emit arms: this is the ONLY walker that infers seq-ness from a count.
;; Unit 8's w7i-* family (refs-slot? / val-ref? / contains? / has-coll?) splits
;; `w7i-node-refs` (single) from `w7i-seq-refs` (seq) by roster and counts only a
;; guaranteed seq. On the slab leg `w8j-number?` is true for every non-nil value
;; (unit 3), so that leg is byte-identical; nil already counted 0 and still does.
(defn w6nb-seq [c]
  (let [n (if (w8j-number? c) (ir-count c) 0)]
    (if (> n 0)
      (loop [i 0]
        (if (< i n)
          (if (w6nb-walk (__vs-irNth c i)) true (recur (inc i)))
          false))
      (w6nb-walk c))))
(defn w6nb-walk [n]
  (let [tn (__vs-w-type-key n)]
    (cond
      (= tn 0x4e4c4954) (let [k (ir-lit-kind n)] (or (= k 1) (= k 2) (= k 3)))   ;; IRLiteral: nil / true / false
      (= tn 0x4e43414c) (if (w6nb-call-hit? n)                                        ;; IRCall: a bool-op callee, else fn + args
                          true
                          (or (w6nb-seq (__vs-irGet n "fn")) (w6nb-seq (__vs-irGet n "args"))))
      (= tn 0x4e4c4554) (or (w6nb-seq (__vs-irGet n "bindings")) (w6nb-seq (__vs-irGet n "body")))        ;; IRLet
      (= tn 0x4e4c5020) (or (w6nb-seq (__vs-irGet n "bindings")) (w6nb-seq (__vs-irGet n "body")))        ;; IRLoop
      (= tn 0x4e494620) (or (w6nb-seq (__vs-irGet n "test")) (w6nb-seq (__vs-irGet n "then"))
                            (w6nb-seq (__vs-irGet n "else")))                                              ;; IRIf
      (= tn 0x4e444f20) (w6nb-seq (__vs-irGet n "forms"))                                                  ;; IRDo
      (= tn 0x4e524543) (w6nb-seq (-ir-args n))                                                   ;; IRRecur
      (= tn 0x4e564543) (w6nb-seq (__vs-irGet n "items"))                                                  ;; IRVector
      (= tn 0x4e534554) (w6nb-seq (__vs-irGet n "items"))                                                  ;; IRSet
      (= tn 0x4e4d4150) (or (w6nb-seq (__vs-irGet n "keys")) (w6nb-seq (__vs-irGet n "vals")))            ;; IRMap
      (= tn 0x4e494e54) (or (w6nb-seq (__vs-irGet n "target")) (w6nb-seq (-ir-args n)))          ;; IRInterop
      (= tn 0x4e4e4557) (w6nb-seq (__vs-irGet n "args"))                                                   ;; IRNew
      (= tn 0x4e534221) (or (w6nb-seq (__vs-irGet n "target")) (w6nb-seq (__vs-irGet n "val")))           ;; IRSetBang
      (= tn 0x4e464e20) (or (w6nb-seq (__vs-irGet n "params")) (w6nb-seq (__vs-irGet n "body"))
                            (w6nb-seq (__vs-irGet n "meta")))                                              ;; IRFn
      (= tn 0x4e444546) (or (w6nb-seq (__vs-irGet n "init")) (w6nb-seq (__vs-irGet n "meta")))            ;; IRDef
      (= tn 0x4e545259) (or (w6nb-seq (__vs-irGet n "body")) (w6nb-seq (__vs-irGet n "catches"))
                            (w6nb-seq (__vs-irGet n "finally")))                                           ;; IRTry
      (= tn 0x4e434154) (w6nb-seq (__vs-irGet n "body"))                                                   ;; IRCatch
      (= tn 0x4e544852) (w6nb-seq (__vs-irGet n "expr"))                                                   ;; IRThrow
      (= tn 0x4e415754) (w6nb-seq (__vs-irGet n "expr"))                                                   ;; IRJsAwait
      (= tn 0x4e515420) (w6nb-seq (__vs-irGet n "form"))                                                   ;; IRQuote (a quoted FORM answers false)
      (= tn 0x4e4a5320) (or (w6nb-seq (__vs-irGet n "template")) (w6nb-seq (__vs-irGet n "args")))        ;; IRJsStar
      (= tn 0x4e4c464e) (or (w6nb-seq (__vs-irGet n "bindings")) (w6nb-seq (__vs-irGet n "body")))        ;; IRLetfn
      :else false)))                                                                                       ;; IRSymRef / IRLocal / IRVarRef / IRNs / not a node
(defn -wbh-nilbool-slab [fn]
  (w6nb-walk (__vs-irGet fn "body")))


;; ══ wave 9 Act 2, bug pass unit 8 (2026-09-19): THE BODY RECOGNIZERS, PORTED ═══════════
;; MEASURED at the carry-#16 landing (the armed cut, 1:40–1:44 AM ET): the fixed-arity corpus
;; files and the finish-line program stop in wext at `vs.jit-wasm/body-has-scanread`
;; (wext-mark-scan-base), and the entry-closure census (scratchpad/u6-reach.log) names the
;; family behind it. On the JS leg these were jit_host.vs's `-wcsBody` walk (a callee-name
;; list per recognizer), `-wpcWalk` (a param-call) and `-wbcWalk` (a wide call) — WP-7 barred
;; a .vs port for "getTypeName-null divergence + live-flag reads"; on THIS leg a non-node's
;; typekey is 0 (the same false) and the three arm flips are constants (cn ON, un ON, sr ON —
;; VS_SCANREAD_ARM is a JS-process knob; no process here), so the bar is gone and the port is
;; the only leg. Each recognizer drives a CONDITIONAL import, so a body without the shape stays
;; byte-identical (the fixed-point property).
;;   • w8-walk descends every ref field of every type (the w6nb-walk skeleton) with the hit
;;     selected by an INTEGER mode (data, as -wuRecHit's `which`): 0 = the SHORT callee name
;;     (-wcnm, after the last '/') is in `names`; 1 = a param-call (the callee is NOT a static
;;     IRSymRef: an IRLocal with a NON-NEGATIVE slot — a fn-valued param/local; a negative slot
;;     is the self-ref — or any other node, a computed fn value); 2 = a big call (more than six
;;     args AND a static IRSymRef callee — argc ≥ 7 needs the wxc spread). An entry that is not
;;     a typed node answers false, as getTypeName → nil did; let inits are not walked.
;;   • the lists are defns returning literals (a collection-valued def has no hostless
;;     framing), extracted from jit_host.vs's Sets by the port script — membership-identical.
;;   • scanread-scratch-count: 9 when the body has a scan-read leaf, else 0
;;     (SCANREAD_SCRATCH: the MAP/SET byte-compare loop's working set).
;; The JS rows guarded the body read with a falsy test; __vs-irGet answers 0 for an absent body
;; and the walk answers false on 0 — the same outcome.
(defn w8-name-in? [nm names]
  (let [n (count names)]
    (loop [i 0]
      (if (< i n)
        (if (= nm (nth names i)) true (recur (inc i)))
        false))))
(defn w8-hit? [n mode names]
  (if (= mode 0)
    (w8-name-in? (-wcnm n) names)
    (let [f   (__vs-irGet n "fn")
          ftk (__vs-w-type-key f)]
      (if (= mode 1)
        (if (= ftk 0)
          false                                                  ;; no callee node → not a param-call
          (if (= ftk 0x4e53594d)
            false                                                ;; a static IRSymRef → a named call
            (if (= ftk 0x4e4c4f43)
              (>= (__vs-irGet f "slot") 0)                       ;; IRLocal: a fn-valued param/local; negative = the self-ref
              true)))                                            ;; any other node: a computed fn value
        (if (= mode 2)
          (if (> (ir-call-argc n) 6)                             ;; mode 2: a wide call …
            (= ftk 0x4e53594d)                                   ;; … with a static IRSymRef callee
            false)
          (let [argc (ir-call-argc n)]                           ;; mode 3 (U45′): a 7- or 8-arg static call that is not `str` (str folds)
            (if (or (= argc 7) (= argc 8))
              (if (= ftk 0x4e53594d) (not (= (-wcnm n) "str")) false)
              false)))))))
(declare w8-walk)
;; w8-seq carries the SAME count-polymorphism as w6nb-seq above — its `(w8-walk c
;; mode names)` fallback is the "no elements ⇒ walk it as one node" arm — so it
;; needs the same total count. Unit 8's family runs on the JS leg (its name read,
;; `-wcnm`, is leg-gated and takes the bridge there), so this one is LIVE, not
;; latent: `ir-count`'s JS-leg `:else` arm is `(__vs-w-gap)` and a single-node
;; field would abort the emit exactly as ir/vs-emit-children did. Same guard,
;; same byte-identical behaviour on the slab leg.
(defn w8-seq [c mode names]
  (let [n (if (w8j-number? c) (ir-count c) 0)]
    (if (> n 0)
      (loop [i 0]
        (if (< i n)
          (if (w8-walk (__vs-irNth c i) mode names) true (recur (inc i)))
          false))
      (w8-walk c mode names))))
(defn w8-walk [n mode names]
  (let [tn (__vs-w-type-key n)]
    (cond
      (= tn 0x4e43414c) (if (w8-hit? n mode names)                                                                   ;; IRCall: the hit, else fn + args
                          true
                          (or (w8-seq (__vs-irGet n "fn") mode names) (w8-seq (__vs-irGet n "args") mode names)))
      (= tn 0x4e4c4554) (or (w8-seq (__vs-irGet n "bindings") mode names) (w8-seq (__vs-irGet n "body") mode names))   ;; IRLet
      (= tn 0x4e4c5020) (or (w8-seq (__vs-irGet n "bindings") mode names) (w8-seq (__vs-irGet n "body") mode names))   ;; IRLoop
      (= tn 0x4e494620) (or (w8-seq (__vs-irGet n "test") mode names) (w8-seq (__vs-irGet n "then") mode names)
                            (w8-seq (__vs-irGet n "else") mode names))                                                    ;; IRIf
      (= tn 0x4e444f20) (w8-seq (__vs-irGet n "forms") mode names)                                                       ;; IRDo
      (= tn 0x4e524543) (w8-seq (-ir-args n) mode names)                                                        ;; IRRecur
      (= tn 0x4e564543) (w8-seq (__vs-irGet n "items") mode names)                                                       ;; IRVector
      (= tn 0x4e534554) (w8-seq (__vs-irGet n "items") mode names)                                                       ;; IRSet
      (= tn 0x4e4d4150) (or (w8-seq (__vs-irGet n "keys") mode names) (w8-seq (__vs-irGet n "vals") mode names))         ;; IRMap
      (= tn 0x4e494e54) (or (w8-seq (__vs-irGet n "target") mode names) (w8-seq (-ir-args n) mode names))       ;; IRInterop
      (= tn 0x4e4e4557) (w8-seq (__vs-irGet n "args") mode names)                                                        ;; IRNew
      (= tn 0x4e534221) (or (w8-seq (__vs-irGet n "target") mode names) (w8-seq (__vs-irGet n "val") mode names))        ;; IRSetBang
      (= tn 0x4e464e20) (or (w8-seq (__vs-irGet n "params") mode names) (w8-seq (__vs-irGet n "body") mode names)
                            (w8-seq (__vs-irGet n "meta") mode names))                                                    ;; IRFn
      (= tn 0x4e444546) (or (w8-seq (__vs-irGet n "init") mode names) (w8-seq (__vs-irGet n "meta") mode names))         ;; IRDef
      (= tn 0x4e545259) (or (w8-seq (__vs-irGet n "body") mode names) (w8-seq (__vs-irGet n "catches") mode names)
                            (w8-seq (__vs-irGet n "finally") mode names))                                                 ;; IRTry
      (= tn 0x4e434154) (w8-seq (__vs-irGet n "body") mode names)                                                        ;; IRCatch
      (= tn 0x4e544852) (w8-seq (__vs-irGet n "expr") mode names)                                                        ;; IRThrow
      (= tn 0x4e415754) (w8-seq (__vs-irGet n "expr") mode names)                                                        ;; IRJsAwait
      (= tn 0x4e515420) (w8-seq (__vs-irGet n "form") mode names)                                                        ;; IRQuote
      (= tn 0x4e4a5320) (or (w8-seq (__vs-irGet n "template") mode names) (w8-seq (__vs-irGet n "args") mode names))     ;; IRJsStar
      (= tn 0x4e4c464e) (or (w8-seq (__vs-irGet n "bindings") mode names) (w8-seq (__vs-irGet n "body") mode names))     ;; IRLetfn
      :else false)))                                                                                                      ;; IRSymRef / IRLocal / IRVarRef / IRNs / not a node
(defn w8-body [node mode names]
  (w8-walk (__vs-irGet node "body") mode names))
;; the nine callee-name lists (jit_host.vs, in this order: SCANREAD · OBJMODEL_ARM · CORENAME ·
;; FORMREAD · UNINTERN · SYMSLICE · ANODE_CTOR · READER_CTOR · STR_READER)
(defn w8-scanread-callees []
  ["__vs-nsDefsHas" "__vs-nsResolveAlias" "__vs-nsResolveRefer" "__vs-conjSlabArm"])
(defn w8-objmodel-arm-callees []
  ["__vs-hmHasArm" "__vs-hmGetArm" "__vs-vecNthArm" "__vs-vecGetArm" "__vs-vecCount" "__vs-hmCount"
   "__vs-conjSlabArm"])
(defn w8-corename-callees []
  ["__vs-coreName" "__vs-j3CoreName" "__vs-isCoreId" "__vs-j3IsCoreId"])
(defn w8-formread-callees []
  ["__vs-formCount" "__vs-jsLen" "__vs-len" "__vs-alen" "__vs-formNth" "__vs-jsNth"
   "__vs-nth" "__vs-isObject" "__vs-isJsArray" "__vs-qIsArray" "__vs-isArray"])
(defn w8-unintern-callees []
  ["__vs-unintern" "__vs-j6Unintern"])
(defn w8-symslice-callees []
  ["__vs-symName" "__vs-symNs" "__vs-kwName"])
(defn w8-anode-ctor-callees []
  ["__vs-mkIf" "__vs-mkSetBang" "__vs-mkLiteralNode" "__vs-mkInteropProp" "__vs-nodeJsVar" "__vs-nodeVar"
   "__vs-mkVarRef" "__vs-nodeLocal" "__vs-mkDo" "__vs-mkThrow" "__vs-mkJsAwait" "__vs-mkQuoteNode"
   "__vs-mkCatch" "__vs-mkRecur" "__vs-nodeVector" "__vs-nodeSet" "__vs-mkCall" "__vs-mkInterop"
   "__vs-nodeMap" "__vs-mkNew" "__vs-mkDef" "__vs-mkBinding" "__vs-mkParam" "__vs-mkParamRest"
   "__vs-mkSlotName" "__vs-mkFnNode" "__vs-mkLet" "__vs-mkLoop" "__vs-mkFnMulti" "__vs-mkFnArity"
   "__vs-mkLetfn" "__vs-irThrowCreate" "__vs-irJsAwaitCreate" "__vs-irDoCreate" "__vs-irRecurCreate" "__vs-irVectorCreate"
   "__vs-irSetCreate" "__vs-irLocalCreate" "__vs-irSymRefCreate" "__vs-irVarRefCreate" "__vs-irIfCreate" "__vs-irSetBangCreate"
   "__vs-irCallCreate" "__vs-irMapCreate" "__vs-irLetCreate" "__vs-irLetfnCreate" "__vs-irJsStarCreate" "__vs-irNsCreate"
   "__vs-irNewCreate" "__vs-irInteropCreate" "__vs-irDefCreate" "__vs-irTryCreate" "__vs-irLoopCreate" "__vs-irCatchCreate" "__vs-mkTry"
   "__vs-mkJsStar" "__vs-nodeInteropProp" "__vs-nodeInteropMethod"])
(defn w8-reader-ctor-callees []
  ["__vs-keyword" "__vs-wrapSym" "__vs-wrapDerefAwait"])
(defn w8-strop-callees []
  ["__vs-substr" "__vs-strStartsWith" "__vs-j6StartsWith" "__vs-mungeMethod" "__vs-strConcat3" "__vs-strSlice"
   "__vs-strEndsWith" "__vs-strIncludes" "__vs-jsonStringify" "__vs-j6Json"])
(defn body-has-scanread [node] (w8-body node 0 (w8-scanread-callees)))          ;; sr flip ON
(defn scanread-scratch-count [node] (if (body-has-scanread node) 9 0))    ;; SCANREAD_SCRATCH
(defn __vs-w-body-has-objmodel-arm [node] (w8-body node 0 (w8-objmodel-arm-callees)))
(defn __vs-w-body-has-corename [node] (w8-body node 0 (w8-corename-callees)))          ;; cn flip ON
(defn __vs-w-body-has-formread [node] (w8-body node 0 (w8-formread-callees)))
(defn __vs-w-body-has-unintern [node] (w8-body node 0 (w8-unintern-callees)))          ;; un flip ON
(defn __vs-w-body-has-symslice [node] (w8-body node 0 (w8-symslice-callees)))
(defn __vs-w-body-has-anode-ctor [node] (w8-body node 0 (w8-anode-ctor-callees)))
(defn __vs-w-body-has-reader-ctor [node] (w8-body node 0 (w8-reader-ctor-callees)))
(defn __vs-w-body-has-strop [node] (w8-body node 0 (w8-strop-callees)))
(defn __vs-w-body-has-paramcall [node] (w8-body node 1 []))
(defn __vs-w-body-has-big-call [node] (w8-body node 2 []))
(defn body-has-call78 [node] (w8-body node 3 []))   ;; U45′: the wuni w7? flag — a 7/8-arg static named call (not str)

;; ── unit 9 (2026-09-19): the five wuni body recognizers ported to .vs ──────────────────────────
;; The conditional-import decision of wext-module-for / wmulti-module-for (runtime_abi.vs:1468-1471,
;; :1891-1894, :2703-2706) asks `__vs-w-body-has-{mapcap,reduce,mcn,predcall,arrmap}`. Their cores
;; (`_wuMap` / `_wuReduce` / `_wuMcN` / `_wuPredcall` / `_wuArrMap`, jit_host.vs J2d-3c, deleted at
;; the flip) returned a result object or null; the recognizers only ask "is there one" (mapcap: a
;; map of kind 3), so the port carries each core as its BOOLEAN — the map core as its KIND, -1 when
;; the interop is not a recognized map. The projection rows the uni-call EMIT arms read
;; (`__vs-wu-map-*` … `__vs-wu-arrmap-*`) are NOT this unit: they land when the terminal names one
;; of them as the next stop.
;;
;; Ported value-for-value from the pre-flip cores (jit_host.vs:2930-3560 at 9dfebcfc1^):
;;  · `-refsSlot`        → w7i-refs-slot? (already a member — walk 1 above, the same walk)
;;  · `-isPureCap`       → w9-pure-cap?  (a NON-node → true: the pre-flip's own default, kept)
;;  · `-wuMethod`        → w9-interop-method ('' when nameId does not resolve)
;;  · `-wuField`         → -u5-strip-dot (the identical '.-' / '.' strip; the recognizers only
;;                         need "the name resolves", so the strip itself is not called here)
;;  · `-wuSoleParamSlot` → w9-sole-param-slot (-1 for "not a single-param fn" instead of nil)
;;  · `-wuScanArgs`      → w9-scan-args (elemPos or -1; the caps array is not built — nothing in
;;                         this unit reads it; the projections that do rebuild it positionally)
;;  · nclosed            → closed-count (0 for "no meta / no closedOver"; the pre-flip's
;;                         -1 and 0 both took the plain-closure arm, so the collapse is value-identical)
;;  · the walk           → a hit at an IRInterop (which 0 mapcap · 1 reduce · 2 mcn) or an IRCall
;;                         (3 predcall · 4 arrmap); otherwise every ref field of the node through the
;;                         w7i-node-refs / w7i-seq-refs tables — the `-wuRecWalk` skeleton.
;; Typekeys: IRInterop 0x4e494e54 · IRCall 0x4e43414c · IRFn 0x4e464e20 · IRLocal 0x4e4c4f43 ·
;; IRSymRef 0x4e53594d · IRLiteral 0x4e4c4954 · IRVarRef 0x4e565246 ('NVRF' — the emitter's own table, jit_wasm.vs:12396; an earlier draft wrote 0x4e564152, the reader's NVAR tag, corrected 3:31 AM ET).
(defn w9-interop-method [n]                       ;; the interop METHOD name, leading '.' stripped; '' when absent
  (let [s (-u5-strget (__vs-irGet n "nameId"))]
    (if (nil? s)
      ""
      (if (= s "")
        ""
        (if (= (subs s 0 1) ".") (subs s 1) s)))))
(defn w9-el? [n s]                                ;; is `n` the element local — an IRLocal at the lambda's param slot?
  (if (= (__vs-w-type-key n) 0x4e4c4f43) (= (__vs-irGet n "slot") s) false))
(defn w9-pure-cap? [n]                            ;; a PURE capture expr: local / literal / var-ref / a property-GET chain over such
  (let [tk (__vs-w-type-key n)]
    (cond
      (= tk 0)          true                      ;; not a node → true (the pre-flip's default, kept)
      (= tk 0x4e4c4f43) true                      ;; IRLocal
      (= tk 0x4e4c4954) true                      ;; IRLiteral
      (= tk 0x4e565246) true                      ;; IRVarRef ('NVRF')
      (= tk 0x4e494e54) (if (= (__vs-irGet n "kind") 1)          ;; IRInterop: a property GET …
                          (w9-pure-cap? (__vs-irGet n "target"))  ;; … over a pure target
                          false)
      :else false)))
(defn w9-sole-param-slot [f]                      ;; the single-param IRFn shape every core opens with: its slot, -1 otherwise
  (let [ps (__vs-irGet f "params")]
    (if (= (ir-count ps) 1) (__vs-irGet (__vs-irNth ps 0) "slot") -1)))
(defn w9-scan-args [ba k i pslot elem-pos]        ;; exactly ONE arg is the element, every other is element-independent AND pure → elemPos, else -1
  (if (>= i k)
    elem-pos
    (let [ai (__vs-irNth ba i)]
      (if (w9-el? ai pslot)
        (if (>= elem-pos 0)
          -1                                      ;; a second element arg → reject
          (w9-scan-args ba k (inc i) pslot i))
        (if (w7i-refs-slot? ai pslot)
          -1                                      ;; an element-DEPENDENT capture → reject
          (if (w9-pure-cap? ai)
            (w9-scan-args ba k (inc i) pslot elem-pos)
            -1))))))                              ;; an impure capture → reject
;; ── the .map core: kind 1 (g p) / a bare fn value / the self-recursive map · 2 (g (.-f p)) · 3 (g el CAP) ──
(defn w9-map-selfrec? [f pslot]                   ;; (.map arr (fn [p] (SELF p))) — the callee a NEGATIVE-slot local, the sole arg the element
  (let [body (__vs-irGet f "body")]
    (if (= (__vs-w-type-key body) 0x4e43414c)
      (let [g (__vs-irGet body "fn")]
        (if (= (__vs-w-type-key g) 0x4e4c4f43)
          (if (< (__vs-irGet g "slot") 0)
            (let [ba (__vs-irGet body "args")]
              (if (= (ir-count ba) 1) (w9-el? (__vs-irNth ba 0) pslot) false))
            false)
          false))
      false)))
(defn w9-map-capturing? [f pslot]                 ;; (.map arr (fn [el] (g el CAP))) — g a named symref, arg 0 the element, CAP element-independent and pure
  (let [body (__vs-irGet f "body")]
    (if (= (__vs-w-type-key body) 0x4e43414c)
      (let [g (__vs-irGet body "fn")]
        (if (= (__vs-w-type-key g) 0x4e53594d)
          (if (= (-wsrn g) "")
            false
            (let [ba (__vs-irGet body "args")]
              (if (= (ir-count ba) 2)
                (if (w9-el? (__vs-irNth ba 0) pslot)
                  (let [cap (__vs-irNth ba 1)]
                    (if (w7i-refs-slot? cap pslot) false (w9-pure-cap? cap)))
                  false)
                false)))
          false))
      false)))
(defn w9-map-plain-kind [f pslot]                 ;; (g p) → 1 · (g (.-f p)) → 2 · else -1
  (let [body (__vs-irGet f "body")]
    (if (= (__vs-w-type-key body) 0x4e43414c)
      (let [g (__vs-irGet body "fn")]
        (if (= (__vs-w-type-key g) 0x4e53594d)
          (if (= (-wsrn g) "")
            -1
            (let [ba (__vs-irGet body "args")]
              (if (= (ir-count ba) 1)
                (let [b (__vs-irNth ba 0)]
                  (if (w9-el? b pslot)
                    1
                    (if (= (__vs-w-type-key b) 0x4e494e54)
                      (if (= (__vs-irGet b "kind") 1)                     ;; a property GET …
                        (if (w9-el? (__vs-irGet b "target") pslot)       ;; … on the element …
                          (if (nil? (-u5-strget (__vs-irGet b "nameId"))) -1 2)   ;; … with a resolving field name
                          -1)
                        -1)
                      -1)))
                -1)))
          -1))
      -1)))
(defn w9-map-kind [node]                          ;; the `.map` recognizer: its kind, -1 when the interop is not a recognized map
  (if (= (__vs-irGet node "kind") 0)              ;; a method call only
    (if (= (w9-interop-method node) "map")
      (let [a (-ir-args node)]
        (if (= (ir-count a) 1)
          (let [f  (__vs-irNth a 0)
                tk (__vs-w-type-key f)]
            (cond
              (= tk 0x4e53594d) (if (= (-wsrn f) "") -1 1)              ;; a bare sibling / self-name fn VALUE
              (= tk 0x4e4c4f43) (if (< (__vs-irGet f "slot") 0) 1 -1)  ;; a bare NEGATIVE-slot self value
              (= tk 0x4e464e20)
              (let [pslot (w9-sole-param-slot f)]
                (if (< pslot 0)
                  -1
                  (let [nclosed (closed-count f)]
                    (if (= nclosed 1)
                      (if (w9-map-selfrec? f pslot) 1 (if (w9-map-capturing? f pslot) 3 -1))
                      (if (> nclosed 0)
                        (if (w9-map-capturing? f pslot) 3 -1)           ;; capturing, not kind-3 → gap
                        (w9-map-plain-kind f pslot))))))
              :else -1))
          -1))
      -1)
    -1))
;; ── the .reduce core: (.reduce arr (fn [acc el] (reducer acc (pre el))) init) — reducer a named sibling, pre named OR the self-slot ──
(defn w9-reduce? [node]
  (if (= (__vs-irGet node "kind") 0)
    (if (= (w9-interop-method node) "reduce")
      (let [a (-ir-args node)]
        (if (= (ir-count a) 2)
          (let [f (__vs-irNth a 0)]
            (if (= (__vs-w-type-key f) 0x4e464e20)
              (let [ps (__vs-irGet f "params")]
                (if (= (ir-count ps) 2)
                  (let [acc-slot (__vs-irGet (__vs-irNth ps 0) "slot")
                        el-slot  (__vs-irGet (__vs-irNth ps 1) "slot")
                        body     (__vs-irGet f "body")]
                    (if (= (__vs-w-type-key body) 0x4e43414c)
                      (let [rfn (__vs-irGet body "fn")]
                        (if (= (__vs-w-type-key rfn) 0x4e53594d)
                          (if (= (-wsrn rfn) "")
                            false
                            (let [ba (__vs-irGet body "args")]
                              (if (= (ir-count ba) 2)
                                (if (w9-el? (__vs-irNth ba 0) acc-slot)
                                  (let [a1 (__vs-irNth ba 1)]
                                    (if (= (__vs-w-type-key a1) 0x4e43414c)
                                      (let [pfn (__vs-irGet a1 "fn")
                                            pba (__vs-irGet a1 "args")]
                                        (if (= (ir-count pba) 1)
                                          (if (w9-el? (__vs-irNth pba 0) el-slot)
                                            (let [ptk (__vs-w-type-key pfn)]
                                              (cond
                                                (= ptk 0x4e53594d) (if (= (-wsrn pfn) "") false true)   ;; a named pre
                                                (= ptk 0x4e4c4f43) (< (__vs-irGet pfn "slot") 0)        ;; the self-slot pre (a self-recursive reduce)
                                                :else false))
                                            false)
                                          false))
                                      false))
                                  false)
                                false)))
                          false))
                      false))
                  false))
              false))
          false))
      false)
    false))
;; ── the mcN core: (.map arr (fn [el] (g a0 … el@pos … ak))) — a named g, exactly one element arg, the rest pure captures;
;;    k == 2 with elemPos == 0 is the kind-3 domain and is left to the map core ──
(defn w9-mcn? [node]
  (if (= (__vs-irGet node "kind") 0)
    (if (= (w9-interop-method node) "map")
      (let [a (-ir-args node)]
        (if (= (ir-count a) 1)
          (let [f (__vs-irNth a 0)]
            (if (= (__vs-w-type-key f) 0x4e464e20)
              (let [pslot (w9-sole-param-slot f)]
                (if (< pslot 0)
                  false
                  (let [body (__vs-irGet f "body")]
                    (if (= (__vs-w-type-key body) 0x4e43414c)
                      (let [g (__vs-irGet body "fn")]
                        (if (= (__vs-w-type-key g) 0x4e53594d)
                          (if (= (-wsrn g) "")
                            false
                            (let [ba (__vs-irGet body "args")
                                  k  (ir-count ba)]
                              (if (< k 2)
                                false
                                (let [elem-pos (w9-scan-args ba k 0 pslot -1)]
                                  (if (< elem-pos 0)
                                    false
                                    (if (= k 2) (if (= elem-pos 0) false true) true))))))
                          false))
                      false))))
              false))
          false))
      false)
    false))
;; ── the predcall core: (g arr (fn [el] (= (.-field el) CAP))) — the predicate closure is built by NAME at emit ──
(defn w9-predcall? [node]                         ;; node is an IRCall (the walker's arm)
  (let [g (__vs-irGet node "fn")]
    (if (= (__vs-w-type-key g) 0x4e53594d)
      (let [args (__vs-irGet node "args")]
        (if (= (ir-count args) 2)
          (let [pred (__vs-irNth args 1)]
            (if (= (__vs-w-type-key pred) 0x4e464e20)
              (let [pslot (w9-sole-param-slot pred)]
                (if (< pslot 0)
                  false
                  (let [body (__vs-irGet pred "body")]
                    (if (= (__vs-w-type-key body) 0x4e43414c)
                      (let [bfn (__vs-irGet body "fn")]
                        (if (= (__vs-w-type-key bfn) 0x4e53594d)
                          (if (= (-wsrn bfn) "=")
                            (let [bargs (__vs-irGet body "args")]
                              (if (= (ir-count bargs) 2)
                                (let [lhs (__vs-irNth bargs 0)
                                      cap (__vs-irNth bargs 1)]
                                  (if (= (__vs-w-type-key lhs) 0x4e494e54)
                                    (if (= (__vs-irGet lhs "kind") 1)                     ;; a property GET …
                                      (if (w9-el? (__vs-irGet lhs "target") pslot)       ;; … on the element …
                                        (if (nil? (-u5-strget (__vs-irGet lhs "nameId")))  ;; … with a resolving field name
                                          false
                                          (if (w7i-refs-slot? cap pslot) false (w9-pure-cap? cap)))
                                        false)
                                      false)
                                    false))
                                false))
                            false)
                          false))
                      false))))
              false))
          false))
      false)))
;; ── the arrmap core: (__vs-arrMap arr (fn [el] (SELF/g … el … caps))) — the callee a NEGATIVE self-slot local or a named symref ──
(defn w9-arrmap? [node]                           ;; node is an IRCall (the walker's arm)
  (let [g (__vs-irGet node "fn")]
    (if (= (__vs-w-type-key g) 0x4e53594d)
      (let [cn (-wsrn g)]
        (if (= cn "")
          false
          (if (= (w7i-tail-after-slash cn) "__vs-arrMap")
            (let [args (__vs-irGet node "args")]
              (if (= (ir-count args) 2)
                (let [lam (__vs-irNth args 1)]
                  (if (= (__vs-w-type-key lam) 0x4e464e20)
                    (let [pslot (w9-sole-param-slot lam)]
                      (if (< pslot 0)
                        false
                        (let [body (__vs-irGet lam "body")]
                          (if (= (__vs-w-type-key body) 0x4e43414c)
                            (let [cfn (__vs-irGet body "fn")
                                  ctk (__vs-w-type-key cfn)
                                  ok  (cond
                                        (= ctk 0x4e4c4f43) (< (__vs-irGet cfn "slot") 0)       ;; the self-slot
                                        (= ctk 0x4e53594d) (if (= (-wsrn cfn) "") false true)  ;; a named g
                                        :else false)]
                              (if ok
                                (let [ba (__vs-irGet body "args")
                                      k  (ir-count ba)]
                                  (if (< k 1)
                                    false
                                    (>= (w9-scan-args ba k 0 pslot -1) 0)))
                                false))
                            false))))
                    false))
                false))
            false)))
      false)))
;; ── the walk ──
(defn w9-hit? [n tk which]
  (if (< which 3)
    (if (= tk 0x4e494e54)
      (cond
        (= which 0) (= (w9-map-kind n) 3)
        (= which 1) (w9-reduce? n)
        :else       (w9-mcn? n))
      false)
    (if (= tk 0x4e43414c)
      (if (= which 3) (w9-predcall? n) (w9-arrmap? n))
      false)))
(declare w9-walk)
(defn w9-walk-seq [c which]
  (let [k (ir-count c)]
    (loop [j 0]
      (if (>= j k)
        false
        (if (w9-walk (__vs-irNth c j) which) true (recur (inc j)))))))
(defn w9-walk [n which]
  (let [tk (__vs-w-type-key n)]
    (if (= tk 0)
      false
      (if (w9-hit? n tk which)
        true
        (let [nr  (w7i-node-refs tk)
              hit (loop [i 0]
                    (if (>= i (count nr))
                      false
                      (let [c (__vs-irGet n (nth nr i))]
                        (if (nil? c)
                          (recur (inc i))
                          (if (w9-walk c which) true (recur (inc i)))))))]
          (if hit
            true
            (let [sr (w7i-seq-refs tk)]
              (loop [i 0]
                (if (>= i (count sr))
                  false
                  (let [c (__vs-irGet n (nth sr i))]
                    (if (nil? c)
                      (recur (inc i))
                      (if (w9-walk-seq c which) true (recur (inc i))))))))))))))
(defn w9-body [node which]
  (w9-walk (__vs-irGet node "body") which))
(defn -wbh-mapcap-slab   [node] (w9-body node 0))
(defn -wbh-reduce-slab   [node] (w9-body node 1))
(defn -wbh-mcn-slab      [node] (w9-body node 2))
(defn -wbh-predcall-slab [node] (w9-body node 3))
(defn -wbh-arrmap-slab   [node] (w9-body node 4))

;; ── unit 10 (2026-09-19): __vs-w6-class-off ported to .vs — wasm_builder.vs's emit stop on the carry-#17
;; pair (land17-terminal.log 3:14:57–3:20:46 AM ET). The IRNew arm (w6-emit-new above) asks for the
;; interned offset of a GLOBAL host class name, -1 for every class shape outside the emittable subset
;; (a non-host-prefixed name, an unresolved id, a Heap* class) so the arm gaps. Ported value-for-value from
;; jit_host.vs `w6ClassOffBridge` (9dfebcfc1^:2700-2705) on the -w6noff / -wcoff pattern: the id is the
;; canonical leaf (-u5-strget), the intern is the emit-time interner those rows already use. `subs` past
;; the end answers the whole string, which is exactly what the two `.startsWith` tests answer there.
(defn -w6co-slab [node]
  (let [cn (-u5-strget (__vs-irGet node "classId"))]
    (if (nil? cn)
      -1
      (if (= (subs cn 0 3) "js/")
        (let [js (subs cn 3)]
          (if (= (subs js 0 4) "Heap") -1 (__vs-wasmInternStr js)))
        -1))))
;; unit 29 (2026-09-20): -u5-strget is slab-only (unit 27), so this row must not serve the JS leg under the
;; bridge's name; the JS bake keeps w6ClassOffBridge, the slab leg the port above.
(defn -w6co [node] (if (-slab-leg?) (-w6co-slab node) (__vs-w6-class-off node)))

;; ── unit 11 (2026-09-19): __vs-w-call-funcidx ported to .vs — the finish-line program's emit stop
;; on the raw-use-repaired cut (scratchpad/terminal-repaired.log). The callee's funcidx in the
;; frame's CLUSTER funcEnv (jit_host.vs wCallFuncidxBridge: `mb._funcEnv`, a host Map minted by the
;; JS-era cluster framers), -1 when the callee is not a sibling. Since unit 7 every def is framed
;; alone (def-module-for -> wext / wmulti / def_store), the WBUF carries no funcEnv slot and no
;; framer mints one, so on the slab leg the answer is -1 by construction: w5-emit-call's sibling
;; arm then takes its u.fN host-call path, which the f1 rows arm. Twin of the f1 arm $wcfx (the
;; p23 u.f2 GROUND row carries it into every cut until this member is in the pair).
(defn -wcfi-slab [mb node] -1)
;; The leg pick (unit 29, 2026-09-20): the row above used to carry the bridge's OWN name, and unit 27's
;; measured rule — a same-name .vs defn wins the $ns tail lookup on BOTH legs — made the JS bake's emitter
;; read -1 for every callee too, so every sibling call it emitted since carry #19 went through the u.fN
;; host arm instead of a direct `call` (the resume pair: callee names 1,986 → 3,079; w5-env-empty's one
;; callee u.f0, refused by the cut's E9 r6 anchor). The JS leg gets its bridge back (`__vs-` strips to
;; runtime.w_call_funcidx, jit_host.vs wCallFuncidxBridge); the slab leg keeps unit 11's -1.
(defn -wcfi [mb node] (if (-slab-leg?) (-wcfi-slab mb node) (__vs-w-call-funcidx mb node)))

;; ── unit 13 (wave 9 Act 2 bug pass, 2026-09-19): `expr-machine-type` NATIVE — the W27-7 numeric-type
;; read over the wasm_numtype.vs members already in the pair. The cut's f1 $w5mt answered -1
;; ("non-numeric", E9 r3 unit 2's safe invariant); w5-value-mt's IRLocal / IRLiteral arms map -1
;; to 0x7f, so every f64 let/loop local and every compare over a let-bound arithmetic result was
;; typed i32 by inference while emitted f64, and w5-coerce (produced 0x7c, target 0x7f — PEEKed at
;; the gap call, 05:31 AM ET, four probes) gapped: reader.vs vs-parse-radix, analyzer.vs vs-body,
;; six of the ten corpus files. Ported from jit_host.vs -w5ExprMt (9dfebcfc1^:11333) + w7ProjectRaw
;; (:3908-4053): project the IR node into wasm_numtype.vs's pure tree, build its env from the
;; slot/byte env-vec, infer, map the machine type to the byte. Keywords are real keywords here (the
;; JS leg spelled them as strings); a local's env key is its SLOT NUMBER (the JS leg's ":l<slot>"
;; string). No memo: the two consulting arms hand this a LEAF (an IRLocal / IRLiteral), so the
;; projection is O(1) there; the :else arm's subtree walk is the cost the JS leg paid before B13.
(declare w13-project)
(defn w13-call-key [node]
  (let [n (call-core-name node)]
    (cond (= n "+") :+ (= n "-") :- (= n "*") :* (= n "/") :divide
          (= n "<") :lt (= n ">") :gt (= n "<=") :le (= n ">=") :ge (= n "=") :eq
          (= n "inc") :inc (= n "dec") :dec
          (= n "bit-and") :bit-and (= n "bit-or") :bit-or (= n "bit-xor") :bit-xor
          (= n "bit-shift-left") :bit-shl (= n "bit-shift-right") :bit-shr
          (= n "unsigned-bit-shift-right") :bit-ushr
          :else :unknown-fn)))
(defn w13-project-args [node]                                       ;; U31: -vempty / -vconj / -v2, not [] / conj / [a b]
  (let [k (ir-call-argc node)]
    (loop [i 0 acc (-vempty)]
      (if (< i k) (recur (inc i) (-vconj acc (w13-project (call-arg node i)))) acc))))
(defn w13-project-binds [node]
  (let [k (nbinds node)]
    (loop [i 0 acc (-vempty)]
      (if (< i k)
        (recur (inc i) (-vconj acc (-v2 (ir-bind-slot node i) (w13-project (bind-init node i)))))
        acc))))
(defn w13-project [node]
  (let [tn (__vs-w-type-key node)]
    (cond
      (= tn 0x4e4c4954)                                              ;; IRLiteral
      (let [kind (ir-lit-kind node)]                              ;; U31: -vN builders, not vector literals
        (cond (= kind 0) (-v3 :literal :int (ir-lit-int node))
              (= kind 2) (-v3 :literal :bool true)
              (= kind 3) (-v3 :literal :bool false)
              (= kind 6) (-v3 :literal :float (lit-float node))
              :else (-v3 :literal :other nil)))
      (= tn 0x4e43414c) (-v3 :call (w13-call-key node) (w13-project-args node))                 ;; IRCall
      (= tn 0x4e494620) (-v4 :if (w13-project (ir-if-test node))
                                 (w13-project (ir-if-then node))
                                 (w13-project (ir-if-else node)))                           ;; IRIf
      (= tn 0x4e4c4554) (-v3 :let (w13-project-binds node) (w13-project (ir-body node)))   ;; IRLet
      (= tn 0x4e4c4f43) (-v2 :local-ref (ir-local-slot node))                             ;; IRLocal
      :else (-v1 :unknown))))
(defn w13-env-from-vec [env-vec]                                     ;; U31: an accumulator env (flat, U31's env-put shape)
  (let [n (if (nil? env-vec) 0 (-vcount env-vec))]
    (loop [i 0 e (-vempty)]
      (if (< (+ i 1) n)
        (recur (+ i 2) (-vconj (-vconj e (-vnth env-vec i))
                               (if (= (-vnth env-vec (+ i 1)) 0x7c) :float64 :int32)))
        e))))
(defn w13-expr-mt [node env-vec]
  ;; U40 (§5 Layer 1, 2026-09-20): the env-vec IS the inference env — on the slab leg an ACCB handle whose values are the
  ;; machine-type bytes wasm_numtype/env-type maps at the read (exactly w13-env-from-vec's mapping, without the O(env)
  ;; rebuild per query — the sampled hotspot of loop32 / eq64). A `[]` literal env (the expr-machine-type item [] sites) and
  ;; the JS leg keep the rebuild, so their behaviour is unchanged.
  (let [mt (vs.jit.wasm-numtype/machine-type
             (vs.jit.wasm-numtype/infer-type (w13-project node)
                                             (if (if (-slab-leg?) (-acc-handle? env-vec) false) env-vec (w13-env-from-vec env-vec))))]
    (cond (= mt :float64) 0x7c
          (= mt :int32)   0x7f
          :else           -1)))
