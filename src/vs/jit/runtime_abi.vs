;; runtime_abi.vs — the import-bearing JIT module frames and their import ABIs.
;;
;; LAYER: src/vs/jit/runtime_abi.vs — compiler (lang-impl) module,
;; ns vs.jit.runtime-abi. It frames IMPORT-BEARING JIT modules: modules whose
;; body calls runtime, kernel or host exports over the SHARED kernel slab memory.
;; Sibling to wasm_builder.vs (the byte substrate it composes) and jit_wasm.vs
;; (the emit-wat-* / w5-* body emitters it frames).
;;
;; THE FRAMES — each writes header · types · imports · funcs · export · code
;; (wretclo's module has no imports) and returns :emitted, or gaps through
;; vs.jit-wasm/emit-gap:
;;   def-module-for        an IRDef root: an fn init is routed to the frame its
;;                         shape needs, a call init to wext-def-module-for, any
;;                         other init to the def_store frame
;;   decl-module-for       a `(do (def a) (def b) …)` declare root (def_store)
;;   wext-module-for       the host-call fn frame (interop + call-direct u.d0..d8)
;;   wext-root-module-for  the same frame over a non-def root, at arity 0
;;   wext-def-module-for   the same frame plus def_store, for a def with a call init
;;   wxc-module-for        wext plus the collection ABI, the kernel readers, applyArr
;;   wuni-module-for       the UNI frame — through the IR -> DSL backend (vs.wasm.backend, written as bytes by
;;                         vs.wasm.encode); VS_UNI_FRAME=bytes keeps the byte emitter (wuni-module-for-bytes)
;;   wuni-module-for-bytes the universal host-call fn frame's byte emitter, with conditional imports
;;   wmulti-module-for     a multi-arity fn: argc dispatch over the uni import layout
;;   wretclo-module-for    a fn that returns a single-capture closure
;;
;; Import order IS funcidx: the emitter's funcidx constants (jit_wasm.vs wh-fi-* /
;; wext-fi-*, and the marks set below) must match the order each frame writes its
;; imports. Module and field names are short ASCII byte-vectors (ra-*, wh-*, wu-*),
;; which keeps the import sections small.

(ns vs.jit.runtime-abi {:vs/lang true :vs/user-values true})

;; ── IR node readers for this namespace's unqualified call sites ──────────────
;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare body-has-arrmap? body-has-mapcap? body-has-mcn? body-has-predcall? body-has-reduce? wext-def-module-for
  wext-module-for wmulti-module-for wretclo-module-for wuni-module-for wxc-module-for wu-d0 wu-d1 wu-d2 wu-d3
  wu-d4 wu-d5 wu-d6 wu-d7 wu-d8 body-has-nilbool?)

;; Chain-extension declaration (per-form phase 2, gen2 evidence 2026-10-18): mb-set-multi
;; has no defn here by design (see the note at its call site) and none anywhere — the
;; landed builder binds the call to a name-throwing stub (TRIP!vs.jit.runtime-abi/mb-set-multi).
;; Declaring it states exactly that; the migration census could not see it because it only
;; tracked names with a definition later in the file.


(defn ir-body [node] (vs.jit-wasm/irf-body node))
(defn param-count [node] (let [p (vs.jit-wasm/irf-params node)] (if (nil? p) 0 (vs.jit-wasm/ir-count p))))

;; A multi-arity IRFn (params == nil) carries its arities vector as its body.
(defn arity-count [node]
  (let [b (vs.jit-wasm/irf-body node)] (if (nil? b) 0 (vs.jit-wasm/ir-count b))))
(defn arity-nth [node i] (vs.jit-wasm/ir-nth (vs.jit-wasm/irf-body node) i))

(defn ir-params-nil? [node] (nil? (vs.jit-wasm/irf-params node)))

;; mb-set-multi (the multi-arity frame's mark) has no defn here: a call to it
;; resolves by name to the runtime's wbsmu (ground.json, program-runtime.wat).

;; ── funcidx marks: each stores an import's funcidx (`idx | 0`) in its 'WBUF'
;; record slot, where the emitter's readers in vs.jit-wasm find it, and returns
;; nil. The frames' other marks (host-abi, boolbox, boxfi, self-funcidx, …) are
;; vs.jit-wasm defns, called qualified.
(defn mark-r1-fi [mb idx] (when (.-_wbSlab mb) (frame-set-slot-offset mb 28 idx)) nil)   ;; 'WBUF' slot 28 _r1Fi
(defn mark-mcn-fi [mb idx] (when (.-_wbSlab mb) (frame-set-slot-offset mb 21 idx)) nil)   ;; 'WBUF' slot 21 _mcnFi
(defn mark-pc-fi [mb idx] (when (.-_wbSlab mb) (frame-set-slot-offset mb 27 idx)) nil)   ;; 'WBUF' slot 27 _pcFi
(defn mark-mkclo-fi [mb base] (when (.-_wbSlab mb) (frame-set-slot-offset mb 22 base)) nil)   ;; 'WBUF' slot 22 _mkcloFi
(defn mark-wcall-fi [mb base] (when (.-_wbSlab mb) (frame-set-slot-offset mb 47 base)) nil)   ;; 'WBUF' slot 47 _wcallFi
(defn mark-objmodel-arm-fi [mb idx] (when (.-_wbSlab mb) (frame-set-slot-offset mb 26 idx)) nil)   ;; 'WBUF' slot 26 _objmodelArmFi
(defn mark-corename-fi [mb idx] (when (.-_wbSlab mb) (frame-set-slot-offset mb 11 idx)) nil)   ;; 'WBUF' slot 11 _coreNameFi
(defn mark-slabform-fi [mb idx] (when (.-_wbSlab mb) (frame-set-slot-offset mb 37 idx)) nil)   ;; 'WBUF' slot 37 _slabFormFi
(defn mark-unintern-fi [mb idx] (when (.-_wbSlab mb) (frame-set-slot-offset mb 44 idx)) nil)   ;; 'WBUF' slot 44 _uninternFi
(defn mark-symslice-fi [mb idx] (when (.-_wbSlab mb) (frame-set-slot-offset mb 42 idx)) nil)   ;; 'WBUF' slot 42 _symsliceFi
(defn mark-anode-ctor-fi [mb idx] (when (.-_wbSlab mb) (frame-set-slot-offset mb 2 idx)) nil)   ;; 'WBUF' slot 2 _anodeCtorFi
(defn mark-fn-ctor-fi [mb idx] (when (.-_wbSlab mb) (frame-set-slot-offset mb 14 idx)) nil)   ;; 'WBUF' slot 14 _fnCtorFi
(defn mark-reader-ctor-fi [mb idx] (when (.-_wbSlab mb) (frame-set-slot-offset mb 30 idx)) nil)   ;; 'WBUF' slot 30 _readerCtorFi
(defn mark-str-fi [mb idx] (when (.-_wbSlab mb) (frame-set-slot-offset mb 40 idx)) nil)   ;; 'WBUF' slot 40 _strFi

;; ASCII byte-vectors for the import module/field names.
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
(defn ra-bn []     [0x62 0x6e])                      ;; "bn" boxNil  (canonical NIL)
(defn ra-bb []     [0x62 0x62])                      ;; "bb" boxBool (canonical BOOL)
(defn ra-bk []     [0x62 0x6b])                      ;; "bk" box_key_i32
(defn ra-ks []     [0x6b 0x73])                      ;; "ks" box_key_str
;; The fixed-arity ANODE ctors (k.ac1..ac5) — ast-node-ctor-1..5 on the
;; kernel-collections substrate. acN(typeKey, slot0..slotN-1)→off. CONDITIONAL
;; (imported only when a body builds an ANODE through a make-*-node call).
(defn ra-ac1 []    [0x61 0x63 0x31])                 ;; "ac1" ast-node-ctor-1 (typeKey, a0)→off
(defn ra-ac2 []    [0x61 0x63 0x32])                 ;; "ac2" ast-node-ctor-2 (typeKey, a0, a1)→off
(defn ra-ac3 []    [0x61 0x63 0x33])                 ;; "ac3" ast-node-ctor-3 (typeKey, a0, a1, a2)→off
(defn ra-ac4 []    [0x61 0x63 0x34])                 ;; "ac4" ast-node-ctor-4 (typeKey, a0, a1, a2, a3)→off  [catch; functype 6 = (i32^5)→i32]
(defn ra-ac5 []    [0x61 0x63 0x35])                 ;; "ac5" ast-node-ctor-5 (typeKey, a0..a4)→off  [def; functype 7 = (i32^6)→i32]
(defn ra-amc []    [0x61 0x6d 0x63])                 ;; "amc" ast-node-meta-create (metaHandle)→formMapOff  [def meta slot; functype 1 = (i32)→i32]
;; fn-node ctors — the ast-node-fn family (mkFnNode/mkFnArity/mkFnMulti). typeKey IMPLICIT
;; (always ast-node-fn) so each reuses an EXISTING uni functype by arg count: fnn 2-arg = type 3,
;; fnm 3-arg = type 4, fna 4-arg = type 5. Imported with k.uz as a SEPARATE trailing fnc block
;; (after r.un), gated on ac? (a fn-ctor body is an anode-ctor body).
(defn ra-fnn []    [0x66 0x6e 0x6e])                 ;; "fnn" ast-node-fn-node-create  (params, body)→off            [type 3]
(defn ra-fna []    [0x66 0x6e 0x61])                 ;; "fna" ast-node-fn-arity-create (params, body, variadic, cO)→off [type 5]
(defn ra-fnm []    [0x66 0x6e 0x6d])                 ;; "fnm" ast-node-fn-multi-create (name, arities, selfSlot)→off   [type 4]
(defn ra-uz  []    [0x75 0x7a])                      ;; "uz" unbox_i32n_off (off)→raw-i32|0 [nil-safe i32n unbox; type 1; fncbase+3]
;; The kernel MAP-KEY codec (kmap.vs tkn/tks/tkb/tkz/tkr) — the objmodel bundle's key
;; marshal (to-key-offset) goes native over these five.
(defn w6k-ra-tkn [] [0x74 0x6b 0x6e])   ;; "tkn" number key  (f64)→leaf
(defn w6k-ra-tks [] [0x74 0x6b 0x73])   ;; "tks" string key  (src,len)→leaf
(defn w6k-ra-tkb [] [0x74 0x6b 0x62])   ;; "tkb" bool key    (i32)→leaf
(defn w6k-ra-tkz [] [0x74 0x6b 0x7a])   ;; "tkz" nil key     ()→leaf
(defn w6k-ra-tkr [] [0x74 0x6b 0x72])   ;; "tkr" coll key    (abs)→leaf

;; Kernel reader field names (module "r", runtime.wasm exports): the wxc frame's
;; reader block and the uni frame's object-model bundle.
(defn ra-c [] [0x63])    ;; "c" runtime_count
(defn ra-f [] [0x66])    ;; "f" runtime_first
(defn ra-t [] [0x74])    ;; "t" runtime_nth
(defn ra-g [] [0x67])    ;; "g" runtime_get
(defn ra-j [] [0x6a])    ;; "j" runtime_conj
(defn ra-a [] [0x61])    ;; "a" runtime_assoc
(defn ra-s [] [0x73])    ;; "s" runtime_seq

;; ── def-module-for (the $ns STORE frame) ───────────────────────────────────
;; The import-bearing frame for an IRDef ROOT whose side effect is the $ns store.
;; Imports ONE host fn — "d"/"s" def_store(i32 nameId, i32 val)→i32 — at
;; funcidx 0; $entry ()→i32 = funcidx 1 (after the one import). The body is
;; emit-wat-def (jit_wasm.vs), which pushes the name intern id, emits the init
;; value, then calls def_store (leaving the value as the def expression's
;; result). No env.memory / collection ABI is imported: d.s is the frame's only
;; import.
(defn def-name-bytes []  [0x64])              ;; "d"  def-store module
(defn def-store-bytes [] [0x73])              ;; "s"  store(nameId, val)→val
(defn def-functypes []
  [[[]          [0x7f]]       ;; T0 ()→i32          $entry
   [[0x7f 0x7f] [0x7f]]])     ;; T1 (i32,i32)→i32   def_store

;; ── the def root's routing ──────────────────────────────────────────────────────
;; boot.wat's stage 4 routes an 'NDEF' root here. An 'NFN ' init is framed AS the
;; module, by the host-call frame its shape needs (the arms below): the
;; import-free native frame (w4-module-for) cannot serve a real defn — closures,
;; collection bodies, interop and non-dense shapes all fail w4-fixed-native?. A
;; non-intrinsic call init takes wext-def-module-for; any other init keeps the
;; def_store frame below.
;;
(defn def-module-for [mb node]
  ;; The def's nameId — the name's canonical STRING_LEAF offset — goes into 'WBUF' slot 49 `_selfNameOff` for
  ;; jit_wasm.vs's uni-self-name-off (the self-capture arms of w5-emit-mkclo / uni-map / uni-reduce / arrmap),
  ;; when the record has that slot.
  (let [nid (vs.jit-wasm/def-name-id node)]
    ;; the nameId also goes, under VS_RUNG=why, into jit_wasm's w5-why-def atom directly
    ;; (w5-why-def-set-id!): the why lines' frame name (DEC EMIT-6 route (b) — the slot
    ;; stamp alone left every program-compile why line `fn/<arity>`, L-EMIT EMIT-6 bank).
    (when (if (nil? nid) false (> nid 0))
      (when (if (.-_wbSlab mb) (> (frame-count mb) 49) false)
        (frame-set-slot-offset mb 49 nid))
      (when (vs.jit-wasm/w5-rung-why?) (vs.jit-wasm/w5-why-def-set-id! nid))))
  (let [init (vs.jit-wasm/def-init node)]
    ;; THE FRAME'S DEF (U2 steps 2, 4, 6; vs.jit-wasm/w5-frame-def-set!): the def's name for its own fn's frame env (THE
    ;; SLOT FACTS: w5-ty-long-mask takes it once), for the emitter's box sites (THE ^:unboxed CLAIM: w5-unboxed-refuse!) and
    ;; its typed signatures, read by its fn's frame (THE INSTANCES: w5-typed-def-sigs); the fn nil for an init that is not
    ;; a fn literal, so no other module reads them
    (vs.jit-wasm/w5-frame-def-set! (vs.jit-wasm/def-name-id node)
                                   (if (if init (= (vs.jit-wasm/ir-type-key init) 0x4e464e20) false) init nil))
    (if (if init (= (vs.jit-wasm/ir-type-key init) 0x4e464e20) false)  ;; 'NFN ': the fn IS the module
      ;; Routing an 'NFN ' init. A gap here is a trap (there is no try-the-next-frame
      ;; fallback), so the route is decided up front from the fn's shape: an
      ;; arity-dispatch fn (params == nil) goes to the multi-arity frame; a returned
      ;; closure to wretclo when admitted; every other fixed-arity fn to the uni, wxc or
      ;; wext host-call frame. A fn shape wext declines (arity > 8, non-dense params, an
      ;; unsafe recur counter, a returned closure) names itself as a trap, never a wrong
      ;; module.
      ;;
      (if (vs.jit-wasm/ir-params-nil? init)
        ;; arity-dispatch → the multi frame; it writes no instance (vs.analyzer/ty-typed-sigs answers none for a
        ;; multi-arity fn), so signatures here are a defect: a trap naming itself, never a module missing its instances
        (if (> (count (vs.jit-wasm/w5-typed-def-sigs init)) 0)
          (vs.jit-wasm/emit-gap)
          (vs.jit.runtime-abi/wmulti-module-for mb init))
        ;; A fixed-arity fn whose BODY is a returned closure `(fn …)` — the wretclo
        ;; frame, under its own admission (exactly one capture, a param, oarity 1–4,
        ;; dense params). wretclo's $clo is (i32)→i32 over the lone capture in an
        ;; import-FREE module, so the only closure body it serves is that capture
        ;; returned (vs-constantly's); a closure whose body calls, uses an inner param or
        ;; nests a fn takes the uni frame below, which builds it with u.C<n> (mkclo).
        (if (let [inner (ir-body init)
                  oarity (param-count init)]
              (and (= (vs.jit-wasm/ir-type-key inner) 0x4e464e20)
                   (= (vs.jit-wasm/ir-type-key (ir-body inner)) 0x4e4c4f43)  ;; a capture-return body ('NLOC')
                   (= (vs.jit-wasm/closed-count inner) 1) (>= oarity 1)
                   (<= oarity 4) (< (vs.jit-wasm/closed-at inner 0) oarity)
                   (vs.jit-wasm/w4-params-dense? init)
                   ;; THE INSTANCES: wretclo imports no boxer, so a def with a typed signature (a scalar param: its
                   ;; result is a fn) takes the uni frame, which builds the closure and writes the instances
                   (= (count (vs.jit-wasm/w5-typed-def-sigs init)) 0)))
          (vs.jit.runtime-abi/wretclo-module-for mb init)
          ;; A body carrying one of the five uni-only host-HOF shapes —
          ;; (map-array arr (fn …)) / an interop .map with a named sibling / a prop-eq
          ;; predicate call / a composed reduce / a capturing .map — is served ONLY by
          ;; w5-emit-uni-call's arms under the uni frame (its u.mcN / u.pc / u.r1 / u.mc
          ;; imports); wext has no such import, and its generic host-call path cannot
          ;; pass the lambda OPERAND.
          ;; A body holding a VALUE-position closure anywhere — `(fn …)` / `#(…)` as an
          ;; argument, a branch value, a let init — is served only by the uni frame: it
          ;; imports u.C0..C4 exactly when `w5-body-has-valuefn` says so (its cl?), and
          ;; w5-emit-typed's IRFn arm is gated on the uni frame + mkclo-fi ≥ 0.
          ;; The recognizers are the predicates the uni frame's import decisions use, so
          ;; the route is exact and decidable up front; wretclo's narrower admission
          ;; above still wins first.
          (if (or (body-has-arrmap? init) (body-has-mcn? init)
                  (body-has-predcall? init) (body-has-reduce? init)
                  (body-has-mapcap? init) (vs.jit-wasm/w5-body-has-valuefn init)
                  ;; A call on a fn-valued PARAM/LOCAL ((f acc x), (pred t)) — w5-emit-uni-call's
                  ;; u.W<argc> arm under the uni frame (imported iff this recognizer says so: the frame's wc?);
                  ;; in wext the same call has no callee NAME to call.
                  (vs.jit-wasm/body-has-paramcall init))
            (vs.jit.runtime-abi/wuni-module-for mb init)  ;; uni-only shape → the uni frame
            ;; A body that BUILDS a collection (a `{}` / `[]` / `#{}` literal anywhere in it) takes the wxc frame — the
            ;; host-call frame WITH the collection ABI appended, as the boot driver frames such ROOTS; the wext frame
            ;; has no hm_create / vec_create. So does a body with a call past u.d8 that does not fold (sim-fixes-3 F20):
            ;; its spread packs the arguments through that ABI (jit_wasm.vs w5-emit-spread).
            (if (or (vs.jit-wasm/body-has-coll init)
                    (vs.jit-wasm/body-has-spread-call init))
              (vs.jit.runtime-abi/wxc-module-for mb init)
              (vs.jit.runtime-abi/wext-module-for mb init)))))  ;; fixed-arity → the wext fn frame
      (if (vs.jit-wasm/w3-root-host-call? init)  ;; a non-intrinsic CALL init → the wext-def frame
        (vs.jit.runtime-abi/wext-def-module-for mb node)
        (do
          (vs.jit.wasm-builder/header mb)
          (vs.jit.wasm-builder/type-section-many mb (def-functypes))
          (let [ipos (vs.jit.wasm-builder/import-section-begin mb 1)]
            (vs.jit.wasm-builder/import-func mb (def-name-bytes)
                                             (def-store-bytes) 1)  ;; funcidx 0 = def_store T1
            (vs.jit.wasm-builder/import-section-end mb ipos))
          (vs.jit.wasm-builder/func-section-one mb)  ;; $entry : typeidx 0 (()→i32)
          (vs.jit.wasm-builder/export-func-at mb 1)  ;; $entry funcidx = 1 (after 1 func import)
          (vs.jit-wasm/set-def-store-funcidx mb 0)  ;; tell emit-wat-def the def_store funcidx ('WBUF' slot 12)
          (let [positions (vs.jit.wasm-builder/code-begin mb 0)]
            (vs.jit-wasm/emit-wat-def mb node 0)  ;; body → i32.const nameId; <init>; call def_store
            (vs.jit.wasm-builder/code-end mb positions))
          :emitted)))))

;; The DECLARE root — `(do (def a) (def b) …)` with no inits (jit_wasm.vs -u41-declare-root?):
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
        n (long (vs.jit-wasm/forms-count node))]
    (loop [i 0]
      (when (< i n)
        (vs.jit.wasm-builder/i32-const mb (vs.jit-wasm/def-name-id (vs.jit-wasm/forms-nth node i)))   ;; nameId
        (vs.jit.wasm-builder/i32-const mb 0)                                                            ;; nil
        (vs.jit.wasm-builder/wasm-buffer-call mb 0)                                                              ;; def_store → val
        (when (< (inc i) n) (vs.jit.wasm-builder/wasm-buffer-drop mb))
        (recur (inc i))))
    (vs.jit.wasm-builder/code-end mb positions))
  :emitted)

;; ── the host-interop imports ──────────────────────────────────────────────────
;; Every host-call frame below (wext, wxc, wuni, wmulti) opens with these nine
;; func imports, in this order (jit_wasm.vs wh-fi-* names the funcidxs); operands
;; and results are slab value-block offsets:
;;   funcidx 0  r.bi  box_i32 (i32)→i32                  runtime boxer
;;   funcidx 1  r.bf  box_f64 (f64)→i32                  runtime boxer
;;   funcidx 2  h.c0  ic0 (i32,i32)→i32                  method call, 0 args
;;   funcidx 3  h.c1  ic1 (i32,i32,i32)→i32              method call, 1 arg
;;   funcidx 4  h.c2  ic2 (i32,i32,i32,i32)→i32          method call, 2 args
;;   funcidx 5  h.g   ig  (i32,i32)→i32                  property get
;;   funcidx 6  h.n0  in0 (i32)→i32                      new, 0 args
;;   funcidx 7  h.n1  in1 (i32,i32)→i32                  new, 1 arg
;;   funcidx 8  h.n2  in2 (i32,i32,i32)→i32              new, 2 args
(defn ra-h []  [0x68])           ;; "h"  host-interop import module
(defn wh-c0 [] [0x63 0x30])      ;; "c0" interop method call, 0 args
(defn wh-c1 [] [0x63 0x31])      ;; "c1" interop method call, 1 arg
(defn wh-c2 [] [0x63 0x32])      ;; "c2" interop method call, 2 args
(defn wh-gp [] [0x67])           ;; "g"  property get
(defn wh-n0 [] [0x6e 0x30])      ;; "n0" new, 0 args
(defn wh-n1 [] [0x6e 0x31])      ;; "n1" new, 1 arg
(defn wh-n2 [] [0x6e 0x32])      ;; "n2" new, 2 args

;; String reader field names (module "r", runtime.wasm exports): the uni frame's
;; str block, strbase +0 su · +1 sw · +2 mm · +3 scf · +4 ew · +5 ic · +6 je.
(defn ra-su [] [0x73 0x75])           ;; "su" runtime_subs
(defn ra-sw [] [0x73 0x77])           ;; "sw" runtime_starts_with_p
(defn ra-mm [] [0x6d 0x6d])           ;; "mm" runtime_munge_method
(defn ra-scf [] [0x73 0x63 0x66])     ;; "scf" runtime_str_flat (2-arg → STRING_LEAF; the uni frame imports this one: its consumers read leaves)
(defn ra-ew [] [0x65 0x77])           ;; "ew" runtime_ends_with_p
(defn ra-ic [] [0x69 0x63])           ;; "ic" runtime_includes_p
(defn ra-je [] [0x6a 0x65])           ;; "je" runtime_json_str_escape

;; ── wext-module-for — the GENERAL host-CALL fn frame ─────────────────────────
;; The host-interop imports (funcidx 0-8) plus the call-direct imports u.d0..d8
;; (each call site resolved at link time), value equality h.E (heq), truthiness
;; h.T, the int unbox r.u, getvar h.V and applyval1 h.W, so a body that MIXES
;; control flow (let/loop/cond/if/do) with EXTERNAL calls (host primitives,
;; sibling fns, core ops), interop, AND string/keyword literals lowers end-to-end
;; via the control-region typed walk. Marks BOTH host-abi (interop/new/string-lit
;; arms) and the host-call abi (the external-call/heq arms + the scalar→offset
;; coerce). The param env carries the host-frame sentinel so inference matches
;; emission.
(defn ra-E [] [0x45])   ;; "E" heq  (i32,i32)→i32
(defn ra-T [] [0x54])   ;; "T" htruthy (off)→i32 : from-val → 0/1
(defn ra-u [] [0x75])   ;; "u" runtime_unbox_i32 (off)→i32 : boxed-int payload
(defn ra-getv [] [0x56]) ;; "V" getvar (nameOff)→off
(defn ra-W [] [0x57])    ;; "W" applyval1 (fnOff,argOff)→off
(defn ra-Y [] [0x59])    ;; "Y" applyArr (nameOff, argsVecOff)→off — no template serves it; wxc imports it for its layout only

;; THE BINDING-SITE HOLD IMPORTS (L04 MF1 round 2b): the LAST two imports of every host-call frame (wext, wxc, uni — byte
;; emitter and DSL backend —, wmulti), after every conditional block, so every funcidx before them is what it was and only
;; $entry moves, by two. `r.h` (x)→x (type 1): the form's hold of a value it just bound to a let / loop local — the region
;; of x, when x lies in an adopted page, is held (program_runtime.vs pg_hold_bind); `r.l` (v, x)→v (type 3): x's hold given
;; back where its scope ends, v passed through (pg_hold_release). jit_wasm.vs THE BINDING-SITE HOLDS says where they are
;; called; the frame's emit env carries r.h's funcidx (w5-hold-env) and r.l is the next. Wire codes `r.h` / `r.l`
;; (docs/abi.md I6: new codes, no existing code changes; their source is the `leg:r.h` / `leg:r.l` exports of
;; program-runtime.wat).
(defn ra-hold [] [0x68])         ;; "h"  r.h  hold
(defn ra-rel [] [0x6c])          ;; "l"  r.l  release
;; L24 THE SCOPE PER FORM (jit_wasm.vs; the UNI frame only): `r.so` ()→s the form's scope opens (T0), `r.sc` (v, s)→v the
;; form's value kept into the parent and s tossed (T3), `r.ss` (c, old, new)→new the frame-store rule (T4). Their source is
;; program_runtime.vs's `leg:r.so` / `leg:r.sc` / `leg:r.ss` exports (abi.md I6); the three follow r.l, so $entry moves by 3
(defn ra-hs [] [0x68 0x73])      ;; "hs" r.hs the binding-site hold that COUNTS (the UNI frame's r.h: K5)
(defn ra-ls [] [0x6c 0x73])      ;; "ls" r.ls its release (a drop)
(defn ra-so [] [0x73 0x6f])      ;; "so" r.so scope open
(defn ra-sc [] [0x73 0x63])      ;; "sc" r.sc scope close
(defn ra-ss [] [0x73 0x73])      ;; "ss" r.ss frame store
(defn ra-cy [] [0x63 0x79])      ;; "cy" r.cy a loop's carry (L24 K7: kernel tally_keep_set)
;; THE HOLD LEGS of a host-call frame at its hold funcidx: the region-only pair `r.h` / `r.l` (2 imports), or — a frame
;; that opens scopes (the UNI frame; L24, the wext / wxc fn frames) — the counted pair and the four scope legs `r.hs r.ls
;; r.so r.sc r.ss r.cy` (6 imports: hfi+0 .. hfi+5, the positions jit_wasm.vs's w5-sc-fi-* read)
(defn frame-hold-legs [sc] (if sc 6 2))
(defn import-hold-legs [mb sc]
  (if sc
    (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-hs) 1)
        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ls) 3)
        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-so) 0)
        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-sc) 3)
        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ss) 4)
        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-cy) 4))
    (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-hold) 1)
        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-rel) 3))))

;; wext functypes: T0 ()→i32 · T1 (i32)→i32 · T2 (f64)→i32 · T3-T10 (i32^2..9)→i32
;; (T6-T10 back the wider call-direct imports u.d4..d8).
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

;; wext $entry arity → functype index: arity 0-8 reuse T0, T1 and T3-T9, the
;; functypes the imports already declare; a wider fn gaps.
(defn wext-arity-typeidx [arity]
  (cond (= arity 0) 0 (= arity 1) 1 (= arity 2) 3 (= arity 3) 4 (= arity 4) 5
        (= arity 5) 6 (= arity 6) 7 (= arity 7) 8 (= arity 8) 9 :else -1))

;; ── wext-frame-open — the wext frame's flags · header · types · imports · func ·
;; export, shared by the fn, root and def frames: funcidx 0-22, r.bn/r.bb at 23/24
;; when nb, d.s def_store after them when ds; $entry follows the imports. The
;; caller writes the code section.
;; ── THE ROW'S ENTRIES in the byte frames (model-migration U2.3 producer 6; vs.wasm.backend/invoke-defns is the UNI
;; frame's) — under THE SESSION's exec (`__vs-session-exec?`, program-runtime: ses_open's flag) a wext / wxc fn module of
;; arity <= 3 also exports the closure ABI's invoke.d0-d3 — `invoke.d<k>(cid, blk, a0 … ak-1) -> i32`, typeidx 3 + k
;; ((i32^(k+2))->i32, T3-T6 of wext-functypes) — so the loader gives the record a row: at arity <= 3 invoke.d<arity> calls
;; $entry with the args; at 4 … 8 invoke.d1 is the PACKED entry (invoke-packed-body, D0-32: the image's one convention for a
;; 4-8-param fn, program-runtime $calln's 'pak ' over clo-invoke1, boot.vs $lk_rowfill); the others trap (`unreachable`).
;; They follow $entry (funcidx efi+1 … efi+4). Outside the session no module changes. wmulti (an argc-led $entry) and
;; wretclo (an import-free closure pair) carry none: named limits

(defn- invoke-entries? [arity] (let [arity (long arity)] (and (<= arity 8) (true? (__vs-session-exec?)))))
;; the function section: $entry, then the four entries when inv
;; ── THE INSTANCES (type-system U2 step 4 piece 2, docs/type-system/U2-unboxing.md §2.2 (c)) ──────────────────────────
;; A def whose summary names typed signatures (vs.jit-wasm/w5-typed-def-sigs: at most two, each of the fn's param count,
;; at most eight) gets, beside $entry, one function per signature k, exported `fn$t<k>`: (the params at their valtypes) ->
;; (i32 the tag, the result's valtype), its body vs.jit-wasm/w5-emit-typed-instance. Every frame a def with signatures can
;; take writes them through these writers, after its own: the functypes after its type table, the functions after its own
;; (the row's four entries too, when it has them), the exports after its own, the bodies after its own with the code
;; section's count and size re-patched — wext, wxc, the uni frame's bytes and its DSL route (vs.wasm.backend/uni-module
;; carries them as a trailing `(wasm/typed sigs)` part, vs.wasm.encode/write-uni-module! writes it here). A module with no
;; signature is the bytes it was. wretclo (import-free: no boxer) and wmulti (vs.analyzer/ty-typed-sigs answers none for
;; a multi-arity fn) never frame a def with one (def-module-for). Every size stays one byte: two functypes add at most
;; 2 x 13 B to the widest table's 91; the exports at most 8 + 8 B to 58
(defn typed-vt [id] (cond (= id "long") 0x7e (= id "double") 0x7c :else 0x7f))
(defn typed-functypes
  "the type table `base` with one functype per signature of `sigs` after it: [[the params' valtypes] [0x7f the result's]]"
  [base sigs]
  (loop [k 0 acc base]
    (if (< k (count sigs))
      (let [s (nth sigs k) ps (nth s 0)]
        (recur (inc k) (conj acc [(loop [i 0 v []] (if (< i (count ps)) (recur (inc i) (conj v (typed-vt (nth ps i)))) v))
                                  [0x7f (typed-vt (nth s 1))]])))
      acc)))
(defn typed-call-functypes
  "THE TYPED CALLS (1d): the type table `base` with, after it, one functype per signature a frame calls through u.t:<sig>
   — the params at their valtypes and the name leaf last, i32 -> (i32 the tag, the result's valtype)"
  [base sigs]
  (loop [k 0 acc base]
    (if (< k (count sigs))
      (let [s (nth sigs k) ps (nth s 0)]
        (recur (inc k) (conj acc [(loop [i 0 v []] (if (< i (count ps)) (recur (inc i) (conj v (typed-vt (nth ps i)))) (conj v 0x7f)))
                                  [0x7f (typed-vt (nth s 1))]])))
      acc)))
(defn functypes-size
  "a type table's section content bytes: the count byte, then 0x60 · param count · params · result count · results each"
  [fts]
  (loop [i 0 s 1]
    (if (< i (count fts))
      (let [ft (nth fts i)] (recur (inc i) (+ s (+ 3 (+ (count (nth ft 0)) (count (nth ft 1)))))))
      s)))
(defn typed-call-fit
  "the signatures of `sigs`, in order, whose typed-call functypes (n + 6 bytes each) fit the wext frame's one-byte type
   section size (vs.jit.wasm-builder/type-section-many: 127 B) beside the `used` bytes of its table; a signature past it is
   not imported, and its calls take u.d<n>"
  [sigs used]
  (loop [k 0 s used acc []]
    (if (< k (count sigs))
      (let [b (+ 6 (count (nth (nth sigs k) 0)))]
        (if (> (+ s b) 127) (recur (inc k) s acc) (recur (inc k) (+ s b) (conj acc (nth sigs k)))))
      acc)))
(defn typed-ft-size
  "the bytes the signatures' functypes add to a type section: 0x60 · n · the n params · 2 · 0x7f · the result"
  [sigs]
  (loop [k 0 s 0] (if (< k (count sigs)) (recur (inc k) (+ s (+ 5 (count (nth (nth sigs k) 0))))) s)))
(defn typed-ft!
  "the signatures' functypes written in place, typed-ft-size bytes"
  [mb sigs]
  (loop [k 0]
    (when (< k (count sigs))
      (let [s (nth sigs k) ps (nth s 0)]
        (vs.jit.wasm-builder/wasm-buffer-byte mb 0x60)
        (vs.jit.wasm-builder/wasm-buffer-byte mb (count ps))
        (loop [i 0] (when (< i (count ps)) (vs.jit.wasm-builder/wasm-buffer-byte mb (typed-vt (nth ps i))) (recur (inc i))))
        (vs.jit.wasm-builder/wasm-buffer-byte mb 2)
        (vs.jit.wasm-builder/wasm-buffer-byte mb 0x7f)
        (vs.jit.wasm-builder/wasm-buffer-byte mb (typed-vt (nth s 1))))
      (recur (inc k))))
  :ok)
;; THE TYPED CALLS in the uni frame (U2 step 5a, §2.2 (d)): the functypes of the signatures it calls through u.t:<sig>,
;; written in place after the instances' (typed-call-functypes' rows as bytes: the params at their valtypes, the name leaf
;; i32 last, -> (i32 the tag, the result's valtype)), n + 6 bytes a signature; their imports (typed-call-imports!) after
;; r.cy; the signatures themselves (uni-typed-calls) those that fit the one-byte type section beside the table and the
;; instances' functypes (typed-call-fit). Both routes write them: wuni-module-for-bytes and vs.wasm.encode/write-uni-module!
(defn typed-call-ft-size
  "the bytes the typed-call functypes of sigs add to a type section: n + 6 each"
  [sigs]
  (loop [k 0 s 0] (if (< k (count sigs)) (recur (inc k) (+ s (+ 6 (count (nth (nth sigs k) 0))))) s)))
(defn typed-call-ft!
  "the typed-call functypes of sigs written in place, typed-call-ft-size bytes"
  [mb sigs]
  (loop [k 0]
    (when (< k (count sigs))
      (let [s (nth sigs k) ps (nth s 0)]
        (vs.jit.wasm-builder/wasm-buffer-byte mb 0x60)
        (vs.jit.wasm-builder/wasm-buffer-byte mb (+ (count ps) 1))
        (loop [i 0] (when (< i (count ps)) (vs.jit.wasm-builder/wasm-buffer-byte mb (typed-vt (nth ps i))) (recur (inc i))))
        (vs.jit.wasm-builder/wasm-buffer-byte mb 0x7f)   ;; the name leaf
        (vs.jit.wasm-builder/wasm-buffer-byte mb 2)
        (vs.jit.wasm-builder/wasm-buffer-byte mb 0x7f)   ;; the tag
        (vs.jit.wasm-builder/wasm-buffer-byte mb (typed-vt (nth s 1))))
      (recur (inc k))))
  :ok)
(defn typed-call-imports!
  "the u.t:<sig> import of each of sigs, its type index tbase + k (the first typed-call functype's index: the table's count
   and the instances')"
  [mb sigs tbase]
  (loop [k 0]
    (when (< k (count sigs))
      (vs.jit.wasm-builder/import-func mb (ra-u) (vs.jit-wasm/w5-typed-call-field (nth sigs k)) (+ tbase k))
      (recur (inc k))))
  :ok)
(defn uni-typed-calls
  "the signatures the uni frame over irfn imports u.t:<sig> for: the def's own fn's callees' (vs.jit-wasm/w5-typed-call-sigs,
   [] for any other fn) that fit its type section (wide?: the wide table's 91 content bytes, else 66) beside the instances'
   functypes of ts"
  [irfn wide? ts]
  (typed-call-fit (vs.jit-wasm/w5-typed-call-sigs irfn) (+ (if wide? 91 66) (typed-ft-size ts))))
(defn typed-fidx
  "the function section's type indices: the frame's own (`own`, any indexed seq), then tbase + k for signature k (tbase:
   the first typed functype's index, the frame's own table's count)"
  [own tbase sigs]
  (let [v (loop [i 0 v []] (if (< i (count own)) (recur (inc i) (conj v (nth own i))) v))]
    (loop [k 0 v v] (if (< k (count sigs)) (recur (inc k) (conj v (+ tbase k))) v))))
(defn typed-export-section
  "the export section with the instances: \"$entry\" at efi, \"invoke.d0\" … \"invoke.d3\" at efi+1 … efi+4 when inv,
   then \"fn$t<k>\" at the next — one-byte indices (the frames' $entry sits below 120); content 1 + 9 (+ 48) + 8 a sig"
  [mb efi inv sigs] (let [efi (long efi)]
  (let [n (long (count sigs)) t0 (+ efi (if inv 5 1))]
    (when (> (+ t0 n) 127) (vs.jit-wasm/emit-gap))
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x07)                       ;; section id: export
    (vs.jit.wasm-builder/wasm-buffer-byte mb (+ (+ 10 (if inv 48 0)) (* 8 n)))   ;; content size
    (vs.jit.wasm-builder/wasm-buffer-byte mb (+ (+ 1 (if inv 4 0)) n))   ;; the exports
    (vs.jit.wasm-builder/wasm-buffer-byte mb 6)
    (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x24 0x65 0x6e 0x74 0x72 0x79])   ;; "$entry"
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0)
    (vs.jit.wasm-builder/wasm-buffer-byte mb efi)
    (when inv
      (loop [k 0]
        (when (<= k 3)
          (vs.jit.wasm-builder/wasm-buffer-byte mb 9)
          (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x69 0x6e 0x76 0x6f 0x6b 0x65 0x2e 0x64])   ;; "invoke.d"
          (vs.jit.wasm-builder/wasm-buffer-byte mb (+ 48 k))
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0)
          (vs.jit.wasm-builder/wasm-buffer-byte mb (+ efi (+ k 1)))
          (recur (inc k)))))
    (loop [k 0]
      (when (< k n)
        (vs.jit.wasm-builder/wasm-buffer-byte mb 5)
        (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x66 0x6e 0x24 0x74])   ;; "fn$t"
        (vs.jit.wasm-builder/wasm-buffer-byte mb (+ 48 k))
        (vs.jit.wasm-builder/wasm-buffer-byte mb 0)
        (vs.jit.wasm-builder/wasm-buffer-byte mb (+ t0 k))
        (recur (inc k))))
    :ok)))
(declare typed-bodies-close)
(defn typed-bodies
  "the instances' code entries after the frame's own `nown` (vs.jit-wasm/w5-emit-typed-instance over $entry efi), the code
   section's count byte (positions 1) rewritten to nown + the signatures and its 5-byte size (positions 0) re-patched;
   each instance noted as the record's typed row (vs.jit-wasm/w5-typed-note!). No signature: nothing"
  [mb positions efi nown sigs]
  (when (> (count sigs) 0)
    (loop [k 0]
      (when (< k (count sigs))
        (vs.jit-wasm/w5-emit-typed-instance mb (nth sigs k) efi)
        (vs.jit-wasm/w5-typed-note! (vs.jit-wasm/w5-typed-def-qn) k (nth sigs k) (str "fn$t" k))
        (recur (inc k))))
    (typed-bodies-close mb positions nown (count sigs)))
  :ok)
(defn typed-bodies-close
  "the code section after the instances' n entries: its count byte (positions 1) rewritten to nown + n and its 5-byte size
   (positions 0) re-patched — typed-bodies', uni-typed-bodies' and vs.wasm.encode's for THE RAW INSTANCE (U2 step 4)"
  [mb positions nown n] (let [nown (long nown) n (long n)]
  (vs.jit.wasm-builder/wasm-buffer-patch-byte mb (vs.jit-wasm/-vnth positions 1) (+ nown n))
  (vs.jit.wasm-builder/patch-uleb5 mb (vs.jit-wasm/-vnth positions 0)
    (- (vs.jit.wasm-builder/wasm-buffer-length mb) (vs.jit-wasm/-vnth positions 1)))
  :ok))
(defn uni-typed-bodies
  "typed-bodies for the uni frame's byte route (wuni-module-for-bytes; vs.wasm.encode typed-bodies!'s twin): the instances'
   code entries after $entry (funcidx efi), each through vs.jit-wasm/w5-emit-raw-instance — THE RAW INSTANCE where its sig
   qualifies, else the boxing adapter. fr: the frame's facts (vs.jit-wasm/w5-fr: IRFn env0 env sc local-bytes); sn: [slots
   noted] — slots the guarded longs' (nil for a frame that is not guarded), noted: $entry's rung walk read one as its boxed
   argument; pe: [positions efi]. Each instance noted as the record's typed row, then the section closed. No signature:
   nothing. Five operands: a seventh is packed through the rest ABI, whose cons is a HOST stub in the linked builder"
  [mb fr sn pe sigs]
  (when (> (count sigs) 0)
    (let [slots (nth sn 0) noted (nth sn 1) positions (nth pe 0) efi (nth pe 1)]
    (loop [k 0]
      (when (< k (count sigs))
        (vs.jit-wasm/w5-emit-raw-instance mb fr slots noted (nth sigs k) efi)
        (vs.jit-wasm/w5-typed-note! (vs.jit-wasm/w5-typed-def-qn) k (nth sigs k) (str "fn$t" k))
        (recur (inc k))))
    (typed-bodies-close mb positions 1 (count sigs))))
  :ok)

;; the function section: $entry's type, the row's four entries' when inv, then the instances' (THE INSTANCES: the wext
;; type table's 11 functypes before theirs)
(defn- invoke-func-section [mb tidx inv ts]
  (vs.jit.wasm-builder/func-section-many mb (typed-fidx (if inv [tidx 3 4 5 6] [tidx]) 11 ts)))
;; the export section: "$entry" at efi, then "invoke.d0" … "invoke.d3" at efi+1 … efi+4 when inv (efi < 124: the
;; frames' $entry sits at 23 … 47) — content 1 + 9 + 4 x 12 = 58 B; with instances, typed-export-section
(declare invoke-export-section-own)
(defn- invoke-export-section [mb efi inv ts]
  (if (> (count ts) 0)
   (typed-export-section mb efi inv ts)
   (invoke-export-section-own mb efi inv)))
(defn- invoke-export-section-own [mb efi inv]
  (if inv
    (do
      (vs.jit.wasm-builder/wasm-buffer-byte mb 0x07)          ;; section id: export
      (vs.jit.wasm-builder/wasm-buffer-byte mb 58)            ;; content size
      (vs.jit.wasm-builder/wasm-buffer-byte mb 5)             ;; 5 exports
      (vs.jit.wasm-builder/wasm-buffer-byte mb 6)
      (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x24 0x65 0x6e 0x74 0x72 0x79])   ;; "$entry"
      (vs.jit.wasm-builder/wasm-buffer-byte mb 0)
      (vs.jit.wasm-builder/wasm-buffer-byte mb efi)
      (loop [k 0]
        (when (<= k 3)
          (vs.jit.wasm-builder/wasm-buffer-byte mb 9)
          (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x69 0x6e 0x76 0x6f 0x6b 0x65 0x2e 0x64])   ;; "invoke.d"
          (vs.jit.wasm-builder/wasm-buffer-byte mb (+ 48 k))
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0)
          (vs.jit.wasm-builder/wasm-buffer-byte mb (+ efi (+ k 1)))
          (recur (inc k))))
      :ok)
    (vs.jit.wasm-builder/export-func-at mb efi)))
;; invoke.d1's body for a fn of four to eight params (backend.vs packed-body's bytes; vs.wasm.encode/invoke-packed-body!
;; the same, where the two callers and the measurements are written): the CLO block's capture count (blk @+16) arity - 1 —
;; THE SESSION'S CLOSURE called with one argument: its captures (+24 + 4i), then a0; else a0 a 'pak ' block (D0-32) — its
;; typekey @+0 (the constant spelled (n|1) xor 1, as wb/i32-const-int spells an aligned one), its count n @+16 — whose n
;; args and the block's c captures (local 3) fill the arity: param i is capture i while i < c, else pack arg i - c, read
;; at +24 + 4i from local 4 = a0 - 4c (THE LINK's closure rows keep the same convention: the pack holds the call's args,
;; never the captures); anything else `unreachable`. 66 + 24 x arity bytes (162 … 258: a two-byte size)
(defn- invoke-packed-body [mb efi arity] (let [arity (long arity)]
  (let [size (+ 66 (* 24 arity))]
    (vs.jit.wasm-builder/wasm-buffer-byte mb (bit-or (bit-and size 0x7f) 0x80))   ;; body size, two bytes
    (vs.jit.wasm-builder/wasm-buffer-byte mb (unsigned-bit-shift-right size 7))
    (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x01 0x02 0x7f                       ;; two i32 locals: 3 (c), 4 (a0 - 4c)
                             0x20 0x01 0x28 0x02 0x10 0x41])      ;; local.get 1 (blk) · i32.load @+16 · i32.const
    (vs.jit.wasm-builder/wasm-buffer-byte mb (- arity 1))
    (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x46 0x04 0x7f])                     ;; i32.eq · if (result i32)
    (loop [i 0]
      (when (< i (- arity 1))
        (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x20 0x01 0x28 0x02])            ;; local.get 1 · i32.load capture i
        (vs.jit.wasm-builder/wasm-buffer-byte mb (+ 24 (* 4 i)))
        (recur (inc i))))
    (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x20 0x02 0x10])                     ;; local.get 2 (a0) · call $entry
    (vs.jit.wasm-builder/wasm-buffer-byte mb efi)
    (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x05                                 ;; else: the packed call
                             0x20 0x01 0x28 0x02 0x10 0x21 0x03   ;; local.get 1 · i32.load @+16 · local.set 3 (c)
                             0x20 0x02 0x28 0x02 0x00             ;; local.get 2 · i32.load @+0
                             0x41 0xf1 0xc2 0xad 0x83 0x02        ;; i32.const 543908209
                             0x41 0x01 0x73 0x46                  ;; i32.const 1 · i32.xor ('pak ') · i32.eq
                             0x20 0x02 0x28 0x02 0x10             ;; local.get 2 · i32.load @+16 (n)
                             0x20 0x03 0x6a 0x41])                ;; local.get 3 · i32.add · i32.const
    (vs.jit.wasm-builder/wasm-buffer-byte mb arity)
    (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x46 0x71 0x04 0x7f                  ;; i32.eq (n + c = arity) · i32.and · if (result i32)
                             0x20 0x02 0x20 0x03 0x41 0x02 0x74   ;; local.get 2 · local.get 3 · i32.const 2 · i32.shl
                             0x6b 0x21 0x04])                     ;; i32.sub · local.set 4 (a0 - 4c)
    (loop [i 0]
      (when (< i arity)
        (vs.jit.wasm-builder/wasm-buffer-byte mb 0x41)                              ;; i32.const i
        (vs.jit.wasm-builder/wasm-buffer-byte mb i)
        (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x20 0x03 0x49 0x04 0x7f         ;; local.get 3 · i32.lt_u · if (result i32)
                                 0x20 0x01 0x28 0x02])            ;; local.get 1 · i32.load capture i @+24+4i
        (vs.jit.wasm-builder/wasm-buffer-byte mb (+ 24 (* 4 i)))
        (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x05 0x20 0x04 0x28 0x02])       ;; else · local.get 4 · i32.load pack arg i - c @+24+4i
        (vs.jit.wasm-builder/wasm-buffer-byte mb (+ 24 (* 4 i)))
        (vs.jit.wasm-builder/wasm-buffer-byte mb 0x0b)                              ;; end
        (recur (inc i))))
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x10)                                  ;; call $entry
    (vs.jit.wasm-builder/wasm-buffer-byte mb efi)
    (vs.jit.wasm-builder/wasm-buffer-bytes mb [0x05 0x00 0x0b 0x0b 0x0b])           ;; else · unreachable · end · end (outer if) · end
    :ok)))
;; the four entries' bodies, after $entry's (code-end-wide has closed it): invoke.d<k>(cid, blk, a0 … ak-1) for k <= arity
;; serves a CLO block of c = arity - k captures (THE SESSION'S CLOSURES, Act 3 U2.4 Lane E; vs.wasm.backend/invoke-defns,
;; vs.wasm.encode/invoke-bodies! the same bytes) — `local.get 1 · i32.load 16` (its capture count), `i32.const c · i32.ne`
;; when c > 0, `if · unreachable · end`; its captures `local.get 1 · i32.load 24+4i`; the args `local.get 2 … k+1`; `call
;; efi` — k past arity `unreachable`; then the code section's count (the byte at content-start, positions 1: 1 -> 5) and
;; its size (positions 0) re-patched. A body's size is 13 + 5c + 2k, + 3 when c > 0 (at most 56: one byte). At EVERY
;; arity the row has (<= 8; EVE-IN-LANDING-PLAN D6: past 3 these entries were `unreachable`, and a closure of two
;; captures and two params could not be called); at arity 4 … 8 invoke.d1 serves the closure of arity - 1 captures and
;; Lane F's packed call (invoke-packed-body, bedf48493)
(defn- invoke-bodies [mb positions efi arity]
  (loop [k 0]
    (when (<= k 3)
      (if (and (<= k arity) (not (and (= k 1) (> arity 3))))   ;; arity 4 … 8's invoke.d1 is invoke-packed-body, a branch of its own
        (let [c (- arity k)]
          (vs.jit.wasm-builder/wasm-buffer-byte mb (+ 13 (+ (if (> c 0) 3 0) (+ (* 5 c) (* 2 k)))))   ;; body size
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0)                 ;; no locals
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x20)              ;; local.get 1 (blk)
          (vs.jit.wasm-builder/wasm-buffer-byte mb 1)
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x28)              ;; i32.load +16: its capture count
          (vs.jit.wasm-builder/wasm-buffer-byte mb 2)
          (vs.jit.wasm-builder/wasm-buffer-byte mb 16)
          (when (> c 0)
            (vs.jit.wasm-builder/wasm-buffer-byte mb 0x41)            ;; i32.const c · i32.ne
            (vs.jit.wasm-builder/wasm-buffer-byte mb c)
            (vs.jit.wasm-builder/wasm-buffer-byte mb 0x47))
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x04)              ;; if · unreachable · end
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x40)
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x0b)
          (loop [i 0]
            (when (< i c)
              (vs.jit.wasm-builder/wasm-buffer-byte mb 0x20)          ;; local.get 1 · i32.load capture i
              (vs.jit.wasm-builder/wasm-buffer-byte mb 1)
              (vs.jit.wasm-builder/wasm-buffer-byte mb 0x28)
              (vs.jit.wasm-builder/wasm-buffer-byte mb 2)
              (vs.jit.wasm-builder/wasm-buffer-byte mb (+ 24 (* 4 i)))
              (recur (inc i))))
          (loop [i 0]
            (when (< i k)
              (vs.jit.wasm-builder/wasm-buffer-byte mb 0x20)
              (vs.jit.wasm-builder/wasm-buffer-byte mb (+ i 2))
              (recur (inc i))))
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x10)
          (vs.jit.wasm-builder/wasm-buffer-byte mb efi)
          (vs.jit.wasm-builder/wasm-buffer-byte mb 0x0b))
       (if (and (= k 1) (> arity 3))   ;; Lane F: the PACKED invoke.d1 at arity 4 … 8 (D0-32)
        (invoke-packed-body mb efi arity)
        (do (vs.jit.wasm-builder/wasm-buffer-byte mb 3)
            (vs.jit.wasm-builder/wasm-buffer-byte mb 0)
            (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00)               ;; unreachable
            (vs.jit.wasm-builder/wasm-buffer-byte mb 0x0b))))
      (recur (inc k))))
  (vs.jit.wasm-builder/wasm-buffer-patch-byte mb (vs.jit-wasm/-vnth positions 1) 5)
  (vs.jit.wasm-builder/patch-uleb5 mb (vs.jit-wasm/-vnth positions 0)
    (- (vs.jit.wasm-builder/wasm-buffer-length mb) (vs.jit-wasm/-vnth positions 1)))
  :ok)

(declare wext-frame-open-x)
(defn wext-frame-open-ex [mb nb tidx ds]   ;; ds = also import def_store (d.s, (i32,i32)->i32 = T3) after the boxers
  (wext-frame-open-x mb nb tidx ds false [false [[] []]]))
;; sc: the fn frame opens scopes (L24) — the six hold legs instead of the region-only pair; $entry moves by 4 more.
;; inv: the fn frame's row entries follow $entry (invoke-entries?)
;; cs: THE TYPED CALLS (1d) — the signatures the def's body calls through u.t:<sig> (vs.jit-wasm/w5-typed-call-sigs): one import
;; each after the hold legs, at the hold legs' end + k, its functype after the instances' (typed-call-functypes); $entry moves
;; by their count. [] but for a def's own fn
;; itc: [inv [ts cs]] — six operands at most (a seventh is packed through the rest ABI, whose cons is a HOST stub in the
;; linked builder: MEASURED, pair 6, every form's stage 4 stopped X 4 0 769 vs.core/cons-cell)
(defn wext-frame-open-x [mb nb tidx ds sc itc]   ;; ts: THE INSTANCES' signatures ([] but for a def's fn)
 (let [inv (nth itc 0) ts (nth (nth itc 1) 0) cs (nth (nth itc 1) 1)]
  (vs.jit-wasm/mark-host-abi mb)            ;; interop/new/string-lit arms
  (vs.jit-wasm/mark-host-call-abi mb)       ;; external-call/heq arms + scalar→offset coerce
  (when nb (vs.jit-wasm/mark-boolbox mb))   ;; enable w5-emit-as's canonical nil/bool box arm
  (vs.jit-wasm/mark-self-funcidx mb (+ (if nb 25 23) (if ds 1 0) (frame-hold-legs sc) (count cs)))  ;; self-recursion → call $entry (23, or 25 after the +2 box imports; +1 def_store, + the hold legs, + the typed calls)
  (vs.jit.wasm-builder/header mb)
  (vs.jit.wasm-builder/type-section-many mb (typed-call-functypes (typed-functypes (wext-functypes) ts) cs))
  ;; WIDE import section (5-byte size): 22 func imports exceeds the 127 B
  ;; single-byte cap. u.d4..d8 (funcidx 16-20) use functypes T6-T10.
  (let [ipos (vs.jit.wasm-builder/import-section-begin-wide mb (+ (if nb 26 24) (if ds 1 0) (frame-hold-legs sc) (count cs)))]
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
    ;; Canonical nil/bool box (conditional — only when the body has a
    ;; nil/bool value): r.bn = boxNil ()→NIL (ignores its raw-0 arg), r.bb =
    ;; boxBool (i32 0/1)→BOOL_FALSE/TRUE. Both functype 1 (i32)→i32, so they
    ;; need no new type. A body without one imports neither.
    (when nb
      (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bn) 1)   ;; 23 boxNil  (i32)→off
      (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bb) 1))  ;; 24 boxBool (i32)→off
    (when ds
      (vs.jit.wasm-builder/import-func mb (def-name-bytes) (def-store-bytes) 3))   ;; 25 (nb) / 23: def_store (nameId,val)→val
    (import-hold-legs mb sc)                                  ;; H.. r.h / r.l (T1 / T3), or the six scoped legs
    (loop [k 0]                                               ;; THE TYPED CALLS: u.t:<sig>, functype 11 + |ts| + k
      (when (< k (count cs))
        (vs.jit.wasm-builder/import-func mb (ra-u) (vs.jit-wasm/w5-typed-call-field (nth cs k)) (+ (+ 11 (count ts)) k))
        (recur (inc k))))
    (vs.jit.wasm-builder/import-section-end-wide mb ipos))
  (invoke-func-section mb tidx inv ts)  ;; $entry : (i32^arity)→i32 (+ the row's four entries)
  (invoke-export-section mb (+ (if nb 25 23) (if ds 1 0) (frame-hold-legs sc) (count cs)) inv ts)  ;; $entry funcidx = 23, or 25 after the +2 box imports (+1 after def_store, + the hold legs, + the typed calls)
  nil))
;; r.h's funcidx in a wext frame: the first import after the boxers and def_store
(defn wext-hold-fi [nb ds] (+ (if nb 25 23) (if ds 1 0)))
(defn wext-frame-open [mb nb tidx] (wext-frame-open-ex mb nb tidx false))   ;; the fn / root frames

;; ── wext-def-module-for — a DEF whose init is a non-intrinsic CALL ──
;; e.g. `(def x (atom 1))`. The def_store frame is import-FREE (T0 $entry + def_store
;; only), so it has no host-call ABI for such an init. A non-def root takes
;; wext-root-module-for (the root is the body of a wext frame at arity 0); a def is
;; that plus the store: the wext frame with def_store appended as import 25 (nb = true,
;; as for a root: unconditional boxers), the init emitted under the root env to a
;; w6-mt-host result (the value's slab offset), then `i32.const nameId ; <init> ; call
;; def_store`. def-module-for routes here on w3-root-host-call?, as module-for routes
;; a root; a scalar / intrinsic init keeps the import-free def frame.
(defn wext-def-module-for [mb node]
  (let [init (vs.jit-wasm/def-init node)]
    (wext-frame-open-ex mb true 0 true)                        ;; 0-22 host, 23/24 boxers, 25 def_store; $entry = 26, typeidx 0 = ()→i32
    (vs.jit-wasm/set-def-store-funcidx mb 25)
    (let [positions (vs.jit-wasm/w5-code-begin-wide mb (vs.jit-wasm/wext-root-local-bytes init))]
      (vs.jit.wasm-builder/i32-const mb (vs.jit-wasm/def-name-id node))   ;; nameId
      (vs.jit-wasm/w5-emit-as mb init (vs.jit-wasm/w5-hold-env (vs.jit-wasm/wext-root-env init) (wext-hold-fi true true)) (vs.jit-wasm/w6-mt-host))   ;; the init's slab offset
      (vs.jit.wasm-builder/wasm-buffer-call mb 25)                                          ;; def_store(nameId, off) → off
      (vs.jit-wasm/code-end-wide mb positions))
    :emitted))

(defn wext-module-for [mb fn]
  (let [arity (param-count fn)
        tidx  (long (wext-arity-typeidx arity))
        ;; Does the body have a nil/bool VALUE (a nil/true/false literal or a
        ;; compare/=/pred/not result used as a value)? If so, import the canonical
        ;; nil/bool boxers r.bn/r.bb (funcidx 23/24) → $entry shifts 23→25. A body
        ;; WITHOUT one imports neither (the box arm never fires).
        nb    (body-has-nilbool? fn)
        inv   (invoke-entries? arity)   ;; the row's entries (U2.3 producer 6)
        ts    (vs.jit-wasm/w5-typed-def-sigs fn)    ;; THE INSTANCES: the def's signatures, [] for any other fn
        ;; THE TYPED CALLS (1d): the signatures the def's body calls typed, those whose functypes fit the type section;
        ;; [] for any other fn. Imported after the hold legs, so $entry is the old index + their count (efi)
        cs    (typed-call-fit (vs.jit-wasm/w5-typed-call-sigs fn) (functypes-size (typed-functypes (wext-functypes) ts)))
        efi   (+ (+ (if nb 25 23) (frame-hold-legs true)) (count cs))]
    ;; A fn-level recur whose counter is NOT a provable integer (a stepped
    ;; param not used as an array index — a possible FLOAT accumulator) would be
    ;; i32-forced and TRUNCATED → gap rather than emit a wrong module.
    (if (or (< tidx 0) (not (vs.jit-wasm/w4-params-dense? fn))
            (and (vs.jit-wasm/contains-recur fn) (not (vs.jit-wasm/w5-fn-recur-safe? fn))))
      (vs.jit-wasm/emit-gap)                            ;; arity>8 / non-dense / unsafe recur counter → gap
      (do
        (wext-frame-open-x mb nb tidx false true [inv [ts cs]])   ;; L24: the fn frame opens scopes — the six hold legs at hfi
        ;; the frame table the named-call arm reads (vs.jit-wasm/w5-typed-site), cleared after the body
        (vs.jit-wasm/w5-typed-calls-set! mb (+ (if nb 25 23) (frame-hold-legs true)) cs (vs.jit-wasm/w5-typed-caller fn))
        ;; WIDE code framing (5-byte sizes): the reader/scope spine has bodies
        ;; well over 127 B; the single-byte size path would gap the whole module.
        (vs.jit-wasm/wext-mark-scan-base mb fn)         ;; scan arm scratch-local base (no-scan body: harmless)
        ;; L24 THE SCOPE PER FORM, as the UNI frame (wuni-module-for-bytes): K scope handles in the frame's scope block
        ;; after its locals (jit_wasm.vs wext-sc-local-bytes: [f64 park, i32, i64 park, K handles] — this frame has no
        ;; numbox), the fn body's scope open before the body and closed with its value, a fn-level recur's offset params
        ;; carried in the body's scope with its iteration's scope opened at the loop head. The frame's holds count (r.hs /
        ;; r.ls): every form that binds opens its scope, so no hold is left without its close (K5's lesson)
        (let [hfi    (wext-hold-fi nb false)
              lb     (vs.jit-wasm/wext-local-bytes mb fn)   ;; sentinel'd env so a loop/let binding off an external call declares the SAME type it emits
              k      (vs.jit-wasm/wext-sc-k fn)
              fenv0  (vs.jit-wasm/wext-sc-env (vs.jit-wasm/wext-param-env mb fn) hfi k (+ arity (vs.jit-wasm/-vcount lb)))
              sc     (and (vs.jit-wasm/w5-sc-room? mb fenv0) (not (vs.jit-wasm/w5-sc-pure? (ir-body fn) fenv0)))
              rec?   (vs.jit-wasm/contains-recur fn)
              pslots (vs.jit-wasm/w4-param-slots arity)
              ps     (if (and sc rec?) (vs.jit-wasm/w5-fn-cx-positions fenv0 pslots) (vs.jit-wasm/-vempty))
              cxf    (and sc rec? (vs.jit-wasm/w5-fn-cx? mb fenv0 (vs.jit-wasm/-vcount ps)))
              fenv   (vs.jit-wasm/w5-fn-sc-env-for mb fenv0 sc cxf pslots ps (ir-body fn))   ;; THE LAZY MARK: the open below decides alike
              positions (vs.jit-wasm/w5-code-begin-wide mb (vs.jit-wasm/wext-sc-local-bytes lb k))]
          (when sc (vs.jit-wasm/w5-emit-sc-open-for mb fenv0 (vs.jit-wasm/w5-sc-base mb fenv0) (ir-body fn)))
          (when cxf (vs.jit-wasm/w5-emit-cx-keep-ps mb fenv0 (vs.jit-wasm/w5-sc-base mb fenv0) pslots ps))
          ;; A FN-LEVEL recur (tail (recur …) to the fn head) needs the body
          ;; wrapped in a wasm loop/br-0 frame (params reused as loop locals),
          ;; exactly as w4-module-for does for the import-free frame — otherwise the
          ;; IRRecur reaches w5-emit-typed with no structured loop target and gaps.
          ;; wuni-module-for already wraps OFFSET-only recurs; wext extends that to
          ;; recurs whose feeds include a COUNTER (+ i 1): the recur-counter flag
          ;; keeps the counter raw i32 (box_i32+unbox_i32 round-trip — value-safe).
          ;; Loop RESULT byte = a real wasm valtype (offsets are i32 0x7f via
          ;; w6-valtype); the tail-walk rmt stays the w6-mt-host SEMANTIC tag so
          ;; branch values type+coerce as offsets. Gated on contains-recur, so a
          ;; body WITHOUT a fn-level recur emits no loop frame.
          (if rec?
            (do (vs.jit-wasm/mark-recur-counter mb)
                (vs.jit-wasm/w5-loop-open mb (vs.jit-wasm/w6-valtype (vs.jit-wasm/w6-mt-host)))
                (when cxf (vs.jit-wasm/w5-emit-sc-open-for mb fenv0 (+ (vs.jit-wasm/w5-sc-base mb fenv0) 1) (ir-body fn)))
                (vs.jit-wasm/w5-emit-tail mb (ir-body fn) fenv (vs.jit-wasm/w6-mt-host) 0 pslots)
                (vs.jit.wasm-builder/wasm-buffer-end mb))
            (vs.jit-wasm/w5-emit-as mb (ir-body fn) fenv (vs.jit-wasm/w6-mt-host)))
          (when sc (vs.jit-wasm/w5-emit-sc-close-all mb fenv 1 0 (vs.jit-wasm/w6-mt-host)))
          (vs.jit-wasm/code-end-wide mb positions)
          (vs.jit-wasm/w5-typed-calls-set! nil 0 [] nil)   ;; the body walked: no other frame reads the table
          (when inv (invoke-bodies mb positions efi arity))
          (typed-bodies mb positions efi (if inv 5 1) ts))
        :emitted))))

;; ── wext-root-module-for — wext for a NON-DEF ROOT ──────────────────────────────
;; A non-intrinsic call as a top-level ROOT needs the host-call ABI (u.d{argc}),
;; and the frames that lower such a call are fn-shaped: params → $entry params,
;; `body` → the walk. A root has no params; it IS the body. So this is
;; wext-module-for at arity 0 (typeidx 0 = ()→i32): wext-frame-open, then the root
;; as the body under the root env (jit_wasm.vs wext-root-env), coerced to a
;; w6-mt-host result — the value's slab offset is $entry's i32. The nil/bool
;; boxers r.bn/r.bb are imported unconditionally (nb = true, $entry = 25): the
;; nil/bool recognizer reads an IRFn's `body` field, which a root lacks, and two
;; unused imports are valid wasm. No scan-read reservation (jit_wasm.vs
;; wext-root-local-bytes says why). Reached from jit_wasm.vs module-for
;; (w3-root-host-call?) and from boot.wat's stage 4, which imports it.
(defn wext-root-module-for [mb node]
  (wext-frame-open mb true 0)
  (let [positions (vs.jit-wasm/w5-code-begin-wide mb (vs.jit-wasm/wext-root-local-bytes node))]
    (vs.jit-wasm/w5-emit-as mb node (vs.jit-wasm/w5-hold-env (vs.jit-wasm/wext-root-env node) (wext-hold-fi true false)) (vs.jit-wasm/w6-mt-host))
    (vs.jit-wasm/code-end-wide mb positions))
  :emitted)

;; ── wxc-module-for (wext + COLLECTION construction) ─────────────────────────
;; The wext frame has no collection constructors, so a body that BUILDS a
;; collection (a `[]`/`[a b]` vector, a `{…}` map, a `#{…}` set) gaps there. wxc
;; is wext with three blocks appended after the 23 host imports:
;;   23-30  the collection/box ABI (collBase 23): k.vc vec_create · k.vj
;;          vec_conj_off · k.hc hm_create · k.ha hm_assoc_off · r.bi · r.bf ·
;;          r.bk box_key_i32 · r.ks box_key_str, which w5-emit-vector/-map/-set
;;          call at collBase + offset
;;   31-37  the kernel readers (readerBase 31): r.c count · r.f first · r.t nth ·
;;          r.g get · r.j conj · r.a assoc · r.s seq
;;   38     h.Y applyArr (nameOff, argsVecOff)→off — imported, never called: no
;;          template serves it (THE LINK binds it to the `LEG!host.spread-apply`
;;          stub, an `unreachable`), and a call past u.d8 is the spread over the
;;          collection ABI (jit_wasm.vs w5-emit-spread, sim-fixes-3 F20); it stays
;;          so $entry and every funcidx above it hold
;;   39-40  r.bn boxNil · r.bb boxBool — CONDITIONAL, as in the wext frame: only when
;;          the body has a nil/bool value (body-has-nilbool?); they shift $entry 39 → 41
;; and $entry = 39 (41 with the boxers). Funcidx 0-22 are the wext layout, so the
;; wext-fi-* / wh-fi-* indices hold; the bool boxes are not at wext's 23/24 (here
;; k.vc / k.vj), so the frame marks their funcidx (mark-boxfi) and every box arm
;; reads it (boxnil-fi / boxbool-fi). MEASURED before (lane p667): without them a
;; raw nil/false/true crossed as box_i32 — the 8-argument `pr-str`'s `false` flag
;; reached prog-h-pr-join as the INT 0 (truthy) and printed unreadably — and a
;; `(not <host value>)` called funcidx 24 = k.vj, a module wasmtime refused.
;; Admitted only for a collection-building body or one with a
;; >6-arg host call (past u.d8, the spread packs through the collection ABI);
;; wext serves every other body.
(defn wxc-module-for [mb fn]
  (let [arity (param-count fn)
        tidx  (long (wext-arity-typeidx arity))
        nb    (body-has-nilbool? fn)    ;; a nil/bool value → import r.bn/r.bb (39/40), $entry 41
        ;; L24: the frame opens scopes (the six hold legs at 39 / 41) unless its body has a fn-level recur — this frame
        ;; never wraps one in a loop, and such a body keeps the region-only pair and its layout exactly
        scf   (not (vs.jit-wasm/contains-recur fn))
        inv   (invoke-entries? arity)   ;; the row's entries (U2.3 producer 6)
        ts    (vs.jit-wasm/w5-typed-def-sigs fn)]   ;; THE INSTANCES: the def's signatures, [] for any other fn
    (if (or (< tidx 0) (not (vs.jit-wasm/w4-params-dense? fn))
            (and (not (vs.jit-wasm/body-has-coll fn))         ;; a COLLECTION-building body, OR …
                 (not (vs.jit-wasm/body-has-big-call fn))))    ;; … a body with a wide host call (past u.d8: the spread) — else wext serves it
      (vs.jit-wasm/emit-gap)
      (do
        (vs.jit-wasm/mark-host-abi mb)
        (vs.jit-wasm/mark-host-call-abi mb)
        (when nb (do (vs.jit-wasm/mark-boolbox mb)          ;; the canonical nil/bool box arms
                     (vs.jit-wasm/mark-boxfi mb 39 40)))    ;; … at r.bn 39 / r.bb 40
        (vs.jit-wasm/mark-self-funcidx mb (+ (if nb 41 39) (frame-hold-legs scf)))   ;; self-recursion → $entry (funcidx 39, or 41 after the boxers; + the hold legs)
        (vs.jit-wasm/set-coll-base mb 23)          ;; coll ABI APPENDED at funcidx 23-30
        (vs.jit-wasm/set-reader-base mb 31)        ;; kernel readers APPENDED at funcidx 31-37 (count/first/nth/get/conj/assoc/seq)
        (vs.jit.wasm-builder/header mb)
        (vs.jit.wasm-builder/type-section-many mb (typed-functypes (wext-functypes) ts))
        (let [ipos (vs.jit.wasm-builder/import-section-begin-wide mb (+ (if nb 42 40) (frame-hold-legs scf)))]  ;; mem + 23 host + 8 coll + 7 readers + applyArr (+ 2 boxers) + the hold legs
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
          (vs.jit.wasm-builder/import-func mb (ra-h) (ra-Y) 3)    ;; 38 applyArr (nameOff,vecOff)→off  T3  [never called]
          (when nb
            (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bn) 1)   ;; 39 boxNil  (i32)→off  [nb]
            (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bb) 1))  ;; 40 boxBool (i32)→off  [nb]
          (import-hold-legs mb scf)                                 ;; 39 / 41 .. r.h / r.l, or the six scoped legs
          (vs.jit.wasm-builder/import-section-end-wide mb ipos))
        (invoke-func-section mb tidx inv ts)  ;; $entry : (i32^arity)→i32 (+ the row's four entries)
        (invoke-export-section mb (+ (if nb 41 39) (frame-hold-legs scf)) inv ts)   ;; $entry funcidx = 39, or 41 after the boxers; + the hold legs
        ;; L24 THE SCOPE PER FORM, as wext-module-for: the scope block after the locals, the fn body's scope around the body
        (let [hfi   (if nb 41 39)
              lb    (vs.jit-wasm/wext-local-bytes mb fn)
              k     (if scf (vs.jit-wasm/wext-sc-k fn) 0)
              fenv0 (if scf
                      (vs.jit-wasm/wext-sc-env (vs.jit-wasm/wext-param-env mb fn) hfi k (+ arity (vs.jit-wasm/-vcount lb)))
                      (vs.jit-wasm/w5-hold-env (vs.jit-wasm/wext-param-env mb fn) hfi))
              sc    (and scf (vs.jit-wasm/w5-sc-room? mb fenv0) (not (vs.jit-wasm/w5-sc-pure? (ir-body fn) fenv0)))
              fenv  (vs.jit-wasm/w5-fn-sc-env-for mb fenv0 sc false (vs.jit-wasm/-vempty) (vs.jit-wasm/-vempty) (ir-body fn))
              positions (vs.jit-wasm/w5-code-begin-wide mb (vs.jit-wasm/wext-sc-local-bytes lb k))]
          (when sc (vs.jit-wasm/w5-emit-sc-open-for mb fenv0 (vs.jit-wasm/w5-sc-base mb fenv0) (ir-body fn)))
          (vs.jit-wasm/w5-emit-as mb (ir-body fn) fenv (vs.jit-wasm/w6-mt-host))
          (when sc (vs.jit-wasm/w5-emit-sc-close-all mb fenv 1 0 (vs.jit-wasm/w6-mt-host)))
          (vs.jit-wasm/code-end-wide mb positions)
          (when inv (invoke-bodies mb positions (+ (if nb 41 39) (frame-hold-legs scf)) arity))
          (typed-bodies mb positions (+ (if nb 41 39) (frame-hold-legs scf)) (if inv 5 1) ts))
        :emitted))))

;; The wasm_builder.vs byte-store ops under this namespace's names.
(defn wasm-buffer-put-byte  [mb b]   (vs.jit.wasm-builder/wasm-buffer-put-byte mb b))
(defn wasm-buffer-length   [mb]     (vs.jit.wasm-builder/wasm-buffer-length mb))
(defn wasm-buffer-patch-byte [mb i b] (vs.jit.wasm-builder/wasm-buffer-patch-byte mb i b))
(defn wasm-buffer-put-f64   [mb x]   (vs.jit.wasm-builder/wasm-buffer-put-f64 mb x))
(defn wasm-buffer-u8    [mb]     (vs.jit.wasm-builder/wasm-buffer-u8 mb))

;; ── wuni-module-for-bytes — the UNIVERSAL host-call fn-DEF, the byte emitter ──
;; The dominant ir.vs / jit_wasm.vs shape: a TREE of calls to unresolved vars —
;; host primitives and sibling fns — interleaved with interop property/method
;; calls and control flow, every value a slab offset. The control-region typed
;; VALUE walk owns the control flow; w5-emit-call's uni arm (jit_wasm.vs) lowers
;; each unresolved-var call to a call-direct import u.d<argc>, the callee's
;; interned STRING_LEAF name passed last; interop uses the host-interop imports
;; at funcidx 0-8.
;;
;; THE IMPORT FRAME (a wide import section): 21 base func imports — 0-8 the
;; host-interop imports, 9-13 u.d0..d4, 14 u.tr (truthy decode of a host-value
;; if-test), 15-16 u.d5/d6, 17-18 k.vc/k.vj (collection literals), 19-20
;; u.m1/u.mp (.map closures) — then the conditional blocks, each appended only
;; when the body needs it (the flags in wuni-module-for-bytes). Params are slab
;; offsets (wuni-param-env, sentinel'd); arity 0-7, dense params, else gap.
;; the import module "u" — the universal host-call import module — is `ra-u`, defined once above (runtime_unbox_i32's row, the same byte). This
;; second `(defn ra-u [] [0x75])` was deleted (L12 round 6, post-redef): a name two defs define is Clojure's redefinition now, a var call, and
;; the chain's own corpus defines no name twice.
;; the CALL-DIRECT codes `u.d0`-`u.d8`, every frame's import for a call to another def, of type
;; (i32 x (n+1)) -> i32 and called NAME-LAST (jit_wasm.vs w5-emit-dcall), so the link step resolves
;; each call site once at link time
(defn wu-d0 [] [0x64 0x30])      ;; "d0" direct0 (nameOff)
(defn wu-d1 [] [0x64 0x31])      ;; "d1" direct1 (a0, nameOff)
(defn wu-d2 [] [0x64 0x32])      ;; "d2" direct2 (a0, a1, nameOff)
(defn wu-d3 [] [0x64 0x33])      ;; "d3" direct3 (a0..a2, nameOff)
(defn wu-d4 [] [0x64 0x34])      ;; "d4" direct4 (a0..a3, nameOff)
(defn wu-d5 [] [0x64 0x35])      ;; "d5" direct5 (a0..a4, nameOff)
(defn wu-d6 [] [0x64 0x36])      ;; "d6" direct6 (a0..a5, nameOff)
(defn wu-d7 [] [0x64 0x37])      ;; "d7" direct7 (a0..a6, nameOff)   [conditional, the w7? flag]
(defn wu-d8 [] [0x64 0x38])      ;; "d8" direct8 (a0..a7, nameOff)   [w7?]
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
(defn ra-sn [] [0x73 0x6e])     ;; "sn" runtime_sym_name (i32)→i32  [symName, CONDITIONAL]
(defn ra-sx [] [0x73 0x78])     ;; "sx" runtime_sym_ns   (i32)→i32  [symNs,  CONDITIONAL]
(defn ra-kn [] [0x6b 0x6e])     ;; "kn" runtime_kw_name  (i32)→i32  [kwName, CONDITIONAL; symbase+2]
(defn ra-kx [] [0x6b 0x78])     ;; "kx" runtime_kw_ns    (i32)→i32  [kwNs,   CONDITIONAL; symbase+3]
(defn ra-cp [] [0x63 0x70])     ;; "cp" runtime_contains_p (i32,i32)→i32  [object-model GET arm, CONDITIONAL]
(defn ra-cn [] [0x63 0x6e])     ;; "cn" runtime_core_name  (i32)→i32      [core-name arm, CONDITIONAL]
(defn ra-ci [] [0x63 0x69])     ;; "ci" runtime_is_core_id (i32)→i32      [core-name arm, CONDITIONAL]
(defn ra-sf [] [0x73 0x66])     ;; "sf" runtime_is_slab_form (i32)→i32    [form-read discriminant, CONDITIONAL]
(defn ra-un [] [0x75 0x6e])     ;; "un" runtime_unintern    (i32)→i32    [intern reverse reader, CONDITIONAL]
;; Reader-control ctors (the rdc? trailing block, after strop): k.kw
;; keyword-create-off / k.ws wrap-sym-off / k.wd wrap-deref-await-off — the
;; kernel-collections construction ABI that the grounded reader ctor arms call.
(defn ra-kw [] [0x6b 0x77])     ;; "kw" keyword-create-off   (nameOff,nsOff)→KEYWORD off  [CONDITIONAL; rdcbase]
(defn ra-ws [] [0x77 0x73])     ;; "ws" wrap-sym-off         (nameOff,formOff)→LIST off   [CONDITIONAL; rdcbase+1]
(defn ra-wd [] [0x77 0x64])     ;; "wd" wrap-deref-await-off  (formOff)→LIST off           [CONDITIONAL; rdcbase+2]
;; The slab-cursor byte ops (runtime.vs; alloc-free, rope-aware):
(defn ra-pb [] [0x70 0x62])     ;; "pb" runtime_cursor_peek_byte    (cursor,off)→byte|-1 [CONDITIONAL; curbase]
(defn ra-ab [] [0x61 0x62])     ;; "ab" runtime_cursor_advance_byte (cursor)→byte|-1     [CONDITIONAL; curbase+1]
;; Eq arm (w1-eq-bool-arms) — STRING_LEAF content-eq (spliced runtime.vs export):
(defn ra-qe [] [0x71 0x65])     ;; "qe" runtime_str_eq_p (a,b)→raw i32 0/1              [CONDITIONAL; eqbase]

;; The uni frame's functypes: 0 ()→i32 · 1 (i32)→i32 · 2 (f64)→i32 · 3-8 (i32^2..7)→i32.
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
;; The same table + the two call7/call8 functypes — emitted ONLY for a body that imports u.d7/u.d8 (w7?), so every
;; other uni module keeps the 9-entry type section.
(defn wuni-functypes-wide []
  (conj (conj (wuni-functypes)
              [[0x7f 0x7f 0x7f 0x7f 0x7f 0x7f 0x7f 0x7f]      [0x7f]])    ;; 9  (i32^8)→i32   u.d7 (a0..a6, nameOff)
        [[0x7f 0x7f 0x7f 0x7f 0x7f 0x7f 0x7f 0x7f 0x7f] [0x7f]]))         ;; 10 (i32^9)→i32   u.d8 (a0..a7, nameOff)
;; the uni type section written in place: the SAME bytes type-section-many writes over (wuni-functypes)
;; (9 functypes, section size 66) or (wuni-functypes-wide) (11, size 91), without building that table per framed
;; module — every vector literal is a kernel persistent vec, and the table is 19 / 23 of them. The table defns
;; above document the layout and the wide variant's order.
(defn -wuni-ft-i32n [mb k] (let [k (long k)]                         ;; (i32^k)→i32: 0x60 · k · k × 0x7f · 1 · 0x7f
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x60)
  (vs.jit.wasm-builder/wasm-buffer-byte mb k)
  (loop [i 0] (when (< i k) (vs.jit.wasm-builder/wasm-buffer-byte mb 0x7f) (recur (inc i))))
  (vs.jit.wasm-builder/wasm-buffer-byte mb 1)
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x7f)))
;; wuni-type-section-t: the same, THE INSTANCES' functypes after the table (typed-ft!), then THE TYPED CALLS' (U2 step 5a,
;; typed-call-ft!: the signatures the frame imports u.t:<sig> for, uni-typed-calls); ts and cs [] write the table alone
(defn wuni-type-section-t [mb wide? ts cs]
  (vs.jit.wasm-builder/wasm-buffer-byte mb 0x01)             ;; section id: type
  (vs.jit.wasm-builder/wasm-buffer-byte mb (+ (+ (if wide? 91 66) (typed-ft-size ts)) (typed-call-ft-size cs)))   ;; content size (1 count byte + the entries)
  (vs.jit.wasm-builder/wasm-buffer-byte mb (+ (+ (if wide? 11 9) (count ts)) (count cs)))  ;; functype count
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
  (typed-ft! mb ts)                                 ;; THE INSTANCES' functypes, from 11 (wide) or 9
  (typed-call-ft! mb cs)                            ;; THE TYPED CALLS' functypes, after the instances'
  :ok)
(defn wuni-type-section [mb wide?] (wuni-type-section-t mb wide? [] []))

;; uni $entry arity → typeidx: the uni frame admits 0-7 params (e.g. ir.vs vs-hash-field has 7), the
;; wider ones needing no extra import, just the wider $entry functype above. A named call of up to 6 args
;; rides u.d0..d6, a 7- or 8-arg one the conditional u.d7/d8; a wider one the spread (jit_wasm.vs w5-emit-spread).
(defn wuni-arity-typeidx [arity]
  (cond (= arity 0) 0 (= arity 1) 1 (= arity 2) 3 (= arity 3) 4
        (= arity 4) 5 (= arity 5) 6 (= arity 6) 7 (= arity 7) 8 :else -1))
;; the UNI frame's $entry type (EM1 B2): seven params at most in the fixed section, eight and nine in the wide one
;; (wuni-functypes-wide's 9 and 10, u.d7's and u.d8's), which a frame of eight or nine params writes whatever it imports
;; — vs.wasm.encode's sig-typeidx reads the same rows. MEASURED before: eve.map's make-two-entry-node!,
;; copy-node-replace-kv! (eight params), copy-node-add-kv! and copy-node-remove-kv-add-child! (nine) gapped the frame
;; (`wuni-module-for: arity past 7`), so the DSL route (vs2wat, KE-2's kernel residents) had no frame for them. The
;; multi-arity frame keeps wuni-arity-typeidx (its type section is the fixed one)
(defn wuni-entry-typeidx [arity] (let [arity (long arity)]
  (cond (<= arity 7) (wuni-arity-typeidx arity) (= arity 8) 9 (= arity 9) 10 :else -1)))

(defn wuni-module-for-bytes [mb fn]
  (let [arity (param-count fn)
        ts    (vs.jit-wasm/w5-typed-def-sigs fn)   ;; THE INSTANCES: the def's signatures, [] for any other fn
        tidx  (long (wuni-entry-typeidx arity))
        w8f   (vs.jit-wasm/w8-body-flags fn)   ;; the call bits of the body, one walk (jit_wasm.vs w8-flags)
        mc?   (vs.jit-wasm/w8-flag? w8f 13)   ;; body has a CAPTURING .map (kind 3) → import u.mc (CONDITIONAL)
        r1?   (vs.jit-wasm/w8-flag? w8f 14)   ;; body has a composed reduce → import u.r1 (CONDITIONAL)
        mcN?  (or (vs.jit-wasm/w8-flag? w8f 15) (vs.jit-wasm/w8-flag? w8f 17))   ;; interop .map mcN OR a map-array self/cap map → import u.mcN (CONDITIONAL)
        pc?   (vs.jit-wasm/w8-flag? w8f 16)    ;; body has a prop-eq predicate call → import u.pc (CONDITIONAL)
        nb?   (body-has-nilbool? fn)    ;; body has a nil/bool VALUE → import r.bn/r.bb (CONDITIONAL)
        wc?   (vs.jit-wasm/w8-flag? w8f 9)   ;; body has a higher-order param-call (f acc x) → import u.W0..u.W3 (CONDITIONAL)
        cl?   (vs.jit-wasm/w5-body-has-valuefn fn)  ;; body has a value-position closure → import u.C0..u.C4 (CONDITIONAL; native walker)
        ncond (+ (if mc? 1 0) (if r1? 1 0) (if mcN? 1 0) (if pc? 1 0))   ;; # conditional u.* imports before r.bn
        wcbase (+ 21 ncond (if nb? 2 0))       ;; u.W0 funcidx (after r.bn/r.bb)
        clbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0))  ;; u.C0 funcidx (after u.W0..3)
        sym?  (vs.jit-wasm/w8-flag? w8f 5)    ;; body calls reader-symbol-name/reader-symbol-ns → import r.sn/r.sx (CONDITIONAL)
        symbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0))  ;; r.sn funcidx (after u.C0..4); r.sx = +1
        ;; Body builds an ANODE through a make-*-node call → import the ANODE ctor block
        ;; k.ac1..ac5 + k.amc (CONDITIONAL; a body without one imports none). acbase = the
        ;; k.ac1 funcidx; k.ac2 = acbase+1 … k.amc = acbase+5. The i32-field unbox
        ;; (var/var-ref/local id/slot) uses the INLINE w5-uni-unbox-i32 idiom (off+16
        ;; i32.load — value-identical to runtime_unbox_i32), so NO r.u import is needed.
        ac?   (vs.jit-wasm/w8-flag? w8f 6)
        acbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0))
        ;; Object model: a body calling a GET-family arm (hmHasArm/hmGetArm/vecNthArm/
        ;; vecGetArm) imports the 9-entry objmodel bundle (CONDITIONAL, after the ANODE
        ;; ctor block): the readers r.cp/r.g/r.t/r.c (runtime_contains_p/get/nth/count)
        ;; at ombase+0..3, then the kernel key codec k.tkn/tks/tkb/tkz/tkr at ombase+4..8.
        ;; The whole bundle imports together under one base, and the arm computes each
        ;; import's funcidx from it. The key marshal (to-key-offset) is native over the
        ;; key codec and the index marshal (to-int-offset) inline over box_i32, so
        ;; neither needs a call-direct import.
        ;;
        om?   (vs.jit-wasm/w8-flag? w8f 1)
        ombase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0))
        ;; Intern/core-name (j3CoreName/coreName → runtime_core_name,
        ;; j3IsCoreId/isCoreId → runtime_is_core_id). CONDITIONAL, appended LAST after
        ;; r.cp/g/t/c so a body without a core-name leaf imports none.
        ;; cnbase = r.cn funcidx; r.ci = cnbase+1. Operand is an
        ;; INT32 block offset (the leaves take an internId id_off); result is a STRING|
        ;; NIL block (cn) or BOOL block (ci) offset → w6-mt-host, no rebox.
        cn?   (vs.jit-wasm/w8-flag? w8f 2)
        cnbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0))
        ;; Form-READ discriminant: a body calling a form-read leaf
        ;; (formCount/jsLen/len/alen/formNth/jsNth/nth) imports runtime_is_slab_form so
        ;; the read arm can guard `is_slab_form(off) ? native : u.d1` — making the
        ;; read safe over a runtime-array HANDLE. CONDITIONAL, appended LAST after
        ;; r.cn/r.ci; a body without one imports none. sfbase = r.sf funcidx (1 import).
        sf?   (vs.jit-wasm/w8-flag? w8f 3)
        sfbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0))
        ;; Unintern (id → STRING|NIL) → native runtime_unintern
        ;; (the reverse intern-table reader, a runtime.wasm export bound at io.r.un).
        ;; CONDITIONAL, appended LAST after r.sf; a body without one imports none. unbase = r.un
        ;; funcidx (1 import). Same id_off→offset shape as r.cn (no rebox).
        un?   (vs.jit-wasm/w8-flag? w8f 4)
        unbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0))
        ;; Fn-node ctors: the fnc trailing block (k.fnn/fna/fnm) — appended LAST
        ;; (after r.un), gated on ac? (a fn-ctor body IS an anode-ctor body). fncbase = the
        ;; full import count so far (= the pre-fnc $entry funcidx); k.fnn=fncbase, fna=+1, fnm=+2.
        fncbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0))
        ;; Body calls an import-needing string leaf (substring-from / string-starts-with? /
        ;; munge-method / … — w8-callee-in?'s STR_READER set) → import the 7-reader str block
        ;; (r.su/sw/mm/scf/ew/ic/je; CONDITIONAL, appended after the ac? fnc block). strbase =
        ;; r.su funcidx; sw=+1 mm=+2 scf=+3 ew=+4 ic=+5 je=+6. The w5-emit-call string arms
        ;; fire ONLY on the mark (str-fi ≥ 0) — a frame without the block never emits them.
        strop? (vs.jit-wasm/w8-flag? w8f 8)
        strbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0) (if ac? 4 0))
        ;; Body calls a grounded reader-control ctor (reader-keyword /
        ;; reader-wrap-symbol / reader-wrap-deref-await — w8-callee-in?'s READER_CTOR set) →
        ;; import the 3-entry rdc block (k.kw/ws/wd; CONDITIONAL, appended LAST
        ;; after the strop block so a body without one imports none).
        ;; rdcbase = k.kw funcidx; ws=+1, wd=+2.
        rdc? (vs.jit-wasm/w8-flag? w8f 7)
        rdcbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0) (if ac? 4 0) (if strop? 7 0))
        ;; Cursor byte ops: body has a cursor byte-op core-call → import the
        ;; 2-entry cursor block (r.pb/r.ab; appended LAST after the rdc block so
        ;; a body without one imports none).
        ;; curbase = r.pb funcidx; r.ab = curbase+1. The funcidx rides the
        ;; member emit ENV (w5-cursor-env, the getvar channel discipline).
        cur? (vs.jit-wasm/w5-body-has-cursor fn)
        curbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0) (if ac? 4 0) (if strop? 7 0) (if rdc? 3 0))
        ;; Eq arm (w1-eq-bool-arms): body has a 2-arg =/not=/strict-equal? →
        ;; import r.qe (runtime_str_eq_p, the typekey arm's STRING content-eq branch;
        ;; appended LAST after the cursor block; a body without one imports none).
        ;; eqbase rides the member emit ENV (w5-eq-arm-env, the cursor discipline).
        eq? (vs.jit-wasm/w5-body-has-eqarm fn)
        eqbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0) (if ac? 4 0) (if strop? 7 0) (if rdc? 3 0) (if cur? 2 0))
        ;; A 7- or 8-arg static named call (not `str`, which folds) → import u.d7 + u.d8 (appended LAST, after r.qe).
        ;; w7base = u.d7's funcidx; u.d8 = w7base+1. w7?=false adds no imports.
        w7? (vs.jit-wasm/w8-flag? w8f 11)
        w7base (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0) (if ac? 4 0) (if strop? 7 0) (if rdc? 3 0) (if cur? 2 0) (if eq? 1 0))
        ;; A VALUE-position IRSymRef (a host global such as core.vs vs--mk-async-iter's Symbol) → import h.V
        ;; getvar, the getvar channel that w5-emit-typed's symref arm reads through w5-getvar-fi. Without it
        ;; that arm gaps in this frame (a standalone uni module has no const/fn-table env). Appended LAST
        ;; (after u.d7/d8).
        gv? (vs.jit-wasm/w5-body-has-valsym fn)
        gvbase (+ w7base (if w7? 2 0))
        wide? (or w7? (> arity 7))   ;; the wide type table: u.d7/u.d8 imported, or $entry takes 8 or 9 params
        ;; THE TYPED CALLS (U2 step 5a, §2.2 (d)): the signatures the def's body calls typed, those whose functypes fit the
        ;; one-byte type section (uni-typed-calls); [] for any other fn. Imported after r.cy, so $entry is the old index +
        ;; their count (efi); the hold legs keep theirs (hfi = gvbase + gv?)
        cs (uni-typed-calls fn wide? ts)
        efi (+ (+ gvbase (if gv? 1 0) 6) (count cs))]
    (if (or (< tidx 0) (not (vs.jit-wasm/w4-params-dense? fn)))
      (vs.jit-wasm/emit-gap)                            ;; arity>9 / non-dense params → gap
      (do
        (vs.jit-wasm/mark-host-abi mb)            ;; enable w5-emit-typed's interop/new arms
        (vs.jit-wasm/uni-mark mb)                     ;; enable w5-emit-call's generic-call arm + string/kw intern
        ;; canonical nil/bool box (as in the wext frame): a nil/bool VALUE coerced
        ;; to a host offset boxes via r.bn/r.bb (NIL / BOOL_FALSE/TRUE), NOT box_i32(0),
        ;; which htruthy would read as truthy. Their funcidx is AFTER the base 21 + the
        ;; conditional u.* imports (ncond).
        (when nb? (do (vs.jit-wasm/mark-boolbox mb)
                      (vs.jit-wasm/mark-boxfi mb (+ 21 ncond) (+ 22 ncond))))
        ;; self-recursion: a uni fn that calls ITSELF ((defn f [x] … (f y) …)) lowers
        ;; the self-call to wasm-buffer-call(self-funcidx); mark it = $entry's funcidx, after
        ;; ALL imports including every conditional block. It MUST match the $entry funcidx at
        ;; export-func-at below: a self-call aimed at an import instead leaves args on the
        ;; stack ("fallthru found N"). Only w5-emit-self-call reads it.
        (vs.jit-wasm/mark-self-funcidx mb efi)   ;; $entry funcidx (after … + call7/8 + h.V + the 2 binding-site holds + the 4 scope legs + the typed calls)
        (vs.jit.wasm-builder/header mb)
        (wuni-type-section-t mb wide? ts cs)   ;; +2 functypes when u.d7/u.d8 import or $entry takes 8 or 9 params; the instances', the typed calls'
        ;; WIDE import framing (5-byte padded-LEB size): the section exceeds the
        ;; 127B single-byte cap. u.d5/u.d6 sit after u.tr and reuse the arity-6/7
        ;; functypes 7/8 the $entry path declares.
        ;; the count: memory + the func imports before getvar + h.V + the 2 binding-site holds (r.hs r.ls) + the 3 scope legs
        ;; (r.so r.sc r.ss, L24). The legs were added below without this count (gvbase + 3): THE LINK read three imports
        ;; fewer than the section held, so $entry's funcidx named a function past the table and lk_prog's type lookup
        ;; (boot.vs lk_tptr) read garbage — MEASURED 2026-10-24: every VS_UNI_FRAME=bytes compile faulted in _start → link
        (let [ipos (vs.jit.wasm-builder/wuni-import-section-begin mb (+ (+ gvbase 7 (if gv? 1 0)) (count cs)))]   ;; + r.cy (L24 K7) + the typed calls
          (vs.jit.wasm-builder/import-mem  mb (ra-env) (ra-memory) 1 32768)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bi) 1)   ;; 0 box_i32 (i32)→i32      [host-interop 0-8]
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
          ;; runtime_sym_name/runtime_sym_ns — appended LAST (after u.C0..4) so a
          ;; body without symName/symNs imports neither. r.sn =
          ;; symbase, r.sx = symbase+1; w5-emit-call's symName/symNs arms
          ;; wasm-buffer-call them via symslice-fi.
          (when sym? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-sn) 1)   ;; r.sn runtime_sym_name (i32)→i32
                         (vs.jit.wasm-builder/import-func mb (ra-r) (ra-sx) 1)   ;; r.sx runtime_sym_ns   (i32)→i32
                         (vs.jit.wasm-builder/import-func mb (ra-r) (ra-kn) 1)   ;; r.kn runtime_kw_name  (i32)→i32 [symbase+2]
                         (vs.jit.wasm-builder/import-func mb (ra-r) (ra-kx) 1)   ;; r.kx runtime_kw_ns    (i32)→i32 [symbase+3]
                         (mark-symslice-fi mb symbase)))                  ;; r.sn funcidx = symbase
          ;; The ANODE ctor block k.ac1..ac5 + k.amc (after the r.sn..r.kx block):
          ;; k.ac1 = acbase … k.amc = acbase+5. The i32-field unbox uses the INLINE
          ;; off+16 idiom (no r.u import). w5-emit-uni-call's ANODE arm
          ;; wasm-buffer-calls these via anode-ctor-fi.
          (when ac? (do (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ac1) 3)  ;; k.ac1 (i32,i32)→i32        typeKey + 1 slot
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ac2) 4)  ;; k.ac2 (i32,i32,i32)→i32    typeKey + 2 slots
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ac3) 5)  ;; k.ac3 (i32,i32,i32,i32)→i32 typeKey + 3 slots
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ac4) 6)  ;; k.ac4 (i32^5)→i32 typeKey + 4 slots [catch; acbase+3]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ac5) 7)  ;; k.ac5 (i32^6)→i32 typeKey + 5 slots [def; acbase+4]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-amc) 1)  ;; k.amc (i32)→i32 metaHandle→formMap [def meta; acbase+5]
                        (mark-anode-ctor-fi mb acbase)))                 ;; k.ac1 funcidx = acbase
          ;; The objmodel bundle (after the ANODE ctor block): r.cp/r.g/r.t/r.c at
          ;; ombase+0..3 — contains_p/get/nth (i32,i32)→i32 (type 3), count (i32)→i32
          ;; (type 1) — then the key codec k.tkn/tks/tkb/tkz/tkr at ombase+4..8 for the
          ;; native key marshal. objmodel-arm-fi marks ombase; the emit arm computes
          ;; each import's funcidx from it.
          (when om? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-cp) 3)   ;; r.cp runtime_contains_p (i32,i32)→i32  [ombase+0]
                        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-g) 3)    ;; r.g  runtime_get        (i32,i32)→i32  [ombase+1]
                        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-t) 3)    ;; r.t  runtime_nth        (i32,i32)→i32  [ombase+2]
                        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-c) 1)    ;; r.c  runtime_count      (i32)→i32      [ombase+3]
                        ;; The kernel key codec — to-key-offset native (w6k-emit-key-off)
                        (vs.jit.wasm-builder/import-func mb (ra-k) (w6k-ra-tkn) 2)  ;; k.tkn (f64)→i32       [ombase+4]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (w6k-ra-tks) 3)  ;; k.tks (i32,i32)→i32   [ombase+5]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (w6k-ra-tkb) 1)  ;; k.tkb (i32)→i32       [ombase+6]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (w6k-ra-tkz) 0)  ;; k.tkz ()→i32          [ombase+7]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (w6k-ra-tkr) 1)  ;; k.tkr (i32)→i32       [ombase+8]
                        (mark-objmodel-arm-fi mb ombase)))               ;; reader-bundle BASE funcidx = ombase
          ;; r.cn/r.ci (runtime_core_name/is_core_id) — appended LAST
          ;; (after r.cp/g/t/c) so a body without a core-name leaf imports none.
          ;; r.cn = cnbase, r.ci = cnbase+1. Both
          ;; (i32)→i32 (type 1). DEFAULT-ON per-body (cn?=true when the body calls a
          ;; recognized core-name leaf) — no handle risk: the operand is an INT32 id_off.
          (when cn? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-cn) 1)   ;; r.cn runtime_core_name  (i32)→i32  [cnbase]
                        (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ci) 1)   ;; r.ci runtime_is_core_id (i32)→i32  [cnbase+1]
                        (mark-corename-fi mb cnbase)))                   ;; r.cn funcidx = cnbase
          ;; r.sf (runtime_is_slab_form) — appended LAST (after r.cn/ci)
          ;; so a body without a form-read leaf imports none. (i32)→i32.
          (when sf? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-sf) 1)   ;; r.sf runtime_is_slab_form (i32)→i32 [sfbase]
                        (mark-slabform-fi mb sfbase)))                   ;; r.sf funcidx = sfbase
          ;; r.un (runtime_unintern) — appended LAST (after r.sf); a body without one
          ;; imports none. (i32)→i32 (id_off → STRING|NIL block offset), bound at io.r.un.
          (when un? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-un) 1)   ;; r.un runtime_unintern (i32)→i32 [unbase]
                        (mark-unintern-fi mb unbase)))                   ;; r.un funcidx = unbase
          ;; Fn-node ctors: k.fnn/fna/fnm — appended LAST (after r.un), gated on ac?.
          ;; Reuse existing wuni functypes by arg count: fnn 2-arg=type3, fnm 3-arg=type4, fna
          ;; 4-arg=type5. fncbase = k.fnn funcidx; fna=+1, fnm=+2. w5-emit-anode-ctor's fn arms
          ;; wasm-buffer-call these via fn-ctor-fi. (A body without a fn-ctor still imports them
          ;; when ac? — harmless unused imports; keeps the accounting one gate.)
          (when ac? (do (vs.jit.wasm-builder/import-func mb (ra-k) (ra-fnn) 3)  ;; k.fnn (i32,i32)→i32          [fncbase]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-fna) 5)  ;; k.fna (i32^4)→i32            [fncbase+1]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-fnm) 4)  ;; k.fnm (i32,i32,i32)→i32      [fncbase+2]
                        (vs.jit.wasm-builder/import-func mb (ra-k) (ra-uz)  1)  ;; k.uz  (i32)→i32 nil-safe i32n unbox [fncbase+3]
                        (mark-fn-ctor-fi mb fncbase)))                   ;; k.fnn funcidx = fncbase
          ;; The 7-reader str block (appended after the fnc block): su 3-arg = type 4;
          ;; sw/scf/ew/ic 2-arg = type 3; mm/je 1-arg = type 1. The w5-emit-call string arms
          ;; wasm-buffer-call these via str-fi (+0 su · +1 sw · +2 mm · +3 scf · +4 ew · +5 ic ·
          ;; +6 je); box_i32 is r.bi at funcidx 0 (no import needed here).
          (when strop? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-su) 4)  ;; r.su subs          (i32,i32,i32)→i32 [strbase]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-sw) 3)  ;; r.sw starts_with_p (i32,i32)→i32     [strbase+1]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-mm) 1)  ;; r.mm munge         (i32)→i32         [strbase+2]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-scf) 3) ;; r.scf str_flat (LEAF concat; uni consumers are leaf-only) [strbase+3]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ew) 3)  ;; r.ew ends_with_p   (i32,i32)→i32     [strbase+4]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ic) 3)  ;; r.ic includes_p    (i32,i32)→i32     [strbase+5]
                           (vs.jit.wasm-builder/import-func mb (ra-r) (ra-je) 1)  ;; r.je json_str_escape (i32)→i32       [strbase+6]
                           (mark-str-fi mb strbase)))                      ;; r.su funcidx = strbase
          ;; Reader-control ctor block (appended LAST, after the str block). k.kw/ws/wd →
          ;; kernel-collections keyword-create-off/wrap-sym-off/wrap-deref-await-off; the
          ;; w5-emit-reader-ctor arms wasm-buffer-call these via reader-ctor-fi.
          (when rdc? (do (vs.jit.wasm-builder/import-func mb (ra-k) (ra-kw) 3)  ;; k.kw keyword-create-off (i32,i32)→i32 [rdcbase]
                         (vs.jit.wasm-builder/import-func mb (ra-k) (ra-ws) 3)  ;; k.ws wrap-sym-off       (i32,i32)→i32 [rdcbase+1]
                         (vs.jit.wasm-builder/import-func mb (ra-k) (ra-wd) 1)  ;; k.wd wrap-deref-await-off (i32)→i32    [rdcbase+2]
                         (mark-reader-ctor-fi mb rdcbase)))               ;; k.kw funcidx = rdcbase
          ;; The cursor byte-op block (appended LAST, after rdc).
          ;; The w5-emit-call cursor arms wasm-buffer-call these via w5-cursor-fi (env).
          (when cur? (do (vs.jit.wasm-builder/import-func mb (ra-r) (ra-pb) 3)  ;; r.pb runtime_cursor_peek_byte    (i32,i32)→i32 [curbase]
                         (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ab) 1))) ;; r.ab runtime_cursor_advance_byte (i32)→i32     [curbase+1]
          ;; Eq arm: r.qe (appended LAST, after the cursor block).
          (when eq? (vs.jit.wasm-builder/import-func mb (ra-r) (ra-qe) 3))      ;; r.qe runtime_str_eq_p (i32,i32)→i32 [eqbase]
          ;; call7 / call8 — appended LAST (after r.qe); functypes 9/10 exist only in the wide table (w7?).
          (when w7? (do (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d7) 9)    ;; u.d7 (i32^8)→i32 (a0..a6, nameOff) [w7base]
                        (vs.jit.wasm-builder/import-func mb (ra-u) (wu-d8) 10))) ;; u.d8 (i32^9)→i32 (a0..a7, nameOff) [w7base+1]
          (when gv? (vs.jit.wasm-builder/import-func mb (ra-h) (ra-getv) 1))     ;; h.V getvar (nameOff)→off [gvbase]
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-hs) 1)     ;; r.hs (x)→x   the binding-site hold, COUNTED [gvbase + gv?] (L24 K5: the UNI frame closes its scopes)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ls) 3)     ;; r.ls (v,x)→v the scope's release, a drop
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-so) 0)     ;; r.so ()→s     the form's scope opens      [hfi+2] (L24)
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-sc) 3)     ;; r.sc (v,s)→v  the form's value kept, s tossed [hfi+3]
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-ss) 4)     ;; r.ss (c,old,new)→new the frame-store rule  [hfi+4]
          (vs.jit.wasm-builder/import-func mb (ra-r) (ra-cy) 4)     ;; r.cy (s,j,v)→v      a loop's carry (L24 K7) [hfi+5]
          (typed-call-imports! mb cs (+ (if wide? 11 9) (count ts)))   ;; THE TYPED CALLS: u.t:<sig> at hfi+6+k, functype after the instances'
          (vs.jit.wasm-builder/wuni-import-section-end mb ipos))
        (vs.jit.wasm-builder/func-section-many mb (typed-fidx [tidx] (if wide? 11 9) ts))  ;; $entry : (i32^arity)→i32, then THE INSTANCES
        (if (> (count ts) 0) (typed-export-section mb efi false ts) (vs.jit.wasm-builder/export-func-at mb efi))  ;; $entry funcidx (after … + rdc + cursor + eq + call7/8 + h.V + the binding-site holds + the scope legs + the typed calls)
        ;; WIDE code framing (5-byte padded-LEB sizes) so a >127B body emits.
        (vs.jit-wasm/wuni-mark-scan-base mb fn)         ;; scan arm scratch-local base (no-scan body: harmless)
        (vs.jit-wasm/wuni-mark-numbox-scratch mb fn)    ;; numbox f64 scratch index (the LAST declared local)
        (vs.jit-wasm/mark-refslot-nilnorm mb true) ;; nullable-ref slots normalize NIL → 0
        ;; the frame table the named-call arm reads (vs.jit-wasm/w5-typed-site), cleared after the instances
        (vs.jit-wasm/w5-typed-calls-set! mb (+ gvbase (if gv? 1 0) 6) cs (vs.jit-wasm/w5-typed-caller fn))
        (let [lbytes (vs.jit-wasm/wuni-local-bytes mb fn)
              positions (vs.jit-wasm/wuni-code-begin mb lbytes)]
          ;; fn-level tail recur (recur to the params, not inside an explicit loop)
          ;; → wrap the body in a wasm loop and tail-walk it (mirrors w4-module-for):
          ;; recur lowers to local.set params + br 0. All loop-carried values are
          ;; offsets (w6-mt-host), so an offset-only recur (e.g. (recur hash (next s)))
          ;; emits; a counter recur (recur (+ i 1)) still gaps (i is an offset param).
          ;; L24 THE SCOPE PER FORM: the fn body's scope opens before the body (its handle in the first scope local), its
          ;; value is kept into the caller's open scope as it closes; the fn-level loop's base depth is 1 (a recur to the
          ;; params leaves the body's scope open)
          (let [fenv0 (vs.jit-wasm/w5-hold-env (vs.jit-wasm/w5-wide-env (vs.jit-wasm/w5-eq-arm-env (vs.jit-wasm/w5-cursor-env (vs.jit-wasm/w5-getvar-env (vs.jit-wasm/wuni-param-env mb fn) (if gv? gvbase -1)) (if cur? curbase -1)) (if eq? eqbase -1)) (if w7? w7base -1)) (+ gvbase (if gv? 1 0)))
                sc (and (vs.jit-wasm/w5-sc-room? mb fenv0) (not (vs.jit-wasm/w5-sc-pure? (ir-body fn) fenv0)))
                ;; L24 K7: a fn-level recur carries its offset params in the body's scope, its iteration's scope above it
                rec? (vs.jit-wasm/contains-recur fn)
                pslots (vs.jit-wasm/w4-param-slots arity)
                ps (if (and sc rec?) (vs.jit-wasm/w5-fn-cx-positions fenv0 pslots) (vs.jit-wasm/-vempty))
                cxf (and sc rec? (vs.jit-wasm/w5-fn-cx? mb fenv0 (vs.jit-wasm/-vcount ps)))
                fenv (vs.jit-wasm/w5-fn-sc-env-for mb fenv0 sc cxf pslots ps (ir-body fn))
                ;; THE PARAMETER EDGE (L12 C4-1b) below: a frame (no recur) whose env carries a guard mask is guarded. THE RAW
                ;; INSTANCE (U2 step 4): the guarded longs' slots when a signature qualifies, watched in $entry's rung walk
                gd (and (not rec?) (> (vs.jit-wasm/w5-guard-mask fenv) 0))
                rs (if gd (vs.jit-wasm/w5-typed-raw-slots-of fenv ts) nil)]
            (when sc (vs.jit-wasm/w5-emit-sc-open-for mb fenv0 (vs.jit-wasm/w5-sc-base mb fenv0) (ir-body fn)))
            (when cxf (vs.jit-wasm/w5-emit-cx-keep-ps mb fenv0 (vs.jit-wasm/w5-sc-base mb fenv0) pslots ps))
            (let [noted
                  (if rec?
                    ;; loop RESULT byte = a real wasm valtype (offsets are i32 0x7f); the
                    ;; tail-walk's rmt stays the w6-mt-host SEMANTIC tag (so branch values
                    ;; type+coerce as offsets). w6-valtype maps 0xF0 → 0x7f.
                    (do (vs.jit-wasm/w5-loop-open mb (vs.jit-wasm/w6-valtype (vs.jit-wasm/w6-mt-host)))
                        (when cxf (vs.jit-wasm/w5-emit-sc-open-for mb fenv0 (+ (vs.jit-wasm/w5-sc-base mb fenv0) 1) (ir-body fn)))
                        (vs.jit-wasm/w5-emit-tail mb (ir-body fn) fenv (vs.jit-wasm/w6-mt-host) 0 pslots)
                        (vs.jit.wasm-builder/wasm-buffer-end mb)
                        false)
                    ;; sentinel'd env: calls type as offsets; + the getvar/cursor/eq funcidx channels
                    ;; THE PARAMETER EDGE: a guarded frame emits the tag test, then the rung body or the boxed body
                    (if gd
                      (vs.jit-wasm/w5-emit-guarded mb fn fenv rs)
                      (do (vs.jit-wasm/w5-emit-as mb (ir-body fn) fenv (vs.jit-wasm/w6-mt-host)) false)))]
              (when sc (vs.jit-wasm/w5-emit-sc-close-all mb fenv 1 0 (vs.jit-wasm/w6-mt-host)))
              (vs.jit-wasm/wuni-code-end mb positions)
              (uni-typed-bodies mb (vs.jit-wasm/w5-fr fn fenv0 fenv sc lbytes) [rs noted] [positions efi] ts)
              (vs.jit-wasm/w5-typed-calls-set! nil 0 [] nil))))   ;; the instances walked: no other frame reads the table
        :emitted))))

;; ── wuni-module-for — the UNI frame, through the IR -> DSL backend ──────────────
;; A root is framed by vs.wasm.backend (uni-module: the frame's module as a `(wasm/module …)` form, its analysis state
;; on a 'WBUF' record of its own) and the form is written into mb by vs.wasm.encode — the module the byte emitter
;; writes, byte for byte (toolchain/dsl-backend-parity, its ENCODE column; the chain's fixed point, gen-3 framed here
;; == gen-2 framed by the byte emitter). Both are compiler members (vs/docs/compiler-members.md). A node the backend does
;; not frame is this frame's gap: its gap! is vs.jit-wasm/emit-gap in the builder, the trip boot.wat $e4_emit catches,
;; so the root falls to the frames after UNI as when the byte emitter gaps. VS_UNI_FRAME=bytes in the compile's
;; environment (scripts/vs-wasm-leg forwards it to wasmtime) frames every root through the byte emitter instead — the
;; A/B, and every compile by gen-1 in the chain. VS_UNI_FRAME is read once a process, here and only here
;; (vs.wasm.backend gap-why? asks the same mode): 0 not read · 1 unset (the backend frames) · 2 bytes (the byte
;; emitter frames) · 3 why (the backend frames and names its gaps).
(def uni-frame-mode (atom 0))

(defn uni-frame-env-mode []
  (let [m (deref uni-frame-mode)]
    (if (= m 0)
      (let [v (System/getenv "VS_UNI_FRAME")
            r (if (= v "bytes") 2 (if (= v "why") 3 1))]
        (reset! uni-frame-mode r)
        r)
      m)))

(defn uni-frame-bytes? [] (= (uni-frame-env-mode) 2))

;; VS_UNI_FRAME=why (vs.wasm.backend gap-why?) also prints `UNI-TRACE frame`, `framed` and `encoded` around the two
;; calls, so the last line before a gap places it: in the backend's walk, between them, or in the encoder.
(defn wuni-module-for [mb irfn]
  ;; THE FRAME'S DEF (U2 steps 2, 4, 6; vs.jit-wasm/w5-frame-def-set!): the def this frame frames, from 'WBUF' slot 49 —
  ;; boot.vs's arm (1b) stamps it (def_fn_name: a def whose init is an 'NFN ', the frame over that fn), as def-module-for
  ;; does before it routes here; a frame that names no def (arm (1)'s wrapper over a root, slot 49 at 0) clears the slot
  ;; facts' name, the ^:unboxed claim and the instances' def. Under `link`, `session` and `pair` arm (1b) is a fn def's first
  ;; frame, so def-module-for alone would leave the def unnamed there (read 2026-12-12, boot.vs 676-698)
  ;; the slot read as the nameId NUMBER (uni-self-name-id), as def-module-for passes it — read as a value it is the name's
  ;; string, and w5-frame-def-set! threw on it in every arm (1b) frame
  (vs.jit-wasm/w5-frame-def-set! (vs.jit-wasm/uni-self-name-id mb) irfn)
  (if (uni-frame-bytes?)
    (wuni-module-for-bytes mb irfn)
    (if (vs.wasm.backend/gap-why?)
      (do (println "UNI-TRACE frame")
          (let [form (vs.wasm.backend/uni-module irfn)]
            (println "UNI-TRACE framed")
            (let [r (vs.wasm.encode/write-uni-module! mb form)]
              (println "UNI-TRACE encoded")
              r)))
      (vs.wasm.encode/write-uni-module! mb (vs.wasm.backend/uni-module irfn)))))

;; ── wmulti-module-for — MULTI-ARITY arity-dispatch $entry ───────────────────
;; A (defn f ([a] …) ([a b] …)) is a params==nil IRFn whose BODY is the arities
;; vector, which no fixed-arity frame can walk. wmulti frames $entry as
;; (i32^(maxArity+1))→i32 — a LEADING argc + maxArity slab-offset params — and
;; dispatches on argc, emitting each arity body via the SAME uni host-call walk the
;; fixed-arity uni frame uses (the arity bodies are uni-shaped: let/if/loop over
;; host calls + interop). Analyzer slot s of every param / body-local remaps to
;; wasm index s+1 (argc occupies wasm 0) via mb._slotRemap, honored on read AND on
;; let/loop/recur local-set. A self-call to a sibling arity ((vs-get coll k nil)
;; from the 2-arity) redispatches to $entry with a prepended argc
;; (w5-emit-self-call's multi arm). The imports follow the uni frame's layout (its
;; base 21, then the mc/r1/mcN/pc, nil/bool and param-call blocks); only the $entry
;; signature (maxArity+1), the dispatch body, and the remap/self state differ.

;; max param count across the arities (the $entry value-param width).
(defn wmulti-max-arity [fn]
  (let [n (long (arity-count fn))]
    (loop [i 0 m 0]
      (if (< i n)
        (recur (inc i) (let [pc (long (param-count (arity-nth fn i)))] (if (> pc m) pc m)))
        m))))

;; max analyzer slot used by ANY arity (param slots + body let/loop local slots),
;; under the sentinel'd uni env so a let-bound call result types as an offset.
(defn wmulti-max-slot [fn]
  (let [n (long (arity-count fn))]
    (loop [i 0 m -1]
      (if (< i n)
        (let [arity (arity-nth fn i)
              pc    (long (param-count arity))
              ;; -vempty / -vcount / -vnth, not [] / count / nth: w5-collect-pairs's let arm hands its accumulator back
              ;; through -vnth, i.e. as an INT32 box around the handle; their frame reads see through the box, core's
              ;; `count` does not.
              pairs (vs.jit-wasm/w5-collect-pairs (ir-body arity) (vs.jit-wasm/-wuni-param-env-compute arity) (vs.jit-wasm/-vempty))
              am    (loop [j 0 mm (- pc 1)]
                      (if (< j (vs.jit-wasm/-vcount pairs))
                        (recur (inc j) (let [s (long (vs.jit-wasm/-vnth (vs.jit-wasm/-vnth pairs j) 0))] (if (> s mm) s mm)))
                        mm))]
          (recur (inc i) (if (> am m) am m)))
        m))))

;; declared (non-param) locals: wasm (maxArity+1)..(maxSlot+1), TYPED.
;; The maxArity+1 function params (argc + maxArity values) occupy wasm 0..maxArity;
;; any analyzer slot s with s+1 > maxArity (a body let/loop local) gets a declared
;; local here. A lower-arity body local whose s+1 ≤ maxArity reuses a param local
;; (mutually-exclusive dispatch arms, params all i32) → no extra declaration.
;;
;; Why TYPED: an all-i32 decl vector miscompiles any arity body with an f64 loop
;; var — the arm emit rides the SAME typed walk the uni frame uses (w5-loop-mts
;; types `(loop [i 0 …] … (recur (+ i 1) …))` f64, the init emits f64.convert) but
;; the local is DECLARED i32 → "local.set[0] expected type i32, found
;; f64.convert_i32_s". So: mirror wuni-local-bytes — collect [slot mt] pairs PER
;; ARITY under the SAME env the arm emit uses (wuni-param-env, demote-set
;; embedded), map each to its wasm valtype, and JOIN across arities. Within one
;; arity the demote fixpoint already guarantees a single valtype per slot, so the
;; join only rejects genuine CROSS-arity conflicts: a slot typed f64 in one arity
;; and i32-valtype in another, or an f64 local landing on a shared PARAM wasm
;; local — both gap (either would emit an invalid module).
(defn wmulti-vec-set [v i x]
  (loop [k 0 out []]
    (if (< k (count v))
      (recur (inc k) (conj out (if (= k i) x (nth v k))))
      out)))
(defn wmulti-local-bytes [f max-arity max-slot] (let [max-arity (long max-arity) max-slot (long max-slot)]
  (let [cnt (+ (- max-slot max-arity) 1)
        n   (long (arity-count f))
        ;; index k ↔ analyzer slot (max-arity + k) ↔ wasm local (max-arity + k + 1).
        ;; 0 = unseen (defaults i32 — the w5-pairs-get default, matching w4-body-
        ;; local-bytes' "stray gap in the range gets an unused i32").
        joined
        (loop [i 0 v (vs.jit-wasm/w5-vec-fill cnt 0)]
          (if (< i n)
            (let [arity (arity-nth f i)
                  pairs (vs.jit-wasm/w5-collect-pairs (ir-body arity) (vs.jit-wasm/-wuni-param-env-compute arity) (vs.jit-wasm/-vempty))]   ;; -vempty, not [] (see wmulti-max-slot)
              (recur (inc i)
                     (loop [j 0 vv v]
                       (if (< j (vs.jit-wasm/-vcount pairs))
                         (let [slot (long (vs.jit-wasm/-vnth (vs.jit-wasm/-vnth pairs j) 0))
                               vt   (vs.jit-wasm/w6-valtype (vs.jit-wasm/-vnth (vs.jit-wasm/-vnth pairs j) 1))]
                           (if (< slot max-arity)
                             ;; body local reusing a PARAM wasm local (slot+1 ≤ maxArity,
                             ;; always i32): an f64 there cannot redeclare the param → gap.
                             (if (= vt 0x7f) (recur (inc j) vv) (vs.jit-wasm/emit-gap))
                             (let [k   (- slot max-arity)
                                   cur (nth vv k)]
                               (if (or (= cur 0) (= cur vt))
                                 (recur (inc j) (wmulti-vec-set vv k vt))
                                 (vs.jit-wasm/emit-gap)))))         ;; cross-arity valtype conflict → gap
                         vv))))
            v))
        v0 (loop [i 0 v []]
             (if (< i cnt)
               (recur (inc i) (conj v (let [b (nth joined i)] (if (= b 0) 0x7f b))))
               v))]
    ;; The ONE f64 numbox scratch, appended LAST (wasm index maxSlot+2 —
    ;; params occupy 0..maxArity, declared locals (maxArity+1)..(maxSlot+1)).
    ;; Same reservation wuni-local-bytes makes; see w5-emit-box-num-runtime.
    ;; Then ONE i32 truthiness scratch (numbox+1 = maxSlot+3), mirroring
    ;; wuni-local-bytes — w5-emit-test's native truthiness decode.
    (conj (conj v0 0x7c) 0x7f))))

;; mb._slotRemap: analyzer slot s → wasm idx s+1 (argc at wasm 0), for 0..maxSlot.
(defn wmulti-set-remap [mb max-slot] (let [max-slot (long max-slot)]
  (vs.jit-wasm/mb-fn-begin mb)
  (loop [s 0] (when (<= s max-slot) (vs.jit-wasm/mb-set-remap mb s (+ s 1)) (recur (inc s))))))

;; argc dispatch: nested (if (i32.eq argc pc_i) <arity_i body> <else>); a trailing
;; unreachable traps an argc matching no arity.
;; AT MOST 7 FIXED PARAMS (2026-11-09): a compiler member past 7 params is re-framed
;; as six plus a rest and every call packs its trailing args through a by-name `cons`
;; (program_runtime.vs wide_def / va_call) — this member's record carried the `cons` /
;; `seq-rest` leaves for its own self-call; inside the builder that `cons` reaches
;; vs-seq → strict-equal? (the L-AGG defect, macros.vs -agg-extract-3's note; the gate
;; scripts/check-member-arity). So the six invariant frame args ride ONE vector
;; cx = [gvfi curfi eqfi hfi k scb] — a vector literal built once by wmulti-module-for,
;; read by index with `nth`, this file's own idiom (wmulti-vec-set, wmulti-local-bytes;
;; compiler-members.md: a vector literal and `nth` are member-safe) — and the self-call
;; passes it through. Body otherwise unchanged.
(defn wmulti-emit-arm [mb fn i n cx] (let [i (long i) n (long n)]
  (if (< i n)
    (let [arity (arity-nth fn i)
          pc    (param-count arity)
          gvfi  (nth cx 0)
          curfi (nth cx 1)
          eqfi  (nth cx 2)
          hfi   (nth cx 3)
          k     (nth cx 4)
          scb   (nth cx 5)]
      (vs.jit.wasm-builder/local-get mb 0)                  ;; argc
      (vs.jit.wasm-builder/i32-const mb pc)
      (vs.jit.wasm-builder/i32-eq mb)
      (vs.jit.wasm-builder/if-result-i32 mb)
      ;; gvfi/curfi/eqfi ride each arity env too (each env wrapper is the identity
      ;; at -1, which the standalone wmulti frame passes). L24 THE SCOPE PER FORM: the arity's body opens its scope and
      ;; closes it with its value, as a fixed-arity frame's fn body (the frame's scope block at scb, K handles)
      (let [env0 (vs.jit-wasm/wext-sc-env (vs.jit-wasm/w5-eq-arm-env (vs.jit-wasm/w5-cursor-env (vs.jit-wasm/w5-getvar-env (vs.jit-wasm/-wuni-param-env-compute arity) gvfi) curfi) eqfi) hfi k scb)
            sc   (and (vs.jit-wasm/w5-sc-room? mb env0) (not (vs.jit-wasm/w5-sc-pure? (ir-body arity) env0)))
            env  (vs.jit-wasm/w5-fn-sc-env-for mb env0 sc false (vs.jit-wasm/-vempty) (vs.jit-wasm/-vempty) (ir-body arity))]
        (when sc (vs.jit-wasm/w5-emit-sc-open-for mb env0 (vs.jit-wasm/w5-sc-base mb env0) (ir-body arity)))
        (vs.jit-wasm/w5-emit-as mb (ir-body arity) env (vs.jit-wasm/w6-mt-host))
        (when sc (vs.jit-wasm/w5-emit-sc-close-all mb env 1 0 (vs.jit-wasm/w6-mt-host))))
      (vs.jit.wasm-builder/wasm-buffer-else mb)
      (wmulti-emit-arm mb fn (inc i) n cx)
      (vs.jit.wasm-builder/wasm-buffer-end mb)
      :ok)
    (vs.jit.wasm-builder/wasm-buffer-byte mb 0x00))))                 ;; unreachable — argc matched no arity

;; OR a conditional-import check across every ARITY BODY. The has-* walkers walk
;; (vs.jit-wasm/irf-body node); for the MULTI node that body is the bare arities VECTOR,
;; where the walk stops at once (false for every arity). Each arity, by contrast,
;; IS an IRFn whose "body" is a real node, so the per-arity walk sees the nil/bool
;; literals + .map/reduce closures. idx: 0=nilbool 1=mapcap 2=reduce 3=mcn
;; 4=predcall, else the param-call check.
(defn wmulti-cond [fn idx]
  (let [n (long (arity-count fn))]
    (loop [i 0]
      (if (< i n)
        (let [a   (arity-nth fn i)
              hit (cond (= idx 0) (body-has-nilbool? a)
                        (= idx 1) (body-has-mapcap? a)
                        (= idx 2) (body-has-reduce? a)
                        (= idx 3) (body-has-mcn? a)
                        (= idx 4) (body-has-predcall? a)
                        :else     (vs.jit-wasm/body-has-paramcall a))]   ;; idx 5: higher-order (f acc x)
          (if hit true (recur (inc i))))
        false))))

(defn wmulti-module-for [mb fn]
  (if (not (ir-params-nil? fn))
    (vs.jit-wasm/emit-gap)                                ;; fixed-arity → gap (the fixed-arity frames serve it)
    (let [maxa    (long (wmulti-max-arity fn))
          maxslot (wmulti-max-slot fn)
          tidx    (long (wuni-arity-typeidx (+ maxa 1)))           ;; $entry : (i32^(maxArity+1))→i32 (argc + maxArity)
          mc?   (wmulti-cond fn 1)
          r1?   (wmulti-cond fn 2)
          mcN?  (wmulti-cond fn 3)
          pc?   (wmulti-cond fn 4)
          nb?   (wmulti-cond fn 0)
          wc?   (wmulti-cond fn 5)                          ;; body has a higher-order param-call (f acc x) → import u.W0..u.W3
          ncond (+ (if mc? 1 0) (if r1? 1 0) (if mcN? 1 0) (if pc? 1 0))
          wcbase  (+ 21 ncond (if nb? 2 0))                 ;; u.W0 funcidx (after r.bn/r.bb)
          hfi     (+ 21 ncond (if nb? 2 0) (if wc? 4 0))   ;; r.hs funcidx (after the conditional u.* + r.bn/r.bb + u.W0..3), r.ls .. r.cy = hfi + 1 .. 5
          entryfi (+ hfi (frame-hold-legs true))   ;; $entry funcidx (after those + the six scoped hold legs, L24)
          ;; L24: K = the deepest scope need over the arities + the arity body's scope + the frame-store arm's two
          sck     (loop [i 0 m 0] (if (< i (arity-count fn)) (recur (inc i) (let [q (long (vs.jit-wasm/w5-sc-need (ir-body (arity-nth fn i))))] (if (> q m) q m))) (+ m 3)))]
      (if (< tidx 0)
        (vs.jit-wasm/emit-gap)                            ;; maxArity+1 > 7 → gap
        (do
          (vs.jit-wasm/mark-host-abi mb)            ;; interop/new arms
          (vs.jit-wasm/uni-mark mb)                     ;; generic-call arm + string/kw intern
          (when nb? (do (vs.jit-wasm/mark-boolbox mb)
                        (vs.jit-wasm/mark-boxfi mb (+ 21 ncond) (+ 22 ncond))))
          ;; multi-arity dispatch state: argc-prepend self-calls + slot→slot+1 remap.
          (wmulti-set-remap mb maxslot)
          (vs.jit.runtime-abi/mb-set-multi mb maxa)
          (vs.jit-wasm/mark-self-funcidx mb entryfi)
          (vs.jit.wasm-builder/header mb)
          (wuni-type-section mb false)
          (let [ipos (vs.jit.wasm-builder/wuni-import-section-begin mb (+ 22 (frame-hold-legs true) ncond (if nb? 2 0) (if wc? 4 0)))]
            (vs.jit.wasm-builder/import-mem  mb (ra-env) (ra-memory) 1 32768)
            (vs.jit.wasm-builder/import-func mb (ra-r) (ra-bi) 1)   ;; 0 box_i32     [host-interop 0-8]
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
            (import-hold-legs mb true)                                ;; [hfi] r.hs r.ls r.so r.sc r.ss r.cy (L24)
            (vs.jit.wasm-builder/wuni-import-section-end mb ipos))
          (vs.jit.wasm-builder/func-section-many mb [tidx])      ;; $entry : (i32^(maxArity+1))→i32
          (vs.jit.wasm-builder/export-func-at mb entryfi)
          ;; numbox f64 scratch = wasm maxSlot+2 (the local wmulti-local-bytes appends LAST)
          (vs.jit-wasm/mark-numbox-scratch mb (+ maxslot 2))
          ;; L24: the scope block [f64 park, i32, i64 park, K handles] after the numbox pair (wasm maxSlot+4)
          (let [positions (vs.jit-wasm/wuni-code-begin mb (vs.jit-wasm/wext-sc-local-bytes (wmulti-local-bytes fn maxa maxslot) sck))]
            (wmulti-emit-arm mb fn 0 (arity-count fn) [-1 -1 -1 hfi sck (+ maxslot 4)])   ;; cx = [gvfi curfi eqfi hfi k scb]: standalone frame — no getvar/cursor/eq import
            (vs.jit-wasm/wuni-code-end mb positions))
          :emitted)))))

;; ── wretclo-module-for — a fn that RETURNS a first-class closure VALUE ────────
;; (defn vs-constantly [x] (fn [& a] x)) — the BODY is a value-position IRFn (the
;; returned closure) over ONE captured outer param. The frame is a 2-func
;; import-free module: $clo = the closure BODY over that capture (local 0, dense
;; host env), $entry = returns the captured outer param. A caller applies the
;; closure by invoking the exported $clo over $entry's result. Admitted: exactly
;; one capture, an outer param (< oarity), oarity 1–4, dense params; other closure
;; bodies take the uni frame (see def-module-for).
(defn wretclo-module-for [mb fn]
  (let [inner (ir-body fn)]
    (if (not (= (vs.jit-wasm/ir-type-key inner) 0x4e464e20))
      (vs.jit-wasm/emit-gap)                          ;; body not a returned closure → other frames
      (let [capc   (vs.jit-wasm/closed-count inner)
            oarity (param-count fn)]
        ;; SINGLE-capture closures over an outer param (vs-constantly): $entry returns
        ;; the lone captured value directly and $clo is the closure body over that one
        ;; capture. Import-FREE (a capture-return body needs no slab op).
        (if (or (not (= capc 1)) (= oarity 0) (> oarity 4)
                (>= (vs.jit-wasm/closed-at inner 0) oarity)
                (not (vs.jit-wasm/w4-params-dense? fn)))
          (vs.jit-wasm/emit-gap)                       ;; multi-capture / non-param capture / non-dense → gap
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

;; ── the six body recognizers behind the conditional-import decisions of the wext,
;; uni and multi-arity frames, and def-module-for's routing; each walks the fn's
;; body with its vs.jit-wasm walker.
(defn body-has-arrmap? [f] (vs.jit-wasm/-body-has-arrmap-slab f))
(defn body-has-mcn? [f] (vs.jit-wasm/-body-has-mcn-slab f))
(defn body-has-predcall? [f] (vs.jit-wasm/-body-has-predcall-slab f))
(defn body-has-reduce? [f] (vs.jit-wasm/-body-has-reduce-slab f))
(defn body-has-mapcap? [f] (vs.jit-wasm/-body-has-mapcap-slab f))
(defn body-has-nilbool? [f] (vs.jit-wasm/-body-has-nilbool-slab f))
