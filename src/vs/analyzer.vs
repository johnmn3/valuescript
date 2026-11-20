;; analyzer.vs — the language-implementation analyzer (ns vs.analyzer):
;; reader forms → analyzed nodes.
;;
;; STRATUM: this is the lang-impl analyzer. There is no kernel analyzer
;; module; name this layer in every commit subject anyway.
;;
;; ARCHITECTURE:
;;   - `vs-analyze` is the entry: literal kinds → symbol → list / vector /
;;     map / set, each wrapped in vs-with-loc. Lists dispatch by head:
;;     special forms (vs-dispatch-special), then macros
;;     (vs-analyze-macro-call), then the call path. Every recursion goes
;;     back through vs-analyze itself.
;;   - A body that cannot handle its input returns nil; the dispatcher
;;     turns that into `vs-unported-throw` ("vs-analyze: unsupported form …").
;;   - Scope and namespace state live in vs.analyzer-scope; node
;;     construction, interning and form reads go through `__vs-*`
;;     primitives (node ctors, symbol/keyword readers, form accessors).
;;     What lives here is the per-form ANALYSIS LOGIC — the dispatch, the
;;     shape checks, the recursion.
;;   - The file is organized in numbered REGIONs (leaves & collections,
;;     control & sequencing, functions & defs, quoting & macros, errors &
;;     host, types & protocols, …) plus the dispatch spine, the
;;     destructuring and case helpers, WIT/WASM binding synthesis, and
;;     the macro-fn builders. Every defn takes [form scope ns opts]
;;     unless noted.

(ns vs.analyzer {:vs/lang true})

;; ── smoke (proves the wire end-to-end; keep first) ───────────────
;; Returns a recognizable sentinel a smoke gate asserts on. Not a
;; real analyzer body.
;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
;; P2.6 re-base (Branch A at-form rule): names the merge of landing A (3659ca036) uses before their defn —
;; census4 over the merged corpus
(declare vs-letfn-hoistable mx-acc-from)

;; INTEROP-2 (5108158)'s WIT binding helpers, used above their defs: MEASURED (EM7, 2026-10-19 ET) main 281b20e's
;; analyzer.vs did not `compile pair` under main's own builder (`X 2 0 6737 Unable to resolve symbol: vs-foreign-leaf`),
;; nor under any post-Branch-A generation — a chain from main's tree died at gen-2 on every analyzer window
;; L21 / EM7: the last-use pass's entry points, at the end of the file
(declare lu-let-form lu-loop-form lu-note-def! lu-stmt-form lu-literal-form)
(declare accumulator-1 accumulator-2 class-value-node cljs-cell-local cljs-cell-read cljs-core-ns-sym? cljs-core-var-node cljs-goog-global? cljs-js-ns? cljs-js-symbol cljs-lowering? cljs-sym core-dyn-applies? core-dyn-kind core-dyn-read-form core-value-fn java-dotted-class? java-lowering? native-cell-local native-cell-read ns-op-throw opt-allow-unresolved starts-with unknown-alias? vs-analyze vs-compile-error! vs-foreign-ref form-vec auto-kw-acc reader-map null-form? vs-analyze-child vs-form-to-string vs-analyze-map0 vs-analyze-set0 local-head? lookup-macro ns-macro-get ns-refer-macro apply-macro vs-child-opts cljs-let-defs-form cljs-let-defs? vs-let-core loop-destructure-form simple-bindings accumulator-3 mx-acc-onto cljs-letfn-form letfn-specs-valid vs-letfn-core cljs-set-form native-cell-set-form vs-set-host! scope-local vs-set-host-place! native-field-place? native-field-set-form accumulator-4 accumulator-5 vs-var-of cljs-spelled ns-add-def vs-def-core form-slice purity-fn-form? __vs-jsConcat num-ns? accumulator-push scope-closed-over cljs-multi-variadic-form cljs-multi-variadic? cljs-self-cell-fn? cljs-self-cell-form cljs-wide8-form cljs-wide8? named-dispatch-fn? named-dispatch-form vs-fn-core cljs-params-variadic? sq-expand mark-redef-vars! mx-expand vs-try-core do-wrap try-check! try-dispatch-form host-new java-call-node leg-new vs-foreign-nodes analyze-tail case-build clause-pair cljs-deftype-form cljs-type-form? java-deftype-form java-type-part js-type-key underscores-to-dashes vs-unported-throw leg-new-suffix vs-analyze-list-tail2 cljs-call-form cljs-reify-form cljs-type-part ctor-class-name java-ctor-class java-dot-form java-dot-form? java-import-form? java-definterface-form? java-definterface! java-invoke-node java-io-call? java-io-form java-reify-form java-reify-form? java-served-node java-sync-form java-sync-form? ns-op-name ns-op-with-load qualified-method-head? vs-analyze-children vs-kw-text ed-seq-nth check-reserved-defmacro clj-core-head? cljs-bare-head cljs-core-head? dialect-directive! dialect-directive? dots-form mx-definline sq-nested? mx-core-ns? wit-kind wit-name accumulator-every? wit-fields wit-type wit-members wit-inner wit-error-node wit-ok accumulator-map wit-cases accumulator-some? wit-item wit-items vs-forms-text vs-wit-parse accumulator-count accumulator-find template-bindings-get template-bindings-has? vs-expand-syntax-quote accumulator-push-all check-reserved-name note-def bind-entry-sig vs-foreign-defn wit-item-type wit-form vs-foreign-lower accumulator-concat wit-params vs-deflayout-form vs-lay-overlap arity-shape-body arity-shape-fixed-count arity-shape-rest-param cljs-proto-method cljs-for-expand cljs-for-groups cljs-host-block? cljs-protocol-name cljs-var-name cljs-scope-in-fn? catch-class-name catch-predicate? mx= mx-macroexpand mx-arities-of sq-normalize sq-normalize-acc ns-loaded? opt-allow-unresolved-ns? str-has-dot? __vs-defMeta accumulator-6 accumulator-7 arity-shape-param-names bind-entry-key cljs-class-key cljs-core-name cljs-mutable-fields cljs-reserved-route cljs-special-form cljs-string-route def-init-fn def-meta-form def-meta-kind def-var-meta-form defmulti-meta-form defn-meta-form meta-form-private? dotted-type-key ed-go effective-body expand-destructure fn-form? java-class-symbol java-core-name java-static-name leg-class macro-head-name meta-tag-quoted mx-defmacro! mx-fold-macroexpand mx-macro-for-head mx-var-fn mx-def-loads-now! mx-call-loaded mx-fold-defn-kind mx-fold-defn-named mx-dl-fold mx-next-n note-unresolved note-value-def! ns-load-form ns-op-form num-core-name num-full-name opt-def-name opt-struct-path recur-refusal rest-map-source rtail recur-arity scope-bind scope-bind-catch scope-bind-param scope-bind-rest scope-bind-self scope-child scope-fn-child scope-loop-child sq-has? template-bindings-new template-bindings-put text-chars-ns? text-core-name text-full-name try-has-clause? try-refusal type-def-find user-def-meta? vs-analyze-all vs-foreign-form vs-foreign-mod vs-let-bind0! vs-stmt-form vs-wit-read-file wit-error-type wit-functions wit-inner-type wit-interfaces wit-layout wit-offset wit-ok-type wit-param-specs wit-parse-type-args wit-parse-type-or-underscore wit-payload wit-result wit-result-spec wit-total-size wit-type-or-bare wit-types wit-why unresolved-served? unresolved-message)

;; Chain-extension declarations (per-form phase 2, gen2 evidence 2026-10-18): names the
;; migration census could not see — it only tracked names with a definition later in the
;; file, and some of these are produced by macro expansion rather than written in the
;; source. Three classes, all "the var exists; its definition is not in this file":
;;   ground (program_runtime.vs) — reader-accum-new / reader-accum-push / rt-loc-link /
;;     rt-loc-macro / rt-slurp are prog: exports; reader-symbol-meta-form /
;;     reader-form-meta-form are u.f1 ground leg rows.
;;   HOST (vs/.unresolved-callees, declared there) — host-map-has / map-set / obj-keys:
;;     retired JS-host primitives the host serves.
;;   defined NOWHERE — make-list reader-symbol core-var? make-vector set-property
;;     make-form-vector loop-budget reader-symbol-meta host-throw-error js-number?
;;     host-js-obj: the landed builder binds their call sites to name-throwing stubs
;;     (TRIP!vs.analyzer/* in its names file) — dead port-era helpers whose arms never
;;     run. Declaring them keeps exactly that behavior under the at-form rule.
(declare ns-libs-form ns-form-lib-names ns-form-use-ops)
(declare reader-accum-new reader-accum-push rt-loc-link rt-loc-macro rt-macro-edge rt-slurp reader-symbol-meta-form reader-form-meta-form host-map-has map-set obj-keys make-list reader-symbol core-var? make-vector set-property make-form-vector loop-budget reader-symbol-meta host-throw-error js-number? host-js-obj)
;; INTEROP-2's foreign-module and WIT helpers, merged onto main after the Branch A migration's census-zero: used before
;; their defns by vs-foreign-* / vs-wit-* (census4 over HEAD 281b20e73: 8 names, 12 sites, every other corpus file
;; fwd=0). The at-form rule refused them — every analyzer.vs window of a chain over 281b20e73 by the committed builder
;; 4fdc2474: `X 2 0 6737 Unable to resolve symbol: vs-foreign-leaf in this context`, rc 75, no record (EM1, 2026-10-19)

(defn vs-analyzer-smoke [form scope ns opts]
  :vs-analyzer-smoke-ok)

;; ══ REGION 1 — leaves & collections ═════════════════════════════
;; symbols, vectors, maps, sets, literals, withLoc / location-metadata
;; propagation.
;;
;; Each .vs body OWNS the dispatch / shape-check / iteration logic;
;; symbol/ns/scope reads, intern and node construction ride `__vs-*`
;; primitives, and child recursion goes through vs-analyze. A body
;; returning nil means "not handled" (→ vs-unported-throw at the
;; dispatcher).

;; ── vs-analyze-symbol ───────────────────────────────────────────
;; js/ interop, .method / .-prop markers, qualified ns/name (resolved
;; before the local check; a name in a foreign module's namespace is that
;; module's binding, vs-foreign-ref), then bare resolution (local → referred →
;; core → current-ns def). A bare name nothing so far binds — not a local, a
;; refer, a core name, a def of its namespace SO FAR or a declare (a declare
;; interns into the namespace's defs, so the def check covers it; a language
;; namespace's does nothing else, vs-declare-lang) — is a
;; compile error AT THE FORM (Branch A, per-form compilation 2026-10-18:
;; Clojure's rule, and the kernel compiler's form-by-form interning),
;; unless the link, the run time or the emitter serves it
;; (unresolved-served?, below).
(defn v-array-name? [nm]
  ;; the v/*-array slab-backed array names (CC-MISC-05..08)
  (or (= nm "int-array") (= nm "long-array")
      (= nm "float-array") (= nm "double-array")))

(defn dots-only? [nm]
  (loop [i 0]
    (if (>= i (string-length nm))
      true
      (if (= (.charCodeAt nm i) 46) (recur (inc i)) false))))

;; `subs` IN CALL POSITION (the vanilla speed unit, SB1/SB8): the head of a 2- or 3-operand call that resolves to
;; vs.core/char-subs — A1's chars route, text-core-name for a bare `subs`, text-full-name for a qualified or referred
;; one — names the kernel row char-subs's own body calls at that count, vs.core/rt-text-subs2 / rt-text-subs3 (core.vs
;; prog--vs-core--char-subs--2 / --3 are exactly those calls): the same row and the same exceptions, without the
;; forwarder's frame — the fn-body scope it opens, which keeps the fresh string into the caller's scope as it returns
;; (jit_wasm.vs THE SCOPE PER FORM). MEASURED 2026-11-09 11:46-11:47 PM ET on pair ef1da003 (the speed lane's parse
;; reader, scratch speed/parse/e2e/h.vs: vanilla_1brc's fold as F5 lowers it, 500k rows, plain wasmtime, reps 4-6
;; interleaved, every output hash f43829e4791bc3f2): fold-ms 6,261 / 5,892 / 6,442 through the forwarder, 4,834 / 4,894
;; / 4,849 calling the rows — a median of -2.82 us a row, min to min -2.12. Only where nothing else can differ: a user
;; namespace (text-chars-ns?, not the CLJS dialect — the language's own namespaces keep char-subs, repl/vocab.vs's calls
;; of it by name too, so the route never fires in the corpus); no with-redefs of `subs` marked in it (mark-redef-vars!,
;; f1-premark-redefs!), so a redef keeps reaching whatever the call reads — MEASURED on pair 756da5f9 before the route,
;; (with-redefs [subs (fn [& a] :redefd)] (subs "abc" 1)) answers "bc" (Clojure's answer is :redefd; the pin is
;; subs_call_route_test.vs); 2 or 3 operands — any other count keeps char-subs and its arity error, and a value-position
;; subs keeps char-subs at both arities. A local, a refer of another fn or a def of this ns named subs never resolves to
;; char-subs, so keeps its own. vs-analyze-call sets call-head-argc just before it analyzes the symbol head of a 2- or
;; 3-operand call; vs-analyze-symbol takes it as it starts, so every nested analysis reads -1 (an atom, as rtail is: the
;; analyzer runs single-threaded at compile time). The REPL's evaluator calls the two rows through its vocabulary
;; (repl/gen-vocab.py ANALYZER_EMITTED, src/vs/repl/vocab.vs).
(def call-head-argc (atom -1))
(defn subs-call-name [ns full argc]
  (if (and (or (= argc 2) (= argc 3)) (= full "vs.core/char-subs") (not (nil? ns))
           (text-chars-ns? ns) (not (cljs-lowering? ns)) (not (vs.analyzer-scope/nsc-defs-has? ns "--vs-redef/subs")))
    (if (= argc 2) "vs.core/rt-text-subs2" "vs.core/rt-text-subs3")
    full))

(defn vs-analyze-symbol [sym scope ns opts]
  (let [nm  (reader-symbol-name sym)
        sNs (reader-symbol-ns sym)
        argc @call-head-argc                                    ;; 2 or 3: this symbol heads such a call (subs-call-name)
        _ac (if (= argc -1) nil (reset! call-head-argc -1))]    ;; taken here: every nested analysis reads -1
    (cond
      ;; a `js/` name: the CLJS lowering's in a ClojureScript namespace (CLJS INTEROP, end of file); in a user namespace
      ;; one the artifact serves (vs.analyzer-scope/js-arm?, the JS-ARMS roster) or refused here, as Clojure refuses a
      ;; symbol nothing binds — bare or a call head, `(js/Uint8Array. 4)` too (L15 C1, C3; MEASURED before: `js/console`
      ;; compiled to a placeholder fn value, rc 0; `(js/Math.sqrt 4)` tripped RUN-TRIP at run; `(js/Uint8Array. 4)`
      ;; trapped in LEG!host.construct-1); the language's own namespaces keep every spelling (java-lowering?)
      (= sNs "js")
        (cond
          (cljs-lowering? ns) (cljs-js-symbol nm scope ns opts)
          ;; a library's js/ name (JS-ALIASES: js/fetch is vs.fetch/fetch, C25)
          (and (java-lowering? ns) (not (nil? (vs.analyzer-scope/js-alias nm))))
            (make-var-node (__vs-internId (vs.analyzer-scope/js-alias nm)) (vs.analyzer-scope/js-alias nm))
          (and (java-lowering? ns) (not (vs.analyzer-scope/js-arm? nm)))
            (vs-compile-error! (str "Unable to resolve symbol: js/" nm " in this context"))
          :else (make-js-var-node nm))

      ;; a name of dots alone (`..`, the macro; `...`) is a plain symbol, as Clojure's reader and compiler take it —
      ;; MEASURED before (vs-cohost slice 185): stock `(defmacro .. …)` made a method-symbol node of `..`, which the
      ;; REPL's node reader traps on
      (and (not sNs)
           (starts-with nm ".")
           (> (string-length nm) 1)
           (not (dots-only? nm)))
        (if (starts-with nm ".-")
          (make-interop-prop-symbol-node (substring-from nm 2))
          (make-interop-method-symbol-node (substring-from nm 1)))

      (and sNs (cljs-lowering? ns) (cljs-core-ns-sym? ns sNs nm))
        (cljs-core-var-node ns nm)                                    ;; cljs.core/x · core/x: the core's (CLJS INTEROP)
      (and sNs (cljs-lowering? ns) (cljs-js-ns? ns sNs))
        (cljs-js-symbol (str sNs "." nm) scope ns opts)              ;; Math/PI: an implicit js/ (CLJS INTEROP)
      (and sNs (cljs-lowering? ns) (cljs-goog-global? sNs nm))
        (cljs-js-symbol (substring-from nm 7) scope ns opts)          ;; goog/global.XMLHttpRequest: js/XMLHttpRequest

      ;; a CORE DYNAMIC VAR (UP1 A5): the binding in force, else its root (core-dyn-read-form) — unless the namespace
      ;; defines the name itself (the REPL's session settings, vs.repl.eval own-names; a program's own def)
      (and (or (nil? sNs) (= sNs "clojure.core")) (> (core-dyn-kind nm) 0) (nil? (scope-local scope nm))
           (core-dyn-applies? sNs nm ns))
        (vs-analyze (core-dyn-read-form nm (core-dyn-kind nm) ns) scope ns opts)
      ;; a CORE VALUE (UP1 D5): clojure.core's print-method / print-dup multimethods and default-data-readers, one value
      ;; each in a program that vs.core makes on the first read (core-value-fn) — unless the namespace defines the name
      (and (or (nil? sNs) (= sNs "clojure.core")) (not (nil? (core-value-fn nm))) (nil? (scope-local scope nm))
           (core-dyn-applies? sNs nm ns))
        (vs-analyze (make-list (accumulator-1 (vs.reader-host/sym (core-value-fn nm) "vs.core"))) scope ns opts)

      ;; Rec/create of a record of this ns: its map->Rec (Clojure's record class's static create, c5774)
      (and sNs (= nm "create") (vs.analyzer-scope/nsc-defs-has? ns (str sNs "--vs-new")))
        (vs-analyze (reader-symbol (str "map->" sNs)) scope ns opts)
      ;; an alias the namespace has not made (a one-segment name that is no namespace, class or type it knows): Clojure's
      ;; "No such namespace: <a>". Inside a fn body it is refused HERE, at analysis: the body compiles once, with the
      ;; aliases standing as they are when the defn is analyzed — its own require makes none at compile time
      ;; (ns-op-form's top? gate), so the deferred raise planted in the body was one a realized-but-uncalled fn
      ;; never sprang (UP1 compiler/macro lane, c5769 c5772 c5773). At the top level the raise stays deferred to
      ;; where the form runs (the load-time model of ns-op-throw; UP1 finish unit 6, c5768-c5770)
      ;; the v/*-array slab-backed arrays (CC-MISC-05..08): VSv1's builtin-key
      ;; spelling v/int-array is not a real namespace - rewrite to vs.core's
      ;; vs-v-int-array ... at analyze time, then analyze the rewritten form --
      ;; unless the namespace aliases `v` itself: then v/<name> is that
      ;; namespace's var, as Clojure resolves an alias (L09 C15)
      (and (= sNs "v") (v-array-name? nm) (nil? (vs.analyzer-scope/nsc-resolve-alias ns "v")))
        (vs-analyze (vs.reader-host/sym (str "vs-v-" nm) "vs.core") scope ns opts)
      (and sNs (unknown-alias? sNs ns))
        (if (cljs-scope-in-fn? scope)
          (vs-compile-error! (str "No such namespace: " sNs))
          (vs-analyze (ns-op-throw "java.lang.RuntimeException" (str "No such namespace: " sNs)) scope ns opts))
      sNs
        (let [resolvedNs (vs.analyzer-scope/nsc-resolve-alias ns sNs)
              tns (if resolvedNs resolvedNs sNs)
              fm (vs-foreign-mod ns tns)
              ;; a private var of another namespace the unit knows: Clojure refuses the
              ;; reference at compile time (register #36). Only a positive marker in the
              ;; target's own context fires — carried namespaces keep no context here, so
              ;; their names are never refused by this check.
              _pc (if (nil? fm)
                    (let [tctx (if (nil? ns) nil (vs.analyzer-scope/nsc-registered tns))]
                      (if (and tctx (not (= tns (vs.analyzer-scope/nsc-name ns)))
                               (vs.analyzer-scope/nsc-private? tctx nm))
                        (vs-compile-error! (str "var: #'" tns "/" nm " is not public"))
                        nil))
                    nil)]
          (if (nil? fm)
            (let [fullName (cljs-reserved-route ns                       ;; CLJS lowering routes, after A1's text route
                             (cljs-string-route ns                         ;; (A1's char semantics win on conflict —
                               (num-full-name ns                            ;;  UP1 A1 is landed; CLJSJ is new; A2's
                                 (text-full-name ns                         ;;  number classes, num-full-name)
                                   (if resolvedNs
                                     (string-concat-3 resolvedNs "/" nm)
                                     (java-static-name ns sNs nm))))))        ;; C/m of a class C: <fqcn>/m (the Java lowering)
                  hn (subs-call-name ns fullName argc)]                     ;; clojure.core/subs called: its kernel row
              (make-var-node (__vs-internId hn) hn))
            (vs-foreign-ref fm nm)))   ;; a :require-wasm / :require-wit module's binding (THE FOREIGN MODULES)

      (native-cell-local ns scope nm)
        (vs-analyze (native-cell-read nm) scope ns opts)             ;; G3: a native ^:mutable field, read through its cell
      (and (cljs-lowering? ns) (cljs-cell-local scope nm))
        (vs-analyze (cljs-cell-read nm) scope ns opts)               ;; a ^:mutable field, read through its cell
      (and (not sNs) (cljs-lowering? ns) (string-starts-with? nm "goog.") (nil? (scope-local scope nm)))
        (vs-analyze (make-list (accumulator-2 (cljs-sym "global") nm)) scope ns opts)   ;; goog.math.Long: its class

      :else
        (let [localObj (scope-local scope nm)]
          (if localObj
            (make-local-node (vs.analyzer-scope/bind-slot localObj) nm)
            (let [referred (cljs-reserved-route ns (cljs-string-route ns (vs.analyzer-scope/nsc-resolve ns nm)))]
              (if referred
                (let [r (subs-call-name ns (num-full-name ns (text-full-name ns referred)) argc)]   ;; a referred index-of in chars (UP1 A1; CLJS routes already in `referred`); a referred subs called, its kernel row
                  (make-var-node (__vs-internId r) r))
                (let [cv (cljs-core-name ns nm)                  ;; aget clj->js instance? … → vs.cljs (the CLJS lowering)
                      jv (if cv cv (java-core-name ns nm))       ;; class type instance? … → vs.interop (the Java lowering)
                      tv (subs-call-name ns (text-core-name ns nm) argc)   ;; count / subs → in chars (UP1 A1); subs called → its kernel row
                      nv (num-core-name ns nm)]                  ;; float? integer? read-string … → by class (UP1 A2)
                  (if jv
                    (make-var-node (__vs-internId jv) jv)
                    (if tv
                    (make-var-node (__vs-internId tv) tv)
                    (if nv
                    (make-var-node (__vs-internId nv) nv)
                    ;; an excluded core name the namespace has not defined (so far) still reads as the core's (M0, 2026-10-25):
                    ;; register #37 (f572563f21) made :refer-clojure :exclude hide it from every bare reference, and the bare
                    ;; core names this compiler's own expansions write (macros.vs, the analyzer's rewrites) then failed in a
                    ;; namespace that only excludes them — `Unable to resolve symbol: get` (the chat broker, eve_disk_test),
                    ;; `seq` (test_check_test). A name the namespace defines is its own, as #37 and Clojure have it; F1's rule
                    ;; for special names (special-head-replaced?) is the same posture.
                    (if (and (core-var? nm) (not (java-dotted-class? ns nm))
                             (not (vs.analyzer-scope/nsc-core-private? nm))
                             (or (vs.analyzer-scope/nsc-core-referred? ns nm)
                                 (not (vs.analyzer-scope/nsc-defs-has? ns (cljs-spelled ns nm)))))
                      (do ;; an EXCLUDED name read as the core's through this arm is noted: Clojure reads
                          ;; an excluded name as the namespace's own from the start of the load, so if
                          ;; a def of it lands later in this load the use was an error there — ns-add-def
                          ;; refuses it with Clojure's message (UP1 ns-reflection unit: c3712)
                        (if (vs.analyzer-scope/nsc-excluded? ns nm)
                          (vs.analyzer-scope/nsc-add-def! ns (str "--vs-m0use/" nm))
                          nil)
                        (make-var-node (__vs-internId nm) nm))
                      (let [own (cljs-spelled ns nm)
                            qualified (string-concat-3 (vs.analyzer-scope/nsc-name ns) "/" own)]
                        (if (vs.analyzer-scope/nsc-defs-has? ns own)
                          (make-var-node (__vs-internId qualified) qualified)
                          (let [cls (java-class-symbol ns nm)]   ;; a class in value position: its Class value
                            (if cls
                              (class-value-node cls scope ns opts)
                              (if (unresolved-served? ns nm (= (.-allowUnresolved opts) "call-head"))
                                (make-var-node (__vs-internId qualified) qualified)
                                (vs-compile-error! (unresolved-message nm (= (.-allowUnresolved opts) "call-head"))))))))))))))))))))

;; ── unresolved names: refused AT THE FORM (sim-fixes-3 F15, as amended by
;; Branch A, per-form compilation 2026-10-18) ──────────────────────
;; A bare name that is not a local, a refer, a core name, a def of its
;; namespace SO FAR or a declare is a compile error at the form that uses
;; it: `Unable to resolve symbol: <name> in this context` — `X 2 0
;; <pages> …`, rc 75, the same row the F15 ledger printed at the unit's
;; end. That is Clojure's rule and the kernel compiler's: both intern form
;; by form, so a name a LATER def of the unit would bind does not resolve
;; here (vs/term/lineedit.vs called `join` 55 lines before its defn; it
;; carries a declare now, as Clojure asks). F15's history: before it,
;; `(def c A)` compiled (rc 0) and `c` was a fn value BY NAME
;; (program-runtime $var_or_fnval's miss) that trapped when called; F15
;; noted each such name (`__vs-noteUnresolved`) and refused the unbound
;; ones after the unit's last form ($unrchk). Branch A removes the
;; deferral, and with it the F15 exemption for names in a `vs.` namespace:
;; the language's own sources declare their forward references like any
;; other file's (the per-form migration, census-zero). The compile driver
;; still arms $unrarm/$unrchk around a unit (boot.vs analyze_threaded) as
;; a backstop; under this rule the ledger stays empty.
;; SERVED ELSEWHERE — no def, no declare, still a var node, as before:
;;   - a `__vs` primitive (the link's override and ground rows, by tail);
;;   - frame-create · object-assign · js-obj (the link's renamed words);
;;   - *command-line-args* (the run time serves it, in any namespace);
;;   - a class the ns form imports (`(:import Foo)`);
;;   - an emitter intrinsic, in ANY namespace (sim-fixes-3 F21): a callee
;;     tail an arm of jit_wasm.vs lowers in place — the slab-frame family,
;;     the node and IR constructors, the cursor / deftype / source-map reads
;;     — most with no def anywhere. The emitter's own list answers, so the
;;     two cannot drift: vs.jit-wasm/w5-intrinsic-callee?. MEASURED before:
;;     bake A refused five suite files and toolchain/dsl-backend.vs, outside
;;     a `vs.` namespace, at `frame-set-slot-offset` (… rc 75).
;;     ONLY AS A CALL HEAD (defect sweep F27): the arm lowers a call, so there
;;     is no value to take — `(mapv frame-count xs)` compiled and trapped
;;     `unreachable` in invoke/d1 at run time, past every try. vs-analyze-call
;;     marks a bare head (`head?`, its opts' allowUnresolved = "call-head");
;;     unmarked, the error names the reason: `Unable to resolve symbol:
;;     frame-count (a compiler intrinsic: …) in this context`.
;; A QUALIFIED name (`other-ns/x`) never reaches this rule: the qualified
;; arm above serves it or the link names it (post-silent-link: boot.vs
;; lk_dres marks the site, lk_dpatch prints `unresolved callee <ns>/<name>,
;; called in <caller>` on stderr in a PROGRAM link; under
;; VS_UNRESOLVED=strict each row becomes an `X 5 …` refusal, exit 75 —
;; vs-wasm-leg link_err_policy).
(defn unresolved-served? [ns nm head?]
  (or (string-starts-with? nm "__vs")
      (= nm "frame-create") (= nm "object-assign") (= nm "js-obj")
      (= nm "*command-line-args*")
      (not (nil? (vs.analyzer-scope/nsc-import-get ns nm)))
      (and head? (vs.jit-wasm/w5-intrinsic-callee? nm))))

(defn unresolved-message [nm head?]
  (str "Unable to resolve symbol: "
       (if (and (not head?) (vs.jit-wasm/w5-intrinsic-callee? nm))
         (str nm " (a compiler intrinsic: it can only be called, not used as a value — wrap it: #(" nm " %))")
         nm)
       " in this context"))

;; ── a number literal in a USER namespace (UP1 A2 slice 2) ────────
;; Clojure's literal classes: a float token is a java.lang.Double whatever its value, an integer token a Long, one past
;; a long a BigInt. The reader hands a float token as a FLOAT64 box and an integer token past i32 as a LONG box (one
;; past a long as a BIGF) — program-runtime.wat $int_tok — so a user namespace (A1's rule, text-chars-ns?; not the CLJS
;; dialect, whose numbers are JS's) compiles a float as (vs.core/rt-dbl-bits hi lo) and a LONG as
;; (vs.core/rt-lng-bits hi lo) — the value's bits as two int literals, the value of its own class at run time — and a
;; BIGF as its BIGINT literal; every other literal, and every literal of the language's own namespaces, as itself.
;; MEASURED before (main 3c0c9d39): (str 1.0) "1", (float? 1.0) and (integer? 1.0) true, (class 1.0) java.lang.Long,
;; (str 9223372036854775807) "9223372036854776000".
(defn num-literal-node [form ns]
  (let [k (if (and (text-chars-ns? ns) (not (cljs-lowering? ns))) (vs.core/rt-litkind form) 0)]
    (cond
      (= k 0) (make-literal-node form)
      (= k 3) (make-literal-node (vs.core/rt-bigf-bign form))
      :else
      (let [f (if (= k 1) "vs.core/rt-dbl-bits" "vs.core/rt-lng-bits")]
        (make-call-node (make-var-node (__vs-internId f) f)
                        (form-vec (reader-accum-push (reader-accum-push (reader-accum-new)
                                                                        (make-literal-node (vs.core/rt-litbits-hi form)))
                                                     (make-literal-node (vs.core/rt-litbits-lo form)))))))))

;; ── literal path ─────────────────────────────────────────────────
;; The literal cases: number (incl. bigint/Number), string, boolean,
;; regexp, keyword, nil. Returns nil for symbols / collections /
;; anything else, so vs-analyze's dispatch continues with them.
;; Every literal node is built by make-literal-node; structPath/defName
;; are attached afterwards by vs-with-loc.
;;
;; AUTO-RESOLVED KEYWORDS (UP1 finish unit 4): the reader keeps `::name` as the keyword name of namespace ":" and
;; `::alias/name` of ":alias" (reader.vs vs-read-keyword); here, with the unit's namespace in hand, ":" is the namespace's
;; own name and ":alias" its alias's target — Clojure's reader resolves both against *ns* as it reads. An unknown alias
;; is Clojure's "Invalid token: ::alias/name". Resolved where a keyword is a literal, inside a quoted datum, and in a user
;; macro call's form (the macro sees what Clojure's reader gave it).
(defn auto-kw? [k]
  (and (reader-keyword? k) (let [n (vs.reader/keyword-ns k)] (and (not (nil? n)) (string-starts-with? n ":")))))
(defn resolve-auto-kw [k ns]
  (if (auto-kw? k)
    (let [a (substring-from (vs.reader/keyword-ns k) 1)]
      (if (= a "")
        (vs.reader-host/keyword (name k) (if (nil? ns) "user" (vs.analyzer-scope/nsc-name ns)))
        (let [t (vs.analyzer-scope/nsc-resolve-alias ns a)]
          (if (nil? t)
            (vs-compile-error! (str "Invalid token: ::" a "/" (name k)))
            (vs.reader-host/keyword (name k) t)))))
    k))
(defn auto-kw-has? [x]
  (cond
    (auto-kw? x) true
    (or (form-list? x) (form-vector? x) (form-map? x) (form-set? x))
      (let [n (form-count x)] (loop [i 0] (if (< i n) (if (auto-kw-has? (form-nth x i)) true (recur (+ i 1))) false)))
    :else false))
(defn auto-kw-normalize [x ns]
  (cond
    (not (auto-kw-has? x)) x
    (auto-kw? x) (resolve-auto-kw x ns)
    (form-list? x) (make-list (auto-kw-acc x ns))
    (form-vector? x) (make-vector (auto-kw-acc x ns))
    (form-map? x) (reader-map (auto-kw-acc x ns))
    :else (vs.reader-host/makeSet (auto-kw-acc x ns))))
(defn auto-kw-acc [x ns]
  (let [n (form-count x)]
    (loop [i 0 a (reader-accum-new)] (if (< i n) (recur (+ i 1) (reader-accum-push a (auto-kw-normalize (form-nth x i) ns))) a))))
;; ── long string literals (script-defects, defect 1) ──────────────
;; A string literal reaches the emitted program as a STRING_LEAF constant that THE LINK relocates ($lk_leafp,
;; kernel/wasm/boot.vs): a leaf of more than 4,096 bytes is no K-list leaf, so its constant stays a raw compile-heap address and
;; the program reads a non-string there. MEASURED on the committed builder (chain19's landing 31dbaa38, 2026-10-15):
;; `(def s "<n a's>")` answers `(count s)` for n = 2,000 / 4,000 / 4,096; from 4,097 it throws "count not supported on this type:
;; object" (8,000: an out-of-bounds memory fault; one literal past a single leaf, 10,216 bytes (kernel/wasm/string.vs), traps the
;; compile). The bound is the link's invariant, so the compiler keeps to it: a literal of more than (long-str-chunk) bytes analyzes
;; as a balanced tree of vs.core/rt-scat calls over literals of at most (long-str-chunk) bytes — the same bytes at run time
;; (rt-scat joins raw, as `bytes` does; a piece may end inside a multi-byte character, the join restores it), and no leaf past the
;; link's bound ever reaches it. The chunk is 4,000, not 4,096: a piece led by 0x02 / 0x03 / 0x04 gains a 0x03 lead byte in
;; -w1-lit-mark (jit_wasm.vs). A quoted bare string (`'"…"`) and a docstring pass through this arm (vs-quote and the `:doc` forms call
;; vs-analyze-literal) and are covered. Not covered: a string over the bound INSIDE quoted collection data (`'["…"]`: vs-quote encodes the datum
;; whole, make-quote-node) — it still meets the link's bound.
(defn long-str-chunk [] 4000)
;; the node of bytes [a, b) of s: one literal when it fits, else the rt-scat of its two halves, cut at a chunk boundary (the left
;; half takes ceil(pieces / 2) pieces, so each half has at least one piece and the tree's depth is log2 of the piece count)
(defn long-string-node [s a b]
  (let [n (- b a)
        c (long-str-chunk)]
    (if (<= n c)
      (make-literal-node (subs s a b))
      (let [pieces (bit-or (/ (+ n (- c 1)) c) 0)
            m (+ a (* (bit-or (/ (+ pieces 1) 2) 0) c))]
        (make-call-node (make-var-node (__vs-internId "vs.core/rt-scat") "vs.core/rt-scat")
                        (form-vec (reader-accum-push (reader-accum-push (reader-accum-new)
                                                                        (long-string-node s a m))
                                                     (long-string-node s m b))))))))
(defn string-literal-node [form]
  (let [n (count form)]
    (if (> n (long-str-chunk))
      (long-string-node form 0 n)
      (make-literal-node form))))
(defn vs-analyze-literal [form scope ns opts]
  (cond
    (null-form? form)    (make-literal-node nil)
    (__vs-isNumberForm form)  (num-literal-node form ns)
    ;; Symbols are tag-prefixed STRINGS under the vs substrate, so the
    ;; string clause below would mis-claim them. Mirror analyze()'s order
    ;; (isSym at :234 is checked BEFORE the string case at :237): bail to
    ;; nil so the JS isSym arm routes to analyzeSymbol.
    (symbol-form? form)     nil
    (string-form? form)  (string-literal-node form)
    (boolean-form? form) (make-literal-node form)
    (regexp-form? form)  (make-literal-node form)
    ;; every literal kind builds through make-literal-node. The value is the
    ;; literal form itself (a keyword's value IS the keyword form). A literal
    ;; node has no `id` slot (ANODE_LITERAL), and no consumer reads a
    ;; literal node's `.id` — the ir.vs `.id` reads are on var/var-ref.
    ;; structPath/defName aux is attached by vs-with-loc (in vs-analyze).
    (keyword-form? form) (make-literal-node (resolve-auto-kw form ns))
    ;; a CHAR (UP1 A1): the reader's \a is the char value itself (program-runtime.wat 'chlf'), a literal of its own kind
    (vs.core/rt-char? form) (make-literal-node form)
    :else nil))

;; ── vs-analyze-vector / -map / -set ──────────────────────────────
;; Children recurse through vs-analyze (applying the child opts for
;; index i). The .vs owns the index loop and the map's keys/vals split;
;; the children are collected in a reader-accum accumulator and handed
;; to the node ctor through `form-vec` (a slab 'vec ' FORM block).
;; ── VS_TUPLE=force (c-speed U2.2, TUP-1): a vector literal of 1..127 elements in a user namespace is built
;; through vs.core/prog-h-force-tuple, the runtime door that answers a uniform tuple when every element
;; doors into one class (all of the integer category → code 5, all Doubles → code 2) and the vector itself
;; otherwise. The flag keeps the door call's own vector operand bare, as lit-meta-skip keeps a wrapped
;; literal's; a literal carrying meta keeps the meta paths (lit-typed-form / with-meta) — force never
;; preempts them, and the language's own namespaces are untouched (user-def-meta?'s guard, as the meta arms).
(def tuple-force-skip (atom false))
(defn tuple-force? [form ns]
  (and (= (System/getenv "VS_TUPLE") "force")
       (not @tuple-force-skip)
       (user-def-meta? ns)
       (nil? (reader-form-meta-form form))
       (< 0 (form-count form))
       (<= (form-count form) 127)))

(defn vs-analyze-vector [form scope ns opts]
  (if (tuple-force? form ns)
    (do (reset! tuple-force-skip true)
        (let [node (vs-analyze (make-list (accumulator-2 (vs.reader-host/sym "prog-h-force-tuple" "vs.core") form)) scope ns opts)]
          (reset! tuple-force-skip false)
          node))
    (let [n (form-count form)
        items (reader-accum-new)
        t @rtail]
    (reset! rtail false)   ;; a literal's items are no recur tail
    (loop [i 0]
      (if (< i n)
        (do
          (reader-accum-push items (vs-analyze-child (form-nth form i) scope ns opts i))
          (recur (+ i 1)))
        (do (reset! rtail t)
        ;; wrap the children accumulator in `form-vec` (as
        ;; vs-analyze-children does) so the `items` operand reaches
        ;; make-vector-node as a slab FORM_VEC offset (not a handle) — the
        ;; native ANODE_VECTOR ctor arm.
        (make-vector-node (form-vec items))))))))

;; a map or set literal holding two equal keys is refused, as Clojure's reader refuses it (PersistentHashMap /
;; PersistentHashSet createWithCheck: "Duplicate key: <k>") — keys equal as forms (mx=), as the reader's read objects are
;; equal: #{1 1N}, {:a 1 :a 2}, #{'(f 1) '(f 1)}. The refusal is the form's IllegalArgumentException where the form
;; runs — Clojure's load reads and runs a file form by form, so the forms before it have run (the model of
;; ns-op-throw). MEASURED before (UP1 finish unit 4): each compiled, the later key winning (c5472–c5477 c4609)
(defn literal-dup-key [form step]
  (let [n (form-count form)]
    (loop [i step]
      (if (< i n)
        (let [k (form-nth form i)
              hit (loop [j 0] (if (< j i) (if (mx= (form-nth form j) k) true (recur (+ j step))) false))]
          (if hit k (recur (+ i step))))
        nil))))
;; Only in a user namespace outside the CLJS dialect: there a map form holding two equal keys need not be a literal —
;; the reader keeps a symbol's metadata by its text for the whole read, so a hint met twice can come back with its key
;; twice. MEASURED (UP1 finish, the b11 builder's suite): cljs/core_async_test.cljs, green at BASE, WALLED "run: form 335
;; throw … Duplicate key: :tag" — vendored core.async's ^boolean / ^not-native hints, no :tag written in a map.
(defn literal-dup-node [form step scope ns opts]
  (let [d (if (if (cljs-lowering? ns) true (not (user-def-meta? ns))) nil (literal-dup-key form step))]
    (if (nil? d)
      nil
      (vs-analyze (ns-op-throw "java.lang.IllegalArgumentException" (str "Duplicate key: " (vs-form-to-string d))) scope ns opts))))
(defn vs-analyze-map [form scope ns opts]
  (let [dn (literal-dup-node form 2 scope ns opts)]
    (if (nil? dn)
      (let [lf (lu-literal-form form false)]   ;; EM7 C3: built through rt-kvmap-own (lu-literal-form, at the end of this file)
        (if (nil? lf) (vs-analyze-map0 form scope ns opts) (vs-analyze lf scope ns opts)))
      dn)))
(defn vs-analyze-map0 [form scope ns opts]
  (let [n (form-count form)
        kacc (reader-accum-new)
        vacc (reader-accum-new)
        t @rtail]
    (reset! rtail false)   ;; a literal's items are no recur tail
    (loop [i 0]
      (if (< i n)
        (do
          (reader-accum-push kacc (vs-analyze-child (form-nth form i) scope ns opts i))
          (reader-accum-push vacc (vs-analyze-child (form-nth form (+ i 1)) scope ns opts (+ i 1)))
          (recur (+ i 2)))
        ;; wrap BOTH children accumulators in `form-vec` (as
        ;; vs-analyze-vector does) so nodeMap gets two slab FORM_VEC offsets
        ;; (keys, vals) → the native ANODE_MAP arm.
        (do (reset! rtail t) (make-map-node (form-vec kacc) (form-vec vacc)))))))

(defn vs-analyze-set [form scope ns opts]
  (let [dn (literal-dup-node form 1 scope ns opts)]
    (if (nil? dn)
      (let [lf (lu-literal-form form true)]   ;; EM7 C3: built through rt-setof-own
        (if (nil? lf) (vs-analyze-set0 form scope ns opts) (vs-analyze lf scope ns opts)))
      dn)))
(defn vs-analyze-set0 [form scope ns opts]
  (let [n (form-count form)
        items (reader-accum-new)
        t @rtail]
    (reset! rtail false)   ;; a literal's items are no recur tail
    (loop [i 0]
      (if (< i n)
        (do
          (reader-accum-push items (vs-analyze-child (form-nth form i) scope ns opts i))
          (recur (+ i 1)))
        ;; see vs-analyze-vector — wrap items in `form-vec` so the
        ;; make-set-node operand is a slab FORM_VEC (native ANODE_SET arm).
        (do (reset! rtail t) (make-set-node (form-vec items)))))))

;; ── vs-with-loc — location / structPath / defName propagation ────
;; Gives the node the form's source-location record (when a loc is given:
;; vs.analyzer/rt-loc-link, program-runtime THE SOURCE-LOCATION TABLE —
;; ir.vs's vs-record-ir-pos hands it on to the node's IR) and sets
;; node.structPath and node.defName (when opts carry them) via the
;; set-property primitive, then returns the node. A nil node is returned as nil.
;;
(defn vs-with-loc [node loc opts]
  (when (and node loc)
    (rt-loc-link node loc))
  (when (and node opts)
    (let [sp (opt-struct-path opts)]
      (when sp (set-property node "structPath" sp)))
    (let [dn (opt-def-name opts)]
      (when dn (set-property node "defName" dn))))
  node)

;; ══ REGION 2 — control & sequencing ═════════════════════════════
;; if / do / let / let* / letfn / loop / loop* / recur, plus the regular
;; function-call path (vs-analyze-call).
;;
;; Each .vs body owns the dispatch, the shape checks, the binding/body
;; recursion structure, and the slot/scope sequencing. The leaves —
;; reading the reader form, scope/slot mutation, and {op …} node
;; construction — ride `__vs-*` primitives. A primitive symbol
;; `example` resolves through the $ns proxy to `$['__vs_foo']` (munge
;; fallback), exactly as ir.vs's do.
;;
;; NIL RETURNS: a structurally-invalid let / loop / letfn returns nil,
;; which vs-dispatch-special turns into vs-unported-throw. let / let*
;; carry destructuring bindings (expand-destructure); loop requires
;; symbol bindings (simple-bindings) and returns nil otherwise.
;;
;; ROUTING: if/do/let/let*/loop/loop*/letfn/recur route from
;; vs-dispatch-special by form name; the call path is reached from
;; vs-analyze-list-tail.

;; ---- shared helpers (harvested, never dispatched) ------------------

;; ---- the statement swap! (campaign remainder, Phase 2) -------------
;; A `swap!` whose value nothing takes — a non-final form of a `do`, of a let / loop / letfn body or of a fn body,
;; and, in such a position, the tail of a `do` / `let` / `let*` / `loop` / `loop*`, both branches of an `if` and the
;; expansion of a `when` / `when-not` — is analyzed as
;;   (vs.core/prog-h-state-swap-stmt<N> (vs.core/rt-win-open) (vs.core/rt-win-q1) (vs.core/rt-win-q2) a f …)
;; core.vs family STATE's statement entry. Its first three operands open the swap's WRITE WINDOW before the swap's
;; own operands are evaluated (program-runtime.wat), so the entry tells a big string the swap made from one the
;; program holds; and as nothing takes the swap's value, the version it writes need not be the atom's escape mark
;; (retire.vs, THE SWAP PROTOCOL'S OWN TRAFFIC). 2-4 operands, the statement entries' arities (a `swap!` of more is
;; its value row, prog--swap!--5..8, which marks); `swap!` the core fn — not a local, a refer or a def of the
;; namespace. vs-stmt-form answers nil for a form with nothing to rewrite, and vs-stmt analyzes that form as it came
;; (its source location kept) — no identity test: `identical?` is a core-band member the compiler's own code cannot
;; reach (macros.vs, -strict-eq).
(defn stmt-swap-head? [head scope ns]
  (if (reader-symbol? head)
    (if (= (reader-symbol-name head) "swap!")
      (let [sNs (reader-symbol-ns head)]
        (if sNs
          (if (= sNs "clojure.core") true (if (= sNs "vs.core") true (= sNs "cljs.core")))
          (if (local-head? "swap!" scope)
            false
            (if (vs.analyzer-scope/nsc-resolve ns "swap!") false (core-var? "swap!")))))
      false)
    false))

;; the qualified symbols through vs.reader-host/sym, the reader's two-operand ctor (macros.vs -sym): in this namespace
;; `reader-symbol` is grounded at one operand only (ground.json, u.f1 sym1)
(defn stmt-swap-form [form]
  (let [n (form-count form)
        acc (accumulator-4 (vs.reader-host/sym (if (= n 3) "prog-h-state-swap-stmt2"
                                                 (if (= n 4) "prog-h-state-swap-stmt3" "prog-h-state-swap-stmt4"))
                                               "vs.core")
                           (make-list (accumulator-1 (vs.reader-host/sym "rt-win-open" "vs.core")))
                           (make-list (accumulator-1 (vs.reader-host/sym "rt-win-q1" "vs.core")))
                           (make-list (accumulator-1 (vs.reader-host/sym "rt-win-q2" "vs.core"))))]
    (loop [i 1]
      (if (< i n)
        (do (reader-accum-push acc (form-nth form i))
            (recur (+ i 1)))
        (make-list acc)))))

;; a let / loop binding vector that binds no `swap!`: every target a plain symbol, none of that name (a destructuring
;; target is not read through: its tail is left alone)
(defn stmt-binds-ok? [bv]
  (if (form-vector? bv)
    (let [n (form-count bv)]
      (loop [i 0]
        (if (< i n)
          (let [t (form-nth bv i)]
            (if (if (reader-symbol? t) (not (= (reader-symbol-name t) "swap!")) false)
              (recur (+ i 2))
              false))
          true)))
    false))

;; the list form with its elements from `lo` on passed through vs-stmt-form; nil when none changed
(defn stmt-rebuild [form lo scope ns]
  (let [n (form-count form)
        acc (reader-accum-new)]
    (loop [j 0 changed false]
      (if (< j n)
        (let [f (form-nth form j)
              g (if (< j lo) nil (vs-stmt-form f scope ns))]
          (reader-accum-push acc (if (nil? g) f g))
          (recur (+ j 1) (if (nil? g) changed true)))
        (if changed (make-list acc) nil)))))

;; a `when` / `when-not` the analyzer would expand as the built-in macro (the vs-analyze-macro-call order: no user
;; macro of the name, no local of it)
(defn stmt-macro-ok? [uname scope ns form]
  (if (ns-macro-get ns uname)
    false
    (if (ns-refer-macro ns uname)
      false
      (if (local-head? uname scope)
        false
        (vs.macros/builtin-macro-form? (lookup-macro uname) form)))))

;; a statement form with its swap!s rewritten, or nil when it has nothing to rewrite
(defn vs-stmt-form [form scope ns]
  (if (if (form-list? form) (> (form-count form) 0) false)
    (let [head (form-nth form 0)
          n (form-count form)
          uname (if (reader-symbol? head) (if (reader-symbol-ns head) nil (reader-symbol-name head)) nil)]
      (cond
        (if (> n 2) (if (< n 6) (stmt-swap-head? head scope ns) false) false)
          (stmt-swap-form form)
        (nil? uname)
          nil
        (= uname "do")
          (stmt-rebuild form 1 scope ns)
        (= uname "if")
          (stmt-rebuild form 2 scope ns)
        (or (= uname "let*") (= uname "loop*"))
          (if (stmt-binds-ok? (form-nth form 1)) (stmt-rebuild form 2 scope ns) nil)
        (or (= uname "let") (= uname "loop"))
          (if (local-head? uname scope)
            nil
            (if (stmt-binds-ok? (form-nth form 1)) (stmt-rebuild form 2 scope ns) nil))
        (or (= uname "when") (= uname "when-not"))
          (if (stmt-macro-ok? uname scope ns form)
            (vs-stmt-form (apply-macro uname form) scope ns)
            nil)
        :else
          nil))
    nil))

;; a statement as the analyzer takes it: the form vs-stmt-form rewrites it to, or the form itself
(defn vs-stmt [form scope ns]
  (let [g (vs-stmt-form form scope ns)]
    (if (nil? g) form g)))

;; vs-analyze-stmts — vs-analyze-children over a BODY (a `do`; a let / loop / letfn body): every child but the last is
;; a statement, so it goes through vs-stmt first
(defn vs-analyze-stmts [coll scope ns opts startidx usechildopts]
  (let [n (polymorphic-count coll)
        acc (reader-accum-new)
        t @rtail]
    (loop [i startidx]
      (if (< i n)
        (let [co (if usechildopts (vs-child-opts opts i) opts)
              f (polymorphic-nth coll i)
              _ (reset! rtail (if (< i (- n 1)) false t))   ;; a statement is no recur tail; the last form is the do's
              child (vs-analyze (if (< i (- n 1)) (lu-stmt-form (vs-stmt f scope ns) ns scope) f) scope ns co)]   ;; EM7 C2
          (reader-accum-push acc child)
          (recur (+ i 1)))
        (do (reset! rtail t) (form-vec acc))))))

;; vs-body — analyze a let/loop/letfn body or a letfn fn body spanning
;; coll[startidx:]. One form analyzes bare; many wrap in {op:'do'}.
;; let/loop pass usechildopts=true (structPath extends by child index);
;; letfn + fn bodies pass opts through unchanged (usechildopts=false).
;; Re-entry calls target the vs-* SIBLINGS (vs-analyze /
;; vs-analyze-children / vs-analyze-child), not the `__vs-*` analyze
;; primitives, so when this member co-resides in the hot-path wic
;; cluster the recursion lowers to an intra-module `call <funcidx>` and
;; the analyze primitives drop out of the cluster's host-call set. In
;; the JS runtime the vs-* siblings resolve through $ns to the same
;; compiled .vs fns, so behaviour is the same either way.
;;
(defn vs-body [coll scope nsc opts startidx usechildopts]
  (let [n (- (polymorphic-count coll) startidx)]
    (if (= n 1)
      (vs-analyze (polymorphic-nth coll startidx) scope nsc
                  (if usechildopts (vs-child-opts opts startidx) opts))
      ;; an empty body is nil, as Clojure's (UP1 finish unit 10). MEASURED before (570ba338): ((fn [])) answered 0 (c0927)
      (if (< n 1)
        (make-literal-node nil)
        (make-do-node (vs-analyze-stmts coll scope nsc opts startidx usechildopts))))))

;; vs-let-bind! — analyze each (target init) pair, then bind, pushing
;; {slot name init} onto acc. Init is analyzed BEFORE the binding is added,
;; so (let [x x] …) sees the outer x. Init opts are always
;; childOpts(opts,1) (the bindings vector lives at form[1]). btype tags
;; the scope entry ("let"/"loop").
;;
;; DESTRUCTURING: a SYMBOL target binds directly. A NON-symbol target
;; (vector/map) is expanded via expand-destructure into flat (sym expr)
;; pairs — each expr re-analyzed, each sym bound in order. The init at
;; loop top is analyzed UNCONDITIONALLY (and discarded in the destructure
;; arm), so the gensym counter advances the same way on every path. Only
;; vs-let reaches the destructure arm: vs-loop pre-filters to
;; simple-bindings, so a non-symbol loop binding returns nil
;; (→ vs-unported-throw).
(defn vs-let-bind! [bindings scope nsc opts acc btype]
  (let [t @rtail
        _ (reset! rtail false)   ;; a let's or loop's inits are no recur tail
        r (vs-let-bind0! bindings scope nsc opts acc btype)]
    (reset! rtail t)
    r))
(defn vs-let-bind0! [bindings scope nsc opts acc btype]
  (let [blen (polymorphic-count bindings)]
    (loop [i 0]
      (if (< i blen)
        (let [target (polymorphic-nth bindings i)
              ;; re-enter via the vs-analyze SIBLING (not an analyze
              ;; primitive) so the init node's offset stays on the wasm
              ;; stack — preserving its vs-with-loc structPath/defName aux. A
              ;; primitive call would cross tv/fv and drop the decoration.
              ;; Analyzed for BOTH arms; the symbol arm keeps it, the
              ;; destructure arm re-analyzes the expanded pairs (whose first
              ;; expr IS this init form).
              init (vs-analyze (polymorphic-nth bindings (+ i 1)) scope nsc (vs-child-opts opts 1))]
          (if (reader-symbol? target)
            ;; simple binding (analyzeLet:2400-2403)
            (let [bname (reader-symbol-name target)
                  slot (scope-bind scope bname btype)]
              ;; the binding record goes onto the reader-accum accumulator;
              ;; make-binding-node returns an ANODE_BINDING offset when AST
              ;; nodes are slab blocks, so acc collects all-offset and the
              ;; mkFormVec at the mkLet/mkLoop call site builds a slab FORM_VEC
              ;; the parent's 'bindings' slot stores raw.
              (reader-accum-push acc (make-binding-node slot bname init)))
            ;; destructuring binding: expand to flat (sym expr) pairs;
            ;; re-analyze each expr, bind each sym in order. expand-destructure
            ;; is the SAME path fn-param destructuring rides (vs-fn-arity), so
            ;; gensym temps (vec__/map__) match.
            ;; `pairs` is an ACCUMULATOR handle (the ed-family's records are
            ;; positional slab records), so the length read must RESOLVE —
            ;; `polymorphic-count` is `.length` with no resolve and answers undefined
            ;; on a handle. `js-length` is the same body plus the accumulator
            ;; resolve; `js-nth` below resolves too.
            (let [pairs (expand-destructure target (polymorphic-nth bindings (+ i 1)))
                  plen  (js-length pairs)]
              (loop [j 0]
                (when (< j plen)
                  (let [pair  (js-nth pairs j)
                        dinit (vs-analyze (js-nth pair 1) scope nsc (vs-child-opts opts 1))
                        dname (reader-symbol-name (js-nth pair 0))
                        dslot (scope-bind scope dname btype)]
                    (reader-accum-push acc (make-binding-node dslot dname dinit))
                    (recur (+ j 1)))))))
          (recur (+ i 2)))
        nil))))

;; vs-fn-params! — bind a letfn fn's parameter vector. Only symbols are
;; bound; non-symbols (incl. &) are skipped silently — analyzeLetfn's
;; quirk, faithfully preserved. Pushes {slot name} (no :init) onto acc.
(defn vs-fn-params! [scope paramvec acc]
  (let [plen (polymorphic-count paramvec)]
    (loop [j 0]
      (if (< j plen)
        (let [p (polymorphic-nth paramvec j)]
          (when (reader-symbol? p)
            (let [pname (reader-symbol-name p)
                  slot (scope-bind scope pname "param")]
              ;; the param record goes onto the reader-accum accumulator;
              ;; make-slot-name-node returns an ANODE_BINDING offset when AST
              ;; nodes are slab blocks, so acc collects all-offset and the
              ;; mkFormVec at the mkFnNode call site builds a slab FORM_VEC.
              ;;
              (reader-accum-push acc (make-slot-name-node slot pname))))
          (recur (+ j 1)))
        nil))))

;; ---- if / do -------------------------------------------------------

;; vs-if — the multi-FIXED-child ANODE ctor (make-if-node test/then/else).
;; Re-entry MUST target the vs-* SIBLING (vs-analyze), NOT an analyze
;; primitive — the rule vs-body follows too. When this member co-resides
;; in the hot-path wic cluster, a sibling call lowers to intra-module
;; `call <funcidx>` and its result is a RAW ANODE offset on the wasm stack
;; (w6-mt-host); w5-emit-anode-ctor's make-if-node arm then stores each arm's
;; offset straight into the test/then/else child slot via ac3 (no tv/fv,
;; no negative-handle box). Through a primitive the result would cross
;; `tv`, boxing the node into a NEGATIVE uni-handle that fromAnode reads
;; out of bounds (`0x41494620`/'AIF ' throw). A missing else builds a nil
;; literal via make-literal-node (leaf ANODE, no recursion).
;; an if of fewer than two or more than three operands is refused as Clojure's compiler refuses it, raised where the
;; form runs (the load-time model of ns-op-throw; UP1 finish unit 10). MEASURED before (570ba338): (if true) answered
;; nil, (if true 1 2 3) 1 (c0975–c0977)
(defn vs-if [form scope nsc opts]
  (let [n (polymorphic-count form)]
    (if (< n 3)
      (vs-analyze (ns-op-throw "java.lang.RuntimeException" "Too few arguments to if") scope nsc opts)
      (if (> n 4)
        (vs-analyze (ns-op-throw "java.lang.RuntimeException" "Too many arguments to if") scope nsc opts)
        (make-if-node (let [t @rtail
                            _ (reset! rtail false)   ;; an if's test is no recur tail
                            tn (vs-analyze (polymorphic-nth form 1) scope nsc (vs-child-opts opts 1))]
                        (reset! rtail t)
                        tn)
                   (vs-analyze (polymorphic-nth form 2) scope nsc (vs-child-opts opts 2))
                   (if (> n 3)
                     (vs-analyze (polymorphic-nth form 3) scope nsc (vs-child-opts opts 3))
                     (make-literal-node nil)))))))

(defn vs-do [form scope nsc opts]
  (if (< (polymorphic-count form) 2)
    (make-literal-node nil)   ;; (do) is nil (UP1 finish unit 10)
    (make-do-node (vs-analyze-stmts form scope nsc opts 1 true))))

;; ---- let / let* ----------------------------------------------------

;; The let guard is "vector of EVEN length", so DESTRUCTURING bindings
;; are carried too (vs-let-bind! expands them). A non-vector /
;; odd-length binding vector returns nil → vs-unported-throw.
;; (bit-and len 1) == 0 is the even test; bit-and is a native arm — see
;; ir.vs.
(defn vs-let [form scope nsc opts]
  (if (and (cljs-lowering? nsc) (cljs-let-defs? form nsc))
    (vs-analyze (cljs-let-defs-form form nsc) scope nsc opts)        ;; CLJS INTEROP: a def inside the let
    (vs-let-core form scope nsc opts)))
(defn vs-let-core [form scope nsc opts]
  (let [bindings (polymorphic-nth form 1)
        lf (if (and (form-vector? bindings) (= 0 (bit-and (polymorphic-count bindings) 1))) (lu-let-form form nsc scope) nil)]
    (if (not (nil? lf))
      (vs-let-core lf scope nsc opts)   ;; L21 / EM7 A1: the last-use drops (lu-let-form, at the end of this file)
    (if (and (form-vector? bindings) (= 0 (bit-and (polymorphic-count bindings) 1)))
      (let [letscope (scope-child scope)
            acc (reader-accum-new)]
        (vs-let-bind! bindings letscope nsc opts acc "let")
        ;; wrap the binding accumulator in mkFormVec (as vs-analyze-vector
        ;; wraps items) so mkLet's 'bindings' slot gets a slab FORM_VEC offset
        ;; raw. When the children are binding OBJECTS (AST nodes not slab
        ;; blocks), mkFormVec hands back the plain array; see form-vec.
        (make-let-node (make-form-vector acc) (vs-body form letscope nsc opts 2 true)))
      nil))))

;; let* and fn* are Clojure's primitives: a binding or a param that is no symbol is refused (destructuring is let's and
;; fn's), raised where the form runs (UP1 finish unit 10). MEASURED before (570ba338): (let* [[a b] [1 2]] a) and
;; ((fn* [[a b]] a) [1 2]) destructured (c0811–c0813)
(defn let*-bad-binding [b]
  (if (form-vector? b)
    (loop [i 0] (if (< i (form-count b)) (let [x (form-nth b i)] (if (reader-symbol? x) (recur (+ i 2)) x)) nil))
    nil))
(defn vs-let* [form scope nsc opts]
  (let [bad (let*-bad-binding (polymorphic-nth form 1))]
    (if (nil? bad)
      (vs-let form scope nsc opts)
      (vs-analyze (ns-op-throw "java.lang.IllegalArgumentException"
                               (str "Bad binding form, expected symbol, got: " (vs-form-to-string bad)))
                  scope nsc opts))))

;; ---- loop / loop* --------------------------------------------------

(defn vs-loop [form scope nsc opts]
  (let [bindings (polymorphic-nth form 1)]
    (cond
      (simple-bindings bindings)
      (let [loopscope (scope-loop-child scope)
            acc (reader-accum-new)]
        (vs-let-bind! bindings loopscope nsc opts acc "loop")
        ;; same mkFormVec wrap as vs-let (mkLoop 'bindings' slot); see
        ;; form-vec for the binding-OBJECT case.
        (make-loop-node (make-form-vector acc)
                        (let [t @rtail
                              ra @recur-arity
                              _ (reset! rtail true)   ;; a loop's body is its recur's tail
                              _ra (reset! recur-arity (accumulator-count acc))
                              lf (lu-loop-form form nsc loopscope)   ;; L21 A2: the recur supersession
                              b (vs-body (if (nil? lf) form lf) loopscope nsc opts 2 true)]
                          (reset! rtail t)
                          (reset! recur-arity ra)
                          b)
                        (loop-budget form)))
      (and (form-vector? bindings) (= 0 (bit-and (polymorphic-count bindings) 1))
           (reader-symbol? (form-nth form 0)) (= (reader-symbol-name (form-nth form 0)) "loop"))
        (vs-analyze (loop-destructure-form form) scope nsc opts)     ;; `loop` destructures; `loop*` does not (UP1 D4)
      :else nil)))

;; (loop [[a b] xs n 0] body…) as Clojure's `loop` expands a destructuring loop: each non-symbol target gets a temp,
;; bound to its init then destructured (`let`, so a later init sees the earlier targets); the loop runs over the temps,
;; and its body destructures them afresh each pass, so a `recur` hands the targets' new values to the temps (UP1 D4).
;; MEASURED before (builder f87257fc): `vs-analyze: unported form loop`.
(defn loop-destructure-form [form]
  (let [bv (form-nth form 1)
        n (form-count bv)
        k (mx-next-n)]
    (loop [i 0 outer (reader-accum-new) lb (reader-accum-new) inner (reader-accum-new)]
      (if (< i n)
        (let [b (form-nth bv i)
              v (form-nth bv (+ i 1))
              g (if (reader-symbol? b) b (vs.reader-host/sym (str "loop__" k "_" i) nil))
              o (reader-accum-push (reader-accum-push outer g) v)]
          (recur (+ i 2)
                 (if (reader-symbol? b) o (reader-accum-push (reader-accum-push o b) g))
                 (reader-accum-push (reader-accum-push lb g) g)
                 (reader-accum-push (reader-accum-push inner b) g)))
        (make-list (accumulator-3 (vs.reader-host/sym "let" nil) (make-vector outer)
          (make-list (accumulator-3 (vs.reader-host/sym "loop*" nil) (make-vector lb)
            (make-list (mx-acc-onto (accumulator-2 (vs.reader-host/sym "let" nil) (make-vector inner)) form 2 (form-count form)))))))))))

(defn vs-loop* [form scope nsc opts]
  (vs-loop form scope nsc opts))

;; ---- letfn ---------------------------------------------------------
;; Two passes: bind every fn name first (mutual recursion in scope),
;; then analyze each fn body in a fnChild scope sharing fnstart so the
;; fns' params collide with neither the letfn binding slots nor each
;; other. bindings[i].init is filled in pass 2. Malformed specs return
;; nil (→ vs-unported-throw).
(defn vs-letfn [form scope nsc opts]
  (if (and (cljs-lowering? nsc) (letfn-specs-valid (polymorphic-nth form 1)))
    (vs-analyze (cljs-letfn-form form) scope nsc opts)                ;; CLJS INTEROP: let-bound fns
    (vs-letfn-core form scope nsc opts)))
;; does any of `fnscopes` (the letfn fns' scopes) close over a local that is not one of the letfn's own bindings — the
;; slots [lo, hi) — i.e. a local of the enclosing fn, let, loop or method (a capture through a nested fn counts: each
;; fn boundary on the way records it, analyzer_scope.vs sc-lookup)
(defn letfn-captures-outer? [fnscopes lo hi]
  (let [k (form-count fnscopes)]
    (loop [j 0]
      (if (< j k)
        (let [fs (form-nth fnscopes j)
              n (vs.analyzer-scope/sc-closed-over-count fs)
              out (loop [i 0]
                    (if (< i n)
                      (let [s (vs.analyzer-scope/sc-closed-over-at fs i)]
                        (if (and (>= s lo) (< s hi)) (recur (+ i 1)) true))
                      false))]
          (if out true (recur (+ j 1))))
        false))))
;; A letfn whose fns read only their own params and each other is the IRLetfn below, which stage 4 hoists to program
;; defs (program_runtime.vs LETFN HOISTING). One whose fns read a local of the enclosing scope cannot leave its frame:
;; it is analyzed as the let-bound fns the CLJS dialect already lowers every letfn to (cljs-letfn-form: one binding a
;; self-named fn, several a cell per binding), whose closures capture what they read. MEASURED before (JIT-12,
;; test-xfail/jit-backend/letfn_outer_capture_test.vs): such a letfn was hoisted out of its frame — an invalid module
;; (`type mismatch: expected i32, found f64`) or the wrong local's value (`(let [b [a a]] (letfn [(w [i] b)] (w 0)))`
;; answered 0).
(defn vs-letfn-core [form scope nsc opts]
  (let [node (vs-letfn-hoistable form scope nsc opts)]
    (if (= false node)   ;; false: a fn reads an enclosing local (nil stays the malformed-specs answer)
      (vs-analyze (cljs-letfn-form form) scope nsc opts)
      node)))
(defn vs-letfn-hoistable [form scope nsc opts]
  (let [specs (polymorphic-nth form 1)]
    (if (letfn-specs-valid specs)
      (let [letfnscope (scope-child scope)
            lo (vs.analyzer-scope/sc-next-slot letfnscope)
            ;; the slot-name records go onto an accumulator; as ANODE_BINDING
            ;; offsets, mkFormVec builds a slab FORM_VEC the mkLetfn arm pushes
            ;; RAW.
            bindings (reader-accum-new)
            nspecs (polymorphic-count specs)]
        (loop [i 0]
          (if (< i nspecs)
            (let [spec (polymorphic-nth specs i)
                  nm (reader-symbol-name (polymorphic-nth spec 0))
                  slot (scope-bind letfnscope nm "letfn")]
              (reader-accum-push bindings (make-slot-name-node slot nm))
              (recur (+ i 1)))
            nil))
        (let [fnstart (vs.analyzer-scope/sc-next-slot letfnscope)
              fnscopes (loop [i 0 acc (reader-accum-new)]
                         (if (< i nspecs) (recur (+ i 1) (reader-accum-push acc (scope-fn-child letfnscope fnstart))) acc))]
          (loop [i 0]
            (if (< i nspecs)
              (let [spec (polymorphic-nth specs i)
                    paramvec (polymorphic-nth spec 1)
                    fnscope (form-nth fnscopes i)
                    ;; the params accumulator (vs-fn-params!) is
                    ;; mkFormVec-wrapped so the mkFnNode arm pushes params RAW.
                    params (reader-accum-new)]
                (vs-fn-params! fnscope paramvec params)
                ;; setInit is offset-aware (in-place anodeBindingSetInit): (nth bindings i) is an
                ;; ANODE_BINDING offset, the mkFnNode result an ANODE_FN offset — the init
                ;; slot is back-filled in place; for a binding record it sets b.init.
                ;; js-nth, NOT polymorphic-nth: `bindings` can be a vec-accum
                ;; HANDLE, and `polymorphic-nth` can resolve to core nth, which is not
                ;; accum-aware → null b → setInit throws. `js-nth` resolves
                ;; the handle; the emitted folded arm (jit_wasm.vs nth/jsNth) is
                ;; IDENTICAL for both names, and on a plain JS array jsNth ≡ nth
                ;; (arr[i]).
                (set-init (js-nth bindings i)
                              ;; see form-vec for the binding/param-OBJECT case.
                              (make-fn-node (make-form-vector params)
                                             (vs-body spec fnscope nsc opts 2 false)))
                (recur (+ i 1)))
              nil))
          ;; wrap the bindings accumulator in mkFormVec (as vs-let wraps its
          ;; binding acc) so mkLetfn's 'bindings' slot gets a slab FORM_VEC offset raw.
          ;; See form-vec for the binding-OBJECT case.
          (if (letfn-captures-outer? fnscopes lo fnstart)
            false
            (make-letfn-node (make-form-vector bindings) (vs-body form letfnscope nsc opts 2 false)))))
      nil)))

;; ---- recur ---------------------------------------------------------
;; Recur-target bookkeeping rides one primitive whole: recur-validate
;; walks the scope chain for a loop/fn ancestor and throws when none is
;; found.
(defn vs-recur [form scope nsc opts]
  (let [m (recur-refusal scope)
        m2 (if (nil? m) (if @rtail nil "Can only recur from tail position") m)
        ;; a recur's operand count is its target's (register #41): Clojure refuses a mismatch
        ;; at compile time; unrefused, too many operands trapped the compiler outright and
        ;; too few silently rebound stale slots
        _ac (if (and (nil? m2) (not (nil? @recur-arity)) (not (= (- (form-count form) 1) @recur-arity)))
              (vs-compile-error! (str "Mismatched argument count to recur, expected: " @recur-arity
                                      " args, got: " (- (form-count form) 1)))
              nil)]
    (if (nil? m2)
      (let [t @rtail
            _ (reset! rtail false)   ;; a recur's operands are no recur tail
            node (make-recur-node (vs-analyze-children form scope nsc opts 1 true))]
        (reset! rtail t)
        node)
      ;; refused as Clojure's compiler refuses it, raised where the recur runs (UP1 finish unit 10). MEASURED before
      ;; (570ba338): (loop [i 0] (+ 1 (recur (inc i)))) ran on — RUN-TRIP (c0876–c0881); a recur across a try was a
      ;; compile error (c0830–c0833)
      (vs-analyze (ns-op-throw "java.lang.UnsupportedOperationException" m2) scope nsc opts))))

;; ---- the regular function-call path of analyzeList -----------------
;; (head arg…) → {op:'call', fn, args}. Reached only after analyzeList
;; has ruled out .. threading / special forms / macros / interop /
;; constructors / keyword-as-fn, so this body assumes a plain call and
;; does not re-test those. head uses childOpts 0; args use i+1.
(defn vs-analyze-call [form scope nsc opts]
  ;; the call HEAD re-enters via the vs-analyze SIBLING (intra-module
  ;; `call <funcidx>` when this member co-resides in the hot-path wic
  ;; cluster), NOT an analyze primitive. A primitive call crosses the
  ;; uni dispatcher tv/fv, which re-boxes/re-decodes the returned node
  ;; into a DIFFERENT offset (or a boxed int) — so the structPath/defName
  ;; aux written by vs-with-loc against the original offset would be lost
  ;; on the head node (the args use the sibling-based analyze-children,
  ;; which preserves aux). vs-if and vs-body follow the same rule.
  ;; A bare symbol head is analyzed with allowUnresolved = "call-head" (the
  ;; mark rides that key because h.g serves only the opts' three): only
  ;; there may an emitter intrinsic go unbound (F27, unresolved-served?).
  ;; The mark is unconditional — Branch A's rule is one rule under every
  ;; caller, not only the compile driver's.
  ;; A symbol head of 2 or 3 operands is analyzed with call-head-argc set to
  ;; the count, which vs-analyze-symbol takes at once: subs-call-name names
  ;; the kernel row a `subs` so called calls (the vanilla speed unit).
  (let [head  (polymorphic-nth form 0)
        hopts (vs-child-opts opts 0)
        t @rtail
        _ (reset! rtail false)   ;; a call's head and operands are no recur tail
        nargs (- (polymorphic-count form) 1)
        _c (if (and (reader-symbol? head) (or (= nargs 2) (= nargs 3))) (reset! call-head-argc nargs) nil)
        node (make-call-node (vs-analyze head scope nsc
                                         (if (reader-symbol? head)
                                           (object-assign hopts "allowUnresolved" "call-head")
                                           hopts))
                          (vs-analyze-children form scope nsc opts 1 true))]
    (reset! rtail t)
    node))

;; ══ REGION 3 — functions & defs ═════════════════════════════════
;; fn/fn*, def, set!, var; parameter destructuring at binding sites
;; (expand-destructure).
;;
;; Each body owns the per-form DISPATCH + SHAPE CHECKS + the
;; param/binding RECURSION; form indexing, reader predicates
;; (isSym/isList/…), intern, scope/ns mutation, the let-wrap reader-form
;; construction and node construction (mk*) ride `__vs-*` primitives.
;; The analyzer runs single-threaded at compile time, so the mutating
;; array/scope primitives are main-thread only (CLAUDE.md's
;; auto-parallelizing-runtime rule governs the RUNTIME, not the
;; compiler).
;;
;; NIL RETURNS: only for malformed inputs, and only before any side
;; effect, so nothing is half-mutated when vs-unported-throw fires
;; (var/def non-symbol head; fn with no param vector). The two fresh-id
;; generators these forms touch — gensym destructuring temps and the
;; named-fn self-slot counter — are process-wide counters, so tests
;; that compare output canonicalise them.

;; ── set! ─────────────────────────────────────────────────────────
;; (set! target val) / (set! (.-prop obj) val): val is analyzed first
;; (JS evaluation order), then the interop-prop target shape is
;; special-cased.
(defn vs-set! [form scope ns opts]
  (if (and (cljs-lowering? ns) (cljs-set-form form scope ns))
    (vs-analyze (cljs-set-form form scope ns) scope ns opts)                            ;; CLJS INTEROP (end of file)
    (if (native-cell-set-form form scope ns)
      (vs-analyze (native-cell-set-form form scope ns) scope ns opts)                   ;; G3: a native ^:mutable field's cell
      (vs-set-host! form scope ns opts))))

;; (set! v x) of a VAR — a symbol no local binds — is (var-set (var v) x) (UP1 A5): the binding in force
;; replaced, as Clojure's set! of a var replaces it (a core dynamic var's root when none is: clojure.main binds them)
(defn vs-set-host! [form scope ns opts]
  (let [target (form-nth form 1)]
    (if (and (reader-symbol? target) (nil? (scope-local scope (reader-symbol-name target))))
      (vs-analyze (make-list (accumulator-3 (reader-symbol "var-set")
                                            (make-list (accumulator-2 (reader-symbol "var") target))
                                            (form-nth form 2)))
                  scope ns opts)
      (vs-set-host-place! form scope ns opts))))
(defn vs-set-host-place! [form scope ns opts]
  (let [target (form-nth form 1)]
    (if (native-field-place? target ns)
      ;; `(set! (.-f t) v)` of a field a deftype of this namespace declares (L11 C9; VSv1 runtime.js:6570-6578's per-field
      ;; setter, deftype_test.js:124-143): a mutable field's cell is written and v answered; an instance's immutable field
      ;; throws IllegalArgumentException naming it; a target that is no instance is the interop property write it was
      (vs-analyze (native-field-set-form target (form-nth form 2)) scope ns opts)
      (let [val (vs-analyze (form-nth form 2) scope ns opts)]
        (if (and (form-list? target)
                 (reader-symbol? (form-nth target 0))
                 (string-starts-with? (reader-symbol-name (form-nth target 0)) ".-"))
          (make-set-bang-node (make-interop-prop-node (substring-from (reader-symbol-name (form-nth target 0)) 2)
                                              (vs-analyze (form-nth target 1) scope ns opts))
                          val)
          (make-set-bang-node (vs-analyze target scope ns opts) val))))))
;; is target `(.-f t)` with f a field some deftype of this namespace declares (vs-deftype notes `--vs-field/<f>`)
(defn native-field-place? [target ns]
  (and (form-list? target)
       (= (form-count target) 2)
       (reader-symbol? (form-nth target 0))
       (nil? (reader-symbol-ns (form-nth target 0)))
       (string-starts-with? (reader-symbol-name (form-nth target 0)) ".-")
       (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-field/" (substring-from (reader-symbol-name (form-nth target 0)) 2)))))
;; (let [o__ t v__ v] (if (vs.core/prog-h-fieldable? o__) (vs.core/prog-h-field-set! o__ :f "f" v__) (vs.core/prog-h-set-prop! o__ "f" v__)))
(defn native-field-set-form [target v]
  (let [k (substring-from (reader-symbol-name (form-nth target 0)) 2)
        o (reader-symbol "o__") x (reader-symbol "v__")]
    (make-list (accumulator-3 (reader-symbol "let")
                              (make-vector (accumulator-4 o (form-nth target 1) x v))
                              (make-list (accumulator-4 (reader-symbol "if")
                                                        (make-list (accumulator-2 (vs.reader-host/sym "prog-h-fieldable?" "vs.core") o))
                                                        (make-list (accumulator-5 (vs.reader-host/sym "prog-h-field-set!" "vs.core") o (reader-keyword k) k x))
                                                        (make-list (accumulator-4 (vs.reader-host/sym "prog-h-set-prop!" "vs.core") o k x))))))))

;; ── var ──────────────────────────────────────────────────────────
;; (var sym) / #'sym → a VAR, a runtime value (UP1 A5, the operator's 2026-10-04 ruling: Vars are runtime values):
;; the call (vs.core/rt-var-of "<name>"), program-runtime.wat's one 'var ' block for the name a value READ of the
;; symbol resolves by — a core name bare (`inc`, `clojure.core/inc` alike), a referred or alias-qualified name as it
;; resolves, `<ns>/<name>` for a def of the unit or a name no def binds yet — so deref, a call and `var-get` read
;; exactly what the symbol reads. A name the unit has defined but not as a value def (a defn, or only a declare so
;; far: note-value-def! marks the value defs) is (vs.core/rt-var-of-fn "<name>"): its var derefs to the fn by name
;; when the registry holds nil for it — a declare's NIL — since a defn is linked, never stored. The name is a string
;; literal, so the link takes it as a value leaf and arms the fn's invoke entries (boot.wat §5.6). Before: a var-ref
;; node, which every emitter frame gapped. A non-symbol operand still answers nil.
;; A clojure.core MACRO's name reads clojure.core's var, bare (UP1 D1: `(var when)` is #'clojure.core/when, whose meta
;; carries :macro true — core.vs prog-h-var-meta): the builtin macros (lookup-macro) and the macros Clojure defines that
;; this compiler takes as special forms or in arms of its own; a namespace's own def of the name keeps its own.
(defn core-macro-var-name? [nm]
  (or (not (nil? (lookup-macro nm)))
      (= nm "let") (= nm "fn") (= nm "loop") (= nm "letfn") (= nm "defmacro") (= nm "ns") (= nm "import")
      (= nm "refer-clojure") (= nm "defprotocol") (= nm "deftype") (= nm "definterface") (= nm "defstruct")
      (= nm "extend-type") (= nm "reify") (= nm "proxy") (= nm "proxy-super") (= nm "gen-class")
      (= nm "gen-interface") (= nm "locking") (= nm "memfn") (= nm "amap") (= nm "areduce") (= nm "definline")
      (= nm "pvalues") (= nm "while") (= nm "with-loading-context") (= nm "..")))
(defn var-read-name [var-sym ns]
  (let [v-ns (reader-symbol-ns var-sym)
        v-name (reader-symbol-name var-sym)]
    (cond
      v-ns
      (let [resolved (or (vs.analyzer-scope/nsc-resolve-alias ns v-ns) v-ns)]
        (if (and (or (= resolved "clojure.core") (= resolved "cljs.core")) (or (core-var? v-name) (core-macro-var-name? v-name)))
          v-name
          (str resolved "/" v-name)))
      ns
      (let [referred (vs.analyzer-scope/nsc-resolve ns v-name)]
        (cond
          referred referred
          (core-var? v-name) v-name
          (and (core-macro-var-name? v-name) (not (vs.analyzer-scope/nsc-defs-has? ns v-name))) v-name
          :else (let [nm (vs.analyzer-scope/nsc-name ns)]
                  (if nm (str nm "/" v-name) v-name))))
      :else v-name)))

;; THE CORE DYNAMIC VARS (UP1 A5, the operator's 2026-10-04 ruling: ^:dynamic works as in Clojure, *print-length* and
;; *ns* among them): clojure.core's earmuffed vars a program reads, binds, set!s and derefs, each with the root
;; clojure.core's own def gives it (Clojure 1.12). The kind of a name's root: 0 no core dynamic var · 1 nil · 2 false ·
;; 3 true · 4 {} · 5 "classes" · 6 "NO_SOURCE_PATH" · 7 "NO_SOURCE_FILE" · 8 *ns* (the namespace of the form that
;; reads it — the namespace clojure.main's load binds while the form runs) · 9 *out* · 10 *err* · 11 *in* (System/out,
;; System/err, System/in: core.vs STREAMS) · 12 *loaded-libs* (a ref of the libs loaded: core.vs THE STM). *1 *2 *3 *e
;; are nil outside a REPL (clojure.main binds them only in its repl). A read is (vs.core/rt-dyn "<name>" root):
;; the binding in force, else the root; (var <name>) is (vs.core/rt-var-of-root "<name>" root), whose deref answers
;; the same and whose set! outside a binding sets the root (program-runtime.wat MAIN-BOUND).
(defn core-dyn-kind [nm]
  (cond
    (= nm "*print-length*") 1          (= nm "*print-level*") 1         (= nm "*print-meta*") 2
    (= nm "*print-readably*") 3        (= nm "*print-dup*") 2           (= nm "*print-namespace-maps*") 2
    (= nm "*flush-on-newline*") 3      (= nm "*assert*") 3              (= nm "*read-eval*") 3
    (= nm "*compile-files*") 2         (= nm "*compile-path*") 5        (= nm "*allow-unresolved-vars*") 2
    (= nm "*verbose-defrecords*") 2    (= nm "*use-context-classloader*") 3
    (= nm "*suppress-read*") 1         (= nm "*math-context*") 1        (= nm "*data-readers*") 4
    (= nm "*default-data-reader-fn*") 1                                  (= nm "*unchecked-math*") 2
    (= nm "*warn-on-reflection*") 2    (= nm "*agent*") 1               (= nm "*file*") 6
    (= nm "*source-path*") 7           (= nm "*ns*") 8                  (= nm "*repl*") 2
    (= nm "*out*") 9                   (= nm "*err*") 10                (= nm "*in*") 11
    (= nm "*loaded-libs*") 12          (= nm "*1") 1  (= nm "*2") 1  (= nm "*3") 1  (= nm "*e") 1
    (= nm "*clojure-version*") 13
    :else 0))
;; *ns* (EVE-IN-LANDING-PLAN D9): the binding in force, else the namespace the LOAD is in (vs.core/prog-h-load-ns: the
;; last top-level ns / in-ns mark, analyzer ns-load-form; user before any) — Clojure's, whose load binds *ns* to the
;; namespace being loaded, and what a 1-arity resolve already reads. MEASURED before (JVM Clojure 1.12.0 against the
;; shipped pair 1b6e4c3b2c51b03b): `(ns zz.a) (defn cur [] (str *ns*)) (ns zz.c) (println (zz.a/cur))` printed zz.a for
;; the JVM's zz.c — a read lowered to the name of the namespace the READING form was in; eve.deftype.registry's
;; qualified-type-key keyed every eve type `eve.deftype.registry/<T>` (its derived type id, its name hash) for the
;; JVM's `<the type's ns>/<T>`. The ns argument is unused now and kept for the callers.
(defn core-dyn-ns-form [ns]
  (make-list (accumulator-2 (vs.reader-host/sym "rt-ns-cur" "vs.core")
                            (make-list (accumulator-1 (vs.reader-host/sym "prog-h-load-ns" "vs.core"))))))
(defn core-dyn-root-form [k ns]
  (cond
    (= k 1) nil
    (= k 2) false
    (= k 3) true
    (= k 4) (make-list (accumulator-1 (reader-symbol "hash-map")))
    (= k 5) "classes"
    (= k 6) "NO_SOURCE_PATH"
    (= k 7) "NO_SOURCE_FILE"
    (= k 9) (make-list (accumulator-2 (vs.reader-host/sym "rt-stream-std" "vs.core") 1))
    (= k 10) (make-list (accumulator-2 (vs.reader-host/sym "rt-stream-std" "vs.core") 2))
    (= k 11) (make-list (accumulator-2 (vs.reader-host/sym "rt-stream-std" "vs.core") 4))
    (= k 12) (make-list (accumulator-1 (vs.reader-host/sym "prog-h-loaded-libs" "vs.core")))
    (= k 13) (make-list (accumulator-1 (vs.reader-host/sym "prog-h-clojure-version" "vs.core")))
    :else (core-dyn-ns-form ns)))
(defn core-dyn-read-form [nm k ns]
  (if (= k 8)
    (core-dyn-ns-form ns)
    (make-list (accumulator-3 (vs.reader-host/sym "rt-dyn" "vs.core") nm (core-dyn-root-form k ns)))))
;; THE CORE VALUES (UP1 D5): clojure.core's vars a program reads whose value is one object in the program, made by
;; vs.core on the first read — the vs.core fn of no args a bare (or clojure.core/) name reads as, else nil.
;; print-method and print-dup are the printer's multimethods (core.vs THE PRINT MULTIMETHODS: defmethod adds to the
;; one block, the printer asks it); default-data-readers the reader's tag map. MEASURED before (BASE 68844936c): each
;; `Unable to resolve symbol` (c1669–c1677, c4404 c4405, c4614).
;; Inst is clojure.core's protocol (core.vs THE INST PROTOCOL: its value is the protocol map, `satisfies?` of it is
;; vs.core's prog--satisfies?--2, an extend-type naming it reaches vs.core/core-proto-extend!, its var is the core var
;; `Inst`). MEASURED before (lane tip 797e669, the bake of a885c9e): unresolved (c2233–c2235, c2237).
(defn core-value-fn [nm]
  (cond
    (= nm "print-method") "print-method-mfn"
    (= nm "print-dup") "print-dup-mfn"
    (= nm "default-data-readers") "default-data-readers-map"
    (= nm "Inst") "inst-protocol"
    :else nil))
;; is a bare name clojure.core's dynamic var here: the namespace has no def of its own by it (the REPL's session
;; settings, vs.repl.eval own-names, are such defs: the REPL keeps them) — a clojure.core/ name always is
(defn core-dyn-applies? [sNs nm ns]
  (or (not (nil? sNs)) (nil? ns) (not (vs.analyzer-scope/nsc-defs-has? ns nm))))
;; does the symbol p name clojure.core's protocol here (`Inst`, bare or clojure.core's): no local and no def of the
;; namespace's own by its name — what an extend-type extends through vs.core and #'p reads as the core var
(defn core-protocol-sym? [p scope ns]
  (if (reader-symbol? p)
    (let [sNs (reader-symbol-ns p)
          nm (reader-symbol-name p)]
      (if (and (or (nil? sNs) (= sNs "clojure.core")) (= nm "Inst") (nil? (scope-local scope nm)))
        (core-dyn-applies? sNs nm ns)
        false))
    false))

(defn vs-var [form scope ns opts]
  (let [var-sym (form-nth form 1)
        k (if (reader-symbol? var-sym)
            (if (and (or (nil? (reader-symbol-ns var-sym)) (= (reader-symbol-ns var-sym) "clojure.core"))
                     (core-dyn-applies? (reader-symbol-ns var-sym) (reader-symbol-name var-sym) ns))
              (core-dyn-kind (reader-symbol-name var-sym))
              0)
            0)]
    (if (> k 0)
      ;; a core dynamic var: its var carries its root (rt-var-of-root). *print-namespace-maps*'s also installs the
      ;; printer's lift (core.vs prog-h-lift-install!): every way a program can bind or set the var names it here, so a
      ;; program that never does links none of it (UP1 D5)
      (let [v (make-list (accumulator-3 (vs.reader-host/sym "rt-var-of-root" "vs.core") (reader-symbol-name var-sym)
                                        (core-dyn-root-form k ns)))]
        (vs-analyze (if (= (reader-symbol-name var-sym) "*print-namespace-maps*")
                      (make-list (accumulator-3 (reader-symbol "do")
                                                (make-list (accumulator-1 (vs.reader-host/sym "prog-h-lift-install!" "vs.core")))
                                                v))
                      v)
                    scope ns opts))
      (if (core-protocol-sym? var-sym scope ns)
        ;; clojure.core's protocol: the core var of its bare name, whose registry row is the protocol's value
        (vs-analyze (make-list (accumulator-2 (vs.reader-host/sym "rt-var-of" "vs.core") (reader-symbol-name var-sym)))
                    scope ns opts)
        (vs-var-of form scope ns opts)))))
;; the name a core fn's var takes its fn value from, where the namespace reads the fn under another: UP1 A2's tower and
;; A1's chars route clojure.core's `>` `count` … in a user namespace (num-full-name over text-full-name, as
;; vs-analyze-symbol routes the bare name), so the var derefs to the value the bare name reads as —
;; (identical? > @#'clojure.core/>) — and keeps its own name (the A5+A2+source-map collation); nil when nothing routes it
(defn var-routed-name [var-sym ns]
  (let [v-ns (reader-symbol-ns var-sym)
        nm (reader-symbol-name var-sym)]
    (if (and ns (core-var? nm)
             (if v-ns
               (= (or (vs.analyzer-scope/nsc-resolve-alias ns v-ns) v-ns) "clojure.core")
               (not (vs.analyzer-scope/nsc-defs-has? ns nm))))
      (let [full (str "clojure.core/" nm)
            r (num-full-name ns (text-full-name ns full))]
        (if (= r full) nil r))
      nil)))
(defn vs-var-of [form scope ns opts]
  (let [var-sym (form-nth form 1)]
    (if (not (reader-symbol? var-sym))
      nil
      (let [v-name (reader-symbol-name var-sym)
            fn-def? (and (nil? (reader-symbol-ns var-sym))
                         (not (nil? ns))
                         (not (core-var? v-name))
                         (vs.analyzer-scope/nsc-defs-has? ns v-name)
                         (not (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-value/" v-name))))
            routed (var-routed-name var-sym ns)]
        (vs-analyze (if routed
                      (make-list (accumulator-3 (vs.reader-host/sym "rt-var-of-as" "vs.core") (var-read-name var-sym ns) routed))
                      (make-list (accumulator-2 (vs.reader-host/sym (if fn-def? "rt-var-of-fn" "rt-var-of") "vs.core")
                                                (var-read-name var-sym ns))))
                    scope ns opts)))))

;; ── def ──────────────────────────────────────────────────────────
;; (def name) / (def name init) / (def name "doc" init). A non-symbol
;; name returns nil BEFORE ns.addDef. The struct-path opts threaded into
;; the init analysis are rebuilt by __vs-defOpts/child-opts so the init
;; node carries the defName/structPath of its def.
;;
;; A def whose init reads a local — a fn's param, a let's binding — sets the var's root through alter-var-root, the def
;; still answering its var: (def a v) → (do (alter-var-root (var a) (fn [_] v)) (var a)). MEASURED before (UP1 finish,
;; the b9 builder): (defn mk [v] (def b v)), (let [x 1] (def y x)) and c0971's (def set-a (fn* [v] (def a v))) each
;; stopped `vs.jit-wasm/emit-gap` at compile — a def's init is emitted where no local is in reach — while an in-fn def
;; of a constant or a call ran, and alter-var-root of a var whose def never ran set its root (MEASURED, same builder).
;; Only the plain shape: no docstring, no metadata on the name.
(defn form-reads-local? [x scope]
  (cond
    (reader-symbol? x) (and (nil? (reader-symbol-ns x)) (not (nil? (scope-local scope (reader-symbol-name x)))))
    (or (form-list? x) (form-vector? x) (form-map? x) (form-set? x))
      (let [n (form-count x)] (loop [i 0] (if (< i n) (if (form-reads-local? (form-nth x i) scope) true (recur (+ i 1))) false)))
    :else false))
(defn def-reads-local? [form scope]
  (and (= (form-count form) 3)
       (reader-symbol? (form-nth form 1))
       (nil? (reader-symbol-meta (form-nth form 1)))
       (form-reads-local? (form-nth form 2) scope)))
(defn def-local-form [form]
  (let [v (make-list (accumulator-2 (reader-symbol "var") (form-nth form 1)))]
    (make-list
      (accumulator-3 (reader-symbol "do")
                     (make-list (accumulator-3 (reader-symbol "alter-var-root") v
                                               (make-list (accumulator-3 (reader-symbol "fn")
                                                                         (make-vector (accumulator-1 (reader-symbol "_")))
                                                                         (form-nth form 2)))))
                     v))))
(defn vs-def [form scope ns opts]
  (if (def-reads-local? form scope)
    (do (ns-add-def ns (cljs-spelled ns (reader-symbol-name (form-nth form 1))))
        (vs-analyze (def-local-form form) scope ns opts))
    (vs-def-core form scope ns opts)))
(defn vs-def-core [form scope ns opts]
  (let [name-sym (form-nth form 1)]
    (if (not (reader-symbol? name-sym))
      nil
      (let [name (cljs-spelled ns (reader-symbol-name name-sym))   ;; CLJS INTEROP: a reserved name, <name>--cljs
            _ (ns-add-def ns name)
            qualified (str (vs.analyzer-scope/nsc-name ns) "/" name)
            name-id (__vs-internId qualified)
            len (form-count form)
            doc? (and (= len 4) (js-string? (form-nth form 2)))
            init-idx (if doc? 3 2)
            _v (note-value-def! ns name form init-idx)
            docstring (if doc? (form-nth form 2) nil)
            ;; UP1 A5: a defn's / declare's var metadata (def-meta-kind / def-meta-form), taken here — a defn's cleared before its
            ;; init, so a def inside it is its own; declare's defs have no init
            ;; a defmulti's dispatch def (macros.vs expand-defmulti: `(do (def m--vs-dispatch <fn>) (def m …))`) takes
            ;; none of the pending metadata: it is the multimethod's, which the SECOND def of the expansion takes (L11 C23)
            pk (if (string-ends-with? name "--vs-dispatch") nil @def-meta-kind)
            dmeta (if (= pk "defn") @def-meta-form nil)
            declared? (= pk "declare")
            _p (if (= pk "defn") (do (reset! def-meta-kind nil) (reset! def-meta-form nil)) nil)
            ;; a ^:private name or a {:private true} attr map marks the def beside its name, so a
            ;; cross-namespace reference can be refused (register #36; defn- marks its own in
            ;; vs-analyze-expansion)
            _pv (if (or (meta-form-private? (reader-symbol-meta-form name-sym)) (meta-form-private? dmeta))
                  (vs.analyzer-scope/nsc-mark-private! ns name)
                  nil)
            _ld (mx-def-loads-now! qualified name-sym dmeta)   ;; a def that makes or unmakes a macro loads before the next form
            opts1 opts
            def-opts (__vs-defOpts opts1 qualified)
            ;; the def INIT re-enters via the vs-analyze SIBLING
            ;; (intra-module `call <funcidx>`), NOT an analyze primitive — the
            ;; same rule vs-if / vs-body / vs-analyze-call follow. A primitive
            ;; call crosses the uni dispatcher tv/fv, which boxes the analyzed
            ;; init OFFSET; the result-boundary un-box decodes a fn node
            ;; WITHOUT its `finalized` slab flag intact (the box loses the
            ;; on-slab fn block identity for the multi-body name/selfSlot
            ;; read). Keeping it a sibling call leaves the init fn's ANODE
            ;; offset on the wasm stack so fromAnode reads its `finalized`
            ;; flag from the real block.
            _lu (if (> len init-idx) (lu-note-def! qualified (form-nth form init-idx) ns scope) nil)   ;; L21 A3: the fresh bit
            _di (reset! def-init-fn (and (> len init-idx) (fn-form? (form-nth form init-idx))))   ;; a (fn …) init keeps its name
            init (if (> len init-idx)
                   (vs-analyze (form-nth form init-idx) scope ns
                               (vs-child-opts def-opts init-idx))
                   ;; UP1 D1: a def with no init that no declare made gives a var with no root Clojure's Var$Unbound
                   ;; and keeps the root a var has (core.vs prog-h-def-unbound) — in a namespace whose defs carry metadata
                   (if (and (user-def-meta? ns) (not declared?))
                     (vs-analyze (make-list (accumulator-2 (vs.reader-host/sym "prog-h-def-unbound" "vs.core")
                                                           (make-list (accumulator-2 (reader-symbol "var") name-sym))))
                                 scope ns (vs-child-opts def-opts init-idx))
                     (make-literal-node nil)))
            _dj (reset! def-init-fn false)
            meta (__vs-defMeta (reader-symbol-meta name-sym) docstring)
            dnode (make-def-node qualified name-id init meta)
            vm (if (user-def-meta? ns) (def-var-meta-form name-sym docstring ns dmeta declared?) nil)]
        (if (not (user-def-meta? ns))
          dnode
          ;; (do <def> (vs.core/prog-h-def-meta! (var name) <meta>)), or (do <def> (vs.core/prog-h-def-var! (var name)))
          ;; for a def with no metadata of its own: the var takes its metadata and the def answers it, as Clojure's does
          ;; wherever it stands (MEASURED before: `(var? (def one 1))` in a deftest body — a top-level form — was false,
          ;; the def node's value nil), and a watched var's watches see the root the def gave it (UP1 D1: Clojure's
          ;; bindRoot notifies; prog-h-def-meta! ends in the same call). A top-level do is unrolled (boot.wat stage 4), so
          ;; the def stays a top-level def
          ;; THE DEF THAT LOADS NOW (mx-def-loads-now!) reads its name after the def, as defmacro's does
          ;; (vs-analyze-defmacro): the read is the leaf that names a fn def to the loader's lazy install, so the fn is
          ;; in the Var when the next form's macro call asks for it. MEASURED before (dev image b3a0f9db): `(def ^:macro m4
          ;; (fn [form env x] …))` loaded its metadata statement alone — the Var said :macro, its fn stayed pending, and
          ;; `(m4 1)` stopped `E … vb.main/m4`.
          (make-do-node
            (form-vec (reader-accum-push
                        (let [a (reader-accum-push (reader-accum-new) dnode)]
                          (if _ld (reader-accum-push a (vs-analyze name-sym scope ns opts1)) a))
                        (vs-analyze (if vm
                                      (make-list (accumulator-3 (vs.reader-host/sym "prog-h-def-meta!" "vs.core")
                                                                (make-list (accumulator-2 (reader-symbol "var") name-sym))
                                                                vm))
                                      (make-list (accumulator-2 (vs.reader-host/sym "prog-h-def-var!" "vs.core")
                                                                (make-list (accumulator-2 (reader-symbol "var") name-sym)))))
                                    scope ns opts1)))))))))

;; ── THE VAR'S METADATA FROM ITS DEF (UP1 A5, the operator's 2026-10-04 ruling: docstrings and :arglists on
;; (meta #'f)) ─────────────────────────────────────────────────────────────────────────────────────────────────
;; Clojure's def gives the var {:ns :name} and the name's metadata EVALUATED (`^{:k (+ 1 2)}` is {:k 3}, `^{:f rest}`
;; the fn — the reader keeps the form, program-runtime.wat $atm, read through reader-symbol-meta-form), then the docstring's :doc; declare
;; :declared; a defn adds :arglists — each arity's params — then its docstring's :doc, the leading attr-map and the
;; trailing one, each winning over the one before (clojure.core/defn's conj order), defn- :private. Only in a namespace
;; whose defs carry it: the language's own namespaces (the ones marked {:vs/lang true} on their ns form — the compiler, the
;; toolchain, the Java and Clojure shims, the CLJS runtime's shims: the marker text-chars-ns? reads) define thousands of vars no
;; program reads the metadata of, and a program that links a shim namespace paid for each of them (MEASURED: with the
;; java. / clojure. shims taken as program namespaces, a row that links java.io's shims, c0343, linked 280 more
;; functions and ran 124 -> 248 ms). The REPL's user namespace has no name: the REPL keeps its own docs,
;; vs.repl.session. A def with no metadata of its own carries {:ns :name} without building it: core.vs's `meta` makes
;; a var's from its name when the var has none.
(defn user-def-meta? [ns]
  (let [nm (if ns (vs.analyzer-scope/nsc-name ns) nil)]
    (if nm
      (not (vs.analyzer-scope/nsc-lang? ns))
      false)))

(defn kw-map-form [k v] (reader-map (accumulator-2 (reader-keyword k) v)))

;; the metadata a defn / defn- / declare expansion's def takes (vs-def): its kind ("defn" · "declare" · nil) and a
;; defn's meta form. Atoms, not opts: a form handed through the object-assign leg crosses the uni dispatcher (vs-def's
;; init note); the analyzer runs single-threaded at compile time (cljs-dialect is the same kind of state)
(def def-meta-kind (atom nil))
(def def-meta-form (atom nil))
;; did the top-level form under analysis define a macro (vs-analyze-defmacro sets it; ses-top-unroll clears it before
;; each form; ses-load-now? reads it)? An atom for the reason above
(def ses-saw-defmacro (atom false))
;; THE RECUR TAIL (UP1 finish unit 10): is the form being analyzed in a recur's tail position — true in a loop's or an
;; fn arity's body and down its last forms and if branches, false in a call's operands, a literal's items, a let's or
;; loop's inits, an if's test and a do's statements. A recur outside it is refused as Clojure's compiler refuses it,
;; raised where it runs (vs-recur). An atom, as def-meta-kind: the analyzer runs single-threaded at compile time
(def rtail (atom true))
;; the innermost recur target's operand count (a loop's binding count, an fn arity's param
;; count with & counting once), set by vs-loop / vs-fn-arity around their bodies as rtail is;
;; nil where the target is not one of those (a method head) — vs-recur checks a recur's
;; operand count against it (register #41)
(def recur-arity (atom nil))
(defn def-meta-macro? [bn] (or (= bn "defn") (= bn "defn-") (= bn "declare") (= bn "defmulti")))
;; a defn / defn- / declare / defmulti expansion analyzed with its def metadata pending, the pending one before put
;; back after; the expansion carries the macro call's breadcrumb (rt-loc-macro, the source map) as every builtin
;; macro's does
;; a defmacro's def (mx-defmacro!) analyzed with its var's metadata pending, as a defn's: :arglists (the declared
;; params, no &form &env), :doc and the attr-maps (defn-meta-form reads the defmacro form as defn's), then :macro true —
;; clojure.core/defmacro's defn and its (. (var name) (setMacro)). MEASURED before (570ba338): (meta (var m)) of a
;; defmacro was {:ns :name} alone (c0356 c2339 c6361 c6374 c6375)
(defn vs-analyze-defmacro [form scope ns opts]
  (let [_m (reset! ses-saw-defmacro true)   ;; THE SESSION loads this top-level form before the next (ses-load-now?)
        pk @def-meta-kind
        pf @def-meta-form
        k (if (user-def-meta? ns) "defn" nil)
        _ (reset! def-meta-kind k)
        _ (reset! def-meta-form (if k
                                  (make-list (accumulator-3 (vs.reader-host/sym "merge" "clojure.core")
                                                            (defn-meta-form form false) (kw-map-form "macro" true)))
                                  nil))
        ;; (do (def name (fn name …)) name (var name)): the def, then a read of the macro's fn by its name — the use THE SESSION's leaf
        ;; scan takes as a reach (boot.vs ses_leaves w 2: a fn VALUE by name), so the request that defines the macro installs
        ;; its fn and the loader publishes it through its Var before the next request is analyzed. A fn def nothing reaches
        ;; stays pending (THE DEFERRED EMIT), and a macro's callers are the compiler, never such a site. MEASURED (dev image
        ;; 9b9a2273, U2.5): without the read every later (apply (deref (var m)) …) trapped `text=user/m`; with it, `(inc 1)`.
        ;; The var last, Clojure's defmacro value (`#'user/m4`, MEASURED: the read before it still reaches the def)
        r (vs-analyze (make-list (accumulator-4 (vs.reader-host/sym "do" nil) (mx-defmacro! form ns) (form-nth form 1)
                                                (make-list (accumulator-2 (vs.reader-host/sym "var" nil) (form-nth form 1)))))
                      scope ns opts)]
    (reset! def-meta-kind pk)
    (reset! def-meta-form pf)
    r))
;; A LANGUAGE NAMESPACE'S DECLARE registers its names for analysis only (Branch A, D-P26-1/D-P26-2, 2026-10-19): each
;; name is a def of the namespace so far for the at-form rule — ns-add-def, and the name's intern, exactly what
;; vs-def-core does before it builds a node — and nothing else. No var is made and no record is emitted: the form
;; analyzes to a do with no forms, which stage 4 takes as no top-level form at all (boot.vs $e4_emit; a source `(do)`
;; analyzes to nil, vs-do, so no other root has that shape). MEASURED before: the per-form migration declared 2,606
;; names in the corpus, and each `(def x)` registered an unbound var at load and kept a record in the core. 488 of
;; core.vs's name what the link serves without a def — the ground rows, the `;;@arity` table, the HOST arms — so the
;; declare's nil var stood where the registry used to miss and fall back to the fn by name: `(mapv inc [1 2 3])`
;; threw, `(identical? inc dec)` was true, and `(println "hi")` linked 498,417 B against 291,695 B. A program
;; namespace's declare keeps Clojure's meaning (a var, unbound until its def).
(defn vs-declare-lang [form ns]
  (let [n (form-count form)
        nsn (vs.analyzer-scope/nsc-name ns)]
    (loop [i 1]
      (if (< i n)
        (let [s (form-nth form i)]
          (if (reader-symbol? s)
            (let [name (cljs-spelled ns (reader-symbol-name s))]
              (ns-add-def ns name)
              (__vs-internId (str nsn "/" name)))
            nil)
          (recur (+ i 1)))
        (make-do-node (form-vec (reader-accum-new)))))))
(defn vs-analyze-expansion [bn form scope ns opts hn]
  (if (and (= bn "declare") ns (vs.analyzer-scope/nsc-lang? ns))
    (vs-declare-lang form ns)
    (let [pk @def-meta-kind
          pf @def-meta-form
          k (if (user-def-meta? ns) (if (= bn "declare") "declare" "defn") nil)
          _ (reset! def-meta-kind k)
          _ (reset! def-meta-form (if (= k "defn")
                                    (if (= bn "defmulti") (defmulti-meta-form form) (defn-meta-form form (= bn "defn-")))
                                    nil))
          _pm (if (and (= bn "defn-") ns)
                (vs.analyzer-scope/nsc-mark-private! ns (reader-symbol-name (form-nth form 1)))
                nil)
          r (vs-analyze (rt-loc-macro (apply-macro bn form) form hn) scope ns opts)]
      (reset! def-meta-kind pk)
      (reset! def-meta-form pf)
      r)))

;; an arglist as clojure.core's `sigs` gives it: a leading &form &env (a macro's implicit params) elided (UP1 A5:
;; MEASURED before, `(defn zz1 [&form &env a] a)` answered :arglists ([&form &env a]), Clojure's ([a]))
(defn arglist-sig [v]
  (if (and (form-vector? v) (> (form-count v) 1) (reader-symbol? (form-nth v 0))
           (= (reader-symbol-name (form-nth v 0)) "&form"))
    (make-vector (form-slice v 2))
    v))

;; a defmulti's own metadata expression from its SOURCE form: (defmulti name doc? attr? dispatch-fn …) →
;; (clojure.core/merge {:doc …}? attr?), or nil when it has neither — clojure.core/defmulti's (with-meta mm-name m).
;; A docstring is a string form that is not a symbol (a symbol form is a tag-prefixed string: vs-analyze-literal)
(defn defmulti-meta-form [form]
  (let [n (form-count form)
        d0 (if (> n 2) (form-nth form 2) nil)
        doc (if (and (js-string? d0) (not (reader-symbol? d0))) d0 nil)
        i1 (if doc 3 2)
        attr (if (and (> n i1) (form-map? (form-nth form i1))) (form-nth form i1) nil)]
    (if (or doc attr)
      (let [p0 (reader-accum-push (reader-accum-new) (vs.reader-host/sym "merge" "clojure.core"))
            p1 (if doc (reader-accum-push p0 (kw-map-form "doc" doc)) p0)
            p2 (if attr (reader-accum-push p1 attr) p1)]
        (make-list p2))
      nil)))

;; a defn's own metadata expression from its SOURCE form: (defn name doc? attr? [params] body…) or
;; (defn name doc? attr? ([params] body…)… attr?) → (clojure.core/merge {:private true}? {:arglists '(…)} {:doc …}?
;; lead? trail?)
(defn defn-meta-form [form private?]
  (let [n (form-count form)
        doc (if (and (> n 2) (js-string? (form-nth form 2))) (form-nth form 2) nil)
        i1 (if doc 3 2)
        lead (if (and (> n i1) (form-map? (form-nth form i1))) (form-nth form i1) nil)
        i2 (if lead (+ i1 1) i1)
        single? (and (> n i2) (form-vector? (form-nth form i2)))
        trail (if (and (not single?) (> n (+ i2 1)) (form-map? (form-nth form (- n 1)))) (form-nth form (- n 1)) nil)
        iend (if trail (- n 1) n)
        sigs (if single?
               (accumulator-1 (arglist-sig (form-nth form i2)))
               (loop [i i2 acc (reader-accum-new)]
                 (if (< i iend)
                   (recur (+ i 1)
                          (let [ar (form-nth form i)]
                            (if (and (form-list? ar) (> (form-count ar) 0))
                              (reader-accum-push acc (arglist-sig (form-nth ar 0)))
                              acc)))
                   acc)))
        p0 (reader-accum-push (reader-accum-new) (vs.reader-host/sym "merge" "clojure.core"))
        p1 (if private? (reader-accum-push p0 (kw-map-form "private" true)) p0)
        p2 (reader-accum-push p1 (kw-map-form "arglists"
                                              (make-list (accumulator-2 (reader-symbol "quote") (make-list sigs)))))
        p3 (if doc (reader-accum-push p2 (kw-map-form "doc" doc)) p2)
        p4 (if lead (reader-accum-push p3 lead) p3)
        p5 (if trail (reader-accum-push p4 trail) p4)]
    (make-list p5)))

;; the var's metadata expression of a def, or nil when the def gives none of its own: {:ns :name}, then the name's
;; metadata as read, the docstring's :doc, declare's :declared, a defn's own, each winning over the one before (a def
;; with none carries {:ns :name} too — core.vs `meta` makes it from the var's name, no map built at load)
(defn meta-form-private? [mf]
  ;; a metadata FORM carrying :private true — a map form's own pairs, or a (merge …) defn
  ;; meta form's map elements (register #36's marker source)
  (cond
    (nil? mf) false
    (form-map? mf)
      (loop [i 0]
        (if (< (+ i 1) (form-count mf))
          (if (and (reader-keyword? (form-nth mf i)) (= (.-name (form-nth mf i)) "private")
                   (let [v (form-nth mf (+ i 1))]
                     (or (= v true) (and (reader-symbol? v) (= (reader-symbol-name v) "true")))))
            true
            (recur (+ i 2)))
          false))
    (form-list? mf)
      (loop [i 0]
        (if (< i (form-count mf))
          (if (meta-form-private? (form-nth mf i)) true (recur (+ i 1)))
          false))
    :else false))
(defn def-var-meta-form [name-sym docstring ns dmeta declared?]
  (let [raw (reader-symbol-meta-form name-sym)]   ;; the name's meta FORM as read (program-runtime.wat $symmf)
    (if (and (nil? raw) (nil? docstring) (nil? dmeta) (not declared?))
      nil
      (let [p0 (reader-accum-push (reader-accum-new) (vs.reader-host/sym "merge" "clojure.core"))
            p1 (reader-accum-push p0 (reader-map
                                       (accumulator-4
                                         (reader-keyword "ns")
                                         (make-list (accumulator-2 (vs.reader-host/sym "rt-ns-of" "vs.core")
                                                                   (vs.analyzer-scope/nsc-name ns)))
                                         (reader-keyword "name")
                                         (make-list (accumulator-2 (reader-symbol "quote")
                                                                   (reader-symbol (reader-symbol-name name-sym)))))))
            p2 (if raw (reader-accum-push p1 (meta-tag-quoted raw)) p1)
            p3 (if docstring (reader-accum-push p2 (kw-map-form "doc" docstring)) p2)
            p4 (if declared? (reader-accum-push p3 (kw-map-form "declared" true)) p3)
            p5 (if dmeta (reader-accum-push p4 dmeta) p4)]
        (make-list p5)))))

;; a def name's metadata form with a :tag symbol quoted: Clojure evaluates a tag to its class, and a tag this analyzer
;; resolves to nothing (^long's long is a fn here, ^js, a class it does not know) would refuse a def that compiled
;; before — the tag is kept as its symbol
(defn meta-tag-quoted [m]
  (let [n (form-count m)]
    (loop [i 0 acc (reader-accum-new)]
      (if (< (+ i 1) n)
        (let [k (form-nth m i)
              v (form-nth m (+ i 1))]
          (recur (+ i 2)
                 (reader-accum-push (reader-accum-push acc k)
                                    (if (and (reader-keyword? k) (= (.-name k) "tag") (reader-symbol? v))
                                      (make-list (accumulator-2 (reader-symbol "quote") v))
                                      v))))
        (reader-map acc)))))

;; EXPRESSION METADATA (UP1 A5 slice 5 — the operator's 2026-10-04 ruling: expression metadata as in Clojure). A
;; collection literal read with metadata carries it, evaluated as Clojure's compiler evaluates it: `^{:a (+ 1 2)} [1]`
;; is [1] carrying {:a 3}, `^:foo {}` {} carrying {:foo true} — the literal is analyzed as (clojure.core/with-meta
;; <literal> <its meta form>), a :tag symbol kept as its symbol (meta-tag-quoted). The reader keeps the form
;; (program-runtime.wat $atm, read through reader-form-meta-form). The literal is analyzed once more inside that call,
;; and it is the first literal with metadata that call's analysis meets (the head is a symbol, the operands go in
;; order), so a flag (lit-meta-skip) has it taken bare there — a flag, not an identity test: `identical?` is a
;; core-band member the compiler's own code cannot reach (MEASURED: the slice-5 chain's gen1 refused every program
;; defn, `X 2 0 1841 vs.core/strict-equal?`). A list's metadata stays the compiler's (a call's value never carries it,
;; as in Clojure). Only outside the language's own vs. namespaces (user-def-meta?).
(def lit-meta-skip (atom false))
(declare leg-fields lit-hint-of-code lit-hints-of lit-tag-sym lit-typed-fields
         lit-elem-ok? lit-typed-build lit-typed-form)

(defn lit-typed-form [form ns]
  (let [m (reader-form-meta-form form)
        tag (if (nil? m) nil (lit-tag-sym m))]
    (if (nil? tag)
      nil
      (let [tns0 (reader-symbol-ns tag)
            tname (reader-symbol-name tag)
            tns (if (nil? tns0)
                  (vs.analyzer-scope/nsc-name ns)
                  (vs.analyzer-scope/nsc-resolve-alias ns tns0))
            fields (if (nil? tns)
                     nil
                     (lit-typed-fields (str tns "/" tname) tns))]
        (if (nil? fields)
          nil
          (let [names (js-nth fields 0)
                codes (js-nth fields 1)]
            (if (not (= (form-count names) (form-count form)))
              nil
              (if (loop [i 0]
                    (if (< i (form-count codes))
                      (if (lit-elem-ok? (form-nth codes i) (form-nth form i))
                        (recur (+ i 1))
                        false)
                      true))
                (lit-typed-build form (str tns "/" tname) names codes)
                nil))))))))

(defn lit-typed-build [form qname names codes]
  (let [tq (str "[" qname)
        hints (lit-hints-of codes)
        lay (vs.macros/-leg-layout tq names hints)
        lid (form-nth lay 0)
        sig (loop [i 0
                   acc tq]
              (if (< i (form-count names))
                (recur (+ i 1)
                       (str acc "|" (form-nth names i) ":" (form-nth codes i)))
                acc))
        shape (make-list (accumulator-4 (vs.reader-host/sym "rt-shape-register"
                                                            "vs.core") sig names
                                        codes))
        sv (reader-symbol "s__")
        alloc (make-list (accumulator-5 (vs.reader-host/sym "rt-struct-alloc-t"
                                                            "vs.core") shape 0
                                        lid 64))
        n (form-count form)]
    (make-list (loop [i 0
                      acc (reader-accum-push (reader-accum-push (reader-accum-new)
                                                                (reader-symbol "let"))
                                             (make-vector (accumulator-2 sv
                                                                         alloc)))]
                 (if (< i n)
                   (recur (+ i 1)
                          (reader-accum-push acc
                                             (make-list (accumulator-4 (vs.reader-host/sym
                                                                         "rt-struct-set-mut"
                                                                         "vs.core")
                                                                       sv i
                                                                       (form-nth form i)))))
                   (reader-accum-push acc sv))))))

(defn lit-elem-ok? [c e]
  (cond
    (= c 5) (and (__vs-isNumberForm e) (= (vs.core/rt-nkind e) 0))
    (= c 2) (and (__vs-isNumberForm e) (= (vs.core/rt-nkind e) 1))
    (or (= c 4) (= c 0)) true
    :else false))

(defn lit-typed-fields [qname tns]
  (let [cur (deref leg-fields)]
    (if (nil? cur)
      nil
      (let [n (form-count cur)]
        (loop [i 0]
          (if (< i n)
            (let [e (form-nth cur i)]
              (if (= (form-nth e 3) tns)
                (let [lid (form-nth e 1)
                      run (loop [j i
                                 names (reader-accum-new)
                                 codes (reader-accum-new)]
                            (if (< j n)
                              (let [e2 (form-nth cur j)]
                                (if (and (= (form-nth e2 3) tns)
                                         (= (form-nth e2 1) lid))
                                  (let [ak (form-nth e2 2)]
                                    (recur (+ j 1)
                                           (reader-accum-push names
                                                              (form-nth e2 0))
                                           (reader-accum-push codes
                                                              (- ak
                                                                 (* 8
                                                                    (bit-or (/ ak
                                                                               8)
                                                                            0))))))
                                  [(make-vector names) (make-vector codes) j]))
                              [(make-vector names) (make-vector codes) j]))
                      names (js-nth run 0)
                      codes (js-nth run 1)]
                  (if (= (form-nth (vs.macros/-leg-layout qname names
                                                          (lit-hints-of codes))
                                   0) lid)
                    [names codes]
                    (recur (js-nth run 2))))
                (recur (+ i 1))))
            nil))))))

(defn lit-tag-sym [m]
  (if (reader-symbol? m)
    m
    (if (form-map? m)
      (let [t (vs.analyzer-scope/meta-get m "tag")]
        (if (and (= (form-count m) 2) (reader-symbol? t)) t nil))
      nil)))

(defn lit-hints-of [codes]
  (let [n (form-count codes)]
    (loop [i 0
           acc (reader-accum-new)]
      (if (< i n)
        (recur (+ i 1)
               (reader-accum-push acc (lit-hint-of-code (form-nth codes i))))
        (make-vector acc)))))

(defn lit-hint-of-code [c]
  (cond
    (= c 1) "int32"
    (= c 2) "float64"
    (= c 3) "boolean"
    (= c 5) "int64"
    :else "ref"))

(defn lit-meta-wrap [form ns]
  (if (and (or (form-vector? form) (form-map? form) (form-set? form))
           (user-def-meta? ns))
    (let [m (reader-form-meta-form form)]
      (if (nil? m)
        nil
        (if @lit-meta-skip
          (do
            (reset! lit-meta-skip false)
            nil)
          (let [tf (if (form-vector? form) (lit-typed-form form ns) nil)]
            (if (nil? tf)
              (do
                (reset! lit-meta-skip true)
                (make-list (accumulator-3 (vs.reader-host/sym "with-meta"
                                                              "clojure.core")
                                          form (meta-tag-quoted m))))
              tf)))))
    nil))

;; a QUOTED collection read with metadata keeps it, unevaluated, as Clojure's quote keeps the reader's: '^{:a 1} [7]
;; is [7] carrying {:a 1} — (clojure.core/with-meta (quote <datum>) (quote <meta form>)), the inner quote taking the
;; datum bare (quote-meta-skip, lit-meta-skip's flag). The reader keys a symbol's metadata by its occurrence (the symbol
;; block's offset, program-runtime $atm table 456), so a quote of the same name elsewhere carries none: MEASURED on the
;; landed pair 2026-11-19, (meta (quote ^:foo a)) {:foo true} and a later (meta (quote a)) nil.
(def quote-meta-skip (atom false))
;; D11 (specs/eve-surface/EVE-IN-LANDING-PLAN.md): metadata BELOW a quoted datum's top is kept too, as Clojure's quote
;; keeps every reader metadata at any depth — '[^:int32 a] is [a] whose a carries {:int32 true}. MEASURED before:
;; (meta (first '[^:int32 a])) nil, (map meta '(^:x c)) (nil). A datum holding such metadata is built rather than
;; quoted whole (quote-meta-build): each collection on the way down to it is made by its literal (a list by
;; clojure.core/list) over its items, every item that holds none quoted whole, and an item that carries its own
;; metadata goes through quote-meta-wrap again when that quote is analyzed.
(defn quote-meta-coll? [x] (or (form-vector? x) (form-map? x) (form-set? x) (form-list? x)))
(defn quote-meta-own? [x]
  (if (reader-symbol? x)
    (not (nil? (reader-symbol-meta-form x)))
    (if (quote-meta-coll? x) (not (nil? (reader-form-meta-form x))) false)))
(defn quote-meta-nested? [x]
  (if (quote-meta-coll? x)
    (let [n (form-count x)]
      (loop [i 0]
        (if (< i n)
          (let [e (form-nth x i)]
            (if (or (quote-meta-own? e) (quote-meta-nested? e)) true (recur (+ i 1))))
          false)))
    false))
(defn quote-meta-build [x]
  (if (quote-meta-nested? x)
    (let [n (form-count x)
          items (loop [i 0 a (reader-accum-new)]
                  (if (< i n)
                    (recur (+ i 1) (reader-accum-push a (quote-meta-build (form-nth x i))))
                    a))
          c (cond (form-vector? x) (make-vector items)
                  (form-map? x) (reader-map items)
                  (form-set? x) (vs.reader-host/makeSet items)
                  :else (make-list (accumulator-concat (accumulator-1 (vs.reader-host/sym "list" "clojure.core")) items)))
          m (reader-form-meta-form x)]
      (if (nil? m)
        c
        (make-list (accumulator-3 (vs.reader-host/sym "with-meta" "clojure.core") c
                                  (make-list (accumulator-2 (reader-symbol "quote") m))))))
    (make-list (accumulator-2 (reader-symbol "quote") x))))
(defn quote-meta-wrap [datum ns]
  (if (and (quote-meta-coll? datum) (user-def-meta? ns) (quote-meta-nested? datum))
    (quote-meta-build datum)
  (if (and (reader-symbol? datum) (user-def-meta? ns) (not (nil? (reader-symbol-meta-form datum))))
    ;; a quoted SYMBOL read with metadata keeps it too (UP1 finish unit 10), the occurrence's own (the reader's table
    ;; keys it by the symbol block, above). MEASURED before (570ba338): (meta (quote ^:foo bar)) nil (c2985 c6150)
    (if @quote-meta-skip
      (do (reset! quote-meta-skip false) nil)
      (do (reset! quote-meta-skip true)
          (make-list (accumulator-3 (vs.reader-host/sym "with-meta" "clojure.core")
                                    (make-list (accumulator-2 (reader-symbol "quote") datum))
                                    (make-list (accumulator-2 (reader-symbol "quote") (reader-symbol-meta-form datum)))))))
  (if (and (or (form-vector? datum) (form-map? datum) (form-set? datum) (form-list? datum)) (user-def-meta? ns))
    (let [m (reader-form-meta-form datum)]
      (if (nil? m)
        nil
        (if @quote-meta-skip
          (do (reset! quote-meta-skip false) nil)
          (do (reset! quote-meta-skip true)
              (make-list (accumulator-3 (vs.reader-host/sym "with-meta" "clojure.core")
                                        (make-list (accumulator-2 (reader-symbol "quote") datum))
                                        (make-list (accumulator-2 (reader-symbol "quote") m))))))))
    nil))))

;; ── calls of VALUE defs ────────────────────────────────────────────
;; A def whose init is no (fn …) form holds a VALUE — a set, a map, a keyword, the fn (comp …) or (partial …) or
;; (memoize …) makes — and a call of it by name cannot reach that value in an `if` test (MEASURED on the committed
;; builder and this one: (def s #{"a"}) (if (s "a") 1 2) and (def f (comp inc inc)) (if (f 1) 1 2) trip RUN-TRIP
;; <ns>/s, <ns>/f; the same calls in value position, and every call through a local, answer). Such a def is noted
;; (`--vs-value/<name>`), and a call of it — a bare head no local shadows — is made through a local:
;; (s x) → (let [callee__v s] (callee__v x)). Only outside the language's own vs. namespaces: there every def is called
;; as it always was.
(defn note-value-def! [ns name form init-idx]
  (do
    (if (and (> (form-count form) init-idx)
             (not (purity-fn-form? (form-nth form init-idx)))
             (not (string-starts-with? (vs.analyzer-scope/nsc-name ns) "vs.")))
      (vs.analyzer-scope/nsc-add-def! ns (str "--vs-value/" name))
      nil)))
(defn value-call? [head scope ns]
  (and (nil? (reader-symbol-ns head))
       (nil? (scope-local scope (reader-symbol-name head)))
       (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-value/" (reader-symbol-name head)))))
(defn value-call-form [head form]
  (make-list (accumulator-3 (reader-symbol "let")
                            (make-vector (accumulator-2 (reader-symbol "callee__v") head))
                            (make-list (__vs-jsConcat (reader-accum-push (reader-accum-new) (reader-symbol "callee__v"))
                                                      (form-slice form 1))))))

;; ── primitive RETURN hints (UP1 A2 slice 6) ─────────────────────
;; ^long / ^double on an arity's param vector — or on the fn's name, defn's :rettag — converts the arity's value as a
;; Clojure prim fn returns it: the (Number) cast, then longValue / doubleValue (unchecked-long · unchecked-double →
;; vs.core/num-ulong · num-double: a BigInt's low 64 bits, a double saturated with NaN 0, a Ratio truncated; a
;; non-number ClassCastException, nil NullPointerException). The body runs inside a loop over the arity's params, so a
;; `recur` in it still recurs the arity. A user namespace's alone (the language's own hints are interop hints).
;; MEASURED before (the board at main 3c0c9d39): (defn ^long f [x] x) answered (f 18446744073709551616N) unconverted.
;; PARAMETER hints were unhonored in A5 (the reader kept a symbol's metadata by NAME for the whole read, so one ^long x
;; would have converted every x of the program); since L11 symbol-meta the table is keyed by the symbol's OCCURRENCE
;; (program-runtime.wat THE SLAB META REP, slot 456), and the param-hint unit below (num-param-conv) honors them.
(defn num-hint-conv [t]
  (let [nm (cond (reader-symbol? t) (reader-symbol-name t) (js-string? t) t :else nil)]
    (cond (= nm "long") "unchecked-long" (= nm "double") "unchecked-double" :else nil)))
;; the tag a meta block carries — its [key value …] pairs read by vs.analyzer-scope/meta-get; a `.-tag` property read
;; answers nil on the block (MEASURED on chain s6b: (defn f ^long [x] x) linked no conversion)
;; The fn's NAME tag is the metadata of the name symbol the fn form holds (fn-sym): clojure.core/defn's `:rettag` is its
;; name's :tag (`(defn ^long f …)` gives the fn that return conversion), and macros.vs defn-core writes the def's one
;; name symbol into the (fn …) it makes, so the fn reads the very occurrence the def copied to the var (def-var-meta-form).
;; A fresh symbol of the fn's name carries none: before L11 symbol-meta this read the metadata of `(reader-symbol fn-name)`
;; — the reader's table keyed a symbol's by its text — so a local `(fn ret-long [x] x)` anywhere in the program was
;; converted too, as the one defn named ret-long (JVM: (fn ret-long [x] x) converts nothing).
(defn num-ret-conv [param-vec fn-sym ns]
  (if (num-ns? ns)
    (let [m (.-_meta param-vec)
          a (if m (num-hint-conv (vs.analyzer-scope/meta-get m "tag")) nil)]
      (if a
        a
        (if fn-sym
          (let [sm (reader-symbol-meta fn-sym)]
            (if sm (num-hint-conv (vs.analyzer-scope/meta-get sm "tag")) nil))
          nil)))
    nil))
(defn num-ret-body [conv names eff]
  (let [binds (reader-accum-new)]
    (loop [i 0]
      (when (< i (js-length names))
        (accumulator-push binds (reader-symbol (js-nth names i)))
        (accumulator-push binds (reader-symbol (js-nth names i)))
        (recur (+ i 1))))
    (accumulator-1
      (make-list (accumulator-2 (reader-symbol conv)
                                (make-list (__vs-jsConcat (accumulator-2 (reader-symbol "loop") (make-vector binds))
                                                          eff)))))))

;; ── primitive PARAMETER hints (UP1 param-hint unit) ─────────────
;; A fixed param's OWN ^long / ^double tag converts its argument at arity entry, with Clojure's CHECKED casts
;; (clojure.core/long · double — longCast · doubleCast: truncate toward zero; a BigInt out of range and an
;; infinite double are IllegalArgumentException; NaN is 0; a non-number is ClassCastException; nil is
;; NullPointerException) — not the unchecked conversions a RETURN hint applies (the return rows c2717/c2718 pin
;; the unchecked reading to returns). A user namespace's alone, exactly like the return hint (num-ns?): the
;; language's own hints are interop hints. Rest params and destructured params take no conversion — a primitive
;; hint names a fixed param's type, and the rest argument is a seq. The tag is read from the param symbol's own
;; occurrence metadata (L11 symbol-meta), so it converts that param and no other symbol of its name.
(defn num-param-hint-conv [t]
  (let [nm (cond (reader-symbol? t) (reader-symbol-name t) (js-string? t) t :else nil)]
    (cond (= nm "long") "long" (= nm "double") "double" :else nil)))
(defn num-param-conv [p ns]
  (if (num-ns? ns)
    (let [m (reader-symbol-meta p)]
      (if m (num-param-hint-conv (vs.analyzer-scope/meta-get m "tag")) nil))
    nil))
;; the arity body wrapped so each hinted param converts at entry: num-ret-body's self-binding loop shape, with
;; the hinted names' inits converted. A body `recur` recurs this loop, so it converts again, as a fresh call
;; would. No hinted param: the body is returned exactly as it was.
(defn num-param-body [convs names eff]
  (if (loop [i 0]
        (cond (>= i (js-length convs)) false
              (js-nth convs i) true
              :else (recur (+ i 1))))
    (let [binds (reader-accum-new)]
      (loop [i 0]
        (when (< i (js-length names))
          (let [c (js-nth convs i)
                nm (reader-symbol (js-nth names i))]
            (accumulator-push binds nm)
            (accumulator-push binds (if c (make-list (accumulator-2 (reader-symbol c) nm)) nm)))
          (recur (+ i 1))))
      (accumulator-1
        (make-list (__vs-jsConcat (accumulator-2 (reader-symbol "loop") (make-vector binds))
                                  eff))))
    eff))

;; ── fn arity (the binding-site engine) ───────────────────────────
;; Open a fn child scope, bind the self name for named fns (fixed
;; negative slot, set directly so it consumes no regular slot), then
;; walk the param vector binding each param and expanding destructured
;; params/rest through expand-destructure. The collected destructuring
;; pairs wrap the body in a synthetic (let …). Returns the bare arity
;; node {op:'fn', params, body, variadic, closedOver}; the single-arity
;; caller stamps name/selfSlot/zone afterward (multi-arity keeps the
;; bare node).
(defn vs-fn-arity [param-vec body-forms parent-scope ns opts fn-sym self-slot]
  ;; Explicit nil startSlot: scope-fn-child maps nil to the zero-arg
  ;; (.fnChild s) branch. Passing it keeps argc equal to the member's
  ;; arity, so this site lowers to a direct sibling call rather than a
  ;; host route.
  ;;
  ;; fn-sym is the fn form's name SYMBOL (nil for an unnamed fn), not its text: the return hint on the name is the
  ;; metadata of that occurrence (num-ret-conv, L11 symbol-meta)
  (let [fn-name (if fn-sym (reader-symbol-name fn-sym) nil)
        fn-scope (scope-fn-child parent-scope nil)
        ;; params is a FORM_VEC accumulator — its make-param-node /
        ;; make-param-rest-node elements are ANODE_BINDING offsets when AST nodes
        ;; are slab blocks, so acc collects all-offset and mkFormVec (at the
        ;; mkFnArity call) builds a slab FORM_VEC the mkFnArity 'bindings'
        ;; slot stores raw. destruct stays a plain JS array — it feeds
        ;; expand-destructure, a DIFFERENT path.
        params (reader-accum-new)
        destruct (reader-accum-new)
        names (reader-accum-new)   ;; each param's bound name, in order (a return hint's loop — UP1 A2 slice 6)
        pconvs (reader-accum-new)   ;; each param's primitive PARAMETER hint conversion ("long"/"double") or nil, in order with names
        variadic
        (do
          (when (and fn-name (not (nil? self-slot)))
            (scope-bind-self fn-scope fn-name self-slot))
          (loop [i 0]
            (if (>= i (form-count param-vec))
              false
              (let [p (form-nth param-vec i)]
                (cond
                  (and (reader-symbol? p) (= (reader-symbol-name p) "&"))
                  (let [rest-param (form-nth param-vec (inc i))]
                    (cond
                      (and rest-param (reader-symbol? rest-param))
                      (let [rp-name (reader-symbol-name rest-param)
                            slot (scope-bind-rest fn-scope rp-name)]
                        (reader-accum-push names rp-name)
                        (reader-accum-push pconvs nil)
                        (reader-accum-push params (make-param-rest-node slot rp-name)))
                      rest-param
                      (let [tmp (str "rest__" i)
                            slot (scope-bind-rest fn-scope tmp)
                            tmp-sym (reader-symbol tmp)
                            source (if (form-map? rest-param)
                                     (rest-map-source tmp-sym)
                                     tmp-sym)]
                        (reader-accum-push names tmp)
                        (reader-accum-push pconvs nil)
                        (reader-accum-push params (make-param-rest-node slot tmp))
                        (accumulator-push-all destruct (expand-destructure rest-param source)))
                      :else nil)
                    true)
                  (reader-symbol? p)
                  (let [p-name (reader-symbol-name p)
                        slot (scope-bind-param fn-scope p-name)]
                    (reader-accum-push names p-name)
                    (reader-accum-push pconvs (num-param-conv p ns))
                    (reader-accum-push params (make-param-node slot p-name))
                    (recur (inc i)))
                  :else
                  (let [tmp (str "p__" i)
                        slot (scope-bind-param fn-scope tmp)]
                    (reader-accum-push names tmp)
                    (reader-accum-push pconvs nil)
                    (reader-accum-push params (make-param-node slot tmp))
                    (accumulator-push-all destruct (expand-destructure p (reader-symbol tmp)))
                    (recur (inc i))))))))
        eff0 (effective-body destruct body-forms)
        conv (num-ret-conv param-vec fn-sym ns)
        peff (num-param-body pconvs names eff0)   ;; primitive PARAMETER hints convert at entry, inside the return conversion
        eff (if conv (num-ret-body conv names peff) peff)   ;; a primitive return hint (UP1 A2 slice 6)
        ;; the arity BODY re-enters via the vs-analyze / vs-analyze-all
        ;; SIBLINGS (intra-module `call <funcidx>`), NOT the analyze
        ;; primitives. A primitive call crosses the uni dispatcher tv/fv,
        ;; which boxes the analyzed body OFFSET; for a body that is ITSELF a
        ;; fn (a nested fn), the result-boundary un-box decodes the fn node
        ;; WITHOUT its `finalized` slab flag intact — the re-marshaled block
        ;; then reads back WITHOUT name/selfSlot (fromAnode keys them on
        ;; `finalized`). Keeping the sibling call leaves the body's ANODE
        ;; offset on the wasm stack so the fn block's identity (and its
        ;; finalized flag) survives verbatim.
        rt0 @rtail
        ra0 @recur-arity
        _rt (reset! rtail true)   ;; an fn arity's body is its recur's tail
        _ra (reset! recur-arity (if variadic (- (form-count param-vec) 1) (form-count param-vec)))
        body (if (= (form-count eff) 1)
               (vs-analyze (form-nth eff 0) fn-scope ns opts)
               (if (= (form-count eff) 0)
                 (make-literal-node nil)   ;; an empty body is nil (UP1 finish unit 10; ((fn [])) answered 0, c0927)
                 (make-do-node (vs-analyze-all eff fn-scope ns opts))))
        _rt2 (do (reset! rtail rt0) (reset! recur-arity ra0))]
    ;; wrap the params accumulator in mkFormVec (as vs-let wraps its
    ;; binding acc) so mkFnArity's 'bindings' slot gets a slab FORM_VEC offset raw.
    ;; closedOver goes through `form-vec`: scope-closed-over returns an accumulator of capture
    ;; SLOT ints — INTEGERS OF EITHER SIGN: regular captures are ≥0 (Scope.nextSlot), but a
    ;; nested fn capturing the ENCLOSING named fn's self-name carries the fixed NEGATIVE fnself
    ;; slot. form-vec stores any int, so it ALWAYS builds a real slab FORM block —
    ;; never the JS-array handle (whose off+16 operand unbox in the compiled arm would OOB).
    ;; The mkFnArity arm pushes it RAW into ANODE_FN.closedOver (an 'i32-children' field —
    ;; typeKey-agnostic FORM-list of inline ints, sign-preserving, like 'bindings'). The
    ;; 'i32-children' reader accepts a number or an array, so a JS-array closedOver reads the
    ;; same; a CAPTURING fn's slots reach the wasm arm intact (none are dropped to 0).
    ;; See form-vec for the binding/param-OBJECT case.
    (make-fn-arity-node (make-form-vector params) body variadic (form-vec (scope-closed-over fn-scope)))))

;; ── fn arity-shape pre-validation (multi-arity) ──────────────────
;; Pure, side-effect-free: lets vs-fn return nil BEFORE binding any
;; params, so a malformed arity leaves a clean scope behind
;; (no half-mutated scope when vs-unported-throw fires).
(defn vs-fn-arities-valid? [form idx]
  (loop [i idx]
    (if (>= i (form-count form))
      true
      (let [arity (form-nth form i)]
        (if (and (form-list? arity) (form-vector? (form-nth arity 0)))
          (recur (inc i))
          false)))))

;; ── a multi-arity fn's arity set, as Clojure's compiler checks it (L12 C8) ──
;; JVM Clojure 1.12.0 (FnExpr.parse) refuses three arity sets at compile time — MEASURED 2026-10-14, `java -cp
;; clojure-1.12.0.jar … clojure.main`: (fn ([x] 1) ([y] 2)) "Can't have 2 overloads with same arity"; (fn ([& a] 1) ([x &
;; b] 2)) "Can't have more than 1 variadic overload"; (fn ([a b] 1) ([x & b] 2)) "Can't have fixed arity function with more
;; params than variadic function" (named fn, defn, letfn, defmacro alike). A user namespace gets Clojure's semantics
;; (vs/docs/semantics.md; coordinator ruling 2026-10-14 on C8), so it refuses them the same way, at compile time, before
;; any param binds. The order is Clojure's: the duplicates in source order, then the fixed-above-variadic check. A
;; language namespace ({:vs/lang true}) is not checked (ARITY-SCAN over vs/src: no such set exists there).
(defn fn-params-amp [pv]                         ;; the index of `&` in a param vector, -1 when none (the rest arm's required count)
  (loop [k 0]
    (cond (>= k (form-count pv)) -1
          (let [p (form-nth pv k)] (and (reader-symbol? p) (= (reader-symbol-name p) "&"))) k
          :else (recur (+ k 1)))))
(defn fn-arity-amp [form i] (fn-params-amp (form-nth (form-nth form i) 0)))   ;; arm i's `&` index
(defn fn-arity-cnt [form i] (form-count (form-nth (form-nth form i) 0)))       ;; arm i's param-vector count
(defn fn-arities-error [form ns]                 ;; nil, or Clojure's message for a refused multi-arity set
  (let [idx (if (and (> (form-count form) 1) (reader-symbol? (form-nth form 1))) 2 1)
        n (form-count form)]
    (if (and (< idx n) (not (and ns (vs.analyzer-scope/nsc-lang? ns)))
             (form-list? (form-nth form idx)) (vs-fn-arities-valid? form idx))
      (let [dup (loop [i idx]
                  (if (>= i n)
                    nil
                    (let [ai (fn-arity-amp form i)
                          hit (loop [j idx]
                                (cond (>= j i) nil
                                      (and (>= ai 0) (>= (fn-arity-amp form j) 0)) "Can't have more than 1 variadic overload"
                                      (and (< ai 0) (< (fn-arity-amp form j) 0) (= (fn-arity-cnt form i) (fn-arity-cnt form j))) "Can't have 2 overloads with same arity"
                                      :else (recur (+ j 1))))]
                      (if hit hit (recur (+ i 1))))))
            req (loop [i idx] (cond (>= i n) -1 (>= (fn-arity-amp form i) 0) (fn-arity-amp form i) :else (recur (+ i 1))))]
        (cond dup dup
              (and (>= req 0)
                   (loop [i idx] (cond (>= i n) false
                                       (and (< (fn-arity-amp form i) 0) (> (fn-arity-cnt form i) req)) true
                                       :else (recur (+ i 1)))))
                "Can't have fixed arity function with more params than variadic function"
              :else nil))
      nil)))

;; ── fn / fn* ─────────────────────────────────────────────────────
;; Optional self-name, then either multi-arity (((params) body …)
;; lists) or a single param vector. The self-slot comes from the shared
;; negative self-slot counter. A malformed head (neither list nor
;; vector) returns nil before any slot/scope mutation.
;;
(defn vs-fn [form scope ns opts]
  (let [di @def-init-fn
        _ (reset! def-init-fn false)
        ;; the refusal is JVM Clojure's; a `--vs-dialect "cljs"` namespace keeps ClojureScript's contract for these sets (it
        ;; only WARNS, :variadic-max-arity, and its count dispatch serves them -- the arm below; semantics.md: that dialect
        ;; routes as it always has), so the guard comes before the refusal (L12 round 5, M5; the audit measured the refusal
        ;; firing in a cljs namespace: `X 2 0 2801 Can't have fixed arity function ...`, rc 75)
        ae (if (cljs-lowering? ns) nil (fn-arities-error form ns))]
    (cond
      ae (vs-compile-error! ae)                                          ;; Clojure's arity-set refusals (L12 C8)
      (and (cljs-lowering? ns) (cljs-multi-variadic? form))
        (do (reset! def-init-fn di)
            (vs-analyze (cljs-multi-variadic-form form) scope ns opts))   ;; CLJS INTEROP: arities with a variadic one
      (and (cljs-lowering? ns) (cljs-wide8? form scope))
        (do (reset! def-init-fn di)
            (vs-analyze (cljs-wide8-form form) scope ns opts))            ;; CLJS INTEROP: eight params, six and a rest
      (and (cljs-lowering? ns) (cljs-self-cell-fn? form scope))
        (vs-analyze (cljs-self-cell-form form) scope ns opts)            ;; CLJS INTEROP: a named variadic fn in a fn
      (and (not di) (named-dispatch-fn? form))
        (vs-analyze (named-dispatch-form form) scope ns opts)            ;; a named fn's arity dispatch (UP1 finish)
      :else (vs-fn-core form scope ns opts))))

;; ── a named fn whose arities need dispatch — several arities, or a variadic one — and that is not a def's own init
;; (UP1 finish, unit 10: packet D4's remainder). MEASURED before, on the b8 builder: ((fn cnt [acc & xs] (if (seq xs)
;; (recur (inc acc) (rest xs)) acc)) 0 :a :b :c) threw "Wrong number of args (4) passed to a fn", and ((fn f [& xs] …)
;; 1 2), ((fn g ([x] (g x 0)) ([x y] [x y])) 3) tripped `RUN-TRIP form 0 clo-…` (c1123–c1127) — while the same fns
;; unnamed, and named as a def's init (defn; (def f (fn g [& xs] …))), ran right. So, before it is analyzed:
;;   bodies that never mention the name → the fn without it, the same fn: (fn nm arities…) → (fn arities…)
;;   bodies that do → ((fn [] (let [nm--vs-self (volatile! false)
;;                                  nm (fn [& args--vs-self] (apply (deref nm--vs-self) args--vs-self))]
;;                              (vreset! nm--vs-self (fn arities…)))))
;; the bodies' nm the call-through fn, the value the fn itself (the CLJS self-cell's shape, below). The cell sits in a
;; fn: as a top-level let it gave the form's wasm a local typed f64 that the cell was stored into (MEASURED:
;; wasm-validate "type mismatch in local.set, expected [f64]"); inside a fn it ran. A def's init keeps its name: vs-def
;; raises def-init-fn for a (fn …) init, and vs-fn takes it down on entry.
(def def-init-fn (atom false))
(defn fn-form? [f]
  (and (form-list? f) (> (form-count f) 1) (reader-symbol? (form-nth f 0))
       (let [h (reader-symbol-name (form-nth f 0))] (or (= h "fn") (= h "fn*")))))
(defn form-mentions? [x nm]
  (cond
    (reader-symbol? x) (= (reader-symbol-name x) nm)
    (or (form-list? x) (form-vector? x) (form-map? x) (form-set? x))
      (let [n (form-count x)] (loop [i 0] (if (< i n) (if (form-mentions? (form-nth x i) nm) true (recur (+ i 1))) false)))
    :else false))
(defn named-dispatch-fn? [form]
  (and (> (form-count form) 2)
       (reader-symbol? (form-nth form 1))
       (let [head (form-nth form 2)]
         (if (form-vector? head)
           (cljs-params-variadic? head)
           (and (form-list? head) (> (form-count form) 3))))))
(defn named-dispatch-form [form]
  (let [nm (reader-symbol-name (form-nth form 1))
        n (form-count form)
        anon (make-list (__vs-jsConcat (accumulator-1 (reader-symbol "fn")) (form-slice form 2)))]
    (if (not (loop [i 2] (if (< i n) (if (form-mentions? (form-nth form i) nm) true (recur (+ i 1))) false)))
      anon
      (let [cell (reader-symbol (str nm "--vs-self"))
            args (reader-symbol "args--vs-self")]
        (make-list
          (accumulator-1
            (make-list
              (accumulator-3 (reader-symbol "fn") (make-vector (reader-accum-new))
                (make-list
                  (accumulator-3 (reader-symbol "let")
                                 (make-vector
                                   (accumulator-4 cell (make-list (accumulator-2 (reader-symbol "volatile!") false))
                                                  (form-nth form 1)
                                                  (make-list (accumulator-3 (reader-symbol "fn")
                                                                            (make-vector (accumulator-2 (reader-symbol "&") args))
                                                                            (make-list (accumulator-3 (reader-symbol "apply")
                                                                                                      (make-list (accumulator-2 (reader-symbol "deref") cell))
                                                                                                      args))))))
                                 (make-list (accumulator-3 (reader-symbol "vreset!") cell anon))))))))))))

(defn vs-fn-core [form scope ns opts]
  (let [named (reader-symbol? (form-nth form 1))
        fn-sym (if named (form-nth form 1) nil)
        fn-name (if named (reader-symbol-name fn-sym) nil)
        idx (if named 2 1)
        head (form-nth form idx)]
    (cond
      (form-list? head)
      (if (vs-fn-arities-valid? form idx)
        (let [self-slot (if fn-name (__vs-allocSelfSlot) nil)
              ;; the vs-fn-arity results are fn-arity ANODE offsets, so
              ;; `form-vec` builds a slab FORM block the mkFnMulti arm pushes
              ;; RAW into ANODE_FN.arities.
              ;;
              arities (reader-accum-new)]
          (loop [i idx]
            (if (>= i (form-count form))
              (make-fn-multi-node fn-name (form-vec arities) self-slot)
              (let [arity (form-nth form i)]
                (reader-accum-push arities (vs-fn-arity (form-nth arity 0)
                                                     (form-slice arity 1)
                                                     scope ns opts fn-sym self-slot))
                (recur (inc i))))))
        nil)
      (form-vector? head)
      (let [self-slot (if fn-name (__vs-allocSelfSlot) nil)
            arity (vs-fn-arity head (form-slice form (inc idx))
                               scope ns opts fn-sym self-slot)]
        (__vs-finalizeSingleFn arity fn-name self-slot form))
      :else nil)))

;; fn* is the same special form as fn; route the fn* key to the same
;; body.
(defn fn*-params-bad? [pv]
  (if (form-vector? pv)
    (loop [i 0] (if (< i (form-count pv)) (if (reader-symbol? (form-nth pv i)) (recur (+ i 1)) true) false))
    false))
(defn fn*-bad-params? [form]
  (let [n (form-count form)
        i0 (if (if (> n 1) (reader-symbol? (form-nth form 1)) false) 2 1)]
    (if (>= i0 n)
      false
      (if (form-vector? (form-nth form i0))
        (fn*-params-bad? (form-nth form i0))
        (loop [i i0]
          (if (< i n)
            (let [a (form-nth form i)]
              (if (if (form-list? a) (if (> (form-count a) 0) (fn*-params-bad? (form-nth a 0)) false) false)
                true
                (recur (+ i 1))))
            false))))))
(defn vs-fn* [form scope ns opts]
  (if (fn*-bad-params? form)
    (vs-analyze (ns-op-throw "java.lang.IllegalArgumentException" "fn params must be Symbols") scope ns opts)
    (vs-fn form scope ns opts)))

;; ══ REGION 4 — quoting & macros ═════════════════════════════════
;; quote, syntax-quote, and the macro-expansion entry.
;;
;; The .vs bodies own the per-form ANALYSIS DISPATCH; reader-form
;; indexing and node construction ride `__vs-*` primitives; the
;; syntax-quote reader-form expander is vs-syntax-quote-expand; macro
;; lookup is user macros first (ns-macro-get, ns-refer-macro), then the
;; built-in table (lookup-macro / vs.macros/expand-by-name). An
;; expansion is re-analyzed through vs-analyze.

;; quote — (quote datum) → {op:"quote", form: datum}. The .vs owns the
;; "read element 1, wrap as a quote node" shape; construction is a
;; primitive. Always non-nil.
;; A SELF-EVALUATING datum — number, string, keyword, boolean, nil, regex:
;; vs-analyze-literal's domain — is analyzed as its literal (Clojure's
;; `(quote 5)` is 5). MEASURED: the quote node's encoding reads the datum
;; by value, and on the native target a raw 0 is the nil word and a raw
;; negative or a box is not a number there — as a quote node, `(quote 0)`
;; answered nil, so `case`, which quotes its constants, never matched 0,
;; and `(quote -1)` faulted the compiler at 0xffffffff in
;; irquotefromenc.
;; A backtick inside the datum is its expansion (sq-normalize, UP1 D3): Clojure's reader expands every syntax-quote
;; before quote sees the form, so '`foo is (quote (quote user/foo)) — MEASURED before (builder f87257fc): the datum
;; kept the reader's (syntax-quote foo) marker (corpus row "a quoted backtick is its expansion").
;; The metadata wrap (quote-meta-wrap, UP1 A5) reads the datum as read, before sq-normalize: a datum holding a backtick
;; is rebuilt by sq-normalize, and the rebuilt form carries no reader metadata. The wrap's inner (quote datum) comes
;; back here with quote-meta-skip set, and that pass normalizes (the A5 × D3 collation).
(defn vs-quote [form scope ns opts]
  (let [raw (form-nth form 1)
        qm (quote-meta-wrap raw ns)]
    (if qm
      (vs-analyze qm scope ns opts)
      (let [datum (auto-kw-normalize (sq-normalize raw ns) ns)
            lit (vs-analyze-literal datum scope ns opts)]
        (if (nil? lit) (make-quote-node datum) lit)))))

;; syntax-quote — (syntax-quote inner) → the code that builds inner (sq-expand, SYNTAX-QUOTE at the end of this file),
;; analyzed in place. Always non-nil.
(defn vs-syntax-quote [form scope ns opts]
  (vs-analyze (sq-expand (form-nth form 1) scope ns (reader-accum-new)) scope ns opts))

;; macro-expansion entry: for an unqualified-symbol head, resolve a
;; macro — user macros (current-ns macros, then :refer'd macros) applied
;; through `__vs-applyMacro`, else the built-in table by NAME
;; (lookup-macro / apply-macro) — and re-analyze the expansion. nil ⇒
;; "not an unqualified-symbol head / not a macro", and vs-analyze-list
;; continues with the call path.
;;
;; ── ns-refer-macro — the :refer'd-macro lookup ─────────────────────
;;   qualified = nsCtx && nsCtx.resolveRefer ? nsCtx.resolveRefer(name) : null
;;   slash = qualified.lastIndexOf('/');  if (slash <= 0) return null
;;   sourceNs = getRegisteredNs(qualified.slice(0, slash))
;;   return sourceNs ? (sourceNs.macros.get(qualified.slice(slash+1)) || null) : null
;; The refer RESOLUTION is native: the nil guard, `nsc-resolve-refer`
;; (analyzer_scope.vs — the NSCTX slot-3 read `resolveRefer` routes
;; to), and the `ns/name` split check. The TAIL — the registered-namespace
;; lookup and the macro-table read — stays on the `__vs-nsReferMacro`
;; primitive BEHIND the native guard and is reached only when a refer
;; actually resolved: that table holds fn values, and the namespace
;; registry is written by the program driver's finalize, so neither is a
;; slab structure a native read could answer from. With ns = nil (the
;; boot driver's path) or a (ns …) with no refer, the primitive is never
;; reached.

;; `s.lastIndexOf("/")` natively — a scan from the end over the string
;; intrinsics this file already lowers in-module (`string-length`, 2-arg
;; `substring-from`, `string-starts-with?`); -1 when absent.
(defn str-last-slash [s]
  (loop [i (- (string-length s) 1)]
    (if (< i 0)
      -1
      (if (string-starts-with? (substring-from s i) "/")
        i
        (recur (- i 1))))))

(defn ns-refer-macro [ns head-name]
  (if (nil? ns)
    nil
    (let [qualified (vs.analyzer-scope/nsc-resolve-refer ns head-name)]
      (if (nil? qualified)
        nil
        (if (> (str-last-slash qualified) 0)
          (__vs-nsReferMacro ns head-name)
          nil)))))

;; ══ the built-in macro expander, by NAME ══════════════════════════
;;
;; A built-in macro is resolved and applied by NAME, so no fn values
;; cross the module boundary:
;;
;;   lookup-macro  — `vs.macros/builtin-macro-name?`, membership in the ONE table vs.macros/builtin-macro-names
;;                       (L11 C1), returning the name itself (truthy) or nil.
;;                       The table lives in the module that owns the
;;                       expanders; the membership is a `cond` that builds
;;                       nothing (it runs for every list head analyzed —
;;                       post-read-cost):
;;                       this was a hand-written second copy of 82 rows
;;                       (the `cond` it replaced), six short of the 88 the
;;                       expander answered — the `auto-*` family. A row is
;;                       reachable from a program by construction now;
;;                       test/vs/macro_table_test.vs pins it, and
;;                       test/vs/macros_by_name_test.vs the expansions.
;;   apply-macro   — `(vs.macros/expand-by-name name form)`, the plain
;;                       cross-module member call, which passes the
;;                       argument forms positionally.
;;
;; The comparison family (`<` `<=` `>` `>=` `=` `not=`) expands only
;; off operand counts other than two and zero (macros.vs `compare-core`:
;; the pairwise, short-circuiting chain, and Clojure's arity 1), so
;; before applying a built-in the call asks `vs.macros/builtin-macro-form?`,
;; which answers false for a comparison at operand count 2 or 0 — a form
;; that is its own expansion, which re-analysis would expand forever.
;; Nil from here sends it on as the call it is.
;;
;; The USER-macro table is consulted FIRST: the fn-value path is
;; `ns-macro-get` (m1) then `ns-refer-macro` (m2), both applied through
;; `__vs-applyMacro`. Only the BUILT-IN arm — the fixed, closed table —
;; is NAME dispatch.
(defn lookup-macro [nm]
  (if (vs.macros/builtin-macro-name? nm) nm nil))

;; THE MACRO EDGE (model-migration Act 3, U3.1): every expansion names the definition that wrote it — a built-in's
;; expander in vs.macros (vs.macros/builtin-expander), a user macro's own `ns/name` (mx-expand) — to rt-macro-edge
;; (program-runtime), which pushes it on the dependency record THE SESSION armed for the form being analyzed, beside the
;; vars its IR reads (boot.vs ses_deps): a macro's change then recompiles exactly the forms that expanded it. MEASURED
;; before: a `defmacro` recompiled in the session flushed every cache entry (the macro epoch), and no record's `deps`
;; named a macro it expanded (`grep -l "vs.macros/" vs/records/vs.core/*/deps` -> 0 of 2,572)
(defn apply-macro [nm form]
  (do
    (rt-macro-edge (vs.macros/builtin-expander nm))
    (vs.macros/expand-by-name nm form)))

;; A LOCAL shadows a macro, or a macro-like head, of its name — Clojure's rule (sim-fixes-2 F3): `(let [ns (fn …)]
;; (ns 1))` and `(fn [binding] (binding 1))` call the local. The true special forms (Clojure's and `js*`; the reader's
;; syntax-quote is (clojure.core/syntax-quote …), UP1 D3) are never shadowed; of the analyzer's 25 special names the
;; macro-like ones (fn let loop
;; letfn ns deftype defprotocol extend-type js-await) are. Any binding form's local counts — let, fn params, loop,
;; letfn, destructuring — through the scope chain (sc-lookup). MEASURED before (945fae70, B0): `(let [ns (fn [x]
;; (inc x))] (println (ns 1)))` → V 0 0 1569 vs.jit-wasm/emit-gap; the same with `binding` → X 2 0 1569 ex-info.
(defn head-never-shadowed? [n]
  (or (= n "def") (= n "if") (= n "do") (= n "let*") (= n "fn*") (= n "loop*") (= n "recur") (= n "quote")
      (= n "var") (= n "throw") (= n "try") (= n "catch") (= n "finally") (= n "new") (= n "set!") (= n "js*")))
;; the analyzer's special forms: the emitter's SPECIAL_FORMS set (special-form?, jit_wasm.vs w5-special-form-consts)
;; less syntax-quote, which the reader spells (clojure.core/syntax-quote …) since UP1 D3 (reader.vs reader-wrap-core):
;; a bare syntax-quote is any name, and a namespace may define it — Clojure has no such special form. The set is a kept
;; template member, so it is narrowed here: MEASURED, with syntax-quote deleted from its table, gen-1 and gen-2 of this
;; corpus both read (count (vs.jit-wasm/w5-special-form-consts)) as 182 (26 names × 7), the frozen pair's body.
(defn special-form-name? [nm] (and (special-form? nm) (not (= nm "syntax-quote"))))
(defn local-head? [n scope]
  (if (nil? scope) false (not (nil? (vs.analyzer-scope/sc-lookup scope n)))))
;; F1 (EM4, 2026-10-20): a macro-like special name (not head-never-shadowed?: fn let loop letfn ns deftype defprotocol
;; extend-type js-await) is a macro in Clojure — `deftype` is one, the special form is `deftype*` — so a namespace may
;; replace it: excluded by its (:refer-clojure :exclude [n …]), the name is free to define there (check-reserved-name),
;; and a user macro registered for the head (this namespace's, or a refer's) wins it, as a def of a clojure.core
;; macro's name replaces the core's mapping in Clojure. Such a head analyzes as any other name of the namespace: the
;; user macro, else a call. MEASURED before (builder 4fdc2474, post-Branch-A): `(ns f1 (:refer-clojure :exclude
;; [deftype])) (defmacro deftype [n] …)` → `X 2 0 2849 reserved name: deftype is a special form`, rc 75; eve's 16
;; types (eve.deftype, eve.deftype-proto.macros, eve.alpha define a macro named deftype / extend-type) stop there.
(defn special-name-excluded? [ns nm]
  (and (not (nil? ns)) (special-form-name? nm) (not (head-never-shadowed? nm))
       (vs.analyzer-scope/nsc-excluded? ns nm)))
;; true once a user macro has been registered under a special form's name (mx-defmacro!): until then no head is
;; looked up in the macro table here, so a program without such a macro pays one deref per special-form head
(def mx-special-macro? (atom false))
;; An excluded name replaces the core's form once the namespace gives it a meaning of its own — a def of it or a macro
;; registered for the head (its own or a refer's) — and not before: until then the head is still the core's form. In
;; Clojure the core's expansions write clojure.core/let and never meet the exclusion; this compiler's builtin macros
;; (macros.vs or-chain, and-chain, case-core, when-let-core, if-let-core, condp-core, the clojure.test is/are …) and
;; the analyzer's own rewrites write a bare `let`, so a namespace that only excludes the name — test.check's generators,
;; (:refer-clojure :exclude [… let]), whose gen/let is the file's last form — read every one of them as a call of an
;; unbound `let`, its bindings unresolved: test_check_test.cljs WALLED at compile, `X 2 0 9921 Unable to resolve symbol:
;; map__0 in this context` (MEASURED; the fn-param destructure's let, the first such form). A program that names an
;; excluded special name it never defines is refused in Clojure; here it reads the core's form.
(defn special-head-replaced? [nm head ns]
  (and (not (head-never-shadowed? nm))
       (or (and (special-name-excluded? ns nm)
                (or (vs.analyzer-scope/nsc-defs-has? ns nm) (not (nil? (mx-macro-for-head head ns)))))
           (and @mx-special-macro? (not (nil? ns)) (not (nil? (mx-macro-for-head head ns)))))))

;; a call of a macro a namespace the core carries defines (UP1 finish unit 2: vs.macros/carried-macro? — clojure.template's
;; do-template, clojure.repl's doc dir source, clojure.pprint's with-pprint-dispatch pp formatter formatter-out): its
;; qualified name "ns/name", the head spelled qualified (its namespace through an alias) or referred bare and no local,
;; else nil. MEASURED before: (clojure.template/do-template [x y] (+ x y) 1 2) analyzed as a call, its argv's symbols
;; unresolved (c0113 c0114: `Unable to resolve symbol: x`)
(defn carried-macro-qname [h ns scope]
  (if (and (reader-symbol? h) (not (nil? ns)))
    (let [hn (reader-symbol-name h)
          hns (reader-symbol-ns h)
          q (if (nil? hns)
              (if (local-head? hn scope) nil (vs.analyzer-scope/nsc-resolve-refer ns hn))
              (let [a (vs.analyzer-scope/nsc-resolve-alias ns hns)] (str (if (nil? a) hns a) "/" hn)))]
      (if (and (not (nil? q)) (vs.macros/carried-macro? q)) q nil))
    nil))
(defn vs-analyze-macro-call [form scope ns opts]
  (do
    (let [head-name (macro-head-name form)
          um (if head-name (mx-macro-for-head (form-nth form 0) ns) nil)  ;; a user macro (UP1 D2): a local shadows it
          cq (if um nil (carried-macro-qname (form-nth form 0) ns scope))]  ;; a carried namespace's macro (UP1 finish 2)
      (cond
        ;; the user macro's expansion takes THE BREADCRUMB too (rt-loc-macro, below): the UP1 D2 × source-map collation —
        ;; D2's expansion path predates the source maps, which wrap every other expansion
        (and um (not (local-head? head-name scope)))
        (vs-analyze (rt-loc-macro (mx-expand um (auto-kw-normalize form ns)
                                             scope ns) form head-name) scope ns
                    opts)
        (not (nil? cq))
        (vs-analyze (rt-loc-macro (apply-macro cq form) form cq) scope ns opts)
        (nil? head-name) nil
        :else
        (let [m1 (ns-macro-get ns head-name)
              user-fn (if m1 m1 (ns-refer-macro ns head-name))]
          ;; re-analyze the macroexpansion via the vs-analyze SIBLING, NOT an
          ;; analyze primitive — the same rule vs-if / vs-body follow. A macro
          ;; form (cond/when/…) appearing as a do/let/loop body CHILD is
          ;; re-entered through vs-analyze-children→vs-analyze→vs-analyze-list
          ;; →here; through a primitive the expansion would cross the uni
          ;; dispatcher `tv`, boxing the expanded node's ANODE offset into a
          ;; NEGATIVE uni-handle. push-child would then store that handle into
          ;; the FORM_VEC slot, and the later fromAnode deref would read it as
          ;; a raw slab offset → getInt32(negative) → `memory access out of
          ;; bounds`. The sibling call lowers to intra-module `call <funcidx>`,
          ;; so the expansion's ANODE offset stays a RAW i32 on the wasm stack
          ;; (no tv/fv).
          ;;
          ;; THE BREADCRUMB: rt-loc-macro places an expansion the reader never placed where the macro call was, with
          ;; the macro's name (program-runtime THE SOURCE-LOCATION TABLE), so the code it compiles to maps back to the
          ;; call and says which macro wrote it; an expansion that IS a form the reader read keeps that form's place.
          (if user-fn
            (if (local-head? head-name scope)
              nil
              (vs-analyze (rt-loc-macro (__vs-applyMacro user-fn
                                                         (auto-kw-normalize form
                                                                            ns))
                                        form head-name) scope ns opts))
            (let [bn (lookup-macro head-name)]
              (if bn
                (if (and (vs.macros/builtin-macro-form? bn form)
                         (not (local-head? head-name scope)))
                  (if (def-meta-macro? bn)
                    (vs-analyze-expansion bn form scope ns opts head-name)  ;; with a defn's / declare's var metadata pending (UP1 A5)
                    (do
                      ;; a defrecord's name marked `--vs-record/<T>`: the deftype it writes builds records (deftype-kind,
                      ;; UP1 finish unit 5)
                      (if (and (= head-name "defrecord") (> (form-count form) 1)
                               (reader-symbol? (form-nth form 1)))
                        (vs.analyzer-scope/nsc-add-def! ns
                                                        (str "--vs-record/"
                                                             (reader-symbol-name
                                                               (form-nth form 1))))
                        nil)
                      ;; with-redefs' targets marked: a call of one reads its var (WITH-REDEFS, UP1 finish unit 6)
                      (if (and (= head-name "with-redefs")
                               (> (form-count form) 1)
                               (form-vector? (form-nth form 1)))
                        (let [b (form-nth form 1)
                              n (form-count b)]
                          (loop [i 0]
                            (if (< i n)
                              (do
                                (if (reader-symbol? (form-nth b i))
                                  (mark-redef-vars! ns
                                                    (make-list (accumulator-2 (reader-symbol
                                                                                "var")
                                                                              (form-nth
                                                                                b
                                                                                i))))
                                  nil)
                                (recur (+ i 2)))
                              nil)))
                        nil)
                      ;; a case's constants are data the macro reads: their ::k resolved first (UP1 finish unit 4)
                      (vs-analyze (rt-loc-macro (apply-macro bn
                                                             (if (= head-name
                                                                    "case")
                                                               (auto-kw-normalize form ns)
                                                               form)) form
                                                head-name) scope ns opts)))
                  nil)
                nil))))))))

;; ══ REGION 5 — errors & host ════════════════════════════════════
;; throw, try, new, js*, js-await, case, ns.
;;
;; Each body owns the dispatch (routed by form name), the shape checks,
;; the control flow, and the child-analysis recursion (through the
;; vs-analyze siblings); node construction, intern, scope ops, and
;; `parseNsForm` ride `__vs-*` primitives.

;; (throw expr) → {op:'throw', expr}. The single child rides
;; child-opts(opts,1) (the ONLY form in this region that does; the rest
;; pass opts straight through).
(defn vs-throw [form scope ns opts]
  (make-throw-node (vs-analyze (form-nth form 1)
                              scope ns (vs-child-opts opts 1))))

;; (try body* (catch T e cbody*)* (finally fbody*)?) → {op:'try', body,
;; catches, finally}. Walks the clauses: catch opens a child scope and
;; binds the exception (name 'e' / slot from '__e' when the binder is
;; absent — that asymmetry is deliberate); finally and ordinary body
;; forms accumulate in order. do-wrap collapses a single-form body to
;; that form, else wraps {op:'do'}.
;;
;; ACCUMULATORS. `body` and `catches` are reader-accum accumulators, like
;; every other children producer here (vs-analyze-vector / -map / -set,
;; vs-let-bind!, vs-letfn, vs-fn-params!, vs-fn, host-new), and `catches`
;; reaches make-try-node through `form-vec`. The emit side relies on it:
;; jit_wasm.vs reads "catches is the mkFormVec-wrapped vs-try accumulator
;; … pushed RAW (0x7f)".
;;
;; WHY THE PUSH MUST PRESERVE OFFSETS (measured). A generic array push
;; `fv`-decodes its child: an inline-emitted `make-catch-node` ANODE OFFSET
;; becomes a plain JS node object, so the accumulator goes MIXED, and a
;; children list built from it is not all-offset. The ANODE_TRY `catches`
;; slot is a `children` slot, which `w5-emit-as … 0x7f` lowers with the
;; INLINE @+16 unbox (`w5-uni-unbox-i32`) — so with a bare NEGATIVE
;; handle there the emitted `i32.load` addressed `handle + 16` ≈ 4.29 GB
;; and trapped:
;;   make-form-vector a0=-16101 -> r=-16116 (0xffffc10c), r+16=4294951196,
;;   memLen=111214592  ⇒  vs1.wasm `vs.analyzer/vs-try`.
;; `(try 1 (finally 2))` (an EMPTY catches list) was unaffected, while
;; every catch form, including an empty-body catch, trapped.
;; `reader-accum-push` keeps the accumulator all-offset.
;;
;; `do-wrap` needs nothing special for `body`: its `js-number?`
;; discriminant has a NEGATIVE-handle arm, and `analyze-tail` already
;; hands it a reader-accum accumulator for every catch body and every
;; `finally` leg.
;;
;; the all-offsets check is vacuously true.
(defn vs-try [form scope ns opts]
  (let [m (try-refusal form scope ns)]
    (if m
      (vs-analyze (ns-op-throw "java.lang.IllegalArgumentException" m) scope ns opts)
      (vs-try-core form scope ns opts))))
(defn vs-try-core [form scope ns opts]
  (if (try-check! form)
    (vs-analyze (try-dispatch-form form scope ns) scope ns opts)
    (let [body    (reader-accum-new)
          catches (reader-accum-new)
          n       (form-count form)
          ;; the body, the catches and the finally are analyzed in TRY scopes: a recur in them whose loop or fn lies
          ;; beyond the try is refused with Clojure's message (recur-validate; UP1 A3) — the body's "Cannot recur
          ;; across try" when the try has a catch or a finally, every other "Can only recur from tail position"
          scope   (vs.analyzer-scope/sc-try-child scope (if (try-has-clause? form) 2 3))]
      (loop [i 1 fin nil]
        (if (>= i n)
          (make-try-node (do-wrap body) (form-vec catches) fin)
          (let [f (form-nth form i)]
            (if (and (form-list? f) (reader-symbol? (form-nth f 0)))
              (let [h (reader-symbol-name (form-nth f 0))]
                (cond
                  (= h "catch")
                  (let [exType   (form-nth f 1)
                        bindSym  (form-nth f 2)
                        cScope   (vs.analyzer-scope/sc-try-child scope 3)
                        bindName (if (reader-symbol? bindSym) (reader-symbol-name bindSym) "e")
                        bindSlot (if (reader-symbol? bindSym)
                                   (scope-bind-catch cScope (reader-symbol-name bindSym))
                                   (scope-bind-catch cScope "__e"))
                        cType    (cond
                                   (reader-keyword? exType) (name exType)   ;; core `name` (keyword object / slab / keyword string)
                                   (reader-symbol? exType)     (reader-symbol-name exType)
                                   :else "default")
                        cBody    (analyze-tail f 3 cScope ns opts)]
                    ;; push the catch node onto the offset-preserving
                    ;; accumulator (a decoding array push would mix a JS
                    ;; object into the children list). See the vs-try header.
                    (reader-accum-push catches
                      (make-catch-node cType bindName bindSlot (do-wrap cBody)))
                    (recur (inc i) fin))

                  (= h "finally")
                  (recur (inc i) (do-wrap (analyze-tail f 1 (vs.analyzer-scope/sc-try-child scope 3) ns opts)))

                  :else
                  (do (reader-accum-push body (vs-analyze f scope ns opts))
                      (recur (inc i) fin))))
              (do (reader-accum-push body (vs-analyze f scope ns opts))
                  (recur (inc i) fin)))))))))

;; (new C args*) → {op:'new', class, args}. class is the qualified-or-bare
;; symbol name, else String(form[1]); symNs returns nil (not "") for the
;; bare case so the VS truthiness matches JS.
(defn vs-new [form scope ns opts]
  (let [classSym (form-nth form 1)
        leg      (if (reader-symbol? classSym) (leg-class (reader-symbol-ns classSym) (reader-symbol-name classSym) ns) nil)
        jc       (if (and (nil? leg) (reader-symbol? classSym) (nil? (reader-symbol-ns classSym)))
                   (java-class-symbol ns (reader-symbol-name classSym))
                   nil)]
    (cond
      leg (leg-new leg form 2 scope ns opts)                 ;; a deftype / js/Error (leg-class)
      jc  (java-call-node "vs.interop/construct" (vs-analyze jc scope ns opts) form 2 scope ns opts)   ;; a class
      :else (host-new form scope ns opts))))
(defn host-new [form scope ns opts]
  ;; `(new js/C …)` in a user namespace of a class the leg does not lower is refused, as `(js/C. …)` is (L15 C3)
  (when (and (reader-symbol? (form-nth form 1)) (= (reader-symbol-ns (form-nth form 1)) "js") (java-lowering? ns))
    (vs-compile-error! (str "Unable to resolve symbol: js/" (reader-symbol-name (form-nth form 1)) ". in this context")))
  (let [classSym  (form-nth form 1)
        className (if (reader-symbol? classSym)
                    (if (reader-symbol-ns classSym)
                      (str (reader-symbol-ns classSym) "/" (reader-symbol-name classSym))
                      (reader-symbol-name classSym))
                    (to-string classSym))
        ;; collect the ctor args on the offset-preserving reader-accum
        ;; accumulator + form-vec (plain opts, from index 2), so the args
        ;; operand reaches make-new-node as a slab FORM_VEC → the native
        ;; ANODE_NEW ac2 arm when the analyzer runs as wasm. A JS-array
        ;; HANDLE here would cross tv instead.
        ;;
        n         (form-count form)
        args      (reader-accum-new)]
    (loop [i 2]
      (if (< i n)
        (do (reader-accum-push args (vs-analyze (form-nth form i) scope ns opts))
            (recur (+ i 1)))
        (make-new-node className (form-vec args))))))

;; (ns name clauses*) → {op:'ns', name, context}. An ns form whose context
;; holds :require-wasm / :require-wit modules analyzes to `(do <ns> <binding>…)`:
;; each module's bindings, analyzed in the module's own namespace
;; (vs-foreign-nodes, THE FOREIGN MODULES). The driver threads the context
;; parse-ns-form answered for this form as `ns` (boot.vs analyze_threaded), so
;; the bound names recorded on its modules reach every later form; any other
;; caller's `ns` (another namespace) leaves the fresh parse's context to it.
;; A top-level `do` is unrolled by the emit stage (boot.vs e4_emit) and by the
;; link's name marks (program-runtime premark).
;;
;; The ns-form parse is NATIVE: `vs.analyzer-scope/parse-ns-form` is a
;; member call compiled in-module, and a nil from it throws "Expected (ns
;; ...) form" through `host-throw-error` (the spelling every other throw in
;; this file uses — see vs-unported-throw). `make-ns-node` is the in-module
;; ANODE_NS ctor (intern.vs).
(defn parse-ns-form [form]
  (let [ctx (vs.analyzer-scope/parse-ns-form form)]
    (if (nil? ctx)
      (host-throw-error "Expected (ns ...) form")
      ctx)))

;; A `:require` spec that names a JavaScript module — a string head `["my-npm-pkg" :as p]`, `^:js`, `^{:npm/version …}` —
;; has no meaning on this runtime: there is no JavaScript host (vs/docs/architecture.md "What is not here"; CLAUDE.md
;; rule 16; the RAM-07 ruling, under which the reader placed the npm / URL half of RAM-06). parse-require records the
;; module (nsc-add-js-module!); the program compiles, and the ns form's load raises, naming the module, as every other
;; require error of a static unit does (ns-op-throw: FileNotFoundException, IllegalStateException). The language's own
;; namespaces (vs.*) are left alone. L11 C20.
(defn js-module-refusal [ctx]
  (let [l (vs.analyzer-scope/nsc-js-modules ctx)]
    (if (if (string-starts-with? (vs.analyzer-scope/nsc-name ctx) "vs.") false (> (vs.analyzer-scope/nsmod-count l) 0))
      (ns-op-throw "java.lang.UnsupportedOperationException"
                   (str "No JavaScript host on this runtime: "
                        (vs.analyzer-scope/nsmod-ns (vs.analyzer-scope/nsmod-at l 0)) " (vs/docs/architecture.md)"))
      nil)))
(defn vs-ns [form scope ns opts]
  (let [ctx (parse-ns-form form)
        node (make-ns-node ctx)
        tctx (if (= (vs.analyzer-scope/nsc-name ns) (vs.analyzer-scope/nsc-name ctx)) ns ctx)]
    ;; a static unit's namespaces by name (UP1 C2, vs.analyzer-scope ns-registry): in-ns back to this one, a require of
    ;; it, a `use` / `:refer :all` of it find the threaded context — its aliases, refers and defs
    (if (opt-allow-unresolved opts) (vs.analyzer-scope/nsc-register! tctx) nil)
    (let [lf (if (opt-allow-unresolved opts) (ns-load-form (vs.analyzer-scope/nsc-name tctx) tctx) nil)   ;; THE LOAD NAMESPACE
          node1 (if (nil? lf) node (make-do-node (form-vec (accumulator-2 node (vs-analyze lf scope tctx opts)))))
          jr (if (opt-allow-unresolved opts) (js-module-refusal tctx) nil)                                  ;; a JS module: refused
          node2 (if (nil? jr) node1 (make-do-node (form-vec (accumulator-2 node1 (vs-analyze jr scope tctx opts)))))]
      (if (= 0 (+ (vs.analyzer-scope/nsmod-count (vs.analyzer-scope/nsc-wasm-modules tctx))
                  (vs.analyzer-scope/nsmod-count (vs.analyzer-scope/nsc-wit-modules tctx))))
        node2
        (make-do-node (form-vec (vs-foreign-nodes node2 tctx scope opts)))))))

;; (js* template args*) → {op:'js*', template, args}. The template
;; (form[1]) is carried VERBATIM, never analyzed.
(defn vs-js* [form scope ns opts]
  (make-js-star-node (form-nth form 1)
                 (form-vec (analyze-tail form 2 scope ns opts))))

;; (js-await expr) → {op:'js-await', expr}.
(defn vs-js-await [form scope ns opts]
  (make-js-await-node (vs-analyze (form-nth form 1) scope ns opts)))

;; (case expr v r ... default?) lowered to a nested if/= chain — NO new
;; IR node. DORMANT in the live path: `case` is a built-in MACRO
;; (vs.macros), not a special form, so vs-analyze-list never routes it
;; here (vs-dispatch-special has no "case" row); vs-case is reachable
;; only by a direct call. The nested-if fold is case-build; the
;; clause-collection walk (the real parse) stays here.
(defn vs-case [form scope ns opts]
  (let [expr    (vs-analyze (form-nth form 1) scope ns opts)
        n       (form-count form)
        clauses (reader-accum-new)]
    (loop [i 2 dflt nil]
      (if (>= i n)
        (case-build expr clauses (if dflt dflt (make-literal-node nil)))
        (if (= i (- n 1))
          (recur n (vs-analyze (form-nth form i) scope ns opts))
          (let [testVal (vs-analyze (form-nth form i) scope ns opts)
                then    (vs-analyze (form-nth form (inc i)) scope ns opts)]
            (reader-accum-push clauses (clause-pair testVal then))
            (recur (+ i 2) dflt)))))))

;; ══ REGION 6 — types & protocols on the native target ════════════
;; defprotocol / deftype / extend-type LOWER to ordinary .vs through the
;; macros.vs expanders (`expand-defprotocol-leg` / `expand-deftype-leg` /
;; `expand-extend-type-leg`, the design note above them) and are
;; analyzed as the forms they expand to: an atom registry, map-shaped
;; instances, and one dispatch defn per protocol method. There is no
;; runtime-object registry (`$.defprotocol` / `$.deftype` /
;; `$.extend_type`). A bad-shape form returns nil → the canonical error.

(defn vs-defprotocol [form scope ns opts]
  ;; the native lowering (macros.vs expand-defprotocol-leg) — an atom
  ;; registry and one dispatch defn per method, analyzed as ordinary
  ;; forms.
  ;;
  (let [name-sym (js-nth form 1)]
    (if (not (reader-symbol? name-sym))
      nil
      (let [proto-name (reader-symbol-name name-sym)]
        (vs-analyze (vs.macros/expand-defprotocol-leg (str (vs.analyzer-scope/nsc-name ns) "/" proto-name) proto-name form)
                    scope ns opts)))))

;; the type mark a deftype's instances carry (program-runtime $typed_kind, UP1 finish unit 5): 1 when a defrecord
;; wrote the deftype (vs-analyze-macro-call marks the name `--vs-record/<T>` in the ns as it expands one), else 2
(defn deftype-kind [ns type-name]
  (if (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-record/" type-name)) 1 2))
;; the names (a vector of strings) of a deftype field vector's ^:mutable fields — the native leg's mutable
;; fields (G3), held in cells like the CLJS leg holds its set!-evidenced fields. The mark reads through
;; reader-symbol-meta / vs.analyzer-scope/meta-get, the same rep num-ret-conv reads "tag" from.
(defn native-mutable-fields [field-vec]
  (let [n (form-count field-vec)]
    (loop [i 0 acc (reader-accum-new)]
      (if (< i n)
        (let [f (form-nth field-vec i)
              m (if (reader-symbol? f) (reader-symbol-meta f) nil)]
          (recur (+ i 1)
                 ;; Clojure's two spellings (the deftype docstring: "fields can be qualified with the metadata
                 ;; :volatile-mutable true or :unsynchronized-mutable true, at which point (set! afield aval) will be
                 ;; supported in method bodies") and ClojureScript's / VSv1's `:mutable` (L11 C6)
                 (if (and m (or (vs.analyzer-scope/meta-get m "mutable")
                                (vs.analyzer-scope/meta-get m "volatile-mutable")
                                (vs.analyzer-scope/meta-get m "unsynchronized-mutable")))
                   (reader-accum-push acc (reader-symbol-name f))
                   acc)))
        (make-vector acc)))))

;; the layout hint of each field of a deftype field vector — "int32" | "float64" | "boolean" | "ref" | "" — as a vector of
;; strings, one per symbol field (the order macros.vs -leg-field-names reads): VSv1's fixed-layout field types
;; (core.js:4388@1b37d45e ":int32 — 4 bytes"; eve slab_struct.js types 1 int32, 2 float64, 3 boolean, 4 ref). L11 C11.
(defn native-field-hints [field-vec]
  (let [n (form-count field-vec)]
    (loop [i 0
           acc (reader-accum-new)]
      (if (< i n)
        (let [f (form-nth field-vec i)
              m (if (reader-symbol? f) (reader-symbol-meta f) nil)
              tag (if m (vs.analyzer-scope/meta-get m "tag") nil)
              tn (cond
                   (reader-symbol? tag) (reader-symbol-name tag)
                   (js-string? tag) tag
                   :else nil)]
          (recur (+ i 1)
                 (if (reader-symbol? f)
                   (reader-accum-push acc
                                      (cond
                                        (= tn "long") "int64"
                                        (= tn "double") "float64"
                                        (and m
                                             (vs.analyzer-scope/meta-get m
                                                                         "int32"))
                                        "int32"
                                        (and m
                                             (vs.analyzer-scope/meta-get m
                                                                         "float64"))
                                        "float64"
                                        (and m
                                             (vs.analyzer-scope/meta-get m
                                                                         "boolean"))
                                        "boolean"
                                        (and m
                                             (vs.analyzer-scope/meta-get m "ref"))
                                        "ref" :else
                                        ""))
                   acc)))
        (make-vector acc)))))

;; ── L20 (HOT-2): THE FIELD TABLE ──
;; Every field of every struct deftype this compile has analyzed (macros.vs -leg-slab?: a native deftype with no ^:mutable
;; field), as (name lid ak ns) entries — the field's layout id and offset·8+code (macros.vs -leg-layout) — a list form in an
;; atom, mx-table's pattern, the newest last. `(.-f x)` of a field a struct deftype of this ns holds reads it in place
;; against the newest two layouts that hold it (prop-get-node; vs.core/rt-field, rt-field2), `get`'s answer otherwise —
;; what it compiled to before (MEASURED: 1.8 µs a read, `(get x :f)` through the struct genus's hook).
(def leg-fields (atom nil))
(defn leg-field-names [field-vec]
  (let [n (form-count field-vec)]
    (loop [i 0 acc (reader-accum-new)]
      (if (< i n)
        (let [f (form-nth field-vec i)]
          (recur (+ i 1) (if (reader-symbol? f) (reader-accum-push acc (reader-symbol-name f)) acc)))
        (make-vector acc)))))
(defn leg-fields-add! [nsn qname names hints]
  (let [lay (vs.macros/-leg-layout qname names hints)
        lid (form-nth lay 0)
        aks (form-nth lay 1)
        n (form-count names)
        cur (deref leg-fields)
        a0 (if (nil? cur) (reader-accum-new) (mx-acc-from cur 0 (form-count cur)))]
    (reset! leg-fields
      (make-list (loop [i 0 a a0]
                   (if (< i n)
                     (recur (+ i 1) (reader-accum-push a (make-list (accumulator-4 (form-nth names i) lid (form-nth aks i) nsn))))
                     a))))
    nil))
;; the layouts of field k among ns nsn's struct types, newest first, at most two distinct: a vector form [lid ak …], nil
(defn leg-field-cands [k nsn]
  (let [cur (deref leg-fields)]
    (if (nil? cur)
      nil
      (loop [i (- (form-count cur) 1) acc (reader-accum-new) m 0 l1 nil]
        (if (or (< i 0) (= m 2))
          (if (= m 0) nil (make-vector acc))
          (let [e (form-nth cur i)]
            (if (and (= (form-nth e 0) k) (= (form-nth e 3) nsn) (not (= (form-nth e 1) l1)))
              (recur (- i 1) (reader-accum-push (reader-accum-push acc (form-nth e 1)) (form-nth e 2)) (+ m 1) (form-nth e 1))
              (recur (- i 1) acc m l1))))))))

(defn vs-deftype [form scope ns opts]
  ;; the native lowering (macros.vs expand-deftype-leg) — the type's key,
  ;; a map-building `T--vs-new`, `->T`, and an extend-type for inline
  ;; impls. Each field name is noted in the ns (`--vs-field/<name>`) for
  ;; the property rule (prop-get-node).
  (let [name-sym (js-nth form 1)]
    (if (not (reader-symbol? name-sym))
      nil
      (let [type-name (reader-symbol-name name-sym)
            field-vec (js-nth form 2)]
        (if (not (form-vector? field-vec))
          nil
          (let [n (form-count field-vec)]
            (loop [i 0]
              (when (< i n)
                (let [f (form-nth field-vec i)]
                  (when (reader-symbol? f)
                    (vs.analyzer-scope/nsc-add-def! ns (str "--vs-field/" (reader-symbol-name f)))))
                (recur (inc i))))
            ;; its field count, for leg-new: a record's (T. f … m e) is its T--vs-new-ext
            (vs.analyzer-scope/nsc-add-def! ns (str "--vs-new-arity/" type-name "/" n))
            ;; in the CLJS dialect, ^:mutable fields or a host block (Object, a cljs.core protocol): cells, and the
            ;; type registered with vs.cljs (cljs-deftype-form, CLJS INTEROP at the end of this file); else a Java
            ;; block (Object, an interface): the protocol blocks as before, and the type registered with vs.interop
            ;; (java-deftype-form, "JAVA METHOD BLOCKS" at the end of this file); else the native leg, whose
            ;; ^:mutable fields are held in cells too (G3)
            (let [kind (deftype-kind ns type-name)
                  ;; a defrecord's fields keep value semantics: only a deftype's ^:mutable fields become cells
                  mut (if (= kind 2) (native-mutable-fields field-vec) (make-vector (reader-accum-new)))]
              ;; note them for the analyzer's cell rules (native-cell-local)
              (loop [j 0]
                (when (< j (form-count mut))
                  (vs.analyzer-scope/nsc-add-def! ns (str "--vs-nativemut/" (form-nth mut j)))
                  (recur (+ j 1))))
              (if (and (cljs-lowering? ns) (cljs-type-form? form ns))
                (do
                  ;; the CLJS leg's cells hold the fields a method set!s (cljs-mutable-fields), marked or not: noted like
                  ;; the native leg's, so `(.-f t)` and `(set! (.-f t) v)` read and write through the cell (L11 C8)
                  (let [cm (cljs-mutable-fields form)]
                    (loop [j 0]
                      (when (< j (form-count cm))
                        (vs.analyzer-scope/nsc-add-def! ns (str "--vs-nativemut/" (form-nth cm j)))
                        (recur (+ j 1)))))
                  (vs-analyze (cljs-deftype-form form type-name ns) scope ns opts))
              (if (java-type-part form 3 ns 3)
                (do (vs.analyzer-scope/nsc-add-def! ns "--vs-java")
                    (when (and (= kind 2) (= (form-count mut) 0))
                      (leg-fields-add! (vs.analyzer-scope/nsc-name ns) (str (vs.analyzer-scope/nsc-name ns) "/" type-name)
                                       (leg-field-names field-vec) (make-vector (reader-accum-new))))
                    (vs-analyze (java-deftype-form form type-name ns mut) scope ns opts))
                (do
                  (when (and (= kind 2) (= (form-count mut) 0))
                    (leg-fields-add! (vs.analyzer-scope/nsc-name ns) (str (vs.analyzer-scope/nsc-name ns) "/" type-name)
                                     (leg-field-names field-vec) (native-field-hints field-vec)))
                  (vs-analyze (vs.macros/expand-deftype-leg-kh (str (vs.analyzer-scope/nsc-name ns) "/" type-name) type-name form
                                                               mut kind (native-field-hints field-vec))
                              scope ns opts)))))))))))

;; ── extend-type ─────────────────────────────────────────────────
(defn leg-builtin-key [k] (if (or (= k "object") (= k "default")) "default" k))
;; the extend-type type spec as a type-key FORM: a deftype of this ns is its own
;; symbol (its var holds the key string), as is a qualified symbol (another ns's deftype); js/X and a
;; bare built-in name are the key string of the value's kind (`js-type-key`: String -> "string"…);
;; Object / default / a non-symbol spec are "default", and a nil spec is nil's own
;; key "nil", Clojure's `(extend-type nil P …)` (MEASURED: mapping it to "default" defined the default impl).
(defn leg-type-key [type-spec ns]
  (if (reader-symbol? type-spec)
    (let [ts-ns (reader-symbol-ns type-spec)
          ts-name (reader-symbol-name type-spec)
          ck (cljs-class-key ts-ns ts-name ns)]          ;; CLJS INTEROP (end of file): cljs.core's classes, js/RegExp
      (cond
        ck ck
        (= ts-ns "js") (leg-builtin-key (js-type-key ts-name))
        ts-ns type-spec
        (vs.analyzer-scope/nsc-defs-has? ns (str ts-name "--vs-new")) type-spec
        ;; CLJS: a var of this ns holding a class (cljs-ajax's (extend-type xmlhttprequest AjaxImpl …), the var bound to
        ;; goog/global.XMLHttpRequest) keys its impls by that class's key, read at run time
        (and (cljs-lowering? ns) (vs.analyzer-scope/nsc-defs-has? ns ts-name))
          (make-list (accumulator-2 (cljs-sym "class-key") type-spec))
        :else (let [d (dotted-type-key ts-name)] (if (nil? d) (leg-builtin-key (js-type-key ts-name)) d))))
    (if (nil? type-spec) "nil" "default")))
;; a program's record / deftype named by its class, a.b.T → its key "a.b/T" (the namespace demunged, _ to -), as its
;; instances carry it; nil for a host class (java… clojure.lang… js…) or an undotted name. UP1 finish unit 5: MEASURED
;; before, (extend-protocol P fqx.a.Box …) keyed "box" (c6043)
(defn dotted-type-key [n]
  (let [k (string-length n)
        i (loop [j (- k 1)] (if (< j 1) -1 (if (= (subs n j (+ j 1)) ".") j (recur (- j 1)))))]
    (if (< i 1)
      nil
      (let [pkg (subs n 0 i)]
        (if (or (string-starts-with? pkg "java") (string-starts-with? pkg "clojure.lang") (string-starts-with? pkg "js"))
          nil
          (str (underscores-to-dashes pkg) "/" (subs n (+ i 1) k)))))))
(defn underscores-to-dashes [s]
  (let [n (string-length s)]
    (loop [i 0 out ""]
      (if (< i n)
        (let [c (subs s i (+ i 1))] (recur (+ i 1) (str out (if (= c "_") "-" c))))
        out))))

(defn vs-extend-type [form scope ns opts]
  ;; the native lowering (macros.vs expand-extend-type-leg*) — one swap!
  ;; per method into the protocol's atom; clojure.core's protocol (core-protocol-sym?) through vs.core instead.
  (vs-analyze (vs.macros/expand-extend-type-leg* (leg-type-key (js-nth form 1) ns) form
                                                 (fn [p] (core-protocol-sym? p scope ns)))
              scope ns opts))

;; ══ REGION 7 — reserved (scope-module integration) ══════════════
;; The scope module lives in ITS OWN file (analyzer_scope.vs, ns
;; vs.analyzer-scope). This region exists only for thin glue between
;; the two; it is empty.

;; ══ the dispatch spine ═══════════════════════════════════════════
;;
;; The analog of ir.vs's vs-emit-ir-inner: vs-analyze is the SINGLE .vs
;; entry, and the target every recursion (vs-analyze-child /
;; vs-analyze-children / analyze-tail / vs-analyze-all / the fn-arity
;; body) re-enters. It holds the form-kind dispatch (vs-analyze), the
;; list head dispatch (vs-analyze-list), and the special-form switch
;; (vs-dispatch-special), calling the REGION 1-6 bodies IN-FRAME and
;; recursing through ITSELF. Node construction stays on the `__vs-*`
;; primitives.
;;
;; The (.. obj …) threading sugar expands to nested method calls (dots-form, the Java lowering's).
;; The WIT/WASM (ns …) synthesis has its own entry (REGION 8). let/let*
;; destructuring is carried (vs-let-bind!); fn-param destructuring rides
;; expand-destructure + a synthetic (let …) re-analyzed in .vs.

;; vs-dispatch-special — the special-form switch. A nil from a body
;; (malformed input / unsupported binding shape) becomes
;; vs-unported-throw. `case` is intentionally absent — it is a macro,
;; not a special form, so vs-analyze-list never routes it here (vs-case
;; is reachable by direct call only).
;;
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

;; ══ the constructor and property forms the native target lowers ═══════════════════════════════════
;; `(T. a …)` / `(new T a …)` of a deftype of this ns → `(T--vs-new a …)` (macros.vs expand-deftype-leg);
;; three JS host classes, computation wearing a host API (vs/CLAUDE.md: native .vs, never an import), are .vs here:
;;   `(js/Error. msg)` → `(ex-info msg {})` — the error value this target throws and catches (MEASURED
;;     `(throw (js/Error. "boom"))` traps `LEG!h.n1` in a linked program; `(throw (ex-info "boom" {}))`
;;     is caught with its message); the TypeError and RangeError classes of the same namespace are read as
;;     that Error (left to the host `new`, each tripped `host.construct-1`, uncatchable — MEASURED by UP1).
;;     This serves a PROGRAM's spelling: inside vs.core the lowered `ex-info` links to `TRIP!ex-info` (a
;;     program reaches it through the program row `program/prog:ex-info/2`, vs.core's own code does not), so
;;     vs.core's own raises throw their message instead (see `coll-nth-oob`);
;;   a Date here is its EPOCH MILLIS: `(js/Date.)` → `(System/currentTimeMillis)`; `(js/Date. x)`
;;     → x when x is a number, UTC ISO-8601 text parsed to millis, anything else a throw (macros.vs
;;     expand-js-date-leg);
;;   `(js/URL. s)` → the parsed field map (macros.vs expand-js-url-leg).
;; Else nil: the host `new` stays.
(defn leg-class [sns c ns]
  (cond
    (and (nil? sns) (vs.analyzer-scope/nsc-defs-has? ns (str c "--vs-new"))) c
    (and (= sns "js") (or (= c "Error") (= c "TypeError") (= c "RangeError") (= c "Date") (= c "URL")))
      (str "js/" (if (or (= c "TypeError") (= c "RangeError")) "Error" c))
    :else nil))
;; (no method interop here: a member that calls h.c0-2 is dropped by THE LINK's DROP_HC rule and keeps
;; the template's body — a new member has none, so it would not exist: MEASURED, a gen-1 with the
;; `.endsWith` / `.slice` spelling tripped `X 2 0 1745 vs.analyzer/leg-ctor-name` on every program)
(defn leg-ctor-name [head ns]       ;; the head `T.` / `js/Error.` of a constructor call the leg lowers
  (let [nm (reader-symbol-name head)
        n  (string-length nm)]
    (if (and (> n 1) (string-ends-with? nm ".") (not (string-starts-with? nm ".")))
      (leg-class (reader-symbol-ns head) (subs nm 0 (- n 1)) ns)
      nil)))
(defn leg-new [cname form start scope ns opts]
  (let [arg? (> (form-count form) start)]
    (cond
      ;; a Date is its epoch millis: no constructor of fields (L15 C13; MEASURED before: `(js/Date. 2026 9 11)` answered
      ;; 2026, the extra arguments dropped)
      (and (= cname "js/Date") (> (form-count form) (+ start 1)))
        (vs-compile-error! "js/Date. takes 0 or 1 argument: a Date is its epoch millis")
      (and (= cname "js/Date") (not arg?))
        (make-call-node (make-var-node (__vs-internId "System/currentTimeMillis") "System/currentTimeMillis")
                     (form-vec (reader-accum-new)))
      (= cname "js/Date") (vs-analyze (vs.macros/expand-js-date-leg (form-nth form start)) scope ns opts)
      (= cname "js/URL") (vs-analyze (vs.macros/expand-js-url-leg (form-nth form start)) scope ns opts)
      :else
        (vs-analyze
          (if (= cname "js/Error")
            (make-list (accumulator-3 (reader-symbol "ex-info")
                                     (if arg? (form-nth form start) "")
                                     (make-list (accumulator-1 (reader-symbol "hash-map")))))
            (make-list (__vs-jsConcat (accumulator-1 (reader-symbol (str cname (leg-new-suffix cname form start ns))))
                                      (form-slice form start))))
          scope ns opts))))
;; a record's constructor of its fields, __meta and __extmap (Clojure's 2 + n-ary one, c6301) is its own one-arity defn,
;; T--vs-new-ext (macros.vs expand-deftype-leg-k*): a call of the record's field count + 2 args takes it
(defn leg-new-suffix [cname form start ns]
  (if (and (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-record/" cname))
           (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-new-arity/" cname "/" (- (form-count form) start 2))))
    "--vs-new-ext"
    "--vs-new"))

;; the property names the native target's host property read (`h.g`) serves besides the
;; `_`-prefixed builder slots (the bake's 'h.g' table: 114 names, these 56 plus 58 beginning `_`),
;; drawn from the corpus's own `.-` sites.
(defn host-get-served? [k]
  (or (string-starts-with? k "_")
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
(defn prop-get-node [k tform scope ns opts]
  (cond
    ;; a field this namespace declares ^:mutable (any of the three spellings) holds its value in a CELL
    ;; (vs.core/prog-h-field-cell): `(.-f t)` answers the field's current VALUE, never the cell (L11 C7, C8) — VSv1's
    ;; per-field getter (runtime.js:6570-6578@1b37d45e), ClojureScript's property read. A non-instance target answers
    ;; nil, as `get` does (a name that is a field of one deftype of this ns and a property of a host value is read
    ;; through the instance rule below, which keeps its interop arm)
    (and (not (= k "__extmap")) (not (= k "__meta"))
         (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-nativemut/" k)))
      (vs-analyze (make-list (accumulator-3 (vs.reader-host/sym "prog-h-field-get" "vs.core") tform (reader-keyword k)))
                  scope ns opts)
    ;; a record's __extmap (its keys past the declared fields, nil when none) and __meta (UP1 finish unit 5, c6303)
    (= k "__extmap")
      (vs-analyze (make-list (accumulator-2 (vs.reader-host/sym "prog-h-rec-extmap" "vs.core") tform)) scope ns opts)
    (= k "__meta")
      (vs-analyze (make-list (accumulator-2 (reader-symbol "meta") tform)) scope ns opts)
    ;; L20 (HOT-2): a field of a struct deftype of this ns (THE FIELD TABLE): read in place against its layouts, `get`'s
    ;; answer for any other value (the arm below's)
    (and (not (host-get-served? k)) (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-field/" k))
         (not (nil? (leg-field-cands k (vs.analyzer-scope/nsc-name ns)))))
      (let [c (leg-field-cands k (vs.analyzer-scope/nsc-name ns))]
        (vs-analyze
          (if (= (form-count c) 2)
            (make-list (accumulator-5 (vs.reader-host/sym "rt-field" "vs.core") tform (form-nth c 0) (form-nth c 1) (reader-keyword k)))
            (make-list (accumulator-7 (vs.reader-host/sym "rt-field2" "vs.core") tform (form-nth c 0) (form-nth c 1)
                                      (form-nth c 2) (form-nth c 3) (reader-keyword k))))
          scope ns opts))
    ;; a var's member surface (UP1 host-surface, c0307 c0308): a var's public fields are ns and sym. "ns" is a
    ;; host-get-served name, so (.-ns v) fell to the h.g host read below, whose arms decline a var to nil; an
    ;; unserved name fell to (get t :k), which answered nil for a member a var does not have, where Clojure's
    ;; reflector throws "No matching field found". Under a var? guard a var reads ns/sym through get (the get
    ;; path's var arm) and any other name is prog-h-var-field-miss!'s throw; a non-var keeps the lowering it
    ;; has today, arm for arm. A compound target is bound once first (the :else arm's shape), so the guard
    ;; never evaluates it twice.
    (and (or (= k "ns") (not (host-get-served? k))) (not (reader-symbol? tform)))
      (vs-analyze (make-list (accumulator-3 (reader-symbol "let")
                                            (make-vector (accumulator-2 (reader-symbol "o__") tform))
                                            (make-list (accumulator-2 (reader-symbol (str ".-" k)) (reader-symbol "o__")))))
                  scope ns opts)
    (and (or (= k "ns") (not (host-get-served? k))) (reader-symbol? tform))
      (make-if-node (vs-analyze (make-list (accumulator-2 (vs.reader-host/sym "rt-var?" "vs.core") tform)) scope ns opts)
                    (if (or (= k "ns") (= k "sym"))
                      (make-call-node (make-var-node (__vs-internId "get") "get")
                                      (form-vec (accumulator-2 (vs-analyze-child tform scope ns opts 1)
                                                               (make-literal-node (reader-keyword k)))))
                      (make-call-node (make-var-node (__vs-internId "vs.core/prog-h-var-field-miss!") "vs.core/prog-h-var-field-miss!")
                                      (form-vec (accumulator-2 (vs-analyze-child tform scope ns opts 1)
                                                               (make-literal-node k)))))
                    (if (not (host-get-served? k))
                      (make-call-node (make-var-node (__vs-internId "get") "get")
                                      (form-vec (accumulator-2 (vs-analyze-child tform scope ns opts 1)
                                                               (make-literal-node (reader-keyword k)))))
                      (if (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-field/" k))
                        (make-if-node (vs-analyze (make-list (accumulator-2 (vs.reader-host/sym "prog-h-fieldable?" "vs.core") tform)) scope ns opts)
                                      (vs-analyze (make-list (accumulator-3 (vs.reader-host/sym "get" "clojure.core") tform (reader-keyword k))) scope ns opts)
                                      (make-interop-prop-node k (vs-analyze-child tform scope ns opts 1)))
                        (make-interop-prop-node k (vs-analyze-child tform scope ns opts 1)))))
    (not (host-get-served? k))
      (make-call-node (make-var-node (__vs-internId "get") "get")
                   (form-vec (accumulator-2 (vs-analyze-child tform scope ns opts 1)
                                           (make-literal-node (reader-keyword k)))))
    (not (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-field/" k)))
      (make-interop-prop-node k (vs-analyze-child tform scope ns opts 1))
    (reader-symbol? tform)
      ;; vs.core/prog-h-fieldable?, not map?: a deftype instance is no map? (UP1 finish unit 5) but holds its fields as one,
      ;; or as a fixed-layout struct block's fields (L11 C12: rt-map? or a block of the struct genus, type-byte 26)
      ;; the FIELD, never `get` (vs.core/prog-h-dot-get): a deftype implementing ILookup answers get through its valAt —
      ;; MEASURED before (2026-11-18, the matrix): (.-v w) of such a vector deftype answered nil
      (make-if-node (vs-analyze (make-list (accumulator-2 (vs.reader-host/sym "prog-h-fieldable?" "vs.core") tform)) scope ns opts)
                 (vs-analyze (make-list (accumulator-3 (vs.reader-host/sym "prog-h-dot-get" "vs.core") tform (reader-keyword k))) scope ns opts)
                 (make-interop-prop-node k (vs-analyze-child tform scope ns opts 1)))
    :else
      (vs-analyze (make-list (accumulator-3 (reader-symbol "let")
                                           (make-vector (accumulator-2 (reader-symbol "o__") tform))
                                           (make-list (accumulator-2 (reader-symbol (str ".-" k)) (reader-symbol "o__")))))
                  scope ns opts)))

;; A wide call of four variadic core fns, nested into the widths a linked program serves. A linked
;; program reaches `assoc` / `conj` / `dissoc` / `hash-map` through per-arity rows; past them the call
;; falls into a non-native core.vs arm or gaps. MEASURED: `(assoc m :a 1 :b 2 :c 3)` trips
;; `RUN-TRIP … vs.core/assoc-slab-arm`, 9 arguments gap the emit; `(conj [] 1 2 3 4)` trips
;; `conj-slab-arm`; `(dissoc m :a :b)` trips `hm-dissoc-arm`; `(hash-map …)` of 10 arguments gaps;
;; 5 / 3 / 2 / 8 arguments run. So `(assoc m k1 v1 k2 v2 k3 v3 …)` → `(assoc (assoc m k1 v1 k2 v2) k3 v3 …)`
;; (and on, recursively), `(conj c a b c …)` → `(conj (conj c a b) c …)`, `(dissoc m a b …)` →
;; `(dissoc (dissoc m a) b …)`, `(hash-map k1 v1 … k5 v5 …)` → `(assoc (hash-map k1 v1 … k4 v4) k5 v5 …)`,
;; `(vector a … f g …)` → `(conj (vector a … f) g …)` (7 arguments trip `eve-vector-raw`; 6 run).
;; Not `list`: 9 arguments gap (8 run), and no fold at these widths keeps a LIST (a cons chain is a seq,
;; not `list?`) — a known limit, as is a defn of 9 fixed params (MEASURED: gaps; 8 run).
;; Arguments evaluate in the same left-to-right order. Only the core fns: a local or a def of this ns of
;; the same name is called as written.
(defn leg-nest-cut [nm]              ;; forms kept in the inner call (head + args), 0 = not nested
  (cond (= nm "assoc") 6 (= nm "conj") 4 (= nm "dissoc") 3 (= nm "hash-map") 9 (= nm "vector") 7 :else 0))
(defn leg-assoc-odd? [nm form]
  ;; A direct `assoc` call with a dangling key: the argument count is even
  ;; and >= 4, so the form count is odd and >= 5. Clojure evaluates every
  ;; argument, then throws IllegalArgumentException "No value supplied for
  ;; key: <the dangling key>". The unserved-count lowering instead links
  ;; vs-assoc, whose assoc-slab-arm leaf never binds in a user program, so
  ;; the call RUN-TRIPs, uncatchable (register #34). assoc! is NOT this:
  ;; it pairs a dangling key with nil, as Clojure does.
  (and (= nm "assoc")
       (= 1 (bit-and (form-count form) 1))   ;; odd — the analyzer's own parity idiom (lu-let-form's); a bare `odd?` from a
                                             ;; compiler member is a leaf the PAIR link does not serve (prog--odd? is program
                                             ;; vocabulary, step (0b), which a pair link skips) — the first pair baked with
                                             ;; f572563f2's `(odd? …)` threw `odd?` at every assoc form (binding-door lane, 2026-10-24)
       (>= (form-count form) 5)))
(defn leg-nest? [head form scope ns]
  (let [nm (reader-symbol-name head)
        cut (leg-nest-cut nm)]
    (and (not (reader-symbol-ns head)) (nil? (scope-local scope nm))
         (not (vs.analyzer-scope/nsc-defs-has? ns nm))
         (or (and (> cut 0) (> (form-count form) cut)) (leg-assoc-odd? nm form)))))
(defn leg-nest-form [head form]
  (let [nm  (reader-symbol-name head)
        cut (leg-nest-cut nm)]
    (if (leg-assoc-odd? nm form)
      ;; `(assoc m k v k2 …)` with a dangling key → `(do m k v …
      ;; (prog-h-sr-nokv k2))`: every argument evaluates once, left to
      ;; right, then Clojure's IllegalArgumentException is thrown naming
      ;; the dangling key's value (register #34).
      (make-list
        (loop [i 0 acc (reader-accum-new)]
          (if (< i (form-count form))
            (recur (+ i 1)
                   (reader-accum-push acc
                     (cond (= i 0) (reader-symbol "do")
                           (= i (- (form-count form) 1))
                             (make-list (accumulator-2 (vs.reader-host/sym "prog-h-sr-nokv" "vs.core")
                                                      (form-nth form i)))
                           :else (form-nth form i))))
            acc)))
      (let [inner (loop [i 0 acc (reader-accum-new)]
                    (if (< i cut) (recur (+ i 1) (reader-accum-push acc (form-nth form i))) acc))]
        (make-list (__vs-jsConcat (accumulator-2 (cond (= nm "hash-map") (reader-symbol "assoc")
                                                      (= nm "vector") (reader-symbol "conj")
                                                      :else head)
                                                (make-list inner))
                                      (form-slice form cut)))))))

;; vs-analyze-list-tail — the list tail after special forms and macros:
;; keyword-as-fn, interop (.method / .-prop), constructor (Foo. /
;; js/Foo.), regular call. Children recurse via the vs-analyze siblings.
;; A qualified-symbol head that is not a constructor falls to the call
;; path (qualified macros are not expanded here).
;;
;; ── F5: THE MEANING SHIFTS (O6.2's F5-site case, vanilla speed unit, 2026-11-10) ─────────────────────────────────
;; macros.vs -agg-splice-of moves a stage's body out of its defn's root form into the site's, where it is analyzed
;; again. A bare name of the body means there what it meant in the stage's defn unless the namespace's analysis state
;; changed in between, and three changes do that which the unit's noted defs (agg-defs) do not show:
;;   - a with-redefs / with-redefs-fn mark (mark-redef-vars!, below): from there on a call of the name, if this ns
;;     defines it, reads its var (vs-analyze-list-tail), where the stage's defn, analyzed before the mark, linked the fn;
;;   - a 2-item (def x), a declare's expansion, which agg-note-def! never notes: from there on x is this namespace's var,
;;     where the stage's defn read the core or referred x (agg-shift-root!);
;;   - a top-level require / use / refer that changed the namespace's refers (agg-shift-refers!, at
;;     vs-analyze-list-tail2's ns-op arm), or an (ns …) form, whose clauses the driver parses into the context before the
;;     analyzer reads the form (boot.vs, vs.analyzer-scope/parse-ns-form on every form; agg-shift-root!): any bare name
;;     may resolve elsewhere from there on.
;; Each is noted as [qname n]: qname "<ns>/<name>" ("<ns>/", the empty name, for the refers changes: every name of the
;; namespace), n the count of agg-defs when it happened — agg-defs only grows (agg-note-def!), so the stage noted at
;; index s was analyzed after the change iff n <= s. A mark is noted once, the first time (a later mark changes nothing).
;; agg-walk-top hands the record to vs.macros/agg-walk-form, and -agg-splice-free-ok? refuses a free bare name of the
;; body that the record holds with n > s: the site keeps its call, which answers as no-fuse. A change before the stage
;; (a forward declare, a refer at the top of the file) keeps the splice. MEASURED on pair 756da5f9 (the review's
;; compiled probes review-sem/mark/mark.wasm and decl/decl.wasm, re-run 2026-11-10 5:51 AM ET, scratchpad
;; landing/speed/impl/dfix/review-probes.log): a with-redefs of h, a fn the stage calls, between the stage and the site,
;; reaches the spliced copy (it reads h's var) and not the stage's defn (linked) — spliced {"R" [1 2 1 2]}, no-fuse and
;; today's fused {"a" [1 1 1 1], "b" [1 1 1 1]}; the same body analyzed before and after (declare count) answered
;; ["abc" 3] and ["abc" 42]. The record only refuses; it never changes what a call means.
(declare agg-defs)
(def agg-shifts (atom nil))
;; O6.2 SPLICE BARRIER (design O6.2-SPLICE-BARRIER-DESIGN.md SS3.2): the mark epochs. agg-mark-epoch counts
;; first marks (mark-redef-vars!); agg-def-epochs snapshots it per noted def ([qname epoch], agg-note-def!);
;; agg-mark-epochs records [qname epoch] per first mark. Snapshot records only -- what marking DOES is unchanged.
(def agg-mark-epoch (atom 0))
(def agg-def-epochs (atom nil))
(def agg-mark-epochs (atom nil))
;; a vector form with x appended (agg-shifts' copy discipline, shared by the barrier's records)
(defn agg-vec-append [cur x]
  (make-vector (reader-accum-push (loop [i 0
                                         a (reader-accum-new)]
                                    (if (< i (if (nil? cur) 0 (form-count cur)))
                                      (recur (+ i 1) (reader-accum-push a (form-nth cur i)))
                                      a))
                                  x)))
(defn agg-shift-note! [ns nm]
  (let [cur (deref agg-shifts)
        d (deref agg-defs)
        n (if (nil? cur) 0 (form-count cur))]
    (reset! agg-shifts
            (make-vector (reader-accum-push (loop [i 0
                                                   a (reader-accum-new)]
                                              (if (< i n) (recur (+ i 1) (reader-accum-push a (form-nth cur i))) a))
                                            (make-vector (accumulator-2 (str (vs.analyzer-scope/nsc-name ns) "/" nm)
                                                                        (if (nil? d) 0 (form-count d)))))))
    nil))
;; a top-level require / use / refer that changed the namespace's refers (before: its nsc-refers-text as the op began)
;; notes the namespace's every name
(defn agg-shift-refers! [ns before]
  (if (= before (vs.analyzer-scope/nsc-refers-text ns)) nil (agg-shift-note! ns "")))

;; O6.2 SPLICE BARRIER, pin (i): the census hash text of a form, metadata included EXPLICITLY. pr-str / str of a
;; form does NOT carry metadata -- core.vs vs-pr-str (the symbol arm prints through coll-print-str-symbol, which
;; strips the symbol's prefix and prints ns/name only) and vs-form-to-string above (a symbol renders as ns/name,
;; collections through vs-forms-text; neither has a metadata arm) -- so this walk reads the reader's metadata
;; side table itself (reader-symbol-meta-form / reader-form-meta-form) at every node and renders the meta form
;; ahead of the node it rides on. Two read forms hash equal iff they are textually equal INCLUDING metadata,
;; so a metadata-only redefinition is a different event (D67-5).
(defn agg-census-text [x]
  (cond
    (reader-symbol? x)
      (let [sn (reader-symbol-ns x)
            mf (reader-symbol-meta-form x)]
        (str (if (nil? mf) "" (str "^" (agg-census-text mf) " "))
             (if sn (str sn "/" (reader-symbol-name x)) (reader-symbol-name x))))
    (or (form-list? x) (form-vector? x) (form-map? x) (form-set? x))
      (let [mf (reader-form-meta-form x)
            pre (if (nil? mf) "" (str "^" (agg-census-text mf) " "))
            open (cond (form-list? x) "(" (form-vector? x) "[" (form-map? x) "{" :else "#{")
            close (cond (form-vector? x) "]" (form-list? x) ")" :else "}")
            n (form-count x)]
        (str pre open
             (loop [i 0
                    s ""]
               (if (< i n)
                 (recur (+ i 1) (if (= i 0) (agg-census-text (form-nth x i)) (str s " " (agg-census-text (form-nth x i)))))
                 s))
             close))
    :else (vs-form-to-string x)))

;; WITH-REDEFS (UP1 finish unit 6): a call of a defn is linked to its fn, so a redef of its var (with-redefs, a
;; with-redefs-fn of (var f)) never reached it. A name with-redefs / with-redefs-fn names is marked `--vs-redef/<f>` as
;; the form is analyzed, and a call of a marked name of this ns from there on reads its var — ((var-get (var f)) args…),
;; Clojure's call through the var. MEASURED before: (with-redefs [f (fn [] 42)] (f)) answered f's own 1 (c1832 c1835
;; c2260 c4714). A call analyzed before the mark (an earlier form) stays linked. The first mark of a name is a meaning
;; shift (agg-shift-note!, above).
(defn mark-redef-vars! [ns x]
  (cond
    (and (form-list? x) (= (form-count x) 2) (reader-symbol? (form-nth x 0)) (= (reader-symbol-name (form-nth x 0)) "var")
         (reader-symbol? (form-nth x 1)) (nil? (reader-symbol-ns (form-nth x 1))))
      (let [nm (reader-symbol-name (form-nth x 1))
            k (str "--vs-redef/" nm)]
        (if (vs.analyzer-scope/nsc-defs-has? ns k)
          nil
          (do (agg-shift-note! ns nm)
              (reset! agg-mark-epoch (+ (deref agg-mark-epoch) 1))
              (reset! agg-mark-epochs
                      (agg-vec-append (deref agg-mark-epochs)
                                      (make-vector (accumulator-2 (str (vs.analyzer-scope/nsc-name ns) "/" nm)
                                                                  (deref agg-mark-epoch)))))
              (vs.analyzer-scope/nsc-add-def! ns k))))
    (or (form-list? x) (form-map? x) (form-vector? x))
      (let [n (form-count x)] (loop [i 0] (if (< i n) (do (mark-redef-vars! ns (form-nth x i)) (recur (+ i 1))) nil)))
    :else nil))
(defn redef-call-form [head form]
  (make-list (__vs-jsConcat (accumulator-1 (make-list (accumulator-2 (vs.reader-host/sym "var-get" "clojure.core")
                                                                     (make-list (accumulator-2 (reader-symbol "var") head)))))
                            (form-slice form 1))))
(defn vs-analyze-list-tail [head form scope ns opts]
  (cond
    (and (reader-symbol? head) (nil? (reader-symbol-ns head))
         (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-redef/" (reader-symbol-name head)))
         (vs.analyzer-scope/nsc-defs-has? ns (reader-symbol-name head))
         (nil? (scope-local scope (reader-symbol-name head))))
      (vs-analyze (redef-call-form head form) scope ns opts)
    (and (reader-symbol? head) (nil? (reader-symbol-ns head)) (= (reader-symbol-name head) "with-redefs-fn")
         (nil? (scope-local scope "with-redefs-fn")) (> (form-count form) 1))
      (do (mark-redef-vars! ns (form-nth form 1))
          (vs-analyze-list-tail2 head form scope ns opts))
    :else (vs-analyze-list-tail2 head form scope ns opts)))
(defn vs-analyze-list-tail2 [head form scope ns opts]
  (cond
    (and (opt-allow-unresolved opts) (ns-op-name head scope ns))   ;; (require …) (use …) (refer …) (alias …) (in-ns …)
      (let [op (ns-op-name head scope ns)
            ;; a top-level require / use / refer that changes the refers is a meaning shift (agg-shift-refers!)
            r0 (if (if (nil? (vs.analyzer-scope/sc-parent scope)) (or (= op "require") (= op "use") (= op "refer")) false)
                 (vs.analyzer-scope/nsc-refers-text ns)
                 nil)
            f (ns-op-with-load op form scope ns)
            _ (if (nil? r0) nil (agg-shift-refers! ns r0))]
        (vs-analyze f scope ns opts))
    (and (reader-symbol? head) (cljs-lowering? ns) (cljs-call-form head form scope ns))   ;; CLJS INTEROP (end of file)
      (vs-analyze (cljs-call-form head form scope ns) scope ns opts)
    (and (cljs-lowering? ns) (java-reify-form? head scope ns) (cljs-type-part form 1 ns 3))  ;; a reify with a host block
      (vs-analyze (cljs-reify-form form ns) scope ns opts)
    (java-import-form? head scope ns)                            ;; (import spec …): the Java lowering
      (do (vs.analyzer-scope/import-specs! ns form 1)
          (make-literal-node nil))
    (java-definterface-form? head form scope ns)                 ;; (definterface Name sig …): its class imported
      (do (java-definterface! form ns)
          (make-literal-node nil))
    (java-io-call? head form scope ns)                           ;; (slurp f …) · (spit f c …) of any source
      (vs-analyze (java-io-form head form) scope ns opts)
    (java-reify-form? head scope ns)                             ;; (reify B (m [this …] …) …): JAVA METHOD BLOCKS
      (vs-analyze (java-reify-form form ns) scope ns opts)
    (java-sync-form? head form scope ns)                         ;; locking · monitor-enter · monitor-exit, one thread
      (vs-analyze (java-sync-form head form) scope ns opts)
    (java-dot-form? head form scope)                             ;; (. target member args…) · (. target (member args…))
      (vs-analyze (java-dot-form form scope ns) scope ns opts)
    (qualified-method-head? head form)                           ;; (C/.m x args…), Clojure 1.12's qualified method
      (vs-analyze (make-list (__vs-jsConcat (accumulator-1 (reader-symbol (reader-symbol-name head))) (form-slice form 1)))
                  scope ns opts)
    (reader-keyword? head)
      ;; args ride the offset-preserving reader-accum accumulator (as in
      ;; host-new): a JS-array HANDLE's negative i32 would be loaded by the
      ;; native children-list arm as a slab offset (a memory-OOB trap,
      ;; measured). `form-vec` sees the raw kernel-vec offset on every
      ;; target.
      ;;
      ;; The head is a keyword literal like any other: a `::k` / `::alias/k` head resolves against the namespace
      ;; (resolve-auto-kw, UP1 finish unit 4) as `{::k …}` does. MEASURED before (the six-lane mega-merge's bake):
      ;; (::k {::k 1}) answered nil — the map's key :<ns>/k, the lookup's the reader's unresolved one — so
      ;; vs.http.router's (::compiled (meta handler)) found nothing and test/broker/http_router_test's reverse route
      ;; over a handler answered nil
      ;; (:f t) of a field this namespace declares ^:mutable reads the field's VALUE, never its cell (L11 C10): the
      ;; keyword call of an instance is `get`, which answers what the map holds
      (if (and (= (form-count form) 2)
               (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-nativemut/" (vs-kw-text head))))
        (vs-analyze (make-list (accumulator-3 (vs.reader-host/sym "prog-h-field-get" "vs.core") (form-nth form 1) head)) scope ns opts)
        (let [target (vs-analyze-child (form-nth form 1) scope ns opts 1)
              args (reader-accum-push (reader-accum-push (reader-accum-new) target)
                                   (make-literal-node (resolve-auto-kw head ns)))
              args (if (> (form-count form) 2)
                     (reader-accum-push args (vs-analyze-child (form-nth form 2) scope ns opts 2))
                     args)]
          (make-call-node (make-var-node (__vs-internId "get") "get") (form-vec args))))
    (and (reader-symbol? head) (not (reader-symbol-ns head))
         (string-starts-with? (reader-symbol-name head) ".")
         (> (string-length (reader-symbol-name head)) 1))
      (let [hn (reader-symbol-name head)]
        (cond
          (string-starts-with? hn ".-")
            (prop-get-node (substring-from hn 2) (form-nth form 1) scope ns opts)
          ;; `(.f x)` of a field f of a deftype of this ns, no args, reads it — Clojure's field access in method
          ;; syntax (MEASURED: as a method call, `(.x (->T 5))` tripped `RUN-TRIP form 1 x`); so a record's __extmap
          ;; and __meta, `(. r __extmap)` among them (UP1 finish unit 10; MEASURED on bake 9: "Unable to resolve symbol:
          ;; __extmap", c6303)
          (and (= (form-count form) 2)
               (or (= hn ".__extmap") (= hn ".__meta")
                   (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-field/" (substring-from hn 1)))))
            (prop-get-node (substring-from hn 1) (form-nth form 1) scope ns opts)
          ;; (.indexOf s x f) / (.lastIndexOf s x f) (UP1 host-surface, c6244): the served table carries the
          ;; method at one argument only, so the 3-arg call fell to vs.interop/invoke and RUN-TRIPped it.
          ;; String's own from-index contract (an index or -1, in chars) is vs.core's prog-h-jindex-of /
          ;; prog-h-jlast-index-of — routed here, ahead of the invoke arm.
          (and (java-lowering? ns) (= (form-count form) 4)
               (or (= hn ".indexOf") (= hn ".lastIndexOf")))
            (make-call-node (make-var-node (__vs-internId (if (= hn ".indexOf") "vs.core/prog-h-jindex-of" "vs.core/prog-h-jlast-index-of"))
                                           (if (= hn ".indexOf") "vs.core/prog-h-jindex-of" "vs.core/prog-h-jlast-index-of"))
                            (form-vec (vs-analyze-children form scope ns opts 1 true)))
          ;; the Java lowering: an unserved method — or a served one at an arity no host leg serves (L15 C5) — is
          ;; vs.interop/invoke's; a served one is guarded (java-served-node)
          (and (java-lowering? ns) (not (and (vs.analyzer-scope/host-call-served? (substring-from hn 1))
                                             (vs.analyzer-scope/host-served-arity? (substring-from hn 1) (- (form-count form) 2)))))
            (java-invoke-node (substring-from hn 1) form scope ns opts)
          (java-lowering? ns)
            (java-served-node (substring-from hn 1) form scope ns opts)
          :else
            (make-interop-node (substring-from hn 1) (vs-analyze-child (form-nth form 1) scope ns opts 1)
              (vs-analyze-children form scope ns opts 2 true))))
    (and (reader-symbol? head) (leg-ctor-name head ns))
      (leg-new (leg-ctor-name head ns) form 1 scope ns opts)
    ;; `(js/C. …)` of a class the leg does not lower, in a user namespace, is refused at every arity, as `(new js/C …)` is
    ;; (host-new; L15 C3). MEASURED before (round 2, a builder carrying round 1's analyzer): `(js/Map.)` compiled rc 0 —
    ;; the head fell to ctor-class-name and a host construct no runtime row serves
    (and (reader-symbol? head) (= (reader-symbol-ns head) "js") (java-lowering? ns)
         (string-ends-with? (reader-symbol-name head) "."))
      (vs-compile-error! (str "Unable to resolve symbol: js/" (reader-symbol-name head) " in this context"))
    (and (reader-symbol? head) (java-ctor-class head ns))      ;; (C. a …) of a class: vs.interop/construct
      (do (vs.analyzer-scope/nsc-add-def! ns "--vs-java")       ;; …and the ns's str reads a Java object's toString
          (java-call-node "vs.interop/construct" (vs-analyze (java-ctor-class head ns) scope ns opts) form 1 scope ns opts))
    (and (reader-symbol? head) (leg-nest? head form scope ns))
      (vs-analyze (leg-nest-form head form) scope ns opts)
    ;; `(satisfies? P x)` of a protocol of this ns and `(instance? T x)` of a deftype / defrecord of this ns ask the
    ;; native representation (macros.vs expand-typepred-leg); the core `satisfies` / `host-instance`
    ;; registries do not exist on the native target. A local of the same name is called.
    (and (reader-symbol? head) (not (reader-symbol-ns head)) (= (form-count form) 3)
         (or (= (reader-symbol-name head) "satisfies?") (= (reader-symbol-name head) "instance?"))
         (nil? (scope-local scope (reader-symbol-name head)))
         (reader-symbol? (form-nth form 1)) (not (reader-symbol-ns (form-nth form 1)))
         (vs.analyzer-scope/nsc-defs-has? ns (str (reader-symbol-name (form-nth form 1))
                                                (if (= (reader-symbol-name head) "satisfies?") "--vs-sat?" "--vs-new"))))
      (vs-analyze (vs.macros/expand-typepred-leg (reader-symbol-name head) (form-nth form 1) (form-nth form 2))
                  scope ns opts)
    (and (reader-symbol? head) (ctor-class-name head ns))
      (make-new-node (ctor-class-name head ns)
        (vs-analyze-children form scope ns opts 1 true))
    (and (reader-symbol? head) (value-call? head scope ns))     ;; a call of a VALUE def: through a local
      (vs-analyze (value-call-form head form) scope ns opts)
    :else
      (vs-analyze-call form scope ns opts)))

;; ══ vs-unported-throw — the "not handled" error ══════════════════════════
;; Every nil "not handled" answer from a body ends here. The message
;; carries the form head name ("vs-analyze: unsupported form <name>"), so an
;; unresolved-symbol error names the symbol: a symbol form → its own
;; name; a list form → its head's name; anything else → "?".
(defn vs-unported-throw [form]
  ;; throw through the host-throw-error primitive rather than (throw (ex-info ...)):
  ;; the wasm value-position IRThrow arm is a deliberate `unreachable` trap
  ;; ("the thrown value is unobservable absent a handler"), but callers
  ;; and tests OBSERVE this message. A plain primitive call throws a real
  ;; Error carrying the form-head name on every target.
  ;;
  (host-throw-error (str "vs-analyze: unsupported form "
                         (let [h (if (form-list? form) (form-nth form 0) form)]
                           (if (reader-symbol? h) (reader-symbol-name h) "?"))
                         " (the analyzer has no rule for this form yet)")))

;; ══ case fold (clause-pair + case-build) ═════════════════════════════════
;; clause-pair's ONLY consumer is case-build, so the pair is a positional
;; 2-element record (accumulator-2) rather than a `{test,then}` object;
;; case-build reads it with form-nth 0/1 (the accumulator-aware read —
;; `polymorphic-nth` is core nth and does NOT resolve an accumulator handle).
;; The OUTER `clauses` reads through the same accumulator-aware pair
;; (`accumulator-count` / `form-nth`), so vs-case's producer can be a
;; reader-accum accumulator; both reads also serve JS arrays.
;; case-build builds the nested if/= node fold via the node ctors
;; make-if-node / make-call-node / make-var-node + __vs-internId:
;;   A('if',{test:A('call',{fn:A('var',{id:intern('='),name:'='}),args:[expr,test]}),then,else})
(defn clause-pair [test then]
  (accumulator-2 test then))

(defn case-build [expr clauses defaultExpr]
  (loop [j (- (accumulator-count clauses) 1) result defaultExpr]
    (if (>= j 0)
      (let [clause (form-nth clauses j)]
        (recur (- j 1)
               (make-if-node
                 ;; the `=` call's args are a 2-element accumulator
                 ;; (accumulator-2 expr test-value); the then/else are the
                 ;; clause's result form and the fold so far.
                 (make-call-node (make-var-node (__vs-internId "=") "=")
                              (accumulator-2 expr (form-nth clause 0)))
                 (form-nth clause 1)
                 result)))
      result)))

;; ══ recur-validate (scope loop/fn-ancestor walk) ═══════════════════════════
;; Called by vs-recur. Walks `scope.parent` while neither isLoop nor isFn,
;; and throws `recur outside of loop or fn` when the chain runs out. It
;; reads scope.isLoop / scope.isFn / scope.parent — the SAME JS-object
;; interop reads analyzer_scope.vs scope-lookup already performs natively
;; (`(.-isFn scope)`, `(.-parent scope)`), so no scope-parent /
;; scope-is-loop / scope-is-fn primitive is needed.
;; The isLoop/isFn getters return real booleans (the slab-primary wrapper
;; returns `_slot… !== 0`), so `(not …)` is faithful. `(and s …)`
;; short-circuits before the interop read when s is nil (root's `.-parent`
;; is nil), matching `while (s && …)`. Side effect only (the throw); the
;; nil return on the found-ancestor branch is discarded by the call site.
(defn recur-refusal [scope]
  (loop [s scope]
    (cond
      (nil? s) (vs-compile-error! "recur outside of loop or fn")
      ;; a try scope: Clojure's compiler's refusals (UP1 A3; vs.analyzer-scope TRY scopes). The
      ;; across-try one is raised HERE, at analysis: answered as a message it would become a
      ;; throw form inside the try body, and the try's own catch would swallow the refusal —
      ;; the form would compile and the recur would misrun (register #40; c0830–c0833 name a
      ;; compile error)
      (vs.analyzer-scope/sc-try? s) (vs-compile-error! "Cannot recur across try")
      ;; a kind-3 frame — a catch's or finally's body, or a clause-less try's body — is TRANSPARENT
      ;; to the walk (UP1 compiler/macro lane, c0832): a catch/finally body's parent is its try's
      ;; kind-2 scope, so the walk reaches it and refuses across the try at analysis; before, the
      ;; walk stopped here with a tail-position string that vs-recur planted as a runtime throw
      ;; node in the catch body — a node that never runs when the try body does not throw, so
      ;; `(loop [i 0] (try 1 (catch Exception e (recur (inc i)))))` answered 1. A clause-less try
      ;; is no barrier at all: its body's walk continues to the loop/fn target, and vs-recur's own
      ;; tail check still refuses a non-tail recur there. A loop or fn INSIDE the try is found
      ;; before any try frame and stays its own target (c0834).
      (vs.analyzer-scope/sc-try-tail? s) (recur (vs.analyzer-scope/sc-parent s))
      (or (vs.analyzer-scope/sc-loop? s) (vs.analyzer-scope/sc-fn? s)) nil
      :else (recur (vs.analyzer-scope/sc-parent s)))))

;; ══ effective-body (destructure → synthetic let-wrap) ══════════════════════
;; Called by vs-fn-arity. If there are no destructuring pairs, return
;; bodyForms; else flatten the pairs into a reader `[s0 e0 s1 e1 …]`
;; vector, wrap the body (single form as-is, else `(do …bodyForms)`) in a
;; synthetic `(let bindVec letBody)`, and return it as a 1-element form
;; array. Both inputs are read resolve-aware: `js-length` / `js-nth`
;; (form_runtime resolve-accumulator), `make-vector` / `make-list`
;; (which resolve handles), `__vs-jsConcat` (resolves both args).
;; `destruct` is a vec-accum handle when the producer is active;
;; `body-forms` is a plain array — so the body is correct either way.
;; `make-vector` brands `_type='vector'` / builds a slab FORM_VEC when
;; slab forms are live — the SAME polymorphic shape mkFormVec produces
;; elsewhere in this file; the caller re-analyzes the let-form to an ANODE,
;; so the representation does not leak.
;; The wrap is `let*`, not `let`: every target expand-destructure hands back is a symbol, and `let*` is a head no
;; namespace replaces (head-never-shadowed?) — a namespace that excludes `let` and defines its own (test.check's
;; generators: (:refer-clojure :exclude [… let]), gen/let) took the bare `let` as its own name, so a destructured fn
;; param's let analyzed as a call and its first temp was read unbound. MEASURED: test_check_test.cljs WALLED at
;; compile, `X 2 0 9921 Unable to resolve symbol: map__0 in this context` (requiring clojure.test.check.generators
;; alone: `X 2 0 9265`). The same holds for every let the analyzer writes: all-symbol bindings are let*
;; (ed-replace's :or wrap, cljs-letfn-form, cljs-multi-variadic's count, cljs-self-cell-form, try-dispatch-form's catch
;; binding); a user's binding vector or params spell cljs.core/let, which core-head-form dispatches to the special form
;; where the bare name is replaced (cljs-let-defs-form, cljs-arity-loop's destructured params, cljs-for-wrap's :let,
;; cljs-wide8-form's last two params).
(defn effective-body [destruct-bindings body-forms]
  (if (= (js-length destruct-bindings) 0)
    body-forms
    (let [flat (reader-accum-new)]
      (loop [i 0]
        (when (< i (js-length destruct-bindings))
          (let [pair (js-nth destruct-bindings i)]
            (accumulator-push flat (js-nth pair 0))
            (accumulator-push flat (js-nth pair 1)))
          (recur (+ i 1))))
      (let [bind-vec (make-vector flat)
            let-body (if (= (js-length body-forms) 1)
                       (js-nth body-forms 0)
                       (make-list (__vs-jsConcat (accumulator-1 (reader-symbol "do")) body-forms)))]
        (accumulator-1 (make-list (accumulator-3 (reader-symbol "let*") bind-vec let-body)))))))

;; THE ANALYZER'S OWN CORE CALLS ARE QUALIFIED (M0, 2026-10-25): the destructuring, field-read and layout rewrites below
;; write clojure.core/get · seq · first · next · nth · seq? · assoc, as Clojure's destructure writes clojure.core/get, so a
;; namespace that excludes a core name, or defines its own (vs.fetch defines `get`, its HTTP GET), still reads the core's.
;; Written bare, they failed there since F1 made an excluded name the namespace's own: `X 2 0 … Unable to resolve symbol:
;; get in this context` (MEASURED: the chat broker's build, store-eq, a 3-line program; in a namespace that defines its own
;; get the rewrite called it). A qualified core head resolves past the exclusion and past an own def (MEASURED).
;; ══ pure shape checks ═════════════════════════════════════════════════════
;; simple-bindings, letfn-specs-valid and threading-dots? are pure shape
;; checks over native form reads
;; (isVector/isList/isSym/len/nth/symName/symNs/formNth/formCount).
;; Being defined here, `vs.analyzer/__vs-X` spellings resolve to these
;; siblings rather than to a runtime primitive. They are only used inside
;; `if` guards, so a nil (rather than false) on the false branch is safe.
(defn simple-bindings [b]
  (if (and (form-vector? b) (= 0 (bit-and (polymorphic-count b) 1)))
    (loop [i 0]
      (if (< i (polymorphic-count b))
        (if (reader-symbol? (polymorphic-nth b i))
          (recur (+ i 2))
          false)
        true))
    false))

(defn letfn-specs-valid [specs]
  (if (form-vector? specs)
    (loop [i 0]
      (if (< i (polymorphic-count specs))
        (let [spec (polymorphic-nth specs i)]
          (if (and (form-list? spec)
                   (reader-symbol? (polymorphic-nth spec 0))
                   (form-vector? (polymorphic-nth spec 1)))
            (recur (+ i 1))
            false))
        true))
    false))

(defn threading-dots? [form]
  (let [head (form-nth form 0)]
    (and (reader-symbol? head)
         (not (reader-symbol-ns head))
         (= (reader-symbol-name head) "..")
         (>= (form-count form) 3))))

;; ══ expand-destructure (onto reader-form ctors + a threaded per-call temp
;; counter) ═════════════════════════════════════════════════════════════════
;; Destructuring for let bindings and fn params: seq, map and nested
;; patterns → flat (sym expr) pairs. The body OWNS the control flow /
;; dispatch / iteration; only the reader-form ctors ride primitives
;; (reader-symbol / reader-keyword / make-list / make-vector).
;;
;; GENSYM: there is no host gensym. A PER-CALL counter (start 0) is
;; threaded through the nested recursion so temps stay distinct WITHIN one
;; expand-destructure call (the only place nesting collides — e.g.
;; seq-nested [[a b] c] → outer vec__0 + inner vec__1). Each temp binding
;; is emitted BEFORE recursing, so first-appearance order matches a
;; global-counter numbering; a parity gate canonicalizes temps matching
;; /^(?:vec|map|or)__\d+$/ by FIRST-APPEARANCE ORDER. Across SEPARATE calls
;; in one scope the effective-body let is SEQUENTIAL and scope-bind mints a
;; fresh slot per binding, so a name reuse (two same-prefix destructures in
;; one scope) is still functionally correct.
;;
;; OUTPUT: an ACCUMULATOR of [sym,expr] pairs, built via accumulator-2 /
;; accumulator-concat. The consumers all read through accumulator-aware
;; reads (vs-let-bind! js-length/js-nth; vs-fn-arity
;; accumulator-push-all; effective-body's pair reads).

;; :keys / :strs / :syms — push a direct (sym, getExpr) pair per element; no
;; recursion, no counter change. keys→(get tmp (keyword nm)); strs→(get tmp nm)
;; [nm a raw string]; syms→(get tmp (quote (sym nm))).
(defn ed-simple-keys [pairs tmp v kind kns]
  ;; kns: the namespace of a :ns/keys (:ns/syms) key, else nil — {:replicant/keys [node]} binds node to
  ;; (get m :replicant/node), as does {:keys [replicant/node]} (MEASURED before: both bound (get m :node), nil). ed-map
  ;; reads it as (.-ns k), as macros.vs kw-named? does: `namespace` is no leaf of the compiler's runtime (MEASURED on
  ;; gen1 #7: every :keys destructure failed to compile, `X 2 0 … ?`)
  (if (form-vector? v)
    (let [n (polymorphic-count v)]
      (loop [j 0 out pairs]
        (if (< j n)
          (let [s  (polymorphic-nth v j)
                kw? (reader-keyword? s)
                nm (if (reader-symbol? s) (reader-symbol-name s) (if kw? (.-name s) (str s)))
                key-ns (if (reader-symbol? s) (reader-symbol-ns s) (if kw? (vs.reader/keyword-ns s) nil))   ;; :x/y or x/y (UP1 A1)
                qns (if (nil? key-ns) kns key-ns)   ;; the key's own ns wins, else the :ns/keys ns (CLJSJ)
                getExpr (cond
                          (= kind "keys")
                            (make-list (accumulator-3 (vs.reader-host/sym "get" "clojure.core") tmp
                                                      (if (nil? qns) (reader-keyword nm) (reader-keyword nm qns))))
                          (= kind "strs")
                            (make-list (accumulator-3 (vs.reader-host/sym "get" "clojure.core") tmp nm))
                          :else
                            (make-list (accumulator-3 (vs.reader-host/sym "get" "clojure.core") tmp
                                                      (make-list (accumulator-2 (reader-symbol "quote")
                                                                                (if (nil? qns) (reader-symbol nm)
                                                                                    (vs.reader-host/sym nm qns)))))))]
            (recur (+ j 1)
                   (__vs-jsConcat out (accumulator-1 (accumulator-2 (reader-symbol nm) getExpr)))))
          out)))
    pairs))

;; :or default — does a binding named defName already exist in pairs?
(defn ed-has? [pairs defName]
  (let [n (js-length pairs)]
    (loop [j 0]
      (if (< j n)
        (let [s (js-nth (js-nth pairs j) 0)]
          (if (and (reader-symbol? s) (= (reader-symbol-name s) defName))
            true
            (recur (+ j 1))))
        false))))

;; :or default — rebuild pairs, replacing the FIRST binding named defName
;; (JS findIndex) with [defName (let [orSym oldExpr] (if (nil? orSym) defVal orSym))].
(defn ed-replace [pairs defName defVal orSym]
  (let [n (js-length pairs)]
    (loop [j 0 out (reader-accum-new) done false]
      (if (< j n)
        (let [pair (js-nth pairs j)
              s    (js-nth pair 0)]
          (if (and (not done) (reader-symbol? s) (= (reader-symbol-name s) defName))
            (let [oldExpr (js-nth pair 1)
                  ;; Clojure's :or is get's not-found argument (UP1 finish unit 6, c0088): evaluated whether or not the
                  ;; key is there, and a key present with nil keeps nil; any other source keeps the nil test
                  wrapped (if (and (form-list? oldExpr) (= (form-count oldExpr) 3) (reader-symbol? (form-nth oldExpr 0))
                                   (= (reader-symbol-name (form-nth oldExpr 0)) "get"))
                            (make-list (accumulator-4 (vs.reader-host/sym "get" "clojure.core") (form-nth oldExpr 1) (form-nth oldExpr 2) defVal))
                            (make-list (accumulator-3 (reader-symbol "let*") (make-vector (accumulator-2 orSym oldExpr)) (make-list (accumulator-4 (reader-symbol "if") (make-list (accumulator-2 (reader-symbol "nil?") orSym)) defVal orSym)))))]
              (recur (+ j 1)
                     (__vs-jsConcat out (accumulator-1 (accumulator-2 (reader-symbol defName) wrapped)))
                     true))
            (recur (+ j 1) (__vs-jsConcat out (accumulator-1 pair)) done)))
        out))))

;; :or block — walk the {name default …} map; gensym('or__') is called (and the
;; counter bumped) ONLY when a matching binding exists (JS: inside `if existingIdx>=0`).
;; Returns (jsArr pairs nextCtr).
(defn ed-apply-or [pairs v ctr]
  (if (form-map? v)
    (let [n (polymorphic-count v)]
      (loop [j 0 ps pairs c ctr]
        (if (< j n)
          (let [dsym    (polymorphic-nth v j)
                defName (if (reader-symbol? dsym) (reader-symbol-name dsym) (str dsym))
                defVal  (polymorphic-nth v (+ j 1))]
            (if (ed-has? ps defName)
              (recur (+ j 2)
                     (ed-replace ps defName defVal (reader-symbol (str "or__" c)))
                     (+ c 1))
              (recur (+ j 2) ps c)))
          (accumulator-2 ps c))))
    (accumulator-2 pairs ctr)))

;; seq destructure — tmp=vec__<ctr>, then (nth tmp idx nil) per element, & rest
;; via (seq (drop idx tmp)) — Clojure's nthnext: nil when nothing is left (MEASURED before: (drop idx tmp) bound
;; `()`, so `[tag & content]` of [:br] read content as present) — :as via tmp. Returns (jsArr pairs nextCtr).
;; a pattern with & (UP1 finish unit 6): Clojure's destructure walks the value by seq / first / next, so any seqable
;; destructures — a map's entries, a set, a string — where nth refuses one. MEASURED before: (let [[[k v] & ks] {:a 1
;; :b 2}] …) "nth not supported on this type: PersistentArrayMap" (c5589). tmp=vec__<c>, the walk seq__<c>, each
;; element first__<c>; & rest the walk's remainder (nil when nothing is left); :as tmp
(defn ed-has-amp? [binding]
  (let [len (polymorphic-count binding)]
    (loop [i 0]
      (if (< i len)
        (let [b (polymorphic-nth binding i)]
          (if (and (reader-symbol? b) (= (reader-symbol-name b) "&")) true (recur (+ i 1))))
        false))))
(defn ed-seq-walk [binding expr ctr]
  (let [tmp (reader-symbol (str "vec__" ctr))
        sq0 (reader-symbol (str "seq__" ctr))
        len (polymorphic-count binding)]
    (loop [i 0
           pairs (__vs-jsConcat (accumulator-1 (accumulator-2 tmp expr))
                                (accumulator-1 (accumulator-2 sq0 (make-list (accumulator-2 (vs.reader-host/sym "seq" "clojure.core") tmp)))))
           sq sq0
           c (+ ctr 1)]
      (if (< i len)
        (let [b (polymorphic-nth binding i)]
          (cond
            (and (reader-symbol? b) (= (reader-symbol-name b) "&"))
              (let [restSym (polymorphic-nth binding (+ i 1))]
                (if restSym
                  (let [r (ed-go restSym sq c)]
                    (recur (+ i 2) (__vs-jsConcat pairs (js-nth r 0)) sq (js-nth r 1)))
                  (recur (+ i 2) pairs sq c)))
            (and (reader-keyword? b) (= (name b) "as"))
              (let [r (ed-go (polymorphic-nth binding (+ i 1)) tmp c)]
                (recur (+ i 2) (__vs-jsConcat pairs (js-nth r 0)) sq (js-nth r 1)))
            :else
              (let [f (reader-symbol (str "first__" c))
                    nsq (reader-symbol (str "seq__" c))
                    p2 (__vs-jsConcat pairs (accumulator-2 (accumulator-2 f (make-list (accumulator-2 (vs.reader-host/sym "first" "clojure.core") sq)))
                                                           (accumulator-2 nsq (make-list (accumulator-2 (vs.reader-host/sym "next" "clojure.core") sq)))))
                    r (ed-go b f (+ c 1))]
                (recur (+ i 1) (__vs-jsConcat p2 (js-nth r 0)) nsq (js-nth r 1)))))
        (accumulator-2 pairs c)))))
(defn ed-seq [binding expr ctr]
  (if (ed-has-amp? binding) (ed-seq-walk binding expr ctr) (ed-seq-nth binding expr ctr)))
(defn ed-seq-nth [binding expr ctr]
  (let [tmp (reader-symbol (str "vec__" ctr))
        len (polymorphic-count binding)]
    (loop [i 0 idx 0
           pairs (accumulator-1 (accumulator-2 tmp expr))
           c (+ ctr 1)]
      (if (< i len)
        (let [b (polymorphic-nth binding i)]
          (cond
            (and (reader-symbol? b) (= (reader-symbol-name b) "&"))
              (let [restSym (polymorphic-nth binding (+ i 1))
                    st (if restSym
                         (let [restExpr (make-list (accumulator-2 (vs.reader-host/sym "seq" "clojure.core")
                                                                  (make-list (accumulator-3 (reader-symbol "drop") idx tmp))))
                               r (ed-go restSym restExpr c)]
                           (accumulator-2 (__vs-jsConcat pairs (js-nth r 0)) (js-nth r 1)))
                         (accumulator-2 pairs c))
                    pairs1 (js-nth st 0)
                    c1     (js-nth st 1)
                    asKw   (polymorphic-nth binding (+ i 2))]
                (if (and asKw (reader-keyword? asKw) (= (name asKw) "as"))
                  (let [r2 (ed-go (polymorphic-nth binding (+ i 3)) tmp c1)]
                    (recur (+ i 4) idx
                           (__vs-jsConcat pairs1 (js-nth r2 0)) (js-nth r2 1)))
                  (recur (+ i 2) idx pairs1 c1)))
            (and (reader-keyword? b) (= (name b) "as"))
              (let [r (ed-go (polymorphic-nth binding (+ i 1)) tmp c)]
                (recur (+ i 2) idx
                       (__vs-jsConcat pairs (js-nth r 0)) (js-nth r 1)))
            :else
              (let [nthExpr (make-list (accumulator-4 (vs.reader-host/sym "nth" "clojure.core") tmp idx nil))
                    r (ed-go b nthExpr c)]
                (recur (+ i 1) (+ idx 1)
                       (__vs-jsConcat pairs (js-nth r 0)) (js-nth r 1)))))
        (accumulator-2 pairs c)))))

;; map destructure — tmp=map__<ctr>, then :keys/:strs/:syms/:as/:or/default.
;; Returns (jsArr pairs nextCtr).
(defn ed-map [binding expr ctr]
  (let [tmp (reader-symbol (str "map__" ctr))
        len (polymorphic-count binding)]
    (loop [i 0
           ;; a seq bound by a map pattern is read as a map, as Clojure 1.11's destructure reads it:
           ;; (if (seq? m) (seq-to-map-for-destructuring m) m) — UP1 finish unit 6
           pairs (__vs-jsConcat (accumulator-1 (accumulator-2 tmp expr))
                                (accumulator-1 (accumulator-2 tmp
                                  (make-list (accumulator-4 (reader-symbol "if") (make-list (accumulator-2 (vs.reader-host/sym "seq?" "clojure.core") tmp))
                                                            (make-list (accumulator-2 (vs.reader-host/sym "seq-to-map-for-destructuring" "clojure.core") tmp))
                                                            tmp)))))
           c (+ ctr 1)]
      (if (< i len)
        (let [k (polymorphic-nth binding i)
              v (polymorphic-nth binding (+ i 1))]
          (cond
            (and (reader-keyword? k) (= (name k) "keys"))
              (recur (+ i 2) (ed-simple-keys pairs tmp v "keys" (vs.reader/keyword-ns k)) c)
            (and (reader-keyword? k) (= (name k) "strs"))
              (recur (+ i 2) (ed-simple-keys pairs tmp v "strs" nil) c)
            (and (reader-keyword? k) (= (name k) "syms"))
              (recur (+ i 2) (ed-simple-keys pairs tmp v "syms" (vs.reader/keyword-ns k)) c)
            (and (reader-keyword? k) (= (name k) "as"))
              (let [r (ed-go v tmp c)]
                (recur (+ i 2)
                       (__vs-jsConcat pairs (js-nth r 0)) (js-nth r 1)))
            (and (reader-keyword? k) (= (name k) "or"))
              (let [st (ed-apply-or pairs v c)]
                (recur (+ i 2) (js-nth st 0) (js-nth st 1)))
            ;; {target lookup-key}: the KEY of the binding map is the binding target, its VALUE the
            ;; key looked up — Clojure's `{a :a}` binds a to (get m :a), `{{:keys [x]} :n}` destructures
            ;; (get m :n). With the two swapped, `(let [{a :a} {:a 7}] a)` throws "Cannot destructure: :a"
            ;; (MEASURED on the compiled path: test/src-editing/weird.vs's destructure-all trapped).
            ;;
            :else
              (let [getExpr (make-list (accumulator-3 (vs.reader-host/sym "get" "clojure.core") tmp v))
                    r (ed-go k getExpr c)]
                (recur (+ i 2)
                       (__vs-jsConcat pairs (js-nth r 0)) (js-nth r 1)))))
        (accumulator-2 pairs c)))))

;; dispatch — symbol → single [[binding expr]] pair; vector → seq; map → map.
;; Returns (jsArr pairs nextCtr) so callers can thread the counter.
(defn ed-go [binding expr ctr]
  (cond
    (reader-symbol? binding)
      (accumulator-2 (accumulator-1 (accumulator-2 binding expr)) ctr)
    (form-vector? binding)
      (ed-seq binding expr ctr)
    (form-map? binding)
      (ed-map binding expr ctr)
    :else
      (throw (ex-info (str "Cannot destructure: " binding) nil))))

;; The bridge replacement (2-arg entry the consumers call): drop the threaded
;; counter, return the plain pairs array.
(defn expand-destructure [binding expr]
  (js-nth (ed-go binding expr 0) 0))

;; vs-analyze-list — the list head dispatch. Empty list → literal; a
;; wasm-interop form → its rewrite (vs-foreign-form); (.. …) threading → vs-unported-throw; unqualified head → special form
;; (vs-dispatch-special) then macro expansion (vs-analyze-macro-call,
;; nil ⇒ not a macro); otherwise the tail.
;; ── L12 C7 (JIT-03 family, NF2b): an immediately-applied fn literal is a let ─────────────────────────────────────────────
;; `((fn [p …] body …) a …)` is `(let [p a …] body …)` — the same value, no closure. MEASURED on the landed builder
;; (2026-10-13): `(let [a 1 b 2 c 3 d 4 e 5] ((fn [] (+ a b c d e))))` and the one-param form gap the emitter (`vs -e`:
;; rc 77 `vs.jit-wasm/emit-gap`, a closure of five or more captures: u.C0..u.C4 span four) and, through `vs compile`, emit a
;; module `wasm-validate` refuses ("type mismatch in local.set, expected [f64] but got [i32]"); the same closures bound by a
;; let, returned or passed to a fn compile and answer. The rewrite runs only where it is exact: the fn has no name and one
;; arity, every param is a plain unqualified symbol (not `&`), the call passes as many args as params, no arg form names a
;; param (a let's later init would read the earlier param, a call's arg reads the outer binding), and no `recur` and no map or
;; set literal (`{:pre …}`, a `recur` inside a literal) appears in the body (a recur in a fn body targets the fn, in a let
;; the enclosing loop), and the param vector carries no ^long / ^double return hint (iife-ret-hint?). Anything else keeps
;; its closure path, as before.
(defn iife-sym-in? [x nm]                       ;; a symbol named nm (unqualified) in x; a map / set literal counts (its parts are not read)
  (cond
    (reader-symbol? x) (and (nil? (reader-symbol-ns x)) (= (reader-symbol-name x) nm))
    (or (form-list? x) (form-vector? x))
      (loop [i 0]
        (cond (>= i (form-count x)) false
              (iife-sym-in? (form-nth x i) nm) true
              :else (recur (+ i 1))))
    (or (form-map? x) (form-set? x)) true
    :else false))
(defn iife-params-ok? [ps]                      ;; every param a plain symbol, none the rest marker
  (loop [i 0]
    (cond (>= i (form-count ps)) true
          (let [p (form-nth ps i)]
            (and (reader-symbol? p) (nil? (reader-symbol-ns p)) (not (= (reader-symbol-name p) "&")))) (recur (+ i 1))
          :else false)))
(defn iife-arg-names? [form nm]                 ;; nm in an arg of the call (elements 1.. of form)
  (loop [i 1]
    (cond (>= i (form-count form)) false
          (iife-sym-in? (form-nth form i) nm) true
          :else (recur (+ i 1)))))
(defn iife-args-clear? [form ps]                ;; no param name occurs in any arg
  (loop [j 0]
    (cond (>= j (form-count ps)) true
          (iife-arg-names? form (reader-symbol-name (form-nth ps j))) false
          :else (recur (+ j 1)))))
(defn iife-body-clear? [fh]                     ;; the fn's body forms (elements 2..) hold no recur
  (loop [i 2]
    (cond (>= i (form-count fh)) true
          (iife-sym-in? (form-nth fh i) "recur") false
          :else (recur (+ i 1)))))
;; the param vector carries a ^long / ^double RETURN hint (UP1 A2 slice 6): the conversion is the fn arity's
;; (num-ret-conv over vs-fn-arity's params), and a let has no return to convert — the call keeps its closure path.
;; MEASURED before (builder f1e5bf58, pkt_a2_numbers_test primitive-return-hints): ((fn ^long [x] x) 18446744073709551616N)
;; answered the BigInt whole, the fn having become (let [x …] x)
(defn iife-ret-hint? [ps]
  (let [m (.-_meta ps)]
    (if m (if (num-hint-conv (vs.analyzer-scope/meta-get m "tag")) true false) false)))
(defn iife-bindings [form ps n]                 ;; the let's binding vector: p0 a0 p1 a1 …
  (make-vector
    (loop [i 0 acc (reader-accum-new)]
      (if (< i n)
        (recur (+ i 1) (reader-accum-push (reader-accum-push acc (form-nth ps i)) (form-nth form (+ i 1))))
        acc))))
(defn iife-let-form [form scope]                ;; the let form for the call `form`, or nil when its head is not an exact IIFE
  (let [fh (form-nth form 0)]
    (if (and (form-list? fh) (>= (form-count fh) 2)
             (reader-symbol? (form-nth fh 0)) (nil? (reader-symbol-ns (form-nth fh 0)))
             (= (reader-symbol-name (form-nth fh 0)) "fn")
             (not (local-head? "fn" scope))
             (form-vector? (form-nth fh 1)))
      (let [ps (form-nth fh 1)
            n  (form-count ps)]
        (if (and (= n (- (form-count form) 1))
                 (iife-params-ok? ps)
                 (not (iife-ret-hint? ps))
                 (iife-args-clear? form ps)
                 (iife-body-clear? fh))
          (make-list (mx-acc-onto (reader-accum-push (reader-accum-push (reader-accum-new) (vs.reader-host/sym "let" nil))
                                                     (iife-bindings form ps n))
                                  fh 2 (form-count fh)))
          nil))
      nil)))

;; (clojure.core/<n> …) / (cljs.core/<n> …): the core's form — the bare form analyzed, except where the namespace
;; replaced the bare name of a special form (F1, special-head-replaced?): there the special form is dispatched itself,
;; so a builtin expansion (macros.vs -core-sym) or a syntax-quote's `deftype never reaches the namespace's own macro
;; (clojure.core/locking x …) and the two monitor forms are the JAVA SYNC lowering itself (java-sync-form), never the bare
;; form re-analyzed: a namespace that refers a macro named locking (eve.host's) would expand it again. MEASURED before
;; (EM4 held half, committed builder): eve.host's core/clojure locking, `(clojure.core/locking v (+ 1 2))`, ran as a call
;; of an unbound fn — RUN-TRIP form 14 locking — since java-sync-form? takes a bare head only
(defn core-sync-name? [nm] (or (= nm "locking") (= nm "monitor-enter") (= nm "monitor-exit")))
(defn core-head-form [form scope ns opts]
  (let [bf (cljs-bare-head form)
        nm (reader-symbol-name (form-nth form 0))]
    (cond
      (and (special-form-name? nm) (special-head-replaced? nm (form-nth bf 0) ns))
      (vs-dispatch-special nm bf scope ns opts)
      (and (core-sync-name? nm) (> (form-count form) 1))
      (vs-analyze (java-sync-form (form-nth bf 0) bf) scope ns opts)
      :else (vs-analyze bf scope ns opts))))
(defn vs-analyze-list [form scope ns opts]
  (do
    (if (= (form-count form) 0)
      (make-literal-node form)
      (let [head (form-nth form 0)
            uname (if (and (reader-symbol? head) (not (reader-symbol-ns head)))
                    (reader-symbol-name head)
                    nil)
            cw (if (and uname (cljs-lowering? ns))
                 (cljs-special-form uname form scope ns)
                 nil)
            fw (if (reader-symbol? head)
                 (vs-foreign-form form head uname scope ns)
                 nil)
            qm (if (and (reader-symbol? head) (reader-symbol-ns head))
                 (mx-macro-for-head head ns)
                 nil)
            ;; a qualified head naming a carried namespace's macro (clojure.repl/doc, clojure.template/do-template …): it
            ;; never reaches vs-analyze-macro-call, which bare heads take (UP1 finish unit 2; MEASURED on bake 2, 73fe62f4:
            ;; (clojure.repl/doc map) ran as a call — RUN-TRIP clojure.repl/doc, c0368 c0369 c0113 c0114 c1536)
            cq (if (and (nil? qm) (reader-symbol? head) (reader-symbol-ns head))
                 (carried-macro-qname head ns scope)
                 nil)
            iife (if (form-list? head) (iife-let-form form scope) nil)]  ;; L12 C7: ((fn [p …] body) a …) as a let, when exact
        (cond
          (nil? head) (vs-compile-error! "Can't call nil")  ;; Clojure's compiler refuses a nil head: `(nil 1)` (L12 C3, JIT-04)
          iife (vs-analyze iife scope ns opts)
          (dialect-directive? head) (dialect-directive! form)  ;; (--vs-dialect "cljs"): CLJS INTEROP's dialect (end of file)
          (sq-nested? form) (vs-syntax-quote form scope ns opts)  ;; `x — the reader's (clojure.core/syntax-quote x) (UP1 D3)
          cw (vs-analyze cw scope ns opts)  ;; (new js/X …), (exists? js/x), (defmacro …), (satisfies? IMeta x)
          (and (cljs-lowering? ns) (cljs-core-head? head ns))
          (core-head-form form scope ns opts)  ;; (cljs.core/let …), (core/when …): the special form, the macro
          fw (vs-analyze fw scope ns opts)  ;; (wasm/call …), (.m alias …), (wasm/deflayout …), (wasm/read …) (THE FOREIGN MODULES)
          qm (vs-analyze (mx-expand qm form scope ns) scope ns opts)  ;; (alias/m …), (ns/m …): a user macro (UP1 D2)
          cq
          (vs-analyze (rt-loc-macro (apply-macro cq form) form cq) scope ns opts)
          (clj-core-head? head ns)
          (core-head-form form scope ns opts)  ;; (clojure.core/let …), (clojure.core/when …) (UP1 D3)
          (threading-dots? form)
          (vs-analyze (dots-form form scope ns) scope ns opts)
          (and uname (special-form-name? uname) (special-head-replaced? uname head ns))
          (let [m (vs-analyze-macro-call form scope ns opts)]  ;; F1: the namespace's own meaning of the name
            (if m m (vs-analyze-list-tail head form scope ns opts)))
          (and uname (special-form-name? uname))
          (if (and (not (head-never-shadowed? uname)) (local-head? uname scope))
            (vs-analyze-list-tail head form scope ns opts)  ;; a local of a macro-like special name (F3)
            (vs-dispatch-special uname form scope ns opts))
          (and (= uname "defmacro") (not (local-head? uname scope)))
          (do
            (check-reserved-defmacro form ns)
            (vs-analyze-defmacro form scope ns opts))  ;; registered, and its macro fn defined (UP1 D2)
          (and (= uname "definline") (not (local-head? uname scope))
               (nil? (mx-macro-for-head head ns)))
          (vs-analyze (mx-definline form ns) scope ns opts)  ;; a defn, its body the template's expansion (UP1 D2)
          uname
          (let [fm (mx-fold-macroexpand form scope ns)  ;; (macroexpand-1 (quote …)): a constant, folded (UP1 D2)
                m (if (nil? fm) (vs-analyze-macro-call form scope ns opts) nil)]
            (cond
              fm (vs-analyze fm scope ns opts)
              m m
              :else (vs-analyze-list-tail head form scope ns opts)))
          :else (vs-analyze-list-tail head form scope ns opts))))))

;; (clojure.core/let …), (clojure.core/when …), (clojure.core/defmacro …): a special form or a built-in macro named
;; through clojure.core (or cljs.core), spelled out or through an alias, is that form — what a syntax-quote template
;; writes for `let, `when, `defmacro (Clojure's reader qualifies a core macro's name: SYNTAX-QUOTE, end of file).
;; MEASURED before (builder f87257fc): `(clojure.core/letfn …)` analyzed as a call of a var and tripped.
;; The comparison family is left qualified: a call of two operands is the core fn's (vs.macros/builtin-macro-form?), and
;; bare it would reach a def of the same name in this namespace — case-helpers.vs spells `clojure.core/=` for that.
(defn clj-core-head? [head ns]
  (and (reader-symbol? head) (not (nil? (reader-symbol-ns head)))
       (mx-core-ns? (reader-symbol-ns head) ns)
       (let [nm (reader-symbol-name head)]
         (and (not (or (= nm "=") (= nm "not=") (= nm "<") (= nm "<=") (= nm ">") (= nm ">=")))
              (or (special-form-name? nm) (not (nil? (lookup-macro nm))) (= nm "defmacro") (core-sync-name? nm))))))

;; ══ THE WHOLE-PROGRAM HOOK (L11 C3) ═══════════════════════════════════════════════════════════════════════════════
;; VSv1 ran every top-level form of a program through `autoWalkForm` before it analyzed it (analyzer.js:3295-3303@1b37d45e,
;; analyzeProgram: `const _AUTO_WALK = true; const walked = _AUTO_WALK ? autoWalkForm(form) : form;`; macros.js:2308-2310): a
;; `->>` chain became a fused, parallel-safe `auto-par>>`, a `->` an `auto>`, with no call written by the author
;; (docs/auto-par-fuse/README.md "the par-fold rewrite is on by default"). U2.2 HOOK retargets the threaded
;; shape: the parallel expansion is retired — a `->>` chain whose threaded expansion is a fold is claimed by
;; F1 below (the normaliser learns the threaded shape), every other `->>` chain becomes the sequential
;; `auto>>`, and the `auto-par>>` shape and its cost gate are deleted (vs.macros). The hook is the
;; first arm of vs-analyze below: a form at the unit's ROOT scope (a top-level form, or a child of a top-level `do`, which
;; is unrolled) of a static unit's program namespace is replaced by `vs.macros/auto-walk-form` of it, once.
;;   - `auto-walk-busy` is true while a walked form is analyzed, so the form's own children (analyzed at the same root
;;     scope: a def's init, a do's forms) and the macro expansions in it are not walked again — VSv1 walked the raw
;;     top-level form only. (An atom, as def-meta-kind: the analyzer runs single-threaded at compile time.)
;;   - the compiler's own namespaces (vs.*) are never walked: the chain compiles the corpus through this same analyzer,
;;     and a walked jit_wasm.vs is a different compiler. A namespace opts out with ^{:vs/auto-walk false} on its ns form.
;;   - only a form that holds a `->>` / `->` is walked, and ns / require / defmacro forms never: a walk rebuilds every list
;;     it passes through (the reader's source locations go with them), which a form with nothing to rewrite does not need.
;;   - a `(quote …)`, a `(syntax-quote …)` and a `(no-fuse …)` form are not entered (vs.macros/auto-walk-list).
(def auto-walk-busy (atom false))
(defn auto-walk-skip-head? [nm]
  (or (= nm "ns") (= nm "in-ns") (= nm "require") (= nm "use") (= nm "refer") (= nm "alias") (= nm "refer-clojure")
      (= nm "import") (= nm "defmacro") (= nm "quote") (= nm "syntax-quote") (= nm "no-fuse")))
;; does the form hold a `->>` or `->` call outside a quoted / no-fuse form
(defn auto-walk-has? [form]
  (if (form-list? form)
    (let [n (form-count form)
          h (if (> n 0) (form-nth form 0) nil)
          hn (if (if (nil? h) false (reader-symbol? h)) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) nil) nil)]
      (if (nil? hn)
        (loop [i 0] (if (< i n) (if (auto-walk-has? (form-nth form i)) true (recur (+ i 1))) false))
        (if (or (= hn "->>") (= hn "->"))
          true
          (if (auto-walk-skip-head? hn)
            false
            (loop [i 1] (if (< i n) (if (auto-walk-has? (form-nth form i)) true (recur (+ i 1))) false))))))
    (if (form-vector? form)
      (let [n (form-count form)]
        (loop [i 0] (if (< i n) (if (auto-walk-has? (form-nth form i)) true (recur (+ i 1))) false)))
      false)))
;; the namespace's ns-form metadata says ^{:vs/auto-walk false}
(defn auto-walk-off? [ns]
  (let [m (vs.analyzer-scope/nsc-meta ns)]
    (if (if (nil? m) false (form-map? m))
      (let [n (form-count m)]
        (loop [i 0]
          (if (< (+ i 1) n)
            (let [k (form-nth m i)]
              (if (if (reader-keyword? k) (= (vs-kw-text k) "vs/auto-walk") false)
                (if (= (form-nth m (+ i 1)) false) true (recur (+ i 2)))
                (recur (+ i 2))))
            false)))
      false)))
;; ══ F1 — THE FUSED FOLD: the trigger, the symbol check and the purity gate (c-speed Unit 1; vs/bench/runs-2026-11-05/
;; cspeed/PLAN.md §2.C F1, §3 Unit 1). The emitter is vs.macros/auto-walk-fold (its SPEC and the site it writes are
;; described there). The hook below walks a top-level form that holds a (reduce …) / (transduce …) call (f1-has?) once,
;; BEFORE the ->> / -> walk, and rewrites each site:
;;   (reduce F INIT CHAIN)   CHAIN = (map g C) | (filter p C) | (remove p C) | (keep g C), C another CHAIN or the seed X;
;;                           at least one step; 2-arity reduce and a multi-collection map are left alone
;;   (transduce XF F INIT X) XF = (map g) | (filter p) | (remove p) | (keep g), or (comp XF…) of them
;; THE THREADED SHAPE (U2.2 HOOK). A `->>` chain is read as its thread-last expansion (f1-thread-last-expand)
;; wherever F1 looks: f1-has? expands a `->>`-headed form before testing it, f1-walk walks a `->>` form's
;; expansion, and f1-site's reduce chain expands a `->>` source in place — so (->> X (map g) (reduce F INIT)),
;; (reduce F INIT (->> X (map g))) and the nested spelling are one site, under the same symbol check and
;; purity gate. A chain whose expansion holds no site is left as written for the arrow walk (sequential).
;; F6 FWD (U2.2, below f1-walk-top) records, for every root form of a program namespace, the def-elision
;; edge facts: which of the unit's defs the form's folds take as their seed, and which it reads any other
;; way. Per-root-form order (C-11): FWD edge recording (in auto-walk-eligible?, beside f1-note-def!) →
;; F1 sites → the arrow walk.
;; THE SYMBOL CHECK. reduce, transduce, comp and the four step names count only as clojure.core's: spelled bare with no
;; local binding of the name in scope (the walk's locals, f1-form-locals: every name a fn / letfn's params bind, every
;; symbol of every direct vector child of an enclosing form, catch's and as->'s name, areduce's and amap's index and
;; result — over-approximated, so a name bound anywhere in an enclosing binding form refuses the site), not defined in
;; this namespace (vs.analyzer-scope/nsc-defs-has?), referred from the core (nsc-core-referred?: not under
;; :refer-clojure :exclude / :only) and no user macro of the name; or spelled through clojure.core (mx-core-ns?). The
;; bare names the emitter writes (< inc dec = + long let loop defn if recur) pass the same check at the site, or the
;; site is left as written (f1-emit-names-ok?).
;; THE PURITY GATE (reduce only). Clojure's chunked seqs realise a chunk of (map g …) ahead of F, so fusing reorders g
;; against F; a reduce site is rewritten only when every step fn infers as pure WHEN CALLED (f1-arg-purity): a keyword;
;; a symbol no local binds whose var is a pure clojure.core / clojure.string fn or a defn of this unit whose body
;; inferred pure (f1-note-def!, every root-scope defn as it is analyzed; unknown when the name is ^:dynamic / ^:redef,
;; is defined again with another verdict, or a with-redefs of the namespace named it); a fn literal whose body infers
;; pure; a map / set / vector literal of pure items; a core fn builder (comp partial complement juxt constantly fnil
;; every-pred some-fn) of pure fns. Any other expression is unknown, however purely it evaluates — (if debug log
;; identity) evaluates purely to a fn that prints. The inference (f1-purity) is the analyzer's,
;; namespace-aware (vs.macros/purity-infer reads names without their namespace and takes a local call head as pure, so it
;; cannot serve here): a call is pure when its head is a pure var and its arguments are pure; a call of a local is unknown
;; (the local may hold any fn); an argument of a core fn that calls its fn arguments (f1-hof?) is pure only when it is a
;; pure fn by itself (a local there is unknown); throw / set! / a user macro / interop are not pure. transduce applies
;; its transducers to one element at a time, as the fused loop does, so its sites need no gate.
;; THE SWITCH. VS_F1=0 turns all of F1 off (no def is noted, no site rewritten); unset or any other value, it is on.
;; Read once a process, as wasm/backend.vs gap-why? reads VS_UNI_FRAME. (A plain atom: the analyzer is single-threaded
;; at compile time, the reason auto-walk-busy is one.)
(def f1-mode (atom 0))
(defn f1-on? []
  (let [m (deref f1-mode)]
    (if (= m 0)
      (let [b (not (= (System/getenv "VS_F1") "0"))]
        (reset! f1-mode (if b 2 1))
        b)
      (= m 2))))
;; the verdicts of the unit's defns, newest last: a list form of [qualified-name verdict] vectors (the mx-table idiom)
(def f1-verdicts (atom nil))
;; the generated arm-1 defns of the top-level form being walked, (do h…), nil for none; the sites numbered so far
(def f1-helpers (atom nil))
(def f1-sites (atom 0))
(defn f1-acc-from [f from to]   ;; elements [from, to) of a form, as an accumulator
  (loop [i from a (reader-accum-new)]
    (if (< i to) (recur (+ i 1) (reader-accum-push a (form-nth f i))) a)))
(defn f1-locals0 [] (make-vector (reader-accum-new)))
(defn f1-local? [locals nm]
  (let [n (form-count locals)]
    (loop [i 0] (if (< i n) (if (= (form-nth locals i) nm) true (recur (+ i 1))) false))))
(defn f1-join [a b] (vs.macros/purity-join a b))
;; is the symbol h clojure.core's nm (THE SYMBOL CHECK above)
(defn f1-core-head? [h nm locals ns]
  (if (reader-symbol? h)
    (if (= (reader-symbol-name h) nm)
      (if (nil? (reader-symbol-ns h))
        (and (not (f1-local? locals nm))
             (not (vs.analyzer-scope/nsc-defs-has? ns nm))
             (vs.analyzer-scope/nsc-core-referred? ns nm)
             (nil? (mx-macro-for-head h ns)))
        (mx-core-ns? (reader-symbol-ns h) ns))
      false)
    false))
;; the qualified name the symbol s names at the root of ns: this namespace's def, a refer's target, an alias's, or
;; clojure.core's (any other bare name; its roster says whether it is a core fn); nil when none
(defn f1-qname [s ns]
  (let [nm (reader-symbol-name s)
        sn (reader-symbol-ns s)]
    (if (nil? sn)
      (if (vs.analyzer-scope/nsc-defs-has? ns nm)
        (str (vs.analyzer-scope/nsc-name ns) "/" nm)
        (let [r (vs.analyzer-scope/nsc-resolve-refer ns nm)]
          (if (nil? r)
            (if (vs.analyzer-scope/nsc-core-referred? ns nm) (str "clojure.core/" nm) nil)
            r)))
      (if (= sn "js")
        nil
        (let [a (vs.analyzer-scope/nsc-resolve-alias ns sn)
              t (if (nil? a) sn a)]
          (str (if (= t "cljs.core") "clojure.core" t) "/" nm))))))
;; clojure.core fns that call their fn arguments: an argument of one is pure only when it is a pure fn by itself
(defn f1-hof? [nm]
  (or (= nm "map") (= nm "mapv") (= nm "filter") (= nm "filterv") (= nm "remove") (= nm "keep") (= nm "keep-indexed")
      (= nm "map-indexed") (= nm "mapcat") (= nm "reduce") (= nm "reduce-kv") (= nm "reductions") (= nm "transduce")
      (= nm "sequence") (= nm "into") (= nm "eduction") (= nm "apply") (= nm "comp") (= nm "partial") (= nm "complement")
      (= nm "juxt") (= nm "fnil") (= nm "every-pred") (= nm "some-fn") (= nm "sort") (= nm "sort-by") (= nm "group-by")
      (= nm "partition-by") (= nm "take-while") (= nm "drop-while") (= nm "split-with") (= nm "some") (= nm "every?")
      (= nm "not-any?") (= nm "not-every?") (= nm "run!") (= nm "update") (= nm "update-in") (= nm "iterate")
      (= nm "repeatedly") (= nm "memoize") (= nm "max-key") (= nm "min-key") (= nm "merge-with") (= nm "trampoline")
      (= nm "swap!") (= nm "vswap!")))
;; clojure.core fns with no effect the vs.macros roster does not name
(defn f1-core-extra-pure? [nm]
  (or (= nm "parse-long") (= nm "parse-double") (= nm "parse-boolean") (= nm "char") (= nm "int") (= nm "long")
      (= nm "double") (= nm "num") (= nm "identical?") (= nm "keyword") (= nm "symbol") (= nm "name") (= nm "namespace")
      (= nm "subvec") (= nm "nthrest") (= nm "nthnext") (= nm "unchecked-add") (= nm "unchecked-subtract")
      (= nm "unchecked-multiply") (= nm "unchecked-inc") (= nm "unchecked-dec") (= nm "unchecked-negate") (= nm "int?")
      (= nm "pos-int?") (= nm "neg-int?") (= nm "nat-int?") (= nm "boolean?") (= nm "char?") (= nm "fn?") (= nm "ifn?")
      (= nm "double?") (= nm "some") (= nm "every?") (= nm "not-any?") (= nm "not-every?") (= nm "max-key")
      (= nm "min-key") (= nm "zipmap") (= nm "list*") (= nm "hash") (= nm "transient") (= nm "persistent!")))
;; clojure.string fns with no effect (replace / replace-first / escape take a fn and are left out)
(defn f1-string-pure? [nm]
  (or (= nm "index-of") (= nm "last-index-of") (= nm "split-lines") (= nm "split") (= nm "join") (= nm "upper-case")
      (= nm "lower-case") (= nm "capitalize") (= nm "trim") (= nm "triml") (= nm "trimr") (= nm "trim-newline")
      (= nm "blank?") (= nm "starts-with?") (= nm "ends-with?") (= nm "includes?") (= nm "reverse")))
(defn f1-core-verdict [nm]
  (let [v (vs.macros/purity-sym (vs.reader-host/sym nm nil) nil nil)]
    (if (= v "unknown") (if (f1-core-extra-pure? nm) "pure" "unknown") v)))
(defn f1-verdict-find [q]   ;; the newest verdict noted for q, nil when none
  (let [cur (deref f1-verdicts)]
    (if (nil? cur)
      nil
      (loop [i (- (form-count cur) 1)]
        (if (< i 0)
          nil
          (let [e (form-nth cur i)] (if (= (form-nth e 0) q) (form-nth e 1) (recur (- i 1)))))))))
(defn f1-verdict-of [q]   ;; the newest verdict noted for q, "unknown" when none
  (let [v (f1-verdict-find q)] (if (nil? v) "unknown" v)))
;; note v for ns/nm. A name noted again with another verdict is a redefinition: it is noted "unknown", and every later
;; note of it joins that (a site analyzed after it never reads it as pure). The same verdict again is no note: every
;; defn is noted twice by design — as the defn, then as the (def name (fn …)) its expansion analyzes at the root scope
;; (vs-analyze-expansion → vs-analyze → auto-walk-eligible?), both over the same body.
(defn f1-verdict! [ns nm v]
  (let [q (str (vs.analyzer-scope/nsc-name ns) "/" nm)
        old (f1-verdict-find q)]
    (if (if (nil? old) false (or (= old v) (= old "unknown")))
      nil
      (let [cur (deref f1-verdicts)
            a (if (nil? cur) (reader-accum-new) (f1-acc-from cur 0 (form-count cur)))]
        (reset! f1-verdicts (make-list (reader-accum-push a (make-vector (accumulator-2 q (if (nil? old) v "unknown"))))))
        nil))))
;; the verdict for CALLING the var named q
;; RACE-NK FLAT U4b: vs.core/rt-typed-t — a record's or a deftype's map with its type mark, the body of the T--vs-new a
;; defrecord writes (macros.vs expand-deftype-leg-kh*: (vs.core/rt-typed-t {:vs-type "<ns>/T" :f f …} 1 <word>)) —
;; builds a new value from its arguments and touches nothing else, so a record's factory infers pure as a vector
;; literal does (MEASURED on R8: (->Stats …) in a fold's step left F1-OFF ? purity, and the ROW site never planned)
(defn f1-qverdict [q]
  (cond
    (nil? q) "unknown"
    (= q "vs.core/rt-typed-t") "pure"
    (string-starts-with? q "clojure.core/") (f1-core-verdict (substring-from q 13))
    (string-starts-with? q "clojure.string/") (if (f1-string-pure? (substring-from q 15)) "pure" "unknown")
    :else (f1-verdict-of q)))
;; the heads read structurally (their meaning is their children's), each spelled as clojure.core's
(defn f1-struct-name? [nm]
  (or (= nm "quote") (= nm "comment") (= nm "if") (= nm "do") (= nm "when") (= nm "when-not") (= nm "if-not")
      (= nm "cond") (= nm "and") (= nm "or") (= nm "recur") (= nm "case") (= nm "let") (= nm "let*") (= nm "loop")
      (= nm "loop*") (= nm "when-let") (= nm "if-let") (= nm "when-some") (= nm "if-some") (= nm "when-first")
      (= nm "fn") (= nm "fn*") (= nm "try") (= nm "catch") (= nm "finally")))
(defn f1-fn-literal? [x locals ns]
  (if (form-list? x)
    (if (> (form-count x) 1)
      (let [h (form-nth x 0)]
        (or (f1-core-head? h "fn" locals ns) (f1-core-head? h "fn*" locals ns)))
      false)
    false))
(declare f1-purity f1-arg-purity)
;; the join over f's elements from `from`, each in value position, or in a fn-calling core fn's argument position (hof?)
(defn f1-kids-purity [f from locals ns hof?]
  (let [n (form-count f)]
    (loop [i from v "pure"]
      (if (< i n)
        (let [x (form-nth f i)
              v2 (f1-join v (if hof? (f1-arg-purity x locals ns) (f1-purity x locals ns)))]
          (if (= v2 "impure") "impure" (recur (+ i 1) v2)))
        v))))
;; a fn's body: (fn name? [params] body…), (fn name? ([params] body…) …), and a defn's docstring / attr map skipped
(defn f1-fn-purity [f from locals ns]
  (let [n (form-count f)]
    (loop [i from v "pure" seen false]
      (if (< i n)
        (let [x (form-nth f i)]
          (cond
            (form-vector? x) (f1-kids-purity f (+ i 1) (vs.macros/add-binding-locals x locals) ns false)
            (if (form-list? x) (if (> (form-count x) 0) (form-vector? (form-nth x 0)) false) false)
              (recur (+ i 1) (f1-join v (f1-kids-purity x 1 (vs.macros/add-binding-locals (form-nth x 0) locals) ns false)) true)
            :else (recur (+ i 1) v seen)))
        (if seen v "unknown")))))
;; (let [b init …] body…) and the binding forms like it: each init sees the names bound before it, the body sees all
(defn f1-let-purity [f locals ns]
  (let [b (if (> (form-count f) 1) (form-nth f 1) nil)]
    (if (if (nil? b) false (form-vector? b))
      (let [nb (form-count b)]
        (loop [i 0 v "pure" l locals]
          (if (< (+ i 1) nb)
            (let [v2 (f1-join v (f1-purity (form-nth b (+ i 1)) l ns))]
              (if (= v2 "impure") "impure" (recur (+ i 2) v2 (vs.macros/add-binding-locals (form-nth b i) l))))
            (f1-join v (f1-kids-purity f 2 l ns false)))))
      "unknown")))
(defn f1-struct-purity [f nm locals ns]
  (cond
    (or (= nm "quote") (= nm "comment")) "pure"
    (or (= nm "let") (= nm "let*") (= nm "loop") (= nm "loop*") (= nm "when-let") (= nm "if-let") (= nm "when-some")
        (= nm "if-some") (= nm "when-first"))
      (f1-let-purity f locals ns)
    (or (= nm "fn") (= nm "fn*"))
      (let [l (if (if (> (form-count f) 1) (reader-symbol? (form-nth f 1)) false)
                (vs.macros/add-binding-locals (form-nth f 1) locals)
                locals)]
        (f1-fn-purity f 1 l ns))
    (= nm "catch")
      (if (> (form-count f) 2) (f1-kids-purity f 3 (vs.macros/add-binding-locals (form-nth f 2) locals) ns false) "unknown")
    :else (f1-kids-purity f 1 locals ns false)))
;; PAIR13-ROWF1 (box 2026-11-16): THE TRANSIENT-LOCAL FOLD (see pair13/apply_rowf1.py's header)
(declare agg-defs f6-direct-def-ent f6-direct-flag? f6-row-defn-parts f1-step-kind f1-step-pure? f1-thread-form? f1-thread-last-expand)
(defn f1-tl-mut-name [nm]
  (cond (= nm "assoc!") "assoc" (= nm "conj!") "conj" (= nm "dissoc!") "dissoc" (= nm "disj!") "disj" :else nil))
;; x with every (assoc!|conj!|dissoc!|disj! ACC …) of clojure.core's, ACC the bare symbol named acc, spelled as its
;; persistent twin (clojure.core/assoc …) — a reading for the purity gate only, never emitted
(defn f1-tl-rewrite [x acc ns]
  (cond
    (form-list? x)
      (let [n (form-count x)
            h (if (> n 1) (form-nth x 0) nil)
            m (if (if (nil? h) false (if (reader-symbol? h) (nil? (reader-symbol-ns h)) false))
                (f1-tl-mut-name (reader-symbol-name h)) nil)
            hit (if (nil? m)
                  false
                  (if (f1-core-head? h (reader-symbol-name h) (f1-locals0) ns)
                    (if (reader-symbol? (form-nth x 1)) (= (reader-symbol-name (form-nth x 1)) acc) false)
                    false))]
        (make-list (loop [i 0 a (reader-accum-new)]
                     (if (< i n)
                       (recur (+ i 1) (reader-accum-push a (if (if hit (= i 0) false)
                                                             (vs.reader-host/sym m "clojure.core")
                                                             (f1-tl-rewrite (form-nth x i) acc ns))))
                       a))))
    (form-vector? x)
      (make-vector (loop [i 0 a (reader-accum-new)]
                     (if (< i (form-count x)) (recur (+ i 1) (reader-accum-push a (f1-tl-rewrite (form-nth x i) acc ns))) a)))
    :else x))
;; the verdict for RF called as a transient-local fold's step: RF a bare name of a unit defn of ONE arity [acc x] and
;; one body (not dynamic, not a macro, no local of the name, no with-redefs of it), its body read through f1-tl-rewrite
(defn f1-tl-rf-purity [rf locals ns]
  (if (if (reader-symbol? rf) (nil? (reader-symbol-ns rf)) false)
    (let [nm (reader-symbol-name rf)]
      (if (or (f1-local? locals nm) (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-redef/" nm)))
        "unknown"
        (let [d (deref agg-defs)
              e (if (nil? d) nil (f6-direct-def-ent d (str (vs.analyzer-scope/nsc-name ns) "/" nm)))
              parts (if (nil? e)
                      nil
                      (if (or (f6-direct-flag? (form-nth e 2) :dynamic) (f6-direct-flag? (form-nth e 2) :macro))
                        nil
                        (f6-row-defn-parts (form-nth e 1))))
              ps (if (nil? parts) nil (form-nth parts 0))]
          (if (if (nil? ps) false (if (= (form-count ps) 2) (reader-symbol? (form-nth ps 0)) false))
            (f1-fn-purity (make-list (accumulator-3 (vs.reader-host/sym "fn" "clojure.core") ps
                                                    (f1-tl-rewrite (form-nth parts 1) (reader-symbol-name (form-nth ps 0)) ns)))
                          1 locals ns)
            "unknown"))))
    "unknown"))
;; RF, (completing RF) or (completing RF fin) of clojure.core's
(defn f1-tl-rf [rf locals ns]
  (if (if (form-list? rf) (if (> (form-count rf) 1) (f1-core-head? (form-nth rf 0) "completing" locals ns) false) false)
    (cond
      (= (form-count rf) 2) (f1-tl-rf-purity (form-nth rf 1) locals ns)
      (= (form-count rf) 3) (f1-join (f1-tl-rf-purity (form-nth rf 1) locals ns) (f1-arg-purity (form-nth rf 2) locals ns))
      :else "unknown")
    (f1-tl-rf-purity rf locals ns)))
(defn f1-tl-init? [i locals ns]
  (if (if (form-list? i) (= (form-count i) 2) false)
    (if (f1-core-head? (form-nth i 0) "transient" locals ns)
      (let [e (form-nth i 1)] (if (or (form-map? e) (form-vector? e) (form-set? e)) (= (form-count e) 0) false))
      false)
    false))
;; the collection a transient-local fold consumes, read as F1's site reads a step chain: every step fn must be
;; step-pure, and the chain's source is a value read. (f1-purity of the chain as a HOF call judges EVERY argument
;; as called — f1-arg-purity of the source, a local, is "unknown" — so the verdict died on a value that is never
;; called. MEASURED, pair 13's first build: fold-chunk, (persistent! (reduce add-row (transient {})
;; (map parse-line lines))), noted "unknown" on the local lines alone; F1 then found no site in vanilla_stream's
;; stats def and ROW never armed.)
(defn f1-tl-coll-purity [c locals ns]
  (let [c (if (f1-thread-form? c locals ns) (f1-thread-last-expand c) c)
        kd (f1-step-kind c 3 locals ns)]
    (if (nil? kd)
      (f1-purity c locals ns)
      (f1-join (if (f1-step-pure? (form-nth c 1) locals ns) "pure" "unknown")
               (f1-tl-coll-purity (form-nth c 2) locals ns)))))
;; the argument x of a (persistent! x) call: a transient-local reduce / transduce, else x as F1 reads any form
(defn f1-tl-purity [x locals ns]
  (cond
    (if (form-list? x) (if (= (form-count x) 4) (f1-core-head? (form-nth x 0) "reduce" locals ns) false) false)
      (if (f1-tl-init? (form-nth x 2) locals ns)
        (f1-join (f1-tl-coll-purity (form-nth x 3) locals ns) (f1-tl-rf (form-nth x 1) locals ns))
        (f1-purity x locals ns))
    (if (form-list? x) (if (= (form-count x) 5) (f1-core-head? (form-nth x 0) "transduce" locals ns) false) false)
      (if (f1-tl-init? (form-nth x 3) locals ns)
        (f1-join (f1-join (f1-purity (form-nth x 1) locals ns) (f1-tl-coll-purity (form-nth x 4) locals ns))
                 (f1-tl-rf (form-nth x 2) locals ns))
        (f1-purity x locals ns))
    :else (f1-purity x locals ns)))
(defn f1-call-purity [f h locals ns]
  (let [nm (reader-symbol-name h)
        sn (reader-symbol-ns h)]
    (cond
      (if (nil? sn) (f1-local? locals nm) false) "unknown"
      (if (f1-struct-name? nm) (f1-core-head? h nm locals ns) false) (f1-struct-purity f nm locals ns)
      (not (nil? (mx-macro-for-head h ns))) "unknown"
      ;; a bare name with-redefs / with-redefs-fn marked (--vs-redef/<f>, mark-redef-vars!): its verdict at analysis is
      ;; no verdict at run time (PLAN §4) — f1-arg-purity's rule for a bare step, applied to a CALL of the name inside
      ;; a fn literal or any body the gate infers. C2 (2026-11-09, STATUS entry 5 C), MEASURED on bfbf1d2b221250a6:
      ;; #(rstep %) kept rstep's noted "pure" under a with-redefs of an earlier form, the site fused, and the fused loop
      ;; ran the redefined printing fn per element — "r 1 F 1 r 2 F 2 r 3 F 3 " against Clojure's (and VS_F1=0's)
      ;; "r 1 r 2 r 3 F 1 F 2 F 3 ". Pinned by fold_fusion_test.vs redefined-steps-called-from-a-fn-literal-keep-clojure-order.
      (if (nil? sn) (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-redef/" nm)) false) "unknown"
      ;; PAIR13-ROWF1 (box 2026-11-16): (persistent! <a transient-local fold>)
      (if (= nm "persistent!") (if (= (form-count f) 2) (f1-core-head? h "persistent!" locals ns) false) false)
        (f1-tl-purity (form-nth f 1) locals ns)
      :else
        (let [q (f1-qname h ns)
              v (f1-qverdict q)]
          (if (= v "pure")
            (f1-kids-purity f 1 locals ns (if (nil? q) false
                                              (if (string-starts-with? q "clojure.core/") (f1-hof? (substring-from q 13)) false)))
            v)))))
;; f in value position: "pure" | "impure" | "unknown". A symbol read is pure (a fn read is not a call of it).
(defn f1-purity [f locals ns]
  (cond
    (reader-symbol? f) "pure"
    (form-list? f)
      (let [n (form-count f)]
        (if (= n 0)
          "pure"
          (let [h (form-nth f 0)]
            (cond
              (reader-symbol? h) (f1-call-purity f h locals ns)
              (reader-keyword? h) (f1-kids-purity f 1 locals ns false)
              (or (form-vector? h) (form-map? h) (form-set? h)) (f1-kids-purity f 0 locals ns false)
              :else "unknown"))))
    (or (form-vector? f) (form-map? f) (form-set? f)) (f1-kids-purity f 0 locals ns false)
    :else "pure"))
;; clojure.core's fn builders: a call of one makes a fn that calls only its arguments
(defn f1-fn-builder? [h locals ns]
  (if (reader-symbol? h)
    (let [nm (reader-symbol-name h)]
      (if (or (= nm "comp") (= nm "partial") (= nm "complement") (= nm "juxt") (= nm "constantly") (= nm "fnil")
              (= nm "every-pred") (= nm "some-fn"))
        (f1-core-head? h nm locals ns)
        false))
    false))
;; f where it will be CALLED (a step fn, a fn-calling core fn's argument) — the verdict for CALLING the fn f evaluates
;; to, never for evaluating f: a keyword is pure; a symbol a local binds is unknown, as is a var a with-redefs of this
;; namespace marked (mark-redef-vars!), any other symbol its var's verdict; a fn literal its body's; a map / set / vector
;; literal (called, a lookup) its items'; a call of a core fn builder its arguments', each judged as called; anything
;; else unknown — (if debug log identity), (identity println), (get handlers :k) evaluate purely to a fn that may not
;; be pure
(defn f1-arg-purity [f locals ns]
  (cond
    (reader-keyword? f) "pure"
    (reader-symbol? f)
      (if (if (nil? (reader-symbol-ns f))
            (or (f1-local? locals (reader-symbol-name f))
                (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-redef/" (reader-symbol-name f))))
            false)
        "unknown"
        (f1-qverdict (f1-qname f ns)))
    (f1-fn-literal? f locals ns) (f1-purity f locals ns)
    (or (form-vector? f) (form-map? f) (form-set? f)) (f1-purity f locals ns)
    (if (form-list? f) (if (> (form-count f) 1) (f1-fn-builder? (form-nth f 0) locals ns) false) false)
      (f1-kids-purity f 1 locals ns true)
    :else "unknown"))
;; does the metadata FORM mf (a map form, or a (merge …) of them, as meta-form-private? reads) carry :dynamic or :redef
;; — a var a binding / with-redefs may rebind, so its verdict at analysis is no verdict at run time (PLAN §4: refusal for
;; dynamic or redefined names)
(defn f1-meta-rebind? [mf]
  (cond
    (nil? mf) false
    (form-map? mf)
      (loop [i 0]
        (if (< (+ i 1) (form-count mf))
          (let [k (form-nth mf i)]
            (if (if (reader-keyword? k) (or (= (.-name k) "dynamic") (= (.-name k) "redef")) false)
              (let [v (form-nth mf (+ i 1))] (if (nil? v) (recur (+ i 2)) (if (= v false) (recur (+ i 2)) true)))
              (recur (+ i 2))))
          false))
    (form-list? mf)
      (loop [i 0]
        (if (< i (form-count mf))
          (if (f1-meta-rebind? (form-nth mf i)) true (recur (+ i 1)))
          false))
    :else false))
;; the qualified name of the top-level def the walk is rewriting (auto-walk-analyze), nil for none: its rewritten form
;; (and that form's def expansion) is analyzed again while the walk is busy, and must not be noted over its source's
;; verdict — its new body calls the generated helper and vs.core, so it would read unknown and, as a second verdict,
;; mark the name redefined
(def f1-walk-q (atom nil))
;; the name a top-level (defn|defn-|def name …) defines, nil for any other form
(defn f1-top-name [form]
  (if (if (form-list? form) (if (> (form-count form) 2) (reader-symbol? (form-nth form 1)) false) false)
    (let [h (form-nth form 0)
          hn (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) "") "")]
      (if (or (= hn "defn") (= hn "defn-") (= hn "def")) (reader-symbol-name (form-nth form 1)) nil))
    nil))
;; note a root-scope (defn name …) / (def name (fn …)) of a program namespace: its verdict, for the gate's var lookups.
;; A self-call reads no verdict yet, so a recursive fn is unknown (conservative). A name carrying :dynamic or :redef
;; (on the name, or in a defn's attr map) is unknown; a name noted again with another verdict is unknown (f1-verdict!).
(defn f1-note-def! [form ns]
  (if (f1-on?)
    (if (form-list? form)
      (if (> (form-count form) 2)
        (let [h (form-nth form 0)
              nmf (form-nth form 1)]
          (if (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (reader-symbol? nmf) false) false)
            (let [hn (reader-symbol-name h)
                  nm (reader-symbol-name nmf)
                  wq (deref f1-walk-q)]
              (if (if (deref auto-walk-busy)
                    (if (nil? wq) false (= wq (str (vs.analyzer-scope/nsc-name ns) "/" nm)))
                    false)
                nil
                (let [n (form-count form)
                      a2 (form-nth form 2)
                      attr (cond (form-map? a2) a2
                                 (if (and (js-string? a2) (not (reader-symbol? a2))) (if (> n 3) (form-map? (form-nth form 3)) false) false) (form-nth form 3)
                                 :else nil)
                      rebind (or (f1-meta-rebind? (reader-symbol-meta-form nmf))
                                 (if (or (= hn "defn") (= hn "defn-")) (f1-meta-rebind? attr) false))]
                  (cond
                    (or (= hn "defn") (= hn "defn-"))
                      (f1-verdict! ns nm (if rebind "unknown" (f1-fn-purity form 2 (f1-locals0) ns)))
                    (= hn "def")
                      (let [init (form-nth form (- n 1))]
                        (f1-verdict! ns nm
                                     (if rebind
                                       "unknown"
                                       (if (f1-fn-literal? init (f1-locals0) ns) (f1-purity init (f1-locals0) ns) "unknown"))))
                    :else nil))))
            nil))
        nil)
      nil)
    nil))
;; the threaded shape (U2.2 HOOK): clojure.core/->> read as its expansion — a list step takes the
;; accumulated value as its LAST element, any other step wraps it as a call, exactly as the ->> macro
;; expands. Purely syntactic: the result is the form the author would have written unthreaded, and F1's
;; site recogniser, symbol check and purity gate then apply to it unchanged. f1-thread-form? is the
;; gate: a list of at least a seed and one step whose head passes THE SYMBOL CHECK for ->>.
(defn f1-thread-last-expand [form]
  (let [n (form-count form)]
    (loop [i 2 acc (form-nth form 1)]
      (if (< i n)
        (let [s (form-nth form i)]
          (recur (+ i 1)
                 (if (form-list? s)
                   (make-list (reader-accum-push (f1-acc-from s 0 (form-count s)) acc))
                   (make-list (reader-accum-push (reader-accum-push (reader-accum-new) s) acc)))))
        acc))))
(defn f1-thread-form? [f locals ns]
  (if (if (form-list? f) (> (form-count f) 1) false)
    (f1-core-head? (form-nth f 0) "->>" locals ns)
    false))
;; does the form hold a (reduce …) / (transduce …) call outside a quoted / no-fuse form — the cheap test; the walk
;; decides. A ->>-headed form is tested as its thread-last expansion (the threaded shape, U2.2 HOOK): the
;; expansion holds every subform of the chain, so a site in a step or in the seed is found the same way.
(defn f1-has? [form]
  (if (form-list? form)
    (let [n (form-count form)
          h (if (> n 0) (form-nth form 0) nil)
          hn (if (if (nil? h) false (reader-symbol? h)) (reader-symbol-name h) nil)]
      (if (if (= hn "->>") (> n 1) false)
        (f1-has? (f1-thread-last-expand form))
        (if (if (nil? hn) false (if (> n 3) (or (= hn "reduce") (= hn "transduce")) false))
          true
          (if (if (nil? hn) false (if (nil? (reader-symbol-ns h)) (or (auto-walk-skip-head? hn) (= hn "comment")) false))
            false
            (loop [i 0] (if (< i n) (if (f1-has? (form-nth form i)) true (recur (+ i 1))) false))))))
    (if (form-vector? form)
      (let [n (form-count form)]
        (loop [i 0] (if (< i n) (if (f1-has? (form-nth form i)) true (recur (+ i 1))) false)))
      false)))
;; the step name of c — a (map|filter|remove|keep f coll) of clojure.core (len 3), or the transducer (… f) (len 2) — else nil
;; why a transduce candidate's xf refused, when the refusal was not already named inside the walk: a
;; comp head that does not resolve to clojure.core's is head; anything else goes through the step
;; classifier (a symbol is reachability, a single step head is head)
(declare f1-why-mode f1-why? f1-why-off! f1-why-step-off! f1-fn-name)

(defn f1-why-xs-off! [xf locals ns]
  (if (f1-why?)
    (if (form-list? xf)
      (let [xh (if (> (form-count xf) 0) (form-nth xf 0) nil)]
        (if (if (reader-symbol? xh) (= (reader-symbol-name xh) "comp") false)
          (if (not (f1-core-head? xh "comp" locals ns))
            (f1-why-off! "head" "comp")
            nil)
          (f1-why-step-off! xf locals ns)))
      (f1-why-step-off! xf locals ns))
    nil))

;; why a step form refused: a symbol is a held stage (reachability); a list whose head is a step-family
;; name that does not resolve to clojure.core's is head; anything else names nothing
(defn f1-why-step-off! [e locals ns]
  (if (f1-why?)
    (cond
      (reader-symbol? e) (f1-why-off! "reachability" (reader-symbol-name e))
      (form-list? e)
      (let [eh (if (> (form-count e) 0) (form-nth e 0) nil)
            en (if (reader-symbol? eh) (reader-symbol-name eh) "")]
        (if (if (or (= en "map") (= en "filter") (= en "remove") (= en "keep"))
              (not (f1-core-head? eh en locals ns))
              false)
          (f1-why-off! "head" en)
          nil))
      :else nil)
    nil))

;; a bounded name for a fn form: its symbol's name, else "fn"
(defn f1-fn-name [g]
  (if (reader-symbol? g) (reader-symbol-name g) "fn"))

(defn f1-why-off! [gate detail]
  (if (f1-why?)
    (let [q (deref f1-walk-q)]
      (println "F1-OFF" (if (nil? q) "?" q) gate detail))
    nil))

(defn f1-why? []
  (let [m (deref f1-why-mode)]
    (if (= m 0)
      (let [b (= (System/getenv "VS_RUNG") "why")]
        (reset! f1-why-mode (if b 2 1))
        b)
      (= m 2))))

;; PAIR1-WHY-NAMING (the davinci adjudication's naming gate): under VS_RUNG=why, every candidate site
;; the walk refuses names its gate on the compile's stdout — F1-OFF <qualified-top> <gate> <detail>,
;; beside jit_wasm's RUNG-OFF lines. The gates: head (a site or step head spelled with a family name
;; does not resolve to clojure.core's), emit-names (a bare name the emitter writes fails the symbol
;; check at the site), purity (a reduce step fn infers not-pure), reachability (a transduce stage set
;; held in a symbol — bound to a local / var / def, not the inline form the walk decomposes). Read once
;; a process, f1-on?'s idiom; println only, so the walk's output is byte-identical with the why off.
(def f1-why-mode (atom 0))

(defn f1-step-kind [c len locals ns]
  (if (if (form-list? c) (= (form-count c) len) false)
    (let [h (form-nth c 0)
          nm (if (reader-symbol? h) (reader-symbol-name h) "")]
      (if (if (or (= nm "map") (= nm "filter") (= nm "remove") (= nm "keep")) (f1-core-head? h nm locals ns) false)
        nm
        nil))
    nil))
(defn f1-step-pure? [g locals ns]
  (if (f1-fn-literal? g locals ns)
    (= (f1-purity g locals ns) "pure")
    (= (f1-arg-purity g locals ns) "pure")))
;; the vector form v reversed
(defn f1-rev [v]
  (let [n (form-count v)]
    (make-vector (loop [i (- n 1) a (reader-accum-new)] (if (< i 0) a (recur (- i 1) (reader-accum-push a (form-nth v i))))))))
;; a site: [mode F INIT kinds fns X] (kinds / fns in the order an element meets them), else nil
(defn f1-site [f locals ns]
  (let [n (form-count f)
        h (form-nth f 0)
        hn (if (reader-symbol? h) (reader-symbol-name h) "")]
    ;; a candidate spelled reduce / transduce whose head does not resolve to clojure.core's: head
    (if (f1-why?)
      (if (or (if (= n 4)
                (if (= hn "reduce")
                  (not (f1-core-head? h "reduce" locals ns))
                  false)
                false)
              (if (= n 5)
                (if (= hn "transduce")
                  (not (f1-core-head? h "transduce" locals ns))
                  false)
                false))
        (f1-why-off! "head" hn)
        nil)
      nil)
    (cond
      (if (= n 4) (f1-core-head? h "reduce" locals ns) false)
      (let [ch (loop [c (form-nth f 3)
                      ks (reader-accum-new)
                      gs (reader-accum-new)
                      m 0]
                 (let [c (if (f1-thread-form? c locals ns)
                           (f1-thread-last-expand c)
                           c)
                       kd (f1-step-kind c 3 locals ns)]
                   (if (nil? kd)
                     (make-vector (accumulator-4 (make-vector ks)
                                                 (make-vector gs) c m))
                     (recur (form-nth c 2) (reader-accum-push ks kd)
                            (reader-accum-push gs (form-nth c 1)) (+ m 1)))))
            gs (form-nth ch 1)
            m (form-nth ch 3)]
        (if (= m 0)
          nil
          (let [bad (loop [i 0]
                      (if (< i m)
                        (if (f1-step-pure? (form-nth gs i) locals ns)
                          (recur (+ i 1))
                          i)
                        nil))]
            (if (nil? bad)
              (make-vector (accumulator-6 "reduce" (form-nth f 1) (form-nth f 2)
                                          (f1-rev (form-nth ch 0)) (f1-rev gs)
                                          (form-nth ch 2)))
              (do
                (f1-why-off! "purity" (f1-fn-name (form-nth gs bad)))
                nil)))))
      (if (= n 5) (f1-core-head? h "transduce" locals ns) false)
      (let [xf (form-nth f 1)
            one (f1-step-kind xf 2 locals ns)
            xs (if (nil? one)
                 (if (if (form-list? xf)
                       (if (> (form-count xf) 1)
                         (f1-core-head? (form-nth xf 0) "comp" locals ns)
                         false)
                       false)
                   (let [nx (form-count xf)]
                     (loop [i 1
                            ks (reader-accum-new)
                            gs (reader-accum-new)]
                       (if (< i nx)
                         (let [kd (f1-step-kind (form-nth xf i) 2 locals ns)]
                           (if (nil? kd)
                             (do
                               (f1-why-step-off! (form-nth xf i) locals ns)
                               nil)
                             (recur (+ i 1) (reader-accum-push ks kd)
                                    (reader-accum-push gs
                                                       (form-nth (form-nth xf i)
                                                                 1)))))
                         (make-vector (accumulator-2 (make-vector ks)
                                                     (make-vector gs))))))
                   nil)
                 (make-vector (accumulator-2 (make-vector (accumulator-1 one))
                                             (make-vector (accumulator-1 (form-nth xf 1))))))]
        (if (nil? xs)
          (do
            (f1-why-xs-off! xf locals ns)
            nil)
          (make-vector (accumulator-6 "transduce" (form-nth f 2) (form-nth f 3)
                                      (form-nth xs 0) (form-nth xs 1)
                                      (form-nth f 4)))))
      :else nil)))
(declare f1-walk)
;; the locals f's children see: every name a binding form of f binds (over-approximated — see THE SYMBOL CHECK)
(defn f1-form-locals [f locals]
  (let [n (form-count f)
        h (if (> n 0) (form-nth f 0) nil)
        hn (if (if (nil? h) false (reader-symbol? h)) (reader-symbol-name h) "")]
    (cond
      (or (= hn "fn") (= hn "fn*") (= hn "defn") (= hn "defn-") (= hn "letfn"))
        ;; a name, every params vector (a single arity's, each arity's first element, a letfn spec's) — over-approximated
        ;; as every symbol and every vector one or two levels in
        (loop [i 1 l locals]
          (if (< i n)
            (let [x (form-nth f i)]
              (recur (+ i 1)
                     (cond
                       (reader-symbol? x) (vs.macros/add-binding-locals x l)
                       (form-vector? x)
                         (let [m (form-count x)]
                           (loop [j 0 l2 (vs.macros/add-binding-locals x l)]
                             (if (< j m)
                               (let [y (form-nth x j)]
                                 (recur (+ j 1) (if (if (form-list? y) (> (form-count y) 1) false)
                                                  (vs.macros/add-binding-locals (form-nth y 1) (vs.macros/add-binding-locals (form-nth y 0) l2))
                                                  l2)))
                               l2)))
                       (if (form-list? x) (if (> (form-count x) 0) (form-vector? (form-nth x 0)) false) false)
                         (vs.macros/add-binding-locals (form-nth x 0) l)
                       :else l)))
            l))
      ;; any other list: every symbol of every direct vector child (a let / loop / binding / for / doseq vector, a
      ;; defmethod's params, a deftype / defrecord's fields, a reify method's params …), then the symbol binders —
      ;; catch's and as->'s name (position 2), areduce's and amap's index and result (positions 2 and 3)
      :else
        (let [l (loop [i 0 l locals]
                  (if (< i n)
                    (let [x (form-nth f i)] (recur (+ i 1) (if (form-vector? x) (vs.macros/add-binding-locals x l) l)))
                    l))]
          (cond
            (if (or (= hn "catch") (= hn "as->")) (> n 2) false) (vs.macros/add-binding-locals (form-nth f 2) l)
            (if (or (= hn "areduce") (= hn "amap")) (> n 3) false)
              (vs.macros/add-binding-locals (form-nth f 3) (vs.macros/add-binding-locals (form-nth f 2) l))
            :else l)))))
;; f's elements walked: an accumulator of all of f, or nil when none changed (so an unchanged form keeps its locations)
(defn f1-walk-kids [f locals ns top]
  (let [n (form-count f)]
    (loop [i 0 changed false acc (reader-accum-new)]
      (if (< i n)
        (let [x (form-nth f i)
              w (f1-walk x locals ns top)]
          (recur (+ i 1) (if (nil? w) changed true) (reader-accum-push acc (if (nil? w) x w))))
        (if changed acc nil)))))
;; x walked, x itself when unchanged
(defn f1-walk-or [x locals ns top]
  (let [w (f1-walk x locals ns top)] (if (nil? w) x w)))
;; is the fn form g a DIRECT callee: a symbol that names a var — a call of it is a call of that var by name, so arm 1's
;; top-level helper may write it bare. A qualified symbol not js/…; a bare one no local binds that is this namespace's
;; def, a refer's target, or a clojure.core name the roster knows (not excluded, no user macro of the name). Any other
;; symbol (a local the over-approximated locals missed included) reaches the helper as an fp parameter.
(defn f1-direct? [g locals ns]
  (if (reader-symbol? g)
    (let [nm (reader-symbol-name g)]
      (if (nil? (reader-symbol-ns g))
        (if (f1-local? locals nm)
          false
          (or (vs.analyzer-scope/nsc-defs-has? ns nm)
              (not (nil? (vs.analyzer-scope/nsc-resolve-refer ns nm)))
              (if (f1-core-head? g nm locals ns) (not (= (f1-core-verdict nm) "unknown")) false)))
        (not (= (reader-symbol-ns g) "js"))))
    false))

;; B3 (W3 corpus half, Landing B): the defn form a direct step's body is taken from, or false.
;; The def must be noted in agg-defs (the same table the agg glue reads), be the site's own
;; namespace's, and carry none of agg-recognise's refusal flags (:dynamic :macro
;; :twice-defined :prim-hint :spine-meta — a prim-hinted call converts, so its body must keep
;; the call, exactly as -agg-splice-of rules). Shape and size are THE INLINER's own admission
;; restated over source forms (il_root / il_size, program_runtime.vs): exactly (defn name [p]
;; body...) — one fixed param, no docstring, no attr map, no & — and a body within the node
;; budget (64 in a vs.* namespace, 256 in a program's own).
(defn f1-flags-has? [flags kw]
  (let [n (form-count flags)]
    (loop [i 0]
      (if (< i n)
        (if (= (form-nth flags i) kw) true (recur (+ i 1)))
        false))))

(defn f1-defn-size [f lim]
  ;; il_size over source forms: a literal or a symbol counts 1, a coll counts 1 + its
  ;; children, (quote ...) counts 1; -1 (refused) past the budget, on a recur anywhere, on
  ;; a js/ name, or on an interop head (a name with a dot).
  (cond
    (reader-symbol? f)
      (if (or (= (reader-symbol-ns f) "js") (= (reader-symbol-name f) "recur")) -1 1)
    (form-list? f)
      (let [h (if (> (form-count f) 0) (form-nth f 0) nil)]
        (if (and (reader-symbol? h) (= (reader-symbol-name h) "quote"))
          1
          (if (and (reader-symbol? h) (>= (.indexOf (reader-symbol-name h) ".") 0))
            -1
            (let [n (form-count f)]
              (loop [i 0 t 1]
                (if (< i n)
                  (let [c (f1-defn-size (form-nth f i) (- lim t))]
                    (if (< c 0) -1 (recur (+ i 1) (+ t c))))
                  (if (> t lim) -1 t)))))))
    (or (form-vector? f) (form-map? f))
      (let [n (form-count f)]
        (loop [i 0 t 1]
          (if (< i n)
            (let [c (f1-defn-size (form-nth f i) (- lim t))]
              (if (< c 0) -1 (recur (+ i 1) (+ t c))))
            (if (> t lim) -1 t))))
    :else 1))

(defn f1-defn-shape-ok? [form lim]
  (let [h (if (form-list? form) (form-nth form 0) nil)]
    (if (or (not (reader-symbol? h))
            (not (or (= (reader-symbol-name h) "defn") (= (reader-symbol-name h) "defn-"))))
      false
      (let [n (form-count form)]
        (if (or (< n 4)
                (not (form-vector? (form-nth form 2)))
                (not (= (form-count (form-nth form 2)) 1)))
          false
          (let [p (form-nth (form-nth form 2) 0)]
            (if (or (not (reader-symbol? p))
                    (= (reader-symbol-name p) "&")
                    (not (nil? (reader-symbol-meta-form p))))
              false
              (loop [i 3 t 0]
                (if (< i n)
                  (let [c (f1-defn-size (form-nth form i) (- lim t))]
                    (if (< c 0) false (recur (+ i 1) (+ t c))))
                  true)))))))))

(defn f1-step-body [g direct? ns]
  (if (or (not direct?) (not (reader-symbol? g)))
    false
    (let [q (reader-symbol-ns g)
          nm (reader-symbol-name g)
          own (vs.analyzer-scope/nsc-name ns)]
      (if (or (= q "clojure.core") (= q "vs.core"))
        false
        (let [cur (deref agg-defs)]
          (if (nil? cur)
            false
            (let [want (str (if (nil? q) own q) "/" nm)
                  ent (loop [i 0]
                        (if (< i (form-count cur))
                          (if (= (form-nth (form-nth cur i) 0) want)
                            (form-nth cur i)
                            (recur (+ i 1)))
                          nil))]
              (if (or (nil? ent) (not (or (nil? q) (= q own))))
                false
                (let [form (form-nth ent 1)
                      flags (form-nth ent 2)]
                  (if (or (f1-flags-has? flags :dynamic) (f1-flags-has? flags :macro)
                          (f1-flags-has? flags :twice-defined) (f1-flags-has? flags :prim-hint)
                          (f1-flags-has? flags :spine-meta))
                    false
                    (if (f1-defn-shape-ok? form (if (and (>= (count own) 3) (= (subs own 0 3) "vs.")) 64 256))
                      form
                      false)))))))))))

;; the bare names the emitter writes (vs.macros -f1-arm2 / -f1-arm3 / -f1-armc / -f1-helper / -f1-apply) — each must mean
;; clojure.core's at the site (THE SYMBOL CHECK: no local, no def of this namespace, not excluded, no user macro), or the
;; site is left as written: (let [inc 5] (reduce + 0 (map f xs))) would call 5 in arm 2's (inc i). Kept bare, not
;; written clojure.core/…, so the unboxed path reads them as it reads any core call. The list below is the census of
;; (-sym "…") over macros.vs's f1 region (-f1-t … auto-walk-fold): < * + > = inc dec long let loop defn if recur — a
;; new bare name in an emitter is a new line here. C2 (2026-11-09, STATUS entry 5 C): * and > — -f1-armc's range end
;; (+ lo (* n st)) and its negative-step continuation test (> i en) — were missing; MEASURED on bfbf1d2b221250a6:
;; (let [* (fn [& _] 0)] (reduce + 0 (map inc (range 10)))) answered 0 (Clojure 55), the > twin over (range 10 0 -1)
;; 0 (Clojure 65). Pinned by fold_fusion_test.vs a-local-star-or-gt-is-not-rewritten.
(defn f1-bare-ok? [nm locals ns] (f1-core-head? (vs.reader-host/sym nm nil) nm locals ns))
;; the first of the emitter's bare names that fails the symbol check at the site, nil when all pass
(defn f1-emit-names-culprit [locals ns]
  (cond
    (not (f1-bare-ok? "<" locals ns)) "<"
    (not (f1-bare-ok? "*" locals ns)) "*"
    (not (f1-bare-ok? ">" locals ns)) ">"
    (not (f1-bare-ok? "inc" locals ns)) "inc"
    (not (f1-bare-ok? "dec" locals ns)) "dec"
    (not (f1-bare-ok? "=" locals ns)) "="
    (not (f1-bare-ok? "+" locals ns)) "+"
    (not (f1-bare-ok? "long" locals ns)) "long"
    (not (f1-bare-ok? "let" locals ns)) "let"
    (not (f1-bare-ok? "loop" locals ns)) "loop"
    (not (f1-bare-ok? "defn" locals ns)) "defn"
    (not (f1-bare-ok? "if" locals ns)) "if"
    (not (f1-bare-ok? "recur" locals ns)) "recur"
    :else nil))

(defn f1-emit-names-ok? [locals ns]
  (nil? (f1-emit-names-culprit locals ns)))
;; a site rewritten: its parts walked first (an inner site is its own), then vs.macros/auto-walk-fold; arm 1's defn noted.
;; top is the name of the top-level def being walked, nil for any other top-level form (no arm 1 there: its helper's
;; name must be fixed by the form alone, and only a def's name is)
;; F6 P-A cap registry: f6-emitted (below, beside f6-s1-top) is defined AFTER f1-emit in
;; this file, and this file's discipline is atoms-before-users (f1-helpers, agg-emitted) —
;; a forward reference to f6-emitted does not resolve in the per-form mint session
;; (measured at the Landing E mint: "Unable to resolve symbol: f6-emitted in this
;; context", the session's only error row). P-A therefore keeps its registry here;
;; f6-s1-top reads BOTH registries and records into both, so a capname is minted
;; exactly once per unit whichever path reaches it first.
(def f6-pa-emitted (atom nil))

;; F6 P-A (W8 §4.2): the capture defn for a producer-fused site, minted once per unit through
;; the f1-helpers channel, deduped exactly as f6-s1-top dedups (the two cap registries).
(defn f6-pa-cap! [rf ns]
  (let [capname (str (vs.analyzer-scope/nsc-name ns) "/" (reader-symbol-name rf) "__f6cap")
        seen (if (nil? (deref f6-pa-emitted))
               (make-vector (reader-accum-new))
               (deref f6-pa-emitted))
        has (loop [j 0]
              (if (< j (form-count seen))
                (if (= (form-nth seen j) capname)
                  true
                  (recur (+ j 1)))
                false))]
    (if has
      nil
      (do (reset! f6-pa-emitted
                  ;; agg-join-defs compiles AFTER this def in the mint session's
                  ;; order (measured: K 312 vs this def's 291 — a new def's
                  ;; same-file references resolve only against defs the session
                  ;; has already compiled); f1-acc-from (K 233) rebuilds the
                  ;; accum from seen's elements instead — same vector result.
                  (make-vector (reader-accum-push
                                 (f1-acc-from seen 0 (form-count seen)) capname)))
          (let [cur (deref f1-helpers)
                a (if (nil? cur)
                    (reader-accum-push (reader-accum-new) (vs.reader-host/sym "do" nil))
                    (f1-acc-from cur 0 (form-count cur)))]
            (reset! f1-helpers (make-list (reader-accum-push a (vs.macros/f6-cap-defn rf)))))
          nil))))

;; ── F6 ROUTE U — a hinted site whose combiner is a USER merge fn (HINTS, 2026-11-14) ──
;; The macros classifier cannot admit this site: f6-combiner-decision answers nil for any hint
;; with no table op, and the merge-grammar proof the admission stands on (vs.macros/f6-merge-form?)
;; runs over the combiner's DEF FORM — state only the analyzer holds (agg-defs). Route U therefore
;; lives here, at f1-emit's offer point, over the same SPEC the producer is offered. Admission
;; (ALL of): the step f is a bare symbol carrying a ^{:combiner H} hint (vs.macros/f6-hint reads
;; its reader meta form); H is a bare symbol with no table op; H and f are both direct callees
;; here (f1-direct?: this unit's own defs, no local of the name); H's noted def carries none of
;; :dynamic / :macro / :twice-defined and its form parses under the merge grammar
;; (vs.macros/f6-merge-form? — the parse -agg-admit computes and declines to lower; a parse used
;; as a soundness check, exactly the direct walk's Arm A use of it); the site init is a
;; (transient <empty map/vector literal>) — the merge grammar's accumulator is a transient table,
;; so each slice folds into a FRESH transient and the combiner merges persistent! partials, the
;; written pipeline's own discipline (fold-chunk's, and idiomatic_1brc_fold.vs's comment: a worker
;; chunk-fn persistent!'s before crossing); the site's stages spell (the fixed f6-xf-spell) —
;; their purity is F1's own gate, already proven for the SPEC to exist. Emission is the fold-site
;; engine with H as its combiner: slices are (split x) of the chain's base; a slice's partial is
;; (persistent! (reduce f init (sequence xf c))) — (reduce f init c) when there is no xf; the
;; combine starts from the site init evaluated once; the site as written is the rerun thunk. No
;; numeric regrouping is asserted anywhere: the merge grammar's field-wise parse is the proof
;; that merging per-slice partials in slice order answers what folding the whole source answers,
;; and the hint is the user's claim that f's partials are H-mergeable (VSv1 auto-par-fuse
;; phase 5's split-merge promotion, injest's lineage). Anything refused keeps f1-emit's
;; producer offer and then the F1 lowering, byte-for-byte. AT MOST 7 FIXED PARAMS throughout
;; (macros.vs -agg-extract-3): f6-route-u packs the site into its SPEC, as f1-emit hands it over.

(defn f6u-l2 [a b] (make-list (accumulator-2 a b)))
(defn f6u-l3 [a b c] (make-list (accumulator-3 a b c)))
(defn f6u-l4 [a b c d] (make-list (accumulator-4 a b c d)))
(defn f6u-l6 [a b c d e f] (make-list (accumulator-6 a b c d e f)))

(defn f6u-def-ent [qname]
  ;; the agg-defs entry [qname form flags] of a qualified name, or nil
  (let [defs (deref agg-defs)]
    (if (nil? defs)
      nil
      (loop [i 0]
        (if (< i (form-count defs))
          (let [e (form-nth defs i)]
            (if (= (form-nth e 0) qname) e (recur (+ i 1))))
          nil)))))

(defn f6u-transient-init? [init locals ns]
  ;; the merge accumulator's written seed: (transient {}) or (transient []) — a fresh
  ;; transient per evaluation, an empty table literal inside; anything else is refused
  (if (and (form-list? init) (= (form-count init) 2)
           (f1-core-head? (form-nth init 0) "transient" locals ns))
    (let [a (form-nth init 1)]
      (or (and (form-map? a) (= (form-count a) 0))
          (and (form-vector? a) (= (form-count a) 0))))
    false))

(defn f6-route-u [spec locals ns orig]
  ;; the fold-site emission for a user-combiner SPEC site, or nil (refusal — the caller
  ;; offers the site to the producer, then lowers it as today). spec is f1-emit's SPEC
  ;; vector [mode f init kinds fns x direct k helper bodies], its parts already walked.
  (let [f (form-nth spec 1)
        init (form-nth spec 2)
        x (form-nth spec 5)
        ;; OFF unless VS_F6_ROUTE_U=1 (the race lane, 2026-11-15): no test has reached this route
        hint (if (= (System/getenv "VS_F6_ROUTE_U") "1")
               (if (reader-symbol? f) (vs.macros/f6-hint f) nil)
               nil)]
    (if (or (nil? hint) (not (reader-symbol? hint))
            (not (nil? (reader-symbol-ns hint)))
            (not (nil? (vs.macros/f6-combiner-op hint))))
      nil
      (let [ent (f6u-def-ent (str (vs.analyzer-scope/nsc-name ns) "/"
                                  (reader-symbol-name hint)))]
        (if (or (nil? ent)
                (not (f1-direct? hint locals ns))
                (not (f1-direct? f locals ns))
                (f1-flags-has? (form-nth ent 2) :dynamic)
                (f1-flags-has? (form-nth ent 2) :macro)
                (f1-flags-has? (form-nth ent 2) :twice-defined)
                (not (vs.macros/f6-merge-form? (form-nth ent 1)))
                (not (f6u-transient-init? init locals ns)))
          nil
          (let [xf (vs.macros/f6-xf-spell (form-nth spec 3) (form-nth spec 4))]
            (if (or (nil? xf) (= xf "refuse"))
              nil
              (let [c (vs.reader-host/sym "c--vs-u" nil)
                    step (if (= xf "none")
                           c
                           (f6u-l3 (vs.reader-host/sym "sequence" "clojure.core") xf c))
                    slice-fn (f6u-l3 (vs.reader-host/sym "fn" nil)
                                     (make-vector (accumulator-1 c))
                                     (f6u-l2 (vs.reader-host/sym "persistent!" "clojure.core")
                                             (f6u-l4 (vs.reader-host/sym "reduce" "clojure.core")
                                                     f init step)))]
                ;; the slices are fold's own plan (prog-h-fold-slices-of, n nil: the measured K); the combine starts
                ;; from the init's empty literal, so the hint only ever merges persistent partials, and the answer is
                ;; made transient again — the written reduce's result type; the rerun's answer is made persistent first
                (f6u-l2 (vs.reader-host/sym "transient" "clojure.core")
                        (f6u-l6 (vs.reader-host/sym "prog-h-fold-site" "vs.core")
                                hint slice-fn
                                (f6u-l3 (vs.reader-host/sym "prog-h-fold-slices-of" "vs.core") nil x)
                                (form-nth init 1)
                                (f6u-l3 (vs.reader-host/sym "fn" nil)
                                        (make-vector (reader-accum-new))
                                        (f6u-l2 (vs.reader-host/sym "persistent!" "clojure.core") orig))))))))))))

(defn f1-emit [site locals ns top orig]
  (let [mode (form-nth site 0)
        f (f1-walk-or (form-nth site 1) locals ns top)
        init (f1-walk-or (form-nth site 2) locals ns top)
        fns0 (form-nth site 4)
        nf (form-count fns0)
        fns (make-vector (loop [i 0 a (reader-accum-new)] (if (< i nf) (recur (+ i 1) (reader-accum-push a (f1-walk-or (form-nth fns0 i) locals ns top))) a)))
        x (f1-walk-or (form-nth site 5) locals ns top)
        direct (make-vector (loop [i 0 a (reader-accum-push (reader-accum-new) (f1-direct? f locals ns))]
                              (if (< i nf) (recur (+ i 1) (reader-accum-push a (f1-direct? (form-nth fns i) locals ns))) a)))
        ;; B3: each fn's defn form from the agg defs table, F first then the steps, parallel to
        ;; direct — the bodies vector the spec's ninth element carries to vs.macros (false where
        ;; a body may not be taken: not direct, not the site's own namespace's, flagged, misshapen
        ;; or past THE INLINER's size budget, f1-step-body).
        bodies (make-vector (loop [i 0 a (reader-accum-new)]
                              (if (<= i nf)
                                (recur (+ i 1) (reader-accum-push a (f1-step-body (if (= i 0) f (form-nth fns (- i 1))) (form-nth direct i) ns)))
                                a)))
        k (+ (deref f1-sites) 1)
        _ (reset! f1-sites k)
        ;; arm 1 only where the seed can be a LineRange: a symbol or a call, not a literal (PLAN §2.C F1); and only in a
        ;; top-level def, whose name with k (numbered per top-level form) names the helper the same in every compile
        helper (if (nil? top)
                 false
                 (if (or (reader-symbol? x) (form-list? x)) (vs.reader-host/sym (str top "__line-fold" k) nil) false))
        spec (make-vector (reader-accum-push (reader-accum-push (reader-accum-push (accumulator-7 mode f init (form-nth site 3) fns x direct) k) helper) bodies))
        ;; F6 P-A (W8 §4.2): the site is offered to the producer before the F1 lowering; a
        ;; refusal (nil) leaves the lowering byte-for-byte. No offer when arm 1's helper is
        ;; in play (the helper's LineRange door is F1's own shape for that site). On
        ;; acceptance the capture defn is minted through the f1-helpers channel and the
        ;; fused form is identity-wrapped against the original site form, S1's discipline.
        fused (if (and (vs.macros/f6-on?) (not (reader-symbol? helper)))
                (let [u (f6-route-u spec locals ns orig)]
                  (if (nil? u)
                    (vs.macros/f6-produce spec
                                          (make-vector (accumulator-6 mode f init (form-nth site 3) fns x))
                                          (reader-form-meta-form orig))
                    u))
                nil)
        uhint (let [h (if (reader-symbol? f) (vs.macros/f6-hint f) nil)]
                (if (and (reader-symbol? h) (nil? (vs.macros/f6-combiner-op h))) h nil))
        _ (if (nil? fused) nil (do (if (reader-symbol? f) (f6-pa-cap! f ns) nil)
                                   (if (nil? uhint) nil (f6-pa-cap! uhint ns))
                                   nil))
        r (if (nil? fused)
            (vs.macros/auto-walk-fold spec)
            (make-vector (accumulator-2 (if (reader-symbol? f)
                                          (vs.macros/f6-identity-wrap (if (nil? uhint) (vs.macros/f6-descriptor f) (vs.macros/f6-descriptor-u f uhint)) fused orig)
                                          fused)
                                        false)))
        hdef (form-nth r 1)]
    (if (form-list? hdef)
      (let [cur (deref f1-helpers)
            a (if (nil? cur)
                (reader-accum-push (reader-accum-new) (vs.reader-host/sym "do" nil))
                (f1-acc-from cur 0 (form-count cur)))]
        (reset! f1-helpers (make-list (reader-accum-push a hdef))))
      nil)
    (form-nth r 0)))
;; f walked: the rewritten form, nil when nothing in it changed. Not entered: a quoted / no-fuse / ns form
;; (auto-walk-skip-head?), a comment, a call of a user macro (it receives its arguments as data, so a rewritten site
;; would change what it reads) and is / are / assert (they print their form on failure).
(defn f1-walk [f locals ns top]
  (cond
    (form-list? f)
    (let [n (form-count f)
          h (if (> n 0) (form-nth f 0) nil)
          hn (if (if (nil? h) false (reader-symbol? h))
               (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) nil)
               nil)]
      (if (or (= n 0)
              (if (nil? hn)
                false
                (or (auto-walk-skip-head? hn) (= hn "comment") (= hn "is")
                    (= hn "are") (= hn "assert")))
              (if (reader-symbol? h)
                (not (nil? (mx-macro-for-head h ns)))
                false))
        nil
        (let [site0 (f1-site f locals ns)
              site (if (nil? site0)
                     nil
                     (if (f1-emit-names-ok? locals ns)
                       site0
                       (do
                         (f1-why-off! "emit-names"
                                      (f1-emit-names-culprit locals ns))
                         nil)))]
          (if (nil? site)
            (if (f1-thread-form? f locals ns)
              ;; the threaded shape: walk the expansion; nil (no site in it) leaves the form as written
              (f1-walk (f1-thread-last-expand f) locals ns top)
              (let [acc (f1-walk-kids f (f1-form-locals f locals) ns top)]
                (if (nil? acc) nil (make-list acc))))
            (f1-emit site locals ns top f)))))
    (form-vector? f)
    (let [acc (f1-walk-kids f locals ns top)]
      (if (nil? acc) nil (make-vector acc)))
    :else nil))
;; the top-level form with every site rewritten, arm 1's defns before it: (do h… form); the form itself when no site
;; qualified. The defns are top-level forms: a top-level do is unrolled (boot.vs e4_emit), so each is its own def root.
;; The sites are numbered from 1 in each top-level form, so the temps and the helpers a form gets are fixed by the form
;; alone — the same bytes whichever compile mints it (mx-stamp's rule), never by what the process compiled before.
(defn f1-walk-top [form ns]
  (reset! f1-helpers nil)
  (reset! f1-sites 0)
  (let [top (f1-top-name form)
        w (f1-walk form (f1-locals0) ns top)
        w2 (if (nil? w) form w)
        hs (deref f1-helpers)]
    (reset! f1-helpers nil)
    (if (nil? hs) w2 (make-list (reader-accum-push (f1-acc-from hs 0 (form-count hs)) w2)))))
;; agg-analyzer-draft.vs — L-AGG's analyzer.vs glue, drafted for insertion via
;; vs src! (each defn inserted whole, after f1-walk-top, before
;; auto-walk-eligible?). NOT a loadable file: analyzer idiom, context-bound.
;; The two dispatch edits (auto-walk-eligible? / auto-walk-analyze) are at the
;; end, marked EDIT.

;; ── F5 · AGGREGATION (L-AGG): the agg arm's analyzer glue ─────────────────────
;; VS_F5, read once per process (f1-mode's pattern): 0 only when exactly "0".
(def f5-mode (atom -1))

(defn f5-on? []
  (let [m (deref f5-mode)]
    (if (= m -1)
      (let [on (if (= (System/getenv "VS_F5") "0") 0 1)]
        (reset! f5-mode on)
        (= on 1))
      (= m 1))))

;; the unit's noted defs for agg recognition: [qname form flags verdict]
;; entries in note order — flags a vector of keywords (:dynamic :twice-defined
;; :macro :prim-hint), verdict the name's f1 purity verdict (the walk's stage-fn gate).
;; A name noted again with a different form is :twice-defined (recognition
;; refuses it); noted again with the same printed form it is kept — the same
;; discipline as f1-verdict!, one level up.
(def agg-defs (atom nil))

;; the generated names (<step>__agg / <step>__aggcap / <merge>__aggmerge)
;; already emitted in this process: a unit's later forms must not re-emit one
(def agg-emitted (atom nil))

(defn agg-verdict-of [q]
  (let [vs (deref f1-verdicts)]
    (if (nil? vs)
      nil
      (let [n (form-count vs)]
        (loop [i 0]
          (if (< i n)
            (if (= (form-nth (form-nth vs i) 0) q)
              (form-nth (form-nth vs i) 1)
              (recur (+ i 1)))
            nil))))))

;; THE STAGE'S PRIMITIVE HINTS (O6.2's F5-site case, vanilla speed unit, 2026-11-10): does a call of the fn this def
;; makes convert, by the two readers vs-fn-arity applies — a fixed param's own ^long / ^double (num-param-conv:
;; Clojure's checked casts at arity entry) or a ^long / ^double return hint on the params vector or the fn's own name
;; (num-ret-conv)? agg-flags notes such a def :prim-hint, and macros.vs -agg-splice-of refuses to splice it: the splice
;; binds the param with a plain let, which converts nothing (vs-let-bind0!), so the fused fold would fold the value the
;; call converts (or refuses). The site keeps F5's call form, which converts. The params vector is the def's first
;; top-level vector after its name (a defn's after its docstring and attr map, the vector -agg-defn-parts takes; a
;; multi-arity def has none, and is never spliced); the fixed params end at &; the name is the fn's own symbol — a
;; defn's (defn-core writes it into its fn), the h of (def g (fn h …)), nil for an unnamed fn — never the def's, which
;; num-ret-conv does not read. Both readers answer nil outside a user namespace (num-ns?): the language's own defs are
;; never flagged. MEASURED before, on pair 756da5f9 with the edited walk's lowering compiled by hand (the review,
;; scratchpad review-gen/hsite.log, verify-hint/vsite.log): (defn row [^long x] [(str "k" x) 7]) folded [1.5 2.5 1.0
;; 2.0] spliced to {"k1.5" [7 7 7 1] …} where no-fuse gave {"k1" [7 14 7 2], "k2" [7 14 7 2]}, and folded [nil] and
;; ["a"] where no-fuse threw NullPointerException / ClassCastException; (defn rowd [^double t] ["all" t]) folded
;; [1 2 3] to {"all" [1 6 3 3]} where no-fuse gave [1.0 6.0 3.0 3]. The call form answered as no-fuse in all 20 rows
;; agg_stage_splice_test.vs pins (scratchpad landing/speed/impl/dfix/cur.log, 5:41 AM ET: params ^long and ^double,
;; (def g (fn [^double x] …)), and ^long returns on the name, the params vector and a named fn literal).
(defn agg-prim-hint? [form ns]
  (let [h (form-nth form 0)
        f (if (if (reader-symbol? h) (= (reader-symbol-name h) "def") false)
            (let [init (if (= (form-count form) 3) (form-nth form 2) nil)
                  ih (if (if (form-list? init) (> (form-count init) 1) false) (form-nth init 0) nil)]
              (if (if (reader-symbol? ih) (or (= (reader-symbol-name ih) "fn") (= (reader-symbol-name ih) "fn*")) false)
                init
                nil))
            form)
        m (if (nil? f) 0 (form-count f))
        fsym (if (> m 1) (if (reader-symbol? (form-nth f 1)) (form-nth f 1) nil) nil)
        pv (loop [i 1]
             (if (< i m)
               (let [x (form-nth f i)]
                 (cond
                   (form-vector? x) x
                   (form-list? x) nil                                  ;; an arity list: a multi-arity fn
                   :else (recur (+ i 1))))
               nil))]
    (if (nil? pv)
      false
      (if (num-ret-conv pv fsym ns)
        true
        (let [c (form-count pv)]
          (loop [j 0]
            (if (< j c)
              (let [p (form-nth pv j)]
                (if (reader-symbol? p)
                  (if (= (reader-symbol-name p) "&")
                    false                                              ;; the rest param converts nothing
                    (if (num-param-conv p ns) true (recur (+ j 1))))
                  (recur (+ j 1))))
              false)))))))

;; O6.2 barrier B2's metadata half, read where the channel exists: metadata on the def form itself or on its
;; params vector (reader-form-meta-form; macros.vs has no form-meta reader -- its half of B2 is the exact spine
;; count plus the name symbol's meta, -agg-splice-spine-ok?). For (def g (fn ...)) the params vector is the fn's.
(defn agg-spine-meta? [form]
  (if (not (nil? (reader-form-meta-form form)))
    true
    (let [n (form-count form)
          pv (loop [i 1]
               (if (< i n)
                 (let [x (form-nth form i)]
                   (cond
                     (form-vector? x) x
                     (form-list? x) nil
                     :else (recur (+ i 1))))
                 nil))
          pv2 (if (nil? pv)
                (let [init (if (> n 2) (form-nth form 2) nil)]
                  (if (if (nil? init) false (form-list? init))
                    (let [m (form-count init)]
                      (loop [j 0]
                        (if (< j m)
                          (if (form-vector? (form-nth init j)) (form-nth init j) (recur (+ j 1)))
                          nil)))
                    nil))
                pv)]
      (if (nil? pv2) false (not (nil? (reader-form-meta-form pv2)))))))

(defn agg-flags [hn nmf attr form ns]
  (let [a (reader-accum-new)
        a1 (if (or (f1-meta-rebind? (reader-symbol-meta-form nmf))
                   (if (or (= hn "defn") (= hn "defn-") (= hn "defmacro"))
                     (f1-meta-rebind? attr)
                     false))
             (reader-accum-push a :dynamic)
             a)
        a2 (if (= hn "defmacro") (reader-accum-push a1 :macro) a1)
        a3 (if (agg-prim-hint? form ns) (reader-accum-push a2 :prim-hint) a2)   ;; a call of it converts (above)
        a4 (if (agg-spine-meta? form) (reader-accum-push a3 :spine-meta) a3)]   ;; O6.2 B2: meta on the def form / params vector
    (make-vector a4)))

;; THE DEFN'S OWN EXPANSION. Every defn is noted twice by design (f1-verdict!'s note): as the defn, then as the
;; (def name (fn name …)) its expansion analyzes at the root scope. agg-note-def! must keep the defn's entry for that
;; second note: marking the name :twice-defined refused every defn's site — MEASURED 2026-11-09 on pair e723edc6
;; (vs -e): agg-note-def! over (defn row-of …) then its expand-defn output answered [:twice-defined], so no program's
;; site was ever recognised in a compile, while agg-explain over the same defs answered tier 1. The match is exact:
;; the def's fn carries the defn's own name and the defn's arity tail (params and bodies; the docstring and attr map
;; left out, as expand-defn writes them), so a real redefinition is still refused.
(defn agg-defn-tail-from [form]
  (let [n (form-count form)
        a2 (if (< 2 n) (form-nth form 2) nil)
        i (if (if (< 2 n) (if (js-string? a2) (not (reader-symbol? a2)) false) false) 3 2)]
    (if (if (< i n) (form-map? (form-nth form i)) false) (+ i 1) i)))
(defn agg-tail-str [form from]
  (loop [i from
         acc ""]
    (if (< i (form-count form))
      (recur (+ i 1) (str acc " " (str (form-nth form i))))
      acc)))
(defn agg-defn-expansion? [oldf form]
  (if (if (form-list? oldf) (form-list? form) false)
    (let [oh (form-nth oldf 0)
          h (form-nth form 0)]
      (if (if (reader-symbol? oh)
            (if (or (= (reader-symbol-name oh) "defn") (= (reader-symbol-name oh) "defn-"))
              (if (reader-symbol? h) (if (= (reader-symbol-name h) "def") (= (form-count form) 3) false) false)
              false)
            false)
        (let [fx (form-nth form 2)]
          (if (if (form-list? fx) (> (form-count fx) 2) false)
            (let [fh (form-nth fx 0)
                  fnm (form-nth fx 1)]
              (if (if (reader-symbol? fh) (= (reader-symbol-name fh) "fn") false)
                (if (if (reader-symbol? fnm) (= (reader-symbol-name fnm) (reader-symbol-name (form-nth oldf 1))) false)
                  (= (agg-tail-str fx 2) (agg-tail-str oldf (agg-defn-tail-from oldf)))
                  false)
                false))
            false))
        false))
    false))

(defn agg-note-def! [form ns]
  (if (form-list? form)
    (if (> (form-count form) 2)
      (let [h (form-nth form 0)
            nmf (form-nth form 1)]
        (if (if (reader-symbol? h)
              (if (nil? (reader-symbol-ns h)) (reader-symbol? nmf) false)
              false)
          (let [hn (reader-symbol-name h)
                nm (reader-symbol-name nmf)]
            (if (or (= hn "defn") (= hn "defn-") (= hn "def") (= hn "defmacro"))
              (let [n (form-count form)
                    a2 (form-nth form 2)
                    attr (cond
                           (form-map? a2) a2
                           (if (and (js-string? a2) (not (reader-symbol? a2)))
                             (if (> n 3) (form-map? (form-nth form 3)) false)
                             false)
                           (form-nth form 3) :else
                           nil)
                    q (str (vs.analyzer-scope/nsc-name ns) "/" nm)
                    cur (deref agg-defs)
                    old (if (nil? cur)
                          nil
                          (loop [i 0]
                            (if (< i (form-count cur))
                              (if (= (form-nth (form-nth cur i) 0) q)
                                (form-nth cur i)
                                (recur (+ i 1)))
                              nil)))]
                (cond
                  (nil? old)
                  (do (reset! agg-defs
                          (make-vector (reader-accum-push (if (nil? cur)
                                                            (reader-accum-new)
                                                            (f1-acc-from cur 0
                                                                         (form-count cur)))
                                                          (make-vector (accumulator-5 q form
                                                                         (agg-flags hn
                                                                           nmf
                                                                           attr
                                                                           form
                                                                           ns)
                                                                         (agg-verdict-of q)
                                                                         (agg-census-text form))))))
                      (reset! agg-def-epochs
                              (agg-vec-append (deref agg-def-epochs)
                                              (make-vector (accumulator-2 q (deref agg-mark-epoch))))))
                  ;; THE WALK'S OWN REWRITE IS NOT A SECOND DEFINITION (2026-11-14; f1-note-def!'s rule, f1-walk-q): the
                  ;; rewritten form of the def the walk is rewriting — and that form's def expansion — is analyzed again
                  ;; while the walk is busy and reaches here as a root-scope form with another text than its source's.
                  ;; Noted, it marked the name :twice-defined and dropped its form: MEASURED on dev image
                  ;; 9fe98806b43f3304, the entry of a unit defn holding a recognised P1 site (vanilla's fold-chunk shape)
                  ;; read `form-nil flags [:twice-defined]` once its own lowering was analyzed, so every later reader of
                  ;; that def — the seed gate's proof (b) (macros.vs -agg-def-fold-p1?), the direct fold walk's chunk fn —
                  ;; refused the very defn the aggregation walk had just lowered. The entry keeps the source form.
                  (if (deref auto-walk-busy) (= (deref f1-walk-q) q) false) nil
                  (= (str (form-nth old 1)) (str form)) nil
                  (agg-defn-expansion? (form-nth old 1) form) nil
                  :else
                  (reset! agg-defs
                          (make-vector (loop [i 0
                                              a (reader-accum-new)]
                                         (if (< i (form-count cur))
                                           (recur (+ i 1)
                                                  (reader-accum-push a
                                                                     (if
                                                                       (= (form-nth
                                                                            (form-nth
                                                                              cur
                                                                              i)
                                                                            0) q)
                                                                       (make-vector
                                                                         (accumulator-4 q
                                                                           nil
                                                                           [:twice-defined]
                                                                           "unknown"))
                                                                       (form-nth cur i))))
                                           a))))))
              nil))
          nil))
      nil)
    nil))

;; THE MEANING SHIFTS' root-form sources (agg-shifts, beside mark-redef-vars!): a 2-item (def x), a declare's expansion,
;; notes x unless x is already a def of this namespace (then x meant its var already); an (ns …) form notes the
;; namespace's every name ("<ns>/"), the driver having parsed its clauses into the context already. Called as
;; agg-note-def! is, before the root form is analyzed.
(defn agg-shift-root! [form ns]
  (if (form-list? form)
    (let [n (form-count form)
          h (if (> n 0) (form-nth form 0) nil)
          hn (if (if (nil? h) false (reader-symbol? h)) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) "") "")]
      (cond
        (if (= hn "def") (if (= n 2) (reader-symbol? (form-nth form 1)) false) false)
        (if (vs.analyzer-scope/nsc-defs-has? ns (reader-symbol-name (form-nth form 1)))
          nil
          (agg-shift-note! ns (reader-symbol-name (form-nth form 1))))
        (= hn "ns") (agg-shift-note! ns "")
        :else nil))
    nil))

;; ── O6.2 SPLICE BARRIER: THE CENSUS (design SS1 clause C / SS3.1) ─────────────────────────────────────────────
;; Every def-like event (def defn defn- defmacro defonce declare) in every root form, at any depth outside
;; quote / comment / syntax-quote, recorded as [qname root-idx depth form-hash kind]: kind :def for a def-like
;; event (form-hash = agg-census-text of the whole def form, metadata included), :shift for a meaning-shift
;; head (ns in-ns refer require use import with-redefs with-redefs-fn binding with-bindings alter-var-root
;; alter-meta! intern create-ns ns-unmap -- qname the namespace's every name), :macro for a user macro head
;; (clause U's poison), :binder for a with-redefs / with-redefs-fn binder naming a var (clause F1). Written by
;; agg-census-root! for every root form from auto-walk-eligible? -- the same place agg-note-def! and
;; agg-shift-root! are called, before the root is walked (agg-walk-top) -- and UNCONDITIONAL on VS_F1: the
;; census is F5's evidence, not F1's. Append-only vector records in the agg-defs / agg-shifts idiom; no
;; journal, no scan-as-liveness, no counter on any header (the root index is a compile-time ordinal).
(def agg-census (atom nil))
(def agg-root-count (atom 0))

(defn agg-census-def-like? [hn]
  (or (= hn "def") (= hn "defn") (= hn "defn-") (= hn "defmacro") (= hn "defonce") (= hn "declare")))
(defn agg-census-shift-like? [hn]
  (or (= hn "ns") (= hn "in-ns") (= hn "refer") (= hn "require") (= hn "use") (= hn "import")
      (= hn "with-redefs") (= hn "with-redefs-fn") (= hn "binding") (= hn "with-bindings")
      (= hn "alter-var-root") (= hn "alter-meta!") (= hn "intern") (= hn "create-ns") (= hn "ns-unmap")))
;; a (var <sym>) list's symbol name, else nil (a with-redefs-fn binder key, #'x read)
(defn agg-census-var-sym [x]
  (if (if (form-list? x) (= (form-count x) 2) false)
    (let [h (form-nth x 0)]
      (if (if (reader-symbol? h) (= (reader-symbol-name h) "var") false)
        (if (reader-symbol? (form-nth x 1)) (reader-symbol-name (form-nth x 1)) nil)
        nil))
    nil))
;; binder entries for a with-redefs / with-redefs-fn form's binder (its item 1): a vector's even items, a
;; map's (var x) keys -- the names f1-premark-redefs! / mark-redef-vars! read
(defn agg-census-binders [b ns ridx depth acc]
  (cond
    (form-vector? b)
      (let [n (form-count b)]
        (loop [i 0
               a acc]
          (if (< i n)
            (recur (+ i 2)
                   (if (reader-symbol? (form-nth b i))
                     (agg-vec-append a (make-vector (accumulator-5 (str (vs.analyzer-scope/nsc-name ns) "/" (reader-symbol-name (form-nth b i))) ridx depth nil :binder)))
                     a))
            a)))
    (or (form-map? b) (form-list? b))
      (let [n (form-count b)]
        (loop [i 0
               a acc]
          (if (< i n)
            (let [vn (agg-census-var-sym (form-nth b i))]
              (recur (+ i 1)
                     (if (nil? vn)
                       a
                       (agg-vec-append a (make-vector (accumulator-5 (str (vs.analyzer-scope/nsc-name ns) "/" vn) ridx depth nil :binder))))))
            a)))
    :else acc))
(defn agg-census-walk [x ns ridx depth acc]
  (cond
    (form-list? x)
      (let [n (form-count x)
            h (if (> n 0) (form-nth x 0) nil)
            hn (if (if (nil? h) false (reader-symbol? h)) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) "") "")
            quoted (or (= hn "quote") (= hn "comment")
                       (if (if (nil? h) false (reader-symbol? h))
                         (if (= (reader-symbol-ns h) "clojure.core") (= hn "syntax-quote") false)
                         false))]
        (if quoted
          acc
          (let [a1 (cond
                     (agg-census-def-like? hn)
                       (if (= hn "declare")
                         (loop [i 1
                                a acc]
                           (if (< i n)
                             (recur (+ i 1)
                                    (if (reader-symbol? (form-nth x i))
                                      (agg-vec-append a (make-vector (accumulator-5 (str (vs.analyzer-scope/nsc-name ns) "/" (reader-symbol-name (form-nth x i))) ridx depth (agg-census-text x) :def)))
                                      a))
                             a))
                         (if (if (> n 1) (reader-symbol? (form-nth x 1)) false)
                           (agg-vec-append acc (make-vector (accumulator-5 (str (vs.analyzer-scope/nsc-name ns) "/" (reader-symbol-name (form-nth x 1))) ridx depth (agg-census-text x) :def)))
                           acc))
                     (agg-census-shift-like? hn)
                       (agg-vec-append acc (make-vector (accumulator-5 (str (vs.analyzer-scope/nsc-name ns) "/") ridx depth nil :shift)))
                     (if (if (reader-symbol? h) (nil? (reader-symbol-ns h)) false)
                       (not (nil? (mx-macro-for-head h ns)))
                       false)
                       (agg-vec-append acc (make-vector (accumulator-5 (str (vs.analyzer-scope/nsc-name ns) "/") ridx depth nil :macro)))
                     :else acc)
                a2 (if (or (= hn "with-redefs") (= hn "with-redefs-fn"))
                     (if (> n 1) (agg-census-binders (form-nth x 1) ns ridx depth a1) a1)
                     a1)]
            (loop [i 0
                   a a2]
              (if (< i n) (recur (+ i 1) (agg-census-walk (form-nth x i) ns ridx (+ depth 1) a)) a)))))
    (or (form-vector? x) (form-map? x) (form-set? x))
      (let [n (form-count x)]
        (loop [i 0
               a acc]
          (if (< i n) (recur (+ i 1) (agg-census-walk (form-nth x i) ns ridx (+ depth 1) a)) a)))
    :else acc))
(defn agg-census-root! [form ns]
  (let [ridx (deref agg-root-count)
        walked (agg-census-walk form ns ridx 0 (make-vector (reader-accum-new)))
        cur (deref agg-census)
        n (form-count walked)]
    (reset! agg-census
            (loop [i 0
                   a (if (nil? cur) (make-vector (reader-accum-new)) cur)]
              (if (< i n) (recur (+ i 1) (agg-vec-append a (form-nth walked i))) a)))
    (reset! agg-root-count (+ ridx 1))
    nil))
;; the census handed to the walk (macros.vs agg-walk-form's sixth argument): [entries def-epochs mark-epochs
;; current-epoch site-root-idx] -- epochs ride with the census, per design SS3.6
(defn agg-census-pack []
  (make-vector (accumulator-5 (if (nil? (deref agg-census)) (make-vector (reader-accum-new)) (deref agg-census))
                              (if (nil? (deref agg-def-epochs)) (make-vector (reader-accum-new)) (deref agg-def-epochs))
                              (if (nil? (deref agg-mark-epochs)) (make-vector (reader-accum-new)) (deref agg-mark-epochs))
                              (deref agg-mark-epoch)
                              (- (deref agg-root-count) 1))))

;; does the form hold a (reduce …) call outside a quoted / no-fuse form —
;; f1-has?'s shape with the one head (the walk decides the rest)
(defn agg-has? [form]
  (if (form-list? form)
    (let [n (form-count form)
          h (if (> n 0) (form-nth form 0) nil)
          hn (if (if (nil? h) false (reader-symbol? h))
               (reader-symbol-name h)
               nil)]
      (if (if (nil? hn) false (if (> n 3) (= hn "reduce") false))
        true
        (if (if (nil? hn)
              false
              (if (nil? (reader-symbol-ns h))
                (or (auto-walk-skip-head? hn) (= hn "comment"))
                false))
          false
          (loop [i 0]
            (if (< i n)
              (if (agg-has? (form-nth form i)) true (recur (+ i 1)))
              false)))))
    (if (form-vector? form)
      (let [n (form-count form)]
        (loop [i 0]
          (if (< i n)
            (if (agg-has? (form-nth form i)) true (recur (+ i 1)))
            false)))
      false)))

;; the bare head names in the form that name a user macro of this namespace
;; (mx-macro-for-head's answer set, collected): agg's walk does not enter a
;; user macro call — it receives its arguments as data
(defn agg-macro-heads-into [form ns acc]
  (cond
    (form-list? form)
    (let [n (form-count form)
          h (if (> n 0) (form-nth form 0) nil)
          acc1 (if (if (reader-symbol? h)
                     (if (nil? (reader-symbol-ns h))
                       (not (nil? (mx-macro-for-head h ns)))
                       false)
                     false)
                 (reader-accum-push acc (reader-symbol-name h))
                 acc)]
      (loop [i 0
             a acc1]
        (if (< i n)
          (recur (+ i 1) (agg-macro-heads-into (form-nth form i) ns a))
          a)))
    (form-vector? form)
    (let [n (form-count form)]
      (loop [i 0
             a acc]
        (if (< i n)
          (recur (+ i 1) (agg-macro-heads-into (form-nth form i) ns a))
          a)))
    :else acc))

;; the bare names the agg lowering writes (special forms its shapes use):
;; each must mean clojure.core's / the special form at the site, as with
;; f1-emit-names-ok?
(defn agg-macro-heads [form ns]
  (make-vector (agg-macro-heads-into form ns (reader-accum-new))))

(defn agg-emit-names-ok? [locals ns]
  (and (f1-bare-ok? "let" locals ns) (f1-bare-ok? "loop" locals ns)
       (f1-bare-ok? "if" locals ns) (f1-bare-ok? "try" locals ns)
       (f1-bare-ok? "finally" locals ns) (f1-bare-ok? "recur" locals ns)
       (f1-bare-ok? "defn" locals ns) (f1-bare-ok? "def" locals ns)
       (f1-bare-ok? "fn" locals ns)))

;; VS_F5_TRACE: the tier taken per recognised site, printed at emission
;; (EMIT-7: L-AGG owns the content — qname + tier; a boxed frame is the
;; runtime half's failure, read off this line)
(defn agg-trace! [verdicts]
  (if (System/getenv "VS_F5_TRACE")
    (let [n (form-count verdicts)]
      (loop [i 0]
        (if (< i n)
          (let [v (form-nth verdicts i)]
            (if (nil? (form-nth v 1))
              (recur (+ i 1))
              (do
                (println (str "VS_F5_TRACE " (form-nth v 0) " tier "
                              (form-nth v 3)))
                (recur (+ i 1)))))
          nil)))
    nil))

(defn agg-join-defs [a b]
  (let [na (form-count a)
        nb (form-count b)
        acc (f1-acc-from a 0 na)]
    (make-vector (loop [i 0
                        ac acc]
                   (if (< i nb)
                     (recur (+ i 1) (reader-accum-push ac (form-nth b i)))
                     ac)))))

;; [fresh-defs fresh-names] of defs whose name is not in seen
;; seen holds QUALIFIED names (<ns>/<helper>), nsq the unit's "<ns>/": the helper and cap defs are emitted once per
;; namespace. MEASURED 2026-11-09 (F5 review; older than the F5 wiring, pair 700551a1 fails the same way): keyed by the
;; bare name, a second namespace with a same-named step found its helper "seen" and failed to compile
(defn agg-fresh-defs [defs seen nsq]
  (let [n (form-count defs)]
    (loop [i 0
           a (reader-accum-new)
           names (reader-accum-new)]
      (if (< i n)
        (let [d (form-nth defs i)
              nm (str nsq (reader-symbol-name (form-nth d 1)))
              has (loop [j 0]
                    (if (< j (form-count seen))
                      (if (= (form-nth seen j) nm) true (recur (+ j 1)))
                      false))]
          (if has
            (recur (+ i 1) a names)
            (recur (+ i 1) (reader-accum-push a d) (reader-accum-push names nm))))
        (make-vector (accumulator-2 (make-vector a) (make-vector names)))))))

;; ── F6 S1 glue (pair-3 collation, adapter α) ──
;; Inside agg-walk-top's result handling (PAIR3-PREP-REPORT §2.2 (i)):
;; when the root form is itself a recognised reduce site — the walk
;; answered it as a (no-fuse …) lowering — the assembly is wrapped in
;; F6's identity check (vs.macros/f6-identity-wrap over the descriptor
;; built from the site's step var), and the <step>__f6cap capture def
;; is minted ahead of it, once per unit (f6-emitted — agg-emitted's
;; dedup discipline). If a checked var's root has moved since its
;; capture def loaded, the site runs the original form. Sites nested
;; inside a root form keep agg's own per-site C-9 check
;; (agg-emit-site's var-check against <step>__aggcap).
(def f6-emitted (atom nil))

(defn f6-s1-top [form w assembled nsq]
  (if (not (vs.macros/f6-on?))
    assembled
    (let [rf (vs.macros/f6-site-rf form)]
      (if (or (nil? rf) (not (reader-symbol? rf))
              (not (vs.macros/f6-root-lowered? w)))
        assembled
        (let [capname (str nsq (reader-symbol-name rf) "__f6cap")
              seenP (if (nil? (deref f6-pa-emitted))
                      (make-vector (reader-accum-new))
                      (deref f6-pa-emitted))
              seen (agg-join-defs
                     (if (nil? (deref f6-emitted))
                       (make-vector (reader-accum-new))
                       (deref f6-emitted))
                     seenP)
              has (loop [j 0]
                    (if (< j (form-count seen))
                      (if (= (form-nth seen j) capname)
                        true
                        (recur (+ j 1)))
                      false))
              wrapped (vs.macros/f6-identity-wrap
                        (vs.macros/f6-descriptor rf) assembled form)]
          (if has
            wrapped
            (do (reset! f6-emitted
                        (agg-join-defs
                          seen
                          (make-vector (reader-accum-push
                                         (reader-accum-new) capname))))
                (reset! f6-pa-emitted
                        (agg-join-defs
                          seenP
                          (make-vector (reader-accum-push
                                         (reader-accum-new) capname))))
                (make-list (reader-accum-push
                             (reader-accum-push
                               (reader-accum-push (reader-accum-new)
                                                  (vs.reader-host/sym "do" nil))
                               (vs.macros/f6-cap-defn rf))
                             wrapped)))))))))

;; the top-level form with every recognised site lowered, the generated
;; defns ahead of it — f1-walk-top's assembly shape ((do h… form)). The
;; walk reads the meaning shifts (agg-shifts) for the splice's admission.
;; a head whose form holds data, never code that runs: quote ('x, read unqualified), clojure.core/syntax-quote (the
;; reader's wrap of `x, reader.vs:433 — its template runs only where a macro's expansion is analyzed) and comment
(defn agg-quoted-head? [h]
  (if (if (nil? h) false (reader-symbol? h))
    (let [hs (reader-symbol-ns h)
          hn (reader-symbol-name h)]
      (if (nil? hs)
        (or (= hn "quote") (= hn "comment"))
        (if (= hs "clojure.core") (or (= hn "syntax-quote") (= hn "quote") (= hn "comment")) false)))
    false))
;; does the root form hold a with-redefs / with-redefs-fn outside quote and comment — the forms f1-premark-redefs! marks;
;; read only, nothing marked (agg-walk-shifts' VS_F1=0 refusal; the fix review, 2026-11-10)
(defn agg-has-redefs? [x]
  (if (form-list? x)
    (let [n (form-count x)
          h (if (> n 1) (form-nth x 0) nil)
          hn (if (if (nil? h) false (reader-symbol? h)) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) "") "")]
      (if (agg-quoted-head? h)
        false
        (if (or (= hn "with-redefs") (= hn "with-redefs-fn"))
          true
          (loop [i 0] (if (< i n) (if (agg-has-redefs? (form-nth x i)) true (recur (+ i 1))) false)))))
    (if (or (form-vector? x) (form-map? x) (form-set? x))
      (let [n (form-count x)] (loop [i 0] (if (< i n) (if (agg-has-redefs? (form-nth x i)) true (recur (+ i 1))) false)))
      false)))
;; the shift record agg-walk-form reads: agg-shifts ([] when none). With F1 off nothing premarks this root form's own
;; with-redefs binders (auto-walk-analyze), so a root form that holds one adds the namespace wildcard at an index above
;; every stage's: each splice in it is refused and keeps today's call form (the fix review, 2026-11-10)
(defn agg-walk-shifts [form ns]
  (let [s0 (deref agg-shifts)
        s (if (nil? s0) (make-vector (reader-accum-new)) s0)]
    (if (if (f1-on?) false (agg-has-redefs? form))
      (let [n (form-count s)]
        (make-vector (reader-accum-push (loop [i 0
                                               a (reader-accum-new)]
                                          (if (< i n) (recur (+ i 1) (reader-accum-push a (form-nth s i))) a))
                                        (make-vector (accumulator-2 (str (vs.analyzer-scope/nsc-name ns) "/") 2147483647)))))
      s)))
;; F6 P-B (W8 §4.2): the first unfused rt-reduce-headed subform of a walked form, offered
;; to vs.macros/f6-walk-top; on acceptance it is substituted and f6-s1-top proceeds on the
;; substituted walk. A root reduce site (f6-site-rf of the original form) keeps S1's own
;; handling — the substitution never touches the walk's root for those.
(defn f6-find-reduce [form]
  (cond
    (form-list? form)
    (let [h (if (> (form-count form) 0) (form-nth form 0) nil)]
      (if (and (reader-symbol? h)
               (or (= (reader-symbol-name h) "rt-reduce")
                   (and (= (reader-symbol-ns h) "vs.core") (= (reader-symbol-name h) "rt-reduce"))))
        form
        (loop [i 0]
          (if (< i (form-count form))
            (let [r (f6-find-reduce (form-nth form i))]
              (if (nil? r) (recur (+ i 1)) r))
            nil))))
    (form-vector? form)
    (loop [i 0]
      (if (< i (form-count form))
        (let [r (f6-find-reduce (form-nth form i))]
          (if (nil? r) (recur (+ i 1)) r))
        nil))
    :else nil))

(defn f6-subst-go [x target replacement done]
  (cond
    (deref done) x
    (identical? x target) (do (reset! done true) replacement)
    (form-list? x)
    (make-list (loop [i 0 a (reader-accum-new)]
                 (if (< i (form-count x))
                   (recur (+ i 1) (reader-accum-push a (f6-subst-go (form-nth x i) target replacement done)))
                   a)))
    (form-vector? x)
    (make-vector (loop [i 0 a (reader-accum-new)]
                   (if (< i (form-count x))
                     (recur (+ i 1) (reader-accum-push a (f6-subst-go (form-nth x i) target replacement done)))
                     a)))
    :else x))

(defn f6-subst-first [form target replacement]
  (f6-subst-go form target replacement (atom false)))

;; Landing E completion (W8 S4.2): the first SOURCE-level (reduce rf init src)
;; subform whose rf carries the ^{:combiner ...} hint. f1-site never SPECs a
;; direct-source reduce at this pin, so without this search the hinted site is
;; invisible to the F6 layer and runs serially (the s2 lattice witness:
;; par_spawned stays 0). Quote/comment subtrees are not descended (a quoted
;; reduce is data) -- a guard f6-find-reduce does not need for rt-reduce,
;; whose spelled form never appears as data.
(defn f6-hinted-head? [h]
  (and (reader-symbol? h)
       (= (reader-symbol-name h) "reduce")
       (let [n (reader-symbol-ns h)] (or (nil? n) (= n "clojure.core")))))

(defn f6-find-hinted-reduce [form]
  (cond
    (form-list? form)
    (let [h (if (> (form-count form) 0) (form-nth form 0) nil)]
      (if (and (reader-symbol? h)
               (or (= (reader-symbol-name h) "quote") (= (reader-symbol-name h) "comment")))
        nil
        (if (and (f6-hinted-head? h)
                 (= (form-count form) 4)
                 (not (nil? (vs.macros/f6-hint (form-nth form 1)))))
          form
          (loop [i 0]
            (if (< i (form-count form))
              (let [r (f6-find-hinted-reduce (form-nth form i))]
                (if (nil? r) (recur (+ i 1)) r))
              nil)))))
    (form-vector? form)
    (loop [i 0]
      (if (< i (form-count form))
        (let [r (f6-find-hinted-reduce (form-nth form i))]
          (if (nil? r) (recur (+ i 1)) r))
        nil))
    :else nil))

;; every SOURCE-level hinted (reduce rf init src) of form, each replaced by its fused form
;; (vs.macros/f6-source-reduce-fused); a refused site stays as written. A fused output is not walked again (its rerun
;; thunk carries the written site), and quote / comment subtrees are not descended — f6-find-hinted-reduce's guards.
;; BEFORE (measured on pairs 6 and 7, 2026-11-15): only the FIRST hinted reduce of a root form was fused, so the fifth
;; one of fold_par_test's s2-hints-and-the-lattice ran serial and its dispatch counters read 0.
(defn f6-subst-hinted-all [form]
  (cond
    (form-list? form)
    (let [h (if (> (form-count form) 0) (form-nth form 0) nil)]
      (cond
        (and (reader-symbol? h)
             (or (= (reader-symbol-name h) "quote") (= (reader-symbol-name h) "comment")))
        form
        (and (f6-hinted-head? h) (= (form-count form) 4)
             (not (nil? (vs.macros/f6-hint (form-nth form 1)))))
        (let [out (vs.macros/f6-source-reduce-fused form)] (if (nil? out) form out))
        :else
        (make-list (loop [i 0 a (reader-accum-new)]
                     (if (< i (form-count form))
                       (recur (+ i 1) (reader-accum-push a (f6-subst-hinted-all (form-nth form i))))
                       a)))))
    (form-vector? form)
    (make-vector (loop [i 0 a (reader-accum-new)]
                   (if (< i (form-count form))
                     (recur (+ i 1) (reader-accum-push a (f6-subst-hinted-all (form-nth form i))))
                     a)))
    :else form))

;; w with its hinted source reduces fused, w itself when it holds none (the form keeps its own object)
(defn f6-pb-hinted [w]
  (if (nil? (f6-find-hinted-reduce w)) w (f6-subst-hinted-all w)))

(defn f6-pb-subst [form w]
  (if (not (vs.macros/f6-on?))
    w
    (let [node (f6-find-reduce w)]
      (if (nil? node)
        (f6-pb-hinted w)
        (if (and (identical? node w) (not (nil? (vs.macros/f6-site-rf form))))
          (f6-pb-hinted w)
          (let [out (vs.macros/f6-walk-top node)]
            (if (identical? out node)
              (f6-pb-hinted w)
              (f6-pb-hinted (f6-subst-first w node out)))))))))

;; ── F6 DIRECT — the compiler finds the fold by walking the form ──
;; The operator's rule: walk every form; the operator is the word reduce; you know what to do. The walk runs in
;; agg-walk-top's result handling, ahead of f6-pb-subst, over the form the aggregation walk answered.
;;   A.  (reduce rf init (pmap chunk-fn (partition-all n src))), rf and chunk-fn unit defns: the partition's chunks
;;       are the fold engine's units (vs.core/prog-h-fold-site: prog-h-fold-slices' units under REDUCE's combine),
;;       chunk-fn the slice fn, rf applied to the partials in chunk order from init, a reduced answer stopping it —
;;       the reduce's own order of application and its own stop, so NO algebra is assumed of rf. Taken
;;       when src is a realized, counted source (vs.core/prog-h-fold-counted?); any other src keeps pmap's window.
;;   A'. the same site whose src is a unit def written (def src (split-lines text)), text a unit def: the chunks are
;;       LineRanges of n lines over the text's ONE leaf (vs.core/prog-h-fold-line-chunks) — partition-all's own
;;       chunking, no line made on the caller, each worker walking its own byte range (the aggregation loop's line
;;       arm, macros.vs -agg-loop). Taken when chunk-fn reads its one parameter exactly once, as the collection of a
;;       clojure.core seq consumer — the position where a seq of lines and a vector of the same lines read alike —
;;       and while src, text and chunk-fn hold what their capture defs froze when the unit loaded (C-9).
;; A let whose binding holds a pure pipeline used once, as a later consumer's collection, is reorganised first
;; (VSv1's auto-par-fuse phase 3, cross-binding fusion): the binding is inlined into its consumer, so the chain
;; reaches the fused fold (F1) whole. Anything else is left exactly as written — as is a site under quote /
;; comment / no-fuse / a user macro call, or one whose names an enclosing binder shadows.
;; cx — what does not change down the walk, ONE vector form [bound defs qprefix caps cnames ns]: AT MOST 7 FIXED
;; PARAMS (macros.vs -agg-extract-3). A defn past eight params is re-framed six plus a rest, and every call of it
;; inside the compiler image packs its tail through a by-name cons no member serves: MEASURED 2026-11-14 on dev image
;; 9fe98806b43f3304 — (defn zz9 [a b c d e f g h i] …) called from a defn answered `E vs.core/cons-cell`, the
;; eight-param twin its value. The first form of this walk had a nine-param and a twelve-param emit fn: every
;; program holding a (reduce f init coll) failed to compile on exactly that row.

(def f6-walk-ns (atom nil))

(defn f6-direct-l2 [a b] (make-list (accumulator-2 a b)))
(defn f6-direct-l3 [a b c] (make-list (accumulator-3 a b c)))
(defn f6-direct-l4 [a b c d] (make-list (accumulator-4 a b c d)))
(defn f6-direct-l6 [a b c d e f] (make-list (accumulator-6 a b c d e f)))
(defn f6-direct-sym [nm] (vs.reader-host/sym nm nil))
(defn f6-direct-core [nm] (vs.reader-host/sym nm "vs.core"))

(defn f6-direct-syms [x acc]
  ;; every symbol name inside a binder form (a params vector, a let
  ;; binding name), destructuring included; literals skipped
  (cond
    (reader-symbol? x) (reader-accum-push acc (reader-symbol-name x))
    (form-vector? x) (loop [i 0 a acc]
                       (if (< i (form-count x)) (recur (+ i 1) (f6-direct-syms (form-nth x i) a)) a))
    (form-list? x) (loop [i 0 a acc]
                     (if (< i (form-count x)) (recur (+ i 1) (f6-direct-syms (form-nth x i) a)) a))
    (form-map? x) (loop [i 0 a acc]
                    (if (< i (form-count x)) (recur (+ i 1) (f6-direct-syms (form-nth x i) a)) a))
    :else acc))

(defn f6-direct-bound? [bound nm]
  (loop [i 0]
    (if (< i (form-count bound))
      (if (= (form-nth bound i) nm) true (recur (+ i 1)))
      false)))

(defn f6-direct-head [x]
  ;; [bare-name core-ok?] for a list's head symbol, else [nil false]
  (if (and (form-list? x) (> (form-count x) 0))
    (let [h (form-nth x 0)]
      (if (reader-symbol? h)
        (make-vector (accumulator-2 (reader-symbol-name h)
                                    (let [n (reader-symbol-ns h)]
                                      (or (nil? n) (= n "clojure.core")))))
        (make-vector (accumulator-2 nil false))))
    (make-vector (accumulator-2 nil false))))

(defn f6-direct-pushv [a v]
  (let [old (deref a)]
    (reset! a (make-vector (reader-accum-push (f1-acc-from old 0 (form-count old)) v)))))

;; cx with another bound
(defn f6-direct-cx [bound cx]
  (make-vector (accumulator-6 bound (form-nth cx 1) (form-nth cx 2) (form-nth cx 3) (form-nth cx 4) (form-nth cx 5))))

;; does x's head name clojure.core's nm here — THE SYMBOL CHECK (f1-core-head?: no local, no def of this namespace,
;; referred from clojure.core, no user macro of the name)
(defn f6-direct-head? [x nm cx]
  (if (if (form-list? x) (> (form-count x) 0) false)
    (f1-core-head? (form-nth x 0) nm (form-nth cx 0) (form-nth cx 5))
    false))

(defn f6-direct-def-ent [defs qname]
  (loop [i 0]
    (if (< i (form-count defs))
      (let [e (form-nth defs i)]
        (if (= (form-nth e 0) qname) e (recur (+ i 1))))
      nil)))

(defn f6-direct-flag? [flags kw]
  (loop [i 0]
    (if (< i (form-count flags))
      (if (= (form-nth flags i) kw) true (recur (+ i 1)))
      false)))

;; the def FORM the bare symbol x names: a def of this unit, defined once (agg-note-def! keeps no form for a name
;; defined again), neither dynamic nor a macro, and no local of the name here; nil for anything else
(defn f6-direct-unit-def [x cx]
  (if (reader-symbol? x)
    (if (nil? (reader-symbol-ns x))
      (if (f6-direct-bound? (form-nth cx 0) (reader-symbol-name x))
        nil
        (let [e (f6-direct-def-ent (form-nth cx 1) (str (form-nth cx 2) (reader-symbol-name x)))]
          (if (nil? e)
            nil
            (if (or (f6-direct-flag? (form-nth e 2) :dynamic) (f6-direct-flag? (form-nth e 2) :macro))
              nil
              (form-nth e 1)))))
      nil)
    nil))

;; a form whose evaluation is nothing observable and may be written twice: a literal, a symbol, an empty collection
(defn f6-direct-simple? [x]
  (cond
    (null-form? x) true
    (reader-symbol? x) true
    (reader-keyword? x) true
    (__vs-isNumberForm x) true
    (js-string? x) true
    (= x true) true
    (= x false) true
    (or (form-vector? x) (form-map? x) (form-set? x)) (= (form-count x) 0)
    :else false))

;; the init form of (def name init) / (def name "doc" init), nil for any other form
(defn f6-direct-def-init [form]
  (if (if (form-list? form) (> (form-count form) 2) false)
    (let [h (form-nth form 0)]
      (if (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (= (reader-symbol-name h) "def") false) false)
        (form-nth form (- (form-count form) 1))
        nil))
    nil))

;; the argument T of a (split-lines T) call of clojure.string's (bare through a refer, or through its alias), else nil
(defn f6-direct-split-lines-arg [x cx]
  (if (if (form-list? x) (= (form-count x) 2) false)
    (let [h (form-nth x 0)]
      (if (reader-symbol? h)
        (if (= (reader-symbol-name h) "split-lines")
          (if (if (nil? (reader-symbol-ns h)) (f6-direct-bound? (form-nth cx 0) "split-lines") false)
            nil
            (if (= (f1-qname h (form-nth cx 5)) "clojure.string/split-lines") (form-nth x 1) nil))
          nil)
        nil))
    nil))

;; is a meaning shift recorded after q's definition (the O6.2 census, agg-census-root!: an alter-var-root /
;; with-redefs / binding / intern / in-ns … head, a with-redefs binder, a user macro call, in a later root form or
;; the site's own): the def may then hold another value than its init computed, and the line source is refused.
;; A name the census holds no definition of is refused the same way.
(defn f6-direct-shift-after? [q]
  (let [cen (deref agg-census)]
    (if (nil? cen)
      true
      (let [n (form-count cen)
            at (loop [i 0 r -1]
                 (if (< i n)
                   (let [e (form-nth cen i)]
                     (recur (+ i 1) (if (if (= (form-nth e 0) q) (= (form-nth e 4) :def) false) (form-nth e 1) r)))
                   r))]
        (if (< at 0)
          true
          (loop [i 0]
            (if (< i n)
              (let [e (form-nth cen i)]
                (if (if (> (form-nth e 1) at) (not (= (form-nth e 4) :def)) false)
                  true
                  (recur (+ i 1))))
              false)))))))

;; === the let reorganisation (VSv1 auto-par-fuse phase 3, cross-binding fusion; injest's lineage) ===
;; A binding whose value is a PURE pipeline — clojure.core map / filter / remove / keep stages, each step fn pure by
;; F1's gate (f1-step-pure?), the whole value pure (f1-purity: its seed too, so moving its evaluation is nothing
;; observable) — and whose name is used exactly once, as the collection of a later reduce / transduce / stage call
;; or a thread's seed, is inlined there and the binding dropped. loop is exempt: its bindings are re-read per
;; iteration by design.

(defn f6-apar-l1 [a]
  (make-list (reader-accum-push (reader-accum-new) a)))

(defn f6-apar-v3 [a b c]
  (make-vector (reader-accum-push (reader-accum-push (reader-accum-push (reader-accum-new) a) b) c)))

(defn f6-apar-drop-last [x]
  ;; x minus its last element, as a list: a nested stage call
  ;; (map f coll) spells its transducer as (map f)
  (make-list (loop [i 0 a (reader-accum-new)]
               (if (< i (- (form-count x) 1))
                 (recur (+ i 1) (reader-accum-push a (form-nth x i)))
                 a))))

(defn f6-apar-stage? [step bound]
  ;; a spelled transducer step (map f) / (filter p) / (remove p) / (keep f) joins when its head is clojure.core's at
  ;; this point of the walk (THE SYMBOL CHECK) and F1's purity gate proves its fn pure
  (let [ns (deref f6-walk-ns)]
    (if (nil? ns)
      false
      (if (nil? (f1-step-kind step 2 bound ns))
        false
        (f1-step-pure? (form-nth step 1) bound ns)))))

(defn f6-apar-spell [el]
  ;; a thread element as a transducer spelling: a call spells as itself
  (if (reader-symbol? el) (f6-apar-l1 el) el))

(defn f6-apar-thread-steps [x from to bound]
  ;; the spelled, judged steps of thread elements from..to, or nil
  (loop [i from a (reader-accum-new)]
    (if (< i to)
      (let [s (f6-apar-spell (form-nth x i))]
        (if (f6-apar-stage? s bound)
          (recur (+ i 1) (reader-accum-push a s))
          nil))
      (make-vector a))))

(defn f6-apar-unroll [x bound]
  ;; [seed steps terminal] — terminal is [rf init has-init] for a
  ;; thread-carried reduce, else nil; steps are spelled transducer
  ;; forms in data-flow order. A form that is no chain at all
  ;; answers [x [] nil]: itself as a zero-step seed.
  (if (not (form-list? x))
    (f6-apar-v3 x (make-vector (reader-accum-new)) nil)
    (let [hd (f6-direct-head x)
          hn (form-nth hd 0)
          n (form-count x)]
      (cond
        ;; thread-last: steps already spelled; a trailing
        ;; (reduce rf init?) rides as the terminal
        (= hn "->>")
        (if (< n 2)
          nil
          (let [last-form (form-nth x (- n 1))
                lh (f6-direct-head last-form)
                term? (and (form-list? last-form) (= (form-nth lh 0) "reduce") (form-nth lh 1)
                           (or (= (form-count last-form) 2) (= (form-count last-form) 3)))
                steps (f6-apar-thread-steps x 2 (if term? (- n 1) n) bound)]
            (if (nil? steps)
              nil
              (f6-apar-v3 (form-nth x 1) steps
                          (if term?
                            (f6-apar-v3 (form-nth last-form 1)
                                        (if (= (form-count last-form) 3) (form-nth last-form 2) nil)
                                        (= (form-count last-form) 3))
                            nil)))))
        ;; thread-first: no legal reduce terminal (the threaded
        ;; value would land in the reducer's slot)
        (= hn "->")
        (if (< n 2)
          nil
          (let [steps (f6-apar-thread-steps x 2 n bound)]
            (if (nil? steps)
              nil
              (f6-apar-v3 (form-nth x 1) steps nil))))
        ;; a nested stage call whose collection unrolls
        (and (= n 3) (f6-apar-stage? (f6-apar-drop-last x) bound))
        (let [inner (f6-apar-unroll (form-nth x (- n 1)) bound)]
          (if (or (nil? inner) (not (nil? (form-nth inner 2))))
            nil
            (f6-apar-v3 (form-nth inner 0)
                        (make-vector (reader-accum-push (f1-acc-from (form-nth inner 1) 0 (form-count (form-nth inner 1)))
                                                        (f6-apar-drop-last x)))
                        nil)))
        :else (f6-apar-v3 x (make-vector (reader-accum-new)) nil)))))

(defn f6-direct-extend-fn [x bound]
  ;; bound + every param name of a fn / defn form, all arities
  (make-vector
    (loop [i 0 a (f1-acc-from bound 0 (form-count bound))]
      (if (< i (form-count x))
        (let [e (form-nth x i)]
          (recur (+ i 1)
                 (cond
                   (form-vector? e) (f6-direct-syms e a)
                   (and (form-list? e) (> (form-count e) 0) (form-vector? (form-nth e 0)))
                   (f6-direct-syms (form-nth e 0) a)
                   :else a)))
        a))))

(defn f6-apar-binder-binds? [x hn nm]
  (cond
    (or (= hn "fn") (= hn "fn*") (= hn "defn") (= hn "defn-"))
    (f6-direct-bound? (f6-direct-extend-fn x (make-vector (reader-accum-new))) nm)
    (or (= hn "let") (= hn "let*") (= hn "loop") (= hn "binding"))
    (let [bv (form-nth x 1)]
      (if (form-vector? bv)
        (loop [j 0]
          (if (< j (form-count bv))
            (if (f6-direct-bound? (make-vector (f6-direct-syms (form-nth bv j) (reader-accum-new))) nm)
              true
              (recur (+ j 2)))
            false))
        false))
    :else false))

(declare f6-apar-uses)

(defn f6-apar-uses-children [x nm]
  (loop [i 0 s 0]
    (if (< i (form-count x))
      (let [u (f6-apar-uses (form-nth x i) nm)]
        (if (< u 0) -1 (recur (+ i 1) (+ s u))))
      s)))

(defn f6-apar-uses [x nm]
  ;; occurrences of the bare symbol nm in x; -1 when any inner
  ;; binder shadows nm (the merge then refuses). Quoted subtrees
  ;; are data: skipped, neither counted nor blocking.
  (cond
    (reader-symbol? x)
    (if (and (= (reader-symbol-name x) nm) (nil? (reader-symbol-ns x))) 1 0)
    (form-list? x)
    (let [hd (f6-direct-head x)
          hn (form-nth hd 0)]
      (cond
        (= hn "quote") 0
        (or (= hn "fn") (= hn "fn*") (= hn "defn") (= hn "defn-") (= hn "let") (= hn "let*") (= hn "loop") (= hn "binding"))
        (if (f6-apar-binder-binds? x hn nm) -1 (f6-apar-uses-children x nm))
        :else (f6-apar-uses-children x nm)))
    (or (form-vector? x) (form-map? x)) (f6-apar-uses-children x nm)
    :else 0))

(declare f6-apar-subst)

(defn f6-apar-subst-children [x nm rhs vec?]
  (loop [i 0 a (reader-accum-new) done false]
    (if (< i (form-count x))
      (if done
        (recur (+ i 1) (reader-accum-push a (form-nth x i)) true)
        (let [r (f6-apar-subst (form-nth x i) nm rhs)]
          (recur (+ i 1) (reader-accum-push a (form-nth r 0)) (= (form-nth r 1) 1))))
      (make-vector (accumulator-2 (if vec? (make-vector a) (make-list a)) (if done 1 0))))))

(defn f6-apar-subst [x nm rhs]
  ;; [x' status] — rhs replaces the single use of nm, but only in
  ;; a seed slot: the collection argument of a reduce / transduce
  ;; / stage call, or a thread's seed element. A use anywhere else
  ;; (or under any binder, or in a map literal) reports 0 and the
  ;; merge refuses. Quoted subtrees are untouched data.
  (cond
    (form-list? x)
    (let [hd (f6-direct-head x)
          hn (form-nth hd 0)
          n (form-count x)]
      (cond
        (= hn "quote") (make-vector (accumulator-2 x 0))
        (and (> n 1) (reader-symbol? (form-nth x (- n 1)))
             (= (reader-symbol-name (form-nth x (- n 1))) nm)
             (nil? (reader-symbol-ns (form-nth x (- n 1))))
             (or (= hn "reduce") (= hn "transduce")
                 (= (vs.macros/f6-stage-recipe (f6-apar-drop-last x)) :stateless)))
        (make-vector (accumulator-2 (make-list (loop [i 0 a (reader-accum-new)]
                                                 (if (< i n)
                                                   (recur (+ i 1) (reader-accum-push a (if (= i (- n 1)) rhs (form-nth x i))))
                                                   a)))
                                    1))
        (and (or (= hn "->>") (= hn "->")) (> n 1)
             (reader-symbol? (form-nth x 1))
             (= (reader-symbol-name (form-nth x 1)) nm)
             (nil? (reader-symbol-ns (form-nth x 1))))
        (make-vector (accumulator-2 (make-list (loop [i 0 a (reader-accum-new)]
                                                 (if (< i n)
                                                   (recur (+ i 1) (reader-accum-push a (if (= i 1) rhs (form-nth x i))))
                                                   a)))
                                    1))
        (or (= hn "fn") (= hn "fn*") (= hn "defn") (= hn "defn-") (= hn "let") (= hn "let*") (= hn "loop") (= hn "binding"))
        (make-vector (accumulator-2 x 0))
        :else (f6-apar-subst-children x nm rhs false)))
    (form-vector? x) (f6-apar-subst-children x nm rhs true)
    :else (make-vector (accumulator-2 x 0))))

(defn f6-apar-extend-one [bound nm-form]
  (make-vector (f6-direct-syms nm-form (f1-acc-from bound 0 (form-count bound)))))

;; is the binding's value a pure pipeline at this point: it unrolls to one stage or more, and F1's gate reads the
;; whole of it — the seed's evaluation included — pure
(defn f6-apar-pipeline? [rhs bound]
  (let [ns (deref f6-walk-ns)]
    (if (nil? ns)
      false
      (let [u (f6-apar-unroll rhs bound)]
        (if (nil? u)
          false
          (if (> (form-count (form-nth u 1)) 0)
            (= (f1-purity rhs bound ns) "pure")
            false))))))

(defn f6-apar-merge-once [bv body bound]
  ;; [bv' body' changed?] — one reorganization: a binding whose
  ;; value is a pure pipeline and whose name is used exactly
  ;; once, in a seed slot, across the later inits and the body is
  ;; inlined there and the binding dropped
  (loop [j 0 bacc bound]
    (if (< (+ j 1) (form-count bv))
      (let [nm-form (form-nth bv j)
            rhs (form-nth bv (+ j 1))]
        (if (if (if (reader-symbol? nm-form) (nil? (reader-symbol-ns nm-form)) false)
              (f6-apar-pipeline? rhs bacc)
              false)
          (let [nm (reader-symbol-name nm-form)
                rebinds (loop [k (+ j 2)]
                          (if (< k (form-count bv))
                            (if (f6-direct-bound? (make-vector (f6-direct-syms (form-nth bv k) (reader-accum-new))) nm)
                              true
                              (recur (+ k 2)))
                            false))
                rest (loop [k (+ j 2) a (reader-accum-new)]
                       (if (< (+ k 1) (form-count bv))
                         (recur (+ k 2) (reader-accum-push a (form-nth bv (+ k 1))))
                         (loop [m 0 a2 a]
                           (if (< m (form-count body))
                             (recur (+ m 1) (reader-accum-push a2 (form-nth body m)))
                             (make-vector a2)))))
                uses (loop [m 0 s 0]
                       (if (< m (form-count rest))
                         (let [uu (f6-apar-uses (form-nth rest m) nm)]
                           (if (< uu 0) -1 (recur (+ m 1) (+ s uu))))
                         s))]
            (if (and (not rebinds) (= uses 1))
              (let [sub (loop [m 0 a (reader-accum-new) done false]
                          (if (< m (form-count rest))
                            (if done
                              (recur (+ m 1) (reader-accum-push a (form-nth rest m)) true)
                              (let [r (f6-apar-subst (form-nth rest m) nm rhs)]
                                (recur (+ m 1) (reader-accum-push a (form-nth r 0)) (= (form-nth r 1) 1))))
                            (make-vector (accumulator-2 (make-vector a) done))))]
                (if (form-nth sub 1)
                  (let [all (form-nth sub 0)
                        pj (quot j 2)
                        n-later (- (form-count all) (form-count body))
                        bv2 (make-vector
                              (loop [p 0 a (reader-accum-new)]
                                (if (< (+ (* p 2) 1) (form-count bv))
                                  (if (= p pj)
                                    (recur (+ p 1) a)
                                    (let [init2 (if (< p pj)
                                                  (form-nth bv (+ (* p 2) 1))
                                                  (form-nth all (- p (+ pj 1))))]
                                      (recur (+ p 1) (reader-accum-push (reader-accum-push a (form-nth bv (* p 2))) init2))))
                                  a)))
                        body2 (make-vector
                                (loop [m 0 a (reader-accum-new)]
                                  (if (< m (form-count body))
                                    (recur (+ m 1) (reader-accum-push a (form-nth all (+ n-later m))))
                                    a)))]
                    (f6-apar-v3 bv2 body2 true))
                  (recur (+ j 2) (f6-apar-extend-one bacc nm-form))))
              (recur (+ j 2) (f6-apar-extend-one bacc nm-form))))
          (recur (+ j 2) (f6-apar-extend-one bacc nm-form))))
      (f6-apar-v3 bv body false))))

(defn f6-apar-merge-all [bv body bound]
  ;; merge-once to a fixpoint; each merge drops one binding
  (loop [b bv d body changed false]
    (let [r (f6-apar-merge-once b d bound)]
      (if (form-nth r 2)
        (recur (form-nth r 0) (form-nth r 1) true)
        (f6-apar-v3 b d changed)))))

;; the reorganised (let …) form, or nil when no binding moved
(defn f6-direct-let [x cx]
  (if (if (or (f6-direct-head? x "let" cx) (f6-direct-head? x "let*" cx)) (> (form-count x) 2) false)
    (let [bv (form-nth x 1)]
      (if (form-vector? bv)
        (let [body (make-vector (f1-acc-from x 2 (form-count x)))
              m (f6-apar-merge-all bv body (form-nth cx 0))]
          (if (form-nth m 2)
            (make-list (loop [i 0 a (accumulator-2 (form-nth x 0) (form-nth m 0))]
                         (if (< i (form-count (form-nth m 1)))
                           (recur (+ i 1) (reader-accum-push a (form-nth (form-nth m 1) i)))
                           a)))
            nil))
        nil))
    nil))

;; === arm A / A' ===

;; is h clojure.core's map / filter / remove / keep / mapcat / reduce / transduce / into at these locals
(defn f6-direct-seq-head? [h locals ns]
  (or (f1-core-head? h "map" locals ns) (f1-core-head? h "filter" locals ns) (f1-core-head? h "remove" locals ns)
      (f1-core-head? h "keep" locals ns) (f1-core-head? h "mapcat" locals ns) (f1-core-head? h "reduce" locals ns)
      (f1-core-head? h "transduce" locals ns) (f1-core-head? h "into" locals ns)))

(defn f6-direct-is-sym? [x nm]
  (if (reader-symbol? x) (if (nil? (reader-symbol-ns x)) (= (reader-symbol-name x) nm) false) false))

(declare f6-direct-seqpos?)

(defn f6-direct-seqpos-kids? [x nm locals]
  (let [l2 (if (form-list? x) (f1-form-locals x locals) locals)]
    (loop [i 0]
      (if (< i (form-count x))
        (if (f6-direct-seqpos? (form-nth x i) nm l2) true (recur (+ i 1)))
        false))))

;; does the bare symbol nm stand, somewhere in x, as the collection of a clojure.core seq consumer: the last item of
;; a map / filter / remove / keep / mapcat / reduce / transduce / into call of three items or more, or the seed of a
;; ->> whose first step is such a call
(defn f6-direct-seqpos? [x nm locals]
  (cond
    (form-list? x)
    (let [n (form-count x)
          ns (deref f6-walk-ns)
          h (if (> n 0) (form-nth x 0) nil)]
      (if (if (> n 2) (if (f6-direct-is-sym? (form-nth x (- n 1)) nm) (f6-direct-seq-head? h locals ns) false) false)
        true
        (if (if (> n 2)
              (if (f6-direct-is-sym? (form-nth x 1) nm)
                (if (f1-core-head? h "->>" locals ns)
                  (let [s2 (form-nth x 2)]
                    (if (if (form-list? s2) (> (form-count s2) 0) false)
                      (f6-direct-seq-head? (form-nth s2 0) locals ns)
                      false))
                  false)
                false)
              false)
          true
          (f6-direct-seqpos-kids? x nm locals))))
    (form-vector? x) (f6-direct-seqpos-kids? x nm locals)
    :else false))

;; a unit defn the engine may hand a LineRange chunk: (defn name doc? attr? [p] body…), ONE fixed param, a plain
;; symbol, read exactly once in the body (f6-apar-uses: an inner binder of the name refuses), at a seq-consumer position
(defn f6-direct-line-fn? [form]
  (if (if (form-list? form) (> (form-count form) 3) false)
    (let [h (form-nth form 0)
          hn (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) "") "")]
      (if (or (= hn "defn") (= hn "defn-"))
        (let [n (form-count form)
              i (loop [k 2]
                  (if (< k n)
                    (let [a (form-nth form k)]
                      (if (or (form-map? a) (if (js-string? a) (not (reader-symbol? a)) false))
                        (recur (+ k 1))
                        k))
                    k))]
          (if (if (< i n) (form-vector? (form-nth form i)) false)
            (let [ps (form-nth form i)]
              (if (if (= (form-count ps) 1) (reader-symbol? (form-nth ps 0)) false)
                (let [p (form-nth ps 0)
                      nm (reader-symbol-name p)]
                  (if (if (nil? (reader-symbol-ns p)) (not (= nm "&")) false)
                    (let [uses (loop [k (+ i 1) s 0]
                                 (if (< k n)
                                   (let [u (f6-apar-uses (form-nth form k) nm)]
                                     (if (< u 0) -1 (recur (+ k 1) (+ s u))))
                                   s))
                          locals (make-vector (accumulator-1 nm))]
                      (if (= uses 1)
                        (loop [k (+ i 1)]
                          (if (< k n)
                            (if (f6-direct-seqpos? (form-nth form k) nm locals) true (recur (+ k 1)))
                            false))
                        false))
                    false))
                false))
            false))
        false))
    false))

;; the text symbol T when src is a bare symbol naming a unit def written (def src (split-lines T)), T a bare symbol
;; naming a plain unit def not shadowed at the site, and no meaning shift follows either definition; else nil
(defn f6-direct-lines-of [src cx]
  (let [d (f6-direct-unit-def src cx)
        init (if (nil? d) nil (f6-direct-def-init d))
        t (if (nil? init)
            nil
            (f6-direct-split-lines-arg init (f6-direct-cx (make-vector (reader-accum-new)) cx)))]
    (if (nil? t)
      nil
      (if (nil? (f6-direct-unit-def t cx))
        nil
        (if (f6-direct-shift-after? (str (form-nth cx 2) (reader-symbol-name src)))
          nil
          (if (f6-direct-shift-after? (str (form-nth cx 2) (reader-symbol-name t)))
            nil
            t))))))

;; (clojure.core/identical? (clojure.core/deref (var s)) s__f6cap) — the C-9 check, the aggregation walk's spelling
(defn f6-direct-ident [s]
  (f6-direct-l3 (vs.reader-host/sym "identical?" "clojure.core")
                (f6-direct-l2 (vs.reader-host/sym "deref" "clojure.core") (f6-direct-l2 (f6-direct-sym "var") s))
                (f6-direct-sym (str (reader-symbol-name s) "__f6cap"))))

;; the capture defns of vars (a vector of bare symbols), each once per walked form, for the fresh-defs assembly
;; (agg-fresh-defs keeps one per unit)
(defn f6-direct-caps! [vars cx]
  (let [caps (form-nth cx 3)
        cnames (form-nth cx 4)]
    (loop [i 0]
      (if (< i (form-count vars))
        (let [v (form-nth vars i)
              nm (str (reader-symbol-name v) "__f6cap")]
          (if (f6-direct-bound? (deref cnames) nm)
            (recur (+ i 1))
            (do (f6-direct-pushv caps (vs.macros/f6-cap-defn v))
                (f6-direct-pushv cnames nm)
                (recur (+ i 1)))))
        nil))))

;; the site as written over a chunk size and a source: (reduce RF INIT (pmap CFN (partition-all n s))), every head
;; the site's own symbol
(defn f6-direct-orig [site n s]
  (let [coll (form-nth site 3)
        input (form-nth coll 2)]
    (f6-direct-l4 (form-nth site 0) (form-nth site 1) (form-nth site 2)
                  (f6-direct-l3 (form-nth coll 0) (form-nth coll 1)
                                (f6-direct-l3 (form-nth input 0) n s)))))

;; (vs.core/prog-h-fold-site RF CFN slices INIT (fn [] orig)) — rf and chunk-fn handed over as the VALUES the site
;; wrote them as (the reduce's first operand, pmap's first operand). MEASURED on pair 23818e80 (2026-11-14,
;; bench/wr/wr_probe.vs, fold_site_test): this runtime reads a var named in value position and a var called in call
;; position by different rules once a with-redefs form has named it, so a (fn [c] (CFN c)) wrapper answered the
;; redefined fn where the written (pmap CFN …) answered the first one. The site keeps the written operands.
(defn f6-direct-engine [site slices orig]
  (let [fn-sym (f6-direct-sym "fn")]
    (f6-direct-l6 (f6-direct-core "prog-h-fold-site")
                  (form-nth site 1)
                  (form-nth (form-nth site 3) 1)
                  slices
                  (form-nth site 2)
                  (f6-direct-l3 fn-sym (make-vector (reader-accum-new)) orig))))

;; VS_F6_LINES: "1" lets a site take arm A' (its chunks cut as LineRanges over the text's leaf); anything else, unset
;; included, sends every site to arm A (the written partitions as the engine's units). Read once a process, as
;; f6-fwd-read reads VS_F6_FWD. OFF by measurement — pair 07fa0eee, 2026-11-14, main's vanilla_1brc.vs, 500,000 rows:
;; with arm A' the fold phase read 17,124 ms on one worker and 15,856 ms on four, against 5,764 and 3,757 for the form
;; as written. Two costs, both on the caller: the chunk cutter's byte loop in core.vs ran 1.5 us a byte (10,509 ms for
;; the 500,000 lines; the same loop in a user defn with its operands cast to long took 22 ms), and every LineRange
;; chunk stores the text in a struct slot, which hashes the WHOLE text (41 ms a chunk over 6.85 MB — five structs
;; 207 ms, 25 vectors holding the text 1,061 ms, 25 vectors holding one LineRange of it 0.7 ms; probes/proto/
;; proto10.vs). The arm comes back on when its chunks are number triples walked by a twin of the chunk fn that takes
;; the leaf as an operand (specs/fold-fix/STATUS.md, the entry of this date).
(def f6-lines-mode (atom 0))
(defn f6-lines-on? []
  (let [m (deref f6-lines-mode)]
    (if (= m 0)
      (let [b (= (System/getenv "VS_F6_LINES") "1")]
        (reset! f6-lines-mode (if b 2 1))
        b)
      (= m 2))))

;; ── ROW v2 + DEFER — THE STREAMED ROW FOLD AND THE DEFERRED FILE VARS (the race lane, 2026-11-15) ───────────────────
;; Size/offset are 64-bit end to end: __row-try takes the fd's wasi/file-size (i64 filestat @32),
;; not file-range-size / the FileRange len field, which were assembled and stored as i32 before the
;; core.vs fr-u64 + type-5 fix (a 13.7 GiB file truncated to size mod 2^32, MAIN rows 59866292).
;; WHAT IT REPLACES. Pair 7's SLURP lane made every (slurp f) answer a deferred text and its split-lines a file-range,
;; two struct values no string or vector row but three reads; and ROW v1 fired on no program whose chunk fn names its
;; parameter after the lines var. MEASURED on pair 5e80a2b4 (2026-11-15, vanilla 500,000 rows): 17.6 s on one worker
;; and 13.9 s on four against pair 6's 4.0 and 2.2 (the file-range re-read and re-split on every seq step), and
;; (vec (str/split-lines (slurp f))) threw "Don't know how to create ISeq from: object".
;; THE RULE HERE. A deferred value is made in ONE place — a top-level (def T (slurp X)) of a program unit, and the
;; (def L (clojure.string/split-lines T)) that names T once — and is read by compiled code in ONE place: the row site
;; (def S (reduce RF {} (pmap CFN (partition-all N L)))) whose RF / CFN / STEP / PARSE / TENTHS are the proven 1BRC
;; shapes. Every other root form that may read T or L (rd-reads?: a free occurrence of the name — no enclosing fn or
;; let of the form binds it — or a namespace-qualified one; any form holding a dynamic name lookup) is preceded by a
;; force that sets the var's root to the string / the vector of lines it stands for, so no string row and no seq row
;; ever meets a deferred value; slurp anywhere else is pair 6's eager read (java-io-form's string branch asks
;; rd-slurp-head; java-io-call? lowers an armed literal path too). A def is deferred only when no earlier
;; root form of the compile may read its name (a fn defined above the def could otherwise run later and read it).
;; THE SITE. The row site is rewritten where it stands (rd-site-form): the helper defns of the streamed fold (the hand
;; program specs/fold-fix/race/proto/row2_helpers.vs, read here as text by the compiler's reader), the C-9 capture
;; defs of the five proven vars, and (def S (let [n N s L fb (fn [] <force L> <the site as written>)] …)): the fast
;; path when n is a positive integer, s is a file-range and the five vars hold what they held; (fb) otherwise, and
;; when the fast path answers nil (a row the byte grammar refuses, a table that fills, a short read). (fb) is the
;; site as written over the forced vector — the walk's arm A sees it there as it saw it before.
;; VS_ROW_TRACE=1 prints one line per decision. VS_F6=0 leaves the site as written (the lines var is forced there).
(declare rd-reads?)

;; RACE-NK-R1 (box 2026-11-16): ROWK1 (one unit per worker) + ROWMAP (__row-map asks vs.core/rt-row-map first); race-nk/r1/apply_row_an.py
;; RACE-NK-R2 (box 2026-11-16): ROWMMAP — __row-unit maps its blocks through the eve-mmap doorbell when the host serves it; race-nk/r2/apply_rowmmap_an.py
;; the streamed fold's helper defns as text (specs/fold-fix/race/rowdefer/row2_helpers.vs, comments dropped):
;; 21 pieces, read back whole by vs.reader/read-string-all at the site (rd-helper-forms)
(def rd-tpl-0 "(def __row-pool (atom [])) (defn __row-zero [a0 n0] (let [a (long a0) n (long n0)] (loop [i 0] (if (< i n) (do (mmap/i32! (unchecked-add a (bit-shift-left i 5)) 0) (recur (unchecked-inc i))) nil)))) (defn __row-window [kb bs] (let [s (bit-shift-left 1 kb) ents (+ 128 (* 32 s)) names (+ ents (* 2 s)) data (+ names (+ (* 32 s) 64)) w (mmap/reserve! (+ data (+ bs 65536)))] (mmap/i64! w (dec s)) (mmap/i64! (+ w 8) 0) (mmap/i64! (+ w 16) 0) (mmap/i64! (+ w 24) (dec (quot s 2))) (mmap/i64! (+ w 32) (- (* 32 s) 8)) (mmap/i64! (+ w 40) ents) (mmap/i64! (+ w 48) names) (mmap/i64! (+ w 56) data) ")
(def rd-tpl-1 "(mmap/i64! (+ w 64) bs) (__row-zero (+ w 140) s) w)) (defn __row-take [kb bs] (let [mask (dec (bit-shift-left 1 kb))] (loop [] (let [v (deref __row-pool) n (count v) j (loop [j 0] (if (< j n) (if (= (mmap/i64 (nth v j)) mask) j (recur (inc j))) -1))] (if (< j 0) (__row-window kb bs) (let [w (nth v j) v2 (loop [i 0 a []] (if (< i n) (recur (inc i) (if (= i j) a (conj a (nth v i)))) a))] (if (compare-and-set! __row-pool v v2) w (recur)))))))) (defn __row-give [w] (let [n (long (mmap/i64 (+ w 16))) ents (long (+ w (mmap/i64 (+ w 40)))) cnt (long (+ w 140))] (loop [j 0] (if (< j n) (do (mmap/i32! ")
(def rd-tpl-2 "(unchecked-add cnt (bit-shift-left (mmap/i32 (unchecked-add ents (bit-shift-left j 2))) 5)) 0) (recur (unchecked-inc j))) nil)) (mmap/i64! (+ w 8) 0) (mmap/i64! (+ w 16) 0) (swap! __row-pool conj w) nil)) (defn __row-scan [b0 start end w0] (let [w (long w0) b (long b0) endl (long end) tb (unchecked-add w 128) mask (long (mmap/i64 w)) ecap (long (mmap/i64 (unchecked-add w 24))) ncap (long (mmap/i64 (unchecked-add w 32))) ents (unchecked-add w (long (mmap/i64 (unchecked-add w 40)))) names (unchecked-add w (long (mmap/i64 (unchecked-add w 48)))) semi (bit-or (bit-shift-left 993737531 32) ")
(def rd-tpl-3 "993737531) nls (bit-or (bit-shift-left 168430090 32) 168430090) ones (bit-or (bit-shift-left 16843009 32) 16843009) high (bit-or (bit-shift-left (bit-or (bit-shift-left 32896 16) 32896) 32) (bit-or (bit-shift-left 32896 16) 32896)) kmul (bit-or (bit-shift-left (bit-or (bit-shift-left 40503 16) 31161) 32) 2135587861) m32 (bit-or (bit-shift-left 65535 16) 65535) pat (bit-or (bit-shift-left 10 32) 808333360) okm (bit-or (bit-shift-left 16773375 16) 61680)] (loop [lstart (long start) p (long start) h 0 rows 0 idx -1 temp 0 namelen 0 nl 0 cpk -1 ntop (long (mmap/i64 (unchecked-add w 8)))] (cond ")
(def rd-tpl-4 "(>= idx 0) (if (= (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 12)) 0) (if (< (mmap/i64 (unchecked-add w 16)) ecap) (if (< (unchecked-add ntop namelen) ncap) (do (mmap/i32! (unchecked-add tb (bit-shift-left idx 5)) h) (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 4) temp) (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 8) temp) (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 12) 1) (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 16) namelen) (mmap/i32! (unchecked-add (unchecked-add tb ")
(def rd-tpl-5 "(bit-shift-left idx 5)) 20) ntop) (mmap/i64! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 24) temp) (mmap/i32! (unchecked-add ents (bit-shift-left (mmap/i64 (unchecked-add w 16)) 2)) idx) (mmap/i64! (unchecked-add w 16) (unchecked-inc (mmap/i64 (unchecked-add w 16)))) (recur lstart p h rows -1 temp namelen nl 0 ntop)) -2) -2) (if (= (bit-and (mmap/i32 (unchecked-add tb (bit-shift-left idx 5))) m32) h) (if (= (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 16)) namelen) (let [d (bit-xor (mmap/i64 (unchecked-add b (unchecked-add lstart cpk))) (mmap/i64 ")
(def rd-tpl-6 "(unchecked-add names (unchecked-add (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 20)) cpk)))) rk (unchecked-subtract namelen cpk)] (if (> rk 8) (if (= d 0) (recur lstart p h rows idx temp namelen nl (unchecked-add cpk 8) ntop) (recur lstart p h rows (bit-and (unchecked-inc idx) mask) temp namelen nl 0 ntop)) (if (= (bit-shift-left (bit-shift-left d (bit-shift-left (unchecked-subtract 8 rk) 2)) (bit-shift-left (unchecked-subtract 8 rk) 2)) 0) (do (if (< temp (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 4))) (mmap/i32! (unchecked-add (unchecked-add tb ")
(def rd-tpl-7 "(bit-shift-left idx 5)) 4) temp) nil) (if (> temp (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 8))) (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 8) temp) nil) (let [c1 (unchecked-add (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 12)) 1) sm (unchecked-add (mmap/i64 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 24)) temp)] (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 12) c1) (mmap/i64! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 24) sm) (recur (unchecked-inc nl) (unchecked-inc nl) 0 ")
(def rd-tpl-8 "(unchecked-inc rows) -1 0 0 0 -1 ntop))) (recur lstart p h rows (bit-and (unchecked-inc idx) mask) temp namelen nl 0 ntop)))) (recur lstart p h rows (bit-and (unchecked-inc idx) mask) temp namelen nl 0 ntop)) (recur lstart p h rows (bit-and (unchecked-inc idx) mask) temp namelen nl 0 ntop))) (>= cpk 0) (if (< cpk namelen) (do (mmap/u8! (unchecked-add names (unchecked-add ntop cpk)) (mmap/u8 (unchecked-add b (unchecked-add lstart cpk)))) (recur lstart p h rows -1 temp namelen nl (unchecked-inc cpk) ntop)) (recur (unchecked-inc nl) (unchecked-inc nl) 0 (unchecked-inc rows) -1 0 0 0 -1 ")
(def rd-tpl-9 "(unchecked-add ntop namelen))) (>= lstart endl) (do (mmap/i64! (unchecked-add w 8) ntop) rows) :else (let [wd (mmap/i64 (unchecked-add b p)) x (bit-xor wd semi) t (bit-and (bit-and (unchecked-subtract x ones) (bit-xor x -1)) high) tu t] (if (= tu 0) (recur lstart (unchecked-add p 8) (unchecked-multiply (bit-xor h wd) kmul) rows -1 0 0 0 -1 ntop) (let [lb (bit-and tu (unchecked-subtract 0 tu))] (if (= 1 0) -1 (let [pos (unchecked-subtract (unsigned-bit-shift-right ")
(def rd-tpl-10 "(unchecked-multiply (bit-and (unchecked-subtract lb 1) ones) ones) 56) 1) hw (unchecked-multiply (bit-xor h (bit-and wd (unchecked-subtract (bit-shift-left 1 (bit-shift-left pos 3)) 1))) kmul) hk (bit-and (bit-xor hw (unsigned-bit-shift-right hw 29)) m32) ts (unchecked-add p (unchecked-add pos 1)) tw (mmap/i64 (unchecked-add b ts)) sgn (bit-shift-right (bit-shift-left (bit-xor tw -1) 59) 63) sh (unsigned-bit-shift-right tw (bit-and sgn 8)) d1 (bit-and (unsigned-bit-shift-right (bit-xor sh -1) 12) 1) n (bit-or (bit-shift-left sh (bit-shift-left d1 3)) (unchecked-multiply d1 48)) v (bit-xor n ")
(def rd-tpl-11 "pat) bad (bit-or (bit-and v okm) (bit-or (bit-and (unchecked-add v 100664838) 268439568) (bit-and sgn (bit-xor (bit-and tw 255) 45))))] (if (= bad 0) (recur lstart p hk rows (bit-and hk mask) (unchecked-subtract (bit-xor (unchecked-add (unchecked-add (unchecked-multiply (bit-and v 15) 100) (unchecked-multiply (bit-and (unsigned-bit-shift-right v 8) 15) 10)) (bit-and (unsigned-bit-shift-right v 24) 15)) sgn) sgn) (unchecked-subtract (unchecked-add p pos) lstart) (unchecked-add ts (unchecked-subtract (unchecked-add (bit-and sgn 1) 4) d1)) 0 ntop) -1)))))))))) (defn __row-align [fd at lim w] ")
(def rd-tpl-12 "(let [d (+ w (mmap/i64 (+ w 56)))] (loop [pos (dec at)] (if (>= pos lim) lim (let [want (min 4096 (- lim pos)) got (wasi/pread! fd pos d want)] (if (< got 1) -1 (let [k (loop [k 0] (if (< k got) (if (= (mmap/u8 (+ d k)) 10) k (recur (inc k))) -1))] (if (< k 0) (recur (+ pos got)) (min lim (+ pos (inc k))))))))))) (defn __row-tail [fd size w] (let [d (+ w (mmap/i64 (+ w 56))) n (min size 65536) st (- size n) got (if (< 0 n) (wasi/pread! fd st d n) 0)] (if (= got n) (loop [e n] (if (if (< 0 e) (= (mmap/u8 (+ d (dec e))) 10) false) (let [e1 (dec e)] (recur (if (if (< 0 e1) (= (mmap/u8 (+ d (dec ")
(def rd-tpl-13 "e1))) 13) false) (dec e1) e1))) (if (if (= e 0) (< 0 st) false) -1 (+ st e)))) -1))) (defn __row-last-nl [a n] (loop [k (dec n)] (if (< k 0) -1 (if (= (mmap/u8 (+ a k)) 10) k (recur (dec k)))))) (def __row-db (= (System/getenv \"VS_EVE_DOORBELL\") \"2147418112\")) (defn __row-dbmap [addr len off path] (loop [] (let [c (mmap/cas-i32! 2147418112 0 3)] (if (= c 0) nil (do (mmap/wait-i32 2147418112 c 0.2) (recur))))) (mmap/store-i32! 2147418116 10) (mmap/store-i32! 2147418120 addr) (mmap/i64! 2147418128 len) (mmap/i64! 2147418136 off) (mmap/store-i32! 2147418160 (mmap/bytes! 2147418176 path)) ")
(def rd-tpl-14 "(mmap/store-i32! 2147418112 1) (loop [] (if (= 2 (mmap/load-i32 2147418112)) nil (do (mmap/wait-i32 2147418112 1 0.2) (recur)))) (let [r (mmap/load-i32 2147418144)] (mmap/store-i32! 2147418112 0) r)) (defn __row-unit [fr e i k w] (let [fd (vs.core/fr-open-stamped fr)] (try (let [d (+ w (mmap/i64 (+ w 56))) bs (mmap/i64 (+ w 64)) p (vs.core/rt-struct-get fr 0) mp (if __row-db (= (first p) \\/) false) ma (bit-and (+ d 65535) -65536) cap (if mp (- bs 16384) bs) step (quot (+ e (dec k)) k) s (* i step) t (min e (* (inc i) step)) rs (if (= i 0) 0 (if (< s e) (__row-align fd s e w) e)) re (if (< t ")
(def rd-tpl-15 "e) (__row-align fd t e w) e) r (if (if (< rs 0) true (< re 0)) -1 (loop [pos rs] (if (< pos re) (let [want (min cap (- re pos)) mo (bit-and pos 4095) ok (if mp (= 0 (__row-dbmap ma (bit-and (+ (+ mo want) 4095) -4096) (- pos mo) p)) false) b (if ok (+ ma mo) d) got (if ok want (wasi/pread! fd pos d want))] (if (= got want) (let [lim (if (< (+ pos got) re) (inc (__row-last-nl b got)) (if (= (mmap/u8 (+ b (dec got))) 10) got (do (mmap/u8! (+ b got) 10) (inc got))))] (if (< 0 lim) (let [n (__row-scan (- b 8) 8 (+ lim 8) w)] (if (< n 0) n (recur (+ pos (min lim got))))) -1)) -1)) 0)))] ")
(def rd-tpl-16 "(vs.core/fr-restamp! fr fd) r) (finally (wasi/close fd))))) (defn __row-merge [dst src] (let [dtb (+ dst 128) stb (+ src 128) mask (mmap/i64 dst) ecap (mmap/i64 (+ dst 24)) ncap (mmap/i64 (+ dst 32)) dents (+ dst (mmap/i64 (+ dst 40))) dnames (+ dst (mmap/i64 (+ dst 48))) sents (+ src (mmap/i64 (+ src 40))) snames (+ src (mmap/i64 (+ src 48))) n (mmap/i64 (+ src 16)) cmax (bit-shift-left 1 31)] (loop [j 0] (if (< j n) (let [ss (+ stb (* 32 (mmap/i32 (+ sents (* 4 j))))) h (mmap/i32 ss) len (mmap/i32 (+ ss 16)) sn (+ snames (mmap/i32 (+ ss 20))) di (loop [i (bit-and h mask)] (if (= (mmap/i32 ")
(def rd-tpl-17 "(+ (+ dtb (* 32 i)) 12)) 0) i (if (if (= (mmap/i32 (+ dtb (* 32 i))) h) (= (mmap/i32 (+ (+ dtb (* 32 i)) 16)) len) false) (if (= 1 (loop [c 0] (if (< c len) (if (= (mmap/u8 (+ (+ dnames (mmap/i32 (+ (+ dtb (* 32 i)) 20))) c)) (mmap/u8 (+ sn c))) (recur (inc c)) 0) 1))) i (recur (bit-and (inc i) mask))) (recur (bit-and (inc i) mask))))) ds (+ dtb (* 32 di))] (if (= (mmap/i32 (+ ds 12)) 0) (let [ne (mmap/i64 (+ dst 16)) ntop (mmap/i64 (+ dst 8))] (if (if (< ne ecap) (< (+ ntop len) ncap) false) (do (mmap/i32! ds h) (mmap/i32! (+ ds 4) (mmap/i32 (+ ss 4))) (mmap/i32! (+ ds 8) (mmap/i32 (+ ss ")
(def rd-tpl-18 "8))) (mmap/i32! (+ ds 12) (mmap/i32 (+ ss 12))) (mmap/i32! (+ ds 16) len) (mmap/i32! (+ ds 20) ntop) (mmap/i64! (+ ds 24) (mmap/i64 (+ ss 24))) (loop [c 0] (if (< c len) (do (mmap/u8! (+ (+ dnames ntop) c) (mmap/u8 (+ sn c))) (recur (inc c))) nil)) (mmap/i32! (+ dents (* 4 ne)) di) (mmap/i64! (+ dst 16) (inc ne)) (mmap/i64! (+ dst 8) (+ ntop len)) (recur (inc j))) -2)) (let [c (+ (mmap/i32 (+ ds 12)) (mmap/i32 (+ ss 12)))] (if (< c cmax) (do (if (< (mmap/i32 (+ ss 4)) (mmap/i32 (+ ds 4))) (mmap/i32! (+ ds 4) (mmap/i32 (+ ss 4))) nil) (if (< (mmap/i32 (+ ds 8)) (mmap/i32 (+ ss 8))) (mmap/i32! ")
(def rd-tpl-19 "(+ ds 8) (mmap/i32 (+ ss 8))) nil) (mmap/i32! (+ ds 12) c) (mmap/i64! (+ ds 24) (+ (mmap/i64 (+ ds 24)) (mmap/i64 (+ ss 24)))) (recur (inc j))) -1)))) 0)))) (defn __row-map [w m0] (let [r (if (= (count m0) 0) (let [f (__row-flat w)] (if (nil? f) (if (nil? __row-tk) (vs.core/rt-row-map w) nil) f)) nil)] (if (if (map? r) true (vs.core/flat-map? r)) r (let [tb (+ w 128) ents (+ w (mmap/i64 (+ w 40))) names (+ w (mmap/i64 (+ w 48))) n (mmap/i64 (+ w 16))] (loop [j 0 m (transient m0)] (if (< j n) (let [s (+ tb (* 32 (mmap/i32 (+ ents (* 4 j)))))] (recur (inc j) (assoc! m (mmap/bytes (+ names (mmap/i32 (+ s 20))) (mmap/i32 (+ s 16))) (__row-mk (mmap/i32 (+ s 4)) (mmap/i64 (+ s 24)) (mmap/i32 (+ s 8)) ")
(def rd-tpl-20 "(mmap/i32 (+ s 12)))))) (persistent! m))))))) (defn __row-dbop [op addr len fr] (let [st (vs.core/rt-struct-get fr 1)] (loop [] (let [c (mmap/cas-i32! 2147418112 0 3)] (if (= c 0) nil (do (mmap/wait-i32 2147418112 c 0.2) (recur))))) (mmap/store-i32! 2147418116 op) (mmap/store-i32! 2147418120 addr) (mmap/i64! 2147418128 len) (mmap/i64! 2147418136 (nth st 2)) (mmap/f64! 2147418168 (nth st 3)) (mmap/store-i32! 2147418160 (mmap/bytes! 2147418176 (vs.core/rt-struct-get fr 0))) (mmap/store-i32! 2147418112 1) (loop [] (if (= 2 (mmap/load-i32 2147418112)) nil (do (mmap/wait-i32 2147418112 1 0.2) (recur)))) (let [e (mmap/load-i32 2147418144) z (mmap/i64 2147418152)] (mmap/store-i32! 2147418112 0) (if (= e 0) z (- 0 e))))) (defn __row-cget [fr m0] (if (if __row-db (< (count (vs.core/rt-struct-get fr 0)) 1000) false) (let [room (bit-shift-left 1 23) a0 (mmap/reserve! (+ room 65536)) w (bit-and (+ a0 65535) -65536) z (__row-dbop 12 w room fr)] (if (< z 128) nil (if (if (<= (mmap/i64 (+ w 16)) (mmap/i64 (+ w 24))) (= z (+ (mmap/i64 (+ w 48)) (mmap/i64 (+ w 8)))) false) (__row-map w m0) nil))) nil)) (defn __row-mapc [fr w m0] (if (if __row-db (< (count (vs.core/rt-struct-get fr 0)) 1000) false) (__row-dbop 11 w (+ (mmap/i64 (+ w 48)) (mmap/i64 (+ w 8))) fr) nil) (__row-map w m0)) (defn __row-try [fr m0 kb] (let [nw (vs.core/prog--available-processors--0) k0 (if (< nw 2) 1 nw) fd (vs.core/fr-open-stamped fr) e0 (wasi/file-size fd) bs (max 262144 (min 8388608 (+ 65536 (quot (+ e0 (dec k0)) k0)))) w0 (__row-take kb bs) e (__row-tail fd e0 w0)] (wasi/close fd) (if (< e 1) -1 (let [k (if (< e (* k0 65536)) 1 k0) idxs (loop [i 0 v []] (if (< i k) (recur (inc i) (conj v i)) v)) rs (vs.core/prog--thread-pmap-chunks--2 (fn [i] (let [w (if (= i 0) w0 (__row-take kb bs)) c (__row-unit fr e i k w)] (if (= c 0) w (do (__row-give w) c)))) idxs) worst (loop ")
(def rd-tpl-21 "[j 0 b 0] (if (< j k) (let [x (nth rs j)] (recur (inc j) (if (< x 0) (if (= x -1) -1 (if (= b -1) -1 -2)) b))) b))] (if (< worst 0) (do (loop [j 0] (if (< j k) (do (if (< 0 (nth rs j)) (__row-give (nth rs j)) nil) (recur (inc j))) nil)) worst) (let [dst (nth rs 0) mc (loop [j 1] (if (< j k) (let [c (__row-merge dst (nth rs j))] (if (< c 0) c (recur (inc j)))) 0)) out (if (< mc 0) mc (__row-mapc fr dst m0))] (loop [j 0] (if (< j k) (do (__row-give (nth rs j)) (recur (inc j))) nil)) out)))))) (defn __row-run [fr m0] (if (= (vs.core/rt-struct-get fr 2) 0) (let [c (__row-cget fr m0)] (if (if (map? c) true (vs.core/flat-map? c)) c (let [r (__row-try fr m0 12)] (if (number? ")
(def rd-tpl-22 "r) (if (= r -2) (let [r2 (__row-try fr m0 16)] (if (number? r2) nil r2)) nil) r)))) nil))")
;; RACE-NK VSF (box 2026-11-16, race-nk/r7): the flat builder — the merged window as ONE eve EVS1 chunk leaf and an
;; order leaf (the HAMT's iteration order: kernel xxh3_128 over [0x01][key], the CHAMP walk on an explicit stack) →
;; a vs.core/FlatMap; nil for n <= 8 (an array map keeps its insertion order on the HAMT path) or when the walk does
;; not place every row. Scratch: the window's pread region (the fold's own per-thread scratch, rule 12: written
;; before it is read, never a value, given back with the window). Given to a site only when its def is flat
;; (rd-fc-record!); every other site gets rd-tpl-vsf-off, whose __row-flat answers nil.
(def rd-tpl-vsf "(defn __row-flat [w0] (let [w (long w0) n (long (mmap/i64 (unchecked-add w 16)))]
 (if (<= n 8) nil
  (let [tb (unchecked-add w 128) ents (unchecked-add w (long (mmap/i64 (unchecked-add w 40)))) names (unchecked-add w (long (mmap/i64 (unchecked-add w 48))))
        xa (bit-and (unchecked-add (unchecked-add w (long (mmap/i64 (unchecked-add w 56)))) 15) -16) xb (unchecked-add xa (bit-shift-left n 2))
        rec (bit-and (unchecked-add (unchecked-add xb (bit-shift-left n 2)) 15) -16) ra (unchecked-add rec (unchecked-multiply 24 n)) rb (unchecked-add ra (bit-shift-left n 2))
        st (unchecked-add rb (bit-shift-left n 2)) hs (unchecked-add st 12288)
        ix (do (loop [j 0] (if (< j n) (do (mmap/i32! (unchecked-add xa (bit-shift-left j 2)) (mmap/i32 (unchecked-add ents (bit-shift-left j 2)))) (recur (unchecked-inc j))) nil))
             (loop [width 1 src xa dst xb]
               (if (< width n)
                 (do (loop [lo 0]
                       (if (< lo n)
                         (let [mid (min (unchecked-add lo width) n) hi (min (unchecked-add lo (bit-shift-left width 1)) n)]
                           (loop [i lo j mid k lo]
                             (if (< k hi)
                               (if (if (< i mid)
                                     (if (< j hi)
                                       (let [sx (unchecked-add tb (bit-shift-left (long (mmap/i32 (unchecked-add src (bit-shift-left i 2)))) 5))
                                             sy (unchecked-add tb (bit-shift-left (long (mmap/i32 (unchecked-add src (bit-shift-left j 2)))) 5))
                                             lx (long (mmap/i32 (unchecked-add sx 16))) ly (long (mmap/i32 (unchecked-add sy 16)))]
                                         (if (= lx ly)
                                           (let [px (unchecked-add names (long (mmap/i32 (unchecked-add sx 20)))) py (unchecked-add names (long (mmap/i32 (unchecked-add sy 20))))]
                                             (loop [c 0] (if (< c lx) (let [u (long (mmap/u8 (unchecked-add px c))) v (long (mmap/u8 (unchecked-add py c)))] (if (= u v) (recur (unchecked-inc c)) (< u v))) true)))
                                           (if (< lx 256) (if (< ly 256) (< lx ly) true)
                                             (if (< ly 256) false
                                               (loop [s 0] (let [u (bit-and (bit-shift-right lx s) 255) v (bit-and (bit-shift-right ly s) 255)] (if (= u v) (recur (unchecked-add s 8)) (if (< u v) true false))))))))
                                       true)
                                     false)
                                 (do (mmap/i32! (unchecked-add dst (bit-shift-left k 2)) (mmap/i32 (unchecked-add src (bit-shift-left i 2)))) (recur (unchecked-inc i) j (unchecked-inc k)))
                                 (do (mmap/i32! (unchecked-add dst (bit-shift-left k 2)) (mmap/i32 (unchecked-add src (bit-shift-left j 2)))) (recur i (unchecked-inc j) (unchecked-inc k))))
                               nil))
                           (recur (unchecked-add lo (bit-shift-left width 1))))
                         nil))
                     (recur (bit-shift-left width 1) dst src))
                 (long src))))
        kbytes (loop [j 0 t 0] (if (< j n) (recur (unchecked-inc j) (unchecked-add t (long (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left (long (mmap/i32 (unchecked-add ents (bit-shift-left j 2)))) 5)) 16))))) t))
        _h (loop [i 0]
             (if (< i n)
               (let [s (unchecked-add tb (bit-shift-left (long (mmap/i32 (unchecked-add ix (bit-shift-left i 2)))) 5)) l (long (mmap/i32 (unchecked-add s 16))) src (unchecked-add names (long (mmap/i32 (unchecked-add s 20)))) r (unchecked-add rec (unchecked-multiply 24 i))]
                 (mmap/u8! hs 1)
                 (loop [k 0] (if (< k l) (do (mmap/u8! (unchecked-add (unchecked-add hs 1) k) (mmap/u8 (unchecked-add src k))) (recur (unchecked-inc k))) nil))
                 (vs.core/rt-xxh3-128! hs (unchecked-inc l) r)
                 (mmap/i32! (unchecked-add r 16) i)
                 (mmap/i32! (unchecked-add ra (bit-shift-left i 2)) i)
                 (recur (unchecked-inc i)))
               nil))
        ro (loop [width 1 src ra dst rb]
             (if (< width n)
               (do (loop [lo 0]
                     (if (< lo n)
                       (let [mid (min (unchecked-add lo width) n) hi (min (unchecked-add lo (bit-shift-left width 1)) n)]
                         (loop [i lo j mid k lo]
                           (if (< k hi)
                             (if (if (< i mid)
                                   (if (< j hi)
                                     (let [ri (long (mmap/i32 (unchecked-add src (bit-shift-left i 2)))) rj (long (mmap/i32 (unchecked-add src (bit-shift-left j 2))))
                                           ha (unchecked-add rec (unchecked-multiply 24 ri)) hb (unchecked-add rec (unchecked-multiply 24 rj))]
                                       (loop [s 0]
                                         (if (<= s 125)
                                           (let [bi (bit-shift-right s 3) bo (bit-and s 7)
                                                 ca (if (>= bi 15) (long (mmap/u8 (unchecked-add ha 15))) (bit-or (long (mmap/u8 (unchecked-add ha bi))) (bit-shift-left (long (mmap/u8 (unchecked-add (unchecked-add ha bi) 1))) 8)))
                                                 cb (if (>= bi 15) (long (mmap/u8 (unchecked-add hb 15))) (bit-or (long (mmap/u8 (unchecked-add hb bi))) (bit-shift-left (long (mmap/u8 (unchecked-add (unchecked-add hb bi) 1))) 8)))
                                                 ma (bit-and (bit-shift-right ca bo) 31) mb (bit-and (bit-shift-right cb bo) 31)]
                                             (if (= ma mb) (recur (unchecked-add s 5)) (if (< ma mb) true false)))
                                           (if (<= ri rj) true false))))
                                     true)
                                   false)
                               (do (mmap/i32! (unchecked-add dst (bit-shift-left k 2)) (mmap/i32 (unchecked-add src (bit-shift-left i 2)))) (recur (unchecked-inc i) j (unchecked-inc k)))
                               (do (mmap/i32! (unchecked-add dst (bit-shift-left k 2)) (mmap/i32 (unchecked-add src (bit-shift-left j 2)))) (recur i (unchecked-inc j) (unchecked-inc k))))
                             nil))
                         (recur (unchecked-add lo (bit-shift-left width 1))))
                       nil))
                   (recur (bit-shift-left width 1) dst src))
               (long src)))
        order (vs.core/rt-strleaf (bit-shift-left n 2))
        ob (long (vs.core/rt-blob-off order))
        _o (do (mmap/i32! st 0) (mmap/i32! (unchecked-add st 4) n) (mmap/i32! (unchecked-add st 8) 0)
             (loop [sp 1 out 0]
               (if (< 0 sp)
                 (let [e (unchecked-add st (unchecked-multiply 12 (unchecked-subtract sp 1))) lo (long (mmap/i32 e)) hi (long (mmap/i32 (unchecked-add e 4))) s (long (mmap/i32 (unchecked-add e 8)))]
                   (if (< s 0)
                     (recur (unchecked-subtract sp 1) (loop [a lo o out] (if (< a hi) (do (mmap/i32! (unchecked-add ob (bit-shift-left o 2)) (mmap/i32 (unchecked-add (unchecked-add rec (unchecked-multiply 24 (long (mmap/i32 (unchecked-add ro (bit-shift-left a 2)))))) 16))) (recur (unchecked-inc a) (unchecked-inc o))) o)))
                     (let [bi (bit-shift-right s 3) bo (bit-and s 7)
                           o2 (loop [a lo o out]
                                (if (< a hi)
                                  (let [b (loop [b (unchecked-inc a)]
                                            (if (< b hi)
                                              (let [ha (unchecked-add rec (unchecked-multiply 24 (long (mmap/i32 (unchecked-add ro (bit-shift-left a 2)))))) hb (unchecked-add rec (unchecked-multiply 24 (long (mmap/i32 (unchecked-add ro (bit-shift-left b 2))))))
                                    ")
;; the second half of __row-flat's text: one string constant of ~16 KB made the builder's own `core` verb fault
;; (race-nk LOG 2026-11-17, R9: out of bounds at 0x64656b63); rd-helper-text joins the two, the text unchanged
(def rd-tpl-vsf2 "                ca (if (>= bi 15) (long (mmap/u8 (unchecked-add ha 15))) (bit-or (long (mmap/u8 (unchecked-add ha bi))) (bit-shift-left (long (mmap/u8 (unchecked-add (unchecked-add ha bi) 1))) 8)))
                                                    cb (if (>= bi 15) (long (mmap/u8 (unchecked-add hb 15))) (bit-or (long (mmap/u8 (unchecked-add hb bi))) (bit-shift-left (long (mmap/u8 (unchecked-add (unchecked-add hb bi) 1))) 8)))]
                                                (if (= (bit-and (bit-shift-right ca bo) 31) (bit-and (bit-shift-right cb bo) 31)) (recur (unchecked-inc b)) b))
                                              b))]
                                    (if (= b (unchecked-inc a))
                                      (do (mmap/i32! (unchecked-add ob (bit-shift-left o 2)) (mmap/i32 (unchecked-add (unchecked-add rec (unchecked-multiply 24 (long (mmap/i32 (unchecked-add ro (bit-shift-left a 2)))))) 16))) (recur b (unchecked-inc o)))
                                      (recur b o)))
                                  o))
                           sp2 (loop [z hi sp2 (unchecked-subtract sp 1)]
                                 (if (< lo z)
                                   (let [a (loop [a (unchecked-subtract z 1)]
                                             (if (< lo a)
                                               (let [ha (unchecked-add rec (unchecked-multiply 24 (long (mmap/i32 (unchecked-add ro (bit-shift-left (unchecked-subtract a 1) 2)))))) hb (unchecked-add rec (unchecked-multiply 24 (long (mmap/i32 (unchecked-add ro (bit-shift-left (unchecked-subtract z 1) 2))))))
                                                     ca (if (>= bi 15) (long (mmap/u8 (unchecked-add ha 15))) (bit-or (long (mmap/u8 (unchecked-add ha bi))) (bit-shift-left (long (mmap/u8 (unchecked-add (unchecked-add ha bi) 1))) 8)))
                                                     cb (if (>= bi 15) (long (mmap/u8 (unchecked-add hb 15))) (bit-or (long (mmap/u8 (unchecked-add hb bi))) (bit-shift-left (long (mmap/u8 (unchecked-add (unchecked-add hb bi) 1))) 8)))]
                                                 (if (= (bit-and (bit-shift-right ca bo) 31) (bit-and (bit-shift-right cb bo) 31)) (recur (unchecked-subtract a 1)) a))
                                               a))]
                                     (if (< 1 (unchecked-subtract z a))
                                       (let [e (unchecked-add st (unchecked-multiply 12 sp2))
                                             h0 (unchecked-add rec (unchecked-multiply 24 (long (mmap/i32 (unchecked-add ro (bit-shift-left a 2))))))
                                             h1 (unchecked-add rec (unchecked-multiply 24 (long (mmap/i32 (unchecked-add ro (bit-shift-left (unchecked-subtract z 1) 2))))))
                                             same (if (= (mmap/i64 h0) (mmap/i64 h1)) (= (mmap/i64 (unchecked-add h0 8)) (mmap/i64 (unchecked-add h1 8))) false)]
                                         (mmap/i32! e a) (mmap/i32! (unchecked-add e 4) z) (mmap/i32! (unchecked-add e 8) (if same -1 (unchecked-add s 5)))
                                         (recur a (unchecked-inc sp2)))
                                       (recur a sp2)))
                                   sp2))]
                       (recur sp2 o2))))
                 out)))
        nv (if (< n 128) 1 (if (< n 16384) 2 3))
        kdata (bit-and (unchecked-add 32 (unchecked-add nv 5)) -4)
        kby (unchecked-add kdata (bit-shift-left (unchecked-inc n) 2))
        vstart (bit-and (unchecked-add (unchecked-add kby kbytes) 7) -8)
        vecn (unchecked-add vstart (unchecked-multiply 40 n))
        wide (> (unchecked-add (unchecked-add vecn (unchecked-add 1 nv)) (unchecked-add (bit-shift-left n 1) (unchecked-add nv 5))) 65528)
        ow (if wide 4 2)
        root (unchecked-add (unchecked-add vecn (unchecked-add 1 nv)) (unchecked-multiply ow n))
        tt (unchecked-add root (unchecked-add (unchecked-add 1 nv) (bit-shift-left ow 1)))
        tkl (if (nil? __row-tk) 0 (long (vs.core/rt-strlen __row-tk)))
        len (bit-and (unchecked-add (unchecked-add tt (if (nil? __row-tk) 0 (unchecked-add (if (< tkl 128) 11 12) tkl))) 7) -8)
        chunk (vs.core/rt-strleaf len)
        b (long (vs.core/rt-blob-off chunk))]
   (if (= _o n) (do
    (mmap/i32! b 827545157) (mmap/u8! (unchecked-add b 4) 1) (mmap/u8! (unchecked-add b 5) 0) (mmap/u16! (unchecked-add b 6) (bit-or (if wide 1 0) (if (nil? __row-tk) 0 4)))
    (mmap/i32! (unchecked-add b 8) len) (mmap/i32! (unchecked-add b 12) root) (mmap/i32! (unchecked-add b 16) 0)
    (mmap/i32! (unchecked-add b 20) 0) (mmap/i32! (unchecked-add b 24) 0) (mmap/i32! (unchecked-add b 28) (if (nil? __row-tk) 0 tt))
    (mmap/u8! (unchecked-add b 32) 35)
    (loop [p (unchecked-add b 33) v n] (if (< v 128) (do (mmap/u8! p v) (mmap/u8! (unchecked-inc p) 19) (loop [q (unchecked-add p 2)] (if (< q (unchecked-add b kdata)) (do (mmap/u8! q 0) (recur (unchecked-inc q))) nil))) (do (mmap/u8! p (bit-or (bit-and v 127) 128)) (recur (unchecked-inc p) (unsigned-bit-shift-right v 7)))))
    (loop [j 0 at 0]
      (if (< j n)
        (let [s (unchecked-add tb (bit-shift-left (long (mmap/i32 (unchecked-add ix (bit-shift-left j 2)))) 5)) l (long (mmap/i32 (unchecked-add s 16))) src (unchecked-add names (long (mmap/i32 (unchecked-add s 20)))) dst (unchecked-add (unchecked-add b kby) at)]
          (mmap/i32! (unchecked-add (unchecked-add b kdata) (bit-shift-left j 2)) at)
          (loop [k 0] (if (< k l) (do (mmap/u8! (unchecked-add dst k) (mmap/u8 (unchecked-add src k))) (recur (unchecked-inc k))) nil))
          (recur (unchecked-inc j) (unchecked-add at l)))
        (mmap/i32! (unchecked-add (unchecked-add b kdata) (bit-shift-left n 2)) at)))
    (loop [q (unchecked-add (unchecked-add b kby) kbytes)] (if (< q (unchecked-add b vstart)) (do (mmap/u8! q 0) (recur (unchecked-inc q))) nil))
    (loop [j 0]
      (if (< j n)
        (let [s (unchecked-add tb (bit-shift-left (long (mmap/i32 (unchecked-add ix (bit-shift-left j 2)))) 5)) o (unchecked-add (unchecked-add b vstart) (unchecked-multiply 40 j))]
          (mmap/i64! o 656419)
          (mmap/i64! (unchecked-add o 8) (mmap/i32 (unchecked-add s 4)))
          (mmap/i64! (unchecked-add o 16) (mmap/i64 (unchecked-add s 24)))
          (mmap/i64! (unchecked-add o 24) (mmap/i32 (unchecked-add s 8)))
          (mmap/i64! (unchecked-add o 32) (mmap/i32 (unchecked-add s 12)))
          (recur (unchecked-inc j)))
        nil))
    (mmap/u8! (unchecked-add b vecn) 34)
    (let [p0 (loop [p (unchecked-add (unchecked-add b vecn) 1) v n] (if (< v 128) (do (mmap/u8! p v) (unchecked-inc p)) (do (mmap/u8! p (bit-or (bit-and v 127) 128)) (recur (unchecked-inc p) (unsigned-bit-shift-right v 7)))))]
      (loop [j 0 p p0] (if (< j n) (do (if wide (mmap/i32! p (unchecked-add vstart (unchecked-multiply 40 j))) (mmap/u16! p (unchecked-add vstart (unchecked-multiply 40 j)))) (recur (unchecked-inc j) (unchecked-add p ow))) nil)))
    (mmap/u8! (unchecked-add b root) 39)
    (let [p (loop [p (unchecked-add (unchecked-add b root) 1) v n] (if (< v 128) (do (mmap/u8! p v) (unchecked-inc p)) (do (mmap/u8! p (bit-or (bit-and v 127) 128)) (recur (unchecked-inc p) (unsigned-bit-shift-right v 7)))))]
      (if wide (do (mmap/i32! p 32) (mmap/i32! (unchecked-add p 4) vecn)) (do (mmap/u16! p 32) (mmap/u16! (unchecked-add p 2) vecn)))
      (loop [q (unchecked-add p (bit-shift-left ow 1))] (if (< q (unchecked-add b len)) (do (mmap/u8! q 0) (recur (unchecked-inc q))) nil)))
    (if (nil? __row-tk) nil
      (let [t (unchecked-add b tt) kp (unchecked-add t (if (< tkl 128) 2 3))]
        (mmap/u8! t 1)
        (if (< tkl 128) (mmap/u8! (unchecked-inc t) tkl) (do (mmap/u8! (unchecked-inc t) (bit-or (bit-and tkl 127) 128)) (mmap/u8! (unchecked-add t 2) (unsigned-bit-shift-right tkl 7))))
        (mmap/bytes! kp __row-tk)
        (mmap/i64! (unchecked-add kp tkl) 0)
        (mmap/u8! (unchecked-add (unchecked-add kp tkl) 8) 0)))
    (vs.core/flat-map chunk order)) nil))))) ")
(def rd-tpl-vsf-off "(defn __row-flat [w0] nil) ")
(def rd-fc-on (atom false))
(defn rd-cat4 [a b c d] (str a b c d))
(defn rd-helper-text [] (str (if (deref rd-fc-on) (str rd-tpl-vsf rd-tpl-vsf2) rd-tpl-vsf-off) (rd-cat4 (rd-cat4 (rd-cat4 rd-tpl-0 rd-tpl-1 rd-tpl-2 rd-tpl-3) (rd-cat4 rd-tpl-4 rd-tpl-5 rd-tpl-6 rd-tpl-7) (rd-cat4 rd-tpl-8 rd-tpl-9 rd-tpl-10 rd-tpl-11) (rd-cat4 rd-tpl-12 rd-tpl-13 rd-tpl-14 rd-tpl-15)) (rd-cat4 (rd-cat4 rd-tpl-16 rd-tpl-17 rd-tpl-18 rd-tpl-19) (rd-cat4 rd-tpl-20 rd-tpl-21 rd-tpl-22 "") "" "") "" "")))

(def rd-vars (atom nil))
(def rd-forms (atom []))
(def rd-busy (atom false))
(def rd-pending (atom nil))
(def rd-slurp-arm (atom false))
(def rd-trace-mode (atom 0))

(defn rd-trace? []
  (let [m (deref rd-trace-mode)]
    (if (= m 0)
      (let [b (= (System/getenv "VS_ROW_TRACE") "1")]
        (reset! rd-trace-mode (if b 2 1))
        b)
      (= m 2))))

(defn rd-trace! [msg]
  (if (rd-trace?) (println (str "VS_ROW_TRACE " msg)) nil))

;; ── the recognisers (ROW v1's, 2026-11-14, with: one body form required; every refusal nil or false as its caller
;; reads it; number literals compared by their text) ──
(defn f6-row-l5 [a b c d e] (make-list (accumulator-5 a b c d e)))

;; the bare name of x's head symbol, nil for anything else
(defn f6-row-hn [x]
  (if (form-list? x)
    (if (> (form-count x) 0)
      (let [h (form-nth x 0)]
        (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) nil) nil))
      nil)
    nil))

;; [params body] of a defn/defn- form of ONE arity and ONE body form (a docstring and attr maps skipped), else nil
(defn f6-row-defn-parts [form]
  (if (form-list? form)
    (let [hn (f6-row-hn form)
          n (form-count form)]
      (if (or (= hn "defn") (= hn "defn-"))
        (let [i (loop [k 2]
                  (if (< k n)
                    (let [a (form-nth form k)]
                      (if (or (form-map? a) (if (js-string? a) (not (reader-symbol? a)) false)) (recur (+ k 1)) k))
                    k))]
          (if (if (= n (+ i 2)) (form-vector? (form-nth form i)) false)
            (make-vector (accumulator-2 (form-nth form i) (form-nth form (+ i 1))))
            nil))
        nil))
    nil))

;; is x the call (nm …) of clojure.core's nm at these locals — THE SYMBOL CHECK, as f6-direct-head?
(defn f6-row-call? [x nm cx]
  (f6-direct-head? x nm cx))

;; are the forms a and b the same reading: symbols by name and namespace, lists and vectors element by element,
;; anything else (a number, a string, a keyword) by its text
(declare rd-form=?)
(defn rd-form-kids=? [a b]
  (let [n (form-count a)]
    (if (= n (form-count b))
      (loop [i 0]
        (if (< i n) (if (rd-form=? (form-nth a i) (form-nth b i)) (recur (+ i 1)) false) true))
      false)))
(defn rd-form=? [a b]
  (cond
    (reader-symbol? a)
    (if (reader-symbol? b)
      (if (= (reader-symbol-name a) (reader-symbol-name b)) (= (reader-symbol-ns a) (reader-symbol-ns b)) false)
      false)
    (reader-symbol? b) false
    (form-list? a) (if (form-list? b) (rd-form-kids=? a b) false)
    (form-vector? a) (if (form-vector? b) (rd-form-kids=? a b) false)
    (or (form-list? b) (form-vector? b) (form-map? a) (form-map? b) (form-set? a) (form-set? b)) false
    :else (= (str a) (str b))))

;; is the form x the number literal k (compared by text: a reader number's own spelling)
(defn f6-row-num? [x k]
  (if (__vs-isNumberForm x) (= (str x) (str k)) false))

;; the two subs shapes of the row's parse/tenths: (subs S a) and (subs S a b), S the very symbol
(defn f6-row-subs3? [x s a cx]
  (if (if (form-list? x) (= (form-count x) 3) false)
    (if (f6-row-call? x "subs" cx)
      (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name s))
        (rd-form=? (form-nth x 2) a)
        false)
      false)
    false))

(defn f6-row-subs4? [x s a b cx]
  (if (if (form-list? x) (= (form-count x) 4) false)
    (if (f6-row-call? x "subs" cx)
      (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name s))
        (if (rd-form=? (form-nth x 2) a) (rd-form=? (form-nth x 3) b) false)
        false)
      false)
    false))

;; (parse-long inner) with inner the very form
(defn f6-row-pl? [x inner cx]
  (if (if (form-list? x) (= (form-count x) 2) false)
    (if (f6-row-call? x "parse-long" cx) (rd-form=? (form-nth x 1) inner) false)
    false))

;; is the form x the string literal s (a string, no symbol)
(defn f6-row-str? [x s]
  (if (js-string? x) (if (reader-symbol? x) false (= x s)) false))

;; PT's def is the tenths shape, exact modulo the let's local names:
;; (let [neg (= (first S) \-) s2 (if neg (subs S 1) S) d (str/index-of s2 ".")
;;       v (+ (* 10 (parse-long (subs s2 0 d))) (parse-long (subs s2 (inc d))))] (if neg (- v) v))
(defn f6-row-tenths? [form cx]
  (let [parts (f6-row-defn-parts form)]
    (if (nil? parts)
      false
      (let [ps (form-nth parts 0)
            body (form-nth parts 1)]
        (and (= (form-count ps) 1)
             (reader-symbol? (form-nth ps 0))
             (form-list? body)
             (= (form-count body) 3)
             (= (f6-row-hn body) "let")
             (let [s (form-nth ps 0)
                   bv (form-nth body 1)
                   out (form-nth body 2)]
               (and (form-vector? bv)
                    (= (form-count bv) 8)
                    (let [neg (form-nth bv 0) e1 (form-nth bv 1) s2 (form-nth bv 2) e3 (form-nth bv 3)
                          d (form-nth bv 4) e5 (form-nth bv 5) v (form-nth bv 6) e7 (form-nth bv 7)]
                      (and (reader-symbol? neg) (reader-symbol? s2) (reader-symbol? d) (reader-symbol? v)
                           ;; e1: (= (first S) \-)
                           (form-list? e1) (= (form-count e1) 3) (f6-row-call? e1 "=" cx)
                           (form-list? (form-nth e1 1)) (= (form-count (form-nth e1 1)) 2)
                           (f6-row-call? (form-nth e1 1) "first" cx)
                           (f6-direct-is-sym? (form-nth (form-nth e1 1) 1) (reader-symbol-name s))
                           (let [cs (str (form-nth e1 2))] (or (= cs "-") (= cs "\\-")))
                           ;; e3: (if neg (subs S 1) S)
                           (form-list? e3) (= (form-count e3) 4) (= (f6-row-hn e3) "if")
                           (f6-direct-is-sym? (form-nth e3 1) (reader-symbol-name neg))
                           (f6-row-subs3? (form-nth e3 2) s 1 cx)
                           (f6-direct-is-sym? (form-nth e3 3) (reader-symbol-name s))
                           ;; e5: (str/index-of s2 ".")
                           (form-list? e5) (= (form-count e5) 3)
                           (= (f1-qname (form-nth e5 0) (form-nth cx 5)) "clojure.string/index-of")
                           (f6-direct-is-sym? (form-nth e5 1) (reader-symbol-name s2))
                           (f6-row-str? (form-nth e5 2) ".")
                           ;; e7: (+ (* 10 (parse-long (subs s2 0 d))) (parse-long (subs s2 (inc d))))
                           (form-list? e7) (= (form-count e7) 3) (f6-row-call? e7 "+" cx)
                           (form-list? (form-nth e7 1)) (= (form-count (form-nth e7 1)) 3)
                           (f6-row-call? (form-nth e7 1) "*" cx)
                           (f6-row-num? (form-nth (form-nth e7 1) 1) 10)
                           (f6-row-pl? (form-nth (form-nth e7 1) 2)
                                       (f6-direct-l4 (f6-direct-sym "subs") s2 0 d) cx)
                           (f6-row-pl? (form-nth e7 2)
                                       (f6-direct-l3 (f6-direct-sym "subs") s2
                                                     (f6-direct-l2 (f6-direct-sym "inc") d)) cx)
                           ;; out: (if neg (- v) v)
                           (form-list? out) (= (form-count out) 4) (= (f6-row-hn out) "if")
                           (f6-direct-is-sym? (form-nth out 1) (reader-symbol-name neg))
                           (form-list? (form-nth out 2)) (= (form-count (form-nth out 2)) 2)
                           (f6-row-call? (form-nth out 2) "-" cx)
                           (f6-direct-is-sym? (form-nth (form-nth out 2) 1) (reader-symbol-name v))
                           (f6-direct-is-sym? (form-nth out 3) (reader-symbol-name v)))))))))))

;; PARSE's def is (let [i (index-of L ";")] [(subs L 0 i) (PT (subs L (inc i)))]); answers PT, else nil
(defn f6-row-parse? [form cx]
  (let [parts (f6-row-defn-parts form)]
    (if (nil? parts)
      nil
      (let [ps (form-nth parts 0)
            body (form-nth parts 1)]
        (if (if (= (form-count ps) 1) (reader-symbol? (form-nth ps 0)) false)
          (let [l (form-nth ps 0)]
            (if (if (form-list? body) (= (form-count body) 3) false)
              (if (= (f6-row-hn body) "let")
                (let [bv (form-nth body 1)
                      res (form-nth body 2)]
                  (if (if (form-vector? bv) (= (form-count bv) 2) false)
                    (let [i (form-nth bv 0)
                          ix (form-nth bv 1)]
                      (if (reader-symbol? i)
                        (if (if (form-list? ix) (= (form-count ix) 3) false)
                          (if (= (f1-qname (form-nth ix 0) (form-nth cx 5)) "clojure.string/index-of")
                            (if (f6-direct-is-sym? (form-nth ix 1) (reader-symbol-name l))
                              (if (f6-row-str? (form-nth ix 2) ";")
                                (if (if (form-vector? res) (= (form-count res) 2) false)
                                  (if (f6-row-subs4? (form-nth res 0) l 0 i cx)
                                    (let [call (form-nth res 1)]
                                      (if (if (form-list? call) (= (form-count call) 2) false)
                                        (let [pt (form-nth call 0)]
                                          (if (reader-symbol? pt)
                                            (if (nil? (reader-symbol-ns pt))
                                              (if (f6-row-subs3? (form-nth call 1) l (f6-direct-l2 (f6-direct-sym "inc") i) cx)
                                                pt
                                                nil)
                                              nil)
                                            nil))
                                        nil))
                                    nil)
                                  nil)
                                nil)
                              nil)
                            nil)
                          nil)
                        nil))
                    nil))
                nil)
              nil))
          nil)))))

(defn f6-row-nth? [x s k cx]
  (if (if (form-list? x) (= (form-count x) 3) false)
    (if (f6-row-call? x "nth" cx)
      (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name s))
        (f6-row-num? (form-nth x 2) k)
        false)
      false)
    false))

;; ── RACE-NK FLAT U4b: THE RECORD ROW (race-nk/flat/lanes/U4-deftype-sisters.md §U4b) ──────────────────────────────
;; The ROW kernel keeps [min sum max count] per key in four slots. The fold's value is that slot vector, or a RECORD of
;; four fields whose positional factory call (->T a b c d) is the assoc's value: its declared fields, in declaration
;; order, are the tuple's four columns (the vector's slots 0-3). rt, the row type the plan carries: nil for the vector;
;; [qname fields ctor] for a record — qname "<ns>/T", fields its declared field names (a vector of strings), ctor "->T".
;; (->T …) is read as the record's only when ->T is the unit defn expand-deftype-leg writes for a defrecord of this
;; namespace (its --vs-record/T mark): (defn ->T [f0 f1 f2 f3] (T--vs-new f0 f1 f2 f3)).
(defn rd-row-type [x cx]
  (if (if (form-list? x) (= (form-count x) 5) false)
    (let [hn (f6-row-hn x)]
      (if (if (nil? hn) false (string-starts-with? hn "->"))
        (let [tn (substring-from hn 2)
              ns (form-nth cx 5)
              parts (if (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-record/" tn))
                      (f6-row-defn-parts (f6-direct-unit-def (form-nth x 0) cx))
                      nil)
              ps (if (nil? parts) nil (form-nth parts 0))
              body (if (nil? parts) nil (form-nth parts 1))]
          (if (if (nil? ps) false (if (= (form-count ps) 4) (if (form-list? body) (= (form-count body) 5) false) false))
            (if (= (f6-row-hn body) (str tn "--vs-new"))
              (let [fs (loop [i 0 a (reader-accum-new)]
                         (if (< i 4)
                           (let [p (form-nth ps i)]
                             (if (if (reader-symbol? p)
                                   (if (nil? (reader-symbol-ns p)) (f6-direct-is-sym? (form-nth body (+ i 1)) (reader-symbol-name p)) false)
                                   false)
                               (recur (+ i 1) (reader-accum-push a (reader-symbol-name p)))
                               nil))
                           a))]
                (if (nil? fs)
                  nil
                  (make-vector (accumulator-3 (str (vs.analyzer-scope/nsc-name ns) "/" tn) (make-vector fs) hn))))
              nil)
            nil))
        nil))
    nil))
;; is the form x the bare keyword :f
(defn rd-row-kw? [x f]
  (if (reader-keyword? x) (if (= (.-name x) f) (nil? (vs.reader/keyword-ns x)) false) false))
;; a read of slot k of the row s: (nth s k) of a vector row (rt nil); of a record row, its k-th declared field f read
;; as (:f s), (.-f s) or (get s :f)
(defn rd-row-get? [x s k rt cx]
  (if (nil? rt)
    (f6-row-nth? x s k cx)
    (if (form-list? x)
      (let [f (form-nth (form-nth rt 1) k)
            n (form-count x)]
        (cond
          (= n 2)
          (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name s))
            (let [h (form-nth x 0)]
              (if (rd-row-kw? h f)
                true
                (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (= (reader-symbol-name h) (str ".-" f)) false) false)))
            false)
          (= n 3)
          (if (f6-row-call? x "get" cx)
            (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name s)) (rd-row-kw? (form-nth x 2) f) false)
            false)
          :else false))
      false)))
;; is x the row value: the vector [a b c d] (rt nil), or the record's factory call (->T a b c d) · its slot i
(defn rd-row-val? [x rt]
  (if (nil? rt)
    (if (form-vector? x) (= (form-count x) 4) false)
    (if (if (form-list? x) (= (form-count x) 5) false) (= (f6-row-hn x) (form-nth rt 2)) false)))
(defn rd-row-slot [x rt i] (form-nth x (if (nil? rt) i (+ i 1))))

;; (OP t (nth s k)) for min/max; (inc (nth s 3)) when OP is "inc" (t is nil then) — the slot read rd-row-get?'s (U4b)
(defn f6-row-slot? [x op t s k rt cx]
  (if (= op "inc")
    (if (if (form-list? x) (= (form-count x) 2) false)
      (if (f6-row-call? x "inc" cx) (rd-row-get? (form-nth x 1) s k rt cx) false)
      false)
    (if (if (form-list? x) (= (form-count x) 3) false)
      (if (f6-row-call? x op cx)
        (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name t))
          (rd-row-get? (form-nth x 2) s k rt cx)
          false)
        false)
      false)))

;; (+ (nth s 1) t) — the sum slot, in the written order
(defn f6-row-sum? [x s t rt cx]
  (if (if (form-list? x) (= (form-count x) 3) false)
    (if (f6-row-call? x "+" cx)
      (if (rd-row-get? (form-nth x 1) s 1 rt cx)
        (f6-direct-is-sym? (form-nth x 2) (reader-symbol-name t))
        false)
      false)
    false))

;; (assoc! acc nm [slot0 slot1 slot2 slot3]) with the four slot forms — or (->T slot0 … slot3), the record row (U4b)
(defn f6-row-assoc? [x acc nm s t rt cx]
  (if (if (form-list? x) (= (form-count x) 4) false)
    (if (f6-row-call? x "assoc!" cx)
      (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name acc))
        (if (f6-direct-is-sym? (form-nth x 2) (reader-symbol-name nm))
          (let [vv (form-nth x 3)]
            (if (rd-row-val? vv rt)
              (if (f6-row-slot? (rd-row-slot vv rt 0) "min" t s 0 rt cx)
                (if (f6-row-sum? (rd-row-slot vv rt 1) s t rt cx)
                  (if (f6-row-slot? (rd-row-slot vv rt 2) "max" t s 2 rt cx)
                    (f6-row-slot? (rd-row-slot vv rt 3) "inc" nil s 3 rt cx)
                    false)
                  false)
                false)
              false))
          false)
        false)
      false)
    false))

;; (assoc! acc nm [t t t 1]) — or (->T t t t 1) (U4b)
(defn f6-row-seed? [x acc nm t rt cx]
  (if (if (form-list? x) (= (form-count x) 4) false)
    (if (f6-row-call? x "assoc!" cx)
      (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name acc))
        (if (f6-direct-is-sym? (form-nth x 2) (reader-symbol-name nm))
          (let [vv (form-nth x 3)]
            (if (rd-row-val? vv rt)
              (if (f6-direct-is-sym? (rd-row-slot vv rt 0) (reader-symbol-name t))
                (if (f6-direct-is-sym? (rd-row-slot vv rt 1) (reader-symbol-name t))
                  (if (f6-direct-is-sym? (rd-row-slot vv rt 2) (reader-symbol-name t))
                    (f6-row-num? (rd-row-slot vv rt 3) 1)
                    false)
                  false)
                false)
              false))
          false)
        false)
      false)
    false))
;; the row type STEP's seed writes: its miss branch (assoc! acc nm V), V read by rd-row-type (nil: no record — STEP is
;; then judged as the vector shape)
(defn rd-step-rt [form cx]
  (let [parts (f6-row-defn-parts form)
        body (if (nil? parts) nil (form-nth parts 1))
        miss (if (if (form-list? body) (= (form-count body) 4) false) (form-nth body 3) nil)]
    (if (if (form-list? miss) (= (form-count miss) 4) false) (rd-row-type (form-nth miss 3) cx) nil)))

;; are the symbols a b c three different names
(defn rd-distinct3? [a b c]
  (if (= (reader-symbol-name a) (reader-symbol-name b))
    false
    (if (= (reader-symbol-name a) (reader-symbol-name c))
      false
      (not (= (reader-symbol-name b) (reader-symbol-name c))))))

;; STEP's def accumulates [min sum max count] over slots 0 1 2 3, seed [t t t 1]:
;; (defn STEP [acc [nm t]] (if-let [s (get acc nm)] (assoc! acc nm [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2))
;; (inc (nth s 3))]) (assoc! acc nm [t t t 1])))
;; RACE-NK FLAT U4b: rt the row type (rd-step-rt): the assoc's and the seed's values are the record's factory calls
(defn f6-row-step? [form cx rt]
  (let [parts (f6-row-defn-parts form)]
    (if (nil? parts)
      false
      (let [ps (form-nth parts 0)
            body (form-nth parts 1)]
        (if (if (= (form-count ps) 2) (reader-symbol? (form-nth ps 0)) false)
          (let [acc (form-nth ps 0)
                dp (form-nth ps 1)]
            (if (if (form-vector? dp) (= (form-count dp) 2) false)
              (let [nm (form-nth dp 0)
                    t (form-nth dp 1)]
                (if (if (reader-symbol? nm) (if (reader-symbol? t) (rd-distinct3? acc nm t) false) false)
                  (if (if (form-list? body) (= (form-count body) 4) false)
                    (if (= (f6-row-hn body) "if-let")
                      (let [bv (form-nth body 1)
                            hit (form-nth body 2)
                            miss (form-nth body 3)]
                        (if (if (form-vector? bv) (= (form-count bv) 2) false)
                          (let [s (form-nth bv 0)
                                g (form-nth bv 1)]
                            (if (if (reader-symbol? s) (if (rd-distinct3? s acc nm) (not (= (reader-symbol-name s) (reader-symbol-name t))) false) false)
                              (if (if (form-list? g) (= (form-count g) 3) false)
                                (if (f6-row-call? g "get" cx)
                                  (if (f6-direct-is-sym? (form-nth g 1) (reader-symbol-name acc))
                                    (if (f6-direct-is-sym? (form-nth g 2) (reader-symbol-name nm))
                                      (if (f6-row-assoc? hit acc nm s t rt cx)
                                        (f6-row-seed? miss acc nm t rt cx)
                                        false)
                                      false)
                                    false)
                                  false)
                                false)
                              false))
                          false))
                      false)
                    false)
                  false))
              false))
          false)))))

;; CFN's def is (defn CFN [p] (persistent! (reduce STEP (transient {}) (map PARSE p)))); answers [step parse], else nil
;; PAIR13-ROWF1 (box 2026-11-16): f6-row-cfn? (the chunk fn's literal matcher) is deleted; rd-cfn-f1 reads the chunk fn by F1.
(declare rd-cfn-f1)

(defn f6-row-no-shift? [vars cx]
  (loop [i 0]
    (if (< i (form-count vars))
      (if (f6-direct-shift-after? (str (form-nth cx 2) (reader-symbol-name (form-nth vars i))))
        false
        (recur (+ i 1)))
      true)))

;; ── the merge shape: RF is the slot-wise merge of STEP's own aggregate ──
;; (OP (nth A I) (nth B I)), either operand order (min, max and + of two longs read the same either way)
;; (a record row's: its field reads, rd-row-get? — RACE-NK FLAT U4b)
(defn rd-nth-pair? [x op ab i rt cx]
  (if (if (form-list? x) (= (form-count x) 3) false)
    (if (f6-row-call? x op cx)
      (let [a (form-nth ab 0)
            b (form-nth ab 1)]
        (if (if (rd-row-get? (form-nth x 1) a i rt cx) (rd-row-get? (form-nth x 2) b i rt cx) false)
          true
          (if (rd-row-get? (form-nth x 1) b i rt cx) (rd-row-get? (form-nth x 2) a i rt cx) false)))
      false)
    false))

;; (assoc M K V): V the symbol v when vec? is false, else [(min …0) (+ …1) (max …2) (+ …3)] over the pair ab
(defn rd-merge-assoc? [x mk v ab rt cx]
  (if (if (form-list? x) (= (form-count x) 4) false)
    (if (f6-row-call? x "assoc" cx)
      (if (f6-direct-is-sym? (form-nth x 1) (reader-symbol-name (form-nth mk 0)))
        (if (f6-direct-is-sym? (form-nth x 2) (reader-symbol-name (form-nth mk 1)))
          (let [vv (form-nth x 3)]
            (if (nil? ab)
              (f6-direct-is-sym? vv (reader-symbol-name v))
              (if (rd-row-val? vv rt)
                (if (rd-nth-pair? (rd-row-slot vv rt 0) "min" ab 0 rt cx)
                  (if (rd-nth-pair? (rd-row-slot vv rt 1) "+" ab 1 rt cx)
                    (if (rd-nth-pair? (rd-row-slot vv rt 2) "max" ab 2 rt cx)
                      (rd-nth-pair? (rd-row-slot vv rt 3) "+" ab 3 rt cx)
                      false)
                    false)
                  false)
                false)))
          false)
        false)
      false)
    false))

;; (fn [m k s2] (if-let [s1 (get m k)] (assoc m k [min + max +]) (assoc m k s2)))
(defn rd-merge-fn? [f rt cx]
  (if (if (form-list? f) (= (form-count f) 3) false)
    (if (= (f6-row-hn f) "fn")
      (let [ps (form-nth f 1)
            body (form-nth f 2)]
        (if (if (form-vector? ps) (= (form-count ps) 3) false)
          (let [m (form-nth ps 0)
                k (form-nth ps 1)
                s2 (form-nth ps 2)]
            (if (if (reader-symbol? m) (if (reader-symbol? k) (if (reader-symbol? s2) (rd-distinct3? m k s2) false) false) false)
              (if (if (form-list? body) (= (form-count body) 4) false)
                (if (= (f6-row-hn body) "if-let")
                  (let [bv (form-nth body 1)]
                    (if (if (form-vector? bv) (= (form-count bv) 2) false)
                      (let [s1 (form-nth bv 0)
                            g (form-nth bv 1)]
                        (if (if (reader-symbol? s1)
                              (if (rd-distinct3? s1 m k) (not (= (reader-symbol-name s1) (reader-symbol-name s2))) false)
                              false)
                          (if (if (form-list? g) (= (form-count g) 3) false)
                            (if (f6-row-call? g "get" cx)
                              (if (f6-direct-is-sym? (form-nth g 1) (reader-symbol-name m))
                                (if (f6-direct-is-sym? (form-nth g 2) (reader-symbol-name k))
                                  (let [mk (make-vector (accumulator-2 m k))]
                                    (if (rd-merge-assoc? (form-nth body 2) mk s2 (make-vector (accumulator-2 s1 s2)) rt cx)
                                      (rd-merge-assoc? (form-nth body 3) mk s2 nil rt cx)
                                      false))
                                  false)
                                false)
                              false)
                            false)
                          false))
                      false))
                  false)
                false)
              false))
          false))
      false)
    false))

;; RF's def is (defn RF [m1 m2] (reduce-kv (fn [m k s2] …) m1 m2)) — rt STEP's row type (RACE-NK FLAT U4b)
(defn rd-merge? [form rt cx]
  (let [parts (f6-row-defn-parts form)]
    (if (nil? parts)
      false
      (let [ps (form-nth parts 0)
            body (form-nth parts 1)]
        (if (if (= (form-count ps) 2) (if (reader-symbol? (form-nth ps 0)) (reader-symbol? (form-nth ps 1)) false) false)
          (let [m1 (form-nth ps 0)
                m2 (form-nth ps 1)]
            (if (= (reader-symbol-name m1) (reader-symbol-name m2))
              false
              (if (if (form-list? body) (= (form-count body) 4) false)
                (if (f6-row-call? body "reduce-kv" cx)
                  (if (f6-direct-is-sym? (form-nth body 2) (reader-symbol-name m1))
                    (if (f6-direct-is-sym? (form-nth body 3) (reader-symbol-name m2))
                      (rd-merge-fn? (form-nth body 1) rt cx)
                      false)
                    false)
                  false)
                false)))
          false)))))

;; ── names ──
;; does the bare name nm mean clojure.core's (or the special form) in ns: no def of it here, not excluded from
;; clojure.core, not referred from another namespace, no user macro of the name
(defn rd-name-ok? [ns nm]
  (if (vs.analyzer-scope/nsc-defs-has? ns nm)
    false
    (if (vs.analyzer-scope/nsc-excluded? ns nm)
      false
      (if (nil? (vs.analyzer-scope/nsc-resolve-refer ns nm))
        (nil? (mx-macro-for-head (f6-direct-sym nm) ns))
        false))))

(defn rd-ok4? [ns a b c d]
  (if (rd-name-ok? ns a) (if (rd-name-ok? ns b) (if (rd-name-ok? ns c) (rd-name-ok? ns d) false) false) false))

;; the binders rd-reads? scopes by are the language's own here
(defn rd-binders-ok? [ns]
  (if (rd-ok4? ns "fn" "defn" "defn-" "let") (rd-name-ok? ns "loop") false))

;; every bare name the emitted site and the helper defns spell means clojure.core's here, and mmap / wasi are no alias
(defn rd-core-ok? [ns]
  (if (rd-binders-ok? ns)
    (if (rd-ok4? ns "cond" "atom" "deref" "swap!")
      (if (rd-ok4? ns "compare-and-set!" "conj" "count" "nth")
        (if (rd-ok4? ns "quot" "min" "max" "dec")
          (if (rd-ok4? ns "inc" "+" "-" "*")
            (if (rd-ok4? ns "<" ">" "=" ">=")
              (if (rd-ok4? ns "number?" "nil?" "integer?" "long")
                (if (rd-ok4? ns "bit-and" "bit-or" "bit-xor" "bit-shift-left")
                  (if (rd-ok4? ns "bit-shift-right" "unsigned-bit-shift-right" "unchecked-add" "unchecked-subtract")
                    (if (rd-ok4? ns "unchecked-multiply" "unchecked-inc" "transient" "persistent!")
                      (if (rd-ok4? ns "assoc!" "identical?" "alter-var-root" "try")
                        (if (rd-ok4? ns "subs" "parse-long" "if-let" "var")
                          (if (nil? (vs.analyzer-scope/nsc-resolve-alias ns "mmap"))
                            (nil? (vs.analyzer-scope/nsc-resolve-alias ns "wasi"))
                            false)
                          false)
                        false)
                      false)
                    false)
                  false)
                false)
              false)
            false)
          false)
        false)
      false)
    false))

;; the helper names are free in ns
(defn rd-names-free? [ns]
  (if (rd-ok4? ns "__row-pool" "__row-zero" "__row-window" "__row-take")
    (if (rd-ok4? ns "__row-give" "__row-scan" "__row-align" "__row-tail")
      (if (rd-ok4? ns "__row-last-nl" "__row-unit" "__row-merge" "__row-map")
        (if (rd-ok4? ns "__row-try" "__row-run" "n__f6" "s__f6")
          (if (rd-ok4? ns "__row-dbop" "__row-cget" "__row-mapc" "__row-flat")
            (rd-ok4? ns "__row-tk" "__row-mk" "__row-pool" "__row-map")   ;; RACE-NK FLAT U4b: the prelude's two (rd-row-prelude)
            false)
          false)
        false)
      false)
    false))

;; ── reads ──
;; is nm a name whose lookup is made from data at run time (the forms that hold one force every deferred var)
(defn rd-dyn-name? [nm]
  (or (= nm "eval") (= nm "resolve") (= nm "ns-resolve") (= nm "requiring-resolve") (= nm "find-var")
      (= nm "intern") (= nm "ns-interns") (= nm "ns-map") (= nm "ns-publics") (= nm "ns-refers")
      (= nm "load-string") (= nm "load-file") (= nm "load-reader") (= nm "load")))

(defn rd-dyn? [x]
  (cond
    (reader-symbol? x) (rd-dyn-name? (reader-symbol-name x))
    (or (form-list? x) (form-vector? x) (form-map? x) (form-set? x))
    (let [n (form-count x)]
      (loop [i 0]
        (if (< i n) (if (rd-dyn? (form-nth x i)) true (recur (+ i 1))) false)))
    :else false))

;; the occurrences in x of a symbol whose name part is nm — bound or free, quoted or not, any namespace part
(defn rd-count [x nm]
  (cond
    (reader-symbol? x) (if (= (reader-symbol-name x) nm) 1 0)
    (or (form-list? x) (form-vector? x) (form-map? x) (form-set? x))
    (let [n (form-count x)]
      (loop [i 0 c 0]
        (if (< i n) (recur (+ i 1) (+ c (rd-count (form-nth x i) nm))) c)))
    :else 0))

(defn rd-reads-kids? [x nm sh from]
  (let [n (form-count x)]
    (loop [i from]
      (if (< i n) (if (rd-reads? (form-nth x i) nm sh) true (recur (+ i 1))) false))))

;; does the binding pattern p bind nm: 1 it does (the bare name as an element, at any vector depth) · 0 it does not ·
;; 2 undecided (the name stands in a map pattern, a default, a qualified spelling): read as a read
(defn rd-binds [p nm]
  (cond
    (reader-symbol? p)
    (if (= (reader-symbol-name p) nm) (if (nil? (reader-symbol-ns p)) 1 2) 0)
    (form-vector? p)
    (let [n (form-count p)]
      (loop [i 0 r 0]
        (if (< i n)
          (let [b (rd-binds (form-nth p i) nm)]
            (if (= b 2) 2 (recur (+ i 1) (if (= b 1) 1 r))))
          r)))
    :else (if (< 0 (rd-count p nm)) 2 0)))

;; one arity of a fn: its params at index i of x, its body after them
(defn rd-reads-arity? [x nm sh i]
  (let [b (rd-binds (form-nth x i) nm)]
    (if (= b 2)
      true
      (rd-reads-kids? x nm (if (= b 1) true sh) (+ i 1)))))

;; (fn name? [params] body…) · (fn name? ([params] body…)…) · the same under defn / defn- with its docstring and maps
(defn rd-reads-fn? [x nm sh]
  (let [n (form-count x)]
    (loop [i 1]
      (if (< i n)
        (let [e (form-nth x i)]
          (cond
            (reader-symbol? e) (if (= (reader-symbol-name e) nm) true (recur (+ i 1)))
            (form-vector? e) (rd-reads-arity? x nm sh i)
            (form-list? e)
            (loop [j i]
              (if (< j n)
                (let [a (form-nth x j)]
                  (if (if (form-list? a) (if (< 0 (form-count a)) (form-vector? (form-nth a 0)) false) false)
                    (if (rd-reads-arity? a nm sh 0) true (recur (+ j 1)))
                    (if (rd-reads? a nm sh) true (recur (+ j 1)))))
                false))
            :else (if (rd-reads? e nm sh) true (recur (+ i 1)))))
        false))))

;; (let [p1 e1 p2 e2 …] body…), loop the same: each init read before its pattern binds
(defn rd-reads-let? [x nm sh]
  (if (if (< 1 (form-count x)) (form-vector? (form-nth x 1)) false)
    (let [bv (form-nth x 1)
          nb (form-count bv)]
      (loop [j 0 s sh]
        (if (< (+ j 1) nb)
          (if (rd-reads? (form-nth bv (+ j 1)) nm s)
            true
            (let [b (rd-binds (form-nth bv j) nm)]
              (if (= b 2) true (recur (+ j 2) (if (= b 1) true s)))))
          (if (< j nb)
            true
            (rd-reads-kids? x nm s 2)))))
    (rd-reads-kids? x nm sh 0)))

;; may x read the var named nm: a namespace-qualified symbol of that name anywhere, or a bare one that no enclosing
;; fn / let / loop of x binds (sh: the name is bound here). Every other binder is read as none: its occurrences count.
(defn rd-reads? [x nm sh]
  (cond
    (reader-symbol? x)
    (if (= (reader-symbol-name x) nm) (if (nil? (reader-symbol-ns x)) (not sh) true) false)
    (form-list? x)
    (let [hn (f6-row-hn x)]
      (cond
        (= (form-count x) 0) false
        (nil? hn) (rd-reads-kids? x nm sh 0)
        ;; QUOTED DATA IS NO READ (pair 9, re-derived from the race lane's last log): defn's expansion carries its
        ;; param list as quoted data (:arglists (quote ([lines]))), and its symbols read as a read of the var `lines`
        (= hn "quote") false
        (or (= hn "fn") (= hn "fn*") (= hn "defn") (= hn "defn-")) (rd-reads-fn? x nm sh)
        (or (= hn "let") (= hn "let*") (= hn "loop") (= hn "loop*")) (rd-reads-let? x nm sh)
        :else (rd-reads-kids? x nm sh 0)))
    (or (form-vector? x) (form-map? x) (form-set? x)) (rd-reads-kids? x nm sh 0)
    :else false))

;; may any earlier root form of this compile read nm, or look a name up from data
(defn rd-earlier-reads? [nm]
  (let [fs (deref rd-forms)
        n (count fs)]
    (loop [i 0]
      (if (< i n)
        (let [f (nth fs i)]
          (if (rd-reads? f nm false)
            true
            (if (rd-dyn? f) true (recur (+ i 1)))))
        false))))

;; ── the record ──
(defn rd-vars-vec []
  (let [v (deref rd-vars)]
    (if (nil? v) (make-vector (reader-accum-new)) v)))

;; [name kind ns-name] joins the record (an entry of the same name and namespace is replaced)
;; RACE-NK FLAT U4b: rd-record-e! takes the entry whole — a flat def's is [name "flat" ns-name rt], rt its row type
(declare rd-record-e!)
(defn rd-record! [nm kind nsn] (rd-record-e! nm nsn (make-vector (accumulator-3 nm kind nsn))))
(defn rd-record-e! [nm nsn entry]
  (let [old (rd-vars-vec)
        n (form-count old)]
    (reset! rd-vars
            (make-vector
              (reader-accum-push
                (loop [i 0 a (reader-accum-new)]
                  (if (< i n)
                    (let [e (form-nth old i)]
                      (recur (+ i 1)
                             (if (if (= (form-nth e 0) nm) (= (form-nth e 2) nsn) false) a (reader-accum-push a e))))
                    a))
                entry)))
    nil))

;; (alter-var-root (var NS/NM) (fn [x] <the string a deferred text stands for · the lines a file-range stands for · x>))
(defn rd-force-form [nm nsn]
  (let [x (f6-direct-sym "x__row")
        if-sym (f6-direct-sym "if")]
    (f6-direct-l3 (f6-direct-sym "alter-var-root")
                  (f6-direct-l2 (f6-direct-sym "var") (vs.reader-host/sym nm nsn))
                  (f6-direct-l3 (f6-direct-sym "fn")
                                (make-vector (accumulator-1 x))
                                (f6-direct-l4 if-sym
                                              (f6-direct-l2 (f6-direct-core "deferred-text?") x)
                                              (f6-direct-l2 (f6-direct-core "materialise-text!") x)
                                              (f6-direct-l4 if-sym
                                                            (f6-direct-l2 (f6-direct-core "file-range?") x)
                                                            (f6-direct-l2 (f6-direct-core "fr-materialise-lines") x)
                                                            (f6-direct-l4 if-sym
                                                                          (f6-direct-l2 (f6-direct-core "flat-map?") x)
                                                                          (f6-direct-l2 (f6-direct-core "flat-map->map") x)
                                                                          x)))))))

;; ── the three shapes ──
;; (def NAME INIT): three elements, def itself, NAME a bare symbol carrying no :dynamic / :redef
(defn rd-def-head? [form]
  (if (if (form-list? form) (= (form-count form) 3) false)
    (let [h (form-nth form 0)
          t (form-nth form 1)]
      (if (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (= (reader-symbol-name h) "def") false) false)
        (if (if (reader-symbol? t) (nil? (reader-symbol-ns t)) false)
          (not (f1-meta-rebind? (reader-symbol-meta-form t)))
          false)
        false))
    false))

;; (def T (slurp X)), slurp the one java-io-call? lowers (clojure.core's: no local, no def, no refer of the name)
(defn rd-text-def? [form scope ns]
  (if (rd-def-head? form)
    (let [init (form-nth form 2)]
      (if (if (form-list? init) (= (form-count init) 2) false)
        (let [sh (form-nth init 0)]
          (if (if (reader-symbol? sh) (if (nil? (reader-symbol-ns sh)) (= (reader-symbol-name sh) "slurp") false) false)
            (if (java-lowering? ns)
              (if (nil? (scope-local scope "slurp"))
                (if (nil? (vs.analyzer-scope/nsc-resolve ns "slurp"))
                  (not (vs.analyzer-scope/nsc-defs-has? ns "slurp"))
                  false)
                false)
              false)
            false))
        false))
    false))

;; the head of a lowered slurp's string branch (java-io-form): core's deferred arm — a regular file answers its
;; deferred text, anything else falls through inside prog--slurp--1 to the eager read with its errors — for the ONE
;; slurp of the text def the hook armed; the written slurp (the kernel's eager read) for every other
(defn rd-slurp-head [head]
  (if (deref rd-slurp-arm)
    (do (reset! rd-slurp-arm false)
        (vs.reader-host/sym "prog--slurp--1" "vs.core"))
    head))

;; the text def deferred — recorded, its slurp's lowering armed, the form itself as written (the def-elision record
;; reads its init) — or nil: an earlier form may read the name, the name is already this namespace's, or a binder
;; head is not the language's here
(defn rd-text-rewrite [form ns]
  (let [tnm (reader-symbol-name (form-nth form 1))]
    (if (if (vs.analyzer-scope/nsc-defs-has? ns tnm)
          true
          (if (rd-binders-ok? ns) (rd-earlier-reads? tnm) true))
      (do (rd-trace! (str "text def " tnm ": read eagerly (an earlier form may read the name, or the name is taken)")) nil)
      (do (rd-record! tnm "text" (vs.analyzer-scope/nsc-name ns))
          (reset! rd-slurp-arm true)
          (rd-trace! (str "text def " tnm ": deferred"))
          form))))

(defn rd-cx [ns]
  (let [d (deref agg-defs)]
    (make-vector (accumulator-6 (make-vector (reader-accum-new))
                                (if (nil? d) (make-vector (reader-accum-new)) d)
                                (str (vs.analyzer-scope/nsc-name ns) "/")
                                (make-vector (reader-accum-new))
                                (make-vector (reader-accum-new))
                                ns))))

;; is form (def L (clojure.string/split-lines T)), T the bare symbol named tnm and named nowhere else in the form, L
;; another name no earlier form may read
(defn rd-lines-def? [form ns tnm]
  (if (rd-def-head? form)
    (let [t (f6-direct-split-lines-arg (form-nth form 2) (rd-cx ns))]
      (if (nil? t)
        false
        (if (f6-direct-is-sym? t tnm)
          (if (= (rd-count form tnm) 1)
            (let [lnm (reader-symbol-name (form-nth form 1))]
              (if (= lnm tnm)
                false
                (if (vs.analyzer-scope/nsc-defs-has? ns lnm)
                  false
                  (not (rd-earlier-reads? lnm)))))
            false)
          false)))
    false))

;; the plan's second half: the five defs and their shapes; [site rf cfn step parse tenths], else nil
;; RACE-NK FLAT U4b: the C-9 vars of a plan — the record's factory (->T) joins them for a record row, so the fast path
;; is taken only while ->T holds the fn the site was planned over (rd-idents), and a meaning shift after it refuses
(defn rd-row-vars [acc rt]
  (make-vector (if (nil? rt) acc (reader-accum-push acc (f6-direct-sym (form-nth rt 2))))))
(defn rd-row-trace! [rt]
  (if (nil? rt)
    nil
    (rd-trace! (str "U4b: the fold's value is the record " (form-nth rt 0) " (" (form-count (form-nth rt 1))
                    " fields, the tuple's columns in declaration order; factory " (form-nth rt 2) ")"))))
;; the chunk plan: [site rf cfn step parse tenths rt] (rt the row type, RACE-NK FLAT U4b)
(defn rd-site-plan2 [cx site rf cfn]
  (let [rfd (f6-direct-unit-def rf cx)
        cfd (f6-direct-unit-def cfn cx)]
    (if (if (nil? rfd) true (nil? cfd))
      (do (rd-trace! "site: the reducing fn or the chunk fn is no plain def of this unit") nil)
      (let [sp (rd-cfn-f1 cfd cx)]
        (if (nil? sp)
          nil
          (let [step (form-nth sp 0)
                parse (form-nth sp 1)
                sd (f6-direct-unit-def step cx)
                pd (f6-direct-unit-def parse cx)
                rt (rd-step-rt sd cx)]   ;; RACE-NK FLAT U4b: the fold's row type (nil: the slot vector)
            (if (if (nil? sd) true (nil? pd))
              (do (rd-trace! "site: STEP or PARSE is no plain def of this unit") nil)
              (let [tenths (f6-row-parse? pd cx)]
                (if (nil? tenths)
                  (do (rd-trace! "site: PARSE's shape is refused") nil)
                  (let [td (f6-direct-unit-def tenths cx)]
                    (cond
                      (nil? td) (do (rd-trace! "site: TENTHS is no plain def of this unit") nil)
                      (not (f6-row-tenths? td cx)) (do (rd-trace! "site: TENTHS's shape is refused") nil)
                      (not (f6-row-step? sd cx rt)) (do (rd-trace! "site: STEP's shape is refused") nil)
                      (not (rd-merge? rfd rt cx)) (do (rd-trace! "site: the reducing fn is not STEP's slot-wise merge") nil)
                      (not (rd-names-free? (form-nth cx 5))) (do (rd-trace! "site: a helper name is taken") nil)
                      (not (rd-core-ok? (form-nth cx 5))) (do (rd-trace! "site: a core name the emission spells is shadowed") nil)
                      (not (f6-row-no-shift? (rd-row-vars (accumulator-5 rf cfn step parse tenths) rt) cx))
                      (do (rd-trace! "site: a meaning shift follows one of the five defs (or the record's factory)") nil)
                      :else (do (rd-row-trace! rt)
                                (make-vector (accumulator-7 site rf cfn step parse tenths rt))))))))))))))

;; the row site plan of a root form over the deferred lines var named lnm, else nil
;; PAIR13-ROWF1 (box 2026-11-16): THE F1 CONSUMER. x as F1 judges it — a (reduce RF I (pmap CFN C)) read as (reduce RF I (map CFN C)):
;; pmap of a fn is map of it by meaning (F1's step kinds name map, not pmap; ROW and arm A run the chunks on threads)
(defn rd-f1-norm [x cx]
  (if (if (form-list? x) (= (form-count x) 4) false)
    (if (f6-direct-head? x "reduce" cx)
      (let [c (form-nth x 3)]
        (if (if (form-list? c) (= (form-count c) 3) false)
          (if (f6-direct-head? c "pmap" cx)
            (f6-direct-l4 (form-nth x 0) (form-nth x 1) (form-nth x 2)
                          (f6-direct-l3 (vs.reader-host/sym "map" "clojure.core") (form-nth c 1) (form-nth c 2)))
            x)
          x))
      x)
    x))
;; F1's site of x: [mode F INIT kinds fns X] (f1-site), else nil
(defn rd-f1-site [x cx]
  (let [y (rd-f1-norm x cx)]
    (if (if (form-list? y) (> (form-count y) 3) false)
      (f1-site y (form-nth cx 0) (form-nth cx 5))
      nil)))
;; is X (partition-all N SRC) of clojure.core's
(defn rd-pa? [x cx]
  (if (if (form-list? x) (= (form-count x) 3) false) (f6-direct-head? x "partition-all" cx) false))
;; is i (transient {})
(defn rd-tinit? [i cx]
  (if (if (form-list? i) (= (form-count i) 2) false)
    (if (f6-direct-head? i "transient" cx) (if (form-map? (form-nth i 1)) (= (form-count (form-nth i 1)) 0) false) false)
    false))
;; the per-row plan: ["row" init step parse tenths src empty-map], else nil (each refusal traced)
;; (RACE-NK FLAT U4b: the plan's eighth element is STEP's row type, rd-step-rt)
(defn rd-site-plan-row [cx init step parse src m0]
  (let [sd (f6-direct-unit-def step cx)
        pd (f6-direct-unit-def parse cx)
        rt (rd-step-rt sd cx)]
    (if (if (nil? sd) true (nil? pd))
      (do (rd-trace! "ROW-OFF site: STEP or PARSE is no plain def of this unit") nil)
      (let [tenths (f6-row-parse? pd cx)
            td (if (nil? tenths) nil (f6-direct-unit-def tenths cx))]
        (cond
          (nil? tenths) (do (rd-trace! "ROW-OFF site: PARSE's shape is refused") nil)
          (nil? td) (do (rd-trace! "ROW-OFF site: TENTHS is no plain def of this unit") nil)
          (not (f6-row-tenths? td cx)) (do (rd-trace! "ROW-OFF site: TENTHS's shape is refused") nil)
          (not (f6-row-step? sd cx rt)) (do (rd-trace! "ROW-OFF site: STEP's shape is refused") nil)
          (not (rd-names-free? (form-nth cx 5))) (do (rd-trace! "ROW-OFF site: a helper name is taken") nil)
          (not (rd-core-ok? (form-nth cx 5))) (do (rd-trace! "ROW-OFF site: a core name the emission spells is shadowed") nil)
          (not (f6-row-no-shift? (rd-row-vars (accumulator-3 step parse tenths) rt) cx))
          (do (rd-trace! "ROW-OFF site: a meaning shift follows one of the three defs (or the record's factory)") nil)
          :else (do (rd-row-trace! rt)
                    (make-vector (reader-accum-push (accumulator-7 "row" init step parse tenths src m0) rt))))))))
;; F1's per-row fold st over the lines named srcname (wrapped: closed by a persistent! around it) as [STEP PARSE
;; empty-map], else nil with the reason traced. ROW's kernel is ONE per-row step over the file's lines: one map step
;; of a named PARSE, STEP a named [acc row] fn on a (transient {}), the transient closed by persistent!
(defn rd-row-of [cx st wrapped srcname]
  (let [mode (form-nth st 0) rf (form-nth st 1) i0 (form-nth st 2) kinds (form-nth st 3) fns (form-nth st 4) src (form-nth st 5)]
    (cond
      (not (= (form-count kinds) 1))
      (do (rd-trace! (str "ROW-OFF site: F1's per-row site has " (form-count kinds) " steps; the ROW kernel runs one map step")) nil)
      (not (= (form-nth kinds 0) "map")) (do (rd-trace! (str "ROW-OFF site: F1's per-row step is " (form-nth kinds 0) "; the ROW kernel runs map")) nil)
      (not (f6-direct-is-sym? src srcname)) (do (rd-trace! "ROW-OFF site: F1's per-row source is not the lines") nil)
      (not (rd-tinit? i0 cx)) (do (rd-trace! "ROW-OFF site: a per-row fold whose init is not (transient {})") nil)
      (not (reader-symbol? (form-nth fns 0))) (do (rd-trace! "ROW-OFF site: the per-row map fn is not a name") nil)
      (= mode "reduce")
      (cond
        (not wrapped) (do (rd-trace! "ROW-OFF site: a per-row transient fold not closed by persistent!") nil)
        (not (reader-symbol? rf)) (do (rd-trace! "ROW-OFF site: the per-row reducing fn is not a name") nil)
        :else (make-vector (accumulator-3 rf (form-nth fns 0) (form-nth i0 1))))
      :else
      ;; transduce completes with (RF acc): STEP's one arity [acc row] needs (completing STEP), and the result a
      ;; persistent! — written outside, or as completing's finisher
      (let [cmp (if (if (form-list? rf) (> (form-count rf) 1) false) (f6-direct-head? rf "completing" cx) false)
            fin (if (if cmp (= (form-count rf) 3) false) (form-nth rf 2) nil)
            fin-ok (if (nil? fin) false (if (reader-symbol? fin) (if (= (reader-symbol-name fin) "persistent!") (f1-core-head? fin "persistent!" (form-nth cx 0) (form-nth cx 5)) false) false))]
        (cond
          (not cmp) (do (rd-trace! "ROW-OFF site: transduce's RF is not (completing STEP …): STEP would be called at arity 1") nil)
          (not (reader-symbol? (form-nth rf 1))) (do (rd-trace! "ROW-OFF site: completing's fn is not a name") nil)
          (if wrapped (= (form-count rf) 2) fin-ok) (make-vector (accumulator-3 (form-nth rf 1) (form-nth fns 0) (form-nth i0 1)))
          :else (do (rd-trace! "ROW-OFF site: the per-row transduce does not end in persistent!") nil))))))
;; the chunk fn's [STEP PARSE] by F1: CFN a unit defn [p] whose body is (persistent! X), X F1's per-row fold over p
(defn rd-cfn-f1 [cfd cx]
  (let [parts (f6-row-defn-parts cfd)
        ps (if (nil? parts) nil (form-nth parts 0))
        body (if (nil? parts) nil (form-nth parts 1))]
    (if (if (nil? ps) false (if (= (form-count ps) 1) (reader-symbol? (form-nth ps 0)) false))
      (if (if (form-list? body) (if (= (form-count body) 2) (f6-direct-head? body "persistent!" cx) false) false)
        (let [x (form-nth body 1)
              st (if (if (form-list? x) (> (form-count x) 3) false)
                   (f1-site x (vs.macros/add-binding-locals ps (form-nth cx 0)) (form-nth cx 5))
                   nil)]
          (if (nil? st)
            (do (rd-trace! "ROW-OFF site: F1 finds no reducible site in the chunk fn's body (VS_RUNG=why names F1's gate)") nil)
            (let [r (rd-row-of cx st true (reader-symbol-name (form-nth ps 0)))]
              (if (nil? r) nil (make-vector (accumulator-2 (form-nth r 0) (form-nth r 1)))))))
        (do (rd-trace! "ROW-OFF site: the chunk fn's body is not (persistent! <fold>)") nil))
      (do (rd-trace! "ROW-OFF site: the chunk fn is not a one-param defn") nil))))
;; F1's site st of the def's init (x, under a persistent! when wrapped) read as a ROW plan, else nil
(defn rd-site-plan-f1 [cx init wrapped x st lnm]
  (let [mode (form-nth st 0) rf (form-nth st 1) i0 (form-nth st 2) kinds (form-nth st 3) fns (form-nth st 4) src (form-nth st 5)]
    (cond
      (rd-pa? src cx)
      (cond
        (not (= (form-count kinds) 1)) (do (rd-trace! (str "ROW-OFF site: F1's chunked site has " (form-count kinds) " steps; ROW lowers one map step")) nil)
        (not (= (form-nth kinds 0) "map")) (do (rd-trace! (str "ROW-OFF site: F1's chunked step is " (form-nth kinds 0) "; ROW lowers map")) nil)
        (not (f6-direct-is-sym? (form-nth src 2) lnm)) (do (rd-trace! "ROW-OFF site: the partitioned source is not the lines var") nil)
        wrapped (do (rd-trace! "ROW-OFF site: a chunked fold under persistent!") nil)
        (not (= mode "reduce")) (do (rd-trace! "ROW-OFF site: a chunked transduce") nil)
        (not (if (form-map? i0) (= (form-count i0) 0) false)) (do (rd-trace! "ROW-OFF site: the chunked fold's init is not {}") nil)
        (not (f6-direct-simple? (form-nth src 1))) (do (rd-trace! "ROW-OFF site: the chunk size is no simple form") nil)
        :else (rd-site-plan2 cx (f6-direct-l4 (vs.reader-host/sym "reduce" "clojure.core") rf i0 (f6-direct-l3 (vs.reader-host/sym "map" "clojure.core") (form-nth fns 0) src)) rf (form-nth fns 0)))
      (f6-direct-is-sym? src lnm)
      (let [r (rd-row-of cx st wrapped lnm)]
        (if (nil? r) nil (rd-site-plan-row cx init (form-nth r 0) (form-nth r 1) src (form-nth r 2))))
      :else (do (rd-trace! "ROW-OFF site: F1's source is neither the lines var nor (partition-all N lines)") nil))))

(defn rd-site-plan [form ns lnm]
  (if (rd-def-head? form)
    (if (vs.macros/f6-on?)
      (let [cx (rd-cx ns)
            init (f6-direct-def-init form)
            wrapped (if (if (form-list? init) (= (form-count init) 2) false) (f6-direct-head? init "persistent!" cx) false)
            x (if wrapped (form-nth init 1) init)
            st (rd-f1-site x cx)]
        (cond
          (nil? st) (do (rd-trace! (str "ROW-OFF " lnm ": F1 finds no reducible site in the def's init (VS_RUNG=why names F1's gate)")) nil)
          (= (reader-symbol-name (form-nth form 1)) lnm) nil
          (not (= (rd-count form lnm) 1)) (do (rd-trace! "ROW-OFF site: the lines var is named more than once") nil)
          :else (rd-site-plan-f1 cx init wrapped x st lnm)))
      (do (rd-trace! "site: VS_F6=0, the site stays as written") nil))
    nil))

(defn rd-idents [vars]
  (loop [i (- (form-count vars) 1) acc nil]
    (if (< i 0)
      acc
      (let [t (f6-direct-ident (form-nth vars i))]
        (recur (- i 1) (if (nil? acc) t (f6-direct-l4 (f6-direct-sym "if") t acc false)))))))

;; the helper defns, read from their text by the compiler's own reader
;; RACE-NK FLAT U4b: after two defs of the site's row type rt (rd-row-type) — __row-tk, the record's type key "<ns>/T"
;; (nil for the slot vector), which __row-flat writes into the chunk's type table (eve FORMAT-V1 §6) and core reads the
;; rows by; and __row-mk, the row's builder from its four slots, which __row-map's HAMT path calls: the record's
;; positional factory ->T, or a fn making the slot vector
(defn rd-row-prelude [rt]
  (if (nil? rt)
    "(def __row-tk nil) (def __row-mk (fn [a b c d] [a b c d])) "
    (str "(def __row-tk \"" (form-nth rt 0) "\") (def __row-mk " (form-nth rt 2) ") ")))
(defn rd-helper-forms [rt]
  (vs.reader/read-string-all (str (rd-row-prelude rt) (rd-helper-text)) nil))

;; RACE-NK-R3 (box 2026-11-16): the helpers are bound as LOCALS of the site's def, not interned as vars — a def interns
;; through the namespace db (MEASURED, R2 v500k 4w: 16 helper defs inside the fold window, min fold 18 ms; bound by one
;; let, 12 ms). The helper text is in dependency order and no helper calls itself by name (each loops by recur), so
;; one sequential let binds them all. __row-pool stays a var: the window pool a re-evaluated site reuses.
(defn rd-helper-kept? [h] (= (reader-symbol-name (form-nth h 1)) "__row-pool"))
(defn rd-helper-let [hs body]
  (let [n (form-count hs)
        bs (loop [i 0 a (reader-accum-new)]
             (if (< i n)
               (let [h (form-nth hs i)]
                 (if (rd-helper-kept? h)
                   (recur (+ i 1) a)
                   (let [v (if (= (reader-symbol-name (form-nth h 0)) "defn")
                             (make-list (loop [j 2 b (reader-accum-push (reader-accum-new) (f6-direct-sym "fn"))]
                                          (if (< j (form-count h)) (recur (+ j 1) (reader-accum-push b (form-nth h j))) b)))
                             (form-nth h 2))]
                     (recur (+ i 1) (reader-accum-push (reader-accum-push a (form-nth h 1)) v)))))
               a))]
    (f6-direct-l3 (f6-direct-sym "let") (make-vector bs) body)))

;; the rewritten root form for a planned site: (do <capture defs> (def __row-pool ..) (def S (let [<the helpers as
;; locals, RACE-NK-R3>] <the guarded fast path>)))
;; PAIR13-ROWF1 (box 2026-11-16): the per-row plan's form: (do <3 capture defs> <helper defns> (def S (let [s L fb (fn [] <force L>
;; <the init as written>)] (if (file-range? s) (if <idents> (let [m (__row-run s {})] (if (nil? m) (fb) m)) (fb)) (fb)))))
(declare rd-site-form-chunk)
(defn rd-site-form-row [form plan ns lnm]
  (let [rt (form-nth plan 7)   ;; RACE-NK FLAT U4b: the row type; its factory joins the C-9 vars (rd-row-vars)
        vars (rd-row-vars (accumulator-3 (form-nth plan 2) (form-nth plan 3) (form-nth plan 4)) rt)
        s (f6-direct-sym "s__f6")
        fb (f6-direct-sym "fb__row")
        m (f6-direct-sym "m__row")
        if-sym (f6-direct-sym "if")
        let-sym (f6-direct-sym "let")
        fbcall (make-list (accumulator-1 fb))
        body (f6-direct-l4 if-sym
                           (f6-direct-l2 (f6-direct-core "file-range?") s)
                           (f6-direct-l4 if-sym
                                         (rd-idents vars)
                                         (f6-direct-l3 let-sym
                                                       (make-vector (accumulator-2 m (f6-direct-l3 (f6-direct-sym "__row-run") s (form-nth plan 6))))
                                                       (f6-direct-l4 if-sym (f6-direct-l2 (f6-direct-sym "nil?") m) fbcall m))
                                         fbcall)
                           fbcall)
        fbfn (f6-direct-l4 (f6-direct-sym "fn") (make-vector (reader-accum-new)) (rd-force-form lnm (vs.analyzer-scope/nsc-name ns)) (form-nth plan 1))
        newinit (f6-direct-l3 let-sym (make-vector (accumulator-4 s (form-nth plan 5) fb fbfn)) body)
        hs (rd-helper-forms rt)
        nh (form-count hs)
        caps (loop [i 0 a (reader-accum-push (reader-accum-new) (f6-direct-sym "do"))]
               (if (< i (form-count vars)) (recur (+ i 1) (reader-accum-push a (vs.macros/f6-cap-defn (form-nth vars i)))) a))
        all (loop [i 0 a caps] (if (< i nh) (recur (+ i 1) (if (rd-helper-kept? (form-nth hs i)) (reader-accum-push a (form-nth hs i)) a)) a))]
    (rd-trace! (str "site: " (reader-symbol-name (form-nth form 1)) " takes the streamed row fold over " lnm " (per-row, " nh " helper forms, bound as locals)"))
    (make-list (reader-accum-push all (make-list (accumulator-3 (form-nth form 0) (form-nth form 1) (rd-helper-let hs newinit)))))))

;; the per-row plan has eight elements, the chunk plan seven (each ends in its row type since RACE-NK FLAT U4b)
(defn rd-site-form [form plan ns lnm]
  (if (= (form-count plan) 8) (rd-site-form-row form plan ns lnm) (rd-site-form-chunk form plan ns lnm)))

(defn rd-site-form-chunk [form plan ns lnm]
  (let [site (form-nth plan 0)
        rt (form-nth plan 6)   ;; RACE-NK FLAT U4b: the row type; its factory joins the C-9 vars (rd-row-vars)
        vars (rd-row-vars (accumulator-5 (form-nth plan 1) (form-nth plan 2) (form-nth plan 3) (form-nth plan 4) (form-nth plan 5)) rt)
        input (form-nth (form-nth site 3) 2)
        n (f6-direct-sym "n__f6")
        s (f6-direct-sym "s__f6")
        fb (f6-direct-sym "fb__row")
        m (f6-direct-sym "m__row")
        if-sym (f6-direct-sym "if")
        let-sym (f6-direct-sym "let")
        fbcall (make-list (accumulator-1 fb))
        body (f6-direct-l4 if-sym
                           (f6-direct-l4 if-sym
                                         (f6-direct-l2 (f6-direct-sym "integer?") n)
                                         (f6-direct-l3 (f6-direct-sym "<") 0 n)
                                         false)
                           (f6-direct-l4 if-sym
                                         (f6-direct-l2 (f6-direct-core "file-range?") s)
                                         (f6-direct-l4 if-sym
                                                       (rd-idents vars)
                                                       (f6-direct-l3 let-sym
                                                                     (make-vector (accumulator-2 m (f6-direct-l3 (f6-direct-sym "__row-run") s (form-nth site 2))))
                                                                     (f6-direct-l4 if-sym (f6-direct-l2 (f6-direct-sym "nil?") m) fbcall m))
                                                       fbcall)
                                         fbcall)
                           fbcall)
        fbfn (f6-direct-l4 (f6-direct-sym "fn")
                           (make-vector (reader-accum-new))
                           (rd-force-form lnm (vs.analyzer-scope/nsc-name ns))
                           site)
        newinit (f6-direct-l3 let-sym
                              (make-vector (accumulator-6 n (form-nth input 1) s (form-nth input 2) fb fbfn))
                              body)
        hs (rd-helper-forms rt)
        nh (form-count hs)
        caps (loop [i 0 a (reader-accum-push (reader-accum-new) (f6-direct-sym "do"))]
               (if (< i (form-count vars))
                 (recur (+ i 1) (reader-accum-push a (vs.macros/f6-cap-defn (form-nth vars i))))
                 a))
        all (loop [i 0 a caps]
              (if (< i nh)
                (recur (+ i 1) (reader-accum-push a (form-nth hs i)))
                a))]
    (rd-trace! (str "site: " (reader-symbol-name (form-nth form 1)) " takes the streamed row fold over " lnm " (" nh " helper forms)"))
    (make-list (reader-accum-push all (make-list (accumulator-3 (form-nth form 0) (form-nth form 1) newinit))))))

;; the index in vars of the deferred var this root form is the aware reader of, -1 when none: a text var's is its
;; lines def, a lines var's the root form that names it once (the plan decides whether it is the row site)
(defn rd-aware-index [form ns vars]
  (let [nv (form-count vars)]
    (loop [i 0]
      (if (< i nv)
        (let [e (form-nth vars i)
              nm (form-nth e 0)]
          (if (= (form-nth e 1) "flat")
            (recur (+ i 1))   ;; RACE-NK VSF: a flat def is read by cursor sites or forced, never a lines def's text
          (if (= (form-nth e 1) "text")
            (if (rd-lines-def? form ns nm) i (recur (+ i 1)))
            (if (if (rd-def-head? form) (= (rd-count form nm) 1) false) i (recur (+ i 1))))))
        -1))))

;; RACE-NK-R4 EAGERMAP (box 2026-11-16; race-nk/r4/apply_eagermap_an.py): a lazy (map f c) written as the collection
;; argument of a consumer that realizes every item, in order, before any other user code runs — sort, sort-by, vec, set,
;; clojure.string/join — reads as (mapv f c): the same f calls in the same order, the same first throw, the consumer's
;; own answer. MEASURED (R3): a lazy map item ~24 µs, a mapv item ~4; vanilla's format 25 → 13 ms (median, v500k 1w).
;; rd-em-consumer: the index of the collection argument of a whole-realizing consumer call, -1 otherwise
(defn rd-em-consumer [x ns]
  (if (if (form-list? x) (if (> (form-count x) 1) (reader-symbol? (form-nth x 0)) false) false)
    (let [q (f1-qname (form-nth x 0) ns)
          n (form-count x)]
      (cond (nil? q) -1
            (= q "clojure.core/sort") (if (< n 4) (- n 1) -1)
            (= q "clojure.core/sort-by") (if (if (> n 2) (< n 5) false) (- n 1) -1)
            (= q "clojure.core/vec") (if (= n 2) 1 -1)
            (= q "clojure.core/set") (if (= n 2) 1 -1)
            (= q "clojure.string/join") (if (< n 4) (- n 1) -1)
            :else -1))
    -1))
;; (map f c) — one collection, the core's map
(defn rd-em-map? [x ns]
  (if (if (form-list? x) (= (form-count x) 3) false)
    (if (reader-symbol? (form-nth x 0)) (= (f1-qname (form-nth x 0) ns) "clojure.core/map") false)
    false))
;; a list whose arguments are data or another macro's: never walked
(defn rd-em-opaque? [x ns]
  (let [h (form-nth x 0)]
    (if (reader-symbol? h)
      (let [nm (reader-symbol-name h)]
        (if (or (= nm "quote") (= nm "case") (= nm "comment") (= nm "ns") (= nm "var") (= nm "defmacro"))
          true
          (let [q (f1-qname h ns)]
            (if (nil? q)
              false
              (if (string-starts-with? q "clojure.core/") false (not (nil? (mx-macro-for-head h ns))))))))
      false)))
(defn rd-em-has? [x ns]
  (cond
    (form-list? x)
    (if (= (form-count x) 0)
      false
      (if (rd-em-opaque? x ns)
        false
        (let [k (rd-em-consumer x ns)]
          (if (if (< 0 k) (rd-em-map? (form-nth x k) ns) false)
            true
            (loop [i 0]
              (if (< i (form-count x)) (if (rd-em-has? (form-nth x i) ns) true (recur (+ i 1))) false))))))
    (form-vector? x)
    (loop [i 0]
      (if (< i (form-count x)) (if (rd-em-has? (form-nth x i) ns) true (recur (+ i 1))) false))
    :else false))
;; a name the rewrite reads standing anywhere but a call head, a map or set literal, or a letfn: the form is left as written
(defn rd-em-shadow? [x]
  (cond
    (form-list? x)
    (loop [i 0]
      (if (< i (form-count x))
        (let [e (form-nth x i)]
          (if (= i 0)
            (if (reader-symbol? e)
              (if (= (reader-symbol-name e) "letfn") true (recur (+ i 1)))
              (if (rd-em-shadow? e) true (recur (+ i 1))))
            (if (rd-em-shadow? e) true (recur (+ i 1)))))
        false))
    (form-vector? x)
    (loop [i 0]
      (if (< i (form-count x)) (if (rd-em-shadow? (form-nth x i)) true (recur (+ i 1))) false))
    (reader-symbol? x)
    (let [nm (reader-symbol-name x)]
      (or (= nm "map") (= nm "mapv") (= nm "sort") (= nm "sort-by") (= nm "vec") (= nm "set") (= nm "join")))
    (form-map? x) true
    (form-set? x) true
    :else false))
;; the walk: lists and vectors on the way to a site rebuilt, every other form the same object
(defn rd-em-walk [x ns]
  (if (rd-em-has? x ns)
    (let [n (form-count x)
          k (if (form-list? x) (rd-em-consumer x ns) -1)
          a (loop [i 0 a (reader-accum-new)]
              (if (< i n)
                (let [e (form-nth x i)
                      e2 (if (if (= i k) (rd-em-map? e ns) false)
                           (f6-direct-l3 (f6-direct-sym "mapv") (rd-em-walk (form-nth e 1) ns) (rd-em-walk (form-nth e 2) ns))
                           (rd-em-walk e ns))]
                  (recur (+ i 1) (reader-accum-push a e2)))
                a))]
      (if (form-list? x) (make-list a) (make-vector a)))
    x))
;; the root form with every site rewritten, nil when it has none (or the scope rule leaves it as written)
(defn rd-eager-root [form ns]
  (if (if (form-list? form) (rd-em-has? form ns) false)
    (if (rd-em-shadow? form)
      nil
      (if (= (f1-qname (f6-direct-sym "mapv") ns) "clojure.core/mapv")
        (do (rd-trace! "EAGERMAP: a whole-realizing consumer's lazy map reads as mapv")
            (rd-em-walk form ns))
        nil))
    nil))

;; ── RACE-NK VSF: THE CURSOR SITES over a flat def (race-nk/flat/DESIGN.md; LOG 2026-11-16 "change list FROZEN") ──
;; A ROW site's def is recorded deferred, kind "flat" (rd-fc-record!), when no earlier form may read its name: its
;; helpers' __row-flat answers a vs.core/FlatMap (else the map the ROW path built). A later root form whose EVERY read
;; of the name is one of these sites reads it with no force; each site is guarded, (if (vs.core/flat-map? c) <cursor>
;; <the site as written over c>), so a map reads as written:
;;   (mapv (fn [[k v]] body…) M)        rows in the HAMT's own order (the order leaf); k the key, v the row
;;   (reduce F INIT (vals M))           F on each row's vector; reduced honoured; F, INIT and M evaluated once, in order
;;   (reduce F INIT (map G (vals M)))   G a one-parameter fn literal (#(…) included) of pure core calls, inlined
;;   (count M) · (get M K) · (get M K NF)
;; (nth v J) of a row, J an integer literal 0-63, is one load (below the tuple width; past it, nth over the row vector,
;; which throws as the vector would) unless v may be rebound in the body (a vector or map form names it, an as->, a
;; macro that is not clojure.core's); any other use binds v to the row vector. A site whose user forms name M, hold
;; recur, or hold a symbol ending __fc is no site; every name the cursor binds ends __fc. Any read that is no site
;; leaves the whole form to the force (rd-force-form's flat arm: vs.core/flat-map->map), as for every deferred var.
;; every bare name a cursor site spells means clojure.core's here (rd-core-ok?'s and these)
(defn rd-fc-ok? [ns]
  (if (rd-core-ok? ns)
    (if (rd-ok4? ns "conj!" "mapv" "reduce" "vals") (rd-ok4? ns "get" "reduced?" "map" "if") false)
    false))
;; a ROW site's def: recorded flat (and its helpers given the flat builder) when no earlier form may read its name
(defn rd-fc-record! [form plan nsn]
  ;; R7.1: every planned ROW site — the per-row plan (rd-site-form-row) and the chunk plan (rd-site-form-chunk, the one
  ;; vanilla's fold takes) both bind the helpers and answer __row-run's map (R7 armed the per-row plan only: MEASURED,
  ;; the product never built a flat map — race-nk LOG "CORRECTION: R7's flat path never ran")
  (let [nm (reader-symbol-name (form-nth form 1))
        on (not (rd-earlier-reads? nm))]
    (reset! rd-fc-on on)
    (if on
      (do (rd-record-e! nm nsn (make-vector (accumulator-4 nm "flat" nsn (form-nth plan (- (form-count plan) 1)))))   ;; U4b: its rt
          (rd-trace! (str "VSF: " nm " is a flat def (the ROW site answers a flat map; its readers are cursor sites or force it)")))
      nil)))
(defn rd-fc-qh [x ns]
  (if (if (form-list? x) (if (< 0 (form-count x)) (reader-symbol? (form-nth x 0)) false) false)
    (f1-qname (form-nth x 0) ns)
    nil))
(defn rd-fc-taboo? [x]
  (cond
    (reader-symbol? x) (let [n (reader-symbol-name x)] (or (= n "recur") (string-ends-with? n "__fc")))
    (or (form-list? x) (form-vector? x) (form-map? x) (form-set? x))
    (let [n (form-count x)] (loop [i 0] (if (< i n) (if (rd-fc-taboo? (form-nth x i)) true (recur (+ i 1))) false)))
    :else false))
(defn rd-fc-plain? [s]
  (if (reader-symbol? s) (if (nil? (reader-symbol-ns s)) (not (= (reader-symbol-name s) "&")) false) false))
(defn rd-fc-map-kids [x f]
  (let [n (form-count x)
        a (loop [i 0 a (reader-accum-new)] (if (< i n) (recur (+ i 1) (reader-accum-push a (f (form-nth x i)))) a))]
    (if (form-list? x) (make-list a) (make-vector a))))
(defn rd-fc-read [s] (form-nth (vs.reader/read-string-all s nil) 0))
;; [params body] of (fn [p…] b…) — one arity, no name; body one form (several as (do …)); else nil
(defn rd-fc-fn [x]
  (if (if (form-list? x) (< 2 (form-count x)) false)
    (let [h (form-nth x 0)]
      (if (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (or (= (reader-symbol-name h) "fn") (= (reader-symbol-name h) "fn*")) false) false)
        (if (form-vector? (form-nth x 1))
          (make-vector (accumulator-2 (form-nth x 1)
                                      (if (= (form-count x) 3)
                                        (form-nth x 2)
                                        (make-list (loop [i 2 a (reader-accum-push (reader-accum-new) (f6-direct-sym "do"))]
                                                     (if (< i (form-count x)) (recur (+ i 1) (reader-accum-push a (form-nth x i))) a))))))
          nil)
        nil))
    nil))
;; #(…)'s reading, (fn [%1] (let [% %1] B)): [% B] when the let's one binding aliases the parameter p and B does not
;; read p itself; else [p body]
(defn rd-fc-unalias [p body ns]
  (if (if (form-list? body) (= (form-count body) 3) false)
    (if (or (= (f6-row-hn body) "let") (= (f6-row-hn body) "let*"))   ;; the bare head (rd-fc-ok? holds let unshadowed)
      (let [bv (form-nth body 1)]
        (if (if (form-vector? bv) (= (form-count bv) 2) false)
          (if (if (rd-fc-plain? (form-nth bv 0)) (f6-direct-is-sym? (form-nth bv 1) (reader-symbol-name p)) false)
            (if (= 0 (rd-count (form-nth body 2) (reader-symbol-name p)))
              (make-vector (accumulator-2 (form-nth bv 0) (form-nth body 2)))
              (make-vector (accumulator-2 p body)))
            (make-vector (accumulator-2 p body)))
          (make-vector (accumulator-2 p body))))
      (make-vector (accumulator-2 p body)))
    (make-vector (accumulator-2 p body))))
;; may the bare name nm be rebound inside x (read conservatively)
(declare rd-fc-rebind-kids?)
(defn rd-fc-rebind? [x nm ns]
  (cond
    (form-vector? x) (if (< 0 (rd-count x nm)) true (rd-fc-rebind-kids? x nm ns))
    (form-map? x) (< 0 (rd-count x nm))
    (form-set? x) (rd-fc-rebind-kids? x nm ns)
    (form-list? x)
    (if (= (form-count x) 0)
      false
      (let [h (form-nth x 0)]
        (if (reader-symbol? h)
          (if (= (reader-symbol-name h) "as->")
            true
            (if (= (reader-symbol-name h) "quote")
              false
              (let [q (f1-qname h ns)]
                (if (if (nil? q) false (not (string-starts-with? q "clojure.core/")))
                  (if (nil? (mx-macro-for-head h ns)) (rd-fc-rebind-kids? x nm ns) true)
                  (rd-fc-rebind-kids? x nm ns)))))
          (rd-fc-rebind-kids? x nm ns))))
    :else false))
(defn rd-fc-rebind-kids? [x nm ns]
  (let [n (form-count x)] (loop [i 0] (if (< i n) (if (rd-fc-rebind? (form-nth x i) nm ns) true (recur (+ i 1))) false))))
;; J of an integer literal 0-63, else -1
(defn rd-fc-jlit [x]
  (if (__vs-isNumberForm x)
    (let [s (str x)] (loop [j 0] (if (< j 64) (if (= s (str j)) j (recur (+ j 1))) -1)))
    -1))
;; RACE-NK FLAT U4b: the row type of the flat def whose sites are being read (rd-fc-aware sets it from the def's entry
;; before each rewrite; nil for the slot vector). A record row's field read — (:f V), (.-f V) or (get V :f), f one of
;; its declared fields — is the row's load at f's column, as (nth V J) is a vector row's; (nth V J) of a record row is
;; left as written (a record answers no nth). The load is guarded by nt__fc, the tuple width when the flat map's rows
;; are of this type (geometry slot 8, the chunk type table's key) and 0 otherwise (rd-fc-geo): the field read as
;; written over the row then.
(def rd-fc-rt (atom nil))
;; the declared field the field read x of the row named vnm reads, as its column under the record row type rt; -1
(defn rd-fc-fcol [x vnm rt ns]
  (let [n (form-count x)
        h (form-nth x 0)
        fs (form-nth rt 1)
        f (cond
            (= n 2)
            (if (f6-direct-is-sym? (form-nth x 1) vnm)
              (if (reader-keyword? h)
                (if (nil? (vs.reader/keyword-ns h)) (.-name h) nil)
                (if (reader-symbol? h)
                  (if (nil? (reader-symbol-ns h))
                    (let [hn (reader-symbol-name h)] (if (string-starts-with? hn ".-") (substring-from hn 2) nil))
                    nil)
                  nil))
              nil)
            (= n 3)
            (if (= (rd-fc-qh x ns) "clojure.core/get")
              (if (f6-direct-is-sym? (form-nth x 1) vnm)
                (let [k (form-nth x 2)] (if (reader-keyword? k) (if (nil? (vs.reader/keyword-ns k)) (.-name k) nil) nil))
                nil)
              nil)
            :else nil)]
    (if (nil? f)
      -1
      (loop [j 0] (if (< j (form-count fs)) (if (= (form-nth fs j) f) j (recur (+ j 1))) -1)))))
;; x with every (nth V J) read as the row's load (d__fc, nc__fc, i__fc, g__fc are the cursor's) — or, of a record row,
;; every field read (rd-fc-fcol; nt__fc its guard)
(defn rd-fc-loads [x vnm ns]
  (cond
    (form-list? x)
    (if (= (form-count x) 0)
      x
      (let [rt (deref rd-fc-rt)
            fj (if (nil? rt) -1 (rd-fc-fcol x vnm rt ns))]
        (if (< -1 fj)
          (rd-fc-read (str "(if (< " fj " nt__fc) (mmap/i64 (unchecked-add d__fc " (* 8 fj) ")) (:" (form-nth (form-nth rt 1) fj)
                           " (vs.core/flat-map-row-g i__fc g__fc)))"))
          (if (if (nil? rt) (if (= (form-count x) 3) (if (= (rd-fc-qh x ns) "clojure.core/nth") (if (f6-direct-is-sym? (form-nth x 1) vnm) (<= 0 (rd-fc-jlit (form-nth x 2))) false) false) false) false)
            (let [j (rd-fc-jlit (form-nth x 2))]
              (rd-fc-read (str "(if (< " j " nc__fc) (mmap/i64 (unchecked-add d__fc " (* 8 j) ")) (nth (vs.core/flat-map-row-g i__fc g__fc) " j "))")))
            (if (= (rd-fc-qh x ns) "clojure.core/quote") x (rd-fc-map-kids x (fn [k] (rd-fc-loads k vnm ns))))))))
    (form-vector? x) (rd-fc-map-kids x (fn [k] (rd-fc-loads k vnm ns)))
    :else x))
;; [V-binding-form body'] for row name v over body: the loads in, and v bound to the row vector while body' still reads it
(defn rd-fc-row-body [v body ns]
  (let [vn (reader-symbol-name v)
        b2 (if (rd-fc-rebind? body vn ns) body (rd-fc-loads body vn ns))]
    (make-vector (accumulator-2 (if (< 0 (rd-count b2 vn)) (rd-fc-read "(vs.core/flat-map-row-g i__fc g__fc)") false) b2))))
;; the pure core calls a reduce's map step may make (inlined, so no call of it is observable)
(defn rd-fc-pure-head? [q]
  (or (= q "clojure.core/nth") (= q "clojure.core/get") (= q "clojure.core/+") (= q "clojure.core/-")
      (= q "clojure.core/*") (= q "clojure.core/inc") (= q "clojure.core/dec") (= q "clojure.core/quot")
      (= q "clojure.core/rem") (= q "clojure.core/mod") (= q "clojure.core/min") (= q "clojure.core/max")
      (= q "clojure.core/=") (= q "clojure.core/<") (= q "clojure.core/>") (= q "clojure.core/<=")
      (= q "clojure.core/>=") (= q "clojure.core/not") (= q "clojure.core/zero?") (= q "clojure.core/pos?")
      (= q "clojure.core/neg?") (= q "clojure.core/identity") (= q "clojure.core/abs") (= q "clojure.core/long")))
;; (RACE-NK FLAT U4b: and a field read — (:k x), (:k x nf), (.-f x) — whose arguments are pure)
(defn rd-fc-pure? [x ns]
  (cond
    (form-list? x)
    (if (= (form-count x) 0)
      false
      (let [h (form-nth x 0)
            n (form-count x)
            q (if (if (reader-keyword? h) (if (< 1 n) (< n 4) false) false)
                "clojure.core/get"
                (if (if (= n 2) (if (reader-symbol? h) (if (nil? (reader-symbol-ns h)) (string-starts-with? (reader-symbol-name h) ".-") false) false) false)
                  "clojure.core/get"
                  (rd-fc-qh x ns)))]
        (if (nil? q)
          false
          (if (rd-fc-pure-head? q)
            (loop [i 1] (if (< i (form-count x)) (if (rd-fc-pure? (form-nth x i) ns) (recur (+ i 1)) false) true))
            false))))
    (form-vector? x) (loop [i 0] (if (< i (form-count x)) (if (rd-fc-pure? (form-nth x i) ns) (recur (+ i 1)) false) true))
    (or (form-map? x) (form-set? x)) false
    :else true))
;; the templates: the cursor's geometry (one vs.core/flat-map-geom a site), then each site's loop
(def rd-fc-tpl-geo "g__fc (vs.core/flat-map-geom c__fc) b__fc (long (nth g__fc 0)) n__fc (long (nth g__fc 1)) ko__fc (long (nth g__fc 2)) kb__fc (long (nth g__fc 3)) vo__fc (long (nth g__fc 4)) ow__fc (long (nth g__fc 5)) ob__fc (long (nth g__fc 6)) nc__fc (long (nth g__fc 7))")
(def rd-fc-tpl-row "i__fc (long (mmap/i32 (unchecked-add ob__fc (bit-shift-left j__fc 2)))) d__fc (unchecked-add (unchecked-add b__fc (long (if (= ow__fc 4) (mmap/i32 (unchecked-add vo__fc (bit-shift-left i__fc 2))) (mmap/u16 (unchecked-add vo__fc (bit-shift-left i__fc 1)))))) 8)")
;; RACE-NK FLAT U4b: the geometry a site binds — a record row's adds nt__fc, the guard of its field loads (rd-fc-loads)
(defn rd-fc-geo []
  (let [rt (deref rd-fc-rt)]
    (if (nil? rt)
      rd-fc-tpl-geo
      (str rd-fc-tpl-geo " nt__fc (if (= (nth g__fc 8) \"" (form-nth rt 0) "\") nc__fc 0)"))))
(defn rd-fc-tpl-mapv []
  (str "(let [c__fc M__fc] (if (vs.core/flat-map? c__fc) (let [" (rd-fc-geo) "] (loop [j__fc 0 out__fc (transient [])] "
       "(if (< j__fc n__fc) (let [" rd-fc-tpl-row " a__fc (long (mmap/i32 (unchecked-add ko__fc (bit-shift-left i__fc 2)))) "
       "K__fc (mmap/bytes (unchecked-add kb__fc a__fc) (unchecked-subtract (long (mmap/i32 (unchecked-add ko__fc (bit-shift-left (unchecked-inc i__fc) 2)))) a__fc)) "
       "V__fc ROW__fc] (recur (unchecked-inc j__fc) (conj! out__fc BODY__fc))) (persistent! out__fc)))) (mapv F__fc c__fc)))"))
(defn rd-fc-tpl-reduce []
  (str "(let [f__fc F__fc init__fc INIT__fc c__fc M__fc] (if (vs.core/flat-map? c__fc) (let [" (rd-fc-geo) "] "
       "(loop [j__fc 0 acc__fc init__fc] (if (< j__fc n__fc) (let [" rd-fc-tpl-row " V__fc ROW__fc r__fc (f__fc acc__fc X__fc)] "
       "(if (reduced? r__fc) (deref r__fc) (recur (unchecked-inc j__fc) r__fc))) acc__fc))) (reduce f__fc init__fc COLL__fc)))"))
(def rd-fc-tpl-count "(let [c__fc M__fc] (if (vs.core/flat-map? c__fc) (vs.core/flat-map-count c__fc) (count c__fc)))")
(def rd-fc-tpl-get "(let [c__fc M__fc k__fc K__fc nf__fc NF__fc] (if (vs.core/flat-map? c__fc) (vs.core/flat-map-get c__fc k__fc nf__fc) (get c__fc k__fc nf__fc)))")
;; the template's placeholders (bare symbols NAME__fc) replaced from ps, a vector [name form name form …]
(defn rd-fc-subst [x ps]
  (cond
    (reader-symbol? x)
    (if (nil? (reader-symbol-ns x))
      (let [nm (reader-symbol-name x)
            k (loop [i 0] (if (< i (form-count ps)) (if (= (form-nth ps i) nm) i (recur (+ i 2))) -1))]
        (if (< k 0) x (form-nth ps (+ k 1))))
      x)
    (or (form-list? x) (form-vector? x)) (rd-fc-map-kids x (fn [k] (rd-fc-subst k ps)))
    :else x))
(defn rd-fc-ps [kvs] (make-vector (loop [i 0 a (reader-accum-new)] (if (< i (count kvs)) (recur (+ i 1) (reader-accum-push a (nth kvs i))) a))))
;; does x name nm or hold a taboo (its forms are spliced into the cursor or evaluated inside its let)
(defn rd-fc-clean? [x nm] (if (= 0 (rd-count x nm)) (not (rd-fc-taboo? x)) false))
;; (vals M)
(defn rd-fc-vals-of? [x ns nm]
  (if (if (form-list? x) (= (form-count x) 2) false)
    (if (= (rd-fc-qh x ns) "clojure.core/vals") (f6-direct-is-sym? (form-nth x 1) nm) false)
    false))
(defn rd-fc-mapv [x ns nm]
  (let [fp (rd-fc-fn (form-nth x 1))]
    (if (nil? fp)
      nil
      (let [ps (form-nth fp 0)
            body (form-nth fp 1)]
        (if (if (= (form-count ps) 1) (if (form-vector? (form-nth ps 0)) (= (form-count (form-nth ps 0)) 2) false) false)
          (let [k (form-nth (form-nth ps 0) 0)
                v (form-nth (form-nth ps 0) 1)]
            (if (if (rd-fc-plain? k) (if (rd-fc-plain? v) (rd-fc-clean? body nm) false) false)
              (let [rb (rd-fc-row-body v body ns)]
                (rd-fc-subst (rd-fc-read (rd-fc-tpl-mapv))
                             (rd-fc-ps ["M__fc" (form-nth x 2) "F__fc" (form-nth x 1) "K__fc" k "V__fc" v
                                        "ROW__fc" (form-nth rb 0) "BODY__fc" (form-nth rb 1)])))
              nil))
          nil)))))
(defn rd-fc-reduce [x ns nm]
  (let [f (form-nth x 1)
        init (form-nth x 2)
        coll (form-nth x 3)]
    (if (if (rd-fc-clean? f nm) (rd-fc-clean? init nm) false)
      (cond
        (rd-fc-vals-of? coll ns nm)
        (rd-fc-subst (rd-fc-read (rd-fc-tpl-reduce))
                     (rd-fc-ps ["F__fc" f "INIT__fc" init "M__fc" (form-nth coll 1) "V__fc" (f6-direct-sym "v__fc")
                                "ROW__fc" (rd-fc-read "(vs.core/flat-map-row-g i__fc g__fc)") "X__fc" (f6-direct-sym "v__fc")
                                "COLL__fc" (rd-fc-read "(vals c__fc)")]))
        (if (if (form-list? coll) (= (form-count coll) 3) false)
          (if (= (rd-fc-qh coll ns) "clojure.core/map") (rd-fc-vals-of? (form-nth coll 2) ns nm) false)
          false)
        (let [gp (rd-fc-fn (form-nth coll 1))]
          (if (nil? gp)
            nil
            (let [ps (form-nth gp 0)]
              (if (if (= (form-count ps) 1) (rd-fc-plain? (form-nth ps 0)) false)
                (let [ub (rd-fc-unalias (form-nth ps 0) (form-nth gp 1) ns)
                      p (form-nth ub 0)
                      gb (form-nth ub 1)]
                  (if (if (rd-fc-clean? (form-nth coll 1) nm) (rd-fc-pure? gb ns) false)
                    (let [rb (rd-fc-row-body p gb ns)]
                      (rd-fc-subst (rd-fc-read (rd-fc-tpl-reduce))
                                   (rd-fc-ps ["F__fc" f "INIT__fc" init "M__fc" (form-nth (form-nth coll 2) 1) "V__fc" p
                                              "ROW__fc" (form-nth rb 0) "X__fc" (form-nth rb 1)
                                              "COLL__fc" (rd-fc-subst (rd-fc-read "(map G__fc (vals c__fc))")
                                                                      (rd-fc-ps ["G__fc" (form-nth coll 1)]))])))
                    nil))
                nil))))
        :else nil)
      nil)))
;; the cursor form for site x over the flat def nm, else nil
(defn rd-fc-site [x ns nm]
  (let [q (rd-fc-qh x ns)
        n (form-count x)]
    (cond
      (nil? q) nil
      (= q "clojure.core/mapv") (if (= n 3) (if (f6-direct-is-sym? (form-nth x 2) nm) (rd-fc-mapv x ns nm) nil) nil)
      (= q "clojure.core/reduce") (if (= n 4) (rd-fc-reduce x ns nm) nil)
      (= q "clojure.core/count")
      (if (= n 2) (if (f6-direct-is-sym? (form-nth x 1) nm) (rd-fc-subst (rd-fc-read rd-fc-tpl-count) (rd-fc-ps ["M__fc" (form-nth x 1)])) nil) nil)
      (= q "clojure.core/get")
      (if (if (or (= n 3) (= n 4)) (f6-direct-is-sym? (form-nth x 1) nm) false)
        (let [kf (form-nth x 2)
              nf (if (= n 4) (form-nth x 3) nil)]
          (if (if (rd-fc-clean? kf nm) (if (= n 4) (rd-fc-clean? nf nm) true) false)
            (rd-fc-subst (rd-fc-read rd-fc-tpl-get) (rd-fc-ps ["M__fc" (form-nth x 1) "K__fc" kf "NF__fc" (if (= n 4) nf (rd-fc-read "nil"))]))
            nil))
        nil)
      :else nil)))
;; x with every site over nm read by cursor; cnt counts them. Quoted and other macros' forms, map and set literals are
;; not walked (a name read there stays a read, and the form is forced)
(declare rd-fc-walk)
(defn rd-fc-walk [x ns nm cnt]
  (cond
    (form-list? x)
    (if (= (form-count x) 0)
      x
      (let [s (rd-fc-site x ns nm)]
        (if (nil? s)
          (if (rd-em-opaque? x ns) x (rd-fc-map-kids x (fn [k] (rd-fc-walk k ns nm cnt))))
          (do (reset! cnt (+ (deref cnt) 1)) s))))   ;; R7.2: no core fn as a value (the builder reaches core lib members only by call: X 2 … inc)
    (form-vector? x) (rd-fc-map-kids x (fn [k] (rd-fc-walk k ns nm cnt)))
    :else x))
;; form with every read of the flat def nm a cursor site, rewritten; nil when some read is no site
(defn rd-fc-rewrite [form ns nm]
  (let [cnt (atom 0)
        r (rd-fc-walk form ns nm cnt)]
    (if (< 0 (deref cnt)) (if (= (deref cnt) (rd-count form nm)) r nil) nil)))
;; [indices form'] — the flat defs (by index in vars) this form reads only by cursor, and the form read so
(defn rd-fc-aware [form ns vars]
  (if (rd-fc-ok? ns)
    (let [nv (form-count vars)]
      (loop [i 0 f form ix (reader-accum-new)]
        (if (< i nv)
          (let [e (form-nth vars i)]
            (if (= (form-nth e 1) "flat")
              (let [r (do (reset! rd-fc-rt (if (< 3 (form-count e)) (form-nth e 3) nil))   ;; RACE-NK FLAT U4b: its row type
                          (rd-fc-rewrite f ns (form-nth e 0)))]
                (if (nil? r)
                  (recur (+ i 1) f ix)
                  (do (rd-trace! (str "VSF: " (form-nth e 0) " read by cursor sites, no force"))
                      (recur (+ i 1) r (reader-accum-push ix i)))))
              (recur (+ i 1) f ix)))
          (make-vector (accumulator-2 (make-vector ix) f)))))
    (make-vector (accumulator-2 (make-vector (reader-accum-new)) form))))
;; RACE-NK FLAT U1: is vars[i] a flat def — a FlatMap is a full citizen of vs.core (every read answers as the HAMT of its
;; entries, every write promotes), so the force is no longer needed for correctness and a flat def is never forced; its
;; cursor sites stay, the fast path
(defn rd-flat-var? [vars i] (= (form-nth (form-nth vars i) 1) "flat"))
(defn rd-fc-in? [ixs i]
  (loop [j 0] (if (< j (form-count ixs)) (if (= (form-nth ixs j) i) true (recur (+ j 1))) false)))

;; THE HOOK'S REWRITE: the root form as it is analyzed, nil when it stands as written and is no aware reader.
;; Records a deferred text def and its lines def; forces every deferred var the form may read but the one it is the
;; aware reader of.
(defn rd-rewrite [form scope ns]
  (let [vars (rd-vars-vec)
        nv (form-count vars)
        nsn (vs.analyzer-scope/nsc-name ns)
        dyn (if (< 0 nv) (rd-dyn? form) false)
        ai0 (if (if (< 0 nv) (not dyn) false) (rd-aware-index form ns vars) -1)
        lines? (if (< ai0 0) false (= (form-nth (form-nth vars ai0) 1) "lines"))
        plan (if lines? (rd-site-plan form ns (form-nth (form-nth vars ai0) 0)) nil)
        ai (if lines? (if (nil? plan) -1 ai0) ai0)
        ;; RACE-NK VSF: a form that is none of the three shapes reads its flat defs by cursor where every read is a site
        plain (if (< ai 0) (if (nil? plan) (not (rd-text-def? form scope ns)) false) false)
        em (if plain (rd-eager-root form ns) nil)
        fa (if (if plain (not dyn) false) (rd-fc-aware (if (nil? em) form em) ns vars) nil)
        fix (if (nil? fa) (make-vector (reader-accum-new)) (form-nth fa 0))
        nf (loop [i 0 k 0]
             (if (< i nv)
               (recur (+ i 1)
                      (if (= i ai)
                        k
                        (if (rd-fc-in? fix i)
                          k
                          (if (rd-flat-var? vars i)
                            k   ;; RACE-NK FLAT U1: a flat def is never forced — every read of a FlatMap answers as its HAMT
                            (if (if dyn true (rd-reads? form (form-nth (form-nth vars i) 0) false)) (+ k 1) k)))))
               k))
        base (cond
               (not (nil? plan)) (do (rd-fc-record! form plan nsn) (rd-site-form form plan ns (form-nth (form-nth vars ai) 0)))
               (< -1 ai) (do (rd-record! (reader-symbol-name (form-nth form 1)) "lines" nsn)
                             (rd-trace! (str "lines def " (reader-symbol-name (form-nth form 1)) ": the file-range of " (form-nth (form-nth vars ai) 0)))
                             form)
               (rd-text-def? form scope ns) (rd-text-rewrite form ns)
               :else (if (< 0 (form-count fix)) (form-nth fa 1) em))]
    (if (= nf 0)
      base
      (let [fa2 (loop [i 0 a (reader-accum-push (reader-accum-new) (f6-direct-sym "do"))]
                  (if (< i nv)
                    (let [e (form-nth vars i)]
                      (recur (+ i 1)
                             (if (= i ai)
                               a
                               (if (if (rd-fc-in? fix i) true (rd-flat-var? vars i))   ;; RACE-NK FLAT U1: no force of a flat def
                                 a
                                 (if (if dyn true (rd-reads? form (form-nth e 0) false))
                                   (do (rd-trace! (str "force " (form-nth e 2) "/" (form-nth e 0) " before a form that may read it"))
                                       (reader-accum-push a (rd-force-form (form-nth e 0) (form-nth e 2))))
                                   a)))))
                    a))]
        (make-list (reader-accum-push fa2 (if (nil? base) form base)))))))

;; THE HOOK (vs-analyze's arm, ahead of the whole-program walk): a root-scope form of a program unit, once — the
;; rewrite is analyzed under rd-busy, so its own children (analyzed at the same root scope) are not asked again
(defn rd-hook? [form scope ns opts]
  (if (or (form-list? form) (reader-symbol? form) (form-vector? form) (form-map? form) (form-set? form))
    (if (nil? (vs.analyzer-scope/sc-parent scope))
      (if (opt-allow-unresolved opts)
        (if (string-starts-with? (vs.analyzer-scope/nsc-name ns) "vs.")
          false
          (if (deref rd-busy)
            false
            (let [f2 (rd-rewrite form scope ns)]
              (if (form-list? form) (reset! rd-forms (conj (deref rd-forms) form)) nil)
              (if (nil? f2)
                false
                (do (reset! rd-pending f2) true)))))
        false)
      false)
    false))

(defn rd-analyze [scope ns opts]
  (let [f2 (deref rd-pending)]
    (reset! rd-pending nil)
    (reset! rd-busy true)
    (try
      (vs-analyze f2 scope ns opts)
      (finally (do (reset! rd-busy false) (reset! rd-slurp-arm false))))))

(defn f6-direct-emit-a [site cx]
  (let [coll (form-nth site 3)
        cfn (form-nth coll 1)
        input (form-nth coll 2)
        nform (form-nth input 1)
        src (form-nth input 2)
        n (f6-direct-sym "n__f6")
        s (f6-direct-sym "s__f6")
        cs (f6-direct-sym "cs__f6")
        let-sym (f6-direct-sym "let")
        if-sym (f6-direct-sym "if")
        t (if (f6-lines-on?) (f6-direct-lines-of src cx) nil)
        line? (if (nil? t) false (f6-direct-line-fn? (f6-direct-unit-def cfn cx)))]
    (if line?
      ;; A': (let [n N cs (if <src, text, chunk-fn unchanged> (line-chunks text n) nil)] (if cs <engine over cs> <site>))
      (let [orig (f6-direct-orig site n src)]
        (f6-direct-caps! (make-vector (accumulator-3 src t cfn)) cx)
        (f6-direct-l3 let-sym
                      (make-vector (accumulator-4 n nform
                                                  cs (f6-direct-l4 if-sym (f6-direct-ident src)
                                                                   (f6-direct-l4 if-sym (f6-direct-ident t)
                                                                                 (f6-direct-l4 if-sym (f6-direct-ident cfn)
                                                                                               (f6-direct-l3 (f6-direct-core "prog-h-fold-line-chunks") t n)
                                                                                               nil)
                                                                                 nil)
                                                                   nil)))
                      (f6-direct-l4 if-sym cs (f6-direct-engine site cs orig) orig)))
      ;; A: (let [n N s SRC] (if (counted? s) <engine over (partition-all n s)> <site>))
      (let [orig (f6-direct-orig site n s)]
        (f6-direct-l3 let-sym
                      (make-vector (accumulator-4 n nform s src))
                      (f6-direct-l4 if-sym (f6-direct-l2 (f6-direct-core "prog-h-fold-counted?") s)
                                    (f6-direct-engine site (f6-direct-l3 (form-nth input 0) n s) orig)
                                    orig))))))

;; PAIR13-ROWF1 (box 2026-11-16): arm A reads F1's site (rd-f1-site), not the literal heads.
;; the rewritten form for (reduce RF INIT (pmap CFN (partition-all N SRC))), or nil to leave it as written: reduce,
;; pmap and partition-all clojure.core's here; RF and CFN unit defns, neither holding `reduced` (the engine's combine
;; reads a reduced PARTIAL as its stop — a site whose fns can make one keeps reduce's own reading); INIT a form that
;; may be written twice (the rerun thunk carries the site)
(defn f6-direct-arm-a [site cx]
  (if (if (form-list? site) (> (form-count site) 3) false)
    (let [st (rd-f1-site site cx)
          ;; the site the engine takes is F1's proof, re-spelled canonically: one map step over (partition-all N SRC)
          f1ok (if (nil? st)
                 false
                 (if (= (form-nth st 0) "reduce")
                   (if (= (form-count (form-nth st 3)) 1)
                     (if (= (form-nth (form-nth st 3) 0) "map") (rd-pa? (form-nth st 5) cx) false)
                     false)
                   false))
          s2 (if f1ok
               (f6-direct-l4 (vs.reader-host/sym "reduce" "clojure.core") (form-nth st 1) (form-nth st 2)
                             (f6-direct-l3 (vs.reader-host/sym "map" "clojure.core") (form-nth (form-nth st 4) 0) (form-nth st 5)))
               nil)]
      (if (nil? s2)
        (do (if (nil? st) nil (rd-trace! "F6-A off: F1's site is not one map step over (partition-all N SRC)")) nil)
        (let [rf (form-nth s2 1)
              init (form-nth s2 2)
              cfn (form-nth (form-nth s2 3) 1)
              rfd (f6-direct-unit-def rf cx)
              cfd (f6-direct-unit-def cfn cx)]
          (if (if (nil? rfd)
                false
                (if (nil? cfd)
                  false
                  (if (f6-direct-simple? init)
                    (if (vs.macros/f6-reduced-scan rfd 0) false (not (vs.macros/f6-reduced-scan cfd 0)))
                    false)))
            (f6-direct-emit-a s2 cx)
            (do (rd-trace! "F6-A off: RF / CFN not unit defns, INIT not simple, or a fn may make `reduced`") nil)))))
    nil))

(declare f6-direct-walk)

;; x's elements walked: an accumulator of all of x, or nil when none changed (an unchanged form keeps its own
;; object — its locations and its metadata). The children of a binding form see its names (f1-form-locals,
;; over-approximated: a name bound anywhere in the form shadows, and a site under it is left as written).
(defn f6-direct-kids [x cx]
  (let [cx2 (if (form-list? x) (f6-direct-cx (f1-form-locals x (form-nth cx 0)) cx) cx)
        n (form-count x)]
    (loop [i 0 changed false a (reader-accum-new)]
      (if (< i n)
        (let [e (form-nth x i)
              w (f6-direct-walk e cx2)]
          (recur (+ i 1) (if (nil? w) changed true) (reader-accum-push a (if (nil? w) e w))))
        (if changed a nil)))))

;; x walked: the rewritten form, nil when nothing in it changed
(defn f6-direct-walk [x cx]
  (cond
    (form-list? x)
    (let [h (if (> (form-count x) 0) (form-nth x 0) nil)
          hn (if (if (nil? h) false (reader-symbol? h)) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) nil) nil)]
      (cond
        (= (form-count x) 0) nil
        (if (nil? hn) false (or (auto-walk-skip-head? hn) (= hn "comment"))) nil
        (if (reader-symbol? h) (not (nil? (mx-macro-for-head h (form-nth cx 5)))) false) nil
        :else
        (let [em (f6-direct-arm-a x cx)]
          (if (nil? em)
            (let [m (f6-direct-let x cx)]
              (if (nil? m)
                (let [a (f6-direct-kids x cx)]
                  (if (nil? a) nil (make-list a)))
                (let [w (f6-direct-walk m cx)]
                  (if (nil? w) m w))))
            em))))
    (form-vector? x)
    (let [a (f6-direct-kids x cx)]
      (if (nil? a) nil (make-vector a)))
    :else nil))

(defn f6-direct-top [form w ns]
  ;; [walked-form cap-defns] — cap defns join agg-walk-top's
  ;; fresh-defs assembly beside the walk's own helpers and caps
  (if (not (vs.macros/f6-on?))
    (make-vector (accumulator-2 w (make-vector (reader-accum-new))))
    (let [caps (atom (make-vector (reader-accum-new)))
          cnames (atom (make-vector (reader-accum-new)))
          d (deref agg-defs)
          _ (reset! f6-walk-ns ns)
          cx (make-vector (accumulator-6 (make-vector (reader-accum-new))
                                         (if (nil? d) (make-vector (reader-accum-new)) d)
                                         (str (vs.analyzer-scope/nsc-name ns) "/")
                                         caps cnames ns))
          w2 (f6-direct-walk w cx)]
      (reset! f6-walk-ns nil)
      (make-vector (accumulator-2 (if (nil? w2) w w2) (deref caps))))))

(defn agg-walk-top [form ns]
  (if (agg-emit-names-ok? (f1-locals0) ns)
    (let [r (vs.macros/agg-walk-form form (deref agg-defs)
                                     (str (vs.analyzer-scope/nsc-name ns) "/")
                                     (agg-macro-heads form ns)
                                     (agg-walk-shifts form ns) (agg-census-pack))
          w (form-nth r 0)
          wd (f6-direct-top form w ns)
          w2 (f6-pb-subst form (form-nth wd 0))
          seen0 (if (nil? (deref agg-emitted))
                  (make-vector (reader-accum-new))
                  (deref agg-emitted))
          fr (agg-fresh-defs (agg-join-defs (agg-join-defs (form-nth r 1) (form-nth r 2)) (form-nth wd 1)) seen0
                             (str (vs.analyzer-scope/nsc-name ns) "/"))
          fresh (form-nth fr 0)
          _ (reset! agg-emitted (agg-join-defs seen0 (form-nth fr 1)))
          _ (agg-trace! (form-nth r 3))]
      (f6-s1-top form w2
                 (if (= (form-count fresh) 0)
                   w2
                   (make-list (reader-accum-push (loop [i 0
                                                        a (reader-accum-push (reader-accum-new)
                                                                             (vs.reader-host/sym "do" nil))]
                                                   (if (< i (form-count fresh))
                                                     (recur (+ i 1)
                                                            (reader-accum-push a
                                                                               (form-nth fresh
                                                                                         i)))
                                                     a)) w2)))
                 (str (vs.analyzer-scope/nsc-name ns) "/")))
    form))


;; ══ F6 FWD — THE DEF-ELISION EDGE RECORD (U2.2 L-HOOKFWD; CF-D3: analyzer-side, a post-pass over
;; recorded edges) ══
;; The F6 door (L-ENGINE's F6a) may serve a def's single fold from the fold's own view instead of
;; materialising the def, only when that fold is the def's ONLY reader in the unit. The negative fact
;; is recorded here, per root form, beside f1-note-def! (C-11 order: this record → F1's sites → the
;; arrow walk): for each root form, which of the unit's earlier defs the form's F1 sites take as their
;; seed (a FOLD read), and which it names anywhere else in an evaluated position (a plain READ). Not
;; reads: a name inside (quote …) / (syntax-quote …) / (var …) / (declare …) — the var routes name
;; the var as data; the elision keeps the var, and the world's later var-get / resolve /
;; alter-var-root still see the value — and the defined name in its own def form. A def is PROVED
;; when the unit closes with: one plain-def definition event for it, no defn event, no :dynamic /
;; :redef on its name, at least one fold read, and every recorded read a fold read (the counts are
;; equal: a fold's seed occurrence is counted in both). Discharge fires when the unit closes — a root
;; form of another namespace, or an (ns …) / (in-ns …) form; f6-fwd-discharge! is also the entry a
;; driver calls for a unit no later form closes. Proved names collect in f6-fwd-verdicts, the record
;; the F6 door reads; a name a later unit defines but does not prove is struck from it. Locals
;; over-approximate exactly as F1's do (f1-form-locals): a seed name bound anywhere in an enclosing
;; form is no fold read, and occurrences of a shadowed name count as plain reads — a shadowed name
;; is refused, never proved. VS_F6_FWD (C-12): "0" is off, "why" prints one F6-FWD <ns>/<name> line
;; per proved def at discharge, anything else (unset included) is on; read once a process, as f1-on?
;; reads VS_F1.
(def f6-fwd-mode (atom 0))
(defn f6-fwd-read []
  (let [m (deref f6-fwd-mode)]
    (if (= m 0)
      (let [e (System/getenv "VS_F6_FWD")
            v (cond (= e "0") 1 (= e "why") 3 :else 2)]
        (reset! f6-fwd-mode v)
        v)
      m)))
(defn f6-fwd-on? [] (> (f6-fwd-read) 1))
;; the open unit's edge table: a list form of [qualified-name kind count] vectors — kind "def" /
;; "defn" (definition events), "rebind", "fold", "read" — the mx-table idiom of f1-verdicts
(def f6-fwd-unit (atom nil))
(def f6-fwd-table (atom nil))
;; the proved names, a list form of qualified names (the F6 door's read)
(def f6-fwd-verdicts (atom nil))
;; A1 (W7 §6): the recorded init forms of plain defs, and the proved split-lines/slurp
;; chains ([lines-q text-q] pairs) — records only; the door reads verdicts as before.
(def f6-fwd-forms (atom nil))
(def f6-fwd-chains (atom nil))
(defn f6-fwd-forms-put! [q init]
  (reset! f6-fwd-forms
          (make-list (reader-accum-push (if (nil? (deref f6-fwd-forms))
                                          (reader-accum-new)
                                          (f1-acc-from (deref f6-fwd-forms) 0 (form-count (deref f6-fwd-forms))))
                                        (make-vector (accumulator-2 q init)))))
  nil)
(defn f6-fwd-forms-get [q]
  (let [cur (deref f6-fwd-forms)]
    (if (nil? cur)
      nil
      (loop [i 0]
        (if (< i (form-count cur))
          (if (= (form-nth (form-nth cur i) 0) q)
            (form-nth (form-nth cur i) 1)
            (recur (+ i 1)))
          nil)))))
(defn f6-fwd-count-sym [form sym]
  ;; occurrences of the bare symbol named sym in form, skipping quote heads (the
  ;; discharge's dedicated scan of one def's init form)
  (cond
    (reader-symbol? form) (if (and (nil? (reader-symbol-ns form)) (= (reader-symbol-name form) sym)) 1 0)
    (form-list? form)
    (let [h (if (> (form-count form) 0) (form-nth form 0) nil)
          hn (if (if (nil? h) false (reader-symbol? h)) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) nil) nil)]
      (if (or (= hn "quote") (= hn "syntax-quote"))
        0
        (loop [i 0 acc 0]
          (if (< i (form-count form))
            (recur (+ i 1) (+ acc (f6-fwd-count-sym (form-nth form i) sym)))
            acc))))
    (form-vector? form)
    (loop [i 0 acc 0]
      (if (< i (form-count form))
        (recur (+ i 1) (+ acc (f6-fwd-count-sym (form-nth form i) sym)))
        acc))
    (form-map? form)
    (loop [i 0 acc 0]
      (if (< i (form-count form))
        (recur (+ i 1) (+ acc (f6-fwd-count-sym (form-nth form i) sym)))
        acc))
    :else 0))
(defn f6-fwd-head-name? [form nm]
  ;; the head of a list form names nm (any namespace spelling — the alias a unit used is
  ;; not recoverable at discharge; the name plus the chain's other conditions carry it)
  (if (form-list? form)
    (let [h (if (> (form-count form) 0) (form-nth form 0) nil)]
      (if (if (nil? h) false (reader-symbol? h))
        (= (reader-symbol-name h) nm)
        false))
    false))
(defn f6-fwd-count [q kind]
  (let [cur (deref f6-fwd-table)]
    (if (nil? cur)
      0
      (let [n (form-count cur)]
        (loop [i 0]
          (if (< i n)
            (let [e (form-nth cur i)]
              (if (and (= (form-nth e 0) q) (= (form-nth e 1) kind)) (form-nth e 2) (recur (+ i 1))))
            0))))))
(defn f6-fwd-bump! [q kind]
  (let [cur (deref f6-fwd-table)
        n (if (nil? cur) 0 (form-count cur))
        hit (loop [i 0]
              (if (< i n)
                (let [e (form-nth cur i)]
                  (if (and (= (form-nth e 0) q) (= (form-nth e 1) kind)) i (recur (+ i 1))))
                nil))]
    (reset! f6-fwd-table
            (make-list
              (loop [i 0 a (reader-accum-new)]
                (if (< i n)
                  (let [e (form-nth cur i)]
                    (recur (+ i 1)
                           (reader-accum-push a (if (= i hit)
                                                  (make-vector (accumulator-3 (form-nth e 0) (form-nth e 1) (+ (form-nth e 2) 1)))
                                                  e))))
                  (if (nil? hit) (reader-accum-push a (make-vector (accumulator-3 q kind 1))) a)))))
    nil))
(defn f6-fwd-def? [q]
  (> (+ (f6-fwd-count q "def") (f6-fwd-count q "defn")) 0))
(defn f6-fwd-unprove! [q]
  (let [cur (deref f6-fwd-verdicts)]
    (if (nil? cur)
      nil
      (let [n (form-count cur)]
        (reset! f6-fwd-verdicts
                (make-list (loop [i 0 a (reader-accum-new)]
                             (if (< i n)
                               (recur (+ i 1) (if (= (form-nth cur i) q) a (reader-accum-push a (form-nth cur i))))
                               a))))
        nil)))
  ;; A1: a struck name also drops its recorded init form and any chain pair naming it.
  (let [forms (deref f6-fwd-forms)]
    (if (nil? forms)
      nil
      (let [n (form-count forms)]
        (reset! f6-fwd-forms
                (make-list (loop [i 0 a (reader-accum-new)]
                             (if (< i n)
                               (recur (+ i 1) (if (= (form-nth (form-nth forms i) 0) q) a (reader-accum-push a (form-nth forms i))))
                               a))))
        nil)))
  (let [chains (deref f6-fwd-chains)]
    (if (nil? chains)
      nil
      (let [n (form-count chains)]
        (reset! f6-fwd-chains
                (make-list (loop [i 0 a (reader-accum-new)]
                             (if (< i n)
                               (recur (+ i 1) (if (or (= (form-nth (form-nth chains i) 0) q) (= (form-nth (form-nth chains i) 1) q)) a (reader-accum-push a (form-nth chains i))))
                               a))))
        nil))))
(defn f6-fwd-discharge! []
  (let [uns (deref f6-fwd-unit)]
    (if (nil? uns)
      nil
      (let [cur (deref f6-fwd-table)
            n (if (nil? cur) 0 (form-count cur))]
        (loop [i 0]
          (if (< i n)
            (let [e (form-nth cur i)
                  q (form-nth e 0)]
              (if (= (form-nth e 1) "def")
                (if (and (= (f6-fwd-count q "def") 1)
                         (= (f6-fwd-count q "defn") 0)
                         (= (f6-fwd-count q "rebind") 0)
                         (> (f6-fwd-count q "fold") 0)
                         (= (f6-fwd-count q "read") (f6-fwd-count q "fold")))
                  (do (reset! f6-fwd-verdicts
                              (make-list (reader-accum-push (if (nil? (deref f6-fwd-verdicts))
                                                              (reader-accum-new)
                                                              (f1-acc-from (deref f6-fwd-verdicts) 0 (form-count (deref f6-fwd-verdicts))))
                                                             q)))
                      (if (= (f6-fwd-read) 3) (println "F6-FWD" q) nil))
                  (f6-fwd-unprove! q))
                nil)
              (recur (+ i 1)))
            nil))
        ;; A1 (W7 §6): a proved def whose init is (split-lines t) chains to t when t is a
        ;; unit def whose only recorded read is that one occurrence and whose own init is
        ;; a (slurp …) form: the text def joins the verdicts, the pair is recorded, and
        ;; under VS_F6_FWD=why its line follows the lines def's own (printed above).
        (let [forms (deref f6-fwd-forms)
              nf (if (nil? forms) 0 (form-count forms))
              verdicts (deref f6-fwd-verdicts)
              in-verdicts (fn [q]
                            (if (nil? verdicts)
                              false
                              (loop [vi 0]
                                (if (< vi (form-count verdicts))
                                  (if (= (form-nth verdicts vi) q) true (recur (+ vi 1)))
                                  false))))]
          (loop [j 0]
            (if (< j nf)
              (let [e (form-nth forms j)
                    q (form-nth e 0)
                    init (form-nth e 1)]
                (if (and (in-verdicts q)
                         (form-list? init)
                         (= (form-count init) 2)
                         (f6-fwd-head-name? init "split-lines")
                         (reader-symbol? (form-nth init 1)))
                  (let [t (form-nth init 1)
                        tq (str uns "/" (reader-symbol-name t))
                        tinit (f6-fwd-forms-get tq)
                        th (if (form-list? tinit) (if (> (form-count tinit) 0) (form-nth tinit 0) nil) nil)]
                    (if (and (nil? (reader-symbol-ns t))
                             (= (f6-fwd-count tq "def") 1)
                             (= (f6-fwd-count tq "defn") 0)
                             (= (f6-fwd-count tq "rebind") 0)
                             (= (f6-fwd-count tq "read") 1)
                             (= (f6-fwd-count-sym init (reader-symbol-name t)) 1)
                             (f6-fwd-head-name? tinit "slurp")
                             (if (nil? th) false (if (reader-symbol? th) (or (nil? (reader-symbol-ns th)) (= (reader-symbol-ns th) "clojure.core")) false)))
                      (do (reset! f6-fwd-verdicts
                                  (make-list (reader-accum-push (f1-acc-from (deref f6-fwd-verdicts) 0 (form-count (deref f6-fwd-verdicts))) tq)))
                          (reset! f6-fwd-chains
                                  (make-list (reader-accum-push (if (nil? (deref f6-fwd-chains))
                                                                  (reader-accum-new)
                                                                  (f1-acc-from (deref f6-fwd-chains) 0 (form-count (deref f6-fwd-chains))))
                                                                (make-vector (accumulator-2 q tq)))))
                          (if (= (f6-fwd-read) 3) (println "F6-FWD" tq) nil))
                      nil))
                  nil)
                (recur (+ j 1)))
              nil))
          nil)
        (reset! f6-fwd-forms nil)
        (reset! f6-fwd-table nil)
        (reset! f6-fwd-unit nil)
        nil))))
;; one traversal of a form: F1 sites are recognised exactly as f1-walk recognises them (same skip
;; set, same emit-names gate), a site's bare-symbol seed is a fold read of its def, and every
;; evaluated occurrence of a unit def's name is a read. The seed occurrence itself is visited as a
;; child like any other, so it lands in both counts — the discharge compares them.
(defn f6-fwd-walk [f locals ns uns]
  (cond
    (reader-symbol? f)
      (let [q (f1-qname f ns)]
        (if (if (nil? q) false (string-starts-with? q (str uns "/")))
          (if (f6-fwd-def? q) (f6-fwd-bump! q "read") nil)
          nil))
    (form-list? f)
      (let [n (form-count f)
            h (if (> n 0) (form-nth f 0) nil)
            hn (if (if (nil? h) false (reader-symbol? h)) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) nil) nil)]
        (if (or (= n 0)
                (if (nil? hn) false (or (= hn "quote") (= hn "syntax-quote") (= hn "var") (= hn "declare")))
                (if (reader-symbol? h) (not (nil? (mx-macro-for-head h ns))) false))
          nil
          (let [site0 (f1-site f locals ns)
                site (if (nil? site0) nil (if (f1-emit-names-ok? locals ns) site0 nil))
                seed (if (nil? site) nil (form-nth site 5))]
            (if (reader-symbol? seed)
              (let [q (f1-qname seed ns)]
                (if (if (nil? q) false (string-starts-with? q (str uns "/")))
                  (if (and (f6-fwd-def? q) (not (f1-local? locals (reader-symbol-name seed))))
                    (f6-fwd-bump! q "fold")
                    nil)
                  nil))
              nil)
            (let [kl (f1-form-locals f locals)]
              (loop [i 0]
                (if (< i n)
                  (do (f6-fwd-walk (form-nth f i) kl ns uns) (recur (+ i 1)))
                  nil))))))
    (form-vector? f)
      (let [n (form-count f)]
        (loop [i 0]
          (if (< i n)
            (do (f6-fwd-walk (form-nth f i) locals ns uns) (recur (+ i 1)))
            nil)))
    (form-map? f)
      (let [n (form-count f)]
        (loop [i 0]
          (if (< i n)
            (do (f6-fwd-walk (form-nth f i) locals ns uns) (recur (+ i 1)))
            nil)))
    (form-set? f)
      (let [n (form-count f)]
        (loop [i 0]
          (if (< i n)
            (do (f6-fwd-walk (form-nth f i) locals ns uns) (recur (+ i 1)))
            nil)))
    :else nil))
;; record one root form of a program namespace (called from auto-walk-eligible?, beside f1-note-def!)
(defn f6-fwd-note-form! [form ns]
  (if (f6-fwd-on?)
    (let [uns (vs.analyzer-scope/nsc-name ns)
          h (if (form-list? form) (if (> (form-count form) 0) (form-nth form 0) nil) nil)
          hn (if (if (nil? h) false (reader-symbol? h)) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) nil) nil)]
      (if (or (= hn "ns") (= hn "in-ns"))
        ;; an ns form closes the open unit and opens none: the forms after it arrive under the new
        ;; namespace and open theirs
        (f6-fwd-discharge!)
        (do
          (if (if (nil? (deref f6-fwd-unit)) false (not (= (deref f6-fwd-unit) uns)))
            (f6-fwd-discharge!)
            nil)
          (if (nil? (deref f6-fwd-unit)) (reset! f6-fwd-unit uns) nil)
          ;; the form's definition event first: its init may fold over an earlier def, and its name
          ;; is in the table before its own references are counted
          (let [tn (f1-top-name form)]
            (if (nil? tn)
              (f6-fwd-walk form (f1-locals0) ns uns)
              (let [q (str uns "/" tn)
                    hdn (reader-symbol-name (form-nth form 0))]
                (f6-fwd-bump! q (if (= hdn "def") "def" "defn"))
                (if (and (= hdn "def") (>= (form-count form) 3))
                  (f6-fwd-forms-put! q (form-nth form 2))
                  nil)
                (if (f1-meta-rebind? (reader-symbol-meta-form (form-nth form 1)))
                  (f6-fwd-bump! q "rebind")
                  nil)
                ;; the defined name (element 1) is a declaration, not a read; the rest is walked
                (let [n (form-count form)
                      kl (f1-form-locals form (f1-locals0))]
                  (loop [i 0]
                    (if (< i n)
                      (do (if (= i 1) nil (f6-fwd-walk (form-nth form i) kl ns uns)) (recur (+ i 1)))
                      nil))))))
          nil)))
    nil))
(defn auto-walk-eligible? [form scope ns opts]
  (if (if (form-list? form) true (form-vector? form))
    (if (nil? (vs.analyzer-scope/sc-parent scope))
      (if (opt-allow-unresolved opts)
        (if (string-starts-with? (vs.analyzer-scope/nsc-name ns) "vs.")
          false
          ;; F1: every root-scope defn of a program namespace is noted (its verdict), walked form or not, busy or not —
          ;; a top-level do's defns and arm 1's generated defns reach here as root-scope forms while the walk is busy
          ;; F5: the same noting, one level up — agg-note-def! keeps the def FORM (recognition needs the step's body);
          ;; agg-shift-root! notes a declare's (def x) and an (ns …) form as meaning shifts (agg-shifts)
          ;; F6 FWD: the same forms feed the def-elision edge record (f6-fwd-note-form!);
          ;; recording precedes the form's sites and its walk, busy or not, like the noting
          (do
            (f1-note-def! form ns)
            (agg-note-def! form ns)
            (agg-shift-root! form ns)
            (agg-census-root! form ns)
            (f6-fwd-note-form! form ns)
            (if @auto-walk-busy
              false
              (if (or (auto-walk-has? form) (if (f1-on?) (f1-has? form) false)
                      (if (f5-on?) (agg-has? form) false))
                (not (auto-walk-off? ns))
                false))))
        false)
      false)
    false))
;; Dispatch in auto-walk-analyze, as merged for pair 3 — PAIR-3 RULING PENDING
;; (PAIR3-PREP-REPORT carries both candidate texts + the evidence): FWD edge
;; recording ran in auto-walk-eligible? above, before this def, under either
;; order (C-11 slot 1); then the AGG arm first (L-AGG: F1's fused emission
;; destroys the P1 spelling, so agg lowers over the source form and stamps its
;; sites no-fuse), then F1 (its remaining sites as the author wrote them), then
;; the ->> / -> walk when the form holds an arrow. C-11's written order (the
;; L-HOOKFWD text) puts the agg arm LAST, after F1 and the arrow walk; the
;; finisher rules at pair-3 assembly and this comment is corrected to match.
;; the with-redefs / with-redefs-fn binders of a root form, marked (mark-redef-vars!) BEFORE the form's walk: the mark
;; was written as the with-redefs form is ANALYZED (vs-analyze-macro-call, vs-analyze-list-tail), after F1 gated the
;; sites of the same root form — a site whose step calls a name the same form with-redefs'd fused with the name's noted
;; verdict. (The shipped pin, o-redefs, passed only because the binding VECTOR's symbols read as locals of the walk,
;; f1-form-locals' :else arm; a with-redefs-fn's MAP binder has no such accident.) C2 (2026-11-09, STATUS entry 5 C),
;; MEASURED on bfbf1d2b221250a6: (with-redefs-fn {#'rstep3 (fn [x] (print "r" x "") x)} (fn [] (… (reduce F 0 (map
;; #(rstep3 %) s))))) answered "r 1 F 1 r 2 F 2 r 3 F 3 ". Marking is idempotent (nsc-add-def!), and a call analyzed with
;; the mark reads its var — the same value when nothing rebinds it. It runs when F1 is on (auto-walk-analyze); its
;; marks reach F5's splice as meaning shifts (mark-redef-vars! notes a name's first mark in agg-shifts) before agg-walk-top
;; reads them. Under VS_F1=0 it does not run: a mark sends every later call of the name through its var (redef-call-form),
;; D61's wrong answers for a variadic defn, and no stage is "pure" there (f1-note-def! notes no verdict), so nothing is
;; spliced (the fix review, 2026-11-10). quote, clojure.core/syntax-quote and comment are skipped (agg-quoted-head?).
(defn f1-premark-redefs! [x ns]
  (if (form-list? x)
    (let [n (form-count x)
          h (if (> n 1) (form-nth x 0) nil)
          hn (if (if (nil? h) false (reader-symbol? h)) (if (nil? (reader-symbol-ns h)) (reader-symbol-name h) "") "")]
      ;; quote, syntax-quote and comment hold data, never a with-redefs that runs (agg-quoted-head?): marking inside them
      ;; sent every later call of the named defn through var-get (the fix review, 2026-11-10: D61's wrong answers)
      (if (agg-quoted-head? h)
        nil
        (do
          (if (= hn "with-redefs")
            (if (form-vector? (form-nth x 1))
              (let [b (form-nth x 1)
                    nb (form-count b)]
                (loop [i 0]
                  (if (< i nb)
                    (do (if (reader-symbol? (form-nth b i))
                          (mark-redef-vars! ns (make-list (accumulator-2 (reader-symbol "var") (form-nth b i))))
                          nil)
                        (recur (+ i 2)))
                    nil)))
              nil)
            (if (= hn "with-redefs-fn")
              (mark-redef-vars! ns (form-nth x 1))
              nil))
          (loop [i 0] (if (< i n) (do (f1-premark-redefs! (form-nth x i) ns) (recur (+ i 1))) nil)))))
    (if (or (form-vector? x) (form-map? x) (form-set? x))
      (let [n (form-count x)] (loop [i 0] (if (< i n) (do (f1-premark-redefs! (form-nth x i) ns) (recur (+ i 1))) nil)))
      nil)))
(defn auto-walk-analyze [form scope ns opts]
  (let [_ (reset! auto-walk-busy true)
        f5w (if (f5-on?) (agg-has? form) false)
        ;; F1's premark only. Premarking under VS_F1=0 (the fix agent's `(or (f1-on?) f5w)`) rerouted a with-redefs'd
        ;; name's EARLIER calls in the root form through var-get — D61's wrong answers for a variadic defn (the fix
        ;; review, 2026-11-10, verified on 756da5f9). With F1 off, agg-walk-shifts refuses the root form's splices instead.
        _ (if (f1-on?) (f1-premark-redefs! form ns) nil)
        tn (f1-top-name form)
        _ (reset! f1-walk-q
                  (if (nil? tn)
                    nil
                    (str (vs.analyzer-scope/nsc-name ns) "/" tn)))
        f5 (if f5w (agg-walk-top form ns) form)
        f1 (if (if (f1-on?) (f1-has? f5) false) (f1-walk-top f5 ns) f5)
        w (if (auto-walk-has? f1) (vs.macros/auto-walk-form f1 true) f1)
        r (vs-analyze w scope ns opts)]
    (reset! auto-walk-busy false)
    (reset! f1-walk-q nil)
    r))

;; vs-analyze — the .vs analyze entry. Literal kinds (via
;; vs-analyze-literal, which screens symbols out FIRST because they are
;; tag-prefixed strings) → symbol → list / vector / map / set, each
;; wrapped in vs-with-loc. A nil from vs-analyze-symbol (unresolved + not
;; allowed) and any non-collection fall-through become vs-unported-throw.
(defn vs-analyze [form scope ns opts]
  (let [wm (lit-meta-wrap form ns)
        lit (if wm nil (vs-analyze-literal form scope ns opts))]
    (cond
      wm (vs-analyze wm scope ns opts)
      ;; THE WHOLE-PROGRAM HOOK (above): a top-level form of a program unit, walked once before it is analyzed
      ;; ROW v2 + DEFER: a root form that defines, names as its aware reader, or may read a deferred file var
      (rd-hook? form scope ns opts) (rd-analyze scope ns opts)
      (auto-walk-eligible? form scope ns opts) (auto-walk-analyze form scope ns opts)
      ;; the literal ctor takes no opts, so wrap in vs-with-loc (loc=nil,
      ;; as the symbol arm below) so the def-context structPath/defName ride
      ;; the aux side table — inert for non-def literals (opts._structPath /
      ;; _defName nil ⇒ no setProp). When the analyzer runs as wasm the
      ;; setProp write survives via the __anodeOff mutate-through.
      ;;
      lit (vs-with-loc lit nil opts)
      (reader-symbol? form)
        (let [sn (vs-analyze-symbol form scope ns opts)]
          (if sn
            (vs-with-loc sn nil opts)
            (vs-unported-throw form)))
      (form-list? form)
        (vs-with-loc (vs-analyze-list form scope ns opts) (__vs-extractLoc form) opts)
      (form-vector? form)
        (vs-with-loc (vs-analyze-vector form scope ns opts) (__vs-extractLoc form) opts)
      (form-map? form)
        (vs-with-loc (vs-analyze-map form scope ns opts) (__vs-extractLoc form) opts)
      (form-set? form)
        (vs-with-loc (vs-analyze-set form scope ns opts) (__vs-extractLoc form) opts)
      :else
        (vs-unported-throw form))))

;; ── vs-analyze-children / vs-analyze-child / vs-analyze-all ───────────
;; The recursion keystone: native .vs fns, so that when they co-reside in
;; a wic cluster with vs-analyze, the analyze recursion is INTRA-MODULE
;; (a direct `call <funcidx>` to the vs-analyze sibling, not a host
;; call). The per-call recursion goes through vs-analyze (the sibling),
;; which keeps the analyze primitives out of the cluster's host-call set.
;;
;; SEMANTICS:
;;   analyzeChildren = coll.slice(startIdx).map((f,i) =>
;;       analyze(f, scope, ns, useChildOpts ? childOpts(opts, i+startIdx) : opts))
;;   analyzeChild    = analyze(form, scope, ns, childOpts(opts, i))
;;   analyzeAll      = forms.map(f => analyze(f, scope, ns, opts)) — a fn body's: every f but the last a
;;                     statement, through vs-stmt (the statement swap!, before vs-body)
;;
;; CHILDREN RESULT: built as a slab 'vec ' FORM block by the native list
;; producer (form-vec → vs.analyzer-scope/form-vec-from-acc over the
;; analyzed-child offsets), so the result offset STAYS on the wasm stack
;; and never crosses tv/fv when the consumer (mkDo/mkRecur/mkCall) is
;; also a native sibling arm. The accumulator + index loop are owned in
;; .vs (the vs-analyze-vector shape); only the form read (polymorphic-nth /
;; polymorphic-count) rides primitives.
(defn vs-analyze-children [coll scope ns opts startidx usechildopts]
  (let [n (polymorphic-count coll)
        acc (reader-accum-new)]
    (loop [i startidx]
      (if (< i n)
        (let [co (if usechildopts (vs-child-opts opts i) opts)
              child (vs-analyze (polymorphic-nth coll i) scope ns co)]
          (reader-accum-push acc child)
          (recur (+ i 1)))
        (form-vec acc)))))

(defn vs-analyze-child [form scope ns opts i]
  (vs-analyze form scope ns (vs-child-opts opts i)))

;; a fn arity's body (vs-fn-arity, its one caller): every form but the last is a statement (vs-stmt)
(defn vs-analyze-all [forms scope ns opts]
  (let [n (polymorphic-count forms)
        acc (reader-accum-new)
        t @rtail]
    (loop [i 0]
      (if (< i n)
        (let [f (polymorphic-nth forms i)]
          (reset! rtail (if (< i (- n 1)) false t))   ;; a statement is no recur tail
          (reader-accum-push acc (vs-analyze (if (< i (- n 1)) (vs-stmt f scope ns) f) scope ns opts))
          (recur (+ i 1)))
        (do (reset! rtail t) (form-vec acc))))))

;; ══ REGION 8 — WIT/WASM binding synthesis (ns :wit / :wasm) ══════════
;; The (ns … :wit "…" / :wasm …) binding synthesizer. Like REGION 1-6 each
;; .vs body OWNS the control flow / dispatch / iteration; the WIT sig +
;; type objects are read through interop (.-kind / .-name / .-params / …)
;; and the reader-form constructors (mkList / mkVec / symFn) are PASSED IN
;; as args, so these need almost no primitives. _WIT_PRIMITIVES
;; membership and the reader keyword/list/map ctors ride `__vs-*`
;; primitives. These ops are not on the common analyze path (most
;; namespaces carry no :wit form).

;; ── primitive read/write/size selectors (pure) ──────────────────────
(defn vs-prim-read-fn [prim-name]
  (cond
    (or (= prim-name "u32") (= prim-name "u8") (= prim-name "u16")
        (= prim-name "bool") (= prim-name "char")) "wasm-memory-read-u32"
    (or (= prim-name "s32") (= prim-name "s8") (= prim-name "s16")) "wasm-memory-read-s32"
    (= prim-name "f64") "wasm-memory-read-f64"
    (= prim-name "f32") "wasm-memory-read-f32"   ;; 4 bytes (it was read as an f64: 8)
    :else "wasm-memory-read-u32"))

(defn vs-prim-write-fn [prim-name]
  (cond
    (or (= prim-name "u32") (= prim-name "u8") (= prim-name "u16")
        (= prim-name "bool") (= prim-name "char")) "wasm-memory-write-u32"
    (or (= prim-name "s32") (= prim-name "s8") (= prim-name "s16")) "wasm-memory-write-s32"
    (= prim-name "f64") "wasm-memory-write-f64"
    (= prim-name "f32") "wasm-memory-write-f32"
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
  (and t (= (wit-kind t) "prim") (wit-primitive? (wit-name t))))

(defn vs-is-wit-string [t]
  (and t (= (wit-kind t) "prim") (= (wit-name t) "string")))

(defn vs-is-wit-numeric-list [t]
  (if (or (not t) (not (= (wit-kind t) "list")))
    false
    (let [it (wit-item t)]
      (if (or (not it) (not (= (wit-kind it) "prim")))
        false
        (let [nm (wit-name it)]
          (or (= nm "u32") (= nm "s32") (= nm "f64")))))))

;; ── unsupported-signature diagnostics ───────────────────────────────
(defn vs-wit-type-unsupported [t]
  (cond
    (not t) nil
    (and (= (wit-kind t) "prim") (wit-primitive? (wit-name t))) nil
    (and (= (wit-kind t) "prim") (= (wit-name t) "string")) "string (follow-up)"
    (= (wit-kind t) "list")   "list<T> (follow-up)"
    (= (wit-kind t) "option") "option<T> (follow-up)"
    (= (wit-kind t) "result") "result<T, E> (follow-up)"
    (= (wit-kind t) "tuple")  "tuple (follow-up)"
    (= (wit-kind t) "ref")    (str "user-defined type \"" (wit-name t) "\" (follow-up)")
    :else                   (str "unsupported type kind \"" (wit-kind t) "\"")))

(defn vs-wit-sig-unsupported [f]
  (let [params (wit-params f)
        n (form-count params)]
    (loop [i 0]
      (if (< i n)
        (let [p (form-nth params i)
              why (vs-wit-type-unsupported (wit-type p))]
          (if why
            (str "param " (wit-name p) ": " why)
            (recur (+ i 1))))
        (let [r (wit-result f)]
          (if r
            (let [why (vs-wit-type-unsupported r)]
              (if why (str "result: " why) nil))
            nil))))))

;; ── trivial passthroughs / keyword ──────────────────────────────────
;; the mem-opts form is handed back verbatim (the analyzer handles map
;; literals); the two ctor args are unused, kept for a uniform arity.
(defn vs-mem-opts-to-map [mk-list mk-vec mem-form]
  mem-form)

(defn vs-kw [text]
  (let [nm (if (string-starts-with? text ":") (substring-from text 1) text)]
    (reader-keyword nm)))

;; ── synth form-builders (mkList/mkVec/symFn are the call's args) ─────
;; `accumulator-1..7` build the positional record mkList/mkVec consume
;; (both ctors resolve the handle); `__vs-jsConcat` appends the variadic
;; `…params` tail (it resolves both sides). Each body produces the reader
;; form the synthesizer emits, node-for-node.
;;

;; primitive params → (defn NAME [a0 …] (wasm-call INST "NAME" a0 …))
(defn vs-synth-primitive-fn [mk-list mk-vec sym-fn f inst-getter]
  (let [nparams (form-count (wit-params f))
        params (reader-accum-new)
        _ (loop [i 0]
            (when (< i nparams)
              (accumulator-push params (sym-fn (str "a" i)))
              (recur (+ i 1))))
        body (mk-list (__vs-jsConcat
                        (accumulator-3 (sym-fn "wasm-call") inst-getter (wit-name f))
                        params))]
    (mk-list (accumulator-4 (sym-fn "defn") (sym-fn (wit-name f)) (mk-vec params) body))))

;; list<T>-in → primitive: write the array to scratch, then wasm-call.
(defn vs-synth-list-in-fn [mk-list mk-vec sym-fn f inst-getter item-type]
  (let [a0 (sym-fn "a0") inst (sym-fn "_inst") mem (sym-fn "_mem")
        in-ptr (sym-fn "_inPtr") in-cnt (sym-fn "_inCnt")
        write-fn (vs-list-write-fn item-type)
        binds (mk-vec (accumulator-concat (accumulator-7 inst inst-getter mem (mk-list (accumulator-2 (sym-fn "wasm-memory-of") inst)) in-ptr 1024 in-cnt) (accumulator-1 (mk-list (accumulator-4 (sym-fn write-fn) mem in-ptr a0)))))
        body (mk-list (accumulator-3 (sym-fn "let") binds (mk-list (accumulator-5 (sym-fn "wasm-call") inst (wit-name f) in-ptr in-cnt))))]
    (mk-list (accumulator-4 (sym-fn "defn") (sym-fn (wit-name f)) (mk-vec (accumulator-1 a0)) body))))

;; primitive → list<T>-out: wasm-call writes the array to scratch, then read.
(defn vs-synth-list-out-fn [mk-list mk-vec sym-fn f inst-getter item-type]
  (let [a0 (sym-fn "a0") inst (sym-fn "_inst") mem (sym-fn "_mem")
        out-ptr (sym-fn "_outPtr") out-cnt (sym-fn "_outCnt")
        read-fn (vs-list-read-fn item-type)
        binds (mk-vec (accumulator-concat (accumulator-7 inst inst-getter mem (mk-list (accumulator-2 (sym-fn "wasm-memory-of") inst)) out-ptr 1024 out-cnt) (accumulator-1 (mk-list (accumulator-5 (sym-fn "wasm-call") inst (wit-name f) a0 out-ptr)))))
        body (mk-list (accumulator-3 (sym-fn "let") binds (mk-list (accumulator-4 (sym-fn read-fn) mem out-ptr out-cnt))))]
    (mk-list (accumulator-4 (sym-fn "defn") (sym-fn (wit-name f)) (mk-vec (accumulator-1 a0)) body))))

;; string-in / string-out marshaling through scratch memory.
(defn vs-synth-string-fn [mk-list mk-vec sym-fn f inst-getter wm]
  (let [a0 (sym-fn "a0") inst (sym-fn "_inst") mem (sym-fn "_mem")
        in-ptr (sym-fn "_inPtr") in-len (sym-fn "_inLen")
        out-ptr (sym-fn "_outPtr") out-len (sym-fn "_outLen")
        binds (mk-vec (accumulator-concat (accumulator-7 inst inst-getter mem (mk-list (accumulator-2 (sym-fn "wasm-memory-of") inst)) in-ptr 1024 in-len) (accumulator-5 (mk-list (accumulator-4 (sym-fn "wasm-memory-encode-utf8") mem in-ptr a0)) out-ptr (mk-list (accumulator-4 (sym-fn "+") in-ptr in-len 16)) out-len (mk-list (accumulator-6 (sym-fn "wasm-call") inst (wit-name f) in-ptr in-len out-ptr)))))
        body (mk-list (accumulator-3 (sym-fn "let") binds (mk-list (accumulator-4 (sym-fn "wasm-memory-decode-utf8") mem out-ptr out-len))))]
    (mk-list (accumulator-4 (sym-fn "defn") (sym-fn (wit-name f)) (mk-vec (accumulator-1 a0)) body))))

;; reader-map — a MAP form of flat k v items: the reader's own ctor (ground row
;; mm1), as `make-list` / `make-vector` serve the list and vector forms. MEASURED
;; before (revive-2026-10-04.md row 12): no body and no builder row — every
;; `result<…>` arm and the record companions tripped `vs.analyzer/reader-map`.
(defn reader-map [flat] (vs.reader-host/makeMap flat))

;; reader-map builder: pairs is a JS array of [stringKey value] pairs;
;; the key is keyword-ified, the value passed through.
(defn vs-kw-map [mk-list mk-vec pairs]
  (let [flat (reader-accum-new)
        n (form-count pairs)]
    (loop [i 0]
      (when (< i n)
        (let [pair (form-nth pairs i)]
          (accumulator-push flat (vs-kw (form-nth pair 0)))
          (accumulator-push flat (form-nth pair 1)))
        (recur (+ i 1))))
    (reader-map flat)))

;; option<P> result, primitive params: scratch out-ptr, disc 0 => nil.
(defn vs-synth-option-prim-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (form-count (wit-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (accumulator-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem") out-ptr (sym-fn "_outPtr")
        u (sym-fn "_") disc (sym-fn "_disc")
        read-fn (vs-prim-read-fn (wit-inner-type shape))
        call-form (mk-list (__vs-jsConcat (accumulator-3 (sym-fn "wasm-call") inst (wit-name f))
                                          (__vs-jsConcat params (accumulator-1 out-ptr))))
        binds (mk-vec (accumulator-concat (accumulator-7 inst inst-getter mem (mk-list (accumulator-2 (sym-fn "wasm-memory-of") inst)) out-ptr 1024 u) (accumulator-3 call-form disc (mk-list (accumulator-3 (sym-fn "wasm-memory-read-s32") mem out-ptr)))))
        if-form (mk-list (accumulator-4 (sym-fn "if") (mk-list (accumulator-3 (sym-fn "=") disc 0)) nil (mk-list (accumulator-3 (sym-fn read-fn) mem (mk-list (accumulator-3 (sym-fn "+") out-ptr 8))))))
        body (mk-list (accumulator-3 (sym-fn "let") binds if-form))]
    (mk-list (accumulator-4 (sym-fn "defn") (sym-fn (wit-name f)) (mk-vec params) body))))

;; option<string> result, single string param.
(defn vs-synth-option-string-fn [mk-list mk-vec sym-fn f inst-getter]
  (let [a0 (sym-fn "a0") inst (sym-fn "_inst") mem (sym-fn "_mem")
        in-ptr (sym-fn "_inPtr") in-len (sym-fn "_inLen") out-ptr (sym-fn "_outPtr")
        u (sym-fn "_") disc (sym-fn "_disc") str-len (sym-fn "_strLen")
        binds (mk-vec (accumulator-concat (accumulator-concat (accumulator-7 inst inst-getter mem (mk-list (accumulator-2 (sym-fn "wasm-memory-of") inst)) in-ptr 1024 in-len) (accumulator-7 (mk-list (accumulator-4 (sym-fn "wasm-memory-encode-utf8") mem in-ptr a0)) out-ptr (mk-list (accumulator-4 (sym-fn "+") in-ptr in-len 16)) u (mk-list (accumulator-6 (sym-fn "wasm-call") inst (wit-name f) in-ptr in-len out-ptr)) disc (mk-list (accumulator-3 (sym-fn "wasm-memory-read-s32") mem out-ptr)))) (accumulator-2 str-len (mk-list (accumulator-3 (sym-fn "wasm-memory-read-s32") mem (mk-list (accumulator-3 (sym-fn "+") out-ptr 4)))))))
        if-form (mk-list (accumulator-4 (sym-fn "if") (mk-list (accumulator-3 (sym-fn "=") disc 0)) nil (mk-list (accumulator-4 (sym-fn "wasm-memory-decode-utf8") mem (mk-list (accumulator-3 (sym-fn "+") out-ptr 8)) str-len))))
        body (mk-list (accumulator-3 (sym-fn "let") binds if-form))]
    (mk-list (accumulator-4 (sym-fn "defn") (sym-fn (wit-name f)) (mk-vec (accumulator-1 a0)) body))))

;; result<P,Q> primitive: disc 1 => ok read; else (throw (ex-info …)).
(defn vs-synth-result-prim-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (form-count (wit-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (accumulator-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem") out-ptr (sym-fn "_outPtr")
        u (sym-fn "_") disc (sym-fn "_disc")
        ok-read (vs-prim-read-fn (wit-ok-type shape))
        err-read (vs-prim-read-fn (wit-error-type shape))
        call-form (mk-list (__vs-jsConcat (accumulator-3 (sym-fn "wasm-call") inst (wit-name f))
                                          (__vs-jsConcat params (accumulator-1 out-ptr))))
        value-pos (mk-list (accumulator-3 (sym-fn "+") out-ptr 8))
        ok-branch (mk-list (accumulator-3 (sym-fn ok-read) mem value-pos))
        err-payload (mk-list (accumulator-3 (sym-fn err-read) mem value-pos))
        err-map (vs-kw-map mk-list mk-vec
                  (accumulator-2 (accumulator-2 ":tag" (vs-kw ":err")) (accumulator-2 ":payload" err-payload)))
        err-branch (mk-list (accumulator-2 (sym-fn "throw") (mk-list (accumulator-3 (sym-fn "ex-info") "wit error" err-map))))
        if-form (mk-list (accumulator-4 (sym-fn "if") (mk-list (accumulator-3 (sym-fn "=") disc 1)) ok-branch err-branch))
        binds (mk-vec (accumulator-concat (accumulator-7 inst inst-getter mem (mk-list (accumulator-2 (sym-fn "wasm-memory-of") inst)) out-ptr 1024 u) (accumulator-3 call-form disc (mk-list (accumulator-3 (sym-fn "wasm-memory-read-s32") mem out-ptr)))))
        body (mk-list (accumulator-3 (sym-fn "let") binds if-form))]
    (mk-list (accumulator-4 (sym-fn "defn") (sym-fn (wit-name f)) (mk-vec params) body))))

;; result<string,string> single string param.
(defn vs-synth-result-string-fn [mk-list mk-vec sym-fn f inst-getter wm]
  (let [a0 (sym-fn "a0") inst (sym-fn "_inst") mem (sym-fn "_mem")
        in-ptr (sym-fn "_inPtr") in-len (sym-fn "_inLen") out-ptr (sym-fn "_outPtr")
        u (sym-fn "_") disc (sym-fn "_disc") str-len (sym-fn "_strLen") payload (sym-fn "_payload")
        binds (mk-vec (accumulator-concat (accumulator-concat (accumulator-7 inst inst-getter mem (mk-list (accumulator-2 (sym-fn "wasm-memory-of") inst)) in-ptr 1024 in-len) (accumulator-7 (mk-list (accumulator-4 (sym-fn "wasm-memory-encode-utf8") mem in-ptr a0)) out-ptr (mk-list (accumulator-4 (sym-fn "+") in-ptr in-len 16)) u (mk-list (accumulator-6 (sym-fn "wasm-call") inst (wit-name f) in-ptr in-len out-ptr)) disc (mk-list (accumulator-3 (sym-fn "wasm-memory-read-s32") mem out-ptr)))) (accumulator-4 str-len (mk-list (accumulator-3 (sym-fn "wasm-memory-read-s32") mem (mk-list (accumulator-3 (sym-fn "+") out-ptr 4)))) payload (mk-list (accumulator-4 (sym-fn "wasm-memory-decode-utf8") mem (mk-list (accumulator-3 (sym-fn "+") out-ptr 8)) str-len)))))
        err-map (vs-kw-map mk-list mk-vec
                  (accumulator-2 (accumulator-2 ":tag" (vs-kw ":err")) (accumulator-2 ":payload" payload)))
        err-branch (mk-list (accumulator-2 (sym-fn "throw") (mk-list (accumulator-3 (sym-fn "ex-info") "wit error" err-map))))
        if-form (mk-list (accumulator-4 (sym-fn "if") (mk-list (accumulator-3 (sym-fn "=") disc 1)) payload err-branch))
        body (mk-list (accumulator-3 (sym-fn "let") binds if-form))]
    (mk-list (accumulator-4 (sym-fn "defn") (sym-fn (wit-name f)) (mk-vec (accumulator-1 a0)) body))))

;; tuple<P,…> result, primitive items lifted to a vector (natural align).
(defn vs-synth-tuple-prim-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (form-count (wit-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (accumulator-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem") out-ptr (sym-fn "_outPtr") u (sym-fn "_")
        call-form (mk-list (__vs-jsConcat (accumulator-3 (sym-fn "wasm-call") inst (wit-name f))
                                          (__vs-jsConcat params (accumulator-1 out-ptr))))
        binds (mk-vec (accumulator-concat (accumulator-7 inst inst-getter mem (mk-list (accumulator-2 (sym-fn "wasm-memory-of") inst)) out-ptr 1024 u) (accumulator-1 call-form)))
        items (wit-items shape)
        nitems (form-count items)
        field-reads (reader-accum-new)
        _2 (loop [i 0 off 0]
             (when (< i nitems)
               (let [tname (form-nth items i)
                     sz (vs-prim-size tname)
                     off2 (align-up off sz)
                     read-fn (vs-prim-read-fn tname)]
                 (accumulator-push field-reads
                   (mk-list (accumulator-3 (sym-fn read-fn) mem (mk-list (accumulator-3 (sym-fn "+") out-ptr off2)))))
                 (recur (+ i 1) (+ off2 sz)))))
        tuple-vec (mk-vec field-reads)
        body (mk-list (accumulator-3 (sym-fn "let") binds tuple-vec))]
    (mk-list (accumulator-4 (sym-fn "defn") (sym-fn (wit-name f)) (mk-vec params) body))))

;; ── keyword/enum/flags lowering & lifting (pure VS-side) ────────────
;; enum keyword <-> i32 tag, flags set <-> i32 bitmask, prim pass-through.
;; The if-chains are folded bottom-up (enum iterates members backward;
;; flags forward).
(defn vs-kw-lower-form [mk-list mk-vec sym-fn val-sym spec]
  (let [kind (wit-kind spec)]
    (cond
      (or (= kind "prim") (= kind "void")) val-sym
      (= kind "enum")
        (let [members (wit-members spec)
              nmem (form-count members)]
          (loop [i (- nmem 1)
                 chain (mk-list (accumulator-2 (sym-fn "throw") (mk-list (accumulator-2 (sym-fn "js/Error.") (str "enum " (wit-name spec) ": invalid keyword")))))]
            (if (>= i 0)
              (recur (- i 1)
                (mk-list (accumulator-4 (sym-fn "if") (mk-list (accumulator-3 (sym-fn "=") val-sym (vs-kw (str ":" (form-nth members i))))) i chain)))
              chain)))
      (= kind "flags")
        (let [members (wit-members spec)
              nmem (form-count members)]
          (loop [i 0 acc 0]
            (if (< i nmem)
              (let [bit (shift-left-i32 1 i)]
                (recur (+ i 1)
                  (mk-list (accumulator-4 (sym-fn "if") (mk-list (accumulator-3 (sym-fn "contains?") val-sym (vs-kw (str ":" (form-nth members i))))) (mk-list (accumulator-3 (sym-fn "bit-or") acc bit)) acc))))
              acc)))
      :else val-sym)))

(defn vs-kw-lift-form [mk-list mk-vec sym-fn ret-sym spec]
  (let [kind (wit-kind spec)]
    (cond
      (= kind "prim") ret-sym
      (= kind "void") nil
      (= kind "enum")
        (let [members (wit-members spec)
              nmem (form-count members)]
          (loop [i (- nmem 1)
                 chain (mk-list (accumulator-2 (sym-fn "throw") (mk-list (accumulator-2 (sym-fn "js/Error.") (str "enum " (wit-name spec) ": invalid tag")))))]
            (if (>= i 0)
              (recur (- i 1)
                (mk-list (accumulator-4 (sym-fn "if") (mk-list (accumulator-3 (sym-fn "=") ret-sym i)) (vs-kw (str ":" (form-nth members i))) chain)))
              chain)))
      (= kind "flags")
        (let [members (wit-members spec)
              nmem (form-count members)]
          (loop [i 0 acc (mk-list (accumulator-1 (sym-fn "hash-set")))]
            (if (< i nmem)
              (let [bit (shift-left-i32 1 i)]
                (recur (+ i 1)
                  (mk-list (accumulator-4 (sym-fn "if") (mk-list (accumulator-2 (sym-fn "not") (mk-list (accumulator-2 (sym-fn "zero?") (mk-list (accumulator-3 (sym-fn "bit-and") ret-sym bit)))))) (mk-list (accumulator-3 (sym-fn "conj") acc (vs-kw (str ":" (form-nth members i))))) acc))))
              acc)))
      :else ret-sym)))

;; kw-prim: lower each param (kw/enum/flags->i32), wasm-call, lift the result.
(defn vs-synth-kw-prim-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (form-count (wit-params f))
        params (reader-accum-new)
        lowered (reader-accum-new)
        _ (loop [i 0]
            (when (< i nparams)
              (accumulator-push params (sym-fn (str "a" i)))
              (accumulator-push lowered (sym-fn (str "_lo" i)))
              (recur (+ i 1))))
        inst (sym-fn "_inst") ret (sym-fn "_ret")
        param-specs (wit-param-specs shape)
        let-bindings (reader-accum-new)
        _2 (do (accumulator-push let-bindings inst) (accumulator-push let-bindings inst-getter))
        _3 (loop [i 0]
             (when (< i nparams)
               (accumulator-push let-bindings (form-nth lowered i))
               (accumulator-push let-bindings (vs-kw-lower-form mk-list mk-vec sym-fn
                                         (form-nth params i) (form-nth param-specs i)))
               (recur (+ i 1))))
        call-form (mk-list (__vs-jsConcat (accumulator-3 (sym-fn "wasm-call") inst (wit-name f)) lowered))
        _4 (do (accumulator-push let-bindings ret) (accumulator-push let-bindings call-form))
        lifted-ret (vs-kw-lift-form mk-list mk-vec sym-fn ret (wit-result-spec shape))
        body (mk-list (accumulator-3 (sym-fn "let") (mk-vec let-bindings) lifted-ret))]
    (mk-list (accumulator-4 (sym-fn "defn") (sym-fn (wit-name f)) (mk-vec params) body))))

;; ── type classifiers (return plain {kind …} descriptors) + helpers ──
(defn vs-type-defs-by-name [iface]
  (let [types (if (nil? iface) nil (wit-types iface))]
    (if (nil? types) (reader-accum-new) types)))

(defn vs-record-layout [td]
  (let [fields-arr (wit-fields td)
        nf (form-count fields-arr)
        out-fields (reader-accum-new)]
    (loop [i 0 off 0]
      (if (< i nf)
        (let [fld (form-nth fields-arr i)
              tname (wit-name (wit-type fld))
              sz (vs-prim-size tname)
              off2 (align-up off sz)]
          (accumulator-push out-fields (accumulator-5 "lfield" (wit-name fld) tname off2 sz))
          (recur (+ i 1) (+ off2 sz)))
        (let [off3 (if (= off 0) 8 (align-up off 8))]
          (accumulator-4 "layout" nil out-fields off3))))))

(defn vs-classify-rec-param [t tdefs]
  (cond
    (not t) (accumulator-1 "void")
    (vs-is-wit-primitive t) (accumulator-2 "prim" (wit-name t))
    (= (wit-kind t) "ref")
      (let [td (type-def-find tdefs (wit-name t))]
        (if (and td (= (wit-kind td) "record")
                 (accumulator-every? (wit-fields td) (fn [fld] (vs-is-wit-primitive (wit-type fld)))))
          (accumulator-3 "record" (wit-name t) (vs-record-layout td))
          (accumulator-1 "other")))
    :else (accumulator-1 "other")))

(defn vs-classify-kw-param [t tdefs]
  (cond
    (not t) (accumulator-1 "void")
    (and (= (wit-kind t) "prim") (wit-primitive? (wit-name t))) (accumulator-2 "prim" (wit-name t))
    (= (wit-kind t) "ref")
      (let [td (type-def-find tdefs (wit-name t))]
        (cond
          (and td (= (wit-kind td) "enum"))  (accumulator-3 "enum" (wit-name t) (wit-members td))
          (and td (= (wit-kind td) "flags")) (accumulator-3 "flags" (wit-name t) (wit-members td))
          :else (accumulator-1 "other")))
    :else (accumulator-1 "other")))

(defn vs-classify-option-param [type-or-pair]
  (let [t (wit-type-or-bare type-or-pair)]
    (cond
      (not t) (accumulator-1 "void")
      (vs-is-wit-primitive t) (accumulator-2 "prim" (wit-name t))
      (and (= (wit-kind t) "option") (vs-is-wit-primitive (wit-inner t)))
        (accumulator-2 "option-prim" (wit-name (wit-inner t)))
      :else (accumulator-1 "other"))))

(defn vs-classify-result-param [type-or-pair]
  (let [t (wit-type-or-bare type-or-pair)]
    (cond
      (not t) (accumulator-1 "void")
      (vs-is-wit-primitive t) (accumulator-2 "prim" (wit-name t))
      (and (= (wit-kind t) "result")
           (wit-ok t) (vs-is-wit-primitive (wit-ok t))
           (wit-error-node t) (vs-is-wit-primitive (wit-error-node t)))
        (accumulator-3 "result-prim" (wit-name (wit-ok t)) (wit-name (wit-error-node t)))
      :else (accumulator-1 "other"))))

(defn vs-classify-variant-param [type-or-pair tdefs]
  (let [t (wit-type-or-bare type-or-pair)]
    (cond
      (not t) (accumulator-1 "void")
      (vs-is-wit-primitive t) (accumulator-2 "prim" (wit-name t))
      (= (wit-kind t) "ref")
        (let [td (type-def-find tdefs (wit-name t))]
          (if (and td (= (wit-kind td) "variant")
                   (accumulator-every? (wit-cases td)
                     (fn [c] (let [p (wit-payload c)]
                               (or (nil? p) (vs-is-wit-primitive p) (vs-is-wit-string p))))))
            (accumulator-3 "variant" (wit-name td)
              (accumulator-map (wit-cases td)
                        (fn [c] (let [p (wit-payload c)]
                                  (accumulator-3 "case" (wit-name c)
                                    (cond
                                                (nil? p) (accumulator-1 "void")
                                                (vs-is-wit-string p) (accumulator-1 "string")
                                                :else (accumulator-2 "prim" (wit-name p))))))))
            (accumulator-1 "other")))
      :else (accumulator-1 "other"))))

(defn vs-classify-tuple-param [type-or-pair]
  (let [t (wit-type-or-bare type-or-pair)]
    (cond
      (not t) (accumulator-1 "void")
      (vs-is-wit-primitive t) (accumulator-2 "prim" (wit-name t))
      (and (= (wit-kind t) "tuple") (not (nil? (wit-items t)))
           (accumulator-every? (wit-items t) (fn [it] (vs-is-wit-primitive it))))
        (let [items (wit-items t)
              nitems (form-count items)
              fields (reader-accum-new)]
          (loop [i 0 off 0]
            (if (< i nitems)
              (let [it (form-nth items i)
                    sz (vs-prim-size (wit-name it))
                    off2 (align-up off sz)]
                (accumulator-push fields (accumulator-5 "lfield" nil (wit-name it) off2 nil))
                (recur (+ i 1) (+ off2 sz)))
              (accumulator-3 "tuple-prim" (accumulator-map items (fn [x] (wit-name x)))
                (accumulator-4 "layout" nil fields off)))))
      :else (accumulator-1 "other"))))

(defn vs-bind-sig-arity [sig]
  (cond
    (js-number? sig) sig
    (or (not sig) (not (js-array? sig))) 0
    :else (let [n (form-count sig)]
            (loop [i 0]
              (if (< i n)
                (let [item (form-nth sig i)]
                  (if (and (reader-symbol? item) (= (reader-symbol-name item) "->"))
                    i
                    (recur (+ i 1))))
                n)))))

;; ══ the WIT signature classifier ═════════════════════════════════════
;; vs-classify-wit-sig has 17 return arms — 16 named shape kinds plus the
;; `unsupported` fallback. Arm ORDER is load-bearing (a signature can
;; satisfy two arms; the first wins):
;;   primitive-only · string-to-string · list-to-primitive ·
;;   primitive-to-list · option-prim · option-string · option-canon ·
;;   result-prim · result-canon · result-string · tuple-prim ·
;;   tuple-canon · kw-prim · record-prim · variant-result ·
;;   variant-canon · unsupported
;;
;; The option/result/tuple/kw/rec/variant spec arrays are computed
;; eagerly in the opening `let` so the arms stay expressions. Every
;; classifier they call is PURE and TOTAL (each guards its own shape
;; before touching a layout), so eager evaluation yields the same values
;; as computing them per arm — it only does more work on the
;; early-return paths. A form/shape parity battery compares the returned
;; descriptor for every fixture fn.

;; the shared canon test: every param spec lowerable, the result spec
;; lowerable, and at least one PARAM of the canon kind. Collapses the
;; four structurally identical guards (option/result/tuple/variant
;; -canon). Note kw-prim and record-prim do NOT use this — their
;; "has one" test includes the RESULT spec, so they stay inline.
(defn vs-wit-canon-ok [param-specs result-spec inner-kind]
  (let [lowerable (fn [s] (let [k (wit-kind s)]
                            (or (= k "prim") (= k inner-kind) (= k "void"))))]
    (and (accumulator-every? param-specs lowerable)
         (lowerable result-spec)
         (accumulator-some? param-specs (fn [s] (= (wit-kind s) inner-kind))))))

(defn vs-classify-wit-sig [f iface]
  (let [params (wit-params f)
        nparams (form-count params)
        result (wit-result f)
        p0t (if (> nparams 0) (wit-type (form-nth params 0)) nil)
        all-params-prim (accumulator-every? params (fn [p] (vs-is-wit-primitive (wit-type p))))
        tdefs (vs-type-defs-by-name iface)
        void-spec (accumulator-1 "void")
        opt-param-specs (accumulator-map params (fn [p] (vs-classify-option-param p)))
        opt-result-spec (if result (vs-classify-option-param result) void-spec)
        res-param-specs (accumulator-map params (fn [p] (vs-classify-result-param p)))
        res-result-spec (if result (vs-classify-result-param result) void-spec)
        tup-param-specs (accumulator-map params (fn [p] (vs-classify-tuple-param p)))
        tup-result-spec (if result (vs-classify-tuple-param result) void-spec)
        kw-param-specs (accumulator-map params (fn [p] (vs-classify-kw-param (wit-type p) tdefs)))
        kw-result-spec (if result (vs-classify-kw-param result tdefs) void-spec)
        rec-param-specs (accumulator-map params (fn [p] (vs-classify-rec-param (wit-type p) tdefs)))
        rec-result-spec (if result (vs-classify-rec-param result tdefs) void-spec)
        var-param-specs (accumulator-map params (fn [p] (vs-classify-variant-param p tdefs)))
        var-result-spec (if result (vs-classify-variant-param result tdefs) void-spec)
        ;; variant-result's type-def, resolved once; nil unless the result
        ;; is a ref to a variant whose every case payload is void/prim/string.
        vr-td (if (and result (= (wit-kind result) "ref") all-params-prim)
                (let [td (type-def-find tdefs (wit-name result))]
                  (if (and td (= (wit-kind td) "variant")
                           (accumulator-every? (wit-cases td)
                             (fn [c] (let [p (wit-payload c)]
                                       (or (nil? p) (vs-is-wit-primitive p) (vs-is-wit-string p))))))
                    td
                    nil))
                nil)]
    (cond
      ;; 1. every param and the result (if any) is a WIT primitive
      (and all-params-prim (or (not result) (vs-is-wit-primitive result)))
        (accumulator-1 "primitive-only")

      ;; 2. single string param, string result
      (and (= nparams 1) (vs-is-wit-string p0t) result (vs-is-wit-string result))
        (accumulator-1 "string-to-string")

      ;; 3. list<u32|s32|f64> -> primitive (aggregate/reduction)
      (and (= nparams 1) (vs-is-wit-numeric-list p0t) result (vs-is-wit-primitive result))
        (accumulator-2 "list-to-primitive" (wit-name (wit-item p0t)))

      ;; 4. primitive -> list<u32|s32|f64> (generator)
      (and (= nparams 1) (vs-is-wit-primitive p0t) result (vs-is-wit-numeric-list result))
        (accumulator-2 "primitive-to-list" (wit-name (wit-item result)))

      ;; 5. option<P> result with primitive P, primitive params
      (and result (= (wit-kind result) "option") (vs-is-wit-primitive (wit-inner result))
           all-params-prim)
        (accumulator-2 "option-prim" (wit-name (wit-inner result)))

      ;; 6. option<string> result, single string param
      (and result (= (wit-kind result) "option") (vs-is-wit-string (wit-inner result))
           (= nparams 1) (vs-is-wit-string p0t))
        (accumulator-1 "option-string")

      ;; 7. option-canon — >=1 option<prim> param, rest prim; result prim,
      ;;    option<prim>, or void
      (vs-wit-canon-ok opt-param-specs opt-result-spec "option-prim")
        (accumulator-3 "option-canon" opt-param-specs opt-result-spec)

      ;; 8. result<T,E> both primitive, primitive params
      (and result (= (wit-kind result) "result")
           (wit-ok result) (vs-is-wit-primitive (wit-ok result))
           (wit-error-node result) (vs-is-wit-primitive (wit-error-node result))
           all-params-prim)
        (accumulator-3 "result-prim" (wit-name (wit-ok result)) (wit-name (wit-error-node result)))

      ;; 9. result-canon — >=1 result<prim,prim> param
      (vs-wit-canon-ok res-param-specs res-result-spec "result-prim")
        (accumulator-3 "result-canon" res-param-specs res-result-spec)

      ;; 10. result<string,string>, single string param
      (and result (= (wit-kind result) "result")
           (wit-ok result) (vs-is-wit-string (wit-ok result))
           (wit-error-node result) (vs-is-wit-string (wit-error-node result))
           (= nparams 1) (vs-is-wit-string p0t))
        (accumulator-1 "result-string")

      ;; 11. tuple<P,Q,…> result with primitive items, primitive params
      (and result (= (wit-kind result) "tuple") (not (nil? (wit-items result)))
           (accumulator-every? (wit-items result) (fn [t] (vs-is-wit-primitive t)))
           all-params-prim)
        (accumulator-3 "tuple-prim" (accumulator-map (wit-items result) (fn [t] (wit-name t))) nil)

      ;; 12. tuple-canon — >=1 tuple<prim,…> param
      (vs-wit-canon-ok tup-param-specs tup-result-spec "tuple-prim")
        (accumulator-3 "tuple-canon" tup-param-specs tup-result-spec)

      ;; 13. kw-prim (enum-or-flags) — every param/result prim | enum-ref |
      ;;     flags-ref, at least one enum/flags ANYWHERE (params OR result)
      (let [lowerable (fn [s] (let [k (wit-kind s)]
                                (or (= k "prim") (= k "enum") (= k "flags") (= k "void"))))
            kw? (fn [s] (let [k (wit-kind s)] (or (= k "enum") (= k "flags"))))]
        (and (accumulator-every? kw-param-specs lowerable)
             (lowerable kw-result-spec)
             (accumulator-some? (__vs-jsConcat kw-param-specs (accumulator-1 kw-result-spec)) kw?)))
        (accumulator-3 "kw-prim" kw-param-specs kw-result-spec)

      ;; 14. record-prim — prim | record-ref-of-prim-fields, at least one
      ;;     record ANYWHERE (params OR result)
      (let [lowerable (fn [s] (let [k (wit-kind s)]
                                (or (= k "prim") (= k "record") (= k "void"))))]
        (and (accumulator-every? rec-param-specs lowerable)
             (lowerable rec-result-spec)
             (accumulator-some? (__vs-jsConcat rec-param-specs (accumulator-1 rec-result-spec))
                           (fn [s] (= (wit-kind s) "record")))))
        (accumulator-3 "record-prim" rec-param-specs rec-result-spec)

      ;; 15. variant-result — result is a ref to an all-void/prim/string-case
      ;;     variant, params all prim
      vr-td
        (accumulator-3 "variant-result" (wit-name vr-td)
          (accumulator-map (wit-cases vr-td)
                    (fn [c] (let [p (wit-payload c)]
                              (accumulator-3 "case" (wit-name c)
                                (cond
                                            (nil? p) (accumulator-1 "void")
                                            (vs-is-wit-string p) (accumulator-1 "string")
                                            :else (accumulator-2 "prim" (wit-name p))))))))

      ;; 16. variant-canon — >=1 variant param
      (vs-wit-canon-ok var-param-specs var-result-spec "variant")
        (accumulator-3 "variant-canon" var-param-specs var-result-spec)

      ;; 17. nothing matched — the diagnostic names the first offending
      ;;     param/result type, else the generic reason
      :else
        (accumulator-2 "unsupported" (let [w (vs-wit-sig-unsupported f)] (if w w "complex shape"))))))
;; ══ end WIT signature classifier ════════════════════════════════════

;; ── canon synthesizers (mixed prim + option/result/tuple params) ────
;; letBindings + callArgs are accumulators the loop pushes into;
;; scratchOff/writeIdx thread through the loop accumulators. Each
;; produces the synthesized fn form node-for-node.
(defn vs-synth-option-canon-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (form-count (wit-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (accumulator-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem")
        let-bindings (reader-accum-new)
        call-args (reader-accum-new)
        param-specs (wit-param-specs shape)
        _2 (do (accumulator-push let-bindings inst) (accumulator-push let-bindings inst-getter)
               (accumulator-push let-bindings mem)
               (accumulator-push let-bindings (mk-list (accumulator-2 (sym-fn "wasm-memory-of") inst))))
        scratch-end
        (loop [i 0 scratch-off 1024 write-idx 0]
          (if (>= i nparams)
            scratch-off
            (let [spec (form-nth param-specs i)
                  kind (wit-kind spec)]
              (cond
                (= kind "prim")
                  (do (accumulator-push call-args (form-nth params i))
                      (recur (+ i 1) scratch-off write-idx))
                (= kind "option-prim")
                  (let [ptr-sym (sym-fn (str "_p" i))
                        write-fn (vs-prim-write-fn (wit-inner-type spec))
                        write-none (mk-list (accumulator-4 (sym-fn "wasm-memory-write-s32") mem ptr-sym 0))
                        write-some-disc (mk-list (accumulator-4 (sym-fn "wasm-memory-write-s32") mem ptr-sym 1))
                        write-some-val (mk-list (accumulator-4 (sym-fn write-fn) mem (mk-list (accumulator-3 (sym-fn "+") ptr-sym 8)) (form-nth params i)))
                        branch (mk-list (accumulator-4 (sym-fn "if") (mk-list (accumulator-2 (sym-fn "nil?") (form-nth params i))) write-none (mk-list (accumulator-3 (sym-fn "do") write-some-disc write-some-val))))]
                    (accumulator-push let-bindings ptr-sym) (accumulator-push let-bindings scratch-off)
                    (accumulator-push let-bindings (sym-fn (str "_w" write-idx)))
                    (accumulator-push let-bindings branch)
                    (accumulator-push call-args ptr-sym)
                    (recur (+ i 1) (+ scratch-off 16) (+ write-idx 1)))
                :else (recur (+ i 1) scratch-off write-idx)))))
        rs (wit-result-spec shape)
        rs-kind (wit-kind rs)
        result-expr
        (cond
          (= rs-kind "option-prim")
            (let [out-ptr (sym-fn "_outPtr")
                  _ (do (accumulator-push let-bindings out-ptr) (accumulator-push let-bindings scratch-end)
                        (accumulator-push call-args out-ptr)
                        (accumulator-push let-bindings (sym-fn "_"))
                        (accumulator-push let-bindings (mk-list (__vs-jsConcat
                                                          (accumulator-3 (sym-fn "wasm-call") inst (wit-name f))
                                                          call-args))))
                  disc (sym-fn "_disc")
                  _2 (do (accumulator-push let-bindings disc)
                         (accumulator-push let-bindings (mk-list (accumulator-3 (sym-fn "wasm-memory-read-s32") mem out-ptr))))
                  read-fn (vs-prim-read-fn (wit-inner-type rs))]
              (mk-list (accumulator-4 (sym-fn "if") (mk-list (accumulator-3 (sym-fn "=") disc 0)) nil (mk-list (accumulator-3 (sym-fn read-fn) mem (mk-list (accumulator-3 (sym-fn "+") out-ptr 8)))))))
          (= rs-kind "prim")
            (mk-list (__vs-jsConcat (accumulator-3 (sym-fn "wasm-call") inst (wit-name f)) call-args))
          :else
            (do (accumulator-push let-bindings (sym-fn "_"))
                (accumulator-push let-bindings (mk-list (__vs-jsConcat
                                                   (accumulator-3 (sym-fn "wasm-call") inst (wit-name f))
                                                   call-args)))
                nil))
        body (mk-list (accumulator-3 (sym-fn "let") (mk-vec let-bindings) result-expr))]
    (mk-list (accumulator-4 (sym-fn "defn") (sym-fn (wit-name f)) (mk-vec params) body))))

;; tuple-canon — tuple<prim,…> params written packed to scratch (8-byte
;; padded between slots), tuple result lifted to a vector.
(defn vs-synth-tuple-canon-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (form-count (wit-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (accumulator-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem")
        let-bindings (reader-accum-new)
        call-args (reader-accum-new)
        param-specs (wit-param-specs shape)
        _2 (do (accumulator-push let-bindings inst) (accumulator-push let-bindings inst-getter)
               (accumulator-push let-bindings mem)
               (accumulator-push let-bindings (mk-list (accumulator-2 (sym-fn "wasm-memory-of") inst))))
        scratch-end
        (loop [i 0 scratch-off 1024 write-idx 0]
          (if (>= i nparams)
            scratch-off
            (let [spec (form-nth param-specs i) kind (wit-kind spec)]
              (cond
                (= kind "prim")
                  (do (accumulator-push call-args (form-nth params i)) (recur (+ i 1) scratch-off write-idx))
                (= kind "tuple-prim")
                  (let [ptr-sym (sym-fn (str "_p" i))
                        fields (wit-fields (wit-layout spec))
                        nfields (form-count fields)
                        _3 (do (accumulator-push let-bindings ptr-sym) (accumulator-push let-bindings scratch-off))
                        wi2 (loop [j 0 wi write-idx]
                              (if (< j nfields)
                                (let [fld (form-nth fields j)
                                      write-fn (vs-prim-write-fn (wit-type fld))
                                      addr (if (= (wit-offset fld) 0) ptr-sym
                                             (mk-list (accumulator-3 (sym-fn "+") ptr-sym (wit-offset fld))))
                                      elt (mk-list (accumulator-3 (sym-fn "nth") (form-nth params i) j))]
                                  (accumulator-push let-bindings (sym-fn (str "_w" wi)))
                                  (accumulator-push let-bindings (mk-list (accumulator-4 (sym-fn write-fn) mem addr elt)))
                                  (recur (+ j 1) (+ wi 1)))
                                wi))
                        so2 (+ scratch-off (wit-total-size (wit-layout spec)))]
                    (accumulator-push call-args ptr-sym)
                    (recur (+ i 1) (align-up so2 8) wi2))
                :else (recur (+ i 1) scratch-off write-idx)))))
        rs (wit-result-spec shape)
        rs-kind (wit-kind rs)
        result-expr
        (cond
          (= rs-kind "tuple-prim")
            (let [out-ptr (sym-fn "_outPtr")
                  _ (do (accumulator-push let-bindings out-ptr) (accumulator-push let-bindings scratch-end)
                        (accumulator-push call-args out-ptr)
                        (accumulator-push let-bindings (sym-fn "_"))
                        (accumulator-push let-bindings (mk-list (__vs-jsConcat
                                                          (accumulator-3 (sym-fn "wasm-call") inst (wit-name f)) call-args))))
                  fields (wit-fields (wit-layout rs))
                  nfields (form-count fields)
                  field-reads (reader-accum-new)]
              (loop [j 0]
                (when (< j nfields)
                  (let [fld (form-nth fields j)
                        read-fn (vs-prim-read-fn (wit-type fld))
                        addr (if (= (wit-offset fld) 0) out-ptr
                               (mk-list (accumulator-3 (sym-fn "+") out-ptr (wit-offset fld))))]
                    (accumulator-push field-reads (mk-list (accumulator-3 (sym-fn read-fn) mem addr))))
                  (recur (+ j 1))))
              (mk-vec field-reads))
          (= rs-kind "prim")
            (mk-list (__vs-jsConcat (accumulator-3 (sym-fn "wasm-call") inst (wit-name f)) call-args))
          :else
            (do (accumulator-push let-bindings (sym-fn "_"))
                (accumulator-push let-bindings (mk-list (__vs-jsConcat
                                                   (accumulator-3 (sym-fn "wasm-call") inst (wit-name f)) call-args)))
                nil))
        body (mk-list (accumulator-3 (sym-fn "let") (mk-vec let-bindings) result-expr))]
    (mk-list (accumulator-4 (sym-fn "defn") (sym-fn (wit-name f)) (mk-vec params) body))))

;; record-prim — record params (keyword-keyed maps) written field-by-field
;; to scratch at natural offsets; record result lifted to a {:field …} map.
(defn vs-synth-record-prim-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (form-count (wit-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (accumulator-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem")
        let-bindings (reader-accum-new)
        call-args (reader-accum-new)
        param-specs (wit-param-specs shape)
        _2 (do (accumulator-push let-bindings inst) (accumulator-push let-bindings inst-getter)
               (accumulator-push let-bindings mem)
               (accumulator-push let-bindings (mk-list (accumulator-2 (sym-fn "wasm-memory-of") inst))))
        scratch-end
        (loop [i 0 scratch-off 1024 write-idx 0]
          (if (>= i nparams)
            scratch-off
            (let [spec (form-nth param-specs i) kind (wit-kind spec)]
              (cond
                (= kind "prim")
                  (do (accumulator-push call-args (form-nth params i)) (recur (+ i 1) scratch-off write-idx))
                (= kind "record")
                  (let [ptr-sym (sym-fn (str "_p" i))
                        fields (wit-fields (wit-layout spec))
                        nfields (form-count fields)
                        _3 (do (accumulator-push let-bindings ptr-sym) (accumulator-push let-bindings scratch-off))
                        wi2 (loop [j 0 wi write-idx]
                              (if (< j nfields)
                                (let [fld (form-nth fields j)
                                      write-fn (vs-prim-write-fn (wit-type fld))
                                      field-val (mk-list (accumulator-3 (sym-fn "get") (form-nth params i) (vs-kw (str ":" (wit-name fld)))))
                                      addr (if (= (wit-offset fld) 0) ptr-sym
                                             (mk-list (accumulator-3 (sym-fn "+") ptr-sym (wit-offset fld))))]
                                  (accumulator-push let-bindings (sym-fn (str "_w" wi)))
                                  (accumulator-push let-bindings (mk-list (accumulator-4 (sym-fn write-fn) mem addr field-val)))
                                  (recur (+ j 1) (+ wi 1)))
                                wi))]
                    (accumulator-push call-args ptr-sym)
                    (recur (+ i 1) (+ scratch-off (wit-total-size (wit-layout spec))) wi2))
                :else (recur (+ i 1) scratch-off write-idx)))))
        rs (wit-result-spec shape)
        rs-kind (wit-kind rs)
        result-expr
        (cond
          (= rs-kind "record")
            (let [out-ptr (sym-fn "_outPtr")
                  _ (do (accumulator-push let-bindings out-ptr) (accumulator-push let-bindings scratch-end)
                        (accumulator-push call-args out-ptr)
                        (accumulator-push let-bindings (sym-fn "_"))
                        (accumulator-push let-bindings (mk-list (__vs-jsConcat
                                                          (accumulator-3 (sym-fn "wasm-call") inst (wit-name f)) call-args))))
                  fields (wit-fields (wit-layout rs))
                  nfields (form-count fields)
                  map-pairs (reader-accum-new)]
              (loop [j 0]
                (when (< j nfields)
                  (let [fld (form-nth fields j)
                        read-fn (vs-prim-read-fn (wit-type fld))
                        addr (if (= (wit-offset fld) 0) out-ptr
                               (mk-list (accumulator-3 (sym-fn "+") out-ptr (wit-offset fld))))]
                    (accumulator-push map-pairs (accumulator-2 (str ":" (wit-name fld)) (mk-list (accumulator-3 (sym-fn read-fn) mem addr)))))
                  (recur (+ j 1))))
              (vs-kw-map mk-list mk-vec map-pairs))
          (= rs-kind "prim")
            (mk-list (__vs-jsConcat (accumulator-3 (sym-fn "wasm-call") inst (wit-name f)) call-args))
          :else
            (do (accumulator-push let-bindings (sym-fn "_"))
                (accumulator-push let-bindings (mk-list (__vs-jsConcat
                                                   (accumulator-3 (sym-fn "wasm-call") inst (wit-name f)) call-args)))
                nil))
        body (mk-list (accumulator-3 (sym-fn "let") (mk-vec let-bindings) result-expr))]
    (mk-list (accumulator-4 (sym-fn "defn") (sym-fn (wit-name f)) (mk-vec params) body))))

(defn vs-synth-result-canon-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (form-count (wit-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (accumulator-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem")
        let-bindings (reader-accum-new)
        call-args (reader-accum-new)
        param-specs (wit-param-specs shape)
        nth0 (fn [v] (mk-list (accumulator-3 (sym-fn "nth") v 0)))
        is-err-expr (fn [v] (mk-list (accumulator-3 (sym-fn "and") (mk-list (accumulator-2 (sym-fn "vector?") v)) (mk-list (accumulator-3 (sym-fn "=") (nth0 v) (vs-kw ":err"))))))
        payload-expr (fn [v] (mk-list (accumulator-4 (sym-fn "if") (mk-list (accumulator-3 (sym-fn "and") (mk-list (accumulator-2 (sym-fn "vector?") v)) (mk-list (accumulator-3 (sym-fn "or") (mk-list (accumulator-3 (sym-fn "=") (nth0 v) (vs-kw ":ok"))) (mk-list (accumulator-3 (sym-fn "=") (nth0 v) (vs-kw ":err"))))))) (mk-list (accumulator-3 (sym-fn "nth") v 1)) v)))
        _2 (do (accumulator-push let-bindings inst) (accumulator-push let-bindings inst-getter)
               (accumulator-push let-bindings mem)
               (accumulator-push let-bindings (mk-list (accumulator-2 (sym-fn "wasm-memory-of") inst))))
        scratch-end
        (loop [i 0 scratch-off 1024 write-idx 0]
          (if (>= i nparams)
            scratch-off
            (let [spec (form-nth param-specs i)
                  kind (wit-kind spec)]
              (cond
                (= kind "prim")
                  (do (accumulator-push call-args (form-nth params i))
                      (recur (+ i 1) scratch-off write-idx))
                (= kind "result-prim")
                  (let [ptr-sym (sym-fn (str "_p" i))
                        is-err-sym (sym-fn (str "_isErr" i))
                        payload-sym (sym-fn (str "_pl" i))
                        ok-write (vs-prim-write-fn (wit-ok-type spec))
                        err-write (vs-prim-write-fn (wit-error-type spec))
                        payload-addr (mk-list (accumulator-3 (sym-fn "+") ptr-sym 8))
                        write-payload (if (= ok-write err-write)
                                        (mk-list (accumulator-4 (sym-fn ok-write) mem payload-addr payload-sym))
                                        (mk-list (accumulator-4 (sym-fn "if") is-err-sym (mk-list (accumulator-4 (sym-fn err-write) mem payload-addr payload-sym)) (mk-list (accumulator-4 (sym-fn ok-write) mem payload-addr payload-sym)))))]
                    (accumulator-push let-bindings ptr-sym) (accumulator-push let-bindings scratch-off)
                    (accumulator-push let-bindings is-err-sym) (accumulator-push let-bindings (is-err-expr (form-nth params i)))
                    (accumulator-push let-bindings payload-sym) (accumulator-push let-bindings (payload-expr (form-nth params i)))
                    (accumulator-push let-bindings (sym-fn (str "_w" write-idx)))
                    (accumulator-push let-bindings (mk-list (accumulator-4 (sym-fn "wasm-memory-write-s32") mem ptr-sym (mk-list (accumulator-4 (sym-fn "if") is-err-sym 0 1)))))
                    (accumulator-push let-bindings (sym-fn (str "_w" (+ write-idx 1))))
                    (accumulator-push let-bindings write-payload)
                    (accumulator-push call-args ptr-sym)
                    (recur (+ i 1) (+ scratch-off 16) (+ write-idx 2)))
                :else (recur (+ i 1) scratch-off write-idx)))))
        rs (wit-result-spec shape)
        rs-kind (wit-kind rs)
        result-expr
        (cond
          (= rs-kind "result-prim")
            (let [out-ptr (sym-fn "_outPtr")
                  _ (do (accumulator-push let-bindings out-ptr) (accumulator-push let-bindings scratch-end)
                        (accumulator-push call-args out-ptr)
                        (accumulator-push let-bindings (sym-fn "_"))
                        (accumulator-push let-bindings (mk-list (__vs-jsConcat
                                                          (accumulator-3 (sym-fn "wasm-call") inst (wit-name f))
                                                          call-args))))
                  disc (sym-fn "_disc")
                  _2 (do (accumulator-push let-bindings disc)
                         (accumulator-push let-bindings (mk-list (accumulator-3 (sym-fn "wasm-memory-read-s32") mem out-ptr))))
                  ok-read (vs-prim-read-fn (wit-ok-type rs))
                  err-read (vs-prim-read-fn (wit-error-type rs))
                  value-pos (mk-list (accumulator-3 (sym-fn "+") out-ptr 8))
                  ok-branch (mk-list (accumulator-3 (sym-fn ok-read) mem value-pos))
                  err-payload (mk-list (accumulator-3 (sym-fn err-read) mem value-pos))
                  err-map (vs-kw-map mk-list mk-vec
                            (accumulator-2 (accumulator-2 ":tag" (vs-kw ":err")) (accumulator-2 ":payload" err-payload)))
                  err-branch (mk-list (accumulator-2 (sym-fn "throw") (mk-list (accumulator-3 (sym-fn "ex-info") "wit error" err-map))))]
              (mk-list (accumulator-4 (sym-fn "if") (mk-list (accumulator-3 (sym-fn "=") disc 1)) ok-branch err-branch)))
          (= rs-kind "prim")
            (mk-list (__vs-jsConcat (accumulator-3 (sym-fn "wasm-call") inst (wit-name f)) call-args))
          :else
            (do (accumulator-push let-bindings (sym-fn "_"))
                (accumulator-push let-bindings (mk-list (__vs-jsConcat
                                                   (accumulator-3 (sym-fn "wasm-call") inst (wit-name f))
                                                   call-args)))
                nil))
        body (mk-list (accumulator-3 (sym-fn "let") (mk-vec let-bindings) result-expr))]
    (mk-list (accumulator-4 (sym-fn "defn") (sym-fn (wit-name f)) (mk-vec params) body))))

;; variant-result: read disc, dispatch a nested-if chain over cases
;; (void => [:tag], prim => [:tag v], string => [:tag (decode …)]).
(defn vs-synth-variant-result-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (form-count (wit-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (accumulator-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem") out-ptr (sym-fn "_outPtr") u (sym-fn "_") disc (sym-fn "_disc")
        let-bindings (mk-vec (accumulator-concat (accumulator-7 inst inst-getter mem (mk-list (accumulator-2 (sym-fn "wasm-memory-of") inst)) out-ptr 1024 u) (accumulator-3 (mk-list (__vs-jsConcat (accumulator-3 (sym-fn "wasm-call") inst (wit-name f))
                                            (__vs-jsConcat params (accumulator-1 out-ptr)))) disc (mk-list (accumulator-3 (sym-fn "wasm-memory-read-s32") mem out-ptr)))))
        cases (wit-cases shape)
        ncases (form-count cases)
        chain (loop [i (- ncases 1)
                     chain (mk-list (accumulator-2 (sym-fn "throw") (mk-list (accumulator-2 (sym-fn "js/Error.") (str "variant " (wit-name shape) ": invalid disc")))))]
                (if (>= i 0)
                  (let [c (form-nth cases i)
                        pk (wit-kind (wit-payload c))
                        case-form (cond
                                    (= pk "void") (mk-vec (accumulator-1 (vs-kw (str ":" (wit-name c)))))
                                    (= pk "prim")
                                      (let [read-fn (vs-prim-read-fn (wit-name (wit-payload c)))
                                            payload-val (mk-list (accumulator-3 (sym-fn read-fn) mem (mk-list (accumulator-3 (sym-fn "+") out-ptr 8))))]
                                        (mk-vec (accumulator-2 (vs-kw (str ":" (wit-name c))) payload-val)))
                                    (= pk "string")
                                      (let [len-sym (sym-fn (str "_l" i))
                                            str-read (mk-list (accumulator-3 (sym-fn "let") (mk-vec (accumulator-2 len-sym (mk-list (accumulator-3 (sym-fn "wasm-memory-read-s32") mem (mk-list (accumulator-3 (sym-fn "+") out-ptr 4)))))) (mk-list (accumulator-4 (sym-fn "wasm-memory-decode-utf8") mem (mk-list (accumulator-3 (sym-fn "+") out-ptr 8)) len-sym))))]
                                        (mk-vec (accumulator-2 (vs-kw (str ":" (wit-name c))) str-read)))
                                    :else nil)]
                    (recur (- i 1)
                      (mk-list (accumulator-4 (sym-fn "if") (mk-list (accumulator-3 (sym-fn "=") disc i)) case-form chain))))
                  chain))
        body (mk-list (accumulator-3 (sym-fn "let") let-bindings chain))]
    (mk-list (accumulator-4 (sym-fn "defn") (sym-fn (wit-name f)) (mk-vec params) body))))

;; ══ variant-canon synthesizer ═════════════════════════════════════════
;; vs-synth-variant-canon-fn: the variant-canon member of the synthesizer
;; family. Same arg shape, same node-for-node output discipline as the
;; canon synthesizers above. Two constants are inlined the way this
;; region already inlines `_WIT_SCRATCH_BASE` as the literal 1024:
;; `_VARIANT_STRING_BUDGET` = 4096 and its header-deducted payload
;; budget 4096-8 = 4088. Split into three fns because the lower-chain
;; and lift-chain are pure form-builders; the split gives a parity
;; battery per-chain granularity without changing the emitted forms.

;; max payload bytes over a variant's cases; floor 8 (the disc+payload
;; header), strings claim the whole header-deducted scratch budget.
(defn vs-variant-payload-max [spec]
  (let [cases (wit-cases spec)
        ncases (form-count cases)]
    (loop [i 0 m 8]
      (if (>= i ncases)
        m
        (let [c (form-nth cases i)
              pk (wit-kind (wit-payload c))
              sz (cond
                   (= pk "prim") (vs-prim-size (wit-name (wit-payload c)))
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
  ;; mks packs [mk-list mk-vec sym-fn]: the wuni frame admits at most 7
  ;; params, and unpacked this member would take 9.
  (let [mk-list (nth mks 0)
        mk-vec  (nth mks 1)
        sym-fn  (nth mks 2)
        cases (wit-cases spec)
        ncases (form-count cases)]
    (loop [ci (- ncases 1)
           chain (mk-list (accumulator-2 (sym-fn "throw") (mk-list (accumulator-2 (sym-fn "js/Error.") (str "variant " (wit-name spec) ": invalid tag")))))]
      (if (>= ci 0)
        (let [c (form-nth cases ci)
              pk (wit-kind (wit-payload c))
              write-disc (mk-list (accumulator-4 (sym-fn "wasm-memory-write-s32") mem ptr-sym ci))
              branch-expr
              (cond
                (= pk "void") write-disc
                (= pk "prim")
                  (let [write-fn (vs-prim-write-fn (wit-name (wit-payload c)))
                        payload-val (mk-list (accumulator-3 (sym-fn "nth") param-sym 1))]
                    (mk-list (accumulator-3 (sym-fn "do") write-disc (mk-list (accumulator-4 (sym-fn write-fn) mem (mk-list (accumulator-3 (sym-fn "+") ptr-sym 8)) payload-val)))))
                :else
                  (let [payload-val (mk-list (accumulator-3 (sym-fn "nth") param-sym 1))
                        len-sym (sym-fn (str "_sL" pi "_" ci))
                        overflow-guard
                        (mk-list (accumulator-4 (sym-fn "if") (mk-list (accumulator-3 (sym-fn ">") len-sym 4088)) (mk-list (accumulator-2 (sym-fn "throw") (mk-list (accumulator-2 (sym-fn "js/Error.") (str "variant " (wit-name spec) "/:" (wit-name c)
                                                              ": string payload exceeds "
                                                              4088 "-byte scratch budget"))))) nil))]
                    (mk-list (accumulator-3 (sym-fn "let") (mk-vec (accumulator-2 len-sym (mk-list (accumulator-4 (sym-fn "wasm-memory-encode-utf8") mem (mk-list (accumulator-3 (sym-fn "+") ptr-sym 8)) payload-val)))) (mk-list (accumulator-4 (sym-fn "do") overflow-guard write-disc (mk-list (accumulator-4 (sym-fn "wasm-memory-write-s32") mem (mk-list (accumulator-3 (sym-fn "+") ptr-sym 4)) len-sym))))))))]
          (recur (- ci 1)
            (mk-list (accumulator-4 (sym-fn "if") (mk-list (accumulator-3 (sym-fn "=") tag-sym (vs-kw (str ":" (wit-name c))))) branch-expr chain))))
        chain))))

;; lifting chain for a variant RESULT: (if (= disc N) [:case payload] …).
;; Mirrors vs-synth-variant-result-fn's chain but over the canon slot
;; symbols (out-ptr / _disc) and with the `_rL<ci>` string len binding
;; the JS uses here (the result-fn spells it `_l<i>`).
(defn vs-variant-lift-chain [mk-list mk-vec sym-fn rs mem out-ptr disc-sym]
  (let [cases (wit-cases rs)
        ncases (form-count cases)]
    (loop [ci (- ncases 1)
           chain (mk-list (accumulator-2 (sym-fn "throw") (mk-list (accumulator-2 (sym-fn "js/Error.") (str "variant " (wit-name rs) ": invalid disc")))))]
      (if (>= ci 0)
        (let [c (form-nth cases ci)
              pk (wit-kind (wit-payload c))
              case-form
              (cond
                (= pk "void") (mk-vec (accumulator-1 (vs-kw (str ":" (wit-name c)))))
                (= pk "prim")
                  (let [read-fn (vs-prim-read-fn (wit-name (wit-payload c)))]
                    (mk-vec (accumulator-2 (vs-kw (str ":" (wit-name c))) (mk-list (accumulator-3 (sym-fn read-fn) mem (mk-list (accumulator-3 (sym-fn "+") out-ptr 8)))))))
                :else
                  (let [len-sym (sym-fn (str "_rL" ci))]
                    (mk-vec (accumulator-2 (vs-kw (str ":" (wit-name c))) (mk-list (accumulator-3 (sym-fn "let") (mk-vec (accumulator-2 len-sym (mk-list (accumulator-3 (sym-fn "wasm-memory-read-s32") mem (mk-list (accumulator-3 (sym-fn "+") out-ptr 4)))))) (mk-list (accumulator-4 (sym-fn "wasm-memory-decode-utf8") mem (mk-list (accumulator-3 (sym-fn "+") out-ptr 8)) len-sym))))))))]
          (recur (- ci 1)
            (mk-list (accumulator-4 (sym-fn "if") (mk-list (accumulator-3 (sym-fn "=") disc-sym ci)) case-form chain))))
        chain))))

;; variant-canon — variant params lowered to scratch slots (8-byte
;; aligned between slots), variant result lifted back to a [:tag payload]
;; vector. Prim params pass straight through.
(defn vs-synth-variant-canon-fn [mk-list mk-vec sym-fn f inst-getter shape]
  (let [nparams (form-count (wit-params f))
        params (reader-accum-new)
        _ (loop [i 0] (when (< i nparams) (accumulator-push params (sym-fn (str "a" i))) (recur (+ i 1))))
        inst (sym-fn "_inst") mem (sym-fn "_mem")
        let-bindings (reader-accum-new)
        call-args (reader-accum-new)
        param-specs (wit-param-specs shape)
        _2 (do (accumulator-push let-bindings inst) (accumulator-push let-bindings inst-getter)
               (accumulator-push let-bindings mem)
               (accumulator-push let-bindings (mk-list (accumulator-2 (sym-fn "wasm-memory-of") inst))))
        scratch-end
        (loop [i 0 scratch-off 1024 write-idx 0]
          (if (>= i nparams)
            scratch-off
            (let [spec (form-nth param-specs i) kind (wit-kind spec)]
              (cond
                (= kind "prim")
                  (do (accumulator-push call-args (form-nth params i)) (recur (+ i 1) scratch-off write-idx))
                (= kind "variant")
                  (let [ptr-sym (sym-fn (str "_p" i))
                        tag-sym (sym-fn (str "_tag" i))
                        _3 (do (accumulator-push let-bindings ptr-sym) (accumulator-push let-bindings scratch-off)
                               (accumulator-push let-bindings tag-sym)
                               (accumulator-push let-bindings (mk-list (accumulator-3 (sym-fn "nth") (form-nth params i) 0))))
                        chain (vs-variant-lower-chain [mk-list mk-vec sym-fn] spec mem ptr-sym tag-sym
                                                      (form-nth params i) i)
                        _4 (do (accumulator-push let-bindings (sym-fn (str "_w" write-idx)))
                               (accumulator-push let-bindings chain)
                               (accumulator-push call-args ptr-sym))
                        so2 (+ scratch-off (+ 8 (vs-variant-payload-max spec)))]
                    (recur (+ i 1) (align-up so2 8) (+ write-idx 1)))
                :else (recur (+ i 1) scratch-off write-idx)))))
        rs (wit-result-spec shape)
        rs-kind (wit-kind rs)
        result-expr
        (cond
          (= rs-kind "variant")
            (let [out-ptr (sym-fn "_outPtr")
                  _ (do (accumulator-push let-bindings out-ptr) (accumulator-push let-bindings scratch-end)
                        (accumulator-push call-args out-ptr)
                        (accumulator-push let-bindings (sym-fn "_"))
                        (accumulator-push let-bindings (mk-list (__vs-jsConcat
                                                           (accumulator-3 (sym-fn "wasm-call") inst (wit-name f))
                                                           call-args))))
                  disc (sym-fn "_disc")
                  _2 (do (accumulator-push let-bindings disc)
                         (accumulator-push let-bindings (mk-list (accumulator-3 (sym-fn "wasm-memory-read-s32") mem out-ptr))))]
              (vs-variant-lift-chain mk-list mk-vec sym-fn rs mem out-ptr disc))
          (= rs-kind "prim")
            (mk-list (__vs-jsConcat (accumulator-3 (sym-fn "wasm-call") inst (wit-name f)) call-args))
          :else
            (do (accumulator-push let-bindings (sym-fn "_"))
                (accumulator-push let-bindings (mk-list (__vs-jsConcat
                                                   (accumulator-3 (sym-fn "wasm-call") inst (wit-name f)) call-args)))
                nil))
        body (mk-list (accumulator-3 (sym-fn "let") (mk-vec let-bindings) result-expr))]
    (mk-list (accumulator-4 (sym-fn "defn") (sym-fn (wit-name f)) (mk-vec params) body))))
;; ══ end variant-canon synthesizer ════════════════════════════════════

;; type companions for a primitive-field record: a positional make-NAME
;; constructor and a NAME? map predicate. Returns [{name form} …].
(defn vs-synth-type-companions [mk-list mk-vec sym-fn t]
  (if (or (not (= (wit-kind t) "record"))
          (not (accumulator-every? (wit-fields t) (fn [fld] (vs-is-wit-primitive (wit-type fld))))))
    (reader-accum-new)
    (let [fields (wit-fields t)
          nfields (accumulator-count fields)
          out (reader-accum-new)
          field-syms (reader-accum-new)
          _ (loop [i 0] (when (< i nfields)
                          (accumulator-push field-syms (sym-fn (wit-name (js-nth fields i))))
                          (recur (+ i 1))))
          ctor-pairs (reader-accum-new)
          _2 (loop [i 0] (when (< i nfields)
                           (accumulator-push ctor-pairs (accumulator-2 (str ":" (wit-name (js-nth fields i))) (js-nth field-syms i)))
                           (recur (+ i 1))))
          ctor-map (vs-kw-map mk-list mk-vec ctor-pairs)
          mk-name (str "make-" (wit-name t))
          _3 (accumulator-push out (accumulator-3 "companion" mk-name
                              (mk-list (accumulator-4 (sym-fn "defn") (sym-fn mk-name) (mk-vec field-syms) ctor-map))))
          arg (sym-fn "_m")
          checks (reader-accum-new)
          _4 (accumulator-push checks (mk-list (accumulator-2 (sym-fn "map?") arg)))
          _5 (loop [i 0] (when (< i nfields)
                           (accumulator-push checks (mk-list (accumulator-3 (sym-fn "contains?") arg (vs-kw (str ":" (wit-name (js-nth fields i)))))))
                           (recur (+ i 1))))
          pred-name (str (wit-name t) "?")]
      (accumulator-push out (accumulator-3 "companion" pred-name
                       (mk-list (accumulator-4 (sym-fn "defn") (sym-fn pred-name) (mk-vec (accumulator-1 arg)) (mk-list (__vs-jsConcat (accumulator-1 (sym-fn "and")) checks))))))
      out)))

;; ── syntax-quote expander + form printer + bind-map helper ──────────
;; vs-syntax-quote-expand: the code that builds a syntax-quote template — sq-expand (SYNTAX-QUOTE, at the end of this
;; file), with a fresh auto-gensym table per template.
(defn vs-syntax-quote-expand [form scope ns opts]
  (sq-expand form scope ns (reader-accum-new)))

;; vs-form-to-string — formToString: a reader form rendered back to text, native over the
;; form predicates — a symbol and a keyword before a string (on this leg both are tagged
;; strings); a keyword's namespace is not kept. MEASURED before (revive-2026-10-04.md row 16):
;; the JS-shaped body (`.-_type`, `.map`, `.join`) tripped `_type`.
;; A keyword the analyzer builds itself (vs-kw: reader-keyword's one-argument call) is a reader keyword form
;; too — program-runtime.wat leg:k.kw builds the reader's 'keyw' block (UP1 A1) — so it prints through the
;; reader-keyword? arm; a ':'-leading string is a string, never a keyword, and prints quoted.
(defn vs-form-to-string [form]
  (cond
    (nil? form) "nil"
    (reader-symbol? form)
      (let [sn (reader-symbol-ns form)]
        (if sn (str sn "/" (reader-symbol-name form)) (reader-symbol-name form)))
    (reader-keyword? form) (str ":" (.-name form))
    (vs.core/rt-char? form) (vs.core/rt-ch-pr form)   ;; a char as the reader reads it (UP1 A1)
    (analyzer-string? form) (str "\"" form "\"")
    (form-list? form) (str "(" (vs-forms-text form) ")")
    (form-vector? form) (str "[" (vs-forms-text form) "]")
    (form-map? form) (str "{" (vs-forms-text form) "}")
    (form-set? form) (str "#{" (vs-forms-text form) "}")
    :else (str form)))
(defn vs-forms-text [form]
  (let [n (form-count form)]
    (loop [i 0 s ""]
      (if (< i n)
        (recur (+ i 1) (if (= i 0) (vs-form-to-string (form-nth form 0)) (str s " " (vs-form-to-string (form-nth form i)))))
        s))))

;; vs-bind-map-entries — _bindMapEntries: reader map (flat [k v …]) or a
;; plain object → [{key sig} …]; _type/_meta keys skipped.
(defn vs-bind-map-entries [bind-map]
  (let [out (reader-accum-new)]
    (cond
      (or (not bind-map) (not (object-or-form? bind-map))) out
      (js-array? bind-map)
        (let [n (accumulator-count bind-map)]
          (loop [i 0]
            (if (< (+ i 1) n)
              (do (accumulator-push out (accumulator-3 "bind-entry" (js-nth bind-map i) (js-nth bind-map (+ i 1))))
                  (recur (+ i 2)))
              out)))
      :else
        (let [ks (obj-keys bind-map)
              n (accumulator-count ks)]
          (loop [i 0]
            (if (< i n)
              (let [k (js-nth ks i)]
                (when (and (not (= k "_type")) (not (= k "_meta")))
                  (accumulator-push out (accumulator-3 "bind-entry" (reader-symbol k) (__vs-objGet bind-map k))))
                (recur (+ i 1)))
              out))))))

;; ── WIT orchestration leaves + loc/childOpts atoms + macro-template ─
;; small WIT orchestrator helpers (parser ref, interface pick).
(defn vs-get-wit-parser [] (fn [src fname] (vs-wit-parse src fname)))

(defn vs-pick-interface [ast wm]
  (let [ifaces (wit-interfaces ast)]
    (if (or (not ifaces) (= (accumulator-count ifaces) 0))
      nil
      (if (vs.analyzer-scope/nsmod-interface wm)
        (accumulator-find ifaces (fn [i] (= (wit-name i) (vs.analyzer-scope/nsmod-interface wm))))
        (js-nth ifaces 0)))))

;; extract-loc / child-opts / attach-struct-path: a form's source loc
;; (from `_meta`, else `meta`), the per-child opts (structPath extended
;; by the child index), and the structPath/defName stamp on a node.
(defn vs-extract-loc [form]
  (if (and form (object-or-form? form))
    (let [m (.-_meta form)]
      (if (and m (not (nil? (get m :line))))
        (host-js-obj "line" (get m :line) "col" (get m :col) "endLine" (get m :endLine) "endCol" (get m :endCol))
        (let [sm (.-meta form)]
          (if (and sm (not (nil? (get sm :line))))
            (host-js-obj "line" (get sm :line) "col" (get sm :col))
            nil))))
    nil))

(defn vs-child-opts [opts child-idx]
  (if (or (not opts) (not (.-_defName opts)))
    opts
    ;; the structPath seed stays a REAL JS array (`__vs-arr1` =
    ;; `js/Array.of`), NOT an `accumulator-1` handle — its own reader
    ;; `__vs-arrPush2` is `(.concat arr (js/Array.of x))`, and `.concat` on
    ;; a handle (a number) has no method. structPath's representation
    ;; changes only together with its consumers (setProp → anodeSetAux, and
    ;; the IR/emit side).
    (let [path (if (.-_structPath opts)
                 (__vs-arrPush2 (.-_structPath opts) child-idx)
                 (__vs-arr1 child-idx))]
      (object-assign opts "_structPath" path))))

(defn vs-attach-struct-path [node opts]
  (when (and node opts)
    (when (.-_structPath opts) (set-property node "structPath" (.-_structPath opts)))
    (when (.-_defName opts) (set-property node "defName" (.-_defName opts))))
  node)

;; expandTemplate / expandSyntaxQuote — the defmacro template engine.
(defn vs-expand-template [template bindings]
  (cond
    (reader-symbol? template)
      (let [t-name (reader-symbol-name template)]
        (if (template-bindings-has? bindings t-name) (template-bindings-get bindings t-name) template))
    (not (form-list? template)) template
    (and (= (form-count template) 2) (reader-symbol? (form-nth template 0))
         (= (reader-symbol-name (form-nth template 0)) "syntax-quote"))
      (vs-expand-syntax-quote (form-nth template 1) bindings)
    (and (= (form-count template) 2) (reader-symbol? (form-nth template 0))
         (= (reader-symbol-name (form-nth template 0)) "unquote"))
      (let [inner (form-nth template 1)]
        (if (and (reader-symbol? inner) (template-bindings-has? bindings (reader-symbol-name inner)))
          (template-bindings-get bindings (reader-symbol-name inner))
          inner))
    :else
      ;; `accumulator-map` yields an ACCUMULATOR, so the `_type` brand must
      ;; come back through `set-property`'s RETURN — its plain branch is
      ;; `(let [o (if (js-number? obj) (resolve-accum-js obj) obj)]
      ;; (aset o key val) o)`, i.e. it resolves and hands back the branded
      ;; array. Discarding that return and yielding `result` would hand
      ;; back the unbranded handle.
      ;;
      (let [result (accumulator-map template (fn [item] (vs-expand-template item bindings)))]
        (set-property result "_type" (.-_type template)))))

(defn vs-expand-syntax-quote [form bindings]
  (cond
    (or (nil? form) (not (object-or-form? form))) form
    (reader-symbol? form) form
    (or (form-list? form) (form-vector? form))
      (if (and (form-list? form) (= (form-count form) 2) (reader-symbol? (form-nth form 0))
               (= (reader-symbol-name (form-nth form 0)) "unquote"))
        (let [inner (form-nth form 1)]
          (if (and (reader-symbol? inner) (template-bindings-has? bindings (reader-symbol-name inner)))
            (template-bindings-get bindings (reader-symbol-name inner))
            inner))
        (let [result (reader-accum-new)
              n (form-count form)]
          (loop [i 0]
            (when (< i n)
              (let [item (form-nth form i)]
                (if (and (form-list? item) (= (form-count item) 2) (reader-symbol? (form-nth item 0))
                         (= (reader-symbol-name (form-nth item 0)) "unquote-splicing"))
                  (let [inner (form-nth item 1)
                        val (if (and (reader-symbol? inner) (template-bindings-has? bindings (reader-symbol-name inner)))
                              (template-bindings-get bindings (reader-symbol-name inner))
                              inner)]
                    (if (js-array? val)
                      (accumulator-push-all result val)
                      (accumulator-push result val)))
                  (accumulator-push result (vs-expand-syntax-quote item bindings))))
              (recur (+ i 1))))
          (set-property result "_type" (.-_type form))
          result))
    :else form))

;; ══ host-facing leaves, batch A (same-name defns) ═════════════════════════
;; Each name here is a kebab-case leaf the compiled analyzer would
;; otherwise reach as a host call. Defined as a pure `.vs` defn in this
;; namespace, the name resolves to a local def instead.
;;
;; Idioms are restricted to ones already used INSIDE the compiler
;; cluster: property interop `(.-p x)`, method interop `(.m x …)`,
;; zero-arg method interop, `(throw (ex-info …))`, and implicit-do bodies
;; with a trailing nil. No new `__vs-` vocabulary is introduced.

;; ── scope constructors/mutators ─────────────────────────────────────
;; Thin wrappers over vs.analyzer-scope: child / loop-child / fn-child,
;; bind-self, closed-over, local lookup. scope-fn-child's startSlot may
;; be nil — a 1-arg call site pads it — and nil means "no explicit
;; start" (the zero-arg fnChild behaviour), NOT slot 0.
(defn scope-child [s] (vs.analyzer-scope/sc-child s))
(defn scope-loop-child [s] (vs.analyzer-scope/sc-loop-child s))
(defn scope-fn-child [s startSlot]
  ;; `sc-fn-child` IS the nil-pad mapping — its body is
  ;; `(when (not (nil? start-slot)) (sc-set-next-slot! c start-slot))`, so
  ;; one call covers both cases.
  (vs.analyzer-scope/sc-fn-child s startSlot))

;; scope-bind-self — `(scope, name, slot) => { scope.bindSelf(name, slot); }`
;; Statement body: the value is undefined, so the trailing nil is the
;; value-identical VS spelling.
(defn scope-bind-self [scope name slot]
  (vs.analyzer-scope/sc-bind-self! scope name slot)
  nil)

;; scope-closed-over — `(scope) => scope.closedOverAll()`
(defn scope-closed-over [scope]
  ;; the SFRAME closedOver SET, read natively in insertion order
  ;; (sc-closed-over-count / -at) into the core-vocab accumulator — its
  ;; one caller (vs-fn-arity) hands it straight to `form-vec`, which
  ;; copies the slots into a FORM block. Signs preserved:
  ;; `sc-closed-over-at` is an i32 slot read, so a negative fnself slot
  ;; arrives verbatim.
  ;;
  (let [n (vs.analyzer-scope/sc-closed-over-count scope)]
    (loop [i 0 acc (reader-accum-new)]
      (if (< i n)
        (recur (+ i 1) (reader-accum-push acc (vs.analyzer-scope/sc-closed-over-at scope i)))
        acc))))

;; scope-local — lookup, then keep it only when it is a LOCAL.
;;   const l = scope.lookup(name);
;;   return (l && l.scope === 'local') ? l : null;
;; `l` is a binding-entry object or nil, so the truthiness test is a nil
;; test on that domain, and `nil?` is exact.
(defn scope-local [scope name]
  (let [l (vs.analyzer-scope/sc-lookup scope name)]
    (if (nil? l)
      nil
      (if (= (vs.analyzer-scope/bind-scope l) "local") l nil))))

;; ── ns-context reads/writes ──
;; ns-add-def is a statement (returns nothing) — trailing nil. A def outside
;; a `vs.` namespace is also noted for the unresolved-name ledger (F15, at
;; vs-analyze-symbol): it binds any earlier, noted use of its name — by the
;; QUALIFIED name, since every `(ns …)` form opens a fresh NsContext (a def
;; made before an ns form re-enters its namespace is not in the new one).
(defn ns-add-def [nsCtx name]
  (check-reserved-name nsCtx name)              ;; a reserved word is never defined (RESERVED WORDS, end of file)
  ;; a def of a :refer-clojure :exclude name that an earlier form in this load already read as
  ;; clojure.core's (the M0 arm's note above): Clojure refuses that use at its compile — the def
  ;; landing is where this analyzer can first know both halves, so it refuses here, with Clojure's
  ;; message (UP1 ns-reflection unit: c3712). An excluded name no earlier form read as core's, and
  ;; a name read as core's but never defined, both stay as they were (M0's protection).
  (if (vs.analyzer-scope/nsc-defs-has? nsCtx (str "--vs-m0use/" name))
    (vs.analyzer-scope/sc-throw! (str "Unable to resolve symbol: " name " in this context"))
    nil)
  (vs.analyzer-scope/nsc-add-def! nsCtx name)
  (note-def nsCtx name)
  nil)
(defn note-def [nsCtx name]
  (let [nsn (vs.analyzer-scope/nsc-name nsCtx)]
    (if (string-starts-with? nsn "vs.") nil (__vs-noteDef (string-concat-3 nsn "/" name)))))

;; ns-macro-get — `(nsCtx && nsCtx.macros && nsCtx.macros[name]) || null`
;; The `|| null` normalizes a MISS (undefined) to null; a hit is a macro
;; function, always truthy, so the guard chain is exactly a nil chain.
;; .macros is a real host Map (fn values), which the compiled analyzer
;; reads by method.
(defn ns-macro-get [nsCtx name]
  (if (nil? nsCtx)
    nil
    (let [ms (.-macros nsCtx)]
      (if (nil? ms)
        nil
        (let [m (.get ms name)]
          (if (nil? m) nil m))))))

;; ── opts reads ──
;; `!!(opts && opts.allowUnresolved)` — a strict boolean out of a flag field.
(defn opt-allow-unresolved [opts]
  (if (nil? opts)
    false
    (if (.-allowUnresolved opts) true false)))

;; `(opts ? opts._defName : undefined)` / `_structPath` — absent opts yields
;; nil; every consumer tests nil-ness, not undefined-ness.
;;
(defn opt-def-name [opts] (if (nil? opts) nil (.-_defName opts)))
(defn opt-struct-path [opts] (if (nil? opts) nil (.-_structPath opts)))

;; ── string / error leaves ──
;; `(s, p) => s.startsWith(p)` — direct method interop, no new vocabulary.
(defn starts-with [s p] (.startsWith s p))

;; `host-throw-error` is deliberately NOT defined here: its contract is
;; "throw a JS-OBSERVABLE Error carrying msg" (see vs-unported-throw: the
;; message is observed by callers and tests). A .vs defn frames as a vs1
;; MEMBER, and then BOTH routes trap message-less: the direct
;; `call <fx>`, AND the host route itself — the member wrapper is bound
;; under munge(bare), which the host-fn lookup finds before any bare-strip,
;; so the host call lands back on the member, whose (throw (ex-info …)) is
;; the value-position IRThrow `unreachable` trap (jit_wasm.vs w5-emit-value
;; NTHR arm). MEASURED: RuntimeError "unreachable". The name stays a
;; runtime primitive (`throwErr`), with the message intact on every target.

;; ── loop budget: `loop-budget` stays a primitive ──
;; It is not defined here, for one standing reason: the compiled code
;; calls BOTH `vs.analyzer/loop-budget` (the FORM producer, vs-loop)
;; and `vs.ir/loop-budget` (the NODE consumer in ir.vs), and the bare
;; `__vs-`-strip resolves ONE name per lookup order — so the single
;; runtime body is deliberately UNIFIED over both input shapes. Defining
;; only the analyzer half would split a name that two namespaces share,
;; which needs evidence that the ir half is unreachable.
;;
;; Measured with call recording keyed by the FULL QUALIFIED name, across
;; the boot and eval paths:
;;   · `vs.analyzer/loop-budget` is resolved and called.
;;   · `vs.ir/loop-budget` is never resolved on that corpus — which is
;;     unexercised, not dead: both call sites are in the compiled artifact.
;;   · the argument on every observed call is a JS array form, and the
;;     null fall-through is taken every time (neither `_loopBudget` nor
;;     `_meta.budget` was present). So a `.-p` read on it cannot hit
;;     `$.propOrGet`'s `prop in target` trap on that corpus.
;; Separating the two needs a workload that reaches the ir.vs node
;; consumer and shows the two shapes are separable.

;; ── ctor class name ──
;;   const nm = symNs(head) ? `${symNs(head)}/${symName(head)}` : symName(head);
;;   if (!nm.endsWith('.')) return null;
;;   let className = nm.slice(0, -1);
;;   if (!className.includes('/') && className !== 'js' && nsCtx.defsHas(className))
;;     className = `${nsCtx.name}/${className}`;
;;   return className;
;; The defs-has + `<ns>/…` qualification pair is the SAME shape
;; vs-analyze-symbol uses, so no new lowering is needed. String ops ride
;; method interop (.endsWith/.slice/.includes) rather than new
;; `__vs-str*` refs.
(defn ctor-class-name [head nsCtx]
  (let [sNs (reader-symbol-ns head)
        nm  (if (nil? sNs)
              (reader-symbol-name head)
              (str sNs "/" (reader-symbol-name head)))]
    (if (not (.endsWith nm "."))
      nil
      (let [className (.slice nm 0 -1)]
        (if (and (not (.includes className "/"))
                 (not (= className "js"))
                 (vs.analyzer-scope/nsc-defs-has? nsCtx className))
          (str (vs.analyzer-scope/nsc-name nsCtx) "/" className)
          className)))))

;; ══ host-facing leaves, batch E ══════════════════════════════════════════
;; Same approach as batch A above.

;; ── scope bind family ──
;;   scope-bind       (s, name, type) => s.bind(name, { type }).slot
;;   scope-bind-param (scope, name)   => scope.bind(name, { type: 'param' }).slot
;;   scope-bind-rest  (scope, name)   => scope.bind(name, { type: 'param', rest: true }).slot
;;   scope-bind-catch (sc, name)      => sc.bind(name, { type: 'catch' }).slot
;; Each is one `vs.analyzer-scope/sc-bind!` call (scope, name, type,
;; rest?) answering the new slot.
(defn scope-bind [s name type]
  (vs.analyzer-scope/sc-bind! s name type false))
(defn scope-bind-param [scope name]
  (vs.analyzer-scope/sc-bind! scope name "param" false))
(defn scope-bind-rest [scope name]
  (vs.analyzer-scope/sc-bind! scope name "param" true))
(defn scope-bind-catch [sc name]
  (vs.analyzer-scope/sc-bind! sc name "catch" false))

;; ── null-form? ──
;; `(f) => f === null || f === undefined` — precisely what `nil?` decides, and
;; it reads NO property off `f`, so it is safe on the bare-integer form
;; offsets slab forms produce. The sibling form-type predicates stay
;; `__vs-*` primitives: isStringForm / isBooleanForm / isSymForm need a
;; raw `typeof` (no in-cluster spelling), isRegExpForm needs `instanceof`,
;; and isKeywordForm / isRegExpForm read `f._type` off an UNGUARDED
;; argument — the `.-p` spelling can lower to $.propOrGet, whose
;; `prop in target` THROWS on a bare-integer form offset.
;; On the native target the typeof/instanceof family arm in jit_wasm.vs
;; (w5-emit-jstype-pred + the isSymForm alias on the isSym arm) lowers
;; isStringForm / isBooleanForm / isKeywordForm / isRegExpForm /
;; isSymForm at every uni-frame call site, TOTAL-or-host-leg. The NATIVE
;; test is a slab type-key read — it reads NO JS property, so the
;; $.propOrGet trap never exists on that path; the host leg (handles,
;; ropes for isStringForm) resolves to the runtime's own predicates.
;; isNumberForm is NOT in that family: it must exclude slab-form offsets
;; (form_runtime.vs number-form?: registry first), which a pure type-key
;; arm cannot reproduce.
(defn null-form? [f] (nil? f))

;; ── __vs-defMeta ──
;;   let meta = symMetaObj || null;
;;   if (docstring != null) {
;;     if (meta) { if (meta.doc == null) meta = { ...meta, doc: docstring }; }
;;     else      { meta = { doc: docstring }; }
;;   }
;;   return meta;
;; symMetaObj is a meta OBJECT or null/undefined, so `|| null` is a nil
;; normalization and `if (meta)` is a nil test; `meta.doc == null` is the loose
;; test `nil?` decides. `.-doc` is read only on the non-nil object branch.
;; The spread is `object-assign` (below), which keeps both the collision
;; winner and the key order (meta's keys first, then doc).
(defn __vs-defMeta [symMetaObj docstring]
  (let [meta symMetaObj]
    (if (nil? docstring)
      (if (nil? meta) nil meta)
      (if (nil? meta)
        (js-obj "doc" docstring)
        (if (nil? (.-doc meta))
          ;; Object.assign({}, meta, {doc}) IS object-assign meta "doc"
          ;; docstring: it copies o then sets the one key; same collision
          ;; winner, same key order — and it needs no js/Object.assign host
          ;; call.
          (object-assign meta "doc" docstring)
          meta)))))

;; ── macro-head-name ──
;;   const h = f[0];
;;   return (isSym(h) && !symNs(h)) ? symName(h) : null;
;; The index is RAW `f[0]`, not a form accessor — `aget` lowers to exactly that.
;; The rawness is the point: on a bare-integer form offset `f[0]` yields
;; undefined and isSym(undefined) is false, and this body keeps that same
;; undefined rather than "fixing" it (slab forms get their head read from
;; form_runtime's macroHeadName bridge). `symNs` returns null or a
;; non-empty string, so `!symNs(h)` is exactly a nil test.
(defn macro-head-name [f]
  (let [h (aget f 0)]
    (if (and (reader-symbol? h) (nil? (reader-symbol-ns h)))
      (reader-symbol-name h)
      nil)))

;; ══ accumulators in the analyzer ══════════════════════════════════════════
;; The notes below record why the analyzer's children producers are all
;; reader-accum accumulators, and why `__vs-jsConcat` is the shape it is
;; and `arr-find` is not defined here.

;; ── no host arrays in the analyzer's live path ──
;; The analyzer mints no `(js/Array.of)` array for children: vs-try's
;; `body`, vs-case's `clauses` and every other children producer are
;; `reader-accum-new` / `reader-accum-push`.
;;   · `do-wrap` needs nothing special: its `js-number?` discriminant
;;     carries a NEGATIVE-handle arm, and `analyze-tail` returns a
;;     `reader-accum-new` accumulator.
;;   · `case-build` reads both the outer `clauses` and each inner `clause`
;;     through `accumulator-count` / `form-nth`, which serve
;;     accumulator handles and JS arrays alike, under either state of the
;;     vec-accum producer gate.
;; `accumulator-push` returns `acc` and the handle is stable across
;; in-place spill, fall-over and demote (kernel_collections.vs
;; accumulator-push), so the statement-position pushes in vs-try /
;; vs-case re-read correctly at the end of the loop.

;; ── __vs-jsConcat: walk both inputs, never `.concat` ──
;; `(.concat a b)` LOOKS like a faithful body for `[...resolve(a),
;; ...resolve(b)]`, and it is WRONG: the accumulator resolve is
;; LOAD-BEARING. In the synth-form-builder family (vs-synth-* `checks`,
;; `params`, `parts`, `lowered`) the SECOND argument is seeded by
;; `(reader-accum-new)` and filled with pushes, so with the vec-accum
;; producer active (the default) it is a HANDLE — a negative int from
;; -0x40000000. MEASURED: `a.concat(handle)` appends the integer where
;; a resolving concat splices the accumulator:
;;   resolving  [...a, ...resolve(h)] → ["and-sym","c1","c2"]
;;   .concat    (.concat a h)         → ["and-sym",-1073741824]
;; and `[...h]` on a bare handle THROWS TypeError, which proves the
;; resolve is doing work. That is a SILENTLY WRONG VALUE in the
;; synthesized forms. Reproduce:
;;   node -e "const a=['and-sym'],h=-0x40000000; console.log(a.concat(h))"
;; A `js/Array.from` or plain index loop does not resolve a handle
;; either.
;;
;; So the body below walks both inputs through `form-count` /
;; `form-nth`, whose registrations (form_runtime.vs form-count /
;; form-nth) resolve an accumulator first — exactly the resolve the
;; spread form does — and also accept a slab FORM block. On the native
;; target both names ride the `fc` / `fnth` exports, which accept a FORM
;; block or a kernel T_VEC (the rep the map-result arms return). The
;; result is a core-vocab accumulator (kernel T_VEC natively; the
;; vec-accum registry in the JS runtime); every downstream consumer
;; (`make-list` / mk-list / the form-producer family) resolves
;; accumulators at its boundary, which is what makes the accumulator the
;; one representation valid on every target.
(defn __vs-jsConcat [a b]
  (loop [i 0 acc (reader-accum-new)]
    (if (< i (form-count a))
      (recur (+ i 1) (reader-accum-push acc (form-nth a i)))
      (loop [j 0 acc2 acc]
        (if (< j (form-count b))
          (recur (+ j 1) (reader-accum-push acc2 (form-nth b j)))
          acc2)))))

;; ── arr-find: not defined here ──
;; A body `(.find coll pred)` would serve the JS-array case only. The
;; runtime's `arrFind` is form_runtime.vs form-find (installFormBridges
;; installs it last-wins), which resolves an accumulator first and then
;; branches on slab form vs JS array — the same accumulator-handle and
;; slab-form holes described for `__vs-jsConcat` above. Its call also
;; carries a constructed fn VALUE (the predicate), which a name-only
;; definition cannot ground. (`runtime_find` is `find(coll, key)`, not
;; `find(coll, pred)`, so it is no substitute.)

;; ══ REGION 9 — binding synthesizers and macro-fn builders ═════════════
;; The WASM / WIT binding synthesizers (with a native WIT tokenizer/parser),
;; the macro-fn / single-arity builders, and the purity-cache and
;; module-count helpers.
;;
;; CONVENTION, as in REGION 8: each body OWNS the control flow /
;; dispatch / iteration; the form constructors arrive as the `mk-list` /
;; `mk-vec` / `sym-fn` arguments. No new runtime primitive is registered
;; for any of it.
;;
;; Thread-safety (CLAUDE.md, auto-parallelizing runtime rule): none of
;; these bodies carries call-site, module-level, or closure-shared
;; state. Every accumulator (`out`, `params`, `bindings`) is created per
;; call and returned, so there is nothing to make slab-resident as a VS
;; atom. The expander closures `vs-build-single-arity` and
;; `vs-build-macro-fn` return build a FRESH binding set per expansion.

;; the index of sub in s, or -1 — str-last-slash's scan, forward, on the string intrinsics (`.indexOf` is host
;; interop the linked compiler does not carry)
(defn vs-str-index [s sub]
  (let [n (string-length s)]
    (loop [i 0]
      (if (>= i n)
        -1
        (if (string-starts-with? (substring-from s i) sub) i (recur (+ i 1)))))))

;; ── vs-synthesize-wasm-bindings ─────────────────────────────────────
;; one binding `(defn wasm$<export> [a0 …] (wasm:<path>/<export> a0 …))` per
;; `:bind` entry of every `:require-wasm` module — vs-foreign-defn, the binding the
;; driver path (vs-wasm-module-forms) synthesizes once it has validated the entry
;; against the module's bytes (THE FOREIGN MODULES) — each registered as a def of ns.
;; An entry under another alias, an entry with no alias part and a module without
;; `:bind` synthesize nothing. The form ctors are not read (the synthesizers' uniform
;; arity); `vs-bind-map-entries` / `vs-bind-sig-arity` are the REGION 8 leaves.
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
                  nents (js-length entries)]
              (loop [ei 0]
                (when (< ei nents)
                  (let [ent (js-nth entries ei)
                        k (bind-entry-key ent)
                        key-name (if (reader-symbol? k) (reader-symbol-name k) (js-to-string k))
                        dot-idx (vs-str-index key-name ".")
                        alias-part (if (< dot-idx 0) nil (subs key-name 0 dot-idx))]
                    (when (and (>= dot-idx 0)
                               (not (and (vs.analyzer-scope/nsmod-alias wm) (not (= alias-part (vs.analyzer-scope/nsmod-alias wm))))))
                      (let [export-name (substring-from key-name (+ dot-idx 1))]
                        (accumulator-push out (vs-foreign-defn (vs.analyzer-scope/nsmod-from wm) export-name
                                                               (vs-bind-sig-arity (bind-entry-sig ent)) false))
                        (ns-add-def ns (str "wasm$" export-name)))))
                  (recur (+ ei 1))))
              (recur (+ mi 1)))))))))

;; ── the 16-arm family dispatch ──────────────────────────────────────
;; One cond from shape kind to synthesizer member. The members are in
;; scope, so the dispatch IS the call (no name table and no indirect
;; member lookup). `variant-canon` is a direct sibling call too (its
;; lower chain takes the packed `mks` argument, so the family frames
;; whole).
;;
(defn vs-synth-dispatch [mks h f inst-getter shape wm]
  ;; mks packs [mk-list mk-vec sym-fn]: the wuni frame admits at most 7
  ;; params (runtime_abi.vs wuni-arity-typeidx -> -1 past typeidx 8), and
  ;; unpacked this member would take 8. Callee arities are untouched:
  ;; direct member calls ride the callee's own functype.
  ;;
  (let [mk-list (nth mks 0)
        mk-vec  (nth mks 1)
        sym-fn  (nth mks 2)
        kind (wit-kind shape)]
    (cond
      (= kind "primitive-only")    (vs-synth-primitive-fn mk-list mk-vec sym-fn f inst-getter)
      (= kind "string-to-string")  (vs-synth-string-fn mk-list mk-vec sym-fn f inst-getter wm)
      (= kind "list-to-primitive") (vs-synth-list-in-fn mk-list mk-vec sym-fn f inst-getter (wit-item-type shape))
      (= kind "primitive-to-list") (vs-synth-list-out-fn mk-list mk-vec sym-fn f inst-getter (wit-item-type shape))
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

;; the unsupported-shape stub — a defn whose whole body is
;; `(throw (js/Error. "<ns>/<fn>: unsupported WIT signature shape (…)"))`.
(defn vs-synth-unsupported-stub [mk-list mk-vec sym-fn f shape wm]
  (let [nparams (form-count (wit-params f))
        params (reader-accum-new)
        _ (loop [i 0]
            (when (< i nparams)
              (accumulator-push params (sym-fn (str "a" i)))
              (recur (+ i 1))))
        msg (str (vs.analyzer-scope/nsmod-ns wm) "/" (wit-name f) ": unsupported WIT signature shape ("
                 (wit-why shape) "). Pending W7 Canonical ABI follow-up.")]
    (mk-list (accumulator-4 (sym-fn "defn") (sym-fn (wit-name f)) (mk-vec params) (mk-list (accumulator-2 (sym-fn "throw") (mk-list (accumulator-2 (sym-fn "js/Error.") msg))))))))

;; ══ THE FOREIGN MODULES ON THE WASM LEG (W5 :require-wasm · W7 :require-wit · W8 deflayout) ══════════
;; An ns form's :require-wasm / :require-wit modules become plain program defs: vs-ns analyzes, after the ns
;; node, one binding defn per bound export INTO THE MODULE'S NAMESPACE (the alias names it —
;; vs.analyzer-scope/parse-require-wasm), named `wasm$<export>`. A program def whose name ends in a core name
;; would take THE LINK's by-tail match for that core name (boot.vs $lk_nameeq: a def `fixture.counter/inc`
;; answers every bare `inc`), so no binding is named by its bare export. A binding's body calls the export by
;; its FOREIGN name, the symbol `wasm:<path>/<export>` — THE LINK ($lk_fres) reads <path>, merges the module
;; into the linked program (its functions, globals, data and memory) and answers the call through an adapter
;; that unboxes the arguments to the export's types and boxes its result. A reference `ctr/inc` analyzes to
;; `fixture.counter/wasm$inc` (vs-foreign-ref); `(.inc ctr 5)` and `(wasm/call ctr/inc 5)` are rewritten to
;; it (vs-foreign-form). Memory is read and written through THE LINK's accessors `wasm:<path>/@<op>` (the load
;; or store opcode in two hex digits, `@3f` memory.size; path "" is the program's own memory): `ctr/mem-read-u8`
;; & co., deflayout's readers and writers, and the W7 bindings' out-pointer reads.
;; The module's bytes are read at compile time by `rt-slurp` (program-runtime's slurp under the override
;; `prog:vs.analyzer/rt-slurp`, nil on a miss; it searches every preopen — the launcher grants the compile the
;; source's own directory and the working directory). A compile error is vs-compile-error!.
;; The interpreter (`vs run` / `vs eval`) does not link, so a foreign call runs only in a compiled program
;; (`vs compile`, `vs test`).

;; a compile error a program can catch, carrying msg: the reader's error ctor (a ground row, program-runtime's
;; $rerr) throws the program exception {:message msg :data {:type :reader-exception}}; the compile verb's stage
;; catch prints it as `X 2 0 <pages> <msg>` (program/xwhy). `ex-info` and `host-throw-error` are trips inside
;; the pair — the message lost, and no `try` takes one.
(defn vs-compile-error! [msg] (vs.reader/reader-error! nil msg))

;; the module's bytes (one char per byte: slurp is byte-faithful), or a compile error naming the clause
(defn vs-foreign-bytes [what wm path]
  (let [s (rt-slurp path)]
    (if (nil? s)
      (vs-compile-error! (str what " " (vs.analyzer-scope/nsmod-ns wm) " — cannot read \"" path
                              "\" (looked from the source's directory and the working directory)"))
      s)))

;; ── a module's facts, from its bytes ──
;; The bytes are read through a reader cursor over them that never moves (wm-cursor): `vs.reader/cursor-peek-byte`
;; is the reader's own native byte load, -1 past the end. A string method (`.charCodeAt`, `.indexOf`, `.slice`) is
;; host interop the linked compiler does not carry — THE LINK drops a member whose body calls one, and a new
;; member has no template member to fall back on — so these helpers, and the bound-name ones below, are written on
;; the reader's cursor and the analyzer's string intrinsics (`string-length`, `substring-from`,
;; `string-starts-with?`, `subs`). A byte is compared the reader's way: against a literal, or `(= 0 (- b x))`.
(defn wm-cursor [s] (vs.reader/make-reader s nil))
;; [value end] of the unsigned LEB at p (a signed one is skipped the same way)
(defn wm-leb [rd p]
  (loop [p p m 1 v 0]
    (let [b (vs.reader/cursor-peek-byte rd p)]
      (if (< b 128)
        (accumulator-2 (+ v (* b m)) (+ p 1))
        (recur (+ p 1) (* m 128) (+ v (* (- b 128) m)))))))
;; [start end) of section sid's payload, or nil
(defn wm-section [rd sid]
  (loop [p 8]
    (let [id (vs.reader/cursor-peek-byte rd p)]
      (if (< id 0)
        nil
        (let [r (wm-leb rd (+ p 1))
              q (form-nth r 1)
              e (+ q (form-nth r 0))]
          (cond (= 0 (- id sid)) (accumulator-2 q e)
                (> e p) (recur e)
                :else nil))))))
(defn wm-count [rd sid]
  (let [sec (wm-section rd sid)]
    (if (nil? sec) 0 (form-nth (wm-leb rd (form-nth sec 0)) 0))))
(defn wm-first [rd sec] (form-nth (wm-leb rd (form-nth sec 0)) 1))
(defn wm-valtype [b]
  (cond (= b 127) "i32" (= b 126) "i64" (= b 125) "f32" (= b 124) "f64" :else "?"))
;; [types end] of the n value types at p
(defn wm-valtypes [rd p n]
  (loop [i 0 acc (reader-accum-new)]
    (if (< i n)
      (recur (+ i 1) (reader-accum-push acc (wm-valtype (vs.reader/cursor-peek-byte rd (+ p i)))))
      (accumulator-2 acc (+ p n)))))
;; every functype, [params results]
(defn wm-types [s]
  (let [rd (wm-cursor s)
        sec (wm-section rd 1)]
    (if (nil? sec)
      (reader-accum-new)
      (let [n (wm-count rd 1)]
        (loop [i 0 p (wm-first rd sec) acc (reader-accum-new)]
          (if (< i n)
            (let [rp (wm-leb rd (+ p 1))
                  ps (wm-valtypes rd (form-nth rp 1) (form-nth rp 0))
                  rr (wm-leb rd (form-nth ps 1))
                  rs (wm-valtypes rd (form-nth rr 1) (form-nth rr 0))]
              (recur (+ i 1) (form-nth rs 1) (reader-accum-push acc (accumulator-2 (form-nth ps 0) (form-nth rs 0)))))
            acc))))))
;; every defined function's type index
(defn wm-ftypes [s]
  (let [rd (wm-cursor s)
        sec (wm-section rd 3)]
    (if (nil? sec)
      (reader-accum-new)
      (let [n (wm-count rd 3)]
        (loop [i 0 p (wm-first rd sec) acc (reader-accum-new)]
          (if (< i n)
            (let [r (wm-leb rd p)]
              (recur (+ i 1) (form-nth r 1) (reader-accum-push acc (form-nth r 0))))
            acc))))))
;; every export, [name kind index] (kind 0 function · 1 table · 2 memory · 3 global)
(defn wm-exports [s]
  (let [rd (wm-cursor s)
        sec (wm-section rd 7)]
    (if (nil? sec)
      (reader-accum-new)
      (let [n (wm-count rd 7)]
        (loop [i 0 p (wm-first rd sec) acc (reader-accum-new)]
          (if (< i n)
            (let [rl (wm-leb rd p)
                  a (form-nth rl 1)
                  q (+ a (form-nth rl 0))
                  ri (wm-leb rd (+ q 1))]
              (recur (+ i 1) (form-nth ri 1)
                     (reader-accum-push acc (accumulator-3 (subs s a q) (vs.reader/cursor-peek-byte rd q) (form-nth ri 0)))))
            acc))))))
;; the \0asm header (and the version word after it)
(defn wm-magic? [rd]
  (if (= (vs.reader/cursor-peek-byte rd 0) 0)
    (if (= (vs.reader/cursor-peek-byte rd 1) 97)
      (if (= (vs.reader/cursor-peek-byte rd 2) 115)
        (if (= (vs.reader/cursor-peek-byte rd 3) 109)
          (if (< (vs.reader/cursor-peek-byte rd 7) 0) false true)
          false)
        false)
      false)
    false))
;; why THE LINK cannot merge the module, or nil
(defn wm-refusal [s]
  (let [rd (wm-cursor s)]
    (cond
      (not (wm-magic? rd)) "not a wasm module (no \\0asm header)"
      (> (wm-count rd 2) 0) "it has imports (a module that expects host functions, globals or memory cannot be merged)"
      (not (nil? (wm-section rd 8))) "it has a start function"
      (not (nil? (wm-section rd 13))) "it uses exceptions (a tag section)"
      (> (wm-count rd 5) 1) "it has more than one memory"
      :else nil)))
;; the export [name kind index] named nm of that kind, or nil
(defn wm-export-of [exports nm kind]
  (let [n (form-count exports)]
    (loop [i 0]
      (if (< i n)
        (let [e (form-nth exports i)]
          (if (and (= (form-nth e 0) nm) (= (form-nth e 1) kind)) e (recur (+ i 1))))
        nil))))
;; [params results] of the function export nm, or nil (a merged module imports nothing, so a function index is
;; a defined function's)
(defn wm-sig [types ftypes exports nm]
  (let [e (wm-export-of exports nm 0)]
    (if (nil? e) nil (form-nth types (form-nth ftypes (form-nth e 2))))))
(defn wm-export-names [exports kind]
  (let [n (form-count exports)]
    (loop [i 0 acc (reader-accum-new)]
      (if (< i n)
        (let [e (form-nth exports i)]
          (recur (+ i 1) (if (= (form-nth e 1) kind) (reader-accum-push acc (form-nth e 0)) acc)))
        acc))))
(defn vs-join-names [names sep]
  (let [n (form-count names)]
    (loop [i 0 s ""]
      (if (< i n)
        (recur (+ i 1) (if (= i 0) (str (form-nth names 0)) (str s sep (form-nth names i))))
        s))))

;; ── the bound names (vs.analyzer-scope/nsmod-bound: "|n1|n2|…|", "@mem|" when the memory is exported) ──
(defn vs-bound-has? [bound nm]
  (cond (nil? bound) false
        (< (vs-str-index bound (str "|" nm "|")) 0) false
        :else true))
(defn vs-bound-text [b]
  (let [n (string-length b)]
    (loop [i 1 out ""]
      (if (>= i n)
        out
        (let [c (subs b i (+ i 1))]
          (recur (+ i 1) (if (= c "|") (if (< (+ i 1) n) (str out " ") out) (str out c))))))))

;; vs-foreign-defn (next) calls these three before their defns — declared for the at-form rule
;; (without it the per-form builder fails its windows: "Unable to resolve symbol: vs-foreign-leaf").
(declare vs-foreign-leaf vs-foreign-body vs-foreign-safe-name)
;; `(defn wasm$<nm> [a0 … a<n-1>] (wasm:<path>/<nm> a0 …))`
(defn vs-foreign-defn [path nm n init]
  (let [params (reader-accum-new)
        call (reader-accum-new)]
    (accumulator-push call (vs-foreign-leaf path nm))
    (loop [i 0]
      (when (< i n)
        (accumulator-push params (reader-symbol (str "a" i)))
        (accumulator-push call (reader-symbol (str "a" i)))
        (recur (+ i 1))))
    (make-list (accumulator-4 (reader-symbol "defn") (reader-symbol (str "wasm$" (vs-foreign-safe-name nm))) (make-vector params)
                              (vs-foreign-body (make-list call) init)))))
;; the name a binding carries: the export's, each byte a symbol cannot hold (anything but a letter, a digit and
;; - _ ! ? * + < > =) made `_` — wit-bindgen's `vs:shapes/api@0.1.0#upper` is bound as `wasm$vs_shapes_api_0_1_0_upper`
(defn vs-foreign-safe-name [nm]
  (let [rd (wm-cursor nm)
        n (string-length nm)]
    (loop [i 0 out ""]
      (if (< i n)
        (let [b (vs.reader/cursor-peek-byte rd i)
              ok (or (and (>= b 97) (<= b 122)) (and (>= b 65) (<= b 90)) (and (>= b 48) (<= b 57))
                     (= b 45) (= b 95) (= b 33) (= b 63) (= b 42) (= b 43) (= b 60) (= b 62) (= b 61))]
          (recur (+ i 1) (str out (if ok (subs nm i (+ i 1)) "_"))))
        out))))
;; the foreign name of export nm: `wasm:<path>/<nm>`, or `wasm:<path>//<nm>` when nm holds a '/' (THE LINK reads the
;; path to the first `//`, boot.vs $lk_fres)
(defn vs-foreign-leaf [path nm]
  (vs.reader-host/sym (if (< (vs-str-index nm "/") 0) nm (str "/" nm)) (str "wasm:" path)))
;; a binding's body: the call, after `(wasm$$init!)` when the module is a reactor (init)
(defn vs-foreign-body [call init]
  (if init
    (make-list (accumulator-3 (reader-symbol "do") (make-list (accumulator-1 (reader-symbol "wasm$$init!"))) call))
    call))
;; a reactor's `_initialize` (emscripten, tinygo, the Go toolchain's c-shared), run once before the first call through
;; any binding: `(def wasm$$inited (atom false))` `(defn wasm$$init! [] (when-not (deref wasm$$inited) (reset! wasm$$inited
;; true) (wasm:<path>/_initialize)))`, pushed onto forms when the module exports `_initialize`; -> whether it does
(defn vs-foreign-init [path exports forms]
  (if (nil? (wm-export-of exports "_initialize" 0))
    false
    (let [st (reader-symbol "wasm$$inited")]
      (accumulator-push forms (make-list (accumulator-3 (reader-symbol "def") st
                                           (make-list (accumulator-2 (reader-symbol "atom") false)))))
      (accumulator-push forms (make-list (accumulator-4 (reader-symbol "defn") (reader-symbol "wasm$$init!") (make-vector (reader-accum-new))
                                           (make-list (accumulator-4 (reader-symbol "when-not")
                                                        (make-list (accumulator-2 (reader-symbol "deref") st))
                                                        (make-list (accumulator-3 (reader-symbol "reset!") st true))
                                                        (make-list (accumulator-1 (vs-foreign-leaf path "_initialize"))))))))
      true)))
;; the exported globals' getters (pushed onto forms) and the memory marker, onto the bound string
(defn vs-foreign-tail [bound path exports forms]
  (let [n (form-count exports)]
    (loop [i 0 b bound]
      (if (< i n)
        (let [e (form-nth exports i)
              k (form-nth e 1)]
          (cond
            (and (= k 3) (not (vs-bound-has? b (vs-foreign-safe-name (form-nth e 0)))))
              (do (accumulator-push forms (vs-foreign-defn path (form-nth e 0) 0 false))
                  (recur (+ i 1) (str b (vs-foreign-safe-name (form-nth e 0)) "|")))
            (= k 2) (recur (+ i 1) (str b "@mem|"))
            :else (recur (+ i 1) b)))
        b))))

;; ── W5: :bind validated against the module (G2 / G3) ──
;; the declared [params results] of a :bind signature [t… -> r…] (`none` / `void`, or nothing after `->`: no result)
(defn vs-bind-type-name [x]
  (cond (reader-symbol? x) (reader-symbol-name x)
        (reader-keyword? x) (.-name x)
        :else (vs-form-to-string x)))
(defn vs-bind-sig-types [sig]
  (let [n (if (form-vector? sig) (form-count sig) 0)
        k (vs-bind-sig-arity sig)]
    (loop [i 0 ps (reader-accum-new) rs (reader-accum-new)]
      (if (< i n)
        (let [t (vs-bind-type-name (form-nth sig i))]
          (cond
            (= i k) (recur (+ i 1) ps rs)
            (< i k) (recur (+ i 1) (reader-accum-push ps t) rs)
            (or (= t "none") (= t "void")) (recur (+ i 1) ps rs)
            :else (recur (+ i 1) ps (reader-accum-push rs t))))
        (accumulator-2 ps rs)))))
(defn vs-sig-text [ps rs]
  (str "[" (vs-join-names ps " ") (if (> (form-count ps) 0) " " "") "-> "
       (if (= (form-count rs) 0) "none" (vs-join-names rs " ")) "]"))
(defn vs-types-eq? [a b]
  (let [n (form-count a)]
    (if (= n (form-count b))
      (loop [i 0] (if (< i n) (if (= (form-nth a i) (form-nth b i)) (recur (+ i 1)) false) true))
      false)))
(defn vs-scalar-type? [t] (or (= t "i32") (= t "i64") (= t "f32") (= t "f64")))
(defn vs-bind-check-types [mns key-name d]
  (let [all (accumulator-concat (form-nth d 0) (form-nth d 1))
        n (form-count all)]
    (loop [i 0]
      (when (< i n)
        (when (not (vs-scalar-type? (form-nth all i)))
          (vs-compile-error! (str ":require-wasm " mns " — :bind " key-name ": type " (form-nth all i)
                                  " is not a scalar (i32 i64 f32 f64); pointers, strings and byte arrays need W6's"
                                  " shared-memory marshaling")))
        (recur (+ i 1))))))
;; a :bind key's text: `ctr.inc`, or `ctr/inc` spelled the same
(defn vs-sym-text [k]
  (let [sn (reader-symbol-ns k)]
    (if sn (str sn "." (reader-symbol-name k)) (reader-symbol-name k))))
;; each key `<alias>.<export>` names a function export whose type is the declared signature, every declared type a
;; scalar → the bound names, in :bind's order
(defn vs-bind-validate [wm types ftypes exports]
  (let [mns (vs.analyzer-scope/nsmod-ns wm)
        alias (vs.analyzer-scope/nsmod-alias wm)
        entries (vs-bind-map-entries (vs.analyzer-scope/nsmod-bind wm))
        n (form-count entries)
        out (reader-accum-new)]
    (loop [i 0]
      (if (< i n)
        (let [ent (form-nth entries i)
              k (bind-entry-key ent)
              key-name (if (reader-symbol? k) (vs-sym-text k) (vs-form-to-string k))
              dot (vs-str-index key-name ".")
              nm (if (< dot 0) key-name (substring-from key-name (+ dot 1)))
              ap (if (< dot 0) nil (subs key-name 0 dot))
              sig (wm-sig types ftypes exports nm)
              d (vs-bind-sig-types (bind-entry-sig ent))]
          (when (and alias ap (not (= ap alias)))
            (vs-compile-error! (str ":require-wasm " mns " — :bind " key-name ": the key names alias " ap
                                    ", this module's alias is " alias)))
          (when (nil? sig)
            (vs-compile-error! (str ":require-wasm " mns " — :bind " key-name ": " (vs.analyzer-scope/nsmod-from wm)
                                    " has no function export \"" nm "\" (its functions: "
                                    (vs-join-names (wm-export-names exports 0) " ") ")")))
          (vs-bind-check-types mns key-name d)
          (when (not (and (vs-types-eq? (form-nth d 0) (form-nth sig 0)) (vs-types-eq? (form-nth d 1) (form-nth sig 1))))
            (vs-compile-error! (str ":require-wasm " mns " — :bind " key-name " declares "
                                    (vs-sig-text (form-nth d 0) (form-nth d 1)) "; the module's " nm " is "
                                    (vs-sig-text (form-nth sig 0) (form-nth sig 1)))))
          (accumulator-push out nm)
          (recur (+ i 1)))
        out))))

;; ── W5: one :require-wasm module's binding forms → [forms bound] ──
;; :bind given → its validated entries, else every function export; then every exported global (a 0-arity getter)
;; and the memory marker
(defn vs-wasm-module-forms [wm]
  (let [path (vs.analyzer-scope/nsmod-from wm)
        mns (vs.analyzer-scope/nsmod-ns wm)
        s (vs-foreign-bytes ":require-wasm" wm path)
        why (wm-refusal s)]
    (when why
      (vs-compile-error! (str ":require-wasm " mns " — " path ": " why)))
    (let [types (wm-types s)
          ftypes (wm-ftypes s)
          exports (wm-exports s)
          names (if (vs.analyzer-scope/nsmod-bind wm)
                  (vs-bind-validate wm types ftypes exports)
                  (wm-export-names exports 0))
          n (form-count names)
          forms (reader-accum-new)
          init (vs-foreign-init path exports forms)]
      (loop [i 0 bound "|"]
        (if (< i n)
          (let [nm (form-nth names i)]
            (accumulator-push forms (vs-foreign-defn path nm (form-count (form-nth (wm-sig types ftypes exports nm) 0)) init))
            (recur (+ i 1) (str bound (vs-foreign-safe-name nm) "|")))
          (accumulator-2 forms (vs-foreign-tail bound path exports forms)))))))

;; ── W7: the Node-era arms, lowered to the wasm leg ──
;; vs-synth-dispatch's bindings call a JS runtime: `(wasm-call inst "f" a…)`, `(wasm-memory-read-s32 mem p)`, … —
;; each becomes the foreign reference THE LINK merges: (wasm:P/f a…) · (wasm:P/@28 p) · …; `wasm-memory-of` and
;; `wasm-get-instance…` become nil (no instance object exists: the module is part of the program). A binding still
;; calling another `wasm-…` runtime fn — the string and list arms, which marshal through the module's memory (W6)
;; — becomes a stub whose call throws, naming why (vs-wit-lower-defn).
(defn vs-mem-op [hn]
  (cond
    (= hn "wasm-memory-read-s32") "28" (= hn "wasm-memory-read-u32") "28"
    (= hn "wasm-memory-read-f32") "2a" (= hn "wasm-memory-read-f64") "2b"
    (= hn "wasm-memory-write-s32") "36" (= hn "wasm-memory-write-u32") "36"
    (= hn "wasm-memory-write-f32") "38" (= hn "wasm-memory-write-f64") "39"
    :else nil))
(defn vs-foreign-supported? [x]
  (cond
    (reader-symbol? x)
      (let [nm (reader-symbol-name x)]
        (or (not (nil? (reader-symbol-ns x)))
            (not (string-starts-with? nm "wasm-"))
            (= nm "wasm-call") (= nm "wasm-memory-of") (= nm "wasm-get-instance")
            (= nm "wasm-get-instance-with-memory") (not (nil? (vs-mem-op nm)))))
    (or (form-list? x) (form-vector? x) (form-map? x) (form-set? x))
      (let [n (form-count x)]
        (loop [i 0] (if (< i n) (if (vs-foreign-supported? (form-nth x i)) (recur (+ i 1)) false) true)))
    :else true))
(defn vs-foreign-lower-items [x start path]
  (let [n (form-count x)]
    (loop [i start acc (reader-accum-new)]
      (if (< i n)
        (recur (+ i 1) (reader-accum-push acc (vs-foreign-lower (form-nth x i) path)))
        acc))))
(defn vs-foreign-lower-list [x path]
  (let [n (form-count x)
        h (if (> n 0) (form-nth x 0) nil)
        hn (if (and (not (nil? h)) (reader-symbol? h) (nil? (reader-symbol-ns h))) (reader-symbol-name h) nil)
        op (if (nil? hn) nil (vs-mem-op hn))]
    (cond
      (nil? hn) (make-list (vs-foreign-lower-items x 0 path))
      (= hn "wasm-call")
        (make-list (accumulator-concat (accumulator-1 (vs.reader-host/sym (form-nth x 2) (str "wasm:" path)))
                                       (vs-foreign-lower-items x 3 path)))
      (or (= hn "wasm-memory-of") (= hn "wasm-get-instance") (= hn "wasm-get-instance-with-memory")) nil
      op (make-list (accumulator-concat (accumulator-1 (vs.reader-host/sym (str "@" op) (str "wasm:" path)))
                                        (vs-foreign-lower-items x 2 path)))
      :else (make-list (vs-foreign-lower-items x 0 path)))))
(defn vs-foreign-lower [x path]
  (cond
    (form-list? x) (vs-foreign-lower-list x path)
    (form-vector? x) (make-vector (vs-foreign-lower-items x 0 path))
    (form-map? x) (reader-map (vs-foreign-lower-items x 0 path))
    :else x))
;; a binding whose shape needs a runtime this leg does not have: its call throws, naming why
(defn vs-wit-stub [f path]
  (make-list (accumulator-4 (form-nth f 0) (form-nth f 1) (form-nth f 2)
               (make-list (accumulator-2 (reader-symbol "throw")
                            (make-list (accumulator-3 (reader-symbol "ex-info")
                                         (str (reader-symbol-name (form-nth f 1)) ": this WIT signature marshals strings or"
                                              " lists through " path "'s memory (W6), which the wasm leg does not do")
                                         (reader-map (reader-accum-new)))))))))
(defn vs-wit-lower-defn [f path]
  (if (vs-foreign-supported? f) (vs-foreign-lower f path) (vs-wit-stub f path)))
;; (defn wasm$<name> …) of (defn <name> …)
(defn vs-foreign-rename [f]
  (let [n (form-count f)
        acc (reader-accum-new)]
    (accumulator-push acc (form-nth f 0))
    (accumulator-push acc (reader-symbol (str "wasm$" (reader-symbol-name (form-nth f 1)))))
    (loop [i 2]
      (when (< i n)
        (accumulator-push acc (form-nth f i))
        (recur (+ i 1))))
    (make-list acc)))
;; the interface's companion forms in the Node driver's order (its entry retired 2026-10-19): the type companions, then
;; `ok` / `err` when a param is a result — each lowered and renamed as a binding (vs-wit-module-forms)
(defn vs-wit-companion-forms [iface]
  (let [mk-list (fn [a] (make-list a))
        mk-vec (fn [a] (make-vector a))
        sym-fn (fn [nm] (reader-symbol nm))
        out (reader-accum-new)
        types (wit-types iface)
        ntypes (if (nil? types) 0 (form-count types))
        fns (wit-functions iface)]
    (loop [ti 0]
      (when (< ti ntypes)
        (let [cs (vs-synth-type-companions mk-list mk-vec sym-fn (form-nth types ti))
              nc (form-count cs)]
          (loop [ci 0]
            (when (< ci nc)
              (accumulator-push out (wit-form (form-nth cs ci)))
              (recur (+ ci 1)))))
        (recur (+ ti 1))))
    (when (accumulator-some? fns (fn [f] (accumulator-some? (wit-params f)
                                                            (fn [p] (let [t (wit-type p)] (and t (= (wit-kind t) "result")))))))
      (let [x (reader-symbol "x")
            e (reader-symbol "e")]
        (accumulator-push out (make-list (accumulator-4 (reader-symbol "defn") (reader-symbol "ok") (make-vector (accumulator-1 x))
                                                        (make-vector (accumulator-2 (vs-kw ":ok") x)))))
        (accumulator-push out (make-list (accumulator-4 (reader-symbol "defn") (reader-symbol "err") (make-vector (accumulator-1 e))
                                                        (make-vector (accumulator-2 (vs-kw ":err") e)))))))
    out))
;; the core export of WIT function nm: `nm`, else `<ns>:<pkg>/<iface>@<ver>#nm` (wit-bindgen's name for an exported
;; interface's function, the package pkg `<ns>:<pkg>@<ver>`), else without the version — or nil
(defn vs-wit-export-name [pkg iface nm exports]
  (let [at (if (nil? pkg) -1 (vs-str-index pkg "@"))
        base (if (< at 0) pkg (subs pkg 0 at))
        full (if (or (nil? pkg) (< at 0)) nil (str base "/" (wit-name iface) "@" (substring-from pkg (+ at 1)) "#" nm))
        bare (if (nil? pkg) nil (str base "/" (wit-name iface) "#" nm))]
    (cond (not (nil? (wm-export-of exports nm 0))) nm
          (and full (not (nil? (wm-export-of exports full 0)))) full
          (and bare (not (nil? (wm-export-of exports bare 0)))) bare
          :else nil)))
(defn vs-wit-missing! [nm exports mns path]
  (vs-compile-error! (str ":require-wit " mns " — " path " has no function export \"" nm
                          "\" for the WIT function " nm " (its functions: "
                          (vs-join-names (wm-export-names exports 0) " ") ")")))
;; every WIT function is a function export of the module (the bytes the .wit describes), by its own name
(defn vs-wit-check-exports [iface exports mns path]
  (let [fns (wit-functions iface)
        n (form-count fns)]
    (loop [i 0]
      (when (< i n)
        (let [nm (wit-name (form-nth fns i))]
          (when (nil? (vs-wit-export-name nil iface nm exports))
            (vs-wit-missing! nm exports mns path)))
        (recur (+ i 1))))))
;; the WIT section's forward calls — declared for the at-form rule (the gen2 window failure named
;; vs-wit-type-data first; the whole cluster is declared together).
(declare vs-wit-type-data wit-target wit-type-def vs-acc-call wit-package)
;; ── W7: the Canonical ABI (vs.wasm.cabi, vs/src/vs/wasm/cabi.vs) ──
;; A WIT type as the data vs.wasm.cabi reads: a primitive its keyword; [:list T] [:option T] [:result T E] [:tuple [T …]];
;; a named type resolved inside the interface — record [:record [[:f T] …]], variant [:variant [[:c T-or-nil] …]], enum
;; [:enum [:a …]], flags [:flags [:a …]], an alias its target. A name the interface does not define (a `use`d type, a
;; resource) is a compile error.
(defn vs-wit-types-data [ts iface mns]
  (let [n (form-count ts)
        acc (reader-accum-new)]
    (loop [i 0]
      (when (< i n)
        (accumulator-push acc (vs-wit-type-data (form-nth ts i) iface mns))
        (recur (+ i 1))))
    (make-vector acc)))
(defn vs-wit-names-data [xs]
  (let [n (form-count xs)
        acc (reader-accum-new)]
    (loop [i 0]
      (when (< i n)
        (accumulator-push acc (vs-kw (str ":" (form-nth xs i))))
        (recur (+ i 1))))
    (make-vector acc)))
(defn vs-wit-named-data [d nm iface mns]
  (let [k (if (nil? d) nil (wit-kind d))]
    (cond
      (nil? d) (vs-compile-error! (str ":require-wit " mns " — the type " nm " is not defined in interface " (wit-name iface)
                                       " (a `use`d type or a resource is not supported)"))
      (= k "record")
        (let [fs (wit-fields d) n (form-count fs) acc (reader-accum-new)]
          (loop [i 0]
            (when (< i n)
              (accumulator-push acc (make-vector (accumulator-2 (vs-kw (str ":" (wit-name (form-nth fs i))))
                                                                (vs-wit-type-data (wit-type (form-nth fs i)) iface mns))))
              (recur (+ i 1))))
          (make-vector (accumulator-2 (vs-kw ":record") (make-vector acc))))
      (= k "variant")
        (let [cs (wit-cases d) n (form-count cs) acc (reader-accum-new)]
          (loop [i 0]
            (when (< i n)
              (accumulator-push acc (make-vector (accumulator-2 (vs-kw (str ":" (wit-name (form-nth cs i))))
                                                                (vs-wit-type-data (wit-type (form-nth cs i)) iface mns))))
              (recur (+ i 1))))
          (make-vector (accumulator-2 (vs-kw ":variant") (make-vector acc))))
      (= k "enum") (make-vector (accumulator-2 (vs-kw ":enum") (vs-wit-names-data (wit-members d))))
      (= k "flags") (make-vector (accumulator-2 (vs-kw ":flags") (vs-wit-names-data (wit-members d))))
      (= k "alias") (vs-wit-type-data (wit-target d) iface mns)
      :else (vs-compile-error! (str ":require-wit " mns " — the type " nm " is a " k ", which the Canonical ABI here does not lower")))))
(defn vs-wit-type-data [t iface mns]
  (let [k (if (nil? t) nil (wit-kind t))]
    (cond
      (nil? t) nil
      (= k "prim") (vs-kw (str ":" (wit-name t)))
      (= k "list") (make-vector (accumulator-2 (vs-kw ":list") (vs-wit-type-data (wit-inner t) iface mns)))
      (= k "option") (make-vector (accumulator-2 (vs-kw ":option") (vs-wit-type-data (wit-inner t) iface mns)))
      (= k "result") (make-vector (accumulator-3 (vs-kw ":result") (vs-wit-type-data (wit-ok t) iface mns)
                                                 (vs-wit-type-data (wit-error-type t) iface mns)))
      (= k "tuple") (make-vector (accumulator-2 (vs-kw ":tuple") (vs-wit-types-data (wit-items t) iface mns)))
      (= k "ref") (vs-wit-named-data (wit-type-def iface (wit-name t)) (wit-name t) iface mns)
      :else (vs-compile-error! (str ":require-wit " mns " — the type " (wit-name t)
                                    "<…> is not a WIT type the Canonical ABI here lowers")))))
;; {:name "f" :params [T …] :result T-or-nil} of a WIT function
(defn vs-wit-fn-data [f iface mns]
  (let [ps (wit-params f)
        n (form-count ps)
        acc (reader-accum-new)]
    (loop [i 0]
      (when (< i n)
        (accumulator-push acc (vs-wit-type-data (wit-type (form-nth ps i)) iface mns))
        (recur (+ i 1))))
    (reader-map (accumulator-concat (accumulator-4 (vs-kw ":name") (wit-name f) (vs-kw ":params") (make-vector acc))
                                    (accumulator-2 (vs-kw ":result") (vs-wit-type-data (wit-result f) iface mns))))))
;; (fn [x0 … x<n-1>] (leaf x0 …)) — past eight params `(fn [& xs] (let [[x0 … x<n-1>] xs] (leaf x0 …)))`, as
;; vs.wasm.cabi/call-export applies it and an anonymous fn of nine fixed params or more is no target of `apply`
;; (MEASURED 2026-10-19 on the committed builder: ArityException at 9 and 12, a defn of 12 applied fine)
(defn vs-wit-core-fn [path ex n]
  (let [params (reader-accum-new)
        call (reader-accum-new)]
    (accumulator-push call (vs-foreign-leaf path ex))
    (loop [i 0]
      (when (< i n)
        (accumulator-push params (reader-symbol (str "x" i)))
        (accumulator-push call (reader-symbol (str "x" i)))
        (recur (+ i 1))))
    (if (> n 8)
      (let [xs (reader-symbol "xs")]
        (make-list (accumulator-3 (reader-symbol "fn") (make-vector (accumulator-2 (reader-symbol "&") xs))
                                  (make-list (accumulator-3 (reader-symbol "let")
                                                            (make-vector (accumulator-2 (make-vector params) xs))
                                                            (make-list call))))))
      (make-list (accumulator-3 (reader-symbol "fn") (make-vector params) (vs-foreign-body (make-list call) false))))))
;; (def wasm$$ops (vs.wasm.cabi/make-ops {:load-u8 (fn [p] (wasm:<path>/@2d p)) … :realloc (fn [a b c d] (… cabi_realloc …))}))
;; — the module's memory through THE LINK's accessors, its allocator when it exports `cabi_realloc` (else nil)
(defn vs-wit-ops-form [path realloc?]
  (let [p (reader-symbol "p")
        v (reader-symbol "v")
        kv (reader-accum-new)
        ld (fn [k op] (accumulator-push kv (vs-kw k))
                      (accumulator-push kv (make-list (accumulator-3 (reader-symbol "fn") (make-vector (accumulator-1 p))
                                                                     (vs-acc-call path op (accumulator-1 p))))))
        st (fn [k op] (accumulator-push kv (vs-kw k))
                      (accumulator-push kv (make-list (accumulator-3 (reader-symbol "fn") (make-vector (accumulator-2 p v))
                                                                     (vs-acc-call path op (accumulator-2 p v))))))]
    (ld ":load-u8" "2d") (ld ":load-s8" "2c") (ld ":load-u16" "2f") (ld ":load-s16" "2e") (ld ":load-i32" "28")
    (ld ":load-f32" "2a") (ld ":load-f64" "2b")
    (st ":store-u8" "3a") (st ":store-u16" "3b") (st ":store-i32" "36") (st ":store-f32" "38") (st ":store-f64" "39")
    (accumulator-push kv (vs-kw ":realloc"))
    (accumulator-push kv (if realloc? (vs-wit-core-fn path "cabi_realloc" 4) nil))
    (make-list (accumulator-3 (reader-symbol "def") (reader-symbol "wasm$$ops")
                 (make-list (accumulator-2 (vs.reader-host/sym "make-ops" "vs.wasm.cabi") (reader-map kv)))))))
;; one WIT function's binding: `(defn wasm$<name> [a0 …] (vs.wasm.cabi/call-export wasm$$ops '<its data> <core fn>
;; <post-return fn or nil> [a0 …]))` — the core fn calls the export (vs-wit-export-name) with its core arity (the module's
;; own type), the post-return fn the export's `cabi_post_` when the module exports one
(defn vs-wit-binding [path f ex-of sig-of fdata init]
  (let [nm (wit-name f)
        ex (ex-of nm)
        np (form-count (form-nth (sig-of ex) 0))
        post (str "cabi_post_" ex)
        psig (sig-of post)
        n (form-count (wit-params f))
        params (reader-accum-new)]
    (loop [i 0]
      (when (< i n)
        (accumulator-push params (reader-symbol (str "a" i)))
        (recur (+ i 1))))
    (make-list (accumulator-4 (reader-symbol "defn") (reader-symbol (str "wasm$" nm)) (make-vector params)
                 (vs-foreign-body
                   (make-list (accumulator-concat
                                (accumulator-4 (vs.reader-host/sym "call-export" "vs.wasm.cabi") (reader-symbol "wasm$$ops")
                                               (make-list (accumulator-2 (reader-symbol "quote") (fdata f)))
                                               (vs-wit-core-fn path ex np))
                                (accumulator-2 (if (nil? psig) nil (vs-wit-core-fn path post (form-count (form-nth psig 0))))
                                               (make-vector params))))
                   init)))))
;; ── W7: one :require-wit module's binding forms → [forms bound] ──
;; the reactor's init (vs-foreign-init), the ops, the companions (each lowered and renamed), one binding per WIT
;; function (vs-wit-binding), the exported globals' getters and the memory marker (vs-foreign-tail)
(defn vs-wit-module-forms [wm]
  (let [mns (vs.analyzer-scope/nsmod-ns wm)
        path (vs.analyzer-scope/nsmod-from wm)
        wit-path (vs.analyzer-scope/nsmod-wit wm)
        s (vs-foreign-bytes ":require-wit" wm path)
        why (wm-refusal s)]
    (when why
      (vs-compile-error! (str ":require-wit " mns " — " path ": " why)))
    (let [ast (vs-wit-parse (vs-wit-read-file wit-path mns) wit-path)
          iface (vs-pick-interface ast wm)]
      (when (nil? iface)
        (vs-compile-error! (str ":require-wit " mns " — no interface found in " wit-path
                                (if (vs.analyzer-scope/nsmod-interface wm)
                                  (str " (looking for \"" (vs.analyzer-scope/nsmod-interface wm) "\")") ""))))
      (let [types (wm-types s)
            ftypes (wm-ftypes s)
            exports (wm-exports s)
            pkg (wit-package ast)
            forms (reader-accum-new)
            init (vs-foreign-init path exports forms)
            raw (vs-wit-companion-forms iface)
            nraw (form-count raw)
            fns (wit-functions iface)
            nf (form-count fns)
            ;; vs-wit-binding's module context as three closures: a call of seven args or more from a compiler member
            ;; is a spread no member reaches (MEASURED on build 2's gen2: `RUN-TRIP … vs.analyzer/vs-wit-binding &9`,
            ;; every :require-wit compile `X 2 0 … vs.core/strict-equal?`), and a member closure of five captures or
            ;; more packs them through a `vector` no member reaches (core.vs prog-h-lzst; MEASURED on build 3's gen2:
            ;; `X 2 0 … vs.core/__vs-eveVectorRaw`), so each captures at most three and a missing export is refused
            ;; in the loop below
            ex-of (fn [nm] (vs-wit-export-name pkg iface nm exports))
            sig-of (fn [x] (wm-sig types ftypes exports x))
            fdata (fn [f] (vs-wit-fn-data f iface mns))]
        (accumulator-push forms (vs-wit-ops-form path (not (nil? (wm-export-of exports "cabi_realloc" 0)))))
        (loop [i 0 bound "|"]
          (if (< i nraw)
            (let [f (form-nth raw i)]
              (accumulator-push forms (vs-foreign-rename (vs-wit-lower-defn f path)))
              (recur (+ i 1) (str bound (reader-symbol-name (form-nth f 1)) "|")))
            (loop [j 0 bound bound]
              (if (< j nf)
                (let [f (form-nth fns j)]
                  (when (nil? (ex-of (wit-name f))) (vs-wit-missing! (wit-name f) exports mns path))
                  (accumulator-push forms (vs-wit-binding path f ex-of sig-of fdata init))
                  (recur (+ j 1) (str bound (wit-name f) "|")))
                (accumulator-2 forms (vs-foreign-tail bound path exports forms))))))))))

;; ── the ns form's foreign modules, analyzed (vs-ns) ──
;; a module's [forms bound] analyzed in its own namespace onto acc; its bound names recorded on its NSMOD (the
;; threaded context's — the one every later form resolves against)
(defn vs-foreign-analyze [acc wm fb scope opts]
  (let [mctx (vs.analyzer-scope/nsc-new (vs.analyzer-scope/nsmod-ns wm))
        forms (form-nth fb 0)
        n (form-count forms)]
    (vs.analyzer-scope/nsmod-set-bound! wm (form-nth fb 1))
    (loop [i 0]
      (when (< i n)
        (accumulator-push acc (vs-analyze (form-nth forms i) scope mctx opts))
        (recur (+ i 1))))
    nil))
;; [ns-node binding-node…]
(defn vs-foreign-nodes [node ctx scope opts]
  (let [acc (reader-accum-new)
        wms (vs.analyzer-scope/nsc-wasm-modules ctx)
        tms (vs.analyzer-scope/nsc-wit-modules ctx)
        nw (vs.analyzer-scope/nsmod-count wms)
        nt (vs.analyzer-scope/nsmod-count tms)]
    (accumulator-push acc node)
    (loop [i 0]
      (when (< i nw)
        (let [wm (vs.analyzer-scope/nsmod-at wms i)]
          (vs-foreign-analyze acc wm (vs-wasm-module-forms wm) scope opts))
        (recur (+ i 1))))
    (loop [i 0]
      (when (< i nt)
        (let [wm (vs.analyzer-scope/nsmod-at tms i)]
          (vs-foreign-analyze acc wm (vs-wit-module-forms wm) scope opts))
        (recur (+ i 1))))
    acc))

;; ── references into a foreign module (vs-analyze-symbol's qualified branch) ──
;; the :require-wasm / :require-wit module of ns whose namespace is tns, or nil
(defn vs-foreign-find [l tns]
  (let [n (vs.analyzer-scope/nsmod-count l)]
    (loop [i 0]
      (if (< i n)
        (let [m (vs.analyzer-scope/nsmod-at l i)]
          (if (= (vs.analyzer-scope/nsmod-ns m) tns) m (recur (+ i 1))))
        nil))))
(defn vs-foreign-mod [ns tns]
  (let [w (vs-foreign-find (vs.analyzer-scope/nsc-wasm-modules ns) tns)]
    (if (nil? w) (vs-foreign-find (vs.analyzer-scope/nsc-wit-modules ns) tns) w)))
;; a module memory's accessor names → the opcode THE LINK's accessor takes
(defn vs-mem-accessor [nm]
  (cond
    (= nm "mem-read-u8") "2d" (= nm "mem-read-s8") "2c" (= nm "mem-read-u16") "2f" (= nm "mem-read-s16") "2e"
    (= nm "mem-read-i32") "28" (= nm "mem-read-s32") "28" (= nm "mem-read-f32") "2a" (= nm "mem-read-f64") "2b"
    (= nm "mem-write-u8!") "3a" (= nm "mem-write-u16!") "3b" (= nm "mem-write-i32!") "36"
    (= nm "mem-write-f32!") "38" (= nm "mem-write-f64!") "39" (= nm "mem-size") "3f"
    :else nil))
;; `alias/nm`: the binding `<module-ns>/wasm$nm`; an accessor name on a module whose memory is exported: the
;; accessor; any other name the ns form bound nothing for: a compile error. (No bound names yet — the module's
;; ns form not analyzed by vs-ns — keeps the plain qualified name.)
(defn vs-foreign-ref [fm nm]
  (let [bound (vs.analyzer-scope/nsmod-bound fm)
        mns (vs.analyzer-scope/nsmod-ns fm)
        op (vs-mem-accessor nm)]
    (cond
      (nil? bound) (let [q (string-concat-3 mns "/" nm)] (make-var-node (__vs-internId q) q))
      (vs-bound-has? bound nm) (let [q (str mns "/wasm$" nm)] (make-var-node (__vs-internId q) q))
      (and (not (nil? op)) (vs-bound-has? bound "@mem"))
        (let [q (str "wasm:" (vs.analyzer-scope/nsmod-from fm) "/@" op)] (make-var-node (__vs-internId q) q))
      :else
        (vs-compile-error! (str "Unable to resolve symbol: " mns "/" nm " — the ns form binds no " nm " from "
                                (vs.analyzer-scope/nsmod-from fm) " (bound: " (vs-bound-text bound) ")")))))

;; ── the wasm-interop forms (vs-analyze-list) ──
;; the op of a head in the `wasm` namespace — `wasm/x` when `wasm` is no alias of ns, `vs.wasm/x`, or `w/x` for an
;; alias w of vs.wasm — else nil. VSv1's `w/deflayout` spelling (macros.js:2245 `['w/deflayout', w_deflayout_]`,
;; test/vs/w8_macro_test.mjs) is the one form `w` names when it is no alias: `w/deflayout` is `wasm/deflayout`, and no
;; other `w/x` is a wasm op (a namespace of the program named `w` keeps its own functions) — L11 C22
(defn vs-wasm-op [head ns]
  (let [sns (reader-symbol-ns head)]
    (cond
      (nil? sns) nil
      (= sns "vs.wasm") (reader-symbol-name head)
      (= (vs.analyzer-scope/nsc-resolve-alias ns sns) "vs.wasm") (reader-symbol-name head)
      (and (= sns "wasm") (nil? (vs.analyzer-scope/nsc-resolve-alias ns "wasm"))) (reader-symbol-name head)
      (and (= sns "w") (= (reader-symbol-name head) "deflayout") (nil? (vs.analyzer-scope/nsc-resolve-alias ns "w")))
        (reader-symbol-name head)
      :else nil)))
;; the symbol <L><suffix> in L's namespace
(defn vs-suffix-sym [l suffix]
  (let [sn (reader-symbol-ns l)]
    (if sn
      (vs.reader-host/sym (str (reader-symbol-name l) suffix) sn)
      (reader-symbol (str (reader-symbol-name l) suffix)))))
(defn vs-form-tail [form start]
  (let [n (form-count form)]
    (loop [i start acc (reader-accum-new)]
      (if (< i n) (recur (+ i 1) (reader-accum-push acc (form-nth form i))) acc))))
;; (.m alias a…) → (alias/m a…) when alias names a foreign module of ns and is no local; else nil
(defn vs-foreign-dot [form uname scope ns]
  (let [t (form-nth form 1)]
    (if (and (reader-symbol? t) (nil? (reader-symbol-ns t)) (not (scope-local scope (reader-symbol-name t))))
      (let [tns (vs.analyzer-scope/nsc-resolve-alias ns (reader-symbol-name t))]
        (if (and (not (nil? tns)) (not (nil? (vs-foreign-mod ns tns))))
          (make-list (accumulator-concat (accumulator-1 (vs.reader-host/sym (substring-from uname 1) (reader-symbol-name t)))
                                         (vs-form-tail form 2)))
          nil))
      nil)))
;; the form a wasm-interop list is rewritten to, or nil (not one):
;;   (wasm/call f a…) → (f a…) · (.m alias a…) → (alias/m a…) · (wasm/deflayout …) → its defs (vs-deflayout-form)
;;   (wasm/read p L) → (L-read p) · (wasm/read-field p L k) → (L-read-field p k) · (wasm/write p L m) → (L-write! p m)
(defn vs-foreign-form [form head uname scope ns]
  (if uname
    (if (and (starts-with uname ".") (> (string-length uname) 1) (not (starts-with uname ".-")) (> (form-count form) 1))
      (vs-foreign-dot form uname scope ns)
      nil)
    (let [op (vs-wasm-op head ns)
          n (form-count form)]
      (cond
        (nil? op) nil
        (and (= op "call") (> n 1)) (make-list (vs-form-tail form 1))
        (= op "deflayout") (vs-deflayout-form form ns)
        (and (= op "read") (= n 3))
          (make-list (accumulator-2 (vs-suffix-sym (form-nth form 2) "-read") (form-nth form 1)))
        (and (= op "read-field") (= n 4))
          (make-list (accumulator-3 (vs-suffix-sym (form-nth form 2) "-read-field") (form-nth form 1) (form-nth form 3)))
        (and (= op "write") (= n 4))
          (make-list (accumulator-3 (vs-suffix-sym (form-nth form 2) "-write!") (form-nth form 1) (form-nth form 3)))
        :else nil))))

;; ── W8 deflayout ──
;; (wasm/deflayout Name [[:f :type & {:align n :offset n}] …] opts?) — or the fields flat, [:f :type :g :type …];
;; opts a map or trailing pairs: :memory <alias of a module whose memory is exported> (else the program's own
;; memory), :packed true, :align n, :size n. Types :u8 :s8 :u16 :s16 :u32 :s32 (:i32) :f32 :f64, :bool (one byte)
;; and :ptr (a u32). C layout: each field at the next multiple of its alignment (its size; 1 when :packed; a field
;; :align overrides), a field :offset absolute; the size rounded up to the largest alignment (layout :align
;; overrides). Overlapping fields and a :size other than the computed one are compile errors (G13 / G14).
;; → (do (def Name-size n) (def Name-fields [{:name :type :offset :size} …]) (defn Name-read [p] {…})
;;       (defn Name-read-field [p k] …) (defn Name-write! [p m] …))
(defn vs-lay-size [t]
  (cond
    (or (= t "u8") (= t "s8") (= t "bool")) 1
    (or (= t "u16") (= t "s16")) 2
    (or (= t "u32") (= t "s32") (= t "i32") (= t "f32") (= t "ptr")) 4
    (= t "f64") 8
    :else 0))
(defn vs-kw-text [x] (if (reader-keyword? x) (.-name x) (if (reader-symbol? x) (reader-symbol-name x) (vs-form-to-string x))))
;; the option k of an options map form, else of trailing pairs from index start, else nil
(defn vs-opt-get [form start k]
  (let [n (form-count form)
        m (if (and (< start n) (form-map? (form-nth form start))) (form-nth form start) nil)]
    (if m
      (let [mn (form-count m)]
        (loop [i 0] (if (< i mn) (if (= (vs-kw-text (form-nth m i)) k) (form-nth m (+ i 1)) (recur (+ i 2))) nil)))
      (loop [i start] (if (< (+ i 1) n) (if (= (vs-kw-text (form-nth form i)) k) (form-nth form (+ i 1)) (recur (+ i 2))) nil)))))
;; the fields as [name type size align offset-or-nil]
(defn vs-lay-fields [lname fs packed]
  (let [n (form-count fs)
        nested (and (> n 0) (form-vector? (form-nth fs 0)))
        step (if nested 1 2)]
    (loop [i 0 acc (reader-accum-new)]
      (if (< i n)
        (let [fname (vs-kw-text (if nested (form-nth (form-nth fs i) 0) (form-nth fs i)))
              t (vs-kw-text (if nested (form-nth (form-nth fs i) 1) (form-nth fs (+ i 1))))
              sz (vs-lay-size t)
              fa (if nested (vs-opt-get (form-nth fs i) 2 "align") nil)
              fo (if nested (vs-opt-get (form-nth fs i) 2 "offset") nil)]
          (when (= sz 0)
            (vs-compile-error! (str "deflayout " lname " — field :" fname " has type :" t
                                    " (supported: :u8 :s8 :u16 :s16 :u32 :s32 :i32 :f32 :f64 :bool :ptr)")))
          (recur (+ i step) (reader-accum-push acc (accumulator-5 fname t sz (if fa fa (if packed 1 sz)) fo))))
        acc))))
;; [fields-with-offsets size]: each [name type size align offset]
(defn vs-lay-place [lname fields lalign want]
  (let [n (form-count fields)]
    (loop [i 0 cur 0 mx 1 acc (reader-accum-new)]
      (if (< i n)
        (let [f (form-nth fields i)
              off (if (nil? (form-nth f 4)) (align-up cur (form-nth f 3)) (form-nth f 4))]
          (recur (+ i 1) (if (> (+ off (form-nth f 2)) cur) (+ off (form-nth f 2)) cur) (if (> (form-nth f 3) mx) (form-nth f 3) mx)
                 (reader-accum-push acc (accumulator-5 (form-nth f 0) (form-nth f 1) (form-nth f 2) (form-nth f 3) off))))
        (let [size (align-up cur (if lalign lalign mx))]
          (vs-lay-overlap lname acc)
          (when (and want (not (= want size)))
            (vs-compile-error! (str "deflayout " lname " — :size " want " but the fields lay out in " size " bytes")))
          (accumulator-2 acc size))))))
(defn vs-lay-overlap [lname fields]
  (let [n (form-count fields)]
    (loop [i 0]
      (when (< i n)
        (let [a (form-nth fields i)]
          (loop [j (+ i 1)]
            (when (< j n)
              (let [b (form-nth fields j)]
                (when (and (< (form-nth a 4) (+ (form-nth b 4) (form-nth b 2))) (< (form-nth b 4) (+ (form-nth a 4) (form-nth a 2))))
                  (vs-compile-error! (str "deflayout " lname " — fields :" (form-nth a 0) " and :" (form-nth b 0) " overlap"))))
              (recur (+ j 1)))))
        (recur (+ i 1))))))
;; the accessor `wasm:<path>/@<op>` applied to args
(defn vs-acc-call [path op args]
  (make-list (accumulator-concat (accumulator-1 (vs.reader-host/sym (str "@" op) (str "wasm:" path))) args)))
(defn vs-lay-read [path f p]
  (let [t (form-nth f 1)
        addr (make-list (accumulator-3 (reader-symbol "+") p (form-nth f 4)))]
    (cond
      (= t "u8") (vs-acc-call path "2d" (accumulator-1 addr))
      (= t "s8") (vs-acc-call path "2c" (accumulator-1 addr))
      (= t "u16") (vs-acc-call path "2f" (accumulator-1 addr))
      (= t "s16") (vs-acc-call path "2e" (accumulator-1 addr))
      (= t "f32") (vs-acc-call path "2a" (accumulator-1 addr))
      (= t "f64") (vs-acc-call path "2b" (accumulator-1 addr))
      (= t "bool") (make-list (accumulator-2 (reader-symbol "not")
                                (make-list (accumulator-3 (reader-symbol "=") 0 (vs-acc-call path "2d" (accumulator-1 addr))))))
      (or (= t "u32") (= t "ptr"))
        (let [v (reader-symbol "v")]
          (make-list (accumulator-3 (reader-symbol "let") (make-vector (accumulator-2 v (vs-acc-call path "28" (accumulator-1 addr))))
                       (make-list (accumulator-4 (reader-symbol "if") (make-list (accumulator-3 (reader-symbol "<") v 0))
                                    (make-list (accumulator-3 (reader-symbol "+") v 4294967296)) v)))))
      :else (vs-acc-call path "28" (accumulator-1 addr)))))
(defn vs-lay-write [path f p v]
  (let [t (form-nth f 1)
        addr (make-list (accumulator-3 (reader-symbol "+") p (form-nth f 4)))]
    (cond
      (or (= t "u8") (= t "s8")) (vs-acc-call path "3a" (accumulator-2 addr v))
      (= t "bool") (vs-acc-call path "3a" (accumulator-2 addr (make-list (accumulator-4 (reader-symbol "if") v 1 0))))
      (or (= t "u16") (= t "s16")) (vs-acc-call path "3b" (accumulator-2 addr v))
      (= t "f32") (vs-acc-call path "38" (accumulator-2 addr v))
      (= t "f64") (vs-acc-call path "39" (accumulator-2 addr v))
      :else (vs-acc-call path "36" (accumulator-2 addr v)))))
;; the memory a layout reads: :memory <alias> → that module's path (its memory exported), else "" (the program's own)
(defn vs-lay-path [lname mem ns]
  (if (nil? mem)
    ""
    (let [a (vs-kw-text mem)
          tns (vs.analyzer-scope/nsc-resolve-alias ns a)
          fm (if (nil? tns) nil (vs-foreign-mod ns tns))]
      (when (or (nil? fm) (not (vs-bound-has? (vs.analyzer-scope/nsmod-bound fm) "@mem")))
        (vs-compile-error! (str "deflayout " lname " — :memory " a " names no :require-wasm / :require-wit module"
                                " of this namespace that exports its memory")))
      (vs.analyzer-scope/nsmod-from fm))))
(defn vs-deflayout-form [form ns]
  (let [lsym (form-nth form 1)
        lname (reader-symbol-name lsym)
        packed (vs-opt-get form 3 "packed")
        placed (vs-lay-place lname (vs-lay-fields lname (form-nth form 2) packed)
                             (vs-opt-get form 3 "align") (vs-opt-get form 3 "size"))
        fields (form-nth placed 0)
        n (form-count fields)
        path (vs-lay-path lname (vs-opt-get form 3 "memory") ns)
        p (reader-symbol "p") k (reader-symbol "k") m (reader-symbol "m")
        out (reader-accum-new)
        descs (reader-accum-new)
        rd (reader-accum-new)
        wr (reader-accum-new)]
    (loop [i 0 rmap (reader-map (reader-accum-new))]
      (if (< i n)
        (let [f (form-nth fields i)
              kw (vs-kw (str ":" (form-nth f 0)))]
          (accumulator-push descs (reader-map (accumulator-concat (accumulator-4 (vs-kw ":name") kw (vs-kw ":type") (vs-kw (str ":" (form-nth f 1))))
                                                                  (accumulator-4 (vs-kw ":offset") (form-nth f 4) (vs-kw ":size") (form-nth f 2)))))
          (accumulator-push rd (make-list (accumulator-3 (reader-symbol "=") k kw)))
          (accumulator-push rd (vs-lay-read path f p))
          (accumulator-push wr (make-list (accumulator-3 (reader-symbol "when") (make-list (accumulator-3 (reader-symbol "contains?") m kw))
                                                         (vs-lay-write path f p (make-list (accumulator-3 (vs.reader-host/sym "get" "clojure.core") m kw))))))
          (recur (+ i 1) (make-list (accumulator-4 (vs.reader-host/sym "assoc" "clojure.core") rmap kw (vs-lay-read path f p)))))
        (do
          (accumulator-push rd (vs-kw ":else"))
          (accumulator-push rd (make-list (accumulator-2 (reader-symbol "throw")
                                            (make-list (accumulator-3 (reader-symbol "ex-info")
                                                         (make-list (accumulator-3 (reader-symbol "str") (str lname ": no field ") k))
                                                         (reader-map (accumulator-2 (vs-kw ":field") k)))))))
          (accumulator-push wr nil)
          (accumulator-push out (reader-symbol "do"))
          (accumulator-push out (make-list (accumulator-3 (reader-symbol "def") (vs-suffix-sym lsym "-size") (form-nth placed 1))))
          (accumulator-push out (make-list (accumulator-3 (reader-symbol "def") (vs-suffix-sym lsym "-fields") (make-vector descs))))
          (accumulator-push out (make-list (accumulator-4 (reader-symbol "defn") (vs-suffix-sym lsym "-read") (make-vector (accumulator-1 p)) rmap)))
          (accumulator-push out (make-list (accumulator-4 (reader-symbol "defn") (vs-suffix-sym lsym "-read-field") (make-vector (accumulator-2 p k))
                                                          (make-list (accumulator-concat (accumulator-1 (reader-symbol "cond")) rd)))))
          (accumulator-push out (make-list (accumulator-4 (reader-symbol "defn") (vs-suffix-sym lsym "-write!") (make-vector (accumulator-2 p m))
                                                          (make-list (accumulator-concat (accumulator-1 (reader-symbol "do")) wr)))))
          (make-list out))))))
;; ══ end THE FOREIGN MODULES ══════════════════════════════════════════════════════════════════════════

;; ── vs-build-single-arity ───────────────────────────────────────────
;; Returns `{ fixed, hasRest, expander }` or nil. The expander is a variadic
;; closure that binds params by position into a FRESH map per expansion (no
;; shared accumulator) and hands the template to `vs-expand-template`.
;; The arity SHAPE — params → {pn, nfixed, restParam, body} or nil — is
;; split out of the expander so `vs-build-macro-fn`'s multi-arity
;; dispatcher can reach the expansion core WITHOUT `(apply ex args)`:
;; MEASURED, applying a wrapped variadic `.vs` closure trips its
;; declared-arity check ("Wrong arity: 1"). Both callers use the SAME
;; single code path, so they cannot drift.
;;
(defn single-arity-shape [params body-forms]
  (if (or (not (form-vector? params)) (= (js-length body-forms) 0))
    nil
    (let [np (form-count params)
          param-names (reader-accum-new)
          rest-param (loop [i 0]
                       (if (>= i np)
                         nil
                         (let [p (form-nth params i)]
                           (if (and (reader-symbol? p) (= (reader-symbol-name p) "&"))
                             (let [nxt (if (< (+ i 1) np) (form-nth params (+ i 1)) nil)]
                               (if (and nxt (reader-symbol? nxt)) (reader-symbol-name nxt) nil))
                             (do (when (reader-symbol? p) (accumulator-push param-names (reader-symbol-name p)))
                                 (recur (+ i 1)))))))
          body (if (= (js-length body-forms) 1) (js-nth body-forms 0) nil)]
      (if (nil? body)
        nil
        (accumulator-5 "macro-shape" param-names (js-length param-names) rest-param body)))))

;; the expansion core, taking the args as a JS array rather than as a
;; rest list.
;; `bindings` is a positional assoc (alternating k/v) rather than a
;; string-keyed JS dict, so it THREADS through the fold rather than being
;; mutated in place — the same shape reader.vs's own accumulator folds
;; use ("push RETURNS the accumulator"). Every binding key here is
;; distinct (one per fixed param name, plus the rest-param), which is the
;; invariant that lets a first-match scan stand in for a dict's
;; last-write-wins.
(defn expand-with-shape [shape argv]
  (let [pn (arity-shape-param-names shape)
        nfixed (arity-shape-fixed-count shape)
        rest-param (arity-shape-rest-param shape)
        nargs (js-length argv)
        fixed-bound (loop [i 0 b (template-bindings-new)]
                      (if (< i nfixed)
                        (recur (+ i 1)
                               (template-bindings-put b (js-nth pn i)
                                             (if (< i nargs) (js-nth argv i) nil)))
                        b))
        ;; `restList = [...args.slice(fixed)]; restList._type='list'` —
        ;; `js-slice … 0` resolves the accumulator handle to a plain array
        ;; first, which is what `make-list` (`_type='list'`)
        ;; consumes.
        bindings (if (nil? rest-param)
                   fixed-bound
                   (let [rest-arr (loop [i nfixed acc (reader-accum-new)]
                                    (if (< i nargs)
                                      (recur (+ i 1) (accumulator-push acc (js-nth argv i)))
                                      acc))]
                     (template-bindings-put fixed-bound rest-param
                                   (make-list (form-slice rest-arr 0)))))]
    (vs-expand-template (arity-shape-body shape) bindings)))

;; rest-seq → JS array. `(vec args)` is NOT a JS array, and `js-slice` needs
;; one; `count`/`nth` over the rest seq is the shape both probes measured green.
(defn accumulator-from-args [args]
  (let [n (count args)
        a (reader-accum-new)]
    (loop [i 0]
      (when (< i n)
        (accumulator-push a (nth args i))
        (recur (+ i 1))))
    (form-slice a 0)))

(defn vs-build-single-arity [params body-forms]
  (let [shape (single-arity-shape params body-forms)]
    (if (nil? shape)
      nil
      (host-js-obj "fixed" (arity-shape-fixed-count shape)
                  "hasRest" (if (arity-shape-rest-param shape) true false)
                  "expander" (fn [& args] (expand-with-shape shape (accumulator-from-args args)))))))

;; ── vs-build-macro-fn ───────────────────────────────────────────────
;; (defmacro name [params] body) — single arity; or
;; (defmacro name ([p1] b1) ([p1 p2] b2)) — multi arity, first-match dispatch
;; with a last-arity fallback.
(defn vs-build-macro-fn [form]
  (let [n (js-length form)
        i1 (if (js-string? (js-nth form 2)) 3 2)
        idx (if (form-map? (js-nth form i1)) (+ i1 1) i1)
        first-f (js-nth form idx)]
    (if (and (form-list? first-f) (> (form-count first-f) 0)
             (form-vector? (form-nth first-f 0)))
      (let [arities (reader-accum-new)]
        (loop [a idx]
          (when (< a n)
            (let [ar (js-nth form a)]
              (when (and (form-list? ar) (form-vector? (form-nth ar 0)))
                (let [built (single-arity-shape (form-nth ar 0) (form-slice ar 1))]
                  (when built (accumulator-push arities built)))))
            (recur (+ a 1))))
        ;; first arity whose fixed count matches (or whose &-rest covers it);
        ;; else the LAST arity.
        ;;
        ;; The closure is LET-BOUND rather than returned straight out of the
        ;; `if` branch, and that is load-bearing, not style. MEASURED: a variadic
        ;; `(fn [& args] …)` emitted directly AS an `if`-branch value loses its
        ;; whole body — the emitter writes
        ;;   (function(...args) { switch(args.length) {
        ;;      default: throw new Error("Wrong arity: " + args.length); } })
        ;; i.e. a multi-arity dispatch switch with NO arity case, so every call
        ;; throws `Wrong arity: N`. The identical closure let-bound (as in
        ;; `vs-build-single-arity` above) emits and runs correctly. That is an
        ;; emitter defect; this body avoids it.
        ;;
        (let [multi
              (fn [& args]
                (let [argv (accumulator-from-args args)
                      nargs (js-length argv)
                      na (js-length arities)
                      hit (loop [k 0]
                            (if (>= k na)
                              nil
                              (let [ar (js-nth arities k)]
                                (if (or (and (arity-shape-rest-param ar) (>= nargs (arity-shape-fixed-count ar)))
                                        (and (not (arity-shape-rest-param ar)) (= nargs (arity-shape-fixed-count ar))))
                                  ar
                                  (recur (+ k 1))))))
                      chosen (if (nil? hit) (js-nth arities (- na 1)) hit)]
                  (expand-with-shape chosen argv)))]
          (if (= (js-length arities) 0) nil multi)))
      (if (not (form-vector? first-f))
        nil
        (let [built (vs-build-single-arity first-f (form-slice form (+ idx 1)))]
          (if (nil? built) nil (get built :expander)))))))

;; ── purity-cache helpers ────────────────────────────────────────────
;; A purity cache is a JS Map from a defined name to "pure" / "impure" /
;; "unknown".
;;
;; purity-cache-name records a provisional 'pure' for a name the cache
;; does not hold yet; an explicit ^:impure on the name always wins.
(defn purity-cache-name [cache name-sym]
  (let [meta (reader-symbol-meta name-sym)
        nm (reader-symbol-name name-sym)]
    (if (and meta (.-impure meta))
      (map-set cache nm "impure")
      (when (not (host-map-has cache nm)) (map-set cache nm "pure")))
    nil))

;; true for a (fn …) / (fn* …) form.
(defn purity-fn-form? [val-form]
  (and (form-list? val-form) (>= (js-length val-form) 2)
       (reader-symbol? (js-nth val-form 0))
       (let [h (reader-symbol-name (js-nth val-form 0))]
         (or (= h "fn") (= h "fn*")))))

;; a ^:pure / ^:impure name records that verdict in the cache and answers
;; true; any other name answers false.
(defn purity-meta-verdict [cache name-sym]
  (let [meta (reader-symbol-meta name-sym)]
    (cond
      (and meta (.-pure meta))   (do (map-set cache (reader-symbol-name name-sym) "pure") true)
      (and meta (.-impure meta)) (do (map-set cache (reader-symbol-name name-sym) "impure") true)
      :else false)))

;; ── module counts ───────────────────────────────────────────────────
;; The number of :require-wasm / :require-wit modules an NsContext holds,
;; read from its module slots natively (`nsc-wasm-modules` /
;; `nsc-wit-modules`). A non-NsContext walls loudly in `-nx` instead of
;; counting 0 (vs/CLAUDE.md: a loud wall over a silent guess).
(defn wasm-mod-count [ns]
  (vs.analyzer-scope/nsmod-count (vs.analyzer-scope/nsc-wasm-modules ns)))

(defn wit-mod-count [ns]
  (vs.analyzer-scope/nsmod-count (vs.analyzer-scope/nsc-wit-modules ns)))

;; ── WIT records ──
;; WIT records are positional slab vectors built with the reader accumulator
;; pair (kernel vec on the native target, the vec-accum registry in the JS
;; runtime) and read with form-nth / form-count; slot 0 is the kind.
;; Type nodes: [prim name] [ref name] [list item] [option inner] [result ok err]
;; [tuple items] [generic name args]. Defs: [record name fields] [variant name
;; cases] [enum name members] [flags name members] [alias name target]; [field
;; name type] [case name payload]. [param name type] [func name params result]
;; [iface name types functions] [ast package interfaces]. Classifier specs share
;; the slot roles: name@1 item@1 inner@1 ok@1 items@1 innerType@1 itemType@1
;; okType@1 paramSpecs@1 why@1 package@1 · type@2 fields@2 members@2 cases@2
;; params@2 target@2 err@2 errType@2 resultSpec@2 form@2 interfaces@2 types@2
;; args@2 payload@2 layout@2 · result@3 offset@3 functions@3 totalSize@3 · size@4.
(defn accumulator-1 [a] (reader-accum-push (reader-accum-new) a))
(defn accumulator-2 [a b] (reader-accum-push (accumulator-1 a) b))
(defn accumulator-3 [a b c] (reader-accum-push (accumulator-2 a b) c))
(defn accumulator-4 [a b c d] (reader-accum-push (accumulator-3 a b c) d))
(defn accumulator-5 [a b c d e] (reader-accum-push (accumulator-4 a b c d) e))
(defn accumulator-6 [a b c d e f] (reader-accum-push (accumulator-5 a b c d e) f))
(defn accumulator-7 [a b c d e f g] (reader-accum-push (accumulator-6 a b c d e f) g))
(defn accumulator-count [a] (if (nil? a) 0 (form-count a)))
(defn accumulator-concat [a b]
  (let [na (accumulator-count a)
        nb (accumulator-count b)]
    (loop [i 0 acc (reader-accum-new)]
      (if (< i na)
        (recur (+ i 1) (reader-accum-push acc (form-nth a i)))
        (loop [j 0 acc2 acc]
          (if (< j nb)
            (recur (+ j 1) (reader-accum-push acc2 (form-nth b j)))
            acc2))))))
(defn accumulator-push [acc x] (reader-accum-push acc x))

(defn wit-kind [r] (form-nth r 0))
(defn wit-kind? [r k] (if (nil? r) false (= (form-nth r 0) k)))
(defn wit-name [r] (form-nth r 1))
(defn wit-item [r] (form-nth r 1))
(defn wit-inner [r] (form-nth r 1))
(defn wit-ok [r] (form-nth r 1))
(defn wit-items [r] (form-nth r 1))
(defn wit-inner-type [r] (form-nth r 1))
(defn wit-item-type [r] (form-nth r 1))
(defn wit-ok-type [r] (form-nth r 1))
(defn wit-param-specs [r] (form-nth r 1))
(defn wit-why [r] (form-nth r 1))
(defn wit-package [r] (form-nth r 1))
(defn wit-type [r] (form-nth r 2))
(defn wit-fields [r] (form-nth r 2))
(defn wit-members [r] (form-nth r 2))
(defn wit-cases [r] (form-nth r 2))
(defn wit-params [r] (form-nth r 2))
(defn wit-target [r] (form-nth r 2))
(defn wit-error-node [r] (form-nth r 2))
(defn wit-error-type [r] (form-nth r 2))
(defn wit-result-spec [r] (form-nth r 2))
(defn wit-form [r] (form-nth r 2))
(defn wit-interfaces [r] (form-nth r 2))
(defn wit-types [r] (form-nth r 2))
(defn wit-args [r] (form-nth r 2))
(defn wit-payload [r] (form-nth r 2))
(defn wit-layout [r] (form-nth r 2))
(defn wit-result [r] (form-nth r 3))
(defn wit-offset [r] (form-nth r 3))
(defn wit-functions [r] (form-nth r 3))
(defn wit-total-size [r] (form-nth r 3))
(defn wit-size [r] (form-nth r 4))
(defn wit-type-or-bare [x]
  (if (nil? x) x (if (= (wit-kind x) "param") (wit-type x) x)))
(defn wit-type-def [iface name]
  (let [types (if (nil? iface) nil (wit-types iface))
        n (accumulator-count types)]
    (loop [i 0]
      (if (< i n)
        (let [t (form-nth types i)]
          (if (= (wit-name t) name) t (recur (+ i 1))))
        nil))))

;; ── the WIT tokenizer: tokens are [kind text line col]; kinds arrow
;;    punct string number ident eof ──
(defn wit-token-kind [t] (form-nth t 0))
(defn wit-token-text [t] (form-nth t 1))
(defn wit-token-line [t] (form-nth t 2))
(defn wit-token-col [t] (form-nth t 3))
(defn wit-token [toks pos] (form-nth toks pos))
(defn wit-file-name [filename] (if (nil? filename) "<wit>" filename))
(defn wit-whitespace? [c] (or (= c 32) (= c 9) (= c 10) (= c 13)))
(defn wit-digit? [c] (and (>= c 48) (<= c 57)))
(defn wit-alpha? [c] (or (and (>= c 65) (<= c 90)) (and (>= c 97) (<= c 122)) (= c 95)))
(defn wit-ident-char? [c] (or (wit-alpha? c) (wit-digit? c) (= c 45)))
(defn wit-punct? [c]
  (or (= c 123) (= c 125) (= c 40) (= c 41) (= c 91) (= c 93) (= c 44)
      (= c 58) (= c 59) (= c 61) (= c 60) (= c 62) (= c 64) (= c 46)))
;; advance one char: [i+1 line' col'] (newline → line+1, col 1)
(defn wit-step-char [src i line col]
  (if (= (.charCodeAt src i) 10)
    (accumulator-3 (+ i 1) (+ line 1) 1)
    (accumulator-3 (+ i 1) line (+ col 1))))
;; skip to end of line (a // comment) → [i line col]
(defn wit-skip-line [src i line col]
  (let [n (.-length src)]
    (loop [i i line line col col]
      (if (and (< i n) (not (= (.charCodeAt src i) 10)))
        (let [s (wit-step-char src i line col)]
          (recur (form-nth s 0) (form-nth s 1) (form-nth s 2)))
        (accumulator-3 i line col)))))
;; skip a /* block */ comment (i at the opening slash) → [i line col]
(defn wit-skip-block [src i line col]
  (let [n (.-length src)]
    (loop [i (+ i 2) line line col (+ col 2)]
      (if (and (< i n) (not (and (= (.charCodeAt src i) 42) (< (+ i 1) n) (= (.charCodeAt src (+ i 1)) 47))))
        (let [s (wit-step-char src i line col)]
          (recur (form-nth s 0) (form-nth s 1) (form-nth s 2)))
        (if (< i n) (accumulator-3 (+ i 2) line (+ col 2)) (accumulator-3 i line col))))))
;; a "string" literal body (i at the opening quote) → [i line col text]
(defn wit-read-string [src i line col]
  (let [n (.-length src)]
    (loop [i (+ i 1) line line col (+ col 1) s ""]
      (if (and (< i n) (not (= (.charCodeAt src i) 34)))
        (if (and (= (.charCodeAt src i) 92) (< (+ i 1) n))
          (let [s1 (wit-step-char src i line col)
                s2 (wit-step-char src (form-nth s1 0) (form-nth s1 1) (form-nth s1 2))]
            (recur (form-nth s2 0) (form-nth s2 1) (form-nth s2 2)
                   (str s (.slice src (+ i 1) (+ i 2)))))
          (let [s1 (wit-step-char src i line col)]
            (recur (form-nth s1 0) (form-nth s1 1) (form-nth s1 2)
                   (str s (.slice src i (+ i 1))))))
        (if (< i n)
          (accumulator-4 (+ i 1) line (+ col 1) s)
          (accumulator-4 i line col s))))))
;; a run of chars satisfying the class starting at i (no newlines) → end index
(defn wit-run-end [src i digits?]
  (let [n (.-length src)]
    (loop [j i]
      (if (and (< j n)
               (if digits? (wit-digit? (.charCodeAt src j)) (wit-ident-char? (.charCodeAt src j))))
        (recur (+ j 1))
        j))))
;; vs-wit-tokenize reads its bytes through the reader's cursor (wm-cursor) and its text with the string intrinsics:
;; the chain drops a member whose body calls a host string method and ships the frozen pair's copy of it instead
(defn vs-wit-tokenize [src filename]
  (let [n (string-length src)
        rd (wm-cursor src)
        fnm (wit-file-name filename)]
    (loop [i 0 line 1 col 1 toks (reader-accum-new)]
      (if (>= i n)
        (reader-accum-push toks (accumulator-4 "eof" "" line col))
        (let [c (vs.reader/cursor-peek-byte rd i)]
          (cond
            (wit-whitespace? c)
              (let [s (wit-step-char src i line col)]
                (recur (form-nth s 0) (form-nth s 1) (form-nth s 2) toks))
            (and (= c 47) (< (+ i 1) n) (= (vs.reader/cursor-peek-byte rd (+ i 1)) 47))
              (let [s (wit-skip-line src i line col)]
                (recur (form-nth s 0) (form-nth s 1) (form-nth s 2) toks))
            (and (= c 47) (< (+ i 1) n) (= (vs.reader/cursor-peek-byte rd (+ i 1)) 42))
              (let [s (wit-skip-block src i line col)]
                (recur (form-nth s 0) (form-nth s 1) (form-nth s 2) toks))
            (and (= c 45) (< (+ i 1) n) (= (vs.reader/cursor-peek-byte rd (+ i 1)) 62))
              (recur (+ i 2) line (+ col 2) (reader-accum-push toks (accumulator-4 "arrow" "->" line col)))
            (wit-punct? c)
              (recur (+ i 1) line (+ col 1)
                     (reader-accum-push toks (accumulator-4 "punct" (subs src i (+ i 1)) line col)))
            (= c 34)
              (let [s (wit-read-string src i line col)]
                (recur (form-nth s 0) (form-nth s 1) (form-nth s 2)
                       (reader-accum-push toks (accumulator-4 "string" (form-nth s 3) line col))))
            (wit-digit? c)
              (let [j (wit-run-end src i true)]
                (recur j line (+ col (- j i))
                       (reader-accum-push toks (accumulator-4 "number" (subs src i j) line col))))
            (wit-alpha? c)
              (let [j (wit-run-end src i false)]
                (recur j line (+ col (- j i))
                       (reader-accum-push toks (accumulator-4 "ident" (subs src i j) line col))))
            :else
              (vs-compile-error! (str "WIT parse error at " fnm ":" line ":" col
                                  ": unexpected character '" (subs src i (+ i 1)) "'"))))))))

;; ── the WIT parser: every parse fn takes the token vector + position and
;;    returns [node pos'] ──
(defn wit-parse-result [node pos] (accumulator-2 node pos))
(defn wit-parse-node [p] (form-nth p 0))
(defn wit-parse-pos [p] (form-nth p 1))
(defn wit-at? [toks pos kind text]
  (let [t (wit-token toks pos)]
    (if (not (= (wit-token-kind t) kind))
      false
      (if (nil? text) true (= (wit-token-text t) text)))))
(defn wit-error [fnm t what]
  (vs-compile-error! (str "WIT parse error at " fnm ":" (wit-token-line t) ":" (wit-token-col t) ": " what)))
(defn wit-expect [toks pos kind text fnm]
  (if (wit-at? toks pos kind text)
    (+ pos 1)
    (let [t (wit-token toks pos)]
      (wit-error fnm t (str "expected " kind (if (nil? text) "" (str " \"" text "\""))
                              ", got " (wit-token-kind t) " \"" (wit-token-text t) "\"")))))
(defn wit-match [toks pos kind text]
  (if (wit-at? toks pos kind text) (+ pos 1) pos))
(defn wit-prim-name? [s]
  (or (= s "bool") (= s "char") (= s "string")
      (= s "u8") (= s "u16") (= s "u32") (= s "u64")
      (= s "s8") (= s "s16") (= s "s32") (= s "s64")
      (= s "f32") (= s "f64")))
(defn wit-keyword? [s] (or (= s "interface") (= s "world") (= s "use") (= s "package")))
;; a type, possibly parameterized: list<T> option<T> result<T,E> tuple<A,B> → [node pos]
(defn wit-parse-type [toks pos fnm]
  (let [t (wit-token toks pos)]
    (if (not (= (wit-token-kind t) "ident"))
      (wit-error fnm t (str "expected type, got " (wit-token-kind t) " \"" (wit-token-text t) "\""))
      (let [nm (wit-token-text t)
            pos1 (+ pos 1)]
        (if (wit-at? toks pos1 "punct" "<")
          (let [argsp (wit-parse-type-args toks (+ pos1 1) fnm)
                args (wit-parse-node argsp)
                pos2 (wit-expect toks (wit-parse-pos argsp) "punct" ">" fnm)
                nargs (accumulator-count args)
                a0 (if (> nargs 0) (form-nth args 0) nil)
                a1 (if (> nargs 1) (form-nth args 1) nil)]
            (cond
              (= nm "list")   (wit-parse-result (accumulator-2 "list" a0) pos2)
              (= nm "option") (wit-parse-result (accumulator-2 "option" a0) pos2)
              (= nm "result") (wit-parse-result (accumulator-3 "result" a0 a1) pos2)
              (= nm "tuple")  (wit-parse-result (accumulator-2 "tuple" args) pos2)
              :else           (wit-parse-result (accumulator-3 "generic" nm args) pos2)))
          (if (wit-prim-name? nm)
            (wit-parse-result (accumulator-2 "prim" nm) pos1)
            (wit-parse-result (accumulator-2 "ref" nm) pos1)))))))
;; the comma list inside < … > (an `_` argument is nil) → [args pos]
(defn wit-parse-type-args [toks pos fnm]
  (if (wit-at? toks pos "punct" ">")
    (wit-parse-result (reader-accum-new) pos)
    (let [p0 (wit-parse-type-or-underscore toks pos fnm)]
      (loop [pos (wit-parse-pos p0) args (accumulator-1 (wit-parse-node p0))]
        (if (wit-at? toks pos "punct" ",")
          (let [p (wit-parse-type-or-underscore toks (+ pos 1) fnm)]
            (recur (wit-parse-pos p) (reader-accum-push args (wit-parse-node p))))
          (wit-parse-result args pos))))))
(defn wit-parse-type-or-underscore [toks pos fnm]
  (if (wit-at? toks pos "ident" "_")
    (wit-parse-result nil (+ pos 1))
    (wit-parse-type toks pos fnm)))
;; record NAME { f: T, … } → [[record name fields] pos]
(defn wit-parse-record [toks pos fnm]
  (let [name (wit-token-text (wit-token toks pos))
        pos1 (wit-expect toks (wit-expect toks pos "ident" nil fnm) "punct" "{" fnm)]
    (loop [pos pos1 fields (reader-accum-new)]
      (if (or (wit-at? toks pos "punct" "}") (wit-at? toks pos "eof" nil))
        (wit-parse-result (accumulator-3 "record" name fields) (wit-expect toks pos "punct" "}" fnm))
        (let [fname (wit-token-text (wit-token toks pos))
              pos2 (wit-expect toks (wit-expect toks pos "ident" nil fnm) "punct" ":" fnm)
              tp (wit-parse-type toks pos2 fnm)
              pos3 (wit-match toks (wit-parse-pos tp) "punct" ",")]
          (recur pos3 (reader-accum-push fields (accumulator-3 "field" fname (wit-parse-node tp)))))))))
;; variant NAME { case(T), case, … } → [[variant name cases] pos]
(defn wit-parse-variant [toks pos fnm]
  (let [name (wit-token-text (wit-token toks pos))
        pos1 (wit-expect toks (wit-expect toks pos "ident" nil fnm) "punct" "{" fnm)]
    (loop [pos pos1 cases (reader-accum-new)]
      (if (or (wit-at? toks pos "punct" "}") (wit-at? toks pos "eof" nil))
        (wit-parse-result (accumulator-3 "variant" name cases) (wit-expect toks pos "punct" "}" fnm))
        (let [cname (wit-token-text (wit-token toks pos))
              pos2 (wit-expect toks pos "ident" nil fnm)]
          (if (wit-at? toks pos2 "punct" "(")
            (let [tp (wit-parse-type toks (+ pos2 1) fnm)
                  pos3 (wit-expect toks (wit-parse-pos tp) "punct" ")" fnm)
                  pos4 (wit-match toks pos3 "punct" ",")]
              (recur pos4 (reader-accum-push cases (accumulator-3 "case" cname (wit-parse-node tp)))))
            (let [pos4 (wit-match toks pos2 "punct" ",")]
              (recur pos4 (reader-accum-push cases (accumulator-3 "case" cname nil))))))))))
;; enum / flags NAME { a, b, … } → [[kind name members] pos]
(defn wit-parse-members [toks pos fnm kind]
  (let [name (wit-token-text (wit-token toks pos))
        pos1 (wit-expect toks (wit-expect toks pos "ident" nil fnm) "punct" "{" fnm)]
    (loop [pos pos1 members (reader-accum-new)]
      (if (or (wit-at? toks pos "punct" "}") (wit-at? toks pos "eof" nil))
        (wit-parse-result (accumulator-3 kind name members) (wit-expect toks pos "punct" "}" fnm))
        (let [m (wit-token-text (wit-token toks pos))
              pos2 (wit-match toks (wit-expect toks pos "ident" nil fnm) "punct" ",")]
          (recur pos2 (reader-accum-push members m)))))))
;; type NAME = T; → [[alias name target] pos]
(defn wit-parse-alias [toks pos fnm]
  (let [name (wit-token-text (wit-token toks pos))
        pos1 (wit-expect toks (wit-expect toks pos "ident" nil fnm) "punct" "=" fnm)
        tp (wit-parse-type toks pos1 fnm)
        pos2 (wit-match toks (wit-parse-pos tp) "punct" ";")]
    (wit-parse-result (accumulator-3 "alias" name (wit-parse-node tp)) pos2)))
;; NAME: func(p: T, …) -> R; → [[func name params result] pos]
(defn wit-parse-function [toks pos fnm]
  (let [name (wit-token-text (wit-token toks pos))
        pos1 (wit-expect toks (wit-expect toks (wit-expect toks (wit-expect toks pos "ident" nil fnm)
                                                                         "punct" ":" fnm)
                                                        "ident" "func" fnm)
                            "punct" "(" fnm)
        pp (loop [pos pos1 params (reader-accum-new)]
             (if (or (wit-at? toks pos "punct" ")") (wit-at? toks pos "eof" nil))
               (wit-parse-result params pos)
               (let [pname (wit-token-text (wit-token toks pos))
                     pos2 (wit-expect toks (wit-expect toks pos "ident" nil fnm) "punct" ":" fnm)
                     tp (wit-parse-type toks pos2 fnm)
                     pos3 (wit-match toks (wit-parse-pos tp) "punct" ",")]
                 (recur pos3 (reader-accum-push params (accumulator-3 "param" pname (wit-parse-node tp)))))))
        pos2 (wit-expect toks (wit-parse-pos pp) "punct" ")" fnm)
        rp (if (wit-at? toks pos2 "arrow" nil)
             (wit-parse-type toks (+ pos2 1) fnm)
             (wit-parse-result nil pos2))
        pos3 (wit-match toks (wit-parse-pos rp) "punct" ";")]
    (wit-parse-result (accumulator-4 "func" name (wit-parse-node pp) (wit-parse-node rp)) pos3)))
;; interface NAME { types… functions… } → [[iface name types functions] pos]
(defn wit-parse-interface [toks pos fnm]
  (let [name (wit-token-text (wit-token toks pos))
        pos1 (wit-expect toks (wit-expect toks pos "ident" nil fnm) "punct" "{" fnm)]
    (loop [pos pos1 types (reader-accum-new) functions (reader-accum-new)]
      (if (or (wit-at? toks pos "punct" "}") (wit-at? toks pos "eof" nil))
        (wit-parse-result (accumulator-4 "iface" name types functions) (wit-expect toks pos "punct" "}" fnm))
        (let [t (wit-token toks pos)]
          (if (not (= (wit-token-kind t) "ident"))
            (wit-error fnm t (str "expected interface member, got " (wit-token-kind t) " \"" (wit-token-text t) "\""))
            (let [w (wit-token-text t)]
              (cond
                (= w "record")  (let [p (wit-parse-record toks (+ pos 1) fnm)]
                                  (recur (wit-parse-pos p) (reader-accum-push types (wit-parse-node p)) functions))
                (= w "variant") (let [p (wit-parse-variant toks (+ pos 1) fnm)]
                                  (recur (wit-parse-pos p) (reader-accum-push types (wit-parse-node p)) functions))
                (= w "enum")    (let [p (wit-parse-members toks (+ pos 1) fnm "enum")]
                                  (recur (wit-parse-pos p) (reader-accum-push types (wit-parse-node p)) functions))
                (= w "flags")   (let [p (wit-parse-members toks (+ pos 1) fnm "flags")]
                                  (recur (wit-parse-pos p) (reader-accum-push types (wit-parse-node p)) functions))
                (= w "type")    (let [p (wit-parse-alias toks (+ pos 1) fnm)]
                                  (recur (wit-parse-pos p) (reader-accum-push types (wit-parse-node p)) functions))
                :else           (let [p (wit-parse-function toks pos fnm)]
                                  (recur (wit-parse-pos p) types (reader-accum-push functions (wit-parse-node p))))))))))))
;; package ns:name@maj.min.patch → [text pos]
(defn wit-parse-package-ref [toks pos]
  (loop [pos pos s ""]
    (let [t (wit-token toks pos)
          k (wit-token-kind t)
          x (wit-token-text t)]
      (cond
        (= k "eof") (wit-parse-result s pos)
        (and (= k "punct") (= x ";")) (wit-parse-result s pos)
        (and (= k "ident") (wit-keyword? x)) (wit-parse-result s pos)
        (or (= k "ident") (= k "number")) (recur (+ pos 1) (str s x))
        (and (= k "punct") (or (= x ":") (= x "@") (= x "."))) (recur (+ pos 1) (str s x))
        :else (wit-parse-result s pos)))))
;; skip a balanced { … } body (pos just past the opening brace) → pos
(defn wit-skip-balanced [toks pos]
  (loop [pos pos depth 1]
    (if (or (wit-at? toks pos "eof" nil) (<= depth 0))
      pos
      (let [t (wit-token toks pos)
            k (wit-token-kind t)
            x (wit-token-text t)]
        (recur (+ pos 1)
               (if (and (= k "punct") (= x "{")) (+ depth 1)
                 (if (and (= k "punct") (= x "}")) (- depth 1) depth)))))))
;; the whole file → [ast package interfaces]
(defn vs-wit-parse [src filename]
  (let [fnm (wit-file-name filename)
        toks (vs-wit-tokenize src filename)
        pkgp (if (wit-at? toks 0 "ident" "package")
               (let [p (wit-parse-package-ref toks 1)]
                 (wit-parse-result (wit-parse-node p) (wit-match toks (wit-parse-pos p) "punct" ";")))
               (wit-parse-result nil 0))]
    (loop [pos (wit-parse-pos pkgp) ifaces (reader-accum-new)]
      (if (wit-at? toks pos "eof" nil)
        (accumulator-3 "ast" (wit-parse-node pkgp) ifaces)
        (cond
          (wit-at? toks pos "ident" "interface")
            (let [p (wit-parse-interface toks (+ pos 1) fnm)]
              (recur (wit-parse-pos p) (reader-accum-push ifaces (wit-parse-node p))))
          (wit-at? toks pos "ident" "use")
            (let [p2 (loop [p (+ pos 1)]
                       (if (or (wit-at? toks p "eof" nil) (wit-at? toks p "punct" ";")) p (recur (+ p 1))))]
              (recur (wit-match toks p2 "punct" ";") ifaces))
          (wit-at? toks pos "ident" "world")
            (let [p1 (wit-match toks (+ pos 1) "ident" nil)
                  p2 (wit-expect toks p1 "punct" "{" fnm)]
              (recur (wit-skip-balanced toks p2) ifaces))
          :else
            (let [t (wit-token toks pos)]
              (wit-error fnm t (str "unexpected \"" (wit-token-text t) "\""))))))))

;; ── the one host reach of the WIT path: node:fs through
;;    process.getBuiltinModule; without it this call site walls loudly ──
;; the .wit text, read at compile time by rt-slurp (THE FOREIGN MODULES); before, through
;; node:fs (`js/globalThis`), a trap row on the wasm leg (revive-2026-10-04.md row 11)
(defn vs-wit-read-file [path ns]
  (let [s (rt-slurp path)]
    (if (nil? s)
      (vs-compile-error! (str ":require-wit " ns " — failed to read " path
                              " (looked from the source's directory and the working directory)"))
      s)))
;; ── end WIT records / tokenizer / parser ──

;; ── positional records everywhere in the WIT path ──
;; Every WIT type/def/param/func/iface/ast record, every classifier spec,
;; and every layout/field/case/companion/bind-entry record is the
;; positional slab rep (`accumulator-N` ctors, `wit-*` accessors), read
;; with native accessors; the parse / classify / node:fs / read-file
;; entries are the in-module natives above.
;;
;; Slot roles (see the WIT records header): 0 = kind · name@1 item@1
;; inner@1 ok@1 items@1 innerType@1 itemType@1 okType@1 paramSpecs@1
;; why@1 package@1 · type@2 fields@2 members@2 cases@2 params@2 target@2
;; err@2 errType@2 resultSpec@2 form@2 interfaces@2 types@2 args@2
;; payload@2 layout@2 · result@3 offset@3 functions@3 totalSize@3 ·
;; size@4. Records used here as well: [layout _ fields totalSize] ·
;; [lfield name type offset size] · [case name payload] · [companion name
;; form] · [bind-entry key sig].

;; the accumulator HOFs — native loops over the positional rep (map /
;; every / some / find). Over the rep there is nothing to resolve and no
;; JS array is minted.
(defn accumulator-map [a f]
  (let [n (accumulator-count a)]
    (loop [i 0 out (reader-accum-new)]
      (if (< i n)
        (recur (+ i 1) (reader-accum-push out (f (form-nth a i))))
        out))))
(defn accumulator-every? [a f]
  (let [n (accumulator-count a)]
    (loop [i 0]
      (if (< i n)
        (if (f (form-nth a i)) (recur (+ i 1)) false)
        true))))
(defn accumulator-some? [a f]
  (let [n (accumulator-count a)]
    (loop [i 0]
      (if (< i n)
        (if (f (form-nth a i)) true (recur (+ i 1)))
        false))))
;; arrFind normalized a not-found to nil via a nil?-of-result read; the scan
;; below is that body over the rep (a nil ELEMENT still answers nil, exactly
;; as the host row did).
(defn accumulator-find [a f]
  (let [n (accumulator-count a)]
    (loop [i 0]
      (if (< i n)
        (let [x (form-nth a i)]
          (if (f x) (if (nil? x) nil x) (recur (+ i 1))))
        nil))))

;; the interface's type-def table: `vs-type-defs-by-name` now hands back the
;; interface's positional `types` list and the name lookup is a scan over it
;; (`wit-type-def`'s body, taking the list rather than the interface), so
;; the string-keyed JS dict — new-js-map / map-set / host-map-get — leaves
;; the WIT path entirely.
(defn type-def-find [tds nm]
  (let [n (accumulator-count tds)]
    (loop [i 0]
      (if (< i n)
        (let [t (form-nth tds i)]
          (if (= (wit-name t) nm) t (recur (+ i 1))))
        nil))))

;; push-all — a native append over the rep (the items side reads through
;; the polymorphic form readers, so a JS array and an accumulator handle
;; both work).
;;
(defn accumulator-push-all [acc items]
  (let [n (accumulator-count items)]
    (loop [i 0 out acc]
      (if (< i n)
        (recur (+ i 1) (reader-accum-push out (form-nth items i)))
        out))))

;; the bind-entry record [bind-entry key sig] — `vs-bind-map-entries`' element.
(defn bind-entry-key [e] (form-nth e 1))
(defn bind-entry-sig [e] (form-nth e 2))

;; two records that are PRIVATE to this file. `vs-build-single-arity`'s
;; OUTER `{fixed hasRest expander}` record stays a JS object: it carries a
;; CLOSURE, and closures are not positional slab records.

;; the macro-arity shape: [macro-shape pn nfixed restParam body].
;; `pn` is itself an accumulator of param-name strings and `restParam` may be
;; nil, which occupies its slot.
(defn arity-shape-param-names [r] (form-nth r 1))
(defn arity-shape-fixed-count [r] (form-nth r 2))
(defn arity-shape-rest-param [r] (form-nth r 3))
(defn arity-shape-body [r] (form-nth r 4))

;; the macro-template bindings dict: a POSITIONAL ASSOC, alternating k/v, with a
;; first-match index scan (no `js/Object.create nil` dict, no
;; `aset`/`aget`/`js/Object.hasOwn`). Keys here are param-name strings and
;; are DISTINCT by construction (one per fixed param, plus the rest-param), so a
;; first-match scan is equivalent to a dict's last-write-wins; the scan is
;; O(params) over a macro's parameter list.
;; `-idx` answers nil rather than a -1 sentinel: nil is the value the js-emit
;; lowers a loop-exit literal to correctly (a `false` literal in that
;; position is lowered wrongly).
;;
(defn template-bindings-new [] (reader-accum-new))
(defn template-bindings-put [b k v] (reader-accum-push (reader-accum-push b k) v))
(defn template-bindings-index [b k]
  (let [n (accumulator-count b)]
    (loop [i 0]
      (if (< i n)
        (if (= (form-nth b i) k) i (recur (+ i 2)))
        nil))))
(defn template-bindings-has? [b k] (not (nil? (template-bindings-index b k))))
(defn template-bindings-get [b k]
  (let [i (template-bindings-index b k)]
    (if (nil? i) nil (form-nth b (+ i 1)))))

;; ── end positional-record helpers ──

;; form-slice — the ONE native behind `js-slice` (7 sites) and
;; `host-form-slice` (2). Host rows: `(.slice (resolve-accum-js arr) i)` and
;; `(.slice (to-js-form-js f) s)`; both are "drop the first i, keep the order".
;; `form-count` / `form-nth` are the ARMED poly form readers, so this
;; body is leg-identical over a slab FORM offset and over a JS array, and its
;; result is the accumulator every consumer of both names already resolves.
(defn form-slice [f i]
  (let [n (accumulator-count f)]
    (loop [k i acc (reader-accum-new)]
      (if (< k n)
        (recur (+ k 1) (reader-accum-push acc (form-nth f k)))
        acc))))

;; ── analyze-tail + do-wrap, over a typed discriminant ──
;; `analyze-tail` analyzes a list form's elements from `start` onward
;; into a core-vocab accumulator: a `form-nth` walk (the polymorphic
;; reader, identical over a slab FORM offset and a JS array) plus a
;; SIBLING `vs-analyze` call per element. Its consumers all take the
;; accumulator: `do-wrap` below, and `form-vec`.
(defn analyze-tail [list-form start scope ns opts]
  (let [n (accumulator-count list-form)]
    (loop [i start acc (reader-accum-new)]
      (if (< i n)
        (recur (+ i 1) (reader-accum-push acc (vs-analyze (form-nth list-form i) scope ns opts)))
        acc))))

;; `do-wrap` — a body list → one node:
;;   if (typeof a === 'number')      -> {op:'do', forms:a}      // ALWAYS wraps
;;   else if (a.length === 1)        -> a[0]                      // unwrap
;;   else                            -> {op:'do', forms:a}
;; "the number branch never takes the 1-element unwrap" holds for the
;; POSITIVE case. The discriminant is `js-number?`; under it the sign
;; splits the two number reps that reach here:
;;   · POSITIVE — a slab FORM_VEC offset: wraps unconditionally.
;;   · NEGATIVE — a core-vocab accumulator handle (the same test as
;;     `(and (js-number? v) (< v 0))`): this is the ARRAY case wearing a
;;     handle, so it unwraps at count 1 — the catch/finally body list
;;     `analyze-tail` returns.
;; The non-number arm is a real JS array, read through the same count.
;; The NEGATIVE arm's count≠1 case passes `(form-vec a)` to `make-do-node`,
;; never the raw handle: a number in a `children` slot is stored AS-IS,
;; so a raw handle there would leave a negative value where the IR walk
;; expects a FORM_VEC, and `anodeChildCountX` → `formCount` would read
;; out of bounds (MEASURED: a wasm trap on every
;; `(try … (catch :default e A B))` with a multi-form catch body, while
;; single-form, `let`, and explicit-`do` bodies passed).
(defn do-wrap [a]
  (if (js-number? a)
    (if (< a 0)
      (if (= 1 (accumulator-count a)) (form-nth a 0) (make-do-node (form-vec a)))
      (make-do-node a))
    (if (= 1 (accumulator-count a)) (form-nth a 0) (make-do-node a))))

;; ── form-vec — the children-list producer, native ─────────────────────
;; `form-vec` mints a 'vec ' FORM block over an accumulator's children
;; with `vs.analyzer-scope/form-vec-from-acc` (the same frame primitives
;; the scope producers use; the block `$mv` / `formVecCreate` mint). On
;; the native target there is one rep — every analyzed child is an i32 —
;; so the block is always right, and an EMPTY accumulator becomes a
;; 0-slot block.
;;
;; WHICH SITES. 15 call sites use `form-vec`. Five binding/param sites —
;; vs-let, vs-loop, the two letfn sites, and vs-fn-arity's params — still
;; call `make-form-vector`, because their children can be binding / param
;; OBJECTS rather than offsets (the ANODE list producer decides that),
;; and a slab block cannot carry an object; `make-form-vector` resolves the
;; accumulator and, when every child is an integer offset, builds the
;; FORM block, else hands back the resolved JS array. The ANODE ctors
;; accept both children reps (`-childArr` decodes a positive number as a
;; FORM block; the children / i32-children / bindings slot kinds pass a
;; number through and list-create an array).
;;
;; HOW THE BLOCK READS BACK. An ANODE's `children` field is ONE slot
;; holding a FORM-list offset (a number is pushed AS-IS), and
;; `anodeChildCountX` / `anodeChildAtX` (kernel_collections.vs) read
;; `formCount` / `formNth` of that slot, so a 'vec ' block from
;; `form-vec-from-acc` reads back exactly as a FORM_VEC from
;; `make-form-vector` does.
;;
;; The block's slots hold RAW child values (ANODE offsets, slot ints),
;; not encoded knc values; form_runtime.vs tracks such blocks in
;; `frRawOffsets` (writer: `registerSlabForm`). That raw-slot read path is
;; load-bearing: `slab-form?` must answer true for the block (otherwise a
;; form-map over it reaches `(.map <number> f)`), and every form walk over
;; it must answer the raw slots without decoding them (`fromVal` throws
;; "unknown value type key 0x41434154" — 'ACAT', a catch ANODE — on a
;; raw catch-node offset; measured).
;;
;; Every element must already be an ANODE offset: `frameSetSlotOff`
;; stores a plain JS `{op}` object as 0 (measured: a quote node's arg
;; read back as nil). So every node ctor the JS-text emitter inlines —
;; mkTry, mkJsStar, mkQuoteNode, nodeInteropProp, nodeInteropMethod —
;; mints an ANODE through the runtime's ctor rows rather than an object
;; literal. `make-ns-node` is the one node still built as a plain object on
;; that path; an `ns` node reaches a children list only inside
;; `(do (ns …) …)`, where it would store as 0 (`emitIR: unknown op ""`,
;; measured), so `(ns …)` inside `do` is not supported there.
;; Nodes as plain JS objects (a VS_ANODE=0 mode) cannot be stored in a
;; slab block at all.
;;
;; Natively, `vs.analyzer/make-form-vector` keeps its `mkfv` alias row; this
;; body is `form-vec-from-acc` over `$fcre` / `$fnth` / `$fc`, the same
;; FORM block by typekey.
(defn form-vec [acc]
  (vs.analyzer-scope/form-vec-from-acc acc))

;; ── rest-map-source ─────────────────────────────────────────────────
;;   (tmpSym) => makeList([sym('apply'), sym('hash-map'), tmpSym])
;; A three-element reader LIST built from the analyzer's own mint
;; vocabulary (`make-list` / `reader-symbol`), used for a map-destructured
;; rest param.
;; UP1 finish unit 6: Clojure 1.11's keyword arguments — the rest args as seq-to-map-for-destructuring reads them: a
;; lone trailing value IS the map (a map, nil, a vector, a keyword), pairs a map whose trailing map's entries win, no
;; args nil. MEASURED before: (apply hash-map rest) — (f {:a 7}) "No value supplied for key: {:a 7}" (c0084 c0795–c0803
;; c4435)
(defn rest-map-source [tmp-sym]
  (make-list (accumulator-4 (reader-symbol "if") (make-list (accumulator-2 (vs.reader-host/sym "seq" "clojure.core") tmp-sym))
                            (make-list (accumulator-2 (vs.reader-host/sym "seq-to-map-for-destructuring" "clojure.core")
                                                      (make-list (accumulator-2 (vs.reader-host/sym "seq" "clojure.core") tmp-sym))))
                            nil)))

;; ── js-type-key ──
;; The key `extend-type js/*` maps a JS type name to (see the
;; extend-type type-spec note in REGION 6).

;; js-type-key — `extend-type js/*` type-key mapping:
;;   const JS_TYPE_KEYS = { String:'string', Number:'number', Boolean:'boolean',
;;     Function:'function', Object:'object', Array:'array', Symbol:'symbol',
;;     BigInt:'bigint' };
;;   return JS_TYPE_KEYS[tsName] || tsName.toLowerCase();
;; The table is a cond (a JS object literal used as a static lookup IS a
;; cond — computation wearing a host API, so native .vs). The `||
;; tsName.toLowerCase()` tail keeps ONE interop read: this module's
;; string vocabulary (`string-length` / `substring-from` 2-arg /
;; `string-concat-3` / `string-starts-with?`) carries no char-code reader,
;; so a native ASCII lower-case would need a `str-lower`-class primitive
;; from the string family. The `.toLowerCase` spelling is one the corpus
;; already uses (reader.vs).
;; a type name's protocol-table key — the kind the dispatch reads off a value (macros.vs -leg-kind-form): a JS class's,
;; and a Java / Clojure class's, short name or dotted (java.lang.Long) — Long, Integer, Double … "number", Keyword
;; "keyword", IPersistentVector "vector" … (UP1 finish unit 5: MEASURED before, (extend-protocol P Long …) keyed "long",
;; which no value's kind is — c2969 "No implementation of method … found for class: java.lang.Long"); any other name
;; lowered, as before. No host method call (the DROP_HC rule: .toLowerCase kept the frozen pair's body)
(defn ascii-lower [s]
  (let [n (string-length s) up "ABCDEFGHIJKLMNOPQRSTUVWXYZ" lo "abcdefghijklmnopqrstuvwxyz"]
    (loop [i 0 out ""]
      (if (< i n)
        (let [c (subs s i (+ i 1))
              k (loop [j 0] (if (< j 26) (if (= (subs up j (+ j 1)) c) j (recur (+ j 1))) -1))]
          (recur (+ i 1) (str out (if (< k 0) c (subs lo k (+ k 1))))))
        out))))
(defn type-short-name [n]                         ;; java.lang.Long -> Long
  (let [k (string-length n)]
    (loop [i (- k 1)] (if (< i 1) n (if (= (subs n i (+ i 1)) ".") (subs n (+ i 1) k) (recur (- i 1)))))))
(defn js-type-key [ts-name0]
  (let [ts-name (type-short-name ts-name0)]
    (cond
      (or (= ts-name "String") (= ts-name "CharSequence")) "string"
      (or (= ts-name "Number") (= ts-name "Long") (= ts-name "Integer") (= ts-name "Short") (= ts-name "Byte")
          (= ts-name "Double") (= ts-name "Float") (= ts-name "BigInteger") (= ts-name "BigDecimal") (= ts-name "Ratio")) "number"
      (= ts-name "Boolean")  "boolean"
      (or (= ts-name "Function") (= ts-name "IFn") (= ts-name "AFn") (= ts-name "AFunction") (= ts-name "Fn")) "function"
      (= ts-name "Object")   "object"
      (= ts-name "Array")    "array"
      (= ts-name "Symbol")   "symbol"
      (= ts-name "BigInt")   "bigint"
      (= ts-name "Keyword")  "keyword"
      (or (= ts-name "IPersistentVector") (= ts-name "PersistentVector") (= ts-name "APersistentVector")) "vector"
      (or (= ts-name "IPersistentMap") (= ts-name "PersistentHashMap") (= ts-name "PersistentArrayMap") (= ts-name "APersistentMap")) "map"
      (or (= ts-name "IPersistentSet") (= ts-name "PersistentHashSet") (= ts-name "APersistentSet")) "set"
      (or (= ts-name "IPersistentList") (= ts-name "PersistentList")) "list"
      (or (= ts-name "ISeq") (= ts-name "LazySeq") (= ts-name "Cons") (= ts-name "ASeq")) "seq"
      (= ts-name "Pattern")  "regexp"
      :else (ascii-lower ts-name))))

;; ── end js-type-key ──

;; ══ RESERVED WORDS (defect sweep R2 — docs/reserved-words.md) ═════════════════════════════════════════════
;; A program may not DEFINE a name the language keeps for itself. The land38 rename wave took the protective
;; `vs--` prefix off the runtime's internals, and the compiler writes some of them into a program BY BARE NAME
;; (the stage-4 pre-pass turns a value-position `<` into a call of `less-than`, a `throw` into `throw-error`, a
;; symbol read as a value into `lookup-value` …) while the program link lets a program's own def of that name win.
;; MEASURED before (builder 4737f9f7): `(defn less-than [a b] :captured)` then `(println [(< 1 2)])` printed
;; `[:captured]`; the same for `=`, `not=`, `>`, `>=`, `<=`, `zero?`, `pos?`, `neg?`, `throw`, `try`, a fn passed as
;; a value and a rest parameter. Other internals are served in place and a program's def of them is silently
;; ignored (`(defn string-length [s] :mine)` then `(string-length "abc")` printed 3; `align-up` likewise).
;; Refused, by `ns-add-def` (every def the analyzer makes — def, defn, defn-, defonce, declare, defmulti, deftest,
;; deftype / defrecord / defprotocol and their generated defs) and by a `defmacro` head:
;;   - a runtime internal: a row of `reserved-runtime-name` (THE TABLE — the name and what it implements), a name
;;     with the runtime's `vs--` / `__vs` prefix, or an emitter intrinsic that is not a public name — a core
;;     name, or `js-obj`, ClojureScript's, whose program def the link lets win (boot.wat $st_resolve)
;;     (vs.jit-wasm/w5-intrinsic-callee?, the emitter's one list);
;;   - a special form: `special-form?`, the analyzer's own dispatch set.
;; Outside the check: a namespace whose name starts `vs.` — the language's own (the corpus, the kernel sources,
;; the libraries), which defines these names — and local bindings (let, fn params, letfn), which compile to slots
;; and capture nothing (MEASURED: `(let [less-than (fn [a b] :x)] [(< 1 2)])` printed `[true]`).
;; vs/test/vs/reserved_words_test.vs derives the table from its sources (boot.wat's link words, program-runtime.wat's
;; pre-pass names and bare `prog:` exports, core.vs's `prog--` bodies, intern.vs's runtime leaves, less the public
;; core names) and fails, naming the row, when they differ.

;; THE TABLE: a reserved runtime internal -> what it implements; nil for any other name.
(defn reserved-runtime-name [nm]
  (cond
    ;; the link's named words: the pre-pass writes them, THE LINK serves them (boot.wat $lk_prepass_named,
    ;; $lk_vocab_word; program-runtime.wat `prog:` rows, core.vs `prog--` bodies)
    (= nm "less-than") "<"
    (= nm "greater-than") ">"
    (= nm "less-or-equal") "<="
    (= nm "greater-or-equal") ">="
    (= nm "values-equal") "="
    (= nm "values-not-equal") "not="
    (= nm "number-zero?") "zero?"
    (= nm "number-positive?") "pos?"
    (= nm "number-negative?") "neg?"
    (= nm "throw-error") "throw"
    (= nm "try-runtime") "try"
    ;; these two are spelled in two parts, so no leaf of their text is baked into the builder: the core verb's walk
    ;; takes such a leaf for a fn-value name the core's own code may mint, turns its mint rule off and keeps the
    ;; compiler in the core (MEASURED, the chain's land stage: `E 586 21355 1 0`, a 950,156 B core for 809,004 B)
    (= nm (str "lookup-" "value")) "a name read as a value"
    (= nm (str "make-fn-" "value")) "a defn passed as a value"
    (= nm "make-variadic-fn") "a variadic fn passed as a value"
    (= nm "make-arity-fn") "a multi-arity fn passed as a value"
    (= nm "seq-rest") "a rest parameter"
    (= nm "parse-number") "a wide number literal"
    (= nm "array-push") "(.push a x)"
    (= nm "frame-create") "the slab frame constructor"
    (= nm "object-assign") "js-obj"
    ;; intern.vs's runtime leaves (ids 0x1F-0x3F, 0x65-0x7F): core names the emitter lowers in place
    (= nm "polymorphic-count") "a runtime leaf of the intern table"
    (= nm "scope-form-count") "a runtime leaf of the intern table"
    (= nm "polymorphic-nth") "a runtime leaf of the intern table"
    (= nm "js-nth") "a runtime leaf of the intern table"
    (= nm "string-literal?") "a runtime leaf of the intern table"
    (= nm "git-prefix-ns?") "a runtime leaf of the intern table"
    (= nm "special-form?") "a runtime leaf of the intern table"
    (= nm "string-length") "a runtime leaf of the intern table"
    (= nm "substring-from") "a runtime leaf of the intern table"
    (= nm "string-starts-with?") "a runtime leaf of the intern table"
    (= nm "munge-method") "a runtime leaf of the intern table"
    (= nm "string-slice") "a runtime leaf of the intern table"
    (= nm "string-ends-with?") "a runtime leaf of the intern table"
    (= nm "string-includes?") "a runtime leaf of the intern table"
    (= nm "json-stringify") "a runtime leaf of the intern table"
    (= nm "jit-json-stringify") "a runtime leaf of the intern table"
    (= nm "jit-string-starts-with?") "a runtime leaf of the intern table"
    (= nm "string-concat-3") "a runtime leaf of the intern table"
    (= nm "reader-keyword") "a runtime leaf of the intern table"
    (= nm "reader-wrap-symbol") "a runtime leaf of the intern table"
    (= nm "reader-wrap-deref-await") "a runtime leaf of the intern table"
    (= nm "make-try-node") "a runtime leaf of the intern table"
    (= nm "make-js-star-node") "a runtime leaf of the intern table"
    (= nm "make-interop-prop-symbol-node") "a runtime leaf of the intern table"
    (= nm "make-interop-method-symbol-node") "a runtime leaf of the intern table"
    (= nm "make-quote-node") "a runtime leaf of the intern table"
    (= nm "make-ns-node") "a runtime leaf of the intern table"
    (= nm "shift-left-i32") "a runtime leaf of the intern table"
    (= nm "to-int32") "a runtime leaf of the intern table"
    (= nm "int-max") "a runtime leaf of the intern table"
    (= nm "reader-symbol?") "a runtime leaf of the intern table"
    (= nm "reader-symbol-name") "a runtime leaf of the intern table"
    (= nm "reader-symbol-ns") "a runtime leaf of the intern table"
    (= nm "js-nan?") "a runtime leaf of the intern table"
    (= nm "quote-finite?") "a runtime leaf of the intern table"
    (= nm "form-list?") "a runtime leaf of the intern table"
    (= nm "form-vector?") "a runtime leaf of the intern table"
    (= nm "form-count") "a runtime leaf of the intern table"
    (= nm "form-nth") "a runtime leaf of the intern table"
    (= nm "js-length") "a runtime leaf of the intern table"
    (= nm "quote-nilish?") "a runtime leaf of the intern table"
    (= nm "js-boolean?") "a runtime leaf of the intern table"
    (= nm "js-string?") "a runtime leaf of the intern table"
    (= nm "analyzer-string?") "a runtime leaf of the intern table"
    (= nm "quote-not-object?") "a runtime leaf of the intern table"
    (= nm "reader-keyword?") "a runtime leaf of the intern table"
    (= nm "object-or-form?") "a runtime leaf of the intern table"
    (= nm "form-map?") "a runtime leaf of the intern table"
    (= nm "js-array?") "a runtime leaf of the intern table"
    (= nm "quote-array?") "a runtime leaf of the intern table"
    (= nm "reader-array?") "a runtime leaf of the intern table"
    (= nm "quote-keyword-or-symbol?") "a runtime leaf of the intern table"
    (= nm "type-byte") "a runtime leaf of the intern table"
    (= nm "ref-instance?") "a runtime leaf of the intern table"
    (= nm "jit-lookup-string") "a runtime leaf of the intern table"
    (= nm "jit-ir-sha") "a runtime leaf of the intern table"
    (= nm "jit-ir-index-set") "a runtime leaf of the intern table"
    :else nil))

;; the refusal for defining `nm` in the namespace named `nsn`, or nil when the name is free there
;; A special form's name is free in a JDK class's namespace (`java.`, THE JAVA PRELUDE): a static is a var under the
;; JDK's own name (java.util.regex.Pattern/quote), reached by its qualified name only, and a special form is
;; dispatched on an unqualified head, so the def shadows nothing. The internals and the intrinsics are refused there as
;; anywhere: the link and the emitter read those names by their tails.
(defn reserved-name-message [nsn nm]
  (if (or (nil? nsn) (string-starts-with? nsn "vs."))
    nil
    (let [impl (reserved-runtime-name nm)]
      (cond
        impl
          (str "reserved name: " nm " is a runtime internal (it implements " impl "); choose another name")
        ;; Clojure's true special forms (head-never-shadowed?: def if do let* fn* …) are no Vars, so a namespace may define
        ;; their names — (defmacro if …), (def do 1) — and the special form still wins at a call (Compiler.java's
        ;; specials are looked up before any Var); a macro-like special keeps the exclusion rule (special-name-excluded?),
        ;; as Clojure refuses `(def let 1)` where clojure.core/let is referred. MEASURED before (the macro lane U5, image
        ;; 013a4daf): sem/spec1's (defmacro if [& _] :never) stopped the compile, "reserved name: if is a special form";
        ;; the same macro in a java.* namespace, which this rule already left free, compiled and answered :special at a
        ;; top-level call and inside a defn, Clojure's answer
        (and (special-form-name? nm) (not (head-never-shadowed? nm)) (not (string-starts-with? nsn "java.")))
          (str "reserved name: " nm " is a special form; choose another name")
        (or (string-starts-with? nm "vs--") (string-starts-with? nm "__vs"))
          (str "reserved name: " nm " is a runtime internal (the vs-- and __vs prefixes are the runtime's); choose another name")
        (and (vs.jit-wasm/w5-intrinsic-callee? nm) (not (core-var? nm)) (not (= nm "js-obj")))
          (str "reserved name: " nm " is a runtime internal (it implements an emitter intrinsic); choose another name")
        :else nil))))

;; the analysis stops, named (`X 2 0 <pages> reserved name: …`, rc 75), when the namespace may not define `nm`
;; a macro-like special name the namespace excluded from clojure.core is free there (F1, special-name-excluded?) — the
;; runtime's own names stay refused (reserved-runtime-name, the vs-- prefixes, the intrinsics: the link and the emitter
;; read those by their tails)
(defn check-reserved-name [nsCtx nm]
  (let [m (reserved-name-message (vs.analyzer-scope/nsc-name nsCtx) nm)]
    (if (or (nil? m)
            (and (special-name-excluded? nsCtx nm) (nil? (reserved-runtime-name nm))
                 (not (vs.jit-wasm/w5-intrinsic-callee? nm))))
      nil
      (host-throw-error m))))

;; `(defmacro name …)`: user macros are not compiled (the head reaches the call path), so its name never reaches
;; ns-add-def — a reserved name is refused here, before the arguments are analyzed
(defn check-reserved-defmacro [form nsCtx]
  (if (and (> (form-count form) 1) (reader-symbol? (form-nth form 1)) (not (reader-symbol-ns (form-nth form 1))))
    (check-reserved-name nsCtx (reader-symbol-name (form-nth form 1)))
    nil))

;; ══ JAVA INTEROP — the lowering (UP1 A6, test/up1-conformance/A6-CONTRACT.md §5) ══════════════════════════════════
;; JVM-Clojure's Java spellings lower to the vs.interop runtime (src/vs/interop.vs: a library vs/scripts/vs-wasm-leg
;; compiles in front of a program whose text can reach it — THE JAVA PRELUDE. The two stay in step: the launcher reads
;; analyzer_scope.vs's JAVA-LANG / HOST-SERVED / JAVA-ARMS tables, the ones this lowering reads):
;;   C/m · (C/m a …)          C imported or a default import → <fqcn>/m, a var of the class's namespace (an alias of
;;                            the same name resolves first; a program-runtime arm — System/exit … — keeps its name;
;;                            Class/forName → vs.interop/for-name)
;;   C · a.b.C in a value     its Class value {:vs-type "java.lang.Class" :name "<fqcn>"} (vs.interop/class-for's)
;;   (C. a …) · (new C a …)   (vs.interop/construct "<fqcn>" a …) — a deftype of this ns keeps T--vs-new (leg-class)
;;   (.m x a …)               (vs.interop/invoke x "m" a …); when a host leg serves m (host-call-served?) a shim instance
;;                            (a map with :vs-type) takes invoke and any other receiver the host leg, as before
;;   class type instance? supers bases cast line-seq  → vs.interop/class-of type-of instance-of? supers bases cast
;;                            line-seq (values too: (map class xs)); instance? of a deftype of this ns keeps
;;                            expand-typepred-leg
;;   (import spec …)          the specs recorded for this ns, as an ns form's :import (vs.analyzer-scope/import-spec!)
;;   (.. x (m a) n)           (.n (.m x a)), Clojure's `..`; `(.. C (m a) …)` of a class C starts (C/m a)
;; Only outside the language's own `vs.` namespaces: the compiler, vs.core and the vs. libraries keep their host
;; spellings (a corpus member whose `.m` this rewrote would stop being one THE LINK's DROP_HC rule keeps).
(defn java-lowering? [ns]
  ;; never in the CLJS dialect: a ClojureScript namespace's interop is the CLJS lowering's (an :import of goog.Uri
  ;; marked bidi.bidi --vs-java, and its str went to vs.interop/java-str, which a CLJS program does not load)
  (and (not (string-starts-with? (vs.analyzer-scope/nsc-name ns) "vs.")) (not (cljs-lowering? ns))))

;; C/m with no alias C (vs-analyze-symbol): <fqcn>/m when C names a class, else C/m as written
(defn java-static-name [ns c m]
  (let [plain (string-concat-3 c "/" m)]
    (if (or (not (java-lowering? ns)) (vs.analyzer-scope/java-arm? plain))
      plain
      (let [imp (vs.analyzer-scope/nsc-import-get ns c)
            fq  (if imp imp (vs.analyzer-scope/java-implicit-import c))
            cls (if fq fq c)]
        (cond (and (= cls "java.lang.Class") (= m "forName")) "vs.interop/for-name"
              (nil? fq) plain
              :else (string-concat-3 fq "/" m))))))

;; class type instance? supers bases cast line-seq class? — a bare name no local or refer binds and no def of this ns
;; defines — → its vs.interop fn; else nil. `str` and `hash` too, in a namespace marked `--vs-java` (an import, a
;; constructor call, a type with a Java block — vs.interop is in front: JAVA METHOD BLOCKS at the end of this file), where
;; a Java object reads as its toString / hashes as its hashCode (vs.interop/java-str · java-hash)
(defn java-core-name [ns nm]
  (let [t (cond (= nm "class") "vs.interop/class-of"
                (= nm "type") "vs.interop/type-of"
                (= nm "instance?") "vs.interop/instance-of?"
                (= nm "supers") "vs.interop/supers"
                (= nm "bases") "vs.interop/bases"
                (= nm "cast") "vs.interop/cast"
                (= nm "line-seq") "vs.interop/line-seq"
                (= nm "class?") "vs.interop/class?*"
                (= nm "str") (if (vs.analyzer-scope/nsc-defs-has? ns "--vs-java") "vs.interop/java-str" nil)
                (= nm "hash") (if (vs.analyzer-scope/nsc-defs-has? ns "--vs-java") "vs.interop/java-hash" nil)
                :else nil)]
    (if (and t (java-lowering? ns) (not (vs.analyzer-scope/nsc-defs-has? ns nm))) t nil)))

;; STRINGS IN CHARS at the application level (UP1 A1): in a user namespace — any but the language's own libraries, the
;; namespaces whose ns form carries {:vs/lang true} (L10: the marker, never the name, selects them — `clojure.mylib` and
;; `js.mylib` are user namespaces), which keep the byte ABI they are written against (vs/docs/abi.md: the bake's tools read
;; wasm as byte strings, veil's offsets are bytes, the CLJS runtime's js. / goog. shims count and index bytes) —
;; `count`, `subs`, clojure.string/index-of and last-index-of are core.vs's
;; char rows (char-count char-index-of char-last-index-of, and `vs.core/char-subs` — a program link finds its
;; per-arity bodies prog--vs-core--char-subs--2 / --3), in value position too; a local, a refer of another fn or a
;; def of this ns of the same name keeps its own. js. / goog. (CLJSJ collation): their `count` / `subs` meet the host
;; methods' byte indexes — MEASURED on the collation's gen-2 with chars there, js.String split "héllo=wörld" at "=" into
;; ["héllo=" "örld"] (its index-of a char `from` plus a byte offset, its subs a char slice)
;; UP1 C3 adds clojure.string's upper-case lower-case trim blank? starts-with? ends-with? includes? replace: core.vs's
;; char rows (family LIBS: Character.toUpperCase / isWhitespace over chars, any object through toString, replace's
;; empty match at every char) where the byte rows map ASCII only and refuse a keyword
(defn text-chars-ns? [ns]
  (not (vs.analyzer-scope/nsc-lang? ns)))
(defn text-full-name [ns full]
  (let [t (cond (= full "clojure.string/index-of") "vs.core/char-index-of"
                (= full "clojure.string/last-index-of") "vs.core/char-last-index-of"
                (= full "clojure.core/count") "vs.core/char-count"
                (= full "clojure.core/subs") "vs.core/char-subs"
                (= full "clojure.string/upper-case") "vs.core/char-upper-case"
                (= full "clojure.string/lower-case") "vs.core/char-lower-case"
                (= full "clojure.string/trim") "vs.core/char-trim"
                (= full "clojure.string/blank?") "vs.core/char-blank?"
                (= full "clojure.string/starts-with?") "vs.core/char-starts-with?"
                (= full "clojure.string/ends-with?") "vs.core/char-ends-with?"
                (= full "clojure.string/includes?") "vs.core/char-includes?"
                (= full "clojure.string/replace") "vs.core/char-replace"
                :else nil)]
    ;; CLJS dialect namespaces get the CLJS string routing, not A1's char routing (CLJSJ collation: the two
    ;; dialects are disjoint — A1's char semantics for Clojure mode, CLJS routes for CLJS mode)
    (if (and t (text-chars-ns? ns) (not (cljs-lowering? ns))) t full)))
(defn text-core-name [ns nm]
  (if (and (or (= nm "count") (= nm "subs")) (text-chars-ns? ns) (not (cljs-lowering? ns)) (not (vs.analyzer-scope/nsc-defs-has? ns nm)))
    (if (= nm "count") "vs.core/char-count" "vs.core/char-subs")
    nil))

;; THE NUMERIC TOWER at the application level (UP1 A2): in a user namespace (A1's rule, text-chars-ns?; not the CLJS
;; dialect) the class predicates read the value's CLASS (program-runtime.wat $nkind) — a Double is no integer whatever
;; its value, an integral FLOAT64 the emitter's arithmetic boxed is a Long — a program's read-string reads its numbers
;; as their classes (the read mark) and its parse-double answers a Double: core.vs's num-* rows. The language's own
;; namespaces keep the JS-number rows they are written against (vs.wasm's DSL types its literals by `float?` and
;; `integer?`). A local, a refer of another fn or a def of this ns of the same name keeps its own.
;; and (slice 3) the arithmetic over the tower — program-runtime.wat's num-* rows, core.vs folding their other arities:
;; + - * / and the promoting, the unchecked and the int-width family, inc dec quot rem mod max min abs, the sign and
;; parity tests, the integer casts (char stays A1's) and the exact constructors
(defn num-unchecked-name [nm]
  (cond (= nm "unchecked-add") "vs.core/num-uadd"
        (= nm "unchecked-subtract") "vs.core/num-usub"
        (= nm "unchecked-multiply") "vs.core/num-umul"
        (= nm "unchecked-inc") "vs.core/num-uinc"
        (= nm "unchecked-dec") "vs.core/num-udec"
        (= nm "unchecked-negate") "vs.core/num-uneg"
        (= nm "unchecked-add-int") "vs.core/num-uadd-int"
        (= nm "unchecked-subtract-int") "vs.core/num-usub-int"
        (= nm "unchecked-multiply-int") "vs.core/num-umul-int"
        (= nm "unchecked-divide-int") "vs.core/num-udiv-int"
        (= nm "unchecked-remainder-int") "vs.core/num-urem-int"
        (= nm "unchecked-inc-int") "vs.core/num-uinc-int"
        (= nm "unchecked-dec-int") "vs.core/num-udec-int"
        (= nm "unchecked-negate-int") "vs.core/num-uneg-int"
        (= nm "unchecked-long") "vs.core/num-ulong"
        (= nm "unchecked-int") "vs.core/num-uint"
        (= nm "unchecked-short") "vs.core/num-ushort"
        (= nm "unchecked-byte") "vs.core/num-ubyte"
        (= nm "unchecked-char") "vs.core/num-uchar"
        (= nm "unchecked-double") "vs.core/num-double"
        (= nm "unchecked-float") "vs.core/num-double"
        :else nil))
;; UP1 A2 slice 5: the comparisons — exact across the kinds where the emitter's inline compare read a boxed
;; Ratio / BigDecimal / BigInt as its address (MEASURED, chain s4: (if (< 1/3 1/2) :lt :ge) :ge) — and the bit
;; operations, 64-bit with Clojure's operand contract where they ran on a 32-bit word and took any operand. Slice 6:
;; `=` and `not=` — Clojure's equality (program-runtime.wat $eqv_m strict: numbers by Numbers.equal, so (= 1 1.0)
;; false), a user namespace's alone: the language's namespaces keep the equality their shims are written to (MEASURED,
;; chain s5, every program `=` strict: java.lang.Double's `(= a 0)` false for 0.0, (Double/doubleToLongBits 0.0) hung)
(defn num-cmpbit-name [nm]
  (cond (= nm "<") "vs.core/num-lt"
        (= nm "=") "vs.core/num-equals"
        (= nm "not=") "vs.core/num-not-equals"
        (= nm ">") "vs.core/num-gt"
        (= nm "<=") "vs.core/num-le"
        (= nm ">=") "vs.core/num-ge"
        (= nm "bit-and") "vs.core/num-band"
        (= nm "bit-or") "vs.core/num-bor"
        (= nm "bit-xor") "vs.core/num-bxor"
        (= nm "bit-and-not") "vs.core/num-bandn"
        (= nm "bit-not") "vs.core/num-bnot"
        (= nm "bit-shift-left") "vs.core/num-shl"
        (= nm "bit-shift-right") "vs.core/num-shr"
        (= nm "unsigned-bit-shift-right") "vs.core/num-ushr"
        (= nm "bit-set") "vs.core/num-bset"
        (= nm "bit-clear") "vs.core/num-bclr"
        (= nm "bit-flip") "vs.core/num-bflip"
        (= nm "bit-test") "vs.core/num-btest"
        :else nil))
(defn num-arith-name [nm]
  (cond (= nm "+") "vs.core/num-add"
        (= nm "-") "vs.core/num-sub"
        (= nm "*") "vs.core/num-mul"
        (= nm "/") "vs.core/num-div"
        (= nm "inc") "vs.core/num-inc"
        (= nm "dec") "vs.core/num-dec"
        (= nm "zero?") "vs.core/num-zero?"
        (= nm "pos?") "vs.core/num-pos?"
        (= nm "neg?") "vs.core/num-neg?"
        (= nm "quot") "vs.core/num-quot"
        (= nm "rem") "vs.core/num-rem"
        (= nm "mod") "vs.core/num-mod"
        (= nm "max") "vs.core/num-max"
        (= nm "min") "vs.core/num-min"
        (= nm "abs") "vs.core/num-abs"
        (= nm "even?") "vs.core/num-even?"
        (= nm "odd?") "vs.core/num-odd?"
        (= nm "+'") "vs.core/num-addp"
        (= nm "-'") "vs.core/num-subp"
        (= nm "*'") "vs.core/num-mulp"
        (= nm "inc'") "vs.core/num-incp"
        (= nm "dec'") "vs.core/num-decp"
        (= nm "long") "vs.core/num-long"
        (= nm "int") "vs.core/num-int"
        (= nm "short") "vs.core/num-short"
        (= nm "byte") "vs.core/num-byte"
        (= nm "bigint") "vs.core/num-bigint"
        (= nm "biginteger") "vs.core/num-bigint"
        (= nm "bigdec") "vs.core/num-bigdec"
        (= nm "rationalize") "vs.core/num-rationalize"
        (= nm "numerator") "vs.core/num-numerator"
        (= nm "denominator") "vs.core/num-denominator"
        (string-starts-with? nm "unchecked-") (num-unchecked-name nm)
        :else (num-cmpbit-name nm)))
(defn num-name [nm]
  (cond (= nm "float?") "vs.core/num-float?"
        (= nm "double?") "vs.core/num-float?"
        (= nm "integer?") "vs.core/num-integer?"
        (= nm "int?") "vs.core/num-int?"
        (= nm "rational?") "vs.core/num-rational?"
        (= nm "pos-int?") "vs.core/num-pos-int?"
        (= nm "neg-int?") "vs.core/num-neg-int?"
        (= nm "nat-int?") "vs.core/num-nat-int?"
        (= nm "read-string") "vs.core/num-read-string"
        (= nm "parse-double") "vs.core/num-parse-double"
        :else (num-arith-name nm)))

(defn num-predicate-name [nm]
  ;; the A2 number predicates (float? double? integer? int? rational? pos-int? neg-int? nat-int?) are
  ;; dialect-free core vocabulary — clojure.core and cljs.core both carry them, and unlike the arithmetic /
  ;; cast family they name no byte-ABI behaviour a {:vs/lang true} namespace keeps. They resolve in every
  ;; analysis context: MEASURED on the shipped pair (02c86f56) — a namespace analyzed for the compiler's
  ;; macro environment (eve.encoding, pulled in by eve.deftype's macro support graph) died at its bare
  ;; double? with no route at all, where the same file compiled clean as a program (the vs-seat wall,
  ;; reqatom form 24209)
  (cond
    (= nm "float?") "vs.core/num-float?"
    (= nm "double?") "vs.core/num-float?"
    (= nm "integer?") "vs.core/num-integer?"
    (= nm "int?") "vs.core/num-int?"
    (= nm "rational?") "vs.core/num-rational?"
    (= nm "pos-int?") "vs.core/num-pos-int?"
    (= nm "neg-int?") "vs.core/num-neg-int?"
    (= nm "nat-int?") "vs.core/num-nat-int?"
    :else nil))
(defn num-ns? [ns] (and (text-chars-ns? ns) (not (cljs-lowering? ns))))
(defn num-core-name [ns nm]
  (if (not (vs.analyzer-scope/nsc-defs-has? ns nm))
    (let [p (num-predicate-name nm)]
      (if p p (if (num-ns? ns) (num-name nm) nil)))
    nil))
;; clojure.core/<name> is the routed name; vs.core/<name>, for a name A2 routes, is the language's own fn (UP1 A2
;; slice 6): a user namespace's `byte` is Clojure's checked cast, and `vs.core/byte` the one-byte string vs/docs/abi.md
;; §Bytes names — MEASURED on chain s6: (vs.core/byte 65) ran to RUN-TRIP vs.core/byte, the name bound to no row
(defn num-full-name [ns full]
  (if (num-ns? ns)
    (cond
      (string-starts-with? full "clojure.core/")
      (let [t (num-name (substring-from full 13))]
        (if t t full))
      (string-starts-with? full "vs.core/")
      (let [b (substring-from full 8)]
        (if (num-name b) b full))
      :else full)
    (if (string-starts-with? full "clojure.core/")
      (let [p (num-predicate-name (substring-from full 13))]
        (if p p full))
      full)))

;; (slurp f & opts) · (spit f content & opts) — Clojure's slurp and spit open any clojure.java.io source (a File, a URL,
;; a Reader, an InputStream …) and take an options map; the WASI arms (prog:slurp/1, prog:spit/2) take a path string.
;; So: a literal path with no options keeps the arm; any other source is tested at run time — a string takes the arm,
;; anything else vs.interop/-slurp · -spit, which hand it to clojure.java.io's -slurp · -spit once that namespace has
;; loaded (the launcher loads it beside any Java spelling); options always go to vs.interop. MEASURED on the base (UP1
;; A6): `(spit f "abc")` of a java.io.File instance threw the File (the arm refuses a non-string) and
;; `(spit p "x" :append true)` linked to a named trap. The run-time test binds the source to java-io-f__ first; a form
;; whose source is that local is the test's own call, the arm's.
(defn java-io-call? [head form scope ns]
  (if (and (reader-symbol? head) (nil? (reader-symbol-ns head)) (java-lowering? ns))
    (let [nm (reader-symbol-name head)
          n  (form-count form)]
      (if (and (or (and (= nm "slurp") (>= n 2)) (and (= nm "spit") (>= n 3)))
               (nil? (scope-local scope nm))
               (nil? (vs.analyzer-scope/nsc-resolve ns nm))
               (not (vs.analyzer-scope/nsc-defs-has? ns nm)))
        (let [src   (form-nth form 1)
              plain (if (= nm "slurp") (= n 2) (= n 3))]
          (if (reader-symbol? src)                         ;; a symbol is a tagged string: asked first
            (not (and (nil? (reader-symbol-ns src)) (= (reader-symbol-name src) "java-io-f__")))
            ;; ROW v2 + DEFER: the armed text def's slurp is lowered whatever its source (a literal path too)
            (if (if (= nm "slurp") (deref rd-slurp-arm) false) true (not (and plain (string-form? src))))))
        false))
    false))

;; the lowered form: (let [java-io-f__ f] (if (string? java-io-f__) (slurp java-io-f__) (vs.interop/-slurp java-io-f__))),
;; the same for spit with java-io-c__ the content; with options, (vs.interop/-slurp f (hash-map opt …))
(defn java-io-form [head form]
  (let [nm     (reader-symbol-name head)
        n      (form-count form)
        f      (reader-symbol "java-io-f__")
        c      (reader-symbol "java-io-c__")
        target (vs.reader-host/sym (if (= nm "slurp") "-slurp" "-spit") "vs.interop")
        lead   (if (= nm "slurp") 2 3)]
    (if (= n lead)
      (make-list (accumulator-3 (reader-symbol "let")
                                (make-vector (if (= nm "slurp")
                                               (accumulator-2 f (form-nth form 1))
                                               (accumulator-4 f (form-nth form 1) c (form-nth form 2))))
                                (make-list (accumulator-4 (reader-symbol "if")
                                                          (make-list (accumulator-2 (reader-symbol "string?") f))
                                                          (make-list (if (= nm "slurp") (accumulator-2 (rd-slurp-head head) f) (accumulator-3 head f c)))
                                                          (make-list (if (= nm "slurp") (accumulator-2 target f) (accumulator-3 target f c)))))))
      (make-list (__vs-jsConcat (if (= nm "slurp")
                                  (accumulator-2 target (form-nth form 1))
                                  (accumulator-3 target (form-nth form 1) (form-nth form 2)))
                                (accumulator-1 (make-list (__vs-jsConcat (accumulator-1 (reader-symbol "hash-map"))
                                                                         (form-slice form lead)))))))))

;; a bare name nothing else binds, naming a class (an import, a dotted a.b.C, a default import) → its fqcn; nil outside
;; the lowering
(defn java-class-symbol [ns nm]
  (if (java-lowering? ns) (vs.analyzer-scope/class-name-for ns nm) nil))

;; a.b.C in the lowering names its class even where the core roster lists the name (core_vars.vs keeps
;; "clojure.lang.BigInt" / "cljs.core.UUID" for the core's own instance? checks), as Clojure evaluates a.b.C to the
;; class. MEASURED: `(= clojure.lang.BigInt (type 1N))` was false — the symbol linked to the roster's by-name fn
;; (`#object[fn]`), wide_literal_test's bigint-stays-bigint.
(defn java-dotted-class? [ns nm]
  (and (java-lowering? ns) (vs.analyzer-scope/dotted-class-name? nm)))

;; the Class value of `fqcn`: the ONE object vs.core/prog-h-type-object holds for the class's name (L11 C13, RAM-04) — a
;; plain map {:vs-type "java.lang.Class" :name fqcn}, equal to what vs.interop/class-for answers, and the very block `T` of a
;; deftype is bound to and `(class (T. 1))` answers, so `(identical? (class x) a.b.T)` holds as on the JVM. A fresh map literal at
;; each evaluation was equal to it and never identical to anything, not even to the literal of the same class beside it
;; (MEASURED: `(identical? String String)` false). The registry keys by qname, the class's last dot its slash: a.b.T → "a.b/T"
(defn class-value-node [fqcn scope ns opts]
  (let [i (vs.analyzer-scope/-last-dot fqcn)
        q (if (> i 0) (string-concat-3 (subs fqcn 0 i) "/" (subs fqcn (+ i 1))) fqcn)]
    (make-call-node (make-var-node (__vs-internId "vs.core/prog-h-type-object") "vs.core/prog-h-type-object")
                    (form-vec (reader-accum-push (reader-accum-new) (vs-analyze q scope ns opts))))))

;; (fname lead form[start] …) as a call node — `lead` an analyzed node, the rest of `form` from `start` analyzed here
(defn java-call-node [fname lead form start scope ns opts]
  (let [n (form-count form)]
    (loop [i start acc (reader-accum-push (reader-accum-new) lead)]
      (if (< i n)
        (recur (+ i 1) (reader-accum-push acc (vs-analyze-child (form-nth form i) scope ns opts i)))
        (make-call-node (make-var-node (__vs-internId fname) fname) (form-vec acc))))))

;; (.m x a …) → (vs.interop/invoke x "m" a …)
(defn java-invoke-node [m form scope ns opts]
  (let [n (form-count form)]
    (loop [i 2 acc (reader-accum-push (reader-accum-push (reader-accum-new) (vs-analyze-child (form-nth form 1) scope ns opts 1))
                                      (vs-analyze m scope ns opts))]
      (if (< i n)
        (recur (+ i 1) (reader-accum-push acc (vs-analyze-child (form-nth form i) scope ns opts i)))
        (make-call-node (make-var-node (__vs-internId "vs.interop/invoke") "vs.interop/invoke") (form-vec acc))))))

;; (.m x a …) of a served m → (if (if (map? x) (get x :vs-type) false) (vs.interop/invoke x "m" a …) (.m x a …)): a shim
;; instance takes invoke, any other receiver the host leg as before — but a VAR's `.get` (UP1 D1: Var.get(), the var's
;; value) is the Var shim's too, the test `(var? x)` in place of false for `get` alone. A compound receiver is bound once first,
;; (let [java-o__ x] (.m java-o__ a …)). A program with no vs.interop in front links the untaken branch's name to a
;; stub (MEASURED: a `vs.` name no def binds links and trips only when called).
;; the served arities and the collection methods are vs.analyzer-scope's HOST-ARITIES block (one table: the REPL's
;; evaluator is generated from it, vs/repl/gen-vocab.py)
(defn java-served-node [m form scope ns opts]
  (let [t (form-nth form 1)]
    (if (reader-symbol? t)
      (make-if-node
        (vs-analyze (make-list (accumulator-4 (reader-symbol "if")
                                              (make-list (accumulator-2 (vs.reader-host/sym "rt-map?" "vs.core") t))   ;; a deftype instance too
                                              (make-list (accumulator-3 (vs.reader-host/sym "get" "clojure.core") t (reader-keyword "vs-type")))
                                              (if (= m "get") (make-list (accumulator-2 (vs.reader-host/sym "rt-var?" "vs.core") t)) false)))
                    scope ns opts)
        (java-invoke-node m form scope ns opts)
        (cond
          (vs.analyzer-scope/host-coll-method? m)
          (make-if-node
            (vs-analyze (make-list (accumulator-2 (reader-symbol "coll?") t)) scope ns opts)
            (vs-analyze (make-list (__vs-jsConcat (accumulator-2 (reader-symbol m) t) (form-slice form 2))) scope ns opts)
            (java-invoke-node m form scope ns opts))
          (and (= m "charAt") (= (form-count form) 3))
          ;; a String's charAt is a CHAR (UP1 A1 — Clojure's `(.charAt s i)` is a Character): the char at index i as
          ;; core `nth` reads a string (out of range throws, as Java's charAt does); the host leg answers a one-byte
          ;; string, which the language's own `vs.` namespaces keep (no lowering there)
          (make-call-node (make-var-node (__vs-internId "nth") "nth")
                          (form-vec (reader-accum-push (reader-accum-push (reader-accum-new) (vs-analyze-child t scope ns opts 1))
                                                       (vs-analyze-child (form-nth form 2) scope ns opts 2))))
          (and (= m "substring") (or (= (form-count form) 3) (= (form-count form) 4)))
          ;; a String's substring is the JDK's (UP1 host-surface, c6283): char indexes, and a bounds fault throws
          ;; StringIndexOutOfBoundsException — vs.core/char-subs's contract. The host leg's sub1/sub2 clamp (JS
          ;; semantics) and stay for the language's own namespaces, whose code is written against the builder's
          ;; byte rows (program_runtime.vs's A1 settlement); a user namespace's dot form is Clojure's.
          (make-call-node (make-var-node (__vs-internId "vs.core/char-subs") "vs.core/char-subs")
                          (form-vec (if (= (form-count form) 3)
                                      (reader-accum-push (reader-accum-push (reader-accum-new) (vs-analyze-child t scope ns opts 1))
                                                         (vs-analyze-child (form-nth form 2) scope ns opts 2))
                                      (reader-accum-push (reader-accum-push (reader-accum-push (reader-accum-new) (vs-analyze-child t scope ns opts 1))
                                                                             (vs-analyze-child (form-nth form 2) scope ns opts 2))
                                                         (vs-analyze-child (form-nth form 3) scope ns opts 3)))))
          (and (or (= m "indexOf") (= m "lastIndexOf")) (= (form-count form) 3))
          ;; a String's 2-arg indexOf / lastIndexOf is the JDK's (D69): char indexes, -1 on a miss — the
          ;; 3-arg route's own helpers (vs.core/prog-h-jindex-of / prog-h-jlast-index-of, c6244) at from 0 /
          ;; at from past every char index. The host leg counts BYTES, so (.indexOf "é-b" "-") answered 2
          ;; where Clojure answers 1, and the answer did not pair with .substring's char view (c6283). A
          ;; non-string receiver keeps the host leg, as before this arm.
          (make-if-node
            ;; IDXOF (box 2026-11-15): the receiver test calls the string? ROW (vs.core/prog--string?--1, the same idiom
            ;; as the DEFER arm's vs.core/prog--slurp--1) — the qualified symbol vs.core/string? names a var no compiled
            ;; program binds, so the test trapped (idiomatic_fold's RUN-TRIP 'vs.core/string?')
            (vs-analyze (make-list (accumulator-2 (vs.reader-host/sym "prog--string?--1" "vs.core") t)) scope ns opts)
            (make-call-node (make-var-node (__vs-internId (if (= m "indexOf") "vs.core/prog-h-jindex-of" "vs.core/prog-h-jlast-index-of"))
                                           (if (= m "indexOf") "vs.core/prog-h-jindex-of" "vs.core/prog-h-jlast-index-of"))
                            (form-vec (reader-accum-push (reader-accum-push (reader-accum-push (reader-accum-new) (vs-analyze-child t scope ns opts 1))
                                                                           (vs-analyze-child (form-nth form 2) scope ns opts 2))
                                                         (make-literal-node (if (= m "indexOf") 0 2147483647)))))
            (make-interop-node m (vs-analyze-child t scope ns opts 1) (vs-analyze-children form scope ns opts 2 true)))
          :else
          (make-interop-node m (vs-analyze-child t scope ns opts 1) (vs-analyze-children form scope ns opts 2 true))))
      (vs-analyze (make-list (accumulator-3 (reader-symbol "let")
                                            (make-vector (accumulator-2 (reader-symbol "java-o__") t))
                                            (make-list (__vs-jsConcat (accumulator-2 (form-nth form 0) (reader-symbol "java-o__"))
                                                                      (form-slice form 2)))))
                  scope ns opts))))

;; `C.` / `a.b.C.` naming a class (a deftype of this ns is leg-ctor-name's, asked first) → its fqcn, else nil
(defn java-ctor-class [head ns]
  (let [nm (reader-symbol-name head)
        n  (string-length nm)]
    (if (and (> n 1) (string-ends-with? nm ".") (not (string-starts-with? nm "."))
             (nil? (reader-symbol-ns head)) (java-lowering? ns))
      (vs.analyzer-scope/class-name-for ns (subs nm 0 (- n 1)))
      nil)))

;; (import spec …) as a form: the specs recorded for this ns, the value nil — unless a local or a def of this ns is
;; named `import`
(defn java-import-form? [head scope ns]
  (and (reader-symbol? head) (nil? (reader-symbol-ns head)) (= (reader-symbol-name head) "import")
       (nil? (scope-local scope "import")) (not (vs.analyzer-scope/nsc-defs-has? ns "import"))))

;; (definterface Name sig …) — a bare `definterface` no local, def or refer of this ns names, Name a bare symbol. Clojure's
;; expansion is (let [] (gen-interface :name <ns, munged>.Name :methods […]) (import <ns, munged>.Name)): the interface's
;; class, imported into the namespace. One value model generates no interface; what the form leaves is that import, so
;; the namespace's Name names the class <ns>.Name, and a deftype / reify block of it is a JAVA block (JAVA METHOD BLOCKS):
;; its methods register with vs.interop, (.m x …) of an instance dispatches to them and (instance? Name x) answers by
;; them. The value is nil, as import's is here (Clojure's is the class). MEASURED before (the macro lane U3, image
;; b3a0f9db): eve.flat.chunk's (definterface IBuf …) — the :clj arm, the one a ValueScript read takes — stopped its
;; deftype Buf, "Unable to resolve symbol: IBuf in this context"; sem/di1 is the cut (JVM: SEM 17 true false)
(defn java-definterface-form? [head form scope ns]
  (and (reader-symbol? head) (nil? (reader-symbol-ns head)) (= (reader-symbol-name head) "definterface")
       (> (form-count form) 1) (reader-symbol? (form-nth form 1)) (nil? (reader-symbol-ns (form-nth form 1)))
       (nil? (scope-local scope "definterface")) (not (vs.analyzer-scope/nsc-defs-has? ns "definterface"))
       (nil? (vs.analyzer-scope/nsc-resolve ns "definterface"))))
(defn dashes-to-underscores [s]                   ;; Clojure's namespace-munge of a namespace name
  (let [n (string-length s)]
    (loop [i 0 out ""]
      (if (< i n)
        (let [c (subs s i (+ i 1))] (recur (+ i 1) (str out (if (= c "-") "_" c))))
        out))))
(defn java-definterface! [form ns]
  (let [nm (reader-symbol-name (form-nth form 1))]
    (vs.analyzer-scope/nsc-add-def! ns "--vs-java")
    (vs.analyzer-scope/nsc-add-import! ns nm (str (dashes-to-underscores (vs.analyzer-scope/nsc-name ns)) "." nm))))

;; (.. x f …) → the method calls nested, Clojure's `..`: a list f = (m a …) → (.m acc a …), a symbol f = m → (.m acc);
;; when x is a class C (not a local), the first step is the static call (C/m a …)
(defn dots-form [form scope ns]
  (let [n  (form-count form)
        x  (form-nth form 1)
        c  (if (and (reader-symbol? x) (nil? (reader-symbol-ns x)) (nil? (scope-local scope (reader-symbol-name x))))
             (java-class-symbol ns (reader-symbol-name x))
             nil)
        f1 (form-nth form 2)
        s1 (if (nil? c)
             nil
             (if (form-list? f1)
               (make-list (__vs-jsConcat (accumulator-1 (vs.reader-host/sym (reader-symbol-name (form-nth f1 0)) c))
                                         (form-slice f1 1)))
               (make-list (accumulator-1 (vs.reader-host/sym (reader-symbol-name f1) c)))))]
    (loop [i (if (nil? c) 2 3) acc (if (nil? c) x s1)]
      (if (< i n)
        (let [f (form-nth form i)]
          (recur (+ i 1)
                 (if (form-list? f)
                   (make-list (__vs-jsConcat (accumulator-2 (reader-symbol (str "." (reader-symbol-name (form-nth f 0)))) acc)
                                             (form-slice f 1)))
                   (make-list (accumulator-2 (reader-symbol (str "." (reader-symbol-name f))) acc)))))
        acc))))

;; ══ JAVA METHOD BLOCKS — deftype / defrecord / reify (UP1 A6d unit 3, test/up1-conformance/A6-CONTRACT.md §5) ══════
;; `(deftype T [f …] Object (toString [_] …) Runnable (run [_] …) P (m [_] …))`: a block whose symbol names a class — an
;; import, a dotted a.b.C, a java.lang default, Object — and is no protocol of the program is a JAVA block. Its methods
;; register `<ns>.<T>` with vs.interop (macros.vs expand-java-type-leg), so `(.run t)`, `(instance? Runnable t)` and
;; `(str t)` answer as on the JVM; a protocol block stays extend-type's, as before. reify makes an object that carries its
;; own closures (macros.vs expand-reify-leg). A namespace with a Java block is marked `--vs-java`: there `str` reads a
;; Java object's toString (java-core-name → vs.interop/java-str). Only outside the language's own `vs.` namespaces.

;; a type's block symbol as the class it names, or nil: a protocol — a qualified name (another namespace's var), a def
;; of this ns, a referred name — or no class at all (the protocol path, which refuses an unknown name as before)
(defn java-block-class [s ns]
  (if (and (java-lowering? ns) (reader-symbol? s) (nil? (reader-symbol-ns s))
           (nil? (vs.analyzer-scope/nsc-resolve ns (reader-symbol-name s))))
    (vs.analyzer-scope/class-name-for ns (reader-symbol-name s))
    nil))

;; one part of a type form's blocks, from index `start` (leading option pairs — `:no-print true` — dropped): what 0 the
;; protocol blocks as written (their symbols and method specs), 1 the Java blocks' classes but java.lang.Object, 2 every
;; method spec of every block, 3 whether a Java block is there
(defn java-type-part [form start ns what]
  (let [n  (form-count form)
        i0 (loop [i start] (if (and (< (+ i 1) n) (reader-keyword? (form-nth form i))) (recur (+ i 2)) i))]
    (loop [i i0 java nil acc (reader-accum-new) any false]
      (if (>= i n)
        (if (= what 3) any (make-vector acc))
        (let [x (form-nth form i)]
          (cond
            (reader-symbol? x)
              (let [c (java-block-class x ns)]
                (recur (+ i 1) c
                       (cond (= what 0) (if c acc (reader-accum-push acc x))
                             (= what 1) (if (and c (not (= c "java.lang.Object"))) (reader-accum-push acc c) acc)
                             :else acc)
                       (or any (not (nil? c)))))
            (form-list? x)
              (recur (+ i 1) java
                     (cond (= what 0) (if java acc (reader-accum-push acc x))
                           (= what 2) (reader-accum-push acc x)
                           :else acc)
                     any)
            :else (recur (+ i 1) java acc any)))))))

;; THE OVERLOADS BY TYPE (the macro lane U3, 2026-11-17). A Java interface may declare one method name at one arity
;; twice, told apart by parameter type — java.util.List's remove(int) / remove(Object) — and a deftype or reify
;; implements both, each hinted (Clojure requires it: "Must hint overloaded method"). One value model has one fn per
;; name and arity, so the specs of a name and arity are merged into ONE spec whose body picks the overload at run time
;; as Java's resolution does for these types: a spec whose parameters carry a primitive hint (^int ^long ^short ^byte
;; ^double ^float → number?, ^char → char?, ^boolean → boolean?) is taken when its hinted arguments are of that kind,
;; tried in the order written; the first spec with no primitive hint (an Object, a class) is the rest, else the last.
;; Each branch is (let [<its params> <the merged params>] <its body>). MEASURED before (image ada4c932): sem/ov1 — "Can't
;; have 2 overloads with same arity"; eve.flat.chunk's four defseqhandle handles (java.util.List) the same, four rows
(defn ovl-simple? [s]
  (and (form-list? s) (> (form-count s) 1) (reader-symbol? (form-nth s 0)) (form-vector? (form-nth s 1))))
(defn ovl-key [s] (str (reader-symbol-name (form-nth s 0)) "/" (form-count (form-nth s 1))))
(defn ovl-prim-pred [p]
  (let [m (if (reader-symbol? p) (reader-symbol-meta p) nil)
        t (if m (vs.analyzer-scope/meta-get m "tag") nil)
        nm (cond (reader-symbol? t) (reader-symbol-name t) (js-string? t) t :else nil)]
    (cond (nil? nm) nil
          (or (= nm "int") (= nm "long") (= nm "short") (= nm "byte") (= nm "double") (= nm "float")) "number?"
          (= nm "char") "char?"
          (= nm "boolean") "boolean?"
          :else nil)))
;; the spec's test over the merged params ps: (and (number? ovl__1) …) of its primitive-hinted params, nil when none
(defn ovl-test [s ps]
  (let [pv (form-nth s 1) n (form-count pv)]
    (loop [i 0 acc (reader-accum-new) k 0]
      (if (< i n)
        (let [pr (ovl-prim-pred (form-nth pv i))]
          (if (nil? pr)
            (recur (+ i 1) acc k)
            (recur (+ i 1) (reader-accum-push acc (make-list (accumulator-2 (reader-symbol pr) (form-nth ps i)))) (+ k 1))))
        (cond (= k 0) nil
              (= k 1) (form-nth acc 0)
              :else (make-list (__vs-jsConcat (accumulator-1 (reader-symbol "and")) acc)))))))
(defn ovl-branch [s ps]
  (let [pv (form-nth s 1) n (form-count pv)
        bv (loop [i 0 a (reader-accum-new)]
             (if (< i n) (recur (+ i 1) (reader-accum-push (reader-accum-push a (form-nth pv i)) (form-nth ps i))) (make-vector a)))]
    (make-list (__vs-jsConcat (accumulator-2 (reader-symbol "let") bv) (form-slice s 2)))))
(defn ovl-merge [grp]
  (let [s0 (form-nth grp 0)
        n (form-count grp)
        np (form-count (form-nth s0 1))
        ps (loop [i 0 a (reader-accum-new)] (if (< i np) (recur (+ i 1) (reader-accum-push a (reader-symbol (str "ovl__" i)))) (make-vector a)))
        dflt (loop [i 0] (cond (>= i n) (- n 1) (nil? (ovl-test (form-nth grp i) ps)) i :else (recur (+ i 1))))
        body (loop [i (- n 1) acc (ovl-branch (form-nth grp dflt) ps)]
               (if (< i 0)
                 acc
                 (let [t (if (= i dflt) nil (ovl-test (form-nth grp i) ps))]
                   (recur (- i 1) (if (nil? t) acc (make-list (accumulator-4 (reader-symbol "if") t (ovl-branch (form-nth grp i) ps) acc)))))))]
    (make-list (accumulator-3 (form-nth s0 0) ps body))))
;; the method specs (a vector form) with each name-and-arity group of two or more merged, at its first spec's place
(defn java-merge-overloads [specs]
  (let [n (form-count specs)]
    (loop [i 0 acc (reader-accum-new)]
      (if (>= i n)
        (make-vector acc)
        (let [s (form-nth specs i)]
          (if (not (ovl-simple? s))
            (recur (+ i 1) (reader-accum-push acc s))
            (let [k (ovl-key s)
                  seen (loop [j 0] (cond (>= j i) false
                                         (let [t (form-nth specs j)] (and (ovl-simple? t) (= (ovl-key t) k))) true
                                         :else (recur (+ j 1))))]
              (if seen
                (recur (+ i 1) acc)
                (let [grp (loop [j i g (reader-accum-new)]
                            (if (>= j n)
                              (make-vector g)
                              (let [t (form-nth specs j)]
                                (recur (+ j 1) (if (and (ovl-simple? t) (= (ovl-key t) k)) (reader-accum-push g t) g)))))]
                  (recur (+ i 1) (reader-accum-push acc (if (= (form-count grp) 1) s (ovl-merge grp)))))))))))))

;; (deftype T [f …] …) with a Java block → (do <the deftype of its protocol blocks> (vs.interop/register-class! …))
(defn java-deftype-form [form type-name ns mut]
  (let [nsn   (vs.analyzer-scope/nsc-name ns)
        kind  (deftype-kind ns type-name)
        pform (make-list (__vs-jsConcat (accumulator-3 (form-nth form 0) (form-nth form 1) (form-nth form 2))
                                        (form-slice (java-type-part form 3 ns 0) 0)))]
    (make-list (accumulator-3 (reader-symbol "do")
                              (vs.macros/expand-deftype-leg-k (str nsn "/" type-name) type-name pform mut kind)
                              (vs.macros/expand-java-type-leg (str nsn "." type-name) (java-type-part form 3 ns 1)
                                                              (form-nth form 2) (java-merge-overloads (java-type-part form 3 ns 2)) mut)))))

;; (reify …) — a bare `reify` no local, def or refer of this ns names
(defn java-reify-form? [head scope ns]
  (and (reader-symbol? head) (nil? (reader-symbol-ns head)) (= (reader-symbol-name head) "reify")
       (nil? (scope-local scope "reify")) (nil? (vs.analyzer-scope/nsc-resolve ns "reify"))))

;; this reify site's number in ns: the first k with no `--vs-reify/<k>` mark, marked
(defn java-reify-site! [ns]
  (loop [k 1]
    (if (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-reify/" k))
      (recur (+ k 1))
      (do (vs.analyzer-scope/nsc-add-def! ns (str "--vs-reify/" k)) k))))

;; (reify B (m [this …] body…) …) → macros.vs expand-reify-leg, the site's key "<ns>/reify__<k>", class "<ns>.reify__<k>"
(defn java-reify-form [form ns]
  (let [k     (java-reify-site! ns)
        nsn   (vs.analyzer-scope/nsc-name ns)
        java? (java-type-part form 1 ns 3)]
    (if java? (vs.analyzer-scope/nsc-add-def! ns "--vs-java") nil)
    (vs.macros/expand-reify-leg (str nsn "/reify__" k) (str nsn ".reify__" k)
                                (java-type-part form 1 ns 0) (java-type-part form 1 ns 1)
                                (java-merge-overloads (java-type-part form 1 ns 2)) java?)))

;; (C/.m x args…): Clojure 1.12's qualified instance method — the method m of class C on x, as (.m x args…) calls it
;; (one value model: the class names no other dispatch). MEASURED before (UP1 finish, the b9 builder): (String/.length
;; "hello") tripped RUN-TRIP java.lang.String/.length (c5706-c5709, c5722)
(defn qualified-method-head? [head form]
  (and (reader-symbol? head) (not (nil? (reader-symbol-ns head))) (not (= (reader-symbol-ns head) "js"))
       (string-starts-with? (reader-symbol-name head) ".") (> (string-length (reader-symbol-name head)) 1)
       (not (string-starts-with? (reader-symbol-name head) ".-")) (> (form-count form) 1)))
;; (. target member args…) · (. target (member args…)): Clojure's dot special form, as the member call the analyzer
;; lowers — (.member target args…), (.-f target) for a -f member, and for a class target the static call (C/member
;; args…), as dots-form spells `..`'s steps. MEASURED before (UP1 finish, the b11 builder): (. "hello" (length)) and
;; (. "hello" substring 1 3) stopped the compile "Unable to resolve symbol: length / substring" (c5146-c5148)
(defn java-dot-form? [head form scope]
  (and (reader-symbol? head) (nil? (reader-symbol-ns head)) (= (reader-symbol-name head) ".")
       (nil? (scope-local scope ".")) (> (form-count form) 2)
       (let [m (form-nth form 2)]
         (or (reader-symbol? m) (and (form-list? m) (> (form-count m) 0) (reader-symbol? (form-nth m 0)))))))
(defn java-dot-form [form scope ns]
  (let [t (form-nth form 1)
        m0 (form-nth form 2)
        lst (form-list? m0)
        m (if lst (form-nth m0 0) m0)
        mn (reader-symbol-name m)
        args (if lst (form-slice m0 1) (form-slice form 3))
        cls (if (and (reader-symbol? t) (nil? (reader-symbol-ns t)) (nil? (scope-local scope (reader-symbol-name t))))
              (java-class-symbol ns (reader-symbol-name t))
              nil)]
    (cond
      (not (nil? cls)) (make-list (__vs-jsConcat (accumulator-1 (vs.reader-host/sym mn cls)) args))
      (string-starts-with? mn "-") (make-list (accumulator-2 (reader-symbol (str "." mn)) t))
      :else (make-list (__vs-jsConcat (accumulator-2 (reader-symbol (str "." mn)) t) args)))))

;; (locking x body…) · (monitor-enter x) · (monitor-exit x) — a bare name no local, def or refer of this ns names, with an
;; operand. One thread: the monitor is the object's identity and nothing contends for it, so `locking` is its body
;; (Clojure's own expansion is (let [lockee__ x] (try (monitor-enter lockee__) body… (finally (monitor-exit …))))) and
;; the two monitor forms evaluate their operand to nil. The body sits in a try, as in Clojure's expansion, so a recur in it
;; is refused, "Cannot recur across try" — MEASURED before (UP1 finish, the b6 builder): (let [o (Object.)] (loop [i 0]
;; (locking o (if (< i 3) (recur (inc i)) i)))) answered 3 (c0869, :throws)
(defn java-sync-form? [head form scope ns]
  (and (reader-symbol? head) (nil? (reader-symbol-ns head)) (> (form-count form) 1)
       (let [n (reader-symbol-name head)]
         (and (or (= n "locking") (= n "monitor-enter") (= n "monitor-exit"))
              (nil? (scope-local scope n)) (nil? (vs.analyzer-scope/nsc-resolve ns n))))))
(defn java-sync-form [head form]
  (if (and (= (reader-symbol-name head) "locking") (> (form-count form) 2))
    (make-list (accumulator-3 (reader-symbol "let")
                              (make-vector (accumulator-2 (reader-symbol "lockee__") (form-nth form 1)))
                              (make-list (__vs-jsConcat (accumulator-1 (reader-symbol "try"))
                                                        (__vs-jsConcat (form-slice form 2)
                                                                       (accumulator-1 (make-list (accumulator-2 (reader-symbol "finally") false))))))))
    (make-list (accumulator-3 (reader-symbol "let")
                              (make-vector (accumulator-2 (reader-symbol "lockee__") (form-nth form 1)))
                              (make-list (accumulator-3 (reader-symbol "if") false false))))))

;; ══ CLJS INTEROP — the lowering (CLJSJ, docs/cljs-compat/design.md §6) ═════════════════════════════════════════════
;; ClojureScript's host spellings lower to the vs.cljs runtime (src/vs/cljs.vs: a library the launcher compiles in front
;; of a program with a CLJS file in it — THE CLJS PRELUDE). Only in the CLJS DIALECT: the forms after a `#vs/dialect
;; "cljs"` directive (the reader turns it into (--vs-dialect "cljs"), read here), which the launcher writes before each
;; .cljs / .cljc file it composes; never in the language's own `vs.` namespaces. The Java lowering above is not changed:
;; in the CLJS dialect these arms are asked first, so a spelling they serve never reaches it, and a compile with no
;; directive (every compile with no CLJS file) analyzes exactly as before.
;;   js/X · js/X.a.b              (vs.cljs/global "X") · its properties read one by one (vs.cljs/get-prop); js/undefined nil
;;   (js/f a …) · (js/X.a.m a …)  (vs.cljs/call-global "f" a …) · (vs.cljs/invoke <X.a> "m" a …)
;;   (js/X. a …) · (new js/X a …) · (new e a …)   (vs.cljs/construct <X> a …) — a deftype of this ns keeps T--vs-new
;;   (.m x a …) · (.-p x)         (vs.cljs/invoke x "m" a …) · (vs.cljs/get-prop x "p"); a field of a deftype of this ns
;;                                read as (.f x) with no argument is the field
;;   (set! (.-p x) v) · (set! js/a.b v) · (set! (aget o k) v)   vs.cljs/set-prop! · set-global! · js-aset
;;   (goog.a.b x …) · (goog.A. x …) a bare dotted head from goog.   (vs.cljs/call-global "goog.a.b" x …) · construct
;;   (exists? js/a.b)             (vs.cljs/exists-path? ["a" "b"])
;;   aget aset alength array js-obj into-array to-array clj->js js->clj js-keys js-delete js-in js-invoke array? object?
;;   undefined? instance? js-mod count deref unsigned-bit-shift-right bit-shift-right-zero-fill bit-not
;;                                → vs.cljs's (cljs-core-name), a bare name no local, def or refer of this ns names
;;                                (count and deref read a CLJS type's ICounted / IDeref methods first; the bit
;;                                operations take JavaScript's 32-bit word, where the core's differ)
;;   goog.math.Long (a value)     (vs.cljs/global "goog.math.Long"): the class its shim registers
;;   (set! v x) of a var          (vs.cljs/set-var! "<ns>/v" x): the var registry every read of v consults
;;   cljs.core/x · core/x         the core's x (an alias of cljs.core; a special form or macro head too)
;;   Math/floor · JSON/parse …    js/Math.floor … (an implicit js/ namespace: a JavaScript global, no alias)
;;   (defmacro …)                 nil: a .cljc's macros are its Clojure side's (the user-macro stop, design §8)
;;   (satisfies? IMeta x)         (vs.cljs/core-satisfies? "IMeta" x); (satisfies? a/P x) (a/P--vs-sat? x)
;;   (deftype T [^:mutable f] Object (m [_] …) ICounted (-count [_] …) P …)   f in a cell (read bare, set! in place),
;;                                the host blocks registered on <ns>.<T> with vs.cljs (macros.vs, CLJS HOST BLOCKS)
;;   (reify IDeref (-deref [_] …) …)   the same for a reify site
;;   extend-type cljs.core/PersistentVector · Keyword · js/RegExp …   the dispatcher's kind keys (cljs-class-key)
(def cljs-dialect (atom false))

(defn cljs-lowering? [ns]
  (and (deref cljs-dialect) (not (string-starts-with? (vs.analyzer-scope/nsc-name ns) "vs."))))

;; (--vs-dialect "cljs"|"clj"): the dialect of the forms after it; the form itself is nil
(defn dialect-directive? [head]
  (and (reader-symbol? head) (nil? (reader-symbol-ns head)) (= (reader-symbol-name head) "--vs-dialect")))
(defn dialect-directive! [form]
  (reset! cljs-dialect (= (form-nth form 1) "cljs"))
  (make-literal-node nil))

(defn cljs-sym [nm] (vs.reader-host/sym nm "vs.cljs"))

;; "a.b.c" -> ["a" "b" "c"] (no host method: a new corpus member may not call the host legs — THE LINK's DROP_HC)
(defn cljs-dots [s]
  (let [n (string-length s)]
    (loop [i 0 from 0 out []]
      (cond (= i n) (conj out (subs s from n))
            (= (subs s i (+ i 1)) ".") (recur (+ i 1) (+ i 1) (conj out (subs s from i)))
            :else (recur (+ i 1) from out)))))

;; the form that reads the first k of segs: (vs.cljs/global "X"), then a get-prop per further segment
(defn cljs-path-form [segs k]
  (loop [i 1 acc (make-list (accumulator-2 (cljs-sym "global") (nth segs 0)))]
    (if (< i k)
      (recur (+ i 1) (make-list (accumulator-3 (cljs-sym "get-prop") acc (nth segs i))))
      acc)))

(defn cljs-strings-vector [segs]
  (loop [i 0 acc (reader-accum-new)]
    (if (< i (count segs)) (recur (+ i 1) (reader-accum-push acc (nth segs i))) (make-vector acc))))

;; js/X.a.b in value position
(defn cljs-js-symbol [nm scope ns opts]
  (if (= nm "undefined")
    (make-literal-node nil)
    (let [segs (cljs-dots nm)]
      (vs-analyze (cljs-path-form segs (count segs)) scope ns opts))))

;; a bare name the CLJS dialect routes to vs.cljs (the caller asked that no local, refer or def of this ns names it)
(defn cljs-core-name [ns nm]
  (if (cljs-lowering? ns)
    (cond (= nm "aget") "vs.cljs/js-aget"
          (= nm "aset") "vs.cljs/js-aset"
          (= nm "alength") "vs.cljs/js-alength"
          (= nm "array") "vs.cljs/js-array"
          (= nm "js-obj") "vs.cljs/js-object"
          (= nm "into-array") "vs.cljs/js-into-array"
          (= nm "to-array") "vs.cljs/js-to-array"
          (= nm "clj->js") "vs.cljs/to-js"
          (= nm "js->clj") "vs.cljs/to-clj"
          (= nm "js-keys") "vs.cljs/own-keys-array"
          (= nm "js-delete") "vs.cljs/delete-prop!"
          (= nm "js-in") "vs.cljs/has-prop?"
          (= nm "js-invoke") "vs.cljs/invoke"
          (= nm "array?") "vs.cljs/js-array?"
          (= nm "object?") "vs.cljs/js-object?"
          (= nm "instance?") "vs.cljs/instance-of?"
          (= nm "undefined?") "nil?"
          (= nm "js-mod") "rem"
          (= nm "count") "vs.cljs/count*"
          (= nm "deref") "vs.cljs/deref*"
          (= nm "unsigned-bit-shift-right") "vs.cljs/ushr"
          (= nm "bit-shift-right-zero-fill") "vs.cljs/ushr"
          (= nm "bit-not") "vs.cljs/bit-not32"
          (= nm "merge-with") "vs.cljs/merge-with*"
          (= nm "record?") "vs.cljs/record?*"
          ;; ClojureScript's sequence functions are lazy whatever they are given (vs/src/vs/cljs/seq.vs)
          (= nm "map") "vs.cljs.seq/map*"
          (= nm "filter") "vs.cljs.seq/filter*"
          (= nm "remove") "vs.cljs.seq/remove*"
          (= nm "keep") "vs.cljs.seq/keep*"
          (= nm "concat") "vs.cljs.seq/concat*"
          (= nm "mapcat") "vs.cljs.seq/mapcat*"
          (= nm "map-indexed") "vs.cljs.seq/map-indexed*"
          (= nm "take-while") "vs.cljs.seq/take-while*"
          (= nm "drop-while") "vs.cljs.seq/drop-while*"
          (and (string-starts-with? nm "-") (not (vs.analyzer-scope/nsc-defs-has? ns nm))) (cljs-proto-method nm)
          (= nm "keyword-identical?") "="
          (= nm "symbol-identical?") "="
          :else nil)
    nil))

;; a list head the CLJS dialect rewrites (js/…, .m, .-p, goog.…): the rewritten form, else nil
(defn cljs-call-form [head form scope ns]
  (let [hns (reader-symbol-ns head)
        hn  (reader-symbol-name head)
        jp  (cond (= hns "js") hn                                   ;; js/X.a.m — or Math/floor, an implicit js/
                  (and hns (cljs-js-ns? ns hns)) (str hns "." hn)
                  (and hns (cljs-goog-global? hns hn)) (substring-from hn 7)   ;; goog/global.f: js/f
                  :else nil)
        n   (form-count form)]
    (cond
      jp
        (if (and (> (string-length jp) 1) (string-ends-with? jp "."))
          (let [segs (cljs-dots (subs jp 0 (- (string-length jp) 1)))]
            (make-list (__vs-jsConcat (accumulator-2 (cljs-sym "construct") (cljs-path-form segs (count segs)))
                                      (form-slice form 1))))
          (let [segs (cljs-dots jp)
                k    (count segs)]
            (if (= k 1)
              (make-list (__vs-jsConcat (accumulator-2 (cljs-sym "call-global") jp) (form-slice form 1)))
              (make-list (__vs-jsConcat (accumulator-3 (cljs-sym "invoke") (cljs-path-form segs (- k 1)) (nth segs (- k 1)))
                                        (form-slice form 1))))))
      (or (not (nil? hns)) (< n 2)) nil
      (and (string-starts-with? hn ".-") (> (string-length hn) 2))
        (make-list (accumulator-3 (cljs-sym "get-prop") (form-nth form 1) (substring-from hn 2)))
      (and (string-starts-with? hn ".") (> (string-length hn) 1) (not (= hn "..")))
        (if (and (= n 2) (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-field/" (substring-from hn 1))))
          (make-list (accumulator-3 (cljs-sym "get-prop") (form-nth form 1) (substring-from hn 1)))
          (make-list (__vs-jsConcat (accumulator-3 (cljs-sym "invoke") (form-nth form 1) (substring-from hn 1))
                                    (form-slice form 2))))
      (and (string-starts-with? hn "goog.") (nil? (scope-local scope hn)))
        (if (string-ends-with? hn ".")
          (make-list (__vs-jsConcat (accumulator-2 (cljs-sym "construct")
                                                   (make-list (accumulator-2 (cljs-sym "global") (subs hn 0 (- (string-length hn) 1)))))
                                    (form-slice form 1)))
          (make-list (__vs-jsConcat (accumulator-2 (cljs-sym "call-global") hn) (form-slice form 1))))
      :else nil)))

;; (exists? js/a.b) -> (vs.cljs/exists-path? ["a" "b"]); (new C a …) -> (vs.cljs/construct C' a …) for a C that is no
;; deftype of this ns (a js/ path, a local, any expression); (defmacro …) -> nil (ClojureScript compiling a .cljc file
;; defines no macro a ClojureScript form can use: its macros are the Clojure side's, which this compile does not run —
;; a USE of one stays unresolved, the user-macro stop of design §8); (satisfies? P x) of a cljs.core protocol ->
;; (vs.cljs/core-satisfies? "P" x), of another namespace's protocol a/P -> (a/P--vs-sat? x) (its defprotocol's predicate)
(defn cljs-special-form [uname form scope ns]
  (cond
    (and (= uname "defmacro") (nil? (scope-local scope "defmacro")))
      (make-list (accumulator-3 (reader-symbol "if") false false))
    ;; ClojureScript has no char type — a character is a one-character string — while a string's elements are chars
    ;; on this runtime (UP1 A1): (= a b) / (not= a b) take a char as the string of its text (vs.cljs/equiv*). Two
    ;; operands only: three or more expand to a chain of two-operand = (macros.vs compare-core), each routed here, and
    ;; so does case's chain; = in value position stays the core's. MEASURED on the CLJS-compat collation's gen-2:
    ;; secretary's (= "/" (first uri)) answered false, so every dispatch! read "//users/42" and matched no route (5 of
    ;; secretary_test's 11 failed)
    (and (or (= uname "=") (= uname "not=")) (= (form-count form) 3) (nil? (scope-local scope uname)))
      (make-list (accumulator-3 (cljs-sym (if (= uname "=") "equiv*" "not-equiv*"))
                                (form-nth form 1) (form-nth form 2)))
    (and (= uname "for") (= (form-count form) 3) (form-vector? (form-nth form 1)) (nil? (scope-local scope "for")))
      (cljs-for-expand (cljs-for-groups (form-nth form 1)) 0 (form-nth form 2))   ;; lazy, as ClojureScript's
    (and (or (= uname "satisfies?") (= uname "implements?")) (= (form-count form) 3) (nil? (scope-local scope uname)))
      (let [p (form-nth form 1)]
        (cond (cljs-host-block? p ns)
                (make-list (accumulator-3 (cljs-sym "core-satisfies?") (cljs-protocol-name p) (form-nth form 2)))
              (and (reader-symbol? p) (not (nil? (reader-symbol-ns p))))
                (make-list (accumulator-2 (vs.reader-host/sym (str (reader-symbol-name p) "--vs-sat?") (reader-symbol-ns p))
                                          (form-nth form 2)))
              :else nil))
    (and (= uname "exists?") (= (form-count form) 2) (reader-symbol? (form-nth form 1))
         (= (reader-symbol-ns (form-nth form 1)) "js") (nil? (scope-local scope "exists?")))
      (make-list (accumulator-2 (cljs-sym "exists-path?") (cljs-strings-vector (cljs-dots (reader-symbol-name (form-nth form 1))))))
    (and (= uname "exists?") (= (form-count form) 2) (reader-symbol? (form-nth form 1))
         (cljs-goog-global? (reader-symbol-ns (form-nth form 1)) (reader-symbol-name (form-nth form 1)))
         (nil? (scope-local scope "exists?")))
      (make-list (accumulator-2 (cljs-sym "exists-path?")
                                (cljs-strings-vector (cljs-dots (substring-from (reader-symbol-name (form-nth form 1)) 7)))))
    (and (= uname "exists?") (= (form-count form) 2) (nil? (scope-local scope "exists?")))
      ;; any other form — a local, a var, a goog.X value, (.-composedPath e): is it there (not nil, ClojureScript's
      ;; typeof x !== "undefined")
      (make-list (accumulator-2 (reader-symbol "some?") (form-nth form 1)))
    (and (= uname "new") (> (form-count form) 1) (nil? (scope-local scope "new")))
      (let [c (form-nth form 1)]
        (cond
          (and (reader-symbol? c) (= (reader-symbol-ns c) "js"))
            (let [segs (cljs-dots (reader-symbol-name c))]
              (make-list (__vs-jsConcat (accumulator-2 (cljs-sym "construct") (cljs-path-form segs (count segs)))
                                        (form-slice form 2))))
          (and (reader-symbol? c) (nil? (reader-symbol-ns c)) (string-starts-with? (reader-symbol-name c) "js/"))
            ;; a symbol NAMED js/Error with no namespace: what macros.vs's case / condp write for their no-match throw
            (let [segs (cljs-dots (substring-from (reader-symbol-name c) 3))]
              (make-list (__vs-jsConcat (accumulator-2 (cljs-sym "construct") (cljs-path-form segs (count segs)))
                                        (form-slice form 2))))
          (and (reader-symbol? c) (nil? (reader-symbol-ns c))
               (vs.analyzer-scope/nsc-defs-has? ns (str (reader-symbol-name c) "--vs-new")))
            nil
          :else (make-list (__vs-jsConcat (accumulator-2 (cljs-sym "construct") c) (form-slice form 2)))))
    :else nil))

;; (set! target v) in the CLJS dialect: a property, a js/ global or path, an aget, a ^:mutable field of the deftype whose
;; method this is (its cell), a var (ClojureScript assigns a namespace's var in place: core.async's dispatcher flips
;; its running? flag so) — the rewritten form, else nil
(defn cljs-set-form [form scope ns]
  (let [t (form-nth form 1)
        v (form-nth form 2)]
    (cond
      (and (reader-symbol? t) (nil? (reader-symbol-ns t)) (cljs-cell-local scope (reader-symbol-name t)))
        (make-list (accumulator-3 (cljs-sym "cell-set!") (reader-symbol (str (reader-symbol-name t) "--vs-cell")) v))
      (and (reader-symbol? t) (not (= (reader-symbol-ns t) "js")) (nil? (scope-local scope (reader-symbol-name t))))
        (make-list (accumulator-3 (cljs-sym "set-var!") (cljs-var-name t ns) v))   ;; a var: the registry's value
      (and (form-list? t) (reader-symbol? (form-nth t 0)) (nil? (reader-symbol-ns (form-nth t 0)))
           (string-starts-with? (reader-symbol-name (form-nth t 0)) ".-"))
        (make-list (accumulator-4 (cljs-sym "set-prop!") (form-nth t 1) (substring-from (reader-symbol-name (form-nth t 0)) 2) v))
      ;; (set! (.. x -a -b) v): the last step's property of the rest of the chain
      (and (form-list? t) (> (form-count t) 2) (reader-symbol? (form-nth t 0)) (nil? (reader-symbol-ns (form-nth t 0)))
           (= (reader-symbol-name (form-nth t 0)) "..")
           (reader-symbol? (form-nth t (- (form-count t) 1)))
           (string-starts-with? (reader-symbol-name (form-nth t (- (form-count t) 1))) "-"))
        (let [k (form-count t)
              inner (if (= k 3)
                      (form-nth t 1)
                      (make-list (loop [i 0 acc (reader-accum-new)]
                                   (if (< i (- k 1)) (recur (+ i 1) (reader-accum-push acc (form-nth t i))) acc))))]
          (make-list (accumulator-4 (cljs-sym "set-prop!") inner
                                    (substring-from (reader-symbol-name (form-nth t (- k 1))) 1) v)))
      (and (form-list? t) (reader-symbol? (form-nth t 0)) (nil? (reader-symbol-ns (form-nth t 0)))
           (= (reader-symbol-name (form-nth t 0)) "aget") (= (form-count t) 3))
        (make-list (accumulator-4 (cljs-sym "js-aset") (form-nth t 1) (form-nth t 2) v))
      (and (reader-symbol? t) (= (reader-symbol-ns t) "js"))
        (let [segs (cljs-dots (reader-symbol-name t))
              k    (count segs)]
          (if (= k 1)
            (make-list (accumulator-3 (cljs-sym "set-global!") (nth segs 0) v))
            (make-list (accumulator-4 (cljs-sym "set-prop!") (cljs-path-form segs (- k 1)) (nth segs (- k 1)) v))))
      :else nil)))

;; extend-type / extend-protocol in the CLJS dialect: a class of cljs.core — cljs.core/PersistentVector, cljs.core.Keyword
;; (the dotted spelling), or a bare PersistentVector / LazySeq / Keyword when no deftype of this ns is named so — keys
;; its impl under the kind macros.vs's protocol dispatcher computes for that class's values (-leg-kind-form); js/RegExp
;; under "regexp", a regex value's kind (a RegExp box keys by its :vs-type "js.RegExp" and reaches "default").
;; nil for any other spec, and always nil outside the CLJS dialect (a .vs program's type keys are unchanged).
(defn cljs-class-kind [nm]
  (cond
    (or (= nm "PersistentVector") (= nm "Subvec") (= nm "MapEntry") (= nm "BlackNode") (= nm "RedNode")) "vector"
    (or (= nm "PersistentArrayMap") (= nm "PersistentHashMap") (= nm "PersistentTreeMap") (= nm "ObjMap")) "map"
    (or (= nm "PersistentHashSet") (= nm "PersistentTreeSet")) "set"
    (or (= nm "List") (= nm "EmptyList")) "list"
    (or (= nm "LazySeq") (= nm "Cons") (= nm "IndexedSeq") (= nm "RSeq") (= nm "NodeSeq") (= nm "ArrayNodeSeq")
        (= nm "ChunkedCons") (= nm "ChunkedSeq") (= nm "PersistentArrayMapSeq") (= nm "KeySeq") (= nm "ValSeq")
        (= nm "Range") (= nm "IntegerRange") (= nm "Repeat") (= nm "Cycle") (= nm "Iterate")) "seq"
    (= nm "Keyword") "keyword"
    (= nm "Symbol") "symbol"
    (= nm "Var") "var"
    (= nm "UUID") "uuid"
    :else nil))

(defn cljs-class-key [ts-ns ts-name ns]
  (if (cljs-lowering? ns)
    (cond
      (= ts-ns "js") (if (= ts-name "RegExp") "regexp" nil)
      (= ts-ns "cljs.core") (cljs-class-kind ts-name)
      ts-ns nil
      (string-starts-with? ts-name "cljs.core.") (cljs-class-kind (substring-from ts-name 10))
      (vs.analyzer-scope/nsc-defs-has? ns (str ts-name "--vs-new")) nil
      :else (cljs-class-kind ts-name))
    nil))

;; ── cljs.core, and the implicit js/ namespaces ──
;; cljs.core (or clojure.core) named directly or through an alias — `(:require [cljs.core :as core])`, then core/map
(defn cljs-core-alias? [ns sNs]
  (let [r (vs.analyzer-scope/nsc-resolve-alias ns sNs)
        t (if r r sNs)]
    (or (= t "cljs.core") (= t "clojure.core"))))

;; cljs.core/x of a name the core serves (or the CLJS lowering routes to vs.cljs): the core's x — never a def of this
;; ns of the same name (test.check's rose-tree defines its own seq and filter and calls core/seq)
(defn cljs-core-ns-sym? [ns sNs nm]
  (and (cljs-core-alias? ns sNs) (or (not (nil? (cljs-core-name ns nm))) (core-var? nm))))
(defn cljs-core-var-node [ns nm]
  (let [cv (cljs-core-name ns nm)
        v  (if cv cv nm)]
    (make-var-node (__vs-internId v) v)))

;; (cljs.core/let …) · (core/when …): a special form or a built-in macro named through cljs.core — the form with its
;; bare head
(defn cljs-core-head? [head ns]
  (and (reader-symbol? head) (not (nil? (reader-symbol-ns head)))
       (cljs-core-alias? ns (reader-symbol-ns head))
       (let [nm (reader-symbol-name head)]
         (or (special-form-name? nm) (not (nil? (lookup-macro nm)))))))
(defn cljs-bare-head [form]
  (make-list (__vs-jsConcat (reader-accum-push (reader-accum-new) (reader-symbol (reader-symbol-name (form-nth form 0))))
                            (form-slice form 1))))

;; goog/global.X (cljs-ajax's goog/global.XMLHttpRequest): goog.global is the global object, so its property X is js/X
(defn cljs-goog-global? [sNs nm]
  (and (= sNs "goog") (string-starts-with? nm "global.") (> (string-length nm) 7)))

;; Math/floor, JSON/stringify …: a namespace that is no alias, spelled as a JavaScript global the js/ shims register —
;; ClojureScript emits an unknown namespace as the global it names
(defn cljs-js-ns? [ns sNs]
  (and (nil? (vs.analyzer-scope/nsc-resolve-alias ns sNs))
       (or (= sNs "Math") (= sNs "JSON") (= sNs "Date") (= sNs "Number") (= sNs "Object") (= sNs "String")
           (= sNs "Array") (= sNs "Promise") (= sNs "Symbol") (= sNs "Error") (= sNs "RegExp") (= sNs "Boolean")
           (= sNs "console"))))

;; ── ^:mutable fields: a CLJS deftype's method body binds such a field's CELL as <f>--vs-cell (macros.vs
;; -leg-field-arity*); a bare f no local shadows reads it, (set! f v) writes it (cljs-set-form)
(defn cljs-cell-local [scope nm]
  (if (nil? (scope-local scope nm)) (scope-local scope (str nm "--vs-cell")) nil))
(defn cljs-cell-read [nm]
  (make-list (accumulator-2 (cljs-sym "cell-get") (reader-symbol (str nm "--vs-cell")))))

;; ── native ^:mutable fields (G3): vs-deftype notes them as --vs-nativemut/<f> in the ns; a method body binds the
;; CELL as <f>--vs-cell (macros.vs -leg-field-arity*, the cell a vs.core/volatile!); a bare f no local shadows
;; derefs it, (set! f v) vreset!s it — the write persists on the instance's cell
(defn native-cell-local [ns scope nm]
  (if (and (nil? (scope-local scope nm))
           (scope-local scope (str nm "--vs-cell"))
           (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-nativemut/" nm)))
    (scope-local scope (str nm "--vs-cell"))
    nil))
(defn native-cell-read [nm]
  (make-list (accumulator-2 (vs.reader-host/sym "prog-h-cell-get" "vs.core") (reader-symbol (str nm "--vs-cell")))))
(defn native-cell-set-form [form scope ns]
  (let [t (form-nth form 1)
        v (form-nth form 2)]
    (if (and (reader-symbol? t) (nil? (reader-symbol-ns t)) (native-cell-local ns scope (reader-symbol-name t)))
      ;; prog-h-cell-put! answers the new value: (set! f v) answers v, as the CLJS cell-set! does
      (make-list (accumulator-3 (vs.reader-host/sym "prog-h-cell-put!" "vs.core")
                               (reader-symbol (str (reader-symbol-name t) "--vs-cell")) v))
      nil)))

;; ── HOST BLOCKS: a deftype's or reify's Object block, or a cljs.core protocol's (macros.vs, CLJS HOST BLOCKS) ──
(defn cljs-core-protocol? [nm]
  (or (= nm "IFn") (= nm "ICloneable") (= nm "ICounted") (= nm "IEmptyableCollection") (= nm "ICollection")
      (= nm "IIndexed") (= nm "ASeq") (= nm "ISeq") (= nm "INext") (= nm "ILookup") (= nm "IAssociative") (= nm "IFind")
      (= nm "IMap") (= nm "IMapEntry") (= nm "ISet") (= nm "IStack") (= nm "IVector") (= nm "IDeref")
      (= nm "IDerefWithTimeout") (= nm "IMeta") (= nm "IWithMeta") (= nm "IReduce") (= nm "IKVReduce") (= nm "IEquiv")
      (= nm "IHash") (= nm "ISeqable") (= nm "ISequential") (= nm "IList") (= nm "IRecord") (= nm "IReversible")
      (= nm "ISorted") (= nm "IWriter") (= nm "IPrintWithWriter") (= nm "IPending") (= nm "IWatchable")
      (= nm "IEditableCollection") (= nm "ITransientCollection") (= nm "ITransientAssociative") (= nm "ITransientMap")
      (= nm "ITransientVector") (= nm "ITransientSet") (= nm "IComparable") (= nm "IChunk") (= nm "IChunkedSeq")
      (= nm "IChunkedNext") (= nm "INamed") (= nm "IAtom") (= nm "IReset") (= nm "ISwap") (= nm "IVolatile")
      (= nm "IIterable") (= nm "IDrop") (= nm "IUUID") (= nm "Fn")))

;; a type block's symbol that is a host block: Object, or a cljs.core protocol — cljs.core/ICounted (or through an
;; alias of cljs.core), cljs.core.ICounted, or a bare ICounted that no def or refer of this ns names
(defn cljs-host-block? [s ns]
  (if (reader-symbol? s)
    (let [sn (reader-symbol-ns s)
          nm (reader-symbol-name s)]
      (cond
        (not (nil? sn)) (cljs-core-alias? ns sn)
        (= nm "Object") true
        (string-starts-with? nm "cljs.core.") true
        (cljs-core-protocol? nm) (and (nil? (vs.analyzer-scope/nsc-resolve ns nm))
                                      (not (vs.analyzer-scope/nsc-defs-has? ns nm)))
        :else false))
    false))
(defn cljs-protocol-name [s]
  (let [nm (reader-symbol-name s)]
    (if (string-starts-with? nm "cljs.core.") (substring-from nm 10) nm)))

;; one part of a type form's blocks, from index `start` (leading option pairs dropped): what 0 the program protocol
;; blocks as written (their symbols and method specs), 2 the host blocks' method specs, 3 whether a host block is
;; there, 4 every method spec
(defn cljs-type-part [form start ns what]
  (let [n  (form-count form)
        i0 (loop [i start] (if (and (< (+ i 1) n) (reader-keyword? (form-nth form i))) (recur (+ i 2)) i))]
    (loop [i i0 host false acc (reader-accum-new) any false]
      (if (>= i n)
        (if (= what 3) any (make-vector acc))
        (let [x (form-nth form i)]
          (cond
            (reader-symbol? x)
              (let [h (cljs-host-block? x ns)]
                (recur (+ i 1) h (if (and (= what 0) (not h)) (reader-accum-push acc x) acc) (or any h)))
            (form-list? x)
              (recur (+ i 1) host
                     (cond (= what 0) (if host acc (reader-accum-push acc x))
                           (= what 2) (if host (reader-accum-push acc x) acc)
                           (= what 4) (reader-accum-push acc x)
                           :else acc)
                     any)
            :else (recur (+ i 1) host acc any)))))))

;; does `form` (a method body, any depth through lists and vectors) hold (set! <nm> …) of the bare symbol nm
(defn cljs-sets? [form nm]
  (cond
    (form-list? form)
      (let [n (form-count form)
            h (if (> n 0) (form-nth form 0) nil)]
        (if (and (= n 3) (reader-symbol? h) (nil? (reader-symbol-ns h)) (= (reader-symbol-name h) "set!")
                 (reader-symbol? (form-nth form 1)) (nil? (reader-symbol-ns (form-nth form 1)))
                 (= (reader-symbol-name (form-nth form 1)) nm))
          true
          (loop [i 0] (if (< i n) (if (cljs-sets? (form-nth form i) nm) true (recur (+ i 1))) false))))
    (form-vector? form)
      (let [n (form-count form)]
        (loop [i 0] (if (< i n) (if (cljs-sets? (form-nth form i) nm) true (recur (+ i 1))) false)))
    :else false))

;; the names of a deftype's fields its methods set! — the fields ClojureScript requires be ^:mutable — as a vector of
;; strings. The set! is the evidence, not the ^:mutable mark: a symbol's metadata is not readable here (MEASURED:
;; meta-get over reader-symbol-meta of a field tripped vs.analyzer-scope/-meta-index), and a field no method sets
;; needs no cell.
(defn cljs-mutable-fields [form]
  (let [fields (form-nth form 2)
        n (form-count fields)
        m (form-count form)]
    (loop [i 0 acc (reader-accum-new)]
      (if (< i n)
        (let [f (form-nth fields i)
              set? (and (reader-symbol? f)
                        (loop [k 3] (if (< k m) (if (cljs-sets? (form-nth form k) (reader-symbol-name f)) true (recur (+ k 1)))
                                        false)))]
          (recur (+ i 1) (if set? (reader-accum-push acc (reader-symbol-name f)) acc)))
        (make-vector acc)))))

;; (deftype T [f …] …) the CLJS dialect takes: a field a method sets, or a host block
(defn cljs-type-form? [form ns]
  (or (> (form-count (cljs-mutable-fields form)) 0) (cljs-type-part form 3 ns 3)))

;; (deftype T [f …] …) → macros.vs expand-cljs-deftype-leg: the deftype of its program protocol blocks (the ^:mutable
;; fields in cells) and its host blocks registered on <ns>.<T> with vs.cljs
(defn cljs-deftype-form [form type-name ns]
  (let [nsn   (vs.analyzer-scope/nsc-name ns)
        pform (make-list (__vs-jsConcat (accumulator-3 (form-nth form 0) (form-nth form 1) (form-nth form 2))
                                        (form-slice (cljs-type-part form 3 ns 0) 0)))]
    (vs.macros/expand-cljs-deftype-leg (str nsn "/" type-name) type-name (str nsn "." type-name)
                                       pform (cljs-type-part form 3 ns 2) (cljs-mutable-fields form))))

;; (reify …) with a host block → macros.vs expand-cljs-reify-leg, the site's key "<ns>/reify__<k>", class "<ns>.reify__<k>"
(defn cljs-reify-form [form ns]
  (let [k   (java-reify-site! ns)
        nsn (vs.analyzer-scope/nsc-name ns)]
    (vs.macros/expand-cljs-reify-leg (str nsn "/reify__" k) (str nsn ".reify__" k)
                                     (cljs-type-part form 1 ns 0) (cljs-type-part form 1 ns 4) (cljs-type-part form 1 ns 2))))

;; a var symbol's qualified name, for vs.cljs/set-var! (the var registry every var read consults — MEASURED: after
;; (vs.core/rt-var-set! "ns/y" 5), y and a fn reading y both answer 5): a/v through its alias, a referred name, else this
;; namespace's own
(defn cljs-var-name [t ns]
  (let [sn (reader-symbol-ns t)
        nm (reader-symbol-name t)]
    (if (nil? sn)
      (let [r (vs.analyzer-scope/nsc-resolve ns nm)]
        (if r r (str (vs.analyzer-scope/nsc-name ns) "/" nm)))
      (let [r (vs.analyzer-scope/nsc-resolve-alias ns sn)]
        (str (if r r sn) "/" nm)))))

;; a cljs.core protocol method called by name — (-lookup s k), (-count x) … (test.check reads a transient set with
;; -lookup): the core fn that serves it, through vs.cljs where a CLJS type's own method must win (count, deref, nth,
;; get); nil for any other name (a namespace's own -name, defined or not yet, stays its own: the caller asks first)
(defn cljs-proto-method [nm]
  (cond (= nm "-lookup") "vs.cljs/lookup*"      (= nm "-count") "vs.cljs/count*"
        (= nm "-deref") "vs.cljs/deref*"        (= nm "-nth") "vs.cljs/nth*"
        (= nm "-conj") "conj"                   (= nm "-seq") "seq"
        (= nm "-first") "first"                 (= nm "-rest") "rest"
        (= nm "-next") "next"                   (= nm "-equiv") "="
        (= nm "-hash") "hash"                   (= nm "-assoc") "assoc"
        (= nm "-dissoc") "dissoc"               (= nm "-contains-key?") "contains?"
        (= nm "-name") "name"                   (= nm "-namespace") "namespace"
        (= nm "-meta") "meta"                   (= nm "-with-meta") "with-meta"
        (= nm "-empty") "empty"                 (= nm "-peek") "peek"
        (= nm "-pop") "pop"                     (= nm "-persistent!") "persistent!"
        (= nm "-conj!") "conj!"                 (= nm "-assoc!") "assoc!"
        (= nm "-disjoin") "disj"                (= nm "-disjoin!") "disj!"
        (= nm "-reset!") "reset!"               (= nm "-realized?") "realized?"
        :else nil))

;; clojure.string/x in the CLJS dialect is ClojureScript's clojure.string: vs.cljs.string (src/vs/cljs/string.vs) —
;; its split reads the string through str as ClojureScript's does (secretary splits a number: MEASURED before, `throw
;; 42`), and it has capitalize reverse triml trimr trim-newline re-quote-replacement, which the core has no rows for;
;; its other names are the core's. A name another way (nil, any other namespace) is unchanged.
;; ── a name the runtime reserves, defined by a ClojureScript namespace: spelled <name>--cljs. MEASURED: cljs-ajax's
;; ajax.util defines throw-error — the runtime's own name for throw (reserved-runtime-name) — and the def was refused
;; ("reserved name: throw-error is a runtime internal"), while a ClojureScript namespace may define any name. The def
;; (vs-def) and every resolution of the var — a bare name of its namespace, alias/name, a :refer — take the one
;; spelling, so the runtime's word and the library's var never meet at the link.
(defn cljs-reserved-in? [nsn nm]
  (and (not (nil? nsn)) (not (string-starts-with? nsn "vs.")) (not (special-form-name? nm))
       (not (nil? (reserved-name-message nsn nm)))))
(defn cljs-spelled [ns nm]
  (if (and (cljs-lowering? ns) (cljs-reserved-in? (vs.analyzer-scope/nsc-name ns) nm)) (str nm "--cljs") nm))
;; the index of the slash of "ns/name" (the first one past the first character), -1 when there is none
(defn cljs-slash-at [full]
  (let [n (string-length full)]
    (loop [i 1]
      (cond (>= i n) -1
            (= (subs full i (+ i 1)) "/") i
            :else (recur (+ i 1))))))
(defn cljs-reserved-route [ns full]
  (if (and (not (nil? full)) (cljs-lowering? ns))
    (let [i (cljs-slash-at full)]
      (if (and (> i 0) (cljs-reserved-in? (subs full 0 i) (substring-from full (+ i 1))))
        (str full "--cljs")
        full))
    full))

(defn cljs-string-route [ns full]
  (if (and (not (nil? full)) (cljs-lowering? ns) (string-starts-with? full "clojure.string/"))
    (let [nm (substring-from full 15)]
      ;; a vs. namespace's names are read by their tails at the link, so vs.cljs.string defines no core name:
      ;; ClojureScript's reverse is its reverse-string (MEASURED: a def named reverse there made every (reverse coll)
      ;; of the program the string function), and replace, the core's own, is not routed
      (cond (= nm "reverse") "vs.cljs.string/reverse-string"
            (= nm "replace") full
            :else (str "vs.cljs.string/" nm)))
    full))

;; ── letfn in the CLJS dialect: let-bound fns. A closure that names a letfn binding made an invalid module (MEASURED,
;; main's builder too: `(letfn [(g [a] (str a))] (mapv (fn [x] (g x)) xs))` — wasmtime: "unknown local 6"; reitit's
;; exception formatter is that shape), while a let-bound fn a closure names is fine. One binding:
;;   (letfn [(f [a] …)] body …) → (let [f (fn f [a] …)] body …)
;; several (mutual recursion: each body names the others): a cell per binding, a let-bound fn that calls through it
;; (what the bodies and the body name), then each cell filled with its fn:
;;   (let [f--vs-lf (volatile! false) … f (fn [& args--vs-lf] (apply (deref f--vs-lf) args--vs-lf)) …
;;         _ (vreset! f--vs-lf (fn f [a] …)) …] body …)
(defn cljs-letfn-fn [spec]
  (make-list (__vs-jsConcat (accumulator-2 (reader-symbol "fn") (form-nth spec 0)) (form-slice spec 1))))
(defn cljs-letfn-cell [spec] (reader-symbol (str (reader-symbol-name (form-nth spec 0)) "--vs-lf")))
(defn cljs-letfn-bindings [specs]
  (let [k (form-count specs)
        args (reader-symbol "args--vs-lf")
        a1 (loop [i 0 acc (reader-accum-new)]
             (if (< i k)
               (recur (+ i 1) (reader-accum-push (reader-accum-push acc (cljs-letfn-cell (form-nth specs i)))
                                                 (make-list (accumulator-2 (reader-symbol "volatile!") false))))
               acc))
        a2 (loop [i 0 acc a1]
             (if (< i k)
               (let [spec (form-nth specs i)]
                 (recur (+ i 1)
                        (reader-accum-push
                          (reader-accum-push acc (form-nth spec 0))
                          (make-list (accumulator-3 (reader-symbol "fn")
                                                    (make-vector (accumulator-2 (reader-symbol "&") args))
                                                    (make-list (accumulator-3 (reader-symbol "apply")
                                                                              (make-list (accumulator-2 (reader-symbol "deref")
                                                                                                        (cljs-letfn-cell spec)))
                                                                              args)))))))
               acc))]
    (loop [i 0 acc a2]
      (if (< i k)
        (let [spec (form-nth specs i)]
          (recur (+ i 1)
                 (reader-accum-push (reader-accum-push acc (reader-symbol "_"))
                                    (make-list (accumulator-3 (reader-symbol "vreset!") (cljs-letfn-cell spec)
                                                              (cljs-letfn-fn spec))))))
        acc))))
(defn cljs-letfn-form [form]
  (let [specs (form-nth form 1)
        bvec (if (= (form-count specs) 1)
               (make-vector (accumulator-2 (form-nth (form-nth specs 0) 0) (cljs-letfn-fn (form-nth specs 0))))
               (make-vector (cljs-letfn-bindings specs)))]
    (make-list (__vs-jsConcat (accumulator-2 (reader-symbol "let*") bvec) (form-slice form 2)))))

;; ── a def inside a let, in the CLJS dialect (test.check: (core/let [log2 (Math/log 2)] (defn ^:private
;; random-pseudofactoring …)) — the emitter places no def inside a let: MEASURED, vs.jit-wasm/emit-gap). Each def is
;; declared first and set where it stood, so its value closes over the let's locals and the var is the one name:
;;   (let [x e …] (defn f …) …) → (do (def f nil) … (let [x e …] (vs.cljs/set-var! "<ns>/f" (fn f …)) …))
;; def defn defn- defonce, bare or through a cljs.core alias; a defn's docstring and attribute map are dropped.
(defn cljs-def-kind [ns x]
  (if (and (form-list? x) (> (form-count x) 1) (reader-symbol? (form-nth x 0)) (reader-symbol? (form-nth x 1))
           (or (nil? (reader-symbol-ns (form-nth x 0))) (cljs-core-alias? ns (reader-symbol-ns (form-nth x 0)))))
    (let [h (reader-symbol-name (form-nth x 0))]
      (if (or (= h "def") (= h "defn") (= h "defn-") (= h "defonce")) h nil))
    nil))
(defn cljs-let-defs? [form ns]
  (and (> (form-count form) 2)
       (loop [i 2]
         (if (< i (form-count form))
           (if (nil? (cljs-def-kind ns (form-nth form i))) (recur (+ i 1)) true)
           false))))
(defn cljs-def-value [kind d]
  (let [n (form-count d)]
    (if (or (= kind "def") (= kind "defonce"))
      (cond (= n 2) nil
            (and (= n 4) (string-form? (form-nth d 2))) (form-nth d 3)
            :else (form-nth d 2))
      (let [i (if (and (> n 3) (string-form? (form-nth d 2))) 3 2)
            i (if (and (> n (+ i 1)) (form-map? (form-nth d i))) (+ i 1) i)]
        (make-list (__vs-jsConcat (accumulator-2 (reader-symbol "fn") (form-nth d 1)) (form-slice d i)))))))
(defn cljs-let-defs-form [form ns]
  (let [n (form-count form)
        decls (loop [i 2 acc (reader-accum-push (reader-accum-new) (reader-symbol "do"))]
                (if (< i n)
                  (let [x (form-nth form i)]
                    (recur (+ i 1)
                           (if (nil? (cljs-def-kind ns x))
                             acc
                             (reader-accum-push acc (make-list (accumulator-3 (reader-symbol "def") (form-nth x 1) nil))))))
                  acc))
        body (loop [i 2 acc (reader-accum-push (reader-accum-push (reader-accum-new) (vs.reader-host/sym "let" "cljs.core")) (form-nth form 1))]
               (if (< i n)
                 (let [x (form-nth form i)
                       kind (cljs-def-kind ns x)]
                   (recur (+ i 1)
                          (reader-accum-push acc
                            (if (nil? kind)
                              x
                              (make-list (accumulator-3 (cljs-sym "set-var!")
                                                        (str (vs.analyzer-scope/nsc-name ns) "/" (reader-symbol-name (form-nth x 1)))
                                                        (cljs-def-value kind x)))))))
                 acc))]
    (make-list (reader-accum-push decls (make-list body)))))

;; ── a multi-arity fn with a variadic arity, in the CLJS dialect: one variadic arity that picks the arity by count.
;; MEASURED on main's builder, the VS dialect too: (defn m ([a] [:one a]) ([a b] [:two a b]) ([a b & more] [:var a b
;; more])) answered (m 1 2) [:var 1 2 nil] — a call of the fixed count is packed into the variadic arity (the linker's
;; per-name variadic mark, program_runtime.vs $va_mark / $va_call, does not see the fixed arities) — and the fn as a
;; VALUE knew its variadic arity only: (apply m [1]) threw "Wrong number of args (1)". meta-merge is that shape, a
;; value in its own body ((merge-with meta-merge l r)), so reitit's route-data merge recursed until the stack ran out.
;; One variadic arity is linked right both ways (MEASURED: direct, apply, reduce, merge-with), so:
;;   (fn f? ([a] A) ([a b] B) ([a b & more] V))
;;   → (fn f? [& args--vs-ar]
;;       (let [n--vs-ar (cljs.core/count args--vs-ar)]
;;         (if (cljs.core/= n--vs-ar 1) (loop [a (cljs.core/nth args--vs-ar 0)] A)
;;           (if (cljs.core/= n--vs-ar 2) (loop [a … b …] B)
;;             (if (cljs.core/>= n--vs-ar 2) (loop [a … b … more (cljs.core/seq (cljs.core/drop 2 args--vs-ar))] V)
;;               (throw (cljs.core/ex-info "Wrong number of args (n) passed to f" (cljs.core/hash-map))))))))
;; Each arity is a loop of its params, so a recur in it re-enters that arity (MEASURED); the loop does not destructure
;; (MEASURED: "unported form loop"), so a destructured param is a loop temp a let inside destructures, and a map rest
;; param reads (apply hash-map rest) as a fn's does (rest-map-source). The core names are spelled cljs.core/…, which the
;; dialect reads as the core whatever the namespace defines (MEASURED).
(defn cljs-core-sym [nm] (vs.reader-host/sym nm "cljs.core"))
(defn cljs-required-count
  "the count of the params before a vector's &"
  [pv]
  (loop [i 0]
    (if (< i (form-count pv))
      (if (and (reader-symbol? (form-nth pv i)) (= (reader-symbol-name (form-nth pv i)) "&")) i (recur (+ i 1)))
      i)))
(defn cljs-arity-loop
  "one arity as a loop of its params over the args: a param bound to its arg, a destructured one to a temp the let
   inside destructures, the rest one to (seq (drop k args)) — through (apply hash-map …) when it is a map"
  [pv body args]
  (let [binds (reader-accum-new)
        pairs (reader-accum-new)]
    (loop [i 0 k 0]
      (if (< i (form-count pv))
        (let [p (form-nth pv i)]
          (if (and (reader-symbol? p) (= (reader-symbol-name p) "&"))
            (let [rp (form-nth pv (+ i 1))
                  restv (make-list (accumulator-2 (cljs-core-sym "seq")
                                                  (make-list (accumulator-3 (cljs-core-sym "drop") k args))))]
              (if (reader-symbol? rp)
                (do (reader-accum-push binds rp) (reader-accum-push binds restv))
                (let [tmp (reader-symbol "rest--vs-ar")]
                  (reader-accum-push binds tmp)
                  (reader-accum-push binds restv)
                  (reader-accum-push pairs rp)
                  (reader-accum-push pairs (if (form-map? rp)
                                             (make-list (accumulator-3 (cljs-core-sym "apply") (cljs-core-sym "hash-map") tmp))
                                             tmp))))
              (recur (form-count pv) k))
            (let [argv (make-list (accumulator-3 (cljs-core-sym "nth") args k))]
              (if (reader-symbol? p)
                (do (reader-accum-push binds p) (reader-accum-push binds argv))
                (let [tmp (reader-symbol (str "p--vs-ar" i))]
                  (reader-accum-push binds tmp)
                  (reader-accum-push binds argv)
                  (reader-accum-push pairs p)
                  (reader-accum-push pairs tmp)))
              (recur (+ i 1) (+ k 1)))))
        nil))
    (if (= (accumulator-count binds) 0)
      (make-list (__vs-jsConcat (accumulator-1 (reader-symbol "do")) body))      ;; no params: the body
      (make-list (__vs-jsConcat (accumulator-2 (reader-symbol "loop") (make-vector binds))
                                (if (= (accumulator-count pairs) 0)
                                  body
                                  (accumulator-1 (make-list (__vs-jsConcat (accumulator-2 (vs.reader-host/sym "let" "cljs.core")
                                                                                          (make-vector pairs))
                                                                           body)))))))))
(defn cljs-multi-variadic?
  "a fn of two arities or more, one of them variadic"
  [form]
  (if (< (form-count form) 3)
    false
    (let [idx (if (reader-symbol? (form-nth form 1)) 2 1)]
      (and (> (form-count form) (+ idx 1))
           (form-list? (form-nth form idx))
           (vs-fn-arities-valid? form idx)
           (loop [i idx]
             (if (< i (form-count form))
               (if (cljs-params-variadic? (form-nth (form-nth form i) 0)) true (recur (+ i 1)))
               false))))))
(defn cljs-multi-variadic-form [form]
  (let [named (reader-symbol? (form-nth form 1))
        idx (if named 2 1)
        args (reader-symbol "args--vs-ar")
        n (reader-symbol "n--vs-ar")
        err (make-list (accumulator-2 (reader-symbol "throw")
                                      (make-list (accumulator-3 (cljs-core-sym "ex-info")
                                                                (make-list (accumulator-4 (cljs-core-sym "str")
                                                                                          "Wrong number of args (" n
                                                                                          (str ") passed to "
                                                                                               (if named (reader-symbol-name (form-nth form 1)) "fn"))))
                                                                (make-list (accumulator-1 (cljs-core-sym "hash-map")))))))
        ;; the variadic arity innermost, the fixed ones around it in their order
        inner (loop [i idx out err]
                (if (< i (form-count form))
                  (let [a (form-nth form i)
                        pv (form-nth a 0)]
                    (if (cljs-params-variadic? pv)
                      (recur (+ i 1)
                             (make-list (accumulator-4 (reader-symbol "if")
                                                       (make-list (accumulator-3 (cljs-core-sym ">=") n (cljs-required-count pv)))
                                                       (cljs-arity-loop pv (form-slice a 1) args)
                                                       out)))
                      (recur (+ i 1) out)))
                  out))
        dispatch (loop [i (- (form-count form) 1) out inner]
                   (if (>= i idx)
                     (let [a (form-nth form i)
                           pv (form-nth a 0)]
                       (if (cljs-params-variadic? pv)
                         (recur (- i 1) out)
                         (recur (- i 1)
                                (make-list (accumulator-4 (reader-symbol "if")
                                                          (make-list (accumulator-3 (cljs-core-sym "=") n (form-count pv)))
                                                          (cljs-arity-loop pv (form-slice a 1) args)
                                                          out)))))
                     out))
        body (make-list (accumulator-3 (reader-symbol "let*")
                                       (make-vector (accumulator-2 n (make-list (accumulator-2 (cljs-core-sym "count") args))))
                                       dispatch))
        params (make-vector (accumulator-2 (reader-symbol "&") args))]
    (make-list (if named
                 (accumulator-4 (reader-symbol "fn") (form-nth form 1) params body)
                 (accumulator-3 (reader-symbol "fn") params body)))))

;; ── for in the CLJS dialect: lazy, as ClojureScript's. The core's for accumulates every item (macros.vs expand-for), so
;; a for over an infinite or a deep lazy structure never ends (test.check's permutations is a for over a rose's
;; children). Each binding group is a mapcat over its collection, its body the next group, the last one's [body]:
;;   (for [b1 c1 m1… b2 c2 m2…] body) → (vs.cljs.seq/mapcat* (fn [b1] (M1 (vs.cljs.seq/mapcat* (fn [b2] (M2 [body]))
;;                                        c2'))) c1')
;; Mi the group's modifiers around the inner form, in order: :let as (let …), :when as (if t … ()); ci' the collection
;; under each :while as (vs.cljs.seq/take-while* (fn [bi] <the :let and :when before it> t) ci).
(defn cljs-seq-sym [nm] (vs.reader-host/sym nm "vs.cljs.seq"))
;; the binding vector as groups [binding coll mods], mods the group's [kw-name expr] pairs in order
(defn cljs-for-groups [bv]
  (let [groups (reader-accum-new)]
    (loop [i 0 cur nil]
      (if (< (+ i 1) (form-count bv))
        (let [x (form-nth bv i)]
          (if (reader-keyword? x)
            (do (if (nil? cur) nil (reader-accum-push (js-nth cur 2) (accumulator-2 (name x) (form-nth bv (+ i 1)))))
                (recur (+ i 2) cur))
            (let [g (accumulator-3 x (form-nth bv (+ i 1)) (reader-accum-new))]
              (reader-accum-push groups g)
              (recur (+ i 2) g))))
        groups))))
;; inner under the group's modifiers from j on (a :while is the collection's: cljs-for-coll)
(defn cljs-for-wrap [mods j inner]
  (if (>= j (js-length mods))
    inner
    (let [m (js-nth mods j)
          k (js-nth m 0)
          more (cljs-for-wrap mods (+ j 1) inner)]
      (cond (= k "let") (make-list (accumulator-3 (vs.reader-host/sym "let" "cljs.core") (js-nth m 1) more))
            (= k "when") (make-list (accumulator-4 (reader-symbol "if") (js-nth m 1) more (make-list (reader-accum-new))))
            :else more))))
;; the :while at j as take-while's predicate: (fn [b] <the :let and :when before it> test), a :when that fails true
(defn cljs-for-pred [b mods j]
  (loop [k (- j 1) body (js-nth (js-nth mods j) 1)]
    (if (< k 0)
      (make-list (accumulator-3 (reader-symbol "fn") (make-vector (accumulator-1 b)) body))
      (let [m (js-nth mods k)
            kk (js-nth m 0)]
        (recur (- k 1)
               (cond (= kk "let") (make-list (accumulator-3 (vs.reader-host/sym "let" "cljs.core") (js-nth m 1) body))
                     (= kk "when") (make-list (accumulator-4 (reader-symbol "if") (js-nth m 1) body true))
                     :else body))))))
(defn cljs-for-coll [b mods c]
  (loop [j 0 c c]
    (if (< j (js-length mods))
      (recur (+ j 1)
             (if (= (js-nth (js-nth mods j) 0) "while")
               (make-list (accumulator-3 (cljs-seq-sym "take-while*") (cljs-for-pred b mods j) c))
               c))
      c)))
(defn cljs-for-expand [groups gi body]
  (if (>= gi (js-length groups))
    (make-vector (accumulator-1 body))
    (let [g (js-nth groups gi)
          b (js-nth g 0)
          mods (js-nth g 2)]
      (make-list (accumulator-3 (cljs-seq-sym "mapcat*")
                                (make-list (accumulator-3 (reader-symbol "fn") (make-vector (accumulator-1 b))
                                                          (cljs-for-wrap mods 0 (cljs-for-expand groups (+ gi 1) body))))
                                (cljs-for-coll b mods (js-nth g 1)))))))

;; ── a fn of exactly eight params, in the CLJS dialect: six and a rest. MEASURED (main's builder too): a top-level
;; (defn f [p0 … p7] (let [cls (if t "a" "b")] [:div {:class cls}])) answered {:class 26} — the string's length (on
;; main the whole value a raw pointer) — while nine params, eight with a closure, and six and a rest are right: THE
;; LINK re-frames those as six and a rest (program_runtime.vs $wide_def) and keeps a closure-less eight's own frame,
;; whose typing is wrong. Veil's editor-line is that shape. So, outside any fn, with no recur in the body:
;;   (fn f? [p0 … p7] body…) → (fn f? [p0 … p5 & r--vs-w] (let [p6 (cljs.core/nth r--vs-w 0) p7 (cljs.core/nth r--vs-w 1)]
;;                              body…))
(defn cljs-has-recur? [x]
  ;; a recur that re-enters this fn: one inside a nested loop or fn re-enters that (MEASURED: Veil's editor-line has a
  ;; loop of its own, and counting its recur left the eight params as they were)
  (cond (reader-symbol? x) (and (nil? (reader-symbol-ns x)) (= (reader-symbol-name x) "recur"))
        (and (form-list? x) (> (form-count x) 0) (reader-symbol? (form-nth x 0))
             (or (= (reader-symbol-name (form-nth x 0)) "loop") (= (reader-symbol-name (form-nth x 0)) "fn")
                 (= (reader-symbol-name (form-nth x 0)) "fn*")))
          false
        (or (form-list? x) (form-vector? x))
          (loop [i 0] (if (< i (form-count x)) (if (cljs-has-recur? (form-nth x i)) true (recur (+ i 1))) false))
        :else false))
(defn cljs-wide8? [form scope]
  (if (or (< (form-count form) 2) (cljs-scope-in-fn? scope))
    false
    (let [idx (if (reader-symbol? (form-nth form 1)) 2 1)
          pv (form-nth form idx)]
      (and (form-vector? pv) (= (form-count pv) 8) (not (cljs-params-variadic? pv))
           (not (cljs-has-recur? (make-list (form-slice form (+ idx 1)))))))))
(defn cljs-wide8-form [form]
  (let [named (reader-symbol? (form-nth form 1))
        idx (if named 2 1)
        pv (form-nth form idx)
        r (reader-symbol "r--vs-w")
        params (make-vector (reader-accum-push (reader-accum-push (accumulator-6 (form-nth pv 0) (form-nth pv 1) (form-nth pv 2)
                                                                                  (form-nth pv 3) (form-nth pv 4) (form-nth pv 5))
                                                                  (reader-symbol "&"))
                                               r))
        binds (make-vector (accumulator-4 (form-nth pv 6) (make-list (accumulator-3 (cljs-core-sym "nth") r 0))
                                          (form-nth pv 7) (make-list (accumulator-3 (cljs-core-sym "nth") r 1))))
        body (make-list (__vs-jsConcat (accumulator-2 (vs.reader-host/sym "let" "cljs.core") binds) (form-slice form (+ idx 1))))]
    (make-list (if named
                 (accumulator-4 (reader-symbol "fn") (form-nth form 1) params body)
                 (accumulator-3 (reader-symbol "fn") params body)))))

;; ── a named variadic fn inside another fn, in the CLJS dialect: its name through a cell. MEASURED on main's builder:
;; one that closes over a local traps at run time — (defn g [a] (let [h (fn hh [xs & more] (conj xs a))] (h [1]))) —
;; while the same fn unnamed is fine. So, inside a fn:
;;   (fn f arities…) → (let [f--vs-self (volatile! false) f (fn [& args--vs-self] (apply (deref f--vs-self)
;;                       args--vs-self))] (vreset! f--vs-self (fn arities…)))
;; the bodies' f is the call-through fn; the value is the fn itself. A top-level one is unchanged: there a self-ref
;; VALUE is linked as the def's name (program_runtime.vs $masplit; MEASURED right, apply / reduce / merge-with), and the
;; cell form gapped (MEASURED on gen1 #7, the top-level defn meta-merge's shape: vs.jit-wasm/emit-gap). (gen1 #7's
;; "(defn mm ([a] a) ([a & more] (reduce mm a more))) traps" was a probe that recurses for ever in Clojure too: the
;; defect is the arity linking above.)
(defn cljs-params-variadic? [pv]
  (and (form-vector? pv)
       (loop [i 0]
         (if (< i (form-count pv))
           (if (and (reader-symbol? (form-nth pv i)) (= (reader-symbol-name (form-nth pv i)) "&")) true (recur (+ i 1)))
           false))))
(defn cljs-fn-variadic? [form]
  (let [head (form-nth form 2)]
    (if (form-vector? head)
      (cljs-params-variadic? head)
      (loop [i 2]
        (if (< i (form-count form))
          (let [a (form-nth form i)]
            (if (and (form-list? a) (> (form-count a) 0) (cljs-params-variadic? (form-nth a 0))) true (recur (+ i 1))))
          false)))))
(defn cljs-scope-in-fn? [scope]
  (loop [s scope]
    (cond (nil? s) false
          (vs.analyzer-scope/sc-fn? s) true
          :else (recur (vs.analyzer-scope/sc-parent s)))))
(defn cljs-self-cell-fn? [form scope]
  (and (> (form-count form) 2)
       (reader-symbol? (form-nth form 1))
       (cljs-fn-variadic? form)
       (cljs-scope-in-fn? scope)))
(defn cljs-self-cell-form [form]
  (let [nm (reader-symbol-name (form-nth form 1))
        cell (reader-symbol (str nm "--vs-self"))
        args (reader-symbol "args--vs-self")]
    (make-list
      (accumulator-3 (reader-symbol "let*")
                     (make-vector
                       (accumulator-4 cell (make-list (accumulator-2 (reader-symbol "volatile!") false))
                                      (form-nth form 1)
                                      (make-list (accumulator-3 (reader-symbol "fn")
                                                                (make-vector (accumulator-2 (reader-symbol "&") args))
                                                                (make-list (accumulator-3 (reader-symbol "apply")
                                                                                          (make-list (accumulator-2 (reader-symbol "deref") cell))
                                                                                          args))))))
                     (make-list (accumulator-3 (reader-symbol "vreset!") cell
                                               (make-list (__vs-jsConcat (accumulator-1 (reader-symbol "fn"))
                                                                         (form-slice form 2)))))))))
;; ══ TRY / CATCH — catch by class and by predicate (UP1 A3, the exception model) ═══════════════════════════════════
;; The try runtime (program-runtime.wat $sv_trythrow → core.vs `try-runtime`) serves ONE handler, the try's first catch,
;; for every thrown value. A try whose catches SELECT — any catch but `:default` — is rewritten before it is analyzed into
;; that one catch-all, which runs the clauses' tests in order: Clojure's dispatch, the first clause whose test takes the
;; thrown value wins, and a value none takes is thrown again as it came (past this try's finally, which still runs):
;;   (try body… (catch C1 e1 h1…) (catch P e2 h2…) (catch :default e3 h3…) (finally f…))
;;   → (try body… (catch :default e__vsx (if <C1's test> (let [e1 e__vsx] h1…)
;;                                         (if <P's test> (let [e2 e__vsx] h2…)
;;                                           (if true (let [e3 e__vsx] h3…) (throw e__vsx)))))
;;                (finally f…))
;; A clause's test, by its first operand:
;;   :default        true — every thrown value (ClojureScript's catch-all: this dialect's; the JVM has none)
;;   a class C       (vs.core/prog-h-catch? "<fqcn>" e__vsx): is the thrown value an instance of C — of C or a subclass
;;                   (core.vs: vs.core's table of the JDK's throwables, and vs.interop's registry when it is loaded). C is
;;                   a symbol naming a class as Clojure resolves one (HostExpr.maybeClass): an import of this ns, a dotted
;;                   a.b.C, a default import (java.lang's); `js/Error` and its kin read as java.lang.Throwable,
;;                   `js/Object` as java.lang.Object. A class wins over a local or a var of the same name.
;;   a predicate P   (P e__vsx) — CATCH BY PREDICATE (operator ruling 2026-10-04: "both catch-by-class and
;;                   catch-by-predicate if feasible"): a list form (a fn literal, a call answering a fn) or a symbol no
;;                   class names that names a local, a def of this ns so far, a refer or a core name. A symbol that names
;;                   a class is always the class, so a program written for the JVM reads as it does there.
;; Every try's clauses are checked as Clojure's compiler checks them (TryExpr.Parser), and a malformed one is refused
;; with its message, a compile error: a first operand that is neither a class nor a predicate (`Unable to resolve
;; classname: <it>`), a binding that is no symbol (`Bad binding form, expected symbol, got: <it>`) or a qualified one
;; (`Can't bind qualified name: <it>`), a body form after a catch (`Only catch or finally clause can follow catch in try
;; expression`) and a form after a finally (`finally clause must be last in try expression`).
;; MEASURED before (builder e250cea8): `(try (throw (ex-info "x" {})) (catch ArithmeticException e :wrong) (catch :default
;; e :ok))` answered :wrong — the first clause took every throw — and `(try 1 (catch e 5))` answered 1.
(defn try-op [f]
  (if (and (form-list? f) (> (form-count f) 0) (reader-symbol? (form-nth f 0)))
    (let [h (reader-symbol-name (form-nth f 0))]
      (if (or (= h "catch") (= h "finally")) h nil))
    nil))

;; a catch-all clause: `(catch :default e …)` whatever made the keyword — the reader's KEYWORD block, a macro's
;; (`-kw`, a program keyword) — and the rewrite's own catch-all (bound to `e__vsx`, try-dispatch-form), which is
;; analyzed as written and never dispatched again. MEASURED on chain2 (builder 1c78c9abcf467b7e): the rewrite's
;; `(reader-keyword "default")` is no KEYWORD block to `reader-keyword?`, so the rewritten try was rewritten again and
;; refused ("Unable to resolve classname: :default") — every try with a class clause failed to compile.
(defn try-default-catch? [c]
  (if (> (form-count c) 1)
    (let [t (form-nth c 1)]
      (cond
        (reader-symbol? t) false
        (form-list? t) false
        (if (> (form-count c) 2) (if (reader-symbol? (form-nth c 2)) (= (reader-symbol-name (form-nth c 2)) "e__vsx") false) false)
          true
        (reader-keyword? t) (= (name t) "default")
        (keyword? t) (= (name t) "default")
        :else false))
    false))

;; the printed operand of a refusal (`Unable to resolve classname: e`)
(defn try-show [x]
  (cond (nil? x) "null"
        (reader-symbol? x) (if (nil? (reader-symbol-ns x))
                             (reader-symbol-name x)
                             (str (reader-symbol-ns x) "/" (reader-symbol-name x)))
        (reader-keyword? x) (str ":" (name x))
        :else (str x)))

;; the try's clauses in Clojure's order — the body, then catches, then at most one finally, last — or a refusal;
;; answers whether a catch selects (one whose first operand is not `:default`)
(defn try-check! [form]
  (let [n (form-count form)]
    (loop [i 1 caught false fin false selects false]
      (if (< i n)
        (let [op (try-op (form-nth form i))]
          (cond
            fin (vs-compile-error! "finally clause must be last in try expression")
            (= op "finally") (recur (+ i 1) caught true selects)
            (= op "catch") (recur (+ i 1) true fin (or selects (not (try-default-catch? (form-nth form i)))))
            caught (vs-compile-error! "Only catch or finally clause can follow catch in try expression")
            :else (recur (+ i 1) caught fin selects)))
        selects))))

;; a try's malformed clause, as the message Clojure's compiler refuses it with (TryExpr.Parser's
;; IllegalArgumentExceptions), else nil — refused where the try runs, as vs-try raises it (UP1 finish unit 10). MEASURED
;; before (the b6 builder): (try 1 (catch e (* e 10))) and (try 1 (catch e 5)) stopped the compile "Unable to resolve
;; classname: e" (c0827, c0828 — :throws rows)
(defn try-refusal [form scope ns]
  (let [n (form-count form)]
    (loop [i 1 caught false fin false]
      (if (< i n)
        (let [f (form-nth form i)
              op (try-op f)]
          (cond
            fin "finally clause must be last in try expression"
            (= op "finally") (recur (+ i 1) caught true)
            (= op "catch")
              (let [t (if (> (form-count f) 1) (form-nth f 1) nil)
                    b (if (> (form-count f) 2) (form-nth f 2) nil)]
                (cond
                  (not (or (try-default-catch? f)
                           (and (reader-symbol? t) (not (nil? (catch-class-name t ns))))
                           (catch-predicate? t scope ns)))
                    (str "Unable to resolve classname: " (try-show t))
                  (not (reader-symbol? b)) (str "Bad binding form, expected symbol, got: " (try-show b))
                  (not (nil? (reader-symbol-ns b))) (str "Can't bind qualified name:" (try-show b))
                  :else (recur (+ i 1) true fin)))
            caught "Only catch or finally clause can follow catch in try expression"
            :else (recur (+ i 1) caught fin)))
        nil))))

;; the class a catch's symbol names (Clojure's resolution), or nil
(defn catch-class-name [s ns]
  (let [sns (reader-symbol-ns s)
        nm  (reader-symbol-name s)]
    (cond
      (= sns "js") (cond (= nm "Object") "java.lang.Object"
                         (or (= nm "Error") (= nm "TypeError") (= nm "RangeError") (= nm "SyntaxError")
                             (= nm "ReferenceError") (= nm "EvalError") (= nm "URIError"))
                           "java.lang.Throwable"
                         :else nil)
      (nil? sns) (vs.analyzer-scope/class-name-for ns nm)
      :else nil)))

;; a first operand that names no class: a predicate — a list form, or a symbol bound as a local, defined in this ns so
;; far, referred, or a core name; a qualified symbol is a var of its namespace
(defn catch-predicate? [t scope ns]
  (cond
    (form-list? t) true
    (not (reader-symbol? t)) false
    (not (nil? (reader-symbol-ns t))) (not (= (reader-symbol-ns t) "js"))
    :else (let [nm (reader-symbol-name t)]
            (or (not (nil? (scope-local scope nm)))
                (not (nil? (vs.analyzer-scope/nsc-resolve ns nm)))
                (core-var? nm)))))

;; one catch clause's test of the thrown value `ev`, a form
(defn catch-test-form [c ev scope ns]
  (let [t (if (> (form-count c) 1) (form-nth c 1) nil)
        cls (if (reader-symbol? t) (catch-class-name t ns) nil)]
    (cond
      (try-default-catch? c) true
      (not (nil? cls)) (make-list (accumulator-3 (vs.reader-host/sym "prog-h-catch?" "vs.core") cls ev))
      (catch-predicate? t scope ns) (make-list (accumulator-2 t ev))
      :else (vs-compile-error! (str "Unable to resolve classname: " (try-show t))))))

;; the clause's binding: a bare symbol, else a refusal
(defn catch-binding [c]
  (let [b (if (> (form-count c) 2) (form-nth c 2) nil)]
    (cond
      (not (reader-symbol? b)) (vs-compile-error! (str "Bad binding form, expected symbol, got: " (try-show b)))
      (not (nil? (reader-symbol-ns b))) (vs-compile-error! (str "Can't bind qualified name:" (try-show b)))
      :else b)))

;; the rewritten try form (CATCH BY CLASS above): the clauses' tests and bindings read first to last, so a refusal
;; names the first malformed clause, as Clojure's does
(defn try-dispatch-form [form scope ns]
  (let [n  (form-count form)
        ev (reader-symbol "e__vsx")]
    (loop [i 1 body (accumulator-1 (form-nth form 0)) tests (reader-accum-new) handlers (reader-accum-new) fin nil]
      (if (< i n)
        (let [f (form-nth form i)
              op (try-op f)]
          (cond
            (= op "finally") (recur (+ i 1) body tests handlers f)
            (= op "catch")
              (let [test (catch-test-form f ev scope ns)
                    bind (catch-binding f)]
                (recur (+ i 1) body (reader-accum-push tests test)
                       (reader-accum-push handlers
                         (make-list (__vs-jsConcat (accumulator-2 (reader-symbol "let*") (make-vector (accumulator-2 bind ev)))
                                                   (form-slice f 3))))
                       fin))
            :else (recur (+ i 1) (reader-accum-push body f) tests handlers fin)))
        (let [dispatch (loop [j (- (accumulator-count tests) 1)
                              acc (make-list (accumulator-2 (reader-symbol "throw") ev))]
                         (if (< j 0)
                           acc
                           (recur (- j 1) (make-list (accumulator-4 (reader-symbol "if") (form-nth tests j) (form-nth handlers j) acc)))))
              all (reader-accum-push body (make-list (accumulator-4 (reader-symbol "catch") (reader-keyword "default") ev dispatch)))]
          (make-list (if (nil? fin) all (reader-accum-push all fin))))))))

;; does a try form carry a catch or a finally clause (try-op) — Clojure parses such a try's body in tail position
;; (a recur there is "Cannot recur across try"), a bare try's body as an expression ("Can only recur from tail
;; position"); vs-try's TRY scopes (UP1 A3)
(defn try-has-clause? [form]
  (loop [i 1]
    (if (< i (form-count form))
      (if (nil? (try-op (form-nth form i))) (recur (+ i 1)) true)
      false)))

;; ══ USER MACROS — `defmacro` expanded at compile time (UP1 D2; U2.5, D3-35: through the macro's own fn) ══════════════════
;; Clojure's compiler runs a macro's fn on the call's forms and compiles what it returns. Here a `(defmacro name …)`
;; compiles to that fn — `(def name (fn name ([&form &env params…] body…) …))` (mx-defmacro!) — whose var's metadata
;; says :macro (THE MACRO IS THE VAR, below). A call of the macro — `(name args…)` in its
;; namespace or one that refers it, `(alias/name …)`, `(ns/name …)` — is expanded where it stands by calling that fn,
;; loaded into the running compiler (THE MACRO THROUGH ITS VAR, below): THE SESSION loads a defmacro's records before
;; the next form is analyzed (boot.vs THE MACRO LOAD; the CLI's session compile, THE MACROS POSTURE), `&form` the call
;; and `&env` its enclosing locals, and the analyzer analyzes the form the fn returns in place of the call. A host that
;; loads nothing refuses the call, named. THE MACRO EVALUATOR, which interpreted the arities instead, is deleted
;; (U2.5, D3-35: G3, one compiler).

(def mx-table (atom nil))      ;; the user macros: a list form of (qname arities) entries, the newest last
(def mx-gensym-n (atom 0))     ;; the counter `gensym` and the auto-gensyms number from

(defn mx-next-n []
  (let [n (deref mx-gensym-n)]
    (reset! mx-gensym-n (+ n 1))
    n))

(defn mx-err [msg] (vs-compile-error! (str "macroexpand: " msg)))

;; ── forms ──
(defn mx-acc-from [f from to]                     ;; elements [from, to) of a form, as an accumulator
  (loop [i from a (reader-accum-new)]
    (if (< i to) (recur (+ i 1) (reader-accum-push a (form-nth f i))) a)))
(defn mx-acc-onto [a f from to]                   ;; elements [from, to) of a form pushed onto the accumulator a
  (loop [i from a a]
    (if (< i to) (recur (+ i 1) (reader-accum-push a (form-nth f i))) a)))
(defn mx-list-from [f from] (make-list (mx-acc-from f from (form-count f))))
(defn mx-string? [x]
  (and (string-form? x) (not (reader-symbol? x)) (not (reader-keyword? x)) (not (vs.core/rt-char? x))))
(defn mx-seq-form? [x] (or (form-list? x) (form-vector? x)))
(defn mx-coll? [x] (or (form-list? x) (form-vector? x) (form-map? x) (form-set? x)))
(defn mx-sym-named? [x nm] (and (reader-symbol? x) (nil? (reader-symbol-ns x)) (= (reader-symbol-name x) nm)))

;; ── equality: Clojure's `=` over forms (a list equals a vector of the same elements; maps and sets by content) ──
(defn mx-items= [a b]
  (let [n (form-count a)]
    (if (= n (form-count b))
      (loop [i 0] (if (< i n) (if (mx= (form-nth a i) (form-nth b i)) (recur (+ i 1)) false) true))
      false)))
(defn mx-set-has? [s x]
  (let [n (form-count s)]
    (loop [i 0] (if (< i n) (if (mx= (form-nth s i) x) true (recur (+ i 1))) false))))
(defn mx-map-index [m k]                          ;; the index of key k in the flat map form m, -1 when absent
  (let [n (form-count m)]
    (loop [i 0] (if (< i n) (if (mx= (form-nth m i) k) i (recur (+ i 2))) -1))))
(defn mx-map= [a b]
  (let [n (form-count a)]
    (if (= n (form-count b))
      (loop [i 0]
        (if (< i n)
          (let [j (mx-map-index b (form-nth a i))]
            (if (and (>= j 0) (mx= (form-nth a (+ i 1)) (form-nth b (+ j 1)))) (recur (+ i 2)) false))
          true))
      false)))
(defn mx-set= [a b]
  (let [n (form-count a)]
    (if (= n (form-count b))
      (loop [i 0] (if (< i n) (if (mx-set-has? b (form-nth a i)) (recur (+ i 1)) false) true))
      false)))
(defn mx= [a b]
  (cond
    (mx-seq-form? a) (and (mx-seq-form? b) (mx-items= a b))
    (form-map? a) (and (form-map? b) (mx-map= a b))
    (form-set? a) (and (form-set? b) (mx-set= a b))
    (reader-symbol? a)
      (and (reader-symbol? b) (= (reader-symbol-name a) (reader-symbol-name b)) (= (reader-symbol-ns a) (reader-symbol-ns b)))
    (reader-keyword? a) (and (reader-keyword? b) (= (name a) (name b)) (= (vs.reader/keyword-ns a) (vs.reader/keyword-ns b)))
    (or (mx-coll? b) (reader-symbol? b) (reader-keyword? b)) false
    (or (fn? a) (fn? b)) false
    :else (= a b)))

(defn mx-args1 [x] (make-list (accumulator-1 x)))
(defn mx-args2 [x y] (make-list (accumulator-2 x y)))

;; names a syntax-quote template's def forms interned (sq-intern!): Clojure's syntax-quote
;; interns a template def's name as the template is processed, so the var exists — unbound —
;; when a macro body's resolve asks after it (c0174). A later real def registers in
;; mx-fn-table as always; the scan finds that entry first and this set is never consulted.
(def mx-interned-names (atom nil))
(defn mx-interned? [qname]
  (let [cur (deref mx-interned-names)]
    (if (nil? cur)
      false
      (loop [i 0]
        (if (< i (form-count cur))
          (if (= (form-nth cur i) qname) true (recur (+ i 1)))
          false)))))
(defn mx-intern! [qname]
  (if (mx-interned? qname)
    nil
    (do (reset! mx-interned-names
                (make-list (reader-accum-push (if (nil? (deref mx-interned-names))
                                                (reader-accum-new)
                                                (mx-acc-from (deref mx-interned-names) 0 (form-count (deref mx-interned-names))))
                                              qname)))
        nil)))

;; ── names: a core fn's, by its bare or clojure.core-qualified spelling ──
(defn mx-core-ns? [sn ns]                         ;; sn names clojure.core (or cljs.core), spelled out or through an alias
  (let [r (vs.analyzer-scope/nsc-resolve-alias ns sn) t (if (nil? r) sn r)]
    (or (= t "clojure.core") (= t "cljs.core"))))

;; ── the macro table: each user macro's qualified name and its definition's stamp, the newest last ──
;; U2.5 (D3-35, G3 ONE COMPILER): the arities are not kept — nothing here runs them. A macro expands only through its
;; own fn, loaded into the running compiler (THE MACRO THROUGH ITS VAR, below); the table names which names are macros,
;; and which definition of each the analyzer has seen, so a fn still loaded from an older definition is never called.
(defn mx-lookup [qname]                           ;; the arities of the defmacro of qname this compile analyzed (the newest), else nil
  (let [cur (deref mx-table)]
    (if (nil? cur)
      nil
      (loop [i (- (form-count cur) 1)]
        (if (< i 0) nil (let [e (form-nth cur i)] (if (= (form-nth e 0) qname) (form-nth e 1) (recur (- i 1)))))))))
(defn mx-register! [qname arities]
  (if (special-form-name? (substring-from qname (+ (str-last-slash qname) 1))) (reset! mx-special-macro? true) nil)
  (let [cur (deref mx-table)
        a (if (nil? cur)
            (reader-accum-new)
            (mx-acc-from cur 0 (form-count cur)))]
    (reset! mx-table (make-list (reader-accum-push a (mx-args2 qname arities))))
    nil))
;; ── THE MACRO IS THE VAR (Clojure's Compiler.isMacro, 1.12.0 :7427-7442; the macro lane, 2026-11-17) ──
;; A call's head is a macro when the Var it resolves to says so: its metadata's :macro (Var.isMacro) — the flag
;; `defmacro` gives its var (vs-analyze-defmacro: the def's metadata), any def of the var replaces (a `defn` over a
;; macro's name makes it a fn again, Var.bindRoot's rule) and `alter-meta!` can set on a plain fn. The Var is the running
;; compiler's (THE SESSION loads a definition before the next form is analyzed), so there is no table of macros: mx-table
;; only remembers the arities of the defmacros THIS compile analyzed, for the arity message and to name a macro no load
;; ran. A macro of another namespace whose var is private is refused as Clojure refuses it: `var: #'ns/name is not
;; public`. MEASURED before (specs/macro/sem against JVM Clojure 1.12.0, dev image ae8b9e05): the head was looked up in
;; the compile's own table of (name, stamp) — a private macro expanded from another namespace (priv1), and a macro's fn
;; carried a third arity, `([_] stamp)`, to tell a definition from a stale one.
(defn mx-var-of [qname]                           ;; the Var named qname in the running compiler, else nil
  (let [i (str-last-slash qname)]
    (if (< i 1)
      nil
      (let [nsn (subs qname 0 i)]
        (if (or (= nsn "clojure.core") (= nsn "cljs.core"))
          nil                                     ;; the core's macros are the analyzer's own (macros.vs), never a Var's fn
          (if (vs.core/prog-h-ns-known? nsn)
            (let [v (vs.core/prog-h-ns-own nsn (subs qname (+ i 1)))] (if (nil? v) nil v))
            nil))))))
(defn mx-var-flag? [v k] (if (vs.core/-c2-get3 (vs.core/prog--meta--1 v) k nil) true false))
;; a def's metadata FORM carrying :macro true — `^:macro`, `^{:macro true}`, a defn's attr map (meta-form-private?'s walk)
(defn meta-form-macro? [mf]
  (cond
    (nil? mf) false
    (form-map? mf)
      (loop [i 0]
        (if (< (+ i 1) (form-count mf))
          (if (and (reader-keyword? (form-nth mf i)) (= (.-name (form-nth mf i)) "macro")
                   (let [v (form-nth mf (+ i 1))]
                     (or (= v true) (and (reader-symbol? v) (= (reader-symbol-name v) "true")))))
            true
            (recur (+ i 2)))
          false))
    (form-list? mf)
      (loop [i 0]
        (if (< i (form-count mf))
          (if (meta-form-macro? (form-nth mf i)) true (recur (+ i 1)))
          false))
    :else false))
;; THE DEF THAT LOADS NOW (Var.bindRoot and Var.setMacro, Clojure 1.12.0 Var.java :268-282 / :223-229): a def of a name
;; whose Var is a macro in the running compiler makes it a fn again (bindRoot clears the flag: `(defmacro m …) (defn m
;; …)`), and a def whose own metadata says :macro makes its fn a macro (`(def ^:macro m (fn [form env x] …))`). Either
;; must reach the Var before the next form is analyzed, as every top-level form does in Clojure, so the form is marked
;; for THE MACROS POSTURE's load (ses-load-now? reads the flag vs-analyze-defmacro sets). MEASURED before
;; (specs/macro/sem/var1.vs · var2.vs, dev image d0c716d0): neither def loaded — the first left the name a macro for the
;; rest of the compile, the second's call compiled as a fn call of one argument.
(defn mx-def-loads-now! [qualified name-sym dmeta]
  (if (or (meta-form-macro? (reader-symbol-meta-form name-sym))
          (meta-form-macro? dmeta)
          (let [v (mx-var-of qualified)] (if (nil? v) false (mx-var-flag? v :macro))))
    (reset! ses-saw-defmacro true)
    nil))
;; (qname qname) when qname's Var is a macro, or when this compile defined qname with defmacro and no load ran it (the
;; expansion then says so: mx-expand); else nil
(defn mx-macro-ref [q ns]
  (let [v (mx-var-of q)]
    (cond
      (nil? v) (if (nil? (mx-lookup q)) nil (make-list (accumulator-2 q q)))
      (mx-var-flag? v :macro)
        (if (and (mx-var-flag? v :private)
                 (not (= (subs q 0 (str-last-slash q)) (vs.analyzer-scope/nsc-name ns))))
          (vs-compile-error! (str "var: #'" q " is not public"))
          (make-list (accumulator-2 q q)))
      :else nil)))
;; the user macro a call head names: bare, this namespace's own def or a refer's; qualified, through the alias or by its
;; ns. A bare name that is neither is no Var of the program's (a core name, a local, a host name): nothing is looked up
(defn mx-macro-ref-for-head [h ns]  ;; (qname qname) of the user macro a call head names, else nil
  (let [nm (reader-symbol-name h)
        sn (reader-symbol-ns h)
        q (if (nil? ns)
            nil
          (if (nil? sn)
            (if (or (vs.analyzer-scope/nsc-defs-has? ns nm)
                    (not (nil? (mx-lookup (str (vs.analyzer-scope/nsc-name ns) "/" nm)))))
              (str (vs.analyzer-scope/nsc-name ns) "/" nm)
              (vs.analyzer-scope/nsc-resolve-refer ns nm))
            (let [a (vs.analyzer-scope/nsc-resolve-alias ns sn)]
              (str (if (nil? a) sn a) "/" nm))))]
    (if (nil? q) nil (mx-macro-ref q ns))))

(defn mx-macro-for-head [h ns]
  (let [r (mx-macro-ref-for-head h ns)]
    (if (nil? r) nil (form-nth r 1))))

;; ── `(defmacro name doc? attr-map? [params] body…)` / `(defmacro name doc? attr-map? ([params] body…)… attr-map?)` ──
;; mx-defmacro! notes the name with its arities (mx-table), the arities' bodies' syntax-quotes expanded in this
;; namespace, and answers the form the definition compiles to: Clojure's macro fn, `(def name (fn name ([&form &env
;; params…] body…) …))` — the fn a var of a macro holds, &form and &env leading its params, and no other arity.
(defn mx-arities-of [x from]                      ;; (fn … [params] body…) / (fn … ([params] body…) …) → (params body) pairs
  (cond
    (>= from (form-count x)) (make-list (reader-accum-new))
    (form-vector? (form-nth x from)) (mx-args1 (mx-args2 (form-nth x from) (mx-list-from x (+ from 1))))
    :else
      (make-list (loop [i from a (reader-accum-new)]
                   (if (< i (form-count x))
                     (let [ar (form-nth x i)]
                       (recur (+ i 1) (if (and (form-list? ar) (> (form-count ar) 0) (form-vector? (form-nth ar 0)))
                                        (reader-accum-push a (mx-args2 (form-nth ar 0) (mx-list-from ar 1)))
                                        a)))
                     a)))))
(defn mx-defmacro-arities [form ns]
  (let [n (form-count form)
        i1 (if (and (> n 2) (js-string? (form-nth form 2))) 3 2)
        i2 (if (and (> n i1) (form-map? (form-nth form i1))) (+ i1 1) i1)
        raw (mx-arities-of form i2)]
    (make-list (loop [i 0 a (reader-accum-new)]
                 (if (< i (form-count raw))
                   (let [ar (form-nth raw i)]
                     (recur (+ i 1) (reader-accum-push a (mx-args2 (form-nth ar 0) (sq-normalize (form-nth ar 1) ns)))))
                   a)))))
(defn mx-defmacro! [form ns]
  (let [nm (form-nth form 1)
        arities (mx-defmacro-arities form ns)]
    (mx-register! (str (vs.analyzer-scope/nsc-name ns) "/" (reader-symbol-name nm)) arities)
    (make-list (accumulator-3 (vs.reader-host/sym "def" nil) nm
      (make-list (loop [i 0 a (accumulator-2 (vs.reader-host/sym "fn" nil) nm)]
                   (if (< i (form-count arities))
                     (let [ar (form-nth arities i) ps (form-nth ar 0)]
                       (recur (+ i 1)
                              (reader-accum-push a (make-list (mx-acc-onto (accumulator-1
                                                     (make-vector (mx-acc-onto (accumulator-2 (vs.reader-host/sym "&form" nil) (vs.reader-host/sym "&env" nil))
                                                                               ps 0 (form-count ps))))
                                                   (form-nth ar 1) 0 (form-count (form-nth ar 1)))))))
                     a)))))))

;; ── the expansion: &form is the call as Clojure's reader gives it (its syntax-quotes expanded); &env maps each local
;; the call sits in (vs.analyzer-scope/sc-local-names) to nil — Clojure's maps it to the local's binding, which no form
;; spells ──
(defn mx-env-map [scope]
  ;; &env AS Compiler.macroexpand1 PASSES IT (LOCAL_ENV; the macro lane, 2026-11-17): nil where no local is in scope —
  ;; the top level, a fn of no params — else a map of each local's SYMBOL to its binding, a value that is TRUE:
  ;; `(&env 'x)` and `(get &env 'x)` test a local as `contains?` does. Clojure's value is its compiler's LocalBinding;
  ;; here it is the map {:name x}. MEASURED before (specs/macro/sem/env1.vs, JVM Clojure 1.12.0 against dev image
  ;; ae8b9e05): at the top level `(map? &env)` true for false, and `(if (get &env 'x) …)` false for a local x — every
  ;; value was nil.
  (let [names (if (nil? scope) nil (vs.analyzer-scope/sc-local-names scope))
        n (if (nil? names) 0 (vs.analyzer-scope/sc-names-count names))]
    (if (= n 0)
      nil
      (reader-map (loop [i 0 a (reader-accum-new)]
                    (if (< i n)
                      (let [s (vs.reader-host/sym (vs.analyzer-scope/sc-names-at names i) nil)]
                        (recur (+ i 1) (reader-accum-push (reader-accum-push a s) (kw-map-form "name" s))))
                      a))))))
;; ── WHAT A COMPILE LOADS BEFORE THE NEXT FORM (U2.5 × U2.4 K1) ──
;; ses-load-now? [form]: is the top-level READER form one THE MACROS POSTURE (boot.vs, the CLI's session compile) loads
;; into the running compiler before the next form is analyzed? An expansion calls the macro's fn, which may read what the
;; file defined before it; Clojure's compiler has loaded every earlier top-level form by then. A compile runs none of its
;; program, so it loads exactly what an expansion can reach through a Var: a `defmacro` (its fn), and a VALUE def —
;; `(def name init)` whose init is no fn form — whose record runs, Clojure's load rule (its init runs at compile time). A
;; fn def a macro body calls is reached by the loader's lazy install from the macro's own records, so it needs no load
;; of its own; a top-level ns / in-ns loads too (its load mark: the namespace the compile is in); anything else (a
;; deftest, a top-level call) is never run by a compile.
(defn ses-load-now? [form]
  (if @ses-saw-defmacro
    true                                        ;; a defmacro anywhere in the form: `(let [] (defmacro m …))` runs as Clojure runs it
    (if (and (form-list? form) (> (form-count form) 0) (reader-symbol? (form-nth form 0)))
      (let [h (form-nth form 0)
            hn (reader-symbol-name h)
            hs (reader-symbol-ns h)
            core? (or (nil? hs) (= hs "clojure.core") (= hs "cljs.core"))]
        (cond
          (not core?) false
          (= hn "defmacro") true
          (= hn "def")
            (if (< (form-count form) 3)
              false
              (let [init (form-nth form (- (form-count form) 1))]
                (not (and (form-list? init) (> (form-count init) 0) (reader-symbol? (form-nth init 0))
                          (or (= (reader-symbol-name (form-nth init 0)) "fn") (= (reader-symbol-name (form-nth init 0)) "fn*"))))))
          ;; a defonce is a VALUE def whatever its init: it expands to (def name (vs.core/prog-h-defonce (var name)
          ;; (fn [] init))) (macros.vs expand-defonce), so no fn form is ever its def's init and the lazy install has
          ;; no fn of the name to reach — it published the THUNK as the Var's value. MEASURED before
          ;; (specs/eve-surface/probes/d5.vs; EVE-IN-LANDING-PLAN D5): `(defonce r (atom {}))` read by a macro was a
          ;; fn at expansion time (`E … #object[fn]` at its swap!, `deref: not an atom or volatile` at its deref) —
          ;; eve's type macros keep their registries so (eve.deftype-proto.macros.registry, eve.deftype.registry)
          (= hn "defonce") (> (form-count form) 2)
          ;; a top-level ns / in-ns: its load mark (ns-load-form) runs, so what the file's macros and value defs read
          ;; at compile time — *ns*, a 1-arity resolve, read-string's ::k — is the namespace being compiled, as
          ;; Clojure's compiler has it. MEASURED before (EVE-IN-LANDING-PLAN D9): a macro in (ns zz.d) read
          ;; (vs.core/prog-h-load-ns) "user"; eve.types/existing-def — `(resolve sym)` — missed eve.vec's
          ;; (def EveVector-type-id 0x12), so eve/deftype emitted a second def of it, derived from its type key
          (= hn "ns") true
          (= hn "in-ns") true
          :else false))
      false)))
;; ── THE TOP-LEVEL FORM (Clojure's Compiler.eval, 1.12.0 :7658-7711, and compile1, :8232-8262; the macro lane) ──
;; Clojure macroexpands a top-level form — its head, to the fixpoint — and a `(do …)` is then not one form but its forms:
;; each is expanded, compiled and RUN before the next is looked at. That, and nothing about macros, is why a macro may
;; write macros (`(do (defmacro a …) (defmacro b …))`), why `(do (defmacro m …) (m))` works, and why b's body may use a.
;; ses-top-forms [form scope ns]: the forms that take a top-level form's place — a `do`'s own forms; a macro call's ONE
;; expansion (the analyzer then meets the expansion, never the call again: a macro's fn runs once a call) — else nil,
;; and the form stands. THE SESSION (boot.vs ses_unit) asks before each form's stage 2 and splices the answer into the
;; request's forms (ses-top-unroll), so a spliced form is asked again in its turn: the fixpoint is the loop.
;; MEASURED before (specs/macro/sem/top1.vs, JVM Clojure 1.12.0 against dev image ae8b9e05): `(do (defmacro t1 [] 5)
;; (println (t1)))` stopped `macroexpand: the macro sem.top1/t1 is not loaded`; boot.vs loaded a block of defmacros only
;; after the whole form compiled, by its IR's shape (ses_fnblock_p, removed with this).
(defn ses-top-forms [form scope ns]
  (if (and (form-list? form) (> (form-count form) 0) (reader-symbol? (form-nth form 0)))
    (let [h (form-nth form 0)
          hn (reader-symbol-name h)
          hs (reader-symbol-ns h)]
      (cond
        (and (= hn "do") (or (nil? hs) (= hs "clojure.core") (= hs "cljs.core")))
          (make-list (mx-acc-from form 1 (form-count form)))
        (not (nil? (mx-macro-for-head h ns)))
          (make-list (accumulator-1 (rt-loc-macro (mx-expand (mx-macro-for-head h ns) (auto-kw-normalize form ns) scope ns)
                                                  form hn)))
        :else nil))
    nil))
;; the request's forms with form i replaced by the forms that take its place; `acc` ITSELF when form i stands — the
;; caller tells the two by identity, so no nil crosses to boot.vs (MEASURED, dev image 1bce21e3: this answered nil for
;; a standing form, boot's ses_truthy read the nil block as true — it tells false and the nil it mints itself — and the
;; request's forms became that block: `D 1 3503345872 …`, no V row, an empty program, rc 0)
(defn ses-top-unroll [acc i scope ns]
  (do
    (reset! ses-saw-defmacro false)
    (let [repl (ses-top-forms (form-nth acc i) scope ns)]
      (if (nil? repl)
        acc
        (let [n (form-count acc)
              k (form-count repl)]
          (loop [j 0 a (reader-accum-new)]
            (cond
              (< j i) (recur (+ j 1) (reader-accum-push a (form-nth acc j)))
              (= j i) (recur (+ j 1) (loop [m 0 a a] (if (< m k) (recur (+ m 1) (reader-accum-push a (form-nth repl m))) a)))
              (< j n) (recur (+ j 1) (reader-accum-push a (form-nth acc j)))
              :else a)))))))

;; ── THE MACRO THROUGH ITS VAR (U2.5, G3 ONE COMPILER) ──
;; Clojure's compiler expands a macro by calling the fn its var holds, `(apply (var m) form env args)`. The defmacro's def
;; (mx-defmacro!) is that fn; once it is loaded into the running image (L2: THE SESSION's MACRO LOAD, or THE MACROS
;; POSTURE of the CLI's session compile, boot.vs — the loader publishes the def through its Var,
;; vs/docs/dynamic-link-abi.md §3–§4), the expansion is a call of it in the image. There is no other expansion: THE
;; MACRO EVALUATOR, which interpreted the arities, is deleted (D3-35). A host that loaded nothing — the stock wasmtime
;; CLI's batch compile — refuses the call, named.
(defn mx-arity-ok? [arities n]                    ;; does an arity of the defmacro take n arguments (a `&` arity: its fixed ones at least)?
  (loop [i 0]
    (if (< i (form-count arities))
      (let [ps (form-nth (form-nth arities i) 0)
            k (form-count ps)
            amp (loop [j 0] (if (< j k) (if (mx-sym-named? (form-nth ps j) "&") j (recur (+ j 1))) -1))]
        (if (if (< amp 0) (= k n) (>= n amp)) true (recur (+ i 1))))
      false)))
(defn mx-expand [um form scope ns]
  (let [ref (mx-macro-ref-for-head (form-nth form 0) ns)
        q (if (nil? ref) nil (form-nth ref 0))
        _e (if (nil? q) nil (rt-macro-edge q))  ;; THE MACRO EDGE: the user macro's own def (apply-macro, above)
        f (if (sq-has? form) (sq-normalize form ns) form)
        lf (if (nil? q) nil (mx-var-fn q))
        ar (if (nil? q) nil (mx-lookup q))
        n (- (form-count form) 1)]
    (cond
      (nil? lf)
        (vs-compile-error! (str "macroexpand: the macro " q " is not loaded — a user macro expands only through its own fn,"
                                " loaded into the running compiler (THE SESSION; the CLI's session compile); this compile"
                                " loaded none"))
      ;; Clojure's ArityException for a macro call, the two implicit arguments not counted (Compiler.macroexpand1,
      ;; 1.12.0 :7527-7534): `Wrong number of args (1) passed to: ns/name`. MEASURED before (sem/arity1.vs): the fn's
      ;; own error, `Wrong number of args (3) passed to a fn`
      (and (not (nil? ar)) (not (mx-arity-ok? ar n)))
        (vs-compile-error! (str "Wrong number of args (" n ") passed to: " q))
      :else (mx-call-loaded lf f (mx-env-map scope)))))
;; mx-var-fn: the fn the var of qname holds, else nil (Clojure: `v.applyTo(…)`, the Var's CURRENT root). The lookup
;; never throws: a namespace the image does not know answers nil (prog-h-ns-known?, prog-h-ns-own)
(defn mx-var-fn [qname]
  (let [v (mx-var-of qname)
        f (if (nil? v) nil (vs.core/prog--var-get--1 v))]
    (if (fn? f) f nil)))
;; the call: &form, &env and the arguments as the values Clojure's macro fn receives (vs.core/prog-h-misc-form-val: a list
;; FORM a list, a vector form a vector, a map form a map, a keyword block a keyword; symbols, strings and numbers as they
;; are), then the value it returns read back as a form — printed and read by the compiler's reader, the REPL's crossing
;; (vs.repl.session form-text + read-forms), in the image. The value is printed with its metadata, as under
;; *print-meta* (vs.core/prog-h-cpr, the print vars' printer: `^m ` before a symbol or collection that has some), so a
;; mark rides through the macro as Clojure's macroexpansion carries it — a deftype field's ^:volatile-mutable passed
;; through ~fields, a with-meta the macro attaches, a defn name's ^:private. MEASURED before (EVE-IN-LANDING-PLAN E1,
;; specs/macro/sem/meta1.vs: 4 of its 5 rows wrong): every mark dropped by pr-str, so a macro-built deftype's mutable
;; field was immutable and its set! lost
(defn mx-call-loaded [f form env]
  (let [n (form-count form)
        args (loop [i 1 v [(vs.core/prog-h-misc-form-val form) (vs.core/prog-h-misc-form-val env)]]
               (if (< i n) (recur (+ i 1) (conj v (vs.core/prog-h-misc-form-val (form-nth form i)))) v))
        r (vs.core/prog--apply--2 f args)
        acc (vs.reader/read-string-all (vs.core/prog-h-cpr r [nil nil true true false (vs.core/prog-h-pm-user)] 0) nil)]
    (if (= 0 (form-count acc)) nil (form-nth acc 0))))

;; an (atom <literal>) init — bare, or the thunk defonce wraps it in, (vs.core/prog-h-defonce (var n) (fn [] (atom …)))
;; (macros.vs expand-defonce) — as that atom form, else nil: MACRO-TIME STATE's captured cell
;; (macroexpand-1 f) / (macroexpand f): a call of a user macro or of a built-in one (named bare or through
;; clojure.core) expanded once, or until it is no macro call; any other form is itself
;; (defmacro name …) as Clojure's defmacro expands it (UP1 D2): (do (clojure.core/defn name <its leading strings and
;; maps> <each arity, &form and &env ahead of its params> <a trailing attr-map>) (. (var name) (setMacro)) (var name)).
;; A body led by its param vector is one arity; the arities stop at a map, which defn takes as its trailing attr-map.
;; Only macroexpand reads it: a defmacro this analyzer compiles is mx-defmacro!'s. MEASURED before (builder f87257fc,
;; this lane's first gen-2): (macroexpand-1 '(defmacro mm [a] a)) answered the form itself.
(defn mx-defmacro-arity [d]                        ;; ([params] body…) -> ([&form &env params…] body…)
  (let [ps (form-nth d 0)]
    (make-list (mx-acc-onto (accumulator-1 (make-vector (mx-acc-onto (accumulator-2 (vs.reader-host/sym "&form" nil)
                                                                                    (vs.reader-host/sym "&env" nil))
                                                                     ps 0 (form-count ps))))
                            d 1 (form-count d)))))
(defn mx-defmacro-expansion [f]
  (let [n (form-count f)
        nm (if (> n 1) (form-nth f 1) nil)
        b (loop [i 2] (if (and (< i n) (or (mx-string? (form-nth f i)) (form-map? (form-nth f i)))) (recur (+ i 1)) i))
        head (mx-acc-onto (accumulator-1 (vs.reader-host/sym "defn" "clojure.core")) f 1 b)
        decl (cond
               (>= b n) head
               (form-vector? (form-nth f b)) (reader-accum-push head (mx-defmacro-arity (mx-list-from f b)))
               :else (loop [i b a head]
                       (cond (>= i n) a
                             (form-map? (form-nth f i)) (reader-accum-push a (form-nth f i))
                             :else (recur (+ i 1) (reader-accum-push a (mx-defmacro-arity (form-nth f i)))))))
        v (make-list (accumulator-2 (vs.reader-host/sym "var" nil) nm))]
    (make-list (accumulator-4 (vs.reader-host/sym "do" nil)
                              (make-list decl)
                              (make-list (accumulator-3 (vs.reader-host/sym "." nil) v
                                                        (make-list (accumulator-1 (vs.reader-host/sym "setMacro" nil)))))
                              v))))
;; (definline name pre… [args] expr) as Clojure's definline defines it (UP1 D2): (defn name pre… [args] body), body
;; the value of expr with each arg bound to its own symbol — the template instantiated over the params, by the macro
;; evaluator. The :inline meta, which only the JVM's compiler reads, is not kept. MEASURED before (builder f87257fc):
;; `Unable to resolve symbol: definline`.
(defn mx-definline [form ns]
  (let [n (form-count form)
        i (loop [i 2] (if (and (< i n) (not (form-vector? (form-nth form i)))) (recur (+ i 1)) i))]
    (if (>= (+ i 1) n)
      (vs-compile-error! "definline requires a param vector and an expression")
      (let [args (form-nth form i)
            body (mx-dl-fold (sq-normalize (form-nth form (+ i 1)) ns) args)]
        (if (nil? body)
          (vs-compile-error! (str "definline " (reader-symbol-name (form-nth form 1)) ": its template must be a syntax-quote"
                                  " over its params — the compiler evaluates no template (THE MACRO EVALUATOR is deleted, U2.5)"))
          (make-list (reader-accum-push (reader-accum-push (mx-acc-onto (accumulator-1 (vs.reader-host/sym "defn" nil))
                                                                        form 1 i)
                                                           args)
                                        (form-nth body 0))))))))
;; the value of a syntax-quote's expansion (sq-normalize: quote · clojure.core/list · seq · concat · vec · set · apply
;; hash-map, which build data) with each param bound to its own symbol — the template instantiated over the params, as
;; Clojure's definline instantiates it — as a one-element list holding the form, else nil when x is anything else (a
;; call that computes, a name no param binds). No evaluator: the constructors are folded, nothing is run.
(defn mx-dl-param? [x ps]
  (and (reader-symbol? x) (nil? (reader-symbol-ns x))
       (loop [j 0] (if (< j (form-count ps)) (if (mx-sym-named? (form-nth ps j) (reader-symbol-name x)) true (recur (+ j 1))) false))))
(defn mx-dl-core? [x nm]
  (and (reader-symbol? x) (= (reader-symbol-name x) nm)
       (or (nil? (reader-symbol-ns x)) (= (reader-symbol-ns x) "clojure.core"))))
(defn mx-dl-items [x ps from]                     ;; the folded values of x's elements from `from`, an accumulator, else nil
  (loop [j from a (reader-accum-new)]
    (if (< j (form-count x))
      (let [v (mx-dl-fold (form-nth x j) ps)]
        (if (nil? v) nil (recur (+ j 1) (reader-accum-push a (form-nth v 0)))))
      a)))
(defn mx-dl-spread [x ps from]                    ;; concat's args: each folds to a seq form, their elements in order
  (loop [j from a (reader-accum-new)]
    (if (< j (form-count x))
      (let [v (mx-dl-fold (form-nth x j) ps)
            c (if (nil? v) nil (form-nth v 0))]
        (if (or (nil? c) (not (or (form-list? c) (form-vector? c))))
          nil
          (recur (+ j 1) (mx-acc-onto a c 0 (form-count c)))))
      a)))
(defn mx-dl-fold [x ps]
  (cond
    (mx-dl-param? x ps) (mx-args1 x)
    (or (reader-symbol? x) (form-vector? x) (form-map? x) (form-set? x)) nil
    (not (form-list? x)) (mx-args1 x)                                     ;; a literal
    (= 0 (form-count x)) (mx-args1 x)
    (mx-sym-named? (form-nth x 0) "quote") (mx-args1 (form-nth x 1))
    (mx-dl-core? (form-nth x 0) "list") (let [a (mx-dl-items x ps 1)] (if (nil? a) nil (mx-args1 (make-list a))))
    (mx-dl-core? (form-nth x 0) "seq") (mx-dl-fold (form-nth x 1) ps)
    (mx-dl-core? (form-nth x 0) "concat") (let [a (mx-dl-spread x ps 1)] (if (nil? a) nil (mx-args1 (make-list a))))
    (mx-dl-core? (form-nth x 0) "vec")
      (let [v (mx-dl-fold (form-nth x 1) ps)] (if (nil? v) nil (mx-args1 (make-vector (mx-acc-from (form-nth v 0) 0 (form-count (form-nth v 0)))))))
    (mx-dl-core? (form-nth x 0) "set")
      (let [v (mx-dl-fold (form-nth x 1) ps)] (if (nil? v) nil (mx-args1 (vs.reader-host/makeSet (mx-acc-from (form-nth v 0) 0 (form-count (form-nth v 0)))))))
    (and (mx-dl-core? (form-nth x 0) "apply") (mx-dl-core? (form-nth x 1) "hash-map"))
      (let [v (mx-dl-fold (form-nth x 2) ps)] (if (nil? v) nil (mx-args1 (reader-map (mx-acc-from (form-nth v 0) 0 (form-count (form-nth v 0)))))))
    :else nil))
(defn mx-macroexpand1 [f ns]                      ;; f expanded once, or nil when f is no macro call
  (if (and (form-list? f) (> (form-count f) 0) (reader-symbol? (form-nth f 0)))
    (let [h (form-nth f 0)
          um (mx-macro-for-head h ns)
          nm (reader-symbol-name h)]
      (cond
        um (mx-expand um f nil ns)
        (and (= nm "defmacro") (or (nil? (reader-symbol-ns h)) (mx-core-ns? (reader-symbol-ns h) ns)))
          (mx-defmacro-expansion f)
        (and (or (nil? (reader-symbol-ns h)) (mx-core-ns? (reader-symbol-ns h) ns))
             (not (nil? (lookup-macro nm))) (vs.macros/builtin-macro-form? nm f))
          (apply-macro nm f)
        :else nil))
    nil))
(defn mx-macroexpand [f full? ns]
  (let [r (mx-macroexpand1 f ns)]
    (cond (nil? r) f
          full? (mx-macroexpand r true ns)
          :else r)))
;; `(macroexpand-1 'form)` / `(macroexpand 'form)` of a quoted constant, folded where it is compiled into the quoted
;; expansion (UP1 D2): the form is a constant, so its expansion is one too. A form that is no macro call is itself, as
;; Clojure's macroexpand answers. nil when the call is not this shape (a non-constant argument stays the call it is).
(defn mx-fold-macroexpand [form scope ns]
  (let [h (form-nth form 0)
        nm (reader-symbol-name h)]
    (if (and (= (form-count form) 2)
             (or (= nm "macroexpand-1") (= nm "macroexpand"))
             (if (nil? (reader-symbol-ns h)) (not (local-head? nm scope)) (mx-core-ns? (reader-symbol-ns h) ns)))
      (let [q (form-nth form 1)]
        (if (and (form-list? q) (= (form-count q) 2) (mx-sym-named? (form-nth q 0) "quote"))
          (let [x (sq-normalize (form-nth q 1) ns)
                r (mx-macroexpand x (= nm "macroexpand") ns)
                dk (mx-fold-defn-kind x ns)]
            (if (and (not (nil? dk)) (form-list? r) (> (form-count r) 2) (mx-sym-named? (form-nth r 0) "def")
                     (reader-symbol? (form-nth r 1)))
              (mx-fold-defn-named x r (= dk "defn-"))
              (make-list (accumulator-2 (vs.reader-host/sym "quote" nil) r))))
          nil))
      nil)))
;; a quoted (defn …) / (defn- …) folded: Clojure's defn expansion names its def with the defn's metadata — :arglists
;; (quote ([x])), :doc, the attr-maps, :private — kept UNEVALUATED, as macroexpand-1 answers it (c0293). A symbol's
;; reader metadata is keyed by its text (quote-meta-wrap), so a quoted constant cannot carry it for one symbol: the fold
;; answers the expansion built at run time, `(list* 'def (with-meta 'name (merge '{…} …)) '(…))` — the REPL's
;; defn-named (vs.repl.session) does the same with-meta. MEASURED before (shipped 690665cd, up1_compiler_macro_test):
;; (:arglists (meta (second (macroexpand-1 '(defn aq1 [x] (+ x 1)))))) → nil, want (quote ([x]))
(defn mx-fold-defn-kind [x ns]  ;; "defn" / "defn-" when x is a core defn / defn- call, else nil
  (if (and (form-list? x) (> (form-count x) 2) (reader-symbol? (form-nth x 0)))
    (let [h (form-nth x 0)
          hn (reader-symbol-name h)]
      (if (and (or (= hn "defn") (= hn "defn-"))
               (or (nil? (reader-symbol-ns h)) (mx-core-ns? (reader-symbol-ns h) ns)))
        hn
        nil))
    nil))
(defn mx-fold-defn-named [x r private?]
  (let [mf (defn-meta-form x private?)   ;; (clojure.core/merge {:arglists (quote …)} …): each map quoted, as data
        qm (loop [i 1 a (accumulator-1 (vs.reader-host/sym "merge" "clojure.core"))]
             (if (< i (form-count mf))
               (recur (+ i 1) (reader-accum-push a (make-list (accumulator-2 (vs.reader-host/sym "quote" nil) (form-nth mf i)))))
               a))]
    (make-list (accumulator-4 (vs.reader-host/sym "list*" "clojure.core")
                              (make-list (accumulator-2 (vs.reader-host/sym "quote" nil) (form-nth r 0)))
                              (make-list (accumulator-3 (vs.reader-host/sym "with-meta" "clojure.core")
                                                        (make-list (accumulator-2 (vs.reader-host/sym "quote" nil) (form-nth r 1)))
                                                        (make-list qm)))
                              (make-list (accumulator-2 (vs.reader-host/sym "quote" nil) (mx-list-from r 2)))))))

;; ══ SYNTAX-QUOTE, as Clojure's reader expands it (UP1 D3) ════════════════════════════════════════════════════════
;; `x expands to the form that builds x: a symbol to (quote <resolved>) — a special form or & bare, foo# a gensym shared
;; by the whole template (foo__<n>__auto__), Foo. Foo's class and the dot, .m bare, a.b.C bare, a #(…) param (%1 …)
;; bare as the reader's own gensyms are, a name this namespace defines or refers, then a core name (clojure.core/…),
;; then a class this namespace imports (its fqcn), else this namespace's — an alias resolved; ~x to x; a list, vector,
;; map or set template to the code that builds it, ~@x splicing x's elements; a keyword, string, number or char to
;; itself; nil and booleans quoted. A nested template is expanded inner first, with its own gensyms, and the outer one
;; then expands that expansion (Clojure's reader reads the inner backtick first). `sq-expand`'s scope, when given, keeps
;; a local of the analysis bare (this analyzer's posture for a template in code, unchanged); the reader-level
;; expansions (sq-normalize: a macro body, a macro call's &form, quoted data) pass none.
(defn sq-special? [n]
  (or (= n "def") (= n "loop*") (= n "recur") (= n "if") (= n "case*") (= n "let*") (= n "letfn*") (= n "do")
      (= n "fn*") (= n "quote") (= n "var") (= n "import*") (= n ".") (= n "set!") (= n "deftype*") (= n "reify*")
      (= n "try") (= n "throw") (= n "monitor-enter") (= n "monitor-exit") (= n "catch") (= n "finally") (= n "new")
      (= n "&") (= n "js*")))
;; clojure.core's macros the analyzer reads as special forms or does not expand by name, which a template still
;; qualifies to clojure.core (`defmacro, `fn, `let …)
(defn sq-core-macro? [n]
  (or (= n "fn") (= n "let") (= n "loop") (= n "letfn") (= n "ns") (= n "defmacro") (= n "deftype") (= n "defprotocol")
      (= n "extend-type") (= n "reify") (= n "definterface") (= n "proxy") (= n "locking") (= n "dosync") (= n "io!")
      (= n "while") (= n "memfn") (= n "..") (= n "with-redefs") (= n "with-bindings") (= n "with-in-str")
      (= n "refer-clojure") (= n "import") (= n "gen-class") (= n "defstruct") (= n "definline") (= n "unquote")
      (= n "unquote-splicing")))
(defn sq-core? [n] (or (core-var? n) (not (nil? (lookup-macro n))) (special-form-name? n) (sq-core-macro? n)))
(defn sq-split-qualified [q]                      ;; "a.b/c" -> the symbol a.b/c
  (let [i (str-last-slash q)]
    (if (> i 0) (vs.reader-host/sym (substring-from q (+ i 1)) (subs q 0 i)) (vs.reader-host/sym q nil))))
(defn sq-dotted? [n]                              ;; a.b.C — a dot past the first char
  (let [k (string-length n)]
    (loop [i 1] (if (< i k) (if (string-starts-with? (substring-from n i) ".") true (recur (+ i 1))) false))))
(defn sq-qualify [n ns]                           ;; an unqualified name, as Compiler.resolveSymbol resolves it
  (cond
    (vs.analyzer-scope/nsc-defs-has? ns n) (vs.reader-host/sym n (vs.analyzer-scope/nsc-name ns))
    (not (nil? (vs.analyzer-scope/nsc-resolve-refer ns n))) (sq-split-qualified (vs.analyzer-scope/nsc-resolve-refer ns n))
    (and (sq-core? n) (vs.analyzer-scope/nsc-core-referred? ns n)) (vs.reader-host/sym n "clojure.core")
    :else (let [cls (java-class-symbol ns n)]
            (if (nil? cls) (vs.reader-host/sym n (vs.analyzer-scope/nsc-name ns)) (vs.reader-host/sym cls nil)))))
(defn sq-gensym [n gs]                            ;; foo# -> the template's gensym for it, minted on its first use
  (let [k (form-count gs)
        hit (loop [i 0] (if (< i k) (if (= (form-nth gs i) n) (form-nth gs (+ i 1)) (recur (+ i 2))) nil))]
    (if (nil? hit)
      (let [s (vs.reader-host/sym (str (subs n 0 (- (string-length n) 1)) "__" (mx-next-n) "__auto__") nil)]
        (reader-accum-push (reader-accum-push gs n) s)
        s)
      hit)))
(defn sq-symbol [sym scope ns gs]
  (let [n (reader-symbol-name sym) sn (reader-symbol-ns sym) k (string-length n)]
    (cond
      (not (nil? sn)) (let [a (vs.analyzer-scope/nsc-resolve-alias ns sn)] (if (nil? a) sym (vs.reader-host/sym n a)))
      (sq-special? n) sym
      (and (> k 1) (string-ends-with? n "#")) (sq-gensym n gs)
      (string-starts-with? n "%") sym                  ;; a #(…) param (%, %1 …, %&): Clojure's reader gensyms them
      (and (not (nil? scope)) (not (nil? (scope-local scope n)))) sym
      (string-starts-with? n ".") sym
      (and (> k 1) (string-ends-with? n "."))
        (let [c (subs n 0 (- k 1)) cls (java-class-symbol ns c)]
          (vs.reader-host/sym (str (if (nil? cls) (reader-symbol-name (sq-qualify c ns)) cls) ".") nil))
      (sq-dotted? n) sym
      :else (sq-qualify n ns))))
;; the reader's ` ~ ~@: (clojure.core/<nm> x) (reader.vs reader-wrap-core). A bare (unquote x) is a call, as in Clojure.
(defn sq-marker? [x nm]
  (and (form-list? x) (= (form-count x) 2) (reader-symbol? (form-nth x 0))
       (= (reader-symbol-name (form-nth x 0)) nm) (= (reader-symbol-ns (form-nth x 0)) "clojure.core")))
(defn sq-unquote? [x] (sq-marker? x "unquote"))
(defn sq-splice? [x] (sq-marker? x "unquote-splicing"))
(defn sq-nested? [x] (sq-marker? x "syntax-quote"))
(defn sq-parts [f scope ns gs]                    ;; Clojure's sqExpandList: (list <x>) per element, a splice its form
  (let [n (form-count f)]
    (loop [i 0 a (reader-accum-new)]
      (if (< i n)
        (let [x (form-nth f i)]
          (recur (+ i 1) (reader-accum-push a (if (sq-splice? x)
                                                  (form-nth x 1)
                                                  (make-list (accumulator-2 (vs.reader-host/sym "list" "clojure.core") (sq-expand x scope ns gs)))))))
        a))))
(defn sq-concat [f scope ns gs]                   ;; (seq (concat part…)): LispReader.syntaxQuote's own form
  (make-list (accumulator-2 (vs.reader-host/sym "seq" "clojure.core")
    (make-list (mx-acc-onto (accumulator-1 (vs.reader-host/sym "concat" "clojure.core")) (make-list (sq-parts f scope ns gs)) 0 (form-count f))))))
;; a syntax-quote template's def names, interned as the template is processed
;; (sq-intern!, called from sq-expand): Clojure's syntax-quote interns the name
;; of a def form inside the template, so the var exists — unbound — when the
;; macro the template belongs to runs, and a resolve in the macro body finds
;; it (UP1 compiler/macro lane, c0174). An unquote's contents are not template:
;; sq-expand never recurses into them, so no name is interned from there.
(defn sq-def-name [form]
  (if (and (form-list? form) (>= (form-count form) 2)
           (reader-symbol? (form-nth form 0))
           (= (reader-symbol-name (form-nth form 0)) "def")
           (or (nil? (reader-symbol-ns (form-nth form 0)))
               (= (reader-symbol-ns (form-nth form 0)) "clojure.core"))
           (reader-symbol? (form-nth form 1)))
    (reader-symbol-name (form-nth form 1))
    nil))
(defn sq-intern! [form ns]
  (let [dn (sq-def-name form)]
    (if (or (nil? dn) (nil? ns))
      nil
      (mx-intern! (str (vs.analyzer-scope/nsc-name ns) "/" dn)))))

(defn sq-expand [form scope ns gs]
  (do (sq-intern! form ns)
      (cond
    (sq-unquote? form) (form-nth form 1)
    (sq-splice? form) (mx-err "splice not in list")
    (sq-nested? form) (sq-expand (sq-expand (form-nth form 1) scope ns (reader-accum-new)) scope ns gs)
    (reader-symbol? form) (make-list (accumulator-2 (vs.reader-host/sym "quote" nil) (sq-symbol form scope ns gs)))
    ;; THE COLLECTIONS, AS CLOJURE'S READER WRITES THEM (LispReader.SyntaxQuoteReader.syntaxQuote, 1.12.0 :1089-1117; the
    ;; macro lane, 2026-11-17): a list is `(seq (concat part…))` — every element its own `(list x)` part, a splice its
    ;; form (sqExpandList) — and never a `(list …)` call, so its value is a seq as Clojure's is; a vector `(apply vector
    ;; (seq (concat …)))`, a set `(apply hash-set (seq (concat …)))`, a map `(apply hash-map (seq (concat …)))` over its
    ;; keys and values in order; the empty list `(list)`. MEASURED before (specs/macro/sem/sq1.vs against JVM Clojure
    ;; 1.12.0, dev image ae8b9e05): '`(foo ~x ~@ys) read `(seq (apply concat (list (list 'ns/foo) (list x) ys)))`, a
    ;; spliceless list `(list …)`, a vector `(vec …)`, a set `(set (list …))`, a map a map literal.
    (form-list? form)
      (if (= 0 (form-count form))
        (make-list (accumulator-1 (vs.reader-host/sym "list" "clojure.core")))
        (sq-concat form scope ns gs))
    (form-vector? form)
      (make-list (accumulator-3 (vs.reader-host/sym "apply" "clojure.core") (vs.reader-host/sym "vector" "clojure.core") (sq-concat form scope ns gs)))
    (form-set? form)
      (make-list (accumulator-3 (vs.reader-host/sym "apply" "clojure.core") (vs.reader-host/sym "hash-set" "clojure.core") (sq-concat form scope ns gs)))
    (form-map? form)
      (make-list (accumulator-3 (vs.reader-host/sym "apply" "clojure.core") (vs.reader-host/sym "hash-map" "clojure.core") (sq-concat form scope ns gs)))
    (or (string-form? form) (keyword-form? form) (__vs-isNumberForm form) (vs.core/rt-char? form)) form
    :else (make-list (accumulator-2 (vs.reader-host/sym "quote" nil) form)))))
;; does x hold a syntax-quote anywhere (so sq-normalize has something to expand)
(defn sq-has? [x]
  (cond
    (sq-nested? x) true
    (or (form-list? x) (form-vector? x) (form-map? x) (form-set? x))
      (let [n (form-count x)] (loop [i 0] (if (< i n) (if (sq-has? (form-nth x i)) true (recur (+ i 1))) false)))
    :else false))
;; x with every (syntax-quote t) in it replaced by t's expansion — Clojure's reader, which has expanded every backtick
;; before a macro, a quote or the compiler sees the form; a form holding none is x itself, metadata and all
(defn sq-normalize [x ns]
  (cond
    (not (sq-has? x)) x
    (sq-nested? x) (sq-expand (form-nth x 1) nil ns (reader-accum-new))
    (form-list? x) (make-list (sq-normalize-acc x ns))
    (form-vector? x) (make-vector (sq-normalize-acc x ns))
    (form-map? x) (reader-map (sq-normalize-acc x ns))
    :else (vs.reader-host/makeSet (sq-normalize-acc x ns))))
(defn sq-normalize-acc [x ns]
  (let [n (form-count x)]
    (loop [i 0 a (reader-accum-new)] (if (< i n) (recur (+ i 1) (reader-accum-push a (sq-normalize (form-nth x i) ns))) a))))

;; ── TOP-LEVEL require · use · refer · alias · in-ns (UP1 C2; the operator's ruling of 2026-10-06: top-level require
;; fully, in every artifact) ──
;; Clojure runs a file's top-level forms in order as it compiles them, so a `(require '[clojure.string :as str])` there
;; is in force for every form after it, as an ns form's (:require …) clause is. A static unit — the compile driver's opts
;; (boot.wat $dopts0, allowUnresolved; never the REPL's, which calls these as functions at run time and loads from
;; source: vs.repl.session r-require / r-in-ns) — has no compiler at run time to load with, so each form is compiled as
;; Clojure's compiler would have run it:
;; - at the top level (the unit's root scope: a top-level `do`'s forms are top-level forms, Clojure's own unrolling; a
;;   fn body, a let, a try is not — `(defn f [] (require '[clojure.set :as s]) …)` aliases nothing, c5768-c5770) its
;;   effect is the threaded NsContext's: `:as` / `:as-alias` an alias, `:refer [n …]` / `:refer :all` refers, `use`
;;   and `refer` the namespace's publics (kept to :only, without :exclude), `alias` an alias, `in-ns` the driver's
;;   re-threading (vs.analyzer-scope/parse-ns-form answers x's context for `(in-ns 'x)`);
;; - wherever it stands, its value is what running it answers: nil (in-ns: the namespace), or the exception Clojure's
;;   raises — a namespace that is neither carried by the core (clojure.string · clojure.set · clojure.walk ·
;;   clojure.edn, family LIBS), nor the language's (vs. java. javax.: the link and the launcher's libraries serve them),
;;   nor made by the unit (its ns form or in-ns ran first; a source the launcher composed in front of the file — the
;;   launcher reads top-level requires as it reads the ns form's — is one): FileNotFoundException "Could not locate
;;   a/b__init.class, a/b.clj or a/b.cljc on classpath."; an alias already naming another namespace: IllegalStateException
;;   "Alias a already exists in namespace n, aliasing m" (Namespace.addAlias, c5771); `alias` of no namespace: Exception
;;   "No namespace: x found" (the-ns), `refer`'s: Exception "No namespace: x" (find-ns); a `:refer` / `:only` name the
;;   namespace has no public of: IllegalAccessError "<name> does not exist" (refer's check, c3741 c3744). A spec
;;   computed at run time needs the REPL: UnsupportedOperationException. `(refer-clojure …)` is nil: clojure.core is
;;   referred whole, and its filters are not read, as the ns form's :refer-clojure clause is not (c4428; UP1 D1).
;; MEASURED before (BASE 506af2747): every such form was a call to an unserved name — `RUN-TRIP form <k> require` — and
;; the alias never existed, so `(s/upper-case "ab")` after it tripped too (164 :common rows red).
(defn ns-op-name [head scope ns]
  (if (and (reader-symbol? head)
           (or (nil? (reader-symbol-ns head)) (= (reader-symbol-ns head) "clojure.core")))
    (let [nm (reader-symbol-name head)]
      (if (and (or (= nm "require") (= nm "use") (= nm "refer") (= nm "alias") (= nm "in-ns") (= nm "refer-clojure"))
               (nil? (scope-local scope nm))
               (not (vs.analyzer-scope/nsc-defs-has? ns nm)))
        nm
        nil))
    nil))
;; THE LOAD NAMESPACE (UP1 finish unit 4): a static unit's top-level ns / in-ns / require / use / alias also tells vs.core
;; the namespace its load is in and that namespace's aliases — (vs.core/prog-h-ns-load! "<ns>" "a t a t …") — so what
;; reads *ns* at run time (read-string's syntax-quote and ::k, resolve) reads it as Clojure's, whose load binds *ns*.
;; The language's own namespaces (vs.*) are left alone.
(defn ns-load-form [nm ctx]
  (if (string-starts-with? nm "vs.")
    nil
    (make-list (accumulator-6 (vs.reader-host/sym "prog-h-ns-load!" "vs.core") nm   ;; six items: the head and prog-h-ns-load!'s five args (f572563f2 wrote accumulator-5 — "Wrong number of args (6)" on every ns form; binding-door lane, 2026-10-24)
                              (if (nil? ctx) "" (vs.analyzer-scope/nsc-aliases-text ctx))
                              (if (nil? ctx) "" (vs.analyzer-scope/nsc-excludes-text ctx))
                              (if (nil? ctx) "" (vs.analyzer-scope/nsc-refers-text ctx))
                              (if (nil? ctx) "" (vs.analyzer-scope/nsc-onlys-text ctx))))))
;; the lib names one require / use spec names: a symbol, a vector headed by a symbol, or a prefix
;; list (whose sub-specs resolve under the prefix) — read at analysis time from the spec alone
(defn ns-op-spec-names [x]
  (cond
    (reader-symbol? x) [(vs.analyzer-scope/ns-qual-name x)]
    (and (form-vector? x) (> (form-count x) 0) (reader-symbol? (form-nth x 0)))
      [(vs.analyzer-scope/ns-qual-name (form-nth x 0))]
    (and (form-list? x) (> (form-count x) 0) (reader-symbol? (form-nth x 0)))
      (let [p (vs.analyzer-scope/ns-qual-name (form-nth x 0))
            n (form-count x)]
        (loop [i 1 out []]
          (if (>= i n)
            out
            (let [e (form-nth x i)]
              (recur (+ i 1)
                     (cond (reader-symbol? e) (conj out (str p "." (reader-symbol-name e)))
                           (and (form-vector? e) (> (form-count e) 0) (reader-symbol? (form-nth e 0)))
                             (conj out (str p "." (reader-symbol-name (form-nth e 0))))
                           :else out))))))
    :else []))

;; the lib names a top-level (require …) / (use …) form's quoted specs name, in order
(defn ns-op-lib-names [form]
  (let [n (form-count form)]
    (loop [i 1
           out []]
      (if (>= i n)
        out
        (let [f (form-nth form i)]
          (if (reader-keyword? f)
            (recur (+ i 1) out)
            (let [x (vs.analyzer-scope/quoted-form f)]
              (if (nil? x)
                (recur (+ i 1) out)
                (let [names (ns-op-spec-names x)
                      m (count names)]
                  (recur (+ i 1)
                         (loop [j 0
                                o out]
                           (if (< j m) (recur (+ j 1) (conj o (nth names j))) o))))))))))))

;; (vs.core/prog-h-ns-load-libs! "a b c …") — the run-time registration of the namespaces a
;; top-level require / use (or an ns form's clause) loaded, so find-ns / the-ns answer them
;; (UP1 ns-reflection unit: c2331)
(defn ns-libs-form [names]
  (make-list (accumulator-2 (vs.reader-host/sym "prog-h-ns-load-libs!" "vs.core")
                            (loop [i 0 out ""]
                              (if (< i (count names))
                                (recur (+ i 1) (str out (if (= out "") "" " ") (nth names i)))
                                out)))))

;; the lib names an ns form's :require / :use clauses name, in clause order (:use takes symbol
;; and vector specs, as parse-use reads them; :require takes vector specs, as parse-require does)
(defn ns-form-lib-names [form]
  (let [len (form-count form)]
    (loop [i 2 out []]
      (if (>= i len)
        out
        (let [clause (form-nth form i)]
          (if (and (form-list? clause) (> (form-count clause) 0) (reader-keyword? (form-nth clause 0)))
            (let [hn (.-name (form-nth clause 0))
                  clen (form-count clause)]
              (recur (+ i 1)
                     (cond
                       (= hn "use")
                         (loop [j 1 out2 out]
                           (if (< j clen)
                             (let [spec (form-nth clause j)]
                               (recur (+ j 1)
                                      (cond (reader-symbol? spec) (conj out2 (vs.analyzer-scope/ns-qual-name spec))
                                            (and (form-vector? spec) (> (form-count spec) 0) (reader-symbol? (form-nth spec 0)))
                                              (conj out2 (vs.analyzer-scope/ns-qual-name (form-nth spec 0)))
                                            :else out2)))
                             out2))
                       (= hn "require")
                         (loop [j 1 out2 out]
                           (if (< j clen)
                             (let [spec (form-nth clause j)]
                               (recur (+ j 1)
                                      (if (and (form-vector? spec) (> (form-count spec) 0) (reader-symbol? (form-nth spec 0)))
                                        (conj out2 (vs.analyzer-scope/ns-qual-name (form-nth spec 0)))
                                        out2)))
                             out2))
                       :else out)))
            (recur (+ i 1) out)))))))

;; the names of a vector form of symbols, as "a b c …" text ("" for none / not a vector)
(defn ns-names-text [v]
  (if (form-vector? v)
    (let [n (form-count v)]
      (loop [i 0 out ""]
        (if (< i n)
          (recur (+ i 1) (let [e (form-nth v i)]
                           (if (reader-symbol? e)
                             (str out (if (= out "") "" " ") (reader-symbol-name e))
                             out)))
          out)))
    ""))

;; one :use / wholesale-refer spec's run-time refer op, (vs.core/prog-h-use! …), or nil when the
;; target is a carried namespace (its publics were referred at compile time — the run-time db
;; never sees its interns) or clojure.core (UP1 ns-reflection unit: c2327 c2328)
(defn ns-use-op-form [cur spec]
  (let [tgt (cond (reader-symbol? spec) (vs.analyzer-scope/ns-qual-name spec)
                  (and (form-vector? spec) (> (form-count spec) 0) (reader-symbol? (form-nth spec 0)))
                    (vs.analyzer-scope/ns-qual-name (form-nth spec 0))
                  :else nil)]
    (if (or (nil? tgt) (= tgt "clojure.core") (not (nil? (vs.analyzer-scope/carried-publics tgt))))
      nil
      (make-list (accumulator-5 (vs.reader-host/sym "prog-h-use!" "vs.core") cur tgt
                                (if (form-vector? spec) (ns-names-text (vs.analyzer-scope/spec-opt spec "only")) "")
                                (if (form-vector? spec) (ns-names-text (vs.analyzer-scope/spec-opt spec "exclude")) ""))))))

;; the run-time refer ops an ns form's wholesale clauses need — its :use specs and its
;; :require specs with :refer :all — in clause order (UP1 ns-reflection unit: Family B)
(defn ns-form-use-ops [form cur]
  (let [len (form-count form)]
    (loop [i 2 out []]
      (if (>= i len)
        out
        (let [clause (form-nth form i)]
          (if (and (form-list? clause) (> (form-count clause) 0) (reader-keyword? (form-nth clause 0)))
            (let [hn (.-name (form-nth clause 0))
                  clen (form-count clause)]
              (recur (+ i 1)
                     (cond
                       (= hn "use")
                         (loop [j 1 out2 out]
                           (if (< j clen)
                             (let [op (ns-use-op-form cur (form-nth clause j))]
                               (recur (+ j 1) (if (nil? op) out2 (conj out2 op))))
                             out2))
                       (= hn "require")
                         (loop [j 1 out2 out]
                           (if (< j clen)
                             (let [spec (form-nth clause j)
                                   r (if (form-vector? spec) (vs.analyzer-scope/spec-opt spec "refer") nil)
                                   op (if (and (reader-keyword? r) (= (.-name r) "all"))
                                        (ns-use-op-form cur spec)
                                        nil)]
                               (recur (+ j 1) (if (nil? op) out2 (conj out2 op))))
                             out2))
                       :else out)))
            (recur (+ i 1) out)))))))

(defn ns-op-with-load [op form scope ns]
  (let [f (ns-op-form op form scope ns)]
    (if (not (nil? (vs.analyzer-scope/sc-parent scope)))
      f
      (cond
        (= op "in-ns")
        (let [q1 (if (> (form-count form) 1)
                   (vs.analyzer-scope/quoted-form (form-nth form 1))
                   nil)]
          (if (reader-symbol? q1)
            (let [nm (vs.analyzer-scope/ns-qual-name q1)]
              (make-list (accumulator-3 (reader-symbol "do")
                                        (ns-load-form nm
                                                      (vs.analyzer-scope/nsc-registered nm))
                                        f)))
            f))
        ;; refer joins this family (UP1 ns-reflection unit: c3711): its mappings are recorded in
        ;; the ns ctx by ns-op-form, and the mark snapshots them into the run-time reflection db
        ;; exactly as require / use / alias already do
        (or (= op "require") (= op "use") (= op "refer"))
        (let [libs (if (= op "refer") [] (ns-op-lib-names form))]
          (if (= 0 (count libs))
            (make-list (accumulator-3 (reader-symbol "do") f
                                      (ns-load-form (vs.analyzer-scope/nsc-name ns)
                                                    ns)))
            (make-list (accumulator-4 (reader-symbol "do") f
                                      (ns-load-form (vs.analyzer-scope/nsc-name ns)
                                                    ns)
                                      (ns-libs-form libs)))))
        (= op "alias")
        (make-list (accumulator-3 (reader-symbol "do") f
                                  (ns-load-form (vs.analyzer-scope/nsc-name ns)
                                                ns)))
        :else f))))
;; `mmap` and `wasi` are no aliases: they are the program-runtime's two one-segment arm families, the program legs
;; prog:mmap/<op>/<n> and prog:wasi/<op>/<n> (program-runtime.wat MMAP ARMS and the WASI arms), which a program calls by
;; that prefix — (mmap/i32 a) … (mmap/cas-i32! a e d) to read and write a host-mapped window (vs.mmap's ns docstring),
;; (wasi/fd-read 0 65536), (wasi/path-read p) … for its I/O. MEASURED before (the six-lane mega-merge's bake): a user
;; namespace calling them raised "No such namespace: mmap" / "… wasi" — vs/test/vs/eve_disk_test.vs walled at its first
;; (mmap/reserve! …), and the aegis broker program (aegis.broker.main's read-request-line) answered every request 500
;; "No such namespace: wasi". The dotted families (prog:vs.core/…, prog:clojure.string/…) never reach this test
(defn unknown-alias? [a ns]
  (and (not (str-has-dot? a))
       (opt-allow-unresolved-ns? ns)
       (nil? (vs.analyzer-scope/nsc-resolve-alias ns a))
       (nil? (vs-foreign-mod ns a))                          ;; a :require-wasm / :require-wit module's alias
       (not (ns-loaded? a))
       (not (or (= a "mmap") (= a "wasi")))                  ;; the program-runtime's arm families (above)
       (not (= a (vs.analyzer-scope/nsc-name ns)))
       (not (vs.analyzer-scope/nsc-defs-has? ns (str a "--vs-new")))
       (nil? (java-class-symbol ns a))
       (not (cljs-lowering? ns))))
;; a user namespace only (user-def-meta?): the language's own libraries — the java.* / clojure.* shims among them — call
;; host modules by a namespace no ns form names (java/io/File.vs's wasi/path-filestat). MEASURED (UP1 finish, the b10
;; builder): with only vs. excluded, the shim's probe of wasi/path-filestat raised "No such namespace: wasi", and c0342
;; (an output stream on a file URL), green at BASE, went red
(defn opt-allow-unresolved-ns? [ns] (user-def-meta? ns))
(defn str-has-dot? [s]
  (let [n (string-length s)] (loop [i 0] (if (< i n) (if (= (subs s i (+ i 1)) ".") true (recur (+ i 1))) false))))
(defn ns-loaded? [nm]
  (or (= nm "clojure.core") (= nm "user") (not (nil? (vs.analyzer-scope/carried-publics nm)))
      (string-starts-with? nm "vs.") (string-starts-with? nm "java.") (string-starts-with? nm "javax.")
      (not (nil? (vs.analyzer-scope/nsc-registered nm)))))
;; (throw (vs.core/prog-h-throwable "<class>" "<message>")) — a raise of the JDK's class (UP1 A3's model)
(defn ns-op-throw [cls msg]
  (make-list (accumulator-2 (reader-symbol "throw")
                            (make-list (accumulator-3 (vs.reader-host/sym "prog-h-throwable" "vs.core") cls msg)))))
;; the raise a namespace with no source meets: its classpath name a/b_c for a.b-c, the name Clojure's loader looks for
(defn ns-op-unlocated [nm]
  (let [n (string-length nm)
        p (loop [i 0 out ""]
            (if (>= i n)
              out
              (let [c (subs nm i (+ i 1))]
                (recur (+ i 1) (str out (cond (= c ".") "/" (= c "-") "_" :else c))))))]
    (ns-op-throw "java.io.FileNotFoundException" (str "Could not locate " p "__init.class, " p ".clj or " p ".cljc on classpath."))))
;; the raise an alias a -> nm meets in ns, or nil (none yet, or the same namespace already); at the top level the alias
;; is made
(defn ns-op-alias! [ns a nm top?]
  (let [cur (vs.analyzer-scope/nsc-resolve-alias ns a)]
    (if (and (not (nil? cur)) (not (= cur nm)))
      (ns-op-throw "java.lang.IllegalStateException"
                   (str "Alias " a " already exists in namespace " (vs.analyzer-scope/nsc-name ns) ", aliasing " cur))
      (do (if top? (vs.analyzer-scope/nsc-add-alias! ns a nm) nil) nil))))
;; one lib of a require / use, spec its vector (nil for a bare symbol): its raise, else nil — and at the top level its
;; alias and refers
(defn ns-op-lib [op nm spec ns top?]
  (let [as (if spec (vs.analyzer-scope/spec-opt spec "as") nil)
        as-alias (if spec (vs.analyzer-scope/spec-opt spec "as-alias") nil)]
    (if (and (nil? as-alias) (not (ns-loaded? nm)))
      (ns-op-unlocated nm)                                   ;; :as-alias loads nothing (Clojure 1.11)
      (let [r1 (if (reader-symbol? as) (ns-op-alias! ns (reader-symbol-name as) nm top?) nil)
            r2 (if (and (nil? r1) (reader-symbol? as-alias)) (ns-op-alias! ns (reader-symbol-name as-alias) nm top?) nil)]
        (if (not (nil? r1))
          r1
          (if (not (nil? r2))
            r2
            (let [r (if spec (vs.analyzer-scope/spec-opt spec "refer") nil)
                  all? (if (reader-keyword? r) (= (.-name r) "all") false)
                  names (cond (= op "use") (if spec (vs.analyzer-scope/name-list (vs.analyzer-scope/spec-opt spec "only")) 0)
                              all? 0
                              :else (vs.analyzer-scope/name-list r))
                  miss (vs.analyzer-scope/nsc-missing-public nm names)]
              (if (not (nil? miss))
                (ns-op-throw "java.lang.IllegalAccessError" (str miss " does not exist"))
                (do (if top?
                      (cond
                        (= op "use")
                          (vs.analyzer-scope/nsc-refer-ns! ns nm names
                            (if spec (vs.analyzer-scope/name-list (vs.analyzer-scope/spec-opt spec "exclude")) 0))
                        all? (vs.analyzer-scope/nsc-refer-ns! ns nm 0 0)
                        spec (vs.analyzer-scope/register-refers ns nm names)
                        :else nil)
                      nil)
                    nil)))))))))
;; one spec of a require / use (its quote taken off): a symbol, a vector, or a prefix list (prefix lib-or-vector …)
(defn ns-op-spec [op x ns top?]
  (cond
    (reader-symbol? x) (ns-op-lib op (vs.analyzer-scope/ns-qual-name x) nil ns top?)
    (and (form-vector? x) (> (form-count x) 0) (reader-symbol? (form-nth x 0)))
      (ns-op-lib op (vs.analyzer-scope/ns-qual-name (form-nth x 0)) x ns top?)
    (and (form-list? x) (> (form-count x) 0) (reader-symbol? (form-nth x 0)))
      (let [p (vs.analyzer-scope/ns-qual-name (form-nth x 0))
            n (form-count x)]
        (loop [i 1]
          (if (>= i n)
            nil
            (let [e (form-nth x i)
                  r (cond (reader-symbol? e) (ns-op-lib op (str p "." (reader-symbol-name e)) nil ns top?)
                          (and (form-vector? e) (> (form-count e) 0) (reader-symbol? (form-nth e 0)))
                            (ns-op-lib op (str p "." (reader-symbol-name (form-nth e 0))) e ns top?)
                          :else nil)]
              (if (nil? r) (recur (+ i 1)) r)))))
    :else (ns-op-throw "java.lang.Exception" (str "Unsupported " op " spec"))))
;; (require spec … flag …) / (use …): each spec in order, the first raise met; the keyword flags (:reload :reload-all
;; :verbose) change nothing here
(defn ns-op-require [op form ns top?]
  (let [n (form-count form)]
    (if top? (vs.analyzer-scope/nsc-register! ns) nil)
    (loop [i 1]
      (if (>= i n)
        nil
        (let [f (form-nth form i)]
          (if (reader-keyword? f)
            (recur (+ i 1))
            (let [x (vs.analyzer-scope/quoted-form f)
                  r (if (nil? x)
                      (ns-op-throw "java.lang.UnsupportedOperationException"
                                   (str op ": a spec computed at run time needs the REPL (vs compile --repl)"))
                      (ns-op-spec op x ns top?))]
              (if (nil? r) (recur (+ i 1)) r))))))))
;; the form a static unit compiles in the op's place (top? its root scope):
;; - (in-ns 'x): the namespace x (vs.core/prog-h-in-ns, which also switches an embedded REPL's session); the driver has
;;   re-threaded x's context already (parse-ns-form). A namespace computed at run time is read by name, no switch.
;; - (alias 'a 'lib): the alias, after ns-op-alias!'s check;
;; - (refer 'lib :only '[n …] :exclude '[n …]): lib's publics, filtered (`:rename` is not read: Clojure's renames);
;; - (refer-clojure …): nil;
;; - (require …) / (use …): ns-op-require.
(defn ns-op-form [op form scope ns]
  (let [top? (nil? (vs.analyzer-scope/sc-parent scope))
        n (form-count form)
        q1 (if (> n 1) (vs.analyzer-scope/quoted-form (form-nth form 1)) nil)]
    (cond
      (= op "in-ns")
        (make-list (accumulator-2 (vs.reader-host/sym "prog-h-in-ns" "vs.core")
                                  (if (and (= n 2) (reader-symbol? q1))
                                    (vs.analyzer-scope/ns-qual-name q1)
                                    (make-list (accumulator-2 (vs.reader-host/sym "name" "clojure.core")
                                                              (if (> n 1) (form-nth form 1) nil))))))
      (= op "alias")
        (let [lib (if (> n 2) (vs.analyzer-scope/quoted-form (form-nth form 2)) nil)]
          (if (not (and (reader-symbol? q1) (reader-symbol? lib)))
            (ns-op-throw "java.lang.UnsupportedOperationException" "alias: a name computed at run time needs the REPL (vs compile --repl)")
            (let [nm (vs.analyzer-scope/ns-qual-name lib)]
              (if (not (ns-loaded? nm))
                (ns-op-throw "java.lang.Exception" (str "No namespace: " nm " found"))
                (do (if top? (vs.analyzer-scope/nsc-register! ns) nil)
                    (ns-op-alias! ns (reader-symbol-name q1) nm top?))))))
      (= op "refer")
        (if (not (reader-symbol? q1))
          (ns-op-throw "java.lang.UnsupportedOperationException" "refer: a namespace computed at run time needs the REPL (vs compile --repl)")
          (let [nm (vs.analyzer-scope/ns-qual-name q1)]
            (if (not (ns-loaded? nm))
              (ns-op-throw "java.lang.Exception" (str "No namespace: " nm))   ;; refer's own message (find-ns), not the-ns's
              (loop [i 2 only 0 excl 0]
                (if (>= (+ i 1) n)
                  (let [miss (vs.analyzer-scope/nsc-missing-public nm only)]
                    (if (not (nil? miss))
                      (ns-op-throw "java.lang.IllegalAccessError" (str miss " does not exist"))
                      (do (if top?
                            (do (vs.analyzer-scope/nsc-register! ns) (vs.analyzer-scope/nsc-refer-ns! ns nm only excl))
                            nil)
                          nil)))
                  (let [k (form-nth form i)
                        v (vs.analyzer-scope/quoted-form (form-nth form (+ i 1)))
                        kn (if (reader-keyword? k) (.-name k) nil)]
                    (recur (+ i 2)
                           (if (= kn "only") (vs.analyzer-scope/name-list v) only)
                           (if (= kn "exclude") (vs.analyzer-scope/name-list v) excl))))))))
      (= op "refer-clojure") nil
      :else (ns-op-require op form ns top?))))

;; ══ L21 / EM7 — LAST-USE FREES (the operator's ruling (B), 2026-10-17) ═══════════════════════════════════════════════
;; What a frame builds and drops is reclaimed at the frame's own write, by eve's walk: Clojure's locals clearing, made a
;; free. No runtime count, no ledger tier for frame positions, no scan (docs/port-gap-closure/lanes/L21-vs-temporaries.md
;; §C3; docs/eve-migration/lanes/EM7-temporaries-2.md). Form rewrites this analyzer applies before it analyzes the form,
;; so the bytes emitter and the DSL backend see ordinary calls:
;;   A3 THE FRESH BIT — a defn whose every tail (of every arity) is a collection literal that is empty or holds a
;;      non-constant, nil, a self call, or a call of a fn with the bit, returns a value no one else holds (eve's
;;      hamt-assoc's [root added?]). The bit is the defn's qualified name in lu-fresh, set before its init is analyzed; a
;;      later def of the name without it takes it back. Calls link directly (a with-redefs or alter-var-root of the var
;;      does not reach a compiled caller — measured, EM7 2026-10-19), so the bit holds at run time.
;;   A1 THE DROP — a let binding whose init is FRESH (such a literal, or a call of a fn with the bit) and whose every
;;      later use is a READ (nth get count first … or a keyword invoke on it, in eagerly evaluated positions) is dropped
;;      once the body is done with it. A body that holds no recur: (let* [lu__retN (do body…)] (vs.core/rt-drop-own x) …
;;      lu__retN). A body that holds its loop's recur (EM7 C1): the drops pushed into every tail of the body (lu-push) —
;;      before a recur, once its arguments up to the last that reads a dropped name are bound in order; after a value
;;      tail; and as (do drops… nil) in the implicit nil branch of an if / when / cond (a case with no default throws).
;;      A tail lu-push cannot read (an unknown macro around the recur, a binder rebinding a dropped name) keeps the
;;      value. A destructured vector of plain symbols is bound through a named temp first, so the temp is what is dropped.
;;   A2 THE SUPERSESSION — a loop local whose init is FRESH, whose recur argument is (assoc|conj|dissoc|disj|pop x …)
;;      or x itself, and whose other uses are reads (a bare x in the loop's exit tail is its result, the caller's) has
;;      that argument rewritten to (vs.core/rt-supersede x <arg>): the walk frees what the old version held that the
;;      new one does not, at the recur.
;;   C2 A STATEMENT — a fresh value in statement position (a body's non-last form) is dropped where it is made:
;;      (vs.core/rt-drop-own <form>).
;;   C3 A LITERAL'S INPUT — a map / set literal that is empty or holds a non-constant is built by
;;      (vs.core/rt-kvmap-own [k0 v0 k1 v1 …]) / (vs.core/rt-setof-own [e0 …]) (nil for the empty literal), whose row frees
;;      the vector once the collection holds its items (program_runtime.vs rk_kvmapown / rk_setofown) — the keys / values
;;      vectors the UNI frame's literal kept (wuni-emit-map / -set), in Clojure's order of evaluation (k0 v0 k1 v1).
;;   C4 A CALLEE'S READ — an argument in a position the callee's summary notes as read-only (lu-noret, at lu-noret's def
;;      below) is a READ for A1 — for a corpus callee (vs.*) only: a session redefines user defs (lu-use-call).
;; Anything else is an escape and is left as it is (leak over use-after-free): a bare use, an argument to any other fn,
;; a use inside a fn, a lazy or unknown macro, a rebinding of the name. The frees take the collection's own nodes only
;; (kernel retire_drop_nodes / retire_supersede_nodes): a literal's elements are not the frame's.
;; FRESHNESS assumes a literal is built where it is evaluated: a literal of constants only is never routed or called
;; fresh (lu-live-lit?), so a pass that emits constants once (EM7 C6) owns those; the EMPTY literal is fresh here — a
;; pass that shares empty collections makes lu-live-lit? answer false for them first.

(declare lu-use lu-tail-fresh? lu-push lu-has-recur?)

(def lu-fresh (atom nil))
;; the latest def of q decides: q pushed for a def with the bit, "!q" for a later one without it
(defn lu-fresh-name? [q]
  (let [a @lu-fresh]
    (if (nil? a)
      false
      (let [nq (str "!" q)]
        (loop [i (- (js-length a) 1)]
          (if (< i 0)
            false
            (let [e (js-nth a i)]
              (cond
                (= e q) true
                (= e nq) false
                :else (recur (- i 1))))))))))
(defn lu-add-fresh! [s]
  (if (nil? @lu-fresh) (reset! lu-fresh (reader-accum-new)) nil)
  (reader-accum-push @lu-fresh s)
  nil)

(defn lu-max [a b] (if (> a b) a b))
(defn lu-x? [f x] (and (reader-symbol? f) (nil? (reader-symbol-ns f)) (= (reader-symbol-name f) x)))
(defn lu-coll? [f] (or (form-vector? f) (form-map? f) (form-set? f)))
(defn lu-hn [f]
  (if (and (form-list? f) (> (form-count f) 0))
    (let [h (form-nth f 0)] (if (and (reader-symbol? h) (nil? (reader-symbol-ns h))) (reader-symbol-name h) nil))
    nil))

(defn lu-mentions? [f x]
  (cond
    (reader-symbol? f) (lu-x? f x)
    (or (form-list? f) (lu-coll? f))
      (let [n (form-count f)] (loop [i 0] (if (< i n) (if (lu-mentions? (form-nth f i) x) true (recur (+ i 1))) false)))
    :else false))
;; any of the names xs (an accumulator)
(defn lu-mentions-any? [f xs]
  (let [n (js-length xs)]
    (loop [i 0] (if (< i n) (if (lu-mentions? f (js-nth xs i)) true (recur (+ i 1))) false))))

(defn lu-read-fn? [n]
  (or (= n "nth") (= n "get") (= n "count") (= n "first") (= n "second") (= n "peek") (= n "last")
      (= n "contains?") (= n "empty?") (= n "=") (= n "not=") (= n "identical?") (= n "nil?") (= n "some?")
      (= n "vector?") (= n "map?") (= n "set?") (= n "coll?")))
(defn lu-eager? [n]
  (or (= n "do") (= n "if") (= n "if-not") (= n "when") (= n "when-not") (= n "cond") (= n "and") (= n "or")
      (= n "not") (= n "case") (= n "throw")))
(defn lu-binder? [n]
  (or (= n "let") (= n "let*") (= n "loop") (= n "loop*") (= n "when-let") (= n "if-let") (= n "when-some")
      (= n "if-some")))
(defn lu-sup-op? [n] (or (= n "assoc") (= n "conj") (= n "dissoc") (= n "disj") (= n "pop")))

(defn lu-macro? [h ns scope]
  (let [hn (reader-symbol-name h)]
    (if (and (nil? (reader-symbol-ns h)) (local-head? hn scope))
      false
      (if (or (vs.macros/builtin-macro-name? hn)
              (not (nil? (mx-macro-for-head h ns)))
              (not (nil? (carried-macro-qname h ns scope)))
              (if (nil? (reader-symbol-ns h)) (if (ns-macro-get ns hn) true (if (ns-refer-macro ns hn) true false)) false))
        true
        false))))

;; the qualified name a call head names, nil for a local or a non-symbol
(defn lu-qname [h ns scope]
  (if (reader-symbol? h)
    (let [hn (reader-symbol-name h) hns (reader-symbol-ns h)]
      (if (nil? hns)
        (if (local-head? hn scope)
          nil
          (let [r (vs.analyzer-scope/nsc-resolve-refer ns hn)] (if (nil? r) (str (vs.analyzer-scope/nsc-name ns) "/" hn) r)))
        (let [a (vs.analyzer-scope/nsc-resolve-alias ns hns)] (str (if (nil? a) hns a) "/" hn))))
    nil))

;; a literal the emitter builds at run time: empty, or holding a symbol or a call (a literal of constants only may be
;; one the link holds once)
(defn lu-live-lit? [f]
  (let [n (form-count f)]
    (if (= n 0)
      true
      (loop [i 0]
        (if (< i n)
          (let [e (form-nth f i)] (if (or (reader-symbol? e) (form-list? e)) true (recur (+ i 1))))
          false)))))

(defn lu-fresh-form? [f ns scope]
  (cond
    (lu-coll? f) (lu-live-lit? f)
    (and (form-list? f) (> (form-count f) 0) (reader-symbol? (form-nth f 0)))
      (let [q (lu-qname (form-nth f 0) ns scope)] (if (nil? q) false (lu-fresh-name? q)))
    :else false))

;; ── A3: the fresh bit ──
(defn lu-last-fresh? [f from self ns scope]
  (if (> (form-count f) from) (lu-tail-fresh? (form-nth f (- (form-count f) 1)) self ns scope) true))
(defn lu-tail-fresh? [t self ns scope]
  (cond
    (nil? t) true
    (lu-coll? t) (lu-live-lit? t)
    (not (form-list? t)) false
    (= (form-count t) 0) false
    :else
    (let [hn (lu-hn t) n (form-count t)]
      (cond
        (nil? hn) (let [q (lu-qname (form-nth t 0) ns scope)] (if (nil? q) false (or (= q self) (lu-fresh-name? q))))
        (= hn "do") (lu-last-fresh? t 1 self ns scope)
        (or (= hn "let") (= hn "let*") (= hn "loop") (= hn "loop*") (= hn "when") (= hn "when-not") (= hn "when-let")
            (= hn "when-some")) (lu-last-fresh? t 2 self ns scope)
        (or (= hn "if") (= hn "if-not"))
          (and (if (> n 2) (lu-tail-fresh? (form-nth t 2) self ns scope) true)
               (if (> n 3) (lu-tail-fresh? (form-nth t 3) self ns scope) true))
        (or (= hn "if-let") (= hn "if-some"))
          (and (if (> n 2) (lu-tail-fresh? (form-nth t 2) self ns scope) true)
               (if (> n 3) (lu-tail-fresh? (form-nth t 3) self ns scope) true))
        (= hn "cond") (loop [i 2] (if (< i n) (if (lu-tail-fresh? (form-nth t i) self ns scope) (recur (+ i 2)) false) true))
        (= hn "case")
          (loop [i 2]
            (cond
              (>= i n) true
              (= i (- n 1)) (lu-tail-fresh? (form-nth t i) self ns scope)                 ;; the default
              :else (if (lu-tail-fresh? (form-nth t (+ i 1)) self ns scope) (recur (+ i 2)) false)))
        (= hn "recur") true
        (local-head? hn scope) false
        :else (let [q (lu-qname (form-nth t 0) ns scope)] (if (nil? q) false (or (= q self) (lu-fresh-name? q))))))))
;; (fn name? [params] body…) or (fn name? ([params] body…) …): every arity's last body form a fresh tail
(defn lu-fn-fresh? [f self ns scope]
  (let [n (form-count f)
        i0 (if (and (> n 1) (reader-symbol? (form-nth f 1))) 2 1)]
    (cond
      (>= i0 n) false
      (form-vector? (form-nth f i0)) (lu-last-fresh? f (+ i0 1) self ns scope)
      :else (loop [i i0]
              (if (< i n)
                (let [a (form-nth f i)]
                  (if (and (form-list? a) (> (form-count a) 0) (form-vector? (form-nth a 0)) (lu-last-fresh? a 1 self ns scope))
                    (recur (+ i 1))
                    false))
                true)))))
;; a name some vector inside f holds — a param, a let / loop / letfn binding, a destructuring target: a call of that name
;; in f may be a local's, which the outer scope lu-note-def! reads with cannot see (a vector literal holding it answers
;; true as well: the bit is then not set, never set wrongly)
(defn lu-in-a-vector? [f x]
  (cond
    (form-vector? f) (lu-mentions? f x)
    (or (form-list? f) (form-map? f) (form-set? f))
      (let [n (form-count f)] (loop [i 0] (if (< i n) (if (lu-in-a-vector? (form-nth f i) x) true (recur (+ i 1))) false)))
    :else false))
;; every call head among f's tails names no local of f (the tails lu-tail-fresh? reads)
(defn lu-tails-unshadowed? [t f]
  (cond
    (lu-coll? t) true
    (not (form-list? t)) true
    (= (form-count t) 0) true
    :else
    (let [hn (lu-hn t)]
      (if (and (not (nil? hn)) (lu-in-a-vector? f hn) (not (lu-eager? hn)) (not (lu-binder? hn)) (not (= hn "recur")))
        false
        (let [n (form-count t)] (loop [i 1] (if (< i n) (if (lu-tails-unshadowed? (form-nth t i) f) (recur (+ i 1)) false) true)))))))
;;   C4 THE CALLEE'S SUMMARY (EM7 extended across calls) — a defn's fixed-arity param whose every use in the body is a
;;      READ (lu-use's 1: nth get count … a keyword invoke, eager positions — or an argument in a position some
;;      summarized callee only reads) is noted "q#a#i" in lu-noret when the def's init is analyzed (lu-note-noret!); a
;;      later def of q takes every note of q back ("!q", the latest def decides, as lu-fresh). A call (q … x …) whose head
;;      names no local of the form being classified (lu-encl: the let A1 reads, the fn init a summary reads) then passes x
;;      to such a position as a READ, so A1 drops a fresh x the body passes there once the body is done with it. A bare
;;      param in a tail (the callee's value), an argument to any fn without a note, a rebinding, a use inside a fn or a
;;      lazy or unknown macro is an escape, as in A1. The summary is of the analyzed source: calls link directly (A3's
;;      premise), so the callee a compiled caller reaches is the one summarized.
(def lu-noret (atom nil))

(def lu-encl (atom nil))

(defn lu-noret-key [q a i]
  (str q "#" a "#" i))

(defn lu-noret? [q a i]
  (let [s @lu-noret]
    (if (nil? s)
      false
      (let [k (lu-noret-key q a i)
            nq (str "!" q)]
        (loop [j (- (js-length s) 1)]
          (if (< j 0)
            false
            (let [e (js-nth s j)]
              (cond
                (= e k) true
                (= e nq) false
                :else (recur (- j 1))))))))))

(defn lu-noret-push! [e]
  (if (nil? @lu-noret) (reset! lu-noret (reader-accum-new)) nil)
  (reader-accum-push @lu-noret e)
  nil)

;; the notes of one fixed arity: params vector pv, its body f[from…] (the last form its tail)
(defn lu-arity-notes! [q pv f from ns scope]
  (let [m (form-count pv)
        n (form-count f)]
    (if (lu-mentions? pv "&")
      nil
      (loop [i 0]
        (if (< i m)
          (let [p (form-nth pv i)]
            (if (and (reader-symbol? p) (nil? (reader-symbol-ns p))
                     (= 1
                        (loop [j 0
                               c 0]
                          (if (< j m)
                            (recur (+ j 1)
                                   (if (lu-x? (form-nth pv j)
                                              (reader-symbol-name p))
                                     (+ c 1)
                                     c))
                            c))))
              (let [x (reader-symbol-name p)
                    u (loop [j from
                             u 0]
                        (if (< j n)
                          (recur (+ j 1)
                                 (lu-max u
                                         (lu-use (form-nth f j) x ns scope
                                                 (= j (- n 1)) nil)))
                          u))]
                (if (< u 2) (lu-noret-push! (lu-noret-key q m i)) nil))
              nil)
            (recur (+ i 1)))
          nil)))))

(defn lu-note-noret! [q init ns scope]
  (if (nil? @lu-noret) nil (lu-noret-push! (str "!" q)))
  (if (and (form-list? init) (fn-form? init))
    (let [n (form-count init)
          i0 (if (and (> n 1) (reader-symbol? (form-nth init 1))) 2 1)]
      (reset! lu-encl init)
      (cond
        (>= i0 n) nil
        (form-vector? (form-nth init i0))
        (lu-arity-notes! q (form-nth init i0) init (+ i0 1) ns scope) :else
        (loop [i i0]
          (if (< i n)
            (let [a (form-nth init i)]
              (if (and (form-list? a) (> (form-count a) 0)
                       (form-vector? (form-nth a 0)))
                (lu-arity-notes! q (form-nth a 0) a 1 ns scope)
                nil)
              (recur (+ i 1)))
            nil)))
      (reset! lu-encl nil)
      nil)
    nil))

(defn lu-note-def! [qualified init ns scope]
  (if (and (form-list? init) (fn-form? init) (lu-fn-fresh? init qualified ns scope) (lu-tails-unshadowed? init init))
    (lu-add-fresh! qualified)
    (if (lu-fresh-name? qualified) (lu-add-fresh! (str "!" qualified)) nil))
  (lu-note-noret! qualified init ns scope))

;; ── the use classifier: 0 no use, 1 reads only, 2 an escape. lp: nil (a let), or a loop position p — a recur's
;; argument p+1 may then be (op x …) or x, and a bare x in tail position is the loop's result ──
(defn lu-use-from [f i x ns scope lp]
  (let [n (form-count f)] (loop [j i u 0] (if (< j n) (recur (+ j 1) (lu-max u (lu-use (form-nth f j) x ns scope false lp))) u))))
(defn lu-use-recur [f x ns scope lp]
  (if (nil? lp)
    (lu-use-from f 1 x ns scope lp)
    (let [n (form-count f)]
      (loop [j 1 u 0]
        (if (< j n)
          (let [a (form-nth f j)
                v (if (= j (+ lp 1))
                    (cond
                      (lu-x? a x) 0
                      (and (form-list? a) (> (form-count a) 1) (lu-hn a) (lu-sup-op? (lu-hn a)) (not (local-head? (lu-hn a) scope))
                           (lu-x? (form-nth a 1) x))
                        (lu-use-from a 2 x ns scope nil)
                      :else (lu-use a x ns scope false nil))
                    (if (lu-mentions? a x) 2 0))]
            (recur (+ j 1) (lu-max u v)))
          u)))))
(defn lu-use-binder [f x ns scope tail lp hn]
  (let [n (form-count f) bv (if (> n 1) (form-nth f 1) nil)]
    (if (not (form-vector? bv))
      (if (lu-mentions? f x) 2 0)
      (let [bn (form-count bv)
            nested-loop? (or (= hn "loop") (= hn "loop*"))
            lp2 (if nested-loop? nil lp)
            tail2 (if nested-loop? false tail)]
        (loop [i 0 u 0]
          (if (< (+ i 1) bn)
            (let [t (form-nth bv i)
                  u2 (lu-max u (lu-use (form-nth bv (+ i 1)) x ns scope false lp))]
              (cond
                (not (reader-symbol? t)) (if (lu-mentions? f x) 2 0)
                (lu-x? t x) (if (or (lu-mentions? bv x) (> (lu-use-from f 2 x ns scope nil) 0)) 2 u2)   ;; shadowed: the rest is another x
                :else (recur (+ i 2) u2)))
            ;; the body
            (if (or (= hn "if-let") (= hn "if-some"))
              (lu-max u (lu-max (if (> n 2) (lu-use (form-nth f 2) x ns scope tail2 lp2) 0)
                                (if (> n 3) (lu-use (form-nth f 3) x ns scope tail2 lp2) 0)))
              (loop [j 2 v u]
                (if (< j n) (recur (+ j 1) (lu-max v (lu-use (form-nth f j) x ns scope (and tail2 (= j (- n 1))) lp2))) v)))))))))
(defn lu-use-eager [f x ns scope tail lp hn]
  (let [n (form-count f)]
    (cond
      (= hn "do") (loop [j 1 u 0] (if (< j n) (recur (+ j 1) (lu-max u (lu-use (form-nth f j) x ns scope (and tail (= j (- n 1))) lp))) u))
      (or (= hn "if") (= hn "if-not"))
        (lu-max (if (> n 1) (lu-use (form-nth f 1) x ns scope false lp) 0)
                (lu-max (if (> n 2) (lu-use (form-nth f 2) x ns scope tail lp) 0) (if (> n 3) (lu-use (form-nth f 3) x ns scope tail lp) 0)))
      (or (= hn "when") (= hn "when-not"))
        (loop [j 1 u 0] (if (< j n) (recur (+ j 1) (lu-max u (lu-use (form-nth f j) x ns scope (and tail (> j 1) (= j (- n 1))) lp))) u))
      (= hn "cond") (loop [j 1 u 0] (if (< j n) (recur (+ j 1) (lu-max u (lu-use (form-nth f j) x ns scope (and tail (= 0 (bit-and j 1))) lp))) u))
      (= hn "case")
        (loop [j 2 u (if (> n 1) (lu-use (form-nth f 1) x ns scope false lp) 0)]
          (cond
            (>= j n) u
            (= j (- n 1)) (lu-max u (lu-use (form-nth f j) x ns scope tail lp))
            :else (recur (+ j 2) (lu-max u (lu-use (form-nth f (+ j 1)) x ns scope tail lp)))))
      :else (lu-use-from f 1 x ns scope lp))))
;; a call (h a1 … an) of a fn head: an argument that is x bare, in a position the callee's summary (C4) only reads, is a
;; READ — when the form being classified binds no local named h (lu-encl; nil: no summary is consulted)
(defn lu-use-call [f h n x ns scope lp]
  (let [e0 @lu-encl
        q0 (if (or (nil? e0) (lu-in-a-vector? e0 (reader-symbol-name h)))
             nil
             (lu-qname h ns scope))
        ;; ONLY A CORPUS CALLEE'S SUMMARY IS READ (vs.*): a session is a REPL, and a caller framed under a user callee's
        ;; summary would run against a later redefinition that retains (the session's dependency records re-check a
        ;; re-sent form, they never re-frame an installed dependent) — every other callee is an escape
        q (if (and (not (nil? q0)) (starts-with q0 "vs.")) q0 nil)]
    (if (nil? q)
      (lu-use-from f 1 x ns scope lp)
      (loop [j 1
             u 0]
        (if (< j n)
          (let [a (form-nth f j)]
            (recur (+ j 1)
                   (lu-max u
                           (if (and (lu-x? a x) (lu-noret? q (- n 1) (- j 1)))
                             1
                             (lu-use a x ns scope false lp)))))
          u)))))

(defn lu-use [f x ns scope tail lp]
  (cond
    (reader-symbol? f) (if (lu-x? f x) (if (and tail (not (nil? lp))) 0 2) 0)
    (lu-coll? f) (lu-use-from f 0 x ns scope lp)
    (not (form-list? f)) 0
    (= (form-count f) 0) 0
    :else
    (let [h (form-nth f 0) n (form-count f)]
      (cond
        (reader-keyword? h) (if (and (> n 1) (lu-x? (form-nth f 1) x)) (lu-max 1 (lu-use-from f 2 x ns scope lp)) (lu-use-from f 1 x ns scope lp))
        (not (reader-symbol? h)) (lu-use-from f 0 x ns scope lp)
        :else
        (let [hn (reader-symbol-name h) bare? (nil? (reader-symbol-ns h))]
          (cond
            (and bare? (= hn "quote")) 0
            (and bare? (= hn "recur")) (lu-use-recur f x ns scope lp)
            (and bare? (local-head? hn scope)) (lu-use-from f 1 x ns scope lp)
            (and bare? (lu-read-fn? hn) (> n 1) (lu-x? (form-nth f 1) x)) (lu-max 1 (lu-use-from f 2 x ns scope lp))
            (and bare? (lu-eager? hn)) (lu-use-eager f x ns scope tail lp hn)
            (and bare? (lu-binder? hn)) (lu-use-binder f x ns scope tail lp hn)
            (and bare? (special-form-name? hn)) (if (lu-mentions? f x) 2 0)
            (lu-macro? h ns scope) (if (lu-mentions? f x) 2 0)
            :else (lu-use-call f h n x ns scope lp)))))))

;; a recur of THIS form's body (not of a nested loop or fn)
(defn lu-has-recur? [f]
  (cond
    (not (form-list? f)) (if (lu-coll? f) (let [n (form-count f)] (loop [i 0] (if (< i n) (if (lu-has-recur? (form-nth f i)) true (recur (+ i 1))) false))) false)
    (= (form-count f) 0) false
    :else (let [hn (lu-hn f)]
            (cond
              (= hn "recur") true
              (or (= hn "loop") (= hn "loop*") (= hn "fn") (= hn "fn*") (= hn "letfn") (= hn "quote")) false
              :else (let [n (form-count f)] (loop [i 0] (if (< i n) (if (lu-has-recur? (form-nth f i)) true (recur (+ i 1))) false)))))))
(defn lu-body-has-recur? [form from]
  (let [n (form-count form)] (loop [i from] (if (< i n) (if (lu-has-recur? (form-nth form i)) true (recur (+ i 1))) false))))

(defn lu-sym [s] (vs.reader-host/sym s nil))
;; a destructuring vector of plain symbols (no & or :as)
(defn lu-plain-vec? [t]
  (and (form-vector? t)
       (let [n (form-count t)]
         (loop [i 0]
           (if (< i n)
             (let [e (form-nth t i)] (if (and (reader-symbol? e) (not (= (reader-symbol-name e) "&"))) (recur (+ i 1)) false))
             true)))))

;; ── the drops, placed at a tail (EM7 C1) ──
;; a drop of each name of xs onto the accumulator a
(defn lu-drops-onto [a xs]
  (let [n (js-length xs)]
    (loop [i 0 a a]
      (if (< i n)
        (recur (+ i 1) (reader-accum-push a (make-list (accumulator-2 (vs.reader-host/sym "rt-drop-own" "vs.core") (lu-sym (js-nth xs i))))))
        a))))
;; (do (rt-drop-own x) … v): v reads no dropped name (a constant, nil, another local)
(defn lu-then [xs v] (make-list (reader-accum-push (lu-drops-onto (accumulator-1 (lu-sym "do")) xs) v)))
;; (let* [lu__retK v] (rt-drop-own x) … lu__retK): v is evaluated before the drops
(defn lu-after [v xs k]
  (let [g (lu-sym (str "lu__ret" k))]
    (make-list (reader-accum-push (lu-drops-onto (accumulator-2 (lu-sym "let*") (make-vector (accumulator-2 g v))) xs) g))))
;; a binding vector whose targets bind none of xs
(defn lu-binds-any? [bv xs]
  (let [n (form-count bv)]
    (loop [i 0] (if (< i n) (if (lu-mentions-any? (form-nth bv i) xs) true (recur (+ i 2))) false))))
;; (recur a1 … an): a1 … ak bound in order, ak the last argument that reads a dropped name, then the drops, then the
;; recur over the temps and the rest — the arguments evaluated in their order, each before any drop
(defn lu-push-recur [f xs]
  (let [n (form-count f)
        k (loop [j (- n 1)] (if (< j 1) 0 (if (lu-mentions-any? (form-nth f j) xs) j (recur (- j 1)))))]
    (if (= k 0)
      (lu-then xs f)
      (let [base (mx-next-n)
            r (loop [j 1 bs (reader-accum-new) args (accumulator-1 (form-nth f 0))]
                (if (< j n)
                  (if (<= j k)
                    (let [t (lu-sym (str "lu__a" base "_" j))]
                      (recur (+ j 1) (reader-accum-push (reader-accum-push bs t) (form-nth f j)) (reader-accum-push args t)))
                    (recur (+ j 1) bs (reader-accum-push args (form-nth f j))))
                  (accumulator-2 bs args)))]
        (make-list (reader-accum-push (lu-drops-onto (accumulator-2 (lu-sym "let*") (make-vector (js-nth r 0))) xs)
                                      (make-list (js-nth r 1))))))))
;; (head … last) with last replaced by l
(defn lu-with-last [f l] (make-list (reader-accum-push (mx-acc-onto (reader-accum-new) f 0 (- (form-count f) 1)) l)))
;; f, a tail of a body that holds its loop's recur, with the drops of xs at each of its own tails; nil when a tail
;; cannot be read (the drop is then not made: leak over use-after-free)
(defn lu-push [f xs ns scope]
  (if (not (lu-has-recur? f))
    (if (or (form-list? f) (lu-coll? f)) (lu-after f xs (mx-next-n)) (lu-then xs f))
    (let [hn (lu-hn f) n (form-count f)]
      (cond
        (nil? hn) nil
        (local-head? hn scope) nil
        (= hn "recur") (lu-push-recur f xs)
        (= hn "do") (if (< n 2) nil (let [l (lu-push (form-nth f (- n 1)) xs ns scope)] (if (nil? l) nil (lu-with-last f l))))
        (or (= hn "if") (= hn "if-not"))
          (if (or (< n 3) (> n 4))
            nil
            (let [a (lu-push (form-nth f 2) xs ns scope)
                  b (lu-push (if (> n 3) (form-nth f 3) nil) xs ns scope)]
              (if (or (nil? a) (nil? b)) nil (make-list (accumulator-4 (form-nth f 0) (form-nth f 1) a b)))))
        (or (= hn "when") (= hn "when-not"))
          (if (< n 3)
            nil
            (let [l (lu-push (form-nth f (- n 1)) xs ns scope)]
              (if (nil? l)
                nil
                (let [body (make-list (reader-accum-push (mx-acc-onto (accumulator-1 (lu-sym "do")) f 2 (- n 1)) l))
                      none (lu-then xs nil)]
                  (if (= hn "when")
                    (make-list (accumulator-4 (lu-sym "if") (form-nth f 1) body none))
                    (make-list (accumulator-4 (lu-sym "if") (form-nth f 1) none body)))))))
        (= hn "cond")
          (if (= 1 (bit-and (- n 1) 1))
            nil
            (let [r (loop [j 1 a (accumulator-1 (form-nth f 0))]
                      (if (< j n)
                        (let [e (lu-push (form-nth f (+ j 1)) xs ns scope)]
                          (if (nil? e) nil (recur (+ j 2) (reader-accum-push (reader-accum-push a (form-nth f j)) e))))
                        a))]
              (cond
                (nil? r) nil
                (let [t (form-nth f (- n 2))] (or (reader-keyword? t) (= t true))) (make-list r)
                :else (make-list (reader-accum-push (reader-accum-push r true) (lu-then xs nil))))))
        (= hn "case")
          (if (< n 3)
            nil
            (let [dflt (= 1 (bit-and (- n 2) 1))
                  end (if dflt (- n 1) n)
                  r (loop [j 2 a (accumulator-2 (form-nth f 0) (form-nth f 1))]
                      (if (< j end)
                        (let [e (lu-push (form-nth f (+ j 1)) xs ns scope)]
                          (if (nil? e) nil (recur (+ j 2) (reader-accum-push (reader-accum-push a (form-nth f j)) e))))
                        a))]
              (cond
                (nil? r) nil
                dflt (let [d (lu-push (form-nth f (- n 1)) xs ns scope)] (if (nil? d) nil (make-list (reader-accum-push r d))))
                :else (make-list r))))
        (or (= hn "let") (= hn "let*"))
          (let [bv (if (> n 1) (form-nth f 1) nil)]
            (if (or (< n 3) (not (form-vector? bv)) (lu-binds-any? bv xs))
              nil
              (let [l (lu-push (form-nth f (- n 1)) xs ns scope)] (if (nil? l) nil (lu-with-last f l)))))
        (or (= hn "if-let") (= hn "if-some"))
          (let [bv (if (> n 1) (form-nth f 1) nil)]
            (if (or (< n 3) (> n 4) (not (form-vector? bv)) (lu-binds-any? bv xs))
              nil
              (let [a (lu-push (form-nth f 2) xs ns scope)
                    b (lu-push (if (> n 3) (form-nth f 3) nil) xs ns scope)]
                (if (or (nil? a) (nil? b)) nil (make-list (accumulator-4 (form-nth f 0) bv a b))))))
        (or (= hn "when-let") (= hn "when-some"))
          (let [bv (if (> n 1) (form-nth f 1) nil)]
            (if (or (< n 3) (not (form-vector? bv)) (lu-binds-any? bv xs))
              nil
              (let [l (lu-push (form-nth f (- n 1)) xs ns scope)]
                (if (nil? l)
                  nil
                  (make-list (accumulator-4 (lu-sym (if (= hn "when-let") "if-let" "if-some")) bv
                                            (make-list (reader-accum-push (mx-acc-onto (accumulator-1 (lu-sym "do")) f 2 (- n 1)) l))
                                            (lu-then xs nil)))))))
        :else nil))))

;; a target before index i of a binding vector binds the name hn (a call of it in a later init is that local's)
(defn lu-bound-before? [bv i hn]
  (loop [j 0] (if (< j i) (if (lu-mentions? (form-nth bv j) hn) true (recur (+ j 2))) false)))
;; lu-bound-before? over the expanded bindings (an accumulator)
(defn lu-acc-bound-before? [nb i hn]
  (loop [j 0] (if (< j i) (if (lu-mentions? (js-nth nb j) hn) true (recur (+ j 2))) false)))
;; the init at index i+1 of a binding vector is fresh, read with the vector's earlier targets as locals
(defn lu-fresh-at? [bv i ns scope]
  (let [v (form-nth bv (+ i 1)) hn (lu-hn v)]
    (and (lu-fresh-form? v ns scope) (not (and (not (nil? hn)) (lu-bound-before? bv i hn))))))

;; ── A1: the let rewrite — nil when nothing is dropped ──
(defn lu-let-form [form ns scope]
  (let [bv (form-nth form 1)
        bn (form-count bv)
        n (form-count form)]
    (if (or (< n 3) (not (loop [i 0] (if (< (+ i 1) bn) (if (lu-fresh-at? bv i ns scope) true (recur (+ i 2))) false))))
      nil
      ;; expand plain destructuring vectors over a fresh init into a named temp + nth reads
      (let [k (mx-next-n)
            nb (loop [i 0 acc (reader-accum-new)]
                 (if (< (+ i 1) bn)
                   (let [t (form-nth bv i) v (form-nth bv (+ i 1))]
                     (if (and (lu-plain-vec? t) (lu-fresh-at? bv i ns scope))
                       (let [tmp (lu-sym (str "lu__d" k "_" i))
                             a2 (reader-accum-push (reader-accum-push acc tmp) v)
                             m (form-count t)]
                         (recur (+ i 2)
                                (loop [j 0 a a2]
                                  (if (< j m)
                                    (recur (+ j 1)
                                           (reader-accum-push (reader-accum-push a (form-nth t j))
                                                              (make-list (reader-accum-push (accumulator-3 (vs.reader-host/sym "nth" "clojure.core") tmp j) nil))))
                                    a))))
                       (recur (+ i 2) (reader-accum-push (reader-accum-push acc t) v))))
                   acc))
            nbn (js-length nb)
            ;; the bindings to drop: fresh, every later use a read, the name not bound again
            _e (reset! lu-encl form)
            drops (loop [i 0 d (reader-accum-new)]
                    (if (< (+ i 1) nbn)
                      (let [t (js-nth nb i) v (js-nth nb (+ i 1))]
                        (if (and (reader-symbol? t) (nil? (reader-symbol-ns t)) (lu-fresh-form? v ns scope)
                                 (not (and (not (nil? (lu-hn v))) (lu-acc-bound-before? nb i (lu-hn v)))))
                          (let [x (reader-symbol-name t)
                                later (loop [j (+ i 2) u 0]
                                        (if (< (+ j 1) nbn)
                                          (recur (+ j 2) (lu-max u (if (lu-x? (js-nth nb j) x) 2 (lu-use (js-nth nb (+ j 1)) x ns scope false nil))))
                                          u))
                                body (lu-use-from form 2 x ns scope nil)]
                            (recur (+ i 2) (if (< (lu-max later body) 2) (reader-accum-push d x) d)))
                          (recur (+ i 2) d)))
                      d))
            _e2 (reset! lu-encl nil)]
        (if (= (js-length drops) 0)
          nil
          (let [tail (if (lu-body-has-recur? form 2)
                       (lu-push (form-nth form (- n 1)) drops ns scope)
                       (lu-after (make-list (mx-acc-onto (accumulator-1 (lu-sym "do")) form 2 n)) drops k))]
            (cond
              (nil? tail) nil
              (lu-body-has-recur? form 2)
                (make-list (reader-accum-push (mx-acc-onto (accumulator-2 (form-nth form 0) (make-vector nb)) form 2 (- n 1)) tail))
              :else (make-list (accumulator-3 (form-nth form 0) (make-vector nb) tail)))))))))

;; ── A2: the loop rewrite — nil when nothing is superseded ──
(defn lu-rw-recur [f ps xs]   ;; ps / xs: accumulators of the positions and their names
  (cond
    (not (form-list? f)) f
    (= (form-count f) 0) f
    (not (lu-has-recur? f)) f
    :else
    (let [hn (lu-hn f) n (form-count f)]
      (if (= hn "recur")
        (loop [j 1 a (accumulator-1 (form-nth f 0))]
          (if (< j n)
            (let [arg (form-nth f j)
                  w (loop [k 0] (if (< k (js-length ps)) (if (= (js-nth ps k) (- j 1)) k (recur (+ k 1))) -1))]
              (recur (+ j 1)
                     (reader-accum-push a (if (and (>= w 0) (form-list? arg) (> (form-count arg) 1) (lu-hn arg) (lu-sup-op? (lu-hn arg)))
                                            (make-list (accumulator-3 (vs.reader-host/sym "rt-supersede" "vs.core") (lu-sym (js-nth xs w)) arg))
                                            arg))))
            (make-list a)))
        (loop [j 0 a (reader-accum-new)] (if (< j n) (recur (+ j 1) (reader-accum-push a (lu-rw-recur (form-nth f j) ps xs))) (make-list a)))))))
(defn lu-loop-form [form ns scope]
  (let [bv (form-nth form 1)
        bn (form-count bv)
        n (form-count form)]
    (if (not (lu-body-has-recur? form 2))
      nil
      (let [r (loop [i 0 p 0 ps (reader-accum-new) xs (reader-accum-new)]   ;; p: the pair's position (i / 2, counted: the corpus has no quot)
                (if (< (+ i 1) bn)
                  (let [t (form-nth bv i) v (form-nth bv (+ i 1))]
                    (if (and (reader-symbol? t) (lu-fresh-at? bv i ns scope))
                      (let [x (reader-symbol-name t)
                            later (loop [j (+ i 2) u 0]
                                    (if (< (+ j 1) bn)
                                      (recur (+ j 2) (lu-max u (if (lu-x? (form-nth bv j) x) 2 (if (lu-mentions? (form-nth bv (+ j 1)) x) 2 0))))
                                      u))
                            body (loop [j 2 u 0] (if (< j n) (recur (+ j 1) (lu-max u (lu-use (form-nth form j) x ns scope (= j (- n 1)) p))) u))]
                        (if (< (lu-max later body) 2)
                          (recur (+ i 2) (+ p 1) (reader-accum-push ps p) (reader-accum-push xs x))
                          (recur (+ i 2) (+ p 1) ps xs)))
                      (recur (+ i 2) (+ p 1) ps xs)))
                  (accumulator-2 ps xs)))
            ps (js-nth r 0) xs (js-nth r 1)]
        (if (= (js-length ps) 0)
          nil
          (loop [j 2 a (accumulator-2 (form-nth form 0) bv)]
            (if (< j n) (recur (+ j 1) (reader-accum-push a (lu-rw-recur (form-nth form j) ps xs))) (make-list a))))))))

;; ── C2: a statement whose value is fresh is dropped where it is made ──
(defn lu-stmt-form [f ns scope]
  (if (lu-fresh-form? f ns scope)
    (make-list (accumulator-2 (vs.reader-host/sym "rt-drop-own" "vs.core") f))
    f))

;; ── C3: a map / set literal built at run time, through the row that owns its input vector — nil for a literal of
;; constants only (the emitter's own path keeps it) ──
(defn lu-literal-form [form set?]
  (if (lu-live-lit? form)
    (let [n (form-count form)]
      (make-list (accumulator-2 (vs.reader-host/sym (if set? "rt-setof-own" "rt-kvmap-own") "vs.core")
                                (if (= n 0) nil (make-vector (mx-acc-onto (reader-accum-new) form 0 n))))))
    nil))
