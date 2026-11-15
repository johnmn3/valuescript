;; runtime_abi.vs — Plan #27 wasmtime + import-surface lane (deck #9).
;;
;; STRATUM (CLAUDE.md rule 13): src/vs/jit/runtime_abi.vs — host-side lang-impl,
;; ns vs.jit.runtime-abi. The GAP-W1 resolution: it frames an IMPORT-BEARING
;; JIT module so a collection (W27-2) can call the kernel constructor exports
;; over the SHARED kernel slab memory. Sibling to wasm_builder.vs (the byte
;; substrate it composes) and jit_wasm.vs (the emit-wat-* body emitters it
;; frames). Loaded by jit.js _maybeWireVsJitWasm; harvested as
;; vs.jit.runtime-abi/coll-module-for and called by _emitWasmModuleBytes when
;; the root IR node is a collection (IRVector / IRMap / IRSet).
;;
;; ── THE CANONICAL COLLECTION ABI (import order ⇔ funcidx; MUST match the
;;    emit-wat-* body emitters' wasm-buffer-call indices in jit_wasm.vs REGION collections AND
;;    the importObject field names in jit.js _wasmImportObject) ──
;;
;;   funcidx 0  k.vc  vec_create     ()        → i32      (type T0)
;;   funcidx 1  k.vj  vec_conj_off   (i32,i32) → i32      (type T1)
;;   funcidx 2  k.hc  hm_create      ()        → i32      (type T0)
;;   funcidx 3  k.ha  hm_assoc_off   (i32,i32,i32) → i32  (type T2)
;;   funcidx 4  r.bi  runtime_box_i32 (i32)    → i32      (type T3)
;;   funcidx 5  r.bf  runtime_box_f64 (f64)    → i32      (type T4)
;;   funcidx 6  r.bk  runtime_box_key_i32 (i32) → i32     (type T3)  [slice-strings]
;;   funcidx 7  r.ks  runtime_box_key_str (i32) → i32     (type T3)  [slice-strings]
;;   funcidx 8  $entry                ()       → i32      (type T0; AFTER imports)
;;   import "env"/"memory"  the shared kernel slab memory (1 32768 shared)
;;
;; slice-strings (Plan #27 vs-in-vs §10): box_key_i32 / box_key_str ride the
;; existing T3 (i32)→i32 functype (no new type). They mint the toKey
;; canonical STRING_LEAF key form (runtime.vs TIER slice-strings), so emit-wat-map/
;; -set build HAMT entries whose keys a knc decode finds — the verified
;; key-ABI demand. Both come from module "r" (runtime.wasm), like bi/bf.
;;
;; Every collection module declares the FULL superset of imports (vec + hm +
;; both boxers) so the funcidxs are deterministic regardless of which kind the
;; body uses; unused imports are harmless (the importObject always provides
;; them). Short field-names ("vc","vj",…) keep the import section < 128 B (the
;; builder's single-byte size cap).
;;
;; The body is emitted by (__vs-w-emit-node mb node) → emitNode's wasm branch →
;; emit-wat-vector/map/set (REGION collections), which leaves the collection ROOT offset
;; on the stack as the ()→i32 result; jit.js decodes it back to a value via the
;; knc materializer (the §4 slice-2 boundary; corrects the brief's
;; _decodeSerialAt claim — that path is scalar-only, collections ride knc).

(ns vs.jit.runtime-abi)

;; ── WP-0 (P25) spine node-accessors — this namespace's own copies of the
;; same-name shadow defns (unqualified call resolution is per-ns: an
;; unresolved name compiles to $.$ns["vs.jit.runtime-abi/<name>"], so each
;; consuming ns needs its own defn; the vs.jit-wasm copies serve only the
;; ns-qualified `(vs.jit-wasm/…)` refs). Bodies identical to jit_wasm.vs's
;; — see the WP-0 header comment there for the full mechanism. w-gap /
;; w-type-key / w-emit-node have NO defns anywhere: their kebab call sites
;; resolve through the $ns `__vs-`→bare strip to the rule-6 exact-body
;; mirrors (runtime.w_gap / runtime.w_type_key / runtime.w_emit_node).
(defn call-arg [node i] (vs.jit-wasm/__vs-irNth (vs.jit-wasm/__vs-irGet node "args") i))
(defn ir-call-argc [node] (let [a (vs.jit-wasm/__vs-irGet node "args")] (if (nil? a) 0 (vs.jit-wasm/ir-count a))))
(defn ir-body [node] (vs.jit-wasm/__vs-irGet node "body"))
(defn param-count [node] (let [p (vs.jit-wasm/__vs-irGet node "params")] (if (nil? p) 0 (vs.jit-wasm/ir-count p))))
(defn ir-if-test [node] (vs.jit-wasm/__vs-irGet node "test"))
(defn ir-if-then [node] (vs.jit-wasm/__vs-irGet node "then"))
(defn ir-if-else [node] (vs.jit-wasm/__vs-irGet node "else"))
(defn ir-lit-int [node] (vs.jit-wasm/__vs-irGet node "value"))
(defn ir-lit-kind [node] (vs.jit-wasm/__vs-irGet node "kind"))
(defn expr-machine-type [node env-vec] (vs.jit-wasm/expr-machine-type node env-vec))   ;; unit 13: the native read (jit_wasm.vs w13-expr-mt), not the __vs-w5ExprMt host bridge
(defn call-core-name [node] (__vs-w5CallName node))
;; WP-1 (P25): this file's unqualified call spellings of the WP-1 names.
;; NOTE the spellings are this file's OWN (census: `ir-local-slot`
;; here vs kebab `ir-local-slot` in jit_wasm.vs; `ir-let-body`
;; raw-underscore here) — same-name defns match each call site exactly.
;; callee-intern/callee-name/symref-intern/symref-short/closed-at/
;; call-funcidx have NO defns: kebab sites ride the `__vs-`→bare strip
;; to the WP-1 rule-6 exact-body mirrors in jit_host.js.
(defn ir-local-slot [node] (vs.jit-wasm/__vs-irGet node "slot"))
(defn nbinds [node] (let [b (vs.jit-wasm/__vs-irGet node "bindings")] (if (nil? b) 0 (bit-shift-right (vs.jit-wasm/ir-count b) 1))))
(defn ir-bind-slot [node i] (vs.jit-wasm/__vs-irGet (vs.jit-wasm/__vs-irNth (vs.jit-wasm/__vs-irGet node "bindings") (* 2 i)) "slot"))
(defn bind-init [node i] (vs.jit-wasm/__vs-irNth (vs.jit-wasm/__vs-irGet node "bindings") (+ (* 2 i) 1)))
(defn ir-let-body [node] (vs.jit-wasm/__vs-irGet node "body"))
;; WAVE 9 LANE E9 (E9-4): `_slotRemap` is a VS map now (jit_wasm.vs's
;; same-name `__vs-w-mb-*` writers); this copy read it as a JS Map (`.has` /
;; `.get`) while jit_wasm.vs read it as a dict — ONE rep, one read.
(defn windex [mb slot]
  (let [r (.-_slotRemap mb)]
    (if (and r (not (nil? (get r slot)))) (bit-or (get r slot) 0) slot)))

;; ── WP-2 (P25): the runtime_abi.vs consuming-ns copies. Same-name pure-.vs
;; shadow defns (node reads) + mb-scratch host-interop accessors (JS Map/Set
;; representation kept). Byte-faithful ports of the deleted jit_host.js
;; registrations; duplicated here because unqualified names resolve per-ns. ─────

;; T6 multi-arity: a params==null IRFn's BODY is the arities vector.
(defn arity-count [node]
  (let [b (vs.jit-wasm/__vs-irGet node "body")] (if (nil? b) 0 (vs.jit-wasm/ir-count b))))
(defn arity-nth [node i] (vs.jit-wasm/__vs-irNth (vs.jit-wasm/__vs-irGet node "body") i))

(defn ir-params-nil? [node] (nil? (vs.jit-wasm/__vs-irGet node "params")))
(defn ir-variadic? [node] (= 1 (vs.jit-wasm/__vs-irGet node "variadic")))
;; WP-2 (P25): w4_closed_count / w4_contains_recur / w4_body_has_coll are
;; rule-6 bare mirrors in jit_host.js (wire block); call sites resolve via $ns strip.
;; WP-2 (P25): the mb fn-env state (w_mb_fn_begin/set_remap/set_multi/
;; clear_multi/clear_remap/set_func_multimax/rebase_funcenv) are rule-6 bare
;; mirrors in jit_host.js (wire block) — (new js/Map) in .vs routes to a slab
;; map, not a native JS Map; the host-side JS bodies keep the native rep.

;; ── WP-5a (P25): funcidx marker SETTERS — this namespace's unqualified call
;; forms (the wuni/wic import builders). The WP-0 mb-scratch pattern: scalar
;; mb-resident state, access via host-interop `set!`; every setter writes
;; `idx | 0` and returns nil, byte-faithful to the deleted jit_host.js
;; registrations. The paired READERS (and the four ns-qualified-called
;; setters boolbox/boxfi/eq-frame/str-frame) are the vs.jit-wasm copies —
;; qualified `(vs.jit-wasm/…)` refs resolve there; pairs land atomically.
;; UNIT 36 (fix session, 2026-09-20): these 14 setters + mark-wb-frame were JS-only (`set!` on the host
;; WasmBuf field) — S1 framed them `gap-throw`, the roster excluded them, and every caller reached them BY NAME:
;; on the hostless cut a named trip (MEASURED: core.vs#119 vs-reduce → GAP(mark-wcall-fi), census v3), and
;; the mkclo/r1/mcn/pc marks the wuni frame needs were never written — w5-emit-typed's IRFn arm read mkclo-fi = -1.
;; Now the E9 r4 idiom of jit_wasm.vs (`uni-mark`): the slab leg writes the 'WBUF' slot the hgwb* readers
;; already serve (program-runtime.wat SHAPE TABLE), the JS leg lives in a -rah-* twin that dies with the leg.
(defn -rah-w6-mark-r1-fi [mb idx] (set! (.-_r1Fi mb) (bit-or idx 0)) nil)   ;; JS leg: the host WasmBuf field (dies with the leg)
(defn mark-r1-fi [mb idx] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 28 (bit-or idx 0)) (-rah-w6-mark-r1-fi mb idx)) nil)   ;; UNIT 36: 'WBUF' slot 28 _r1Fi
(defn -rah-w6-mark-mcn-fi [mb idx] (set! (.-_mcnFi mb) (bit-or idx 0)) nil)   ;; JS leg: the host WasmBuf field (dies with the leg)
(defn mark-mcn-fi [mb idx] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 21 (bit-or idx 0)) (-rah-w6-mark-mcn-fi mb idx)) nil)   ;; UNIT 36: 'WBUF' slot 21 _mcnFi
(defn -rah-w6-mark-pc-fi [mb idx] (set! (.-_pcFi mb) (bit-or idx 0)) nil)   ;; JS leg: the host WasmBuf field (dies with the leg)
(defn mark-pc-fi [mb idx] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 27 (bit-or idx 0)) (-rah-w6-mark-pc-fi mb idx)) nil)   ;; UNIT 36: 'WBUF' slot 27 _pcFi
(defn -rah-w-mark-mkclo-fi [mb base] (set! (.-_mkcloFi mb) (bit-or base 0)) nil)   ;; JS leg: the host WasmBuf field (dies with the leg)
(defn mark-mkclo-fi [mb base] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 22 (bit-or base 0)) (-rah-w-mark-mkclo-fi mb base)) nil)   ;; UNIT 36: 'WBUF' slot 22 _mkcloFi
(defn -rah-w-mark-wcall-fi [mb base] (set! (.-_wcallFi mb) (bit-or base 0)) nil)   ;; JS leg: the host WasmBuf field (dies with the leg)
(defn mark-wcall-fi [mb base] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 47 (bit-or base 0)) (-rah-w-mark-wcall-fi mb base)) nil)   ;; UNIT 36: 'WBUF' slot 47 _wcallFi
(defn -rah-w-mark-objmodel-arm-fi [mb idx] (set! (.-_objmodelArmFi mb) (bit-or idx 0)) nil)   ;; JS leg: the host WasmBuf field (dies with the leg)
(defn mark-objmodel-arm-fi [mb idx] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 26 (bit-or idx 0)) (-rah-w-mark-objmodel-arm-fi mb idx)) nil)   ;; UNIT 36: 'WBUF' slot 26 _objmodelArmFi
(defn -rah-w-mark-corename-fi [mb idx] (set! (.-_coreNameFi mb) (bit-or idx 0)) nil)   ;; JS leg: the host WasmBuf field (dies with the leg)
(defn mark-corename-fi [mb idx] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 11 (bit-or idx 0)) (-rah-w-mark-corename-fi mb idx)) nil)   ;; UNIT 36: 'WBUF' slot 11 _coreNameFi
(defn -rah-w-mark-slabform-fi [mb idx] (set! (.-_slabFormFi mb) (bit-or idx 0)) nil)   ;; JS leg: the host WasmBuf field (dies with the leg)
(defn mark-slabform-fi [mb idx] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 37 (bit-or idx 0)) (-rah-w-mark-slabform-fi mb idx)) nil)   ;; UNIT 36: 'WBUF' slot 37 _slabFormFi
(defn -rah-w-mark-unintern-fi [mb idx] (set! (.-_uninternFi mb) (bit-or idx 0)) nil)   ;; JS leg: the host WasmBuf field (dies with the leg)
(defn mark-unintern-fi [mb idx] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 44 (bit-or idx 0)) (-rah-w-mark-unintern-fi mb idx)) nil)   ;; UNIT 36: 'WBUF' slot 44 _uninternFi
(defn -rah-w-mark-symslice-fi [mb idx] (set! (.-_symsliceFi mb) (bit-or idx 0)) nil)   ;; JS leg: the host WasmBuf field (dies with the leg)
(defn mark-symslice-fi [mb idx] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 42 (bit-or idx 0)) (-rah-w-mark-symslice-fi mb idx)) nil)   ;; UNIT 36: 'WBUF' slot 42 _symsliceFi
(defn -rah-w-mark-anode-ctor-fi [mb idx] (set! (.-_anodeCtorFi mb) (bit-or idx 0)) nil)   ;; JS leg: the host WasmBuf field (dies with the leg)
(defn mark-anode-ctor-fi [mb idx] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 2 (bit-or idx 0)) (-rah-w-mark-anode-ctor-fi mb idx)) nil)   ;; UNIT 36: 'WBUF' slot 2 _anodeCtorFi
(defn -rah-w-mark-fn-ctor-fi [mb idx] (set! (.-_fnCtorFi mb) (bit-or idx 0)) nil)   ;; JS leg: the host WasmBuf field (dies with the leg)
(defn mark-fn-ctor-fi [mb idx] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 14 (bit-or idx 0)) (-rah-w-mark-fn-ctor-fi mb idx)) nil)   ;; UNIT 36: 'WBUF' slot 14 _fnCtorFi
(defn -rah-w-mark-reader-ctor-fi [mb idx] (set! (.-_readerCtorFi mb) (bit-or idx 0)) nil)   ;; JS leg: the host WasmBuf field (dies with the leg)
(defn mark-reader-ctor-fi [mb idx] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 30 (bit-or idx 0)) (-rah-w-mark-reader-ctor-fi mb idx)) nil)   ;; UNIT 36: 'WBUF' slot 30 _readerCtorFi
(defn -rah-w-mark-str-fi [mb idx] (set! (.-_strFi mb) (bit-or idx 0)) nil)   ;; JS leg: the host WasmBuf field (dies with the leg)
(defn mark-str-fi [mb idx] (if (.-_wbSlab mb) (__vs-frameSetSlotOff mb 40 (bit-or idx 0)) (-rah-w-mark-str-fi mb idx)) nil)   ;; UNIT 36: 'WBUF' slot 40 _strFi

;; ── WP-5b (P25) → wave 9 Act 2, lane E9 r5 (2026-09-15): this file USED to carry
;; its own unqualified copies of two WP-5b mb-scratch setters
;; (`set-def-store-funcidx` / `mark-numbox-scratch`, the WP-0
;; "duplicated per consuming ns" pattern), each a bare `set!` of a host field.
;; E9 r4 made the jit_wasm.vs setters branch on the mb's rep ('WBUF' slab record
;; on the hostless leg, host WasmBuf on the JS leg); these copies did not, so at
;; Act 2's bake `def-module-for` (:376) and the two numbox sites (:1898, :2757)
;; would have called an ABSENT member (a `set!` body never frames — E9 r4 measured
;; the class) and gapped the frames they open. The three sites now call the
;; vs.jit-wasm twins QUALIFIED, as every other WP-5b setter site in this file
;; already does; the copies are deleted (their JS-leg effect is the twins' host arm,
;; verbatim). Pinned by test/vs/def_framer_test.vs.
;; The five functypes, ()→i32 FIRST so func-section-one (typeidx 0) frames
;; $entry. params/results are byte-vectors (0x7f i32, 0x7c f64).
(defn coll-functypes []
  [[[]               [0x7f]]    ;; T0 ()→i32          vec_create / hm_create / $entry
   [[0x7f 0x7f]      [0x7f]]    ;; T1 (i32,i32)→i32   vec_conj_off
   [[0x7f 0x7f 0x7f] [0x7f]]    ;; T2 (i32,i32,i32)→i32  hm_assoc_off
   [[0x7f]           [0x7f]]    ;; T3 (i32)→i32       box_i32
   [[0x7c]           [0x7f]]])  ;; T4 (f64)→i32       box_f64

;; ASCII byte-vectors for the import module/field names (inlined — no bridge).
(defn ra-env []    [0x65 0x6e 0x76])                 ;; "env"
(defn ra-memory [] [0x6d 0x65 0x6d 0x6f 0x72 0x79])  ;; "memory"
(defn ra-k []      [0x6b])                           ;; "k"  kernel collection ops
(defn ra-r []      [0x72])                           ;; "r"  runtime.wasm boxers
(defn ra-vc []     [0x76 0x63])                      ;; "vc" vec_create
(defn ra-vj []     [0x76 0x6a])                      ;; "vj" vec_conj_off
(defn ra-hc []     [0x68 0x63])                      ;; "hc" hm_create
(defn ra-ha []     [0x68 0x61])                      ;; "ha" hm_assoc_off
(defn ra-bi []     [0x62 0x69])                      ;; "bi" box_i32
(defn ra-bf []     [0x62 0x66])                      ;; "bf" box_f64
(defn ra-bn []     [0x62 0x6e])                      ;; "bn" boxNil  (canonical NIL)   [W6]
(defn ra-bb []     [0x62 0x62])                      ;; "bb" boxBool (canonical BOOL)  [W6]
(defn ra-bk []     [0x62 0x6b])                      ;; "bk" box_key_i32  [slice-strings]
(defn ra-ks []     [0x6b 0x73])                      ;; "ks" box_key_str  [slice-strings]
;; Target-B B6: the fixed-arity ANODE ctors (k.ac1/ac2/ac3) — anodeCtor1/2/3 on
;; the kernel-native-coll substrate. acN(typeKey, slot0..slotN-1)→off. CONDITIONAL
;; (only when a body builds a first-slice ANODE via a __vs-mk*/__vs-node* bridge).
(defn ra-ac1 []    [0x61 0x63 0x31])                 ;; "ac1" anodeCtor1 (typeKey, a0)→off
(defn ra-ac2 []    [0x61 0x63 0x32])                 ;; "ac2" anodeCtor2 (typeKey, a0, a1)→off
(defn ra-ac3 []    [0x61 0x63 0x33])                 ;; "ac3" anodeCtor3 (typeKey, a0, a1, a2)→off
(defn ra-ac4 []    [0x61 0x63 0x34])                 ;; "ac4" anodeCtor4 (typeKey, a0, a1, a2, a3)→off  [B6-U5b catch; functype 6 = (i32^5)→i32]
(defn ra-ac5 []    [0x61 0x63 0x35])                 ;; "ac5" anodeCtor5 (typeKey, a0..a4)→off  [B6-U6f def; functype 7 = (i32^6)→i32]
(defn ra-amc []    [0x61 0x6d 0x63])                 ;; "amc" anodeMetaCreate (metaHandle)→formMapOff  [B6-U6f def meta slot; functype 1 = (i32)→i32]
;; #30 B2/B6 fn-node ctors — the ANODE_FN family (mkFnNode/mkFnArity/mkFnMulti). typeKey IMPLICIT
;; (always ANODE_FN) so each reuses an EXISTING wuni functype by arg count: fnn 2-arg = type 3,
;; fnm 3-arg = type 4, fna 4-arg = type 5. Imported in a SEPARATE trailing fnc block (after r.un),
;; gated on ac? (a fn-ctor body is an anode-ctor body), so the ac?-block funcidx accounting is
;; UNTOUCHED — only the $entry funcidx (export-func-at / kfi) grows by 3 when ac?.
(defn ra-fnn []    [0x66 0x6e 0x6e])                 ;; "fnn" anodeFnNodeCreate  (params, body)→off            [type 3]
(defn ra-fna []    [0x66 0x6e 0x61])                 ;; "fna" anodeFnArityCreate (params, body, variadic, cO)→off [type 5]
(defn ra-fnm []    [0x66 0x6e 0x6d])                 ;; "fnm" anodeFnMultiCreate (name, arities, selfSlot)→off   [type 4]
(defn ra-uz  []    [0x75 0x7a])                      ;; "uz" unbox_i32n_off (off)→raw-i32|0 [nil-safe i32n unbox; type 1; fncbase+3]
;; wave-6 lane K (2026-09-08): the kernel MAP-KEY codec (kmap.vs tkn/tks/tkb/tkz/tkr) —
;; the objmodel bundle's key marshal (__vs-toKeyOff) goes native over these five.
(defn w6k-ra-tkn [] [0x74 0x6b 0x6e])   ;; "tkn" number key  (f64)→leaf
(defn w6k-ra-tks [] [0x74 0x6b 0x73])   ;; "tks" string key  (src,len)→leaf
(defn w6k-ra-tkb [] [0x74 0x6b 0x62])   ;; "tkb" bool key    (i32)→leaf
(defn w6k-ra-tkz [] [0x74 0x6b 0x7a])   ;; "tkz" nil key     ()→leaf
(defn w6k-ra-tkr [] [0x74 0x6b 0x72])   ;; "tkr" coll key    (abs)→leaf

;; coll-module-for — frame the import-bearing ()→i32 collection module. The
;; body (vec_create/box/conj …) is emitted by the REGION collections emit-wat-* via the
;; recursion bridge; a body gap (e.g. a string/keyword element — W27-1's
;; interning gap) throws WASM_GAP up through here, caught per-form by jit.js.
(defn coll-module-for [mb node]
  (vs.jit.wasm-builder/header mb)
  (vs.jit.wasm-builder/type-section-many mb (coll-functypes))
  (let [ipos (vs.jit.wasm-builder/import-section-begin mb 9)]
    (vs.jit.wasm-builder/import-mem  mb (ra-env) (ra-memory) 1 32768)
    (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vc) 0)   ;; 0 vec_create   T0
    (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vj) 1)   ;; 1 vec_conj_off T1
    (vs.jit.wasm-builder/import-func mb (ra-k) (ra-hc) 0)   ;; 2 hm_create    T0
    (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ha) 2)   ;; 3 hm_assoc_off T2
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bi) 3)   ;; 4 box_i32      T3
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bf) 4)   ;; 5 box_f64      T4
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bk) 3)   ;; 6 box_key_i32  T3  [slice-strings]
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ks) 3)   ;; 7 box_key_str  T3  [slice-strings]
    (vs.jit.wasm-builder/import-section-end mb ipos))
  (vs.jit.wasm-builder/func-section-one mb)          ;; $entry : typeidx 0 (()→i32)
  (vs.jit.wasm-builder/export-func-at mb 8)          ;; $entry funcidx = 8 (after 8 imports)  [slice-strings]
  (let [positions (vs.jit.wasm-builder/code-begin mb 0)]
    (__vs-w-emit-node mb node)                        ;; body → emit-wat-vector/map/set
    (vs.jit.wasm-builder/code-end mb positions))
  :emitted)

;; ── slice-kernel-calls (Plan #27 vs-in-vs §10.4) — call-module-for: the CORE-OP frame ──
;;
;; The import-bearing frame for a KNOWN core-op IRCall ROOT (count/first/next/
;; nth/get/conj/assoc/seq), the §10.4 "runtime ops with no inline opcode"
;; demand. Sibling to coll-module-for: same shared env.memory + collection/box
;; ABI (funcidx 0-7, FROZEN — slice-strings), PLUS the runtime.wasm reader exports the
;; op lowers to (funcidx 8-15). The body is emitted by vs.jit-wasm/w3-emit-coreop
;; (REGION calls), which leaves the reader's RESULT value-block offset on the stack
;; as the ()→i32 result; jit.js knc-decodes it (count → INT32 block → number,
;; first/nth/get → the element value, conj/assoc → the new collection root).
;;
;; ── THE CANONICAL CORE-OP ABI (import order ⇔ funcidx; MUST match
;;    w3-coreop-funcidx in jit_wasm.vs REGION calls AND the importObject field
;;    names the integrator wires in jit.js _wasmImportObject) ──
;;
;;   funcidx 0-7  the slice-strings collection/box ABI (vc/vj/hc/ha/bi/bf/bk/ks)  [FROZEN]
;;   funcidx 8   r.c  runtime_count   (i32)→i32        (type T3)  [slice-kernel-calls]
;;   funcidx 9   r.f  runtime_first   (i32)→i32        (type T3)  [slice-kernel-calls]
;;   funcidx 10  r.t  runtime_nth     (i32,i32)→i32    (type T1)  [slice-kernel-calls]
;;   funcidx 11  r.g  runtime_get     (i32,i32)→i32    (type T1)  [slice-kernel-calls]
;;   funcidx 12  r.j  runtime_conj    (i32,i32)→i32    (type T1)  [slice-kernel-calls]
;;   funcidx 13  r.a  runtime_assoc   (i32,i32,i32)→i32 (type T2) [slice-kernel-calls]
;;   funcidx 14  r.s  runtime_seq     (i32)→i32        (type T3)  [slice-kernel-calls]
;;   funcidx 15  $entry               ()→i32           (type T0; AFTER 15 imports)
;;
;; THE READER CAP. The import section is bounded at 127 B (wasm_builder
;; import-section-end → :overflow). With 1-char reader field-names under module
;; "r" (the existing boxers bi/bf/bk/ks are 2-char and don't collide), the frame
;; fits up to 8 readers; this slice ships 7 (mem 17 + count 1 + 8×7 frozen +
;; 7×6 reader = 116 B). next/nil?/not/contains?/str and the rest of the §10.4
;; tail are DEFERRED (next: not in CORE_NAMES; nil?/not: raw-i32 result; str:
;; variadic) — named demands, NOT worked around. The five functypes are
;; unchanged (coll-functypes): the readers reuse T1/T2/T3 — no new functype.
;;
;; Reusing coll-functypes keeps typeidx 0=T0 1=T1 2=T2 3=T3 4=T4, so a reader's
;; typeidx is: 1-arg→3, 2-arg→1, 3-arg→2 (matching the import-func calls below).

(defn ra-c [] [0x63])    ;; "c" runtime_count   [slice-kernel-calls]
(defn ra-f [] [0x66])    ;; "f" runtime_first
(defn ra-t [] [0x74])    ;; "t" runtime_nth
(defn ra-g [] [0x67])    ;; "g" runtime_get
(defn ra-j [] [0x6a])    ;; "j" runtime_conj
(defn ra-a [] [0x61])    ;; "a" runtime_assoc
(defn ra-s [] [0x73])    ;; "s" runtime_seq

;; call-module-for — frame the import-bearing ()→i32 core-op module. The body
;; (the reader call + its arg construction) is emitted by w3-emit-coreop via the
;; REGION calls lowering; an unsupported op or a non-representable arg throws
;; WASM_GAP up through here, caught per-form by jit.js (the same posture as
;; coll-module-for). node MUST be a KNOWN core-op IRCall root (the integrator's
;; _emitWasmModuleBytes routing guarantees this; the gate calls it directly).
(defn call-module-for [mb node]
  (vs.jit.wasm-builder/header mb)
  (vs.jit.wasm-builder/type-section-many mb (coll-functypes))
  (let [ipos (vs.jit.wasm-builder/import-section-begin mb 16)]
    (vs.jit.wasm-builder/import-mem  mb (ra-env) (ra-memory) 1 32768)
    (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vc) 0)   ;; 0 vec_create   T0
    (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vj) 1)   ;; 1 vec_conj_off T1
    (vs.jit.wasm-builder/import-func mb (ra-k) (ra-hc) 0)   ;; 2 hm_create    T0
    (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ha) 2)   ;; 3 hm_assoc_off T2
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bi) 3)   ;; 4 box_i32      T3
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bf) 4)   ;; 5 box_f64      T4
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bk) 3)   ;; 6 box_key_i32  T3
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ks) 3)   ;; 7 box_key_str  T3
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-c) 3)    ;; 8  runtime_count T3  [slice-kernel-calls]
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-f) 3)    ;; 9  runtime_first T3
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-t) 1)    ;; 10 runtime_nth   T1
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-g) 1)    ;; 11 runtime_get   T1
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-j) 1)    ;; 12 runtime_conj  T1
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-a) 2)    ;; 13 runtime_assoc T2
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-s) 3)    ;; 14 runtime_seq   T3
    (vs.jit.wasm-builder/import-section-end mb ipos))
  (vs.jit.wasm-builder/func-section-one mb)          ;; $entry : typeidx 0 (()→i32)
  (vs.jit.wasm-builder/export-func-at mb 15)         ;; $entry funcidx = 15 (after 15 func imports)
  (let [positions (vs.jit.wasm-builder/code-begin mb 0)]
    (vs.jit-wasm/w3-emit-coreop mb node [])           ;; body → REGION calls core-op lowering
    (vs.jit.wasm-builder/code-end mb positions))
  :emitted)

;; ── cfn-module-for (Plan #28 — IMPORT-BEARING fn-DEF over the kernel) ──────
;; call-module-for frames a ()→i32 ROOT that builds its collection args INLINE.
;; A compiler fn like (defn vs-first [coll] (first coll)) or (defn w5-env-put
;; [env slot byte] (conj (conj env slot) byte)) takes the collection as a PARAM
;; (an i32 slab-value-block offset passed by the caller) and its body is a
;; kernel-served core-op call tree. cfn-module-for is call-module-for with the
;; $entry typed (i32^arity)→i32 (the coll-functypes already cover arities 0-3:
;; 0→T0, 1→T3, 2→T1, 3→T2) and the BODY emitted from the fn's body via
;; w3-emit-coreop, whose IRLocal arm reads each param with local.get (the
;; collection param) / local.get+box_i32 (a scalar param). FROZEN 0-14 import
;; ABI is reused verbatim; $entry funcidx = 15. Runs under the kernel link graph
;; (in-process importObject OR the wasmtime kernel-link harness scripts/
;; check-wasmtime mirrors). A non-served body / arity>3 throws WASM_GAP.
(defn cfn-arity-typeidx [arity]
  (cond (= arity 0) 0 (= arity 1) 3 (= arity 2) 1 (= arity 3) 2 :else -1))

;; cfn-emit-body — the cfn $entry body. Two shapes:
;;
;;   (a) a COLLECTION-LITERAL body — `(defn mk [a b] [a b (+ a b)])`,
;;       `(defn m [k v] {k v})`, `(defn s [x] #{x})` (Lane-2B): the elements/
;;       keys/vals reference the PARAMS, so it lowers through the control-region VALUE walk
;;       (jit_wasm.vs w5-emit-typed's IRVector/IRMap/IRSet arms) under the param
;;       env — each IRLocal element → local.get + box, the build riding the same
;;       frozen 0-7 coll/box ABI this frame already imports. Params are wasm
;;       locals 0..n-1 (the (i32^arity)→i32 sig), so w4-params-dense? must hold
;;       (slot i == wasm index i) or a local.get mis-addresses → gap, value-safe.
;;
;;   (b) a kernel-SERVED core-op body — `(first coll)`, `(conj (conj env k) v)`,
;;       `(vector 1 2 3)` — the existing w3-emit-coreop lowering (REGION calls).
(defn cfn-emit-body [mb fn]
  (let [body (ir-body fn)
        tn   (__vs-w-type-key body)]
    (if (or (= tn 0x4e564543) (= tn 0x4e4d4150) (= tn 0x4e534554))
      (if (vs.jit-wasm/w4-params-dense? fn)
        (vs.jit-wasm/w5-emit-as mb body (vs.jit-wasm/w4-param-env fn 0x7f) 0x7f)
        (vs.jit-wasm/__vs-w-gap))                          ;; non-dense params → gap (no wrong local)
      (vs.jit-wasm/w3-emit-coreop mb body []))))

(defn cfn-module-for [mb fn]
  (let [arity (param-count fn)
        tidx  (cfn-arity-typeidx arity)]
    (if (< tidx 0)
      (vs.jit-wasm/__vs-w-gap)                          ;; arity>3 → JS arm
      (do
        (vs.jit.wasm-builder/header mb)
        (vs.jit.wasm-builder/type-section-many mb (coll-functypes))
        (let [ipos (vs.jit.wasm-builder/import-section-begin mb 16)]
          (vs.jit.wasm-builder/import-mem  mb (ra-env) (ra-memory) 1 32768)
          (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vc) 0)
          (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vj) 1)
          (vs.jit.wasm-builder/import-func mb (ra-k) (ra-hc) 0)
          (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ha) 2)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bi) 3)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bf) 4)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bk) 3)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ks) 3)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-c) 3)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-f) 3)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-t) 1)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-g) 1)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-j) 1)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-a) 2)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-s) 3)
          (vs.jit.wasm-builder/import-section-end mb ipos))
        (vs.jit.wasm-builder/func-section-many mb [tidx])  ;; $entry : (i32^arity)→i32
        (vs.jit.wasm-builder/export-func-at mb 15)
        (let [positions (vs.jit.wasm-builder/code-begin mb 0)]  ;; params are locals 0..n-1
          (cfn-emit-body mb fn)
          (vs.jit.wasm-builder/code-end mb positions))
        :emitted))))

;; ── def-module-for (vs-in-vs def deliverable-1 — the $ns STORE frame) ──────
;; The import-bearing frame for an IRDef ROOT whose side effect is the $ns store
;; (emit-def, jit.vs:893-902). Imports ONE host fn — "d"/"s"
;; def_store(i32 nameId, i32 val)→i32 — at funcidx 0; $entry ()→i32 = funcidx 1
;; (after the one import). The body is emit-wat-def (REGION-pre, jit_wasm.vs),
;; which pushes the name intern id, emits the init value, then calls def_store
;; (leaving the value as the def expression's result). Sibling to coll/call/
;; cfn-module-for: same validate-or-fall-through posture — a NON-scalar init (a
;; collection / a fn value) makes emit-wat-def's (__vs-w-emit-node init) gap, so
;; the whole module gaps to JS (the integrator then frames the bare init-value
;; module / the w4-fn module). No env.memory / collection ABI is imported: the
;; scalar-store slice needs neither, so the importObject is just { d: { s } }.
(defn def-name-bytes []  [0x64])              ;; "d"  def-store module
(defn def-store-bytes [] [0x73])              ;; "s"  store(nameId, val)→val
(defn def-functypes []
  [[[]          [0x7f]]       ;; T0 ()→i32          $entry
   [[0x7f 0x7f] [0x7f]]])     ;; T1 (i32,i32)→i32   def_store

;; ── the def root's routing (wave 9 Act 2, bug pass unit 5, 2026-09-18) ──────────
;; MEASURED on the carried pair (the armed cut of 6ae8542e1, every corpus file):
;; `TRIP!__vs-w-gap < HOST-LEG!u.f0 < vs.jit-wasm/w4-module-for < program/defmod < _start`
;; — boot.wat's stage 4 sent an 'NDEF' root to f1's $defmod, which framed an
;; 'NFN ' init through w4-module-for ALONE (the import-free native frame; every real
;; defn fails w4-fixed-native?: closures, collection bodies, non-dense shapes). The JS
;; leg's def bundle (_emitWasmDefBundle, deleted with jit_host.vs) framed the fn AS the
;; module through a ladder whose landing leg was the import-bearing fn frame; hostless
;; the ladder collapses to that leg: the native frame when the shape allows, else
;; wext-module-for (the reader/scope spine's frame, the one E9's root frame shares).
;; A non-fn init keeps the def_store frame below. boot.wat's stage 4 now routes
;; 'NDEF' to THIS member (the routing its own comment named for "the day a bake
;; carries runtime_abi.vs"); f1's $defmod stays as the wat twin of the def_store leg.
;; No new member: the routing is inline so the carry keeps every funcidx.
(defn def-module-for [mb node]
  ;; UNIT 37 (fix session, 2026-09-20): on this leg the frame carries no _selfName (the JS framer leg's stamp), so the
  ;; def's nameId — the name's canonical STRING_LEAF offset here — goes into 'WBUF' slot 49 `_selfNameOff` for
  ;; jit_wasm.vs's uni-self-name-off (the self-capture arms of w5-emit-mkclo / uni-map / uni-reduce / arrmap).
  ;; Guarded on the frame's slot count so a cut over an older 49-slot f1 record stays inert.
  (when (if (.-_wbSlab mb) (> (__vs-frameCount mb) 49) false)
    (let [nid (vs.jit-wasm/def-name-id node)]
      (when (if (nil? nid) false (> nid 0))
        (__vs-frameSetSlotOff mb 49 nid))))
  (let [init (vs.jit-wasm/def-init node)]
    (if (if init (= (vs.jit-wasm/__vs-w-type-key init) 0x4e464e20) false)   ;; 'NFN ': the fn IS the module
      ;; bug pass unit 7 (2026-09-19, folded into carry #16): MEASURED on the carry-#15 landing,
      ;; jit_wasm.vs's first def is w4-fixed-native?-true and its body has an interop call in an
      ;; `if` test — the import-free native frame gapped (`w6-emit-interop < … < w4-module-for`).
      ;; The JS ladder (jit_host.vs _emitWasmDefBundle: wmulti → wretclo → w4 → cfn → whost → w5k
      ;; → strfn → wuni) validated each leg and FELL THROUGH on a gap; hostless a gap is a trap,
      ;; so the ladder collapses to the two legs that are decidable up front: an arity-dispatch
      ;; fn (params == null, the ladder's FIRST leg) to the multi-arity frame, every fixed-arity
      ;; fn to the universal host-call frame (the ladder's landing leg, the spine's frame). The
      ;; import-free / kernel-only / host-only frames were the JS leg's optimizations, not a
      ;; correctness bar; a fn shape wext declines (arity > 8, non-dense params, an unsafe
      ;; recur counter, a returned closure) names itself as a trap, never a wrong module.
      (if (vs.jit-wasm/ir-params-nil? init)
        (vs.jit.runtime-abi/wmulti-module-for mb init)                       ;; arity-dispatch → the multi frame
      ;; unit 17 (2026-09-19): a fixed-arity fn whose BODY is a returned closure `(fn …)` — the JS
      ;; ladder's second leg (wretclo). wext emits the closure VALUE as a gap (MEASURED: probe p06
      ;; `(defn f [x] (fn [y] (+ x y)))` on the carry-#18 cut). Routed ONLY under wretclo-module-for's
      ;; own admission (exactly one capture, a param, oarity 1–4, dense params); everything else
      ;; keeps the frames below, byte-identical.
      ;; L-ACT2-GAPS (2026-09-26): wretclo's $clo is (i32)→i32 over the lone capture in an import-FREE module, so the
      ;; only body it emits is that capture returned (vs-constantly's). Any other body — a call, an inner-param use, a
      ;; nested fn — gapped in it (MEASURED: core.vs vs-comp / vs-complement / the four -xf builders, at w5-coerce /
      ;; w5-emit-call-tail / w5-emit-typed under wretclo-module-for) and now takes the wuni rung below, which serves the
      ;; same closure under a `let` today (u.mkclo).
      (if (let [inner (ir-body init) oarity (param-count init)]
            (and (= (vs.jit-wasm/__vs-w-type-key inner) 0x4e464e20)
                 (= (vs.jit-wasm/__vs-w-type-key (ir-body inner)) 0x4e4c4f43)   ;; a capture-return body ('NLOC')
                 (= (vs.jit-wasm/closed-count inner) 1)
                 (>= oarity 1) (<= oarity 4)
                 (< (vs.jit-wasm/closed-at inner 0) oarity)
                 (vs.jit-wasm/w4-params-dense? init)))
        (vs.jit.runtime-abi/wretclo-module-for mb init)
        ;; unit 14 (2026-09-19): a body carrying one of the five uni-only host-HOF shapes —
        ;; (__vs-arrMap arr (fn …)) / an interop .map with a named sibling / a prop-eq
        ;; predicate call / a composed reduce / a capturing .map — is served ONLY by
        ;; w5-emit-uni-call's arms under the wuni frame (its u.mcN / u.pc / u.r1 / u.mc
        ;; imports); wext has no such import and its generic host-call path emits the
        ;; lambda OPERAND → gap (MEASURED: ir.vs #8 vs-emit-children on the carry-#18
        ;; cut, and the bake framed that very member wuni — its baked body calls u.mn).
        ;; The recognizers are unit 9's, decidable up front, so the route is exact.
        ;; UNIT 32 (fix session, 2026-09-20): a body holding a VALUE-position closure anywhere — `(fn …)` / `#(…)` as
        ;; an argument, a branch value, a let init — is served only by the wuni frame: wuni imports u.C0..C4 exactly
        ;; when `w5-body-has-valuefn` says so (its cl?), and w5-emit-typed's IRFn arm is gated on the uni frame +
        ;; mkclo-fi ≥ 0. In wext such a node fell to w5-emit-typed's :else → gap: the census of the landed carry #26
        ;; pair put 69 of the 89 real emitter gaps on that one arm (core's lazy-seq family, ir's emit helpers,
        ;; analyzer's wit/classify/synth family). Same predicate as the import decision, so the route is exact and
        ;; decidable up front; wretclo's narrower admission above still wins first.
        (if (or (wbh-arrmap init)
                (wbh-mcn init)
                (wbh-predcall init)
                (wbh-reduce init)
                (wbh-mapcap init)
                (vs.jit-wasm/w5-body-has-valuefn init)
                ;; U43 (fix session, 2026-09-20): a call on a fn-valued PARAM/LOCAL ((f acc x), (pred t)) — w5-emit-uni-call's
                ;; u.W<argc> arm under the wuni frame (imported iff this recognizer says so: the framer's wc?); in wext the same
                ;; call reaches w5-emit-call-tail's host-call arm with no callee NAME → gap #3 (6 forms on the mini32 pair).
                (vs.jit-wasm/__vs-w-body-has-paramcall init))
          (vs.jit.runtime-abi/wuni-module-for mb init)                      ;; uni-only shape → the wuni frame (the bake's own choice)
          ;; 2026-09-25 (THE LINK, gen-2): a body that BUILDS a collection (a `{}` / `[]` / `#{}` literal anywhere in it)
          ;; takes the wxc frame — the host-call frame WITH the coll ABI appended — the way the boot driver's rung 2
          ;; serves such ROOTS; the wext frame has no hm_create / vec_create and its builders now gap there
          ;; (MEASURED: `-wbh-w-mb-clo-init`'s `{}` emitted a bare `call 2` into h.c0, the one invalid member of the
          ;; all-linked gen-2; core's `-c2-hash-map0` is `{}`).
          (if (vs.jit-wasm/__vs-w4-body-has-coll init)
            (vs.jit.runtime-abi/wxc-module-for mb init)
            (vs.jit.runtime-abi/wext-module-for mb init)))))                 ;; fixed-arity → the wext fn frame (E9's, the spine's)
      (if (vs.jit-wasm/w3-root-host-call? init)                                  ;; unit 15: a non-intrinsic CALL init → the wext-def frame
        (vs.jit.runtime-abi/wext-def-module-for mb node)
      (do
        (vs.jit.wasm-builder/header mb)
        (vs.jit.wasm-builder/type-section-many mb (def-functypes))
        (let [ipos (vs.jit.wasm-builder/import-section-begin mb 1)]
          (vs.jit.wasm-builder/import-func mb (def-name-bytes) (def-store-bytes) 1)  ;; funcidx 0 = def_store T1
          (vs.jit.wasm-builder/import-section-end mb ipos))
        (vs.jit.wasm-builder/func-section-one mb)          ;; $entry : typeidx 0 (()→i32)
        (vs.jit.wasm-builder/export-func-at mb 1)          ;; $entry funcidx = 1 (after 1 func import)
        (vs.jit-wasm/set-def-store-funcidx mb 0)    ;; tell emit-wat-def the def_store funcidx ('WBUF' slot 12 / the host field)
        (let [positions (vs.jit.wasm-builder/code-begin mb 0)]
          (vs.jit-wasm/emit-wat-def mb node 0)              ;; body → i32.const nameId; <init>; call def_store
          (vs.jit.wasm-builder/code-end mb positions))
        :emitted)))))

;; U41 (fix session, 2026-09-20): the DECLARE root — `(do (def a) (def b) …)` with no inits (jit_wasm.vs -u41-declare-root?):
;; the def_store frame def-module-for's plain def root uses, one `i32.const nameId · i32.const 0 · call def_store` per name
;; (a declared var reads nil until its defn), every value but the last dropped so $entry answers the last store.
(defn decl-module-for [mb node]
  (vs.jit.wasm-builder/header mb)
  (vs.jit.wasm-builder/type-section-many mb (def-functypes))
  (let [ipos (vs.jit.wasm-builder/import-section-begin mb 1)]
    (vs.jit.wasm-builder/import-func mb (def-name-bytes) (def-store-bytes) 1)      ;; funcidx 0 = def_store T1
    (vs.jit.wasm-builder/import-section-end mb ipos))
  (vs.jit.wasm-builder/func-section-one mb)              ;; $entry : typeidx 0 (()→i32)
  (vs.jit.wasm-builder/export-func-at mb 1)              ;; $entry funcidx = 1 (after 1 func import)
  (vs.jit-wasm/set-def-store-funcidx mb 0)
  (let [positions (vs.jit.wasm-builder/code-begin mb 0)
        n (vs.jit-wasm/forms-count node)]
    (loop [i 0]
      (when (< i n)
        (vs.jit.wasm-builder/i32-const mb (vs.jit-wasm/def-name-id (vs.jit-wasm/forms-nth node i)))   ;; nameId
        (vs.jit.wasm-builder/i32-const mb 0)                                                            ;; nil
        (vs.jit.wasm-builder/wasm-buffer-call mb 0)                                                              ;; def_store → val
        (when (< (inc i) n) (vs.jit.wasm-builder/wasm-buffer-drop mb))
        (recur (inc i))))
    (vs.jit.wasm-builder/code-end mb positions))
  :emitted)

;; ── whost-module-for (Lane 2-D — IMPORT-BEARING fn-DEF over the HOST) ─────────
;; The host-interop analog of cfn-module-for: a fn whose body is a method call /
;; property get / `new` (the host-interop ABI in jit_wasm.vs REGION host). The
;; $entry takes the fn's params as SLAB VALUE-BLOCK OFFSETS (i32) and returns a
;; slab offset; the body lowers via w5-emit-typed's IRInterop/IRNew arms to
;; `host/*` import calls (h.c0/c1/c2/g/n0/n1/n2) over the shared kernel slab,
;; with raw-scalar operands boxed through the runtime.wasm boxers (r.bi/r.bf).
;; jit.js knc-decodes the returned offset, exactly as the collection / core-op
;; frames do. A NON-host body (arith / kernel-op / collection) gaps here (w4 and
;; cfn already serve those); arity>3, non-dense param slots, or a >2-arg
;; interop/new gap to the JS arm. The host imports are OPTIONAL/embedder-provided
;; (in-process: _wasmImportObject's `h` namespace; hostless wasmtime cannot
;; satisfy them — interop needs the JS host BY DEFINITION — so the wasmtime leg
;; is skipped-with-reason, matching the host/apply* charter finding).
;;
;; ── THE CANONICAL HOST-INTEROP ABI (import order ⇔ funcidx; MUST match
;;    wh-fi-* in jit_wasm.vs REGION host AND the importObject field names in
;;    jit.js _wasmImportObject) ──
;;   funcidx 0  r.bi  box_i32 (i32)→i32                  [FROZEN runtime boxer]
;;   funcidx 1  r.bf  box_f64 (f64)→i32                  [FROZEN runtime boxer]
;;   funcidx 2  h.c0  ic0 (i32,i32)→i32                  method call, 0 args
;;   funcidx 3  h.c1  ic1 (i32,i32,i32)→i32              method call, 1 arg
;;   funcidx 4  h.c2  ic2 (i32,i32,i32,i32)→i32          method call, 2 args
;;   funcidx 5  h.g   ig  (i32,i32)→i32                  property get
;;   funcidx 6  h.n0  in0 (i32)→i32                      new, 0 args
;;   funcidx 7  h.n1  in1 (i32,i32)→i32                  new, 1 arg
;;   funcidx 8  h.n2  in2 (i32,i32,i32)→i32              new, 2 args
;;   funcidx 9  $entry (i32^arity)→i32  (AFTER 9 func imports + 1 mem import)
;; Import section budget: mem 17 + 2 boxers×3 + 3 ig/c0(T3) + … ≈ 60 B (< 127 cap).
(defn whost-functypes []
  [[[]                    [0x7f]]    ;; 0 ()→i32                arity-0 $entry
   [[0x7f]                [0x7f]]    ;; 1 (i32)→i32             box_i32 / in0 / arity-1 $entry
   [[0x7c]                [0x7f]]    ;; 2 (f64)→i32             box_f64
   [[0x7f 0x7f]           [0x7f]]    ;; 3 (i32,i32)→i32         ic0 / ig / in1 / arity-2 $entry
   [[0x7f 0x7f 0x7f]      [0x7f]]    ;; 4 (i32,i32,i32)→i32     ic1 / in2 / arity-3 $entry
   [[0x7f 0x7f 0x7f 0x7f] [0x7f]]])  ;; 5 (i32,i32,i32,i32)→i32 ic2

(defn ra-h []  [0x68])           ;; "h"  host-interop import module
(defn wh-c0 [] [0x63 0x30])      ;; "c0" interop method call, 0 args
(defn wh-c1 [] [0x63 0x31])      ;; "c1" interop method call, 1 arg
(defn wh-c2 [] [0x63 0x32])      ;; "c2" interop method call, 2 args
(defn wh-gp [] [0x67])           ;; "g"  property get
(defn wh-n0 [] [0x6e 0x30])      ;; "n0" new, 0 args
(defn wh-n1 [] [0x6e 0x31])      ;; "n1" new, 1 arg
(defn wh-n2 [] [0x6e 0x32])      ;; "n2" new, 2 args

(defn whost-arity-typeidx [arity]
  (cond (= arity 0) 0 (= arity 1) 1 (= arity 2) 3 (= arity 3) 4 :else -1))

(defn whost-module-for [mb fn]
  (let [arity (param-count fn)
        tidx  (whost-arity-typeidx arity)]
    (if (or (< tidx 0) (not (vs.jit-wasm/w4-params-dense? fn)))
      (vs.jit-wasm/__vs-w-gap)                            ;; arity>3 / non-dense params → JS arm
      (do
        (vs.jit-wasm/mark-host-abi mb)            ;; enable w5-emit-typed's interop/new arms
        (vs.jit.wasm-builder/header mb)
        (vs.jit.wasm-builder/type-section-many mb (whost-functypes))
        (let [ipos (vs.jit.wasm-builder/import-section-begin mb 10)]
          (vs.jit.wasm-builder/import-mem  mb (ra-env) (ra-memory) 1 32768)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bi) 1)   ;; 0 box_i32 (i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bf) 2)   ;; 1 box_f64 (f64)→i32
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c0) 3)   ;; 2 ic0 (i32,i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c1) 4)   ;; 3 ic1 (i32,i32,i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c2) 5)   ;; 4 ic2 (i32,i32,i32,i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-gp) 3)   ;; 5 ig  (i32,i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n0) 1)   ;; 6 in0 (i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n1) 3)   ;; 7 in1 (i32,i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n2) 4)   ;; 8 in2 (i32,i32,i32)→i32
          (vs.jit.wasm-builder/import-section-end mb ipos))
        (vs.jit.wasm-builder/func-section-many mb [tidx])  ;; $entry : (i32^arity)→i32
        (vs.jit.wasm-builder/export-func-at mb 9)          ;; $entry funcidx = 9 (after 9 func imports)
        ;; params are locals 0..n-1 (slab offsets); body let/loop locals follow,
        ;; offset-typed locals translated to i32 (whost-local-bytes). The body is
        ;; emitted by the FULL control-region typed walk (w5-emit-as → let/if/do/interop/new),
        ;; so interop nested in a let/control body lowers too — not just a direct
        ;; interop expression. Coerced to w6-mt-host (the i32 $entry result = an offset).
        ;; w5-code-begin (NOT wasm-builder/code-begin) — it takes the per-type
        ;; local-bytes VECTOR (the typed-locals path w4-module-for rides) and
        ;; returns positions vs.jit.wasm-builder/code-end backpatches unchanged.
        (let [positions (vs.jit-wasm/w5-code-begin mb (vs.jit-wasm/whost-local-bytes fn))]
          (vs.jit-wasm/w5-emit-as mb (ir-body fn)
                                  (vs.jit-wasm/whost-param-env fn)
                                  (vs.jit-wasm/w6-mt-host))
          (vs.jit.wasm-builder/code-end mb positions))
        :emitted))))

;; ── hostcall-module-for (host-call ABI — JS-registered-helper leg) ────────────
;; The leaf-delegation analog of cfn/whost: a core.vs fn whose body is a SINGLE
;; call to a WHITELISTED JS-registered runtime helper (the `__vs-*` leaves
;; core.vs delegates to — _typeId / _EQ_ / identical? / reducedCheck) over its
;; PARAMS. call-core-name returns '' for these (not CORE_NAMES), so they never
;; reach w3/w5's core-op arms; this frame lowers them to a HOST import instead.
;;
;; $entry takes the params as slab value-block OFFSETS (i32) and calls
;; h.hf<argc>(nameId, p0..) — the host import (jit.js _wasmImportObject / the
;; test io) resolves the helper by interned nameId, fromVal's each offset arg,
;; applies the JS helper, toVal's the result to an offset; jit.js knc-decodes it
;; (the SAME §4 boundary cfn/whost ride). The WHITELIST is the round-trip-PROVEN
;; set (scalar/bool result over knc-marshallable args — v_jit_wasm_hostcall_test
;; asserts value parity); any other callee / arity>3 / non-param arg / non-dense
;; params throws WASM_GAP → the JS arm. Like whost, the import needs the JS host,
;; so the hostless wasmtime leg is skipped-with-reason (the helper is JS BY
;; DEFINITION). FROZEN nothing: a NEW 3-import frame (h.hf1/hf2/hf3), so no
;; existing converted fn's bytes change (fixed-point safe).
;;
;; ── ABI (import order ⇔ funcidx) ──
;;   funcidx 0  h.hf1  (i32,i32)→i32           host-fn call, 1 helper-arg
;;   funcidx 1  h.hf2  (i32,i32,i32)→i32        host-fn call, 2 helper-args
;;   funcidx 2  h.hf3  (i32,i32,i32,i32)→i32    host-fn call, 3 helper-args
;;   funcidx 3  $entry (i32^arity)→i32          (AFTER 3 func imports)
;; hf<argc> takes the nameId i32 FIRST, then the argc helper-args. $entry of
;; arity a calls hf<a> (funcidx a-1). No env.memory / boxers: params arrive as
;; offsets and the result returns as an offset — all marshalling is host-side.
(defn ra-hf1 [] [0x68 0x66 0x31])    ;; "hf1"
(defn ra-hf2 [] [0x68 0x66 0x32])    ;; "hf2"
(defn ra-hf3 [] [0x68 0x66 0x33])    ;; "hf3"

(defn hostcall-functypes []
  [[[0x7f]                [0x7f]]    ;; T0 (i32)→i32             arity-1 $entry
   [[0x7f 0x7f]           [0x7f]]    ;; T1 (i32,i32)→i32         hf1 / arity-2 $entry
   [[0x7f 0x7f 0x7f]      [0x7f]]    ;; T2 (i32,i32,i32)→i32     hf2 / arity-3 $entry
   [[0x7f 0x7f 0x7f 0x7f] [0x7f]]])  ;; T3 (i32,i32,i32,i32)→i32 hf3

(defn hostcall-arity-typeidx [arity]
  (cond (= arity 1) 0 (= arity 2) 1 (= arity 3) 2 :else -1))

;; WHITELIST — the JS-registered helpers PROVEN to round-trip (scalar/bool result
;; over knc-marshallable args). Keyed by short symbol name (after the ns slash).
;; Returns the helper's arity, or -1 (not a served helper). Extend ONLY with a
;; v_jit_wasm_hostcall_test parity case for the new helper.
(defn hostcall-helper-arity [name]
  (cond
    (= name "__vs-typeId")            1
    (= name "__vs-equal")             2
    (= name "__vs-identical")         2
    (= name "__vs-reducedCheck")      1
    ;; wave-2 — predicate / printer / introspection leaves whose RESULT is an
    ;; UNAMBIGUOUS round-trippable scalar (bool / string / number / nil) across
    ;; the whole input domain (so toVal never throws and parity is automatic).
    ;; Verified by v_jit_wasm_hostcall_test (collection-arg round-trip leg).
    (= name "__vs-isAsyncIterable")   1   ;; _isAsyncIterable → bool
    (= name "__vs-chunkedSeq")        1   ;; chunked_seq? → bool
    (= name "__vs-isSeq")             1   ;; isSeq → bool
    (= name "__vs-isSlabStruct")      1   ;; isSlabStruct → bool
    (= name "__vs-empty")             1   ;; empty? → bool
    (= name "__vs-prStr")             1   ;; prStr → string
    (= name "__vs-typeOf")            1   ;; typeOf → number (type id)
    (= name "__vs-dorun")             1   ;; dorun → nil (after realizing side effects)
    ;; NOT served — read raw slab fields whose interpretation is NOT a
    ;; guaranteed-encodable scalar across all inputs/slab-states, so parity is
    ;; UNSOUND: __vs-eveArrayGet returns a FLOAT element on a float array
    ;; (toVal rejects non-integers → the wasm arm traps while the JS arm returns
    ;; the float), and __vs-slabStructShapeId / __vs-defTypeArrayCount read a
    ;; field that is NON-DETERMINISTIC garbage on a non-struct/non-deftype input.
    ;; (Reverted after v_jit_wasm_hostcall_test surfaced a non-integer-number
    ;; toVal throw — they need a real struct/array value-rep + a typed decode.)
    :else -1))

(defn hostcall-emit-args [mb n]
  (loop [i 0]
    (when (< i n)
      (vs.jit.wasm-builder/local-get mb i)
      (recur (inc i)))))

(defn hostcall-module-for [mb fn]
  (let [arity (param-count fn)
        body  (ir-body fn)
        tidx  (hostcall-arity-typeidx arity)]
    (if (or (< tidx 0)
            (not (vs.jit-wasm/w4-params-dense? fn))
            (not (= (__vs-w-type-key body) 0x4e43414c)))
      (vs.jit-wasm/__vs-w-gap)                           ;; arity>3 / non-dense / non-call body
      (let [cname  (__vs-w-callee-name body)
            harity (hostcall-helper-arity cname)
            nameId (__vs-w-callee-intern body)]
        (if (or (< harity 0) (not (= harity arity)) (< nameId 0))
          (vs.jit-wasm/__vs-w-gap)                       ;; not a whitelisted helper / arity mismatch
          (do
            (vs.jit.wasm-builder/header mb)
            (vs.jit.wasm-builder/type-section-many mb (hostcall-functypes))
            (let [ipos (vs.jit.wasm-builder/import-section-begin mb 3)]
              (vs.jit.wasm-builder/import-func mb (ra-h) (ra-hf1) 1)   ;; 0 hf1 T1
              (vs.jit.wasm-builder/import-func mb (ra-h) (ra-hf2) 2)   ;; 1 hf2 T2
              (vs.jit.wasm-builder/import-func mb (ra-h) (ra-hf3) 3)   ;; 2 hf3 T3
              (vs.jit.wasm-builder/import-section-end mb ipos))
            (vs.jit.wasm-builder/func-section-many mb [tidx])  ;; $entry : (i32^arity)→i32
            (vs.jit.wasm-builder/export-func-at mb 3)          ;; $entry funcidx = 3 (after 3 imports)
            (let [positions (vs.jit.wasm-builder/code-begin mb 0)]  ;; params are locals 0..n-1
              (vs.jit.wasm-builder/i32-const mb nameId)            ;; push interned helper nameId
              (hostcall-emit-args mb arity)                        ;; local.get 0 .. arity-1
              (vs.jit.wasm-builder/wasm-buffer-call mb (- arity 1))         ;; call hf<arity> (funcidx arity-1)
              (vs.jit.wasm-builder/code-end mb positions))
            :emitted))))))

;; ── weq-module-for (weq lane) — STRING-LOGIC fn-DEF over a single eq import ───
;; The minimal-import analogue of w5k for the compiler's pure string-predicate
;; leaves — (defn vs-prim-read-fn [p] (cond (= p "u32") "…" …)), (defn vs-prim-size
;; [p] (if (= p "f64") 8 4)), (defn vs-analyzer-smoke [...] :ok). Their bodies use
;; ONLY: string/keyword literals (interned slab leaves — i32 consts, no import),
;; numeric literals/arith, control flow (cond/or/if/let → IRIf/IRLet/IRDo), the
;; params, and =/not= over strings. The ONLY runtime help they need is value
;; equality, so the frame imports a SINGLE func — `h.eq (i32,i32)→i32` (knc.fromVal
;; compare → 0/1) — and NOTHING else (no env.memory, no boxers, no readers): the
;; bodies never touch linear memory (offsets are compile-time consts handed to eq,
;; which reads the shared slab host-side). $entry = funcidx 1 (after the 1 import).
;; Routed by _emitWasmDefBundle AFTER w4/cfn/whost/w5k gap, so no existing module's
;; bytes change → fixed-point safe; the import is 7 B, far under the 127-B cap that
;; blocks adding eq to the (already-full) w5k frame.
(defn ra-eq [] [0x65 0x71])           ;; "eq"  host value-equality

;; functypes: T0 (i32,i32)→i32 is BOTH the eq import sig AND the arity-2 $entry.
(defn weq-functypes []
  [[[0x7f 0x7f]           [0x7f]]    ;; 0  (i32,i32)→i32        eq import / arity-2 $entry
   [[]                    [0x7f]]    ;; 1  ()→i32               arity-0 $entry
   [[0x7f]                [0x7f]]    ;; 2  (i32)→i32            arity-1 $entry
   [[0x7f 0x7f 0x7f]      [0x7f]]    ;; 3  (i32,i32,i32)→i32    arity-3 $entry
   [[0x7f 0x7f 0x7f 0x7f] [0x7f]]])  ;; 4  (i32,i32,i32,i32)→i32 arity-4 $entry

(defn weq-arity-typeidx [arity]
  (cond (= arity 0) 1 (= arity 1) 2 (= arity 2) 0 (= arity 3) 3 (= arity 4) 4 :else -1))

(defn weq-module-for [mb fn]
  (let [arity (vs.jit-wasm/param-count fn)
        tidx  (weq-arity-typeidx arity)]
    (if (or (< tidx 0) (not (vs.jit-wasm/w4-params-dense? fn)))
      (vs.jit-wasm/__vs-w-gap)                            ;; arity>4 / non-dense params → JS arm
      (let [body  (vs.jit-wasm/ir-body fn)
            env0  (vs.jit-wasm/w4-param-env fn 0x7f)       ;; params are i32 slab offsets / scalars
            rbyte (let [r (vs.jit-wasm/w5-value-mt body env0)] (if (= r -1) 0x7f r))
            pairs (vs.jit-wasm/w5-collect-pairs body env0 (vs.jit-wasm/-vempty))   ;; U31 twins, not [] (the slab leg's pairs are ACCB handles)
            lb    (vs.jit-wasm/w4-body-local-bytes pairs arity)]
        (vs.jit-wasm/mark-eq-frame mb 0)            ;; enable the w5-emit-call eq arm; eq = funcidx 0
        (vs.jit.wasm-builder/header mb)
        (vs.jit.wasm-builder/type-section-many mb (weq-functypes))
        (let [ipos (vs.jit.wasm-builder/import-section-begin mb 1)]
          (vs.jit.wasm-builder/import-func mb (ra-h) (ra-eq) 0)   ;; 0 eq (i32,i32)→i32  typeidx 0
          (vs.jit.wasm-builder/import-section-end mb ipos))
        (vs.jit.wasm-builder/func-section-many mb [tidx])  ;; $entry : (i32^arity)→i32
        (vs.jit.wasm-builder/export-func-at mb 1)          ;; $entry funcidx = 1 (after the 1 import)
        (let [positions (vs.jit-wasm/w5-code-begin mb lb)]
          (vs.jit-wasm/w5-emit-as mb body env0 rbyte)
          (vs.jit.wasm-builder/code-end mb positions))
        :emitted))))

;; ── strfn-module-for (Target-B B3 string/JSON) — STRING-OP fn-DEF, DISPATCHER-FREE ──
;; The hostless analogue of weq for the string-on-strings leaves the master §1
;; "grounded" bar needs proven BY EXECUTION. A (defn f [s] (__vs-strLen s)) /
;; (defn g [m] (__vs-mungeMethod m)) body lowers to a NATIVE slab read / kernel-export
;; call with NO host-call import (no u.d* call-direct leg) — only env.memory
;; (the slab) + the runtime.wasm string readers (COMPILED-WASM exports, hostless like
;; the call-module-for core-op readers run wasm-to-wasm over the kernel link). So the
;; emitted module imports ONLY env + r.* — master §4 R2 import-absence holds by
;; EXECUTION (the gate walks the import set: no dispatcher module). Routed by
;; _emitWasmDefBundle BEFORE wuni; a body with any non-grounded op fails
;; str-groundable-body? (jit_wasm.vs) → gaps → falls through to wuni UNCHANGED
;; (validate-guard + fall-through → fixed-point safe, no Target-A corpus regression).
;;
;; THE IMPORT FRAME (module/field ⇔ funcidx); env.memory + 7 r.* readers:
;;   funcidx 0  r.bi  runtime_box_i32       (i32)→i32         box a raw i32 → INT block
;;   funcidx 1  r.su  runtime_subs          (i32,i32,i32)→i32 slice  → STRING block
;;   funcidx 2  r.sw  runtime_starts_with_p (i32,i32)→i32     prefix → BOOL block
;;   funcidx 3  r.mm  runtime_munge_method  (i32)→i32         munge  → STRING block
;;   funcidx 4  r.sc  runtime_str           (i32,i32)→i32     concat → STRING block (B3 ctor/str)
;;   funcidx 5  r.ew  runtime_ends_with_p   (i32,i32)→i32     suffix → BOOL block   (B3 strEndsWith)
;;   funcidx 6  r.ic  runtime_includes_p    (i32,i32)→i32     substr → BOOL block   (B3 strIncludes)
;;   funcidx 7  r.je  runtime_json_str_escape (i32)→i32       JSON.stringify(STRING) (B3-C2a jsonStringify/j6Json)
;;   funcidx 8  $entry (i32^arity)→i32  (AFTER the 8 func imports)
;; Import size ≈ env(~17) + 8×~7 = ~73 B, far under the 127-B cap. The B3 w5-emit-call
;; arms (jit_wasm.vs, gated str-frame) wasm-buffer-call these fixed funcidxs. sc/ew/ic
;; (runtime_str / ends_with_p / includes_p) ARE runtime.wasm EXPORTS too (no JS leg),
;; mapped in jit.js io.r — the (str a b) / strSlice-3arg / strEndsWith / strIncludes
;; leaves the master §1 grounded bar needs; runtime_subs (funcidx 1) carries the
;; 3-arg strSlice directly (start/end as INT32 value blocks, box_i32 at funcidx 0).
(defn ra-su [] [0x73 0x75])           ;; "su" runtime_subs
(defn ra-sw [] [0x73 0x77])           ;; "sw" runtime_starts_with_p
(defn ra-mm [] [0x6d 0x6d])           ;; "mm" runtime_munge_method
(defn ra-sc [] [0x73 0x63])           ;; "sc" runtime_str (string-concat, 2-arg → STRING_ROPE)
(defn ra-scf [] [0x73 0x63 0x66])     ;; "scf" runtime_str_flat (2-arg → STRING_LEAF; the WAVE-9 rope→leaf splice — uni/wic frames use THIS, their consumers are leaf-only)
(defn ra-ew [] [0x65 0x77])           ;; "ew" runtime_ends_with_p
(defn ra-ic [] [0x69 0x63])           ;; "ic" runtime_includes_p
(defn ra-je [] [0x6a 0x65])           ;; "je" runtime_json_str_escape (B3-C2a)

(defn strfn-functypes []
  [[[0x7f]                [0x7f]]    ;; 0 (i32)→i32          box_i32 / munge / arity-1 $entry
   [[0x7f 0x7f]           [0x7f]]    ;; 1 (i32,i32)→i32      starts_with_p / arity-2 $entry
   [[0x7f 0x7f 0x7f]      [0x7f]]    ;; 2 (i32,i32,i32)→i32  subs / arity-3 $entry
   [[0x7f 0x7f 0x7f 0x7f] [0x7f]]    ;; 3 (i32^4)→i32        arity-4 $entry
   [[]                    [0x7f]]])  ;; 4 ()→i32             arity-0 $entry

(defn strfn-arity-typeidx [arity]
  (cond (= arity 0) 4 (= arity 1) 0 (= arity 2) 1 (= arity 3) 2 (= arity 4) 3 :else -1))

(defn strfn-module-for [mb fn]
  (let [arity (vs.jit-wasm/param-count fn)
        tidx  (strfn-arity-typeidx arity)]
    (if (or (< tidx 0) (not (vs.jit-wasm/w4-params-dense? fn)))
      (vs.jit-wasm/__vs-w-gap)                            ;; arity>4 / non-dense params → JS arm
      (let [body (vs.jit-wasm/ir-body fn)]
        (if (not (vs.jit-wasm/str-groundable-body? body))
          (vs.jit-wasm/__vs-w-gap)                        ;; not a pure string-leaf body → wuni
          (let [env0  (vs.jit-wasm/w4-param-env fn (vs.jit-wasm/w6-mt-host))   ;; params = slab STRING offsets
                pairs (vs.jit-wasm/w5-collect-pairs body env0 (vs.jit-wasm/-vempty))   ;; U31 twins, not [] (the slab leg's pairs are ACCB handles)
                lb    (vs.jit-wasm/w4-body-local-bytes pairs arity)]
            (vs.jit-wasm/mark-str-frame mb)         ;; enable the w5-emit-call B3 arms
            (vs.jit.wasm-builder/header mb)
            (vs.jit.wasm-builder/type-section-many mb (strfn-functypes))
            (let [ipos (vs.jit.wasm-builder/import-section-begin mb 9)]
              (vs.jit.wasm-builder/import-mem  mb (ra-env) (ra-memory) 1 32768)
              (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bi) 0)   ;; 0 box_i32       (i32)→i32
              (vs.jit.wasm-builder/import-func mb (ra-r) (ra-su) 2)   ;; 1 subs          (i32,i32,i32)→i32
              (vs.jit.wasm-builder/import-func mb (ra-r) (ra-sw) 1)   ;; 2 starts_with_p (i32,i32)→i32
              (vs.jit.wasm-builder/import-func mb (ra-r) (ra-mm) 0)   ;; 3 munge         (i32)→i32
              (vs.jit.wasm-builder/import-func mb (ra-r) (ra-sc) 1)   ;; 4 str/concat    (i32,i32)→i32
              (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ew) 1)   ;; 5 ends_with_p   (i32,i32)→i32
              (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ic) 1)   ;; 6 includes_p    (i32,i32)→i32
              (vs.jit.wasm-builder/import-func mb (ra-r) (ra-je) 0)   ;; 7 json_str_escape (i32)→i32 (B3-C2a)
              (vs.jit.wasm-builder/import-section-end mb ipos))
            (vs.jit.wasm-builder/func-section-many mb [tidx])   ;; $entry (i32^arity)→i32
            (vs.jit.wasm-builder/export-func-at mb 8)           ;; $entry funcidx 8 (after 8 func imports)
            (let [positions (vs.jit-wasm/w5-code-begin mb lb)]
              (vs.jit-wasm/w5-emit-as mb body env0 (vs.jit-wasm/w6-mt-host))
              (vs.jit.wasm-builder/code-end mb positions))
            :emitted))))))

;; ── whp-module-for (whp lane) — HANDLE-TABLE fn-DEF over host AST objects ─────
;; The frame for the analyzer's HOST-OBJECT predicates/builders — fns whose body
;; reads AST-node props (`(.-kind t)`/`(.-name t)`), tests/compares them, calls
;; `__vs-*` host bridges, and returns a host value. These operands are NOT knc-
;; encodable scalars (they are live JS objects: AST nodes, arrays, maps), so the
;; weq `eq`/whost `fromVal/toVal` (knc) paths CANNOT carry them (verified finding
;; #1/#2). The whp ABI instead makes EVERY wasm value a HANDLE — an i32 index into
;; a host-side table; only the host derefs. The body lowers through a SELF-CONTAINED
;; handle-mode walk (jit_wasm.vs whp-emit, gated on mb._whpFrame) that produces ONE
;; uniform machine type (0x7f, a handle) everywhere — so w5-coerce never sees a
;; mixed/interop type (finding #3): the whp walk NEVER calls the w5 typed arms.
;;
;; ── THE CANONICAL HANDLE ABI (import order ⇔ funcidx; MUST match the whp-fi-*
;;    funcidx map in jit_wasm.vs AND the importObject field names in jit.js
;;    _wasmImportObject's `w` block) — module "w" (1-byte name; short fields keep
;;    the import section well under the 127-B cap) ──
;;   funcidx 0  w.g   g  (i32,i32)→i32   prop-get: wrap(handles[objH][fromVal nameLeaf])
;;   funcidx 1  w.e   eq (i32,i32)→i32   equality-handle: wrap(handles[aH]===handles[bH])
;;   funcidx 2  w.t   tr (i32)→i32       truthiness RAW i32 (Clojure: not nil/false)
;;   funcidx 3  w.s   ls (i32)→i32       string-leaf→handle: wrap(fromVal leaf)
;;   funcidx 4  w.i   li (i32)→i32       int-literal→handle: wrap(i)
;;   funcidx 5  w.c   lc (i32)→i32       const-tag→handle (0 nil · 1 true · 2 false)
;;   funcidx 6  w.0   p0 (i32)→i32         apply-by-name, 0 args  (nameLeaf)
;;   funcidx 7  w.1   p1 (i32,i32)→i32     apply-by-name, 1 arg   (nameLeaf,a)
;;   funcidx 8  w.2   p2 (i32,i32,i32)→i32 …2 args
;;   funcidx 9  w.3   p3 (i32×4)→i32       …3 args
;;   funcidx 10 w.4   p4 (i32×5)→i32       …4 args
;;   funcidx 11 w.5   p5 (i32×6)→i32       …5 args
;;   funcidx 12 w.n   nt (i32)→i32         (not h): wrap(NOT truthy(handles[h]))
;;   funcidx 13 w.L   lt (i32,i32)→i32     (< a b):  wrap(deref(a) <  deref(b))  [loop slice]
;;   funcidx 14 w.m   le (i32,i32)→i32     (<= a b): wrap(deref(a) <= deref(b))
;;   funcidx 15 w.G   gt (i32,i32)→i32     (> a b):  wrap(deref(a) >  deref(b))
;;   funcidx 16 w.M   ge (i32,i32)→i32     (>= a b): wrap(deref(a) >= deref(b))
;;   funcidx 17 w.a   ad (i32,i32)→i32     (+ a b):  wrap(deref(a) +  deref(b))
;;   funcidx 18 w.b   sb (i32,i32)→i32     (- a b):  wrap(deref(a) -  deref(b))
;;   funcidx 19 $entry (i32^arity)→i32  (AFTER the 19 func imports)
;; No env.memory: the body never touches linear memory (leaf offsets are compile-
;; time consts handed to ls/g, which read the shared slab HOST-side, exactly like
;; the weq frame). Routed by _emitWasmDefBundle AFTER weq gaps → no existing frame's
;; bytes change (fixed-point safe; the whp arms only fire when mb._whpFrame is set).
;;
;; functypes are indexed BY PARAM COUNT (typeidx == nparams), 0..6 — covering every
;; import sig and every $entry arity 0..6. All results are i32 (a handle).
(defn whp-functypes []
  [[[]                              [0x7f]]    ;; 0  ()→i32          arity-0 $entry
   [[0x7f]                          [0x7f]]    ;; 1  (i32)→i32       tr/ls/li/lc/p0/arity-1
   [[0x7f 0x7f]                     [0x7f]]    ;; 2  (i32,i32)→i32   g/eq/p1/arity-2
   [[0x7f 0x7f 0x7f]                [0x7f]]    ;; 3  (i32×3)→i32     p2/arity-3
   [[0x7f 0x7f 0x7f 0x7f]           [0x7f]]    ;; 4  (i32×4)→i32     p3/arity-4
   [[0x7f 0x7f 0x7f 0x7f 0x7f]      [0x7f]]    ;; 5  (i32×5)→i32     p4/arity-5
   [[0x7f 0x7f 0x7f 0x7f 0x7f 0x7f] [0x7f]]])  ;; 6  (i32×6)→i32     p5/arity-6

(defn whp-w []  [0x77])           ;; "w"  handle-table import module
(defn whp-g []  [0x67])           ;; "g"  prop-get
(defn whp-e []  [0x65])           ;; "e"  eq → handle
(defn whp-t []  [0x74])           ;; "t"  truthiness → raw i32
(defn whp-s []  [0x73])           ;; "s"  string-leaf → handle
(defn whp-i []  [0x69])           ;; "i"  int-literal → handle
(defn whp-c []  [0x63])           ;; "c"  const-tag → handle
(defn whp-0 []  [0x30])           ;; "0"  apply 0 args
(defn whp-1 []  [0x31])           ;; "1"  apply 1 arg
(defn whp-2 []  [0x32])           ;; "2"  apply 2 args
(defn whp-3 []  [0x33])           ;; "3"  apply 3 args
(defn whp-4 []  [0x34])           ;; "4"  apply 4 args
(defn whp-5 []  [0x35])           ;; "5"  apply 5 args
(defn whp-n []  [0x6e])           ;; "n"  (not h) → handle
;; handle-int arithmetic field names (the loop slice; funcidx 13-18). Short
;; 1-char fields keep the import section under the 127-B cap (19×6+1 = 115 B).
(defn whp-lt [] [0x4c])           ;; "L"  lt → bool-handle
(defn whp-le [] [0x6d])           ;; "m"  le → bool-handle
(defn whp-gt [] [0x47])           ;; "G"  gt → bool-handle
(defn whp-ge [] [0x4d])           ;; "M"  ge → bool-handle
(defn whp-ad [] [0x61])           ;; "a"  ad (add) → int-handle
(defn whp-sb [] [0x62])           ;; "b"  sb (sub) → int-handle

;; $entry typeidx == arity (functypes are param-indexed); arity>6 → JS arm.
(defn whp-arity-typeidx [arity] (if (and (>= arity 0) (<= arity 6)) arity -1))

;; ── the BASE 13-import block (funcidx 0-12). Emitted by EVERY whp module so the
;; original leaf fns' bytes are byte-identical to before the loop slice landed. ──
(defn whp-import-base [mb]
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-g) 2)   ;; 0  g  (i32,i32)→i32
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-e) 2)   ;; 1  eq (i32,i32)→i32
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-t) 1)   ;; 2  tr (i32)→i32
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-s) 1)   ;; 3  ls (i32)→i32
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-i) 1)   ;; 4  li (i32)→i32
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-c) 1)   ;; 5  lc (i32)→i32
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-0) 1)   ;; 6  p0 (i32)→i32
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-1) 2)   ;; 7  p1 (i32,i32)→i32
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-2) 3)   ;; 8  p2 (i32×3)→i32
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-3) 4)   ;; 9  p3 (i32×4)→i32
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-4) 5)   ;; 10 p4 (i32×5)→i32
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-5) 6)   ;; 11 p5 (i32×6)→i32
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-n) 1)   ;; 12 nt (i32)→i32
  :ok)
;; ── the 6 handle-int arith imports (funcidx 13-18) — APPENDED only when the body
;; uses a loop / arith (whp-body-needs-arith?). All (i32,i32)→i32 (functype 2). ──
(defn whp-import-arith [mb]
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-lt) 2)  ;; 13 lt (i32,i32)→i32  [loop slice]
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-le) 2)  ;; 14 le (i32,i32)→i32
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-gt) 2)  ;; 15 gt (i32,i32)→i32
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-ge) 2)  ;; 16 ge (i32,i32)→i32
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-ad) 2)  ;; 17 ad (i32,i32)→i32
  (vs.jit.wasm-builder/import-func mb (whp-w) (whp-sb) 2)  ;; 18 sb (i32,i32)→i32
  :ok)

(defn whp-module-for [mb fn]
  (let [arity (vs.jit-wasm/param-count fn)
        tidx  (whp-arity-typeidx arity)]
    (if (or (< tidx 0) (not (vs.jit-wasm/w4-params-dense? fn))
            (not (vs.jit-wasm/whp-body-native? fn)))
      (vs.jit-wasm/__vs-w-gap)                            ;; arity>6 / non-dense / non-handle body → JS arm
      (let [body    (vs.jit-wasm/ir-body fn)
            nloc    (vs.jit-wasm/whp-body-local-count fn)  ;; body let/loop locals (all i32 handles)
            ;; arith imports (13-18) are appended ONLY when the body has a loop /
            ;; arith. A body without them emits the ORIGINAL 13-import frame with
            ;; $entry at funcidx 13 — byte-identical to the pre-loop-slice frame, so
            ;; the verified leaf fns' bytes are UNCHANGED (fixed-point isolation).
            arith?  (vs.jit-wasm/whp-body-needs-arith? fn)
            nimp    (if arith? 19 13)
            entryfi (if arith? 19 13)]
        (vs.jit-wasm/mark-whp-frame mb)            ;; enable the whp-emit handle arms
        (vs.jit.wasm-builder/header mb)
        (vs.jit.wasm-builder/type-section-many mb (whp-functypes))
        (let [ipos (vs.jit.wasm-builder/import-section-begin mb nimp)]
          (whp-import-base mb)
          (when arith? (whp-import-arith mb))
          (vs.jit.wasm-builder/import-section-end mb ipos))
        (vs.jit.wasm-builder/func-section-many mb [tidx])  ;; $entry : (i32^arity)→i32
        (vs.jit.wasm-builder/export-func-at mb entryfi)    ;; $entry funcidx = #imports
        (let [positions (vs.jit.wasm-builder/code-begin mb nloc)]  ;; params 0..n-1 + nloc body locals (all i32)
          (vs.jit-wasm/whp-emit mb body)
          (vs.jit.wasm-builder/code-end mb positions))
        :emitted))))

;; ── wext-module-for (Lane 2-G) — the GENERAL host-CALL fn frame ──────────────
;; whost serves a SINGLE interop/new body. wext EXTENDS the same host frame with
;; four call-direct imports (u.d0..d3, each call site bound by THE LINK) + a value-
;; equality import (h.E = heq), funcidx 9-13 after the frozen whost 0-8, so a body that
;; MIXES control flow (let/loop/cond/if/do) with EXTERNAL calls (the `__vs-*`
;; host primitives, sibling fns, core ops), interop, AND string/keyword literals
;; lowers end-to-end via the control-region typed walk. Routed by _emitWasmDefBundle AFTER
;; whost (so a pure-interop body keeps whost's exact bytes; only the richer
;; bodies whost gaps on reach here → the Stage-3 fixed point + existing modules
;; are byte-identical). Marks BOTH host-abi (interop/new/string-lit arms) and the
;; host-call abi (the external-call/heq arms + the scalar→offset coerce). The
;; param env carries the host-frame sentinel so inference matches emission.
(defn ra-E [] [0x45])   ;; "E" heq  (i32,i32)→i32
(defn ra-T [] [0x54])   ;; "T" htruthy (off)→i32 : knc-decode → 0/1
(defn ra-u [] [0x75])   ;; "u" runtime_unbox_i32 (off)→i32 : boxed-int payload
(defn ra-getv [] [0x56]) ;; "V" getvar (nameOff)→off
(defn ra-W [] [0x57])    ;; "W" applyval1 (fnOff,argOff)→off
(defn ra-Y [] [0x59])    ;; "Y" applyArr (nameOff, argsVecOff)→off — the >8-arg spread dispatcher

;; wext functypes = the 6 whost functypes (T0-T5) PLUS T6-T10 for the wider
;; call-direct imports u.d4..d8 (5..9 i32 params). T0-T5 indices are UNCHANGED so
;; every existing wext import's typeidx (T1/T3/T4/T5) still resolves.
(defn wext-functypes []
  [[[]                              [0x7f]]   ;; 0 ()→i32
   [[0x7f]                          [0x7f]]   ;; 1 (i32)→i32
   [[0x7c]                          [0x7f]]   ;; 2 (f64)→i32
   [[0x7f 0x7f]                     [0x7f]]   ;; 3 (i32,i32)→i32
   [[0x7f 0x7f 0x7f]                [0x7f]]   ;; 4 (i32×3)→i32
   [[0x7f 0x7f 0x7f 0x7f]           [0x7f]]   ;; 5 (i32×4)→i32
   [[0x7f 0x7f 0x7f 0x7f 0x7f]      [0x7f]]   ;; 6 (i32×5)→i32   u.d4
   [[0x7f 0x7f 0x7f 0x7f 0x7f 0x7f] [0x7f]]   ;; 7 (i32×6)→i32   u.d5
   [[0x7f 0x7f 0x7f 0x7f 0x7f 0x7f 0x7f]           [0x7f]]   ;; 8  (i32×7)→i32 u.d6
   [[0x7f 0x7f 0x7f 0x7f 0x7f 0x7f 0x7f 0x7f]      [0x7f]]   ;; 9  (i32×8)→i32 u.d7
   [[0x7f 0x7f 0x7f 0x7f 0x7f 0x7f 0x7f 0x7f 0x7f] [0x7f]]])  ;; 10 (i32×9)→i32 u.d8

;; wext $entry arity → functype index. Extends whost (0-3) to arity 4 (T5,
;; (i32×4)→i32) for the 4-param reader/scope fns (e.g. vs-cond-select), and on to
;; arity 8 (T6-T9, (i32×5..8)→i32) for the many ir/analyzer body-locals fns that
;; thread 5-7 args (vs-hash-field [hash node td field is-literal kind intern-fields]
;; = 7, vs-body = 6, the vs-classify-*/vs-synth-* analyzers). Those functypes ALREADY
;; exist (they back the u.d4..d7 call-direct imports), so $entry just reuses one —
;; no new type, no import change. Fixed-point safe: arity 0-4 indices are UNCHANGED,
;; and an arity-5..8 fn currently GAPS here (tidx -1), so no emitting module shifts.
(defn wext-arity-typeidx [arity]
  (cond (= arity 0) 0 (= arity 1) 1 (= arity 2) 3 (= arity 3) 4 (= arity 4) 5
        (= arity 5) 6 (= arity 6) 7 (= arity 7) 8 (= arity 8) 9 :else -1))

;; ── wext-frame-open — the wext frame's flags · header · types · imports · func ·
;; export, extracted VERBATIM from wext-module-for (2026-09-18) so the root frame
;; below and the fn frame share ONE import layout (funcidx 0-22, +r.bn/r.bb at 23/24
;; when nb, $entry = 23 or 25). Byte-identical for every fn module: the same writes in
;; the same order, only the code section follows the caller's own body walk.
(defn wext-frame-open-ex [mb nb tidx ds]   ;; unit 15: ds = ALSO import def_store (d.s, (i32,i32)->i32 = T3) after the boxers; ds=false is byte-identical to before
  (vs.jit-wasm/mark-host-abi mb)            ;; interop/new/string-lit arms
  (vs.jit-wasm/mark-host-call-abi mb)       ;; external-call/heq arms + scalar→offset coerce
  (when nb (vs.jit-wasm/mark-boolbox mb))   ;; W6: enable w5-emit-as's canonical nil/bool box arm
  (vs.jit-wasm/mark-self-funcidx mb (if nb 25 23))  ;; self-recursion → call $entry (23, or 25 after the +2 box imports)
  (vs.jit.wasm-builder/header mb)
  (vs.jit.wasm-builder/type-section-many mb (wext-functypes))
  ;; WIDE import section (5-byte size): 22 func imports exceeds the 127 B
  ;; single-byte cap. u.d4..d8 (funcidx 16-20) use functypes T6-T10.
  (let [ipos (vs.jit.wasm-builder/import-section-begin-wide mb (+ (if nb 26 24) (if ds 1 0)))]
    (vs.jit.wasm-builder/import-mem  mb (ra-env) (ra-memory) 1 32768)
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bi) 1)   ;; 0 box_i32
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bf) 2)   ;; 1 box_f64
    (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c0) 3)   ;; 2 ic0
    (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c1) 4)   ;; 3 ic1
    (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c2) 5)   ;; 4 ic2
    (vs.jit.wasm-builder/import-func mb (ra-h) (wh-gp) 3)   ;; 5 ig
    (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n0) 1)   ;; 6 in0
    (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n1) 3)   ;; 7 in1
    (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n2) 4)   ;; 8 in2
    (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d0) 1)    ;; 9  u.d0 (name)→off
    (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d1) 3)    ;; 10 u.d1 (a0,name)→off
    (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d2) 4)    ;; 11 u.d2 (a0,a1,name)→off
    (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d3) 5)    ;; 12 u.d3 (a0,a1,a2,name)→off
    (vs.jit.wasm-builder/import-func mb (ra-h) (ra-E) 3)    ;; 13 heq (a,b)→i32
    (vs.jit.wasm-builder/import-func mb (ra-h) (ra-T) 1)    ;; 14 htruthy (off)→i32
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-u) 1)    ;; 15 runtime_unbox_i32 (off)→i32
    (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d4) 6)    ;; 16 u.d4 (a0..3,name)→off  T6
    (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d5) 7)    ;; 17 u.d5 (a0..4,name)→off  T7
    (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d6) 8)    ;; 18 u.d6 (a0..5,name)→off  T8
    (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d7) 9)    ;; 19 u.d7 (a0..6,name)→off  T9
    (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d8) 10)   ;; 20 u.d8 (a0..7,name)→off  T10
    (vs.jit.wasm-builder/import-func mb (ra-h) (ra-getv) 1) ;; 21 getvar (nameOff)→off  T1
    (vs.jit.wasm-builder/import-func mb (ra-h) (ra-W) 3)    ;; 22 applyval1 (fnOff,argOff)→off  T3
    ;; W6 canonical nil/bool box (conditional — only when the body has a
    ;; nil/bool value): r.bn = boxNil ()→NIL (ignores its raw-0 arg), r.bb =
    ;; boxBool (i32 0/1)→BOOL_FALSE/TRUE. Both functype 1 (i32)→i32, so the
    ;; type section is unchanged. Absent → byte-identical to the prior frame.
    (when nb
      (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bn) 1)   ;; 23 boxNil  (i32)→off
      (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bb) 1))  ;; 24 boxBool (i32)→off
    (when ds
      (vs.jit.wasm-builder/import-func mb (def-name-bytes) (def-store-bytes) 3))   ;; 25 (nb) / 23: def_store (nameId,val)→val — unit 15
    (vs.jit.wasm-builder/import-section-end-wide mb ipos))
  (vs.jit.wasm-builder/func-section-many mb [tidx])  ;; $entry : (i32^arity)→i32
  (vs.jit.wasm-builder/export-func-at mb (+ (if nb 25 23) (if ds 1 0)))  ;; $entry funcidx = 23, or 25 after the +2 box imports (+1 after def_store)
  nil)
(defn wext-frame-open [mb nb tidx] (wext-frame-open-ex mb nb tidx false))   ;; the fn / root frames, unchanged

;; ── wext-def-module-for (bug pass unit 15, 2026-09-19) — a DEF whose init is a non-intrinsic CALL ──
;; MEASURED on the carry-#18 uzp cut: `(def x (atom 1))` gaps `w3-emit-call < emit-wat-call <
;; __vs-w-emit-node < emit-wat-def < def-module-for` — the def_store frame is import-FREE (T0
;; $entry + def_store only), so its calls-region walk has no host-call ABI for the init. The non-def root
;; already has its answer (wext-root-module-for: the root is the body of a wext frame at arity 0);
;; a def is that plus the store: the wext frame with def_store appended as import 25 (nb = true,
;; as the root variant: unconditional boxers), the init emitted under the root env to a w6-mt-host
;; result (the value's slab offset), then `i32.const nameId ; <init> ; call def_store`. GATED on
;; w3-root-host-call? exactly as module-for gates the root, so a scalar / intrinsic init keeps the
;; import-free def frame byte-identical.
(defn wext-def-module-for [mb node]
  (let [init (vs.jit-wasm/def-init node)]
    (wext-frame-open-ex mb true 0 true)                        ;; 0-22 host, 23/24 boxers, 25 def_store; $entry = 26, typeidx 0 = ()→i32
    (vs.jit-wasm/set-def-store-funcidx mb 25)
    (let [positions (vs.jit-wasm/w5-code-begin-wide mb (vs.jit-wasm/wext-root-local-bytes init))]
      (vs.jit.wasm-builder/i32-const mb (vs.jit-wasm/def-name-id node))   ;; nameId
      (vs.jit-wasm/w5-emit-as mb init (vs.jit-wasm/wext-root-env init) (vs.jit-wasm/w6-mt-host))   ;; the init's slab offset
      (vs.jit.wasm-builder/wasm-buffer-call mb 25)                                          ;; def_store(nameId, off) → off
      (vs.jit-wasm/code-end-wide mb positions))
    :emitted))

(defn wext-module-for [mb fn]
  (let [arity (param-count fn)
        tidx  (wext-arity-typeidx arity)
        ;; W6: does the body have a nil/bool VALUE (a nil/true/false literal or a
        ;; compare/=/pred/not result used as a value)? If so, import the canonical
        ;; nil/bool boxers r.bn/r.bb (funcidx 23/24) → $entry shifts 23→25. A body
        ;; WITHOUT one imports neither → byte-identical (the box arm never fires).
        nb    (wbh-nilbool fn)]
    ;; W2: a fn-level recur whose counter is NOT a provable integer (a stepped
    ;; param not used as an array index — a possible FLOAT accumulator) would be
    ;; i32-forced and TRUNCATED → gap to the JS arm rather than emit a wrong module.
    (if (or (< tidx 0) (not (vs.jit-wasm/w4-params-dense? fn))
            (and (__vs-w4-contains-recur fn) (not (vs.jit-wasm/w5-fn-recur-safe? fn))))
      (vs.jit-wasm/__vs-w-gap)                            ;; arity>4 / non-dense / unsafe recur counter → JS arm
      (do
        (wext-frame-open mb nb tidx)
        ;; WIDE code framing (5-byte sizes): the reader/scope spine has bodies
        ;; well over 127 B; the single-byte size path would gap the whole module.
        (vs.jit-wasm/wext-mark-scan-base mb fn)         ;; B8: scan arm scratch-local base (no-scan body: harmless)
        (let [positions (vs.jit-wasm/w5-code-begin-wide mb (vs.jit-wasm/wext-local-bytes mb fn))]   ;; W3: sentinel'd env so a loop/let binding off an external call declares the SAME type it emits
          ;; W2: a FN-LEVEL recur (tail (recur …) to the fn head) needs the body
          ;; wrapped in a wasm loop/br-0 frame (params reused as loop locals),
          ;; exactly as w4-module-for does for the import-free frame — otherwise the
          ;; IRRecur reaches w5-emit-typed with no structured loop target and gaps.
          ;; wuni-module-for already wraps OFFSET-only recurs; wext extends that to
          ;; recurs whose feeds include a COUNTER (+ i 1): the recur-counter flag
          ;; keeps the counter raw i32 (box_i32+unbox_i32 round-trip — value-safe).
          ;; Loop RESULT byte = a real wasm valtype (offsets are i32 0x7f via
          ;; w6-valtype); the tail-walk rmt stays the w6-mt-host SEMANTIC tag so
          ;; branch values type+coerce as offsets. Gated on __vs-w4-contains-recur,
          ;; so a body WITHOUT a fn-level recur emits byte-identical bytes (every
          ;; existing wext module is unchanged → Stage-3 fixed point holds).
          (if (__vs-w4-contains-recur fn)
            (do (vs.jit-wasm/mark-recur-counter mb)
                (vs.jit-wasm/w5-loop-open mb (vs.jit-wasm/w6-valtype (vs.jit-wasm/w6-mt-host)))
                (vs.jit-wasm/w5-emit-tail mb (ir-body fn) (vs.jit-wasm/wext-param-env mb fn)
                                          (vs.jit-wasm/w6-mt-host) 0 (vs.jit-wasm/w4-param-slots arity))
                (vs.jit.wasm-builder/wasm-buffer-end mb))
            (vs.jit-wasm/w5-emit-as mb (ir-body fn)
                                    (vs.jit-wasm/wext-param-env mb fn)
                                    (vs.jit-wasm/w6-mt-host)))
          (vs.jit-wasm/code-end-wide mb positions))
        :emitted))))

;; ── wext-root-module-for (wave 9 Act 2 / lane E9, 2026-09-18) — wext for a NON-DEF ROOT ──
;; MEASURED (this box, the armed cut of 145116c56): every REAL stage-4 row trips
;; `TRIP!__vs-w-gap <- w3-emit-call <- emit-wat-call <- __vs-w-emit-node <-
;; w5-module-for <- module-for <- _start` — a non-intrinsic call as a top-level ROOT
;; reaching the import-FREE frame. Every frame that lowers such a call (u.d{argc} under
;; the host-call ABI) is fn-shaped: params → $entry params, `body` → the walk. A root
;; has no params; it IS the body. So this is wext-module-for at arity 0 (typeidx 0 =
;; ()→i32): wext-frame-open above, then the root as the body under the root env
;; (jit_wasm.vs wext-root-env), coerced to a w6-mt-host result — the value's slab
;; offset is $entry's i32. The nil/bool boxers r.bn/r.bb are imported UNCONDITIONALLY
;; here (nb = true, $entry = 25): the fn frame keeps them conditional only to hold every
;; already-framing fn module byte-identical, and a root module has no prior bytes to
;; hold; the host recognizer (__vs-w6-body-has-nilbool) reads an IRFn's `body` field,
;; which a root lacks, and would be one more host leg on the hostless path. Two unused
;; imports are valid wasm. No scan-read reservation (jit_wasm.vs wext-root-local-bytes
;; says why). Reached from jit_wasm.vs module-for (w3-root-host-call?) — the entry
;; boot.wat's stage 4 already imports — and by the emit probe's --stage4 mode.
(defn wext-root-module-for [mb node]
  (wext-frame-open mb true 0)
  (let [positions (vs.jit-wasm/w5-code-begin-wide mb (vs.jit-wasm/wext-root-local-bytes node))]
    (vs.jit-wasm/w5-emit-as mb node (vs.jit-wasm/wext-root-env node) (vs.jit-wasm/w6-mt-host))
    (vs.jit-wasm/code-end-wide mb positions))
  :emitted)

;; ── wxc-module-for (W1 — wext + COLLECTION construction) ─────────────────────
;; wext serves a host-call/control body but GAPS the moment the body CONSTRUCTS a
;; collection (a `[]`/`[a b]` vector, a `{…}` map, a `#{…}` set): w5-emit-vector/
;; -map/-set call the coll ABI at funcidx 0-7, which in the wext layout are
;; box_i32/.../in2 — a type-mismatched module. The ir/analyzer/jit body-locals fns
;; that build the compiler's own data (w3-emit-key-off's `(expr-machine-type item [])`,
;; w6-collect-pairs's `(conj acc [slot mt])`, w4-scalar-native?'s `(count (… []))`,
;; coreJsName's `(contains? #{…} name)`) hit this.
;;
;; wxc is wext with the FROZEN 0-7 coll/box ABI APPENDED after the 23 host imports
;; (funcidx 23-30) and $entry shifted to 31. The host ABI (0-22) is byte-identical
;; to wext, so the host-call/interop/heq/htruthy arms + wext-fi-*/wh-fi-* funcidx
;; are unchanged; collection construction routes through w5-emit-vector/-map/-set
;; under mb._collBase=23 (the base the W1 collBase change threads). The coll core
;; OPS (conj/count/get/contains?) are NOT readers here — they ride the wext host-
;; call slots (u.d{argc}, the kernel core-op arm is gated on _kernelFrame which
;; wxc does NOT set) → the embedder resolves count/conj/contains? to V.count/…
;; Tried in the bundle AFTER wext, so every wext-served body keeps its exact bytes
;; (wxc only sees the collection bodies wext gaps on); wxc is NEW so no existing
;; module's funcidxs shift → Stage-3 fixed point holds.
(defn wxc-module-for [mb fn]
  (let [arity (param-count fn)
        tidx  (wext-arity-typeidx arity)]
    (if (or (< tidx 0) (not (vs.jit-wasm/w4-params-dense? fn))
            (and (not (__vs-w4-body-has-coll fn))         ;; a COLLECTION-building body, OR …
                 (not (__vs-w-body-has-big-call fn))))    ;; … a body with a >8-arg host call (the spread path) — else wext serves it byte-identically
      (vs.jit-wasm/__vs-w-gap)
      (do
        (vs.jit-wasm/mark-host-abi mb)
        (vs.jit-wasm/mark-host-call-abi mb)
        (vs.jit-wasm/mark-self-funcidx mb 39)     ;; self-recursion → $entry (funcidx 39, after 39 imports)
        (vs.jit-wasm/set-coll-base mb 23)          ;; coll ABI APPENDED at funcidx 23-30
        (vs.jit-wasm/set-reader-base mb 31)        ;; kernel readers APPENDED at funcidx 31-37 (count/first/nth/get/conj/assoc/seq)
        (vs.jit-wasm/set-applyarr-fi mb 38)        ;; applyArr (spread >8-arg host call) at funcidx 38
        (vs.jit.wasm-builder/header mb)
        (vs.jit.wasm-builder/type-section-many mb (wext-functypes))
        (let [ipos (vs.jit.wasm-builder/import-section-begin-wide mb 40)]  ;; mem + 23 host + 8 coll + 7 readers + applyArr
          (vs.jit.wasm-builder/import-mem  mb (ra-env) (ra-memory) 1 32768)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bi) 1)   ;; 0 box_i32
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bf) 2)   ;; 1 box_f64
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c0) 3)   ;; 2 ic0
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c1) 4)   ;; 3 ic1
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c2) 5)   ;; 4 ic2
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-gp) 3)   ;; 5 ig
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n0) 1)   ;; 6 in0
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n1) 3)   ;; 7 in1
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n2) 4)   ;; 8 in2
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d0) 1)    ;; 9  u.d0
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d1) 3)    ;; 10 u.d1
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d2) 4)    ;; 11 u.d2
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d3) 5)    ;; 12 u.d3
          (vs.jit.wasm-builder/import-func mb (ra-h) (ra-E) 3)    ;; 13 heq
          (vs.jit.wasm-builder/import-func mb (ra-h) (ra-T) 1)    ;; 14 htruthy
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-u) 1)    ;; 15 runtime_unbox_i32
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d4) 6)    ;; 16 u.d4
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d5) 7)    ;; 17 u.d5
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d6) 8)    ;; 18 u.d6
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d7) 9)    ;; 19 u.d7
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d8) 10)   ;; 20 u.d8
          (vs.jit.wasm-builder/import-func mb (ra-h) (ra-getv) 1) ;; 21 getvar
          (vs.jit.wasm-builder/import-func mb (ra-h) (ra-W) 3)    ;; 22 applyval1
          (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vc) 0)   ;; 23 vec_create   ()→i32        T0  [collBase+0]
          (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vj) 3)   ;; 24 vec_conj_off (i32,i32)→i32 T3  [collBase+1]
          (vs.jit.wasm-builder/import-func mb (ra-k) (ra-hc) 0)   ;; 25 hm_create    ()→i32        T0  [collBase+2]
          (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ha) 4)   ;; 26 hm_assoc_off (i32×3)→i32   T4  [collBase+3]
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bi) 1)   ;; 27 box_i32      [collBase+4]
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bf) 2)   ;; 28 box_f64      [collBase+5]
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bk) 1)   ;; 29 box_key_i32  [collBase+6]
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ks) 1)   ;; 30 box_key_str  [collBase+7]
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-c) 1)    ;; 31 runtime_count (off)→i32     [readerBase+0]
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-f) 1)    ;; 32 runtime_first (off)→off     [readerBase+1]
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-t) 3)    ;; 33 runtime_nth   (off,i)→off   [readerBase+2]
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-g) 3)    ;; 34 runtime_get   (off,k)→off   [readerBase+3]
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-j) 3)    ;; 35 runtime_conj  (off,v)→off   [readerBase+4]
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-a) 4)    ;; 36 runtime_assoc (off,k,v)→off [readerBase+5]
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-s) 1)    ;; 37 runtime_seq   (off)→off     [readerBase+6]
          (vs.jit.wasm-builder/import-func mb (ra-h) (ra-Y) 3)    ;; 38 applyArr (nameOff,vecOff)→off  T3  [>8-arg spread]
          (vs.jit.wasm-builder/import-section-end-wide mb ipos))
        (vs.jit.wasm-builder/func-section-many mb [tidx])  ;; $entry : (i32^arity)→i32
        (vs.jit.wasm-builder/export-func-at mb 39)         ;; $entry funcidx = 39
        (let [positions (vs.jit-wasm/w5-code-begin-wide mb (vs.jit-wasm/wext-local-bytes mb fn))]
          (vs.jit-wasm/w5-emit-as mb (ir-body fn)
                                  (vs.jit-wasm/wext-param-env mb fn)
                                  (vs.jit-wasm/w6-mt-host))
          (vs.jit-wasm/code-end-wide mb positions))
        :emitted))))

;; ── w5k-module-for (Lane 2-C) — control-region-WALK fn-DEF over the kernel readers ──
;; The count-mover PAST cfn-module-for. cfn frames a body that is a PURE core-op
;; TREE (w3-emit-coreop — no control flow). w5k frames a body that MIXES core ops
;; with let/loop/if/arith: the control-region typed VALUE walk (vs.jit-wasm/w5-emit-as) owns
;; the control flow, and w5-emit-call's KERNEL arm (gated on mb._kernelFrame,
;; which the JS routing sets) serves each core op over the SAME frozen 0-14 reader
;; ABI cfn/call-module-for use. Plus the variadic (apply + a) FOLD arm. Routed by
;; _emitWasmDefBundle AFTER w4 (import-free) + cfn (pure-coreop) gap — so it only
;; ever sees the control-flow / variadic bodies those gap on (no existing module's
;; bytes change → fixed-point safe).
;;
;; THE IMPORT FRAME: the FROZEN 0-14 (vc/vj/hc/ha/bi/bf/bk/ks + c/f/t/g/j/a/s),
;; PLUS runtime_add at funcidx 15 (the apply-fold's reducer). $entry = funcidx 16
;; (16 func imports). Import size 122 B < the 127 B cap (one extra reader fits;
;; */−/÷ deferred — w5-apply-fold-fx). runtime_add reuses T1 (i32,i32)→i32.
(defn ra-ad [] [0x64])    ;; "d" runtime_add  [Lane 2-C apply fold]

;; emit the 17-import frame (1 mem + funcs 0-15) shared by both w5k arms, so the
;; reader funcidxs are deterministic regardless of which arm a body uses.
(defn w5k-imports [mb]
  (let [ipos (vs.jit.wasm-builder/import-section-begin mb 17)]
    (vs.jit.wasm-builder/import-mem  mb (ra-env) (ra-memory) 1 32768)
    (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vc) 0)   ;; 0 vec_create   T0
    (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vj) 1)   ;; 1 vec_conj_off T1
    (vs.jit.wasm-builder/import-func mb (ra-k) (ra-hc) 0)   ;; 2 hm_create    T0
    (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ha) 2)   ;; 3 hm_assoc_off T2
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bi) 3)   ;; 4 box_i32      T3
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bf) 4)   ;; 5 box_f64      T4
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bk) 3)   ;; 6 box_key_i32  T3
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ks) 3)   ;; 7 box_key_str  T3
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-c) 3)    ;; 8  runtime_count T3
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-f) 3)    ;; 9  runtime_first T3
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-t) 1)    ;; 10 runtime_nth   T1
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-g) 1)    ;; 11 runtime_get   T1
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-j) 1)    ;; 12 runtime_conj  T1
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-a) 2)    ;; 13 runtime_assoc T2
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-s) 3)    ;; 14 runtime_seq   T3
    (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ad) 1)   ;; 15 runtime_add   T1  [Lane 2-C]
    (vs.jit.wasm-builder/import-section-end mb ipos)))

;; ── wasm-buffer-host-module-for (Lane WB — the self-host of wasm_builder.vs's WRITERS) ──
;; cfn/w5k frame compiler fns over the KERNEL slab; wasm-buffer-host-module-for frames
;; wasm_builder.vs's OWN leaf byte-writers over the HOST WasmBuf. A leaf writer
;; (vs.jit-wasm/wasm-buffer-leaf-native?) — (defn i32-add [mb] (wasm-buffer-put-byte mb 0x6a) :ok),
;; (defn wasm-buffer-byte [mb b] (wasm-buffer-put-byte mb b) :ok), (defn if-result [mb ty]
;; (wasm-buffer-put-byte mb 0x04) (wasm-buffer-put-byte mb ty) :ok) — calls the __vs-wb-* host
;; bridges (write to the WasmBuf, NOT the slab) and returns a keyword sentinel.
;;
;; THE CANONICAL HOST-BRIDGE ABI (import order ⇔ funcidx; MUST match
;; wasm-buffer-bridge-funcidx (vs.jit-wasm defn since P25 WP-4) AND
;; w5-emit-call's Lane-WB arm) ──
;;   funcidx 0  w.b  wb byte  (i32 mb, i32 b)        → i32   (type T1)
;;   funcidx 1  w.l  wb len   (i32 mb)               → i32   (type T0)
;;   funcidx 2  w.p  wb patch (i32 mb, i32 i, i32 b) → i32   (type T2)
;;   funcidx 3  $entry (i32 mb [, i32 x])                 → i32   (type T0/T1)
;; mb is an i32 HANDLE (the embedder maps it to a WasmBuf); the bridges' i32
;; result is the do-walk's drop operand (the writer's value is the tail :ok,
;; interned to a STRING_LEAF offset). NO env.memory import: the offset is a
;; bare i32 the embedder knc-decodes, and the bridges touch the WasmBuf host-
;; side. f64-const (wasm-buffer-put-f64 → f64 param) + finish (wasm-buffer-u8 → Uint8Array)
;; are NOT leaf-native (named residuals). Import size = 3×~5 B ≪ 127 cap.
(defn wasm-buffer-functypes []
  [[[0x7f]           [0x7f]]    ;; T0 (i32)→i32          len ; $entry arity-1 (mb)
   [[0x7f 0x7f]      [0x7f]]    ;; T1 (i32,i32)→i32      byte ; $entry arity-2 (mb,i32)
   [[0x7f 0x7f 0x7f] [0x7f]]])  ;; T2 (i32,i32,i32)→i32  patch

(defn wasm-buffer-mod   [] [0x77])       ;; "w"  host-bridge import module
(defn wasm-buffer-b     [] [0x62])       ;; "b"  wb byte writer (import field)
(defn wasm-buffer-l     [] [0x6c])       ;; "l"  wb len reader  (import field)
(defn wasm-buffer-p     [] [0x70])       ;; "p"  wb patch writer (import field)

;; ── P25 WP-4 — this-ns byte-op delegates + the wasm-buffer-frame mark ─────────────────
;; The former __vs_wb_* / __vs_w_mark_wb_frame wasm-wire bridges are deleted;
;; this ns's UNQUALIFIED call sites resolve to these same-name defns (WP-0
;; pattern). Byte ops delegate to wasm_builder.vs (the slab-resident byte
;; store); the mark is the mb-scratch one-liner duplicated per consuming ns
;; (WP-5a pattern; the _wbFrame pair's reader lives in vs.jit-wasm).
(defn wasm-buffer-put-byte  [mb b]   (vs.jit.wasm-builder/wasm-buffer-put-byte mb b))
(defn wasm-buffer-length   [mb]     (vs.jit.wasm-builder/wasm-buffer-length mb))
(defn wasm-buffer-patch-byte [mb i b] (vs.jit.wasm-builder/wasm-buffer-patch-byte mb i b))
(defn wasm-buffer-put-f64   [mb x]   (vs.jit.wasm-builder/wasm-buffer-put-f64 mb x))
(defn wasm-buffer-u8    [mb]     (vs.jit.wasm-builder/wasm-buffer-u8 mb))
(defn -rah-w-mark-wb-frame [mb] (when mb (set! (.-_wbFrame mb) true)) nil)   ;; JS leg: the host WasmBuf field (dies with the leg)
(defn mark-wb-frame [mb]
  (if (if mb (.-_wbSlab mb) false)
    (__vs-frameSetSlotOff mb 46 true)                    ;; UNIT 36: 'WBUF' slot 46 _wbFrame
    (-rah-w-mark-wb-frame mb))
  nil)

(defn wasm-buffer-host-module-for [mb fn]
  (let [arity (param-count fn)]
    (if (or (< arity 1) (> arity 2))
      (vs.jit-wasm/__vs-w-gap)                           ;; only (mb) or (mb,x) leaf shape
      (do
        (mark-wb-frame mb)                        ;; enable w5-emit-call/-literal Lane-WB arms
        (vs.jit.wasm-builder/header mb)
        (vs.jit.wasm-builder/type-section-many mb (wasm-buffer-functypes))
        (let [ipos (vs.jit.wasm-builder/import-section-begin mb 3)]
          (vs.jit.wasm-builder/import-func mb (wasm-buffer-mod) (wasm-buffer-b) 1)   ;; 0 byte  T1
          (vs.jit.wasm-builder/import-func mb (wasm-buffer-mod) (wasm-buffer-l) 0)   ;; 1 len   T0
          (vs.jit.wasm-builder/import-func mb (wasm-buffer-mod) (wasm-buffer-p) 2)   ;; 2 patch T2
          (vs.jit.wasm-builder/import-section-end mb ipos))
        (vs.jit.wasm-builder/func-section-many mb [(if (= arity 1) 0 1)])  ;; $entry T0/T1
        (vs.jit.wasm-builder/export-func-at mb 3)         ;; $entry funcidx = 3 (after 3 imports)
        ;; LOOP-CAPABLE framing: declare the body's let/loop locals (the control-region typed
        ;; locals path, like w5k-coreop-native?'s arm). For a LEAF body (no
        ;; let/loop) w5-collect-pairs returns [] → w4-body-local-bytes returns []
        ;; → w5-code-begin emits 0 local groups, BYTE-IDENTICAL to the old
        ;; (code-begin mb 0) — so the 34 flat leaves stay byte-stable (the
        ;; Stage-3 fixed point). For wb-uleb/wasm-buffer-sleb the loop binding `n` (i32)
        ;; gets its local decl, so the loop's local.set/get address a real local.
        (let [env0  (vs.jit-wasm/w4-param-env fn 0x7f)
              body  (ir-body fn)
              pairs (vs.jit-wasm/w5-collect-pairs body env0 (vs.jit-wasm/-vempty))   ;; U31 twins, not [] (the slab leg's pairs are ACCB handles)
              lb    (vs.jit-wasm/w4-body-local-bytes pairs arity)]
          (let [positions (vs.jit-wasm/w5-code-begin mb lb)]
            (vs.jit-wasm/w5-emit-as mb body env0 0x7f)
            (vs.jit.wasm-builder/code-end mb positions)))
        :emitted))))

;; ── wasm-buffer-f64-module-for (Lane WB-f64 — the f64 host-bridge writer) ──────────────
;; wasm-buffer-host-module-for frames the i32-only host-bridge writers (byte/len/patch);
;; it cannot frame f64-const, whose body calls wasm-buffer-put-f64 (an f64-param bridge)
;; and whose `x` param is an f64. wasm-buffer-f64-module-for is the DEDICATED f64 frame:
;; it declares an EXTRA functype (i32,f64)→i32 (typeidx 3) used by BOTH the f64
;; host bridge AND $entry, imports the f64 bridge as field "f" at funcidx 3 (the
;; i32 byte/len/patch bridges stay at 0/1/2 — unchanged), types param slot 1 (x)
;; as f64 in the env, and lowers the body via the control-region typed walk (w5-emit-call's
;; Lane-WB arm emits wasm-buffer-put-f64's f64 arg at f64 when its funcidx is 3). The
;; result is the :ok STRING_LEAF offset (i32). SEPARATE from wasm-buffer-host-module-for
;; so the 50/51 i32-only writers stay BYTE-IDENTICAL (the frozen Stage-3 fixed
;; point): they never enter this frame (wasm-buffer-f64-native? gates it), and this frame
;; never emits for an i32-only writer. Arity is fixed at 2 ([mb x]); a wrong
;; arity is screened by wasm-buffer-f64-native? before routing here.
;;
;; THE CANONICAL F64 HOST-BRIDGE ABI (import order ⇔ funcidx; MUST match
;; __vs_w_wb_bridge_funcidx's wasm-buffer-put-f64→3 in jit.js + w5-emit-call's f64 arm) ──
;;   funcidx 0  w.b  __vs_wb_byte  (i32 mb, i32 b)        → i32   (type T1)
;;   funcidx 1  w.l  __vs_wb_len   (i32 mb)               → i32   (type T0)
;;   funcidx 2  w.p  __vs_wb_patch (i32 mb, i32 i, i32 b) → i32   (type T2)
;;   funcidx 3  w.f  __vs_wb_f64   (i32 mb, f64 x)        → i32   (type T3)
;;   funcidx 4  $entry (i32 mb, f64 x)                    → i32   (type T3; AFTER 4 imports)
;; Import size = mem-free, 4 imports × ~5 B ≪ 127 cap. No env.memory: the bridge
;; touches the WasmBuf host-side; the i32 :ok offset the embedder knc-decodes.
(defn wasm-buffer-f64-functypes []
  [[[0x7f]           [0x7f]]    ;; T0 (i32)→i32          len
   [[0x7f 0x7f]      [0x7f]]    ;; T1 (i32,i32)→i32      byte
   [[0x7f 0x7f 0x7f] [0x7f]]    ;; T2 (i32,i32,i32)→i32  patch
   [[0x7f 0x7c]      [0x7f]]])  ;; T3 (i32,f64)→i32      f64-bridge ; $entry (mb,x)

(defn wasm-buffer-f       [] [0x66])     ;; "f"  __vs_wb_f64

;; wasm-buffer-f64-param-env — slot 0 (mb) i32, slot 1 (x) f64. Built manually (NOT
;; w4-param-env, which types every param i32 and would mis-type x), so the control-region
;; walk holds x as f64 and the f64-bridge arg coerces cleanly.
(defn wasm-buffer-f64-param-env [fn]
  (vs.jit-wasm/w5-env-put (vs.jit-wasm/w5-env-put (vs.jit-wasm/w5-env-empty) 0 0x7f) 1 0x7c))

(defn wasm-buffer-f64-module-for [mb fn]
  (let [arity (param-count fn)]
    (if (not (= arity 2))
      (vs.jit-wasm/__vs-w-gap)                          ;; only the (mb x) f64 leaf shape
      (do
        (mark-wb-frame mb)                        ;; enable w5-emit-call/-literal Lane-WB arms
        (vs.jit.wasm-builder/header mb)
        (vs.jit.wasm-builder/type-section-many mb (wasm-buffer-f64-functypes))
        (let [ipos (vs.jit.wasm-builder/import-section-begin mb 4)]
          (vs.jit.wasm-builder/import-func mb (wasm-buffer-mod) (wasm-buffer-b) 1)   ;; 0 byte  T1
          (vs.jit.wasm-builder/import-func mb (wasm-buffer-mod) (wasm-buffer-l) 0)   ;; 1 len   T0
          (vs.jit.wasm-builder/import-func mb (wasm-buffer-mod) (wasm-buffer-p) 2)   ;; 2 patch T2
          (vs.jit.wasm-builder/import-func mb (wasm-buffer-mod) (wasm-buffer-f) 3)   ;; 3 f64   T3
          (vs.jit.wasm-builder/import-section-end mb ipos))
        (vs.jit.wasm-builder/func-section-many mb [3])    ;; $entry : (i32,f64)→i32 (typeidx 3)
        (vs.jit.wasm-builder/export-func-at mb 4)         ;; $entry funcidx = 4 (after 4 imports)
        ;; LEAF body (no let/loop) → w5-code-begin emits 0 local groups. Params
        ;; ARE the wasm func params (slot 0 = i32 mb, slot 1 = f64 x). The result
        ;; is the body's tail :ok STRING_LEAF offset (i32).
        (let [env  (wasm-buffer-f64-param-env fn)
              body (ir-body fn)]
          (let [positions (vs.jit-wasm/w5-code-begin mb [])]
            (vs.jit-wasm/w5-emit-as mb body env 0x7f)
            (vs.jit.wasm-builder/code-end mb positions)))
        :emitted))))

(defn w5k-module-for [mb fn]
  (cond
    ;; ── Lane WB-f64 — the f64 host-bridge writer (f64-const) ──
    ;; A (mb x) writer whose body uses wasm-buffer-put-f64 (the f64-param bridge). Routed
    ;; BEFORE wasm-buffer-host-native? (which rejects wasm-buffer-put-f64): the dedicated f64 frame
    ;; imports the f64 bridge at funcidx 3 + types x as f64. The i32-only writers
    ;; fail wasm-buffer-f64-native? (no f64 bridge) and stay on the wasm-buffer-host-native? path —
    ;; byte-identical (the frozen fixed point).
    (vs.jit-wasm/wasm-buffer-f64-native? fn)
    (wasm-buffer-f64-module-for mb fn)
    ;; ── Lane WB — a wasm_builder.vs byte-writer over the host WasmBuf ──
    ;; BROADENED from wasm-buffer-leaf-native? (flat leaves only) to wasm-buffer-host-native?
    ;; (loop-capable: bridges + i32 intrinsics + let/loop/if), so wb-uleb/wasm-buffer-sleb
    ;; (a per-byte LEB loop) emit. The 34 flat leaves still match (their bodies
    ;; have no let/loop, so the loop-capable frame emits 0 local groups —
    ;; byte-identical to the old code-begin mb 0).
    (vs.jit-wasm/wasm-buffer-host-native? fn)
    (wasm-buffer-host-module-for mb fn)
    ;; ── variadic (defn vs-X [& a] (apply + a)) — the fold arm ──
    (vs.jit-wasm/w5k-apply-fold? fn)
    (do
      (vs.jit.wasm-builder/header mb)
      (vs.jit.wasm-builder/type-section-many mb (coll-functypes))
      (w5k-imports mb)
      (vs.jit.wasm-builder/func-section-many mb [3])     ;; $entry : (i32)→i32  (T3; rest seq)
      (vs.jit.wasm-builder/export-func-at mb 16)
      (let [positions (vs.jit.wasm-builder/code-begin mb 3)]  ;; 3 i32 scratch locals (acc/i/n)
        (vs.jit-wasm/w5-emit-apply-fold mb (ir-body fn) [])
        (vs.jit.wasm-builder/code-end mb positions))
      :emitted)
    ;; ── fixed-arity control-region-walk body that calls core ops ──
    (vs.jit-wasm/w5k-coreop-native? fn)
    (let [arity (param-count fn)
          tidx  (cfn-arity-typeidx arity)]
      (if (< tidx 0)
        (vs.jit-wasm/__vs-w-gap)                          ;; arity>3 → JS arm
        (let [body  (ir-body fn)
              env0  (vs.jit-wasm/w4-param-env fn 0x7f)     ;; params are i32 slab offsets / scalars
              rbyte (let [r (vs.jit-wasm/w5-value-mt body env0)] (if (= r -1) 0x7f r))
              pairs (vs.jit-wasm/w5-collect-pairs body env0 (vs.jit-wasm/-vempty))   ;; U31 twins, not [] (the slab leg's pairs are ACCB handles)
              lb    (vs.jit-wasm/w4-body-local-bytes pairs arity)]
          (vs.jit.wasm-builder/header mb)
          (vs.jit.wasm-builder/type-section-many mb (coll-functypes))
          (w5k-imports mb)
          (vs.jit.wasm-builder/func-section-many mb [tidx])  ;; $entry : (i32^arity)→rbyte
          (vs.jit.wasm-builder/export-func-at mb 16)
          (let [positions (vs.jit-wasm/w5-code-begin mb lb)]  ;; params 0..n-1 + body let/loop locals
            (vs.jit-wasm/w5-emit-as mb body env0 rbyte)
            (vs.jit.wasm-builder/code-end mb positions))
          :emitted)))
    :else (vs.jit-wasm/__vs-w-gap)))

;; ── wuni-module-for (vs-in-vs self-host) — the UNIVERSAL host-call fn-DEF ──────
;; The count-mover PAST whost-module-for. whost frames a body that is a DIRECT
;; interop / new. wuni frames the dominant ir.vs/jit.vs shape: a TREE of calls to
;; UNRESOLVED vars — host imports (__vs-*) and sibling fns (vs-*) — interleaved
;; with interop property/method and control flow, every value a slab offset. The
;; control-region typed VALUE walk owns the control flow; w5-emit-call's _uniCall arm
;; (jit_wasm.vs) lowers each unresolved-var call to a call-direct import
;; (u.d0..d4), the callee's interned STRING_LEAF name passed last; interop reuses the
;; whost h.* arms VERBATIM (funcidx 0-8 are byte-identical to whost). Routed by
;; _emitWasmDefBundle AFTER w4 + cfn + whost + w5k all gap — so no existing
;; module's bytes change → Stage-3 fixed-point + every parity gate stays green.
;;
;; THE IMPORT FRAME: the FROZEN 0-8 whost host-interop ABI (bi/bf + ic0/ic1/ic2/
;; ig/in0/in1/in2), reused so w6-emit-interop/-new's wh-fi-* funcidxs are valid,
;; PLUS u.d0..d4 (funcidx 9-13) — call-direct of arity 0-4 — and u.tr (funcidx 14,
;; truthy decode for a host-value if-test). $entry = funcidx 15. Import size ≈ 121 B
;; < the 127 B cap. Params are slab offsets (wuni-param-env, sentinel'd);
;; arity 0-3, dense params (whost-arity-typeidx), else gap.
(defn ra-u []  [0x75])           ;; "u"  universal host-call import module
;; the CALL-DIRECT codes `u.d0`-`u.d8` (docs/kernel-abi-surface.md §5.2, §5.3a), every frame's import for a call to
;; another def, of type (i32 x (n+1)) -> i32 and called NAME-LAST (jit_wasm.vs w5-emit-dcall), so THE LINK resolves
;; each call site once at link time
(defn wu-d0 [] [0x64 0x30])      ;; "d0" direct0 (nameOff)
(defn wu-d1 [] [0x64 0x31])      ;; "d1" direct1 (a0, nameOff)
(defn wu-d2 [] [0x64 0x32])      ;; "d2" direct2 (a0, a1, nameOff)
(defn wu-d3 [] [0x64 0x33])      ;; "d3" direct3 (a0..a2, nameOff)
(defn wu-d4 [] [0x64 0x34])      ;; "d4" direct4 (a0..a3, nameOff)
(defn wu-d5 [] [0x64 0x35])      ;; "d5" direct5 (a0..a4, nameOff)
(defn wu-d6 [] [0x64 0x36])      ;; "d6" direct6 (a0..a5, nameOff)
(defn wu-d7 [] [0x64 0x37])      ;; "d7" direct7 (a0..a6, nameOff)   [U45′: conditional, the w7? flag]
(defn wu-d8 [] [0x64 0x38])      ;; "d8" direct8 (a0..a7, nameOff)   [U45′]
(defn wu-tr [] [0x74 0x72])      ;; "tr" truthy(offset)→i32 0/1 — decode a host-value if-test
(defn wu-m1 [] [0x6d 0x31])      ;; "m1" map1(arr, gname)→arr
(defn wu-mp [] [0x6d 0x70])      ;; "mp" mapprop(arr, gname, field)→arr
(defn wu-mc [] [0x6d 0x63])      ;; "mc" mapcap(arr, gname, cap)→arr  [CONDITIONAL: capturing .map]
(defn wu-r1 [] [0x72 0x31])      ;; "r1" reduce(arr, reducer, pre, init)→acc  [CONDITIONAL: composed reduce]
(defn wu-mcn [] [0x6d 0x6e])     ;; "mn" mcN(arr, gname, elemPos, capsVec)→arr  [CONDITIONAL: positional N-cap map]
(defn wu-pc [] [0x70 0x63])     ;; "pc" predcall(gname, arr, field, cap)->res  [CONDITIONAL: prop-eq predicate]
(defn wu-W0 [] [0x57 0x30])     ;; "W0" applyval0(fOff)→off            [CONDITIONAL: higher-order param-call]
(defn wu-W1 [] [0x57 0x31])     ;; "W1" applyval1(fOff, a)→off
(defn wu-W2 [] [0x57 0x32])     ;; "W2" applyval2(fOff, a, b)→off
(defn wu-W3 [] [0x57 0x33])     ;; "W3" applyval3(fOff, a, b, c)→off
(defn wu-C0 [] [0x43 0x30])     ;; "C0" mkclo0(cidOff)→off             [CONDITIONAL: closure-as-value]
(defn wu-C1 [] [0x43 0x31])     ;; "C1" mkclo1(cidOff, cap0)→off
(defn wu-C2 [] [0x43 0x32])     ;; "C2" mkclo2(cidOff, cap0, cap1)→off
(defn wu-C3 [] [0x43 0x33])     ;; "C3" mkclo3(cidOff, cap0..2)→off
(defn wu-C4 [] [0x43 0x34])     ;; "C4" mkclo4(cidOff, cap0..3)→off
(defn ra-sn [] [0x73 0x6e])     ;; "sn" runtime_sym_name (i32)→i32  [B0 symName, CONDITIONAL]
(defn ra-sx [] [0x73 0x78])     ;; "sx" runtime_sym_ns   (i32)→i32  [B0 symNs,  CONDITIONAL]
(defn ra-kn [] [0x6b 0x6e])     ;; "kn" runtime_kw_name  (i32)→i32  [P38 kwName, CONDITIONAL; symbase+2]
(defn ra-kx [] [0x6b 0x78])     ;; "kx" runtime_kw_ns    (i32)→i32  [P38 kwNs,   CONDITIONAL; symbase+3]
(defn ra-cp [] [0x63 0x70])     ;; "cp" runtime_contains_p (i32,i32)→i32  [object-model B10 GET arm, CONDITIONAL]
(defn ra-cn [] [0x63 0x6e])     ;; "cn" runtime_core_name  (i32)→i32      [B7 core-name arm, CONDITIONAL]
(defn ra-ci [] [0x63 0x69])     ;; "ci" runtime_is_core_id (i32)→i32      [B7 core-name arm, CONDITIONAL]
(defn ra-sf [] [0x73 0x66])     ;; "sf" runtime_is_slab_form (i32)→i32    [B2/S3 form-read discriminant, CONDITIONAL]
(defn ra-un [] [0x75 0x6e])     ;; "un" runtime_unintern    (i32)→i32    [B5 intern reverse reader, CONDITIONAL]
;; Target-B B14 reader-control ctors (the rdc? trailing block, after strop):
;; k.kw keywordCreateOff / k.ws wrapSymOff / k.wd wrapDerefAwaitOff — the knc
;; construction ABI (kernel_native_coll.js) the grounded reader ctor arms call.
(defn ra-kw [] [0x6b 0x77])     ;; "kw" keywordCreateOff   (nameOff,nsOff)→KEYWORD off  [B14, CONDITIONAL; rdcbase]
(defn ra-ws [] [0x77 0x73])     ;; "ws" wrapSymOff         (nameOff,formOff)→LIST off   [B14, CONDITIONAL; rdcbase+1]
(defn ra-wd [] [0x77 0x64])     ;; "wd" wrapDerefAwaitOff  (formOff)→LIST off           [B14, CONDITIONAL; rdcbase+2]
;; W1/W2 keystone — the slab-cursor byte ops (runtime.vs; alloc-free, rope-aware):
(defn ra-pb [] [0x70 0x62])     ;; "pb" runtime_cursor_peek_byte    (cursor,off)→byte|-1 [CONDITIONAL; curbase]
(defn ra-ab [] [0x61 0x62])     ;; "ab" runtime_cursor_advance_byte (cursor)→byte|-1     [CONDITIONAL; curbase+1]
;; W1 eq-arm (w1-eq-bool-arms) — STRING_LEAF content-eq (spliced runtime.vs export):
(defn ra-qe [] [0x71 0x65])     ;; "qe" runtime_str_eq_p (a,b)→raw i32 0/1              [CONDITIONAL; eqbase]

;; whost-functypes + ONE more: (i32^5)→i32 for u.d4 (4 args + nameOff).
(defn wuni-functypes []
  [[[]                         [0x7f]]    ;; 0 ()→i32                arity-0 $entry
   [[0x7f]                     [0x7f]]    ;; 1 (i32)→i32             box_i32 / in0 / arity-1 $entry / u.d0
   [[0x7c]                     [0x7f]]    ;; 2 (f64)→i32             box_f64
   [[0x7f 0x7f]                [0x7f]]    ;; 3 (i32,i32)→i32         ic0 / ig / in1 / arity-2 $entry / u.d1
   [[0x7f 0x7f 0x7f]           [0x7f]]    ;; 4 (i32,i32,i32)→i32     ic1 / in2 / arity-3 $entry / u.d2
   [[0x7f 0x7f 0x7f 0x7f]      [0x7f]]    ;; 5 (i32^4)→i32           ic2 / u.d3 / arity-4 $entry
   [[0x7f 0x7f 0x7f 0x7f 0x7f] [0x7f]]    ;; 6 (i32^5)→i32           u.d4 / arity-5 $entry
   [[0x7f 0x7f 0x7f 0x7f 0x7f 0x7f]      [0x7f]]    ;; 7 (i32^6)→i32   arity-6 $entry / u.d5
   [[0x7f 0x7f 0x7f 0x7f 0x7f 0x7f 0x7f] [0x7f]]])  ;; 8 (i32^7)→i32   arity-7 $entry / u.d6
;; U45′: the same table + the two call7/call8 functypes — emitted ONLY for a body that imports u.d7/u.d8 (w7?), so every
;; other uni module's type section is byte-identical.
(defn wuni-functypes-wide []
  (conj (conj (wuni-functypes)
              [[0x7f 0x7f 0x7f 0x7f 0x7f 0x7f 0x7f 0x7f]      [0x7f]])    ;; 9  (i32^8)→i32   u.d7 (a0..a6, nameOff)
        [[0x7f 0x7f 0x7f 0x7f 0x7f 0x7f 0x7f 0x7f 0x7f] [0x7f]]))         ;; 10 (i32^9)→i32   u.d8 (a0..a7, nameOff)
;; the uni type section written in place: the SAME bytes type-section-many writes over (wuni-functypes)
;; (9 functypes, section size 66) or (wuni-functypes-wide) (11, size 91), without building that table per framed
;; module — in a generation every vector literal is a kernel persistent vec (an 832-B root and a 10,240-B leaf per
;; non-empty vector, and an SHA-256 re-seal per push), and the table is 19 / 23 of them (MEASURED 2026-09-26: 1 of
;; 12 timed samples of the fix12 gen-2 compiling parse_l3b_recur_test.vs inside wuni-functypes). The table defns
;; above stay: they document the layout and the wide variant's order.
(defn -wuni-ft-i32n [mb k]                         ;; (i32^k)→i32: 0x60 · k · k × 0x7f · 1 · 0x7f
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x60)
  (vs.jit.wasm-builder/wasm-buffer-byte mb k)
  (loop [i 0] (when (< i k) (vs.jit.wasm-builder/wasm-buffer-byte mb 0x7f) (recur (inc i))))
  (vs.jit.wasm-builder/wasm-buffer-byte mb 1)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x7f))
(defn wuni-type-section [mb wide?]
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x01)             ;; section id: type
  (vs.jit.wasm-builder/wasm-buffer-byte mb (if wide? 91 66)) ;; content size (1 count byte + the entries)
  (vs.jit.wasm-builder/wasm-buffer-byte mb (if wide? 11 9))  ;; functype count
  (-wuni-ft-i32n mb 0)                              ;; 0 ()→i32
  (-wuni-ft-i32n mb 1)                              ;; 1 (i32)→i32
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x60)             ;; 2 (f64)→i32
  (vs.jit.wasm-builder/wasm-buffer-byte mb 1)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x7c)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 1)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x7f)
  (loop [k 2]                                       ;; 3..8 (i32^2..7)→i32, then 9, 10 (i32^8, i32^9) when wide
    (when (<= k (if wide? 9 7))
      (-wuni-ft-i32n mb k)
      (recur (inc k))))
  :ok)

;; uni $entry arity → typeidx. Unlike whost (capped at 3), the uni frame admits
;; 4-7 params (e.g. ir.vs vs-hash-field has 7) — they need no extra import, just
;; the wider $entry functype above. A named call of up to 6 args rides u.d0..d6, a
;; 7- or 8-arg one the conditional u.d7/d8 (U45′); a wider one the applyArr spread, or gaps.
(defn wuni-arity-typeidx [arity]
  (cond (= arity 0) 0 (= arity 1) 1 (= arity 2) 3 (= arity 3) 4
        (= arity 4) 5 (= arity 5) 6 (= arity 6) 7 (= arity 7) 8 :else -1))

(defn wuni-module-for [mb fn]
  (let [arity (param-count fn)
        tidx  (wuni-arity-typeidx arity)
        mc?   (wbh-mapcap fn)   ;; body has a CAPTURING .map (kind 3) → import u.mc (CONDITIONAL)
        r1?   (wbh-reduce fn)   ;; body has a composed reduce → import u.r1 (CONDITIONAL)
        mcN?  (or (wbh-mcn fn) (wbh-arrmap fn))   ;; interop .map mcN OR a __vs-arrMap self/cap map → import u.mcN (CONDITIONAL)
        pc?   (wbh-predcall fn)    ;; body has a prop-eq predicate call → import u.pc (CONDITIONAL)
        nb?   (wbh-nilbool fn)    ;; body has a nil/bool VALUE → import r.bn/r.bb (CONDITIONAL)
        wc?   (__vs-w-body-has-paramcall fn)   ;; body has a higher-order param-call (f acc x) → import u.W0..u.W3 (CONDITIONAL)
        cl?   (vs.jit-wasm/w5-body-has-valuefn fn)  ;; body has a value-position closure → import u.C0..u.C4 (CONDITIONAL; native walker, 2026-09-10)
        ncond (+ (if mc? 1 0) (if r1? 1 0) (if mcN? 1 0) (if pc? 1 0))   ;; # conditional u.* imports before r.bn
        wcbase (+ 21 ncond (if nb? 2 0))       ;; u.W0 funcidx (after r.bn/r.bb)
        clbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0))  ;; u.C0 funcidx (after u.W0..3)
        sym?  (__vs-w-body-has-symslice fn)    ;; body calls __vs-symName/__vs-symNs → import r.sn/r.sx (CONDITIONAL)
        symbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0))  ;; r.sn funcidx (after u.C0..4); r.sx = +1
        ;; Target-B B6: body builds a first-slice ANODE via a __vs-mk*/__vs-node* bridge
        ;; → import k.ac1/ac2/ac3 (anodeCtor1/2/3; CONDITIONAL, appended LAST so a body
        ;; without one imports none ⇒ byte-identical, fixed-point safe). acbase = the
        ;; k.ac1 funcidx; k.ac2 = acbase+1, k.ac3 = acbase+2. The i32-field unbox
        ;; (var/var-ref/local id/slot) uses the INLINE w5-uni-unbox-i32 idiom (off+16
        ;; i32.load — value-identical to runtime_unbox_i32), so NO r.u import is needed.
        ac?   (__vs-w-body-has-anode-ctor fn)
        acbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0))
        ;; object-model keystone (B10 GET-family reader-op grounding): body calls a
        ;; reader-served GET arm (hmHasArm/hmGetArm/vecNthArm/vecGetArm) → import the
        ;; GET-family reader BUNDLE (4 ops: r.cp/r.g/r.t/r.c = runtime_contains_p/get/
        ;; nth/count; CONDITIONAL, appended LAST after k.ac1-3 so a body without one
        ;; imports none ⇒ byte-identical, fixed-point safe). ombase = the BASE funcidx;
        ;; r.cp=ombase, r.g=ombase+1, r.t=ombase+2, r.c=ombase+3 (the arm computes each
        ;; reader's funcidx by offset). The whole bundle imports together (one base) so
        ;; the funcidx accounting stays a single +4 term — a per-arm minimal import set
        ;; would need per-reader (when …) marks; the bundle is the simpler+safer layout
        ;; (FORCED-ON is test-only, DEFAULT-OFF imports nothing). The KEY marshal rides
        ;; the EXISTING u.f1 (u.f1(__vs-toKeyOff/__vs-toIntOff, k)) — no new import.
        ;; Recognizer is gate-guarded (DEFAULT-OFF → om?=false → +0 → byte-identical).
        ;; See object-model-keystone.md §6 STAGE 2-3.
        om?   (__vs-w-body-has-objmodel-arm fn)
        ombase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0))
        ;; Target-B B7 intern/core-name (j3CoreName/coreName → runtime_core_name,
        ;; j3IsCoreId/isCoreId → runtime_is_core_id). CONDITIONAL, appended LAST after
        ;; r.cp/g/t/c so a body without a core-name leaf imports none ⇒ byte-identical
        ;; (fixed-point safe). cnbase = r.cn funcidx; r.ci = cnbase+1. Operand is an
        ;; INT32 block offset (the leaves take an internId id_off); result is a STRING|
        ;; NIL block (cn) or BOOL block (ci) offset → w6-mt-host, no rebox.
        cn?   (__vs-w-body-has-corename fn)
        cnbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0))
        ;; Target-B B2/S3 form-READ discriminant: a body calling a form-read leaf
        ;; (formCount/jsLen/len/alen/formNth/jsNth/nth) imports runtime_is_slab_form so
        ;; the read arm can guard `is_slab_form(off) ? native : host-leg` — making the
        ;; read safe over a runtime-array HANDLE (S3 discriminant). CONDITIONAL, appended
        ;; LAST after r.cn/r.ci ⇒ byte-identical when absent. sfbase = r.sf funcidx (1 import).
        sf?   (__vs-w-body-has-formread fn)
        sfbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0))
        ;; Target-B B5 intern: __vs-unintern (id → STRING|NIL) → native runtime_unintern
        ;; (the reverse intern-table reader, already a runtime.wasm export + io.r.un plumbed).
        ;; CONDITIONAL, appended LAST after r.sf ⇒ byte-identical when absent. unbase = r.un
        ;; funcidx (1 import). Same id_off→offset shape as r.cn (no rebox).
        un?   (__vs-w-body-has-unintern fn)
        unbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0))
        ;; #30 B2/B6 fn-node ctors: the fnc trailing block (k.fnn/fna/fnm) — appended LAST
        ;; (after r.un), gated on ac? (a fn-ctor body IS an anode-ctor body). fncbase = the
        ;; full import count so far (= the pre-fnc $entry funcidx); k.fnn=fncbase, fna=+1, fnm=+2.
        fncbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0))
        ;; Target-B B3 WAVE-9: body calls an import-needing string leaf (substr/strStartsWith/
        ;; mungeMethod/… — _STR_READER_CALLEES, jit.js) → import the 7-reader str block
        ;; (r.su/sw/mm/sc/ew/ic/je; CONDITIONAL, appended LAST after the ac? fnc block so a
        ;; body without one imports none ⇒ byte-identical, fixed-point safe). strbase = r.su
        ;; funcidx; sw=+1 mm=+2 sc=+3 ew=+4 ic=+5 je=+6. The widened w5-emit-call arms fire
        ;; ONLY on the mark (str-fi ≥ 0) — a frame without the block never emits them.
        strop? (__vs-w-body-has-strop fn)
        strbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0) (if ac? 4 0))
        ;; Target-B B14: body calls a grounded reader-control ctor (__vs-keyword /
        ;; __vs-wrapSym / __vs-wrapDerefAwait — _READER_CTOR_CALLEES, jit.js) →
        ;; import the 3-entry rdc block (k.kw/ws/wd; CONDITIONAL, appended LAST
        ;; after the strop block so a body without one imports none ⇒ byte-
        ;; identical, fixed-point safe). rdcbase = k.kw funcidx; ws=+1, wd=+2.
        rdc? (__vs-w-body-has-reader-ctor fn)
        rdcbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0) (if ac? 4 0) (if strop? 7 0))
        ;; W1/W2 keystone: body has a cursor byte-op core-call → import the
        ;; 2-entry cursor block (r.pb/r.ab; appended LAST after the rdc block so
        ;; a body without one imports none ⇒ byte-identical, fixed-point safe).
        ;; curbase = r.pb funcidx; r.ab = curbase+1. The funcidx rides the
        ;; member emit ENV (w5-cursor-env, the P50 getvar channel discipline).
        cur? (vs.jit-wasm/w5-body-has-cursor fn)
        curbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0) (if ac? 4 0) (if strop? 7 0) (if rdc? 3 0))
        ;; W1 eq-arm (w1-eq-bool-arms): body has a 2-arg =/not=/__vs-eqStrict →
        ;; import r.qe (runtime_str_eq_p, the typekey arm's STRING content-eq leg;
        ;; appended LAST after the cursor block ⇒ byte-identical when absent).
        ;; eqbase rides the member emit ENV (w5-eq-arm-env, the cursor discipline).
        eq? (vs.jit-wasm/w5-body-has-eqarm fn)
        eqbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0) (if ac? 4 0) (if strop? 7 0) (if rdc? 3 0) (if cur? 2 0))
        ;; U45′: a 7- or 8-arg static named call (not `str`, which folds) → import u.d7 + u.d8 (appended LAST, after r.qe).
        ;; w7base = u.d7's funcidx; u.d8 = w7base+1. w7?=false ⇒ +0 ⇒ byte-identical (fixed-point safe).
        w7? (vs.jit-wasm/body-has-call78 fn)
        w7base (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0) (if ac? 4 0) (if strop? 7 0) (if rdc? 3 0) (if cur? 2 0) (if eq? 1 0))
        ;; L-ACT2-GAPS (2026-09-26): a VALUE-position IRSymRef (a JS host global such as core.vs vs--mk-async-iter's
        ;; Symbol) → import h.V getvar, the wic frame's P50 channel that w5-emit-typed's symref arm reads through
        ;; w5-getvar-fi. Without it that arm gaps in this frame (a standalone wuni module has no const/fn-table env, so
        ;; every such module gaps today). Appended LAST (after u.d7/d8) ⇒ byte-identical when absent.
        gv? (vs.jit-wasm/w5-body-has-valsym fn)
        gvbase (+ w7base (if w7? 2 0))]
    (if (or (< tidx 0) (not (vs.jit-wasm/w4-params-dense? fn)))
      (vs.jit-wasm/__vs-w-gap)                            ;; arity>7 / non-dense params → JS arm
      (do
        (vs.jit-wasm/mark-host-abi mb)            ;; enable w5-emit-typed's interop/new arms
        (vs.jit-wasm/uni-mark mb)                     ;; enable w5-emit-call's generic-call arm + string/kw intern
        ;; canonical nil/bool box (parity with the wext frame): a nil/bool VALUE coerced
        ;; to a host offset boxes via r.bn/r.bb (NIL / BOOL_FALSE/TRUE), NOT box_i32(0)
        ;; which htruthy reads as truthy (the parse-ns-form clause mis-branch). Their
        ;; funcidx is AFTER the base 21 + the conditional u.* imports (ncond).
        (when nb? (do (vs.jit-wasm/mark-boolbox mb)
                      (vs.jit-wasm/mark-boxfi mb (+ 21 ncond) (+ 22 ncond))))
        ;; self-recursion: a uni fn that calls ITSELF ((defn f [x] … (f y) …)) lowers
        ;; the self-call to wasm-buffer-call(self-funcidx); mark it = $entry's funcidx (after ALL
        ;; imports — INCLUDING the conditional u.C0..C4 closure imports, the (if cl? 5 0)
        ;; term). It MUST match the $entry funcidx at export-func-at below; omitting cl?
        ;; pointed a self-call at u.C0 (arity 1) instead of $entry (arity n) → leftover
        ;; args on the stack → "fallthru found N" (vs-syntax-quote-expand: a closure-
        ;; bearing AND self-recursive body). Harmless for non-self-recursive forms (only
        ;; w5-emit-self-call reads it); cl?=false ⇒ +0 ⇒ byte-identical (fixed-point safe).
        ;; +3 for the conditional k.ac1/ac2/ac3 ANODE-ctor imports (ac?=false ⇒ +0).
        ;; +4 for the conditional r.cp/r.g/r.t/r.c objmodel reader bundle (om?=false ⇒ +0).
        (vs.jit-wasm/mark-self-funcidx mb (+ gvbase (if gv? 1 0)))   ;; $entry funcidx (after … + U45′ call7/8 + h.V)
        (vs.jit.wasm-builder/header mb)
        (wuni-type-section mb w7?)   ;; U45′: +2 functypes only when u.d7/u.d8 import
        ;; WIDE import framing (5-byte padded-LEB size) — lifts the 127B cap so
        ;; the call-direct family reaches arity 6 (u.d5/u.d6) without a
        ;; funcidx re-layout (they append after u.tr; the arity-6/7 functypes 7/8
        ;; the $entry path already declares are reused).
        (let [ipos (vs.jit.wasm-builder/wuni-import-section-begin mb (+ gvbase 1 (if gv? 1 0)))]   ;; memory + the func imports
          (vs.jit.wasm-builder/import-mem  mb (ra-env) (ra-memory) 1 32768)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bi) 1)   ;; 0 box_i32 (i32)→i32      [FROZEN whost 0-8]
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bf) 2)   ;; 1 box_f64 (f64)→i32
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c0) 3)   ;; 2 ic0 (i32,i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c1) 4)   ;; 3 ic1 (i32,i32,i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c2) 5)   ;; 4 ic2 (i32,i32,i32,i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-gp) 3)   ;; 5 ig  (i32,i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n0) 1)   ;; 6 in0 (i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n1) 3)   ;; 7 in1 (i32,i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n2) 4)   ;; 8 in2 (i32,i32,i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d0) 1)   ;; 9  u.d0 (i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d1) 3)   ;; 10 u.d1 (i32,i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d2) 4)   ;; 11 u.d2 (i32,i32,i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d3) 5)   ;; 12 u.d3 (i32^4)→i32
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d4) 6)   ;; 13 u.d4 (i32^5)→i32
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-tr) 1)   ;; 14 u.tr (i32)→i32  truthy decode
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d5) 7)   ;; 15 u.d5 (i32^6)→i32
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d6) 8)   ;; 16 u.d6 (i32^7)→i32
          (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vc) 0)   ;; 17 vec_create ()→i32  [collection literal]
          (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vj) 3)   ;; 18 vec_conj_off (i32,i32)→i32
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-m1) 3)   ;; 19 u.m1 map1 (i32,i32)→i32       [.map closure]
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-mp) 4)   ;; 20 u.mp mapprop (i32,i32,i32)→i32
          (when mc? (vs.jit.wasm-builder/import-func mb (ra-u) (wu-mc) 4))  ;; 21 u.mc mapcap (i32,i32,i32)→i32 [CONDITIONAL]
          (when r1? (do (vs.jit.wasm-builder/import-func mb (ra-u) (wu-r1) 5)  ;; u.r1 (i32^4)→i32 reduce [CONDITIONAL, after u.mc]
                        (mark-r1-fi mb (+ 21 (if mc? 1 0)))))          ;; its funcidx = 21 (+1 if u.mc present)
          (when mcN? (do (vs.jit.wasm-builder/import-func mb (ra-u) (wu-mcn) 5)  ;; u.mcN (i32^4)→i32 [CONDITIONAL, after u.mc/u.r1]
                         (mark-mcn-fi mb (+ 21 (if mc? 1 0) (if r1? 1 0)))))  ;; funcidx = 21 (+1 per present u.mc/u.r1)
          (when pc? (do (vs.jit.wasm-builder/import-func mb (ra-u) (wu-pc) 5)  ;; u.pc (i32^4)→i32 predcall [CONDITIONAL, after u.mc/u.r1/u.mcN]
                        (mark-pc-fi mb (+ 21 (if mc? 1 0) (if r1? 1 0) (if mcN? 1 0)))))  ;; funcidx after the present conditionals
          (when nb? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bn) 1)   ;; r.bn boxNil  (i32)→off  [CONDITIONAL, after u.pc]
                        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bb) 1))) ;; r.bb boxBool (i32)→off  (funcidx 21+ncond, +1)
          (when wc? (do (vs.jit.wasm-builder/import-func mb (ra-u) (wu-W0) 1)   ;; u.W0 applyval0 (i32)→i32        [COND: higher-order]
                        (vs.jit.wasm-builder/import-func mb (ra-u) (wu-W1) 3)   ;; u.W1 (i32,i32)→i32
                        (vs.jit.wasm-builder/import-func mb (ra-u) (wu-W2) 4)   ;; u.W2 (i32,i32,i32)→i32
                        (vs.jit.wasm-builder/import-func mb (ra-u) (wu-W3) 5)   ;; u.W3 (i32^4)→i32
                        (mark-wcall-fi mb wcbase)))                      ;; u.W0 funcidx = wcbase
          (when cl? (do (vs.jit.wasm-builder/import-func mb (ra-u) (wu-C0) 1)   ;; u.C0 mkclo0 (i32)→i32           [COND: closure-as-value]
                        (vs.jit.wasm-builder/import-func mb (ra-u) (wu-C1) 3)   ;; u.C1 (i32,i32)→i32
                        (vs.jit.wasm-builder/import-func mb (ra-u) (wu-C2) 4)   ;; u.C2 (i32^3)→i32
                        (vs.jit.wasm-builder/import-func mb (ra-u) (wu-C3) 5)   ;; u.C3 (i32^4)→i32
                        (vs.jit.wasm-builder/import-func mb (ra-u) (wu-C4) 6)   ;; u.C4 (i32^5)→i32
                        (mark-mkclo-fi mb clbase)))                      ;; u.C0 funcidx = clbase
          ;; B0: runtime_sym_name/runtime_sym_ns — appended LAST (after u.C0..4) so a
          ;; body without symName/symNs imports neither → byte-identical (fixed-point
          ;; safe). r.sn = symbase, r.sx = symbase+1; w5-emit-call's symName/symNs arms
          ;; wasm-buffer-call them via symslice-fi.
          (when sym? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-sn) 1)   ;; r.sn runtime_sym_name (i32)→i32
                         (vs.jit.wasm-builder/import-func mb (ra-r) (ra-sx) 1)   ;; r.sx runtime_sym_ns   (i32)→i32
                         (vs.jit.wasm-builder/import-func mb (ra-r) (ra-kn) 1)   ;; r.kn runtime_kw_name  (i32)→i32 [P38; symbase+2]
                         (vs.jit.wasm-builder/import-func mb (ra-r) (ra-kx) 1)   ;; r.kx runtime_kw_ns    (i32)→i32 [P38; symbase+3]
                         (mark-symslice-fi mb symbase)))                  ;; r.sn funcidx = symbase
          ;; Target-B B6: k.ac1/ac2/ac3 (anodeCtor1/2/3) — appended LAST (after r.sn/r.sx)
          ;; so a body without an ANODE-ctor bridge imports none ⇒ byte-identical (fixed-
          ;; point safe). k.ac1 = acbase, ac2 = acbase+1, ac3 = acbase+2. The i32-field
          ;; unbox uses the INLINE off+16 idiom (no r.u import). w5-emit-uni-call's ANODE
          ;; arm wb-calls these via anode-ctor-fi.
          (when ac? (do (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ac1) 3)  ;; k.ac1 (i32,i32)→i32        typeKey + 1 slot
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ac2) 4)  ;; k.ac2 (i32,i32,i32)→i32    typeKey + 2 slots
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ac3) 5)  ;; k.ac3 (i32,i32,i32,i32)→i32 typeKey + 3 slots
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ac4) 6)  ;; k.ac4 (i32^5)→i32 typeKey + 4 slots [B6-U5b catch; acbase+3]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ac5) 7)  ;; k.ac5 (i32^6)→i32 typeKey + 5 slots [B6-U6f def; acbase+4]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-amc) 1)  ;; k.amc (i32)→i32 metaHandle→formMap [B6-U6f def meta; acbase+5]
                        (mark-anode-ctor-fi mb acbase)))                 ;; k.ac1 funcidx = acbase
          ;; object-model keystone (B10 GET arm): the GET-family reader BUNDLE
          ;; r.cp/r.g/r.t/r.c (contains_p/get/nth/count) — appended LAST (after k.ac1-3)
          ;; so a body without a GET arm imports none ⇒ byte-identical (fixed-point
          ;; safe). Base funcidx = ombase: r.cp=ombase, r.g=ombase+1, r.t=ombase+2,
          ;; r.c=ombase+3 (the emit arm computes each reader's funcidx by that offset
          ;; off objmodel-arm-fi, which marks ombase). contains_p/get/nth are
          ;; (i32,i32)→i32 (type 3); count is (i32)→i32 (type 1). The KEY/INDEX marshal
          ;; uses the EXISTING u.f1 (no new import). GATE-guarded recognizer (om?=false
          ;; by default → this never fires → byte-identical until the integrator flips).
          (when om? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-cp) 3)   ;; r.cp runtime_contains_p (i32,i32)→i32  [ombase+0]
                        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-g) 3)    ;; r.g  runtime_get        (i32,i32)→i32  [ombase+1]
                        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-t) 3)    ;; r.t  runtime_nth        (i32,i32)→i32  [ombase+2]
                        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-c) 1)    ;; r.c  runtime_count      (i32)→i32      [ombase+3]
                        ;; wave-6 lane K: the kernel key codec — __vs-toKeyOff native (w6k-emit-key-off)
                        (vs.jit.wasm-builder/import-func mb (ra-k) (w6k-ra-tkn) 2)  ;; k.tkn (f64)→i32       [ombase+4]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (w6k-ra-tks) 3)  ;; k.tks (i32,i32)→i32   [ombase+5]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (w6k-ra-tkb) 1)  ;; k.tkb (i32)→i32       [ombase+6]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (w6k-ra-tkz) 0)  ;; k.tkz ()→i32          [ombase+7]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (w6k-ra-tkr) 1)  ;; k.tkr (i32)→i32       [ombase+8]
                        (mark-objmodel-arm-fi mb ombase)))               ;; reader-bundle BASE funcidx = ombase
          ;; Target-B B7: r.cn/r.ci (runtime_core_name/is_core_id) — appended LAST
          ;; (after r.cp/g/t/c) so a body without a core-name leaf imports none ⇒
          ;; byte-identical (fixed-point safe). r.cn = cnbase, r.ci = cnbase+1. Both
          ;; (i32)→i32 (type 1). DEFAULT-ON per-body (cn?=true when the body calls a
          ;; recognized core-name leaf) — no handle risk: the operand is an INT32 id_off.
          (when cn? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-cn) 1)   ;; r.cn runtime_core_name  (i32)→i32  [cnbase]
                        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ci) 1)   ;; r.ci runtime_is_core_id (i32)→i32  [cnbase+1]
                        (mark-corename-fi mb cnbase)))                   ;; r.cn funcidx = cnbase
          ;; Target-B B2/S3: r.sf (runtime_is_slab_form) — appended LAST (after r.cn/ci)
          ;; so a body without a form-read leaf imports none ⇒ byte-identical. (i32)→i32.
          (when sf? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-sf) 1)   ;; r.sf runtime_is_slab_form (i32)→i32 [sfbase]
                        (mark-slabform-fi mb sfbase)))                   ;; r.sf funcidx = sfbase
          ;; Target-B B5: r.un (runtime_unintern) — appended LAST (after r.sf) ⇒ byte-identical
          ;; when absent. (i32)→i32 (id_off → STRING|NIL block offset). io.r.un already plumbed.
          (when un? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-un) 1)   ;; r.un runtime_unintern (i32)→i32 [unbase]
                        (mark-unintern-fi mb unbase)))                   ;; r.un funcidx = unbase
          ;; #30 B2/B6 fn-node ctors: k.fnn/fna/fnm — appended LAST (after r.un), gated on ac?.
          ;; Reuse existing wuni functypes by arg count: fnn 2-arg=type3, fnm 3-arg=type4, fna
          ;; 4-arg=type5. fncbase = k.fnn funcidx; fna=+1, fnm=+2. w5-emit-anode-ctor's fn arms
          ;; wasm-buffer-call these via fn-ctor-fi. (A body without a fn-ctor still imports them
          ;; when ac? — harmless unused imports; keeps the accounting one gate.)
          (when ac? (do (vs.jit.wasm-builder/import-func mb (ra-k) (ra-fnn) 3)  ;; k.fnn (i32,i32)→i32          [fncbase]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-fna) 5)  ;; k.fna (i32^4)→i32            [fncbase+1]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-fnm) 4)  ;; k.fnm (i32,i32,i32)→i32      [fncbase+2]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-uz)  1)  ;; k.uz  (i32)→i32 nil-safe i32n unbox [fncbase+3]
                        (mark-fn-ctor-fi mb fncbase)))                   ;; k.fnn funcidx = fncbase
          ;; Target-B B3 WAVE-9: the 7-reader str block (appended LAST, after the fnc block).
          ;; Same readers + functype shapes as strfn-module-for (su 3-arg=type4; sw/sc/ew/ic
          ;; 2-arg=type3; mm/je 1-arg=type1). The widened w5-emit-call arms wasm-buffer-call these via
          ;; str-fi (+0 su · +1 sw · +2 mm · +3 sc · +4 ew · +5 ic · +6 je); box_i32 is
          ;; the frozen r.bi at funcidx 0 (no import needed here).
          (when strop? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-su) 4)  ;; r.su subs          (i32,i32,i32)→i32 [strbase]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-sw) 3)  ;; r.sw starts_with_p (i32,i32)→i32     [strbase+1]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-mm) 1)  ;; r.mm munge         (i32)→i32         [strbase+2]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-scf) 3) ;; r.scf str_flat (LEAF concat; uni consumers are leaf-only) [strbase+3]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ew) 3)  ;; r.ew ends_with_p   (i32,i32)→i32     [strbase+4]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ic) 3)  ;; r.ic includes_p    (i32,i32)→i32     [strbase+5]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-je) 1)  ;; r.je json_str_escape (i32)→i32       [strbase+6]
                           (mark-str-fi mb strbase)))                      ;; r.su funcidx = strbase
          ;; Target-B B14: the reader-control ctor block (appended LAST, after the str
          ;; block). k.kw/ws/wd → knc keywordCreateOff/wrapSymOff/wrapDerefAwaitOff;
          ;; the w5-emit-reader-ctor arms wasm-buffer-call these via reader-ctor-fi.
          (when rdc? (do (vs.jit.wasm-builder/import-func mb (ra-k) (ra-kw) 3)  ;; k.kw keywordCreateOff (i32,i32)→i32 [rdcbase]
                         (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ws) 3)  ;; k.ws wrapSymOff       (i32,i32)→i32 [rdcbase+1]
                         (vs.jit.wasm-builder/import-func mb (ra-k) (ra-wd) 1)  ;; k.wd wrapDerefAwaitOff (i32)→i32    [rdcbase+2]
                         (mark-reader-ctor-fi mb rdcbase)))               ;; k.kw funcidx = rdcbase
          ;; W1/W2 keystone: the cursor byte-op block (appended LAST, after rdc).
          ;; The w5-emit-call cursor arms wasm-buffer-call these via w5-cursor-fi (env).
          (when cur? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-pb) 3)  ;; r.pb runtime_cursor_peek_byte    (i32,i32)→i32 [curbase]
                         (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ab) 1))) ;; r.ab runtime_cursor_advance_byte (i32)→i32     [curbase+1]
          ;; W1 eq-arm: r.qe (appended LAST, after the cursor block).
          (when eq? (vs.jit.wasm-builder/import-func mb (ra-r) (ra-qe) 3))      ;; r.qe runtime_str_eq_p (i32,i32)→i32 [eqbase]
          ;; U45′: call7 / call8 — appended LAST (after r.qe); functypes 9/10 exist only in the wide table (w7?).
          (when w7? (do (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d7) 9)    ;; u.d7 (i32^8)→i32 (a0..a6, nameOff) [w7base]
                        (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d8) 10))) ;; u.d8 (i32^9)→i32 (a0..a7, nameOff) [w7base+1]
          (when gv? (vs.jit.wasm-builder/import-func mb (ra-h) (ra-getv) 1))     ;; h.V getvar (nameOff)→off [gvbase] (L-ACT2-GAPS)
          (vs.jit.wasm-builder/wuni-import-section-end mb ipos))
        (vs.jit.wasm-builder/func-section-many mb [tidx])  ;; $entry : (i32^arity)→i32
        (vs.jit.wasm-builder/export-func-at mb (+ gvbase (if gv? 1 0)))  ;; $entry funcidx (after … + rdc + cursor + eq + U45′ call7/8 + h.V blocks)
        ;; WIDE code framing (5-byte padded-LEB sizes) so a >127B body emits.
        (vs.jit-wasm/wuni-mark-scan-base mb fn)         ;; B8: scan arm scratch-local base (no-scan body: harmless)
        (vs.jit-wasm/wuni-mark-numbox-scratch mb fn)    ;; B4: numbox f64 scratch index (the LAST declared local)
        (vs.jit-wasm/mark-refslot-nilnorm mb true) ;; b12-gen20 ARMED (wall-3 re-bake): nullable-ref slots normalize NIL → 0
        (let [positions (vs.jit-wasm/wuni-code-begin mb (vs.jit-wasm/wuni-local-bytes mb fn))]
          ;; fn-level tail recur (recur to the params, not inside an explicit loop)
          ;; → wrap the body in a wasm loop and tail-walk it (mirrors w4-module-for):
          ;; recur lowers to local.set params + br 0. All loop-carried values are
          ;; offsets (w6-mt-host), so an offset-only recur (e.g. (recur hash (next s)))
          ;; emits; a counter recur (recur (+ i 1)) still gaps (i is an offset param).
          (if (__vs-w4-contains-recur fn)
            ;; loop RESULT byte = a real wasm valtype (offsets are i32 0x7f); the
            ;; tail-walk's rmt stays the w6-mt-host SEMANTIC tag (so branch values
            ;; type+coerce as offsets). w6-valtype maps 0xF0 → 0x7f.
            (do (vs.jit-wasm/w5-loop-open mb (vs.jit-wasm/w6-valtype (vs.jit-wasm/w6-mt-host)))
                (vs.jit-wasm/w5-emit-tail mb (ir-body fn)
                                          (vs.jit-wasm/w5-wide-env (vs.jit-wasm/w5-eq-arm-env (vs.jit-wasm/w5-cursor-env (vs.jit-wasm/w5-getvar-env (vs.jit-wasm/wuni-param-env mb fn) (if gv? gvbase -1)) (if cur? curbase -1)) (if eq? eqbase -1)) (if w7? w7base -1))
                                          (vs.jit-wasm/w6-mt-host) 0 (vs.jit-wasm/w4-param-slots arity))
                (vs.jit.wasm-builder/wasm-buffer-end mb))
            (vs.jit-wasm/w5-emit-as mb (ir-body fn)
                                    ;; sentinel'd env: calls type as offsets; + the getvar/cursor/eq funcidx channels
                                    (vs.jit-wasm/w5-wide-env (vs.jit-wasm/w5-eq-arm-env (vs.jit-wasm/w5-cursor-env (vs.jit-wasm/w5-getvar-env (vs.jit-wasm/wuni-param-env mb fn) (if gv? gvbase -1)) (if cur? curbase -1)) (if eq? eqbase -1)) (if w7? w7base -1))
                                    (vs.jit-wasm/w6-mt-host)))
          (vs.jit-wasm/wuni-code-end mb positions))
        :emitted))))

;; ── wmulti-module-for — MULTI-ARITY arity-dispatch $entry (T6) ──────────────
;; A (defn f ([a] …) ([a b] …)) is a params==null IRFn whose BODY is the arities
;; vector; every fixed-arity frame computes param-count→0, frames a 0-param
;; $entry, then gaps on the arities vector (the §Target-A tail T6 gap, all 8
;; multi-arity core fns). wmulti frames $entry as (i32^(maxArity+1))→i32 — a
;; LEADING argc + maxArity slab-offset params — and dispatches on argc, emitting
;; each arity body via the SAME uni host-call walk the fixed-arity wuni frame
;; uses (the arity bodies are uni-shaped: let/if/loop over host calls + interop).
;; Analyzer slot s of every param / body-local remaps to wasm index s+1 (argc
;; occupies wasm 0) via mb._slotRemap, now honored on read AND on let/loop/recur
;; local-set (the windex fix). A self-call to a sibling arity
;; ((vs-get coll k nil) from the 2-arity) redispatches to $entry with a prepended
;; argc (w5-emit-self-call's multi arm). Gated params==null → no fixed-arity
;; module's bytes change → Stage-3 fixed-point holds (fixed-point safe by
;; construction). Import frame is BYTE-IDENTICAL to wuni-module-for; only the
;; $entry signature (maxArity+1), the dispatch body, and the remap/self state differ.

;; max param count across the arities (the $entry value-param width).
(defn wmulti-max-arity [fn]
  (let [n (arity-count fn)]
    (loop [i 0 m 0]
      (if (< i n)
        (recur (inc i) (let [pc (param-count (arity-nth fn i))] (if (> pc m) pc m)))
        m))))

;; max analyzer slot used by ANY arity (param slots + body let/loop local slots),
;; under the sentinel'd uni env so a let-bound call result types as an offset.
(defn wmulti-max-slot [fn]
  (let [n (arity-count fn)]
    (loop [i 0 m -1]
      (if (< i n)
        (let [arity (arity-nth fn i)
              pc    (param-count arity)
              ;; 2026-09-25 (THE LINK, gen-1): the U31 twins, not [] / count / nth — w5-collect-pairs's let arm hands its
              ;; accumulator back through -vnth, i.e. as an INT32 box around the handle; the twins' frame reads see
              ;; through the box, core's `count` refused it (MEASURED: core.vs's first multi-arity def, `program/cnt` unreachable).
              pairs (vs.jit-wasm/w5-collect-pairs (ir-body arity) (vs.jit-wasm/-wuni-param-env-compute arity) (vs.jit-wasm/-vempty))
              am    (loop [j 0 mm (- pc 1)]
                      (if (< j (vs.jit-wasm/-vcount pairs))
                        (recur (inc j) (let [s (vs.jit-wasm/-vnth (vs.jit-wasm/-vnth pairs j) 0)] (if (> s mm) s mm)))
                        mm))]
          (recur (inc i) (if (> am m) am m)))
        m))))

;; declared (non-param) locals: wasm (maxArity+1)..(maxSlot+1), TYPED (P49).
;; The maxArity+1 function params (argc + maxArity values) occupy wasm 0..maxArity;
;; any analyzer slot s with s+1 > maxArity (a body let/loop local) gets a declared
;; local here. A lower-arity body local whose s+1 ≤ maxArity reuses a param local
;; (mutually-exclusive dispatch arms, params all i32) → no extra declaration.
;;
;; P49 (Tier-2 f64/i32 local-type fix): the old all-i32 decl vector miscompiled any
;; arity body with an f64 loop var — the arm emit rides the SAME typed walk the
;; wuni frame uses (w5-loop-mts types `(loop [i 0 …] … (recur (+ i 1) …))` f64, the
;; init emits f64.convert) but the local was DECLARED i32 → "local.set[0] expected
;; type i32, found f64.convert_i32_s" (the permanent core/vs-get-in cluster
;; exclusion). Now: mirror wuni-local-bytes — collect [slot mt] pairs PER ARITY
;; under the SAME env the arm emit uses (wuni-param-env, demote-set embedded), map
;; each to its wasm valtype, and JOIN across arities. Within one arity the demote
;; fixpoint already guarantees a single valtype per slot (the wuni invariant), so
;; the join only rejects genuine CROSS-arity conflicts: a slot typed f64 in one
;; arity and i32-valtype in another, or an f64 local landing on a shared PARAM
;; wasm local — both gap (defer to the JS arm; both were emit-invalid miscompiles
;; before). A multi member whose pairs are all i32-valtype produces the identical
;; all-i32 vector → every currently-framing multi member is BYTE-IDENTICAL
;; (fixed-point safe by construction: an f64-typed pair implied an f64 store into
;; an i32 decl, which could never have validated into the cluster).
(defn wmulti-vec-set [v i x]
  (loop [k 0 out []]
    (if (< k (count v))
      (recur (inc k) (conj out (if (= k i) x (nth v k))))
      out)))
(defn wmulti-local-bytes [f max-arity max-slot]
  (let [cnt (+ (- max-slot max-arity) 1)
        n   (arity-count f)
        ;; index k ↔ analyzer slot (max-arity + k) ↔ wasm local (max-arity + k + 1).
        ;; 0 = unseen (defaults i32 — the w5-pairs-get default, matching w4-body-
        ;; local-bytes' "stray gap in the range gets an unused i32").
        joined
        (loop [i 0 v (vs.jit-wasm/w5-vec-fill cnt 0)]
          (if (< i n)
            (let [arity (arity-nth f i)
                  pairs (vs.jit-wasm/w5-collect-pairs (ir-body arity) (vs.jit-wasm/-wuni-param-env-compute arity) (vs.jit-wasm/-vempty))]   ;; U31 twins (see wmulti-max-slot)
              (recur (inc i)
                     (loop [j 0 vv v]
                       (if (< j (vs.jit-wasm/-vcount pairs))
                         (let [slot (vs.jit-wasm/-vnth (vs.jit-wasm/-vnth pairs j) 0)
                               vt   (vs.jit-wasm/w6-valtype (vs.jit-wasm/-vnth (vs.jit-wasm/-vnth pairs j) 1))]
                           (if (< slot max-arity)
                             ;; body local reusing a PARAM wasm local (slot+1 ≤ maxArity,
                             ;; always i32): an f64 there cannot redeclare the param → gap.
                             (if (= vt 0x7f) (recur (inc j) vv) (vs.jit-wasm/__vs-w-gap))
                             (let [k   (- slot max-arity)
                                   cur (nth vv k)]
                               (if (or (= cur 0) (= cur vt))
                                 (recur (inc j) (wmulti-vec-set vv k vt))
                                 (vs.jit-wasm/__vs-w-gap)))))         ;; cross-arity valtype conflict → defer
                         vv))))
            v))
        v0 (loop [i 0 v []]
             (if (< i cnt)
               (recur (inc i) (conj v (let [b (nth joined i)] (if (= b 0) 0x7f b))))
               v))]
    ;; LANE B4: the ONE f64 numbox scratch, appended LAST (wasm index maxSlot+2 —
    ;; params occupy 0..maxArity, declared locals (maxArity+1)..(maxSlot+1)).
    ;; Same reservation wuni-local-bytes makes; see w5-emit-box-num-runtime.
    ;; W1 host-cut (w1r): + ONE i32 truthiness scratch (numbox+1 = maxSlot+3),
    ;; mirroring wuni-local-bytes — w5-emit-test's NATIVE truthiness decode.
    (conj (conj v0 0x7c) 0x7f)))

;; mb._slotRemap: analyzer slot s → wasm idx s+1 (argc at wasm 0), for 0..maxSlot.
(defn wmulti-set-remap [mb max-slot]
  (__vs-w-mb-fn-begin mb)
  (loop [s 0] (when (<= s max-slot) (__vs-w-mb-set-remap mb s (+ s 1)) (recur (inc s)))))

;; argc dispatch: nested (if (i32.eq argc pc_i) <arity_i body> <else>); a trailing
;; unreachable traps an argc matching no arity (the JS arm's "Wrong arity" throw).
(defn wmulti-emit-arm [mb fn i n gvfi curfi eqfi]
  (if (< i n)
    (let [arity (arity-nth fn i)
          pc    (param-count arity)]
      (vs.jit.wasm-builder/local-get mb 0)                  ;; argc
      (vs.jit.wasm-builder/i32-const mb pc)
      (vs.jit.wasm-builder/i32-eq mb)
      (vs.jit.wasm-builder/if-result-i32 mb)
      ;; P50/W1: gvfi/curfi/eqfi ride each arity env too (identity at -1 — the
      ;; standalone wmulti frame passes -1, so its bytes are unchanged).
      (vs.jit-wasm/w5-emit-as mb (ir-body arity) (vs.jit-wasm/w5-eq-arm-env (vs.jit-wasm/w5-cursor-env (vs.jit-wasm/w5-getvar-env (vs.jit-wasm/-wuni-param-env-compute arity) gvfi) curfi) eqfi) (vs.jit-wasm/w6-mt-host))
      (vs.jit.wasm-builder/wasm-buffer-else mb)
      (wmulti-emit-arm mb fn (inc i) n gvfi curfi eqfi)
      (vs.jit.wasm-builder/wasm-buffer-end mb)
      :ok)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)))                 ;; unreachable — argc matched no arity

;; OR a conditional-import check across every ARITY BODY. The has-* walkers read
;; (irGet node "body") and walk it; for the MULTI node that body is the bare
;; arities VECTOR (getTypeName → null → the walk stops immediately → false for
;; every arity). Each arity, by contrast, IS an IRFn whose "body" is a real node,
;; so the per-arity walk sees the nil/bool literals + .map/reduce closures. idx:
;; 0=nilbool 1=mapcap 2=reduce 3=mcn 4=predcall.
(defn wmulti-cond [fn idx]
  (let [n (arity-count fn)]
    (loop [i 0]
      (if (< i n)
        (let [a   (arity-nth fn i)
              hit (cond (= idx 0) (wbh-nilbool a)
                        (= idx 1) (wbh-mapcap a)
                        (= idx 2) (wbh-reduce a)
                        (= idx 3) (wbh-mcn a)
                        (= idx 4) (wbh-predcall a)
                        :else     (__vs-w-body-has-paramcall a))]   ;; idx 5: higher-order (f acc x)
          (if hit true (recur (inc i))))
        false))))

(defn wmulti-module-for [mb fn]
  (if (not (ir-params-nil? fn))
    (vs.jit-wasm/__vs-w-gap)                                ;; fixed-arity → JS arm (the fixed-arity frames serve it; fixed-point safe)
    (let [maxa    (wmulti-max-arity fn)
          maxslot (wmulti-max-slot fn)
          tidx    (wuni-arity-typeidx (+ maxa 1))           ;; $entry : (i32^(maxArity+1))→i32 (argc + maxArity)
          mc?   (wmulti-cond fn 1)
          r1?   (wmulti-cond fn 2)
          mcN?  (wmulti-cond fn 3)
          pc?   (wmulti-cond fn 4)
          nb?   (wmulti-cond fn 0)
          wc?   (wmulti-cond fn 5)                          ;; body has a higher-order param-call (f acc x) → import u.W0..u.W3
          ncond (+ (if mc? 1 0) (if r1? 1 0) (if mcN? 1 0) (if pc? 1 0))
          wcbase  (+ 21 ncond (if nb? 2 0))                 ;; u.W0 funcidx (after r.bn/r.bb)
          entryfi (+ 21 ncond (if nb? 2 0) (if wc? 4 0))]   ;; $entry funcidx (after the conditional u.* + r.bn/r.bb + u.W0..3)
      (if (< tidx 0)
        (vs.jit-wasm/__vs-w-gap)                            ;; maxArity+1 > 7 → JS arm
        (do
          (vs.jit-wasm/mark-host-abi mb)            ;; interop/new arms
          (vs.jit-wasm/uni-mark mb)                     ;; generic-call arm + string/kw intern
          (when nb? (do (vs.jit-wasm/mark-boolbox mb)
                        (vs.jit-wasm/mark-boxfi mb (+ 21 ncond) (+ 22 ncond))))
          ;; multi-arity dispatch state: argc-prepend self-calls + slot→slot+1 remap.
          (wmulti-set-remap mb maxslot)
          (__vs-w-mb-set-multi mb maxa)
          (vs.jit-wasm/mark-self-funcidx mb entryfi)
          (vs.jit.wasm-builder/header mb)
          (wuni-type-section mb false)
          (let [ipos (vs.jit.wasm-builder/wuni-import-section-begin mb (+ 22 ncond (if nb? 2 0) (if wc? 4 0)))]
            (vs.jit.wasm-builder/import-mem  mb (ra-env) (ra-memory) 1 32768)
            (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bi) 1)   ;; 0 box_i32     [FROZEN whost 0-8]
            (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bf) 2)   ;; 1 box_f64
            (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c0) 3)   ;; 2 ic0
            (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c1) 4)   ;; 3 ic1
            (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c2) 5)   ;; 4 ic2
            (vs.jit.wasm-builder/import-func mb (ra-h) (wh-gp) 3)   ;; 5 ig
            (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n0) 1)   ;; 6 in0
            (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n1) 3)   ;; 7 in1
            (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n2) 4)   ;; 8 in2
            (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d0) 1)   ;; 9  u.d0
            (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d1) 3)   ;; 10 u.d1
            (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d2) 4)   ;; 11 u.d2
            (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d3) 5)   ;; 12 u.d3
            (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d4) 6)   ;; 13 u.d4
            (vs.jit.wasm-builder/import-func mb (ra-u) (wu-tr) 1)   ;; 14 u.tr
            (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d5) 7)   ;; 15 u.d5
            (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d6) 8)   ;; 16 u.d6
            (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vc) 0)   ;; 17 vec_create
            (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vj) 3)   ;; 18 vec_conj_off
            (vs.jit.wasm-builder/import-func mb (ra-u) (wu-m1) 3)   ;; 19 u.m1
            (vs.jit.wasm-builder/import-func mb (ra-u) (wu-mp) 4)   ;; 20 u.mp
            (when mc? (vs.jit.wasm-builder/import-func mb (ra-u) (wu-mc) 4))  ;; 21 u.mc [COND]
            (when r1? (do (vs.jit.wasm-builder/import-func mb (ra-u) (wu-r1) 5)
                          (mark-r1-fi mb (+ 21 (if mc? 1 0)))))
            (when mcN? (do (vs.jit.wasm-builder/import-func mb (ra-u) (wu-mcn) 5)
                           (mark-mcn-fi mb (+ 21 (if mc? 1 0) (if r1? 1 0)))))
            (when pc? (do (vs.jit.wasm-builder/import-func mb (ra-u) (wu-pc) 5)
                          (mark-pc-fi mb (+ 21 (if mc? 1 0) (if r1? 1 0) (if mcN? 1 0)))))
            (when nb? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bn) 1)   ;; r.bn boxNil  [COND]
                          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bb) 1))) ;; r.bb boxBool
            (when wc? (do (vs.jit.wasm-builder/import-func mb (ra-u) (wu-W0) 1)   ;; u.W0 applyval0 (i32)→i32        [COND: higher-order]
                          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-W1) 3)   ;; u.W1 (i32,i32)→i32
                          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-W2) 4)   ;; u.W2 (i32,i32,i32)→i32
                          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-W3) 5)   ;; u.W3 (i32^4)→i32
                          (mark-wcall-fi mb wcbase)))                      ;; u.W0 funcidx = wcbase
            (vs.jit.wasm-builder/wuni-import-section-end mb ipos))
          (vs.jit.wasm-builder/func-section-many mb [tidx])      ;; $entry : (i32^(maxArity+1))→i32
          (vs.jit.wasm-builder/export-func-at mb entryfi)
          ;; B4: numbox f64 scratch = wasm maxSlot+2 (the local wmulti-local-bytes appends LAST)
          (vs.jit-wasm/mark-numbox-scratch mb (+ maxslot 2))
          (let [positions (vs.jit-wasm/wuni-code-begin mb (wmulti-local-bytes fn maxa maxslot))]
            (wmulti-emit-arm mb fn 0 (arity-count fn) -1 -1 -1)   ;; P50/W1: standalone frame — no getvar/cursor/eq import
            (vs.jit-wasm/wuni-code-end mb positions))
          :emitted)))))

;; ── wretclo-module-for — a fn that RETURNS a first-class closure VALUE ────────
;; (defn vs-constantly [x] (fn [& a] x)) — the BODY is a value-position IRFn (the
;; returned closure) that captures the outer locals. The FN_CLOSURE model =
;; "captured env + body"; apply = call the body over the env. We frame a 2-func
;; module: $clo = the closure BODY over (captures…) (dense host env, captures at
;; locals 0..capc-1), $entry = builds the captured-env vec [outer-local@closedOver
;; …] and returns it. A caller applies the closure by invoking $clo over the env
;; (the harness/embedder reads the env vec + calls the exported $clo). Bodies that
;; USE the inner params (vs-partial's (apply f …)) emit a local.get past capc →
;; invalid → validate-or-null rejects (deferred); the capture-only shape
;; (vs-constantly) emits + runs. capc/oarity ≤ 4; captures must be outer params
;; (< oarity). NOT yet general (the inner-param-using closures are follow-ups).
(defn wretclo-module-for [mb fn]
  (let [inner (ir-body fn)]
    (if (not (= (vs.jit-wasm/__vs-w-type-key inner) 0x4e464e20))
      (vs.jit-wasm/__vs-w-gap)                          ;; body not a returned closure → other frames
      (let [capc   (vs.jit-wasm/closed-count inner)
            oarity (param-count fn)]
        ;; SINGLE-capture closures over an outer param (vs-constantly). A multi-capture
        ;; closure needs a captured-env VEC (kernel-native) + the env-decode/apply path
        ;; over it — deferred. Here $entry returns the lone captured value directly and
        ;; $clo is the closure body over that one capture; a caller applies $clo over
        ;; $entry's result. Import-FREE (a trivial capture-return body needs no slab op).
        (if (or (not (= capc 1)) (= oarity 0) (> oarity 4)
                (>= (vs.jit-wasm/closed-at inner 0) oarity)
                (not (vs.jit-wasm/w4-params-dense? fn)))
          (vs.jit-wasm/__vs-w-gap)                       ;; multi-capture / non-param capture / non-dense → defer
          (do
            (vs.jit.wasm-builder/header mb)
            (vs.jit.wasm-builder/type-section-many mb
              [[[0x7f] [0x7f]]                           ;; t0 (i32)→i32        $clo (1 capture)
               [(vs.jit-wasm/w5-vec-fill oarity 0x7f) [0x7f]]])  ;; t1 (i32^oarity)→i32 $entry
            (vs.jit.wasm-builder/func-section-many mb [0 1])     ;; func0=$clo:t0, func1=$entry:t1
            (vs.jit.wasm-builder/export-clo-entry mb 0 1)        ;; export $clo=func0, $entry=func1
            (let [cs (vs.jit.wasm-builder/code-section-begin mb 2)]
              ;; func0 ($clo): the closure body over the single capture (local 0, dense host env).
              (let [b (vs.jit.wasm-builder/func-body-begin mb 0)]
                (vs.jit-wasm/w5-emit-as mb (ir-body inner) (vs.jit-wasm/wretclo-cap-env mb 1) (vs.jit-wasm/w6-mt-host))
                (vs.jit.wasm-builder/func-body-end mb b))
              ;; func1 ($entry): return the single captured outer local (the closure env).
              (let [b (vs.jit.wasm-builder/func-body-begin mb 0)]
                (vs.jit.wasm-builder/local-get mb (vs.jit-wasm/closed-at inner 0))
                (vs.jit.wasm-builder/func-body-end mb b))
              (vs.jit.wasm-builder/code-section-end mb cs))
            :emitted))))))

;; ── hostcall-cf-module-for (host-call CONTROL-FLOW ABI — slab type-byte
;;    dispatch leg) ────────────────────────────────────────────────────────────
;; The control-flow analog of hostcall-module-for. The body is the Phase-G
;; read/write dispatch shape:
;;
;;   (let [tb (__vs-typeByte coll)]
;;     (if (= tb K0) (ARM0 coll [k]) (if (= tb K1) (ARM1 coll [k]) … FALLBACK)))
;;
;; where __vs-typeByte returns a RAW i32 slab type byte and each ARM is a
;; whitelisted JS-registered helper whose RESULT round-trips through knc
;; (int/bool/element/collection). The discriminant `tb` must stay a RAW i32 (so
;; `(= tb K)` lowers to i32.eq), but each ARM's result is the fn's VALUE — a
;; BOXED offset jit knc-decodes. So this frame imports TWO host-fn families:
;;
;;   funcidx 0  h.hf1  (i32,i32)→i32        host-fn call, 1 arg  → BOXED offset
;;   funcidx 1  h.hf2  (i32,i32,i32)→i32     host-fn call, 2 args → BOXED offset
;;   funcidx 2  h.hfi1 (i32,i32)→i32         host-fn call, 1 arg  → RAW i32 (the discriminant)
;;   funcidx 3  $entry (i32^arity)→i32       (AFTER 3 func imports)
;;
;; hf1/hf2 are the SAME boxed host-fn imports hostcall-module-for uses; hfi1 is
;; NEW: the host resolves the helper by nameId, fromVal's the one arg, applies it,
;; and returns the RAW i32 result WITHOUT toVal (the discriminant is an int the
;; `(= tb K)` consumes, not a value-block offset). One i32 local (the `tb`
;; scratch) is declared via (code-begin mb 1); params occupy wasm indices
;; 0..arity-1, so the scratch is at wasm index `arity` (and the analyzer's let
;; bind-slot must equal `arity` — checked, else gap, value-safe).
;;
;; No env.memory / boxers: params arrive as offsets and the result returns as an
;; offset — all marshalling is host-side, exactly like hostcall-module-for. Like
;; whost/hostcall, the import needs the JS host (the helpers are JS BY
;; DEFINITION), so the hostless wasmtime leg is skipped. A NEW 4-import frame, so
;; no existing converted fn's bytes change (fixed-point safe).
(defn ra-hfi1 [] [0x68 0x66 0x69 0x31])    ;; "hfi1" (raw-i32 discriminant host-fn)

(defn hostcall-cf-functypes []
  [[[0x7f]           [0x7f]]    ;; T0 (i32)→i32          arity-1 $entry
   [[0x7f 0x7f]      [0x7f]]    ;; T1 (i32,i32)→i32      hf1 / hfi1 / arity-2 $entry
   [[0x7f 0x7f 0x7f] [0x7f]]])  ;; T2 (i32,i32,i32)→i32  hf2

;; arity → $entry typeidx (1→T0, 2→T1; only arities 1-2 served).
(defn hostcall-cf-arity-typeidx [arity]
  (cond (= arity 1) 0 (= arity 2) 1 :else -1))

;; ARM whitelist — per dispatch fn, the helpers whose RESULT round-trips through
;; knc (int / bool / element / collection). Returns true iff `name` is a
;; sanctioned ARM helper (incl. each fn's fallback leaf). Extend ONLY with a
;; v_jit_wasm_hostcall_test CF-parity case proving the arm round-trips.
(defn hostcall-cf-arm? [name]
  (cond
    ;; vs-count arms (all → int)
    (= name "__vs-hmCount")          true
    (= name "__vs-vecCount")         true
    (= name "__vs-setCount")         true
    (= name "__vs-listCount")        true
    (= name "__vs-countFallback")    true
    ;; vs-contains? arms (all → bool)
    (= name "__vs-hmHasArm")         true
    (= name "__vs-setHasArm")        true
    (= name "__vs-vecHasIdxArm")     true
    (= name "__vs-containsFallback") true
    ;; vs-peek arms (→ element value / nil)
    (= name "__vs-vecPeekArm")       true
    (= name "__vs-listPeekArm")      true
    (= name "__vs-peekFallback")     true
    ;; vs-pop arms (→ collection)
    (= name "__vs-vecPopArm")        true
    (= name "__vs-listPopArm")       true
    (= name "__vs-popFallback")      true
    :else false))

;; An ARM call is an IRCall to a whitelisted ARM helper whose args are all
;; IRLocal at slots 0..arity-1 (the params, in order). Returns true iff so.
(defn hostcall-cf-arm-call? [node arity]
  (and (= (__vs-w-type-key node) 0x4e43414c)
       (hostcall-cf-arm? (__vs-w-callee-name node))
       (= (ir-call-argc node) arity)
       (loop [i 0]
         (if (< i arity)
           (let [a (call-arg node i)]
             (if (and (= (__vs-w-type-key a) 0x4e4c4f43)
                      (= (ir-local-slot a) i))
               (recur (inc i))
               false))
           true))))

;; A dispatch IF node: IRIf whose test is `(= <local bindSlot> <int literal>)`.
;; Returns true iff the test matches; the then/else are validated by the walk.
(defn hostcall-cf-if-test? [node bindSlot]
  (and (= (__vs-w-type-key node) 0x4e494620)
       (let [test (ir-if-test node)]
         (and (= (__vs-w-type-key test) 0x4e43414c)
              (= (call-core-name test) "=")
              (= (ir-call-argc test) 2)
              (let [a0 (call-arg test 0)
                    a1 (call-arg test 1)]
                (and (= (__vs-w-type-key a0) 0x4e4c4f43)
                     (= (ir-local-slot a0) bindSlot)
                     (= (__vs-w-type-key a1) 0x4e4c4954)
                     (= (ir-lit-kind a1) 0)))))))   ;; LIT_INT

;; Recognize the whole IFTREE: each node is either a dispatch IF (then = ARM,
;; else = IFTREE | ARM) bottoming in an ARM-call fallback. Returns true iff the
;; tree is fully a typeByte-dispatch over ARM helpers.
(defn hostcall-cf-iftree? [node bindSlot arity]
  (cond
    (hostcall-cf-arm-call? node arity) true            ;; the fallback (bottom)
    (hostcall-cf-if-test? node bindSlot)
    (and (hostcall-cf-arm-call? (ir-if-then node) arity)
         (hostcall-cf-iftree? (ir-if-else node) bindSlot arity))
    :else false))

;; Recognize the full body: (let [tb (__vs-typeByte coll)] IFTREE), with 1 bind,
;; the init a call to __vs-typeByte over IRLocal slot 0, the bind-slot == arity
;; (so the wasm scratch local lines up), and the let body an ARM-IFTREE.
(defn hostcall-cf-recognize? [fn arity bindSlot body]
  (and (= (__vs-w-type-key body) 0x4e4c4554)
       (= (nbinds body) 1)
       (= bindSlot arity)                              ;; scratch local == wasm index arity
       (let [init (bind-init body 0)]
         (and (= (__vs-w-type-key init) 0x4e43414c)
              (= (__vs-w-callee-name init) "__vs-typeByte")
              (= (ir-call-argc init) 1)
              (let [a0 (call-arg init 0)]
                (and (= (__vs-w-type-key a0) 0x4e4c4f43)
                     (= (ir-local-slot a0) 0)))))
       (hostcall-cf-iftree? (ir-let-body body) bindSlot arity)))

;; emit-arm — push the ARM helper's nameId, then local.get 0 (and local.get 1
;; for arity 2), then call hf<argc> (funcidx 0 for hf1, 1 for hf2). BOXED result.
(defn hostcall-cf-emit-arm [mb node arity]
  (vs.jit.wasm-builder/i32-const mb (__vs-w-callee-intern node))
  (vs.jit.wasm-builder/local-get mb 0)
  (when (= arity 2) (vs.jit.wasm-builder/local-get mb 1))
  (vs.jit.wasm-builder/wasm-buffer-call mb (- arity 1)))        ;; hf1 = funcidx 0, hf2 = funcidx 1

;; emit-iftree — a dispatch IF → local.get bindSlot; i32.const K; i32.eq;
;; if-result i32; <then ARM>; else; <else IFTREE>; end. Bottom = an ARM call.
(defn hostcall-cf-emit-iftree [mb node bindSlot arity]
  (if (= (__vs-w-type-key node) 0x4e494620)
    (do
      (vs.jit.wasm-builder/local-get mb bindSlot)
      (vs.jit.wasm-builder/i32-const-int mb (ir-lit-int (call-arg (ir-if-test node) 1)))
      (vs.jit.wasm-builder/i32-eq mb)
      (vs.jit.wasm-builder/if-result mb 0x7f)
      (hostcall-cf-emit-arm mb (ir-if-then node) arity)
      (vs.jit.wasm-builder/wasm-buffer-else mb)
      (hostcall-cf-emit-iftree mb (ir-if-else node) bindSlot arity)
      (vs.jit.wasm-builder/wasm-buffer-end mb))
    (hostcall-cf-emit-arm mb node arity)))

(defn hostcall-cf-module-for [mb fn]
  (let [arity   (param-count fn)
        body    (ir-body fn)
        tidx    (hostcall-cf-arity-typeidx arity)]
    (if (or (< tidx 0)
            (not (vs.jit-wasm/w4-params-dense? fn)))
      (vs.jit-wasm/__vs-w-gap)                          ;; arity ∉ {1,2} / non-dense → JS arm
      (let [bindSlot (if (and (= (__vs-w-type-key body) 0x4e4c4554)
                              (= (nbinds body) 1))
                       (ir-bind-slot body 0) -1)]
        (if (not (hostcall-cf-recognize? fn arity bindSlot body))
          (vs.jit-wasm/__vs-w-gap)                      ;; not a typeByte-dispatch over ARM helpers
          (let [tbNameId (__vs-w-callee-intern (bind-init body 0))]
            (do
              (vs.jit.wasm-builder/header mb)
              (vs.jit.wasm-builder/type-section-many mb (hostcall-cf-functypes))
              (let [ipos (vs.jit.wasm-builder/import-section-begin mb 3)]
                (vs.jit.wasm-builder/import-func mb (ra-h) (ra-hf1) 1)   ;; 0 hf1  T1 (boxed)
                (vs.jit.wasm-builder/import-func mb (ra-h) (ra-hf2) 2)   ;; 1 hf2  T2 (boxed)
                (vs.jit.wasm-builder/import-func mb (ra-h) (ra-hfi1) 1)  ;; 2 hfi1 T1 (raw i32)
                (vs.jit.wasm-builder/import-section-end mb ipos))
              (vs.jit.wasm-builder/func-section-many mb [tidx])  ;; $entry : (i32^arity)→i32
              (vs.jit.wasm-builder/export-func-at mb 3)          ;; $entry funcidx = 3 (after 3 imports)
              (let [positions (vs.jit.wasm-builder/code-begin mb 1)]  ;; 1 i32 scratch local (tb)
                ;; discriminant: tb = hfi1(typeByteNameId, coll)  [RAW i32]
                (vs.jit.wasm-builder/i32-const mb tbNameId)
                (vs.jit.wasm-builder/local-get mb 0)
                (vs.jit.wasm-builder/wasm-buffer-call mb 2)                  ;; hfi1 (funcidx 2)
                (vs.jit.wasm-builder/local-set mb bindSlot)
                (hostcall-cf-emit-iftree mb (ir-let-body body) bindSlot arity)
                (vs.jit.wasm-builder/code-end mb positions))
              :emitted)))))))

;; ── hostcall-write-module-for (host-call WRITE-dispatch ABI — A-write leg) ────
;; The VARIADIC nil-guarded write-arm analog of hostcall-cf-module-for. The body
;; is the Phase-G write-dispatch shape over a VARIADIC param:
;;
;;   (defn vs-vector [& items]
;;     (let [res (ARM (CTOR) items)]
;;       (if (nil? res) (FALLBACK items) res)))
;;
;; where ARM / CTOR / FALLBACK are WHITELISTED JS-registered helpers whose RESULT
;; round-trips through knc, and `items` is the single variadic rest-param (slot 0,
;; a slab coll OFFSET). A-write probed (2026-06-16): of the seven write-dispatch
;; fns, ONLY vs-vector is parity-SOUND — its result is ALWAYS a VECTOR, and a vec
;; round-trips through eveToKnc ORDER-PRESERVING, while set results make eveToKnc
;; throw ("unsupported eve coll kind: set") and HAMT/ArrayMap results re-order or
;; demote-then-throw. Non-storable items can't cross the offset boundary (toVal
;; throws at the call site), so the tagged-JS-array FALLBACK is unreachable in the
;; wasm path; the wasm arm always returns a real eve vec. So this frame whitelists
;; the vs-vector CTOR/ARM/FALLBACK triple ONLY; any other helper / shape gaps.
;;
;; The `(nil? res)` guard is the ONE new mechanism A-write needs beyond the CF leg:
;; there is NO emit-time-knowable nil constant (`fromVal(0)` throws; `toVal(null)`
;; is a per-CALL runtime sentinel offset), so `(nil? res)` cannot be a baked
;; i32.eq/i32.eqz. It rides a NEW raw-i32 host import h.hnil(off)→i32 (1 iff
;; fromVal(off) is nil), exactly the hfi1 posture (raw i32, NO toVal). The 0-arg
;; CTOR rides a NEW h.hf0(nameId)→i32 (boxed). hf1/hf2 are the SAME boxed host-fn
;; imports the plain hostcall leg uses.
;;
;; ── ABI (import order ⇔ funcidx) ──
;;   funcidx 0  h.hf0  (i32)→i32            host-fn call, 0 helper-args → BOXED offset
;;   funcidx 1  h.hf1  (i32,i32)→i32        host-fn call, 1 helper-arg  → BOXED offset
;;   funcidx 2  h.hf2  (i32,i32,i32)→i32    host-fn call, 2 helper-args → BOXED offset
;;   funcidx 3  h.hnil (i32)→i32            nil-check: fromVal(off) is nil ? 1 : 0  (RAW i32)
;;   funcidx 4  $entry (i32)→i32            (AFTER 4 func imports; the variadic rest-param)
;; No env.memory / boxers: params arrive as offsets, the result returns as an
;; offset — all marshalling host-side, like the other hostcall legs. The import
;; needs the JS host (the helpers are JS BY DEFINITION) so the hostless wasmtime
;; leg is skipped. A NEW 4-import frame: no existing converted fn's bytes change
;; (fixed-point safe). One i32 scratch local (`res`) via (code-begin mb 1); the
;; variadic rest-param occupies wasm index 0, so the scratch is at wasm index 1
;; (and the analyzer's let bind-slot must equal 1 — checked, else gap, value-safe).
(defn ra-hf0 [] [0x68 0x66 0x30])    ;; "hf0" (0-helper-arg boxed host-fn)
(defn ra-hnil [] [0x68 0x6e 0x69 0x6c])    ;; "hnil" (raw-i32 fromVal-is-nil check)

(defn hostcall-write-functypes []
  [[[0x7f]      [0x7f]]      ;; T0 (i32)→i32        hf0 / hnil / arity-1 $entry
   [[0x7f 0x7f] [0x7f]]      ;; T1 (i32,i32)→i32    hf1
   [[0x7f 0x7f 0x7f] [0x7f]]]) ;; T2 (i32,i32,i32)→i32 hf2

;; WHITELIST — the parity-SOUND write-dispatch helper triple. ctor (0-arg) → its
;; arity, arm (2-arg), fallback (1-arg). Extend ONLY with a v_jit_wasm_hostcall_test
;; TEST-E parity case proving the new fn's result round-trips on EVERY reachable
;; input (A-write proved the OTHER six unsound — set/HAMT results break round-trip).
(defn hostcall-write-ctor? [name]     (= name "__vs-eveVectorRaw"))     ;; 0-arg
(defn hostcall-write-arm? [name]      (= name "__vs-conjSlabArm"))      ;; 2-arg
(defn hostcall-write-fallback? [name] (= name "__vs-vectorFallback"))   ;; 1-arg

;; An IRLocal at a given slot (the variadic rest-param at slot 0, or the let-bound
;; res). Returns true iff `node` is an IRLocal with the wanted slot.
(defn hostcall-write-local? [node slot]
  (and (= (__vs-w-type-key node) 0x4e4c4f43)
       (= (ir-local-slot node) slot)))

;; Recognize the full body: (let [res (ARM (CTOR) items)] (if (nil? res)
;; (FALLBACK items) res)), arity 1 (the variadic `items` at slot 0):
;;   - IRLet, 1 bind, bind-slot == 1 (the wasm scratch local index = param-count)
;;   - init = (ARM (CTOR) <local 0>): IRCall to the whitelisted ARM, argc 2, arg0
;;     a 0-arg IRCall to the whitelisted CTOR, arg1 IRLocal slot 0
;;   - body = (if (nil? <local 1>) (FALLBACK <local 0>) <local 1>): IRIf whose
;;     test is (nil? <res>), then a 1-arg IRCall to the whitelisted FALLBACK over
;;     <local 0>, else <res> (IRLocal slot 1)
(defn hostcall-write-recognize? [fn arity bindSlot body]
  (and (= arity 1)
       (= (__vs-w-type-key body) 0x4e4c4554)
       (= (nbinds body) 1)
       (= bindSlot 1)                                  ;; scratch local == wasm index (param-count)
       (let [init (bind-init body 0)]
         (and (= (__vs-w-type-key init) 0x4e43414c)
              (hostcall-write-arm? (__vs-w-callee-name init))
              (= (ir-call-argc init) 2)
              (let [a0 (call-arg init 0)
                    a1 (call-arg init 1)]
                (and (= (__vs-w-type-key a0) 0x4e43414c)
                     (hostcall-write-ctor? (__vs-w-callee-name a0))
                     (= (ir-call-argc a0) 0)
                     (hostcall-write-local? a1 0)))))
       (let [lb (ir-let-body body)]
         (and (= (__vs-w-type-key lb) 0x4e494620)
              (let [test (ir-if-test lb)
                    thn  (ir-if-then lb)
                    els  (ir-if-else lb)]
                (and (= (__vs-w-type-key test) 0x4e43414c)
                     (= (__vs-w-callee-name test) "nil?")
                     (= (ir-call-argc test) 1)
                     (hostcall-write-local? (call-arg test 0) bindSlot)
                     (= (__vs-w-type-key thn) 0x4e43414c)
                     (hostcall-write-fallback? (__vs-w-callee-name thn))
                     (= (ir-call-argc thn) 1)
                     (hostcall-write-local? (call-arg thn 0) 0)
                     (hostcall-write-local? els bindSlot)))))))

(defn hostcall-write-module-for [mb fn]
  (let [arity (param-count fn)
        body  (ir-body fn)]
    (if (or (not (= arity 1))
            (not (vs.jit-wasm/w4-params-dense? fn))
            (not (= (__vs-w-type-key body) 0x4e4c4554))
            (not (= (nbinds body) 1)))
      (vs.jit-wasm/__vs-w-gap)                          ;; not arity-1 / non-dense / not a 1-bind let
      (let [bindSlot (ir-bind-slot body 0)]
        (if (not (hostcall-write-recognize? fn arity bindSlot body))
          (vs.jit-wasm/__vs-w-gap)                      ;; not the whitelisted vs-vector write shape
          (let [init     (bind-init body 0)
                lb       (ir-let-body body)
                armId    (__vs-w-callee-intern init)
                ctorId   (__vs-w-callee-intern (call-arg init 0))
                fbId     (__vs-w-callee-intern (ir-if-then lb))]
            (do
              (vs.jit.wasm-builder/header mb)
              (vs.jit.wasm-builder/type-section-many mb (hostcall-write-functypes))
              (let [ipos (vs.jit.wasm-builder/import-section-begin mb 4)]
                (vs.jit.wasm-builder/import-func mb (ra-h) (ra-hf0) 0)   ;; 0 hf0  T0 (boxed)
                (vs.jit.wasm-builder/import-func mb (ra-h) (ra-hf1) 1)   ;; 1 hf1  T1 (boxed)
                (vs.jit.wasm-builder/import-func mb (ra-h) (ra-hf2) 2)   ;; 2 hf2  T2 (boxed)
                (vs.jit.wasm-builder/import-func mb (ra-h) (ra-hnil) 0)  ;; 3 hnil T0 (raw i32)
                (vs.jit.wasm-builder/import-section-end mb ipos))
              (vs.jit.wasm-builder/func-section-many mb [0])     ;; $entry : (i32)→i32  (T0; variadic rest)
              (vs.jit.wasm-builder/export-func-at mb 4)          ;; $entry funcidx = 4 (after 4 imports)
              (let [positions (vs.jit.wasm-builder/code-begin mb 1)]  ;; 1 i32 scratch local (res)
                ;; res = hf2(armId, hf0(ctorId), local.get 0)   [BOXED arm result]
                (vs.jit.wasm-builder/i32-const mb armId)
                (vs.jit.wasm-builder/i32-const mb ctorId)
                (vs.jit.wasm-builder/wasm-buffer-call mb 0)                 ;; hf0 (funcidx 0) → CTOR result offset
                (vs.jit.wasm-builder/local-get mb 0)               ;; items offset
                (vs.jit.wasm-builder/wasm-buffer-call mb 2)                 ;; hf2 (funcidx 2) → arm result offset
                (vs.jit.wasm-builder/local-set mb bindSlot)        ;; res
                ;; (if (nil? res) (FALLBACK items) res)
                (vs.jit.wasm-builder/local-get mb bindSlot)
                (vs.jit.wasm-builder/wasm-buffer-call mb 3)                 ;; hnil (funcidx 3) → i32 (1 iff nil)
                (vs.jit.wasm-builder/if-result mb 0x7f)
                (vs.jit.wasm-builder/i32-const mb fbId)            ;; FALLBACK nameId
                (vs.jit.wasm-builder/local-get mb 0)               ;; items
                (vs.jit.wasm-builder/wasm-buffer-call mb 1)                 ;; hf1 (funcidx 1) → fallback offset
                (vs.jit.wasm-builder/wasm-buffer-else mb)
                (vs.jit.wasm-builder/local-get mb bindSlot)        ;; res
                (vs.jit.wasm-builder/wasm-buffer-end mb)
                (vs.jit.wasm-builder/code-end mb positions))
              :emitted)))))))

;; ── hostcall-apply-module-for (apply-cluster ABI — variadic single-apply leg) ──
;; The VARIADIC single-`apply` analog of hostcall-module-for. The body is the
;; apply-cluster shape over a single VARIADIC rest-param:
;;
;;   (defn vs-str     [& args] (apply __vs-str args))
;;   (defn vs-println [& args] (apply __vs-println args))
;;
;; i.e. apply a FIXED whitelisted helper to the single variadic rest-collection
;; (slot 0). __vs-w-callee-name of the body is "apply" (apply is not a CORE_NAMES
;; op the w3/w5 arms claim), and arg0 is a bare IRSymRef naming the applied helper,
;; arg1 the IRLocal rest-param. A Phase-1 config-B probe (2026-06-16, 3×) proved
;; BOTH whitelisted fns parity-SOUND over diverse rest-collections (empty / strings
;; / ints / kw+nested-vec+bool+nil / mixed / nested-map): __vs-str's result is
;; ALWAYS a STRING that round-trips through knc, and __vs-println returns nil (the
;; print is a host side-effect in BOTH arms) which round-trips too — so toVal never
;; throws and parity is automatic. Any other applied helper / arity≠1 / non-apply
;; body / non-rest-param arg1 gaps to the JS arm.
;;
;; ── ABI (import order ⇔ funcidx) ──
;;   funcidx 0  h.hfa  (i32,i32)→i32   apply HELPER to the spread rest-coll → BOXED offset
;;   funcidx 1  $entry (i32)→i32       (AFTER 1 func import; the variadic rest-param)
;; hfa takes the helper nameId i32 FIRST, then the rest-coll offset; the host
;; resolves the helper by nameId, fromVal's the rest-coll, SPREADS its elements
;; (count+nth — the spread proven in Phase 1), applies the helper, toVal's the
;; result. No env.memory / boxers: the rest-param arrives as an offset and the
;; result returns as an offset — all marshalling host-side, exactly like the other
;; hostcall legs. The import needs the JS host (the helper is JS BY DEFINITION) so
;; the hostless wasmtime leg is skipped. A NEW 1-import frame, so no existing
;; converted fn's bytes change (fixed-point safe). No scratch locals.
(defn ra-hfa [] [0x68 0x66 0x61])    ;; "hfa" (variadic-apply boxed host-fn)

(defn hostcall-apply-functypes []
  [[[0x7f]      [0x7f]]      ;; T0 (i32)→i32        $entry (the rest-coll offset)
   [[0x7f 0x7f] [0x7f]]])    ;; T1 (i32,i32)→i32    hfa (nameId, restCollOff)

;; WHITELIST — the parity-SOUND apply-cluster helpers, keyed by SHORT symbol name
;; (after the ns slash). __vs-str → STRING result; __vs-println → nil result. Both
;; round-trip on EVERY reachable rest-collection (Phase-1 probe). Extend ONLY with a
;; v_jit_wasm_hostcall_test TEST-F parity case proving the new helper's result
;; round-trips over the diverse rest-collections (NEVER a fn-value-arg helper like
;; __vs-map / a lazy-seq-returning helper like concat — those are out of scope).
(defn hostcall-apply-helper? [name]
  (or (= name "__vs-str")
      (= name "__vs-println")))

;; Recognize the full body: (apply HELPER <local 0>), arity 1 (the single variadic
;; rest-param `args`/`xs` at slot 0):
;;   - IRCall whose callee-name is "apply", argc 2
;;   - arg0 a bare IRSymRef whose SHORT name is a whitelisted helper
;;   - arg1 an IRLocal at slot 0 (the variadic rest-param)
(defn hostcall-apply-recognize? [fn arity body]
  (and (= arity 1)
       (= (__vs-w-type-key body) 0x4e43414c)
       (= (__vs-w-callee-name body) "apply")
       (= (ir-call-argc body) 2)
       (let [a0 (call-arg body 0)
             a1 (call-arg body 1)]
         (and (= (__vs-w-type-key a0) 0x4e53594d)
              (hostcall-apply-helper? (__vs-w-symref-short a0))
              (= (__vs-w-type-key a1) 0x4e4c4f43)
              (= (ir-local-slot a1) 0)))))

(defn hostcall-apply-module-for [mb fn]
  (let [arity (param-count fn)
        body  (ir-body fn)]
    (if (or (not (= arity 1))
            (not (vs.jit-wasm/w4-params-dense? fn))
            (not (= (__vs-w-type-key body) 0x4e43414c)))
      (vs.jit-wasm/__vs-w-gap)                          ;; not arity-1 / non-dense / non-call body
      (if (not (hostcall-apply-recognize? fn arity body))
        (vs.jit-wasm/__vs-w-gap)                        ;; not a whitelisted apply-cluster shape
        (let [helperId (__vs-w-symref-intern (call-arg body 0))]
          (if (< helperId 0)
            (vs.jit-wasm/__vs-w-gap)                    ;; un-interned helper symref → JS arm
            (do
              (vs.jit.wasm-builder/header mb)
              (vs.jit.wasm-builder/type-section-many mb (hostcall-apply-functypes))
              (let [ipos (vs.jit.wasm-builder/import-section-begin mb 1)]
                (vs.jit.wasm-builder/import-func mb (ra-h) (ra-hfa) 1)   ;; 0 hfa T1
                (vs.jit.wasm-builder/import-section-end mb ipos))
              (vs.jit.wasm-builder/func-section-many mb [0])     ;; $entry : (i32)→i32  (T0; variadic rest)
              (vs.jit.wasm-builder/export-func-at mb 1)          ;; $entry funcidx = 1 (after 1 import)
              (let [positions (vs.jit.wasm-builder/code-begin mb 0)]  ;; no scratch locals
                ;; hfa(helperId, local.get 0) → BOXED helper result
                (vs.jit.wasm-builder/i32-const mb helperId)        ;; push the applied-helper nameId
                (vs.jit.wasm-builder/local-get mb 0)               ;; the variadic rest-coll offset
                (vs.jit.wasm-builder/wasm-buffer-call mb 0)                 ;; hfa (funcidx 0)
                (vs.jit.wasm-builder/code-end mb positions))
              :emitted)))))))

;; ── wasm-buffer-cluster-module-for (Lane WB-cluster — the SIBLING-CALLER whole-program
;; host-bridge cluster) ───────────────────────────────────────────────────────
;; wasm-buffer-host-module-for (Lane WB) frames a SINGLE wasm_builder.vs byte-writer over
;; the host WasmBuf; it gaps a writer that COMPOSES another writer — a SIBLING
;; call (e.g. type-section-void → wasm-buffer-byte, i32-const → wasm-buffer-sleb, local-get →
;; wasm-buffer-uleb, if-result-i32 → if-result). wasm-buffer-cluster-module-for is the count-mover
;; PAST that residual: it frames ONE module hosting the entry writer + its
;; transitive sibling closure, exactly as wmf-module-for does for the import-free
;; scalar cluster — but over the host-bridge ABI and at i32 (the writers are
;; (i32^arity)→i32, never f64). The integrator (jit.js _wbClusterClosure +
;; _emitWasmDefBundle) collects the clean transitive sibling closure (entry +
;; every sibling it calls, recursively; null if any member reaches a coreop /
;; collection / interop / f64-param bridge), assigns funcidx i+3 to member i (the
;; 3 host-bridge imports precede the members), sets mb._funcEnv + mb._wbFrame,
;; and calls here. A SIBLING call lowers to a DIRECT `call <funcidx>` (w5-emit-call's
;; :else funcEnv arm, the wasm-buffer-frame i32 sub-case); a bridge call lowers to the
;; imported byte/len/patch (the same Lane-WB arm wasm-buffer-host-module-for uses). NO
;; env.memory import: the writers touch the WasmBuf host-side; the i32 :ok offset
;; the embedder knc-decodes. Determinism: the closure order is fixed by the
;; integrator (discovery order); gen1 ≡ gen2.
;;
;; THE CANONICAL HOST-BRIDGE CLUSTER ABI (import order ⇔ funcidx; MUST match
;; __vs_w_wb_bridge_funcidx in jit.js + the +3 member offset jit.js assigns to
;; mb._funcEnv + w5-emit-call's Lane-WB / cluster arms) ──
;;   funcidx 0  w.b  __vs_wb_byte  (i32 mb, i32 b)        → i32   (type T1)
;;   funcidx 1  w.l  __vs_wb_len   (i32 mb)               → i32   (type T0)
;;   funcidx 2  w.p  __vs_wb_patch (i32 mb, i32 i, i32 b) → i32   (type T2)
;;   funcidx 3..  the cluster members, member i at funcidx i+3
;;   $entry = export of (+ 3 entry-idx)  — the entry member's funcidx
;; The three functypes (T0/T1/T2) serve BOTH the bridges AND the members by
;; arity (a member's typeidx = arity 1→0, 2→1, 3→2 — every writer here is
;; arity 1-3). Reuses wasm-buffer-functypes (Lane WB) verbatim — no new functype.

;; wasm-buffer-cluster-typeidxs — func i (a member) references the arity-keyed type:
;; arity 1→T0(0), 2→T1(1), 3→T2(2). (Mirrors wmf-typeidxs but arity-keyed, since
;; the cluster declares 3 shared functypes, not one-per-fn.)
(defn wasm-buffer-cluster-typeidxs [fns]
  (let [k (count fns)]
    (loop [i 0 v []]
      (if (< i k)
        (let [a (param-count (nth fns i))]
          (recur (inc i) (conj v (cond (= a 1) 0 (= a 2) 1 :else 2))))
        v))))

;; ── 5-byte-reserve section framing (the W-lane size-cap LIFT) ────────────────
;; wasm_builder.vs's code-section-begin / func-body-begin / *-end reserve ONE
;; byte for the section/body size and :overflow past 127 (the documented slice
;; cap — wasm_builder.vs:26 "W-lanes lift via 5-byte reserve"). A multi-body
;; cluster whose total code section or whose largest member body exceeds 127 B
;; (e.g. [i32-const wasm-buffer-sleb] = 144 B, [table-section wasm-buffer-byte wasm-buffer-uleb] = 147 B)
;; CANNOT be framed by the 1-byte path without producing an invalid module (the
;; :overflow placeholder stays 0x00). These helpers ship the documented lift in
;; the cluster framer (NOT touching wasm_builder.vs's 74 forms): reserve a FIXED
;; 5-byte ULEB slot and backpatch it via wasm-buffer-patch-byte (the byte-overwrite bridge,
;; no insertion). A fixed-5 ULEB sets the continuation bit on the first 4 bytes
;; and clears it on the 5th, so ANY size in 0..2^28-1 encodes in exactly 5 bytes
;; the wasm decoder reads back identically — the reserved width never changes,
;; so the bytes after the size are byte-stable regardless of the value (and
;; deterministic: gen1≡gen2). The 4 extra bytes per size field are negligible.

;; wasm-buffer-fix5-patch — overwrite the 5 reserved bytes at `pos` with the fixed-width
;; 5-byte ULEB of n (n in 0..2^28-1; a wasm section/body size never exceeds that
;; for the wb cluster). Each of the first 4 bytes carries 7 payload bits + the
;; 0x80 continuation bit; the 5th carries the top 4 bits with NO continuation.
(defn wasm-buffer-fix5-patch [mb pos n]
  (wasm-buffer-patch-byte mb pos       (bit-or (bit-and n 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ pos 1) (bit-or (bit-and (unsigned-bit-shift-right n 7)  0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ pos 2) (bit-or (bit-and (unsigned-bit-shift-right n 14) 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ pos 3) (bit-or (bit-and (unsigned-bit-shift-right n 21) 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ pos 4) (bit-and (unsigned-bit-shift-right n 28) 0x7f))
  :ok)

;; wasm-buffer-fix5-reserve — emit 5 placeholder bytes for a fixed-width size slot.
(defn wasm-buffer-fix5-reserve [mb]
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)
  :ok)

;; wasm-buffer-code-section-begin5 — like code-section-begin but reserves 5 bytes for the
;; section size. Returns [size-pos content-start]. (The func COUNT stays a plain
;; uleb — k members is small, ≤ 127.)
(defn wasm-buffer-code-section-begin5 [mb nfuncs]
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x0a)          ;; section id: code
  (let [size-pos (wasm-buffer-length mb)]
    (wasm-buffer-fix5-reserve mb)                          ;; 5 size placeholders
    (let [content-start (wasm-buffer-length mb)]
      (vs.jit.wasm-builder/wasm-buffer-uleb mb nfuncs)     ;; func body count
      [size-pos content-start])))

;; wasm-buffer-cluster-body-begin5 — open ONE func body, reserving 5 bytes for the body
;; size and declaring the body's let/loop locals from the per-slot type-byte
;; vector `lb` (the control-region typed-locals path; w5-emit-local-decls run-length-encodes
;; them — 0 groups when lb=[]). Returns [body-size-pos body-start].
(defn wasm-buffer-cluster-body-begin5 [mb lb]
  (let [body-size-pos (wasm-buffer-length mb)]
    (wasm-buffer-fix5-reserve mb)                           ;; 5 body-size placeholders
    (let [body-start (wasm-buffer-length mb)]
      (vs.jit-wasm/w5-emit-local-decls mb lb)      ;; local-decl groups (0 groups when lb=[])
      [body-size-pos body-start])))

;; wasm-buffer-cluster-body-end5 — close the body (emit `end`) + backpatch the 5-byte size.
(defn wasm-buffer-cluster-body-end5 [mb body-positions]
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x0b)            ;; end opcode
  (let [body-size (- (wasm-buffer-length mb) (nth body-positions 1))]
    (wasm-buffer-fix5-patch mb (nth body-positions 0) body-size)))

;; wasm-buffer-code-section-end5 — backpatch the 5-byte code-section size.
(defn wasm-buffer-code-section-end5 [mb positions]
  (let [sz (- (wasm-buffer-length mb) (nth positions 1))]
    (wasm-buffer-fix5-patch mb (nth positions 0) sz)))

(defn wasm-buffer-cluster-module-for [mb fns entry-idx]
  (let [k (count fns)]
    (vs.jit.wasm-builder/header mb)
    (vs.jit.wasm-builder/type-section-many mb (wasm-buffer-functypes))   ;; id 1 — T0/T1/T2 (bridges + members)
    (let [ipos (vs.jit.wasm-builder/import-section-begin mb 3)]  ;; id 2 — the 3 host bridges at funcidx 0/1/2
      (vs.jit.wasm-builder/import-func mb (wasm-buffer-mod) (wasm-buffer-b) 1)     ;; 0 byte  T1 (i32,i32)→i32
      (vs.jit.wasm-builder/import-func mb (wasm-buffer-mod) (wasm-buffer-l) 0)     ;; 1 len   T0 (i32)→i32
      (vs.jit.wasm-builder/import-func mb (wasm-buffer-mod) (wasm-buffer-p) 2)     ;; 2 patch T2 (i32,i32,i32)→i32
      (vs.jit.wasm-builder/import-section-end mb ipos))
    (vs.jit.wasm-builder/func-section-many mb (wasm-buffer-cluster-typeidxs fns))  ;; id 3 — member i : arity-keyed typeidx
    (vs.jit.wasm-builder/export-func-at mb (+ 3 entry-idx))      ;; id 7 — $entry = the entry member (funcidx +3)
    ;; id 10 — k member bodies, framed with 5-byte-reserve sizes (cap-lifted:
    ;; a cluster whose code section or whose largest body exceeds 127 B emits).
    (let [cs (wasm-buffer-code-section-begin5 mb k)]
      (loop [i 0]
        (when (< i k)
          (let [f     (nth fns i)
                arity (param-count f)
                env0  (vs.jit-wasm/w4-param-env f 0x7f)           ;; params at i32 (the (i32^arity)→i32 sig)
                body  (ir-body f)
                pairs (vs.jit-wasm/w5-collect-pairs body env0 (vs.jit-wasm/-vempty))   ;; U31 twins, not [] (the slab leg's pairs are ACCB handles)
                lb    (vs.jit-wasm/w4-body-local-bytes pairs arity)
                b     (wasm-buffer-cluster-body-begin5 mb lb)]             ;; declare THIS member's let/loop locals
            (vs.jit-wasm/w5-emit-as mb body env0 0x7f)            ;; body at i32 — bridges + sibling calls + intrinsics
            (wasm-buffer-cluster-body-end5 mb b))
          (recur (inc i))))
      (wasm-buffer-code-section-end5 mb cs))
    :emitted))

;; ── wasm-buffer-vec-cluster-module-for (Lane WB-vecret — the VECTOR-RETURN sibling-caller
;; combined coll+bridge cluster) ─────────────────────────────────────────────
;; wasm-buffer-cluster-module-for (Lane WB-cluster) frames a sibling-caller whose body
;; stays at i32 (bridges + sibling calls + intrinsics) and returns an i32 (the
;; :ok offset). It GAPS a writer that RETURNS A VECTOR of raw-i32 positions —
;; code-begin / import-section-begin / code-section-begin / func-body-begin all
;; bind RAW i32 locals from the wasm-buffer-length BRIDGE and RETURN
;; [pos0 pos1 …] (an IRVector of those i32 locals). Building that return vector
;; needs the COLLECTION ABI (vec_create + box_i32 each + vec_conj_off) — boxing a
;; raw i32 into a slab block is ALWAYS SOUND (unlike the UNBOX a kernel reader
;; would need, which the prior lane correctly gapped).
;;
;; THE COLLISION FIX wb-cluster lacked: w5-emit-vector/-coll-item (jit_wasm.vs)
;; emit HARDCODED funcidxs — vec_create=0, vec_conj_off=1, box_i32=4 — matching
;; coll-module-for's import order. So the coll ABI MUST sit at funcidx 0-7
;; (FROZEN, identical order to coll-module-for). The host bridges then move to
;; funcidx 8/9/10 (mb._wbBridgeBase=8, set by the integrator; w5-emit-call adds
;; the base to the raw byte/len/patch offset). The cluster MEMBERS follow at
;; funcidx 11+ (mb._funcEnv name→i+11, set by the integrator).
;;
;; THE CANONICAL COMBINED ABI (import order ⇔ funcidx) ──
;;   funcidx 0-7   the FROZEN coll/box ABI (vc/vj/hc/ha/bi/bf/bk/ks) — coll-module-for order
;;   funcidx 8   w.b  __vs_wb_byte  (i32,i32)→i32        [base 8 + offset 0]
;;   funcidx 9   w.l  __vs_wb_len   (i32)→i32            [base 8 + offset 1]
;;   funcidx 10  w.p  __vs_wb_patch (i32,i32,i32)→i32    [base 8 + offset 2]
;;   funcidx 11.. the cluster members, member i at funcidx i+11
;;   import "env"/"memory" the shared kernel slab (the coll ABI writes the vector there)
;; Import budget: mem 17 + 8 coll ×~6 + 3 bridge ×~6 ≈ 83 B < the 127 B cap.
;; Reuses coll-functypes (T0 ()→i32, T1 (i32,i32)→i32, T2 (i32,i32,i32)→i32,
;; T3 (i32)→i32, T4 (f64)→i32): the bridges + members map onto T1/T2/T3 by arity,
;; the coll imports onto T0-T4 — NO new functype. The members are (i32^arity)→i32
;; (every writer here is arity 1-3); the ENTRY's body returns the vector OFFSET
;; (i32), so $entry is also (i32^arity)→i32. 5-byte-reserve size framing (the
;; vector-build bodies + the cluster code section exceed 127 B). Determinism: the
;; closure order is fixed by the integrator (discovery order); gen1 ≡ gen2.
;; member i (a writer) references the coll-functype arity-keyed type:
;; arity 1→T3(3), 2→T1(1), 3→T2(2) (the same mapping cfn-arity-typeidx uses).
(defn wasm-buffer-vec-cluster-typeidxs [fns]
  (let [k (count fns)]
    (loop [i 0 v []]
      (if (< i k)
        (let [a (param-count (nth fns i))]
          (recur (inc i) (conj v (cfn-arity-typeidx a))))
        v))))

(defn wasm-buffer-vec-cluster-module-for [mb fns entry-idx]
  (let [k (count fns)]
    (vs.jit.wasm-builder/header mb)
    (vs.jit.wasm-builder/type-section-many mb (coll-functypes))    ;; id 1 — T0-T4 (coll ABI + bridges + members by arity)
    (let [ipos (vs.jit.wasm-builder/import-section-begin mb 12)]  ;; id 2 — EXACTLY 12: mem(1) + 8 coll + 3 bridge (members are LOCAL funcs, NOT imports)
      (vs.jit.wasm-builder/import-mem  mb (ra-env) (ra-memory) 1 32768) ;; the shared kernel slab
      (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vc) 0)   ;; 0 vec_create   T0
      (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vj) 1)   ;; 1 vec_conj_off T1
      (vs.jit.wasm-builder/import-func mb (ra-k) (ra-hc) 0)   ;; 2 hm_create    T0
      (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ha) 2)   ;; 3 hm_assoc_off T2
      (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bi) 3)   ;; 4 box_i32      T3
      (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bf) 4)   ;; 5 box_f64      T4
      (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bk) 3)   ;; 6 box_key_i32  T3
      (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ks) 3)   ;; 7 box_key_str  T3
      (vs.jit.wasm-builder/import-func mb (wasm-buffer-mod) (wasm-buffer-b) 1)  ;; 8  byte  T1  [base 8 + offset 0]
      (vs.jit.wasm-builder/import-func mb (wasm-buffer-mod) (wasm-buffer-l) 3)  ;; 9  len   T3 (i32)→i32  [base 8 + offset 1]
      (vs.jit.wasm-builder/import-func mb (wasm-buffer-mod) (wasm-buffer-p) 2)  ;; 10 patch T2  [base 8 + offset 2]
      (vs.jit.wasm-builder/import-section-end mb ipos))
    (vs.jit.wasm-builder/func-section-many mb (wasm-buffer-vec-cluster-typeidxs fns))  ;; id 3 — member i : arity-keyed typeidx
    (vs.jit.wasm-builder/export-func-at mb (+ 11 entry-idx))                  ;; id 7 — $entry = entry member (funcidx +11; 8 coll + 3 bridge precede)
    ;; id 10 — k member bodies, 5-byte-reserve sizes (the vector-build bodies +
    ;; the cluster code section exceed 127 B). Each member body is emitted by the
    ;; control-region typed walk at i32: bridges → call 8/9/10 (base 8), sibling calls → call
    ;; i+11 (mb._funcEnv), the IRVector return → w5-emit-vector (coll ABI 0/1/4).
    (let [cs (wasm-buffer-code-section-begin5 mb k)]
      (loop [i 0]
        (when (< i k)
          (let [f     (nth fns i)
                arity (param-count f)
                env0  (vs.jit-wasm/w4-param-env f 0x7f)           ;; params at i32 (the (i32^arity)→i32 sig)
                body  (ir-body f)
                pairs (vs.jit-wasm/w5-collect-pairs body env0 (vs.jit-wasm/-vempty))   ;; U31 twins, not [] (the slab leg's pairs are ACCB handles)
                lb    (vs.jit-wasm/w4-body-local-bytes pairs arity)
                b     (wasm-buffer-cluster-body-begin5 mb lb)]             ;; declare THIS member's let/loop locals
            (vs.jit-wasm/w5-emit-as mb body env0 0x7f)            ;; body at i32 — bridges + sibling calls + vector return
            (wasm-buffer-cluster-body-end5 mb b))
          (recur (inc i))))
      (wasm-buffer-code-section-end5 mb cs))
    :emitted))


;; ── wic-module-for (the #30 L-ANALYZER keystone — import-bearing, co-resident,
;; multi-fn, offset-funcEnv cluster framer) ──────────────────────────────────
;; wuni-module-for frames ONE host-call fn (imports first, $entry after). The
;; analyzer self-host cluster needs N co-resident host-call members so the
;; analyze→analyzeChildren→analyze recursion lowers to intra-module
;; `call <funcidx>` (the FORM_VEC slab offset stays on the wasm stack, never
;; crossing tv/fv). wic = wuni's import layout (frozen base 0-20 + the unioned
;; conditional imports) + wb-vec-cluster's offset-funcEnv multi-body code
;; section, generalized 1→N.
;;
;;   funcidx 0        env.memory (import-mem, no func index)
;;   funcidx 0..K-1   the host imports (K = func-import count = the base 21
;;                    minus env.memory + the unioned conditionals)
;;   funcidx K..K+N-1 the N cluster members (mb._funcEnv name→K+i, via rebase)
;;   $entry           = (+ K entry-idx)
;;
;; The sibling/leaf discriminator is funcEnv membership (per the keystone spec):
;; a sibling (name in _funcEnv) ⇒ __vs-w-call-funcidx ≥ 0 ⇒ direct `call <fx>`
;; (the i32 wb-cluster path, GATED on _wbFrame which wic sets); a leaf (not in
;; _funcEnv) ⇒ fx < 0 ⇒ w5-emit-uni-call → recognized native arm or u.f{argc}
;; import. The per-member self-funcidx re-mark (delta 3 — THE genuinely-new bit)
;; is wic-emit-member's first act: w5-emit-self-call reads one mb-wide
;; _selfFuncidx, so member i's self-call (analyze recursing) must see (+ K i),
;; re-marked before each body. wmf/wb-cluster all FENCE OUT self-recursive
;; members; wic cannot — analyze is self-recursive.

;; apply ONE conditional-import recognizer (idx) to a single fn-node `f`. The
;; has-* walkers read (irGet f "body"); for a SINGLE-arity fn that body is a real
;; node. For a MULTI-arity fn the "body" is the bare arities VECTOR (walk stops →
;; false), so the leaf signal lives in each ARITY's body — exactly wmulti-cond's
;; descent (runtime_abi.vs:1530). The idx→recognizer map mirrors wic-module-for's
;; conditional-import order.
;; ── unit 27 (2026-09-19): THE LEG PICKER FOR THE SIX BODY RECOGNIZERS ──────────
;; A ported `.vs` member with a bridge's own name WINS the $ns tail lookup, so
;; before this row every caller here reached the PORTED walker on both legs. Those
;; walkers read interned ids through `-u5-strget`, and the emitter's runtime has no
;; id->string read at all — MEASURED, 776 keys, none of lookupString /
;; j6LookupString / stringLocalGet / stringSlabGet / unintern — so they are
;; slab-leg-only by construction. carry #21 and #22 died on exactly that, and
;; re-pointing the six $ns entries at the bridges in the compiled seed turned
;; window 160:16 from a 1-second throw into a real emit.
;;
;; The walkers now carry `-wbh-*-slab` names, so `__vs-w-body-has-*` here strips to
;; `runtime.w_body_has_*` (the bridge) with no defn to shadow it and no recursion —
;; the `-wsrn` / `-wcnm` / `-w1istr` pattern, one level up. The wasm leg picks the
;; ported walker; the JS bake keeps the bridge it has always used.
(defn wbh-arrmap [f]
  (if (vs.jit-wasm/-slab-leg?) (vs.jit-wasm/-wbh-arrmap-slab f) (__vs-w-body-has-arrmap f)))
(defn wbh-mcn [f]
  (if (vs.jit-wasm/-slab-leg?) (vs.jit-wasm/-wbh-mcn-slab f) (__vs-w-body-has-mcn f)))
(defn wbh-predcall [f]
  (if (vs.jit-wasm/-slab-leg?) (vs.jit-wasm/-wbh-predcall-slab f) (__vs-w-body-has-predcall f)))
(defn wbh-reduce [f]
  (if (vs.jit-wasm/-slab-leg?) (vs.jit-wasm/-wbh-reduce-slab f) (__vs-w-body-has-reduce f)))
(defn wbh-mapcap [f]
  (if (vs.jit-wasm/-slab-leg?) (vs.jit-wasm/-wbh-mapcap-slab f) (__vs-w-body-has-mapcap f)))
(defn wbh-nilbool [f]
  (if (vs.jit-wasm/-slab-leg?) (vs.jit-wasm/-wbh-nilbool-slab f) (__vs-w6-body-has-nilbool f)))
(defn wic-cond-recog [f idx]
  (cond (= idx 0)  (wbh-mapcap f)
        (= idx 1)  (wbh-reduce f)
        (= idx 2)  (or (wbh-mcn f) (wbh-arrmap f))
        (= idx 3)  (wbh-predcall f)
        (= idx 4)  (wbh-nilbool f)
        (= idx 5)  (__vs-w-body-has-paramcall f)
        (= idx 6)  (vs.jit-wasm/w5-body-has-valuefn f)  ;; idx 6: native since 2026-09-10 (interop-arg closures count; see the walker)
        (= idx 7)  (__vs-w-body-has-symslice f)
        (= idx 8)  (__vs-w-body-has-anode-ctor f)
        (= idx 9)  (__vs-w-body-has-objmodel-arm f)
        (= idx 10) (__vs-w-body-has-corename f)
        (= idx 11) (__vs-w-body-has-formread f)
        (= idx 12) (__vs-w-body-has-unintern f)        ;; idx 12: r.un
        (= idx 13) (__vs-w-body-has-strop f)           ;; idx 13: the B3 str-reader block (WAVE-9)
        (= idx 14) (__vs-w-body-has-reader-ctor f)     ;; idx 14: the B14 rdc block (k.kw/ws/wd)
        (= idx 15) (__vs-w-body-has-big-call f)        ;; idx 15 (P34): a >6-arg static-symref call → import h.Y (applyArr spread)
        (= idx 16) (vs.jit-wasm/w5-body-has-valsym f)  ;; idx 16 (P50): a VALUE-position IRSymRef → import h.V (getvar; .vs-authored walker)
        (= idx 17) (vs.jit-wasm/w5-body-has-cursor f)  ;; idx 17 (W1/W2): a cursor byte-op core-call → import r.pb/r.ab (.vs-authored walker)
        :else      (vs.jit-wasm/w5-body-has-eqarm f))) ;; idx 18 (W1 eq-arm): a 2-arg =/not=/__vs-eqStrict → import r.qe (.vs-authored walker)

;; the recognizer over ONE member: a single-arity member directly; a multi-arity
;; member ORed across its arity bodies (the multi node's own "body" is the arities
;; vector → the recognizer sees nothing).
(defn wic-cond-member [f idx]
  (if (vs.jit-wasm/ir-params-nil? f)
    (let [n (arity-count f)]
      (loop [i 0]
        (if (< i n)
          (if (wic-cond-recog (arity-nth f i) idx) true (recur (inc i)))
          false)))
    (wic-cond-recog f idx)))

;; OR a conditional-import recognizer across EVERY member. idx mirrors the flag
;; order wuni-module-for computes. A member without the leaf contributes nothing
;; → K is the union, byte-stable per fixed member list (fixed-point safe).
(defn wic-cond [fns idx]
  (let [k (count fns)]
    (loop [i 0]
      (if (< i k)
        (if (wic-cond-member (nth fns i) idx) true (recur (inc i)))
        false))))

;; a MULTI-ARITY member (params==null) is framable iff EVERY arity is dense, each
;; arity ≤ 7, AND the dispatcher width (maxArity+1, the leading argc + maxArity
;; value params) is a valid host-ABI typeidx (≤ 7). Models wmulti-module-for's own
;; admit conditions (runtime_abi.vs:1565 `(< tidx 0)` gap on maxArity+1>7, plus the
;; per-arity dense requirement the uni body-walk needs).
(defn wic-multi-framable? [f]
  (let [n (arity-count f)]
    (if (= n 0)
      false
      (if (< (wuni-arity-typeidx (+ (wmulti-max-arity f) 1)) 0)
        false                                          ;; maxArity+1 > 7 → dispatcher untypable
        (loop [i 0]
          (if (< i n)
            (let [a (arity-nth f i)]
              (if (or (not (vs.jit-wasm/w4-params-dense? a))
                      (< (wuni-arity-typeidx (vs.jit-wasm/param-count a)) 0))
                false
                (recur (inc i))))
            true))))))

;; every member must be FRAMABLE: a SINGLE-arity dense fn (arity ≤ 7) OR a
;; MULTI-ARITY fn whose arities are all dense + ≤ 7 with maxArity+1 ≤ 7 (the
;; per-member arity-dispatcher, the #30 multi-arity grounding). A 0-member
;; cluster gaps. (Was wic-all-uni? — single-arity-only; the multi-arity fence
;; is now lifted by routing such members through wmulti's dispatch emit, per the
;; capstone "ground multi-arity" unit.)
(defn wic-all-framable? [fns]
  (let [k (count fns)]
    (if (= k 0)
      false
      (loop [i 0]
        (if (< i k)
          (let [f (nth fns i)]
            (if (vs.jit-wasm/ir-params-nil? f)
              (if (wic-multi-framable? f) (recur (inc i)) false)   ;; multi-arity member
              (if (or (not (vs.jit-wasm/w4-params-dense? f))
                      (< (wuni-arity-typeidx (vs.jit-wasm/param-count f)) 0))
                false
                (recur (inc i)))))                                  ;; single-arity member
          true)))))

;; member i typeidx: a single-arity member is (i32^arity)→i32; a MULTI-arity
;; member's $entry is the arity-dispatcher (i32^(maxArity+1))→i32 (leading argc +
;; maxArity value params), exactly as wmulti-module-for frames its standalone
;; $entry (runtime_abi.vs:1555).
(defn wic-member-typeidx [f]
  (if (vs.jit-wasm/ir-params-nil? f)
    (wuni-arity-typeidx (+ (wmulti-max-arity f) 1))
    (wuni-arity-typeidx (vs.jit-wasm/param-count f))))

(defn wic-member-typeidxs [fns]
  (let [k (count fns)]
    (loop [i 0 v []]
      (if (< i k)
        (recur (inc i) (conj v (wic-member-typeidx (nth fns i))))
        v))))

;; member i local-decl bytes: a single-arity member rides wuni-local-bytes; a
;; multi-arity member rides wmulti-local-bytes (declares wasm (maxArity+1)..
;; (maxSlot+1) i32 locals for the body lets past the dispatcher params).
(defn wic-member-local-bytes [f]
  (if (vs.jit-wasm/ir-params-nil? f)
    (wmulti-local-bytes f (wmulti-max-arity f) (wmulti-max-slot f))
    (vs.jit-wasm/-wuni-local-bytes-compute f)))

;; emit ONE member's body (model wuni-module-for's body emit). BEFORE the body:
;; re-mark _selfFuncidx = the member's own funcidx (+ K i) AND seed the scan base.
;; The body rides wuni-param-env (params as offsets), the tail-loop branch when
;; the member recurs to its params, else the straight host-call walk.
;; emit ONE MULTI-ARITY member's body — the per-member arity-dispatcher (the #30
;; multi-arity grounding). Sets BOTH the per-member self-funcidx (so a self-call
;; to a sibling arity, w5-emit-self-call's multi arm, redispatches to THIS member's
;; own funcidx, not a single mb-wide one) AND the wmulti dispatch state
;; (_multiArity/_multiMaxArity → argc-prepend redispatch; slot→slot+1 remap → argc
;; at wasm 0). Body = the argc-keyed (if (i32.eq argc pc) <arm> …) dispatch, each
;; arm the SAME uni host-call walk wic single-arity members + wmulti standalone use.
(defn wic-emit-multi-member [mb f selffi gvfi curfi eqfi]
  (let [maxa    (wmulti-max-arity f)
        maxslot (wmulti-max-slot f)]
    (wmulti-set-remap mb maxslot)                       ;; slot s → wasm s+1 (argc at 0)
    (__vs-w-mb-set-multi mb maxa)                       ;; argc-prepend self-redispatch + pad width
    (vs.jit-wasm/mark-self-funcidx mb selffi)   ;; THIS member's dispatcher funcidx (K+i)
    (vs.jit-wasm/mark-numbox-scratch mb (+ maxslot 2))       ;; B4: THIS member's numbox f64 scratch (LAST local)
    (wmulti-emit-arm mb f 0 (arity-count f) gvfi curfi eqfi)))

;; emit ONE member's body. A SINGLE-arity member: CLEAR any sticky multi/remap
;; state a prior multi-arity sibling left (the clears make this idempotent +
;; order-independent), re-mark _selfFuncidx = (+ K i), then the wuni body walk.
;; A MULTI-arity member: the arity-dispatcher above.
(defn wic-emit-member [mb f selffi gvfi curfi eqfi]
  (if (vs.jit-wasm/ir-params-nil? f)
    (wic-emit-multi-member mb f selffi gvfi curfi eqfi) ;; multi-arity → per-member dispatcher
    (do
      (__vs-w-mb-clear-multi mb)                        ;; reset sticky wmulti state (set-only bridges)
      (__vs-w-mb-clear-remap mb)                        ;; reset sticky slot remap → identity
      (vs.jit-wasm/mark-self-funcidx mb selffi) ;; delta 3 — member-local self-funcidx
      (vs.jit-wasm/wuni-mark-scan-base mb f)
      (vs.jit-wasm/wuni-mark-numbox-scratch mb f)       ;; B4: THIS member's numbox f64 scratch (LAST local)
      (vs.jit-wasm/mark-refslot-nilnorm mb true) ;; b12-gen20 ARMED (wall-3 re-bake): nullable-ref slots normalize NIL → 0
      ;; P50/W1: seed the getvar/cursor/eq funcidxs onto the member env (each
      ;; env wrapper is the identity at -1 → keyless modules emit byte-identically).
      (if (vs.jit-wasm/__vs-w4-contains-recur f)
        (do (vs.jit-wasm/w5-loop-open mb (vs.jit-wasm/w6-valtype (vs.jit-wasm/w6-mt-host)))
            (vs.jit-wasm/w5-emit-tail mb (ir-body f) (vs.jit-wasm/w5-eq-arm-env (vs.jit-wasm/w5-cursor-env (vs.jit-wasm/w5-getvar-env (vs.jit-wasm/wuni-param-env mb f) gvfi) curfi) eqfi)
                                      (vs.jit-wasm/w6-mt-host) 0 (vs.jit-wasm/w4-param-slots (vs.jit-wasm/param-count f)))
            (vs.jit.wasm-builder/wasm-buffer-end mb))
        (vs.jit-wasm/w5-emit-as mb (ir-body f)
                                (vs.jit-wasm/w5-eq-arm-env (vs.jit-wasm/w5-cursor-env (vs.jit-wasm/w5-getvar-env (vs.jit-wasm/wuni-param-env mb f) gvfi) curfi) eqfi)
                                (vs.jit-wasm/w6-mt-host))))))

;; wic-module-for-impl — the shared cluster framer. `entry-idx` drives the
;; single-"$entry" export (the pre-P16 byte-identical path) when `exports` is
;; nil; when `exports` is non-nil (a vec of [name-byte-vec member-idx] pairs)
;; the module exports EACH named member from ONE module (P16 whole-program wic).
;; Every byte before/after the export section is independent of which export
;; form is chosen, so the single-entry (exports=nil) leg is byte-identical to
;; the original wic-module-for.
(defn wic-module-for-impl [mb fns entry-idx exports]
  (if (not (wic-all-framable? fns))
    (vs.jit-wasm/__vs-w-gap)                            ;; non-dense / arity>7 / maxArity+1>7 / empty → JS arm
    (let [k     (count fns)
          mc?   (wic-cond fns 0)
          r1?   (wic-cond fns 1)
          mcN?  (wic-cond fns 2)
          pc?   (wic-cond fns 3)
          nb?   (wic-cond fns 4)
          wc?   (wic-cond fns 5)
          cl?   (wic-cond fns 6)
          sym?  (wic-cond fns 7)
          ac?   (wic-cond fns 8)
          om?   (wic-cond fns 9)
          cn?   (wic-cond fns 10)
          sf?   (wic-cond fns 11)
          un?   (wic-cond fns 12)
          ncond (+ (if mc? 1 0) (if r1? 1 0) (if mcN? 1 0) (if pc? 1 0))   ;; # conditional u.* before r.bn
          wcbase  (+ 21 ncond (if nb? 2 0))
          clbase  (+ 21 ncond (if nb? 2 0) (if wc? 4 0))
          symbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0))
          acbase  (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0))
          ombase  (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0))
          cnbase  (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0))
          sfbase  (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0))
          unbase  (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0))
          ;; K = total func-imports = the base 21 + ALL the unioned conditionals
          ;; (the SAME accounting as wuni's $entry funcidx — wuni-module-for:1435).
          kfi   (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0))
          ;; #30 B2/B6 fn-node ctors: fncbase = the k.fnn funcidx (the fnc trailing block, gated
          ;; on ac?, after r.un). ktot = TOTAL func-imports incl. fnc — the member funcs + $entry
          ;; shift by 3 when ac?, so rebase-funcenv / import-count / $entry use ktot, not kfi.
          fncbase kfi
          ;; Target-B B3 WAVE-9: the 7-reader str block (union recognizer idx 13), appended
          ;; LAST after the fnc block. strbase = r.su funcidx; ktot includes it.
          strop? (wic-cond fns 13)
          strbase (+ kfi (if ac? 4 0))
          ;; Target-B B14: the rdc reader-ctor block (union recognizer idx 14),
          ;; appended LAST after the str block. rdcbase = k.kw funcidx.
          rdc? (wic-cond fns 14)
          rdcbase (+ kfi (if ac? 4 0) (if strop? 7 0))
          ;; P34: applyArr (h.Y, nameOff+vecOff spread) — the args-VECTOR ABI for a >6-arg
          ;; static `__vs-*` helper call the u.d0..d6 slots can't reach. Appended LAST, after
          ;; the rdc block; gated on union recognizer idx 15 (a >6-arg static-symref call).
          bc? (wic-cond fns 15)
          yabase (+ kfi (if ac? 4 0) (if strop? 7 0) (if rdc? 3 0))
          ;; P50: getvar (h.V, nameOff→valueOff) — the value-position IRSymRef arm's
          ;; host-value fetch. Appended LAST, after h.Y; gated on union recognizer
          ;; idx 16 (a value-position symref in any member body). The funcidx rides
          ;; each member's emit env (w5-getvar-env — a new mb-marker bridge is
          ;; ratchet-blocked).
          gv? (wic-cond fns 16)
          gvbase (+ kfi (if ac? 4 0) (if strop? 7 0) (if rdc? 3 0) (if bc? 1 0))
          ;; W1/W2 keystone: cursor byte-op block (union recognizer idx 17) —
          ;; appended LAST, after h.V. curbase = r.pb funcidx; r.ab = curbase+1.
          ;; The funcidx rides each member's emit env (w5-cursor-env, the P50
          ;; getvar-channel discipline — a new mb-marker bridge is ratchet-blocked).
          cur? (wic-cond fns 17)
          curbase (+ kfi (if ac? 4 0) (if strop? 7 0) (if rdc? 3 0) (if bc? 1 0) (if gv? 1 0))
          ;; W1 eq-arm: r.qe (union recognizer idx 18) — appended LAST, after the
          ;; cursor block. eqbase rides each member's emit env (w5-eq-arm-env, the
          ;; P50 getvar-channel discipline — a new mb-marker bridge is ratchet-blocked).
          eq? (wic-cond fns 18)
          eqbase (+ kfi (if ac? 4 0) (if strop? 7 0) (if rdc? 3 0) (if bc? 1 0) (if gv? 1 0) (if cur? 2 0))
          ktot  (+ kfi (if ac? 4 0) (if strop? 7 0) (if rdc? 3 0) (if bc? 1 0) (if gv? 1 0) (if cur? 2 0) (if eq? 1 0))]
      (do
        (vs.jit-wasm/mark-host-abi mb)            ;; w5-emit-typed interop/new arms
        (vs.jit-wasm/uni-mark mb)                     ;; w5-emit-call generic-call arm + string/kw intern
        (vs.jit-wasm/mark-wb-frame mb)             ;; sibling call → i32 (host-ABI) member path, not f64
        ;; rebase the seam's name→i funcEnv to name→(K+i) — K = ktot (imports incl. fnc).
        (vs.jit-wasm/__vs-w-mb-rebase-funcenv mb ktot)
        (when nb? (do (vs.jit-wasm/mark-boolbox mb)
                      (vs.jit-wasm/mark-boxfi mb (+ 21 ncond) (+ 22 ncond))))
        (vs.jit.wasm-builder/header mb)
        (wuni-type-section mb false)
        (let [ipos (vs.jit.wasm-builder/wuni-import-section-begin mb (+ 1 ktot))]   ;; +1 for env.memory; ktot incl. fnc block
          (vs.jit.wasm-builder/import-mem  mb (ra-env) (ra-memory) 1 32768)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bi) 1)   ;; 0 box_i32
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bf) 2)   ;; 1 box_f64
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c0) 3)   ;; 2 ic0
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c1) 4)   ;; 3 ic1
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-c2) 5)   ;; 4 ic2
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-gp) 3)   ;; 5 ig
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n0) 1)   ;; 6 in0
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n1) 3)   ;; 7 in1
          (vs.jit.wasm-builder/import-func mb (ra-h) (wh-n2) 4)   ;; 8 in2
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d0) 1)   ;; 9  u.d0
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d1) 3)   ;; 10 u.d1
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d2) 4)   ;; 11 u.d2
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d3) 5)   ;; 12 u.d3
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d4) 6)   ;; 13 u.d4
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-tr) 1)   ;; 14 u.tr
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d5) 7)   ;; 15 u.d5
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d6) 8)   ;; 16 u.d6
          (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vc) 0)   ;; 17 vec_create
          (vs.jit.wasm-builder/import-func mb (ra-k) (ra-vj) 3)   ;; 18 vec_conj_off
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-m1) 3)   ;; 19 u.m1
          (vs.jit.wasm-builder/import-func mb (ra-u) (wu-mp) 4)   ;; 20 u.mp
          (when mc? (vs.jit.wasm-builder/import-func mb (ra-u) (wu-mc) 4))
          (when r1? (do (vs.jit.wasm-builder/import-func mb (ra-u) (wu-r1) 5)
                        (mark-r1-fi mb (+ 21 (if mc? 1 0)))))
          (when mcN? (do (vs.jit.wasm-builder/import-func mb (ra-u) (wu-mcn) 5)
                         (mark-mcn-fi mb (+ 21 (if mc? 1 0) (if r1? 1 0)))))
          (when pc? (do (vs.jit.wasm-builder/import-func mb (ra-u) (wu-pc) 5)
                        (mark-pc-fi mb (+ 21 (if mc? 1 0) (if r1? 1 0) (if mcN? 1 0)))))
          (when nb? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bn) 1)
                        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bb) 1)))
          (when wc? (do (vs.jit.wasm-builder/import-func mb (ra-u) (wu-W0) 1)
                        (vs.jit.wasm-builder/import-func mb (ra-u) (wu-W1) 3)
                        (vs.jit.wasm-builder/import-func mb (ra-u) (wu-W2) 4)
                        (vs.jit.wasm-builder/import-func mb (ra-u) (wu-W3) 5)
                        (mark-wcall-fi mb wcbase)))
          (when cl? (do (vs.jit.wasm-builder/import-func mb (ra-u) (wu-C0) 1)
                        (vs.jit.wasm-builder/import-func mb (ra-u) (wu-C1) 3)
                        (vs.jit.wasm-builder/import-func mb (ra-u) (wu-C2) 4)
                        (vs.jit.wasm-builder/import-func mb (ra-u) (wu-C3) 5)
                        (vs.jit.wasm-builder/import-func mb (ra-u) (wu-C4) 6)
                        (mark-mkclo-fi mb clbase)))
          (when sym? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-sn) 1)
                         (vs.jit.wasm-builder/import-func mb (ra-r) (ra-sx) 1)
                         (vs.jit.wasm-builder/import-func mb (ra-r) (ra-kn) 1)
                         (vs.jit.wasm-builder/import-func mb (ra-r) (ra-kx) 1)
                         (mark-symslice-fi mb symbase)))
          (when ac? (do (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ac1) 3)
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ac2) 4)
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ac3) 5)
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ac4) 6)  ;; B6-U5b catch (acbase+3)
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ac5) 7)  ;; B6-U6f def (acbase+4)
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-amc) 1)  ;; B6-U6f def meta (acbase+5)
                        (mark-anode-ctor-fi mb acbase)))
          (when om? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-cp) 3)
                        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-g) 3)
                        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-t) 3)
                        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-c) 1)
                        (vs.jit.wasm-builder/import-func mb (ra-k) (w6k-ra-tkn) 2)  ;; wave-6 lane K: k.tkn/tks/tkb/tkz/tkr [ombase+4..8]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (w6k-ra-tks) 3)
                        (vs.jit.wasm-builder/import-func mb (ra-k) (w6k-ra-tkb) 1)
                        (vs.jit.wasm-builder/import-func mb (ra-k) (w6k-ra-tkz) 0)
                        (vs.jit.wasm-builder/import-func mb (ra-k) (w6k-ra-tkr) 1)
                        (mark-objmodel-arm-fi mb ombase)))
          (when cn? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-cn) 1)
                        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ci) 1)
                        (mark-corename-fi mb cnbase)))
          (when sf? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-sf) 1)
                        (mark-slabform-fi mb sfbase)))
          (when un? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-un) 1)
                        (mark-unintern-fi mb unbase)))
          ;; #30 B2/B6 fn-node ctors: k.fnn/fna/fnm — trailing block (after r.un), gated on ac?.
          ;; Same functypes as wuni (fnn=type3, fna=type5, fnm=type4). fncbase = k.fnn funcidx.
          (when ac? (do (vs.jit.wasm-builder/import-func mb (ra-k) (ra-fnn) 3)  ;; k.fnn (i32,i32)→i32     [fncbase]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-fna) 5)  ;; k.fna (i32^4)→i32       [fncbase+1]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-fnm) 4)  ;; k.fnm (i32,i32,i32)→i32 [fncbase+2]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-uz)  1)  ;; k.uz  (i32)→i32 nil-safe i32n unbox [fncbase+3]
                        (mark-fn-ctor-fi mb fncbase)))                   ;; k.fnn funcidx = fncbase
          ;; Target-B B3 WAVE-9: the 7-reader str block (appended LAST, after the fnc block —
          ;; same readers/functypes/offsets as the wuni block; mark gates the widened arms).
          (when strop? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-su) 4)  ;; r.su subs          [strbase]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-sw) 3)  ;; r.sw starts_with_p [strbase+1]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-mm) 1)  ;; r.mm munge         [strbase+2]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-scf) 3) ;; r.scf str_flat (LEAF concat) [strbase+3]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ew) 3)  ;; r.ew ends_with_p   [strbase+4]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ic) 3)  ;; r.ic includes_p    [strbase+5]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-je) 1)  ;; r.je json_str_escape [strbase+6]
                           (mark-str-fi mb strbase)))                      ;; r.su funcidx = strbase
          ;; Target-B B14: the reader-control ctor block (appended LAST — same
          ;; entries/functypes/offsets as the wuni rdc block).
          (when rdc? (do (vs.jit.wasm-builder/import-func mb (ra-k) (ra-kw) 3)  ;; k.kw keywordCreateOff  [rdcbase]
                         (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ws) 3)  ;; k.ws wrapSymOff        [rdcbase+1]
                         (vs.jit.wasm-builder/import-func mb (ra-k) (ra-wd) 1)  ;; k.wd wrapDerefAwaitOff [rdcbase+2]
                         (mark-reader-ctor-fi mb rdcbase)))               ;; k.kw funcidx = rdcbase
          ;; P34: applyArr spread (h.Y) — LAST import, gated on bc?. Same (i32,i32)→i32
          ;; T3 the wxc frame imports it at (ra-Y).
          (when bc? (do (vs.jit.wasm-builder/import-func mb (ra-h) (ra-Y) 3)     ;; h.Y applyArr (nameOff,vecOff)→off [yabase]
                        (vs.jit-wasm/set-applyarr-fi mb yabase)))
          ;; P50: getvar — gated on gv?. (i32)→i32 = wuni typeidx 1.
          ;; The wext frame imports the same host fn at (ra-getv) funcidx 21.
          (when gv? (vs.jit.wasm-builder/import-func mb (ra-h) (ra-getv) 1))     ;; h.V getvar (nameOff)→off [gvbase]
          ;; W1/W2 keystone: the cursor byte-op block — gated on cur?.
          (when cur? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-pb) 3)   ;; r.pb runtime_cursor_peek_byte    (i32,i32)→i32 [curbase]
                         (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ab) 1))) ;; r.ab runtime_cursor_advance_byte (i32)→i32     [curbase+1]
          ;; W1 eq-arm: r.qe — LAST import, gated on eq?.
          (when eq? (vs.jit.wasm-builder/import-func mb (ra-r) (ra-qe) 3))       ;; r.qe runtime_str_eq_p (i32,i32)→i32 [eqbase]
          (vs.jit.wasm-builder/wuni-import-section-end mb ipos))
        ;; member func declarations + export section. Single entry (exports=nil):
        ;; the pre-P16 "$entry" export at funcidx ktot+entry-idx (BYTE-IDENTICAL).
        ;; Multi (exports non-nil): each named member at funcidx ktot+member-idx.
        (vs.jit.wasm-builder/func-section-many mb (wic-member-typeidxs fns))
        (if (nil? exports)
          (vs.jit.wasm-builder/export-func-at mb (+ ktot entry-idx))
          (vs.jit.wasm-builder/export-funcs-named mb ktot exports))
        ;; PRE-PASS — record funcidx→maxArity for every MULTI-ARITY member, BEFORE
        ;; any body emits, so a sibling call to a multi-arity member (which may
        ;; precede it in source) redispatches (prepend argc + pad). Single-arity
        ;; members register nothing → the sibling-call path stays byte-identical.
        ;; funcidx base is ktot, NOT kfi — the fnc (ac?) + str (strop?) trailing
        ;; import blocks shift every member func; a kfi base made a name-self-
        ;; recursive member call import kfi+i instead of itself (MEASURED: the
        ;; M5-S3 advance+gsm pair emitted `call 23` = kfi+0 where the member sat
        ;; at ktot+0 = 30; the 5 pushed args met a 3-param import type → the
        ;; "expected 1 on stack for fallthru, found 3" invalid module). Latent
        ;; until a cluster had BOTH a trailing block AND name-self-recursion —
        ;; the analyzer's 23 members have neither.
        (loop [i 0]
          (when (< i k)
            (let [f (nth fns i)
                  ;; Z-f13d: key the sentinels at ktot + GLOBAL index, the funcidx
                  ;; the sibling-call funcEnv rebase resolves, NOT ktot + local.
                  ;; In a FULL_FUNCENV non-prefix window local != global (w432:
                  ;; member 468 at LOCAL 36 but calls lower to ktot+468). start is
                  ;; stamped by w_mb_set_func_env_start; 0 on single/prefix emits
                  ;; (local == global) → byte-identical.
                  gidx (+ (vs.jit-wasm/__vs-w-func-env-start mb) i)]
              (if (vs.jit-wasm/ir-params-nil? f)
                (__vs-w-mb-set-func-multimax mb (+ ktot gidx) (wmulti-max-arity f))
                ;; P13: a SINGLE-arity VARIADIC member (`[& rest]`) is framed by wuni as a
                ;; FIXED (i32^pc)→i32 fn (its declared params ARE the fixed+rest args). A
                ;; sibling call with argc ≠ pc breaks it (the rest ABI can't pass a variable
                ;; arg count as fixed params — the vs-assoc-in/vs-first/vs-mapv/vs-filterv
                ;; offenders). Mark it with the sentinel `-100 - pc` (pc = param-count) so
                ;; w5-emit-call routes ONLY the argc ≠ pc calls to the universal call_named
                ;; path (host collects the args into the rest coll). An argc = pc call and
                ;; every non-variadic sibling call stay BYTE-IDENTICAL.
                (when (vs.jit-wasm/ir-variadic? f)
                  (__vs-w-mb-set-func-multimax mb (+ ktot gidx)
                                               (- 0 (+ 100 (vs.jit-wasm/param-count f)))))))
            (recur (inc i))))
        ;; K member bodies — 5-byte-reserve sizes (cluster bodies + section exceed 127 B).
        (let [cs (wasm-buffer-code-section-begin5 mb k)]
          (loop [i 0]
            (when (< i k)
              (let [f  (nth fns i)
                    lb (wic-member-local-bytes f)
                    b  (wasm-buffer-cluster-body-begin5 mb lb)]
                ;; U2(a) (2026-09-10, bake-speed plan): the self funcidx is GLOBAL —
                ;; ktot + start + i, the same gidx the multi-arity sentinel pre-pass
                ;; above keys (Z-f13d) and the funcidx every sibling call resolves
                ;; through the global funcEnv. Before this a body's self-call in a
                ;; non-prefix FULL_FUNCENV window was ktot + LOCAL i, the same byte
                ;; as a funcEnv call to global member i — the 1a/1b collision that
                ;; forced the bake's redundant window cover (each body emitted at two
                ;; local indices so the stitch could derive the reading). start is 0
                ;; on single/prefix emits (S1 probes, S6 clo shards, prefix windows),
                ;; so those stay byte-identical; wu_self_name_off's reverse funcEnv
                ;; lookup now also yields the member's TRUE name in a window.
                (wic-emit-member mb f (+ ktot (+ (vs.jit-wasm/__vs-w-func-env-start mb) i))
                                 (if gv? gvbase -1) (if cur? curbase -1) (if eq? eqbase -1))
                (wasm-buffer-cluster-body-end5 mb b))
              (recur (inc i))))
          (wasm-buffer-code-section-end5 mb cs))
        :emitted))))

;; wic-module-for — the single-"$entry" cluster framer (unchanged public API:
;; export-func-at → "$entry" at funcidx ktot+entry-idx). Byte-identical to the
;; pre-P16 wic-module-for; every existing caller (analyzer cluster, both reader
;; single-entry emits) routes here.
(defn wic-module-for [mb fns entry-idx]
  (wic-module-for-impl mb fns entry-idx nil))

;; wic-module-for-multi — P16 whole-program variant: export N named public
;; entries from ONE module. `exports` = a vec of [name-byte-vec member-idx].
;; Same framing/import/code as the single-entry path; only the export section
;; differs (export-funcs-named instead of export-func-at).
(defn wic-module-for-multi [mb fns exports]
  (wic-module-for-impl mb fns 0 exports))
