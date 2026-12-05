;; form_runtime.vs — the slab-form producer and the polymorphic form-accessor
;; layer (ns vs.form-runtime).
;;
;; A reader/analyzer FORM has two representations:
;;   • a JS array branded by its ._type ("list" / "vector" / "map" / "set");
;;   • a slab FORM block, addressed by a bare integer offset.
;; This module produces slab forms when a kernel ctx is wired
;; (produceList / produceVector), and gives every consumer accessors —
;; count, nth, some / every / find / map, the list / vector / number-form
;; classifiers — that work over either representation. installFormBridges
;; installs those accessors on a runtime object under the runtime's names.
;;
;; The accumulator discriminator and the typeof number/boolean tests are calls
;; into vs.kernel-collections (resolve-accumulator, js-number?, js-boolean?);
;; typeof string is core string?. The reader form model (reader-symbol?,
;; reader-symbol-name, reader-symbol-ns, reader-keyword?, reader-items-array)
;; and the exact-JS predicates (js-function?, js-typeof-object?,
;; js-number-form?, js-not-identical?, js-branded?) have no .vs definition in
;; this tree; they resolve to bindings the loading runtime provides.
;;
;; WHY a flag + a Set, not a representation swap:
;;   • installFormBridges re-points the runtime's form bridges (last-wins);
;;     code that still builds ._type arrays keeps working, so a mixed
;;     corpus stays correct.
;;   • a slab form is a bare integer offset; exact membership in frOffsets
;;     (never @+0 heuristics) tells a sub-form offset from a literal int.
;;   • a form with a non-encodable element (regex, arbitrary object) is
;;     produced as a JS ARRAY (the fallback) — never throws, never
;;     half-migrates; every consumer below is polymorphic over both reps.
;;
;; formNth semantics (matches the native arm and JS array indexing):
;;   • a SUB-FORM element stays a slab offset (recursion stays slab-native);
;;   • a LEAF element decodes to its JS value.
;;
;; Thread-safety (auto-parallelizing runtime rule): frState,
;; frOffsets and frRawOffsets are main-thread state; nothing here is
;; reconstructed on workers — the bridges are installed on the main-thread
;; runtime only.
;;
;; The producer flag defaults ON (setSlabFormsEnabled toggles it). Slab
;; forms are active whenever the flag is on and a kernel ctx with a knc
;; is wired via setSlabFormsCtx (jit ctx setup); see slabFormsActive.
;;
(ns vs.form-runtime)

;; ── state (host objects; main-thread only) ────────────────────────────
(def frState (let [o (js/Object.)]
               (set! (.-enabled o) true)
               (set! (.-ctx o) nil)
               o))
;; A real host Set: numeric slab-offset membership with a load-bearing
;; .clear (resetFormOffsets) — the (js/Set.) lowering's clear is not
;; trusted here (js/Map's measured as a no-op). Constructed via
;; Reflect.construct: this file's emit refuses the js/globalThis.Set.
;; ctor spelling (measured), and a plain call over an aget carries no
;; ctor lowering to mangle.
(def frOffsets (js/Reflect.construct (vs.core/aget js/globalThis "Set") (js/Array.)))
;; frRawOffsets — the subset of frOffsets whose SLOTS hold RAW child values
;; (an AST-node offset, a slot int) instead of offsets to encoded knc blocks.
;; `build-slab-form` below encodes every slot (it gates on `encodable?`
;; first), so its blocks decode; `vs.analyzer-scope/form-vec-from-acc` copies
;; the analyzer's children accumulator through verbatim, and an analyzed child
;; is an AST-node offset, which `knc.from-val` cannot decode ("unknown value type
;; key 0x41434154" — 'ACAT', a catch AST node; measured). The native leg makes
;; no such split: `$fnth` in kernel/wasm/program-runtime.wat answers
;; `i32.load(v+24+4i)` raw for every FORM, so raw IS the consumers' ABI and
;; decoding those slots would diverge from it.
;; The discriminant is PER BLOCK, not per slot: a raw slot may hold a small
;; slot INT, which is indistinguishable from an encoded block's offset by any
;; probe of the pointee. registerSlabForm (below) is this Set's writer; see
;; raw-slab-form? for the reader.
(def frRawOffsets (js/Reflect.construct (vs.core/aget js/globalThis "Set") (js/Array.)))

(defn setSlabFormsEnabled [b] (set! (.-enabled frState) (if b true false)) nil)
(defn setSlabFormsCtx [c] (set! (.-ctx frState) c) nil)
(defn slabFormsActive []
  (if (.-enabled frState)
    (let [c (.-ctx frState)]
      (if c (if (.-knc c) true false) false))
    false))
(defn resetFormOffsets [] (.clear frOffsets) (.clear frRawOffsets) nil)
(defn slab-form? [x] (if (js/Boolean (vs.kernel-collections/js-number? x)) (.has frOffsets x) false))
;; registerSlabForm — the frOffsets writer for FORM blocks minted OUTSIDE
;; `build-slab-form`, e.g. a block made through `frameCreate` (the
;; frame-primitive path analyzer_scope.vs's producers use). Without it
;; such a block never enters the registry: `slab-form?` answers false for
;; it, every consumer that discriminates on it falls to the JS-array arm,
;; and `form-map` reaches `(.map <number> f)` (`TypeError: l0.map is not
;; a function`). Registers the block in frRawOffsets too: its slots are raw.
;; Exposed as a fn because `frOffsets` is a `def`: a cross-ns `def` read
;; carries no hostless alias row, a bridged fn does. Returns the offset.
;;
(defn registerSlabForm [off] (do (.add frOffsets off) (.add frRawOffsets off) off))
;; raw-slab-form? — is this block's slot ABI the raw one? See frRawOffsets.
(defn raw-slab-form? [x] (.has frRawOffsets x))

;; ── encodability ──────────────────────────────────────────────────────
(defn js-array-form? [x]
  (if (js/Array.isArray x)
    (let [t (.-_type x)]
      (if (js/Object.is t "list") true
        (if (js/Object.is t "vector") true
          (if (js/Object.is t "map") true
            (js/Object.is t "set")))))
    false))

;; A slab FORM carries an integer in an i32 slot (knc to-val → to-int's
;; `bit-or v 0`), so an integer beyond the i32 range is NOT encodable — the
;; JS-array form carries it exactly (through a slab form 4294967296 would
;; read back as 0). A reader-tagged float (a Number box) is not an integer
;; and stays encodable (FLOAT64).
(defn- -i32-or-float? [x]
  (if (js/Number.isInteger x) (if (>= x -2147483648) (<= x 2147483647) false) true))

;; A nested MAP / SET array is NOT encodable here. The analyzer's map and
;; set classifiers are JS-array intrinsics
;; (`Array.isArray(x) && x._type === "map"`), so a slab map/set form is
;; unclassifiable — measured: `vs-analyze: unported form ?` on
;; `(identity {:a 1 :b 2})` when the macro expander rebuilt its forms through
;; produceVector and this recursion re-encoded the map as a slab form. The
;; reader does not hit it because it reads before the kernel ctx is wired.
;; Lists and vectors keep encoding: their classifiers are the polymorphic
;; bridges (list-form? / vector-form?). Lifting this fence needs slab-aware
;; map/set classifiers (kernel form-map?/form-set? + map-form?/set-form?).
(defn- -list-or-vec-array? [x]
  (let [t (.-_type x)] (if (js/Object.is t "list") true (js/Object.is t "vector"))))
(defn encodable? [x]
  (if (nil? x) true
    (if (js/Boolean (vs.kernel-collections/js-boolean? x)) true
      (if (js/Boolean (vs.kernel-collections/js-number? x)) (-i32-or-float? x)
        (if (js/Boolean (string? x)) true
          (if (js/Boolean (reader-keyword? x)) true
            (if (js-array-form? x)
              (if (-list-or-vec-array? x)
                (if (.every x (fn [e] (encodable? e))) true false)
                false)
              (slab-form? x))))))))

(defn formEncodable [x] (encodable? x))

;; ── producer ──────────────────────────────────────────────────────────
(defn form-typekey-of [knc t]
  (if (js/Object.is t "vector") (.-FORM_VEC_TYPEKEY knc)
    (if (js/Object.is t "map") (.-FORM_MAP_TYPEKEY knc)
      (if (js/Object.is t "set") (.-FORM_SET_TYPEKEY knc)
        (.-FORM_LIST_TYPEKEY knc)))))

(defn build-slab-form [items typeKey]
  (let [ctx (.-ctx frState)
        knc (.-knc ctx)
        elemOffsets (.map items
                          (fn [it]
                            (if (slab-form? it) it
                              (if (js-array-form? it)
                                (build-slab-form it (form-typekey-of knc (.-_type it)))
                                (.to-form-val knc ctx it)))))
        off (.form-create knc ctx typeKey elemOffsets)]
    (.add frOffsets off)
    off))

(defn js-brand [items t]
  (let [a (.slice items 0)]
    (set! (.-_type a) t)
    a))

(defn produceList [items0]
  (let [items (reader-items-array items0)]
    (if (if (slabFormsActive) (.every items (fn [e] (encodable? e))) false)
      (build-slab-form items (.-FORM_LIST_TYPEKEY (.-knc (.-ctx frState))))
      (js-brand items "list"))))

(defn produceVector [items0]
  (let [items (reader-items-array items0)]
    (if (if (slabFormsActive) (.every items (fn [e] (encodable? e))) false)
      (build-slab-form items (.-FORM_VEC_TYPEKEY (.-knc (.-ctx frState))))
      (js-brand items "vector"))))

;; ── polymorphic consumers (slab-offset form OR JS-array form) ─────────
(defn nth-slab [off i]
  (let [ctx (.-ctx frState)
        eOff (.form-nth (.-knc ctx) ctx off i)]
    (if (slab-form? eOff) eOff
      (if (raw-slab-form? off) eOff (.from-val (.-knc ctx) ctx eOff)))))

;; The number-FORM test, exported — registry first, so a slab form's offset
;; (a bare JS number) is never mistaken for a number literal. `number?`
;; cannot make that distinction; the macro expander's path-step would take
;; `(- 4)` for a number once it arrives as a slab form (measured: `(+>> 3 (- 4))`
;; answered nil). This is the body the isNumberForm bridge installs.
(defn number-form? [f] (if (slab-form? f) false (js/Boolean (js-number-form? f))))

(defn list-form? [x]
  (if (slab-form? x)
    (let [ctx (.-ctx frState)] (.form-list? (.-knc ctx) ctx x))
    (if (js/Array.isArray x) (js/Object.is (.-_type x) "list") false)))

(defn vector-form? [x]
  (if (slab-form? x)
    (let [ctx (.-ctx frState)] (.form-vector? (.-knc ctx) ctx x))
    (if (js/Array.isArray x) (js/Object.is (.-_type x) "vector") false)))

(defn form-count [x0]
  (let [x (vs.kernel-collections/resolve-accumulator x0)]
    (if (slab-form? x)
      (let [ctx (.-ctx frState)] (.form-count (.-knc ctx) ctx x))
      (.-length x))))

;; A slab read past the end answers UNDEFINED, as `aget` does on the array
;; leg. Unguarded, `nth-slab` reads the next block's bytes and `from-val`
;; throws (`unknown value type key 0xd7`, measured in the analyzer's
;; __vs-ed-seq reading `(jsNth pattern (+ i 2))` for an absent `:as`). The
;; analyzer leans on undefined-past-the-end throughout.
(defn form-nth [x0 i]
  (let [x (vs.kernel-collections/resolve-accumulator x0)]
    (if (slab-form? x)
      (if (if (>= i 0) (< i (form-count x)) false) (nth-slab x i) js/undefined)
      (vs.core/aget x i))))

;; The analyzer's polymorphic FORM vocabulary, exported under the names the
;; bridges install (installFormBridges below), so a qualified call such as
;; `(vs.form-runtime/formNth f i)` reaches the same body as the runtime's
;; bridge row (`rt.formNth`, …) without a per-caller seam row. The macro
;; expander (macros.vs) is a consumer. In the native program runtime the
;; same operations are the `fnth` / `fc` / `isls` / `isvc` / `isnumf` /
;; `ml` / `mv` exports of kernel/wasm/program-runtime.wat (the bake alias
;; rows map these names onto them).
;; Each export is a one-line delegate to the kebab-case body above.
;;
(defn formNth [f i] (form-nth f i))
(defn formCount [f] (form-count f))
(defn isList [x] (list-form? x))
(defn isVector [x] (vector-form? x))
(defn isNumberForm [f] (number-form? f))
(defn makeList [items] (produceList items))
(defn makeVector [items] (produceVector items))

(defn form-some? [x0 pred]
  (let [x (vs.kernel-collections/resolve-accumulator x0)]
    (if (slab-form? x)
      (let [ctx (.-ctx frState)
            n (.form-count (.-knc ctx) ctx x)]
        (loop [i 0]
          (if (< i n)
            (if (js/Boolean (pred (nth-slab x i))) true (recur (+ i 1)))
            false)))
      (.some x pred))))

(defn form-every? [x0 pred]
  (let [x (vs.kernel-collections/resolve-accumulator x0)]
    (if (slab-form? x)
      (let [ctx (.-ctx frState)
            n (.form-count (.-knc ctx) ctx x)]
        ;; value-in-THEN shape: the frozen emit drops a literal in the
        ;; else-position after a then-recur (emits `return null`) — form-some?/
        ;; form-find's then-position values emit correctly, so mirror them.
        (loop [i 0]
          (if (< i n)
            (if (js/Object.is (js/Boolean (pred (nth-slab x i))) false)
              false
              (recur (+ i 1)))
            true)))
      (.every x pred))))

(defn form-find [x0 pred]
  (let [x (vs.kernel-collections/resolve-accumulator x0)]
    (if (slab-form? x)
      (let [ctx (.-ctx frState)
            n (.form-count (.-knc ctx) ctx x)]
        (loop [i 0]
          (if (< i n)
            (let [el (nth-slab x i)]
              (if (js/Boolean (pred el)) el (recur (+ i 1))))
            nil)))
      ;; matches `x.find(pred) || null`: any falsy find result
      ;; (undefined / 0 / "" / false) normalizes to nil.
      (let [r (.find x pred)]
        (if (js/Boolean r) r nil)))))

(defn form-map [x0 f]
  (let [x (vs.kernel-collections/resolve-accumulator x0)]
    (if (slab-form? x)
      (let [ctx (.-ctx frState)
            n (.form-count (.-knc ctx) ctx x)
            out (js/Array.)]
        (loop [i 0]
          (if (< i n)
            (do (.push out (f (nth-slab x i))) (recur (+ i 1)))
            nil))
        out)
      (.map x f))))

;; Decode a (possibly slab) form to a JS ._type array, recursively — the
;; boundary decoder for handing a form to code that reads JS arrays. Two reps:
;;   • pure slab form (offset in frOffsets): knc.from-form recurses fully;
;;   • mixed-rep JS array (producer fell back on ONE non-encodable sibling;
;;     other siblings may be slab offsets). Flag-off guard: an empty
;;     frOffsets fast-paths with no allocation.
(defn to-js-form [x0]
  (let [x (if (nil? x0) x0 (reader-items-array x0))]
    (if (slab-form? x)
      (if (raw-slab-form? x)
        ;; raw slots: `from-form` would recurse into `from-val` and throw on the
        ;; first AST-node child. The array of raw children IS what the
        ;; array-reading consumers expect, so hand that back.
        (let [n (form-count x) out (js/Array.)]
          (loop [i 0]
            (if (< i n) (do (.push out (nth-slab x i)) (recur (+ i 1))) nil))
          out)
        (let [ctx (.-ctx frState)] (.from-form (.-knc ctx) ctx x)))
      (if (if (js/Array.isArray x) (> (.-size frOffsets) 0) false)
        (let [st (js/Object.)]
          (set! (.-changed st) false)
          (let [decoded (.map x
                              (fn [el]
                                (let [d (if (slab-form? el)
                                          (let [ctx (.-ctx frState)]
                                            (.from-form (.-knc ctx) ctx el))
                                          (if (js/Array.isArray el) (to-js-form el) el))]
                                  (do (if (js/Boolean (js-not-identical? d el))
                                        (set! (.-changed st) true)
                                        nil)
                                      d))))]
            (if (.-changed st)
              (do (if (js/Boolean (js-branded? x))
                    (set! (.-_type decoded) (.-_type x))
                    nil)
                  decoded)
              x)))
        x))))

;; ── bridge installer ──────────────────────────────────────────────────
;; Re-points a runtime's form-consuming bridges to the polymorphic versions
;; and the form constructors to the flag-aware producers. Called at the END
;; of each layer wire (last-wins). Every bridge checks the flag at CALL
;; time, so flag-OFF behavior is identical to the originals. Key points:
;; isNumber must exclude slab offsets (else every form reads as a number);
;; macroHeadName reads a slab form's head; the wrap0 set decodes the form
;; arg for array-reading fns; analyzeFnArity decodes each body form; and
;; applyMacro decodes both the macro's input and its output.
(defn installFormBridges [runtime]
  (vs.core/aset runtime "makeList" (fn [items] (produceList items)))
  (vs.core/aset runtime "makeVector" (fn [items] (produceVector items)))
  (vs.core/aset runtime "isList" (fn [x] (list-form? x)))
  (vs.core/aset runtime "isVector" (fn [x] (vector-form? x)))
  (vs.core/aset runtime "formCount" (fn [x] (form-count x)))
  ;; NO bare `nth` mirror (banked trio __vs_formNth/polymorphic-nth/polymorphic-count maps
  ;; to jsNth/jsLen in _uniResolve; a `nth` row here shadowed core nth).
  (vs.core/aset runtime "formNth" (fn [x i] (form-nth x i)))
  (vs.core/aset runtime "len" (fn [x] (form-count x)))
  ;; form CLASSIFICATION: a slab form is a BARE INTEGER offset — the scalar
  ;; classifiers must exclude it (else vs-analyze-literal reads the whole
  ;; form as an int literal == the offset), and the collection classifiers
  ;; must include it.
  (vs.core/aset runtime "isNumberForm" (fn [f] (number-form? f)))
  (vs.core/aset runtime "isNumber"
        (fn [x] (if (js/Boolean (vs.kernel-collections/js-number? x)) (if (slab-form? x) false true) false)))
  (vs.core/aset runtime "isJsArray"
        (fn [x] (if (js/Array.isArray x) true (slab-form? x))))
  (vs.core/aset runtime "isObject"
        (fn [x] (if (js/Boolean (js-typeof-object? x)) true (slab-form? x))))
  (vs.core/aset runtime "macroHeadName"
        (fn [f]
          (let [h (form-nth f 0)]
            (if (js/Boolean (reader-symbol? h))
              (if (js/Boolean (reader-symbol-ns h)) nil (reader-symbol-name h))
              nil))))
  (vs.core/aset runtime "jsNth" (fn [x i] (form-nth x i)))
  (vs.core/aset runtime "jsLen" (fn [x] (form-count x)))
  (vs.core/aset runtime "agetSlab"
        (fn [x0 k]
          (let [x (vs.kernel-collections/resolve-accumulator x0)]
            (if (if (js/Boolean (vs.kernel-collections/js-number? k)) (slab-form? x) false) (form-nth x k) (vs.core/aget x k)))))
  (vs.core/aset runtime "arrSome" (fn [x p] (form-some? x p)))
  (vs.core/aset runtime "arrEvery" (fn [x p] (form-every? x p)))
  (vs.core/aset runtime "arrFind" (fn [x p] (form-find x p)))
  (vs.core/aset runtime "arrMap" (fn [x f] (form-map x f)))
  ;; array-reading fns: decode the form arg at each call boundary
  ;; (from-form recurses; a non-slab arg passes through ⇒ flag-off inert).
  (let [wrap0 (fn [key]
                (let [o (vs.core/aget runtime key)]
                  (if (js/Boolean (js-function? o))
                    (vs.core/aset runtime key
                          (fn [f & rest]
                            (let [a (js/Array.)]
                              (.push a (to-js-form f))
                              (.apply o nil (.concat a rest)))))
                    nil)))]
    (wrap0 "__vs_parseNsForm")
    (wrap0 "formSlice")
    (wrap0 "analyzeChild")
    (wrap0 "analyzeChildren")
    (wrap0 "analyzeTail"))
  ;; analyzeFnArity(paramVec, bodyForms, …): paramVec is a form; bodyForms
  ;; is an ARRAY of forms (decode each element).
  (let [afa (.-analyzeFnArity runtime)]
    (if (js/Boolean (js-function? afa))
      (vs.core/aset runtime "analyzeFnArity"
            (fn [paramVec bodyForms & rest]
              (let [a (js/Array.)]
                (.push a (to-js-form paramVec))
                (.push a (if (js/Array.isArray bodyForms)
                           (.map bodyForms (fn [b] (to-js-form b)))
                           (to-js-form bodyForms)))
                (.apply afa nil (.concat a rest)))))
      nil))
  ;; applyMacro(macroFn, f) = macroFn(...f.slice(1)) over raw-access macro
  ;; fns: hand them a decoded form; decode the macro OUTPUT too (it may be
  ;; a slab form built by makeList→produceList).
  (let [orig (.-applyMacro runtime)]
    (if (js/Boolean (js-function? orig))
      (vs.core/aset runtime "applyMacro"
            (fn [macroFn f] (to-js-form (orig macroFn (to-js-form f)))))
      nil))
  nil)

;; ── slabFormsCtx ──
;; The node-read ctx, readable: the getter for the ctx `setSlabFormsCtx`
;; stores in frState. The JIT wiring sets the IR node-read ctx and this ctx
;; from one acquired kernel ctx, and pushes that same ctx as the node-read
;; ctx for the duration of a wasm emit, so this getter answers the ctx the
;; emitter's node reads run against. It reads frState only; nothing here
;; changes how the ctx is stored or acquired.
;;
;; Consumer: jit_wasm.vs's native ir-get / ir-nth / __vs-irCount,
;; which read IR nodes through `(vs.form-runtime/slabFormsCtx)`.
(defn slabFormsCtx [] (.-ctx frState))
;; ── end slabFormsCtx ──
