;; macros.vs — built-in macro expanders: source of truth (ns vs.macros).
;;
;; Lane L6 (port3/macros, #22-27 language-impl family). Ported from
;; src/vs/macros.js — which is DELETED (host-floor raid step 1): the
;; committed artifact macros_boot_artifact.mjs is now the facade itself
;; (buildFacade target, the J3/jit_host shape): named exports over a
;; runtime-free stub-$ install, the _VS_PORTED registry + lookupMacro
;; dispatch emitted as the generator tail, the mirror vocabulary emitted
;; as per-target stub rows. The W-I "state holders stay host-side" ruling
;; is satisfied by the GENERATED artifact (off-ratchet), not a hand JS file.
;;
;; Delivery: committed cold-boot artifact macros_boot_artifact.mjs —
;; regenerate after any edit here:
;;   node scripts/gen-ir-boot-artifact.mjs --target macros
;;
;; FORM MODEL (reader_host.js, verified 2026-07-31): lists/vectors/maps/
;; sets are JS arrays stamped `._type`; SYMBOLS are marker strings
;; (reader_host.js:92); KEYWORDS are {_type:'keyword', name, ns} objects
;; (reader_host.js:132). Expanders receive spread reader-form args (the
;; applyMacro contract, analyzer_host.js:969) and return one reader form.
;; Compiled variadic fns take native JS rest params (probe 2026-07-31:
;; `_fnself(l0, ...l1)`), so the spread contract needs no adapter.
;;
;; VOCABULARY (decirc LANE-4, 2026-08-20): this file is written in the
;; NATIVE INTEROP DIALECT the sibling facades use, not in mirror-speak.
;; 53 of the 58 FACADE_SEAMS.macros stub rows are RETIRED; what is left is
;; three bands and nothing else:
;;   1. the six `__vs-*` predicates the EMITTER inlines as JS-text
;;      intrinsics — isSym / symName / symNs / isKeyword / isMap / isStr.
;;      These produce no `$.<name>` read at all (measured: zero hits in
;;      the artifact), so they cost no stub row.
;;   2. RETIRED 2026-09-12 (M9 u5). The two CITED WALLS, `__vs-isNum` and
;;      `__vs-jsIsObject`, were `typeof` reads the dialect had no form for.
;;      Both are now native `defn-` members, `-num?` and `-js-obj?` — see
;;      the block below `-nil-or-bool?`. jsIsObject's `typeof null ===
;;      "object"` -> TRUE arm is load-bearing in `flag-from-map` (the
;;      plain-JS-object arm, which a null `meta` must reach) and the
;;      native body pins it explicitly; the host-object? pattern
;;      (reader_host.vs:115-118) inverts exactly that arm.
;;   3. the DEP-LINKS (FACADE_DEPS.macros) to three committed artifacts:
;;      vs.reader-host (sym / keyword / symMeta / withSymMeta / isSet /
;;      makeMap / makeSet), vs.form-runtime (formNth / formCount / isList /
;;      isVector / isNumberForm / makeList / makeVector) and vs.kernel-collections
;;      (reader_accum_new / reader_accum_push) — u5 r2 added the last two;
;;      see SPELLING below.
;; Everything else is direct interop: `(.m x …)` method calls, `(aget …)`
;; / `(aset …)` bracket ops, `js/Object.is`, `js/Boolean`, `js/String`,
;; `js/Array.isArray`, `(.-length …)`, `(.-name …)`, and the `defn-`
;; helper block below. `.-name` on a keyword in particular: the "interop
;; emit is the one leg probe-1 2026-07-31 left unproven" blocker that used
;; to send keyword NAME reads through a mirror is RETIRED BY MEASUREMENT —
;; reader_host_boot_artifact.mjs ships 16 `$.propOrGet` reads, and
;; `$.propOrGet` is an uncounted FACADE_STUB_MEMBERS global.
;;
;; GENSYM stays bridge-free for the same rule-16 reason as before.
;;
;; GENSYM: no `__vs-gensym` bridge (rule-16-forbidden; same ruling as
;; analyzer.vs:1355). Temps are minted per-expansion from 0 with the
;; JS spelling (`prefix + n`), distinct WITHIN one expansion by threading
;; the counter through recursion. The JS arm numbers from a process-global
;; counter, so raw outputs differ only in temp numbering; the parity gate
;; canonicalizes /^(?:\w+?__)\d+$/ temps by first-appearance order, under
;; which the two arms must be BYTE-IDENTICAL. Nesting is capture-safe
;; lexically: every temp is bound by the `let` its own expansion emits and
;; read only within that let's body, before any same-prefix inner binding.
;;
;; Thread-safety (CLAUDE.md rule 11): every EXPANDER below is pure over its
;; arguments — no module-level mutable state, no identity-keyed caches —
;; safe under worker-side fn reconstruction. The three MACROSTATE atoms
;; immediately below the ns form are the exception that proves the rule:
;; they are the state that used to be JS module holders, and they are here
;; precisely so they are slab-resident instead of per-thread JS heap.
(ns vs.macros)

;; ── NATIVE INTEROP HELPERS (decirc LANE-4) ────────────────────────────
;;
;; Each body is the verbatim semantics of the FACADE_SEAMS.macros stub row
;; it retires, spelled in the interop dialect the sibling facades already
;; use. `defn-` keeps them ns-internal (buildFacade's export scan is
;; `^\(defn\s`), so the artifact's named-export shape is unchanged.

;; jsObjSet: (o, k, v) => { o[k] = v; return o; } — native `aset` returns
;; v, not o, so the `do` wrapper is not optional.
(defn- -obj-set [o k v] (do (aset o k v) o))

;; jsObj: (...kvs) => { const o = {}; for (i…) o[kvs[i]] = kvs[i+1]; return o; }
;; `[& kvs]` lowers to native JS rest params, so kvs IS the args array.
(defn- -obj [& kvs]
  (let [n (.-length kvs)]
    (loop [i 0 o (js/Object.)]
      (if (< (+ i 1) n)
        (recur (+ i 2) (-obj-set o (aget kvs i) (aget kvs (+ i 1))))
        o))))



;; reTag: (proto, arr) => { if (proto && proto._type) arr._type = proto._type;
;; return arr; } — `(.-_type proto)` reads through propOrGet, which answers
;; null for a nil receiver, so the `proto &&` arm is subsumed by the nil test.

;; jsLastSegment: (n) => (n.includes("/") ? n.split("/").pop() : n) — spelled over
;; lastIndexOf + slice, the two string methods the pair arms (h.c1 liof / slc);
;; `.split` + `.pop` were the module's h.c1/h.c0 crossings on the analyze path
;; (Act 1 closing batch, census 2026-09-12).
(defn- -last-segment [n]
  (let [i (.lastIndexOf n "/")] (if (< i 0) n (.slice n (+ i 1)))))

;; even? over a form COUNT (never negative), without `mod`: `mod` rides a u.f2
;; host leg on the pair (5 sites, the census's macros.vs line); js/Math.trunc is
;; the armed `mtrunc` twin, the arithmetic frames natively.
(defn- -even? [n] (js/Object.is (- n (* 2 (js/Math.trunc (/ n 2)))) 0))

;; ── FORM ACCUMULATOR VOCABULARY (M9 u5) ───────────────────────────────
;;
;; The expansion accumulators are the reader's core-vocab ACCUMULATOR PAIR
;; `reader-accum-new` / `reader-accum-push` (reader.vs:71), spelled here as
;; kernel_collections.vs's `vs.kernel-collections/reader_accum_new` / `reader_accum_push` (the same accumNew /
;; accumPush bodies; see SPELLING below): push RETURNS the accumulator, order
;; is forward-append, and the consume boundary is form_runtime's `makeList` /
;; `makeVector`, spelled `vs.form-runtime/makeList` (the reader's own
;; `__vs-makeList` / `__vs-makeVector` at reader.vs:1165, :1251 reach the same
;; bridge rows), grounded on every leg: live, the form_runtime bridges
;; (installFormBridges: makeList -> produceList, a slab form when the items
;; are encodable, else a `_type` array); the runtime-free facade, the
;; FACADE_DEPS dep-link to form_runtime_boot_artifact's exports (no stub row);
;; hostless, the f1 `ml` / `mv` WAT arms (p23 alias rows). u5 spelled these
;; `vs.reader/form-list-of` — a foreign
;; read the runtime-free facade cannot dep-link (vs.reader has no committed
;; artifact), which is what refused u5's PAIRING regen (u5 r2, 2026-09-12).
;; Neither the pair nor the accumulator leaves the slab: `reader-accum-new` /
;; `-push` lower through jit_wasm.vs's `w5-uni-env?` arm (:6646) to k.vc /
;; k.vj, the always-present imports — no JS-heap array is built anywhere,
;; which is what lets these helpers FRAME.
;;
;; FORMS ARE POLYMORPHIC, AND THIS FILE READS THEM ONLY THROUGH THE ANALYZER'S
;; ACCESSORS (u5 r2). On the live wire a form the analyzer hands the expander
;; is EITHER a JS `_type` array OR a bare slab FORM offset — per form, in the
;; same program (form_runtime produceList mints a slab form exactly when every
;; item is encodable). `aget` / `.-length` on the offset answer undefined,
;; and `.slice` throws: T9 r2 measured `TypeError: l0.slice is not a
;; function` at form-tail on vs.wasm.parse form 60/166 (ledger row 2026-09-12
;; 11:00 AM ET). The polymorphic accessors are form_runtime's, spelled
;; QUALIFIED — `vs.form-runtime/formNth` / `formCount` / `isList` / `isVector`
;; / `isNumberForm` (the analyzer reads the same bodies as `__vs-formNth` /
;; `__vs-formCount` / `__vs-isList` / `__vs-isVector`: 204 / 68 / 25 / 19
;; sites), served live by the form_runtime bridges (pNth / pCount / pIsList /
;; pIsVector / pIsNumberForm) through runtime_host's qualified-key arm, on the
;; facade by the FACADE_DEPS dep-link to form_runtime_boot_artifact's exports,
;; hostless by the `fnth` / `fc` / `isls` / `isvc` / `isnumf` arms (p23
;; alias rows). Every form read in this file goes through them; `aget` /
;; `.-length` survive only on JS objects keyed by string (-obj, -js-get, the
;; fusion-flag map) and on strings.
;;
;; SPELLING (u5 r2): every cross-module read in this file is QUALIFIED with the
;; owning ns — `vs.form-runtime/…`, `vs.reader-host/…`, `vs.kernel-collections/…` — never the
;; bare `__vs-*` mirror or a core-vocab bare name. The bare spelling costs a
;; FACADE_SEAMS stub row (or wire) per name in the runtime-free facade — the
;; seam ratchet (`scripts/check-wasm-ratchet` #3; a new row is operator-blessed
;; only, and u5 r2's first cut was refused there: jsNth / number? new,
;; 2026-09-12). The qualified spelling rides FACADE_DEPS instead (a dep-link to
;; the committed artifact's named export — the decirc LANE-4 dialect) and, live,
;; runtime_host's qualified-key arm (`-mnt-bmGetQualified`: bridge table -> blind
;; munge of the short name -> the same bridge row the analyzer's `__vs-*` read
;; reaches). Hostless, each qualified name is one p23 alias row onto the arm the
;; analyzer's spelling already has.
;;
;; WHY THE WIDTHS ARE SEPARATE MEMBERS, measured not stylistic: on the
;; bake-#5 pair `vs.macros/-arr` and `-obj` ARE members (manifest memberSigs
;; "r") and `expand-if-not` is one too (sig "m") — yet EVERY call site is a
;; host-call, because a rest parameter (and a multi-arity dispatch) packs a
;; JS-heap args array at the CALLER. 181 `-arr` sites over u.f0…u.f6, 74
;; `-make-list`, 30 `-make-vector`. Fixed arity is the fix, and it is the
;; shape analyzer.vs:4316-4322 already uses (`vs--acc1` … `vs--acc7`).
;;
;; AN ACCUMULATOR CANNOT BE READ BACK — ir.vs:1068-1075 measured that wall
;; (`$.$ns.vs.reader/__vs-makeList is not a function` from the ir wire, 7/8
;; red). So a value that any site reads with `aget` / `.-length` is CONSUMED
;; into a form first; only write-only accumulators stay accumulators.
(defn- -acc0 [] (vs.kernel-collections/reader_accum_new))
(defn- -acc1 [a] (vs.kernel-collections/reader_accum_push (vs.kernel-collections/reader_accum_new) a))
(defn- -acc2 [a b] (vs.kernel-collections/reader_accum_push (-acc1 a) b))
(defn- -acc3 [a b c] (vs.kernel-collections/reader_accum_push (-acc2 a b) c))
(defn- -acc4 [a b c d] (vs.kernel-collections/reader_accum_push (-acc3 a b c) d))
(defn- -acc5 [a b c d e] (vs.kernel-collections/reader_accum_push (-acc4 a b c d) e))
(defn- -acc6 [a b c d e f] (vs.kernel-collections/reader_accum_push (-acc5 a b c d e) f))

;; one element onto an accumulator (the old `arr-push`, which was `.concat`)
(defn- -acc-push [a x] (vs.kernel-collections/reader_accum_push a x))

;; the form read, BOUNDED: `(aget arr i)` past the end answered undefined and
;; the expanders lean on that for every optional trailing argument (the `is`
;; message, an `if-let` else, …); `__vs-formNth` past a slab form's count
;; reads garbage and `fromVal` traps (RuntimeError: memory access out of
;; bounds, measured on `(is (= 1 1))` 2026-09-12). UNDEFINED past the end — exactly
;; what `aget` answered: `-defined?` (:311) is `x !== undefined`, so a nil here
;; flipped every `(-defined? (-fnth …))` branch (m08-subst substituted nil for
;; an unmatched symbol; the some-> chain stopped short-circuiting — measured
;; as macros_by_name 64/67: `(= 1 nil)`, `(= nil NaN)` ×2, 2026-09-12).
(defn- -fnth [f i] (if (< i (vs.form-runtime/formCount f)) (vs.form-runtime/formNth f i) js/undefined))
;; a collection FORM of any kind, on any rep — the polymorphic guard for a walk's
;; descent. `(instance? js/Array form)` was the JS-array-only test: a slab-form
;; `are` template came back from m08-subst unsubstituted, its free symbols
;; evaluating to nil / NaN (measured as macros_by_name 65/67: `(= nil NaN)` ×2,
;; the two `are` rows, 2026-09-12). Maps and sets are JS arrays on this leg
;; (form_runtime is-encodable); lists and vectors go through the bridges.
(defn- -coll-form? [x] (if (vs.form-runtime/isList x) true (if (vs.form-runtime/isVector x) true (if (__vs-isMap x) true (vs.reader-host/isSet x)))))

;; every element of a FORM (a slab FORM offset or, on the JS leg, a `._type`
;; array) from index k onward, appended onto an accumulator. The walk reads
;; through the polymorphic accessors `__vs-formCount` / `__vs-formNth`
;; (reader.vs:96-99) — `.-length` / `aget` are NOT polymorphic (u5 r2; the
;; header above).
(defn- -acc-onto [acc coll k]
  (let [n (vs.form-runtime/formCount coll)]
    (loop [i k a acc]
      (if (< i n) (recur (+ i 1) (vs.kernel-collections/reader_accum_push a (-fnth coll i))) a))))
(defn- -acc-into [acc coll] (-acc-onto acc coll 0))
(defn- -acc-from [coll k] (-acc-onto (vs.kernel-collections/reader_accum_new) coll k))

;; the consume boundaries, as this module's own one-arg members. Each takes an
;; ACCUMULATOR (the reader's contract: produceList / the `ml` arm consume a
;; T_VEC accumulator) OR a FORM — a re-tag (vector -> list) or a fresh copy —
;; which is re-seeded through an accumulator first. Measured 2026-09-12 (u5 r2):
;; `(-make-list <form>)` on a slab-form offset reached produceList's
;; `.every` (TypeError: l1.every is not a function) at `(when true 1)`; the
;; thirteen `(-make-list (-form-into …))` compositions and every
;; `(-make-list acc)` over an `arr-push` loop (arr-push is -form-conj: form in,
;; form out) hand a FORM to the boundary. A plain accumulator passes through:
;; `__vs-isVector` / `__vs-isList` are false on a kernel vec root (the pair),
;; on a knc handle and on an unbranded JS array (the JS legs).
(defn- -as-accum [x] (if (or (vs.form-runtime/isVector x) (vs.form-runtime/isList x)) (-acc-from x 0) x))
(defn- -make-list [items] (vs.form-runtime/makeList (-as-accum items)))
(defn- -make-vector [items] (vs.form-runtime/makeVector (-as-accum items)))

;; 'list'-form of N elements
(defn- -list1 [a] (-make-list (-acc1 a)))
(defn- -list2 [a b] (-make-list (-acc2 a b)))
(defn- -list3 [a b c] (-make-list (-acc3 a b c)))
(defn- -list4 [a b c d] (-make-list (-acc4 a b c d)))
(defn- -list6 [a b c d e f] (-make-list (-acc6 a b c d e f)))

;; 'vector'-form of N elements
(defn- -vec0 [] (-make-vector (-acc0)))
(defn- -vec1 [a] (-make-vector (-acc1 a)))
(defn- -vec2 [a b] (-make-vector (-acc2 a b)))
(defn- -vec3 [a b c] (-make-vector (-acc3 a b c)))
(defn- -vec4 [a b c d] (-make-vector (-acc4 a b c d)))

;; (head . tail) and (form ‥ x) — the two shapes the `.concat` sites had.
;; `.concat` on an array receiver is NOT the armed h.c1 `concat` (that arm is
;; the STRING one: the h.c1 arm roster is charAt/charCodeAt/endsWith/includes/
;; indexOf/lastIndexOf/slice/startsWith/substring), so every array `.concat`
;; was a host-call; these two members replace them natively.
(defn- -list-cons [head tail] (-make-list (-acc-into (-acc1 head) tail)))
(defn- -list-cons2 [h1 h2 tail] (-make-list (-acc-into (-acc2 h1 h2) tail)))
(defn- -list-snoc [form x] (-make-list (-acc-push (-acc-from form 0) x)))

;; rest of a form from index k as a FORM — the native twin of the array
;; `.slice` this file used to take. `.slice` IS armed at h.c1, but only for a
;; STRING receiver, which is why every array slice crossed; the string slices
;; in `bare-name` (:1748) stay exactly as they are.
(defn- -tail-of [f k] (-make-vector (-acc-from f k)))
(defn- -vec6 [a b c d e f] (-make-vector (-acc6 a b c d e f)))

;; FORM-append: read-back sites (`.-length` / `aget` / a later append) need a
;; FORM, not a write-only accumulator (ir.vs:1068-1075's wall), so these
;; re-seed from the form and consume again. The widths here are macro
;; arities — single digits — so the re-seed is bounded by the form it copies.
(defn- -form-conj [f x] (-make-vector (-acc-push (-acc-from f 0) x)))
(defn- -form-conj2 [f a b] (-make-vector (-acc-push (-acc-push (-acc-from f 0) a) b)))
(defn- -form-conj3 [f a b c] (-make-vector (-acc-push (-acc-push (-acc-push (-acc-from f 0) a) b) c)))
(defn- -form-into [f g] (-make-vector (-acc-into (-acc-from f 0) g)))
(defn- -form-into-from [f g k] (-make-vector (-acc-onto (-acc-from f 0) g k)))

;; re-tag — rebuild `items` (a FORM or an accumulator) under the proto form's
;; kind, through a consume boundary on every arm (u5 r2). LIST / VECTOR: this
;; module's own boundaries (the reader's __vs-makeList / __vs-makeVector). MAP /
;; SET: the reader-host consume seams `makeMap` / `makeSet` — on the JS legs the
;; reader_host artifact's exports (itemsArray resolves an accumulator or a form
;; alike, then brands), hostless the `mm` / `ms` arms (p23 alias rows). The
;; former `-re-tag-js` (`(set! (.-_type arr) t)`) is retired: a property write
;; on a slab-form offset is a silent no-op, so a map rebuilt from all-encodable
;; items came back as a VECTOR (measured 2026-09-12).
(defn- -re-tag [proto items]
  (if (vs.form-runtime/isList proto)
    (-make-list items)
    (if (vs.form-runtime/isVector proto)
      (-make-vector items)
      (if (__vs-isMap proto)
        (vs.reader-host/makeMap (-as-accum items))
        (vs.reader-host/makeSet (-as-accum items))))))


;; jsGet: (o, k) => (o == null ? null : o[k]). `aget` emits a direct
;; bracket read (76 uses in kernel_collections.vs, zero $.aget in its artifact).
(defn- -js-get [o k] (if (nil? o) nil (aget o k)))
;; 2026-09-26: a fn value on this leg is a closure block; `fn?` (f1 `fnq` in a linked program) answers
;; that — what the cut's member-body redirect of this defn to f1 `jsfnp` answered. The JS host's
;; `Function` global does not exist hostless: an `instance?` test against it reached the unresolved
;; `__vs-instance` in every generation (eve_batch5_test.vs `X 2 0 1857 vs.core/__vs-instance`).
(defn- -js-fn? [x] (fn? x))



;; throwErr: (msg) => { throw new Error(msg); } — verbatim
;; analyzer_host.vs:435. emit-throw wraps in an IIFE (jit.vs:3126-3131),
;; so the 23 call sites keep their expression position unchanged.
(defn- -throw-err [msg] (throw (js/Error. msg)))

;; ── the vs.reader-host dep-link (FACADE_DEPS.macros) ─────────────────
;; sym / keyword / symMeta / withSymMeta / isList / isVector / isSet stay
;; OWNED by the reader: the symbol spelling (SYM_PREFIX / SYM_NS_SEP), the
;; {_type:"keyword", name, ns} shape and the reader's meta side-tables are
;; that module's state, and replicating them here would fork the form
;; model. `(vs.reader-host/x …)` emits `$.$ns["vs.reader-host/x"](…)`,
;; which buildFacade aliases to the artifact's named export — the same
;; module macros already imported for these seven names.
;; The two wrappers exist only to supply the 2nd arity the 1-arg call
;; sites elide (183 + 2 sites); the stub rows passed `undefined` there.
(defn- -sym [n] (vs.reader-host/sym n nil))
(defn- -kw [n] (vs.reader-host/keyword n nil))

;; _valEq: (a, b) => (a === b) || (a == null && b == null). `===` differs
;; from js/Object.is on exactly two pairs — (NaN, NaN) and (+0, -0) — and
;; -strict-eq handles both; this is the B8 -strictEq shape
;; (jit_host.vs:6782), which was cross-checked against `===` over 529
;; value pairs with 0 mismatches. js/Number.isFinite is false for every
;; non-number, so the zero arm can never fire on a non-numeric operand.
;;
;; M9 unit 3 tried `identical?` here — it IS `===` (core.vs vs-identical?
;; :4131) — and the macros regen REFUSED it: this file compiles to a FACADE
;; artifact installed against a runtime-free stub-$, and identical? / number?
;; / = (_valEq) are core-band members outside FACADE_STUB_MEMBERS. So `===`
;; has no native spelling available to this file, and these three js/Object.is
;; sites are the whole of it: every other caller in the file that wanted `===`
;; now routes through -strict-eq instead of reaching for js/Object.is itself.
(defn- -strict-eq [a b]
  (if (js/Object.is a b)
    (if (js/Number.isNaN a) false true)
    (if (js/Number.isFinite a)
      (if (js/Number.isFinite b)
        (if (js/Object.is (js/Math.abs a) 0)
          (js/Object.is (js/Math.abs b) 0)
          false)
        false)
      false)))
(defn- -val-eq [a b]
  (if (-strict-eq a b) true (if (nil? a) (nil? b) false)))

;; jsDefined: (x) => x !== undefined. Below -strict-eq so it can borrow the
;; file's one `===` instead of reaching for js/Object.is a second time.
(defn- -defined? [x] (not (-strict-eq x js/undefined)))

;; isNilOrBool: x === null || x === undefined || typeof x === "boolean".
;; The boolean domain is exactly {true, false}, so no typeof is needed.
(defn- -nil-or-bool? [x]
  (if (nil? x) true (if (-strict-eq x true) true (-strict-eq x false))))

;; ── THE TWO CITED WALLS, NATIVE (M9 u5) ───────────────────────────────
;; `__vs-isNum` and `__vs-jsIsObject` were the file's two `typeof` walls
;; (header band 2): unportable while the dialect had no typeof form, and
;; served from core_surface.vs's `-install-macros-ns!` (:2385-2393) as
;; `runtime.isNum` / `runtime.jsIsObject`. Both are decidable natively.
;;
;; isNum = `typeof x === "number"` — asked of a FORM, to keep a number literal
;; out of `-js-obj?`'s object arm. On the polymorphic leg (u5 r2) a bare number
;; may be a slab collection form's OFFSET; `typeof` (and `number?`) would take
;; the collection for a number and `-js-obj?` would answer false for it — the
;; walkers would then return a slab form unwalked. form_runtime's isNumberForm
;; asks the question the callers mean (registry first: a slab form is never a
;; number form; nil -> false), so a slab form is judged the object it is — the
;; same answer a `_type` array gets.
(defn- -num? [x] (vs.form-runtime/isNumberForm x))
;;
;; jsIsObject = `x !== undefined && (x === null || (typeof x !== "function"
;; && Object(x) === x))`. Written out over the domain the form model actually
;; carries: undefined -> false; NIL -> TRUE (the load-bearing arm — the
;; `typeof null === "object"` branch `flag-from-map` relies on, and the arm
;; reader_host.vs:115-118's host-object? pattern inverts); a function ->
;; false; a STRING -> false (symbols are marker strings in this form model,
;; so `Object(sym) !== sym`); a number FORM -> false; a boolean -> false;
;; everything else (a `._type` array — list / vector / map / set — a keyword
;; object, a plain object, and on the polymorphic leg a slab collection form —
;; a bare offset here, and an OBJECT by the analyzer's own classification:
;; form_runtime's isObject bridge answers true for it) -> true, which is
;; `Object(x) === x` for the JS values and the design's answer for the slab
;; ones. The one JS-property WRITE on a walked form, the `_meta` carry, goes
;; through `-copy-meta` (below shape-walk-default-arm), which a slab `out`
;; cannot take.
(defn- -js-obj? [x]
  (if (-defined? x)
    (if (nil? x)
      true
      (if (-js-fn? x)
        false
        (if (__vs-isStr x)
          false
          (if (-num? x)
            false
            (if (-nil-or-bool? x) false true)))))
    false))

;; jsNumberIsFinite: (x) => Number.isFinite(x) — true only for a number
;; that is neither NaN nor ±Infinity. Native: a finite n satisfies
;; (n - n) === 0, while NaN - NaN and ±Inf - ±Inf are both NaN, and the
;; `number?` guard keeps the subtraction off a non-numeric operand (the
;; JS predicate answers false for every non-number without coercing).

;; jsBoolean: (x) => Boolean(x) — JS truthiness, which is NOT the `if`
;; form's truthiness: VS `if` lowers to `$.truth_(test)` (jit.vs emit-if
;; :2700), where only nil and false are falsy, while JS also counts 0, -0,
;; "" and NaN. So `(if x true false)` would silently change the answer for
;; a form that IS the number 0 or the empty string — e.g. `(assert e 0)`,
;; whose second argument the JS arm treats as "no message". The five falsy
;; cases are spelled out instead: nil, false, 0 (which `===` also matches
;; for -0), "", and NaN (the only value not identical to itself).
;; BigInt 0n is the one JS falsy value not covered; no reader form is a
;; BigInt, and macros.js never saw one either.
;; Set.prototype.has over a string table, natively: the four tables below
;; (missing vars, pure / impure builtins, transducible heads) and the
;; per-scope locals are MEMBERSHIP-ONLY, so `js/Set.` bought nothing the
;; array they were each built from does not already carry. `-arr` is this
;; file's own native array constructor, so the tables cost no host call and
;; no runtime set constructor at install time (the artifact installs against
;; the runtime-free stub-$, which has no set ctor). The lookup is a linear
;; scan instead of a hash probe; every caller is the cold purity/expansion
;; path, never a per-node loop.
(defn- -in-arr? [arr x]
  (let [n (vs.form-runtime/formCount arr)]
    (loop [i 0]
      (if (< i n)
        (if (-strict-eq (-fnth arr i) x) true (recur (+ i 1)))
        false))))

(defn- -truthy? [x]
  (if (nil? x)
    false
    (if (-strict-eq x false)
      false
      (if (-strict-eq x 0)
        false
        (if (-strict-eq x "")
          false
          (-strict-eq x x))))))

;; ── MACROSTATE (CLAUDE.md rule 11) ────────────────────────────────────
;;
;; The expander's mutable state as VS atoms, replacing the macros.js
;; module holders. Under the facade artifact these install against the
;; stub-$ (`$.atom` is a plain JS box, the ledger-68 runtime-free
;; posture), so the old staged-blocker — "a VS atom is slab-resident and
;; there is no slab before init()" — is CLOSED: there is no pre-init
;; window, and the init-free auto_par_fuse_* suites run against the same
;; installed members as production. `m-gensym-counter` SERVES;
;; `m-auto-par-chunk-size` SERVES (read by flush-par-xfs);
;; `m-auto-par-min-size` stays staged (its reader died with the fusor).
;;
;; RECIPE, both legs in-tree and artifact-served (not wasm-only):
;;   jit.vs:676-694   — EMITSTATE, the P14 S4 precedent this follows.
;;   intern.vs:563    — `(def -intern-state (atom (-initial-state)))`,
;;                      which macros.vs's sibling generator emits as
;;                      `$ns["vs.intern/-intern-state"] = $.atom(…)`
;;                      inside install(). A top-level atom def is
;;                      therefore a supported artifact shape, measured,
;;                      not assumed.
;;
;; PROBED 2026-08-04 on the macros impl runtime, BOTH postures (default
;; and the analyzer_test `VS_CORE_IMPL=js` pin): `atom` · `deref` ·
;; `reset!` (`reset$BANG$`) · `swap!` · `compare-and-set!` all present
;; after init(), `$ns` present, artifact installs 53 members. Before
;; init() the runtime is null in both postures — which is the cold window
;; the macros.js accessors document, and the blocker above.
;;
;; Every read below is LATE-BOUND through `$.$ns["vs.macros/…"]` in the
;; emitted artifact (verified in macros_boot_artifact.mjs), so there is
;; exactly one holder per name and a host-side second copy is impossible
;; by construction — which is also why a fallback cell would be wrong.
;;
;; The gensym counter is process-global by contract, same as the JS
;; holder it replaces: the eight test harnesses that called
;; `resetGensym()` for deterministic expansion output retarget to
;; `m-gensym-reset` through that same accessor.

(def m-gensym-counter (atom 1))

;; (m-gensym "expected__") → the symbol expected__<n>. Spelling is
;; byte-identical to the retired JS `gensym` (prefix + counter, counter
;; post-incremented), so a golden captured off the JS arm compares equal
;; under the gate's temp canonicalizer with no special case.
(defn m-gensym [prefix]
  (let [n (deref m-gensym-counter)]
    (reset! m-gensym-counter (+ n 1))
    (-sym (str prefix n))))

;; the reset hook. Returns nil, never the counter — callers are test
;; harnesses that discard it, and leaking the raw value would invite a
;; consumer to read state the atom owns.
(defn m-gensym-reset []
  (reset! m-gensym-counter 1)
  nil)

;; auto-par-fuse cost-model thresholds. `m-auto-par-chunk-size` SERVES
;; (flush-par-xfs derefs it; the JS holder died with macros.js);
;; `m-auto-par-min-size` stays staged — its only reader was the retired
;; fusor's cost gate. `m-auto-par-min-size-set` keeps the JS setter's
;; exact contract, including its message, because
;; auto_par_fuse_foundation_test.js asserts the throw for -1 / 'nope' /
;; NaN — proven by execution here before the wiring was backed out:
;; round-trip 1024→500→0 and all four bad inputs throwing that message.
(def m-auto-par-min-size (atom 1024))

(defn m-auto-par-size-label [-finite-num?] (str "min-size " -finite-num?))

(defn m-auto-par-min-size-get [] (deref m-auto-par-min-size))

(defn m-auto-par-min-size-set [n mode]
  (if (>= n 0)
    (do (reset! m-auto-par-min-size n) nil)
    (-throw-err "_setAutoParMinSize: n must be a non-negative finite number")))

(def m-auto-par-chunk-size (atom 1024))

(defn m-auto-par-chunk-size-get [] (deref m-auto-par-chunk-size))

;; ── small shared helpers ──────────────────────────────────────────────

;; (sym-named? f "quote") — is f the unqualified symbol with this name?
(defn sym-named? [f nm]
  (and (__vs-isSym f) (-val-eq (__vs-symName f) nm)))

;; already-quoted? — (quote x) list shape, per macros.js case_ :298/:308
(defn quoted-form? [t]
  (and (vs.form-runtime/isList t)
       (-val-eq (vs.form-runtime/formCount t) 2)
       (sym-named? (-fnth t 0) "quote")))

;; temp symbol "prefix<N>" — prefix carries the trailing "__" (JS gensym
;; call sites all pass "xxx__"), N threads per expansion from 0.
(defn tmp-sym [prefix n]
  (-sym (str prefix n)))

;; rest of a list form, as a FORM (was `form.slice(1)`; see `-tail-of`)
(defn form-tail [f]
  (-tail-of f 1))

;; ── threading arrows ──────────────────────────────────────────────────

;; (-> x (f a) g) → (g (f x a)) — macros.js thread_first :43
(defn thread-first-core [x forms]
  (let [n (vs.form-runtime/formCount forms)]
    (loop [i 0 result x]
      (if (< i n)
        (let [form (-fnth forms i)]
          (recur (+ i 1)
                 (if (vs.form-runtime/isList form)
                   (-make-list (-form-into (-vec2 (-fnth form 0) result) (form-tail form)))
                   (-list2 form result))))
        result))))
(defn expand-thread-first [x & forms] (thread-first-core x forms))

;; (->> x (f a) g) → (g (f a x)) — macros.js thread_last :56
(defn thread-last-core [x forms]
  (let [n (vs.form-runtime/formCount forms)]
    (loop [i 0 result x]
      (if (< i n)
        (let [form (-fnth forms i)]
          (recur (+ i 1)
                 (if (vs.form-runtime/isList form)
                   (-list-snoc form result)
                   (-list2 form result))))
        result))))
(defn expand-thread-last [x & forms] (thread-last-core x forms))

;; (as-> x name f1 f2) → (let [name x, name f1] f2) — macros.js as_thread :69
(defn as-thread-core [expr name forms]
  (let [n (vs.form-runtime/formCount forms)]
    (loop [i 0 bindings (-vec2 name expr)]
      (if (< i (- n 1))
        (recur (+ i 1) (-form-conj2 bindings name (-fnth forms i)))
        (-list3 (-sym "let")
                                   (-make-vector bindings)
                                   (if (> n 0) (-fnth forms (- n 1)) name))))))
(defn expand-as-thread [expr name & forms] (as-thread-core expr name forms))

;; some->/some->> share one chain builder differing only in thread position.
;; JS gensyms one temp per form from the global counter; here n threads 0,1,…
(defn some-chain [x forms thread-first?]
  (let [n (vs.form-runtime/formCount forms)]
    (loop [i 0 result x]
      (if (< i n)
        (let [form (-fnth forms i)
              tmp  (tmp-sym "some__" i)
              call (if (vs.form-runtime/isList form)
                     (if thread-first?
                       (-make-list (-form-into (-vec2 (-fnth form 0) tmp) (form-tail form)))
                       (-list-snoc form tmp))
                     (-list2 form tmp))]
          (recur (+ i 1)
                 (-list3 (-sym "let")
                   (-vec2 tmp result)
                   (-list4 (-sym "if")
                     (-list2 (-sym "nil?") tmp)
                     nil
                     call))))
        result))))

;; macros.js some_thread :79 (empty forms returns x unchanged)
(defn expand-some-thread [x & forms]
  (some-chain x forms true))

;; macros.js some_thread_last :95
(defn expand-some-thread-last [x & forms]
  (some-chain x forms false))

;; cond->/cond->> — ONE temp, rebound per clause pair in a single let
;; vector (sequential-let semantics) — macros.js cond_thread :109.
(defn cond-thread-chain [x clauses thread-first?]
  (let [n (vs.form-runtime/formCount clauses)]
    (if (not (-even? n))
      (-throw-err (if thread-first?
                       "cond-> requires even number of clauses"
                       "cond->> requires even number of clauses"))
      (let [tmp (tmp-sym "cond__" 0)]
        (loop [i 0 bindings (-vec2 tmp x)]
          (if (< i n)
            (let [test (-fnth clauses i)
                  form (-fnth clauses (+ i 1))
                  call (if (vs.form-runtime/isList form)
                         (if thread-first?
                           (-make-list (-form-into (-vec2 (-fnth form 0) tmp) (form-tail form)))
                           (-list-snoc form tmp))
                         (-list2 form tmp))]
              (recur (+ i 2)
                     (-form-conj2 bindings tmp (-list4 (-sym "if") test call tmp))))
            (-list3 (-sym "let") (-make-vector bindings) tmp)))))))

(defn expand-cond-thread [x & clauses]
  (cond-thread-chain x clauses true))

(defn expand-cond-thread-last [x & clauses]
  (cond-thread-chain x clauses false))

;; ── conditionals ──────────────────────────────────────────────────────

;; (when test & body) → (if test (do & body)) — macros.js when_ :144
(defn when-core [test body]
  (-list3 (-sym "if") test
    (-make-list (-acc-into (-acc1 (-sym "do")) body))))
(defn expand-when [test & body] (when-core test body))

;; macros.js when_not :149
(defn when-not-core [test body]
  (-list3 (-sym "if")
    (-list2 (-sym "not") test)
    (-make-list (-acc-into (-acc1 (-sym "do")) body))))
(defn expand-when-not [test & body] (when-not-core test body))

;; (when-let [x expr] & body) → (let [x expr] (when x & body)) — :155
;; Core takes body as a JS array so when-first can chain without apply.
(defn when-let-core [bindings body]
  (if (not (and (vs.form-runtime/isVector bindings) (-val-eq (vs.form-runtime/formCount bindings) 2)))
    (-throw-err "when-let requires a vector of 2 forms")
    (-list3 (-sym "let") bindings
      (-make-list (-form-into (-vec2 (-sym "when") (-fnth bindings 0)) body)))))

(defn expand-when-let [bindings & body]
  (when-let-core bindings body))

;; (lazy-seq & body) → (lazy-seq* (fn* [] & body)) — :164
;; The expansion stays lazy: realizing the body at once would hang an infinite seq (S8, 2026-09-26, which
;; measured `(first (lazy-seq [1 2]))` → `RUN-TRIP … lazy-seq*` in a LINKED PROGRAM). Served since
;; 2026-09-26 (L-LAZYSEQ): core.vs `lazy-seq*` builds the delayed carrier (an 'LZSQ' slab frame, realized
;; once by `vs--carrier-head`), `lazy-seq*` is a roster core name (core_vars.vs), and the program's seq rows
;; route the carrier (program-runtime.wat, the L-LAZYSEQ block). `iterate`, `(range)`, `repeatedly` and
;; `delay` are rows of their own and still trip as S8 measured (not this unit).
(defn lazy-seq-core [body]
  (-list2 (-sym "lazy-seq*")
    (-make-list (-form-into (-vec2 (-sym "fn*") (-vec0)) body))))
(defn expand-lazy-seq [& body] (lazy-seq-core body))

;; (when-first [x coll] & body) → when-let with (first coll) — :171
;; (JS calls when_let directly; the when-let-core sibling call mirrors that.)
(defn when-first-core [bindings body]
  (if (not (and (vs.form-runtime/isVector bindings) (-val-eq (vs.form-runtime/formCount bindings) 2)))
    (-throw-err "when-first requires a vector of 2 forms")
    (when-let-core
      (-vec2 (-fnth bindings 0)
        (-list2 (-sym "first") (-fnth bindings 1)))
      body)))
(defn expand-when-first [bindings & body] (when-first-core bindings body))

;; (when-some [x expr] & body) → (let [x expr] (if (some? x) (do & body))) — :180
(defn when-some-core [bindings body]
  (if (not (and (vs.form-runtime/isVector bindings) (-val-eq (vs.form-runtime/formCount bindings) 2)))
    (-throw-err "when-some requires a vector of 2 forms")
    (-list3 (-sym "let") bindings
      (-list3 (-sym "if")
        (-list2 (-sym "some?") (-fnth bindings 0))
        (-make-list (-acc-into (-acc1 (-sym "do")) body))))))
(defn expand-when-some [bindings & body] (when-some-core bindings body))

;; (if-not test then else?) — 2-vs-3-arity split mirrors the JS
;; `else_ !== undefined` check under the applyMacro spread call — :190.
;; Reader forms never contain JS undefined, so arity IS the check.
(defn- -if-not2 [test then]
  (-list3 (-sym "if") (-list2 (-sym "not") test) then))
(defn- -if-not3 [test then else]
  (-list4 (-sym "if") (-list2 (-sym "not") test) then else))
;; The multi-arity `expand-if-not` stays EXACTLY as the JS registry applies
;; it; only the in-module dispatch below calls the fixed-arity siblings. A
;; multi-arity member (manifest memberSigs "m") still host-calls at every
;; call site, the same way a rest parameter does.
(defn expand-if-not
  ([test then] (-if-not2 test then))
  ([test then else] (-if-not3 test then else)))

;; (if-let [x expr] then else?) — :198. JS passes undefined else → nil
;; else-form; both arities normalize exactly as the JS body does.
(defn if-let-core [bindings then else tmp-prefix some-check?]
  (if (not (and (vs.form-runtime/isVector bindings) (-val-eq (vs.form-runtime/formCount bindings) 2)))
    (-throw-err (if some-check?
                     "if-some requires a vector of 2 forms"
                     "if-let requires a vector of 2 forms"))
    (let [tmp (tmp-sym tmp-prefix 0)]
      (-list3 (-sym "let")
        (-vec2 tmp (-fnth bindings 1))
        (-list4 (-sym "if")
          (if some-check?
            (-list2 (-sym "some?") tmp)
            tmp)
          (-list3 (-sym "let")
            (-vec2 (-fnth bindings 0) tmp)
            then)
          else)))))

(defn expand-if-let
  ([bindings then] (if-let-core bindings then nil "if_let__" false))
  ([bindings then else] (if-let-core bindings then else "if_let__" false)))

(defn expand-if-some
  ([bindings then] (if-let-core bindings then nil "if_some__" true))
  ([bindings then else] (if-let-core bindings then else "if_some__" true)))

;; (cond & clauses) → nested if; :else keyword short-circuits — :224
(defn cond-chain [clauses i n]
  (let [test (-fnth clauses i)
        then (-fnth clauses (+ i 1))]
    (if (and (__vs-isKeyword test) (-val-eq (.-name test) "else"))
      then
      (if (>= (+ i 2) n)
        (-list3 (-sym "if") test then)
        (-list4 (-sym "if") test then
                                   (cond-chain clauses (+ i 2) n))))))

(defn cond-core [clauses]
  (let [n (vs.form-runtime/formCount clauses)]
    (if (-val-eq n 0)
      nil
      (if (not (-even? n))
        (-throw-err "cond requires even number of forms")
        (cond-chain clauses 0 n)))))
(defn expand-cond [& clauses] (cond-core clauses))

;; (condp pred expr & clauses) — one temp up front — :243/:250
(defn condp-body [pred tmp clauses i n]
  (if (>= i n)
    (-list2 (-sym "throw")
      (-list3 (-sym "new") (-sym "js/Error")
                                 "No matching clause in condp"))
    (if (-val-eq i (- n 1))
      (-fnth clauses i)
      (-list4 (-sym "if")
        (-list3 pred (-fnth clauses i) tmp)
        (-fnth clauses (+ i 1))
        (condp-body pred tmp clauses (+ i 2) n)))))

(defn condp-core [pred expr clauses]
  (let [tmp (tmp-sym "condp__" 0)]
    (-list3 (-sym "let")
      (-vec2 tmp expr)
      (condp-body pred tmp clauses 0 (vs.form-runtime/formCount clauses)))))
(defn expand-condp [pred expr & clauses] (condp-core pred expr clauses))

;; (case e & clauses) — quote-normalizing equality chain — :273
(defn case-eq [tmp t]
  (if (quoted-form? t)
    (-list3 (-sym "=") tmp t)
    (-list3 (-sym "=") tmp
                               (-list2 (-sym "quote") t))))

(defn case-alts [tmp test]
  (let [n (vs.form-runtime/formCount test)]
    (loop [j 0 alts (-vec0)]
      (if (< j n)
        (recur (+ j 1) (-form-conj alts (case-eq tmp (-fnth test j))))
        alts))))

(defn case-chain [pairs i np dflt tmp]
  (if (>= i np)
    dflt
    (let [test   (-fnth pairs i)
          result (-fnth pairs (+ i 1))
          cnd (if (vs.form-runtime/isList test)
                (if (-val-eq (vs.form-runtime/formCount test) 0)
                  false
                  (let [alts (case-alts tmp test)]
                    (if (-val-eq (vs.form-runtime/formCount alts) 1)
                      (-fnth alts 0)
                      (-make-list (-acc-into (-acc1 (-sym "or")) alts)))))
                (case-eq tmp test))]
      (-list4 (-sym "if") cnd result
                                 (case-chain pairs (+ i 2) np dflt tmp)))))

(defn case-core [e clauses]
  (let [tmp (tmp-sym "case__" 0)
        n   (vs.form-runtime/formCount clauses)
        odd (not (-even? n))
        np  (if odd (- n 1) n)
        dflt (if odd
               (-fnth clauses (- n 1))
               (-list2 (-sym "throw")
                 (-list3 (-sym "new") (-sym "js/Error")
                                            "No matching clause in case")))]
    (-list3 (-sym "let")
      (-vec2 tmp e)
      (case-chain clauses 0 np dflt tmp))))
(defn expand-case [e & clauses] (case-core e clauses))

;; ── boolean chains — one fresh temp per recursion level (n threads) ───

;; macros.js and_ :322
(defn and-chain [forms i n]
  (if (-val-eq (- (vs.form-runtime/formCount forms) i) 1)
    (-fnth forms i)
    (let [tmp (tmp-sym "and__" n)]
      (-list3 (-sym "let")
        (-vec2 tmp (-fnth forms i))
        (-list4 (-sym "if") tmp
                                   (and-chain forms (+ i 1) (+ n 1))
                                   tmp)))))

(defn and-core [forms]
  (let [n (vs.form-runtime/formCount forms)]
    (if (-val-eq n 0) true (and-chain forms 0 0))))
(defn expand-and [& forms] (and-core forms))

;; macros.js or_ :331
(defn or-chain [forms i n]
  (if (-val-eq (- (vs.form-runtime/formCount forms) i) 1)
    (-fnth forms i)
    (let [tmp (tmp-sym "or__" n)]
      (-list3 (-sym "let")
        (-vec2 tmp (-fnth forms i))
        (-list4 (-sym "if") tmp tmp
                                   (or-chain forms (+ i 1) (+ n 1)))))))

(defn or-core [forms]
  (let [n (vs.form-runtime/formCount forms)]
    (if (-val-eq n 0) nil (or-chain forms 0 0))))
(defn expand-or [& forms] (or-core forms))

;; ── comparison chains — `<` `<=` `>` `>=` `=` `not=` off two operands ──
;;
;; THE SIMD WALL (w9 lane wall-simd-le, 2026-09-27). A value-position
;; comparison reaches the link as a call-by-name that answers a BOOLEAN:
;; program-runtime.wat's `$sv_cmpname` renames `<` `>` `<=` `>=` to
;; `vs--lt` / `vs--gt` / `vs--le` / `vs--ge` and `$sv_eqname` renames `=` /
;; `not=` to `vs--eq` / `vs--neq`, whatever the operand count, and every
;; `prog:vs--*` leg takes exactly two operands; an `if` test's inline compare
;; takes two as well. So transpile.vs's lane check `(<= 0 i 31)` found no
;; arity-3 target and threw the name — the suite's
;; `WALLED(run: form 297 vs--le)`. MEASURED on the landed `e2101c4c`: all six
;; names trip the same way at arity 1 and at arities 3-4, and `(if (< 1 2 3) …)`
;; trips on `<` itself.
;;
;; The fix is a desugar, not an n-ary leg: a leg is a CALL, wasm evaluates
;; every argument before a call, and `(< 1 0 (f))` would then run `(f)`. The
;; chain reads left to right and stops at the first false pair:
;;   (<= a b c)     -> (and (<= a b) (<= b c))
;;   (< a (f) c d)  -> (let [cmp__0 (f)] (and (< a cmp__0) (< cmp__0 c) (< c d)))
;;   (< a b (f))    -> (and (< a b) (let [cmp__0 (f)] (< b cmp__0)))
;; A symbol or a literal operand is read in place; any other operand is bound
;; ONCE, by a `let` opened only after every earlier pair held, so it runs once
;; and never after a false pair. `not=` negates the whole `=` chain —
;; Clojure's `(not (apply = …))`, not a pairwise not=. Arity 1 is Clojure's
;; too: the operand runs and the answer is `true` (`false` for not=). The
;; two-operand form is the legs' own and is NOT an expansion, and neither is
;; the empty one: `builtin-macro-form?` (below `builtin-macro-name?`) keeps
;; the analyzer off both, since re-analyzing a form that is its own expansion
;; would recurse. Temps number per expansion from 0, as `and` / `or` do.

;; the six names this family answers
(defn- -cmp-name? [name]
  (cond
    (-val-eq name "<") true     (-val-eq name "<=") true
    (-val-eq name ">") true     (-val-eq name ">=") true
    (-val-eq name "=") true     (-val-eq name "not=") true
    :else false))

;; an operand read in place: a symbol or a literal. Anything else is bound.
(defn- -cmp-inline? [x]
  (if (__vs-isSym x)
    true
    (if (-num? x)
      true
      (if (__vs-isKeyword x)
        true
        (if (__vs-isStr x) true (-nil-or-bool? x))))))

;; clauses (a list FORM) -> the lone clause, or (and c1 c2 …)
(defn- -cmp-and [cs]
  (if (-val-eq (vs.form-runtime/formCount cs) 1)
    (-fnth cs 0)
    (-list-cons (-sym "and") cs)))

;; the clauses for the pairs from operand j on, as a list FORM. `p` reads
;; operand j-1 (the symbol, the literal, or its temp); `n` numbers the next
;; temp. A bound operand ends the list: its `let` holds its own pair and
;; every pair after it.
(defn compare-clauses [op xs j p n]
  (let [x (-fnth xs j)
        last? (-val-eq j (- (vs.form-runtime/formCount xs) 1))]
    (if (-cmp-inline? x)
      (let [c (-list3 op p x)]
        (if last? (-list1 c) (-list-cons c (compare-clauses op xs (+ j 1) x n))))
      (let [t (tmp-sym "cmp__" n)
            c (-list3 op p t)
            body (if last? c (-cmp-and (-list-cons c (compare-clauses op xs (+ j 1) t (+ n 1)))))]
        (-list1 (-list3 (-sym "let") (-vec2 t x) body))))))

;; three or more operands under the head symbol `op`: the first operand is
;; read in place or bound, then the chain from the second
(defn compare-chain [op xs]
  (let [x0 (-fnth xs 0)]
    (if (-cmp-inline? x0)
      (-cmp-and (compare-clauses op xs 1 x0 0))
      (let [t (tmp-sym "cmp__" 0)]
        (-list3 (-sym "let") (-vec2 t x0) (-cmp-and (compare-clauses op xs 1 t 1)))))))

;; the family's expander. Operand counts 0 and 2 answer the form itself —
;; the analyzer never routes them here (`builtin-macro-form?`).
(defn compare-core [name form]
  (let [xs (form-tail form)
        n (vs.form-runtime/formCount xs)]
    (if (-val-eq n 1)
      (-list3 (-sym "do") (-fnth xs 0) (if (-val-eq name "not=") false true))
      (if (< n 3)
        form
        (if (-val-eq name "not=")
          (-list2 (-sym "not") (-list-cons (-sym "=") xs))
          (compare-chain (-fnth form 0) xs))))))

;; ── definition forms (family F1) ──────────────────────────────────────

;; append one element to a FORM, returning a FORM (was `.concat` over the
;; `-arr` JS-array helper, both retired by M9 u5's accumulator vocabulary)
(defn arr-push [a x]
  (-form-conj a x))

;; wrap each element of a form in (assert x) — macros.js defn_ :75,:92
(defn assert-each [v]
  (let [n (vs.form-runtime/formCount v)]
    (loop [i 0 acc (-vec0)]
      (if (< i n)
        (recur (+ i 1)
               (arr-push acc (-list2 (-sym "assert") (-fnth v i))))
        acc))))

;; (do & forms) unless forms is exactly one, in which case that one form
;; — the `body.length === 1 ? body[0] : (do …)` shape, used everywhere.
(defn one-or-do [forms]
  (if (-val-eq (vs.form-runtime/formCount forms) 1)
    (-fnth forms 0)
    (-make-list (-acc-into (-acc1 (-sym "do")) forms))))

;; unqualified keyword named nm? — `isKeyword(k) && k.name===nm && !k.ns`
(defn kw-named? [k nm]
  (and (__vs-isKeyword k) (-val-eq (.-name k) nm) (nil? (.-ns k))))

;; docstring then attr-map, each optional — macros.js defn_ :51-58.
;; (`doc`/`meta` are captured and never read on the JS arm; only the
;; SLICING is observable, so only the slicing is ported.)
(defn defn-strip-doc-meta [bodies]
  (let [b1 (if (__vs-isStr (-fnth bodies 0)) (-tail-of bodies 1) bodies)]
    (if (__vs-isMap (-fnth b1 0)) (-tail-of b1 1) b1)))

;; every :pre condition in the cond map, each already wrapped in (assert …)
(defn defn-pre-asserts [cond-map]
  (let [n (vs.form-runtime/formCount cond-map)]
    (loop [ci 0 acc (-vec0)]
      (if (< ci (- n 1))
        (let [k (-fnth cond-map ci)
              v (-fnth cond-map (+ ci 1))]
          (recur (+ ci 2)
                 (if (and (kw-named? k "pre") (vs.form-runtime/isVector v))
                   (-form-into acc (assert-each v))
                   acc)))
        acc))))

;; the :post condition vector. LAST match wins — the JS arm assigns
;; (`postAsserts = v`) rather than appending, and a cond map may repeat
;; the key; the .vs arm must lose the earlier one the same way.
(defn defn-post-conds [cond-map]
  (let [n (vs.form-runtime/formCount cond-map)]
    (loop [ci 0 acc (-vec0)]
      (if (< ci (- n 1))
        (let [k (-fnth cond-map ci)
              v (-fnth cond-map (+ ci 1))]
          (recur (+ ci 2)
                 (if (and (kw-named? k "post") (vs.form-runtime/isVector v)) v acc)))
        acc))))

;; body with a leading {:pre […] :post […]} map lowered to asserts.
;; Both empty => the map was some OTHER map and stays as body form 0.
(defn defn-cond-body [body]
  (if (or (-val-eq (vs.form-runtime/formCount body) 0) (not (__vs-isMap (-fnth body 0))))
    body
    (let [cond-map (-fnth body 0)
          pre      (defn-pre-asserts cond-map)
          post     (defn-post-conds cond-map)]
      (if (and (-val-eq (vs.form-runtime/formCount pre) 0) (-val-eq (vs.form-runtime/formCount post) 0))
        body
        (let [b1 (-form-into-from pre body 1)]
          (if (-val-eq (vs.form-runtime/formCount post) 0)
            b1
            ;; (let [% (do …body)] (assert p1) … %)
            (-vec1 (-make-list
                (-form-into (-vec2 (-sym "let")
                              (-vec2 (-sym "%") (one-or-do b1))) (arr-push (assert-each post) (-sym "%")))))))))))

;; shared by defn and defn- (^:private is a no-op — marker-string symbols
;; carry no metadata, macros.js defn_private :115).
(defn defn-core [name bodies]
  (let [b    (defn-strip-doc-meta bodies)
        head (-fnth b 0)]
    (if (vs.form-runtime/isVector head)
      (let [body (defn-cond-body (-tail-of b 1))]
        (-list3 (-sym "def") name
          (-list4 (-sym "fn") name head
                                     (one-or-do body))))
      (if (vs.form-runtime/isList head)
        (-list3 (-sym "def") name
          (-make-list (-acc-into (-acc2 (-sym "fn") name) b)))
        (-throw-err "defn expects parameter vector or arity list")))))

(defn expand-defn [name & rest] (defn-core name rest))
(defn expand-defn-private [name & rest] (defn-core name rest))

;; (defonce name expr) → (def name expr) — macros.js defonce_ :121
(defn expand-defonce [name expr]
  (-list3 (-sym "def") name expr))

;; (doto x (f a) g) → (let [t x] (f t a) (g t) t) — macros.js doto_ :129
(defn doto-core [x forms]
  (let [tmp (tmp-sym "doto__" 0)
        n   (vs.form-runtime/formCount forms)]
    (loop [i 0 calls (-vec0)]
      (if (< i n)
        (let [form (-fnth forms i)]
          (recur (+ i 1)
                 (arr-push calls
                   (if (vs.form-runtime/isList form)
                     (-make-list (-form-into (-vec2 (-fnth form 0) tmp) (form-tail form)))
                     (-list2 form tmp)))))
        (-make-list (-form-into (-vec2 (-sym "let") (-vec2 tmp x)) (arr-push calls tmp)))))))
(defn expand-doto [x & forms] (doto-core x forms))

;; (dotimes [i n] & body) — macros.js dotimes_ :141
(defn dotimes-core [bindings body]
  (if (not (and (vs.form-runtime/isVector bindings) (-val-eq (vs.form-runtime/formCount bindings) 2)))
    (-throw-err "dotimes requires a vector of 2 forms")
    (let [i    (-fnth bindings 0)
          nf   (-fnth bindings 1)
          nsym (tmp-sym "n__" 0)]
      (-list3 (-sym "let") (-vec2 nsym nf)
        (-list3 (-sym "loop") (-vec2 i 0)
          (-make-list (-form-into (-vec2 (-sym "when")
                        (-list3 (-sym "<") i nsym)) (arr-push body
              (-list2 (-sym "recur")
                (-list2 (-sym "inc") i)))))))))) 
(defn expand-dotimes [bindings & body] (dotimes-core bindings body))

;; (comment & body) → nil — macros.js comment_ :156
(defn expand-comment [& _body] nil)

;; (assert expr) / (assert expr msg) — macros.js assert_ :161.
;; The default arm is selected by JS truthiness of msg, not nil-ness.
(defn expand-assert [expr msg]
  (-list3 (-sym "assert*") expr
    (if (-truthy? msg)
      msg
      (-list3 (-sym "str") "Assert failed: "
        (-list2 (-sym "pr-str")
          (-list2 (-sym "quote") expr))))))

;; (declare a b c) → (do (def a) (def b) (def c)) — macros.js declare_ :579
(defn declare-core [names]
  (let [n (vs.form-runtime/formCount names)]
    (if (-val-eq n 0)
      nil
      (let [defs (loop [i 0 acc (-vec0)]
                   (if (< i n)
                     (recur (+ i 1)
                            (arr-push acc (-list2 (-sym "def") (-fnth names i))))
                     acc))]
        (if (-val-eq n 1)
          (-fnth defs 0)
          (-make-list (-acc-into (-acc1 (-sym "do")) defs)))))))
(defn expand-declare [& names] (declare-core names))

;; (bound-fn name? [args] body) → (bound-fn* (fn …)) — macros.js :547
(defn bound-fn-core [rest]
  (-list2 (-sym "bound-fn*")
    (-make-list (-acc-into (-acc1 (-sym "fn")) rest))))
(defn expand-bound-fn [& rest] (bound-fn-core rest))

;; qualified name string for a binding symbol — macros.js binding_ :3560
(defn binding-name [v]
  (if (__vs-isSym v)
    (if (nil? (__vs-symNs v))
      (__vs-symName v)
      (str (__vs-symNs v) "/" (__vs-symName v)))
    (str v)))

;; (binding [*v* val …] & body) → try/finally push/pop — macros.js :3552
(defn binding-core [bindings body]
  (if (not (and (vs.form-runtime/isVector bindings)
                (-even? (vs.form-runtime/formCount bindings))))
    (-throw-err "binding requires a vector of even number of forms")
    (let [n     (vs.form-runtime/formCount bindings)
          pairs (loop [i 0 acc (-vec0)]
                  (if (< i n)
                    (recur (+ i 2)
                           (-form-conj2 acc (binding-name (-fnth bindings i))
                                        (-fnth bindings (+ i 1))))
                    acc))]
      (-list3 (-sym "try")
        (-list3 (-sym "do")
          (-list2 (-sym "push-thread-bindings")
            (-make-list (-acc-into (-acc1 (-sym "hash-map")) pairs)))
          (one-or-do body))
        (-list2 (-sym "finally")
          (-list1 (-sym "pop-thread-bindings")))))))
(defn expand-binding [bindings & body] (binding-core bindings body))

;; (time expr) → (time* (fn* [] expr)) — macros.js BUILTIN_MACROS :3482
(defn expand-time [expr]
  (-list2 (-sym "time*")
    (-list3 (-sym "fn*")
                               (-vec0)
                               expr)))

;; (async done & body) → (let [done (fn [] nil)] & body) — :3531
(defn async-core [done body]
  (-make-list (-form-into (-vec2 (-sym "let")
                (-vec2 done
                  (-list3 (-sym "fn")
                                             (-vec0)
                                             nil))) body)))
(defn expand-async [done & body] (async-core done body))

;; auto-par-fuse escape valve + diagnostic — macros.js :3523-3524
(defn expand-no-fuse [e] e)

(defn expand-auto-explain [e]
  (-list2 (-sym "quote") e))

;; ── comprehensions (family F2) ────────────────────────────────────────

;; keyword named nm, IGNORING ns — buildForLoops tests `item.name === 'x'`
;; with no ns guard, unlike defn's :pre/:post. Byte-exactness needs both.
(defn kw-name-is? [k nm]
  (and (__vs-isKeyword k) (-val-eq (.-name k) nm)))

;; nested loop/let/when forest for for/doseq bindings — macros.js
;; buildForLoops :202. `depth` replaces the JS global gensym counter: each
;; REGULAR binding consumes one seq__ temp and modifiers consume none, so
;; the count of regular bindings seen so far IS the JS counter's offset,
;; and the two arms agree after temp canonicalization.
(defn build-for-loops [bindings i inner depth]
  (if (>= i (vs.form-runtime/formCount bindings))
    inner
    (let [item (-fnth bindings i)]
      (if (or (kw-name-is? item "when") (kw-name-is? item "while"))
        ;; :when / :while at modifier position both gate with (when pred …)
        (-list3 (-sym "when") (-fnth bindings (+ i 1))
          (build-for-loops bindings (+ i 2) inner depth))
        (if (kw-name-is? item "let")
          (-list3 (-sym "let") (-fnth bindings (+ i 1))
            (build-for-loops bindings (+ i 2) inner depth))
          ;; regular binding: sym coll
          (let [coll    (-fnth bindings (+ i 1))
                seq-sym (tmp-sym "seq__" depth)
                n       (vs.form-runtime/formCount bindings)
                ;; :while clauses that IMMEDIATELY follow gate the recur, so
                ;; they can terminate the loop — not just the body
                preds   (loop [j (+ i 2) acc (-vec0)]
                          (if (and (< (+ j 1) n) (kw-name-is? (-fnth bindings j) "while"))
                            (recur (+ j 2) (arr-push acc (-fnth bindings (+ j 1))))
                            acc))
                j       (+ (+ i 2) (* 2 (vs.form-runtime/formCount preds)))
                rest    (build-for-loops bindings j inner (+ depth 1))
                recur-f (-list3 (-sym "do") rest
                          (-list2 (-sym "recur")
                            (-list2 (-sym "next") seq-sym)))
                gated   (if (-val-eq (vs.form-runtime/formCount preds) 0)
                          recur-f
                          (-list3 (-sym "when")
                            (if (-val-eq (vs.form-runtime/formCount preds) 1)
                              (-fnth preds 0)
                              (-make-list (-form-into (-vec1 (-sym "and")) preds)))
                            recur-f))]
            (-list3 (-sym "loop")
              (-vec2 seq-sym (-list2 (-sym "seq") coll))
              (-list3 (-sym "when") seq-sym
                (-list3 (-sym "let")
                  (-vec2 item (-list2 (-sym "first") seq-sym))
                  gated)))))))))

;; (for [bindings] body) → volatile accumulator — macros.js for_ :183.
;; acc__ is minted BEFORE the seq__ temps on the JS arm too (gensym order),
;; so first-appearance canonicalization pairs them.
(defn expand-for [bindings body]
  (if (not (vs.form-runtime/isVector bindings))
    (-throw-err "for requires a vector of bindings")
    (let [acc (tmp-sym "acc__" 0)]
      (-list4 (-sym "let")
        (-vec2 acc (-list2 (-sym "volatile!")
                                         (-vec0)))
        (build-for-loops bindings 0
          (-list4 (-sym "vswap!") acc (-sym "conj") body)
          0)
        (-list2 (-sym "deref") acc)))))

;; (doseq [bindings] & body) → same forest, for side effects — :269
(defn doseq-core [bindings body]
  (if (not (vs.form-runtime/isVector bindings))
    (-throw-err "doseq requires a vector of bindings")
    (-list3 (-sym "do")
      (build-for-loops bindings 0 (one-or-do body) 0)
      nil)))
(defn expand-doseq [bindings & body] (doseq-core bindings body))

;; ── multimethods, records, protocols (family F3) ──────────────────────

;; (defmulti name dispatch-fn) — a KEYWORD dispatch becomes a lookup fn
;; — macros.js defmulti_ :285
(defn expand-defmulti [name dispatch-fn]
  (-list3 (-sym "def") name
    (-list3 (-sym "defmulti-create")
      (if (__vs-isSym name) (__vs-symName name) (str name))
      (if (__vs-isKeyword dispatch-fn)
        (-list3 (-sym "fn")
          (-vec1 (-sym "x__dispatch"))
          (-list2 dispatch-fn (-sym "x__dispatch")))
        dispatch-fn))))

;; (defmethod name dispatch-val [params] body…) — macros.js defmethod_ :299
(defn defmethod-core [name dispatch-val rest]
  (-list4 (-sym "defmethod-add") name dispatch-val
    (-make-list (-acc-into (-acc1 (-sym "fn")) rest))))
(defn expand-defmethod [name dispatch-val & rest] (defmethod-core name dispatch-val rest))

;; symbols of a field vector, in order (non-symbols dropped)
(defn field-syms [fields]
  (let [n (vs.form-runtime/formCount fields)]
    (loop [i 0 acc (-vec0)]
      (if (< i n)
        (let [f (-fnth fields i)]
          (recur (+ i 1) (if (__vs-isSym f) (arr-push acc f) acc)))
        acc))))

;; (defrecord Point [x y]) → deftype + ->Point + map->Point — :316
(defn defrecord-core [name fields rest]
  (if (not (__vs-isSym name))
    (-throw-err "defrecord requires a symbol name")
    (if (not (vs.form-runtime/isVector fields))
      (-throw-err "defrecord requires a field vector")
      (let [type-name (__vs-symName name)
            fsyms     (field-syms fields)
            nf        (vs.form-runtime/formCount fsyms)
            ctor      (-sym (str type-name "."))
            msym      (tmp-sym "m__" 0)
            map-args  (loop [i 0 acc (-vec0)]
                        (if (< i nf)
                          (recur (+ i 1) (arr-push acc
                            (-list3 (-sym "get") msym
                              (-kw (__vs-symName (-fnth fsyms i))))))
                          acc))]
        ;; 2026-09-26 (S8): no `->Name` here — the deftype this expands to defines it (the wasm
        ;; leg's lowering, expand-deftype-leg), and a second def of the same var in one program is
        ;; two members of one name.
        (-list3 (-sym "do")
          (-make-list (-form-into (-vec3 (-sym "deftype") name fields) rest))
          (-list4 (-sym "defn") (-sym (str "map->" type-name))
            (-vec1 msym)
            (-make-list (-acc-into (-acc1 ctor) map-args))))))))
(defn expand-defrecord [name fields & rest] (defrecord-core name fields rest))

;; (extend-protocol P Type (m [this] …) …) → one extend-type per Type
;; — macros.js extend_protocol_ :356
(defn extend-protocol-core [protocol-name args]
  (if (not (__vs-isSym protocol-name))
    (-throw-err "extend-protocol requires a protocol name")
    (let [n (vs.form-runtime/formCount args)
          forms
          (loop [i 0 acc (-vec0)]
            (if (>= i n)
              acc
              (let [tsym (-fnth args i)]
                (if (not (__vs-isSym tsym))
                  (recur (+ i 1) acc)
                  ;; methods run until the next bare symbol (next type) or end
                  (let [head (-vec3 (-sym "extend-type") tsym protocol-name)
                        step (loop [k (+ i 1) ms head]
                               (if (and (< k n) (vs.form-runtime/isList (-fnth args k)))
                                 (recur (+ k 1) (arr-push ms (-fnth args k)))
                                 (-vec2 k ms)))]
                    (recur (-fnth step 0)
                           (arr-push acc (-make-list (-fnth step 1)))))))))]
      (let [nf (vs.form-runtime/formCount forms)]
        (if (-val-eq nf 0) nil
          (if (-val-eq nf 1) (-fnth forms 0)
            (-make-list (-acc-into (-acc1 (-sym "do")) forms))))))))
(defn expand-extend-protocol [protocol-name & args] (extend-protocol-core protocol-name args))

;; ══ THE WASM LEG'S TYPES AND PROTOCOLS (2026-09-26, S8) ═══════════════════════════════════════════
;; The analyzer lowered deftype / defprotocol / extend-type to property calls on the JS runtime object
;; `$` (`$.deftype`, `$.defprotocol` + a `js*` dispatch body, `$.extend_type`) — registries that lived in
;; the deleted JS runtime. Nothing on the wasm leg serves them. MEASURED on the base fixed point
;; cf09c12b: a defprotocol form gaps the emit (`V 9 0 3649 vs.jit-wasm/__vs-w-gap`, compiler_bugs_test);
;; `(deftype T [a])` and `(defrecord P [x y])` trip `RUN-TRIP form 1 deftype`. These expanders lower
;; the three forms to ordinary .vs; the analyzer's specials call them and analyze the result.
;;   an instance = a map {:vs-type "<ns>/<T>" :<field> v …}, built by `<T>--vs-new` — `(T. …)`,
;;                 `(new T …)` and `->T` all reach it; `(:f x)` reads it, and so does `(.-f x)` (the
;;                 analyzer's property rule, vs--prop-get-node);
;;   a type      = its key string: `(def T "<ns>/<T>")`;
;;   a protocol  = an atom {"<method>" {<type-key> impl}} and one dispatch defn per method over
;;                 `<P>--vs-fn`, which keys on the value (a map's :vs-type, else "string" "number"
;;                 "boolean" "nil" "function" "object") and falls back to "default";
;;   extend-type = one swap! per method.
;; Rule 11: the registry is an atom — slab-resident, one value for every thread.
(defn- -leg-field-names [fields]      ;; the field NAMES of a field vector (metadata dropped, as defrecord does)
  (let [n (vs.form-runtime/formCount fields)]
    (loop [i 0 acc (-vec0)]
      (if (< i n)
        (let [f (-fnth fields i)]
          (recur (+ i 1) (if (__vs-isSym f) (arr-push acc (__vs-symName f)) acc)))
        acc))))
;; a MAP-literal form of flat k v items. Not `(hash-map k v …)`: a call of more than a few arguments
;; gaps the emit on this leg (MEASURED: `(hash-map :a s … :f s)`, 12 args, `V 1 0 1889 vs.jit-wasm/__vs-w-gap`;
;; a 6-entry map literal compiles and runs).
(defn- -make-map [items] (vs.reader-host/makeMap (-as-accum items)))
(defn- -leg-syms [names]              ;; a fresh accumulator of symbols, one per name
  (let [n (vs.form-runtime/formCount names)]
    (loop [i 0 acc (-acc0)]
      (if (< i n) (recur (+ i 1) (-acc-push acc (-sym (-fnth names i)))) acc))))

;; (deftype T [f …] P (m [this] …) …) in ns `qname`'s namespace →
;;   (do (def T "<qname>")
;;       (defn T--vs-new [f …] {:vs-type "<qname>" :f f …})
;;       (defn ->T [f …] (T--vs-new f …))
;;       (extend-type T P (m [this] …) …))          ;; only when impls are given
(defn expand-deftype-leg [qname tname form]
  (let [impls (-tail-of form 3)
        names (-leg-field-names (-fnth form 2))
        n     (vs.form-runtime/formCount names)
        ctor  (-sym (str tname "--vs-new"))
        kvs   (loop [i 0 acc (-acc2 (-kw "vs-type") qname)]
                (if (< i n)
                  (recur (+ i 1) (-acc-push (-acc-push acc (-kw (-fnth names i))) (-sym (-fnth names i))))
                  acc))
        forms (-acc4 (-sym "do")
                     (-list3 (-sym "def") (-sym tname) qname)
                     (-list4 (-sym "defn") ctor (-make-vector (-leg-syms names)) (-make-map kvs))
                     (-list4 (-sym "defn") (-sym (str "->" tname)) (-make-vector (-leg-syms names))
                             (-make-list (-acc-into (-acc1 ctor) (-make-vector (-leg-syms names))))))]
    (-make-list
      (if (> (vs.form-runtime/formCount impls) 0)
        (-acc-push forms (-make-list (-acc-into (-acc2 (-sym "extend-type") (-sym tname)) impls)))
        forms))))

;; a fresh accumulator [this a1__ … a<ar-1>__] — a dispatch defn's params, and its call's args
(defn- -leg-params [this ar]
  (loop [q 1 a (-acc1 this)]
    (if (< q ar) (recur (+ q 1) (-acc-push a (-sym (str "a" q "__")))) a)))

;; (defprotocol P (m [this] …) (m2 [this a] [this a b]) …) in ns `qname`'s namespace →
;;   (do (def P (atom (hash-map)))
;;       (defn P--vs-fn [m this]
;;         (let [t (get (deref P) m)]
;;           (or (get t (cond (map? this) (get this :vs-type) (string? this) "string" … :else "object"))
;;               (get t "default")
;;               (throw (ex-info (str "No implementation of method: " m " of protocol: <qname>") {})))))
;;       (defn m [this] ((P--vs-fn "m" this) this))                     ;; one signature: its arity
;;       (defn m2 [this & args] (apply (P--vs-fn "m2" this) this args))  ;; several: variadic
;;       …)
;; (a multi-arity defn does not run in a linked program on this leg — MEASURED `RUN-TRIP … g2` for
;; `(defn g2 ([a] …) ([a b] …))` — so several signatures dispatch through one variadic defn.)
(defn expand-defprotocol-leg [qname pname form]
  (let [sigs  (-tail-of form 2)
        fnm   (-sym (str pname "--vs-fn"))
        this  (-sym "this")
        t     (-sym "t__")
        msym  (-sym "m__")
        tk    (-make-list (-acc-push (-acc-push
                (-acc-into (-acc-into (-acc1 (-sym "cond"))
                  (-vec6 (-list2 (-sym "map?") this) (-list3 (-sym "get") this (-kw "vs-type"))
                         (-list2 (-sym "string?") this) "string"
                         (-list2 (-sym "number?") this) "number"))
                  (-vec6 (-list2 (-sym "boolean?") this) "boolean"
                         (-list2 (-sym "nil?") this) "nil"
                         (-list2 (-sym "fn?") this) "function"))
                (-kw "else")) "object"))
        err   (-list2 (-sym "throw")
                (-list3 (-sym "ex-info")
                  (-make-list (-acc4 (-sym "str") "No implementation of method: " msym (str " of protocol: " qname)))
                  (-list1 (-sym "hash-map"))))
        lookup (-list4 (-sym "defn") fnm (-vec2 msym this)
                 (-list3 (-sym "let") (-vec2 t (-list3 (-sym "get") (-list2 (-sym "deref") (-sym pname)) msym))
                   (-list4 (-sym "or") (-list3 (-sym "get") t tk) (-list3 (-sym "get") t "default") err)))
        n     (vs.form-runtime/formCount sigs)
        forms (loop [i 0 acc (-acc3 (-sym "do")
                                    (-list3 (-sym "def") (-sym pname) (-list2 (-sym "atom") (-list1 (-sym "hash-map"))))
                                    lookup)]
                (if (>= i n)
                  acc
                  (let [sig (-fnth sigs i)]
                    (if (and (vs.form-runtime/isList sig) (__vs-isSym (-fnth sig 0)))
                      (let [mname (__vs-symName (-fnth sig 0))
                            nv    (loop [j 1 k 0 ar 0]              ;; k = param vectors seen, ar = the last one's arity
                                    (if (< j (vs.form-runtime/formCount sig))
                                      (let [p (-fnth sig j)]
                                        (if (vs.form-runtime/isVector p)
                                          (recur (+ j 1) (+ k 1) (vs.form-runtime/formCount p))
                                          (recur (+ j 1) k ar)))
                                      (-vec2 k ar)))
                            call  (-list3 fnm mname this)
                            dfn   (if (= (-fnth nv 0) 1)
                                    (let [ar (-fnth nv 1)]
                                      (-list4 (-sym "defn") (-sym mname) (-make-vector (-leg-params this ar))
                                        (-make-list (-acc-into (-acc1 call) (-make-vector (-leg-params this ar))))))
                                    (-list4 (-sym "defn") (-sym mname) (-vec3 this (-sym "&") (-sym "args__"))
                                      (-list4 (-sym "apply") call this (-sym "args__"))))]
                        (recur (+ i 1) (-acc-push acc dfn)))
                      (recur (+ i 1) acc)))))]
    (-make-list forms)))

;; (js/URL. s) on the wasm leg (the analyzer's vs--leg-new): js/URL is a JS host class — computation
;; wearing a host API (vs/CLAUDE.md pile A) — so the parse is .vs: a map of the WHATWG fields the leg's
;; callers read, keyword-keyed so `(.-hostname u)` reads it (the analyzer's property rule). Absolute
;; `scheme://host[:port][/path]` URLs:
;;   (let [s__ s i__ (.indexOf s__ "://") r__ (subs s__ (+ i__ 3)) j__ (.indexOf r__ "/")
;;         h__ (if (< j__ 0) r__ (subs r__ 0 j__)) k__ (.indexOf h__ ":")]
;;     {:href s__ :protocol (subs s__ 0 (+ i__ 1)) :host h__
;;               :hostname (if (< k__ 0) h__ (subs h__ 0 k__)) :port (if (< k__ 0) "" (subs h__ (+ k__ 1)))
;;      :pathname (if (< j__ 0) "/" (subs r__ j__))})
(defn- -lt0 [x] (-list3 (-sym "<") x 0))
(defn expand-js-url-leg [s]
  (let [ss (-sym "s__") i (-sym "i__") r (-sym "r__") j (-sym "j__") h (-sym "h__") k (-sym "k__")
        bnd (-make-vector (-acc-into (-acc-into (-acc0)
              (-vec6 ss s i (-list3 (-sym ".indexOf") ss "://") r (-list3 (-sym "subs") ss (-list3 (-sym "+") i 3))))
              (-vec6 j (-list3 (-sym ".indexOf") r "/")
                     h (-list4 (-sym "if") (-lt0 j) r (-list4 (-sym "subs") r 0 j))
                     k (-list3 (-sym ".indexOf") h ":"))))
        body (-make-map (-acc-into (-acc-into (-acc0)
               (-vec6 (-kw "href") ss
                      (-kw "protocol") (-list4 (-sym "subs") ss 0 (-list3 (-sym "+") i 1))
                      (-kw "host") h))
               (-vec6 (-kw "hostname") (-list4 (-sym "if") (-lt0 k) h (-list4 (-sym "subs") h 0 k))
                      (-kw "port") (-list4 (-sym "if") (-lt0 k) "" (-list3 (-sym "subs") h (-list3 (-sym "+") k 1)))
                      (-kw "pathname") (-list4 (-sym "if") (-lt0 j) "/" (-list3 (-sym "subs") r j)))))]
    (-list3 (-sym "let") bnd body)))

(defn- -list5 [a b c d e] (-make-list (-acc5 a b c d e)))

;; (js/Date. x) on the wasm leg (the analyzer's vs--leg-new): a Date is its EPOCH MILLIS. A number is
;; itself; UTC ISO-8601 text ("YYYY-MM-DD", or "YYYY-MM-DDTHH:MM:SS[.fff]Z") is parsed here (Hinnant's
;; days-from-civil, the arithmetic net/s3_sign.vs's -iso-ms runs — MEASURED equal to Python's UTC epoch
;; on six dates); anything else throws rather than guess (an offset like "+02:00", a local-time form):
;;   (let [s__ x]
;;     (if (number? s__) s__
;;       (if (string? s__)
;;         (let [d__ (fn [i k] <the k decimal digits at i>) … n__ (count s__)]
;;           (if (or (= n__ 10) (and (>= n__ 20) (= (.charAt s__ (- n__ 1)) "Z")))
;;             (+ (* 86400000 days) <h m s ms>)
;;             (throw (ex-info "js/Date: …" {:value s__}))))
;;         (throw (ex-info "js/Date: …" {:value s__})))))
;; (every builder call here takes six arguments or fewer: a wide call is the leg's weak spot)
(defn- -date-err [s msg] (-list2 (-sym "throw") (-list3 (-sym "ex-info") msg (-list3 (-sym "hash-map") (-kw "value") s))))
(defn- -date-digits-fn [s]              ;; (fn [i k] <the k decimal digits of s at i>)
  (let [i (-sym "i__") k (-sym "k__") j (-sym "j__") a (-sym "a__")]
    (-list3 (-sym "fn") (-vec2 i k)
      (-list3 (-sym "loop") (-vec4 j i a 0)
        (-list4 (-sym "if") (-list3 (-sym "<") j (-list3 (-sym "+") i k))
          (-list3 (-sym "recur") (-list2 (-sym "inc") j)
            (-list3 (-sym "+") (-list3 (-sym "*") a 10) (-list3 (-sym "-") (-list3 (-sym ".charCodeAt") s j) 48)))
          a)))))
(defn- -date-iso-form [s]               ;; the UTC ISO-8601 text in `s` -> epoch millis, else a throw
  (let [d (-sym "d__") n (-sym "n__") y (-sym "y__") m (-sym "m__") dd (-sym "dd__") yy (-sym "yy__")
        era (-sym "era__") yoe (-sym "yoe__") doy (-sym "doy__") doe (-sym "doe__")
        bnd (-> (-acc0)
                (-acc-push d)   (-acc-push (-date-digits-fn s))
                (-acc-push y)   (-acc-push (-list3 d 0 4))
                (-acc-push m)   (-acc-push (-list3 d 5 2))
                (-acc-push dd)  (-acc-push (-list3 d 8 2))
                (-acc-push yy)  (-acc-push (-list4 (-sym "if") (-list3 (-sym "<=") m 2) (-list3 (-sym "-") y 1) y))
                (-acc-push era) (-acc-push (-list3 (-sym "quot") yy 400))
                (-acc-push yoe) (-acc-push (-list3 (-sym "-") yy (-list3 (-sym "*") era 400)))
                (-acc-push doy) (-acc-push (-list3 (-sym "+")
                                             (-list3 (-sym "quot") (-list3 (-sym "+") (-list3 (-sym "*") 153 (-list4 (-sym "if") (-list3 (-sym ">") m 2) (-list3 (-sym "-") m 3) (-list3 (-sym "+") m 9))) 2) 5)
                                             (-list3 (-sym "-") dd 1)))
                (-acc-push doe) (-acc-push (-list5 (-sym "+") (-list3 (-sym "*") yoe 365) (-list3 (-sym "quot") yoe 4)
                                               (-list2 (-sym "-") (-list3 (-sym "quot") yoe 100)) doy))
                (-acc-push n)   (-acc-push (-list2 (-sym "count") s)))
        utc? (-list3 (-sym "or") (-list3 (-sym "=") n 10)
                             (-list3 (-sym "and") (-list3 (-sym ">=") n 20) (-list3 (-sym "=") (-list3 (-sym ".charAt") s (-list3 (-sym "-") n 1)) "Z")))
        hms  (-list5 (-sym "+") (-list3 (-sym "*") 3600000 (-list3 d 11 2)) (-list3 (-sym "*") 60000 (-list3 d 14 2)) (-list3 (-sym "*") 1000 (-list3 d 17 2))
                            (-list4 (-sym "if") (-list3 (-sym "=") (-list3 (-sym ".charAt") s 19) ".") (-list3 d 20 3) 0))
        ms   (-list3 (-sym "+") (-list3 (-sym "*") 86400000 (-list4 (-sym "+") (-list3 (-sym "*") era 146097) doe -719468))
                            (-list4 (-sym "if") (-list3 (-sym ">=") n 19) hms 0))]
    (-list3 (-sym "let") (-make-vector bnd)
      (-list4 (-sym "if") utc? ms (-date-err s "js/Date: only UTC ISO-8601 text (YYYY-MM-DD or ...Z) is parsed on this leg")))))
(defn expand-js-date-leg [x]
  (let [s (-sym "s__")]
    (-list3 (-sym "let") (-vec2 s x)
      (-list4 (-sym "if") (-list2 (-sym "number?") s) s
        (-list4 (-sym "if") (-list2 (-sym "string?") s) (-date-iso-form s)
          (-date-err s "js/Date: expected epoch millis or ISO-8601 text"))))))

;; (extend-type <tk> P (m [this] …) (m2 ([this] …) ([this a] …)) Q …) — `tk` is the type-key FORM the
;; analyzer resolved (a deftype's symbol, whose value is its key; a string for a built-in or "default") →
;;   (do (swap! P (fn [r__] (assoc r__ "m" (assoc (get r__ "m") <tk> (fn [this] …))))) …)
(defn expand-extend-type-leg [tk form]
  (let [specs (-tail-of form 2)
        n (vs.form-runtime/formCount specs)
        r (-sym "r__")]
    (loop [i 0 proto nil acc (-acc1 (-sym "do"))]
      (if (>= i n)
        (-make-list acc)
        (let [x (-fnth specs i)]
          (cond
            (__vs-isSym x) (recur (+ i 1) x acc)
            (and proto (vs.form-runtime/isList x) (__vs-isSym (-fnth x 0)))
            (let [mname (__vs-symName (-fnth x 0))
                  impl  (-make-list (-acc-into (-acc1 (-sym "fn")) (-tail-of x 1)))]
              (recur (+ i 1) proto
                (-acc-push acc
                  (-list3 (-sym "swap!") proto
                    (-list3 (-sym "fn") (-vec1 r)
                      (-list4 (-sym "assoc") r mname
                        (-list4 (-sym "assoc") (-list3 (-sym "get") r mname) tk impl)))))))
            :else (recur (+ i 1) proto acc)))))))

;; ── cross-thread eval (family F4) ─────────────────────────────────────

;; (in target & body) → (thread-dispatch target (fn [] …)) — :445
(defn in-core [target body]
  (if (not (-truthy? target))
    (-throw-err "in: requires a target")
    (if (-val-eq (vs.form-runtime/formCount body) 0)
      (-throw-err "in: requires a body")
      (-list3 (-sym "thread-dispatch") target
        (-list3 (-sym "fn")
                                   (-vec0)
                                   (one-or-do body))))))
(defn expand-in [target & body] (in-core target body))

;; (future & body) → (thread-future (fn [] …)) — macros.js future_ :458
(defn future-core [body]
  (if (-val-eq (vs.form-runtime/formCount body) 0)
    (-throw-err "future: requires a body")
    (-list2 (-sym "thread-future")
      (-list3 (-sym "fn")
                                 (-vec0)
                                 (one-or-do body)))))
(defn expand-future [& body] (future-core body))

;; (spawn …) → (thread-spawn …) — macros.js spawn_ :475.
;; The opts-map arm fires for ANY truthy non-list non-symbol non-keyword
;; object — which includes VECTORS, so the JS arm's conveyance-vector
;; branch below it is unreachable. Replicated as observed, not repaired.
(defn spawn-core [args]
  (if (-val-eq (vs.form-runtime/formCount args) 0)
    (-throw-err "spawn: requires a body")
    (let [first (-fnth args 0)]
      (if (and (-truthy? first)
               (-js-obj? first)
               (not (vs.form-runtime/isList first))
               (not (__vs-isSym first))
               (not (__vs-isKeyword first)))
        (-list2 (-sym "thread-spawn") first)
        (-list2 (-sym "thread-spawn")
          (-list3 (-sym "fn")
                                     (-vec0)
                                     (one-or-do args)))))))
(defn expand-spawn [& args] (spawn-core args))

;; (pmap f coll) → (mapv f coll). 2026-09-26 (S8): was (thread-pmap f coll), macros.js pmap_ :503 —
;; a name only the deleted JS runtime served (CORE_IMPLS 'thread-pmap', which answered a plain
;; vector); nothing on the wasm leg defines it, so every pmap tripped at run (MEASURED on the base
;; fixed point cf09c12b: mmap_bench.vs `RUN-TRIP form 19 thread-pmap`). This leg runs one thread
;; (`future` runs its thunk inline), so pmap is mapv — the same values in the same order.
(defn expand-pmap [f coll]
  (if (not (-truthy? f))
    (-throw-err "pmap: requires a function")
    (if (not (-truthy? coll))
      (-throw-err "pmap: requires a collection")
      (-list3 (-sym "mapv") f coll))))

;; (pmap-sync f coll combiner?) — arity-preserving — macros.js :521
(defn expand-pmap-sync [f coll combiner]
  (if (not (-truthy? f))
    (-throw-err "pmap-sync: requires a function")
    (if (not (-truthy? coll))
      (-throw-err "pmap-sync: requires a collection")
      (if (-defined? combiner)
        (-list4 (-sym "thread-pmap-sync") f coll combiner)
        (-list3 (-sym "thread-pmap-sync") f coll)))))

;; ── I/O capture + precision (family F6) ───────────────────────────────

;; (with-out-str & body) → (with-out-str* (fn [] …)) — macros.js :1112.
;; The empty-body arm emits a ZERO-body fn, not (fn [] nil).
(defn with-out-str-core [body]
  (-list2 (-sym "with-out-str*")
    (if (-val-eq (vs.form-runtime/formCount body) 0)
      (-list2 (-sym "fn") (-vec0))
      (-list3 (-sym "fn")
                                 (-vec0)
                                 (one-or-do body)))))
(defn expand-with-out-str [& body] (with-out-str-core body))

;; (with-precision n :rounding MODE & body) — macros.js :1123
(defn with-precision-core [precision rest]
  (let [n        (vs.form-runtime/formCount rest)
        tagged?  (and (>= n 2)
                      (__vs-isKeyword (-fnth rest 0))
                      (-val-eq (.-name (-fnth rest 0)) "rounding"))
        rounding (if tagged?
                   (let [r (-fnth rest 1)]
                     (if (__vs-isSym r) (__vs-symName r) (str r)))
                   nil)
        body     (if tagged? (-tail-of rest 2) rest)]
    (-list4 (-sym "with-precision*") precision
      (if (-truthy? rounding) rounding "HALF_UP")
      (-list3 (-sym "fn")
                                 (-vec0)
                                 (one-or-do body)))))
(defn expand-with-precision [precision & rest] (with-precision-core precision rest))

;; ── injest: path / transducer / parallel threading (family F5) ────────
;;
;; The two rule-11 mirrors this family used to read (`__vs-isTransducible`
;; over the TRANSDUCIBLES Set, `__vs-autoParChunk` over the JS chunk-size
;; holder) are RETIRED with the macros.js deletion: the roster is
;; `transducible-heads` below (host-floor port section) and the chunk size
;; is the `m-auto-par-chunk-size` atom — both .vs-served. The EXPANDER
;; LOGIC below is pure over its arguments.

;; (fn …) / (fn* …) / (partial …) — macros.js _FN_FORMS :575
(defn fn-form? [form]
  (and (vs.form-runtime/isList form)
       (__vs-isSym (-fnth form 0))
       (let [n (__vs-symName (-fnth form 0))]
         (or (-val-eq n "fn") (-val-eq n "fn*") (-val-eq n "partial")))))

;; heads that take the collection LAST inside a fused pipeline — :770
(defn thread-last-head? [form]
  (and (vs.form-runtime/isList form)
       (__vs-isSym (-fnth form 0))
       (let [n (__vs-symName (-fnth form 0))]
         (or (-val-eq n "sequence") (-val-eq n "partition-all") (-val-eq n "pmap")
             (-val-eq n "pmap-sync") (-val-eq n "apply") (-val-eq n "par-xf-apply")))))

;; one path step — macros.js _pathFirst :581 / _pathLast :609. The JS
;; arm's two string branches (":"-prefixed and plain) return the SAME
;; (get x form), so they collapse to one test; symbols are marker
;; STRINGS in this form model, which is why isSym is tested first.
(defn path-step [form x last?]
  (if (vs.form-runtime/isNumberForm form)
    (-list3 (-sym "get") x form)
    (if (__vs-isSym form)
      (-list2 form x)
      (if (or (__vs-isStr form) (-nil-or-bool? form))
        (-list3 (-sym "get") x form)
        (if (and (vs.form-runtime/isList form) (not (fn-form? form)))
          (if last?
            (-list-snoc form x)
            (-make-list (-form-into (-vec2 (-fnth form 0) x) (form-tail form))))
          (-list2 form x))))))

;; fold a step list into a threaded expression
(defn path-thread [x forms last?]
  (let [n (vs.form-runtime/formCount forms)]
    (loop [i 0 result x]
      (if (< i n)
        (recur (+ i 1) (path-step (-fnth forms i) result last?))
        result))))

;; (+> x & forms) / (+>> x & forms) — macros.js :635 / :646
(defn expand-path-thread-first [x & forms] (path-thread x forms false))
(defn expand-path-thread-last  [x & forms] (path-thread x forms true))

;; (comp xf1 xf2 …) for a group, or the single xf unchanged
(defn compose-xfs [grp]
  (if (-val-eq (vs.form-runtime/formCount grp) 1)
    (-fnth grp 0)
    (-make-list (-acc-into (-acc1 (-sym "comp")) grp))))

;; flush a transducible run as (sequence <composed>) — macros.js :662
(defn flush-xfs [result grp]
  (if (-val-eq (vs.form-runtime/formCount grp) 0)
    result
    (arr-push result (-list2 (-sym "sequence") (compose-xfs grp)))))

;; flush a transducible run as the THREE-form parallel dispatch —
;; partition-all / pmap-sync / apply concat — macros.js :724
(defn flush-par-xfs [result grp]
  (if (-val-eq (vs.form-runtime/formCount grp) 0)
    result
    (let [chunk (-sym "chunk__par")]
      (-form-conj3 result (-list2 (-sym "partition-all") (deref m-auto-par-chunk-size))
        (-list2 (-sym "pmap-sync")
          (-list3 (-sym "fn") (-vec1 chunk)
            (-list2 (-sym "vec")
              (-list3 (-sym "sequence") (compose-xfs grp) chunk))))
        (-list2 (-sym "apply") (-sym "concat"))))))

;; group consecutive transducible forms; `par?` picks the flush shape
(defn transducify-thread [forms par?]
  (let [n (vs.form-runtime/formCount forms)]
    (loop [i 0 result (-vec0) grp (-vec0)]
      (if (< i n)
        (let [form (-fnth forms i)]
          (if (is-transducible? form)
            (recur (+ i 1) result (arr-push grp form))
            (recur (+ i 1)
                   (arr-push (if par?
                               (flush-par-xfs result grp)
                               (flush-xfs result grp))
                             form)
                   (-vec0))))
        (if par? (flush-par-xfs result grp) (flush-xfs result grp))))))

;; thread-first over a fused step list, but pipeline heads take the
;; collection LAST — macros.js xf_thread_first :691 / par_thread_first :772
(defn fused-thread-first [x steps]
  (let [n (vs.form-runtime/formCount steps)]
    (loop [i 0 result x]
      (if (< i n)
        (let [form (-fnth steps i)]
          (recur (+ i 1) (path-step form result (thread-last-head? form))))
        result))))

;; (x> …) / (x>> …) — transducer-fused threading
(defn expand-xf-thread-first [x & forms]
  (fused-thread-first x (transducify-thread forms false)))

(defn expand-xf-thread-last [x & forms]
  (path-thread x (transducify-thread forms false) true))

;; (=> …) / (=>> …) — parallel + fused threading
(defn expand-par-thread-first [x & forms]
  (fused-thread-first x (transducify-thread forms true)))

(defn expand-par-thread-last [x & forms]
  (path-thread x (transducify-thread forms true) true))


;; ── M08 · clojure.test (deftest / testing / is / are / when-var-exists /
;;    p/thrown?) ───────────────────────────────────────────────────────
;;
;; Ported from macros.js :53-217; the JS bodies delete in the same commit.
;; This family was held for four rounds on the strength of "LIVE, deletion
;; REFUTED by the collation-era censuses" (ledger entry 42). Live it is —
;; 150 `.vs` files in this repo carry `(deftest …)` — but LIVE is not
;; UNPORTABLE, and that substitution is what the hold rested on. The
;; deletion licence here is the dual-arm proof: both arms live, byte-equal
;; over the synthetic battery AND over every real invocation in those
;; files, measured before the delete.
;;
;; `is` mints temps from the MACROSTATE atom via `m-gensym`, so its
;; numbering is the JS body's numbering exactly (prefix + post-incremented
;; global counter) — not the per-expansion-from-0 scheme the rest of this
;; file uses. Deliberate: `is` is the one member whose JS twin drew temps
;; from the process-global counter that eight test harnesses reset, and
;; matching it keeps `resetGensym`'s contract intact for them.

;; (pr-str x) — the failure reporter's value printer
(defn m08-pr-str [x]
  (-list2 (-sym "pr-str") x))

;; (quote x)
(defn m08-quote [x]
  (-list2 (-sym "quote") x))

;; (if test (report-pass!) (report-fail! failstr)) — shared tail of all
;; three `is` arms
(defn m08-report [test failstr]
  (-list4 (-sym "if") test
    (-list1 (-sym "report-pass!"))
    (-list2 (-sym "report-fail!") failstr)))

;; (deftest name & body) — a `def` marker first, so `(intern 'this-ns …)`
;; can see the ns exists, then the body; both at load time, so the jank
;; runner sees deftest as eager evaluation. macros.js deftest_ :58.
(defn deftest-core [name body]
  (if (__vs-isSym name)
    (-make-list (-form-into (-vec2 (-sym "do")
                  (-list3 (-sym "def") name true)) body))
    (-make-list (-acc-into (-acc1 (-sym "do")) body))))
(defn expand-deftest [name & body] (deftest-core name body))

;; (testing msg & body) → (do & body). The msg is documentation only —
;; macros.js testing_ :76 discards it, and so does this.
(defn testing-core [_msg body]
  (-make-list (-acc-into (-acc1 (-sym "do")) body)))
(defn expand-testing [_msg & body] (testing-core _msg body))

;; the p/thrown? body over a JS array, so `is`'s thrown? arm can reach it
;; without an apply bridge. macros.js p_thrown_ :211.
(defn m08-thrown-body [body]
  (-list3 (-sym "try")
    (-make-list (-acc-push (-acc-into (-acc1 (-sym "do")) body)
                           (-list2 (-sym "report-fail!") "Expected exception but none thrown")))
    (-list4 (-sym "catch") (-kw "default") (-sym "e__thrown")
      (-list1 (-sym "report-pass!")))))

;; (p/thrown? & body) — the throw IS the success path.
(defn expand-p-thrown [& body]
  (m08-thrown-body body))

;; is-arm 1 — (is (= expected actual)): bind both, compare, print both on
;; failure. macros.js is_ :92-107.
(defn m08-is-eq [form msg]
  (let [expected (-fnth form 1)
        actual   (-fnth form 2)
        e-sym    (m-gensym "expected__")
        a-sym    (m-gensym "actual__")
        failstr  (if (-truthy? msg)
                   (-list6 (-sym "str") msg "\n  expected: " (m08-pr-str e-sym)
                     "\n  actual:   " (m08-pr-str a-sym))
                   (-list6 (-sym "str") "FAIL: (= " (m08-pr-str e-sym)
                     " " (m08-pr-str a-sym) ")"))]
    (-list3 (-sym "let")
      (-vec4 e-sym expected a-sym actual)
      (m08-report (-list3 (-sym "=") e-sym a-sym)
                  failstr))))

;; is-arm 2 — (is (pred x)): bind the arg, print the value on failure.
;; macros.js is_ :109-119.
(defn m08-is-pred [form msg]
  (let [pred    (-fnth form 0)
        arg     (-fnth form 1)
        v-sym   (m-gensym "val__")
        ;; BAKE #8 ITEM 5 (2026-09-13) — SPLIT, like the NSMOD builder. This
        ;; was the tree's ONLY 8-operand accumulator call, and an 8-operand
        ;; call is what rides the h.Y host leg: `.work/status.md` 5263 measured
        ;; it as 1 of Act 1's 2 remaining in-scope live-portable names on the
        ;; landed pair (h.Y there: 5 sites / 4 names). Nothing about the eight
        ;; elements needed one call — `-acc6` plus two `-acc-push`es is the
        ;; same accumulator, in the idiom already used at six sites in this
        ;; file, and no call here exceeds six operands. Element order is
        ;; unchanged (a..f, then g, then h). `-list8`, `-acc8` and `-acc7` had
        ;; no other caller in the tree and are deleted with this site.
        failstr (if (-truthy? msg)
                  (-make-list
                    (-acc-push
                      (-acc-push
                        ;; F9 unit C (2026-09-24): `(name (quote pred))` is ONE element — the
                        ;; call. It was two (the `name` fn VALUE, then the quoted symbol) since the
                        ;; JS original (7cecb8e3d, macros.js:826), so str printed the fn itself:
                        ;; JS rendered its source text, the wasm leg trapped (seven vs.wasm suites).
                        (-acc5 (-sym "str") msg "\n  expected: ("
                               (-list2 (-sym "name") (m08-quote pred)) " ")
                        (m08-pr-str v-sym))
                      ") to be truthy"))
                  (-list6 (-sym "str") "FAIL: ("
                    (-list2 (-sym "str") (m08-quote pred))
                    " " (m08-pr-str v-sym) ")"))]
    (-list3 (-sym "let")
      (-vec2 v-sym arg)
      (m08-report (-list2 pred v-sym) failstr))))

;; is-arm 3 — generic truthiness. macros.js is_ :121-129.
(defn m08-is-truthy [form msg]
  (m08-report form
    (if (-truthy? msg)
      (-list4 (-sym "str") msg "\n  form: " (m08-pr-str (m08-quote form)))
      (-list3 (-sym "str") "FAIL: " (m08-pr-str (m08-quote form))))))

;; a list form of length >= 2 whose head is the symbol `thrown?`, either
;; unqualified or `p`-qualified — macros.js is_ :86-91, where the ns test
;; is `!headNs || headNs === 'p'`.
(defn m08-thrown-head? [form]
  (and (vs.form-runtime/isList form)
       (>= (vs.form-runtime/formCount form) 2)
       (__vs-isSym (-fnth form 0))
       (-val-eq (__vs-symName (-fnth form 0)) "thrown?")
       (let [hns (__vs-symNs (-fnth form 0))]
         (or (nil? hns) (-val-eq hns "p")))))

;; a list form of length n whose head is the unqualified-or-any-ns symbol
;; named nm (macros.js is_'s `=` and pred arms test name only, not ns)
(defn m08-head-named? [form n nm]
  (and (vs.form-runtime/isList form)
       (-val-eq (vs.form-runtime/formCount form) n)
       (__vs-isSym (-fnth form 0))
       (-val-eq (__vs-symName (-fnth form 0)) nm)))

;; (is form) / (is form msg). Arm order is macros.js is_'s exactly: thrown?
;; first, then (= a b), then 2-element (pred x), then generic truthiness.
(defn expand-is [form msg]
  (if (m08-thrown-head? form)
    (m08-thrown-body (-tail-of form 1))
    (if (m08-head-named? form 3 "=")
      (m08-is-eq form msg)
      (if (and (vs.form-runtime/isList form)
               (-val-eq (vs.form-runtime/formCount form) 2)
               (__vs-isSym (-fnth form 0)))
        (m08-is-pred form msg)
        (m08-is-truthy form msg)))))

;; index of nm in names, scanning from the END so a duplicated argv name
;; resolves to the LAST row slot — JS `bindings[name] = group[j]` in a
;; forward loop leaves the last write standing, and this reproduces it.
;; -1 when absent.
(defn m08-row-index [names nm]
  (loop [j (- (vs.form-runtime/formCount names) 1)]
    (if (>= j 0)
      (if (-val-eq (-fnth names j) nm) j (recur (- j 1)))
      -1)))

;; postwalk substitution over a reader form, INCLUDING inside quote forms
;; (`(are [arg] (special-symbol? 'arg) …)` expects the row value
;; substituted into the `'arg` literal). Arrays rebuild with their `._type`
;; tag preserved via -re-tag — the JS body's
;; `if (form._type) out._type = form._type`; without it a map or set child
;; would come back as a bare list. macros.js are_ :148-160.
;;
;; The `jsDefined` guard is the JS `bindings[name] !== undefined` test, and
;; it is load-bearing twice: a row value of nil MUST substitute (null is
;; defined), and a SHORT trailing row must NOT (reading past the row's end
;; yields undefined, and the JS body leaves the symbol alone).
(defn m08-subst [form names row]
  (if (nil? form)
    form
    (if (__vs-isSym form)
      (let [j (m08-row-index names (__vs-symName form))]
        (if (>= j 0)
          (let [v (-fnth row j)]
            (if (-defined? v) v form))
          form))
      (if (-coll-form? form)
        (let [n (vs.form-runtime/formCount form)]
          (-re-tag form
            (loop [i 0 acc (-vec0)]
              (if (< i n)
                (recur (+ i 1)
                       (arr-push acc (m08-subst (-fnth form i) names row)))
                acc))))
        form))))

;; argv → the JS array of binding NAMES (nil for a non-symbol slot, which
;; then matches nothing) — macros.js are_ :143.
(defn m08-arg-names [argv]
  (let [n (vs.form-runtime/formCount argv)]
    (loop [i 0 acc (-vec0)]
      (if (< i n)
        (recur (+ i 1)
               (arr-push acc (let [s (-fnth argv i)]
                               (if (__vs-isSym s) (__vs-symName s) nil))))
        acc))))

;; args[from .. from+n) as a JS array. A trailing short group stays short,
;; exactly like the JS `args.slice(i, i + n)`.
(defn m08-row-at [args from n]
  (let [total (vs.form-runtime/formCount args)]
    (loop [k 0 acc (-vec0)]
      (if (and (< k n) (< (+ from k) total))
        (recur (+ k 1) (arr-push acc (-fnth args (+ from k))))
        acc))))

;; (are [names] expr & rows) — do-template style table test. macros.js
;; are_ :140. A non-vector argv returns nil, as there.
(defn are-core [argv expr args]
  (if (not (vs.form-runtime/isVector argv))
    nil
    (let [n     (vs.form-runtime/formCount argv)
          names (m08-arg-names argv)
          total (vs.form-runtime/formCount args)
          tests (loop [i 0 acc (-vec0)]
                  (if (< i total)
                    (recur (+ i n)
                           (arr-push acc (-list2 (-sym "is")
                             (m08-subst expr names (m08-row-at args i n)))))
                    acc))]
      (-make-list (-acc-into (-acc1 (-sym "do")) tests)))))
(defn expand-are [argv expr & args] (are-core argv expr args))

;; Vars CLJS (and therefore ValueScript) does not have — verbatim from
;; macros.js MISSING_VARS :181, order preserved.
;; Vars CLJS (and therefore ValueScript) does not have — verbatim from
;; macros.js MISSING_VARS :181, order preserved. A `cond` over `-val-eq`
;; rather than a module-level table: the def was read through h.V getvar by
;; its own member, and the table itself was a `-arr` JS-heap array. This is
;; the `strset-pred` shape the emitter already lowers natively (the shape
;; `builtin-macro-name?` :2452 and analyzer.vs's `__vs-isSpecialForm` use).
(defn- -m08-missing-var? [nm]
  (cond
    (-val-eq nm "decimal?") true
    (-val-eq nm "denominator") true
    (-val-eq nm "numerator") true
    (-val-eq nm "ratio?") true
    (-val-eq nm "rationalize") true
    (-val-eq nm "bigint") true
    (-val-eq nm "bigdec") true
    (-val-eq nm "short") true
    (-val-eq nm "byte") true
    (-val-eq nm "line-seq") true
    (-val-eq nm "slurp") true
    (-val-eq nm "spit") true
    (-val-eq nm "sleep") true
    (-val-eq nm "Thread/sleep") true
    (-val-eq nm "file-seq") true
    (-val-eq nm "resource") true
    :else false))


;; (when-var-exists sym & body) → (do & body), or nil when the var is one
;; of the missing set. macros.js when_var_exists :201.
(defn when-var-exists-core [sym-arg body]
  (let [nm (if (__vs-isSym sym-arg) (__vs-symName sym-arg) nil)]
    (if (and (-truthy? nm) (-m08-missing-var? nm))
      nil
      (-make-list (-acc-into (-acc1 (-sym "do")) body)))))
(defn expand-when-var-exists [sym-arg & body] (when-var-exists-core sym-arg body))

;; ═══════════════════════════════════════════════════════════════════════
;; ── HOST-FLOOR PORT (macros.js deletion, closure-waves step 1) ────────
;;
;; Everything below ports the LAST JS-only bodies of macros.js: the purity
;; inferer (inferPurity + PURE/IMPURE rosters), the phase-8 auto-deftype
;; shape family (_collectMapShape/_registerMapShape/_walkForShapes/
;; _synthDeftypeForms/_rewriteMapLiteral/_shapeWalk/autoWalkForm), the
;; fusion-flag metadata reader (_readFusionFlags), the TRANSDUCIBLES roster
;; (_isTransducible), and the tiny ctor/reset facade surface (makeList /
;; makeVector / resetGensym). The JS-identifier defn names below are
;; deliberate: the facade generator (gen-ir-boot-artifact.mjs buildFacade)
;; rosters exactly those as the artifact's named module exports, which is
;; what the analyzer seam import and the test tier re-point to.
;;
;; DATA CONTRACTS are the JS bodies', byte-for-byte: readFusionFlags
;; returns a plain JS object with only present flags; collectMapShape
;; returns {sig, keys} or null; registerMapShape mutates the caller's Map
;; in place and entries carry {sig, keys, occurrences, deftypeName:null};
;; inferPurity returns "pure" | "impure" | "unknown". The auto_par_fuse_*
;; suites run INIT-FREE against these members — which works because the
;; facade artifact installs against a runtime-free stub-$ (the ledger-68
;; posture), closing the measured blocker that kept the threshold atoms
;; staged: under the stub, `atom`/`deref`/`reset!` are plain JS boxes, so
;; there is no pre-init window at all.
;; ═══════════════════════════════════════════════════════════════════════

;; ── ctor / reset facade surface (JS-identifier exports) ───────────────

(defn makeList [arr] (-make-list arr))

(defn makeVector [arr] (-make-vector arr))

(defn resetGensym [] (m-gensym-reset))

;; ── fusion-flag metadata reader (macros.js _readFusionFlags :160-209) ─

;; The fusion-flag names, as a zero-arg member rather than a module-level
;; `def`: the def was read through h.V getvar by `flag-from-map` and
;; `read-fusion-flags`, and its `-arr` body was a JS-heap array.
(defn- -fusion-flag-names [] (-vec6 "pure" "impure" "fuse" "sequential" "no-fuse" "associative"))

;; merge flags present in `meta` (a {_type:'map'} flat array OR a plain JS
;; object) into the plain-object accumulator `out`. Mirrors macros.js
;; _flagFromMap exactly, including the "symbol keys are strings but never
;; flag names" property of the marker-string form model.
(defn flag-from-map [meta out]
  (if (not (-truthy? meta))
    out
    (if (__vs-isMap meta)
      (let [n (vs.form-runtime/formCount meta)]
        (loop [i 0]
          (if (< i (- n 1))
            (do
              (let [k (-fnth meta i)
                    kname (if (__vs-isKeyword k)
                            (.-name k)
                            (if (__vs-isStr k) k nil))]
                (if (and (-truthy? kname) (-in-arr? (-fusion-flag-names) kname))
                  (-obj-set out kname (-fnth meta (+ i 1)))
                  nil))
              (recur (+ i 2)))
            out)))
      (if (-js-obj? meta)
        (let [n (vs.form-runtime/formCount (-fusion-flag-names))]
          (loop [i 0]
            (if (< i n)
              (do
                (let [flag (-fnth (-fusion-flag-names) i)]
                  (if (if (nil? meta) false (-defined? (aget meta flag)))
                    (-obj-set out flag (-js-get meta flag))
                    nil))
                (recur (+ i 1)))
              out)))
        out))))

(defn readFusionFlags [form]
  (let [out (-obj)]
    (if (or (nil? form) (not (-js-obj? form)))
      out
      (do
        (if (-truthy? (-js-get form "_meta"))
          (flag-from-map (-js-get form "_meta") out)
          nil)
        (if (or (not (vs.form-runtime/isList form)) (< (vs.form-runtime/formCount form) 2))
          out
          (do
            (let [nm (-fnth form 1)]
              (if (__vs-isSym nm)
                (let [m (vs.reader-host/symMeta nm)]
                  (if (-truthy? m) (flag-from-map m out) nil))
                nil))
            (let [idx (if (and (< 2 (vs.form-runtime/formCount form)) (__vs-isStr (-fnth form 2))) 3 2)]
              (if (and (< idx (vs.form-runtime/formCount form)) (__vs-isMap (-fnth form idx)))
                (flag-from-map (-fnth form idx) out)
                nil))
            out))))))

;; ── purity inference (macros.js inferPurity family :392-829) ──────────

;; The pure-builtin name set, verbatim from macros.js PURE_BUILTINS, order
;; preserved. `cond`-over-`-val-eq` for the same two reasons as
;; `-m08-missing-var?` above: no h.V getvar, no `-arr` JS-heap table.
(defn- -pure-builtin? [nm]
  (cond
    (-val-eq nm "+") true
    (-val-eq nm "-") true
    (-val-eq nm "*") true
    (-val-eq nm "/") true
    (-val-eq nm "quot") true
    (-val-eq nm "rem") true
    (-val-eq nm "mod") true
    (-val-eq nm "inc") true
    (-val-eq nm "dec") true
    (-val-eq nm "min") true
    (-val-eq nm "max") true
    (-val-eq nm "abs") true
    (-val-eq nm "mod-floor") true
    (-val-eq nm "=") true
    (-val-eq nm "==") true
    (-val-eq nm "not=") true
    (-val-eq nm "<") true
    (-val-eq nm "<=") true
    (-val-eq nm ">") true
    (-val-eq nm ">=") true
    (-val-eq nm "compare") true
    (-val-eq nm "bit-or") true
    (-val-eq nm "bit-and") true
    (-val-eq nm "bit-xor") true
    (-val-eq nm "bit-not") true
    (-val-eq nm "bit-shift-left") true
    (-val-eq nm "bit-shift-right") true
    (-val-eq nm "and") true
    (-val-eq nm "or") true
    (-val-eq nm "not") true
    (-val-eq nm "boolean") true
    (-val-eq nm "nil?") true
    (-val-eq nm "some?") true
    (-val-eq nm "zero?") true
    (-val-eq nm "pos?") true
    (-val-eq nm "neg?") true
    (-val-eq nm "odd?") true
    (-val-eq nm "even?") true
    (-val-eq nm "true?") true
    (-val-eq nm "false?") true
    (-val-eq nm "string?") true
    (-val-eq nm "keyword?") true
    (-val-eq nm "symbol?") true
    (-val-eq nm "number?") true
    (-val-eq nm "integer?") true
    (-val-eq nm "map?") true
    (-val-eq nm "vector?") true
    (-val-eq nm "set?") true
    (-val-eq nm "list?") true
    (-val-eq nm "coll?") true
    (-val-eq nm "seq?") true
    (-val-eq nm "sequential?") true
    (-val-eq nm "associative?") true
    (-val-eq nm "get") true
    (-val-eq nm "get-in") true
    (-val-eq nm "nth") true
    (-val-eq nm "first") true
    (-val-eq nm "second") true
    (-val-eq nm "last") true
    (-val-eq nm "rest") true
    (-val-eq nm "next") true
    (-val-eq nm "butlast") true
    (-val-eq nm "count") true
    (-val-eq nm "empty?") true
    (-val-eq nm "not-empty") true
    (-val-eq nm "contains?") true
    (-val-eq nm "find") true
    (-val-eq nm "keys") true
    (-val-eq nm "vals") true
    (-val-eq nm "key") true
    (-val-eq nm "val") true
    (-val-eq nm "peek") true
    (-val-eq nm "vector") true
    (-val-eq nm "list") true
    (-val-eq nm "hash-map") true
    (-val-eq nm "hash-set") true
    (-val-eq nm "sorted-map") true
    (-val-eq nm "sorted-set") true
    (-val-eq nm "array-map") true
    (-val-eq nm "vec") true
    (-val-eq nm "set") true
    (-val-eq nm "seq") true
    (-val-eq nm "lazy-seq") true
    (-val-eq nm "cons") true
    (-val-eq nm "assoc") true
    (-val-eq nm "dissoc") true
    (-val-eq nm "update") true
    (-val-eq nm "update-in") true
    (-val-eq nm "assoc-in") true
    (-val-eq nm "conj") true
    (-val-eq nm "disj") true
    (-val-eq nm "into") true
    (-val-eq nm "merge") true
    (-val-eq nm "merge-with") true
    (-val-eq nm "select-keys") true
    (-val-eq nm "map") true
    (-val-eq nm "filter") true
    (-val-eq nm "remove") true
    (-val-eq nm "keep") true
    (-val-eq nm "mapcat") true
    (-val-eq nm "take") true
    (-val-eq nm "drop") true
    (-val-eq nm "take-while") true
    (-val-eq nm "drop-while") true
    (-val-eq nm "take-nth") true
    (-val-eq nm "partition") true
    (-val-eq nm "partition-all") true
    (-val-eq nm "partition-by") true
    (-val-eq nm "interpose") true
    (-val-eq nm "concat") true
    (-val-eq nm "range") true
    (-val-eq nm "repeat") true
    (-val-eq nm "repeatedly") true
    (-val-eq nm "cycle") true
    (-val-eq nm "reverse") true
    (-val-eq nm "sort") true
    (-val-eq nm "sort-by") true
    (-val-eq nm "group-by") true
    (-val-eq nm "frequencies") true
    (-val-eq nm "distinct") true
    (-val-eq nm "dedupe") true
    (-val-eq nm "mapv") true
    (-val-eq nm "filterv") true
    (-val-eq nm "reduce") true
    (-val-eq nm "reductions") true
    (-val-eq nm "transduce") true
    (-val-eq nm "sequence") true
    (-val-eq nm "identity") true
    (-val-eq nm "comp") true
    (-val-eq nm "partial") true
    (-val-eq nm "complement") true
    (-val-eq nm "constantly") true
    (-val-eq nm "apply") true
    (-val-eq nm "juxt") true
    (-val-eq nm "str") true
    (-val-eq nm "subs") true
    (-val-eq nm "format") true
    (-val-eq nm "clojure.string/join") true
    (-val-eq nm "clojure.string/split") true
    (-val-eq nm "clojure.string/upper-case") true
    (-val-eq nm "clojure.string/lower-case") true
    (-val-eq nm "clojure.string/replace") true
    (-val-eq nm "clojure.string/trim") true
    (-val-eq nm "clojure.string/starts-with?") true
    (-val-eq nm "clojure.string/ends-with?") true
    (-val-eq nm "clojure.string/includes?") true
    (-val-eq nm "clojure.string/blank?") true
    (-val-eq nm "Math/sqrt") true
    (-val-eq nm "Math/pow") true
    (-val-eq nm "Math/abs") true
    (-val-eq nm "Math/floor") true
    (-val-eq nm "Math/ceil") true
    (-val-eq nm "Math/round") true
    (-val-eq nm "Math/log") true
    (-val-eq nm "Math/exp") true
    (-val-eq nm "Math/sin") true
    (-val-eq nm "Math/cos") true
    (-val-eq nm "Math/tan") true
    (-val-eq nm "Math/min") true
    (-val-eq nm "Math/max") true
    (-val-eq nm "js/parseFloat") true
    (-val-eq nm "js/parseInt") true
    (-val-eq nm "js/Number") true
    (-val-eq nm "js/String") true
    (-val-eq nm "js/Boolean") true
    (-val-eq nm "js/isNaN") true
    (-val-eq nm "js/isFinite") true
    (-val-eq nm "js/Math.sqrt") true
    (-val-eq nm "js/Math.pow") true
    (-val-eq nm "js/Math.abs") true
    (-val-eq nm "js/Math.floor") true
    (-val-eq nm "js/Math.ceil") true
    (-val-eq nm "js/Math.round") true
    (-val-eq nm "js/Math.log") true
    (-val-eq nm "js/Math.exp") true
    (-val-eq nm "js/Math.sin") true
    (-val-eq nm "js/Math.cos") true
    (-val-eq nm "js/Math.tan") true
    (-val-eq nm "js/Math.min") true
    (-val-eq nm "js/Math.max") true
    (-val-eq nm ".indexOf") true
    (-val-eq nm ".lastIndexOf") true
    (-val-eq nm ".slice") true
    (-val-eq nm ".substring") true
    (-val-eq nm ".substr") true
    (-val-eq nm ".charAt") true
    (-val-eq nm ".charCodeAt") true
    (-val-eq nm ".codePointAt") true
    (-val-eq nm ".toLowerCase") true
    (-val-eq nm ".toUpperCase") true
    (-val-eq nm ".toString") true
    (-val-eq nm ".valueOf") true
    (-val-eq nm ".startsWith") true
    (-val-eq nm ".endsWith") true
    (-val-eq nm ".includes") true
    (-val-eq nm ".length") true
    (-val-eq nm ".split") true
    (-val-eq nm ".trim") true
    (-val-eq nm ".trimStart") true
    (-val-eq nm ".trimEnd") true
    (-val-eq nm ".padStart") true
    (-val-eq nm ".padEnd") true
    (-val-eq nm ".concat") true
    (-val-eq nm ".repeat") true
    (-val-eq nm ".toFixed") true
    (-val-eq nm ".toPrecision") true
    (-val-eq nm ".toExponential") true
    :else false))


;; The impure-builtin name set, verbatim from macros.js IMPURE_BUILTINS.
(defn- -impure-builtin? [nm]
  (cond
    (-val-eq nm "swap!") true
    (-val-eq nm "reset!") true
    (-val-eq nm "compare-and-set!") true
    (-val-eq nm "vswap!") true
    (-val-eq nm "vreset!") true
    (-val-eq nm "set!") true
    (-val-eq nm "alter") true
    (-val-eq nm "ref-set") true
    (-val-eq nm "commute") true
    (-val-eq nm "send") true
    (-val-eq nm "send-off") true
    (-val-eq nm "println") true
    (-val-eq nm "prn") true
    (-val-eq nm "print") true
    (-val-eq nm "pr") true
    (-val-eq nm "printf") true
    (-val-eq nm "print-str") true
    (-val-eq nm "newline") true
    (-val-eq nm "read-line") true
    (-val-eq nm "flush") true
    (-val-eq nm "slurp") true
    (-val-eq nm "spit") true
    (-val-eq nm "read-string") true
    (-val-eq nm "rand") true
    (-val-eq nm "rand-int") true
    (-val-eq nm "rand-nth") true
    (-val-eq nm "shuffle") true
    (-val-eq nm "random-sample") true
    (-val-eq nm "System/currentTimeMillis") true
    (-val-eq nm "js/Date.now") true
    (-val-eq nm "throw") true
    :else false))


;; the empty locals set, as a zero-arg member rather than a module-level
;; `def`: the def was read through h.V getvar by `purity-infer`. The three
;; MACROSTATE atoms below/above are the ONLY module-level defs left, and they
;; stay by design — they are mutable state, the exception this file's header
;; states, and they are here precisely so they are slab-resident.
;; A FRESH value per call is behaviourally identical to the one shared
;; instance it replaces: every `add-binding-locals` call site pushes onto an
;; `extend-locals` COPY (:2105 :2115 :2128 :2139), never onto this set, which
;; is why the old comment could call the shared instance safe.
(defn- -empty-locals [] (-vec0))

(defn purity-join [a b]
  (if (or (-val-eq a "impure") (-val-eq b "impure"))
    "impure"
    (if (or (-val-eq a "unknown") (-val-eq b "unknown")) "unknown" "pure")))

;; strip a leading namespace prefix (after the FIRST '/'), macros.js _bareName
(defn bare-name [nm]
  (if (not (__vs-isStr nm))
    nm
    (let [i (.indexOf nm "/")]
      (if (< i 0) nm (.slice nm (+ i 1))))))

;; .method / Foo. / js/X — conservatively-impure interop shapes
(defn js-interop-sym? [nm]
  (if (or (not (__vs-isStr nm)) (-val-eq (.-length nm) 0))
    false
    (if (and (.startsWith nm ".") (> (.-length nm) 1))
      true
      (if (.endsWith nm ".")
        true
        (if (or (.startsWith nm "js/") (-val-eq nm "js")) true false)))))

;; THE LOCALS SET IS A VALUE (u5 r2). It is a FORM — a vector of names — built by
;; `-form-conj` and read by `-in-arr?` through the polymorphic accessors, so it
;; is a slab form on the slab legs and a `_type` array on the JS leg, and it is
;; never mutated: a child scope is a NEW value returned by `add-binding-locals`
;; and threaded to the walk that needs it. This replaces the JS array the
;; walkers used to `.slice` (a copy per scope) and `.push` (four sites) —
;; u5b made `-empty-locals` a form and the very next `.slice` threw
;; (`TypeError: l0.slice is not a function` at extend-locals, measured on
;; vs.wasm.parse 2026-09-12 after the form-tail fix). `extend-locals` stays as
;; a name and is the identity: a value needs no copy.
(defn extend-locals [parent] parent)

;; add a binding TARGET (symbol / vector pattern / map destructure) to the
;; locals set — macros.js _addBindingToLocals. RETURNS the extended set.
(defn add-binding-locals [form locals]
  (if (__vs-isSym form)
    (-form-conj locals (__vs-symName form))
    (if (vs.form-runtime/isVector form)
      (let [n (vs.form-runtime/formCount form)]
        (loop [i 0 l locals]
          (if (< i n)
            (recur (+ i 1) (add-binding-locals (-fnth form i) l))
            l)))
      (if (__vs-isMap form)
        (let [n (vs.form-runtime/formCount form)]
          (loop [i 0 l locals]
            (if (< i n)
              (let [k (-fnth form i)
                    v (-fnth form (+ i 1))
                    l2 (if (and (__vs-isKeyword k) (-val-eq (.-name k) "as"))
                         (if (__vs-isSym v) (-form-conj l (__vs-symName v)) l)
                         (if (and (__vs-isKeyword k)
                                  (or (-val-eq (.-name k) "keys")
                                      (-val-eq (.-name k) "syms")
                                      (-val-eq (.-name k) "strs")))
                           (if (vs.form-runtime/isVector v)
                             (let [m (vs.form-runtime/formCount v)]
                               (loop [j 0 l3 l]
                                 (if (< j m)
                                   (let [s (-fnth v j)]
                                     (recur (+ j 1) (if (__vs-isSym s) (-form-conj l3 (__vs-symName s)) l3)))
                                   l3)))
                             l)
                           (if (__vs-isSym k) (-form-conj l (__vs-symName k)) l)))]
                (recur (+ i 2) l2))
              l)))
        locals))))

;; ── DUAL-SHAPE cache helpers (js/Map port). The analyzer mints these
;; caches as null-proto dicts (__vs-newMap); values that cross the vs1
;; wasm boundary can come back Map-surfaced. Probe .has/.get/.set —
;; a fn means Map surface, else own-key dict ops.
(defn- -cache-has? [c k]
  (if (-truthy? (-js-fn? (-js-get c "has")))
    (-truthy? (.has c k))
    (-truthy? (-defined? (aget c k)))))
(defn- -cache-get [c k]
  (if (-truthy? (-js-fn? (-js-get c "get")))
    (.get c k)
    (aget c k)))
(defn- -cache-set [c k v]
  (if (-truthy? (-js-fn? (-js-get c "set")))
    (do (.set c k v) c)
    (do (aset c k v) c)))
(defn- -cache-entries [c]
  (if (-truthy? (-js-fn? (-js-get c "entries")))
    (js/Array.from (.entries c))
    (js/Object.entries c)))

;; ^:pure/^:impure on a symbol's side-table meta → "pure"|"impure"|nil
(defn purity-sym-meta [form]
  (if (__vs-isSym form)
    (let [m (vs.reader-host/symMeta form)]
      (if (-truthy? m)
        (if (-truthy? (-js-get m "pure"))
          "pure"
          (if (-truthy? (-js-get m "impure")) "impure" nil))
        nil))
    nil))

;; symbol-reference purity — macros.js _inferPuritySym
(defn purity-sym [s locals cache]
  (let [nm (__vs-symName s)]
    (if (if (nil? locals) false (-truthy? (-in-arr? locals nm)))
      "pure"
      (if (-pure-builtin? nm)
        "pure"
        (if (-impure-builtin? nm)
          "impure"
          (let [bare (bare-name nm)]
            (if (-pure-builtin? bare)
              "pure"
              (if (-impure-builtin? bare)
                "impure"
                (if (js-interop-sym? nm)
                  "impure"
                  ;; DUAL-SHAPE cache ops (js/Map port): the cache is a
                  ;; null-proto dict from the ported analyzer_host newMap,
                  ;; but values that round-trip the vs1 wasm boundary can
                  ;; arrive Map-surfaced — probe the method, serve both.
                  (if (and (-truthy? cache) (-cache-has? cache nm))
                    (-cache-get cache nm)
                    (if (and (-truthy? cache) (-cache-has? cache bare))
                      (-cache-get cache bare)
                      "unknown")))))))))))

;; join of purity-infer over form[i..] — the per-arm loops of the JS body.
;; Early-exits on impure (impure absorbs; result-identical to the JS loops).
(defn purity-join-children [form i locals cache]
  (let [n (vs.form-runtime/formCount form)]
    (loop [j i v "pure"]
      (if (< j n)
        (let [v2 (purity-join v (purity-infer (-fnth form j) locals cache))]
          (if (-val-eq v2 "impure") "impure" (recur (+ j 1) v2)))
        v))))

;; (fn …) / (fn* …) — macros.js _inferFnPurity
(defn purity-fn [form locals cache]
  (let [n (vs.form-runtime/formCount form)
        idx (if (and (< 1 n) (__vs-isSym (-fnth form 1))) 2 1)
        base locals]
    (if (and (< idx n) (vs.form-runtime/isVector (-fnth form idx)))
      (purity-join-children form (+ idx 1) (add-binding-locals (-fnth form idx) base) cache)
      (loop [i idx v "pure"]
        (if (< i n)
          (let [arity (-fnth form i)]
            (if (and (vs.form-runtime/isList arity)
                     (> (vs.form-runtime/formCount arity) 0)
                     (vs.form-runtime/isVector (-fnth arity 0)))
              (let [al (add-binding-locals (-fnth arity 0) base)]
                (recur (+ i 1) (purity-join v (purity-join-children arity 1 al cache))))
              (recur (+ i 1) v)))
          v)))))

;; (defn name docstring? meta? [args] body…) — macros.js _inferDefnPurity
(defn purity-defn [form locals cache]
  (let [n (vs.form-runtime/formCount form)
        i1 (if (< 1 n) 2 1)
        i2 (if (and (< i1 n) (__vs-isStr (-fnth form i1))) (+ i1 1) i1)
        i3 (if (and (< i2 n) (__vs-isMap (-fnth form i2))) (+ i2 1) i2)]
    (if (and (< i3 n) (vs.form-runtime/isVector (-fnth form i3)))
      (let [nl (add-binding-locals (-fnth form i3) locals)]
        (purity-join-children form (+ i3 1) nl cache))
      "unknown")))

;; (let/loop/binding/…-let/…-some [bindings] body…) — macros.js _inferLetPurity
(defn purity-let [form locals cache]
  (if (or (< (vs.form-runtime/formCount form) 2) (not (vs.form-runtime/isVector (-fnth form 1))))
    (purity-join-children form 1 locals cache)
    (let [bindings (-fnth form 1)
          nb (vs.form-runtime/formCount bindings)]
      ;; sequential let: each init sees the names bound before it; the body sees all.
      (loop [i 0 v "pure" nl locals]
        (if (< i nb)
          (if (< (+ i 1) nb)
            (let [v2 (purity-join v (purity-infer (-fnth bindings (+ i 1)) nl cache))
                  nl2 (add-binding-locals (-fnth bindings i) nl)]
              (recur (+ i 2) v2 nl2))
            (recur (+ i 2) v nl))
          (purity-join v (purity-join-children form 2 nl cache)))))))

;; scalar / compound dispatch — the body of macros.js inferPurity after the
;; metadata overrides
(defn purity-infer2 [form locals cache]
  (if (-nil-or-bool? form)
    "pure"
    (if (vs.form-runtime/isNumberForm form)
      "pure"
      (if (__vs-isKeyword form)
        "pure"
        (if (__vs-isStr form)
          (if (__vs-isSym form) (purity-sym form locals cache) "pure")
          (if (not (-coll-form? form))
            "unknown"
            (if (or (vs.form-runtime/isVector form) (vs.reader-host/isSet form) (__vs-isMap form))
              (purity-join-children form 0 locals cache)
              (if (not (vs.form-runtime/isList form))
                "unknown"
                (if (-val-eq (vs.form-runtime/formCount form) 0)
                  "pure"
                  (let [head (-fnth form 0)
                        head-name (if (__vs-isSym head) (__vs-symName head) nil)]
                    (if (-val-eq head-name "quote")
                      "pure"
                      (if (-val-eq head-name "throw")
                        "impure"
                        (if (or (-val-eq head-name "fn") (-val-eq head-name "fn*"))
                          (purity-fn form locals cache)
                          (if (or (-val-eq head-name "let") (-val-eq head-name "loop") (-val-eq head-name "binding")
                                  (-val-eq head-name "when-let") (-val-eq head-name "if-let")
                                  (-val-eq head-name "when-some") (-val-eq head-name "if-some"))
                            (purity-let form locals cache)
                            (if (or (-val-eq head-name "do") (-val-eq head-name "when") (-val-eq head-name "when-not")
                                    (-val-eq head-name "if") (-val-eq head-name "cond") (-val-eq head-name "condp")
                                    (-val-eq head-name "case") (-val-eq head-name "try") (-val-eq head-name "recur"))
                              (purity-join-children form 1 locals cache)
                              (if (-val-eq head-name "def")
                                (if (>= (vs.form-runtime/formCount form) 3)
                                  (purity-infer (-fnth form 2) locals cache)
                                  "pure")
                                (if (or (-val-eq head-name "defn") (-val-eq head-name "defn-"))
                                  (purity-defn form locals cache)
                                  (if (and (__vs-isSym head) (js-interop-sym? (__vs-symName head)))
                                    "impure"
                                    (let [hv (if (__vs-isSym head)
                                               (purity-sym head locals cache)
                                               (purity-infer head locals cache))]
                                      (if (-val-eq hv "impure")
                                        "impure"
                                        (let [n (vs.form-runtime/formCount form)]
                                          (loop [i 1 v hv]
                                            (if (< i n)
                                              (let [v2 (purity-join v (purity-infer (-fnth form i) locals cache))]
                                                (if (-val-eq v2 "impure")
                                                  "impure"
                                                  (recur (+ i 1) v2)))
                                              v)))))))))))))))))))))))

;; internal recursion entry: ^:pure/^:impure overrides first (both the
;; form-level flags and the symbol side-table), then the dispatch
(defn purity-infer [form locals cache]
  (let [flags (readFusionFlags form)]
    (if (-truthy? (-js-get flags "pure"))
      "pure"
      (if (-truthy? (-js-get flags "impure"))
        "impure"
        (let [sm (purity-sym-meta form)]
          (if (-truthy? sm)
            sm
            (purity-infer2 form locals cache)))))))

;; PUBLIC — macros.js inferPurity(form, ctx): ctx carries {locals, cache}
(defn inferPurity [form ctx]
  (let [locals (if (and (-truthy? ctx) (-truthy? (-js-get ctx "locals")))
                 (-js-get ctx "locals")
                 (-empty-locals))
        cache (if (-truthy? ctx) (-js-get ctx "cache") nil)]
    (purity-infer form locals cache)))

;; ── transducible-head roster (macros.js TRANSDUCIBLES :109-121) ───────
;; NOTE 'interpose' is deliberately absent — see the macros.js note about
;; the broken fused interpose xform (dropped separators on seq sources).

;; Heads whose call position is transducible — macros.js TRANSDUCIBLE_HEADS.
(defn- -transducible-head? [nm]
  (cond
    (-val-eq nm "map") true
    (-val-eq nm "filter") true
    (-val-eq nm "remove") true
    (-val-eq nm "keep") true
    (-val-eq nm "mapcat") true
    (-val-eq nm "take") true
    (-val-eq nm "drop") true
    (-val-eq nm "take-while") true
    (-val-eq nm "drop-while") true
    (-val-eq nm "take-nth") true
    (-val-eq nm "partition-all") true
    (-val-eq nm "partition-by") true
    (-val-eq nm "dedupe") true
    (-val-eq nm "distinct") true
    (-val-eq nm "replace") true
    (-val-eq nm "map-indexed") true
    (-val-eq nm "keep-indexed") true
    (-val-eq nm "random-sample") true
    (-val-eq nm "halt-when") true
    (-val-eq nm "cat") true
    :else false))


(defn is-transducible? [form]
  (if (and (__vs-isSym form) (-val-eq (__vs-symName form) "cat"))
    true
    (if (and (vs.form-runtime/isList form) (__vs-isSym (-fnth form 0)))
      (-transducible-head? (-last-segment (__vs-symName (-fnth form 0))))
      false)))

;; ── phase-8 auto-deftype shape family (macros.js :211-379, :831-1031) ─

;; the shape's key names sorted — natively over FORMS (u5 r2). `names` is a
;; form (an arr-push loop), which the JS-array `.slice`/`.sort`/`.join` the
;; sig took cannot receive (measured: TypeError l2.slice is not a function
;; on vs.wasm.parse, 2026-09-12). A bounded insertion sort — a shape has 1..8
;; keys (len < 18) — and a `str` join. `>` on two strings is the JS-leg
;; string order; on the pair this family is host residue (-obj), so the
;; sig's order there is not load-bearing.
(defn- -acc-onto-range [acc coll k end]
  (loop [i k a acc]
    (if (< i end) (recur (+ i 1) (vs.kernel-collections/reader_accum_push a (-fnth coll i))) a)))
(defn- -form-insert [f pos x]
  (-make-vector (-acc-onto-range (-acc-push (-acc-onto-range (vs.kernel-collections/reader_accum_new) f 0 pos) x)
                                 f pos (vs.form-runtime/formCount f))))
(defn- -str-sort [names]
  (let [n (vs.form-runtime/formCount names)]
    (loop [i 0 out (-vec0)]
      (if (< i n)
        (let [x (-fnth names i)
              m (vs.form-runtime/formCount out)
              pos (loop [j 0] (if (and (< j m) (not (> (-fnth out j) x))) (recur (+ j 1)) j))]
          (recur (+ i 1) (-form-insert out pos x)))
        out))))
(defn- -sig-of [sorted]
  (let [m (vs.form-runtime/formCount sorted)]
    (loop [j 0 s ""] (if (< j m) (recur (+ j 1) (str s ":" (-fnth sorted j))) s))))

(defn collectMapShape [form]
  (if (not (__vs-isMap form))
    nil
    (let [len (vs.form-runtime/formCount form)]
      (if (or (< len 2) (>= len 18))
        nil
        (let [names (loop [i 0 acc (-vec0)]
                      (if (< i len)
                        (let [k (-fnth form i)]
                          (if (not (__vs-isKeyword k))
                            nil
                            (if (-truthy? (.-ns k))
                              nil
                              (recur (+ i 2) (arr-push acc (.-name k))))))
                        acc))]
          (if (nil? names)
            nil
            (let [sorted (-str-sort names)]
              (-obj "sig" (-sig-of sorted)
                    "keys" sorted))))))))

(defn registerMapShape [cache shape]
  (if (or (not (-truthy? cache)) (not (-truthy? shape)))
    nil
    (let [existing (-cache-get cache (-js-get shape "sig"))]
      (if (-truthy? existing)
        (do (-obj-set existing "occurrences" (+ (-js-get existing "occurrences") 1))
            existing)
        (let [entry (-obj "sig" (-js-get shape "sig")
                          "keys" (-js-get shape "keys")
                          "occurrences" 1
                          "deftypeName" nil)]
          (-cache-set cache (-js-get shape "sig") entry)
          entry)))))

(defn walkForShapes [form cache]
  (if (or (not (-truthy? cache)) (nil? form) (not (-js-obj? form)))
    nil
    (if (__vs-isMap form)
      (do
        (let [shape (collectMapShape form)]
          (if (-truthy? shape) (registerMapShape cache shape) nil))
        (let [n (vs.form-runtime/formCount form)]
          (loop [i 1]
            (if (< i n)
              (do (walkForShapes (-fnth form i) cache)
                  (recur (+ i 2)))
              nil))))
      (if (-coll-form? form)
        (let [n (vs.form-runtime/formCount form)]
          (loop [i 0]
            (if (< i n)
              (do (walkForShapes (-fnth form i) cache)
                  (recur (+ i 1)))
              nil)))
        nil))))

(defn synthDeftypeForms [cache opts]
  (if (or (not (-truthy? cache)) (-val-eq (-js-get cache "size") 0))
    (-vec0)
    (let [mo (if (-truthy? opts) (-js-get opts "minOccurrences") nil)
          min-occ (if (-truthy? mo) mo 1)
          entries (-cache-entries cache)
          n (vs.form-runtime/formCount entries)]
      (loop [i 0 idx 0 out (-vec0)]
        (if (< i n)
          (let [entry (-fnth (-fnth entries i) 1)]
            (if (or (< (-js-get entry "occurrences") min-occ)
                    (-truthy? (-js-get entry "deftypeName")))
              (recur (+ i 1) idx out)
              (let [idx2 (+ idx 1)
                    nm (str "__auto_shape_" idx2 "__")]
                (-obj-set entry "deftypeName" nm)
                (let [ks (-js-get entry "keys")
                      nk (vs.form-runtime/formCount ks)
                      field-syms (loop [j 0 fs (-vec0)]
                                   (if (< j nk)
                                     (let [fsym (-sym (-fnth ks j))]
                                       (vs.reader-host/withSymMeta fsym (-obj "float64" true))
                                       (recur (+ j 1) (arr-push fs fsym)))
                                     fs))]
                  (recur (+ i 1) idx2
                         (arr-push out (-list3 (-sym "deftype") (-sym nm)
                                                     (-make-vector field-syms))))))))
          out)))))

(defn rewriteMapLiteral [form cache]
  (if (not (-truthy? cache))
    nil
    (let [shape (collectMapShape form)]
      (if (nil? shape)
        nil
        (let [entry (-cache-get cache (-js-get shape "sig"))]
          (if (or (not (-truthy? entry))
                  (not (-truthy? (-js-get entry "deftypeName"))))
            nil
            (let [len (vs.form-runtime/formCount form)
                  val-by-key (loop [i 0 o (-obj)]
                               (if (< i len)
                                 (let [k (-fnth form i)]
                                   (if (not (__vs-isKeyword k))
                                     nil
                                     (recur (+ i 2)
                                            (-obj-set o (.-name k)
                                                      (-fnth form (+ i 1))))))
                                 o))]
              (if (nil? val-by-key)
                nil
                (let [ks (-js-get entry "keys")
                      nk (vs.form-runtime/formCount ks)
                      ctor (-sym (str (-js-get entry "deftypeName") "."))
                      args (loop [j 0 a (-vec0)]
                             (if (< j nk)
                               (recur (+ j 1) (arr-push a (-js-get val-by-key (-fnth ks j))))
                               a))]
                  (-make-list (-acc-into (-acc1 ctor) args)))))))))))

;; the phase-8 head of the walker: register the shape; when the analyzer
;; pre-pass already synthesized a deftype for it, rewrite the literal to
;; the ctor call (walking each ctor arg). nil ⇒ keep the original form.
(defn shape-walk-map-arm [form opts]
  (do
    (let [shape (collectMapShape form)]
      (if (-truthy? shape)
        (registerMapShape (-js-get opts "shapeCache") shape)
        nil))
    (if (-truthy? (-js-get opts "autoDeftype"))
      (let [rewritten (rewriteMapLiteral form (-js-get opts "shapeCache"))]
        (if (-truthy? rewritten)
          (let [n (vs.form-runtime/formCount rewritten)]
            (-make-list
              (loop [i 1 acc (-vec1 (-fnth rewritten 0))]
                (if (< i n)
                  (recur (+ i 1) (arr-push acc (shape-walk (-fnth rewritten i) opts)))
                  acc))))
          nil))
      nil)))

;; defn/defn- : name, docstring?, attr-map? and the args vector stay
;; unwalked; body forms walk
(defn shape-walk-defn-arm [form opts]
  (let [n (vs.form-runtime/formCount form)
        s1 (if (< 1 n)
             (-vec2 (-fnth form 0) (-fnth form 1))
             (-vec1 (-fnth form 0)))
        i1 (if (< 1 n) 2 1)
        doc? (and (< i1 n) (__vs-isStr (-fnth form i1)))
        s2 (if doc? (arr-push s1 (-fnth form i1)) s1)
        i2 (if doc? (+ i1 1) i1)
        meta? (and (< i2 n) (__vs-isMap (-fnth form i2)))
        s3 (if meta? (arr-push s2 (-fnth form i2)) s2)
        i3 (if meta? (+ i2 1) i2)
        args? (and (< i3 n) (vs.form-runtime/isVector (-fnth form i3)))
        s4 (if args? (arr-push s3 (-fnth form i3)) s3)
        i4 (if args? (+ i3 1) i3)]
    (-make-list
      (loop [i i4 acc s4]
        (if (< i n)
          (recur (+ i 1) (arr-push acc (shape-walk (-fnth form i) opts)))
          acc)))))

;; def: (def n) / (def n v) / (def n "doc" v) — walk the value only
(defn shape-walk-def-arm [form opts]
  (let [n (vs.form-runtime/formCount form)]
    (if (and (-val-eq n 4) (__vs-isStr (-fnth form 2)))
      (-list4 (-fnth form 0) (-fnth form 1) (-fnth form 2)
                                 (shape-walk (-fnth form 3) opts))
      (if (>= n 3)
        (-list3 (-fnth form 0) (-fnth form 1)
                                   (shape-walk (-fnth form 2) opts))
        form))))

;; fn/fn*: optional name and the args vector stay unwalked
(defn shape-walk-fn-arm [form opts]
  (let [n (vs.form-runtime/formCount form)
        named? (and (< 1 n) (__vs-isSym (-fnth form 1)))
        s1 (if named?
             (-vec2 (-fnth form 0) (-fnth form 1))
             (-vec1 (-fnth form 0)))
        i1 (if named? 2 1)]
    (if (and (< i1 n) (vs.form-runtime/isVector (-fnth form i1)))
      (-make-list
        (loop [i (+ i1 1) acc (arr-push s1 (-fnth form i1))]
          (if (< i n)
            (recur (+ i 1) (arr-push acc (shape-walk (-fnth form i) opts)))
            acc)))
      (if (and (< i1 n) (vs.form-runtime/isList (-fnth form i1)))
        (-make-list
          (loop [i i1 acc s1]
            (if (< i n)
              (recur (+ i 1) (arr-push acc (shape-walk (-fnth form i) opts)))
              acc)))
        (-make-list s1)))))

;; binding-vector forms: even slots are binding TARGETS (unwalked), odd
;; slots are value expressions (walked), body walks
(defn shape-walk-binding-arm [form opts]
  (let [bindings (-fnth form 1)
        nb (vs.form-runtime/formCount bindings)
        new-bindings (loop [i 0 acc (-vec0)]
                       (if (< i nb)
                         (recur (+ i 2)
                                (arr-push (arr-push acc (-fnth bindings i))
                                          (if (< (+ i 1) nb)
                                            (shape-walk (-fnth bindings (+ i 1)) opts)
                                            nil)))
                         acc))
        n (vs.form-runtime/formCount form)]
    (-make-list
      (loop [i 2 acc (-vec2 (-fnth form 0) (-make-vector new-bindings))]
        (if (< i n)
          (recur (+ i 1) (arr-push acc (shape-walk (-fnth form i) opts)))
          acc)))))

(defn shape-walk-default-arm [form opts]
  (let [n (vs.form-runtime/formCount form)]
    (-make-list
      (loop [i 0 acc (-vec0)]
        (if (< i n)
          (recur (+ i 1) (arr-push acc (shape-walk (-fnth form i) opts)))
          acc)))))

;; the `_meta` carry from a walked form onto its rebuilt twin — a JS-PROPERTY
;; WRITE, so only a JS-array `out` can take it. Measured (u5 r2, third cut,
;; 2026-09-12): `TypeError: Cannot create property '_meta' on number
;; '116604112'` on vs.wasm.parse and on the jit_wasm seed compile, the moment
;; `-js-obj?` began answering TRUE for a slab collection form (as form_runtime's
;; isObject bridge does) and the walkers descended into slab forms. A slab form
;; carries no JS properties: the meta is DROPPED there — exactly what the
;; second cut did silently, its `-js-obj? out` being false for every JS number,
;; a slab offset included. The slab-side meta slot is the arm that retires this
;; loss; named, not taken here.
(defn- -copy-meta [out form]
  (if (js/Array.isArray out) (-obj-set out "_meta" (-js-get form "_meta")) out))

;; STRUCTURE-AWARE walker — binding positions are never walked (rewriting
;; a destructuring PATTERN into a ctor call breaks the binding). Post-D1
;; this runs the phase-8 auto-deftype pass and NOTHING else.
(defn shape-walk-inner [form opts]
  (if (or (nil? form) (not (-js-obj? form)))
    form
    (if (-val-eq (vs.form-runtime/formCount form) 0)
      form
      (let [rewritten (if (and (-truthy? opts)
                               (-truthy? (-js-get opts "shapeCache"))
                               (__vs-isMap form))
                        (shape-walk-map-arm form opts)
                        nil)]
        (if (-truthy? rewritten)
          rewritten
          (if (vs.form-runtime/isVector form)
            (let [n (vs.form-runtime/formCount form)
                  out (-re-tag form
                        (loop [i 0 acc (-vec0)]
                          (if (< i n)
                            (recur (+ i 1) (arr-push acc (shape-walk (-fnth form i) opts)))
                            acc)))]
              (do (if (-truthy? (-js-get form "_meta"))
                    (-copy-meta out form)
                    nil)
                  out))
            (if (not (vs.form-runtime/isList form))
              form
              (let [head (-fnth form 0)
                    head-name (if (__vs-isSym head) (__vs-symName head) nil)]
                (if (-val-eq head-name "no-fuse")
                  form
                  (if (-val-eq head-name "auto-explain")
                    (if (< (vs.form-runtime/formCount form) 2)
                      form
                      (-list2 (-sym "quote")
                                                 (shape-walk (-fnth form 1) opts)))
                    (if (or (-val-eq head-name "defn") (-val-eq head-name "defn-"))
                      (shape-walk-defn-arm form opts)
                      (if (-val-eq head-name "def")
                        (shape-walk-def-arm form opts)
                        (if (or (-val-eq head-name "fn") (-val-eq head-name "fn*"))
                          (shape-walk-fn-arm form opts)
                          (if (and (or (-val-eq head-name "let") (-val-eq head-name "loop")
                                       (-val-eq head-name "binding") (-val-eq head-name "doseq")
                                       (-val-eq head-name "dotimes") (-val-eq head-name "for"))
                                   (vs.form-runtime/isVector (-fnth form 1)))
                            (shape-walk-binding-arm form opts)
                            (shape-walk-default-arm form opts)))))))))))))))

;; meta-preserving wrapper — reader location metadata survives rebuilds
(defn shape-walk [form opts]
  (let [out (shape-walk-inner form opts)]
    (if (and (-truthy? out)
             (not (-strict-eq out form))
             (-js-obj? out)
             (-truthy? form)
             (-truthy? (-js-get form "_meta"))
             (not (-truthy? (-js-get out "_meta"))))
      (do (-copy-meta out form) out)
      out)))

;; PUBLIC — the analyzer's per-form host leaf (analyzer.vs REGION 9)
(defn autoWalkForm [form opts] (shape-walk form opts))

;; ══ M9 — THE BUILT-IN MACRO EXPANDER, IN-MODULE ════════════════════════
;;
;; `expand-by-name` is the in-module twin of the generated registry tail
;; (`_VS_PORTED` in scripts/gen-ir-boot-artifact.mjs) plus its application
;; rule `macroFn(...form.slice(1))`. The registry is a NAME → expander-NAME
;; map, so the twin is NAME dispatch — a `cond` over the 60 rows (66 since the
;; comparison family joined, w9 lane wall-simd-le), the same
;; shape analyzer.vs's `vs-dispatch-special` uses for the 26 special forms
;; (:1277) and the shape jit_wasm.vs already lowers at 79 arms. No fn VALUES
;; cross this boundary: rule 11's fn-value table is the USER-macro table
;; (`__vs-nsMacroGet`), which analyzer.vs still consults FIRST and which this
;; does not touch.
;;
;; Argument split. The JS leg spreads `form.slice(1)` into the expander's
;; parameters, so each row here passes the same values positionally:
;;   fixed arity      → (expand-X (aget a 0) (aget a 1) …)   — a missing
;;                      argument reads `undefined` from `aget`, exactly what
;;                      the JS spread passes for a short form.
;;   variadic [x & r] → (x-core (aget a 0) (-tail-of a 1))     — the `-core`
;;                      sibling takes the rest as an explicit array, the
;;                      idiom this file already used for `when-let-core` /
;;                      `defn-core` / `if-let-core` ("Core takes body as a
;;                      JS array so when-first can chain without apply").
;;                      Every `expand-X` keeps its variadic signature, so the
;;                      JS leg's registry application is unchanged.
;;   multi-arity      → dispatched on (.-length a): if-not / if-let / if-some
;;                      are the only three, and their 2-arity passes `nil`
;;                      for `else` where the JS spread passes `undefined`.
;;
;; `comment` returns nil BY CONTRACT (expand-comment), so "nil expansion"
;; cannot mean "not a macro": membership is a separate question, answered by
;; analyzer.vs's `vs--lookup-macro`. test/vs/macros_by_name_test.vs pins the
;; two lists against each other.
(defn expand-by-name [name form]
  (let [a (form-tail form)
        n (vs.form-runtime/formCount a)]
    (cond
      (-val-eq name "->")              (thread-first-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "->>")             (thread-last-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "as->")            (as-thread-core (-fnth a 0) (-fnth a 1) (-tail-of a 2))
      (-val-eq name "some->")          (some-chain (-fnth a 0) (-tail-of a 1) true)
      (-val-eq name "some->>")         (some-chain (-fnth a 0) (-tail-of a 1) false)
      (-val-eq name "cond->")          (cond-thread-chain (-fnth a 0) (-tail-of a 1) true)
      (-val-eq name "cond->>")         (cond-thread-chain (-fnth a 0) (-tail-of a 1) false)
      (-val-eq name "when")            (when-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "when-not")        (when-not-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "when-let")        (when-let-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "lazy-seq")        (lazy-seq-core a)
      (-val-eq name "when-first")      (when-first-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "when-some")       (when-some-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "if-not")          (if (> n 2)
                                   (-if-not3 (-fnth a 0) (-fnth a 1) (-fnth a 2))
                                   (-if-not2 (-fnth a 0) (-fnth a 1)))
      (-val-eq name "if-let")          (if (> n 2)
                                   (if-let-core (-fnth a 0) (-fnth a 1) (-fnth a 2) "if_let__" false)
                                   (if-let-core (-fnth a 0) (-fnth a 1) nil "if_let__" false))
      (-val-eq name "if-some")         (if (> n 2)
                                   (if-let-core (-fnth a 0) (-fnth a 1) (-fnth a 2) "if_some__" true)
                                   (if-let-core (-fnth a 0) (-fnth a 1) nil "if_some__" true))
      (-val-eq name "cond")            (cond-core a)
      (-val-eq name "condp")           (condp-core (-fnth a 0) (-fnth a 1) (-tail-of a 2))
      (-val-eq name "case")            (case-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "and")             (and-core a)
      (-val-eq name "or")              (or-core a)
      (-val-eq name "defn")            (defn-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "defn-")           (defn-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "defonce")         (expand-defonce (-fnth a 0) (-fnth a 1))
      (-val-eq name "doto")            (doto-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "dotimes")         (dotimes-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "assert")          (expand-assert (-fnth a 0) (-fnth a 1))
      (-val-eq name "declare")         (declare-core a)
      (-val-eq name "bound-fn")        (bound-fn-core a)
      (-val-eq name "binding")         (binding-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "time")            (expand-time (-fnth a 0))
      (-val-eq name "async")           (async-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "no-fuse")         (expand-no-fuse (-fnth a 0))
      (-val-eq name "auto-explain")    (expand-auto-explain (-fnth a 0))
      (-val-eq name "comment")         nil
      (-val-eq name "for")             (expand-for (-fnth a 0) (-fnth a 1))
      (-val-eq name "doseq")           (doseq-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "defmulti")        (expand-defmulti (-fnth a 0) (-fnth a 1))
      (-val-eq name "defmethod")       (defmethod-core (-fnth a 0) (-fnth a 1) (-tail-of a 2))
      (-val-eq name "defrecord")       (defrecord-core (-fnth a 0) (-fnth a 1) (-tail-of a 2))
      (-val-eq name "extend-protocol") (extend-protocol-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "in")              (in-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "future")          (future-core a)
      (-val-eq name "spawn")           (spawn-core a)
      (-val-eq name "pmap")            (expand-pmap (-fnth a 0) (-fnth a 1))
      (-val-eq name "pmap-sync")       (expand-pmap-sync (-fnth a 0) (-fnth a 1) (-fnth a 2))
      (-val-eq name "with-out-str")    (with-out-str-core a)
      (-val-eq name "with-precision")  (with-precision-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "+>")              (path-thread (-fnth a 0) (-tail-of a 1) false)
      (-val-eq name "+>>")             (path-thread (-fnth a 0) (-tail-of a 1) true)
      (-val-eq name "x>")              (fused-thread-first (-fnth a 0) (transducify-thread (-tail-of a 1) false))
      (-val-eq name "x>>")             (path-thread (-fnth a 0) (transducify-thread (-tail-of a 1) false) true)
      (-val-eq name "=>")              (fused-thread-first (-fnth a 0) (transducify-thread (-tail-of a 1) true))
      (-val-eq name "=>>")             (path-thread (-fnth a 0) (transducify-thread (-tail-of a 1) true) true)
      (-val-eq name "deftest")         (deftest-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "testing")         (testing-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "is")              (expand-is (-fnth a 0) (-fnth a 1))
      (-val-eq name "are")             (are-core (-fnth a 0) (-fnth a 1) (-tail-of a 2))
      (-val-eq name "when-var-exists") (when-var-exists-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "p/thrown?")       (m08-thrown-body a)
      ;; the comparison family: an expansion only off two operands (builtin-macro-form?)
      (-val-eq name "<")               (compare-core name form)
      (-val-eq name "<=")              (compare-core name form)
      (-val-eq name ">")               (compare-core name form)
      (-val-eq name ">=")              (compare-core name form)
      (-val-eq name "=")               (compare-core name form)
      (-val-eq name "not=")            (compare-core name form)
      :else nil)))

;; The membership half of the same table, in the module that owns it: true
;; for exactly the 66 names `expand-by-name` answers. analyzer.vs keeps its
;; own copy as `vs--lookup-macro` (the `__vs-isSpecialForm` / strset-pred
;; shape it already lowers natively); this one is what the `deftest` pins
;; both against, so a row added to one list and not the other is a red test
;; rather than a silently unexpanded macro.
(defn builtin-macro-name? [name]
  (cond
    (-val-eq name "->") true               (-val-eq name "->>") true
    (-val-eq name "as->") true             (-val-eq name "some->") true
    (-val-eq name "some->>") true          (-val-eq name "cond->") true
    (-val-eq name "cond->>") true          (-val-eq name "when") true
    (-val-eq name "when-not") true         (-val-eq name "when-let") true
    (-val-eq name "lazy-seq") true         (-val-eq name "when-first") true
    (-val-eq name "when-some") true        (-val-eq name "if-not") true
    (-val-eq name "if-let") true           (-val-eq name "if-some") true
    (-val-eq name "cond") true             (-val-eq name "condp") true
    (-val-eq name "case") true             (-val-eq name "and") true
    (-val-eq name "or") true               (-val-eq name "defn") true
    (-val-eq name "defn-") true            (-val-eq name "defonce") true
    (-val-eq name "doto") true             (-val-eq name "dotimes") true
    (-val-eq name "assert") true           (-val-eq name "declare") true
    (-val-eq name "bound-fn") true         (-val-eq name "binding") true
    (-val-eq name "time") true             (-val-eq name "async") true
    (-val-eq name "no-fuse") true          (-val-eq name "auto-explain") true
    (-val-eq name "comment") true          (-val-eq name "for") true
    (-val-eq name "doseq") true            (-val-eq name "defmulti") true
    (-val-eq name "defmethod") true        (-val-eq name "defrecord") true
    (-val-eq name "extend-protocol") true  (-val-eq name "in") true
    (-val-eq name "future") true           (-val-eq name "spawn") true
    (-val-eq name "pmap") true             (-val-eq name "pmap-sync") true
    (-val-eq name "with-out-str") true     (-val-eq name "with-precision") true
    (-val-eq name "+>") true               (-val-eq name "+>>") true
    (-val-eq name "x>") true               (-val-eq name "x>>") true
    (-val-eq name "=>") true               (-val-eq name "=>>") true
    (-val-eq name "deftest") true          (-val-eq name "testing") true
    (-val-eq name "is") true               (-val-eq name "are") true
    (-val-eq name "when-var-exists") true  (-val-eq name "p/thrown?") true
    (-val-eq name "<") true                (-val-eq name "<=") true
    (-val-eq name ">") true                (-val-eq name ">=") true
    (-val-eq name "=") true                (-val-eq name "not=") true
    :else false))

;; The FORM half, which the analyzer asks before it applies a built-in macro
;; (vs-analyze-macro-call): false exactly for a form that is its own
;; expansion — a comparison at operand count 2 (the legs' arity) or 0, which
;; `compare-core` answers unchanged and re-analysis would expand forever.
;; Every other name in the table expands at every arity.
(defn builtin-macro-form? [name form]
  (if (-cmp-name? name)
    (let [n (- (vs.form-runtime/formCount form) 1)]
      (if (-val-eq n 2) false (if (-val-eq n 0) false true)))
    true))
