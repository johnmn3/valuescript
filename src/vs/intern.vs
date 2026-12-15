;; intern.vs — the ValueScript symbol intern table (IN-2..IN-10).
;;
;; This is the language's symbol table. It is NOT the kernel's IR STRING
;; table — see "TWO TABLES" below, which has bitten readers before.
;;
;; Bidirectional mapping: string <-> int32 id. Core symbols
;; (0x0001-0x00FF) have fixed ids; user symbols are assigned from 0x0100.
;;
;; The bake reads this file's core-band rows into the template's core-name
;; roster; `scripts/check-intern-table` checks the row shape on every commit.
;;
;; ─── TWO TABLES, DO NOT CONFLATE ───────────────────────────────────
;;
;; * THIS file = the SYMBOL intern table. Core band 0x0001-0x00FF, user
;;   band from 0x0100. Entry points `vs-intern` / `vs-unintern`.
;; * `ir.vs`'s `vs-intern-string` / `vs-lookup-string` = the IR STRING
;;   literal table, a DIFFERENT table whose ids start at 0x10000
;;   specifically to avoid colliding with this one.
;;   The two are only related by that disjointness.
;;
;; ─── CONSTRAINT 1: THE SCRAPE SHAPE IS LOAD-BEARING ────────────────
;;
;; The bake (`core-band-names` in src/vs/toolchain/bake.vs) derives the
;; core name set by reading THIS FILE'S TEXT for the literal row shape
;;
;;     ["<name>"   0xNNNN]
;;
;; and keeping every row whose id lies in the core band. (That
;; placeholder deliberately has no hex digits: a doc example that
;; matches the shape gets SCRAPED as an extra name. The scan covers
;; comments too — the header is inside the scraped text, so prose is
;; data here.)
;; It keeps the NAMES only; the id serves only to pick the band. Reformat
;; a row so the name, the `0x` id and the closing `]` no longer form one
;; `["…" 0x…]` run and the scrape silently returns a SHORTER list, with
;; no error. Two invariants follow:
;;   1. Every row keeps the one-line `["name" 0xNNNN]` shape.
;;   2. Row ORDER is the scrape's order. Keep it.
;; `scripts/check-intern-table` fails when the rows, or the runtime-leaf
;; rows (0x1F-0x3F, 0x65-0x7F), come back empty, so a broken shape is caught.
;;
;; ─── CONSTRAINT 2: THE ID NUMBERING IS A WIRE CONTRACT ─────────────
;;
;; The ids are baked into committed artifacts and read by the slab
;; rev-mirror. They are NOT reassignable: changing one silently
;; invalidates every baked artifact that already carries it. Bands:
;;   0x0001-0x00FF  core (fixed, this table)
;;   0x0100+        user (assigned incrementally at runtime)
;;   0x10000+       the IR STRING table (a different table, above)
;;
;; ─── THE TABLE IS NOT A SET. DO NOT "CLEAN IT UP". ─────────────────
;;
;; 252 rows produce a 248-entry forward map and a 252-entry reverse map,
;; because both maps are LAST-WRITE-WINS over SOURCE ORDER and the table
;; repeats keys. Measured, and preserved deliberately:
;;
;;   FOUR REPEATED NAMES — forward takes the LAST id, while reverse keeps
;;   BOTH ids pointing at the name:
;;     "zero?"  0x005C then 0x00FB  -> forward 0x00FB
;;     "nil?"   0x005D then 0x00B0  -> forward 0x00B0
;;     "pos?"   0x005E then 0x00F9  -> forward 0x00F9
;;     "neg?"   0x005F then 0x00FA  -> forward 0x00FA
;;   Dropping the earlier row would delete `0x005C -> "zero?"` from the
;;   reverse map and make `vs-unintern` on the older id return nil.
;;
;;   NO REPEATED ID. 0x0039 was once assigned TWICE, to two different
;;   names (the vs-ns bake defect):
;;     "make-ns-node"      0x0039
;;     "jit-lookup-string" 0x0039
;;   so `vs-intern("make-ns-node")` answered 0x0039 while `vs-unintern(0x0039)`
;;   answered "jit-lookup-string" — and the emitter names a callee by
;;   uninterning its IRSymRef's id (jit_wasm.vs callee-off through
;;   symref-name, whose tail rewrite then maps jit-lookup-string onto
;;   `vs.ir/vs-lookup-string`; the JS leg did the same in jit.vs's
;;   _tryEmitIntrinsic / emit-sym-ref, through jit-core-name). So every
;;   `(make-ns-node ctx)` in analyzer.vs compiled as a STRING-TABLE LOOKUP:
;;   `$.lookupString(ctx)` on the JS leg (measured in the .vscache analyzer
;;   seed's vs_ns body) and a `vs.ir/vs-lookup-string` u.f1 operand in the
;;   baked pair (measured by disassembly, func 331 of af4867ecf's pair).
;;   The jit-lookup-string row was the interloper — it took an id
;;   make-ns-node already held — and it now holds 0x003C, the first free id
;;   of the 0x3C-0x3F gap above its jit-* siblings (0x003A, 0x003B). The
;;   move is a deliberate constraint-2 wire break: the artifacts that
;;   carried the old id re-bake with it (the .vscache seeds that compiled a
;;   `make-ns-node` or `jit-lookup-string` call, and the vs1 pair).
;;   `scripts/check-intern-table` fails on any repeated id. The reverse map
;;   is 252 entries and bijective on every id.
;;
;; Both maps are therefore derived by an explicit serial `loop`/`recur`
;; replay of the rows, NOT by `reduce`. That is deliberate (the runtime's
;; thread rule): the auto-par-fuse rewriter recognises reducer shapes and
;; chunks them across workers, and a chunked replay loses last-write-wins
;; ordering. Today a bare `reduce` with no `^{:combiner}` is ineligible
;; (the rewriter requires that metadata and a preceding `par` group) —
;; but a wire-contract table must not depend on a rewriter continuing
;; not to recognise a shape. `loop`/`recur` is unambiguously serial. Do
;; not "simplify" it back.
;;
;; ─── WHAT THE JS TWIN HAD THAT THIS FILE DOES NOT ──────────────────
;;
;;Three units of the deleted JS twin (intern.js) do not port: they
;; existed ONLY to work around JS-heap/slab impedance that a
;;slab-resident atom does not have.
;;   IN-5  per-worker read caches (_fwdCache/_revCache/_ensureCache) —
;;         per-thread JS-heap state, which the runtime's thread rule forbids for
;;         cross-thread data. The slab atom IS the shared cache.
;;   IN-8  the rev-mirror seam (registerInternRevMirror /
;;         internRevSnapshot) — it existed to copy the JS-Map reverse
;;         table ONTO the slab so the native `runtime_unintern` reader
;;         could see it. Here the reverse map is slab-resident from
;;         birth, so there is nothing to mirror and no circular import
;;         to dodge.
;;   IN-10 setGlobalAtom — its stated purpose was "swap for a
;;         slab-backed atom via setGlobalAtom()". The atom below IS
;;         slab-backed, so the seam has no job.
;; `registerJitCacheInvalidator` likewise dissolves: it was a JS-side
;; setter that dodged the jit.js -> intern.js circular import.

(ns vs.intern {:vs/lang true})

;; ── IN-3: the fixed core-id table, AS DATA ──────────────────────────
;;
;; `[name id]` rows in SOURCE ORDER. Order is load-bearing (see "NOT A
;; SET" above) and is also the scrape's order (constraint 1).
;;
;; Generated mechanically from the JS twin's `coreId(...)` calls so the
;; id space is identical by construction; the per-row commentary comes
;; from that file and records WHY each runtime-leaf id (0x1F-0x3F,
;; 0x65-0x7F) exists (band exhaustion, the CORE_VARS lesson, which arms
;; are fenced). That commentary is the reason this table is not
;; re-derivable from first principles.

(def core-table
  [["def"                       0x0001]
   ["defn"                      0x0002]
   ["fn"                        0x0003]
   ["let"                       0x0004]
   ["if"                        0x0005]
   ["do"                        0x0006]
   ["loop"                      0x0007]
   ["recur"                     0x0008]
   ["quote"                     0x0009]
   ["throw"                     0x000A]
   ["try"                       0x000B]
   ["catch"                     0x000C]
   ["finally"                   0x000D]
   ["new"                       0x000E]
   ["set!"                      0x000F]
   ["ns"                        0x0010]
   ["require"                   0x0011]
   ["import"                    0x0012]
   ["var"                       0x0013]
   ["defmacro"                  0x0014]
   ["defonce"                   0x0015]
   ["letfn"                     0x0016]
   ["case"                      0x0017]
   ["deftype"                   0x0018]
   ["defrecord"                 0x0019]
   ["defprotocol"               0x001A]
   ["extend-type"               0x001B]
   ["extend-protocol"           0x001C]
   ["js*"                       0x001D]
   ["js-await"                  0x001E]

   ;; Array/list READ leaves — the SCALAR-READ cluster grounded over a slab FORM operand
   ;; (extending js-length 0x7d). Over a slab FORM block these reduce to the SAME two
   ;; lowerings the form arms already emit:
   ;;   • COUNT  (polymorphic-count / scope-form-count) → formCount = i32.load[f+16] (raw i32), exactly
   ;;     like js-length — polymorphic-count maps to form-count and scope-form-count to
   ;;     _scopePCount (both = formCount over a slab form).
   ;;   • NTH    (polymorphic-nth / js-nth) → formNth = i32.load[f+24+i*4] (slab offset) —
   ;;     polymorphic-nth / js-nth map to form-nth (= formNth over a slab form).
   ;; Folded into jit_wasm.vs's existing formCount / formNth arms, gated on slabFormsActive
   ;; AND a host-call/uni frame; INERT when off (the gate fails → falls through to the
   ;; polymorphic form-count/form-nth bridge, byte-identical). Core ids so call-core-name
   ;; resolves the name (else the arm can't match AND the result-type arm disagrees). The
   ;; bridge COEXISTS (polymorphic: it serves node-arrays / the JS-emit leg / non-arm frames)
   ;; until the node-array migration, as it does for isList/formCount. The "free band"
   ;; 0x65-0x7F is full, so these sit in the unused 0x1F-0x3F gap (still core: isCoreId is
   ;; id>0 && id<0x100; no special-form gating below 0x20).
   ;;   • NOT registered: polymorphic-aget. It is polymorphic — (polymorphic-aget form i) is numeric-index-
   ;;     over-a-form (= formNth) BUT (polymorphic-aget (.-refers ctx) sym-name) / (polymorphic-aget spec
   ;;     "name") is string-key-over-a-plain-object (= o[k], NOT formNth, operand not even a
   ;;     slab block). The native arm can't tell them apart statically (both argc-2 calls),
   ;;     and the string-key index would mis-emit via w5-emit-idx. Deferred to the object-model
   ;;     migration (→ hm_get_off), staying on the polymorphic polymorphic-aget bridge.
   ["polymorphic-count"                  0x001f]   ;; (a) => len(a)    — slab FORM count@+16 (== formCount); handle-guard→0
   ["scope-form-count"                 0x0020]   ;; (a) => alen(a)   — slab FORM count@+16 (== formCount); handle-guard→0
   ["polymorphic-nth"                  0x0021]   ;; (a,i) => nth(a,i)   — slab FORM element@+24+i*4 (== formNth); handle-guard→0
   ["js-nth"                0x0022]   ;; (a,i) => jsNth(a,i) — slab FORM element@+24+i*4 (== formNth); handle-guard→0
   ;; String-bytes composite — isStringLit = typeof x==='string' && !isSym(x): a STRING type-key
   ;; block that is NOT a symbol marker. Grounds UNCONDITIONALLY (string-bytes domain, like
   ;; isSym 0x68 / isString 0x6d — operand never rides a handle) via a dedicated composite arm
   ;; (jit_wasm.vs w5-emit-stringlit-pred): (tk==STRING) & !((len>1)&(byte0==0x01)), boxed to a BOOL
   ;; offset. The 0x65-0x7F leaf band is exhausted (single-byte LEB128 range full; 0x80=`map`), so
   ;; this sits in the same unused 0x1F-0x3F gap the array/list read leaves use (0x23, next free
   ;; after jsNth 0x22; isCoreId is id>0 && id<0x100, no special-form gating above 0x20).
   ["string-literal?"          0x0023]   ;; (x) => typeof x==='string' && !isSym(x) — STRING & NOT sym-marker
   ;; String-prefix composite — isGitPrefixNs = /^io\.github\./||/^io\.gitlab\./: a 10-byte
   ;; PREFIX match over a STRING ns. Native arm (jit_wasm.vs w5-emit-gitprefix-pred): (len>=10) & word0
   ;; "io.g" & (word1 "ithu"|"itla") & byte8 'b' & byte9 '.'. Prefix → all 10 bytes valid (no stale mask).
   ;; Same 0x1F-0x3F gap (0x24, next free after isStringLit 0x23).
   ;;
   ["git-prefix-ns?"        0x0024]   ;; (ns) => starts-with io.github./io.gitlab. — 10-byte prefix
   ;; String-set composite — isSpecialForm = SPECIAL_FORMS.has(name): exact membership over the
   ;; 26 special-form names, names up to 12 bytes. Native arm (jit_wasm.vs w5-emit-strset-pred
   ;; over w5-special-form-consts): per constant (len==L)&((w0&m0)==p0)[&w1][&w2], OR-folded;
   ;; masks zero stale trailing bytes. Same 0x1F-0x3F gap (0x25, next free
   ;; after isGitPrefixNs 0x24).
   ["special-form?"        0x0025]   ;; (name) => SPECIAL_FORMS.has(name) — 26-const exact string-set
   ;; strLen = s.length: STRING length i32@+16. Native arm (jit_wasm.vs
   ;; w5-emit-call): i32.load@+16 + box_i32 (r.bi funcidx 0) in the strfn AND uni/host frames;
   ;; the JS-emit leg inlines ((_s)=>_s.length) via BOTH _tryEmitIntrinsic twins.
   ;; The core id makes the SYMBOL's resolution independent of the runtime registration —
   ;; without it, CORE_VARS (derived from RUNTIME_KEYS) was the only resolver, so deleting
   ;; the string-length registration ns-prefixed the symbol into a dead $ns lookup (the e2e
   ;; 13/16 failure). Same 0x1F-0x3F gap (0x26, next free after isSpecialForm 0x25). The
   ;; runtime registration is retired.
   ["string-length"               0x0026]   ;; (s) => s.length — STRING length@+16, boxed INT
   ;; The six analyzer string leaves, grounded on BOTH legs (the uni/wic wasm arms via the
   ;; str-reader block + the JS-emit twins). Core ids make each symbol's resolution
   ;; independent of the runtime registration (the strLen/0x26 CORE_VARS lesson: without
   ;; one, deleting the def ns-prefixes the symbol into a dead $ns lookup). Same 0x1F-0x3F
   ;; gap, 0x27..0x2C.
   ["substring-from"               0x0027]   ;; (s,i) => s.slice(i)        — runtime_subs, len-derived end
   ["string-starts-with?"        0x0028]   ;; (s,p) => s.startsWith(p)   — runtime_starts_with_p
   ["munge-method"          0x0029]   ;; (m) => _mungeMethodRaw(m)  — runtime_munge_method
   ["string-slice"             0x002a]   ;; (s,a,b) => s.slice(a,b)    — runtime_subs, explicit end
   ["string-ends-with?"          0x002b]   ;; (s,x) => s.endsWith(x)     — runtime_ends_with_p
   ["string-includes?"          0x002c]   ;; (s,sub) => s.includes(sub) — runtime_includes_p
   ;; json-stringify, jit-json-stringify, jit-string-starts-with? (same recipe; jit-* rows
   ;; are jit.js spellings of analyzer leaves, for jit.vs emit-new/emit-interop/source-map).
   ["json-stringify"        0x002d]   ;; (s) => JSON.stringify(s)   — runtime_json_str_escape
   ["jit-json-stringify"               0x002e]   ;; (s) => JSON.stringify(s)   — jit.js alias of jsonStringify
   ["jit-string-starts-with?"         0x002f]   ;; (s,p) => s.startsWith(p)   — jit.js alias of strStartsWith
   ["string-concat-3"           0x0030]   ;; (a,b,c) => ''+a+b+c        — runtime_str_flat fold (rope→leaf splice)
   ;; Reader-control ctors: the reader construction leaves (runtime defs retired).
   ;; Core ids make each symbol's resolution independent of the runtime registration
   ;; (the strLen/0x26 CORE_VARS lesson: without one, deleting the def ns-prefixes the
   ;; symbol into a dead $ns lookup). Wasm leg: the rdc block (k.kw/ws/wd, jit_wasm.vs
   ;; w5-emit-reader-ctor); JS leg: the _tryEmitIntrinsic twins. Same 0x1F-0x3F gap
   ;; (0x31.., next free after strConcat3 0x30).
   ["reader-keyword"              0x0031]   ;; (name[,ns]) => {_type:'keyword',name,ns:ns||null} — KEYWORD block via k.kw
   ["reader-wrap-symbol"              0x0032]   ;; (name,form) => makeList([sym(name),form])         — FORM_LIST via k.ws
   ["reader-wrap-deref-await"       0x0033]   ;; (form) => (js-await (deref form)) nested    — FORM_LIST ×2 via k.wd
   ["make-try-node"                0x0034]   ;; (body,catches,finally) => {op:'try',...} — ast-node-try via k.ac3; the JS-text leg emits `$.mkTry(` (analyzer_host row) and the {op} twin is retired
   ["make-js-star-node"             0x0035]   ;; (template,args) => {op:'js*',...} — ast-node-jsstar via k.ac2; the JS-text leg emits `$.mkJsStar(` (analyzer_host row); twin retired
   ["make-interop-prop-symbol-node"      0x0036]   ;; (prop) => {op:'interop-prop-sym',prop} — ast-node-iprsym via k.ac1; the JS-text leg emits `$.nodeInteropProp(`; twin retired
   ["make-interop-method-symbol-node"    0x0037]   ;; (method) => {op:'interop-method-sym',method} — ast-node-imsym via k.ac1; the JS-text leg emits `$.nodeInteropMethod(`; twin retired
   ["make-quote-node"          0x0038]   ;; (form) => {op:'quote',form} — the JS-text leg emits `$.mkQuoteNode(` (analyzer_host row): the plain-object twin broke the native children list (a {op} child stores as 0); wasm leg ast-node-quote via w5-emit-anode-ctor
   ["make-ns-node"                 0x0039]   ;; (nsCtx) => {op:'ns',name,context} — JS-text leg inlines via twin; the wasm leg's ast-node-ns context-aux marshal is deferred

   ;; Operators (0x0040-0x005F)
   ["+"                         0x0040]
   ["-"                         0x0041]
   ["*"                         0x0042]
   ["/"                         0x0043]
   ["="                         0x0044]
   ["<"                         0x0045]
   [">"                         0x0046]
   ["<="                        0x0047]
   [">="                        0x0048]
   ["=="                        0x0049]
   ["not="                      0x004A]
   ["not"                       0x004B]
   ["mod"                       0x004C]
   ["rem"                       0x004D]
   ["inc"                       0x004E]
   ["dec"                       0x004F]
   ["bit-and"                   0x0050]
   ["bit-or"                    0x0051]
   ["bit-xor"                   0x0052]
   ["bit-not"                   0x0053]
   ["bit-shift-left"            0x0054]
   ["bit-shift-right"           0x0055]
   ["unsigned-bit-shift-right"  0x0056]
   ["identical?"                0x0057]
   ["aget"                      0x0058]
   ["aset"                      0x0059]
   ["alength"                   0x005A]
   ["int"                       0x005B]
   ["zero?"                     0x005C]
   ["nil?"                      0x005D]
   ["pos?"                      0x005E]
   ["neg?"                      0x005F]
   ["min"                       0x0060]
   ["max"                       0x0061]
   ["typed-array"               0x0062]
   ["typed-array-nth"           0x0063]
   ["typed-array-count"         0x0064]

   ;; Hostless number/bit leaves. Registering a runtime leaf as a CORE symbol routes it
   ;; through BOTH emit arms natively: the JS arm inlines it via _INTRINSICS_BINOP /
   ;; jit-binop, and the wasm arm lowers it via w5-bitwise?/w5-emit-bitwise → a native
   ;; i32 opcode in the import-free slice. The form then computes the leaf with NO JS
   ;; leg, so its JS runtime host def is retired. IDs sit in the free 0x65-0x7F band.
   ;;
   ["shift-left-i32"                  0x0065]   ;; (n i) => n << i   — ≡ bit-shift-left over i32
   ["to-int32"                  0x0066]   ;; (v) => (v | 0)    — ToInt32; native no-op on i32
   ["int-max"                  0x0067]   ;; (a b) => Math.max  — native f64.max + trunc (int domain)
   ["reader-symbol?"                0x0068]   ;; (x) => marker-string symbol test —
   ;; JS arm inlines an IIFE (typeof+len+charCodeAt(0)===1);
   ;; wasm arm reads the slab STRING block (type-key@+0 /
   ;; len@+16 / byte0@+24) + a memory.size HANDLE guard,
   ;; boxed to a BOOL offset (w5-emit-call). NO JS leg.
   ["reader-symbol-name"              0x0069]   ;; (s) => symbol NAME — bytes after \x00 (or after the
   ;; \x01 lead if no ns), or nil. JS arm
   ;; inlines an IIFE (indexOf('\x00',1) + slice); wasm arm
   ;; calls runtime_sym_name over the slab STRING block
   ;; (memory.size HANDLE guard → nil), result a STRING_LEAF
   ;; offset (w5-emit-call uni arm). NO JS leg.
   ["reader-symbol-ns"                0x006a]   ;; (s) => symbol NAMESPACE — bytes between \x01 and \x00,
   ;; or nil. JS arm inlines an IIFE; wasm arm
   ;; calls runtime_sym_ns (same HANDLE guard). NO JS leg.
   ["js-nan?"                0x0070]   ;; (n) => isNaN(n) — f64.ne(x,x): 1 iff NaN. JS arm inlines
   ;; 'isNaN(x)'; wasm arm (w5-emit-call) emits the operand at
   ;; f64 TWICE + f64.ne for a RAW-NUMERIC operand (mt 0x7c/0x7f),
   ;; gating OFF a host-offset operand (it would int-unbox a float
   ;; box unsoundly → gaps to the JS inline). NO JS leg.
   ["quote-finite?"              0x0071]   ;; (f) => Number.isFinite(f) — (x-x)==0: 1 iff finite (Inf/NaN
   ;; → NaN != 0). JS arm inlines 'Number.isFinite(x)'; wasm arm
   ;; emits operand at f64 TWICE + f64.sub + f64.const 0 + f64.eq,
   ;; same raw-numeric gate as isNaN. NO JS leg.

   ;; Pure-scalar type/coll predicates — the operand is a slab PRIMITIVE
   ;; (number/string/nil/bool), so the predicate is a native type-key read: i32@+0 ==
   ;; TYPEKEY_* (+ a memory.size out-of-slab HANDLE guard → false), boxed to a BOOL
   ;; offset (jit_wasm.vs w5-emit-call). The JS arm inlines a typeof/== IIFE
   ;; (_tryEmitIntrinsic). NO JS leg, so the JS runtime host defs are retired. Core
   ;; ids so call-core-name resolves the name (else the arm can't match). IDs
   ;; continue the free 0x65-0x7F band after isSym/symName/symNs (0x68-0x6a).
   ;; isList/isVector/formCount/formNth (0x72-0x75) also have native arms in
   ;; jit_wasm.vs.
   ["form-list?"               0x0072]   ;; (x) => isList(x)   — FORM_LIST type-key@+0; handle-guard→false
   ["form-vector?"             0x0073]   ;; (x) => isVector(x) — FORM_VEC  type-key@+0; handle-guard→false
   ["form-count"            0x0074]   ;; (f) => formCount(f) — i32.load[f+16]; handle-guard→0
   ["form-nth"              0x0075]   ;; (f,i) => formNth(f,i) — i32.load[f+24+i*4]; handle-guard→0
   ;; Array/list READ leaf. Over a slab FORM block, (js-length form) IS the form's element
   ;; count: the jsLen and formCount bare mirrors map to the SAME form-count bridge, so
   ;; jsLen lowers identically to formCount — i32.load[f+16], handle-guard→0 (jit_wasm.vs
   ;; reuses the formCount arm). Gated on slabFormsActive AND a host-call/uni frame; INERT
   ;; when off (the gate fails → falls through to the host-call fallback, byte-identical).
   ;; Core id so call-core-name resolves the name (else the arm can't match). The bridge
   ;; COEXISTS (polymorphic form-count serves node-arrays / the JS-emit leg / non-arm
   ;; frames) until the node-array migration, as it does for isList/formCount.
   ;;
   ["js-length"                0x007d]   ;; (a) => jsLen(a) — slab FORM count@+16 (== formCount); handle-guard→0
   ["quote-nilish?"              0x006b]   ;; (f) => f==null               — type-key == NIL
   ["js-boolean?"            0x006c]   ;; (x) => typeof x==='boolean'  — BOOL_TRUE | BOOL_FALSE
   ["js-string?"             0x006d]   ;; (x) => typeof x==='string'   — type-key == STRING
   ["analyzer-string?"                0x006e]   ;; (x) => typeof x==='string'   — STRING (analyzer alias)
   ["quote-not-object?"           0x006f]   ;; (f) => typeof f!=='object'   — scalar type-key set

   ;; FORM/KEYWORD predicates. Forms live in slab FORM blocks and keywords in slab KEYWORD
   ;; blocks, so each is a native type-key read @+0 over the slab block (+ memory.size
   ;; out-of-slab HANDLE guard → false), boxed to a BOOL offset (jit_wasm.vs
   ;; w5-emit-typekey-pred), gated on a host-call/uni frame AND slabFormsActive — mirrors
   ;; the isList/isVector arms (0x72/0x73). Core ids so call-core-name resolves the name
   ;; (else the arm can't match). The polymorphic JS bridge COEXISTS as the
   ;; non-native-frame + JS-emit-leg fallback (decode-on-host-call), as it does for
   ;; isList/isVector; retiring the registrations waits on the ._type rep-unification,
   ;; so these are not retired yet.
   ["reader-keyword?"            0x0076]   ;; (x) => x._type==='keyword'        — typekey-keyword
   ["object-or-form?"             0x0077]   ;; (x) => (object)||slab-form?       — LIST|VEC|MAP|SET|KEYWORD
   ["form-map?"                0x0078]   ;; (x) => isArray&&_type==='map'     — FORM_MAP
   ["js-array?"            0x0079]   ;; (x) => Array.isArray||slab-form?  — LIST|VEC|MAP|SET
   ["quote-array?"             0x007a]   ;; (f) => Array.isArray(f)           — LIST|VEC|MAP|SET
   ["reader-array?"              0x007b]   ;; (x) => Array.isArray(x) (reader)  — LIST|VEC|MAP|SET
   ["quote-keyword-or-symbol?"           0x007c]   ;; (f) => isKeyword(f)||isSym(f)     — KEYWORD | (STRING&len>1&byte0==1)

   ;; Slab-Ref reads — the COLLECTION type-byte read + Ref discrimination. Unlike the
   ;; predicates above (whose operand is a slab block), these take a COLLECTION whose operand
   ;; crosses the host-call ABI as a kernel-collections HANDLE in production; the native arms
   ;; (jit_wasm.vs w5-emit-call) resolve it via coll-ref-abs behind an abs>=0 guard —
   ;; hard-wired ON (the coll-refs gate is deleted; the raw-offset forms are retired).
   ;; Core ids are not strictly required to match
   ;; the cn-keyed arms (callee-name resolves the short name via unintern for any static
   ;; IRSymRef, exactly like the ir-type-key arm), but are registered for parity with the
   ;; leaves above + so any call-core-name consumer resolves the name. NO JS leg is retired
   ;; (the uni host-call decode path is the production fallback while the arm is off).
   ["type-byte"             0x007e]   ;; (coll) => slab type-byte@+0 of an eve coll Ref (else -1) — eve hdr: MAP 0xED/VEC 0x12/SET 0xEE/LIST 0x13/STRUCT 0x1A; native guard+i32.load8_u offset=0, handle→-1
   ["ref-instance?"                0x007f]   ;; (x) => x instanceof Ref — native: the memory.size guard IS the test (in-slab abs offset → true, handle/out-of-memory → false), box-bool

   ;; Core ids so the jit.vs twins fire on the jit-* callees (0x1F-0x3F gap;
   ;; jit-lookup-string moved 0x0039 -> 0x003c, off the make-ns-node id).
   ["jit-lookup-string"       0x003c]   ;; (id) => lookupString(id)          — ir_host lookupString ($-exposed); 0x0039 -> 0x003c (the make-ns-node collision, see THE TABLE IS NOT A SET)
   ["jit-ir-sha"              0x003a]   ;; (node) => irSha(node)             — ir_host irSha ($-exposed)
   ["jit-ir-index-set"         0x003b]   ;; (cid,node) => _irIndexSet;null    — jit_host _irIndexSet ($-exposed)

   ;; Core functions (0x0080-0x00FF)
   ["map"                       0x0080]
   ["filter"                    0x0081]
   ["reduce"                    0x0082]
   ["assoc"                     0x0083]
   ["dissoc"                    0x0084]
   ["get"                       0x0085]
   ["conj"                      0x0086]
   ["first"                     0x0087]
   ["rest"                      0x0088]
   ["count"                     0x0089]
   ["nth"                       0x008A]
   ["cons"                      0x008B]
   ["seq"                       0x008C]
   ["vec"                       0x008D]
   ["vector"                    0x008E]
   ["hash-map"                  0x008F]
   ["hash-set"                  0x0090]
   ["set"                       0x0091]
   ["list"                      0x0092]
   ["keys"                      0x0093]
   ["vals"                      0x0094]
   ["contains?"                 0x0095]
   ["disj"                      0x0096]
   ["merge"                     0x0097]
   ["into"                      0x0098]
   ["empty"                     0x0099]
   ["empty?"                    0x009A]
   ["some"                      0x009B]
   ["every?"                    0x009C]
   ["apply"                     0x009D]
   ["partial"                   0x009E]
   ["comp"                      0x009F]
   ["str"                       0x00A0]
   ["pr-str"                    0x00A1]
   ["println"                   0x00A2]
   ["prn"                       0x00A3]
   ["print"                     0x00A4]
   ["name"                      0x00A5]
   ["namespace"                 0x00A6]
   ["keyword"                   0x00A7]
   ["symbol"                    0x00A8]
   ["atom"                      0x00A9]
   ["deref"                     0x00AA]
   ["reset!"                    0x00AB]
   ["swap!"                     0x00AC]
   ["compare-and-set!"          0x00AD]
   ["add-watch"                 0x00AE]
   ["remove-watch"              0x00AF]
   ["nil?"                      0x00B0]
   ["true?"                     0x00B1]
   ["false?"                    0x00B2]
   ["boolean"                   0x00B3]
   ["number?"                   0x00B4]
   ["string?"                   0x00B5]
   ["keyword?"                  0x00B6]
   ["symbol?"                   0x00B7]
   ["fn?"                       0x00B8]
   ["map?"                      0x00B9]
   ["vector?"                   0x00BA]
   ["set?"                      0x00BB]
   ["list?"                     0x00BC]
   ["seq?"                      0x00BD]
   ["coll?"                     0x00BE]
   ["associative?"              0x00BF]
   ["sequential?"               0x00C0]
   ["counted?"                  0x00C1]
   ["sorted?"                   0x00C2]
   ["reversible?"               0x00C3]
   ["identity"                  0x00C4]
   ["constantly"                0x00C5]
   ["complement"                0x00C6]
   ["juxt"                      0x00C7]
   ["take"                      0x00C8]
   ["drop"                      0x00C9]
   ["take-while"                0x00CA]
   ["drop-while"                0x00CB]
   ["concat"                    0x00CC]
   ["mapcat"                    0x00CD]
   ["interleave"                0x00CE]
   ["interpose"                 0x00CF]
   ["iterate"                   0x00D0]
   ["range"                     0x00D1]
   ["repeat"                    0x00D2]
   ["repeatedly"                0x00D3]
   ["cycle"                     0x00D4]
   ["sort"                      0x00D5]
   ["sort-by"                   0x00D6]
   ["group-by"                  0x00D7]
   ["frequencies"               0x00D8]
   ["partition"                 0x00D9]
   ["partition-by"              0x00DA]
   ["distinct"                  0x00DB]
   ["dedupe"                    0x00DC]
   ["flatten"                   0x00DD]
   ["mapv"                      0x00DE]
   ["filterv"                   0x00DF]
   ["reduce-kv"                 0x00E0]
   ["select-keys"               0x00E1]
   ["update"                    0x00E2]
   ["update-in"                 0x00E3]
   ["get-in"                    0x00E4]
   ["assoc-in"                  0x00E5]
   ["type"                      0x00E6]
   ["instance?"                 0x00E7]
   ["satisfies?"                0x00E8]
   ["lazy-seq"                  0x00E9]
   ["doall"                     0x00EA]
   ["dorun"                     0x00EB]
   ["realized?"                 0x00EC]
   ["volatile!"                 0x00ED]
   ["vreset!"                   0x00EE]
   ["vswap!"                    0x00EF]
   ["peek"                      0x00F0]
   ["pop"                       0x00F1]
   ["subvec"                    0x00F2]
   ["with-meta"                 0x00F3]
   ["meta"                      0x00F4]
   ["vary-meta"                 0x00F5]
   ["not-any?"                  0x00F6]
   ["not-every?"                0x00F7]
   ["some?"                     0x00F8]
   ["pos?"                      0x00F9]
   ["neg?"                      0x00FA]
   ["zero?"                     0x00FB]
   ["even?"                     0x00FC]
   ["odd?"                      0x00FD]
   ["subs"                      0x00FE]
   ["re-find"                   0x00FF]])

;; ── IN-3 derived: the two maps, serial replay, last-write-wins ──────
;; Independently per map: forward keeps the last id seen for a name,
;; reverse keeps the last name seen for an id. See the header for why
;; this is loop/recur and not reduce.

;; The two maps are built by -seed-forward / -seed-reverse so the state
;; atom below is seeded with FRESH instances (the dangling-seed defect).
;; These two defs serve the CORE_IDS / CORE_NAMES views (core_surface.vs
;; _coreIdsMap / _coreNamesMap) and are never handed to the atom, so no
;; CAS swap ever retires them (only a swap puts blocks on the retire
;; queue — _retireNewTree; there is no reachability sweep). See
;; -initial-state for the defect this closes.
(defn -seed-forward []
  (loop [i 0 m {}]
    (if (< i (count core-table))
      (recur (inc i) (assoc m (nth (nth core-table i) 0)
                              (nth (nth core-table i) 1)))
      m)))

(defn -seed-reverse []
  (loop [i 0 m {}]
    (if (< i (count core-table))
      (recur (inc i) (assoc m (nth (nth core-table i) 1)
                              (nth (nth core-table i) 0)))
      m)))

(def core-ids (-seed-forward))

(def core-names (-seed-reverse))

;; ── IN-4: the state triple, slab-resident ───────────────────────────
;;
;; A state is the triple [forward reverse next-id], POSITIONAL rather
;; than a keyword map: the front-end .vs stratum uses zero
;; keyword-as-function access, and ir.vs's vs-encode-quoted-form note
;; records a measured map-literal hazard. A 3-vector needs neither.
;;
;; `(atom ...)` is a SLAB-RESIDENT root, so one table serves every
;; worker (cross-thread state is slab-resident or
;; bust).

(def -state-forward 0)
(def -state-reverse 1)
(def -state-next-id 2)

(defn -make-state [forward reverse next-id]
  [forward reverse next-id])

;; FRESH seed maps, never the `core-ids` / `core-names` defs. Handing the
;; def'd map to the atom is a use-after-free under the forget model.
;; Measured: every vs-intern of a new name CAS-swaps
;; the state, and the swap retires the previous forward map's unique
;; blocks (root + copied path) onto the retire queue; the eval-epoch
;; close (_tryFlushRetires) then frees them once minSafeEpoch passes, and
;; the def still points at the freed root. With no
;; epochs the retired blocks are never flushed, so 4,111 fresh interns left
;; `(contains? core-ids nm)` intact; under per-form eval epochs (the wire's
;; stream compile, the bake's framing) it answered false for EVERY name —
;; "map" included — after 12 analyzed forms, while vs-intern / vs-unintern
;; through the live atom kept working. Kernel frees of IR trees and
;; jitEvalTopLevel were ruled out (VS_JIT_PREINSTALL_NOFREE=1 dies the
;; same; analyze+emit under withEvalEpoch alone dies). Downstream: the
;; analyzer's vs-analyze-symbol isCoreVar arm never fired, `form-nth`
;; / `form-count` were ns-qualified, and jit_wasm.vs lowered the
;; reader's form reads as generic host calls instead of the inline slab
;; read — a bake output that depended on the process's boot history (the
;; cache-boot k=8 dump differed from the stream-boot one by exactly those
;; arms).
;;
(defn -initial-state []
  (-make-state (-seed-forward) (-seed-reverse) 0x0100))

(def -intern-state (atom (-initial-state)))

;; ── IN-7: accessors ─────────────────────────────────────────────────

(defn vs-intern-snapshot []
  (deref -intern-state))

(defn vs-intern-forward []
  (nth (deref -intern-state) -state-forward))

(defn vs-intern-reverse []
  (nth (deref -intern-state) -state-reverse))

(defn vs-intern-next-id []
  (nth (deref -intern-state) -state-next-id))

;; A name is core iff the LIVE table holds it in the core band (0x0001-
;; 0x00FF). Reads through the atom — never the load-time `core-ids` def
;; (see -initial-state). User ids start at 0x0100 and core ids are never
;; reassigned, so this is exactly the seed-membership test, minus the
;; dangling read.
(defn vs-is-core [nm]
  (let [id (get (nth (deref -intern-state) -state-forward) nm)]
    (if (nil? id) false (and (> id 0) (< id 0x0100)))))

;; The core band test, id-only: 0 is not a core id (the table's minimum
;; is 0x0001, measured) and 0x0100 is the first user id.
(defn vs-is-core-id [id]
  (and (> id 0) (< id 0x0100)))

;; ── IN-9: the hot path ──────────────────────────────────────────────
;;
;; A REAL CAS retry loop — which the JS twin documents but does not
;; have ("Multi-process: CAS retry loop goes here", intern.js:436; its
;; swap is a bare read-modify-write). Under the auto-parallelising
;; runtime a lost update is not hypothetical: two workers interning
;; distinct names concurrently both read the same next-id, and one
;; write is silently dropped — two names would share an id, which is
;; the same corruption class as the 0x0039 collision resolved above.
;;
;; The retry is bounded by progress, not by a cap: a failed CAS means
;; some other writer committed, so the re-read either finds the name
;; already interned (returns) or sees a higher next-id (advances).

(defn vs-intern [nm]
  (loop [spin 0]
    (let [s        (deref -intern-state)
          existing (get (nth s -state-forward) nm)]
      (if (not (nil? existing))
        existing
        (let [id (nth s -state-next-id)
              s2 (-make-state (assoc (nth s -state-forward) nm id)
                              (assoc (nth s -state-reverse) id nm)
                              (inc id))]
          (if (compare-and-set! -intern-state s s2)
            id
            (recur (inc spin))))))))

;; Reverse lookup: int32 id -> name, or nil when unassigned. Reads the
;; slab reverse map directly — no mirror, no per-thread cache (IN-5/IN-8
;; dissolve; see the header).
(defn vs-unintern [id]
  (get (nth (deref -intern-state) -state-reverse) id))

;; ── IN-10-equivalent: reset ─────────────────────────────────────────
;; Re-seed to core-only. The JS twin additionally clears its per-worker
;; caches, signals the JIT cache invalidator, and resets the rev-mirror;
;; none of those exist here (header, "WHAT THE JS TWIN HAS").
(defn vs-intern-reset []
  (reset! -intern-state (-initial-state)))
