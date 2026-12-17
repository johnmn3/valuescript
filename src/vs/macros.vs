;; macros.vs — built-in macro expanders (ns vs.macros).
;;
;; Each `expand-*` defn takes the macro call's argument forms (spread, as
;; the applyMacro contract delivers them) and returns one reader form.
;; Compiled variadic fns take native JS rest params (`_fnself(l0, ...l1)`),
;; so the spread contract needs no adapter. The file also carries the
;; expander's small mutable state (the MACROSTATE atoms) and the purity /
;; fusion helpers the auto-par rewrite uses.
;;
;; FORM MODEL: lists/vectors/maps/sets are reader FORMS — a JS array
;; stamped `._type`, or (lists and vectors) a bare slab FORM offset;
;; SYMBOLS are marker strings; KEYWORDS are {_type:'keyword', name, ns}
;; objects. Forms are read only through the polymorphic accessors (see
;; FORMS ARE POLYMORPHIC below).
;;
;; VOCABULARY: this file is written in the NATIVE INTEROP DIALECT, in
;; three bands and nothing else:
;;   1. the six `__vs-*` predicates the EMITTER inlines as intrinsics —
;;      isSym / symName / symNs / isKeyword / isMap / isStr. These
;;      produce no `$.<name>` read at all.
;;   2. the two `typeof` questions, answered by native `defn-` members
;;      `-num?` and `-js-obj?` (see the block below `-nil-or-bool?`).
;;      `-js-obj?`'s nil -> TRUE arm (JS `typeof null === "object"`) is
;;      load-bearing in `flag-from-map` (the plain-JS-object arm, which a
;;      null `meta` must reach) and the native body pins it explicitly.
;;   3. qualified calls into three namespaces:
;;      vs.reader-host (sym / keyword / symMeta / withSymMeta / isSet /
;;      makeMap / makeSet), vs.form-runtime (formNth / formCount / isList /
;;      isVector / isNumberForm / makeList / makeVector) and
;;      vs.kernel-collections (reader_accum_new / reader_accum_push); see
;;      SPELLING below.
;; Everything else is direct interop: `(.m x …)` method calls, `(aget …)`
;; / `(aset …)` bracket ops, `js/Object.is`, `js/Boolean`, `js/String`,
;; `js/Array.isArray`, `(.-length …)`, `(.-name …)`, and the `defn-`
;; helper block below. `.-name` on a keyword reads through `$.propOrGet`.
;;
;; GENSYM: there is no host gensym bridge. Most expanders mint temps
;; per-expansion from 0 (`tmp-sym`, spelled `prefix + n`), distinct
;; WITHIN one expansion by threading the counter through recursion.
;; Nesting is capture-safe lexically: every temp is bound by the `let`
;; its own expansion emits and read only within that let's body, before
;; any same-prefix inner binding. A parity gate canonicalizes
;; /^(?:\w+?__)\d+$/ temps by first-appearance order, so outputs compare
;; independent of numbering. The one exception is `is`, which draws from
;; the process-global gensym counter (see MACROSTATE and the `is`
;; note).
;;
;; Thread-safety (CLAUDE.md, auto-parallelizing runtime rule): every
;; EXPANDER below is pure over its arguments — no module-level mutable
;; state, no identity-keyed caches — safe under worker-side fn
;; reconstruction. The three MACROSTATE atoms below the ns form are the
;; exception: they are VS atoms precisely so the state lives in one
;; holder instead of per-thread JS heap.
;;
;; ─── Sections ───────────────────────────────────────────────────────
;;   native interop helpers, form accumulator vocabulary, the typeof
;;     predicates, MACROSTATE, small shared helpers
;;   expanders by family: threading arrows, conditionals, boolean and
;;     comparison chains, definition forms, comprehensions, multimethods
;;     / records / protocols (and their native-target types), cross-thread
;;     eval, I/O capture, injest path/transducer threading, clojure.test
;;   analysis helpers: fusion-flag metadata, purity inference, the
;;     transducible-head roster, the auto-deftype shape family
;;   the built-in macro expander (dispatch by head symbol), at the end.
(ns vs.macros)

;; ── NATIVE INTEROP HELPERS ────────────────────────────────────────────
;;
;; Small object/array/string helpers spelled in the interop dialect.
;; `defn-` keeps them ns-internal, so they are not part of the
;; namespace's exported surface.
;;

;; -obj-set: (o, k, v) => { o[k] = v; return o; } — native `aset` returns
;; v, not o, so the `do` wrapper is not optional.
;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
;; P2.6 re-base (Branch A at-form rule): names the merge of landing A (3659ca036) uses before their defn —
;; census4 over the merged corpus
(declare -leg-field-arity-l -leg-field-impls-l)
(declare -val-eq arr-push kw-named? defn-strip-trail-meta -make-map expand-deftype-leg-k*
  expand-deftype-leg-kh* is-transducible? auto-walk-form auto-walk-list auto-walk-def auto-walk-defn
  auto-walk-doseq auto-walk-dotimes auto-walk-fn auto-walk-for auto-walk-let
  shape-walk amap-core areduce-core builtin-macro-name? defstruct-core memfn-core proxy-core pvalues-core while-core
  with-open-core -auto-par-refusal -group-refusal builtin-macro-form? expand-by-name path-thread purity-infer
  transducify-auto-par)

(defn- -obj-set [o k v] (do (aset o k v) o))

;; -obj: (...kvs) => { const o = {}; for (i…) o[kvs[i]] = kvs[i+1]; return o; }
;; `[& kvs]` lowers to native JS rest params, so kvs IS the args array.
(defn- -obj [& kvs]
  (let [n (.-length kvs)]
    (loop [i 0 o (js/Object.)]
      (if (< (+ i 1) n)
        (recur (+ i 2) (-obj-set o (aget kvs i) (aget kvs (+ i 1))))
        o))))



;; Re-tagging a form under another form's kind is `-re-tag` (below); it
;; rebuilds through a consume boundary rather than writing `._type`,
;; which would be a silent no-op on a slab form.

;; -last-segment: (n) => (n.includes("/") ? n.split("/").pop() : n) —
;; spelled over lastIndexOf + slice, the two string methods the native
;; target handles directly (`.split` + `.pop` would each be a host
;; crossing on the analyze path).
(defn- -last-segment [n]
  (let [i (.lastIndexOf n "/")] (if (< i 0) n (.slice n (+ i 1)))))
;; a list head's name for the transducer roster: n itself when bare, its last
;; segment when it names clojure.core or cljs.core (what syntax-quote writes),
;; nil for any other namespace's -- `str/replace` is clojure.string's, never
;; the `replace` transducer, so `(-> s (str/replace "a" "b"))` is not fused.
;; Written over -last-segment and `str`, no method call of its own: a member
;; whose module calls a host-served method (`.lastIndexOf`, `.slice`: the
;; h.c1 / h.c2 legs) is dropped by THE LINK's DROP_HC rule in favour of the
;; template's member, and a new defn has none -- its seven callers were bound
;; to a throw stub (chain gen2, 2026-10-17 12:05 AM ET: `UNRESOLVED
;; vs.macros/-core-head-name x7`).
(defn- -core-head-name [n]
  (let [seg (-last-segment n)]
    (if (-val-eq seg n)
      n
      (if (or (-val-eq n (str "clojure.core/" seg)) (-val-eq n (str "cljs.core/" seg)))
        seg
        nil))))

;; even? over a form COUNT (never negative), without `mod` or `quot` (neither
;; is served in this namespace's member build: -f1-even?'s note) — its low
;; bit, as -leg-align's alignment test reads one. (The old body divided by 2
;; and truncated, which assumed `/` answers a double.)
(defn- -even? [n] (= 0 (bit-and n 1)))

;; ── FORM ACCUMULATOR VOCABULARY ───────────────────────────────────────
;;
;; The expansion accumulators are the reader's core-vocab ACCUMULATOR PAIR
;; `reader-accum-new` / `reader-accum-push`, spelled here as
;; `vs.kernel-collections/reader_accum_new` / `reader_accum_push` (the same
;; accumulator-new / accumulator-push bodies; see SPELLING below): push
;; RETURNS the accumulator, order is forward-append, and the consume
;; boundary is form_runtime's `makeList` / `makeVector`, spelled
;; `vs.form-runtime/makeList` — in the JS runtime the form_runtime bridges
;; (makeList -> produceList, a slab form when the items are encodable,
;; else a `_type` array); native, the `ml` / `mv` exports of
;; program-runtime.wat. Neither the pair nor the accumulator leaves the
;; slab on the native target: `reader-accum-new` / `-push` lower through
;; jit_wasm.vs's `w5-uni-env?` arm to k.vc / k.vj, the always-present
;; imports — no JS-heap array is built anywhere, which is what lets these
;; helpers FRAME.
;;
;; FORMS ARE POLYMORPHIC, AND THIS FILE READS THEM ONLY THROUGH THE
;; ANALYZER'S ACCESSORS. A form the analyzer hands the expander is EITHER
;; a JS `_type` array OR a bare slab FORM offset — per form, in the same
;; program (produceList mints a slab form exactly when every item is
;; encodable). `aget` / `.-length` on the offset answer undefined, and
;; `.slice` throws (measured: `TypeError: l0.slice is not a function` at
;; form-tail). The polymorphic accessors are form_runtime's, spelled
;; QUALIFIED — `vs.form-runtime/formNth` / `formCount` / `isList` /
;; `isVector` / `isNumberForm` (the analyzer reads the same bodies as
;; `form-nth` / `form-count` / `form-list?` / `form-vector?`); natively
;; they are the `fnth` / `fc` / `isls` / `isvc` / `isnumf` exports. Every
;; form read in this file goes through them; `aget` / `.-length` survive
;; only on JS objects keyed by string (-obj, -js-get, the fusion-flag map)
;; and on strings.
;;
;; SPELLING: every cross-module read in this file is QUALIFIED with the
;; owning ns — `vs.form-runtime/…`, `vs.reader-host/…`,
;; `vs.kernel-collections/…` — never the bare `__vs-*` mirror or a
;; core-vocab bare name. A qualified name resolves to that namespace's
;; named export (in the JS runtime, through the qualified-key arm: bridge
;; table, then munge of the short name, reaching the same bridge row the
;; analyzer's `__vs-*` read reaches); natively, each qualified name is
;; one alias row onto the arm the analyzer's spelling already has. A
;; bare spelling would instead need its own seam row per name, and seam
;; rows are kept from growing.
;;
;; WHY THE WIDTHS ARE SEPARATE MEMBERS (measured, not stylistic): a rest
;; parameter (and a multi-arity dispatch) packs a JS-heap args array at
;; the CALLER, so every call site of a variadic `-arr` / `-obj` /
;; `expand-if-not` is a host call even though the callee is a compiled
;; member. Fixed arity is the fix: `-acc0` … `-acc6`, `-list1` …,
;; `-vec0` … below.
;;
;; AN ACCUMULATOR CANNOT BE READ BACK (measured: the ir wire fails with
;; `$.$ns.vs.reader/make-list is not a function`). So a value that any
;; site reads with `aget` / `.-length` is CONSUMED into a form first;
;; only write-only accumulators stay accumulators.
(defn- -acc0 [] (vs.kernel-collections/reader_accum_new))
(defn- -acc1 [a] (vs.kernel-collections/reader_accum_push (vs.kernel-collections/reader_accum_new) a))
(defn- -acc2 [a b] (vs.kernel-collections/reader_accum_push (-acc1 a) b))
(defn- -acc3 [a b c] (vs.kernel-collections/reader_accum_push (-acc2 a b) c))
(defn- -acc4 [a b c d] (vs.kernel-collections/reader_accum_push (-acc3 a b c) d))
(defn- -acc5 [a b c d e] (vs.kernel-collections/reader_accum_push (-acc4 a b c d) e))
(defn- -acc6 [a b c d e f] (vs.kernel-collections/reader_accum_push (-acc5 a b c d e) f))

;; one element onto an accumulator
(defn- -acc-push [a x] (vs.kernel-collections/reader_accum_push a x))

;; the form read, BOUNDED: the expanders lean on undefined past the end
;; for every optional trailing argument (the `is` message, an `if-let`
;; else, …); `form-nth` past a slab form's count reads garbage and
;; `from-val` traps (RuntimeError: memory access out of bounds, measured
;; on `(is (= 1 1))`). UNDEFINED past the end — exactly what `aget`
;; answers: `-defined?` is `x !== undefined`, so a nil here would flip
;; every `(-defined? (-fnth …))` branch (measured: m08-subst substituted
;; nil for an unmatched symbol, and the some-> chain stopped
;; short-circuiting).
(defn- -fnth [f i] (if (< i (vs.form-runtime/formCount f)) (vs.form-runtime/formNth f i) js/undefined))
;; a collection FORM of any kind, on any rep — the polymorphic guard for a walk's
;; descent. A JS-array-only test (`(instance? js/Array form)`) would miss
;; slab forms: a slab-form `are` template would come back from m08-subst
;; unsubstituted, its free symbols evaluating to nil / NaN (measured).
;; Maps and sets are JS arrays here (form_runtime encodable?); lists and
;; vectors go through the bridges.
(defn- -coll-form? [x] (if (vs.form-runtime/isList x) true (if (vs.form-runtime/isVector x) true (if (form-map? x) true (vs.reader-host/isSet x)))))

;; every element of a FORM (a slab FORM offset or a `._type` array) from
;; index k onward, appended onto an accumulator. The walk reads through
;; the polymorphic accessors `formCount` / `formNth` — `.-length` /
;; `aget` are NOT polymorphic (see FORMS ARE POLYMORPHIC above).
;;
(defn- -acc-onto [acc coll k]
  (let [n (vs.form-runtime/formCount coll)]
    (loop [i k a acc]
      (if (< i n) (recur (+ i 1) (vs.kernel-collections/reader_accum_push a (-fnth coll i))) a))))
(defn- -acc-into [acc coll] (-acc-onto acc coll 0))
(defn- -acc-from [coll k] (-acc-onto (vs.kernel-collections/reader_accum_new) coll k))

;; the consume boundaries, as this module's own one-arg members. Each takes an
;; ACCUMULATOR (the reader's contract: produceList / the `ml` arm consume a
;; T_VEC accumulator) OR a FORM — a re-tag (vector -> list) or a fresh copy —
;; which is re-seeded through an accumulator first. Measured: handing a
;; slab-form offset straight to the boundary reaches produceList's
;; `.every` (TypeError: l1.every is not a function) at `(when true 1)`;
;; `(-make-list (-form-into …))` compositions hand a FORM to the
;; boundary. A plain accumulator passes through: `isVector` / `isList`
;; are false on a kernel vec root, on a knc handle and on an unbranded
;; JS array.
;;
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

;; (head . tail) and (form ‥ x) — list cons and snoc. `.concat` on an
;; array receiver has no native arm (the native string-method arms are
;; charAt/charCodeAt/endsWith/includes/indexOf/lastIndexOf/slice/
;; startsWith/substring, all STRING receivers), so these members build
;; the result natively instead.
(defn- -list-cons [head tail] (-make-list (-acc-into (-acc1 head) tail)))
(defn- -list-snoc [form x] (-make-list (-acc-push (-acc-from form 0) x)))

;; rest of a form from index k as a FORM. Array `.slice` has no native
;; arm (`.slice` is native only for a STRING receiver), so the tail is
;; rebuilt through an accumulator; the string slices in `bare-name`
;; stay as they are.
(defn- -tail-of [f k] (-make-vector (-acc-from f k)))
(defn- -vec6 [a b c d e f] (-make-vector (-acc6 a b c d e f)))

;; FORM-append: read-back sites (`.-length` / `aget` / a later append) need a
;; FORM, not a write-only accumulator (see AN ACCUMULATOR CANNOT BE READ
;; BACK above), so these re-seed from the form and consume again. The widths here are macro
;; arities — single digits — so the re-seed is bounded by the form it copies.
(defn- -form-conj [f x] (-make-vector (-acc-push (-acc-from f 0) x)))
(defn- -form-conj2 [f a b] (-make-vector (-acc-push (-acc-push (-acc-from f 0) a) b)))
(defn- -form-conj3 [f a b c] (-make-vector (-acc-push (-acc-push (-acc-push (-acc-from f 0) a) b) c)))
(defn- -form-into [f g] (-make-vector (-acc-into (-acc-from f 0) g)))
(defn- -form-into-from [f g k] (-make-vector (-acc-onto (-acc-from f 0) g k)))

;; re-tag — rebuild `items` (a FORM or an accumulator) under the proto form's
;; kind, through a consume boundary on every arm. LIST / VECTOR: this
;; module's own boundaries. MAP / SET: the reader-host consume seams
;; `makeMap` / `makeSet` (they resolve an accumulator or a form alike,
;; then brand; natively the `mm` / `ms` exports). A property write
;; (`(set! (.-_type arr) t)`) is not used: on a slab-form offset it is a
;; silent no-op, so a map rebuilt from all-encodable items would come
;; back as a VECTOR (measured).
;;
(defn- -re-tag [proto items]
  (if (vs.form-runtime/isList proto)
    (-make-list items)
    (if (vs.form-runtime/isVector proto)
      (-make-vector items)
      (if (form-map? proto)
        (vs.reader-host/makeMap (-as-accum items))
        (vs.reader-host/makeSet (-as-accum items))))))


;; -js-get: (o, k) => (o == null ? null : o[k]). `aget` emits a direct
;; bracket read.
(defn- -js-get [o k] (if (nil? o) nil (aget o k)))
;; a fn value on the native target is a closure block; `fn?` (`fnq` in a
;; linked program) answers that. The JS `Function` global does not exist
;; there, so an `instance?` test against it would reach an unresolved
;; `host-instance`.
(defn- -js-fn? [x] (fn? x))



;; -throw-err: (msg) => { throw new Error(msg); }. emit-throw wraps the
;; throw in an IIFE, so the call sites keep their expression position
;; unchanged. The thrown value is a catchable IllegalArgumentException (the
;; shape every other throw of this file takes): `(throw (js/Error. msg))`
;; tripped a linked program (`RUN-TRIP form 0 ex-info`, MEASURED 2026-10-13 on
;; the committed builder for (vs.macros/m-auto-par-min-size-set -1)) -- a trip
;; nothing catches, so the setter's contract was untestable (L06 C11).
(defn- -throw-err [msg] (throw (vs.core/prog-h-throwable "java.lang.IllegalArgumentException" msg)))

;; ── vs.reader-host calls ──────────────────────────────────────────────
;; sym / keyword / symMeta / withSymMeta / isSet / makeMap / makeSet
;; stay OWNED by the reader: the symbol spelling (SYM_PREFIX / SYM_NS_SEP), the
;; {_type:"keyword", name, ns} shape and the reader's meta side-tables are
;; that module's state, and replicating them here would fork the form
;; model. `(vs.reader-host/x …)` emits `$.$ns["vs.reader-host/x"](…)`,
;; which resolves to that namespace's named export.
;;
;; The two wrappers exist only to supply the 2nd arity (ns) the 1-arg
;; call sites elide, as nil.
(defn- -sym [n] (vs.reader-host/sym n nil))
;; a core form's head, qualified as Clojure's own expansions write it (`clojure.core/deftype`): a namespace that
;; replaced the bare name (F1, analyzer.vs special-head-replaced?: eve.alpha's extend-type macro) never receives this
;; expansion's form; the analyzer dispatches clojure.core/<special> to the special form itself (core-head-form)
;; core functions an expansion calls are written through -core-sym (clojure.core/<n>), as Clojure's syntax-quote writes
;; them: a namespace that excludes `get` and defines its own (vs.fetch's HTTP GET, eve.obj's field read) must not have
;; a defrecord, protocol, multimethod, threading or reify expansion call it (M0, 2026-10-25: every (-sym "get"))
(defn- -core-sym [n] (vs.reader-host/sym n "clojure.core"))
(defn- -kw [n] (vs.reader-host/keyword n nil))

;; -val-eq: (a, b) => (a === b) || (a == null && b == null). `===` differs
;; from js/Object.is on exactly two pairs — (NaN, NaN) and (+0, -0) — and
;; -strict-eq handles both (cross-checked against `===` over 529 value
;; pairs with 0 mismatches). js/Number.isFinite is false for every
;; non-number, so the zero arm can never fire on a non-numeric operand.
;;
;; Why not `identical?` (which IS `===`): this namespace installs before
;; the runtime is booted, and identical? / number? / = are core-band
;; members not available at that point. So `===` has no native spelling
;; available to this file; every caller that wants `===` routes through
;; -strict-eq instead of reaching for js/Object.is itself.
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

;; -kw-is?: x is a keyword named nm — by name, -feq's idiom. Two (-kw "p1") are distinct objects: MEASURED 2026-11-09
;; on builder 296c9af4, (identical? k k') and (= k k') both false, so every F5 kind test (:p1, :go) and flag test
;; (:twice-defined, :dynamic, :macro) made through -val-eq answered false.
(defn- -kw-is? [x nm]
  (if (reader-keyword? x) (-val-eq (.-name x) nm) false))

;; -defined?: (x) => x !== undefined. Below -strict-eq so it can borrow the
;; file's one `===` instead of reaching for js/Object.is a second time.
(defn- -defined? [x] (not (-strict-eq x js/undefined)))

;; -nil-or-bool?: x === null || x === undefined || typeof x === "boolean".
;; The boolean domain is exactly {true, false}, so no typeof is needed.
(defn- -nil-or-bool? [x]
  (if (nil? x) true (if (-strict-eq x true) true (-strict-eq x false))))

;; ── THE TWO typeof QUESTIONS, NATIVE ──────────────────────────────────
;; `typeof x === "number"` and the JS is-object test have no typeof form
;; in this dialect; both are decided natively here.
;;
;; -num? = `typeof x === "number"` — asked of a FORM, to keep a number literal
;; out of `-js-obj?`'s object arm. A bare number
;; may be a slab collection form's OFFSET; `typeof` (and `number?`) would take
;; the collection for a number and `-js-obj?` would answer false for it — the
;; walkers would then return a slab form unwalked. form_runtime's isNumberForm
;; asks the question the callers mean (registry first: a slab form is never a
;; number form; nil -> false), so a slab form is judged the object it is — the
;; same answer a `_type` array gets.
(defn- -num? [x] (vs.form-runtime/isNumberForm x))
;; -js-obj? = `x !== undefined && (x === null || (typeof x !== "function"
;; && Object(x) === x))`. Written out over the domain the form model actually
;; carries: undefined -> false; NIL -> TRUE (the load-bearing arm — the
;; `typeof null === "object"` branch `flag-from-map` relies on); a function ->
;; false; a STRING -> false (symbols are marker strings in this form model,
;; so `Object(sym) !== sym`); a number FORM -> false; a boolean -> false;
;; everything else (a `._type` array — list / vector / map / set — a keyword
;; object, a plain object, and a slab collection form —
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
        (if (analyzer-string? x)
          false
          (if (-num? x)
            false
            (if (-nil-or-bool? x) false true)))))
    false))

;; -finite-num?: (x) => Number.isFinite(x) — true only for a number that
;; is neither NaN nor ±Infinity, and false for every non-number without
;; coercing.
(defn- -finite-num? [x] (js/Number.isFinite x))

;; -truthy?: (x) => Boolean(x) — JS truthiness, which is NOT the `if`
;; form's truthiness: VS `if` lowers to `$.truth_(test)`, where only nil
;; and false are falsy, while JS also counts 0, -0, "" and NaN. So
;; `(if x true false)` would silently change the answer for a form that
;; IS the number 0 or the empty string — e.g. `(assert e 0)`, whose
;; second argument is treated as "no message". The five falsy cases are
;; spelled out instead: nil, false, 0 (which `===` also matches for -0),
;; "", and NaN (the only value not identical to itself). BigInt 0n is the
;; one JS falsy value not covered; no reader form is a BigInt.
;;
;; -in-arr?: Set.prototype.has over a string table, natively. The tables
;; below (missing vars, pure / impure builtins, transducible heads) and
;; the per-scope locals are MEMBERSHIP-ONLY, so a JS Set buys nothing
;; the array does not already carry, and the tables cost no host call
;; and no set constructor at install time (this namespace installs
;; before the runtime is booted). The lookup is a linear scan instead of
;; a hash probe; every caller is the cold purity/expansion path, never a
;; per-node loop.
;;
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

;; ── MACROSTATE ────────────────────────────────────────────────────────
;;
;; The expander's mutable state, held in THE RUNTIME ATOM — vs.core/
;; runtime-atom, the slab's one runtime atom (kernel program_runtime.vs
;; pm_runtime_atom: minted once per slab at its header cell and addressed
;; by every context in the process), under these entries of its map:
;;   :vs.macros/gensym-counter      — read by `is` (via m-gensym)
;;   :vs.macros/auto-par-chunk-size — read by flush-par-xfs / flush-split-merge
;;   :vs.macros/auto-par-min-size   — RETIRED by U2.2 HOOK: the cost gate's
;;                              threshold; its only readers (the gate in
;;                              expand-auto-par-thread-last, auto-explain's
;;                              classification of the auto-par>> shape) are
;;                              deleted with the shape; no longer read or
;;                              written by this file.
;;
;; Why not atoms of this namespace's own (F8; John's ruling of
;; 2026-10-16: build the unbuilt channel — compiler/analyzer state is
;; runtime-atom data, available to macros): a top-level atom def is one
;; holder PER INSTANCE of this file, and a process holds more than one
;; instance of the expander's state — the compiled program's vs.macros
;; and the runtime compiler's are distinct instances with distinct
;; cells. Measured on the pre-fix builder, in one process: the program
;; drew gensyms 1, 2 from its counter; the engine's `is` expansion drew
;; 1, 2 again from its own; the program's next draw was 3 — and the
;; cost gate read a holder the program's setter had not reliably
;; written (l06_c11_cost_gate_test read 18 passed / 2 failed). VSv1
;; never saw the split: its macro state lived in the one global `$`
;; registry. The wasm port's one process-wide store is the runtime
;; atom, so the entries live there — the program's setter, the engine's
;; gate and eval address the same atom and the same map. (Wave B's
;; one-holder attempt put the cell in vs.core's var registry; a
;; registry is per-instance too, and it measured no change.)
;;
;; Defaults are read-side (1 / 1024 / 1024), so no install step exists
;; and nothing runs at this file's load: a fresh slab's nil answers the
;; defaults, and a statically compiled artifact — which never expands
;; at run time — carries no macro-time state of its own. The entries
;; appear only where a runtime atom is actually written.
;;
;; The write is one `swap!` of the runtime atom (a change arbitrated
;; by a regular atom swap, so two contexts writing at once lose no
;; entry) whose fn assocs through the kernel's own slab-map row,
;; `vs.core/rt-map-assoc`, seeded by `vs.core/rt-map0` when the root
;; is still nil. The plain spellings do not serve here: this file's
;; fns run as MEMBERS of the builder (docs/compiler-members.md), and
;; from member-compiled code a bare `assoc` binds the host.construct
;; leg stub and a bare `compare-and-set!` binds a name stub — both
;; RUN-TRIP on first use, measured by member-check bisection (the
;; first chain with the plain spellings compiled clean and GEN2 ==
;; GEN3 byte-identical, then walled every nontrivial program compile
;; and tripped both write fns at run time). `swap!`, `deref`, `get`
;; and the `(vs.core/rt-…)` rows are the member-served spellings.
;;
;; The gensym counter is process-global by contract (a slab is its
;; process's runtime).

(defn- -macro-state
  "the runtime atom's value: the macro-state map, nil before any write"
  []
  (deref (vs.core/runtime-atom)))

(defn- -macro-state-assoc
  "st with k -> v, as a slab map: rt-map-assoc over an rt-map0 seed
   when st is still nil (a fresh slab's root)"
  [st k v]
  (vs.core/rt-map-assoc (if (nil? st) (vs.core/rt-map0) st) k v))

(defn- -macro-state-put!
  "assoc one macro-state entry into the runtime atom, by one swap"
  [k v]
  (swap! (vs.core/runtime-atom) (fn [st] (-macro-state-assoc st k v))))

;; (m-gensym "expected__") → the symbol expected__<n> (prefix + counter,
;; counter post-incremented), so output compares equal under the gate's
;; temp canonicalizer with no special case. The draw is one swap: the
;; counter the draw leaves behind is n + 1, so two contexts drawing at
;; once can never mint the same temp.
;;
(defn m-gensym [prefix]
  (let [new-st (swap! (vs.core/runtime-atom)
                      (fn [st] (-macro-state-assoc st :vs.macros/gensym-counter
                                                   (+ (get st :vs.macros/gensym-counter 1) 1))))]
    (-sym (str prefix (- (get new-st :vs.macros/gensym-counter) 1)))))

;; auto-par-fuse cost-model thresholds. The chunk size is read by
;; flush-par-xfs / flush-split-merge (they embed it in the expansion).
;; The min size is RETIRED by U2.2 HOOK, named here rather than silently
;; kept: it was the phase-1 cost gate's threshold, read only by
;; expand-auto-par-thread-last (-gate-fires?) and by auto-explain's
;; classification of the auto-par>> shape; the gate, the expander and
;; that classification are all deleted in this unit, and no src or test
;; caller of m-auto-par-min-size-get/set remains in the tree (verified
;; at the edit). The pair dies with the gate: a program still calling
;; them names vars that no longer exist.

(defn m-auto-par-chunk-size-get []
  (get (-macro-state) :vs.macros/auto-par-chunk-size 1024))

;; ── small shared helpers ──────────────────────────────────────────────

;; (sym-named? f "quote") — is f the unqualified symbol with this name?
(defn sym-named? [f nm]
  (and (reader-symbol? f) (-val-eq (reader-symbol-name f) nm)))

;; already-quoted? — (quote x) list shape
(defn quoted-form? [t]
  (and (vs.form-runtime/isList t)
       (-val-eq (vs.form-runtime/formCount t) 2)
       (sym-named? (-fnth t 0) "quote")))

;; temp symbol "prefix<N>" — prefix carries the trailing "__" (every
;; call site passes "xxx__"), N threads per expansion from 0.
(defn tmp-sym [prefix n]
  (-sym (str prefix n)))

;; rest of a list form, as a FORM (`form.slice(1)`; see `-tail-of`)
(defn form-tail [f]
  (-tail-of f 1))

;; ── threading arrows ──────────────────────────────────────────────────

;; (-> x (f a) g) → (g (f x a))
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

;; (->> x (f a) g) → (g (f a x))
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

;; (as-> x name f1 f2) → (let [name x, name f1] f2)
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

;; (some-> x & forms) — empty forms returns x unchanged
(defn expand-some-thread [x & forms]
  (some-chain x forms true))

;; (some->> x & forms)
(defn expand-some-thread-last [x & forms]
  (some-chain x forms false))

;; cond->/cond->> as Clojure expands them (UP1 D2: macroexpand answers the reference's shape): (clojure.core/let
;; [g x g step …] last-step) — each step but the last rebinds g, the last is the body (g itself when there is none) —
;; a step (if test (clojure.core/-> g form) g), ->> for cond->>. g is G__0: one name per expansion, which a cond-> in a
;; step rebinds in its own let. MEASURED before (builder f87257fc): (let [cond__0 1 cond__0 (if true (inc cond__0)
;; cond__0)] cond__0), the threading inlined.
(defn cond-thread-step [clauses i g arrow]
  (-list4 (-sym "if") (-fnth clauses i) (-list3 arrow g (-fnth clauses (+ i 1))) g))
(defn cond-thread-chain [x clauses thread-first?]
  (let [n (vs.form-runtime/formCount clauses)]
    (if (not (-even? n))
      (-throw-err (if thread-first?
                       "cond-> requires even number of clauses"
                       "cond->> requires even number of clauses"))
      (let [g (tmp-sym "G__" 0)
            arrow (vs.reader-host/sym (if thread-first? "->" "->>") "clojure.core")]
        (loop [i 0 bindings (-vec2 g x)]
          (if (< (+ i 2) n)
            (recur (+ i 2) (-form-conj2 bindings g (cond-thread-step clauses i g arrow)))
            (-list3 (vs.reader-host/sym "let" "clojure.core") (-make-vector bindings)
                    (if (< i n) (cond-thread-step clauses i g arrow) g))))))))

(defn expand-cond-thread [x & clauses]
  (cond-thread-chain x clauses true))

(defn expand-cond-thread-last [x & clauses]
  (cond-thread-chain x clauses false))

;; ── conditionals ──────────────────────────────────────────────────────

;; (when test & body) → (if test (do & body))
(defn when-core [test body]
  (-list3 (-sym "if") test
    (-make-list (-acc-into (-acc1 (-sym "do")) body))))
(defn expand-when [test & body] (when-core test body))

;; (when-not test & body) → (if (not test) (do & body))
(defn when-not-core [test body]
  (-list3 (-sym "if")
    (-list2 (-sym "not") test)
    (-make-list (-acc-into (-acc1 (-sym "do")) body))))
(defn expand-when-not [test & body] (when-not-core test body))

;; (when-let [x expr] & body) → (let [when_let__0 expr] (when when_let__0 (let [x when_let__0] & body))) — the
;; VALUE is tested, then bound, so x may be a destructuring form, as Clojure's (MEASURED before: (when-let [[a & b]
;; [1 2 3]] …) tested the vector [a & b] itself and refused `&`: Unable to resolve symbol). if-let-core's shape.
;; Core takes body as a JS array so when-first can chain without apply.
(defn when-let-core [bindings body]
  (if (not (and (vs.form-runtime/isVector bindings) (-val-eq (vs.form-runtime/formCount bindings) 2)))
    (-throw-err "when-let requires a vector of 2 forms")
    (let [tmp (tmp-sym "when_let__" 0)]
      (-list3 (-sym "let") (-vec2 tmp (-fnth bindings 1))
        (-list3 (-sym "when") tmp
          (-make-list (-form-into (-vec2 (-sym "let") (-vec2 (-fnth bindings 0) tmp)) body)))))))

(defn expand-when-let [bindings & body]
  (when-let-core bindings body))

;; (lazy-seq & body) → (lazy-seq* (fn* [] & body))
;; The expansion stays lazy: realizing the body at once would hang an infinite
;; seq (measured: `(first (lazy-seq [1 2]))` tripped in a LINKED PROGRAM when it
;; did). core.vs `lazy-seq*` builds the delayed carrier (an 'LZSQ' slab frame,
;; realized once by `vs--carrier-head`), `lazy-seq*` is a roster core name
;; (core_vars.vs), and the program's seq rows route the carrier
;; (program-runtime.wat, the LZSQ block).
(defn lazy-seq-core [body]
  (-list2 (-sym "lazy-seq*")
    (-make-list (-form-into (-vec2 (-sym "fn*") (-vec0)) body))))
(defn expand-lazy-seq [& body] (lazy-seq-core body))
;; (lazy-cat & colls) → (concat (lazy-seq c1) (lazy-seq c2) …), Clojure's definition: each coll's form is evaluated
;; only when the concat reaches it, so a lazy-cat may name the seq it defines — `(def fib (lazy-cat [0 1] (map +
;; (rest fib) fib)))` (UP1 packet A4)
(defn lazy-cat-core [colls]
  (let [n (vs.form-runtime/formCount colls)]
    (loop [i 0 acc (-vec0)]
      (if (< i n)
        (recur (+ i 1) (arr-push acc (-list2 (-sym "lazy-seq") (-fnth colls i))))
        (-make-list (-form-into (-vec1 (-sym "concat")) acc))))))

;; (when-first [x coll] & body) → when-let with (first coll)
;; (JS calls when_let directly; the when-let-core sibling call mirrors that.)
(defn when-first-core [bindings body]
  (if (not (and (vs.form-runtime/isVector bindings) (-val-eq (vs.form-runtime/formCount bindings) 2)))
    (-throw-err "when-first requires a vector of 2 forms")
    (when-let-core
      (-vec2 (-fnth bindings 0)
        (-list2 (-core-sym "first") (-fnth bindings 1)))
      body)))
(defn expand-when-first [bindings & body] (when-first-core bindings body))

;; (when-some [x expr] & body) → (let [x expr] (if (some? x) (do & body)))
(defn when-some-core [bindings body]
  (if (not (and (vs.form-runtime/isVector bindings) (-val-eq (vs.form-runtime/formCount bindings) 2)))
    (-throw-err "when-some requires a vector of 2 forms")
    (-list3 (-sym "let") bindings
      (-list3 (-sym "if")
        (-list2 (-sym "some?") (-fnth bindings 0))
        (-make-list (-acc-into (-acc1 (-sym "do")) body))))))
(defn expand-when-some [bindings & body] (when-some-core bindings body))

;; (if-not test then else?) — 2-vs-3-arity split mirrors the JS
;; `else_ !== undefined` check under the applyMacro spread call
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

;; (if-let [x expr] then else?) — a missing else is nil; both arities
;; normalize to the same core call.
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

;; (cond & clauses) → nested if; :else keyword short-circuits
(defn cond-chain [clauses i n]
  (let [test (-fnth clauses i)
        then (-fnth clauses (+ i 1))]
    (if (and (reader-keyword? test) (-val-eq (.-name test) "else"))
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

;; THE NO-MATCH RAISE (UP1 B4): `case` and `condp` with no clause taking the value throw Clojure's
;; IllegalArgumentException, "No matching clause: <the value>" — `(throw (vs.core/prog-h-throwable
;; "java.lang.IllegalArgumentException" (str "No matching clause: " v)))`, the THROWABLE vs.core's own raises throw (core.vs,
;; the EXCEPTIONS family), so a `catch` selects it by class and `ex-message` reads it. MEASURED before (builder f87257fc):
;; both built `(new js/Error "No matching clause in …")` with the class symbol spelled whole — the name "js/Error", no
;; namespace — which leg-class never reads as the js/Error leg, so the host `new` stayed and a linked program trapped at
;; LEG!host.construct-1, past every `try`.
(defn no-match-throw [v]
  (-list2 (-sym "throw")
    (-list3 (vs.reader-host/sym "prog-h-throwable" "vs.core") "java.lang.IllegalArgumentException"
      (-list3 (-sym "str") "No matching clause: " v))))

;; (condp pred expr & clauses) — Clojure's: pred and expr are each evaluated once (a pred that is a symbol is called by
;; that name, a compound one through a temp, both before expr), `test result` is (if (pred test expr) result …), `test :>>
;; f` is (let [p (pred test expr)] (if p (f p) …)), a lone last clause is the default, and no match is no-match-throw.
(defn condp-body [pred tmp clauses i n]
  (cond
    (>= i n) (no-match-throw tmp)
    (-val-eq i (- n 1)) (-fnth clauses i)
    (and (< (+ i 2) n) (kw-named? (-fnth clauses (+ i 1)) ">>"))
      (let [p (tmp-sym "condp_p__" i)]
        (-list3 (-sym "let")
          (-vec2 p (-list3 pred (-fnth clauses i) tmp))
          (-list4 (-sym "if") p
            (-list2 (-fnth clauses (+ i 2)) p)
            (condp-body pred tmp clauses (+ i 3) n))))
    :else
      (-list4 (-sym "if")
        (-list3 pred (-fnth clauses i) tmp)
        (-fnth clauses (+ i 1))
        (condp-body pred tmp clauses (+ i 2) n))))

(defn condp-core [pred expr clauses]
  (let [tmp (tmp-sym "condp__" 0)
        n   (vs.form-runtime/formCount clauses)]
    (if (reader-symbol? pred)
      (-list3 (-sym "let") (-vec2 tmp expr) (condp-body pred tmp clauses 0 n))
      (let [ps (tmp-sym "condp_pred__" 0)]
        (-list3 (-sym "let") (-vec4 ps pred tmp expr) (condp-body ps tmp clauses 0 n))))))
(defn expand-condp [pred expr & clauses] (condp-core pred expr clauses))

;; (case e & clauses) — quote-normalizing equality chain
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

;; a test constant two clauses name — Clojure's case refuses it as it expands, "Duplicate case test constant: <c>"
;; (UP1 B4): a keyword or symbol compared by name and namespace, a string, number or char by value, each element of a
;; list test (an or-group) counted. A composite constant is not compared. MEASURED before (builder f87257fc):
;; (case x :a 1 :a 2) took the first clause.
(defn case-const-eq? [a b]
  (cond
    (reader-keyword? a) (and (reader-keyword? b) (-val-eq (.-name a) (.-name b)) (-val-eq (vs.reader/keyword-ns a) (vs.reader/keyword-ns b)))
    (reader-symbol? a) (and (reader-symbol? b) (-val-eq (reader-symbol-name a) (reader-symbol-name b))
                            (-val-eq (reader-symbol-ns a) (reader-symbol-ns b)))
    (or (reader-keyword? b) (reader-symbol? b)) false
    :else (-val-eq a b)))
(defn case-const-text [c]
  (cond
    (reader-keyword? c) (str ":" (if (nil? (vs.reader/keyword-ns c)) "" (str (vs.reader/keyword-ns c) "/")) (.-name c))
    (reader-symbol? c) (str (if (nil? (reader-symbol-ns c)) "" (str (reader-symbol-ns c) "/")) (reader-symbol-name c))
    :else (str c)))
(defn case-see [seen c]
  (let [n (vs.form-runtime/formCount seen)]
    (if (loop [j 0] (if (< j n) (if (case-const-eq? (-fnth seen j) c) true (recur (+ j 1))) false))
      (vs.reader/reader-error! nil (str "Duplicate case test constant: " (case-const-text c)))
      (-form-conj seen c))))
(defn case-check-dupes [clauses np]
  (loop [i 0 seen (-vec0)]
    (if (< i np)
      (let [t (-fnth clauses i)]
        (recur (+ i 2)
               (if (vs.form-runtime/isList t)
                 (let [m (vs.form-runtime/formCount t)]
                   (loop [j 0 s2 seen] (if (< j m) (recur (+ j 1) (case-see s2 (-fnth t j))) s2)))
                 (case-see seen t))))
      seen)))

(defn case-core [e clauses]
  (let [tmp (tmp-sym "case__" 0)
        n   (vs.form-runtime/formCount clauses)
        odd (not (-even? n))
        np  (if odd (- n 1) n)
        dflt (if odd (-fnth clauses (- n 1)) (no-match-throw tmp))]
    (case-check-dupes clauses np)
    (-list3 (-sym "let")
      (-vec2 tmp e)
      (case-chain clauses 0 np dflt tmp))))
(defn expand-case [e & clauses] (case-core e clauses))

;; ── boolean chains — one fresh temp per recursion level (n threads) ───

;; (and) → true; (and x) → x; else one let-bound temp per level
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

;; (or) → nil; (or x) → x; else one let-bound temp per level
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
;; WHY A DESUGAR (measured). A value-position comparison reaches the link
;; as a call-by-name that answers a BOOLEAN: program-runtime.wat's
;; `$sv_cmpname` renames `<` `>` `<=` `>=` to `less-than` / `greater-than`
;; / `less-or-equal` / `greater-or-equal` and `$sv_eqname` renames `=` /
;; `not=` to `values-equal` / `values-not-equal`, whatever the operand
;; count, and each of those six `prog:` legs takes exactly two operands;
;; an `if` test's inline compare takes two as well. So transpile.vs's lane
;; check `(<= 0 i 31)` finds no arity-3 target and throws the name
;; (`WALLED(run: form 297 less-or-equal)`): all six names trip that way at
;; arity 1 and at arities 3-4, and `(if (< 1 2 3) …)` trips on `<` itself.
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
  (if (reader-symbol? x)
    true
    (if (-num? x)
      true
      (if (reader-keyword? x)
        true
        (if (analyzer-string? x) true (-nil-or-bool? x))))))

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

;; append one element to a FORM, returning a FORM (through the
;; accumulator vocabulary)
(defn arr-push [a x]
  (-form-conj a x))

;; wrap each element of a form in (assert x)
(defn assert-each [v]
  (let [n (vs.form-runtime/formCount v)]
    (loop [i 0 acc (-vec0)]
      (if (< i n)
        (recur (+ i 1)
               (arr-push acc (-list2 (-core-sym "assert") (-fnth v i))))
        acc))))

;; (do & forms) unless forms is exactly one, in which case that one form
;; — the `body.length === 1 ? body[0] : (do …)` shape, used everywhere.
(defn one-or-do [forms]
  (if (-val-eq (vs.form-runtime/formCount forms) 1)
    (-fnth forms 0)
    (-make-list (-acc-into (-acc1 (-sym "do")) forms))))

;; unqualified keyword named nm? — `isKeyword(k) && k.name===nm && !k.ns`
(defn kw-named? [k nm]
  (and (reader-keyword? k) (-val-eq (.-name k) nm) (nil? (vs.reader/keyword-ns k))))

;; docstring then attr-map, each optional
;; (`doc`/`meta` are captured and never read; only the SLICING is
;; observable, so only the slicing is done.)
(defn defn-strip-doc-meta [bodies]
  (let [b1 (if (analyzer-string? (-fnth bodies 0)) (-tail-of bodies 1) bodies)]
    (if (form-map? (-fnth b1 0)) (-tail-of b1 1) b1)))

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

;; the :post condition vector. LAST match wins — the value is assigned
;; (`postAsserts = v`) rather than appended, and a cond map may repeat
;; the key; the earlier one is lost.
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
  (if (or (-val-eq (vs.form-runtime/formCount body) 0) (not (form-map? (-fnth body 0))))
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

;; the meta map FORM a defn's expansion carries on its name (clojure.core/defn:
;; `~(with-meta name m)`), built in the analyzer's own merge order
;; (analyzer.vs defn-meta-form: the docstring's :doc, the leading attr-map,
;; :arglists, the trailing attr-map — each later winning). The name's own
;; reader meta is not a piece here: __vs-attachMeta merges the map under the
;; entry the name already holds, so its keys survive where this map is silent.
;; Before (UP1 compiler/macro lane, c0293), defn-core put nothing on the name,
;; so (meta (second (macroexpand-1 '(defn aq1 [x] (+ x 1))))) read nil where
;; Clojure reads {:arglists (quote ([x]))}. Real defs are unaffected: the
;; analyzer computes a def's var meta from the source form (defn-meta-form),
;; and this attach gives it the same values to read. (:private for defn- is
;; the analyzer's own signal, as before; it is not added here.)
(defn defn-meta-entries [pieces]
  (loop [pi 0 acc (-vec0)]
    (if (< pi (vs.form-runtime/formCount pieces))
      (let [m (-fnth pieces pi)
            n (vs.form-runtime/formCount m)]
        (recur (+ pi 1)
               (loop [ci 0 a acc]
                 (if (< ci (- n 1))
                   (let [k (-fnth m ci)]
                     (recur (+ ci 2)
                            (-form-into (loop [j 0 kept (-vec0)]
                                          (if (< j (vs.form-runtime/formCount a))
                                            (recur (+ j 2) (if (and (reader-keyword? (-fnth a j))
                                                                    (= (.-name (-fnth a j)) (.-name k))
                                                                    (= (vs.reader/keyword-ns (-fnth a j)) (vs.reader/keyword-ns k)))
                                                             kept
                                                             (-form-into kept (-vec2 (-fnth a j) (-fnth a (+ j 1))))))
                                            kept))
                                        (-vec2 k (-fnth m (+ ci 1))))))
                   a))))
      acc)))

(defn defn-name-meta [name bodies]
  (let [n    (vs.form-runtime/formCount bodies)
        doc  (if (and (> n 0) (analyzer-string? (-fnth bodies 0))) (-fnth bodies 0) nil)
        i1   (if (nil? doc) 0 1)
        lead (if (and (> n i1) (form-map? (-fnth bodies i1))) (-fnth bodies i1) nil)
        i2   (if (nil? lead) i1 (+ i1 1))
        r    (-tail-of bodies i2)
        rn   (vs.form-runtime/formCount r)
        head (if (> rn 0) (-fnth r 0) nil)
        multi? (vs.form-runtime/isList head)
        trail (if (and multi? (> rn 1) (form-map? (-fnth r (- rn 1)))) (-fnth r (- rn 1)) nil)
        arities (if (nil? trail) r (-make-vector (loop [j 0 a (-acc0)] (if (< j (- rn 1)) (recur (+ j 1) (-acc-push a (-fnth r j))) a))))
        sigs (if multi?
               (loop [j 0 a (-acc0)] (if (< j (vs.form-runtime/formCount arities)) (recur (+ j 1) (-acc-push a (-fnth (-fnth arities j) 0))) a))
               (if (vs.form-runtime/isVector head) (-acc1 head) (-acc0)))
        pieces (let [ps0 (-acc0)
                     ps1 (if (nil? doc) ps0 (-acc-push ps0 (-make-map (-vec2 (-kw "doc") doc))))
                     ps2 (if (nil? lead) ps1 (-acc-push ps1 lead))
                     ps3 (-acc-push ps2 (-make-map (-vec2 (-kw "arglists")
                                                          (-list2 (-sym "quote") (-make-vector sigs)))))
                     ps4 (if (nil? trail) ps3 (-acc-push ps3 trail))]
                 (-make-vector ps4))]
    ;; THE SOURCE'S NAME IS NOT WRITTEN (C11 unit 7, 2026-11-23): the meta goes on a FRESH symbol of the same name, the
    ;; source name's own reader meta copied under it first, and the expansion is written with that one. Attaching onto
    ;; the source's symbol put {:arglists …} on the defn FORM the analyzer had already noted (agg-note-def!), so every
    ;; defn read afterwards as one written with name metadata — macros.vs -agg-splice-spine-ok? refused it as a stage, and
    ;; no stage spliced at a real site. MEASURED in THE SESSION on the :redef dev image of CP17's records: (defn q2 [x] x)
    ;; read nil name meta before expand-defn and ({:arglists ([x])}) after; the agg-defs entry of (defn rowr [r] …)
    ;; carried it and KEPT its site, the same entry with the read form SPLICED (specs/fold-fix/probes/c11/spl2.vs:
    ;; 1,201 B a row against 49 for pre-built pairs).
    (let [own (vs.core/rt-reader-meta-form name)
          nm (vs.reader-host/sym (reader-symbol-name name) (reader-symbol-ns name))]
      (if (if (-truthy? own) (form-map? own) false) (vs.reader/__vs-attachMeta nm own) nil)
      (vs.reader/__vs-attachMeta nm (-make-map (defn-meta-entries pieces)))
      nm)))

;; shared by defn and defn- (the var's metadata — :private, :arglists, the
;; docstring, the attr-maps — is the analyzer's: analyzer.vs defn-meta-form, UP1 A5;
;; the expansion's name carries the same meta for a macroexpand reader: defn-name-meta).
(defn defn-core [name bodies]
  (let [b    (defn-strip-doc-meta bodies)
        head (-fnth b 0)]
    (if (vs.form-runtime/isVector head)
      (let [body (defn-cond-body (-tail-of b 1))
            nm (defn-name-meta name bodies)]
        (-list3 (-sym "def") nm
          (-list4 (-sym "fn") nm head
                                     (one-or-do body))))
      (if (vs.form-runtime/isList head)
        (let [nm (defn-name-meta name bodies)]
            (-list3 (-sym "def") nm
              (-make-list (-acc-into (-acc2 (-sym "fn") nm) (defn-strip-trail-meta b)))))
        (-throw-err "defn expects parameter vector or arity list")))))

;; a multi-arity defn's trailing attr-map — after its arity lists — is the var's metadata (Clojure's defn), not an
;; arity: dropped here (UP1 A5; before, `(defn f ([x] x) {:m 1})` stopped "vs-analyze: unported form fn"). UP1 D4
;; fixed the same miss on its own base as `defn-arity-clauses`; the collation keeps this one definition.
(defn defn-strip-trail-meta [b]
  (let [n (vs.form-runtime/formCount b)]
    (if (and (> n 1) (form-map? (-fnth b (- n 1))))
      (-make-vector (loop [i 0 acc (-acc0)] (if (< i (- n 1)) (recur (+ i 1) (-acc-push acc (-fnth b i))) acc)))
      b)))

(defn expand-defn [name & rest] (defn-core name rest))
(defn expand-defn-private [name & rest] (defn-core name rest))

;; (defonce name expr) → (def name (vs.core/prog-h-defonce (var name) (fn [] expr))) (UP1 D1): expr runs only when no
;; def of name has run — Clojure's (when-not (.hasRoot (def name)) (def name expr)) — and a defonce that finds one
;; writes the value it holds back. The def stays a top-level def (one under a `when` would not be)
(defn expand-defonce [name expr]
  (-list3 (-sym "def") name
    (-list3 (vs.reader-host/sym "prog-h-defonce" "vs.core") (-list2 (-sym "var") name) (-list3 (-sym "fn") (-vec0) expr))))

;; (doto x (f a) g) → (let [t x] (f t a) (g t) t)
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

;; (dotimes [i n] & body)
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

;; (comment & body) → nil
(defn expand-comment [& _body] nil)

;; (assert expr) / (assert expr msg) — Clojure's: nil when expr is truthy, else a throw of the java.lang.AssertionError
;; "Assert failed: <expr as pr-str>" — with msg, "Assert failed: <msg>\n<expr as pr-str>" (UP1 A3: a THROWABLE of that
;; class, vs.core/prog-h-throwable; an ex-info before, which `(catch AssertionError e …)` cannot take). The message is
;; built only on failure.
(defn expand-assert [expr msg]
  (let [shown (-list2 (-sym "pr-str") (-list2 (-sym "quote") expr))]
    ;; Clojure consults *assert* at run time: a false binding elides the check entirely (CC-COR-ASSERT-ELISION).
    (-list3 (-sym "when") (-sym "*assert*")
      (-if-not2 expr
        (-list2 (-sym "throw")
          (-list3 (vs.reader-host/sym "prog-h-throwable" "vs.core") "java.lang.AssertionError"
            (if (-truthy? msg)
              (-make-list (-form-into (-vec2 (-sym "str") "Assert failed: ") (-vec3 msg "\n" shown)))
              (-list3 (-sym "str") "Assert failed: " shown))))))))

;; (declare a b c) → (do (def a) (def b) (def c))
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

;; (bound-fn name? [args] body) → (bound-fn* (fn …))
(defn bound-fn-core [rest]
  (-list2 (-sym "bound-fn*")
    (-make-list (-acc-into (-acc1 (-sym "fn")) rest))))
(defn expand-bound-fn [& rest] (bound-fn-core rest))

;; (binding [*v* val …] & body) → try/finally push/pop. Each var is named by `(var v)`, as Clojure's binding names it
;; (UP1 A5: a var is a value) — the var a read of v resolves to, so the push sets the very row the read consults:
;; a bare name pushed as written missed a def's `ns/name` row unless the def was earmuffed (leg:def.set's alias).
(defn binding-core [bindings body]
  (if (not (and (vs.form-runtime/isVector bindings)
                (-even? (vs.form-runtime/formCount bindings))))
    (-throw-err "binding requires a vector of even number of forms")
    (let [n     (vs.form-runtime/formCount bindings)
          pairs (loop [i 0 acc (-vec0)]
                  (if (< i n)
                    (recur (+ i 2)
                           (-form-conj2 acc (-list2 (-sym "var") (-fnth bindings i))
                                        (-fnth bindings (+ i 1))))
                    acc))]
      ;; the push is OUTSIDE the try, as Clojure's binding and with-local-vars (below) put it: a push that throws (an
      ;; init that throws, a refused non-dynamic var) opened no frame, so no finally may pop one (U7: inside the try the
      ;; finally popped the ENCLOSING frame — MEASURED, an outer (binding [*a* 1] …) read *a* as 0 after either)
      (-list3 (-sym "do")
        (-list2 (-sym "push-thread-bindings")
          (-make-list (-acc-into (-acc1 (-core-sym "hash-map")) pairs)))
        (-list3 (-sym "try")
          (one-or-do body)
          (-list2 (-sym "finally")
            (-list1 (-sym "pop-thread-bindings"))))))))
(defn expand-binding [bindings & body] (binding-core bindings body))

;; (with-redefs [v x …] & body) → (with-redefs-fn (hash-map (var v) x …) (fn [] body…)) — Clojure's own expansion: the
;; roots are replaced for the body and put back after it, a throw included (core.vs with-redefs-fn)
(defn with-redefs-core [bindings body]
  (let [n     (vs.form-runtime/formCount bindings)
        pairs (loop [i 0 acc (-vec0)]
                (if (< i n)
                  (recur (+ i 2)
                         (-form-conj2 acc (-list2 (-sym "var") (-fnth bindings i)) (-fnth bindings (+ i 1))))
                  acc))]
    (-list3 (-sym "with-redefs-fn")
      (-make-list (-acc-into (-acc1 (-core-sym "hash-map")) pairs))
      (-make-list (-acc-into (-acc2 (-sym "fn") (-vec0)) body)))))
;; (with-bindings m & body) → (with-bindings* m (fn [] body…))
(defn with-bindings-core [m body]
  (-list3 (-sym "with-bindings*") m (-make-list (-acc-into (-acc2 (-sym "fn") (-vec0)) body))))

;; ── the STM, local vars and *in* (UP1 C6 + D1: core.vs THE STM, VAR OBJECTS, STREAMS) ──────────────────────────────
;; (dosync & body) / (sync flags & body) → (sync* (fn [] body…)): Clojure's dosync is (sync nil body…), and its sync
;; reads no flag — the body runs in a transaction, the one in force or a fresh one its return commits
(defn sync-core [body]
  (-list2 (-sym "sync*") (-make-list (-acc-into (-acc2 (-sym "fn") (-vec0)) body))))
;; (io! "msg"? & body) → (do (vs.core/prog-h-io! msg) body…): in a transaction Clojure's IllegalStateException, before
;; the body runs — a leading literal string its message, else "I/O in transaction"; no body answers nil, as Clojure's
;; (do) does
(defn io-core [args]
  (let [n (vs.form-runtime/formCount args)
        m? (and (> n 0) (analyzer-string? (-fnth args 0)) (not (reader-symbol? (-fnth args 0))))
        body (if m? (-tail-of args 1) args)]
    (-make-list (-acc-into (-acc2 (-sym "do") (-list2 (vs.reader-host/sym "prog-h-io!" "vs.core")
                                                     (if m? (-fnth args 0) "I/O in transaction")))
                           (if (-val-eq (vs.form-runtime/formCount body) 0) (-vec1 nil) body)))))
;; (with-local-vars [x init …] body…) → (let [x (vs.core/prog-h-local-var) …] (push-thread-bindings (hash-map x init …))
;; (try body… (finally (pop-thread-bindings)))) — Clojure's expansion: each name a fresh dynamic var no name reads
;; (printed #<Var: --unnamed-->), bound to its init for the body and unbound after it; the inits run with the names
;; already the vars, as Clojure's (hash-map ~@name-vals-vec) inside its let does
(defn with-local-vars-core [bindings body]
  (if (not (and (vs.form-runtime/isVector bindings)
                (-even? (vs.form-runtime/formCount bindings))))
    (-throw-err "with-local-vars requires a vector of even number of forms")
    (let [n (vs.form-runtime/formCount bindings)
          lets (loop [i 0 acc (-vec0)]
                 (if (< i n)
                   (recur (+ i 2) (-form-conj2 acc (-fnth bindings i) (-list1 (vs.reader-host/sym "prog-h-local-var" "vs.core"))))
                   acc))]
      (-list4 (-sym "let") lets
        (-list2 (-sym "push-thread-bindings") (-make-list (-acc-into (-acc1 (-core-sym "hash-map")) bindings)))
        (-list3 (-sym "try") (if (-val-eq (vs.form-runtime/formCount body) 0) nil (one-or-do body))
          (-list2 (-sym "finally") (-list1 (-sym "pop-thread-bindings"))))))))
;; (with-in-str s & body) → (with-in-str* s (fn [] body…)): body runs with *in* bound to a reader over s
(defn with-in-str-core [s body]
  (-list3 (-sym "with-in-str*") s (-make-list (-acc-into (-acc2 (-sym "fn") (-vec0)) body))))

;; (time expr) → (time* (fn* [] expr))
(defn expand-time [expr]
  (-list2 (-sym "time*")
    (-list3 (-sym "fn*")
                               (-vec0)
                               expr)))

;; (async done & body) → (let [done (fn [] nil)] & body)
(defn async-core [done body]
  (-make-list (-form-into (-vec2 (-sym "let")
                (-vec2 done
                  (-list3 (-sym "fn")
                                             (-vec0)
                                             nil))) body)))
(defn expand-async [done & body] (async-core done body))

;; auto-par-fuse escape valve + diagnostic
(defn expand-no-fuse [e] e)

;; pipeline-explain -- type-system unit 5's certificate reader (docs/type-system/U5-fused-pipelines.md §2.2, §2.3):
;; (pipeline-explain FORM) answers, quoted, the vector of the pipeline descriptions of every site in FORM, in walk
;; order, as the fused fold's walk plans them at that position; FORM is never evaluated. THE WALK answers it
;; (analyzer.vs pl-explain, called from f1-walk: the form is replaced before any macro is expanded). This expander is
;; what is left where no walk reached the form — a compiler namespace, a namespace that opted out of the walk, VS_F1=0
;; or VS_PIPE=0, a form the walk does not enter (an `is`, a user macro's argument): one refusal that says so. Its
;; argument is not read and not evaluated.
(defn expand-pipeline-explain [e]
  (-list2 (-sym "quote")
          (-vec1 (-make-map (-vec4 (vs.reader-host/keyword "pipeline" "vs") 1 (-kw "refused") (-kw "not-walked"))))))

;; auto-explain -- the fusor's Diagnostic band (GAP-AP-15; L06 C6). VSv1's
;; contract (a8f515179^:src/vs/macros.js:2402-2411: "return the rewritten
;; form as data. Walks the body once, then quotes the result"): (auto-explain
;; FORM) answers FORM's one-step rewrite, quoted -- a list form answers a
;; sequential? form, a scalar answers itself (macros_by_name_test.vs
;; `(= 5 (auto-explain 5))`), nothing is evaluated. The dispatch decision rides
;; the quoted form's METADATA (clojure.core/with-meta over the quote, the shape
;; the analyzer gives reader metadata): :vs/dispatch in #{:parallel :split-merge
;; :sequential :serial :unknown} and :vs/warning naming every serial fallback
;; the expander can see at compile time -- multi-coll pmap (serial map), a
;; stateful transducer refused
;; from the parallel path (C2). What it cannot see -- the run host -- is the
;; dispatch counters' job (core.vs prog-h-par-stat!, C4). An earlier revision
;; answered a MAP {:form :expansion :dispatch :warning} that replaced the value.

;; the head name of a list form, nil otherwise
(defn- -form-head-name [e]
  (if (and (vs.form-runtime/isList e) (reader-symbol? (-fnth e 0)))
    (-last-segment (reader-symbol-name (-fnth e 0)))
    nil))

;; does a symbol named nm occur anywhere in the form?
(defn- -form-has-sym? [form nm]
  (if (reader-symbol? form)
    (-val-eq (-last-segment (reader-symbol-name form)) nm)
    (if (or (vs.form-runtime/isList form) (vs.form-runtime/isVector form))
      (let [n (vs.form-runtime/formCount form)]
        (loop [i 0]
          (if (< i n)
            (if (-form-has-sym? (-fnth form i) nm) true (recur (+ i 1)))
            false)))
      false)))

;; [dispatch warning] for FORM, warning nil when there is none
(defn- -explain-meta [e]
  (let [head (-form-head-name e)]
    (if (-val-eq head "pmap")
      (if (> (vs.form-runtime/formCount e) 3)
        (-vec2 "serial" "pmap with multiple collections has no parallel dispatch: runs as serial map")
        (-vec2 "parallel" nil))
      (if (or (-val-eq head "pmap-sync") (-val-eq head "=>>") (-val-eq head "=>"))
        (-vec2 "parallel" nil)
        ;; U2.2 HOOK: no auto-par>> arm — the shape is deleted (CF-D5 (iii)),
        ;; so the head falls through to unknown like any unexpanded call.
        (-vec2 "unknown" nil)))))

;; THE CANONICAL FORM's context (U2.2 CF; canonical_form_test.vs ctx-in-auto-explain): every reduce-shaped spelling names
;; its CTX — reduce :reduce, transduce :transduce, into / mapv / filterv :into, run! / doseq :run — else nil
(defn- -explain-ctx [e]
  (let [head (-form-head-name e)
        n (if (vs.form-runtime/isList e) (vs.form-runtime/formCount e) 0)]
    (cond
      (and (-val-eq head "reduce") (or (= n 3) (= n 4))) "reduce"
      (and (-val-eq head "transduce") (or (= n 4) (= n 5))) "transduce"
      (and (-val-eq head "into") (or (= n 3) (= n 4))) "into"
      (and (or (-val-eq head "mapv") (-val-eq head "filterv")) (>= n 3)) "into"
      (and (-val-eq head "run!") (= n 3)) "run"
      (-val-eq head "doseq") "run"
      :else nil)))
;; a step (map|filter|remove|keep f C) of a reduce's source chain, else false
(defn- -explain-step? [c]
  (let [h (-form-head-name c)]
    (if (and (vs.form-runtime/isList c) (= (vs.form-runtime/formCount c) 3))
      (or (-val-eq h "map") (-val-eq h "filter") (-val-eq h "remove") (-val-eq h "keep"))
      false)))
;; the canonical form itself, (rt-reduce CTX SRC XF RF INIT), for the two spellings that carry all five parts: a
;; seeded reduce over a chain of at least one step (XF their (comp …) in the order an element meets them, SRC the
;; chain's base) and a seeded transduce (XF as written); else nil (the form prints as before, its CTX in the meta)
(defn- -explain-cf [e ctx]
  (let [n (vs.form-runtime/formCount e)]
    (cond
      (and (-val-eq ctx "reduce") (= n 4))
      (loop [c (-fnth e 3) steps (-acc0) k 0]
        (if (-explain-step? c)
          (recur (-fnth c 2) (-acc-push steps (-list2 (-fnth c 0) (-fnth c 1))) (+ k 1))
          (if (= k 0)
            nil
            (let [sl (-make-list steps)
                  xf (loop [i (- k 1) a (-acc1 (-sym "comp"))]
                       (if (< i 0) a (recur (- i 1) (-acc-push a (-fnth sl i)))))]
              (-list6 (-sym "rt-reduce") (-kw "reduce") c (-make-list xf) (-fnth e 1) (-fnth e 2))))))
      (and (-val-eq ctx "transduce") (= n 5))
      (-list6 (-sym "rt-reduce") (-kw "transduce") (-fnth e 4) (-fnth e 1) (-fnth e 2) (-fnth e 3))
      :else nil)))

(defn expand-auto-explain [e]
  (let [head (-form-head-name e)
        ctx (-explain-ctx e)
        cf (if (nil? ctx) nil (-explain-cf e ctx))
        rewritten (if (not (nil? cf))
                    cf
                    (if (and (-truthy? head) (builtin-macro-name? head) (builtin-macro-form? head e))
                      (expand-by-name head e)
                      e))
        q (-list2 (-sym "quote") rewritten)]
    (if (or (vs.form-runtime/isList rewritten) (vs.form-runtime/isVector rewritten)
            (form-map? rewritten) (vs.reader-host/isSet rewritten))
      (let [dm0 (-explain-meta e)
            dm (if (and (-val-eq (-fnth dm0 0) "unknown") (not (nil? ctx))) (-vec2 ctx nil) dm0)]
        (-list3 (vs.reader-host/sym "with-meta" "clojure.core") q
                (-make-map (-vec4 (vs.reader-host/keyword "dispatch" "vs") (-kw (-fnth dm 0))
                                  (vs.reader-host/keyword "warning" "vs") (-fnth dm 1)))))
      q)))

;; ── comprehensions (family F2) ────────────────────────────────────────

;; keyword named nm, IGNORING ns — buildForLoops tests `item.name === 'x'`
;; with no ns guard, unlike defn's :pre/:post. Byte-exactness needs both.
(defn kw-name-is? [k nm]
  (and (reader-keyword? k) (-val-eq (.-name k) nm)))

;; nested loop/let/when forest for for/doseq bindings.
;; `depth` numbers the temps: each REGULAR binding consumes one seq__
;; temp and modifiers consume none, so the count of regular bindings
;; seen so far is the temp offset, and expansions agree after temp
;; canonicalization.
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
          ;; the walk's temp is doseq__<depth>, never seq__<n>: a destructuring binding with & names ITS walk seq__<n>
          ;; from 0 (analyzer.vs ed-seq-walk), and this loop's recur reads the temp INSIDE that binding's let.
          ;; MEASURED before (2026-11-20, pair 0dd582b0, JVM Clojure 1.12.0 the bar): (doseq [[k & args]
          ;; '((:require [clojure.string :as s]))] …) bound k :require, then iterated the destructured args — k
          ;; clojure.string, args (:as s) — and threw `Don't know how to create ISeq from: clojure.lang.Keyword`; every
          ;; cohost `(ns … (:require [lib :as a]))` stopped there (cohost.boot ns!'s own doseq)
          ;; THE CURSOR WALK (perf-C 2026-12-01; the view of a vector a walk needs is loop locals). The loop keeps what it
          ;; walks, an INDEX and a count: over a KERNEL vector (vs.core/rt-kvec? — a vector, a subvec, a map entry; its
          ;; count taken once) the element is (nth c i) and the step is i + 1, no seq cell made; any other collection — a
          ;; line view and a type that implements IPersistentVector among them, which vector? also answers for and whose
          ;; nth is not the kernel's — walks its seq exactly as before with the index held at -1.
          ;; One loop, the body written once; the collection is evaluated once, before the walk, as it was, and NOTHING
          ;; BUT THE LOOP'S OWN LOCAL HOLDS IT: its temp lives in the first binding's init alone, so a lazy seq's head is
          ;; let go as the walk advances, as it was.
          ;; MEASURED before (shipped pair fa6ad04c, one thread, a 1,000-long vector): the seq walk 3,691 ns and 2.55
          ;; allocations an element (first / next), (doseq [x v] (swap! a + x)) 9,047-9,211 and 3.83. The same loop by
          ;; hand as a program on that pair (bench/perfc/runs-2026-12-01/doseq-cursor-hand-gate.txt): 5,048 and 0.64 for
          ;; the swap! body, the body's own cost; fourteen sources' walks the same (vectors, a subvec, nil, a list, a
          ;; range, a lazy seq, a map, a set, a string).
          (let [coll    (-fnth bindings (+ i 1))
                seq-sym (tmp-sym "doseq__" depth)
                c0      (tmp-sym "doseq-c__" depth)
                cn      (tmp-sym "doseq-n__" depth)
                ix      (tmp-sym "doseq-i__" depth)
                seq?    (-list3 (-core-sym "<") ix 0)
                kvec?   (vs.reader-host/sym "rt-kvec?" "vs.core")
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
                          (-list4 (-sym "recur")
                            (-list4 (-sym "if") seq?
                                    (-list2 (-core-sym "next") seq-sym)
                                    (-list4 (-sym "if") (-list3 (-core-sym "<") (-list3 (-core-sym "+") ix 1) cn) seq-sym nil))
                            (-list4 (-sym "if") seq? -1 (-list3 (-core-sym "+") ix 1))
                            cn))
                gated   (if (-val-eq (vs.form-runtime/formCount preds) 0)
                          recur-f
                          (-list3 (-sym "when")
                            (if (-val-eq (vs.form-runtime/formCount preds) 1)
                              (-fnth preds 0)
                              (-make-list (-form-into (-vec1 (-sym "and")) preds)))
                            recur-f))]
            (-list3 (-sym "loop")
              (-vec6 seq-sym (-list3 (-sym "let") (-vec2 c0 coll)
                                     (-list4 (-sym "if") (-list2 kvec? c0)
                                             (-list4 (-sym "if") (-list3 (-core-sym "<") 0 (-list2 (-core-sym "count") c0)) c0 nil)
                                             (-list2 (-core-sym "seq") c0)))
                     ix (-list4 (-sym "if") (-list2 kvec? seq-sym) 0 -1)
                     cn (-list4 (-sym "if") seq? 0 (-list2 (-core-sym "count") seq-sym)))
              (-list3 (-sym "when") seq-sym
                (-list3 (-sym "let")
                  (-vec2 item (-list4 (-sym "if") seq?
                                      (-list2 (-core-sym "first") seq-sym)
                                      (-list3 (-core-sym "nth") seq-sym ix)))
                  gated)))))))))

;; (for [bindings] body) — Clojure's LAZY for (UP1 A4): a lazy seq of body over the bindings, nested left to right;
;; :let binds, :when skips an item, :while ends the binding it follows. It is Clojure's own expansion: each binding an
;; `iter` fn over its coll answering a lazy-seq; an outer binding concats the inner iteration over each of its items;
;; the innermost reads a chunked source a chunk at a time (chunk-first / chunk-buffer / chunk-cons, as Clojure's
;; does), any other one item a step. Before: a volatile vector filled eagerly — `(take 3 (for [x (range)] x))` never
;; returned, and `for` answered a vector. Temps are `<name>__<depth>`, one set per binding level.
(defn for-next-group [bindings i]
  ;; the index of the binding after bindings[i]'s modifiers (the count at the end)
  (let [n (vs.form-runtime/formCount bindings)]
    (loop [j (+ i 2)]
      (if (and (< j n) (reader-keyword? (-fnth bindings j))) (recur (+ j 2)) j))))
(declare for-emit-bind)
(defn for-do-mod [bindings j g d body chunk?]
  ;; the modifiers bindings[j..g) of binding level d, then its body: one item's step
  (let [n (vs.form-runtime/formCount bindings)
        nxt (if chunk?
              (-list2 (-sym "recur") (-list3 (-sym "+") (tmp-sym "i__" d) 1))
              (-list2 (-sym "recur") (-list2 (-core-sym "rest") (tmp-sym "sq__" d))))]
    (if (< j g)
      (let [k (-fnth bindings j)
            v (-fnth bindings (+ j 1))
            more (for-do-mod bindings (+ j 2) g d body chunk?)]
        (if (kw-name-is? k "let")
          (-list3 (-sym "let") v more)
          (if (kw-name-is? k "while")
            (-list3 (-sym "when") v more)
            (if (kw-name-is? k "when")
              (-list4 (-sym "if") v more nxt)
              (-throw-err "Invalid 'for' keyword")))))
      (if chunk?
        (-list3 (-sym "do") (-list3 (-sym "chunk-append") (tmp-sym "b__" d) body) nxt)
        (if (< g n)
          (-list3 (-sym "let")
            (-vec2 (tmp-sym "fs__" d)
                   (-list2 (-core-sym "seq") (-list2 (for-emit-bind bindings g (+ d 1) body) (-fnth bindings (+ g 1)))))
            (-list4 (-sym "if") (tmp-sym "fs__" d)
              (-list3 (-sym "concat") (tmp-sym "fs__" d)
                (-list2 (tmp-sym "iter__" d) (-list2 (-core-sym "rest") (tmp-sym "sq__" d))))
              nxt))
          (-list3 (-sym "cons") body (-list2 (tmp-sym "iter__" d) (-list2 (-core-sym "rest") (tmp-sym "sq__" d)))))))))
(defn for-emit-bind [bindings i d body]
  ;; the `iter` fn of binding level d (bindings[i] over bindings[i+1])
  (let [n (vs.form-runtime/formCount bindings)
        g (for-next-group bindings i)
        bind (-fnth bindings i)
        s (tmp-sym "s__" d)
        sq (tmp-sym "sq__" d)
        it (tmp-sym "iter__" d)
        item (-list3 (-sym "let") (-vec2 bind (-list2 (-core-sym "first") sq))
               (for-do-mod bindings (+ i 2) g d body false))
        step (if (< g n)
               item
               (let [c (tmp-sym "c__" d)
                     size (tmp-sym "size__" d)
                     b (tmp-sym "b__" d)
                     ix (tmp-sym "i__" d)]
                 (-list4 (-sym "if") (-list2 (-sym "chunked-seq?") sq)
                   (-list3 (-sym "let") (-vec2 c (-list2 (-sym "chunk-first") sq))
                     (-list3 (-sym "let") (-vec2 size (-list2 (-core-sym "count") c))
                       (-list3 (-sym "let") (-vec2 b (-list2 (-sym "chunk-buffer") size))
                         (-list4 (-sym "if")
                           (-list3 (-sym "loop") (-vec2 ix 0)
                             (-list4 (-sym "if") (-list3 (-sym "<") ix size)
                               (-list3 (-sym "let") (-vec2 bind (-list3 (-core-sym "nth") c ix))
                                 (for-do-mod bindings (+ i 2) g d body true))
                               true))
                           (-list3 (-sym "chunk-cons") (-list2 (-sym "chunk") b)
                             (-list2 it (-list2 (-sym "chunk-rest") sq)))
                           (-list3 (-sym "chunk-cons") (-list2 (-sym "chunk") b) nil)))))
                   item)))]
    (-list4 (-sym "fn") it (-vec1 s)
      (-list2 (-sym "lazy-seq")
        (-list3 (-sym "loop") (-vec2 s s)
          (-list3 (-sym "let") (-vec2 sq (-list2 (-core-sym "seq") s))
            (-list3 (-sym "when") sq step)))))))
(defn expand-for [bindings body]
  (if (not (vs.form-runtime/isVector bindings))
    (-throw-err "for requires a vector of bindings")
    (-list2 (for-emit-bind bindings 0 0 body) (-fnth bindings 1))))

;; (doseq [bindings] & body) → same forest, for side effects
(defn doseq-core [bindings body]
  (if (not (vs.form-runtime/isVector bindings))
    (-throw-err "doseq requires a vector of bindings")
    (-list3 (-sym "do")
      (build-for-loops bindings 0 (one-or-do body) 0)
      nil)))
(defn expand-doseq [bindings & body] (doseq-core bindings body))

;; ── multimethods, records, protocols (family F3) ──────────────────────

;; (defmulti name docstring? attr-map? dispatch-fn) — a KEYWORD dispatch becomes a lookup fn
;; (fn [x] (get x :kw)); any other dispatch-fn is used as given. The dispatch fn follows the optional docstring and
;; attr-map, in clojure.core/defmulti's order (UP1 A5: MEASURED before, `(defmulti m "doc" f)` dispatched through its
;; docstring and every call trapped not-callable); the two ride into the var's metadata (analyzer.vs
;; defmulti-meta-form). A docstring is a string form that is not a symbol: a symbol form is a tag-prefixed string, so
;; `analyzer-string?` alone took `(defmulti m identity)`'s dispatch symbol for a docstring (MEASURED on the a515c523
;; landing: pkt_a6d_test_position_test walled with a run trap, its multimethod left without a dispatch fn)
(defn- -docstring-form? [x] (and (analyzer-string? x) (not (reader-symbol? x))))
(defn defmulti-dispatch-arg [a]
  (let [i1 (if (-docstring-form? (-fnth a 1)) 2 1)
        i2 (if (form-map? (-fnth a i1)) (+ i1 1) i1)]
    (-fnth a i2)))
;; the form of option k (:default / :hierarchy) after the dispatch fn, else nil (UP1 finish unit 3: clojure.core/defmulti's
;; options, read as its (apply hash-map options))
(defn defmulti-opt [a k]
  (let [i1 (if (-docstring-form? (-fnth a 1)) 2 1)
        i2 (if (form-map? (-fnth a i1)) (+ i1 1) i1)
        n (vs.form-runtime/formCount a)]
    (loop [i (+ i2 1) found nil]
      (if (< (+ i 1) n)
        (let [x (-fnth a i)]
          (recur (+ i 2) (if (and (reader-keyword? x) (-val-eq (.-name x) k)) (-fnth a (+ i 1)) found)))
        found))))
;; → (def name (vs.core/prog-h-defmulti (var name) "name" dispatch default hierarchy)): defonce, as clojure.core's
;; defmulti (a var already holding a multimethod keeps it); default :default, hierarchy nil (the global one)
;; THE READER KEYWORD (P, 2026-12-08): kr, when the dispatch form reads ONE keyword off its one argument (-mm-reader-kw
;; below), rides the def as a sixth argument of vs.core/prog-h-defmulti-kwr, which keeps it beside the dispatch fn in
;; the multimethod's state; a dispatch form that is anything else expands as it always did (kr nil: the five-argument
;; prog-h-defmulti, its record untouched)
(defn- -defmulti-def [name d dflt hier kr]    ;; (def name (vs.core/prog-h-defmulti (var name) "name" d dflt hier))
  (-list3 (-sym "def") name
    (-make-list
      (let [a (-acc6 (vs.reader-host/sym (if (nil? kr) "prog-h-defmulti" "prog-h-defmulti-kwr") "vs.core")
                     (-list2 (-sym "var") name)
                     (if (reader-symbol? name) (reader-symbol-name name) (str name))
                     d
                     (if (nil? dflt) (-kw "default") dflt)
                     hier)]
        (if (nil? kr) a (-acc-push a kr))))))
;; the keyword k when a defmulti's dispatch form is k itself — `(defmulti area :shape)` — or the literal
;; `(fn [p] (k p))`: an unqualified `fn`, one plain parameter, one body form, the keyword invoked on that parameter and
;; nothing else. nil for every other form (a named fn, two arities, a destructured or `&` parameter, a default, a
;; second body form, a symbol naming a fn). For one argument both forms answer `(k x)`, which is all the kernel's call
;; uses kr for (program_runtime $mfn_call, THE READER KEYWORD); every other call applies the dispatch fn as before.
(defn- -mm-reader-kw [d]
  (if (reader-keyword? d)
    d
    (if (if (vs.form-runtime/isList d) (-val-eq (vs.form-runtime/formCount d) 3) false)
      (let [h (-fnth d 0) pv (-fnth d 1) b (-fnth d 2)]
        (if (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (-val-eq (reader-symbol-name h) "fn") false) false)
          (if (if (vs.form-runtime/isVector pv) (-val-eq (vs.form-runtime/formCount pv) 1) false)
            (let [p (-fnth pv 0)]
              (if (if (reader-symbol? p) (if (nil? (reader-symbol-ns p)) (not (-val-eq (reader-symbol-name p) "&")) false) false)
                (if (if (vs.form-runtime/isList b) (-val-eq (vs.form-runtime/formCount b) 2) false)
                  (let [k (-fnth b 0) a (-fnth b 1)]
                    (if (if (reader-keyword? k)
                          (if (reader-symbol? a)
                            (if (nil? (reader-symbol-ns a)) (-val-eq (reader-symbol-name a) (reader-symbol-name p)) false)
                            false)
                          false)
                      k
                      nil))
                  nil)
                nil))
            nil)
          nil))
      nil)))
(defn expand-defmulti [name dispatch-fn dflt hier]
  ;; THE DISPATCH FN IS DEFINED BY ITS OWN DEF, then passed by name: a `fn` literal as an argument of the five-parameter
  ;; `prog-h-defmulti` call gaps the emit (`vs.jit-wasm/emit-gap`, rc 77) wherever the form is not a top-level one — a
  ;; `do` that is an expression, a fn body, `vs -e`'s wrapped last form (L11 C23). MEASURED on the chain10 builder, the
  ;; same call in a value position: constants for every argument emit (`nil "m" 1 2 nil`, `(var m)` among them), a
  ;; `(fn [x] x)` literal gaps, and the same fn defined by `(def m--vs-dispatch …)` just before the call emits; a `def`
  ;; inside a `let` is no def of the namespace to later forms, so the dispatch def sits beside the multimethod's, in the
  ;; `do` both are (a top-level `do` is unrolled, so a top-level defmulti reads as it always did).
  (let [dname (if (reader-symbol? name) (-sym (str (reader-symbol-name name) "--vs-dispatch")) nil)
        disp  (if (reader-keyword? dispatch-fn)
                (let [x (-sym "x__dispatch") r (-sym "r__dispatch")]
                  ;; a keyword dispatches as a keyword invoked on the call's arguments: (k x), or (k x nf) — (get x k nf) —
                  ;; Clojure's (defmulti emit :op) called (emit node ctx). MEASURED on bake 2 (73fe62f4): a one-argument
                  ;; wrapper here made every two-argument call of such a multimethod "Wrong number of args (2) passed to a
                  ;; fn" (the DSL transpiler's emit — dsl-port-gate TRANSPILE-FAILED)
                  (-list3 (-sym "fn") (-vec3 x (-sym "&") r)
                    (-list4 (-sym "if") (-list2 (-sym "nil?") r)
                      (-list2 dispatch-fn x)
                      (-list4 (-core-sym "get") x dispatch-fn (-list2 (-core-sym "first") r)))))
                dispatch-fn)
        kr    (-mm-reader-kw dispatch-fn)]
    (if (nil? dname)
      (-defmulti-def name disp dflt hier kr)
      (-list3 (-sym "do") (-list3 (-sym "def") dname disp) (-defmulti-def name dname dflt hier kr)))))

;; (defmethod name dispatch-val [params] body…)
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
          (recur (+ i 1) (if (reader-symbol? f) (arr-push acc f) acc)))
        acc))))

;; (defrecord Point [x y]) → deftype + the record's registration + map->Point:
;;   (do (deftype Point [x y] …)
;;       (vs.core/rt-var-set! (vs.core/rt-scat " vs-record " (vs.core/prog-h-type-key Point)) [:x :y])
;;       (defn map->Point [m__0] (Point. (get m__0 :x) (get m__0 :y))))
;; A record instance is the map a deftype's is ({:vs-type "<ns>/Point" …}), so the record says so itself: its declared
;; fields, in order, in vs.core's var registry under a key no program spells — " vs-record " and the type's key, which
;; the deftype's `(def Point (vs.core/prog-h-type-object "<ns>/Point"))` holds (read out of it by
;; vs.core/prog-h-type-key) — read back by core's printer (core.vs prog-h-rec-fields: a record
;; prints #<ns>.Point{:x …, :y …}, Clojure's print-method for IRecord). The `do` answers map->Point's var, as before.
(defn defrecord-core [name fields rest]
  (if (not (reader-symbol? name))
    (-throw-err "defrecord requires a symbol name")
    (if (not (vs.form-runtime/isVector fields))
      (-throw-err "defrecord requires a field vector")
      (let [type-name (reader-symbol-name name)
            fsyms     (field-syms fields)
            nf        (vs.form-runtime/formCount fsyms)
            ctor      (-sym (str type-name "."))
            msym      (tmp-sym "m__" 0)
            map-args  (loop [i 0 acc (-vec0)]
                        (if (< i nf)
                          (recur (+ i 1) (arr-push acc
                            (-list3 (-core-sym "get") msym
                              (-kw (reader-symbol-name (-fnth fsyms i))))))
                          acc))
            fkws      (loop [i 0 acc (-vec0)]
                        (if (< i nf)
                          (recur (+ i 1) (arr-push acc (-kw (reader-symbol-name (-fnth fsyms i)))))
                          acc))]
        ;; no `->Name` here — the deftype this expands to defines it (the native
        ;; target's lowering, expand-deftype-leg), and a second def of the same var in one program
        ;; would be two members of one name.
        (-list4 (-sym "do")
          (-make-list (-form-into (-vec3 (-core-sym "deftype") name fields) rest))
          ;; its fields in the var registry (core.vs prog-h-rec-fields), and the printer of a record installed: a
          ;; program that defines none links none of it (core.vs prog-h-pr-object0)
          (-list3 (-sym "do")
                  (-list3 (vs.reader-host/sym "rt-var-set!" "vs.core")
                          (-list3 (vs.reader-host/sym "rt-scat" "vs.core") " vs-record "
                                  (-list2 (vs.reader-host/sym "prog-h-type-key" "vs.core") (-sym type-name)))
                          fkws)
                  (-list1 (vs.reader-host/sym "prog-h-pr-install!" "vs.core")))
          ;; map->Name keeps the keys past the fields, as Clojure's (Name/create m) does: (clojure.core/merge (Name. (get m
          ;; :f) …) (clojure.core/dissoc m :f …)). MEASURED before (UP1 finish, the b9 builder): (:c (map->R {:a 1 :b 2
          ;; :c 3})) nil (c5061)
          (-list4 (-sym "defn") (-sym (str "map->" type-name))
            (-vec1 msym)
            (-list3 (vs.reader-host/sym "merge" "clojure.core")
                    (-make-list (-acc-into (-acc1 ctor) map-args))
                    (-make-list (-acc-into (-acc2 (vs.reader-host/sym "dissoc" "clojure.core") msym) fkws)))))))))
(defn expand-defrecord [name fields & rest] (defrecord-core name fields rest))

;; (extend-protocol P Type (m [this] …) …) → one extend-type per Type
;; (an `(extend-type Type P …)` per Type group).
(defn extend-protocol-core [protocol-name args]
  (if (not (reader-symbol? protocol-name))
    (-throw-err "extend-protocol requires a protocol name")
    (let [n (vs.form-runtime/formCount args)
          forms
          (loop [i 0 acc (-vec0)]
            (if (>= i n)
              acc
              (let [tsym (-fnth args i)]
                (if (not (or (reader-symbol? tsym) (nil? tsym)))       ;; a type is a symbol, or nil (Clojure's nil type)
                  (recur (+ i 1) acc)
                  ;; methods run until the next bare symbol (next type) or end
                  (let [head (-vec3 (-core-sym "extend-type") tsym protocol-name)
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

;; ══ TYPES AND PROTOCOLS ON THE NATIVE TARGET ══════════════════════════════════════════════════════
;; deftype / defprotocol / extend-type lower to ordinary .vs here; the
;; analyzer's specials call these expanders and analyze the result. There
;; is no runtime-object registry (`$.deftype`, `$.defprotocol`, `$.extend_type`)
;; on the native target to lower to, so the representation is plain data:
;;   an instance = a map {:vs-type "<ns>/<T>" :<field> v …}, built by `<T>--vs-new` — `(T. …)`,
;;                 `(new T …)` and `->T` all reach it; `(:f x)` reads it, and so does `(.-f x)` (the
;;                 analyzer's property rule, vs--prop-get-node);
;;   a type      = its type object since L11 C13: `(def T (vs.core/prog-h-type-object "<ns>/<T>"))`
;;                 for a deftype (a record keeps its key string); readers of the key go through
;;                 vs.core/prog-h-type-key;
;;   a protocol  = an atom {"<method>" {<type-key> impl}} and one dispatch defn per method over
;;                 `<P>--vs-fn`, which keys on the value (a map's :vs-type, else its kind — "map" "string"
;;                 "number" … "regexp" "object", -leg-kind-form) and falls back to "default";
;;   extend-type = one swap! per method.
;; Thread-safety (CLAUDE.md, auto-parallelizing runtime rule): the
;; registry is an atom — slab-resident, one value for every thread.
;;
(defn- -leg-field-names [fields]      ;; the field NAMES of a field vector (metadata dropped, as defrecord does)
  (let [n (vs.form-runtime/formCount fields)]
    (loop [i 0 acc (-vec0)]
      (if (< i n)
        (let [f (-fnth fields i)]
          (recur (+ i 1) (if (reader-symbol? f) (arr-push acc (reader-symbol-name f)) acc)))
        acc))))
;; a MAP-literal form of flat k v items. Not `(hash-map k v …)`: a call of more than a few arguments
;; gaps the emit on this leg (MEASURED: `(hash-map :a s … :f s)`, 12 args, `V 1 0 1889 vs.jit-wasm/emit-gap`;
;; a 6-entry map literal compiles and runs).
(defn- -make-map [items] (vs.reader-host/makeMap (-as-accum items)))
(defn- -leg-syms [names]              ;; a fresh accumulator of symbols, one per name
  (let [n (vs.form-runtime/formCount names)]
    (loop [i 0 acc (-acc0)]
      (if (< i n) (recur (+ i 1) (-acc-push acc (-sym (-fnth names i)))) acc))))

;; does `form` use the bare symbol named `nm` anywhere in it
(defn- -leg-uses? [form nm]
  (if (reader-symbol? form)
    (if (reader-symbol-ns form) false (= (reader-symbol-name form) nm))
    (if (-coll-form? form)
      (let [n (vs.form-runtime/formCount form)]
        (loop [i 0]
          (if (< i n) (if (-leg-uses? (-fnth form i) nm) true (recur (+ i 1))) false)))
      false)))
;; an inline method arity ([this a …] body…) whose body names fields reads them from `this`, as Clojure's inline
;; methods see their type's fields: ([this a …] (let [f (get this :f) …] body…)) — only the fields the body names
;; and no param shadows (MEASURED: without this, `(defrecord Sq [s] P (area [this] (* s s)))` answered 0 —
;; the bare `s` read no field)
;; is `nm` one of the field names `names` (a vector of strings)
(defn- -leg-in? [names nm]
  (let [n (vs.form-runtime/formCount names)]
    (loop [i 0] (if (< i n) (if (= (-fnth names i) nm) true (recur (+ i 1))) false))))
;; `mut` the names of the fields held in cells (a CLJS deftype's ^:mutable fields, vs.cljs/cell): such a field is
;; bound to its CELL, as <f>--vs-cell — the analyzer reads a bare f through it and writes (set! f v) into it (CLJS
;; INTEROP, analyzer.vs); with no mut every field is bound to its value, as before
(defn- -leg-field-arity* [names mut ar] (-leg-field-arity-l names mut ar nil))
;; L20: `lay` the struct layout of the type ([lid aks], -leg-layout; nil for a type held as a map): a field binding is
;; (vs.core/rt-field this <lid> <ak> :f) — the field read in place when this is a struct of that layout, else `get`'s answer
(defn- -leg-field-arity-l [names mut ar lay]
  (let [ps   (-fnth ar 0)
        this (-fnth ps 0)
        body (-tail-of ar 1)
        n    (vs.form-runtime/formCount names)
        used (loop [i 0 k 0]
               (if (< i n)
                 (let [f (-fnth names i)]
                   (recur (+ i 1) (if (and (-leg-uses? body f) (not (-leg-uses? ps f))) (+ k 1) k)))
                 k))]
    (if (and (> used 0) (vs.form-runtime/isVector ps) (reader-symbol? this))
      (let [bnd (loop [i 0 acc (-acc0)]
                  (if (< i n)
                    (let [f (-fnth names i)]
                      (recur (+ i 1)
                             (if (and (-leg-uses? body f) (not (-leg-uses? ps f)))
                               (-acc-push (-acc-push acc (-sym (if (-leg-in? mut f) (str f "--vs-cell") f)))
                                          (cond (-leg-in? mut f) (-list3 (vs.reader-host/sym "prog-h-raw-get" "vs.core") this (-kw f))
                                                lay (-make-list (-acc5 (vs.reader-host/sym "rt-field" "vs.core") this (-fnth lay 0)
                                                                       (-fnth (-fnth lay 1) i) (-kw f)))
                                                ;; the field itself, never the user-level `get`: an ILookup deftype's get is its
                                                ;; own valAt (core.vs prog--get--2), and its methods' field reads went there —
                                                ;; MEASURED (2026-11-18): (count u) of a deftype whose count is its field n
                                                ;; answered (valAt u :n)'s [:got :n]; the JVM reads the field
                                                :else (-list3 (vs.reader-host/sym "prog-h-raw-get" "vs.core") this (-kw f))))
                               acc)))
                    acc))]
        (-list2 ps (-make-list (-acc-into (-acc2 (-sym "let") (-make-vector bnd)) body))))
      ar)))
;; one inline method spec, (m [this …] body…) or (m ([this] …) ([this a] …)), each arity's body given the fields
(defn- -leg-field-method* [names mut spec lay]
  (if (vs.form-runtime/isVector (-fnth spec 1))
    (-list-cons (-fnth spec 0) (-leg-field-arity-l names mut (-tail-of spec 1) lay))
    (let [n (vs.form-runtime/formCount spec)]
      (loop [i 1 acc (-acc1 (-fnth spec 0))]
        (if (< i n)
          (recur (+ i 1) (-acc-push acc (let [a (-fnth spec i)] (if (vs.form-runtime/isList a) (-leg-field-arity-l names mut a lay) a))))
          (-make-list acc))))))
;; a vector form with item j replaced by x
(defn- -form-set [f j x]
  (let [n (vs.form-runtime/formCount f)]
    (loop [i 0 acc (-acc0)]
      (if (< i n) (recur (+ i 1) (-acc-push acc (if (= i j) x (-fnth f i)))) (-make-vector acc)))))
;; a method spec's arities, each a list ([params] body…), onto an accumulator
(defn- -leg-arities-onto [acc spec]
  (if (vs.form-runtime/isVector (-fnth spec 1))
    (-acc-push acc (-make-list (-acc-from spec 1)))
    (-acc-onto acc spec 1)))
(defn- -leg-merge-spec [a b]
  (-make-list (-leg-arities-onto (-leg-arities-onto (-acc1 (-fnth a 0)) a) b)))
;; the inline impls, each method's body given the fields; the specs of one method in one protocol's run — Clojure's
;; `(m [this] …) (m [this a] …)` — merged into one multi-arity spec `(m ([this] …) ([this a] …))`, the form
;; extend-type takes (MEASURED: the second spec's swap! replaced the first's impl)
(defn- -leg-field-impls* [names mut impls] (-leg-field-impls-l names mut impls nil))
(defn- -leg-field-impls-l [names mut impls lay]
  (let [n (vs.form-runtime/formCount impls)]
    (loop [i 0 out (-vec0) run 0]
      (if (< i n)
        (let [x (-fnth impls i)]
          (if (vs.form-runtime/isList x)
            (let [spec (-leg-field-method* names mut x lay)
                  nm   (reader-symbol-name (-fnth x 0))
                  m    (vs.form-runtime/formCount out)
                  j    (loop [k run]
                         (if (< k m)
                           (if (= (reader-symbol-name (-fnth (-fnth out k) 0)) nm) k (recur (+ k 1)))
                           -1))]
              (recur (+ i 1) (if (< j 0) (-form-conj out spec) (-form-set out j (-leg-merge-spec (-fnth out j) spec))) run))
            (recur (+ i 1) (-form-conj out x) (+ (vs.form-runtime/formCount out) 1))))
        out))))
(defn- -leg-field-impls [names impls] (-leg-field-impls* names (-vec0) impls))
;; (satisfies? P x) of a protocol of this ns → (P--vs-sat? x), the predicate its defprotocol writes · (instance? T x)
;; of a deftype / defrecord of this ns → (= (vs.core/prog-h-vs-type x) T) — an instance is a map carrying its type's key
;; (the analyzer's vs-analyze-list-tail routes both here); a deftype instance is no map? (UP1 finish unit 5), so the
;; key is read by vs.core's prog-h-vs-type, not behind a map? test
(defn expand-typepred-leg [nm t x]
  (if (= nm "satisfies?")
    (-list2 (-sym (str (reader-symbol-name t) "--vs-sat?")) x)
    (-list3 (-sym "=") (-list2 (vs.reader-host/sym "prog-h-vs-type" "vs.core") x)
            (-list2 (vs.reader-host/sym "prog-h-type-key" "vs.core") t))))

;; (deftype T [f …] P (m [this] …) …) in ns `qname`'s namespace →
;;   (do (def T (vs.core/prog-h-type-object "<qname>"))   ;; the type object, for a record (kind 1) as for a deftype (kind 2)
;;       (defn T--vs-new [f …] (vs.core/rt-typed {:vs-type "<qname>" :f f …} <kind>))   ;; 1 a record, 2 a deftype
;;       (defn ->T [f …] (T--vs-new f …))
;;       (extend-type T P (m [this] …) …))          ;; only when impls are given; a method body sees the fields bare
;; (`mut` the fields held in cells — a CLJS deftype's ^:mutable fields, or the native leg's (G3):
;; T--vs-new stores (cellctor f) for each, the analyzer reading/writing through the cell)
(defn expand-deftype-leg* [qname tname form mut]
  (expand-deftype-leg-k* qname tname form mut 2 (vs.reader-host/sym "cell" "vs.cljs")))
;; kind: the type mark the instance carries (program-runtime $typed_kind — UP1 finish unit 5): 1 a record (the analyzer
;; passes it for a defrecord's deftype, vs-deftype), 2 a deftype instance
;; cellctor: the cell a `mut` field is held in — vs.cljs/cell for the CLJS leg, vs.core/prog-h-field-cell for the
;; native leg (G3, L11 C6): the kernel's volatile block marked as a FIELD cell (core.vs, DEFTYPE FIELD CELLS), so the
;; analyzer reads a bare mutable field through its cell, (set! f v) writes it, `(.-f t)` / `(:f t)` / pr-str answer its
;; value, and a volatile a program stores in a field of its own is told from a cell. The write persists on the instance
;; the constructor's value for field f at index i of `hints` (a vector of "int32" | "float64" | "boolean" | "ref" | "" per
;; field, analyzer.vs native-field-hints): a ^:int32 field is a 32-bit slot — VSv1 core.js:4388@1b37d45e writes it with
;; writeI32 — so the value kept is the int coercion of the argument, `(unchecked-int f)`: `(T20. 4294967297)` reads 1,
;; `(T20. 2147483648)` reads -2147483648. (It was `(bit-or f 0)`, the VSv1 idiom: bit-or narrows only where the bit
;; operations are 32-bit — a language namespace; in a user namespace they are Clojure's, over 64-bit longs
;; (vs/docs/semantics.md "Bit operations"), so the value stayed past 32 bits and the fixed-layout constructor's i32
;; store trapped — MEASURED: `(deftype B [^:int32 a]) (B. 4294967297)` rc 134 "integer overflow",
;; `(bit-or 4294967297 0)` 4294967297, `(unchecked-int 4294967297)` 1, on the committed builder too.)
;; A ^:boolean field a byte read back as a boolean, `(boolean f)`. ^:float64 and ^:ref keep the value as given
;; (a number is a double; a ref field holds any value).
;; The fixed-layout slab BLOCK these hints name in VSv1 (L11 C12) is -leg-slab?'s: a deftype whose every field is hinted is
;; built by expand-deftype-leg-kh* as one struct block, each field's value coerced here and written with rt-struct-set-mut.
(defn- -leg-coerce [hints i f]
  (let [h (if (< i (vs.form-runtime/formCount hints)) (-fnth hints i) "")]
    (if (-val-eq h "int32")
      (-list2 (-core-sym "unchecked-int") (-sym f))
      (if (-val-eq h "boolean")
        (-list2 (-sym "boolean") (-sym f))
        (if (-val-eq h "int64")
          (-list2 (vs.reader-host/sym "num-long" "vs.core") (-sym f))
          ;; a ^double field holds a double, as Clojure's primitive field does: (->Dbl 2 3) reads 2.0. A record's slots are
          ;; ref slots (P1), so only this coercion makes it one. MEASURED before (landing C pair 97d1257895fb7b67,
          ;; p1_record_struct_test a-hinted-field-reads-back-as-written): (:d r) answered 2, (double? (:d r)) false
          (if (-val-eq h "float64")
            (-list2 (-core-sym "double") (-sym f))
            (-sym f)))))))
;; the sstruct.vs field type code of a layout hint (vs/src/vs/kernel/wasm/sstruct.vs: 1 int32 · 2 float64 · 3 boolean · 4 ref),
;; 0 for a field with none
(defn- -leg-hint-code [h]
  (if (-val-eq h "int32")
    1
    (if (-val-eq h "float64")
      2
      (if (-val-eq h "boolean")
        3
        (if (-val-eq h "ref") 4 (if (-val-eq h "int64") 5 0))))))
;; is this deftype a FIXED-LAYOUT one (L11 C12, RAM-04; VSv1 runtime.js:6538-6610@1b37d45e V.defType): kind 2 (a deftype, never a
;; defrecord), at least one field, EVERY field carrying a layout hint, and no field held in a cell (^:mutable): its instance is
;; ONE block of the kernel's struct genus, not a map. A type with any un-hinted field, or any mutable one (whose cell is a
;; map entry's value), keeps the map representation — the two coexist (core.vs struct-get-arm answers a block's fields for
;; `get` / `.-f` as the map answers its entries)
;; L20 (HOT-2): EVERY native deftype is a struct block, not only an all-hinted one — a field with no layout hint is a ref
;; field (code 4), as a ^:ref one is — so its fields read in place and its type's word rides the block (rt-struct-alloc-t).
;; Still a map: a record (kind 1), a deftype with a ^:mutable field (its cell is a map entry's value, L11), and the CLJS
;; leg's deftype (its cells are vs.cljs's; `native` is false there)
(defn- -leg-slab? [n mut kind native]
  (if (or (= kind 2) (= kind 1))   ;; P1 record-struct (2026-12-03): a native record is a struct block too
    (if native (= (vs.form-runtime/formCount mut) 0) false)
    false))
;; the type codes of a fixed-layout type's fields, as a vector form
;; the type code of field i of a struct: its layout hint's, 4 (a ref) for a field with none
(defn- -leg-code [hints i]
  (let [c (if (< i (vs.form-runtime/formCount hints)) (-leg-hint-code (-fnth hints i)) 0)] (if (= c 0) 4 c)))
(defn- -leg-hint-codes [hints n]
  (loop [i 0 acc (-acc0)]
    (if (< i n) (recur (+ i 1) (-acc-push acc (-leg-code hints i))) (-make-vector acc))))
;; THE LAYOUT of a struct type, as sstruct.vs shape_register lays its fields over their codes (8-B header; 1 int32 4 B
;; aligned 4 · 2 float64 8/8 · 3 boolean 1/1 · 4 ref, a slot aligned 8 — the ExtCID v3 core, EXTCID_CORE (64 B), read
;; from vs.core/rt-extcid-core as sstruct.vs ss_type_size reads the global: the v2 width (256) held here after the kernel
;; moved to 64 placed every field 192 B too far per ref field before it, and `.-f` / a method's bare field read the stale
;; bytes there — nil, or a slot naming no page): [lay aks] — lay the LAYOUT KEYWORD,
;; :vs-lay-<h> with h Clojure's hash of the shape's signature "<qname>|<f>:<code>|…" (core.vs prog-h-shape-sig's text;
;; vs.core/rt-str-hash32, a member-served row, run here at expansion), which the constructor stamps on the block
;; (rt-struct-alloc-t: the interned keyword's offset) and every read compiled against the layout names as a constant,
;; and aks the fields' (block offset · 8 + code), the block offset EXTCID_OWN (vs.core/rt-extcid-own, 256) + the shape
;; offset (sstruct.vs SS_BLK_FIELDS 264 - SS_HDR 8). A read compiled against them is vs.core/rt-field's one compare and
;; one read (or the emitter's inline one). Both widths are the runtime's rows, never a number of this file's (invariant A).
(defn- -leg-align [off c]
  (let [m (if (= c 1) 3 (if (= c 3) 0 7))]
    (loop [o off] (if (= 0 (bit-and o m)) o (recur (+ o 1))))))
(defn- -leg-size [c]
  (if (= c 1)
    4
    (if (= c 2) 8 (if (= c 3) 1 (if (= c 5) 8 (vs.core/rt-extcid-core))))))
(defn -leg-layout [qname names hints]
  (let [n (vs.form-runtime/formCount names)]
    (loop [i 0 off 8 sig qname aks (-acc0)]
      (if (< i n)
        (let [c (-leg-code hints i)
              o (-leg-align off c)]
          (recur (+ i 1) (+ o (-leg-size c)) (str sig "|" (-fnth names i) ":" c) (-acc-push aks (+ (* (+ (vs.core/rt-extcid-own) o) 8) c))))
        (-vec2 (-kw (str "vs-lay-" (vs.core/rt-str-hash32 sig))) (-make-vector aks))))))
;; the fixed-layout constructor's body: (let [s__ (vs.core/rt-struct-alloc T--vs-shape)]
;;   (vs.core/rt-struct-set-mut s__ 0 <f0 coerced>) … s__) — rt-struct-alloc writes the block's header only (the kernel never
;; memsets, rule 12) and EVERY field is written here, one set per declared field, before the instance is answered
(defn- -leg-slab-body [names hints tname tw lid flags]
  (let [n (vs.form-runtime/formCount names)
        sv (-sym "s__")
        put (vs.reader-host/sym "rt-struct-set-mut" "vs.core")
        puts (loop [i 0
                    acc (-acc0)]
               (if (< i n)
                 (recur (+ i 1)
                        (-acc-push acc
                                   (-list4 put sv i
                                           (-leg-coerce hints i (-fnth names i)))))
                 (-acc-push acc sv)))]
    (-make-list (-acc-into (-acc2 (-sym "let")
                                  (-vec2 sv
                                         (-make-list (-acc5 (vs.reader-host/sym "rt-struct-alloc-t"
                                                                                "vs.core")
                                                            (-sym (str tname
                                                                       "--vs-shape"))
                                                            tw lid flags))))
                           (-make-vector puts)))))
(defn expand-deftype-leg-k* [qname tname form mut kind cellctor]
  (expand-deftype-leg-kh* qname tname form mut kind cellctor (-vec0)))
(defn expand-deftype-leg-kh* [qname tname form mut kind cellctor hints]
  (let [names (-leg-field-names (-fnth form 2))
        n     (vs.form-runtime/formCount names)
        slab  (-leg-slab? n mut kind (-val-eq (reader-symbol-name cellctor) "prog-h-field-cell"))
        ;; P1 record-struct: a record's fields are all REF slots (code 4) whatever their hints — the hint still coerces the
        ;; value at construction (-leg-coerce), and the slot hands back exactly the value the record map held (a code-2
        ;; slot reads an integral double back as a Long: the C11 note at core.vs prog-h-tup-class)
        lhints (if (= kind 1) (-vec0) hints)
        lay   (if slab (-leg-layout qname names lhints) nil)
        ;; the type's WORD (L20, C3): eve's from the qualified name, the index of every method table (program_runtime.vs
        ;; THE METHOD TABLES); a struct holds it @+4, a typed map in its mark
        tw    (vs.core/rt-type-word qname)
        impls (-leg-field-impls-l names mut (-tail-of form 3) lay)
        ctor  (-sym (str tname "--vs-new"))
        kvs   (loop [i 0 acc (-acc2 (-kw "vs-type") qname)]
                (if (< i n)
                  (let [f (-fnth names i)]
                    (recur (+ i 1) (-acc-push (-acc-push acc (-kw f))
                                              (if (-leg-in? mut f) (-list2 cellctor (-leg-coerce hints i f)) (-leg-coerce hints i f)))))
                  acc))
        ;; the type's own binding (L11 C13): a deftype's or a record's name (kind 2 or 1, map or fixed-layout
        ;; representation) holds its type OBJECT — (vs.core/prog-h-type-object "<qname>"), the one interned Class
        ;; value of the qname, so (class (T. 1)) is T itself and identical? holds across calls, for a record
        ;; as on the JVM ((= (class (R. 1 2)) R), JVM-measured); the key string its class machinery reads is
        ;; recovered from the object by vs.core/prog-h-type-key (instance?, extend-type, the dispatch key)
        ;; (the type's word is claimed there first: two types of one word are refused, core.vs prog-h-type-def!)
        tdef  (-list3 (-sym "def") (-sym tname) (-list2 (vs.reader-host/sym "prog-h-type-def!" "vs.core") qname))
        ;; a fixed-layout type (L11 C12): its shape is registered once at definition — (def T--vs-shape
        ;; (vs.core/prog-h-type-shape! "<qname>" ["a" …] [1 …])), the shape id the constructor allocates over — and
        ;; T--vs-new builds ONE struct block; any other type builds the typed map
        ;; P1 record-struct (2026-12-03): a record's block stands for the record MAP its constructor built before —
        ;; T--vs-mat builds that map from the block's fields ({:vs-type "<qname>" :f (rt-struct-get s i) …} typed 1 with the
        ;; type's word, the old constructor's form), and the shape is noted with it (vs.core/prog-h-rec-shape!), so the
        ;; kernel and core answer the rest of the record contract as that map (core.vs P1 RECORD-STRUCT)
        rmat  (if (if slab (= kind 1) false)
                (let [sv (-sym "s__vsrec")
                      mkvs (loop [i 0 acc (-acc2 (-kw "vs-type") qname)]
                             (if (< i n)
                               (recur (+ i 1) (-acc-push (-acc-push acc (-kw (-fnth names i)))
                                                         (-list3 (vs.reader-host/sym "rt-struct-get" "vs.core") sv i)))
                               acc))]
                  (-list4 (-sym "defn") (-sym (str tname "--vs-mat")) (-vec1 sv)
                          (-list4 (vs.reader-host/sym "rt-typed-t" "vs.core") (-make-map mkvs) kind tw)))
                nil)
        forms (-acc-push (-acc-push (if slab
                                      (if (nil? rmat)
                                        (-acc3 (-sym "do")
                                               tdef
                                               (-list3 (-sym "def") (-sym (str tname "--vs-shape"))
                                                       (-list4 (vs.reader-host/sym "prog-h-type-shape!" "vs.core") qname
                                                               (-make-vector (-acc-into (-acc0) names))
                                                               (-leg-hint-codes hints n))))
                                        (-acc4 (-sym "do")
                                               tdef
                                               rmat
                                               (-list3 (-sym "def") (-sym (str tname "--vs-shape"))
                                                       (-make-list (-acc5 (vs.reader-host/sym "prog-h-rec-shape!" "vs.core") qname
                                                               (-make-vector (-acc-into (-acc0) names))
                                                               (-leg-hint-codes lhints n)
                                                               (-sym (str tname "--vs-mat")))))))
                                      (-acc2 (-sym "do")
                                             tdef))
                                    (-list4 (-sym "defn") ctor (-make-vector (-leg-syms names))
                                            (if slab
                                              ;; P1: a record's block carries the flags byte 0x20 (program_runtime.vs $recp)
                                              (-leg-slab-body names hints tname tw (-fnth lay 0) (if (= kind 1) 32 0))
                                              (-list4 (vs.reader-host/sym "rt-typed-t" "vs.core") (-make-map kvs) kind tw))))
                         (-list4 (-sym "defn") (-sym (str "->" tname)) (-make-vector (-leg-syms names))
                                 (-make-list (-acc-into (-acc1 ctor) (-make-vector (-leg-syms names))))))
        ;; a record's class also constructs from its fields, __meta and __extmap (Clojure's 2 + n-ary constructor,
        ;; c6301): (T. f … m e) — e's entries assoc'd on, m its metadata — as its own one-arity defn T--vs-new-ext
        ;; (analyzer.vs leg-new-suffix): one multi-arity T--vs-new did not emit as a nested form (records_protocols_test's
        ;; defrecord in a deftest's expression, MEASURED emit-gap from bake 4 on)
        forms (if (= kind 1)
                (let [mm (-sym "m__vsrec") ee (-sym "e__vsrec")]
                  (-acc-push forms
                    (-list4 (-sym "defn") (-sym (str tname "--vs-new-ext")) (-make-vector (-acc-push (-acc-push (-leg-syms names) mm) ee))
                            (-list4 (vs.reader-host/sym "prog-h-rec-ext" "vs.core")
                                    (-make-list (-acc-into (-acc1 ctor) (-make-vector (-leg-syms names))))
                                    mm ee))))
                forms)]
    (-make-list
      (if (> (vs.form-runtime/formCount impls) 0)
        (-acc-push forms (-make-list (-acc-push (-acc-into (-acc2 (-core-sym "extend-type") (-sym tname)) impls) (-kw "vs-inline"))))
        forms))))
(defn expand-deftype-leg [qname tname form] (expand-deftype-leg* qname tname form (-vec0)))
(defn expand-deftype-leg-k [qname tname form mut kind]
  (expand-deftype-leg-k* qname tname form mut kind (vs.reader-host/sym "prog-h-field-cell" "vs.core")))
;; the same, with the field layout hints (^:int32 …): vs-deftype's native lowering
(defn expand-deftype-leg-kh [qname tname form mut kind hints]
  (expand-deftype-leg-kh* qname tname form mut kind (vs.reader-host/sym "prog-h-field-cell" "vs.core") hints))

;; a fresh accumulator [this a1__ … a<ar-1>__] — a dispatch defn's params, and its call's args
(defn- -leg-params [this ar]
  (loop [q 1 a (-acc1 this)]
    (if (< q ar) (recur (+ q 1) (-acc-push a (-sym (str "a" q "__")))) a)))
;; a protocol method's param vectors, in order, as a vector form — nil when one holds `&` or two share a count (the
;; method then dispatches through one variadic defn, below)
(defn- -sig-arities [sig]
  (let [n   (vs.form-runtime/formCount sig)
        ars (-make-vector (loop [j 1 a (-acc0)]
                            (if (< j n)
                              (let [p (-fnth sig j)]
                                (recur (+ j 1) (if (vs.form-runtime/isVector p) (-acc-push a p) a)))
                              a)))
        k   (vs.form-runtime/formCount ars)
        bad (loop [i 0]
              (if (< i k)
                (let [p (-fnth ars i)
                      m (vs.form-runtime/formCount p)]
                  (if (or (loop [e 0]
                            (if (< e m)
                              (let [x (-fnth p e)]
                                (if (and (reader-symbol? x) (-val-eq (reader-symbol-name x) "&")) true (recur (+ e 1))))
                              false))
                          (loop [q 0]
                            (if (< q i)
                              (if (= (vs.form-runtime/formCount (-fnth ars q)) m) true (recur (+ q 1)))
                              false)))
                    true
                    (recur (+ i 1))))
                false))]
    (if bad nil ars)))
;; `(<head…> ([this a1__ …] (<callee> this a1__ …)) …)`: one arm per param vector of ars, the callee called with the
;; arm's own params — each argument the value the caller passed (no rest seq, no apply)
(defn- -leg-arms [head callee this ars]
  (loop [i 0 a head]
    (if (< i (vs.form-runtime/formCount ars))
      (let [ps (-make-vector (-leg-params this (vs.form-runtime/formCount (-fnth ars i))))]
        (recur (+ i 1) (-acc-push a (-list2 ps (-make-list (-acc-into (-acc1 callee) ps))))))
      (-make-list a))))

;; (defprotocol P (m [this] …) (m2 [this a] [this a b]) …) in ns `qname`'s namespace →
;;   (do (def P (atom (hash-map)))
;;       (defn P--vs-fn [m this]
;;         (let [t (get (deref P) m)]
;;           (or (get t (cond (map? this) (or (get this :vs-type) "map") (string? this) "string" … :else "object"))
;;               (get t "default")
;;               (throw (vs.core/prog-h-throwable "java.lang.IllegalArgumentException"
;;                        (str "No implementation of method: :" m " of protocol: #'<qname> found for class: "
;;                             <this's class name, -miss-class-form>))))))
;;       (defn P--vs-sat? [this] …)                                    ;; `satisfies?`: an impl for this's key
;;       (def P--vs-t-m (object-array 512))                             ;; the method's TABLE (L20), per method:
;;       (aset P--vs-t-m 1 (fn [this] ((P--vs-fn "m" this) this)))      ;;   slot 1 the MISS FN, the lookup above
;;       (vs.core/prog-h-ptab-reg! P "m" P--vs-t-m)
;;       (defn m [this] (vs.core/rt-ptc-call1 "<ns>/P--vs-t-m" this))   ;; one signature of 1-3 params: its row (P2)
;;       (defn m2 ([this a1__] ((vs.core/rt-ptc-fn "<ns>/P--vs-t-m2" this) this a1__))   ;; several: an arity each
;;                ([this a1__ a2__] ((vs.core/rt-ptc-fn "<ns>/P--vs-t-m2" this) this a1__ a2__)))
;;       …)
;; Several signatures were one variadic defn, `(defn m2 [this & args] (apply … this args))`, when a multi-arity defn
;; did not run in a linked program (MEASURED then: `RUN-TRIP … g2` for `(defn g2 ([a] …) ([a b] …))`; it runs since).
;; The rest seq handed the impl a COPY of each argument — a kernel LIST node holds its value inline — so an impl saw
;; another fn, map or vector than the caller's (EM4: eve's reference tag keyed a fn by identity and missed; MEASURED,
;; vs/test-xfail/eve-migration/identity/arg_identity_test.vs) and every call built and sealed a list. The variadic
;; form stays only for a signature holding `&` or two signatures of one count (-sig-arities).
;; The miss reads as Clojure's (UP1 "protocols / dispatch miss message", c2945–c2949): `No implementation of method:
;; :area of protocol: #'user/Shape found for class: java.lang.String`, nil's class `nil`, a deftype / defrecord / reify
;; `<ns>.<T>` (its key `<ns>/<T>`, the last "/" read as "."). The class name is computed here, on the miss only, from
;; core predicates — vs.interop/class-name-of's table for the kinds a program meets — since a program with a protocol
;; need not load vs.interop. MEASURED on the chain-final builder, the same forms in a program (no vs.interop loaded):
;; "s" -> java.lang.String · nil -> nil · (->Other 1) -> user.Other · 42 -> java.lang.Long · a reify -> user.reify__<k>.
(defn- -miss-class-form [this]
  (let [vt (-sym "vt__")
        i  (-sym "i__")
        cl (-acc-into (-acc1 (-sym "cond"))
             (-make-vector (-acc-push (-acc-push (-acc-push (-acc-push (-acc-push (-acc-push
               (-acc6 (-list2 (-core-sym "nil?") this) "nil"
                      (-list2 (-core-sym "string?") vt)
                        (-list3 (-sym "let") (-vec2 i (-list3 (-sym ".lastIndexOf") vt "/"))
                          (-list4 (-sym "if") (-list3 (-core-sym "<") i 0) vt
                            (-make-list (-acc4 (-core-sym "str") (-list4 (-core-sym "subs") vt 0 i) "."
                                               (-list3 (-core-sym "subs") vt (-list3 (-core-sym "+") i 1))))))
                      (-list2 (-core-sym "map?") this) "clojure.lang.PersistentArrayMap")
               (-list2 (-core-sym "string?") this)) "java.lang.String")
               (-list2 (-core-sym "boolean?") this)) "java.lang.Boolean")
               (-list2 (-core-sym "integer?") this)) "java.lang.Long")))
        cl (-acc-into cl
             (-make-vector (-acc-push (-acc-push (-acc-push (-acc-push (-acc-push (-acc-push
               (-acc6 (-list2 (-core-sym "number?") this) "java.lang.Double"
                      (-list2 (-core-sym "keyword?") this) "clojure.lang.Keyword"
                      (-list2 (-core-sym "symbol?") this) "clojure.lang.Symbol")
               (-list2 (-core-sym "vector?") this)) "clojure.lang.PersistentVector")
               (-list2 (-core-sym "set?") this)) "clojure.lang.PersistentHashSet")
               (-list2 (-core-sym "list?") this)) "clojure.lang.PersistentList")))
        cl (-acc-into cl
             (-make-vector (-acc6 (-list2 (-core-sym "seq?") this) "clojure.lang.LazySeq"
                                  (-list2 (-core-sym "fn?") this) "clojure.lang.AFunction"
                                  (-kw "else") "java.lang.Object")))]
    (-list3 (-sym "let") (-vec2 vt (-list2 (vs.reader-host/sym "prog-h-vs-type" "vs.core") this))
      (-make-list cl))))
;; the dispatch key of `this`, as a FORM: (cond (map? this) (or (get this :vs-type) "map") (string? this) "string" …
;; :else "object") — a record / deftype / reify instance its own key, a plain map "map", then the value's kind in the
;; order below (a vector before a seq, a list before a seq), a regex "regexp"; any other value "object". extend-type
;; keys an impl by the same names (analyzer.vs leg-type-key: String -> "string", nil -> "nil"; in the CLJS dialect
;; cljs.core's classes -> their kind, cljs-class-key). A kind no impl names reaches the protocol's "default".
(defn- -leg-kind-form [this]
  (let [kinds [["string?" "string"] ["number?" "number"] ["boolean?" "boolean"] ["nil?" "nil"] ["fn?" "function"]
               ["keyword?" "keyword"] ["vector?" "vector"] ["symbol?" "symbol"] ["set?" "set"] ["list?" "list"]
               ["seq?" "seq"]]]
    ;; an index walk: the compiler's own runtime trips on seq / first / rest of a vector (MEASURED: vs.core/cons-cell)
    ;; a record / deftype / reify / host instance its :vs-type (vs.core/prog-h-vs-type: a deftype instance is no map?,
    ;; UP1 finish unit 5), a plain map "map"
    (loop [i 0
           acc (-acc-push (-acc-push (-acc-push (-acc-push (-acc1 (-sym "cond"))
                                                           (-list2 (vs.reader-host/sym "prog-h-vs-type" "vs.core") this))
                                                (-list2 (vs.reader-host/sym "prog-h-vs-type" "vs.core") this))
                                     (-list2 (-core-sym "map?") this))
                          "map")]
      (if (< i (count kinds))
        (recur (+ i 1) (-acc-push (-acc-push acc (-list2 (-core-sym (nth (nth kinds i) 0)) this)) (nth (nth kinds i) 1)))
        (-make-list (-acc-push (-acc-push (-acc-push (-acc-push acc (-list2 (vs.reader-host/sym "rt-regex?" "vs.core") this))
                                                     "regexp")
                                          (-kw "else"))
                               "object"))))))
;; a protocol's qualified name as the interface class a JVM protocol generates: "eve.flat.chunk/IMapSource" ->
;; "eve.flat.chunk.IMapSource" — qname is "<ns>/<pname>". Over core fns only (count, subs, str): a new member calling a
;; host-served method (.lastIndexOf, .slice) is dropped by THE LINK's DROP_HC rule (-core-head-name's note above)
(defn- -iface-name [qname pname]
  (let [n (- (count qname) (+ (count pname) 1))]
    (if (< n 1) qname (str (subs qname 0 n) "." pname))))
(defn expand-defprotocol-leg [qname pname form]
  (let [sigs  (-tail-of form 2)
        fnm   (-sym (str pname "--vs-fn"))
        this  (-sym "this")
        t     (-sym "t__")
        msym  (-sym "m__")
        tk    (-leg-kind-form this)
        err   (-list2 (-sym "throw")                                       ;; Clojure's IllegalArgumentException (UP1 A3)
                (-list3 (vs.reader-host/sym "prog-h-throwable" "vs.core") "java.lang.IllegalArgumentException"
                  (-make-list (-acc5 (-core-sym "str") "No implementation of method: :" msym
                                     (str " of protocol: #'" qname " found for class: ") (-miss-class-form this)))))
        lookup (-list4 (-sym "defn") fnm (-vec2 msym this)
                 (-list3 (-sym "let") (-vec2 t (-list3 (-core-sym "get") (-list2 (-core-sym "deref") (-sym pname)) msym))
                   ;; nil takes no Object ("default") impl, as Clojure's (UP1 finish unit 5, c2950)
                   ;; then an impl under one of its class's supertypes (vs.core/prog-h-proto-find, UP1 finish unit 5)
                   ;; then a deftype whose class implements the protocol's INTERFACE by name — `<ns>.<P>`, the class a
                   ;; JVM protocol generates (a deftype may name it in place of the protocol: eve.flat.chunk's handles
                   ;; implement eve.flat.chunk.IMapSource) — its method of that name through vs.interop's hook
                   ;; (vs.core/prog-h-iface-method: nil for any value no deftype). MEASURED before (2026-11-18, eve
                   ;; flat1 on the pair 972d05a42ec9ca08): (count f) of a FlatMap "No implementation of method: :-mcount
                   ;; of protocol: #'eve.flat.chunk/IMapSource found for class: eve.flat.chunk.FlatMap"
                   (-make-list (-acc6 (-sym "or") (-list3 (-core-sym "get") t tk)
                                      (-list3 (vs.reader-host/sym "prog-h-proto-find" "vs.core") t this)
                                      (-list4 (vs.reader-host/sym "prog-h-iface-method" "vs.core") this (-iface-name qname pname) msym)
                                      (-list4 (-sym "if") (-list2 (-core-sym "nil?") this) nil (-list3 (-core-sym "get") t "default")) err))))
        ;; (defn P--vs-sat? [this] (let [k__ <tk>] (loop [ms__ (vals (deref P))] (if (seq ms__) (if (let [t__ (first
        ;; ms__)] (or (contains? t__ k__) (contains? t__ "default"))) true (recur (rest ms__))) false)))) — `satisfies?`
        kk    (-sym "k__")
        ms    (-sym "ms__")
        sat   (-list4 (-sym "defn") (-sym (str pname "--vs-sat?")) (-vec1 this)
                (-list3 (-sym "let") (-vec2 kk tk)
                  (-list3 (-sym "loop") (-vec2 ms (-list2 (-core-sym "vals") (-list2 (-core-sym "deref") (-sym pname))))
                    (-list4 (-sym "if") (-list2 (-core-sym "seq") ms)
                      (-list4 (-sym "if")
                        (-list3 (-sym "let") (-vec2 t (-list2 (-core-sym "first") ms))
                          (-list4 (-sym "or") (-list3 (-core-sym "contains?") t kk)
                                  (-list2 (-core-sym "some?") (-list3 (vs.reader-host/sym "prog-h-proto-find" "vs.core") t this))
                                  (-list3 (-sym "and") (-list2 (-core-sym "some?") this) (-list3 (-core-sym "contains?") t "default"))))
                        true
                        (-list2 (-sym "recur") (-list2 (-core-sym "rest") ms)))
                      false))))
        n     (vs.form-runtime/formCount sigs)
        forms (loop [i 0 acc (-acc4 (-sym "do")
                                    (-list3 (-sym "def") (-sym pname) (-list2 (-core-sym "atom") (-list1 (-core-sym "hash-map"))))
                                    lookup sat)]
                (if (>= i n)
                  acc
                  (let [sig (-fnth sigs i)]
                    (if (and (vs.form-runtime/isList sig) (reader-symbol? (-fnth sig 0)))
                      (let [mname (reader-symbol-name (-fnth sig 0))
                            nv    (loop [j 1 k 0 ar 0]              ;; k = param vectors seen, ar = the last one's arity
                                    (if (< j (vs.form-runtime/formCount sig))
                                      (let [p (-fnth sig j)]
                                        (if (vs.form-runtime/isVector p)
                                          (recur (+ j 1) (+ k 1) (vs.form-runtime/formCount p))
                                          (recur (+ j 1) k ar)))
                                      (-vec2 k ar)))
                            ;; L20 (HOT-1): the method's TABLE, an Object array indexed by the receiver's type word
                            ;; (program_runtime.vs THE METHOD TABLES), registered on the protocol for extend / extend-type
                            ;; to fill (core.vs prog-h-ptab-reg!). Entry 0 (no type's byte) holds in its impl slot, index 1,
                            ;; the MISS FN — (fn [this a…] ((P--vs-fn "m" this) this a…)), the lookup above then the call,
                            ;; variadic for a method of several arities — so the call is (vs.core/rt-ptc-fn "<tab var>" this): the
                            ;; type's impl or the miss fn, applied, with no `or` (its let held and released the impl, two
                            ;; legs a call, MEASURED) and no test
                            tsym  (-sym (str pname "--vs-t-" mname))
                            ars   (if (= (-fnth nv 0) 1) nil (-sig-arities sig))
                            miss  (cond
                                    (= (-fnth nv 0) 1)
                                    (-list3 (-sym "fn") (-make-vector (-leg-params this (-fnth nv 1)))
                                      (-make-list (-acc-into (-acc1 (-list3 fnm mname this))
                                                             (-make-vector (-leg-params this (-fnth nv 1))))))
                                    (not (nil? ars))
                                    (-leg-arms (-acc1 (-sym "fn")) (-list3 fnm mname this) this ars)
                                    :else
                                    (-list3 (-sym "fn") (-vec3 this (-sym "&") (-sym "args__"))
                                      (-list4 (-core-sym "apply") (-list3 fnm mname this) this (-sym "args__"))))
                            acc   (-acc-push (-acc-push (-acc-push acc (-list3 (-sym "def") tsym (-list2 (-core-sym "object-array") 512)))
                                                        (-list4 (-core-sym "aset") tsym 1 miss))
                                             (-list4 (vs.reader-host/sym "prog-h-ptab-reg!" "vs.core") (-sym pname) mname tsym))
                            ;; P2 (GEOMEAN-LEVERS §4.2, 2026-12-03): the call names the table by its VAR's qualified name
                            ;; — "<ns>/<P>--vs-t-<m>", the id a read of tsym compiles to (analyzer vs-analyze-symbol: an
                            ;; own def reads as "<nsc-name>/<name>", qname's own prefix), an interned literal leaf — in
                            ;; place of reading tsym. The row (program_runtime.vs THE PROTOCOL CALL-SITE CACHE) answers the
                            ;; type's impl from this thread's cache while the var's root and the table's value are the
                            ;; ones it filled under; on a miss it reads the table by that name and takes rt-ptab-fn's path,
                            ;; the miss fn above included, unchanged
                            tnm   (str qname "--vs-t-" mname)
                            call  (-list3 (vs.reader-host/sym "rt-ptc-fn" "vs.core") tnm this)
                            dfn   (cond
                                    (= (-fnth nv 0) 1)
                                    (let [ar (-fnth nv 1)]
                                      (if (and (>= ar 1) (<= ar 3))
                                        ;; EM1 EVM-7: a fixed arity of 1-3 (the receiver counted) is ONE row, (vs.core/rt-ptc-call<ar>
                                        ;; "<table var>" this a...) -- the table and the impl's indexed entry together (program_runtime.vs
                                        ;; THE PROTOCOL CALL, THE PROTOCOL CALL-SITE CACHE); past 3 the fn value is applied as before
                                        (-list4 (-sym "defn") (-sym mname) (-make-vector (-leg-params this ar))
                                          (-make-list (-acc-into (-acc2 (vs.reader-host/sym (str "rt-ptc-call" ar) "vs.core") tnm)
                                                                 (-make-vector (-leg-params this ar)))))
                                        (-list4 (-sym "defn") (-sym mname) (-make-vector (-leg-params this ar))
                                          (-make-list (-acc-into (-acc1 call) (-make-vector (-leg-params this ar)))))))
                                    (not (nil? ars))
                                    (-leg-arms (-acc2 (-sym "defn") (-sym mname)) call this ars)
                                    :else
                                    (-list4 (-sym "defn") (-sym mname) (-vec3 this (-sym "&") (-sym "args__"))
                                      (-list4 (-core-sym "apply") call this (-sym "args__"))))]
                        (recur (+ i 1) (-acc-push acc dfn)))
                      (recur (+ i 1) acc)))))]
    (-make-list forms)))

;; (js/URL. s) on the wasm leg (the analyzer's vs--leg-new): js/URL is a JS host class — computation
;; wearing a host API (vs/CLAUDE.md: native .vs, never an import) — so the parse is .vs: a map of the WHATWG fields the leg's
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
;;           (if (or (= n__ 10) (and (>= n__ 20) (= (.charCodeAt s__ (- n__ 1)) 90)))   ;; "Z" — a code, as a char reads apart
;;             (+ (* 86400000 days) <h m s ms>)
;;             (throw (ex-info "js/Date: …" {:value s__}))))
;;         (throw (ex-info "js/Date: …" {:value s__})))))
;; (every builder call here takes six arguments or fewer: a wide call is the leg's weak spot)
(defn- -date-err [s msg] (-list2 (-sym "throw") (-list3 (-sym "ex-info") msg (-list3 (-core-sym "hash-map") (-kw "value") s))))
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
                (-acc-push n)   (-acc-push (-list2 (-core-sym "count") s)))
        utc? (-list3 (-sym "or") (-list3 (-sym "=") n 10)
                             (-list3 (-sym "and") (-list3 (-sym ">=") n 20) (-list3 (-sym "=") (-list3 (-sym ".charCodeAt") s (-list3 (-sym "-") n 1)) 90)))
        hms  (-list5 (-sym "+") (-list3 (-sym "*") 3600000 (-list3 d 11 2)) (-list3 (-sym "*") 60000 (-list3 d 14 2)) (-list3 (-sym "*") 1000 (-list3 d 17 2))
                            (-list4 (-sym "if") (-list3 (-sym "=") (-list3 (-sym ".charCodeAt") s 19) 46) (-list3 d 20 3) 0))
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
;; A protocol for which `core?` answers true is clojure.core's own (the analyzer's core-protocol-sym?: `Inst`, whose value
;; is vs.core's map, not an atom); each of its methods joins it through vs.core (core.vs THE INST PROTOCOL):
;;   (vs.core/core-proto-extend! P <tk> "m" (fn [this] …))
;; each protocol named also notes the type (vs.core/prog-h-proto-type!: satisfies? and extends? read it, a marker
;; protocol with no methods included) and, unless a deftype's inline impls wrote the form (its trailing :vs-inline,
;; expand-deftype-leg-k*), lists it among the protocol's extenders — UP1 finish unit 5
(defn -extend-inline? [specs]
  (let [n (vs.form-runtime/formCount specs)]
    (loop [i 0] (if (< i n) (if (kw-named? (-fnth specs i) "vs-inline") true (recur (+ i 1))) false))))
(defn expand-extend-type-leg* [tk form core?]
  (let [;; a type DESIGNATOR SYMBOL (a deftype's own, or a qualified one: the analyzer's leg-type-key) evaluates to
        ;; the type object since C13; the impl tables key by the qname string, so the symbol is read through
        ;; vs.core/prog-h-type-key. Every other `tk` is passed as it is: a string key (a built-in's, "default", a reify
        ;; site's literal) is already the key, and the CLJS (vs.cljs/class-key <var>) form answers a key STRING itself
        ;; (it reads a type object's key, and a box class's :vs-class) -- wrapped in prog-h-type-key it would re-key
        ;; a box class "js.X" as "js/X" (MEASURED, L11-c13 take: (vs.core/prog-h-type-key "js.XMLHttpRequest") answers
        ;; "js/XMLHttpRequest"; an instance's dispatch key is its own :vs-type, which class-key's contract says is
        ;; the :vs-class, unchanged) and no instance would find its impl
        tk    (if (reader-symbol? tk)
                (-list2 (vs.reader-host/sym "prog-h-type-key" "vs.core") tk)
                tk)
        specs (-tail-of form 2)
        n (vs.form-runtime/formCount specs)
        r (-sym "r__")
        inline (-extend-inline? specs)]
    (loop [i 0 proto nil acc (-acc1 (-sym "do"))]
      (if (>= i n)
        (-make-list acc)
        (let [x (-fnth specs i)]
          (cond
            (reader-symbol? x)
              (recur (+ i 1) x
                     (if (core? x) acc (-acc-push acc (-list4 (vs.reader-host/sym "prog-h-proto-type!" "vs.core") x tk inline))))
            (and proto (vs.form-runtime/isList x) (reader-symbol? (-fnth x 0)))
            (let [mname (reader-symbol-name (-fnth x 0))
                  impl  (-make-list (-acc-into (-acc1 (-sym "fn")) (-tail-of x 1)))
                  kk    (-sym "k__")
                  ii    (-sym "i__")]
              (recur (+ i 1) proto
                (-acc-push acc
                  (if (core? proto)
                    (-list5 (vs.reader-host/sym "core-proto-extend!" "vs.core") proto tk mname impl)
                    ;; (let [k__ <tk> i__ (fn …)] (swap! P …) (vs.core/prog-h-ptab-put! P "m" k__ i__)): the impl in the
                    ;; protocol's map (the miss path's, satisfies?'s) and in the method's table (L20, the call's)
                    (-list4 (-sym "let") (-vec4 kk tk ii impl)
                      (-list3 (-core-sym "swap!") proto
                        (-list3 (-sym "fn") (-vec1 r)
                          (-list4 (-core-sym "assoc") r mname
                            (-list4 (-core-sym "assoc") (-list3 (-core-sym "get") r mname) kk ii))))
                      (-list5 (vs.reader-host/sym "prog-h-ptab-put!" "vs.core") proto mname kk ii))))))
            :else (recur (+ i 1) proto acc)))))))
(defn expand-extend-type-leg [tk form] (expand-extend-type-leg* tk form (fn [p] false)))

;; ── cross-thread eval (family F4) ─────────────────────────────────────

;; (in target & body) → (thread-dispatch target (fn [] …))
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

;; (future & body) → (thread-future (fn [] …))
(defn future-core [body]
  (if (-val-eq (vs.form-runtime/formCount body) 0)
    (-throw-err "future: requires a body")
    (-list2 (-sym "thread-future")
      (-list3 (-sym "fn")
                                 (-vec0)
                                 (one-or-do body)))))
(defn expand-future [& body] (future-core body))

;; (spawn …) → (thread-spawn …)
;; The opts-map arm fires for ANY truthy non-list non-symbol non-keyword
;; object — which includes VECTORS, so the conveyance-vector branch
;; below it is unreachable. Kept as observed, not repaired.
(defn spawn-core [args]
  ;; (spawn {:id :name}) -> (thread-spawn {:id :name}): a named worker (a worker handle). The opts-map
  ;; arm fires for MAPS only (form-map?): a conveyance VECTOR is skipped (VSv1 macros.js:1102-1110) —
  ;; (spawn [x] body...) -> (thread-spawn (fn [] body...)) — and anything else is a body.
  (if (-val-eq (vs.form-runtime/formCount args) 0)
    (-throw-err "spawn: requires a body")
    (let [first (-fnth args 0)]
      (if (form-map? first)
        (-list2 (-sym "thread-spawn") first)
        (if (vs.form-runtime/isVector first)
          (-list2 (-sym "thread-spawn")
            (-list3 (-sym "fn")
                    (-vec0)
                    (one-or-do (-tail-of args 1))))
          (-list2 (-sym "thread-spawn")
            (-list3 (-sym "fn")
                    (-vec0)
                    (one-or-do args))))))))
(defn expand-spawn [& args] (spawn-core args))

;; (pmap f coll & colls). A single collection dispatches across the worker pool via (thread-pmap f coll)
;; (core.vs's parallel engine: 1024-chunk futures, order-preserving, (+ 2 W) chunk futures in flight ahead of the one delivered,
;; nothing run until the seq is realized -- Clojure's semi-lazy pmap: a lazy seq, (take 5 (pmap f (range))) terminates;
;; docs/port-gap-closure/lanes/L06-auto-parallel.md C3 -- VSv1's thread.js answered an eager vector, which fin_u6_semantics_test.vs refuses).
;; Multiple collections keep Clojure's multi-coll semantics via serial map (the old (mapv f coll) shape dropped the
;; colls past the first: (vec (pmap + [1 2 3] [4 5 6])) answered [1 2 3] (c1179)); auto-explain names that fallback.
;; Serial host / worker thread / tiny input all degrade to the serial branch inside thread-pmap -- never a trap.
(defn expand-pmap [f coll colls]
  (if (not (-truthy? f))
    (-throw-err "pmap: requires a function")
    (if (not (-truthy? coll))
      (-throw-err "pmap: requires a collection")
      (if (-val-eq (vs.form-runtime/formCount colls) 0)
        (-list3 (-sym "thread-pmap") f coll)
        (-list-cons (-sym "map") (-list-cons f (-list-cons coll colls)))))))

;; (pmap-sync f coll combiner?) — arity-preserving
(defn expand-pmap-sync [f coll combiner]
  (if (not (-truthy? f))
    (-throw-err "pmap-sync: requires a function")
    (if (not (-truthy? coll))
      (-throw-err "pmap-sync: requires a collection")
      (if (-defined? combiner)
        (-list4 (-sym "thread-pmap-sync") f coll combiner)
        (-list3 (-sym "thread-pmap-sync") f coll)))))

;; ── I/O capture + precision (family F6) ───────────────────────────────

;; (with-out-str & body) → (with-out-str* (fn [] (try … (finally false))))
;; The empty-body arm emits a ZERO-body fn, not (fn [] nil). The body sits in a try as Clojure's does (its with-out-str
;; is a `binding`, a try/finally), so a recur in it is refused, "Cannot recur across try" — MEASURED before (UP1 finish,
;; the b6 builder): (loop [i 0] (with-out-str (if (< i 3) (recur (inc i)) i))) answered "" (c0870, :throws).
(defn with-out-str-core [body]
  (-list2 (-sym "with-out-str*")
    (if (-val-eq (vs.form-runtime/formCount body) 0)
      (-list2 (-sym "fn") (-vec0))
      (-list3 (-sym "fn")
                                 (-vec0)
                                 (-list3 (-sym "try") (one-or-do body) (-list2 (-sym "finally") false))))))
(defn expand-with-out-str [& body] (with-out-str-core body))

;; (with-precision n :rounding MODE & body)
(defn with-precision-core [precision rest]
  (let [n        (vs.form-runtime/formCount rest)
        tagged?  (and (>= n 2)
                      (reader-keyword? (-fnth rest 0))
                      (-val-eq (.-name (-fnth rest 0)) "rounding"))
        rounding (if tagged?
                   (let [r (-fnth rest 1)]
                     (if (reader-symbol? r) (reader-symbol-name r) (str r)))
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
;; The transducible-head roster is `-transducible-head?` (in the analysis
;; helpers section below) and the parallel chunk size is the
;; `m-auto-par-chunk-size` atom (MACROSTATE). The EXPANDER LOGIC below
;; is pure over its arguments.

;; (fn …) / (fn* …) / (partial …)
(defn fn-form? [form]
  (and (vs.form-runtime/isList form)
       (reader-symbol? (-fnth form 0))
       (let [n (reader-symbol-name (-fnth form 0))]
         (or (-val-eq n "fn") (-val-eq n "fn*") (-val-eq n "partial")))))

;; heads that take the collection LAST inside a fused pipeline -- every head flush-par-xfs or flush-split-merge emits
;; in collection-last position (pmap-sync, partition-all, sequence, apply, par-xf-apply, and the split-merge mergers
;; distinct / take), so `=>`'s fused-thread-first never swaps a pipeline head's arguments (L06 C8)
(defn thread-last-head? [form]
  (and (vs.form-runtime/isList form)
       (reader-symbol? (-fnth form 0))
       (let [n (reader-symbol-name (-fnth form 0))]
         (or (-val-eq n "sequence") (-val-eq n "partition-all") (-val-eq n "pmap")
             (-val-eq n "distinct") (-val-eq n "take")
             (-val-eq n "pmap-sync") (-val-eq n "apply") (-val-eq n "par-xf-apply")))))

;; one path step. The two string branches (":"-prefixed and plain)
;; return the SAME (get x form), so they collapse to one test; symbols
;; are marker STRINGS in this form model, which is why isSym is tested
;; first.
(defn path-step [form x last?]
  (if (vs.form-runtime/isNumberForm form)
    (-list3 (-core-sym "get") x form)
    (if (reader-symbol? form)
      (-list2 form x)
      (if (or (analyzer-string? form) (-nil-or-bool? form))
        (-list3 (-core-sym "get") x form)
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

;; (+> x & forms) / (+>> x & forms)
(defn expand-path-thread-first [x & forms] (path-thread x forms false))
(defn expand-path-thread-last  [x & forms] (path-thread x forms true))

;; (comp xf1 xf2 …) for a group, or the single xf unchanged
(defn compose-xfs [grp]
  (if (-val-eq (vs.form-runtime/formCount grp) 1)
    (-fnth grp 0)
    (-make-list (-acc-into (-acc1 (-sym "comp")) grp))))

;; flush a transducible run as (sequence <composed>)
(defn flush-xfs [result grp]
  (if (-val-eq (vs.form-runtime/formCount grp) 0)
    result
    (arr-push result (-list2 (-sym "sequence") (compose-xfs grp)))))

;; flush a transducible run as the THREE-form parallel dispatch —
;; partition-all / pmap-sync / apply concat. The middle head is `pmap-sync`,
;; the head `thread-last-head?` names, so `=>` (thread-first) places the
;; collection LAST in it as it does for `=>>`; an earlier revision emitted
;; `thread-pmap-chunks`, which `thread-last-head?` does not list, so `=>`
;; built (thread-pmap-chunks <coll> (fn ...)) with f and chunks swapped
;; (docs/port-gap-closure/lanes/L06-auto-parallel.md C8, "Design decision":
;; flush-par-xfs goes back to emitting `pmap-sync`; auto_par_fuse_test.vs
;; pins that `=>`'s expansion contains `pmap-sync`).
(defn flush-par-xfs [result grp]
  (if (-val-eq (vs.form-runtime/formCount grp) 0)
    result
    (let [chunk (-sym "chunk__par")]
      (-form-conj3 result (-list2 (-sym "partition-all") (m-auto-par-chunk-size-get))
        (-list2 (-sym "pmap-sync")
          (-list3 (-sym "fn") (-vec1 chunk)
            (-list2 (-core-sym "vec")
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
;; collection LAST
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

;; ── auto-* restoration (GAP-AP-01..07) ─────────────────────────
;; VSv1's six auto-* macros (1b37d45e:src/vs/macros.js:1591-1869), ported to the
;; native expander dialect. auto>> / auto> are the fused-threading twins of
;; x>> / x> (consecutive transducible steps fuse via (sequence (comp …));
;; non-transducible steps thread plainly). auto-par>> classifies each
;; transducible group: par-safe groups (below) dispatch across the worker pool,
;; stateful groups fuse sequentially -- VSv1's _rewindGroups(parallel=true).

;; PAR_SAFE -- stateless transducers safe to chunk across workers
;; (1b37d45e:src/vs/macros.js:1465-1468), minus three VSv1 listed: dedupe
;; (harmless there only because the STATEFUL_MERGE_RECIPES test ran first --
;; it is a split-merge head below), take-while and halt-when (per-chunk they
;; contradict the D1 contract and Clojure: (=>> (concat (range 1024) (range 5))
;; (take-while #(< % 1000))) counted 1005 where the sequential reference
;; answers 1000 -- take-while ends the WHOLE sequence, halt-when's retf sees
;; the whole accumulation; docs/port-gap-closure/lanes/L06-auto-parallel.md C2).
;; Every other stateful transducible (take, drop, partition-*, distinct, …)
;; either split-merges or fuses sequentially: per-chunk (take 5) would take 5
;; of EVERY chunk.
(defn- -par-safe-head? [nm]
  (cond
    (-val-eq nm "map") true
    (-val-eq nm "filter") true
    (-val-eq nm "remove") true
    (-val-eq nm "keep") true
    (-val-eq nm "mapcat") true
    (-val-eq nm "cat") true
    (-val-eq nm "random-sample") true
    (-val-eq nm "replace") true
    :else false))

;; a step's head name: the bare-symbol `cat` step included (mirrors
;; is-transducible?'s head extraction); nil for anything else
(defn- -step-head-name [form]
  (if (and (reader-symbol? form) (-val-eq (reader-symbol-name form) "cat"))
    "cat"
    (if (and (vs.form-runtime/isList form) (reader-symbol? (-fnth form 0)))
      ;; the head's FULL name: reader-symbol-name is the name alone ("replace" for str/replace), so -core-head-name
      ;; must be handed the namespace too, as is-transducible? hands it
      (let [h (-fnth form 0) hns (reader-symbol-ns h)]
        (-core-head-name (if (nil? hns) (reader-symbol-name h) (str hns "/" (reader-symbol-name h)))))
      nil)))

;; a step's head par-safe?
(defn- -par-safe-step? [form]
  (let [nm (-step-head-name form)]
    (if (nil? nm) false (-par-safe-head? nm))))

;; STATEFUL_MERGE_RECIPES (a8f515179^:src/vs/macros.js:1906-1910): a stateful
;; step with a sequential merger over the chunks' concatenation
(defn- -split-merge-head? [nm]
  (if (-val-eq nm "distinct") true (if (-val-eq nm "dedupe") true (-val-eq nm "take"))))

;; the index of a group's first step that is not parallel-safe (n when every
;; step is: VSv1 _classifySteps, a group is 'par' only when ALL its steps are)
(defn- -group-par-prefix [grp]
  (let [n (vs.form-runtime/formCount grp)]
    (loop [i 0]
      (if (< i n)
        (if (-par-safe-step? (-fnth grp i))
          (recur (+ i 1))
          i)
        n))))

;; forms[0..k) of a form, as a vector form
(defn- -prefix-of [f k]
  (loop [i 0 acc (-acc0)]
    (if (< i k)
      (recur (+ i 1) (-acc-push acc (-fnth f i)))
      (-make-vector acc))))

;; VSv1's split-merge (a8f515179^:src/vs/macros.js:1912-1990 _emitSplitMerge):
;; the par-safe prefix AND the stateful step run per chunk, then ONE sequential
;; merger over the concatenation -- (distinct …), (sequence (dedupe) …),
;; (take n …) -- then the followups (the group's remaining steps) as one
;; sequential (sequence (comp …)). The chunk fn's parameter is chunk__sm (the
;; parallel flush's is chunk__par): auto-explain reads the shape off it.
(defn- flush-split-merge [result prefix stateful followups]
  (let [chunk (-sym "chunk__sm")
        nm (-step-head-name stateful)
        merger (if (-val-eq nm "distinct")
                 (-list1 (-sym "distinct"))
                 (if (-val-eq nm "dedupe")
                   (-list2 (-sym "sequence") (-list1 (-sym "dedupe")))
                   (-list2 (-sym "take") (-fnth stateful 1))))
        r (arr-push
            (-form-conj3 result (-list2 (-sym "partition-all") (m-auto-par-chunk-size-get))
              (-list2 (-sym "pmap-sync")
                (-list3 (-sym "fn") (-vec1 chunk)
                  (-list2 (-core-sym "vec")
                    (-list3 (-sym "sequence") (compose-xfs (arr-push prefix stateful)) chunk))))
              (-list2 (-sym "apply") (-sym "concat")))
            merger)]
    (if (-val-eq (vs.form-runtime/formCount followups) 0)
      r
      (arr-push r (-list2 (-sym "sequence") (compose-xfs followups))))))

;; flush one transducible group of auto-par>>: all par-safe -> the parallel
;; dispatch; a par-safe prefix (possibly empty) then distinct / dedupe / take
;; -> split-merge; any other stateful step -> sequential fusion
(defn- flush-auto-par-group [result grp]
  (let [n (vs.form-runtime/formCount grp)]
    (if (-val-eq n 0)
      result
      (let [p (-group-par-prefix grp)]
        (if (-val-eq p n)
          (flush-par-xfs result grp)
          (if (-split-merge-head? (-step-head-name (-fnth grp p)))
            (flush-split-merge result (-prefix-of grp p) (-fnth grp p) (-tail-of grp (+ p 1)))
            (flush-xfs result grp)))))))

;; the first stateful step auto-par>> refuses from the parallel path (no
;; split-merge recipe), by name; nil when every group dispatches or
;; split-merges -- auto-explain's :vs/warning
(defn- -auto-par-refusal [forms]
  (let [n (vs.form-runtime/formCount forms)]
    (loop [i 0 grp (-vec0)]
      (if (< i n)
        (let [form (-fnth forms i)]
          (if (is-transducible? form)
            (recur (+ i 1) (arr-push grp form))
            (let [r (-group-refusal grp)]
              (if (nil? r) (recur (+ i 1) (-vec0)) r))))
        (-group-refusal grp)))))

(defn- -group-refusal [grp]
  (let [n (vs.form-runtime/formCount grp)
        p (-group-par-prefix grp)]
    (if (-val-eq p n)
      nil
      (let [nm (-step-head-name (-fnth grp p))]
        (if (-split-merge-head? nm) nil nm)))))

;; group consecutive transducible forms; each group flushes through
;; flush-auto-par-group -- VSv1's _rewindGroups with parallel=true, phase 5
;; included
(defn transducify-auto-par [forms]
  (let [n (vs.form-runtime/formCount forms)]
    (loop [i 0 result (-vec0) grp (-vec0)]
      (if (< i n)
        (let [form (-fnth forms i)]
          (if (is-transducible? form)
            (recur (+ i 1) result (arr-push grp form))
            (recur (+ i 1)
                   (arr-push (flush-auto-par-group result grp) form)
                   (-vec0))))
        (flush-auto-par-group result grp)))))

;; U2.2 HOOK: the phase-1 cost gate is deleted — the seed-size estimator
;; and its gate (which downgraded a walked ->> to the sequential shape
;; when a compile-time estimate fell below the min-size threshold) are
;; gone. A walked ->> takes the sequential shape unconditionally here,
;; a reduce-shaped one is claimed by the analyzer's normaliser before
;; this walk runs, and parallel work goes only through the F6 engine,
;; never through a threaded expansion.

;; THE STAGE ROW GATE (type-system unit 5, step 2; docs/type-system/U5-fused-pipelines.md §2.5 rule 5). The auto>> the
;; whole-program hook makes of a `->>` groups its transducible steps into (sequence (comp …)), which realizes 32 OUTPUTS
;; ahead where the lazy chain realized 32 SOURCE items: an observer of a stage sees the difference. The analyzer passes,
;; while it analyzes the hook's form, a predicate of the chain's steps (analyzer.vs pl-chain-silent?: every transducible
;; step's row silent, unit 3's row-of); a chain it refuses is threaded as written. No predicate (VS_PIPE=0, or an auto>>
;; written by hand): every chain groups, as before. x>> / auto> / =>> are not asked: the first and the last are the
;; author's request for transducers, and auto> is unit 5's spec's to leave.
(def -xf-chain-ok (atom nil))
(defn xf-chain-gate! [p] (reset! -xf-chain-ok p))
(defn- -auto-chain-ok? [forms]
  (let [p (deref -xf-chain-ok)] (if (nil? p) true (if (p forms) true false))))

;; (auto>> x & forms) -- like x>>: fused sequential threading
(defn expand-auto-thread-last [x forms]
  (path-thread x (if (-auto-chain-ok? forms) (transducify-thread forms false) forms) true))

;; (auto> x & forms) -- like x>: fused thread-first
(defn expand-auto-thread-first [x forms]
  (fused-thread-first x (transducify-thread forms false)))

;; U2.2 HOOK (CF-D5 (iii)): (auto-par>> x & forms) is deleted — the shape
;; dies with the walk's use of it, and a user-typed auto-par>> no longer
;; expands (its dispatch entries are removed below with it). Parallel
;; work goes only through the F6 engine. The group machinery the shape
;; dispatched through (transducify-auto-par, the flush-* group forms)
;; stays: it is the => / =>> neighbourhood's machinery and L-ENGINE's
;; engine target, not this deletion's.

;; ---- auto-walk (GAP-AP-05): VSv1's _autoWalk/_autoWalkInner ----
;; (1b37d45e:src/vs/macros.js:1633-1818), ported to the native expander
;; dialect. Walks a form tree rewriting ->> to auto>> and -> to auto>
;; (fused). U2.2 HOOK retarget: ->> no longer rewrites to a parallel
;; shape — a reduce-shaped ->> chain is claimed by the analyzer's F1
;; normaliser before this walk runs (the normaliser learns the threaded
;; shape); every other ->> chain takes the sequential auto>> shape here.
;; `parallel?` is retained as the walk's shape parameter (inner loop
;; bodies walk with false, _autoWalkSeq) but selects no parallel target.
;; Deliberate deviation from VSv1: quoted forms are NOT walked -- rewriting
;; inside (quote ...) changes program meaning. The nested-call-chain unwinder
;; (phase-3) is not ported: it only changed emission shape, never values.

;; vector form of auto-walked forms[k..n)
(defn- -auto-walk-range [form k n parallel?]
  (-make-vector
    (loop [j k acc (-acc0)]
      (if (< j n)
        (recur (+ j 1) (-acc-push acc (auto-walk-form (-fnth form j) parallel?)))
        acc))))

;; the defn docstring/attr-map skip: index of the args-or-body position
(defn- -auto-defn-skip [form i n]
  (loop [k i]
    (if (and (< k n)
             (or (analyzer-string? (-fnth form k))
                 (form-map? (-fnth form k))))
      (recur (+ k 1))
      k)))

;; bindings vector with walked values: [s walked-v ...]
(defn- -auto-walk-bindings [bindings parallel?]
  (let [bn (vs.form-runtime/formCount bindings)]
    (-make-vector
      (loop [k 0 acc (-acc0)]
        (if (< k bn)
          (recur (+ k 2)
                 (-acc-push (-acc-push acc (-fnth bindings k))
                            (if (< (+ k 1) bn)
                              (auto-walk-form (-fnth bindings (+ k 1)) parallel?)
                              nil)))
          acc)))))

(defn auto-walk-form [form parallel?]
  (if (or (not (-js-obj? form))
          (-val-eq (vs.form-runtime/formCount form) 0))
    form
    (if (vs.form-runtime/isVector form)
      (-re-tag form (-auto-walk-range form 0 (vs.form-runtime/formCount form) parallel?))
      (if (vs.form-runtime/isList form)
        (auto-walk-list form parallel?)
        form))))

(defn auto-walk-list [form parallel?]
  (let [n (vs.form-runtime/formCount form)
        head (-fnth form 0)
        head-name (if (reader-symbol? head) (reader-symbol-name head) nil)]
    ;; a quoted form, and a `(no-fuse …)` one — the escape valve (docs/test-plans/reader-analyzer-test-plan.md T1.2;
    ;; `expand-no-fuse` is the identity) — are not entered: nothing under them is rewritten (L11 C3)
    (if (or (-val-eq head-name "quote") (-val-eq head-name "no-fuse") (-val-eq head-name "syntax-quote")
            (-val-eq head-name "pipeline-explain"))
      form
      (if (-val-eq head-name "->>")
        (if (< n 2)
          form
          (-make-list (-acc-into (-acc2 (-sym "auto>>") (auto-walk-form (-fnth form 1) parallel?))
                                 (-auto-walk-range form 2 n parallel?))))
        (if (-val-eq head-name "->")
          (if (< n 2)
            form
            (-make-list (-acc-into (-acc2 (-sym "auto>") (auto-walk-form (-fnth form 1) parallel?))
                                   (-auto-walk-range form 2 n parallel?))))
          (if (or (-val-eq head-name "defn") (-val-eq head-name "defn-"))
            (auto-walk-defn form parallel?)
            (if (-val-eq head-name "def")
              (auto-walk-def form parallel?)
              (if (or (-val-eq head-name "fn") (-val-eq head-name "fn*"))
                (auto-walk-fn form parallel?)
                (if (or (-val-eq head-name "let") (-val-eq head-name "loop")
                        (-val-eq head-name "binding"))
                  (auto-walk-let form parallel?)
                  (if (-val-eq head-name "dotimes")
                    (auto-walk-dotimes form parallel?)
                    (if (-val-eq head-name "for")
                      (auto-walk-for form parallel?)
                      (if (-val-eq head-name "doseq")
                        (auto-walk-doseq form parallel?)
                        ;; default: rebuild with walked elements
                        (-make-list (-acc-into (-acc1 head)
                                               (-auto-walk-range form 1 n parallel?)))))))))))))))

;; ->> under the walk: the macro CALL (auto>> x forms…) — not the expansion,
;; so that `auto-explain` and `macroexpand-1` see the walk's decision
;; (L11 C3; the call expands through `expand-by-name` exactly as a user's
;; own `(auto>> …)` does). U2.2 HOOK: the call is always the sequential
;; shape — the parallel sibling this position used to select is deleted
;; with auto-par>> itself.

(defn- auto-walk-defn [form parallel?]
  (let [n (vs.form-runtime/formCount form)]
    (if (< n 2)
      form
      (let [i (-auto-defn-skip form 2 n)
            pre (loop [k 2 acc (-acc-push (-acc1 (-fnth form 0)) (-fnth form 1))]
                  (if (< k i)
                    (recur (+ k 1) (-acc-push acc (-fnth form k)))
                    acc))]
        (if (and (< i n) (vs.form-runtime/isVector (-fnth form i)))
          ;; single arity: args unwalked, body walked
          (-make-list (-acc-into (-acc-push pre (-fnth form i))
                                 (-auto-walk-range form (+ i 1) n parallel?)))
          ;; multi-arity or other: walk the rest wholesale
          (-make-list (-acc-into pre (-auto-walk-range form i n parallel?))))))))

(defn- auto-walk-def [form parallel?]
  (let [n (vs.form-runtime/formCount form)]
    (if (and (-val-eq n 4) (analyzer-string? (-fnth form 2)))
      ;; (def name "doc" val): docstring unwalked
      (-make-list (-acc-push (-acc-push (-acc-push (-acc1 (-fnth form 0))
                                                  (-fnth form 1))
                                       (-fnth form 2))
                            (auto-walk-form (-fnth form 3) parallel?)))
      (if (< 2 n)
        (-make-list (-acc-push (-acc-push (-acc1 (-fnth form 0)) (-fnth form 1))
                               (auto-walk-form (-fnth form 2) parallel?)))
        form))))

(defn- auto-walk-fn [form parallel?]
  (let [n (vs.form-runtime/formCount form)]
    (if (< n 2)
      form
      (let [i (if (reader-symbol? (-fnth form 1)) 2 1)]
        (if (and (< i n) (vs.form-runtime/isVector (-fnth form i)))
          ;; (fn name? [args] body...): args unwalked, body walked
          (-make-list (-acc-into (loop [k 0 acc (-acc0)]
                                          (if (< k (+ i 1))
                                            (recur (+ k 1) (-acc-push acc (-fnth form k)))
                                            acc))
                                 (-auto-walk-range form (+ i 1) n parallel?)))
          ;; multi-arity: walk each leg wholesale
          (-make-list (-acc-into (-acc1 (-fnth form 0))
                                 (-auto-walk-range form 1 n parallel?))))))))

(defn- auto-walk-let [form parallel?]
  (let [n (vs.form-runtime/formCount form)]
    (if (and (< 1 n) (vs.form-runtime/isVector (-fnth form 1)))
      (-make-list (-acc-into (-acc-push (-acc1 (-fnth form 0))
                                        (-auto-walk-bindings (-fnth form 1) parallel?))
                             (-auto-walk-range form 2 n parallel?)))
      (-make-list (-acc-into (-acc1 (-fnth form 0))
                             (-auto-walk-range form 1 n parallel?))))))

(defn- auto-walk-dotimes [form parallel?]
  ;; dotimes stays a native loop (VSv1: the pmap rewrite only paid with real
  ;; worker threads); body walked for inner fusion, sequentially
  (let [n (vs.form-runtime/formCount form)]
    (if (and (< 1 n) (vs.form-runtime/isVector (-fnth form 1))
             (-val-eq (vs.form-runtime/formCount (-fnth form 1)) 2))
      (let [bindings (-fnth form 1)
            new-bindings (-make-vector (-acc2 (-fnth bindings 0)
                                              (auto-walk-form (-fnth bindings 1) parallel?)))]
        (-make-list (-acc-into (-acc-push (-acc1 (-fnth form 0)) new-bindings)
                               (-auto-walk-range form 2 n false))))
      (auto-walk-let form parallel?))))

(defn- auto-walk-for [form parallel?]
  ;; VSv1 rewrote a simple (for [x coll] body…) to (mapv (fn [x] body) coll) — an EAGER `mapv` where Clojure's `for` is
  ;; lazy: `(take 3 (for [x (range)] x))` never returns, a side effect in the body fires at once, `(first (for …))` walks the
  ;; whole collection. With the walk on by default for every program (analyzer.vs, L11 C3) that rewrite would change the
  ;; meaning of programs that never asked for it, so `for` keeps its shape — its binding values and body are walked, as a
  ;; let's (auto-walk-let). The rewrite and the ruling that would restore it are L06's (docs/port-gap-closure/lanes/
  ;; L06-auto-parallel.md; handed off in L11 §6).
  (auto-walk-let form parallel?))

(defn- auto-walk-doseq [form parallel?]
  ;; doseq keeps its shape (side effects); binding values and body walked
  (auto-walk-let form parallel?))

;; (auto-walk & body) -- walk each body form; one form answers itself
(defn expand-auto-walk [body]
  (let [n (vs.form-runtime/formCount body)]
    (if (-val-eq n 0)
      nil
      (if (-val-eq n 1)
        (auto-walk-form (-fnth body 0) true)
        (-make-list (-acc-into (-acc1 (-sym "do"))
                               (-auto-walk-range body 0 n true)))))))

;; (auto-defn name docstring? [args] & body) -- like defn, body auto-walked
;; (VSv1 dropped the docstring in the docstring case; mirrored here)
(defn expand-auto-defn [name rest]
  (let [n (vs.form-runtime/formCount rest)]
    (if (and (< 0 n) (vs.form-runtime/isVector (-fnth rest 0)))
      (-make-list (-acc-into (-acc-push (-acc2 (-sym "defn") name) (-fnth rest 0))
                             (-auto-walk-range rest 1 n true)))
      (if (and (< 1 n)
               (analyzer-string? (-fnth rest 0))
               (vs.form-runtime/isVector (-fnth rest 1)))
        (-make-list (-acc-into (-acc-push (-acc2 (-sym "defn") name) (-fnth rest 1))
                               (-auto-walk-range rest 2 n true)))
        ;; no args vector found: fall through to plain defn
        (-make-list (-acc-into (-acc-push (-acc1 (-sym "defn")) name) rest))))))

;; (auto-ns & body) -- whole-namespace rewrite: walk each top-level form
(defn expand-auto-ns [body]
  (let [n (vs.form-runtime/formCount body)]
    (if (-val-eq n 0)
      nil
      (if (-val-eq n 1)
        (auto-walk-form (-fnth body 0) true)
        (-make-list (-acc-into (-acc1 (-sym "do"))
                               (-auto-walk-range body 0 n true)))))))

;; ══ F1 — THE FUSED FOLD: the emitter (c-speed Unit 1; vs/bench/runs-2026-11-05/cspeed/PLAN.md §2.C F1, §3 Unit 1) ══
;; The trigger, the symbol check and the purity gate are the analyzer's (analyzer.vs THE FUSED FOLD, beside THE
;; WHOLE-PROGRAM HOOK). It finds a site — (reduce F INIT CHAIN), CHAIN nested map / filter / remove / keep of
;; clojure.core over one collection X, or (transduce XF F INIT X), XF one of those transducers or a comp of them — and
;; hands this a SPEC, a vector form [mode F INIT kinds fns X direct k helper]:
;;   mode    "reduce" | "transduce";
;;   kinds   the steps' names, fns their fn forms, both in the order an element meets them (a reduce chain's innermost
;;           step first, a comp's first transducer first);
;;   direct  a boolean per fn, F first then the steps: a symbol no local binds, so a call of it is a call of its var by
;;           name — the call THE INLINER inlines (program_runtime.vs il_root: direct calls in a def root);
;;   k       the site's number, which names its temps (<name>__f<k>, <name>__f<k>_<j>);
;;   helper  arm 1's defn name, a symbol, or false for no arm 1.
;; It answers [site helper-defn], helper-defn false when there is none. The site:
;;   (let [<the temps, in Clojure's order of evaluation>]
;;     (let [lp (vs.core/prog-h-line-parts s)] (if lp (<helper> lp init <every fn but a direct symbol>)   ;; ARM 1, a line chunk or a LineRange (with a helper)
;;       (if (vs.core/rt-indexed? s)
;;         (let [n (count s)] (loop [i 0 acc init] (if (< i n) (let [x (nth s i)] BODY) acc)))      ;; ARM 2, a vector
;;         (let [rp (vs.core/rt-range-parts s)]                                    ;; the ARM 4 door: a range [start step count], or false
;;           (if rp (let [lo (nth rp 0) st (nth rp 1) en (+ lo (* (nth rp 2) st))]
;;                    (loop [i lo acc init] (if (if (< 0 st) (< i en) (> i en)) BODY[(+ i st)] acc)))   ;; ARM 4, a range by arithmetic
;;             (loop [c (seq s) acc init] (if c (let [x (first c)] BODY) acc))))))                     ;; ARM 3, the seq walk
;; ORDER. reduce evaluates F, INIT, then (map g (filter p X)): g, p, X; transduce evaluates XF (its fns, in order), F,
;; INIT, X. A symbol and a fn literal evaluate to nothing observable, so only INIT, X and a fn written as any other
;; expression are bound, each once, in that order.
;; BODY: the element through each step, then F. map (let [y (g x)] …) · filter (if (p x) … (recur nxt acc)) · remove its
;; inverse · keep (let [y (g x)] (if (nil? y) (recur nxt acc) …)) · last (let [a (F acc v)] (if (reduced? a) (unreduced a)
;; (recur nxt a))): a reduced value leaves the loop with its value, as reduce answers it. transduce then applies F's
;; completion arity to the loop's answer, (F r), as Clojure's transduce does. Every path of BODY ends in a recur or the
;; loop's exit, so each recur is in tail position.
;; BETA. A fn literal of one fixed arity — unnamed, no `&`, no pre/post map, no `recur` anywhere in it — is written into
;; arms 2, 3 and 4 as (let [params args] body…). Arm 1's defn sits at the top level, where the site's locals are not, so every
;; fn but a direct symbol reaches it as an argument and is called as a value there.
;; ARM 1 (<helper> [lr acc0 fp…]) is its own top-level defn (PLAN C-2.0: a user `=` in arms 2 and 3 does not veto the
;; unboxed frame of arm 1's loop, and THE INLINER inlines into a defn's root only). It walks a LineRange's lines (core.vs
;; THE LINE RANGE, [leaf lo hi lim], no address stored): the fields read by vs.core/rt-field against the type's layout
;; (-leg-layout of "vs.core/LineRange" leaf:ref lo:int32 hi:int32 lim:int32 — the read a field binding compiles to,
;; core.vs's lid and aks), lo and the bounds read once before the loop, the leaf's byte base computed once at loop entry,
;; (long (+ (vs.core/rt-addr leaf) 24)) (a STRING_LEAF's bytes at +24, string.vs:10-17; core.vs line-range-leaf? admitted
;; the leaf and its length is below 2^31), each line's end found by a byte scan, and the line made by vs.core/bw-view
;; (THE WINDOW's materialization; F4, Unit 2, removes it where it does not escape). The line rule is core.vs
;; line-range-eol / line-range-line's: the line [p, le) ends at the first \n at or past p before hi, else at hi, and a \r
;; before that \n is not in it; the next line starts at le + 1.
(defn- -f1-t [base k] (-sym (str base "__f" k)))
(defn- -f1-tj [base k j] (-sym (str base "__f" k "_" j)))
;; does the symbol `recur` appear anywhere in f
(defn- -f1-has-recur? [f]
  (if (reader-symbol? f)
    (if (nil? (reader-symbol-ns f)) (-val-eq (reader-symbol-name f) "recur") false)
    (if (-coll-form? f)
      (let [n (vs.form-runtime/formCount f)]
        (loop [i 0] (if (< i n) (if (-f1-has-recur? (-fnth f i)) true (recur (+ i 1))) false)))
      false)))
;; does the params vector ps hold `&`
(defn- -f1-amp? [ps]
  (let [n (vs.form-runtime/formCount ps)]
    (loop [i 0]
      (if (< i n)
        (if (and (reader-symbol? (-fnth ps i)) (-val-eq (reader-symbol-name (-fnth ps i)) "&")) true (recur (+ i 1)))
        false))))
;; the params of the fn literal f when it can be beta-reduced at `arity` arguments (BETA above), else nil
(defn- -f1-beta [f arity]
  (if (and (vs.form-runtime/isList f) (> (vs.form-runtime/formCount f) 2) (reader-symbol? (-fnth f 0))
           (nil? (reader-symbol-ns (-fnth f 0)))
           (or (-val-eq (reader-symbol-name (-fnth f 0)) "fn") (-val-eq (reader-symbol-name (-fnth f 0)) "fn*"))
           (vs.form-runtime/isVector (-fnth f 1)))
    (let [ps (-fnth f 1)]
      (if (and (-val-eq (vs.form-runtime/formCount ps) arity)
               (not (-f1-amp? ps))
               (not (and (> (vs.form-runtime/formCount f) 3) (form-map? (-fnth f 2))))
               (not (-f1-has-recur? f)))
        ps
        nil))
    nil))
;; -f1-beta as a question the analyzer asks (analyzer.vs pl-laws: a pipeline's description lists :law/beta exactly where
;; this emitter inlines a fn literal)
(defn f1-beta? [g arity] (not (nil? (-f1-beta g arity))))
;; [p0 a0 p1 a1 …]
(defn- -f1-pairs [ps args]
  (let [n (vs.form-runtime/formCount ps)]
    (-make-vector (loop [i 0 acc (-acc0)]
                    (if (< i n) (recur (+ i 1) (-acc-push (-acc-push acc (-fnth ps i)) (-fnth args i))) acc)))))
;; the fn form g applied to args (a vector form): (let [params args] body…) when beta? and g is a beta-reducible literal,
;; else the call (g args…)
(defn- -f1-apply [g beta? args]
  (let [ps (if beta? (-f1-beta g (vs.form-runtime/formCount args)) nil)]
    (if (nil? ps)
      (-make-list (-acc-into (-acc1 g) args))
      (-make-list (-acc-onto (-acc2 (-sym "let") (-f1-pairs ps args)) g 2)))))

;; ── THE REDUCED TAG (type-system unit 5, step 6; docs/type-system/U5-fused-pipelines.md §2.7) ──
;; A reducing fn literal F that BETA inlines, written so the loop needs no reduced? test where it can see the answer:
;; each TAIL position of F's body (walked through if, if-not, when, when-not, cond, let and do) is rewritten by what it
;; holds —
;;   (reduced e)             the loop's exit with e: no RDCD frame is built
;;   a value that is never a reduced one (a literal, or a call of one of core's numeric, comparing or constructing fns
;;   that no binding of F shadows)        the loop's recur with it: nothing is tested
;;   any other value         the frame test of today at that position alone ((reduced? a) → (unreduced a), else recur):
;;                           a callee, a local or an element may hold a reduced value, and Clojure's reduce stops on it
;; A reduced anywhere but a tail (reduced e) — a test, a binding's init, an argument, inside any other form — leaves F
;; as it was: one frame test after the call. The analyzer asks the same question (analyzer.vs pl-exit) before it hands
;; this emitter "tag" as the spec's exit, and says so in the site's description (:exit :tag, :law/reduced-tag).
;; Never run: written for the probe pair (the spec's §3).
(defn- -f1-head-named? [f nm]
  (if (and (vs.form-runtime/isList f) (> (vs.form-runtime/formCount f) 0) (reader-symbol? (-fnth f 0)))
    (let [h (-fnth f 0) hs (reader-symbol-ns h)]
      (and (-val-eq (reader-symbol-name h) nm) (or (nil? hs) (-val-eq hs "clojure.core"))))
    false))
;; does f name reduced anywhere, bare or as clojure.core/reduced
(defn- -f1-reduced-in? [f]
  (cond
    (reader-symbol? f)
      (and (-val-eq (reader-symbol-name f) "reduced")
           (let [hs (reader-symbol-ns f)] (or (nil? hs) (-val-eq hs "clojure.core"))))
    (-coll-form? f)
      (let [n (vs.form-runtime/formCount f)]
        (loop [i 0] (if (< i n) (if (-f1-reduced-in? (-fnth f i)) true (recur (+ i 1))) false)))
    :else false))
;; core's fns whose answer is a number, a boolean, a fresh collection or a string: never a reduced value
(defn- -f1-plain-head? [hn]
  (or (-val-eq hn "+") (-val-eq hn "-") (-val-eq hn "*") (-val-eq hn "inc") (-val-eq hn "dec") (-val-eq hn "max")
     (-val-eq hn "min") (-val-eq hn "quot") (-val-eq hn "rem") (-val-eq hn "mod") (-val-eq hn "abs")
     (-val-eq hn "bit-and") (-val-eq hn "bit-or") (-val-eq hn "bit-xor") (-val-eq hn "bit-not")
     (-val-eq hn "bit-shift-left") (-val-eq hn "bit-shift-right") (-val-eq hn "unchecked-add")
     (-val-eq hn "unchecked-subtract") (-val-eq hn "unchecked-multiply") (-val-eq hn "unchecked-inc")
     (-val-eq hn "unchecked-dec") (-val-eq hn "=") (-val-eq hn "not=") (-val-eq hn "<") (-val-eq hn ">")
     (-val-eq hn "<=") (-val-eq hn ">=") (-val-eq hn "==") (-val-eq hn "not") (-val-eq hn "zero?") (-val-eq hn "pos?")
     (-val-eq hn "neg?") (-val-eq hn "even?") (-val-eq hn "odd?") (-val-eq hn "nil?") (-val-eq hn "some?")
     (-val-eq hn "true?") (-val-eq hn "false?") (-val-eq hn "conj") (-val-eq hn "conj!") (-val-eq hn "assoc")
     (-val-eq hn "assoc!") (-val-eq hn "dissoc") (-val-eq hn "dissoc!") (-val-eq hn "disj") (-val-eq hn "disj!")
     (-val-eq hn "update") (-val-eq hn "merge") (-val-eq hn "str") (-val-eq hn "vector") (-val-eq hn "list")
     (-val-eq hn "hash-map") (-val-eq hn "hash-set") (-val-eq hn "count")))
;; is the name nm in the vector form v
(defn- -f1-in? [v nm]
  (let [n (vs.form-runtime/formCount v)] (loop [i 0] (if (< i n) (if (-val-eq (-fnth v i) nm) true (recur (+ i 1))) false))))
;; is the tail value t never a reduced value, with bound the names F's params and its lets bind on the way to t (a
;; local named like a core fn is a callee that may answer reduced)
(defn- -f1-plain-val? [t bound]
  (cond
    (nil? t) true
    (number? t) true
    (reader-keyword? t) true
    (vs.form-runtime/isVector t) true
    (form-map? t) true
    (and (vs.form-runtime/isList t) (> (vs.form-runtime/formCount t) 0) (reader-symbol? (-fnth t 0)))
      (let [h (-fnth t 0) hs (reader-symbol-ns h) hn (reader-symbol-name h)]
        (and (or (nil? hs) (-val-eq hs "clojure.core"))
             (-f1-plain-head? hn)
             (not (-f1-in? bound "&destructure"))
             (not (and (nil? hs) (-f1-in? bound hn)))))
    :else false))
;; the names a binding vector binds (its even positions' symbols). A destructuring form binds names this does not
;; read, any of which may shadow a core fn, so it adds "&destructure": -f1-plain-val? then calls no call plain
(defn- -f1-bound+ [bound bv]
  (let [n (vs.form-runtime/formCount bv)]
    (loop [i 0 b bound]
      (if (< i n)
        (let [x (-fnth bv i)]
          (recur (+ i 2) (-make-vector (-acc-push (-acc-into (-acc0) b) (if (reader-symbol? x) (reader-symbol-name x) "&destructure")))))
        b))))
(declare -f1-tag-tail)
;; the forms of f from index `from`: all but the last free of reduced, the last a tail -> one form, or nil
(defn- -f1-tag-seq [f from bound rc rv]
  (let [n (vs.form-runtime/formCount f)]
    (if (< from n)
      (if (loop [i from] (if (< i (- n 1)) (if (-f1-reduced-in? (-fnth f i)) false (recur (+ i 1))) true))
        (let [t (-f1-tag-tail (-fnth f (- n 1)) bound rc rv)]
          (if (nil? t)
            nil
            (if (= from (- n 1))
              t
              (-make-list (-acc-push (loop [i from a (-acc1 (-sym "do"))] (if (< i (- n 1)) (recur (+ i 1) (-acc-push a (-fnth f i))) a)) t)))))
        nil)
      (rc nil))))
;; cond's pairs from index i as nested ifs; no :else clause falls to the loop's recur with nil (cond's own nil)
(defn- -f1-tag-cond [f i bound rc rv]
  (let [n (vs.form-runtime/formCount f)]
    (if (< (+ i 1) n)
      (let [c (-fnth f i)]
        (if (-f1-reduced-in? c)
          nil
          (let [e (-f1-tag-tail (-fnth f (+ i 1)) bound rc rv)]
            (if (nil? e)
              nil
              (if (reader-keyword? c)
                e
                (let [r (-f1-tag-cond f (+ i 2) bound rc rv)] (if (nil? r) nil (-list4 (-sym "if") c e r))))))))
      (if (< i n) nil (rc nil)))))
(defn- -f1-tag-tail [f bound rc rv]
  (let [n (if (vs.form-runtime/isList f) (vs.form-runtime/formCount f) 0)]
    (cond
      (and (-f1-head-named? f "reduced") (= n 2))
        (if (-f1-reduced-in? (-fnth f 1)) nil (-fnth f 1))
      (not (-f1-reduced-in? f))
        (if (-f1-plain-val? f bound) (rc f) (rv f))
      (or (-f1-head-named? f "if") (-f1-head-named? f "if-not"))
        (if (and (or (= n 3) (= n 4)) (not (-f1-reduced-in? (-fnth f 1))))
          (let [a (-f1-tag-tail (-fnth f 2) bound rc rv)
                b (if (= n 4) (-f1-tag-tail (-fnth f 3) bound rc rv) (rc nil))]
            (if (or (nil? a) (nil? b))
              nil
              (if (-f1-head-named? f "if") (-list4 (-sym "if") (-fnth f 1) a b) (-list4 (-sym "if") (-fnth f 1) b a))))
          nil)
      (or (-f1-head-named? f "when") (-f1-head-named? f "when-not"))
        (if (and (> n 2) (not (-f1-reduced-in? (-fnth f 1))))
          (let [d (-f1-tag-seq f 2 bound rc rv)]
            (if (nil? d)
              nil
              (if (-f1-head-named? f "when") (-list4 (-sym "if") (-fnth f 1) d (rc nil)) (-list4 (-sym "if") (-fnth f 1) (rc nil) d))))
          nil)
      (-f1-head-named? f "do") (-f1-tag-seq f 1 bound rc rv)
      (-f1-head-named? f "let")
        (if (and (> n 2) (vs.form-runtime/isVector (-fnth f 1)) (not (-f1-reduced-in? (-fnth f 1))))
          (let [d (-f1-tag-seq f 2 (-f1-bound+ bound (-fnth f 1)) rc rv)]
            (if (nil? d) nil (-list3 (-sym "let") (-fnth f 1) d)))
          nil)
      (-f1-head-named? f "cond") (if (loop [m (- n 1)] (if (< m 2) (-val-eq m 0) (recur (- m 2)))) (-f1-tag-cond f 1 bound rc rv) nil)
      :else nil)))
;; F applied to acc and v as one let whose tails are rewritten (above), or nil when F is not such a literal.
;; rc: a value -> the loop's recur with it; rv: a value -> today's frame test at that position
(defn- -f1-tag-step [g acc v rc rv]
  (let [ps (-f1-beta g 2)]
    (if (nil? ps)
      nil
      (let [t (-f1-tag-seq g 2 (-f1-bound+ (-make-vector (-acc0)) (-f1-pairs ps (-vec2 acc v))) rc rv)]
        (if (nil? t) nil (-list3 (-sym "let") (-f1-pairs ps (-vec2 acc v)) t))))))
;; the analyzer's question (pl-exit): can F be written as the tag
(defn f1-tag? [g]
  (not (nil? (-f1-tag-step g (-sym "a") (-sym "x") (fn [t] (-vec1 t)) (fn [t] (-vec1 t))))))

;; ── THE MAP READ IN PLACE (type-system unit 5, step 5a; docs/type-system/U5-fused-pipelines.md §2.10) ──
;; A site the analyzer marks (the spec's [14], analyzer.vs pl-kv?: every fn that reads the element while it is still a
;; map's entry is core's key / val / first / second, or a fn literal whose entry parameter unit 3's param-use answers
;; :borrowed-read) gets one more arm at the head of its door chain: for a plain hash map (vs.core/prog-h-kv-map?) the
;; kernel's cursor walks it, (vs.core/rt-map-reduce-kv (fn [acc k v] BODY) INIT s 0) — mode 0, reduce-kv's, which
;; mints no MapEntry (program_runtime.vs rt_map_reduce_kv) — and BODY reads the entry from k and v:
;;   key / first → k · val / second → v · (fn [[a b]] …) → (let [a k b v] …) · (fn [e] …) whose every use of e is
;;   (key e) (val e) (first e) (second e) (nth e 0) (nth e 1) → those reads replaced by k and v, nothing else changed
;; filter / remove / take-while stages pass the entry on; the first map or keep stage makes the element a value, and
;; the stages after it are -f1-body's, written as a step: a skip answers acc, a stop (reduced acc), F's answer the new
;; acc (the kernel's walk ends on a reduced one, unwrapping it). A fn the arm cannot read this way (a binding form that
;; mentions e, e passed on whole, a map or set literal holding e) gives no arm: the door chain as before. No counted
;; step, no mapcat, no two-arity reduce reach here (the analyzer's test). Never run: written for the probe pair.
(defn- -f1-sym-is? [x e] (and (reader-symbol? x) (nil? (reader-symbol-ns x)) (-val-eq (reader-symbol-name x) e)))
(defn- -f1-plain-sym? [x] (and (reader-symbol? x) (nil? (reader-symbol-ns x)) (not (-val-eq (reader-symbol-name x) "&"))))
;; does f name the symbol e anywhere
(defn- -f1-mentions-sym? [f e]
  (cond
    (reader-symbol? f) (-f1-sym-is? f e)
    (-coll-form? f)
      (let [n (vs.form-runtime/formCount f)]
        (loop [i 0] (if (< i n) (if (-f1-mentions-sym? (-fnth f i) e) true (recur (+ i 1))) false)))
    :else false))
;; f a read of the entry e this arm answers from k and v: "k", "v", or nil
(defn- -f1-kv-read [f e]
  (if (and (vs.form-runtime/isList f) (> (vs.form-runtime/formCount f) 1) (reader-symbol? (-fnth f 0)))
    (let [n (vs.form-runtime/formCount f) h (-fnth f 0) hs (reader-symbol-ns h) hn (reader-symbol-name h)]
      (if (and (or (nil? hs) (-val-eq hs "clojure.core")) (-f1-sym-is? (-fnth f 1) e))
        (cond
          (and (= n 2) (or (-val-eq hn "key") (-val-eq hn "first"))) "k"
          (and (= n 2) (or (-val-eq hn "val") (-val-eq hn "second"))) "v"
          (and (= n 3) (-val-eq hn "nth") (= (-fnth f 2) 0)) "k"
          (and (= n 3) (-val-eq hn "nth") (= (-fnth f 2) 1)) "v"
          :else nil)
        nil))
    nil))
;; the heads whose forms bind names: e under one is not rewritten (a form of these that mentions e refuses the arm)
(defn- -f1-binder-head? [h]
  (and (reader-symbol? h) (nil? (reader-symbol-ns h))
       (let [hn (reader-symbol-name h)]
         (or (-val-eq hn "fn") (-val-eq hn "fn*") (-val-eq hn "let") (-val-eq hn "loop") (-val-eq hn "letfn")
             (-val-eq hn "binding") (-val-eq hn "for") (-val-eq hn "doseq") (-val-eq hn "dotimes") (-val-eq hn "if-let")
             (-val-eq hn "when-let") (-val-eq hn "if-some") (-val-eq hn "when-some") (-val-eq hn "quote")))))
;; is every use of e in f a read -f1-kv-read answers
(defn- -f1-kv-ok? [f e]
  (cond
    (reader-symbol? f) (not (-f1-sym-is? f e))
    (vs.form-runtime/isList f)
      (if (nil? (-f1-kv-read f e))
        (let [n (vs.form-runtime/formCount f)]
          (if (and (> n 0) (-f1-binder-head? (-fnth f 0)))
            (not (-f1-mentions-sym? f e))
            (loop [i 0] (if (< i n) (if (-f1-kv-ok? (-fnth f i) e) (recur (+ i 1)) false) true))))
        true)
    (vs.form-runtime/isVector f)
      (let [n (vs.form-runtime/formCount f)]
        (loop [i 0] (if (< i n) (if (-f1-kv-ok? (-fnth f i) e) (recur (+ i 1)) false) true)))
    (-coll-form? f) (not (-f1-mentions-sym? f e))
    :else true))
;; f with each read of e replaced by K or V (f passed -f1-kv-ok?)
(defn- -f1-kv-sub [f e K V]
  (cond
    (not (-f1-mentions-sym? f e)) f
    (vs.form-runtime/isList f)
      (let [r (-f1-kv-read f e)]
        (cond
          (-val-eq r "k") K
          (-val-eq r "v") V
          :else (let [n (vs.form-runtime/formCount f)]
                  (-make-list (loop [i 0 a (-acc0)] (if (< i n) (recur (+ i 1) (-acc-push a (-f1-kv-sub (-fnth f i) e K V))) a))))))
    (vs.form-runtime/isVector f)
      (let [n (vs.form-runtime/formCount f)]
        (-make-vector (loop [i 0 a (-acc0)] (if (< i n) (recur (+ i 1) (-acc-push a (-f1-kv-sub (-fnth f i) e K V))) a))))
    :else f))
;; does a binding target of pre (a vector form [target init …]), or p, name one of the reads' heads: under it (key e)
;; is no read of the entry — (fn [val e] (val e)) calls its accumulator
(defn- -f1-kv-shadows? [pre p]
  (let [n (vs.form-runtime/formCount pre)
        hit (fn [b] (or (-f1-mentions-sym? b "key") (-f1-mentions-sym? b "val") (-f1-mentions-sym? b "first")
                        (-f1-mentions-sym? b "second") (-f1-mentions-sym? b "nth")))]
    (if (hit p) true (loop [i 0] (if (< i n) (if (hit (-fnth pre i)) true (recur (+ i 2))) false)))))
;; the fn literal g's body (its forms from index 2) with its entry parameter p read from K and V, behind the bindings
;; pre (a vector form): (let [pre… a K b V] body…) for p = [a b], (let [pre…] body'…) for p a symbol, else nil
(defn- -f1-kv-call [g p K V pre]
  (let [n (vs.form-runtime/formCount g)]
    (cond
      (and (vs.form-runtime/isVector p) (= (vs.form-runtime/formCount p) 2) (-f1-plain-sym? (-fnth p 0)) (-f1-plain-sym? (-fnth p 1)))
        (-make-list (-acc-onto (-acc2 (-sym "let")
                                      (-make-vector (-acc-push (-acc-push (-acc-push (-acc-push (-acc-into (-acc0) pre) (-fnth p 0)) K) (-fnth p 1)) V)))
                               g 2))
      (and (-f1-plain-sym? p)
           (not (-f1-kv-shadows? pre p))
           (loop [i 2] (if (< i n) (if (-f1-kv-ok? (-fnth g i) (reader-symbol-name p)) (recur (+ i 1)) false) true)))
        (-make-list (loop [i 2 a (-acc2 (-sym "let") pre)]
                      (if (< i n) (recur (+ i 1) (-acc-push a (-f1-kv-sub (-fnth g i) (reader-symbol-name p) K V))) a)))
      :else nil)))
;; a stage fn g applied to the entry (K, V), or nil
(defn- -f1-kv-apply [g K V]
  (if (reader-symbol? g)
    (let [hs (reader-symbol-ns g) hn (reader-symbol-name g)]
      (if (or (nil? hs) (-val-eq hs "clojure.core"))
        (cond (or (-val-eq hn "key") (-val-eq hn "first")) K
              (or (-val-eq hn "val") (-val-eq hn "second")) V
              :else nil)
        nil))
    (let [ps (-f1-beta g 1)]
      (if (nil? ps) nil (-f1-kv-call g (-fnth ps 0) K V (-vec0))))))
;; the callback's body for the stages from j; the element is the entry (kk, kv) while entry? holds, else y. kc, the
;; arm's fixed parts: [kinds allf callees betas ka kk kv k]
(defn- -f1-kv-body [kc j entry? y]
  (let [kinds (-fnth kc 0) allf (-fnth kc 1) callees (-fnth kc 2) betas (-fnth kc 3)
        ka (-fnth kc 4) kk (-fnth kc 5) kv (-fnth kc 6) k (-fnth kc 7)]
    (if (< j (vs.form-runtime/formCount kinds))
      (let [kind (-fnth kinds j)
            app (if entry?
                  (-f1-kv-apply (-fnth allf (+ j 1)) kk kv)
                  (-f1-apply (-fnth callees (+ j 1)) (-fnth betas (+ j 1)) (-vec1 y)))
            yj (-f1-tj "ky" k j)
            on (fn [e? y2] (-f1-kv-body kc (+ j 1) e? y2))]
        (if (nil? app)
          nil
          (cond
            (-val-eq kind "map")
              (let [r (on false yj)] (if (nil? r) nil (-list3 (-sym "let") (-vec2 yj app) r)))
            (-val-eq kind "keep")
              (let [r (on false yj)]
                (if (nil? r) nil (-list3 (-sym "let") (-vec2 yj app) (-list4 (-sym "if") (-list2 (-core-sym "nil?") yj) ka r))))
            (-val-eq kind "filter") (let [r (on entry? y)] (if (nil? r) nil (-list4 (-sym "if") app r ka)))
            (-val-eq kind "remove") (let [r (on entry? y)] (if (nil? r) nil (-list4 (-sym "if") app ka r)))
            (-val-eq kind "take-while")
              (let [r (on entry? y)] (if (nil? r) nil (-list4 (-sym "if") app r (-list2 (-core-sym "reduced") ka))))
            :else nil)))
      (if entry?
        (let [ps (-f1-beta (-fnth allf 0) 2)]
          (if (nil? ps) nil (-f1-kv-call (-fnth allf 0) (-fnth ps 1) kk kv (-vec2 (-fnth ps 0) ka))))
        ;; F's beta flag as -f1-body reads it: the owned sink's push or conj!, the tag's F inlined (its (reduced e) is
        ;; the walk's own stop, which unwraps it), else F as the site has it
        (let [f0 (-fnth callees 0) b0 (-fnth betas 0)]
          (cond
            (-val-eq b0 "push") (-list3 (vs.reader-host/sym "rt-accpush" "vs.core") ka y)
            (-val-eq b0 "sink") (-f1-apply f0 false (-vec2 ka y))
            (-val-eq b0 "tag") (-f1-apply f0 true (-vec2 ka y))
            :else (-f1-apply f0 b0 (-vec2 ka y))))))))
;; the arm: (vs.core/rt-map-reduce-kv (fn [ka kk kv] BODY) INIT s 0), or nil
(defn- -f1-kv-arm [kinds allf callees betas k init-t s-t]
  (let [ka (-f1-t "kacc" k) kk (-f1-t "kk" k) kv (-f1-t "kv" k)
        kc (-make-vector (-acc-push (-acc-push (-acc-push (-acc-push (-acc-push (-acc-push (-acc-push (-acc1 kinds) allf)
                                                                                             callees) betas) ka) kk) kv) k))
        body (-f1-kv-body kc 0 true nil)]
    (if (nil? body)
      nil
      (-make-list (-acc-push (-acc-push (-acc-push (-acc-push (-acc1 (vs.reader-host/sym "rt-map-reduce-kv" "vs.core"))
                                                             (-list3 (-sym "fn") (-vec3 ka kk kv) body))
                                                   init-t)
                                        s-t)
                             0)))))

;; ── B3 (W3 corpus half, Landing B): site-inlining of arm 1's step chain ──
;; The analyzer threads each direct step's defn form into the spec's ninth element (the bodies
;; vector, from the agg defs table — the threading B-PREP priced: without it the bodies never
;; reach this emitter, and DESIGN SS6's "no analyzer change" does not hold for B3/B2). A step is
;; site-inlinable when the analyzer carried its body (shape, flags and THE INLINER's size test
;; passed there) and its body uses its line argument ONLY in SS5's forms (the checkers below),
;; recursively for a chain of such steps (vanilla: parse-line -> parse-tenths). The expansion is
;; the defn's body with the line param replaced by the let's element temp (-f1-expand), so arm
;; 1's root holds the whole chain in one root — the root Landing C's bw pass classifies (SS3).
;; A step that fails any test keeps its call, exactly as before (the door at the corpus level).
;; The helper's cx gains a fifth element for this: the expansions, parallel to callees.

;; the defn form's [param body-forms] when its shape is the admitted one — re-verified here,
;; cheaply, because the spec is data: (defn name [p] body...), one fixed param.
(defn- -f1-defn-tail [form]
  (if (and (vs.form-runtime/isList form) (>= (vs.form-runtime/formCount form) 4)
           (reader-symbol? (-fnth form 0))
           (or (-val-eq (reader-symbol-name (-fnth form 0)) "defn")
               (-val-eq (reader-symbol-name (-fnth form 0)) "defn-"))
           (reader-symbol? (-fnth form 1))
           (vs.form-runtime/isVector (-fnth form 2))
           (= (vs.form-runtime/formCount (-fnth form 2)) 1)
           (reader-symbol? (-fnth (-fnth form 2) 0)))
    (-vec2 (-fnth (-fnth form 2) 0)
           (-make-vector (loop [i 3 acc (-acc0)]
                           (if (< i (vs.form-runtime/formCount form))
                             (recur (+ i 1) (-acc-push acc (-fnth form i)))
                             acc))))
    nil))

;; does the bare symbol nm occur in f at all (a quoted occurrence counts — conservative)
(defn- -f1-mentions? [f nm]
  (cond
    (reader-symbol? f) (and (nil? (reader-symbol-ns f)) (-val-eq (reader-symbol-name f) nm))
    (-coll-form? f)
      (let [n (vs.form-runtime/formCount f)]
        (loop [i 0] (if (< i n) (if (-f1-mentions? (-fnth f i) nm) true (recur (+ i 1))) false)))
    :else false))

;; SS5's window heads over the line: subs / index-of, bare or through the str /
;; clojure.string qualifier (the spellings B1's table also names)
(defn- -f1-window-head? [h]
  (if (reader-symbol? h)
    (let [nm (reader-symbol-name h)
          q (reader-symbol-ns h)]
      (and (or (-val-eq nm "subs") (-val-eq nm "index-of"))
           (or (nil? q) (-val-eq q "str") (-val-eq q "clojure.string") (-val-eq q "clojure.core"))))
    false))

(defn- -f1-sole-head? [h nm0]
  (if (reader-symbol? h)
    (let [nm (reader-symbol-name h)
          q (reader-symbol-ns h)]
      (and (-val-eq nm nm0)
           (or (nil? q) (-val-eq q "clojure.core"))))
    false))

(defn- -f1-chain-idx [chain hn]
  (let [n (vs.form-runtime/formCount chain)]
    (loop [i 0]
      (if (< i n)
        (if (-val-eq (-fnth chain i) hn) i (recur (+ i 1)))
        nil))))

(declare -f1-covered?)

;; a branch value of if / do / when / and / or / cond may be the param itself: the
;; window flows through unchanged (SS4 R1's phi shape — (if neg (subs s 1) s)); every
;; other element must be covered in the ordinary sense.
(defn- -f1-args-flow-covered? [f from nm chain]
  (let [n (vs.form-runtime/formCount f)]
    (loop [i from]
      (if (< i n)
        (let [a (-fnth f i)]
          (if (if (reader-symbol? a)
                (and (nil? (reader-symbol-ns a)) (-val-eq (reader-symbol-name a) nm))
                (-f1-covered? a nm chain))
            (recur (+ i 1))
            false))
        true))))

(defn- -f1-args-covered? [f from nm chain]
  (let [n (vs.form-runtime/formCount f)]
    (loop [i from]
      (if (< i n)
        (if (-f1-covered? (-fnth f i) nm chain) (recur (+ i 1)) false)
        true))))

;; (= W "lit") / (= (first W) \c): an arg exactly the param, or (first param) — SS5's first row
(defn- -f1-eq-covered? [f nm chain]
  (let [n (vs.form-runtime/formCount f)]
    (loop [i 1]
      (if (< i n)
        (let [a (-fnth f i)]
          (if (if (reader-symbol? a)
                (and (nil? (reader-symbol-ns a)) (-val-eq (reader-symbol-name a) nm))
                (and (vs.form-runtime/isList a) (= (vs.form-runtime/formCount a) 2)
                     (-f1-sole-head? (-fnth a 0) "first")
                     (reader-symbol? (-fnth a 1))
                     (nil? (reader-symbol-ns (-fnth a 1)))
                     (-val-eq (reader-symbol-name (-fnth a 1)) nm)))
            (recur (+ i 1))
            (if (-f1-covered? a nm chain) (recur (+ i 1)) false)))
        true))))

;; n is even — by subtraction: a quot call compiled into this namespace is not served (MEASURED 2026-11-14 on pair
;; 1f029f78: `VS_F5=0 vs compile` of main's vanilla_1brc.vs stopped at `X 2 0 1505 quot`, from the test this replaces)
(defn- -f1-even? [n]
  (loop [k n] (if (< k 2) (-val-eq k 0) (recur (- k 2)))))

;; the let family: binding inits are covered in order; a binding of the param's own name (or a
;; destructuring pattern that mentions it) shadows the rest — later forms read the local, so
;; they are unconstrained; the shadowing binding's own init is still checked.
(defn- -f1-let-covered? [f nm chain]
  (let [bs (if (> (vs.form-runtime/formCount f) 1) (-fnth f 1) nil)]
    (if (and (vs.form-runtime/isVector bs) (-f1-even? (vs.form-runtime/formCount bs)))
      (let [nb (vs.form-runtime/formCount bs)
            sh (loop [i 0]
                 (if (< i nb)
                   (let [sym (-fnth bs i)
                         init (-fnth bs (+ i 1))]
                     (if (not (-f1-covered? init nm chain))
                       -1
                       (if (if (reader-symbol? sym)
                             (and (nil? (reader-symbol-ns sym)) (-val-eq (reader-symbol-name sym) nm))
                             (-f1-mentions? sym nm))
                         1
                         (recur (+ i 2)))))
                   0))]
        (cond
          (= sh -1) false
          (= sh 1) true
          :else (loop [i 2]
                  (if (< i (vs.form-runtime/formCount f))
                    (if (-f1-covered? (-fnth f i) nm chain) (recur (+ i 1)) false)
                    true))))
      false)))

;; every free occurrence of the bare symbol nm in f is in one of SS5's positions:
;;   the window argument of subs / index-of; the sole argument of parse-long / count;
;;   an argument of = (or (first nm) there); an argument of a chain step's call (the
;;   param itself passed on, or a SS5 form over it); a binding init in one of those
;;   shapes; an element of a vector under those same rules. Anything else — the param
;;   bare, stored, returned, captured by a fn, called, or fed to an unmodelled call —
;;   is an escape and refuses. (quote nm) is data, not a use.
(defn- -f1-covered? [f nm chain]
  (cond
    (reader-symbol? f)
      (not (and (nil? (reader-symbol-ns f)) (-val-eq (reader-symbol-name f) nm)))
    (not (-coll-form? f)) true
    (vs.form-runtime/isList f)
      (let [n (vs.form-runtime/formCount f)
            h (if (> n 0) (-fnth f 0) nil)
            hn (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) nil) nil)]
        (cond
          (-val-eq hn "quote") true
          (-val-eq hn "recur") false
          (or (-val-eq hn "fn") (-val-eq hn "fn*")) (not (-f1-mentions? f nm))
          (or (-val-eq hn "let") (-val-eq hn "let*") (-val-eq hn "loop") (-val-eq hn "loop*")
              (-val-eq hn "if-let") (-val-eq hn "when-let") (-val-eq hn "if-some") (-val-eq hn "when-some"))
            (-f1-let-covered? f nm chain)
          (-f1-window-head? h)
            (and (>= n 2)
                 (reader-symbol? (-fnth f 1))
                 (nil? (reader-symbol-ns (-fnth f 1)))
                 (-val-eq (reader-symbol-name (-fnth f 1)) nm)
                 (-f1-args-covered? f 2 nm chain))
          (or (-f1-sole-head? h "parse-long") (-f1-sole-head? h "count"))
            (and (= n 2)
                 (if (reader-symbol? (-fnth f 1))
                   (and (nil? (reader-symbol-ns (-fnth f 1)))
                        (-val-eq (reader-symbol-name (-fnth f 1)) nm))
                   (-f1-covered? (-fnth f 1) nm chain)))
          (-val-eq hn "=") (-f1-eq-covered? f nm chain)
          (or (-val-eq hn "if") (-val-eq hn "do") (-val-eq hn "when") (-val-eq hn "when-not")
              (-val-eq hn "if-not") (-val-eq hn "and") (-val-eq hn "or") (-val-eq hn "cond"))
            (-f1-args-flow-covered? f 1 nm chain)
          (and hn (not (nil? (-f1-chain-idx chain hn))))
            (-f1-args-covered? f 1 nm chain)
          (and (reader-symbol? h) (nil? (reader-symbol-ns h)) (-val-eq (reader-symbol-name h) nm))
            false
          :else
            (and (or (reader-symbol? h) (not (-f1-mentions? h nm)))
                 (-f1-args-covered? f 1 nm chain))))
    (vs.form-runtime/isVector f)
      (let [n (vs.form-runtime/formCount f)]
        (loop [i 0] (if (< i n) (if (-f1-covered? (-fnth f i) nm chain) (recur (+ i 1)) false) true)))
    :else (not (-f1-mentions? f nm))))

;; substitution of the bare symbol nm by the temp repl in f: free occurrences only —
;; quote is data; a let binding or a fn param list that binds nm stops the substitution
;; under its scope (the shadowing binding's own init is still substituted).
(declare -f1-subst)

(defn- -f1-map-subst [f nm repl]
  (let [n (vs.form-runtime/formCount f)
        acc (loop [i 0 a (-acc0)]
              (if (< i n) (recur (+ i 1) (-acc-push a (-f1-subst (-fnth f i) nm repl))) a))]
    (if (vs.form-runtime/isList f) (-make-list acc) (-make-vector acc))))

(defn- -f1-subst-let [f nm repl]
  (let [bs (-fnth f 1)
        nb (vs.form-runtime/formCount bs)
        out (loop [i 0 a (-acc0) shadow false]
              (if (< i nb)
                (let [sym (-fnth bs i)
                      init (-fnth bs (+ i 1))]
                  (recur (+ i 2)
                         (-acc-push (-acc-push a sym) (if shadow init (-f1-subst init nm repl)))
                         (or shadow
                             (if (reader-symbol? sym)
                               (and (nil? (reader-symbol-ns sym)) (-val-eq (reader-symbol-name sym) nm))
                               (-f1-mentions? sym nm)))))
                (-vec2 a shadow)))
        binds (-make-vector (-fnth out 0))
        shadow (-fnth out 1)
        n (vs.form-runtime/formCount f)]
    (-make-list (loop [i 0 a (-acc0)]
                  (if (< i n)
                    (recur (+ i 1) (-acc-push a (cond
                                                  (= i 0) (-fnth f 0)
                                                  (= i 1) binds
                                                  :else (if shadow (-fnth f i) (-f1-subst (-fnth f i) nm repl)))))
                    a)))))

(defn- -f1-fn-binds? [f nm]
  (let [n (vs.form-runtime/formCount f)]
    (loop [i 1]
      (if (< i n)
        (let [e (-fnth f i)]
          (if (cond
                (vs.form-runtime/isVector e) (-f1-mentions? e nm)
                (vs.form-runtime/isList e) (and (> (vs.form-runtime/formCount e) 0)
                                                (vs.form-runtime/isVector (-fnth e 0))
                                                (-f1-mentions? (-fnth e 0) nm))
                (reader-symbol? e) (and (nil? (reader-symbol-ns e)) (-val-eq (reader-symbol-name e) nm))
                :else false)
            true
            (recur (+ i 1))))
        false))))

(defn- -f1-subst [f nm repl]
  (cond
    (reader-symbol? f)
      (if (and (nil? (reader-symbol-ns f)) (-val-eq (reader-symbol-name f) nm)) repl f)
    (vs.form-runtime/isList f)
      (let [n (vs.form-runtime/formCount f)
            h (if (> n 0) (-fnth f 0) nil)
            hn (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) nil) nil)]
        (cond
          (-val-eq hn "quote") f
          (or (-val-eq hn "let") (-val-eq hn "let*") (-val-eq hn "loop") (-val-eq hn "loop*")
              (-val-eq hn "if-let") (-val-eq hn "when-let") (-val-eq hn "if-some") (-val-eq hn "when-some"))
            (-f1-subst-let f nm repl)
          (or (-val-eq hn "fn") (-val-eq hn "fn*"))
            (if (-f1-fn-binds? f nm) f (-f1-map-subst f nm repl))
          :else (-f1-map-subst f nm repl)))
    (vs.form-runtime/isVector f) (-f1-map-subst f nm repl)
    :else f))

;; the expansion of one admitted step at element temp v: its body forms with the line
;; param replaced by v — one form as itself, several under a do.
(defn- -f1-expand [tail v]
  (let [nm (reader-symbol-name (-fnth tail 0))
        body (-fnth tail 1)
        n (vs.form-runtime/formCount body)]
    (if (= n 1)
      (-f1-subst (-fnth body 0) nm v)
      (-make-list (-acc-into (-acc1 (-sym "do"))
                             (loop [i 0 acc (-acc0)]
                               (if (< i n)
                                 (recur (+ i 1) (-acc-push acc (-f1-subst (-fnth body i) nm v)))
                                 acc)))))))

;; the expansions vector for a site, parallel to callees (F at 0: false): a step's tail
;; when the analyzer carried its body and the body passes the SS5-use check against the
;; chain of the site's carried steps; false otherwise.
(defn- -f1-expansions [bodies nf]
  (let [chain (-make-vector (loop [j 0 acc (-acc0)]
                              (if (< j nf)
                                (let [b (-fnth bodies (+ j 1))]
                                  (recur (+ j 1) (if (and b (-f1-defn-tail b))
                                                   (-acc-push acc (reader-symbol-name (-fnth b 1)))
                                                   acc)))
                                acc)))]
    (-make-vector (loop [j 0 acc (-acc-push (-acc0) false)]
                    (if (< j nf)
                      (let [b (-fnth bodies (+ j 1))
                            tail (if b (-f1-defn-tail b) nil)]
                        (recur (+ j 1)
                               (-acc-push acc
                                          (if (and tail
                                                   (let [body (-fnth tail 1)
                                                         nm (reader-symbol-name (-fnth tail 0))
                                                         n (vs.form-runtime/formCount body)]
                                                     (loop [i 0]
                                                       (if (< i n)
                                                         (if (-f1-covered? (-fnth body i) nm chain)
                                                           (recur (+ i 1))
                                                           false)
                                                         true))))
                                            tail
                                            false))))
                      acc)))))

;; BODY for the element v at step j. cx = [kinds callees betas k (expansions)]: callees / betas per fn, F at 0, step j at j + 1;
;; acc the loop's accumulator, nxt the loop's next cursor (the recur's first argument)
(declare -f1-nored? -f1-flag -f1-exit -f1-recur -f1-st-pos -f1-sv-set)
;; THE COUNTED STEPS (perf-B 2026-11-27): a take / take-nth / map-indexed step's counter, loop-carried — cx's seventh element
;; is the vector of the site's state symbols (one per counted step, in the order an element meets them), its eighth the
;; forms the recurs at this depth carry for them (a counted step above passes its counter on incremented). Every recur is
;; (recur NXT ACC [flag] state…); the loop binds each state from 0; a take's bound is tested at the loop head, before the
;; next element is pulled (-f1-head), so no element past the n-th is evaluated — Clojure's take
(defn- -f1-sts [cx] (if (> (vs.form-runtime/formCount cx) 6) (-fnth cx 6) (-make-vector (-acc0))))
(defn- -f1-svs [cx] (if (> (vs.form-runtime/formCount cx) 7) (-fnth cx 7) (-f1-sts cx)))
;; THE LITERAL INNER (C11, 2026-11-30): a mapcat step whose fn is a beta-reducible literal of one param whose body is
;; one vector literal of 1 to 8 elements, (fn [p] [e0 e1 …]), never builds that vector: each element is bound in order
;; (the vector's own evaluation order, each element once, under its own (let [p v] e)), and the inner walk is a counted
;; loop that picks the i-th bound element — no vector, no seq over it, no first / next. MEASURED before (pair 67446ee4 with
;; VS_ZH=0 and the shipped pair, bench/c11/mapcat_rows.vs, n = 20,000): the inner walk over the literal is 26.98
;; allocations an input element — the literal itself a kernel VEC root and leaf (2 x 576 B, the 1,152-B small vector),
;; (seq v) 13 more, first / next and the boxed sum the rest; the same walk by index over the built vector 5.97.
(declare -f1-body)
;; -f1-mc-lit: the literal's vector body, else nil (not beta-reducible, another body, or no / more than 8 elements)
(defn- -f1-mc-lit [g beta?]
  (if beta?
    (let [ps (-f1-beta g 1)]
      (if (nil? ps)
        nil
        (if (= (vs.form-runtime/formCount g) 3)
          (let [b (-fnth g 2) m (if (vs.form-runtime/isVector b) (vs.form-runtime/formCount b) 0)]
            (if (and (> m 0) (<= m 8)) b nil))
          nil)))
    nil))
;; (let [e0 (let [p v] x0) …] (recur NXT (loop [i 0 a ACC] (if (< i m) (let [y (if (= i 0) e0 …)] REST…(inc i)) a)) …))
(defn- -f1-mc-lit-walk [cx j k v acc nxt fl lit]
  (let [g (-fnth (-fnth cx 1) (+ j 1))
        pairs (-f1-pairs (-fnth g 1) (-vec1 v))
        m (vs.form-runtime/formCount lit)
        es (-make-vector (loop [i 0 a (-acc0)] (if (< i m) (recur (+ i 1) (-acc-push a (-f1-tj (str "me" i) k j))) a)))
        binds (-make-vector (loop [i 0 a (-acc0)]
                              (if (< i m)
                                (recur (+ i 1) (-acc-push (-acc-push a (-fnth es i)) (-list3 (-sym "let") pairs (-fnth lit i))))
                                a)))
        ii (-f1-tj "mi" k j) a2 (-f1-tj "ac" k j) yy (-f1-tj "y" k j)
        sel (loop [i (- m 2) s (-fnth es (- m 1))]
              (if (< i 0) s (recur (- i 1) (-list4 (-sym "if") (-list3 (-sym "=") ii i) (-fnth es i) s))))]
    (-list3 (-sym "let") binds
            (-f1-recur cx nxt
                       (-list3 (-sym "loop") (-vec4 ii 0 a2 acc)
                               (-list4 (-sym "if") (-list3 (-sym "<") ii m)
                                       (-list3 (-sym "let") (-vec2 yy sel)
                                               (-f1-body cx (+ j 1) yy a2 (-list2 (-sym "inc") ii)))
                                       a2))
                       fl))))
;; THE INDEXED INNER (C11, 2026-11-30): a mapcat step whose fn is not a vector-literal literal hands the inner walk
;; whatever (f v) answers at run time. A vector is walked by index — (count c) once, (nth c i) per element — and anything
;; else by the seq walk as before, so the rest of the steps is emitted twice: only for the site's last mapcat step
;; (-f1-mc-last?), which bounds the growth to one copy. MEASURED before (pair 564b3c62, VS_PAR=0, n = 100,000, a named
;; fn (defn g [x] [x (inc x)])): the seq walk 28.72 allocations an input element, the same walk by index by hand 7.37
;; (the vector g builds, 2 x 576 B, stays: g's own, not the walk's).
;; -f1-mc-last?: no mapcat step after step j
(defn- -f1-mc-last? [kinds j]
  (let [n (vs.form-runtime/formCount kinds)]
    (loop [i (+ j 1)] (if (< i n) (if (-val-eq (-fnth kinds i) "mapcat") false (recur (+ i 1))) true))))
;; (let [c CALL] (if (vector? c) (let [n (count c)] (recur NXT (loop [i 0 a ACC] (if (< i n) (let [y (nth c i)] REST…(inc i)) a)) …))
;;                 (recur NXT (loop [ys (seq c) a ACC] (if ys (let [y (first ys)] REST…(next ys)) a)) …)))
(defn- -f1-mc-dual-walk [cx j k acc nxt fl call]
  (let [c (-f1-tj "mc" k j) n (-f1-tj "mn" k j) ii (-f1-tj "mi" k j)
        ys (-f1-tj "ys" k j) a2 (-f1-tj "ac" k j) yy (-f1-tj "y" k j)
        by-index (-list3 (-sym "let") (-vec2 n (-list2 (-core-sym "count") c))
                         (-f1-recur cx nxt
                                    (-list3 (-sym "loop") (-vec4 ii 0 a2 acc)
                                            (-list4 (-sym "if") (-list3 (-sym "<") ii n)
                                                    (-list3 (-sym "let") (-vec2 yy (-list3 (-core-sym "nth") c ii))
                                                            (-f1-body cx (+ j 1) yy a2 (-list2 (-sym "inc") ii)))
                                                    a2))
                                    fl))
        by-seq (-f1-recur cx nxt
                          (-list3 (-sym "loop") (-vec4 ys (-list2 (-core-sym "seq") c) a2 acc)
                                  (-list4 (-sym "if") ys
                                          (-list3 (-sym "let") (-vec2 yy (-list2 (-core-sym "first") ys))
                                                  (-f1-body cx (+ j 1) yy a2 (-list2 (-core-sym "next") ys)))
                                          a2))
                          fl)]
    (-list3 (-sym "let") (-vec2 c call)
            (-list4 (-sym "if") (-list2 (-core-sym "vector?") c) by-index by-seq))))
(defn- -f1-body [cx j v acc nxt]
  (let [kinds (-fnth cx 0)
        callees (-fnth cx 1)
        betas (-fnth cx 2)
        k (-fnth cx 3)
        exps (if (> (vs.form-runtime/formCount cx) 4) (-fnth cx 4) nil)
        fl (-f1-flag cx)]
    (if (< j (vs.form-runtime/formCount kinds))
      (let [kind (-fnth kinds j)
            exp (if exps (-fnth exps (+ j 1)) false)
            call (if exp
                   (-f1-expand exp v)
                   (-f1-apply (-fnth callees (+ j 1)) (-fnth betas (+ j 1)) (-vec1 v)))
            skip (-f1-recur cx nxt acc fl)
            y (-f1-tj "y" k j)
            sp (-f1-st-pos kinds j)            ;; this step's index among the counted steps, -1 for none
            cs (if (< sp 0) nil (-fnth (-f1-svs cx) sp))
            cxn (if (< sp 0) cx (-f1-sv-set cx sp (-list2 (-sym "inc") cs)))]
        (cond
          (-val-eq kind "map")
            (-list3 (-sym "let") (-vec2 y call) (-f1-body cx (+ j 1) y acc nxt))
          (-val-eq kind "filter")
            (-list4 (-sym "if") call (-f1-body cx (+ j 1) v acc nxt) skip)
          (-val-eq kind "remove")
            (-list4 (-sym "if") call skip (-f1-body cx (+ j 1) v acc nxt))
          ;; THE STOP STEP (analyzer.vs f1-step-kind-x): the element goes on, or the loop ends with the accumulator
          (-val-eq kind "take-while")
            (-list4 (-sym "if") call (-f1-body cx (+ j 1) v acc nxt) (-f1-exit cx acc))
          ;; THE COUNTED STEPS: take passes the element on and counts it (the loop head stops at n); take-nth keeps the
          ;; element whose count is a multiple of n and counts every element; map-indexed is (f count element)
          (-val-eq kind "take")
            (-f1-body cxn (+ j 1) v acc nxt)
          (-val-eq kind "take-nth")
            (-list4 (-sym "if") (-list3 (-sym "=") (-list3 (-core-sym "rem") cs (-fnth callees (+ j 1))) 0)
                    (-f1-body cxn (+ j 1) v acc nxt)
                    (-f1-recur cxn nxt acc fl))
          ;; THE INNER WALK (analyzer.vs f1-mapcat-ok?: no flag, no state, a never-reduced F): an inner loop over (seq (f v)),
          ;; each element through the rest of the steps; its exit is the accumulator the outer recur carries on
          (-val-eq kind "mapcat")
            (let [ys (-f1-tj "ys" k j) a2 (-f1-tj "ac" k j) yy (-f1-tj "y" k j)
                  lit (if exp nil (-f1-mc-lit (-fnth callees (+ j 1)) (-fnth betas (+ j 1))))]
             (if lit
              (-f1-mc-lit-walk cx j k v acc nxt fl lit)
              (if (-f1-mc-last? kinds j)
                (-f1-mc-dual-walk cx j k acc nxt fl call)
                (-f1-recur cx nxt
                           (-list3 (-sym "loop") (-vec4 ys (-list2 (-core-sym "seq") call) a2 acc)
                                   (-list4 (-sym "if") ys
                                           (-list3 (-sym "let") (-vec2 yy (-list2 (-core-sym "first") ys))
                                                   (-f1-body cx (+ j 1) yy a2 (-list2 (-core-sym "next") ys)))
                                           a2))
                           fl))))
          (-val-eq kind "map-indexed")
            (-list3 (-sym "let") (-vec2 y (-f1-apply (-fnth callees (+ j 1)) (-fnth betas (+ j 1)) (-vec2 cs v)))
                    (-f1-body cxn (+ j 1) y acc nxt))
          :else   ;; keep
            (-list3 (-sym "let") (-vec2 y call)
                    (-list4 (-sym "if") (-list2 (-core-sym "nil?") y) skip (-f1-body cx (+ j 1) y acc nxt)))))
      (let [a (-f1-t "a" k) f0 (-fnth callees 0)
            ;; THE FIRST-ELEMENT FLAG: the recur carries the flag, set
            rc (fn [x] (-f1-recur cx nxt x (if fl 1 nil)))
            ;; the frame test of a value t: (let [a t] (if (reduced? a) (unreduced a) (recur … a …)))
            rv (fn [t] (-list3 (-sym "let") (-vec2 a t)
                               (-list4 (-sym "if") (-list2 (-core-sym "reduced?") a) (-list2 (-core-sym "unreduced") a) (rc a))))
            step (cond
                   ;; THE REDUCING FN THAT NEVER ANSWERS REDUCED (analyzer.vs f1-nored-f qualified it): no reduced? test
                   (-f1-nored? f0) (rc (-f1-apply f0 (-fnth betas 0) (-vec2 acc v)))
                   ;; THE OWNED SINK (above auto-walk-fold): the vector builder's push, or the transient's own conj!, with
                   ;; no reduced test — neither answers reduced
                   (-val-eq (-fnth betas 0) "push") (rc (-list3 (vs.reader-host/sym "rt-accpush" "vs.core") acc v))
                   (-val-eq (-fnth betas 0) "sink") (rc (-f1-apply f0 false (-vec2 acc v)))
                   ;; THE REDUCED TAG (above -f1-head-named?): the spec's exit "tag" marked F's beta flag
                   (-val-eq (-fnth betas 0) "tag")
                     (let [t (-f1-tag-step f0 acc v rc rv)] (if (nil? t) (rv (-f1-apply f0 true (-vec2 acc v))) t))
                   :else (rv (-f1-apply f0 (-fnth betas 0) (-vec2 acc v))))]
        ;; the first element is the accumulator, F not called (Clojure's two-arity reduce)
        (if fl (-list4 (-sym "if") (-list3 (-sym "=") fl 0) (-f1-recur cx nxt v 1) step) step)))))
;; (recur NXT ACC [FLAG] state…): FLAG the flag form (the flag symbol, 1, or nil for no flag)
(defn- -f1-recur [cx nxt acc flag]
  (let [svs (-f1-svs cx) n (vs.form-runtime/formCount svs)
        a0 (-acc-push (-acc-push (-acc1 (-sym "recur")) nxt) acc)
        a1 (if (nil? flag) a0 (-acc-push a0 flag))]
    (-make-list (loop [i 0 a a1] (if (< i n) (recur (+ i 1) (-acc-push a (-fnth svs i))) a)))))
;; the counted steps' kinds
(defn- -f1-counted? [kind] (or (-val-eq kind "take") (-val-eq kind "take-nth") (-val-eq kind "map-indexed")))
(defn- -f1-st-pos [kinds j]
  (if (-f1-counted? (-fnth kinds j))
    (loop [i 0 c 0] (if (< i j) (recur (+ i 1) (if (-f1-counted? (-fnth kinds i)) (+ c 1) c)) c))
    -1))
;; cx with the state form at position sp replaced (the eighth element made from the seventh when absent)
(defn- -f1-sv-set [cx sp form]
  (let [svs (-f1-svs cx) n (vs.form-runtime/formCount svs)
        sv2 (-make-vector (loop [i 0 a (-acc0)] (if (< i n) (recur (+ i 1) (-acc-push a (if (= i sp) form (-fnth svs i)))) a)))
        m (vs.form-runtime/formCount cx)]
    (-make-vector (loop [i 0 a (-acc0)]
                    (if (< i 8)
                      (recur (+ i 1) (-acc-push a (cond (= i 7) sv2 (< i m) (-fnth cx i) (= i 6) (-f1-sts cx) :else nil)))
                      a)))))
;; the loop head's guard: each take step's (< count n) around the body, the exit otherwise
(defn- -f1-head [cx body exit]
  (let [kinds (-fnth cx 0) sts (-f1-sts cx) n (vs.form-runtime/formCount kinds)]
    (loop [j 0 b body]
      (if (< j n)
        (recur (+ j 1)
               (if (-val-eq (-fnth kinds j) "take")
                 (-list4 (-sym "if") (-list3 (-sym "<") (-fnth sts (-f1-st-pos kinds j)) (-fnth (-fnth cx 1) (+ j 1))) b exit)
                 b))
        b))))
;; THE FIRST-ELEMENT FLAG (perf-B 2026-11-27): the two-arity reduce's site (mode "reduce2", analyzer.vs f1-reduce2) carries
;; a 0 / 1 flag beside the accumulator — 0 until the first element, which becomes the accumulator as it is; every later
;; element is folded by F — and the accumulator starts from the literal 0, so it joins the rung with F's answer (a fresh
;; seed block, the shape before, is no rung value: MEASURED, pair 21f7e245, n = 100,000, (->> … (reduce +)) 1,194 ns and
;; 1.95 allocations an element against (reduce + 0) of the same chain 682 / 0.97). The loop's exit is F of nothing when the
;; flag is still 0 — (reduce F ()) calls (F) — else the accumulator. The flag symbol is cx's sixth element, nil for none
(defn- -f1-flag [cx] (if (> (vs.form-runtime/formCount cx) 5) (-fnth cx 5) nil))
(defn- -f1-lb [cx a b c d]
  (let [fl (-f1-flag cx) sts (-f1-sts cx) n (vs.form-runtime/formCount sts)
        a0 (-acc-push (-acc-push (-acc-push (-acc-push (-acc0) a) b) c) d)
        a1 (if fl (-acc-push (-acc-push a0 fl) 0) a0)]
    (-make-vector (loop [i 0 x a1] (if (< i n) (recur (+ i 1) (-acc-push (-acc-push x (-fnth sts i)) 0)) x)))))
(defn- -f1-exit [cx acc]
  (let [fl (-f1-flag cx)]
    (if fl (-list4 (-sym "if") (-list3 (-sym "=") fl 0) (-make-list (-acc1 (-fnth (-fnth cx 1) 0))) acc) acc)))
;; is the site's F clojure.core's + * - max min bit-and bit-or bit-xor, qualified by the analyzer (f1-nored-f)
(defn- -f1-nored? [f]
  (if (reader-symbol? f)
    (if (-val-eq (reader-symbol-ns f) "clojure.core")
      (let [nm (reader-symbol-name f)]
        (or (-val-eq nm "+") (-val-eq nm "*") (-val-eq nm "-") (-val-eq nm "max") (-val-eq nm "min")
            (-val-eq nm "bit-and") (-val-eq nm "bit-or") (-val-eq nm "bit-xor")))
      false)
    false))
;; the loop bindings of a loop that takes over where another left off: every loop symbol bound to itself (i, acc, the flag,
;; each counted step's state) — the hand-off of THE LONG LOOP below
(defn- -f1-lb-self [cx i acc]
  (let [fl (-f1-flag cx) sts (-f1-sts cx) n (vs.form-runtime/formCount sts)
        a0 (-acc-push (-acc-push (-acc-push (-acc-push (-acc0) i) i) acc) acc)
        a1 (if fl (-acc-push (-acc-push a0 fl) fl) a0)]
    (-make-vector (loop [j 0 x a1] (if (< j n) (recur (+ j 1) (-acc-push (-acc-push x (-fnth sts j)) (-fnth sts j))) x)))))
;; ARM 2: a vector, its count hoisted, its items by index
;; THE LONG LOOP (P3, wave 8, 2026-11-30): where F is a numeric reducer (-f1-nored?: + * - max min bit-and bit-or bit-xor) the
;; arm runs a loop whose element is a long — (int? x0), the emitter's inline edge test (jit_wasm.vs w5-emit-int-edge-test),
;; then (long x0) — so the steps' arithmetic and the accumulator join the rung as the hand-typed (long x) chain does; at the
;; first element that is not an int it hands i, the accumulator, the flag and the counted states to today's loop (bound to
;; themselves, -f1-lb-self), which finishes the vector exactly as before. Same elements, same order, same F: the answers are
;; today's. Not for other F: a body that consumes the element boxed reboxes the long (MEASURED, shipped pair f7a16406, n =
;; 100,000, the two-loop shape of (filter some?) 668 ns and 0.69 allocations an element against 468 / 0.34). MEASURED, the
;; hand shape on the shipped pair: (reduce + 0 (map (fn [x] (+ x 3)) v)) as today's loop 1,474 ns and 1.69 allocations an
;; element, as the two loops 539 / 0.34 with the int? call (bench/perfc/runs-2026-11-30/p3-gate-1.txt)
;; today's indexed loop over the bindings lb (a top-level fn, not a local closure: a closure of five or more captures is
;; packed into a run-time vector, which the compiler image does not serve — MEASURED, probe pair c6b24660: every F1 site
;; walled `X 2 0 … vs.core/eve-vector-raw` with this loop written as a six-capture fn)
(defn- -f1-arm2-loop [cx s n i acc x lb]
  (-list3 (-sym "loop") lb
          (-list4 (-sym "if") (-list3 (-sym "<") i n)
                  (-f1-head cx (-list3 (-sym "let") (-vec2 x (-list3 (-core-sym "nth") s i))
                                       (-f1-body cx 0 x acc (-list2 (-sym "inc") i)))
                            (-f1-exit cx acc))
                  (-f1-exit cx acc))))
(defn- -f1-arm2 [cx s init]
  (let [k (-fnth cx 3) n (-f1-t "n" k) i (-f1-t "i" k) acc (-f1-t "acc" k) x (-f1-t "x" k) x0 (-f1-t "x0" k)
        long? (-f1-nored? (-fnth (-fnth cx 1) 0))]
    (-list3 (-sym "let") (-vec2 n (-list2 (-core-sym "count") s))
            (if long?
              (-list3 (-sym "loop") (-f1-lb cx i 0 acc init)
                      (-list4 (-sym "if") (-list3 (-sym "<") i n)
                              (-f1-head cx (-list3 (-sym "let") (-vec2 x0 (-list3 (-core-sym "nth") s i))
                                                   (-list4 (-sym "if") (-list2 (-core-sym "int?") x0)
                                                           (-list3 (-sym "let") (-vec2 x (-list2 (-sym "long") x0))
                                                                   (-f1-body cx 0 x acc (-list2 (-sym "inc") i)))
                                                           (-f1-arm2-loop cx s n i acc x (-f1-lb-self cx i acc))))
                                        (-f1-exit cx acc))
                              (-f1-exit cx acc)))
              (-f1-arm2-loop cx s n i acc x (-f1-lb cx i 0 acc init))))))
;; ARM 3: the seq walk, Clojure's reduce over seq / first / next
(defn- -f1-arm3 [cx s init]
  (let [k (-fnth cx 3) c (-f1-t "c" k) acc (-f1-t "acc" k) x (-f1-t "x" k)]
    (-list3 (-sym "loop") (-f1-lb cx c (-list2 (-core-sym "seq") s) acc init)
            (-list4 (-sym "if") c
                    (-f1-head cx (-list3 (-sym "let") (-vec2 x (-list2 (-core-sym "first") c))
                                         (-f1-body cx 0 x acc (-list2 (-core-sym "next") c)))
                              (-f1-exit cx acc))
                    (-f1-exit cx acc)))))
;; ARM 4 (plan arm (c)): a range by arithmetic. rp is the door's answer (vs.core/rt-range-parts, called at the
;; site): a kind-1 generator carrier's [start step count] — the (range ...) whose elements are start + k·step.
;; One cursor, an exclusive end computed once (start + count·step), the continuation test on the step's sign; the
;; element is the cursor itself, so no x temp. The cursor and the end are plain longs and cannot overflow: a
;; kind-1 carrier exists only when start, step, count and the last value each fit i32 (core.vs prog-h-range-i32?),
;; so the end (= the last value + step) stays within ±2^33, far inside an i64 word. The carrier's thunk is never
;; called — its builder is never built — and the stage fns see exactly the elements (seq (range ...)) yields,
;; in order
;; THE RANGE ARM IN THE RUNG (perf-B 2026-11-26): rt-range-parts answers only a Long range's [start step count] (a kind-1
;; generator's three int slots through num-long), so each part is spelled (long …): the emitter then classes lo, st, en
;; and the counter as rung longs, and a step chain over the counter — (* i i), even?, mod, + — runs unboxed, as the
;; hand-written loop of the same arithmetic does. MEASURED before (pair b3445dd7, PB box, n = 100,000): the site of
;; (reduce + 0 (map m (filter even? (map sq (range n))))) 2,286 ns and 3.76 allocations an element; the same
;; arithmetic as a plain (loop [i 0 acc 0] …) 12.8 ns and 0
(defn- -f1-armc [cx rp init]
  (let [k (-fnth cx 3) lo (-f1-t "lo" k) st (-f1-t "st" k) en (-f1-t "en" k) i (-f1-t "i" k) acc (-f1-t "acc" k)]
    (-list3 (-sym "let")
            (-vec6 lo (-list2 (-sym "long") (-list3 (-core-sym "nth") rp 0))
                   st (-list2 (-sym "long") (-list3 (-core-sym "nth") rp 1))
                   en (-list3 (-sym "+") lo (-list3 (-sym "*") (-list2 (-sym "long") (-list3 (-core-sym "nth") rp 2)) st)))
            (-list3 (-sym "loop") (-f1-lb cx i lo acc init)
                    (-list4 (-sym "if")
                            (-list4 (-sym "if") (-list3 (-sym "<") 0 st) (-list3 (-sym "<") i en) (-list3 (-sym ">") i en))
                            (-f1-head cx (-f1-body cx 0 i acc (-list3 (-sym "+") i st)) (-f1-exit cx acc))
                            (-f1-exit cx acc))))))

;; ── THE KNOWN CURSOR (type-system unit 5, step 3: docs/type-system/U5-fused-pipelines.md §2.4, §2.9) ──
;; Past F1's ten elements the spec carries: [10] the source's cursor, a string; [11] the sink (false until the unit's
;; step 4); [12] the exit ("none" / "frame"; step 6 reads it); [13] the cursor's parts, a vector form. A site whose
;; cursor the analyzer knows (analyzer.vs pl-cursor) is ONE arm with no door in front of it. "dispatch", or a spec of
;; ten elements, is the door chain of auto-walk-fold, unchanged.
;;
;; "range": clojure.core's (range), (range E), (range A E) or (range A E S) written in the site.
;; parts = [A E S dir ka ke ar]: dir "up1" (the step is 1), "up" (a literal S > 1), "down" (a literal S < 0) or "inf"
;; ((range): no end); ka / ke "lit" where the part is a Long literal, written in place (no evaluation), else "form":
;; the part is bound once where X was (ra, then re: Clojure's argument order) and tested at run time; ar the written
;; arity, "0" to "3". The counter loop runs when every bound part is an int — (int? …), then (long …), so lo, en and
;; the counter are rung longs (THE RANGE ARM IN THE RUNG above; a bound read from a let temp that is not spelled
;; (long …) boxes the counter every step: analyzer.vs THE BOUND IN PLACE). Its elements are A, A + S, … below (above)
;; E — (range A E S)'s for Long parts, in order — and no carrier, chunk cell or seq is built. The counter cannot
;; overflow: with the step 1, i < en so i + 1 <= en; a written S is admitted only with A, E and S Long literals that
;; fit i32 (the analyzer's test). Any other part value (a Double, a Ratio, a BigInt, not a number) takes arm 3 over
;; (clojure.core/range ra re), built then from the values already evaluated: today's elements and today's exceptions.
(defn- -f1-armr [cx parts ra re init]
  (let [k (-fnth cx 3) lo (-f1-t "lo" k) en (-f1-t "en" k) i (-f1-t "i" k) acc (-f1-t "acc" k)
        a (-fnth parts 0) e (-fnth parts 1) s (-fnth parts 2) dir (-fnth parts 3)
        inf (-val-eq dir "inf")
        a-lit (-val-eq (-fnth parts 4) "lit")
        e-lit (if inf true (-val-eq (-fnth parts 5) "lit"))
        all-lit (if a-lit e-lit false)
        lo-f (if a-lit a lo)
        en-f (if e-lit e en)
        nxt (if (-val-eq dir "up") (-list3 (-sym "+") i s) (if (-val-eq dir "down") (-list3 (-sym "+") i s) (-list2 (-sym "inc") i)))
        step (-f1-head cx (-f1-body cx 0 i acc nxt) (-f1-exit cx acc))
        lp (-list3 (-sym "loop") (-f1-lb cx i lo-f acc init)
                   (if inf
                     step
                     (-list4 (-sym "if")
                             (if (-val-eq dir "down") (-list3 (-sym ">") i en-f) (-list3 (-sym "<") i en-f))
                             step
                             (-f1-exit cx acc))))]
    (if all-lit
      lp
      (let [b0 (if a-lit (-acc0) (-acc-push (-acc-push (-acc0) lo) (-list2 (-sym "long") ra)))
            lb (-make-vector (if e-lit b0 (-acc-push (-acc-push b0 en) (-list2 (-sym "long") re))))
            ta (-list2 (-core-sym "int?") ra)
            te (-list2 (-core-sym "int?") re)
            ints (if a-lit te (if e-lit ta (-list4 (-sym "if") ta te false)))
            rng (if (-val-eq (-fnth parts 6) "1")
                  (-list2 (-core-sym "range") re)
                  (-list3 (-core-sym "range") (if a-lit a ra) (if e-lit e re)))]
        (-list4 (-sym "if") ints (-list3 (-sym "let") lb lp) (-f1-arm3 cx rng init))))))
;; "gen": clojure.core's (iterate G X0) written in the site, no mapcat step. parts = [G X0]. The element is a loop
;; local: xp holds the element read last (X0 before any), and the next is (G xp), computed when the loop reads it —
;; under the take guard of the loop's head, so G runs exactly as often as Clojure's Iterate runs it ("(f x) is called
;; when the element after x is read, not before": n elements read are n - 1 calls). go is 0 until the first element is
;; read: a trailing state of the loop, carried as the literal 1 by every recur (cx's seventh and eighth elements, THE
;; COUNTED STEPS' own channel — no counted step addresses a trailing slot). No carrier and no seq cell is built. G is
;; written in place when it is a symbol or a keyword, inlined when it is a beta-reducible literal of one parameter
;; (BETA), else bound once before X0 where X was; X0 a number literal in place, else bound once.
(defn- -f1-armg [cx gcal gbeta x0 init]
  (let [k (-fnth cx 3) xp (-f1-t "xp" k) x (-f1-t "x" k) acc (-f1-t "acc" k) go (-f1-t "go" k)
        sts0 (-f1-sts cx)
        cxg (-make-vector (-acc-push (-acc-push (-acc6 (-fnth cx 0) (-fnth cx 1) (-fnth cx 2) k
                                                         (if (> (vs.form-runtime/formCount cx) 4) (-fnth cx 4) nil)
                                                         (-f1-flag cx))
                                                 (-make-vector (-acc-push (-acc-into (-acc0) sts0) go)))
                                      (-make-vector (-acc-push (-acc-into (-acc0) sts0) 1))))
        pull (-list4 (-sym "if") (-list3 (-sym "=") go 0) xp (-f1-apply gcal gbeta (-vec1 xp)))]
    (-list3 (-sym "loop") (-f1-lb cxg xp x0 acc init)
            (-f1-head cxg (-list3 (-sym "let") (-vec2 x pull) (-f1-body cxg 0 x acc x)) (-f1-exit cxg acc)))))

;; (mmap/u8 (+ base off)) — the leaf's byte at off
(defn- -f1-byte-at [base off] (-list2 (vs.reader-host/sym "u8" "mmap") (-list3 (-sym "+") base off)))
;; ARM 1's defn: (defn <helper> [lr acc0 fp…] …), lr the line door's parts [leaf lo hi lim] (vs.core/prog-h-line-parts: a
;; line chunk's or a LineRange's — 2026-11-24, before: the LineRange struct itself, read by rt-field, so a line chunk
;; never took the arm); cx's callees the helper's view (a direct symbol, else its param)
(defn- -f1-helper [cx helper params]
  (let [k (-fnth cx 3)
        lr (-f1-t "lr" k) acc0 (-f1-t "acc0" k) leaf (-f1-t "leaf" k) hi (-f1-t "hi" k) lim (-f1-t "lim" k)
        base (-f1-t "base" k) p (-f1-t "p" k) acc (-f1-t "acc" k) q (-f1-t "q" k) le (-f1-t "le" k)
        ce (-f1-t "ce" k) x (-f1-t "x" k)
        scan (-list3 (-sym "loop") (-vec2 q p)
                     (-list4 (-sym "if") (-list3 (-sym "<") q hi)
                             (-list4 (-sym "if") (-list3 (-sym "=") (-f1-byte-at base q) 10) q (-list2 (-sym "recur") (-list2 (-sym "inc") q)))
                             hi))
        cr (-list4 (-sym "if") (-list3 (-sym "<") le hi)
                   (-list4 (-sym "if") (-list3 (-sym "<") p le)
                           (-list4 (-sym "if") (-list3 (-sym "=") (-f1-byte-at base (-list2 (-sym "dec") le)) 13) (-list2 (-sym "dec") le) le)
                           le)
                   le)
        lines (-list3 (-sym "loop") (-vec4 p (-list2 (-sym "long") (-list3 (-core-sym "nth") lr 1)) acc acc0)
                      (-list4 (-sym "if") (-list3 (-sym "<") p lim)
                              (-list3 (-sym "let")
                                      (-vec6 le scan ce cr x (-list4 (vs.reader-host/sym "bw-view" "vs.core") leaf p ce))
                                      (-f1-body cx 0 x acc (-list2 (-sym "inc") le)))
                              acc))]
    (-list4 (-sym "defn") helper (-make-vector (-acc-into (-acc2 lr acc0) params))
            (-list3 (-sym "let")
                    (-make-vector (-acc-push (-acc-push (-acc6 leaf (-list3 (-core-sym "nth") lr 0)
                                                              hi (-list2 (-sym "long") (-list3 (-core-sym "nth") lr 2))
                                                              lim (-list2 (-sym "long") (-list3 (-core-sym "nth") lr 3)))
                                                        base)
                                             (-list2 (-sym "long") (-list3 (-sym "+")
                                                                          (-list2 (vs.reader-host/sym "rt-addr" "vs.core") leaf)
                                                                          24))))
                    lines))))
;; the site's let bindings in Clojure's order of evaluation (ORDER above): tb holds [temp form] or false per fn
(defn- -f1-put [tb acc j]
  (let [p (-fnth tb j)] (if (vs.form-runtime/isVector p) (-acc-push (-acc-push acc (-fnth p 0)) (-fnth p 1)) acc)))
;; src: the source's own bindings, a vector form [temp form …] evaluated where X is (last, in both orders) — the door
;; chain's [s X]; a known cursor's parts (THE KNOWN CURSOR below), none when every part stands in place
(defn- -f1-bindings [mode tb init-t init src]
  (let [n (vs.form-runtime/formCount tb)
        ;; a number literal INIT stands in place (THE LITERAL SEED IN PLACE): no binding
        put-init (fn [acc] (if (number? init) acc (-acc-push (-acc-push acc init-t) init)))]
    (-make-vector
      (if (-val-eq mode "transduce")
        (let [a1 (loop [j 1 acc (-acc0)] (if (< j n) (recur (+ j 1) (-f1-put tb acc j)) acc))]
          (-acc-into (put-init (-f1-put tb a1 0)) src))
        ;; reduce: F, INIT, the steps outermost first (the last an element meets first), X
        (let [a1 (put-init (-f1-put tb (-acc0) 0))
              a2 (loop [j (- n 1) acc a1] (if (> j 0) (recur (- j 1) (-f1-put tb acc j)) acc))]
          (-acc-into a2 src))))))
;; B1 (W3 corpus half, Landing B): the source spellings arm (a) admits. A seed spelled (split-lines s) —
;; clojure.string's split-lines, bare or through its str / clojure.string qualifier — is passed to the site as
;; (line-chunk-of s): core's door answers ONE line chunk over a leaf and split-lines itself for a rope, "" or a
;; non-string, so the value the site's arms see is the value the seed spelled, either way; arm 1 then walks the
;; LineRange instead of never firing on a split-lines seed (a vector). Any other seed passes untouched.
(defn- -f1-source [x]
  (if (and (vs.form-runtime/isList x) (= (vs.form-runtime/formCount x) 2) (reader-symbol? (-fnth x 0))
           (-val-eq (reader-symbol-name (-fnth x 0)) "split-lines")
           (let [q (reader-symbol-ns (-fnth x 0))] (or (nil? q) (-val-eq q "str") (-val-eq q "clojure.string"))))
    (-list2 (vs.reader-host/sym "line-chunk-of" "vs.core") (-fnth x 1))
    x))
;; ── THE TAKE THAT IS NOT POSITIVE (type-system unit 5; found while pinning step 3's sources) ──
;; clojure.core's take TRANSDUCER reads one element whatever its count: a count of 0 or less passes nothing on and
;; stops at the first element that reaches it, so every stage in front of it has run on that element. The site's take
;; is a counter the loop's head tests before it reads (-f1-head), which is the lazy (take n coll)'s reading — nothing
;; read for a count that is not positive — and not the transducer's. MEASURED (shipped pair of main 118cc688a, 4
;; cores, 2026-12-11 6:52 PM ET; c counts the map stage's calls): (transduce (comp (map (fn [x] (swap! c inc) x))
;; (take n)) + 0 [1 2 3]) answered [0 0] for n = 0 and n = -1, a literal 0 too, and (into [] (comp … (take 0)) v)
;; [[] 0]; each under no-fuse [0 1] / [[] 1], Clojure's answers; n = 2 answered [3 2] both ways.
;; So a transduce-mode site (transduce, and the into F1 reads as one) whose take sits behind another stage runs its
;; loop only when that count is positive, asked ONCE a call where the count is not a number literal: (if (number? n)
;; (< 0 n) true) — a count that is no number goes to the loop, whose head throws on it as before. Otherwise the call is
;; clojure.core's own transduce over the parts the site has already evaluated, in Clojure's order: the same steps (the
;; kinds are core's transducer names), F, INIT and the source. The loop is unchanged, so nothing is asked an element.
;; A LITERAL count of 0 or less is refused by the analyzer (f1-site0: the form runs as written), and so is such a take
;; in a reduced eduction (f1-view-site); a take in front of every other stage, and a lazy (take n …) chain, read
;; nothing in Clojure either.
;; the test, or false when the site has no such take: kinds / allf as auto-walk-fold has them, sc the site's callees
(defn- -f1-take-test [kinds allf sc]
  (let [nk (vs.form-runtime/formCount kinds)]
    (loop [j (- nk 1) t false]
      (if (> j 0)
        (recur (- j 1)
               (if (if (-val-eq (-fnth kinds j) "take") (not (number? (-fnth allf (+ j 1)))) false)
                 (let [c (-fnth sc (+ j 1))
                       one (-list4 (-sym "if") (-list2 (-core-sym "number?") c) (-list3 (-sym "<") 0 c) true)]
                   (if t (-list4 (-sym "if") one t false) one))
                 t))
        t))))
;; (clojure.core/transduce (clojure.core/comp (clojure.core/<kind> callee) …) F INIT SRC) over the site's own parts
(defn- -f1-lib [kinds sc init src]
  (let [nk (vs.form-runtime/formCount kinds)
        xf (-make-list (loop [j 0 a (-acc1 (-core-sym "comp"))]
                         (if (< j nk)
                           (recur (+ j 1) (-acc-push a (-list2 (-core-sym (-fnth kinds j)) (-fnth sc (+ j 1)))))
                           a)))]
    (-make-list (-acc5 (-core-sym "transduce") xf (-fnth sc 0) init src))))
;; the written range over its parts as the site holds them (THE KNOWN CURSOR: a literal in place, else its temp)
(defn- -f1-range-form [parts ra re]
  (let [ar (-fnth parts 6)
        a (if (-val-eq (-fnth parts 4) "lit") (-fnth parts 0) ra)
        e (if (-val-eq (-fnth parts 5) "lit") (-fnth parts 1) re)]
    (cond
      (-val-eq ar "0") (-make-list (-acc1 (-core-sym "range")))
      (-val-eq ar "1") (-list2 (-core-sym "range") e)
      (-val-eq ar "2") (-list3 (-core-sym "range") a e)
      :else (-list4 (-core-sym "range") a e (-fnth parts 2)))))
(defn auto-walk-fold [spec]
  (let [mode (-fnth spec 0) f (-fnth spec 1) init (-fnth spec 2) kinds (-fnth spec 3) fns (-fnth spec 4)
        x (-fnth spec 5) direct (-fnth spec 6) k (-fnth spec 7) helper (-fnth spec 8)
        bodies (if (> (vs.form-runtime/formCount spec) 9) (-fnth spec 9) false)
        n (+ (vs.form-runtime/formCount kinds) 1)
        allf (-make-vector (-acc-into (-acc1 f) fns))
        ;; THE LITERAL SEED IN PLACE (perf-B 2026-11-26): a number literal INIT is no evaluation, so each arm's loop starts
        ;; its accumulator from the literal itself, not from the site's let temp — the emitter then joins the accumulator
        ;; as a rung long with its feed (a let temp is no rung value: MEASURED, pair e4368c3e, VS_RUNG=why — the range
        ;; arm's loop carried a boxed acc, num-add by name and a carry keep each element, 0.97 allocations an element)
        init-t (if (number? init) init (-f1-t "init" k))
        s-t (-f1-t "s" k)
        rp-t (-f1-t "rp" k)
        ;; per fn j (F at 0): the site's callee and beta flag, its temp binding, the helper's callee, param and argument
        views (loop [j 0 sc (-acc0) sb (-acc0) tb (-acc0) hc (-acc0) hp (-acc0) ha (-acc0)]
                (if (< j n)
                  (let [g (-fnth allf j)
                        d (if (-fnth direct j) true false)
                        sym? (reader-symbol? g)
                        ;; THE KEYWORD STAGE (perf-C 2026-12-01): a keyword literal is no evaluation, so it is written
                        ;; in place, (:a y), as a symbol is — bound to a temp it was (g__k_j y), a call of an unknown
                        ;; local, which the in-frame view counts as an escape: (map mk) (map :a) built the record every
                        ;; element (MEASURED pair 0b715d18, gate7: 20,660 allocations for 1,000; the same read as a fn
                        ;; literal, beta-reduced, 22)
                        kw? (reader-keyword? g)
                        beta (if (or sym? kw?) false (not (nil? (-f1-beta g (if (-val-eq j 0) 2 (if (-val-eq (-fnth kinds (- j 1)) "map-indexed") 2 1))))))
                        temp? (if (or sym? kw?) false (not beta))
                        tsym (-f1-tj "g" k j)
                        scal (if temp? tsym g)
                        psym (-f1-tj "fp" k j)]
                    (recur (+ j 1) (-acc-push sc scal) (-acc-push sb beta)
                           (-acc-push tb (if temp? (-vec2 tsym g) false))
                           (-acc-push hc (if d g psym))
                           (if d hp (-acc-push hp psym))
                           (if d ha (-acc-push ha scal))))
                  (-vec6 (-make-vector sc) (-make-vector sb) (-make-vector tb)
                         (-make-vector hc) (-make-vector hp) (-make-vector ha))))
        two (-val-eq mode "reduce2")
        ;; THE REDUCED TAG (above -f1-head-named?): the spec's [12] "tag" marks F's beta flag, which -f1-body reads
        tag? (if (> (vs.form-runtime/formCount spec) 13) (if (-val-eq (-fnth spec 12) "tag") (if (-fnth (-fnth views 1) 0) true false) false) false)
        ;; THE OWNED SINK (type-system unit 5, step 4; the analyzer's pl-sink-kind): the spec's [11]. "vector" and
        ;; "vector-sized" push each output into the builder (vs.core/rt-accpush): the transient [] the site's INIT makes
        ;; is one, so INIT is the builder itself — (vs.core/rt-accnew), or, sized, made after the source is bound:
        ;; (if (counted? s) (vs.core/rt-acc-sized (count s)) (vs.core/rt-accnew)) — and the into's own persistent!
        ;; around the site seals it once. "set" and "map" keep F, the transient's conj!. Either way no reduced test, and
        ;; the completion (conj! r), which answers r, is not called. Never run: written for the probe pair
        sink (if (> (vs.form-runtime/formCount spec) 13) (-fnth spec 11) false)
        vsink? (or (-val-eq sink "vector") (-val-eq sink "vector-sized"))
        osink? (or (-val-eq sink "set") (-val-eq sink "map"))
        flag0 (cond tag? "tag" vsink? "push" osink? "sink" :else nil)
        betas (if (nil? flag0)
                (-fnth views 1)
                (let [b (-fnth views 1) nb (vs.form-runtime/formCount b)]
                  (-make-vector (loop [i 0 a (-acc0)] (if (< i nb) (recur (+ i 1) (-acc-push a (if (= i 0) flag0 (-fnth b i)))) a)))))
        nk (vs.form-runtime/formCount kinds)
        sts (-make-vector (loop [j 0 a (-acc0)] (if (< j nk) (recur (+ j 1) (if (-f1-counted? (-fnth kinds j)) (-acc-push a (-f1-tj "st" k j)) a)) a)))
        site-cx (-make-vector (-acc-push (-acc-push (-acc-push (-acc-push (-acc-push (-acc-push (-acc-push (-acc0) kinds) (-fnth views 0)) betas) k) nil)
                                                    (if two (-f1-t "h" k) nil))
                                         sts))
        ;; THE KNOWN CURSOR (above -f1-armr): the spec's elements past F1's ten, read only when all four are there
        known (> (vs.form-runtime/formCount spec) 13)
        cursor (if known (-fnth spec 10) "dispatch")
        parts (if known (-fnth spec 13) false)
        rng? (-val-eq cursor "range")
        gen? (-val-eq cursor "gen")
        ra-t (-f1-t "ra" k)
        re-t (-f1-t "re" k)
        gg-t (-f1-t "gg" k)
        gx-t (-f1-t "gx" k)
        gg (if gen? (-fnth parts 0) nil)
        gsym? (if gen? (or (reader-symbol? gg) (reader-keyword? gg)) false)
        gbeta (if gen? (if gsym? false (not (nil? (-f1-beta gg 1)))) false)
        gtemp? (if gen? (if gsym? false (not gbeta)) false)
        gx0 (if gen? (-fnth parts 1) nil)
        ;; the source's own bindings, made where X was: the door chain's [s X]; a range's bound parts, A before E; an
        ;; iterate's G (unless written in place or inlined) before its X0 (unless a number literal)
        src (cond
              rng? (let [b0 (if (-val-eq (-fnth parts 4) "lit") (-acc0) (-acc2 ra-t (-fnth parts 0)))]
                     (-make-vector (if (or (-val-eq (-fnth parts 3) "inf") (-val-eq (-fnth parts 5) "lit"))
                                     b0
                                     (-acc-push (-acc-push b0 re-t) (-fnth parts 1)))))
              gen? (let [b0 (if gtemp? (-acc2 gg-t gg) (-acc0))]
                     (-make-vector (if (number? gx0) b0 (-acc-push (-acc-push b0 gx-t) gx0))))
              :else (-vec2 s-t (-f1-source x)))
        ;; THE MAP READ IN PLACE (above -f1-sym-is?): the spec's [14]; nil when the arm cannot be written
        kv-mark (if (> (vs.form-runtime/formCount spec) 14) (-fnth spec 14) false)
        kv-arm (if (or (-val-eq kv-mark true) (-val-eq kv-mark "lib"))
                 (if (or rng? gen? two) nil (-f1-kv-arm kinds allf (-fnth views 0) betas k init-t s-t))
                 nil)
        ;; the door chain, F1's site: built only for a source the analyzer does not know
        arms0 (if (or rng? gen?)
               false
               (-list4 (-sym "if") (-list2 (vs.reader-host/sym "rt-indexed?" "vs.core") s-t)
                       (-f1-arm2 site-cx s-t init-t)
                       (-list3 (-sym "let") (-vec2 rp-t (-list2 (vs.reader-host/sym "rt-range-parts" "vs.core") s-t))
                               (-list4 (-sym "if") rp-t
                                       (-f1-armc site-cx rp-t init-t)
                                       (-f1-arm3 site-cx s-t init-t)))))
        ;; "lib" (analyzer.vs pl-stepless-kv?: a step-less reduce the map read alone made a site): any other source is
        ;; core's (reduce F INIT s), as it was before; so is the whole site when the arm could not be written (no arm 1)
        lib? (-val-eq kv-mark "lib")
        lib (if lib? (-list4 (-core-sym "reduce") (-fnth (-fnth views 0) 0) init-t s-t) nil)
        arms (cond
               (nil? kv-arm) (if lib? lib arms0)
               :else (-list4 (-sym "if") (-list2 (vs.reader-host/sym "prog-h-kv-map?" "vs.core") s-t) kv-arm
                             (if lib? lib arms0)))
        has-helper (if (or two (> (vs.form-runtime/formCount sts) 0) rng? gen? lib?) false (reader-symbol? helper))
        lp-t (-f1-t "lp" k)
        fold (cond
               rng? (-f1-armr site-cx parts ra-t re-t init-t)
               gen? (-f1-armg site-cx (if gtemp? gg-t gg) gbeta (if (number? gx0) gx0 gx-t) init-t)
               has-helper
               (-list3 (-sym "let") (-vec2 lp-t (-list2 (vs.reader-host/sym "prog-h-line-parts" "vs.core") s-t))
                       (-list4 (-sym "if") lp-t
                               (-make-list (-acc-into (-acc3 helper lp-t init-t) (-fnth views 5)))
                               arms))
               :else arms)
        r-t (-f1-t "r" k)
        body (if (if (-val-eq mode "transduce") (not (or vsink? osink?)) false)
               (-list3 (-sym "let") (-vec2 r-t fold) (-f1-apply (-fnth (-fnth views 0) 0) false (-vec1 r-t)))
               fold)
        ;; THE OWNED SINK (above): the builder in INIT's place; sized, bound after the source (a dispatch site's s)
        acc-new (-list1 (vs.reader-host/sym "rt-accnew" "vs.core"))
        late? (if (-val-eq sink "vector-sized") (not (or rng? gen?)) false)
        init2 (if vsink? (if late? 0 acc-new) init)
        binds0 (-f1-bindings mode (-fnth views 2) init-t init2 src)
        binds (if late?
                (-make-vector (-acc-push (-acc-push (-acc-into (-acc0) binds0) init-t)
                                         (-list4 (-sym "if") (-list2 (-core-sym "counted?") s-t)
                                                 (-list2 (vs.reader-host/sym "rt-acc-sized" "vs.core") (-list2 (-core-sym "count") s-t))
                                                 acc-new)))
                binds0)
        ;; THE TAKE THAT IS NOT POSITIVE (above -f1-take-test): the loop, or core's transduce over the same parts
        tk (if (-val-eq mode "transduce") (-f1-take-test kinds allf (-fnth views 0)) false)
        body2 (if tk
                (-list4 (-sym "if") tk body
                        (-f1-lib kinds (-fnth views 0) init-t
                                 (cond
                                   rng? (-f1-range-form parts ra-t re-t)
                                   gen? (-list3 (-core-sym "iterate") (if gtemp? gg-t gg) (if (number? gx0) gx0 gx-t))
                                   :else s-t)))
                body)
        ;; a known cursor whose parts all stand in place, a literal INIT and no fn temp: nothing to bind, the loop alone
        site (if (= (vs.form-runtime/formCount binds) 0) body2 (-list3 (-sym "let") binds body2))
        exps (if bodies (-f1-expansions bodies (vs.form-runtime/formCount kinds)) nil)
        hcx (-make-vector (-acc-push (-acc-push (-acc-push (-acc-push (-acc-push (-acc0) kinds) (-fnth views 3))
                                                     (-make-vector (loop [j 0 acc (-acc0)] (if (< j n) (recur (+ j 1) (-acc-push acc false)) acc)))) k)
                                (if exps exps (-make-vector (loop [j 0 acc (-acc0)] (if (< j n) (recur (+ j 1) (-acc-push acc false)) acc))))))
        hdef (if has-helper
               (-f1-helper hcx helper (-fnth views 4))
               false)]
    (-vec2 site hdef)))

(declare inferPurity)

(def f6-mode (atom 0))

(defn f6-on? []
  (let [m (deref f6-mode)]
    (if (= m 0)
      (let [b (not (= (System/getenv "VS_F6") "0"))]
        (reset! f6-mode (if b 2 1))
        b)
      (= m 2))))

(defn f6-sym-named? [f nm]
  (or (sym-named? f nm) (-val-eq f (vs.reader-host/sym nm "clojure.core"))))

(defn f6-combiner-op [f]
  (cond
    (f6-sym-named? f "+") "add"
    (f6-sym-named? f "*") "mul"
    (f6-sym-named? f "min") "min"
    (f6-sym-named? f "max") "max"
    (f6-sym-named? f "conj") "conj"
    :else nil))

(defn f6-long-lit [x]
  (if (vs.form-runtime/isNumberForm x)
    (if (= (vs.core/rt-litkind x) 0) x js/undefined)
    js/undefined))

(defn f6-abs [x]
  (if (< x 0) (- 0 x) x))

;; A fn form the classifier takes as pure: a bare or clojure.core symbol of this roster (total, effect-free core fns).
;; The purity walk is not asked here: it reads a form's fusion flags through -obj's (.-length kvs), and that read
;; traps in this builder — MEASURED 2026-11-14 on pair 2acb8a66: `(def b (reduce ^{:combiner +} + 0 (range 100000)))`
;; stopped the compile with `unreachable` under f6-src-inline? -> the purity entry -> purity-infer -> readFusionFlags
;; -> -obj -> leg:host.property-get -> flen. A fn outside the roster is refused: the site runs as written.
(defn- -f6-pure-fn? [f]
  (if (f6-sym-named? f "inc") true
    (if (f6-sym-named? f "dec") true
      (if (f6-sym-named? f "+") true
        (if (f6-sym-named? f "*") true
          (if (f6-sym-named? f "-") true
            (if (f6-sym-named? f "min") true
              (if (f6-sym-named? f "max") true
                (if (f6-sym-named? f "identity") true
                  (if (f6-sym-named? f "odd?") true
                    (if (f6-sym-named? f "even?") true
                      (if (f6-sym-named? f "pos?") true
                        (if (f6-sym-named? f "neg?") true
                          (if (f6-sym-named? f "zero?") true
                            (f6-sym-named? f "conj")))))))))))))))

;; quot and max, spelled over + - * < > only. MEASURED 2026-11-14 on pair 1f029f78: a `quot` call compiled into this
;; namespace is not served — `VS_F5=0 vs compile` of main's vanilla_1brc.vs stops at `X 2 0 1505 quot`, from
;; -f1-let-covered?'s evenness test (the one other quot in this file) — and `max` is used nowhere else here.
;; -f6-quot: floor(a / b) for a >= 0 and b > 0, by doubling (k the largest power of two with k·b <= r, each round).
(defn- -f6-quot [a b]
  (loop [q 0
         r a]
    (if (< r b)
      q
      (let [k (loop [d b
                     k 1]
                (if (<= d (- r d)) (recur (+ d d) (+ k k)) k))]
        (recur (+ q k) (- r (* k b)))))))

(defn- -f6-max [a b] (if (> a b) a b))

;; (range a), (range a b) or (range a b c) with every argument a Long literal: a source nothing else reaches and no
;; evaluation changes — the one call shape f6-src-inline? takes without asking purity (above)
(defn- -f6-range-lits? [src]
  (if (f6-sym-named? (-fnth src 0) "range")
    (let [n (vs.form-runtime/formCount src)]
      (if (if (< n 2) true (> n 4))
        false
        (loop [i 1]
          (if (< i n)
            (if (-defined? (f6-long-lit (-fnth src i))) (recur (+ i 1)) false)
            true))))
    false))

(defn f6-range-proof [op src]
  (if (and (vs.form-runtime/isList src) (f6-sym-named? (-fnth src 0) "range"))
    (let [n (vs.form-runtime/formCount src)
          a (if (>= n 2) (f6-long-lit (-fnth src 1)) js/undefined)
          b (if (>= n 3) (f6-long-lit (-fnth src 2)) js/undefined)
          s (if (>= n 4) (f6-long-lit (-fnth src 3)) 1)]
      (if (or (not (-defined? a)) (and (>= n 3) (not (-defined? b)))
              (and (>= n 4) (not (-defined? s))))
        false
        (let [lo (if (>= n 3) a 0)
              hi (if (>= n 3) b a)
              st (if (>= n 4) s 1)]
          (if (= st 0)
            false
            (let [m (-f6-max (f6-abs lo) (f6-abs hi))
                  cnt (+ (f6-abs (- hi lo)) 1)]
              (if (-val-eq op "add")
                (<= m (-f6-quot 1152921504606846976 cnt))
                (if (<= m 1)
                  true
                  (if (>= cnt 61)
                    false
                    (loop [i 0
                           acc 1]
                      (if (< i cnt)
                        (if (<= acc (-f6-quot 1152921504606846976 m))
                          (recur (+ i 1) (* acc m))
                          false)
                        true))))))))))
    false))

(defn f6-vector-proof [op src]
  (if (vs.form-runtime/isVector src)
    (let [n (vs.form-runtime/formCount src)]
      (loop [i 0
             m 0
             ok true]
        (if (< i n)
          (let [v (f6-long-lit (-fnth src i))]
            (if (-defined? v)
              (recur (+ i 1) (-f6-max m (f6-abs v)) ok)
              (recur (+ i 1) m false)))
          (if (not ok)
            false
            (if (-val-eq op "add")
              (if (= n 0) true (<= m (-f6-quot 1152921504606846976 n)))
              (if (<= m 1)
                true
                (if (>= n 61)
                  false
                  (loop [j 0
                         acc 1]
                    (if (< j n)
                      (if (<= acc (-f6-quot 1152921504606846976 m))
                        (recur (+ j 1) (* acc m))
                        false)
                      true)))))))))
    false))

(defn f6-lattice [op src]
  (cond
    (and (vs.form-runtime/isList src) (f6-sym-named? (-fnth src 0) "range"))
    (f6-range-proof op src) (vs.form-runtime/isVector src)
    (f6-vector-proof op src) :else
    false))

(defn f6-reduced-scan [form depth]
  (cond
    (reader-symbol? form) (f6-sym-named? form "reduced")
    (or (vs.form-runtime/isList form) (vs.form-runtime/isVector form)
        (form-map? form) (vs.reader-host/isSet form))
    (if (< depth 64)
      (let [n (vs.form-runtime/formCount form)]
        (loop [i 0]
          (if (< i n)
            (if (f6-reduced-scan (-fnth form i) (+ depth 1))
              true
              (recur (+ i 1)))
            false)))
      true)
    :else false))

(defn f6-stage-veto [stage]
  (if (vs.form-runtime/isList stage)
    (let [h (-fnth stage 0)]
      (cond
        (f6-sym-named? h "take") true
        (f6-sym-named? h "take-while") true
        (f6-sym-named? h "halt-when") true
        (f6-sym-named? h "comp")
        (let [n (vs.form-runtime/formCount stage)]
          (loop [i 1]
            (if (< i n)
              (if (f6-stage-veto (-fnth stage i)) true (recur (+ i 1)))
              false)))
        :else false))
    false))

(defn f6-xf-veto [xf]
  (if (nil? xf) false (f6-stage-veto xf)))

(defn f6-xf-bounds-ok [xf]
  (cond
    (nil? xf) true
    (vs.form-runtime/isList xf)
    (let [h (-fnth xf 0)]
      (cond
        (f6-sym-named? h "filter") true
        (f6-sym-named? h "remove") true
        (f6-sym-named? h "comp")
        (let [n (vs.form-runtime/formCount xf)]
          (loop [i 1]
            (if (< i n)
              (if (f6-xf-bounds-ok (-fnth xf i)) (recur (+ i 1)) false)
              true)))
        :else false))
    :else false))

(defn f6-hint [form]
  ;; the ^{:combiner C} hint's value form, or nil. A symbol's reader metadata is kept in the reader's side table and
  ;; read as its meta FORM (vs.core/rt-reader-meta-form, -agg-sym-meta's channel); a collection form carries _meta.
  ;; MEASURED 2026-11-14 (dev image 9fe98806, the walk's own form of (reduce ^{:combiner +} + 0 (range 100000))):
  ;; (-js-get rf "_meta") on the reducer symbol answers nothing, the analyzer's reader-symbol-meta-form the map
  ;; {:combiner +} — so no hinted reduce was ever classified (pair 23818e80 under vs-mesh, 4 workers: the hinted
  ;; reduce bumps neither dispatch counter, (fold + v) spawns 4). The canonical list (rt-reduce CTX SRC XF RF INIT)
  ;; built for the classifier carries no _meta of its own when its rf is a symbol: its hint is its rf's.
  (let [m0 (if (reader-symbol? form)
             (vs.core/rt-reader-meta-form form)
             (if (-js-obj? form) (-js-get form "_meta") nil))
        m (if (and (-truthy? m0) (form-map? m0))
            m0
            (if (and (vs.form-runtime/isList form)
                     (= (vs.form-runtime/formCount form) 6)
                     (reader-symbol? (-fnth form 4)))
              (vs.core/rt-reader-meta-form (-fnth form 4))
              nil))]
    (if (and (-truthy? m) (form-map? m))
      (let [n (vs.form-runtime/formCount m)]
        (loop [i 0]
          (if (< i (- n 1))
            (if (-kw-is? (-fnth m i) "combiner")
              (-fnth m (+ i 1))
              (recur (+ i 2)))
            nil)))
      nil)))

(defn f6-stage-recipe [stage]
  (if (vs.form-runtime/isList stage)
    (let [h (-fnth stage 0)]
      (cond
        (f6-sym-named? h "map") "stateless"
        (f6-sym-named? h "filter") "stateless"
        (f6-sym-named? h "remove") "stateless"
        (f6-sym-named? h "keep") "stateless"
        (f6-sym-named? h "mapcat") "stateless"
        (f6-sym-named? h "dedupe") "split-merge"
        (f6-sym-named? h "distinct") "split-merge"
        (f6-sym-named? h "comp")
        (let [n (vs.form-runtime/formCount stage)]
          (loop [i 1
                 r "stateless"]
            (if (< i n)
              (let [sr (f6-stage-recipe (-fnth stage i))]
                (cond
                  (-val-eq sr "sequential") "sequential"
                  (-val-eq sr "split-merge") (recur (+ i 1) "split-merge")
                  :else (recur (+ i 1) r)))
              r)))
        :else "sequential"))
    "sequential"))

(defn f6-xf-recipe [xf]
  (if (nil? xf) "stateless" (f6-stage-recipe xf)))

(defn f6-combiner-decision [xf rf src hint]
  (let [hint-op (if hint (f6-combiner-op hint) nil)
        rf-op (f6-combiner-op rf)]
    (cond
      ;; a hint naming a non-table combiner refuses the site
      (and hint (nil? hint-op)) nil
      ;; no hint and a non-table reducer: nothing regroups it
      (and (nil? hint) (nil? rf-op)) nil
      ;; hint and reducer are different table ops: no contract
      (and hint rf-op (not (-val-eq hint-op rf-op))) nil
      ;; hint with a non-table reducer: purity is still proven
      (and hint (nil? rf-op)
           (not (and (-f6-pure-fn? rf)
                     (not (f6-reduced-scan rf 0)))))
      nil :else
      (let [op (if hint hint-op rf-op)
            c (if hint hint rf)]
        (if (or (-val-eq op "add") (-val-eq op "mul"))
          (if (and (f6-xf-bounds-ok xf) (f6-lattice op src)) c nil)
          c)))))

(defn f6-stage-purity [stage]
  (let [h (-fnth stage 0)]
    (cond
      (f6-sym-named? h "comp")
      (let [n (vs.form-runtime/formCount stage)]
        (loop [i 1]
          (if (< i n)
            (if (f6-stage-purity (-fnth stage i)) (recur (+ i 1)) false)
            true)))
      (or (f6-sym-named? h "map") (f6-sym-named? h "filter")
          (f6-sym-named? h "remove") (f6-sym-named? h "keep")
          (f6-sym-named? h "mapcat"))
      (-f6-pure-fn? (-fnth stage 1)) :else
      false)))

(defn f6-xf-purity [xf]
  (if (nil? xf) true (f6-stage-purity xf)))

(defn f6-src-inline? [src]
  (cond
    (vs.form-runtime/isVector src) true
    (analyzer-string? src) true
    (vs.form-runtime/isList src)
    (let [h (-fnth src 0)
          n (vs.form-runtime/formCount src)]
      (cond
        (or (f6-sym-named? h "var") (f6-sym-named? h "var-get")
            (f6-sym-named? h "deref") (f6-sym-named? h "quote"))
        false
        (or (f6-sym-named? h "map") (f6-sym-named? h "filter")
            (f6-sym-named? h "remove") (f6-sym-named? h "keep")
            (f6-sym-named? h "mapcat") (f6-sym-named? h "sequence")
            (f6-sym-named? h "eduction") (f6-sym-named? h "take")
            (f6-sym-named? h "drop"))
        (f6-src-inline? (-fnth src (- n 1))) :else
        (-f6-range-lits? src)))
    :else false))

(defn f6-src-decompose [src]
  (if (vs.form-runtime/isList src)
    (let [h (-fnth src 0)]
      (if (and (or (f6-sym-named? h "sequence") (f6-sym-named? h "eduction"))
               (= (vs.form-runtime/formCount src) 3))
        (-vec2 (-fnth src 1) (-fnth src 2))
        nil))
    nil))

;; D41 (W8 §6): the five combiner ops do not share one seeding. `fold` seeds its combine from
;; (combinef) — the 0-arity call — so a fused site's combiner must answer the op's identity at
;; 0-arity and merge a partial at 2-arity by applying the op. add/mul already do (their own
;; 0-arity IS the identity in this core) and keep the bare name; min/max have no 0-arity, and
;; conj's merge must append the partial's elements in order, never the partial as one element.
;; One emission-side table; the fold engine and its rerun thunk are untouched.
(defn- -f6-two62 [] (-list3 (-sym "bit-shift-left") 1 62))

(defn f6-seed-form [op]
  (cond (-val-eq op "add") 0
        (-val-eq op "mul") 1
        ;; Long/MAX_VALUE and Long/MIN_VALUE as forms the PROGRAM evaluates, from 2^62: a Long literal past 2^53
        ;; written in this file arrives rounded — MEASURED 2026-11-14 on pair 2acb8a66, (vs.macros/f6-seed-form "min")
        ;; called from a program answered 9223372036854776000
        (-val-eq op "min") (-list3 (-sym "+") (-list3 (-sym "-") (-f6-two62) 1) (-f6-two62))
        (-val-eq op "max") (-list3 (-sym "-") (-list3 (-sym "-") 0 (-f6-two62)) (-f6-two62))
        (-val-eq op "conj") (-vec0)
        :else nil))

(defn f6-combiner-form [c]
  ;; c is the combiner SYMBOL whose op is one of the five (f6-combiner-decision guarantees it
  ;; wherever f6-emit is reached). Answers c itself for add/mul, else a two-arity fn form whose
  ;; 0-arity is the op's seed and whose 2-arity merges by the op (conj: reduce conj, in order).
  (let [op (f6-combiner-op c)]
    (if (or (-val-eq op "add") (-val-eq op "mul"))
      c
      (-list3 (-sym "fn")
              (-list2 (-vec0) (f6-seed-form op))
              (-list2 (-vec2 (-sym "a") (-sym "p"))
                      (if (-val-eq op "conj")
                        (-list4 (-sym "reduce") c (-sym "a") (-sym "p"))
                        (-list3 c (-sym "a") (-sym "p"))))))))

(defn f6-emit [c init rf src xf]
  (let [step (if (nil? xf) rf (-list2 xf rf))
        comb (f6-combiner-form c)]
    (-list3 comb init (-list4 (-sym "fold") comb step src))))

(defn f6-capture-sym [sym]
  (let [ns (reader-symbol-ns sym)
        nm (str (reader-symbol-name sym) "__f6cap")]
    (if (nil? ns) (-sym nm) (vs.reader-host/sym nm ns))))

(defn f6-identity-term [sym]
  (let [vg (vs.reader-host/sym "var-get" "clojure.core")
        vr (vs.reader-host/sym "var" "clojure.core")]
    (-list3 (-sym "identical?") (-list2 vg (-list2 vr sym))
            (-list2 vg (-list2 vr (f6-capture-sym sym))))))

(defn f6-identity-wrap [descriptor fused original]
  (let [roles [:step :combiner :wrapper :nf]
        terms (loop [i 0
                     acc (-acc0)]
                (if (< i 4)
                  (let [v (get descriptor (-fnth roles i) nil)]
                    (if (reader-symbol? v)
                      (recur (+ i 1) (-acc-push acc (f6-identity-term v)))
                      (recur (+ i 1) acc)))
                  (-make-vector acc)))]
    (if (= (vs.form-runtime/formCount terms) 0)
      fused
      (-list4 (-sym "if")
              (-make-list (loop [i 0
                                 acc (-acc-push (-acc0) (-sym "and"))]
                            (if (< i (vs.form-runtime/formCount terms))
                              (recur (+ i 1) (-acc-push acc (-fnth terms i)))
                              acc)))
              fused original))))

(defn f6-classify [form]
  (if (not (= (vs.form-runtime/formCount form) 6))
    form
    (let [ctx-form (-fnth form 1)
          ctx (if (reader-keyword? ctx-form) (.-name ctx-form) nil)
          src0 (-fnth form 2)
          xf0 (-fnth form 3)
          rf (-fnth form 4)
          init (-fnth form 5)
          xf (if (or (nil? xf0) (sym-named? xf0 "nil")) nil xf0)
          dec (if (nil? xf) (f6-src-decompose src0) nil)
          xf2 (if dec (-fnth dec 0) xf)
          src (if dec (-fnth dec 1) src0)
          hint (f6-hint form)]
      (cond
        (nil? ctx) form
        (-val-eq ctx "run") form
        (f6-xf-veto xf2) form
        ;; the corrected fusion-safety rule: stage purity and
        ;; source unreachability, both required, neither implied
        ;; by consumption
        (not (f6-xf-purity xf2)) form
        (not (f6-src-inline? src)) form
        (and (-val-eq ctx "reduce") (nil? xf2) (nil? hint)) form
        (and (-val-eq ctx "transduce") (nil? (f6-combiner-op rf))) form
        ;; + and * are regrouped only inside the Long lattice (f6-lattice proves the SOURCE): a start value that is not a
        ;; Long literal — a Double, a var — would be added in another order than the written reduce adds it
        (and (or (-val-eq (f6-combiner-op (if hint hint rf)) "add") (-val-eq (f6-combiner-op (if hint hint rf)) "mul"))
             (not (-defined? (f6-long-lit init))))
        form
        (not (-val-eq (f6-xf-recipe xf2) "stateless")) form
        :else
        (let [c (f6-combiner-decision xf2 rf src hint)]
          (if (nil? c) form (f6-emit c init rf src xf2)))))))

;; ── F6 S1 — the pair-3 collation adapter ──
;; ENGINE coded this arm against C-14's sketch: a 1-ary agg-recognized?
;; answering a descriptor map, and a 1-ary agg-walk-form. The landed
;; C-14 surface is different: agg-recognise [site defs] answers
;; [kind refusal detail] over a site vector only the analyzer can
;; build (its noted-defs table, the unit's namespace, the form's macro
;; heads are analyzer state; a macros-side bridge is blocked —
;; PAIR3-PREP-REPORT §2.1 β). The S1 arm therefore lives analyzer-side:
;; f6-s1-top in analyzer.vs, inside agg-walk-top's result handling,
;; reusing that pass's single walk. What remains here is the form-level
;; machinery the glue calls: the descriptor over the landed detail,
;; the root-site shape tests, and the C-9 capture defn in F6's
;; spelling (the mirror of -agg-cap-defn).
;;
;; The descriptor: agg-recognise's detail [step-qname params key-sym
;; val-sym upd ini spec0 spec1 nf] exposes exactly ONE copied var for
;; a recognised site — the step/merge var (detail[0]). The S1 chunk
;; pipeline's vars are not copied by the lowering (the site's source
;; form evaluates at runtime, so redefinitions of them are seen
;; naturally); :nf in the detail is the value arity, a number, not a
;; var. f6-identity-wrap checks the vars the descriptor names.

(defn f6-descriptor [rf]
  {:step rf})

(defn f6-descriptor-u [rf hint]
  ;; HINTS (2026-11-14): the two-var descriptor for a user-combiner site (analyzer.vs
  ;; f6-route-u): f6-identity-wrap checks BOTH vars the emission reads by name — the
  ;; step rf and the combiner the hint names — so a redefinition of either after this
  ;; unit loads runs the site as written, S1's C-9 discipline over both roles.
  {:step rf :combiner hint})

(defn f6-site-rf [form]
  ;; the step symbol of a root (reduce rf init src) site, or of its
  ;; (persistent! (reduce …)) wrap; nil for any other root shape
  (if (and (vs.form-runtime/isList form)
           (> (vs.form-runtime/formCount form) 0))
    (let [h (-fnth form 0)]
      (cond
        (and (reader-symbol? h) (f6-sym-named? h "reduce")
             (= (vs.form-runtime/formCount form) 4))
        (-fnth form 1)
        (and (reader-symbol? h) (f6-sym-named? h "persistent!")
             (= (vs.form-runtime/formCount form) 2)
             (vs.form-runtime/isList (-fnth form 1))
             (> (vs.form-runtime/formCount (-fnth form 1)) 0)
             (reader-symbol? (-fnth (-fnth form 1) 0))
             (f6-sym-named? (-fnth (-fnth form 1) 0) "reduce")
             (= (vs.form-runtime/formCount (-fnth form 1)) 4))
        (-fnth (-fnth form 1) 1)
        :else nil))
    nil))

(defn f6-root-lowered? [w]
  ;; the walk answers a recognised root site as (no-fuse …), or
  ;; (persistent! (no-fuse …)) for the wrapped site
  (if (and (vs.form-runtime/isList w)
           (> (vs.form-runtime/formCount w) 0))
    (let [h (-fnth w 0)]
      (cond
        (and (reader-symbol? h) (f6-sym-named? h "no-fuse")) true
        (and (reader-symbol? h) (f6-sym-named? h "persistent!")
             (= (vs.form-runtime/formCount w) 2)
             (vs.form-runtime/isList (-fnth w 1))
             (> (vs.form-runtime/formCount (-fnth w 1)) 0)
             (reader-symbol? (-fnth (-fnth w 1) 0)))
        (f6-sym-named? (-fnth (-fnth w 1) 0) "no-fuse")
        :else false))
    false))

(defn f6-cap-defn [rf]
  ;; (def <step-name>__f6cap (deref (var <rf>))) — freezes the var's root at this point of the unit's load, read
  ;; the way f6-identity-term reads it (var-get). A symbol reference is another object than the var's root
  ;; (MEASURED 2026-11-09, -agg-cap-defn's note), so (def cap rf) failed the check on every call
  (-list3 (-sym "def") (-sym (str (reader-symbol-name rf) "__f6cap"))
          (-list2 (-core-sym "deref") (-list2 (-sym "var") rf))))

;; f6-walk-top stands ABOVE f6-produce (its only caller-shaped consumer besides the
;; walk itself): the mint session compiles in the records' dependency order, and a
;; reference from a new def to a later-compiled same-file def does not resolve
;; (measured on the Landing E mint, 2026-11-13). Moved here verbatim from below
;; f6-produce for that reason; its own callees all stand above this point.
(defn f6-walk-top [form]
  (cond
    (not (f6-on?)) form
    (not (vs.form-runtime/isList form)) form
    :else
    (let [h (-fnth form 0)]
      (cond
        (or (f6-sym-named? h "rt-reduce")
            (and (reader-symbol? h) (-val-eq (reader-symbol-ns h) "vs.core")
                 (-val-eq (reader-symbol-name h) "rt-reduce")))
        (f6-classify form) :else
        form))))

;; ── F6-P: the producer (W8 §4). F1's sites and AGG's root sites never present the
;; canonical list f6-classify matches — F1 carries a SPEC vector, AGG a walked body — so the
;; classifier had no caller-shaped input outside core's own printed forms. f6-produce rebuilds
;; the canonical list (rt-reduce CTX SRC XF RF INIT) from an F1 SPEC and offers it to
;; f6-walk-top; acceptance is the classifier's own verdict (it answers a different form), and
;; every refusal falls through to the site's existing lowering byte-for-byte.
(defn f6-xf-stage-spell [kind fn]
  ;; one stage of the descriptor, spelled as the canonical XF language spells it (the inverse
  ;; reading of f6-stage-recipe's table; kind 19 is the stage fn itself). nil = unspellable.
  ;; HINTS (2026-11-14): the F1 SPEC's kinds are stage NAMES — f1-step-kind (analyzer.vs) answers
  ;; the head's reader-symbol-name, a string — never the numbers this table first tested, so every
  ;; string kind fell to :else and f6-produce refused every site (fermi STATUS, build 5's note,
  ;; re-derived at the pair-6 pin: the kind domain is exactly {"map" "filter" "remove" "keep"},
  ;; both f1-site arms). The string arms stand first; the numeric arms are kept for any caller
  ;; still spelling kinds in the older integer dialect (none at this pin — f1-emit is the only
  ;; caller of f6-produce, and it forwards f1-step-kind's strings).
  (cond (-val-eq kind "map")    (-list2 (-sym "map") fn)
        (-val-eq kind "filter") (-list2 (-sym "filter") fn)
        (-val-eq kind "remove") (-list2 (-sym "remove") fn)
        (-val-eq kind "keep")   (-list2 (-sym "keep") fn)
        (= kind 1)  (-list2 (-sym "map") fn)
        (= kind 2)  (-list2 (-sym "filter") fn)
        (= kind 3)  (-list2 (-sym "remove") fn)
        (= kind 4)  (-list2 (-sym "take") fn)
        (= kind 5)  (-list2 (-sym "drop") fn)
        (= kind 6)  (-list2 (-sym "keep") fn)
        (= kind 7)  (-list2 (-sym "mapcat") fn)
        (= kind 8)  (-list2 (-sym "take-while") fn)
        (= kind 9)  (-list2 (-sym "drop-while") fn)
        (= kind 11) (-list2 (-sym "partition-all") fn)
        (= kind 12) (-list2 (-sym "map-indexed") fn)
        (= kind 13) (-list2 (-sym "take-nth") fn)
        (= kind 14) (-list2 (-sym "interpose") fn)
        (= kind 15) (-list2 (-sym "partition-by") fn)
        (= kind 16) (-list1 (-sym "dedupe"))
        (= kind 17) (-list1 (-sym "distinct"))
        (= kind 18) (-list2 (-sym "keep-indexed") fn)
        (= kind 19) fn
        :else nil))

(defn f6-xf-spell [kinds fns]
  ;; the composed descriptor in meet order: zero stages answers :none, one stage the stage
  ;; itself, more the (comp …) descriptor list — the spelling canonical_form_test pins.
  ;; :refuse when any stage is unspellable.
  (let [n (vs.form-runtime/formCount kinds)]
    (if (= n 0)
      "none"
      (loop [i 0 acc (-acc0) only nil]
        (if (< i n)
          (let [s (f6-xf-stage-spell (-fnth kinds i) (-fnth fns i))]
            (if (nil? s)
              "refuse"
              (recur (+ i 1) (-acc-push acc s) s)))
          (if (= n 1)
            only
            (-make-list (-acc-into (-acc1 (-sym "comp")) acc))))))))

(defn f6-produce [spec walked meta]
  ;; spec: F1's SPEC vector [mode f init kinds fns x direct k helper]; walked: the walked
  ;; parts [mode f init kinds fns x]; meta: the site form's _meta, the combiner hint's
  ;; channel (a hint spelled on the call form is copied onto the canonical list here; the
  ;; rf's own _meta is the fallback). Answers the fused form, or nil (refusal — the caller
  ;; lowers as today).
  (let [mode (-fnth spec 0)
        rf (-fnth walked 1)
        init (-fnth walked 2)
        kinds (-fnth spec 3)
        fns (-fnth spec 4)
        src (-fnth walked 5)
        xf (f6-xf-spell kinds fns)]
    (if (or (nil? xf) (-val-eq xf "refuse"))
      nil
      (let [form (-list6 (-sym "rt-reduce") (-kw mode) src
                         (if (-val-eq xf "none") nil xf)
                         rf init)
            m (if (nil? meta) (if (-js-obj? rf) (-js-get rf "_meta") nil) meta)]
        (if (nil? m) nil (-obj-set form "_meta" m))
        (let [out (f6-walk-top form)]
          (if (-strict-eq out form)
            nil
            out))))))

(defn f6-source-reduce-fused [node]
  ;; Landing E completion (W8 S4.2): a SOURCE-level (reduce rf init src) whose
  ;; rf carries the ^{:combiner ...} hint never becomes an F1 SPEC at this pin
  ;; (f1-site builds SPECs only for chained sources and inline-step
  ;; transduces), so f6-classify never sees it and the hinted site runs
  ;; serially -- measured: (reduce ^{:combiner +} + 0 (range 100000)) bumps
  ;; neither par counter. Spell the canonical list exactly as f6-produce
  ;; spells it (the rf's _meta is the hint's channel, transferred here) and
  ;; offer it to f6-walk-top; nil on refusal, the fused form on acceptance.
  (let [rf (-fnth node 1)
        init (-fnth node 2)
        src (-fnth node 3)
        form (-list6 (-sym "rt-reduce") (-kw "reduce") src nil rf init)
        m (if (-js-obj? rf) (-js-get rf "_meta") nil)]
    (if (nil? m) nil (-obj-set form "_meta" m))
    (let [out (f6-walk-top form)]
      (if (-strict-eq out form)
        nil
        out))))

(declare inferPurity)



;; ── M08 · clojure.test (deftest / testing / is / are / when-var-exists /
;;    p/thrown?) ───────────────────────────────────────────────────────
;;
;; The clojure.test macros, expanded natively. 150-odd `.vs` files in
;; this repo carry `(deftest …)`; the expansions were checked byte-equal
;; (after temp canonicalization) over a synthetic battery and over every
;; real invocation in those files.
;;
;; `is` mints temps from the MACROSTATE atom via `m-gensym` (prefix +
;; post-incremented global counter) — not the per-expansion-from-0
;; scheme the rest of this file uses.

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
;; runner sees deftest as eager evaluation.
(defn deftest-core [name body]
  (if (reader-symbol? name)
    (-make-list (-form-into (-vec2 (-sym "do")
                  (-list3 (-sym "def") name true)) body))
    (-make-list (-acc-into (-acc1 (-sym "do")) body))))
(defn expand-deftest [name & body] (deftest-core name body))

;; (testing msg & body) → (do & body). The msg is documentation only and
;; is discarded.
(defn testing-core [_msg body]
  (-make-list (-acc-into (-acc1 (-sym "do")) body)))
(defn expand-testing [_msg & body] (testing-core _msg body))

;; the p/thrown? body over a JS array, so `is`'s thrown? arm can reach it
;; without an apply bridge.
(defn m08-thrown-body [c body]
  (let [run   (-make-list (-acc-push (-acc-into (-acc1 (-sym "do")) body)
                                     (-list2 (-sym "report-fail!") "Expected exception but none thrown")))
        taken (-list4 (-sym "catch") c (-sym "e__thrown") (-list1 (-sym "report-pass!")))]
    (if (not (reader-symbol? c))   ;; :default — `-kw`'s keyword, whatever its representation
      (-list3 (-sym "try") run taken)
      ;; an exception of another class: Clojure's `is` reports it (an :error) and the run goes on — here a FAIL
      (-list4 (-sym "try") run taken
        (-list4 (-sym "catch") (-kw "default") (-sym "e__thrown")
          (-list2 (-sym "report-fail!")
            (str "Expected " (if (nil? (reader-symbol-ns c)) "" (str (reader-symbol-ns c) "/")) (reader-symbol-name c)
                 " but another exception was thrown")))))))

;; (p/thrown? & body) — the throw IS the success path.
(defn expand-p-thrown [& body]
  (m08-thrown-body (-kw "default") body))

;; is-arm 1 — (is (= expected actual)): bind both, compare, print both on
;; failure.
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
;;
(defn m08-is-pred [form msg]
  (let [pred    (-fnth form 0)
        arg     (-fnth form 1)
        v-sym   (m-gensym "val__")
        ;; failstr with a msg is
        ;;   (str msg "\n  expected: (" (name 'pred) " " (pr-str v) ") to be truthy")
        ;; — seven elements, built as `-acc5` plus two `-acc-push`es rather
        ;; than one seven-operand accumulator call: a call of more than six
        ;; operands rides a host leg on the native target, so no call here
        ;; exceeds six operands. Element order is the five, then the
        ;; pr-str, then the closing text.
        ;; Without a msg it is the six-element
        ;;   (str "FAIL: (" (str 'pred) " " (pr-str v) ")").
        ;;
        failstr (if (-truthy? msg)
                  (-make-list
                    (-acc-push
                      (-acc-push
                        ;; `(name (quote pred))` is ONE element — the call.
                        ;; As two elements (the `name` fn VALUE, then the
                        ;; quoted symbol) str would print the fn itself
                        ;; (source text in JS; a trap on the native target).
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

;; is-arm 3 — generic truthiness.
(defn m08-is-truthy [form msg]
  (m08-report form
    (if (-truthy? msg)
      (-list4 (-sym "str") msg "\n  form: " (m08-pr-str (m08-quote form)))
      (-list3 (-sym "str") "FAIL: " (m08-pr-str (m08-quote form))))))

;; a list form of length >= 2 whose head is the symbol `thrown?`, either
;; unqualified or `p`-qualified (the ns test is `!headNs || headNs ===
;; 'p'`).
(defn m08-thrown-head? [form]
  (and (vs.form-runtime/isList form)
       (>= (vs.form-runtime/formCount form) 2)
       (reader-symbol? (-fnth form 0))
       (-val-eq (reader-symbol-name (-fnth form 0)) "thrown?")
       (let [hns (reader-symbol-ns (-fnth form 0))]
         (or (nil? hns) (-val-eq hns "p")))))

;; a list form of length n whose head is the unqualified-or-any-ns symbol
;; named nm (the `=` and pred arms test name only, not ns)
(defn m08-head-named? [form n nm]
  (and (vs.form-runtime/isList form)
       (-val-eq (vs.form-runtime/formCount form) n)
       (reader-symbol? (-fnth form 0))
       (-val-eq (reader-symbol-name (-fnth form 0)) nm)))

;; the operands of a thrown? form that its body runs. clojure.test's
;; `(thrown? c body…)` names c, the CLASS to catch — never an expression:
;; `is` catches that class (UP1 A3, catch by class; Clojure's assert-expr),
;; and an exception of another class is a FAIL (Clojure's `is` reports it as
;; an error), so a symbol in c's place is not evaluated (sim-fixes-3 F15: a
;; class symbol evaluated as a value is a symbol no def binds, which the
;; compiler now refuses — `(thrown? Exception …)` is 25 suite assertions).
;; `(p/thrown? body…)` has no class: every operand runs.
(defn m08-thrown-operands [form]
  (if (and (nil? (reader-symbol-ns (-fnth form 0)))
           (reader-symbol? (-fnth form 1)))
    (-tail-of form 2)
    (-tail-of form 1)))

;; (is (thrown-with-msg? c re body…)) — clojure.test's assert-expr: an exception of class c whose message re-find's re
;; passes, one of class c whose message does not match fails, as does no exception or one of another class (UP1 finish
;; unit 3: MEASURED before, `thrown-with-msg?` was analyzed as a call of an unresolved name — fin_u3_multimethods_test
;; walled, `Unable to resolve symbol: thrown-with-msg?`)
(defn m08-thrown-msg-head? [form]
  (and (vs.form-runtime/isList form)
       (>= (vs.form-runtime/formCount form) 4)
       (reader-symbol? (-fnth form 0))
       (-val-eq (reader-symbol-name (-fnth form 0)) "thrown-with-msg?")
       (reader-symbol? (-fnth form 1))))
(defn m08-thrown-msg-body [form]
  (let [c (-fnth form 1)
        e (-sym "e__thrown")
        m (-sym "m__thrown")
        run (-make-list (-acc-push (-acc-into (-acc1 (-sym "do")) (-tail-of form 3))
                                   (-list2 (-sym "report-fail!") "Expected exception but none thrown")))
        hit (-list3 (-sym "let") (-vec2 m (-list2 (-sym "ex-message") e))
              (-list4 (-sym "if") (-list3 (-sym "and") m (-list3 (-sym "re-find") (-fnth form 2) m))
                (-list1 (-sym "report-pass!"))
                (-list2 (-sym "report-fail!") (-list3 (-sym "str") "Expected a message matching the pattern, got: " (m08-pr-str m)))))]
    (-list4 (-sym "try") run
      (-list4 (-sym "catch") c e hit)
      (-list4 (-sym "catch") (-kw "default") e
        (-list2 (-sym "report-fail!")
          (str "Expected " (if (nil? (reader-symbol-ns c)) "" (str (reader-symbol-ns c) "/")) (reader-symbol-name c)
               " but another exception was thrown"))))))
;; a throw while an `is` form evaluates is a failed assertion, not the end of the file
;; (register item 7, MD-8): unguarded, the throw escaped the file's run and the runner
;; walled the whole file — its passing assertions went uncounted. The expansion runs
;; under try/catch :default and the catch reports a FAIL whose text is marked ERROR:
;; and names the form and the exception's message, so the file's other assertions
;; still run and count. Clojure's clojure.test reports the same event as an :error;
;; this runner's contract is the two counters (report-pass! / report-fail!), so the
;; error is counted as a fail rather than given a third counter of its own.
;; The str call has five operands, so it is -list5: built with -list4 (as 50cbf1d62c wrote it) every `is` of every
;; deftest failed to expand — `X 2 0 … Wrong number of args (5) passed to a fn`, 562 of 577 suite files WALLED on
;; the merged tree and on main's own builder (M0, 2026-10-25, MEASURED; one deftest of one `is` reproduces it).
(defn m08-guard [expansion form]
  (-list3 (-sym "try")
    expansion
    (-list4 (-sym "catch") (-kw "default") (-sym "e__is")
      (-list2 (-sym "report-fail!")
        (-list5 (-sym "str") "ERROR: " (m08-pr-str (m08-quote form))
          " threw " (-list2 (-sym "ex-message") (-sym "e__is")))))))

;; (is form) / (is form msg). Arm order: thrown? first, then thrown-with-msg?, then (= a b),
;; then 2-element (pred x), then generic truthiness. The last three arms are guarded
;; (m08-guard): the wrap encloses each arm's whole expansion — the eq arm's let
;; bindings included, since the throw can come from evaluating expected or actual.
(defn expand-is [form msg]
  (if (m08-thrown-msg-head? form)
   (m08-thrown-msg-body form)
  (if (m08-thrown-head? form)
    (m08-thrown-body (if (and (nil? (reader-symbol-ns (-fnth form 0))) (reader-symbol? (-fnth form 1)))
                       (-fnth form 1)
                       (-kw "default"))
                     (m08-thrown-operands form))
    (if (m08-head-named? form 3 "=")
      (m08-guard (m08-is-eq form msg) form)
      (if (and (vs.form-runtime/isList form)
               (-val-eq (vs.form-runtime/formCount form) 2)
               (reader-symbol? (-fnth form 0)))
        (m08-guard (m08-is-pred form msg) form)
        (m08-guard (m08-is-truthy form msg) form))))))

;; index of nm in names, scanning from the END so a duplicated argv name
;; resolves to the LAST row slot — the same answer as a forward
;; `bindings[name] = group[j]` loop, where the last write stands.
;; -1 when absent.
(defn m08-row-index [names nm]
  (loop [j (- (vs.form-runtime/formCount names) 1)]
    (if (>= j 0)
      (if (-val-eq (-fnth names j) nm) j (recur (- j 1)))
      -1)))

;; postwalk substitution over a reader form, INCLUDING inside quote forms
;; (`(are [arg] (special-symbol? 'arg) …)` expects the row value
;; substituted into the `'arg` literal). Collections rebuild under their
;; own kind via -re-tag; without it a map or set child would come back
;; as a bare list.
;;
;; The `-defined?` guard is the `bindings[name] !== undefined` test, and
;; it is load-bearing twice: a row value of nil MUST substitute (null is
;; defined), and a SHORT trailing row must NOT (reading past the row's end
;; yields undefined, and the symbol is left alone).
;;
(defn m08-subst [form names row]
  (if (nil? form)
    form
    (if (reader-symbol? form)
      (let [j (m08-row-index names (reader-symbol-name form))]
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
;; then matches nothing)
(defn m08-arg-names [argv]
  (let [n (vs.form-runtime/formCount argv)]
    (loop [i 0 acc (-vec0)]
      (if (< i n)
        (recur (+ i 1)
               (arr-push acc (let [s (-fnth argv i)]
                               (if (reader-symbol? s) (reader-symbol-name s) nil))))
        acc))))

;; args[from .. from+n) as a JS array. A trailing short group stays short,
;; exactly like the JS `args.slice(i, i + n)`.
(defn m08-row-at [args from n]
  (let [total (vs.form-runtime/formCount args)]
    (loop [k 0 acc (-vec0)]
      (if (and (< k n) (< (+ from k) total))
        (recur (+ k 1) (arr-push acc (-fnth args (+ from k))))
        acc))))

;; ── UP1 FINISH unit 2: the macros of the namespaces the core carries (clojure.template · clojure.repl · clojure.pprint),
;; expanded by their qualified names — analyzer.vs `carried-macro-qname` reads a head spelled qualified (through an
;; alias) or referred bare as one of these ──
(defn carried-macro? [q]
  (cond
    (-val-eq q "clojure.template/do-template") true
    (-val-eq q "clojure.repl/doc") true                 (-val-eq q "clojure.repl/dir") true
    (-val-eq q "clojure.repl/source") true
    (-val-eq q "clojure.pprint/with-pprint-dispatch") true   (-val-eq q "clojure.pprint/pp") true
    (-val-eq q "clojure.pprint/formatter") true         (-val-eq q "clojure.pprint/formatter-out") true
    :else false))
;; (do-template argv expr values…) → (do expr′…): expr with argv's symbols replaced by each whole group of (count argv)
;; values — clojure.template's (postwalk-replace (zipmap argv group) expr) over (partition (count argv) values), so the
;; substitution reaches inside a quote and a trailing short group is dropped
(defn do-template-core [argv expr args]
  (let [n (vs.form-runtime/formCount argv)
        names (m08-arg-names argv)
        total (vs.form-runtime/formCount args)]
    (loop [i 0 acc (-acc1 (-sym "do"))]
      (if (and (> n 0) (<= (+ i n) total))
        (recur (+ i n) (-acc-push acc (m08-subst expr names (m08-row-at args i n))))
        (-make-list acc)))))
;; clojure.repl's doc / dir / source read their operand as a name, at run time (vs.core/prog-h-repl-*): (doc n) prints
;; n's documentation (a special form's, else its var's metadata), (dir ns) ns's public names, (source n) "Source not
;; found" — an artifact keeps no source text
(defn carried-repl-core [fname a]
  (-list2 (vs.reader-host/sym fname "vs.core") (-list2 (-sym "quote") (-fnth a 0))))
;; (with-pprint-dispatch f body…) → (let [pprint_dispatch__0 f] body…): f evaluated, body run (the pretty printer here
;; has the one simple dispatch); (pp) → (clojure.pprint/pprint *1); (formatter fmt) / (formatter-out fmt) → cl-format's
;; fns over fmt
(defn with-pprint-dispatch-core [f body]
  (-make-list (-acc-into (-acc2 (-sym "let") (-vec2 (tmp-sym "pprint_dispatch__" 0) f)) body)))

;; one are row: each argument form is bound ONCE to a fresh symbol and
;; the template is instantiated over those symbols — a side-effecting
;; argument expression runs once per row however often the template
;; mentions it (bind-once, Clojure's are contract as the mutable-fields
;; suite pins it). Pure textual splicing re-evaluates the argument at
;; every occurrence: (are [c] (do (.inc! c) (.inc! c) (= 2 (.get-n c)))
;; (CounterM. 0)) built a fresh counter per mention and read 0.
(defn are-row-core [expr names row i n]
  (let [gsyms (loop [j 0 acc (-vec0)]
                (if (< j n)
                  (recur (+ j 1) (arr-push acc (tmp-sym (str "are_arg__" i "_") j)))
                  acc))
        bindings (loop [j 0 acc (-vec0)]
                   (if (< j n)
                     (recur (+ j 1) (-form-conj2 acc (-fnth gsyms j) (-fnth row j)))
                     acc))]
    (-list3 (-sym "let") bindings
            (-list2 (-sym "is") (m08-subst expr names gsyms)))))

;; (are [names] expr & rows) — do-template style table test.
;; A non-vector argv returns nil.
(defn are-core [argv expr args]
  (if (not (vs.form-runtime/isVector argv))
    nil
    (let [n     (vs.form-runtime/formCount argv)
          names (m08-arg-names argv)
          total (vs.form-runtime/formCount args)
          tests (loop [i 0 acc (-vec0)]
                  (if (< i total)
                    (recur (+ i n)
                           (arr-push acc (are-row-core expr names (m08-row-at args i n) i n)))
                    acc))]
      (-make-list (-acc-into (-acc1 (-sym "do")) tests)))))
(defn expand-are [argv expr & args] (are-core argv expr args))

;; Vars CLJS (and therefore ValueScript) does not have, in a fixed
;; order. A `cond` over `-val-eq` rather than a module-level table: a
;; table `def` would be a var read from its own member and a JS-heap
;; array. This is the `strset-pred` shape the emitter lowers natively
;; (the shape `builtin-macro-name?` and analyzer.vs's `special-form?`
;; use).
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
;; of the missing set.
(defn when-var-exists-core [sym-arg body]
  (let [nm (if (reader-symbol? sym-arg) (reader-symbol-name sym-arg) nil)]
    (if (and (-truthy? nm) (-m08-missing-var? nm))
      nil
      (-make-list (-acc-into (-acc1 (-sym "do")) body)))))
(defn expand-when-var-exists [sym-arg & body] (when-var-exists-core sym-arg body))

;; ═══════════════════════════════════════════════════════════════════════
;; ── ANALYSIS HELPERS ──────────────────────────────────────────────────
;;
;; Everything below serves analysis rather than expanding a macro: the
;; purity inferer (inferPurity + PURE/IMPURE rosters), the auto-deftype
;; shape walker (shape-walk: a structure-aware walk; its shape-cache arms were deleted — no form sets
;; `opts "shapeCache"`, A-RECORDS 2026-10-31), the list / vector
;; constructors (makeList / makeVector), the fusion-flag metadata reader
;; (readFusionFlags), and the transducible-head roster
;; (`-transducible-head?` / `is-transducible?`).
;;
;; DATA CONTRACTS: readFusionFlags returns a plain JS object with only
;; present flags; inferPurity returns "pure"
;; | "impure" | "unknown".
;;
;; ═══════════════════════════════════════════════════════════════════════

;; ── list / vector constructors ────────────────────────────────────────

(defn makeList [arr] (-make-list arr))

(defn makeVector [arr] (-make-vector arr))

;; ── fusion-flag metadata reader ───────────────────────────────────────

;; The fusion-flag names, as a zero-arg member rather than a module-level
;; `def` (a var read from `flag-from-map` and `read-fusion-flags`, and a
;; JS-heap array).
(defn- -fusion-flag-names [] (-vec6 "pure" "impure" "fuse" "sequential" "no-fuse" "associative"))

;; merge flags present in `meta` (a {_type:'map'} flat array OR a plain JS
;; object) into the plain-object accumulator `out`, including the "symbol
;; keys are strings but never flag names" property of the marker-string
;; form model.
(defn flag-from-map [meta out]
  (if (not (-truthy? meta))
    out
    (if (form-map? meta)
      (let [n (vs.form-runtime/formCount meta)]
        (loop [i 0]
          (if (< i (- n 1))
            (do
              (let [k (-fnth meta i)
                    kname (if (reader-keyword? k)
                            (.-name k)
                            (if (analyzer-string? k) k nil))]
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
              (if (reader-symbol? nm)
                (let [m (vs.reader-host/symMeta nm)]
                  (if (-truthy? m) (flag-from-map m out) nil))
                nil))
            (let [idx (if (and (< 2 (vs.form-runtime/formCount form)) (analyzer-string? (-fnth form 2))) 3 2)]
              (if (and (< idx (vs.form-runtime/formCount form)) (form-map? (-fnth form idx)))
                (flag-from-map (-fnth form idx) out)
                nil))
            out))))))

;; ── purity inference (inferPurity and its helpers) ────────────────────

;; The pure-builtin name set, in a fixed order. `cond`-over-`-val-eq` for
;; the same two reasons as `-m08-missing-var?` above: no var read from its
;; own member, no JS-heap table.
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


;; The impure-builtin name set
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
;; `def` (a var read from `purity-infer`). The MACROSTATE atoms are the
;; only module-level defs, by design: they are the mutable state the
;; header describes.
;; A FRESH value per call is safe: the locals set is a value, never
;; mutated (see THE LOCALS SET IS A VALUE below).
(defn- -empty-locals [] (-vec0))

(defn purity-join [a b]
  (if (or (-val-eq a "impure") (-val-eq b "impure"))
    "impure"
    (if (or (-val-eq a "unknown") (-val-eq b "unknown")) "unknown" "pure")))

;; strip a leading namespace prefix (after the FIRST '/')
(defn bare-name [nm]
  (if (not (analyzer-string? nm))
    nm
    (let [i (.indexOf nm "/")]
      (if (< i 0) nm (.slice nm (+ i 1))))))

;; .method / Foo. / js/X — conservatively-impure interop shapes
(defn js-interop-sym? [nm]
  (if (or (not (analyzer-string? nm)) (-val-eq (.-length nm) 0))
    false
    (if (and (.startsWith nm ".") (> (.-length nm) 1))
      true
      (if (.endsWith nm ".")
        true
        (if (or (.startsWith nm "js/") (-val-eq nm "js")) true false)))))

;; THE LOCALS SET IS A VALUE. It is a FORM — a vector of names — built by
;; `-form-conj` and read by `-in-arr?` through the polymorphic accessors, so it
;; is a slab form on the slab targets and a `_type` array in the JS runtime, and it is
;; never mutated: a child scope is a NEW value returned by `add-binding-locals`
;; and threaded to the walk that needs it. A JS array copied with `.slice`
;; per scope would fail on a slab form (`TypeError: l0.slice is not a
;; function` at extend-locals, measured). `extend-locals` is the identity:
;; a value needs no copy.
(defn extend-locals [parent] parent)

;; add a binding TARGET (symbol / vector pattern / map destructure) to the
;; locals set. RETURNS the extended set.
(defn add-binding-locals [form locals]
  (if (reader-symbol? form)
    (-form-conj locals (reader-symbol-name form))
    (if (vs.form-runtime/isVector form)
      (let [n (vs.form-runtime/formCount form)]
        (loop [i 0 l locals]
          (if (< i n)
            (recur (+ i 1) (add-binding-locals (-fnth form i) l))
            l)))
      (if (form-map? form)
        (let [n (vs.form-runtime/formCount form)]
          (loop [i 0 l locals]
            (if (< i n)
              (let [k (-fnth form i)
                    v (-fnth form (+ i 1))
                    l2 (if (and (reader-keyword? k) (-val-eq (.-name k) "as"))
                         (if (reader-symbol? v) (-form-conj l (reader-symbol-name v)) l)
                         (if (and (reader-keyword? k)
                                  (or (-val-eq (.-name k) "keys")
                                      (-val-eq (.-name k) "syms")
                                      (-val-eq (.-name k) "strs")))
                           (if (vs.form-runtime/isVector v)
                             (let [m (vs.form-runtime/formCount v)]
                               (loop [j 0 l3 l]
                                 (if (< j m)
                                   (let [s (-fnth v j)]
                                     (recur (+ j 1) (if (reader-symbol? s) (-form-conj l3 (reader-symbol-name s)) l3)))
                                   l3)))
                             l)
                           (if (reader-symbol? k) (-form-conj l (reader-symbol-name k)) l)))]
                (recur (+ i 2) l2))
              l)))
        locals))))

;; ── cache helpers (the purity cache: the analyzer's null-proto dict, new-js-map). The JS-era Map surface (a value
;; crossing the vs1 boundary came back a JS Map) has no host here: `.has` was a host method call no ground row serves
;; (A-RECORDS, the 75's records), so has? is the dict op alone; `-cache-get`'s `.get` is a ground row. The shape cache's
;; -cache-set / -cache-entries went with the shape-cache path (no form sets `opts "shapeCache"`).
;; ── F5a · AGGREGATION RECOGNITION + LOWERING (U2.2 L-AGG; PLAN.md §2.D, §8.2 F5-1..F5-6;
;; U2.2-CHANGES §1a row F5a; contracts C-8, C-9, C-11, C-14) ─────────────────────────────
;;
;; agg-recognise is the C-14 predicate: a pure function over canonical-form data.
;; The canonical form at this tree is CF's site SPEC (analyzer f1-site's vector
;; [mode F INIT kinds fns X], printed by auto-explain as (rt-reduce CTX SRC XF RF
;; INIT)); agg-recognise consumes the SPEC-shaped vector
;;   site = [mode qname init kinds fns src wrapped]
;; (mode the CF mode string, qname the reducing var's qualified name as a string,
;; init the INIT form, kinds/fns the stage decomposition in the order an element
;; meets them, src the innermost source form, wrapped true when the site sits
;; directly inside (persistent! …)), plus the unit's noted defs
;;   defs = [[qname form flags verdict] …]   (flags a vector of keywords drawn
;; from #{:dynamic :twice-defined :macro}; verdict the name's purity string)
;; and answers [kind refusal detail]:
;;   kind    — :p1 (per-chunk transient fold) | :p2 (cross-chunk merge) | nil
;;   refusal — nil, or one keyword of the SHARED REFUSAL VOCABULARY (C-14):
;;             :dynamic-name :twice-defined :step-defn-missing :not-a-var
;;             :step-shape :init-shape :upd-shape :ini-shape :combiner-shape
;;             :arm-d :merge-shape :shadowed
;;             and the walk-level S1 SEED refusals (the seed gate in
;;             -agg-try-site; L-ENGINE's remainder, 2026-11-07):
;;             :held-source :unproven-chunk
;;   detail  — [qname key-sym val-sym upd ini spec0 spec1 nf ops inis] on a
;;             recognition (upd/ini the extracted value-vector field forms — for
;;             :p2, ini is the merge's entry symbol; spec0/spec1 the F5-6
;;             combiner words, one byte per field, fields 0-7 / 8-15, enum
;;             0 min · 1 checked + · 2 max · 3 unchecked-add · 4 bit-or ·
;;             5 bit-and; ops per-field [byte operand], operand :t (P1: the
;;             row's value binding) / :entry (P2: the incoming entry's
;;             same-index field) or a numeric constant; inis per-field :t, a
;;             numeric constant, or :entry for :p2), else nil.
;; A site whose stage fns are not all pure is NOT a candidate — that gate is
;; the walk's (agg-walk-form, which has the namespace context), exactly as CF's
;; purity gate sits inside f1-site; the predicate judges shape only. The
;; no-fuse mark agg-walk-form stamps on a recognised lowering is the same mark
;; F6a-2 (L-ENGINE) reads as its veto (C-14).

;; ── small form readers ────────────────────────────────────────────────────────
(defn- -agg-sym? [x]
  (if (reader-symbol? x) (nil? (reader-symbol-ns x)) false))

(defn- -agg-head [f]
  (if (vs.form-runtime/isList f)
    (if (> (vs.form-runtime/formCount f) 0)
      (let [h (-fnth f 0)]
        (if (-agg-sym? h) (reader-symbol-name h) nil))
      nil)
    nil))

(defn- -agg-sym-is? [x nm]
  (if (reader-symbol? x)
    (if (nil? (reader-symbol-ns x)) (-val-eq (reader-symbol-name x) nm) false)
    false))

;; a list head's name, whatever namespace it carries (nil when none)
(defn- -agg-head-any [f]
  (if (vs.form-runtime/isList f)
    (if (> (vs.form-runtime/formCount f) 0)
      (let [h (-fnth f 0)]
        (if (reader-symbol? h) (reader-symbol-name h) nil))
      nil)
    nil))

(defn- -agg-defs-find [defs qname]
  (let [n (vs.form-runtime/formCount defs)]
    (loop [i 0]
      (if (< i n)
        (if (-val-eq (-fnth (-fnth defs i) 0) qname)
          (-fnth defs i)
          (recur (+ i 1)))
        nil))))

(defn- -agg-flags-has? [flags kw]
  (let [n (vs.form-runtime/formCount flags)]
    (loop [i 0]
      (if (< i n)
        (if (let [x (-fnth flags i)]
              ;; the analyzer's flags are program keywords ((str x) ":dynamic"; (.-name x) traps on them), the
              ;; refusal names reader-host ones — MEASURED 2026-11-09 (F5 review): a ^:dynamic step lowered at tier 1
              (if (-kw-is? x (.-name kw)) true (-val-eq (str x) (str ":" (.-name kw)))))
          true
          (recur (+ i 1)))
        false))))

;; structural equality over the small forms the extractor matches literally
;; (symbols by name+ns, atoms by -val-eq, lists/vectors elementwise)
(defn- -agg-feq? [a b]
  (cond
    (reader-symbol? a)
    (if (reader-symbol? b)
      (and (-val-eq (reader-symbol-name a) (reader-symbol-name b))
           (-val-eq (reader-symbol-ns a) (reader-symbol-ns b)))
      false)
    (or (vs.form-runtime/isList a) (vs.form-runtime/isVector a))
    (if (or (vs.form-runtime/isList b) (vs.form-runtime/isVector b))
      (if (= (vs.form-runtime/formCount a) (vs.form-runtime/formCount b))
        (loop [i 0]
          (if (< i (vs.form-runtime/formCount a))
            (if (-agg-feq? (-fnth a i) (-fnth b i)) (recur (+ i 1)) false)
            true))
        false)
      false)
    :else (-val-eq a b)))

;; replace every occurrence of the form `from` in f by `to`, outside quote;
;; lists and vectors only (a name hidden in a map/set literal simply fails the
;; operand shapes later and refuses — safe)
(defn- -agg-subst [f from to]
  (if (-agg-feq? f from)
    to
    (if (vs.form-runtime/isList f)
      (if (-val-eq (-agg-head f) "quote")
        f
        (-make-list (loop [i 0
                           a (-acc0)]
                      (if (< i (vs.form-runtime/formCount f))
                        (recur (+ i 1)
                               (-acc-push a (-agg-subst (-fnth f i) from to)))
                        a))))
      (if (vs.form-runtime/isVector f)
        (-make-vector (loop [i 0
                             a (-acc0)]
                        (if (< i (vs.form-runtime/formCount f))
                          (recur (+ i 1)
                                 (-acc-push a (-agg-subst (-fnth f i) from to)))
                          a)))
        f))))

(defn- -agg-ksym []
  (-sym "__agg_k"))

(defn- -agg-vsym []
  (-sym "__agg_v"))

;; ── defn / def parts ──────────────────────────────────────────────────────────
;; [name params body] of a single-arity (defn name …) / (defn- …) /
;; (def name (fn …)) form, else nil. Docstrings and attr maps are skipped.
(defn- -agg-defn-parts [form]
  (let [hn (-agg-head form)]
    (cond
      (or (-val-eq hn "defn") (-val-eq hn "defn-"))
      (if (> (vs.form-runtime/formCount form) 2)
        (let [nm (-fnth form 1)
              i0 (loop [i 2]
                   (if (< i (vs.form-runtime/formCount form))
                     (if (or (analyzer-string? (-fnth form i))
                             (form-map? (-fnth form i)))
                       (recur (+ i 1))
                       i)
                     i))]
          (if (and (reader-symbol? nm) (< i0 (vs.form-runtime/formCount form))
                   (vs.form-runtime/isVector (-fnth form i0)))
            (if (= (+ i0 2) (vs.form-runtime/formCount form))
              (-vec3 nm (-fnth form i0) (-fnth form (+ i0 1)))
              nil)
            nil))
        nil)
      (-val-eq hn "def")
      (if (= (vs.form-runtime/formCount form) 3)
        (let [nm (-fnth form 1)
              init (-fnth form 2)]
          (if (and (reader-symbol? nm) (vs.form-runtime/isList init)
                   (or (-val-eq (-agg-head init) "fn")
                       (-val-eq (-agg-head init) "fn*")))
            (let [j (if (reader-symbol? (-fnth init 1)) 2 1)]
              (if (and (< j (vs.form-runtime/formCount init))
                       (vs.form-runtime/isVector (-fnth init j))
                       (= (+ j 2) (vs.form-runtime/formCount init)))
                (-vec3 nm (-fnth init j) (-fnth init (+ j 1)))
                nil))
            nil))
        nil)
      :else nil)))

;; ── INIT shapes ───────────────────────────────────────────────────────────────
(defn- -agg-empty-map-init? [f]
  (if (form-map? f)
    (= (vs.form-runtime/formCount f) 0)
    (if (vs.form-runtime/isList f)
      (if (= (vs.form-runtime/formCount f) 1)
        (let [hn (-agg-head f)]
          (or (-val-eq hn "hash-map") (-val-eq hn "array-map")))
        false)
      false)))

;; "p1" when init is (transient <empty map>), "p2" when it is an empty map,
;; "bad" for a transient of anything else, nil otherwise
(defn- -agg-init-kind [init]
  (if (vs.form-runtime/isList init)
    (if (and (= (vs.form-runtime/formCount init) 2)
             (-val-eq (-agg-head init) "transient"))
      (if (-agg-empty-map-init? (-fnth init 1)) "p1" "bad")
      (if (-agg-empty-map-init? init) "p2" nil))
    (if (-agg-empty-map-init? init) "p2" nil)))

;; ── the field-expression language ─────────────────────────────────────────────
;; (nth S j) with S the bound stored-value symbol and j a numeric literal → j
(defn- -agg-old-ref [e s]
  (if (vs.form-runtime/isList e)
    (if (and (= (vs.form-runtime/formCount e) 3) (-val-eq (-agg-head e) "nth")
             (reader-symbol? (-fnth e 1))
             (-val-eq (reader-symbol-name (-fnth e 1)) (reader-symbol-name s))
             (-finite-num? (-fnth e 2)))
      (-fnth e 2)
      nil)
    nil))

;; an operand for field i: the value placeholder → mode's keyword (:t / :entry;
;; in :entry mode the placeholder must appear as (nth __agg_v i)), a numeric
;; literal → itself, else nil
(defn- -agg-operand [e mode i]
  (cond
    (reader-symbol? e)
    (if (-agg-sym-is? e "__agg_v") (if (-val-eq mode "t") (-kw "t") nil) nil)
    (-finite-num? e) e
    (and (-val-eq mode "entry") (vs.form-runtime/isList e))
    (if (and (= (vs.form-runtime/formCount e) 3) (-val-eq (-agg-head e) "nth")
             (-agg-sym-is? (-fnth e 1) "__agg_v") (-finite-num? (-fnth e 2))
             (= (-fnth e 2) i))
      (-kw "entry")
      nil)
    :else nil))

;; field i's combiner in the UPD vector: [byte operand] or nil
(defn- -agg-combiner [e i s mode]
  (if (vs.form-runtime/isList e)
    (let [hn (-agg-head e)
          n (vs.form-runtime/formCount e)]
      (cond
        (and (= n 2) (or (-val-eq hn "inc") (-val-eq hn "dec")))
        (let [j (-agg-old-ref (-fnth e 1) s)]
          (if (and (not (nil? j)) (= j i))
            (-vec2 1 (if (-val-eq hn "inc") 1 -1))
            nil))
        (= n 3)
        (let [byte (cond
                     (-val-eq hn "min") 0
                     (-val-eq hn "+") 1
                     (-val-eq hn "max") 2
                     (-val-eq hn "unchecked-add") 3
                     (-val-eq hn "bit-or") 4
                     (-val-eq hn "bit-and") 5
                     :else nil)]
          (if (nil? byte)
            nil
            (let [a (-fnth e 1)
                  b (-fnth e 2)
                  ja (-agg-old-ref a s)
                  jb (-agg-old-ref b s)]
              (cond
                (and (not (nil? ja)) (= ja i))
                (let [o (-agg-operand b mode i)]
                  (if (nil? o) nil (-vec2 byte o)))
                (and (not (nil? jb)) (= jb i))
                (let [o (-agg-operand a mode i)]
                  (if (nil? o) nil (-vec2 byte o)))
                :else nil))))
        :else nil))
    nil))

;; an INI field (P1): :t or a numeric literal, else nil
(defn- -agg-ini-field [e]
  (if (reader-symbol? e)
    (if (-agg-sym-is? e "__agg_v") (-kw "t") nil)
    (if (-finite-num? e) e nil)))

;; the fields of a value literal: a vector's elements, or a deftype literal's
;; arguments (a list whose head name starts with "->" or ends with "."),
;; else nil. String surgery is subs/count only — no host string methods.
(defn- -agg-value-fields [f]
  (if (vs.form-runtime/isVector f)
    f
    (if (vs.form-runtime/isList f)
      (let [h (-fnth f 0)]
        (if (reader-symbol? h)
          (let [nm (reader-symbol-name h)
                len (count nm)]
            (if (or (and (> len 1) (-val-eq (subs nm 0 2) "->"))
                    (and (> len 0) (-val-eq (subs nm (- len 1)) ".")))
              (-make-vector (-acc-from f 1))
              nil))
          nil))
      nil)))

;; ── the step / merge body spellings ───────────────────────────────────────────
;; body normalised onto the placeholders; acc the accumulator symbol.
;; Answers [s upd-branch ini-branch] (s the bound stored-value symbol, the two
;; assoc branches) for the if-let / let spellings over (get acc __agg_k), else
;; nil. (The bare-if spelling binds no s; its UPD language is not the
;; (nth s j) language, so it is not extracted — refused as a shape.)
(defn- -agg-get-split [body acc]
  (let [hn (-agg-head body)
        n (vs.form-runtime/formCount body)]
    (cond
      (and (-val-eq hn "if-let") (= n 4))
      (let [b (-fnth body 1)]
        (if (and (vs.form-runtime/isVector b)
                 (= (vs.form-runtime/formCount b) 2)
                 (reader-symbol? (-fnth b 0))
                 (vs.form-runtime/isList (-fnth b 1))
                 (= (vs.form-runtime/formCount (-fnth b 1)) 3)
                 (-val-eq (-agg-head (-fnth b 1)) "get")
                 (reader-symbol? (-fnth (-fnth b 1) 1))
                 (-val-eq (reader-symbol-name (-fnth (-fnth b 1) 1))
                          (reader-symbol-name acc))
                 (-agg-sym-is? (-fnth (-fnth b 1) 2) "__agg_k"))
          (-vec3 (-fnth b 0) (-fnth body 2) (-fnth body 3))
          nil))
      (and (-val-eq hn "let") (= n 3))
      (let [b (-fnth body 1)
            inner (-fnth body 2)]
        (if (and (vs.form-runtime/isVector b)
                 (= (vs.form-runtime/formCount b) 2)
                 (reader-symbol? (-fnth b 0))
                 (vs.form-runtime/isList (-fnth b 1))
                 (= (vs.form-runtime/formCount (-fnth b 1)) 3)
                 (-val-eq (-agg-head (-fnth b 1)) "get")
                 (reader-symbol? (-fnth (-fnth b 1) 1))
                 (-val-eq (reader-symbol-name (-fnth (-fnth b 1) 1))
                          (reader-symbol-name acc))
                 (-agg-sym-is? (-fnth (-fnth b 1) 2) "__agg_k")
                 (vs.form-runtime/isList inner) (-val-eq (-agg-head inner) "if")
                 (= (vs.form-runtime/formCount inner) 4))
          (let [s (-fnth b 0)
                test (-fnth inner 1)]
            (cond
              (and (reader-symbol? test)
                   (-val-eq (reader-symbol-name test) (reader-symbol-name s)))
              (-vec3 s (-fnth inner 2) (-fnth inner 3))
              (and (vs.form-runtime/isList test)
                   (= (vs.form-runtime/formCount test) 2)
                   (-val-eq (-agg-head test) "nil?")
                   (reader-symbol? (-fnth test 1))
                   (-val-eq (reader-symbol-name (-fnth test 1))
                            (reader-symbol-name s)))
              (-vec3 s (-fnth inner 3) (-fnth inner 2)) :else
              nil))
          nil))
      :else nil)))

;; an (assoc! acc __agg_k V) / (assoc acc __agg_k V) branch → V, else nil
(defn- -agg-assoc-val [branch acc bang?]
  (if (vs.form-runtime/isList branch)
    (if (and (= (vs.form-runtime/formCount branch) 4)
             (-val-eq (-agg-head branch) (if bang? "assoc!" "assoc"))
             (reader-symbol? (-fnth branch 1))
             (-val-eq (reader-symbol-name (-fnth branch 1))
                      (reader-symbol-name acc))
             (-agg-sym-is? (-fnth branch 2) "__agg_k"))
      (-fnth branch 3)
      nil)
    nil))

;; pack per-field combiner bytes into the two F5-6 words (fields 0-7, 8-15)
(defn- -agg-pack [ops]
  (let [n (vs.form-runtime/formCount ops)]
    (loop [i 0
           mult 1
           w0 0
           w1 0]
      (if (< i n)
        (if (< i 8)
          (recur (+ i 1) (* mult 256) (+ w0 (* (-fnth (-fnth ops i) 0) mult)) w1)
          (if (= i 8)
            (recur (+ i 1) 256 w0 (+ w1 (-fnth (-fnth ops i) 0)))
            (recur (+ i 1) (* mult 256) w0
                   (+ w1 (* (-fnth (-fnth ops i) 0) mult)))))
        (-vec2 w0 w1)))))

;; per-field combiner extraction over the UPD fields: the ops vector, or nil
(defn- -agg-extract-ops [updf nf s mode]
  (loop [i 0
         a (-acc0)]
    (if (< i nf)
      (let [c (-agg-combiner (-fnth updf i) i s mode)]
        (if (nil? c) nil (recur (+ i 1) (-acc-push a c))))
      (-make-vector a))))

;; per-field INI extraction: the inis vector, or nil
(defn- -agg-extract-inis [inif nf]
  (loop [i 0
         a (-acc0)]
    (if (< i nf)
      (let [v (-agg-ini-field (-fnth inif i))]
        (if (nil? v) nil (recur (+ i 1) (-acc-push a v))))
      (-make-vector a))))

(defn- -agg-entry-inis [nf]
  (loop [i 0
         a (-acc0)]
    (if (< i nf) (recur (+ i 1) (-acc-push a (-kw "entry"))) (-make-vector a))))

;; [keyx valx] of a step's row param: the destructured pair's symbols, or the
;; (nth row 0) / (nth row 1) forms for a symbol param; nil when neither shape
(defn- -agg-row-bindings [rowp]
  (if (vs.form-runtime/isVector rowp)
    (if (and (= (vs.form-runtime/formCount rowp) 2)
             (reader-symbol? (-fnth rowp 0)) (reader-symbol? (-fnth rowp 1)))
      (-vec2 (-fnth rowp 0) (-fnth rowp 1))
      nil)
    (if (reader-symbol? rowp)
      (-vec2 (-list3 (-sym "nth") rowp 0) (-list3 (-sym "nth") rowp 1))
      nil)))

;; extract a step defn (mode "t", assoc! branches) or, with merge? true, a
;; merge fn body (mode "entry", assoc branches, miss branch pre-checked by the
;; caller; inis are :entry across). Answers
;; [key-sym val-sym upd ini ops inis] or a refusal keyword.
;;
;; AT MOST 7 FIXED PARAMS (2026-11-09, the L-AGG defns): the compiler re-frames a
;; defn past 7 params as six plus a rest, and every call packs its trailing
;; arguments through a by-name `cons`; inside the compiler image `cons` reaches
;; vs-seq -> strict-equal?, a variadic no member can call (compiler-members.md),
;; so the link bound it to DIRECT/throw-2 and any program holding a
;; (reduce f init coll) tripped the walk: `X 2 0 <n> vs.core/strict-equal?`,
;; rc 75 (pair 3 on `(reduce 1 2 3)`). So the arguments that do not change ride
;; vector forms built with -vecN and read with -fnth — the walk state `st`'s own
;; idiom (member-safe). Here ux = [updf nf ops] (-vec3).
(defn- -agg-extract-3 [split acc rowp bang? merge? ux]
  (let [updf (-fnth ux 0)
        nf (-fnth ux 1)
        ops (-fnth ux 2)
        key (if (vs.form-runtime/isVector rowp) (-fnth rowp 0) rowp)
        val (if (vs.form-runtime/isVector rowp) (-fnth rowp 1) rowp)]
    (if merge?
      (-make-vector (-acc-push (-acc-push (-acc-push (-acc-push (-acc-push (-acc1
                                                                             key)
                                                                           val)
                                                                updf) val) ops)
                               (-agg-entry-inis nf)))
      (let [iniv (-agg-assoc-val (-fnth split 2) acc bang?)
            inif (if (nil? iniv) nil (-agg-value-fields iniv))]
        (cond
          (nil? iniv) (-kw "step-shape")
          (nil? inif) (-kw "ini-shape")
          (not (= (vs.form-runtime/formCount inif) nf)) (-kw "ini-shape")
          :else
          (let [inis (-agg-extract-inis inif nf)]
            (if (nil? inis)
              (-kw "ini-shape")
              (-make-vector (-acc-push (-acc-push (-acc-push (-acc-push (-acc-push
                                                                          (-acc1 key)
                                                                          val)
                                                                        updf)
                                                             inif) ops) inis)))))))))

;; a P2 merge defn: (defn merge [m1 m2] (reduce-kv (fn [m name s2] BODY) m1 m2)).
;; The miss branch of BODY must be exactly (assoc m name s2). Answers
;; -agg-extract's vector over the fn body, or a refusal keyword.
(defn- -agg-extract-2 [split acc rowp mode bang? merge?]
  (let [s (-fnth split 0)
        updv (-agg-assoc-val (-fnth split 1) acc bang?)
        updf (if (nil? updv) nil (-agg-value-fields updv))]
    (cond
      (nil? updv) (-kw "step-shape")
      (nil? updf) (-kw "upd-shape")
      (or (= (vs.form-runtime/formCount updf) 0)
          (> (vs.form-runtime/formCount updf) 16))
      (-kw "upd-shape") :else
      (let [nf (vs.form-runtime/formCount updf)
            ops (-agg-extract-ops updf nf s mode)]
        (if (nil? ops)
          (-kw "combiner-shape")
          (-agg-extract-3 split acc rowp bang? merge? (-vec3 updf nf ops)))))))

;; ── THE DESTRUCTURING READING (2026-11-24) ────────────────────────────────────
;; A step that takes its row and its stored value apart with vector destructuring in a let says what the step that
;; destructures the row in its parameter and reads the stored value by (nth s j) says: MEASURED before (CP18, v500k,
;; probes/gen/twin_let.vs — the 1BRC step written (let [[station t] row old (get acc station)] (if old (let [[lo sum
;; hi n] old] (assoc! …)) (assoc! …)))): refused :step-shape, the fold as written, 3.9-4.4 s against 18 ms for the
;; same step spelled the other way. The two readings below are for the shape gate only (never emitted — the lowering
;; is made from the extracted fields, and a deopt runs the step as written): a reading that does not fit the field
;; language is refused as before, so a pattern that shadows the key, the value or the accumulator can only refuse.
;; is p a vector pattern of plain, distinct bare symbols (no &, no :as, nothing nested)
(defn- -agg-plain-pattern? [p]
  (if (vs.form-runtime/isVector p)
    (let [n (vs.form-runtime/formCount p)]
      (if (> n 0)
        (loop [i 0]
          (if (< i n)
            (let [e (-fnth p i)]
              (if (if (reader-symbol? e)
                    (if (nil? (reader-symbol-ns e)) (not (-val-eq (reader-symbol-name e) "&")) false)
                    false)
                (if (loop [j 0]
                      (if (< j i)
                        (if (-val-eq (reader-symbol-name (-fnth p j)) (reader-symbol-name e)) false (recur (+ j 1)))
                        true))
                  (recur (+ i 1))
                  false)
                false))
            true))
        false))
    false))
;; the occurrences in f of a symbol named nm (any position, quoted or not)
(defn- -agg-sym-count [f nm]
  (if (reader-symbol? f)
    (if (-val-eq (reader-symbol-name f) nm) 1 0)
    (if (or (vs.form-runtime/isList f) (vs.form-runtime/isVector f))
      (loop [i 0 c 0]
        (if (< i (vs.form-runtime/formCount f)) (recur (+ i 1) (+ c (-agg-sym-count (-fnth f i) nm))) c))
      0)))
;; [rowp' body'] — a symbol row param taken apart by the body's own let, (let [… [k v] ROW …] B), ROW named nowhere
;; else and no earlier binding of the let binding k or v: the pair as the row's pattern and the let without that
;; binding (the body itself when it was the only one), as (fn [acc [k v]] …) writes it. Anything else: unchanged.
(defn- -agg-hoist-row [rowp body]
  (if (if (reader-symbol? rowp)
        (if (vs.form-runtime/isList body)
          (if (-val-eq (-agg-head body) "let")
            (if (= (vs.form-runtime/formCount body) 3) (vs.form-runtime/isVector (-fnth body 1)) false)
            false)
          false)
        false)
    (let [bv (-fnth body 1)
          nb (vs.form-runtime/formCount bv)
          rn (reader-symbol-name rowp)
          j (loop [i 0]
              (if (< (+ i 1) nb)
                (let [p (-fnth bv i) x (-fnth bv (+ i 1))]
                  (if (if (reader-symbol? x) (-val-eq (reader-symbol-name x) rn) false)
                    (if (if (-agg-plain-pattern? p) (= (vs.form-runtime/formCount p) 2) false) i -1)
                    (recur (+ i 2))))
                -1))]
      (if (if (< j 0) false (= 1 (-agg-sym-count body rn)))
        (let [p (-fnth bv j)
              clash (loop [i 0]
                      (if (< i j)
                        (if (if (> (-agg-sym-count (-fnth bv i) (reader-symbol-name (-fnth p 0))) 0)
                              true
                              (> (-agg-sym-count (-fnth bv i) (reader-symbol-name (-fnth p 1))) 0))
                          true
                          (recur (+ i 2)))
                        false))
              rest (-make-vector (loop [i 0 a (-acc0)]
                                   (if (< i nb)
                                     (recur (+ i 1) (if (if (= i j) true (= i (+ j 1))) a (-acc-push a (-fnth bv i))))
                                     a)))]
          (if clash
            (-vec2 rowp body)
            (-vec2 p (if (= (vs.form-runtime/formCount rest) 0) (-fnth body 2) (-list3 (-fnth body 0) rest (-fnth body 2))))))
        (-vec2 rowp body)))
    (-vec2 rowp body)))
;; a hit branch written (let [[f0 f1 …] S] E), S the stored value's symbol: E with each fj read as (nth S j) — the
;; field language's own spelling. Any other branch: unchanged.
(defn- -agg-fields-reading [branch s]
  (if (if (vs.form-runtime/isList branch)
        (if (-val-eq (-agg-head branch) "let")
          (if (= (vs.form-runtime/formCount branch) 3)
            (if (vs.form-runtime/isVector (-fnth branch 1)) (= (vs.form-runtime/formCount (-fnth branch 1)) 2) false)
            false)
          false)
        false)
    (let [p (-fnth (-fnth branch 1) 0)
          x (-fnth (-fnth branch 1) 1)]
      (if (if (-agg-plain-pattern? p)
            (if (reader-symbol? x) (-val-eq (reader-symbol-name x) (reader-symbol-name s)) false)
            false)
        (loop [j 0 e (-fnth branch 2)]
          (if (< j (vs.form-runtime/formCount p))
            (recur (+ j 1) (-agg-subst e (-fnth p j) (-list3 (-sym "nth") s j)))
            e))
        branch))
    branch))

(defn- -agg-extract [parts mode bang? merge?]
  (let [params (-fnth parts 1)
        body00 (-fnth parts 2)]
    (if (not (= (vs.form-runtime/formCount params) 2))
      (-kw "step-shape")
      (let [acc (-fnth params 0)
            hr (if merge? (-vec2 (-fnth params 1) body00) (-agg-hoist-row (-fnth params 1) body00))
            rowp (-fnth hr 0)
            body0 (-fnth hr 1)
            binds (if (reader-symbol? acc) (-agg-row-bindings rowp) nil)]
        (if (nil? binds)
          (-kw "step-shape")
          (let [body (-agg-subst (-agg-subst body0 (-fnth binds 0) (-agg-ksym))
                                 (-fnth binds 1) (-agg-vsym))
                split0 (-agg-get-split body acc)
                split (if (nil? split0)
                        nil
                        (-vec3 (-fnth split0 0) (-agg-fields-reading (-fnth split0 1) (-fnth split0 0)) (-fnth split0 2)))]
            (if (nil? split)
              (-kw "step-shape")
              (-agg-extract-2 split acc rowp mode bang? merge?))))))))

(defn- -agg-merge-extract [parts]
  (let [params (-fnth parts 1)
        body (-fnth parts 2)]
    (if (not (= (vs.form-runtime/formCount params) 2))
      (-kw "merge-shape")
      (let [m1 (-fnth params 0)
            m2 (-fnth params 1)]
        (if (not (and (reader-symbol? m1) (reader-symbol? m2)))
          (-kw "merge-shape")
          (if (not (and (vs.form-runtime/isList body)
                        (= (vs.form-runtime/formCount body) 4)
                        (-val-eq (-agg-head body) "reduce-kv")
                        (reader-symbol? (-fnth body 2))
                        (-val-eq (reader-symbol-name (-fnth body 2))
                                 (reader-symbol-name m1))
                        (reader-symbol? (-fnth body 3))
                        (-val-eq (reader-symbol-name (-fnth body 3))
                                 (reader-symbol-name m2))))
            (-kw "merge-shape")
            (let [f (-fnth body 1)]
              (if (not (and (vs.form-runtime/isList f)
                            (or (-val-eq (-agg-head f) "fn")
                                (-val-eq (-agg-head f) "fn*"))))
                (-kw "merge-shape")
                (let [named? (reader-symbol? (-fnth f 1))
                      mparams (if named? (-fnth f 2) (-fnth f 1))
                      mbody (if named? (-fnth f 3) (-fnth f 2))]
                  (if
                    (not (and (= (vs.form-runtime/formCount f) (if named? 4 3))
                              (vs.form-runtime/isVector mparams)
                              (= (vs.form-runtime/formCount mparams) 3)))
                    (-kw "merge-shape")
                    (let [m (-fnth mparams 0)
                          name (-fnth mparams 1)
                          s2 (-fnth mparams 2)]
                      (if (not (and (reader-symbol? m) (reader-symbol? name)
                                    (reader-symbol? s2)))
                        (-kw "merge-shape")
                        (let [split (-agg-get-split (-agg-subst (-agg-subst mbody
                                                                            name
                                                                            (-agg-ksym))
                                                                s2 (-agg-vsym))
                                                    m)]
                          (if (nil? split)
                            (-kw "merge-shape")
                            (let [miss (-fnth split 2)]
                              (if (not (and (vs.form-runtime/isList miss)
                                            (= (vs.form-runtime/formCount miss)
                                               4)
                                            (-val-eq (-agg-head miss) "assoc")
                                            (reader-symbol? (-fnth miss 1))
                                            (-val-eq (reader-symbol-name (-fnth miss
                                                                                1))
                                                     (reader-symbol-name m))
                                            (-agg-sym-is? (-fnth miss 2)
                                                          "__agg_k")
                                            (-agg-sym-is? (-fnth miss 3)
                                                          "__agg_v")))
                                (-kw "merge-shape")
                                (-agg-extract (-vec3 (-fnth parts 0)
                                                     (-make-vector (-acc-push (-acc1
                                                                                m)
                                                                              (-make-vector
                                                                                (-acc2
                                                                                  name
                                                                                  s2))))
                                                     mbody) "entry" false true)))))))))))))))))

;; ── THE C-14 PREDICATE ────────────────────────────────────────────────────────
;; the lowering's admission over an extraction (2026-11-09). A P1 site lowers to stage!/add! (-agg-helper-defn): every
;; field's INI must be its operand — both the row value, or the same integer. A P2 merge is not lowered: absorb! traps on
;; a value the table cannot read, and a chunk whose site deopted holds the generic step's vectors. Answers x or a refusal.
(defn- -agg-add-ok? [ops inis]
  (let [n (vs.form-runtime/formCount ops)]
    (loop [i 0]
      (if (< i n)
        (let [o (-fnth (-fnth ops i) 1)
              v (-fnth inis i)]
          (if (if (reader-keyword? o)
                (if (-kw-is? o "t") (-kw-is? v "t") false)
                (if (vs.core/rt-int32? o)
                  (if (vs.core/rt-int32? v) (-val-eq o v) false)
                  false))
            (recur (+ i 1))
            false))
        true))))

(defn- -agg-admit [kind x]
  (cond
    (reader-keyword? x) x
    (not (-val-eq kind "p1")) (-kw "p2-unwired")
    ;; 8+ fields: field 7's byte puts the packed spec past 2^53, and field 0's op came back as min (F5 review)
    (> (vs.form-runtime/formCount (-fnth x 4)) 7) (-kw "nf-wide")
    (not (-agg-add-ok? (-fnth x 4) (-fnth x 5))) (-kw "ini-op")
    :else x))

;; the direct fold walk's one soundness check for a user merge var
;; (analyzer.vs f6-direct): the defn parses under the merge grammar
;; above — the parse -agg-admit computes and declines to lower.
;; Answers a boolean only; it admits nothing and lowers nothing.
(defn f6-merge-form? [form]
  (let [parts (-agg-defn-parts form)]
    (if (nil? parts)
      false
      (not (reader-keyword? (-agg-merge-extract parts))))))

;; Landing C condition 5's reader (W5 §2.3): key-base / key-len (W3's F4-6
;; core defns, Landing B) lower at a site iff W3's bw_root recognition covers
;; the site's name expression. That coverage fact lives in the kernel pass;
;; no macros-side reader of it exists at this pin, so the predicate answers
;; false and every site stays tier 1 — the door degrades to today's
;; behaviour by construction (W5 §2.3). When bw's coverage lands, this defn
;; is the one plug-in point: it receives the site's splice descriptor, whose
;; tail head is the key form bw must recognise.
(defn- -agg-key-lowers? [sd]
  false)

;; Landing C (W5 §2.3): the tier door, decided at one site (-agg-try-site,
;; which pushes the answer into the verdict vector and hands it to
;; agg-emit-site — verdict and emission read the one computation). Answers 2
;; (the tier value) iff ALL of: (1) kind is P1 (P2's merge is O1.2's row,
;; untouched here); (2) nf <= 7 — the miss path calls the tier-1 helper,
;; whose add-row! operand vector -agg-admit caps at 7; (3) every field's UPD
;; byte is one of the six combiner ops and every INI is its operand —
;; -agg-admit's own admission condition, restated via -agg-add-ok? so the
;; door reads as one list; (4) the site carries a splice descriptor (sd
;; non-nil): the spliced row binds k__aggK / v__aggK as bare locals, tv the
;; stage's own unboxed value — a non-spliced site's tv arrives through
;; (nth y 1 nil) off a vector, boxed until a rung layer proves otherwise,
;; and stays tier 1, where the helper's rt-int32? door unboxes; (5)
;; key-base / key-len lower at this site (-agg-key-lowers?). Anything else
;; answers 1: today's tier, by construction.
(defn- -agg-tier2? [detail kind sd]
  (if (if (-kw-is? kind "p1")
        (if (not (> (-fnth detail 7) 7))
          (if (-agg-add-ok? (-fnth detail 8) (-fnth detail 9))
            (if (not (nil? sd))
              (-agg-key-lowers? sd)
              false)
            false)
          false)
        false)
    2
    1))

(defn agg-recognise [site defs]
  (if (not (-val-eq (-fnth site 0) "reduce"))
    (-vec3 nil nil nil)
    (let [qname (-fnth site 1)
          init (-fnth site 2)
          kinds (-fnth site 3)
          ent (-agg-defs-find defs qname)]
      (cond
        (nil? ent) (-vec3 nil (-kw "step-defn-missing") nil)
        (-agg-flags-has? (-fnth ent 2) (-kw "dynamic"))
        (-vec3 nil (-kw "dynamic-name") nil)
        (-agg-flags-has? (-fnth ent 2) (-kw "twice-defined"))
        (-vec3 nil (-kw "twice-defined") nil)
        (-agg-flags-has? (-fnth ent 2) (-kw "macro"))
        (-vec3 nil (-kw "not-a-var") nil) :else
        (let [kind (-agg-init-kind init)]
          (cond
            (-val-eq kind "bad") (-vec3 nil (-kw "init-shape") nil)
            (nil? kind) (-vec3 nil (-kw "init-shape") nil)
            :else
            (let [parts (-agg-defn-parts (-fnth ent 1))]
              (if (nil? parts)
                (-vec3 nil
                       (-kw (if (-val-eq kind "p1") "step-shape" "merge-shape"))
                       nil)
                (if (and (-val-eq kind "p1")
                         (= (vs.form-runtime/formCount kinds) 0))
                  (-vec3 nil (-kw "arm-d") nil)
                  (let [x (-agg-admit kind (if (-val-eq kind "p1")
                                             (-agg-extract parts "t" true false)
                                             (-agg-merge-extract parts)))]
                    (if (reader-keyword? x)
                      (-vec3 nil x nil)
                      (let [words (-agg-pack (-fnth x 4))]
                        (-vec3 (-kw kind) nil
                               (-make-vector (-acc-push (-acc-push (-acc-push (-acc-push
                                                                                (-acc-push
                                                                                  (-acc-push
                                                                                    (-acc-push
                                                                                      (-acc-push
                                                                                        (-acc-push
                                                                                          (-acc1
                                                                                            qname)
                                                                                          (-fnth
                                                                                            x
                                                                                            0))
                                                                                        (-fnth
                                                                                          x
                                                                                          1))
                                                                                      (-fnth
                                                                                        x
                                                                                        2))
                                                                                    (-fnth
                                                                                      x
                                                                                      3))
                                                                                  (-fnth
                                                                                    words
                                                                                    0))
                                                                                (-fnth
                                                                                  words
                                                                                  1))
                                                                              (vs.form-runtime/formCount
                                                                                (-fnth
                                                                                  x
                                                                                  2)))
                                                                   (-fnth x 4))
                                                        (-fnth x 5))))))))))))))))

;; ── emission ──────────────────────────────────────────────────────────────────
;; The port surface (contract names; L-PSCR owns the rows — see L-AGG-STATUS).
;; The shipped rows the machine and the helpers name (program_runtime.vs):
;;   open! [spec0 spec1 nf consts] → table or 0 (0 = claim failure, no frame
;;     pushed); close! [tab] restores RUN/TOP/END/FRAME (C-8);
;;   add-row! [tab name v0..v6] → 0 | 2 (deopt) — tier 1's fused row (the
;;     helper's body); add! [tab name] → 0 | 2; absorb! [tab m] → tab or
;;     deopt; to-persistent! [tab] → the persistent map;
;;   stage! [tab i v] / staged [tab i] — tier 1's field channel;
;;   reserve! [tab name] / commit! [tab] — the probe / store halves add!
;;     fuses. The tier-2 machine no longer emits them at any arity (they stay
;;     shipped rows, inside the port's own add! / add-row!);
;;   probe [tab base len] → slot | -1 (miss) | 2 (deopt) — tier 2: the hash
;;     is computed inside probe (pscr_hash), so there is one hash text in the
;;     tree; NO hash-key row exists or is emitted at any arity;
;;   ld64 [tab slot i] → the slot's field i; st64! [tab slot i v] stores it
;;     (tier 2: between probe and the st64!s nothing else runs — one frame,
;;     one thread — so the slot address probe answered stays valid);
;;   add-row-w! [tab leaf ws we v0..v6] → 0 | 2 — the window-keyed row
;;     (W3 C8): a window key and its materialised string key hash and
;;     compare equal in the same table.
(defn- -agg-pscr [nm]
  (vs.reader-host/sym nm "vs.ThreadUnsafePscr"))

(defn- -agg-t [base k]
  (-sym (str base "__agg" k)))

;; per-field constants for open!: [upd-const ini-const] per field, flattened;
;; 0 where the operand is the row value itself
(defn- -agg-consts [detail]
  (let [ops (-fnth detail 8)
        inis (-fnth detail 9)
        n (vs.form-runtime/formCount ops)]
    (-make-vector (loop [i 0
                         a (-acc0)]
                    (if (< i n)
                      (recur (+ i 1)
                             (-acc-push (-acc-push a
                                                   (let [o (-fnth (-fnth ops i)
                                                                  1)]
                                                     (if (-finite-num? o) o 0)))
                                        (let [v (-fnth inis i)]
                                          (if (-finite-num? v) v 0))))
                      a)))))

;; THE TABLE'S `+` FOLLOWS THE SITE'S OVERFLOW MODE (type-system unit N, pair 2; UN-one-number-system.md §2.4a). A
;; field the recognizer read as `+` / `inc` / `dec` is byte 1, the kernel's CHECKED add: tier 1's row answers deopt on
;; an overflow (pscr_merge_staged_chk) and the generic step redoes the row, and absorb!'s merge raises "long overflow"
;; (pscr_combine). That is the throw mode's answer. By default a long `+` WRAPS (vs.core/num-add), so the table opens
;; with the field as byte 3, the kernel's wrapping add — the answer the generic step's `+` and tier 2's inline combine
;; (-agg-combine: the site's own `+`, which follows the mode by name) give there. The words are chosen where the table
;; opens, by (vs.core/long-overflow-mode) — the analyzer answers it for the site's namespace (analyzer.vs
;; num-full-name), so one expansion serves both modes and nothing here reads the compile's state. A table with no `+`
;; field has one pair of words and no test. (Before unit N, a namespace carrying the language marker answered :wrap: its
;; table wrapped past the long range where tier 1 deopted to the marked `+`'s double and the merge trapped.)
(defn- -agg-wrap-ops [ops]
  (let [n (vs.form-runtime/formCount ops)]
    (-make-vector (loop [i 0
                         a (-acc0)]
                    (if (< i n)
                      (let [o (-fnth ops i)]
                        (recur (+ i 1)
                               (-acc-push a (if (-val-eq (-fnth o 0) 1) (-vec2 3 (-fnth o 1)) o))))
                      a)))))

(defn- -agg-mode-word [detail j]
  (let [thr (-fnth detail (+ 5 j))
        wrp (-fnth (-agg-pack (-agg-wrap-ops (-fnth detail 8))) j)]
    (if (-val-eq thr wrp)
      thr
      (-list4 (-sym "if")
              (-list3 (-core-sym "=")
                      (-list1 (vs.reader-host/sym "long-overflow-mode" "vs.core"))
                      (-kw "throw"))
              thr
              wrp))))

;; open! [nf shape flags slo shi] — program_runtime.vs pscr_open's row: nf fields, the uniform long tuple shape, flags 2
;; (bit1: promotion builds vectors of Longs — the generic step's own values), the packed combiner bytes (-agg-pack) by
;; the site's overflow mode (-agg-mode-word)
(defn- -agg-open-call [detail tab]
  (-make-list (-acc-push (-acc-push (-acc-push (-acc-push (-acc-push (-acc1 (-agg-pscr "open!"))
                                                                     (-fnth detail 7))
                                                          (-list3 (vs.reader-host/sym "prog-h-tuple-shape" "vs.core")
                                                                  (-fnth detail 7) 5))
                                               2)
                                    (-agg-mode-word detail 0))
                         (-agg-mode-word detail 1))))

;; the stage chain re-applied to a remaining source (the deopt continuation)
;; the promoted map with the generic step's values: the table opens with flags bit1, so to-persistent! builds each value
;; as a vector of Longs in the kernel (pscr_promote_core), key order as the assoc chain's. A tuple stands for a vector in
;; most reads but not all — MEASURED 2026-11-09 on candidate f5ddd9c3: rseq answered nil, subvec threw, a tuple looked up
;; in a map keyed by the equal vector trapped. (057101cd converted with (update-vals m vec): 13-16 ms per 407-key chunk.)
(defn- -agg-promote-form [tab]
  (-list2 (-agg-pscr "to-persistent!") tab))

(defn- -agg-chain-form [kinds fns src]
  (let [n (vs.form-runtime/formCount kinds)]
    (loop [j 0
           acc src]
      (if (< j n)
        (recur (+ j 1) (-list3 (-sym (-fnth kinds j)) (-fnth fns j) acc))
        acc))))

;; the C-9 var-identity check: the copied var's current root vs the value the
;; capture def (emitted ahead of the form) froze at compile time
(defn- -agg-var-check [rf cap]
  (-list3 (-core-sym "identical?")
          (-list2 (-core-sym "deref") (-list2 (-sym "var") rf)) cap))

;; a field's combiner form over the slot's current value `old`, the row value
;; local tv, and the field's [byte operand] spec
(defn- -agg-combine [spec old tv]
  (let [byte (-fnth spec 0)
        operand (-fnth spec 1)
        op (if (reader-keyword? operand) tv operand)
        hn (cond
             (-val-eq byte 0) "min"
             (-val-eq byte 1) "+"
             (-val-eq byte 2) "max"
             (-val-eq byte 3) "unchecked-add"
             (-val-eq byte 4) "bit-or"
             :else "bit-and")]
    (-list3 (-core-sym hn) old op)))

;; tier 2: the probe state machine inlined (PLAN §2.D, F5-5; W5 §2.2). The
;; nest branches on probe's answer; the field arithmetic is inline, every
;; stored value bound to a let local first — ALL fields' new values in one
;; let's bindings before the single do of stores, so a checked-+ overflow
;; throws out of the let with no store done (the old machine's per-field
;; let/do nesting stored the later fields before an earlier field's combine
;; could throw: a half-updated entry). Nested ifs — never `and`. No
;; hash-key, no reserve! / commit! at any arity is emitted: the hash is
;; probe's own (pscr_hash), and the miss path is tier 1's own step — the
;; helper call, which re-probes inside add-row! — so insertion has one
;; semantics. The hit path's only calls are probe, ld64, st64! and the
;; site's own combine arithmetic. key-base / key-len are W3's F4-6 core
;; defns: over the spliced string local they are the leaf reads, and bw_root
;; lowers them at a fused root (Landing C, W3 C7).
(defn- -agg-machine-inline [detail tab nm tv k deopt next helper]
  (let [ops (-fnth detail 8)
        nf (-fnth detail 7)
        kb (-agg-t "kb" k)
        kl (-agg-t "kl" k)
        slot (-agg-t "slot" k)
        o (-agg-t "o" k)
        ws (loop [i 0
                  a (-acc0)]
             (if (< i nf)
               (recur (+ i 1)
                      (-acc-push (-acc-push a (-sym (str "w__agg" k "_" i)))
                                 (-agg-combine (-fnth ops i)
                                               (-list4 (-agg-pscr "ld64") tab slot i)
                                               tv)))
               a))
        stores (loop [i (- nf 1)
                      acc next]
                 (if (< i 0)
                   acc
                   (recur (- i 1)
                          (-list3 (-sym "do")
                                  (-list5 (-agg-pscr "st64!") tab slot i
                                          (-sym (str "w__agg" k "_" i)))
                                  acc))))]
    (-list3 (-sym "let")
            (-make-vector (-acc-push (-acc-push (-acc-push (-acc-push (-acc-push (-acc1 kb)
                                                                                 (-list2 (-core-sym "key-base")
                                                                                         nm))
                                                                       kl)
                                                           (-list2 (-core-sym "key-len")
                                                                   nm))
                                                 slot)
                                     (-list4 (-agg-pscr "probe") tab kb kl)))
            (-list4 (-sym "if")
                    (-list3 (-core-sym "=") slot 2)
                    deopt
                    (-list4 (-sym "if")
                            (-list3 (-core-sym "<") slot 0)
                            (-list3 (-sym "let")
                                    (-vec2 o (-list4 helper tab nm tv))
                                    (-list4 (-sym "if")
                                            (-list3 (-core-sym "=") o 2)
                                            deopt
                                            next))
                            (-list3 (-sym "let")
                                    (-make-vector ws)
                                    stores))))))

;; the row's step over the key and value the row bound to k__aggK and v__aggK: tier 1's helper call and its (= o 2)
;; deopt test, or tier 2's inlined machine — the tail of every row, under (nth y 0 nil) / (nth y 1 nil) of the last
;; stage's vector or, spliced (O6.2, -agg-splice-tails below), under the stage's own tail items. rg / rv as -agg-row's.
(defn- -agg-row-step [rg rv]
  (let [detail (-fnth rg 0)
        tab (-fnth rg 3)
        k (-fnth rg 4)
        tier (-fnth rg 5)
        deopt (-fnth rv 0)
        next (-fnth rv 1)
        helper (-fnth rv 2)
        nm (-agg-t "k" k)
        tv (-agg-t "v" k)
        o (-agg-t "o" k)]
    (if (-val-eq tier 2)
      (-agg-machine-inline detail tab nm tv k deopt next helper)
      (-list3 (-sym "let") (-vec2 o (-list4 helper tab nm tv))
              (-list4 (-sym "if")
                      (-list3 (-core-sym "=") o 2)
                      deopt next)))))

;; O6.2's F5-site case (vanilla speed unit, 2026-11-10): the last stage's body b with each tail [e0 e1] written as
;; (let [<ksym> e0 <vsym> e1] step) — the [name t] vector is never built, nor read by (nth y 0 nil) / (nth y 1 nil).
;; -agg-splice-of (beside -agg-stage-pure?) admitted b: its tails, following only let / let* / if with an else / do, are
;; 2-element vector literals. Every other form of b is kept as written, so e0 then e1 run in the literal's order, and the
;; step (with the deopt and the next step in it) stays in tail position: the arm's recur is still a tail.
(defn- -agg-splice-tails [b ksym vsym step]
  (if (vs.form-runtime/isVector b)
    (-list3 (-sym "let") (-make-vector (-acc4 ksym (-fnth b 0) vsym (-fnth b 1))) step)
    (let [n (vs.form-runtime/formCount b)]
      (if (-val-eq (-agg-head b) "if")
        (-list4 (-fnth b 0) (-fnth b 1)
                (-agg-splice-tails (-fnth b 2) ksym vsym step)
                (-agg-splice-tails (-fnth b 3) ksym vsym step))
        ;; let / let* / do: every form kept, the last one's tails written
        (-make-list (loop [i 0
                           a (-acc0)]
                      (if (< i (- n 1))
                        (recur (+ i 1) (-acc-push a (-fnth b i)))
                        (-acc-push a (-agg-splice-tails (-fnth b (- n 1)) ksym vsym step)))))))))

;; the per-row body: the stage chain over element v, ending in the tier's step.
;; rg = [detail kinds fns tab k tier splice] (7 items, -agg-loop) and rv = [deopt next helper] (-vec3):
;; what does not change down the chain, in two vector forms (AT MOST 7 FIXED
;; PARAMS, see -agg-extract-3); -agg-loop builds them, the self-calls pass them.
;; splice is -agg-splice-of's [param body stage stage-name], or nil. With one, the LAST stage (a map: -agg-splice-of
;; admits no other kind) is written (let [<param> v] <body>), each tail binding the step's key and value
;; (-agg-splice-tails); without one, as before: (let [y (stage v)] …) and the step reads y by (nth y 0 nil) / (nth y 1 nil).
(defn- -agg-row [rg rv j v]
  (let [kinds (-fnth rg 1)
        fns (-fnth rg 2)
        k (-fnth rg 4)
        sd (-fnth rg 6)
        next (-fnth rv 1)
        n (vs.form-runtime/formCount kinds)]
    (if (< j n)
      (let [kind (-fnth kinds j)
            call (-list2 (-fnth fns j) v)
            y (-sym (str "y__agg" k "_" j))]
        (cond
          (if sd (if (-val-eq kind "map") (= (+ j 1) n) false) false)
          (-list3 (-sym "let") (-vec2 (-fnth sd 0) v)
                  (-agg-splice-tails (-fnth sd 1) (-agg-t "k" k) (-agg-t "v" k) (-agg-row-step rg rv)))
          (-val-eq kind "map")
          (-list3 (-sym "let") (-vec2 y call)
                  (-agg-row rg rv (+ j 1) y))
          (-val-eq kind "filter")
          (-list4 (-sym "if") call
                  (-agg-row rg rv (+ j 1) v)
                  next)
          (-val-eq kind "remove")
          (-list4 (-sym "if") call next
                  (-agg-row rg rv (+ j 1) v))
          :else  ;; keep
          (-list3 (-sym "let") (-vec2 y call)
                  (-list4 (-sym "if") (-list2 (-core-sym "nil?") y) next
                          (-agg-row rg rv (+ j 1) y)))))
      (let [nm (-agg-t "k" k)
            tv (-agg-t "v" k)]
        (-list3 (-sym "let")
                (-make-vector (-acc-push (-acc-push (-acc-push (-acc1 nm)
                                                               (-list4 (-core-sym "nth")
                                                                       v 0 nil)) tv)
                                         (-list4 (-core-sym "nth") v 1 nil)))
                (-agg-row-step rg rv))))))

;; the deopt continuation: promote what exists, rebuild a generic transient,
;; run the remaining source through the original step (no-fuse)
(defn- -agg-deopt-form [site kinds fns tab wrapped remaining]
  (let [p (-sym "p__agg")]
    (-list3 (-sym "let") (-vec2 p (-agg-promote-form tab))
            (-list2 (-sym "no-fuse")
                    (if wrapped
                      (-list2 (-sym "persistent!")
                              (-list4 (-sym "reduce") (-fnth site 1)
                                      (-list2 (-sym "transient") p)
                                      (-agg-chain-form kinds fns remaining)))
                      (-list4 (-sym "reduce") (-fnth site 1)
                              (-list2 (-sym "transient") p)
                              (-agg-chain-form kinds fns remaining)))))))

;; O2.2 (vanilla speed unit, 2026-11-10): the WINDOW arm — a source that is a window of a vector (partition-all's chunk,
;; vs.core/rt-window-parts' kind 5) or a kernel VEC is walked in blocks of 4096 rows with the index as two halves h, l below
;; 4096, each row read by (vs.core/rt-hof-at v h l): no first / next over cells, no INT32 box a step, the chunk's thunk
;; never run. The inner loop answers nil when its block is done, or the deopt's value (never nil: persistent!'s map, or
;; the step's transient when unwrapped). The deopt continues from the row it stopped at with
;; (vs.core/prog-h-lzpvcells v (+ (* 4096 h) l) hi): rows [i, hi) of v as cells made 32 at a time, for a kind-5 window
;; and a plain VEC (lo 0, hi its count) alike — the carrier neither forced nor cached, and the rows already folded not
;; made as cells first, as a (drop i s) of the carrier would make them.
;; The nine temporaries are minted from bases no row helper uses (wv wlo whi wh0 wh1 wh wl wl1 wr): -agg-row binds
;; k__aggK, v__aggK (the row's value) and o__aggK, tier 2's -agg-machine-inline h__aggK (the key's hash), and the deopt
;; and the next step are emitted beneath those bindings; the defn reads them through its local names.
;; NOT MEASURED in this shape: the chunk reader measured the walk HAND-WRITTEN (speed/chunks/fold_hw.vs on pair ef1da003,
;; speed/chunks/runmesh-m5-1w.log, 12:27 AM ET: 5M rows, 1 worker, fold 56,176 -> 43,026 ms, format 2,809 -> 68 ms,
;; output hash unchanged), a different shape — [v lo hi] windows the caller builds (no carrier, no door), an int sentinel
;; out of the block loop, a subvec continuation; the emitted shape is measured only by the post-landing bench.
;; rg = -agg-loop's [detail kinds fns tab k tier splice] (its splice reaches this arm's row as the other two arms');
;; sv = [wp x] (AT MOST 7 FIXED PARAMS, see -agg-extract-3)
(declare -agg-byte-row)
(defn- -agg-window-arm [rg site wrapped helper sv]
  (let [kinds (-fnth rg 1) fns (-fnth rg 2) tab (-fnth rg 3) k (-fnth rg 4)
        wp (-fnth sv 0) x (-fnth sv 1)
        v (-agg-t "wv" k) lo (-agg-t "wlo" k) hi (-agg-t "whi" k) h0 (-agg-t "wh0" k) h1 (-agg-t "wh1" k)
        h (-agg-t "wh" k) l (-agg-t "wl" k) l1 (-agg-t "wl1" k) r (-agg-t "wr" k)
        finish (if wrapped (-agg-promote-form tab) (-list2 (-agg-pscr "to-transient!") tab))
        wdeopt (-agg-deopt-form site kinds fns tab wrapped
                                (-list4 (vs.reader-host/sym "prog-h-lzpvcells" "vs.core") v
                                        (-list3 (-core-sym "+") (-list3 (-core-sym "*") 4096 h) l)
                                        hi))
        wnext (-list2 (-sym "recur") (-list2 (-core-sym "inc") l))
        row (-agg-row rg (-vec3 wdeopt wnext helper) 0 x)
        inner (-list3 (-sym "loop") (-vec2 l (-list4 (-sym "if") (-list3 (-core-sym "=") h h0)
                                                    (-list3 (-core-sym "bit-and") lo 4095) 0))
                      (-list4 (-sym "if") (-list3 (-core-sym "<") l l1)
                              (-list3 (-sym "let")
                                      (-vec2 x (-list4 (vs.reader-host/sym "rt-hof-at" "vs.core") v h l))
                                      row)
                              nil))
        block (-list3 (-sym "let")
                      (-vec2 r (-list3 (-sym "let")
                                       (-vec2 l1 (-list4 (-sym "if") (-list3 (-core-sym "=") h h1)
                                                         (-list2 (-core-sym "inc")
                                                                 (-list3 (-core-sym "bit-and") (-list2 (-core-sym "dec") hi) 4095))
                                                         4096))
                                       inner))
                      (-list4 (-sym "if") (-list2 (-core-sym "nil?") r)
                              (-list2 (-sym "recur") (-list2 (-core-sym "inc") h))
                              r))]
    (-list3 (-sym "let")
            ;; [v (nth wp 0) lo (nth wp 1) hi (nth wp 2) h0 (bit-shift-right lo 12) h1 (bit-shift-right (dec hi) 12)]
            (-make-vector (-acc-push (-acc-push (-acc-push (-acc-push
                                                             (-acc6 v (-list3 (-core-sym "nth") wp 0)
                                                                    lo (-list3 (-core-sym "nth") wp 1)
                                                                    hi (-list3 (-core-sym "nth") wp 2))
                                                             h0)
                                                           (-list3 (-core-sym "bit-shift-right") lo 12))
                                                 h1)
                                       (-list3 (-core-sym "bit-shift-right") (-list2 (-core-sym "dec") hi) 12)))
            (-list4 (-sym "if") (-list3 (-core-sym "<") lo hi)
                    (-list3 (-sym "loop") (-vec2 h h0)
                            (-list4 (-sym "if") (-list3 (-core-sym "<=") h h1) block finish))
                    finish))))

;; ══ THE BYTE ROW (C11 lane A2, 2026-11-23) ═══════════════════════════════════════════════════════════════════════════
;; A spliced site's row compiled to byte reads of the line's own bytes: no line string, no key string, no stage call.
;; Operator, 2026-11-22: "programs never ask to be parallelized... It's auto." — so nothing here is spelled by the
;; program: the row is derived from the spliced stage (-agg-splice-of's descriptor) whenever the stage reads its line
;; ONLY through the ops this compiler serves, and every other stage keeps today's row, by construction (the compiler
;; answers nil and the arm emits what it emitted before).
;; Two passes over the stage body, both at macro time:
;;   1. -wc-norm: A-normal form. Every let binder renamed fresh (no capture), a call of one of the stage's closure
;;      defns (sd item 4 — every one guarded by its C-9 capture check at the site) inlined with its params renamed,
;;      every non-atomic argument bound to a fresh local in evaluation order, an `if` in value position pushed into
;;      tail position (its context written into both branches). The result is T ::= (let [x S] T) | (if a T T) | [a a],
;;      S ::= a | (op a …), a an atom.
;;   2. -wc-comp: each local a descriptor — [:w ws we] a byte window of the leaf; [:i f ws] / [:j f ws] the absolute
;;      byte offset of an ASCII char found in window ws (index-of's answer), or just past it (its inc); [:l x] a Long;
;;      [:n k] an integer literal; [:c x] a char's byte (-1: none); [:ch k] an ASCII char literal; [:s "lit"]; [:b x];
;;      [:nil]. The served ops: str/index-of (one ASCII char), subs (a literal start over an ASCII prefix, or an index
;;      of the same window), parse-long, first, =, not, and Long arithmetic and comparison. Anything else — an op, an
;;      escape of a window to a call, a non-window key, a non-Long value — answers nil: the site keeps today's row.
;; SEMANTICS. The compiled row answers true to DEOPT: a byte it does not model (a non-ASCII char where a char index
;; would differ from a byte index, a parse-long the 18-digit loop does not take, an index-of that finds nothing, a subs
;; out of order, a key the table's probe refuses) sends the arm's deopt continuation from THIS row — the rows before it are in
;; the table, the generic step runs this row and the rest, so every answer and every exception is the generic path's.
;; Indices are byte offsets; an index only ever reaches a subs of the window it was found in, at an ASCII char's own
;; offset or one past it, so a byte offset and the char offset Clojure's subs reads cut the same substring.
;; The key reaches the table by its bytes (vs.ThreadUnsafePscr/probe, tier 2's own door — -wc-comp's tail), made a string
;; once per distinct key; a window key and its string key are one entry (W3 C8's mixed-table invariant).
(defn- -wc-sym [k c] (-sym (str "wc" c "__agg" k)))
(defn- -wc-sub [x suffix] (-sym (str (reader-symbol-name x) suffix)))
(defn- -wc-kw [d] (-fnth d 0))

(defn- -wc-atom? [x]
  (cond
    (vs.form-runtime/isList x) false
    (vs.form-runtime/isVector x) false
    (form-map? x) false
    (vs.reader-host/isSet x) false
    :else true))

;; contexts: [:let x R] — plugged e is (let [x e] R); [:if T E] — (if e T E); [:tail] — e itself, a vector of 2 atoms
(defn- -wc-plug [e C c]
  (cond
    (-kw-is? (-fnth C 0) "tail")
    (if (vs.form-runtime/isVector e) (if (= (vs.form-runtime/formCount e) 2) (-vec2 e c) nil) nil)
    (vs.form-runtime/isVector e) nil
    (-kw-is? (-fnth C 0) "let")
    (-vec2 (-list3 (-sym "let") (-vec2 (-fnth C 1) e) (-fnth C 2)) c)
    (-wc-atom? e)
    (-vec2 (-list4 (-sym "if") e (-fnth C 1) (-fnth C 2)) c)
    :else
    (let [k (-fnth C 3)
          t (-wc-sym k c)]
      (-vec2 (-list3 (-sym "let") (-vec2 t e) (-list4 (-sym "if") t (-fnth C 1) (-fnth C 2))) (+ c 1)))))

;; a head this compiler may name: bare, clojure.core's, or clojure.string's through its str / clojure.string spelling
;; (macros.vs -f1-window-head?'s table); a special form or a local is refused by the op table below (no entry)
(defn- -agg-head-core-ish? [h]
  (let [q (reader-symbol-ns h)]
    (if (nil? q) true (if (-val-eq q "clojure.core") true (if (-val-eq q "str") true (-val-eq q "clojure.string"))))))

(declare -wc-norm)

;; the arguments of f from i, each non-atom bound to a fresh local before the call (left to right: the local of
;; argument i is bound outside the computation of argument i+1); acc the atoms so far, as a vector form
(defn- -wc-args [f i acc C cx c]
  (let [n (vs.form-runtime/formCount f)]
    (if (< i n)
      (let [a (-fnth f i)]
        (if (-wc-atom? a)
          (-wc-args f (+ i 1) (-form-conj acc a) C cx c)
          (let [t (-wc-sym (-fnth cx 0) c)
                r (-wc-args f (+ i 1) (-form-conj acc t) C cx (+ c 1))]
            (if (nil? r) nil (-wc-norm a (-vec3 (-kw "let") t (-fnth r 0)) cx (-fnth r 1))))))
      (-wc-plug (if (vs.form-runtime/isVector f) acc (-make-list (-acc-from acc 0))) C c))))

;; (let [b0 i0 b1 i1 …] body) from binding i: each binder renamed fresh in what follows it
(defn- -wc-let [bs i body C cx c]
  (if (< i (vs.form-runtime/formCount bs))
    (let [nm (-fnth bs i)
          init (-fnth bs (+ i 1))]
      (if (if (-agg-sym? nm) (< (+ i 1) (vs.form-runtime/formCount bs)) false)
        (let [y (-wc-sym (-fnth cx 0) c)
              more (-make-vector (-acc-from bs (+ i 2)))
              rest (-agg-subst (-list3 (-sym "let") more body) nm y)
              r (-wc-let (-fnth rest 1) 0 (-fnth rest 2) C cx (+ c 1))]
          (if (nil? r) nil (-wc-norm init (-vec3 (-kw "let") y (-fnth r 0)) cx (-fnth r 1))))
        nil))
    (-wc-norm body C cx c)))

;; the closure defn of a bare head, or nil: cx = [k cnames cforms depth]
(defn- -wc-closure [h cx]
  (if (-agg-sym? h)
    (let [names (-fnth cx 1)
          n (vs.form-runtime/formCount names)
          nm (reader-symbol-name h)]
      (loop [i 0]
        (if (< i n)
          (if (-val-eq (-fnth names i) nm) (-agg-defn-parts (-fnth (-fnth cx 2) i)) (recur (+ i 1)))
          nil)))
    nil))

;; a call of a closure defn: (let [p0' a0 …] body') with every param renamed fresh, normalised one level deeper
(defn- -wc-inline [f parts C cx c]
  (let [ps (-fnth parts 1)
        np (vs.form-runtime/formCount ps)]
    (if (if (= np (- (vs.form-runtime/formCount f) 1)) (< (-fnth cx 3) 4) false)
      (loop [i 0
             bs (-acc0)
             body (-fnth parts 2)
             c1 c]
        (if (< i np)
          (let [p (-fnth ps i)]
            (if (if (-agg-sym? p) (not (-val-eq (reader-symbol-name p) "&")) false)
              (let [y (-wc-sym (-fnth cx 0) c1)]
                (recur (+ i 1) (-acc-push (-acc-push bs y) (-fnth f (+ i 1))) (-agg-subst body p y) (+ c1 1)))
              nil))
          (-wc-norm (-list3 (-sym "let") (-make-vector bs) body) C
                    (-vec4 (-fnth cx 0) (-fnth cx 1) (-fnth cx 2) (+ (-fnth cx 3) 1)) c1)))
      nil)))

;; e normalised under context C; answers [form c'] or nil (a shape this pass does not take)
(defn- -wc-norm [e C cx c]
  (cond
    (-wc-atom? e) (-wc-plug e C c)
    (vs.form-runtime/isVector e)
    (if (= (vs.form-runtime/formCount e) 2) (-wc-args e 0 (-vec0) C cx c) nil)
    (vs.form-runtime/isList e)
    (let [n (vs.form-runtime/formCount e)
          h (-agg-head e)]
      (cond
        (= n 0) nil
        (if (-val-eq h "let") true (-val-eq h "let*"))
        (if (if (= n 3) (vs.form-runtime/isVector (-fnth e 1)) false)
          (if (-f1-even? (vs.form-runtime/formCount (-fnth e 1))) (-wc-let (-fnth e 1) 0 (-fnth e 2) C cx c) nil)
          nil)
        (-val-eq h "if")
        (if (if (= n 3) true (= n 4))
          (let [rt (-wc-norm (-fnth e 2) C cx c)]
            (if (nil? rt)
              nil
              (let [re (-wc-norm (if (= n 4) (-fnth e 3) nil) C cx (-fnth rt 1))]
                (if (nil? re)
                  nil
                  (-wc-norm (-fnth e 1) (-vec4 (-kw "if") (-fnth rt 0) (-fnth re 0) (-fnth cx 0)) cx (-fnth re 1))))))
          nil)
        (-val-eq h "do") (if (= n 2) (-wc-norm (-fnth e 1) C cx c) nil)
        (reader-symbol? (-fnth e 0))
        (let [parts (-wc-closure (-fnth e 0) cx)]
          (if (nil? parts)
            (if (-agg-head-core-ish? (-fnth e 0)) (-wc-args e 1 (-vec1 (-fnth e 0)) C cx c) nil)
            (-wc-inline e parts C cx c)))
        :else nil))
    :else nil))

;; ── pass 2 ──
(defn- -wc-lookup [env nm]
  (loop [i (- (vs.form-runtime/formCount env) 1)]
    (if (< i 0)
      nil
      (let [e (-fnth env i)]
        (if (-val-eq (-fnth e 0) nm) (-fnth e 1) (recur (- i 1)))))))

(defn- -wc-adesc [a env]
  (cond
    (nil? a) (-vec1 (-kw "nil"))
    (-strict-eq a true) (-vec2 (-kw "b") true)
    (-strict-eq a false) (-vec2 (-kw "b") false)
    (reader-symbol? a) (if (nil? (reader-symbol-ns a)) (-wc-lookup env (reader-symbol-name a)) nil)
    (reader-keyword? a) nil
    (vs.core/rt-char? a) (let [cp (vs.core/rt-ch-code a)] (if (< cp 128) (-vec2 (-kw "ch") cp) nil))
    (analyzer-string? a) (-vec2 (-kw "s") a)
    (-finite-num? a) (if (vs.core/rt-int32? a) (-vec2 (-kw "n") a) nil)
    :else nil))

;; a Long operand's form: [:l x] → x, [:n k] → k, else nil
(defn- -wc-long [d] (if (-kw-is? (-wc-kw d) "l") (-fnth d 1) (if (-kw-is? (-wc-kw d) "n") (-fnth d 1) nil)))

;; the ASCII byte an index-of literal names, or -1
(defn- -wc-lit-byte [d]
  (cond
    (-kw-is? (-wc-kw d) "ch") (-fnth d 1)
    (-kw-is? (-wc-kw d) "s")
    (let [s (-fnth d 1)]
      (if (= (vs.core/rt-strlen s) 1)
        (let [b (vs.core/rt-str-byte-at s 0)] (if (< b 128) b -1))
        -1))
    :else -1))

(defn- -wc-u8 [base off] (-list2 (vs.reader-host/sym "u8" "mmap") (-list3 (-sym "+") base off)))

;; a subs position over window w = [:w ws we]: [abs-form checks] or nil. A literal k: k ≤ 8, the first k bytes ASCII
;; (a char offset then equals a byte offset) and within the window; an index of the same window: its offset.
(defn- -wc-pos [d w base]
  (let [ws (-fnth w 1)
        we (-fnth w 2)]
    (cond
      (-kw-is? (-wc-kw d) "n")
      (let [k (-fnth d 1)]
        (cond
          (= k 0) (-vec2 ws (-vec0))
          (if (> k 0) (<= k 8) false)
          (let [abs (-list3 (-sym "+") ws k)]
            (-vec2 abs (-make-vector (loop [j 0
                                            a (-acc1 (-list3 (-sym "<=") abs we))]
                                       (if (< j k)
                                         (recur (+ j 1) (-acc-push a (-list3 (-sym "<") (-wc-u8 base (-list3 (-sym "+") ws j)) 128)))
                                         a)))))
          :else nil))
      (if (-kw-is? (-wc-kw d) "i") true (-kw-is? (-wc-kw d) "j"))
      (if (-agg-feq? (-fnth d 2) ws) (-vec2 (-fnth d 1) (-vec0)) nil)
      :else nil)))

(defn- -wc-bl [x f] (-vec3 (-kw "let") x f))
(defn- -wc-bc [f] (-vec2 (-kw "chk") f))
(defn- -wc-r [binds d] (-vec2 (-make-vector binds) d))

(defn- -wc-arith-name? [nm]
  (if (-val-eq nm "+") true (if (-val-eq nm "-") true (if (-val-eq nm "*") true (if (-val-eq nm "inc") true
  (if (-val-eq nm "dec") true (if (-val-eq nm "quot") true (if (-val-eq nm "rem") true (if (-val-eq nm "mod") true
  (if (-val-eq nm "min") true (-val-eq nm "max")))))))))))
(defn- -wc-cmp-name? [nm]
  (if (-val-eq nm "<") true (if (-val-eq nm ">") true (if (-val-eq nm "<=") true (if (-val-eq nm ">=") true
  (if (-val-eq nm "zero?") true (if (-val-eq nm "pos?") true (if (-val-eq nm "neg?") true
  (if (-val-eq nm "even?") true (-val-eq nm "odd?"))))))))))

;; every argument a Long operand: their forms as an accumulator, or nil
(defn- -wc-longs [ds]
  (loop [i 0
         a (-acc0)]
    (if (< i (vs.form-runtime/formCount ds))
      (let [f (-wc-long (-fnth ds i))]
        (if (nil? f) nil (recur (+ i 1) (-acc-push a f))))
      a)))

;; S bound to x: [binds desc] or nil. cx2 = [k base leaf ops tab]
(defn- -wc-simple [S x env cx2]
  (if (-wc-atom? S)
    (let [d (-wc-adesc S env)] (if (nil? d) nil (-wc-r (-acc0) d)))
    (let [h (-fnth S 0)
          nm (reader-symbol-name h)
          q (reader-symbol-ns h)
          strq (if (nil? q) false (if (-val-eq q "str") true (-val-eq q "clojure.string")))
          coreq (if (nil? q) true (-val-eq q "clojure.core"))
          n (- (vs.form-runtime/formCount S) 1)
          ds (loop [i 1
                    a (-acc0)]
               (if (<= i n)
                 (let [d (-wc-adesc (-fnth S i) env)] (if (nil? d) nil (recur (+ i 1) (-acc-push a d))))
                 (-make-vector a)))
          base (-fnth cx2 1)
          d0 (if (nil? ds) nil (-fnth ds 0))
          d1 (if (nil? ds) nil (-fnth ds 1))]
      (cond
        (nil? ds) nil
        ;; a local in call position is never an op
        (if (nil? q) (not (nil? (-wc-lookup env nm))) false) nil
        (if (if strq (-val-eq nm "index-of") false) (= n 2) false)
        (let [b (-wc-lit-byte d1)]
          (if (if (-kw-is? (-wc-kw d0) "w") (>= b 0) false)
            (let [ws (-fnth d0 1) we (-fnth d0 2)]
              ;; a [:scan]: the byte loop with the rest of the row at the hit (not found DEOPTs) — no call in the loop
              ;; (THE SESSION, VS_RUNG=why over the byte loop: rt-scan16 here read `SCOPE-OPEN … first-impure=call:
              ;; vs.core/rt-scan16`, a scope opened each iteration)
              (-wc-r (-acc1 (-make-vector (-acc6 (-kw "scan") x ws we b base)))
                     (-vec3 (-kw "i") x ws)))
            nil))
        (not coreq) nil
        (if (-val-eq nm "subs") (if (= n 2) true (= n 3)) false)
        (if (-kw-is? (-wc-kw d0) "w")
          (let [p1 (-wc-pos d1 d0 base)
                p2 (if (= n 3) (-wc-pos (-fnth ds 2) d0 base) (-vec2 (-fnth d0 2) (-vec0)))]
            (if (if (nil? p1) true (nil? p2))
              nil
              (let [xa (-wc-sub x "a") xb (-wc-sub x "b")
                    a (-acc-into (-acc-into (-acc0) (-make-vector (loop [j 0 a (-acc0)]
                                                                     (if (< j (vs.form-runtime/formCount (-fnth p1 1)))
                                                                       (recur (+ j 1) (-acc-push a (-wc-bc (-fnth (-fnth p1 1) j))))
                                                                       a))))
                                 (-make-vector (loop [j 0 a (-acc0)]
                                                 (if (< j (vs.form-runtime/formCount (-fnth p2 1)))
                                                   (recur (+ j 1) (-acc-push a (-wc-bc (-fnth (-fnth p2 1) j))))
                                                   a))))]
                (-wc-r (-acc-push (-acc-push (-acc-push a (-wc-bl xa (-fnth p1 0))) (-wc-bl xb (-fnth p2 0)))
                                  (-wc-bc (-list3 (-sym "<=") xa xb)))
                       (-vec3 (-kw "w") xa xb)))))
          nil)
        ;; parse-long: an optional `-`, then 1 to 18 ASCII digits (no overflow), else DEOPT (`+`, an empty window, more
        ;; digits, a non-digit: the generic step answers those rows). No `if` yields a number: a numeric `if` merges boxed
        ;; values, and every arithmetic past it leaves the rung (MEASURED on probe pair ead13b7e, specs/fold-fix/probes/a2/
        ;; lr2.vs: 34.6 class-3 boxes a row, 1,671 B a row, while the same row's control flow branched on booleans only
        ;; would box none) — the sign is a [:case], the digits a [:parse] loop whose exit is the rest of the row
        (if (-val-eq nm "parse-long") (= n 1) false)
        (if (-kw-is? (-wc-kw d0) "w")
          (let [ws (-fnth d0 1) we (-fnth d0 2)
                xc (-wc-sub x "c") xs (-wc-sub x "s") xm (-wc-sub x "m")]
            (-wc-r (-acc4 (-wc-bc (-list3 (-sym "<") ws we))
                          (-wc-bl xc (-wc-u8 base ws))
                          (-vec2 (-kw "bail") (-list3 (-sym "=") xc 43))
                          (-vec4 (-kw "case") (-list3 (-sym "=") xc 45)
                                 (-make-vector (-acc5 (-wc-bl xs (-list3 (-sym "+") ws 1))
                                                      (-wc-bc (-list3 (-sym "<") xs we))
                                                      (-wc-bc (-list3 (-sym "<=") (-list3 (-sym "-") we xs) 18))
                                                      (-make-vector (-acc5 (-kw "parse") xm xs we base))
                                                      (-wc-bl x (-list3 (-core-sym "-") 0 xm))))
                                 (-make-vector (-acc3 (-wc-bc (-list3 (-sym "<=") (-list3 (-sym "-") we ws) 18))
                                                      (-make-vector (-acc5 (-kw "parse") xm ws we base))
                                                      (-wc-bl x xm)))))
                   (-vec2 (-kw "l") x)))
          nil)
        ;; first: the first byte, an ASCII char; an empty window or a non-ASCII byte DEOPTs
        (if (-val-eq nm "first") (= n 1) false)
        (if (-kw-is? (-wc-kw d0) "w")
          (let [ws (-fnth d0 1) we (-fnth d0 2)]
            (-wc-r (-acc3 (-wc-bc (-list3 (-sym "<") ws we))
                          (-wc-bl x (-wc-u8 base ws))
                          (-wc-bc (-list3 (-sym "<") x 128)))
                   (-vec2 (-kw "c") x)))
          nil)
        (if (-val-eq nm "=") (= n 2) false)
        (cond
          (if (-kw-is? (-wc-kw d0) "c") (-kw-is? (-wc-kw d1) "ch") false)
          (-wc-r (-acc1 (-wc-bl x (-list3 (-sym "=") (-fnth d0 1) (-fnth d1 1)))) (-vec2 (-kw "b") x))
          (if (-kw-is? (-wc-kw d0) "ch") (-kw-is? (-wc-kw d1) "c") false)
          (-wc-r (-acc1 (-wc-bl x (-list3 (-sym "=") (-fnth d1 1) (-fnth d0 1)))) (-vec2 (-kw "b") x))
          (if (-kw-is? (-wc-kw d0) "b") (-kw-is? (-wc-kw d1) "b") false)
          (-wc-r (-acc1 (-wc-bl x (-list3 (-core-sym "=") (-fnth d0 1) (-fnth d1 1)))) (-vec2 (-kw "b") x))
          (if (nil? (-wc-long d0)) false (not (nil? (-wc-long d1))))
          (-wc-r (-acc1 (-wc-bl x (-list3 (-core-sym "=") (-wc-long d0) (-wc-long d1)))) (-vec2 (-kw "b") x))
          :else nil)
        (if (-val-eq nm "not") (if (= n 1) (-kw-is? (-wc-kw d0) "b") false) false)
        (-wc-r (-acc1 (-wc-bl x (-list2 (-core-sym "not") (-fnth d0 1)))) (-vec2 (-kw "b") x))
        (if (-val-eq nm "inc") (if (= n 1) (-kw-is? (-wc-kw d0) "i") false) false)
        (-wc-r (-acc1 (-wc-bl x (-list3 (-sym "+") (-fnth d0 1) 1))) (-vec3 (-kw "j") x (-fnth d0 2)))
        (if (> n 0) (-wc-arith-name? nm) false)
        (let [a (-wc-longs ds)]
          (if (nil? a) nil (-wc-r (-acc1 (-wc-bl x (-make-list (-acc-into (-acc1 (-core-sym nm)) (-make-vector a)))))
                                  (-vec2 (-kw "l") x))))
        (if (> n 0) (-wc-cmp-name? nm) false)
        (let [a (-wc-longs ds)]
          (if (nil? a) nil (-wc-r (-acc1 (-wc-bl x (-make-list (-acc-into (-acc1 (-core-sym nm)) (-make-vector a)))))
                                  (-vec2 (-kw "b") x))))
        :else nil))))

;; the binds around body: [:let x f] → (let [x f] …); [:chk f] → (if f … true) — true is the row's DEOPT answer;
;; [:bail f] → (if f true …); [:scan x from to byte base] → the byte loop, the rest at the first hit with x bound, DEOPT
;; when there is none;
;; [:case c A B] → (if c <A, then the rest> <B, then the rest>) — the rest written into both arms; [:parse x from to base]
;; → the digit loop over [from, to), the rest of the row at its exit with x bound to the magnitude (a non-digit DEOPTs)
(defn- -wc-emit [binds body]
  (loop [i (- (vs.form-runtime/formCount binds) 1)
         acc body]
    (if (< i 0)
      acc
      (let [b (-fnth binds i)
            kb (-fnth b 0)]
        (recur (- i 1)
               (cond
                 (-kw-is? kb "let") (-list3 (-sym "let") (-vec2 (-fnth b 1) (-fnth b 2)) acc)
                 (-kw-is? kb "chk") (-list4 (-sym "if") (-fnth b 1) acc true)
                 (-kw-is? kb "case") (-list4 (-sym "if") (-fnth b 1) (-wc-emit (-fnth b 2) acc) (-wc-emit (-fnth b 3) acc))
                 (-kw-is? kb "bail") (-list4 (-sym "if") (-fnth b 1) true acc)
                 (-kw-is? kb "scan")
                 (let [x (-fnth b 1) q (-wc-sub x "q")]
                   (-list3 (-sym "loop") (-vec2 q (-fnth b 2))
                           (-list4 (-sym "if") (-list3 (-sym "<") q (-fnth b 3))
                                   (-list4 (-sym "if") (-list3 (-sym "=") (-wc-u8 (-fnth b 5) q) (-fnth b 4))
                                           (-list3 (-sym "let") (-vec2 x q) acc)
                                           (-list2 (-sym "recur") (-list3 (-sym "+") q 1)))
                                   true)))
                 :else
                 (let [x (-fnth b 1) q (-wc-sub x "q") v (-wc-sub x "v") d (-wc-sub x "d") to (-fnth b 3)]
                   (-list3 (-sym "loop") (-vec4 q (-fnth b 2) v 0)
                           (-list4 (-sym "if") (-list3 (-sym "<") q to)
                                   (-list3 (-sym "let") (-vec2 d (-list3 (-sym "-") (-wc-u8 (-fnth b 4) q) 48))
                                           (-list4 (-sym "if")
                                                   (-list4 (-sym "if") (-list3 (-sym ">=") d 0) (-list3 (-sym "<=") d 9) false)
                                                   (-list3 (-sym "recur") (-list3 (-sym "+") q 1)
                                                           (-list3 (-core-sym "unchecked-add")
                                                                   (-list3 (-core-sym "unchecked-multiply") v 10) d))
                                                   true))
                                   (-list3 (-sym "let") (-vec2 x v) acc))))))))))

;; field i's word of a probed slot: the slot's address + 24 + 8i (program_runtime.vs pscr_ld64 / pscr_st64's own address)
(defn- -wc-fa [sa i] (-list3 (-sym "+") sa (+ 24 (* 8 i))))

;; T compiled under env: a form answering true (deopt this row) or false (the row is in the table); nil when refused.
;; cx2 = [k base leaf ops tab helper]. The tail [key value] is tier 2's machine over the key's bytes (-agg-machine-inline's
;; shape): probe the window's bytes in place (vs.ThreadUnsafePscr/probe: the key's address and length — the hash and the
;; compare are the table's own, so a window key and its string key are one entry); a hit combines every field inline
;; (ld64 / the site's combiner / st64!, all new values bound before the first store — a checked + throws with nothing
;; stored); a miss materialises the key ONCE for its entry (bw-view: a station's string is made once a chunk, not once a
;; row) and runs tier 1's helper, which inserts it (or answers 2: deopt). MEASURED in THE SESSION on the dev image of
;; CP17's records, 2026-11-23: the window-keyed row add-row-w! is not callable from a compiled program (its call
;; answers `E … add-row-w!`, as add-row!'s 9-argument call does; on pair 38eb2ee8 `RUN-TRIP … add-row-w!`), while
;; probe, ld64 and st64! answer.
(defn- -wc-comp [T env cx2]
  (cond
    (vs.form-runtime/isVector T)
    (let [dk (-wc-adesc (-fnth T 0) env)
          dv (-wc-adesc (-fnth T 1) env)
          v (if (nil? dv) nil (-wc-long dv))]
      (if (if (nil? dk) false (if (-kw-is? (-wc-kw dk) "w") (not (nil? v)) false))
        (let [ops (-fnth cx2 3)
              nf (vs.form-runtime/formCount ops)
              k (-fnth cx2 0)
              base (-fnth cx2 1)
              tab (-fnth cx2 4)
              ks (-fnth dk 1)
              ke (-fnth dk 2)
              slot (-agg-t "bslot" k)
              sa (-agg-t "bsa" k)
              ws (loop [i 0
                        a (-acc2 sa slot)]
                   (if (< i nf)
                     (recur (+ i 1)
                            (-acc-push (-acc-push a (-sym (str "bw__agg" k "_" i)))
                                       (-agg-combine (-fnth ops i) (-list2 (vs.reader-host/sym "i64" "mmap") (-wc-fa sa i)) v)))
                     a))
              stores (loop [i (- nf 1)
                            acc false]
                       (if (< i 0)
                         acc
                         (recur (- i 1)
                                (-list3 (-sym "do") (-list3 (vs.reader-host/sym "i64!" "mmap") (-wc-fa sa i) (-sym (str "bw__agg" k "_" i)))
                                        acc))))]
          (-list3 (-sym "let")
                  (-vec2 slot (-list2 (-sym "long")
                                      (-list4 (-agg-pscr "probe") tab (-list3 (-sym "+") base ks) (-list3 (-sym "-") ke ks))))
                  (-list4 (-sym "if") (-list3 (-core-sym "=") slot 2)
                          true
                          (-list4 (-sym "if") (-list3 (-core-sym "<") slot 0)
                                  (-list3 (-core-sym "=") 2
                                          (-list2 (-sym "long")
                                                  (-list4 (-fnth cx2 5) tab
                                                          (-list4 (vs.reader-host/sym "bw-view" "vs.core") (-fnth cx2 2) ks ke)
                                                          v)))
                                  (-list3 (-sym "let") (-make-vector ws) stores)))))
        nil))
    (-val-eq (-agg-head T) "let")
    (let [bs (-fnth T 1)
          x (-fnth bs 0)
          r (-wc-simple (-fnth bs 1) x env cx2)]
      (if (nil? r)
        nil
        (let [body (-wc-comp (-fnth T 2) (-form-conj env (-vec2 (reader-symbol-name x) (-fnth r 1))) cx2)]
          (if (nil? body) nil (-wc-emit (-fnth r 0) body)))))
    (-val-eq (-agg-head T) "if")
    (let [d (-wc-adesc (-fnth T 1) env)
          kd (if (nil? d) nil (-wc-kw d))]
      (cond
        (nil? d) nil
        (-kw-is? kd "b")
        (let [t1 (-wc-comp (-fnth T 2) env cx2)
              t2 (-wc-comp (-fnth T 3) env cx2)]
          (if (if (nil? t1) true (nil? t2)) nil (-list4 (-sym "if") (-fnth d 1) t1 t2)))
        (-kw-is? kd "nil") (-wc-comp (-fnth T 3) env cx2)
        (-kw-is? kd "c")
        (let [t1 (-wc-comp (-fnth T 2) env cx2)
              t2 (-wc-comp (-fnth T 3) env cx2)]
          (if (if (nil? t1) true (nil? t2)) nil (-list4 (-sym "if") (-list3 (-sym ">=") (-fnth d 1) 0) t1 t2)))
        :else (-wc-comp (-fnth T 2) env cx2)))
    :else nil))

;; THE BYTE ROW of a site, or nil: rg = -agg-loop's [detail kinds fns tab k tier splice]; lb = [leaf base ws we helper] —
;; the leaf, its byte base (a Long), the line's window, tier 1's helper (the miss path). Taken when the site splices its ONE stage (a map); the row is the
;; stage body compiled with its parameter bound to the window.
;; THE BYTE ROW IS THE ROW WHEREVER ITS TESTS HOLD — no switch (2026-11-24; VS_BYTEROW=1 is deleted). It was off by
;; measurement on probe pair 28e7c53d (2026-11-23): inside the fused fold's own frame every byte read, offset and digit
;; was a box (the emitter types no frame holding a numeric call it cannot class). The row now runs in a frame of its own
;; (THE BYTE LOOP below, a rung frame: lr2.vs on probe pair 3, 115 B and 1,676 ns a row against the boxed 3,886 B and
;; 80,860 ns). VS_BYTEROW=trace prints one BYTEROW line a chunk — a witness, it changes no path.
(def byterow-mode (atom 0))
(defn byterow-on? [] true)
(defn byterow-trace? []
  (let [m (deref byterow-mode)]
    (if (= m 0)
      (let [b (= (System/getenv "VS_BYTEROW") "trace")]
        (reset! byterow-mode (if b 3 1))
        b)
      (= m 3))))

(defn- -agg-byte-row [rg lb]
  (let [sd (if (byterow-on?) (-fnth rg 6) nil)
        kinds (-fnth rg 1)
        k (-fnth rg 4)]
    (if (if (nil? sd) false (if (= (vs.form-runtime/formCount kinds) 1) (> (vs.form-runtime/formCount sd) 5) false))
      (let [p (-fnth sd 0)
            r (-wc-norm (-fnth sd 1) (-vec1 (-kw "tail")) (-vec4 k (-fnth sd 4) (-fnth sd 5) 0) 0)]
        (if (nil? r)
          nil
          (-wc-comp (-fnth r 0)
                    (-vec1 (-vec2 (reader-symbol-name p) (-vec3 (-kw "w") (-fnth lb 2) (-fnth lb 3))))
                    (-make-vector (-acc6 k (-fnth lb 1) (-fnth lb 0) (-fnth (-fnth rg 0) 8) (-fnth rg 3) (-fnth lb 4))))))
      nil)))

;; THE BYTE LOOP (C11 lane A2 unit 2, 2026-11-23): the byte row runs in a frame of its OWN. Inside the fused fold's frame
;; every numeric temporary of the row was a box (probe pair 28e7c53d: 51 class-3 blocks a row, 2,204 B, 31 us — the fold's
;; frame holds numeric calls the rung cannot class, jit_wasm.vs w5-why-veto, so the rung refuses the whole frame). The
;; row fold's __row-scan is the shape that is unboxed: a defn of long-cast operands whose loop walks the bytes. So a
;; LineRange chunk's rows are walked by one generated defn a site, <stage>__bloop<k> [tab leaf base lo hi lim]: lines as
;; the line arm cuts them (a scalar byte scan for the \n, -agg-byte-loop-eol; the \r rule as two arms), each the byte row; it answers -1 when every
;; row is in the table, else the start of the row the byte row handed back. Every value that crosses a call is cast to
;; long at once (probe's slot, the helper's answer), so no numeric call reaches the rung unclassed. Emitted by
;; -agg-try-site beside the step's helper, called by -agg-line-arm; both decide by -agg-byte-loop-name, so the defn exists
;; exactly when the arm names it. VS_BYTEROW=trace also prints one BYTEROW line a chunk (the arm's witness under a mesh).
(defn- -agg-byte-loop-name [rg]
  (let [sd (-fnth rg 6)]
    (if (nil? sd)
      nil
      (if (nil? (-agg-byte-row rg (-make-vector (-acc5 (-sym "leaf") (-sym "base") (-sym "p") (-sym "ce") (-sym "h")))))
        nil
        (str (-fnth sd 3) "__bloop" (-fnth rg 4))))))

;; the row's end: the first \n at or past p before hi, else hi — the scalar byte scan the line arm writes (-agg-line-arm's
;; `scan`), not vs.core/rt-scan16. MEASURED (2026-11-23, probe pair over d5862b0a49, lr2.vs under VS_BYTEROW=1): with
;; rt-scan16 the loop's rung frame never ran. Its DSL frame gapped (VS_UNI_FRAME=why: `UNI-GAP vs.wasm.encode: local
;; l1145` — scan16's v128 needle local, which wuni-local-bytes declares only when w5-body-scan16? finds the call, and its
;; walk reads no node's children) and the byte emitter's frame killed the program link (VS_UNI_FRAME=bytes: rc 81, the
;; link's decoder has no 0xfd prefix: `R 439 253 15 33`, i8x16.splat). So the loop shipped as the boxed fallback: one
;; body of 9,677 instructions, no i64 op, 873 box-i32 calls — 3,886 B and 80.9 us a row against the line arm's 318 B
(defn- -agg-byte-loop-eol [base p hi]
  (let [q (-sym "q")]
    (-list3 (-sym "loop") (-vec2 q p)
            (-list4 (-sym "if") (-list3 (-sym "<") q hi)
                    (-list4 (-sym "if") (-list3 (-sym "=") (-list2 (vs.reader-host/sym "u8" "mmap") (-list3 (-sym "+") base q)) 10)
                            q
                            (-list2 (-sym "recur") (-list2 (-sym "inc") q)))
                    hi))))

(defn- -agg-byte-loop-defn [rg helper]
  (let [nm (-agg-byte-loop-name rg)]
    (if (nil? nm)
      nil
      (let [tab (-sym "tab") leaf (-sym "leaf") base (-sym "base") p (-sym "p") le (-sym "le") ce (-sym "ce")
            hi (-sym "hi") lim (-sym "lim")
            rg2 (-make-vector (-acc-push (-acc6 (-fnth rg 0) (-fnth rg 1) (-fnth rg 2) tab (-fnth rg 4) (-fnth rg 5))
                                         (-fnth rg 6)))
            row (-agg-byte-row rg2 (-make-vector (-acc5 leaf base p ce helper)))
            body (-list4 (-sym "if") row p (-list2 (-sym "recur") (-list3 (-sym "+") le 1)))]
        (-list4 (-sym "defn") (-sym nm)
                (-make-vector (-acc6 tab leaf (-sym "base0") (-sym "lo0") (-sym "hi0") (-sym "lim0")))
                (-list3 (-sym "let")
                        (-make-vector (-acc6 base (-list2 (-sym "long") (-sym "base0"))
                                             hi (-list2 (-sym "long") (-sym "hi0"))
                                             lim (-list2 (-sym "long") (-sym "lim0"))))
                        (-list3 (-sym "loop") (-vec2 p (-list2 (-sym "long") (-sym "lo0")))
                                (-list4 (-sym "if") (-list3 (-sym "<") p lim)
                                        (-list3 (-sym "let")
                                                (-vec2 le (-agg-byte-loop-eol base p hi))
                                                (-list4 (-sym "if")
                                                        (-list4 (-sym "if") (-list3 (-sym "<") le hi)
                                                                (-list4 (-sym "if") (-list3 (-sym "<") p le)
                                                                        (-list3 (-sym "=") (-wc-u8 base (-list3 (-sym "-") le 1)) 13)
                                                                        false)
                                                                false)
                                                        (-list3 (-sym "let") (-vec2 ce (-list3 (-sym "-") le 1)) body)
                                                        (-list3 (-sym "let") (-vec2 ce le) body)))
                                        -1))))))))

;; VS_BYTEROW=trace: the arm's answer wrapped in one BYTEROW line a chunk — the loop's name and where it stopped
(defn- -agg-byte-trace [bname p form]
  (if (byterow-trace?)
    (-list3 (-sym "do") (-list4 (-core-sym "println") "BYTEROW" bname p) form)
    form))

;; THE LINE ARM (the direct fold walk's arm A', 2026-11-14): a source that is a LineRange — a chunk the fold engine cut
;; from a text's ONE leaf (core.vs prog-h-line-chunks), reached through vs.core/prog-h-line-parts' door — is walked by
;; byte offset, F1's arm-1 idiom (-f1-helper): the leaf's byte base computed once ((long (+ (rt-addr leaf) 24))), each
;; line's end found by a byte scan of the loop's own (the first \n at or past the line's start before hi, else hi; a \r
;; before that \n left out — line-range-eol / line-range-line's rule), the line made by vs.core/bw-view. The rows are
;; the LineRange's seq walk's, in its order. The chunk's lines were never split on the caller, so the split is each
;; worker's own. The deopt continues from the row it stopped at over the LineRange of the rows left (lo = that row's
;; start), a seq of its lines for the generic step.
;; MEASURED on pair 23818e80 (2026-11-14, 500,000 rows, one thread): the first body called vs.core/line-range-eol and
;; vs.core/line-range-line once a line — 5.8 µs and 2.3 µs a call from this frame; the scan as a byte loop is 21 ms for
;; the 500,000 lines (probes/proto/proto1.vs, P2b).
;; rg = -agg-loop's [detail kinds fns tab k tier splice]; sv = [lp x] (AT MOST 7 FIXED PARAMS, see -agg-extract-3)
;; SPELLING: the base binding, the scan loop and the \r test are written with the bare names -f1-helper writes
;; (long, +, <, =, inc, dec; vs.core/rt-addr, mmap/u8): the kernel's byte-window pass reads a window intro and a scan
;; loop by their callees' names (program_runtime.vs bw_intro, bw_scan: "the bare and vs.core spellings"), and the
;; clojure.core/ spellings this arm first wrote are neither. -agg-core-shadowed? already refuses a unit that rebinds one.
(defn- -agg-line-byte [base off]
  (-list2 (vs.reader-host/sym "u8" "mmap") (-list3 (-sym "+") base off)))
(defn- -agg-line-arm [rg site wrapped helper sv]
  (let [kinds (-fnth rg 1) fns (-fnth rg 2) tab (-fnth rg 3) k (-fnth rg 4)
        lp (-fnth sv 0) x (-fnth sv 1)
        lf (-agg-t "lf" k) lhi (-agg-t "lhi" k) llim (-agg-t "llim" k) p (-agg-t "lpos" k) le (-agg-t "lle" k)
        base (-agg-t "lbase" k) q (-agg-t "lq" k) ce (-agg-t "lce" k)
        finish (if wrapped (-agg-promote-form tab) (-list2 (-agg-pscr "to-transient!") tab))
        scan (-list3 (-sym "loop") (-vec2 q p)
                     (-list4 (-sym "if") (-list3 (-sym "<") q lhi)
                             (-list4 (-sym "if") (-list3 (-sym "=") (-agg-line-byte base q) 10)
                                     q
                                     (-list2 (-sym "recur") (-list2 (-sym "inc") q)))
                             lhi))
        cr (-list4 (-sym "if") (-list3 (-sym "<") le lhi)
                   (-list4 (-sym "if") (-list3 (-sym "<") p le)
                           (-list4 (-sym "if")
                                   (-list3 (-sym "=") (-agg-line-byte base (-list2 (-sym "dec") le)) 13)
                                   (-list2 (-sym "dec") le)
                                   le)
                           le)
                   le)
        ldeopt (-agg-deopt-form site kinds fns tab wrapped
                                (-list4 (vs.reader-host/sym "prog-h-line-chunk" "vs.core") lf p llim))
        row (-agg-row rg (-vec3 ldeopt (-list2 (-sym "recur") (-list2 (-sym "inc") le)) helper) 0 x)
        bname (-agg-byte-loop-name rg)]
    (-list3 (-sym "let")
            (-make-vector
              (-acc-push (-acc-push (-acc6 lf (-list3 (-core-sym "nth") lp 0)
                                           base (-list2 (-sym "long")
                                                        (-list3 (-sym "+")
                                                                (-list2 (vs.reader-host/sym "rt-addr" "vs.core") lf)
                                                                24))
                                           lhi (-list2 (-sym "long") (-list3 (-core-sym "nth") lp 2)))
                                    llim)
                         (-list2 (-sym "long") (-list3 (-core-sym "nth") lp 3))))
            (if (nil? bname)
              (-list3 (-sym "loop") (-vec2 p (-list2 (-core-sym "long") (-list3 (-core-sym "nth") lp 1)))
                      (-list4 (-sym "if") (-list3 (-core-sym "<") p llim)
                              (-list3 (-sym "let")
                                      (-vec6 le scan ce cr x (-list4 (vs.reader-host/sym "bw-view" "vs.core") lf p ce))
                                      row)
                              finish))
              ;; THE BYTE LOOP (-agg-byte-loop-defn): the chunk's rows walked by one call of the site's own defn, a rung
              ;; frame; it answers -1 (every row in the table) or the start of the row it hands back — the deopt
              ;; continues from there, as the per-row arm's does
              (-list3 (-sym "let")
                      (-vec2 p (-list2 (-sym "long")
                                       (-make-list (-acc-push (-acc6 (-sym bname) tab lf base
                                                                     (-list2 (-core-sym "long") (-list3 (-core-sym "nth") lp 1))
                                                                     lhi)
                                                              llim))))
                      (-agg-byte-trace bname p
                                       (-list4 (-sym "if") (-list3 (-sym "<") p 0) finish ldeopt)))))))

;; the P1 loop over the site's source: the LINE arm (a LineRange chunk, -agg-line-arm above), the WINDOW arm (O2.2,
;; -agg-window-arm above: a partition-all chunk over a vector or a kernel VEC, through vs.core/rt-window-parts),
;; then an indexed arm and a seq arm.
;; cf = [kinds fns src wrapped splice] (5 items; splice -agg-splice-of's descriptor or nil, carried as rg's seventh item
;; into the row of all four arms — line, window, indexed, seq), passed through by agg-emit-site (AT MOST
;; 7 FIXED PARAMS, see -agg-extract-3)
(defn- -agg-loop [site detail cf k tier helper]
  (let [kinds (-fnth cf 0)
        fns (-fnth cf 1)
        src (-fnth cf 2)
        wrapped (-fnth cf 3)
        tab (-agg-t "tab" k)
        s (-agg-t "s" k)
        n (-agg-t "n" k)
        i (-agg-t "i" k)
        c (-agg-t "c" k)
        x (-agg-t "x" k)
        wp (-agg-t "wp" k)
        lp (-agg-t "lp" k)
        rg (-make-vector (-acc-push (-acc6 detail kinds fns tab k tier) (-fnth cf 4)))
        idx-row (-agg-row rg
                          (-vec3 (-agg-deopt-form site kinds fns tab wrapped
                                                  (-list3 (-core-sym "drop") i s))
                                 (-list2 (-sym "recur") (-list2 (-core-sym "inc") i))
                                 helper)
                          0 x)
        seq-row (-agg-row rg
                          (-vec3 (-agg-deopt-form site kinds fns tab wrapped c)
                                 (-list2 (-sym "recur") (-list2 (-core-sym "next") c))
                                 helper)
                          0 x)]
    (-list3 (-sym "let") (-vec2 s src)
            (-list3 (-sym "let") (-vec2 lp (-list2 (vs.reader-host/sym "prog-h-line-parts" "vs.core") s))
            (-list4 (-sym "if") lp
                    (-agg-line-arm rg site wrapped helper (-vec2 lp x))
            (-list3 (-sym "let") (-vec2 wp (-list2 (vs.reader-host/sym "rt-window-parts" "vs.core") s))
            (-list4 (-sym "if") wp
                    (-agg-window-arm rg site wrapped helper (-vec2 wp x))
            (-list4 (-sym "if")
                    (-list2 (vs.reader-host/sym "rt-indexed?" "vs.core") s)
                    (-list3 (-sym "let")
                            (-vec2 n (-list2 (-core-sym "count") s))
                            (-list3 (-sym "loop") (-vec2 i 0)
                                    (-list4 (-sym "if")
                                            (-list3 (-core-sym "<") i n)
                                            (-list3 (-sym "let")
                                                    (-vec2 x
                                                           (-list3 (-core-sym "nth")
                                                                   s i))
                                                    idx-row)
                                            (if wrapped (-agg-promote-form tab) (-list2 (-agg-pscr "to-transient!") tab)))))
                    (-list3 (-sym "loop") (-vec2 c (-list2 (-core-sym "seq") s))
                            (-list4 (-sym "if") c
                                    (-list3 (-sym "let")
                                            (-vec2 x
                                                   (-list2 (-core-sym "first") c))
                                            seq-row)
                                    (if wrapped (-agg-promote-form tab) (-list2 (-agg-pscr "to-transient!") tab))))))))))))

;; agg-emit-site: the lowered form for a recognised site. `site` is the
;; (reduce …) form as written, `orig` the whole original node (the persistent!
;; wrapper included when wrapped), detail/kind from agg-recognise, cf = [kinds
;; fns src wrapped splice] (5 items: the CF decomposition, the persistent! flag and -agg-splice-of's descriptor or nil,
;; passed through to -agg-loop — AT MOST 7 FIXED PARAMS, see -agg-extract-3), k the site
;; counter, tier 1 | 2.
;; THE GUARD (C-9): the lowering runs while the step's var holds what <step>__aggcap froze when the unit loaded, else
;; orig. A spliced site (O6.2, -agg-splice-of) runs the last stage's body as written, never its var, so its guard reads
;; the stage's var too, against the stage's own capture def: (if (if (identical? (deref (var step)) step__aggcap)
;; (identical? (deref (var stage)) stage__aggcap) false) lowered orig). MEASURED on pair 756da5f9 before the splice
;; (speed/impl/d/redef/ and redef2/, 3:15-3:17 AM ET 2026-11-10; vanilla's stage and step shapes, each fused fold beside
;; the same fold under no-fuse): alter-var-root of the stage at run time, a top-level alter-var-root of the stage or of
;; the step between its defn and the site — fused and no-fuse alike answer the original fns: a defn's symbol is linked
;; directly in value position as in call position ((row-a "z;9.9") ["z" 99] while ((deref (var row-a)) "z;9.9")
;; ["A:z;9.9" 70]), so (map stage xs) never reads the var; with-redefs of the stage named in an earlier form (the site's
;; call then reads the var) — fused answered the redefined fn, no-fuse the original: value position is linked directly
;; even for a with-redefs'd name. Spliced, that site's guard fails under the with-redefs and orig runs, as no-fuse does.
(defn agg-emit-site [site orig detail kind cf k tier]
  (let [rf (-fnth site 1)
        step-name (reader-symbol-name rf)
        cap (-sym (str step-name "__aggcap"))
        sd (-fnth cf 4)
        ok (if sd
             (-list4 (-sym "if") (-agg-var-check rf cap)
                     (loop [i (- (vs.form-runtime/formCount (-fnth sd 4)) 1)
                            acc (-agg-var-check (-fnth sd 2) (-sym (str (-fnth sd 3) "__aggcap")))]
                       (if (< i 0)
                         acc
                         (recur (- i 1)
                                (-list4 (-sym "if")
                                        (-agg-var-check (-sym (-fnth (-fnth sd 4) i))
                                                        (-sym (str (-fnth (-fnth sd 4) i) "__aggcap")))
                                        acc
                                        false))))
                     false)
             (-agg-var-check rf cap))]
    (if (-kw-is? kind "p1")
      (let [tab (-agg-t "tab" k)
            helper (-sym (str step-name "__agg"))]
        (-list2 (-sym "no-fuse")
                (-list4 (-sym "if") ok
                        (-list3 (-sym "let")
                                (-vec2 tab (-agg-open-call detail tab))
                                (-list4 (-sym "if")
                                        (-list2 (-core-sym "nil?") tab) orig
                                        (-list3 (-sym "try")
                                                (-agg-loop site detail cf k tier
                                                           helper)
                                                (-list2 (-sym "finally")
                                                        (-list2 (-agg-pscr "close!")
                                                                tab)))))
                        orig)))
      ;; :p2 — a checked call of the generated merge defn over bound chunks
      (let [chunks (-agg-t "chunks" k)
            r (-agg-t "r" k)
            helper (-sym (str step-name "__aggmerge"))
            fallback (-list4 (-sym "reduce") rf (-fnth site 2) chunks)]
        (-list2 (-sym "no-fuse")
                (-list4 (-sym "if") (-agg-var-check rf cap)
                        (-list3 (-sym "let") (-vec2 chunks (-fnth site 3))
                                (-list3 (-sym "let")
                                        (-vec2 r (-list2 helper chunks))
                                        (-list4 (-sym "if")
                                                (-list2 (-core-sym "nil?") r)
                                                fallback
                                                (-list4 (-sym "if")
                                                        (-list3 (-core-sym "identical?")
                                                                r
                                                                (-agg-pscr "deopt"))
                                                        fallback r))))
                        orig))))))

;; the generated tier-1 helper's row: nf stage! calls then add! (2026-11-14: restored from the form pair c0ed2a39 was
;; built with). SPEED-UNIT-2 item E had replaced it by ONE fused call, (add-row! tab name v0 … v6), on an ESTIMATE of
;; -0.5 … -0.7 us a row. MEASURED on pair f6f77930 (probes/pscr_cost.vs, one thread, 250,000 rows over 407 stations, the
;; same table both ways): add-row! 1,833 ms, stage! x4 + add! 837 ms, the loop alone 594 ms — 4.96 us a row against
;; 0.97. A call of nine operands is past this compiler's fixed-operand limit (the rule -agg-extract-3 states for
;; params) and takes the many-operand path on every row; five calls of two to four operands do not. It is the whole of
;; the composed tree's loss on vanilla_1brc against the stock pair (the lowered loop 2,792 ms against 1,894 per
;; 250,000 rows with every primitive as fast or faster; probes/cost_min.vs).
(defn- -agg-helper-row [ops n tab t]
  (loop [i (- n 1)
         acc (-list3 (-agg-pscr "add!") tab (-sym "name"))]
    (if (< i 0)
      acc
      (let [o (-fnth (-fnth ops i) 1)]
        (recur (- i 1)
               (-list3 (-sym "do")
                       (-list4 (-agg-pscr "stage!") tab i (if (reader-keyword? o) t o))
                       acc))))))
;; the generated tier-1 helper: (defn <step>__agg [tab name t] …) — its parameter edge is the one door that unboxes t
;; (vs.core/rt-int32?: rt-long? is the kernel's lngp, which admits integral doubles, BigInts and Longs past 2^53, and the
;; table stores lngv's truncation — MEASURED 2026-11-09, F5 review: parse-double rows came back as Longs, 2^53+1 rounded). Each field's incoming operand (t, or the field's constant) is staged, then add! probes: a miss
;; stores the staged words as the entry (-agg-admit lets a P1 site lower only when every field's INI is its operand),
;; a hit combines them by the header's spec bytes. Answers add-row!'s 0, or 2 = deopt, nothing stored (the loop's test).
;; The key door: pscr_probe traps (`unreachable`) on a key string_is_string refuses (vs.core/rt-str? is that predicate,
;; and it also answers true for keywords and symbols, whose key bytes the table was never validated over), so only a
;; (string? name) key reaches add!; any other key deopts to the generic step from that row.
(defn- -agg-helper-defn [step-name detail]
  (let [ops (-fnth detail 8)
        n (vs.form-runtime/formCount ops)
        t (-sym "t")
        tab (-sym "tab")
        body (-agg-helper-row ops n tab t)]
    (-list4 (-sym "defn") (-sym (str step-name "__agg"))
            (-make-vector (-acc-push (-acc-push (-acc1 tab) (-sym "name")) t))
            (-list4 (-sym "if")
                    (-list2 (vs.reader-host/sym "rt-int32?" "vs.core") t)
                    (-list4 (-sym "if") (-list2 (-core-sym "string?") (-sym "name")) body 2)
                    2))))

;; the generated P2 merge defn: (defn <merge>__aggmerge [chunks] …)
(defn- -agg-merge-defn [merge-name detail]
  (let [tab (-sym "tab")
        r (-sym "r")
        fold (-list4 (-core-sym "reduce")
                     (-list3 (-sym "fn") (-vec2 (-sym "t") (-sym "m"))
                             (-list4 (-sym "if")
                                     (-list3 (-core-sym "identical?") (-sym "t")
                                             (-agg-pscr "deopt"))
                                     (-agg-pscr "deopt")
                                     (-list3 (-agg-pscr "absorb!") (-sym "t")
                                             (-sym "m"))))
                     tab (-sym "chunks"))]
    (-list4 (-sym "defn") (-sym (str merge-name "__aggmerge"))
            (-make-vector (-acc1 (-sym "chunks")))
            (-list2 (-sym "no-fuse")
                    (-list3 (-sym "let") (-vec2 tab (-agg-open-call detail tab))
                            (-list4 (-sym "if") (-list2 (-core-sym "nil?") tab)
                                    nil
                                    (-list3 (-sym "try")
                                            (-list3 (-sym "let") (-vec2 r fold)
                                                    (-list4 (-sym "if")
                                                            (-list3 (-core-sym "identical?")
                                                                    r
                                                                    (-agg-pscr "deopt"))
                                                            (-agg-pscr "deopt")
                                                            (-list2 (-agg-pscr "promote")
                                                                    tab)))
                                            (-list2 (-sym "finally")
                                                    (-list2 (-agg-pscr "close!")
                                                            tab)))))))))

;; the C-9 capture def: (def <step>__aggcap (deref (var <step>))) — and a spliced stage's, (def <stage>__aggcap …) (O6.2,
;; -agg-try-site) — freezes the var's root at this point of the unit's
;; load (= compile time for the sites below it), read the way -agg-var-check reads it. MEASURED 2026-11-09 on candidate
;; f5ddd9c3: a symbol reference and (deref (var f)) are two objects, each stable — (identical? f f) and (identical?
;; (deref (var f)) (deref (var f))) true, (identical? (deref (var f)) f) false — so the capture (def cap f) failed the
;; check on every call and every lowered site ran its original form (vanilla fold 29.4 s, PSCR stats [0 0]).
(defn- -agg-cap-defn [rf step-name]
  (-list3 (-sym "def") (-sym (str step-name "__aggcap"))
          (-list2 (-core-sym "deref") (-list2 (-sym "var") rf))))

;; ── the walk ──────────────────────────────────────────────────────────────────
;; st (threaded, never an atom): [k helpers caps verdicts helper-names
;; cap-names]; helpers/caps/verdicts/names are vector forms of defn forms /
;; [qname kind refusal tier] verdicts / name strings.
(defn- -agg-vec-push [v x]
  (-make-vector (-acc-push (-acc-from v 0) x)))

;; the walk state st, extended for the splice barrier (design SS3.5): [k helpers caps verdicts helper-names
;; cap-names prefix-poison] -- prefix-poison the seventh item, as sd was carried before it
(defn- -agg-st7 [k helpers caps verdicts hnames cnames poison]
  (-make-vector (-acc-push (-acc6 k helpers caps verdicts hnames cnames) poison)))
(defn- -agg-st-set6 [st v]
  (-agg-st7 (-fnth st 0) (-fnth st 1) (-fnth st 2) (-fnth st 3) (-fnth st 4) (-fnth st 5) v))
;; heads that poison the rest of the current root for a splice (design SS1 D/E): a with-redefs-family or
;; meaning-shift head anywhere; a def-like head except the root form's own (top?)
(defn- -agg-poison-head? [hn top?]
  (if (nil? hn)
    false
    (if (or (-val-eq hn "with-redefs") (-val-eq hn "with-redefs-fn") (-val-eq hn "binding") (-val-eq hn "with-bindings")
            (-val-eq hn "ns") (-val-eq hn "in-ns") (-val-eq hn "refer") (-val-eq hn "require") (-val-eq hn "use")
            (-val-eq hn "import") (-val-eq hn "alter-var-root") (-val-eq hn "alter-meta!") (-val-eq hn "intern")
            (-val-eq hn "create-ns") (-val-eq hn "ns-unmap") (-val-eq hn "set!"))
      true
      (if (or (-val-eq hn "def") (-val-eq hn "defn") (-val-eq hn "defn-") (-val-eq hn "defmacro")
              (-val-eq hn "defonce") (-val-eq hn "declare"))
        (not top?)
        false))))

(defn- -agg-in-strs? [v s]
  (let [n (vs.form-runtime/formCount v)]
    (loop [i 0]
      (if (< i n) (if (-val-eq (-fnth v i) s) true (recur (+ i 1))) false))))

(defn- -agg-local? [locals nm]
  (let [n (vs.form-runtime/formCount locals)]
    (loop [i 0]
      (if (< i n) (if (-val-eq (-fnth locals i) nm) true (recur (+ i 1))) false))))

(defn- -agg-rev [v]
  (let [n (vs.form-runtime/formCount v)]
    (-make-vector (loop [i (- n 1)
                         a (-acc0)]
                    (if (< i 0) a (recur (- i 1) (-acc-push a (-fnth v i))))))))

;; the locals a form's children see (f1-form-locals' over-approximation,
;; ported to this file's accessors)
(defn- -agg-form-locals [f locals]
  (let [n (vs.form-runtime/formCount f)
        h (if (> n 0) (-fnth f 0) nil)
        hn (if (if (nil? h) false (reader-symbol? h))
             (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) "")
             "")]
    (cond
      (or (-val-eq hn "fn") (-val-eq hn "fn*") (-val-eq hn "defn")
          (-val-eq hn "defn-") (-val-eq hn "letfn"))
      (loop [i 1
             l locals]
        (if (< i n)
          (let [x (-fnth f i)]
            (recur (+ i 1)
                   (cond
                     (reader-symbol? x) (add-binding-locals x l)
                     (vs.form-runtime/isVector x)
                     (let [m (vs.form-runtime/formCount x)]
                       (loop [j 0
                              l2 (add-binding-locals x l)]
                         (if (< j m)
                           (let [y (-fnth x j)]
                             (recur (+ j 1)
                                    (if (if (vs.form-runtime/isList y)
                                          (> (vs.form-runtime/formCount y) 1)
                                          false)
                                      (add-binding-locals (-fnth y 1)
                                                          (add-binding-locals (-fnth
                                                                                y
                                                                                0)
                                                                              l2))
                                      l2)))
                           l2)))
                     (if (vs.form-runtime/isList x)
                       (if (> (vs.form-runtime/formCount x) 0)
                         (vs.form-runtime/isVector (-fnth x 0))
                         false)
                       false)
                     (add-binding-locals (-fnth x 0) l) :else
                     l)))
          l))
      :else
      (let [l (loop [i 0
                     l locals]
                (if (< i n)
                  (let [x (-fnth f i)]
                    (recur (+ i 1)
                           (if (vs.form-runtime/isVector x)
                             (add-binding-locals x l)
                             l)))
                  l))]
        (cond
          (if (or (-val-eq hn "catch") (-val-eq hn "as->")) (> n 2) false)
          (add-binding-locals (-fnth f 2) l)
          (if (or (-val-eq hn "areduce") (-val-eq hn "amap")) (> n 3) false)
          (add-binding-locals (-fnth f 3) (add-binding-locals (-fnth f 2) l))
          :else l)))))

;; is the name nm defined by this unit (a defs entry under qprefix)? such a
;; def shadows clojure.core's name at every site in the unit
(defn- -agg-defs-name? [defs qprefix nm]
  (not (nil? (-agg-defs-find defs (str qprefix nm)))))

;; a bare core name at a site resolves to clojure.core: not bound by an enclosing local, not a user macro of the unit,
;; not a def of the unit (-agg-stage-kind's checks). MEASURED 2026-11-09 (F5 review): a parameter named reduce, or a
;; unit def of max, was lowered as clojure.core's once the lowered path ran — a wrong answer.
(defn- -agg-core-ok? [nm locals defs qprefix macroheads]
  (and (not (-agg-local? locals nm)) (not (-agg-in-strs? macroheads nm))
       (not (-agg-defs-name? defs qprefix nm))))

;; a site head symbol naming clojure.core's nm: qualified clojure.core/, or bare and -agg-core-ok?
(defn- -agg-head-core-ok? [h nm locals defs qprefix macroheads]
  (if (reader-symbol? h)
    (if (nil? (reader-symbol-ns h))
      (-agg-core-ok? nm locals defs qprefix macroheads)
      (-val-eq (reader-symbol-ns h) "clojure.core"))
    false))

;; the names a lowered P1 site takes as clojure.core's in the step and at the site: any of them defined in the unit
;; refuses the site (:core-shadowed). A step required from another namespace is read against the site's unit — its own
;; namespace's refers and exclusions are not visible here (master plan D14, O1.5)
(defn- -agg-core-shadowed? [defs qprefix]
  (let [nms ["min" "max" "+" "inc" "dec" "unchecked-add" "unchecked-inc" "bit-or" "bit-and" "nth" "get" "assoc!"
             "persistent!" "transient" "reduce" "map" "filter" "remove" "keep" "long" "<" "="]
        n (vs.form-runtime/formCount nms)]
    (loop [i 0]
      (if (< i n)
        (if (-agg-defs-name? defs qprefix (-fnth nms i)) true (recur (+ i 1)))
        false))))

;; a chain link of the stage decomposition: (map|filter|remove|keep f coll),
;; the head clojure.core's by the walk's checks (bare, not local, not a user
;; macro, not shadowed by a unit def)
(defn- -agg-stage-kind [c macroheads locals defs qprefix]
  (if (and (vs.form-runtime/isList c) (= (vs.form-runtime/formCount c) 3))
    (let [h (-fnth c 0)
          nm (if (reader-symbol? h)
               (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) nil)
               nil)]
      (if (and nm
               (or (-val-eq nm "map") (-val-eq nm "filter")
                   (-val-eq nm "remove") (-val-eq nm "keep"))
               (not (-agg-local? locals nm)) (not (-agg-in-strs? macroheads nm))
               (not (-agg-defs-name? defs qprefix nm)))
        nm
        nil))
    nil))

;; CF's decomposition of a reduce site's COLL, mirrored from f1-site:
;; [kinds fns src] (element-meets order) or nil when there is no stage
(defn- -agg-decompose [coll macroheads locals defs qprefix]
  (loop [c coll
         ks (-acc0)
         gs (-acc0)
         m 0]
    (let [kd (-agg-stage-kind c macroheads locals defs qprefix)]
      (if (nil? kd)
        (if (= m 0)
          nil
          (-vec3 (-agg-rev (-make-vector ks)) (-agg-rev (-make-vector gs)) c))
        (recur (-fnth c 2) (-acc-push ks kd) (-acc-push gs (-fnth c 1)) (+ m 1))))))

;; the pure roster for stage fns the unit does not define (clojure.core's own
;; 1-arg fns a stage may name; anything else must carry a "pure" verdict)
(defn- -agg-pure-roster []
  (-make-vector (-acc-into (-acc0)
                           ["inc"
                            "dec"
                            "identity"
                            "str"
                            "keyword"
                            "name"
                            "count"
                            "first"
                            "second"
                            "rest"
                            "not"
                            "long"
                            "int"
                            "char"
                            "boolean"
                            "pos?"
                            "neg?"
                            "zero?"
                            "odd?"
                            "even?"])))

(defn- -agg-stage-pure? [g locals defs qprefix]
  (if (reader-symbol? g)
    (let [nm (reader-symbol-name g)
          ns (reader-symbol-ns g)]
      (if (-agg-local? locals nm)
        false
        (let [ent (if (nil? ns)
                    (-agg-defs-find defs (str qprefix nm))
                    (if
                      (or (-val-eq ns "clojure.core") (-val-eq ns "cljs.core"))
                      nil
                      (-agg-defs-find defs (str ns "/" nm))))]
          (if (nil? ent)
            (if (or (nil? ns) (-val-eq ns "clojure.core")
                    (-val-eq ns "cljs.core"))
              (-agg-in-strs? (-agg-pure-roster) nm)
              false)
            (-val-eq (-fnth ent 3) "pure")))))
    false))

;; ── O6.2's F5-site case: the last stage spliced into the row (vanilla speed unit, 2026-11-10; CHANGE-LIST §3.D) ────
;; A P1 site whose LAST stage is (map g …), g a single-arity defn of this unit noted "pure" whose every tail is a vector
;; literal [e0 e1], is lowered with g's body in place of the call (-agg-row, -agg-splice-tails): the row binds g's param
;; to the element and each tail binds the step's key and value to e0 and e1, so the [name t] vector the step took apart
;; with (nth y 0 nil) / (nth y 1 nil) is never built. g keeps its defn: the deopt's continuation and the guard's fallback
;; call it by name, and agg-emit-site's guard tests g's var against g's own capture def (-agg-cap-defn, added by
;; -agg-try-site as the step's is) as it tests the step's.
;; MEASURED (the parse reader, speed/parse/e2e/h.vs on pair ef1da003, 500k rows, plain wasmtime, hashes exact): variant C,
;; which is variant B with parse-line's vector taken apart at the site BY HAND, against B — fold 4,834 / 4,894 / 4,849 ->
;; 4,962 / 3,634 / 3,617 ms, -2.43 µs/row min-to-min; p4x micro: the vector -1.29 µs/row (leg:k.vc, two leg:k.vp, its
;; rt-drop-own walk and its toss), the two nth reads -0.32. The emitted splice is measured only by the post-landing bench.
;; ADMISSION. The body moves from its defn's scope into the site's, so it is admitted only when every name it reads or
;; binds keeps its meaning there; any other site keeps the call (today's form):
;;   - the last stage is map over a bare symbol g; g's unit def (under qprefix) has the verdict "pure" and no :dynamic,
;;     :twice-defined, :macro or :prim-hint flag (:prim-hint, analyzer.vs agg-prim-hint?: a call of g converts its
;;     argument by a fixed param's own ^long / ^double, or its value by a return hint — the let the splice writes would
;;     convert nothing); -agg-defn-parts gives one params vector holding one plain symbol (not &);
;;   - following only let / let* / if with an else / do, every tail is a 2-element vector literal;
;;   - no symbol recur, loop, loop*, fn, fn*, letfn, letfn* or try anywhere in it (a recur would leave g for the loop);
;;   - every free symbol (-agg-splice-scope-ok?: free of g's param and of the plain-symbol bindings of the lets around
;;     it, every other symbol counted free) is no local of the site, has no __agg in its name (the lowering's
;;     temporaries and generated defs), is not g's own name, and names no def of the unit noted after g (in g it
;;     resolved before that def existed), no unit macro (expanded again at the site), no twice-defined name and no name
;;     whose meaning shifted after g was noted (-agg-shifted?, the analyzer's record agg-shifts: a with-redefs mark, a
;;     declare, a refers change or an ns form — the copy at the site is analyzed under the namespace's later state);
;;   - no name the body binds is one the row writes beneath it (-agg-splice-reserved: a stage that let-binds reduce
;;     would hand the deopt's (reduce …) its local); a form other than a plain let is not read for its bindings, so every
;;     symbol in a non-head position of one is held to this.
;; Beyond CHANGE-LIST §3.D's list, each only refusing: g's own name, a def noted after g, a unit macro, a twice-defined
;; name, loop* and letfn*, a primitive hint, a meaning shift. NOT RUN before the mint (corpus code runs once minted and
;; linked); agg_stage_splice_test.vs's walk rows run this decision through vs.macros/agg-walk-form.
;; SUPERSEDED by the barrier below (-agg-splice-barrier?, clause F1): a g whose own name is with-redefs-marked is
;; now REFUSED -- the review's confirmed finding 3 (2026-11-10) stood when admission was a denylist; under the
;; allowlist the stage's mark state at its note time and at the site must be provably equal, and for g itself the
;; mark refuses outright (the c0ed2a39 measurement in agg_stage_splice_test.vs, with-redefs-of-the-stage). Runtime
;; moves of an admitted stage's var remain the guard's case (agg-emit-site), as before.

;; every tail of b, following only let / let* / if with an else / do, is a 2-element vector literal
(defn- -agg-splice-tails-ok? [b]
  (if (vs.form-runtime/isVector b)
    (= (vs.form-runtime/formCount b) 2)
    (if (vs.form-runtime/isList b)
      (let [hn (-agg-head b)
            n (vs.form-runtime/formCount b)]
        (cond
          (or (-val-eq hn "let") (-val-eq hn "let*"))
          (if (> n 2)
            (if (vs.form-runtime/isVector (-fnth b 1)) (-agg-splice-tails-ok? (-fnth b (- n 1))) false)
            false)
          (-val-eq hn "if")
          (if (= n 4)
            (if (-agg-splice-tails-ok? (-fnth b 2)) (-agg-splice-tails-ok? (-fnth b 3)) false)
            false)
          (-val-eq hn "do")
          (if (> n 1) (-agg-splice-tails-ok? (-fnth b (- n 1))) false)
          :else false))
      false)))

;; does f hold, outside (quote …), a symbol (of any namespace) named recur, loop, loop*, fn, fn*, letfn, letfn* or try
(defn- -agg-splice-forbidden? [f]
  (if (reader-symbol? f)
    (let [nm (reader-symbol-name f)]
      (or (-val-eq nm "recur") (-val-eq nm "loop") (-val-eq nm "loop*") (-val-eq nm "fn") (-val-eq nm "fn*")
          (-val-eq nm "letfn") (-val-eq nm "letfn*") (-val-eq nm "try")))
    (if (-coll-form? f)
      (if (if (vs.form-runtime/isList f) (-val-eq (-agg-head f) "quote") false)
        false
        (let [n (vs.form-runtime/formCount f)]
          (loop [i 0]
            (if (< i n) (if (-agg-splice-forbidden? (-fnth f i)) true (recur (+ i 1))) false))))
      false)))

;; the index of qname's entry in defs (note order), or -1
(defn- -agg-defs-index [defs qname]
  (let [n (vs.form-runtime/formCount defs)]
    (loop [i 0]
      (if (< i n)
        (if (-val-eq (-fnth (-fnth defs i) 0) qname) i (recur (+ i 1)))
        -1))))

;; the bare names the row writes beneath the spliced body, in its tails' scope: -agg-row-step's let, if and helper
;; (<step>__agg; tier 2's -agg-machine-inline adds do), -agg-deopt-form's let, no-fuse, persistent!, reduce and transient,
;; the step as written, -agg-chain-form's stage kinds and fns as written, the arms' recur, the splice's own let. Every
;; other name in those forms has __agg in it. A FORM THAT ADDS A BARE NAME BENEATH THE STAGE ADDS IT HERE.
(defn- -agg-splice-reserved [rf fns]
  (let [n (vs.form-runtime/formCount fns)]
    (-make-vector (loop [i 0
                         a (-acc-into (-acc0) ["let" "if" "do" "recur" "no-fuse" "persistent!" "reduce" "transient"
                                               "map" "filter" "remove" "keep"])]
                    (if (< i n)
                      (recur (+ i 1) (-acc-push a (let [g (-fnth fns i)] (if (reader-symbol? g) (reader-symbol-name g) ""))))
                      (-acc-push a (reader-symbol-name rf)))))))

;; g's own names, as its body may spell them: the def's name, and a named fn's own in (def g (fn h …))
(defn- -agg-splice-selfs [form]
  (let [s (-fnth form 1)
        nm (if (reader-symbol? s) (reader-symbol-name s) "")
        init (if (-val-eq (-agg-head form) "def") (-fnth form 2) nil)
        h (if (if (nil? init) false (vs.form-runtime/isList init)) (-fnth init 1) nil)]
    (if (reader-symbol? h)
      (-vec2 nm (reader-symbol-name h))
      (-vec1 nm))))

;; a let / let* whose binding vector pairs a plain symbol with each init
(defn- -agg-splice-plain-let? [f]
  (if (> (vs.form-runtime/formCount f) 1)
    (let [bv (-fnth f 1)]
      (if (vs.form-runtime/isVector bv)
        (let [m (vs.form-runtime/formCount bv)]
          (loop [i 0]
            (if (< i m)
              (if (< (+ i 1) m)
                (if (-agg-sym? (-fnth bv i)) (recur (+ i 2)) false)
                false)
              true)))
        false))
    false))

;; does the meaning-shift record (analyzer.vs agg-shifts: [qname n] entries, n the count of noted defs when the
;; namespace's analysis state changed) hold the name nm under qprefix, or qprefix's every name (qname = qprefix, the
;; empty name: a refers change or an ns form), with n > sidx — a change after g was noted, so g's body read nm before it
(defn- -agg-shifted? [shifts qprefix nm sidx]
  (if (nil? shifts)
    false
    (let [n (vs.form-runtime/formCount shifts)
          q (str qprefix nm)]
      (loop [i 0]
        (if (< i n)
          (let [e (-fnth shifts i)
                eq (-fnth e 0)]
            (if (if (> (-fnth e 1) sidx) (or (-val-eq eq q) (-val-eq eq qprefix)) false)
              true
              (recur (+ i 1))))
          false)))))

;; a free symbol nm of g's body, read at the site (sc as -agg-splice-scope-ok?'s)
(defn- -agg-splice-free-ok? [nm sc]
  (if (-agg-local? (-fnth sc 0) nm)
    false
    (if (-agg-in-strs? (-fnth sc 4) nm)
      false
      (if (-agg-shifted? (-fnth sc 6) (-fnth sc 2) nm (-fnth sc 3))
        false
        (let [defs (-fnth sc 1)
              j (-agg-defs-index defs (str (-fnth sc 2) nm))]
          (if (< j 0)
            true
            (if (> j (-fnth sc 3))
              false
              (let [fl (-fnth (-fnth defs j) 2)]
                (if (-agg-flags-has? fl (-kw "macro"))
                  false
                  (not (-agg-flags-has? fl (-kw "twice-defined"))))))))))))

;; sc = [locals defs qprefix sidx selfs reserved shifts] (7 items: the site's locals, the unit's defs, qprefix, g's index
;; in defs, -agg-splice-selfs, -agg-splice-reserved, the meaning-shift record — wctx's fourth item), env the names bound
;; around f in g (its param, the plain-symbol bindings of the lets f is in), head? true for a list's first item: does
;; every symbol of f mean at the site what it meant in g?
(defn- -agg-splice-scope-ok? [f sc env head?]
  (cond
    (reader-symbol? f)
    (let [nm (reader-symbol-name f)]
      (cond
        (>= (.indexOf nm "__agg") 0) false
        (not (nil? (reader-symbol-ns f))) true
        ;; in a non-head position a symbol may be a binding (no form but a plain let is read for its bindings)
        (if head? false (-agg-in-strs? (-fnth sc 5) nm)) false
        (-agg-in-strs? env nm) true
        :else (-agg-splice-free-ok? nm sc)))
    (not (-coll-form? f)) true
    (if (vs.form-runtime/isList f) (-val-eq (-agg-head f) "quote") false) true
    (if (vs.form-runtime/isList f)
      (if (or (-val-eq (-agg-head f) "let") (-val-eq (-agg-head f) "let*")) (-agg-splice-plain-let? f) false)
      false)
    ;; a plain let: each init read with the names bound before it, each name bound held to __agg and
    ;; -agg-splice-reserved, the body read with them all
    (let [bv (-fnth f 1)
          m (vs.form-runtime/formCount bv)
          n (vs.form-runtime/formCount f)]
      (if (-agg-splice-scope-ok? (-fnth f 0) sc env true)
        (loop [i 0
               e env]
          (if (< i m)
            (let [s (-fnth bv i)
                  nm (if (reader-symbol? s) (reader-symbol-name s) "")]
              (if (if (-agg-splice-scope-ok? (-fnth bv (+ i 1)) sc e false)
                    (if (>= (.indexOf nm "__agg") 0) false (not (-agg-in-strs? (-fnth sc 5) nm)))
                    false)
                (recur (+ i 2) (-agg-vec-push e nm))
                false))
            (loop [j 2]
              (if (< j n)
                (if (-agg-splice-scope-ok? (-fnth f j) sc e false) (recur (+ j 1)) false)
                true))))
        false))
    :else
    (let [n (vs.form-runtime/formCount f)
          lst (vs.form-runtime/isList f)]
      (loop [i 0]
        (if (< i n)
          (if (-agg-splice-scope-ok? (-fnth f i) sc env (if lst (= i 0) false)) (recur (+ i 1)) false)
          true)))))

;; O6.2's F5-site splice is ON by default (the Landing B flip: the allowlist barrier below landed with the switch
;; off in the combined build, FREEZE §B.7, and the design's six-point criterion — incl. the positive control and
;; the -2.6 µs/row re-measurement — passed on that pair); VS_F5_SPLICE=0 turns it off. Its admission was not sound
;; by construction before the barrier: the fix review of 2026-11-10 (wc2698m3m, every finding probed on pair
;; 756da5f9) found splices admitted where the answer differs from no-fuse — a def or declare inside a fn or let
;; body between the stage and the site, a meaning shift earlier in the site's own root form (a top-level do's
;; children, clojure.core/with-redefs, a with-redefs a user macro expands to), a return :tag in the defn's attr
;; map, a metadata-only redefinition, a same-text re-def under a new namespace context. MASTER-PLAN §6: a
;; default-on rewrite keeps Clojure's answers — so a stage splices only when the barrier ALSO proves nothing
;; between its def and the site can change what a name of its body means. The machinery stays either way: the
;; walk rows of agg_stage_splice_test drive it with f5-splice-force!.
(def f5-splice-mode (atom 0))
(defn f5-splice-on? []
  (let [m (deref f5-splice-mode)]
    (if (= m 0)
      (let [b (not (= (System/getenv "VS_F5_SPLICE") "0"))]
        (reset! f5-splice-mode (if b 2 1))
        b)
      (= m 2))))
;; the switch set from a program (agg_stage_splice_test's walk rows run the machinery with it on); answers on
(defn f5-splice-force! [on]
  (reset! f5-splice-mode (if on 2 1))
  on)


;; ── O6.2's SPLICE BARRIER (design O6.2-SPLICE-BARRIER-DESIGN.md SS1/SS3.4-6): the allowlist admission ──────────
;; -agg-splice-of's B1 checks above stand; a site splices only when -agg-splice-barrier? ALSO proves, over the
;; analyzer's census (wctx's fifth item: [entries def-epochs mark-epochs epoch site-root-idx], analyzer.vs
;; agg-census-pack), clauses B2/B3/C/D/F/G/U of the design. Any clause that cannot be evaluated is false.
;; Census entry: [qname root-idx depth form-hash kind], kind :def | :shift | :macro | :binder.

(defn- -agg-special-head? [nm]
  (or (-val-eq nm "def") (-val-eq nm "defn") (-val-eq nm "defn-") (-val-eq nm "defmacro") (-val-eq nm "defonce")
      (-val-eq nm "declare") (-val-eq nm "let") (-val-eq nm "let*") (-val-eq nm "if") (-val-eq nm "do")
      (-val-eq nm "fn") (-val-eq nm "fn*") (-val-eq nm "loop") (-val-eq nm "loop*") (-val-eq nm "recur")
      (-val-eq nm "try") (-val-eq nm "catch") (-val-eq nm "finally") (-val-eq nm "quote") (-val-eq nm "var")
      (-val-eq nm "set!") (-val-eq nm "throw") (-val-eq nm "new") (-val-eq nm ".")))

;; -agg-sym-meta: the reader meta on a defn's name symbol, read through the meta-FORM channel
;; (vs.core/rt-reader-meta-form) instead of the reader side-table object channel
;; (vs.reader-host/symMeta). symMeta TRAPS on any symbol the compiler's reader did not intern in
;; this session -- a program-band form read by vs.reader/read-string, a reader-host/sym product
;; (MEASURED 2026-11-13, Landing B probes 0/2/4: RUN-TRIP vs.reader-host/symMeta) -- and the walk
;; is called on program-band forms by the SS B.7 tests. The meta-form channel is total in both
;; bands and is populated by both readers at read time (the side-table object symMeta returns is
;; built from that same form at the same attach), so the verdict is unchanged for compiler-band
;; forms. Making symMeta itself total lives in the host leg / kernel port surface, outside a
;; records landing; the tolerant read belongs here, at the walk's use site.
(defn- -agg-sym-meta [s] (vs.core/rt-reader-meta-form s))

;; B2: g's def form is EXACTLY (defn g [p] body) / (defn g "doc" [p] body) / (defn- …) / (def g (fn [p] body)) /
;; (def g (fn g [p] body)) -- form count exact (an attr map refuses), no metadata on the name symbol
;; (-agg-sym-meta). Metadata on the def form / params vector is the analyzer's :spine-meta flag
;; (agg-spine-meta?), checked in -agg-splice-barrier?. A DOCSTRING IS ADMITTED (stream 2, 2026-11-23): it is the var's
;; :doc and nothing of the fn, and every reader of the spliced form skips it (-agg-defn-parts, -wc-closure). MEASURED
;; on probe pair 4 (vanilla_main.vs under VS_ROW=0 VS_F6_LINES=1 VS_BYTEROW=1): parse-tenths' docstring refused it as
;; a closure name of parse-line's body (-agg-splice-heads-ok?), so the stage never spliced and no __bloop was emitted;
;; the same program with the docstring deleted compiled parse-line__bloop1.
(defn- -agg-splice-spine-ok? [form]
  (let [hn (-agg-head form)
        n (vs.form-runtime/formCount form)]
    (cond
      (or (-val-eq hn "defn") (-val-eq hn "defn-"))
        (and (reader-symbol? (-fnth form 1))
             (not (-truthy? (-agg-sym-meta (-fnth form 1))))
             (or (and (= n 4) (vs.form-runtime/isVector (-fnth form 2)))
                 (and (= n 5) (-docstring-form? (-fnth form 2)) (vs.form-runtime/isVector (-fnth form 3)))))
      (-val-eq hn "def")
        (and (= n 3)
             (reader-symbol? (-fnth form 1))
             (not (-truthy? (-agg-sym-meta (-fnth form 1))))
             (vs.form-runtime/isList (-fnth form 2))
             (or (-val-eq (-agg-head (-fnth form 2)) "fn") (-val-eq (-agg-head (-fnth form 2)) "fn*"))
             (let [init (-fnth form 2)
                   m (vs.form-runtime/formCount init)]
               (or (and (= m 3) (vs.form-runtime/isVector (-fnth init 1)))
                   (and (= m 4) (reader-symbol? (-fnth init 1)) (vs.form-runtime/isVector (-fnth init 2))))))
      :else false)))

;; B3: every list head in g's body is let / let* / if / do / quote, or a symbol whose resolution is a fn.
;; A unit-def head must be "pure", unflagged (:macro :dynamic :twice-defined) and itself satisfy B2.
;; A core-resolved head (no unit def) is admitted under clause D's interval seal plus -agg-shifted?'s
;; per-name record -- the pure roster as written refuses subs / parse-long / nth, the positive control's
;; own heads (design SS4 P8); see the implementation REPORT.md, B3 note. Interop heads, macro heads
;; (the walk's macroheads never reach a body the scope walk admitted; a unit :macro def is refused by
;; the flag check), special forms outside the let family, and var / resolve / ns-resolve refuse.
(defn- -agg-splice-heads-ok? [f defs qprefix]
  (cond
    (reader-symbol? f)
      (let [nm (reader-symbol-name f)]
        (not (or (-val-eq nm "var") (-val-eq nm "resolve") (-val-eq nm "ns-resolve"))))
    (not (-coll-form? f)) true
    (vs.form-runtime/isList f)
      (let [hn (-agg-head-any f)
            n (vs.form-runtime/formCount f)]
        (cond
          (-val-eq hn "quote") true
          (or (-val-eq hn "let") (-val-eq hn "let*") (-val-eq hn "if") (-val-eq hn "do"))
            (loop [i 0]
              (if (< i n) (if (-agg-splice-heads-ok? (-fnth f i) defs qprefix) (recur (+ i 1)) false) true))
          :else
            (let [h (if (> n 0) (-fnth f 0) nil)]
              (if (not (reader-symbol? h))
                false
                (let [nm (reader-symbol-name h)
                      ns (reader-symbol-ns h)]
                  (cond
                    (-agg-special-head? nm) false
                    (>= (.indexOf nm ".") 0) false
                    (not (nil? ns))
                      (loop [i 1]
                        (if (< i n) (if (-agg-splice-heads-ok? (-fnth f i) defs qprefix) (recur (+ i 1)) false) true))
                    :else
                      (let [ent (-agg-defs-find defs (str qprefix nm))]
                        (if (nil? ent)
                          (loop [i 1]
                            (if (< i n) (if (-agg-splice-heads-ok? (-fnth f i) defs qprefix) (recur (+ i 1)) false) true))
                          (if (and (-val-eq (-fnth ent 3) "pure")
                                   (not (-agg-flags-has? (-fnth ent 2) (-kw "macro")))
                                   (not (-agg-flags-has? (-fnth ent 2) (-kw "dynamic")))
                                   (not (-agg-flags-has? (-fnth ent 2) (-kw "twice-defined")))
                                   (-agg-splice-spine-ok? (-fnth ent 1)))
                            (loop [i 1]
                              (if (< i n) (if (-agg-splice-heads-ok? (-fnth f i) defs qprefix) (recur (+ i 1)) false) true))
                            false)))))))))
    :else
      (let [n (vs.form-runtime/formCount f)]
        (loop [i 0]
          (if (< i n) (if (-agg-splice-heads-ok? (-fnth f i) defs qprefix) (recur (+ i 1)) false) true)))))

;; the free bare names of g's body under the -agg-splice-scope-ok? env discipline (its plain-let bindings),
;; as [names value-names]: a name in head position is in names only; any other unbound position is in both.
;; -agg-splice-scope-ok? keeps its boolean contract; this collector is its sibling for clauses C/F/G.
(defn- -agg-splice-free [f env head?]
  (cond
    (reader-symbol? f)
      (let [nm (reader-symbol-name f)]
        (if (or (not (nil? (reader-symbol-ns f))) (-agg-in-strs? env nm) (>= (.indexOf nm "__agg") 0))
          (-vec2 (-make-vector (-acc0)) (-make-vector (-acc0)))
          (if head?
            (-vec2 (-vec1 nm) (-make-vector (-acc0)))
            (-vec2 (-vec1 nm) (-vec1 nm)))))
    (not (-coll-form? f)) (-vec2 (-make-vector (-acc0)) (-make-vector (-acc0)))
    (if (vs.form-runtime/isList f) (-val-eq (-agg-head f) "quote") false)
      (-vec2 (-make-vector (-acc0)) (-make-vector (-acc0)))
    (if (vs.form-runtime/isList f)
      (if (or (-val-eq (-agg-head f) "let") (-val-eq (-agg-head f) "let*")) (-agg-splice-plain-let? f) false)
      false)
      (let [bv (-fnth f 1)
            m (vs.form-runtime/formCount bv)
            n (vs.form-runtime/formCount f)
            walked (loop [i 0
                          e env
                          acc (-vec2 (-make-vector (-acc0)) (-make-vector (-acc0)))]
                     (if (< i m)
                       (let [r (-agg-splice-free (-fnth bv (+ i 1)) e false)]
                         (recur (+ i 2)
                                (-agg-vec-push e (if (reader-symbol? (-fnth bv i)) (reader-symbol-name (-fnth bv i)) ""))
                                (-vec2 (-form-into (-fnth acc 0) (-fnth r 0)) (-form-into (-fnth acc 1) (-fnth r 1)))))
                       (-vec2 e acc)))
            e (-fnth walked 0)
            acc0 (-fnth walked 1)]
        (loop [j 2
               acc acc0]
          (if (< j n)
            (let [r (-agg-splice-free (-fnth f j) e false)]
              (recur (+ j 1) (-vec2 (-form-into (-fnth acc 0) (-fnth r 0)) (-form-into (-fnth acc 1) (-fnth r 1)))))
            acc)))
    :else
      (let [n (vs.form-runtime/formCount f)
            lst (vs.form-runtime/isList f)]
        (loop [i 0
               acc (-vec2 (-make-vector (-acc0)) (-make-vector (-acc0)))]
          (if (< i n)
            (if (and lst (= i 0) (reader-symbol? (-fnth f 0)) (-agg-special-head? (reader-symbol-name (-fnth f 0))))
              (recur (+ i 1) acc)
              (let [r (-agg-splice-free (-fnth f i) env (and lst (= i 0)))]
                (recur (+ i 1) (-vec2 (-form-into (-fnth acc 0) (-fnth r 0)) (-form-into (-fnth acc 1) (-fnth r 1))))))
            acc)))))

;; the unit names of closure(g) besides g itself -- the vars agg-emit-site's guard is extended over (F3)
(defn- -agg-splice-closure-forms [names defs qprefix]
  (-make-vector (loop [i 0
                       a (-acc0)]
                  (if (< i (vs.form-runtime/formCount names))
                    (let [ent (-fnth defs (-agg-defs-index defs (str qprefix (-fnth names i))))
                          fl (-fnth ent 2)]
                      (recur (+ i 1)
                             (-acc-push a (if (if (-agg-flags-has? fl (-kw "dynamic")) true
                                                (if (-agg-flags-has? fl (-kw "twice-defined")) true
                                                  (-agg-flags-has? fl (-kw "macro"))))
                                            nil
                                            (-fnth ent 1)))))
                    a))))

(defn- -agg-splice-closure-names [free defs qprefix gname]
  (let [n (vs.form-runtime/formCount free)]
    (loop [i 0
           a (-acc0)]
      (if (< i n)
        (let [nm (-fnth free i)]
          (recur (+ i 1)
                 (if (and (not (-val-eq nm gname))
                          (>= (-agg-defs-index defs (str qprefix nm)) 0)
                          (not (-agg-in-strs? (-make-vector a) nm)))
                   (-acc-push a nm)
                   a)))
        (-make-vector a)))))

;; -agg-kind-is?: a census entry's kind, read tolerantly. The analyzer writes reader keywords
;; (:def | :shift | :macro | :binder); a program-built census (the SS B.7 tests' census-of) writes
;; program-band keyword literals, which are NOT reader-keyword? -- through -kw-is? alone every
;; program-band entry answered false and the barrier refused every candidate (MEASURED 2026-11-13,
;; Landing B follow-up probes 2-4: EVENT-LIT nil, EVENT-RK matched). The fallback is
;; -agg-flags-has?'s own dual arm: a program keyword's (str x) is ":def"; a reader keyword's str is
;; opaque (and it is caught by the -kw-is? arm first), and a plain string "def" strs to "def", never
;; ":def" -- the fallback adds program-band keywords and nothing else.
(defn- -agg-kind-is? [x nm]
  (if (-kw-is? x nm) true (-val-eq (str x) (str ":" nm))))

(defn- -agg-census-event [entries q kind]
  (let [n (vs.form-runtime/formCount entries)]
    (loop [i 0]
      (if (< i n)
        (let [e (-fnth entries i)]
          (if (and (-val-eq (-fnth e 0) q) (-agg-kind-is? (-fnth e 4) kind))
            e
            (recur (+ i 1))))
        nil))))
(defn- -agg-census-count [entries q kind]
  (let [n (vs.form-runtime/formCount entries)]
    (loop [i 0
           c 0]
      (if (< i n)
        (let [e (-fnth entries i)]
          (recur (+ i 1) (if (and (-val-eq (-fnth e 0) q) (-agg-kind-is? (-fnth e 4) kind)) (+ c 1) c)))
        c))))
(defn- -agg-epochs-lookup [epochs q]
  (if (nil? epochs)
    nil
    (let [n (vs.form-runtime/formCount epochs)]
      (loop [i 0]
        (if (< i n)
          (if (-val-eq (-fnth (-fnth epochs i) 0) q)
            (-fnth (-fnth epochs i) 1)
            (recur (+ i 1)))
          nil)))))

;; clauses C + F over closure(g): exactly one census :def event per unit name, hash-identical to the
;; agg-defs entry the splice reads (entry item 4, analyzer.vs agg-note-def!), at depth 0; no binder
;; names it (F1 for every closure name); no mark of it landed after g's note epoch (F2; for g itself
;; ANY mark refuses, F1 proper)
(defn- -agg-barrier-census-ok? [entries defs qprefix closure gname g-epoch mark-epochs]
  (let [n (vs.form-runtime/formCount closure)]
    (loop [i 0]
      (if (< i n)
        (let [nm (-fnth closure i)
              q (str qprefix nm)]
          (if (< (-agg-defs-index defs q) 0)
            (recur (+ i 1))
            (let [ent (-agg-defs-find defs q)
                  ev (-agg-census-event entries q "def")]
              (if (and (not (nil? ev))
                       (= (-agg-census-count entries q "def") 1)
                       (-val-eq (-fnth ev 3) (-fnth ent 4))
                       (= (-fnth ev 2) 0)
                       (nil? (-agg-census-event entries q "binder"))
                       (if (-val-eq nm gname)
                         (nil? (-agg-epochs-lookup mark-epochs q))
                         (let [me (-agg-epochs-lookup mark-epochs q)]
                           (or (nil? me) (<= me g-epoch)))))
                (recur (+ i 1))
                false))))
        true))))

;; clause D at census (root) granularity: no shift / macro event in a root strictly between g's root and the
;; site's root, and no def event there of a name the spliced body can mean — a closure name (the stage's free names and
;; g): the unit's def of it (qprefix + name) or a def of the qualified name it spells. A def of any other name
;; changes nothing the inlined body resolves: its calls stay var calls, read at the site exactly as the stage's call
;; reads them. Before (C11 unit 7, 2026-11-23), EVERY def between refused — so a stage defined above its step (vanilla
;; 1BRC's parse-line, then add-row, then the site: the usual order) never spliced. MEASURED in THE SESSION on the :redef
;; dev image of CP17's records: (defn pc …) after add-row spliced at its site, the same body as parse-line above add-row
;; did not. Inside the site's own root, ordering is clause E's -- the walk's prefix-poison, which -agg-splice-of
;; receives as `poison`
(defn- -agg-closure-names? [closure qprefix q]
  (let [n (vs.form-runtime/formCount closure)]
    (loop [i 0]
      (if (< i n)
        (let [nm (str (-fnth closure i))]
          (if (or (-val-eq q (str qprefix nm)) (-val-eq q nm)) true (recur (+ i 1))))
        false))))
(defn- -agg-barrier-interval-ok? [entries g-root root-idx closure qprefix]
  (let [n (vs.form-runtime/formCount entries)]
    (loop [i 0]
      (if (< i n)
        (let [e (-fnth entries i)
              r (-fnth e 1)
              k (-fnth e 4)]
          (if (and (> r g-root) (< r root-idx)
                   (or (-agg-kind-is? k "shift") (-agg-kind-is? k "macro")
                       (if (-agg-kind-is? k "def") (-agg-closure-names? closure qprefix (str (-fnth e 0))) false)))
            false
            (recur (+ i 1))))
        true))))

;; clause U: a macro head anywhere in the unit up to and including the site's root poisons the splice
(defn- -agg-barrier-unit-ok? [entries root-idx]
  (let [n (vs.form-runtime/formCount entries)]
    (loop [i 0]
      (if (< i n)
        (let [e (-fnth entries i)]
          (if (and (-agg-kind-is? (-fnth e 4) "macro") (<= (-fnth e 1) root-idx))
            false
            (recur (+ i 1))))
        true))))

;; clause G: a free name read in value position denotes a fn or refuses -- a unit def must be fn-shaped
;; (-agg-defn-parts), a non-unit name must be a pure-roster fn
(defn- -agg-barrier-value-ok? [vfree defs qprefix]
  (let [n (vs.form-runtime/formCount vfree)]
    (loop [i 0]
      (if (< i n)
        (let [nm (-fnth vfree i)
              ent (-agg-defs-find defs (str qprefix nm))]
          (if (if (nil? ent)
                (-agg-in-strs? (-agg-pure-roster) nm)
                (not (nil? (-agg-defn-parts (-fnth ent 1)))))
            (recur (+ i 1))
            false))
        true))))

;; the barrier itself: [ent body wctx poison gname free vfree] -> true admits (B1 already passed)
(defn- -agg-splice-barrier? [ent body wctx poison gname free vfree]
  (let [defs (-fnth wctx 0)
        qprefix (-fnth wctx 1)
        census (-fnth wctx 4)
        entries (-fnth census 0)
        def-epochs (-fnth census 1)
        mark-epochs (-fnth census 2)
        root-idx (-fnth census 4)
        qg (str qprefix gname)
        gev (-agg-census-event entries qg "def")
        g-epoch (-agg-epochs-lookup def-epochs qg)
        closure (-form-conj free gname)]
    (if (or poison (nil? gev) (nil? g-epoch))
      false
      (if (not (-agg-splice-spine-ok? (-fnth ent 1)))
        false
        (if (-agg-flags-has? (-fnth ent 2) (-kw "spine-meta"))
          false
          (if (not (-agg-splice-heads-ok? body defs qprefix))
            false
            (if (not (-agg-barrier-census-ok? entries defs qprefix closure gname g-epoch mark-epochs))
              false
              (if (not (-agg-barrier-interval-ok? entries (-fnth gev 1) root-idx closure qprefix))
                false
                (if (not (-agg-barrier-unit-ok? entries root-idx))
                  false
                  (-agg-barrier-value-ok? vfree defs qprefix))))))))))

;; the splice descriptor [param body g g-name closure-names] for a P1 site's last stage (-agg-row), or nil
;; (today's form). kinds / fns the site's decomposition (element-meets order: the last is applied last),
;; wctx = [defs qprefix macroheads shifts census] (-agg-walk's), locals the site's, rf the step, poison the
;; walk's prefix-poison for this root (design SS1 E). A g flagged :prim-hint (analyzer.vs agg-prim-hint?: a
;; call of it converts its argument or its value, ^long / ^double) is refused: the splice's let would
;; convert nothing.
(defn- -agg-splice-of [kinds fns wctx locals rf poison]
  (let [on (f5-splice-on?)   ;; off unless VS_F5_SPLICE=1 (f5-splice-on?, above): then gname is nil, and so is the answer
        defs (-fnth wctx 0)
        qprefix (-fnth wctx 1)
        n (vs.form-runtime/formCount kinds)
        g (if (> n 0) (-fnth fns (- n 1)) nil)
        gname (if (if on (if (> n 0) (if (-val-eq (-fnth kinds (- n 1)) "map") (-agg-sym? g) false) false) false)
                (reader-symbol-name g)
                nil)
        sidx (if (nil? gname) -1 (-agg-defs-index defs (str qprefix gname)))
        ent (if (< sidx 0) nil (-fnth defs sidx))
        parts (if (if (nil? ent)
                    false
                    (if (-val-eq (-fnth ent 3) "pure")
                      (if (-agg-flags-has? (-fnth ent 2) (-kw "dynamic"))
                        false
                        (if (-agg-flags-has? (-fnth ent 2) (-kw "twice-defined"))
                          false
                          (if (-agg-flags-has? (-fnth ent 2) (-kw "macro"))
                            false
                            (not (-agg-flags-has? (-fnth ent 2) (-kw "prim-hint"))))))
                      false))
                (-agg-defn-parts (-fnth ent 1))
                nil)
        ps (if (nil? parts) nil (-fnth parts 1))
        p (if (nil? ps) nil (if (= (vs.form-runtime/formCount ps) 1) (-fnth ps 0) nil))
        pname (if (-agg-sym? p) (reader-symbol-name p) nil)
        body (if (nil? parts) nil (-fnth parts 2))]
    (if (if (nil? pname) false (not (-val-eq pname "&")))
      (let [reserved (-agg-splice-reserved rf fns)]
        (if (if (-agg-splice-tails-ok? body)
              (if (-agg-splice-forbidden? body)
                false
                (if (>= (.indexOf pname "__agg") 0)
                  false
                  (if (-agg-in-strs? reserved pname)
                    false
                    (let [fr (-agg-splice-free body (-vec1 pname) false)]
                      (if (-agg-splice-scope-ok? body
                                                 (-make-vector (-acc-push (-acc6 locals defs qprefix sidx
                                                                                 (-agg-splice-selfs (-fnth ent 1)) reserved)
                                                                          (-fnth wctx 3)))
                                                 (-vec1 pname) false)
                        (-agg-splice-barrier? ent body wctx poison gname (-fnth fr 0) (-fnth fr 1))
                        false)))))
              false)
          (let [fr2 (-agg-splice-free body (-vec1 pname) false)
                cn (-agg-splice-closure-names (-fnth fr2 0) defs qprefix gname)]
            ;; item 5 (C11 lane A2): each closure name's defn form, nil for one defined twice / dynamic / a macro —
            ;; THE BYTE ROW (-agg-byte-row) inlines a closure only through this, under the guard's own C-9 checks
            (-form-conj2 (-vec4 p body g gname) cn (-agg-splice-closure-forms cn defs qprefix)))
          nil))
      nil)))

;; the qname of a site symbol: its own ns when qualified; the unit's entry
;; when bare (an exact qprefix hit, else a unique name-part match — a refer);
;; nil when the unit does not define it
(defn- -agg-resolve-qname [rf defs qprefix]
  (let [nm (reader-symbol-name rf)
        ns (reader-symbol-ns rf)]
    (if (not (nil? ns))
      (str ns "/" nm)
      (if (-agg-defs-name? defs qprefix nm)
        (str qprefix nm)
        (let [suffix (str "/" nm)
              sl (count suffix)
              n (vs.form-runtime/formCount defs)]
          (loop [i 0
                 found nil
                 cnt 0]
            (if (< i n)
              (let [q (-fnth (-fnth defs i) 0)]
                (if (and (> (count q) sl)
                         (-val-eq (subs q (- (count q) sl)) suffix))
                  (recur (+ i 1) q (+ cnt 1))
                  (recur (+ i 1) found cnt)))
              (if (= cnt 1) found nil))))))))

(defn- -agg-skip-head? [hn]
  (or (-val-eq hn "quote") (-val-eq hn "no-fuse") (-val-eq hn "syntax-quote")
      (-val-eq hn "comment") (-val-eq hn "auto-explain") (-val-eq hn "pipeline-explain") (-val-eq hn "is")
      (-val-eq hn "are") (-val-eq hn "assert")))

;; try a candidate site at `node` (the persistent! form when wrapped, else the
;; reduce form itself); site is the (reduce …) form. Answers [tag form st]:
;; :lowered (form is the lowering) | :stop (verdict recorded, form unchanged —
;; explain mode) | :go (descend into the node's children).
;; ── the S1 seed gate (L-ENGINE remainder, 2026-11-07) ─────────────────────────
;; A P2 verdict is L-ENGINE's eligibility fact for the pmap seed, so the
;; seed carries the same two conditions F6a enforces: stage purity proven
;; per stage function, and the source the canonical form's own inline SRC.
;; On the seed path the stage function is the pmap's chunk fn and the
;; source is the pmap form and its input. A held source — a bare symbol at
;; the COLL, or a bare symbol as the pmap's input — refuses :held-source;
;; a chunk fn with no purity proof refuses :unproven-chunk. A chunk fn is
;; proven when (a) -agg-stage-pure? proves it (a "pure" verdict or the
;; core roster), or (b) its own def holds a P1 site this walk recognises
;; (the vanilla fold-chunk shape: a fold over a shape-pure step whose
;; stages pass the same purity loop).
(defn- -agg-pmap-head? [h locals macroheads defs qprefix]
  (if (reader-symbol? h)
    (let [ns (reader-symbol-ns h)
          nm (reader-symbol-name h)]
      (if (and (-val-eq nm "pmap") (or (nil? ns) (-val-eq ns "clojure.core"))
               (not (-agg-local? locals nm)) (not (-agg-in-strs? macroheads nm))
               (not (-agg-defs-name? defs qprefix nm)))
        true
        false))
    false))

;; the first (reduce …) site list inside a form, looking through
;; (persistent! …): [site wrapped] or nil
(defn- -agg-find-site [f]
  (if (vs.form-runtime/isList f)
    (let [h (-agg-head-any f)
          n (vs.form-runtime/formCount f)]
      (if (and (-val-eq h "reduce") (= n 4))
        (-vec2 f false)
        (if (and (-val-eq h "persistent!") (= n 2))
          (let [in (-agg-find-site (-fnth f 1))]
            (if (nil? in) nil (-vec2 (-fnth in 0) true)))
          (loop [i 0]
            (if (< i n)
              (let [r (-agg-find-site (-fnth f i))]
                (if (nil? r) (recur (+ i 1)) r))
              nil)))))
    (if (vs.form-runtime/isVector f)
      (let [n (vs.form-runtime/formCount f)]
        (loop [i 0]
          (if (< i n)
            (let [r (-agg-find-site (-fnth f i))]
              (if (nil? r) (recur (+ i 1)) r))
            nil)))
      nil)))

;; proof (b): the chunk fn's def holds a recognised P1 fold
(defn- -agg-def-fold-p1? [ent defs qprefix macroheads]
  (let [found (-agg-find-site (-fnth ent 1))]
    (if (nil? found)
      false
      (let [site (-fnth found 0)
            wrapped (-fnth found 1)
            rf (-fnth site 1)]
        (if (not (reader-symbol? rf))
          false
          (let [qname (-agg-resolve-qname rf defs qprefix)]
            (if (nil? qname)
              false
              (let [dec (-agg-decompose (-fnth site 3) macroheads
                                        (-make-vector (-acc0)) defs qprefix)]
                (if (nil? dec)
                  false
                  (if (not (loop [i 0]
                             (if (< i (vs.form-runtime/formCount (-fnth dec 1)))
                               (if (-agg-stage-pure? (-fnth (-fnth dec 1) i)
                                                     (-make-vector (-acc0)) defs
                                                     qprefix)
                                 (recur (+ i 1))
                                 false)
                               true)))
                    false
                    (-kw-is? (-fnth (agg-recognise (-make-vector (-acc-push (-acc-push
                                                                              (-acc-push
                                                                                (-acc-push
                                                                                  (-acc-push
                                                                                    (-acc-push
                                                                                      (-acc1
                                                                                        "reduce")
                                                                                      qname)
                                                                                    (-fnth
                                                                                      site
                                                                                      2))
                                                                                  (-fnth
                                                                                    dec
                                                                                    0))
                                                                                (-fnth
                                                                                  dec
                                                                                  1))
                                                                              (-fnth
                                                                                dec
                                                                                2))
                                                                            wrapped))
                                                   defs) 0) "p1")))))))))))

;; the seed gate itself: a refusal keyword or nil
(defn- -agg-seed-refusal [site defs qprefix macroheads locals]
  (let [coll (-fnth site 3)]
    (if (reader-symbol? coll)
      (-kw "held-source")
      (if (and (vs.form-runtime/isList coll)
               (= (vs.form-runtime/formCount coll) 3)
               (-agg-pmap-head? (-fnth coll 0) locals macroheads defs qprefix))
        (let [cfn (-fnth coll 1)
              input (-fnth coll 2)]
          (if (reader-symbol? input)
            (-kw "held-source")
            (if (not (reader-symbol? cfn))
              (-kw "unproven-chunk")
              (let [cq (-agg-resolve-qname cfn defs qprefix)]
                (if (nil? cq)
                  (-kw "unproven-chunk")
                  (let [ent (-agg-defs-find defs cq)]
                    (if (or (-agg-flags-has? (-fnth ent 2) (-kw "dynamic"))
                            (-agg-flags-has? (-fnth ent 2) (-kw "twice-defined"))
                            (-agg-flags-has? (-fnth ent 2) (-kw "macro")))
                      (-kw "unproven-chunk")
                      (if (or (-agg-stage-pure? cfn locals defs qprefix)
                              (-agg-def-fold-p1? ent defs qprefix macroheads))
                        nil
                        (-kw "unproven-chunk")))))))))
        nil))))

;; wctx = [defs qprefix macroheads shifts census] (-form-conj of -vec4): the walk's context in one vector
;; (AT MOST 7 FIXED PARAMS, see -agg-extract-3); agg-walk-form builds it once and -agg-walk
;; passes it down; shifts is the analyzer's meaning-shift record, which only the splice reads
;; (-agg-splice-of, -agg-splice-free-ok?)
(defn- -agg-try-site [node site wrapped wctx locals st emit?]
  (let [defs (-fnth wctx 0)
        qprefix (-fnth wctx 1)
        macroheads (-fnth wctx 2)
        k (+ (-fnth st 0) 1)
        rf (if (= (vs.form-runtime/formCount site) 4) (-fnth site 1) nil)]
    (if (not (reader-symbol? rf))
      (-vec3 (-kw "go") node st)
      (if (and (nil? (reader-symbol-ns rf))
               (-agg-local? locals (reader-symbol-name rf)))
        (-vec3 (-kw "go") node st)
        (let [qname (-agg-resolve-qname rf defs qprefix)]
          (if (nil? qname)
            (-vec3 (-kw "go") node st)
            (let [dec (-agg-decompose (-fnth site 3) macroheads locals defs
                                      qprefix)
                  kinds (if (nil? dec) (-make-vector (-acc0)) (-fnth dec 0))
                  fns (if (nil? dec) (-make-vector (-acc0)) (-fnth dec 1))
                  src (if (nil? dec) (-fnth site 3) (-fnth dec 2))
                  ih (let [init (-fnth site 2)]
                       (if (vs.form-runtime/isList init)
                         (if (> (vs.form-runtime/formCount init) 0) (-fnth init 0) nil)
                         nil))
                  tbad (if (if (reader-symbol? ih) (nil? (reader-symbol-ns ih)) false)
                         (if (-val-eq (reader-symbol-name ih) "transient")
                           (not (-agg-core-ok? "transient" locals defs qprefix macroheads))
                           false)
                         false)
                  seedr (if (if tbad true (-agg-core-shadowed? defs qprefix))
                          (-kw "core-shadowed")
                          (if (-val-eq (-agg-init-kind (-fnth site 2)) "p2")
                            (-agg-seed-refusal site defs qprefix macroheads locals)
                            nil))]
              (if (not (nil? seedr))
                (-vec3 (-kw "go") node
                       (-agg-st7 k (-fnth st 1) (-fnth st 2)
                              (-agg-vec-push (-fnth st 3)
                                             (-make-vector (-acc-push (-acc-push
                                                                        (-acc-push
                                                                          (-acc1
                                                                            qname)
                                                                          nil)
                                                                        seedr) 0)))
                              (-fnth st 4) (-fnth st 5) (-fnth st 6)))
                (if (not (loop [i 0]
                           (if (< i (vs.form-runtime/formCount fns))
                             (if (-agg-stage-pure? (-fnth fns i) locals defs
                                                   qprefix)
                               (recur (+ i 1))
                               false)
                             true)))
                  (-vec3 (-kw "go") node st)
                  (let [verdict (agg-recognise (-make-vector (-acc-push (-acc-push
                                                                          (-acc-push
                                                                            (-acc-push
                                                                              (-acc-push
                                                                                (-acc-push
                                                                                  (-acc1
                                                                                    "reduce")
                                                                                  qname)
                                                                                (-fnth
                                                                                  site
                                                                                  2))
                                                                              kinds)
                                                                            fns)
                                                                          src)
                                                                        wrapped))
                                               defs)
                        kind (-fnth verdict 0)
                        refusal (-fnth verdict 1)
                        detail (-fnth verdict 2)
                        sd0 (if (if emit? (-kw-is? kind "p1") false)
                              (-agg-splice-of kinds fns wctx locals rf (-fnth st 6))
                              nil)
                        tier (if (nil? kind) 1 (-agg-tier2? detail kind sd0))
                        st1 (-agg-st7 k (-fnth st 1) (-fnth st 2)
                                   (-agg-vec-push (-fnth st 3)
                                                  (-make-vector (-acc-push (-acc-push
                                                                             (-acc-push
                                                                               (-acc1
                                                                                 qname)
                                                                               kind)
                                                                             refusal)
                                                                           (if
                                                                             (nil?
                                                                               kind)
                                                                             0
                                                                             tier))))
                                   (-fnth st 4) (-fnth st 5) (-fnth st 6))]
                    (if (nil? kind)
                      (-vec3 (-kw "go") node st1)
                      (if (not emit?)
                        (-vec3 (-kw "stop") node st1)
                        (let [step-name (reader-symbol-name rf)
                              helpers (-fnth st1 1)
                              caps (-fnth st1 2)
                              hnames (-fnth st1 4)
                              cnames (-fnth st1 5)
                              is-p1 (-kw-is? kind "p1")
                              ;; O6.2: the last stage's splice descriptor, or nil (-agg-splice-of, beside -agg-stage-pure?)
                              sd sd0
                              hname (str step-name
                                         (if is-p1 "__agg" "__aggmerge"))
                              cname (str step-name "__aggcap")
                              helpers1 (if (-agg-in-strs? hnames hname)
                                         helpers
                                         (-agg-vec-push helpers
                                                        (if is-p1
                                                          (-agg-helper-defn step-name detail)
                                                          (-agg-merge-defn step-name
                                                                           detail))))
                              ;; THE BYTE LOOP (-agg-byte-loop-defn): the site's own rung defn, after the helper it calls
                              bloop (if (if is-p1 (if (byterow-on?) (not (nil? sd)) false) false)
                                      (-agg-byte-loop-defn (-make-vector (-acc-push (-acc6 detail kinds fns (-sym "tab") k tier) sd))
                                                           (-sym hname))
                                      nil)
                              helpers2 (if (nil? bloop) helpers1 (-agg-vec-push helpers1 bloop))
                              caps2 (if (-agg-in-strs? cnames cname)
                                      caps
                                      (-agg-vec-push caps
                                                     (-agg-cap-defn rf step-name)))
                              cnames2 (if (-agg-in-strs? cnames cname)
                                        cnames
                                        (-agg-vec-push cnames cname))
                              ;; a spliced stage's own capture def (agg-emit-site's guard reads it), once, as the step's
                              scname (if sd (str (-fnth sd 3) "__aggcap") nil)
                              sfresh (if sd (not (-agg-in-strs? cnames2 scname)) false)
                              ccaps (if sd
                                      (loop [i 0
                                             cs (if sfresh (-agg-vec-push caps2 (-agg-cap-defn (-fnth sd 2) (-fnth sd 3))) caps2)
                                             ns (if sfresh (-agg-vec-push cnames2 scname) cnames2)]
                                        (if (< i (vs.form-runtime/formCount (-fnth sd 4)))
                                          (let [cnm (-fnth (-fnth sd 4) i)
                                                cn (str cnm "__aggcap")]
                                            (if (-agg-in-strs? ns cn)
                                              (recur (+ i 1) cs ns)
                                              (recur (+ i 1) (-agg-vec-push cs (-agg-cap-defn (-sym cnm) cnm)) (-agg-vec-push ns cn))))
                                          (-vec2 cs ns)))
                                      nil)
                              st2 (-agg-st7 k helpers2
                                         (if (nil? ccaps)
                                           (if sfresh
                                             (-agg-vec-push caps2 (-agg-cap-defn (-fnth sd 2) (-fnth sd 3)))
                                             caps2)
                                           (-fnth ccaps 0))
                                         (-fnth st1 3)
                                         (if (-agg-in-strs? hnames hname)
                                           hnames
                                           (-agg-vec-push hnames hname))
                                         (if (nil? ccaps)
                                           (if sfresh
                                           (-agg-vec-push cnames2 scname)
                                           cnames2)
                                           (-fnth ccaps 1))
                                         (-fnth st1 6))]
                          (-vec3 (-kw "lowered")
                                 (agg-emit-site site node detail kind
                                                (-make-vector (-acc5 kinds fns src wrapped sd)) k tier)
                                 st2))))))))))))))

(defn- -agg-walk [f wctx locals st emit? top?]
  (cond
    (vs.form-runtime/isList f)
    (let [defs (-fnth wctx 0)
          qprefix (-fnth wctx 1)
          macroheads (-fnth wctx 2)
          n (vs.form-runtime/formCount f)
          h (if (> n 0) (-fnth f 0) nil)
          hn (if (if (nil? h) false (reader-symbol? h))
               (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) nil)
               nil)
          hnm (if (if (nil? h) false (reader-symbol? h))
                (reader-symbol-name h)
                nil)
          hcore (if (reader-symbol? h)
                  (or (nil? (reader-symbol-ns h))
                      (-val-eq (reader-symbol-ns h) "clojure.core"))
                  false)]
      (if (or (= n 0)
              (and hn (or (-agg-skip-head? hn) (-agg-in-strs? macroheads hn))))
        (-vec2 f (if (and hn (-agg-in-strs? macroheads hn)) (-agg-st-set6 st true) st))
        (let [tried (cond
                      (and hcore (-val-eq hnm "persistent!") (= n 2)
                           (vs.form-runtime/isList (-fnth f 1))
                           (-val-eq (-agg-head-any (-fnth f 1)) "reduce")
                           (-agg-head-core-ok? h "persistent!" locals defs qprefix macroheads)
                           (-agg-head-core-ok? (-fnth (-fnth f 1) 0) "reduce" locals defs qprefix macroheads))
                      (-agg-try-site f (-fnth f 1) true wctx locals st emit?)
                      (and hcore (-val-eq hnm "reduce")
                           (-agg-head-core-ok? h "reduce" locals defs qprefix macroheads))
                      (-agg-try-site f f false wctx locals st emit?)
                      :else nil)]
          (if (and tried (not (-kw-is? (-fnth tried 0) "go")))
            (-vec2 (-fnth tried 1) (-fnth tried 2))
            (let [st0 (if tried (-fnth tried 2) st)
                  pst (if (-agg-poison-head? hn top?) (-agg-st-set6 st0 true) st0)
                  clocals (-agg-form-locals f locals)
                  walked (loop [i 0
                                changed false
                                acc (-acc0)
                                s pst]
                           (if (< i n)
                             (let [r (-agg-walk (-fnth f i) wctx clocals s emit? false)]
                               (recur (+ i 1)
                                      (if (-strict-eq (-fnth f i) (-fnth r 0))
                                        changed
                                        true)
                                      (-acc-push acc (-fnth r 0)) (-fnth r 1)))
                             (-vec3 changed acc s)))]
              (if (-fnth walked 0)
                (-vec2 (-make-list (-fnth walked 1)) (-fnth walked 2))
                (-vec2 f (-fnth walked 2))))))))
    (vs.form-runtime/isVector f)
    (let [n (vs.form-runtime/formCount f)
          walked (loop [i 0
                        changed false
                        acc (-acc0)
                        s st]
                   (if (< i n)
                     (let [r (-agg-walk (-fnth f i) wctx locals s emit? false)]
                       (recur (+ i 1)
                              (if (-strict-eq (-fnth f i) (-fnth r 0))
                                changed
                                true)
                              (-acc-push acc (-fnth r 0)) (-fnth r 1)))
                     (-vec3 changed acc s)))]
      (if (-fnth walked 0)
        (-vec2 (-make-vector (-fnth walked 1)) (-fnth walked 2))
        (-vec2 f (-fnth walked 2))))
    :else (-vec2 f st)))

;; agg-walk-form [form defs qprefix macroheads shifts] → [form helpers caps verdicts]:
;; the root form with every recognised P1/P2 site lowered (each a (no-fuse …)
;; form), the generated helper/capture defns to emit ahead of it (each name at
;; most once per call — the analyzer glue dedupes across a unit's forms), and
;; the verdicts ([qname kind refusal tier] per candidate, walk order). shifts is
;; the analyzer's meaning-shift record (analyzer.vs agg-shifts, a vector of
;; [qname n]; an empty vector for none), read by the splice's admission alone.
(defn agg-walk-form [form defs qprefix macroheads shifts census]
  (let [st (-agg-st7 0 (-make-vector (-acc0)) (-make-vector (-acc0))
                     (-make-vector (-acc0)) (-make-vector (-acc0))
                     (-make-vector (-acc0)) false)
        r (-agg-walk form (-form-conj (-vec4 defs qprefix macroheads shifts) census) (-make-vector (-acc0)) st true true)
        stf (-fnth r 1)]
    (-make-vector (-acc-push (-acc-push (-acc-push (-acc1 (-fnth r 0))
                                                   (-fnth stf 1)) (-fnth stf 2))
                             (-fnth stf 3)))))

;; agg-explain [form defs qprefix macroheads] → the verdicts agg-walk-form
;; would record over the form, without lowering anything (the test/diagnostic
;; surface; C-14's predicate composed over a whole form).
(defn agg-explain [form defs qprefix macroheads]
  (let [st (-agg-st7 0 (-make-vector (-acc0)) (-make-vector (-acc0))
                     (-make-vector (-acc0)) (-make-vector (-acc0))
                     (-make-vector (-acc0)) false)
        r (-agg-walk form (-form-conj (-vec4 defs qprefix macroheads (-make-vector (-acc0)))
                                      (-form-conj (-form-conj (-form-conj (-form-conj (-vec1 (-make-vector (-acc0))) (-make-vector (-acc0))) (-make-vector (-acc0))) 0) -1))
                     (-make-vector (-acc0)) st
                     false true)]
    (-fnth (-fnth r 1) 3)))

(defn- -cache-has? [c k]
  (-truthy? (-defined? (aget c k))))
(defn- -cache-get [c k]
  (if (-truthy? (-js-fn? (-js-get c "get")))
    (.get c k)
    (aget c k)))

;; ^:pure/^:impure on a symbol's side-table meta → "pure"|"impure"|nil
(defn purity-sym-meta [form]
  (if (reader-symbol? form)
    (let [m (vs.reader-host/symMeta form)]
      (if (-truthy? m)
        (if (-truthy? (-js-get m "pure"))
          "pure"
          (if (-truthy? (-js-get m "impure")) "impure" nil))
        nil))
    nil))

;; symbol-reference purity
(defn purity-sym [s locals cache]
  (let [nm (reader-symbol-name s)]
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
                  ;; DUAL-SHAPE cache ops: the cache is a null-proto dict
                  ;; (the analyzer's new-js-map), but values that
                  ;; round-trip the vs1 wasm boundary can arrive
                  ;; Map-surfaced — probe the method, serve both.
                  (if (and (-truthy? cache) (-cache-has? cache nm))
                    (-cache-get cache nm)
                    (if (and (-truthy? cache) (-cache-has? cache bare))
                      (-cache-get cache bare)
                      "unknown")))))))))))

;; join of purity-infer over form[i..]. Early-exits on impure (impure
;; absorbs, so the result is the same as a full join).
(defn purity-join-children [form i locals cache]
  (let [n (vs.form-runtime/formCount form)]
    (loop [j i v "pure"]
      (if (< j n)
        (let [v2 (purity-join v (purity-infer (-fnth form j) locals cache))]
          (if (-val-eq v2 "impure") "impure" (recur (+ j 1) v2)))
        v))))

;; (fn …) / (fn* …)
(defn purity-fn [form locals cache]
  (let [n (vs.form-runtime/formCount form)
        idx (if (and (< 1 n) (reader-symbol? (-fnth form 1))) 2 1)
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

;; (defn name docstring? meta? [args] body…)
(defn purity-defn [form locals cache]
  (let [n (vs.form-runtime/formCount form)
        i1 (if (< 1 n) 2 1)
        i2 (if (and (< i1 n) (analyzer-string? (-fnth form i1))) (+ i1 1) i1)
        i3 (if (and (< i2 n) (form-map? (-fnth form i2))) (+ i2 1) i2)]
    (if (and (< i3 n) (vs.form-runtime/isVector (-fnth form i3)))
      (let [nl (add-binding-locals (-fnth form i3) locals)]
        (purity-join-children form (+ i3 1) nl cache))
      "unknown")))

;; (let/loop/binding/…-let/…-some [bindings] body…)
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

;; scalar / compound dispatch — inferPurity's body after the metadata
;; overrides
(defn purity-infer2 [form locals cache]
  (if (-nil-or-bool? form)
    "pure"
    (if (vs.form-runtime/isNumberForm form)
      "pure"
      (if (reader-keyword? form)
        "pure"
        (if (analyzer-string? form)
          (if (reader-symbol? form) (purity-sym form locals cache) "pure")
          (if (not (-coll-form? form))
            "unknown"
            (if (or (vs.form-runtime/isVector form) (vs.reader-host/isSet form) (form-map? form))
              (purity-join-children form 0 locals cache)
              (if (not (vs.form-runtime/isList form))
                "unknown"
                (if (-val-eq (vs.form-runtime/formCount form) 0)
                  "pure"
                  (let [head (-fnth form 0)
                        head-name (if (reader-symbol? head) (reader-symbol-name head) nil)]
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
                                  (if (and (reader-symbol? head) (js-interop-sym? (reader-symbol-name head)))
                                    "impure"
                                    (let [hv (if (reader-symbol? head)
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

;; PUBLIC — inferPurity(form, ctx): ctx carries {locals, cache}
(defn inferPurity [form ctx]
  (let [locals (if (and (-truthy? ctx) (-truthy? (-js-get ctx "locals")))
                 (-js-get ctx "locals")
                 (-empty-locals))
        cache (if (-truthy? ctx) (-js-get ctx "cache") nil)]
    (purity-infer form locals cache)))

;; ── transducible-head roster ──────────────────────────────────────────
;; NOTE 'interpose' is deliberately absent: the fused interpose xform
;; drops separators on seq sources.

;; Heads whose call position is transducible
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

(defn- -transducer-arity? [nm argc]
  ;; the argument counts at which a roster head's written form IS a
  ;; transducer. A step carrying MORE arguments is a seq call missing
  ;; only its collection — threading supplies it last — and fusing it
  ;; would evaluate the step where a transducer value is required:
  ;; (map apply [identity identity]) is a two-collection map awaiting
  ;; its second collection, not the transducer (map f); compiled
  ;; through ->> it threw a NullPointerException while the written-out
  ;; call answered (open-defects register item 5).
  (cond
    (or (-val-eq nm "dedupe") (-val-eq nm "distinct") (-val-eq nm "cat"))
    (-val-eq argc 0) (or (-val-eq nm "partition-all") (-val-eq nm "halt-when"))
    (or (-val-eq argc 1) (-val-eq argc 2)) :else
    (-val-eq argc 1)))


(defn is-transducible? [form]
  (if (and (reader-symbol? form) (-val-eq (reader-symbol-name form) "cat"))
    true
    (if (and (vs.form-runtime/isList form) (reader-symbol? (-fnth form 0)))
      ;; -core-head-name over the head's FULL name. reader-symbol-name alone is "replace" for str/replace, so the fix
      ;; above it read a bare `replace` and `(-> s (str/replace "a" "b"))` still fused into `(sequence (str/replace "a"
      ;; "b") s)`: ArityException, 2 args (MEASURED on L20's unit-3 gen-2 505b789a and the committed builder alike)
      (let [hd (-fnth form 0)
            hns (reader-symbol-ns hd)
            h (-core-head-name (if (nil? hns)
                                 (reader-symbol-name hd)
                                 (str hns "/" (reader-symbol-name hd))))]
        (if (nil? h)
          false
          (and (-transducible-head? h)
               (-transducer-arity? h (- (vs.form-runtime/formCount form) 1)))))
      false)))

;; ── auto-deftype shape family ─────────────────────────────────────────

;; the shape's key names sorted — natively over FORMS. `names` is a
;; form (an arr-push loop), which a JS-array `.slice`/`.sort`/`.join`
;; cannot receive (measured: TypeError l2.slice is not a function). A
;; bounded insertion sort — a shape has 1..8 keys (len < 18) — and a
;; `str` join. `>` on two strings is the JS string order; on the native
;; target this family runs over host objects (-obj), so the sig's order
;; there is not load-bearing.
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







;; defn/defn- : name, docstring?, attr-map? and the args vector stay
;; unwalked; body forms walk
(defn shape-walk-defn-arm [form opts]
  (let [n (vs.form-runtime/formCount form)
        s1 (if (< 1 n)
             (-vec2 (-fnth form 0) (-fnth form 1))
             (-vec1 (-fnth form 0)))
        i1 (if (< 1 n) 2 1)
        doc? (and (< i1 n) (analyzer-string? (-fnth form i1)))
        s2 (if doc? (arr-push s1 (-fnth form i1)) s1)
        i2 (if doc? (+ i1 1) i1)
        meta? (and (< i2 n) (form-map? (-fnth form i2)))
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
    (if (and (-val-eq n 4) (analyzer-string? (-fnth form 2)))
      (-list4 (-fnth form 0) (-fnth form 1) (-fnth form 2)
                                 (shape-walk (-fnth form 3) opts))
      (if (>= n 3)
        (-list3 (-fnth form 0) (-fnth form 1)
                                   (shape-walk (-fnth form 2) opts))
        form))))

;; fn/fn*: optional name and the args vector stay unwalked
(defn shape-walk-fn-arm [form opts]
  (let [n (vs.form-runtime/formCount form)
        named? (and (< 1 n) (reader-symbol? (-fnth form 1)))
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

;; the `_meta` carry from a walked form onto its rebuilt copy — a JS-PROPERTY
;; WRITE, so only a JS-array `out` can take it. Measured: `TypeError:
;; Cannot create property '_meta' on number '116604112'` once `-js-obj?`
;; answers TRUE for a slab collection form (as form_runtime's isObject
;; bridge does) and the walkers descend into slab forms. A slab form
;; carries no JS properties: the meta is DROPPED there. Carrying it would
;; need a slab-side meta slot, which this file does not have.
(defn- -copy-meta [out form]
  (if (js/Array.isArray out) (-obj-set out "_meta" (-js-get form "_meta")) out))

;; STRUCTURE-AWARE walker — binding positions are never walked (rewriting
;; a destructuring PATTERN into a ctor call breaks the binding). This runs
;; the auto-deftype pass and NOTHING else.
(defn shape-walk-inner [form opts]
  (if (or (nil? form) (not (-js-obj? form)))
    form
    (if (-val-eq (vs.form-runtime/formCount form) 0)
      form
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
                head-name (if (reader-symbol? head) (reader-symbol-name head) nil)]
            (if (or (-val-eq head-name "no-fuse") (-val-eq head-name "pipeline-explain"))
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
                        (shape-walk-default-arm form opts)))))))))))))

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

;; ══ THE BUILT-IN MACRO EXPANDER, IN-MODULE ═════════════════════════════
;;
;; `expand-by-name` applies a built-in macro by NAME: a `cond` over 67
;; rows, the same shape analyzer.vs's `vs-dispatch-special` uses for the
;; special forms and the shape jit_wasm.vs lowers natively. No fn VALUES
;; cross this boundary. The USER-macro table (`ns-macro-get`, fn values)
;; is consulted FIRST by analyzer.vs and is not touched here.
;;
;; Argument split. Each row passes the call's argument forms
;; positionally, as a spread of the form's tail would:
;;   fixed arity      → (expand-X (-fnth a 0) (-fnth a 1) …)  — a missing
;;                      argument reads `undefined` from `-fnth`, exactly
;;                      what a spread passes for a short form.
;;   variadic [x & r] → (x-core (-fnth a 0) (-tail-of a 1))  — the `-core`
;;                      sibling takes the rest as an explicit form, the
;;                      idiom this file uses for `when-let-core` /
;;                      `defn-core` / `if-let-core` ("Core takes body as a
;;                      JS array so when-first can chain without apply").
;;                      Every `expand-X` keeps its variadic signature, so
;;                      applying it to a spread still works.
;;   multi-arity      → dispatched on the argument count: if-not / if-let /
;;                      if-some are the only three, and their 2-arity passes
;;                      `nil` for `else`.
;;
;; `comment` returns nil BY CONTRACT (expand-comment), so "nil expansion"
;; cannot mean "not a macro": membership is a separate question, answered by
;; `builtin-macro-name?` below — the one list (`builtin-macro-names`) analyzer.vs's
;; `lookup-macro` reads too; test/vs/macro_table_test.vs pins that every name in it
;; is reachable, test/vs/macros_by_name_test.vs the expansions.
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
      (-val-eq name "lazy-cat")        (lazy-cat-core a)
      (-val-eq name "delay")           (-list2 (-sym "delay*") (-make-list (-form-into (-vec2 (-sym "fn*") (-vec0)) a)))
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
      (-val-eq name "with-redefs")     (with-redefs-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "with-bindings")   (with-bindings-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "dosync")          (sync-core a)
      (-val-eq name "sync")            (sync-core (-tail-of a 1))
      (-val-eq name "io!")             (io-core a)
      (-val-eq name "with-local-vars") (with-local-vars-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "with-in-str")     (with-in-str-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "time")            (expand-time (-fnth a 0))
      (-val-eq name "async")           (async-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "no-fuse")         (expand-no-fuse (-fnth a 0))
      (-val-eq name "auto-explain")    (expand-auto-explain (-fnth a 0))
      (-val-eq name "pipeline-explain") (expand-pipeline-explain (-fnth a 0))
      (-val-eq name "comment")         nil
      (-val-eq name "for")             (expand-for (-fnth a 0) (-fnth a 1))
      (-val-eq name "doseq")           (doseq-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "defmulti")        (expand-defmulti (-fnth a 0) (defmulti-dispatch-arg a) (defmulti-opt a "default") (defmulti-opt a "hierarchy"))
      (-val-eq name "defmethod")       (defmethod-core (-fnth a 0) (-fnth a 1) (-tail-of a 2))
      (-val-eq name "defrecord")       (defrecord-core (-fnth a 0) (-fnth a 1) (-tail-of a 2))
      (-val-eq name "extend-protocol") (extend-protocol-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "in")              (in-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "future")          (future-core a)
      (-val-eq name "spawn")           (spawn-core a)
      (-val-eq name "pmap")            (expand-pmap (-fnth a 0) (-fnth a 1) (-tail-of a 2))
      (-val-eq name "pmap-sync")       (expand-pmap-sync (-fnth a 0) (-fnth a 1) (-fnth a 2))
      (-val-eq name "with-out-str")    (with-out-str-core a)
      (-val-eq name "with-precision")  (with-precision-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "+>")              (path-thread (-fnth a 0) (-tail-of a 1) false)
      (-val-eq name "+>>")             (path-thread (-fnth a 0) (-tail-of a 1) true)
      (-val-eq name "x>")              (fused-thread-first (-fnth a 0) (transducify-thread (-tail-of a 1) false))
      (-val-eq name "x>>")             (path-thread (-fnth a 0) (transducify-thread (-tail-of a 1) false) true)
      (-val-eq name "=>")              (fused-thread-first (-fnth a 0) (transducify-thread (-tail-of a 1) true))
      (-val-eq name "=>>")             (path-thread (-fnth a 0) (transducify-thread (-tail-of a 1) true) true)
      (-val-eq name "auto>>")           (expand-auto-thread-last (-fnth a 0) (-tail-of a 1))
      (-val-eq name "auto>")            (expand-auto-thread-first (-fnth a 0) (-tail-of a 1))
      (-val-eq name "auto-walk")         (expand-auto-walk a)
      (-val-eq name "auto-defn")         (expand-auto-defn (-fnth a 0) (-tail-of a 1))
      (-val-eq name "auto-ns")           (expand-auto-ns a)
      (-val-eq name "deftest")         (deftest-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "testing")         (testing-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "is")              (expand-is (-fnth a 0) (-fnth a 1))
      (-val-eq name "are")             (are-core (-fnth a 0) (-fnth a 1) (-tail-of a 2))
      (-val-eq name "when-var-exists") (when-var-exists-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "with-open")       (with-open-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "while")           (while-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "clojure.template/do-template") (do-template-core (-fnth a 0) (-fnth a 1) (-tail-of a 2))
      (-val-eq name "clojure.repl/doc")    (carried-repl-core "prog-h-repl-doc" a)
      (-val-eq name "clojure.repl/dir")    (carried-repl-core "prog-h-repl-dir" a)
      (-val-eq name "clojure.repl/source") (carried-repl-core "prog-h-repl-source" a)
      (-val-eq name "clojure.pprint/with-pprint-dispatch") (with-pprint-dispatch-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "clojure.pprint/pp") (-list2 (vs.reader-host/sym "pprint" "clojure.pprint") (-sym "*1"))
      (-val-eq name "clojure.pprint/formatter") (-list2 (vs.reader-host/sym "prog-h-pp-formatter" "vs.core") (-fnth a 0))
      (-val-eq name "clojure.pprint/formatter-out") (-list2 (vs.reader-host/sym "prog-h-pp-formatter-out" "vs.core") (-fnth a 0))
      (-val-eq name "memfn")           (memfn-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "pvalues")         (pvalues-core a)
      (-val-eq name "areduce")         (areduce-core a)
      (-val-eq name "amap")            (amap-core a)
      (-val-eq name "defstruct")       (defstruct-core (-fnth a 0) (-tail-of a 1))
      (-val-eq name "proxy")           (proxy-core a)
      (-val-eq name "p/thrown?")       (m08-thrown-body (-kw "default") a)
      ;; the comparison family: an expansion only off two operands (builtin-macro-form?)
      (-val-eq name "<")               (compare-core name form)
      (-val-eq name "<=")              (compare-core name form)
      (-val-eq name ">")               (compare-core name form)
      (-val-eq name ">=")              (compare-core name form)
      (-val-eq name "=")               (compare-core name form)
      (-val-eq name "not=")            (compare-core name form)
      (-val-eq name "w/deflayout")     (-make-list (-acc-into (-acc1 (vs.reader-host/sym "deflayout" "vs.wasm")) a))
      :else (if (builtin-macro-name? name)
              (-throw-err (str "builtin-macro-names lists " name " but expand-by-name has no row for it"))
              nil))))

;; The membership half of the same table, in the module that owns it — and the ONE list both halves read (L11 C1; VSv1
;; kept one table, BUILTIN_MACROS, macros.js:2169-2250, read by lookupMacro from the analyzer): `builtin-macro-names` is
;; every name `expand-by-name` dispatches, `builtin-macro-name?` is membership in it (its rows, written out as a `cond`
;; that builds nothing — below, post-read-cost), and analyzer.vs's `lookup-macro` is `builtin-macro-name?` — a row
;; added to the list and not to `expand-by-name` is a compile error at the first use (the `:else` arm of `expand-by-name`
;; throws, naming the row), a row added to `expand-by-name` and not to the list is caught
;; by test/vs/macro_table_test.vs. Before, the two lists were hand-written copies and differed by the six `auto-*` rows
;; (the analyzer's lookup-macro had none, so `(auto>> …)` read "Unable to resolve symbol: auto>>").
;; `w/deflayout` is the one qualified spelling among the unqualified names: VSv1's `w_deflayout_` row; the analyzer
;; serves it as `wasm/deflayout` (vs-wasm-op) and `expand-by-name` answers the form with that head, for a direct apply.
;; A fn, not a def: a program that asks the compiler namespace for it reads a defn by name (a carried namespace's value
;; defs are not in the program's var registry).
(defn builtin-macro-names []
  ;; chunks of 14 names, joined: the emitter's vector literal is exercised at corpus sizes (analyzer_scope.vs' 20-name rows), not at 100
  (-form-into
  (-form-into
  (-form-into
  (-form-into
  (-form-into
  (-form-into
     ["->" "->>" "as->" "some->" "some->>" "cond->" "cond->>" "when" "when-not" "when-let" "lazy-seq" "lazy-cat"
      "delay" "when-first"]
     ["when-some" "if-not" "if-let" "if-some" "cond" "condp" "case" "and" "or" "defn" "defn-" "defonce" "doto"
      "dotimes"])
     ["assert" "declare" "bound-fn" "binding" "with-redefs" "with-bindings" "dosync" "sync" "io!"
      "with-local-vars" "with-in-str" "time" "async" "no-fuse"])
     ["auto-explain" "comment" "for" "doseq" "defmulti" "defmethod" "defrecord" "extend-protocol" "in" "future"
      "spawn" "pmap" "pmap-sync" "with-out-str"])
     ["with-precision" "+>" "+>>" "x>" "x>>" "=>" "=>>" "auto>>" "auto>" "auto-walk" "auto-defn"
      "auto-ns" "deftest" "pipeline-explain"])
     ["testing" "is" "are" "when-var-exists" "with-open" "while" "clojure.template/do-template"
      "clojure.repl/doc" "clojure.repl/dir" "clojure.repl/source" "clojure.pprint/with-pprint-dispatch"
      "clojure.pprint/pp" "clojure.pprint/formatter" "clojure.pprint/formatter-out"])
     ["memfn" "pvalues" "areduce" "amap" "defstruct" "proxy" "p/thrown?" "<" "<=" ">" ">=" "=" "not=" "w/deflayout"]))
;; Membership, NOTHING BUILT: a `cond` over `-val-eq`, the strset shape the emitter lowers natively (-m08-missing-var?
;; and analyzer.vs's `special-form?` are the same shape). `lookup-macro` asks this for every list head the analyzer meets
;; (vs-analyze-macro-call) and in its head screens (clj-core-head?, stmt-macro-ok?, sq-core?), so it runs per call form;
;; reading `(builtin-macro-names)` here built the 97-name vector — seven vector literals folded by six `-form-into` — on
;; every call, and a compiled program frees only what an atom's write replaces (vs/docs/architecture.md, Memory).
;; MEASURED (post-read-cost, 2026-10-13, `compile pair w0:1` of one 4,000-call `(defn big [x] (do (+ x 0) …))`, slab pages
;; after analyze): the committed builder 4,785; with the list-reading rows linked into it as members 13,585; the gen-1
;; builder chain13 baked from the five merged lanes 29,537 — which is why that builder ran out of the 2 GiB slab (32,768
;; pages) analyzing core.vs' first half, its backtrace vs-analyze -> vs-analyze-list -> vs-analyze-macro-call ->
;; lookup-macro -> builtin-macro-name? -> builtin-macro-names -> -form-into -> -acc-onto. With this `cond`: 4,785.
;; The rows are `builtin-macro-names`' rows, in its order; test-xfail/reader-analyzer/macro_table_test.vs pins every name
;; of that list answered here and by `lookup-macro`, so a name added to the list and not here is a red test.
(defn builtin-macro-name? [name]
  (cond
    (-val-eq name "->") true                     (-val-eq name "->>") true
    (-val-eq name "as->") true                   (-val-eq name "some->") true
    (-val-eq name "some->>") true                (-val-eq name "cond->") true
    (-val-eq name "cond->>") true                (-val-eq name "when") true
    (-val-eq name "when-not") true               (-val-eq name "when-let") true
    (-val-eq name "lazy-seq") true               (-val-eq name "lazy-cat") true
    (-val-eq name "delay") true                  (-val-eq name "when-first") true
    (-val-eq name "when-some") true              (-val-eq name "if-not") true
    (-val-eq name "if-let") true                 (-val-eq name "if-some") true
    (-val-eq name "cond") true                   (-val-eq name "condp") true
    (-val-eq name "case") true                   (-val-eq name "and") true
    (-val-eq name "or") true                     (-val-eq name "defn") true
    (-val-eq name "defn-") true                  (-val-eq name "defonce") true
    (-val-eq name "doto") true                   (-val-eq name "dotimes") true
    (-val-eq name "assert") true                 (-val-eq name "declare") true
    (-val-eq name "bound-fn") true               (-val-eq name "binding") true
    (-val-eq name "with-redefs") true            (-val-eq name "with-bindings") true
    (-val-eq name "dosync") true                 (-val-eq name "sync") true
    (-val-eq name "io!") true                    (-val-eq name "with-local-vars") true
    (-val-eq name "with-in-str") true            (-val-eq name "time") true
    (-val-eq name "async") true                  (-val-eq name "no-fuse") true
    (-val-eq name "auto-explain") true           (-val-eq name "comment") true
    (-val-eq name "pipeline-explain") true
    (-val-eq name "for") true                    (-val-eq name "doseq") true
    (-val-eq name "defmulti") true               (-val-eq name "defmethod") true
    (-val-eq name "defrecord") true              (-val-eq name "extend-protocol") true
    (-val-eq name "in") true                     (-val-eq name "future") true
    (-val-eq name "spawn") true                  (-val-eq name "pmap") true
    (-val-eq name "pmap-sync") true              (-val-eq name "with-out-str") true
    (-val-eq name "with-precision") true         (-val-eq name "+>") true
    (-val-eq name "+>>") true                    (-val-eq name "x>") true
    (-val-eq name "x>>") true                    (-val-eq name "=>") true
    (-val-eq name "=>>") true                    (-val-eq name "auto>>") true
    (-val-eq name "auto>") true
    (-val-eq name "auto-walk") true              (-val-eq name "auto-defn") true
    (-val-eq name "auto-ns") true                (-val-eq name "deftest") true
    (-val-eq name "testing") true                (-val-eq name "is") true
    (-val-eq name "are") true                    (-val-eq name "when-var-exists") true
    (-val-eq name "with-open") true              (-val-eq name "while") true
    (-val-eq name "clojure.template/do-template") true (-val-eq name "clojure.repl/doc") true
    (-val-eq name "clojure.repl/dir") true       (-val-eq name "clojure.repl/source") true
    (-val-eq name "clojure.pprint/with-pprint-dispatch") true (-val-eq name "clojure.pprint/pp") true
    (-val-eq name "clojure.pprint/formatter") true (-val-eq name "clojure.pprint/formatter-out") true
    (-val-eq name "memfn") true                  (-val-eq name "pvalues") true
    (-val-eq name "areduce") true                (-val-eq name "amap") true
    (-val-eq name "defstruct") true              (-val-eq name "p/thrown?") true
    (-val-eq name "proxy") true
    (-val-eq name "<") true                      (-val-eq name "<=") true
    (-val-eq name ">") true                      (-val-eq name ">=") true
    (-val-eq name "=") true                      (-val-eq name "not=") true
    (-val-eq name "w/deflayout") true
    :else false))

;; THE MACRO EDGE (model-migration Act 3, U3.1): the definition whose body writes a built-in's expansion — the
;; dependency THE SESSION records for a form that expanded it (vs.analyzer/apply-macro -> rt-macro-edge), as it records
;; a var the form reads. One row per arm of expand-by-name above, the arm's own expander; an arm that writes its
;; expansion inline (delay, if-not, if-let, if-some, comment, the pprint three, w/deflayout) names expand-by-name.
;; Changing which def an arm calls changes its row here in the same edit. A helper an expander calls reaches the
;; edge through records.py's stamp of a vs.macros dependency: the digest of its closure within vs.macros.
(defn builtin-expander [name]
  (cond
    (-val-eq name "->")                  "vs.macros/thread-first-core"
    (-val-eq name "->>")                 "vs.macros/thread-last-core"
    (-val-eq name "as->")                "vs.macros/as-thread-core"
    (-val-eq name "some->")              "vs.macros/some-chain"
    (-val-eq name "some->>")             "vs.macros/some-chain"
    (-val-eq name "cond->")              "vs.macros/cond-thread-chain"
    (-val-eq name "cond->>")             "vs.macros/cond-thread-chain"
    (-val-eq name "when")                "vs.macros/when-core"
    (-val-eq name "when-not")            "vs.macros/when-not-core"
    (-val-eq name "when-let")            "vs.macros/when-let-core"
    (-val-eq name "lazy-seq")            "vs.macros/lazy-seq-core"
    (-val-eq name "lazy-cat")            "vs.macros/lazy-cat-core"
    (-val-eq name "delay")               "vs.macros/expand-by-name"
    (-val-eq name "when-first")          "vs.macros/when-first-core"
    (-val-eq name "when-some")           "vs.macros/when-some-core"
    (-val-eq name "if-not")              "vs.macros/expand-by-name"
    (-val-eq name "if-let")              "vs.macros/expand-by-name"
    (-val-eq name "if-some")             "vs.macros/expand-by-name"
    (-val-eq name "cond")                "vs.macros/cond-core"
    (-val-eq name "condp")               "vs.macros/condp-core"
    (-val-eq name "case")                "vs.macros/case-core"
    (-val-eq name "and")                 "vs.macros/and-core"
    (-val-eq name "or")                  "vs.macros/or-core"
    (-val-eq name "defn")                "vs.macros/defn-core"
    (-val-eq name "defn-")               "vs.macros/defn-core"
    (-val-eq name "defonce")             "vs.macros/expand-defonce"
    (-val-eq name "doto")                "vs.macros/doto-core"
    (-val-eq name "dotimes")             "vs.macros/dotimes-core"
    (-val-eq name "assert")              "vs.macros/expand-assert"
    (-val-eq name "declare")             "vs.macros/declare-core"
    (-val-eq name "bound-fn")            "vs.macros/bound-fn-core"
    (-val-eq name "binding")             "vs.macros/binding-core"
    (-val-eq name "with-redefs")         "vs.macros/with-redefs-core"
    (-val-eq name "with-bindings")       "vs.macros/with-bindings-core"
    (-val-eq name "dosync")              "vs.macros/sync-core"
    (-val-eq name "sync")                "vs.macros/sync-core"
    (-val-eq name "io!")                 "vs.macros/io-core"
    (-val-eq name "with-local-vars")     "vs.macros/with-local-vars-core"
    (-val-eq name "with-in-str")         "vs.macros/with-in-str-core"
    (-val-eq name "time")                "vs.macros/expand-time"
    (-val-eq name "async")               "vs.macros/async-core"
    (-val-eq name "no-fuse")             "vs.macros/expand-no-fuse"
    (-val-eq name "auto-explain")        "vs.macros/expand-auto-explain"
    (-val-eq name "pipeline-explain")    "vs.macros/expand-pipeline-explain"
    (-val-eq name "comment")             "vs.macros/expand-by-name"
    (-val-eq name "for")                 "vs.macros/expand-for"
    (-val-eq name "doseq")               "vs.macros/doseq-core"
    (-val-eq name "defmulti")            "vs.macros/expand-defmulti"
    (-val-eq name "defmethod")           "vs.macros/defmethod-core"
    (-val-eq name "defrecord")           "vs.macros/defrecord-core"
    (-val-eq name "extend-protocol")     "vs.macros/extend-protocol-core"
    (-val-eq name "in")                  "vs.macros/in-core"
    (-val-eq name "future")              "vs.macros/future-core"
    (-val-eq name "spawn")               "vs.macros/spawn-core"
    (-val-eq name "pmap")                "vs.macros/expand-pmap"
    (-val-eq name "pmap-sync")           "vs.macros/expand-pmap-sync"
    (-val-eq name "with-out-str")        "vs.macros/with-out-str-core"
    (-val-eq name "with-precision")      "vs.macros/with-precision-core"
    (-val-eq name "+>")                  "vs.macros/path-thread"
    (-val-eq name "+>>")                 "vs.macros/path-thread"
    (-val-eq name "x>")                  "vs.macros/fused-thread-first"
    (-val-eq name "x>>")                 "vs.macros/path-thread"
    (-val-eq name "=>")                  "vs.macros/fused-thread-first"
    (-val-eq name "=>>")                 "vs.macros/path-thread"
    (-val-eq name "auto>>")              "vs.macros/expand-auto-thread-last"
    (-val-eq name "auto>")               "vs.macros/expand-auto-thread-first"
    (-val-eq name "auto-walk")           "vs.macros/expand-auto-walk"
    (-val-eq name "auto-defn")           "vs.macros/expand-auto-defn"
    (-val-eq name "auto-ns")             "vs.macros/expand-auto-ns"
    (-val-eq name "deftest")             "vs.macros/deftest-core"
    (-val-eq name "testing")             "vs.macros/testing-core"
    (-val-eq name "is")                  "vs.macros/expand-is"
    (-val-eq name "are")                 "vs.macros/are-core"
    (-val-eq name "when-var-exists")     "vs.macros/when-var-exists-core"
    (-val-eq name "with-open")           "vs.macros/with-open-core"
    (-val-eq name "while")               "vs.macros/while-core"
    (-val-eq name "clojure.template/do-template") "vs.macros/do-template-core"
    (-val-eq name "clojure.repl/doc")    "vs.macros/carried-repl-core"
    (-val-eq name "clojure.repl/dir")    "vs.macros/carried-repl-core"
    (-val-eq name "clojure.repl/source") "vs.macros/carried-repl-core"
    (-val-eq name "clojure.pprint/with-pprint-dispatch") "vs.macros/with-pprint-dispatch-core"
    (-val-eq name "clojure.pprint/pp")   "vs.macros/expand-by-name"
    (-val-eq name "clojure.pprint/formatter") "vs.macros/expand-by-name"
    (-val-eq name "clojure.pprint/formatter-out") "vs.macros/expand-by-name"
    (-val-eq name "memfn")               "vs.macros/memfn-core"
    (-val-eq name "pvalues")             "vs.macros/pvalues-core"
    (-val-eq name "proxy")               "vs.macros/proxy-core"
    (-val-eq name "areduce")             "vs.macros/areduce-core"
    (-val-eq name "amap")                "vs.macros/amap-core"
    (-val-eq name "defstruct")           "vs.macros/defstruct-core"
    (-val-eq name "p/thrown?")           "vs.macros/m08-thrown-body"
    (-val-eq name "<")                   "vs.macros/compare-core"
    (-val-eq name "<=")                  "vs.macros/compare-core"
    (-val-eq name ">")                   "vs.macros/compare-core"
    (-val-eq name ">=")                  "vs.macros/compare-core"
    (-val-eq name "=")                   "vs.macros/compare-core"
    (-val-eq name "not=")                "vs.macros/compare-core"
    (-val-eq name "w/deflayout")         "vs.macros/expand-by-name"
    :else nil))

(defn builtin-macro-form? [name form]
  (if (-cmp-name? name)
    (let [n (- (vs.form-runtime/formCount form) 1)]
      (if (-val-eq n 2) false (if (-val-eq n 0) false true)))
    true))

;; ── UP1 FINISH unit 1: clojure.core's while · memfn · pvalues · defstruct, Clojure 1.12's expansions ──
;; (while test body…) → (loop [] (when test body… (recur)))
(defn while-core [test body]
  (-list3 (-sym "loop") (-vec0)
    (-make-list (-acc-push (-acc-into (-acc2 (-sym "when") test) body) (-list1 (-sym "recur"))))))
;; UP1 FINISH unit 7: clojure.core's areduce and amap, Clojure 1.12's expansions —
;; (areduce a idx ret init expr) → (let [a__ a l__ (alength a__)] (loop [idx 0 ret init] (if (< idx l__) (recur (inc idx) expr) ret)))
;; (amap a idx ret expr) → (let [a__ a l__ (alength a__) ret (aclone a__)] (loop [idx 0] (if (< idx l__) (do (aset ret idx expr) (recur (inc idx))) ret)))
(defn areduce-core [a]
  (let [arr (tmp-sym "areduce_a__" 0) l (tmp-sym "areduce_l__" 0)
        idx (-fnth a 1) ret (-fnth a 2)]
    (-list3 (-sym "let") (-vec4 arr (-fnth a 0) l (-list2 (-core-sym "alength") arr))
      (-list3 (-sym "loop") (-vec4 idx 0 ret (-fnth a 3))
        (-list4 (-sym "if") (-list3 (-sym "<") idx l)
          (-list3 (-sym "recur") (-list2 (-sym "inc") idx) (-fnth a 4))
          ret)))))
(defn amap-core [a]
  (let [arr (tmp-sym "amap_a__" 0) l (tmp-sym "amap_l__" 0)
        idx (-fnth a 1) ret (-fnth a 2)]
    (-list3 (-sym "let") (-vec6 arr (-fnth a 0) l (-list2 (-core-sym "alength") arr) ret (-list2 (-core-sym "aclone") arr))
      (-list3 (-sym "loop") (-vec2 idx 0)
        (-list4 (-sym "if") (-list3 (-sym "<") idx l)
          (-list3 (-sym "do") (-list4 (-core-sym "aset") ret idx (-fnth a 3)) (-list2 (-sym "recur") (-list2 (-sym "inc") idx)))
          ret)))))
;; (memfn name args…) → (fn [target args…] (.name target args…)) — Clojure's (. target (name args…)), spelled as the
;; method call the analyzer lowers
(defn memfn-core [name args]
  (let [t (tmp-sym "memfn_target__" 0)]
    (-list3 (-sym "fn") (-make-vector (-acc-into (-acc1 t) args))
      (-make-list (-acc-into (-acc2 (-sym (str "." (reader-symbol-name name))) t) args)))))
;; (pvalues e…) → (pcalls (fn [] e) …)
(defn pvalues-core [exprs]
  (let [n (vs.form-runtime/formCount exprs)]
    (loop [i 0 acc (-acc1 (-core-sym "pcalls"))]
      (if (< i n)
        (recur (+ i 1) (-acc-push acc (-list3 (-sym "fn") (-vec0) (-fnth exprs i))))
        (-make-list acc)))))
;; (proxy [C …] [ctor-args…] (m [a…] body…) | (m ([a…] body…) …) …) → (reify C … (m [this a…] body…) …): a proxy's
;; method bodies name `this` without declaring it, so each arity takes it as its first parameter; reify's Java method
;; blocks (the analyzer's java-block-class) register the methods. There is no superclass instance, so the superclass
;; constructor's arguments are not evaluated (cohost.shim's proxy fill reads them the same way). MEASURED before
;; (usermanager on the default core, THE SESSION): ring.middleware.multipart-params' `(proxy [AbstractFileUpload] [])`
;; stopped the compile, `E 5 2151 2 … Unable to resolve symbol: proxy in this context`.
(defn proxy-arity [nm params body]
  (-make-list (-acc-into (-acc-push (-acc1 nm) (-make-vector (-acc-into (-acc1 (-sym "this")) params))) body)))
(defn proxy-arities [acc m]
  (let [n (vs.form-runtime/formCount m)]
    (loop [j 1 acc acc]
      (if (< j n)
        (let [c (-fnth m j)]
          (recur (+ j 1) (-acc-push acc (proxy-arity (-fnth m 0) (-fnth c 0) (-tail-of c 1)))))
        acc))))
(defn proxy-core [a]
  (let [n (vs.form-runtime/formCount a)]
    (loop [i 2 acc (-acc-into (-acc1 (-sym "reify")) (-fnth a 0))]
      (if (< i n)
        (let [m (-fnth a i)]
          (recur (+ i 1)
                 (if (vs.form-runtime/isVector (-fnth m 1))
                   (-acc-push acc (proxy-arity (-fnth m 0) (-fnth m 1) (-tail-of m 2)))
                   (proxy-arities acc m))))
        (-make-list acc)))))
;; (defstruct name keys…) → (def name (create-struct keys…))
(defn defstruct-core [name ks]
  (-list3 (-sym "def") name (-make-list (-acc-into (-acc1 (-sym "create-struct")) ks))))

;; (with-open [x init …] body…) → (let [x init] (try (with-open […] body…) (finally (.close x)))), Clojure's expansion
;; (no bindings: (do body…)). Outside a `vs.` namespace `(.close x)` is the Java lowering's (vs.interop/invoke x
;; "close"), so a shim's registered "close" runs (UP1 A6, test/up1-conformance/A6-CONTRACT.md §5).
(defn with-open-core [bindings body]
  (let [n (vs.form-runtime/formCount bindings)]
    (if (< n 2)
      (-make-list (-form-into (-vec1 (-sym "do")) body))
      (let [x (-fnth bindings 0)]
        (-list3 (-sym "let") (-vec2 x (-fnth bindings 1))
          (-list3 (-sym "try")
            (if (> n 2)
              (-make-list (-form-into (-vec2 (-sym "with-open") (-make-vector (-acc-from bindings 2))) body))
              (-make-list (-form-into (-vec1 (-sym "do")) body)))
            (-list2 (-sym "finally") (-list2 (-sym ".close") x))))))))

;; ══ JAVA METHOD BLOCKS — deftype / defrecord / reify (UP1 A6d unit 3, test/up1-conformance/A6-CONTRACT.md §5) ══════
;; A type's block whose symbol names a class — Object, a java.lang default, an import, a dotted a.b.C — and is no
;; protocol of the program is a JAVA block (the analyzer decides: vs.analyzer/java-block-class). Its methods register
;; with vs.interop under their Java names, so `(.m t)` dispatches, `(instance? I t)` sees the interface and `str` reads a
;; toString (vs.interop/java-str, the analyzer's java-core-name). A protocol block stays extend-type's, as before.

;; {"m" (fn [this …] body…) …} — a map literal of the method specs `impls` (a FORM of (m [this …] body…) /
;; (m ([this] …) ([this a] …)) specs, one per name: -leg-field-impls merged them)
(defn- -java-methods-map [impls]
  (let [n (vs.form-runtime/formCount impls)]
    (loop [i 0 acc (-acc0)]
      (if (< i n)
        (let [spec (-fnth impls i)]
          (recur (+ i 1)
                 (if (vs.form-runtime/isList spec)
                   (-acc-push (-acc-push acc (reader-symbol-name (-fnth spec 0)))
                              (-make-list (-acc-into (-acc1 (-sym "fn")) (-tail-of spec 1))))
                   acc)))
        (-make-map acc)))))

;; (deftype T [f …] …) with Java blocks, the type registered:
;;   (vs.interop/register-class! "<ns>.<T>" {:super "java.lang.Object" :interfaces ["<iface>" …]
;;                                          :methods {"m" (fn [this …] …) …}})
;; `ifaces` the Java blocks' classes but java.lang.Object, `specs` every method spec of the type — the protocol blocks'
;; too: on the JVM a protocol method is a method of the type, `(.area sq)` — each body seeing the fields bare
;; `mut` the ^:mutable fields held in cells (G3): -leg-field-impls* binds them as <f>--vs-cell, the analyzer
;; reading/writing through the cell, so (set! f v) persists on the instance
(defn expand-java-type-leg [cls ifaces fields specs mut]
  (let [impls (-leg-field-impls* (-leg-field-names fields) mut specs)]
    (-list3 (vs.reader-host/sym "register-class!" "vs.interop") cls
      (-make-map (-acc6 (-kw "super") "java.lang.Object"
                        (-kw "interfaces") (-make-vector (-acc-into (-acc0) ifaces))
                        (-kw "methods") (-java-methods-map impls))))))

;; a delegate spec (m [this & a__] (apply (get (get this :vs-reify) "m") this a__)): the method a reify object carries
(defn- -reify-delegate [m]
  (let [this (-sym "this") a (-sym "a__")]
    (-list3 (-sym m) (-vec3 this (-sym "&") a)
      (-list4 (-sym "apply") (-list3 (-core-sym "get") (-list3 (-core-sym "get") this (-kw "vs-reify")) m) this a))))

;; (reify B (m [this …] body…) …) — `key` the site's type key "<ns>/reify__<k>", `cls` its class "<ns>.reify__<k>",
;; `pitems` the protocol blocks as written (symbols and specs), `ifaces` the Java blocks' classes but java.lang.Object,
;; `specs` every method spec, `java?` whether a Java block is there →
;;   (let [reify__o {:vs-type key :vs-reify {"m" (fn [this …] body…) …}}]       ;; the object carries its closures
;;     (do (swap! P (fn [r__] (assoc r__ "m" (assoc (get r__ "m") key <delegate>)))) …)   ;; per protocol method
;;     (when-not (vs.interop/known-class? cls)                                         ;; with a Java block, once
;;       (vs.interop/register-class! cls {:super "java.lang.Object" :interfaces [...] :methods {"m" <delegate> …}}))
;;     reify__o)
;; A delegate reads the object's own fn, so every reify object keeps its own closure: a reify made in a fn over its
;; locals answers with its own.
(defn expand-reify-leg [key cls pitems ifaces specs java?]
  (let [o     (-sym "reify__o")
        impls (-leg-field-impls (-vec0) specs)
        n     (vs.form-runtime/formCount impls)
        np    (vs.form-runtime/formCount pitems)
        dpi   (loop [i 0 acc (-acc0)]                    ;; the protocol blocks, each spec its delegate
                (if (< i np)
                  (let [x (-fnth pitems i)]
                    (recur (+ i 1) (-acc-push acc (if (vs.form-runtime/isList x) (-reify-delegate (reader-symbol-name (-fnth x 0))) x))))
                  (-make-vector acc)))
        dms   (loop [i 0 acc (-acc0)]                    ;; every method, its delegate as a Java method
                (if (< i n)
                  (recur (+ i 1) (-acc-push acc (-reify-delegate (reader-symbol-name (-fnth (-fnth impls i) 0)))))
                  (-make-vector acc)))
        body  (-acc2 (-sym "let") (-vec2 o (-make-map (-acc4 (-kw "vs-type") key (-kw "vs-reify") (-java-methods-map impls)))))
        body  (if (> np 0)
                (-acc-push body (expand-extend-type-leg key (-make-list (-acc-into (-acc2 (-sym "extend-type") (-sym "_")) dpi))))
                body)
        body  (if java?
                (-acc-push body
                  (-list3 (-sym "when-not") (-list2 (vs.reader-host/sym "known-class?" "vs.interop") cls)
                    (-list3 (vs.reader-host/sym "register-class!" "vs.interop") cls
                      (-make-map (-acc6 (-kw "super") "java.lang.Object"
                                        (-kw "interfaces") (-make-vector (-acc-into (-acc0) ifaces))
                                        (-kw "methods") (-java-methods-map dms))))))
                body)]
    (-make-list (-acc-push body o))))
;; ══ CLJS HOST BLOCKS — deftype / reify in the CLJS dialect (CLJSJ, docs/cljs-compat/design.md §6.4) ══════════════════
;; A CLJS type's block `Object` or a cljs.core protocol (ICounted, IDeref …) is a HOST block (the analyzer decides:
;; vs.analyzer/cljs-host-block?). Its methods register on the type's class with vs.cljs — receiver first, under their
;; written names ("pop", "-count") — so `(.pop b)` (vs.cljs/invoke), `(count b)` (vs.cljs/count* reads "-count") and
;; `@r` (vs.cljs/deref* reads "-deref") reach them. A program protocol block stays extend-type's, as before.

;; (vs.cljs/register-type! "<ns>.<T>" {"m" (fn [this …] body…) …}) — a CLJS deftype's host block methods `specs`, each
;; body seeing the fields bare (`mut`'s through their cells)
(defn expand-cljs-type-leg [cls fields mut specs]
  (-list3 (vs.reader-host/sym "register-type!" "vs.cljs") cls
          (-java-methods-map (-leg-field-impls* (-leg-field-names fields) mut specs))))

;; (deftype T [f …] …) with ^:mutable fields or host blocks: `pform` the deftype of its program protocol blocks, `hspecs`
;; its host blocks' method specs, `mut` its ^:mutable fields' names →
;;   (do <expand-deftype-leg* of pform, mut held in cells> (vs.cljs/register-type! "<ns>.<T>" {…}))
(defn expand-cljs-deftype-leg [qname tname cls pform hspecs mut]
  (let [dt (expand-deftype-leg* qname tname pform mut)]
    (if (> (vs.form-runtime/formCount hspecs) 0)
      (-list3 (-sym "do") dt (expand-cljs-type-leg cls (-fnth pform 2) mut hspecs))
      dt)))

;; (reify …) with a host block: expand-reify-leg's object (it carries its closures) and protocol delegates, and the host
;; blocks' delegates registered once on the site's class `cls` —
;;   (let [reify__o {:vs-type key :vs-reify {"m" (fn [this …] …) …}}]
;;     <the program protocols' delegates, as expand-reify-leg>
;;     (when-not (vs.cljs/known-class? cls) (vs.cljs/register-type! cls {"-deref" <delegate> …}))
;;     reify__o)
;; `pitems` the program protocol blocks as written, `specs` every method spec, `hspecs` the host blocks' specs
(defn expand-cljs-reify-leg [key cls pitems specs hspecs]
  (let [o      (-sym "reify__o")
        impls  (-leg-field-impls (-vec0) specs)
        himpls (-leg-field-impls (-vec0) hspecs)
        np     (vs.form-runtime/formCount pitems)
        nh     (vs.form-runtime/formCount himpls)
        dpi    (loop [i 0 acc (-acc0)]
                 (if (< i np)
                   (let [x (-fnth pitems i)]
                     (recur (+ i 1) (-acc-push acc (if (vs.form-runtime/isList x) (-reify-delegate (reader-symbol-name (-fnth x 0))) x))))
                   (-make-vector acc)))
        dhs    (loop [i 0 acc (-acc0)]
                 (if (< i nh)
                   (recur (+ i 1) (-acc-push acc (-reify-delegate (reader-symbol-name (-fnth (-fnth himpls i) 0)))))
                   (-make-vector acc)))
        body   (-acc2 (-sym "let") (-vec2 o (-make-map (-acc4 (-kw "vs-type") key (-kw "vs-reify") (-java-methods-map impls)))))
        body   (if (> np 0)
                 (-acc-push body (expand-extend-type-leg key (-make-list (-acc-into (-acc2 (-sym "extend-type") (-sym "_")) dpi))))
                 body)
        body   (if (> nh 0)
                 (-acc-push body
                   (-list3 (-sym "when-not") (-list2 (vs.reader-host/sym "known-class?" "vs.cljs") cls)
                     (-list3 (vs.reader-host/sym "register-type!" "vs.cljs") cls (-java-methods-map dhs))))
                 body)]
    (-make-list (-acc-push body o))))
