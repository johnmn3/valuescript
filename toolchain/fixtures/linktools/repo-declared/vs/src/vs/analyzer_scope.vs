;; analyzer_scope.vs — Plan #25 lane A25-7: the .vs port of
;; src/vs/analyzer_scope.js (Scope, NsContext, parseNsForm).
;;
;; STRATUM (CLAUDE.md rule 13): this is `src/vs/analyzer_scope.vs`, the
;; language-impl port (Plans #22-27 layer) of `src/vs/analyzer_scope.js`.
;; There is no kernel scope module; name this layer ("analyzer-scope
;; (lang-impl)") in every commit subject anyway.
;;
;; ARCHITECTURE (mirrors the proven ir.vs Phase-C shape):
;;   - analyzer_scope.js keeps the public surface — the `Scope` and
;;     `NsContext` CLASSES stay JavaScript because callers do
;;     `new Scope()` / `new NsContext()` and read fields directly
;;     (`ctx.aliases`, `ctx.defs`, …). The classes are the canonical
;;     STATE HOLDERS; what moves here is the per-method LOGIC.
;;   - The switch is `VS_ANALYZER_SCOPE_IMPL` (`js` default), wired in
;;     analyzer_scope.js by `_maybeWireVsAnalyzerScopeImpl`. When the
;;     switch is `vs` and a body is registered, the JS method/function
;;     routes here; a body returning nil signals "fall back" and the JS
;;     arm runs from the original arguments (the core.vs G6 convention).
;;   - Primitive state ops (Map get/set, Set add, object construction,
;;     `new Scope`/`new NsContext`) and the reader predicates ride
;;     `__vs-*` host bridges registered in analyzer_scope.js's wire
;;     function — exactly the ir.vs construction-bridge contract. The
;;     reader form representation (symbols = marker strings, lists/
;;     vectors = tagged JS arrays) is therefore opaque to this file:
;;     every inspection goes through the SAME reader fn the JS arm uses,
;;     so the port is representation-faithful by construction.
;;
;; WAVE 6 lane R (2026-09-08): the JS classes are GONE (B8 R4). A Scope IS an
;; SFRAME offset and an NsContext an NSCTX offset; every operation below is a
;; native .vs body over those blocks (the `sc-*` / `nsc-*` API at the end of
;; this file) and parse-ns-form builds its NsContext natively end to end. The
;; `__vs-*` names that remain are armed in-module (reader predicates, form
;; reads, symMeta) or the eight slab-frame primitives (Lane Z arm rows).
;;
;; PARITY BAR: each ported body produces output identical to the JS
;; original for the same input, proven under BOTH explicit switch legs
;; (test/v_analyzer_a25_7_scope_test.mjs). Never rely on the default leg.

(ns vs.analyzer-scope)

;; ── smoke (proves the wire end-to-end; keep first) ───────────────
;; Mirrors ir.vs `smoke-ir` (returns a plain number for an unambiguous
;; cross-boundary compare): the gate calls it through the dispatch table
;; and asserts 257, so a green smoke isolates a broken SEAM from a broken
;; BODY. Not a real scope op.
(defn vs-scope-smoke [] 257)

;; ══ parseNsForm — native end to end (wave 6 lane R unit 2) ═══════════
;;
;; The (ns …) clause-dispatch SPINE + the four per-clause sub-parsers, over
;; reader FORM blocks (`__vs-formNth` / `__vs-alen`, armed) and the native
;; NsContext API (`nsc-*`). Returns the NSCTX offset (truthy) on every valid
;; form; an invalid (ns …) returns nil before constructing anything (the
;; route-or-throw entry throws "Expected (ns ...) form" — scope_host.vs
;; parseNsFormE). The Scope/NsContext routed bodies that lived here
;; (scope-bind/lookup/child/fn-child/loop-child, ns-resolve/-alias) are
;; superseded by sc-* / nsc-* below; the field-bag's methods route to those.
(defn parse-ns-form [form]
  (if (not (and (__vs-isList form)
                (__vs-isSym (__vs-formNth form 0))
                (= (__vs-symName (__vs-formNth form 0)) "ns")))
    nil
    (let [f1   (__vs-formNth form 1)
          name (if (__vs-isSym f1) (ns-qual-name f1) (sc-to-str f1))
          ctx  (nsc-new name)
          len  (__vs-alen form)]
      (loop [i 2]
        (if (>= i len)
          ctx
          (let [clause (__vs-formNth form i)]
            (cond
              ;; map/coll-literal-as-metadata: object, but not a list,
              ;; vector, keyword, or symbol (faithful to the JS check).
              (and (__vs-isObject clause)
                   (not (__vs-isList clause))
                   (not (__vs-isVector clause))
                   (not (__vs-isKeyword clause))
                   (not (__vs-isSym clause)))
              (do (nsc-set-meta! ctx clause) (recur (inc i)))

              (not (__vs-isList clause))
              (recur (inc i))

              :else
              (let [head (__vs-formNth clause 0)]
                (if (not (__vs-isKeyword head))
                  (recur (inc i))
                  (let [hn (.-name head)]
                    (cond
                      (= hn "require")      (do (parse-require ctx clause)      (recur (inc i)))
                      (= hn "require-wasm") (do (parse-require-wasm ctx clause) (recur (inc i)))
                      (= hn "require-wit")  (do (parse-require-wit ctx clause)  (recur (inc i)))
                      (= hn "import")       (do (parse-import ctx clause)       (recur (inc i)))
                      (= hn "refer-macros") (do (parse-require ctx clause)      (recur (inc i)))
                      :else                 (recur (inc i)))))))))))))

;; sym-or-str — `isSym(x) ? symName(x) : String(x)`.
(defn sym-or-str [x]
  (if (__vs-isSym x) (__vs-symName x) (sc-to-str x)))

;; ns-qual-name — `symNs(s) ? `${symNs(s)}.${symName(s)}` : symName(s)`.
(defn ns-qual-name [s]
  (let [n (__vs-symNs s)]
    (if n (str n "." (__vs-symName s)) (__vs-symName s))))

;; -truthy-str? — the JS `if (alias)` test on a string-or-nil.
(defn -truthy-str? [s] (if (nil? s) false (not (= s ""))))

;; collect-refers — append (sym-or-str r) for each r of the reader vector rv
;; onto the refers LIST-form l (0 ⇒ empty); returns the new list.
(defn collect-refers [l rv]
  (let [rlen (__vs-alen rv)]
    (loop [k 0 acc l]
      (if (< k rlen)
        (recur (+ k 1) (-strlist-append acc (sym-or-str (__vs-formNth rv k))))
        acc))))

;; register-refers — addRefer(r, `${ns}/${r}`) for each r of the refers LIST-form.
(defn register-refers [ctx ns refers]
  (let [n (if (= 0 refers) 0 (__vs-frameCount refers))]
    (loop [k 0]
      (when (< k n)
        (let [r (__vs-frameSlotStr refers k)]
          (nsc-add-refer! ctx r (str ns "/" r)))
        (recur (+ k 1))))))

;; parse-require — per spec in the clause: bare-sym specs are skipped (a
;; non-vector is skipped too); a vector spec parses :as / :refer / :sha /
;; :tag / :branch, then detects a JS/npm module (string literal OR ^:js) vs
;; a git dep (^{:git/repo}, an explicit pin, OR an io.github./io.gitlab.
;; prefix) vs a plain namespace, recording it natively.
(defn parse-require [ctx clause]
  (let [clen (__vs-alen clause)]
    (loop [i 1]
      (when (< i clen)
        (let [spec (__vs-formNth clause i)]
          (when (__vs-isVector spec)
            (let [head     (__vs-formNth spec 0)
                  meta     (if (__vs-isSym head) (__vs-symMeta head) nil)
                  ns       (sym-or-str head)
                  is-js    (or (__vs-isStringLit head)
                               (if meta (meta-get meta "js") nil))
                  git-repo (if meta (meta-get meta "git/repo") nil)
                  git-sha  (if meta (meta-get meta "git/sha") nil)
                  slen     (__vs-alen spec)]
              (loop [j 1 alias nil dep-sha git-sha dep-tag nil dep-branch nil refers 0]
                (if (>= j slen)
                  ;; opts parsed → detect kind + record
                  (cond
                    is-js
                    (nsc-add-js-module! ctx ns alias refers
                      (if meta (meta-get meta "npm/version") nil))
                    git-repo
                    (nsc-git-dep-add! ctx ns alias refers (-nsmod-mid! (-nsmod-new) git-repo dep-sha dep-tag dep-branch) (-git-pin dep-sha dep-tag dep-branch))
                    (or dep-sha dep-tag dep-branch (__vs-isGitPrefixNs ns))
                    (nsc-git-dep-add! ctx ns alias refers (-nsmod-mid! (-nsmod-new) nil dep-sha dep-tag dep-branch) (-git-pin dep-sha dep-tag dep-branch))
                    :else
                    (do (when (-truthy-str? alias) (nsc-add-alias! ctx alias ns))
                        (register-refers ctx ns refers)))
                  ;; parse one opt
                  (let [opt (__vs-formNth spec j)]
                    (cond
                      (and (__vs-isKeyword opt) (= (.-name opt) "as"))
                      (recur (+ j 2) (sym-or-str (__vs-formNth spec (+ j 1))) dep-sha dep-tag dep-branch refers)
                      (and (__vs-isKeyword opt) (= (.-name opt) "refer"))
                      (let [rv (__vs-formNth spec (+ j 1))]
                        (recur (+ j 2) alias dep-sha dep-tag dep-branch
                               (if (__vs-isVector rv) (collect-refers refers rv) refers)))
                      (and (__vs-isKeyword opt) (= (.-name opt) "sha"))
                      (recur (+ j 2) alias (sym-or-str (__vs-formNth spec (+ j 1))) dep-tag dep-branch refers)
                      (and (__vs-isKeyword opt) (= (.-name opt) "tag"))
                      (recur (+ j 2) alias dep-sha (sym-or-str (__vs-formNth spec (+ j 1))) dep-branch refers)
                      (and (__vs-isKeyword opt) (= (.-name opt) "branch"))
                      (recur (+ j 2) alias dep-sha dep-tag (sym-or-str (__vs-formNth spec (+ j 1))) refers)
                      :else (recur (+ j 1) alias dep-sha dep-tag dep-branch refers))))))))
        (recur (inc i))))))

;; parse-require-wasm (W5) — each spec is [<ns-sym> :as <a> :from <path>
;; :bind <map> :memory <opts>]; non-vector / empty / non-sym-head specs are
;; skipped. Records a wasm module + (when :as) an alias at ctx.name.
;; Missing :from throws the exact error.
(defn parse-require-wasm [ctx clause]
  (let [clen (__vs-alen clause)]
    (loop [i 1]
      (when (< i clen)
        (let [spec (__vs-formNth clause i)]
          (when (and (__vs-isVector spec) (> (__vs-alen spec) 0))
            (let [head (__vs-formNth spec 0)]
              (when (__vs-isSym head)
                (let [ns   (ns-qual-name head)
                      slen (__vs-alen spec)]
                  (loop [j 1 alias nil from nil bind nil memory nil]
                    (if (>= j slen)
                      (if (not from)
                        (sc-throw! (str ":require-wasm " ns " — missing :from \"path.wasm\""))
                        (do (when (-truthy-str? alias) (nsc-add-alias! ctx alias (nsc-name ctx)))
                            (nsc-add-wasm-module! ctx ns alias from bind memory)))
                      (let [opt (__vs-formNth spec j)
                            v   (__vs-formNth spec (+ j 1))]
                        (cond
                          (and (__vs-isKeyword opt) (= (.-name opt) "as"))
                          (recur (+ j 2) (sym-or-str v) from bind memory)
                          (and (__vs-isKeyword opt) (= (.-name opt) "from"))
                          (recur (+ j 2) alias (sc-to-str v) bind memory)
                          (and (__vs-isKeyword opt) (= (.-name opt) "bind"))
                          (recur (+ j 2) alias from (sc-or-null v) memory)
                          (and (__vs-isKeyword opt) (= (.-name opt) "memory"))
                          (recur (+ j 2) alias from bind (sc-or-null v))
                          :else (recur (+ j 1) alias from bind memory))))))))))
        (recur (inc i))))))

;; parse-require-wit (W7) — :require-wasm's shape plus :wit / :world /
;; :interface. Missing :from or :wit throws the exact error.
(defn parse-require-wit [ctx clause]
  (let [clen (__vs-alen clause)]
    (loop [i 1]
      (when (< i clen)
        (let [spec (__vs-formNth clause i)]
          (when (and (__vs-isVector spec) (> (__vs-alen spec) 0))
            (let [head (__vs-formNth spec 0)]
              (when (__vs-isSym head)
                (let [ns   (ns-qual-name head)
                      slen (__vs-alen spec)]
                  (loop [j 1 alias nil from nil wit nil world nil iface nil memory nil]
                    (if (>= j slen)
                      (do
                        (when (not from) (sc-throw! (str ":require-wit " ns " — missing :from \"path.wasm\"")))
                        (when (not wit)  (sc-throw! (str ":require-wit " ns " — missing :wit \"path.wit\"")))
                        (when (-truthy-str? alias) (nsc-add-alias! ctx alias (nsc-name ctx)))
                        (nsc-wit-module-add! ctx ns alias from (-nsmod-mid! (-nsmod-new) wit world iface nil) memory))
                      (let [opt (__vs-formNth spec j)
                            v   (__vs-formNth spec (+ j 1))]
                        (cond
                          (and (__vs-isKeyword opt) (= (.-name opt) "as"))
                          (recur (+ j 2) (sym-or-str v) from wit world iface memory)
                          (and (__vs-isKeyword opt) (= (.-name opt) "from"))
                          (recur (+ j 2) alias (sc-to-str v) wit world iface memory)
                          (and (__vs-isKeyword opt) (= (.-name opt) "wit"))
                          (recur (+ j 2) alias from (sc-to-str v) world iface memory)
                          (and (__vs-isKeyword opt) (= (.-name opt) "world"))
                          (recur (+ j 2) alias from wit (sc-to-str v) iface memory)
                          (and (__vs-isKeyword opt) (= (.-name opt) "interface"))
                          (recur (+ j 2) alias from wit world (sc-to-str v) memory)
                          (and (__vs-isKeyword opt) (= (.-name opt) "memory"))
                          (recur (+ j 2) alias from wit world iface (sc-or-null v))
                          :else (recur (+ j 1) alias from wit world iface memory))))))))))
        (recur (inc i))))))

;; parse-import — `(:import sym ...)`: name = the symbol's name, qualified =
;; `${ns}.${name}` when the symbol carries a ns, else the name. NOTE (wave 6
;; lane R): the JS body read `spec.name` / `spec.ns` off a marker STRING and
;; so recorded `{undefined: undefined}` for every import since the marker-
;; string rep landed (measured in the unit-2 fixture capture: `(ns i (:import
;; java.util.Date foo.Bar))` → imports {"undefined": undefined}); this is the
;; intended semantics, recorded as the one deliberate parity deviation.
(defn parse-import [ctx clause]
  (let [clen (__vs-alen clause)]
    (loop [i 1]
      (when (< i clen)
        (let [spec (__vs-formNth clause i)]
          (when (__vs-isSym spec)
            (let [nm  (__vs-symName spec)
                  sns (__vs-symNs spec)]
              (nsc-add-import! ctx nm (if sns (str sns "." nm) nm)))))
        (recur (inc i))))))

;; ══ Z2 — fetched-209 leaf ports (same-name-defn conversion) ══════════════
;; P24–26 host-collapse lane, package Z2; recipe + scope derivation in the lane
;; doc's "Z2 RESCOPED OWNED SET" subsection. The kebab name STAYS and becomes a
;; pure `.vs` defn here, so the analyzer resolves it to a local def instead of
;; emitting a host call. ADDITIVE: the scope_host.js `runtime.<name> = …`
;; mirrors are untouched, the committed vs1 artifact still host-calls them, and
;; staleness stays 405/0. The mirror deletions + same-commit line-ratchet
;; re-bank are the regen-day patch.
;;
;; Of Z2's 16 `vs.analyzer-scope` names only these five are LEAVES. The other
;; eleven are state-coupled and stay host-side for now, each for a reason read
;; off its own JS body (scope_host.js):
;;   agetSlab (:491) / newArr (:652) / arrPush (:653) — accumulator-handle and
;;     slab-form reps (_resolveAccum / _scopeIsSlabForm / _scopePNth).
;;   bindingsGet (:525) / defsHas (:623) — dual-arm behind
;;     _sframePrimaryLive / _nsctxPrimaryLive (VS_SCOPE_SLAB_PRIMARY), plus the
;;     _scopeSlabPrimaryCounters side effect.
;;   closedOverAdd (:607) / setIsFn (:609) / setIsLoop (:610) — each rebuilds
;;     the SFRAME when scopeFrameProducerActive().
;;   newScope (:608) / newNsContext (:630) — `new Scope` / `new NsContext`; this
;;     file's own header pins the CLASSES as the canonical state holders that
;;     stay JavaScript.
;;   symMeta (:634) — a module import, not an expressible body.

;; (wave 6 lane R: the defn this note described is gone with the field-bag entries — see the lane-R block.)

;; scope_host.js:476 — `(x) => x != null`. `!=` null is the loose test, i.e.
;; exactly "neither null nor undefined", which is what `nil?` decides.
(defn present? [x] (not (nil? x)))

;; (wave 6 lane R: the defn this note described is gone with the field-bag entries — see the lane-R block.)

;; (wave 6 lane R: the defn this note described is gone with the field-bag entries — see the lane-R block.)

;; ══ Z2 continuation — the ns-context / scope-frame sweep ══════════════════
;; P24-26 host-collapse lane, this branch. Same recipe as the five above: the
;; kebab name stays and becomes a pure `.vs` defn so the analyzer resolves it
;; to a local def instead of emitting a host call. ADDITIVE — the scope_host.js
;; mirrors are untouched, the committed vs1 artifact still host-calls them, and
;; `check-artifact-staleness` stays 382/0 until the next regen banks it.
;;
;; ONE name of the eleven audited here is portable. The other ten are recorded
;; below with the reason read off their own JS body, so the next session does
;; not re-derive them (and, in `addJsModule`'s case, does not ship a
;; duplicating port).

;; scope_host.js:638 — `(meta, key) => (meta ? (meta[key] ?? null) : null)`.
;; WAVE 6 lane R unit 3 — NATIVE over the meta OBJECT rep: a 'map '-shaped kv
;; block [name value …] whose keys are already the collapsed "ns/name" strings
;; (in-module: the f1 reader table $symm hands back, program-runtime.wat A1; on
;; Node: the scope runtime's symMeta row hands the reader-host object in that
;; same kv shape). Last pair wins, as the f1 table's lookup rule; a miss is nil.
;; This was the LAST `__vs-agetSlab` site in the module (u.f2, 10 → 0).
;; -meta-index — the key slot of the LAST pair whose name is `key`, or -1 (the
;; -map-index scan shape, which is emit-CLEAN; the value read is a separate step).
(defn -meta-index [meta key]
  (let [n (__vs-alen meta)]
    (loop [i 0 hit -1]
      (if (>= i n)
        hit
        (recur (+ i 2) (if (= (__vs-formNth meta i) key) i hit))))))
(defn meta-get [meta key]
  (if (nil? meta)
    nil
    (let [i (-meta-index meta key)]
      (if (< i 0) nil (__vs-formNth meta (+ i 1))))))

;; ── HELD, each for a reason read off its own JS body (do not re-derive) ────
;; WAVE 6 lane R (2026-09-08): every name below is now served NATIVELY by the
;; lane-R block at the end of this file — addJsModule → nsc-add-js-module! ·
;; addGitDepRepo/addGitDepPin → nsc-add-git-dep! · addWasmModule →
;; nsc-add-wasm-module! · addWitModule → nsc-add-wit-module! · addImport →
;; nsc-add-import! · setMeta → nsc-set-meta! · setNextSlot → sc-set-next-slot!
;; · orNull → sc-or-null · toStr → sc-to-str · newScope → sc-new ·
;; newNsContext → nsc-new. The reasons below are the record of WHY they were
;; held under the JS-holder model; that model is gone (R4).
;; addJsModule (scope_host.js:660) — the arrow is an expression forward, which
;;   LOOKS like the landed addAlias/addRefer shape, but the METHOD it forwards
;;   to is not idempotent: NsContext.addJsModule (:970-977) does
;;   `this.jsModules.push({...})` and returns undefined. addAlias (:960) and
;;   addRefer (:965) are keyed SETS (`this.aliases[alias] = ns`), which is
;;   exactly why those two were safe to take in batch B and this one is not.
;;   It is additionally double-blocked: the method calls `_resolveAccum(refers)`
;;   (the accumulator-handle rep this header already holds newArr/arrPush/
;;   agetSlab for) and `_syncNsctx()`. Determining whether a HELPER bridge
;;   (as opposed to a routed method) is subject to the nil = fall-back seam at
;;   all needs an EXECUTION census, not a reading — and until that exists the
;;   downside is a silently duplicated :require entry, so it stays host-side.
;; addGitDepRepo (:669) / addGitDepPin (:671) — normalize every absent pin
;;   `?? undefined`, and the comment above them states the observable that
;;   depends on it (require_system's "^{:git/repo} without sha defaults to
;;   HEAD" asserts `opts.sha === undefined`, NOT null). `js-obj` stores a nil,
;;   i.e. null, so the distinction is lost. Same class as batch E's held
;;   `defOpts` (present-but-undefined keys) — needs an emitter arm.
;; addWasmModule (:674) / addWitModule (:676) — statement bodies that
;;   `.push` onto ctx.wasmModules / ctx.witModules and then `_syncNsctx()`;
;;   the push makes them the addJsModule class, twice over.
;; addImport (:678) / setMeta (:631) — keyed sets, so the mutation itself is
;;   idempotent, but both end in `_syncNsctx()` (:958 —
;;   `if (scopeFrameProducerActive()) this._nsctx = _nsctxRebuild(this)`),
;;   the NSCTX slab-shadow rebuild. That is the same state-coupling class this
;;   header already holds closedOverAdd/setIsFn/setIsLoop for.
;; setNextSlot (:610) — `scope.nextSlot = n` followed by the SFRAME rebuild
;;   `if (scopeFrameProducerActive()) scope._sframe = _scopeRebuildFrame(scope)`.
;;   Identical to the three frame-rebuilders already held above.
;; orNull (:645) — `(x) => x || null` is JS truthiness, and `(or x nil)` is
;;   CLOJURE truthiness: JS makes 0, "", and NaN falsy while VS makes only nil
;;   and false falsy, so the two disagree on a 0 / "" :bind or :memory opt.
;;   The landed `__vs-jsTruthy` (core.vs:3644) expresses the right test but
;;   lives in vs.core, and reaching it needs a cross-ns require on this file's
;;   `(ns vs.analyzer-scope)` form — the leg-layered cross-ns alias class that
;;   YIELDED `loopBudget` (analyzer.vs:2859). Held for the same reason.
;; toStr (:468) — `(x) => String(x)` needs the BARE global `String`, and every
;;   in-cluster `js/…` call is DOTTED (core.vs:494/531), so the lowering is
;;   unproven; `(str x)` is not equivalent (nil renders "" where String(null)
;;   is "null"). Verbatim the reason batch D recorded for `strConcat`.
;; throwErr (:654) — already adjudicated: analyzer.vs:2840-2856 records that
;;   Z2 batch A tried it, the F0 leg-0 location-loss fix reverted it, and the
;;   name is EFFECT-ABI-special (a .vs defn frames as a vs1 member and both
;;   routes then trap message-less). The scope_host mirror is the same name on
;;   the same contract; it stays a host bridge.
;; newScope (:607) / newNsContext (:629) — `new Scope` / `new NsContext`;
;;   this file's own header pins the CLASSES as the canonical state holders
;;   that stay JavaScript.

;; ---- wave-6 lane R ----
;; Two reader predicates parse-require calls that have NO host body anywhere at
;; this tip (their js-emit intrinsics in jit.vs fire only for a core-id callee,
;; which they no longer are; the in-module legs are the B1 arms, by name, and
;; stay): native here, the same-name-defn recipe of present?/meta-get.
;; isStringLit(x): typeof x==='string' && !isSym(x) (jit_wasm.vs:5401).
;; isGitPrefixNs(ns): ns starts with "io.github." or "io.gitlab." (:5407).
(defn __vs-isStringLit [x]
  (if (string? x) (not (__vs-isSym x)) false))
(defn __vs-isGitPrefixNs [ns]
  (if (string? ns)
    (if (.startsWith ns "io.github.") true (.startsWith ns "io.gitlab."))
    false))

;; The NATIVE Scope / NsContext API over the B8 slab blocks (SFRAME / SBIND /
;; NSCTX / NSMOD — B08-status.md §substrate; layout unchanged, type keys
;; unchanged). Every function takes the scope/ns as the analyzer holds it —
;; a JS handle on Node (resolved to its slab shadow through the existing
;; `__vs-scopeFrameAbs` / `__vs-nsctxAbs` bridges, which now also accept an
;; abs offset — scope_host.vs) or the SFRAME/NSCTX OFFSET itself in-module
;; (Lane K's identity arm on the same two names) — and reads / writes the
;; block through the seven slab-frame primitives (`__vs-frameSlotInt/Off/Str`,
;; `__vs-frameSetSlotInt/Off!/Str!`, `__vs-frameCreate`; Node bodies in
;; scope_host.vs's lane-R block, in-module arms = Lane Z rows). Sub-collections
;; (the bindings MAP-form, the closedOver SET-form of raw i32 slots, the
;; aliases / refers / imports MAP-forms, the defs SET-form, the module
;; LIST-forms) are FORM blocks: `__vs-frameCount` (count @+16) counts them and
;; the slot primitives read their elements. Mutators follow rule 12 exactly as the
;; B8 producer did: REBUILD the sub-form with the change and OVERWRITE the
;; header slot; the frame's identity (its offset) is stable, so the analyzer's
;; imperative use (bind on a scope held in a local; lookup capturing into an
;; enclosing fn frame) keeps its semantics. Every producer full-inits every
;; slot it allocates (frameCreate zeroes nothing).
;;
;; Entry (SBIND) readers: bind-slot · bind-type · bind-rest? · bind-scope.
;; Scope:  sc-new · sc-child · sc-fn-child · sc-loop-child · sc-parent ·
;;         sc-next-slot · sc-fn? · sc-loop? · sc-binding · sc-lookup ·
;;         sc-closed-over-count · sc-closed-over-at · sc-bind! · sc-bind-self!
;;         · sc-closed-over-add! · sc-set-fn! · sc-set-loop! · sc-set-next-slot!
;; Ns:     nsc-new · nsc-name · nsc-defs-has? · nsc-resolve · nsc-resolve-alias
;;         · nsc-resolve-refer · nsc-import-get · nsc-meta · nsc-add-def! ·
;;         nsc-add-alias! · nsc-add-refer! · nsc-add-import! · nsc-set-meta! ·
;;         nsc-js-modules · nsc-git-deps · nsc-wasm-modules · nsc-wit-modules ·
;;         nsmod-count · nsmod-at · nsmod-kind · nsmod-ns · nsmod-alias ·
;;         nsmod-from · nsmod-wit · nsmod-world · nsmod-interface · nsmod-repo
;;         · nsmod-sha · nsmod-tag · nsmod-branch · nsmod-version
;; JS-method parity (the Node field-bag methods these replace):
;;   bind(name,{type,rest}) → sc-bind! [s name type rest] → slot (int); the JS
;;   Map.set position rule holds (an existing key keeps its position).
;;   lookup(name) → sc-lookup → SBIND tagged scope "local" | nil, with the
;;   fn-boundary closedOver capture (the JS `this.closedOver.add(found.slot)`).
;;   closedOverAll() → sc-closed-over-count / sc-closed-over-at (insertion order).
;;   resolve/resolveAlias/defsHas/importGet → nsc-*. addAlias/addRefer/addDef/
;;   addImport/setMeta → nsc-*!. child/fnChild/loopChild/bindSelf → sc-*.

(def -SFRAME-TK 1397117517)   ;; 'SFRM'
(def -SBIND-TK  1396854340)   ;; 'SBND'
(def -NSCTX-TK  1313035352)   ;; 'NCTX'
(def -FORM-MAP-TK 1835103264) ;; 'map '
(def -FORM-SET-TK 1936028704) ;; 'set '

;; resolve — handle or offset → validated abs; a non-scope WALLS loudly.
(defn -sf [s]
  (let [a (__vs-scopeFrameAbs s)]
    (if (< a 0) (throw (ex-info "sc: not a Scope (no SFRAME)" nil)) a)))
(defn -nx [ns]
  (let [a (__vs-nsctxAbs ns)]
    (if (< a 0) (throw (ex-info "nsc: not an NsContext (no NSCTX)" nil)) a)))

;; ── SBIND entry readers ─────────────────────────────────────────────────
(defn bind-slot [e] (__vs-frameSlotInt e 0))
(defn bind-type [e] (__vs-frameSlotStr e 1))
(defn bind-rest? [e] (not (= 0 (__vs-frameSlotInt e 2))))
(defn bind-scope [e] (__vs-frameSlotStr e 3))

(defn -sbind-new [slot type rest scope]
  (let [b (__vs-frameCreate -SBIND-TK 4)]
    (__vs-frameSetSlotInt b 0 slot)
    (__vs-frameSetSlotStr b 1 type)
    (__vs-frameSetSlotInt b 2 (if rest 1 0))
    (__vs-frameSetSlotStr b 3 scope)
    b))
;; `{...entry, scope: 'local'}` — a fresh SBIND with scope tagged.
(defn -sbind-tag-local [e]
  (-sbind-new (bind-slot e) (bind-type e) (bind-rest? e) "local"))

;; ── MAP-form [keyLeaf value …] scans (keys compared by content) ─────────
;; index of key in m (the key slot), or -1 — m may be 0 (empty).
(defn -map-index [m k]
  (if (= 0 m)
    -1
    (let [n (__vs-frameCount m)]
      (loop [i 0]
        (if (>= i n)
          -1
          (if (= (__vs-frameSlotStr m i) k) i (recur (+ i 2))))))))
;; the value slot (raw offset) for key k, or 0.
(defn -map-get-off [m k]
  (let [i (-map-index m k)]
    (if (< i 0) 0 (__vs-frameSlotOff m (+ i 1)))))
;; the value slot as a string, or nil.
(defn -map-get-str [m k]
  (let [i (-map-index m k)]
    (if (< i 0) nil (__vs-frameSlotStr m (+ i 1)))))
;; Map.set / obj[k]=v: an existing key keeps its position (value overwritten in
;; the rebuilt copy), a new key appends. `v` is stored through setter `kind`:
;; 0 = an offset (an SBIND), 1 = a string.
(defn -map-put [m k v kind]
  (let [n (if (= 0 m) 0 (__vs-frameCount m))
        hit (-map-index m k)
        size (if (< hit 0) (+ n 2) n)
        nm (__vs-frameCreate -FORM-MAP-TK size)]
    (loop [i 0]
      (when (< i n)
        (__vs-frameSetSlotOff nm i (__vs-frameSlotOff m i))
        (recur (+ i 1))))
    (if (< hit 0)
      (do (__vs-frameSetSlotStr nm n k)
          (if (= kind 1) (__vs-frameSetSlotStr nm (+ n 1) v) (__vs-frameSetSlotOff nm (+ n 1) v)))
      (if (= kind 1) (__vs-frameSetSlotStr nm (+ hit 1) v) (__vs-frameSetSlotOff nm (+ hit 1) v)))
    nm))

;; ── SET-form scans ──────────────────────────────────────────────────────
;; a SET-form of STRING_LEAF names (the NSCTX defs set)
(defn -nameset-has? [s k]
  (if (= 0 s)
    false
    (let [n (__vs-frameCount s)]
      (loop [i 0]
        (if (>= i n)
          false
          (if (= (__vs-frameSlotStr s i) k) true (recur (+ i 1))))))))
(defn -nameset-add [s k]
  (if (-nameset-has? s k)
    s
    (let [n (if (= 0 s) 0 (__vs-frameCount s))
          ns (__vs-frameCreate -FORM-SET-TK (+ n 1))]
      (loop [i 0]
        (when (< i n)
          (__vs-frameSetSlotOff ns i (__vs-frameSlotOff s i))
          (recur (+ i 1))))
      (__vs-frameSetSlotStr ns n k)
      ns)))
;; a SET-form of RAW i32 slots (the SFRAME closedOver set)
(defn -slotset-has? [s slot]
  (if (= 0 s)
    false
    (let [n (__vs-frameCount s)]
      (loop [i 0]
        (if (>= i n)
          false
          (if (= (__vs-frameSlotInt s i) slot) true (recur (+ i 1))))))))
(defn -slotset-add [s slot]
  (if (-slotset-has? s slot)
    s
    (let [n (if (= 0 s) 0 (__vs-frameCount s))
          ns (__vs-frameCreate -FORM-SET-TK (+ n 1))]
      (loop [i 0]
        (when (< i n)
          (__vs-frameSetSlotInt ns i (__vs-frameSlotInt s i))
          (recur (+ i 1))))
      (__vs-frameSetSlotInt ns n slot)
      ns)))

;; ── Scope (SFRAME: 0 parent · 1 nextSlot · 2 isLoop · 3 isFn · 4 bindings · 5 closedOver)
(defn -sframe-new [parent-abs next-slot]
  (let [f (__vs-frameCreate -SFRAME-TK 6)]
    (__vs-frameSetSlotOff f 0 parent-abs)
    (__vs-frameSetSlotInt f 1 next-slot)
    (__vs-frameSetSlotInt f 2 0)
    (__vs-frameSetSlotInt f 3 0)
    (__vs-frameSetSlotOff f 4 0)
    (__vs-frameSetSlotOff f 5 0)
    f))
(defn sc-new [] (-sframe-new 0 0))
(defn sc-parent [s]
  (let [p (__vs-frameSlotOff (-sf s) 0)]
    (if (= 0 p) nil p)))
(defn sc-next-slot [s] (__vs-frameSlotInt (-sf s) 1))
(defn sc-loop? [s] (not (= 0 (__vs-frameSlotInt (-sf s) 2))))
(defn sc-fn? [s] (not (= 0 (__vs-frameSlotInt (-sf s) 3))))
(defn sc-set-next-slot! [s n] (do (__vs-frameSetSlotInt (-sf s) 1 n) nil))
(defn sc-set-loop! [s b] (do (__vs-frameSetSlotInt (-sf s) 2 (if b 1 0)) nil))
(defn sc-set-fn! [s b] (do (__vs-frameSetSlotInt (-sf s) 3 (if b 1 0)) nil))
;; child — `new Scope(this)`: parent link + the parent's nextSlot.
(defn sc-child [s]
  (let [a (-sf s)]
    (-sframe-new a (__vs-frameSlotInt a 1))))
;; fnChild — child + isFn; an explicit startSlot overrides nextSlot.
(defn sc-fn-child [s start-slot]
  (let [c (sc-child s)]
    (sc-set-fn! c true)
    (when (not (nil? start-slot)) (sc-set-next-slot! c start-slot))
    c))
(defn sc-loop-child [s]
  (let [c (sc-child s)]
    (sc-set-loop! c true)
    c))
;; the binding entry stored under name in THIS frame (no chain walk), or nil.
(defn sc-binding [s name]
  (let [b (-map-get-off (__vs-frameSlotOff (-sf s) 4) name)]
    (if (= 0 b) nil b)))
;; bind — `slot = nextSlot++; entry = {slot, type[, rest]}; bindings.set(name, entry)` → slot
(defn sc-bind! [s name type rest]
  (let [a (-sf s)
        slot (__vs-frameSlotInt a 1)]
    (__vs-frameSetSlotOff a 4 (-map-put (__vs-frameSlotOff a 4) name (-sbind-new slot type rest nil) 0))
    (__vs-frameSetSlotInt a 1 (+ slot 1))
    slot))
;; bindSelf — `bindings.set(name, {slot, type:'fnself'})` (nextSlot untouched)
(defn sc-bind-self! [s name slot]
  (let [a (-sf s)]
    (__vs-frameSetSlotOff a 4 (-map-put (__vs-frameSlotOff a 4) name (-sbind-new slot "fnself" false nil) 0))
    nil))
(defn sc-closed-over-add! [s slot]
  (let [a (-sf s)]
    (__vs-frameSetSlotOff a 5 (-slotset-add (__vs-frameSlotOff a 5) slot))
    nil))
(defn sc-closed-over-count [s]
  (let [c (__vs-frameSlotOff (-sf s) 5)]
    (if (= 0 c) 0 (__vs-frameCount c))))
(defn sc-closed-over-at [s i] (__vs-frameSlotInt (__vs-frameSlotOff (-sf s) 5) (bit-or (+ i 0.0) 0)))   ;; the index form (see nsmod-at)
;; lookup — the chain walk with the fn-boundary capture:
;;   local = bindings.get(name); if local → {...local, scope:'local'}
;;   parent → found = parent.lookup(name); if found && found.scope=='local' && isFn → closedOver.add(found.slot); found
;;   else nil
(defn sc-lookup [s name]
  (let [a (-sf s)
        local (-map-get-off (__vs-frameSlotOff a 4) name)]
    (if (not (= 0 local))
      (-sbind-tag-local local)
      (let [p (__vs-frameSlotOff a 0)]
        (if (= 0 p)
          nil
          (let [found (sc-lookup p name)]
            (when (and (not (nil? found))
                       (= (bind-scope found) "local")
                       (not (= 0 (__vs-frameSlotInt a 3))))
              (sc-closed-over-add! a (bind-slot found)))
            found))))))

;; ── NsContext (NSCTX: 0 name · 1 aliases · 2 defs · 3 refers · 4 imports ·
;;    5 jsModules · 6 gitDeps · 7 wasmModules · 8 witModules · 9 meta)
(defn nsc-new [name]
  (let [x (__vs-frameCreate -NSCTX-TK 10)]
    (__vs-frameSetSlotStr x 0 (if (nil? name) "user" name))
    (loop [i 1]
      (when (< i 10)
        (__vs-frameSetSlotOff x i 0)
        (recur (+ i 1))))
    x))
(defn nsc-name [ns] (__vs-frameSlotStr (-nx ns) 0))
(defn nsc-defs-has? [ns nm] (-nameset-has? (__vs-frameSlotOff (-nx ns) 2) nm))
(defn nsc-resolve-alias [ns alias] (-map-get-str (__vs-frameSlotOff (-nx ns) 1) alias))
(defn nsc-resolve-refer [ns sym] (-map-get-str (__vs-frameSlotOff (-nx ns) 3) sym))
(defn nsc-import-get [ns nm] (-map-get-str (__vs-frameSlotOff (-nx ns) 4) nm))
;; resolve — `defs.has(sym) ? name/sym : refers[sym] || null`
(defn nsc-resolve [ns sym]
  (if (nsc-defs-has? ns sym)
    (str (nsc-name ns) "/" sym)
    (nsc-resolve-refer ns sym)))
(defn nsc-add-def! [ns nm]
  (let [x (-nx ns)]
    (__vs-frameSetSlotOff x 2 (-nameset-add (__vs-frameSlotOff x 2) nm))
    nil))
(defn nsc-add-alias! [ns alias target]
  (let [x (-nx ns)]
    (__vs-frameSetSlotOff x 1 (-map-put (__vs-frameSlotOff x 1) alias target 1))
    nil))
(defn nsc-add-refer! [ns sym qn]
  (let [x (-nx ns)]
    (__vs-frameSetSlotOff x 3 (-map-put (__vs-frameSlotOff x 3) sym qn 1))
    nil))
(defn nsc-add-import! [ns nm qn]
  (let [x (-nx ns)]
    (__vs-frameSetSlotOff x 4 (-map-put (__vs-frameSlotOff x 4) nm qn 1))
    nil))
;; meta — the (ns …) metadata map FORM (a reader map form offset), or nil.
(defn nsc-set-meta! [ns m] (do (__vs-frameSetSlotOff (-nx ns) 9 m) nil))
(defn nsc-meta [ns]
  (let [m (__vs-frameSlotOff (-nx ns) 9)]
    (if (= 0 m) nil m)))
;; module LIST-forms of NSMOD blocks (0 ⇒ empty); nsmod-count/-at iterate.
(defn nsc-js-modules [ns] (__vs-frameSlotOff (-nx ns) 5))
(defn nsc-git-deps [ns] (__vs-frameSlotOff (-nx ns) 6))
(defn nsc-wasm-modules [ns] (__vs-frameSlotOff (-nx ns) 7))
(defn nsc-wit-modules [ns] (__vs-frameSlotOff (-nx ns) 8))
(defn nsmod-count [l] (if (= 0 l) 0 (__vs-frameCount l)))
(defn nsmod-at [l i] (__vs-frameSlotOff l (bit-or (+ i 0.0) 0)))   ;; the index form: a by-name index may be a boxed f64 (jit_wasm.vs -acc-nth, 2026-09-25)
;; NSMOD (one shape, union over the 4 kinds): 0 kind (1 js · 2 git · 3 wasm · 4 wit)
;; · 1 ns/specifier · 2 alias · 3 from · 4 repo|wit · 5 sha|world · 6 tag|interface
;; · 7 branch · 8 version · 9 pinFlags
(defn nsmod-kind [m] (__vs-frameSlotInt m 0))
(defn nsmod-ns [m] (__vs-frameSlotStr m 1))
(defn nsmod-alias [m] (__vs-frameSlotStr m 2))
(defn nsmod-from [m] (__vs-frameSlotStr m 3))
(defn nsmod-wit [m] (__vs-frameSlotStr m 4))
(defn nsmod-repo [m] (__vs-frameSlotStr m 4))
(defn nsmod-world [m] (__vs-frameSlotStr m 5))
(defn nsmod-sha [m] (__vs-frameSlotStr m 5))
(defn nsmod-interface [m] (__vs-frameSlotStr m 6))
(defn nsmod-tag [m] (__vs-frameSlotStr m 6))
(defn nsmod-branch [m] (__vs-frameSlotStr m 7))
(defn nsmod-version [m] (__vs-frameSlotStr m 8))

;; ── the three pure helpers the parse family calls ──
;; WAVE 7 LANE R: these carried the HOST spelling (`__vs-toStr` / `__vs-orNull`
;; / `__vs-throwErr`) even though wave 6 gave them native bodies here, so the
;; committed pair still routed all 13 call heads out to u.f1 host imports and
;; the source census counted them LIVE. Renamed to the module's own `sc-*`
;; vocabulary: the calls are in-module on every leg and the host spelling has
;; ZERO live sites. Bodies unchanged.
;; sc-to-str — JS `String(x)`: nil ⇒ "null" (String(null)); a string is itself; a
;; number renders as str does.
(defn sc-to-str [x] (if (nil? x) "null" (str x)))
;; sc-or-null — JS `x || null`: the JS-FALSY test spelled out (nil · false · 0 ·
;; "" · NaN ⇒ nil), never Clojure truthiness (0 and "" are truthy here).
(defn sc-or-null [x]
  (if (nil? x) nil
    (if (= x false) nil
      (if (= x 0) nil
        (if (= x "") nil
          (if (not (= x x)) nil x))))))
;; sc-throw! — `throw new Error(msg)`; in-module a throw is the trap.
(defn sc-throw! [msg] (throw (js/Error. msg)))

;; ── module records (NSMOD, 13 slots since wave 6: 0 kind · 1 ns/specifier · 2 alias
;;    · 3 from · 4 repo|wit · 5 sha|world · 6 tag|interface · 7 branch · 8 version ·
;;    9 pinFlags (sha 1 · tag 2 · branch 4 · version-present 8) · 10 refers
;;    (LIST-form of names, 0 ⇒ none) · 11 bind · 12 memory (form offsets, 0 ⇒ none))
(def -NSMOD-TK 1313689412)     ;; 'NMOD'
(def -FORM-LIST-TK 1818850164) ;; 'list'
;; LIST-form append (rebuild n+1; 0 ⇒ empty) — offsets / names
(defn -list-append-off [l off]
  (let [n (if (= 0 l) 0 (__vs-frameCount l))
        nl (__vs-frameCreate -FORM-LIST-TK (+ n 1))]
    (loop [i 0]
      (when (< i n)
        (__vs-frameSetSlotOff nl i (__vs-frameSlotOff l i))
        (recur (+ i 1))))
    (__vs-frameSetSlotOff nl n off)
    nl))
;; ── form-vec-from-acc — a 'vec ' FORM block over an accumulator ─────────
;; WAVE 9 LANE A9 unit 2 (2026-09-10). The children producer the analyzer's
;; `__vs-mkFormVec` host body was (analyzer_host.vs:813): resolve the
;; accumulator, then `formVecCreate` over the child offsets — kernel_collections.vs:714, the
;; FORM layout every frame here uses (tk@+0 · count@+16 · slots@+24+4i), so
;; it is `__vs-frameCreate` with the 'vec ' typekey and one `frameSetSlotOff`
;; per child, the same primitives the SFRAME/NSCTX producers above use.
;; The accumulator reads are `__vs-alen` / `__vs-formNth`: on the Node leg
;; both resolve a vec-accum handle (scope_host.vs alen / agetSlab ->
;; knc resolveAccum); hostless they are `$fc` / `$fnth`, whose T_VEC arms
;; read the kernel-vec accumulator (program-runtime.wat). Slots hold the child
;; values RAW (an ANODE offset, a slot int) — `$mv`/`form_from_vec`'s slot
;; ABI and `formVecCreate`'s `-toI32` — so both legs mint the block the
;; ANODE consumers already read. It lives here and not in analyzer.vs because
;; the frame primitives are the scope runtime's bridges on the Node leg.
;; The typekey is the LITERAL 1986356000 ('vec ', kernel_collections.vs FORM_VEC_TYPEKEY),
;; not a `def`: a new def would be a var the landed pair never interned, and
;; the boot tier's `bk` keys can only name interned strings (interpreter.wat).
;; WIRED 2026-09-14: `vs.analyzer/vs--form-vec` calls this at every children-list
;; site (23 repoints). The one prerequisite that was not "registration" is that
;; every child copied out of the accumulator must ALREADY be an anode offset or
;; a slot int: `__vs-frameSetSlotOff` stores `(bit-or child 0)`, so a plain JS
;; `{op}` node would land as 0 and read back as a nil child (measured on the
;; JS-text leg's quote twin, 2026-09-14). The analyzer's JS-text leg now mints
;; every node bottom-up (jit.vs's five ctor twins emit analyzer_host rows), so
;; nothing here coerces — and nothing here can: this file has no host reach.
(defn form-vec-from-acc [acc]
  (let [n (if (nil? acc) 0 (__vs-alen acc))
        b (__vs-frameCreateForm 1986356000 n)]
    (loop [i 0]
      (when (< i n)
        (__vs-frameSetSlotOff b i (__vs-formNth acc i))
        (recur (+ i 1))))
    b))

(defn -strlist-append [l s]
  (let [n (if (= 0 l) 0 (__vs-frameCount l))
        nl (__vs-frameCreate -FORM-LIST-TK (+ n 1))]
    (loop [i 0]
      (when (< i n)
        (__vs-frameSetSlotOff nl i (__vs-frameSlotOff l i))
        (recur (+ i 1))))
    (__vs-frameSetSlotStr nl n s)
    nl))
;; Act 1 closing batch (2026-09-12): the NSMOD builder is THREE <=5-operand steps. A static
;; call wider than six operands rides the h.Y apply-by-name leg in the uni frame (jit_wasm.vs
;; P34: u.f0..f6 cap at 6 — -nsmod-head's 8 operands and the 8-operand nsc-add-git-dep! /
;; nsc-add-wit-module! calls were the census's three analyzer_scope.vs host crossings on the
;; analyze path), so every composed call here stays on direct sibling calls: (-nsmod-new)
;; mints the 13-slot frame, (-nsmod-head! m kind ns alias from) writes slots 0-3,
;; (-nsmod-mid! m s4 s5 s6 s7) slots 4-7, (-nsmod-tail m …) slots 8-12. Rule 12: the
;; composition full-inits every slot; no step is a complete value on its own.
(defn -nsmod-new [] (__vs-frameCreate -NSMOD-TK 13))
(defn -nsmod-head! [m kind ns alias from]
  (__vs-frameSetSlotInt m 0 kind)
  (__vs-frameSetSlotStr m 1 ns)
  (__vs-frameSetSlotStr m 2 alias)
  (__vs-frameSetSlotStr m 3 from)
  m)
(defn -nsmod-mid! [m s4 s5 s6 s7]
  (__vs-frameSetSlotStr m 4 s4)
  (__vs-frameSetSlotStr m 5 s5)
  (__vs-frameSetSlotStr m 6 s6)
  (__vs-frameSetSlotStr m 7 s7)
  m)
;; the git pin mask (sha 1 · tag 2 · branch 4), computed at the parse site so the
;; six-operand nsc-git-dep-add! carries it as a value.
(defn -git-pin [sha tag branch]
  (+ (if (nil? sha) 0 1) (+ (if (nil? tag) 0 2) (if (nil? branch) 0 4))))
(defn -nsmod-tail [m version pin refers bind memory]
  ;; slots 8-12; returns the completed NSMOD offset.
  (__vs-frameSetSlotStr m 8 version)
  (__vs-frameSetSlotInt m 9 pin)
  (__vs-frameSetSlotOff m 10 refers)
  (__vs-frameSetSlotOff m 11 (if (nil? bind) 0 bind))
  (__vs-frameSetSlotOff m 12 (if (nil? memory) 0 memory))
  m)
;; addJsModule(spec, alias, refers, {version}) — record + alias + refers[r] = spec/r
(defn nsc-add-js-module! [ns spec alias refers version]
  (let [x (-nx ns)
        a (if (-truthy-str? alias) alias nil)]
    (__vs-frameSetSlotOff x 5 (-list-append-off (__vs-frameSlotOff x 5)
                                                 (-nsmod-tail (-nsmod-head! (-nsmod-mid! (-nsmod-new) nil nil nil nil) 1 spec a nil) version 8 refers 0 0)))
    (when a (nsc-add-alias! ns a spec))
    (register-refers ns spec refers)
    nil))
;; addGitDep(ns, alias, refers, {repo sha tag branch}) — pins present-flagged
;; six-operand form: m is an NSMOD frame with slots 4-7 (repo sha tag branch) already
;; written by the caller's (-nsmod-mid! (-nsmod-new) …); pin from (-git-pin …).
(defn nsc-git-dep-add! [ns nsname alias refers m pin]
  (let [x (-nx ns)
        a (if (-truthy-str? alias) alias nil)]
    (__vs-frameSetSlotOff x 6 (-list-append-off (__vs-frameSlotOff x 6)
                                                 (-nsmod-tail (-nsmod-head! m 2 nsname a nil) nil pin refers 0 0)))
    (when a (nsc-add-alias! ns a nsname))
    (register-refers ns nsname refers)
    nil))
;; the 8-param entry scope_host.vs routes to by name (:1231/:1233); its own calls are narrow.
(defn nsc-add-git-dep! [ns nsname alias refers repo sha tag branch]
  (nsc-git-dep-add! ns nsname alias refers (-nsmod-mid! (-nsmod-new) repo sha tag branch) (-git-pin sha tag branch)))
(defn nsc-add-wasm-module! [ns nsname alias from bind memory]
  (let [x (-nx ns)]
    (__vs-frameSetSlotOff x 7 (-list-append-off (__vs-frameSlotOff x 7)
                                                 (-nsmod-tail (-nsmod-head! (-nsmod-mid! (-nsmod-new) nil nil nil nil) 3 nsname alias from) nil 0 0 bind memory)))
    nil))
;; six-operand form: m carries slots 4-7 (wit world iface nil) from the caller.
(defn nsc-wit-module-add! [ns nsname alias from m memory]
  (let [x (-nx ns)]
    (__vs-frameSetSlotOff x 8 (-list-append-off (__vs-frameSlotOff x 8)
                                                 (-nsmod-tail (-nsmod-head! m 4 nsname alias from) nil 0 0 0 memory)))
    nil))
;; the 8-param entry scope_host.vs routes to by name (:1237).
(defn nsc-add-wit-module! [ns nsname alias from wit world iface memory]
  (nsc-wit-module-add! ns nsname alias from (-nsmod-mid! (-nsmod-new) wit world iface nil) memory))
(defn nsmod-refers [m] (__vs-frameSlotOff m 10))
(defn nsmod-bind [m] (let [v (__vs-frameSlotOff m 11)] (if (= 0 v) nil v)))
(defn nsmod-memory [m] (let [v (__vs-frameSlotOff m 12)] (if (= 0 v) nil v)))
(defn nsmod-pin-flags [m] (__vs-frameSlotInt m 9))
;; ---- end wave-6 lane R ----
