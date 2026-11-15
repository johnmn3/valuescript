;; core.vs — Round 6 first port (Plan #22).
;;
;; Side-by-side .vs port destination of src/vs/core.js. The
;; phase-by-phase port plan + per-fn strategies live in
;; src/vs/port-core-inventory.md.
;;
;; ─── Phase status ────────────────────────────────────────────
;;
;; Phase A — ✅ inventory + audit (`port-core-inventory.md`).
;; Phase B — ✅ feature-flag mechanism established in
;;            `src/vs/core.js`; no fn bodies port here. See
;;            "Why no fn bodies in Phase B" below.
;; Phase C — ✅ V.get / V.assoc / V.dissoc / V.update — 38 fns
;;            across get / assoc-update / transient / sorted
;;            families. Loader/dispatcher infrastructure live;
;;            AM dispatch shim preserves small-map perf.
;; Phase D — ✅ V.nth / V.conj / V.pop / V.assoc-n + seq — 58 fns
;;            across vec/list direct (7), seq+iteration core
;;            (14), chunked+lazy+cons (11 callable; 4 class
;;            re-exports stay JS), lazy combinators (16),
;;            predicate scans + close-out (6). Decision 1
;;            (lazy-seq classes JS-side), Decision 2 (subvec via
;;            JS public export, no kernel RRB-subvec primitive),
;;            Decision 3 (chunk-buffer mutation stays inside
;;            lazy realizer) all confirmed at runtime.
;; Phase E — ✅ THIS COMMIT — atom-CAS surface declarations added
;;            below. Per Decision 1 (FFI shim), the .vs `(defn ...)`
;;            forms route back to the JS bodies in `core.js` via the
;;            dispatcher seam; atom-CAS isn't in kernel-22 so we
;;            cannot lower to kernel primitives this round. The .vs
;;            forms are the port-shape contract Phase G honors when
;;            it retires `core.js`. Counter probes on the JS side
;;            already observe the `VS_CORE_IMPL=vs` axis on every
;;            E-fn entry.
;; Phase F — ✅ JS-interop boundary + str / type / proto / higher-order.
;;            Commit 1: F.i extraction. 17 platform-only fns moved
;;            to `src/vs/core_platform.js` (leaf, no core.js imports).
;;            Commit 2: F.ii printer + equality — 8 fns
;;            (`prStr`, `str`, `println`, `clj→js`, `js→clj`,
;;            `_typeId`, `_EQ_`, `identical?`). Un-mungeable
;;            JS-export names get F2_SYNONYMS registrations.
;;            Commit 3: F.ii typed arrays + slab containers — 22 fns.
;;            Commit 4: F.ii slab structs + type system + protocols
;;            — 24 fns. defType is the heaviest single port
;;            (240 LOC factory) — Decision 2 path-A shim.
;;            Commit 5 (this commit): F.ii higher-order combinators
;;            (identity, constantly, comp, partial, complement,
;;            apply, empty?) + 14 alias re-exports + Phase F
;;            close-out. Total Phase F surface: 17 platform +
;;            8 printer + 22 arrays + 24 types + 7 higher-order
;;            + 14 aliases = 92 declarations.
;; Phase G — pending — retire `core.js`.
;;
;; ─── Why the smoke fn is the cover-commit deliverable ────────
;;
;; Phase C's cover commit ships the architectural seam from
;; Phase B's flag mechanism through to "this can route a real
;; .vs fn." The seam has three moving parts in `core.js`:
;;
;;   1. `_maybeWireVsCoreImpl()` — one-shot loader that
;;      compiles + jit-evals this file into a private runtime
;;      under the `vs.core` namespace.
;;   2. `_vsCoreImplDispatch` — the JS-side dispatch table
;;      mapping each ported V.* name to its compiled .vs fn.
;;   3. `_inVsDispatch` — re-entrancy guard so a .vs body that
;;      calls back through the runtime's high-level surface
;;      (e.g. `(assoc m k v)`) does not infinitely recurse
;;      through the JS export.
;;
;; The smoke fn `(defn smoke-c [] 42)` is the minimal proof
;; that all three pieces are wired correctly. Subsequent
;; commits in Phase C add the get / assoc / dissoc / update /
;; transient / sorted families — each one a `(defn …)` here
;; plus a `_vsCoreImplDispatch.fnname = …` in `core.js` plus
;; a per-fn parity test that runs the fn under both
;; `VS_CORE_IMPL=js` and `VS_CORE_IMPL=vs` and asserts
;; identical output.
;;
;; ─── Why no fn bodies in Phase B ─────────────────────────────
;;
;; Every Phase-B export named in `port-core-inventory.md` (the
;; `runtime-atom-*` family, `Ref`/`isRef`, the `*-init-phase`
;; module-state accessors, `slab`, `setJsKeyEqDeep`) requires
;; either:
;;
;; (a) the kernel atom-CAS primitive surface — not in the
;;     kernel-22 list at `src/vs/kernel/prelude.vs:12-21`, and
;;     adding it is a kernel-side slice expressly forbidden by
;;     Plan #22 Hard Rule 1 ("no kernel changes"), or
;;
;; (b) JS-side module state (`_slab`, `_initPhase`,
;;     `_isWorkerThread`, `_jsKeyEqDeep`, the `Ref` JS class)
;;     that has no slab-resident representation today.
;;
;; Phase B's actual deliverable is the **architectural seam** —
;; the `VS_CORE_IMPL=js|vs` flag in `src/vs/core.js`'s init path,
;; the public probes (`getVsCoreImpl`, `vsCoreImplStats`), and
;; the test-reset hook (`_resetVsCoreImplForTests`).
;;
;; ─── Hard rules (cross-reference) ────────────────────────────
;;
;; CLAUDE.md §4a — solution code lives in `.vs`. `core.js` is
;;   stdlib-implementation (slab-op surface), so the §4a check
;;   does not require this port; Round 6 does it strategically.
;; Plan #22 §1 — no kernel changes from this port. Any kernel-
;;   primitive gap we hit gets filed as a separate slice; we do
;;   not patch the kernel inline.
;; Plan #22 §2 — feature-flag both paths green at every phase
;;   boundary. Phase B's flag default is `js`; Phase C's
;;   per-fn ports keep both paths green via the per-fn parity
;;   test contract.
;; Plan #22 §5 — Track E workarounds stand. Don't try to close
;;   E.5 / E.15 inside this port.

(ns vs.core)

;; ── Phase C cover-commit smoke ───────────────────────────────
;;
;; smoke-c — the trivial `(defn …)` that Phase C's cover commit
;; uses to verify the loader + dispatcher seam is wired. The
;; test in `test/v_phase_c_smoke_test.mjs` calls this through
;; `_vsCoreImplDispatch.smoke_c()` and asserts it returns 42.
;; If this fn ever gets harder to call, the dispatcher seam is
;; broken — fix the seam, don't add complexity to the smoke fn.

(defn smoke-c [] 42)

;; ── Phase C — get family (read-side + trivial constructors) ──
;;
;; Per `port-core-inventory.md` §1 "Phase C — V.get / V.assoc /
;; V.dissoc / V.update" → "get family" entry: `js-obj`,
;; `hash-map`, `get`, `count`, `keys`, `vals`, `contains?`,
;; `vector`, `hash-set`, `list`, `disj`.
;;
;; Each .vs body is a Clojure-shape wrapper that delegates to
;; the runtime symbol of the same name. The runtime resolves
;; e.g. `(get coll k)` → `$.get` → `V.get` (the JS export in
;; `src/vs/core.js`). When that JS export sees the
;; `VS_CORE_IMPL=vs` flag AND `_inVsDispatch === 0`, it routes
;; into the .vs body via `_vsCoreImplDispatch.get` — but the
;; dispatcher bumps `_inVsDispatch` first, so the body's inner
;; `(get …)` call falls through to the JS impl. No infinite
;; recursion; one .vs frame per outer call.
;;
;; The bodies look trivial because the Phase C contract is
;; per-fn parity, not "rewrite the type-dispatch in .vs."
;; Type-dispatch fns (get / count / keys / vals / contains? /
;; disj) inspect the slab type byte; without exposing
;; `eve.readU8` to the runtime (which Hard Rule 4 forbids in
;; this port — `runtime.js` stays untouched), the .vs side
;; can't reproduce that dispatch. Sub-phase D / F can fold the
;; type-dispatch into .vs once the broader runtime surface
;; lands. Today: real `(defn …)` entries, real dispatch table,
;; real parity tests; the inner work still happens in JS.
;;
;; Constructors (`js-obj`, `hash-map`, `vector`, `hash-set`,
;; `list`) are also pass-through. Their JS impls do slab-side
;; allocation through `eve.amCreate` / `eve.hmCreate` /
;; `eve.vecCreate` / `eve.setCreate` / `eve.listCreate` —
;; primitives the .vs surface doesn't expose. Same shape as
;; type-dispatch fns: route in, fall through.
;;
;; The AM dispatch shim (`_isArrayMapColl` in `core.js`) makes
;; the get / assoc / dissoc / update family commits skip
;; ArrayMap inputs — but pass-through bodies don't need that
;; gate this commit (the JS impl re-dispatches anyway). The
;; gate earns its keep when commit 3's assoc/dissoc bodies
;; carry real branching.

;; Naming convention: each .vs port gets a `vs-` prefix
;; (`vs-get`, `vs-assoc`, etc.) so the body can call the
;; runtime's same-named symbol — `(get coll k)` inside
;; `(defn vs-get …)` resolves to the runtime `$.get` (i.e.
;; `V.get` in `core.js`) rather than recursing into
;; `vs.core/get`. The JS-side dispatch table in `core.js`
;; registers each `vs-…` fn under the JS export's bare name
;; (`_vsCoreImplDispatch.get = ns['vs.core/vs-get']`), so
;; from the JS export's perspective the dispatch is
;; transparent. The re-entrancy guard catches the inner
;; runtime call and falls through to the JS impl.

(defn vs-js-obj [& kvs]
  ;; LEFT AS SHIM (Phase G): builds a plain JS object — platform-shape
  ;; output (`{}` + verbatim string keys + odd-args throw) with no slab
  ;; representation; G11 keeps the JS body as Bucket-A-adjacent.
  (apply js-obj kvs))

(defn vs-hash-map [& kvs]
  ;; ── Phase G de-delegation — the JS export handles odd-kvs validation
  ;; + the knc default-creation arm BEFORE routing, so this body owns
  ;; only the (even-kvs) eve arm. The prior `(loop … (assoc acc …) …)`
  ;; delegated `seq`/`assoc`/`first`/`next` to JS bodies; folding it into
  ;; the whitelisted `__vs-eveHashMapRawArr` adapter (the export's
  ;; post-validation eve arm verbatim — amCreate/amAssoc with the
  ;; ArrayMap→HAMT promotion) carries the whole even-kvs arm in core.vs
  ;; with no gated core op.
  (__vs-eveHashMapRawArr kvs))

;; ── Phase G — real read-dispatch bodies (G5) ─────────────────
;;
;; The read family dispatches on the slab type-byte (__vs-typeByte,
;; shipped in G4) to thin slab-arm leaves that mirror the JS
;; switch arms verbatim; deftype (>=0x40), ArrayMap (AM-shimmed in
;; the export guards), knc (materialized pre-route), and every
;; non-slab rep (JS arrays/strings/objects/transients/seqs) defer
;; to the full JS leaf via the *Fallback bindings (re-entrancy
;; guard). Type bytes: 0xED=237 map, 0x12=18 vec, 0xEE=238 set,
;; 0x13=19 list, 0x1A=26 slab-struct.

(defn vs-get
  ;; wave-6 lane C2: the body is `-c2-get3` (lane block, end of file) — a
  ;; SINGLE-ARITY member, which is what the bake's member-arm rule can arm.
  ([coll k] (-c2-get2 coll k))
  ([coll k not-found] (-c2-get3 coll k not-found)))

(defn vs-count [coll]
  ;; ── Phase G — real slab-arm dispatch (G4): type-byte switch over
  ;; the per-type count leaves (__vs-typeByte is the slab type-byte
  ;; read the doc's G4/G5 rows call for). knc Refs are materialized
  ;; and ArrayMaps AM-shimmed in the JS export BEFORE routing.
  ;; Non-slab reps (JS arrays/strings incl. the keyword/symbol
  ;; throws, seqs, deftype backing maps) defer to the full JS leaf
  ;; via __vs-countFallback (re-entrancy guard).
  ;; ── PKG (lazy-family keystone) — Cons/seq-walk arm. A `Cons` chain
  ;; (a `vs-seq` result, or an eager `concat`/`map`/`filter` output) has
  ;; NONE of the slab type-bytes (`__vs-typeByte` → -1 on a non-Ref js
  ;; object), so it fell to the stubbed `__vs-countFallback` → RED under
  ;; the S8 arm-off. Mirror JS `count`'s `isSeq` walk (core.js:3511 — a
  ;; `first`/`rest` loop) with the whitelisted pure carrier `__vs-consRest`
  ;; (the tail is a `Cons` or nil), counting each cell. This is the shared
  ;; seq-count infra the lazy family (concat/map/filter) needs — value/
  ;; slab-based, no module state, rule-11 clean. Non-Cons non-slab reps
  ;; (lazy carriers / strings / js-arrays) still → `__vs-countFallback`.
  (let [tb (__vs-typeByte coll)]
    (if (= tb 237) (__vs-hmCount coll)        ;; 0xED T_MAP
      (if (= tb 22) (__vs-amCount coll)       ;; 0x16 T_ARRAYMAP (R6-1-READ)
      (if (= tb 18) (__vs-vecCount coll)      ;; 0x12 T_VEC
        (if (= tb 238) (__vs-setCount coll)   ;; 0xEE T_SET
          (if (= tb 19) (__vs-listCount coll) ;; 0x13 T_LIST
            ;; ── PKG (lazy-family) — seq walk with byte-parity to JS
            ;; `count`'s `isSeq` path (core.js:3511, a `_toSeq`/`_rest`
            ;; loop). A pure `Cons` chain (a `vs-seq`/`concat` result) AND a
            ;; `LazySeq` head/tail (a `map`/`filter` result) are both
            ;; walked here: the inner loop forces any `LazySeq` to its
            ;; realized head (`__vs-lazyRealize` runs the `.vs`
            ;; `vs-map-lazy`/`vs-filter-lazy` thunk — LOGIC in core.vs),
            ;; then the outer loop steps the `Cons` via the pure
            ;; `__vs-consRest`. A forced head that is NOT a node has no
            ;; `.vs` carrier arm, so its REMAINDER defers to the JS leaf
            ;; `__vs-countFallback` (byte-parity in production, honest RED
            ;; under the S8 arm-off). Value/carrier-based, rule-11 clean.
            ;; ── wave-6 lane C1 (unit 1) — ONE seq-node protocol. A realized
            ;; node answers `__vs-isCons` / `__vs-consFirst` / `__vs-consRest`
            ;; whether the host minted it as a Cons or as a chunked node (the
            ;; host protocol serves a chunked node's live chunk head-first, one
            ;; element per step); a `LazySeq` forces through `__vs-lazyRealize`.
            ;; The chunk-shaped names (isChunkedCons / chunkedChunkArr /
            ;; chunkedMore) are gone from the corpus: the hostless rep is the
            ;; kernel lazy family (lazy.vs: a plain cons IS a one-element
            ;; chunked-cons), so the walkers never need a second node shape.
            ;; A forced head that is not a node still defers its REMAINDER to
            ;; the JS leaf.
            (if (or (vs--c1-node? coll) (vs--c1-lazy? coll))
              (loop [cur coll n 0]
                (let [c (loop [x cur]
                          (if (vs--c1-lazy? x) (recur (__vs-lazyRealize x)) x))]
                  (if (nil? c)
                    n
                    (if (vs--c1-node? c)
                      (recur (__vs-consRest c) (+ n 1))
                      (+ n (vs--c1-count-rest c))))))
              (vs--count-nonslab coll)))))))))

;; ── C-13 arm audit — the NON-SLAB arms of `count`, ported off
;; `__vs-countFallback`. Mirrors the JS export's post-`isSeq` tail
;; (`core_host.js:4846-4895`) arm for arm, in its order, using only interop the
;; tree already uses from `.vs` (`js/Array.isArray` at `core.vs:544`,
;; `(.-_type …)` per the `(.-_val vol)` precedent at `:3644`, `(throw (js/Error. …))`
;; at `:1486`) — NO new `__vs-` bridge, so the ratchet's bridge axis is untouched.
;;
;; Arms, in the JS body's order: nil → 0 · JS array (js-map/sorted-map ⇒
;; length/2, js-set/sorted-set ⇒ length, else length) · string (a keyword ':'
;; and a symbol '\x01' THROW, per Clojure; else length) · plain JS object ⇒
;; key count · anything else ⇒ the same TypeError text the JS body raises.
;; NOTE on the array arm: the JS body spells THREE branches
;; (`_isJsMapLike` ⇒ `length / 2`, `_isJsSetLike` ⇒ `length`, else `length`,
;; `core_host.js:4850-4852`) but the last two have IDENTICAL bodies, so the
;; `.vs` collapses them to one `else`. That is equivalence-preserving, not a
;; dropped arm — `js-set`/`sorted-set` still answer `length`.
;;
;; TWO ARMS STAY ON THE FALLBACK, both with a measured reason, neither fakeable:
;;   · **deftype backing map** (type-byte ≥ 0x40, `core_host.js:4879-4884`) needs
;;     the instance's backing-map offset and an `hmCount` over it. No bridge
;;     exposes that: `__vs-deftypeGetField` reads ONE field, not the map. Adding
;;     one is not line-neutral against `.wasm-ratchet`, so it is an operator
;;     call, not a lane call.
;;   · **transients** (`TransientMap`/`Vector`/`Set` class state) are C-12, which
;;     the census records as BOUNCE-not-port. Both legs throw the same TypeError
;;     here today, so the arm is already at parity; it is listed so no one reads
;;     the fallback as an oversight.
;; The `_type`-tagged sub-branches below are written to CONTRACT but cannot be
;; verified at this tip: the vs1 arg marshal destroys `_type` at the seam (the
;; audit's defect 1), so a tagged array arrives re-tagged `'vector'`. Untagged
;; arrays — the common case — are verifiable and correct.
(defn vs--count-nonslab [coll]
  (if (nil? coll)
    0
    (if (js/Array.isArray coll)
      (let [t (.-_type coll)]
        (if (or (= t "js-map") (= t "sorted-map"))
          (/ (alength coll) 2)
          (alength coll)))
      (if (= (__vs-jsTypeof coll) "string")
        (let [c0 (__vs-charCode0 coll)]
          (if (= c0 58)
            (throw (js/TypeError. "count: can't apply to keyword"))
            (if (= c0 1)
              (throw (js/TypeError. "count: can't apply to symbol"))
              (.-length coll))))
        ;; wave-6 lane K (2026-09-08): a plain JS object is a JS-HEAP class — no slab
        ;; read can exist for it; the JS leaf (`__vs-countFallback`, C2) owns it. The
        ;; `js/Object.keys` + `.-constructor` reads leave the corpus with this.
        (vs--c1-count-rest coll)))))

;; ── port3/vocab OWNER DESIGN (ruling №1; STAGED, NOT ARMED) — js/Object.keys
;; (×2: count above, keys-vals below), js/Object.values (×1), and the bare
;; js/Object constructor-identity guards (×2: `(= (.-constructor coll)
;; js/Object)` here and at the keys/vals dispatch). All five sites live ONLY on
;; the nonslab plain-JS-object map leg, behind that same constructor guard. A
;; plain-object map is a JS-HEAP value — no in-module read can exist for it, so
;; the owner is CO-RETIREMENT, not a shim: when the map rep is slab-total
;; (CLOSING §3 step 3's slab legs), every value reaching keys/vals/count is a
;; HAMT/ArrayMap/knc block, the guard branch is dead code, and the three names
;; delete with it. Until then the sites stay host-routed by design — a partial
;; native split would preserve the callee names (surface-preserving, the F1(c)
;; lesson) and move nothing.
;; ── C-13 arm audit — the `'list'` tag every keys/vals result carries. The JS
;; bodies stamp `ks._type = 'list'` on every array they hand back
;; (`core_host.js:4933`, `:4964`, `:4978`, and the vals twins), and the tag is
;; semantic, not cosmetic — `render`/`prStr` and the `_isJsMapLike` family key
;; on `_type`. `(set! (.-prop o) v)` is supported from `.vs` and already used in
;; the tree (`jit_wasm.vs:70` `uni-mark`), so the stamp needs no bridge.
(defn vs--tag-list [a] (vs--c1-tag a "list"))

;; ── C-13 arm audit — shared non-slab tail for `keys` and `vals`, ported off
;; `__vs-keysFallback` / `__vs-valsFallback`. `col` picks the column: 0 = keys,
;; 1 = vals, which is exactly how the JS bodies differ (`coll[i]` vs
;; `coll[i + 1]`; `e[0]` vs `e[1]`; `Object.keys` vs `Object.values`) — one
;; helper instead of two near-identical ones, since every arm is column-symmetric.
;;
;; Arms, in the JS bodies' order (`core_host.js:4919-4982` / `:5005-5062`):
;; nil → nil · string (empty → nil, else the ISeq TypeError) · js-map/sorted-map
;; tagged array → that column, `'list'`-tagged, nil when empty · other js array →
;; the map-entry extraction (`e[col]` for array elements, undefined dropped) ·
;; plain JS object → its keys/values, `'list'`-tagged · a non-map slab Ref
;; (vec/set/list) → nil, per "keys on a non-map returns nil rather than throwing"
;; · scalars → the ISeq TypeError.
;;
;; ONE ARM STAYS ON THE FALLBACK, measured, not fudged: **deftype backing map**
;; (type-byte ≥ 0x40, `core_host.js:4944-4956` / `:5026-5038`) needs the
;; instance's backing-map offset plus an `hmKeys`/`hmVals` over it, and no bridge
;; exposes that (`__vs-deftypeGetField` reads ONE field, not the map). Adding one
;; is not line-neutral against `.wasm-ratchet`, so it is an operator call.
;; As with `count`, the `_type`-tagged sub-branches are written to CONTRACT but
;; are masked at this tip by the vs1 marshal's `_type` loss (audit defect 1).
(defn vs--keys-vals-nonslab [coll col]
  (if (nil? coll)
    nil
    (if (= (__vs-jsTypeof coll) "string")
      (if (= (.-length coll) 0)
        nil
        (throw (js/TypeError. "Don't know how to create ISeq from: string")))
      ;; wave-6 lane K (2026-09-08): a JS array (incl. the eve-era `_type`-tagged reps)
      ;; and a plain JS object are JS-HEAP classes — no slab read exists for them; the
      ;; JS leaf (`__vs-keysFallback` / `__vs-valsFallback`, C2) owns both, throwing its
      ;; own "Don't know how to create ISeq from" for a non-map object. The four
      ;; `js/Array.of` / `js/Object.keys` / `js/Object.values` sites leave with this.
      (if (js/Array.isArray coll)
        (if (= col 0) (vs--c1-keys-heap coll) (vs--c1-vals-heap coll))
        (if (__vs-isRef coll)
          ;; a slab Ref that is not 0xED/0x16 — the caller already dispatched
          ;; those. deftype (≥ 0x40) is the gated arm; every other Ref is nil.
          (if (>= (__vs-typeByte coll) 64)
            (if (= col 0) (vs--c1-keys-heap coll) (vs--c1-vals-heap coll))
            nil)
          (if (= col 0) (vs--c1-keys-heap coll) (vs--c1-vals-heap coll)))))))

(defn vs-keys [coll]
  ;; G5: HAMT arm in .vs; AM (0x16=22, R6-1-READ) via `__vs-amKeysArm`
  ;; (empty → nil, mirroring the JS `raw.length === 0` guard, core.js
  ;; :3671). C-13 arm audit: the non-slab tail is now `.vs` too
  ;; (`vs--keys-vals-nonslab`, column 0) — only the deftype backing map still
  ;; defers, for the bridge reason cited there.
  (let [tb (__vs-typeByte coll)]
    (if (= tb 237) (__vs-hmKeysArm coll)
      (if (= tb 22)
        (let [ks (__vs-amKeysArm coll)]
          (if (= (alength ks) 0) nil ks))
        (vs--keys-vals-nonslab coll 0)))))

(defn vs-vals [coll]
  ;; G5: HAMT arm in .vs; AM (0x16=22, R6-1-READ) via `__vs-amValsArm`
  ;; (empty → nil, JS `raw.length === 0` guard, core.js:3739). C-13 arm audit:
  ;; the non-slab tail is now `.vs` too (`vs--keys-vals-nonslab`, column 1).
  (let [tb (__vs-typeByte coll)]
    (if (= tb 237) (__vs-hmValsArm coll)
      (if (= tb 22)
        (let [vs (__vs-amValsArm coll)]
          (if (= (alength vs) 0) nil vs))
        (vs--keys-vals-nonslab coll 1)))))

(defn vs-contains? [coll k]
  ;; G5: map-key / set-membership (incl. the content-equal deep scan)
  ;; / vec-index arms in .vs; the rest → JS leaf.
  (let [tb (__vs-typeByte coll)]
    (if (= tb 237) (__vs-hmHasArm coll k)
      (if (= tb 22) (__vs-amContains coll k)   ;; 0x16 T_ARRAYMAP (R6-1-READ)
        (if (= tb 238) (__vs-setHasArm coll k)
          (if (= tb 18) (__vs-vecHasIdxArm coll k)
            (vs--c1-contains-rest coll k)))))))

(defn vs-vector [& items]
  ;; ── Phase G de-delegation — the conj loop is folded into the
  ;; whitelisted eve write-arm `__vs-conjSlabArm`, which conjes the whole
  ;; (storable) items array onto an empty eve vec seed. This is
  ;; byte-identical to the prior `(loop … (conj acc (first remaining)) …)`
  ;; (same vecCreateSmall([]) seed + N×vecConj), but carries NO gated
  ;; core op: no `(seq …)`, no `(conj …)`, no `(first …)` re-entering a
  ;; JS body. `__vs-conjSlabArm` returns nil iff some element is
  ;; non-eve-storable; ONLY then does the non-storable JS-array-rep arm
  ;; run (the `__vs-vectorFallback` leaf — gated under the S8 arm-off,
  ;; honest RED for that arm; the storable arm is GREEN, self-hosted).
  ;; The knc default-creation arm still runs in the JS export BEFORE
  ;; routing (the `into` precedent), so this body owns only the eve arm.
  (let [res (__vs-conjSlabArm (__vs-eveVectorRaw) items)]
    (if (nil? res)
      (vs--c1-vector-nonstorable items)
      res)))

(defn vs-hash-set [& items]
  ;; ── Phase G de-delegation — same shape as `vs-vector`: the dedup'ing
  ;; set-conj loop is folded into `__vs-conjSlabArm` over an empty eve
  ;; set seed (byte-identical to the prior conj-loop), carrying no gated
  ;; core op. Non-storable elements fall to the `__vs-hashSetFallback`
  ;; leaf (the tagged js-set rep) — gated under the S8 arm-off.
  (let [res (__vs-conjSlabArm (__vs-eveHashSetRaw) items)]
    (if (nil? res)
      (vs--c1-hash-set-nonstorable items)
      res)))

(defn vs-list [& items]
  ;; ── Phase G de-delegation — the prior tail-first recursion
  ;; (`vs--list-build`) delegated `conj`/`first`/`next` to JS bodies.
  ;; Fold it into `__vs-eveListRawArr` (the `list` export's post-route
  ;; eve arm verbatim: listCreate + reverse listConj — lists prepend, so
  ;; the reverse preserves argument order), carrying the whole arm in
  ;; core.vs with no gated core op.
  (__vs-eveListRawArr items))

;; ── R6d BIN-5 WRITE — SET (0xEE) deep-equality disj helpers. The JS `disj`
;; SET path (core.js:4687-4705) first tries native `eve.setDisj` (identity /
;; primitive value match); when that removes nothing AND the val is a Ref, it
;; reconstructs the set dropping the FIRST member deep-equal to the val. In
;; `.vs` the NET result is reproduced with the grounded `vs-equal` for the
;; member match: a set has UNIQUE members, so "drop first deep-equal" ≡ "drop
;; all deep-equal" — `.filter` out every `vs-equal` member, then rebuild the
;; set via `__vs-conjSlabArm` onto a fresh `__vs-eveHashSetRaw` seed (the same
;; builder `vs-hash-set` uses). Insertion order is preserved (the members walk
;; `__vs-setSeqArm` in order), so the rebuilt set is value-parity with the
;; oracle. Pure, no module state, `vs-equal` is the only comparison (rule 11).
(defn vs--set-disj-deep1 [st v]
  (let [members (__vs-setSeqArm st)
        kept (.filter members (fn [m] (not (vs-equal m v))))]
    (__vs-conjSlabArm (__vs-eveHashSetRaw) kept)))

(defn vs--set-disj-deep [st ks i]
  (if (>= i (alength ks))
    st
    (vs--set-disj-deep (vs--set-disj-deep1 st (aget ks i)) ks (+ i 1))))

;; True iff any disj arg is a slab Ref (`__vs-typeByte` >= 0) — the trigger
;; for the deep-equality rebuild (a primitive-only disj stays on the native
;; `__vs-setDisjArm` fast path, byte-parity with the JS `eve.setDisj` leg).
(defn vs--any-ref? [ks i]
  (if (>= i (alength ks))
    false
    (if (>= (__vs-typeByte (aget ks i)) 0)
      true
      (vs--any-ref? ks (+ i 1)))))

(defn vs-disj [coll & ks]
  ;; G6: primitive-element set-disj in .vs.
  ;; ── R6d BIN-5 — Ref-element deep-equality reconstruction is now carried in
  ;; `.vs` too (`vs--set-disj-deep` via `vs-equal`); a primitive-only disj
  ;; keeps the native `__vs-setDisjArm` fast path. Non-set colls → JS leaf.
  (if (= (__vs-typeByte coll) 238)
    (if (vs--any-ref? ks 0)
      (vs--set-disj-deep coll ks 0)
      (let [res (__vs-setDisjArm coll ks)]
        (if (nil? res)
          (apply __vs-disjFallback coll ks)
          res)))
    (apply __vs-disjFallback coll ks)))

;; ── Phase C — assoc / dissoc / update family ─────────────────
;;
;; Per `port-core-inventory.md` §1 "Phase C — get family":
;; `assoc`, `dissoc`, `update`, `assoc-in`, `get-in`, `merge`,
;; `select-keys`, `merge-with`, `frequencies`, `group-by`.
;;
;; Same `vs-` prefix convention as the get family — bodies call
;; the same-named runtime symbol; JS-side guard catches the
;; inner call and falls through to the JS impl. AM dispatch
;; shim in `core.js`'s assoc/dissoc/update guards keeps
;; ArrayMap inputs on the JS path.
;;
;; Some bodies use REAL Clojure structure (update / assoc-in /
;; get-in / merge / select-keys / merge-with / frequencies /
;; group-by) — composing `(assoc)` + `(get)` / `(reduce)`-style
;; idioms. The composed paths re-enter the JS runtime through
;; the guard for each inner call, so behavior matches the JS
;; impl exactly. assoc / dissoc are pass-through (their JS
;; impls do non-trivial type-dispatch + ArrayMap promotion that
;; .vs can't reproduce without exposing eve.* primitives).

;; ── Phase G — real write-dispatch bodies (G6) ────────────────
;;
;; Same architecture as the G5 reads: type-byte dispatch to slab-arm
;; leaves mirroring the clean JS arms (HAMT assoc/dissoc folds,
;; vec assoc-n/conj/pop, set conj/disj primitives, list conj/pop);
;; an arm returns nil to signal "fall back" (AM promote/demote,
;; conj-onto-map entry semantics, non-storable kv degrades to
;; js-map, deep-equality disj) — safe because the JS fallback
;; re-runs from the ORIGINAL persistent coll.

;; ── R6-1 WRITE — ArrayMap (0x16) fold helper for `vs-assoc`. Folds the
;; remaining kv pairs (host JS rest array `kvs`) onto an accumulator,
;; re-dispatching through `vs-assoc` each step so a promote-at-9 mid-fold
;; (AM → 0xED HAMT) routes subsequent kvs to the HAMT slab arm instead of
;; the AM arm. `alength`/`aget` index the native rest array (the same
;; host-array walk `vs-assoc-in` uses on a path).
(defn vs--am-assoc-rest [m kvs i]
  (if (>= i (alength kvs))
    m
    (vs--am-assoc-rest (-c2-assoc3 m (aget kvs i) (aget kvs (+ i 1)))
                       kvs (+ i 2))))

(defn vs-assoc [coll k v & kvs]
  ;; ── R6-1 WRITE — ArrayMap (0x16) arm. `__vs-amAssocArm` carries the
  ;; single-kv assoc with promote-at-9 (AM below 8 entries stays 0x16; the
  ;; 9th entry promotes to a 0xED HAMT — reproducing `_amAssocMaybePromote`
  ;; byte-for-byte); `vs--am-assoc-rest` folds any extra kvs through the
  ;; type-byte dispatch so a mid-fold promotion is honored. Direct-write
  ;; op-class: an AM assoc PRESERVES the AM rep below the boundary. Non-AM
  ;; colls keep the G6 `__vs-assocSlabArm` / JS-leaf path.
  ;; wave-6 lane C2: no rest args -> `-c2-assoc3` (lane block, end of file),
  ;; the 3-param member the bake can arm. The rest path is unchanged.
  (if (= (alength kvs) 0)
    (-c2-assoc3 coll k v)
    (if (= (__vs-typeByte coll) 22)
      (vs--am-assoc-rest (__vs-amAssocArm coll k v) kvs 0)
      (let [res (__vs-assocSlabArm coll k v kvs)]
        (if (nil? res)
          (apply __vs-assocFallback coll k v kvs)
          res)))))

;; ── R6-1 WRITE — ArrayMap (0x16) fold helper for `vs-dissoc`. Folds the
;; remaining keys (host JS rest array `ks`) off an AM accumulator via
;; `__vs-amDissocArm` (per-key `eve.amDissoc`; an AM dissoc never promotes,
;; so the rep stays 0x16 all the way down to an empty AM).
(defn vs--am-dissoc-rest [m ks i]
  (if (>= i (alength ks))
    m
    (vs--am-dissoc-rest (__vs-amDissocArm m (aget ks i)) ks (+ i 1))))

(defn vs-dissoc [coll & ks]
  ;; ── R6-1 WRITE — ArrayMap (0x16) arm folds keys via `__vs-amDissocArm`
  ;; (AM stays AM, down to empty). A HAMT (0xED) rides the existing
  ;; `__vs-hmDissocArm`, which demotes below-9 back to 0x16 (the rep-
  ;; critical demote assertion). Everything else → JS `dissoc` leaf.
  ;; ── C-13 arm audit — NIL-GUARD on the 0xED arm. `__vs-hmDissocArm` was a
  ;; Z5 throw-stub at the audit tip (so `dissoc` on a HAMT had NO working `.vs`
  ;; leg at all); resurrected under rule 13 with THIS body as the named live
  ;; consumer. Its knc leg returns `undefined` on an unsupported key — the
  ;; "fall back to the full JS export" signal `__vs-assocSlabArm` uses
  ;; (`core_host.js:2790-2792`, safe because the fallback re-runs from the
  ;; ORIGINAL persistent coll) — so the guard is required, exactly as
  ;; `vs-assoc` guards its `__vs-assocSlabArm` result. A HAMT dissoc never
  ;; legitimately yields nil (it always answers a Ref), so the guard cannot
  ;; swallow a real result.
  (let [tb (__vs-typeByte coll)]
    (if (= tb 22)
      (vs--am-dissoc-rest coll ks 0)
      (if (= tb 237)
        (let [res (__vs-hmDissocArm coll ks)]
          (if (nil? res)
            (apply __vs-dissocFallback coll ks)
            res))
        (apply __vs-dissocFallback coll ks)))))

(defn vs-update [coll k f & args]
  ;; ── PKG-2 de-delegation — `apply` spread-call via host interop (the
  ;; `partial` precedent, core.vs:1818): `args` is a plain JS array
  ;; (variadic rest), so `f.apply(null, [oldVal].concat(args))` prepends
  ;; the current value and spreads the extra args — matching the JS body
  ;; `assoc(coll, key, f(oldVal, ...args))` (core.js:4631) with no gated
  ;; `apply`/`get`/`assoc` re-entry. `js/Array.of` builds the `[oldVal]`
  ;; host array; `vs-assoc` is the GREEN slab-arm sibling.
  ;; ── R6-1 WRITE — an ArrayMap (0x16) coll reads its old value through the
  ;; pure `__vs-amGetArm` (vs-get has no AM read arm — that's the READ
  ;; lane's surface), so `update` composes over the AM write path without
  ;; touching the read op. Non-AM colls read via the GREEN `vs-get`.
  (let [old (if (= (__vs-typeByte coll) 22)
              (__vs-amGetArm coll k)
              (-c2-get3 coll k nil))]
    (-c2-assoc3 coll k
              (apply f old args))))   ;; wave-6 lane K: `(apply f old args)` — the JS-array `.concat`/`.apply` trio was this

;; ── Phase G — real composed map bodies ──────────────────────
;;
;; Plan #22 Phase G ("Retire core.js") flips the composed/derived
;; map ops from pass-through shims to GENUINE `.vs` compositions
;; over the public leaf surface (`get`, `assoc`, `dissoc`,
;; `reduce`, `keys`). Once these bodies carry the real logic, the
;; matching JS impls in `core.js` become dead weight that Phase G
;; can delete. The leaf ops stay JS-side: each inner `(get …)` /
;; `(assoc …)` / `(reduce …)` / `(keys …)` resolves to the runtime
;; symbol (`V.get` / `V.assoc` / `V.reduce` / `V.keys`) and falls
;; through to the JS leaf via the `_inVsDispatch` re-entrancy guard
;; — so what moved into `.vs` is the *composition*, not the kernel
;; primitives.
;;
;; Path materialization (PKG-2). `assoc-in` / `get-in` / `select-keys`
;; take the path / key-seq as a slab-Ref vector OR a plain JS array.
;; `vs--as-host-array` normalizes both to a host JS array — a slab
;; vector via the GREEN `vs-seq` `Cons` chain, a host array verbatim,
;; a scalar / `nil` wrapped as `[x]` — mirroring the JS bodies'
;; `isRef ? Array.from(seq) : Array.isArray ? path : [path]` exactly.
;; The walk then indexes the host array (`alength`/`aget`), so it
;; NEVER re-enters the gated `seq` generator. The empty/`nil`-path
;; edges match the JS bodies: `nil` path → `[nil]` (single-non-seq-key),
;; an empty path to `get-in` returns the coll unchanged.

(defn vs--as-host-array [x]
  ;; ── PKG-2 helper — materialize a path / key-seq to a host JS array,
  ;; mirroring the JS `assocIn`/`getIn`/`selectKeys` normalization
  ;; (`isRef ? Array.from(seq) : Array.isArray ? x : [x]`, core.js:4651).
  ;; A host JS array passes through unchanged; a slab vector (type-byte
  ;; 18) walks the GREEN `vs-seq` `Cons` chain into a host array via
  ;; `Array.from`; any other value (scalar / nil) wraps as `[x]`. All
  ;; host interop + the GREEN `vs-seq` sibling — no gated `seq` generator
  ;; and no `Array.isArray`/`Array.from` core op (both are host globals
  ;; via the `js/` prefix, the `js/Math.floor` precedent).
  ;; port3/vocab OWNER DESIGN (ruling №1; STAGED, NOT ARMED) — js/Array.of
  ;; (×8), js/Array.from (×3), js/Array.isArray (×10): the JS-array
  ;; ACCUMULATOR idiom. The in-module owner is the kernel-vec retarget, on
  ;; imports the uni frame already carries: (js/Array.of) → k.vc vec_create
  ;; (frozen base funcidx 17), .push → k.vj vec_conj_off (18), alength/aget
  ;; over the accumulator → vec_count/vec_nth_off (wired runtime.wasm
  ;; exports), (js/Array.from coll) → a native seq→kernel-vec copy loop over
  ;; the calls-region reader exports. The js/Array.isArray guards exist to DISCRIMINATE
  ;; the JS-array rep from slab reps, so they die with the retarget
  ;; (co-retirement), not by shim. This is CLOSING §3 step 3's "consumers'
  ;; slab-vec legs" — cross-lane owned; rewriting the 21 sites here would race
  ;; the accum-registry work that owns __vs-jsConcat/__vs-arrFind.
  ;; wave-6 lane K (2026-09-08): a slab VECTOR passes through as itself and a scalar
  ;; wraps as the one-element Cons chain `(x)` — the `js/Array.from` / `js/Array.of`
  ;; host arrays are gone; every consumer reads the result through `vs-count` /
  ;; `vs-nth` (never `aget`/`alength`: the aget twin is form-nth, not vec-nth). A JS
  ;; array (a Node-only caller's path) still passes through verbatim. The wrap is a
  ;; Cons cell, NOT a fresh slab vector `[x]`: re-boxing a value into a slab vector
  ;; truncates an integral double above 2^31 to i32 (MEASURED 2026-09-08:
  ;; `(vs-vector 9999999999)` reads back 1410065407 on the JS leg) — a rep defect
  ;; of the vector box (C1/C2's), which no site of this lane may widen.
  (if (js/Array.isArray x)
    x
    (if (= (__vs-typeByte x) 18)
      x
      (__vs-consCell x nil))))

(defn vs-assoc-in [coll path val]
  ;; ── PKG-2 de-delegation — recursive compose over `vs-get` + `vs-assoc`
  ;; (both GREEN slab-arm siblings), walking the path as a host JS array
  ;; (`vs--as-host-array`) so a JS-array path grounds WITHOUT the gated
  ;; `seq` generator. Mirrors the JS `assocIn` body (core.js:4651-4654):
  ;; a 1-element path is a plain `assoc`; deeper paths recurse into the
  ;; child, minting an empty map when absent. `(.slice p 1)` is the host
  ;; array tail (re-materialized on the recursive call). A nil path
  ;; materializes to `[nil]` (`Array.of nil`), so the single-non-seq-key
  ;; case matches the JS `p = [path]` edge exactly.
  ;; wave-6 lane K: index recursion over the path (vs--assoc-in-at) — no `.slice`d
  ;; host-array tail; the path is read through vs-nth / vs-count.
  (let [p (vs--as-host-array path)]
    (vs--assoc-in-at coll p 0 (vs-count p) val)))

(defn vs-get-in
  ;; Real recursive composition over `get`. Walks the path one key
  ;; at a time; a `nil` intermediate short-circuits to not-found.
  ;; Matches the JS `getIn` body: empty/`nil` path → coll
  ;; unchanged; missing key → not-found (nil for the 2-arity).
  ([coll path] (vs-get-in coll path nil))
  ([coll path not-found]
   ;; ── PKG-2 de-delegation — walk the path as a host JS array
   ;; (`vs--as-host-array` grounds a JS-array path without the gated
   ;; `seq` generator), reading each key via the GREEN `vs-get`. Mirrors
   ;; the JS `getIn` (core.js:4677-4691): nil/empty path → coll
   ;; unchanged; a nil intermediate or a not-found miss short-circuits.
   (if (nil? path)
     coll
     (let [p (vs--as-host-array path)
           n (vs-count p)]                                   ;; wave-6 lane K: vs-count/vs-nth over the slab path
       (if (= n 0)
         coll
         (loop [i 0
                current coll]
           (if (= i n)
             current
             (if (nil? current)
               not-found
               (let [nxt (-c2-get3 current (-c2-nth2 p i) not-found)]
                 (if (= nxt not-found)
                   not-found
                   (recur (+ i 1) nxt)))))))))))

(defn vs-select-keys [coll ks]
  ;; ── R6-1-CONSTRUCT (AM cluster) — self-host the subset build as a
  ;; HAMT accumulation, matching the JS `selectKeys` transient path
  ;; (core.js:4941 — `transientMap` + `persistentMap`), which yields a
  ;; 0xED HAMT REGARDLESS of subset count (transients never demote).
  ;; The prior PKG-2 body read via the bare `vs-get` (which delegates
  ;; to the gated JS leaf for an ArrayMap input, throwing under the AM
  ;; arm-off) and built via `__vs-eveHashMapRawArr` (a small/AM 0x16
  ;; result) — both diverge from the 0xED oracle. Now: `ks` is
  ;; materialized to a host array (`vs--as-host-array`), each present
  ;; key is read via the AM-aware get, and the survivors accumulate
  ;; into an empty HAMT (`__vs-eveHamtEmpty` + `vs-assoc` T_MAP arm) —
  ;; the A2 `merge-with` accumulation precedent (core.vs:580). A key
  ;; ABSENT from `coll` is skipped (the `::vs-absent` sentinel mirrors
  ;; the JS `v !== undefined` test — a key present with a stored nil is
  ;; KEPT). AM input (0x16) reads via `__vs-amContains`/`__vs-amGetArm`;
  ;; HAMT (0xED) & the rest via the GREEN `vs-get` with the sentinel.
  ;; ── C-17 audit — the TWO JS-body guards were never ported. Under `vs`
  ;; routing the export routes at `core_host.js:6577`, BEFORE reaching them,
  ;; so this body owns both or they are lost outright (measured: 2 of this
  ;; fn's 7 arms diverged from the JS oracle before this):
  ;;   · `nil` keyseq → `(vs-hash-map)`, mirroring the JS early return
  ;;     `if (ks == null) return hashMap()` (`core_host.js:6580`). That ctor
  ;;     mints an ArrayMap — MEASURED **0x16** for both `hashMap()` and
  ;;     `(vs-hash-map)`. Falling through to the `__vs-eveHamtEmpty`
  ;;     accumulator instead returns 0xED: invisible to `=`/`count`/`pr-str`,
  ;;     visible to the next `assoc` in the chain (AM promotes at 9, a HAMT
  ;;     never demotes) and load-bearing by this tree's own AM-parity gate.
  ;;   · a scalar keyseq → the JS `TypeError` verbatim (`:6582-6584`), the
  ;;     `vs-peek` byte-identical-throw precedent (core.vs:1473). Without it
  ;;     `vs--as-host-array` wrapped the scalar as `[ks]`, the key missed, and
  ;;     the loop returned an EMPTY MAP where the oracle throws. `nil?` is
  ;;     tested FIRST so it keeps the JS `ks == null` semantics (nil AND
  ;;     undefined) and `"undefined"` never reaches the scalar test.
  (if (nil? ks)
    (-c2-hash-map0)
    (let [t (__vs-jsTypeof ks)]
      (if (or (__vs-eqStrict t "string")
              (__vs-eqStrict t "number")
              (__vs-eqStrict t "boolean"))
        (throw (js/TypeError.
                 (__vs-strConcat
                   "select-keys: keyseq must be a sequential coll, got " t)))
        (let [p (vs--as-host-array ks)
              n (vs-count p)                                  ;; wave-6 lane K: vs-count/vs-nth over the slab keyseq
              am? (= (__vs-typeByte coll) 22)]
          (loop [i 0
                 acc (__vs-eveHamtEmpty)]
            (if (= i n)
              acc
              (let [k (-c2-nth2 p i)]
                (if am?
                  (if (__vs-amContains coll k)
                    (recur (+ i 1) (-c2-assoc3 acc k (__vs-amGetArm coll k)))
                    (recur (+ i 1) acc))
                  (let [v (-c2-get3 coll k ::vs-absent)]
                    (if (= v ::vs-absent)
                      (recur (+ i 1) acc)
                      (recur (+ i 1) (-c2-assoc3 acc k v)))))))))))))

;; ── R6-1-CONSTRUCT shared helper ─────────────────────────────
(defn vs--map-entries-into [acc m]
  ;; Assoc every `[k v]` entry of map `m` (ArrayMap 0x16 or HAMT 0xED)
  ;; into the HAMT accumulator `acc`, left→right (last-wins). AM keys
  ;; read via `__vs-amKeysArm`/`__vs-amGetArm`; HAMT keys via
  ;; `__vs-hmKeysArm` + the GREEN `vs-get` (HAMT arm). `acc` is always a
  ;; HAMT, so each `vs-assoc` rides the whitelisted T_MAP write arm and
  ;; never demotes — the result stays 0xED regardless of entry count.
  (if (= (__vs-typeByte m) 22)
    (let [ks (__vs-amKeysArm m)
          kn (alength ks)]
      (loop [j 0 a acc]
        (if (= j kn)
          a
          (let [k (aget ks j)]
            (recur (+ j 1) (-c2-assoc3 a k (__vs-amGetArm m k)))))))
    ;; hmKeysArm's contract is NIL-ON-EMPTY (the whole knc block
    ;; sentinel-wraps, and the eve arm's len-0 branch returns nil) — an
    ;; EMPTY HAMT is a valid merge operand and must contribute nothing,
    ;; not crash on (alength nil). Measured 2026-08-30: (require
    ;; 'vs.wasm.transpile) died here merging an (into {} []) table.
    ;; wave-6 lane K (2026-09-08): nil-on-empty contributes nothing by SKIPPING
    ;; the loop — the `(js/Array.of)` empty-host-array substitute (and its h.n0
    ;; history) is gone; no empty rep of either kind is minted here.
    (let [ks0 (__vs-hmKeysArm m)]
      (if (nil? ks0)
        acc
        (let [kn (alength ks0)]
          (loop [j 0 a acc]
            (if (= j kn)
              a
              (let [k (aget ks0 j)]
                (recur (+ j 1) (-c2-assoc3 a k (-c2-get3 m k nil)))))))))))

(defn vs--map-arg? [m]
  ;; A merge argument is a plain map iff its slab type-byte is HAMT
  ;; (0xED = 237) or ArrayMap (0x16 = 22) — the `_isMap` test JS merge
  ;; branches on (core.js:4887). Non-Ref reps (`__vs-typeByte` → -1) and
  ;; vec/list/set/scalar reps are NOT maps and route to the JS leaf.
  (let [tb (__vs-typeByte m)]
    (if (= tb 237) true (= tb 22))))

(defn vs--all-map-or-nil? [maps start n]
  ;; True iff every arg from index `start` is nil or a plain map — the
  ;; precondition for the pure map-onto-map fold. Any other rep (2-elt
  ;; vector / map-entry / seq / scalar) needs JS merge's per-arg type
  ;; dispatch + typed throws, so we bail to the leaf.
  (loop [i start]
    (if (= i n)
      true
      (let [m (aget maps i)]
        (if (nil? m)
          (recur (+ i 1))
          (if (vs--map-arg? m) (recur (+ i 1)) false))))))

(defn vs-merge [& maps]
  ;; ── R6-1-CONSTRUCT — self-host the map-onto-map fold. JS `merge`
  ;; (core.js:4851) transients the first non-nil map and assoc!s every
  ;; later map's entries, then `persistentMap` → a 0xED HAMT (matches
  ;; the AM-parity oracle). We reproduce that for the common case: when
  ;; the first non-nil arg is a map and ALL remaining args are maps/nil,
  ;; fold every entry into an empty HAMT (`__vs-eveHamtEmpty` +
  ;; `vs--map-entries-into`) — HAMT-seeded so an ArrayMap arg still
  ;; yields 0xED. Empty / all-nil `maps` → nil (JS parity). The full JS
  ;; semantics for NON-map args (2-elt vector / map-entry conj-onto-map,
  ;; typed throws for seqs / scalars / <2-elt vectors) aren't purely
  ;; composable over the leaf surface, so any arg that isn't a plain
  ;; map defers to the JS leaf via `__vs-mergeFallback` — the
  ;; `vs-count`/`vs-seq` fallback precedent (gated → honest RED under
  ;; the S8 AM arm-off; byte-identical in production). The AM-parity
  ;; gate exercises only the all-map case, so it stays fully self-hosted.
  (let [n (alength maps)]
    (loop [fi 0]
      (if (= fi n)
        nil
        (let [m0 (aget maps fi)]
          (if (nil? m0)
            (recur (+ fi 1))
            (if (and (vs--map-arg? m0)
                     (vs--all-map-or-nil? maps (+ fi 1) n))
              (loop [i fi
                     acc (__vs-eveHamtEmpty)]
                (if (= i n)
                  acc
                  (let [m (aget maps i)]
                    (if (nil? m)
                      (recur (+ i 1) acc)
                      (recur (+ i 1) (vs--map-entries-into acc m))))))
              (vs--c1-merge-nonmap maps))))))))

;; ── PKG-A2 (ArrayMap-cluster) de-delegation ──────────────────
;;
;; `merge-with` / `frequencies` / `group-by` were RED because their
;; composed bodies called the BARE public ops (`get`/`assoc`/`keys`/
;; `reduce`/`seq`/`first`/`next`/`conj`/`vector`/`hash-map`), each of
;; which resolves to the gated JS leaf under the S8 arm-off (the
;; §"Phase G — real composed map bodies" note above spells this out:
;; a bare `(get …)` lands on `V.get` and falls through the
;; re-entrancy guard). To self-host, every inner op is retargeted to
;; its GREEN `vs-` sibling, and the accumulator is seeded with an
;; empty HAMT (`__vs-eveHamtEmpty`) — NOT `(hash-map)`, which mints a
;; slab ArrayMap that `vs-assoc` can only grow via the gated
;; `__vs-assocFallback` (the T_MAP/T_VEC-only assoc arm, core.js
;; :1849, has no AM arm). Accumulating into a HAMT keeps every
;; `vs-assoc` on the self-hosted T_MAP arm. Termination: `vs-seq`
;; returns nil for an empty coll and returns a `Cons` as-is (PKG-3
;; arm), `vs-next` walks the chain via `__vs-consRest` to nil, so the
;; `(if (nil? remaining) acc (recur … (vs-next remaining)))` loop is
;; bounded by the finite `Cons` chain (the fix for the prior attempt's
;; non-terminating loop).

(defn vs--mw-map-keys [m]
  ;; Keys of a map arg as a host JS array. merge-with args are maps
  ;; only (HAMT 237 or ArrayMap 22); both AM/HAMT key-arms return a
  ;; host array (`.map(wrapResult)`), so the caller walks by index.
  (if (= (__vs-typeByte m) 22)
    (__vs-amKeysArm m)
    (__vs-hmKeysArm m)))

(defn vs--mw-map-get [m k]
  ;; Value for a key `k` KNOWN present in map `m` (we only ever read
  ;; m's own keys). AM 22 → `__vs-amGetArm`; else HAMT 237 →
  ;; `__vs-hmGetArm` (nil not-found; k is present so unused).
  (if (= (__vs-typeByte m) 22)
    (__vs-amGetArm m k)
    (__vs-hmGetArm m k nil)))

(defn vs--merge-with-into [f acc m]
  ;; Merge every entry of map `m` into HAMT accumulator `acc`.
  ;; `::vs-absent` sentinel mirrors the JS body's `existing !==
  ;; undefined` test exactly — a key present with a stored `nil` still
  ;; triggers `f`, an absent key takes the new value straight.
  ;; P18 Stage C: fold over `(vs-seq m)` MAP-ENTRIES (the vs-frequencies
  ;; walk) instead of the AM/HAMT keys-array arms — a kernel-backed map
  ;; (typeByte 153, neither 22 nor 237) fell into the HAMT arm and
  ;; eve.hmKeys read a child slot as an ExtCID (the F1 48-bit throw).
  ;; vs-seq adapts EVERY map rep (its JS-leaf fallback materializes a
  ;; Cons chain); entries are [k v], read via vs-nth.
  (loop [a acc
         remaining (vs-seq m)]
    (if (nil? remaining)
      a
      (let [entry (vs-first remaining)
            k (-c2-nth2 entry 0)
            new-val (-c2-nth2 entry 1)
            existing (-c2-get3 a k ::vs-absent)]
        (recur (-c2-assoc3 a k
                         (if (= existing ::vs-absent)
                           new-val
                           (f existing new-val)))
               (if (vs--c1-node? remaining)
                 (__vs-consRest remaining)
                 (vs-next remaining)))))))

(defn vs-merge-with [f & maps]
  ;; Self-hosted (PKG-A2): fold each map arg into an empty HAMT
  ;; accumulator, left to right. Starting from empty (rather than
  ;; from maps[0] as-is) is behaviorally identical — every key of the
  ;; first map is absent in the empty acc, so it takes the new value
  ;; straight — and it guarantees the accumulator is a HAMT even when
  ;; maps[0] is a small ArrayMap. `nil` map args are skipped. `maps`
  ;; is a host JS rest array, walked by index (the `vs-str` precedent).
  ;; ── C-17 audit — the ZERO-MAPS early return was never ported. JS
  ;; `if (maps.length === 0) return hashMap()` (`core_host.js:6604`) returns
  ;; an ArrayMap; this body returned its empty HAMT accumulator instead, so
  ;; `(merge-with f)` diverged **0x16 vs 0xED** (MEASURED). Same class as
  ;; `select-keys`' nil-keyseq arm and the same ctor answers it —
  ;; `(vs-hash-map)` mints 0x16, measured identical to JS `hashMap()`.
  ;; ONLY the zero-arity edge takes it: with one or more args the JS body
  ;; runs `transientMap(...)` → `persistentMap(...)`, which yields 0xED
  ;; regardless of arg count (transients never demote), and that is what the
  ;; HAMT accumulator already reproduces — so the loop below is untouched.
  (let [n (alength maps)]
    (if (= n 0)
      (-c2-hash-map0)
      (loop [i 0
             acc (__vs-eveHamtEmpty)]
        (if (= i n)
          acc
          (let [m (aget maps i)]
            (if (nil? m)
              (recur (+ i 1) acc)
              (recur (+ i 1) (vs--merge-with-into f acc m)))))))))

(defn vs-frequencies [coll]
  ;; Self-hosted (PKG-A2): fold the seq, counting via get-with-default
  ;; + assoc into an empty HAMT. The JS leaf uses a transient
  ;; internally — a perf idiom, not a semantic difference. `vs-seq`
  ;; adapts a slab Ref to a `Cons` chain (empty/nil → nil), `vs-first`/
  ;; `vs-next` walk it, and `vs-get`/`vs-assoc` ride the HAMT arm.
  (loop [acc (__vs-eveHamtEmpty)
         remaining (vs-seq coll)]
    (if (nil? remaining)
      acc
      (let [x (vs-first remaining)]
        (recur (-c2-assoc3 acc x (+ (-c2-get3 acc x 0) 1))
               (vs-next remaining))))))

(defn vs-group-by [f coll]
  ;; Self-hosted (PKG-A2). First occurrence of a key mints
  ;; `(vs-vector x)`, later ones `(vs-conj existing x)` — matching the
  ;; JS leaf's `existing !== undefined` probe: group values are always
  ;; vectors (never nil), so `nil?` is an equivalent absence test.
  ;; Accumulate into an empty HAMT; group vectors ride the T_VEC conj
  ;; arm.
  (loop [acc (__vs-eveHamtEmpty)
         remaining (vs-seq coll)]
    (if (nil? remaining)
      acc
      (let [x (vs-first remaining)
            k (f x)
            existing (-c2-get3 acc k nil)]
        (recur (-c2-assoc3 acc k (if (nil? existing)
                                 (-c2-vector1 x)
                                 (-c2-conj2 existing x)))
               (vs-next remaining))))))

;; ── Phase C — transient family ───────────────────────────────
;;
;; G7 DECISION — transients STAY JS-class-backed for now. Unlike
;; Reduced/Volatile (duck-typed value wrappers, ported in G7), a
;; transient is a mutable EDIT SESSION: editId ownership + in-place
;; owned-node mutation live in the JS classes and the eve hamt.js
;; owned-path machinery. Porting them needs a slab-resident
;; edit-session representation decided first (CLAUDE.md §11/§12:
;; thread-local backing ⇒ `ThreadUnsafe…` naming; no arenas; no
;; module-state on worker-reachable fns). Until that design exists,
;; these stay thin shims over the JS leaves — re-evaluate alongside
;; the G8 registry design.
;;
;; Per `port-core-inventory.md` §1 "Phase C — get family"
;; (transient subsection): `transientMap`, `persistentMap`,
;; `assocBang`, `isTransientMap`, `isTransientVec`,
;; `transientSet`, `persistentSet`, `transientSetConj/Disj/
;; Has/Count`, `isTransientSet`, `transientVector`,
;; `transientGet`.
;;
;; The transient surface is JS-class-state: each transient
;; is a `TransientMap` / `TransientVector` / `TransientSet`
;; instance with mutable internal fields (`rootAddr`,
;; `editId`, `_valid`). There's no slab representation; the
;; runtime's `transient` / `persistent!` symbols dispatch on
;; the wrapped coll type, but for the per-class JS exports
;; (`transientMap` / `transientSet` / etc.) we need direct
;; access to the JS impl. The host bridge in
;; `_maybeWireVsCoreImpl` attaches each JS export under a
;; `__vs-<name>` runtime symbol, which the .vs body calls.
;;
;; Pass-through is the right Phase C shape — the transient
;; state machine has no .vs analog, and any structural port
;; would just be a typo-prone re-impl of the same JS code.

;; Host-bridge call form: `(.method js/$ args)` invokes
;; `$.method(args)` via JIT interop. The analyzer's `js/`
;; prefix passes `$` (the runtime parameter) through
;; un-munged; the `.method` head on a list becomes a JS
;; method call. This bypasses the analyzer's
;; "qualify-unresolved-to-current-ns" pass that would
;; otherwise mangle `__vs-transient-map` to
;; `vs.core/__vs-transient-map`.

(defn vs-transient-map [coll]
  (.transientMap js/$ coll))

;; wave-6 lane K (2026-09-08): `$.__vs_persistentMap` / `$.__vs_assocBang` /
;; `$.__vs_persistentSet` / `$.__vs_setDefaultCmp` do not exist on any runtime in the
;; tree (grep: the only mentions were these four sites) — every call was
;; `TypeError: $.__vs_assocBang is not a function` (v_b5_knc_transient_arms_test T1,
;; reproduced at the base tip). The LIVE runtime rows are `persistentMap` / `assocBang`
;; / `persistentSet` / `setDefaultCmp` (core_host.vs :11119-11133), the same doors the
;; rest of this transient family already calls (`.transientMap js/$` …). Still a host
;; call: the transient state machine is a JS-heap rep (C2's) — BLOCKED row in the ledger.
(defn vs-persistent-map [tm]
  (.persistentMap js/$ tm))

(defn vs-assoc-bang [tm k v]
  (.assocBang js/$ tm k v))

(defn vs-is-transient-map [x]
  (.isTransientMap js/$ x))

(defn vs-is-transient-vec [x]
  (.isTransientVec js/$ x))

(defn vs-transient-set [coll]
  (.transientSet js/$ coll))

(defn vs-persistent-set [ts]
  (.persistentSet js/$ ts))   ;; wave-6 lane K: the live runtime row (see vs-persistent-map)

(defn vs-transient-set-conj [ts v]
  (.transientSetConj js/$ ts v))

(defn vs-transient-set-disj [ts v]
  (.transientSetDisj js/$ ts v))

(defn vs-transient-set-has [ts v]
  (.transientSetHas js/$ ts v))

(defn vs-transient-set-count [ts]
  (.transientSetCount js/$ ts))

(defn vs-is-transient-set [x]
  (.isTransientSet js/$ x))

(defn vs-transient-vector [coll]
  (.transientVector js/$ coll))

(defn vs-transient-get [tm k]
  (.transientGet js/$ tm k))

;; ── Phase C — sorted family ──────────────────────────────────
;;
;; Per `port-core-inventory.md` §1: `setDefaultCmp`,
;; `sortedMap`, `sortedSet`. Strategy in the inventory is
;; `vs-with-prelude-helper` (lines 152-153) — the kernel-22
;; has rb-* primitives but no variadic constructor. The
;; pragmatic Phase C answer here is the host-bridge call form
;; (same as transient family) — the JS impl already does the
;; right thing (sorted insertion via binary search + array
;; splice for sorted-map / sorted-set; module-level _defaultCmp
;; assignment for setDefaultCmp), and a structural .vs port
;; would need slab-side rb-* exposure that doesn't exist on
;; the JS-side runtime. The "prelude helper" angle from the
;; inventory was scoped at the kernel prelude (which IS on
;; the kernel runtime, not the JS runtime); that route is
;; future work.

(defn vs-set-default-cmp [f]
  (.setDefaultCmp js/$ f))   ;; wave-6 lane K: the live runtime row (see vs-persistent-map)

(defn vs-sorted-map [cmp & kvs]
  ;; `(.-prop obj)` returns the property value (the JS fn);
  ;; `(apply f x args)` calls f(x, ...args). Direct method
  ;; form `(.method obj a b c)` doesn't compose cleanly with
  ;; variadic rest args.
  ;; close-out 2026-09-04: the `__vs_sortedMap` runtime bridge no longer exists
  ;; (the JS runtime that registered it is deleted; rule 16: no new bridges).
  ;; The runtime MOUNT `sorted_map_by` is the live door — inside a VS route the
  ;; nested V.sortedMap is not re-routed (the in-VS depth), so this terminates
  ;; at the host's sorted map (the kernel rb through knc).
  (apply (.-sorted_map_by js/$) cmp kvs))

(defn vs-sorted-set [cmp & items]
  (apply (.-sorted_set_by js/$) cmp items))   ;; same door as vs-sorted-map (close-out 2026-09-04)

;; ════════════════════════════════════════════════════════════════
;; Phase E — V.atom / V.deref / V.swap! / V.reset! (atom-CAS surface)
;; ════════════════════════════════════════════════════════════════
;;
;; Per `port-core-inventory.md` §"Phase E — V.atom / V.deref / V.swap! /
;; V.reset!", 19 fns ride the FFI-shim path (Decision 1) and 2 stay JS
;; forever (Phase F.i). Each `(defn ...)` here mirrors the JS export's
;; signature and bodies as a `^:platform-shim` thunk that delegates back
;; to the JS impl through the dispatcher boundary established in Phase B.
;;
;; ─── Why FFI shim (Decision 1) ────────────────────────────────
;;
;; Atom-CAS isn't in the kernel-22 surface (`prelude.vs:12-21`).
;; Adding it is a kernel-side slice expressly forbidden by Plan #22
;; Hard Rule 1 ("no kernel changes"). The choice is between:
;;
;;   (A) FFI shim — JS-side `eve.atomCreate` / `eve.atomDeref` /
;;       `eve.atomCAS` (`src/vs/eve/atom.js`) stay authoritative.
;;       The .vs surface is a thin wrapper. Mirrors Phase D's
;;       lazy-seq pattern.
;;   (B) Kernel slice exposing atom-CAS — out of scope.
;;   (C) Skip Phase E — defers the rewrite-table contract; blocks
;;       Phase F's defType (which uses watches via protocols).
;;
;; Default to (A). Phase G can revisit if a kernel atom-CAS slice
;; ever ships.
;;
;; ─── Why epoch-pinned reads stay atomic (Decision 2) ──────────
;;
;; `deref` calls `beginRead → atomDeref → endRead` (eve/epoch.js).
;; Splitting that across multiple `.vs` defns risks a stale-epoch-
;; key use-after-free in the retire queue under contention. The
;; whole begin/deref/end sequence stays inside the one JS body
;; reachable through the boundary; the `.vs deref` is a single
;; FFI call (not three).
;;
;; ─── Why watches stay JS-side (Decision 3) ────────────────────
;;
;; `ValAtom._watches` is a JS object keyed by arbitrary values, fired
;; in insertion order on every successful CAS. Insertion order is JS
;; object semantics — porting it to a slab-resident HAMT loses order
;; unless we use a list-of-pairs (slow). Cross-worker broadcast
;; (`setBroadcastWatchFn`) is platform-bound regardless. Watches stay
;; JS; the .vs `(defn add-watch ...)` etc. are thin shims.
;;
;; ─── Why `swap!`'s sync→async auto-promotion stays JS (Decision 4) ──
;;
;; `swap_BANG_` (core.js:300+ LOC) auto-promotes to `swap_BANG_async`
;; on mmap "page not found" errors via fragile string-match detection.
;; The .vs port is a thin `(defn swap! [a f & args] ...)` that calls
;; the JS impl through FFI; the auto-promotion stays in JS. Per Phase
;; E hard-bail clause: we do NOT re-implement the detection logic.
;;
;; ─── Rewrite-table contract (Decision 5) ──────────────────────
;;
;; Per Plan #21.6 Phase D convention, every plan that ships a blocking
;; primitive adds its `(blocking → async)` rewrite-table entry. Phase E
;; ships TWO blocking primitives (`swap!`, `deref`). The contract:
;;
;;   * `swap! → swap!-async` registered by default in
;;     `src/vs/kernel/wasm/pools.js` `KernelPool` constructor.
;;   * `deref → deref-async` ditto.
;;   * Regression test in `test/kernel_pool_rewrite_test.mjs`
;;     confirms the rewrite fires inside `(future ...)` and doesn't
;;     fire outside.
;;
;; This contract is the defining deliverable of Phase E per the master
;; prompt. See close-out commit.

;; ─── the atom vocabulary — wave-6 lane C3 (unit 1): kernel ATOM blocks ───
;;
;; An atom IS the kernel ATOM block `runtime_atom` mints (runtime.vs R6): a
;; seqlocked 256-B inner-offset ExtCID over the value block, stamped with
;; the ATOM type-CID at +0 (runtime.vs, wave-6 lane C3) — the same block the
;; Z3d boot tier already mints for jit.vs's six emitstate singletons
;; (interpreter.wat:395-401 via runtime.runtime_atom), so `deref` on those and
;; on a user `(atom x)` is ONE body. Kernel/runtime exports are reached as
;; `(js/kr.<export> …)` with VALUES in and out: a value in the wuni frame is
;; the i32 slab offset (or a raw sub-64K scalar), which is exactly the
;; `*_off` these exports take and return; the emitter's lowering of that
;; call form is Lane Z's row Z-C3-1 (P24-26 ledger, wave 6 lane C3 unit 0).
;; Watches / validator / meta live in the ATOM block's aux slot (+280): a
;; kernel hash-map root — "watches" {key fn} · "validator" fn · "meta" m.
;; Loud narrowings vs the JS leg, recorded: `deref` / `reset!` / `swap!` on
;; a non-atom THROW (the JS `deref` was identity on non-atoms); a validator's
;; verdict is read with Clojure truthiness (JS: `!validator(v)`). A `swap!`
;; with 0 or 1 extra args invokes the fn directly (the armed W1/W2 legs);
;; wider calls and the 4-arg watch invoke ride `vs-apply` over a slab vector,
;; because a DIRECT closure invoke of argc >= 3 gaps the form today (the z3e
;; applyval arms are W0-W2 — measured by the emit probe, filed as Z-C3-5).
;; The helpers (`-atom?` … `-swap-loop!`) live in the file's single wave-6
;; lane C3 block at the end.
(declare -hostless-wall -atom? -volatile? -atom-or-volatile? -atom-check!
         -atom-meta -atom-meta-set! -atom-validate! -atom-notify!
         -swap-apply -swap-loop!)

(defn atom
  "Construct an atom over the kernel ATOM block (runtime_atom). The 2-arity
   takes an opts map (:validator f, :meta m), kept in the block's aux meta
   map under the string keys \"validator\" / \"meta\"."
  ([init] (js/kr.runtime_atom init))
  ([opts init]
   (let [a (js/kr.runtime_atom init)]
     (-atom-meta-set! a (-c2-hash-map4 "validator" (-c2-get2 opts :validator)
                                       "meta" (-c2-get2 opts :meta)))
     a)))

(defn ^:platform-shim atom-ext-cid
  "Encode the globally-resolvable 64-byte ExtCID for an atom."
  [atm] (js/V.atomExtCID atm))

(defn ^:platform-shim atom-from-ext-cid
  "Reconstruct a ValAtom from a 64-byte ExtCID; lazy pool open."
  [extcid] (js/V.atomFromExtCID extcid))

(defn _atom-raw-deref
  "The raw slab offset of the atom's current value block, as an integer
   (runtime_box_i32 over the runtime_deref result). Internal."
  [atm] (js/kr.runtime_box_i32 (js/kr.runtime_deref (-atom-check! atm "_atom-raw-deref"))))

(defn deref
  "Read the current value of an atom or a volatile — both kernel ATOM
   blocks, read by `runtime_deref` (the seqlocked 256-B snapshot's
   inner-offset). Anything else THROWS (Clojure's ClassCastException; the
   JS leg answered identity — a recorded narrowing)."
  [atm]
  (if (-atom-or-volatile? atm)
    (js/kr.runtime_deref atm)
    (throw (js/Error. "deref: not an atom or volatile"))))

(defn reset!
  "Atomic replace: validator first, then `runtime_reset_BANG` (the kernel's
   re-deref-then-CAS loop), then the watches with (old new). Returns val."
  [atm val]
  (let [a (-atom-check! atm "reset!")]
    (-atom-validate! a val)
    (let [old (js/kr.atom_peek a)]
      (js/kr.runtime_reset_BANG a val)
      (-atom-notify! a old val)
      val)))

(defn swap!
  "CAS-retry: deref → (f old & args) → validate → `runtime_cas_BANG`; a lost
   race re-derefs and re-applies (cap 1000, then throws). Watches fire once,
   on the win, with (old new). Returns the value swapped in."
  [atm f & args]
  (-swap-loop! (-atom-check! atm "swap!") f args 0))

(defn swap!-async
  "`swap!` under a resolved Promise. In-module there is no contention yield
   to await; `js/Promise` is the host boundary (rule 16 arm (b)) — hostless
   it walls at the import."
  [atm f & args]
  (js/Promise.resolve (-swap-loop! (-atom-check! atm "swap!-async") f args 0)))

(defn enable-swap-log
  "The swap trace is the HOST's stderr effect on its own swap path (pile B);
   the in-module swap! has no trace emitter — walls loudly."
  [] (-hostless-wall "enable-swap-log" "the swap trace is a host stderr effect"))

(defn disable-swap-log
  "See `enable-swap-log`."
  [] (-hostless-wall "disable-swap-log" "the swap trace is a host stderr effect"))

(defn add-watch
  "Register a watch fn under `key`; fired as (f key atom old new) on every
   successful reset!/swap!. Kept in the atom's aux meta map under
   \"watches\" (a kernel hash-map keyed by `key`). Returns the atom."
  [atm key f]
  (let [a (-atom-check! atm "add-watch")
        m (-atom-meta a)
        w (-c2-get2 m "watches")]
    (-atom-meta-set! a (-c2-assoc3 m "watches"
                                  (-c2-assoc3 (if (nil? w) (-c2-hash-map0) w) key f)))
    a))

(defn remove-watch
  "Drop the watch under `key`. Returns the atom."
  [atm key]
  (let [a (-atom-check! atm "remove-watch")
        m (-atom-meta a)
        w (-c2-get2 m "watches")]
    (if (nil? w)
      a
      (do (-atom-meta-set! a (-c2-assoc3 m "watches" (vs-dissoc w key)))
          a))))

(defn notify-remote-watches
  "Cross-worker watch delivery is the HOST's transport (worker messaging,
   pile B); a single in-module instance has no remote peer — walls loudly."
  [atom-id old-off new-off]
  (-hostless-wall "notify-remote-watches" "cross-worker watch delivery is a host transport"))

;; ─── Volatile — the duck-typed `_volatile` record (JS rep) ─────────────
;;
;; wave-6 lane C3 (unit 1): BLOCKED, and these bodies are DELIBERATELY the
;; JS rep. The kernel port exists and is proven — `runtime_volatile` mints
;; the same seqlocked block as `runtime_atom` under the VOLATILE cid, so
;; `deref` serves both and `volatile?` is a 16-byte CID discriminant
;; (`runtime_volatile_p`, kept below for `deref`'s two-rep contract) — but
;; THESE `.vs` BODIES ARE THE JS LEG'S OWN IMPLEMENTATION: the `.vs` core
;; harvest (core_host.vs harvestCoreDispatch) installs every `vs.core/*` fn
;; over the JS runtime's wires, and there `js/kr` is unbound. MEASURED on
;; this tree with the kernel bodies in place: `V.volatile_BANG_(7)` /
;; `V.deref_volatile(…)` / `V.vreset_BANG_(…)` / `V.vswap_BANG_(…)` all
;; threw "kr is not defined" (the atom family is JS-host-served and stayed
;; green — that asymmetry is the whole finding). Porting these needs the
;; JS leg's own `kr` (Lane Z, with Z-C3-1's lowering) or a wasm-leg-only
;; arm; see the WAVE 6 lane C3 unit-1 row in P24-26-host-collapse.md.

(defn volatile!
  "Construct a single-threaded mutable cell (duck-typed `_volatile`
   tagged object — the .vs record shape, G7)."
  [val] (js-obj "_volatile" true "_val" val))

(defn vreset!
  "In-place replace on a Volatile; returns the new value."
  [vol val]
  (do (aset vol "_val" val)
      val))

(defn vswap!
  "In-place transform on a Volatile; returns the new value."
  [vol f & args]
  (let [nv (apply f (concat (list (__vs-volVal vol)) args))]
    (aset vol "_val" nv)
    nv))

(defn deref-volatile
  "Read a Volatile's current value (identity for non-Volatiles).
   ── C-23 port: was `^:platform-shim` `(js/V.deref_volatile vol)`. That
   was the worst row in the unit and the only one the census called
   correctly: it did not merely bounce, it **failed to resolve** — reached
   through the dispatch table it threw `uni host-call: unresolved fn
   js/V.deref_volatile` — because the JS `deref_volatile`
   (core_host:8860-8864) is the one C-23 export with NO `_shouldRouteToVs`
   guard at all, so nothing ever routed here and the break stayed hidden.
   Both arms now live in `.vs`, matching `core_host:8862-8863`: a Volatile
   yields `_val`, anything else is identity. Fields are read with `aget`,
   the accessor the `vreset!` sibling already writes them with (`aset`) —
   so this adds NO volatile-specific bridge; `__vs-volVal` is deliberately
   NOT used, since bouncing to a whitelisted JS bridge would leave the fn
   only half self-hosted. The `^:platform-shim` marker is dropped because
   the body is no longer a shim; no gate or emitter consumes that metadata
   (grepped: documentation-only).
   ── Dropping `_isVolatile`'s `instanceof Volatile` leg is safe and is the
   G7 contract stated at :1064-1068 — `_volatile` IS the identity protocol.
   Both construction sites set it: the `.vs` `volatile!` mints `(js-obj
   \"_volatile\" true …)` and the JS class ctor assigns `this._volatile =
   true` (core_host:8836, STATIC). MEASURED: a live cell from
   `volatile_BANG_` has `ctor=Object _volatile=true` and carries `_val`.
   ── PARITY, MEASURED 21/21 reps, 0 disagreements, against the JS body
   directly (this export has no route guard, so `V.deref_volatile` IS the
   oracle): volatile holding 7 · nil · false · 0 · \"\" · a Ref · a fn ·
   post-`vreset!` · post-`vswap!` · a nested volatile; and the identity
   arm for number · string · bool · nil · undefined · untagged js-obj ·
   `{_volatile false}` · `{_volatile true}` literal · Ref · js-array · fn.
   The false/0/\"\" cells are the ones that matter: they prove the read is
   a tag test, not a truthiness test."
  [vol]
  (if (nil? vol)
    vol
    (if (__vs-eqStrict (aget vol "_volatile") true)
      (aget vol "_val")
      vol)))

;; ─── Platform-only fns (Phase F.i) ──────────────────────────────
;;
;; These declare the V.* surface but the implementation stays JS
;; forever in `core_platform.js` after Phase F. The `^:platform-only`
;; metadata flags the porter to skip them. Phase F commit 1 atomically
;; extracts the fn bodies to `core_platform.js`; this file keeps the
;; declarations as the port-shape contract Phase G honors when it
;; retires `core.js`.

(defn set-drain-pending-page-sync
  "Retired mmap-tier page-drain hook — total no-op kept for API
   parity. The read side (`_drainPagesIfAvailable`) is deleted: the
   atom-CAS path calls only `_broadcastWatch`, so a registered
   callback could never fire. Ported off host interop (was a u.f1
   js-interop callee)."
  [fn] nil)

(defn set-broadcast-watch-fn
  "The cross-worker atom-update broadcaster is the host's transport
   (BroadcastChannel / MessagePort / postMessage — pile B); the in-module
   CAS path has no peer to broadcast to — walls loudly (wave-6 lane C3)."
  [fn] (-hostless-wall "set-broadcast-watch-fn" "cross-worker broadcast is a host transport"))

;; ── Init / worker bootstrap (slab construction is platform-bound) ──

(defn ^:platform-only init
  "Initialize the ValueScript runtime; constructs a PagedSlabIO slab
   and wires the kernel + .vs-impl dispatchers. Returns the slab.
   @platform-only — see core_platform.js"
  ([] (js/V.init))
  ([opts] (js/V.init opts)))

(defn ^:platform-only init-worker
  "Worker-thread bootstrap from a transferConfig (SAB / mmap path).
   Awaits xxHash WASM init, attaches the slab, and seeds the runtime
   intern adapter.
   @platform-only — see core_platform.js"
  [config] (js/V.initWorker config))

;; ── kernelEval — source → WAT pipeline (defer-to-phase-G surface) ──

(defn ^:platform-only kernel-eval
  "Run Clojure-flavored s-expression source through the kernel's
   reader → compile → eval pipeline. Lazily spins up its own kernel
   slab on first call.
   @platform-only — see core_platform.js"
  [source] (js/V.kernelEval source))

(defn ^:platform-only prime-kernel-eval
  "Pre-warm the kernel-eval singleton (kernel slab + WASM compile).
   @platform-only — see core_platform.js"
  [] (js/V.primeKernelEval))

;; ── Slab + crypto + transfer-config probes (read-only) ────────────

(defn ^:platform-only get-encryption-status
  "Slab encryption probe — returns {algo, keyId, ...} for the active slab.
   @platform-only — see core_platform.js"
  [] (js/V.getEncryptionStatus))

(defn ^:platform-only get-epoch-key-summary
  "EEK ring summary — count of allocated epoch keys + retire backlog.
   @platform-only — see core_platform.js"
  [] (js/V.getEpochKeySummary))

(defn ^:platform-only get-slab-gak
  "Read the slab's Group Auth Key (Uint8Array) or null when off.
   @platform-only — see core_platform.js"
  [] (js/V.getSlabGAK))

(defn ^:platform-only get-transfer-config
  "Transfer config for same-process workers. Always returns SAB refs.
   @platform-only — see core_platform.js"
  [] (js/V.getTransferConfig))

(defn ^:platform-only get-mmap-config
  "Mmap config for cross-process sharing (file path + layout meta).
   Returns nil when the slab isn't mmap-backed.
   @platform-only — see core_platform.js"
  [] (js/V.getMmapConfig))

(defn flush-to-mmap
  "Flush dirty mmap-backed regions. No-op kept for API parity —
   structured per-page-file mmap writes go directly to the mapping,
   so there is nothing to flush (the JS side has been a documented
   no-op stub since Phase 9b). Ported off host interop (was a u.f0
   js-interop callee)."
  [] nil)

;; ── Slab census + alloc tracking (per-slab platform allocator) ─────

(defn ^:platform-only get-slab-census
  "Per-class block counts + allocator state.
   @platform-only — see core_platform.js"
  [] (js/V.getSlabCensus))

(defn ^:platform-only start-alloc-tracking
  "Reset + enable the slab allocator's tracker.
   @platform-only — see core_platform.js"
  [] (js/V.startAllocTracking))

(defn ^:platform-only stop-alloc-tracking
  "Disable + return current alloc-tracker stats.
   @platform-only — see core_platform.js"
  [] (js/V.stopAllocTracking))

;; ─── Note on `js/V.*` interop (Phase E shim form) ─────────────
;;
;; The `(js/V.foo arg ...)` form above is shorthand for "call into the
;; JS-side `core.js` export named `foo` through the FFI boundary".
;; The dispatcher seam in `core.js` (Phase B's
;; `_vsCoreImplCounters[_vsCoreImplActive()]++` probe) observes the
;; `VS_CORE_IMPL=vs` axis on every entry. Phase G's retirement work
;; replaces this aspirational form with whatever the eventual
;; `.vs`-runtime FFI is — for now, the .vs source documents intent
;; while the JS bodies remain the runtime path.

;; ════════════════════════════════════════════════════════════════
;; Plan #22 Phase D — V.nth / V.conj / V.pop / V.assoc-n + seq
;; ════════════════════════════════════════════════════════════════
;;
;; Phase D ports the vec/list slab-op surface plus the lazy-seq
;; machinery: ~58 fns split across 5 fn-groups (see
;; `port-core-inventory.md` §1 "Phase D"). Same pattern as Phase C
;; — `vs-` prefixed `(defn ...)` per port, body calls the same-
;; named runtime symbol, JS-side `_shouldRouteToVs` guard catches
;; the inner call and falls through to the JS impl via the
;; `_inVsDispatch` re-entrancy depth counter.
;;
;; ─── Three architectural decisions (per Phase D prompt) ──────
;;
;; Decision 1 — Lazy-seq machinery JS-side. The `Cons` / `LazySeq`
;;   / `ChunkedCons` / `ChunkBuffer` / `ArrayChunk` / `ArraySeq`
;;   classes have realization-cache + chunk-buffer mutability that
;;   doesn't compose cleanly with kernel-22 (Hard Rule 1). The
;;   `.vs` ports of `lazy-seq` / `cons` / `chunk-buffer` etc.
;;   delegate to the JS public exports through the dispatcher
;;   guard — the same shape Phase C uses for `vs-vector` (which
;;   constructs slab-resident vec).
;;
;; Decision 2 — `subvec` reaches `_rrbSubvec` (eve/vec_rrb.js)
;;   through the JS public export `V.subvec`. The kernel-22 has no
;;   RRB-subvec primitive (verified by grep against `prelude.vs`
;;   and `kernel/wasm/*.vs`); Hard Rule 4 keeps `eve/vec_rrb.js`
;;   untouched. The `.vs subvec` body just calls `(subvec v start
;;   end)` — the JS export's guard falls through to the existing
;;   `_rrbSubvec` call inside `V.subvec`.
;;
;; Decision 3 — `ChunkBuffer` is mutated during seq iteration (via
;;   `chunk_append`). The `.vs map` / `filter` / `take` etc.
;;   compose `lazy-seq` + `cons` calls; the chunked-cons path uses
;;   `chunk-cons` to seal the buffer before publishing. Phase F's
;;   `prStr` / `clj->js` ports (which would walk a seq) only see
;;   sealed chunks because the public `(seq ...)` / `(first ...)`
;;   / `(rest ...)` surface yields one chunk-at-a-time after
;;   sealing — partial-buffer state is private to the lazy-seq
;;   realizer.
;;
;; ─── Phase D cover-commit smoke ──────────────────────────────
;;
;; smoke-d — same shape as Phase C's `smoke-c` but returns a
;; vector to verify the dispatcher boundary preserves slab-Ref
;; values (Phase D's surface is heavy with vec/list returns).
;; The test in `test/v_phase_d_smoke_test.mjs` calls this through
;; `_vsCoreImplDispatch.smoke_d()` and asserts the returned value
;; iterates as `[1 2 3]`.

(defn smoke-d [] (vector 1 2 3))

;; ─── Phase D — vec/list direct ops ───────────────────────────
;;
;; Per `port-core-inventory.md` §1 "Phase D":
;; nth, conj, peek, pop, rest, subvec, first.
;;
;; Each `vs-` body calls the same-named runtime symbol; the JS
;; export's `_shouldRouteToVs` guard catches the inner call and
;; falls through to the JS impl via `_inVsDispatch`. This is
;; Phase C's exact pattern — type-dispatch is intentionally
;; preserved on the JS side this round (kernel-22 has no
;; type-byte-discrimination primitive, slab-ops are JS-resident).

;; nth + conj go through the `__vs-` shim (`runtime.__vs_nth` /
;; `runtime.__vs_conj` = the JS public exports). The runtime's
;; `$.nth` / `$.conj` are fast-path stubs that diverge on edge
;; cases (out-of-bounds null-return vs throw, etc.); the shim
;; preserves V.* semantics. peek / pop / rest / subvec / first
;; have direct V.* runtime stubs so they call the bare symbol.
;; ── R6d READ-CARRIER — shared Cons/LazySeq/ChunkedCons carrier walkers for
;; the read family (`first`/`rest`/`nth`; `count`'s chunked drain is inlined
;; in its Phase-G loop). Mirrors `vs--reduce-carrier` (R6-2b-1): the JS-heap
;; carrier leg the read ops used to FORCE onto their `*Fallback` leaves,
;; ported to `.vs` via the WHITELISTED pure carrier probes ONLY —
;; `__vs-isLazySeq`/`__vs-lazyRealize` force a lazy head to its realized
;; node; `__vs-isCons`/`__vs-consFirst`/`__vs-consRest` walk a realized node
;; — a `Cons` cell, or (wave-6 lane C1, unit 1) a chunked node served
;; head-first one element per step by the same three names. NO `instanceof`
;; (rule 11 — duck-probes only), no module state, value/carrier-based.
;; `__vs-consCell` is the same pure `Cons`-cell carrier `vs-seq` uses.

;; ── L-LAZYSEQ (wave 9 tail, 2026-09-26): THE DELAYED-SEQUENCE CARRIER ────────────
;; `(lazy-seq body)` expands to `(lazy-seq* (fn* [] body))` (macros.vs lazy-seq-core, the form the macro
;; goldens pin). On the wasm leg the carrier is a slab FRAME in the FORM layout the analyzer's scope frames
;; use (analyzer_scope.vs: type key @+0 · count @+16 · slots @+24+4i), built and realized HERE. A linked
;; program's seq rows (program-runtime.wat, the L-LAZYSEQ block) only route it: they reach this code through
;; the two pair names they import — `vs--carrier-head` (force a head) and `vs-cons` (a cell onto a lazy
;; tail) — and read a cell's two slots.
;;   LZSQ [thunk realized? value]  nothing runs at construction; the first force runs the thunk ONCE and
;;        keeps its value (the thunk slot is dropped), every later force answers the kept value — so an
;;        infinite seq costs one frame per step actually read.
;;   CONS [first rest]  `(cons x s)` onto a carrier or a cell keeps s UNFORCED: the recursion
;;        `(lazy-seq (cons n (nats (inc n))))` builds one cell per realized step, never the step after it.
;; A realized value is whatever the thunk answered (nil, a cell, another carrier, a collection); readers
;; force through nested carriers. A linked program runs on one thread, so realize-once is a flag.
;; MEASURED before (2026-09-26, the shipped 22b90bc4): `(first (lazy-seq [1 2]))` -> `RUN-TRIP form 0
;; user/lazy-seq*` — nothing served the name, and no seq row read a delayed carrier.
;; The type key read (`__vs-w-type-key`, native in every frame) unboxes an INT32 box before it reads (a large
;; boxed int would read past the slab), so the scalar key set (`__vs-qNotObject`: INT32 · STRING · BOOL, a
;; native guarded @+0 test — no allocation on the per-step path) answers "no carrier" first.
(defn vs--lz-tk [x]
  (if (__vs-qNotObject x) 0 (__vs-w-type-key x)))
(defn vs--lzsq? [x] (= (vs--lz-tk x) 1364417100))    ;; 'LZSQ'
(defn vs--lcell? [x] (= (vs--lz-tk x) 1397641027))   ;; 'CONS'

;; the carrier: every slot written (frameCreate zeroes nothing — rule 12)
(defn lazy-seq* [thunk]
  (let [b (__vs-frameCreate 1364417100 3)]
    (__vs-frameSetSlotOff b 0 thunk)
    (__vs-frameSetSlotInt b 1 0)
    (__vs-frameSetSlotOff b 2 nil)
    b))

;; a cell: x in front of the lazy seq s, s left unforced
(defn vs--lz-cell [x s]
  (let [b (__vs-frameCreate 1397641027 2)]
    (__vs-frameSetSlotOff b 0 x)
    (__vs-frameSetSlotOff b 1 s)
    b))

;; realize ONE carrier: its thunk's value — run on the first call, kept for every later one
(defn vs--lz-realize [lz]
  (if (= (__vs-frameSlotInt lz 1) 1)
    (__vs-frameSlotOff lz 2)
    (let [f (__vs-frameSlotOff lz 0)
          v (f)]
      (__vs-frameSetSlotOff lz 2 v)
      (__vs-frameSetSlotInt lz 1 1)
      (__vs-frameSetSlotOff lz 0 nil)
      v)))

;; Force a lazy head to its realized non-lazy value: nil, a CONS cell, or whatever non-lazy value a thunk
;; answered — each carrier on the way realized once. The program seq rows' entry (f1 imports this name).
;; (Until 2026-09-26 this forced the JS leg's `LazySeq` through `__vs-lazyRealize`, a host carrier with no
;; in-module rep; the wasm leg's carrier is the LZSQ frame above.)
(defn vs--carrier-head [x]
  (loop [c x]
    (if (vs--lzsq? c) (recur (vs--lz-realize c)) c)))

;; 2-arg nth over a carrier / cell (`-c2-nth2`'s lazy arm): idx forced steps, then the item there; a non-lazy
;; tail answers its own nth at the index left; past the end (or below 0) the out-of-range wall a list's nth
;; answers (vs--c1-nth-oob)
(defn vs--lz-nth [coll idx]
  (if (< idx 0)
    (vs--c1-nth-oob idx)
    (loop [s (vs--carrier-head coll) i idx]
      (if (nil? s)
        (vs--c1-nth-oob idx)
        (if (vs--lcell? s)
          (if (= i 0)
            (__vs-frameSlotOff s 0)
            (recur (vs--carrier-head (__vs-frameSlotOff s 1)) (- i 1)))
          (-c2-nth2 s i))))))

;; wave-6 lane C1 (unit 1): the chunk-draining helper `vs--chunked->cons` is
;; gone — a chunked node answers the node protocol directly (its head is the
;; live chunk's first element, its rest the remainder), so no walker needs a
;; second node shape.

;; Head element of a realized node (nil for anything that is not one).
(defn vs--carrier-first [cur]
  (if (vs--c1-node? cur)
    (vs--c1-node-first cur)
    nil))

;; One-element rest of a realized node: the pure `__vs-consRest`; a non-node
;; passes through unchanged.
(defn vs--carrier-rest1 [cur]
  (if (vs--c1-node? cur)
    (__vs-consRest cur)
    cur))

;; wave-6 lane C1 (unit 1): the per-node normalizer `vs--chunk-node->cons`
;; (R6-2d, 2026-08-30) is gone with the chunk arms — `__vs-consRest` on a
;; chunked node IS the one-element step (the host protocol answers it; the
;; hostless rep is the kernel lazy family, where a cons is a one-element
;; chunked-cons), so the lazy bodies below walk every node the same way and
;; the 2026-08-30 truncation class cannot recur.

;; nth over a Cons/LazySeq carrier — byte-parity with the JS `nth`
;; Cons/LazySeq branch (core.js:3997-4005): walk `idx` steps forcing lazy
;; heads; a non-positive idx returns the head (JS quirk: `while (i>0)` never
;; decrements for idx<=0, returning `_first(cur)`); walking off the end
;; returns `not-found` when provided, else defers the RangeError to the JS
;; leaf (the undefined-vs-nil miss distinction stays byte-identical there).
(defn vs--nth-carrier [coll idx not-found]
  (loop [cur (vs--carrier-head coll) i idx]
    (if (nil? cur)
      (if (nil? not-found) (vs--c1-nth-oob idx) not-found)
      (if (> i 0)
        (recur (vs--carrier-head (vs--carrier-rest1 cur)) (- i 1))
        (vs--carrier-first cur)))))

;; nth over a slab LIST (0x13, R6d BIN-5) — byte-parity with the JS `nth`
;; T_LIST branch (core.js:4020): out-of-range (idx<0 OR idx>=count) returns
;; `not-found` when provided, else defers the RangeError to the JS leaf;
;; in-range indexes the forward element array (`__vs-listSeqArm`, the same
;; read `vs-seq`'s list arm uses).
(defn vs--nth-list [coll idx not-found]
  (let [arr (__vs-listSeqArm coll)
        c (alength arr)]
    (if (or (< idx 0) (>= idx c))
      (if (nil? not-found) (vs--c1-nth-oob idx) not-found)
      (aget arr idx))))

;; rest over a Cons/LazySeq/ChunkedCons carrier — byte-parity with the JS
;; `rest` carrier branches (core.js:4399-4412): a `Cons` returns `_rest`
;; verbatim (incl. nil, matching `coll._rest`); a `LazySeq` realizes then
;; rests the realized node; a `ChunkedCons` (JS iterable branch,
;; `[...coll].slice(1)`) drains to a Cons chain and drops the head. A lazy
;; realize-to-nil degrades to the JS leaf (the never-nil empty-seq contract).
(defn vs--rest-carrier [coll]
  (let [h (vs--carrier-head coll)]
    (if (nil? h)
      (vs--c1-rest-empty coll)
      (if (vs--c1-node? h)
        (__vs-consRest h)
        (vs-rest h)))))

(defn vs-nth
  ;; ── Phase G — real read-dispatch body (G5): the vec arm (bounds
  ;; check + notFound-or-RangeError) lives in the __vs-vecNthArm
  ;; leaf; JS arrays/strings and the unsupported-type throw stay on
  ;; the JS leaf.
  ;; (2-arity: the dispatcher always routes the 3-slot args array —
  ;; third slot undefined — so this arm only serves direct calls;
  ;; defer to the JS leaf to keep miss-behavior byte-identical.)
  ;; ── R6d READ-CARRIER — a top-level `Cons`/`LazySeq` walks `vs--nth-carrier`
  ;; (matching the JS carrier branch, which enters ONLY for a top-level
  ;; `Cons`/`LazySeq` — a bare `ChunkedCons` is NOT a carrier there and falls
  ;; to the `!isRef` notFound/throw via the JS leaf). ── R6d BIN-5 — a slab
  ;; LIST (0x13) indexes via `vs--nth-list` (was a JS `listRest` walk).
  ([coll idx] (-c2-nth2 coll idx))
  ;; wave-6 lane C2: the 3-arity body is `-c2-nth3` (lane block, end of file).
  ([coll idx not-found] (-c2-nth3 coll idx not-found)))

;; ── R6-1 WRITE — ArrayMap (0x16) conj helper. conj a `[k v]` pair onto a
;; map is a direct-write assoc. A slab-vector / map-entry element (type-byte
;; 18) is destructured via `vs-nth` and assoc'd through `vs-assoc` (so the
;; shared AM promote-at-9 path is honored); any non-vector element (another
;; map, a raw/js-array entry) hands the REMAINDER to the JS `conj` leaf from
;; the current accumulator — mirroring the JS conj-onto-map switch
;; (core.js:4079) for the shapes .vs does not own here.
(defn vs--am-conj-rest [m vals i]
  (if (>= i (vs-count vals))                                 ;; wave-6 lane K: vs-count/vs-nth over the slab vals
    m
    (let [v (-c2-nth2 vals i)]
      (if (= (__vs-typeByte v) 18)
        ;; 3-arity `vs-nth` (with not-found nil) rides the GREEN
        ;; `__vs-vecNthArm` for a slab vector; the 2-arity would defer to the
        ;; JS `nth` leaf (arm-off marker) — a slab-vec `[k v]` reads natively.
        (vs--am-conj-rest (-c2-assoc3 m (-c2-nth3 v 0 nil) (-c2-nth3 v 1 nil)) vals (+ i 1))
        ;; wave-6 lane K: the tail as a Cons chain via vs--seq-from, not `.slice`
        (apply __vs-conjFallback m (vs--seq-from vals i))))))

;; ── R6d BIN-5 WRITE — HAMT map (0xED) conj helper, the T_MAP sibling of
;; `vs--am-conj-rest`. `(conj m [k v])` onto a HAMT is a direct-write assoc; a
;; slab-vector `[k v]` element (type-byte 18) destructures via `vs-nth` and
;; assocs through `vs-assoc` (the whitelisted HAMT `__vs-assocSlabArm`). Any
;; non-slab-vector element (a map-entry JS array, another map to merge, a raw
;; JS `[k v]`) hands the REMAINDER to the JS `conj` leaf — mirroring the JS
;; conj-onto-map T_MAP switch (core.js:4119) for the shapes `.vs` does not own.
(defn vs--hm-conj-rest [m vals i]
  (if (>= i (vs-count vals))                                 ;; wave-6 lane K: vs-count/vs-nth over the slab vals
    m
    (let [v (-c2-nth2 vals i)]
      (if (= (__vs-typeByte v) 18)
        (vs--hm-conj-rest (-c2-assoc3 m (-c2-nth3 v 0 nil) (-c2-nth3 v 1 nil)) vals (+ i 1))
        ;; wave-6 lane K: the tail as a Cons chain via vs--seq-from, not `.slice`
        (apply __vs-conjFallback m (vs--seq-from vals i))))))

(defn vs-conj [coll & vals]
  ;; ── Phase G — real write-dispatch body (G6): vec-append /
  ;; set-add / list-prepend arms in .vs (storability-screened);
  ;; conj-onto-map (entry/merge semantics), seqs, JS reps, and
  ;; non-storable elements → JS leaf.
  ;; ── R6-1 WRITE — ArrayMap (0x16) arm: conj a `[k v]` pair onto an AM is
  ;; a direct-write assoc, so it PRESERVES the AM rep (promote-at-9 via the
  ;; shared `vs-assoc` AM path). ── R6d BIN-5 — HAMT map (0xED) arm: the same
  ;; direct-write-assoc for a slab-vector `[k v]` element, via `vs--hm-conj-rest`
  ;; (was the JS T_MAP conj leaf). Non-map colls keep the G6 slab-arm path.
  ;; ── Z1 — the rest coll `vals` now has TWO reps: a host JS array (the uni
  ;; host-collected leg) or a SLAB VEC (the packed sibling-call leg — the P13
  ;; raw-element delivery was the container-band root cause). The am/hm legs
  ;; iterate host-side (alength/aget), so a slab-vec rest materializes through
  ;; `vs--as-host-array` first. The slab-arm leg keeps a slab-vec `vals` ONLY
  ;; for a slab-vec `coll` (the native vec×vec conj arm's fast path); any other
  ;; coll materializes too, so the JS arm + the `__vs-conjFallback` leaf always
  ;; receive the JS-array rep they iterate.
  ;; wave-7 lane C2: the dispatch body is `-c2-conj-vals` (lane block, end
  ;; of file) — a SINGLE-ARITY member, which is what the bake's member-arm
  ;; rule + signature fence can arm. MOVED, not copied.
  (-c2-conj-vals coll vals))

(defn vs-peek [coll]
  ;; ── Phase G — real read-dispatch body (G5): vec-last / list-first
  ;; arms in .vs; JS-array reps + the unsupported throws stay JS.
  ;; ── R6d READ-CARRIER — a `Cons`/`LazySeq`/`ChunkedCons` seq carrier is
  ;; UNSUPPORTED by `peek` (Clojure `peek` is IPersistentStack-only: vectors
  ;; and lists). The JS oracle throws `"peek: unsupported on " + typeof coll`
  ;; = `"peek: unsupported on object"` for these carriers (core.js:4261-4262).
  ;; Self-host that throw in `.vs` (byte-identical message) so the carrier
  ;; case no longer routes through `__vs-peekFallback` — there is NO positive
  ;; carrier value to ground, only the error, so this de-delegates the leg
  ;; without diverging from the oracle (a "peek = first" arm WOULD diverge).
  (if (or (vs--c1-node? coll) (vs--c1-lazy? coll))
    (throw (js/Error. "peek: unsupported on object"))
    (let [tb (__vs-typeByte coll)]
      (if (= tb 18) (__vs-vecPeekArm coll)
        (if (= tb 19) (__vs-listPeekArm coll)
          (vs--c1-peek-rest coll))))))

(defn vs-pop [coll]
  ;; ── Phase G — real write-dispatch body (G6): vec drop-last /
  ;; list rest arms (incl. the empty-pop throws); JS reps + the
  ;; unsupported throws → JS leaf.
  (let [tb (__vs-typeByte coll)]
    (if (= tb 18) (__vs-vecPopArm coll)
      (if (= tb 19) (__vs-listPopArm coll)
        (vs--c1-pop-rest coll)))))

(defn vs-rest [coll]
  ;; ── PKG-1 CORE SEQ-SPINE keystone — tail. `vs-seq` to a `Cons` chain,
  ;; then that chain's `_rest` (a `Cons` or nil). Clojure `rest` is
  ;; "possibly empty, never nil": the nil-tail case (empty seq / single
  ;; element) degrades to the gated JS `rest` leaf (`__vs-restFallback`,
  ;; which returns the canonical empty list-seq) so the never-nil contract
  ;; holds. Vec/map non-empty tails are carried in core.vs.
  ;; ── R6d READ-CARRIER — a `Cons`/`LazySeq`/`ChunkedCons` input is handled
  ;; DIRECTLY by `vs--rest-carrier` (via the whitelisted probes), NOT through
  ;; `vs-seq` (LANE A owns `vs-seq`; a `LazySeq`/`ChunkedCons` input would
  ;; otherwise fall to the gated `__vs-seq` leaf → marker under arm-off). The
  ;; `Cons` case matches the JS oracle's `coll._rest` (incl. nil) exactly.
  (if (or (vs--c1-node? coll) (vs--c1-lazy? coll))
    (vs--rest-carrier coll)
    (let [s (vs-seq coll)]
      (if (nil? s)
        (vs--c1-rest-empty coll)
        (let [t (__vs-consRest s)]
          (if (nil? t) (vs--c1-rest-empty coll) t))))))

(defn vs-next [coll]
  ;; ── PKG-1 CORE SEQ-SPINE keystone — `next` = rest-then-seq, nil when
  ;; empty. `vs-seq` to a `Cons` chain, then its `_rest` — already a seq
  ;; (a `Cons` or nil). No JS leaf: unlike `rest`, the empty case IS nil.
  ;; wave-6 lane C1 (unit 1): a lazy source may realize to a chunked node;
  ;; `__vs-consRest` is its one-element step too (the node protocol), so no
  ;; per-node normalization is needed.
  (let [s (vs-seq coll)]
    (if (nil? s)
      nil
      (__vs-consRest s))))

;; ── C-16 TOTALITY — `subvec`'s argument coercion, verbatim from the JS leaf
;; (core_host.js:5992-6003). CLJS coerces start/end through JS arithmetic:
;; anything that does not land on a finite number becomes 0. `nil` → 0,
;; a non-finite or fractional number truncates via `| 0` (`js/Math.trunc` on
;; a finite value is the same integer for every input the bounds check then
;; accepts), a boolean → 1/0, a string parses (empty string → 0), and every
;; other shape (Ref, object) → 0.
;; port3/vocab OWNER DESIGN (ruling №1; STAGED, NOT ARMED) — the bare-JS
;; NUMBER trio riding u.f0–f3: js/Math.trunc (×2, below) · js/Number.isFinite
;; (×2, below) · js/Number.isInteger (×3: vs-take/vs-drop guards + jit.vs:594).
;; All are PURE f64 ops with exact wasm spellings, so the owner is a native
;; emitter arm, no import and no shim:
;;   isFinite x  ≡ (x == x) & (|x| ≤ DBL_MAX)      — f64.eq/f64.abs/f64.le
;;       (DBL_MAX, not a +Inf compare: a js/Infinity literal would itself be a
;;       new bare-JS callee — the exact class this design retires)
;;   the (if (isFinite x) (trunc x) 0) cluster     — finite guard then
;;       i32.trunc_sat_f64_s, else 0 (the guard preserves the JS 0-on-NaN/±Inf
;;       contract; saturation is unreachable ONLY within i32 range — a finite
;;       |x| ≥ 2^31 clamps where the JS leg carries the full double, which is
;;       why the arm ships STAGED until its consumers' i32 domain is pinned)
;;   isInteger x ≡ finite & (f64.trunc(x) == x)    — f64.trunc/f64.eq
;; The staged, unwired emitters carrying these exact sequences are
;; w5-emit-f64-int-cast / w5-emit-f64-isinteger (jit_wasm.vs), execution-proven
;; over the live slab by test/v_vsinvs_vocab_nilnot_arm_test.mjs. js/Number
;; (×1, the string branch below) is NOT in the trio: string→number parse is the
;; reader's number vocabulary (vs-read-number family), already in-module — its
;; owner is a digit-parse sibling call, not an arm.
(defn vs--subvec-coerce [x]
  (if (nil? x)
    0
    (let [t (__vs-jsTypeof x)]
      (if (__vs-eqStrict t "number")
        (if (js/Number.isFinite x) (js/Math.trunc x) 0)
        (if (__vs-eqStrict t "boolean")
          (if x 1 0)
          (if (__vs-eqStrict t "string")
            (if (= (alength x) 0)
              0
              ;; wave-6 lane K (2026-09-08): the JS ToNumber over the DECIMAL grammar,
              ;; natively: [ws] [sign] digits [. digits] [e [sign] digits] [ws] → the
              ;; truncated integer (the site's `isFinite → trunc, else 0`). Any other
              ;; spelling (hex, Infinity, letters) is NaN under ToNumber → 0 — except a
              ;; `0x`/`Infinity` prefix, where ToNumber is a finite NUMBER: those trap
              ;; loudly (vs--to-number-decimal) rather than answer 0 silently.
              (vs--to-number-decimal x))
            0))))))

(defn vs-subvec
  ;; ── Phase G (G10b) — RRB-slice de-delegation. The slab-vec arm routes
  ;; to the whitelisted eve kernel-dispatch slice (`__vs-vecSliceArm` →
  ;; `_rrbSubvec`, the JS-runtime counterpart of the kernel/wasm
  ;; `vec_slice` primitive).
  ;;
  ;; ── C-16 TOTALITY (2026-07-28, core-collections lane) — `__vs-subvecFallback`
  ;; is GONE from both arities. The four reps that used to reach it are carried
  ;; here: (1) the validation throws (nil coll / nil start / transient /
  ;; non-vector), (2) argument coercion (`vs--subvec-coerce`), (3) the
  ;; out-of-bounds throw, and (4) the heap-array `_type:'vector'` slice.
  ;; Every message is byte-identical to the JS leaf's (core_host.js:5979-6025)
  ;; and the ORDER of the checks is preserved, because the JS body tests
  ;; nil-coll before nil-start before transient before not-a-vector and a
  ;; reordering would change which message a doubly-invalid call reports.
  ;;
  ;; `end` DISCRIMINATES undefined FROM nil and the two are not the same
  ;; value: the JS leaf reads `end === undefined ? c : coerce(end)`, and
  ;; `coerce(null)` is 0 — so `(subvec v 0)` slices to the end while
  ;; `(subvec v 0 nil)` slices to 0. `nil?` cannot tell them apart, so the
  ;; test is `__vs-jsTypeof` == "undefined" (`typeof null` is "object").
  ;; The dispatcher always routes the 3-slot args array with an undefined
  ;; third slot, so the 3-arity is the production path and this is the arm
  ;; that has to get it right.
  ;; port3/vocab OWNER DESIGN (ruling №1; STAGED, NOT ARMED): js/undefined here
  ;; is the last bare-JS VALUE callee on the u.f legs (1 site, u.f0). It has no
  ;; in-module rep BY CONSTRUCTION: knc toVal folds undefined AND null onto the
  ;; one NIL block (kernel_native_coll.js toVal, "nil first"), so on the wasm
  ;; leg the absent-vs-nil discrimination this comment defends ALREADY
  ;; collapses — a NIL-folded absent `end` reads as explicit nil and coerces to
  ;; 0. The owner is therefore a SEMANTIC COLLAPSE, not a shim: 2-arity passes
  ;; nil, the e2 guard becomes (nil? end) (nil-means-end), and the one input
  ;; that changes is the explicit 3-arity (subvec v s nil) — 0-slice today,
  ;; end-slice then. That is a value-behavior call, held for the integrator
  ;; with the port3/vocab report rather than landed as a mechanical port.
  ([v start] (vs--subvec-3 v start nil))              ;; U48: nil, not JS undefined — a value-position JS symref no import-free frame can serve; vs--subvec-3 tests nil?
  ([v start end] (vs--subvec-3 v start end)))

(defn vs--subvec-3 [v start end]
  (if (nil? v)
    (throw (js/Error. "subvec: not a vector"))
    (if (nil? start)
      (throw (js/Error. "subvec: start must be a number"))
      (if (.-_transient v)
        (throw (js/Error. "subvec: not supported on transient vector"))
        (let [tb (__vs-typeByte v)
              arr? (and (= tb -1) (js/Array.isArray v))]
          ;; A heap array is a vector ONLY when tagged `_type:'vector'`; a slab
          ;; Ref only when its type-byte is 18. Everything else throws.
          (if (not (if arr?
                     (__vs-eqStrict (.-_type v) "vector")
                     (= tb 18)))
            (throw (js/Error. "subvec: not a vector"))
            (let [c (if arr? (alength v) (__vs-vecCount v))
                  s2 (vs--subvec-coerce start)
                  e2 (if (nil? end)                        ;; U48: nil? — true for undefined AND nil on the JS leg (== null), the NIL box on the slab leg
                       c
                       (vs--subvec-coerce end))]
              (if (or (< s2 0) (> e2 c) (> s2 e2))
                (throw (js/Error. "subvec: index out of bounds"))
                (if arr?
                  (let [sliced (.slice v s2 e2)]
                    (set! (.-_type sliced) "vector")
                    sliced)
                  (__vs-vecSliceArm v s2 e2))))))))))

(defn vs-first [coll]
  ;; ── PKG-1 CORE SEQ-SPINE keystone — head dispatch. A `Cons` (a `vs-seq`
  ;; result) reads `_first`; vec/list/map read their head via the
  ;; whitelisted head arms (`__vs-vecNthArm 0` / `__vs-listPeekArm` /
  ;; first map-entry). Empty → nil.
  ;; ── wave-6 lane C1 (unit 1) — a chunked node reads its head through the
  ;; same `__vs-consFirst` (the node protocol: the live chunk's first
  ;; element); a `LazySeq` realizes its head then recurses (realize-to-nil →
  ;; nil, matching the JS `realized == null ? undefined`). ── R6d BIN-5 — a slab ArrayMap (0x16)
  ;; reads its first `[k v]` entry (`__vs-amKeysArm`/`__vs-amGetArm`, the same
  ;; entry shape as the HAMT arm) and a slab SET (0xEE) reads its first member
  ;; (`__vs-setSeqArm`). Only string / js-array reps fall to the JS leaf.
  (if (vs--c1-node? coll)
    (vs--c1-node-first coll)
      (if (vs--c1-lazy? coll)
        (let [h (vs--carrier-head coll)]
          (if (nil? h) nil (vs-first h)))
        (let [tb (__vs-typeByte coll)]
          (if (= tb 18)
            (if (= (__vs-vecCount coll) 0) nil (__vs-vecNthArm coll 0))
            (if (= tb 19)
              (if (= (__vs-listCount coll) 0) nil (__vs-listPeekArm coll))
              (if (= tb 237)
                (let [ks (__vs-hmKeysArm coll)]
                  (if (nil? ks) nil (-c2-vector2 (aget ks 0) (-c2-get3 coll (aget ks 0) nil))))
                (if (= tb 22)
                  (let [ks (__vs-amKeysArm coll)]
                    (if (or (nil? ks) (= (alength ks) 0))
                      nil
                      (-c2-vector2 (aget ks 0) (__vs-amGetArm coll (aget ks 0)))))
                  (if (= tb 238)
                    (let [arr (__vs-setSeqArm coll)]
                      (if (or (nil? arr) (= (alength arr) 0)) nil (aget arr 0)))
                    (vs--c1-first-rest coll))))))))))

;; ─── Phase D — seq + iteration core ──────────────────────────
;;
;; 14 fns: seq, _isAsyncIterable, asyncToArray, asyncToVec,
;; reduce, reduceKv, map, mapv, _asIFn, filter, filterv, into,
;; reduced, isReduced.
;;
;; Most use `__vs-` shims because the runtime stubs diverge from
;; V.* (often `seqable`-style fast paths). The shims guarantee
;; V.* semantics through the dispatcher's `_inVsDispatch` guard.
;;
;; `seq` returns a JS generator. The dispatcher passes it through
;; transparently — JS callers do `for...of` / `[...]`, which
;; works regardless of who constructed the generator.

(defn vs-seq [coll]
  ;; ── PKG-1 CORE SEQ-SPINE keystone — the concrete `.vs` EAGER seq.
  ;; The vector arm walks `0 .. (__vs-vecCount coll)` and the HAMT-map arm
  ;; walks the key array (`__vs-hmKeysArm` + per-key `vs-get`, the
  ;; reduce-kv precedent), threading each element through `__vs-consCell`
  ;; — a pure `Cons`-cell value carrier — into a real forward-order `Cons`
  ;; chain (the runtime's minimal non-`Ref` seq node). The WALK is in
  ;; core.vs; the only JS surface is the cell carrier + the whitelisted
  ;; read arms. This is NOT the JS `seq` generator and NOT the kernel lazy
  ;; carrier: `V.seq` (a `function*`) does `yield*` over this chain, and
  ;; `[...cons]` iterates `_first`/`_rest` (`_lazyIterator`) with no gated
  ;; bridge behind it. Empty / nil → nil (parity with JS `seq`). Map
  ;; entries are `[k v]` vectors. List / set / string / cons / js-array
  ;; reps fall to the gated `__vs-seq` JS leaf (honest RED under the S8
  ;; arm-off) until their own arms land — no corpus op needs them yet.
  ;; ── PKG-3 seq-spine completion — a `Cons` (a prior `vs-seq` result)
  ;; is ALREADY a seq, so `(seq aseq)` = the seq (Clojure semantics).
  ;; Return it as-is via the whitelisted `__vs-isCons` probe (mirrors
  ;; the `__vs-isCons` head-dispatch in `vs-first`). Without this arm
  ;; the `Cons`-typebyte falls through to the gated `__vs-seq` JS leaf,
  ;; so `vs-next`/`vs-rest` (which re-`vs-seq` their input) throw the
  ;; `seq` marker under the S8 arm-off on every fold step — the real
  ;; structural blocker the eager fan-out (reduce/into/some/every, and
  ;; PKG-4/5's `vs-next` users) hit. Carrier-only completion, no seq LOGIC.
  ;; R6-2d follow-up (2026-08-30): a ChunkedCons node is ALSO already a seq
  ;; (Clojure: (seq chunked) = chunked) — pass it through like Cons instead
  ;; of falling to the gated `seqChain` JS leaf (reached when a Cons tail
  ;; hands a raw chunked node back into `vs-seq` mid-walk).
  (if (vs--c1-node? coll)
    coll
   (if (vs--c1-lazy? coll)
     ;; ── R6-2d — LAZY carrier arm. A LazySeq is realized ONE level (loop
     ;; through any nested LazySeqs) to its underlying node (Cons /
     ;; ChunkedCons / nil), mirroring `_toSeq` (core.js:6323). This does NOT
     ;; force the tail: an infinite lazy source (iterate / range 0-arity /
     ;; repeat / repeatedly / cycle, or a lazy map/filter over one) yields a
     ;; single realized head cell whose `_rest`/`_more` stays an unrealized
     ;; thunk — the anti-over-realization bar (WAVE-35 named-risk #2).
     ;; `__vs-lazyRealize`/`__vs-isLazySeq` are whitelisted, arm-off-exempt
     ;; carriers (rule 11: pure duck-probes, no `instanceof`, no call-site
     ;; state). The realized node flows on to `vs-map-lazy`/`vs-filter-lazy`
     ;; (Cons via `__vs-consRest`; ChunkedCons via the chunk-drain branch).
     (loop [c coll]
       (if (vs--c1-lazy? c)
         (recur (__vs-lazyRealize c))
         c))
    (let [tb (__vs-typeByte coll)]
      (if (= tb 18)
        (let [cnt (__vs-vecCount coll)]
          (if (= cnt 0)
            nil
            (loop [i (- cnt 1)
                   acc nil]
              (if (< i 0)
                acc
                (recur (- i 1) (__vs-consCell (__vs-vecNthArm coll i) acc))))))
        (if (= tb 237)
          (let [ks (__vs-hmKeysArm coll)]
            (if (nil? ks)
              nil
              (loop [i (- (alength ks) 1)
                     acc nil]
                (if (< i 0)
                  acc
                  (recur (- i 1)
                         (__vs-consCell
                           (-c2-vector2 (aget ks i) (-c2-get3 coll (aget ks i) nil))
                           acc))))))
          ;; ── R6-1-READ — ArrayMap (0x16=22) arm. `__vs-amSeqArm`
          ;; (whitelisted prep) returns an EAGER `Cons` chain of `[k v]`
          ;; map-entries in insertion order (nil for an empty AM), the
          ;; same seq shape the JS `seq` AM branch yields (core.js:5089).
          (if (= tb 22)
            (__vs-amSeqArm coll)
          ;; ── PKG (lazy-family) — LIST arm (type-byte 19). `__vs-listSeqArm`
          ;; (whitelisted, PKG-6) returns the list's elements as a FORWARD-order
          ;; host JS array (`eve.listSeq` head-first). Thread them tail-first
          ;; through `__vs-consCell` into a forward `Cons` chain — the exact
          ;; shape as the vector arm above (reverse index-loop prepend). Empty
          ;; list → nil (parity with JS `seq`). Unblocks `concat`'s list operand
          ;; being walked in-`.vs`. Value/slab-based, rule-11 clean.
          (if (= tb 19)
            (let [arr (__vs-listSeqArm coll)]
              (if (nil? arr)
                nil
                (let [n (alength arr)]
                  (if (= n 0)
                    nil
                    (loop [i (- n 1)
                           acc nil]
                      (if (< i 0)
                        acc
                        (recur (- i 1) (__vs-consCell (aget arr i) acc))))))))
            ;; ── R6-2a LANE-1 — SET arm (type-byte 238 = 0xEE = T_SET).
            ;; `__vs-setSeqArm` (whitelisted, PKG-6) returns the set's members
            ;; as a FORWARD-order host JS array (`eve.setSeq` → wrapResult) —
            ;; the exact seq shape the JS `seq` T_SET branch yields
            ;; (core.js:5160). Thread them tail-first through `__vs-consCell`
            ;; into a forward `Cons` chain, identical to the list arm above.
            ;; Empty set → nil (parity with JS `seq`). Value/slab-based,
            ;; rule-11 clean.
            (if (= tb 238)
              (let [arr (__vs-setSeqArm coll)]
                (if (nil? arr)
                  nil
                  (let [n (alength arr)]
                    (if (= n 0)
                      nil
                      (loop [i (- n 1)
                             acc nil]
                        (if (< i 0)
                          acc
                          (recur (- i 1) (__vs-consCell (aget arr i) acc))))))))
              ;; ── R6-2a LANE-1 — STRING arm. A string is a HOST PRIMITIVE
              ;; (not a slab Ref: `__vs-typeByte` returns -1), so it is
              ;; dispatched by `__vs-jsTypeof` == "string". `(js/Array.from s)`
              ;; spreads the string over its ITERATOR = code points, so each
              ;; element is a single-char string byte-identical to the JS `seq`
              ;; string branch `for (const ch of coll) yield ch` (core.js:5134).
              ;; Thread the chars tail-first through `__vs-consCell` into a
              ;; forward `Cons` chain, exactly like the list/set arms. Empty
              ;; string → `Array.from("")` = `[]` → nil (parity with JS
              ;; `(seq "")` ⇒ nil). Strings are host primitives, so `js/`
              ;; interop + `alength`/`aget` carry the walk with no gated bridge.
              (if (__vs-eqStrict (__vs-jsTypeof coll) "string")
                (let [arr (js/Array.from coll)
                      n (alength arr)]
                  (if (= n 0)
                    nil
                    (loop [i (- n 1)
                           acc nil]
                      (if (< i 0)
                        acc
                        (recur (- i 1) (__vs-consCell (aget arr i) acc))))))
                (if (nil? coll)
                  nil
                  ;; ── rt-knc-arm-fix — JS-ARRAY arm. A plain JS array (or a
                  ;; '_type'-tagged array rep: 'vector'/'list'/'map-entry'/
                  ;; 'js-map'/'js-set'/sorted) previously fell to the
                  ;; `(__vs-seq coll)` JS leaf below — which is the JS `seq`
                  ;; GENERATOR fn: its result object is NEVER nil (even for an
                  ;; empty array) and none of the seq-spine carriers can read
                  ;; it, so every eager nil-terminated `vs-seq` loop
                  ;; (`vs-mapv`/`vs-filterv`/`vs-reduce`/`vs-into`/
                  ;; `vs--seq-realize-into-cons`) saw exactly one PHANTOM
                  ;; element whose `vs-first` read was nil — the
                  ;; `(mapv identity (vec (vals m)))` → `[nil]` defect and
                  ;; `into`'s phantom trailing nil (runtime-only-batch-
                  ;; blocker.md §RESIDUAL FIXED). `__vs-jsArraySeqArm`
                  ;; (whitelisted, sibling of `__vs-listSeqArm`/
                  ;; `__vs-setSeqArm`) extracts the elements EAGERLY (arrays
                  ;; are finite by construction; map-like tags pair up
                  ;; `[k v]` map-entries, matching the JS `seq` array
                  ;; dispatch value-for-value); thread them tail-first
                  ;; through `__vs-consCell` into a forward `Cons` chain,
                  ;; exactly like the list/set/string arms. Empty → nil
                  ;; (parity with JS `(seq [])` ⇒ nil).
                  (if (js/Array.isArray coll)
                    (let [arr (__vs-jsArraySeqArm coll)
                          n (alength arr)]
                      (if (= n 0)
                        nil
                        (loop [i (- n 1)
                               acc nil]
                          (if (< i 0)
                            acc
                            (recur (- i 1) (__vs-consCell (aget arr i) acc))))))
                    ;; P13 close: renamed __vs-seq → __vs-seqChain (the
                    ;; finite Cons-materializer bridge; the bare public-`seq`
                    ;; name collided with the divergent $.seq lazy stub —
                    ;; the s8 pin). The mirror is runtime.seqChain.
                    (__vs-seqChain coll)))))))))))))

(defn vs--seq-realize-into-cons [coll]
  ;; ── R6-2a PREP keystone — the SHARED finite-source realizer the three
  ;; R6-2a op-lanes (LANE-1/2/3) compose over. Walks ANY finite
  ;; `vs-seq`-able source (vector 18 / list 19 / HAMT-map 237 / ArrayMap 22
  ;; / set / string / already-realized `Cons`) into a FRESH forward-order
  ;; `Cons` chain, using ONLY the grounded seq spine (`vs-seq`/`vs-first`/
  ;; `vs-next` + the pure whitelisted `Cons` carriers `__vs-consCell`/
  ;; `__vs-consFirst`/`__vs-consRest`/`__vs-isCons`). NO new whitelisted
  ;; bridge — every symbol here is already grounded or whitelisted.
  ;;
  ;; Semantics (parity with Clojure `seq` at the ELEMENT level):
  ;;   - nil / empty source → nil (Clojure `(seq [])` ⇒ nil). It returns
  ;;     the literal `nil`, i.e. NO type-byte (it is not a slab Ref). The
  ;;     K-bounded gate compares REALIZED ELEMENTS, so this `nil` and the
  ;;     JS `seq` empty-generator both realize to `[]` — parity holds.
  ;;   - head-first insertion/seq order preserved.
  ;;   - FINITE only: it fully realizes the source. A lazy/infinite source
  ;;     is OUT OF SCOPE — the lanes' guards reject those (→ JS fallback,
  ;;     which preserves laziness); if handed a lazy carrier it ASSUMES
  ;;     finite (callers guard) and would force it.
  ;;
  ;; Rep-agnostic by construction: it rides `vs-seq`, so a rep realizes in
  ;; `.vs` exactly when `vs-seq`'s arm for that rep is grounded (vec / list
  ;; / map / AM / Cons today; set / string once a lane lands them). For a
  ;; not-yet-grounded rep `vs-seq` defers to the gated `__vs-seq` leaf —
  ;; honest RED under the S8 arm-off, identical to the rest of core.vs.
  ;;
  ;; Two-pass, tail-recursive, PURE (rule-11 clean — no call-site state, no
  ;; module-level mutation, no closure-shared object): pass 1 walks the
  ;; source front-to-back prepending each head onto `rev` (a REVERSED
  ;; `Cons` chain); pass 2 reverses `rev` into the forward result. `rev` is
  ;; built with `__vs-consCell`, so pass 2 walks it via the pure
  ;; `__vs-consFirst`/`__vs-consRest` carriers. The advance mirrors the
  ;; PKG-4 `vs-mapv` idiom exactly: a realized `Cons` advances through the
  ;; pure `__vs-consRest` (never re-entering the gated `__vs-seq` leaf that
  ;; `vs-next` would hit on a `Cons`), a non-`Cons` seq advances via
  ;; `vs-next`. The forward chain is the runtime's minimal non-`Ref` `Cons`
  ;; seq node — recognized unchanged by every seq-protocol site.
  (loop [remaining (vs-seq coll)
         rev nil]
    (if (nil? remaining)
      ;; pass 2 — reverse `rev` into a forward `Cons` chain.
      (loop [r rev
             fwd nil]
        (if (nil? r)
          fwd
          (recur (__vs-consRest r)
                 (__vs-consCell (vs--c1-node-first r) fwd))))
      ;; pass 1 — prepend the current head, advance the source spine.
      (recur (if (vs--c1-node? remaining)
               (__vs-consRest remaining)
               (vs-next remaining))
             (__vs-consCell (vs-first remaining) rev)))))

;; ── wave-6 lane C1 (unit 2) — THE ITERATOR REP, walked natively.
;; `vs-seq` covers every slab rep, strings, Cons/chunked nodes, LazySeqs and
;; raw JS arrays; for anything else (a generator object, a host iterable) its
;; tail arm hands back an ITERATOR — `-mkIterObj` in core_host.vs, an object
;; carrying a `next` slot that answers `{value, done}` and NOTHING of the node
;; protocol. A walker that only knows nodes reads it as exhausted, which is
;; exactly the defect this pair closes (MEASURED: `(interpose :sep <generator>)`
;; answered `()` against the JS leg's `(1 :sep 2 :sep 3)`).
;;
;; Rule 16 arm (a): iteration is computation wearing a host API — a `function*`
;; is sugar over a hand-rolled `{next}` object — so this is a native `.vs`
;; walk over that protocol, not an interop wall. It is LAZY, one `.next` per
;; forced cell, mirroring the JS `_seqFromIterable`/`-seq-iter-step` cadence:
;; an infinite generator realizes exactly as many cells as a consumer forces,
;; and a single-use generator is stepped once per element on both legs.
(defn vs--iter-seq [it]
  (vs-lazy-seq
    (fn []
      (let [r (.next it)]
        (if (__vs-jsTruthy (.-done r))
          nil
          (__vs-consCell (.-value r) (vs--iter-seq it)))))))

;; `vs-seq`, then normalized to a NODE (a Cons/chunked node, or nil): the
;; iterator rep is wrapped by `vs--iter-seq` and realized one cell so callers
;; can step it with the plain node protocol.
(defn vs--node-seq [coll]
  (let [s (vs-seq coll)]
    (if (nil? s)
      ;; `vs-seq` answers EMPTY — not an iterator — for a bare generator or
      ;; iterator: its tail arm (`__vs-seqChain` → the host `seqHost`) has no
      ;; iterable arm and hands back an already-exhausted iterator, so the
      ;; chain builder returns nil. MEASURED: `(interpose :sep <generator>)`
      ;; answered `()` where the JS leg, whose `_toSeq` DOES carry an iterable
      ;; arm, answered `(1 :sep 2 :sep 3)`. An iterator is recognizable with
      ;; no new callee — it carries a callable `next` — so walk it here.
      (if (nil? coll)
        nil
        (if (__vs-eqStrict (__vs-jsTypeof (.-next coll)) "function")
          (vs-seq (vs--iter-seq coll))
          nil))
      (if (vs--c1-node? s)
        s
        (vs-seq (vs--iter-seq s))))))

(defn vs--finite-rep? [c]
  ;; ── R6-2a LANE-2 — "is `c` a FINITE, non-lazy seqable rep the grounded
  ;; `vs-seq` spine can realize in `.vs`?" This is the laziness-preservation
  ;; gate the widened `map`/`filter` guards consult. TRUE iff `c` is:
  ;;   - an already-realized `Cons` head (`__vs-isCons`) — a first-class
  ;;     realized seq node (its tail is only forced element-by-element by the
  ;;     LAZY `vs-map-lazy`/`vs-filter-lazy` bodies, so no eager forcing), OR
  ;;   - a materialized concrete coll `vs-seq` grounds eagerly: vector (18),
  ;;     list (19), ArrayMap (22), HAMT-map (237), set (238), OR a host string.
  ;; FALSE for every LAZY carrier (LazySeq / ChunkedCons / generator / thunk):
  ;; those are host objects with `__vs-typeByte` == -1, not a `Cons`, not a
  ;; string — so they fall to the JS `__vs-map`/`__vs-filter` lazy carriers
  ;; (WAVE-35 named-risk #2: never eager-force a lazy source). Pure type-byte
  ;; + `__vs-jsTypeof` probes — rule-11 clean (no call-site/module state).
  (if (vs--c1-node? c)
    true
    (let [tb (__vs-typeByte c)]
      (if (or (= tb 18) (= tb 19) (= tb 22) (= tb 237) (= tb 238))
        true
        (__vs-eqStrict (__vs-jsTypeof c) "string")))))

(defn vs--finite-nonvec-coll? [c]
  ;; ── R6-2a LANE-2 — the STRICTER finite gate for the EAGER `take`/`drop`
  ;; realize path. Unlike `vs--finite-rep?` it EXCLUDES both the vector
  ;; (18, handled by the structural-sharing `__vs-vecSliceArm` fast path)
  ;; AND `Cons` — a `Cons` chain MAY carry a lazy tail (e.g. `(cons x (map f
  ;; inf))`), and `take`/`drop`'s realize path fully realizes the source, so
  ;; realizing a Cons-with-lazy-tail would eager-force an infinite seq
  ;; (WAVE-35 named-risk #2 wall). Only MATERIALIZED colls with a knowable
  ;; count and NO possible lazy tail qualify: list (19), ArrayMap (22),
  ;; HAMT-map (237), set (238), OR a host string. Lazy carriers → JS.
  (let [tb (__vs-typeByte c)]
    (if (or (= tb 19) (= tb 22) (= tb 237) (= tb 238))
      true
      (__vs-eqStrict (__vs-jsTypeof c) "string"))))

(defn vs--take-from-cons [n c]
  ;; Eager `take`: walk the first `n` elements of the already-REALIZED
  ;; forward `Cons` chain `c` (produced by `vs--seq-realize-into-cons` over a
  ;; FINITE coll — so bounded, no lazy tail), building a fresh forward `Cons`
  ;; chain via the pure whitelisted carriers. Two-pass reverse (mirrors the
  ;; realizer): pass 1 prepends the first `n` heads onto `rev`, pass 2
  ;; reverses `rev` into forward order. `n <= 0` → nil (empty), no walk. `n`
  ;; past the chain end stops at nil (take is source-bounded). Pure,
  ;; tail-recursive, rule-11 clean.
  (loop [i 0
         cur c
         rev nil]
    (if (if (< i n) (not (nil? cur)) false)
      (recur (+ i 1) (__vs-consRest cur) (__vs-consCell (vs--c1-node-first cur) rev))
      (loop [r rev
             fwd nil]
        (if (nil? r)
          fwd
          (recur (__vs-consRest r) (__vs-consCell (vs--c1-node-first r) fwd)))))))

(defn vs--drop-from-cons [n c]
  ;; Eager `drop`: advance `n` steps down the already-REALIZED forward `Cons`
  ;; chain `c` and return the REMAINING chain as-is (structural sharing — no
  ;; reversal, no new cells). `n <= 0` → the whole chain; `n` past the end →
  ;; nil (empty). Pure, tail-recursive, rule-11 clean.
  (loop [i 0
         cur c]
    (if (if (< i n) (not (nil? cur)) false)
      (recur (+ i 1) (__vs-consRest cur))
      cur)))

(defn vs-_isAsyncIterable [x]
  ;; ── WAVE 6 LANE C1 (unit 2d) — `__vs-isAsyncIterable` GONE. The probe is
  ;; `vs--async-iterable?` in the lane block, which carries the seam's own
  ;; body verbatim; this defn was a bare passthrough, which is exactly the
  ;; shape rule 16 calls fake.
  (vs--async-iterable? x))

(defn vs-asyncToArray [it]
  ;; ── WAVE 6 LANE C1 (unit 2d) — `__vs-asyncToArray` GONE, native in the
  ;; lane block. Its serving body was NOT in `core_host.vs`: the registry row
  ;; reads `(.-asyncToArray vv)`, i.e. the V surface (`core_surface.vs`
  ;; :617-634, Lane C3's file), and `vs--ata` mirrors it step for step.
  (vs--ata it))

(defn vs-asyncToVec [it]
  ;; ── WAVE 6 LANE C1 (unit 2d) — `__vs-asyncToVec` GONE. Same surface body
  ;; (`core_surface.vs` :635-639): the array, then `vector` over it. The host
  ;; calls the ARRAY-TAKING `vs.core-host/vector`; `(apply vs-vector items)`
  ;; is the same call through this file's variadic ctor.
  (.then (vs--ata it) (fn [items] (apply vs-vector items))))

;; ── Phase G — real fold body (G3) ────────────────────────────
;;
;; reduce: 2-arity (init from first), 3-arity (explicit init).
;; The JS export routes ONLY the plain sync arms here: async
;; iterables, the chunked-carrier fast path (ChunkedCons/LazySeq/
;; Cons — 32× fewer thunk calls), and knc-handle runs (whose JS
;; loop carries the Plan #23 §5 Step-4 accumulator-supersede
;; bookkeeping) stay on the JS leaf via the routing guard.
;;
;; Parity quirks preserved deliberately:
;;   - 2-arity over an EMPTY coll calls `(f)` with zero args.
;;   - 2-arity does NOT check `reduced` (the JS 2-arity sync arm
;;     never did); only the 3-arity loop unwraps early-termination.
(defn vs--reduce-carrier [f acc0 seeded?0 cur0]
  ;; ── R6-2b-1 — reduce's JS-heap lazy-carrier leg, ported to .vs.
  ;; Element-walks a `Cons` / `LazySeq` / `ChunkedCons` chain (the reps the
  ;; JS reduce route-guard used to FORCE onto the JS leaf) via the
  ;; whitelisted PURE carrier probes — NO `instanceof`, duck-probes only
  ;; (rule 11): `__vs-isLazySeq`/`__vs-lazyRealize` force a lazy head to its
  ;; realized node; `__vs-isCons`/`__vs-consFirst`/`__vs-consRest` walk a
  ;; `Cons` cell and (wave-6 lane C1, unit 1) a chunked node alike — the node
  ;; protocol serves a chunked node's live chunk head-first, one element per
  ;; step. Early-termination honours `reduced?` exactly like the
  ;; JS body (`vs-isReduced` → `.-_value`). `seeded?0` false = 2-arity
  ;; `(reduce f coll)` (the FIRST element becomes the accumulator; an empty
  ;; source calls `(f)` — Clojure 0-arity); true = 3-arity (`acc0` is init).
  ;;
  ;; CHUNK-BATCH perf note: the JS leg does `_chunk.reduce(f, acc)` (one
  ;; thunk per 64-element chunk). This element-walk applies `f` per element,
  ;; losing that batching. Accepted per the campaign (grounding > perf;
  ;; WAVE-34 Cluster C precedent) — the fold stays in .vs over the node
  ;; protocol alone.
  (loop [acc acc0
         seeded? seeded?0
         cur cur0]
    (if (nil? cur)
      (if seeded? acc (f))
      (if (vs--c1-lazy? cur)
        (recur acc seeded? (__vs-lazyRealize cur))
        (if (vs--c1-node? cur)
          (let [x (vs--c1-node-first cur)]
            (if seeded?
              (let [nxt (f acc x)]
                (if (vs-isReduced nxt)
                  (.-_value nxt)
                  (recur nxt true (__vs-consRest cur))))
              (recur x true (__vs-consRest cur))))
          ;; A tail rep that is not a node (e.g. a raw slab Ref) — mirror
          ;; the JS body's `else break` (return acc).
          (if seeded? acc (f)))))))

(defn vs-reduce
  ;; ── PKG-3 FOLD-EAGER retarget — the bare `(seq/first/next …)` calls
  ;; resolved to the arm-off-stubbed runtime bindings (the JS leaves);
  ;; retargeted onto the grounded PKG-1 `vs-`siblings so the fold is
  ;; carried in core.vs alone.
  ;; ── R6-2b-1 — a `Cons`/`LazySeq`/`ChunkedCons` source (now routed here
  ;; after the JS route-guard dropped its carrier exclusion) is
  ;; element-walked by `vs--reduce-carrier` via the whitelisted carrier
  ;; probes; every other rep keeps the `vs-seq`/`vs-first`/`vs-next` fold.
  ([f coll]
   (if (or (vs--c1-node? coll) (vs--c1-lazy? coll))
     (vs--reduce-carrier f nil false coll)
     (let [s (vs-seq coll)]
       (if (nil? s)
         (f)
         (loop [acc (vs-first s)
                remaining (vs-next s)]
           (if (nil? remaining)
             acc
             (recur (f acc (vs-first remaining)) (vs-next remaining))))))))
  ([f init coll]
   (if (or (vs--c1-node? coll) (vs--c1-lazy? coll))
     (vs--reduce-carrier f init true coll)
     (loop [acc init
            remaining (vs-seq coll)]
       (if (nil? remaining)
         acc
         (let [nxt (f acc (vs-first remaining))]
           ;; PKG-3: `(__vs-isReduced …)`/`(__vs-reducedVal …)` mapped to
           ;; the JS `isReduced`/`_reducedVal` leaves (arm-off-gated).
           ;; Retargeted to the grounded `vs-isReduced` sibling (whitelisted
           ;; `__vs-reducedCheck` probe) + a host `_value` field read — the
           ;; universal accessor every reduced producer (Reduced class +
           ;; duck-typed `{_reduced _value}`) sets, so early-termination is
           ;; carried in core.vs too.
           (if (vs-isReduced nxt)
             (.-_value nxt)
             (recur nxt (vs-next remaining)))))))))

(defn vs-reduceKv [f init coll]
  ;; ── Phase G de-delegation — `reduce-kv` folds `(f acc k v)` over a
  ;; map's entries. The JS `reduceKv` body iterates `hmKeys`/`amKeys`
  ;; (MATERIALISED key arrays, NOT the `seq` generator) and `hmGet` per
  ;; key, with NO `reduced` early-termination. So this body iterates the
  ;; whitelisted `__vs-hmKeysArm` array (a real JS array) by host index
  ;; (`alength`/`aget` — runtime primitives, not gated core ops) and
  ;; reads each value through `vs-get` (the GREEN sibling, whose
  ;; `__vs-hmGetArm` arm `wrapResult`s exactly like the JS body). No
  ;; gated core op, no seq generator — carried in core.vs alone.
  ;;
  ;; The JS body guards `if (!isRef(coll)) return init`; the export's
  ;; AM-shim keeps ArrayMaps on the JS path. So here: only a HAMT
  ;; (type-byte 237) iterates; an empty HAMT (`__vs-hmKeysArm` → nil) or
  ;; any non-HAMT input returns `init` unchanged — matching the JS guard
  ;; for every routed input.
  (let [tb (__vs-typeByte coll)]
    (if (= tb 237)
      (let [ks (__vs-hmKeysArm coll)]
        (if (nil? ks)
          init
          (loop [i 0
                 acc init]
            (if (< i (alength ks))
              (recur (+ i 1) (f acc (aget ks i) (-c2-get3 coll (aget ks i) nil)))
              acc))))
      ;; R6-1-READ — ArrayMap (0x16=22) arm: iterate the pure
      ;; `__vs-amKeysArm` insertion-ordered key array, reading each value
      ;; through `__vs-amGetArm` (mirrors the JS `reduceKv` amKeys/amGet
      ;; iteration, NO `reduced` early-termination). Empty AM → `init`.
      (if (= tb 22)
        (let [ks (__vs-amKeysArm coll)]
          (loop [i 0
                 acc init]
            (if (< i (alength ks))
              (recur (+ i 1) (f acc (aget ks i) (__vs-amGetArm coll (aget ks i))))
              acc)))
        init))))

(defn vs-map-lazy [g coll]
  ;; ── PKG (lazy-family) — the `.vs`-native lazy carrier for `map`. Mirrors
  ;; Clojure `(lazy-seq (cons (g (first s)) (map g (rest s))))`, built on the
  ;; whitelisted lazy carrier (`vs-lazy-seq` → `__vs-lazySeq`) + the pure
  ;; `Cons` carrier (`__vs-consCell`) over the GROUNDED `vs-seq`/`vs-first`.
  ;; NO eager firing: `(g …)` runs only when a cell is realized (rule-11 +
  ;; core-delete-status named-risk #2). `(vs-seq coll)` realizes a CONCRETE
  ;; vector's spine to a `Cons` chain ONCE (first force); the recursion then
  ;; advances that chain via the pure `__vs-consRest`, so the source spine is
  ;; never re-walked. `g` is pre-coerced by `vs-map`, so the user fn is
  ;; applied exactly once per realized element. The result IS the runtime
  ;; `LazySeq`/`Cons` the JS `map` produces, so every seq-protocol site
  ;; (isSeq/_toSeq/_lazyIterator/reduce/into/prStr) recognizes it unchanged.
  (vs-lazy-seq
    (fn []
      ;; wave-6 lane C1 (unit 2c): `vs--node-seq`, not `vs-seq` — the node
      ;; protocol's iterator arm makes a raw generator / exotic lazy carrier
      ;; walk here too, which is what lets `vs-map` retire `__vs-map` outright.
      (let [s (vs--node-seq coll)]
        (if (nil? s)
          nil
          ;; wave-6 lane C1 (unit 1): a chunked node walks through the same
          ;; `vs-first` / `__vs-consRest` step as a Cons (the node protocol),
          ;; so the map body has ONE arm — element-parity with the JS map
          ;; ChunkedCons arm (core.js:5416-5421), one thunk per element.
          (__vs-consCell (g (vs-first s))
                         (vs-map-lazy g (__vs-consRest s))))))))

(defn vs-map-multi [f colls]
  (vs-lazy-seq
    (fn []
      ;; wave-6 lane K (2026-09-08): the per-force `seqs` / `heads` / `tails` are Cons
      ;; chains (`__vs-consCell`, the vs-seq spine's own carrier), never fresh slab
      ;; vectors — a slab vector re-boxes each head, which truncates an integral
      ;; double above 2^31 (MEASURED: `(vs-vector 9999999999)` → 1410065407); the JS
      ;; arrays this replaces (`js/Array.of` + `.push`) carried the values verbatim,
      ;; and so does a Cons cell. `seqs` is built LAST-COLL-FIRST so one forward
      ;; walk conses `heads`/`tails` back into coll order. `f` is applied with
      ;; `apply` (a Cons chain is iterable) — the `.apply f nil heads` was this.
      (let [rseqs (vs--map-multi-seqs colls)]
        (if (= rseqs false)
          nil
          (let [heads (loop [r rseqs acc nil]
                        (if (nil? r)
                          acc
                          (recur (__vs-consRest r) (__vs-consCell (vs-first (vs--c1-node-first r)) acc))))
                tails (loop [r rseqs acc nil]
                        (if (nil? r)
                          acc
                          (let [s (vs--c1-node-first r)]
                            (recur (__vs-consRest r)
                                   (__vs-consCell (if (vs--c1-node? s) (__vs-consRest s) (vs-next s)) acc)))))]
            (__vs-consCell (apply f heads)
                           (vs-map-multi f tails))))))))

(defn vs-map [f & colls]
  ;; ── PKG (lazy-family) — single-coll lazy map over a CONCRETE vector
  ;; (type-byte 18) or an existing `Cons` seq routes to the `.vs`-native
  ;; `vs-map-lazy` (above), so `V.count(V.map …)` is self-hosted end-to-end
  ;; via vs-count's seq-walk arm. Multi-coll / transducer (0 colls) / async /
  ;; list / set / string / lazy sources keep the JS `__vs-map` carrier
  ;; (byte-identical to production; honest RED under the S8 arm-off) — a
  ;; deliberately NARROW arm so no exotic source silently changes shape.
  ;; ── R6-2a LANE-2 — the single-coll guard is WIDENED from `tb18|Cons` to
  ;; ANY finite non-lazy rep (`vs--finite-rep?`: vec/list/AM/HAMT/set/string/
  ;; Cons). `vs-map-lazy` rides the grounded `vs-seq` spine, which now covers
  ;; every one of those reps, and it is itself LAZY (each `(g …)` fires only
  ;; on cell realization) — so widening the SOURCE set does NOT eager-force
  ;; anything, and a genuinely lazy source (LazySeq/ChunkedCons/generator —
  ;; `vs--finite-rep?` false) still falls to the JS `__vs-map` carrier,
  ;; preserving laziness. Multi-coll / transducer (0 colls) / async stay JS.
  ;; ── R6-2d — arity/source dispatch matching the JS `map` oracle
  ;; (core.js:5397-5433):
  ;;   • 1 coll, source is a finite rep (`vs--finite-rep?`) OR a LazySeq
  ;;     (`__vs-isLazySeq`, WIDENED here) → the `.vs`-native lazy `vs-map-lazy`
  ;;     (rides the grounded vs-seq spine, incl. its new lazy-carrier arm).
  ;;   • 1 coll, ANY OTHER lazy carrier (raw ChunkedCons / generator) or an
  ;;     ASYNC iterable → the JS `__vs-map` (platform floor; the async arg is
  ;;     neither finite-rep nor LazySeq, so it falls here without a gated
  ;;     async probe).
  ;;   • 0 colls (transducer arity) → JS `__vs-map` (platform floor).
  ;;   • ≥2 colls (multi-coll) → the `.vs`-native `vs-map-multi` (parallel
  ;;     walk, stop-at-shortest — mirrors core.js:5427-5432).
  ;; ── WAVE 6 LANE C1 (unit 2c) — `__vs-map` is GONE from this body; all
  ;; four arms are native. The source guard (`vs--finite-rep?` /
  ;; `__vs-isLazySeq`) is DELETED rather than widened: `vs-map-lazy` now
  ;; rides `vs--node-seq`, which walks every rep the guard used to admit
  ;; PLUS the raw generator / exotic lazy carriers it used to exclude, at
  ;; the same one-cell-per-force laziness. Arm order mirrors the host
  ;; oracle exactly (core_host.vs `map` :3669-3698): 0 colls first
  ;; (transducer), then the 1-coll ASYNC probe, then the 1-coll lazy walk,
  ;; then the multi-coll parallel walk.
  (let [nc (alength colls)]
    (if (= nc 1)
      (let [c (aget colls 0)
            g (vs-_asIFn f)]
        (if (vs--async-iterable? c)
          (vs--map-async g c)
          (vs-map-lazy g c)))
      (if (= nc 0)
        (vs--map-xf (vs-_asIFn f))
        (vs-map-multi (vs-_asIFn f) colls)))))

(defn vs-mapv [f coll]
  ;; ── PKG-4 retarget — the eager body now composes over the GROUNDED
  ;; `.vs` siblings (`vs-seq`/`vs-first`/`vs-next`/`vs-conj`/`vs-vector`)
  ;; and the grounded `vs-_asIFn` coercion, so no bare public op resolves
  ;; to a gated JS runtime binding under the S8 arm-off. The JS leaf's
  ;; transient is a perf idiom; persistent conj over a vector is
  ;; observably identical. `vs-_asIFn` coerces IFn-callable values
  ;; (keywords, maps, vectors) exactly like the JS `_asIFn`.
  (let [g (vs-_asIFn f)]
    (loop [acc (-c2-vector0)
           remaining (vs-seq coll)]
      (if (nil? remaining)
        acc
        (recur (-c2-conj2 acc (g (vs-first remaining)))
               ;; Advance a REALIZED `Cons` (the vec/map arm of `vs-seq`)
               ;; through the pure whitelisted carrier `__vs-consRest`, so
               ;; the tail never re-enters the gated `__vs-seq` JS leaf that
               ;; `vs-next` would hit on a `Cons` (PKG-1's `vs-seq` has no
               ;; `.vs` Cons pass-through arm — see the PKG-4 report). A
               ;; non-`Cons` seq (list/set/string reps, whose `vs-seq`
               ;; defers to `__vs-seq` in production) advances via `vs-next`.
               (if (vs--c1-node? remaining)
                 (__vs-consRest remaining)
                 (vs-next remaining)))))))

(defn vs-_asIFn [f]
  ;; ── PKG-4 grounding — the real `.vs` IFn-coercion, replacing the
  ;; `__vs-asIFn` JS-leaf bridge. Mirrors core.js `_asIFn`:
  ;;   fn                  → identity (already callable)
  ;;   keyword             → (fn [c nf] (get c kw nf))  — coll is the arg
  ;;   map/set/vector/ref  → (fn [x nf] (get f x nf))   — f is the coll
  ;;   nil / non-callable  → throw (parity with the JS TypeErrors)
  ;; The keyword-vs-collection split preserves the JS arg-order quirk:
  ;; `(kw coll)` = `(get coll kw)` but `(m x)` = `(get m x)`. `fn?` /
  ;; `keyword?` / `ifn?` are runtime primitives (not gated core ops),
  ;; and each closure reads through `vs-get` (the GREEN sibling), so the
  ;; whole body stands alone under the S8 arm-off.
  (if (fn? f)
    f
    (if (nil? f)
      (throw (js/Error. "Cannot invoke nil as a function"))
      (if (keyword? f)
        (fn [c nf] (-c2-get3 c f nf))
        (if (ifn? f)
          (fn [x nf] (-c2-get3 f x nf))
          (throw (js/Error. "Expected a function or IFn-callable value")))))))

(defn vs-filter-lazy [g coll]
  ;; ── PKG (lazy-family) — the `.vs`-native lazy carrier for `filter`.
  ;; Mirrors the JS `filter` inner loop: skip non-matching elements, emit a
  ;; `Cons` on the first match with a lazy tail. Same carriers/discipline as
  ;; `vs-map-lazy`: whitelisted `vs-lazy-seq` + `__vs-consCell` over the
  ;; grounded `vs-seq`/`vs-first`, no eager pred firing beyond the elements
  ;; actually realized. `__vs-jsTruthy` pins Clojure truthiness (only
  ;; false/nil exclude; 0/'' INCLUDE — parity with the JS `pred(v)` check).
  ;; `g` is pre-coerced by `vs-filter`.
  (vs-lazy-seq
    (fn []
      ;; wave-6 lane C1 (unit 2c): `vs--node-seq` (see `vs-map-lazy`).
      (loop [s (vs--node-seq coll)]
        (if (nil? s)
          nil
          ;; wave-6 lane C1 (unit 1): a chunked node walks through the same
          ;; `vs-first` / `__vs-consRest` step as a Cons (the node protocol),
          ;; so the filter body has ONE arm — element-parity with the JS
          ;; filter ChunkedCons arm (core.js:5496-5509).
          (let [x (vs-first s)]
            (if (__vs-jsTruthy (g x))
              (__vs-consCell x (vs-filter-lazy g (__vs-consRest s)))
              (recur (vs--node-seq (__vs-consRest s))))))))))

(defn vs-filter [pred coll]
  ;; ── PKG (lazy-family) — single-coll lazy filter over a CONCRETE vector
  ;; (type-byte 18) or a `Cons` seq routes to the `.vs`-native
  ;; `vs-filter-lazy`; every other rep keeps the JS `__vs-filter` carrier
  ;; (byte-identical to production; honest RED under the arm-off). Narrow
  ;; arm, same rationale as `vs-map`.
  ;; ── R6-2a LANE-2 — same widening as `vs-map`: `tb18|Cons` → ANY finite
  ;; non-lazy rep (`vs--finite-rep?`). `vs-filter-lazy` rides the grounded
  ;; `vs-seq` spine and is LAZY (pred fires only on realized cells), so a
  ;; finite non-vector source is now self-hosted while a lazy source still
  ;; falls to the JS `__vs-filter` carrier (laziness preserved).
  ;; ── R6-2d — WIDENED (mirror of `vs-map`): a finite rep OR a LazySeq
  ;; (`__vs-isLazySeq`) self-hosts via `vs-filter-lazy` (rides the grounded
  ;; vs-seq spine + its lazy-carrier arm; stays lazy — pred fires only on a
  ;; realized cell). Any other lazy carrier (raw ChunkedCons / generator) or
  ;; an ASYNC iterable falls to the JS `__vs-filter` (platform floor; the
  ;; async arg is neither finite-rep nor LazySeq, so no gated async probe).
  ;; ── WAVE 6 LANE C1 (unit 2c) — `__vs-filter` is GONE. Arm order is the
  ;; host oracle's (core_host.vs `filter` :3700-3722): undefined coll =
  ;; transducer arity FIRST (it is the arity check, and it precedes the
  ;; `_asIFn` coercion there too), then the ASYNC probe, then the lazy
  ;; walk — which now rides `vs--node-seq`, so the old finite-rep guard
  ;; is deleted rather than widened (see `vs-map`).
  (if (vs--undef? coll)
    (vs--filter-xf (vs-_asIFn pred))
    (let [g (vs-_asIFn pred)]
      (if (vs--async-iterable? coll)
        (vs--filter-async g coll)
        (vs-filter-lazy g coll)))))

(defn vs-filterv [pred coll]
  ;; ── PKG-4 retarget — eager body over the GROUNDED `.vs` siblings
  ;; (`vs-seq`/`vs-first`/`vs-next`/`vs-conj`/`vs-vector`) + `vs-_asIFn`,
  ;; so no bare public op lands on a gated JS runtime binding under the
  ;; S8 arm-off. `__vs-jsTruthy` (historical name, whitelisted) pins
  ;; CLOJURE truthiness: only false/nil exclude; a pred returning 0/''
  ;; INCLUDES the element, matching truth_/compiled-if.
  (let [g (vs-_asIFn pred)]
    (loop [acc (-c2-vector0)
           remaining (vs-seq coll)]
      (if (nil? remaining)
        acc
        (let [x (vs-first remaining)]
          (recur (if (__vs-jsTruthy (g x)) (-c2-conj2 acc x) acc)
                 ;; Same Cons-tail advance as `vs-mapv`: step a realized
                 ;; `Cons` via `__vs-consRest` (avoids the gated `__vs-seq`
                 ;; leaf that `vs-next` re-enters on a `Cons`); non-`Cons`
                 ;; seqs advance via `vs-next`.
                 (if (vs--c1-node? remaining)
                   (__vs-consRest remaining)
                   (vs-next remaining))))))))

(defn vs-into [to from]
  ;; ── Phase G — real eager body (G3): `(reduce conj to (seq from))`
  ;; composed as a loop over the public `conj` leaf (which handles
  ;; map-entry pairs onto maps identically to the JS into's per-type
  ;; arms; the JS transients are perf idioms). The knc fast path and
  ;; the AM-shim run in the JS export BEFORE routing here. `nil`/empty
  ;; `from` returns `to` unchanged. PKG-3 FOLD-EAGER retarget: the bare
  ;; `(seq/conj/first/next …)` calls now resolve to the grounded PKG-1
  ;; `vs-`siblings, so the fold is carried in core.vs alone.
  ;;
  ;; ── R6-1-CONSTRUCT — MAP-target branch. JS `into` (core.js:5449)
  ;; transients a map `to` and assoc!s every `[k v]` pair of `from`,
  ;; then `persistentMap` → a 0xED HAMT (matches the AM-parity oracle,
  ;; and preserves `to`'s existing entries). The generic conj-loop
  ;; below can't carry this under the AM arm-off: `from` may be a JS
  ;; generator (e.g. `V.seq(HM9)`) whose `(vs-seq from)` falls to the
  ;; gated `__vs-seq` leaf, and `(vs-conj map map-entry)` has no AM
  ;; write arm. So for a map target (HAMT 0xED / ArrayMap 0x16), seed a
  ;; HAMT with `to`'s entries (`vs--map-entries-into`), materialize
  ;; `from` via host `Array.from` (works on any iterable — generator,
  ;; slab Ref, JS array — WITHOUT re-entering `vs-seq`), and assoc each
  ;; pair. A pair is a slab vector (`__vs-vecNthArm`) or a JS
  ;; `[k v]` array (`aget`). Non-map targets keep the generic loop.
  (let [tb (__vs-typeByte to)]
    (if (or (= tb 237) (= tb 22))
      ;; wave-6 lane K (2026-09-08): walk `from` through the grounded `vs-seq` spine
      ;; (re-`vs-seq`ing the tail, the into-lazy-empty-tail-fix idiom below) instead of
      ;; materializing a host JS array with `js/Array.from`.
      (loop [s (vs-seq from)
             acc (vs--map-entries-into (__vs-eveHamtEmpty) to)]
        (if (nil? s)
          acc
          (let [e (vs-first s)
                k (if (js/Array.isArray e) (aget e 0) (__vs-vecNthArm e 0))
                v (if (js/Array.isArray e) (aget e 1) (__vs-vecNthArm e 1))]
            (recur (vs-seq (vs-next s)) (-c2-assoc3 acc k v)))))
      (loop [acc to
             remaining (vs-seq from)]
        ;; ── into-lazy-empty-tail-fix — `remaining` advances via `vs-next`,
        ;; whose `__vs-consRest` hands back the head cell's RAW `_rest`. When
        ;; that rest is a LazySeq that REALIZES TO EMPTY (the tail of a
        ;; finite lazy source, e.g. `(map f [1 2 3])`), the object is not
        ;; `nil` — so a bare `(nil? remaining)` runs one extra step and
        ;; conj's `(vs-first remaining)` = nil (realize-to-nil) as a PHANTOM
        ;; trailing element (count 4 / nth 3 = nil defect). Re-`vs-seq` the
        ;; carrier so an exhausted lazy tail normalizes to `nil` and the
        ;; loop terminates. A LEGITIMATE nil element rides inside a real
        ;; `Cons` cell (`_first` = nil, the cell itself non-nil), so
        ;; `(vs-seq remaining)` returns that Cons (not nil) and the nil still
        ;; yields — `(into [] (map (constantly nil) [1 2 3]))` → [nil nil nil].
        (let [s (vs-seq remaining)]
          (if (nil? s)
            acc
            (recur (-c2-conj2 acc (vs-first s))
                   (vs-next s))))))))

(defn vs-reduced [val]
  ;; ── Phase G — real .vs body (G7): duck-typed Reduced — the
  ;; `_reduced`/`_value` protocol every consumer checks (isReduced
  ;; duck-types; _reducedVal reads `_value`), plus `val` for the
  ;; instanceof-era field readers. Interoperates with the JS class.
  (js-obj "_reduced" true "_value" val "val" val))

(defn vs-isReduced [x]
  ;; ── WAVE 6 LANE C1 (unit 2e) — `__vs-reducedCheck` GONE. The seam body is
  ;; `reduced-flag-true-js` (gen-ir-boot-artifact.mjs :1099):
  ;;   x != null && x._reduced === true
  ;; and the `=== true` is load-bearing — a `_reduced` of 1 or "yes" is NOT
  ;; reduced. The field read is symmetric with `vs-reduced` two forms above,
  ;; which MINTS `_reduced` through `js-obj`, so this is not rep coupling:
  ;; this file both writes and reads that flag. The typeof narrowing cannot
  ;; change the answer (on a number / string / boolean / symbol / bigint,
  ;; `._reduced` is undefined in JS, hence false) and it keeps a field read
  ;; off a primitive.
  (if (vs--loose-nil? x)
    false
    (if (__vs-eqStrict (__vs-jsTypeof x) "object")
      (__vs-eqStrict (.-_reduced x) true)
      (if (__vs-eqStrict (__vs-jsTypeof x) "function")
        (__vs-eqStrict (.-_reduced x) true)
        false))))

;; ─── Phase D — chunked seq + lazy seq + cons ─────────────────
;;
;; 11 fns + 4 class re-exports (CHUNK_SIZE / ArrayChunk /
;; ChunkBuffer / ChunkedCons — re-exports, not callable, no
;; dispatcher treatment).
;;
;; chunk_buffer, chunk_append, chunk_cons, chunk, chunk_first,
;; chunk_rest, chunked_seq_QMARK_, isSeq, lazy_seq, cons,
;; _seqFromIterable.
;;
;; Most have divergent runtime stubs → use `__vs-` shims.
;; `cons` has a direct V.* runtime stub; calls bare `(cons x
;; coll)`.

(defn vs-chunk-buffer [capacity]
  (__vs-chunkBuffer capacity))

(defn vs-chunk-append [buf val]
  (__vs-chunkAppend buf val))

(defn vs-chunk-cons [chunk rest]
  (__vs-chunkCons chunk rest))

(defn vs-chunk [buf]
  (__vs-chunk buf))

(defn vs-chunk-first [s]
  (__vs-chunkFirst s))

(defn vs-chunk-rest [s]
  (__vs-chunkRest s))

(defn vs-chunked-seq? [s]
  (__vs-chunkedSeq s))

(defn vs-isSeq [x]
  (__vs-isSeq x))

(defn vs-lazy-seq [thunk]
  (__vs-lazySeq thunk))

(defn vs-cons [x coll]
  ;; ── R6-2a LANE-3 — grounded `.vs` cons over the seq spine. Build a
  ;; real `Cons` head whose `_first` is `x` and whose `_rest` is
  ;; `(vs-seq coll)` — the GREEN grounded eager seq. This mirrors the JS
  ;; `cons` oracle (core.js:5786) exactly for the reps `vs-seq` grounds:
  ;;   - `(cons x nil)`   → `vs-seq` nil → `(__vs-consCell x nil)` = a
  ;;     1-element seq `(x)` (rest empty, NOT nil-in-the-chain) — parity
  ;;     with JS `coll == null → new Cons(x, null)`.
  ;;   - `(cons x [])`    → `vs-seq` empty vec is nil (cnt 0) → same
  ;;     1-element seq `(x)` — parity with the empty-vec `seq`→nil path.
  ;;   - `(cons x coll)`  → rest is `(vs-seq coll)` = `(seq coll)`, the
  ;;     JS `else` arm's `new Cons(x, seq'd-coll)` shape.
  ;;   - `(cons x aseq)`  → `vs-seq` returns a `Cons` input as-is (the
  ;;     `__vs-isCons` short-circuit), so rest = coll — parity with JS
  ;;     `isSeq(coll) → new Cons(x, coll)`.
  ;; Result type-byte = a real `Cons` (the `__vs-consCell` carrier =
  ;; `new Cons(h,t)`), matching JS `cons`'s `new Cons(...)`. `vs-cons`
  ;; lights up per-rep exactly as `vs-seq` grounds reps (vec/list/HAMT/
  ;; Cons GREEN; set/string/js-array fall to the gated `__vs-seq` leaf,
  ;; honest RED under S8 arm-off). Pure carrier + the GREEN `vs-seq`
  ;; sibling — no call-site/module state, rule-11 clean.
  ;; ── L-LAZYSEQ (2026-09-26): onto a delayed carrier or a cell, a CONS cell that keeps
  ;; coll UNFORCED (the program's cons / conj rows route exactly these here; the rest
  ;; of the reps keep the eager body below).
  (let [tk (vs--lz-tk coll)]
    (if (or (= tk 1364417100) (= tk 1397641027))            ;; 'LZSQ' · 'CONS'
      (vs--lz-cell x coll)
      (__vs-consCell x (vs-seq coll)))))

(defn vs-_seqFromIterable [iter]
  (__vs-seqFromIterable iter))

;; ─── Phase D — lazy seq combinators ──────────────────────────
;;
;; 16 fns: take, drop, take_while, drop_while, concat, iterate_,
;; range_, repeat_, repeatedly, cycle_, interleave, interpose,
;; map_indexed, keep, distinct, partition.
;;
;; Most have divergent runtime stubs. The .vs ports use `__vs_*`
;; shims to preserve V.* semantics.

(defn vs-take [n coll]
  ;; ── PKG-5 partial win — eager vec-slice arm. `take` over a CONCRETE
  ;; vector (type-byte 18) rides the whitelisted `__vs-vecSliceArm` (the
  ;; same RRB slice `vs-subvec`/G10b use): the head [0,n) is a
  ;; structural-sharing subvec, so NO thunk is forced and NO user fn is
  ;; called — laziness is unobservable for a fully-realized vector
  ;; (count/first/nth/= parity holds). `vecSliceArm` self-validates
  ;; (integer n, 0<=n<=count) and returns nil for out-of-range / boolean /
  ;; nil / non-integer n and non-vec colls, which falls to the gated JS
  ;; `take` lazy carrier (`__vs-take`) — the honest RED arm for lazy /
  ;; infinite inputs where eager realization WOULD change semantics
  ;; (core-delete-status named-risk #2). No clamping arithmetic in .vs:
  ;; a bad `n` is rejected by the arm's own bounds check, not by touching
  ;; a possibly-nil `n`.
  ;;
  ;; ── R6-2a LANE-2 — WIDENED beyond the tb18 slice to any FINITE non-vector
  ;; concrete coll (`vs--finite-nonvec-coll?`: list/AM/HAMT/set/string). For
  ;; those, `n` is validated as a host integer, the FINITE source is fully
  ;; realized into a `Cons` chain (`vs--seq-realize-into-cons`, bounded — no
  ;; lazy tail possible for these reps, so no eager-forcing of an infinite
  ;; seq), and the first `n` are walked into a fresh chain (`vs--take-from-
  ;; cons`). `Cons` is DELIBERATELY excluded from this path (it can carry a
  ;; lazy tail) — a `Cons` / lazy carrier / non-integer `n` still falls to
  ;; the gated JS lazy `__vs-take`, preserving laziness (named-risk #2).
  ;;
  ;; ── SEQ-PRODUCT (take/drop seq-semantics) — Clojure `take`/`drop`
  ;; products are SEQS, never vectors: `(take 3 [1 2 3 4 5])` prints
  ;; `(1 2 3)` and `(seq? …)`/`isSeq` is true. The `__vs-vecSliceArm`
  ;; result is a concrete subvec (type-byte 18, a VECTOR — `isSeq`
  ;; false, prints `[1 2 3]`), so it is realized into a forward `Cons`
  ;; chain via `vs-seq` (the eager seq-spine: whitelisted `__vs-vecCount`
  ;; / `__vs-vecNthArm` read arms + the `__vs-consCell` carrier, all
  ;; arm-off-exempt — census stays clean, no user fn, no thunk forced).
  ;; An EMPTY slice (`vs-seq` → nil) becomes an empty lazy carrier
  ;; (`vs-lazy-seq`, arm-off-exempt) so the product is STILL a seq that
  ;; iterates to `()` — the never-nil empty-seq contract, keeping
  ;; `(take 0 v)` iterable. The subvec slice still does the bounds check
  ;; + structural read; only the product TYPE changes.
  ;; ── WAVE 6 LANE C1 (unit 2c) — `__vs-take` is GONE. The arms above are
  ;; UNCHANGED (tb18 subvec slice, then the finite-non-vector realize); what
  ;; was the fall-to-host leg in each of them is now the native lazy walk
  ;; `vs--take-lazy`. Added ahead of them, in the host oracle's own order
  ;; (core_host.vs `take` :10185-10220): the nil-`n` NPE (which precedes
  ;; everything, transducer arity included), the transducer arity itself,
  ;; and the ASYNC probe. `n` is NOT touched arithmetically before those
  ;; checks — `vs--take-lazy` owns the boolean coercion and the
  ;; non-finite/non-number emptiness rule.
  (if (vs--loose-nil? n)
    (vs--take-npe)
    (if (vs--undef? coll)
      (vs--take-xf n)
      (if (vs--async-iterable? coll)
        (vs--take-async n coll)
        (let [tb (__vs-typeByte coll)]
          (if (= tb 18)
            (let [res (__vs-vecSliceArm coll 0 n)]
              (if (nil? res)
                (vs--take-lazy n coll)
                (let [s (vs-seq res)]
                  (if (nil? s) (vs-lazy-seq (fn [] nil)) s))))
            (if (and (js/Number.isInteger n) (vs--finite-nonvec-coll? coll))
              (vs--take-from-cons n (vs--seq-realize-into-cons coll))
              (vs--take-lazy n coll))))))))

(defn vs-drop [n coll]
  ;; ── PKG-5 partial win — eager vec-slice arm (mirror of vs-take):
  ;; `drop` over a concrete vector returns the tail [n,count) as a subvec
  ;; via the whitelisted `__vs-vecSliceArm`. No thunk forced, no user fn
  ;; called. Out-of-range / non-integer / non-vec `n` falls to the gated
  ;; JS `drop` lazy carrier (`__vs-drop`).
  ;;
  ;; ── R6-2a LANE-2 — WIDENED (mirror of `vs-take`): any FINITE non-vector
  ;; concrete coll (`vs--finite-nonvec-coll?`) with an integer `n` realizes
  ;; via `vs--seq-realize-into-cons` and returns the tail after `n` steps
  ;; (`vs--drop-from-cons`, structural sharing). `Cons` / lazy carriers /
  ;; non-integer `n` fall to the gated JS lazy `__vs-drop` (laziness kept).
  ;;
  ;; ── SEQ-PRODUCT (take/drop seq-semantics) — mirror of `vs-take`:
  ;; the `__vs-vecSliceArm` tail is a subvec (VECTOR, `isSeq` false);
  ;; Clojure `drop` yields a SEQ (`(drop 2 [1..5])` → `(3 4 5)`,
  ;; `isSeq` true). Realize the tail into a `Cons` chain via `vs-seq`
  ;; (arm-off-exempt read arms + carrier — census clean); an empty tail
  ;; (`vs-seq` → nil) becomes an empty lazy carrier so the product stays
  ;; an iterable seq (never-nil empty-seq contract). Out-of-range `n`
  ;; still falls to the gated JS `__vs-drop`.
  ;; ── WAVE 6 LANE C1 (unit 2c) — `__vs-drop` is GONE, same shape as
  ;; `vs-take`: the two existing arms keep their bodies and their
  ;; fall-legs become the native `vs--drop-lazy`. Ahead of them, the host
  ;; oracle's order (core_host.vs `drop` :3744-3769): the transducer arity
  ;; (with ITS OWN non-number-`n` throw — a plain Error with a different
  ;; message than take's TypeError, preserved verbatim) and the ASYNC
  ;; probe. Unlike `take`, a nil `n` does NOT throw on the 2-arg call —
  ;; `vs--drop-lazy` reads it as a 0 skip.
  (if (vs--undef? coll)
    (if (__vs-eqStrict (__vs-jsTypeof n) "number")
      (vs--drop-xf n)
      (throw (js/Error.
               (__vs-strConcat "drop: n must be a number, got "
                               (__vs-jsTypeof n)))))
    (if (vs--async-iterable? coll)
      (vs--drop-async n coll)
      (let [tb (__vs-typeByte coll)]
        (if (= tb 18)
          (let [res (__vs-vecSliceArm coll n (__vs-vecCount coll))]
            (if (nil? res)
              (vs--drop-lazy n coll)
              (let [s (vs-seq res)]
                (if (nil? s) (vs-lazy-seq (fn [] nil)) s))))
          (if (and (js/Number.isInteger n) (vs--finite-nonvec-coll? coll))
            (vs--drop-from-cons n (vs--seq-realize-into-cons coll))
            (vs--drop-lazy n coll)))))))

(defn vs-take-while-lazy [g coll]
  ;; ── C-20 RESIDUE PORT (core-host-seq-library lane) — the `.vs`-native
  ;; lazy carrier for `take-while`, built on the SAME whitelisted pieces as
  ;; the measured-GREEN `vs-filter-lazy`: `vs-lazy-seq` (→ `__vs-lazySeq`)
  ;; mints the carrier, `__vs-consCell` is the pure Cons cell, and the walk
  ;; rides the grounded `vs-seq` / `vs-first` / `__vs-consRest` spine. NO
  ;; new bridge.
  ;;
  ;; Mirrors the JS body (`core_host.js:7637-7643`):
  ;;   lazy_seq(() => { s = _toSeq(coll); if (s == null) return null;
  ;;                    f = _first(s); if (!pred(f)) return null;
  ;;                    return new Cons(f, take_while(pred, _rest(s))); })
  ;; Laziness is PRESERVED, which is the whole point: `take-while` calls a
  ;; user pred, so eager realization would change the OBSERVABLE number of
  ;; pred calls (the R6-2a eager-slice widening used by `vs-take`/`vs-drop`
  ;; is only sound because those two call no user fn). One cell realized =
  ;; one pred call, exactly the JS cadence.
  ;;
  ;; TRUTHINESS — a DELIBERATE, documented deviation, stated plainly rather
  ;; than papered over: the JS body tests `!pred(f)` in JS truthiness, so a
  ;; pred returning `0` / `''` / `NaN` STOPS the take there. `__vs-jsTruthy`
  ;; (`core.vs:3665`) is CLOJURE truthiness — only `nil`/`false` are falsy —
  ;; so `0` and `''` CONTINUE the take. That is Clojure's semantics and it is
  ;; the convention already shipped by `vs-filter-lazy` (`:2219`) and
  ;; `vs-filterv` (`:2248`); this port follows the sibling rather than
  ;; reproducing a JS-truthiness artifact. Divergence is confined to preds
  ;; returning falsy-but-not-nil/false.
  ;;
  ;; Rule 11: `g` and `coll` are parameters, the recursion carries its own
  ;; state, and nothing is written to a captured object or module scope — so
  ;; a worker-side reconstruction of this body behaves identically.
  (vs-lazy-seq
    (fn []
      (let [s (vs--node-seq coll)]
        (if (nil? s)
          nil
          (let [x (vs-first s)]
            (if (__vs-jsTruthy (g x))
              (__vs-consCell x (vs-take-while-lazy g (__vs-consRest s)))
              nil)))))))

(defn vs-take-while [pred coll]
  ;; Guard is the MEASURED-GREEN `vs-filter` guard verbatim
  ;; (`vs--finite-rep?` ∪ `__vs-isLazySeq`, `:2240`): the audit landed with
  ;; this lane measures `filter` GREEN on vec/list/set/string/Cons/LazySeq
  ;; and bouncing on js-array/ChunkedCons, and this body is structurally the
  ;; same walk over the same spine. Every other rep (raw js-array, raw
  ;; ChunkedCons, generator, async iterable) keeps the JS `__vs-takeWhile`
  ;; carrier — byte-identical to production, honest RED under the arm-off.
  ;;
  ;; A chunked source walks through the node protocol inside the lazy body
  ;; (wave-6 lane C1, unit 1): `__vs-consRest` is the one-element step on a
  ;; chunked node too, so no per-node normalization and no chunk-shaped
  ;; vocabulary is needed here.
  ;; ── wave-6 lane C1 (unit 2) — the guard is GONE and `__vs-takeWhile` with
  ;; it (0 corpus sites). Measured arms of the JS body (`core_host.vs:3847`):
  ;; an async-iterable arm and a lazy `_toSeq` walk, no transducer arity. The
  ;; async arm is now native (`vs--take-while-async`, the lane block at the
  ;; end of this file) and the sync walk rides `vs--node-seq`, which covers
  ;; every rep `_toSeq` does — including a bare generator.
  (if (vs--async-iterable? coll)
    (vs--take-while-async (vs-_asIFn pred) coll)
    (vs-take-while-lazy (vs-_asIFn pred) coll)))

(defn vs-drop-while-lazy [g coll]
  ;; ── C-20 RESIDUE PORT — `.vs`-native lazy carrier for `drop-while`.
  ;; Mirrors the JS body (`core_host.js:7663-7669`):
  ;;   lazy_seq(() => { let s = _toSeq(coll);
  ;;                    while (s != null && pred(_first(s))) s = _toSeq(_rest(s));
  ;;                    return s; })
  ;; i.e. the whole drop loop runs on FIRST realization and the surviving
  ;; tail is returned as-is — so the carrier is what preserves laziness, and
  ;; the loop inside it is eager BY DESIGN (matching JS). Same whitelisted
  ;; pieces as `vs-take-while-lazy`; no `__vs-consCell` needed here because
  ;; the result IS the surviving spine node, never a fresh cell.
  ;;
  ;; The `recur` is deliberately in the ELSE branch with the VALUE returns in
  ;; the then-arms — the `vs-every?` (`:2738`) loop/recur workaround shape.
  ;; That kernel hazard was recorded for a literal `false`; `s` is a local,
  ;; not a literal, so it is very likely unaffected — the shape is adopted as
  ;; cheap insurance, not because the hazard was re-measured here.
  ;;
  ;; Truthiness: same deliberate Clojure-truthiness deviation documented on
  ;; `vs-take-while-lazy` above. Rule 11: parameters + loop locals only.
  (vs-lazy-seq
    (fn []
      (loop [s (vs--node-seq coll)]
        (if (nil? s)
          nil
          (if (not (__vs-jsTruthy (g (vs-first s))))
            s
            (recur (vs--node-seq (__vs-consRest s)))))))))

(defn vs-drop-while [pred coll]
  ;; Same guard + same ChunkedCons rationale as `vs-take-while` above.
  ;; ── wave-6 lane C1 (unit 2) — same as `vs-take-while`: `__vs-dropWhile`
  ;; reaches 0 corpus sites, the async arm is native
  ;; (`vs--drop-while-async`), the sync walk rides `vs--node-seq`.
  (if (vs--async-iterable? coll)
    (vs--drop-while-async (vs-_asIFn pred) coll)
    (vs-drop-while-lazy (vs-_asIFn pred) coll)))

(defn vs-concat [& colls]
  ;; ── PKG (lazy-family) — EAGER-over-concrete arm (the take/drop pattern).
  ;; `concat` invokes NO user fn, so over fully-concrete/finite inputs eager
  ;; splicing into a `Cons` chain is semantics-preserving (unlike map/filter,
  ;; which fire a user fn — those MUST stay lazy). GUARD: every arg must be a
  ;; concrete/finite rep — nil, a slab vector (tb 18), a slab list (tb 19), or
  ;; an already-realized `Cons` chain. A lazy/infinite tail (or any rep whose
  ;; `vs-seq` would fall to the JS leaf) fails the guard and delegates to the
  ;; gated JS lazy `__vs-concat` — honest RED under the S8 arm-off, byte-
  ;; identical lazy semantics in production (core-delete-status named-risk #2).
  ;;
  ;; Build: PASS A walks each arg's forward `Cons` chain (via the GROUNDED
  ;; `vs-seq` — vec arm / list arm (PKG this lane) / Cons pass-through) and
  ;; prepends every element onto `racc`, yielding the globally-REVERSED chain;
  ;; PASS B reverses `racc` once into the forward result. Two O(n) walks over
  ;; the pure whitelisted carriers (`__vs-consCell`/`consFirst`/`consRest`) —
  ;; value/slab-based, no module state, rule-11 clean. `V.count` over the
  ;; result then walks the `Cons` via vs-count's part-1 seq-arm.
  ;;
  ;; ── R6-2a LANE-2 — the all-args-finite guard is WIDENED from
  ;; {nil, tb18, tb19, Cons} to also accept AM (22) / HAMT (237) / set (238) /
  ;; host string (all grounded by `vs-seq`) AND a RAW HOST JS ARRAY (the shape
  ;; `vswap!` splices: `(concat (list …) args)` where `args` is a rest-array).
  ;; A finite rep rides the grounded `vs-seq` in PASS A; a JS array is walked
  ;; directly by index (`alength`/`aget`) since `vs-seq` on a raw array falls
  ;; to the gated `__vs-seq` leaf. Any LAZY/infinite arg (`vs--finite-rep?`
  ;; false, not nil, not a JS array) fails the guard → gated JS lazy
  ;; `__vs-concat`, preserving laziness (named-risk #2).
  (let [n (alength colls)
        concrete? (loop [j 0 ok true]
                    (if (< j n)
                      (let [c (aget colls j)]
                        (recur (+ j 1)
                               (and ok
                                    (or (nil? c)
                                        (js/Array.isArray c)
                                        (vs--finite-rep? c)))))
                      ok))]
    (if concrete?
      (let [racc (loop [j 0 racc nil]
                   (if (< j n)
                     (let [c (aget colls j)]
                       (recur (+ j 1)
                              (if (js/Array.isArray c)
                                ;; raw JS array: walk by index (vs-seq would
                                ;; hit the gated leaf); prepend front-to-back
                                ;; so the arg lands REVERSED on `acc`, exactly
                                ;; like the vs-seq walk below.
                                (loop [i 0 acc racc]
                                  (if (< i (alength c))
                                    (recur (+ i 1) (__vs-consCell (aget c i) acc))
                                    acc))
                                (loop [s (vs-seq c) acc racc]
                                  (if (nil? s)
                                    acc
                                    (recur (__vs-consRest s)
                                           (__vs-consCell (vs--c1-node-first s) acc)))))))
                     racc))]
        (if (nil? racc)
          ;; wave-6 lane C1 (unit 2d): the concrete walk produced nothing
          ;; (every arg empty/nil) — the host answers with its lazy body,
          ;; which yields the empty seq, so route to the native lazy walk
          ;; rather than the host carrier.
          (vs--concat-dispatch colls)
          (loop [cur racc res nil]
            (if (nil? cur)
              res
              (recur (__vs-consRest cur)
                     (__vs-consCell (vs--c1-node-first cur) res))))))
      ;; wave-6 lane C1 (unit 2d): `__vs-concat` GONE — a non-concrete arg
      ;; set (a lazy carrier, a generator, an async iterable) now takes the
      ;; native `vs--concat-dispatch` instead of the host carrier.
      (vs--concat-dispatch colls))))

;; ── R6-2d (lazy generators) — the JS `lazy_seq(() => new Cons(x, recur))`
;; generator family, ported to `.vs`-native lazy bodies via the SAME
;; whitelisted carrier mechanism as `vs-map-lazy` (`vs-lazy-seq` →
;; `__vs-lazySeq` mints the carrier; `__vs-consCell` is the pure Cons cell).
;; Each body is LAZY: the thunk builds ONE cell + a recursive lazy tail, so an
;; INFINITE generator (iterate / range 0-arity / repeat-no-count /
;; repeatedly-no-count / cycle) realizes exactly as many cells as a consumer
;; (`take`, a bounded walk) forces — the (k+1)'th carrier stays an unrealized
;; thunk (the anti-over-realization bar; a full realize would HANG — rule 5).
;; Rule 11 clean: pure bodies, no call-site/module state; each worker
;; reconstructs from source and the recursion re-mints cells through the
;; whitelisted carrier. Arities match the JS oracle EXACTLY (verified below).

(defn vs-iterate_ [f x]
  ;; (iterate f x) = (x (f x) (f (f x)) …). Mirrors the JS body
  ;; `lazy_seq(() => new Cons(x, iterate_(f, f(x))))` (core.js:6112-6114)
  ;; EXACTLY: NO IFn-coercion of `f` (the JS oracle applies `f(x)` raw); one
  ;; cell per force, lazy tail.
  (vs-lazy-seq
    (fn []
      (__vs-consCell x (vs-iterate_ f (f x))))))

(defn vs-range--bounded [start end step]
  ;; the 1/2/3-arity bounded body: emit `start`, recur `(+ start step)` until
  ;; the numeric bound is crossed (step>0 → start>=end; else start<=end),
  ;; mirroring the JS `range_` lazy_seq (core.js:6125-6128). Lazy: the bound
  ;; test + cell mint run only on force.
  (vs-lazy-seq
    (fn []
      (if (if (> step 0) (>= start end) (<= start end))
        nil
        (__vs-consCell start (vs-range--bounded (+ start step) end step))))))

(defn vs-range_ [& args]
  ;; arity-dispatch matching JS `range_` (core.js:6117-6129):
  ;;   0 → infinite `(iterate inc 0)`; 1 → [0 end 1]; 2 → [start end 1];
  ;;   ≥3 → [start end step]. `& args` is a host JS array (alength/aget).
  (let [n (alength args)]
    (if (= n 0)
      (vs-iterate_ (fn [x] (+ x 1)) 0)
      (let [start (if (= n 1) 0 (aget args 0))
            end   (if (= n 1) (aget args 0) (aget args 1))
            step  (if (>= n 3) (aget args 2) 1)]
        (vs-range--bounded start end step)))))

(defn vs-repeat--inf [x]
  ;; infinite (repeat x): one `x` cell per force, lazy tail.
  (vs-lazy-seq
    (fn []
      (__vs-consCell x (vs-repeat--inf x)))))

(defn vs-repeat--n [n x]
  ;; bounded (repeat n x) = n copies of x. JS does `take(n, repeat_(x))`; the
  ;; ELEMENT result is identical (n x's), built directly here so the body
  ;; stays in `.vs` — `vs-take` over a lazy source falls to the gated JS
  ;; `__vs-take` (honest RED under the arm-off), so composing over it would
  ;; NOT self-host. Lazy: n bounded cells, then nil.
  (vs-lazy-seq
    (fn []
      (if (<= n 0)
        nil
        (__vs-consCell x (vs-repeat--n (- n 1) x))))))

(defn vs-repeat_ [& args]
  ;; 1-arity → infinite; 2-arity (n x) → n copies. Matches JS `repeat_`
  ;; (core.js:6131-6141) at the element level.
  (if (= (alength args) 1)
    (vs-repeat--inf (aget args 0))
    (vs-repeat--n (aget args 0) (aget args 1))))

(defn vs-repeatedly--inf [f]
  ;; infinite (repeatedly f): `(f)` per force, lazy tail.
  (vs-lazy-seq
    (fn []
      (__vs-consCell (f) (vs-repeatedly--inf f)))))

(defn vs-repeatedly--n [n f]
  ;; bounded (repeatedly n f) = n calls of f (element-identical to the JS
  ;; `take(n, repeatedly(f))`; built directly, same rationale as repeat).
  (vs-lazy-seq
    (fn []
      (if (<= n 0)
        nil
        (__vs-consCell (f) (vs-repeatedly--n (- n 1) f))))))

(defn vs-repeatedly [& args]
  ;; 1-arity → infinite; 2-arity (n f) → n calls. Matches JS `repeatedly`
  ;; (core.js:6143-6151).
  (if (= (alength args) 1)
    (vs-repeatedly--inf (aget args 0))
    (vs-repeatedly--n (aget args 0) (aget args 1))))

(defn vs-cycle--walk [coll cur]
  ;; the lazy cycle engine. `cur` is the current position in coll's seq (a
  ;; `Cons` from `vs-seq`), or nil to (re)start from coll's head. When the
  ;; tail runs out (`__vs-consRest` → nil), the NEXT force re-`vs-seq`s
  ;; `coll` — the element-level shape of the JS `_toSeq(concat(s, cycle_(coll)))`
  ;; (core.js:6155-6159), but WITHOUT the gated JS `__vs-concat` (so it
  ;; self-hosts under the arm-off). Empty coll → nil (parity with JS
  ;; `s == null → null`). Requires a FINITE `coll` (the practical use); an
  ;; infinite coll degenerates exactly as the JS body would.
  (vs-lazy-seq
    (fn []
      (let [s (if (nil? cur) (vs-seq coll) cur)]
        (if (nil? s)
          nil
          (__vs-consCell (vs-first s)
                         (vs-cycle--walk coll (__vs-consRest s))))))))

(defn vs-cycle_ [coll]
  (vs-cycle--walk coll nil))

(defn vs--il-cursors [colls n j]
  ;; arg-ordered `Cons` chain of normalized seq cursors. Recursion depth is
  ;; the ARG COUNT (2-3 in practice), not the seq length.
  (if (>= j n)
    nil
    (__vs-consCell (vs-seq (aget colls j)) (vs--il-cursors colls n (+ j 1)))))

(defn vs--il-any-nil? [cs]
  ;; stop-at-shortest test: true once ANY cursor is exhausted. Mirrors the JS
  ;; `seqs.some(s => s == null)` (`core_host.js:7756`). Depth = arg count.
  (if (nil? cs)
    false
    (if (nil? (vs--c1-node-first cs))
      true
      (vs--il-any-nil? (__vs-consRest cs)))))

(defn vs--il-prepend-firsts [cs racc]
  ;; prepend this round's firsts, in ARG ORDER, onto the reversed accumulator
  ;; (so the final single reversal yields arg0, arg1, … per round).
  (loop [c cs
         acc racc]
    (if (nil? c)
      acc
      (recur (__vs-consRest c)
             (__vs-consCell (vs-first (vs--c1-node-first c)) acc)))))

(defn vs--il-advance [cs]
  ;; step every cursor one element. Depth = arg count.
  (if (nil? cs)
    nil
    (__vs-consCell (vs-seq (__vs-consRest (vs--c1-node-first cs)))
                   (vs--il-advance (__vs-consRest cs)))))

(defn vs--il-reverse [c]
  ;; PASS B. `loop`/`recur`, NOT self-recursion: this one walks the whole
  ;; RESULT, so plain recursion would blow the stack on a long interleave.
  (loop [cur c
         acc nil]
    (if (nil? cur)
      acc
      (recur (__vs-consRest cur) (__vs-consCell (vs--c1-node-first cur) acc)))))

(defn vs-interleave [& colls]
  ;; ── C-20 RESIDUE PORT (core-host-seq-library lane) — EAGER-over-concrete
  ;; arm, the `vs-concat` pattern (`:2494`) rather than the lazy-carrier
  ;; pattern the rest of this batch uses. `interleave` invokes NO user fn, so
  ;; over fully-concrete/finite inputs eager round-robin splicing into a
  ;; `Cons` chain is semantics-preserving — exactly the rationale `vs-concat`
  ;; states and the audit measures GREEN for it. Pure whitelisted carriers
  ;; (`__vs-consCell` / `__vs-consFirst` / `__vs-consRest`) over the grounded
  ;; `vs-seq` / `vs-first` spine. NO new bridge.
  ;;
  ;; Mirrors the JS body (`core_host.js:7754-7760`) round for round:
  ;;   seqs = colls.map(_toSeq); if (seqs.some(s => s == null)) return null;
  ;;   firsts = seqs.map(_first); rests = seqs.map(_rest);
  ;;   concat(firsts, interleave(...rests))
  ;; i.e. emit one element per coll per round, stop at the SHORTEST.
  ;;
  ;; PRODUCT SHAPE — stated because it is a real difference: the JS body
  ;; returns a LAZY seq; this arm returns a realized `Cons` chain. That is
  ;; the same trade `vs-concat` already makes, sound for the same reason (no
  ;; user fn fires, and every accepted arg is finite so nothing infinite can
  ;; be forced). Element-for-element the two agree, which is how parity is
  ;; measured.
  ;;
  ;; GUARD: every arg must be nil or `vs--finite-rep?`. A LazySeq /
  ;; ChunkedCons / generator arg would make eager realization unsound (it
  ;; could force an infinite source), so those delegate to the gated JS
  ;; `__vs-interleave` — honest RED under the arm-off, byte-identical lazy
  ;; semantics in production. The 0-arg call also delegates: JS
  ;; `interleave()` self-recurses on an empty `seqs`, and this port
  ;; reproduces that by delegation rather than inventing a different answer.
  ;;
  ;; Rule 11: two passes over pure carriers, all state in `loop` locals and
  ;; parameters. No module scope, no shared accumulator. `vs--il-reverse`
  ;; uses `loop`/`recur` because it walks the whole result; the arg-count
  ;; helpers use plain recursion (depth = number of colls).
  (let [n (alength colls)
        concrete? (loop [j 0
                         ok true]
                    (if (< j n)
                      (let [c (aget colls j)]
                        (recur (+ j 1) (and ok (or (nil? c) (vs--finite-rep? c)))))
                      ok))]
    (if (and concrete? (> n 0))
      ;; ── wave-6 lane C1 (unit 2e) — THE NEVER-NIL EMPTY-SEQ CONTRACT,
      ;; applied here where it was missing. The host body is a `lazy_seq`,
      ;; so its product is ALWAYS a seq object: `(interleave nil [1 2 3])`
      ;; and `(interleave [1 2 3] [])` print `()`, not `nil`. This arm
      ;; returned literal nil for both, which no test caught because the
      ;; parity matrix has no `interleave` op — the unit-2e rows found it.
      ;; Same fix `vs-take` / `vs-drop` already carry for an empty slice.
      (let [res (vs--il-reverse
                  (loop [cs (vs--il-cursors colls n 0)
                         racc nil]
                    (if (vs--il-any-nil? cs)
                      racc
                      (recur (vs--il-advance cs) (vs--il-prepend-firsts cs racc)))))]
        (if (nil? res) (vs-lazy-seq (fn [] nil)) res))
      ;; wave-6 lane C1 (unit 2e): `__vs-interleave` GONE — a non-concrete
      ;; arg set (a generator, a lazy carrier) takes the native lazy arm.
      (vs--il-lazy colls))))

(defn vs-interpose-lazy [sep coll]
  ;; ── C-20 RESIDUE PORT (core-host-seq-library lane) — `.vs`-native lazy
  ;; carrier for `interpose`. Whitelisted `vs-lazy-seq` + `__vs-consCell`
  ;; over the grounded `vs-seq` / `vs-first` / `__vs-consRest` spine. NO new
  ;; bridge, and no user fn at all — `sep` is a VALUE, so this is the one
  ;; lazy port in the batch with no truthiness or arity question to settle.
  ;;
  ;; Mirrors the JS body (`core_host.js:7765-7772`):
  ;;   s = _toSeq(coll); if (s == null) return null;
  ;;   f = _first(s); r = _rest(s);
  ;;   if (_toSeq(r) == null) return new Cons(f, null);
  ;;   return new Cons(f, new Cons(sep, interpose(sep, r)));
  ;;
  ;; ONE-CELL LOOKAHEAD IS LOAD-BEARING and is matched exactly. `interpose`
  ;; must not emit a trailing separator, so it has to know whether a next
  ;; element exists before emitting `sep`. `(vs-seq r)` forces the tail ONE
  ;; step to answer that — precisely what the JS `_toSeq(r) == null` test
  ;; does. So the lookahead is parity, not over-realization: both legs
  ;; realize exactly one cell beyond the emitted element.
  ;;
  ;; Rule 11: `sep` and `coll` are parameters; the recursion carries its own
  ;; position. No shared state.
  (vs-lazy-seq
    (fn []
      (let [s (vs--node-seq coll)]
        (if (nil? s)
          nil
          (let [x (vs-first s)
                r (__vs-consRest s)]
            (if (nil? (vs-seq r))
              (__vs-consCell x nil)
              (__vs-consCell x (__vs-consCell sep (vs-interpose-lazy sep r))))))))))

(defn vs-interpose [sep coll]
  ;; ── wave-6 lane C1 (unit 2) — the guard is GONE and `__vs-interpose` with
  ;; it (0 corpus sites). Measured against the JS body (`core_host.vs:8009`):
  ;; it has NO transducer arity and NO async arm — it is a lazy walk over
  ;; `_toSeq`/`_first`/`_rest` and nothing else. `vs-interpose-lazy` is the
  ;; same walk over `vs-seq`/`vs-first`/`__vs-consRest`, and `vs-seq` covers
  ;; every rep the JS `_toSeq` covers (slab vec/list/map/AM/set, string, Cons,
  ;; LazySeq, a chunked node, a raw JS array, and anything else through its own
  ;; tail arm), so the narrow `vs--finite-rep?` guard was excluding reps the
  ;; native body already walks correctly. Laziness is unchanged: one cell per
  ;; force, the one-cell lookahead that suppresses a trailing separator intact.
  (vs-interpose-lazy sep coll))

(defn vs-map-indexed-lazy [g i coll]
  ;; ── C-20 RESIDUE PORT (core-host-seq-library lane) — `.vs`-native lazy
  ;; carrier for `map-indexed`. Whitelisted `vs-lazy-seq` + `__vs-consCell`
  ;; over the grounded `vs-seq` / `vs-first` / `__vs-consRest` spine. NO new
  ;; bridge.
  ;;
  ;; Mirrors the JS body (`core_host.js:7781-7790`) — with ONE deliberate
  ;; structural change, called out because it is a behaviour difference and
  ;; not a transcription:
  ;;
  ;;   JS:  let idx = 0;                       // ← ONE mutable counter,
  ;;        function step(s) { … const i = idx++; … }   //   CLOSED OVER by
  ;;        return step(coll);                 //   every cell in the chain
  ;;
  ;;   .vs: the index is a PARAMETER threaded through the recursion.
  ;;
  ;; The JS shape is a rule-11 violation by construction: `idx` is
  ;; call-site state on a closure shared by the whole lazy chain. It is also
  ;; observably wrong in JS today — two independent traversals of the same
  ;; unmemoized `step` chain interleave their increments, so the second
  ;; walk's indices continue from wherever the first stopped instead of
  ;; restarting at 0. Threading `i` removes both problems and matches
  ;; Clojure's `map-indexed`. For the single linear realization the seq
  ;; protocol actually performs — the only path the JS memoized `LazySeq`
  ;; exposes — the two agree element-for-element, so this is parity on the
  ;; reachable path and a fix off it.
  ;;
  ;; Rule 11: `g`, `i`, `coll` are parameters; nothing is captured-and-
  ;; mutated, so a worker-side reconstruction of this body is identical.
  ;; This is exactly the hazard CLAUDE.md rule 11 names ("don't store
  ;; call-site state on a closure-shared object").
  (vs-lazy-seq
    (fn []
      (let [s (vs--node-seq coll)]
        (if (nil? s)
          nil
          (__vs-consCell (g i (vs-first s))
                         (vs-map-indexed-lazy g (+ i 1) (__vs-consRest s))))))))

(defn vs-map-indexed [f coll]
  ;; Guard is `vs-filter`'s guard verbatim (`:2240`) — see `vs-take-while`.
  ;; `f` takes (index, element); `vs-_asIFn` coerces a keyword/map callable
  ;; the same way the JS body's callers do.
  ;; ── wave-6 lane C1 (unit 2) — the guard is GONE and `__vs-mapIndexed` with
  ;; it (0 corpus sites). Its serving body is NOT in core_host.vs at all: the
  ;; registry row reads `(.-map_indexed vv)`, i.e. the V surface, and that
  ;; body (`core_surface.vs -mi-step`, C3's file) is a plain lazy Cons walk
  ;; over `_toSeq`/`_first`/`_rest` with no transducer arity and no async arm
  ;; — so the native lazy body covers every arm it has, and the threaded
  ;; index here is strictly better than that body's shared mutable `idx` box
  ;; (rule 11: two traversals of one chain interleave its increments).
  (vs-map-indexed-lazy (vs-_asIFn f) 0 coll))

(defn vs-keep-lazy [g coll]
  ;; ── C-20 RESIDUE PORT (core-host-seq-library lane) — `.vs`-native lazy
  ;; carrier for `keep`. Same whitelisted pieces as the measured-GREEN
  ;; `vs-filter-lazy` (`vs-lazy-seq` mints the carrier, `__vs-consCell` is
  ;; the pure cell) over the grounded `vs-seq` / `vs-first` /
  ;; `__vs-consRest` spine. NO new bridge.
  ;;
  ;; Mirrors the JS body's SCALAR loop (`core_host.js:7814-7816`):
  ;;   const v = f(_first(s));
  ;;   if (v == null) { s = _toSeq(_rest(s)); continue; }
  ;;   return new Cons(v, keep(f, _rest(s)));
  ;; The emitted element is `v` — the FN'S RESULT, not the input — which is
  ;; what separates `keep` from `filter`; `g` is applied exactly once per
  ;; element on both legs.
  ;;
  ;; NIL-PUNNING, NOT TRUTHINESS. `keep` drops on `v == null` only, so `0`
  ;; and `false` are KEPT. This body therefore tests `nil?` and deliberately
  ;; does NOT use `__vs-jsTruthy` (which would wrongly drop `false`) — the
  ;; one place in this port batch where the truthiness helper is the wrong
  ;; tool. `nil?` covers JS `null` and `undefined`, matching `v == null`.
  ;;
  ;; The JS ChunkedCons BATCH arm (`:7800-7812`) is NOT reproduced; a chunked
  ;; node walks element by element through the node protocol (wave-6 lane
  ;; C1, unit 1). Same elements, Cons cells instead of one re-minted
  ;; ChunkedCons.
  ;;
  ;; Rule 11: parameters + recursion state only; no shared accumulator.
  (vs-lazy-seq
    (fn []
      (loop [s (vs--node-seq coll)]
        (if (nil? s)
          nil
          (let [v (g (vs-first s))]
            (if (nil? v)
              (recur (vs-seq (__vs-consRest s)))
              (__vs-consCell v (vs-keep-lazy g (__vs-consRest s))))))))))

(defn vs-keep [f coll]
  ;; Guard is `vs-filter`'s guard verbatim (`:2240`) — see `vs-take-while`
  ;; for why that guard shape is the one with measured evidence behind it.
  ;; ── wave-6 lane C1 (unit 2) — the guard is GONE and `__vs-keep` with it
  ;; (0 corpus sites), same reasoning as `vs-interpose`: the JS body's only
  ;; arms are the transducer arity — which this 2-arity defn cannot be
  ;; called into — and a lazy `_toSeq` walk, which `vs-keep-lazy` is over
  ;; `vs-seq`. Nil-punning (drop on `nil` only, so `0`/`false` are KEPT) and
  ;; the one-`g`-call-per-element cadence are unchanged.
  (vs-keep-lazy (vs-_asIFn f) coll))

(defn vs-distinct-lazy [seen coll]
  ;; ── C-20 RESIDUE PORT (core-host-seq-library lane) — `.vs`-native lazy
  ;; carrier for `distinct`. Whitelisted `vs-lazy-seq` + `__vs-consCell`
  ;; over the grounded `vs-seq` / `vs-first` / `__vs-consRest` spine, with
  ;; the seen-set as a THREADED PARAMETER. NO new bridge.
  ;;
  ;; Mirrors the JS body (`core_host.js:7825-7841`) in shape: skip elements
  ;; already seen, emit the first unseen one with a lazy tail that carries
  ;; the extended set.
  ;;
  ;; TWO deliberate differences from the JS body, both stated:
  ;;
  ;; 1. THREADED SET, NOT A CLOSURE-SHARED `new Set()`. The JS body hangs
  ;;    one mutable `Set` off the enclosing closure and every cell in the
  ;;    chain mutates it — the same rule-11 hazard `vs-map-indexed`'s `idx`
  ;;    had. Here each cell's tail closes over the immutable set built from
  ;;    the prefix, which is the correct lazy semantics (a cell's view of
  ;;    "seen" is what preceded it) and is worker-safe by construction.
  ;;    Structure sharing keeps this O(1) extra per element, not O(n).
  ;;
  ;; 2. VALUE EQUALITY, NOT SLAB-OFFSET IDENTITY. The JS body keys the set
  ;;    on `isRef(f) ? f.off : f` (`:7831`) — so two STRUCTURALLY EQUAL
  ;;    values at different slab offsets are treated as DIFFERENT and both
  ;;    survive. `vs-contains?` over a set (`:306`, type-byte 238 →
  ;;    `__vs-setHasArm`) is content-equal, so this body dedupes them.
  ;;    Clojure's `distinct` is value-based, so the `.vs` leg is CORRECT and
  ;;    the JS leg is the broken one — the same call the tree already makes
  ;;    for `disj` over distinct-Ref members ("for the right reason (JS is
  ;;    broken)", core-host-substrate-manifest §BIN-5). Scalar elements —
  ;;    every rep in this lane's measured corpus — are unaffected: value
  ;;    equality and offset identity coincide. The divergence is reachable
  ;;    ONLY for a collection-of-collections input.
  ;;
  ;; Rule 11: `seen` and `coll` are parameters; no mutation of anything
  ;; captured, nothing at module scope.
  (vs-lazy-seq
    (fn []
      (loop [s (vs--node-seq coll)]
        (if (nil? s)
          nil
          (let [x (vs-first s)]
            (if (vs-contains? seen x)
              (recur (vs-seq (__vs-consRest s)))
              (__vs-consCell x (vs-distinct-lazy (-c2-conj2 seen x)
                                                 (__vs-consRest s))))))))))

(defn vs-distinct [coll]
  ;; Guard is `vs-filter`'s guard verbatim (`:2240`) — see `vs-take-while`.
  ;; The JS TRANSDUCER arity (`coll === undefined`, `core_host.js:7823`) is
  ;; unreachable from the dispatcher, which only routes the 1-coll call.
  ;;
  ;; The seed is an EMPTY `(vs-hash-set)`. If an empty eve set does not
  ;; carry type-byte 238, `vs-contains?` falls to its `__vs-containsFallback`
  ;; leaf on the FIRST element only — that is a coverage miss under the
  ;; arm-off, never a wrong answer, and it self-heals from the second
  ;; element on (the set is non-empty by then).
  ;; ── wave-6 lane C1 (unit 2) — the guard is GONE and `__vs-distinct` with
  ;; it (0 corpus sites): the JS body is the transducer arity (unreachable
  ;; through this 1-coll defn) plus a lazy `_toSeq` scan, which
  ;; `vs-distinct-lazy` is over `vs-seq`. The empty-seed note above IS now
  ;; measured — `(distinct (concat s s))` over 15 source classes agrees with
  ;; the JS leg on both legs of the unit-1 parity gate.
  (vs-distinct-lazy (-c2-hash-set0) coll))   ;; C2 routing: the 0-arg `(vs-hash-set)` site rides -c2-hash-set0 (C2 unit 3 rule)

;; ── wave-6 lane C1 (unit 2) — `partition`, ported off `__vs-partition`
;; (0 corpus sites). The JS body (`core_host.vs:3276`) is: read `n`, then
;; `step` = the 3rd arg present ? arg1 : n and `coll` = arg2 or arg1; lazily,
;; realize `n` elements from `_toSeq coll` into a JS ARRAY, DROP the chunk if
;; it came up short (partition never emits a partial tail), else cons that
;; array onto `(partition n step (drop step s))`. Two things are matched
;; deliberately because they are observable: the emitted ELEMENT is a plain
;; JS array (not a slab vector — `realize-n-js` built one, and `prStr`
;; renders it as such), and the recursion drops `step`, not `n`, so
;; overlapping/striding partitions behave as the oracle does.
(defn vs--part-take [s n]
  ;; realize up to `n` elements of the seq `s` into a fresh JS array. Returns
  ;; the array; a caller compares its length against `n` to spot a short tail.
  (let [out (js/Array.of)]
    (loop [cur s i 0]
      (if (if (< i n) (not (nil? cur)) false)
        (do (.push out (vs-first cur))
            (recur (vs--node-seq (__vs-consRest cur)) (+ i 1)))
        out))))

(defn vs--part-drop [s k]
  ;; advance the seq `s` by `k` elements (nil once exhausted).
  (loop [cur s i 0]
    (if (if (< i k) (not (nil? cur)) false)
      (recur (vs--node-seq (__vs-consRest cur)) (+ i 1))
      cur)))

(defn vs--partition-lazy [n step coll]
  (vs-lazy-seq
    (fn []
      (let [s (vs--node-seq coll)]
        (if (nil? s)
          nil
          (let [chunk (vs--part-take s n)]
            (if (< (alength chunk) n)
              nil
              (__vs-consCell chunk
                             (vs--partition-lazy n step (vs--part-drop s step))))))))))

(defn vs-partition [& args]
  (let [n (aget args 0)
        a1 (aget args 1)
        a2 (aget args 2)
        three? (> (alength args) 2)
        step (if three? a1 n)
        coll (if three? a2 a1)]
    (vs--partition-lazy n step coll)))

;; ─── Phase D — predicate scans + close-out ───────────────────
;;
;; 6 fns: some, every?, not-every?, not-any?, doall, dorun.
;;
;; Phase G upgrade (Plan #22, composed seq/coll family): the four
;; predicate scans below are now REAL `.vs` bodies, not `__vs-`
;; shims. They compose purely over the public seq surface
;; (`seq` / `first` / `next` / `nil?`) and over each other — no
;; kernel/WASM primitive and no slab type-byte switch required, so
;; they qualify for Phase G's "composed/derived ops only" mandate.
;; The loop/recur shape mirrors the established Phase C precedent
;; `vs-select-keys` (the first real composed body in this file).
;;
;; Semantics matched 1:1 against the JS bodies in `core.js`
;; (`some` :3753, `every_QMARK_` :3762, `not_every_QMARK_` :3774,
;; `not_any_QMARK_` :3782):
;;   * `some`       — returns the FIRST truthy `(pred x)` value
;;                    itself (NOT coerced to `true`), or `nil` if
;;                    nothing matched / coll empty.
;;   * `every?`     — `false` on the first `(not (pred x))`, else
;;                    `true`. Empty coll → `true` (vacuous truth).
;;   * `not-every?` — `(not (every? pred coll))`. JS body is
;;                    literally `!every_QMARK_(...)`.
;;   * `not-any?`   — `(not (some pred coll))`. JS body is
;;                    literally `!some(...)`.
;;
;; `not-every?` / `not-any?` call the sibling `vs-` defns directly
;; (not the `__vs-` shim) so the whole scan runs in `.vs` — the JS
;; originals likewise call their own `every_QMARK_` / `some`.
;;
;; `doall` / `dorun` stay `__vs-` shims: they force a lazy seq for
;; its side effects and bottom out in the JS lazy-seq realizer
;; (Phase D Decision 1 — lazy-seq machinery is JS-side); not a
;; composable leaf, so out of Phase G scope.

(defn vs-some [pred coll]
  ;; ── PKG-3 FOLD-EAGER retarget — bare `(seq/first/next …)` → PKG-1
  ;; `vs-`siblings so the scan is carried in core.vs alone.
  (loop [remaining (vs-seq coll)]
    (if (nil? remaining)
      nil
      (let [v (pred (vs-first remaining))]
        (if v
          v
          (recur (vs-next remaining)))))))

(defn vs-every? [pred coll]
  ;; NB: the `recur` is deliberately in the ELSE branch and the
  ;; `false` literal in the THEN branch. The obvious shape —
  ;; `(if (pred …) (recur …) false)` — trips a ValueScript
  ;; loop/recur kernel bug: a loop that terminates by returning a
  ;; literal `false` from the NON-recur arm AFTER ≥1 `recur`
  ;; iteration yields `nil` instead of `false` (reproduced via
  ;;   (loop [x 0] (if (< x 2) (recur (+ x 1)) false))  ;=> nil
  ;; on the installed `vs` CLI). Putting `false` in the then-arm
  ;; and `recur` in the else-arm side-steps it
  ;;   (loop [x 0] (if (>= x 2) false (recur (+ x 1))))  ;=> false
  ;; Kernel fix is out of scope for Plan #22 (Hard Rule 1 — no
  ;; kernel changes); this is the composed-form workaround the
  ;; prelude+inventory already mandate for kernel hazards.
  ;; PKG-3 FOLD-EAGER retarget: bare `(seq/first/next …)` → PKG-1
  ;; `vs-`siblings so the scan is carried in core.vs alone.
  (loop [remaining (vs-seq coll)]
    (if (nil? remaining)
      true
      (if (not (pred (vs-first remaining)))
        false
        (recur (vs-next remaining))))))

(defn vs-not-every? [pred coll]
  (not (vs-every? pred coll)))

(defn vs-not-any? [pred coll]
  (not (vs-some pred coll)))

(defn vs-doall [coll]
  ;; ── wave-6 lane C1 (unit 2) — ported off `__vs-doall` (0 corpus sites).
  ;; The JS body is `[...seqable(coll)]` (`core_host.vs:8008`), i.e. it FORCES
  ;; the source and returns a plain JS ARRAY — not a seq — and that array
  ;; shape is what callers and `prStr` see, so it is what this body returns.
  ;; The walk re-`vs-seq`s each tail (the `vs-into` "into-lazy-empty-tail-fix"
  ;; idiom): `__vs-consRest` can hand back a LazySeq that realizes to EMPTY
  ;; rather than nil, and a bare nil-test would then push one phantom nil.
  ;; An infinite source diverges on both legs (JS spreads forever too).
  ;; The PLAIN-OBJECT rep is the one residual and it is named, not hidden:
  ;; the JS body rides `seqable`, whose plain-object arm yields `[k v]`
  ;; map-entries, while `seq`/`vs-seq` answer EMPTY for a plain object (host
  ;; `-seq-arr` falls through to nil) — MEASURED as `()` against the JS leg's
  ;; `([\"a\" 1] [\"b\" 2])`. Serving it natively means minting an
  ;; Object-entries walk, i.e. one more bare-JS callee on a rep whose whole
  ;; family is already queued for CO-RETIREMENT when the map rep goes
  ;; slab-total (the port3/vocab note at `vs--count-nonslab`), so that rep
  ;; keeps the host row and this name stays at ONE corpus site. Every other
  ;; rep — including a generator, via the iterator walk — is native here.
  (if (if (__vs-eqStrict (__vs-jsTypeof coll) "object")
        (if (nil? coll) false (__vs-eqStrict (.-constructor coll) js/Object))
        false)
    (__vs-doall coll)
    (let [out (js/Array.of)]
      (loop [s (vs--node-seq coll)]
        (if (nil? s)
          out
          (do (.push out (vs-first s))
              (recur (vs--node-seq (__vs-consRest s)))))))))

(defn vs-dorun [coll]
  ;; ── C-20 RESIDUE PORT (core-host-seq-library lane) — the one seq-library
  ;; close-out that needs NO carrier. `dorun`'s product is always `nil` and
  ;; its only job is to FORCE the source, so it composes the already-GREEN
  ;; `vs-seq` / `vs-next` spine directly: no `vs-lazy-seq`, no
  ;; `__vs-consCell`, no gated JS leaf. Mirrors the JS body
  ;; `for (const _x of seqable(coll)) { /* force */ } return null;`
  ;; (`core_host.js:7904-7908`) — walk to exhaustion, return nil.
  ;;
  ;; Forcing is real, not incidental: `vs-next` hands back the raw
  ;; `__vs-consRest` (which may be an UNREALIZED `LazySeq`), and the next
  ;; iteration's `vs-seq` realizes it — one thunk per step, exactly the JS
  ;; iterator's cadence. An infinite source diverges on BOTH legs (JS
  ;; `seqable` loops forever too): parity, not a regression.
  ;;
  ;; Rule 11: `loop`/`recur` over a local only — no call-site state, no
  ;; closure-shared accumulator, no module-level counter. Nothing here a
  ;; worker-side reconstruction could observe differently, so it is safe
  ;; under the auto-par-fuse rewrite when it appears in a reduce pipeline.
  (loop [s (vs-seq coll)]
    (if (nil? s)
      nil
      (recur (vs-next s)))))

;; ════════════════════════════════════════════════════════════════
;; Plan #22 Phase F commit 2 — printer + equality (~8 fns)
;; ════════════════════════════════════════════════════════════════
;;
;; F.ii ports the residual JS-side surface to .vs. Same Phase D
;; pattern: each defn body resolves through a `__vs-<name>` alias
;; that points at the JS export. The JS export carries a
;; `_shouldRouteToVs(...)` guard at its head; when the .vs body
;; calls `(__vs-prStr x)`, the dispatcher has already pinned
;; `_inVsDispatch > 0`, so the JS impl runs (no infinite recursion).
;;
;; The bodies LOOK trivial because the printer + equality fns are
;; slab-aware: they switch on `eve.readU8(s(), x.off, 0)` (the type
;; byte) and call `eve.hmKeys`/`eve.vecCount`/`eve.blockSha`/
;; `eve.seal` — primitives the .vs surface doesn't expose. The
;; right port shape is "thin shim". Phase G can lower the
;; type-dispatch into .vs once `eve.*` primitives are exposed
;; through the runtime; today the contract is per-fn parity.
;;
;; Naming notes:
;;   * `vs-pr-str` auto-generates the camelCase `prStr` synonym
;;     via the harvester munge — so the JS-side
;;     `_shouldRouteToVs('prStr')` guard finds it without an
;;     explicit synonym.
;;   * `vs-identical?` munges to `identical_QMARK_` — also
;;     auto-mapped.
;;   * `vs-type-id`, `vs-equal`, `vs-clj-to-js`, `vs-js-to-clj`
;;     name shapes don't auto-resolve to the JS-export keys
;;     (`_typeId`, `_EQ_`, `clj__GT_js`, `js__GT_clj`). The
;;     `F2_SYNONYMS` table in `_maybeWireVsCoreImpl` registers
;;     them under both shapes after the harvester runs.

;; ── Phase G G5 (PKG-6) — real slab-aware printer + string builder ──
;;
;; The recursive type-byte WALK lives in core.vs; the only JS surface
;; is (a) the whitelisted eve READ ARMS (`__vs-vecCount`/`vecNthArm`,
;; `__vs-hmKeysArm`/`hmGetArm`, the new pure `am*Arm`/`*SeqArm` reads)
;; and (b) the new pure STRING-BUILD primitives (`__vs-strConcat`,
;; `__vs-jsonStr`, `__vs-jsTypeof`, `__vs-charCode0`) — the same
;; "probe + primitive, walk in .vs" shape as `vs-seq` (`typeByte` +
;; `consCell` + walk). No `__vs-prStr` JS-body delegation for the
;; concrete-collection + scalar corpus; reps with no whitelisted
;; iteration arm exposed today (Cons/LazySeq lazy seqs, tagged JS-array
;; reps, deftype/unknown Refs, marker-string symbols) fall to the gated
;; `__vs-prStrFallback` (the JS `prStr` leaf, re-entrant) — honest RED
;; under the S8 arm-off, byte-identical in production. Mirrors the
;; `vs-first`/`vs-seq` "uncovered rep → gated leaf" precedent exactly.

(defn vs--pr-hm
  "Print a HAMT map body. `ks` is the whitelisted `__vs-hmKeysArm`
   result (a JS array of wrapped keys, non-empty). Pairs are
   `(pr-str k) \" \" (pr-str v)` joined by `\", \"`, wrapped in `{}`
   — byte-identical to the JS `prStr` T_MAP arm."
  [x ks]
  (loop [i 1
         acc (let [k (aget ks 0)]
               (__vs-strConcat (__vs-strConcat (vs-pr-str k) " ")
                               (vs-pr-str (__vs-hmGetArm x k nil))))]
    (if (>= i (alength ks))
      (__vs-strConcat "{" (__vs-strConcat acc "}"))
      (recur (+ i 1)
             (let [k (aget ks i)
                   pair (__vs-strConcat (__vs-strConcat (vs-pr-str k) " ")
                                        (vs-pr-str (__vs-hmGetArm x k nil)))]
               (__vs-strConcat (__vs-strConcat acc ", ") pair))))))

(defn vs--pr-am
  "Print an ArrayMap map body — same shape as `vs--pr-hm` but reading
   through the pure `__vs-amKeysArm`/`__vs-amGetArm` insertion-ordered
   arms (JS `prStr` T_ARRAYMAP arm)."
  [x ks]
  (loop [i 1
         acc (let [k (aget ks 0)]
               (__vs-strConcat (__vs-strConcat (vs-pr-str k) " ")
                               (vs-pr-str (__vs-amGetArm x k))))]
    (if (>= i (alength ks))
      (__vs-strConcat "{" (__vs-strConcat acc "}"))
      (recur (+ i 1)
             (let [k (aget ks i)
                   pair (__vs-strConcat (__vs-strConcat (vs-pr-str k) " ")
                                        (vs-pr-str (__vs-amGetArm x k)))]
               (__vs-strConcat (__vs-strConcat acc ", ") pair))))))

(defn vs--pr-elems
  "Print each element of a JS array `arr` with `vs-pr-str`, joined by
   `sep`. Empty → \"\". Used for the set / list element walks."
  [arr sep]
  (if (= (alength arr) 0)
    ""
    (loop [i 1 acc (vs-pr-str (aget arr 0))]
      (if (>= i (alength arr))
        acc
        (recur (+ i 1)
               (__vs-strConcat (__vs-strConcat acc sep) (vs-pr-str (aget arr i))))))))

;; ── JSON string-escape (P21) — the .vs replacement for `__vs-jsonStr` ──
;; Byte-identical to `JSON.stringify(s)` for a string `s`: wraps in double
;; quotes; escapes `"` and `\`; emits the named short escapes \b \f \n \r
;; \t for 0x08/0x0C/0x0A/0x0D/0x09; emits a 4-hex-digit \u00xx escape for
;; the remaining control chars < 0x20; every other UTF-16 code unit
;; (including non-ASCII and surrogate halves) is copied verbatim —
;; JSON.stringify does NOT escape non-ASCII, so neither does this.
;; Uses only JS interop char reads (as `.slice` is used elsewhere here)
;; plus `__vs-strConcat`; adds no host bridge. The lowercase hex digits
;; for the \u00xx escape are read straight out of a literal ("0..f"
;; indexed by the nibble) so no `fromCharCode`/helper fn is needed.

(defn vs-json-escape-str
  "JSON-escape-and-quote a single string `x`, byte-identical to
   `JSON.stringify(x)`."
  [x]
  (loop [i 0
         acc "\""]
    (if (>= i (.-length x))
      (__vs-strConcat acc "\"")
      (let [c (.charCodeAt x i)
            piece (if (= c 34) "\\\""
                    (if (= c 92) "\\\\"
                      (if (= c 8) "\\b"
                        (if (= c 12) "\\f"
                          (if (= c 10) "\\n"
                            (if (= c 13) "\\r"
                              (if (= c 9) "\\t"
                                (if (< c 32)
                                  (let [hi (if (< c 16) 0 1)
                                        lo (- c (* hi 16))]
                                    (__vs-strConcat
                                     (__vs-strConcat "\\u00" (.charAt "0123456789abcdef" hi))
                                     (.charAt "0123456789abcdef" lo)))
                                  (.charAt x i)))))))))]
        (recur (+ i 1) (__vs-strConcat acc piece))))))

(defn vs--pr-scalar
  "Print a non-Ref scalar, byte-identical to the JS `prStr` scalar
   arms: nil→\"nil\"; number/boolean→`String(x)`; keyword-strings
   (`:foo`, first char code 58) print as themselves; other strings
   JSON-escape. Marker-string symbols (first char code 1), keyword
   objects, and tagged JS-array reps have no ungated primitive walk
   here and fall to the gated JS `prStr` leaf."
  [x]
  (if (nil? x)
    "nil"
    (let [t (__vs-jsTypeof x)]
      (if (__vs-eqStrict t "number")
        (__vs-strConcat "" x)
        (if (__vs-eqStrict t "boolean")
          (__vs-strConcat "" x)
          (if (__vs-eqStrict t "string")
            (let [c0 (__vs-charCode0 x)]
              (if (= c0 58)
                x
                (if (= c0 1)
                  (vs--c1-pr-str-symbol x)
                  (vs-json-escape-str x))))
            ;; L-LAZYSEQ (2026-09-26): a delayed carrier / cell prints as the seq it is
            (if (or (vs--lzsq? x) (vs--lcell? x))
              (vs--pr-lazy x)
              (vs--c1-pr-str-rest x))))))))

;; ── L-LAZYSEQ (2026-09-26): printing a delayed seq ─────────────────────────────────
;; `(a b c)`: each cell's first as vs-pr-str renders it, forcing the carriers on the way (as Clojure's
;; printer realizes a lazy seq); a non-lazy value a thunk answered contributes its own items.
(defn vs--pr-lazy [x]
  (loop [s (vs--carrier-head x) acc "" sep ""]
    (if (nil? s)
      (__vs-strConcat "(" (__vs-strConcat acc ")"))
      (if (vs--lcell? s)
        (recur (vs--carrier-head (__vs-frameSlotOff s 1))
               (__vs-strConcat (__vs-strConcat acc sep) (vs-pr-str (__vs-frameSlotOff s 0)))
               " ")
        (__vs-strConcat "(" (__vs-strConcat (__vs-strConcat acc (vs--pr-seq-items s sep)) ")"))))))

;; the items of a non-lazy value as its seq prints them, unbracketed, the first one after `sep` (so an
;; empty value adds nothing): a vector / list / set / builder its elements, a map its [k v] entries; any
;; other value prints whole
(defn vs--pr-arr-items [arr sep]
  (loop [i 0 acc ""]
    (if (>= i (alength arr))
      acc
      (recur (+ i 1) (__vs-strConcat (__vs-strConcat acc (if (= i 0) sep " ")) (vs-pr-str (aget arr i)))))))
(defn vs--pr-seq-items [t sep]
  (let [tb (__vs-typeByte t)]
    (if (= tb 18)
      (let [c (__vs-vecCount t)]
        (loop [i 0 acc ""]
          (if (>= i c)
            acc
            (recur (+ i 1)
                   (__vs-strConcat (__vs-strConcat acc (if (= i 0) sep " "))
                                   (vs-pr-str (__vs-vecNthArm t i)))))))
      (if (= tb 19)
        (vs--pr-arr-items (__vs-listSeqArm t) sep)
        (if (= tb 238)
          (vs--pr-arr-items (__vs-setSeqArm t) sep)
          (if (= tb 237)
            (let [ks (__vs-hmKeysArm t)]
              (if (nil? ks)
                ""
                (loop [i 0 acc ""]
                  (if (>= i (alength ks))
                    acc
                    (recur (+ i 1)
                           (let [k (aget ks i)]
                             (__vs-strConcat (__vs-strConcat acc (if (= i 0) sep " "))
                                             (__vs-strConcat
                                              (__vs-strConcat (__vs-strConcat "[" (vs-pr-str k)) " ")
                                              (__vs-strConcat (vs-pr-str (__vs-hmGetArm t k nil)) "]")))))))))
            (if (__vs-isJsArray t)
              (vs--pr-arr-items t sep)
              (__vs-strConcat sep (vs-pr-str t)))))))))

(defn vs-pr-str
  "Clojure-style print-with-string. Slab-aware: type-byte switch
   for HAMT / ArrayMap / Vec / Set / List with recursive sub-print.
   Concrete collections + scalars are carried in core.vs over the
   whitelisted eve read arms + the pure string-build primitives; lazy
   seqs / tagged JS reps / deftype Refs fall to the gated JS leaf
   (`__vs-prStrFallback`)."
  [x]
  (let [tb (__vs-typeByte x)]
    (if (= tb 18)                              ; T_VEC
      (let [c (__vs-vecCount x)]
        (if (= c 0)
          "[]"
          (loop [i 1 acc (vs-pr-str (__vs-vecNthArm x 0))]
            (if (>= i c)
              (__vs-strConcat "[" (__vs-strConcat acc "]"))
              (recur (+ i 1)
                     (__vs-strConcat (__vs-strConcat acc " ")
                                     (vs-pr-str (__vs-vecNthArm x i))))))))
      (if (= tb 237)                           ; T_MAP (HAMT)
        (let [ks (__vs-hmKeysArm x)]
          (if (nil? ks) "{}" (vs--pr-hm x ks)))
        (if (= tb 22)                          ; T_ARRAYMAP
          (let [ks (__vs-amKeysArm x)]
            (if (= (alength ks) 0) "{}" (vs--pr-am x ks)))
          (if (= tb 238)                       ; T_SET
            (__vs-strConcat "#{" (__vs-strConcat (vs--pr-elems (__vs-setSeqArm x) " ") "}"))
            (if (= tb 19)                      ; T_LIST
              (__vs-strConcat "(" (__vs-strConcat (vs--pr-elems (__vs-listSeqArm x) " ") ")"))
              (if (< tb 0)
                (vs--pr-scalar x)              ; non-Ref scalar
                (vs--c1-pr-str-rest x)))))))))  ; deftype / unknown Ref type

(defn vs-str
  "Concat-via-prStr. Refs print through `vs-pr-str`; nil/undefined
   collapse to empty string; everything else stringifies.
   ── Phase G G5 (PKG-6): `& args` is a plain JS array (the comp/partial
   rest-arg precedent), walked by host index with the ungated
   `alength`/`aget` primitives — no `apply`, no `__vs-str` JS body.
   Refs delegate to the `vs-pr-str` sibling; nil → \"\"; everything
   else stringifies through the pure `__vs-strConcat` (`String(x)`),
   accumulated left-to-right = JS `args.map(...).join('')`."
  [& args]
  (loop [i 0 acc ""]
    (if (>= i (alength args))
      acc
      (let [a (aget args i)
            piece (if (nil? a)
                    ""
                    (if (__vs-isRef a)
                      (vs-pr-str a)
                      (__vs-strConcat "" a)))]
        (recur (+ i 1) (__vs-strConcat acc piece))))))

(defn vs-println
  "Print + newline. Output sink stays JS (`console.log`) — the
   `^:platform-only` marker covers that aspect explicitly."
  ;; P20 Class-C close: renamed __vs-println → __vs-printlnCap (the bare name
  ;; __vs-println collided with the divergent $.println stub, runtime_host.js:4867
  ;; — the seq/empty class). Mirror: runtime.printlnCap. Twin: jit.vs _p13-bare-name.
  ;; The old __vs_println registration + this rename bank at the integrator regen.
  ;; 2026-09-25 (THE LINK, gen-1): the primitive takes the rest seq ITSELF, not `apply` over it — a
  ;; `__vs-*` primitive in VALUE position is a var-miss closure hostless (f1 $var_or_fnval -> $clo_mk0,
  ;; no z3x row: MEASURED `invoke/d2 unreachable` under gen-1's vs-println), while a call by name resolves
  ;; through the link's step (0) to f1 `prog:__vs-printlnCap/1` (= vsprintln's $vsprintx on the seq).
  [& args] (__vs-printlnCap args))

(defn vs-clj-to-js
  "Strip Eve refs into JS plain values. HAMT/ArrayMap → object
   (keyword keys lose the `:` prefix), Vec/List → array, Set → Set,
   Cons/LazySeq → array (eager realize). Recurses on values.
   `__fn:cid` markers resolve through `_fnCacheResolve` so live
   functions survive cross-worker round-trips."
  [x] (__vs-cljToJs x))

(defn vs-js-to-clj
  "Convert JS plain values into Eve maps / vectors. Plain object →
   HAMT (JS keys gain `:` prefix to become keywords), array → Vec,
   scalars pass through. Used by JIT/serial round-trips."
  [x] (__vs-jsToClj x))

(defn vs-type-id
  "Read the slab type-id byte. Returns -1 for non-Refs.
   ── C-23 port: was `(__vs-typeId ref)`, a pure SELF-bounce into
   `runtime.typeId = _typeId` (core_host:3083) — the JS body this fn
   replaces, so it carried zero self-hosting. Now the isRef guard and
   the `-1` live here and only the raw type-byte read delegates, to the
   SAME sanctioned primitive `vs-pr-str`/`vs-equal` already dispatch on.
   Parity MEASURED 16/16 reachable reps (vec/AM/HAMT/set/list Refs +
   Cons/string/number/keyword/nil/undefined/js-array/js-object/fn/bool):
   `_typeId` and `__vs-typeByte` agree on every one. The two places
   `__vs-typeByte` is WIDER than `_typeId` are both unreachable here:
   its `off === 0` guard (measured — a live Ref's `.off` is an object,
   never falsy) and its try/catch → `-1` (no throwing rep in the
   corpus). Its knc seam (`_kncEveKind` → T_MAP/T_VEC) is a genuine
   widening under VS_WASM_RUNTIME and is the reason this fn reads the
   byte through `typeByte` rather than re-deriving it: a kernel-homed
   coll must answer 237/18 here exactly as it does for `vs-count`
   (docs/vs-in-vs/target-b/typebyte-seam.md)."
  [ref] (if (__vs-isRef ref) (__vs-typeByte ref) -1))

;; ── R6-3 (PKG-6) — STRUCTURAL equality (NO seal) ──────────────────
;;
;; CRITICAL (R6-1 lesson, re-verified at this tip): the earlier
;; seal-based `vs-equal` was WRONG. `eve.seal`/`eve.blockSha` are the
;; `sio.js` "Phase-0" stubs that `return null` (src/vs/eve/sio.js:133,
;; 135; wired at core.js:161 `seal: sio.seal, blockSha: sio.blockSha`,
;; never rebound). So the JS `_EQ_` seal path (core.js:6962-6964)
;; yields `null && null` → returns FALSE for EVERY distinct-Ref pair,
;; even two identical vectors. Verified: `V._EQ_(V.vector(1,2,3),
;; V.vector(1,2,3)) === false`. Seal-based equality is not merely
;; "non-canonical for ArrayMaps" (SP-4) — it is uniformly broken in the
;; eve-slab runtime. A grounded `.vs` equal MUST therefore be a
;; STRUCTURAL walk: dispatch on the type-byte, compare counts + elements
;; recursively (maps/sets order-independent via key/member lookup;
;; vecs/lists order-dependent positional). This makes `.vs` equal MORE
;; correct than the JS `_EQ_` oracle — the divergence is the bug being
;; fixed, not a regression. Concrete slab reps (vec/list/set/HAMT/AM,
;; nested, scalar, nil) are carried here; deftype / typed-array /
;; unknown Refs (no whitelisted structural arm) fall to the gated JS
;; leaf `__vs-equalFallback` (honest RED under S8 arm-off). Cons/LazySeq
;; and every non-Ref pair use host `===` — byte-identical to the JS
;; `_EQ_` `return a === b` tail.

(defn vs--map-tb? "true iff `tb` is a map type-byte (0x16 AM / 0xED HAMT)."
  [tb] (if (= tb 22) true (= tb 237)))
(defn vs--seq-tb? "true iff `tb` is a sequential type-byte (0x12 vec / 0x13 list)."
  [tb] (if (= tb 18) true (= tb 19)))
(defn vs--known-coll-tb?
  "true iff `tb` is a known concrete collection (vec/list/AM/HAMT/set).
   Two known-but-different-category colls are never `=`; an UNKNOWN Ref
   (deftype / typed-array / atom) defers to the gated leaf instead."
  [tb]
  (if (= tb 18) true
    (if (= tb 19) true
      (if (= tb 22) true
        (if (= tb 237) true (= tb 238))))))

(defn vs--map-count "Entry count for AM (0x16) or HAMT (0xED)." [x tb]
  (if (= tb 22) (__vs-amCount x) (__vs-hmCount x)))
(defn vs--map-keys "Wrapped key array for AM (0x16) or HAMT (0xED)." [x tb]
  (if (= tb 22) (__vs-amKeysArm x) (__vs-hmKeysArm x)))
(defn vs--map-get "Value for key `k` in AM (0x16) or HAMT (0xED)." [x tb k]
  (if (= tb 22) (__vs-amGetArm x k) (__vs-hmGetArm x k nil)))
(defn vs--map-has "Membership of key `k` in AM (0x16) or HAMT (0xED)." [x tb k]
  (if (= tb 22) (__vs-amContains x k) (__vs-hmHasArm x k)))

(defn vs--eq-map
  "Order-independent map equality (any AM/HAMT mix). Equal counts, then
   every key of `a` present in `b` with a recursively-`vs-equal` value.
   Fixes the seal-non-canonicity bug: AM-vs-AM and AM-vs-HAMT of the
   same entries now compare true."
  [a b tba tbb]
  (let [ca (vs--map-count a tba)]
    (if (not= ca (vs--map-count b tbb))
      false
      (if (= ca 0)
        true
        (let [ks (vs--map-keys a tba)]
          ;; Every loop exit routes through the natural-completion `ok`
          ;; var (proven-safe, cf. `vs-merge`'s fold): an early mismatch
          ;; `(recur (alength ks) false)` jumps `i` past the end so the
          ;; `(>= i (alength ks))` arm returns `ok`. A bare `false`
          ;; loop-exit is NOT used — it mis-emits as `nil` when the loop
          ;; condition is a recursive `vs-equal` call (probed R6-3).
          (loop [i 0 ok true]
            (if (>= i (alength ks))
              ok
              (let [k (aget ks i)]
                (if (vs--map-has b tbb k)
                  (if (vs-equal (vs--map-get a tba k) (vs--map-get b tbb k))
                    (recur (+ i 1) ok)
                    (recur (alength ks) false))
                  (recur (alength ks) false))))))))))

(defn vs--eq-set
  "Order-independent set equality. Equal counts, then every member of
   `a` present in `b` (`__vs-setHasArm`, which content-compares scalars
   /keywords). Empty sets compare true via the count match."
  [a b]
  (let [ea (__vs-setSeqArm a)
        eb (__vs-setSeqArm b)]
    (if (not= (alength ea) (alength eb))
      false
      (loop [i 0 ok true]
        (if (>= i (alength ea))
          ok
          (if (__vs-setHasArm b (aget ea i))
            (recur (+ i 1) ok)
            (recur (alength ea) false)))))))

(defn vs--consish? "true iff `x` is a non-Ref Cons or LazySeq seq node."
  [x] (if (vs--c1-node? x) true (vs--c1-lazy? x)))

(defn vs--seq-count "Element count for vec (0x12) or list (0x13)." [x tb]
  (if (= tb 18) (__vs-vecCount x) (__vs-listCount x)))
(defn vs--seq-nth "Element `i` for vec (0x12, via nth) or list (0x13, via arr)." [x tb arr i]
  (if (= tb 18) (__vs-vecNthArm x i) (aget arr i)))

(defn vs--eq-seq
  "Positional (order-dependent) equality over two sequential Refs.
   Handles vec/list in any combination — Clojure `=` treats a vector
   and a list of the same elements as equal. Equal counts, then
   element-wise recursive `vs-equal`. Lists materialize their element
   array once via `__vs-listSeqArm`; vecs index via `__vs-vecNthArm`."
  [a b tba tbb]
  (let [ca (vs--seq-count a tba)]
    (if (not= ca (vs--seq-count b tbb))
      false
      (let [la (if (= tba 18) nil (__vs-listSeqArm a))
            lb (if (= tbb 18) nil (__vs-listSeqArm b))]
        (loop [i 0 ok true]
          (if (>= i ca)
            ok
            (if (vs-equal (vs--seq-nth a tba la i) (vs--seq-nth b tbb lb i))
              (recur (+ i 1) ok)
              (recur ca false))))))))

(defn vs-equal
  "Structural equality (Clojure `=` semantics), grounded in core.vs.
   ── R6-3 (PKG-6): a type-byte-dispatched STRUCTURAL WALK — NEVER a
   seal digest (the seal path is uniformly broken in the eve-slab
   runtime; see the block comment above). Host `===` short-circuit
   first (covers identity, nil/nil, and every scalar — byte-identical
   to the JS `_EQ_` tail). Two distinct Refs dispatch on type-byte:
   maps (0x16/0xED, any mix) compare order-independent; sets (0xEE)
   order-independent; vecs/lists (0x12/0x13, any mix) positional;
   everything recurses through `vs-equal`. Uncovered Refs (deftype /
   typed-array / unknown) fall to the gated JS leaf `__vs-equalFallback`.
   Non-Ref pairs (incl. Cons/LazySeq) → host `===` (matches JS `_EQ_`)."
  [a b]
  (if (__vs-eqStrict a b)
    true
    (if (if (__vs-isRef a) (__vs-isRef b) false)
      (let [tba (__vs-typeByte a)
            tbb (__vs-typeByte b)]
        (if (if (vs--map-tb? tba) (vs--map-tb? tbb) false)
          (vs--eq-map a b tba tbb)
          (if (if (= tba 238) (= tbb 238) false)
            (vs--eq-set a b)
            (if (if (vs--seq-tb? tba) (vs--seq-tb? tbb) false)
              (vs--eq-seq a b tba tbb)
              ;; both Refs, neither map/set/seq-matched. If BOTH are known
              ;; concrete collections they are different categories → never
              ;; `=` (false). Otherwise ≥1 is an unknown Ref (deftype /
              ;; typed-array / atom) with no structural arm → gated leaf.
              (if (if (vs--known-coll-tb? tba) (vs--known-coll-tb? tbb) false)
                false
                (vs--c1-equal-rest a b))))))
      (if (if (vs--consish? a) true (vs--consish? b))
        (vs--c1-equal-rest a b)
        false))))

(defn vs-identical?
  "JS `===` semantics, but Refs compare on `.off` (slab offset).
   ── C-23 port: was `(__vs-identical a b)`, a pure SELF-bounce into
   `runtime.identical = identical_QMARK_` (core_host:3085) — the JS body
   this fn replaces, so it carried zero self-hosting. Now both arms live
   here, matching `core_host:8605-8606` arm-for-arm: two Refs compare
   `.off`, everything else is host `===`. `.off` is read with the inline
   `.-` interop the `vs-json-escape-str` sibling already uses for
   `.-length`/`.charAt` — a native property read, so it adds no runtime
   binding and there is nothing new to gate. The `and` is the nested-`if`
   idiom `vs-equal` uses at :3142.
   ── PARITY, MEASURED three ways over 33 reps (Ref self / distinct-equal /
   distinct-diff for vec·AM·HAMT·set·list·subvec, Ref×scalar, Ref×nil,
   number, string, keyword, nil, undefined, fn, js-obj, js-array, bool,
   NaN, ±0, Cons): this body agrees with the JS-body SPEC on **33/33**.
   The path this REPLACES does not: the self-bounce through the wasm
   trampoline diverges from the JS body on **2/33** — `(nil, undefined)`
   answers true (spec: false) and two DISTINCT EMPTY js objects answer
   true (spec: false), because both pairs collapse to one slab-encoded
   value on the wire. That gap is PRE-EXISTING and lives in the ABI
   marshalling, not in any body; this port neither introduces it nor
   fixes it, and `(nil, undefined)` stays a live divergence to close
   where the encoder lives, not here."
  [a b]
  (if (if (__vs-isRef a) (__vs-isRef b) false)
    (__vs-eqStrict (.-off a) (.-off b))
    (__vs-eqStrict a b)))

;; ════════════════════════════════════════════════════════════════
;; Plan #22 Phase F commit 3 — typed arrays + slab containers (~22 fns)
;; ════════════════════════════════════════════════════════════════
;;
;; All 22 fns shim through `__vs-<camelName>` aliases. Each name is
;; auto-mungeable from `vs-eve-int-array` / `vs-slab-uint8-array` /
;; etc. via the harvester's kebab → camel rule, so no F2_SYNONYMS
;; entries needed. Bodies are slab-allocator-bound — Phase G can
;; lower them if/when the runtime exposes the underlying eve.*
;; primitives.

;; ── struct-array field accessors ─────────────────────────────────

(defn vs-slab-array-get
  "Read a field from element i of a struct array. Cached i32 view +
   field-offset table on `_slabMeta`; fast path is single Int32Array
   index."
  [arr i field-name] (__vs-slabArrayGet arr i field-name))

(defn vs-slab-array-set
  "Write a field on element i of a struct array. Same cached metadata
   path as `slab-array-get`."
  [arr i field-name val] (__vs-slabArraySet arr i field-name val))

;; ── eve typed-array factories + access ───────────────────────────

(defn vs-eve-int-array
  "Allocate a slab-resident Int32 array of `count` elements. Returns
   a Ref."
  [count] (__vs-eveIntArray count))

(defn vs-eve-float-array
  "Allocate a slab-resident Float32 array."
  [count] (__vs-eveFloatArray count))

(defn vs-eve-double-array
  "Allocate a slab-resident Float64 array."
  [count] (__vs-eveDoubleArray count))

(defn vs-eve-byte-array
  "Allocate a slab-resident Uint8 array."
  [count] (__vs-eveByteArray count))

(defn vs-eve-array-get
  "Read element idx from an eve typed array."
  [arr idx] (__vs-eveArrayGet arr idx))

(defn vs-eve-array-set
  "Write `val` to element idx of an eve typed array. Returns val."
  [arr idx val] (__vs-eveArraySet arr idx val))

;; ── slab-backed JS-TypedArray factories ──────────────────────────

(defn vs-slab-int8-array
  "Slab-backed Int8Array Proxy — shape matches JS TypedArray API."
  [init] (__vs-slabInt8Array init))

(defn vs-slab-uint8-array
  "Slab-backed Uint8Array Proxy."
  [init] (__vs-slabUint8Array init))

(defn vs-slab-uint8-clamped-array
  "Slab-backed Uint8ClampedArray Proxy."
  [init] (__vs-slabUint8ClampedArray init))

(defn vs-slab-int16-array
  "Slab-backed Int16Array Proxy."
  [init] (__vs-slabInt16Array init))

(defn vs-slab-uint16-array
  "Slab-backed Uint16Array Proxy."
  [init] (__vs-slabUint16Array init))

(defn vs-slab-int32-array
  "Slab-backed Int32Array Proxy."
  [init] (__vs-slabInt32Array init))

(defn vs-slab-uint32-array
  "Slab-backed Uint32Array Proxy."
  [init] (__vs-slabUint32Array init))

(defn vs-slab-float32-array
  "Slab-backed Float32Array Proxy."
  [init] (__vs-slabFloat32Array init))

(defn vs-slab-float64-array
  "Slab-backed Float64Array Proxy."
  [init] (__vs-slabFloat64Array init))

;; ── slab-backed JS-collection constructors ───────────────────────

(defn vs-slab-array
  "Slab-backed JS Array constructor with mutable Proxy semantics."
  [& args] (apply __vs-slabArray args))

(defn vs-slab-map
  "Slab-backed JS Map constructor (HAMT-backed; mutating set/has/delete)."
  [entries] (__vs-slabMap entries))

(defn vs-slab-set
  "Slab-backed JS Set constructor (HAMT-backed; mutating add/has/delete)."
  [values] (__vs-slabSet values))

(defn vs-slab-object
  "Slab-backed JS object constructor — keyword keys lose `:`, values
   stored slab-resident."
  [init] (__vs-slabObject init))

(defn vs-wrap-slab-object
  "Wrap an existing slab address as a JS object Proxy."
  [addr] (__vs-wrapSlabObject addr))

;; ════════════════════════════════════════════════════════════════
;; Plan #22 Phase F commit 4 — slab structs + type system + protocols (~25 fns)
;; ════════════════════════════════════════════════════════════════
;;
;; Decision 2 (heaviest port): defType is a 240-LOC factory in JS.
;; The .vs port is a thin FFI shim — Phase G can decide whether to
;; split per Decision 2 path B (small helpers + composer) or keep
;; the factory whole. Today the .vs side is the one-line shim form,
;; consistent with Phase E's atom-CAS surface (which is also the
;; "single body, JS source of truth, .vs declares the contract"
;; pattern).
;;
;; Naming: most names auto-mungeable (kebab → camel). The exceptions
;; (`extend_type` snake export, `instance?` / `satisfies?` trailing
;; `?`) are handled by the harvester's existing `?` munge + the
;; `F2_SYNONYMS` table for `extend_type`.

;; ── Slab-struct shape registry ────────────────────────────────────

(defn vs-register-shape
  "Register or reuse a slab-struct shape (keys + field types)."
  [keys field-types] (__vs-registerShape keys field-types))

(defn vs-lookup-shape
  "Look up a registered shape by id."
  [shape-id] (__vs-lookupShape shape-id))

(defn vs-lookup-shape-by-signature
  "Look up a shape by its (keys, field-types) signature."
  [keys field-types] (__vs-lookupShapeBySignature keys field-types))

;; ── Slab-struct alloc + access ────────────────────────────────────

(defn vs-slab-struct-alloc
  "Allocate a slab-struct of the given shape, populated from values."
  [shape-id values] (__vs-slabStructAlloc shape-id values))

(defn vs-slab-struct-literal
  "JIT-emitted helper for `{:x a :y b}` literals — registers a shape
   (or reuses), allocates the struct."
  [keys values] (__vs-slabStructLiteral keys values))

(defn vs-slab-struct-get
  "Read a field by name from a slab-struct."
  [ref field-name] (__vs-slabStructGet ref field-name))

(defn vs-slab-struct-set
  "Write a field on a slab-struct (returns a Ref)."
  [ref field-name val] (__vs-slabStructSet ref field-name val))

(defn vs-slab-struct-shape-id
  "Read the shape-id from a slab-struct."
  [ref] (__vs-slabStructShapeId ref))

(defn vs-slab-struct-keys
  "List the field-name keys of a slab-struct."
  [ref] (__vs-slabStructKeys ref))

(defn vs-is-slab-struct
  "True iff the value is a slab-struct Ref."
  [v] (__vs-isSlabStruct v))

;; ── Shape registry IO ─────────────────────────────────────────────

(defn vs-shape-registry-to-map
  "Snapshot the current shape registry as a plain JS map."
  [] (__vs-shapeRegistryToMap))

(defn vs-shape-registry-from-data
  "Rebuild the shape registry from a snapshot. Preserves shape ids."
  [data] (__vs-shapeRegistryFromData data))

;; ── Type system core ──────────────────────────────────────────────

(defn vs-def-type
  "Define a fixed-layout slab type with optional protocol impls.
   Returns `{Constructor, create, get, set, is, typeId, ...}`. The
   240-LOC factory body stays JS (Decision 2: thin .vs shim now,
   split via prelude helpers in Phase G if Phase G's coordinator
   decides path B is worth the readability win).
   .vs name `def-type` carries the kebab form so the harvester's
   camel-munge produces the JS-export key `defType`."
  ([name field-defs] (__vs-defType name field-defs))
  ([name field-defs protocols] (__vs-defType name field-defs protocols)))

(defn vs-lookup-type
  "Look up a deftype definition by type-id byte."
  [type-id] (__vs-lookupType type-id))

(defn vs-lookup-type-by-name
  "Look up a deftype definition by name."
  [name] (__vs-lookupTypeByName name))

(defn vs-def-type-array
  "Allocate a contiguous array of `count` instances of a fixed-layout
   deftype. Zero per-element allocation; the array is one slab block."
  [type-def count] (__vs-defTypeArray type-def count))

(defn vs-def-type-array-count
  "Element count of a deftype array."
  [arr] (__vs-defTypeArrayCount arr))

(defn vs-def-type-nth
  "Access element i of a deftype array as a Ref view (no allocation)."
  [arr i] (__vs-defTypeNth arr i))

(defn vs-deftype-get-field
  "Read a field from a deftype instance's backing map. Works on
   worker threads even when the type isn't in the local registry.
   JS export is `deftypeGetField` (lowercase t in `deftype`) — the
   .vs `deftype-get-field` form camel-munges to that exact shape."
  [off field-name] (__vs-deftypeGetField off field-name))

(defn vs-type-of
  "Get the type-id of a slab-backed value (or null)."
  [x] (__vs-typeOf x))

(defn vs-instance?
  "True iff `x` is an instance of `type-def`."
  [type-def x] (__vs-instance type-def x))

;; ── Protocols ─────────────────────────────────────────────────────

(defn vs-defprotocol
  "Define a protocol; returns an object with dispatch fns for each
   method. Idempotent — re-defining the same protocol returns the
   existing one."
  [name methods] (__vs-defprotocol name methods))

(defn vs-extend-type
  "Register protocol implementations for a type. Type can be a name
   (resolved via `_typeByName`), a type-id byte, a typeDef object,
   or a special key (`'nil'`, `'number'`, `'string'`, `'function'`,
   `'Cons'`, `'LazySeq'`, `'default'`)."
  [type protocol impls] (__vs-extendType type protocol impls))

(defn vs-satisfies?
  "True iff the protocol has an implementation for `x`'s type
   (or a `'default'` impl)."
  [protocol x] (__vs-satisfies protocol x))

;; ════════════════════════════════════════════════════════════════
;; Plan #22 Phase F commit 5 — higher-order + aliases + close-out
;; ════════════════════════════════════════════════════════════════
;;
;; F.ii final batch — 7 higher-order combinators + 14 alias
;; re-exports + the Phase F close-out marker.
;;
;; Higher-order fns are pure (no slab access) except `apply` (which
;; vec-unrolls Ref args) and `empty?` (which type-byte-switches).
;; The .vs side could compose `comp`/`partial`/`complement` from
;; first principles — but Phase F's contract is "thin shim" for
;; routable parity; Phase G can decide whether to lower these to
;; .vs runtime ops.

;; ── Phase G — real pure-HOF bodies (G2) ──────────────────────
;;
;; identity / constantly / comp / partial carry genuine `.vs`
;; closures now — no slab access, no JS leaf. comp matches the JS
;; body exactly: SINGLE-argument composition, rightmost fn applied
;; first, zero fns → identity. partial composes over the `concat`
;; + `apply` leaves (both fall through the re-entrancy guard).

(defn vs-identity
  "Return the input unchanged."
  [x] x)

(defn vs-constantly
  "Return a fn that always returns `x` (any args ignored)."
  [x] (fn [& _] x))

(defn vs--comp-step
  "comp helper: apply `fns[0..i]` right-to-left to `x` (rightmost first),
   walking the JS array by host index (no seq generator). Tail-recursive."
  [fns i x]
  (if (< i 0)
    x
    (recur fns (- i 1) ((aget fns i) x))))

(defn vs-comp
  "Function composition. `(comp f g h)` returns `(fn [x] (f (g (h x))))`.
   Single-argument composition only (matches the JS body); zero fns
   compose to identity.
   ── Phase G G2-tail de-delegation: the prior body walked `fns` via
   `seq`/`first`/`next` (the JS-generator carrier, G10-gated), so under
   the S8 arm-off it delegated (RED `seq`). `fns` is a plain JS array —
   the JS `comp(...fns)` routes it verbatim (`core.js:7961`) — so
   `vs--comp-step` iterates it by host index with the ungated `alength`/
   `aget` runtime primitives (the `reduce-kv` precedent, core.vs:1096),
   rightmost fn applied first, exactly matching the JS
   `fns.reduceRight((v,f) => f(v), x)` (`core.js:7962`). Zero fns →
   `(- (alength fns) 1)` is -1, `vs--comp-step` returns `x` unchanged
   (identity), so no special-case branch is needed. No gated core op,
   no seq generator — carried in core.vs alone (S8 GREEN)."
  [& fns]
  (fn [x] (vs--comp-step fns (- (alength fns) 1) x)))

(defn vs-partial
  "Partial application. `(partial f a b)` returns a fn that prepends the
   fixed args, calling `(f a b …more)`.
   ── Phase G G2-tail de-delegation (the `comp` precedent, core.vs:1728):
   the prior body was `(apply f (concat args more))` — BOTH `apply` (the
   `__vs-apply` shim) and `concat` (the G10 lazy carrier) are RED under
   the S8 arm-off, so `partial` delegated (RED). But `args` and `more`
   are plain JS arrays (variadic rest, exactly like comp's `& fns`), so
   the merge is a host `Array.prototype.concat` and the spread is a host
   `Function.prototype.apply` — both reached via `(.method recv args…)`
   interop (core.vs:541), no gated core op, no `__vs-*` leaf, no seq
   generator. `(.apply f nil (.concat args more))` is exactly
   `f.apply(null, args.concat(more))` = `f(...args, ...more)`, matching
   the JS body `(...more) => f(...args, ...more)` (core.js:7967) — incl.
   the zero-fixed-args case (`args` = `[]` → `[].concat(more)`) and the
   nested `(partial (partial f a) b)` case (each layer is a `.vs`
   closure `.apply`-spread over its own host-array rest). No `apply`
   spread-call KERNEL slice is required: the spread is host interop, and
   count/nth were already exposed by G5 — so this G2-tail leaf grounds
   in core.vs alone (S8 GREEN), NOT gated on G7/G8/G10."
  [f & args]
  (fn [& more]
    (.apply f nil (.concat args more))))

;; ── wave-6 lane C1 (unit 2) — JS falsiness as a native `.vs` predicate, so
;; `complement` can be ported without changing what it means. The JS `!v` is
;; false for exactly: false · null/undefined · 0 (and -0, which `===` 0) ·
;; "" · NaN. NaN is spelled as `v !== v` — the one value that fails strict
;; self-equality — so this adds NO new callee (`__vs-eqStrict` is already a
;; live callee of this file); `js/Number.isNaN` would have been one.
(defn vs--js-falsy? [v]
  (if (nil? v)
    true
    (if (__vs-eqStrict v false)
      true
      (if (__vs-eqStrict v 0)
        true
        (if (__vs-eqStrict v "")
          true
          (not (__vs-eqStrict v v)))))))

(defn vs-complement
  "Negate a predicate. Ported off its host row (wave-6 lane C1, unit 2; the
   callee name is at 0 corpus sites — the mention here would be a false grep
   hit, so it is spelled out in the block comment above instead of quoted).
   The JS body is `(...args) => !pred(...args)`, which is JS
   truthiness — a pred returning `0` or `\"\"` complements to TRUE, where a
   `.vs` `(not …)` would say false because only nil/false are falsy in
   Clojure. That divergence is why this was left a shim; it is resolved by
   porting the JS semantics EXACTLY (`vs--js-falsy?` above) rather than
   quietly swapping in Clojure truthiness. The variadic call rides
   `(.apply pred nil more)` — the `vs-partial` idiom already in this file."
  [pred]
  (fn [& more]
    (vs--js-falsy? (.apply pred nil more))))

(defn vs-apply
  "Apply `f` to args (a Ref'd slab vec or JS array). LEFT AS SHIM
   (Phase G): the Ref arm vec-unrolls via `eve.vecCount`/`eve.vecNth`
   — runtime surface the `.vs` side doesn't expose (the doc's G5
   read-dispatch slice owns exposing it). Compose-only can't reach it."
  [f args] (__vs-apply f args))

(defn vs-empty?
  "True iff `coll` is nil or has zero elements. LEFT AS SHIM
   (Phase G): the JS body type-byte-switches, realizes ONLY the head
   of a lazy seq, and throws `'empty? not supported on type: …'`
   (JS typeof) for scalars. A `(nil? (seq coll))` compose matches the
   lazy/coll arms but changes the scalar throw behavior — G5 can
   revisit alongside the read-dispatch slice."
  [coll] (__vs-isEmpty coll))   ;; P13 close: renamed __vs-empty → __vs-isEmpty (the predicate; the bare name collided with the $.empty coll-fn — the s8 pin). Mirror: runtime.isEmpty.

;; ─── 14 re-export aliases (Decision 4) ───────────────────────────
;;
;; The JS side carries snake/camel-case aliases for the canonical
;; Clojure names (`!`/`?`-free forms for callers that prefer them).
;; Each is a one-line `(def alias canonical)` here — Phase G can
;; consolidate when it retires `core.js`.

;; The 14 alias re-exports are ALL JS-side `export { X as Y }`
;; statements at the tail of `core.js` (lines ~5670+):
;;
;;   containsQMARK     — alias for `contains_QMARK_`
;;   assoc_in          — alias for `assocIn`
;;   get_in            — alias for `getIn`
;;   reduce_kv         — alias for `reduceKv`
;;   select_keys       — alias for `selectKeys`
;;   merge_with_       — alias for `merge_with`
;;   group_by_         — alias for `group_by`
;;   add_watch         — alias for `addWatch`
;;   remove_watch      — alias for `removeWatch`
;;   resetBANG         — alias for `reset_BANG_`
;;   swapBANG          — alias for `swap_BANG_`
;;   volatileBANG      — alias for `volatile_BANG_`
;;   vresetBANG        — alias for `vreset_BANG_`
;;   vswapBANG         — alias for `vswap_BANG_`
;;
;; The `.vs` port for each is intentionally absent — these are
;; pure renames of canonical exports that already carry the F.ii
;; guards. Phase G's retire-core.js work consolidates them when
;; the canonical .vs forms become the source of truth.

;; ════════════════════════════════════════════════════════════════
;; Phase F — ✅ CLOSE-OUT
;; ════════════════════════════════════════════════════════════════
;;
;; Five commits delivered:
;;
;;   1. F.i extraction (core_platform.js leaf, 17 platform-only fns).
;;   2. F.ii printer + equality (8 fns: prStr / str / println /
;;      clj↔js / _typeId / _EQ_ / identical?).
;;   3. F.ii typed arrays + slab containers (22 fns).
;;   4. F.ii slab structs + type system + protocols (24 fns,
;;      defType the 240-LOC heaviest).
;;   5. F.ii higher-order + aliases + close-out (7 + 14 = 21 items).
;;
;; Phase G readiness signals:
;;   * core.js LOC trended down from 5793 (pre-F) to current. The
;;     F.i extraction gave back ~435 lines; F.ii guard prologues
;;     added ~340 (≈4 lines per ported fn). Net LOC reduction ~95.
;;   * core_platform.js owns the platform-only surface (~547 LOC,
;;     17 exports + internal helpers + ExtCID slot persistence +
;;     kernel-eval singleton + drain/broadcast hooks).
;;   * Every F.ii fn has a .vs declaration in this file (84 across
;;     commits 2-5) and a JS-side dispatcher seam in core.js.
;;   * F2_SYNONYMS table covers un-mungeable JS-export names
;;     (`_typeId / _EQ_ / clj__GT_js / js__GT_clj / extend_type`).
;;
;; Hard rules honored across every Phase F commit:
;;   * No kernel changes.
;;   * Both VS_CORE_IMPL=js and VS_CORE_IMPL=vs paths green.
;;   * core_platform.js stays a leaf (extraction test verifies).
;;   * No new builtin namespaces; existing _routeToVs +
;;     _registerDispatch + post-harvest synonym mechanism extended
;;     where needed.

;; ══ Z2 — fetched-209 leaf ports (same-name-defn conversion) ══════════════
;; P24–26 host-collapse lane, package Z2; recipe + scope derivation in the lane
;; doc's "Z2 RESCOPED OWNED SET" subsection. The kebab name STAYS and becomes a
;; pure `.vs` defn here, so the analyzer resolves it to a local def instead of
;; emitting a host call. ADDITIVE: the core_host.js `runtime.<name> = …`
;; mirrors are untouched and staleness stays 405/0; the mirror deletions +
;; same-commit line-ratchet re-bank are the regen-day patch.
;;
;; Of Z2's 12 `vs.core` names only these two are LEAVES. The other ten are held,
;; each for a reason read off its own core_host.js body:
;;   cljToJs (:3345) / jsToClj (:3346) / identical (:3349) /
;;   isAsyncIterable (:3319) / prStrFallback (:3459) — bare module-import
;;     aliases (`clj__GT_js`, `js__GT_clj`, `identical_QMARK_`,
;;     `_isAsyncIterable`, `prStr`); there is no body to express.
;;   apply — the variadic call primitive itself; porting it in terms of itself
;;     is circular.
;;   jsTypeof (:3365) `(x) => typeof x` and charCode0 (:3366)
;;     `typeof x === 'string' && x.length > 0 ? x.charCodeAt(0) : -1` — both
;;     need a raw `typeof`, which has no in-cluster spelling. `string?` is NOT
;;     a substitute: it is a cold CORE_IMPLS entry, Z5-stubbed to a throw at
;;     runtime_host.js:3763. These two want an emitter arm, not a leaf port.
;;     → RESOLVED BY ARM (Z2 UNIT-1): the typeof/instanceof family arm in
;;     jit_wasm.vs (w5-emit-jstypeof / w5-emit-charcode0, dispatch rows beside
;;     the B1 preds) lowers every uni-frame call site natively at the next
;;     regen, TOTAL-or-host-leg (the W1 eq-typekey discipline). The bare
;;     mirrors at core_host.js:3281-3282 STAY as the host-leg resolution
;;     surface — the eqStrict terminal state: no leaf defn, no mirror
;;     deletion at regen, the name stays in calleeNames for its host leg.
;;   eqStrict (:3363) — ALREADY natively lowered: it is a W6_BOOL_OPS member
;;     (jit_host.js:5828) with its own W1 eq-typekey arm (jit_wasm.vs:4465).
;;     A .vs body could only re-express `===` as `=`, which is VALUE equality —
;;     strictly weaker. Porting it would be a regression, not a bank.
;;   strConcat (:3364) `(a, b) => String(a) + String(b)` — needs the bare
;;     global `String`; every `js/…` call compiled in-cluster today is DOTTED
;;     (`js/Array.of`, `js/Array.isArray`, core.vs:494/531) and there is no
;;     single-segment precedent, so the lowering is unproven. Held rather than
;;     guessed at; `(str a b)` is NOT equivalent (it renders nil as "" where
;;     `String(null)` is "null").

;; core_host.js:3189 — `(vol) => vol._val`. The volatile is the `js-obj`
;; two-field record minted at core.vs:1074 (`"_volatile" true "_val" val`), so
;; the target is always an OBJECT — no primitive-target hazard on the `.-p`
;; read (the $.propOrGet `prop in target` trap, jit.vs:3078). Its one call site
;; is vs-vswap! at core.vs:1085, which passes that same record through.
;; wave-6 lane C3 (unit 1): BLOCKED with the volatile family — the kernel read
;; (`runtime_deref` over `-volatile?`) breaks the JS leg, which serves
;; `V.vswap_BANG_` from this very body (MEASURED: "kr is not defined").
(defn __vs-volVal [vol] (.-_val vol))

;; core_host.js:3216 — `(x) => x !== false && x != null`, i.e. Clojure
;; truthiness: everything is true except `false` and nil. `!= null` is the loose
;; test that `nil?` decides exactly. The `!== false` half is spelled with
;; `__vs-eqStrict` rather than `=` on purpose, for two reasons: it is genuinely
;; STRICT equality (`=` is value equality, which would compare structurally),
;; and it is natively lowered — a W6_BOOL_OPS member (jit_host.js:5828) with a
;; W1 eq-typekey arm (jit_wasm.vs:4465) — so the hot filter/remove loops that
;; call jsTruthy per element (core.vs:2215/2219/2257) keep an O(1) test instead
;; of picking up a structural compare. `__vs-eqStrict` is already a live callee
;; from this file (7 existing call sites), so the ref universe does not grow.
(defn __vs-jsTruthy [x]
  (if (nil? x)
    false
    (not (__vs-eqStrict x false))))

;; ---- wave-6 lane K ----
;; The JS ToNumber grammar over a string, decimal subset, natively — for
;; vs--subvec-coerce (the one `js/Number` site). Returns the TRUNCATED integer
;; the site wants, or 0 where ToNumber gives NaN (letters, a stray sign, an
;; empty exponent), mirroring `(if (isFinite n) (trunc n) 0)`. The two ToNumber
;; spellings this parser does not carry — a `0x`/`0X`/`0b`/`0o` radix prefix and
;; `Infinity` — TRAP (throw) instead of answering 0: there ToNumber is a finite
;; number and 0 would be a silent wrong answer. Whitespace = the JS StrWhiteSpace
;; set's ASCII members (space, tab, LF, VT, FF, CR). ONE loop carries every
;; parser register (phase 0 int-digits · 1 frac-digits · 2 exp-start · 3 exp-
;; digits) — no tuple returns: a `[i mant any]` slab vector re-boxes the
;; mantissa and truncates it to i32 above 2^31 (MEASURED 2026-09-08:
;; "9999999999" read back 1410065407 through such a tuple).
(defn- vs--tn-ws? [c] (or (= c 32) (and (>= c 9) (<= c 13))))
(defn- vs--tn-digit? [c] (and (>= c 48) (<= c 57)))
(defn vs--to-number-decimal [x]
  (let [n (alength x)
        ;; leading whitespace
        i0 (loop [i 0] (if (and (< i n) (vs--tn-ws? (.charCodeAt x i))) (recur (+ i 1)) i))
        ;; trailing whitespace → the effective end
        e0 (loop [e n] (if (and (> e i0) (vs--tn-ws? (.charCodeAt x (- e 1)))) (recur (- e 1)) e))]
    (if (= i0 e0)
      0                                   ;; all whitespace: ToNumber("  ") = 0
      (let [c0 (.charCodeAt x i0)
            neg (= c0 45)
            i1 (if (or (= c0 45) (= c0 43)) (+ i0 1) i0)]
        ;; a radix prefix or Infinity: a finite ToNumber this parser does not carry → trap
        (if (and (< (+ i1 1) e0) (= (.charCodeAt x i1) 48)
                 (let [c (.charCodeAt x (+ i1 1))]
                   (or (= c 120) (= c 88) (= c 98) (= c 66) (= c 111) (= c 79))))
          (throw (js/Error. "vs--to-number-decimal: a radix-prefixed numeral (0x/0b/0o) is not in the decimal grammar"))
          (if (and (< i1 e0) (= (.charCodeAt x i1) 73))
            (throw (js/Error. "vs--to-number-decimal: Infinity is not in the decimal grammar"))
            ;; every mid-input exit is a RECUR (the NaN cases jump `i` to the end with
            ;; phase 9): the JS-text loop emitter turns a falsy literal in the non-recur
            ;; branch of a recur-carrying `if` into `return null` (MEASURED 2026-09-08 in the
            ;; emitted seed: `else { return null; }` where the source read `0`) — jit.vs's
            ;; `_emit-loop-body-stmt`, not this lane's; the values return only from the
            ;; end-of-input branch, which is a plain value `if` chain.
            (loop [i i1 phase 0 mant 0.0 scale 0.1 any false ex 0 eneg false exany false]
              (if (< i e0)
                (let [c (.charCodeAt x i)
                      digit (vs--tn-digit? c)]
                  (if (and (= phase 0) digit)
                    (recur (+ i 1) 0 (+ (* mant 10.0) (- c 48)) scale true ex eneg exany)
                    (if (and (= phase 1) digit)
                      (recur (+ i 1) 1 (+ mant (* scale (- c 48))) (* scale 0.1) true ex eneg exany)
                      (if (and (= phase 0) (= c 46))
                        (recur (+ i 1) 1 mant scale any ex eneg exany)
                        (if (and (< phase 2) (or (= c 101) (= c 69)))
                          (if any
                            (recur (+ i 1) 2 mant scale any ex eneg exany)
                            (recur e0 9 mant scale any ex eneg exany))      ;; "e5" / ".e5": no mantissa digits → NaN
                          (if (and (= phase 2) (or (= c 45) (= c 43)))
                            (recur (+ i 1) 3 mant scale any ex (= c 45) exany)
                            (if (and (>= phase 2) digit)
                              ;; the exponent saturates at 400: 10^400 overflows every double
                              ;; (→ 0 below) and 10^-400 underflows to 0 — the register stays i32
                              (recur (+ i 1) 3 mant scale any (if (> ex 400) ex (+ (* ex 10) (- c 48))) eneg true)
                              (recur e0 9 mant scale any ex eneg exany))))))))   ;; any other byte → NaN
                ;; end of input — the only value-returning branch
                (if (= phase 9)
                  0                             ;; NaN (garbage byte / a bare exponent) → 0
                  (if (not any)
                    0                           ;; no digits at all ("-", ".", "") → NaN → 0
                    (if (and (>= phase 2) (not exany))
                      0                         ;; a dangling `e` / `e-` → NaN → 0
                      (let [v (loop [k 0 acc mant]
                                (if (< k ex)
                                  (recur (+ k 1) (if eneg (/ acc 10.0) (* acc 10.0)))
                                  acc))
                            v2 (if neg (- 0.0 v) v)]
                        (if (js/Number.isFinite v2) (js/Math.trunc v2) 0)))))))))))))
;; assoc-in by index over a path (vs-assoc-in's recursion; vs-nth reads the path)
(defn vs--assoc-in-at [coll p i n val]
  (let [k (-c2-nth2 p i)]
    (if (= (+ i 1) n)
      (-c2-assoc3 coll k val)
      (let [child (-c2-get3 coll k nil)]
        (-c2-assoc3 coll k
                  (vs--assoc-in-at (if (nil? child) (-c2-hash-map0) child) p (+ i 1) n val))))))
;; the elements of `vals` from index i on, as a Cons chain (the `.slice` tail) —
;; consed right-to-left; a Cons cell carries each element verbatim (no re-box)
(defn vs--seq-from [vals i]
  (loop [j (- (vs-count vals) 1) acc nil]
    (if (< j i) acc (recur (- j 1) (__vs-consCell (-c2-nth2 vals j) acc)))))
;; vs-map-multi's per-force seqs: `(vs-seq c)` for each coll of `colls`, as a Cons
;; chain in REVERSE coll order (last coll first) — or `false` when any coll is
;; empty (the map-multi terminal). `colls` is read through the vs-seq spine, so a
;; JS array, a slab vector, or a Cons chain (the recursion's `tails`) all serve.
(defn vs--map-multi-seqs [colls]
  (loop [c (vs-seq colls) acc nil]
    (if (nil? c)
      acc
      ;; wave-6 lane C1 (unit 2c), carried into K's helper at the collation merge:
      ;; `vs--node-seq`, not `vs-seq`, so an ITERABLE-only source (a raw generator)
      ;; is walked here as well — the host's `_toSeq` has its own iterable arm, and
      ;; without this the parallel walk would see an empty seq and stop at zero.
      (let [s (vs--node-seq (vs-first c))]
        (if (nil? s)
          false
          (recur (vs-next c) (__vs-consCell s acc)))))))
;; ---- end wave-6 lane K ----
;; ---- wave-6 lane C2 ----
;; SINGLE-ARITY members for the collection reads and constructors the corpus
;; calls on itself. MEASURED on the committed pair (2026-09-08, this tree,
;; `scripts/f1-reader-census.mjs` hostSurfaceAll ∩ the bake's --emit-arms
;; sidecar): of the 618 UNARMED callee names riding the 19 surviving imports,
;; exactly 10 are vs1 member exports at all, and 9 of those 10 are these —
;; unarmed not because the body is missing (each is already native `.vs` AND
;; already exported) but because the bake's member-arm rule arms a member only
;; when its declared param count equals the leg's argc, and a multi-arity or
;; variadic member is framed as an argc-dispatcher:
;;
;;   vs.core/vs-get      4 params · rides u.f2 (needs 2) and u.f3 (needs 3)
;;   vs.core/vs-assoc    4 params · rides u.f3 (needs 3)
;;   vs.core/vs-nth      4 params · rides u.f2 and u.f3
;;   vs.core/vs-vector   1 param  · rides u.f0 (needs 0) and u.f2 (needs 2)
;;   vs.core/vs-hash-map 1 param  · rides u.f0
;;   vs.core/vs-hash-set 1 param  · rides u.f0
;;
;; These members hold the SAME bodies at the arity the corpus actually calls,
;; so the call sites route to something the bake can arm. The public
;; multi-arity names keep their contract by delegating here — the body is
;; MOVED, not copied, so there is one body per behaviour.
(defn -c2-get3 [coll k not-found]
   (let [tb (__vs-typeByte coll)]
     (if (= tb 237) (__vs-hmGetArm coll k not-found)
       ;; R6-1-READ — ArrayMap (0x16=22) arm: `__vs-amContains` decides
       ;; present-vs-absent (mirrors the JS `amGet === undefined ?
       ;; notFound` test, core.js:3017); a present key reads through the
       ;; pure `__vs-amGetArm` (wrapResult of `eve.amGet`).
       (if (= tb 22) (if (__vs-amContains coll k) (__vs-amGetArm coll k) not-found)
         (if (= tb 18) (__vs-vecGetArm coll k not-found)
           (if (= tb 238) (__vs-setGetArm coll k not-found)
             (if (= tb 26) (__vs-structGetArm coll k not-found)
               (vs--c1-get-rest coll k not-found))))))))

;; L-LAZYSEQ (2026-09-26): a delayed carrier / cell walks its index (a linked program's 2-arg `nth` lands HERE,
;; by THE LINK's -c2- alias — not on f1's nth2 — MEASURED: `(nth <lazy> 9)` trapped in vs--c1-nth-total). The
;; array reps (the compiler's builders and FORMs, a kernel vector) keep one isarr probe in front of the total
;; path; only a non-array pays the carrier test.
(defn -c2-nth2 [coll idx]
  (if (__vs-isJsArray coll)
    (vs--c1-nth-total coll idx nil)
    (if (or (vs--lzsq? coll) (vs--lcell? coll))
      (vs--lz-nth coll idx)
      (vs--c1-nth-total coll idx nil))))

(defn -c2-nth3 [coll idx not-found]
   (if (or (vs--c1-node? coll) (vs--c1-lazy? coll))
     (vs--nth-carrier coll idx not-found)
     (let [tb (__vs-typeByte coll)]
       (if (= tb 18)
         (__vs-vecNthArm coll idx not-found)
         (if (= tb 19)
           (vs--nth-list coll idx not-found)
           (vs--c1-nth-total coll idx not-found))))))

;; the no-rest assoc: the same three arms as the variadic with an empty `kvs`
;; (vs--am-assoc-rest over zero pairs is identity, and the slab arm's decline
;; reaches __vs-assocFallback with no rest args).
(defn -c2-assoc3 [coll k v]
  (if (= (__vs-typeByte coll) 22)
    (__vs-amAssocArm coll k v)
    (let [res (__vs-assocSlabArm coll k v (js/Array.))]
      (if (nil? res)
        (__vs-assocFallback coll k v)
        res))))

;; the constructors at the arities the corpus uses: `(vector)` / `(vector k v)`
;; / `(hash-map)` / `(hash-set)`. Same bodies as the variadic publics with the
;; items array built explicitly.
(defn -c2-vector0 []
  (let [items (js/Array.)
        res (__vs-conjSlabArm (__vs-eveVectorRaw) items)]
    (if (nil? res) (vs--c1-vector-nonstorable items) res)))

(defn -c2-vector2 [a b]
  (let [items (js/Array.of a b)
        res (__vs-conjSlabArm (__vs-eveVectorRaw) items)]
    (if (nil? res) (vs--c1-vector-nonstorable items) res)))

;; 2026-09-25 (THE LINK, gen-2): the empty map is the LITERAL — `(__vs-eveHashMapRawArr (js/Array.))` crossed h.n0 (a JS
;; `new`, a trap stub on the hostless pair), and the pair's own member replaces the cut's redirected body at link
;; (MEASURED: every clojure.test file WALLED under gen-1 and gen-2 alike, `reset! → -atom-validate! → -atom-meta →
;; -c2-hash-map0 → LEG!h.n0`; the cut alone passed because the bake forwards this body to the kernel's $khm0).
;; The literal lowers to hm_create in a frame that carries the coll ABI (def-module-for routes such a body to wxc).
(defn -c2-hash-map0 [] {})

(defn -c2-hash-set0 []
  (let [items (js/Array.)
        res (__vs-conjSlabArm (__vs-eveHashSetRaw) items)]
    (if (nil? res) (vs--c1-hash-set-nonstorable items) res)))
;; ---- end wave-6 lane C2 ----
;; ---- wave-6 lane C3 ----
;; The lane's helpers (unit 1: the ATOM family — atom / deref / reset! /
;; swap! / the watches). Every kernel or runtime export is reached as
;; (js/kr.<export> …) — values in, values out (Lane Z row Z-C3-1). Nothing
;; here holds JS-heap state (rule 11): the per-atom meta map is a kernel
;; hash-map root in the ATOM block's aux slot (runtime.vs
;; runtime_atom_meta_get/set, +280). `-volatile?` stays because `deref`'s
;; contract is "atom or volatile" and the kernel VOLATILE cid is the
;; discriminant the volatile family will use when it lands (BLOCKED this
;; unit — see the Volatile section above); it answers false for the JS-rep
;; volatiles that exist today, which is exactly right on the wasm leg.

(defn -hostless-wall
  "A genuine host capability with no in-module leg: throw by name, never a
   silent no-op (rule 16 arm (b) — the interop call site is the caller's;
   this is its hostless wall)."
  [who why]
  (throw (js/Error. (__vs-strConcat (__vs-strConcat who ": hostless wall — ") why))))

(defn -atom? [x] (= 1 (js/kr.runtime_atom_p x)))
(defn -volatile? [x] (= 1 (js/kr.runtime_volatile_p x)))
(defn -atom-or-volatile? [x] (if (-atom? x) true (-volatile? x)))

(defn -atom-check!
  "x, or a named throw when x is not an ATOM block (a value the kernel
   exports would read as garbage — never a silent wrong answer)."
  [x who]
  (if (-atom? x) x (throw (js/Error. (__vs-strConcat who ": not an atom")))))



(defn -atom-meta
  "The atom's aux meta map (empty map when never set; the slot reads 0)."
  [a]
  (let [m (js/kr.runtime_atom_meta_get a)]
    (if (nil? m) (-c2-hash-map0) m)))

(defn -atom-meta-set! [a m] (do (js/kr.runtime_atom_meta_set a m) m))

(defn -atom-validate!
  "Throw \"Validator rejected reference state\" when the atom has a validator
   and it rejects v (Clojure truthiness on the verdict — a recorded narrowing
   from the JS `!validator(v)`)."
  [a v]
  (let [f (-c2-get2 (-atom-meta a) "validator")]
    (if (nil? f)
      nil
      (if (f v) nil (throw (js/Error. "Validator rejected reference state"))))))

(defn -atom-notify!
  "Fire every watch as (f key atom old new), in the map's key order. The
   four-arg invoke rides `vs-apply` over a slab vector: a direct closure
   invoke of argc ≥ 3 is a Level-A emitter gap today (the z3e applyval arms
   are W0–W2; measured by the emit probe on this form, wave 6 lane C3 unit 1)."
  [a old nv]
  (let [w (-c2-get2 (-atom-meta a) "watches")]
    (if (nil? w)
      nil
      (let [ks (vs-keys w)
            n (vs-count ks)]
        (loop [i 0]
          (if (< i n)
            (let [k (-c2-nth2 ks i)]
              (vs-apply (-c2-get2 w k) (-c2-vector4 k a old nv))
              (recur (+ i 1)))
            nil))))))

(defn -swap-apply
  "(f old & args) without the bare `apply` name: the rest coll is a slab vec
   (the P13 variadic packing). argc 1 and 2 invoke directly (the armed W1/W2
   legs); a wider call rides `vs-apply` over [old & args] (a direct invoke of
   argc ≥ 3 is the Level-A emitter gap the probe measured on this form)."
  [f old args]
  (let [n (vs-count args)]
    (cond
      (= n 0) (f old)
      (= n 1) (f old (-c2-nth2 args 0))
      :else (vs-apply f (loop [i 0 acc (-c2-vector1 old)]
                          (if (< i n)
                            (recur (+ i 1) (-c2-conj2 acc (-c2-nth2 args i)))
                            acc))))))

(defn -swap-loop!
  "One swap! attempt: read → apply → validate → runtime_cas_BANG; a lost
   race recurs (the kernel CAS is one attempt by design — the re-read and
   the re-apply are this loop's). Watches fire once, on the win; then the
   retire releases what the old version no longer shares with the new one
   (w9 lane RETIRE-WIRE — after the watches, which are handed `old`: a freed
   block goes to the very next allocation of its size class). The read is
   the protocol's own (atom_peek): `deref` marks the version it hands out,
   and the retire keeps what the atom's mark reaches (f1 $aretire). A lost
   CAS's unpublished tree stays allocated (f1 $kcas)."
  [a f args i]
  (let [old (js/kr.atom_peek a)
        nv (-swap-apply f old args)]
    (-atom-validate! a nv)
    (if (= 1 (js/kr.runtime_cas_BANG a old nv))
      (do (-atom-notify! a old nv)
          (js/kr.atom_retire a old nv)
          nv)
      (if (< i 1000)
        (recur a f args (+ i 1))
        (throw (ex-info "swap!: CAS retry cap (1000) exhausted" {}))))))
;; ---- end wave-6 lane C3 ----
;; ---- wave-6 lane C1 ----
;; The ASYNC-ITERABLE arm of core's seq family, native `.vs`.
;;
;; Why this is arm (b) and not arm (a): the values here are genuine host
;; async — `Promise` and the `Symbol.asyncIterator` protocol — so these are
;; `js/` interop CALL SITES in `.vs` at the true boundary (vs/CLAUDE.md §THE
;; TRAP puts `js/Promise` in pile B). The hostless leg needs a named import
;; group for the promise/microtask capability; that row is LANE Z's to declare
;; (no lane adds an import on its own) and is filed in this lane's ledger row.
;; MEASURED first, so none of this is assumed: `vs compile` on a scratch
;; namespace emits `l0[Symbol.asyncIterator]`, a symbol-keyed `aset`,
;; `l0.then(l1)` and `Promise.resolve(l0)` — the dialect carries every
;; construct these bodies need.
;;
;; The shape mirrors the JS bodies it replaces (`core_host.vs:3436-3540`)
;; step for step, including two behaviours that are easy to lose:
;;   · an ABRUPT COMPLETION terminates an async generator, so a throw out of
;;     a step must leave the iterator `done` — otherwise the next `next()`
;;     re-enters the step and throws twice (`-mkAsyncIter`'s `.catch`).
;;   · `return` must close the SOURCE iterator (`-aiClose`), so an early
;;     `break` in a consumer's `for await` releases the upstream generator.
;;
;; TRUTHINESS, stated because it differs from the sync siblings: these arms
;; test with `(not (vs--js-falsy? v))` — the JS `truthy-js` the oracle uses —
;; so async `take-while`/`drop-while` agree with the JS leg for a pred that
;; returns `0` / `""` / `NaN`. The SYNC `.vs` bodies above deliberately use
;; Clojure truthiness (`__vs-jsTruthy`) and so diverge from the oracle for
;; exactly those preds; that is a pre-existing, documented decision in this
;; file, and resolving it belongs with unit 3's bare-fn work rather than being
;; silently changed here.

;; MEASURED dialect gotcha, recorded because it cost a parity round: in THIS
;; file `(js/Object.)` does NOT compile to a plain JS object — the seeded
;; compile emits `$.slabObject()` (read straight out of
;; `.vscache/vs-core-*.mjs`), so a state bag built that way stores through the
;; slab and reads back with no `.next`; all nine async rows failed with
;; `l0.it.next is not a function`. `js-obj` is the plain-object constructor
;; this file already relies on (`vs-reduced`), so every host-shaped record in
;; this block uses it.
(defn vs--ai-res [done v]
  (js-obj "value" v "done" done))

(defn vs--async-iterable? [x]
  ;; THE oracle, verbatim (`async-iter-inline-js`, gen-ir-boot-artifact.mjs
  ;; :866 — and `is-async-iterable-js` :897 is just `!!_seamCH._isAsyncIterable`,
  ;; i.e. the same body, so ONE probe serves both the HOF async arms and the
  ;; public `_isAsyncIterable`):
  ;;   c != null && typeof c === "object" && typeof c[Symbol.asyncIterator] === "function"
  ;; TIGHTENED here from a bare non-nil slot read (wave-6 lane C1 unit 2d):
  ;; the `typeof === "object"` clause excludes a FUNCTION carrying the slot,
  ;; and the `typeof … === "function"` clause excludes an object whose
  ;; asyncIterator slot holds a non-callable. Both were false-TRUE before,
  ;; and a false TRUE routes a value into the async arm of map/filter/take/
  ;; drop/take-while/drop-while, where it would answer wrongly rather than
  ;; loudly.
  (if (nil? x)
    false
    (if (__vs-eqStrict (__vs-jsTypeof x) "object")
      (__vs-eqStrict (__vs-jsTypeof (aget x (.-asyncIterator js/Symbol))) "function")
      false)))

(defn vs--ai-src [c]
  (.call (aget c (.-asyncIterator js/Symbol)) c))

(defn vs--ai-next [st]
  (js/Promise.resolve (.next (aget st "it"))))

(defn vs--ai-yield [v]
  (.then (js/Promise.resolve v) (fn [rv] (vs--ai-res false rv))))

(defn vs--ai-end [st]
  (do (aset st "d" true) (vs--ai-res true js/undefined)))

(defn vs--ai-close [st]
  (let [it (aget st "it")]
    (if (nil? it)
      nil
      (let [rf (aget it "return")]
        (do (aset st "it" nil)
            (if (__vs-eqStrict (__vs-jsTypeof rf) "function") (.call rf it) nil))))))

(defn vs--mk-async-iter [st thunk]
  (let [o (js-obj)]
    (do (aset st "d" false)
        (aset o "next"
              (fn []
                (if (__vs-eqStrict (aget st "d") true)
                  (js/Promise.resolve (vs--ai-res true js/undefined))
                  (.catch (.then (js/Promise.resolve nil) (fn [_] (thunk)))
                          (fn [e] (do (aset st "d" true) (throw e)))))))
        (aset o "return"
              (fn [v]
                (do (aset st "d" true)
                    (vs--ai-close st)
                    (js/Promise.resolve (vs--ai-res true v)))))
        (aset o (.-asyncIterator js/Symbol) (fn [] o))
        o)))

;; take-while over an async source: yield while the pred holds, then END
;; (the source is left to its own `return`).
(defn vs--take-while-async-step [st]
  (.then (vs--ai-next st)
    (fn [r]
      (if (__vs-eqStrict (.-done r) true)
        (vs--ai-end st)
        (let [v (.-value r)]
          (if (not (vs--js-falsy? ((aget st "p") v)))
            (vs--ai-yield v)
            (vs--ai-end st)))))))

(defn vs--take-while-async [pred coll]
  (let [st (js-obj)]
    (do (aset st "it" (vs--ai-src coll))
        (aset st "p" pred)
        (vs--mk-async-iter st (fn [] (vs--take-while-async-step st))))))

;; drop-while over an async source: skip while the pred holds (the `w` flag
;; latches false at the first keeper), then pass everything through.
(defn vs--drop-while-async-step [st]
  (.then (vs--ai-next st)
    (fn [r]
      (if (__vs-eqStrict (.-done r) true)
        (vs--ai-end st)
        (let [v (.-value r)]
          (if (if (__vs-eqStrict (aget st "w") true)
                (not (vs--js-falsy? ((aget st "p") v)))
                false)
            (vs--drop-while-async-step st)
            (do (aset st "w" false)
                (vs--ai-yield v))))))))

(defn vs--drop-while-async [pred coll]
  (let [st (js-obj)]
    (do (aset st "it" (vs--ai-src coll))
        (aset st "p" pred)
        (aset st "w" true)
        (vs--mk-async-iter st (fn [] (vs--drop-while-async-step st))))))

;; ── slice 2c — the async arms for map / filter / take / drop, plus the
;; native lazy take/drop bodies and map's transducer arity. Same arm-(b)
;; posture and the same `js-obj` state bags as the take-while pair above.

(defn vs--map-async-step [st]
  (.then (vs--ai-next st)
    (fn [r]
      (if (__vs-eqStrict (.-done r) true)
        (vs--ai-end st)
        (vs--ai-yield ((aget st "f") (.-value r)))))))

(defn vs--map-async [g coll]
  (let [st (js-obj)]
    (do (aset st "it" (vs--ai-src coll))
        (aset st "f" g)
        (vs--mk-async-iter st (fn [] (vs--map-async-step st))))))

(defn vs--filter-async-step [st]
  (.then (vs--ai-next st)
    (fn [r]
      (if (__vs-eqStrict (.-done r) true)
        (vs--ai-end st)
        (let [v (.-value r)]
          ;; JS falsiness, MEASURED — not the Clojure truthiness the SYNC
          ;; arms use. This is an asymmetry in the oracle itself and both
          ;; halves of it are pinned by rows in the lane's parity gate:
          ;;   • sync `filter` (`vs-filter-lazy`, `vs--filter-xf`) reads
          ;;     Clojure truthiness — a pred returning 0/"" INCLUDES;
          ;;   • the ASYNC arm reads JS falsiness — 0/""/NaN EXCLUDE.
          ;; core_host.vs's ported `-filterAsyncStep` (:3505) reads
          ;; `truthy-js` here and therefore DIVERGES from the JS body it
          ;; replaced; writing that reading into this file was caught by
          ;; the `async filter pred->0` row on the same day it was written
          ;; (vs `1,2,3,4,5` vs js ``). The defect in core_host.vs is
          ;; NAMED in the lane ledger; it is not fixed from here because a
          ;; core_host.vs edit without a regen reds the boot-artifact
          ;; provenance gate.
          (if (not (vs--js-falsy? ((aget st "p") v)))
            (vs--ai-yield v)
            (vs--filter-async-step st)))))))

(defn vs--filter-async [pred coll]
  (let [st (js-obj)]
    (do (aset st "it" (vs--ai-src coll))
        (aset st "p" pred)
        (vs--mk-async-iter st (fn [] (vs--filter-async-step st))))))

;; take: the limit check runs AFTER the source step, so the JS body pulls ONE
;; ITEM PAST the limit before it returns — observable on a hot source (its own
;; comment says so), so it is preserved here rather than tidied.
(defn vs--take-async-step [st]
  (.then (vs--ai-next st)
    (fn [r]
      (if (__vs-eqStrict (.-done r) true)
        (vs--ai-end st)
        (if (>= (aget st "i") (aget st "n"))
          (vs--ai-end st)
          (do (aset st "i" (+ (aget st "i") 1))
              (vs--ai-yield (.-value r))))))))

(defn vs--take-async [n coll]
  (let [st (js-obj)]
    (do (aset st "it" (vs--ai-src coll))
        (aset st "n" n)
        (aset st "i" 0)
        (vs--mk-async-iter st (fn [] (vs--take-async-step st))))))

(defn vs--drop-async-step [st]
  (.then (vs--ai-next st)
    (fn [r]
      (if (__vs-eqStrict (.-done r) true)
        (vs--ai-end st)
        (let [i (aget st "i")]
          (do (aset st "i" (+ i 1))
              (if (< i (aget st "n"))
                (vs--drop-async-step st)
                (vs--ai-yield (.-value r)))))))))

(defn vs--drop-async [n coll]
  (let [st (js-obj)]
    (do (aset st "it" (vs--ai-src coll))
        (aset st "n" n)
        (aset st "i" 0)
        (vs--mk-async-iter st (fn [] (vs--drop-async-step st))))))

;; `map`'s TRANSDUCER arity (0 colls) — the JS `-mapXf`/`-mapXfStep` pair,
;; which is just `(fn [rf] (fn [r x] (rf r (g x))))`.
(defn vs--map-xf [g]
  (fn [rf]
    (fn [r x] (rf r (g x)))))

;; CLJS coerces a boolean count: true -> 1, false -> 0. Mirrored for the
;; take/drop lazy bodies, whose JS arms do the same.
(defn vs--count-arg [n]
  (if (__vs-eqStrict (__vs-jsTypeof n) "boolean")
    (if n 1 0)
    n))

;; `undefined` (the missing-arg sentinel every host arity check reads) and
;; loose nil (`x == null`), written so a slab value or a primitive can't trip
;; them: `__vs-jsTypeof` is total.
(defn vs--undef? [x]
  (__vs-eqStrict (__vs-jsTypeof x) "undefined"))

(defn vs--loose-nil? [x]
  (if (nil? x) true (vs--undef? x)))

;; take's NPE, hoisted to ONE producer — the host body's own note
;; (core_host.vs :3730) MEASURED that two byte-identical `(throw …)` forms in
;; a single defn null the facade compile. Same TypeError, same message, one
;; site, so neither this file nor a later regen inherits that defect.
(defn vs--take-npe []
  (throw (js/TypeError. "NullPointerException: take requires a number, got nil")))

;; `filter`'s TRANSDUCER arity — the `-filterXf`/`-filterXfStep` pair
;; (core_host.vs :3837). `__vs-jsTruthy` pins Clojure truthiness (only
;; false/nil exclude) exactly as the host's `truthy-js` does.
(defn vs--filter-xf [pred]
  (fn [rf]
    (fn [r x] (if (__vs-jsTruthy (pred x)) (rf r x) r))))

;; `take`'s transducer arity (`-takeXfStep`, core_host.vs :3325). The counter
;; is a 1-slot host array minted per `rf` application — one per transducer
;; instance, exactly like the host's `(arr1-js 0)`; rule 11 holds because the
;; slot is call-local, never module state. BOTH quota checks are preserved:
;; the `>= n` before the bump short-circuits a re-entered step, and the
;; `> n` after it is what makes the element that FILLS the quota still
;; reduce while the next one comes back `reduced`.
(defn vs--take-xf [n]
  (fn [rf]
    (let [taken (js/Array.of 0)]
      (fn [r x]
        (let [t (aget taken 0)]
          (if (>= t n)
            (vs-reduced r)
            (let [t2 (+ t 1)]
              (do (aset taken 0 t2)
                  (if (> t2 n) (vs-reduced r) (rf r x))))))))))

;; `drop`'s transducer arity (`-dropXfStep`, core_host.vs :3335).
(defn vs--drop-xf [n]
  (fn [rf]
    (let [dropped (js/Array.of 0)]
      (fn [r x]
        (let [d (aget dropped 0)]
          (if (< d n)
            (do (aset dropped 0 (+ d 1)) r)
            (rf r x)))))))

;; take's emptiness rule, verbatim from the host arm (core_host.vs :10199):
;; a FINITE number is empty at n<=0; a NON-finite number (Infinity/NaN) is
;; empty, and so is any NON-number. So `(take js/Infinity coll)` is `()` —
;; that is the oracle's behavior, carried across deliberately, not tidied.
(defn vs--take-empty? [n2]
  (if (__vs-eqStrict (__vs-jsTypeof n2) "number")
    (if (js/Number.isFinite n2) (<= n2 0) true)
    true))

;; lazy `take` over ANY rep the node protocol walks (the host body's own arm
;; is a lazy chunked walk; element-for-element the same, one cell per force —
;; the product is a cons chain rather than a chunked chain, which unit 1's
;; node protocol made indistinguishable to every seq consumer). The boolean
;; coercion (`true`→1, `false`→0, CLJS) and the emptiness rule live INSIDE
;; the thunk, so nothing about `n` is inspected before the first force.
(defn vs--take-lazy [n coll]
  (vs-lazy-seq
    (fn []
      (let [n2 (vs--count-arg n)]
        (if (vs--take-empty? n2)
          nil
          (let [s (vs--node-seq coll)]
            (if (nil? s)
              nil
              (__vs-consCell (vs-first s)
                             (vs--take-lazy (- n2 1) (__vs-consRest s))))))))))

;; lazy `drop`: the JS body reads `isNumber(n) && isFinite(n) ? n : 0`, then
;; skips that many before handing back the remaining spine.
(defn vs--drop-lazy [n coll]
  (vs-lazy-seq
    (fn []
      (let [rem (if (__vs-eqStrict (__vs-jsTypeof n) "number")
                  (if (js/Number.isFinite n) n 0)
                  0)]
        (loop [s (vs--node-seq coll) i 0]
          (if (if (< i rem) (not (nil? s)) false)
            (recur (vs--node-seq (__vs-consRest s)) (+ i 1))
            s))))))

;; ── unit 2d — asyncToArray / asyncToVec / _isAsyncIterable, and concat's
;; two fall-legs. Same arm-(b) posture as 2b: the Promise touches are `js/`
;; interop CALL SITES in `.vs` at the true host boundary, never a JS body.

;; `asyncToArray`, from `core_surface.vs -ata-step` (:620-626). The walk
;; replicates `for await` exactly, and the two `Promise.resolve` wraps are
;; NOT redundant: `next()` may return a plain object (a sync iterator used
;; as the fallback source) and a value may itself be a promise, which
;; `for await` awaits. `(js/Boolean (.-done r))` is JS truthiness, so the
;; done test is `(not (vs--js-falsy? …))`, not `__vs-jsTruthy`.
(defn vs--ata-step [it out]
  (.then (js/Promise.resolve (.next it))
         (fn [r]
           (if (not (vs--js-falsy? (.-done r)))
             out
             (.then (js/Promise.resolve (.-value r))
                    (fn [v] (do (.push out v) (vs--ata-step it out))))))))

;; asyncIterator FIRST, sync-iterator fallback — and the surface body reads
;; the slot with `nil?` (loose), so a source with neither slot reaches
;; `.call` on nil and throws there, exactly as it does today.
(defn vs--ata [asyncIter]
  (let [itf (aget asyncIter (.-asyncIterator js/Symbol))
        it (if (nil? itf)
             (.call (aget asyncIter (.-iterator js/Symbol)) asyncIter)
             (.call itf asyncIter))]
    (vs--ata-step it (js/Array.of))))

;; ── concat. `-arr-some-async` first (an async arg makes the WHOLE concat
;; an async iterator), else the lazy walk.
(defn vs--arr-some-async [colls]
  (loop [i 0]
    (if (>= i (alength colls))
      false
      (if (vs--async-iterable? (aget colls i))
        true
        (recur (+ i 1))))))

(defn vs--concat-dispatch [colls]
  (if (vs--arr-some-async colls)
    (vs--concat-async colls)
    (vs--concat-lazy colls 0 nil)))

;; The lazy walk carries an INDEX into `colls` plus the current node chain,
;; so no array is sliced or rebuilt per cell (the host body re-slices
;; `colls` on every step — same elements, less garbage). One cell per force:
;; `cur` nil means "no current source", which is also what an exhausted
;; chain becomes, so both fall through to the next arg on the same branch.
(defn vs--concat-lazy [colls i cur]
  (vs-lazy-seq
    (fn []
      (loop [i i cur cur]
        (let [s (if (nil? cur) nil (vs--node-seq cur))]
          (if (nil? s)
            (if (>= i (alength colls))
              nil
              (recur (+ i 1) (aget colls i)))
            (__vs-consCell (vs-first s)
                           (vs--concat-lazy colls i (__vs-consRest s)))))))))

;; The async arm mirrors `core_host.vs -concatAsyncStep` (:3600-3626) arm for
;; arm, including that it re-enters ITSELF synchronously when it switches
;; source (only the async leg goes through `.then`). `st.s` marks the current
;; source as the SYNC leg; the host holds a JS iterator there, this holds a
;; node chain, so a sync arg is drained one element per `next()` either way.
(defn vs--concat-async-step [st]
  (if (nil? (aget st "it"))
    (let [k (aget st "k")
          arr (aget st "a")]
      (if (>= k (alength arr))
        (vs--ai-end st)
        (let [c (aget arr k)]
          (do (aset st "k" (+ k 1))
              (if (vs--async-iterable? c)
                (do (aset st "it" (vs--ai-src c))
                    (aset st "s" false)
                    (vs--concat-async-step st))
                (if (not (vs--loose-nil? c))
                  (do (aset st "it" (vs--node-seq c))
                      (aset st "s" true)
                      (vs--concat-async-step st))
                  (vs--concat-async-step st)))))))
    (if (__vs-eqStrict (aget st "s") true)
      (let [nd (aget st "it")]
        (do (aset st "it" (vs--node-seq (__vs-consRest nd)))
            (vs--ai-yield (vs-first nd))))
      (.then (vs--ai-next st)
        (fn [r]
          (if (__vs-eqStrict (.-done r) true)
            (do (aset st "it" nil) (vs--concat-async-step st))
            (vs--ai-yield (.-value r))))))))

(defn vs--concat-async [colls]
  (let [st (js-obj)]
    (do (aset st "it" nil)
        (aset st "a" colls)
        (aset st "k" 0)
        (aset st "s" false)
        (vs--mk-async-iter st (fn [] (vs--concat-async-step st))))))
;; ── unit 2e — interleave's lazy fall-leg, written the way the oracle
;; writes it (`core_host.vs interleave` :3262-3273): per-round firsts as a
;; lazy seq over a JS array, CONCAT'd with the interleave of the rests. That
;; composition is why this waited for `vs--concat-lazy` (unit 2d) to exist.
;;
;; NOT tested, and deliberately: `(interleave)` with ZERO colls recurses
;; forever in the HOST too — `-any-nil` of an empty array is false, so the
;; body concats an empty lazy with `(interleave [])`, forever. The `.vs`
;; concrete arm's `(> n 0)` guard sends n=0 down this same leg, so the
;; behaviour is unchanged; a parity row for it would hang the gate rather
;; than measure anything.

;; ══ core.vs accumulator census (rule 16 arm (a)) ═════════════════════
;; MEASURED on this file, not inherited: 26 live `js/Array.of` / `js/Array.`
;; / `.push` / `.concat` sites before this unit (comment and docstring
;; occurrences excluded — `vs-partial`'s docstring alone carries four
;; `.concat` mentions that are not sites). They are NOT one idiom; the
;; six families below are what the count actually decomposes into, and
;; only one of them is rep-internal end to end.
;;
;;  7  vs--il-arr-* cluster ...... PORTED, this unit (below). Carrier was
;;       private to this file: `vs--arr-lazy`, `vs--il-arr-seqs`,
;;       `-any-nil?`, `-firsts`, `-rests` had ZERO references outside
;;       core.vs across `.vs`/`.js`/`.mjs` (grepped). Nothing observable
;;       leaves — `vs--il-lazy` hands back a seq either way.
;;
;;  9  host-ABI arg arrays ....... BLOCKED on a callee's JS-leg ABI, not on
;;       this file. `:4824` `__vs-assocSlabArm`; `:4833`/`:4838`/`:5587`/
;;       `:5593` + `:4845` `__vs-conjSlabArm` (and `vs--c1-*-nonstorable`
;;       on its decline); `:4842`/`:5599` `__vs-eveHashMapRawArr`; `:5580`
;;       `-c2-conj-vals`. The JS arm iterates `vals` AS A JS ARRAY —
;;       `jit_wasm.vs:9304-9306` states it outright ("a sibling-call rest
;;       coll is a SLAB VEC … which the JS arm cannot iterate"), which is
;;       why `-c2-conj-vals` (`:5563`) still calls `vs--as-host-array` to
;;       go the OTHER way. A slab-vec carrier here serves only the wasm
;;       leg and breaks Node. Moving these is a callee-ABI unit.
;;
;;  2  counter cells ............. `vs--take-xf` `:5213`, `vs--drop-xf`
;;       `:5225`. Rep-internal (call-local, never escapes the closure) and
;;       portable in principle — held for a substrate reason, named here
;;       so it is not re-derived: core.vs has NO native call-local mutable
;;       cell. `volatile!` (`:1341`) is `js-obj`, the same pile-A rep one
;;       shape over; the kernel VOLATILE cid that the wave-6 lane C3 note
;;       (`:4869`) calls the intended discriminant has NOT landed; and the
;;       kernel ATOM floor is the only shipped cell, which would put a
;;       `runtime_reset_BANG` CAS plus a retire-ring block per ELEMENT on
;;       a transducer step. The scope-frame primitives that give
;;       `analyzer_scope.vs` a mutable slab slot would be a new bridge in
;;       this file, which this file's standing rule forbids.
;;
;;  4  seq realizations .......... OBSERVABLE product, consumer is user
;;       code. `vs--part-take` `:3562`/`:3565` — the realized array IS the
;;       emitted partition ELEMENT, and the note above it already records
;;       that `prStr` renders it as a JS array deliberately. `vs-doall`
;;       `:3695`/`:3699` — the array IS `doall`'s return value. Porting
;;       either changes what user code gets back, so neither is "move the
;;       consumer in the same commit"; both are rep decisions.
;;
;;  2  Promise-async ............. `vs--ata-step` `:5288` / `vs--ata`
;;       `:5298`. `asyncToArray`'s product, and the block's own note puts
;;       it at arm (b), the true host boundary — the array is what the
;;       name promises the caller.
;;
;;  1  Function.prototype.apply .. `vs-partial` `:4490`. Its docstring
;;       already argues the case: `args`/`more` are variadic rest arrays
;;       and `(.apply f nil (.concat args more))` IS the host spread ABI,
;;       reached as interop on purpose.
;;
;;  1  held ...................... `vs--c1-rest-empty` `:6119`, the tagged
;;       empty list. Already named in place as the kernel lazy family's
;;       empty-seq rep decision, explicitly not to be smuggled in early.
;;
;; After this unit: 26 -> 19 live.

;; ── unit 2e's carrier, native (rule 16 arm (a)) ──────────────────────
;; `-map-to-seq` / `-any-nil` / `-map-first` / `-map-rest` over a Cons
;; chain instead of a JS array. Same four operations, same arg order, same
;; normalization points — only the CARRIER changes, from `js/Array.of` +
;; `.push` to `__vs-consCell`: the vocabulary the EAGER interleave arm
;; (`vs--il-cursors` / `vs--il-any-nil?` / `vs--il-prepend-firsts` /
;; `vs--il-advance`, `:3235-3266`) already carries. That takes the seven
;; `js/Array.of`/`.push` sites this family held, and `vs--arr-lazy` with
;; them: once the round's firsts ARE a Cons chain there is nothing to lift
;; out of an array, and `vs--arr-lazy` had no other caller in the tree
;; (grepped `.vs`/`.js`/`.mjs`: zero outside this file).
;;
;; The rests stay RAW `__vs-consRest` tails where they are built — NOT
;; re-normalized there — because the host's `-map-rest` is a bare `_rest`
;; and normalizing would force one cell per source per round ahead of the
;; host. `vs--il-cons-seqs` is the round-START `vs--node-seq` pass the old
;; `-arr-seqs` did, now over a chain, so the forcing schedule is unmoved.
;;
;; `vs--il-any-nil?` (`:3242`) is REUSED verbatim rather than twinned: its
;; test is `(nil? (vs--c1-node-first cs))` over a Cons chain of cursors,
;; which is exactly what `-arr-any-nil?` tested over the array.

(defn vs--il-cons-of-args [colls n j]
  ;; ONE walk of interleave's rest-arg carrier — the single ABI boundary
  ;; this family does not get to choose (`vs-interleave` already reads it
  ;; with `alength`/`aget` at `:3312-3316`, and under the P13 variadic
  ;; packing it may be a slab vec rather than a JS array; both accessors
  ;; are unchanged here). Structure only: no cursor is normalized and
  ;; nothing is forced, so this is safe outside the thunk.
  (if (>= j n)
    nil
    (__vs-consCell (aget colls j) (vs--il-cons-of-args colls n (+ j 1)))))

(defn vs--il-cons-seqs [cs]
  ;; round start: normalize every cursor. Depth = arg count, not seq length.
  (if (nil? cs)
    nil
    (__vs-consCell (vs--node-seq (vs--c1-node-first cs))
                   (vs--il-cons-seqs (__vs-consRest cs)))))

(defn vs--il-cons-firsts [cs]
  ;; this round's firsts, in arg order.
  (if (nil? cs)
    nil
    (__vs-consCell (vs-first (vs--c1-node-first cs))
                   (vs--il-cons-firsts (__vs-consRest cs)))))

(defn vs--il-cons-rests [cs]
  ;; raw `__vs-consRest` tails, in arg order — see the normalization note.
  (if (nil? cs)
    nil
    (__vs-consCell (__vs-consRest (vs--c1-node-first cs))
                   (vs--il-cons-rests (__vs-consRest cs)))))

(defn vs--il-append-lazy [a b]
  ;; `concat(firsts, interleave(...rests))` at the ONLY arity this family
  ;; ever used it at — TWO sources — so the `(js/Array.of A B)` pair that
  ;; existed solely to give `vs--concat-lazy` an indexable `colls` has
  ;; nothing left to carry. Walk `a`, then hand off to `b`; one cell per
  ;; force, the same schedule as `vs--concat-lazy` (`:5320`). When `a`
  ;; exhausts this SHARES `b`'s spine instead of re-consing it — fewer
  ;; cells, element-for-element identical, and no seq consumer reads spine
  ;; identity. `vs--concat-lazy` itself stays: its variadic caller
  ;; (`vs--concat-dispatch`, `:5310`) still needs the indexed walk.
  (vs-lazy-seq
    (fn []
      (let [s (vs--node-seq a)]
        (if (nil? s)
          (vs--node-seq b)
          (__vs-consCell (vs-first s) (vs--il-append-lazy (__vs-consRest s) b)))))))

(defn vs--il-lazy-cs [cs0]
  ;; the round, carried on a Cons chain of RAW cursors. Round for round the
  ;; old body: normalize, stop-at-shortest, else firsts ++ the next round.
  (vs-lazy-seq
    (fn []
      (let [cs (vs--il-cons-seqs cs0)]
        (if (vs--il-any-nil? cs)
          nil
          (vs--node-seq
            (vs--il-append-lazy (vs--il-cons-firsts cs)
                                (vs--il-lazy-cs (vs--il-cons-rests cs)))))))))

(defn vs--il-lazy [colls]
  (vs--il-lazy-cs (vs--il-cons-of-args colls (alength colls) 0)))
;; ---- end wave-6 lane C1 ----

;; ---- wave-7 lane C2 ----
;; WAVE 7 UNIT 1 — the SINGLE-ARITY members the f1 signature fence accepts,
;; for the bare core names the committed pair still host-applies and for the
;; argc-blocked core exports core.vs calls on itself.
;;
;; MEASURED on this tree (2026-09-09, `node scripts/p23-bake-boot.mjs
;; --emit-arms /tmp/w7-arms.json …`): the fence REFUSES 24 member/alias arms
;; because "a rest ('r') or multi-arity ('m'/'mu') member cannot take a RAW
;; operand forward" — among them `vs.core/vs-conj(r)`, `vs.core/vs-get(mu)`,
;; `vs.core/vs-nth(m)`, `vs.core/vs-assoc(r)`, `vs.core/vs-hash-map(r)`,
;; `vs.core/vs-vector(r)`. A PLAIN fixed-arity member carries no
;; `manifest.memberSigs` row, which is exactly what `memberSigPlain` accepts,
;; so each name gets one at the argc its live sites actually use — MEASURED
;; corpus-wide, comments and strings stripped:
;;
;;   nth   147 sites, ALL argc 2  (ir 3 · analyzer 7 · jit 22 · jit_wasm 78 ·
;;                                 wasm_builder 37) → `-c2-nth2` (wave 6)
;;   conj   44 sites, ALL argc 2  (jit 7 · jit_wasm 37) → `-c2-conj2`
;;   get                argc 2                        → `-c2-get2`
;;   -     144 sites, argc 2 x140 / argc 1 x4 (jit.vs unary negate) — §2
;;         assigns `-` a WAT arm (arithmetic on the INT32/FLOAT64 typekeys),
;;         NOT a core member, so no member is minted for it here.
;;
;; The bodies are MOVED, not copied (the wave-6 C2 rule): `vs-conj`'s
;; variadic dispatch now lives in `-c2-conj-vals` and the public delegates,
;; so there is one body per behaviour.

;; the conj dispatch, at ONE arity: the three arms of the former `vs-conj`
;; variadic body, verbatim. `vals` is the rest collection in either rep the
;; Z1 note describes (a host JS array from the uni host-collected leg, or a
;; slab vec from the packed sibling-call leg).
(defn -c2-conj-vals [coll vals]
  (let [tb (__vs-typeByte coll)]
   (if (= tb 22)
    (vs--am-conj-rest coll (vs--as-host-array vals) 0)
    (if (= tb 237)
     (vs--hm-conj-rest coll (vs--as-host-array vals) 0)
     (let [vals2 (if (and (= (__vs-typeByte vals) 18) (not (= tb 18)))
                   (vs--as-host-array vals)
                   vals)
           res (__vs-conjSlabArm coll vals2)]
      (if (nil? res)
        (apply __vs-conjFallback coll vals2)
        res))))))

;; the argc-2 member for the bare `conj`: one value, delivered in the rep the
;; uni host-collected leg delivers (`js/Array.of`, the `-c2-vector2`
;; precedent), so `-c2-conj-vals` sees byte-identical input to the variadic.
(defn -c2-conj2 [coll x] (-c2-conj-vals coll (js/Array.of x)))

;; the argc-2 member for the bare `get` — `vs-get`'s own 2-arity body.
(defn -c2-get2 [coll k] (-c2-get3 coll k nil))

;; the one-item vector ctor: `-c2-vector0`/`-c2-vector2`'s body at arity 1.
(defn -c2-vector1 [a]
  (let [items (js/Array.of a)
        res (__vs-conjSlabArm (__vs-eveVectorRaw) items)]
    (if (nil? res) (vs--c1-vector-nonstorable items) res)))

;; the four-item vector ctor: same body at arity 4 (the watch-notify tuple).
(defn -c2-vector4 [a b c d]
  (let [items (js/Array.of a b c d)
        res (__vs-conjSlabArm (__vs-eveVectorRaw) items)]
    (if (nil? res) (vs--c1-vector-nonstorable items) res)))

;; the two-pair hash-map ctor: `vs-hash-map`'s even-kvs eve arm at arity 4.
(defn -c2-hash-map4 [k1 v1 k2 v2]
  (__vs-eveHashMapRawArr (js/Array.of k1 v1 k2 v2)))
;; ---- end wave-7 lane C2 ----
;; ---- wave-7 lane C1 ----
;; THE NODE PROTOCOL, NATIVE IN THE CORPUS (wave 7, unit 1).
;;
;; Wave 6's lane C1 collapsed core.vs's seq walkers onto three host rows --
;; -isNodeV / -nodeFirst / -nodeRest (core_host.vs :8457/:8463/:8467, bound as
;; isCons / consFirst / consRest) -- and its own ledger row charged that as
;; mass moved INTO a *_host.vs body: those names were corpus-retired, NOT
;; grounded on the four-part bar, because part (1) was met by a host row and
;; not by .vs. This unit pays that back for the two READ rows and for the lazy
;; predicate: the dispatch is native .vs here.
;;
;; ARM-OFF IS A HARD CONSTRAINT ON THESE BODIES, and it is what shaped them.
;; The names replaced here sit on the arm-off allowed-bridge roster
;; (core_host.vs mountDispatchFloor :11629-11637) precisely so the .vs carrier
;; walkers keep working when the JS computation arms are disabled -- that is
;; what the phrase whitelisted pure carrier means in the comments above. The
;; first draft of this block REGRESSED the c15/c16 arm census 76 -> 62 (first
;; 8->6, rest 15->8, peek 6->3, nth 6->4), and the cause is worth stating
;; exactly, because the obvious guess is wrong: it is NOT that (identical? ..)
;; or (name ..) compile to bridges. MEASURED -- a second draft removed both
;; and the census still read 62. The mechanism is the FIELD READ. (.-field x)
;; compiles to $.propOrGet, and propOrGet falls back to a keyword get when the
;; field is ABSENT, so every probe of a NON-matching brand (_isChunked on a
;; Cons, _isCons on a LazySeq or a JS array) took that fallback -- and get is
;; one of the leaves the arm-off harness disables, so the walker bounced. A
;; standalone two-pass probe against the harness's own LEAVES list reported
;; BOUNCE get for first|rest|nth over a Cons and first|rest|peek|nth over a
;; LazySeq and a JS array. So every brand read below is a RAW index read:
;; (aget x k) emits x[k] -- no propOrGet, no fallback, no bridge -- and with
;; that the census reads 76/145 with every per-fn row identical to baseline.
;;
;; NO DOUBLE-QUOTE APPEARS IN THIS BLOCK, deliberately, and that is why the
;; field keys are keywords through name rather than string literals. MEASURED:
;; core.vs carries 34 backslash-escaped quotes inside docstrings, so the census
;; instrument (f1-reader-census.mjs stripVs, which blanks \. BEFORE it pairs
;; quotes) sees an ODD quote count -- 761 -- and leaves this file's LAST quote
;; unpaired. Appending ANY quote after it re-pairs that one and BLANKS the
;; whole source region between them. Twice measured: a header comment that
;; quoted the wave-6 ledger dropped one live __vs-consRest and one
;; __vs-consCell site from this lane's own count, and a draft that spelled
;; these keys as string literals blanked SEVEN more sites belonging to other
;; lanes (js/Array.of 7->3, push 6->3). A quote-free block leaves every other
;; name in the census reading exactly what it read before. A quote-balanced
;; stripVs is Lane Z's row; do not reintroduce a quote here without re-running
;; the census and diffing every owner line.
;;
;; WHY __vs-consRest AND __vs-consCell ARE NOT IN THIS UNIT, with the exact
;; failing condition rather than a label: -nodeRest's CHUNKED arm mints a
;; fresh chunked node (mkChunked) and the corpus has no mint for one. The one
;; bridged spelling that reaches a mint, __vs-chunkCons, is NOT usable --
;; MEASURED on this tree, _shouldRouteToVs of chunk_cons answers true, so the
;; host body routes BACK into vs.core/vs-chunk-cons, whose body calls
;; __vs-chunkCons: an unbounded loop, latent today only because nothing in the
;; tree calls vs-chunk-cons. And __vs-lazyRealize is out for three measured
;; reasons: its native body needs the lazy cell's _val slot, and _val is one
;; of the pair's own h.g callee names sitting at ZERO live sites, so writing
;; (set! (.-_val o) ..) RESURRECTS a name the board counts as ported; routing
;; the write through aset instead raises lane C2's bare aset name from 4 sites
;; to 5; and the emit probe reports that body a Level-A GAP (no module). Its
;; emitter-gap row is Lane Z's. All three names wait on the chunked mint, i.e.
;; on the slab-block seq rep B02-status has carried as OPEN since wave 6.
;;
;; TOTALITY is the shape the host rows were deliberately written in, carried
;; across unchanged: a non-node the caller handed over without a probe (a
;; __vs-seqChain iterator, a slab Ref, undefined) takes the SAME _first field
;; read the host row took, so it answers undefined, never a throw.

;; NO OBJECT GUARD IS NEEDED, because the brand read is a RAW index read. The
;; host rows guard with is-obj-js so a primitive never reaches the field read;
;; here (aget x k) is x[k], which answers undefined for a primitive with no
;; lookup of any kind, and the leading nil test covers null AND undefined (the
;; seeded emit shows (nil? x) as the loose x == null). Same three answers.

;; -isConsV / -isChunkedV / -isLazySeqV: the three brand probes, duck-typed
;; (rule 11 -- no instanceof), value-based, no module state. The host rows
;; spell the brand test (js/Object.is (.-_isCons x) true); = is the same test
;; for a slot that is set to the literal true or absent, and it emits
;; $._valEq, which is inline runtime rather than a disabled-under-arm-off
;; bridge.
(defn vs--c1-cons? [x]
  (if (nil? x) false (= (aget x "_isCons") true)))

(defn vs--c1-chunked? [x]
  (if (nil? x) false (= (aget x "_isChunked") true)))

(defn vs--c1-lazy? [x]
  (if (nil? x) false (= (aget x "_isLazySeq") true)))

;; 2026-09-26 (wave-9-tail FRESH): this fn and vs--c1-node-first keep the PAIR's `(name :_chunk)` spelling. Their
;; `.count` / `.nth` calls keep them on the template's body under THE LINK's DROP_HC rule, so fix13's string-literal
;; respelling reached no artifact; reverted so the source is what the shipped body was compiled from (check-artifact-freshness).
;; -isNodeV: a Cons, or a chunked node whose live chunk still has elements.
;; The chunked arm is the only added behaviour over the pre-collapse row.
(defn vs--c1-node? [x]
  (if (vs--c1-cons? x)
    true
    (if (vs--c1-chunked? x) (> (.count (aget x (name :_chunk))) 0) false)))

;; -nodeFirst: the head of a realized node -- the live chunk's first element
;; for a chunked node, the _first field otherwise.
;; The nil arm is NOT defensive padding: the host row reached the field through
;; $.propOrGet, which answers nil for a nil-or-undefined target, while a RAW
;; index read on nil THROWS. Restoring it keeps the totality the wave-6 rows
;; were deliberately written for -- a non-node answers, it never throws -- for
;; the nil case too, and it is what makes this body substitutable at all 14
;; call sites without auditing each one's own guard.
(defn vs--c1-node-first [c]
  (if (nil? c)
    nil
    (if (vs--c1-chunked? c) (.nth (aget c (name :_chunk)) 0) (aget c (name :_first)))))
;; ---- end wave-7 lane C1 ----

;; ---- wave-8 lane C1 ----
;; THE FIFTEEN *Fallback LEAVES, MADE TOTAL IN THE CORPUS (wave 8, unit 1).
;;
;; Every name below was a `__vs-<x>Fallback` host callee reached from a
;; core.vs dispatch body. The serving bodies were `oset-js runtime
;; <x>Fallback` rows in core_host.vs's `-wcw-install-g4/g5/g6/g7/g8`
;; blocks, and eleven of the fifteen bound the JS leg's OWN public export
;; (`(.-nth vv)` / `(.-first vv)` / `(.-prStr vv)` / `(.-_EQ_ vv)` ... where
;; `vv` is `(.-V hb)`): the fallback WAS the JS leg re-entered whole. Those
;; rows are deleted in this unit.
;;
;; THE SHAPE, per the wave-8 brief 3-C1 unit 1: every arm that is
;; computation over a rep this module can read is NATIVE here -- the slab
;; arms through the dispatch bodies that already own them, and the
;; JS-array / string index-and-tag arms over `aget` / `alength` /
;; `.-length` / `.charAt` / `.slice`, all of which core.vs already reads
;; (`:1650`, `:322`, `:369`, `:3843`, `:1909`). The arms that need a read
;; no in-module rep can serve become the LOUD hostless wall through the
;; existing `-hostless-wall` (`:4861`), never a `-js` seam:
;;   * plain-JS-object key/value enumeration (`Object.keys`/`values`) and
;;     the ILookup +/- ':' probe,
;;   * the deftype BACKING MAP (its offset + an hmKeys/hmVals over it --
;;     `__vs-deftypeGetField` reads ONE field, not the map),
;;   * TransientMap / TransientVector / TransientSet class state,
;;   * the `_jsKeyEq` key-equality the js-map / js-set TAGGED JS-array
;;     reps key and scan through,
;;   * the block-SHA content compare two unlike slab blocks need
;;     (`blockShaBlock`/`sealBlock` over the slab object),
;;   * the JS-heap MINT the vector / hash-set ctors took when an element
;;     is not eve-storable, the `vector`-tagged mint `pop` answers, and
;;     the bounded seq / tagged-array / deftype printers.
;; Each wall names WHO and WHY, so a hostless run reports the missing rep
;; instead of answering wrong.
;;
;; WHY NEW NAMES AND NOT SAME-NAME DEFNS. The same-name pattern
;; (`(defn __vs-<x> ...)`, 135 of them in jit_wasm.vs) does NOT work for
;; this family, MEASURED on this tree: `jit.vs`'s `_emit-ir-pred-lit`
;; carries a row for all fifteen (`jit.vs:2046-2078`,
;; `(= name "vs.core/__vs-countFallback")` -> `$.countFallback(`), and
;; `emit-call` consults it from `cn`, the callee's INTERNED name, which a
;; local defn does not change (`jit.vs:2295-2312`). A same-name defn would
;; therefore be dead on the JS-emit leg while the call site still reached
;; the runtime member -- so deleting the install rows would break that leg.
;; Renaming the call sites removes the head the table keys on: the JS leg
;; emits a plain in-module call to the body below, the wasm leg emits the
;; same call instead of a `u.fN` hostcall, and the install rows are safe to
;; delete. `jit.vs:2046-2078` and `jit/runtime_abi.vs:2001-2184`
;; (`hostcall-read-fallback?` / `hostcall-write-fallback?`) are left in
;; place as now-unreachable rows -- jit.vs is out of scope this wave
;; (brief 1) and reaping them is lane Z2's.
;;
;; TWO CENSUS DISCIPLINES THIS BLOCK IS WRITTEN TO, both re-measured here
;; rather than inherited:
;;   * QUOTES. Wave-7 lane C1's block is quote-free because core.vs then
;;     had an ODD surviving-quote count under the census's `stripVs`.
;;     RE-MEASURED on this tip: 604, EVEN, last surviving quote at line
;;     5369 -- so string literals here re-pair cleanly. Every owner line
;;     was diffed before and after; the numbers are in the ledger row.
;;   * `_type` IS A COUNTED h.g NAME, and it is a BARE one, so the census
;;     attributes the whole 8-site total to ONE module. MEASURED: a first
;;     draft of this block read the tag with `(.-_type x)` five times and
;;     moved the name's attribution from analyzer.vs (4 sites) to core.vs
;;     (9), which took 8 sites OFF lane A2's owner line and put 13 ON this
;;     one. Every tag READ below is therefore `(aget x "_type")` -- a raw
;;     index read, the wave-7 lane C1 brand-probe form, which emits `x[k]`
;;     with no `propOrGet` and no census spelling -- and the one tag WRITE
;;     this family still needs reuses the existing `vs--tag-list` (`:343`)
;;     rather than adding a `(set! (.-_type ...))` site.

;; ── three shared primitives ─────────────────────────────────────────

;; `n.toString(16)` for a byte, native: the JS leg's `hex-js` seam
;; (`(n) => n.toString(16)`) with the same NO-PADDING contract, so the
;; unsupported-type messages stay byte-identical (0xed -> ed, 0x16 -> 16).
;; The nibble table is the one core.vs already indexes at `:3853`.
(defn vs--c1-hex-byte [b]
  (if (< b 16)
    (.charAt "0123456789abcdef" b)
    (let [hi (loop [h 0 r b] (if (>= r 16) (recur (+ h 1) (- r 16)) h))]
      (__vs-strConcat (.charAt "0123456789abcdef" hi)
                      (.charAt "0123456789abcdef" (- b (* hi 16)))))))

;; the two TAGGED-JS-ARRAY families whose membership and keying arms run
;; through the JS `_jsKeyEq` helper. `_isJsMapLike` keys on `_type` in
;; {js-map, sorted-map}; `_isJsSetLike` on {js-set, sorted-set, set}.
(defn vs--c1-jsmap-tagged? [a]
  (let [t (aget a "_type")] (if (= t "js-map") true (= t "sorted-map"))))

(defn vs--c1-jsset-tagged? [a]
  (let [t (aget a "_type")]
    (if (= t "js-set") true (if (= t "sorted-set") true (= t "set")))))

;; ── count ───────────────────────────────────────────────────────────
;; Replaces `__vs-countFallback` at `vs-count`'s forced-non-node tail and
;; at `vs--count-nonslab`'s plain-object arm. Total: nil; every slab
;; type-byte the dispatch body already owns (delegated back to `vs-count`
;; ONLY for those five bytes, so no count-twin site is added and the
;; delegation cannot re-enter -- a Ref with any other byte answers here);
;; the tagged/untagged JS array; the string, with Clojure's keyword and
;; symbol throws. The wall is the plain JS object, the deftype backing map
;; and the transients -- exactly what `vs--count-nonslab`'s own comment
;; names as unportable (`:290-300`).
(defn vs--c1-count-rest [coll]
  (if (nil? coll)
    0
    (if (__vs-isRef coll)
      (let [tb (__vs-typeByte coll)]
        (if (if (= tb 237) true
              (if (= tb 22) true
                (if (= tb 18) true (if (= tb 238) true (= tb 19)))))
          (vs-count coll)
          (-hostless-wall "count"
            "a deftype needs its backing-map offset and an hmCount over it, and a transient needs its class state")))
      (if (js/Array.isArray coll)
        (if (vs--c1-jsmap-tagged? coll) (/ (alength coll) 2) (alength coll))
        (if (= (__vs-jsTypeof coll) "string")
          (let [c0 (__vs-charCode0 coll)]
            (if (= c0 58)
              (throw (js/TypeError. "count: can't apply to keyword"))
              (if (= c0 1)
                (throw (js/TypeError. "count: can't apply to symbol"))
                (.-length coll))))
          (if (= (__vs-jsTypeof coll) "object")
            (-hostless-wall "count"
              "a plain JS object counts through Object.keys, and a transient through its class state")
            (throw (js/TypeError.
                     (__vs-strConcat "count: can't apply to " (__vs-jsTypeof coll))))))))))

;; ── keys / vals ─────────────────────────────────────────────────────
;; `vs--keys-vals-nonslab` (`:366`) already answers nil, the string throw
;; and the non-map slab Ref under 0x40; what reaches the leaf is the JS
;; array, the deftype backing map (type-byte >= 0x40), the plain JS object
;; and the scalars. `col` picks the column exactly as the caller's own
;; helper does: 0 = keys, 1 = vals.
;;
;; MEASURED against the base tree, which is why this is not one flat wall:
;; the JS body answers **nil** for every array whose elements are not
;; `[k v]` pairs (`core_host.vs -keys-eve`: `map(e => Array.isArray(e) ?
;; e[col] : undefined).filter(!== undefined)`, then `length === 0 -> nil`),
;; and that covers the untagged, `list`-tagged, `vector`-tagged and empty
;; arrays -- six of the base-tree comparison rows. Those are native here.
;; What walls is only the arm that would MINT a fresh `list`-tagged JS
;; array: the js-map-tagged even-index column, a real pair extraction, and
;; the plain-object / deftype-backing-map enumeration. Scalars take the JS
;; body's own throw.
(defn vs--c1-keys-vals-heap [coll col who]
  (if (nil? coll)
    nil
    (if (js/Array.isArray coll)
      (if (= (alength coll) 0)
        nil
        (if (vs--c1-jsmap-tagged? coll)
          (-hostless-wall who
            "a js-map-tagged JS array's column is extracted into a freshly minted list-tagged JS array, a JS-heap rep")
          (loop [i 0]
            (if (>= i (alength coll))
              nil
              (let [e (aget coll i)]
                (if (if (js/Array.isArray e)
                      (if (= (__vs-jsTypeof (aget e col)) "undefined") false true)
                      false)
                  (-hostless-wall who
                    "a JS array of pairs extracts its column into a freshly minted list-tagged JS array, a JS-heap rep")
                  (recur (+ i 1))))))))
      (if (= (__vs-jsTypeof coll) "object")
        (-hostless-wall who
          "a plain JS object enumerates through Object.keys/values, and a deftype through its backing-map offset")
        (throw (js/TypeError.
                 (__vs-strConcat "Don't know how to create ISeq from: " (__vs-jsTypeof coll))))))))

(defn vs--c1-keys-heap [coll] (vs--c1-keys-vals-heap coll 0 "keys"))

(defn vs--c1-vals-heap [coll] (vs--c1-keys-vals-heap coll 1 "vals"))

;; ── contains? ───────────────────────────────────────────────────────
;; Reached for every rep outside {0xED, 0x16, 0xEE, 0x12}. Native: nil ->
;; false; a string with a numeric key -> in-range; an untagged JS array
;; with a numeric key -> in-range; every other slab Ref (list 0x13,
;; slab-struct 0x1A, deftype) and every non-Ref -> false, which is the JS
;; body's own answer (`core_host.vs:499-512`). The js-map / js-set tagged
;; arrays wall on `_jsMapFindIdx` / `_jsKeyEq`.
(defn vs--c1-contains-rest [coll k]
  (if (nil? coll)
    false
    (if (= (__vs-jsTypeof coll) "string")
      (if (= (__vs-jsTypeof k) "number")
        (if (>= k 0) (< k (.-length coll)) false)
        false)
      (if (js/Array.isArray coll)
        (if (vs--c1-jsmap-tagged? coll)
          ;; `_jsMapFindIdx >= 0`, native over the even-index key column (see
          ;; `vs--c1-get-rest` for why `=` carries `_jsKeyEq` here).
          (loop [i 0]
            (if (>= i (alength coll))
              false
              (if (= (aget coll i) k) true (recur (+ i 2)))))
          (if (vs--c1-jsset-tagged? coll)
            (loop [i 0]
              (if (>= i (alength coll))
                false
                (if (= (aget coll i) k) true (recur (+ i 1)))))
            (if (= (__vs-jsTypeof k) "number")
              (if (>= k 0) (< k (alength coll)) false)
              false)))
        false))))

;; ── the vector / hash-set non-storable mint ─────────────────────────
;; `__vs-conjSlabArm` answers nil iff some element is not eve-storable;
;; ONLY then did the ctor call its leaf, and the leaf minted a TAGGED JS
;; ARRAY rep to hold the unstorable element. A first draft walled both, and
;; `test/v_z5_falsecold_arm_resurrection_test.mjs:391` — the test that pinned
;; these two arms when they were UN-retired from a false-cold reading —
;; refused it by execution: `vector(fn) threw on the .vs leg: vector:
;; hostless wall …`, its assertion being `every non-storable ctor RETURNS,
;; and returns the right shape`. A MINT the corpus's own pinned contract
;; REQUIRES is not a wall; it is a port that has to mint.
;;
;; The mint is NATIVE, and it costs nothing off-leg. The leaf's non-storable
;; tail is not a slab mint at all — `core_host.vs:4958` is
;; `(tag-js (js-slice1-js items 0) "vector")` and `:4856 -js-set-from-items`
;; is a tagged empty array plus a `-scan-eq`-guarded push loop. Both are a
;; plain-JS-array copy and a `_type` write, which `.vs` already does at
;; `vs--subvec-3` (`:1909`) and `vs--tag-list` (`:343`). A SECOND draft
;; routed them through `__vs-eveVectorRaw` / `__vs-eveHashSetRaw` instead —
;; wrong, and the same test caught it: those runtime rows are bound to the
;; VARIADIC surface exports (`core_surface.vs:167-168`, `[& items]` +
;; `-arr0`), so an array argument arrives as ONE element
;; (`vector(1,fn,3)` answered `@vector len1 [(1 () => 1 3)]` against the JS
;; leg's `len3`). Arity 0 — the empty seed core.vs already passes them — is
;; the only arity where the variadic row and the array-taking body agree.
;; `-wcw-ctor-args` is not reproduced because it is the identity at every
;; one of the seven call sites: `items` is always the `[& items]` rest array
;; or a `(js/Array.of …)` / `(js/Array.)` result. Net cost: ZERO new names
;; and zero new sites off-leg — `__vs-eveVectorRaw` stays 5 and
;; `__vs-eveHashSetRaw` stays 3 (the empty seeds only), while
;; `__vs-vectorFallback` / `__vs-hashSetFallback` leave the board.
;; THE one `_type` stamp in this file. `vs--tag-list` (`:343`) — until now the
;; only tag write core.vs had — delegates to it, so carrying two more tags
;; ("vector", "js-set") adds ZERO `_type` occurrences: the census reads `_type`
;; at 8 sites on core.vs against analyzer.vs's 8 both before and after this
;; unit, and the name stays on analyzer.vs's owner line where it was.
(defn vs--c1-tag [a t] (set! (.-_type a) t) a)

;; first index in `arr` whose element is `_jsKeyEq` to `x`, or -1 — the
;; `-scan-eq` (`core_host.vs:317`) the js-set rep dedupes through. `=` carries
;; `_jsKeyEq` here for the reason spelled out at `vs--c1-get-rest`.
(defn vs--c1-set-idx [arr x]
  (loop [i 0]
    (if (>= i (alength arr))
      -1
      (if (= (aget arr i) x) i (recur (+ i 1))))))

(defn vs--c1-vector-nonstorable [items]
  (vs--c1-tag (.slice items 0) "vector"))

;; `-js-set-from-items` verbatim as a keep-first-occurrence filter: a member is
;; kept iff its own index is the FIRST index equal to it, which is exactly the
;; `(if (-scan-eq out item) out (push out item))` loop's net. `.filter` rather
;; than a push loop because `push` IS a counted name on this owner line and
;; `filter` is not — same result, no site.
(defn vs--c1-hash-set-nonstorable [items]
  (vs--c1-tag (.filter items (fn [x i] (= i (vs--c1-set-idx items x)))) "js-set"))

;; ── merge ───────────────────────────────────────────────────────────
;; `vs-merge` (`:855`) folds natively when the first non-nil arg is a map
;; AND every later arg is map-or-nil; the leaf took every other case. Two
;; families, both from `core_host.vs:3091-3125`:
;;   (a) the first non-nil arg is NOT a map -- a Cons/LazySeq throws
;;       (`Don't know how to merge onto seq`); any other collection is
;;       RETURNED verbatim (the JS body's two arms are identical); a
;;       scalar is returned when it is the only arg and throws otherwise.
;;   (b) the first non-nil arg IS a map but a later arg is not map-or-nil
;;       -- the JS body conjes that arg onto a transient seeded from the
;;       map. The HAMT seed is `vs-merge`'s own (an ArrayMap arg must still
;;       yield 0xED); a 2+-element slab vector conjes natively through
;;       `-c2-assoc3`/`-c2-nth3`, so no read twin gains a site; a
;;       `map-entry`/`vector` TAGGED JS array is the JS-heap rep and walls;
;;       a short vector and every other rep take the JS body's own throws.
;; The ONE site this unit adds anywhere is the `__vs-eveHamtEmpty` seed
;; here (C2's name, 6 -> 7); it leaves the board with C2's unit 4.
(defn vs--c1-merge-nonmap [maps]
  (let [n (alength maps)
        fi (loop [i 0] (if (= i n) n (if (nil? (aget maps i)) (recur (+ i 1)) i)))]
    (if (= fi n)
      nil
      (let [m0 (aget maps fi)]
        (if (vs--map-arg? m0)
          (loop [i fi acc (__vs-eveHamtEmpty)]
            (if (= i n)
              acc
              (let [m (aget maps i)]
                (if (nil? m)
                  (recur (+ i 1) acc)
                  (if (vs--map-arg? m)
                    (recur (+ i 1) (vs--map-entries-into acc m))
                    ;; the later-arg throws are `-merge-step`'s, NOT `merge`'s
                    ;; own -- read verbatim off `core_host.vs:-merge-step` and
                    ;; `-conj-short-vec-throw`, which is why they differ from
                    ;; case (a)'s messages below.
                    (if (vs--consish? m)
                      (throw (js/Error. "Don't know how to conj seq onto a map"))
                      (if (js/Array.isArray m)
                        ;; `-merge-step`'s two tagged-array arms: a `map-entry`
                        ;; of length 2, and a `vector` tag (short -> throw).
                        ;; Reading `m[0]`/`m[1]` and assoc-ing is computation,
                        ;; not a mint, so neither arm walls.
                        (let [tg (aget m "_type")]
                          (if (= tg "map-entry")
                            (if (= (alength m) 2)
                              (recur (+ i 1) (-c2-assoc3 acc (aget m 0) (aget m 1)))
                              (throw (js/Error. "Don't know how to conj object onto a map")))
                            (if (= tg "vector")
                              (if (< (alength m) 2)
                                (throw (js/Error. "Can't conj vector with <2 elements onto map"))
                                (recur (+ i 1) (-c2-assoc3 acc (aget m 0) (aget m 1))))
                              (throw (js/Error. "Don't know how to conj object onto a map")))))
                        (if (= (__vs-typeByte m) 18)
                          (if (< (vs-count m) 2)
                            (throw (js/Error. "Can't conj vector with <2 elements onto map"))
                            (recur (+ i 1)
                                   (-c2-assoc3 acc (-c2-nth3 m 0 nil) (-c2-nth3 m 1 nil))))
                          (if (__vs-isRef m)
                            (throw (js/Error. "Don't know how to conj non-map-entry onto a map"))
                            (throw (js/Error.
                                     (__vs-strConcat (__vs-strConcat "Don't know how to conj " (__vs-jsTypeof m))
                                                     " onto a map"))))))))))))
          (if (vs--consish? m0)
            (throw (js/Error. "Don't know how to merge onto seq"))
            (if (if (__vs-isRef m0) true (js/Array.isArray m0))
              m0
              (if (= n (+ fi 1))
                m0
                (throw (js/TypeError.
                         (__vs-strConcat "Don't know how to merge onto " (__vs-jsTypeof m0))))))))))))

;; ── nth ─────────────────────────────────────────────────────────────
;; `vs--c1-nth-oob` is the JS `-nth-fallback` throw arm
;; (`core_host.vs:523`, the `throw-nth-oob-js` seam): both carrier and
;; list call sites only reach it with `not-found` nil, which is the throw.
(defn vs--c1-nth-oob [idx]
  (throw (js/RangeError. (__vs-strConcat "nth: index out of bounds: " idx))))

;; the whole `nth`, for the bare-name member `-c2-nth2` and for
;; `-c2-nth3`'s non-vec non-list tail. The two slab arms delegate back to
;; `-c2-nth3` ONLY for type-bytes 0x12/0x13, which that body answers
;; without re-entering here; `vs--nth-carrier` and `vs--nth-list` reach
;; only `vs--c1-nth-oob`. So no read twin gains a site and there is no
;; cycle.
(defn vs--c1-nth-total [coll idx not-found]
  (if (if (nil? idx) true (if (= (__vs-jsTypeof idx) "number") false true))
    (throw (js/TypeError. (__vs-strConcat "nth: index must be a number, got " (__vs-jsTypeof idx))))
    ;; the JS `-nf-undef` shape: a nil coll answers nil when no not-found was
    ;; supplied, the not-found otherwise (`(nth nil 0)` -> nil, MEASURED).
    (if (nil? coll)
      (if (nil? not-found) nil not-found)
      (if (vs--consish? coll)
        (vs--nth-carrier coll idx not-found)
        (let [t (__vs-jsTypeof coll)
              arr? (js/Array.isArray coll)]
          (if (if arr? true (= t "string"))
            (let [c (if arr? (alength coll) (.-length coll))]
              (if (if (< idx 0) true (>= idx c))
                (if (nil? not-found) (vs--c1-nth-oob idx) not-found)
                (if arr? (aget coll idx) (.charAt coll idx))))
            (if (__vs-isRef coll)
              (let [tb (__vs-typeByte coll)]
                (if (if (= tb 18) true (= tb 19))
                  (-c2-nth3 coll idx not-found)
                  (if (nil? not-found)
                    (throw (js/TypeError.
                             (__vs-strConcat "nth: unsupported collection type 0x" (vs--c1-hex-byte tb))))
                    not-found)))
              (if (nil? not-found)
                (throw (js/TypeError. (__vs-strConcat "nth: can't apply to " t)))
                not-found))))))))

;; ── rest ────────────────────────────────────────────────────────────
;; Clojure `rest` is possibly-empty-never-nil; the JS leg answered that
;; with `empty-list-js` = `(() => { const e = []; e._type = 'list'; return e; })`.
;; The same value, minted natively. `(js/Array.of)` and NOT `(js/Array.)`:
;; MEASURED, the bare ctor compiles to `$.slabArray()` -- a slab-backed
;; PROXY whose property set is trapped, so `(vs--tag-list (js/Array.))`
;; died with `'set' on proxy: trap returned falsish for property '_type'`
;; on twelve base-tree comparison rows. `(js/Array.of)` compiles to
;; `Array.of()`, the plain array `-c2-vector1/2/4` already mint. The
;; `_type` stamp is the existing `vs--tag-list` (`:343`) -- the one tag
;; WRITE this family needs, at a site that already existed. This is the
;; SECOND (and last) site this unit adds anywhere: `js/Array.of` 11 -> 12,
;; C2's accumulator name, which leaves the board with C2's unit 2. The
;; tagged JS array is itself a JS-heap rep; replacing it is the kernel lazy
;; family's empty seq -- a rep decision for this lane's unit 3, not one to
;; smuggle in here.
(defn vs--c1-rest-empty [coll]
  ;; and the never-nil contract is NOT unconditional -- MEASURED, six base-tree
  ;; rows. `core_host.vs`'s own comment on the JS body's tail says it verbatim:
  ;; "the JS body returns NULL for a non-Ref, non-iterable object ... the
  ;; never-nil contract holds only for the seqable reps above it". So a string,
  ;; a JS array, a slab Ref and a seq carrier answer the empty seq; a number, a
  ;; boolean, a bigint, a function, a ratio and a plain JS object answer nil.
  ;; ONE mint site, not one per arm: a first draft spelled the ctor in all five
  ;; branches and the census read `js/Array.of` 11 -> 16. The seqable test is
  ;; hoisted so the whole body carries a single `(js/Array.of)`.
  (if (if (nil? coll)
        true
        (if (js/Array.isArray coll)
          true
          (if (= (__vs-jsTypeof coll) "string")
            true
            (if (__vs-isRef coll) true (vs--consish? coll)))))
    (vs--tag-list (js/Array.of))
    nil))

;; ── peek ────────────────────────────────────────────────────────────
;; Reached for every rep outside {0x12, 0x13} once `vs-peek` has thrown
;; for the carriers. Every arm of `core_host.vs:359-389` is native here:
;; the tagged JS arrays (js-map / set-shaped throw, `list` head,
;; everything else last element), the unsupported slab type-byte throw,
;; and the unsupported-typeof throw. No arm needs a JS-heap read.
(defn vs--c1-peek-rest [coll]
  (if (nil? coll)
    nil
    (if (js/Array.isArray coll)
      (let [tag (aget coll "_type")
            c (alength coll)]
        (if (if (vs--c1-jsmap-tagged? coll) true (vs--c1-jsset-tagged? coll))
          (throw (js/Error. (__vs-strConcat "peek: unsupported on "
                                            (if (nil? tag) "collection" tag))))
          (if (= tag "list")
            (if (= c 0) nil (aget coll 0))
            (if (= c 0) nil (aget coll (- c 1))))))
      (if (__vs-isRef coll)
        (throw (js/Error. (__vs-strConcat "peek: unsupported collection type 0x"
                                          (vs--c1-hex-byte (__vs-typeByte coll)))))
        (throw (js/Error. (__vs-strConcat "peek: unsupported on " (__vs-jsTypeof coll))))))))

;; ── pop ─────────────────────────────────────────────────────────────
;; Same reachable set as peek. The empty-collection throws, the `list`
;; drop-head (re-tagged through the existing `vs--tag-list`), the untagged
;; drop-last, the unsupported slab type-byte throw and the
;; unsupported-typeof throw are all native (`.slice` is core.vs's own
;; subvec form at `:1909`). The one arm that walls is the
;; `vector`/`map-entry` tagged array: its answer is a freshly MINTED
;; `vector`-tagged JS array, a JS-heap rep with no in-module value.
(defn vs--c1-pop-rest [coll]
  (if (nil? coll)
    nil
    (if (js/Array.isArray coll)
      (let [tag (aget coll "_type")
            c (alength coll)]
        (if (= tag "list")
          (if (= c 0)
            (throw (js/Error. "Can't pop empty list"))
            (vs--tag-list (.slice coll 1)))
          (if (if (= tag "vector") true (= tag "map-entry"))
            (if (= c 0)
              (throw (js/Error. "Can't pop empty vector"))
              (-hostless-wall "pop"
                "a vector / map-entry tagged JS array pops into a freshly minted vector-tagged JS array, a JS-heap rep"))
            (if (= c 0)
              (throw (js/Error. "Can't pop empty collection"))
              (.slice coll 0 -1)))))
      (if (__vs-isRef coll)
        (throw (js/Error. (__vs-strConcat "pop: unsupported collection type 0x"
                                          (vs--c1-hex-byte (__vs-typeByte coll)))))
        (throw (js/Error. (__vs-strConcat "pop: unsupported on " (__vs-jsTypeof coll))))))))

;; ── first ───────────────────────────────────────────────────────────
;; `vs-first`'s own comment names the reachable set: only string and
;; js-array reps fell to the leaf. Both are native here (the string's
;; keyword throw and the not-seqable scalar throws included, per
;; `core_host.vs:637-660`). A slab Ref the caller did not dispatch answers
;; nil, which is the JS body's `undefined` tail. What is left -- the
;; js-map-tagged head (a map-entry MINT) and a host iterable's `.next()`
;; -- walls.
(defn vs--c1-first-rest [coll]
  (if (nil? coll)
    js/undefined
    (let [t (__vs-jsTypeof coll)]
      (if (if (= t "number") true (if (= t "boolean") true (= t "bigint")))
        (throw (js/TypeError. (__vs-strConcat "first: not seqable: " t)))
        (if (= t "string")
          (if (if (> (.-length coll) 0) (= (__vs-charCode0 coll) 58) false)
            (throw (js/TypeError. "first: not seqable: keyword"))
            (if (= (.-length coll) 0) js/undefined (.charAt coll 0)))
          (if (js/Array.isArray coll)
            (if (vs--c1-jsmap-tagged? coll)
              (-hostless-wall "first" "a js-map-tagged JS array answers a minted map-entry, a JS-heap rep")
              (if (= (alength coll) 0) js/undefined (aget coll 0)))
            ;; every remaining rep -- a slab Ref the caller did not dispatch, a
            ;; plain JS object, a ratio, a function -- answers `js/undefined`,
            ;; the JS body's `(undef-js)` tail, MEASURED identical on the base
            ;; tree for all four. The ONE input this arm cannot answer is a host
            ;; ITERABLE, whose head the JS body reads with one `.next()`;
            ;; `vs-first`'s own comment records that only string and js-array
            ;; reps reach this leaf from the corpus, so no corpus value takes
            ;; that path.
            js/undefined))))))

;; ── pr-str ──────────────────────────────────────────────────────────
;; `vs--pr-scalar` reached the leaf twice: for a MARKER-STRING symbol
;; (first char code 1) and for every non-nil non-number non-boolean
;; non-string value. `vs-pr-str` reached it once more, for a Ref whose
;; type-byte is none of {0x12, 0xED, 0x16, 0xEE, 0x13}.
;;
;; The symbol print is `core_host.vs`'s `-pr-string` marker arm, native:
;; strip the 0x01 prefix, and when a 0x00 separator follows, print
;; `ns/name`. The separator scan is a charCodeAt loop rather than
;; `.indexOf` so no new method spelling enters the census; a bare 0x01
;; takes the JSON-escape tail, exactly as `-pr-string`'s length guard
;; does.
(defn vs--c1-pr-str-symbol [x]
  (let [n (.-length x)]
    (if (> n 1)
      (let [sep (loop [i 1] (if (>= i n) -1 (if (= (.charCodeAt x i) 0) i (recur (+ i 1)))))]
        (if (= sep -1)
          (.slice x 1)
          (__vs-strConcat (__vs-strConcat (.slice x 1 sep) "/") (.slice x (+ sep 1)))))
      (vs-json-escape-str x))))

;; the non-scalar tail. An exact rational prints `n/d` natively (the JS
;; body's first arm) and a function or bigint answers `String(x)`, which
;; is the JS body's own tail. The rest need a printer over a rep this
;; module cannot read: the bounded 100-element seq printer for a
;; Cons/LazySeq, the tagged-JS-array printer, the keyword OBJECT rep, a
;; BigDecimal's `toString`, and the deftype printer.
;; THE BOUNDED SEQ PRINTER (`core_host.vs -pr-cons-loop`), native. MEASURED:
;; walling the Cons/LazySeq arm broke printing of EVERY seq carrier -- eight
;; base-tree rows where `V.rest(<coll>)` returns a carrier came back rendered
;; through count+nth because prStr itself walled. There was never anything
;; unportable here: the JS body walks `_toSeq`/`_first`/`_rest`, which is
;; core.vs's own `vs--carrier-head` / `vs--c1-node-first` / `vs--carrier-rest1`
;; (so `__vs-consRest` gains NO site -- `vs--carrier-rest1` already holds it),
;; joins with a space inside parens, and appends `...` when the 100-element
;; bound runs out.
(defn vs--c1-pr-cons [x]
  (loop [cur (vs--carrier-head x) limit 100 acc "" n 0]
    (if (if (nil? cur) true (if (vs--c1-node? cur) false true))
      (__vs-strConcat "(" (__vs-strConcat acc ")"))
      (if (> limit 0)
        (let [piece (vs-pr-str (vs--c1-node-first cur))]
          (recur (vs--carrier-head (vs--carrier-rest1 cur))
                 (- limit 1)
                 (if (= n 0) piece (__vs-strConcat (__vs-strConcat acc " ") piece))
                 (+ n 1)))
        (__vs-strConcat "("
          (__vs-strConcat (if (= n 0) "..." (__vs-strConcat acc " ...")) ")"))))))

;; the js-map pair body (`-pr-js-map-pairs`): `k v` per pair, `, ` between.
(defn vs--c1-pr-jsmap-pairs [arr]
  (loop [i 0 acc "" n 0]
    (if (>= i (alength arr))
      acc
      (let [pair (__vs-strConcat (__vs-strConcat (vs-pr-str (aget arr i)) " ")
                                 (vs-pr-str (aget arr (+ i 1))))]
        (recur (+ i 2)
               (if (= n 0) pair (__vs-strConcat (__vs-strConcat acc ", ") pair))
               (+ n 1))))))

;; THE TAGGED-JS-ARRAY PRINTER (`core_host.vs -pr-array`), native -- also not a
;; wall once read: it is a per-element walk plus a join, and `vs--pr-elems`
;; (`core.vs:3820`) already IS that walk over `aget`/`alength`.
(defn vs--c1-pr-array [x]
  (let [tag (aget x "_type")]
    (if (if (= tag "vector") true (= tag "map-entry"))
      (__vs-strConcat "[" (__vs-strConcat (vs--pr-elems x " ") "]"))
      (if (= tag "list")
        (__vs-strConcat "(" (__vs-strConcat (vs--pr-elems x " ") ")"))
        (if (vs--c1-jsmap-tagged? x)
          (__vs-strConcat "{" (__vs-strConcat (vs--c1-pr-jsmap-pairs x) "}"))
          (if (vs--c1-jsset-tagged? x)
            (__vs-strConcat "#{" (__vs-strConcat (vs--pr-elems x " ") "}"))
            (__vs-strConcat "(" (__vs-strConcat (vs--pr-elems x " ") ")"))))))))

(defn vs--c1-pr-str-rest [x]
  (let [t (__vs-jsTypeof x)]
    (if (if (= t "function") true (= t "bigint"))
      (__vs-strConcat "" x)
      (if (= (aget x "__vsRatio") true)
        (__vs-strConcat (__vs-strConcat (__vs-strConcat "" (aget x "n")) "/")
                        (__vs-strConcat "" (aget x "d")))
        (if (= (aget x "__vsBigdec") true)
          (-hostless-wall "pr-str" "a BigDecimal prints through its host toString")
          (if (= (aget x "_type") "keyword")
            ;; the ONE wall here that is not a mint or a host enumeration, and
            ;; the reason is the census, stated plainly: the JS arm reads
            ;; `.-ns` and `.-name`, and both are BARE h.g names the instrument
            ;; attributes to a single module -- `ns` sits on lane A2's owner
            ;; line at 15 sites. Porting two reads would move another lane's
            ;; number for no port, which is the same trap `_type` set in this
            ;; block's first draft. It closes when A2's family A lands.
            (-hostless-wall "pr-str" "a keyword-OBJECT rep prints from its ns / name fields (see the block note: porting the two reads would move lane A2's owner line)")
            (if (vs--consish? x)
              (vs--c1-pr-cons x)
              (if (js/Array.isArray x)
                (vs--c1-pr-array x)
                (if (__vs-isRef x)
                  ;; `-pr-ref`'s own tail for a Ref whose type byte is none of
                  ;; the five collections -- a deftype, a slab-struct, a typed
                  ;; array, an atom -- is `#<Ref <off>>`, a field read and a
                  ;; concat. Ported by the same line the printers above were:
                  ;; a read is never a wall. It costs ONE site on `off`, an
                  ;; h.g name this lane already owns and which unit 2 files as
                  ;; BLOCKED (it dies with the Node leg), and it buys back
                  ;; printing for every non-collection Ref.
                  (__vs-strConcat (__vs-strConcat "#<Ref " (.-off x)) ">")
                  ;; the JS body's own tail for every other non-Ref value is
                  ;; `string-coerce-js x` = String(x) -- native, not a wall.
                  ;; MEASURED: a plain JS object answers [object Object] on
                  ;; both trees.
                  (__vs-strConcat "" x))))))))))

;; ── = ───────────────────────────────────────────────────────────────
;; `vs-equal` reached the leaf twice. When BOTH sides are Refs and neither
;; is a matched map / set / seq, the JS `_EQ_` compares slab offsets and
;; then the two blocks' SHA (`core_host.vs:7292-7302`): the offset compare
;; is `vs-identical?` (`:4131`, already native) and the SHA compare has no
;; in-module read. (`off` gains ONE site in this block, in the Ref printer
;; above, not here -- see its note.) When neither side is a Ref the JS body's tail is
;; `a === b`, which `__vs-eqStrict` already answered false for at the top
;; of `vs-equal` -- so a Cons/LazySeq pair is FALSE, natively, with no
;; leaf at all.
(defn vs--c1-equal-rest [a b]
  (if (if (__vs-isRef a) (__vs-isRef b) false)
    (if (vs-identical? a b)
      true
      (-hostless-wall "="
        "two unlike slab blocks (deftype / typed array / atom) compare by block SHA, which has no in-module read"))
    false))

;; ── get ─────────────────────────────────────────────────────────────
;; Reached for every rep outside {0xED, 0x16, 0x12, 0xEE, 0x1A}. Native
;; (from `core_host.vs:2146-2237`): nil and every not-found miss answer
;; `not-found`; a string with an in-range numeric key answers its char; an
;; untagged JS array with an in-range numeric key answers its element; a
;; slab Ref the caller did not dispatch and every non-Ref scalar answer
;; `not-found`. The walls are the js-map / js-set tagged arrays (JS
;; `_jsMapFindIdx` / `_jsKeyEq`), the plain-object ILookup probe (exact
;; key, then +/- ':'), the TransientMap root, and the deftype getter.
(defn vs--c1-get-rest [coll k not-found]
  (if (nil? coll)
    not-found
    (let [t (__vs-jsTypeof coll)]
      (if (= t "string")
        (if (if (= (__vs-jsTypeof k) "number")
              (if (>= k 0) (< k (.-length coll)) false)
              false)
          (.charAt coll k)
          not-found)
        (if (js/Array.isArray coll)
          (if (vs--c1-jsmap-tagged? coll)
            ;; the js-map column scan (`_jsMapFindIdx`): even indices are keys,
            ;; the value is the next slot. `_jsKeyEq` is `===` for every string
            ;; / number / boolean key (`core_host.vs:6171-6186` -- after its
            ;; `===` test, two same-typed scalars answer FALSE), so `=` carries
            ;; it; only a keyword-OBJECT key needs more, and that rep is the
            ;; keyword-object wall this block already names under pr-str.
            (loop [i 0]
              (if (>= i (alength coll))
                not-found
                (if (= (aget coll i) k) (aget coll (+ i 1)) (recur (+ i 2)))))
            (if (vs--c1-jsset-tagged? coll)
              (loop [i 0]
                (if (>= i (alength coll))
                  not-found
                  (if (= (aget coll i) k) k (recur (+ i 1)))))
              (if (if (= (__vs-jsTypeof k) "number")
                    (if (>= k 0) (< k (alength coll)) false)
                    false)
                (aget coll k)
                not-found)))
          (if (__vs-isRef coll)
            (if (>= (__vs-typeByte coll) 64)
              (-hostless-wall "get" "a deftype instance reads through its type descriptor and backing-map offset")
              not-found)
            (if (= t "object")
              ;; THE ILOOKUP PROBE, and it is NOT a wall -- MEASURED the hard
              ;; way. A first draft walled it, and the `core_host` regen refused
              ;; its own warm-up window with `get: hostless wall - a plain JS
              ;; object reads through the ILookup exact-then-colon probe`
              ;; (`gen-ir-boot-artifact` FAILING FORM #1 at core_host.vs:27):
              ;; the COMPILER itself reads plain JS objects through `get`, so
              ;; this arm is load-bearing in this very tree. It is also plainly
              ;; portable -- every read the JS body makes is `coll[key]`, i.e.
              ;; `(aget coll k)`, a raw index read, NOT the `Object.keys`
              ;; enumeration that `count` / `keys` / `vals` need over the same
              ;; rep (core.vs:326-334 records those as the staged
              ;; `js/Object.keys` owner design, and they stay walled). Exact key
              ;; first, then the +/- ':' keyword spelling, per
              ;; `core_host.vs:2181-2196`.
              (let [v (aget coll k)]
                (if (= (__vs-jsTypeof v) "undefined")
                  (if (= (__vs-jsTypeof k) "string")
                    (if (= (__vs-charCode0 k) 58)
                      (let [v2 (aget coll (.slice k 1))]
                        (if (= (__vs-jsTypeof v2) "undefined") not-found v2))
                      (let [v3 (aget coll (__vs-strConcat ":" k))]
                        (if (= (__vs-jsTypeof v3) "undefined") not-found v3)))
                    not-found)
                  v))
              not-found)))))))
;; ---- end wave-8 lane C1 ----

;; ── THE F1 RETIREMENT — THE PROGRAM RUNTIME'S OWN BODIES (w10 lane 1, 2026-09-27) ────────────────────────────
;; CLOSING §5, FOUR RULINGS 2026-09-24 (1): "Scaffolding, retire all." Every program-runtime.wat row a linked
;; PROGRAM resolved by name (`program/prog:S`) retires to a body here, named `prog--<S'>`: S' is S with every '/'
;; spelled "--" and every '.' spelled '-', and a row's arity spelling `S/<n>` is `prog--<S'>--<n>` (boot.wat, THE F1
;; RETIREMENT: a program link resolves a retired row to this member at exactly the row's arity; THE LINK's own pair
;; link takes the def by the same name). The bodies carry the rows' algorithms; the value representation (the
;; number boxes, the seq view, the builders, the kernel collections) is reached through program-runtime.wat's
;; `__vs-rt-*` boundary rows — representation, never a retired row's algorithm. Program semantics throughout: a
;; number operand reads as the rows read it (`__vs-rt-num`: nil is 0, a non-number traps) and a number result is
;; an INT32 when integral and in range, else a FLOAT64 (the rows' $pnum — the emitter's own arithmetic answers the
;; same). A loud wall stays loud: where a row trapped, the body traps (`__vs-rt-trap`).

;; numbers — the rows `inc` `dec` `+` `-` `*` `max` `min` `mod` `rem` `quot` `int` `long` and the predicates
;; `zero?` `pos?` `neg?` (+ the pre-pass spellings `vs--zero?` `vs--pos?` `vs--neg?`) `odd?` `even?`
(defn prog--inc [x] (+ (__vs-rt-num x) 1))
(defn prog--dec [x] (- (__vs-rt-num x) 1))
(defn prog--identity [x] x)
(defn prog--zero? [x] (if (= (__vs-rt-num x) 0) true false))
(defn prog--pos? [x] (if (> (__vs-rt-num x) 0) true false))
(defn prog--neg? [x] (if (< (__vs-rt-num x) 0) true false))
(defn prog--vs--zero? [x] (prog--zero? x))
(defn prog--vs--pos? [x] (prog--pos? x))
(defn prog--vs--neg? [x] (prog--neg? x))
(defn prog--+--0 [] 0)
(defn prog--+--1 [a] a)
(defn prog--+--2 [a b] (+ (__vs-rt-num a) (__vs-rt-num b)))
(defn prog--*--0 [] 1)
(defn prog--*--1 [a] a)
(defn prog--*--2 [a b] (* (__vs-rt-num a) (__vs-rt-num b)))
(defn prog-----1 [a] (- (__vs-rt-num a)))
(defn prog-----2 [a b] (- (__vs-rt-num a) (__vs-rt-num b)))
(defn prog--max--2 [a b] (if (>= (__vs-rt-num a) (__vs-rt-num b)) a b))
(defn prog--min--2 [a b] (if (<= (__vs-rt-num a) (__vs-rt-num b)) a b))
;; odd? / even? read the low bit of the integral value: exact in f64 for every integral double (past 2^53 every
;; double is even, as its i64 is)
(defn prog--odd? [x]
  (let [n (__vs-rt-int x)]
    (if (= n (* 2 (__vs-rt-trunc-div n 2))) false true)))
(defn prog--even? [x]
  (let [n (__vs-rt-int x)]
    (if (= n (* 2 (__vs-rt-trunc-div n 2))) true false)))
;; mod floors (its sign is the divisor's), rem and quot truncate; a zero divisor traps (Clojure throws
;; ArithmeticException)
(defn prog--mod--2 [a b]
  (let [n (__vs-rt-num a) d (__vs-rt-num b)]
    (if (= d 0) (__vs-rt-trap) (- n (* d (__vs-rt-floor-div n d))))))
(defn prog--rem--2 [a b]
  (let [n (__vs-rt-num a) d (__vs-rt-num b)]
    (if (= d 0) (__vs-rt-trap) (- n (* d (__vs-rt-trunc-div n d))))))
(defn prog--quot--2 [a b]
  (let [d (__vs-rt-num b)]
    (if (= d 0) (__vs-rt-trap) (__vs-rt-trunc-div (__vs-rt-num a) d))))
;; int / long: Clojure's coercion of a number, truncated toward zero
(defn prog--int--1 [x] (__vs-rt-trunc x))
(defn prog--long--1 [x] (__vs-rt-trunc x))

;; the SEQ CORE — the rows `seq` `first` `rest` `next` `cons` `conj` `take` `drop` `nth` `last` `butlast`
;; `empty?` `peek` `pop`, and `nnext` (w2: promised by core_vars.vs's roster, served by no row — `(nnext x)` is
;; `(next (next x))`). Over the program's value representation: nil; a kernel VEC / LIST; a builder (a SEQ view
;; when marked); a map / set by its items (`__vs-rt-items`); core.vs's delayed carrier (`lazy-seq*`, above) and its
;; CONS cells, forced ONE step at a time (`__vs-rt-lzv`) so an infinite seq costs what is read.
(defn prog--seq [c0]
  (if (__vs-rt-nil? c0)
    (__vs-rt-nil)
    (let [c (if (__vs-rt-lazy? c0) (__vs-rt-lzv c0) c0)]
      (if (__vs-rt-nil? c)
        (__vs-rt-nil)
        (if (__vs-rt-cell? c)
          c
          (let [it (__vs-rt-items c)
                k (__vs-rt-seqkind it)]
            (if (= k 0)
              (__vs-rt-trap)
              (if (= (__vs-rt-seqn it k) 0)
                (__vs-rt-nil)
                (if (= k 2) it (__vs-rt-seq-from it k 0))))))))))
(defn prog--first [c0]
  (let [lz (__vs-rt-lazy? c0)
        c (if lz (__vs-rt-lzv c0) c0)]
    (if (if lz (__vs-rt-nil? c) false)
      (__vs-rt-nil)
      (if (if lz (__vs-rt-cell? c) false)
        (__vs-rt-cell-first c)
        (if (__vs-rt-map? c)
          (let [it (__vs-rt-items c)
                k (__vs-rt-seqkind it)]
            (if (= (__vs-rt-seqn it k) 0) (__vs-rt-nil) (__vs-rt-seqat it k 0)))
          (vs-first c))))))
(defn prog--rest [c0]
  (if (__vs-rt-nil? c0)
    (__vs-rt-list0)
    (let [lz (__vs-rt-lazy? c0)
          c (if lz (__vs-rt-lzv c0) c0)]
      (if (if lz (__vs-rt-nil? c) false)
        (__vs-rt-list0)
        (if (if lz (__vs-rt-cell? c) false)
          (let [r (__vs-rt-cell-rest c)]
            (if (__vs-rt-nil? r) (__vs-rt-list0) r))
          (let [k (__vs-rt-seqkind c)]
            (if (= k 0) (__vs-rt-trap) (__vs-rt-seq-from c k 1))))))))
(defn prog--next [c0]
  (if (__vs-rt-nil? c0)
    (__vs-rt-nil)
    (let [lz (__vs-rt-lazy? c0)
          c (if lz (__vs-rt-lzv c0) c0)]
      (if (if lz (__vs-rt-nil? c) false)
        (__vs-rt-nil)
        (if (if lz (__vs-rt-cell? c) false)
          (prog--seq (__vs-rt-cell-rest c))
          (let [k (__vs-rt-seqkind c)]
            (if (= k 0)
              (__vs-rt-trap)
              (let [n (__vs-rt-seqn c k)]
                (if (< n 2) (__vs-rt-nil) (__vs-rt-seq-from c k 1))))))))))
(defn prog--nnext [x] (prog--next (prog--next x)))
;; out += c's items, in order (a builder; nil adds nothing)
(defn prog-h-cat [out c]
  (if (__vs-rt-nil? c)
    out
    (let [it (__vs-rt-lix (__vs-rt-items c))
          k (__vs-rt-seqkind it)
          m (if (= k 0) 0 (__vs-rt-seqn it k))]
      (loop [i 0]
        (if (< i m)
          (do (__vs-rt-accpush out (__vs-rt-seqat it k i))
              (recur (+ i 1)))
          out)))))
;; cons: onto a delayed seq core.vs's cell (the tail unforced); onto nil or a seqable a kernel LIST with x in
;; front (a list shares its tail); a value the list cannot hold inline makes x and c's items a builder SEQ
(defn prog--cons [x c]
  (if (__vs-rt-lazy? c)
    (vs-cons x c)
    (let [r (if (__vs-rt-nil? c)
              (__vs-rt-lconj (__vs-rt-list0) x)
              (let [k (__vs-rt-seqkind c)]
                (if (= k 0)
                  (__vs-rt-trap)
                  (let [r0 (if (= k 2) c (__vs-rt-seq-from-raw c k 0))]
                    (if (= (__vs-rt-seqkind r0) 2) (__vs-rt-lconj r0 x) (__vs-rt-nil))))))]
      (if (nil? r)
        (__vs-rt-seq-from (prog-h-cat (__vs-rt-accpush (__vs-rt-accnew) x) c) 3 0)
        r))))
;; conj, PERSISTENT: a kernel VEC appends, a kernel LIST (and nil, and a seq view as its list) prepends, a SET
;; takes the member under its canonical key, a MAP takes a [k v] vector's entry; a delayed seq prepends
;; unforced (Clojure's conj onto a seq). Anything else walls.
(defn prog--conj [c0 x]
  (if (__vs-rt-lazy? c0)
    (vs-cons x c0)
    (let [c (if (__vs-rt-seqview? c0) (__vs-rt-seq-from-raw c0 3 0) c0)]
      (if (__vs-rt-nil? c)
        (let [r (__vs-rt-lconj (__vs-rt-list0) x)] (if (nil? r) (__vs-rt-trap) r))
        (if (__vs-rt-kroot? c)
          (let [t (__vs-rt-ktag c)]
            (if (= t 18)
              (__vs-rt-vconj c x)
              (if (= t 19)
                (let [r (__vs-rt-lconj c x)] (if (nil? r) (__vs-rt-trap) r))
                (if (= t 237)
                  (if (__vs-rt-set? c)
                    (__vs-rt-set-assoc c x)
                    (if (= (__vs-rt-seqkind x) 1)
                      (__vs-rt-map-assoc c (__vs-rt-seqat x 1 0) (__vs-rt-seqat x 1 1))
                      (__vs-rt-trap)))
                  (__vs-rt-trap)))))
          (__vs-rt-trap))))))
(defn prog--conj--3 [c x y] (prog--conj (prog--conj c x) y))
(defn prog--conj--4 [c x y z] (prog--conj (prog--conj (prog--conj c x) y) z))
;; take / drop: the first n items / the rest, as a SEQ; a delayed seq walks n steps — take gathers them
;; (nothing past them forced), drop answers the rest UNFORCED (() when the seq ends first). The steps count UP
;; from 0 (i, an INT32 loop variable): counting n down from its box made a FLOAT-box loop variable, a fresh box
;; per step past 4,095 where the rows counted raw
(defn prog-h-lztake [x0 n0]
  (let [b (__vs-rt-accnew)]
    (loop [x x0 i 0]
      (if (>= i n0)
        (__vs-rt-nil)
        (let [s (__vs-rt-lzv x)]
          (if (__vs-rt-nil? s)
            (__vs-rt-nil)
            (if (__vs-rt-cell? s)
              (do (__vs-rt-accpush b (__vs-rt-cell-first s))
                  (recur (__vs-rt-cell-rest s) (+ i 1)))
              (prog-h-cat b (prog-h-takedrop (- n0 i) s false)))))))
    (__vs-rt-seq-from b 3 0)))
(defn prog-h-lzdrop [x0 n0]
  (loop [x x0 i 0]
    (if (>= i n0)
      x
      (let [s (__vs-rt-lzv x)]
        (if (__vs-rt-nil? s)
          (__vs-rt-nil)
          (if (__vs-rt-cell? s)
            (recur (__vs-rt-cell-rest s) (+ i 1))
            (prog-h-takedrop (- n0 i) s true)))))))
(defn prog-h-takedrop [nn c drop?]
  (let [n (__vs-rt-idx nn)]
    (if (__vs-rt-lazy? c)
      (if drop?
        (let [o (prog-h-lzdrop c n)] (if (__vs-rt-nil? o) (__vs-rt-list0) o))
        (prog-h-lztake c n))
      (let [o (__vs-rt-accnew)
            it (__vs-rt-lix (__vs-rt-items c))
            k (__vs-rt-seqkind it)
            m (if (= k 0) 0 (__vs-rt-seqn it k))]
        (loop [i 0]
          (if (< i m)
            (do (if (if (< i n) (not drop?) drop?) (__vs-rt-accpush o (__vs-rt-seqat it k i)) (__vs-rt-nil))
                (recur (+ i 1)))
            (__vs-rt-nil)))
        (__vs-rt-seq-from o 3 0)))))
(defn prog--take--2 [n c] (prog-h-takedrop n c false))
(defn prog--drop--2 [n c] (prog-h-takedrop n c true))
;; nth with not-found: nil -> not-found; a vector / list / builder by index, out of range -> not-found; a delayed
;; seq walked j steps, each forced once; anything else core's total path (vs--c1-nth-total) with the not-found
(defn prog-h-lznth [x j d]
  (if (< j 0)
    d
    (let [s (prog--seq (prog-h-lzdrop x j))]
      (if (__vs-rt-nil? s) d (prog--first s)))))
(defn prog--nth--3 [c i d]
  (if (__vs-rt-nil? c)
    d
    (if (__vs-rt-lazy? c)
      (prog-h-lznth c (__vs-rt-idx i) d)
      (let [k (__vs-rt-seqkind c)]
        (if (= k 0)
          (vs--c1-nth-total c i d)
          (let [j (__vs-rt-idx i)
                n (__vs-rt-seqn c k)]
            (if (if (< j 0) true (>= j n)) d (__vs-rt-seqat c k j))))))))
(defn prog--last--1 [c]
  (if (__vs-rt-nil? c)
    (__vs-rt-nil)
    (let [it (__vs-rt-lix (__vs-rt-items c))
          k (__vs-rt-seqkind it)
          n (if (= k 0) 0 (__vs-rt-seqn it k))]
      (if (= n 0) (__vs-rt-nil) (__vs-rt-seqat it k (- n 1))))))
(defn prog--butlast--1 [c]
  (if (__vs-rt-nil? c)
    (__vs-rt-nil)
    (let [it (__vs-rt-lix (__vs-rt-items c))
          k (__vs-rt-seqkind it)
          n (if (= k 0) 0 (__vs-rt-seqn it k))]
      (if (< n 2)
        (__vs-rt-nil)
        (let [o (__vs-rt-accnew)]
          (loop [i 0]
            (if (< i (- n 1))
              (do (__vs-rt-accpush o (__vs-rt-seqat it k i))
                  (recur (+ i 1)))
              (__vs-rt-nil)))
          (__vs-rt-acclist o))))))
;; empty?: nil is; a delayed seq when its first step forces to nothing; a raw scalar is not; a string of no
;; bytes; a map / set of no entries; a sequential of no items; anything else walls
(defn prog--empty?--1 [x]
  (if (__vs-rt-nil? x)
    true
    (if (__vs-rt-lazy? x)
      (if (__vs-rt-nil? (prog--seq x)) true false)
      (if (__vs-rt-raw? x)
        false
        (if (__vs-rt-str? x)
          (if (= (__vs-rt-strlen x) 0) true false)
          (if (__vs-rt-map? x)
            (if (= (__vs-rt-count x) 0) true false)
            (let [k (__vs-rt-seqkind x)]
              (if (= k 0)
                (__vs-rt-trap)
                (if (= (__vs-rt-seqn x k) 0) true false)))))))))
;; peek: a vector's last, a list's (or builder's) first, nil for nil or empty · pop: a list's rest, a vector
;; without its last; an empty one, or anything else, walls
(defn prog--peek--1 [c]
  (if (__vs-rt-nil? c)
    (__vs-rt-nil)
    (let [k (__vs-rt-seqkind c)]
      (if (= k 0)
        (__vs-rt-trap)
        (let [n (__vs-rt-seqn c k)]
          (if (= n 0)
            (__vs-rt-nil)
            (if (= k 1) (__vs-rt-seqat c k (- n 1)) (__vs-rt-seqat c k 0))))))))
(defn prog--pop--1 [c]
  (if (__vs-rt-nil? c)
    (__vs-rt-nil)
    (let [k (__vs-rt-seqkind c)]
      (if (= k 0)
        (__vs-rt-trap)
        (if (= (__vs-rt-seqn c k) 0)
          (__vs-rt-trap)
          (if (= k 2)
            (__vs-rt-seq-from c k 1)
            (if (= k 1) (__vs-rt-vpop c) (__vs-rt-trap))))))))

;; ── F1 RETIREMENT family PRED (the type / number predicates, the bit operations, `=` `type` `boolean`) ── begin
;; type / typeof (the interop-spelled row) — JS's typeof NAME. The rows' $jstypeof_total tested a closure / an f1 fn
;; object FIRST and named every other value as the kept $jstype does; $jstype tests those two classes last, after tags
;; they never carry ('clo ' 'bfn ' 'cst ' 'jxt ' 'mfn ' 'vfn '), so its answer is the rows' for every value (a fresh
;; string each)
(defn prog--type--1 [x] (__vs-rt-jstype x))
(defn prog--js--typeof--1 [x] (__vs-rt-jstype x))
;; keyword? / string? over this leg's reps: a keyword is a ':'-leading string of 2+ bytes, a symbol the marker
;; string \x01[ns\0]name; `string?` is a string that is neither (and a raw scalar never is one)
(defn prog--keyword?--1 [x] (__vs-rt-kw? x))
(defn prog--string?--1 [x]
  (if (__vs-rt-raw? x)
    false
    (if (__vs-rt-str? x)
      (if (__vs-rt-sym? x) false (if (__vs-rt-kw? x) false true))
      false)))
;; contains?: a MAP or SET by key (the kernel's key-present read); a sequential by an index in range — a raw scalar
;; key never, any other key read as the rows read an integral number (a fraction or a non-number traps); else false
(defn prog--contains?--2 [c k]
  (if (__vs-rt-map? c)
    (__vs-rt-map-has? c k)
    (let [sk (__vs-rt-seqkind c)]
      (if (= sk 0)
        false
        (if (__vs-rt-raw? k)
          false
          (let [i (__vs-rt-int k)]
            (if (< i 0) false (let [n (__vs-rt-seqn c sk)] (if (< i n) true false)))))))))
;; the collection classes: a VECTOR is a kernel VEC, a 'vec ' FORM or a plain (non-SEQ) builder; a SEQ is a kernel
;; LIST, a SEQ-view builder or core.vs's delayed carrier / cell (L-LAZYSEQ). The rows `seq?` `list?` `vector?`
;; `sequential?` `coll?` `indexed?` `reversible?` `associative?` `counted?` `seqable?` `ifn?` decide over those, a
;; kernel MAP (a SET included), a string, a symbol / keyword (a fn of a map) and a closure / fn object
(defn prog-h-pred-vec? [x]
  (if (__vs-rt-kvec? x)
    true
    (if (__vs-rt-vecform? x)
      true
      (if (__vs-rt-acc? x) (if (__vs-rt-seqview? x) false true) false))))
(defn prog-h-pred-seq? [x]
  (if (__vs-rt-klist? x) true (if (__vs-rt-seqview? x) true (if (__vs-rt-lazy? x) true false))))
(defn prog--seq?--1 [x] (prog-h-pred-seq? x))
(defn prog--list?--1 [x] (__vs-rt-klist? x))
(defn prog--vector?--1 [x] (prog-h-pred-vec? x))
(defn prog--sequential?--1 [x] (if (prog-h-pred-vec? x) true (prog-h-pred-seq? x)))
(defn prog--coll?--1 [x] (if (prog-h-pred-vec? x) true (if (prog-h-pred-seq? x) true (__vs-rt-map? x))))
(defn prog--indexed?--1 [x] (prog-h-pred-vec? x))
(defn prog--reversible?--1 [x] (prog-h-pred-vec? x))
(defn prog--associative?--1 [x] (if (prog-h-pred-vec? x) true (__vs-rt-map? x)))
(defn prog--counted?--1 [x] (if (prog-h-pred-vec? x) true (if (__vs-rt-klist? x) true (__vs-rt-map? x))))
(defn prog--seqable?--1 [x]
  (if (__vs-rt-nil? x)
    true
    (if (__vs-rt-str? x) true (if (prog-h-pred-vec? x) true (if (prog-h-pred-seq? x) true (__vs-rt-map? x))))))
(defn prog--ifn?--1 [x]
  (if (__vs-rt-raw? x)
    false
    (if (__vs-rt-fn? x)
      true
      (if (__vs-rt-sym? x)
        true
        (if (__vs-rt-kw? x) true (if (prog-h-pred-vec? x) true (__vs-rt-map? x)))))))
;; the number predicates over this leg's reps: a NUMBER is a raw sub-64K scalar, an INT32 or FLOAT64 box, or a
;; BIGINT; an INTEGER is any of those but a FLOAT64 whose value is not finite and integral. pos-int? / neg-int? /
;; nat-int? take an integer that is not a BIGINT by its sign (a raw scalar is 1..65535). NaN? / infinite? trap on a
;; non-number (Clojure throws). No char, ratio, decimal, sorted or map-entry class exists here: those answer false.
(defn prog-h-pred-int? [x] (if (__vs-rt-num? x) (if (__vs-rt-float? x) (__vs-rt-isint? x) true) false))
(defn prog--number?--1 [x] (__vs-rt-num? x))
(defn prog--integer?--1 [x] (prog-h-pred-int? x))
(defn prog--int?--1 [x] (prog-h-pred-int? x))
(defn prog--rational?--1 [x] (prog-h-pred-int? x))
(defn prog--float?--1 [x] (__vs-rt-float? x))
(defn prog--double?--1 [x] (__vs-rt-float? x))
(defn prog--pos-int?--1 [x]
  (if (prog-h-pred-int? x)
    (if (__vs-rt-bigint? x) false (if (__vs-rt-raw? x) true (if (> x 0) true false)))
    false))
(defn prog--neg-int?--1 [x]
  (if (prog-h-pred-int? x)
    (if (__vs-rt-bigint? x) false (if (__vs-rt-raw? x) false (if (< x 0) true false)))
    false))
(defn prog--nat-int?--1 [x]
  (if (prog-h-pred-int? x)
    (if (__vs-rt-bigint? x) false (if (__vs-rt-raw? x) true (if (>= x 0) true false)))
    false))
(defn prog--NaN?--1 [x] (if (__vs-rt-num? x) (__vs-rt-nan? x) (__vs-rt-trap)))
(defn prog--infinite?--1 [x]
  (if (__vs-rt-num? x)
    (if (__vs-rt-finite? x) false (if (__vs-rt-nan? x) false true))
    (__vs-rt-trap)))
(defn prog--boolean?--1 [x] (__vs-rt-bool? x))
(defn prog--char?--1 [x] false)
(defn prog--ratio?--1 [x] false)
(defn prog--decimal?--1 [x] false)
(defn prog--sorted?--1 [x] false)
(defn prog--map-entry?--1 [x] false)
;; ident? and the simple- / qualified- symbol? keyword? rows: a symbol is qualified when a NUL byte (the ns
;; separator) sits at or after byte 1; a keyword when its first '/' at or after byte 2 is not its last byte
(defn prog-h-pred-qual? [x]
  (if (__vs-rt-sym? x)
    (let [n (__vs-rt-strlen x)]
      (loop [i 1]
        (if (< i n) (if (__vs-rt-str-byte? x i 0) true (recur (+ i 1))) false)))
    (if (__vs-rt-kw? x)
      (let [n (__vs-rt-strlen x)]
        (loop [i 2]
          (if (< i n)
            (if (__vs-rt-str-byte? x i 47) (if (< i (- n 1)) true false) (recur (+ i 1)))
            false)))
      false)))
(defn prog--ident?--1 [x] (if (__vs-rt-sym? x) true (__vs-rt-kw? x)))
(defn prog--simple-symbol?--1 [x] (if (__vs-rt-sym? x) (if (prog-h-pred-qual? x) false true) false))
(defn prog--qualified-symbol?--1 [x] (if (__vs-rt-sym? x) (prog-h-pred-qual? x) false))
(defn prog--simple-keyword?--1 [x] (if (__vs-rt-kw? x) (if (prog-h-pred-qual? x) false true) false))
(defn prog--qualified-keyword?--1 [x] (if (__vs-rt-kw? x) (prog-h-pred-qual? x) false))
;; the bit operations over the 64-bit values of integral numbers, as the rows computed them (a fraction or a
;; non-number traps, a value past i64 overflows; the first operand is read first), answered as a number (an INT32
;; when it fits, else a FLOAT64). Two INT32 boxes and / or / xor / not as one 32-bit op (their sign-extended 64-bit
;; words agree); every other operand word by word, the 64-bit value as two 32-bit halves. A shift count is its low 6
;; bits (64 shifts by 0, -1 by 63); the halves carry across the word boundary; `unsigned-bit-shift-right` reads its
;; result unsigned
(defn prog--bit-or--2 [a b]
  (if (if (__vs-rt-int32? a) (__vs-rt-int32? b) false)
    (bit-or a b)
    (__vs-rt-int-join (bit-or (__vs-rt-int-hi a) (__vs-rt-int-hi b)) (bit-or (__vs-rt-int-lo a) (__vs-rt-int-lo b)))))
(defn prog--bit-and--2 [a b]
  (if (if (__vs-rt-int32? a) (__vs-rt-int32? b) false)
    (bit-and a b)
    (__vs-rt-int-join (bit-and (__vs-rt-int-hi a) (__vs-rt-int-hi b)) (bit-and (__vs-rt-int-lo a) (__vs-rt-int-lo b)))))
(defn prog--bit-xor--2 [a b]
  (if (if (__vs-rt-int32? a) (__vs-rt-int32? b) false)
    (bit-xor a b)
    (__vs-rt-int-join (bit-xor (__vs-rt-int-hi a) (__vs-rt-int-hi b)) (bit-xor (__vs-rt-int-lo a) (__vs-rt-int-lo b)))))
(defn prog--bit-not--1 [a]
  (if (__vs-rt-int32? a)
    (bit-xor a -1)
    (__vs-rt-int-join (bit-xor (__vs-rt-int-hi a) -1) (bit-xor (__vs-rt-int-lo a) -1))))
(defn prog--bit-shift-left--2 [a n]
  (let [h (__vs-rt-int-hi a)
        l (__vs-rt-int-lo a)
        s (bit-and (__vs-rt-int-lo n) 63)]
    (if (= s 0)
      (__vs-rt-int-join h l)
      (if (< s 32)
        (__vs-rt-int-join (bit-or (bit-shift-left h s) (unsigned-bit-shift-right l (- 32 s))) (bit-shift-left l s))
        (__vs-rt-int-join (bit-shift-left l (- s 32)) 0)))))
(defn prog--bit-shift-right--2 [a n]
  (let [h (__vs-rt-int-hi a)
        l (__vs-rt-int-lo a)
        s (bit-and (__vs-rt-int-lo n) 63)]
    (if (= s 0)
      (__vs-rt-int-join h l)
      (if (< s 32)
        (__vs-rt-int-join (bit-shift-right h s) (bit-or (unsigned-bit-shift-right l s) (bit-shift-left h (- 32 s))))
        (__vs-rt-int-join (bit-shift-right h 31) (bit-shift-right h (- s 32)))))))
(defn prog--unsigned-bit-shift-right--2 [a n]
  (let [h (__vs-rt-int-hi a)
        l (__vs-rt-int-lo a)
        s (bit-and (__vs-rt-int-lo n) 63)]
    (if (= s 0)
      (__vs-rt-uint-join h l)
      (if (< s 32)
        (__vs-rt-uint-join (unsigned-bit-shift-right h s)
                           (bit-or (unsigned-bit-shift-right l s) (bit-shift-left h (- 32 s))))
        (__vs-rt-uint-join 0 (unsigned-bit-shift-right h (- s 32)))))))
;; boolean — Clojure truthiness as a BOOL (only nil and false are false) · `=` as a VALUE (`(apply = …)`,
;; `(map = …)`): the emitter's inline `=` is the structural equality the row answered (vs--eq over $eqv_raw)
(defn prog--boolean--1 [x] (__vs-rt-truthy? x))
(defn prog--= [a b] (= a b))
;; ── F1 RETIREMENT family PRED ── end
;; ── F1 RETIREMENT family HOF (the higher-order rows: map filter reduce into some every? the transducers, partition interpose apply distinct dedupe doall dorun juxt comp constantly) ── begin
;; Over the SEQ VIEW: `__vs-rt-items` realizes a delayed seq whole, as the eager rows did; `some` / `every?` and
;; the transducer run walk it one forced step at a time, so an infinite seq costs what is read. The fn operand is
;; invoked through the rows' own invoke (`__vs-rt-call0..3`); truthiness is Clojure's (`__vs-rt-truthy?`).
;; ALLOCATION, as the rows allocated: a walk reads item i as `(__vs-rt-hof-at it hi lo)`, i = hi·4096 + lo, so the
;; index crosses the call as two numbers below 4096 (leg:runtime.box-i32's table — no box; one index past 4095 is
;; a box per step, which the rows' raw-i32 loops never made; so is a number past 4095 bound by a `let` or answered
;; by a comparison in a value position — each is computed inside its test), and every nil the rows answered is
;; their 0 sentinel, `(__vs-rt-nil)` (a `nil` literal in a value position is a fresh NIL block per evaluation).

;; out += c's items, in order (nil adds nothing) — $pcat / $pappend over the index halves
(defn prog-h-hof-cat [out c]
  (if (__vs-rt-nil? c)
    out
    (let [it (__vs-rt-lix (__vs-rt-items c))
          n (__vs-rt-hof-len it)]
      (loop [hi 0 lo 0]
        (if (< (+ (* 4096 hi) lo) n)
          (do (__vs-rt-accpush out (__vs-rt-hof-at it hi lo))
              (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0)))
          out)))))

;; map · mapv · filter · filterv · remove · mapcat/2 · pmap-sync/2 · thread-pmap-sync/2 (one thread): f over the
;; items into one builder — mode 0 each (f x) · 1 x when (f x) is truthy · 2 x when it is not · 3 each item of
;; (f x) — answered as a SEQ or as a fresh vector
(defn prog-h-hof-each [f c mode]
  (let [it (__vs-rt-lix (__vs-rt-items c))
        n (__vs-rt-hof-len it)
        o (__vs-rt-accnew)]
    (loop [hi 0 lo 0]
      (if (< (+ (* 4096 hi) lo) n)
        (let [x (__vs-rt-hof-at it hi lo)
              r (__vs-rt-call1 f x)]
          (if (< mode 1)
            (__vs-rt-accpush o r)
            (if (< mode 3)
              (if (__vs-rt-truthy? r)
                (if (< mode 2) (__vs-rt-accpush o x) o)
                (if (< mode 2) o (__vs-rt-accpush o x)))
              (prog-h-hof-cat o r)))
          (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0)))
        o))))
(defn prog--map [f c] (__vs-rt-seq-from (prog-h-hof-each f c 0) 3 0))
(defn prog--mapv [f c] (__vs-rt-accvec (prog-h-hof-each f c 0)))
(defn prog--filter [f c] (__vs-rt-seq-from (prog-h-hof-each f c 1) 3 0))
(defn prog--filterv [f c] (__vs-rt-accvec (prog-h-hof-each f c 1)))
(defn prog--remove [f c] (__vs-rt-seq-from (prog-h-hof-each f c 2) 3 0))
(defn prog--mapcat--2 [f c] (__vs-rt-seq-from (prog-h-hof-each f c 3) 3 0))
(defn prog--pmap-sync--2 [f c] (prog--mapv f c))
(defn prog--thread-pmap-sync--2 [f c] (prog--mapv f c))

;; reduce (3) / reduce/2 — the left fold through the 2-ary call, `(reduce f [])` is `(f)`; into (2) — each item
;; conj'd (prog--conj, the program's persistent conj)
(defn prog--reduce--3 [f init c]
  (let [it (__vs-rt-lix (__vs-rt-items c))
        n (__vs-rt-hof-len it)]
    (loop [hi 0 lo 0 acc init]
      (if (< (+ (* 4096 hi) lo) n)
        (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0)
               (__vs-rt-call2 f acc (__vs-rt-hof-at it hi lo)))
        acc))))
(defn prog--reduce--2 [f c]
  (let [it (__vs-rt-lix (__vs-rt-items c))
        n (__vs-rt-hof-len it)]
    (if (< n 1)
      (__vs-rt-call0 f)
      (loop [hi 0 lo 1 acc (__vs-rt-hof-at it 0 0)]
        (if (< (+ (* 4096 hi) lo) n)
          (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0)
                 (__vs-rt-call2 f acc (__vs-rt-hof-at it hi lo)))
          acc)))))
(defn prog--into [to from]
  (let [it (__vs-rt-lix (__vs-rt-items from))
        n (__vs-rt-hof-len it)]
    (loop [hi 0 lo 0 t to]
      (if (< (+ (* 4096 hi) lo) n)
        (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0)
               (prog--conj t (__vs-rt-hof-at it hi lo)))
        t))))

;; some / every? — the first deciding item answers (some: its truthy result · every?: false), else nil / true; a
;; delayed seq is tested one forced step at a time, and a non-lazy tail it reaches by its items
(defn prog-h-hof-some-items [f c every]
  (let [it (__vs-rt-lix (__vs-rt-items c))
        n (__vs-rt-hof-len it)]
    (loop [hi 0 lo 0]
      (if (< (+ (* 4096 hi) lo) n)
        (let [r (__vs-rt-call1 f (__vs-rt-hof-at it hi lo))]
          (if (__vs-rt-truthy? r)
            (if every (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0)) r)
            (if every false (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0)))))
        (if every true (__vs-rt-nil))))))
(defn prog-h-hof-some [f c0 every]
  (if (__vs-rt-lazy? c0)
    (loop [c c0]
      (let [s (__vs-rt-lzv c)]
        (if (__vs-rt-nil? s)
          (if every true (__vs-rt-nil))
          (if (__vs-rt-cell? s)
            (let [r (__vs-rt-call1 f (__vs-rt-cell-first s))]
              (if (__vs-rt-truthy? r)
                (if every (recur (__vs-rt-cell-rest s)) r)
                (if every false (recur (__vs-rt-cell-rest s)))))
            (prog-h-hof-some-items f s every)))))
    (prog-h-hof-some-items f c0 every)))
(defn prog--some [f c] (prog-h-hof-some f c false))
(defn prog--every? [f c] (prog-h-hof-some f c true))

;; THE TRANSDUCERS — map/1 filter/1 remove/1 take/1 drop/1 keep/1 mapcat/1 take-while/1 drop-while/1
;; partition-all/1 answer a DESCRIPTOR ('XFRM' [kind arg], __vs-rt-xf-new: kind 1 map · 2 filter · 3 remove · 4 take
;; · 5 drop · 6 keep · 7 mapcat · 8 take-while · 9 drop-while · 11 partition-all — a count arg is an integral number
;; wrapped to i32, __vs-rt-xf-new-n — and 10 a comp's flattened stage list). comp/2-4 of descriptors flattens their
;; stages (a non-descriptor walls: `comp` of plain fns is not served). sequence/2 · into/3 · keep/2 · take-while/2 ·
;; drop-while/2 RUN the stages eagerly over the items — each item through every stage in order, `take` /
;; `take-while` ending the run early, a stateful stage's state per run — then flush each partition-all's open chunk
;; into the stages after it. A descriptor is not a function (calling one walls in the invoke).
(defn prog--map--1 [f] (__vs-rt-xf-new 1 f))
(defn prog--filter--1 [f] (__vs-rt-xf-new 2 f))
(defn prog--remove--1 [f] (__vs-rt-xf-new 3 f))
(defn prog--take--1 [n] (__vs-rt-xf-new-n 4 n))
(defn prog--drop--1 [n] (__vs-rt-xf-new-n 5 n))
(defn prog--keep--1 [f] (__vs-rt-xf-new 6 f))
(defn prog--mapcat--1 [f] (__vs-rt-xf-new 7 f))
(defn prog--take-while--1 [f] (__vs-rt-xf-new 8 f))
(defn prog--drop-while--1 [f] (__vs-rt-xf-new 9 f))
(defn prog--partition-all--1 [n] (__vs-rt-xf-new-n 11 n))
;; a descriptor's stage list: a comp's own, else a one-stage builder
(defn prog-h-hof-stages [x]
  (if (__vs-rt-xf? x)
    (if (= (__vs-rt-xf-kind x) 10)
      (__vs-rt-xf-arg x)
      (__vs-rt-accpush (__vs-rt-accnew) x))
    (__vs-rt-trap)))
(defn prog-h-hof-comp [a b]
  (let [h (__vs-rt-accnew)]
    (prog-h-hof-cat h (prog-h-hof-stages a))
    (prog-h-hof-cat h (prog-h-hof-stages b))
    (__vs-rt-xf-new 10 h)))
(defn prog--comp--2 [a b] (prog-h-hof-comp a b))
(defn prog--comp--3 [a b c] (prog-h-hof-comp (prog-h-hof-comp a b) c))
(defn prog--comp--4 [a b c d] (prog-h-hof-comp (prog-h-hof-comp (prog-h-hof-comp a b) c) d))
;; a run's stage records, five slots a stage: kind · arg (a count as a number) · state (drop-while: done ·
;; partition-all: the open chunk; else unused — the 0 sentinel first) · a count as two halves lo, hi (take / drop:
;; the items counted so far · partition-all: the open chunk's fill), each below 4096 (a count crosses the state
;; store as two small numbers — no box)
(defn prog-h-hof-xfprep [sg n]
  (let [r (__vs-rt-accnew)]
    (loop [j 0]
      (if (< j n)
        (let [d (__vs-rt-seqat sg 3 j)
              kd (__vs-rt-xf-kind d)]
          (__vs-rt-accpush r kd)
          (__vs-rt-accpush r (if (< kd 4) (__vs-rt-xf-arg d) (if (< kd 6) (__vs-rt-xf-argn d)
                                (if (< 10 kd) (__vs-rt-xf-argn d) (__vs-rt-xf-arg d)))))
          (__vs-rt-accpush r (__vs-rt-nil))
          (__vs-rt-accpush r 0)
          (__vs-rt-accpush r 0)
          (recur (+ j 1)))
        r))))
;; a stage's count, one more (lo, hi at slots b+3, b+4: lo wraps into hi at 4096)
(defn prog-h-hof-bump [r b lo hi]
  (if (< lo 4095)
    (__vs-rt-acc-set r (+ b 3) (+ lo 1))
    (do (__vs-rt-acc-set r (+ b 3) 0)
        (__vs-rt-acc-set r (+ b 4) (+ hi 1)))))
;; x through stages i.. of a run into out; true when the run ends (a take / take-while is done)
(defn prog-h-hof-xfpush [r i0 n x0 out]
  (loop [i i0 x x0]
    (if (< i n)
      (let [b (* 5 i)
            kd (__vs-rt-seqat r 3 b)
            a (__vs-rt-seqat r 3 (+ b 1))]
        (if (< kd 4)
          (if (< kd 2)
            (recur (+ i 1) (__vs-rt-call1 a x))
            (if (__vs-rt-truthy? (__vs-rt-call1 a x))
              (if (< kd 3) (recur (+ i 1) x) false)
              (if (< kd 3) false (recur (+ i 1) x))))
          (if (< kd 6)
            (let [lo (__vs-rt-seqat r 3 (+ b 3))
                  hi (__vs-rt-seqat r 3 (+ b 4))]
              ;; the count hi·4096 + lo is computed in each test, never bound or answered (a let-bound or
              ;; answered number past 4095 is a box)
              (if (< kd 5)
                (if (>= (+ (* 4096 hi) lo) a)
                  true
                  (do (prog-h-hof-bump r b lo hi)
                      (if (prog-h-hof-xfpush r (+ i 1) n x out)
                        true
                        (if (>= (+ (+ (* 4096 hi) lo) 1) a) true false))))
                (if (< (+ (* 4096 hi) lo) a)
                  (do (prog-h-hof-bump r b lo hi) false)
                  (recur (+ i 1) x))))
            (if (< kd 8)
              (if (< kd 7)
                (let [y (__vs-rt-call1 a x)]
                  (if (__vs-rt-nil? y) false (recur (+ i 1) y)))
                (prog-h-hof-xfcat r (+ i 1) n (__vs-rt-call1 a x) out))
              (if (< kd 9)
                (if (__vs-rt-truthy? (__vs-rt-call1 a x)) (recur (+ i 1) x) true)
                (if (< kd 10)
                  (if (__vs-rt-nil? (__vs-rt-seqat r 3 (+ b 2)))
                    (if (__vs-rt-truthy? (__vs-rt-call1 a x))
                      false
                      (do (__vs-rt-acc-set r (+ b 2) true) (recur (+ i 1) x)))
                    (recur (+ i 1) x))
                  (if (< kd 11)
                    (recur (+ i 1) x)
                    (let [ch0 (__vs-rt-seqat r 3 (+ b 2))
                          ch (if (__vs-rt-nil? ch0) (__vs-rt-acc-set r (+ b 2) (__vs-rt-accnew)) ch0)
                          lo (__vs-rt-seqat r 3 (+ b 3))
                          hi (__vs-rt-seqat r 3 (+ b 4))]
                      (__vs-rt-accpush ch x)
                      (if (< (+ (+ (* 4096 hi) lo) 1) a)
                        (do (prog-h-hof-bump r b lo hi) false)
                        (do (__vs-rt-acc-set r (+ b 2) (__vs-rt-nil))
                            (__vs-rt-acc-set r (+ b 3) 0)
                            (__vs-rt-acc-set r (+ b 4) 0)
                            (recur (+ i 1) (__vs-rt-accvec ch))))))))))))
      (do (__vs-rt-accpush out x) false))))
;; mapcat's stage: each item of y through the stages i..
(defn prog-h-hof-xfcat [r i n y out]
  (let [it (__vs-rt-lix (__vs-rt-items y))
        m (__vs-rt-hof-len it)]
    (loop [hi 0 lo 0]
      (if (< (+ (* 4096 hi) lo) m)
        (if (prog-h-hof-xfpush r i n (__vs-rt-hof-at it hi lo) out)
          true
          (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0)))
        false))))
;; a delayed coll fed one forced step at a time: nil when it ends or the run stops, else the non-lazy tail it
;; reached (then fed by its items)
(defn prog-h-hof-xflazy [r n c0 out]
  (loop [c c0]
    (let [s (__vs-rt-lzv c)]
      (if (__vs-rt-nil? s)
        (__vs-rt-nil)
        (if (__vs-rt-cell? s)
          (if (prog-h-hof-xfpush r 0 n (__vs-rt-cell-first s) out) (__vs-rt-nil) (recur (__vs-rt-cell-rest s)))
          s)))))
;; the run's items after the lazy walk (nil: none)
(defn prog-h-hof-xfitems [r n c out]
  (if (__vs-rt-nil? c)
    out
    (let [it (__vs-rt-lix (__vs-rt-items c))
          m (__vs-rt-hof-len it)]
      (loop [hi 0 lo 0]
        (if (< (+ (* 4096 hi) lo) m)
          (if (prog-h-hof-xfpush r 0 n (__vs-rt-hof-at it hi lo) out)
            out
            (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0)))
          out)))))
;; completion: each partition-all stage's open chunk, in stage order, into the stages after it; answers out
(defn prog-h-hof-xfdone [r n out]
  (loop [i 0]
    (if (< i n)
      (let [b (* 5 i)]
        (if (< 10 (__vs-rt-seqat r 3 b))
          (let [ch (__vs-rt-seqat r 3 (+ b 2))]
            (if (__vs-rt-nil? ch)
              out
              (do (prog-h-hof-xfpush r (+ i 1) n (__vs-rt-accvec ch) out)
                  (__vs-rt-acc-set r (+ b 2) (__vs-rt-nil)))))
          out)
        (recur (+ i 1)))
      out)))
;; a transducer run over coll's items -> a builder of the outputs
(defn prog-h-hof-xfrun [xf coll]
  (let [sg (prog-h-hof-stages xf)
        n (__vs-rt-seqn sg 3)
        r (prog-h-hof-xfprep sg n)
        out (__vs-rt-accnew)]
    (prog-h-hof-xfitems r n (if (__vs-rt-lazy? coll) (prog-h-hof-xflazy r n coll out) coll) out)
    (prog-h-hof-xfdone r n out)))
(defn prog--sequence--2 [xf c] (__vs-rt-seq-from (prog-h-hof-xfrun xf c) 3 0))
(defn prog--into--3 [to xf from]
  (let [o (prog-h-hof-xfrun xf from)
        n (__vs-rt-hof-len o)]
    (loop [hi 0 lo 0 t to]
      (if (< (+ (* 4096 hi) lo) n)
        (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0)
               (prog--conj t (__vs-rt-hof-at o hi lo)))
        t))))
(defn prog--keep--2 [f c] (__vs-rt-seq-from (prog-h-hof-xfrun (__vs-rt-xf-new 6 f) c) 3 0))
(defn prog--take-while--2 [f c] (__vs-rt-seq-from (prog-h-hof-xfrun (__vs-rt-xf-new 8 f) c) 3 0))
(defn prog--drop-while--2 [f c] (__vs-rt-seq-from (prog-h-hof-xfrun (__vs-rt-xf-new 9 f) c) 3 0))

;; map/3 — f over the pairs, up to the shorter coll · mapv/3 — its vector · map-indexed/2 — (f i x), i an INT32
(defn prog--map--3 [f a b]
  (let [out (__vs-rt-accnew)
        ia (__vs-rt-lix (__vs-rt-items a))
        na (__vs-rt-hof-len ia)
        ib (__vs-rt-lix (__vs-rt-items b))
        nb (__vs-rt-hof-len ib)
        n (if (< nb na) nb na)]
    (loop [hi 0 lo 0]
      (if (< (+ (* 4096 hi) lo) n)
        (do (__vs-rt-accpush out (__vs-rt-call2 f (__vs-rt-hof-at ia hi lo) (__vs-rt-hof-at ib hi lo)))
            (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0)))
        (__vs-rt-seq-from out 3 0)))))
(defn prog--mapv--3 [f a b] (__vs-rt-accvec (prog--map--3 f a b)))
(defn prog--map-indexed--2 [f c]
  (let [out (__vs-rt-accnew)
        it (__vs-rt-lix (__vs-rt-items c))
        m (__vs-rt-hof-len it)]
    (loop [hi 0 lo 0]
      (if (< (+ (* 4096 hi) lo) m)
        (do (__vs-rt-accpush out (__vs-rt-call2 f (+ (* 4096 hi) lo) (__vs-rt-hof-at it hi lo)))
            (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0)))
        (__vs-rt-seq-from out 3 0)))))

;; partition-all/2 — the items in kernel vectors of n (the last one short) · partition/2 — the full ones only ·
;; interpose/2 — sep between the items. A count below 1 walls.
(defn prog-h-hof-chunks [it m n]
  (let [out (__vs-rt-accnew)]
    (if (< 0 m)
      (loop [hi 0 lo 1 j 1 v (__vs-rt-vconj [] (__vs-rt-hof-at it 0 0))]
        (if (< (+ (* 4096 hi) lo) m)
          (let [x (__vs-rt-hof-at it hi lo)]
            (if (< j n)
              (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0) (+ j 1) (__vs-rt-vconj v x))
              (do (__vs-rt-accpush out v)
                  (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0) 1 (__vs-rt-vconj [] x)))))
          (__vs-rt-accpush out v)))
      out)
    (__vs-rt-seq-from out 3 0)))
(defn prog--partition-all--2 [nn c]
  (let [n (__vs-rt-idx nn)]
    (if (< n 1)
      (__vs-rt-trap)
      (let [it (__vs-rt-lix (__vs-rt-items c))]
        (prog-h-hof-chunks it (__vs-rt-hof-len it) n)))))
(defn prog--partition--2 [nn c]
  (let [n (__vs-rt-idx nn)]
    (if (< n 1)
      (__vs-rt-trap)
      (let [it (__vs-rt-lix (__vs-rt-items c))
            m (__vs-rt-hof-len it)]
        (prog-h-hof-chunks it (* n (__vs-rt-trunc-div m n)) n)))))
(defn prog--interpose--2 [sep c]
  (let [out (__vs-rt-accnew)
        it (__vs-rt-lix (__vs-rt-items c))
        m (__vs-rt-hof-len it)]
    (loop [hi 0 lo 0]
      (if (< (+ (* 4096 hi) lo) m)
        (do (if (< 0 (+ hi lo)) (__vs-rt-accpush out sep) out)
            (__vs-rt-accpush out (__vs-rt-hof-at it hi lo))
            (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0)))
        (__vs-rt-seq-from out 3 0)))))

;; apply/2-7 — the items spread into a call: a rest-param fn takes every arg packed (__vs-rt-vfn-call); a core
;; `list` / `vector` / `hash-map` value builds directly, at any count (an odd hash-map count walls); else the call
;; at 0-3 args (0-2 items after a leading arg), and past three the fns whose n-ary call IS the left fold of their
;; 2-ary one (+ * - / max min str concat merge conj; str and concat in one pass); anything more walls. apply/4-7:
;; the leading args and the items as one SEQ, then the 0-leading path. A pre? false call's pre is the 0 sentinel.
(defn prog-h-hof-pushn [o it n]
  (loop [hi 0 lo 0]
    (if (< (+ (* 4096 hi) lo) n)
      (do (__vs-rt-accpush o (__vs-rt-hof-at it hi lo))
          (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0)))
      o)))
(defn prog-h-hof-applycoll [f pre pre? it n]
  (let [nm (__vs-rt-clo-name f)
        w (if (__vs-rt-raw? nm)
            0
            (if (__vs-rt-str? nm)
              (if (= nm "list") 1 (if (= nm "vector") 2 (if (= nm "hash-map") 3 0)))
              0))]
    (if (< w 1)
      (__vs-rt-nil)
      (let [o (__vs-rt-accnew)]
        (if pre? (__vs-rt-accpush o pre) o)
        (prog-h-hof-pushn o it n)
        (if (< w 2)
          (__vs-rt-acclist o)
          (if (< w 3)
            (__vs-rt-accvec o)
            (let [m (__vs-rt-hof-len o)]
              (if (prog--even? m)
                (loop [hi 0 lo 0 h {}]
                  (if (< (+ (* 4096 hi) lo) m)
                    (recur (if (< lo 4094) hi (+ hi 1)) (if (< lo 4094) (+ lo 2) 0)
                           (__vs-rt-map-assoc h (__vs-rt-hof-at o hi lo) (__vs-rt-hof-at o hi (+ lo 1))))
                    h))
                (__vs-rt-trap)))))))))
(defn prog-h-hof-foldname? [nm]
  (if (= nm "+") true (if (= nm "*") true (if (= nm "-") true (if (= nm "/") true
    (if (= nm "max") true (if (= nm "min") true (if (= nm "merge") true (= nm "conj")))))))))
(defn prog-h-hof-catall [it n]
  (let [b (__vs-rt-accnew)]
    (loop [hi 0 lo 0]
      (if (< (+ (* 4096 hi) lo) n)
        (do (prog-h-hof-cat b (__vs-rt-hof-at it hi lo))
            (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0)))
        (__vs-rt-seq-from b 3 0)))))
(defn prog-h-hof-applyfold [f a it n]
  (let [nm (__vs-rt-clo-name f)]
    (if (if (__vs-rt-raw? nm) false (__vs-rt-str? nm))
      (if (= nm "concat")
        (prog-h-hof-catall it n)
        (if (= nm "str")
          (__vs-rt-str-all it (__vs-rt-seqkind it) n)
          (if (prog-h-hof-foldname? nm)
            (loop [hi 0 lo 1 acc a]
              (if (< (+ (* 4096 hi) lo) n)
                (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0)
                       (__vs-rt-call2 f acc (__vs-rt-hof-at it hi lo)))
                acc))
            (__vs-rt-trap))))
      (__vs-rt-trap))))
(defn prog-h-hof-applyn [f pre pre? it n]
  (if pre?
    (if (< n 1)
      (__vs-rt-call1 f pre)
      (if (< n 2)
        (__vs-rt-call2 f pre (__vs-rt-hof-at it 0 0))
        (if (< n 3)
          (__vs-rt-call3 f pre (__vs-rt-hof-at it 0 0) (__vs-rt-hof-at it 0 1))
          (__vs-rt-trap))))
    (if (< n 1)
      (__vs-rt-call0 f)
      (let [a (__vs-rt-hof-at it 0 0)]
        (if (< n 2)
          (__vs-rt-call1 f a)
          (let [b (__vs-rt-hof-at it 0 1)]
            (if (< n 3)
              (__vs-rt-call2 f a b)
              (let [d (__vs-rt-hof-at it 0 2)]
                (if (< n 4)
                  (__vs-rt-call3 f a b d)
                  (prog-h-hof-applyfold f a it n))))))))))
(defn prog-h-hof-apply [f pre c pre?]
  (let [it (__vs-rt-lix (__vs-rt-items c))
        n (__vs-rt-hof-len it)]
    (if (__vs-rt-vfn? f)
      (let [o (__vs-rt-accnew)]
        (if pre? (__vs-rt-accpush o pre) o)
        (__vs-rt-vfn-call f (prog-h-hof-pushn o it n)))
      (let [w (prog-h-hof-applycoll f pre pre? it n)]
        (if (__vs-rt-nil? w) (prog-h-hof-applyn f pre pre? it n) w)))))
(defn prog-h-hof-applyv [f o c]
  (prog-h-hof-apply f (__vs-rt-nil) (__vs-rt-seq-from (prog-h-hof-cat o c) 3 0) false))
(defn prog--apply--2 [f c] (prog-h-hof-apply f (__vs-rt-nil) c false))
(defn prog--apply--3 [f a c] (prog-h-hof-apply f a c true))
(defn prog--apply--4 [f a b c]
  (prog-h-hof-applyv f (__vs-rt-accpush (__vs-rt-accpush (__vs-rt-accnew) a) b) c))
(defn prog--apply--5 [f a b d c]
  (prog-h-hof-applyv f (__vs-rt-accpush (__vs-rt-accpush (__vs-rt-accpush (__vs-rt-accnew) a) b) d) c))
(defn prog--apply--6 [f p0 p1 p2 p3 c]
  (prog-h-hof-applyv f (__vs-rt-accpush (__vs-rt-accpush (__vs-rt-accpush (__vs-rt-accpush (__vs-rt-accnew) p0) p1) p2) p3) c))
(defn prog--apply--7 [f p0 p1 p2 p3 p4 c]
  (prog-h-hof-applyv f (__vs-rt-accpush (__vs-rt-accpush (__vs-rt-accpush (__vs-rt-accpush (__vs-rt-accpush (__vs-rt-accnew) p0) p1) p2) p3) p4) c))

;; distinct/1 — each item once, by its canonical key (a kernel map of the keys seen) · dedupe/1 — consecutive `=`
;; duplicates collapsed (each item compared with the one before it, the first with nil) · both a SEQ, () for nil
(defn prog--distinct--1 [c]
  (if (__vs-rt-nil? c)
    (__vs-rt-seq-from (__vs-rt-accnew) 3 0)
    (let [o (__vs-rt-accnew)
          it (__vs-rt-lix (__vs-rt-items c))
          n (__vs-rt-hof-len it)]
      (loop [hi 0 lo 0 seen (__vs-rt-map0)]
        (if (< (+ (* 4096 hi) lo) n)
          (let [x (__vs-rt-hof-at it hi lo)]
            (if (__vs-rt-map-has? seen x)
              (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0) seen)
              (do (__vs-rt-accpush o x)
                  (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0) (__vs-rt-map-assoc seen x x)))))
          (__vs-rt-seq-from o 3 0))))))
(defn prog--dedupe--1 [c]
  (if (__vs-rt-nil? c)
    (__vs-rt-seq-from (__vs-rt-accnew) 3 0)
    (let [o (__vs-rt-accnew)
          it (__vs-rt-lix (__vs-rt-items c))
          n (__vs-rt-hof-len it)]
      (loop [hi 0 lo 0 prev (__vs-rt-nil)]
        (if (< (+ (* 4096 hi) lo) n)
          (let [x (__vs-rt-hof-at it hi lo)
                same (= prev x)]
            (if (if (< (+ hi lo) 1) true (not same)) (__vs-rt-accpush o x) o)
            (recur (if (< lo 4095) hi (+ hi 1)) (if (< lo 4095) (+ lo 1) 0) x))
          (__vs-rt-seq-from o 3 0))))))

;; doall / dorun (1 and 2) — a delayed seq forced: whole, or n steps and the head after them (n read only then);
;; doall answers the coll, dorun nil
(defn prog--doall--1 [c] (if (__vs-rt-lazy? c) (do (__vs-rt-items c) c) c))
(defn prog--doall--2 [n c]
  (if (__vs-rt-lazy? c) (do (prog--seq (prog-h-lzdrop c (__vs-rt-idx n))) c) c))
(defn prog--dorun--1 [c] (if (__vs-rt-lazy? c) (do (__vs-rt-items c) (__vs-rt-nil)) (__vs-rt-nil)))
(defn prog--dorun--2 [n c]
  (if (__vs-rt-lazy? c) (do (prog--seq (prog-h-lzdrop c (__vs-rt-idx n))) (__vs-rt-nil)) (__vs-rt-nil)))

;; constantly/1 · juxt/1-3 — the fn objects the invoke dispatches on ('cst ' [x] · 'jxt ' [a vector of the fns])
(defn prog--constantly--1 [x] (__vs-rt-fobj-cst x))
(defn prog--juxt--1 [a] (__vs-rt-fobj-jxt [a]))
(defn prog--juxt--2 [a b] (__vs-rt-fobj-jxt [a b]))
(defn prog--juxt--3 [a b c] (__vs-rt-fobj-jxt [a b c]))
;; ── F1 RETIREMENT family HOF ── end
;; ── F1 RETIREMENT family COLL (the constructors and collection writes: vector hash-set list concat vec range repeat merge hash-map array-map js-obj get-in update(-in) assoc(-in) dissoc disj select-keys subvec aget aset the arrays) ── begin
;; Every call inside these bodies carries at most six operands (a wider static call rides the apply-by-name host
;; leg, analyzer_scope.vs's P34 note); only the rows' own 7- and 8-operand entry points take more. MEMORY, as the rows
;; spent it: nil is `(__vs-rt-nil)` (the rows' 0 sentinel) — never a `nil` literal in a value position (a fresh NIL
;; block per evaluation, and the kernel reads it differently from 0); a loop counter starts at a literal and stays a
;; raw i32 (a counter started from a boxed value is boxed at every step); a walk over a whole collection runs in the
;; rows' own kept helper when one exists ($pcat, $accvec), since a core.vs walk crosses a boxed index per item.
;; `vector` 0-6: a kernel VEC, the operands conj'd in order
(defn prog--vector--0 [] (__vs-rt-vec0))
(defn prog--vector--1 [a] (__vs-rt-vconj (__vs-rt-vec0) a))
(defn prog--vector--2 [a b] (__vs-rt-vconj (prog--vector--1 a) b))
(defn prog--vector--3 [a b c] (__vs-rt-vconj (prog--vector--2 a b) c))
(defn prog--vector--4 [a b c d] (__vs-rt-vconj (prog--vector--3 a b c) d))
(defn prog--vector--5 [a b c d e] (__vs-rt-vconj (prog--vector--4 a b c d) e))
(defn prog--vector--6 [a b c d e f] (__vs-rt-vconj (prog--vector--5 a b c d e) f))
;; `hash-set` 0-4: the SET of the operands' vector (each member under its canonical key, the set flag)
(defn prog--hash-set--0 [] (__vs-rt-setof (__vs-rt-nil)))
(defn prog--hash-set--1 [a] (__vs-rt-setof (prog--vector--1 a)))
(defn prog--hash-set--2 [a b] (__vs-rt-setof (prog--vector--2 a b)))
(defn prog--hash-set--3 [a b c] (__vs-rt-setof (prog--vector--3 a b c)))
(defn prog--hash-set--4 [a b c d] (__vs-rt-setof (prog--vector--4 a b c d)))
;; `list` 0-8 and `vs--listv` (the quote lowering's list of more than six items, one vector operand): the items
;; pushed onto a builder, answered as a kernel LIST (a builder SEQ when an item cannot sit inline in a list node)
(defn prog--list--0 [] (__vs-rt-acclist (__vs-rt-accnew)))
(defn prog--list--1 [a] (__vs-rt-acclist (__vs-rt-accpush (__vs-rt-accnew) a)))
(defn prog--list--2 [a b] (__vs-rt-acclist (__vs-rt-accpush (__vs-rt-accpush (__vs-rt-accnew) a) b)))
(defn prog--list--3 [a b c]
  (let [o (__vs-rt-accnew)]
    (__vs-rt-accpush o a) (__vs-rt-accpush o b) (__vs-rt-accpush o c)
    (__vs-rt-acclist o)))
(defn prog--list--4 [a b c d]
  (let [o (__vs-rt-accnew)]
    (__vs-rt-accpush o a) (__vs-rt-accpush o b) (__vs-rt-accpush o c) (__vs-rt-accpush o d)
    (__vs-rt-acclist o)))
(defn prog--list--5 [a b c d e]
  (let [o (__vs-rt-accnew)]
    (__vs-rt-accpush o a) (__vs-rt-accpush o b) (__vs-rt-accpush o c) (__vs-rt-accpush o d)
    (__vs-rt-accpush o e)
    (__vs-rt-acclist o)))
(defn prog--list--6 [a b c d e f]
  (let [o (__vs-rt-accnew)]
    (__vs-rt-accpush o a) (__vs-rt-accpush o b) (__vs-rt-accpush o c) (__vs-rt-accpush o d)
    (__vs-rt-accpush o e) (__vs-rt-accpush o f)
    (__vs-rt-acclist o)))
(defn prog--list--7 [a b c d e f g]
  (let [o (__vs-rt-accnew)]
    (__vs-rt-accpush o a) (__vs-rt-accpush o b) (__vs-rt-accpush o c) (__vs-rt-accpush o d)
    (__vs-rt-accpush o e) (__vs-rt-accpush o f) (__vs-rt-accpush o g)
    (__vs-rt-acclist o)))
(defn prog--list--8 [a b c d e f g h]
  (let [o (__vs-rt-accnew)]
    (__vs-rt-accpush o a) (__vs-rt-accpush o b) (__vs-rt-accpush o c) (__vs-rt-accpush o d)
    (__vs-rt-accpush o e) (__vs-rt-accpush o f) (__vs-rt-accpush o g) (__vs-rt-accpush o h)
    (__vs-rt-acclist o)))
(defn prog--vs--listv--1 [v]
  (let [o (__vs-rt-accnew)
        n (__vs-rt-vcount v)]
    (loop [i 0]
      (if (< i n)
        (do (__vs-rt-accpush o (__vs-rt-seqat v 1 i))
            (recur (+ i 1)))
        (__vs-rt-acclist o)))))
;; `hash-map` 2-8 and `array-map` 0-8 (the same map on this leg — one kernel map rep; `hash-map` 0 stays a row,
;; interpreter.wat imports it): the map a key vector and a value vector zip into
(defn prog--hash-map--2 [a b] (__vs-rt-zipmap (prog--vector--1 a) (prog--vector--1 b)))
(defn prog--hash-map--4 [a b c d] (__vs-rt-zipmap (prog--vector--2 a c) (prog--vector--2 b d)))
(defn prog--hash-map--6 [a b c d e f] (__vs-rt-zipmap (prog--vector--3 a c e) (prog--vector--3 b d f)))
(defn prog--hash-map--8 [a b c d e f g h] (__vs-rt-zipmap (prog--vector--4 a c e g) (prog--vector--4 b d f h)))
(defn prog--array-map--0 [] (__vs-rt-zipmap (__vs-rt-vec0) (__vs-rt-vec0)))
(defn prog--array-map--2 [a b] (__vs-rt-zipmap (prog--vector--1 a) (prog--vector--1 b)))
(defn prog--array-map--4 [a b c d] (__vs-rt-zipmap (prog--vector--2 a c) (prog--vector--2 b d)))
(defn prog--array-map--6 [a b c d e f] (__vs-rt-zipmap (prog--vector--3 a c e) (prog--vector--3 b d f)))
(defn prog--array-map--8 [a b c d e f g h] (__vs-rt-zipmap (prog--vector--4 a c e g) (prog--vector--4 b d f h)))
;; `concat` 0-5: every item of each seqable in order, a builder SEQ (no operands: an empty kernel list); each
;; operand's items are appended by the rows' own step ($pcat)
(defn prog--concat--0 [] (__vs-rt-list0))
(defn prog--concat--1 [a] (__vs-rt-seq-from (__vs-rt-acc-cat (__vs-rt-accnew) a) 3 0))
(defn prog--concat--2 [a b] (__vs-rt-seq-from (__vs-rt-acc-cat (__vs-rt-acc-cat (__vs-rt-accnew) a) b) 3 0))
(defn prog--concat--3 [a b c]
  (__vs-rt-seq-from (__vs-rt-acc-cat (__vs-rt-acc-cat (__vs-rt-acc-cat (__vs-rt-accnew) a) b) c) 3 0))
(defn prog--concat--4 [a b c d]
  (__vs-rt-seq-from (__vs-rt-acc-cat (__vs-rt-acc-cat (__vs-rt-acc-cat (__vs-rt-acc-cat (__vs-rt-accnew) a) b) c) d) 3 0))
(defn prog--concat--5 [a b c d e]
  (__vs-rt-seq-from
    (__vs-rt-acc-cat (__vs-rt-acc-cat (__vs-rt-acc-cat (__vs-rt-acc-cat (__vs-rt-acc-cat (__vs-rt-accnew) a) b) c) d) e)
    3 0))
;; `vec`: nil an empty vector; a kernel vector itself; any other seqable's items appended IN PLACE to a fresh
;; vector (the linear conj — no one else holds it): a builder's (a list's, a lazy seq's) by the rows' own walk
;; ($accvec), a map's / set's item vector here
(defn prog--vec--1 [c]
  (if (__vs-rt-nil? c)
    (__vs-rt-vec0)
    (if (__vs-rt-vec? c)
      c
      (let [it (__vs-rt-lix (__vs-rt-items c))
            k (__vs-rt-seqkind it)]
        (if (= k 3)
          (__vs-rt-accvec it)
          (let [n (if (= k 0) 0 (__vs-rt-seqn it k))]
            (loop [i 0 v (__vs-rt-vec0)]
              (if (< i n)
                (recur (+ i 1) (__vs-rt-vconj-lin v (__vs-rt-seqat it k i)))
                v))))))))
;; `repeat` n x: n copies of x as a builder SEQ (n an integral number; a fraction traps, nil reads 0). The count
;; runs up from a literal 0 — a raw i32 (MEASURED: counting down from the boxed n boxed every step, 80 pages over
;; 100,000 where the row's raw loop grew 32)
(defn prog--repeat--2 [n x]
  (let [m (__vs-rt-int n)
        o (__vs-rt-accnew)]
    (loop [i 0]
      (if (< i m)
        (do (__vs-rt-accpush o x)
            (recur (+ i 1)))
        (__vs-rt-seq-from o 3 0)))))
;; `range` 1-3: EAGER and finite — ceil((end - start) / step) numbers start + k·step (k from 0), each as the rows
;; box one, in a builder marked a SEQ in place; a zero step (an infinite range) traps. The count is the rows' own
;; f64 arithmetic on the three numbers (`__vs-rt-range-n`): no box crosses for the difference
(defn prog-h-coll-range [a b s]
  (if (= s 0)
    (__vs-rt-trap)
    (let [h (__vs-rt-accnew)
          n (__vs-rt-range-n a b s)]
      (loop [k 0]
        (if (>= k n)
          (__vs-rt-seq-mark h)
          (do (__vs-rt-accpush h (+ a (* k s)))
              (recur (+ k 1))))))))
(defn prog--range--1 [b] (prog-h-coll-range 0 (__vs-rt-num b) 1))
(defn prog--range--2 [a b] (prog-h-coll-range (__vs-rt-num a) (__vs-rt-num b) 1))
(defn prog--range--3 [a b s] (prog-h-coll-range (__vs-rt-num a) (__vs-rt-num b) (__vs-rt-num s)))
;; `merge` 1-8: a left fold of the 2-operand merge — b's entries (its decoded keys, its vals, in the kernel's
;; order) assoc'd onto a; a nil side is the other; a non-map b traps
(defn prog--merge--2 [a b]
  (if (__vs-rt-nil? b)
    a
    (if (__vs-rt-nil? a)
      b
      (if (__vs-rt-map? b)
        (let [ks (__vs-rt-map-keys b)
              vl (__vs-rt-map-vals b)
              n (__vs-rt-count b)]
          (loop [i 0 m a]
            (if (< i n)
              (recur (+ i 1) (__vs-rt-passoc m (__vs-rt-seqat ks 1 i) (__vs-rt-seqat vl 1 i)))
              m)))
        (__vs-rt-trap)))))
(defn prog--merge--1 [a] a)
(defn prog--merge--3 [a b c] (prog--merge--2 (prog--merge--2 a b) c))
(defn prog--merge--4 [a b c d] (prog--merge--2 (prog--merge--3 a b c) d))
(defn prog--merge--5 [a b c d e] (prog--merge--2 (prog--merge--4 a b c d) e))
(defn prog--merge--6 [a b c d e f] (prog--merge--2 (prog--merge--5 a b c d e) f))
(defn prog--merge--7 [a b c d e f g] (prog--merge--2 (prog--merge--2 (prog--merge--5 a b c d e) f) g))
(defn prog--merge--8 [a b c d e f g h]
  (prog--merge--2 (prog--merge--2 (prog--merge--2 (prog--merge--5 a b c d e) f) g) h))
;; `js-obj` 0-8: a program's object on this leg is a MAP — the pairs assoc'd left to right onto the empty map (a
;; later equal key wins; keys are not coerced through String()); an ODD count throws the JS leg's message as a
;; PROGRAM error (catchable; uncaught it trips `throw js-obj: odd number of args`). The empty map is $zipmap's
;; answer for nil operands.
(defn prog-h-coll-map0 [] (__vs-rt-zipmap (__vs-rt-nil) (__vs-rt-nil)))
(defn prog-h-coll-jsobj-odd [] (throw "js-obj: odd number of args"))
(defn prog--js-obj--0 [] (prog-h-coll-map0))
(defn prog--js-obj--1 [a] (prog-h-coll-jsobj-odd))
(defn prog--js-obj--2 [a b] (__vs-rt-passoc (prog-h-coll-map0) a b))
(defn prog--js-obj--3 [a b c] (prog-h-coll-jsobj-odd))
(defn prog--js-obj--4 [a b c d] (__vs-rt-passoc (prog--js-obj--2 a b) c d))
(defn prog--js-obj--5 [a b c d e] (prog-h-coll-jsobj-odd))
(defn prog--js-obj--6 [a b c d e f] (__vs-rt-passoc (prog--js-obj--4 a b c d) e f))
(defn prog--js-obj--7 [a b c d e f g] (prog-h-coll-jsobj-odd))
(defn prog--js-obj--8 [a b c d e f g h] (__vs-rt-passoc (prog--js-obj--6 a b c d e f) g h))
;; `aget`: a MAP (a program's object) read by key, not-found nil (core's get); any other operand the pair's own
;; array read ($aget1: a builder / FORM / kernel vector slot, nil outside it)
(defn prog--aget--2 [x k] (if (__vs-rt-map? x) (-c2-get3 x k (__vs-rt-nil)) (__vs-rt-aget1 x k)))
;; the WRITES — `assoc` 3 / 5, `update` 3-5, `update-in` 3 / 4, `assoc-in` 3, `dissoc` 2, `disj` 2, `select-keys` 2,
;; `get-in` 2 / 3, `subvec` 2 / 3. A write is the rows' $passoc: nil reads as {}, a kernel VECTOR takes index n
;; (the count) as an append and 0..n-1 as a replace, a map the key's canonical entry; anything else traps. A read
;; is core's `get` (-c2-get3, the member the rows call), not-found nil.
(defn prog--assoc--3 [m k v] (__vs-rt-passoc m k v))
(defn prog--assoc--5 [m k v k2 v2] (__vs-rt-passoc (__vs-rt-passoc m k v) k2 v2))
(defn prog--update--3 [m k f] (__vs-rt-passoc m k (__vs-rt-call1 f (-c2-get3 m k (__vs-rt-nil)))))
(defn prog--update--4 [m k f x] (__vs-rt-passoc m k (__vs-rt-call2 f (-c2-get3 m k (__vs-rt-nil)) x)))
(defn prog--update--5 [m k f x y] (__vs-rt-passoc m k (__vs-rt-call3 f (-c2-get3 m k (__vs-rt-nil)) x y)))
;; a key path's walk: its length n and how it is read at i — the path's own kind (a kernel list by its nodes, a
;; vector / builder by slot). Carried as ONE number sn (n, or -n for a kernel list) so the walks' calls stay within
;; six operands. A path that is not a sequential, or an empty one, traps (the rows' "empty path: unmeasured").
(defn prog-h-coll-pathn [ks]
  (let [kk (__vs-rt-seqkind ks)
        n (if (= kk 0) 0 (__vs-rt-seqn ks kk))]
    (if (= n 0) (__vs-rt-trap) (if (= kk 2) (- n) n))))
(defn prog-h-coll-pathk [ks sn i] (__vs-rt-seqat ks (if (< sn 0) 2 1) i))
(defn prog-h-coll-pathlast? [sn i] (>= (+ i 1) (if (< sn 0) (- sn) sn)))
;; update-in: core's get down the path (nil below a missing key), f applied at its end (with x or without), each
;; level rebuilt by the write
(defn prog-h-coll-updin1 [m ks sn i f]
  (let [k (prog-h-coll-pathk ks sn i)
        old (-c2-get3 m k (__vs-rt-nil))]
    (__vs-rt-passoc m k (if (prog-h-coll-pathlast? sn i)
                          (__vs-rt-call1 f old)
                          (prog-h-coll-updin1 old ks sn (+ i 1) f)))))
(defn prog-h-coll-updin2 [m ks sn i f x]
  (let [k (prog-h-coll-pathk ks sn i)
        old (-c2-get3 m k (__vs-rt-nil))]
    (__vs-rt-passoc m k (if (prog-h-coll-pathlast? sn i)
                          (__vs-rt-call2 f old x)
                          (prog-h-coll-updin2 old ks sn (+ i 1) f x)))))
(defn prog--update-in--3 [m ks f] (prog-h-coll-updin1 m ks (prog-h-coll-pathn ks) 0 f))
(defn prog--update-in--4 [m ks f x] (prog-h-coll-updin2 m ks (prog-h-coll-pathn ks) 0 f x))
;; assoc-in: the write down the path, a missing level a fresh map (the write's nil -> {})
(defn prog-h-coll-associn [m ks sn i v]
  (let [k (prog-h-coll-pathk ks sn i)]
    (if (prog-h-coll-pathlast? sn i)
      (__vs-rt-passoc m k v)
      (__vs-rt-passoc m k (prog-h-coll-associn (if (__vs-rt-nil? m) (__vs-rt-nil) (-c2-get3 m k (__vs-rt-nil)))
                                               ks sn (+ i 1) v)))))
(defn prog--assoc-in--3 [m ks v] (prog-h-coll-associn m ks (prog-h-coll-pathn ks) 0 v))
;; get-in: core's get down the path; a nil on the way, or at the end, answers the not-found (nil at 2 operands); a
;; path that is not a sequential is an empty one
(defn prog-h-coll-getin [m0 ks nf]
  (let [kk (__vs-rt-seqkind ks)
        n (if (= kk 0) 0 (__vs-rt-seqn ks kk))]
    (loop [m m0 i 0]
      (if (< i n)
        (if (__vs-rt-nil? m) nf (recur (-c2-get3 m (__vs-rt-seqat ks kk i) (__vs-rt-nil)) (+ i 1)))
        (if (__vs-rt-nil? m) nf m)))))
(defn prog--get-in--2 [m ks] (prog-h-coll-getin m ks (__vs-rt-nil)))
(defn prog--get-in--3 [m ks nf] (prog-h-coll-getin m ks nf))
;; dissoc: nil answers nil; a map (a set included — its flag is not carried) loses the key's canonical entry (a
;; miss answers the map itself); anything else traps
(defn prog--dissoc--2 [m k]
  (if (__vs-rt-nil? m) (__vs-rt-nil) (if (__vs-rt-map? m) (__vs-rt-coll-map-dissoc m k) (__vs-rt-trap))))
;; disj: the same removal, the SET flag carried to the new root (a miss answers the set itself, already flagged)
(defn prog--disj--2 [c x]
  (if (__vs-rt-nil? c)
    (__vs-rt-nil)
    (if (__vs-rt-map? c)
      (let [flagged (__vs-rt-set? c)
            r (__vs-rt-coll-map-dissoc c x)]
        (if flagged (__vs-rt-set-flag r) r))
      (__vs-rt-trap))))
;; select-keys: a fresh map of the keys PRESENT in m (a key whose value is nil is kept); nil -> {}; a path that is
;; not a sequential selects nothing; a non-map m traps
(defn prog--select-keys--2 [m ks]
  (let [r0 (prog-h-coll-map0)]
    (if (__vs-rt-nil? m)
      r0
      (if (__vs-rt-map? m)
        (let [kk (__vs-rt-seqkind ks)
              n (if (= kk 0) 0 (__vs-rt-seqn ks kk))]
          (loop [i 0 r r0]
            (if (< i n)
              (let [k (__vs-rt-seqat ks kk i)]
                (recur (+ i 1) (if (__vs-rt-coll-map-has? m k) (__vs-rt-passoc r k (-c2-get3 m k (__vs-rt-nil))) r)))
              r)))
        (__vs-rt-trap)))))
;; subvec: the kernel's vec_slice [start, end) of a vector (end defaults to the count); a non-vector, a fraction or
;; an index out of range traps
(defn prog-h-coll-subvec [v a b] (if (__vs-rt-vec? v) (__vs-rt-vslice v a b) (__vs-rt-trap)))
(defn prog--subvec--2 [v a]
  (let [i (__vs-rt-idx a)
        n (__vs-rt-vcount v)]
    (prog-h-coll-subvec v i n)))
(defn prog--subvec--3 [v a b]
  (let [i (__vs-rt-idx a)
        j (__vs-rt-idx b)]
    (prog-h-coll-subvec v i j)))
;; THE ARRAYS — a program's mutable array is a builder: `make-array` [n] / [type n] n nil slots, `double-array` /
;; `int-array` / `long-array` [n] n slots of the number 0 (a negative n, or a fraction, traps); `aset` writes slot i
;; IN PLACE and answers the value (a non-array, or i outside its length, traps); `vs--apop` (a program's `(.pop a)`)
;; removes and answers the last item in place, nil when there is none (`vs--apush` stays a row: the compiler calls it)
(defn prog-h-coll-mkarr [nn x]
  (let [n (__vs-rt-idx nn)]
    (if (< n 0)
      (__vs-rt-trap)
      (let [a (__vs-rt-acc-sized n)]
        (loop [i 0]
          (if (< i n)
            (do (__vs-rt-accpush a x)
                (recur (+ i 1)))
            a))))))
(defn prog--make-array--1 [n] (prog-h-coll-mkarr n (__vs-rt-nil)))
(defn prog--make-array--2 [t n] (prog-h-coll-mkarr n (__vs-rt-nil)))
(defn prog--double-array--1 [n] (prog-h-coll-mkarr n 0))
(defn prog--int-array--1 [n] (prog-h-coll-mkarr n 0))
(defn prog--long-array--1 [n] (prog-h-coll-mkarr n 0))
(defn prog--aset--3 [a i v]
  (if (__vs-rt-acc? a) (__vs-rt-acc-set a (__vs-rt-idx i) v) (__vs-rt-trap)))
(defn prog--vs--apop--1 [a]
  (if (__vs-rt-acc? a) (if (__vs-rt-acc-empty? a) (__vs-rt-nil) (__vs-rt-acc-pop! a)) (__vs-rt-trap)))
;; ── F1 RETIREMENT family COLL ── end
;; ── F1 RETIREMENT family STATE (atoms, volatiles, watches and validators, dynamic bindings, fn objects (multimethods, vfn, closures), futures, try, meta, the kernel stats rows) ── begin
;; the kernel stats rows (a program spells them with the interop prefix) — `kr.memory_pages` (the linear memory's size in 64 KB pages), `kr.retire_diff_stats`
;; (the kernel retire of old against new keeping what keep reaches, its receipt [emitted refused-frees candidates
;; inconclusive overflow released]) and `kr.alloc_c15_audit` (the class-15 census [pages allocated allocated-bytes
;; free free-bytes unused bad-status locked tiling-violations unmerged-free-pairs largest-free data-size]): each
;; receipt read into a vector of numbers, then its block released. Throughout this block no `nil` literal is ever
;; evaluated: in a value position the emitter mints a fresh NIL block for one (runtime_box_nil, 32 B a call), so a
;; body answers an operand it already holds, or the rows' own nil (`__vs-rt-nil`, the 0 sentinel) where the value
;; matters (the 2-operand retire's keep: the kernel reads a NIL block as a version to keep)
(defn prog--js--kr-memory_pages--0 [] (__vs-rt-memory-pages))
(defn prog-h-state-retire-stats [old new keep]
  (let [s (__vs-rt-kstat-retire old new keep)
        v [(__vs-rt-kstat-at s 0) (__vs-rt-kstat-at s 1) (__vs-rt-kstat-at s 2)
           (__vs-rt-kstat-at s 3) (__vs-rt-kstat-at s 4) (__vs-rt-kstat-at s 5)]]
    (__vs-rt-kstat-free s)
    v))
(defn prog--js--kr-retire_diff_stats--2 [old new] (prog-h-state-retire-stats old new (__vs-rt-nil)))
(defn prog--js--kr-retire_diff_stats--3 [old new keep] (prog-h-state-retire-stats old new keep))
(defn prog--js--kr-alloc_c15_audit--0 []
  (let [s (__vs-rt-kstat-c15)
        v [(__vs-rt-kstat-at s 0) (__vs-rt-kstat-at s 1) (__vs-rt-kstat-at s 2) (__vs-rt-kstat-at s 3)
           (__vs-rt-kstat-at s 4) (__vs-rt-kstat-at s 5) (__vs-rt-kstat-at s 6) (__vs-rt-kstat-at s 7)
           (__vs-rt-kstat-at s 8) (__vs-rt-kstat-at s 9) (__vs-rt-kstat-at s 10) (__vs-rt-kstat-at s 11)]]
    (__vs-rt-kstat-free s)
    v))

;; `with-meta` / `meta` — the language's own model (phase_w1_types_test.vs: "VS's with-meta writes into a persistent
;; side table keyed by the symbol's string identity"): with-meta records the map and answers the value itself, meta
;; reads it back (nil when none). The table is the var registry under a private key no program can spell: 01 "mt:"
;; + the text for a string (a symbol, a keyword: identity is content), and for anything else the value's IDENTITY
;; (its address) in one minted leaf (`__vs-rt-meta-idkey` — one allocation, as the row's key was; spelling the
;; address here would box it and render it, two more blocks a call). The string key is minted by the boundary too
;; (`__vs-rt-meta-strkey`, the row's own $mklit + $scat): a core.vs string literal whose first byte is 01 reads as a
;; SYMBOL (a symbol is a string leaf that starts with byte 1) and compiled as an unresolved var. Only these two rows
;; read the key.
(defn prog-h-state-mtkey [x]
  (if (__vs-rt-str? x)
    (__vs-rt-meta-strkey x)
    (__vs-rt-meta-idkey x)))
(defn prog--with-meta--2 [x m]
  (__vs-rt-var-set! (prog-h-state-mtkey x) m)
  x)
(defn prog--meta--1 [x] (__vs-rt-var-find (prog-h-state-mtkey x)))

;; `thread-future` / `thread-spawn` — `(future body)` is `(thread-future (fn [] body))` and `(spawn body)` is
;; `(thread-spawn (fn [] body))` (macros.vs future-core / spawn-core): one thread on this leg, so the thunk runs NOW
;; and its value is held in a realized ref, an atom, which `deref` answers
(defn prog--thread-future [f] (__vs-rt-atom-new (__vs-rt-call0 f)))
(defn prog--thread-spawn [f] (__vs-rt-atom-new (__vs-rt-call0 f)))

;; ATOMS — the rows `swap!` (2-4 operands) `reset!` `compare-and-set!` `set-validator!` `get-validator` `add-watch`
;; `remove-watch`. Every write (swap!, reset!, a won compare-and-set!) is ONE protocol (the rows' $aset): the
;; validator on the new value first — the atom's aux meta map holds it under the STRING key "validator", and a
;; falsy verdict THROWS the program exception "Validator rejected reference state" (the atom keeps its value) —
;; then the kernel write, then the watches, then the committed write's retire. One thread, so no retry loop. The
;; value read for the protocol is the kernel's peek, `__vs-rt-atom-peek` (it marks nothing); reset! and a won compare-and-set! then mark
;; the atom's value (the caller holds what it installed — the retire keeps what an escape mark reaches).
(defn prog-h-state-validate [a v]
  (let [f (__vs-rt-atom-meta-get a "validator")]
    (if (__vs-rt-nil? f)
      f
      (if (__vs-rt-truthy? (__vs-rt-call1 f v))
        f
        (throw "Validator rejected reference state")))))
;; the WATCHES: the aux map's "watches" map key -> fn; each fn that is a closure is called (f key atom old new) —
;; a four-argument closure is armed over ONE packed vector (boot.wat $lk_clofill), so it is invoked with
;; [key atom old new] — after `new` became the atom's escape mark (a watch may keep it, then throw). The entries
;; are the map's [k v] items ($pitems of a map: a vector, or a set's builder, indexed alike); each entry a [k v]
;; vector; their count read once (`__vs-rt-state-fcount`: the one box the row's walk made). Answers w (dropped).
(defn prog-h-state-notify [a old nv]
  (let [w (__vs-rt-atom-meta-get a "watches")]
    (if (__vs-rt-map? w)
      (let [it (__vs-rt-items w)
            n (__vs-rt-state-fcount it)]
        (if (> n 0) (__vs-rt-atom-mark! a nv) w)
        (loop [i 0]
          (if (< i n)
            (let [e (__vs-rt-seqat it 1 i)
                  f (__vs-rt-seqat e 1 1)]
              (if (__vs-rt-clo? f) (__vs-rt-call1 f [(__vs-rt-seqat e 1 0) a old nv]) f)
              (recur (+ i 1)))
            w)))
      w)))
(defn prog-h-state-aset [a v]
  (prog-h-state-validate a v)
  (let [old (__vs-rt-atom-peek a)]
    (__vs-rt-atom-write! a v)
    (prog-h-state-notify a old v)
    (__vs-rt-atom-retire! a old v)
    v))
(defn prog--swap!--2 [a f] (prog-h-state-aset a (__vs-rt-call1 f (__vs-rt-atom-peek a))))
(defn prog--swap!--3 [a f x] (prog-h-state-aset a (__vs-rt-call2 f (__vs-rt-atom-peek a) x)))
(defn prog--swap!--4 [a f x y] (prog-h-state-aset a (__vs-rt-call3 f (__vs-rt-atom-peek a) x y)))
(defn prog--reset!--2 [a v]
  (let [r (prog-h-state-aset a v)]
    (__vs-rt-atom-mark! a (__vs-rt-atom-peek a))
    r))
(defn prog--compare-and-set!--3 [a old new]
  (if (= (__vs-rt-atom-peek a) old)
    (do (prog-h-state-aset a new)
        (__vs-rt-atom-mark! a (__vs-rt-atom-peek a))
        true)
    false))
;; the aux meta map, or a fresh one when the atom has none
(defn prog-h-state-meta [a]
  (let [m (__vs-rt-atom-meta a)]
    (if (__vs-rt-map? m) m (__vs-rt-map0))))
;; set-validator!: a non-nil f that rejects the atom's value runs the validator IN FORCE on that value (the row's
;; order: a rejection throws only when the old validator rejects it too), then installs f; answers nil
(defn prog--set-validator!--2 [a f]
  (if (__vs-rt-nil? f)
    f
    (if (__vs-rt-truthy? (__vs-rt-call1 f (__vs-rt-atom-peek a)))
      f
      (prog-h-state-validate a (__vs-rt-atom-peek a))))
  (__vs-rt-atom-meta-set! a (__vs-rt-passoc (prog-h-state-meta a) "validator" f))
  (__vs-rt-nil))
(defn prog--get-validator--1 [a] (__vs-rt-atom-meta-get a "validator"))
(defn prog--add-watch--3 [a key f]
  (let [m (prog-h-state-meta a)
        w0 (__vs-rt-atom-meta-get a "watches")
        w (if (__vs-rt-map? w0) w0 (__vs-rt-map0))]
    (__vs-rt-atom-meta-set! a (__vs-rt-passoc m "watches" (__vs-rt-passoc w key f)))
    a))
(defn prog--remove-watch--2 [a key]
  (let [m (__vs-rt-atom-meta a)
        w (__vs-rt-atom-meta-get a "watches")]
    (if (__vs-rt-map? w)
      (do (__vs-rt-atom-meta-set! a (__vs-rt-passoc m "watches" (__vs-rt-map-dissoc w key)))
          a)
      a)))

;; VOLATILES — `volatile!` `vreset!` `vswap!` (2-4 operands) over the kernel's own volatile block (the atom block
;; under the VOLATILE type-CID, which `deref` and `volatile?` read): the kernel write, no validator, no watch, no
;; retire; vreset! answers the value given, vswap! the value written
(defn prog--volatile!--1 [v] (__vs-rt-volatile-new v))
(defn prog--vreset!--2 [vol x]
  (__vs-rt-atom-write! vol x)
  x)
(defn prog--vswap!--2 [vol f]
  (let [n (__vs-rt-call1 f (__vs-rt-atom-peek vol))]
    (__vs-rt-atom-write! vol n)
    n))
(defn prog--vswap!--3 [vol f x]
  (let [n (__vs-rt-call2 f (__vs-rt-atom-peek vol) x)]
    (__vs-rt-atom-write! vol n)
    n))
(defn prog--vswap!--4 [vol f x y]
  (let [n (__vs-rt-call3 f (__vs-rt-atom-peek vol) x y)]
    (__vs-rt-atom-write! vol n)
    n))

;; DYNAMIC BINDINGS — `push-thread-bindings` `pop-thread-bindings` `get-thread-bindings` `with-bindings*`
;; `bound-fn*`. macros.vs `binding` is `(try (do (push-thread-bindings (hash-map "<var name>" v …)) body) (finally
;; (pop-thread-bindings)))`: a push SETS each named var in the var registry and remembers its previous value on the
;; binding stack (a builder of frames, each [name old …]), a pop restores the newest frame. A future's thunk runs at
;; once on this thread, so it sees the bindings in force. The snapshot is the bound vars' CURRENT values, a map
;; name -> value over every frame; bound-fn* answers a 'bfn ' fn object [that snapshot, f], which the fn-object call
;; legs push around each call.
(defn prog--push-thread-bindings--1 [m] (__vs-rt-bind-push m))
(defn prog--pop-thread-bindings--0 [] (__vs-rt-bind-pop))
(defn prog-h-state-bframe [fr r0]
  (loop [i 0 r r0]
    (if (__vs-rt-state-acc-has? fr i)
      (let [nm (__vs-rt-seqat fr 3 i)]
        (recur (+ i 2) (__vs-rt-passoc r nm (__vs-rt-var-find nm))))
      r)))
(defn prog-h-state-bsnap []
  (let [r0 (__vs-rt-map0)
        s (__vs-rt-bind-stack)]
    (loop [j 0 r r0]
      (if (__vs-rt-state-acc-has? s j)
        (recur (+ j 1) (prog-h-state-bframe (__vs-rt-seqat s 3 j) r))
        r))))
(defn prog--get-thread-bindings--0 [] (prog-h-state-bsnap))
(defn prog--with-bindings*--2 [m f]
  (__vs-rt-bind-push m)
  (let [r (__vs-rt-call0 f)]
    (__vs-rt-bind-pop)
    r))
(defn prog--bound-fn*--1 [f] (__vs-rt-bfn-new (prog-h-state-bsnap) f))

;; MULTIMETHODS — `(defmulti n d)` is `(def n (defmulti-create "n" d))` (a one-param dispatch fn: `vs--defmulti1`,
;; applied to the first argument only) and `(defmethod n v f…)` is `(defmethod-add n v (fn f…))` (macros.vs
;; expand-defmulti / defmethod-core): an 'mfn ' fn object [dispatch fn, methods map, first-arg-only, name] the
;; fn-object call legs dispatch through; defmethod-add assoc's v -> f into the block's methods map in place (the var
;; holds the block, so every caller sees the method) and answers the block; anything else walls
(defn prog--defmulti-create--2 [nm d] (__vs-rt-mfn-new d (__vs-rt-map0) false nm))
(defn prog--vs--defmulti1--2 [nm d] (__vs-rt-mfn-new d (__vs-rt-map0) true nm))
(defn prog--defmethod-add--3 [mf v f]
  (if (__vs-rt-mfn? mf)
    (__vs-rt-mfn-methods! mf (__vs-rt-passoc (__vs-rt-mfn-methods mf) v f))
    (__vs-rt-trap)))

;; `vs--closure` — $clolift's self-ref value `(vs--closure "<cid>" cap…)`: the closure block over the lifted def
;; `cid` with 0-4 captures (a self-referencing fn used as a value, `(fn walk [x] … (mapv walk x))`)
(defn prog--vs--closure--1 [c] (__vs-rt-clo-mk0 c))
(defn prog--vs--closure--2 [c a] (__vs-rt-clo-mk1 c a))
(defn prog--vs--closure--3 [c a b] (__vs-rt-clo-mk2 c a b))
(defn prog--vs--closure--4 [c a b d] (__vs-rt-clo-mk3 c a b d))
(defn prog--vs--closure--5 [c a b d e] (__vs-rt-clo-mk4 c a b d e))

;; `vs--try` [body handler finally] — the runtime of a program's `try` (the TRY rewrite): the body thunk runs under
;; the tag a program throw rides (`__vs-rt-try0`, the boundary's primitive: it answers a program exception's marker,
;; and lets a trip — a missing arm, a host throw — go on as it came); a program exception goes to the handler with
;; the thrown value, or with no handler is thrown again as it came. The finally thunk runs after the body or the
;; handler; leaving by an exception (no handler, the handler's own throw) skips it, as the row did.
(defn prog--vs--try [b h fin]
  (let [r0 (__vs-rt-try0 b)
        r (if (__vs-rt-thrown? r0)
            (if (__vs-rt-nil? h) (__vs-rt-rethrow r0) (__vs-rt-call1 h (__vs-rt-thrown-value r0)))
            r0)]
    (if (__vs-rt-nil? fin) fin (__vs-rt-call0 fin))
    r))
;; ── F1 RETIREMENT family STATE ── end
;; ── F1 RETIREMENT family MISC (symbols, keywords, `str`, clojure.string index-of / last-index-of / split-lines, the reader rows, regex, bigint) ── begin
;; `str` — the rows `str/0` … `str/8`: each operand's rendering (`__vs-rt-str1`: nil "", a symbol its ns/name, a
;; regex its source, a string itself, anything else pr-str's), joined left to right; `(str)` is the rendering of nil.
;; NO `nil` LITERAL in a value position anywhere in this block: the literal mints a fresh NIL block per evaluation
;; (`leg:runtime.box-nil` is uncached — the coordinator's measure, 2026-09-27), where the rows answered the 0 sentinel;
;; the bodies answer `(__vs-rt-nil)` (the 0 sentinel itself) or an operand they already hold
(defn prog--str--0 [] (__vs-rt-str1 (__vs-rt-nil)))
(defn prog--str--1 [a] (__vs-rt-str1 a))
(defn prog--str--2 [a b] (__vs-rt-scat (__vs-rt-str1 a) (__vs-rt-str1 b)))
(defn prog--str--3 [a b c] (__vs-rt-scat (prog--str--2 a b) (__vs-rt-str1 c)))
(defn prog--str--4 [a b c d] (__vs-rt-scat (prog--str--3 a b c) (__vs-rt-str1 d)))
(defn prog--str--5 [a b c d e] (__vs-rt-scat (prog--str--4 a b c d) (__vs-rt-str1 e)))
(defn prog--str--6 [a b c d e f] (__vs-rt-scat (prog--str--5 a b c d e) (__vs-rt-str1 f)))
(defn prog--str--7 [a b c d e f g] (__vs-rt-scat (prog--str--6 a b c d e f) (__vs-rt-str1 g)))
(defn prog--str--8 [a b c d e f g h] (__vs-rt-scat (prog--str--7 a b c d e f g) (__vs-rt-str1 h)))

;; keywords — the rows `keyword/1` `keyword/2`: a program keyword is the string ":name" / ":ns/name". A string
;; that starts with ':' is one already, any other string gains the ':'; nil answers nil; a non-string walls.
;; `keyword/2` joins ":" ns "/" name (nil ns: ":" name), each piece as `__vs-rt-scat` renders it (nil reads "null").
;; A string's length is read as a BOOL (`__vs-rt-strlen-gt?` s k: more than k bytes), never as a number: a row-made
;; number is a fresh INT32 box per call, where the rows read the length raw
(defn prog--keyword--1 [x]
  (if (__vs-rt-nil? x)
    (__vs-rt-nil)
    (if (__vs-rt-str? x)
      (if (if (__vs-rt-strlen-gt? x 0) (__vs-rt-str-byte? x 0 58) false)
        x
        (__vs-rt-scat ":" x))
      (__vs-rt-trap))))
(defn prog--keyword--2 [ns nm]
  (if (__vs-rt-nil? ns)
    (__vs-rt-scat ":" nm)
    (__vs-rt-scat (__vs-rt-scat ":" ns) (__vs-rt-scat "/" nm))))

;; symbols — the rows `symbol/1` `symbol/2` `namespace/1`: a symbol is the marker string \x01name or \x01ns\x00name.
;; `symbol/1` of a string splits it at its first '/' past byte 0 when a name follows ("a/b" is a/b; "/", "a/" and
;; "/a" stay one name); nil answers nil, a symbol itself, any other non-string walls. `namespace` of a symbol: the
;; bytes before its \x00; of a keyword string: those between the ':' and the first '/' past it when a name follows;
;; of anything else nil. `prog-h-misc-bidx`: the index of byte c in s at or after i0, else -1 (the bound is the
;; BOOL length test, so the walk mints no number: an index below 4096 crosses as a cached box). "k < n - 1" is
;; "more than k + 1 bytes"; the name after the '/' is the bytes from k + 1 to the end (`__vs-rt-ssub-r` s a 0)
(defn prog-h-misc-bidx [s c i0]
  (loop [i i0]
    (if (__vs-rt-strlen-gt? s i)
      (if (__vs-rt-str-byte? s i c) i (recur (+ i 1)))
      -1)))
(defn prog--symbol--1 [x]
  (if (__vs-rt-nil? x)
    (__vs-rt-nil)
    (if (__vs-rt-sym? x)
      x
      (if (__vs-rt-str? x)
        (let [k (prog-h-misc-bidx x 47 1)]
          (if (if (> k 0) (__vs-rt-strlen-gt? x (+ k 1)) false)
            (__vs-rt-mksym2 (__vs-rt-ssub x 0 k) (__vs-rt-ssub-r x (+ k 1) 0))
            (__vs-rt-mksym2 (__vs-rt-nil) x)))
        (__vs-rt-trap)))))
(defn prog--symbol--2 [ns nm] (__vs-rt-mksym2 ns nm))
(defn prog--namespace--1 [x]
  (if (__vs-rt-str? x)
    (if (__vs-rt-sym? x)
      (let [k (prog-h-misc-bidx x 0 1)]
        (if (< k 0) (__vs-rt-nil) (__vs-rt-ssub x 1 k)))
      (if (if (__vs-rt-strlen-gt? x 1) (__vs-rt-str-byte? x 0 58) false)
        (let [k (prog-h-misc-bidx x 47 2)]
          (if (if (< k 0) false (__vs-rt-strlen-gt? x (+ k 1))) (__vs-rt-ssub x 1 k) (__vs-rt-nil)))
        (__vs-rt-nil)))
    (__vs-rt-nil)))

;; clojure.string — the rows `index-of` `last-index-of` `split-lines`, over UTF-8 BYTES (program-runtime.wat's
;; recorded divergence: a byte index, JS's UTF-16 index for ASCII): the first / the last byte index where x occurs
;; in s, nil when none, both operands strings (anything else walls); `split-lines`: s split at "\n" with a \r
;; before each "\n" taken into it, trailing empty lines dropped (Java's String.split rule), as a vector
(defn prog--clojure-string--index-of [s x]
  (if (__vs-rt-str? s)
    (if (__vs-rt-str? x) (__vs-rt-str-find s x 0) (__vs-rt-trap))
    (__vs-rt-trap)))
(defn prog--clojure-string--last-index-of [s x]
  (if (__vs-rt-str? s)
    (if (__vs-rt-str? x) (__vs-rt-str-find-last s x) (__vs-rt-trap))
    (__vs-rt-trap)))
(defn prog--clojure-string--split-lines [s] (__vs-rt-cs-split s "\n" 1))

;; the reader rows — `read-string` s: the first form the compiler's reader reads from s (`__vs-rt-read-all`), as
;; the program value it denotes, nil when s holds none; `vs--readq` v (a quoted collection of more than 256 nodes
;; rides as its printed text, a vector of string chunks): the chunks joined into one string (a string passes
;; through), then the same read. A form's value (`prog-h-misc-form-val`): a 'list' FORM a kernel list, a 'vec ' a
;; vector, a 'map ' (flat k v, a later equal key winning) a map, a 'set ' a set, a 'keyw' block its ":ns/name"
;; text; symbols (marker strings), strings, numbers, bigints, regexes, booleans, nil as they are
(defn prog-h-misc-form-map [f]
  (loop [m (__vs-rt-map0) i 0]
    (if (__vs-rt-form-in? f (+ i 1))
      (recur (__vs-rt-passoc m (prog-h-misc-form-val (__vs-rt-fnth f i))
                             (prog-h-misc-form-val (__vs-rt-fnth f (+ i 1))))
             (+ i 2))
      m)))
(defn prog-h-misc-form-seq [f]
  (let [o (__vs-rt-accnew)]
    (loop [i 0]
      (if (__vs-rt-form-in? f i)
        (do (__vs-rt-accpush o (prog-h-misc-form-val (__vs-rt-fnth f i)))
            (recur (+ i 1)))
        o))
    (if (__vs-rt-form-tag? f 108)
      (__vs-rt-acclist o)
      (if (__vs-rt-form-tag? f 115) (__vs-rt-setof (__vs-rt-accvec o)) (__vs-rt-accvec o)))))
(defn prog-h-misc-form-val [f]
  (if (__vs-rt-raw? f)
    f
    (if (__vs-rt-kwblk? f)
      (__vs-rt-kw-text f)
      (if (__vs-rt-form? f)
        (if (__vs-rt-form-tag? f 109) (prog-h-misc-form-map f) (prog-h-misc-form-seq f))
        f))))
(defn prog-h-misc-read1 [s]
  (let [acc (__vs-rt-read-all s)]
    (if (= (__vs-rt-fc acc) 0) (__vs-rt-nil) (prog-h-misc-form-val (__vs-rt-fnth acc 0)))))
(defn prog--read-string--1 [s] (prog-h-misc-read1 s))
;; the chunks' total byte length; then each chunk's bytes written into ONE leaf of that length. The walk is bounded
;; by the BOOL `__vs-rt-vec-in?` (the row's vec_count, read raw); a chunk's length and the write position are
;; numbers (the row's raw i32s) — a chunk is at most 256 bytes, so a quote costs a few boxes per 256 bytes read
(defn prog-h-misc-join-len [v]
  (loop [i 0 t 0]
    (if (__vs-rt-vec-in? v i) (recur (+ i 1) (+ t (__vs-rt-strlen (__vs-rt-seqat v 1 i)))) t)))
(defn prog-h-misc-join [v]
  (if (__vs-rt-str? v)
    v
    (let [r (__vs-rt-strleaf (prog-h-misc-join-len v))]
      (loop [i 0 p 0]
        (if (__vs-rt-vec-in? v i) (recur (+ i 1) (__vs-rt-strput r p (__vs-rt-seqat v 1 i))) r)))))
(defn prog--vs--readq--1 [v] (prog-h-misc-read1 (prog-h-misc-join v)))

;; regex and bigint values — `vs--regex` s (a regex literal's lowering): the reader's 'rgxp' block for s;
;; `re-pattern` of a pattern is the pattern, of anything else that block (a non-string walls). `vs--bigint` s (a
;; bigint literal's lowering, and a quoted bigint's): the reader's canonical 'bign' block, a trailing N (the
;; literal's own text) dropped first. The BigInt row (`prog--js--BigInt--1`): a string reads as parseInt reads it
;; at radix 0 (the row's NAMED DIVERGENCE — no bigint rep on this path, so a value past 2^53 is the nearest
;; double), any other value is itself
(defn prog--vs--regex--1 [s] (__vs-rt-rgxl s))
(defn prog--re-pattern--1 [s] (if (__vs-rt-regex? s) s (__vs-rt-rgxl s)))
(defn prog--vs--bigint--1 [s]
  (if (if (__vs-rt-strlen-gt? s 1) (__vs-rt-str-last-byte? s 78) false)
    (__vs-rt-bigl (__vs-rt-ssub-r s 0 1))
    (__vs-rt-bigl s)))
(defn prog--js--BigInt--1 [x]
  (if (__vs-rt-raw? x) x (if (__vs-rt-str? x) (__vs-rt-pint x) x)))
;; ── F1 RETIREMENT family MISC ── end
