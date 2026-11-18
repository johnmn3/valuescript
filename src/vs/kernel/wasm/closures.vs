(ns vs.kernel.wasm.closures
  "The wasm-DSL source of the kernel module `closures` (VS-DSL phase 2): `module-form`, forward-transpiled by
   vs.wasm.transpile and assembled by wabt, is byte-identical to the assembled closures.wat — the gate is
   `scripts/dsl-port-gate closures`. Converted from closures.wat by toolchain/wat-port-gen (vs.wasm.parse/wat->vs-raw,
   the faithful ingest) with the WAT's comments beside the forms they annotate; the module's own notes follow." {:vs/lang true})

;; closures.wat — the in-module closure representation: the CLO block, its
;; constructors (clo0..clo4, the replacements for the u.C0–C4 imports), its
;; accessors and its invoke entries.
;;
;; CONTENTS: REP + CTOR + INVOKE. The invoke half follows the calling
;; convention written below (see ██ THE MEMBER CALLING CONVENTION ██).
;;
;; HOW IT IS LINKED. The bake links this module only over a member map: when
;; the manifest carries `mkcloMembers` (the cid → member map the emitter
;; writes), bake.vs's `plan-closures` checks the mint-set partition for
;; totality, `synthesize-chains` builds the invoke.d0–d3 bodies and the cut
;; fills this module's dispatch table with them (§C5: entry k is invoke.d<k>),
;; and the u.C legs resolve to clo0..clo4. A manifest with no
;; mkcloMembers leaves the u.C legs as host legs. Resolving u.C0–C4 to a ctor
;; whose block nothing can call would turn a loud "missing host function"
;; into a silently wrong value; tying the link to a total member map is what
;; prevents that. Removing a u.C leg outright is the bake's
;; `--closures-clo-remove` flag, which refuses unless every leg it removes has a
;; matching export here.
;;
;; ── The census this rep is derived from (measured over the mint set) ──
;; manifest.mkcloSources: 29 distinct CIDs, capture histogram 0:9 1:5 2:5 3:9
;; 4:1, 10 carrying the negative self-slot, all 29 one mechanical two-level
;; binder shape (the emitter). 31 u.C call sites in the binary
;; (u.C0 11 · C1 5 · C2 5 · C3 9 · C4 1 — 2 CIDs mint at two sites).
;;
;; Consumer census (decoded from the committed code section — the operand that
;; consumes each u.C result), because it is what fixes this ABI:
;;   12 sites -> call vs.core/vs-lazy-seq   (an IN-MODULE member: the closure
;;                                           arrives as a param — PARAM-ABI)
;;    7 sites -> call IMPORT u.f2           (host handoff: needs a real JS fn;
;;                                           dies with u.f2, NOT with u.C)
;;    1 site  -> call IMPORT h.c1           (JS interop; emit-side death)
;;    3 sites -> `end` = RETURNED from vs.core/vs-constantly / vs-comp /
;;               vs-partial                 (crosses the member boundary —
;;                                           RESULT-ABI)
;;    6 sites -> local.set / local.get / else / i32.const (member-internal)
;; CONSEQUENCE: u.C0–C4 are NOT independently retirable. 8 of 31 sites
;; hand the closure to a JS host; they go away with u.f2 / h.c1 (host-call
;; and interop legs), not with this rep. The other 23 are in-module-resolvable
;; and are what this block serves.
;;
;; ── Layout: 'clo ' = 0x636c6f20 (unused by any other typekey in the tree) ──
;; Follows the form-header convention (constructors.wat $form_hdr):
;;   +0   typekey  (i32)  'clo '
;;   +16  capc     (i32)  capture count, 0..4 (the count slot, form convention)
;;   +20  cid      (i32)  the body's interned CID STRING_LEAF offset
;;   +24  caps     (i32 * capc)  captures in WIRE ORDER
;; size = 24 + capc*4, max 40 -> always allocation class 4 (<=64 B).
;;
;; Captures keep the WIRE ORDER and the negative-slot sign convention
;; verbatim, so the block is a faithful image of what the closure binder
;; receives: a capture whose mkcloSources slot is NEGATIVE
;; arrives as the def's self-NAME STRING_LEAF offset, and resolves through the
;; var registry (`vars/vr-get`, vars.wat) at invoke time rather than through
;; a host namespace walk. That mechanism already exists, so the 10
;; negative-slot CIDs need nothing new.
;;
;; ── The three license classes ──
;; PARAM  — u.C<n> takes (cid, cap0..cap{n-1}): argc = capc+1, whereas the
;;          body member's paramc = capc + declared-params. They differ BY
;;          CONSTRUCTION, so a mkclo callee must NEVER be lowered as a direct
;;          `call` — the arity gate (jit_wasm.vs `_arityOk`) would refuse
;;          it, correctly. mkclo is a PARTIAL APPLICATION, not a call: the
;;          ctor allocates, and invocation goes through call_indirect over the
;;          cid->funcidx table. This is why the rep exists at all.
;; RESULT — every u.C result today is a HANDLE: `tvv` tries knc.toVal first,
;;          and toVal has no `typeof v === 'function'` arm (only boolean /
;;          number / bigint / string / object), so a JS closure always falls
;;          through to `uni.handle(v)`. Flipping that rep to a CLO offset is
;;          visible at the 3 `end` sites above, where the closure crosses the
;;          member boundary — the exact __vs-defMeta class (a consumer that
;;          unboxes at a fixed offset reads stale memory). Those 3 members are
;;          named so the link step can gate them explicitly.
;; EFFECT — a host cid miss throws a JS-OBSERVABLE
;;          `Error('vs1 mkclo: no fn for cid ' + sha)`. In-module a miss can
;;          only `unreachable`-trap, so the throw is un-portable in the
;;          __vs-throwErr sense. It is also UNREACHABLE once the table is
;;          TOTAL over the mint set — the table is baked from the very set the
;;          gen collected, so totality is a bake-time assertion, not a runtime
;;          hope. `clo-invoke` traps on an out-of-range cid for exactly this
;;          reason (the u.tr "bare body is total" precedent).
;;
;; Thread-safety (CLAUDE.md): CLO blocks are slab-resident and immutable after
;; construction, so they are visible cross-thread by the page-sync contract
;; with no extra plumbing. Nothing here mutates module-level state. The
;; dispatch chain is synthesized at BAKE time and the dispatch table is the
;; cut's active elem segment (§C5), never written at run time, so there is no
;; init race for workers to lose.
;;
;; ══════════════════════════════════════════════════════════════════════════
;; ██ THE MEMBER CALLING CONVENTION ██
;; ══════════════════════════════════════════════════════════════════════════
;; THIS BLOCK IS THE CONTRACT. Both halves of the closure ABI are
;; written against it and nothing else:
;;   * the INVOKE half, below in this file (clo-invoke0/1/2/3, clo-invoke-n);
;;   * the EMIT half, the emitter's closure-member arm (`--closures-emitter-arm`,
;;     at the collected-mkclo site), which cites this block by name.
;; They are two sides of ONE convention. An arm that emits members the invoke
;; half cannot call — or an invoke half whose convention the arm does not emit
;; — is exactly the silently-wrong-value class the link gating (see HOW IT IS
;; LINKED above) exists to prevent, which is why they change together.
;;
;; ── C1. VALUE ABI — what crosses, in both directions ──────────────────────
;; Every closure ARGUMENT, every CAPTURE and the RESULT is a **slab
;; value-block offset (i32)** — the knc round-trippable vocabulary (nil / bool
;; convention: jit_wasm.vs's host-interop ABI region says "Values cross the
;; wasm boundary as SLAB VALUE-BLOCK OFFSETS (i32)"; the host import
;; converts its operands from offsets and converts the result back to an
;; offset. The invoke
;; half therefore introduces NO marshalling of its own; it moves i32s that are
;; already in the seam's vocabulary.
;;   * NIL is the 0 sentinel. It is a legal argument and a legal result.
;;   * A NEGATIVE i32 is a JS handle (`uni.handle`) and is OUT OF DOMAIN here.
;;     The invoke half never dereferences one; a negative RECEIVER is refused
;;     by the §C7 guard. A negative ARGUMENT is passed through untouched — it
;;     is the member's own domain problem, guarded at the member,
;;     exactly as the map-arm domain guards in the bake are.
;;   * The machine type of every param and result below is w6-mt-host: an i32
;;     that IS a slab offset, never a raw scalar (jit_wasm.vs).
;;
;; ── C2. CAPTURE ACCESS PATH — through the accessors, not raw loads ────────
;; The invoke half and the synthesized dispatch read captures ONLY through the
;; two accessors this module already exports:
;;     clo-capc  (blk)      -> capture count
;;     clo-cap-at(blk, i)   -> capture i, bounds-checked, TRAPS past capc
;; A raw `i32.load @+24+4i` is forbidden even though it is what the accessor
;; compiles to, because the accessor carries the bounds check (clo-cap-at) and a
;; raw load does not: an over-read would return whatever the neighbouring
;; allocation holds — a silently wrong value where the accessor gives a trap.
;;   THE UNWRITTEN HEADER WORDS +4/+8/+12 ARE CORRECT, NOT A GAP. `$clo_new`
;;   writes +0, +16, +20 and nothing else, which under the slab rule "never
;;   zero on reuse; the builder must overwrite every LIVE field" is only sound
;;   if +4/+8/+12 are not live. MEASURED, and they are not: the convention this
;;   rep borrows writes the same two words and no more — `$form_hdr`
;;   (constructors.wat) stores typekey@+0 and count@+16, and the native
;;   form constructor stores the typekey at 0 and the count at 16 then
;;   jumps straight to element 0 at 24. So EVERY form
;;   in the tree already leaves +4/+8/+12 stale, and nothing reads +4 of a
;;   form block.
;;   A CLO block is therefore exactly as initialised as a form; zeroing those
;;   words would be the zero-on-reuse anti-pattern, not a hardening.
;; The negative-slot sign convention rides untouched: a capture minted from
;; a NEGATIVE mkcloSources slot is the enclosing def's self-NAME STRING_LEAF
;; offset and is stored, read and passed VERBATIM (see Layout). Invoke does
;; not resolve it; the member body does, through `vars/vr-get`.
;;
;; ── C3. MEMBER SIGNATURE — captures first, then declared args ─────────────
;;     member(cap0 … cap{capc-1}, arg0 … arg{argc-1}) -> i32
;;     paramc = capc + argc
;; Captures-then-args is FORCED by the two-level binder the emit half flattens,
;; not chosen: mkcloSources[cid].b is `(function(<captures>){ return (<fn of
;; the declared args>); })` (the emitter). The outer level binds
;; captures, the inner binds declared args; flattening the two levels in order
;; yields captures-then-args and nothing else.
;;   MEASURED over the manifest's 29 mkcloSources (the census above
;;   records capc only; the declared-arg column below is what turned up the
;;   variadic exclusion):
;;     capc          : 0→9  1→5  2→5  3→9  4→1          (29, matches the census)
;;     FIXED-arity   : 27 · argc domain {0,1,2}
;;     VARIADIC      : 2                                 (see the exclusion)
;;     pairs (fixed) : 0c0a→1 0c1a→7 0c2a→1 1c1a→2 1c2a→2
;;                     2c0a→3 2c1a→1 3c0a→7 3c1a→2 4c0a→1
;;     max paramc over the fixed 27 = 4 (3c1a and 4c0a both reach it)
;; So the DECLARED-ARITY DOMAIN IS {0, 1, 2} over the 27 fixed-arity mints —
;; a measurement, not a guess, and it is what fixes the three static invoke
;; entries below. The emit half re-derives the range at gen time and REFUSES if
;; a mint has an argc outside it, rather than silently having no entry.
;;
;;   ┌ THE VARIADIC EXCLUSION — 2 of 29, and the fixed-arity convention
;;   │ CANNOT express them. Found by measuring the bodies; a capc-only census
;;   │ would have let this through.
;;   │   cid 7696dfda… capc 1 · body `(function(l0){ return ((function(...l1)
;;   │                 { return l0; })); })`  — literally `(constantly l0)`
;;   │   cid b6f5dfb1… capc 2 · body `(function(l0, l1){ return
;;   │                 ((function(...l2) { return l0.apply(null,
;;   │                 l1.concat(l2)); })); })` — literally `(partial l0 l1)`
;;   │ A `(fn [& args])` has no fixed paramc, so §C3's flattened signature
;;   │ cannot represent it and no `clo-invoke<k>` can call it. The host leg
;;   │ handles these with the memberSigs 'r' convention — "the rest crosses as
;;   │ ONE handle-carried plain JS array" (the emitter) — which
;;   │ is a HANDLE convention and therefore outside §C1's offset vocabulary by
;;   │ construction.
;;   │ CONSEQUENCE: under the fixed-arity convention alone, the emit half
;;   │ MUST refuse to emit a variadic mint as a member and the bake MUST never
;;   │ resolve those cids. Those two are KEPT IMPORT anyway for an INDEPENDENT
;;   │ reason (§C9 / the RESULT-ABI dispositions:
;;   │ capc 1 → u.C1 = vs-constantly, capc 2 → u.C2 = vs-partial), so the
;;   │ exclusion removed nothing that was reachable. §C3-v below is the
;;   │ convention that gives variadic mints a member signature; this box
;;   │ records why the fixed-arity form alone could not, so a variadic mint
;;   │ is never emitted with a wrong arity and called with a wrong arity —
;;   └ silently.
;;
;; ── C3-v. THE VARIADIC MEMBER — the convention for `(fn [f0 … & rest])` ──
;;    mints, which lifts the exclusion above
;;    ──────────────────────────────────────────────────────────────────────────
;;     member(cap0 … cap{capc-1}, fixed0 … fixed{nfixed-1}, rest) -> i32
;;     paramc = capc + nfixed + 1
;; A `(fn [f0 … & rest])` mint is a MEMBER at the flattened signature with the
;; rest param LAST, exactly as jit_wasm.vs frames every `[& rest]` member —
;; FIXED (i32^paramc)->i32 with the rest slot a KERNEL VEC (the packed-rest
;; convention: `vec_create` then `vec_conj_off` per element; jit_wasm.vs
;; "VARIADIC sibling at argc == pc — PACK the trailing arg"). The flatten
;; (the emitter's `_z3eFlattenFactory`) keeps the IRFn's variadic bit so
;; the emitter frames the member that way; manifest.mkcloMembers carries
;; `{variadic: true, nfixed}` and argc -1.
;; THE ARM: a variadic cid has an arm in EVERY chain invoke.d<k> with k >= nfixed
;; (bake.vs `synthesize-chains`): capc × `call clo-cap-at`, nfixed ×
;; `local.get`, `call vec_create`, then per trailing arg `local.get; call
;; vec_conj_off` — pure stack discipline, the vec is built LAST and sits on top
;; where the member's rest param reads it — then `call member`. k < nfixed has
;; no arm (§C4: mismatch traps). nfixed > 2 is refused at the gen (no chain
;; reaches it), never excluded. The measured mint set has 4 variadic
;; cids, all nfixed 0 (7696dfda constantly · b6f5dfb1 partial · 8d295dd5
;; build-single-arity · bd27ec9a build-macro-fn), so each gets arms in d0, d1,
;; d2 and d3 and its u.C leg can resolve in-module. This file's CODE does not
;; know about variadics — the invoke entries are arity-static and the rest
;; packing is the bake's synthesized arm — and the variadic arms are what
;; make the d3 chain non-empty: a fixed-argc-only mint set would give it
;; no arms.
;;
;; ── C4. ARITY DISPATCH — two levels, both static, mismatch TRAPS ──────────
;; Level 1, the CALL SITE's arity k: `clo-invoke<k>` for k ∈ {0,1,2,3}. k=3
;; exists because §C3-v's variadic arms make the d3 chain non-empty, not
;; because a fixed mint has argc 3; the u.W3 applyval leg is what calls it.
;; k is a
;; static property of the call site (the emitter knows how many args the form
;; passes), never of the closure. `clo-invoke-n` is the one runtime-argc entry
;; and exists only for the interpreter (§C10, mechanism 5).
;; Level 2, the CLOSURE's identity: within `clo-invoke<k>` the cid selects the
;; member. Each arm knows ITS OWN capc statically (from mkcloSources) and
;; pushes exactly capc captures + k args, so paramc is satisfied by
;; construction and the arity gate (`_arityOk`) has nothing to refuse.
;; **ARITY MISMATCH IS A TRAP, NOT A COERCION.** A cid whose argc ≠ k simply
;; has no arm in the k-chain, so the chain falls through to `unreachable`.
;; There is no nil-fill, no truncation, no variadic collection. This is the
;; PARAM license (see the license classes above) honoured structurally: mkclo
;; is a partial application, invocation is a separate act, and the two
;; arities differ BY CONSTRUCTION — so the only safe response to a mismatch
;; is the loud wall. "No variadic collection" means no collection as a
;; FALLBACK: a fixed-arity cid never has its arguments packed into a rest
;; arg. A variadic cid collects its trailing args only through its own
;; §C3-v arm in a chain k >= nfixed.
;;
;; ── C5. THE cid→funcidx CHAIN IS A SYNTHESIZED BODY, REACHED THROUGH THE DISPATCH TABLE ──
;; The member a cid selects is a corpus function, so this module cannot call
;; it by name: an import of it would be an upcall out of the kernel into the
;; corpus (vs/docs/import-dag.md). The selection is a cid COMPARE CHAIN with a
;; direct `call` per arm, synthesized at bake time like the name→funcidx
;; arms, and this module reaches the chain through its one funcref TABLE,
;; `$dispatch`, by `call_indirect` — never by an import:
;;     entry 0: invoke.d0(cid, blk)                 -> i32   (type $d0t)
;;     entry 1: invoke.d1(cid, blk, a0)             -> i32   (type $d1t)
;;     entry 2: invoke.d2(cid, blk, a0, a1)         -> i32   (type $d2t)
;;     entry 3: invoke.d3(cid, blk, a0, a1, a2)     -> i32   (type $d3t)
;; The table is this module's declaration; the cut writes it and fills it: the
;; bake (bake.vs `synthesize-chains`) appends invoke.d0–d3 to the dispatch
;; bodies, and `emit-module` writes the cut's one table (four entries, min =
;; max) and its one active elem segment at 0 over the four chains — THE LINK's
;; own shape (boot.wat $lk_tshape), so every link carries the four entries as
;; the template's row 0 and appends its own rows after them. Entry k is
;; invoke.d<k> in every module the chain makes.
;; cid FIRST so the compare chain reads its selector without a call; blk second
;; so each arm can `call clo-cap-at` for its own captures (§C2).
;;   THE SHAPE is the bake's existing arm-emitter shape:
;;       local.get(selector) · i32.const(arm.off) · i32.eq · if
;;       [':trap' -> unreachable] else  <push args> · call(tgt) · return
;;   i.e. a compare chain keyed off an INTERNED STRING OFFSET with a direct call
;;   per arm and an `unreachable` trap arm, with cid in the role of `arm.off`
;;   and the cid param in the role of the selector. The only shape
;;   difference is that some pushed operands are `call clo-cap-at` rather than
;;   `local.get`. The chain opens with THE LINK's row prologue ($lk_rowpro):
;;   a cid below 65536 is a link's funcref-table row R, applied through entry
;;   4R + k — so a template whose table the cut wrote routes rows as a linked
;;   one does. The cut mints no row (its cids are interned leaves).
;;   A MEMBER VALUE applied by its name (`clo-value-invoke3`: program-runtime's
;;   `get` / `nth` fallbacks into vs.core) is the same chain entered with no
;;   block (blk 0): its arm is a value arm (bake.vs `kernel-value-names`),
;;   which reads no capture.
;;
;; ── C6. TOTALITY IS A BAKE-TIME ASSERTION, NOT A RUNTIME HOPE ─────────────
;; The chain is built from the very mint set the gen collected, so every cid
;; that can reach it has an arm. A cid outside the set hits `unreachable`.
;; Two assertions make that real rather than hoped-for, and BOTH must hold:
;;   (a) GEN side — every minted CID is fixed-arity with argc in {0,1,2} and
;;       resolves to an emitted member with paramc == capc + argc, or the gen
;;       throws (the arm's totality block). A variadic mint is a REFUSAL, never
;;       a skip: skipping it silently would leave its u.C site resolving to a
;;       ctor whose block no chain can call.
;;   (b) BAKE side — every cid in manifest.mkcloMembers names a member this
;;       pair actually exports, or the bake refuses (bake.vs `plan-closures`,
;;       "THE BAKE-TIME TOTALITY ASSERTION").
;; This pair is what makes it safe to resolve u.C legs in-module at all. A
;; partial chain is precisely what makes the EFFECT-ABI reachable, so a
;; partial chain must be impossible to bake, not merely unlikely.
;;
;; ── C7. RECEIVER GUARD — non-CLO receivers TRAP, never return 0 ───────────
;; `clo-invoke<k>` tests `clo-is` before anything else. blk ≤ 0 (nil sentinel,
;; or a negative JS handle) and any positive block whose +0 typekey is not
;; 'clo ' both TRAP. Returning 0 (nil) for a bad receiver would be the exact
;; silently-wrong-value trade this ABI refuses. The host leg's analogue
;; is a JS-observable `Error('vs1 mkclo: no fn for cid ' + sha)`; in-module the
;; only faithful image of a throw is `unreachable`, which is the EFFECT license
;; applied to the receiver as well as to the cid.
;;
;; ── C8. RE-ENTRANCY AND THREAD SAFETY — by construction, not by lock ──────
;; A member body may itself mint a closure and invoke it (the irReentry path).
;; The invoke half holds NO state across a call: no global is written (the one
;; global, $TK_CLO, is immutable), no scratch page is reserved, no module-level
;; counter is touched. Everything lives on the wasm operand stack and in the
;; CLO block, which is immutable after construction (see Thread-safety
;; above). So recursion, mutual recursion and cross-thread concurrent
;; invocation of the SAME closure are all safe with no extra plumbing: the
;; same way the rest of the slab vocabulary is: slab-resident + immutable.
;;
;; ── C9. WHAT THIS CONTRACT DOES **NOT** LICENSE ───────────────────────────
;; Stated because the boundary is easier to erode by omission than by argument:
;;   * It does NOT ground the RESULT-ABI three. `vs.core/vs-constantly` /
;;     `vs-comp` / `vs-partial` return a closure ACROSS the module boundary to
;;     the boot wrapper's `dec`, which knows four typekeys (list/vec/map/set)
;;     and not 'clo '. Invoke changes nothing there: they stay KEPT IMPORT
;;     until `dec` learns `clo-is`. An in-module
;;     u.C1/u.C2 would hand `(constantly 42)` back to JS as a bare
;;     integer. §C1's in-module offset vocabulary stops AT that boundary.
;;   * It does NOT license lowering a mkclo callee to a direct `call`. mkclo
;;     stays a ctor; invocation stays a separate act through this half.
;;   * It does NOT itself remove u.C0–C4. That is the bake's
;;     `--closures-clo-remove` flag.
;;   * OPEN — the SECOND-ORDER leak question.
;;     The census classifies each u.C site by its IMMEDIATE consumer,
;;     and 12 of the 31 pass the closure to `vs.core/vs-lazy-seq` as a PARAM.
;;     That makes those sites safe at first order. It does NOT establish that a
;;     lazy-seq HOLDING a CLO can never itself be returned across the module
;;     boundary to `dec` — that is a dataflow question over lazy-seq's own
;;     consumers, which no census has answered. Stated as an open
;;     question with its exact shape rather than assumed safe.
;;     closures-apply.wat §C11.3 shows the concrete failure it would cause:
;;     a CLO reaching `runtime_apply` is a silent miscall.
;;
;; ── C10. THE FIVE MECHANISMS fn-position eval needs, and where each lives ──
;;
;;   1. this module in the bake's LINK SET — bake.vs links closures.wat over
;;      a member map (`plan-closures`, :closures-link). The bake's WAT contract is
;;      global-free, so the one global here ($TK_CLO) is const-inlined at
;;      bake time (bake.vs: "closures.wat's globals, each an immutable i32
;;      constant, as the bytes of its init expression").
;;
;;   2. the mkclo bodies as funcidx-addressable MEMBERS — the emitter's
;;      `--closures-emitter-arm` body: two-pass-to-fixed-
;;      point collection, the flattened §C3 signature,
;;      and manifest.mkcloMembers as the cid→member-name map the bake resolves.
;;
;;   3. the cid→funcidx SYNTHESIZED DISPATCH BODY — the shape is §C5; bake.vs
;;      `synthesize-chains` builds invoke.d0–d3 from the closure plan, one
;;      arm per minted cid, and the cut's dispatch table holds them (entry k
;;      is invoke.d<k>). A chain is only synthesized from a total plan,
;;      so linking never produces an empty or partial dispatch (§C6).
;;
;;   4. an APPLY/INVOKE export — clo-invoke0/1/2/3 + clo-invoke-n below,
;;      each a `call_indirect` through the dispatch table.
;;
;;   5. an interpreter arm that applies a CLO in fn position — interpreter.wat
;;      imports `closures/clo-is` and `closures/clo-invoke-n` and routes a
;;      CLO-valued head through clo-invoke-n. An interpreted closure (a
;;      fn whose body is a slab FORM to be walked rather than a funcidx to
;;      be called) is a DIFFERENT rep with its own cid space and an eval-time
;;      environment, which this contract does not cover; what this module
;;      supplies the interpreter is the runtime-argc entry point.
;;
;; ── C11. THE APPLY EXTENSION LIVES IN `closures-apply.wat` ────────────────────
;; §C11 extends this contract with the collection-spread invoke (`clo-apply`)
;; and the cross-ABI discriminant (`clo-fn-kind`), and it is a SEPARATE FILE
;; for a measured reason rather than a stylistic one: this module is LINKED
;; INTO THE BAKE (`u.C3->clo3`, `u.C4->clo4`), and the bake links a
;; module's function set WHOLESALE. So any code added HERE grows the shipped
;; artifact — measured as 613,359 B -> 613,566 B for the two §C11
;; functions — and changes the committed artifact. Comments are free:
;; the parser strips them and the bake output is unchanged.
;;
;; Read `closures-apply.wat` for §C11.1-C11.4 — including C11.3's collision
;; finding: `runtime_apply` unboxes table_index@+16 / env_off@+20 with no CID
;; check (runtime.vs `runtime_apply`), and a CLO block's capc@+16 / cid@+20
;; sit at exactly those offsets, so a CLO reaching `runtime_apply` is a
;; silent miscall into clofns[capc]. That is §C9's second-order leak
;; question with a concrete failure attached.
;;
;; ══════════════════════════════════════════════════════════════════════════

(def module-form
  '(wasm/module
     (wasm/import env/memory :memory 256 32768 :shared)
     (wasm/import kernel/alloc_block [:i32])
     (wasm/import kernel/size_to_class [:i32])
     ;; L04 MF1 round 2b/3: a CAPTURED value is the closure's data (the ruling's binding sites include closure capture): cap_store
     ;; holds the region of a captured value that lies in an adopted page — ONE COUNT per capture (eve_region_bind: nothing dedupes
     ;; by region, so a let local and a capture of the same value are two holds, the round-2b audit's B1), released by the unit's
     ;; end for a closure that dies with its unit; a closure that is STORED (an atom, a var, a def, a collection one of those
     ;; holds) is held by the retire ledger, which descends into the closure's capture slots (retire.vs rt_lg_clo) until the
     ;; swap that replaces the stored version (the audit's B2)
     (wasm/import kernel/eve_region_bind [:i32])
     ;; THE CAPTURES' CUSTODY (model-migration U2.1 cut-red K0, 2026-10-30): the store rule (tally.vs tally_store) and a plain hold
     (wasm/import kernel/tally_store [:i32 :i32 :i32])
     (wasm/import kernel/tally_hold [:i32])
     ;; §C5: the bake-synthesized cid compare chains, one per static arity, are this
     ;; module's dispatch table: entry k is invoke.d<k>, of type $d<k>t. The kernel
     ;; allocator is the ONLY import; nothing here names a corpus function — the cut
     ;; writes the table (min = max = 4) and fills it with the four chains
     ;; (bake.vs emit-module), and every link keeps them as its row 0.
     (wasm/type d0t [:i32 :i32] :- :i32)
     (wasm/type d1t [:i32 :i32 :i32] :- :i32)
     (wasm/type d2t [:i32 :i32 :i32 :i32] :- :i32)
     ;; d3: the argc-3 chain. Not a speculative range —
     ;; §C3-v gives every variadic cid an arm in every chain k >= nfixed, and the
     ;; measured mint set is 4 variadic cids at nfixed 0, so d3 carries 4 arms
     ;; (§C6's partial-chain refusal is what keeps an armless chain out).
     (wasm/type d3t [:i32 :i32 :i32 :i32 :i32] :- :i32)
     (wasm/table dispatch 4 :funcref)
     (wasm/global TK_CLO 1668050720)   ;; 'clo '
     ;; ── allocation, verbatim constructors.wat $alloc_sized (class 4 for size<=64) ──
     (wasm/defn- alloc_sized [size]
       (wasm/let [cls 0 blk 0]
         (wasm/if (wasm/<=u size 64)
           (wasm/set! cls 4)
           (wasm/do
             (wasm/set! cls (kernel/size_to_class size))
             (wasm/when (wasm/< cls 0) (wasm/unreachable))))
         (wasm/set! blk (kernel/alloc_block cls))
         (wasm/when (wasm/< blk 0) (wasm/unreachable))
         blk))
     ;; ── the shared ctor spine: header + cid, capc captures stored by the arms ──
     ;; the one writer of a chain-visible cid — THE LINK's mint rule reads it as slot `clo-new` (vs/docs/abi.md); a name
     ;; block's cid, which no chain sees, is written by clo_name (the module's end)
     (wasm/defn clo_new {:export "clo-new"} [cid capc]
       (wasm/let [blk 0]
         (wasm/set! blk (alloc_sized (wasm/+ 24 (wasm/shl capc 2))))
         (wasm/i32-store blk (wasm/global-get TK_CLO))
         (wasm/i32-store (wasm/+ blk 16) capc)
         (wasm/i32-store (wasm/+ blk 20) cid)
         blk))
     (wasm/defn- cap_store {:return :none} [blk i v]
       (wasm/i32-store (wasm/+ blk (wasm/+ 24 (wasm/shl i 2))) v)
       (wasm/drop (kernel/eve_region_bind v)))
     ;; THE CAPTURES' CUSTODY (model-migration U2.1 cut-red K0, 2026-10-30): once EVERY capture slot is written (the
     ;; publish below walks all capc slots — tally.vs tl_edges' closure arm, captures @+24 — so it must not run while a
     ;; later slot still holds the block's stale bytes, rule 12), the closure takes custody of what it captured, by the
     ;; store rule: a block an open log noted is published under that log (tally_store's K6 arm: count 2 then the log's
     ;; 1), its publish holding each capture once; a block no log noted gets nothing from tally_store (0), so each capture
     ;; is held by the U4 rule's never-given-back hold, as any store into an uncounted, unlogged container is.
     ;; MEASURED before (repro-gen2.sh K0: `prog-h-lzhof`'s thunk, u.C4 -> clo4, captured its source seq x by a plain
     ;; store; between clo_new and lazy-seq*'s r.ss store x was uncounted, the loop carry's drop freed it, and its 36-B
     ;; address came back as an LZSQ carrier realizing itself — rc 134 `call stack exhausted` on builders 132207fd and
     ;; 9d47a98e; the transpiler's eager-op probe B read rc 0, attributing it, static skeptic wf_86c22cdb-337)
     (wasm/defn- clo_custody {:return :none} [b n]
       (wasm/let [i 0]
         (wasm/when (wasm/zero? (kernel/tally_store b 0 0))
           (wasm/block d
             (wasm/loop l
               (wasm/br-if d (wasm/>=u i n))
               (wasm/drop (kernel/tally_hold (wasm/i32-load (wasm/+ b (wasm/+ 24 (wasm/shl i 2))))))
               (wasm/set! i (wasm/+ i 1))
               (wasm/br l))))))
     ;; ── clo0..clo4 — signature-compatible with u.C0..u.C4 ────────────────
     ;; (i32)->i32 ... (i32 i32 i32 i32 i32)->i32, so the bake can resolve
     ;; u.C0–C4 to them directly, with no rewrite of
     ;; the call sites' operand order (cid first, captures in wire order).
     (wasm/defn clo0 [cid]
       (clo_new cid 0))
     (wasm/defn clo1 [cid a]
       (wasm/let [b 0]
         (wasm/set! b (clo_new cid 1))
         (cap_store b 0 a)
         (clo_custody b 1)
         b))
     (wasm/defn clo2 [cid a c]
       (wasm/let [b 0]
         (wasm/set! b (clo_new cid 2))
         (cap_store b 0 a)
         (cap_store b 1 c)
         (clo_custody b 2)
         b))
     (wasm/defn clo3 [cid a c d]
       (wasm/let [b 0]
         (wasm/set! b (clo_new cid 3))
         (cap_store b 0 a)
         (cap_store b 1 c)
         (cap_store b 2 d)
         (clo_custody b 3)
         b))
     (wasm/defn clo4 [cid a c d e]
       (wasm/let [b 0]
         (wasm/set! b (clo_new cid 4))
         (cap_store b 0 a)
         (cap_store b 1 c)
         (cap_store b 2 d)
         (cap_store b 3 e)
         (clo_custody b 4)
         b))
     ;; ── accessors: what a member consuming a closure PARAM reads ───────────
     ;; `clo-is` is the discriminant the PARAM-ABI consumers (vs-lazy-seq and the
     ;; 3 boundary-returning members) test to tell a CLO block from a handle /
     ;; other slab block. Offset +0 typekey identity, no byte compare.
     (wasm/defn clo_is {:export "clo-is"} [blk]
       (wasm/when (wasm/<= blk 0) (wasm/return 0))
       (wasm/= (wasm/i32-load blk) (wasm/global-get TK_CLO)))
     (wasm/defn clo_cid {:export "clo-cid"} [blk]
       (wasm/i32-load (wasm/+ blk 20)))
     (wasm/defn clo_capc {:export "clo-capc"} [blk]
       (wasm/i32-load (wasm/+ blk 16)))
     (wasm/defn clo_cap_at {:export "clo-cap-at"} [blk i]
       (wasm/when (wasm/>=u i (wasm/i32-load (wasm/+ blk 16)))
         (wasm/unreachable))   ;; out-of-range capture read
       (wasm/i32-load (wasm/+ blk (wasm/+ 24 (wasm/shl i 2)))))
     ;; ── THE INVOKE HALF (§C4, §C7) ─────────────────────────────────────────
     ;; FOUR STATIC-arity entries, one per arity a chain can serve — the measured
     ;; domain {0,1,2,3}: {0,1,2} is §C3's fixed-argc mint set, and 3 is §C3-v's
     ;; (a variadic cid arms every chain k >= nfixed, so d3 carries the four
     ;; nfixed-0 mints). Not a guessed range: d3 exists because §C6's totality
     ;; assertion sees arms in it. Each is the same
     ;; three steps and nothing else:
     ;;   1. §C7 receiver guard: `clo-is` or TRAP. Never return 0 for a bad
     ;;      receiver — a nil result for "that was not a closure" is the
     ;;      silently-wrong-value trade this ABI refuses.
     ;;   2. read the cid through the accessor (§C2).
     ;;   3. apply the bake-synthesized chain for THIS arity (§C5) — dispatch
     ;;      table entry k, by `call_indirect` — passing (cid, blk, args…). The
     ;;      chain — not this file — pushes the captures, because only it knows
     ;;      each cid's capc statically.
     ;; Deliberately NOT here: any capc test. Capture COUNT is the arm's business
     ;; (§C4 level 2); a capc check here would be a second, weaker copy of the
     ;; arm's own structural guarantee and would drift from it.
     ;; THE ROW FIRST (EM1 EVM-7): a cid below 65536 is a link's funcref-table row R (§C5's row prologue, $lk_rowpro), and
     ;; the chain applies it through entry 4R + k only AFTER its named arms — a `leafeq` call each (a string compare), none
     ;; of which a row can ever match (leafeq answers 0 for an offset below 65536). So a row goes to its entry here, the
     ;; prologue's own call, and the chain serves the named cids alone. MEASURED before (a protocol impl, a capture-free
     ;; closure called through apply-value-2 in a program with four named fn values: invoke/d2 tested four leafeq arms first).
     ;; The cid is read at each use, never through a local: THE LINK's core walk (boot.vs $lk_ai, §5.9's mint rule) trusts
     ;; a chain's cid only as `clo-cid`'s result, a constant or a forwarded param, and a local is none of them — MEASURED, the
     ;; local `c` turned the mint rule off in the core's walk (`E 852 32864 1 0`: every chain arm and the compiler behind
     ;; them kept, the land stage refusing the core). clo_cid is one load.
     ;; THE LOADED READER'S FN VALUE BY NAME (the macro lane, 2026-11-17): a block of ONE capture that IS its own cid — the name
     ;; leaf, program-runtime's `prog:lookup-value/L` mint, which no lifted closure can be (a closure's cid leaf is never a
     ;; value its body captures) — is a core name read as a value by a LOADED record. The chain's arms carry the image's
     ;; meaning of a name (a pair link's value arms: the compiler's `conj`, `concat`), so the block is not applied as its
     ;; name: it goes to THE CHAIN'S SERVICE ARM — cid 0, the NAME in the block parameter — which a `:redef` pair link writes
     ;; at the tail's head (boot.vs $lk_clofill): `DIRECT/redef-<k>(a…, name)`, the loaded record's own by-name call (the
     ;; Var route, then THE LINK's order for a program's call, fn-fi). 0 is a constant (the mint rule's first kind) and no
     ;; arm's key: no leaf is below 65536. Only an image whose link wrote the members mints such a block (the read is
     ;; reached through the member's fn-fi alone), so the arm is there whenever the block is. MEASURED before (dev image
     ;; a0888723, a defmacro's body in THE SESSION): `(let [f conj] (f (list 1) 2))` trapped in `accconj` (accconj <-
     ;; invoke/d2 <- clo-invoke2 <- apply-value-2) and `` `(foo ~@[2 3]) `` — `(seq (apply concat (list …)))` — spun.
     (wasm/defn clo_invoke0 {:export "clo-invoke0"} [blk]
       (wasm/when (wasm/zero? (clo_is blk)) (wasm/unreachable))
       (wasm/when (wasm/<u (clo_cid blk) 65536)
         (wasm/return (wasm/call-indirect dispatch d0t (wasm/shl (clo_cid blk) 2) (clo_cid blk) blk)))
       (wasm/when (wasm/= (clo_capc blk) 1)
         (wasm/when (wasm/= (clo_cap_at blk 0) (clo_cid blk))
           (wasm/return (wasm/call-indirect dispatch d0t 0 0 (clo_cid blk)))))
       (wasm/call-indirect dispatch d0t 0 (clo_cid blk) blk))
     (wasm/defn clo_invoke1 {:export "clo-invoke1"} [blk a0]
       (wasm/when (wasm/zero? (clo_is blk)) (wasm/unreachable))
       (wasm/when (wasm/<u (clo_cid blk) 65536)
         (wasm/return (wasm/call-indirect dispatch d1t (wasm/bit-or (wasm/shl (clo_cid blk) 2) 1) (clo_cid blk) blk a0)))
       (wasm/when (wasm/= (clo_capc blk) 1)
         (wasm/when (wasm/= (clo_cap_at blk 0) (clo_cid blk))
           (wasm/return (wasm/call-indirect dispatch d1t 1 0 (clo_cid blk) a0))))
       (wasm/call-indirect dispatch d1t 1 (clo_cid blk) blk a0))
     (wasm/defn clo_invoke2 {:export "clo-invoke2"} [blk a0 a1]
       (wasm/when (wasm/zero? (clo_is blk)) (wasm/unreachable))
       (wasm/when (wasm/<u (clo_cid blk) 65536)
         (wasm/return (wasm/call-indirect dispatch d2t (wasm/bit-or (wasm/shl (clo_cid blk) 2) 2) (clo_cid blk) blk a0 a1)))
       (wasm/when (wasm/= (clo_capc blk) 1)
         (wasm/when (wasm/= (clo_cap_at blk 0) (clo_cid blk))
           (wasm/return (wasm/call-indirect dispatch d2t 2 0 (clo_cid blk) a0 a1))))
       (wasm/call-indirect dispatch d2t 2 (clo_cid blk) blk a0 a1))
     (wasm/defn clo_invoke3 {:export "clo-invoke3"} [blk a0 a1 a2]
       (wasm/when (wasm/zero? (clo_is blk)) (wasm/unreachable))
       (wasm/when (wasm/<u (clo_cid blk) 65536)
         (wasm/return (wasm/call-indirect dispatch d3t (wasm/bit-or (wasm/shl (clo_cid blk) 2) 3) (clo_cid blk) blk a0 a1 a2)))
       (wasm/when (wasm/= (clo_capc blk) 1)
         (wasm/when (wasm/= (clo_cap_at blk 0) (clo_cid blk))
           (wasm/return (wasm/call-indirect dispatch d3t 3 0 (clo_cid blk) a0 a1 a2))))
       (wasm/call-indirect dispatch d3t 3 (clo_cid blk) blk a0 a1 a2))
     ;; ── a MEMBER VALUE applied by its name, at arity 3 (§C5) ───────────────
     ;; program-runtime's fallbacks into vs.core (`get` with a not-found,
     ;; `coll-nth-total`): the cid is the member's interned name (a `bake.*`
     ;; constant) and its arm in the d3 chain is a value arm (bake.vs
     ;; `kernel-value-names`), which reads no capture — so no CLO block is built
     ;; for the call and blk is 0. THE LINK's walk sees the name reach the
     ;; chain's cid through this entry's first parameter, as a mint's (§5.9).
     (wasm/defn clo-value-invoke3 [cid a0 a1 a2]
       (wasm/call-indirect dispatch d3t 3 cid 0 a0 a1 a2))
     ;; ── the runtime-argc entry (§C10 mechanism 5's target) ─────────────────
     ;; The static three are what the EMITTER targets: a compiled call site knows
     ;; its own argument count. An INTERPRETER does not — interpreter.wat walks a form and
     ;; learns argc only at eval time — so it needs one entry that takes argc as a
     ;; value. This is that entry, and it is a pure re-dispatch: no new mechanism,
     ;; no second convention, every path lands in one of the three above.
     ;; An argc outside the measured domain {0,1,2,3} TRAPS rather than truncating
     ;; (§C4). Excess argument slots are IGNORED by the arm they reach; a call
     ;; whose argc exceeds a FIXED cid's argc has no arm in that chain and trips
     ;; the chain's `unreachable` tail — it is never truncated to fit, and it is
     ;; never folded into a rest-arg for a fixed member. A VARIADIC cid does
     ;; collect the trailing args, but only through §C3-v's arm in the chain it
     ;; actually declared (k >= nfixed), never as a fallback for a mismatch.
     ;; The interpreter's fn-position arm (interpreter.wat) is this entry's
     ;; caller (§C10 mechanism 5).
     (wasm/defn clo-invoke-n [blk argc a0 a1 a2]
       (wasm/when (wasm/zero? argc)
         (wasm/return (clo_invoke0 blk)))
       (wasm/when (wasm/= argc 1)
         (wasm/return (clo_invoke1 blk a0)))
       (wasm/when (wasm/= argc 2)
         (wasm/return (clo_invoke2 blk a0 a1)))
       (wasm/when (wasm/= argc 3)
         (wasm/return (clo_invoke3 blk a0 a1 a2)))
       (wasm/unreachable))
     ;; ── THE NAME BLOCK (the macro lane, 2026-11-17) ── appended after every function the module had, so no index moves.
     ;; program-runtime's $ld_value reads a core fn as a VALUE in loaded code as a block whose one capture IS its cid, the
     ;; name; clo_invoke0..3 (and clo-invoke-n through them) send such a block to the chain's SERVICE ARM with cid 0 before
     ;; any chain sees its cid, so a name block's cid is no chain key. It is minted here, not by clo_new: THE LINK's mint
     ;; rule (boot.vs §5.9) needs every cid clo_new writes to be a constant, a relocated leaf, a forwarded param or
     ;; clo-cid's result, and $ld_spread hands $ld_value a computed name (the S of a `S &N` spread site). MEASURED before:
     ;; the landing's core walk took the coarse fallback, E 1482 32040 33554433 0 (reason 2: the mint's cid unknown), and
     ;; byform-land refused; with $ld_spread's call stubbed it read E 6668 259722 0 0. Same layout and custody as
     ;; (clo1 name name): $ld_value's memo test reads it unchanged.
     (wasm/defn clo_name {:export "clo-name"} [name]
       (wasm/let [b 0]
         (wasm/set! b (alloc_sized 28))
         (wasm/i32-store b (wasm/global-get TK_CLO))
         (wasm/i32-store (wasm/+ b 16) 1)
         (wasm/i32-store (wasm/+ b 20) name)
         (cap_store b 0 name)
         (clo_custody b 1)
         b)))
