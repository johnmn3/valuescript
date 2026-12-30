(ns vs.wasm.backend
  "vs.wasm.backend — the IR → wasm-DSL backend (VS-DSL phase 4): the compiler's IR, framed and lowered into the VS DSL
   (a `(wasm/module …)` form vs.wasm.transpile/vs-to-wat consumes) instead of written as wasm bytes into a 'WBUF' record.

   WHAT IT REPLACES. The emitter's UNI frame (its byte emitter, vs.jit.runtime-abi/wuni-module-for-bytes, and the value
   walk under it, vs.jit-wasm/w5-emit-typed and its call arms) — the frame the link path tries first for every root
   (boot.wat $e4_emit) and the only one whose value emitter mints a closure (u.mkclo / u.C<k>). The UNI frame,
   vs.jit.runtime-abi/wuni-module-for, frames through this backend; VS_UNI_FRAME=bytes in a compile's environment keeps
   the byte emitter (the A/B). The walk, the node emitters and
   the framer are rewritten here to build DSL forms; the ANALYSIS is not: every predicate, machine-type read, env
   builder, slot map and frame-layout computation is the emitter's own defn, called by name (jw/ jit_wasm.vs,
   ra/ jit/runtime_abi.vs), never re-implemented — vs/scripts/check-dsl-backend-reuse holds that line by grep.

   THE CONTRACT. `(uni-module irfn)` takes the IRFn the UNI frame is handed and answers the frame's module as a DSL
   form, or calls `gap!` where the current frame would gap OR where an arm is not yet ported here (each such arm gaps
   by name: `(gap! \"w5-emit-call-pred#12\")` is arm 12 of that defn). A framed module is the current frame's module in
   another surface: the same imports (module, name, type) in the same order, the same locals, and the same instruction
   sequence — toolchain/dsl-backend (the parity driver) assembles both and compares them after canonicalization (type
   indices resolved to signatures; byte encodings — LEB widths, local grouping, the unused types of the frame's fixed
   type section — are not compared), and vs.wasm.encode writes the form as the frame's bytes.

   A MEMBER. The backend runs inside the builder — the UNI frame (vs.jit.runtime-abi/wuni-module-for) frames through it
   — so it is written in what a compiler member runs (vs/docs/compiler-members.md): no try, no ex-info, no sequence
   function; forms are built by vs.compiler-utils. A gap therefore never returns: `gap!` under gap-mode 0 (the
   builder's, the default) is the frame's own gap, vs.jit-wasm/emit-gap — the trip boot.wat $e4_emit catches, so the
   root falls to the frames after UNI exactly as when the byte emitter gaps; a program that frames roots for itself
   (the parity driver, the suite) sets gap-mode 1 and catches the thrown {:dsl-gap why}, which gap? and gap-why read.

   CLOSURES ride u.mkclo into the existing bake-link contract: a value-position IRFn lowers to its cid leaf, its
   captures, and a call of the frame's u.C<capc> import (`mkclo-fi` + capc), exactly the legs THE LINK and the bake
   resolve today.

   REPRESENTATION. Each emitter answers the pair (form mt) — cu/pair, read by cu/pair-form / cu/pair-mt: the DSL form
   of the value and the machine type the current emitter reports for it (0x7f i32 · 0x7c f64 · jw/w6-mt-host a slab
   offset · jw/w6-mt-host-f64 a float box). A form is a list form built through the form accumulator (cu/dsl-list0 …
   cu/dsl-list6, cu/dsl-list*; vs.form-runtime/isList, not `list?`, is true of it), and so is every sequence the
   backend builds — a pair, an argument list, the import rows, cx — each read with cu/form-nth / cu/form-count; a
   vector the DSL spells (a parameter list, a let's declarations, set-all!'s locals, an import's params) is a vector
   form (cu/vec-form, cu/acc-vec). In a member a vector costs ~2 KB of slab an element and a map literal ~13 KB where
   a list form costs ~15 B an element (vs.compiler-utils, MEASURED), and a compile frees nothing. A wasm local is
   named `l<index>` (params l0..l<arity-1>, then the frame's declared locals in order); an import is called by its
   `mod/name` symbol; the frame's state the analysis reads (uni-flag, host-abi, the conditional imports' funcidx bases,
   the scratch locals) is set on a 'WBUF' record by the frame's own mark-* defns, exactly as the current framer sets
   it, and no byte is ever written into it."
  (:require [vs.ir]
            [vs.compiler-utils :as cu]
            [vs.jit-wasm :as jw]
            [vs.jit.runtime-abi :as ra]
            [vs.jit.wasm-builder :as wb]))

;; ══ REGION gaps ══════════════════════════════════════════════════════════════════════════════════════════════════

;; gap-mode: 0 the builder's (a gap is the frame's own, vs.jit-wasm/emit-gap) · 1 a program framing for itself (a gap
;; is a thrown {:dsl-gap why}; a throw in a typed operand is a dsl-surface gap: vs-to-wat cannot spell it) · 2 the same,
;; but the throw in a typed operand is framed as the frame frames it (unreachable, then the coercion) — the form
;; vs.wasm.encode writes and the parity driver reads in the ENCODE column (and gap-mode 0 frames). A literal atom,
;; installed in the builder by bake.vs def-literal-forms; a program that frames for itself sets it with reset! before it
;; frames — linked over a builder that carries the backend, the reset! reaches the member's atom (MEASURED: the parity
;; driver's G lines with the backend as a member, toolchain/member-check).
;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare
  d-emit-as-boxed d-emit-rung d-emit-call-pred d-emit-call-node d-emit-call-node-idx d-emit-call-meta
  d-emit-call-w6k d-emit-call-cursor d-emit-call-str d-emit-call-arith d-emit-call-eq d-emit-call-tail)
;; rt-pos-link is the template-ground row prog:vs.wasm.backend/rt-pos-link (program_runtime.vs, the source-location
;; table): spelled `vs.wasm.backend/rt-pos-link` where it is called, with no declare (type-system unit N, Q2).

(def gap-mode (atom 0))

;; VS_UNI_FRAME=why: the backend frames as by default, and each gap! prints `UNI-GAP <why>` on stdout before its trip.
;; The link's frame bundle keeps only the LAST frame's trip, so a defn the UNI frame gaps on and wext frames reads as
;; framed. MEASURED (L20, unit 3's gen-2): a memory arm in a rung loop's recur feed links 857 B under this frame and
;; 1,588 B under VS_UNI_FRAME=bytes, and neither the link nor dsl-backend-parity's driver (which frames the loop
;; without its recur feeds) names why.
;; What it found (unit 6, with vs.wasm.encode refuse! and runtime_abi wuni-module-for printing too): no line at all —
;; the gap was a retired primitive's throw stub, which raises the same tag (d-mmap-vals-raw says which). A trip with no
;; UNI-GAP line between `UNI-TRACE frame` and `framed` is that kind: call the members from a program to name it.
;; The mode is runtime_abi's one read of VS_UNI_FRAME (ra/uni-frame-env-mode: 3 = why).
(defn gap-why? [] (= (ra/uni-frame-env-mode) 3))

(defn gap!
  "a gap: the node is one this backend does not frame (the current frame gaps on it, or the arm is not ported yet) —
   under gap-mode 0 the UNI frame's own gap (vs.jit-wasm/emit-gap: it does not return), else a thrown {:dsl-gap why}"
  [why]
  (if (= (deref gap-mode) 0)
    (do (when (gap-why?) (println "UNI-GAP" why))
        (jw/emit-gap))
    (throw {:dsl-gap why})))

(defn gap? "r is a gap a program caught (gap-mode 1 or 2)" [r] (and (map? r) (contains? r :dsl-gap)))
(defn gap-why [r] (get r :dsl-gap))

;; ══ REGION frame state ═══════════════════════════════════════════════════════════════════════════════════════════
;; cx, a list form (cx-mb cx-self cx-imp): the 'WBUF' record carrying the frame state the analysis reads · the $entry
;; funcidx · the callee symbols by funcidx (a list form). Not a map: a member's keyword lookup costs ~260 B of slab, a
;; form-nth nothing (vs.compiler-utils, MEASURED), and the arms read cx at every node

(defn cx-mb "the frame's 'WBUF' record" [cx] (cu/form-nth cx 0))
(defn cx-self "the frame's $entry funcidx" [cx] (cu/form-nth cx 1))
(defn cx-imp "the frame's callee symbols, by funcidx" [cx] (cu/form-nth cx 2))

(defn lsym "the DSL name of wasm local index i" [i] (vs.reader-host/sym (str "l" i) nil))

(defn vt-kw "a valtype byte as the DSL's type keyword" [b]
  (cond (= b 0x7f) :i32 (= b 0x7c) :f64 (= b 0x7e) :i64 (= b 0x7d) :f32 :else (gap! (str "valtype " b))))

(defn callee "the DSL callee of funcidx fi: an import's mod/name symbol, or the frame's own fn" [cx fi]
  (if (= fi (cx-self cx))
    'entry
    (let [imp (cx-imp cx)]
      (if (and (>= fi 0) (< fi (cu/form-count imp))) (cu/form-nth imp fi) (gap! (str "funcidx " fi " is not an import of the frame"))))))

(defn call-fi "a call of funcidx fi over the arg forms (a list form)" [cx fi args]
  (cu/dsl-list* (callee cx fi) args))

;; The two host value types, jit_wasm.vs w6-mt-host / w6-mt-host-f64, written as literals so the namespace can run inside
;; the builder as well as in a program: a compiler namespace's top-level def exists in the builder only when its value
;; is a literal (bake.vs def-literal-forms installs it), and a def whose value is a call is never made there. So every
;; def here is a literal, and a table or a computed constant is a defn (uni-type, slab-end). The byte emitter calls
;; jw/w6-mt-host, so a drift between the two reads DIFFERS in toolchain/dsl-backend-parity.
(def host-type 0xF0)
(def host-type-f64 0xF1)

;; ══ REGION the frame (wuni-module-for) ═══════════════════════════════════════════════════════════════════════════

(defn- uni-type
  "the frame's fixed type section (ra/wuni-functypes, and the wide variant's 9/10): typeidx -> (params ret), params a
   vector form — 0 [], 1 [i32], 2 [f64], t >= 3 t-1 i32s, each -> i32. A defn, not a def of the table: the builder keeps
   literal defs only (host-type, above)"
  [t]
  (cu/dsl-list2 (cu/vec-form (cond (= t 0) (cu/dsl-list0) (= t 1) (cu/dsl-list1 :i32) (= t 2) (cu/dsl-list1 :f64)
                                   :else (cu/form-repeat (- t 1) :i32)))
                :i32))

(defn- imp+ "the import row (mod name typeidx) pushed onto the accumulator a -> a" [a m n t] (cu/acc+ a (cu/dsl-list3 m n t)))

(defn- base-imports
  "the frame's 21 fixed imports, funcidx 0-20, on a fresh accumulator"
  []
  (-> (cu/acc) (imp+ "r" "bi" 1) (imp+ "r" "bf" 2) (imp+ "h" "c0" 3) (imp+ "h" "c1" 4) (imp+ "h" "c2" 5) (imp+ "h" "g" 3)
      (imp+ "h" "n0" 1) (imp+ "h" "n1" 3) (imp+ "h" "n2" 4) (imp+ "u" "d0" 1) (imp+ "u" "d1" 3) (imp+ "u" "d2" 4)
      (imp+ "u" "d3" 5) (imp+ "u" "d4" 6) (imp+ "u" "tr" 1) (imp+ "u" "d5" 7) (imp+ "u" "d6" 8) (imp+ "k" "vc" 0)
      (imp+ "k" "vj" 3) (imp+ "u" "m1" 3) (imp+ "u" "mp" 4)))

(declare d-emit-as d-emit-tail d-guarded-body d-guarded-parts d-guarded-if d-typed-raw d-sc-wrap d-sc-open d-sc-close-all d-cx-keep-ps d-door-x d-emit-typed-self-call)

(defn- loop-form
  "w5-loop-open … end over a tail-walked body: `(wasm/loop L :- T body)` — the emitter writes `loop (result T)` for
   every loop (T = (w6-valtype rmt)), so the result type is written out, whether or not the body falls through"
  [lbl rmt body]
  (cu/dsl-list5 'wasm/loop lbl :- (vt-kw (jw/w6-valtype rmt)) body))

;; program-runtime's `prog:__vs-session-exec?` (ses_open's flag), bare with no declare: THE LINK binds the call by
;; its `__vs` tail (boot.vs §5.3 $st_resolve's override name)
(defn- invoke-sym "the module-local name of invoke.d<k>" [k]
  (cond (= k 0) 'invoke-d0 (= k 1) 'invoke-d1 (= k 2) 'invoke-d2 :else 'invoke-d3))
(defn- invoke-export
  "the export map of the closure-ABI entry invoke.d<k> (a literal each: a map costs a member kilobytes)"
  [k]
  (cond (= k 0) {:export "invoke.d0" :return :i32}
        (= k 1) {:export "invoke.d1" :return :i32}
        (= k 2) {:export "invoke.d2" :return :i32}
        :else {:export "invoke.d3" :return :i32}))

(declare int-form)
(defn- packed-arg
  "argument j of a PACKED call, `(wasm/i32-load l0 :offset 24+4j)`: the 'pak ' block in invoke.d1's a0 holds the args RAW
   from +24 (program_runtime.vs pak_new; boot.vs $lk_rowfill's packed entry reads a row's the same way)"
  [j]
  (cu/acc-list (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc) 'wasm/i32-load) (lsym 0)) :offset) (+ 24 (* 4 j)))))
(defn- packed-body
  "invoke.d1's body for a fn of four to eight params (vs.wasm.encode/invoke-packed-body! writes these bytes, and says who
   calls it): the CLO block b's capture count (+16) arity - 1 — THE SESSION'S CLOSURE called with one argument
   (EVE-IN-LANDING-PLAN D6) — calls $entry with its captures (+24 + 4i), then a0; else a0 a pack of exactly arity args
   (model-migration D0-32: program-runtime $calln's 'pak ' block, typekey @+0, count @+16, applied through clo-invoke1 —
   boot.vs $lk_rowfill's packed entry, register #59) calls $entry with them; anything else is an arity the fn has not
   (`unreachable`, as the other entries)"
  [arity]
  (let [stamp (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load (lsym 0)) (int-form 543908208))   ;; 'pak ', spelled as int-form spells an aligned constant
        cnt (cu/dsl-list3 'wasm/= (cu/acc-list (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc) 'wasm/i32-load) (lsym 0)) :offset) 16))
                          arity)
        call (loop [j 0 a (cu/acc+ (cu/acc) 'entry)] (if (< j arity) (recur (inc j) (cu/acc+ a (packed-arg j))) a))
        packed (cu/acc-list (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc) 'wasm/if) (cu/dsl-list3 'wasm/bit-and stamp cnt)) (cu/acc-list call))
                                     (cu/dsl-list1 'wasm/unreachable)))
        caps (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load 'b :offset 16) (- arity 1))
        ccall (loop [i 0 a (cu/acc+ (cu/acc) 'entry)]
                (if (< i (- arity 1))
                  (recur (inc i) (cu/acc+ a (cu/dsl-list4 'wasm/i32-load 'b :offset (+ 24 (* 4 i)))))
                  (cu/acc+ a (lsym 0))))]
    (cu/acc-list (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc) 'wasm/if) caps) (cu/acc-list ccall)) packed))))
(defn invoke-defns
  "THE ROW'S ENTRIES (model-migration U2.3 (2); dynamic-link-abi.md §4.1, §10a): under THE SESSION's exec
   (`__vs-session-exec?`, program-runtime: ses_open's flag, the dev image's compile) a fn def's module of arity <= 8 also
   exports the closure ABI's invoke.d0-d3 — `invoke.d<k>(cid, blk, a0 … ak-1) -> i32` — so the loader can give the record
   a row and its def's fn value (cid = the row) publishes through the Var: at arity <= 3 invoke.d<arity> calls $entry with
   the args; at 4 … 8 invoke.d1 is the PACKED entry (packed-body, D0-32: the row the image's own 4-8-param fns use);
   the other entries trap (`unreachable`: an arity the fn has not; the arity error is the program runtime's, not this
   module's). Outside the session no module changes, so the records tree's bytes never move. Each entry's form is built
   by two-argument pushes. m: the module's accumulator -> m
   THE SESSION'S CLOSURES (Act 3 U2.4 Lane E, 2026-10-31; at every arity <= 8 since EVE-IN-LANDING-PLAN D6 — past 3 the
   entries were `unreachable` and a closure of two captures and two params trapped the image; invoke.d1 at 4 … 8 serves
   the closure of arity - 1 captures and the packed call, packed-body): invoke.d<k> for every k <= arity serves a CLO
   block holding c = arity - k captures — a fn def's own value (the loader's clo0(R), no capture) at k = arity, and a
   LIFTED closure (program-runtime clolift: its captures prepended to its params) at its argc, minted with its row by
   d-emit-mkclo below. The block's capture count (+16) is checked against c (`unreachable` when it differs: an arity
   error, never a capture read as an argument), then its captures (+24 + 4i, the 'clo ' block of closures.vs) are passed
   first, then the k args. This is what THE LINK's chain arm does for a program closure (boot.vs THE LINK: PROGRAM
   CLOSURES, `call member(caps…, args…)`): a row's entries are its chain. MEASURED before (probe a63ab7aa, m7 request
   17): `(let [y 2 f (fn [x] (* x y))] (f 5))`'s lifted closure (params y x) exported invoke.d1 `unreachable` and
   invoke.d2 `entry(a0 a1)`. The bytes are encode.vs invoke-bodies!'s and runtime_abi.vs invoke-bodies' (composed, Act 1
   combined-cut list: Lane E's capture entries at arity <= 3 and Lane F's packed invoke.d1 at 4 … 8, disjoint arities)"
  [m arity]
  (if (and (<= arity 8) (true? (__vs-session-exec?)))
    (loop [k 0 m m]
      (if (> k 3)
        m
        (let [ps (loop [i 0 v (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc) 'c) :-) :i32) 'b) :-) :i32)]
                   (if (< i k) (recur (inc i) (cu/acc+ (cu/acc+ (cu/acc+ v (lsym i)) :-) :i32)) v))
              c (- arity k)
              capc (cu/dsl-list4 'wasm/i32-load 'b :offset 16)
              body (cond (and (<= k arity) (not (and (= k 1) (> arity 3))))   ;; Lane E: the capture entries (THE SESSION'S CLOSURES), at every arity (D6)
                         (cu/dsl-list3 'wasm/do
                           (cu/dsl-list3 'wasm/when (if (= c 0) capc (cu/dsl-list3 'wasm/not= capc c)) (cu/dsl-list1 'wasm/unreachable))
                           (cu/dsl-list* 'entry
                             (cu/acc-list
                               (loop [i 0 a (cu/acc)]
                                 (if (< i c)
                                   (recur (inc i) (cu/acc+ a (cu/dsl-list4 'wasm/i32-load 'b :offset (+ 24 (* 4 i)))))
                                   (loop [j 0 a a] (if (< j k) (recur (inc j) (cu/acc+ a (lsym j))) a)))))))
                         (and (= k 1) (> arity 3)) (packed-body arity)   ;; Lane F: the PACKED invoke.d1 at 4 … 8 (D0-32)
                         :else (cu/dsl-list1 'wasm/unreachable))]
          (recur (inc k)
                 (cu/acc+ m (cu/acc-list (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc) 'wasm/defn) (invoke-sym k))
                                                                     (invoke-export k))
                                                           (cu/acc-vec ps))
                                                   body)))))))
    m))


(defn uni-module
  "the UNI frame's module for irfn (an IRFn) as a DSL form; a node the frame does not frame is a gap! (the namespace
   docstring: the frame's own gap in the builder, a thrown {:dsl-gap why} under gap-mode 1 or 2). The frame is
   wuni-module-for's own computation: its import layout (mod name typeidx) in funcidx order and the bases the arms read,
   every predicate its own (ra/ jw/), every base the same sum; the state it marks on a 'WBUF' record of its own, by the
   same mark-* defns in the same order, is what the analysis and the arms read — no byte is written there. The rows,
   the callee table and the module are list forms (vs.compiler-utils: a vector or a map costs a member kilobytes, and a
   compile frees nothing). The param is not `fn`: a local shadows the macro of its name (sim-fixes-2 F3, analyzer.vs
   local-head?), so each `(fn [r] …)` below called the IRFn"
  [irfn]
  (let [arity (jw/param-count irfn)
        tidx  (ra/wuni-entry-typeidx arity)
        mc?   (ra/body-has-mapcap? irfn)
        r1?   (ra/body-has-reduce? irfn)
        mcN?  (or (ra/body-has-mcn? irfn) (ra/body-has-arrmap? irfn))
        pc?   (ra/body-has-predcall? irfn)
        nb?   (ra/body-has-nilbool? irfn)
        wc?   (jw/body-has-paramcall irfn)
        cl?   (jw/w5-body-has-valuefn irfn)
        ncond (+ (if mc? 1 0) (if r1? 1 0) (if mcN? 1 0) (if pc? 1 0))
        wcbase (+ 21 ncond (if nb? 2 0))
        clbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0))
        sym?  (jw/body-has-symslice irfn)
        symbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0))
        ac?   (jw/body-has-anode-ctor irfn)
        acbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0))
        om?   (jw/body-has-objmodel-arm irfn)
        ombase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0))
        cn?   (jw/body-has-corename irfn)
        cnbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0))
        sf?   (jw/body-has-formread irfn)
        sfbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0))
        un?   (jw/body-has-unintern irfn)
        unbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0))
        fncbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0))
        strop? (jw/body-has-strop irfn)
        strbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0) (if ac? 4 0))
        rdc? (jw/body-has-reader-ctor irfn)
        rdcbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0) (if ac? 4 0) (if strop? 7 0))
        cur? (jw/w5-body-has-cursor irfn)
        curbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0) (if ac? 4 0) (if strop? 7 0) (if rdc? 3 0))
        eq? (jw/w5-body-has-eqarm irfn)
        eqbase (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0) (if ac? 4 0) (if strop? 7 0) (if rdc? 3 0) (if cur? 2 0))
        w7? (jw/body-has-call78 irfn)
        w7base (+ 21 ncond (if nb? 2 0) (if wc? 4 0) (if cl? 5 0) (if sym? 4 0) (if ac? 6 0) (if om? 9 0) (if cn? 2 0) (if sf? 1 0) (if un? 1 0) (if ac? 4 0) (if strop? 7 0) (if rdc? 3 0) (if cur? 2 0) (if eq? 1 0))
        ;; h.V (getvar) — a body's value-position symbols, and under THE SESSION's exec its closure mints too (d-emit-mkclo:
        ;; a lifted closure's row is read through its Var), so the import is in the frame whenever a mint needs it
        gv? (or (jw/w5-body-has-valsym irfn) (and cl? (true? (__vs-session-exec?))))
        gvbase (+ w7base (if w7? 2 0))
        hfi (+ gvbase (if gv? 1 0))   ;; r.h (the binding-site hold, jit_wasm.vs THE BINDING-SITE HOLDS); r.l = hfi + 1; then the three scope legs (L24)
        ;; THE INSTANCES (U2 step 4): the def's typed signatures; THE TYPED CALLS (U2 step 5a): those its body calls typed that
        ;; fit the one-byte type section (ra/uni-typed-calls), imported after r.cy at hfi + 6 + k, so $entry is after them
        ts (jw/w5-typed-def-sigs irfn)
        cs (ra/uni-typed-calls irfn (or w7? (> arity 7)) ts)
        self (+ (+ hfi 6) (count cs))]   ;; after the holds, the four scope legs (L24 K7: r.cy) and the typed calls
    (when (not (and (>= tidx 0) (jw/w4-params-dense? irfn)))
      (gap! "wuni-module-for: arity past 9 or non-dense params (a frame the UNI frame never takes)"))
    (let [mb (wb/wasm-buf-new)]
      (jw/mark-host-abi mb)
      (jw/uni-mark mb)
      (when nb? (jw/mark-boolbox mb) (jw/mark-boxfi mb (+ 21 ncond) (+ 22 ncond)))
      (jw/mark-self-funcidx mb self)
      (when r1? (ra/mark-r1-fi mb (+ 21 (if mc? 1 0))))
      (when mcN? (ra/mark-mcn-fi mb (+ 21 (if mc? 1 0) (if r1? 1 0))))
      (when pc? (ra/mark-pc-fi mb (+ 21 (if mc? 1 0) (if r1? 1 0) (if mcN? 1 0))))
      (when wc? (ra/mark-wcall-fi mb wcbase))
      (when cl? (ra/mark-mkclo-fi mb clbase))
      (when sym? (ra/mark-symslice-fi mb symbase))
      (when ac? (ra/mark-anode-ctor-fi mb acbase))
      (when om? (ra/mark-objmodel-arm-fi mb ombase))
      (when cn? (ra/mark-corename-fi mb cnbase))
      (when sf? (ra/mark-slabform-fi mb sfbase))
      (when un? (ra/mark-unintern-fi mb unbase))
      (when ac? (ra/mark-fn-ctor-fi mb fncbase))
      (when strop? (ra/mark-str-fi mb strbase))
      (when rdc? (ra/mark-reader-ctor-fi mb rdcbase))
      (jw/wuni-mark-scan-base mb irfn)
      (jw/wuni-mark-numbox-scratch mb irfn)
      (jw/mark-refslot-nilnorm mb true)
      (jw/w5-typed-calls-set! mb (+ hfi 6) cs (jw/w5-typed-caller irfn))   ;; the frame table jw/w5-typed-site reads, cleared after the raws
      (let [a (base-imports)
            a (if mc? (imp+ a "u" "mc" 4) a)
            a (if r1? (imp+ a "u" "r1" 5) a)
            a (if mcN? (imp+ a "u" "mn" 5) a)
            a (if pc? (imp+ a "u" "pc" 5) a)
            a (if nb? (-> a (imp+ "r" "bn" 1) (imp+ "r" "bb" 1)) a)
            a (if wc? (-> a (imp+ "u" "W0" 1) (imp+ "u" "W1" 3) (imp+ "u" "W2" 4) (imp+ "u" "W3" 5)) a)
            a (if cl? (-> a (imp+ "u" "C0" 1) (imp+ "u" "C1" 3) (imp+ "u" "C2" 4) (imp+ "u" "C3" 5) (imp+ "u" "C4" 6)) a)
            a (if sym? (-> a (imp+ "r" "sn" 1) (imp+ "r" "sx" 1) (imp+ "r" "kn" 1) (imp+ "r" "kx" 1)) a)
            a (if ac? (-> a (imp+ "k" "ac1" 3) (imp+ "k" "ac2" 4) (imp+ "k" "ac3" 5) (imp+ "k" "ac4" 6) (imp+ "k" "ac5" 7)
                          (imp+ "k" "amc" 1)) a)
            a (if om? (-> a (imp+ "r" "cp" 3) (imp+ "r" "g" 3) (imp+ "r" "t" 3) (imp+ "r" "c" 1) (imp+ "k" "tkn" 2)
                          (imp+ "k" "tks" 3) (imp+ "k" "tkb" 1) (imp+ "k" "tkz" 0) (imp+ "k" "tkr" 1)) a)
            a (if cn? (-> a (imp+ "r" "cn" 1) (imp+ "r" "ci" 1)) a)
            a (if sf? (imp+ a "r" "sf" 1) a)
            a (if un? (imp+ a "r" "un" 1) a)
            a (if ac? (-> a (imp+ "k" "fnn" 3) (imp+ "k" "fna" 5) (imp+ "k" "fnm" 4) (imp+ "k" "uz" 1)) a)
            a (if strop? (-> a (imp+ "r" "su" 4) (imp+ "r" "sw" 3) (imp+ "r" "mm" 1) (imp+ "r" "scf" 3) (imp+ "r" "ew" 3)
                             (imp+ "r" "ic" 3) (imp+ "r" "je" 1)) a)
            a (if rdc? (-> a (imp+ "k" "kw" 3) (imp+ "k" "ws" 3) (imp+ "k" "wd" 1)) a)
            a (if cur? (-> a (imp+ "r" "pb" 3) (imp+ "r" "ab" 1)) a)
            a (if eq? (imp+ a "r" "qe" 3) a)
            a (if w7? (-> a (imp+ "u" "d7" 9) (imp+ "u" "d8" 10)) a)
            a (if gv? (imp+ a "h" "V" 1) a)
            a (-> a (imp+ "r" "hs" 1) (imp+ "r" "ls" 3) (imp+ "r" "so" 0) (imp+ "r" "sc" 3) (imp+ "r" "ss" 4) (imp+ "r" "cy" 4))   ;; L24: the counted holds r.hs r.ls (K5), then r.so r.sc r.ss, r.cy (K7)
            imps (cu/acc-list a)
            isym (fn [r] (vs.reader-host/sym (cu/form-nth r 1) (cu/form-nth r 0)))     ;; an import's mod/name symbol
            cx (cu/dsl-list3 mb self (cu/form-map isym imps))
            env (jw/w5-rng-door-env irfn
                 (jw/w5-hold-env (jw/w5-wide-env (jw/w5-eq-arm-env (jw/w5-cursor-env (jw/w5-getvar-env (jw/wuni-param-env mb irfn)
                                                                                                    (if gv? gvbase -1))
                                                                                 (if cur? curbase -1))
                                                                (if eq? eqbase -1))
                                              (if w7? w7base -1))
                                hfi))
            lb (jw/wuni-local-bytes mb irfn)
            nl (count lb)
            ;; L24 THE SCOPE PER FORM: the fn body's scope opens before the body, its value is kept into the caller's open
            ;; scope as it closes; the fn-level loop's base depth is 1 (jit_wasm.vs; runtime_abi.vs wuni-module-for-bytes)
            env0 env
            sc (and (jw/w5-sc-room? mb env0) (not (jw/w5-sc-pure? (jw/ir-body irfn) env0)))
            ;; L24 K7: a fn-level recur carries its offset params in the body's scope, its iteration's scope above it
            rec? (jw/contains-recur irfn)
            pslots (jw/w4-param-slots arity)
            ps (if (and sc rec?) (jw/w5-fn-cx-positions env0 pslots) (jw/-vempty))
            cxf (and sc rec? (jw/w5-fn-cx? mb env0 (jw/-vcount ps)))
            env (jw/w5-fn-sc-env-for mb env0 sc cxf pslots ps (jw/ir-body irfn))   ;; THE LAZY MARK: d-sc-open below decides alike
            ;; THE INSTANCES (U2 step 4; ts above): THE RAW INSTANCE watches the rung body's walk for the
            ;; guarded longs' slots when a signature qualifies (jw/w5-typed-raw-slots-of), and reuses its parts (gp)
            rs (jw/w5-typed-raw-slots-of env ts)
            gp (if (and (not rec?) (jw/w5-guarded? env)) (d-guarded-parts cx irfn env rs) nil)
            body0 (cond
                    rec?
                    (let [lbl (cu/fresh-label "L")
                          tl (d-emit-tail cx (jw/ir-body irfn) env host-type lbl pslots)]
                      (loop-form lbl host-type (if cxf (cu/dsl-list3 'wasm/do (d-sc-open cx env0 (+ (jw/w5-sc-base mb env0) 1) (jw/ir-body irfn)) tl) tl)))
                    ;; THE PARAMETER EDGE (L12 C4-1b): a frame whose env carries a guard mask is the tag test over the rung body and the boxed body
                    (some? gp) (d-guarded-if env gp)
                    :else (cu/pair-form (d-emit-as cx (jw/ir-body irfn) env host-type)))
            ;; the scope wrapper (d-sc-wrap) of $entry's body, and below of each raw instance's (THE RAW INSTANCE). A call, not a
            ;; closure: a member's closure captures at most four values (d-mmap-vals-raw); a nine-capture one here was packed
            ;; through vs-vector, whose host leg is the declared INTRINSIC stub in the linked builder — MEASURED: every form's
            ;; stage 4 stopped `X 4 0 769 vs.core/conj-slab-arm` (a trap backtrace: uni-module -> DIRECT/shape-6 -> vs-vector)
            ;; d-sc-wrap's frame facts, one list (six operands at most: a seventh is packed through the rest ABI, whose
            ;; cons is a HOST stub in the linked builder — MEASURED, pair 6: X 4 0 769 vs.core/cons-cell)
            sk (cu/dsl-list3 env0 pslots (if cxf ps (jw/-vempty)))
            ibody (jw/ir-body irfn)
            body (if sc (d-sc-wrap cx ibody sk env body0 host-type) body0)
            ;; [l<arity+i> :- <type> 0 …] — the let's zero-initialized locals; [l<i> :- :i32 …] — the params: vector forms
            locals (cu/acc-vec (loop [i 0 v (cu/acc)]
                                 (if (< i nl) (recur (inc i) (cu/acc+ (cu/acc+ (cu/acc+ (cu/acc+ v (lsym (+ arity i))) :-) (vt-kw (nth lb i))) 0)) v)))
            params (cu/acc-vec (loop [i 0 v (cu/acc)]
                                 (if (< i arity) (recur (inc i) (cu/acc+ (cu/acc+ (cu/acc+ v (lsym i)) :-) :i32)) v)))
            ;; THE RAW INSTANCE: per signature its [body tag], or 0 for the boxing adapter
            ;; (d-typed-raw answers the unwrapped parts; the wrap and $entry's let are put on here, as a loop, not a closure)
            ;; THE INSTANCE'S SELF-CALL (jw/w5-typed-self): instance k is $entry's funcidx + the own entries before the
            ;; instances (1, or 5 with invoke-defns' four: write-uni-module!'s nown) + k
            ifi0 (+ self (if (and (<= arity 8) (true? (__vs-session-exec?))) 5 1))
            raws (loop [k 0 v []]
                   (if (< k (count ts))
                     (let [_ (jw/w5-typed-self-set! (cx-mb cx) (nth ts k) (+ ifi0 k))
                           r (d-typed-raw cx irfn env gp rs (nth ts k))
                           _ (jw/w5-typed-self-set! nil nil 0)
                           rb (if (nil? r) nil (if (nil? (nth r 0)) nil (if sc (d-sc-wrap cx ibody sk env (nth r 0) (jw/w6-mt-long)) (nth r 0))))
                           fb (if (nil? r) nil (if (some? rb) nil (if sc (d-sc-wrap cx ibody sk env (nth r 1) host-type) (nth r 1))))
                           x (cond (nil? r) 0
                                   (some? rb) [(if (> nl 0) (cu/dsl-list3 'wasm/let locals rb) rb) 0]
                                   :else [(if (> nl 0) (cu/dsl-list3 'wasm/let locals fb) fb) 1])]
                       (recur (inc k) (conj v x)))
                     v))
            _ (jw/w5-typed-calls-set! nil 0 [] nil)   ;; the body and the raws walked: no other frame reads the table
            n (cu/form-count imps)
            m (loop [i 0 m (cu/acc+ (cu/acc+ (cu/acc) 'wasm/module) (cu/dsl-list6 'wasm/import 'env/memory :memory 1 32768 :shared))]
                (if (< i n)
                  (let [r (cu/form-nth imps i) t (uni-type (cu/form-nth r 2))]
                    (recur (inc i) (cu/acc+ m (cu/dsl-list5 'wasm/import (isym r) (cu/form-nth t 0) :- (cu/form-nth t 1)))))
                  m))]
        ;; THE INSTANCES (U2 step 4 piece 2; runtime_abi.vs THE INSTANCES): the def's typed signatures as a trailing
        ;; `(wasm/typed sigs raws calls)` part, which vs.wasm.encode/write-uni-module! writes through the byte frame's own
        ;; writers (the functypes, functions, exports and bodies wuni-module-for-bytes writes), each instance's body THE RAW
        ;; INSTANCE's form where raws has one, else the boxing adapter; calls THE TYPED CALLS' signatures (U2 step 5a), their
        ;; imports and functypes after the instances'; none for a fn with neither
        (let [a (invoke-defns (cu/acc+ m (cu/dsl-list5 'wasm/defn 'entry {:export "$entry" :return :i32} params
                                                       (if (> nl 0) (cu/dsl-list3 'wasm/let locals body) body)))
                              arity)]
          (cu/acc-list (if (or (> (count ts) 0) (> (count cs) 0)) (cu/acc+ a (cu/dsl-list4 'wasm/typed ts raws cs)) a)))))))


;; ══ REGION constants ═════════════════════════════════════════════════════════════════════════════════════════════

(defn int-form
  "an i32 constant as wb/i32-const-int spells it: n in [65536, 2^31) with its low 3 bits clear is written
   (n|1) xor 1, so no aligned, slab-offset-shaped constant appears in a module's code (the leaf-like value split)"
  [n]
  (if (and (>= n 65536) (< n 2147483648) (= (bit-and n 7) 0)) (cu/dsl-list3 'wasm/bit-xor (bit-or n 1) 1) n))

(defn slab-end
  "the slab's end address, memory.size * 65536 — an offset at or past it is an out-of-slab handle (a defn: the builder
   keeps literal defs only, host-type above)"
  []
  (cu/dsl-list3 'wasm/* (cu/dsl-list1 'wasm/memory-size) (int-form 65536)))

(defn unbox-f64-inline-form
  "w5-unbox-f64-inline: a FLOAT box's f64 payload, read as f64.load (v + 16)"
  [v]
  (cu/dsl-list2 'wasm/f64-load (cu/dsl-list3 'wasm/+ v 16)))

(defn f64-toint32-form
  "w5-emit-f64-toint32: ToInt32 of the f64 v — i64.trunc_sat_f64_s, then i32.wrap_i64"
  [v]
  (cu/dsl-list2 'wasm/i32-wrap-i64 (cu/dsl-list2 'wasm/i64-trunc-sat-f64-s v)))

(defn dcall-form
  "w5-emit-dcall after its operands: the call of funcidx fi over the arg forms with the name offset noff pushed last"
  [cx args noff fi]
  (call-fi cx fi (cu/form-conj args noff)))

;; ══ REGION coercions (w5-coerce, w5-emit-as, w6-emit-host-operand, the unbox / box idioms) ═════════════════════════

(defn- unbox-int-form
  "w5-uni-unbox-int over the form v: the discriminated INT32 / FLOAT64 / offset read through the derived i32 scratch"
  [cx v wrap]
  (let [mb (cx-mb cx) s (+ (jw/numbox-scratch mb) 1)]
    (if (< s 1)
      (cu/dsl-list2 'wasm/i32-load (cu/dsl-list3 'wasm/+ v 16))
      (let [ls (lsym s)]
        (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u (cu/dsl-list3 'wasm/local-tee ls v) (slab-end))
              ls
              (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load ls) -791621423)
                    (cu/dsl-list4 'wasm/i32-load ls :offset 16)
                    (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load ls) -151587082)
                          (if wrap
                            (f64-toint32-form (cu/dsl-list4 'wasm/f64-load ls :offset 16))
                            (cu/dsl-list2 'wasm/i32-trunc-f64-s (cu/dsl-list4 'wasm/f64-load ls :offset 16)))
                          ls)))))))

(defn- unbox-f64-form
  "w5-uni-unbox-f64 over the form v"
  [cx v]
  (let [mb (cx-mb cx) s (+ (jw/numbox-scratch mb) 1)]
    (if (< s 1)
      (cu/dsl-list2 'wasm/f64-convert-i32 (unbox-int-form cx v false))
      (let [ls (lsym s)]
        (cu/dsl-list6 'wasm/if :- :f64 (cu/dsl-list3 'wasm/>=u (cu/dsl-list3 'wasm/local-tee ls v) (slab-end))
              (cu/dsl-list2 'wasm/f64-convert-i32 ls)
              (cu/dsl-list6 'wasm/if :- :f64 (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load ls) -791621423)
                    (cu/dsl-list2 'wasm/f64-convert-i32 (cu/dsl-list4 'wasm/i32-load ls :offset 16))
                    (cu/dsl-list6 'wasm/if :- :f64 (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load ls) -151587082)
                          (unbox-f64-inline-form ls)
                          (cu/dsl-list2 'wasm/f64-convert-i32 ls))))))))

(defn- canon-box-form
  "w5-canon-box-kind over the raw form v of nil/bool kind k (jw/w5-nilbool-kind: 1 a boolean, 2 nil): the frame's r.bn
   for nil, its r.bb for a boolean"
  [cx v k]
  (call-fi cx (if (= k 2) (jw/boxnil-fi (cx-mb cx)) (jw/boxbool-fi (cx-mb cx))) (cu/dsl-list1 v)))

(defn- box-num-runtime-form
  "w5-emit-box-num-runtime over the f64 form v: an integral in-range value to an INT box, anything else a FLOAT box"
  [cx v]
  (let [mb (cx-mb cx) s (jw/numbox-scratch mb)]
    (if (< s 0)
      (call-fi cx (jw/wh-fi-box-f64) (cu/dsl-list1 v))
      (let [ls (lsym s)]
        (cu/dsl-list3 'wasm/do (cu/dsl-list3 'wasm/set! ls v)
              (cu/dsl-list6 'wasm/if :- :i32
                    (cu/dsl-list3 'wasm/bit-and (cu/dsl-list3 'wasm/bit-and (cu/dsl-list3 'wasm/= ls (cu/dsl-list2 'wasm/f64-trunc ls))
                                              (cu/dsl-list3 'wasm/>= ls (cu/dsl-list2 'wasm/f64-const "-2147483648")))
                          (cu/dsl-list3 'wasm/<= ls (cu/dsl-list2 'wasm/f64-const "2147483647")))
                    (call-fi cx (jw/wh-fi-box-i32) (cu/dsl-list1 (cu/dsl-list2 'wasm/i32-trunc-f64-s ls)))
                    (call-fi cx (jw/wh-fi-box-f64) (cu/dsl-list1 ls))))))))

(defn- normalize-float-box-form
  "w5-normalize-float-box over the form v (sim-fixes-2 F8): an INT32 box widens to a FLOAT box (payload -> f64 ->
   box_f64); a FLOAT box, a handle, or any other value that is not a number passes unchanged"
  [cx v]
  (let [ls (lsym (+ (jw/numbox-scratch (cx-mb cx)) 1))]
    (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u (cu/dsl-list3 'wasm/local-tee ls v) (slab-end))
          ls
          (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load ls) -791621423)
                (call-fi cx (jw/wh-fi-box-f64) (cu/dsl-list1 (cu/dsl-list2 'wasm/f64-convert-i32 (cu/dsl-list4 'wasm/i32-load ls :offset 16))))
                ls))))

(defn- unreachable-form?
  "form is `(wasm/unreachable)` — tested element by element: `=` of two list forms is false"
  [form]
  (and (cu/dsl-form? form) (= (cu/form-count form) 1) (= (cu/form-nth form 0) 'wasm/unreachable)))

(defn d-coerce
  "w5-coerce: the form of machine type produced as machine type target (the UNI-frame cases; the host-call frame's
   gap here, it is not this frame)"
  [cx form produced target]
  (let [mb (cx-mb cx) uni (jw/uni-flag mb)]
    (cond
      (= produced target) form
      ;; a value-position throw (`unreachable`, typed i32 or host by the emitter) under a typed coercion: the emitter
      ;; writes `unreachable` then the coercion's instructions (f64.convert_i32_s, an unbox's local.tee / loads), valid
      ;; wasm; vs-to-wat types wasm/unreachable void and refuses it as their operand. A box call takes it untyped. Only
      ;; vs-to-wat's surface gaps here (gap-mode 1): the frame (gap-mode 0) and vs.wasm.encode write the coercion over it
      (and (= (deref gap-mode) 1) (unreachable-form? form) (not (and uni (= produced 0x7f) (= target host-type)))
           (not (and (= produced host-type-f64) (= target host-type))))
      (gap! (str "dsl-surface: unreachable as a typed operand (`unreachable` then w5-coerce " produced " -> " target
                 "'s instructions, e.g. f64.convert_i32_s: vs-to-wat types wasm/unreachable void)"))
      (and (= produced 0x7f) (= target 0x7c)) (cu/dsl-list2 'wasm/f64-convert-i32 form)
      (and uni (= produced host-type) (= target 0x7f)) (unbox-int-form cx form false)
      (and uni (= produced host-type) (= target 0x7c)) (unbox-f64-form cx form)
      (and uni (= produced 0x7f) (= target host-type)) (call-fi cx (jw/wh-fi-box-i32) (cu/dsl-list1 form))
      (and uni (= produced 0x7c) (= target host-type)) (box-num-runtime-form cx form)
      (jw/host-call-abi mb) (gap! "w5-coerce: a host-call frame case")
      (and uni (= produced 0x7c) (= target host-type-f64)) (call-fi cx (jw/wh-fi-box-f64) (cu/dsl-list1 form))
      (and uni (= produced 0x7f) (= target host-type-f64)) (call-fi cx (jw/wh-fi-box-f64) (cu/dsl-list1 (cu/dsl-list2 'wasm/f64-convert-i32 form)))
      (and uni (= produced host-type-f64) (= target 0x7c)) (unbox-f64-inline-form form)
      (and uni (= produced host-type-f64) (= target 0x7f)) (cu/dsl-list2 'wasm/i32-trunc-f64-s (unbox-f64-inline-form form))
      (and (= produced host-type-f64) (= target host-type)) form
      (and uni (= produced host-type) (= target host-type-f64) (>= (jw/numbox-scratch mb) 0))
      (normalize-float-box-form cx form)
      (and uni (= produced host-type) (= target host-type-f64))
      (call-fi cx (jw/wh-fi-box-f64) (cu/dsl-list1 (cu/dsl-list2 'wasm/f64-convert-i32 (unbox-int-form cx form false))))
      :else (gap! (str "w5-coerce " produced " -> " target " (the current frame gaps)")))))

(declare d-emit-typed d-emit-rung d-rung-noret d-rung-test d-box-local d-rung-let d-rung-charcode d-emit-loop-at)

(defn d-emit-as
  "w5-emit-as: node's value as machine type target -> [form target]; a rung target (the unboxed long / Double, jit_wasm.vs
   THE UNBOXED RUNG) takes the raw walk"
  [cx node env target]
  (if (jw/w5-rung-type? target)
    (cu/pair (d-emit-rung cx node env target) target)
    (d-emit-as-boxed cx node env target)))

(defn d-emit-as-boxed
  "w5-emit-as over the boxed targets"
  [cx node env target]
  (let [mb (cx-mb cx)
        r (d-emit-typed cx node env)
        form (cu/pair-form r) produced (cu/pair-mt r)
        _ub (when (jw/w5-rung-type? produced) (jw/w5-unboxed-refuse! "w5-emit-as-boxed"))   ;; U2 step 6: a scalar id boxed
        ;; a raw nil / boolean — a nil/bool node, a marked let local, or one in a let / do / if tail — boxes as nil / a
        ;; boolean in a frame with the boxers (jw/w5-nilbool-kind, lane p667)
        k (if (and (jw/boolbox-abi mb) (= target host-type) (= produced 0x7f)) (jw/w5-nilbool-kind node env) 0)]
    (if (> k 0)
      (cu/pair (canon-box-form cx form k) target)
      (cu/pair (d-coerce cx form produced target) target))))

;; program-runtime's `prog:__vs-lit-intern` (model-migration U2.4 K3): a marked literal leaf as a linked `_start`'s leg!intern
;; makes it. Bare with no declare: THE LINK binds it by its `__vs` tail (boot.vs §5.3), as `__vs-session-exec?`
(defn d-interned
  "w1-emit-interned: a string / keyword literal's interned STRING_LEAF offset. Under THE SESSION's exec (no link relocates a
   loaded record's leaves: dynamic-link-abi.md §2) the leaf leg!intern answers for it — the canonical keyword / char of a
   marked text (UP1 A1, jit_wasm.vs -w1-lit-mark), the string otherwise; elsewhere the marked leaf, as THE LINK reads it"
  [node]
  (let [off (jw/-w1istr node)]
    (if (< off 0)
      (gap! "w1-emit-interned: no slab leaf")
      (if (true? (__vs-session-exec?)) (__vs-lit-intern off) off))))

(defn d-host-operand-c
  "w6-emit-host-operand-c: node's value as a slab offset -> its form. A raw nil / boolean (jw/w5-nilbool-kind) boxes as
   nil / a boolean when canon? and the frame imported the boxers; canon? false keeps box_i32 for an operand whose box is
   unboxed straight back (lane p667)"
  [cx node env canon?]
  (if (jw/w6-string-literal? node)
    (d-interned node)
    (let [r (d-emit-typed cx node env) form (cu/pair-form r) mt (cu/pair-mt r)]
      (cond
        (= mt host-type) form
        (= mt host-type-f64) form
        (= mt 0x7f) (let [k (if (and canon? (jw/boolbox-abi (cx-mb cx))) (jw/w5-nilbool-kind node env) 0)]
                      (if (> k 0) (canon-box-form cx form k) (call-fi cx (jw/wh-fi-box-i32) (cu/dsl-list1 form))))
        (= mt 0x7c) (if (jw/uni-flag (cx-mb cx)) (box-num-runtime-form cx form) (call-fi cx (jw/wh-fi-box-f64) (cu/dsl-list1 form)))
        :else (gap! "w6-emit-host-operand: a non-offset, non-scalar operand")))))

(defn d-host-operand "w6-emit-host-operand: d-host-operand-c with canon? true" [cx node env] (d-host-operand-c cx node env true))

(defn d-emit-idx
  "w5-emit-idx: an index operand as an i32 (an f64 index truncated)"
  [cx node env]
  (if (= (jw/w5-value-mt node env) 0x7c)
    (cu/dsl-list2 'wasm/i32-trunc-f64-s (cu/pair-form (d-emit-as cx node env 0x7c)))
    (cu/pair-form (d-emit-as cx node env 0x7f))))

(declare d-emit-raw-read d-emit-raw-read-var d-emit-charcode-operand d-emit-num-f64-host)
(defn d-emit-num-f64
  "w5-emit-num-f64: a numeric operand at f64 — a host offset read box-kind-aware (FLOAT box f64@+16, INT box
   i32@+16 converted), through the derived scratch when the operand is not idempotent to re-read"
  [cx a env]
  (cond (jw/w5-raw-read? (cx-mb cx) a env) (d-emit-raw-read cx a env 1)   ;; THE RAW READ: an array element as the f64 it is, no box
        (jw/w5-raw-read-var? (cx-mb cx) a env) (d-emit-raw-read-var cx a env 1)   ;; THE VAR ARRAY READ
        (jw/w5-charcode-operand? (cx-mb cx) a env) (d-emit-charcode-operand cx a env 1)   ;; THE CHAR CODE OPERAND
        :else (d-emit-num-f64-host cx a env)))
(defn d-emit-num-f64-host
  "w5-emit-num-f64-host"
  [cx a env]
  (if (= (jw/w5-value-mt a env) host-type)
    (let [s (+ (jw/numbox-scratch (cx-mb cx)) 1)
          off (d-host-operand cx a env)]
      (if (and (>= s 1) (not (jw/str-idem-arg? a)))
        (let [ls (lsym s)]
          (cu/dsl-list6 'wasm/if :- :f64 (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load (cu/dsl-list3 'wasm/local-tee ls off)) -151587082)
                (unbox-f64-inline-form ls)
                (cu/dsl-list2 'wasm/f64-convert-i32 (cu/dsl-list4 'wasm/i32-load ls :offset 16))))
        (cu/dsl-list6 'wasm/if :- :f64 (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load off) -151587082)
              (unbox-f64-inline-form off)
              (cu/dsl-list2 'wasm/f64-convert-i32 (cu/dsl-list4 'wasm/i32-load off :offset 16)))))
    (cu/pair-form (d-emit-as cx a env 0x7c))))

;; ══ REGION shared slab-value reads (w6k-emit-*, w5-eq-emit-*: used by the predicate, eq, w6k and uni-call arms) ═══

(defn- w6k-s "the w6k scratch local (numbox + 1)" [cx] (lsym (jw/w6k-scratch (cx-mb cx))))

(defn d-w6k-emit-lo "w6k-emit-lo: the CID word @+0 of the scratch operand" [cx]
  (cu/dsl-list2 'wasm/i32-load (w6k-s cx)))

(defn d-w6k-emit-lo-eq "w6k-emit-lo-eq: lo == k" [cx k]
  (cu/dsl-list3 'wasm/= (d-w6k-emit-lo cx) (int-form k)))

(defn d-w6k-emit-tag "w6k-emit-tag: the type tag byte @+256 of the scratch operand" [cx]
  (cu/dsl-list4 'wasm/i32-load8-u (w6k-s cx) :offset 256))

(defn d-w6k-emit-handle-p "w6k-emit-handle-p: the scratch operand is an out-of-slab handle (or 0)" [cx]
  (cu/dsl-list3 'wasm/>=u (w6k-s cx) (slab-end)))

(defn d-w6k-emit-coll-root-p "w6k-emit-coll-root-p: lo is a kernel collection root CID (map / vec / list / rb)" [cx]
  (cu/dsl-list3 'wasm/bit-or
        (cu/dsl-list3 'wasm/bit-or (cu/dsl-list3 'wasm/bit-or (d-w6k-emit-lo-eq cx -1717986919) (d-w6k-emit-lo-eq cx 1431655765))
              (d-w6k-emit-lo-eq cx 286331153))
        (d-w6k-emit-lo-eq cx -1)))

(defn d-w6k-emit-node-p
  "w6k-emit-node-p: lo's top byte is 'N' (NODE) or 'A' (ANODE); the scratch is left holding the top byte"
  [cx]
  (let [s (w6k-s cx)]
    (cu/dsl-list3 'wasm/bit-or (cu/dsl-list3 'wasm/= (cu/dsl-list3 'wasm/local-tee s (cu/dsl-list3 'wasm/shr-u (d-w6k-emit-lo cx) 24)) 0x4e)
          (cu/dsl-list3 'wasm/= s 0x41))))

(defn d-w6k-emit-operand-to-scratch "w6k-emit-operand-to-scratch: the operand, emitted once, set into the scratch"
  [cx operand env]
  (cu/dsl-list3 'wasm/set! (w6k-s cx) (d-host-operand cx operand env)))

(defn d-eq-emit-bad? "w5-eq-emit-bad?: x is the nil sentinel 0 or an out-of-slab handle" [cx x env]
  (let [o (d-host-operand cx x env)]
    (cu/dsl-list3 'wasm/bit-or (cu/dsl-list2 'wasm/zero? o) (cu/dsl-list3 'wasm/>=u o (slab-end)))))

(defn d-eq-emit-word-eq "w5-eq-emit-word-eq: x's CID word @+0 == w" [cx x env w]
  (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load (d-host-operand cx x env)) (int-form w)))

(defn d-eq-emit-safe? "w5-eq-emit-safe?: x's CID word is BOOL_FALSE, BOOL_TRUE or NIL" [cx x env]
  (cu/dsl-list3 'wasm/bit-or
        (cu/dsl-list3 'wasm/bit-or (d-eq-emit-word-eq cx x env -2004318072) (d-eq-emit-word-eq cx x env -1414812757))
        (d-eq-emit-word-eq cx x env -353703190)))

(defn d-eq-emit-host-leg
  "w5-eq-emit-host-leg: the host `=` (u.d2 over both operands and name-off); raw? reads the BOOL result raw"
  [cx node env name-off raw?]
  (let [c (dcall-form cx (cu/dsl-list2 (d-host-operand cx (jw/call-arg node 0) env) (d-host-operand cx (jw/call-arg node 1) env))
                      name-off (jw/wu-fi-d2))]
    (if raw? (cu/dsl-list3 'wasm/not= (cu/dsl-list2 'wasm/i32-load c) -2004318072) c)))

(defn d-eq-emit-finish "w5-eq-emit-finish over the native leg's value v: negate, then box unless raw?" [cx v negate raw?]
  (let [v1 (if negate (cu/dsl-list2 'wasm/zero? v) v)]
    (if raw? v1 (call-fi cx (jw/boxbool-fi (cx-mb cx)) (cu/dsl-list1 v1)))))

(defn d-emit-typename-eq
  "w5-emit-typename-eq: (= (type-key x) \"IRCall\") as i32.eq / i32.ne of the type key and NODE_<NAME> -> [form mt]"
  [cx node env negate]
  (let [a0 (jw/call-arg node 0)
        a1 (jw/call-arg node 1)
        tk (if (jw/w5-tk-operand? a0 env) a0 a1)
        lit (if (jw/w5-tk-operand? a0 env) a1 a0)]
    (cu/pair (cu/dsl-list3 (if negate 'wasm/not= 'wasm/=) (cu/pair-form (d-emit-as cx tk env 0x7f)) (int-form (jw/-wnkfl lit))) 0x7f)))

(defn d-emit-nilnot-pred
  "w5-emit-nilnot-pred: (nil? x) / (not x) decoded natively over the operand's slab block (0 -> true, a handle ->
   false, else the NIL (or, for not, BOOL_FALSE) CID word, both halves), boxed through r.bb -> [form mt]"
  [cx operand env nil-only?]
  (let [mb (cx-mb cx)
        ts (lsym (+ (jw/numbox-scratch mb) 1))
        cid2 (fn [w] (cu/dsl-list3 'wasm/bit-and (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load ts) w)
                           (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load ts :offset 4) w)))
        v (if nil-only? (cid2 -353703190) (cu/dsl-list3 'wasm/bit-or (cid2 -353703190) (cid2 -2004318072)))]
    (cu/pair (call-fi cx (jw/boxbool-fi mb)
              (cu/dsl-list1 (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list2 'wasm/zero? (cu/dsl-list3 'wasm/local-tee ts (d-host-operand cx operand env)))
                     1
                     (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u ts (slab-end)) 0 v)))) host-type)))

(defn d-emit-heapclass-pred-x
  "w5-emit-heapclass-pred-x: a JS-heap class predicate — a handle asks the host (u.d1, the callee's name), an
   in-slab block is never one (false); raw? answers 0/1 instead of a boxed BOOL -> [form mt]"
  [cx node env raw?]
  (let [mb (cx-mb cx)
        a (jw/call-arg node 0)
        h (dcall-form cx (cu/dsl-list1 (d-host-operand cx a env)) (jw/-wcoff node) (jw/wu-fi-d1))]
    (cu/pair (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u (d-host-operand cx a env) (slab-end))
           (if raw? (cu/dsl-list3 'wasm/not= (cu/dsl-list2 'wasm/i32-load h) -2004318072) h)
           (if raw? 0 (call-fi cx (jw/boxbool-fi mb) (cu/dsl-list1 0)))) (if raw? 0x7f host-type))))

(defn d-emit-eq-typekey
  "w5-emit-eq-typekey: value equality decided natively where the CID words decide it (two INT32 boxes: payloads;
   two STRING_LEAFs: r.qe; two of BOOL/NIL: the CID words) and by the host `=` otherwise -> [form mt]"
  [cx node env negate name-off raw?]
  (let [a (jw/call-arg node 0)
        b (jw/call-arg node 1)
        host (d-eq-emit-host-leg cx node env name-off raw?)
        fin (fn [v] (d-eq-emit-finish cx v negate raw?))
        both (fn [w] (cu/dsl-list3 'wasm/bit-and (d-eq-emit-word-eq cx a env w) (d-eq-emit-word-eq cx b env w)))]
    (cu/pair (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/bit-or (d-eq-emit-bad? cx a env) (d-eq-emit-bad? cx b env))
           host
           (cu/dsl-list6 'wasm/if :- :i32 (both -791621423)
                 (fin (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load (d-host-operand cx a env) :offset 16)
                            (cu/dsl-list4 'wasm/i32-load (d-host-operand cx b env) :offset 16)))
                 (cu/dsl-list6 'wasm/if :- :i32 (both -1684234958)
                       (fin (call-fi cx (jw/w5-eq-arm-fi env) (cu/dsl-list2 (d-host-operand cx a env) (d-host-operand cx b env))))
                       (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/bit-and (d-eq-emit-safe? cx a env) (d-eq-emit-safe? cx b env))
                             (fin (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load (d-host-operand cx a env))
                                        (cu/dsl-list2 'wasm/i32-load (d-host-operand cx b env))))
                             host)))) (if raw? 0x7f host-type))))

;; ══ REGION the value walk (w5-emit-typed and the node emitters) ══════════════════════════════════════════════════

(defn- f64-form
  "an f64 constant in its WAT spelling, read off its decimal text: `NaN` / `Infinity` / `-Infinity` (what `str` writes
   of them, in a member and in a program alike) are spelled `nan` / `inf` / `-inf`. NaN? trips in a member, and whether
   `=` holds of the NaN value with itself, or js-nan? answers 1 of it, depends on how the value was passed (MEASURED:
   pkt_a6a_numbers_test.vs roots 52, 73, 76 wrote `f64.const NaN` past js-nan?)"
  [v]
  (let [s (str v)]
    (cond (= s "NaN") (cu/dsl-list2 'wasm/f64-const "nan")
          (= s "Infinity") (cu/dsl-list2 'wasm/f64-const "inf")
          (= s "-Infinity") (cu/dsl-list2 'wasm/f64-const "-inf")
          :else (cu/dsl-list2 'wasm/f64-const s))))

(defn- numstr-value
  "a LIT_NUMSTR literal's value (ir.vs `wide-int`: an integer past the i32 slot, its decimal text an interned leaf):
   an optional '-' then at most 15 digits, read as the f64 it denotes — w5-emit-literal's kind-8 reading, which
   gaps on any other text"
  [node]
  (let [s (vs.ir/vs-lookup-string (jw/ir-lit-int node))
        n (if (nil? s) 0 (frame-count s))
        byte-at (fn [i] (bit-and (unsigned-bit-shift-right (frame-slot-int s (bit-shift-right i 2))
                                                        (* 8 (bit-and i 3))) 255))
        neg (if (> n 1) (= (bit-and (frame-slot-int s 0) 255) 45) false)
        i0 (if neg 1 0)]
    (when (or (<= n i0) (> (- n i0) 15)) (gap! "w5-emit-literal#numstr: not an integer text (the current frame gaps)"))
    (let [v (loop [i i0 acc 0.0]
              (if (>= i n)
                acc
                (let [b (byte-at i)]
                  (if (and (>= b 48) (<= b 57))
                    (recur (inc i) (+ (* acc 10.0) (- b 48)))
                    (gap! "w5-emit-literal#numstr: a non-digit (the current frame gaps)")))))]
      (if neg (- 0.0 v) v))))

(defn d-emit-literal
  "w5-emit-literal"
  [cx node]
  (let [mb (cx-mb cx) kind (jw/ir-lit-kind node) uni (jw/uni-flag mb)]
    (cond
      (= kind 0) (let [v (jw/ir-lit-int node)]
                   (if (and (>= v -2147483648) (<= v 2147483647)) (cu/pair (int-form v) 0x7f) (cu/pair (f64-form v) 0x7c)))
      (= kind 1) (if uni
                   (cu/pair (call-fi cx (if (jw/boolbox-abi mb) (jw/boxnil-fi mb) (jw/wh-fi-box-i32)) (cu/dsl-list1 0)) host-type)
                   (cu/pair 0 0x7f))
      (= kind 2) (if uni
                   (cu/pair (call-fi cx (if (jw/boolbox-abi mb) (jw/boxbool-fi mb) (jw/wh-fi-box-i32)) (cu/dsl-list1 1)) host-type)
                   (cu/pair 1 0x7f))
      (= kind 3) (if uni
                   (cu/pair (call-fi cx (if (jw/boolbox-abi mb) (jw/boxbool-fi mb) (jw/wh-fi-box-i32)) (cu/dsl-list1 0)) host-type)
                   (cu/pair 0 0x7f))
      (= kind 6) (cu/pair (f64-form (jw/lit-float node)) 0x7c)
      (and (= kind 4) uni) (cu/pair (d-interned node) host-type)
      (and (= kind 5) uni) (cu/pair (d-interned node) host-type)
      (and (= kind 10) uni) (cu/pair (d-interned node) host-type)   ;; LIT_CHAR (UP1 A1), as w5-emit-literal frames it
      (or (= kind 4) (= kind 5) (= kind 10)) (cu/pair (d-interned node) 0x7f)
      (= kind 8) (cu/pair (f64-form (numstr-value node)) 0x7c)
      :else (gap! (str "w5-emit-literal: kind " kind " (the current frame gaps)")))))

(declare d-emit-call d-emit-test d-emit-call-cmp d-emit-uni-call d-emit-test-generic)

;; ══ REGION the unboxed rung (jit_wasm.vs THE UNBOXED RUNG, the byte arms; this is their DSL twin, form for form) ═════════════
;; The scratch locals are the byte emitter's: three i64 locals at numbox+2 .. numbox+4 (reserved by jw/wuni-local-bytes in a rung frame). A
;; rung node's raw value is a FORM (not a pair): d-emit-as hands it back as [form target]. The analysis (jw/w5-rung-mt, jw/w5-rung-test?,
;; jw/w5-rung-op) is the emitter's own.

(defn- rung-s "the DSL name of i64 scratch local k" [cx k] (lsym (+ (+ (jw/numbox-scratch (cx-mb cx)) 2) k)))
(defn- d-bi "r.bi (box_i32) of the i32 form x" [cx x] (call-fi cx (jw/wh-fi-box-i32) (cu/dsl-list1 x)))

(defn d-box-local
  "w5-emit-box-local: the local lw (its DSL name) of type et (the table's long or double id) as a slab offset. A long: r.bi when it round-trips
   through i32, else vs.core/rt-lng-bits over its two words' r.bi boxes; a Double: r.bf then vs.core/num-double. Under the
   ^:unboxed claim (U2 step 6) a box site throws first, as w5-emit-box-local does"
  [cx lw et]
  (jw/w5-unboxed-refuse! (if (= et (jw/w6-mt-dbl)) "w5-emit-box-local (double)" "w5-emit-box-local (long)"))
  (if (vs.analyzer/ty-double? et)
    (let [noff (jw/wasm-intern-str "vs.core/num-double")]
      (if (< noff 0)
        (gap! "w5-emit-box-local: the num-double leaf")
        (dcall-form cx (cu/dsl-list1 (call-fi cx (jw/wh-fi-box-f64) (cu/dsl-list1 lw))) noff (jw/wu-fi-d1))))
    (let [noff (jw/wasm-intern-str "vs.core/rt-lng-bits")
          lo (cu/dsl-list2 'wasm/i32-wrap-i64 lw)]
      (if (< noff 0)
        (gap! "w5-emit-box-local: the rt-lng-bits leaf")
        (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i64-extend-i32-s lo) lw)
                      (d-bi cx lo)
                      (dcall-form cx (cu/dsl-list2 (d-bi cx (cu/dsl-list2 'wasm/i32-wrap-i64 (cu/dsl-list3 'wasm/shr lw 32)))
                                                   (d-bi cx lo))
                                  noff (jw/wu-fi-d2)))))))

(defn- d-pow2 "w5-emit-pow2: the i64 2^k as a form — a constant below 2^31, else (wasm/shl 1 k)" [k]
  (if (< k 31) (jw/w5-guard-bit k) (cu/dsl-list3 'wasm/shl 1 k)))

(defn- d-mul-fits
  "w5-emit-mul-fits: a multiply's window test over s0 s1 (1 = the product cannot overflow) — both in [-2^31, 2^31), or, with the
   i32 literal kv at side ks, the other operand in [-2^k, 2^k), k = jw/w5-mul-window (kv 0: always)"
  [s0 s1 ks kv]
  (cond
    (< ks 0) (cu/dsl-list2 'wasm/zero? (cu/dsl-list3 'wasm/shr-u (cu/dsl-list3 'wasm/bit-or (cu/dsl-list3 'wasm/+ s0 (d-pow2 31))
                                                                                           (cu/dsl-list3 'wasm/+ s1 (d-pow2 31)))
                                                     32))
    (= kv 0) 1
    :else (let [k (jw/w5-mul-window kv)]
            (cu/dsl-list2 'wasm/zero? (cu/dsl-list3 'wasm/shr-u (cu/dsl-list3 'wasm/+ (if (= ks 1) s0 s1) (d-pow2 k)) (+ k 1))))))

(defn d-ovf-flag
  "w5-emit-ovf-flag: the exact overflow flag of a checked long op over s0 s1 and the wrapped result s2 — a multiply behind its window
   test (d-mul-fits; ks kv its i32 literal)"
  [op s0 s1 s2 ks kv]
  (cond
    (= op 1) (cu/dsl-list3 'wasm/< (cu/dsl-list3 'wasm/bit-and (cu/dsl-list3 'wasm/bit-xor s0 s2) (cu/dsl-list3 'wasm/bit-xor s1 s2)) 0)
    (= op 2) (cu/dsl-list3 'wasm/< (cu/dsl-list3 'wasm/bit-and (cu/dsl-list3 'wasm/bit-xor s0 s1) (cu/dsl-list3 'wasm/bit-xor s0 s2)) 0)
    :else (cu/dsl-list6 'wasm/if :- :i32 (d-mul-fits s0 s1 ks kv)
                        0
                        (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/= s1 -1)
                                      (cu/dsl-list3 'wasm/< (cu/dsl-list3 'wasm/bit-and s0 s2) 0)
                                      (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list2 'wasm/zero? s1)
                                                    0
                                                    (cu/dsl-list3 'wasm/not= (cu/dsl-list3 'wasm/div s2 s1) s0))))))

(defn d-long-checked
  "w5-emit-long-checked: the checked long op (op 1 add 2 sub 3 mul; ks kv its i32 literal) over the operand forms a b — both pushed, then
   set into s1 / s0 (wasm/set-all!), the wrapped result into s2, and on overflow the operands boxed into the SAME checked row (the node's
   own callee leaf; sargc 2 over both, 1 over a alone, 3 over b alone — unary minus, 0 - x: unit N) followed by `unreachable`"
  [cx node op a b sargc ks kv]
  (let [s0 (rung-s cx 0) s1 (rung-s cx 1) s2 (rung-s cx 2) noff (jw/-wcoff node)]
    (when (< noff 0) (gap! "w5-emit-long-checked: the callee leaf"))
    (cu/dsl-list4 'wasm/do
                  (cu/dsl-list4 'wasm/set-all! (cu/vec-form (cu/dsl-list2 s0 s1)) a b)
                  (cu/dsl-list3 'wasm/set! s2 (cu/dsl-list3 (cond (= op 1) 'wasm/+ (= op 2) 'wasm/- :else 'wasm/*) s0 s1))
                  (cu/dsl-list6 'wasm/if :- :i64 (d-ovf-flag op s0 s1 s2 ks kv)
                                (cu/dsl-list3 'wasm/do
                                              (cu/dsl-list2 'wasm/drop
                                                            (cond
                                                              (= sargc 2) (dcall-form cx (cu/dsl-list2 (d-box-local cx s0 (jw/w6-mt-long)) (d-box-local cx s1 (jw/w6-mt-long))) noff (jw/wu-fi-d2))
                                                              (= sargc 3) (dcall-form cx (cu/dsl-list1 (d-box-local cx s1 (jw/w6-mt-long))) noff (jw/wu-fi-d1))
                                                              :else (dcall-form cx (cu/dsl-list1 (d-box-local cx s0 (jw/w6-mt-long))) noff (jw/wu-fi-d1))))
                                              (cu/dsl-list1 'wasm/unreachable))
                                s2))))

(defn d-dbl-op "w5-emit-dbl-op: f64.add / sub / mul over the forms a b" [op a b]
  (cu/dsl-list3 (cond (= op 1) 'wasm/+ (= op 2) 'wasm/- :else 'wasm/*) a b))

(declare d-emit-rung d-rung-dbl-door)

(defn d-rung-fold
  "w5-emit-rung-fold: the left fold of a vs.core/num-add / sub / mul over rung operands — the accumulator form against the next operand,
   a long accumulator meeting a Double converted first (f64.convert_i64_s), a long operand meeting a Double accumulator after it.
   Pair 2 (unit N): an operand the rung does not class — the first, or one meeting a Double accumulator (jw/w5-rung-dd-fold-mt
   admits no other) — through THE DOUBLE DOOR (d-rung-dbl-door)"
  [cx node env op]
  (let [argc (jw/ir-call-argc node) a0 (jw/call-arg node 0) c0 (jw/w5-rung-mt a0 env)]
    (loop [i 1 acc (if (< c0 0) (d-rung-dbl-door cx a0 env) (d-emit-rung cx a0 env c0)) ca (if (< c0 0) (jw/w6-mt-dbl) c0)]
      (if (< i argc)
        (let [a (jw/call-arg node i) ci (jw/w5-rung-mt a env)]
          (cond
            (< ci 0) (recur (inc i) (d-dbl-op op acc (d-rung-dbl-door cx a env)) (jw/w6-mt-dbl))
            (and (vs.analyzer/ty-long? ca) (vs.analyzer/ty-long? ci)) (let [ks (jw/w5-mul-k-side node op i)]
                                            (recur (inc i) (if (jw/w5-range-safe-env? node env)   ;; F3r': overflow ruled out — the bare i64 op
                                                             (cu/dsl-list3 (cond (= op 1) 'wasm/+ (= op 2) 'wasm/- :else 'wasm/*) acc (d-emit-rung cx a env (jw/w6-mt-long)))
                                                             (d-long-checked cx node op acc (d-emit-rung cx a env (jw/w6-mt-long)) 2 ks (jw/w5-mul-k node i ks)))
                                                   (jw/w6-mt-long)))
            (vs.analyzer/ty-long? ca) (recur (inc i) (d-dbl-op op (cu/dsl-list2 'wasm/f64-convert-i64 acc) (d-emit-rung cx a env (jw/w6-mt-dbl))) (jw/w6-mt-dbl))
            (vs.analyzer/ty-long? ci) (recur (inc i) (d-dbl-op op acc (cu/dsl-list2 'wasm/f64-convert-i64 (d-emit-rung cx a env (jw/w6-mt-long)))) (jw/w6-mt-dbl))
            :else (recur (inc i) (d-dbl-op op acc (d-emit-rung cx a env (jw/w6-mt-dbl))) (jw/w6-mt-dbl))))
        acc))))

(defn d-rung-neg
  "w5-emit-rung-neg: unary minus (op 2 at argc 1) — 0 - x: the bare i64 sub for a long (unit N: it wraps), the checked one
   under the throw mode's name (d-long-checked over (0, x), its row taking x: sargc 3), f64-neg for a Double. LOOPCALL
   DIAGNOSIS §5 fragment 4, spellings cut against the pair-6 tree (d-rung-step / backend.vs:3087)."
  [cx node env]
  (let [a (jw/call-arg node 0) c (jw/w5-rung-mt a env) x (d-emit-rung cx a env c)]
    (if (vs.analyzer/ty-long? c)
      (if (jw/w5-range-safe-env? node env)                             ;; F3r': overflow ruled out — the bare i64 sub
        (cu/dsl-list3 'wasm/- 0 x)
        (d-long-checked cx node 2 0 x 3 -1 0))
      (cu/dsl-list2 'wasm/f64-neg x))))
(defn d-rung-exact
  "w5-emit-rung-exact (unit N): the exact functions over proven longs — 70 add 71 sub 72 mul (two) · 73 inc 74 dec 75 neg
   (one): d-long-checked, its slow arm the node's own callee (the function, which throws \"long overflow\")"
  [cx node env op]
  (let [x (d-emit-rung cx (jw/call-arg node 0) env (jw/w6-mt-long))]
    (cond
      (<= op 72) (d-long-checked cx node (- op 69) x (d-emit-rung cx (jw/call-arg node 1) env (jw/w6-mt-long)) 2 -1 0)
      (= op 75) (d-long-checked cx node 2 0 x 3 -1 0)
      :else (d-long-checked cx node (if (= op 73) 1 2) x 1 1 -1 0))))
(defn d-rung-step
  "w5-emit-rung-step: inc (op 4) / dec (op 5) — a +/- the constant 1: checked for a long, f64.add / f64.sub of 1.0 for a Double"
  [cx node env op]
  (let [a (jw/call-arg node 0) c (jw/w5-rung-mt a env) x (d-emit-rung cx a env c)]
    (if (vs.analyzer/ty-long? c)
      (if (jw/w5-range-safe-env? node env)                             ;; F3r': overflow ruled out — the bare i64 add / sub
        (cu/dsl-list3 (if (= op 4) 'wasm/+ 'wasm/-) x 1)
        (d-long-checked cx node (if (= op 4) 1 2) x 1 1 -1 0))
      (cu/dsl-list3 (if (= op 4) 'wasm/+ 'wasm/-) x (cu/dsl-list2 'wasm/f64-const "1")))))

(defn d-rung-unchecked
  "w5-emit-rung-unchecked: the unchecked rows (6 uadd 7 usub 8 umul 9 uinc 10 udec), bare wrapping i64 ops"
  [cx node env op]
  (let [x (d-emit-rung cx (jw/call-arg node 0) env (jw/w6-mt-long))]
    (if (<= op 8)
      (cu/dsl-list3 (cond (= op 6) 'wasm/+ (= op 7) 'wasm/- :else 'wasm/*) x (d-emit-rung cx (jw/call-arg node 1) env (jw/w6-mt-long)))
      (cu/dsl-list3 (if (= op 9) 'wasm/+ 'wasm/-) x 1))))

(declare d-bit-operand)
(defn d-rung-bit
  "w5-emit-rung-bit: the bit ops (22 band 23 bor 24 bxor 25 bandn 26 shl 27 shr 28 ushr 29 bnot), each its one i64 op — bnot an xor
   with -1, bandn an and over y's; band / bor / bxor the left fold over two or more operands (unit N); an operand the rung does
   not class long through THE BIT DOOR (d-bit-operand)"
  [cx node env op]
  (let [x (d-bit-operand cx (jw/call-arg node 0) env)]
    (cond
      (= op 29) (cu/dsl-list3 'wasm/bit-xor x -1)
      (= op 25) (cu/dsl-list3 'wasm/bit-and x (cu/dsl-list3 'wasm/bit-xor (d-bit-operand cx (jw/call-arg node 1) env) -1))
      (<= op 24) (let [argc (jw/ir-call-argc node)
                       o (cond (= op 22) 'wasm/bit-and (= op 23) 'wasm/bit-or :else 'wasm/bit-xor)]
                   (loop [i 1 acc x]
                     (if (< i argc)
                       (recur (inc i) (cu/dsl-list3 o acc (d-bit-operand cx (jw/call-arg node i) env)))
                       acc)))
      :else (cu/dsl-list3 (cond (= op 26) 'wasm/shl (= op 27) 'wasm/shr :else 'wasm/shr-u)
                          x (d-bit-operand cx (jw/call-arg node 1) env)))))

(defn d-rung-count
  "w5-emit-rung-count: the bit counts (35 Long/numberOfTrailingZeros 36 Long/bitCount 37 Long/numberOfLeadingZeros), each its one
   i64 op"
  [cx node env op]
  (cu/dsl-list2 (cond (= op 35) 'wasm/i64-ctz (= op 36) 'wasm/i64-popcnt :else 'wasm/i64-clz)
                (d-emit-rung cx (jw/call-arg node 0) env (jw/w6-mt-long))))

(declare d-rung-int-long d-rung-long-door)
(defn d-rung-int
  "w5-emit-rung-int: (long x) of an operand the rung does not class long is THE LONG BINDING EDGE (F3f, d-rung-long-door); else
   d-rung-int-long"
  [cx node env op]
  (let [c (if (= op 32) (jw/w5-rung-mt (jw/call-arg node 0) env) (jw/w6-mt-long))]
    (cond
      (vs.analyzer/ty-long? c) (d-rung-int-long cx node env op)
      ;; unit N (UN §2.1, D3): (long x) of a rung Double — i64.trunc_sat_f64_s
      (vs.analyzer/ty-double? c) (cu/dsl-list2 'wasm/i64-trunc-sat-f64-s (d-emit-rung cx (jw/call-arg node 0) env (jw/w6-mt-dbl)))
      :else (d-rung-long-door cx node env))))
(defn d-rung-ddiv
  "w5-emit-rung-ddiv (unit N, THE DOUBLE EDGE, op 76): (/ a b) with a Double operand — both operands as f64 (a long converted),
   f64.div. Pair 2: an operand the rung does not class through THE DOUBLE DOOR (the other is the Double: jw/w5-rung-call-mt)"
  [cx node env]
  (let [a (jw/call-arg node 0) b (jw/call-arg node 1) ca (jw/w5-rung-mt a env) cb (jw/w5-rung-mt b env)
        x (if (< ca 0) (d-rung-dbl-door cx a env) (d-emit-rung cx a env ca))
        y (if (< cb 0) (d-rung-dbl-door cx b env) (d-emit-rung cx b env cb))]
    (cu/dsl-list3 'wasm/div
                  (if (vs.analyzer/ty-long? ca) (cu/dsl-list2 'wasm/f64-convert-i64 x) x)
                  (if (vs.analyzer/ty-long? cb) (cu/dsl-list2 'wasm/f64-convert-i64 y) y))))
(defn d-rung-todbl
  "w5-emit-rung-todbl (unit N, THE DOUBLE EDGE, op 77): (double x) — a long converted (f64.convert_i64_s), a Double itself"
  [cx node env]
  (let [a (jw/call-arg node 0) c (jw/w5-rung-mt a env) x (d-emit-rung cx a env c)]
    (if (vs.analyzer/ty-long? c) (cu/dsl-list2 'wasm/f64-convert-i64 x) x)))
(defn d-rung-int-long
  "w5-emit-rung-int-long: the int casts (32 long · 33 unchecked-int · 34 unchecked-multiply-int) — a long itself; its low 32 bits
   sign-extended; i32.mul of the two operands' low words, sign-extended (unit N: the int cast of a long wraps, so no range
   test and no row)"
  [cx node env op]
  (let [x (d-emit-rung cx (jw/call-arg node 0) env (jw/w6-mt-long))]
    (cond
      (= op 32) x
      (= op 33) (cu/dsl-list2 'wasm/i64-extend-i32-s (cu/dsl-list2 'wasm/i32-wrap-i64 x))
      :else (cu/dsl-list2 'wasm/i64-extend-i32-s
                          (cu/dsl-list3 'wasm/*
                                        (cu/dsl-list2 'wasm/i32-wrap-i64 x)
                                        (cu/dsl-list2 'wasm/i32-wrap-i64 (d-emit-rung cx (jw/call-arg node 1) env (jw/w6-mt-long))))))))

(defn d-rung-dbl-lit
  "w5-emit-dbl-lit: (vs.core/rt-dbl-bits hi lo) — f64.reinterpret_i64 of (hi << 32) | lo"
  [node]
  (cu/dsl-list2 'wasm/f64-reinterpret-i64
                (cu/dsl-list3 'wasm/bit-or
                              (cu/dsl-list3 'wasm/shl (cu/dsl-list2 'wasm/i64-extend-i32-u (int-form (jw/ir-lit-int (jw/call-arg node 0)))) 32)
                              (cu/dsl-list2 'wasm/i64-extend-i32-u (int-form (jw/ir-lit-int (jw/call-arg node 1)))))))

(defn d-rung-lng-lit
  "w5-emit-lng-lit: (vs.core/rt-lng-bits hi lo) — (hi << 32) | lo as one i64 form"
  [node]
  (cu/dsl-list3 'wasm/bit-or
                (cu/dsl-list3 'wasm/shl (cu/dsl-list2 'wasm/i64-extend-i32-u (int-form (jw/ir-lit-int (jw/call-arg node 0)))) 32)
                (cu/dsl-list2 'wasm/i64-extend-i32-u (int-form (jw/ir-lit-int (jw/call-arg node 1))))))

(defn d-mmap-op
  "w5-emit-mmap-op: memory arm op (40 load-i32 41 i32 42 u8 43 u16 44 i64 45 load-i64 46 cas-i32! 47 add-i32!) over the i32 address
   form a and the i32 value forms vs, as an i64 form"
  [op a vs]
  (cond
    (= op 40) (cu/dsl-list2 'wasm/i64-extend-i32-s (cu/dsl-list3 'wasm/atomic-load :i32 a))
    (= op 41) (cu/dsl-list2 'wasm/i64-extend-i32-s (cu/dsl-list2 'wasm/i32-load a))
    (= op 42) (cu/dsl-list2 'wasm/i64-extend-i32-u (cu/dsl-list2 'wasm/i32-load8-u a))
    (= op 43) (cu/dsl-list2 'wasm/i64-extend-i32-u (cu/dsl-list2 'wasm/i32-load16-u a))
    (= op 44) (cu/dsl-list2 'wasm/i64-load a)
    (= op 45) (cu/dsl-list3 'wasm/atomic-load :i64 a)
    (= op 46) (cu/dsl-list2 'wasm/i64-extend-i32-s (cu/dsl-list5 'wasm/atomic-rmw-cas :i32 a (cu/form-nth vs 0) (cu/form-nth vs 1)))
    :else (cu/dsl-list2 'wasm/i64-extend-i32-s (cu/dsl-list4 'wasm/atomic-rmw-add :i32 a (cu/form-nth vs 0)))))

(defn d-mmap-vals-raw
  "w5-emit-mmap-vals-raw: the value operands from argument `from` on, raw (each long wrapped unless wide), as a list form. A loop,
   not a closure, as d-emit-recur's args are: a member's closure captures at most four values, and this one's (cx node env
   from wide) would capture five — the builder then packs them through vs.core/__vs-eveVectorRaw, a retired primitive
   whose throw stub raises the frame's own gap tag. MEASURED (L20, unit 6's VS_UNI_FRAME=why trace and a program
   calling this member: RUN-TRIP vs.core/__vs-eveVectorRaw): every memory arm in a rung frame gapped the UNI frame
   silently, so the link framed the defn with wext — `mmap/load-i32` 165 ns and a box where the byte frame takes 3-12 ns,
   and the store arms' gap behind the wext mistyping (unit 3)"
  [cx node env from wide]
  (let [n (jw/ir-call-argc node)]
    (loop [i from a (cu/acc)]
      (if (< i n)
        (let [x (d-emit-rung cx (jw/call-arg node i) env (jw/w6-mt-long))]
          (recur (inc i) (cu/acc+ a (if wide x (cu/dsl-list2 'wasm/i32-wrap-i64 x)))))
        (cu/acc-list a)))))

(defn d-mmap-vals-boxed
  "w5-emit-mmap-vals-boxed: the value operands from argument `from` on, boxed, as a list form (a loop: d-mmap-vals-raw says why)"
  [cx node env from]
  (let [mb (cx-mb cx) n (jw/ir-call-argc node)]
    (loop [i from a (cu/acc)]
      (if (< i n)
        (let [x (jw/call-arg node i)]
          (recur (inc i) (cu/acc+ a (if (= (jw/ir-type-key x) 0x4e4c4f43)
                                       (d-box-local cx (lsym (jw/w5-rung-local-index mb x env)) (jw/w6-mt-long))
                                       (cu/pair-form (d-emit-as-boxed cx x env host-type))))))
        (cu/acc-list a)))))

(defn d-mmap-dfi "w5-mmap-dfi" [argc] (cond (= argc 1) (jw/wu-fi-d1) (= argc 2) (jw/wu-fi-d2) :else (jw/wu-fi-d3)))

(defn d-mmap-addr-test
  "w5-emit-mmap-addr-test: the boxed address in local t read in place — a raw scalar but nil, or an INT32 box inside the slab"
  [t]
  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u t (int-form 65536))
                (cu/dsl-list3 'wasm/not= t 0)
                (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u t (slab-end))
                              (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load t) -791621423)
                              0)))

(defn d-mmap-addr "w5-emit-mmap-addr: its i32" [t]
  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u t (int-form 65536)) t (cu/dsl-list4 'wasm/i32-load t :offset 16)))

(defn d-lng-of
  "w5-emit-lng-of: the long of the boxed number in local t ($lng_v) — a raw scalar, an INT32 box, a LONG box (its mark's two words),
   else a FLOAT64's saturating truncation"
  [t]
  (cu/dsl-list6 'wasm/if :- :i64 (cu/dsl-list3 'wasm/<u t (int-form 65536))
                (cu/dsl-list2 'wasm/i64-extend-i32-u t)
                (cu/dsl-list6 'wasm/if :- :i64 (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load t) -791621423)
                              (cu/dsl-list2 'wasm/i64-extend-i32-s (cu/dsl-list4 'wasm/i32-load t :offset 16))
                              (cu/dsl-list6 'wasm/if :- :i64
                                            (cu/dsl-list3 'wasm/bit-and
                                                          (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load t :offset 8) (int-form 843141205))
                                                          (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load t :offset 12) (int-form 543649388)))
                                            (cu/dsl-list4 'wasm/i64-load t :offset 24)
                                            (cu/dsl-list2 'wasm/i64-trunc-sat-f64-s (cu/dsl-list4 'wasm/f64-load t :offset 16))))))

(defn d-long-test
  "w5-emit-long-test: THE LONG TEST (U2 step 3) — i32 1 when the handle in local t is a Long in any representation (eve_core.vs
   ec_nkind = 0: a raw scalar, an INT32 box, a LONG box by its mark, an unmarked FLOAT64 integral, not 0.0, in range), else 0;
   the loads run only inside the slab"
  [t]
  (let [f (cu/dsl-list4 'wasm/f64-load t :offset 16)]
    (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list2 'wasm/zero? t)
                  0
                  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u t (int-form 65536))
                                1
                                (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u t (slab-end))
                                              0
                                              (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load t) -791621423)
                                                            1
                                                            (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/not= (cu/dsl-list2 'wasm/i32-load t) -151587082)
                                                                          0
                                                                          (cu/dsl-list6 'wasm/if :- :i32
                                                                                        (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load t :offset 8) (int-form 843141205))
                                                                                        (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load t :offset 12) (int-form 543649388))
                                                                                        (cu/dsl-list3 'wasm/bit-and
                                                                                                      (cu/dsl-list3 'wasm/bit-and
                                                                                                                    (cu/dsl-list3 'wasm/= f (cu/dsl-list2 'wasm/f64-trunc f))
                                                                                                                    (cu/dsl-list3 'wasm/not= f (cu/dsl-list2 'wasm/f64-const "0")))
                                                                                                      (cu/dsl-list3 'wasm/bit-and
                                                                                                                    (cu/dsl-list3 'wasm/>= f (cu/dsl-list2 'wasm/f64-const "-9223372036854775808"))
                                                                                                                    (cu/dsl-list3 'wasm/< f (cu/dsl-list2 'wasm/f64-const "9223372036854775808"))))))))))))

(defn d-rung-mmap
  "w5-emit-rung-mmap: a memory arm at a rung target (jit_wasm.vs THE MEMORY ARMS INLINE) — a long address wrapped; any other evaluated
   boxed into the derived i32 scratch, read in place when a raw scalar (not nil) or an INT32 box inside the slab, else the arm called by
   name and its answer read as the long"
  [cx node env op]
  (let [a (jw/call-arg node 0)]
    (if (vs.analyzer/ty-long? (jw/w5-rung-mt a env))
      (d-mmap-op op (cu/dsl-list2 'wasm/i32-wrap-i64 (d-emit-rung cx a env (jw/w6-mt-long))) (d-mmap-vals-raw cx node env 1 false))
      (let [t (lsym (jw/w5-mmap-scratch (cx-mb cx))) noff (jw/-wcoff node)]
        (when (< noff 0) (gap! "w5-emit-rung-mmap: the callee leaf"))
        (cu/dsl-list3 'wasm/do
                      (cu/dsl-list3 'wasm/set! t (cu/pair-form (d-emit-as-boxed cx a env host-type)))
                      (cu/dsl-list6 'wasm/if :- :i64 (d-mmap-addr-test t)
                                    (d-mmap-op op (d-mmap-addr t) (d-mmap-vals-raw cx node env 1 false))
                                    (cu/dsl-list3 'wasm/do
                                                  (cu/dsl-list3 'wasm/set! t (dcall-form cx (cu/form-concat (cu/dsl-list1 t) (d-mmap-vals-boxed cx node env 1))
                                                                                         noff (d-mmap-dfi (jw/ir-call-argc node))))
                                                  (d-lng-of t))))))))

(defn d-mmap-store-op
  "w5-emit-mmap-store-op: store arm op (50 i32! 51 store-i32! 52 u8! 53 u16! 54 i64! 55 store-i64!) of the value form v at address a"
  [op a v]
  (cond
    (= op 50) (cu/dsl-list3 'wasm/i32-store a v)
    (= op 51) (cu/dsl-list4 'wasm/atomic-store :i32 a v)
    (= op 52) (cu/dsl-list3 'wasm/i32-store8 a v)
    (= op 53) (cu/dsl-list3 'wasm/i32-store16 a v)
    (= op 54) (cu/dsl-list3 'wasm/i64-store a v)
    :else (cu/dsl-list4 'wasm/atomic-store :i64 a v)))

(defn d-mmap-store
  "w5-emit-mmap-store: a store arm in value position, inline (jit_wasm.vs w5-mmap-store?) -> [form host-type]: the store, then nil"
  [cx node env]
  (let [op (jw/w5-rung-op node) a (jw/call-arg node 0) wide (>= op 54)]
    (if (vs.analyzer/ty-long? (jw/w5-rung-mt a env))
      (cu/pair (cu/dsl-list3 'wasm/do
                             (d-mmap-store-op op (cu/dsl-list2 'wasm/i32-wrap-i64 (d-emit-rung cx a env (jw/w6-mt-long)))
                                              (cu/form-nth (d-mmap-vals-raw cx node env 1 wide) 0))
                             0)
               host-type)
      (let [t (lsym (jw/w5-mmap-scratch (cx-mb cx))) noff (jw/-wcoff node)
            sp (jw/w5-store-spill? node env) s0 (rung-s cx 0)]   ;; F3c (jit_wasm.vs w5-store-spill?): the value once, raw, into s0
        (when (< noff 0) (gap! "w5-emit-mmap-store: the callee leaf"))
        ;; under F3c the value into s0 BEFORE set-t, built first as the byte twin emits it (jit_wasm.vs w5-store-spill?: a value
        ;; can write t; the address is then a local or a literal, so the reorder is unobservable)
        (let [set-s0 (when sp (cu/dsl-list3 'wasm/set! s0 (d-emit-rung cx (jw/call-arg node 1) env (jw/w6-mt-long))))
              set-t (cu/dsl-list3 'wasm/set! t (cu/pair-form (d-emit-as-boxed cx a env host-type)))
              st (cu/dsl-list6 'wasm/if :- :none (d-mmap-addr-test t)
                               (d-mmap-store-op op (d-mmap-addr t)
                                                (if sp
                                                  (if wide s0 (cu/dsl-list2 'wasm/i32-wrap-i64 s0))
                                                  (cu/form-nth (d-mmap-vals-raw cx node env 1 wide) 0)))
                               (cu/dsl-list2 'wasm/drop (dcall-form cx (cu/form-concat (cu/dsl-list1 t)
                                                                                       (if sp
                                                                                         (cu/dsl-list1 (d-box-local cx s0 (jw/w6-mt-long)))
                                                                                         (d-mmap-vals-boxed cx node env 1)))
                                                                    noff (jw/wu-fi-d2))))]
          (cu/pair (if sp
                     (cu/dsl-list5 'wasm/do set-s0 set-t st 0)
                     (cu/dsl-list4 'wasm/do set-t st 0))
                   host-type))))))

(defn d-field-slow
  "w5-emit-field-slow: the row by name over the boxed operands, the x in local t then the rest"
  [cx node env t]
  (dcall-form cx (cu/form-concat (cu/dsl-list1 t)
                                 (cu/form-range (- (jw/ir-call-argc node) 1)
                                                (fn [i] (cu/pair-form (d-emit-as-boxed cx (jw/call-arg node (+ i 1)) env host-type)))))
              (jw/-wcoff node) (if (= (jw/ir-call-argc node) 4) (jw/wu-fi-d4) (jw/wu-fi-d6))))

(defn d-field-read
  "w5-emit-field-read: the field at ak of the struct in local t"
  [cx t ak]
  (let [off (bit-shift-right ak 3)]
    (if (= (bit-and ak 7) 1)
      (d-bi cx (cu/dsl-list4 'wasm/i32-load t :offset off))
      (let [noff (jw/wasm-intern-str "vs.core/rt-slot-ref")]
        (if (< noff 0)
          (gap! "w5-emit-field-read: the rt-slot-ref leaf")
          (dcall-form cx (cu/dsl-list1 (cu/dsl-list3 'wasm/+ t (int-form off))) noff (jw/wu-fi-d1)))))))

(defn d-field-lay-test
  "w5-emit-field-lay-test: is the struct in local t of the layout whose keyword is node lay"
  [cx env t lay]
  (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load t :offset 8) (cu/pair-form (d-emit-as-boxed cx lay env host-type))))

(defn d-emit-field
  "w5-emit-field: a deftype field's read inline (jit_wasm.vs THE FIELD READ INLINE) -> [form host-type]"
  [cx node env]
  (let [t (lsym (+ (jw/numbox-scratch (cx-mb cx)) 1)) two (= (jw/ir-call-argc node) 6)
        inner (cu/dsl-list6 'wasm/if :- :i32 (d-field-lay-test cx env t (jw/call-arg node 1))
                            (d-field-read cx t (jw/ir-lit-int (jw/call-arg node 2)))
                            (if two
                              (cu/dsl-list6 'wasm/if :- :i32 (d-field-lay-test cx env t (jw/call-arg node 3))
                                            (d-field-read cx t (jw/ir-lit-int (jw/call-arg node 4)))
                                            (d-field-slow cx node env t))
                              (d-field-slow cx node env t)))]
    (cu/pair (cu/dsl-list3 'wasm/do
                           (cu/dsl-list3 'wasm/set! t (cu/pair-form (d-emit-as-boxed cx (jw/call-arg node 0) env host-type)))
                           (cu/dsl-list6 'wasm/if :- :i32
                                         (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u t (int-form 65536)) 0
                                                       (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u t (slab-end))
                                                                     (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load t) 0)
                                                                     0))
                                         (cu/dsl-list6 'wasm/if :- :i32
                                                       (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load8-u t :offset 256) 26)
                                                       inner
                                                       (d-field-slow cx node env t))
                                         (d-field-slow cx node env t)))
             host-type)))

(declare d-guard-test-one)
(defn d-acc-test
  "w5-emit-acc-test: is local lw (its DSL name) a builder — inside the slab, its type word 'ACCB' (eve_core.vs ec_accp)"
  [lw]
  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u lw (int-form 65536)) 0
                (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u lw (slab-end))
                              (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load lw) 1111704385)
                              0)))

(defn d-aidx
  "w5-emit-aidx: local p's (its DSL name) Long as an i32 (p passed $i32p) — a raw scalar as it is, an INT32 box's payload"
  [lp]
  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u lp (int-form 65536)) lp (cu/dsl-list4 'wasm/i32-load lp :offset 16)))

(defn d-aidx-ok
  "w5-emit-aidx-ok: local p (index p) holds a Long in i32 below the length of the builder in local lw"
  [p lw]
  (cu/dsl-list6 'wasm/if :- :i32 (d-guard-test-one p)
                (cu/dsl-list3 'wasm/<u (d-aidx (lsym p)) (cu/dsl-list4 'wasm/i32-load lw :offset 28))
                0))

(declare d-emit-raw-boxed-read)
(defn d-emit-aget
  "w5-emit-aget: an array read inline (jit_wasm.vs THE ARRAY READ / WRITE INLINE) -> [form host-type]: the index once (a rung long into
   s0, else boxed into t), then a builder whose length bounds it answers its slot in place, anything else the row by name"
  [cx node env]
  (let [mb (cx-mb cx) ix (jw/call-arg node 1) ti (jw/w5-mmap-scratch mb) t (lsym ti) s0 (rung-s cx 0)
        lw (lsym (jw/local-windex mb (jw/call-arg node 0))) rung-ix (vs.analyzer/ty-long? (jw/w5-rung-mt ix env))
        set-ix (if rung-ix
                 (cu/dsl-list3 'wasm/set! s0 (d-emit-rung cx ix env (jw/w6-mt-long)))
                 (cu/dsl-list3 'wasm/set! t (cu/pair-form (d-emit-as-boxed cx ix env host-type))))
        ok (if rung-ix
             (cu/dsl-list3 'wasm/<u s0 (cu/dsl-list2 'wasm/i64-extend-i32-u (cu/dsl-list4 'wasm/i32-load lw :offset 28)))
             (d-aidx-ok ti lw))
        j (if rung-ix (cu/dsl-list2 'wasm/i32-wrap-i64 s0) (d-aidx t))]
    (cu/pair (cu/dsl-list3 'wasm/do set-ix
                           (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list6 'wasm/if :- :i32 (d-acc-test lw) ok 0)
                                         (cu/dsl-list4 'wasm/i32-load
                                                       (cu/dsl-list3 'wasm/+ (cu/dsl-list4 'wasm/i32-load lw :offset 24)
                                                                     (cu/dsl-list3 'wasm/shl j 2))
                                                       :offset 24)
                                         ;; THE RAW ARRAY: a raw element boxed inline, else the row by name
                                         (d-emit-raw-boxed-read cx node env lw (if rung-ix 6 4)
                                                                (if rung-ix (+ (jw/numbox-scratch mb) 2) ti))))
             host-type)))

(defn d-emit-aset
  "w5-emit-aset: an array write inline (jit_wasm.vs THE ARRAY READ / WRITE INLINE) -> [form host-type]: the value once into t, then a
   builder of no primitive kind whose length bounds the index is the row's own two calls by name (vs.core/rt-store!, then
   vs.core/rt-acc-set: THE STORE RULE is rt-acc-set's), anything else the row by name"
  [cx node env]
  (let [mb (cx-mb cx) ix (jw/call-arg node 1) t (lsym (jw/w5-mmap-scratch mb))
        lw (lsym (jw/local-windex mb (jw/call-arg node 0))) rung-ix (jw/w5-aset-ix-pure? ix env)
        li (if rung-ix -1 (jw/local-windex mb ix))
        set-v (cu/dsl-list3 'wasm/set! t (cu/pair-form (d-emit-as-boxed cx (jw/call-arg node 2) env host-type)))
        ok (if rung-ix
             (cu/dsl-list6 'wasm/if :- :i32
                           (cu/dsl-list3 'wasm/<u (d-emit-rung cx ix env (jw/w6-mt-long))
                                         (cu/dsl-list2 'wasm/i64-extend-i32-u (cu/dsl-list4 'wasm/i32-load lw :offset 28)))
                           (cu/dsl-list3 'wasm/<u (cu/dsl-list2 'wasm/i32-wrap-i64 (d-emit-rung cx ix env (jw/w6-mt-long))) (int-form 65536))
                           0)
             (d-aidx-ok li lw))
        fast? (cu/dsl-list6 'wasm/if :- :i32 (d-acc-test lw)
                            (cu/dsl-list6 'wasm/if :- :i32
                                          (cu/dsl-list3 'wasm/>=u (cu/dsl-list3 'wasm/- (cu/dsl-list4 'wasm/i32-load lw :offset 12) 1) 8)
                                          ok 0)
                            0)
        fast (cu/dsl-list3 'wasm/do
                           (cu/dsl-list2 'wasm/drop (dcall-form cx (cu/dsl-list0) (jw/wasm-intern-str "vs.core/rt-store!") (jw/wu-fi-d0)))
                           (dcall-form cx (cu/dsl-list3 lw (if rung-ix (cu/dsl-list2 'wasm/i32-wrap-i64 (d-emit-rung cx ix env (jw/w6-mt-long))) (lsym li)) t)
                                       (jw/wasm-intern-str "vs.core/rt-acc-set") (jw/wu-fi-d3)))
        slow (dcall-form cx (cu/dsl-list3 lw (cu/pair-form (d-emit-as-boxed cx ix env host-type)) t) (jw/-wcoff node) (jw/wu-fi-d3))]
    (cu/pair (cu/dsl-list3 'wasm/do set-v (cu/dsl-list6 'wasm/if :- :i32 fast? fast slow))
             host-type)))

;; ══ THE RAW ARRAY IN THE EMITTER — the DSL twins of jit_wasm.vs's w5-emit-raw-* / w5-door-* / w5-emit-aset-stmt, form for
;; form (every decision is jw/'s: w5-raw-ix-kind, w5-aset-stmt-vt, w5-door-leaf, w5-door-op, w5-raw-read-ik) ══
(defn d-raw-test
  "w5-emit-raw-test: local lw (its DSL name) is a RAW array — a builder whose class word @+4 is exactly 1 or 2"
  [lw]
  (cu/dsl-list6 'wasm/if :- :i32 (d-acc-test lw)
                (cu/dsl-list3 'wasm/<u (cu/dsl-list3 'wasm/- (cu/dsl-list4 'wasm/i32-load lw :offset 4) 1) 2)
                0))
(defn d-raw-len "w5-emit-raw-len: the raw handle's length @+8 (read under d-raw-test)" [lw]
  (cu/dsl-list4 'wasm/i32-load lw :offset 8))
(defn d-raw-kind "w5-emit-raw-kind: the handle's element kind @+12" [lw]
  (cu/dsl-list4 'wasm/i32-load lw :offset 12))
(defn d-raw-kind2 "w5-emit-raw-kind2: (kind - lo) <u 2" [lw lo]
  (cu/dsl-list3 'wasm/<u (cu/dsl-list3 'wasm/- (d-raw-kind lw) lo) 2))
(defn d-raw-kind= "w5-emit-raw-kind=" [lw k]
  (cu/dsl-list3 'wasm/= (d-raw-kind lw) k))
(defn d-raw-idx
  "w5-emit-raw-idx: the index (kind ik, in local li — its index — or the node) as an i32 form"
  [cx ix env ik li]
  (cond (= ik 1) (int-form (jw/ir-lit-int ix))
        (= ik 2) (lsym li)
        (= ik 3) (cu/dsl-list2 'wasm/i32-trunc-sat-f64-s (lsym li))
        (= ik 4) (d-aidx (lsym li))
        (= ik 6) (cu/dsl-list2 'wasm/i32-wrap-i64 (lsym li))
        :else (cu/dsl-list2 'wasm/i32-wrap-i64 (d-emit-rung cx ix env (jw/w6-mt-long)))))
(defn d-raw-ix-ok
  "w5-emit-raw-ix-ok: the index is below the raw length of the array in lw (its DSL name)"
  [cx ix env ik li lw]
  (cond
    (= ik 3) (cu/dsl-list6 'wasm/if :- :i32
                           (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/f64-convert-i32 (cu/dsl-list2 'wasm/i32-trunc-sat-f64-s (lsym li))) (lsym li))
                           (cu/dsl-list3 'wasm/<u (d-raw-idx cx ix env ik li) (d-raw-len lw))
                           0)
    (= ik 4) (cu/dsl-list6 'wasm/if :- :i32 (d-guard-test-one li)
                           (cu/dsl-list3 'wasm/<u (d-raw-idx cx ix env ik li) (d-raw-len lw))
                           0)
    (= ik 5) (cu/dsl-list3 'wasm/<u (d-emit-rung cx ix env (jw/w6-mt-long)) (cu/dsl-list2 'wasm/i64-extend-i32-u (d-raw-len lw)))
    (= ik 6) (cu/dsl-list3 'wasm/<u (lsym li) (cu/dsl-list2 'wasm/i64-extend-i32-u (d-raw-len lw)))
    :else (cu/dsl-list3 'wasm/<u (d-raw-idx cx ix env ik li) (d-raw-len lw))))
(defn d-raw-addr
  "w5-emit-raw-addr: the element's address less 24"
  [cx ix env ik li lw]
  (cu/dsl-list3 'wasm/+ (cu/dsl-list4 'wasm/i32-load lw :offset 24) (cu/dsl-list3 'wasm/shl (d-raw-idx cx ix env ik li) 3)))
(defn d-raw-kind-ok
  "w5-emit-raw-kind-ok: the array's kind takes the value in sv (its DSL name) as it is"
  [vt sv lw]
  (cond
    (= vt 0x7f) (cu/dsl-list3 'wasm/bit-or (d-raw-kind2 lw 3) (d-raw-kind= lw 6))
    (= vt 0x7c) (cu/dsl-list3 'wasm/bit-or (d-raw-kind= lw 6)
                              (cu/dsl-list3 'wasm/bit-and (d-raw-kind2 lw 3)
                                            (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/f64-convert-i32 (cu/dsl-list2 'wasm/i32-trunc-sat-f64-s sv)) sv)))
    (vs.analyzer/ty-long? vt) (cu/dsl-list3 'wasm/bit-or (cu/dsl-list3 'wasm/bit-or (d-raw-kind= lw 4) (d-raw-kind= lw 6))
                              (cu/dsl-list3 'wasm/bit-and (d-raw-kind= lw 3)
                                            (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i64-extend-i32-s (cu/dsl-list2 'wasm/i32-wrap-i64 sv)) sv)))
    :else (d-raw-kind= lw 6)))
(defn d-raw-store
  "w5-emit-raw-store: the value in sv stored into the element — a double array its double, an int / long array its long"
  [cx ix env ik li lw vt sv]
  (if (vs.analyzer/ty-double? vt)
    (cu/dsl-list5 'wasm/f64-store (d-raw-addr cx ix env ik li lw) sv :offset 24)
    (cu/dsl-list6 'wasm/if :- :none (d-raw-kind= lw 6)
                  (cu/dsl-list5 'wasm/f64-store (d-raw-addr cx ix env ik li lw)
                                (cond (= vt 0x7f) (cu/dsl-list2 'wasm/f64-convert-i32 sv)
                                      (vs.analyzer/ty-long? vt) (cu/dsl-list2 'wasm/f64-convert-i64 sv)
                                      :else sv)
                                :offset 24)
                  (cu/dsl-list5 'wasm/i64-store (d-raw-addr cx ix env ik li lw)
                                (cond (= vt 0x7f) (cu/dsl-list2 'wasm/i64-extend-i32-s sv)
                                      (= vt 0x7c) (cu/dsl-list2 'wasm/i64-extend-i32-s (cu/dsl-list2 'wasm/i32-trunc-sat-f64-s sv))
                                      :else sv)
                                :offset 24))))
(defn d-raw-box
  "w5-emit-raw-box: the value in sv as a slab offset, as the frame boxes a number of its class"
  [cx vt sv]
  (if (jw/w5-rung-type? vt) (d-box-local cx sv vt) (d-coerce cx sv vt host-type)))
(defn d-door-dbl?
  "w5-emit-door-dbl?: the local lp (its DSL name) holds a Double box — a FLOAT64 block marked `dbl`"
  [lp]
  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u lp (int-form 65536)) 0
                (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u lp (slab-end))
                              (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load lp) -151587082)
                                            (cu/dsl-list3 'wasm/bit-and
                                                          (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load lp :offset 8) (int-form 843141205))
                                                          (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load lp :offset 12) (int-form 543973988)))   ;; 0x206c6264, the dbl mark's high word
                                            0)
                              0)))
(defn d-door-arr?
  "w5-emit-door-arr?: (aget L i) — L an f64 array whose length bounds i"
  [cx node env]
  (let [lw (lsym (jw/local-windex (cx-mb cx) (jw/call-arg node 0))) ix (jw/call-arg node 1)]
    (cu/dsl-list6 'wasm/if :- :i32 (d-raw-test lw)
                  (cu/dsl-list6 'wasm/if :- :i32 (d-raw-ix-ok cx ix env 5 -1 lw)
                                (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load lw :offset 4) 2)
                                0)
                  0)))
(defn d-door-guard
  "w5-emit-door-guard: the guard form g ANDed with each tested leaf's answer, left to right"
  [cx node env g]
  (let [mb (cx-mb cx) k (jw/w5-door-leaf mb node env)]
    (cond
      (= k 1) g
      (= k 2) (cu/dsl-list6 'wasm/if :- :i32 g (d-door-dbl? (lsym (jw/local-windex mb node))) 0)
      (= k 3) (cu/dsl-list6 'wasm/if :- :i32 g (d-door-arr? cx node env) 0)
      :else (let [n (jw/ir-call-argc node)]
              (loop [i 0 g g] (if (< i n) (recur (inc i) (d-door-guard cx (jw/call-arg node i) env g)) g))))))
(defn d-door-f64
  "w5-emit-door-f64: the tree's value, an f64 form, under the guard"
  [cx node env]
  (let [mb (cx-mb cx) k (jw/w5-door-leaf mb node env)]
    (cond
      (= k 1) (if (vs.analyzer/ty-double? (jw/w5-rung-mt node env))
                (d-emit-rung cx node env (jw/w6-mt-dbl))
                (cu/dsl-list2 'wasm/f64-convert-i64 (d-emit-rung cx node env (jw/w6-mt-long))))
      (= k 2) (cu/dsl-list4 'wasm/f64-load (lsym (jw/local-windex mb node)) :offset 16)
      (= k 3) (cu/dsl-list4 'wasm/f64-load
                            (d-raw-addr cx (jw/call-arg node 1) env 5 -1 (lsym (jw/local-windex mb (jw/call-arg node 0))))
                            :offset 24)
      :else (let [n (jw/ir-call-argc node) op (jw/w5-door-op node env)
                  h (cond (= op 1) 'wasm/+ (= op 2) 'wasm/- :else 'wasm/*)]
              (loop [i 1 acc (d-door-f64 cx (jw/call-arg node 0) env)]
                (if (< i n) (recur (inc i) (cu/dsl-list3 h acc (d-door-f64 cx (jw/call-arg node i) env))) acc))))))
(defn d-emit-aset-stmt
  "w5-emit-aset-stmt: THE STORE STATEMENT -> a statement form"
  [cx node env]
  (let [mb (cx-mb cx) ix (jw/call-arg node 1) v (jw/call-arg node 2)
        lw (lsym (jw/local-windex mb (jw/call-arg node 0)))
        ik (jw/w5-raw-ix-kind mb ix env) li (if (or (= ik 1) (= ik 5)) -1 (jw/local-windex mb ix))
        vt (jw/w5-aset-stmt-vt mb node env) t (lsym (jw/w5-mmap-scratch mb))]
    (if (or (vs.analyzer/ty-double? vt) (= vt 0xF4))
      (let [g0 (cu/dsl-list6 'wasm/if :- :i32 (d-raw-test lw)
                             (cu/dsl-list6 'wasm/if :- :i32 (d-raw-ix-ok cx ix env ik li lw) (d-raw-kind= lw 6) 0)
                             0)
            g (if (= vt 0xF4) (d-door-guard cx v env g0) g0)]
        (cu/dsl-list6 'wasm/if :- :none g
                      (cu/dsl-list5 'wasm/f64-store (d-raw-addr cx ix env ik li lw)
                                    (if (= vt 0xF4) (d-door-f64 cx v env) (d-emit-rung cx v env (jw/w6-mt-dbl)))
                                    :offset 24)
                      (cu/dsl-list2 'wasm/drop (cu/pair-form (d-emit-typed cx node env)))))
      (let [sv (lsym (jw/w5-raw-sv mb vt))]
        (cu/dsl-list3 'wasm/do
                      (cu/dsl-list3 'wasm/set! sv (cu/pair-form (d-emit-as cx v env vt)))
                      (cu/dsl-list6 'wasm/if :- :none
                                    (cu/dsl-list6 'wasm/if :- :i32 (d-raw-test lw)
                                                  (cu/dsl-list6 'wasm/if :- :i32 (d-raw-ix-ok cx ix env ik li lw) (d-raw-kind-ok vt sv lw) 0)
                                                  0)
                                    (d-raw-store cx ix env ik li lw vt sv)
                                    (cu/dsl-list3 'wasm/do
                                                  (cu/dsl-list3 'wasm/set! t (d-raw-box cx vt sv))
                                                  (cu/dsl-list2 'wasm/drop
                                                                (dcall-form cx (cu/dsl-list3 lw (cu/pair-form (d-emit-as-boxed cx ix env host-type)) t)
                                                                            (jw/-wcoff node) (jw/wu-fi-d3))))))))))
(defn d-rung-arr-aget
  "w5-emit-rung-arr-aget: THE ARRAY EDGE IN THE RUNG's read -> its i64 form — the index once into s0, the element's i64 under the class
   word (1) and the bounds, else the row by name over the array and the boxed index held to a Long (rt-long-of) and read as the long"
  [cx node env]
  (let [mb (cx-mb cx) lw (lsym (jw/local-windex mb (jw/call-arg node 0))) s0 (rung-s cx 0)
        t (lsym (jw/w5-mmap-scratch mb)) dbl (vs.analyzer/ty-double? (jw/w5-arr-param-mt (jw/call-arg node 0) env))
        noff (jw/wasm-intern-str (if dbl "vs.core/num-double" "vs.core/rt-long-of"))
        slow (dcall-form cx (cu/dsl-list1 (dcall-form cx (cu/dsl-list2 lw (d-box-local cx s0 (jw/w6-mt-long))) (jw/-wcoff node) (jw/wu-fi-d2)))
                         noff (jw/wu-fi-d1))]
    (if (< noff 0)
      (gap! "w5-emit-rung-arr-aget: the rt-long-of / num-double leaf")
      (cu/dsl-list3 'wasm/do
                    (cu/dsl-list3 'wasm/set! s0 (d-emit-rung cx (jw/call-arg node 1) env (jw/w6-mt-long)))
                    (cu/dsl-list6 'wasm/if :- (if dbl :f64 :i64)
                                  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load lw :offset 4) (if dbl 2 1))
                                                (cu/dsl-list3 'wasm/<u s0 (cu/dsl-list2 'wasm/i64-extend-i32-u (cu/dsl-list4 'wasm/i32-load lw :offset 8)))
                                                0)
                                  (cu/dsl-list4 (if dbl 'wasm/f64-load 'wasm/i64-load)
                                                (cu/dsl-list3 'wasm/+ (cu/dsl-list4 'wasm/i32-load lw :offset 24)
                                                              (cu/dsl-list3 'wasm/shl (cu/dsl-list2 'wasm/i32-wrap-i64 s0) 3))
                                                :offset 24)
                                  (if dbl
                                    (unbox-f64-form cx slow)
                                    (cu/dsl-list3 'wasm/do (cu/dsl-list3 'wasm/set! t slow) (d-lng-of t))))))))
(defn d-arr-aset-stmt
  "w5-emit-arr-aset-stmt: THE ARRAY EDGE's store statement -> a statement form — a computed index once into s0, then a held value once
   into its scratch (the numbox for a Double, s0 for a long with a simple index), one i64.store / f64.store under the class word, the
   kind and the bounds, else the index and the value boxed and the row by name"
  [cx node env]
  (let [mb (cx-mb cx) lw (lsym (jw/local-windex mb (jw/call-arg node 0))) ix (jw/call-arg node 1) v (jw/call-arg node 2)
        et (jw/w5-arr-param-mt (jw/call-arg node 0) env) dbl (vs.analyzer/ty-double? et)
        t (lsym (jw/w5-mmap-scratch mb)) six (jw/w5-rung-simple? ix env) s0 (rung-s cx 0)
        held (jw/w5-arr-vheld? six et) vsc (lsym (jw/w5-arr-vs mb et))
        sets (cu/acc)
        sets (if six sets (cu/acc+ sets (cu/dsl-list3 'wasm/set! s0 (d-emit-rung cx ix env (jw/w6-mt-long)))))
        sets (if held (cu/acc+ sets (cu/dsl-list3 'wasm/set! vsc (d-emit-rung cx v env et))) sets)
        ixf (if six (d-emit-rung cx ix env (jw/w6-mt-long)) s0)
        vf (if held vsc (d-emit-rung cx v env et))
        st (cu/dsl-list6 'wasm/if :- :none
                         (cu/dsl-list6 'wasm/if :- :i32
                                       (cu/dsl-list3 'wasm/bit-and (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load lw :offset 4) (if dbl 2 1))
                                                     (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load lw :offset 12) (if dbl 6 4)))
                                       (cu/dsl-list3 'wasm/<u ixf (cu/dsl-list2 'wasm/i64-extend-i32-u (cu/dsl-list4 'wasm/i32-load lw :offset 8)))
                                       0)
                         (cu/dsl-list5 (if dbl 'wasm/f64-store 'wasm/i64-store)
                                       (cu/dsl-list3 'wasm/+ (cu/dsl-list4 'wasm/i32-load lw :offset 24)
                                                     (cu/dsl-list3 'wasm/shl (cu/dsl-list2 'wasm/i32-wrap-i64 ixf) 3))
                                       vf :offset 24)
                         (let [call (cu/dsl-list2 'wasm/drop
                                                  (dcall-form cx (cu/dsl-list3 lw
                                                                               (if six (cu/pair-form (d-emit-as-boxed cx ix env host-type)) t)
                                                                               (if held (d-box-local cx vsc et) (cu/pair-form (d-emit-as-boxed cx v env host-type))))
                                                              (jw/-wcoff node) (jw/wu-fi-d3)))
                               arm (if six
                                     call
                                     (cu/dsl-list3 'wasm/do (cu/dsl-list3 'wasm/set! t (d-box-local cx s0 (jw/w6-mt-long))) call))
                               ;; THE ARM'S OWN SCOPE (jw/w5-emit-arr-aset-stmt): r.so before the boxes, r.sc (0, s) · drop after
                               ;; the row, where the frame has room for one
                               li (lsym (+ (jw/w5-sc-base mb env) (jw/w5-sc-depth env)))]
                           (if (jw/w5-sc-room? mb env)
                             (cu/dsl-list4 'wasm/do
                                           (cu/dsl-list3 'wasm/set! li (call-fi cx (jw/w5-sc-fi-open env) (cu/dsl-list0)))
                                           arm
                                           (cu/dsl-list2 'wasm/drop (call-fi cx (jw/w5-sc-fi-close env) (cu/dsl-list2 0 li))))
                             arm)))]
    (cu/dsl-list* 'wasm/do (cu/form-conj (cu/acc-list sets) st))))
(defn d-emit-aget-tail
  "w5-emit-aget-tail: THE ARRAY READ INLINE's read with the boxed index already in local ti -> a host form"
  [cx node lw ti]
  (let [t (lsym ti)]
    (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list6 'wasm/if :- :i32 (d-acc-test lw) (d-aidx-ok ti lw) 0)
                  (cu/dsl-list4 'wasm/i32-load
                                (cu/dsl-list3 'wasm/+ (cu/dsl-list4 'wasm/i32-load lw :offset 24) (cu/dsl-list3 'wasm/shl (d-aidx t) 2))
                                :offset 24)
                  (dcall-form cx (cu/dsl-list2 lw t) (jw/-wcoff node) (jw/wu-fi-d2)))))
(defn d-emit-raw-boxed-read
  "w5-emit-raw-boxed-read: THE ARRAY READ INLINE's last arm -> a host form: a raw short / int / float / double array's
   element boxed, anything else the row by name"
  [cx node env lw ik li]
  (let [mb (cx-mb cx) ix (jw/call-arg node 1) nb (lsym (jw/numbox-scratch mb))]
    (cu/dsl-list6 'wasm/if :- :i32
                  (cu/dsl-list6 'wasm/if :- :i32 (d-raw-test lw)
                                (cu/dsl-list6 'wasm/if :- :i32 (d-raw-ix-ok cx ix env ik li lw)
                                              (cu/dsl-list3 'wasm/bit-or (d-raw-kind2 lw 2) (d-raw-kind2 lw 5))
                                              0)
                                0)
                  (cu/dsl-list6 'wasm/if :- :i32 (d-raw-kind2 lw 2)
                                (call-fi cx (jw/wh-fi-box-i32)
                                         (cu/dsl-list1 (cu/dsl-list2 'wasm/i32-wrap-i64
                                                                     (cu/dsl-list4 'wasm/i64-load (d-raw-addr cx ix env ik li lw) :offset 24))))
                                (cu/dsl-list3 'wasm/do
                                              (cu/dsl-list3 'wasm/set! nb (cu/dsl-list4 'wasm/f64-load (d-raw-addr cx ix env ik li lw) :offset 24))
                                              (d-box-local cx nb (jw/w6-mt-dbl))))
                  (dcall-form cx (cu/dsl-list2 lw (if (= ik 6) (d-box-local cx (lsym li) (jw/w6-mt-long)) (lsym li)))
                              (jw/-wcoff node) (jw/wu-fi-d2)))))
(defn d-emit-raw-read
  "w5-emit-raw-read: THE RAW READ -> the raw number's form (want 0 an i32, a bit operand's ToInt32; 1 an f64)"
  [cx node env want]
  (let [mb (cx-mb cx) ix (jw/call-arg node 1) lw (lsym (jw/local-windex mb (jw/call-arg node 0)))
        ti (jw/w5-mmap-scratch mb) t (lsym ti) nbi (jw/numbox-scratch mb) nb (lsym nbi)
        ik (jw/w5-raw-read-ik node env) li (if (= ik 3) nbi ti)
        rt (if (= want 0) :i32 :f64)
        set-ix (cu/dsl-list3 'wasm/set! (lsym li)
                             (cu/pair-form (cond (= ik 3) (d-emit-as cx ix env 0x7c)
                                                 (= ik 2) (d-emit-as cx ix env 0x7f)
                                                 :else (d-emit-as-boxed cx ix env host-type))))
        ok (cu/dsl-list6 'wasm/if :- :i32 (d-raw-test lw)
                         (cu/dsl-list6 'wasm/if :- :i32 (d-raw-ix-ok cx ix env ik li lw)
                                       (cu/dsl-list3 'wasm/bit-or (d-raw-kind2 lw 2) (d-raw-kind2 lw 5))
                                       0)
                         0)
        il (cu/dsl-list4 'wasm/i64-load (d-raw-addr cx ix env ik li lw) :offset 24)
        fl (cu/dsl-list4 'wasm/f64-load (d-raw-addr cx ix env ik li lw) :offset 24)
        fast (cu/dsl-list6 'wasm/if :- rt (d-raw-kind2 lw 2)
                           (if (= want 0) (cu/dsl-list2 'wasm/i32-wrap-i64 il) (cu/dsl-list2 'wasm/f64-convert-i64 il))
                           (if (= want 0) (f64-toint32-form fl) fl))
        tail (if (jw/w5-aget? mb node env)
               (d-emit-aget-tail cx node lw ti)
               (dcall-form cx (cu/dsl-list2 lw t) (jw/-wcoff node) (jw/wu-fi-d2)))
        unb (if (= want 0) (unbox-int-form cx tail true) (unbox-f64-form cx tail))
        slow (cond (= ik 3) (cu/dsl-list3 'wasm/do (cu/dsl-list3 'wasm/set! t (d-coerce cx nb 0x7c host-type)) unb)
                   (= ik 2) (cu/dsl-list3 'wasm/do (cu/dsl-list3 'wasm/set! t (d-coerce cx t 0x7f host-type)) unb)
                   :else unb)]
    (cu/dsl-list3 'wasm/do set-ix (cu/dsl-list6 'wasm/if :- rt ok fast slow))))

(defn d-emit-raw-read-var
  "w5-emit-raw-read-var: THE VAR ARRAY READ -> the raw number's form (want 0 an i32, a bit operand's ToInt32; 1 an f64)"
  [cx node env want]
  (let [mb (cx-mb cx) ix (jw/call-arg node 1) ti (jw/w5-mmap-scratch mb) t (lsym ti)
        ik (jw/w5-var-ix-kind mb ix env) li (if (or (= ik 2) (= ik 3)) (jw/local-windex mb ix) -1)
        rt (if (= want 0) :i32 :f64)
        set-a (cu/dsl-list3 'wasm/set! t (cu/pair-form (d-emit-as-boxed cx (jw/call-arg node 0) env host-type)))
        ok (cu/dsl-list6 'wasm/if :- :i32 (d-raw-test t)
                         (cu/dsl-list6 'wasm/if :- :i32 (d-raw-ix-ok cx ix env ik li t)
                                       (cu/dsl-list3 'wasm/bit-or (d-raw-kind2 t 2) (d-raw-kind2 t 5))
                                       0)
                         0)
        il (cu/dsl-list4 'wasm/i64-load (d-raw-addr cx ix env ik li t) :offset 24)
        fl (cu/dsl-list4 'wasm/f64-load (d-raw-addr cx ix env ik li t) :offset 24)
        fast (cu/dsl-list6 'wasm/if :- rt (d-raw-kind2 t 2)
                           (if (= want 0) (cu/dsl-list2 'wasm/i32-wrap-i64 il) (cu/dsl-list2 'wasm/f64-convert-i64 il))
                           (if (= want 0) (f64-toint32-form fl) fl))
        tail (dcall-form cx (cu/dsl-list2 t (cu/pair-form (d-emit-as-boxed cx ix env host-type))) (jw/-wcoff node) (jw/wu-fi-d2))
        slow (if (= want 0) (unbox-int-form cx tail true) (unbox-f64-form cx tail))]
    (cu/dsl-list3 'wasm/do set-a (cu/dsl-list6 'wasm/if :- rt ok fast slow))))

(defn d-emit-charcode-operand
  "w5-emit-charcode-operand: THE CHAR CODE OPERAND -> the raw number's form (want 0 an i32, a bit operand; 1 an f64)"
  [cx node env want]
  (let [mb (cx-mb cx) ix (jw/interop-arg node 0) t (lsym (jw/w5-mmap-scratch mb)) nb (lsym (jw/numbox-scratch mb))
        noff (jw/-w6noff node) rt (if (= want 0) :i32 :f64)
        set-ix (cu/dsl-list3 'wasm/set! nb (d-emit-num-f64 cx ix env))
        set-t (cu/dsl-list3 'wasm/set! t (d-host-operand cx (jw/ir-interop-target node) env))
        ixi (cu/dsl-list2 'wasm/i32-trunc-sat-f64-s nb)
        ok (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u t (int-form 65536)) 0
                         (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u t (slab-end)) 0
                                       (cu/dsl-list3 'wasm/bit-and
                                                     (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load t) -1684234958)
                                                     (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/f64-convert-i32 ixi) nb))))
        inr (cu/dsl-list3 'wasm/bit-and
                          (cu/dsl-list3 'wasm/>= nb (cu/dsl-list2 'wasm/f64-const "0"))
                          (cu/dsl-list3 'wasm/< nb (cu/dsl-list2 'wasm/f64-convert-i32-u (cu/dsl-list4 'wasm/i32-load t :offset 16))))
        byte (cu/dsl-list4 'wasm/i32-load8-u (cu/dsl-list3 'wasm/+ t ixi) :offset 24)
        fast (cu/dsl-list6 'wasm/if :- rt inr
                           (if (= want 0) byte (cu/dsl-list2 'wasm/f64-convert-i32-u byte))
                           (if (= want 0) -1 (cu/dsl-list2 'wasm/f64-const "-1")))
        call (call-fi cx (jw/wh-fi-ic1) (cu/dsl-list3 t noff (d-coerce cx nb 0x7c host-type)))
        slow (if (= want 0) (unbox-int-form cx call true) (unbox-f64-form cx call))]
    (cu/dsl-list4 'wasm/do set-ix set-t (cu/dsl-list6 'wasm/if :- rt ok fast slow))))

(defn d-emit-bit-let-init
  "w5-emit-bit-let-init: THE BIT LET's init — THE RAW READ's or THE VAR ARRAY READ's ToInt32 form"
  [cx init env]
  (if (jw/w5-raw-read? (cx-mb cx) init env) (d-emit-raw-read cx init env 0) (d-emit-raw-read-var cx init env 0)))

(defn d-mmap-op-i32
  "w5-emit-mmap-op-i32: a memory load arm's i32 over the i32 address form a (40 load-i32 41 i32 42 u8 43 u16)"
  [op a]
  (cond
    (= op 40) (cu/dsl-list3 'wasm/atomic-load :i32 a)
    (= op 41) (cu/dsl-list2 'wasm/i32-load a)
    (= op 42) (cu/dsl-list2 'wasm/i32-load8-u a)
    :else (cu/dsl-list2 'wasm/i32-load16-u a)))

(defn d-mmap-load
  "w5-emit-mmap-load: a memory load arm in a boxed frame, inline -> [form host-type]"
  [cx node env]
  (let [t (lsym (jw/w5-mmap-scratch (cx-mb cx))) op (jw/w5-rung-op node)]
    (cu/pair (cu/dsl-list3 'wasm/do
                           (cu/dsl-list3 'wasm/set! t (cu/pair-form (d-emit-as-boxed cx (jw/call-arg node 0) env host-type)))
                           (cu/dsl-list6 'wasm/if :- :i32 (d-mmap-addr-test t)
                                         (d-bi cx (d-mmap-op-i32 op (d-mmap-addr t)))
                                         (dcall-form cx (cu/dsl-list1 t) (jw/-wcoff node) (jw/wu-fi-d1))))
             host-type)))

(defn d-rung-field-slow
  "w5-emit-rung-field-slow: the row by name, its answer held to a Long (vs.core/rt-long-of) and read as the long"
  [cx node env t]
  (let [noff (jw/wasm-intern-str "vs.core/rt-long-of")]
    (if (< noff 0)
      (gap! "w5-emit-rung-field-slow: the rt-long-of leaf")
      (cu/dsl-list3 'wasm/do
                    (cu/dsl-list3 'wasm/set! t (dcall-form cx (cu/dsl-list1 (d-field-slow cx node env t)) noff (jw/wu-fi-d1)))
                    (d-lng-of t)))))

(defn d-rung-field
  "w5-emit-rung-field: an int32 field read in the rung (jit_wasm.vs THE FIELD READ IN THE RUNG) -> its i64 form"
  [cx node env]
  (let [t (lsym (+ (jw/numbox-scratch (cx-mb cx)) 1)) two (= (jw/ir-call-argc node) 6)
        rd (fn [ak] (cu/dsl-list2 'wasm/i64-extend-i32-s (cu/dsl-list4 'wasm/i32-load t :offset (bit-shift-right ak 3))))
        inner (cu/dsl-list6 'wasm/if :- :i64 (d-field-lay-test cx env t (jw/call-arg node 1))
                            (rd (jw/ir-lit-int (jw/call-arg node 2)))
                            (if two
                              (cu/dsl-list6 'wasm/if :- :i64 (d-field-lay-test cx env t (jw/call-arg node 3))
                                            (rd (jw/ir-lit-int (jw/call-arg node 4)))
                                            (d-rung-field-slow cx node env t))
                              (d-rung-field-slow cx node env t)))]
    (cu/dsl-list3 'wasm/do
                  (cu/dsl-list3 'wasm/set! t (cu/pair-form (d-emit-as-boxed cx (jw/call-arg node 0) env host-type)))
                  (cu/dsl-list6 'wasm/if :- :i64
                                (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u t (int-form 65536)) 0
                                              (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u t (slab-end))
                                                            (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load t) 0)
                                                            0))
                                (cu/dsl-list6 'wasm/if :- :i64
                                              (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load8-u t :offset 256) 26)
                                              inner
                                              (d-rung-field-slow cx node env t))
                                (d-rung-field-slow cx node env t)))))

(defn d-rung-divmod-ab
  "w5-emit-rung-divmod's instructions over the two operand forms a b (jw/w5-emit-rung-divmod-tail after its operands; the
   second wave's cut of d-rung-divmod, so THE OUTER OP's feed, d-t1-over, builds the same form over T1's door — written
   2026-12-18, NOT BUILT, NOT TESTED): rem 62 · quot 63 · mod 64 over two longs (set-all! into s0 s1) — a zero divisor boxes
   both into the same row followed by `unreachable`; quot by -1 the wrapping negation; mod the rem plus the divisor when that
   rem is not zero and the signs differ"
  [cx node op a b]
  (let [s0 (rung-s cx 0) s1 (rung-s cx 1) s2 (rung-s cx 2) noff (jw/-wcoff node)]
    (when (< noff 0) (gap! "w5-emit-rung-divmod: the callee leaf"))
    (cu/dsl-list3 'wasm/do
                  (cu/dsl-list4 'wasm/set-all! (cu/vec-form (cu/dsl-list2 s0 s1)) a b)
                  (cu/dsl-list6 'wasm/if :- :i64 (cu/dsl-list2 'wasm/zero? s1)
                                (cu/dsl-list3 'wasm/do
                                              (cu/dsl-list2 'wasm/drop
                                                            (dcall-form cx (cu/dsl-list2 (d-box-local cx s0 (jw/w6-mt-long)) (d-box-local cx s1 (jw/w6-mt-long))) noff (jw/wu-fi-d2)))
                                              (cu/dsl-list1 'wasm/unreachable))
                                (cond
                                  (= op 63) (cu/dsl-list6 'wasm/if :- :i64 (cu/dsl-list3 'wasm/= s1 -1)
                                                          (cu/dsl-list3 'wasm/- 0 s0) (cu/dsl-list3 'wasm/div s0 s1))
                                  (= op 62) (cu/dsl-list3 'wasm/rem s0 s1)
                                  :else (cu/dsl-list3 'wasm/do
                                                      (cu/dsl-list3 'wasm/set! s2 (cu/dsl-list3 'wasm/rem s0 s1))
                                                      (cu/dsl-list6 'wasm/if :- :i64
                                                                    (cu/dsl-list3 'wasm/bit-or (cu/dsl-list2 'wasm/zero? s2)
                                                                                  (cu/dsl-list3 'wasm/= (cu/dsl-list3 'wasm/> s0 0) (cu/dsl-list3 'wasm/> s1 0)))
                                                                    s2 (cu/dsl-list3 'wasm/+ s2 s1))))))))

(defn d-rung-divmod
  "w5-emit-rung-divmod: d-rung-divmod-ab over the node's two operands at the rung's long, the first built first"
  [cx node env op]
  (when (< (jw/-wcoff node) 0) (gap! "w5-emit-rung-divmod: the callee leaf"))
  (let [a (d-emit-rung cx (jw/call-arg node 0) env (jw/w6-mt-long))
        b (d-emit-rung cx (jw/call-arg node 1) env (jw/w6-mt-long))]
    (d-rung-divmod-ab cx node op a b)))

(declare d-rung-minmax d-rung-length d-rung-boxed-long d-rung-addr d-rung-scan16 d-t1-door d-t1-over d-dbl-test)
(defn d-self-raw-call
  "jw/w5-emit-self-raw-call (THE INSTANCE'S SELF-CALL IN THE RUNG, type-system U2 §2.2 (d); written 2026-12-18, NOT BUILT,
   NOT TESTED): the instance being written, called over its arguments at their params' valtypes and its long read back
   raw — `(wasm/do (wasm/when (wasm/typed-self s0 fi sig arg…) (wasm/unreachable)) s0)`: vs.wasm.encode writes the
   typed-self form as the arguments, `call fi` and the payload set into the i64 scratch s0 with the tag left, the when
   as `if unreachable end` over that tag (the instance is written at tag 0), then s0. sig is the instance's own
   (jw/w5-typed-self-of), whose params are long at exactly the frame's guarded longs -> a form"
  [cx node env]
  (let [ts (jw/w5-typed-self-of (cx-mb cx)) fi (jw/w5-self-raw-fi env) s0 (rung-s cx 0)]
    (if (or (nil? ts) (not (= (nth ts 2) fi)) (not (= (count (nth (nth ts 1) 0)) (jw/w5-self-raw-n env))))
      (gap! "d-self-raw-call#0")
      (let [sig (nth ts 1) ps (nth sig 0)
            args (cu/form-range (count ps)
                                (fn [i] (let [a (jw/call-arg node i)]
                                          (if (= (nth ps i) "long") (d-emit-rung cx a env (jw/w6-mt-long)) (d-host-operand cx a env)))))
            tc (cu/dsl-list* 'wasm/typed-self (cu/form-concat (cu/dsl-list3 s0 fi sig) args))]
        (cu/dsl-list3 'wasm/do (cu/dsl-list3 'wasm/when tc (cu/dsl-list1 'wasm/unreachable)) s0)))))
(defn d-rung-call
  "w5-emit-rung-call"
  [cx node env]
  (let [op (jw/w5-rung-op node)]
    (cond
      (and (= op 0) (jw/w5-self-raw-call? node env)) (d-self-raw-call cx node env)   ;; THE INSTANCE'S SELF-CALL IN THE RUNG
      (= op 0) (d-rung-arr-aget cx node env)   ;; THE ARRAY EDGE (jw/w5-rung-call-mt classes no other op-0 call but that one)
      (= op 30) (d-rung-dbl-lit node)
      (= op 31) (d-rung-lng-lit node)
      (and (= op 2) (= (jw/ir-call-argc node) 1)) (d-rung-neg cx node env)
      (jw/w5-t1-door? node env) (d-t1-door cx node env op)   ;; T1's door (jw/w5-rung-fold-mt): a rung copy's accumulator feed
      (and (>= op 1) (<= op 3)) (d-rung-fold cx node env op)
      (or (= op 4) (= op 5)) (d-rung-step cx node env op)
      (and (>= op 6) (<= op 10)) (d-rung-unchecked cx node env op)
      (and (>= op 22) (<= op 29)) (d-rung-bit cx node env op)
      (and (>= op 32) (<= op 34)) (d-rung-int cx node env op)
      (and (>= op 35) (<= op 37)) (d-rung-count cx node env op)
      (and (>= op 62) (<= op 64)) (if (>= (jw/w5-t1-over-j node env) 0)   ;; THE OUTER OP: a rung copy's `(rem (* acc x) k)` feed
                                    (d-t1-over cx node env op)
                                    (d-rung-divmod cx node env op))
      (and (>= op 40) (<= op 47)) (d-rung-mmap cx node env op)
      (or (= op 60) (= op 61)) (d-rung-field cx node env)
      (or (= op 65) (= op 66)) (d-rung-minmax cx node env op)   ;; F3d
      (= op 67) (d-rung-length cx node env)                     ;; F3h: THE LENGTH READ IN THE RUNG
      (= op 68) (d-rung-addr cx node env)                         ;; OP68: rt-addr IN THE RUNG
      (= op 69) (d-rung-scan16 cx node env)                       ;; OP69: rt-scan16 IN THE RUNG (W9 Phase F)
      (and (>= op 70) (<= op 75)) (d-rung-exact cx node env op)   ;; unit N: THE EXACT FUNCTIONS IN THE RUNG
      (= op 76) (d-rung-ddiv cx node env)                         ;; unit N: THE DOUBLE EDGE
      (= op 77) (d-rung-todbl cx node env)
      :else (gap! "w5-emit-rung-call: an op the rung does not carry"))))

(defn d-emit-rung
  "w5-emit-rung: a rung node's raw value form at class target — a literal long, a local, a rung call, an `if` of rung arms"
  [cx node env target]
  (if (= (jw/w5-rung-mt node env) target)
    (let [tn (jw/ir-type-key node)]
      (cond
        (= tn 0x4e4c4954) (cu/dsl-list2 'wasm/i64-extend-i32-s (int-form (jw/ir-lit-int node)))
        (= tn 0x4e4c4f43) (let [l (lsym (jw/w5-rung-local-index (cx-mb cx) node env))]
                            ;; THE DOUBLE PARAMETER (jit_wasm.vs): its alias holds the Double's bits
                            (if (jw/w5-guard-dbl-param? env (jw/ir-local-slot node)) (cu/dsl-list2 'wasm/f64-reinterpret-i64 l) l))
        (= tn 0x4e43414c) (d-rung-call cx node env)
        (and (= tn 0x4e494620) (jw/w5-charcode-dispatch-str? node env)) (d-rung-charcode cx (jw/ir-if-else node) env)   ;; THE STRING EDGE
        (= tn 0x4e494620) (cu/dsl-list6 'wasm/if :- (vt-kw (jw/w6-valtype target)) (d-emit-test cx (jw/ir-if-test node) env)
                                        (cond
                                          (jw/w5-rung-noret? (jw/ir-if-then node)) (d-rung-noret cx (jw/ir-if-then node) env)   ;; THE ARM THAT NEVER RETURNS
                                          (= (jw/w5-rung-mt (jw/ir-if-then node) env) target) (d-emit-rung cx (jw/ir-if-then node) env target)
                                          :else (d-rung-boxed-long cx (jw/ir-if-then node) env))   ;; THE SERVED SHAPE IN THE RUNG (F3h)
                                        (if (jw/w5-rung-noret? (jw/ir-if-else node))
                                          (d-rung-noret cx (jw/ir-if-else node) env)
                                          (d-emit-rung cx (jw/ir-if-else node) env target)))
        (= tn 0x4e4c4554) (d-rung-let cx node env target)   ;; jw/w5-emit-rung-let: an elided let
        (= tn 0x4e494e54) (d-rung-charcode cx node env)     ;; jw/w5-emit-rung-charcode: (.charCodeAt s i)
        (= tn 0x4e4c5020) (cu/pair-form (d-emit-loop-at cx node env target))   ;; jw/w5-loop-rung-mt: a loop of rung exits
        :else (gap! "w5-emit-rung: a node the rung does not carry")))
    (gap! "w5-emit-rung: the operand's class is not the target's")))

(defn d-rung-noret
  "jw/w5-emit-rung-noret: an `if` arm that never returns (jw/w5-rung-if-mt) — the call, its value dropped, then `unreachable`"
  [cx node env]
  (cu/dsl-list3 'wasm/do (cu/dsl-list2 'wasm/drop (cu/pair-form (d-emit-typed cx node env))) (cu/dsl-list1 'wasm/unreachable)))

(defn d-box-rung
  "jw/w5-emit-box-rung: the rung value form v of class et as a slab offset — a Double by r.bf then vs.core/num-double (v read once);
   a long set into the i64 scratch s0 and boxed from it (d-box-local)"
  [cx v et]
  (if (vs.analyzer/ty-double? et)
    (let [noff (jw/wasm-intern-str "vs.core/num-double")]
      (if (< noff 0)
        (gap! "w5-emit-box-rung: the num-double leaf")
        (dcall-form cx (cu/dsl-list1 (call-fi cx (jw/wh-fi-box-f64) (cu/dsl-list1 v))) noff (jw/wu-fi-d1))))
    (let [s0 (rung-s cx 0)]
      (cu/dsl-list3 'wasm/do (cu/dsl-list3 'wasm/set! s0 v) (d-box-local cx s0 (jw/w6-mt-long))))))

(defn d-rung-boxed
  "jw/w5-emit-rung-boxed (K8, c-speed U2.1): a rung value op met where a slab offset is wanted (jw/w5-rung-boxed?) — raw at its class,
   its answer boxed once -> [form host]"
  [cx node env]
  (let [c (jw/w5-rung-mt node env)]
    (cu/pair (d-box-rung cx (d-emit-rung cx node env c) c) host-type)))

(declare d-guard-test-one)
(defn- d-unbox-q "jw/w5-emit-unbox-q: the i32 local q's Long as an i64 (q passed $i32p)" [lq]
  (cu/dsl-list6 'wasm/if :- :i64 (cu/dsl-list3 'wasm/<u lq (int-form 65536))
                (cu/dsl-list2 'wasm/i64-extend-i32-u lq)
                (cu/dsl-list2 'wasm/i64-extend-i32-s (cu/dsl-list4 'wasm/i32-load lq :offset 16))))
(defn d-rung-charcode
  "jw/w5-emit-rung-charcode: (.charCodeAt s i) as a long — the index first (a rung long into s1, s2 1; or an offset into q, unboxed when it is a
   Long in i32), then the target into s0; a STRING_LEAF target inside the slab with a Long index reads its byte (-1 past either end), every
   other case the host call h.ic1 with its Long answer unboxed"
  [cx node env]
  (let [mb (cx-mb cx) s0 (rung-s cx 0) s1 (rung-s cx 1) s2 (rung-s cx 2) noff (jw/-w6noff node) ix (jw/interop-arg node 0)
        qi (jw/w5-i32-scratch mb env) rung-ix (vs.analyzer/ty-long? (jw/w5-rung-mt ix env))]
    (when (or (not (jw/host-abi mb)) (< noff 0) (< qi 0)) (gap! "w5-emit-rung-charcode: not a host-ABI frame with an i32 scratch"))
    (let [lq (lsym qi)
          w0 (cu/dsl-list2 'wasm/i32-wrap-i64 s0)
          set-ix (if rung-ix
                   (cu/dsl-list3 'wasm/do (cu/dsl-list3 'wasm/set! s1 (d-emit-rung cx ix env (jw/w6-mt-long))) (cu/dsl-list3 'wasm/set! s2 1))
                   (cu/dsl-list4 'wasm/do
                                 (cu/dsl-list3 'wasm/set! lq (d-host-operand cx ix env))
                                 (cu/dsl-list3 'wasm/set! s2 (cu/dsl-list2 'wasm/i64-extend-i32-u (d-guard-test-one qi)))
                                 (cu/dsl-list3 'wasm/set! s1 (cu/dsl-list6 'wasm/if :- :i64 (cu/dsl-list2 'wasm/zero? s2) 0 (d-unbox-q lq)))))
          fast? (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list2 'wasm/zero? s2) 0
                              (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u w0 (int-form 65536)) 0
                                            (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u w0 (slab-end)) 0
                                                          (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load w0) -1684234958))))
          byte (cu/dsl-list6 'wasm/if :- :i64
                             (cu/dsl-list3 'wasm/<u s1 (cu/dsl-list2 'wasm/i64-extend-i32-u (cu/dsl-list4 'wasm/i32-load w0 :offset 16)))
                             (cu/dsl-list2 'wasm/i64-extend-i32-u
                                           (cu/dsl-list4 'wasm/i32-load8-u (cu/dsl-list3 'wasm/+ w0 (cu/dsl-list2 'wasm/i32-wrap-i64 s1)) :offset 24))
                             -1)
          slow (cu/dsl-list3 'wasm/do
                             (cu/dsl-list3 'wasm/set! lq (call-fi cx (jw/wh-fi-ic1)
                                                                  (cu/dsl-list3 w0 noff (if rung-ix (d-box-local cx s1 (jw/w6-mt-long)) lq))))
                             (cu/dsl-list6 'wasm/if :- :i64 (d-guard-test-one qi) (d-unbox-q lq) -1))]
      (cu/dsl-list4 'wasm/do set-ix
                    (cu/dsl-list3 'wasm/set! s0 (cu/dsl-list2 'wasm/i64-extend-i32-u (d-host-operand cx (jw/ir-interop-target node) env)))
                    (cu/dsl-list6 'wasm/if :- :i64 fast? byte slow)))))

(defn d-rung-minmax
  "w5-emit-rung-minmax: F3d — (min a b) 65 / (max a b) 66 over two longs: set-all! into s0 s1, then one select (a when a < b / a > b,
   else b)"
  [cx node env op]
  (let [s0 (rung-s cx 0) s1 (rung-s cx 1)]
    (cu/dsl-list3 'wasm/do
                  (cu/dsl-list4 'wasm/set-all! (cu/vec-form (cu/dsl-list2 s0 s1))
                                (d-emit-rung cx (jw/call-arg node 0) env (jw/w6-mt-long)) (d-emit-rung cx (jw/call-arg node 1) env (jw/w6-mt-long)))
                  (cu/dsl-list4 'wasm/select s0 s1 (cu/dsl-list3 (if (= op 65) 'wasm/< 'wasm/>) s0 s1)))))

(defn d-rung-length
  "w5-emit-rung-length: F3h, THE LENGTH READ IN THE RUNG (jit_wasm.vs) — (count x) at a rung target: the row by name
   over the boxed operand, its answer read as the long. THE COUNT READ'S RAW ROW: a vs.core/char-count read
   (jw/w5-length-raw-off) holds the operand in t, calls vs.core/rt-count-raw, keeps its answer extended into s0 when
   >= 0, and calls char-count only on -1"
  [cx node env]
  (let [t (lsym (jw/w5-mmap-scratch (cx-mb cx)))
        noff (jw/-wcoff node)
        roff (jw/w5-length-raw-off node)
        x (cu/pair-form (d-emit-as-boxed cx (jw/call-arg node 0) env host-type))]
    (if (< noff 0)
      (gap! "w5-emit-rung-length: the callee leaf")
      (if (< roff 0)
        (cu/dsl-list3 (quote wasm/do)
                      (cu/dsl-list3 (quote wasm/set!) t (dcall-form cx (cu/dsl-list1 x) noff (jw/wu-fi-d1)))
                      (d-lng-of t))
        (let [s0 (rung-s cx 0)
              raw (cu/dsl-list2 'wasm/i64-extend-i32-s (dcall-form cx (cu/dsl-list1 t) roff (jw/wu-fi-d1)))
              miss (cu/dsl-list3 'wasm/do
                                 (cu/dsl-list3 'wasm/set! t (dcall-form cx (cu/dsl-list1 t) noff (jw/wu-fi-d1)))
                                 (d-lng-of t))]
          (cu/dsl-list3 'wasm/do
                        (cu/dsl-list3 'wasm/set! t x)
                        (cu/dsl-list6 'wasm/if :- :i64 (cu/dsl-list3 'wasm/>= (cu/dsl-list3 'wasm/local-tee s0 raw) 0)
                                      s0 miss)))))))

(defn d-rung-scan16 [cx node env]
  ;; (vs.core/rt-scan16 base ws we C) — rung op 69 (W9 Phase F), jit_wasm.vs's
  ;; w5-emit-rung-scan16 in DSL form: s2 = base, s0 = the cursor (and the result),
  ;; s1 = we, numbox+1 = the i32 mask holder, the frame's last local (jw/w5-v128-local)
  ;; = the splatted needle. The tail is W9 §2.3's: an overlapping final window when the
  ;; window is at least 16 long, else a scalar finish. One deliberate spelling
  ;; difference from the twin: the overlap mask shift rides the unambiguous i64 shift
  ;; (extend / shr-u / wrap around m32) rather than the type-polymorphic i32 form.
  (let [mb (cx-mb cx) s0 (rung-s cx 0) s1 (rung-s cx 1) s2 (rung-s cx 2)
        m32 (lsym (+ (jw/numbox-scratch mb) 1)) vl (lsym (jw/w5-v128-local mb env))
        ;; each operand emitted as a proven long (0xF2), as the twin's w5-emit-rung does; ws, we and C are used again in
        ;; the tail — the twin re-emits them there ("recompute, pure"), and a DSL form used twice is emitted twice
        arg0 (d-emit-rung cx (jw/call-arg node 0) env (jw/w6-mt-long)) arg1 (d-emit-rung cx (jw/call-arg node 1) env (jw/w6-mt-long))
        arg2 (d-emit-rung cx (jw/call-arg node 2) env (jw/w6-mt-long)) arg3 (d-emit-rung cx (jw/call-arg node 3) env (jw/w6-mt-long))]
    (cu/dsl-list* 'wasm/do
      [(cu/dsl-list5 'wasm/set-all! (cu/vec-form (cu/dsl-list3 s2 s0 s1)) arg0 arg1 arg2)
       (cu/dsl-list3 'wasm/set! vl (cu/dsl-list2 'wasm/i8x16-splat (cu/dsl-list2 'wasm/i32-wrap-i64 arg3)))
       (cu/dsl-list* 'wasm/block
         ['s16-done
          (cu/dsl-list3 'wasm/block 's16-totail
            (cu/dsl-list* 'wasm/loop
              ['s16-lp
               (cu/dsl-list3 'wasm/br-if 's16-totail (cu/dsl-list3 'wasm/> (cu/dsl-list3 'wasm/+ s0 16) s1))
               (cu/dsl-list3 'wasm/set! m32 (cu/dsl-list2 'wasm/i8x16-bitmask (cu/dsl-list3 'wasm/i8x16-eq (cu/dsl-list2 'wasm/v128-load (cu/dsl-list3 'wasm/+ s2 s0)) vl)))
               (cu/dsl-list4 'wasm/when (cu/dsl-list2 'wasm/zero? m32) (cu/dsl-list3 'wasm/set! s0 (cu/dsl-list3 'wasm/+ s0 16)) (cu/dsl-list2 'wasm/br 's16-lp))
               (cu/dsl-list3 'wasm/set! s0 (cu/dsl-list3 'wasm/+ s0 (cu/dsl-list2 'wasm/i64-extend-i32-u (cu/dsl-list2 'wasm/i32-ctz m32))))
               (cu/dsl-list2 'wasm/br 's16-done)]))
          (cu/dsl-list3 'wasm/when (cu/dsl-list3 'wasm/< s0 s1)
            (cu/dsl-list6 'wasm/if :- :none (cu/dsl-list3 'wasm/>= (cu/dsl-list3 'wasm/- arg2 arg1) 16)
              (cu/dsl-list* 'wasm/do
                [(cu/dsl-list3 'wasm/set! m32 (cu/dsl-list2 'wasm/i8x16-bitmask (cu/dsl-list3 'wasm/i8x16-eq (cu/dsl-list2 'wasm/v128-load (cu/dsl-list3 'wasm/+ s2 (cu/dsl-list3 'wasm/- s1 16))) vl)))
                 (cu/dsl-list3 'wasm/set! m32 (cu/dsl-list2 'wasm/i32-wrap-i64 (cu/dsl-list3 'wasm/shr-u (cu/dsl-list2 'wasm/i64-extend-i32-u m32) (cu/dsl-list3 'wasm/- s0 (cu/dsl-list3 'wasm/- s1 16)))))
                 (cu/dsl-list6 'wasm/if :- :none (cu/dsl-list2 'wasm/zero? m32)
                   (cu/dsl-list3 'wasm/set! s0 s1)
                   (cu/dsl-list3 'wasm/set! s0 (cu/dsl-list3 'wasm/+ s0 (cu/dsl-list2 'wasm/i64-extend-i32-u (cu/dsl-list2 'wasm/i32-ctz m32)))))])
              (cu/dsl-list3 'wasm/block 's16-sdone
                (cu/dsl-list* 'wasm/loop
                  ['s16-slp
                   (cu/dsl-list4 'wasm/when (cu/dsl-list3 'wasm/>= s0 s1) (cu/dsl-list3 'wasm/set! s0 s1) (cu/dsl-list2 'wasm/br 's16-sdone))
                   (cu/dsl-list3 'wasm/br-if 's16-sdone (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i64-extend-i32-u (cu/dsl-list2 'wasm/i32-load8-u (cu/dsl-list3 'wasm/+ s2 s0))) arg3))
                   (cu/dsl-list3 'wasm/set! s0 (cu/dsl-list3 'wasm/+ s0 1))
                   (cu/dsl-list2 'wasm/br 's16-slp)]))))])
       s0])))

(defn d-rung-addr
  "w5-emit-rung-addr: OP68, rt-addr IN THE RUNG (jit_wasm.vs) — (vs.core/rt-addr x) at a rung target: the row by name
   over the boxed operand, its answer read as the long"
  [cx node env]
  (let [t (lsym (jw/w5-mmap-scratch (cx-mb cx)))
        noff (jw/-wcoff node)]
    (if (< noff 0)
      (gap! "w5-emit-rung-addr: the callee leaf")
      (cu/dsl-list3 (quote wasm/do)
                    (cu/dsl-list3 (quote wasm/set!) t
                                  (dcall-form cx (cu/dsl-list1 (cu/pair-form (d-emit-as-boxed cx (jw/call-arg node 0) env host-type)))
                                              noff (jw/wu-fi-d1)))
                    (d-lng-of t)))))

(defn d-rung-boxed-long
  "w5-emit-rung-boxed-long: THE SERVED SHAPE IN THE RUNG (F3h, jit_wasm.vs w5-served-long-if?) — a boxed node's answer held to a Long
   (vs.core/rt-long-of) and read as the long"
  [cx node env]
  (let [t (lsym (jw/w5-mmap-scratch (cx-mb cx)))
        noff (jw/wasm-intern-str "vs.core/rt-long-of")]
    (if (< noff 0)
      (gap! "w5-emit-rung-boxed-long: the rt-long-of leaf")
      (cu/dsl-list3 (quote wasm/do)
                    (cu/dsl-list3 (quote wasm/set!) t
                                  (dcall-form cx (cu/dsl-list1 (cu/pair-form (d-emit-as-boxed cx node env host-type)))
                                              noff (jw/wu-fi-d1)))
                    (d-lng-of t)))))

(defn d-rung-long-door
  "w5-emit-rung-long-door: F3f, THE LONG BINDING EDGE — (vs.core/num-long x) over an operand the rung does not class long: x boxed into
   the derived i32 scratch; a Long in i32 ($i32p) unboxed in place, else the num-long row by name over the box and its Long answer read
   as the long. An x that is a typed site with a long result takes the door's tag (d-door-x, U2 step 5b)"
  [cx node env]
  (let [ti (jw/w5-mmap-scratch (cx-mb cx)) t (lsym ti)
        noff (jw/-wcoff node)]
    (if (< noff 0)
      (gap! "w5-emit-rung-long-door: the callee leaf")
      (d-door-x cx (jw/call-arg node 0) env 0x7e ti
                (cu/dsl-list6 'wasm/if :- :i64 (d-guard-test-one ti)
                              (d-unbox-q t)
                              (cu/dsl-list3 (quote wasm/do)
                                            (cu/dsl-list3 (quote wasm/set!) t (dcall-form cx (cu/dsl-list1 t) noff (jw/wu-fi-d1)))
                                            (d-lng-of t)))))))

(defn d-rung-bit-door
  "w5-emit-rung-bit-door: THE BIT DOOR (VS_F3i) — a bit op's operand the rung does not class long: boxed into the derived i32 scratch; a
   Long in i32 ($i32p) unboxed in place, else the num-bnot row by name over the box (the tower's bitl: a Long past i32 answers its
   complement, any other operand throws the bit op's own exception), its Long answer read as the long and complemented back"
  [cx a env]
  (let [ti (jw/w5-mmap-scratch (cx-mb cx)) t (lsym ti)
        noff (jw/wasm-intern-str "vs.core/num-bnot")]
    (if (< noff 0)
      (gap! "w5-emit-rung-bit-door: the num-bnot leaf")
      (cu/dsl-list3 (quote wasm/do)
                    (cu/dsl-list3 (quote wasm/set!) t (cu/pair-form (d-emit-as-boxed cx a env host-type)))
                    (cu/dsl-list6 'wasm/if :- :i64 (d-guard-test-one ti)
                                  (d-unbox-q t)
                                  (cu/dsl-list3 (quote wasm/do)
                                                (cu/dsl-list3 (quote wasm/set!) t (dcall-form cx (cu/dsl-list1 t) noff (jw/wu-fi-d1)))
                                                (cu/dsl-list3 'wasm/bit-xor (d-lng-of t) -1)))))))
(defn d-bit-operand
  "w5-emit-rung-bit-operand: a bit op's operand — raw when the rung classes it long, else THE BIT DOOR"
  [cx a env]
  (if (vs.analyzer/ty-long? (jw/w5-rung-mt a env)) (d-emit-rung cx a env (jw/w6-mt-long)) (d-rung-bit-door cx a env)))

;; ══ THE NUMBER BOXES READ IN PLACE, THE DOUBLE DOOR (type-system unit N, pair 2) — the DSL twins of jit_wasm.vs's
;; w5-emit-lngbox-test / w5-emit-f64box-test / w5-emit-rung-dbl-door, form for form (the words read are the kernel's:
;; program_runtime.vs "UP1 A2 slice 2 — a program's LONG and DOUBLE") ═══════════════════════════════════════════════════════

(defn d-lngbox-test
  "w5-emit-lngbox-test: the i32 local t (not $i32p) holds a Long the door reads in place, a raw 0/1 — inside the slab, the FLOAT64
   key, and either the LONG mark, or no UPA2 mark and a double that is in [-2^53, 2^53), integral, and not -0.0 (its high word)"
  [t]
  (let [x (cu/dsl-list4 'wasm/f64-load t :offset 16)]
    (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u t (int-form 65536))
                  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u t (slab-end))
                                (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load t) -151587082)
                                              (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load t :offset 8) (int-form 843141205))
                                                            (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load t :offset 12) (int-form 543649388))
                                                            (cu/dsl-list3 'wasm/bit-and
                                                                          (cu/dsl-list3 'wasm/bit-and
                                                                                        (cu/dsl-list2 'wasm/zero? (cu/dsl-list3 'wasm/shr-u (cu/dsl-list3 'wasm/+ (cu/dsl-list2 'wasm/i64-trunc-sat-f64-s x) (d-pow2 53)) 54))
                                                                                        (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/f64-trunc x) x))
                                                                          (cu/dsl-list3 'wasm/not= (cu/dsl-list4 'wasm/i32-load t :offset 20) (- -2147483647 1))))
                                              0)
                                0)
                  0)))

(defn d-f64box-test
  "w5-emit-f64box-test: the i32 local t (not $i32p) is a FLOAT64 block whose double @+16 is its (double x) — inside the slab, the
   FLOAT64 key, not a BIGF — a raw 0/1"
  [t]
  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u t (int-form 65536))
                (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u t (slab-end))
                              (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load t) -151587082)
                                            (cu/dsl-list2 'wasm/zero?
                                                          (cu/dsl-list3 'wasm/bit-and
                                                                        (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load t :offset 8) (int-form 843141205))
                                                                        (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load t :offset 12) (int-form 543648098))))
                                            0)
                              0)
                0))

(defn d-rung-dbl-door
  "w5-emit-rung-dbl-door: THE DOUBLE DOOR — the operand a, which the rung does not class, as the f64 its op needs: boxed into the
   derived i32 scratch t; a Long in i32 ($i32p) unboxed and converted; else, unless t is a FLOAT64 block read in place
   (d-f64box-test), the num-double row by name over the box, its FLOAT64 answer into t; then the double @+16"
  [cx a env]
  (let [ti (jw/w5-mmap-scratch (cx-mb cx)) t (lsym ti)
        noff (jw/wasm-intern-str "vs.core/num-double")]
    (if (< noff 0)
      (gap! "w5-emit-rung-dbl-door: the num-double leaf")
      (cu/dsl-list3 (quote wasm/do)
                    (cu/dsl-list3 (quote wasm/set!) t (cu/pair-form (d-emit-as-boxed cx a env host-type)))
                    (cu/dsl-list6 'wasm/if :- :f64 (d-guard-test-one ti)
                                  (cu/dsl-list2 'wasm/f64-convert-i64 (d-unbox-q t))
                                  (cu/dsl-list3 (quote wasm/do)
                                                (cu/dsl-list3 'wasm/when (cu/dsl-list2 'wasm/zero? (d-f64box-test t))
                                                              (cu/dsl-list3 (quote wasm/set!) t (dcall-form cx (cu/dsl-list1 t) noff (jw/wu-fi-d1))))
                                                (cu/dsl-list4 'wasm/f64-load t :offset 16)))))))

(defn d-rung-let
  "jw/w5-emit-rung-let: an elided let as a rung value — each binding set at its own type, then the body raw at target"
  [cx node env target]
  (let [mb (cx-mb cx) nb (jw/nbinds node)
        r (loop [i 0 e env acc (cu/dsl-list0)]
            (if (< i nb)
              (let [slot (jw/ir-bind-slot node i) init (jw/bind-init node i) mt (jw/w5-binding-mt init slot e)]
                (recur (inc i) (jw/w5-env-put e slot mt)
                       (cu/form-conj acc (cu/dsl-list3 'wasm/set! (lsym (jw/windex mb slot)) (cu/pair-form (d-emit-as cx init e mt))))))
              [e acc]))]
    (cu/dsl-list* 'wasm/do (cu/form-conj (nth r 1) (d-emit-rung cx (jw/ir-body node) (nth r 0) target)))))

(defn d-rung-eq-door
  "w5-emit-rung-eq-door: THE EQ DOOR (unit N, pair 2; jw/w5-rung-test? ops 15 / 16) — `(= x L)` / `(not= x L)`, either order, L a
   rung long, x an operand the rung does not class. Both operands pushed in their order — x boxed, L raw — then set (x into the
   derived i32 scratch t, L into s0: wasm/set-all!); a Long in i32 ($i32p) or a Long box read in place (d-lngbox-test) compared
   as an i64, anything else the node's own row over the two boxes in operand order, its boolean read through u.tr"
  [cx test env op]
  (let [a (jw/call-arg test 0) b (jw/call-arg test 1)
        xa (< (jw/w5-rung-mt a env) 0)
        ti (jw/w5-mmap-scratch (cx-mb cx)) t (lsym ti) s0 (rung-s cx 0)
        noff (jw/-wcoff test)
        cmp (if (= op 15) 'wasm/= 'wasm/not=)]
    (if (< noff 0)
      (gap! "w5-emit-rung-eq-door: the callee leaf")
      (cu/dsl-list3 (quote wasm/do)
                    (if xa
                      (cu/dsl-list4 'wasm/set-all! (cu/vec-form (cu/dsl-list2 t s0))
                                    (cu/pair-form (d-emit-as-boxed cx a env host-type)) (d-emit-rung cx b env (jw/w6-mt-long)))
                      (cu/dsl-list4 'wasm/set-all! (cu/vec-form (cu/dsl-list2 s0 t))
                                    (d-emit-rung cx a env (jw/w6-mt-long)) (cu/pair-form (d-emit-as-boxed cx b env host-type))))
                    (cu/dsl-list6 'wasm/if :- :i32 (d-guard-test-one ti)
                                  (cu/dsl-list3 cmp (d-unbox-q t) s0)
                                  (cu/dsl-list6 'wasm/if :- :i32 (d-lngbox-test t)
                                                (cu/dsl-list3 cmp (d-lng-of t) s0)
                                                (call-fi cx (jw/wu-fi-tr)
                                                         (cu/dsl-list1 (dcall-form cx (if xa
                                                                                        (cu/dsl-list2 t (d-box-local cx s0 (jw/w6-mt-long)))
                                                                                        (cu/dsl-list2 (d-box-local cx s0 (jw/w6-mt-long)) t))
                                                                                   noff (jw/wu-fi-d2))))))))))

(defn d-rung-cmp
  "w5-emit-rung-cmp: a fused two-operand test — both long: the i64 compare (11 lt 12 gt 13 le 14 ge 15 eq 16 ne); a Double in the mix:
   both operands as f64 (a long converted), the f64 compare. 78 (unit N): (== a b), eq in either class. Pair 2: an operand the
   rung does not class (jw/w5-rung-test? admits it for 15 / 16 only) is THE EQ DOOR"
  [cx test env op]
  (let [a (jw/call-arg test 0) b (jw/call-arg test 1) ca (jw/w5-rung-mt a env) cb (jw/w5-rung-mt b env)]
    (if (or (< ca 0) (< cb 0))
      (d-rung-eq-door cx test env op)
      (let [x (d-emit-rung cx a env ca) y (d-emit-rung cx b env cb)]
        (if (and (vs.analyzer/ty-long? ca) (vs.analyzer/ty-long? cb))
          (cu/dsl-list3 (cond (= op 11) 'wasm/< (= op 12) 'wasm/> (= op 13) 'wasm/<= (= op 14) 'wasm/>= (= op 15) 'wasm/= (= op 78) 'wasm/= :else 'wasm/not=) x y)
          (cu/dsl-list3 (cond (= op 11) 'wasm/< (= op 12) 'wasm/> (= op 13) 'wasm/<= (= op 78) 'wasm/= :else 'wasm/>=)
                        (if (vs.analyzer/ty-long? ca) (cu/dsl-list2 'wasm/f64-convert-i64 x) x)
                        (if (vs.analyzer/ty-long? cb) (cu/dsl-list2 'wasm/f64-convert-i64 y) y)))))))

(defn d-rung-pred
  "w5-emit-rung-pred: a fused one-operand test — 17 zero? 18 pos? 19 neg? over a long / Double, 20 even? 21 odd? over a long"
  [cx test env op]
  (let [a (jw/call-arg test 0) c (jw/w5-rung-mt a env) x (d-emit-rung cx a env c)]
    (if (vs.analyzer/ty-long? c)
      (cond (= op 17) (cu/dsl-list2 'wasm/zero? x)
            (= op 18) (cu/dsl-list3 'wasm/> x 0)
            (= op 19) (cu/dsl-list3 'wasm/< x 0)
            (= op 20) (cu/dsl-list2 'wasm/zero? (cu/dsl-list3 'wasm/bit-and x 1))
            :else (cu/dsl-list2 'wasm/i32-wrap-i64 (cu/dsl-list3 'wasm/bit-and x 1)))
      (cu/dsl-list3 (cond (= op 17) 'wasm/= (= op 18) 'wasm/> :else 'wasm/<) x (cu/dsl-list2 'wasm/f64-const "0")))))

(defn d-rung-test
  "w5-emit-rung-test: the fused test's raw 0/1 i32 form — F3f's nil? / reduced? of a rung number its operand dropped, then 0;
   OP68's int? of a rung long its operand dropped, then 1"
  [cx test env]
  (if (jw/w5-rung-nilfold? test env)
    (let [a (jw/call-arg test 0)]
      (cu/dsl-list3 'wasm/do (cu/dsl-list2 'wasm/drop (d-emit-rung cx a env (jw/w5-rung-mt a env))) 0))
    (if (jw/w5-rung-intfold? test env)
      (let [a (jw/call-arg test 0)]
        (cu/dsl-list3 'wasm/do (cu/dsl-list2 'wasm/drop (d-emit-rung cx a env (jw/w5-rung-mt a env))) 1))
      (let [op (jw/w5-rung-op test)]
        (if (or (<= op 16) (= op 78)) (d-rung-cmp cx test env op) (d-rung-pred cx test env op))))))


;; ══ REGION the parameter edge (jit_wasm.vs THE PARAMETER EDGE — emission; this is its DSL twin, form for form) ═════════════════
;; The frame's entry: a test of every guarded parameter against the tower's Long-in-i32 predicate, then the rung body (the parameters unboxed into their
;; i64 aliases, the body-local range remapped to its copy) or the boxed body. The analysis (jw/w5-guard-mask, -k, -has?, -rank, -on, the remap on / off) is
;; the emitter's own.

(defn d-guard-test-one
  "w5-emit-guard-test-one: parameter p holds a Long in i32 ($i32p) — 0 (nil) no · below 65536 a raw scalar, yes · at or past the slab's end no · else the
   INT32 box's type key; the load runs only inside the slab"
  [p]
  (let [lp (lsym p)]
    (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list2 'wasm/zero? lp)
                  0
                  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u lp (int-form 65536))
                                1
                                (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u lp (slab-end))
                                              0
                                              (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load lp) -791621423))))))

(defn d-guard-test-str
  "w5-emit-guard-test-str: THE STRING EDGE's test of parameter p — a STRING_LEAF inside the slab"
  [p]
  (let [lp (lsym p)]
    (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u lp (int-form 65536))
                  0
                  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u lp (slab-end))
                                0
                                (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load lp) -1684234958)))))

(defn d-guard-test-arr
  "w5-emit-guard-test-arr: THE ARRAY EDGE's test of parameter p — a builder (d-acc-test) whose class word @+4 is cls (1 i64, 2 f64)"
  [p cls]
  (let [lp (lsym p)]
    (cu/dsl-list6 'wasm/if :- :i32 (d-acc-test lp) (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load lp :offset 4) cls) 0)))

(defn d-guard-test-dbl
  "w5-emit-guard-test-dbl: THE DOUBLE PARAMETER's test of parameter p — not a Long in any representation (d-long-test), then a
   FLOAT64 box that is not LONG-marked (d-dbl-test)"
  [p]
  (let [lp (lsym p)]
    (cu/dsl-list6 'wasm/if :- :i32 (d-long-test lp) 0 (d-dbl-test lp))))

(defn d-guard-test-f
  "w5-emit-guard-test-f: the AND of the tests of every guarded parameter, in parameter order — a long (mask), a string (smask), an
   i64 array (amask), an f64 array (dmask) or a Double (fmask, THE DOUBLE PARAMETER)"
  [mask smask amask dmask fmask]
  (loop [p 0 t nil]
    (if (< p 8)
      (recur (inc p) (if (or (jw/w5-guard-has? mask p) (jw/w5-guard-has? smask p) (jw/w5-guard-has? amask p) (jw/w5-guard-has? dmask p)
                             (jw/w5-guard-has? fmask p))
                       (let [g (cond (jw/w5-guard-has? mask p) (d-guard-test-one p)
                                     (jw/w5-guard-has? smask p) (d-guard-test-str p)
                                     (jw/w5-guard-has? amask p) (d-guard-test-arr p 1)
                                     (jw/w5-guard-has? dmask p) (d-guard-test-arr p 2)
                                     :else (d-guard-test-dbl p))]
                         (if (nil? t) g (cu/dsl-list3 'wasm/bit-and t g)))
                       t))
      t)))

(defn d-guard-test
  "w5-emit-guard-test: d-guard-test-f with no double parameter"
  [mask smask amask dmask]
  (d-guard-test-f mask smask amask dmask 0))

(defn d-guard-unbox-one
  "w5-emit-guard-unbox-one: alias local a := parameter p's long (a raw scalar zero-extends, an INT32 box's payload sign-extends)"
  [p a]
  (let [lp (lsym p)]
    (cu/dsl-list3 'wasm/set! (lsym a)
                  (cu/dsl-list6 'wasm/if :- :i64 (cu/dsl-list3 'wasm/<u lp (int-form 65536))
                                (cu/dsl-list2 'wasm/i64-extend-i32-u lp)
                                (cu/dsl-list2 'wasm/i64-extend-i32-s (cu/dsl-list4 'wasm/i32-load lp :offset 16))))))

(defn d-guard-unbox-dbl
  "w5-emit-guard-unbox-dbl: alias local a := the bits of parameter p's Double (the FLOAT64 box's payload at +16, as an i64)"
  [p a]
  (cu/dsl-list3 'wasm/set! (lsym a) (cu/dsl-list4 'wasm/i64-load (lsym p) :offset 16)))

(defn d-guarded-parts
  "d-guarded-body's parts, [sets rung boxed noted?]: the aliases' sets, the rung body (framed first, under the remap) and the boxed
   body (the remap cleared first), each a host offset. The rung body is walked under THE RAW INSTANCE'S WATCH of slots (nil: no
   watch; jit_wasm.vs w5-typed-raw-watch!), and noted? says whether it read a watched parameter as its boxed argument"
  [cx irfn env slots]
  (let [mb (cx-mb cx) mask (jw/w5-guard-mask env) nb (jw/numbox-scratch mb)
        fmask (jw/w5-guard-fmask env) am (bit-or mask fmask)   ;; THE DOUBLE PARAMETER: its alias ranks with the longs'
        sets (loop [p 0 a (cu/acc)]
               (if (< p 8)
                 (recur (inc p) (cond (jw/w5-guard-has? mask p)
                                      (cu/acc+ a (d-guard-unbox-one p (+ (+ nb 5) (jw/w5-guard-rank am p))))
                                      (jw/w5-guard-has? fmask p)
                                      (cu/acc+ a (d-guard-unbox-dbl p (+ (+ nb 5) (jw/w5-guard-rank am p))))
                                      :else a))
                 a))
        rung (do (jw/w5-guard-remap-on mb (jw/param-count irfn) (jw/w5-guard-k env))
                 (jw/w5-typed-raw-watch! slots)
                 (cu/pair-form (d-emit-as cx (jw/ir-body irfn) (jw/w5-guard-on env) host-type)))
        noted (jw/w5-typed-raw-noted?)
        boxed (do (jw/w5-typed-raw-watch! nil)
                  (jw/w5-guard-remap-off mb)
                  (cu/pair-form (d-emit-as cx (jw/ir-body irfn) env host-type)))]
    [sets rung boxed noted]))

(defn d-guarded-if
  "w5-emit-guarded: the guarded frame's body from its parts (d-guarded-parts) — the test, then the rung body (aliases set, the
   local range remapped) or the boxed body"
  [env gp]
  (cu/dsl-list6 'wasm/if :- :i32 (d-guard-test-f (jw/w5-guard-mask env) (jw/w5-guard-smask env) (jw/w5-guard-amask env) (jw/w5-guard-dmask env)
                                                (jw/w5-guard-fmask env))
                (cu/dsl-list* 'wasm/do (cu/form-conj (cu/acc-list (nth gp 0)) (nth gp 1)))
                (nth gp 2)))

(defn d-guarded-body
  "w5-emit-guarded: the guarded frame's body — the test, then the rung body (aliases set, the local range remapped) or the boxed body, each a host offset.
   The rung body is framed first, under the remap, and the remap is cleared before the boxed body is"
  [cx irfn env]
  (d-guarded-if env (d-guarded-parts cx irfn env nil)))

;; ══ REGION THE RAW INSTANCE (type-system U2 step 4, §2.2 (c)) ═══════════════════════════════════════════════════════════════
;; A typed instance of a guarded uni frame enters the rung body at once: its long params arrive at i64, a prologue sets each
;; guarded parameter's alias from its param (no test, no unbox), and the rung body $entry framed (d-guarded-parts) runs. The
;; instance keeps $entry's locals: the same param count, the long params at i64. Its answer is (tag, payload): tag 0 and the
;; long, raw, when the sig's result is long and the body walks as a rung long (walked again at 0xF2, under the watch); else
;; tag 1 and the body's host offset. An instance stays the boxing adapter (jit_wasm.vs w5-emit-typed-instance) when its
;; sig does not qualify (jw/w5-typed-raw-slots) or the rung body reads a guarded long parameter as its boxed argument (the
;; watch noted it), which an instance does not have. The forms go to vs.wasm.encode/write-uni-module! in the module's
;; trailing `(wasm/typed sigs raws)` part. The byte route's twin (VS_UNI_FRAME=bytes) is jit_wasm.vs w5-emit-raw-instance,
;; which writes each instance's entry and rewinds a 0xF2 walk the watch noted (this route drops its forms).

(defn d-typed-raw
  "sig's raw instance, unwrapped: [raw boxed] — raw the raw-long body form (tag 0 once wrapped; nil when the rung walk
   noted a slot or the signature is not a long's), boxed the guarded body over a host offset (tag 1) — or nil for the
   boxing adapter. uni-module puts the scope wrapper (d-sc-wrap) and $entry's let on each, raw first and boxed when raw
   wraps to nil (no park). gp: $entry's d-guarded-parts (nil when the frame is not guarded), walked under the watch of slots"
  [cx irfn env gp slots sig]
  (if (or (nil? gp) (nil? slots) (nth gp 3) (not (= (jw/w5-typed-raw-slots env sig) slots)))
    nil
    (let [mb (cx-mb cx) mask (jw/w5-guard-mask env) nb (jw/numbox-scratch mb) genv (jw/w5-guard-on env)
          sets (loop [p 0 a (cu/acc)]   ;; the prologue: each guarded long's alias := its raw param
                 (if (< p 8)
                   (recur (inc p) (if (jw/w5-guard-has? mask p)
                                    (cu/acc+ a (cu/dsl-list3 'wasm/set! (lsym (+ (+ nb 5) (jw/w5-guard-rank mask p))) (lsym p)))
                                    a))
                   (cu/acc-list a)))   ;; sealed once: both bodies below copy it (cu/form-conj)
          ;; THE INSTANCE'S SELF-CALL IN THE RUNG (jw/w5-self-raw-env-for, as jw/w5-emit-raw-instance asks it): the tag-0
          ;; walk's env, the keys on where the body then walks as a rung long and keeps its locals; the tag-1 body (gp's)
          ;; was built without them
          ts (jw/w5-typed-self-of mb)
          kenv (jw/w5-self-raw-env-for irfn genv sig (if (or (nil? ts) (>= (jw/multi-maxarity mb) 0)) -1 (nth ts 2)))
          raw (if (and (= (nth sig 1) "long") (vs.analyzer/ty-long? (jw/w5-rung-mt (jw/ir-body irfn) kenv)))
                (let [f (do (jw/w5-guard-remap-on mb (jw/param-count irfn) (jw/w5-guard-k env))
                            (jw/w5-typed-raw-watch! slots)
                            (cu/pair-form (d-emit-as cx (jw/ir-body irfn) kenv (jw/w6-mt-long))))
                      noted (jw/w5-typed-raw-noted?)]
                  (jw/w5-typed-raw-watch! nil)
                  (jw/w5-guard-remap-off mb)
                  (if noted nil f))
                nil)]
      [(if (some? raw) (cu/dsl-list* 'wasm/do (cu/form-conj sets raw)) nil)
       (cu/dsl-list* 'wasm/do (cu/form-conj sets (nth gp 1)))])))

(defn d-sc-wrap
  "the scope wrapper of a frame's body b0 of type rmt (L24 THE SCOPE PER FORM) — $entry's and each raw instance's: the
   kept params and the body's scope opened, then b0 under d-sc-close-all; nil when a raw value has no park to wait in
   around the closes. ibody: the fn's IR body; sk: (env0 pslots kp) — the frame's env before the scope, its param slots,
   the kept cx positions (or empty). uni-module calls it only when the frame has a scope (sc)"
  [cx ibody sk env b0 rmt]
  (let [mb (cx-mb cx) env0 (cu/form-nth sk 0) pslots (cu/form-nth sk 1) kp (cu/form-nth sk 2)]
    (if (and (jw/w5-sc-raw-mt? rmt) (< (jw/w5-sc-raw-park mb env rmt) 0))
      nil
      (cu/dsl-list* 'wasm/do
                    (cu/form-conj (d-cx-keep-ps cx env0 (jw/w5-sc-base mb env0) pslots kp
                                                (cu/dsl-list1 (d-sc-open cx env0 (jw/w5-sc-base mb env0) ibody)))
                                  (d-sc-close-all cx env 1 0 b0 rmt))))))

(defn d-emit-if-value
  "w5-emit-if-value"
  [cx node env]
  (let [rt (jw/w5-value-mt node env)
        test (d-emit-test cx (jw/ir-if-test node) env)
        th (cu/pair-form (d-emit-as cx (jw/ir-if-then node) env rt))
        els (jw/ir-if-else node)
        el (if (nil? els)
             (if (= rt 0x7c) (gap! "w5-emit-if-value: a missing f64 else (the current frame gaps)") 0)
             (cu/pair-form (d-emit-as cx els env rt)))]
    (cu/pair (cu/dsl-list6 'wasm/if :- (if (= rt 0x7c) :f64 :i32) test th el) rt)))

(declare d-emit-let-at)
(defn d-emit-stmt
  "w5-emit-stmt (THE STATEMENT POSITION, perf-1brc-emitter E7): a do's non-final form, its value discarded — an `if` a void if
   (wasm/when when it has no else) whose arms are statements, a `do` its forms as statements, a literal nothing (the empty
   wasm/do), any other form produced and dropped"
  [cx node env]
  (let [tn (if (nil? node) 0 (jw/ir-type-key node))]
    (cond
      (or (= tn 0) (= tn 0x4e4c4954)) (cu/dsl-list1 'wasm/do)
      (= tn 0x4e4c4554) (d-emit-let-at cx node env true)   ;; a let there: its body a statement (jit_wasm.vs w5-emit-let-at)
      (jw/w5-arr-aset? (cx-mb cx) node env) (d-arr-aset-stmt cx node env)    ;; THE ARRAY EDGE's store statement
      (jw/w5-aset-stmt? (cx-mb cx) node env) (d-emit-aset-stmt cx node env)   ;; THE STORE STATEMENT
      (= tn 0x4e494620)
      (let [test (d-emit-test cx (jw/ir-if-test node) env)
            th (d-emit-stmt cx (jw/ir-if-then node) env)
            els (jw/ir-if-else node)]
        (if (nil? els)
          (cu/dsl-list3 'wasm/when test th)
          (cu/dsl-list6 'wasm/if :- :none test th (d-emit-stmt cx els env))))
      (= tn 0x4e444f20)
      (cu/dsl-list* 'wasm/do (cu/form-range (jw/forms-count node) (fn [i] (d-emit-stmt cx (jw/forms-nth node i) env))))
      :else (cu/dsl-list2 'wasm/drop (cu/pair-form (d-emit-typed cx node env))))))

(defn d-emit-do-value
  "w5-emit-do-value"
  [cx node env]
  (let [n (jw/forms-count node)]
    (if (= n 0)
      (cu/pair 0 0x7f)
      (let [stmts (cu/form-range (- n 1) (fn [i] (d-emit-stmt cx (jw/forms-nth node i) env)))
            tail (d-emit-typed cx (jw/forms-nth node (- n 1)) env)]
        (if (= n 1) tail (cu/pair (cu/dsl-list* 'wasm/do (cu/form-conj stmts (cu/pair-form tail))) (cu/pair-mt tail)))))))

(defn d-hold-form
  "jw/w5-emit-hold: the value form x held — a call of the frame's r.h"
  [cx env x]
  (call-fi cx (jw/w5-hold-fi env) (cu/dsl-list1 x)))

(defn d-rel-all
  "jw/w5-emit-rel-all: the scope's value form v (type rmt) with the holds of slots given back, slots in binding order, the
   last released first — an i32 value passes through nested r.l calls; an f64 value is parked in the frame's numbox
   scratch around stack-neutral releases (and left held to the unit's end where the frame reserves none)"
  [cx env slots v rmt]
  (let [mb (cx-mb cx) hf (jw/w5-hold-fi env) n (jw/-vcount slots)]
    (if (= n 0)
      v
      (if (or (= rmt 0x7c) (jw/w5-rung-type? rmt))
        (let [nbx (jw/numbox-scratch mb)
              sc (if (vs.analyzer/ty-long? rmt) (if (>= nbx 0) (+ nbx 2) -1) nbx)]   ;; a long parks in i64 scratch 0 (numbox+2), an f64 / Double in the numbox
          (if (>= sc 0)
            (loop [i (- n 1) acc (cu/dsl-list2 'wasm/do (cu/dsl-list3 'wasm/set! (lsym sc) v))]
              (if (>= i 0)
                (let [x (lsym (jw/windex mb (jw/-vnth slots i)))]
                  (recur (- i 1) (cu/form-conj acc (cu/dsl-list2 'wasm/drop (call-fi cx (+ hf 1) (cu/dsl-list2 x x))))))
                (cu/form-conj acc (lsym sc))))
            v))
        (loop [i (- n 1) acc v]
          (if (>= i 0)
            (recur (- i 1) (call-fi cx (+ hf 1) (cu/dsl-list2 acc (lsym (jw/windex mb (jw/-vnth slots i))))))
            acc))))))

(defn d-rel-neutral
  "jw/w5-emit-rel-neutral over slots, the last first: statement forms — r.l (x, x) · drop — appended to the form list acc"
  [cx env slots acc]
  (let [mb (cx-mb cx) hf (jw/w5-hold-fi env)]
    (loop [i (- (jw/-vcount slots) 1) acc acc]
      (if (>= i 0)
        (let [x (lsym (jw/windex mb (jw/-vnth slots i)))]
          (recur (- i 1) (cu/form-conj acc (cu/dsl-list2 'wasm/drop (call-fi cx (+ hf 1) (cu/dsl-list2 x x))))))
        acc))))

;; ══ THE SCOPE PER FORM (L24) — the mirrors of jit_wasm.vs's w5-emit-sc-* (every decision is jw/w5-sc-*'s) ══
(defn d-sc-open
  "jw/w5-emit-sc-open-for: the form's scope opens — r.so's handle into scope local li, or, a region that reads (jw/w5-sc-open-mark?:
   THE READ FLOOR AT THE SCOPE), vs.core/rt-scope-open-mark's"
  [cx env li body]
  (cu/dsl-list3 'wasm/set! (lsym li)
                (if (and (jw/w5-sc-open-mark? (cx-mb cx) env body) (not (jw/w5-sc-let-lazy? (cx-mb cx) env body)))
                  (dcall-form cx (cu/dsl-list0) (jw/w5-floor-row) (jw/wu-fi-d0))
                  (call-fi cx (jw/w5-sc-fi-open env) (cu/dsl-list0)))))
(defn d-sc-close-pass
  "jw/w5-emit-sc-close-pass: v passes through r.sc (v, s) → v, the scope in li closed (v kept into its parent)"
  [cx env v li]
  (call-fi cx (jw/w5-sc-fi-close env) (cu/dsl-list2 v (lsym li))))
(defn d-sc-close-neutral-all
  "jw/w5-emit-sc-close-neutral-all: the stack-neutral closes of depths from-1 down to to — r.sc (0, s) · drop — appended to acc"
  [cx env from to acc]
  (let [b (jw/w5-sc-base (cx-mb cx) env)]
    (loop [k (- from 1) acc acc]
      (if (>= k to)
        (recur (- k 1) (cu/form-conj acc (cu/dsl-list2 'wasm/drop (call-fi cx (jw/w5-sc-fi-close env) (cu/dsl-list2 0 (lsym (+ b k)))))))
        acc))))
(defn d-sc-close-all
  "jw/w5-emit-sc-close-all: the value form v (type rmt) through the closes of depths from-1 down to to; an f64 / long value
   parked in the numbox scratch around neutral closes, as d-rel-all parks it"
  [cx env from to v rmt]
  (if (<= from to)
    v
    (let [mb (cx-mb cx) b (jw/w5-sc-base mb env)]
      (if (jw/w5-sc-raw-mt? rmt)   ;; jw/w5-sc-raw-mt?: a raw f64 / long / i32 is parked, never kept (r.sc keeps an offset)
        (let [sc (jw/w5-sc-raw-park mb env rmt)]
          (if (>= sc 0)
            (cu/form-conj (d-sc-close-neutral-all cx env from to (cu/dsl-list2 'wasm/do (cu/dsl-list3 'wasm/set! (lsym sc) v))) (lsym sc))
            v))
        (loop [k (- from 1) acc v]
          (if (>= k to) (recur (- k 1) (d-sc-close-pass cx env acc (+ b k))) acc))))))

;; L24 K7 — THE LOOP'S CARRY: the mirrors of jw/w5-emit-cx-keep*, every decision jw/w5-cx-*'s
(defn d-cx-keep
  "jw/w5-emit-cx-keep: r.cy (C, j, slot) · drop — carried local slot kept at keep slot j of the carry scope in local cl"
  [cx env cl j slot]
  (cu/dsl-list2 'wasm/drop (call-fi cx (jw/w5-sc-fi-keepset env) (cu/dsl-list3 (lsym cl) j (lsym (jw/windex (cx-mb cx) slot))))))
(defn d-cx-keep-ps
  "jw/w5-emit-cx-keep-ps: the carried locals at positions ps of slots kept in order, appended to the form list acc"
  [cx env cl slots ps acc]
  (let [n (jw/-vcount ps)]
    (loop [j 0 acc acc] (if (< j n) (recur (inc j) (cu/form-conj acc (d-cx-keep cx env cl j (jw/-vnth slots (jw/-vnth ps j))))) acc))))
(defn d-cx-keep-all
  "jw/w5-emit-cx-keep-all: every slot of slots the env marks carried kept again, in slot order, appended to acc — only
   while the env still types it a slab offset (jw/w5-hold-mt?), as jw/w5-emit-cx-keep-all decides since b03a3c934b: a
   carried slot the body's env types otherwise (a rung long → an i64 local) holds no block, and r.cy takes an i32.
   MEASURED before (2026-11-27 12:21 AM ET, CP30's pair ff5e48959672d77b, this mirror unguarded): atom.broker
   broker/main.vs (fb292bbe9) refused at record 13614, `type mismatch: instruction requires [i32] but stack has [i64]`
   ×6 — b03a3c934b had guarded jit_wasm's emitter, and this one is the pair's"
  [cx env cl slots acc]
  (let [n (jw/-vcount slots)]
    (loop [i 0 acc acc]
      (if (< i n)
        (let [s (jw/-vnth slots i)
              j (jw/w5-cx-index env s)]
          (recur (inc i) (if (and (>= j 0) (jw/w5-hold-mt? (jw/w5-env-get env s))) (cu/form-conj acc (d-cx-keep cx env cl j s)) acc)))
        acc))))

(defn d-tail-release
  "jw/w5-emit-tail-release: a tail walk's leaf form v (type rmt) with the scope of every let and loop local of the loop's
   depth ended, then (L24) every scope opened since the loop head closed with the value passing through"
  [cx env v rmt]
  (let [v (if (>= (jw/w5-hold-fi env) 0)
            (d-rel-all cx env (jw/w5-hold-marks env (jw/w5-hold-loop-id env) (jw/-vempty)) v rmt)
            v)]
    (if (jw/w5-sc-on? (cx-mb cx) env)
      (d-sc-close-all cx env (jw/w5-sc-depth env) (jw/w5-sc-loop-base env) v rmt)
      v)))

(defn d-emit-let-at
  "w5-emit-let-at: a let -> [form mt], or, stmt (THE STATEMENT POSITION), a statement form — its body a statement, its
   holds given back and its scope closed by the stack-neutral forms"
  [cx node env stmt]
  (let [mb (cx-mb cx) nb (jw/nbinds node)
        sc (jw/w5-sc-open? mb node env)                                 ;; L24: this let opens a scope (not elided)
        d0 (jw/w5-sc-depth env)
        li (+ (jw/w5-sc-base mb env) d0)
        env (if sc (jw/w5-sc-open-env-for mb env node) env)]   ;; THE LAZY MARK (jit_wasm.vs w5-emit-sc-open-let)
    (loop [i 0 e env sets (if sc (cu/dsl-list1 (d-sc-open cx env li node)) (cu/dsl-list0)) held (jw/-vempty)]
      (if (< i nb)
        (let [slot (jw/ir-bind-slot node i) init (jw/bind-init node i)
              bl (jw/w5-bit-let? mb node i e)   ;; THE BIT LET (jw/w5-bit-let?): the read's ToInt32, an i32
              mt (if bl 0x7f (jw/w5-binding-mt init slot e))
              h (and (jw/w5-hold-slot? e mt) (not (jw/w5-hold-scalar-node? init e)))
              v (if bl (d-emit-bit-let-init cx init e) (cu/pair-form (d-emit-as cx init e mt)))
              v (if h (d-hold-form cx e v) v)
              e1 (jw/w5-env-put e slot mt)
              bk (jw/w5-nilbool-kind init e)   ;; seen through a let / do / if init (jw/w5-let-boolmark-env, THE INLINER's copy)
              e1b (jw/w5-nummark-env (if (and (= mt 0x7f) (> bk 0)) (jw/w5-env-put e1 (jw/w5-boolmark slot) bk) e1)
                                      slot mt init e)]   ;; a number init marks the slot (jw/w5-num-node?)
          (recur (inc i)
                 (if (jw/w5-typekey-call? init) (jw/w5-env-put e1b (jw/w5-typekey-marker slot) 1) e1b)
                 (cu/form-conj sets (cu/dsl-list3 'wasm/set! (lsym (jw/windex mb slot)) v))
                 (if h (jw/-vconj held slot) held)))
        (if stmt
          (let [acc (d-rel-neutral cx e held (cu/form-conj sets (d-emit-stmt cx (jw/ir-body node) e)))
                acc (if sc (d-sc-close-neutral-all cx e (+ d0 1) d0 acc) acc)]
            (cu/dsl-list* 'wasm/do acc))
          (let [r (d-emit-typed cx (jw/ir-body node) e)
                rf (d-rel-all cx e held (cu/pair-form r) (cu/pair-mt r))
                rf (if sc (d-sc-close-all cx e (+ d0 1) d0 rf (cu/pair-mt r)) rf)]   ;; L24: the let's scope closes, its value kept
            (cu/pair (cu/dsl-list* 'wasm/do (cu/form-conj sets rf)) (cu/pair-mt r))))))))

(defn d-emit-let-value "w5-emit-let-value" [cx node env] (d-emit-let-at cx node env false))

(defn d-emit-mkclo
  "w5-emit-mkclo: a value-position closure — its cid leaf, its captures, then u.C<capc> (mkclo-fi + capc).
   NF2 DOCUMENTED LIMITATION (2026-10-11; corrected 2026-10-14, L12 round 5): capc > 4 gaps. The u.C0..C4 import family (clo0..clo4 in
   closures.wat) only spans 0-4 captures; extending it needs new clo5+ functions, new u.C5+ imports, and frame changes. This is
   the DSL-backend path (value position under vs.wasm.backend/uni-module); the linked program's frame never mints a closure of more than
   four captures: program-runtime sv_pack packs five or more into `(let [pk (vector ..)] (fn ..))`, so the fn captures pk alone
   (jit_wasm.vs w5-emit-mkclo has the full account, including the immediately-applied shape that used to emit an invalid module and
   its fix, w5-collect-pairs scanning a call's callee). Tracked: test-xfail/jit-backend/jit_closure_width_dsl_test.vs.
   THE SESSION'S CLOSURES (Act 3 U2.4 Lane E, 2026-10-31): under THE SESSION's exec the mint's cid is `clo-cid` (+20) of
   h.V(cid) — the loader's fn value for the lifted closure (stage 4 lifts it into a def NAMED by its cid, program-runtime
   clolift; boot.vs rec_add names its record so; the loader's vr-row-record(k, R) publishes clo0(R) through that Var), so the
   block's cid is its row R and clo-invoke<k> reaches the row's invoke.d<k> (invoke-defns above: captures first). A cid no
   load published (a lifted def with no row: arity past 3) reads h.V's miss, the name's own fn value — whose cid is the
   content cid, as before. A session module is loaded — and, since THE MACRO LOAD, also dumped and linked into the program:
   there THE LINK rewrites every constant whose text keys a closure row to the row (boot.vs $lk_dsite, rule (3)), so the
   site is `(if (< cid 65536) cid (clo-cid (h.V cid)))` — the row as it stands in a linked program (what a program's own
   mint passes), the loader's fn value in the session, where the cid is its name leaf. In a link the row decides the
   `if`, and rule (3) writes the whole operand as `i32.const <the row>` (boot.vs $lk_sesscid): left in, the core walk
   read the `if` as an unknown cid and took the coarse fallback for every program the Java stream serves (unit 6,
   2026-12-14).
   MEASURED before (the macro lane, image 24f2bb5a): a loaded value def holding closures — java.util.AbstractMap's
   -methods, which a program's (java.util.HashMap.) composes — linked `i32.const 439 · call var-or-fn-value · i32.load +20`,
   and the program trapped out of bounds (`(let [m (java.util.HashMap.)] … (.clear m) …)` with a defmacro beside it;
   eve's flat1 the same, at form268); the shipped builder alone runs it. MEASURED before (probe a63ab7aa, m7 under VS_UNI_FRAME=why: 0 UNI-GAP, 5/11): six requests threw their closure's
   content cid at the chain's wall (`ran-trapped thrown Wasm exception word=82224896 text=clo-3ef319f67bfac53d row=6269`,
   82224896 the cid `i32.const` h8's module passes to u.C0) while the lifted body sat loaded at row 6266. Outside the
   session nothing changes (the records tree's bytes never move)."
  [cx node env]
  (let [mb (cx-mb cx) capc (jw/closed-count node) cid (jw/intern-closure-cid node)]
    (when (or (< capc 0) (> capc 4) (< cid 0)) (gap! "w5-emit-mkclo: capture count or cid (the current frame gaps)"))
    (let [caps (cu/form-range capc (fn [i]
                       (let [slot (jw/closed-at node i)]
                         (if (< slot 0)
                           (let [soff (jw/uni-self-name-off mb) sslot (jw/uni-self-slot mb)]
                             (if (and (>= soff 0) (or (= slot sslot) (= 0 sslot))) soff (gap! "w5-emit-mkclo: an unresolvable self capture (the current frame gaps)")))
                           (let [et (jw/w5-env-get env slot) lw (lsym (jw/windex mb slot))]
                             (if (jw/w5-rung-type? et) (d-box-local cx lw et) lw))))))
          gfi (jw/w5-getvar-fi env)
          cidv (if (and (>= gfi 0) (true? (__vs-session-exec?)))
                 (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u cid 65536)
                   cid
                   (cu/dsl-list4 'wasm/i32-load (call-fi cx gfi (cu/dsl-list1 cid)) :offset 20))
                 cid)]
      (cu/pair (call-fi cx (+ (jw/mkclo-fi mb) capc) (cu/form-concat (cu/dsl-list1 cidv) caps)) host-type))))

(defn- conj-all
  "the vec_create / vec_conj_off chain over the elements: (vj … (vj (vc) e0) … e_{n-1}), each element a slab offset"
  [cx env n item]
  (loop [i 0 acc (call-fi cx (jw/wu-fi-vc) (cu/dsl-list0))]
    (if (< i n) (recur (inc i) (call-fi cx (jw/wu-fi-vj) (cu/dsl-list2 acc (d-host-operand cx (item i) env)))) acc)))

(defn d-emit-vector
  "wuni-emit-vector: a vector literal — vec_create, then vec_conj_off per element; THE VECTOR LITERAL IN ONE CALL
   (jit_wasm.vs): one to six items, none a temporary (jw/w5-vlit-n), as the arguments of vs.core/rt-vec-lit/<n> through
   u.d<n>, the name leaf last"
  [cx node env]
  (let [vn (jw/w5-vlit-n node)
        noff (if (> vn 0) (jw/w5-vlit-off) -1)]
    (if (>= noff 0)
      (cu/pair (dcall-form cx (cu/form-range vn (fn [i] (d-host-operand cx (jw/vec-item node i) env))) noff (jw/w5-vlit-ufi vn))
               host-type)
      (cu/pair (conj-all cx env (jw/ir-vec-count node) (fn [i] (jw/vec-item node i))) host-type))))

(defn d-emit-set
  "wuni-emit-set: a set literal — its element vector, then one u.d1 call of `set` over it (w5-emit-dcall: the name
   offset pushed last)"
  [cx node env]
  (cu/pair (call-fi cx (jw/wu-fi-d1) (cu/dsl-list2 (conj-all cx env (jw/ir-set-count node) (fn [i] (jw/set-item node i))) (jw/uni-set-off))) host-type))

(defn d-emit-map
  "wuni-emit-map: a map literal — a keys vector and a vals vector, then one u.d2 call of `zipmap` over them"
  [cx node env]
  (let [n (jw/map-count node)
        ks (conj-all cx env n (fn [i] (jw/map-key node i)))
        vals (conj-all cx env n (fn [i] (jw/map-val node i)))]
    (cu/pair (call-fi cx (jw/wu-fi-d2) (cu/dsl-list3 ks vals (jw/uni-zipmap-off))) host-type)))

(defn d-emit-symref
  "w5-emit-typed's symref arm: a const's i32, a fn's table index, or (the uni frame, h.V imported) the live value
   fetched by its interned name through h.V getvar"
  [cx node env]
  (let [mb (cx-mb cx) cm (jw/symref-const-machine-type mb node)]
    (if (= cm 0x7f)
      (cu/pair (jw/symref-const-i32 mb node) 0x7f)
      (let [fx (jw/symref-fnidx mb node)]
        (if (>= fx 0)
          (cu/pair fx 0x7f)
          (let [gfi (jw/w5-getvar-fi env)]
            (cond
              (and (jw/uni-flag mb) (>= gfi 0))
              (let [voff (jw/callee-off-sym node)]
                (when (< voff 0) (gap! "w5-emit-typed: symref without an interned name (the current frame gaps)"))
                (cu/pair (call-fi cx gfi (cu/dsl-list1 voff)) host-type))
              (jw/host-call-abi mb) (gap! "w5-emit-typed: symref in a host-call frame")
              :else (gap! "w5-emit-typed: symref without h.V (the current frame gaps)"))))))))

(defn d-emit-set-bang
  "w5-emit-set-bang: (set! local v) — v as the local's machine type, local.tee'd (the raw slot, as the emitter
   writes it); a host-call frame's property target is u.d3 of the host set-property leg; any other target gaps"
  [cx node env]
  (let [mb (cx-mb cx)
        target (jw/ir-set-bang-target node)
        val (jw/ir-set-bang-val node)]
    (if (= (jw/ir-type-key target) 0x4e4c4f43)
      (let [slot (jw/ir-local-slot target)]
        (if (< slot 0)
          (gap! "w5-emit-set-bang: a self-slot target (the current frame gaps)")
          (let [st (jw/w5-env-get env slot)]
            (cu/pair (cu/dsl-list3 'wasm/local-tee (lsym slot) (cu/pair-form (d-emit-as cx val env st))) st))))
      (if (and (jw/host-call-abi mb) (= (jw/ir-type-key target) 0x4e494e54) (= (jw/ir-interop-kind target) 1))
        (let [noff (jw/-w6noff target) soff (jw/wasm-intern-str "set-property")]
          (if (or (< noff 0) (< soff 0))
            (gap! "w5-emit-set-bang: an un-internable property name (the current frame gaps)")
            (cu/pair (dcall-form cx (cu/dsl-list3 (d-host-operand cx (jw/ir-interop-target target) env) noff (d-host-operand cx val env))
                         soff (jw/wext-fi-d3)) host-type)))
        (gap! "w5-emit-set-bang: a var or property target (the current frame gaps)")))))

(defn d-emit-self-call
  "w5-emit-self-call: a direct self-call — the args at the params' machine types, then call $entry (a multi-arity
   frame: the argc, the args as offsets padded to the max arity) -> [form mt]"
  [cx node env]
  (let [mb (cx-mb cx)
        ss (jw/call-self-slot node)
        rb (jw/w5-env-get env ss)
        argc (jw/ir-call-argc node)
        mm (jw/multi-maxarity mb)]
    (if (>= mm 0)
      (cu/pair (call-fi cx (jw/self-funcidx mb)
                (cu/form-concat (cu/form-concat (cu/dsl-list1 argc) (cu/form-range argc (fn [i] (cu/pair-form (d-emit-as cx (jw/call-arg node i) env host-type)))))
                      (cu/form-range-from argc mm (fn [i] 0)))) host-type)
      (let [ts (jw/w5-typed-self-of mb)]   ;; THE INSTANCE'S SELF-CALL (jw/w5-emit-typed-self-call's twin)
        (if (and (some? ts) (jw/w5-typed-self-fits? node env (nth ts 1)) (>= (jw/w5-typed-park mb env (nth ts 1)) 0))
          (d-emit-typed-self-call cx node env (nth ts 1) (nth ts 2))
          (cu/pair (call-fi cx (jw/self-funcidx mb)
                    (cu/form-range argc (fn [i] (cu/pair-form (d-emit-as cx (jw/call-arg node i) env (jw/w5-env-get env i)))))) rb))))))

(defn d-emit-loop-value "w5-emit-loop-value: d-emit-loop-at at the value walk's own type" [cx node env] (d-emit-loop-at cx node env -1))
(declare d-emit-loop-at1 d-emit-loop-at2 d-emit-t1-loop d-emit-lb-loop)
(defn d-idoor-test
  "w5-emit-idoor-test: one candidate's guard — L a raw array of kind 2 or 3 whose length bounds the literal k"
  [cx init0 env]
  ;; init0 is a `jw/-vnth` of w5-idoor-inits, and -acc-nth answers the node's offset as an INT32 box. jw/call-arg's
  ;; by-name arm (w5-emit-call-node-idx) trusts a flat node — IRCall.args @+28, no box normalization — so the box is
  ;; opened here, before either read. MEASURED 2026-12-04 (the harvest 1b87bb71d34): this form, minted by 001bb6370871757b
  ;; in a session that did not load jit_wasm.vs, called call-arg instead of inlining its ir-get (which reads through a
  ;; box), the arm read the box's +28 — the next block's text — and the builder trapped `out of bounds memory access`
  ;; compiling toolchain/speed-probe.vs's SHA-256 rounds loop (test/vs/int_loop_door_test.vs pins the door).
  (let [init (jw/-ir-slab-unbox-node init0)
        lw (lsym (jw/local-windex (cx-mb cx) (jw/call-arg init 0))) ix (jw/call-arg init 1)]
    (cu/dsl-list6 'wasm/if :- :i32 (d-raw-test lw)
                  (cu/dsl-list6 'wasm/if :- :i32 (d-raw-ix-ok cx ix env 1 -1 lw) (d-raw-kind2 lw 2) 0)
                  0)))
(defn d-emit-idoor
  "w5-emit-idoor: THE INT LOOP DOOR (jw/w5-idoor-cands decides) — the candidates' guards ANDed, then `if (result rmt)` over
   the typed copy and the loop as it was, each at rmt -> [form rmt]. Each guard is read from its binding's init where
   the let holds it (jw/bind-init: the node's own offset), picked by jw/w5-idoor-inits' own test, in binding order —
   never through the inits vector: its read (jw/-vnth of an accumulator, a raw int returned boxed) hands the node back
   inside an INT32 box, and d-idoor-test's caller-trust `call-arg` reads the box as an IRCall (jw/w5-idoor-inits)"
  [cx node env rt cs]
  (let [mb (cx-mb cx) rmt (jw/w5-idoor-rmt node env rt) nb (jw/nbinds node)
        g (loop [i 0 g nil]
            (if (< i nb)
              (let [init (jw/bind-init node i)]
                (recur (inc i) (if (and (= (jw/w5-init-mt init env) host-type) (jw/w5-idoor-init? mb init env))
                                 (let [t (d-idoor-test cx init env)] (if (nil? g) t (cu/dsl-list3 'wasm/bit-and g t)))
                                 g)))
              g))]
    (cu/pair (cu/dsl-list6 'wasm/if :- (vt-kw (jw/w6-valtype rmt)) g
                           (cu/pair-form (d-emit-loop-at1 cx node (jw/w5-idoor-env node env cs) rmt))
                           (cu/pair-form (d-emit-loop-at1 cx node (jw/w5-idoor-env node env (jw/-vempty)) rmt)))
             rmt)))
(defn d-emit-loop-at
  "w5-emit-loop-at: THE INT LOOP DOOR when jw/w5-idoor-cands names candidates, else d-emit-loop-at1"
  [cx node env rt]
  (let [cs (jw/w5-idoor-cands (cx-mb cx) node env)]
    ;; the door only when its inits answer every candidate (jw/w5-emit-loop-at's rule): else the loop as it was
    (if (and (> (jw/-vcount cs) 0) (= (jw/-vcount (jw/w5-idoor-inits (cx-mb cx) node env cs)) (jw/-vcount cs)))
      (d-emit-idoor cx node env rt cs)
      ;; T1 (jw/w5-t1-plan decides): the rung copy, then the boxed copy as the bail landing (d-emit-t1-loop)
      (let [a (jw/w5-t1-plan (cx-mb cx) node env rt)]
        (if (>= a 0)
          (d-emit-t1-loop cx node env a)
          (let [b (jw/w5-lb-plan (cx-mb cx) node env rt)]   ;; THE BOUND EDGE (U2): jw/w5-lb-plan decides
            (if (>= b 0)
              (d-emit-lb-loop cx node env rt b)
              (d-emit-loop-at1 cx node env rt))))))))
(defn d-emit-loop-at1
  "w5-emit-loop-at1: d-emit-loop-at2 with no bail entry"
  [cx node env rt]
  (d-emit-loop-at2 cx node env rt -1 -1))
(defn d-emit-loop-at2
  "w5-emit-loop-at2: each binding's init at its joined type (held when it is a slab offset), set; then `loop (result rmt)`
   over the tail walk, whose env carries the loop's depth and a mark on each held loop local; rmt is rt when a rung consumer
   set it (jw/w5-loop-rung-mt), else the value walk's own type. THE BAIL ENTRY (T1; bx >= 0, a the accumulator's binding
   index): no init runs, the accumulator's local takes the bail value in local bx, held already by the door (d-t1-door), and
   the counts settle as jw/w5-emit-loop-at2 reasons at its form — when the loop carries, the carry scope opens alone (no
   init scope), the accumulator is not held again, it is kept and released (net: the carry's keep); else it is set with no
   hold and marked held (the door's hold is the init's)"
  [cx node env rt bx a]
  (let [mb (cx-mb cx)
        bail (>= bx 0)
        _ub (when bail (jw/w5-unboxed-refuse! "the T1 bail entry"))   ;; U2 step 6
        nb (jw/nbinds node)
        mts (jw/w5-loop-mts node env)
        e2 (jw/w5-rng-loop-env node env)
        slots (jw/w5-loop-slots node)
        rmt (if (>= rt 0) rt (let [r (jw/w5-tail-result-mt (jw/ir-body node) e2)] (if (= r -1) 0x7f r)))
        hf (jw/w5-hold-fi env)
        lid (+ (jw/w5-hold-loop-id env) 1)
        fl (if (>= hf 0) (jw/w5-loop-hold-flags node env e2) (jw/-vempty))
        ps (if (>= hf 0) (jw/w5-cx-positions hf fl mts nb) (jw/-vempty))
        cxl (and (jw/w5-cx-carry? mb env (jw/-vcount ps)) (not (jw/w5-sc-elide? node env)))   ;; L24 K7: the loop carries
        d0 (jw/w5-sc-depth env)
        ;; THE INIT SCOPE (perf-B 2026-11-26; jw/w5-emit-loop-at, which this mirrors): when the loop carries, the carry scope
        ;; opens at the loop's depth FIRST and the inits run in a scope one above it (the iteration's depth), closed with no
        ;; value once each carried local is kept — a carried value is then counted by its carry slot alone and the recur that
        ;; replaces it frees it; an init's temporaries no holder took are freed at the close. MEASURED before (CP25 c8bc69ea):
        ;; a lazy-seq head as a loop init stayed in the enclosing scope for the loop's life with every realized cell behind it
        ;; (max RSS 87 / 242 / 549 MB at 100k / 400k / 1M against 40 / 41 / 41 MB with the head made in the iteration)
        sets (if cxl
               (if bail
                 (cu/form-conj (cu/dsl-list0) (d-sc-open cx env (+ (jw/w5-sc-base mb env) d0) (jw/ir-body node)))   ;; THE BAIL ENTRY: no init scope
                 (cu/form-conj (cu/form-conj (cu/dsl-list0) (d-sc-open cx env (+ (jw/w5-sc-base mb env) d0) (jw/ir-body node)))
                               (d-sc-open cx env (+ (jw/w5-sc-base mb env) (+ d0 1)) nil)))
               (cu/dsl-list0))
        sets (if bail
               (cu/form-conj sets (cu/dsl-list3 'wasm/set! (lsym (jw/windex mb (jw/-vnth slots a))) (lsym bx)))   ;; THE BAIL ENTRY: no init runs
               (loop [i 0 e (if cxl (jw/w5-sc-open-env (jw/w5-sc-open-env env)) env) acc sets]
                 (if (< i nb)
                   (recur (inc i) (jw/w5-env-put e (jw/-vnth slots i) (jw/-vnth mts i))
                          (cu/form-conj acc (cu/dsl-list3 'wasm/set! (lsym (jw/windex mb (jw/-vnth slots i)))
                                          (let [v (cu/pair-form (d-emit-as cx (jw/bind-init node i) e (jw/-vnth mts i)))]
                                            (if (and (not cxl) (jw/w5-hold-loop-slot? hf fl mts i)) (d-hold-form cx env v) v)))))
                   acc)))
        ;; L24 K7: each carried local held (r.hs), the init scope closed with no value (the carry scope is then the innermost:
        ;; its lazy frame materializes at its first keep — a keep into it under an open scope above traps in tally_keep_set),
        ;; each kept at its slot of the carry scope, and the hold given back (r.ls): the carry slot's count is the one left.
        ;; THE BAIL ENTRY: the accumulator's hold is the door's (not taken again) and there is no init scope to close
        sets (if cxl
               (let [nps (jw/-vcount ps)
                     xs (fn [j] (lsym (jw/windex mb (jw/-vnth slots (jw/-vnth ps j)))))
                     held (loop [j 0 acc sets]
                            (if (< j nps)
                              (recur (inc j) (if (and bail (= (jw/-vnth ps j) a))
                                               acc
                                               (cu/form-conj acc (cu/dsl-list3 'wasm/set! (xs j) (d-hold-form cx env (xs j))))))
                              acc))
                     closed (if bail
                              held
                              (cu/form-conj held (cu/dsl-list2 'wasm/drop (call-fi cx (jw/w5-sc-fi-close env)
                                                                                   (cu/dsl-list2 0 (lsym (+ (jw/w5-sc-base mb env) (+ d0 1))))))))
                     kept (d-cx-keep-ps cx env (+ (jw/w5-sc-base mb env) d0) slots ps closed)]
                 (loop [j 0 acc kept]
                   (if (< j nps)
                     (recur (inc j) (cu/form-conj acc (cu/dsl-list2 'wasm/drop (call-fi cx (+ hf 1) (cu/dsl-list2 (xs j) (xs j))))))
                     acc)))
               sets)
        eb (if (>= hf 0)
             (loop [i 0 ee (jw/w5-hold-loop-env e2 lid)]
               (if (< i nb)
                 (recur (inc i) (if (and (not cxl) (jw/w5-hold-loop-slot? hf fl mts i)) (jw/w5-env-put ee (jw/w5-holdmark (jw/-vnth slots i)) (- -1 lid)) ee))
                 ee))
             e2)
        eb (if cxl (jw/w5-cx-marks (jw/w5-cx-env (jw/w5-sc-open-env eb) lid d0) slots ps) eb)
        ;; L24: the ITERATION's scope opens at the loop head (inside the loop: every recur's br re-enters it), one above the
        ;; carry scope when the loop carries; a recur closes the iteration with no value, a leaf down to the loop's base
        envi (if cxl (jw/w5-sc-open-env env) env)
        sc (jw/w5-sc-open-loop? mb node envi)                          ;; VS_RUNG=why names a rung loop that still opens
        d1 (jw/w5-sc-depth envi)
        eb (if sc (jw/w5-sc-loop-env (jw/w5-sc-open-env eb) lid d0) eb)
        lbl (cu/fresh-label "L")
        tl (d-emit-tail cx (jw/ir-body node) eb rmt lbl slots)
        lp (loop-form lbl rmt (if sc (cu/dsl-list3 'wasm/do (d-sc-open cx env (+ (jw/w5-sc-base mb env) d1) (jw/ir-body node)) tl) tl))]
    (cu/pair (if (= (cu/form-count sets) 0) lp (cu/dsl-list* 'wasm/do (cu/form-conj sets lp))) rmt)))

(defn- d-w6-emit-self-name
  "the self-recursive trampoline's g: the def's self-name leaf when the captured self-slot is the frame's (or the
   frame's is unknown, 0), else the current frame gaps"
  [cx sslot why]
  (let [mb (cx-mb cx) soff (jw/uni-self-name-off mb)]
    (if (and (< sslot 0) (>= soff 0) (or (= sslot (jw/uni-self-slot mb)) (= 0 (jw/uni-self-slot mb))))
      soff
      (gap! why))))

(defn d-w6-emit-uni-map
  "w6-emit-uni-map: (.map arr (fn [p] …)) as the host map trampoline — u.mc (arr, g, cap), u.mp (arr, g, field) or
   u.m1 (arr, g); g a named sibling or the def's self-name"
  [cx node env]
  (let [k (jw/uni-map-kind node)
        arr (d-host-operand cx (jw/ir-interop-target node) env)]
    (if (= k 3)
      (cu/pair (call-fi cx (jw/wu-fi-mapcap) (cu/dsl-list3 arr (jw/uni-map-g-off node) (d-host-operand cx (jw/uni-map-cap node) env))) host-type)
      (let [goff (jw/uni-map-g-off node)
            g (if (>= goff 0) goff (d-w6-emit-self-name cx (jw/uni-map-self-slot node)
                                                         "w6-emit-uni-map: an unresolvable self name (the current frame gaps)"))]
        (if (= k 2)
          (cu/pair (call-fi cx (jw/wu-fi-mapprop) (cu/dsl-list3 arr g (jw/uni-map-field-off node))) host-type)
          (cu/pair (call-fi cx (jw/wu-fi-map1) (cu/dsl-list2 arr g)) host-type))))))

(defn d-w6-emit-uni-reduce
  "w6-emit-uni-reduce: (.reduce arr (fn [acc el] (reducer acc (pre el))) init) as u.r1 (arr, reducer, pre, init)"
  [cx node env]
  (let [arr (d-host-operand cx (jw/ir-interop-target node) env)
        poff (jw/uni-reduce-pre-off node)
        pre (if (>= poff 0) poff (d-w6-emit-self-name cx (jw/uni-reduce-pre-slot node)
                                                    "w6-emit-uni-reduce: an unresolvable self name (the current frame gaps)"))]
    (cu/pair (call-fi cx (jw/uni-r1-fi (cx-mb cx))
              (cu/dsl-list4 arr (jw/uni-reduce-reducer-off node) pre (d-host-operand cx (jw/uni-reduce-init node) env))) host-type)))

(defn d-w6-emit-uni-mcN
  "w6-emit-uni-mcN: the positional N-capture map as u.mcN (arr, g, element position, the caps' vec_create /
   vec_conj_off chain)"
  [cx node env]
  (let [arr (d-host-operand cx (jw/ir-interop-target node) env)]
    (cu/pair (call-fi cx (jw/uni-mcn-fi (cx-mb cx))
              (cu/dsl-list4 arr (jw/uni-mcn-gname-off node) (jw/uni-mcn-elempos node) (conj-all cx env (jw/uni-mcn-ncaps node) (fn [i] (jw/uni-mcn-cap-node node i))))) host-type)))

(defn d-w6-emit-wide-method-call
  "w6-emit-wide-method-call (sim-fixes-2 F2): a method call of three or more arguments rides the call-direct ABI —
   target · the method's name · the arguments · the callee name vs.core/-host-method-call-<argc>, u.d<argc+2> (u.d5 /
   u.d6, or u.d7 / u.d8 when the frame imported them) -> [form mt]; past the frame's slots it gaps"
  [cx node env noff argc]
  (let [mb (cx-mb cx)
        n (+ argc 2)
        fi (cond (jw/uni-flag mb) (cond (= n 5) (jw/wu-fi-d5)
                                        (= n 6) (jw/wu-fi-d6)
                                        (and (<= n 8) (>= (jw/w5-wide-fi-d env) 0)) (+ (jw/w5-wide-fi-d env) (- n 7))
                                        :else -1)
                 (jw/host-call-abi mb) (jw/wext-d-funcidx n)
                 :else -1)]
    (when (< fi 0) (gap! "w6-emit-wide-method-call: a method call past the frame's call-direct slots (the current frame gaps)"))
    (cu/pair (dcall-form cx (cu/form-concat (cu/dsl-list2 (d-host-operand cx (jw/ir-interop-target node) env) noff)
                          (cu/form-range argc (fn [i] (d-host-operand cx (jw/interop-arg node i) env))))
                 (jw/wasm-intern-str (cond (= argc 3) "vs.core/-host-method-call-3"
                                           (= argc 4) "vs.core/-host-method-call-4"
                                           (= argc 5) "vs.core/-host-method-call-5"
                                           :else "vs.core/-host-method-call-6"))
                 fi) host-type)))

(defn d-w6-emit-fn-call-method
  "w6-emit-fn-call-method: `(.call f this a …)` on a fn VALUE (jw/w6-fn-call-method?) as u.W<argc>(f, a …) — `this` is
   dropped (a VS fn has no `this`); a `this` with effects (then f is pure) is evaluated first and dropped -> [form mt]"
  [cx node env]
  (let [argc (- (jw/interop-argc node) 1)
        f (d-host-operand cx (jw/ir-interop-target node) env)
        f1 (if (jw/w6-call-pure? (jw/interop-arg node 0))
             f
             (cu/dsl-list3 'wasm/do (cu/dsl-list2 'wasm/drop (d-host-operand cx (jw/interop-arg node 0) env)) f))]
    (cu/pair (call-fi cx (+ (jw/wcall-fi (cx-mb cx)) argc)
              (cu/form-concat (cu/dsl-list1 f1)
                    (cu/form-range argc (fn [i] (d-host-operand cx (jw/interop-arg node (+ i 1)) env))))) host-type)))

(defn d-w6-emit-interop
  "w6-emit-interop: (.m x …) / (.-p x) under a host-ABI frame — the uni trampolines, a method on the runtime
   target (jw/interop-target-is-runtime) as the named call u.d<argc>, a property get h.g, a method call h.c<argc>
   -> [form mt]"
  [cx node env]
  (let [mb (cx-mb cx) uni (jw/uni-flag mb)]
    (if (not (jw/host-abi mb))
      (gap! "w6-emit-interop: not a host-ABI frame (the current frame gaps)")
      (cond
        (and uni (>= (jw/uni-map-kind node) 0)) (d-w6-emit-uni-map cx node env)
        (and uni (>= (jw/uni-reduce-kind node) 0)) (d-w6-emit-uni-reduce cx node env)
        (and uni (>= (jw/uni-mcn-kind node) 0)) (d-w6-emit-uni-mcN cx node env)
        (and (>= (jw/wcall-fi mb) 0) (jw/w6-fn-call-method? node)) (d-w6-emit-fn-call-method cx node env)
        :else
        (let [noff (jw/-w6noff node)]
          (cond
            (< noff 0) (gap! "w6-emit-interop: an un-internable name (the current frame gaps)")
            (and uni (not (= (jw/ir-interop-kind node) 1)) (jw/interop-target-is-runtime node))
            (let [argc (jw/interop-argc node)]
              (if (> argc 4)
                (gap! "w6-emit-interop: a runtime-target method past 4 args (the current frame gaps)")
                (cu/pair (dcall-form cx (cu/form-range argc (fn [i] (d-host-operand cx (jw/interop-arg node i) env))) noff
                             (cond (= argc 0) (jw/wu-fi-d0) (= argc 1) (jw/wu-fi-d1) (= argc 2) (jw/wu-fi-d2)
                                   (= argc 3) (jw/wu-fi-d3) :else (jw/wu-fi-d4))) host-type)))
            (= (jw/ir-interop-kind node) 1)
            (cu/pair (call-fi cx (jw/wh-fi-ig) (cu/dsl-list2 (d-host-operand cx (jw/ir-interop-target node) env) noff)) host-type)
            :else
            (let [argc (jw/interop-argc node)]
              (if (> argc 2)
                (d-w6-emit-wide-method-call cx node env noff argc)
                (cu/pair (call-fi cx (cond (= argc 0) (jw/wh-fi-ic0) (= argc 1) (jw/wh-fi-ic1) :else (jw/wh-fi-ic2))
                          (cu/form-concat (cu/dsl-list2 (d-host-operand cx (jw/ir-interop-target node) env) noff)
                                (cu/form-range argc (fn [i] (d-host-operand cx (jw/interop-arg node i) env))))) host-type)))))))))

(defn d-w6-emit-new
  "w6-emit-new: (new T …) under a host-ABI frame as h.n<argc> (class, args…); an unresolvable class is unreachable"
  [cx node env]
  (let [mb (cx-mb cx)]
    (if (not (jw/host-abi mb))
      (gap! "w6-emit-new: not a host-ABI frame (the current frame gaps)")
      (let [coff (jw/-w6co node) argc (jw/new-argc node)]
        (cond
          (< coff 0) (cu/pair (cu/dsl-list1 'wasm/unreachable) host-type)
          (> argc 2) (gap! "w6-emit-new: past 2 ctor args (the current frame gaps)")
          :else
          (cu/pair (call-fi cx (cond (= argc 0) (jw/wh-fi-in0) (= argc 1) (jw/wh-fi-in1) :else (jw/wh-fi-in2))
                    (cu/form-concat (cu/dsl-list1 coff) (cu/form-range argc (fn [i] (d-host-operand cx (jw/new-arg node i) env))))) host-type))))))

(defn d-ah-hook
  "jw/w5-ah-hook (THE CALL-ARGUMENT HOLDS, jit_wasm.vs): node's value pair r — when the call above marked node as a held argument (the
   env carries its scratch index under its offset), the value form is held (r.h) and kept in its scratch local (local.tee)"
  [cx node env r]
  (let [mt (cu/pair-mt r)]
    (if (jw/w5-hold-mt? mt)
      (if (jw/w5-ah-cand-kind? node)
        ;; the env's key is the node's address, as w5-ah-mark-env wrote it (vs.core/rt-addr) and jw/w5-ah-hook reads it: a node
        ;; is no number, and `(int node)` is Clojure's ClassCastException. MEASURED (landing 29 run 8's pair, the scope fix
        ;; applied): `(println "hi")` died in emit, the backtrace uni-module → d-emit-as → d-emit-typed → d-ah-hook → num-int/1
        (let [v (jw/w5-env-get env (vs.core/rt-addr node))]
          (if (<= v -2)
            (cu/pair (cu/dsl-list3 'wasm/local-tee (lsym (+ (jw/w5-ah-base (cx-mb cx) env) (- -2 v))) (d-hold-form cx env (cu/pair-form r))) mt)
            r))
        r)
      r)))

(defn d-emit-call-plain
  "jw/w5-emit-call-plain: a self-call (b2) or the call arms' chain"
  [cx node env]
  (if (< (jw/call-self-slot node) 0)
    (d-emit-self-call cx node env)
    (d-emit-call cx node env)))

(defn d-emit-call-ah
  "jw/w5-emit-call-ah: the call, its held arguments' scratch locals zeroed first (the zeros are statements ahead of the call), and the
   holds given back once the answer is taken — an i32 answer passes through nested r.l calls, an f64 one is parked in the numbox
   scratch (d-rel-all), the last argument first"
  [cx node env]
  (let [mb (cx-mb cx)
        idxs (jw/w5-ah-locals mb node env)
        n (jw/-vcount idxs)]
    (if (= n 0)
      (d-emit-call-plain cx node env)
      (let [r (d-emit-call-plain cx node (jw/w5-ah-mark-env mb node env idxs))
            zeros (cu/form-range n (fn [i] (cu/dsl-list3 'wasm/set! (lsym (jw/-vnth idxs i)) 0)))
            f (d-rel-all cx env idxs (cu/pair-form r) (cu/pair-mt r))]
        (cu/pair (cu/dsl-list* 'wasm/do (cu/form-conj zeros f)) (cu/pair-mt r))))))

(defn d-emit-typed-node
  "w5-emit-typed-node: the VALUE-position typed walk -> [form mt]"
  [cx node env]
  (let [mb (cx-mb cx) tn (jw/ir-type-key node)]
    (cond
      (= tn 0x4e4c4954) (cond
                          (and (jw/host-abi mb) (jw/w6-string-literal? node)) (cu/pair (d-interned node) host-type)
                          (and (jw/w5-host-frame? env) (not (jw/uni-flag mb)) (jw/boolbox-abi mb) (jw/w5-nilbool-node? node))
                          (cu/pair (canon-box-form cx (cu/pair-form (d-emit-literal cx node)) (if (jw/w5-nil-literal? node) 2 1)) host-type)
                          :else (d-emit-literal cx node))
      (= tn 0x4e4c4f43) (let [fx (jw/local-fnidx mb node)]
                          (if (>= fx 0)
                            (cu/pair fx 0x7f)
                            (let [slot (jw/ir-local-slot node)]
                              (if (< slot 0)
                                (gap! "w5-emit-typed: a value-position self reference (the current frame gaps)")
                                (let [et (jw/w5-env-get env slot) lw (lsym (jw/local-windex mb node))]
                                  (if (jw/w5-rung-type? et) (cu/pair (d-box-local cx lw et) host-type) (cu/pair lw et)))))))
      (= tn 0x4e43414c) (cond
                          (jw/w5-mmap-store? node env) (d-mmap-store cx node env)
                          (jw/w5-mmap-load? (cx-mb cx) node env) (d-mmap-load cx node env)
                          (jw/w5-field? (cx-mb cx) node env) (d-emit-field cx node env)
                          (jw/w5-aget? (cx-mb cx) node env) (d-emit-aget cx node env)   ;; E15a: THE ARRAY READ / WRITE INLINE
                          (jw/w5-aset? (cx-mb cx) node env) (d-emit-aset cx node env)
                          (jw/w5-rung-boxed? node env) (d-rung-boxed cx node env)   ;; K8: a rung op where an offset is wanted
                          :else (d-emit-call-ah cx node env))
      (= tn 0x4e494620) (d-emit-if-value cx node env)
      (= tn 0x4e444f20) (d-emit-do-value cx node env)
      (= tn 0x4e4c4554) (d-emit-let-value cx node env)
      (= tn 0x4e4c5020) (d-emit-loop-value cx node env)
      (and (= tn 0x4e464e20) (jw/uni-flag mb) (>= (jw/mkclo-fi mb) 0)) (d-emit-mkclo cx node env)
      (= tn 0x4e564543) (if (jw/w5-uni-env? env) (d-emit-vector cx node env) (gap! "w5-emit-vector: a non-uni env"))
      (= tn 0x4e4d4150) (if (jw/w5-uni-env? env) (d-emit-map cx node env) (gap! "w5-emit-map: a non-uni env"))
      (= tn 0x4e534554) (if (jw/w5-uni-env? env) (d-emit-set cx node env) (gap! "w5-emit-set: a non-uni env"))
      (= tn 0x4e53594d) (d-emit-symref cx node env)
      (= tn 0x4e534221) (d-emit-set-bang cx node env)
      (= tn 0x4e565246) (gap! "w5-emit-typed: var (the current frame gaps)")
      (= tn 0x4e515420) (gap! "w5-emit-typed: quote (the current frame gaps)")
      (= tn 0x4e494e54) (d-w6-emit-interop cx node env)
      (= tn 0x4e4e4557) (d-w6-emit-new cx node env)
      (= tn 0x4e544852) (cu/pair (cu/dsl-list1 'wasm/unreachable) 0x7f)
      :else (gap! (str "w5-emit-typed: type " tn " (the current frame gaps)")))))

;; THE POSITION MARKS on the backend's path (the A5+A2+source-map collation): the byte emitter marks where a node's code
;; begins and ends against the module's byte length (jit_wasm.vs w5-emit-typed / w5-emit-test / w5-emit-tail:
;; rt-pos-enter / rt-pos-leave); a node here is a form the encoder writes later, so the form takes the IR node's
;; source-location record (rt-pos-link, program-runtime THE SOURCE-LOCATION TABLE) and vs.wasm.encode/enc! marks it as
;; it writes it. No form changes: no byte the encoder writes depends on a record.
(defn d-emit-typed
  "w5-emit-typed: the VALUE-position typed walk -> [form mt], the form carrying node's source-location record"
  [cx node env]
  (let [r (d-ah-hook cx node env (d-emit-typed-node cx node env))]   ;; THE CALL-ARGUMENT HOLDS (jit_wasm.vs): an argument in flight is held
    (vs.wasm.backend/rt-pos-link (cu/pair-form r) node)
    r))

(defn d-emit-recur
  "w5-emit-recur: every arg at its loop slot's machine type — a held loop local's arg held where it is produced, and the previous
   values of the held slots given back once EVERY arg is evaluated (they ride the LAST arg, which passes through the r.l calls:
   round 3, the round-2b audit's M-1: a later arg may still read an old value) — the slots set, the held lets the branch leaves
   released, then br to the loop's label lbl (the emitter's relative depth). The emitter pushes ALL the args and then local.sets
   them in reverse — every arg read at its old value before any slot is written — which is wasm/set-all!"
  [cx node env lbl slots]
  (let [mb (cx-mb cx)
        argc (jw/recur-argc node)   ;; an IRRecur's args (jw/-ir-args): `ir-call-argc` reads IRCall's slot in a program
        hf (jw/w5-hold-fi env)
        lid (jw/w5-hold-loop-id env)
        ho (jw/w5-recur-held-slots env hf lid slots argc)
        ;; each arg as jw/w5-recur-arg reads it (an `(identity <local>)` is the local, FIXES-d1.md unit c); a held loop local's
        ;; arg held, and the LAST arg carrying the releases of the held slots' previous values. A loop, not a closure: a member's closure captures at most four
        ;; values (u.C0-u.C4) and this one would capture seven — the member then frames in another frame and the backend
        ;; gaps on every function with a recur (MEASURED in this round: reverting d-emit-recur alone framed them again)
        args (loop [i 0 acc (cu/dsl-list0)]
               (if (< i argc)
                 (let [a (cu/pair-form (d-emit-as cx (jw/w5-recur-arg node i) env (jw/w5-env-get env (jw/-vnth slots i))))
                       held (if (>= hf 0) (= (jw/w5-env-get env (jw/w5-holdmark (jw/-vnth slots i))) (- -1 lid)) false)
                       h (if held (d-hold-form cx env a) a)
                       v (if (= i (- argc 1)) (d-rel-all cx env ho h (jw/w5-env-get env (jw/-vnth slots i))) h)]
                   (recur (inc i) (cu/form-conj acc v)))
                 acc))
        sets (cond
               (= argc 0) (cu/dsl-list0)
               (= argc 1) (cu/dsl-list1 (cu/dsl-list3 'wasm/set! (lsym (jw/windex mb (jw/-vnth slots 0))) (cu/form-nth args 0)))
               :else (cu/dsl-list1 (cu/dsl-list* 'wasm/set-all! (cu/form-concat (cu/dsl-list1 (cu/vec-form (cu/form-range argc (fn [i] (lsym (jw/windex mb (jw/-vnth slots i))))))) args))))
        ;; L24 K7: the carried locals kept again in the carry scope (the values they replace dropped)
        cd (jw/w5-cx-depth env lid)
        sets (if (>= cd 0) (d-cx-keep-all cx env (+ (jw/w5-sc-base mb env) cd) slots sets) sets)
        rels (if (>= hf 0) (d-rel-neutral cx env (jw/w5-hold-marks env lid slots) sets) sets)
        rels (if (jw/w5-sc-on? mb env) (d-sc-close-neutral-all cx env (jw/w5-sc-depth env) (jw/w5-sc-recur-base env) rels) rels)   ;; L24
        ;; T1 (jw/w5-emit-recur): a recur of a T1 loop's rung copy leaves for the bail landing when the door set the bail value
        ts (jw/w5-t1-slot env)
        rels (if (and (>= ts 0) (jw/w5-hold-in? slots ts))
               (cu/form-conj rels (cu/dsl-list3 'wasm/br-if 't1-bail
                                                (if (= (jw/w5-t1-k env) 2)   ;; THE K-CARRY: either carry's bail value leaves
                                                  (cu/dsl-list3 'wasm/bit-or (lsym (jw/w5-t1-bx-j mb env 0)) (lsym (jw/w5-t1-bx-j mb env 1)))
                                                  (lsym (+ (jw/numbox-scratch mb) (jw/w5-t1-off env) 1)))))
               rels)]
    (if (= (cu/form-count rels) 0)
      (cu/dsl-list2 'wasm/br lbl)
      (cu/dsl-list* 'wasm/do (cu/form-conj rels (cu/dsl-list2 'wasm/br lbl))))))

;; ══ T1, THE RAW ACCUMULATOR CARRY — the DSL twins of jit_wasm.vs's w5-emit-t1-door / w5-emit-t1-loop (every decision is
;; jw/w5-t1-*'s: the plan, the door's admission, the frame's two T1 locals, the remap layer) ═══════════════════════════════════

(defn d-dbl-test
  "w5-emit-dbl-test: THE DOUBLE TEST (U2 step 3, the Double door) — i32 1 when the handle in local t is a FLOAT64 box inside the
   slab that is not a LONG box by its mark, else 0; asked only after d-long-test answered 0"
  [t]
  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u t (int-form 65536))
                0
                (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u t (slab-end))
                              0
                              (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load t) -151587082)
                                            (cu/dsl-list2 'wasm/zero?
                                                          (cu/dsl-list3 'wasm/bit-and
                                                                        (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load t :offset 8) (int-form 843141205))
                                                                        (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load t :offset 12) (int-form 543649388))))
                                            0))))

(defn d-t1-door-d
  "w5-emit-t1-door-d: THE DOUBLE DOOR's arm — the f64 carry, then x boxed into t; a Long (d-long-test) read as its long and
   converted, a Double (d-dbl-test) read as its f64, anything else the node's own row over the boxed carry and t, its answer held
   into the bail local and 0.0 in x's place; then f64.add / f64.sub (d-dbl-op)"
  [cx node env op j]
  (let [mb (cx-mb cx)
        lc (lsym (jw/w5-t1-carry-j mb env j))
        lbx (lsym (jw/w5-t1-bx-j mb env j))
        t (lsym (jw/w5-mmap-scratch mb))
        noff (jw/-wcoff node)]
    (when (< noff 0) (gap! "w5-emit-t1-door: the callee leaf"))
    (let [row (dcall-form cx (cu/dsl-list2 (d-box-local cx lc (jw/w6-mt-dbl)) t) noff (jw/wu-fi-d2))
          bail (if (>= (jw/w5-hold-fi env) 0) (d-hold-form cx env row) row)]
      (d-dbl-op op lc
                         (d-door-x cx (jw/call-arg node (jw/w5-t1-x-idx node (jw/w5-t1-slot-j env j))) env 0x7c   ;; U2 step 5b
                                   (jw/w5-mmap-scratch mb)
                                   (cu/dsl-list6 'wasm/if :- :f64 (d-long-test t)
                                                 (cu/dsl-list2 'wasm/f64-convert-i64 (d-lng-of t))
                                                 (cu/dsl-list6 'wasm/if :- :f64 (d-dbl-test t)
                                                               (cu/dsl-list4 'wasm/f64-load t :offset 16)
                                                               (cu/dsl-list3 'wasm/do (cu/dsl-list3 'wasm/set! lbx bail) (cu/dsl-list2 'wasm/f64-const "0")))))))))

(defn d-t1-door-lo
  "w5-emit-t1-door-lo: (+ acc x) / (- acc x) / (* acc x) in a rung copy — the carry, then x boxed into the derived i32 scratch t; a Long in
   any representation (d-long-test, THE LONG ARM) read as its long, anything else the node's own row over the boxed carry and t, its answer held (the frame's
   hold imports) into the bail local and 0 in x's place; then the long op over the carry and that — bare (unit N: it wraps),
   or d-long-checked under the throw mode's name (jw/w5-range-safe-env?). ov nil: the door as it always was. THE OUTER OP
   (second wave, written 2026-12-18, NOT BUILT, NOT TESTED): ov the outer node `(rem node k)` and lbl the label of the block
   d-t1-over opens around the feed — the slow arm's value is then ov's own row over the inner row's answer and k boxed (a
   local's long through d-box-local, a literal through the boxed walk: d-mmap-vals-boxed's two forms), held as the door's
   was, and the arm leaves the feed with a 0: `(wasm/block X :- :i64 0 (wasm/br lbl))`, the byte route's
   `block (result i64) i64.const 0 br N end`"
  [cx node env op j ov lbl]
  (let [mb (cx-mb cx)
        lc (lsym (jw/w5-t1-carry-j mb env j))
        lbx (lsym (jw/w5-t1-bx-j mb env j))
        ti (jw/w5-mmap-scratch mb)
        t (lsym ti)
        noff (jw/-wcoff node)
        noff2 (if (nil? ov) 0 (jw/-wcoff ov))]
    (when (or (< noff 0) (< noff2 0)) (gap! "w5-emit-t1-door: the callee leaf"))
    (let [row1 (dcall-form cx (cu/dsl-list2 (d-box-local cx lc (jw/w6-mt-long)) t) noff (jw/wu-fi-d2))
          row (if (nil? ov)
                row1
                (let [k (jw/call-arg ov 1)
                      kf (if (= (jw/ir-type-key k) 0x4e4c4f43)
                           (d-box-local cx (lsym (jw/w5-rung-local-index mb k env)) (jw/w6-mt-long))
                           (cu/pair-form (d-emit-as-boxed cx k env host-type)))]
                  (dcall-form cx (cu/dsl-list2 row1 kf) noff2 (jw/wu-fi-d2))))
          bail (if (>= (jw/w5-hold-fi env) 0) (d-hold-form cx env row) row)
          zero (if (nil? ov) 0 (cu/dsl-list6 'wasm/block (cu/fresh-label "X") :- :i64 0 (cu/dsl-list2 'wasm/br lbl)))
          x (d-door-x cx (jw/call-arg node (jw/w5-t1-x-idx node (jw/w5-t1-slot-j env j))) env 0x7e ti   ;; U2 step 5b
                      (cu/dsl-list6 'wasm/if :- :i64 (d-long-test t)   ;; THE LONG ARM (U2 step 3)
                                    (d-lng-of t)
                                    (cu/dsl-list3 'wasm/do (cu/dsl-list3 'wasm/set! lbx bail) zero)))]
      (if (jw/w5-range-safe-env? node env)                             ;; unit N: the carry wraps; checked under the throw mode's name
        (cu/dsl-list3 (cond (= op 1) 'wasm/+ (= op 2) 'wasm/- :else 'wasm/*) lc x)   ;; THE MULTIPLY FEED (jw/w5-t1-x-idx)
        (d-long-checked cx node op lc x 2 -1 0)))))

(defn d-t1-door-l
  "w5-emit-t1-door-l: d-t1-door-lo with no outer op"
  [cx node env op j]
  (d-t1-door-lo cx node env op j nil nil))

(defn d-t1-over
  "w5-emit-t1-over, THE OUTER OP's feed (second wave, written 2026-12-18, NOT BUILT, NOT TESTED): node is `(rem D k)` /
   `(quot D k)` / `(mod D k)` with D a long carry's door (jw/w5-t1-over-j) — `(wasm/block V :- :i64 <d-rung-divmod-ab over
   the door with node as its outer op, and k raw>)`. The door's slow arm leaves V with 0, the feed's boxed value already
   in the carry's bail local"
  [cx node env op]
  (let [d (jw/call-arg node 0) j (jw/w5-t1-over-j node env) lbl (cu/fresh-label "V")]
    (when (or (< j 0) (< (jw/-wcoff node) 0)) (gap! "w5-emit-t1-over: no door, or no callee leaf"))
    (let [a (d-t1-door-lo cx d env (jw/w5-rung-op d) j node lbl)
          b (d-emit-rung cx (jw/call-arg node 1) env (jw/w6-mt-long))]
      (cu/dsl-list5 'wasm/block lbl :- :i64 (d-rung-divmod-ab cx node op a b)))))

(defn d-t1-door
  "w5-emit-t1-door: the Double door under jw/w5-t1-dbl? (d-t1-door-d), else the long door (d-t1-door-l)"
  [cx node env op]
  (let [j (jw/w5-t1-door-j node env)]
    (if (jw/w5-t1-dbl-j? env j) (d-t1-door-d cx node env op j) (d-t1-door-l cx node env op j))))

(defn d-emit-t1-loop
  "w5-emit-t1-loop: `(block :- :i32 (block t1-bail (set! bail 0) <the rung copy> (br out)) <the boxed copy, THE BAIL ENTRY>)`
   -> [form host-type]. The rung copy is d-emit-loop-at1 under the rung copy's env (jw/w5-t1-env) with the accumulator's
   slot remapped to the frame's carry local (jw/w5-t1-remap-on / -off around it: the forms are built here, so the remap
   covers exactly the rung copy's windex reads); a rung copy's recur leaves through `(br-if t1-bail bail)` (d-emit-recur).
   The label t1-bail is the innermost of its name wherever a rung copy's recur names it: jw/w5-t1-plan takes no loop inside
   a rung copy, and a landing is outside its bail block"
  [cx node env a]
  (let [mb (cx-mb cx)
        slots (jw/w5-loop-slots node)
        as (jw/w5-t1-host-idxs (jw/w5-loop-mts node env) (jw/nbinds node))
        k (jw/-vcount as)
        e1 (jw/w5-t1-plan-env node env as)   ;; THE DOUBLE DOOR / THE K-CARRY: each carry at its own type
        s (jw/-vnth slots a)
        s1 (if (= k 2) (jw/-vnth slots (jw/-vnth as 1)) -1)
        bx (jw/w5-t1-bx-j mb env 0)
        out (cu/fresh-label "T")
        tok (jw/w5-t1-remap-on mb s (jw/w5-t1-carry-j mb e1 0))
        tok1 (if (= k 2) (jw/w5-t1-remap-on mb s1 (jw/w5-t1-carry-j mb e1 1)) -1)
        rung (cu/pair-form (d-emit-loop-at1 cx node e1 host-type))
        _ (when (= k 2) (jw/w5-t1-remap-off mb s1 tok1))
        _ (jw/w5-t1-remap-off mb s tok)
        zero (if (= k 2)
               (cu/dsl-list3 'wasm/do (cu/dsl-list3 'wasm/set! (lsym bx) 0) (cu/dsl-list3 'wasm/set! (lsym (jw/w5-t1-bx-j mb env 1)) 0))
               (cu/dsl-list3 'wasm/set! (lsym bx) 0))
        fix (fn [j] (let [lb (lsym (jw/w5-t1-bx-j mb env j))]
                      (cu/dsl-list3 'wasm/when (cu/dsl-list2 'wasm/zero? lb)
                                    (cu/dsl-list3 'wasm/set! lb (d-box-local cx (lsym (jw/w5-t1-carry-j mb e1 j)) (jw/w5-t1-carry-mt-j e1 j))))))
        land (cu/pair-form (d-emit-loop-at2 cx node env host-type bx a))
        land (if (= k 2)
               (cu/dsl-list5 'wasm/do (fix 0) (fix 1)
                             (cu/dsl-list3 'wasm/set! (lsym (jw/windex mb s1)) (lsym (jw/w5-t1-bx-j mb env 1)))
                             land)
               land)]
    (cu/pair (cu/dsl-list6 'wasm/block out :- :i32
                           (cu/dsl-list5 'wasm/block 't1-bail zero rung (cu/dsl-list2 'wasm/br out))
                           land)
             host-type)))

(defn d-emit-lb-loop
  "w5-emit-lb-loop, THE BOUND EDGE (type-system U2): `(block :- rmt (block skip (br-if skip (zero? <long-test b>)) (set! carry
   <lng-of b>) <the loop, b a rung long in the carry> (br out)) <the loop as it was>)` -> [form rmt]. The bound copy is
   d-emit-loop-at1 under jw/w5-lb-env with b's slot remapped to the frame's T1 carry local (jw/w5-t1-remap-on / -off around
   it, b's own local read before the remap); jw/w5-lb-plan decides"
  [cx node env rt b]
  (let [mb (cx-mb cx)
        rmt (jw/w5-lb-rmt node env rt)
        carry (+ (jw/numbox-scratch mb) (jw/w5-t1-off env))
        lbs (lsym (jw/windex mb b))
        out (cu/fresh-label "B")
        skip (cu/fresh-label "S")
        tok (jw/w5-t1-remap-on mb b carry)
        rung (cu/pair-form (d-emit-loop-at1 cx node (jw/w5-lb-env env b) rmt))
        _ (jw/w5-t1-remap-off mb b tok)
        land (cu/pair-form (d-emit-loop-at1 cx node env rmt))]
    (cu/pair (cu/dsl-list6 'wasm/block out :- (vt-kw (jw/w6-valtype rmt))
                           (cu/dsl-list6 'wasm/block skip
                                         (cu/dsl-list3 'wasm/br-if skip (cu/dsl-list2 'wasm/zero? (d-long-test lbs)))
                                         (cu/dsl-list3 'wasm/set! (lsym carry) (d-lng-of lbs))
                                         rung (cu/dsl-list2 'wasm/br out))
                           land)
             rmt)))

(defn d-emit-tail-node
  "w5-emit-tail-node: the TAIL-position walk of a loop body (the frame's fn-level loop, or a loop form) — a recur
   branches to the loop's label lbl, an if / do / let walks its tail, anything else is the loop's value at rmt"
  [cx node env rmt lbl slots]
  (let [mb (cx-mb cx) tn (jw/ir-type-key node)]
    (cond
      (= tn 0x4e524543) (d-emit-recur cx node env lbl slots)
      (= tn 0x4e494620)
      (let [test (d-emit-test cx (jw/ir-if-test node) env)
            th (d-emit-tail cx (jw/ir-if-then node) env rmt lbl slots)
            el (d-emit-tail cx (jw/ir-if-else node) env rmt lbl slots)]
        (cu/dsl-list6 'wasm/if :- (cond (= rmt 0x7c) :f64 (jw/w5-rung-type? rmt) (vt-kw (jw/w6-valtype rmt)) :else :i32) test th el))
      (= tn 0x4e444f20)
      (let [n (jw/forms-count node)]
        (if (= n 0)
          (d-tail-release cx env (cu/pair-form (d-emit-as cx node env rmt)) rmt)
          (let [stmts (cu/form-range (- n 1) (fn [i] (d-emit-stmt cx (jw/forms-nth node i) env)))
                tail (d-emit-tail cx (jw/forms-nth node (- n 1)) env rmt lbl slots)]
            (if (= n 1) tail (cu/dsl-list* 'wasm/do (cu/form-conj stmts tail))))))
      (= tn 0x4e4c4554)
      (let [nb (jw/nbinds node) lid (jw/w5-hold-loop-id env)
            sc (jw/w5-sc-open? mb node env)                                   ;; L24: a tail let opens; a leaf or a recur closes it
            li (+ (jw/w5-sc-base mb env) (jw/w5-sc-depth env))
            env (if sc (jw/w5-sc-open-env-for mb env node) env)]   ;; THE LAZY MARK
        (loop [i 0 e env sets (if sc (cu/dsl-list1 (d-sc-open cx env li node)) (cu/dsl-list0))]
          (if (< i nb)
            (let [slot (jw/ir-bind-slot node i) init (jw/bind-init node i)
                  bl (jw/w5-bit-let? mb node i e)   ;; THE BIT LET (jw/w5-bit-let?): the read's ToInt32, an i32
                  mt (if bl 0x7f (jw/w5-binding-mt init slot e))
                  h (and (jw/w5-hold-slot? e mt) (not (jw/w5-hold-scalar-node? init e)))
                  v (if bl (d-emit-bit-let-init cx init e) (cu/pair-form (d-emit-as cx init e mt)))
                  v (if h (d-hold-form cx e v) v)
                  e1 (jw/w5-env-put e slot mt)
                  bk (jw/w5-nilbool-kind init e)   ;; seen through a let / do / if init (jw/w5-let-boolmark-env, THE INLINER's copy)
                  e1a (jw/w5-nummark-env (if (and (= mt 0x7f) (> bk 0)) (jw/w5-env-put e1 (jw/w5-boolmark slot) bk) e1)
                                          slot mt init e)   ;; a number init marks the slot (jw/w5-num-node?)
                  e1b (if h (jw/w5-env-put e1a (jw/w5-holdmark slot) (- -1 lid)) e1a)]   ;; a held slot: its scope is the loop's tail walk
              (recur (inc i)
                     (if (jw/w5-typekey-call? init) (jw/w5-env-put e1b (jw/w5-typekey-marker slot) 1) e1b)
                     (cu/form-conj sets (cu/dsl-list3 'wasm/set! (lsym (jw/windex mb slot)) v))))
            (let [tail (d-emit-tail cx (jw/ir-body node) e rmt lbl slots)]
              (if (= (cu/form-count sets) 0) tail (cu/dsl-list* 'wasm/do (cu/form-conj sets tail)))))))
      ;; jw/w5-emit-tail-node: a rung loop's exit that never returns — the call, its value dropped, then `unreachable`
      (and (jw/w5-rung-type? rmt) (= tn 0x4e43414c) (jw/w5-ah-noreturn-callee? node))
      (cu/dsl-list3 'wasm/do (cu/dsl-list2 'wasm/drop (cu/pair-form (d-emit-typed cx node env))) (cu/dsl-list1 'wasm/unreachable))
      :else (d-tail-release cx env (cu/pair-form (d-emit-as cx node env rmt)) rmt))))

(defn d-emit-tail
  "w5-emit-tail: d-emit-tail-node's form, carrying node's source-location record (THE POSITION MARKS, above d-emit-typed)"
  [cx node env rmt lbl slots]
  (vs.wasm.backend/rt-pos-link (d-emit-tail-node cx node env rmt lbl slots) node))

(defn d-emit-call
  "w5-emit-call: the callee's core name and the call arms' chain — a core lazy constructor with a call among its arguments
   inside a scope of its own (jw/w5-lazy-arg-scope?, THE LAZY-ARG SCOPE), its answer passing through the close"
  [cx node env]
  (let [mb (cx-mb cx)]
    (if (jw/w5-lazy-arg-scope? mb node env)
      (let [d (jw/w5-sc-depth env)
            r (d-emit-call-cmp cx node (jw/w5-sc-open-env env) (jw/call-core-name node) (jw/-wcnm node))]
        (cu/pair (cu/dsl-list3 'wasm/do (d-sc-open cx env (+ (jw/w5-sc-base mb env) d) nil)
                               (d-sc-close-all cx env (+ d 1) d (cu/pair-form r) (cu/pair-mt r)))
                 (cu/pair-mt r)))
      (d-emit-call-cmp cx node env (jw/call-core-name node) (jw/-wcnm node)))))

;; ══ REGION the call arms (the w5-emit-call chain, then w5-emit-uni-call; skeletons by toolchain/dsl-skeleton.py,
;;    each arm a named gap until ported) ═══════════════════════════════════════════════════════════════════════════

(defn d-emit-compare
  "w5-emit-compare: the numeric compare `name` (< > <= >=) over the operand forms a b — i32.lt_s … at i32 operands,
   f64.lt … at f64 (the DSL head is type-generic: the operands' type picks the instruction, as mt picks it there)"
  [name a b]
  (cu/dsl-list3 (cond (= name "<") 'wasm/< (= name ">") 'wasm/> (= name "<=") 'wasm/<= :else 'wasm/>=) a b))

;; skeleton of jw/w5-emit-call-cmp — arms gap until ported (vs/toolchain/dsl-skeleton.py)
(defn d-emit-call-cmp [cx node env name cn]
  (let [mb (cx-mb cx)]
    (let [argc (jw/ir-call-argc node)]
      (cond
        (and (= argc 2) (jw/w5-compare? name))
        (let [a0 (jw/call-arg node 0)
              a1 (jw/call-arg node 1)
              m0 (jw/w5-value-mt a0 env)
              m1 (jw/w5-value-mt a1 env)
              host? (and (or (jw/uni-flag mb) (jw/host-call-abi mb))
                         (or (= m0 host-type) (= m1 host-type)))
              ;; a FLOAT-box operand compares at f64, as jit_wasm.vs w5-emit-call-cmp (EM7: a demoted slot's f64 was
              ;; truncated to i32 — StrictMath -fmod's `integer overflow`; EM7's HOST/HOST-F64 are main's host-type/host-type-f64)
              opmt (if (or host? (= m0 0x7c) (= m1 0x7c) (= m0 host-type-f64)
                           (= m1 host-type-f64))
                     0x7c
                     0x7f)]
          (if (= opmt 0x7c)
            (let [x (d-emit-num-f64 cx a0 env)
                  y (d-emit-num-f64 cx a1 env)]
              (cu/pair (d-emit-compare name x y) 0x7f))
            (let [x (cu/pair-form (d-emit-as cx a0 env opmt))
                  y (cu/pair-form (d-emit-as cx a1 env opmt))]
              (cu/pair (d-emit-compare name x y) 0x7f))))
        ;; a rung-frame compare / predicate in VALUE position: the fused test's raw 0/1 IS the value, an i32 pair
        ;; (jit_wasm.vs w5-emit-call-cmp: (do (w5-emit-rung-test mb node env) 0x7f)); d-rung-test returns a bare form
        ;; (not F3f's nil? / reduced? fold: test position only, d-emit-test — jit_wasm.vs w5-call-mt-num). The pair is
        ;; the form with its machine type — what every caller of this walk reads (d-emit-as-boxed takes the form and
        ;; the type; jit_wasm.vs's arm answers 0x7f after emitting the test). MEASURED before (2026-11-06, main's
        ;; builder): the bare form was read as a pair, d-coerce matched no arm and gapped the frame — `(let [t (> i 6)] …)`
        ;; or an `or` in a loop that holds a closure (the UNI frame was the only frame for it) compiled to no module
        ;; (docs/vs-cohost/STATUS.md, the emitter defect)
        (and (jw/w5-rung-test? node env) (not (jw/w5-rung-nilfold? node env)) (not (jw/w5-rung-intfold? node env))) (cu/pair (d-rung-test cx node env) 0x7f)
        (and (= argc 2) (or (= name "=") (= name "not="))
             (or (jw/host-abi mb) (jw/host-call-abi mb) (jw/uni-flag mb))
             (jw/w5-typename-eq? node env))
        (d-emit-typename-eq cx node env (= name "not="))
        (and (= argc 2) (or (= name "=") (= name "not="))
             (= (jw/w5-value-mt (jw/call-arg node 0) env) 0x7f)
             (= (jw/w5-value-mt (jw/call-arg node 1) env) 0x7f))
        (let [x (cu/pair-form (d-emit-as cx (jw/call-arg node 0) env 0x7f))
              y (cu/pair-form (d-emit-as cx (jw/call-arg node 1) env 0x7f))]
          (cu/pair (cu/dsl-list3 (if (= name "=") 'wasm/= 'wasm/not=) x y) 0x7f))
        (and (= argc 1) (= name "not")
             (= (jw/w5-value-mt (jw/call-arg node 0) env) 0x7f))
        (let [x (cu/pair-form (d-emit-as cx (jw/call-arg node 0) env 0x7f))]
          ;; a NUMBER operand is truthy, so its `not` is false: evaluated, dropped, 0 (jw/w5-num-node?)
          (cu/pair (if (jw/w5-num-node? (jw/call-arg node 0) env)
                     (cu/dsl-list3 'wasm/do (cu/dsl-list2 'wasm/drop x) 0)
                     (cu/dsl-list2 'wasm/zero? x)) 0x7f))
        (and (= argc 1) (= name "not") (jw/uni-flag mb) (jw/boolbox-abi mb)
             (>= (jw/numbox-scratch mb) 0))
        (d-emit-nilnot-pred cx (jw/call-arg node 0) env false)
        (and (= argc 1) (= name "not") (jw/host-call-abi mb))
        (cu/pair (call-fi cx (jw/boxbool-fi mb)
                          (cu/dsl-list1 (cu/dsl-list2 'wasm/zero?
                                                      (call-fi cx
                                                               (jw/wext-fi-truthy)
                                                               (cu/dsl-list1 (d-host-operand
                                                                               cx
                                                                               (jw/call-arg
                                                                                 node
                                                                                 0)
                                                                               env))))))
                 host-type)
        :else (d-emit-call-pred cx node env name cn)))))

(defn- pred-box-fi
  "the box-bool funcidx the predicate arms box their raw 0/1 through: the frame's own r.bb (boxbool-fi — a uni / wmulti
   / wxc frame marks it, a wext frame's is the default 24; lane p667)"
  [cx]
  (jw/boxbool-fi (cx-mb cx)))

(defn- tk-disj
  "(tk==k0)|(tk==k1)|… — the running disjunction over the CID word @+0 of the operand form off, each key spelled as
   wb/i32-const-int spells it"
  [off keys]
  (loop [i 0 acc nil]
    (if (< i (cu/form-count keys))
      (let [t (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load off) (int-form (cu/form-nth keys i)))]
        (recur (inc i) (if (nil? acc) t (cu/dsl-list3 'wasm/bit-or acc t))))
      acc)))

(defn- sym-bytes
  "the isSym byte test over the operand form off: (len@+16 > 1) & (byte0@+24 == 0x01)"
  [off]
  (cu/dsl-list3 'wasm/bit-and (cu/dsl-list3 'wasm/> (cu/dsl-list4 'wasm/i32-load off :offset 16) 1)
        (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load8-u off :offset 24) 1)))

(defn- guarded-pred
  "the scalar predicates' shared shape over the operand form off: an out-of-slab HANDLE -> 0, else the in-slab body,
   boxed to a canonical BOOL offset -> [form mt]"
  [cx off body]
  (cu/pair (call-fi cx (pred-box-fi cx) (cu/dsl-list1 (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u off (slab-end)) 0 body))) host-type))

(defn d-emit-typekey-pred
  "w5-emit-typekey-pred: the operand's type key @+0 is one of keys (the HANDLE guard false), boxed -> [form mt]"
  [cx operand env keys]
  (let [off (d-host-operand cx operand env)]
    (guarded-pred cx off (tk-disj off keys))))

(defn d-emit-typekey-pred-sf
  "w5-emit-typekey-pred-sf: a slab FORM (r.sf discriminant) answers the type-key disjunction natively, boxed; anything
   else asks the host (u.d1, the callee's name) -> [form mt]"
  [cx node env keys sffi noff]
  (let [off (d-host-operand cx (jw/call-arg node 0) env)]
    (cu/pair (cu/dsl-list6 'wasm/if :- :i32 (call-fi cx sffi (cu/dsl-list1 off))
           (call-fi cx (pred-box-fi cx) (cu/dsl-list1 (tk-disj off keys)))
           (dcall-form cx (cu/dsl-list1 off) noff (jw/wu-fi-d1))) host-type)))

(defn d-emit-kwsym-pred
  "w5-emit-kwsym-pred: (tk==KEYWORD) | ((tk==STRING) & isSym-bytes), HANDLE-guarded, boxed -> [form mt]"
  [cx operand env]
  (let [off (d-host-operand cx operand env)]
    (guarded-pred cx off
                  (cu/dsl-list3 'wasm/bit-or (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load off) 1801812343)
                        (cu/dsl-list3 'wasm/bit-and
                              (cu/dsl-list3 'wasm/bit-and (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load off) -1684234958)
                                    (cu/dsl-list3 'wasm/> (cu/dsl-list4 'wasm/i32-load off :offset 16) 1))
                              (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load8-u off :offset 24) 1))))))

(defn d-emit-stringlit-pred
  "w5-emit-stringlit-pred: (tk==STRING) & !isSym-bytes, HANDLE-guarded, boxed -> [form mt]"
  [cx operand env]
  (let [off (d-host-operand cx operand env)]
    (guarded-pred cx off
                  (cu/dsl-list3 'wasm/bit-and (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load off) -1684234958)
                        (cu/dsl-list2 'wasm/zero? (sym-bytes off))))))

(defn d-emit-gitprefix-pred
  "w5-emit-gitprefix-pred: len >= 10 and the 10-byte prefix \"io.github.\" / \"io.gitlab.\", HANDLE-guarded, boxed
   -> [form mt]"
  [cx operand env]
  (let [off (d-host-operand cx operand env)]
    (guarded-pred cx off
                  (cu/dsl-list3 'wasm/bit-and
                        (cu/dsl-list3 'wasm/bit-and
                              (cu/dsl-list3 'wasm/bit-and
                                    (cu/dsl-list3 'wasm/bit-and (cu/dsl-list3 'wasm/> (cu/dsl-list4 'wasm/i32-load off :offset 16) 9)
                                          (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load off :offset 24) 1731096425))
                                    (cu/dsl-list3 'wasm/bit-or (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load off :offset 28) 1969779817)
                                          (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load off :offset 28) 1634497641)))
                              (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load8-u off :offset 32) 98))
                        (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load8-u off :offset 33) 46)))))

(defn d-emit-strset-pred
  "w5-emit-strset-pred: exact membership in the constant rows [len pat0 mask0 pat1 mask1 pat2 mask2 …] (a word read
   only where its mask is non-zero), OR-folded, HANDLE-guarded, boxed -> [form mt]"
  [cx operand env consts]
  (let [off (d-host-operand cx operand env)
        n (cu/form-count consts)
        word (fn [at m p] (cu/dsl-list3 'wasm/= (cu/dsl-list3 'wasm/bit-and (cu/dsl-list4 'wasm/i32-load off :offset at) (int-form m)) (int-form p)))
        body (loop [i 0 acc nil]
               (if (< i n)
                 (let [L (cu/form-nth consts i) p0 (cu/form-nth consts (+ i 1)) m0 (cu/form-nth consts (+ i 2))
                       p1 (cu/form-nth consts (+ i 3)) m1 (cu/form-nth consts (+ i 4))
                       p2 (cu/form-nth consts (+ i 5)) m2 (cu/form-nth consts (+ i 6))
                       t0 (cu/dsl-list3 'wasm/bit-and (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load off :offset 16) L) (word 24 m0 p0))
                       t1 (if (not= m1 0) (cu/dsl-list3 'wasm/bit-and t0 (word 28 m1 p1)) t0)
                       t2 (if (not= m2 0) (cu/dsl-list3 'wasm/bit-and t1 (word 32 m2 p2)) t1)]
                   (recur (+ i 7) (if (nil? acc) t2 (cu/dsl-list3 'wasm/bit-or acc t2))))
                 acc))]
    (guarded-pred cx off body)))

(defn d-emit-jstype-host-leg
  "w5-emit-jstype-host-leg: the host answer u.d1(x, the callee's name) -> its form (a boxed offset)"
  [cx node env]
  (dcall-form cx (cu/dsl-list1 (d-host-operand cx (jw/call-arg node 0) env)) (jw/-wcoff node) (jw/wu-fi-d1)))

(defn d-emit-jstype-pred
  "w5-emit-jstype-pred: 0 / a HANDLE (and, rope-host?, a ROPE) ask the host; else the CID-word disjunction over keys,
   boxed -> [form mt]"
  [cx node env keys rope-host?]
  (let [x (jw/call-arg node 0)
        host (d-emit-jstype-host-leg cx node env)
        disj (loop [i 0 acc nil]
               (if (< i (cu/form-count keys))
                 (let [t (d-eq-emit-word-eq cx x env (cu/form-nth keys i))]
                   (recur (inc i) (if (nil? acc) t (cu/dsl-list3 'wasm/bit-or acc t))))
                 acc))
        boxed (call-fi cx (pred-box-fi cx) (cu/dsl-list1 disj))]
    (cu/pair (cu/dsl-list6 'wasm/if :- :i32 (d-eq-emit-bad? cx x env)
           host
           (if rope-host?
             (cu/dsl-list6 'wasm/if :- :i32 (d-eq-emit-word-eq cx x env -1111638359) host boxed)
             boxed)) host-type)))

(defn d-emit-jstypeof
  "w5-emit-jstypeof: the typeof string natively for INT32 / STRING_LEAF / BOOL / NIL (emit-time interned leaves), the
   host leg for 0, a HANDLE and every other block -> [form mt]"
  [cx node env]
  (let [x (jw/call-arg node 0)
        host (d-emit-jstype-host-leg cx node env)
        we (fn [w] (d-eq-emit-word-eq cx x env w))]
    (cu/pair (cu/dsl-list6 'wasm/if :- :i32 (d-eq-emit-bad? cx x env)
           host
           (cu/dsl-list6 'wasm/if :- :i32 (we -791621423)
                 (jw/wasm-intern-str "number")
                 (cu/dsl-list6 'wasm/if :- :i32 (we -1684234958)
                       (jw/wasm-intern-str "string")
                       (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/bit-or (we -1414812757) (we -2004318072))
                             (jw/wasm-intern-str "boolean")
                             (cu/dsl-list6 'wasm/if :- :i32 (we -353703190)
                                   (jw/wasm-intern-str "object")
                                   host))))) host-type)))

(defn d-emit-charcode0
  "w5-emit-charcode0: an ASCII-led non-empty STRING_LEAF's byte0, -1 for an empty string or a non-string block, the
   host leg for 0 / a HANDLE / a non-ASCII lead byte / a ROPE; each native leg boxed through r.bi (funcidx 0)
   -> [form mt]"
  [cx node env]
  (let [x (jw/call-arg node 0)
        host (d-emit-jstype-host-leg cx node env)
        off (d-host-operand cx x env)]
    (cu/pair (cu/dsl-list6 'wasm/if :- :i32 (d-eq-emit-bad? cx x env)
           host
           (cu/dsl-list6 'wasm/if :- :i32 (d-eq-emit-word-eq cx x env -1684234958)
                 (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/> (cu/dsl-list4 'wasm/i32-load off :offset 16) 0)
                       (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u (cu/dsl-list4 'wasm/i32-load8-u off :offset 24) 128)
                             (call-fi cx 0 (cu/dsl-list1 (cu/dsl-list4 'wasm/i32-load8-u off :offset 24)))
                             host)
                       (call-fi cx 0 (cu/dsl-list1 -1)))
                 (cu/dsl-list6 'wasm/if :- :i32 (d-eq-emit-word-eq cx x env -1111638359)
                       host
                       (call-fi cx 0 (cu/dsl-list1 -1))))) host-type)))

(defn d-w6k-emit-is-object
  "w6k-emit-is-object: object-or-form? over the scratch operand — 0 false, a HANDLE unreachable, else the OBJECT-kind
   CID set | CID 0 | a collection root | a NODE/ANODE block, boxed -> [form mt]"
  [cx operand env]
  (let [s (w6k-s cx)
        ks (cu/form-concat (cu/dsl-list6 1986356000 1835102240 1936028704 1801812343 1919383664 1650746723) (cu/dsl-list3 1918989423 1397117517 1396854340))
        lo-set (loop [i 0 acc (d-w6k-emit-lo-eq cx 1818850164)]          ;; an index walk: `rest` trips in a member
                 (if (< i (cu/form-count ks)) (recur (inc i) (cu/dsl-list3 'wasm/bit-or acc (d-w6k-emit-lo-eq cx (cu/form-nth ks i)))) acc))
        chain (cu/dsl-list3 'wasm/bit-or
                    (cu/dsl-list3 'wasm/bit-or (cu/dsl-list3 'wasm/bit-or lo-set (cu/dsl-list2 'wasm/zero? (d-w6k-emit-lo cx)))
                          (d-w6k-emit-coll-root-p cx))
                    (d-w6k-emit-node-p cx))]
    (cu/pair (cu/dsl-list3 'wasm/do (d-w6k-emit-operand-to-scratch cx operand env)
           (call-fi cx (jw/boxbool-fi (cx-mb cx))
                    (cu/dsl-list1 (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list2 'wasm/zero? s)
                           0
                           (cu/dsl-list6 'wasm/if :- :i32 (d-w6k-emit-handle-p cx) (cu/dsl-list1 'wasm/unreachable) chain))))) host-type)))

;; skeleton of jw/w5-emit-call-pred — arms gap until ported (vs/toolchain/dsl-skeleton.py)
(defn d-emit-call-pred
  [cx node env name cn]
  (let [mb (cx-mb cx)]
    (let [argc (jw/ir-call-argc node)]
      (cond
        (and (= argc 1)
          (or (= name "reader-symbol?")
            (and (= cn "symbol-form?") (jw/uni-flag mb) (jw/str-idem-arg? (jw/call-arg node 0))))
          (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (call-fi cx (pred-box-fi cx)
                      (cu/dsl-list1 (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u off (slab-end))
                             0
                             (cu/dsl-list3 'wasm/bit-and
                                   (cu/dsl-list3 'wasm/bit-and (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load off) -1684234958)
                                         (cu/dsl-list3 'wasm/> (cu/dsl-list4 'wasm/i32-load off :offset 16) 1))
                                   (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load8-u off :offset 24) 1))))) host-type))
        (and (= argc 1) (= name "nil?") (jw/uni-flag mb) (jw/boolbox-abi mb) (>= (jw/numbox-scratch mb) 0))
          (d-emit-nilnot-pred cx (jw/call-arg node 0) env true)
        (and (= argc 1) (= name "quote-nilish?") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (d-emit-typekey-pred cx (jw/call-arg node 0) env (cu/dsl-list1 -353703190))
        (and (= argc 1) (= name "js-string?") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (d-emit-typekey-pred cx (jw/call-arg node 0) env (cu/dsl-list1 -1684234958))
        (and (= argc 1) (= name "analyzer-string?") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (d-emit-typekey-pred cx (jw/call-arg node 0) env (cu/dsl-list1 -1684234958))
        (and (= argc 1) (= name "js-boolean?") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (d-emit-typekey-pred cx (jw/call-arg node 0) env (cu/dsl-list2 -1414812757 -2004318072))
        (and (= argc 1) (= name "quote-not-object?") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (d-emit-typekey-pred cx (jw/call-arg node 0) env (cu/dsl-list4 -791621423 -1684234958 -1414812757 -2004318072))
        (and (= argc 1) (= name "string-literal?") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (d-emit-stringlit-pred cx (jw/call-arg node 0) env)
        (and (= argc 1) (= name "git-prefix-ns?") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (d-emit-gitprefix-pred cx (jw/call-arg node 0) env)
        (and (= argc 1) (= name "special-form?") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (d-emit-strset-pred cx (jw/call-arg node 0) env (jw/w5-special-form-consts))
        (and (= argc 1) (= name "form-list?") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (d-emit-typekey-pred cx (jw/call-arg node 0) env (cu/dsl-list1 1818850164))
        (and (= argc 1) (= name "form-vector?") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (d-emit-typekey-pred cx (jw/call-arg node 0) env (cu/dsl-list1 1986356000))
        (and (= argc 1) (= name "reader-keyword?") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (d-emit-typekey-pred cx (jw/call-arg node 0) env (cu/dsl-list1 1801812343))
        (and (= argc 1) (= name "form-map?") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (d-emit-typekey-pred cx (jw/call-arg node 0) env (cu/dsl-list1 1835102240))
        (and (= argc 1) (= cn "object-or-form?") (jw/w6k-arm-ok? mb))
          (d-w6k-emit-is-object cx (jw/call-arg node 0) env)
        (and (= argc 1)
          (or (= name "js-array?") (= name "quote-array?") (= name "reader-array?"))
          (or (jw/host-call-abi mb) (jw/uni-flag mb))
          (>= (jw/slabform-fi mb) 0))
          (d-emit-typekey-pred-sf cx node env (cu/dsl-list4 1818850164 1986356000 1835102240 1936028704) (jw/slabform-fi mb) (jw/callee-off node))
        (and (= argc 1) (= name "quote-keyword-or-symbol?") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (d-emit-kwsym-pred cx (jw/call-arg node 0) env)
        (and (= argc 1)
          (= cn "string-form?")
          (jw/uni-flag mb)
          (>= (jw/-wcoff node) 0)
          (jw/str-idem-arg? (jw/call-arg node 0)))
          (d-emit-jstype-pred cx node env (cu/dsl-list1 -1684234958) true)
        (and (= argc 1)
          (= cn "boolean-form?")
          (jw/uni-flag mb)
          (>= (jw/-wcoff node) 0)
          (jw/str-idem-arg? (jw/call-arg node 0)))
          (d-emit-jstype-pred cx node env (cu/dsl-list2 -1414812757 -2004318072) false)
        (and (= argc 1)
          (= cn "keyword-form?")
          (jw/uni-flag mb)
          (>= (jw/-wcoff node) 0)
          (jw/str-idem-arg? (jw/call-arg node 0)))
          (d-emit-jstype-pred cx node env (cu/dsl-list1 1801812343) false)
        (and (= argc 1)
          (= cn "regexp-form?")
          (jw/uni-flag mb)
          (>= (jw/-wcoff node) 0)
          (jw/str-idem-arg? (jw/call-arg node 0)))
          (d-emit-jstype-pred cx node env (cu/dsl-list1 1919383664) false)
        (and (= argc 1)
          (= cn "form-set?")
          (jw/uni-flag mb)
          (>= (jw/-wcoff node) 0)
          (jw/str-idem-arg? (jw/call-arg node 0)))
          (d-emit-jstype-pred cx node env (cu/dsl-list1 1936028704) false)
        (and (= argc 1)
          (= cn "js-typeof")
          (jw/uni-flag mb)
          (>= (jw/-wcoff node) 0)
          (jw/str-idem-arg? (jw/call-arg node 0))
          (>= (jw/wasm-intern-str "number") 0)
          (>= (jw/wasm-intern-str "string") 0)
          (>= (jw/wasm-intern-str "boolean") 0)
          (>= (jw/wasm-intern-str "object") 0))
          (d-emit-jstypeof cx node env)
        (and (= argc 1)
          (= cn "char-code-at-0")
          (jw/uni-flag mb)
          (>= (jw/-wcoff node) 0)
          (jw/str-idem-arg? (jw/call-arg node 0)))
          (d-emit-charcode0 cx node env)
        :else
          (d-emit-call-node cx node env name cn)))))

(defn- ld32 "i32.load of the address form p at byte offset o (natural alignment; no offset immediate at 0)" [p o]
  (if (= o 0) (cu/dsl-list2 'wasm/i32-load p) (cu/dsl-list4 'wasm/i32-load p :offset o)))

(defn- slab-guard-form
  "the native read arms' out-of-slab HANDLE guard over the operand form off: off >= memory.size*65536 answers the
   i32 form h (0, or a host leg), else the in-slab form v"
  [off h v]
  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u off (slab-end)) h v))

(defn d-w6-emit-guarded-node-i32-read
  "w6-emit-guarded-node-i32-read: word `field` of a flat node operand — a handle reads 0, an INT32 box is unboxed to
   the node offset in its payload @+16 first, a raw flat offset is read directly -> its form (an i32)"
  [cx operand env field]
  (let [off (d-host-operand cx operand env)]
    (slab-guard-form off 0
                     (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/= (ld32 off 0) -791621423)
                           (ld32 (ld32 off 16) field)
                           (ld32 off field)))))

;; skeleton of jw/w5-emit-call-node — arms gap until ported (vs/toolchain/dsl-skeleton.py)
(defn d-emit-call-node
  [cx node env name cn]
  (let [mb (cx-mb cx)]
    (let [argc (jw/ir-call-argc node)]
      (cond
        (and (= argc 1)
          (or (= name "form-count") (= name "js-length") (= name "polymorphic-count") (= name "scope-form-count"))
          (or (jw/host-call-abi mb) (jw/uni-flag mb))
          (>= (jw/slabform-fi mb) 0))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (cu/dsl-list6 'wasm/if :- :i32 (call-fi cx (jw/slabform-fi mb) (cu/dsl-list1 off))
                   (ld32 off 16)
                   (unbox-int-form cx (dcall-form cx (cu/dsl-list1 off) (jw/callee-off node) (jw/wu-fi-d1)) false)) 0x7f))
        (and (= argc 1)
          (or (= cn "ir-type-key") (= cn "get-type-name"))
          (or (jw/host-abi mb) (jw/host-call-abi mb) (jw/uni-flag mb)))
          (cu/pair (d-w6-emit-guarded-node-i32-read cx (jw/call-arg node 0) env 0) 0x7f)
        (and (= argc 1)
          (or (= cn "ir-lit-int") (= cn "ir-lit-kind"))
          (or (jw/host-abi mb) (jw/host-call-abi mb) (jw/uni-flag mb)))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (slab-guard-form off 0 (ld32 off (if (= cn "ir-lit-int") 24 28))) 0x7f))
        (and (= argc 1)
          (or (= cn "ir-if-test")
            (= cn "ir-if-then")
            (= cn "ir-if-else")
            (= cn "ir-call-fn")
            (= cn "ir-set-bang-target")
            (= cn "ir-set-bang-val")
            (= cn "ir-body"))
          (or (jw/host-abi mb) (jw/host-call-abi mb) (jw/uni-flag mb)))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)
                field (cond (or (= cn "ir-if-test") (= cn "ir-call-fn") (= cn "ir-set-bang-target")) 24
                            (= cn "ir-if-else") 32
                            :else 28)]
            (cu/pair (slab-guard-form off 0 (ld32 off field)) host-type))
        (and (= argc 1)
          (or (= cn "ir-call-argc") (= cn "param-count"))
          (or (jw/host-abi mb) (jw/host-call-abi mb) (jw/uni-flag mb)))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (slab-guard-form off 0 (ld32 (ld32 off (if (= cn "ir-call-argc") 28 24)) 16)) 0x7f))
        :else
          (d-emit-call-node-idx cx node env name cn)))))

(defn- elem-addr-form
  "the indexed-element address the native read arms compute: base + k, then + idx * stride (base, idx forms)"
  [base k idx stride]
  (cu/dsl-list3 'wasm/+ (cu/dsl-list3 'wasm/+ base k) (cu/dsl-list3 'wasm/* idx stride)))

(defn d-emit-irget
  "w5-emit-irget: (ir-get receiver KEY) at the -wirgf field offset — internId @+24 a raw i32, else a slab offset
   -> [form mt]"
  [cx node env off]
  (if (= off 24)
    (cu/pair (d-w6-emit-guarded-node-i32-read cx (jw/call-arg node 0) env 24) 0x7f)
    (cu/pair (d-w6-emit-guarded-node-i32-read cx (jw/call-arg node 0) env off) host-type)))

(defn d-emit-irnth
  "w5-emit-irnth: (ir-nth list i) over an IR forms-list offset — formNth i32.load[list + 24 + i*4], a handle 0
   -> [form mt]"
  [cx node env]
  (let [lst (d-host-operand cx (jw/call-arg node 0) env)]
    (cu/pair (slab-guard-form lst 0 (ld32 (elem-addr-form lst 24 (d-emit-idx cx (jw/call-arg node 1) env) 4) 0)) host-type)))

;; skeleton of jw/w5-emit-call-node-idx — arms gap until ported (vs/toolchain/dsl-skeleton.py)
(defn d-emit-call-node-idx
  [cx node env name cn]
  (let [mb (cx-mb cx)]
    (let [argc (jw/ir-call-argc node)]
      (cond
        (and (= argc 2) (= cn "call-arg") (or (jw/host-abi mb) (jw/host-call-abi mb) (jw/uni-flag mb)))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (slab-guard-form off 0 (ld32 (elem-addr-form (ld32 off 28) 24 (d-emit-idx cx (jw/call-arg node 1) env) 4) 0)) host-type))
        (and (= argc 2)
          (or (= cn "node-word") (= cn "node-word-ref"))
          (or (jw/host-abi mb) (jw/host-call-abi mb) (jw/uni-flag mb)))
          (let [x (jw/call-arg node 0)
                j (jw/call-arg node 1)
                lit-j (if (and (= (jw/ir-type-key j) 0x4e4c4954) (= (jw/ir-lit-kind j) 0)) (jw/ir-lit-int j) -1)
                xf (d-host-operand cx x env)]
            (cu/pair (slab-guard-form xf 0
                              (if (>= lit-j 0)
                                (ld32 xf (* 4 lit-j))
                                (ld32 (cu/dsl-list3 'wasm/+ xf (cu/dsl-list3 'wasm/* (d-emit-idx cx j env) 4)) 0))) (if (= cn "node-word") 0x7f host-type)))
        (and (= argc 2) (= cn "param-slot") (or (jw/host-abi mb) (jw/host-call-abi mb) (jw/uni-flag mb)))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (slab-guard-form off 0
                              (ld32 (ld32 (elem-addr-form (ld32 off 24) 24 (d-emit-idx cx (jw/call-arg node 1) env) 4) 0) 24)) 0x7f))
        (and (= argc 2)
          (= cn "ir-get")
          (or (jw/host-abi mb) (jw/host-call-abi mb) (jw/uni-flag mb))
          (>= (jw/-wirgf node) 0))
          (d-emit-irget cx node env (jw/-wirgf node))
        (and (= argc 2) (= cn "ir-nth") (or (jw/host-abi mb) (jw/host-call-abi mb) (jw/uni-flag mb)))
          (d-emit-irnth cx node env)
        :else
          (d-emit-call-meta cx node env name cn)))))

;; skeleton of jw/w5-emit-call-meta — arms gap until ported (vs/toolchain/dsl-skeleton.py)
(defn d-emit-call-meta
  [cx node env name cn]
  (let [mb (cx-mb cx)]
    (let [argc (jw/ir-call-argc node)]
      (cond
        (and (= argc 1) (= cn "source-map-count") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (slab-guard-form off 0 (ld32 off 16)) 0x7f))
        (and (= argc 2)
          (or (= cn "source-map-generated-line")
            (= cn "source-map-generated-column")
            (= cn "source-map-source-line")
            (= cn "source-map-source-column"))
          (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)
                k (cond (= cn "source-map-generated-line") 24
                        (= cn "source-map-generated-column") 28
                        (= cn "source-map-source-line") 32
                        :else 36)]
            (cu/pair (slab-guard-form off 0 (ld32 (elem-addr-form off k (d-emit-idx cx (jw/call-arg node 1) env) 20) 0)) 0x7f))
        (and (= argc 3) (= cn "source-map-source-file") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)
                fidx (ld32 (elem-addr-form off 40 (d-emit-idx cx (jw/call-arg node 1) env) 20) 0)]
            (cu/pair (slab-guard-form off 0 (ld32 (elem-addr-form (ld32 off 20) 24 fidx 4) 0)) host-type))
        (and (= argc 2) (= cn "deftype-registry-lookup") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (slab-guard-form off 0 (ld32 (elem-addr-form off 24 (d-emit-idx cx (jw/call-arg node 1) env) 4) 0)) host-type))
        (and (= argc 1)
          (or (= cn "deftype-type-id") (= cn "deftype-field-count"))
          (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (slab-guard-form off 0 (ld32 off (if (= cn "deftype-type-id") 16 20))) 0x7f))
        (and (= argc 1) (= cn "deftype-name") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (slab-guard-form off 0 (ld32 off 24)) host-type))
        (and (= argc 2) (= cn "deftype-field-name") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (slab-guard-form off 0 (ld32 (elem-addr-form (ld32 off 28) 24 (d-emit-idx cx (jw/call-arg node 1) env) 4) 0)) host-type))
        :else
          (d-emit-call-w6k cx node env name cn)))))

(defn d-w6k-emit-type-byte
  "w6k-emit-type-byte: a slab value's collection type byte — MAP 237 (238 with the SET flag @+325, hamt.vs ROOT_FLAGS_OFF), VEC 18, LIST 19,
   an RB root's tag (20 / 23, any other tag traps), a CID-0 block 26 (T_SSTRUCT tag) or 0 — and -1 for nil, a handle
   or any other block; the operand set once into the w6k scratch -> [form mt]"
  [cx operand env]
  (let [s (w6k-s cx)
        tag (d-w6k-emit-tag cx)]
    (cu/pair (cu/dsl-list3 'wasm/do (d-w6k-emit-operand-to-scratch cx operand env)
           (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list2 'wasm/zero? s) -1
                 (cu/dsl-list6 'wasm/if :- :i32 (d-w6k-emit-handle-p cx) -1
                       (cu/dsl-list6 'wasm/if :- :i32 (d-w6k-emit-lo-eq cx -1717986919)
                             (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/bit-and (cu/dsl-list4 'wasm/i32-load8-u s :offset 325) 1) 238 237)
                             (cu/dsl-list6 'wasm/if :- :i32 (d-w6k-emit-lo-eq cx 1431655765) 18
                                   (cu/dsl-list6 'wasm/if :- :i32 (d-w6k-emit-lo-eq cx 286331153) 19
                                         (cu/dsl-list6 'wasm/if :- :i32 (d-w6k-emit-lo-eq cx -1)
                                               (cu/dsl-list6 'wasm/if :- :i32
                                                     (cu/dsl-list3 'wasm/bit-or (cu/dsl-list3 'wasm/= tag 20) (cu/dsl-list3 'wasm/= tag 23))
                                                     tag
                                                     (cu/dsl-list1 'wasm/unreachable))
                                               (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list2 'wasm/zero? (d-w6k-emit-lo cx))
                                                     (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/= tag 0x1a) 26 0)
                                                     -1)))))))) 0x7f)))

(defn d-w6k-emit-is-ref-raw
  "w6k-emit-is-ref-raw: the operand is a kernel collection root or a flat NODE / ANODE block, as a raw 0/1 (nil and
   handles 0); the operand set once into the w6k scratch"
  [cx operand env]
  (let [s (w6k-s cx)]
    (cu/dsl-list3 'wasm/do (d-w6k-emit-operand-to-scratch cx operand env)
          (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list2 'wasm/zero? s) 0
                (cu/dsl-list6 'wasm/if :- :i32 (d-w6k-emit-handle-p cx) 0
                      (cu/dsl-list3 'wasm/bit-or (d-w6k-emit-coll-root-p cx) (d-w6k-emit-node-p cx)))))))

(defn d-w6k-emit-is-ref "w6k-emit-is-ref: is-ref-raw boxed to a canonical BOOL -> [form mt]" [cx operand env]
  (cu/pair (call-fi cx (jw/boxbool-fi (cx-mb cx)) (cu/dsl-list1 (d-w6k-emit-is-ref-raw cx operand env))) host-type))

(defn d-w6k-emit-sframe-abs
  "w6k-emit-sframe-abs: the operand itself when it is an in-slab SFRAME block ('SFRM'@+0), else -1; the operand set
   once into the w6k scratch"
  [cx operand env]
  (let [s (w6k-s cx)]
    (cu/dsl-list3 'wasm/do (d-w6k-emit-operand-to-scratch cx operand env)
          (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list2 'wasm/zero? s) -1
                (cu/dsl-list6 'wasm/if :- :i32 (d-w6k-emit-handle-p cx) -1
                      (cu/dsl-list6 'wasm/if :- :i32 (d-w6k-emit-lo-eq cx 1397117517) s -1))))))

(defn d-emit-nsctx-abs
  "w5-emit-nsctx-abs: the NsContext operand's NSCTX abs (-1 / >= 0) — u.d1 of ns-context-abs, its INT box unboxed"
  [cx node env]
  (unbox-int-form cx (dcall-form cx (cu/dsl-list1 (d-host-operand cx (jw/call-arg node 0) env)) (jw/uni-nsctx-abs-off) (jw/wu-fi-d1))
                  false))

(defn d-emit-leaf-byte-eq
  "w5-emit-leaf-byte-eq: byte-compare the STRING_LEAFs held in locals la / lb (len@+16, bytes@+24), the 0/1 verdict
   written to local sout, sj the byte index — a statement (void blocks, nothing left on the stack)"
  [la lb sj sout]
  (let [a (lsym la) b (lsym lb) j (lsym sj) o (lsym sout)]
    (cu/dsl-list3 'wasm/do
          (cu/dsl-list3 'wasm/set! o 0)
          (cu/dsl-list5 'wasm/block 'lbe-done
                (cu/dsl-list3 'wasm/br-if 'lbe-done (cu/dsl-list3 'wasm/not= (cu/dsl-list4 'wasm/i32-load a :offset 16) (cu/dsl-list4 'wasm/i32-load b :offset 16)))
                (cu/dsl-list3 'wasm/set! j 0)
                (cu/dsl-list6 'wasm/loop 'lbe-scan
                      (cu/dsl-list4 'wasm/when (cu/dsl-list3 'wasm/>= j (cu/dsl-list4 'wasm/i32-load a :offset 16))
                            (cu/dsl-list3 'wasm/set! o 1)
                            (cu/dsl-list2 'wasm/br 'lbe-done))
                      (cu/dsl-list3 'wasm/br-if 'lbe-done (cu/dsl-list3 'wasm/not= (cu/dsl-list4 'wasm/i32-load8-u (cu/dsl-list3 'wasm/+ a j) :offset 24)
                                                        (cu/dsl-list4 'wasm/i32-load8-u (cu/dsl-list3 'wasm/+ b j) :offset 24)))
                      (cu/dsl-list3 'wasm/set! j (cu/dsl-list3 'wasm/+ j 1))
                      (cu/dsl-list2 'wasm/br 'lbe-scan))))))

(defn d-emit-nsdefshas-arm
  "w5-emit-nsdefshas-arm: ns-defs-has? — resolve the NSCTX abs, then a native byte-compare scan of its defs SET form
   (@+32) for the name, the 0/1 verdict boxed to a BOOL; abs < 0 is unreachable. Scratch locals from base -> [form mt]"
  [cx node env base]
  (let [mb (cx-mb cx)
        sset (lsym (+ base 0)) sn (lsym (+ base 1)) si (lsym (+ base 2)) sarg (lsym (+ base 3))
        skey (+ base 5) sout (+ base 6) sj (+ base 7) sm (lsym (+ base 8))]
    (cu/pair (call-fi cx (if (jw/uni-flag mb) (jw/boxbool-fi mb) (jw/wext-fi-box-bool))
              (cu/dsl-list1 (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>= (d-emit-nsctx-abs cx node env) 0)
                     (cu/dsl-list6 'wasm/do
                           (cu/dsl-list3 'wasm/set! sset (cu/dsl-list4 'wasm/i32-load (d-emit-nsctx-abs cx node env) :offset 32))
                           (cu/dsl-list3 'wasm/set! sarg (d-host-operand cx (jw/call-arg node 1) env))
                           (cu/dsl-list3 'wasm/set! sm 0)
                           (cu/dsl-list6 'wasm/if :- :none (cu/dsl-list2 'wasm/zero? sset)
                                 (cu/dsl-list1 'wasm/do)
                                 (cu/dsl-list4 'wasm/do
                                       (cu/dsl-list3 'wasm/set! sn (cu/dsl-list4 'wasm/i32-load sset :offset 16))
                                       (cu/dsl-list3 'wasm/set! si 0)
                                       (cu/dsl-list3 'wasm/block 'scan-exit
                                             (cu/dsl-list* 'wasm/loop (cu/form-concat (cu/dsl-list6 'scan-loop (cu/dsl-list3 'wasm/br-if 'scan-exit (cu/dsl-list3 'wasm/>= si sn)) (cu/dsl-list3 'wasm/set! (lsym skey)
                                                         (cu/dsl-list4 'wasm/i32-load (cu/dsl-list3 'wasm/+ sset (cu/dsl-list3 'wasm/* si 4)) :offset 24)) (d-emit-leaf-byte-eq skey (+ base 3) sj sout) (cu/dsl-list4 'wasm/when (lsym sout) (cu/dsl-list3 'wasm/set! sm 1) (cu/dsl-list2 'wasm/br 'scan-exit)) (cu/dsl-list3 'wasm/set! si (cu/dsl-list3 'wasm/+ si 1))) (cu/dsl-list1 (cu/dsl-list2 'wasm/br 'scan-loop)))))))
                           sm)
                     (cu/dsl-list1 'wasm/unreachable)))) host-type)))

(defn d-emit-nsresolve-arm
  "w5-emit-nsresolve-arm: ns-resolve-alias / ns-resolve-refer — resolve the NSCTX abs, then a native byte-compare scan
   of its MAP form at mapfieldoff (k@+24+8e, v@+28+8e) for the key: the matching value STRING_LEAF, or NIL boxed when
   absent; abs < 0 is unreachable. Scratch locals from base -> [form mt]"
  [cx node env base mapfieldoff]
  (let [mb (cx-mb cx)
        smap (lsym (+ base 0)) sn (lsym (+ base 1)) si (lsym (+ base 2)) sarg (lsym (+ base 3))
        sval (lsym (+ base 4)) skey (+ base 5) sout (+ base 6) sj (+ base 7)]
    (cu/pair (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>= (d-emit-nsctx-abs cx node env) 0)
           (cu/dsl-list6 'wasm/do
                 (cu/dsl-list3 'wasm/set! smap (cu/dsl-list4 'wasm/i32-load (d-emit-nsctx-abs cx node env) :offset mapfieldoff))
                 (cu/dsl-list3 'wasm/set! sarg (d-host-operand cx (jw/call-arg node 1) env))
                 (cu/dsl-list3 'wasm/set! sval 0)
                 (cu/dsl-list6 'wasm/if :- :none (cu/dsl-list2 'wasm/zero? smap)
                       (cu/dsl-list1 'wasm/do)
                       (cu/dsl-list4 'wasm/do
                             (cu/dsl-list3 'wasm/set! sn (cu/dsl-list4 'wasm/i32-load smap :offset 16))
                             (cu/dsl-list3 'wasm/set! si 0)
                             (cu/dsl-list3 'wasm/block 'scan-exit
                                   (cu/dsl-list* 'wasm/loop (cu/form-concat (cu/dsl-list6 'scan-loop (cu/dsl-list3 'wasm/br-if 'scan-exit (cu/dsl-list3 'wasm/>= si sn)) (cu/dsl-list3 'wasm/set! (lsym skey)
                                               (cu/dsl-list4 'wasm/i32-load (cu/dsl-list3 'wasm/+ smap (cu/dsl-list3 'wasm/* si 4)) :offset 24)) (d-emit-leaf-byte-eq skey (+ base 3) sj sout) (cu/dsl-list4 'wasm/when (lsym sout)
                                               (cu/dsl-list3 'wasm/set! sval
                                                     (cu/dsl-list4 'wasm/i32-load (cu/dsl-list3 'wasm/+ smap (cu/dsl-list3 'wasm/* si 4)) :offset 28))
                                               (cu/dsl-list2 'wasm/br 'scan-exit)) (cu/dsl-list3 'wasm/set! si (cu/dsl-list3 'wasm/+ si 2))) (cu/dsl-list1 (cu/dsl-list2 'wasm/br 'scan-loop)))))))
                 (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list2 'wasm/zero? sval)
                       (call-fi cx (if (jw/uni-flag mb) (jw/boxnil-fi mb) (jw/wext-fi-box-nil)) (cu/dsl-list1 0))
                       sval))
           (cu/dsl-list1 'wasm/unreachable)) host-type)))

(defn d-w9-emit-witprim-pred
  "w9-emit-witprim-pred: (wit-primitive? name) — the constant WIT-scalar membership (jw/w9-wit-consts: len@+16 == L
   and masked bytes@+24 == pattern, OR'd), a handle false, boxed to a BOOL -> [form mt]"
  [cx operand env]
  (let [mb (cx-mb cx)
        consts (jw/w9-wit-consts)
        n (cu/form-count consts)
        disj (loop [i 0 acc nil]
               (if (< i n)
                 (let [len (cu/form-nth consts i) pat (cu/form-nth consts (+ i 1)) mask (cu/form-nth consts (+ i 2))
                       t (cu/dsl-list3 'wasm/bit-and
                               (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load (d-host-operand cx operand env) :offset 16) len)
                               (cu/dsl-list3 'wasm/= (cu/dsl-list3 'wasm/bit-and (cu/dsl-list4 'wasm/i32-load (d-host-operand cx operand env) :offset 24)
                                                   (int-form mask))
                                     (int-form pat)))]
                   (recur (+ i 3) (if (> i 0) (cu/dsl-list3 'wasm/bit-or acc t) t)))
                 acc))]
    (cu/pair (call-fi cx (if (jw/uni-flag mb) (jw/boxbool-fi mb) (jw/wext-fi-box-bool))
              (cu/dsl-list1 (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u (d-host-operand cx operand env) (slab-end)) 0 disj))) host-type)))

;; skeleton of jw/w5-emit-call-w6k — arms gap until ported (vs/toolchain/dsl-skeleton.py)
(defn d-emit-call-w6k
  [cx node env name cn]
  (let [mb (cx-mb cx)]
    (let [argc (jw/ir-call-argc node)]
      (cond
        (and (= argc 1) (= cn "type-byte") (jw/w6k-arm-ok? mb))
          (d-w6k-emit-type-byte cx (jw/call-arg node 0) env)
        (and (= argc 1) (= cn "ref-instance?") (jw/w6k-arm-ok? mb))
          (d-w6k-emit-is-ref cx (jw/call-arg node 0) env)
        (and (= argc 1)
          (or (= cn "cons-instance?")
            (= cn "lazy-seq-instance?")
            (= cn "eof-sentinel?")
            (= cn "skip-sentinel?")
            (= cn "splice-marker?"))
          (jw/uni-flag mb)
          (jw/str-idem-arg? (jw/call-arg node 0)))
          (d-emit-heapclass-pred-x cx node env false)
        (and (= argc 2)
          (= cn "strict-equal?")
          (jw/uni-flag mb)
          (>= (jw/w5-eq-arm-fi env) 0)
          (>= (jw/-wcoff node) 0)
          (jw/str-idem-arg? (jw/call-arg node 0))
          (jw/str-idem-arg? (jw/call-arg node 1)))
          (d-emit-eq-typekey cx node env false (jw/-wcoff node) false)
        (and (= argc 1) (= cn "scope-next-slot") (jw/w6k-arm-ok? mb))
          (cu/pair (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>= (d-w6k-emit-sframe-abs cx (jw/call-arg node 0) env) 0)
                 (cu/dsl-list4 'wasm/i32-load (d-w6k-emit-sframe-abs cx (jw/call-arg node 0) env) :offset 28)
                 (cu/dsl-list1 'wasm/unreachable)) 0x7f)
        (and (= argc 1) (= cn "ns-context-name") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (cu/pair (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>= (d-emit-nsctx-abs cx node env) 0)
                 (cu/dsl-list4 'wasm/i32-load (d-emit-nsctx-abs cx node env) :offset 24)
                 (cu/dsl-list1 'wasm/unreachable)) host-type)
        (and (= argc 2) (= cn "ns-defs-has?") (or (jw/host-call-abi mb) (jw/uni-flag mb)) (jw/scan-active mb))
          (d-emit-nsdefshas-arm cx node env (jw/scan-base mb))
        (and (= argc 2) (= cn "ns-resolve-alias") (or (jw/host-call-abi mb) (jw/uni-flag mb)) (jw/scan-active mb))
          (d-emit-nsresolve-arm cx node env (jw/scan-base mb) 28)
        (and (= argc 2) (= cn "ns-resolve-refer") (or (jw/host-call-abi mb) (jw/uni-flag mb)) (jw/scan-active mb))
          (d-emit-nsresolve-arm cx node env (jw/scan-base mb) 36)
        (and (= argc 2)
          (or (= name "form-nth") (= name "polymorphic-nth") (= name "js-nth"))
          (or (jw/host-call-abi mb) (jw/uni-flag mb))
          (>= (jw/slabform-fi mb) 0))
          (let [a0 (jw/call-arg node 0) a1 (jw/call-arg node 1)]
            (cu/pair (cu/dsl-list6 'wasm/if :- :i32 (call-fi cx (jw/slabform-fi mb) (cu/dsl-list1 (d-host-operand cx a0 env)))
                   (cu/dsl-list2 'wasm/i32-load (cu/dsl-list3 'wasm/+ (cu/dsl-list3 'wasm/+ (d-host-operand cx a0 env) 24)
                                              (cu/dsl-list3 'wasm/* (d-emit-idx cx a1 env) 4)))
                   (dcall-form cx (cu/dsl-list2 (d-host-operand cx a0 env) (d-host-operand cx a1 env)) (jw/callee-off node) (jw/wu-fi-d2))) host-type))
        (and (= argc 2) (= cn "align-up") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (let [a0 (jw/call-arg node 0) a1 (jw/call-arg node 1)]
            (cu/pair (cu/dsl-list3 'wasm/* (cu/dsl-list3 'wasm/div-u (cu/dsl-list3 'wasm/- (cu/dsl-list3 'wasm/+ (d-emit-idx cx a0 env) (d-emit-idx cx a1 env)) 1)
                                 (d-emit-idx cx a1 env))
                   (d-emit-idx cx a1 env)) 0x7f))
        (and (= argc 1) (= cn "wit-primitive?") (or (jw/host-call-abi mb) (jw/uni-flag mb)))
          (d-w9-emit-witprim-pred cx (jw/call-arg node 0) env)
        :else
          (d-emit-call-cursor cx node env name cn)))))

;; skeleton of jw/w5-emit-call-cursor — arms gap until ported (vs/toolchain/dsl-skeleton.py)
(defn d-emit-call-cursor
  [cx node env name cn]
  (let [mb (cx-mb cx)]
    (let [argc (jw/ir-call-argc node)]
      (cond
        (and (or (= argc 1) (= argc 2))
          (= cn "cursor-peek-byte")
          (>= (jw/w5-cursor-fi env) 0)
          (jw/str-idem-arg? (jw/call-arg node 0)))
          (let [r (d-host-operand cx (jw/call-arg node 0) env)
                host (if (= argc 2)
                       (dcall-form cx (cu/dsl-list2 r (call-fi cx 0 (cu/dsl-list1 (d-emit-idx cx (jw/call-arg node 1) env)))) (jw/-wcoff node) (jw/wu-fi-d2))
                       (dcall-form cx (cu/dsl-list1 r) (jw/-wcoff node) (jw/wu-fi-d1)))]
            (cu/pair (slab-guard-form r (unbox-int-form cx host false)
                              (call-fi cx (jw/w5-cursor-fi env) (cu/dsl-list2 r (if (= argc 2) (d-emit-idx cx (jw/call-arg node 1) env) 0)))) 0x7f))
        (and (= argc 1)
          (= cn "cursor-advance-byte")
          (>= (jw/w5-cursor-fi env) 0)
          (jw/str-idem-arg? (jw/call-arg node 0)))
          (let [r (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (slab-guard-form r (unbox-int-form cx (dcall-form cx (cu/dsl-list1 r) (jw/-wcoff node) (jw/wu-fi-d1)) false)
                              (call-fi cx (+ (jw/w5-cursor-fi env) 1) (cu/dsl-list1 r))) 0x7f))
        (and (= argc 1) (= cn "cursor-pos") (>= (jw/w5-cursor-fi env) 0) (jw/str-idem-arg? (jw/call-arg node 0)))
          (let [r (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (slab-guard-form r (unbox-int-form cx (dcall-form cx (cu/dsl-list1 r) (jw/-wcoff node) (jw/wu-fi-d1)) false) (ld32 r 16)) 0x7f))
        ;; (cursor-loc reader) / (attach-loc reader form start): by name on either leg, as w5-emit-call-node's arms
        ;; since the source-map lane — the link resolves them to program-runtime's $cloc / $al, which record a slab
        ;; cursor's form while a compile records positions (the guarded slab leg dropped every position)
        (and (= argc 1) (= cn "cursor-loc") (>= (jw/w5-cursor-fi env) 0) (jw/str-idem-arg? (jw/call-arg node 0)))
          (cu/pair (dcall-form cx (cu/dsl-list1 (d-host-operand cx (jw/call-arg node 0) env)) (jw/-wcoff node) (jw/wu-fi-d1)) host-type)
        (and (= argc 3)
          (= cn "attach-loc")
          (>= (jw/w5-cursor-fi env) 0)
          (jw/str-idem-arg? (jw/call-arg node 0))
          (jw/str-idem-arg? (jw/call-arg node 1))
          (jw/str-idem-arg? (jw/call-arg node 2)))
          (let [r (d-host-operand cx (jw/call-arg node 0) env)
                frm (d-host-operand cx (jw/call-arg node 1) env)]
            (cu/pair (dcall-form cx (cu/dsl-list3 r frm (d-host-operand cx (jw/call-arg node 2) env)) (jw/-wcoff node) (jw/wu-fi-d3)) host-type))
        (and (= argc 1) (= cn "cursor-at-end?") (>= (jw/w5-cursor-fi env) 0) (jw/str-idem-arg? (jw/call-arg node 0)))
          (let [r (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (slab-guard-form r (call-fi cx (jw/wu-fi-tr) (cu/dsl-list1 (dcall-form cx (cu/dsl-list1 r) (jw/-wcoff node) (jw/wu-fi-d1))))
                              (cu/dsl-list3 'wasm/< (call-fi cx (jw/w5-cursor-fi env) (cu/dsl-list2 r 0)) 0)) 0x7f))
        :else
          (d-emit-call-str cx node env name cn)))))

(defn d-emit-strfn-concat
  "w5-emit-strfn-concat: the right fold of runtime_str_flat (r.scf, str-fi+3) over args i..argc-1, each a slab
   string offset -> its form (a slab offset)"
  [cx node env i argc]
  (call-fi cx (+ (jw/str-fi (cx-mb cx)) 3)
           (cu/dsl-list2 (d-host-operand cx (jw/call-arg node i) env) (if (= i (- argc 2))
              (d-host-operand cx (jw/call-arg node (+ i 1)) env)
              (d-emit-strfn-concat cx node env (+ i 1) argc)))))

;; skeleton of jw/w5-emit-call-str — arms gap until ported (vs/toolchain/dsl-skeleton.py)
(defn d-emit-call-str
  [cx node env name cn]
  (let [mb (cx-mb cx)]
    (let [argc (jw/ir-call-argc node)]
      (cond
        (and (= argc 1) (= name "reader-symbol-name") (jw/uni-flag mb))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (slab-guard-form off 0 (call-fi cx (jw/symslice-fi mb) (cu/dsl-list1 off))) host-type))
        (and (= argc 1) (= name "reader-symbol-ns") (jw/uni-flag mb))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (slab-guard-form off 0 (call-fi cx (+ (jw/symslice-fi mb) 1) (cu/dsl-list1 off))) host-type))
        (and (= argc 1) (= cn "reader-keyword-name") (jw/uni-flag mb) (>= (jw/symslice-fi mb) 0))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (slab-guard-form off (dcall-form cx (cu/dsl-list1 off) (jw/callee-off node) (jw/wu-fi-d1))
                              (call-fi cx (+ (jw/symslice-fi mb) 2) (cu/dsl-list1 off))) host-type))
        (and (= argc 1)
          (or (= cn "to-string") (= cn "js-to-string"))
          (or (jw/uni-flag mb) (jw/host-call-abi mb))
          (jw/str-idem-arg? (jw/call-arg node 0))
          (>= (jw/-wcoff node) 0))
          (let [off (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (cu/dsl-list6 'wasm/if :- :i32 (slab-guard-form off 0 (cu/dsl-list3 'wasm/= (ld32 off 0) -1684234958))
                   off
                   (dcall-form cx (cu/dsl-list1 off) (jw/-wcoff node) (jw/wu-fi-d1))) host-type))
        (and (= argc 1)
          (let [cn (jw/-wcnm node)] (or (= cn "json-stringify") (= cn "jit-json-stringify")))
          (>= (jw/str-fi mb) 0))
          (cu/pair (call-fi cx (+ (jw/str-fi mb) 6) (cu/dsl-list1 (d-host-operand cx (jw/call-arg node 0) env))) host-type)
        (and (= argc 1) (= (jw/-wcnm node) "string-length") (or (jw/uni-flag mb) (jw/host-call-abi mb)))
          (cu/pair (call-fi cx 0 (cu/dsl-list1 (ld32 (d-host-operand cx (jw/call-arg node 0) env) 16))) host-type)
        (and (= argc 1) (= (jw/-wcnm node) "munge-method") (>= (jw/str-fi mb) 0))
          (cu/pair (call-fi cx (+ (jw/str-fi mb) 2) (cu/dsl-list1 (d-host-operand cx (jw/call-arg node 0) env))) host-type)
        (and (= argc 2)
          (let [cn (jw/-wcnm node)] (or (= cn "string-starts-with?") (= cn "jit-string-starts-with?")))
          (>= (jw/str-fi mb) 0))
          (cu/pair (call-fi cx (+ (jw/str-fi mb) 1)
                    (cu/dsl-list2 (d-host-operand cx (jw/call-arg node 0) env) (d-host-operand cx (jw/call-arg node 1) env))) host-type)
        (and (= argc 2)
          (= (jw/-wcnm node) "substring-from")
          (and (>= (jw/str-fi mb) 0) (jw/str-idem-arg? (jw/call-arg node 0))))
          (let [s (d-host-operand cx (jw/call-arg node 0) env)]
            (cu/pair (call-fi cx (jw/str-fi mb) (cu/dsl-list3 s (d-host-operand cx (jw/call-arg node 1) env) (call-fi cx 0 (cu/dsl-list1 (ld32 s 16))))) host-type))
        (and (= argc 3) (= (jw/-wcnm node) "string-concat-3") (>= (jw/str-fi mb) 0))
          (cu/pair (d-emit-strfn-concat cx node env 0 argc) host-type)
        (and (= argc 3) (= (jw/-wcnm node) "string-slice") (>= (jw/str-fi mb) 0))
          (cu/pair (call-fi cx (jw/str-fi mb)
                    (cu/dsl-list3 (d-host-operand cx (jw/call-arg node 0) env) (d-host-operand cx (jw/call-arg node 1) env) (d-host-operand cx (jw/call-arg node 2) env))) host-type)
        (and (= argc 2) (= (jw/-wcnm node) "string-ends-with?") (>= (jw/str-fi mb) 0))
          (cu/pair (call-fi cx (+ (jw/str-fi mb) 4)
                    (cu/dsl-list2 (d-host-operand cx (jw/call-arg node 0) env) (d-host-operand cx (jw/call-arg node 1) env))) host-type)
        (and (= argc 2) (= (jw/-wcnm node) "string-includes?") (>= (jw/str-fi mb) 0))
          (cu/pair (call-fi cx (+ (jw/str-fi mb) 5)
                    (cu/dsl-list2 (d-host-operand cx (jw/call-arg node 0) env) (d-host-operand cx (jw/call-arg node 1) env))) host-type)
        :else
          (d-emit-call-arith cx node env name cn)))))

(defn d-emit-arith
  "w5-emit-arith: + - * over the operand forms a b — i32.add … at i32 operands, f64.add … at f64 (the operands' type
   picks the instruction, as mt picks it there)"
  [name a b]
  (cu/dsl-list3 (cond (= name "+") 'wasm/+ (= name "-") 'wasm/- :else 'wasm/*) a b))

(defn d-emit-bitwise
  "w5-emit-bitwise: the i32 bit op `name` over the operand forms a b"
  [name a b]
  (cu/dsl-list3 (cond (= name "bit-and") 'wasm/bit-and (= name "bit-or") 'wasm/bit-or (= name "bit-xor") 'wasm/bit-xor
              (= name "bit-shift-left") 'wasm/shl (= name "bit-shift-right") 'wasm/shr
              (= name "shift-left-i32") 'wasm/shl :else 'wasm/shr-u)
        a b))

(defn d-emit-bit-operand
  "w5-emit-bit-operand: a bit operand as a raw i32 — an f64 operand ToInt32 (trunc_sat + wrap), a uni frame's host
   operand unboxed with the FLOAT64 box wrapped (w5-uni-unbox-bits), anything else at i32"
  [cx node env]
  (let [mb (cx-mb cx) mt (jw/w5-value-mt node env)]
    (if (or (jw/w5-raw-read? mb node env) (jw/w5-raw-read-var? mb node env) (jw/w5-charcode-operand? mb node env))
      (cond (jw/w5-raw-read? mb node env) (d-emit-raw-read cx node env 0)   ;; THE RAW READ
            (jw/w5-raw-read-var? mb node env) (d-emit-raw-read-var cx node env 0)   ;; THE VAR ARRAY READ
            :else (d-emit-charcode-operand cx node env 0))   ;; THE CHAR CODE OPERAND
      (if (= mt 0x7c)
        (f64-toint32-form (cu/pair-form (d-emit-as cx node env 0x7c)))
        (if (and (jw/uni-flag mb) (= mt host-type))
          (unbox-int-form cx (cu/pair-form (d-emit-as cx node env host-type)) true)
          (cu/pair-form (d-emit-as cx node env 0x7f)))))))

(defn- boxed-float-pred-form
  "the js-nan? / quote-finite? arms' host-offset leg over the operand form off: a handle -> 0, a FLOAT64 box -> the f64
   test over its payload (fl, given the payload form), an INT box -> int-v; boxed through r.bb (uni) or the wext
   box-bool"
  [cx off fl int-v]
  (let [mb (cx-mb cx)]
    (call-fi cx (if (jw/uni-flag mb) (jw/boxbool-fi mb) (jw/wext-fi-box-bool))
             (cu/dsl-list1 (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u off (slab-end))
                    0
                    (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load off) -151587082)
                          (fl (unbox-f64-inline-form off))
                          int-v))))))

;; skeleton of jw/w5-emit-call-arith — arms gap until ported (vs/toolchain/dsl-skeleton.py)
(defn d-emit-call-arith
  [cx node env name cn]
  (let [mb (cx-mb cx)]
    (let [argc (jw/ir-call-argc node)]
      (cond
        (and (= argc 2) (= name "/"))
          (let [x (d-emit-num-f64 cx (jw/call-arg node 0) env) y (d-emit-num-f64 cx (jw/call-arg node 1) env)]
            (cu/pair (cu/dsl-list3 'wasm/div x y) 0x7c))
        (and (= argc 2) (jw/w5-bitwise? name))
          (let [x (d-emit-bit-operand cx (jw/call-arg node 0) env) y (d-emit-bit-operand cx (jw/call-arg node 1) env)]
            (cu/pair (d-emit-bitwise name x y) 0x7f))
        (and (= argc 2) (or (= name "+") (= name "-")) (jw/recur-counter mb) (jw/w5-counter-step? node env))
          (let [x (cu/pair-form (d-emit-as cx (jw/call-arg node 0) env 0x7f)) y (cu/pair-form (d-emit-as cx (jw/call-arg node 1) env 0x7f))]
            (cu/pair (d-emit-arith name x y) 0x7f))
        (and (>= argc 2) (jw/w5-arith? name))
          (let [rt (jw/w5-value-mt node env)
                opnd (fn [i] (if (= rt 0x7c)
                               (d-emit-num-f64 cx (jw/call-arg node i) env)
                               (cu/pair-form (d-emit-as cx (jw/call-arg node i) env rt))))]
            (cu/pair (loop [i 1 acc (opnd 0)]
               (if (< i argc) (recur (+ i 1) (d-emit-arith name acc (opnd i))) acc)) rt))
        (and (= argc 1) (= name "-"))
          (let [rt (jw/w5-value-mt node env)]
            (if (= rt 0x7f)
              (cu/pair (cu/dsl-list3 'wasm/- 0 (cu/pair-form (d-emit-as cx (jw/call-arg node 0) env rt))) rt)
              (cu/pair (cu/dsl-list2 'wasm/f64-neg (d-emit-num-f64 cx (jw/call-arg node 0) env)) rt)))
        (and (= argc 1) (or (= name "inc") (= name "dec")))
          (let [rt (jw/w5-value-mt node env)
                x (if (= rt 0x7c)
                    (d-emit-num-f64 cx (jw/call-arg node 0) env)
                    (cu/pair-form (d-emit-as cx (jw/call-arg node 0) env rt)))]
            (cu/pair (cu/dsl-list3 (if (= name "inc") 'wasm/+ 'wasm/-) x (if (= rt 0x7f) 1 (cu/dsl-list2 'wasm/f64-const "1"))) rt))
        (and (= argc 1) (= name "to-int32"))
          (cu/pair (cu/pair-form (d-emit-as cx (jw/call-arg node 0) env 0x7f)) 0x7f)
        (and (= argc 2) (= name "int-max"))
          (let [x (cu/pair-form (d-emit-as cx (jw/call-arg node 0) env 0x7c)) y (cu/pair-form (d-emit-as cx (jw/call-arg node 1) env 0x7c))]
            (cu/pair (cu/dsl-list2 'wasm/i32-trunc-f64-s (cu/dsl-list3 'wasm/f64-max x y)) 0x7f))
        (and (= argc 1) (= name "js-nan?"))
          (let [a0 (jw/call-arg node 0) mt (jw/w5-value-mt a0 env)]
            (cond
              (or (= mt 0x7c) (= mt 0x7f))
                (let [x (cu/pair-form (d-emit-as cx a0 env 0x7c)) y (cu/pair-form (d-emit-as cx a0 env 0x7c))]
                  (cu/pair (cu/dsl-list3 'wasm/not= x y) 0x7f))
              (or (jw/host-call-abi mb) (jw/uni-flag mb))
                (cu/pair (boxed-float-pred-form cx (d-host-operand cx a0 env) (fn [p] (cu/dsl-list3 'wasm/not= p p)) 0) host-type)
              :else
                (gap! "w5-emit-call-arith#8: js-nan? over a non-raw operand in a non-host frame (the current frame gaps)")))
        (and (= argc 1) (= name "quote-finite?"))
          (let [a0 (jw/call-arg node 0) mt (jw/w5-value-mt a0 env)]
            (cond
              (or (= mt 0x7c) (= mt 0x7f))
                (let [x (cu/pair-form (d-emit-as cx a0 env 0x7c)) y (cu/pair-form (d-emit-as cx a0 env 0x7c))]
                  (cu/pair (cu/dsl-list3 'wasm/= (cu/dsl-list3 'wasm/- x y) (cu/dsl-list2 'wasm/f64-const "0")) 0x7f))
              (or (jw/host-call-abi mb) (jw/uni-flag mb))
                (cu/pair (boxed-float-pred-form cx (d-host-operand cx a0 env)
                                        (fn [p] (cu/dsl-list3 'wasm/= (cu/dsl-list3 'wasm/- p p) (cu/dsl-list2 'wasm/f64-const "0"))) 1) host-type)
              :else
                (gap! "w5-emit-call-arith#9: quote-finite? over a non-raw operand in a non-host frame (the current frame gaps)")))
        :else
          (d-emit-call-eq cx node env name cn)))))

(defn d-emit-str-operand
  "w5-emit-str-operand: a string/keyword literal's interned offset, else the operand at i32"
  [cx item env]
  (if (jw/w2-str-lit? item) (d-interned item) (cu/pair-form (d-emit-as cx item env 0x7f))))

(defn d-emit-str-eq
  "w5-emit-str-eq: =/not= over two interned-offset operands as i32.eq / i32.ne -> [form mt]"
  [cx node env negate]
  (cu/pair (cu/dsl-list3 (if negate 'wasm/not= 'wasm/=) (d-emit-str-operand cx (jw/call-arg node 0) env)
         (d-emit-str-operand cx (jw/call-arg node 1) env)) 0x7f))

(defn d-w3-emit-pred
  "w3-emit-pred: zero? / pos? / neg? (kind 0 / 1 / 2) of a numeric operand at its strict machine type — i32.eqz /
   i32.gt_s 0 / i32.lt_s 0, or f64.eq / f64.gt / f64.lt against 0.0 -> [form mt]"
  [cx node env kind]
  (let [a0 (jw/call-arg node 0)
        m0 (jw/expr-machine-type a0 env)]
    (if (= m0 -1)
      (gap! "w3-emit-pred: a non-numeric operand (the current frame gaps)")
      (let [v (cu/pair-form (d-emit-as cx a0 env m0))
            f? (= m0 0x7c)]
        (cu/pair (cond
           (= kind 0) (if f? (cu/dsl-list3 'wasm/= v (cu/dsl-list2 'wasm/f64-const "0")) (cu/dsl-list2 'wasm/zero? v))
           (= kind 1) (if f? (cu/dsl-list3 'wasm/> v (cu/dsl-list2 'wasm/f64-const "0")) (cu/dsl-list3 'wasm/> v 0))
           :else (if f? (cu/dsl-list3 'wasm/< v (cu/dsl-list2 'wasm/f64-const "0")) (cu/dsl-list3 'wasm/< v 0))) 0x7f)))))

(defn d-w3-emit-eq
  "w3-emit-eq: =/not= — i32 numbers inline (i32.eq / i32.ne); otherwise, in the uni frame, an int-literal operand's
   numeric compare over w5-emit-idx operands, else the eq-typekey dispatch (an eq-arm frame, idempotent operands) or
   the u.d2 call of `=` / `not=` -> [form mt]"
  [cx node env negate]
  (let [mb (cx-mb cx)
        a0 (jw/call-arg node 0)
        a1 (jw/call-arg node 1)
        m0 (jw/expr-machine-type a0 env)
        m1 (jw/expr-machine-type a1 env)
        op (if negate 'wasm/not= 'wasm/=)]
    (if (or (= m0 -1) (= m1 -1) (= m0 0x7c) (= m1 0x7c)
            (and (jw/uni-flag mb)
                 (or (= (jw/w5-value-mt a0 env) host-type) (= (jw/w5-value-mt a1 env) host-type))))
      (cond
        (jw/host-call-abi mb) (gap! "w3-emit-eq: a host-call frame (h.eq; not this frame)")
        (and (jw/uni-flag mb)
             (or (and (= (jw/ir-type-key a0) 0x4e4c4954) (= (jw/ir-lit-kind a0) 0))
                 (and (= (jw/ir-type-key a1) 0x4e4c4954) (= (jw/ir-lit-kind a1) 0))))
        (cu/pair (cu/dsl-list3 op (d-emit-idx cx a0 env) (d-emit-idx cx a1 env)) 0x7f)
        (jw/uni-flag mb)
        (let [noff (if negate (jw/uni-neq-off) (jw/uni-eq-off))]
          (if (and (>= (jw/w5-eq-arm-fi env) 0) (jw/str-idem-arg? a0) (jw/str-idem-arg? a1))
            (d-emit-eq-typekey cx node env negate noff false)
            (cu/pair (dcall-form cx (cu/dsl-list2 (d-host-operand cx a0 env) (d-host-operand cx a1 env)) noff (jw/wu-fi-d2)) host-type)))
        :else (gap! "w3-emit-eq: a non-numeric operand outside a host-call frame (the current frame gaps)"))
      (cu/pair (cu/dsl-list3 op (cu/pair-form (d-emit-as cx a0 env 0x7f)) (cu/pair-form (d-emit-as cx a1 env 0x7f))) 0x7f))))

;; skeleton of jw/w5-emit-call-eq — arms gap until ported (vs/toolchain/dsl-skeleton.py)
(defn d-emit-call-eq
  [cx node env name cn]
  (let [mb (cx-mb cx)]
    (let [argc (jw/ir-call-argc node)]
      (cond
        (and (= argc 2)
          (or (= name "=") (= name "not="))
          (not (jw/host-call-abi mb))
          (not (jw/uni-flag mb))
          (jw/w5-str-eq? node env))
          (d-emit-str-eq cx node env (= name "not="))
        (and (= argc 2) (= name "="))
          (d-w3-emit-eq cx node env false)
        (and (= argc 2) (= name "not="))
          (d-w3-emit-eq cx node env true)
        (and (= argc 1) (= name "zero?"))
          (d-w3-emit-pred cx node env 0)
        (and (= argc 1) (= name "pos?"))
          (d-w3-emit-pred cx node env 1)
        (and (= argc 1) (= name "neg?"))
          (d-w3-emit-pred cx node env 2)
        (and (or (jw/kernel-frame mb) (>= (jw/reader-base mb) 0))
          (or (>= (jw/w3-coreop-funcidx name argc) 0) (= name "vector")))
          (gap! "w5-emit-call-eq#6: w3-emit-coreop, a kernel-frame arm (the UNI frame sets neither _kernelFrame nor _readerBase, so it cannot fire here)")
        (and (jw/kernel-frame mb)
          (= name "apply")
          (= argc 2)
          (>= (jw/w5-apply-fold-fx (jw/call-arg node 0)) 0)
          (= (jw/ir-type-key (jw/call-arg node 1)) 0x4e4c4f43))
          (gap! "w5-emit-call-eq#7: w5-emit-apply-fold, a kernel-frame arm (the UNI frame never sets _kernelFrame, so it cannot fire here)")
        :else
          (d-emit-call-tail cx node env name cn)))))

;; skeleton of jw/w5-emit-call-tail — arms gap until ported (vs/toolchain/dsl-skeleton.py)
(defn d-emit-call-tail
  [cx node env name cn]
  (let [mb (cx-mb cx)]
    (let [argc (jw/ir-call-argc node)]
      (let [iidx (jw/call-indirect-idx mb node)]
        (cond
          ;; a fn VALUE (a sibling / fn-arg table index, a funcref param) → call_indirect through the structural
          ;; (f64^argc)→f64 functype. Only the closure frames (wclo-*) set _slotFnEnv / _funcrefParamSlots /
          ;; _arityType; on the UNI frame's fresh 'WBUF' iidx is always -1, so this arm never fires here.
          (or (>= iidx 0) (= iidx -2))
          (if (< (jw/arity-typeidx mb argc) 0)
            (gap! "w5-emit-call-tail#0: no functype framed for this arity (the current frame gaps)")
            (gap! "w5-emit-call-tail#0: call_indirect through a framed functype (a closure frame, never the UNI frame)"))
          ;; a call by name: the UNI frame always sets uni-flag (uni-mark), so the wext host-call leg cannot occur
          :else (if (jw/uni-flag mb)
                  (d-emit-uni-call cx node env)
                  (gap! "w5-emit-call-tail#1: a host-call frame (never the UNI frame, which always sets uni-flag)")))))))

;; ── the uni-call arms' helpers (w6k slab-value classifiers, the objmodel / frame-slot operands, the ANODE pushes) ──

(defn d-w6k-emit-coll-abs-scratch
  "w6k-emit-coll-abs-scratch: the scratch operand itself when it is a kernel collection root, else -1"
  [cx]
  (let [s (w6k-s cx)]
    (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list2 'wasm/zero? s)
          -1
          (cu/dsl-list6 'wasm/if :- :i32 (d-w6k-emit-handle-p cx)
                -1
                (cu/dsl-list6 'wasm/if :- :i32 (d-w6k-emit-coll-root-p cx) s -1)))))

(defn d-w6k-emit-coll-abs "w6k-emit-coll-abs: the operand into the scratch, then its coll-ref-abs" [cx operand env]
  (cu/dsl-list3 'wasm/do (d-w6k-emit-operand-to-scratch cx operand env) (d-w6k-emit-coll-abs-scratch cx)))

(defn d-w6k-emit-coll-abs-of-local "w6k-emit-coll-abs-of-local: coll-ref-abs of the value in wasm local slot" [cx slot]
  (cu/dsl-list3 'wasm/do (cu/dsl-list3 'wasm/set! (w6k-s cx) (lsym slot)) (d-w6k-emit-coll-abs-scratch cx)))

(defn d-w6k-emit-int-off
  "w6k-emit-int-off: an INT32 box itself, a FLOAT64 box box_i32(trunc_sat), any other class unreachable"
  [cx operand env]
  (let [s (w6k-s cx)]
    (cu/dsl-list3 'wasm/do (d-w6k-emit-operand-to-scratch cx operand env)
          (cu/dsl-list6 'wasm/if :- :i32 (d-w6k-emit-lo-eq cx -791621423)
                s
                (cu/dsl-list6 'wasm/if :- :i32 (d-w6k-emit-lo-eq cx -151587082)
                      (call-fi cx 0 (cu/dsl-list1 (cu/dsl-list2 'wasm/i32-trunc-sat-f64-s (unbox-f64-inline-form s))))
                      (cu/dsl-list1 'wasm/unreachable))))))

(defn d-w6k-emit-veckey-int
  "w6k-emit-veckey-int: an INT32 box itself, a FLOAT64 box box_i32(trunc_sat), else -1"
  [cx operand env]
  (let [s (w6k-s cx)]
    (cu/dsl-list3 'wasm/do (d-w6k-emit-operand-to-scratch cx operand env)
          (cu/dsl-list6 'wasm/if :- :i32 (d-w6k-emit-lo-eq cx -791621423)
                s
                (cu/dsl-list6 'wasm/if :- :i32 (d-w6k-emit-lo-eq cx -151587082)
                      (call-fi cx 0 (cu/dsl-list1 (cu/dsl-list2 'wasm/i32-trunc-sat-f64-s (unbox-f64-inline-form s))))
                      -1)))))

(defn d-w6k-emit-key-off
  "w6k-emit-key-off: the kernel map-key leaf of the operand through k.tkn/tks/tkb/tkz/tkr (ombase+4..8)"
  [cx operand env ombase]
  (let [s (w6k-s cx)
        ifi (fn [c t e] (cu/dsl-list6 'wasm/if :- :i32 c t e))]
    (cu/dsl-list3 'wasm/do (d-w6k-emit-operand-to-scratch cx operand env)
          (ifi (cu/dsl-list2 'wasm/zero? s) (call-fi cx (+ ombase 7) (cu/dsl-list0))
               (ifi (d-w6k-emit-handle-p cx) (cu/dsl-list1 'wasm/unreachable)
                    (ifi (d-w6k-emit-lo-eq cx -791621423)
                         (call-fi cx (+ ombase 4) (cu/dsl-list1 (cu/dsl-list2 'wasm/f64-convert-i32 (unbox-int-form cx s false))))
                         (ifi (d-w6k-emit-lo-eq cx -151587082)   ;; a FLOAT64 -> k.tkr, leg:k.tkr's $num_key (UP1 A2)
                              (call-fi cx (+ ombase 8) (cu/dsl-list1 s))
                              (ifi (d-w6k-emit-lo-eq cx -1684234958)
                                   (call-fi cx (+ ombase 5) (cu/dsl-list2 (cu/dsl-list3 'wasm/+ s 24) (cu/dsl-list4 'wasm/i32-load s :offset 16)))
                                   (ifi (d-w6k-emit-lo-eq cx -1414812757)
                                        (call-fi cx (+ ombase 6) (cu/dsl-list1 1))
                                        (ifi (d-w6k-emit-lo-eq cx -2004318072)
                                             (call-fi cx (+ ombase 6) (cu/dsl-list1 0))
                                             (ifi (d-w6k-emit-lo-eq cx -353703190)
                                                  (call-fi cx (+ ombase 7) (cu/dsl-list0))
                                                  ;; a KEYWORD 'kwlf' / CHAR 'chlf' (UP1 A1: each its own class) -> k.tkr, as
                                                  ;; w6k-emit-key-off keys them ($kw_key / $ch_key)
                                                  (ifi (d-w6k-emit-lo-eq cx 1802988646)
                                                       (call-fi cx (+ ombase 8) (cu/dsl-list1 s))
                                                       (ifi (d-w6k-emit-lo-eq cx 1667787878)
                                                            (call-fi cx (+ ombase 8) (cu/dsl-list1 s))
                                                            ;; a VAR 'var ' (UP1 A5) / an EXACT number 'bign' 'rato' 'bdec' (UP1 A2) -> k.tkr,
                                                            ;; as w6k-emit-key-off keys them ($var_key / $xnum_key)
                                                            (ifi (d-w6k-emit-lo-eq cx 544366966)
                                                                 (call-fi cx (+ ombase 8) (cu/dsl-list1 s))
                                                                 (ifi (cu/dsl-list3 'wasm/bit-or
                                                                            (cu/dsl-list3 'wasm/bit-or (d-w6k-emit-lo-eq cx 1651074926) (d-w6k-emit-lo-eq cx 1918989423))
                                                                            (d-w6k-emit-lo-eq cx 1650746723))
                                                                      (call-fi cx (+ ombase 8) (cu/dsl-list1 s))
                                                                      (ifi (d-w6k-emit-coll-root-p cx)
                                                                           (call-fi cx (+ ombase 8) (cu/dsl-list1 s))
                                                                           (cu/dsl-list1 'wasm/unreachable)))))))))))))))))

(defn d-objmodel-emit-coll-abs "objmodel-emit-coll-abs: coll-ref-abs of arg 0" [cx node env]
  (d-w6k-emit-coll-abs cx (jw/call-arg node 0) env))

(defn d-objmodel-emit-key-off "objmodel-emit-key-off: the map-key leaf of arg 1" [cx node env]
  (d-w6k-emit-key-off cx (jw/call-arg node 1) env (jw/objmodel-arm-fi (cx-mb cx))))

(defn d-objmodel-emit-int-off "objmodel-emit-int-off: the INT32 index block of arg 1" [cx node env]
  (d-w6k-emit-int-off cx (jw/call-arg node 1) env))

(defn d-objmodel-emit-veckey-int-off "objmodel-emit-veckey-int-off: arg 1's INT32 key block, or -1" [cx node env]
  (d-w6k-emit-veckey-int cx (jw/call-arg node 1) env))

(defn d-w6-emit-host-operand-unboxed
  "w6-emit-host-operand-unboxed: a host operand with a box_i32-of-offset normalized to its payload — through the
   derived scratch (w5-uni-unbox-i32) when the frame has it, else the one-arm guard re-emitting the operand"
  [cx arg env]
  (if (>= (+ (jw/numbox-scratch (cx-mb cx)) 1) 1)
    (unbox-int-form cx (d-host-operand-c cx arg env false) false)
    (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load (d-host-operand-c cx arg env false)) -791621423)
          (cu/dsl-list4 'wasm/i32-load (d-host-operand-c cx arg env false) :offset 16)
          (d-host-operand-c cx arg env false))))

(defn d-w6z-emit-frame-slot-addr
  "w6z-emit-frame-slot-addr: abs + 24 + 4*i (a literal int index folded to one constant). held (the setters, F26): the
   scratch local the setter's tree already holds the block in (its `wasm/local-tee`), read here as abs — the emitter's
   hold, `local.tee s · local.get s`; nil lowers the block operand here"
  [cx node env held]
  (let [a1 (jw/call-arg node 1)
        abs (if held held (d-w6-emit-host-operand-unboxed cx (jw/call-arg node 0) env))]
    (if (and (= (jw/ir-type-key a1) 0x4e4c4954) (= (jw/ir-lit-kind a1) 0))
      (cu/dsl-list3 'wasm/+ abs (+ 24 (* 4 (jw/ir-lit-int a1))))
      (cu/dsl-list3 'wasm/+ (cu/dsl-list3 'wasm/+ abs (cu/dsl-list3 'wasm/shl (d-w6-emit-host-operand-unboxed cx a1 env) 2)) 24))))

(defn d-w6z-emit-frame-store-off
  "w6z-emit-frame-store-off: the Off/Str store operand, NIL normalized to 0 through the derived scratch"
  [cx node env]
  (let [ls (lsym (+ (jw/numbox-scratch (cx-mb cx)) 1))]
    (cu/dsl-list3 'wasm/* (cu/dsl-list3 'wasm/local-tee ls (d-host-operand cx node env))
          (cu/dsl-list3 'wasm/not= (cu/dsl-list2 'wasm/i32-load ls) -353703190))))

(defn d-anode-push-field "w5-anode-push-field: a child / val / str field as a slab offset" [cx node env]
  (d-host-operand cx node env))

(defn d-anode-push-ref-n
  "w5-anode-push-ref-n: a nullable ref slot — the operand times (word0 != NIL), held in the derived scratch"
  [cx node env]
  (let [mb (cx-mb cx) s (+ (jw/numbox-scratch mb) 1)]
    (if (or (not (jw/refslot-nilnorm mb)) (< s 1))
      (d-anode-push-field cx node env)
      (cu/dsl-list3 'wasm/* (cu/dsl-list3 'wasm/local-tee (lsym s) (d-host-operand cx node env))
            (cu/dsl-list3 'wasm/not= (cu/dsl-list2 'wasm/i32-load (lsym s)) -353703190)))))

(defn d-anode-push-i32 "w5-anode-push-i32: the operand, then the inline unbox to a raw i32" [cx node env]
  (unbox-int-form cx (d-host-operand-c cx node env false) false))

(defn d-anode-push-i32n "w5-anode-push-i32n: the operand through k.uz (fncbase+3), NIL/0 -> 0" [cx node env]
  (call-fi cx (+ (jw/fn-ctor-fi (cx-mb cx)) 3) (cu/dsl-list1 (d-host-operand-c cx node env false))))

(defn d-anode-push-bool "w5-anode-push-bool: the operand through u.tr, a raw 0/1" [cx node env]
  (call-fi cx (jw/wu-fi-tr) (cu/dsl-list1 (d-host-operand cx node env))))

(defn d-anode-push-fv
  "w5-anode-push-fv: a FORM_VEC slot — a raw i32 as is, else the host offset discriminated on the box marker
   (box -> payload @+16, else itself) through the derived scratch"
  [cx node env]
  (let [mb (cx-mb cx) s (+ (jw/numbox-scratch mb) 1)]
    (if (or (not (jw/refslot-nilnorm mb)) (< s 1))
      (cu/pair-form (d-emit-as cx node env 0x7f))
      (let [r (d-emit-typed cx node env) mt (cu/pair-mt r)]
        (if (= mt 0x7f)
          (cu/pair-form r)
          (let [ls (lsym s)]
            (cu/dsl-list6 'wasm/if :- :i32
                  (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load (cu/dsl-list3 'wasm/local-tee ls (d-coerce cx (cu/pair-form r) mt host-type))) -791621423)
                  (cu/dsl-list4 'wasm/i32-load ls :offset 16)
                  ls)))))))

;; ── the uni-call arms (w5-emit-uni-call's named emitters) ──

(defn d-emit-str-runs
  "w5-emit-str-runs: a str wider than the frame's call-direct slots — its operands in runs of at most w, each run one
   str/m call, the runs joined left to right by vs.core/rt-scat through u.d2 -> [form mt]"
  [cx node env noff argc w]
  (let [cat (jw/wasm-intern-str "vs.core/rt-scat")]
    (when (< cat 0) (gap! "w5-emit-str-runs: an un-internable join name (the current frame gaps)"))
    (cu/pair (loop [i 0 acc nil]
       (if (< i argc)
         (let [m (if (< (- argc i) w) (- argc i) w)
               run (dcall-form cx (cu/form-range m (fn [j] (d-host-operand cx (jw/call-arg node (+ i j)) env)))
                               noff (jw/w5-str-run-fi w m))]
           (recur (+ i m) (if (nil? acc) run (dcall-form cx (cu/dsl-list2 acc run) cat (jw/w5-str-run-fi w 2)))))
         acc)) host-type)))

(defn d-emit-spread
  "w5-emit-spread: a call wider than the frame's call-direct slots — the arguments conj'd in order onto one kernel
   vector (vec_create, then vec_conj_off each), then u.d1 over it with the site's leaf \"S &N\" -> [form mt].
   Under THE SESSION's exec (a record it loads, and dumps for the program's link): `(apply S <the vector>)` — u.d2 of
   `apply` over S's value read by its CONSTANT name, `(make-fn-value S)` through u.d1, the shape THE LINK reads as a fn
   value by name (boot.vs $lk_dsite rule (2)). The session's runtime once answered the \"S &N\" leaf itself (program-runtime
   $ld_spread, which stripped the suffix and read S's value from the COMPUTED name); a computed name reaching
   prog:lookup-value/L made every mint downstream of its param untrusted, and THE LINK's core walk took the coarse fallback
   — MEASURED (the macro lane's landing, 2026-11-17): `E 1482 32040 33554433 0` (reason 2, the mint's cid unknown), and with
   $ld_spread's body stubbed `E 6668 259722 0 0`. The name is static here, so it is passed as such.
   The text `make-fn-value` is cut from a constant that names no row (a trailing space; a space never occurs in a name):
   the bare constant keys make-fn-value/1's closure row (THE LINK's rule (3)), so the core's walk took it for a cid a
   closure can carry, made make-fn-value/1 an arm of invoke.d1, and every value a closure is invoked with became a name
   fnval mints — MEASURED (2026-11-18, the path boot.vs now prints): pm_serve -> pm_ask -> pcall1 -> apply-value-1/2 ->
   leg!not-callable -> pthrow_cast -> pstr1 -> cv_prstr -> clo-invoke1 -> invoke/d1 -> make-fn-value/1 -> fnval -> clo0 ->
   clo-new, `E 1482 32040 33673601 0`. No other constant of the corpus had that text."
  [cx node env vc vj d1]
  (let [argc (jw/ir-call-argc node)
        soff (jw/w5-spread-off node argc)
        vecf (loop [i 0 v (call-fi cx vc (cu/dsl-list0))]
               (if (< i argc)
                 (recur (inc i) (call-fi cx vj (cu/dsl-list2 v (d-host-operand cx (jw/call-arg node i) env))))
                 v))]
    (when (< soff 0) (gap! "w5-emit-spread: a call with no static name (the current frame gaps)"))
    (if (true? (__vs-session-exec?))
      (let [noff (jw/wasm-intern-str (jw/uni-callee-name node))
            mfv (jw/wasm-intern-str (subs "make-fn-value " 0 13))   ;; never the bare text: see the docstring
            aoff (jw/wasm-intern-str "apply")
            d2 (jw/wu-fi-d2)]
        (when (or (< noff 0) (< mfv 0) (< aoff 0) (< d2 0))
          (gap! "w5-emit-spread: the session's apply route has no name or no u.d2 (the current frame gaps)"))
        (cu/pair (dcall-form cx (cu/dsl-list2 (dcall-form cx (cu/dsl-list1 (__vs-lit-intern noff)) mfv d1) vecf) aoff d2)
                 host-type))
      (cu/pair (dcall-form cx (cu/dsl-list1 vecf) soff d1) host-type))))

(defn d-emit-jsobj-fold
  "w5-emit-jsobj-fold: a wide js-obj — an odd count evaluates every operand and ends in (js-obj <last>); an even
   count is (js-obj k1 v1) then (object-assign acc k v) per pair -> [form mt]"
  [cx node env noff fi1 fi2 fi3]
  (let [argc (jw/ir-call-argc node)
        h (fn [i] (d-host-operand cx (jw/call-arg node i) env))]
    (if (= (bit-and argc 1) 1)
      (cu/pair (cu/dsl-list* 'wasm/do (cu/form-conj (cu/form-range (- argc 1) (fn [i] (cu/dsl-list2 'wasm/drop (h i)))) (dcall-form cx (cu/dsl-list1 (h (- argc 1))) noff fi1))) host-type)
      (let [aoff (jw/-w5-objasg-off node)]
        (when (< aoff 0) (gap! "w5-emit-jsobj-fold: an un-internable object-assign name (the current frame gaps)"))
        (cu/pair (loop [i 2 acc (dcall-form cx (cu/dsl-list2 (h 0) (h 1)) noff fi2)]
           (if (< i argc) (recur (+ i 2) (dcall-form cx (cu/dsl-list3 acc (h i) (h (+ i 1))) aoff fi3)) acc)) host-type)))))

(defn d-emit-arrmap
  "w5-emit-arrmap: (map-array arr (fn [el] (SELF/g … el …))) -> u.mcN(arr, gname, elempos, capsVec) -> [form mt]"
  [cx node env]
  (let [mb (cx-mb cx)
        arr (d-host-operand cx (jw/uni-arrmap-arr node) env)
        goff (jw/uni-arrmap-gname-off node)
        g (if (>= goff 0)
            goff
            (let [sslot (jw/uni-arrmap-self-slot node) soff (jw/uni-self-name-off mb)]
              (if (and (< sslot 0) (>= soff 0) (or (= sslot (jw/uni-self-slot mb)) (= 0 (jw/uni-self-slot mb))))
                soff
                (gap! "w5-emit-arrmap: a self map whose slot does not resolve (the current frame gaps)"))))]
    (cu/pair (call-fi cx (jw/uni-mcn-fi mb)
              (cu/dsl-list4 arr g (jw/uni-arrmap-elempos node) (conj-all cx env (jw/uni-arrmap-ncaps node) (fn [i] (jw/uni-arrmap-cap-node node i))))) host-type)))

(defn d-emit-anode-ctor
  "w5-emit-anode-ctor: a make-*-node bridge as a native ANODE block — typeKey, then each field by kind, then the
   fixed-arity ctor (k.ac1..ac5 at acbase, k.fnn/fna/fnm at fn-ctor-fi) -> [form mt]"
  [cx node env name acbase]
  (let [mb (cx-mb cx)
        ac1 acbase ac2 (+ acbase 1) ac3 (+ acbase 2) ac4 (+ acbase 3) ac5 (+ acbase 4) amc (+ acbase 5)
        arg (fn [i] (jw/call-arg node i))
        fld (fn [i] (d-anode-push-field cx (arg i) env))
        fvs (fn [i] (d-anode-push-fv cx (arg i) env))
        ii (fn [i] (d-anode-push-i32 cx (arg i) env))
        ctor (fn [fi tk args] (cu/pair (call-fi cx fi (cu/form-concat (cu/dsl-list1 (int-form tk)) args)) host-type))]
    (cond
      (= name "make-literal-node") (ctor ac1 (jw/anode-tk-literal) (cu/dsl-list1 (fld 0)))
      (= name "make-quote-node") (ctor ac1 (jw/anode-tk-quote) (cu/dsl-list1 (fld 0)))
      (= name "make-do-node") (ctor ac1 (jw/anode-tk-do) (cu/dsl-list1 (fvs 0)))
      (= name "make-recur-node") (ctor ac1 (jw/anode-tk-recur) (cu/dsl-list1 (fvs 0)))
      (= name "make-vector-node") (ctor ac1 (jw/anode-tk-vector) (cu/dsl-list1 (fvs 0)))
      (= name "make-set-node") (ctor ac1 (jw/anode-tk-set) (cu/dsl-list1 (fvs 0)))
      (= name "make-call-node") (ctor ac2 (jw/anode-tk-call) (cu/dsl-list2 (fld 0) (fvs 1)))
      (= name "make-interop-node") (ctor ac3 (jw/anode-tk-interop) (cu/dsl-list3 (fld 0) (fld 1) (fvs 2)))
      (= name "make-map-node") (ctor ac2 (jw/anode-tk-map) (cu/dsl-list2 (fvs 0) (fvs 1)))
      (= name "make-new-node") (ctor ac2 (jw/anode-tk-new) (cu/dsl-list2 (fld 0) (fvs 1)))
      (= name "make-try-node") (ctor ac3 (jw/anode-tk-try) (cu/dsl-list3 (fld 0) (fvs 1) (d-anode-push-ref-n cx (arg 2) env)))
      (= name "make-js-star-node") (ctor ac2 (jw/anode-tk-jsstar) (cu/dsl-list2 (fld 0) (fvs 1)))
      (= name "make-interop-prop-symbol-node") (ctor ac1 (jw/anode-tk-iprsym) (cu/dsl-list1 (fld 0)))
      (= name "make-interop-method-symbol-node") (ctor ac1 (jw/anode-tk-imsym) (cu/dsl-list1 (fld 0)))
      (= name "make-def-node")
      (ctor ac5 (jw/anode-tk-def) (cu/dsl-list5 (fld 0) (ii 1) (fld 2) (call-fi cx amc (cu/dsl-list1 (cu/pair-form (d-emit-as cx (arg 3) env 0x7f)))) (fld 0)))
      (= name "make-js-var-node") (ctor ac1 (jw/anode-tk-jsvar) (cu/dsl-list1 (fld 0)))
      (= name "make-set-bang-node") (ctor ac2 (jw/anode-tk-setbang) (cu/dsl-list2 (fld 0) (fld 1)))
      (= name "make-interop-prop-node") (ctor ac2 (jw/anode-tk-interopprp) (cu/dsl-list2 (fld 0) (fld 1)))
      (= name "make-if-node") (ctor ac3 (jw/anode-tk-if) (cu/dsl-list3 (fld 0) (fld 1) (fld 2)))
      (= name "make-var-node") (ctor ac2 (jw/anode-tk-var) (cu/dsl-list2 (ii 0) (fld 1)))
      (= name "make-var-ref-node") (ctor ac2 (jw/anode-tk-varref) (cu/dsl-list2 (ii 0) (fld 1)))
      (= name "make-local-node") (ctor ac2 (jw/anode-tk-local) (cu/dsl-list2 (ii 0) (fld 1)))
      (= name "make-throw-node") (ctor ac1 (jw/anode-tk-throw) (cu/dsl-list1 (fld 0)))
      (= name "make-js-await-node") (ctor ac1 (jw/anode-tk-jsawait) (cu/dsl-list1 (fld 0)))
      (= name "make-catch-node") (ctor ac4 (jw/anode-tk-catch) (cu/dsl-list4 (fld 0) (fld 1) (ii 2) (fld 3)))
      (= name "make-binding-node") (ctor ac4 (jw/anode-tk-binding) (cu/dsl-list4 (ii 0) (fld 1) (fld 2) 0))
      (= name "make-param-node") (ctor ac4 (jw/anode-tk-binding) (cu/dsl-list4 (ii 0) (fld 1) 0 0))
      (= name "make-param-rest-node") (ctor ac4 (jw/anode-tk-binding) (cu/dsl-list4 (ii 0) (fld 1) 0 1))
      (= name "make-slot-name-node") (ctor ac4 (jw/anode-tk-binding) (cu/dsl-list4 (ii 0) (fld 1) 0 0))
      (= name "make-fn-node") (cu/pair (call-fi cx (jw/fn-ctor-fi mb) (cu/dsl-list2 (fvs 0) (fld 1))) host-type)
      (= name "make-fn-arity-node")
      (cu/pair (call-fi cx (+ (jw/fn-ctor-fi mb) 1) (cu/dsl-list4 (fvs 0) (fld 1) (d-anode-push-bool cx (arg 2) env) (fvs 3))) host-type)
      (= name "make-let-node") (ctor ac2 (jw/anode-tk-let) (cu/dsl-list2 (fvs 0) (fld 1)))
      (= name "make-letfn-node") (ctor ac2 (jw/anode-tk-letfn) (cu/dsl-list2 (fvs 0) (fld 1)))
      (= name "make-loop-node") (ctor ac3 (jw/anode-tk-loop) (cu/dsl-list3 (fvs 0) (fld 1) (d-anode-push-i32n cx (arg 2) env)))
      (= name "make-fn-multi-node")
      (cu/pair (call-fi cx (+ (jw/fn-ctor-fi mb) 2) (cu/dsl-list3 (fld 0) (fvs 1) (d-anode-push-i32n cx (arg 2) env))) host-type)
      :else (gap! (str "w5-emit-anode-ctor: " name " (the current frame gaps)")))))

(defn d-emit-ir-ctor
  "w5-emit-ir-ctor: an ir-*-create bridge as a native NODE block — k.acN(<NODE typeKey>, slots…) -> [form mt]"
  [cx node env name acbase]
  (let [ac1 acbase ac2 (+ acbase 1) ac3 (+ acbase 2) ac4 (+ acbase 3)
        arg (fn [i] (jw/call-arg node i))
        fld (fn [i] (d-anode-push-field cx (arg i) env))
        raw (fn [i] (cu/pair-form (d-emit-as cx (arg i) env 0x7f)))
        ii (fn [i] (d-anode-push-i32 cx (arg i) env))
        ctor (fn [fi tk args] (cu/pair (call-fi cx fi (cu/form-concat (cu/dsl-list1 tk) args)) host-type))]
    (cond
      (= name "ir-throw-create") (ctor ac1 0x4e544852 (cu/dsl-list1 (fld 0)))
      (= name "ir-js-await-create") (ctor ac1 0x4e415754 (cu/dsl-list1 (fld 0)))
      (= name "ir-do-create") (ctor ac1 (int-form 0x4e444f20) (cu/dsl-list1 (raw 0)))
      (= name "ir-recur-create") (ctor ac1 0x4e524543 (cu/dsl-list1 (raw 0)))
      (= name "ir-vector-create") (ctor ac1 0x4e564543 (cu/dsl-list1 (raw 0)))
      (= name "ir-set-create") (ctor ac1 0x4e534554 (cu/dsl-list1 (raw 0)))
      (= name "ir-local-create") (ctor ac1 0x4e4c4f43 (cu/dsl-list1 (ii 0)))
      (= name "ir-symbol-ref-create") (ctor ac1 0x4e53594d (cu/dsl-list1 (ii 0)))
      (= name "ir-var-ref-create") (ctor ac1 0x4e565246 (cu/dsl-list1 (ii 0)))
      (= name "ir-if-create") (ctor ac3 (int-form 0x4e494620) (cu/dsl-list3 (fld 0) (fld 1) (fld 2)))
      (= name "ir-set-bang-create") (ctor ac2 0x4e534221 (cu/dsl-list2 (fld 0) (fld 1)))
      (= name "ir-catch-create") (ctor ac2 0x4e434154 (cu/dsl-list2 (ii 0) (fld 1)))
      (= name "ir-call-create") (ctor ac2 0x4e43414c (cu/dsl-list2 (fld 0) (raw 1)))
      (= name "ir-js-star-create") (ctor ac2 (int-form 0x4e4a5320) (cu/dsl-list2 (fld 0) (raw 1)))
      (= name "ir-map-create") (ctor ac2 (int-form 0x4e4d4150) (cu/dsl-list2 (raw 0) (raw 1)))
      (= name "ir-let-create") (ctor ac2 0x4e4c4554 (cu/dsl-list2 (raw 0) (fld 1)))
      (= name "ir-letfn-create") (ctor ac2 0x4e4c464e (cu/dsl-list2 (raw 0) (fld 1)))
      (= name "ir-ns-create") (ctor ac1 (int-form 0x4e4e5320) (cu/dsl-list1 (ii 0)))
      (= name "ir-new-create") (ctor ac2 0x4e4e4557 (cu/dsl-list2 (ii 0) (raw 1)))
      (= name "ir-def-create") (ctor ac3 0x4e444546 (cu/dsl-list3 (ii 0) (fld 1) (d-anode-push-ref-n cx (arg 2) env)))
      (= name "ir-interop-create") (ctor ac4 0x4e494e54 (cu/dsl-list4 (ii 0) (fld 1) (ii 2) (raw 3)))
      (= name "ir-try-create") (ctor ac3 0x4e545259 (cu/dsl-list3 (fld 0) (raw 1) (fld 2)))
      (= name "ir-loop-create") (ctor ac3 (int-form 0x4e4c5020) (cu/dsl-list3 (raw 0) (fld 1) (ii 2)))
      :else (gap! (str "w5-emit-ir-ctor: " name " (unreachable: w5-ir-ctor-callee? gates the arm)")))))

(defn d-emit-reader-ctor
  "w5-emit-reader-ctor: reader-keyword -> k.kw(name, ns|0) · reader-wrap-symbol -> k.ws · else k.wd -> [form mt]"
  [cx node env name rdcbase]
  (let [argc (jw/ir-call-argc node)
        h (fn [i] (d-host-operand cx (jw/call-arg node i) env))]
    (cond
      (= name "reader-keyword") (cu/pair (call-fi cx rdcbase (cu/dsl-list2 (h 0) (if (= argc 2) (h 1) 0))) host-type)
      (= name "reader-wrap-symbol") (cu/pair (call-fi cx (+ rdcbase 1) (cu/dsl-list2 (h 0) (h 1))) host-type)
      :else (cu/pair (call-fi cx (+ rdcbase 2) (cu/dsl-list1 (h 0))) host-type))))

(defn d-emit-conjslab-hostleg "w5-emit-conjslab-hostleg: u.d2(coll, vals, name) over the held locals" [cx node scoll svals]
  (dcall-form cx (cu/dsl-list2 (lsym scoll) (lsym svals)) (jw/-wcoff node) (jw/wu-fi-d2)))

(defn d-emit-conjslab-arm
  "w5-emit-conjslab-arm: (conj-slab-arm coll vals) — a native vec×vec conj loop over the scan-read scratch block
   when both resolve to T_VEC roots, else the host u.d2 -> [form mt]"
  [cx node env ombase base]
  (let [scoll (+ base 0) svals (+ base 1) scollabs (+ base 2) svalsabs (+ base 3)
        sn (+ base 4) si (+ base 5) sroot (+ base 6)
        host (d-emit-conjslab-hostleg cx node scoll svals)]
    (cu/pair (cu/dsl-list6 'wasm/do
           (cu/dsl-list3 'wasm/set! (lsym scoll) (d-host-operand cx (jw/call-arg node 0) env))
           (cu/dsl-list3 'wasm/set! (lsym svals) (d-host-operand cx (jw/call-arg node 1) env))
           (cu/dsl-list3 'wasm/set! (lsym scollabs) (d-w6k-emit-coll-abs-of-local cx scoll))
           (cu/dsl-list3 'wasm/set! (lsym svalsabs) (d-w6k-emit-coll-abs-of-local cx svals))
           (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/bit-and (cu/dsl-list3 'wasm/>= (lsym scollabs) 0) (cu/dsl-list3 'wasm/>= (lsym svalsabs) 0))
                 (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/bit-and (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load8-u (lsym scollabs)) 18)
                                              (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load8-u (lsym svalsabs)) 18))
                       (cu/dsl-list6 'wasm/do
                             (cu/dsl-list3 'wasm/set! (lsym sn)
                                   (unbox-int-form cx (call-fi cx (+ ombase 3) (cu/dsl-list1 (lsym svalsabs))) false))
                             (cu/dsl-list3 'wasm/set! (lsym sroot) (lsym scollabs))
                             (cu/dsl-list3 'wasm/set! (lsym si) 0)
                             (cu/dsl-list3 'wasm/block 'conj-exit
                                   (cu/dsl-list6 'wasm/loop 'conj-next
                                         (cu/dsl-list3 'wasm/br-if 'conj-exit (cu/dsl-list3 'wasm/>= (lsym si) (lsym sn)))
                                         (cu/dsl-list3 'wasm/set! (lsym sroot)
                                               (call-fi cx (jw/wu-fi-vj)
                                                        (cu/dsl-list2 (lsym sroot) (call-fi cx (+ ombase 2) (cu/dsl-list2 (lsym svalsabs) (call-fi cx 0 (cu/dsl-list1 (lsym si))))))))
                                         (cu/dsl-list3 'wasm/set! (lsym si) (cu/dsl-list3 'wasm/+ (lsym si) 1))
                                         (cu/dsl-list2 'wasm/br 'conj-next)))
                             (lsym sroot))
                       host)
                 host)) host-type)))

(defn d-emit-objmodel-arm
  "w5-emit-objmodel-arm: a reader-served *Arm call (conj-slab / has / count / get / vec-nth / vec-get) natively over
   r.cp/r.g/r.t/r.c at ombase, the host u.d<n> leg when the coll is not a kernel root -> [form mt]"
  [cx node env name ombase]
  (let [mb (cx-mb cx)
        noff (jw/-wcoff node)
        h (fn [i] (d-host-operand cx (jw/call-arg node i) env))
        ifi (fn [c t e] (cu/dsl-list6 'wasm/if :- :i32 c t e))
        ca (fn [] (d-objmodel-emit-coll-abs cx node env))
        ko (fn [] (d-objmodel-emit-key-off cx node env))
        abs-ok (fn [] (cu/dsl-list3 'wasm/>= (ca) 0))
        cnt (fn [] (unbox-int-form cx (call-fi cx (+ ombase 3) (cu/dsl-list1 (ca))) false))]
    (cond
      (= name "conj-slab-arm")
      (if (jw/scan-active mb)
        (d-emit-conjslab-arm cx node env ombase (jw/scan-base mb))
        (cu/pair (dcall-form cx (cu/dsl-list2 (h 0) (h 1)) noff (jw/wu-fi-d2)) host-type))
      (= name "hash-map-has-arm")
      (cu/pair (ifi (abs-ok) (call-fi cx ombase (cu/dsl-list2 (ca) (ko))) (dcall-form cx (cu/dsl-list2 (h 0) (h 1)) noff (jw/wu-fi-d2))) host-type)
      (or (= name "vector-count") (= name "hash-map-count"))
      (cu/pair (ifi (abs-ok) (call-fi cx (+ ombase 3) (cu/dsl-list1 (ca))) (dcall-form cx (cu/dsl-list1 (h 0)) noff (jw/wu-fi-d1))) host-type)
      (= name "hash-map-get-arm")
      (cu/pair (ifi (abs-ok)
            (ifi (call-fi cx (jw/wu-fi-tr) (cu/dsl-list1 (call-fi cx ombase (cu/dsl-list2 (ca) (ko)))))
                 (call-fi cx (+ ombase 1) (cu/dsl-list2 (ca) (ko)))
                 (h 2))
            (dcall-form cx (cu/dsl-list3 (h 0) (h 1) (h 2)) noff (jw/wu-fi-d3))) host-type)
      (= name "vector-nth-arm")
      (let [argc (jw/ir-call-argc node)
            io (fn [] (d-objmodel-emit-int-off cx node env))]
        (cu/pair (ifi (abs-ok)
              (ifi (cu/dsl-list3 'wasm/<u (unbox-int-form cx (io) false) (cnt))
                   (call-fi cx (+ ombase 2) (cu/dsl-list2 (ca) (io)))
                   (if (= argc 3) (h 2) (cu/dsl-list1 'wasm/unreachable)))
              (if (= argc 3)
                (dcall-form cx (cu/dsl-list3 (h 0) (h 1) (h 2)) noff (jw/wu-fi-d3))
                (dcall-form cx (cu/dsl-list2 (h 0) (h 1)) noff (jw/wu-fi-d2)))) host-type))
      (= name "vector-get-arm")
      (let [vk (fn [] (d-objmodel-emit-veckey-int-off cx node env))]
        (cu/pair (ifi (abs-ok)
              (ifi (cu/dsl-list3 'wasm/>= (vk) 0)
                   (ifi (cu/dsl-list3 'wasm/<u (unbox-int-form cx (vk) false) (cnt))
                        (call-fi cx (+ ombase 2) (cu/dsl-list2 (ca) (vk)))
                        (h 2))
                   (h 2))
              (dcall-form cx (cu/dsl-list3 (h 0) (h 1) (h 2)) noff (jw/wu-fi-d3))) host-type))
      :else (gap! (str "w5-emit-objmodel-arm: " name " (the current frame gaps)")))))

(defn d-emit-corename-arm
  "w5-emit-corename-arm: core-name -> r.cn (cnbase), core-id? -> r.ci (cnbase+1), over the id operand -> [form mt]"
  [cx node env name cnbase]
  (cu/pair (call-fi cx (if (or (= name "core-id?") (= name "jit-core-id?")) (+ cnbase 1) cnbase)
            (cu/dsl-list1 (d-host-operand cx (jw/call-arg node 0) env))) host-type))

(defn d-emit-unintern-arm
  "w5-emit-unintern-arm: a band-guarded unintern — id < 256 -> r.un(id_off), else the host u.d1(id_off, name),
   the operand held in the derived scratch (an unmarked frame takes the host leg alone) -> [form mt]"
  [cx node env unfi noff]
  (let [s (+ (jw/numbox-scratch (cx-mb cx)) 1)
        op (d-host-operand cx (jw/call-arg node 0) env)]
    (if (< s 1)
      (cu/pair (dcall-form cx (cu/dsl-list1 op) noff (jw/wu-fi-d1)) host-type)
      (let [ls (lsym s)]
        (cu/pair (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/< (cu/dsl-list4 'wasm/i32-load (cu/dsl-list3 'wasm/local-tee ls op) :offset 16) 256)
               (call-fi cx unfi (cu/dsl-list1 ls))
               (dcall-form cx (cu/dsl-list1 ls) noff (jw/wu-fi-d1))) host-type)))))

(defn d-emit-str2-long
  "jw/w5-emit-str2-long (THE STR DOOR'S RAW LONG): (vs.core/rt-str2-door a n), n a local the rung holds as a long —
   a as a slab offset, then the long into the i64 scratch s0 and its two words raw, the call vs.core/rt-str2-door-l
   (u.d3); no box for n"
  [cx node env]
  (let [noff (jw/wasm-intern-str "vs.core/rt-str2-door-l")]
    (if (< noff 0)
      (gap! "w5-emit-str2-long: the rt-str2-door-l leaf")
      (let [s0 (rung-s cx 0)]
        (cu/pair (dcall-form cx (cu/dsl-list3 (d-host-operand cx (jw/call-arg node 0) env)
                                              (cu/dsl-list3 'wasm/do
                                                            (cu/dsl-list3 'wasm/set! s0
                                                              (d-emit-rung cx (jw/call-arg node 1) env (jw/w6-mt-long)))
                                                            (cu/dsl-list2 'wasm/i32-wrap-i64 s0))
                                              (cu/dsl-list2 'wasm/i32-wrap-i64 (cu/dsl-list3 'wasm/shr-u s0 32)))
                             noff (jw/wu-fi-d3))
                 host-type)))))

(defn d-emit-typed-call
  "jw/w5-emit-typed-call (THE TYPED CALL, U2 step 5a, §2.2 (d)): u.t:<sig> at import fi over the arguments raw at the
   signature's valtypes (a long / double param's argument d-emit-rung at its class, an any param's a slab offset) and the
   name leaf last — `(wasm/typed-call l<p> fi sig arg… noff)`, which vs.wasm.encode writes as the arguments, `call fi` and
   the payload set into the park l<p> (jw/w5-typed-park), the tag left on the stack; then tag 1 the payload's low word (the
   handle), tag 0 the scalar boxed once (d-box-local, under the ^:unboxed claim's refusal); an any result the handle
   whatever the tag. The site noted as its record's typed-call row -> [form mt]"
  [cx node env sig fi noff]
  (let [mb (cx-mb cx) ps (nth sig 0) r (nth sig 1) pi (jw/w5-typed-park mb env sig) lp (lsym pi)
        door? (jw/w5-door-typed-fits? node sig)   ;; read before the arguments: a door inside them saves and restores
        dvt (jw/w5-door-vt)
        args (cu/form-range (count ps)
                            (fn [i] (let [t (nth ps i) a (jw/call-arg node i)]
                                      (cond (= t "long") (d-emit-rung cx a env (jw/w6-mt-long))
                                            (= t "double") (d-emit-rung cx a env (jw/w6-mt-dbl))
                                            :else (d-host-operand cx a env)))))
        tc (cu/dsl-list* 'wasm/typed-call (cu/form-concat (cu/dsl-list3 lp fi sig) (cu/form-conj args noff)))
        hd (cu/dsl-list2 'wasm/i32-wrap-i64 (if (= r "double") (cu/dsl-list2 'wasm/i64-reinterpret-f64 lp) lp))
        form (cond
               ;; THE DOOR (step 5b): the handle is x's form; the call itself goes to the door (d-door-x) as its `if`'s test
               door? (do (jw/w5-door-site! node dvt [sig pi tc]) hd)
               (or (= r "long") (= r "double"))
               (cu/dsl-list6 'wasm/if :- :i32 tc hd (d-box-local cx lp (if (= r "long") (jw/w6-mt-long) (jw/w6-mt-dbl))))
               :else (cu/dsl-list3 'wasm/do (cu/dsl-list2 'wasm/drop tc) lp))]
    (jw/w5-typed-call-note! (nth (jw/w5-typed-calls-of mb) 3) (jw/uni-callee-name node) sig)
    (cu/pair form host-type)))

(defn d-emit-typed-self-call
  "jw/w5-emit-typed-self-call (THE INSTANCE'S SELF-CALL): the instance itself at funcidx fi over the arguments raw at the
   signature's valtypes, no name leaf — `(wasm/typed-self l<p> fi sig arg…)`, which vs.wasm.encode writes as the arguments,
   `call fi` and the payload set into the park, the tag left; then tag 1 the handle, tag 0 the scalar boxed once, an any
   result the handle whatever the tag -> [form mt]"
  [cx node env sig fi]
  (let [mb (cx-mb cx) ps (nth sig 0) r (nth sig 1) pi (jw/w5-typed-park mb env sig) lp (lsym pi)
        args (cu/form-range (count ps)
                            (fn [i] (let [t (nth ps i) a (jw/call-arg node i)]
                                      (cond (= t "long") (d-emit-rung cx a env (jw/w6-mt-long))
                                            (= t "double") (d-emit-rung cx a env (jw/w6-mt-dbl))
                                            :else (d-host-operand cx a env)))))
        tc (cu/dsl-list* 'wasm/typed-self (cu/form-concat (cu/dsl-list3 lp fi sig) args))
        hd (cu/dsl-list2 'wasm/i32-wrap-i64 (if (= r "double") (cu/dsl-list2 'wasm/i64-reinterpret-f64 lp) lp))
        form (if (or (= r "long") (= r "double"))
               (cu/dsl-list6 'wasm/if :- :i32 tc hd (d-box-local cx lp (if (= r "long") (jw/w6-mt-long) (jw/w6-mt-dbl))))
               (cu/dsl-list3 'wasm/do (cu/dsl-list2 'wasm/drop tc) lp))]
    (cu/pair form host-type)))

(defn d-door-x
  "jw/w5-emit-door-x / w5-emit-door-x-end (THE TYPED CALL AT A DOOR, U2 step 5b): x boxed into the derived i32 scratch
   l<ti>, then door (the door's own test and arms over it) — `(wasm/do (wasm/set! t x) door)`. When x itself reached the
   typed site in door mode, that site gave the handle as x's form and left the call to the door:
   `(wasm/if :- vt <the call> (wasm/do (wasm/set! t <the handle>) door) <tag 0: the payload raw, a long into the double
   door converted>)`. The callee runs once"
  [cx x env vt ti door]
  (let [t (lsym ti)
        old (jw/w5-door-begin! x vt)
        xf (cu/pair-form (d-emit-as-boxed cx x env host-type))
        tp (jw/w5-door-end! old)
        body (cu/dsl-list3 'wasm/do (cu/dsl-list3 'wasm/set! t xf) door)]
    (if (nil? tp)
      body
      (let [lp (lsym (nth tp 1)) r (nth (nth tp 0) 1)]
        (cu/dsl-list6 'wasm/if :- (if (= vt 0x7c) :f64 :i64) (nth tp 2) body
                      (if (and (= vt 0x7c) (= r "long")) (cu/dsl-list2 'wasm/f64-convert-i64 lp) lp))))))

;; skeleton of jw/w5-emit-uni-call — arms gap until ported (vs/toolchain/dsl-skeleton.py)
(defn d-emit-uni-call
  [cx node env]
  (let [mb (cx-mb cx)]
    (let [noff (jw/-wcoff node) argc (jw/ir-call-argc node) name (jw/uni-callee-name node) cname (jw/-wcnm node)]
      (cond
        (< noff 0)
          (if (and (<= argc 3) (>= (jw/wcall-fi mb) 0))
            (cu/pair (call-fi cx (+ (jw/wcall-fi mb) argc)
                      (cu/form-concat (cu/dsl-list1 (cu/pair-form (d-emit-as cx (jw/call-fn-node node) env host-type)))
                            (cu/form-range argc (fn [i] (d-host-operand cx (jw/call-arg node i) env))))) host-type)
            (gap! "w5-emit-uni-call#0: a fn-value call past 3 args or without u.W (the current frame gaps)"))
        ;; THE STR DOOR'S RAW LONG (jw/w5-str2-long?): the door's number a rung long, its words raw to rt-str2-door-l
        (jw/w5-str2-long? node env)
          (d-emit-str2-long cx node env)
        ;; THE TYPED CALL (jw/w5-typed-site, U2 step 5a): a callee instance the arguments match, its signature imported
        (some? (jw/w5-typed-site mb node env))
          (let [ts (jw/w5-typed-site mb node env)] (d-emit-typed-call cx node env (nth ts 0) (nth ts 1) noff))
        ;; THE ARGUMENT LITERAL (jw/w5-kvlit-k): a short map literal's 2k items, the arguments of rt-kvmap-own/<2k>
        (> (jw/w5-kvlit-k node) 0)
          (let [k (jw/w5-kvlit-k node) a (jw/call-arg node 0)]
            (cu/pair (dcall-form cx (cu/form-range (* 2 k) (fn [i] (d-host-operand cx (jw/vec-item a i) env)))
                         noff (jw/w5-kvlit-ufi k)) host-type))
        (and (= name "str") (> argc 6) (or (> argc 8) (< (jw/w5-wide-fi-d env) 0)))
          (d-emit-str-runs cx node env noff argc 6)
        (jw/w5-wide-jsobj? node argc)
          (d-emit-jsobj-fold cx node env noff (jw/wu-fi-d1) (jw/wu-fi-d2) (jw/wu-fi-d3))
        (and (or (= argc 7) (= argc 8)) (>= (jw/w5-wide-fi-d env) 0))
          (cu/pair (dcall-form cx (cu/form-range argc (fn [i] (d-host-operand cx (jw/call-arg node i) env)))
                       noff (+ (jw/w5-wide-fi-d env) (- argc 7))) host-type)
        (> argc 6)
          (d-emit-spread cx node env (jw/wu-fi-vc) (jw/wu-fi-vj) (jw/wu-fi-d1))
        (>= (jw/uni-predcall-kind node) 0)
          (cu/pair (call-fi cx (jw/uni-predcall-fi mb)
                    (cu/dsl-list4 noff (d-host-operand cx (jw/call-arg node 0) env) (jw/uni-predcall-field-off node) (d-host-operand cx (jw/uni-predcall-cap node) env))) host-type)
        (>= (jw/uni-arrmap-kind node) 0)
          (d-emit-arrmap cx node env)
        (and (>= (jw/anode-ctor-fi mb) 0) (jw/w5-anode-ctor-callee? cname))
          (d-emit-anode-ctor cx node env cname (jw/anode-ctor-fi mb))
        (and (>= (jw/anode-ctor-fi mb) 0) (jw/w5-ir-ctor-callee? cname))
          (d-emit-ir-ctor cx node env cname (jw/anode-ctor-fi mb))
        (and (>= (jw/reader-ctor-fi mb) 0) (jw/w5-reader-ctor-callee? cname))
          (d-emit-reader-ctor cx node env cname (jw/reader-ctor-fi mb))
        ;; set-init and the setters (F26): the block operand lowered ONCE, held in the derived scratch s and answered
        ;; as the left operand of an add whose right operand is the store and a 0 — the emitter's bytes
        (and (= argc 2) (= cname "set-init") (>= (+ (jw/numbox-scratch mb) 1) 1))
          (let [s (lsym (+ (jw/numbox-scratch mb) 1))
                held (cu/dsl-list3 'wasm/local-tee s (d-w6-emit-host-operand-unboxed cx (jw/call-arg node 0) env))]
            (cu/pair (cu/dsl-list3 'wasm/+ held
                   (cu/dsl-list3 'wasm/do
                         (cu/dsl-list3 'wasm/i32-store (cu/dsl-list3 'wasm/+ s 32)
                               (if (jw/w5-sc-on? mb env)   ;; L24: the init rides r.ss (b, 0, init) (jit_wasm.vs's arm)
                                 (call-fi cx (jw/w5-sc-fi-store env) (cu/dsl-list3 s 0 (d-w6-emit-host-operand-unboxed cx (jw/call-arg node 1) env)))
                                 (d-w6-emit-host-operand-unboxed cx (jw/call-arg node 1) env)))
                         0)) host-type))
        (and (= argc 2) (or (= cname "frame-slot-int") (= cname "frame-slot-offset") (= cname "frame-slot-string")))
          (cu/pair (cu/dsl-list2 'wasm/i32-load (d-w6z-emit-frame-slot-addr cx node env nil)) (if (= cname "frame-slot-int") 0x7f host-type))
        (and (= argc 3)
          (or (= cname "frame-set-slot-int") (= cname "frame-set-slot-offset") (= cname "frame-set-slot-string"))
          (>= (+ (jw/numbox-scratch mb) 1) 1))
          (if (jw/w5-sc-on? mb env)
            ;; L24 THE FRAME-STORE RULE (jit_wasm.vs's arm): leg r.ss (c, old, new) → new as the store's value operand, the
            ;; address its first operand (on the wasm stack under the value: no local the value's code opens a scope in can
            ;; reach it — MEASURED before, the byte emitter's twin lost sc-bind!'s store to an inlined let's scope handle);
            ;; the block, the holder, in the scope local above the scopes the index may open, read before the value
            ;; a RAW NUMBER (the value's static machine type is i32, jw/w5-value-mt 0x7f: bitwise / compare / frame-slot-int
            ;; results, i32 locals) is a word with no custody: a plain store, no r.ss (jit_wasm.vs's arm). Any other -int
            ;; value may be a block (the -acc-* element stores) and keeps r.ss
            (let [th (lsym (+ (jw/w5-sc-base mb env) (jw/w5-sc-depth env) (jw/w5-sc-need (jw/call-arg node 1))))
                  held (cu/dsl-list3 'wasm/local-tee th (d-w6-emit-host-operand-unboxed cx (jw/call-arg node 0) env))
                  raw? (and (= cname "frame-set-slot-int") (= (jw/w5-value-mt (jw/call-arg node 2) env) 0x7f))
                  ;; a RUNG LONG too (jit_wasm.vs's arm, type-system unit N): its low word, i32.wrap_i64, stored plain
                  rlong? (and (= cname "frame-set-slot-int") (not raw?) (vs.analyzer/ty-long? (jw/w5-rung-mt (jw/call-arg node 2) env)))]
              (cu/pair (cu/dsl-list3 'wasm/+ held
                     (cu/dsl-list3 'wasm/do
                           (cu/dsl-list3 'wasm/i32-store (d-w6z-emit-frame-slot-addr cx node env th)
                                 (cond
                                   raw? (cu/pair-form (d-emit-as cx (jw/call-arg node 2) env 0x7f))
                                   rlong? (cu/dsl-list2 'wasm/i32-wrap-i64 (d-emit-rung cx (jw/call-arg node 2) env (jw/w6-mt-long)))
                                   :else
                                   (call-fi cx (jw/w5-sc-fi-store env)
                                            (cu/dsl-list3 th 0   ;; old as 0: the store never lets old go (jit_wasm.vs's arm)
                                                          (if (= cname "frame-set-slot-int")   ;; the int setter too (jit_wasm.vs's arm)
                                                            (d-w6-emit-host-operand-unboxed cx (jw/call-arg node 2) env)
                                                            (d-w6z-emit-frame-store-off cx (jw/call-arg node 2) env))))))
                           0)) host-type))
            (let [s (lsym (+ (jw/numbox-scratch mb) 1))
                  held (cu/dsl-list3 'wasm/local-tee s (d-w6-emit-host-operand-unboxed cx (jw/call-arg node 0) env))]
              (cu/pair (cu/dsl-list3 'wasm/+ held
                     (cu/dsl-list3 'wasm/do
                           (cu/dsl-list3 'wasm/i32-store (d-w6z-emit-frame-slot-addr cx node env s)
                                 (if (= cname "frame-set-slot-int")
                                   (d-w6-emit-host-operand-unboxed cx (jw/call-arg node 2) env)
                                   (d-w6z-emit-frame-store-off cx (jw/call-arg node 2) env)))
                           0)) host-type)))
        (and (= argc 1) (= cname "frame-count"))
          (cu/pair (cu/dsl-list4 'wasm/i32-load (d-w6-emit-host-operand-unboxed cx (jw/call-arg node 0) env) :offset 16) 0x7f)
        (and (>= (jw/objmodel-arm-fi mb) 0)
          (= (jw/objmodel-arm-callee-p cname) 1)
          (jw/w5-objmodel-arm-argc-ok? cname argc))
          (d-emit-objmodel-arm cx node env cname (jw/objmodel-arm-fi mb))
        (and (>= (jw/corename-fi mb) 0) (jw/w5-corename-callee? cname))
          (d-emit-corename-arm cx node env cname (jw/corename-fi mb))
        (and (>= (jw/unintern-fi mb) 0) (jw/w5-unintern-callee? cname))
          (d-emit-unintern-arm cx node env (jw/unintern-fi mb) noff)
        :else
          (cu/pair (call-fi cx
                   (cond (= argc 0) (jw/wu-fi-d0) (= argc 1) (jw/wu-fi-d1) (= argc 2) (jw/wu-fi-d2)
                         (= argc 3) (jw/wu-fi-d3) (= argc 4) (jw/wu-fi-d4) (= argc 5) (jw/wu-fi-d5) :else (jw/wu-fi-d6))
                   (cu/form-conj (cu/form-range argc (fn [i] (d-host-operand cx (jw/call-arg node i) env))) noff)) host-type)))))

;; jw/w5-emit-test-node — a test's raw 0/1 i32 (the fused arms, else the generic decode)
(declare d-int-edge-test d-eqk-box-test d-ordk-box-test d-ident-test d-same-test)
(defn d-emit-test-node
  [cx test env]
  (let [mb (cx-mb cx)]
    (cond
      (jw/w5-rung-test? test env)
        (d-rung-test cx test env)
      (jw/w5-heapclass-test-fusible? mb test env)
        (cu/pair-form (d-emit-heapclass-pred-x cx test env true))
      (and (= (jw/ir-type-key test) 0x4e43414c)
        (= (jw/ir-call-argc test) 2)
        (let [nm (jw/call-core-name test)] (or (= nm "=") (= nm "not=")))
        (or (jw/host-abi mb) (jw/host-call-abi mb) (jw/uni-flag mb))
        (jw/w5-typename-eq? test env))
        (cu/pair-form (d-emit-typename-eq cx test env (= (jw/call-core-name test) "not=")))
      (jw/w5-eq-test-fusible? mb test env)
        (let [negate (and (not (= (jw/-wcnm test) "strict-equal?")) (= (jw/call-core-name test) "not="))]
          (cu/pair-form (d-emit-eq-typekey cx test env negate (jw/w5-eq-test-name-off test negate) true)))
      (jw/w5-int-edge-test? mb test env)
        (d-int-edge-test cx test env)
      (jw/w5-eqk-box-test? mb test env)
        (d-eqk-box-test cx test env)
      (jw/w5-ordk-box-test? mb test env)
        (d-ordk-box-test cx test env)
      (jw/w5-ident-test? mb test env)
        (d-ident-test cx test env)
      (jw/w5-same-test? mb test env)
        (d-same-test cx test env)
      :else
        (d-emit-test-generic cx test env))))

(defn d-int-edge-test
  "jw/w5-emit-int-edge-test: (int? x) of a boxed local — nil 0 · a raw scalar 1 · an INT32 box inside the slab 1 · else the call"
  [cx test env]
  (let [mb (cx-mb cx) ts (lsym (+ (jw/numbox-scratch mb) 1))
        a (cu/pair-form (d-emit-typed cx (jw/call-arg test 0) env))]
    (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list2 'wasm/zero? (cu/dsl-list3 'wasm/local-tee ts a))
                  0
                  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u ts (int-form 65536))
                                1
                                (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u ts (slab-end))
                                              (d-emit-test-generic cx test env)
                                              (cu/dsl-list6 'wasm/if :- :i32
                                                            (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load ts) -791621423)
                                                            1
                                                            (d-emit-test-generic cx test env)))))))

(defn d-eqk-box-test
  "jw/w5-emit-eqk-box-test (T5 (3)): (= x K) of a boxed local and a literal K in [1, 65535] — a word below 65536 compared
   raw with K (i32.ne for not=), an INT32 box inside the slab its @+16 payload, any other word the test as written"
  [cx test env]
  (let [mb (cx-mb cx) ts (lsym (+ (jw/numbox-scratch mb) 1))
        ki (jw/w5-eqk-k test)
        k (jw/ir-lit-int (jw/call-arg test ki))
        a (cu/pair-form (d-emit-typed cx (jw/call-arg test (- 1 ki)) env))]
    (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u (cu/dsl-list3 'wasm/local-tee ts a) (int-form 65536))
                  (cu/dsl-list3 (if (= (jw/w5-eqk-neg test) 1) 'wasm/not= 'wasm/=) ts (int-form k))
                  ;; past the slab the test as written; an INT32 box its @+16 payload compared with K; else as written
                  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u ts (slab-end))
                                (d-emit-test-generic cx test env)
                                (cu/dsl-list6 'wasm/if :- :i32
                                              (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load ts) -791621423)
                                              (cu/dsl-list3 (if (= (jw/w5-eqk-neg test) 1) 'wasm/not= 'wasm/=)
                                                            (cu/dsl-list4 'wasm/i32-load ts :offset 16) (int-form k))
                                              (d-emit-test-generic cx test env))))))

(defn d-ordk-box-test
  "jw/w5-emit-ordk-box-test (unit 5): (< x K) / (> x K) / (<= x K) / (>= x K), or K first, of a boxed local and an i32 literal
   K — a word in [1, 65535] compared raw and signed with K, an INT32 box inside the slab its @+16 payload, nil or any other
   word the test as written"
  [cx test env]
  (let [mb (cx-mb cx) ts (lsym (+ (jw/numbox-scratch mb) 1))
        ki (jw/w5-ordk-k test)
        op (jw/w5-ordk-op test)
        cmp (cond (= op 0) 'wasm/< (= op 1) 'wasm/> (= op 2) 'wasm/<= :else 'wasm/>=)
        k (jw/ir-lit-int (jw/call-arg test ki))
        a (cu/pair-form (d-emit-typed cx (jw/call-arg test (- 1 ki)) env))]
    (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u (cu/dsl-list3 'wasm/- (cu/dsl-list3 'wasm/local-tee ts a) 1)
                                                (int-form 65535))
                  (cu/dsl-list3 cmp ts (int-form k))
                  ;; nil or past the slab the test as written; an INT32 box its @+16 payload compared with K; else as written
                  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/bit-or (cu/dsl-list2 'wasm/zero? ts)
                                                              (cu/dsl-list3 'wasm/>=u ts (slab-end)))
                                (d-emit-test-generic cx test env)
                                (cu/dsl-list6 'wasm/if :- :i32
                                              (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load ts) -791621423)
                                              (cu/dsl-list3 cmp (cu/dsl-list4 'wasm/i32-load ts :offset 16) (int-form k))
                                              (d-emit-test-generic cx test env))))))

(defn d-ident-test
  "jw/w5-emit-ident-test (P10): (identical? a b) / (= x :kw) of two pure operands — the same word below 65536, or a non-
   FLOAT64 block inside the slab, answers 1 inline; any other case the test as written"
  [cx test env]
  (let [mb (cx-mb cx) ts (lsym (+ (jw/numbox-scratch mb) 1))
        a (cu/pair-form (d-emit-typed cx (jw/call-arg test 0) env))
        b (cu/pair-form (d-emit-typed cx (jw/call-arg test 1) env))
        a2 (cu/pair-form (d-emit-typed cx (jw/call-arg test 0) env))]
    (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/= a b)
                  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u (cu/dsl-list3 'wasm/local-tee ts a2) (int-form 65536))
                                1
                                (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/<u ts (cu/dsl-list3 'wasm/- (slab-end) (int-form 24)))
                                              (cu/dsl-list6 'wasm/if :- :i32
                                                            (cu/dsl-list3 'wasm/not= (cu/dsl-list2 'wasm/i32-load ts) -151587082)
                                                            1
                                                            (d-emit-test-generic cx test env))
                                              (d-emit-test-generic cx test env)))
                  (d-emit-test-generic cx test env))))

(defn d-same-test
  "jw/w5-emit-same-test (THE DOOR'S SAME WORD): (vs.core/rt-same? r c) of two pure operands — the two words compared, each
   emitted once in the call's order; the row's own answer ($pm_same: box_bool of the same compare) without its call"
  [cx test env]
  (cu/dsl-list3 'wasm/=
                (cu/pair-form (d-emit-typed cx (jw/call-arg test 0) env))
                (cu/pair-form (d-emit-typed cx (jw/call-arg test 1) env))))

;; jw/w5-emit-test — d-emit-test-node's form, carrying the test's source-location record (THE POSITION MARKS, above
;; d-emit-typed)
(defn d-emit-test
  [cx test env]
  (vs.wasm.backend/rt-pos-link (d-emit-test-node cx test env) test))


(defn d-emit-test-generic
  "w5-emit-test-generic: a test's value as a raw 0/1 i32"
  [cx test env]
  (let [mb (cx-mb cx) r (d-emit-typed cx test env) f (cu/pair-form r) tmt (cu/pair-mt r)]
    (cond
      ;; a NUMBER is truthy: its raw i32 / f64 evaluated and dropped, the flag 1 (jw/w5-num-node?)
      (and (or (= tmt 0x7f) (= tmt 0x7c)) (jw/w5-num-node? test env)) (cu/dsl-list3 'wasm/do (cu/dsl-list2 'wasm/drop f) 1)
      (= tmt 0x7c) (cu/dsl-list3 'wasm/not= f (cu/dsl-list2 'wasm/f64-const "0"))
      (or (= tmt host-type) (= tmt host-type-f64))
      (if (jw/w5-uni-env? env)
        (if (>= (jw/numbox-scratch mb) 0)
          (let [ts (lsym (+ (jw/numbox-scratch mb) 1))]
            (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list2 'wasm/zero? (cu/dsl-list3 'wasm/local-tee ts f))
                  0
                  (cu/dsl-list6 'wasm/if :- :i32 (cu/dsl-list3 'wasm/>=u ts (slab-end))
                        1
                        (cu/dsl-list2 'wasm/zero?
                              (cu/dsl-list3 'wasm/bit-or
                                    (cu/dsl-list3 'wasm/bit-and (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load ts) -2004318072)
                                          (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load ts :offset 4) -2004318072))
                                    (cu/dsl-list3 'wasm/bit-and (cu/dsl-list3 'wasm/= (cu/dsl-list2 'wasm/i32-load ts) -353703190)
                                          (cu/dsl-list3 'wasm/= (cu/dsl-list4 'wasm/i32-load ts :offset 4) -353703190)))))))
          (call-fi cx (jw/wu-fi-tr) (cu/dsl-list1 f)))
        (gap! "w5-emit-test-generic: a host-call frame"))
      :else f)))
