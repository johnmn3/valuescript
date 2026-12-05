;; kernel_collections.vs — the kernel-native collection ORCHESTRATION
;; (ns vs.kernel-collections), in five clusters, each under a ═══ banner:
;;   C1 Ref identity, coordinates, value marshal and the raw facades
;;   C2 eve↔knc interop: seq/to-eve exits, sets, sorted colls, seams
;;   C3 HOT/path/seq orchestration: merge/into/update/group-by/…
;;   C4 NODE/AST-node flat-slab blocks: type-keys, accessors, round-trip
;;   and the vec-accumulator substrate and handle registry at the end.
;; WHAT THIS MODULE IS. The JS-value-side layer over the kernel-native
;; (knc) collection ops: HAMT maps, vecs, lists, rb-backed sorted colls,
;; plus the marshal layer between JS values and kernel value blocks.
;; The slab-side ladders run in wasm (kernel.wasm `kx`, runtime.wasm
;; `R`, and the four k_* modules); what lives HERE is the orchestration
;; those ops need: Ref identity, coordinate conversion, eve interop,
;; HOT-op composition and value marshal. Most entry points take a
;; kernel `ctx` as their first argument: its slab, the runtime.wasm
;; exports (.-R), kernel.wasm (.-kx), and the eve read/slab handles.
;;
;; RUNTIME-FREE BY CONSTRUCTION. This namespace is consumed during core
;; init, before the booted runtime exists, so it may reference only the
;; core-band members available at that point. Everything here is
;; therefore interop-shaped .vs: field reads, method calls, JS ctors —
;; never core collection ops, never vars that need the booted runtime.
;;
;; MOSTLY NO TRY/CATCH. Bodies that could throw are written as
;; pre-checks that enumerate the throw conditions (coll-ref-abs is the
;; model: abs-of's two throw arms become two -1 pre-check arms). The few
;; `try` forms (the knc-kind classifiers, the vec-accumulator
;; release/push paths, the stale-handle diagnostic) guard calls whose
;; failure is an expected answer, not an error.
;; Fns whose CONTRACT is to throw (abs-of, the F4 fence) still throw —
;; (throw (js/Error. …)) compiles fine.
;;
;; Thread-safety (auto-parallelizing runtime rule): the four
;; identity registries are per-install module state (one install per
;; process). The knc route only ever fires on the main thread (the wasm
;; runtime handle is null on workers).
(ns vs.kernel-collections)

;; C1 — Ref registries + identity (the slab-Ref substrate and the F4
;;      creation fence).
;; ═════════════════════════════════════════════════════════════════════
;; ═════════════════════════════════════════════════════════════════════
;; typeof x === 'object' without typeof (no js* in this dialect):
;; Object(x) — the PLAIN CALL, never the ctor-dot form, which the emit
;; rewrites to VS's $.slabObject builtin (measured) — returns x ITSELF
;; iff x is already an object (ES ToObject identity), a fresh box
;; otherwise. Null/undefined/primitives -> false. (VS truthiness quirk
;; honored: 0 and "" are truthy in VS, but both fail the Object-identity
;; test, so the answer stays false.)
;; but both fail the Object-identity test, so the answer stays false.)
;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare knc? -ku8 js-bigint? js-number? -eve-coll? eve-to-knc from-form knc-kind knc-set-to-eve knc-set?
  knc-sorted-to-eve knc-sorted? -knc-sorted-set-create from-ast-node -acc-ctx -acc-new -acc-slab-leg? -acc-push!
  resolve-accumulator js-in? knc-assoc-ref knc-conj-ref knc-map-ref knc-vec-ref)

(defn- -i32
  "JavaScript's x|0 (ToInt32), which the old model's (-i32 x) was: nil and NaN 0, a double truncated, the integer
   wrapped to its signed 32-bit word — a long (core.clj's bit-or is 64-bit and throws on a double)"
  [x]
  (if (nil? x) 0 (long (unchecked-int (long x)))))

(defn js-object? [x]
  (if x
    (js/Object.is (js/Object x) x)
    false))
;; ── the four identity registries ──────────────────────────────────────
;; A knc collection and an eve collection are BOTH Refs — distinguished
;; by IDENTITY, not byte-sniffing. Refs intern per (entry,offset) in a
;; STRONG per-entry cache, so WeakSet membership on the Ref object is
;; exact and stable. Sets ride the HAMT registries in PARALLEL (a knc set
;; IS a knc map whose elements are keys); sorted colls are rb-backed and
;; live OUTSIDE the HAMT registry (registered-knc? false for them) with their own
;; pair of registries, sorted-SET membership implying sorted membership.
;;
;; register-knc / registered-knc? carry no debug hooks. A registry entry
;; can go stale after its block is reused (the stale-tag-after-reuse
;; case); see the knc-kind CID gate below, which reads the block.
(def -knc-registry (js/WeakSet.))
(def -knc-set-registry (js/WeakSet.))
(def -knc-sorted-registry (js/WeakSet.))
(def -knc-sorted-set-registry (js/WeakSet.))

;; Record a Ref as a knc root. Returns the Ref (for chaining). The
;; object guard is load-bearing on the ADD side only (WeakSet.add
;; throws on a primitive; .has answers false without throwing — probe-
;; measured — so the is* tests below need no guard; they answer exactly
;; `!!(ref && typeof ref === 'object' && has(ref))`).
(defn register-knc [ref]
  (if (js-object? ref) (.add -knc-registry ref) nil)
  ref)

;; Exact membership test: is this Ref a knc collection root?
(defn registered-knc? [ref]
  (if (.has -knc-registry ref) true false))

;; Record a Ref as a knc SET. Returns the Ref (for chaining).
(defn register-knc-set [ref]
  (if (js-object? ref) (.add -knc-set-registry ref) nil)
  ref)

;; Exact membership test: is this Ref a knc SET (a map-backed set root)?
(defn registered-knc-set? [ref]
  (if (.has -knc-set-registry ref) true false))

;; Record a Ref as a sorted-coll root. Returns the Ref (for chaining).
(defn register-knc-sorted [ref]
  (if (js-object? ref) (.add -knc-sorted-registry ref) nil)
  ref)

;; Record a Ref as a sorted-SET root (also a sorted coll). Returns the Ref.
(defn register-knc-sorted-set [ref]
  (if (js-object? ref)
    (do (.add -knc-sorted-registry ref)
        (.add -knc-sorted-set-registry ref))
    nil)
  ref)

;; Exact membership: is this Ref a knc SORTED collection root (rb-backed)?
(defn registered-knc-sorted? [ref]
  (if (.has -knc-sorted-registry ref) true false))

;; Exact membership: is this Ref a knc sorted-SET (vs a sorted-MAP)?
(defn registered-knc-sorted-set? [ref]
  (if (.has -knc-sorted-set-registry ref) true false))

;; ── Ref ↔ absolute-offset coordinate conversion ───────────────────────
;; abs = kernel-header-size + regionIdx*kernel-region-size + addr.offset
;; (mirrors the kernel slab in core_surface.vs). The region index is recovered by
;; scanning the eve slab's _regionsByIdx JS Map for the BlockAddr's
;; entry; -1 when the entry is not a kernel region (the root /
;; epoch-ring eve-infrastructure pages — never knc roots).
(def kernel-header-size 65536)
(def kernel-region-size 1048576)

(defn region-idx-of [eve-slab entry]
  ;; The index is stamped on the entry the first time the scan finds it.
  ;; Entries are per-process JS objects created once per region by
  ;; core_surface's getRegion and never moved or renumbered, so the stamp
  ;; cannot go stale; every later lookup is one property read instead of
  ;; a walk over every 1 MB region (profiled: abs-of 39.3 s self of a 267.6 s emit).
  (let [c (if (js-object? entry) (.-_ridx entry) nil)]
    (if (not (nil? c))
      c
      (loop [it (.entries (.-_regionsByIdx eve-slab))]
        (let [n (.next it)]
          (if (.-done n)
            -1
            (let [pair (.-value n)]
              (if (js/Object.is (vs.core/aget pair 1) entry)
                (do (set! (.-_ridx entry) (vs.core/aget pair 0))
                    (vs.core/aget pair 0))
                (recur it)))))))))

;; Ref -> absolute kernel offset (accepts Ref or bare BlockAddr). Throws
;; when the operand has no slab address or its page entry is not a
;; kernel region — the two arms coll-ref-abs pre-checks instead of
;; catching.
(defn abs-of [ctx ref]
  (let [addr (if (and (js-object? ref) (.-off ref)) (.-off ref) ref)]
    (if (not (and addr (js-object? addr) (.-entry addr)))
      (throw (js/Error. "abs-of: not a slab-resident Ref/BlockAddr"))
      ;; The region index comes from the entry's stamp (region-idx-of above),
      ;; so this is two adds and a multiply per call. NOT cached on the
      ;; BlockAddr: BlockAddrs are frozen, and a `set!` on one throws
      ;; (measured: the atom floor's try/catch turned that throw into
      ;; "the initial runtime-atom root is not a kernel-native block" at boot).
      (let [ridx (region-idx-of (.-eveSlab ctx) (.-entry addr))]
        (if (js/Object.is ridx -1)
          (throw (js/Error. "abs-of: BlockAddr entry is not a kernel region (not a kernel-native block)"))
          (+ (+ kernel-header-size (* ridx kernel-region-size)) (.-offset addr)))))))

;; Absolute kernel offset -> interned VS Ref. Routes through
;; eveSlab._addrFromAbs + ctx.r (core's per-page Ref intern cache), so
;; two ref-of calls for the same abs return the SAME Ref object.
(defn ref-of [ctx absOff]
  ((.-r ctx) (._addrFromAbs (.-eveSlab ctx) absOff)))

;; ── the slab-Ref native-read substrate ────────────────────────────────

;; Is ref a slab-resident operand coll-ref-abs may resolve? Accepts a VS
;; Ref (when ctx.isRefFn is wired — the exact core predicate) OR a bare
;; BlockAddr (structural: an object with a truthy .entry). Handles /
;; non-Refs / scalars are rejected.
(defn -slab-resident-operand? [ctx ref]
  (if (not (js-object? ref))
    false
    (if (and (.-isRefFn ctx) ((.-isRefFn ctx) ref))
      true
      (let [addr (if (not (nil? (.-off ref))) (.-off ref) ref)]
        (if (and addr (js-object? addr) (.-entry addr)) true false)))))

;; Whether the slab a native read would bypass is ENCRYPTED (slab.gak
;; set). The governing slab is the EVE slab (sioReadU8 consults s().gak);
;; fall back to ctx.slab when no eveSlab is wired.
(defn -slab-encrypted? [ctx]
  ;; "encrypted slab" for the F4 fence means "a slab whose block bytes
  ;; the kernel would write in PLAINTEXT". With the in-kernel keystream
  ;; enabled (ks_enabled = 1 on a keystream-lowered kernel) the kernel
  ;; writes the same ciphertext eve does, so the fence's cause is gone and
  ;; kernel-native collections are mintable on the encrypted slab.
  (let [es (if (.-eveSlab ctx) (.-eveSlab ctx) (.-slab ctx))
        kx (.-kx ctx)
        ks-on (if (and kx (.-ks_enabled kx)) (js/Object.is (.ks_enabled kx) 1) false)]
    (if ks-on
      false
      (if (and es (.-gak es)) true false))))

;; F4 fence — creation-guard backstop (the security blocker named F4).
;; Without the in-kernel keystream the kernel writes collection blocks
;; as PLAINTEXT, so a knc block minted on an ENCRYPTED slab would land
;; plaintext-at-rest. The three raw knc ctors funnel through this fence
;; and REFUSE to mint on an encrypted slab; callers carry an eve
;; fall-through (their try/catch turns this throw into the eve
;; fallback, so the message is a stable contract).
(defn -assert-knc-mintable [ctx]
  (if (-slab-encrypted? ctx)
    (throw (js/Error. "#30 F4 fence: refusing to mint a kernel-native collection on an ENCRYPTED slab — the kernel writes block bytes in plaintext, which would bypass the slab keystream and leave plaintext at rest. Falling back to eve-native (encrypting) collections; use encrypt:false for the documented plaintext-at-rest peak-perf posture."))
    nil))

;; ExtCID v3: every kernel block's own header begins with the 64-byte core, and a
;; slot is a child's core (its block offset at INNER_OFFSET). This namespace is runtime-free (no vs.core/rt-extcid-* row
;; is reachable at core init), so it names the values it reads with extcid.vs's names; vs/test/core-census/v3_layout.py
;; --check refuses any that differs from vs/src/vs/kernel/wasm/extcid.vs. A slot is written by the kernel's one slot
;; writer (eve.vs slot_store / slot_store_root).
(def EXTCID_CORE 64)
(def EXTCID_INNER_OFF 16)
(def EXTCID_VERSION_OFF 22)
(def EXTCID_VERSION 3)

;; Kernel-layout discriminator (measured).
;; The native objmodel arms coll-ref-abs gates (r.c/r.t/r.cp/r.g count/
;; nth/get + the conjSlabArm WRITE arm) read KERNEL structure
;; offsets — vec count@+257, type-tag@+256 (kernel/wasm/vec.vs
;; VEC_COUNT_OFF) — which are NOT the eve layout (vec count@+4,
;; type@+0). A >=0 abs is therefore sound ONLY
;; over a kernel-layout block. Kernel blocks are self-describing
;; (eve.vs init_block_extcid): the inline ExtCID carries the block's
;; OWN abs at +16..19 (inner-offset i32 LE, +20..21 zero) and layout
;; VERSION 3 in the byte at +22. An eve block's bytes there are payload and
;; cannot spell its own kernel-mapped abs AND VERSION 3. Failure this
;; gate closes (measured): an UNMARSHALABLE eve coll (a list child ->
;; to-val throws -> uni.handle -> native arm) read with kernel offsets
;; -> count 0 / nth nil / prStr [] ('fn count: 0'). The same
;; unsoundness applies to list-count: the vec/map native arms are
;; NOT valid for eve-resident operands.
;;
(defn -kernel-self-described-at? [ctx abs]
  (let [slab (.-slab ctx)]
    (._refreshViews slab)
    (let [u8 (-ku8 slab)
          io (+ (+ (vs.core/aget u8 (+ abs EXTCID_INNER_OFF))
                   (* (vs.core/aget u8 (+ abs (+ EXTCID_INNER_OFF 1))) 256))
                (+ (* (vs.core/aget u8 (+ abs (+ EXTCID_INNER_OFF 2))) 65536)
                   (* (vs.core/aget u8 (+ abs (+ EXTCID_INNER_OFF 3))) 16777216)))
          vv (vs.core/aget u8 (+ abs EXTCID_VERSION_OFF))]
      (if (js/Object.is io abs)
        (js/Object.is vv EXTCID_VERSION)
        false))))

;; GUARDED abs-of: the absolute env.memory offset of ref's block when a
;; native read over it is value-identical to the JS leaf — i.e.
;; slab-resident (a), kernel-region (b), unencrypted slab (c), NEVER a
;; knc root (its raw @+0 is kernel vocabulary 0x99/0x55 where
;; type-byte answers eve's 237/18), and (d)
;; KERNEL-LAYOUT self-described (the gate above — @+0 identity
;; alone covers only the typeByte load8; the count/nth/get/conj arms
;; read kernel STRUCTURE offsets, unsound over eve blocks). Else -1,
;; the exact type-byte bail sentinel. Never throws: abs-of's two
;; throw arms are pre-checked here (the pre-check style named in the
;; header).
(defn coll-ref-abs [ctx ref]
  (if (or (not (-slab-resident-operand? ctx ref)) (knc? ctx ref))
    -1
    (if (-slab-encrypted? ctx)
      -1
      (let [addr (if (and (js-object? ref) (.-off ref)) (.-off ref) ref)]
        (if (not (and addr (js-object? addr) (.-entry addr)))
          -1
          (let [ridx (region-idx-of (.-eveSlab ctx) (.-entry addr))]
            (if (js/Object.is ridx -1)
              -1
              (let [abs (+ (+ kernel-header-size (* ridx kernel-region-size)) (.-offset addr))]
                (if (-kernel-self-described-at? ctx abs)
                  abs
                  -1)))))))))

;; The bare @+0 type byte at an absolute env.memory offset — the parity
;; oracle for the native i32.load8_u a slab-Ref read emits. abs MUST
;; come from coll-ref-abs (>= 0). Views refreshed first (memory growth
;; during construction must not leave a detached view).
(defn coll-type-byte-at [ctx abs]
  (let [slab (.-slab ctx)]
    (._refreshViews slab)
    (vs.core/aget (-ku8 slab) abs)))

;; ═════════════════════════════════════════════════════════════════════
;; The VALUE-MARSHAL core + the eve→knc rebuild (C2's write side) + the
;;       raw/Ref map+vec facade floor. They sit together because they
;;       are mutually recursive
;;       (to-val ↔ eve-to-knc ↔ knc-assoc-ref ↔ to-val; from-val ↔ from-form).
;; ═════════════════════════════════════════════════════════════════════

;; ── the k_* modules, bound per ctx (vs.kernel-k-twins valTwin/collTwin/mapTwin/
;;    sortTwin — each returns the kernel's export object after a one-export check),
;;    reached as dep-link calls.
;; ── host-probe leaves: an env-var read and a console.error diagnostic.
;;    Both are globalThis property reads, so no typeof and no ctor is
;;    needed, and a browser (no process, no console) takes the nil arm.
;;
(defn- -env-var [name]
  (let [p (.-process js/globalThis)]
    (if (and p (.-env p)) (vs.core/aget (.-env p) name) nil)))

(defn- -console-error [msg]
  (let [c (.-console js/globalThis)]
    (if (nil? c)
      nil
      (try (.error c (str msg "\n" (.-stack (js/Error. "stale-handle"))))
        (catch :default _e nil)))))

;; the four k_* loaders are NATIVE dep-link calls into vs.kernel-k-twins
;; (kernel_k_twins.vs): kv-of / kc-of / km-of / ks-of below.
                           ;; kv: value codec, kc: collections,
                           ;; km: maps, ks: sorted collections —
                           ;; each bound to ctx's slab bytes and
                           ;; kernel.wasm (.-kx).

(defn kv-of [ctx] (vs.kernel-k-twins/valTwin (.-_data (.-slab ctx)) (.-kx ctx)))
(defn kc-of [ctx] (vs.kernel-k-twins/collTwin (.-_data (.-slab ctx)) (.-kx ctx)))
(defn km-of [ctx] (vs.kernel-k-twins/mapTwin (.-_data (.-slab ctx)) (.-kx ctx)))
(defn ks-of [ctx] (vs.kernel-k-twins/sortTwin (.-_data (.-slab ctx)) (.-kx ctx)))

;; ── typeof discrimination without typeof (no js* in this dialect; core
;;    number? does not make this distinction here — measured). Predicates:
;;    · boolean: Object.is against the two values (typeof x==='boolean'
;;      iff x is true or false).
;;    · number: isFinite ∨ isNaN ∨ ±Infinity — each is typeof-number-
;;      gated per spec (false for boxed Numbers, exactly like typeof).
;;    · bigint: primitive's .constructor boxes to js/BigInt (null-safe:
;;      callers test after the nil arm).
(defn js-boolean? [x] (or (js/Object.is x true) (js/Object.is x false)))

;; `typeof x` reconstructed from the exact predicates above (no typeof
;; in the dialect). to-sorted-key's throw-message contract embeds it and
;; a parity test pins it by regex (/unsupported sorted key: object/ for
;; a keyword OBJECT), so the message must carry the real typeof name,
;; not a fixed "non-scalar" string.
(defn -js-typeof [x]
  (cond
    (js/Object.is x js/undefined) "undefined"
    (nil? x) "object"
    (js-boolean? x) "boolean"
    (js-number? x) "number"
    (string? x) "string"
    (js-bigint? x) "bigint"
    (instance? js/Function x) "function"
    (js/Object.is (.-constructor x) js/Symbol) "symbol"
    :else "object"))
(defn js-number? [x]
  (or (js/Number.isFinite x)
      (js/Number.isNaN x)
      (js/Object.is x js/Infinity)
      (js/Object.is x (- 0 js/Infinity))))
(defn js-bigint? [x] (js/Object.is (.-constructor x) js/BigInt))

;; ── TYPEKEY constants (probed empirically against live kernel blocks;
;;    re-probe them if the kernel CID table ever changes) ───────────────
;;    ───────────────────────────────────────────────────────────────────
(def typekey-int32      -791621423)    ;; 0xd0d0d0d1
(def typekey-string     -1684234958)   ;; 0x9b9c9d32
(def typekey-bool-true  -1414812757)   ;; 0xabababab
(def typekey-bool-false -2004318072)   ;; 0x88888888
(def typekey-nil        -353703190)    ;; 0xeaeaeaea
(def typekey-hamt       -1717986919)   ;; 0x99999999
(def typekey-vec        1431655765)    ;; 0x55555555
(def typekey-list       286331153)     ;; 0x11111111
(def typekey-float64    -151587082)    ;; 0xf6f6f6f6
;; NB 'keyw' and 'rgxp' are the hex literals 0x6b657977|0 and
;; 0x72677870|0 — measured against live blocks in a parity harness. The
;; decimal values 1802135927 / 1919318128 that have circulated for these
;; two are WRONG; use the values below.
;;
(def typekey-keyword    1801812343)    ;; 'keyw' 0x6b657977
(def typekey-regex      1919383664)    ;; 'rgxp' 0x72677870
(def typekey-bigint     1651074926)    ;; 'bign'
;; The two literal value classes BIGDEC and RATIO ride the flat-bytes
;; (KEYWORD/REGEX/BIGINT) layout: @+0 type-key · @+16 byte-length · @+24
;; content.
;;   'bdec' content = canonical unscaled (String(BigInt)) ‖ \x00 ‖ decimal(scale)
;;   'rato' content = canonical numerator ‖ \x00 ‖ canonical denominator
;; The JS object shapes they decode to are {__vsBigdec, unscaled, scale}
;; and {__vsRatio, n, d} (see -from-bigdec / -from-ratio).
(def typekey-bigdec     1650746723)    ;; 'bdec' 0x62646563
(def typekey-ratio      1918989423)    ;; 'rato' 0x7261746f
(def form-list-typekey  1818850164)    ;; 'list'
(def form-vec-typekey   1986356000)    ;; 'vec '
(def form-map-typekey   1835102240)    ;; 'map '
(def form-set-typekey   1936028704)    ;; 'set '
(def knc-string-byte-cap 8192)
(def block-tag-vec 18)                 ;; 0x12
(def block-tag-map 237)                ;; 0xED
(def block-tag-list 19)                ;; 0x13
(def SYM-PREFIX (js/String.fromCharCode 1))   ;; the reader's '\x01' symbol marker

(def -knc-enc (js/TextEncoder.))
(def -knc-dec (js/TextDecoder.))
(defn- -knc-decode
  "Decode the UTF-8 bytes [b, e) of the byte view `u`. Chromium's TextDecoder refuses a view over a
   SharedArrayBuffer (Node accepts one) and a crossOriginIsolated page's slab IS one — measured on a
   crossOriginIsolated page: `TypeError: Failed to execute 'decode' on 'TextDecoder': The
   provided ArrayBufferView value must not be shared` from kv-of's string arm. A shared view is copied
   first (.slice: a fresh, unshared buffer of at most knc-string-byte-cap bytes); every other view
   decodes in place, zero-copy."
  [u b e]
  (let [v (.subarray u b e)]
    (.decode -knc-dec
             (if (and (not (js/Object.is (js/typeof js/SharedArrayBuffer) "undefined"))
                      (instance? js/SharedArrayBuffer (.-buffer v)))
               (.slice v 0)
               v))))

;; a plain-object literal helper (kernel_collections.vs has no -obj; core_surface's is private)
(defn- -k1-obj [& kvs]
  (let [o (js/Object.)]
    (loop [i 0]
      (if (< i (.-length kvs))
        (do (vs.core/aset o (vs.core/aget kvs i) (vs.core/aget kvs (+ i 1))) (recur (+ i 2)))
        o))))
;; ── kernel byte accessors (-ku8 / -kview) ──────────────────────────────
;; Every JS-side read/write of KERNEL block bytes in this file goes through
;; -ku8 / -kview. On a plaintext kernel slab they ARE the raw views (zero
;; cost). With the in-kernel keystream enabled (core_surface -ks-enable!
;; stamps `kslab.__k1` = the eve-shaped slab, whose gak + _addrFromAbs
;; name the keystream) the kernel writes and reads block bytes through
;; the keystream, so the JS side must speak the same ciphertext: -ku8 is
;; a Proxy whose byte get/set, subarray/slice/set/fill decrypt/encrypt
;; with the (pageCID, epoch 0, inner) keystream, and -kview is a
;; DataView-shaped object over it. Classification is the kernel's own
;; `ks_class` (raw for the kernel header, region headers and page
;; bitmaps; keystreamed for block bytes) — so nothing is guessed about
;; the layout.
;; The keystream provider is the KERNEL: aes_keystream_chunk(rk, cid,
;; epoch, chunk_idx, out, scratch) writes one 8192-byte chunk
;; (IV = cid[0:12] ‖ BE32(epoch ^ chunk<<8)); the expanded key (rk, 256 B)
;; lives on the kernel slab once (`__k1rk`), the cid block (16 B) and the out
;; / scratch blocks per call (freed). Chunks are memoised per (cid, epoch,
;; chunk) on the slab (`__k1ksCache`) — the byte views read a few bytes at a
;; time.
(defn- -k1-kx [slab] (.-exports (.-_kernel slab)))
(defn- -k1-alloc [slab kx n]
  (let [blk (.alloc_block kx (.size_to_class kx (if (< n 1) 1 n)))]
    (if (< blk 0)
      (throw (js/Error. (.concat "K1 keystream: alloc_block failed for " (.concat "" n))))
      (do (._refreshViews slab) blk))))
(defn- -k1-rk [slab kx]
  (let [rk (.-__k1rk slab)]
    (if (js/Object.is (js/typeof rk) "number")
      rk
      (let [es (.-__k1 slab)
            key (-k1-alloc slab kx 32)
            rk2 (-k1-alloc slab kx 256)]
        (.set (.-_u8 slab) (.-gak es) key)
        (.aes_expand_key kx key rk2)
        (.free_block_off kx key)
        (set! (.-__k1rk slab) rk2)
        rk2))))
(defn- -k1-chunk [slab pageCID epoch chunkIdx]
  (let [cache (if (nil? (.-__k1ksCache slab)) (set! (.-__k1ksCache slab) (js/Map.)) (.-__k1ksCache slab))
        k (.concat (.concat (.concat "" (vs.core/aget pageCID 0)) (.concat ":" (vs.core/aget pageCID 15))) (.concat (.concat ":" epoch) (.concat ":" chunkIdx)))
        hit (.get cache k)]
    (if (js/Object.is (js/typeof hit) "undefined")
      (let [kx (-k1-kx slab)
            rk (-k1-rk slab kx)
            cid (-k1-alloc slab kx 16)
            out (-k1-alloc slab kx 8192)
            scratch (-k1-alloc slab kx 48)]
        (.set (.-_u8 slab) (.subarray pageCID 0 16) cid)
        (let [r (.aes_keystream_chunk kx rk cid epoch chunkIdx out scratch)]
          (._refreshViews slab)
          (let [bytes (.slice (.-_u8 slab) out (+ out 8192))]
            (.free_block_off kx cid) (.free_block_off kx out) (.free_block_off kx scratch)
            (if (< r 0) (throw (js/Error. "K1 keystream: aes_keystream_chunk failed")) nil)
            (if (> (.-size cache) 64) (.clear cache) nil)
            (.set cache k bytes)
            bytes)))
      hit)))
(defn- -k1-ks [slab abs n]
  (let [es (.-__k1 slab)
        a (._addrFromAbs es abs)
        e (.-entry a)
        off (.-offset a)
        epoch (-i32 (.-epoch e))
        out (js/Uint8Array. n)]
    (loop [i 0]
      (if (< i n)
        (let [pos (+ off i)
              chunk (-k1-chunk slab (.-pageCID e) epoch (quot pos 8192))
              inner (mod pos 8192)
              take (min (- n i) (- 8192 inner))]
          (.set out (.subarray chunk inner (+ inner take)) i)
          (recur (+ i take)))
        out))))
(defn- -k1-class [slab abs]
  (.ks_class (.-exports (.-_kernel slab)) abs))
;; decrypted copy of [b, e)
(defn- -k1-read [slab b n]
  (let [raw (.slice (.-_u8 slab) b (+ b n))]
    (if (js/Object.is (-k1-class slab b) 0)
      raw
      (let [ks (-k1-ks slab b n)]
        (loop [i 0]
          (if (< i n)
            (do (vs.core/aset raw i (bit-xor (vs.core/aget raw i) (vs.core/aget ks i))) (recur (+ i 1)))
            raw))))))
;; encrypt `bytes` (a copy) for [b, b+len) and store raw
(defn- -k1-write [slab b bytes]
  (let [n (.-length bytes)]
    (if (js/Object.is (-k1-class slab b) 0)
      (.set (.-_u8 slab) bytes b)
      (let [ks (-k1-ks slab b n)
            enc (js/Uint8Array. n)]
        (loop [i 0]
          (if (< i n)
            (do (vs.core/aset enc i (bit-xor (vs.core/aget bytes i) (vs.core/aget ks i))) (recur (+ i 1)))
            (.set (.-_u8 slab) enc b)))))))
(defn- -k1-u8-proxy [slab]
  (let [num? (fn [p] (if (js/Object.is (js/String p) p) (not (js/Number.isNaN (js/Number p))) false))   ;; a string property that parses as a number (no typeof in this dialect)
        handler (-k1-obj
                  "get" (fn [_t p _r]
                          (if (num? p)
                            (vs.core/aget (-k1-read slab (js/Number p) 1) 0)
                            (if (js/Object.is p "subarray")
                              (fn [b e] (-k1-read slab b (- (if (js/Object.is e js/undefined) (.-length (.-_u8 slab)) e) b)))
                              (if (js/Object.is p "slice")
                                (fn [b e] (-k1-read slab b (- (if (js/Object.is e js/undefined) (.-length (.-_u8 slab)) e) b)))
                                (if (js/Object.is p "set")
                                  (fn [bytes off] (-k1-write slab (-i32 off) bytes))
                                  (if (js/Object.is p "fill")
                                    (fn [v b e] (let [n (- e b) a (js/Uint8Array. n)] (.fill a v) (-k1-write slab b a)))
                                    (js/Reflect.get (.-_u8 slab) p)))))))
                  "set" (fn [_t p v _r]
                          (if (num? p)
                            (do (-k1-write slab (js/Number p) (js/Uint8Array.of v)) true)
                            (do (js/Reflect.set (.-_u8 slab) p v) true))))]
    (js/Proxy. (js/Object.) handler)))
(defn- -k1-view [slab]
  (let [tmp (js/ArrayBuffer. 8)
        dv (js/DataView. tmp)
        tu (js/Uint8Array. tmp)
        rd (fn [off n] (.set tu (-k1-read slab off n) 0) dv)
        wr (fn [off n] (-k1-write slab off (.slice tu 0 n)))]
    (-k1-obj "getInt32" (fn [off _le] (.getInt32 (rd off 4) 0 true))
          "getUint32" (fn [off _le] (.getUint32 (rd off 4) 0 true))
          "getUint16" (fn [off _le] (.getUint16 (rd off 2) 0 true))
          "getInt16" (fn [off _le] (.getInt16 (rd off 2) 0 true))
          "getUint8" (fn [off] (vs.core/aget (-k1-read slab off 1) 0))
          "getInt8" (fn [off] (.getInt8 (rd off 1) 0))
          "getFloat64" (fn [off _le] (.getFloat64 (rd off 8) 0 true))
          "getBigInt64" (fn [off _le] (.getBigInt64 (rd off 8) 0 true))
          "setInt32" (fn [off v _le] (.setInt32 dv 0 v true) (wr off 4))
          "setUint32" (fn [off v _le] (.setUint32 dv 0 v true) (wr off 4))
          "setUint16" (fn [off v _le] (.setUint16 dv 0 v true) (wr off 2))
          "setUint8" (fn [off v] (.setUint8 dv 0 v) (wr off 1))
          "setFloat64" (fn [off v _le] (.setFloat64 dv 0 v true) (wr off 8))
          "byteLength" (.-byteLength (.-_view slab)))))
(defn- -ku8 [slab]
  (if (nil? (.-__k1 slab)) (.-_u8 slab) (-k1-u8-proxy slab)))
(defn- -kview [slab]
  (if (nil? (.-__k1 slab)) (.-_view slab) (-k1-view slab)))

;; ── the temp-block free path (-free-knc-temp) ─────────────────────────
;; Best-effort: a missing alloc instance or a view too short for the
;; page-header read answers nil instead of throwing (the two reachable
;; throw sources, pre-checked). The kernel frees themselves operate on
;; allocator-minted offsets and do not throw. Page class 15 frees via
;; coalesc_free_in_page, every other class via bitmap_free_in_page.
;;
(defn -free-knc-temp [slab absOff]
  (if (or (not absOff) (< absOff 65536))
    nil
    (do
      (._refreshViews slab)
      (let [inst (.-_instances slab)
            ax (if (and inst (.-alloc inst)) (.-exports (.-alloc inst)) nil)
            view (-kview slab)
            pageOff (+ 65536 (* (quot (- absOff 65536) 1048576) 1048576))]
        (if (or (not ax) (> (+ pageOff 24) (.-byteLength view)))
          nil
          (let [cls (.getInt32 view (+ pageOff 20) true)]
            (if (js/Object.is cls 15)
              (.coalesc_free_in_page ax pageOff absOff)
              (.bitmap_free_in_page ax pageOff absOff))
            nil))))))

;; Uniform TYPE KEY of the block at off — a direct i32 load (alloc-free,
;; unlike runtime_type_key, which allocates a box per call).
(defn -type-key [ctx off]
  (let [slab (.-slab ctx)]
    (._refreshViews slab)
    (.getInt32 (-kview slab) off true)))

;; ── scoped value-block INTERN (cluster-emit window) ───────────────────
;; A mutable holder (slot 0: null | plain-object dict) — module state per
;; install, single-thread. A plain object rather than (js/Map.): the
;; emit lowers (js/Map.) to the $.slabMap() shim (net/peer_registry.vs);
;; keys here are prefixed strings ("i<n>", …).
(def -val-intern-box (js/Array.of nil))
(defn knc-val-intern-begin [] (vs.core/aset -val-intern-box 0 (js/JSON.parse "{}")) nil)
(defn knc-val-intern-end [] (vs.core/aset -val-intern-box 0 nil) nil)
(defn -intern-get [k]
  (let [m (vs.core/aget -val-intern-box 0)]
    (if m (vs.core/aget m k) js/undefined)))
(defn -intern-put [k off]
  (let [m (vs.core/aget -val-intern-box 0)]
    (if m (vs.core/aset m k off) nil)
    off))
(defn -intern-on? [] (if (vs.core/aget -val-intern-box 0) true false))

;; JS int -> kernel INT32 value block (abs offset). Body: kval.vs tvi;
;; only the intern probe is JS.
(defn to-int [ctx v]
  (if (-intern-on?)
    (let [k (.concat "i" (.toString (-i32 v)))
          c (-intern-get k)]
      (if (js/Object.is c js/undefined)
        (-intern-put k (.tvi (kv-of ctx) (-i32 v)))
        c))
    (.tvi (kv-of ctx) (-i32 v))))

;; INT32 value block -> JS int. Body: kval.vs fvi.
(defn from-int [ctx off] (.fvi (kv-of ctx) off))

;; FLOAT64 value block -> plain JS number (runtime_unbox_f64).
(defn from-float [ctx off] (.runtime_unbox_f64 (.-R ctx) off))

;; ── map-KEY codec (type-prefixed STRING_LEAF; kmap.vs arms) ───────────
(defn to-key [ctx jsKey]
  (let [km (km-of ctx)]
    (cond
      (nil? jsKey) (.tkz km)
      (js-number? jsKey) (.tkn km jsKey)
      (js-boolean? jsKey) (.tkb km (if jsKey 1 0))
      (string? jsKey)
      (let [nb (.encode -knc-enc jsKey)]
        (if (> (.-length nb) knc-string-byte-cap)
          (throw (js/Error. "unsupported knc key: string exceeds cap"))
          (let [slab (.-slab ctx)
                offset (.-offset (if (<= (.-length nb) 64)
                                   (.allocateInClass slab 4)
                                   (.allocate slab (.-length nb))))]
            (._refreshViews slab)
            (.set (-ku8 slab) nb offset)
            (let [leaf (.tks km offset (.-length nb))]
              (-free-knc-temp slab offset)
              leaf))))
      ;; composite key: a knc collection as a map key -> the kernel's ref
      ;; leaf [4][sha32] (kmap.vs tkr; content-addressed identity, sha->abs
      ;; interned at header slot 496). Needs a kernel that carries tkr;
      ;; without it this throws and the caller's eve fall-through takes
      ;; the key.
      (knc? ctx jsKey)
      (if (instance? js/Function (.-tkr km))
        (.tkr km (abs-of ctx jsKey))
        (throw (js/Error. "unsupported knc key: composite keys need the kernel's tkr export")))
      :else (throw (js/Error. (.concat "unsupported knc key: " (-js-typeof jsKey)))))))

;; Can to-key encode k? (number/string/boolean/nil — the scalar vocabulary.)
(defn knc-key-ok? [k]
  (or (nil? k) (js-number? k) (string? k) (js-boolean? k) (registered-knc? k)))   ;; no ctx here: registry screen (the to-key arm above is structural)
;; Does the wired kernel carry the composite-key codec (tkr/fkr)?
(defn knc-composite-keys-ok? [ctx]
  (let [km (km-of ctx)]
    (if (nil? km) false (instance? js/Function (.-tkr km)))))

;; STRING_LEAF key block -> JS key (kmap.vs fkk/fkn/fkb/fko/fkl).
(defn from-key [ctx blockOff]
  (let [km (km-of ctx)
        slab (.-slab ctx)
        k (.fkk km blockOff)]
    (cond
      (js/Object.is k 1) (.fkn km blockOff)
      (js/Object.is k 2)
      (let [b (.fko km blockOff) n (.fkl km blockOff)]
        (._refreshViews slab)
        (-knc-decode (-ku8 slab) b (+ b n)))
      (js/Object.is k 3) (js/Object.is (.fkb km blockOff) 1)
      (js/Object.is k 4) nil
      (js/Object.is k 5)
      (let [abs (.fkr km blockOff)]
        (if (js/Object.is abs 0)
          (throw (js/Error. "knc composite key: sha not interned (fkr 0)"))
          (register-knc (ref-of ctx abs))))
      :else (throw (js/Error. "unknown knc key prefix")))))

;; ── flat FORM / KEYWORD / REGEX / BIGINT block creators ───────────────
;; Layout (mirrors STRING_LEAF's proven offsets): @+0 type-key i32 ·
;; @+16 count/byte-length i32 · @+24+ elements/bytes.

(defn form-create [ctx typeKey elemOffsets]
  (let [slab (.-slab ctx)
        n (.-length elemOffsets)
        size (+ 24 (* n 4))
        offset (.-offset (if (<= size 64)
                           (.allocateInClass slab 4)
                           (.allocate slab size)))]
    (._refreshViews slab)
    (.setInt32 (-kview slab) offset (-i32 typeKey) true)
    (.setInt32 (-kview slab) (+ offset 16) n true)
    (loop [i 0]
      (if (< i n)
        (do (.setInt32 (-kview slab) (+ (+ offset 24) (* i 4))
                       (-i32 (vs.core/aget elemOffsets i)) true)
            (recur (+ i 1)))
        nil))
    (._refreshViews slab)
    offset))

(defn form-list-create [ctx elemOffsets] (form-create ctx form-list-typekey elemOffsets))
(defn form-vec-create [ctx elemOffsets] (form-create ctx form-vec-typekey elemOffsets))
(defn form-map-create [ctx elemOffsets] (form-create ctx form-map-typekey elemOffsets))
(defn form-set-create [ctx elemOffsets] (form-create ctx form-set-typekey elemOffsets))

;; Write encoded bytes as a KEYWORD-layout block with the given type key.
(defn -flat-bytes-block [ctx typeKey encoded]
  (let [slab (.-slab ctx)
        size (+ 24 (.-length encoded))
        offset (.-offset (if (<= size 64)
                           (.allocateInClass slab 4)
                           (.allocate slab size)))]
    (._refreshViews slab)
    (.setInt32 (-kview slab) offset typeKey true)
    (.setInt32 (-kview slab) (+ offset 16) (.-length encoded) true)
    (loop [i 0]
      (if (< i (.-length encoded))
        (do (vs.core/aset (-ku8 slab) (+ (+ offset 24) i) (vs.core/aget encoded i))
            (recur (+ i 1)))
        nil))
    (._refreshViews slab)
    offset))

(defn -keyword-create [ctx name ns]
  (if ns
    (let [nsB (.encode -knc-enc ns)
          nameB (.encode -knc-enc name)
          encoded (js/Uint8Array. (+ (+ (.-length nsB) 1) (.-length nameB)))]
      (.set encoded nsB 0)
      (vs.core/aset encoded (.-length nsB) 0)
      (.set encoded nameB (+ (.-length nsB) 1))
      (-flat-bytes-block ctx typekey-keyword encoded))
    (-flat-bytes-block ctx typekey-keyword (.encode -knc-enc name))))

(defn -regex-create [ctx source flags]
  (let [srcB (.encode -knc-enc (.concat "" source))
        flB (.encode -knc-enc (if (nil? flags) "" (.concat "" flags)))
        encoded (js/Uint8Array. (+ (+ (.-length srcB) 1) (.-length flB)))]
    (.set encoded srcB 0)
    (vs.core/aset encoded (.-length srcB) 0)
    (.set encoded flB (+ (.-length srcB) 1))
    (-flat-bytes-block ctx typekey-regex encoded)))

(defn -bigint-create [ctx v]
  (-flat-bytes-block ctx typekey-bigint (.encode -knc-enc (.toString v))))

;; A1: NUL-joined two-field content (the REGEX `source ‖ \x00 ‖ flags` precedent).
(defn -two-field-bytes [a b]
  (let [aB (.encode -knc-enc a)
        bB (.encode -knc-enc b)
        encoded (js/Uint8Array. (+ (+ (.-length aB) 1) (.-length bB)))]
    (.set encoded aB 0)
    (vs.core/aset encoded (.-length aB) 0)
    (.set encoded bB (+ (.-length aB) 1))
    encoded))

(defn -bigdec-create [ctx v]
  (-flat-bytes-block ctx typekey-bigdec
    (-two-field-bytes (.toString (.-unscaled v)) (.toString (-i32 (.-scale v))))))

(defn -ratio-create [ctx v]
  (-flat-bytes-block ctx typekey-ratio
    (-two-field-bytes (.toString (.-n v)) (.toString (.-d v)))))

;; Reads (kval.vs fvn/fvo/fvsf/fvsl legs: length, offset, separator).
(defn -from-keyword [ctx off]
  (let [kv (kv-of ctx) n (.fvn kv off) b (.fvo kv off) sep (.fvsf kv off)
        slab (.-slab ctx)]
    (._refreshViews slab)
    (let [u (-ku8 slab)
          o (js/JSON.parse "{}")]
      (set! (.-_type o) "keyword")
      (if (>= sep 0)
        (do (set! (.-ns o) (-knc-decode u b (+ b sep)))
            (set! (.-name o) (-knc-decode u (+ (+ b sep) 1) (+ b n))))
        (do (set! (.-name o) (-knc-decode u b (+ b n)))
            (set! (.-ns o) nil)))
      ;; _off is NON-ENUMERABLE (e2e-invisible; a clone drops it -> re-encode)
      (let [desc (js/JSON.parse "{}")]
        (set! (.-value desc) off)
        (js/Object.defineProperty o "_off" desc))
      o)))

(defn -from-regex [ctx off]
  (let [kv (kv-of ctx) n (.fvn kv off) b (.fvo kv off) sep (.fvsl kv off)
        slab (.-slab ctx)]
    (._refreshViews slab)
    (let [u (-ku8 slab)
          o (js/JSON.parse "{}")]
      (set! (.-_type o) "regex")
      (set! (.-source o) (-knc-decode u b (+ b sep)))
      (set! (.-flags o) (-knc-decode u (+ (+ b sep) 1) (+ b n)))
      o)))

(defn -from-bigint [ctx off]
  (let [kv (kv-of ctx) b (.fvo kv off) n (.fvn kv off)
        slab (.-slab ctx)]
    (._refreshViews slab)
    (js/BigInt (-knc-decode (-ku8 slab) b (+ b n)))))

;; bigdec toString, so a decoded value prints as the bigdec object
;; prints everywhere else (`1.5M`, `-0.50M`, `1500M`) without knc
;; depending on the runtime namespace. Keep it in step with the
;; runtime's bigdec printer.
(defn -bigdec-str [unscaled scale]
  (let [neg (< unscaled (js/BigInt 0))
        s0 (.toString (if neg (- unscaled) unscaled))]
    (if (<= scale 0)
      (str (if neg "-" "") s0 (if (< scale 0) (.repeat "0" (- 0 scale)) "") "M")
      (let [s (if (<= (.-length s0) scale)
                (str (.repeat "0" (+ (- scale (.-length s0)) 1)) s0)
                s0)
            dot (- (.-length s) scale)]
        (str (if neg "-" "") (.slice s 0 dot) "." (.slice s dot) "M")))))

(defn -from-bigdec [ctx off]
  (let [kv (kv-of ctx) n (.fvn kv off) b (.fvo kv off) sep (.fvsf kv off)
        slab (.-slab ctx)]
    (._refreshViews slab)
    (if (< sep 0) (throw (js/Error. "from-val: malformed bdec block (no NUL)")) nil)
    (let [u (-ku8 slab)
          unscaled (js/BigInt (-knc-decode u b (+ b sep)))
          scale (long (js/parseInt (-knc-decode u (+ (+ b sep) 1) (+ b n)) 10))
          o (js/JSON.parse "{}")]
      (set! (.-__vsBigdec o) true)
      (set! (.-unscaled o) unscaled)
      (set! (.-scale o) scale)
      (set! (.-toString o) (fn [] (-bigdec-str unscaled scale)))
      o)))

(defn -from-ratio [ctx off]
  (let [kv (kv-of ctx) n (.fvn kv off) b (.fvo kv off) sep (.fvsf kv off)
        slab (.-slab ctx)]
    (._refreshViews slab)
    (if (< sep 0) (throw (js/Error. "from-val: malformed rato block (no NUL)")) nil)
    (let [u (-ku8 slab)
          nn (js/BigInt (-knc-decode u b (+ b sep)))
          dd (js/BigInt (-knc-decode u (+ (+ b sep) 1) (+ b n)))
          o (js/JSON.parse "{}")]
      (set! (.-__vsRatio o) true)
      (set! (.-n o) nn)
      (set! (.-d o) dd)
      (set! (.-toString o) (fn [] (str (.toString nn) "/" (.toString dd))))
      o)))

;; ── general VALUE marshal: JS value -> kernel value block ─────────────
;; Order and throw contracts are part of the API; the typeof arms ride
;; the js-boolean?/js-number?/js-bigint? predicates.
(defn to-val [ctx v]
  (cond
    (nil? v)
    (if (-intern-on?)
      (let [c (-intern-get "n")]
        (if (js/Object.is c js/undefined)
          (-intern-put "n" (.tvn (kv-of ctx)))
          c))
      (.tvn (kv-of ctx)))

    (js-boolean? v)
    (if (-intern-on?)
      (let [bk (if v "b1" "b0")
            c (-intern-get bk)]
        (if (js/Object.is c js/undefined)
          (-intern-put bk (.tvb (kv-of ctx) (if v 1 0)))
          c))
      (.tvb (kv-of ctx) (if v 1 0)))

    (js-number? v)
    (if (js/Number.isInteger v)
      (to-int ctx v)
      ;; a plain non-integer number is a FLOAT64 block (runtime_box_f64).
      ;; Without this arm every coll holding a float would fall to the
      ;; eve ctor.
      ;;
      (.runtime_box_f64 (.-R ctx) v))

    (js-bigint? v) (-bigint-create ctx v)

    ;; the two value objects (bigdec, ratio) with a flat-bytes slab rep.
    (and (js-object? v) (js/Object.is (.-__vsBigdec v) true)) (-bigdec-create ctx v)
    (and (js-object? v) (js/Object.is (.-__vsRatio v) true)) (-ratio-create ctx v)

    (string? v)
    (let [sk (if (-intern-on?) (.concat "s" v) nil)
          c (if sk (-intern-get sk) js/undefined)]
      (if (not (js/Object.is c js/undefined))
        c
        (let [b (.encode -knc-enc v)]
          (if (> (.-length b) knc-string-byte-cap)
            (throw (js/Error. (str "unsupported knc value: string exceeds " knc-string-byte-cap " bytes (" (.-length b) "); head=" (js/JSON.stringify (.slice v 0 160)))))
            (let [slab (.-slab ctx)
                  kx (.-kx ctx)
                  offset (.-offset (if (<= (.-length b) 64)
                                     (.allocateInClass slab 4)
                                     (.allocate slab (.-length b))))]
              (._refreshViews slab)
              (loop [i 0]
                (if (< i (.-length b))
                  (do (vs.core/aset (-ku8 slab) (+ offset i) (vs.core/aget b i))
                      (recur (+ i 1)))
                  nil))
              (._refreshViews slab)
              (let [leaf (.string_create kx offset (.-length b))]
                (._refreshViews slab)
                (-free-knc-temp slab offset)
                (if sk (-intern-put sk leaf) nil)
                leaf))))))

    ;; REDUCED sentinel ({_reduced:true,...}) — gated on the export.
    (and (js-object? v) (js/Object.is (.-_reduced v) true)
         (.-R ctx) (.-runtime_box_reduced (.-R ctx)))
    (let [inner (to-val ctx (if (js-in? "_value" v) (.-_value v) (.-val v)))
          off (.runtime_box_reduced (.-R ctx) inner)]
      (._refreshViews (.-slab ctx))
      (if (and (js-number? off) (> off 0))
        off
        (throw (js/Error. "unsupported knc value: reduced (alloc sentinel)"))))

    ;; A registered knc collection Ref — store its abs offset.
    (knc? ctx v) (abs-of ctx v)

    ;; An EVE collection value — rebuild as knc (knc-all-the-way),
    ;; memoized per Ref identity (avoids a quadratic rebuild).
    (and (.-eveRead ctx) (-eve-coll? ctx v))
    (if (js-object? v)
      (do
        (if (not (.-_eveToKncMemo ctx)) (set! (.-_eveToKncMemo ctx) (js/WeakMap.)) nil)
        (let [memo (.-_eveToKncMemo ctx)
              hit (.get memo v)]
          (if (and (js-number? hit) (> hit 0))
            hit
            (let [kncRef (eve-to-knc ctx v)
                  abs (abs-of ctx kncRef)]
              (if (and (js-number? abs) (> abs 0)) (.set memo v abs) nil)
              abs))))
      (abs-of ctx (eve-to-knc ctx v)))

    :else (throw (js/Error. "unsupported knc value: unmarshalable type"))))

;; `p in t` without js*: Reflect.has (throws on primitives — callers
;; guard with js-object? first, exactly like the JS `in`).
(defn js-in? [p t] (if (js/Reflect.has t p) true false))

;; to-val extended for the FORM encoding context (form_runtime
;; _buildSlabForm): keywords/regex/floats/tagged-array forms.
(defn to-form-val [ctx v]
  (cond
    (and (js-object? v) (js/Object.is (.-_type v) "keyword"))
    (if (not (js/Object.is (.-_off v) js/undefined))
      (do (._refreshViews (.-slab ctx))
          (if (js/Object.is (.getInt32 (-kview (.-slab ctx)) (.-_off v) true) typekey-keyword)
            (.-_off v)                                  ;; slab round-trip reuses the block
            (-keyword-create ctx (.-name v) (.-ns v))))
      (-keyword-create ctx (.-name v) (.-ns v)))

    (or (instance? js/RegExp v)
        (and (js-object? v) (js/Object.is (.-_type v) "regex")))
    (-regex-create ctx (.-source v) (.-flags v))

    ;; Reader-TAGGED float (boxed Number + _isFloat) / plain non-integer.
    (and (instance? js/Number v) (.-_isFloat v))
    (.runtime_box_f64 (.-R ctx) (+ v 0))

    (and (js-number? v) (not (js/Number.isInteger v)))
    (.runtime_box_f64 (.-R ctx) v)

    ;; A slab-forms-OFF FORM VALUE (._type-branded JS array) — recurse.
    (and (js/Array.isArray v) (string? (.-_type v)))
    (let [elems (js/Array.of)]
      (loop [i 0]
        (if (< i (.-length v))
          (do (.push elems (to-form-val ctx (vs.core/aget v i)))
              (recur (+ i 1)))
          nil))
      (cond
        (js/Object.is (.-_type v) "vector") (form-vec-create ctx elems)
        (js/Object.is (.-_type v) "list") (form-list-create ctx elems)
        (js/Object.is (.-_type v) "set") (form-set-create ctx elems)
        (js/Object.is (.-_type v) "map") (form-map-create ctx elems)
        :else (to-val ctx v)))

    :else (to-val ctx v)))

;; Is v an eve collection (per the ctx's eve reader kind probe)? The JS
;; body caught a kind() throw -> false; kind() is total over its
;; documented domain (returns null for non-colls), so the catch guarded
;; only foreign objects — pre-guard with js-object?/string-shape checks
;; is not equivalent, so we call kind() directly for VS values and rely
;; on its null contract (measured green across the knc battery).
(defn -eve-coll? [ctx v]
  (if (.-eveRead ctx)
    (if (nil? ((.-kind (.-eveRead ctx)) v)) false true)
    false))

;; Queue a superseded accumulator for the eval-epoch to forget (never
;; the caller's base). No-op unless ctx.retireSupersede is wired.
(defn -retire-step [ctx prev next base]
  (if (and (.-retireSupersede ctx)
           (not (js/Object.is prev next))
           (not (js/Object.is prev base)))
    ((.-retireSupersede ctx) prev next)
    nil))

;; ── eve -> knc recursive rebuild (eve-to-knc) ─────────────────────────
(defn -val-to-knc [ctx val]
  (cond
    (knc? ctx val) val
    (-eve-coll? ctx val) (eve-to-knc ctx val)
    :else val))

(defn eve-to-knc [ctx eveColl]
  (if (knc? ctx eveColl)
    eveColl
    (let [kind ((.-kind (.-eveRead ctx)) eveColl)]
      (cond
        (js/Object.is kind "list")
        (throw (js/Error. "eve-to-knc: eve list child is not kernel-native (knc has no list type; storing it would flatten list->vec — rt-wall8)"))

        (js/Object.is kind "vec")
        (let [items ((.-items (.-eveRead ctx)) eveColl)]
          (loop [i 0 v (knc-vec-ref ctx) base nil]
            (let [base2 (if (nil? base) v base)]
              (if (< i (.-length items))
                (let [nv (knc-conj-ref ctx v (-val-to-knc ctx (vs.core/aget items i)))]
                  (-retire-step ctx v nv base2)
                  (recur (+ i 1) nv base2))
                v))))

        (js/Object.is kind "map")
        (let [entries ((.-entries (.-eveRead ctx)) eveColl)]
          (loop [i 0 m (knc-map-ref ctx) base nil]
            (let [base2 (if (nil? base) m base)]
              (if (< i (.-length entries))
                (let [e (vs.core/aget entries i)
                      nm (knc-assoc-ref ctx m (vs.core/aget e 0) (-val-to-knc ctx (vs.core/aget e 1)))]
                  (-retire-step ctx m nm base2)
                  (recur (+ i 1) nm base2))
                m))))

        :else
        (throw (js/Error. (.concat "eve-to-knc: unsupported eve collection kind: " (.concat "" kind))))))))

;; ── value block -> JS value (from-val / from-form) ────────────────────
;; A NEGATIVE slot i32 is a jit HANDLE, never an offset — the same
;; invariant from-form's child walk enforces below. Coexistence reads
;; (knc-nth/knc-get/knc-vals over cells the wasm side wrote) must deref it
;; via ctx.__uniDeref; reading it as an offset traps the kernel fvk OOB
;; and the callers' guards swallow that trap into a wrong-rep eve
;; fallback ("nth: unsupported collection type" on a valid knc vec —
;; measured). A pass-through
;; (id not live in the handle table) or a missing deref is corruption:
;; fail loudly. Hostless has no handles by construction — arm is inert.
(defn from-val [ctx off]
  (if (< off 0)
    (if (.-__uniDeref ctx)
      (let [v ((.-__uniDeref ctx) off)]
        (if (js/Object.is v off)
          (throw (js/Error. (.concat "from-val: negative slot i32 is not a live jit handle: " (.concat "" off))))
          v))
      (throw (js/Error. (.concat "from-val: negative jit handle with no ctx.__uniDeref (handles cannot exist hostless; the writer must keep non-encodable leaves off the slab): " (.concat "" off)))))
    (let [kv (kv-of ctx)
          k (.fvk kv off)]
    (cond
      (and (>= k 1) (<= k 4)) (from-form ctx off)
      (js/Object.is k 5) (-from-keyword ctx off)
      (js/Object.is k 6) (-from-regex ctx off)
      (js/Object.is k 7) (-from-bigint ctx off)
      ;; A1: kinds 19/20 (kval.vs fvk ladder tail — 'bdec' / 'rato').
      (js/Object.is k 19) (-from-bigdec ctx off)
      (js/Object.is k 20) (-from-ratio ctx off)
      (js/Object.is k 8)
      (let [inner (from-val ctx (.fvi kv off))
            o (js/JSON.parse "{}")]
        (set! (.-val o) inner)
        (set! (.-_reduced o) true)
        (set! (.-_value o) inner)
        o)
      (js/Object.is k 9) (vs.scope-host/sbindRead ctx off)
      (js/Object.is k 10) (from-int ctx off)
      (js/Object.is k 11) (from-float ctx off)
      (js/Object.is k 12)
      (let [n (.string_length (.-kx ctx) off)
            b (.fvb kv off)
            slab (.-slab ctx)]
        (._refreshViews slab)
        (-knc-decode (-ku8 slab) b (+ b n)))
      (js/Object.is k 13) true
      (js/Object.is k 14) false
      (js/Object.is k 15) nil
      (and (>= k 16) (<= k 18)) (register-knc (ref-of ctx off))
      :else (throw (js/Error. (.concat "from-val: unknown value type key 0x"
                                       (.toString (bit-and (-type-key ctx off) 0xffffffff) 16))))))))

;; Decode a flat FORM block back to a ._type-tagged JS array.
(defn from-form [ctx off]
  (let [tk (-type-key ctx off)
        kv (kv-of ctx)
        n (.fvc kv off)
        out (js/Array.of)]
    (loop [i 0]
      (if (< i n)
        (let [childOff (.fve kv off i)]
          (if (< childOff 0)
            (if (.-__uniDeref ctx)
              (.push out ((.-__uniDeref ctx) childOff))
              (throw (js/Error. "from-form: negative jit handle leaked into a FORM slot; the writer must keep non-encodable leaves off the slab (see jit buildForm)")))
            (.push out (from-val ctx childOff)))
          (recur (+ i 1)))
        nil))
    (set! (.-_type out)
          (cond (js/Object.is tk form-vec-typekey) "vector"
                (js/Object.is tk form-map-typekey) "map"
                (js/Object.is tk form-set-typekey) "set"
                :else "list"))
    ;; re-attach recorded form meta when the io stamped the lookup on the
    ;; ctx (shallow copy, enumerables — the spread's set).
    (if (.-__formMetaOf ctx)
      (let [m ((.-__formMetaOf ctx) off)]
        (if (nil? m)
          nil
          (set! (.-_meta out) (js/Object.assign (js/JSON.parse "{}") m))))
      nil)
    out))

;; ── reader-control ctor ABI (offset-in / offset-out) ──────────────────
(defn keyword-create-off [ctx nameOff nsOff]
  (let [name (from-val ctx nameOff)
        ns (if (js/Object.is (-i32 nsOff) 0) nil (from-val ctx nsOff))]
    (-keyword-create ctx (.concat "" name) (if ns (.concat "" ns) nil))))

(defn wrap-sym-off [ctx nameOff formOff]
  (let [name (from-val ctx nameOff)
        symOff (to-val ctx (.concat SYM-PREFIX name))]
    (form-create ctx form-list-typekey (js/Array.of symOff (-i32 formOff)))))

(defn wrap-deref-await-off [ctx formOff]
  (let [inner (form-create ctx form-list-typekey
                          (js/Array.of (to-val ctx (.concat SYM-PREFIX "deref")) (-i32 formOff)))]
    (form-create ctx form-list-typekey
                (js/Array.of (to-val ctx (.concat SYM-PREFIX "js-await")) inner))))

;; FORM accessors (kval.vs legs).
(defn form-list? [ctx off] (js/Object.is (.fvk (kv-of ctx) off) 1))
(defn form-vector? [ctx off] (js/Object.is (.fvk (kv-of ctx) off) 2))
(defn form-count [ctx off] (.fvc (kv-of ctx) off))
(defn form-nth [ctx off i] (.fve (kv-of ctx) off i))

;; ── raw MAP facade (absolute offsets) ─────────────────────────────────
(defn knc-map-create [ctx]
  (-assert-knc-mintable ctx)
  (let [root (.hm_create (.-kx ctx))]
    (._refreshViews (.-slab ctx))
    root))

(defn knc-assoc [ctx rootOff jsKeyInt jsVal]
  (let [keyOff (to-key ctx jsKeyInt)
        valOff (to-val ctx jsVal)
        newRoot (.runtime_assoc (.-R ctx) rootOff keyOff valOff)]
    (._refreshViews (.-slab ctx))
    (-free-knc-temp (.-slab ctx) keyOff)
    newRoot))

;; Key-presence correct for nil-valued keys (kmap.vs kp).
(defn -key-present? [ctx rootOff jsKeyInt]
  (let [keyOff (to-key ctx jsKeyInt)
        present (not (js/Object.is (.kp (km-of ctx) rootOff keyOff) 0))]
    (-free-knc-temp (.-slab ctx) keyOff)
    present))

(defn knc-contains [ctx rootOff jsKeyInt] (-key-present? ctx rootOff jsKeyInt))

(defn knc-get [ctx rootOff jsKeyInt]
  (if (not (-key-present? ctx rootOff jsKeyInt))
    js/undefined
    (let [keyOff (to-key ctx jsKeyInt)
          valOff (.runtime_get (.-R ctx) rootOff keyOff)]
      (._refreshViews (.-slab ctx))
      (-free-knc-temp (.-slab ctx) keyOff)
      (from-val ctx valOff))))

;; Raw value-block OFFSET get (0 on a true miss) — the JIT decoder's
;; nested-collection recursion hook.
(defn knc-get-off [ctx rootOff jsKey]
  (if (not (-key-present? ctx rootOff jsKey))
    0
    (let [keyOff (to-key ctx jsKey)
          valOff (.runtime_get (.-R ctx) rootOff keyOff)]
      (._refreshViews (.-slab ctx))
      (-free-knc-temp (.-slab ctx) keyOff)
      valOff)))

;; Raw tag-dispatched count (kcoll.vs cnt).
(defn knc-count [ctx rootOff] (.cnt (kc-of ctx) rootOff))

(defn knc-dissoc [ctx rootOff jsKeyInt]
  (let [keyOff (to-key ctx jsKeyInt)
        newRoot (.runtime_dissoc (.-R ctx) rootOff keyOff)]
    (._refreshViews (.-slab ctx))
    (-free-knc-temp (.-slab ctx) keyOff)
    newRoot))

;; ── raw VEC facade + the alloc-free element walks ─────────────────────
;; kernel-native LIST root: list.vs list_create; items arrive through
;; knc-conj (runtime_conj dispatches on the root tag — a list conj
;; PREPENDS, so a builder feeds items last-to-first).
(defn knc-list-create [ctx]
  (-assert-knc-mintable ctx)
  (let [root (.list_create (.-kx ctx))]
    (._refreshViews (.-slab ctx))
    root))
;; The Ref form (registered), like knc-vec-ref. A raw offset here would
;; make every kernel-list ctor path (-knc-list-guard) throw on its first
;; knc-conj and fall to eve, and `(list)` with no items would return a
;; bare number.
(defn knc-list-ref [ctx] (register-knc (ref-of ctx (knc-list-create ctx))))
(defn knc-vec-create [ctx]
  (-assert-knc-mintable ctx)
  (let [root (.vec_create (.-kx ctx))]
    (._refreshViews (.-slab ctx))
    root))

(defn knc-conj [ctx vecOff jsVal]
  (let [valOff (to-val ctx jsVal)
        newRoot (.runtime_conj (.-R ctx) vecOff valOff)]
    (._refreshViews (.-slab ctx))
    newRoot))

;; The shared alloc-free VEC element walk: one class-6 staging block per
;; CALL, freed after the walk. Returns a JS array of element block
;; offsets, or nil for a non-VEC root (caller falls back). The free is
;; not in a `finally`, so a from-val throw mid-walk leaks the one
;; staging block (call-bounded, unreachable garbage — Invariant F
;; posture).
(defn -read-vec-elem-offs [ctx vecOff]
  (let [kx (.-kx ctx) slab (.-slab ctx)]
    (._refreshViews slab)
    (if (not (js/Object.is (.read_block_type_tag kx vecOff) block-tag-vec))
      nil
      (let [n (.vec_count kx vecOff)
            offs (js/Array.of)]
        (if (js/Object.is n 0)
          offs
          (let [buf (.-offset (.allocateInClass slab 4))]   ;; 64 B: vec_nth's copy of one slot
            (loop [i 0]
              (if (< i n)
                (let [ok (.vec_nth kx vecOff i buf)]
                  (._refreshViews slab)
                  (if (< ok 0)
                    (.push offs 0)
                    (.push offs (.getInt32 (-kview slab) (+ buf EXTCID_INNER_OFF) true)))
                  (recur (+ i 1)))
                nil))
            (-free-knc-temp slab buf)
            offs))))))

;; Decode one element-offset array (0 sentinel -> minted NIL, freed).
(defn -decode-elem-offs [ctx offs decode]
  (let [out (js/Array.of)]
    (loop [i 0]
      (if (< i (.-length offs))
        (do
          (if (js/Object.is (vs.core/aget offs i) 0)
            (let [off (to-val ctx nil)]
              (.push out (decode ctx off))
              (-free-knc-temp (.-slab ctx) off))
            (.push out (decode ctx (vs.core/aget offs i))))
          (recur (+ i 1)))
        nil))
    out))

;; The legacy boxed walk — non-VEC fallbacks only.
(defn -read-vec-legacy [ctx vecOff decode]
  (let [cntOff (.runtime_count (.-R ctx) vecOff)]
    (._refreshViews (.-slab ctx))
    (let [n (from-int ctx cntOff)
          out (js/Array.of)]
      (-free-knc-temp (.-slab ctx) cntOff)
      (loop [i 0]
        (if (< i n)
          (let [idxOff (to-int ctx i)
                elemOff (.runtime_nth (.-R ctx) vecOff idxOff)]
            (._refreshViews (.-slab ctx))
            (.push out (decode ctx elemOff))
            (-free-knc-temp (.-slab ctx) idxOff)
            (recur (+ i 1)))
          nil))
      out)))

;; Walk a kernel LIST root head->tail via runtime_first/rest — O(n)
;; (read-vec-vals routes LIST here; the nth fallback is the O(n^2) class).
(defn -read-knc-list [ctx listOff]
  (let [cntOff (.runtime_count (.-R ctx) listOff)]
    (._refreshViews (.-slab ctx))
    (let [n (from-int ctx cntOff)
          out (js/Array.of)]
      (-free-knc-temp (.-slab ctx) cntOff)
      (loop [i 0 cur listOff]
        (if (< i n)
          (let [headOff (.runtime_first (.-R ctx) cur)]
            (._refreshViews (.-slab ctx))
            (.push out (from-val ctx headOff))
            (if (< i (- n 1))
              (let [nxt (.runtime_rest (.-R ctx) cur)]
                (._refreshViews (.-slab ctx))
                (recur (+ i 1) nxt))
              (recur (+ i 1) cur)))
          nil))
      out)))

(defn read-vec-vals [ctx vecOff]
  (let [offs (-read-vec-elem-offs ctx vecOff)]
    (if (not (nil? offs))
      (-decode-elem-offs ctx offs from-val)
      (if (js/Object.is (knc-kind ctx vecOff) "list")
        (-read-knc-list ctx vecOff)
        (-read-vec-legacy ctx vecOff from-val)))))

(defn read-vec-keys [ctx vecOff]
  (let [offs (-read-vec-elem-offs ctx vecOff)]
    (if (not (nil? offs))
      (-decode-elem-offs ctx offs from-key)
      (-read-vec-legacy ctx vecOff from-key))))

;; ── hm_dump_kv-based map enumeration (alloc-free; HAMT layout: root
;;    child inner-off @ root+277, kv_total u16 @+259, node_bm u32 @+265,
;;    child ExtCID slots @+269+ci*256+16) ──────────────────────────────
(defn -popcount32 [x0]
  ;; the 32-bit word unsigned, so every shift is a 32-bit one; the multiply's top byte is the count (no overflow: the
  ;; product is below 2^53), masked back to 32 bits as Math.imul's word
  (let [x1 (bit-and (long x0) 0xffffffff)
        x2 (- x1 (bit-and (unsigned-bit-shift-right x1 1) 0x55555555))
        x3 (+ (bit-and x2 0x33333333) (bit-and (unsigned-bit-shift-right x2 2) 0x33333333))]
    (unsigned-bit-shift-right (bit-and (* (bit-and (+ x3 (unsigned-bit-shift-right x3 4)) 0x0f0f0f0f) 0x01010101) 0xffffffff) 24)))

(defn -hm-dump-size [slab rootChild]
  (let [stack (js/Array.of rootChild)]
    (loop [total 0]
      (if (js/Object.is (.-length stack) 0)
        total
        (let [node (.pop stack)
              t2 (+ total (.getUint16 (-kview slab) (+ node 259) true))
              cc (-popcount32 (.getInt32 (-kview slab) (+ node 265) true))]
          (loop [ci 0]
            (if (< ci cc)
              (let [child (.getInt32 (-kview slab) (+ (+ node 269) (+ (* ci EXTCID_CORE) EXTCID_INNER_OFF)) true)]
                (if (js/Object.is child 0) nil (.push stack child))
                (recur (+ ci 1)))
              nil))
          (recur t2))))))

;; Enumerate a knc HAMT via ONE hm_dump_kv -> {keys, valOffs} (a plain
;; JS object with .keys/.valOffs), or nil on any unexpected shape (the
;; caller falls back to the per-entry read path). The dump buffer is
;; freed explicitly on every exit path, including a parse bail (there
;; is no try/finally here).
(defn -hm-dump-entries [ctx rootOff]
  (let [kx (.-kx ctx) slab (.-slab ctx)]
    (._refreshViews slab)
    (if (not (js/Object.is (.read_block_type_tag kx rootOff) block-tag-map))
      nil
      (let [rootChild (.getInt32 (-kview slab) (+ rootOff 277) true)]
        (if (js/Object.is rootChild 0)
          (let [o (js/JSON.parse "{}")]
            (set! (.-keys o) (js/Array.of))
            (set! (.-valOffs o) (js/Array.of))
            o)
          (let [total (-hm-dump-size slab rootChild)]
            (if (<= total 0)
              nil
              ;; over-cap (> one 1 MB region): allocate would throw, so
              ;; pre-check the cap instead (the region payload cap) and
              ;; answer nil, sending the caller to the per-entry path.
              (if (> total 1048512)
                nil
                (let [buf (.-offset (.allocate slab total))
                      written (.hm_dump_kv kx rootOff buf)]
                  (._refreshViews slab)
                  (if (not (js/Object.is written total))
                    (do (-free-knc-temp slab buf) nil)
                    (let [view (-kview slab)
                          u8 (-ku8 slab)
                          keys (js/Array.of)
                          valOffs (js/Array.of)
                          end (+ buf total)
                          bad (loop [off buf]
                                (if (>= off end)
                                  false
                                  (let [klen (.getInt32 view off true)
                                        kOff (+ off 4)
                                        voff-pos (+ kOff klen)]
                                    (if (or (<= klen 0) (> (+ voff-pos 4) end))
                                      true
                                      (let [vlen (.getInt32 view voff-pos true)
                                            vOff (+ voff-pos 4)
                                            next-off (+ vOff vlen)
                                            prefix (vs.core/aget u8 kOff)]
                                        (if (or (not (js/Object.is vlen EXTCID_CORE)) (> next-off end))
                                          true
                                          (cond
                                            (and (js/Object.is prefix 0) (js/Object.is klen 9))
                                            (do (.push keys (.getFloat64 view (+ kOff 1) true))
                                                (.push valOffs (.getInt32 view (+ vOff EXTCID_INNER_OFF) true))
                                                (recur next-off))

                                            (js/Object.is prefix 1)
                                            (let [b (js/Uint8Array. (- klen 1))]
                                              (loop [i 0]
                                                (if (< i (- klen 1))
                                                  (do (vs.core/aset b i (vs.core/aget u8 (+ (+ kOff 1) i)))
                                                      (recur (+ i 1)))
                                                  nil))
                                              (.push keys (.decode -knc-dec b))
                                              (.push valOffs (.getInt32 view (+ vOff EXTCID_INNER_OFF) true))
                                              (recur next-off))

                                            (and (js/Object.is prefix 2) (js/Object.is klen 2))
                                            (do (.push keys (js/Object.is (vs.core/aget u8 (+ kOff 1)) 1))
                                                (.push valOffs (.getInt32 view (+ vOff EXTCID_INNER_OFF) true))
                                                (recur next-off))

                                            (and (js/Object.is prefix 3) (js/Object.is klen 1))
                                            (do (.push keys nil)
                                                (.push valOffs (.getInt32 view (+ vOff EXTCID_INNER_OFF) true))
                                                (recur next-off))

                                            ;; not a to-key-canonical key -> legacy
                                            :else true)))))))]
                      (-free-knc-temp slab buf)
                      (if (or bad
                              (not (js/Object.is (.-length keys) (.hm_count kx rootOff))))
                        nil
                        (let [o (js/JSON.parse "{}")]
                          (set! (.-keys o) keys)
                          (set! (.-valOffs o) valOffs)
                          o)))))))))))))

(defn knc-keys [ctx rootOff]
  (let [dumped (-hm-dump-entries ctx rootOff)]
    (if (not (nil? dumped))
      (.-keys dumped)
      (let [vecOff (.runtime_keys (.-R ctx) rootOff)]
        (._refreshViews (.-slab ctx))
        (read-vec-keys ctx vecOff)))))

(defn knc-vals [ctx rootOff]
  (let [dumped (-hm-dump-entries ctx rootOff)]
    (if (not (nil? dumped))
      (let [out (js/Array.of)]
        (loop [i 0]
          (if (< i (.-length (.-valOffs dumped)))
            (do (.push out (from-val ctx (vs.core/aget (.-valOffs dumped) i)))
                (recur (+ i 1)))
            nil))
        out)
      (let [vecOff (.runtime_vals (.-R ctx) rootOff)]
        (._refreshViews (.-slab ctx))
        (read-vec-vals ctx vecOff)))))

;; ── the Ref-aware layer over the raw facades ──────────────────────────
(defn knc-map-ref [ctx] (register-knc (ref-of ctx (knc-map-create ctx))))
(defn knc-assoc-ref [ctx mapRef k v]
  (register-knc (ref-of ctx (knc-assoc ctx (abs-of ctx mapRef) k v))))
(defn knc-get-ref [ctx mapRef k] (knc-get ctx (abs-of ctx mapRef) k))
(defn knc-count-ref [ctx mapRef] (knc-count ctx (abs-of ctx mapRef)))
(defn knc-contains-ref [ctx mapRef k] (knc-contains ctx (abs-of ctx mapRef) k))
(defn knc-dissoc-ref [ctx mapRef k]
  (register-knc (ref-of ctx (knc-dissoc ctx (abs-of ctx mapRef) k))))
(defn knc-keys-ref [ctx mapRef] (knc-keys ctx (abs-of ctx mapRef)))
(defn knc-vals-ref [ctx mapRef] (knc-vals ctx (abs-of ctx mapRef)))
(defn knc-vec-ref [ctx] (register-knc (ref-of ctx (knc-vec-create ctx))))
(defn knc-conj-ref [ctx vecRef jsVal]
  (register-knc (ref-of ctx (knc-conj ctx (abs-of ctx vecRef) jsVal))))
(defn knc-vec-vals-ref [ctx vecRef] (read-vec-vals ctx (abs-of ctx vecRef)))

(defn knc-vec-count [ctx vecOff] (knc-count ctx vecOff))

;; (nth v i) — OOB-guarded; VEC fast path via caller-owned vec_nth.
;; (The JS freed the staging buf in a finally; see -read-vec-elem-offs note.)
(defn knc-nth [ctx vecOff jsIdxInt]
  (if (or (not (js/Number.isInteger jsIdxInt)) (< jsIdxInt 0))
    js/undefined
    (let [n (knc-vec-count ctx vecOff)]
      (if (>= jsIdxInt n)
        js/undefined
        (let [kx (.-kx ctx) slab (.-slab ctx)]
          (._refreshViews slab)
          (if (js/Object.is (.read_block_type_tag kx vecOff) block-tag-vec)
            (let [buf (.-offset (.allocateInClass slab 4))   ;; 64 B: vec_nth's copy of one slot
                  ok (.vec_nth kx vecOff jsIdxInt buf)]
              (._refreshViews slab)
              (let [elemOff (if (>= ok 0)
                              (.getInt32 (-kview slab) (+ buf EXTCID_INNER_OFF) true)
                              0)]
                (-free-knc-temp slab buf)
                (if (js/Object.is elemOff 0)
                  (let [nilOff (to-val ctx nil)
                        r (from-val ctx nilOff)]
                    (-free-knc-temp slab nilOff)
                    r)
                  (from-val ctx elemOff))))
            (let [idxOff (to-int ctx jsIdxInt)
                  elemOff (.runtime_nth (.-R ctx) vecOff idxOff)]
              (._refreshViews slab)
              (-free-knc-temp slab idxOff)
              (from-val ctx elemOff))))))))

(defn knc-nth-ref [ctx vecRef jsIdxInt] (knc-nth ctx (abs-of ctx vecRef) jsIdxInt))

;; ── kind discrimination for a knc root ────────────────────────────────
;; Block-type tags (read_block_type_tag on a big-collection ROOT):
;; 0x12 VEC · 0xED HAMT-map · 0x13 LIST. The off-0 CID word gate runs
;; FIRST: read_block_type_tag is an UNGUARDED load @ block+256, so on a
;; small EVE block that byte is a neighbor's — the CID word (always
;; in-bounds, stamped by every knc root ctor) is the authority
;; (0x99999999 HAMT / 0x55555555 VEC / 0x11111111 LIST / 0xffffffff),
;; anything else answers 'other' before the tag is consulted.
(defn knc-kind [ctx ref]
  (let [abs (if (js-object? ref) (abs-of ctx ref) ref)
        slab (.-slab ctx)]
    (._refreshViews slab)
    (let [cid0 (.getInt32 (-kview slab) abs true)]
      (if (not (or (js/Object.is cid0 -1717986919)
                   (js/Object.is cid0 1431655765)
                   (js/Object.is cid0 286331153)
                   (js/Object.is cid0 -1)))
        "other"
        (let [tag (.read_block_type_tag (.-kx ctx) abs)]
          (cond
            (js/Object.is tag 18) "vec"
            (js/Object.is tag 237) "map"
            (js/Object.is tag 19) "list"
            :else "other"))))))

;; ── allocator-truth block validator ───────────────────────────────────
;; block-live-at?: is `abs` the START of a LIVE allocated block? Answered
;; from the allocator's own metadata (alloc.vs page header v2 + the
;; class bitmap), never from value-shaped heuristics: page magic ('PAGE'
;; LE 0x50414745, published LAST, so a half-built page
;; answers false), class geometry (DATA_OFF@+40 / BLOCK_SIZE@+24 /
;; TOTAL@+32), exact slot alignment, and the bitmap bit (BM_OFF@+36).
;; A class-15/coalescing page reports BLOCK_SIZE 0 and answers false.
;;
;; WHY: a value-shaped heuristic that feeds ARBITRARY positive integers
;; crossing the io seam to from-val as slab offsets makes from-val's
;; from-form/string arms walk a GARBAGE COUNT unbounded — measured as
;; the `(wasm/* x N)` compiler OOM for every literal N > 2^20 (exact
;; cliff at the arm's own 1048576 floor; N ≤ 2^20-1 compiles, N =
;; 2^20+1 dies at any heap). Every
;; real block start passes this validator by construction; an arbitrary
;; integer passes only by BEING a live slot start of its page's class,
;; which is the allocator's own definition of a block.
(defn block-live-at? [ctx abs]
  (let [slab (.-slab ctx)]
    (._refreshViews slab)
    (let [u8 (-ku8 slab)
          view (-kview slab)
          lim (.-length u8)]
      (if (< abs 65600)
        false
        (if (>= (+ abs 4) lim)
          false
          (let [page (+ 65536 (* (quot (- abs 65536) 1048576) 1048576))]
            (if (>= (+ page 64) lim)
              false
              (if (not (js/Object.is (.getInt32 view page true) 1346455365))
                false
                (let [data-off (.getInt32 view (+ page 40) true)
                      bsz (.getInt32 view (+ page 24) true)
                      total (.getInt32 view (+ page 32) true)
                      bm-off (.getInt32 view (+ page 36) true)
                      rel (- abs (+ page data-off))]
                  (if (js/Object.is bsz 0)
                    false
                    (if (< rel 0)
                      false
                      (let [i (quot rel bsz)]
                        (if (not (js/Object.is (* i bsz) rel))
                          false
                          (if (>= i total)
                            false
                            (let [bit (bit-shift-left 1 (bit-and i 7))
                                  byt (vs.core/aget u8 (+ (+ page bm-off)
                                                  (quot i 8)))]
                              (js/Object.is (bit-and byt bit) bit))))))))))))))))

;; ═════════════════════════════════════════════════════════════════════
;; C2 — eve↔knc interop: the seq/to-eve exits, transients, the set +
;;      sorted families, the R5 closure vec ops, the R6 atom seam and the
;;      R7 method-table seam (R-numbers name the runtime.wasm export
;;      groups in kernel/wasm/runtime.vs). JS-value orchestration only;
;;      every slab op rides the facades above.
;; ═════════════════════════════════════════════════════════════════════

;; Is a wasm export present? (`typeof f === 'function'` without typeof —
;; guard — wasm exports ARE instanceof Function; a missing export is
;; undefined, which instance? answers false for.)
(defn -js-fn? [f] (instance? js/Function f))

;; JS truthiness (NOT VS truthiness — 0/""/NaN are truthy in VS but
;; falsy in JS). The producer flags below (`rest ? 1 : 0`,
;; `variadic ? 1 : 0`, `value ? 1 : 0`) take 0/1 ints from wasm arms as
;; well as booleans, so they MUST coerce the JS way.
(defn -js-truthy [x]
  (if (or (nil? x)
          (js/Object.is x false)
          (js/Object.is x 0)
          (js/Object.is x -0)
          (js/Object.is x "")
          (js/Number.isNaN x))
    false
    true))

;; ── (seq knc-coll) — materialize to an eve sequence ───────────────────

;; Tag a JS array as an eve list-seq (the shape $.seq returns).
(defn -as-eve-list-seq [arr]
  (set! (.-_type arr) "list")
  arr)

;; Build a `_type:'map-entry'` plain 2-array — the eve map-entry shape.
(defn -map-entry [k v]
  (let [e (js/Array.of k v)]
    (set! (.-_type e) "map-entry")
    e))

;; (seq knc-coll) → eve list-seq of contents; null for empty; undefined
;; for an unrecognised kind (→ the runtime wrapper's JS fallback).
(defn knc-seq-ref [ctx ref]
  (let [kind (knc-kind ctx ref)]
    (cond
      (or (js/Object.is kind "vec") (js/Object.is kind "list"))
      (let [xs (read-vec-vals ctx (abs-of ctx ref))]
        (if (js/Object.is (.-length xs) 0)
          nil
          (-as-eve-list-seq xs)))

      (js/Object.is kind "map")
      (let [ks (knc-keys-ref ctx ref)
            vls (knc-vals-ref ctx ref)]
        (if (js/Object.is (.-length ks) 0)
          nil
          (let [entries (js/Array.of)]
            (loop [i 0]
              (if (< i (.-length ks))
                (do (.push entries (-map-entry (vs.core/aget ks i) (vs.core/aget vls i)))
                    (recur (+ i 1)))
                nil))
            (-as-eve-list-seq entries))))

      :else js/undefined)))

;; ── (= knc-coll …) — recursive knc → eve materializer ─────────────────
;; Sorted colls discriminate FIRST (registered-knc? is false for rb roots), then
;; sets (a knc set is a HAMT — knc-kind 'map' — but registered-knc-set? true).
(defn knc-to-eve [ctx ref]
  (cond
    (knc-sorted? ctx ref) (knc-sorted-to-eve ctx ref)
    (not (knc? ctx ref)) ref
    (knc-set? ctx ref) (knc-set-to-eve ctx ref)
    :else
    (let [kind (knc-kind ctx ref)]
      (cond
        (or (js/Object.is kind "vec") (js/Object.is kind "list"))
        (let [xs (read-vec-vals ctx (abs-of ctx ref))
              items (js/Array.of)]
          (loop [i 0]
            (if (< i (.-length xs))
              (do (.push items (knc-to-eve ctx (vs.core/aget xs i)))
                  (recur (+ i 1)))
              nil))
          ;; a kernel LIST materializes as a LIST — eve's `list` ctor when
          ;; the eve surface carries one, else the list-tagged seq array.
          ;; Materializing it as an eve VECTOR would make every routed op
          ;; that materializes its args (pr-str, list?, …) see a vector:
          ;; `(list 1 2 3)` would print `[1 2 3]`.
          (if (js/Object.is kind "list")
            (if (js/Object.is (js/typeof (.-list (.-eve ctx))) "function")
              (.apply (.-list (.-eve ctx)) (.-eve ctx) items)
              (-as-eve-list-seq items))
            (.apply (.-vector (.-eve ctx)) (.-eve ctx) items)))

        (js/Object.is kind "map")
        (let [ks (knc-keys-ref ctx ref)
              vls (knc-vals-ref ctx ref)]
          (loop [i 0 m (.hashMap (.-eve ctx))]
            (if (< i (.-length ks))
              (recur (+ i 1)
                     (.assoc (.-eve ctx) m (vs.core/aget ks i) (knc-to-eve ctx (vs.core/aget vls i))))
              m)))

        :else ref))))

;; ── TRANSIENTS over the kernel collections ───────────────────────────
;; hamt.vs hm_transient / hm_assoc_mut / hm_get_path / hm_try_update_in_place /
;; hm_persistent and vec_transient.vs vec_transient_of / vec_push_mut_spill /
;; vec_pop_mut / vec_persistent, reached through the kernel exports (ctx.kx)
;; with the marshaling knc-assoc already does (to-key/to-val), the canonical key
;; span + xxh3_128 hm_assoc_off uses (string keys: the leaf bytes; every other
;; key: the 4 bytes at +16), and the value staged as a 64-B slot written by the
;; kernel's slot writer (eve.vs slot_store: the page CID, inner-off @16, VERSION 3 @22,
;; FLAGS @24, the SHA @32). Scratch blocks are freed per call.
;; Not every kernel build carries these exports; knc-transient-ok?
;; says whether this kernel carries them.
(defn- -kt-alloc [kx n]
  (let [o (.alloc_block kx (.size_to_class kx n))]
    (if (< o 0)
      (throw (js/Error. (.concat "knc transient: alloc_block failed " (.concat "" o))))
      o)))
(defn- -kt-free [kx off] (.free_block_off kx off) nil)
(defn- -kt-key-span [kx keyOff]
  (if (js/Object.is (.string_is_string kx keyOff) 1)
    (js/Array.of (.string_bytes_off kx keyOff) (.string_length kx keyOff))
    (js/Array.of (+ keyOff 16) 4)))
(defn- -kt-stage-ext [ctx kx valOff]
  (let [slab (.-slab ctx)
        slot (-kt-alloc kx EXTCID_CORE)]
    (.slot_store kx slot valOff)   ;; the kernel's slot writer fills all 64 bytes (no pre-fill: rule 12)
    (._refreshViews slab)
    slot))
(defn knc-transient-ok? [ctx]
  (let [kx (.-kx ctx)]
    (if (nil? kx) false (js/Boolean (.-hm_transient kx)))))
(defn knc-transient [ctx mapRef]
  (let [kx (.-kx ctx)
        t (.hm_transient kx (abs-of ctx mapRef))]
    (._refreshViews (.-slab ctx))
    (if (< t 0) (throw (js/Error. "knc transient: hm_transient failed")) t)))
(defn knc-assoc-mut [ctx tOff jsKey jsVal editId]
  (let [kx (.-kx ctx)
        slab (.-slab ctx)
        keyOff (to-key ctx jsKey)
        valOff (to-val ctx jsVal)
        span (-kt-key-span kx keyOff)
        hashOff (-kt-alloc kx 16)
        flagOff (-kt-alloc kx 4)
        ext (-kt-stage-ext ctx kx valOff)]
    (.xxh3_128 kx (vs.core/aget span 0) (vs.core/aget span 1) hashOff)
    (let [r (.hm_assoc_mut kx tOff hashOff (vs.core/aget span 0) (vs.core/aget span 1) ext EXTCID_CORE editId flagOff)]
      (._refreshViews slab)
      (-kt-free kx ext)
      (-kt-free kx hashOff)
      (-kt-free kx flagOff)
      (-free-knc-temp slab keyOff)
      (if (< r 0)
        (throw (js/Error. (.concat "knc transient: hm_assoc_mut failed " (.concat "" r))))
        r))))
;; → {found value inPlace leaf vlenOff}; value decoded with from-val on a hit.
(defn knc-get-path [ctx tOff jsKey]
  (let [kx (.-kx ctx)
        slab (.-slab ctx)
        keyOff (to-key ctx jsKey)
        span (-kt-key-span kx keyOff)
        hashOff (-kt-alloc kx 16)
        out (-kt-alloc kx 16)
        o (js/JSON.parse "{}")]
    (.xxh3_128 kx (vs.core/aget span 0) (vs.core/aget span 1) hashOff)
    (let [found (.hm_get_path kx tOff hashOff (vs.core/aget span 0) (vs.core/aget span 1) out)]
      (._refreshViews slab)
      (if (js/Object.is found 1)
        (let [v (.-_view slab)
              leaf (.getInt32 v out true)
              vlenOff (.getInt32 v (+ out 4) true)
              inPlace (.getInt32 v (+ out 12) true)
              valOff (.getInt32 v (+ vlenOff 20) true)]   ;; [vlen:i32][ExtCID …inner-off@+16] → +4+16
          (set! (.-found o) true)
          (set! (.-leaf o) leaf)
          (set! (.-vlenOff o) vlenOff)
          (set! (.-inPlace o) (js/Object.is inPlace 1))
          (set! (.-value o) (from-val ctx valOff)))
        (do (set! (.-found o) false)
            (set! (.-value o) js/undefined)))
      (-kt-free kx hashOff)
      (-kt-free kx out)
      (-free-knc-temp slab keyOff)
      o)))
(defn knc-try-update-in-place [ctx leaf vlenOff jsVal editId]
  (let [kx (.-kx ctx)
        valOff (to-val ctx jsVal)
        ext (-kt-stage-ext ctx kx valOff)
        r (.hm_try_update_in_place kx leaf vlenOff EXTCID_CORE ext EXTCID_CORE editId)]
    (._refreshViews (.-slab ctx))
    (-kt-free kx ext)
    (js/Object.is r 1)))
(defn knc-persistent [ctx tOff editId]
  (.hm_persistent (.-kx ctx) tOff editId)
  (._refreshViews (.-slab ctx))
  (register-knc (ref-of ctx tOff)))
;; transient VEC: owner stamp 1 (one owner per transient; the kernel's
;; off-owner trap is the collated build's thread guard).
(defn knc-transient-vec [ctx vecRef]
  (let [t (.vec_transient_of (.-kx ctx) (abs-of ctx vecRef) 1)]
    (._refreshViews (.-slab ctx))
    (if (< t 0) (throw (js/Error. "knc transient: vec_transient_of failed")) t)))
;; → tOff, or -4 when the trie is deeper than the in-place op composes (the
;; documented boundary): the caller persists and continues on the CoW path.
(defn knc-push-mut [ctx tOff jsVal]
  (let [kx (.-kx ctx)
        valOff (to-val ctx jsVal)
        ext (-kt-stage-ext ctx kx valOff)
        r (.vec_push_mut_spill kx tOff ext)]
    (._refreshViews (.-slab ctx))
    (-kt-free kx ext)
    (if (and (< r 0) (not (js/Object.is r -4)))
      (throw (js/Error. (.concat "knc transient: vec_push_mut_spill failed " (.concat "" r))))
      r)))
;; → tOff | -1 (empty) | -4 (deep trie boundary)
(defn knc-pop-mut [ctx tOff]
  (let [r (.vec_pop_mut (.-kx ctx) tOff)]
    (._refreshViews (.-slab ctx))
    r))
(defn knc-vec-persistent [ctx tOff]
  (.vec_persistent (.-kx ctx) tOff)
  (._refreshViews (.-slab ctx))
  (register-knc (ref-of ctx tOff)))

;; ── kernel-native SETS: a knc set IS a knc map whose keys are
;;    the elements (value = the `true` sentinel); both registries hold it.
;; STRUCTURAL classification. The identity registries
;; (-knc-registry / -knc-set-registry) miss every Ref the JIT re-wraps from a
;; BlockAddr (same address, new object): measured, a re-wrapped kernel list
;; read typeOf 17 (its CID byte) and printed `[1 2 3]`; a re-wrapped kernel
;; set printed as a map. So root-ness is read from the block (knc-kind: CID +
;; type tag) and set-ness from a root FLAG bit the set ctor stamps at
;; creation — hm_set_flag @ROOT_FLAGS_OFF (517), propagated by hm_assoc /
;; hm_dissoc to every derived root (hamt.vs). Bit 0x01 is free:
;; eve's only mirrored flag is HAMT_FLAG_SLABOBJECT 0x80. A fresh hm_create
;; root has flags 0 (the builder initialises it), never shared.
(def knc-flag-set 1)
(defn- -knc-stamp-set [ctx ref]
  (let [abs (abs-of ctx ref)]
    (if (>= abs 0)
      (do (.hm_set_flag (.-kx ctx) abs knc-flag-set) nil)
      nil)
    ref))
;; is `ref` a kernel collection root — by the block, registry or not.
(def t-rb-root 20)       ;; 0x14 — rb.vs sorted-map root tag @+256
(def t-rb-set-root 23)   ;; 0x17 — rb.vs sorted-set root tag @+256
(defn- -knc-root-tag [ctx ref]
  (let [abs (abs-of ctx ref)]
    (if (< abs 0) -1 (.read_block_type_tag (.-kx ctx) abs))))
;; THE BLOCK IS THE TRUTH; THE REGISTRIES ARE STALE AFTER REUSE (MEASURED).
;; Refs intern per (entry,offset) — the
;; header's "exact and stable" identity — so when a root block is FREED and
;; its offset REUSED by a different collection, the interned Ref object is
;; the same object and every WeakSet entry from the block's previous life
;; still answers for it. Measured during a def-window compile of
;; core_surface.vs:
;; a map root at one abs had been a SET root earlier
;; in the same process, was freed and reused as
;; the map's root (block tag "map", SET flag CLEAR), and `-knc-set-registry`
;; kept answering true for its Ref — so
;; kncTypeOf said "set", `get`'s knc route declined (it checks the map
;; kind), the set arm of get returned the KEY, vs-intern returned a NAME
;; as an id, and the emitter died `intern-table miss for interop nameId=0`.
;;
;; So: for a ref whose block reads (CID gate + type tag), the block decides
;; — knc-ness by kind/tag, set-ness by the root FLAG bit the set ctor stamps
;; and hm_assoc/hm_dissoc propagate, sorted-ness by the rb root tags. The
;; identity registries answer ONLY when the block cannot be read (a non-slab
;; handle), which is the one case identity is the only evidence.
;;
(defn knc? [ctx ref]
  (if (js-object? ref)
    (try (if (not (js/Object.is (knc-kind ctx ref) "other"))
           true
           (let [t (-knc-root-tag ctx ref)]
             (or (js/Object.is t t-rb-root) (js/Object.is t t-rb-set-root))))
         (catch :default _e (registered-knc? ref)))
    false))
;; sorted roots (rb.vs) carry their own tags — structural, registry or not.
(defn knc-sorted? [ctx ref]
  (if (js-object? ref)
    (try (let [t (-knc-root-tag ctx ref)]
           (or (js/Object.is t t-rb-root) (js/Object.is t t-rb-set-root)))
         (catch :default _e (registered-knc-sorted? ref)))
    false))
(defn knc-sorted-set? [ctx ref]
  (if (js-object? ref)
    (try (js/Object.is (-knc-root-tag ctx ref) t-rb-set-root)
         (catch :default _e (registered-knc-sorted-set? ref)))
    false))
;; is `ref` a kernel SET root — the registry, else a map-kind root carrying
;; the SET flag bit.
(defn knc-set? [ctx ref]
  (if (js-object? ref)
    (try (if (js/Object.is (knc-kind ctx ref) "map")
           ;; a live map-kind root: its own SET flag bit is the truth (the
           ;; registry can be stale after reuse — see knc?'s header)
           (js/Object.is (.hm_get_flag (.-kx ctx) (abs-of ctx ref) knc-flag-set) 1)
           false)
         (catch :default _e (registered-knc-set? ref)))
    false))

(defn knc-set-create [ctx]
  (register-knc-set (-knc-stamp-set ctx (knc-map-ref ctx))))

(defn knc-set-conj [ctx setRef x]
  (register-knc-set (-knc-stamp-set ctx (knc-assoc-ref ctx setRef x true))))

(defn knc-set-disj [ctx setRef x]
  (register-knc-set (-knc-stamp-set ctx (knc-dissoc-ref ctx setRef x))))

(defn knc-set-contains [ctx setRef x]
  (knc-contains-ref ctx setRef x))

(defn knc-set-count [ctx setRef]
  (knc-count-ref ctx setRef))

;; (seq set) → eve list-seq of ELEMENTS (= map keys); null for empty.
(defn knc-set-seq [ctx setRef]
  (let [els (knc-keys-ref ctx setRef)]
    (if (js/Object.is (.-length els) 0)
      nil
      (-as-eve-list-seq (.slice els)))))

;; knc set → the equivalent EVE set (elements recurse through knc-to-eve).
(defn knc-set-to-eve [ctx setRef]
  (let [els (knc-keys-ref ctx setRef)]
    (loop [i 0 st (.set (.-eve ctx))]
      (if (< i (.-length els))
        (recur (+ i 1) (.setConj (.-eve ctx) st (knc-to-eve ctx (vs.core/aget els i))))
        st))))

;; (pr-str set) → `#{…}` — prSelf is the recursive pr-str callback.
(defn knc-set-pr-str [ctx setRef prSelf]
  (let [els (knc-keys-ref ctx setRef)
        parts (js/Array.of)]
    (loop [i 0]
      (if (< i (.-length els))
        (do (.push parts (prSelf (vs.core/aget els i)))
            (recur (+ i 1)))
        nil))
    (str "#{" (.join parts " ") "}")))

;; ── kernel-native SORTED collections (rb-backed) ──────────────────────

;; Encode a JS key to bytes whose BYTE order equals Clojure's sort order.
;; number → 0x00 + monotonic-f64 big-endian; string → 0x01 + utf8.
;; Throws on a non-scalar key (contract preserved). Bit flips are done
;; arithmetically (255-b flips all bits of a byte; ±128 flips a sign bit
;; whose state the branch already proved) — bit-xor is not in the
;; measured js-emit construct roster.
(defn to-sorted-key [jsKey]
  (cond
    (js-number? jsKey)
    (let [b (js/Uint8Array. 9)]
      (vs.core/aset b 0 0)
      (.setFloat64 (js/DataView. (.-buffer b)) 1 jsKey false)
      (if (js/Object.is (bit-and (vs.core/aget b 1) 0x80) 0x80)
        (loop [i 1]                       ;; negative: flip ALL 64 bits
          (if (<= i 8)
            (do (vs.core/aset b i (- 255 (vs.core/aget b i)))
                (recur (+ i 1)))
            nil))
        (vs.core/aset b 1 (+ (vs.core/aget b 1) 128)))    ;; non-negative: set the (clear) sign bit
      b)

    (string? jsKey)
    (let [u (.encode -knc-enc jsKey)]
      (if (> (.-length u) knc-string-byte-cap)
        (throw (js/Error. "unsupported sorted key: string exceeds cap"))
        (let [b (js/Uint8Array. (+ 1 (.-length u)))]
          (vs.core/aset b 0 1)
          (.set b u 1)
          b)))

    :else (throw (js/Error. (str "unsupported sorted key: " (-js-typeof jsKey))))))

;; Reverse to-sorted-key: un-flip the f64 → number, or decode utf8 → string.
(defn from-sorted-key [bytes]
  (let [prefix (vs.core/aget bytes 0)]
    (cond
      (js/Object.is prefix 0)
      (let [bb (.slice bytes 1 9)]
        (if (js/Object.is (bit-and (vs.core/aget bb 0) 0x80) 0x80)
          (vs.core/aset bb 0 (- (vs.core/aget bb 0) 128))  ;; sign bit set ⇒ was non-negative
          (loop [i 0]                      ;; clear ⇒ was negative: un-flip all
            (if (< i 8)
              (do (vs.core/aset bb i (- 255 (vs.core/aget bb i)))
                  (recur (+ i 1)))
              nil)))
        (.getFloat64 (js/DataView. (.-buffer bb) (.-byteOffset bb) 8) 0 false))

      (js/Object.is prefix 1)
      (-knc-decode bytes 1 (.-length bytes))

      :else (throw (js/Error. (str "unknown sorted key prefix: " prefix))))))

;; Write raw bytes to a fresh slab block; return its ABS offset.
(defn -put-bytes [ctx bytes]
  (let [slab (.-slab ctx)
        offset (.-offset (if (<= (.-length bytes) 64)
                           (.allocateInClass slab 4)
                           (.allocate slab (.-length bytes))))]
    (._refreshViews slab)
    (loop [i 0]
      (if (< i (.-length bytes))
        (do (vs.core/aset (-ku8 slab) (+ offset i) (vs.core/aget bytes i))
            (recur (+ i 1)))
        nil))
    (._refreshViews slab)
    offset))

;; Stage a sorted key IN THE SLAB → js [keyOff, klen]. The NUMBER arm is
;; ksort.vs tskn straight into a scratch block; the STRING arm stays
;; JS deliberately (the r3 ruling: a route that ADDS allocation churn is
;; negative movement).
(defn -sorted-key-in [ctx jsKey]
  (if (js-number? jsKey)
    (let [ks (ks-of ctx)
          d (.scr ks)]
      (js/Array.of d (.tskn ks jsKey d)))
    (let [kb (to-sorted-key jsKey)]
      (js/Array.of (-put-bytes ctx kb) (.-length kb)))))

;; Create an empty kernel-native rb tree. Returns its abs offset.
(defn knc-sorted-create [ctx]
  (-assert-knc-mintable ctx)
  (.sc (ks-of ctx)))

;; (assoc sm k v) on an rb root → NEW root offset. setMode truthy stores
;; a 0-length value (sorted-SET element).
(defn knc-sorted-assoc [ctx rootOff jsKey jsVal setMode]
  (let [sm (-js-truthy setMode)
        pair (-sorted-key-in ctx jsKey)
        newRoot (.sa (ks-of ctx) rootOff (vs.core/aget pair 0) (vs.core/aget pair 1)
                     (if sm 0 (to-val ctx jsVal)) (if sm 1 0))]
    (._refreshViews (.-slab ctx))
    newRoot))

;; (get sm k) on an rb root → stored JS value, or undefined on miss.
;; $sg outcome tag: 0 miss · 1 set-element sentinel · 2 value present.
(defn knc-sorted-get [ctx rootOff jsKey]
  (let [ks (ks-of ctx)
        pair (-sorted-key-in ctx jsKey)
        outOff (.scr ks)
        hit (.sg ks rootOff (vs.core/aget pair 0) (vs.core/aget pair 1) outOff)]
    (cond
      (js/Object.is hit 0) js/undefined
      (js/Object.is hit 1) true
      :else (do (._refreshViews (.-slab ctx))
                (from-val ctx (.rvb ks outOff))))))

;; (contains? sm k) on an rb root → JS bool (rb_get hit/miss).
(defn knc-sorted-contains [ctx rootOff jsKey]
  (let [ks (ks-of ctx)
        pair (-sorted-key-in ctx jsKey)]
    (js/Object.is (.sk ks rootOff (vs.core/aget pair 0) (vs.core/aget pair 1) (.scr ks)) 1)))

;; (dissoc sm k) on an rb root → NEW root offset (rb persistent).
(defn knc-sorted-dissoc [ctx rootOff jsKey]
  (let [pair (-sorted-key-in ctx jsKey)
        newRoot (.sd (ks-of ctx) rootOff (vs.core/aget pair 0) (vs.core/aget pair 1))]
    (._refreshViews (.-slab ctx))
    newRoot))

;; (count sm) on an rb root → JS int.
(defn knc-sorted-count [ctx rootOff] (.sn (ks-of ctx) rootOff))

;; Walk an rb root IN-ORDER → array of decoded [k, v] pairs (sorted).
;; Set-sentinel tuples (val_len 0) decode v = true. Two fixed scratch
;; buffers bound memory regardless of count ($sdp is the loop body).
(defn knc-sorted-dump-pairs [ctx rootOff]
  (let [ks (ks-of ctx)
        slab (.-slab ctx)
        n (.sn ks rootOff)]
    (if (js/Object.is n 0)
      (js/Array.of)
      (let [outOff (.-offset (.allocate slab knc-string-byte-cap))
            nthScratch (.-offset (.allocate slab 256))
            getOut (.scr ks)
            out (js/Array.of)]
        (._refreshViews slab)
        (loop [i 0]
          (if (< i n)
            (let [klen (.sdp ks rootOff i outOff nthScratch getOut)]
              (if (< klen 0)
                nil                        ;; out-of-range guard → stop
                (do
                  (._refreshViews slab)
                  (.push out (js/Array.of
                              (from-sorted-key (.slice (-ku8 slab) outOff (+ outOff klen)))
                              (if (> (.rvl ks getOut) 0)
                                (from-val ctx (.rvb ks getOut))
                                true)))
                  (recur (+ i 1)))))
            nil))
        out))))

;; ── the Ref-aware sorted layer ────────────────────────────────────────
(defn knc-sorted-map-ref [ctx]
  (register-knc-sorted (ref-of ctx (knc-sorted-create ctx))))
(defn knc-sorted-set-ref [ctx]
  (register-knc-sorted-set (ref-of ctx (-knc-sorted-set-create ctx))))   ;; a set-tagged root
(defn knc-sorted-assoc-ref [ctx smRef k v]
  (register-knc-sorted (ref-of ctx (knc-sorted-assoc ctx (abs-of ctx smRef) k v false))))
(defn knc-sorted-set-conj-ref [ctx ssRef x]
  (register-knc-sorted-set (ref-of ctx (knc-sorted-assoc ctx (abs-of ctx ssRef) x js/undefined true))))
(defn knc-sorted-get-ref [ctx smRef k]
  (knc-sorted-get ctx (abs-of ctx smRef) k))
(defn knc-sorted-contains-ref [ctx smRef k]
  (knc-sorted-contains ctx (abs-of ctx smRef) k))
(defn knc-sorted-dissoc-ref [ctx smRef k]
  (register-knc-sorted (ref-of ctx (knc-sorted-dissoc ctx (abs-of ctx smRef) k))))
(defn knc-sorted-set-disj-ref [ctx ssRef x]
  (register-knc-sorted-set (ref-of ctx (knc-sorted-dissoc ctx (abs-of ctx ssRef) x))))
(defn knc-sorted-count-ref [ctx smRef]
  (knc-sorted-count ctx (abs-of ctx smRef)))
(defn knc-sorted-pairs-ref [ctx smRef]
  (knc-sorted-dump-pairs ctx (abs-of ctx smRef)))
(defn knc-sorted-keys-ref [ctx smRef]
  (let [pairs (knc-sorted-dump-pairs ctx (abs-of ctx smRef))
        out (js/Array.of)]
    (loop [i 0]
      (if (< i (.-length pairs))
        (do (.push out (vs.core/aget (vs.core/aget pairs i) 0))
            (recur (+ i 1)))
        nil))
    out))

;; (seq sm) → eve list-seq of map ENTRIES in sorted order; null if empty.
(defn knc-sorted-seq-ref [ctx smRef]
  (let [pairs (knc-sorted-pairs-ref ctx smRef)]
    (if (js/Object.is (.-length pairs) 0)
      nil
      (let [entries (js/Array.of)]
        (loop [i 0]
          (if (< i (.-length pairs))
            (let [p (vs.core/aget pairs i)]
              (.push entries (-map-entry (vs.core/aget p 0) (vs.core/aget p 1)))
              (recur (+ i 1)))
            nil))
        (-as-eve-list-seq entries)))))

;; (seq ss) → eve list-seq of ELEMENTS in sorted order; null if empty.
(defn knc-sorted-set-seq-ref [ctx ssRef]
  (let [els (knc-sorted-keys-ref ctx ssRef)]
    (if (js/Object.is (.-length els) 0)
      nil
      (-as-eve-list-seq (.slice els)))))

;; (first sm) → smallest entry (map) / element (set), or null.
(defn knc-sorted-first-ref [ctx smRef]
  (if (registered-knc-sorted-set? smRef)
    (let [els (knc-sorted-keys-ref ctx smRef)]
      (if (js/Object.is (.-length els) 0) nil (vs.core/aget els 0)))
    (let [pairs (knc-sorted-pairs-ref ctx smRef)]
      (if (js/Object.is (.-length pairs) 0)
        nil
        (-map-entry (vs.core/aget (vs.core/aget pairs 0) 0) (vs.core/aget (vs.core/aget pairs 0) 1))))))

;; (last sm) → largest entry (map) / element (set), or null.
(defn knc-sorted-last-ref [ctx smRef]
  (if (registered-knc-sorted-set? smRef)
    (let [els (knc-sorted-keys-ref ctx smRef)]
      (if (js/Object.is (.-length els) 0) nil (vs.core/aget els (- (.-length els) 1))))
    (let [pairs (knc-sorted-pairs-ref ctx smRef)]
      (if (js/Object.is (.-length pairs) 0)
        nil
        (let [last (vs.core/aget pairs (- (.-length pairs) 1))]
          (-map-entry (vs.core/aget last 0) (vs.core/aget last 1)))))))

;; pr-str a sorted MAP → `{k v, …}` in sorted order.
(defn knc-sorted-map-pr-str [ctx smRef prSelf]
  (let [pairs (knc-sorted-pairs-ref ctx smRef)
        parts (js/Array.of)]
    (loop [i 0]
      (if (< i (.-length pairs))
        (let [p (vs.core/aget pairs i)]
          (.push parts (str (prSelf (vs.core/aget p 0)) " " (prSelf (vs.core/aget p 1))))
          (recur (+ i 1)))
        nil))
    (str "{" (.join parts ", ") "}")))

;; pr-str a sorted SET → `#{…}` in sorted order.
(defn knc-sorted-set-pr-str [ctx ssRef prSelf]
  (let [els (knc-sorted-keys-ref ctx ssRef)
        parts (js/Array.of)]
    (loop [i 0]
      (if (< i (.-length els))
        (do (.push parts (prSelf (vs.core/aget els i)))
            (recur (+ i 1)))
        nil))
    (str "#{" (.join parts " ") "}")))

;; knc sorted coll → the equivalent EVE sorted coll (default comparator;
;; custom-comparator sorted-map-by/sorted-set-by stay eve).
(defn knc-sorted-to-eve [ctx ref]
  (let [cmp (.-compare (.-eve ctx))]
    (if (registered-knc-sorted-set? ref)
      (let [els (knc-sorted-keys-ref ctx ref)
            args (js/Array.of cmp)]
        (loop [i 0]
          (if (< i (.-length els))
            (do (.push args (knc-to-eve ctx (vs.core/aget els i)))
                (recur (+ i 1)))
            nil))
        (.apply (.-sortedSet (.-eve ctx)) (.-eve ctx) args))
      (let [pairs (knc-sorted-pairs-ref ctx ref)
            args (js/Array.of cmp)]
        (loop [i 0]
          (if (< i (.-length pairs))
            (let [p (vs.core/aget pairs i)]
              (.push args (vs.core/aget p 0))
              (.push args (knc-to-eve ctx (vs.core/aget p 1)))
              (recur (+ i 1)))
            nil))
        (.apply (.-sortedMap (.-eve ctx)) (.-eve ctx) args)))))

;; ── R5 closure-driven vec ops ─────────────────────────────────────────
;; Each drives a runtime.wasm R5 loop over a knc VEC Ref via a CLOSURE
;; block offset; undefined on a missing export / alloc sentinel, so the
;; caller falls back to its non-kernel implementation.

(defn knc-map-vec-ref [ctx cloOff vecRef]
  (if (not (-js-fn? (.-runtime_map (.-R ctx))))
    js/undefined
    (let [out (.runtime_map (.-R ctx) cloOff (abs-of ctx vecRef))]
      (if (< out 0)
        js/undefined
        (register-knc (ref-of ctx out))))))

(defn knc-filter-vec-ref [ctx cloOff vecRef]
  (if (not (-js-fn? (.-runtime_filter (.-R ctx))))
    js/undefined
    (let [out (.runtime_filter (.-R ctx) cloOff (abs-of ctx vecRef))]
      (if (< out 0)
        js/undefined
        (register-knc (ref-of ctx out))))))

;; (reduce f init v) — BINARY closure folded over a knc vec. The init
;; temp frees only when the fold superseded it.
(defn knc-reduce-vec-ref [ctx clo2Off jsInit vecRef]
  (if (not (-js-fn? (.-runtime_reduce (.-R ctx))))
    js/undefined
    (let [initOff (to-val ctx jsInit)
          out (.runtime_reduce (.-R ctx) clo2Off initOff (abs-of ctx vecRef))]
      (if (< out 0)
        js/undefined
        (let [result (from-val ctx out)]
          (if (not (js/Object.is initOff out))
            (-free-knc-temp (.-slab ctx) initOff)
            nil)
          result)))))

(defn knc-every?-vec-ref [ctx cloOff vecRef]
  (if (not (-js-fn? (.-runtime_every_p (.-R ctx))))
    js/undefined
    (let [out (.runtime_every_p (.-R ctx) cloOff (abs-of ctx vecRef))]
      (if (< out 0)
        js/undefined
        (from-val ctx out)))))

;; ── R6 atom seam ──────────────────────────────────────────────────────
;; Kernel ATOM blocks driven through the runtime.wasm R6 exports; values
;; are general knc values (to-val/from-val domain). MAIN-THREAD-ONLY.

;; Is the value block at `off` a knc COLLECTION root (HAMT/VEC/LIST)?
;; An out-of-bounds -type-key read must answer false: pre-check the view
;; bounds instead of catching.
(defn -coll-off? [ctx off]
  (if (not (and (js-number? off) (> off 0)))
    false
    (let [slab (.-slab ctx)]
      (._refreshViews slab)
      (if (> (+ off 4) (.-byteLength (-kview slab)))
        false
        (let [tk (.getInt32 (-kview slab) off true)]
          (or (js/Object.is tk typekey-hamt)
              (js/Object.is tk typekey-vec)
              (js/Object.is tk typekey-list)))))))

;; Queue prev→next through the supersede seam when both are collection
;; roots. No catch: ref-of on a -coll-off?-proven root and the epoch
;; queue itself do not throw on the live paths, and an error-path
;; failure is loud rather than a silent leak.
;;
(defn -retire-atom-step [ctx prevOff nextOff]
  (if (or (not (.-retireSupersede ctx))
          (nil? prevOff)
          (<= prevOff 0)
          (js/Object.is prevOff nextOff)
          (not (-coll-off? ctx prevOff))
          (not (-coll-off? ctx nextOff)))
    nil
    ((.-retireSupersede ctx) (ref-of ctx prevOff) (ref-of ctx nextOff))))

;; (atom x) — mint a kernel ATOM holding x. Returns the raw atom offset.
(defn knc-atom-create [ctx jsInit]
  (if (not (-js-fn? (.-runtime_atom (.-R ctx))))
    js/undefined
    (let [initOff (to-val ctx jsInit)
          atomOff (.runtime_atom (.-R ctx) initOff)]
      (._refreshViews (.-slab ctx))
      (if (< atomOff 0) js/undefined atomOff))))

;; (deref a) → the current value as a JS value (from-val domain).
(defn knc-atom-deref [ctx atomOff]
  (if (not (-js-fn? (.-runtime_deref (.-R ctx))))
    js/undefined
    (let [valOff (.runtime_deref (.-R ctx) atomOff)]
      (._refreshViews (.-slab ctx))
      (if (< valOff 0) js/undefined (from-val ctx valOff)))))

;; Raw current-value block offset (CAS bookkeeping — the expected side
;; of knc-atom-cas MUST be this raw offset; re-marshaling would mint a
;; different block and never match).
(defn knc-atom-deref-raw [ctx atomOff]
  (if (not (-js-fn? (.-runtime_deref (.-R ctx))))
    js/undefined
    (let [valOff (.runtime_deref (.-R ctx) atomOff)]
      (._refreshViews (.-slab ctx))
      (if (< valOff 0) js/undefined valOff))))

;; (reset! a v) — the kernel's re-deref-on-abort bounded CAS loop.
(defn knc-atom-reset [ctx atomOff jsVal]
  (if (or (not (-js-fn? (.-runtime_reset_BANG (.-R ctx))))
          (not (-js-fn? (.-runtime_deref (.-R ctx)))))
    js/undefined
    (let [prevOff (.runtime_deref (.-R ctx) atomOff)
          valOff (to-val ctx jsVal)
          out (.runtime_reset_BANG (.-R ctx) atomOff valOff)]
      (._refreshViews (.-slab ctx))
      (if (< out 0)
        js/undefined
        (do (-retire-atom-step ctx prevOff out)
            (from-val ctx out))))))

;; (swap! a f) — cloOff is a UNARY closure block offset; the kernel runs
;; deref → runtime_apply → CAS with re-deref on a lost race.
(defn knc-atom-swap [ctx atomOff cloOff]
  (if (or (not (-js-fn? (.-runtime_swap_BANG (.-R ctx))))
          (not (-js-fn? (.-runtime_deref (.-R ctx)))))
    js/undefined
    (let [prevOff (.runtime_deref (.-R ctx) atomOff)
          out (.runtime_swap_BANG (.-R ctx) atomOff cloOff)]
      (._refreshViews (.-slab ctx))
      (if (< out 0)
        js/undefined
        (do (-retire-atom-step ctx prevOff out)
            (from-val ctx out))))))

;; Stage a 64-B slot at slotOff naming blockOff, written whole by the kernel's slot writer (slot_store_root: the shape
;; program_runtime.vs $k_extcid mints, so atom_cas compares like with like). blockOff 0 is the empty slot: its 64 bytes
;; written zero, every field the builder's.
(defn -stage-extcid-into [ctx slotOff blockOff]
  (let [slab (.-slab ctx)]
    (if (js/Object.is (-i32 blockOff) 0)
      (.fill (-ku8 slab) 0 slotOff (+ slotOff EXTCID_CORE))
      (.slot_store_root (.-kx ctx) slotOff blockOff))
    (._refreshViews slab)
    nil))

;; Single-shot kernel CAS for the JS-orchestrated policy arm. expectedOff
;; is the RAW offset from knc-atom-deref-raw. Returns true/false, or
;; undefined when the kernel export is missing.
(defn knc-atom-cas [ctx atomOff expectedOff jsNew]
  (if (not (-js-fn? (.-atom_cas (.-kx ctx))))
    js/undefined
    (let [slab (.-slab ctx)
          newOff (to-val ctx jsNew)
          expSlot (.-offset (.allocateInClass slab 4))   ;; 64 B: one slot
          newSlot (.-offset (.allocateInClass slab 4))]
      (._refreshViews slab)
      (-stage-extcid-into ctx expSlot expectedOff)
      (-stage-extcid-into ctx newSlot newOff)
      (let [ok (js/Object.is (.atom_cas (.-kx ctx) atomOff expSlot newSlot) 1)]
        (._refreshViews slab)
        (-free-knc-temp slab expSlot)
        (-free-knc-temp slab newSlot)
        (if ok (-retire-atom-step ctx expectedOff newOff) nil)
        ok))))

;; ── R7 method-table seam ──────────────────────────────────────────────
;; Lookup and apply DELIBERATELY DECOMPOSED (the one-shot kernel dispatch
;; would runtime_apply a NIL on a missing key); a miss returns undefined
;; so the JS multimethod path owns "no method" semantics.

(defn knc-method-table-create [ctx]
  (if (not (-js-fn? (.-runtime_method_table (.-R ctx))))
    js/undefined
    (let [off (.runtime_method_table (.-R ctx))]
      (._refreshViews (.-slab ctx))
      (if (< off 0) js/undefined off))))

(defn knc-method-extend [ctx tableOff jsKey implCloOff]
  (if (not (-js-fn? (.-runtime_method_extend (.-R ctx))))
    js/undefined
    (let [keyOff (to-key ctx jsKey)
          out (.runtime_method_extend (.-R ctx) tableOff keyOff implCloOff)]
      (._refreshViews (.-slab ctx))
      (-free-knc-temp (.-slab ctx) keyOff)
      (if (< out 0) js/undefined out))))

(defn knc-method-lookup [ctx tableOff jsKey]
  (if (not (-key-present? ctx tableOff jsKey))
    js/undefined
    (let [keyOff (to-key ctx jsKey)
          implOff (.runtime_get (.-R ctx) tableOff keyOff)]
      (._refreshViews (.-slab ctx))
      (-free-knc-temp (.-slab ctx) keyOff)
      (if (< implOff 0) js/undefined implOff))))

;; Dispatch: guarded lookup, apply the impl closure to the marshaled
;; arg, marshal the result back. The arg temp frees only when the impl's
;; result didn't alias it.
(defn knc-method-dispatch [ctx tableOff jsKey jsArg]
  (let [implOff (knc-method-lookup ctx tableOff jsKey)]
    (if (js/Object.is implOff js/undefined)
      js/undefined
      (let [argOff (to-val ctx jsArg)
            out (.runtime_apply (.-R ctx) implOff argOff)]
        (._refreshViews (.-slab ctx))
        (if (< out 0)
          js/undefined
          (let [result (from-val ctx out)]
            (if (not (js/Object.is argOff out))
              (-free-knc-temp (.-slab ctx) argOff)
              nil)
            result))))))

;; ═════════════════════════════════════════════════════════════════════
;; C3 — HOT/path/seq orchestration: merge/into/update/group-by/reduce-kv,
;;      get-in/assoc-in/update-in/find/select-keys, and the R2 sequence
;;      readers (first/peek/empty?/rest/next/cons). Stay-native fast
;;      paths — the result stays knc; a non-knc PRIMARY returns
;;      undefined so the caller defers to the eve impl.
;;
;; ═════════════════════════════════════════════════════════════════════

;; Enumerate the [k, v] entries of a map-like operand as JS pairs — knc
;; map via knc-keys/knc-vals, eve map via eveRead. nil if not a readable
;; map (caller decides). kind() is called without a catch: it is total
;; over its documented domain (see -eve-coll?).
(defn -entries-of [ctx m]
  (cond
    (knc? ctx m)
    (if (or (knc-set? ctx m) (not (js/Object.is (knc-kind ctx m) "map")))
      nil
      (let [ks (knc-keys-ref ctx m)
            vls (knc-vals-ref ctx m)
            out (js/Array.of)]
        (loop [i 0]
          (if (< i (.-length ks))
            (do (.push out (js/Array.of (vs.core/aget ks i) (vs.core/aget vls i)))
                (recur (+ i 1)))
            nil))
        out))

    (.-eveRead ctx)
    (let [kind ((.-kind (.-eveRead ctx)) m)]
      (if (js/Object.is kind "map")
        ((.-entries (.-eveRead ctx)) m)
        nil))

    :else nil))

;; Enumerate the elements of a seqable operand as a JS array — a knc
;; SET's elements are its KEYS (checked FIRST: a set is knc-kind 'map');
;; a map's elements are [k,v] pairs. nil if not readable.
(defn -elements-of [ctx from]
  (cond
    (knc? ctx from)
    (if (knc-set? ctx from)
      (knc-keys-ref ctx from)
      (let [kind (knc-kind ctx from)]
        (cond
          (or (js/Object.is kind "vec") (js/Object.is kind "list"))
          (read-vec-vals ctx (abs-of ctx from))

          (js/Object.is kind "map")
          (let [ks (knc-keys-ref ctx from)
                vls (knc-vals-ref ctx from)
                out (js/Array.of)]
            (loop [i 0]
              (if (< i (.-length ks))
                (do (.push out (js/Array.of (vs.core/aget ks i) (vs.core/aget vls i)))
                    (recur (+ i 1)))
                nil))
            out)

          :else nil)))

    (.-eveRead ctx)
    (let [kind ((.-kind (.-eveRead ctx)) from)]
      (cond
        (or (js/Object.is kind "vec") (js/Object.is kind "list"))
        ((.-items (.-eveRead ctx)) from)

        (js/Object.is kind "map")
        ((.-entries (.-eveRead ctx)) from)

        :else nil))

    :else nil))

;; Read a [k, v] pair out of one into-onto-a-map element: a plain JS
;; 2-array, a knc vec/list of >= 2, or an eve vec/list of >= 2. nil when
;; it can't be read as a pair (caller -> undefined -> fallback).
(defn -pair-of [ctx x]
  (cond
    (and (js/Array.isArray x) (>= (.-length x) 2))
    (js/Array.of (vs.core/aget x 0) (vs.core/aget x 1))

    (knc? ctx x)
    (let [k (knc-kind ctx x)]
      (if (or (js/Object.is k "vec") (js/Object.is k "list"))
        (let [xs (read-vec-vals ctx (abs-of ctx x))]
          (if (>= (.-length xs) 2)
            (js/Array.of (vs.core/aget xs 0) (vs.core/aget xs 1))
            nil))
        nil))

    (.-eveRead ctx)
    (let [kind ((.-kind (.-eveRead ctx)) x)]
      (if (or (js/Object.is kind "vec") (js/Object.is kind "list"))
        (let [items ((.-items (.-eveRead ctx)) x)]
          (if (>= (.-length items) 2)
            (js/Array.of (vs.core/aget items 0) (vs.core/aget items 1))
            nil))
        nil))

    :else nil))

;; (merge m1 m2 ...) NATIVE — later maps win; nil maps skipped; the
;; FIRST non-nil map must be knc (it fixes the result's knc-ness);
;; secondaries may be knc or eve. undefined -> eve fallback.
(defn knc-merge [ctx maps]
  (let [n (.-length maps)
        i0 (loop [i 0]
             (if (and (< i n) (nil? (vs.core/aget maps i)))
               (recur (+ i 1))
               i))]
    (if (js/Object.is i0 n)
      nil
      (let [base (vs.core/aget maps i0)]
        (if (or (not (knc? ctx base))
                (knc-set? ctx base)
                (not (js/Object.is (knc-kind ctx base) "map")))
          js/undefined
          (loop [i (+ i0 1) acc base]
            (if (>= i n)
              acc
              (let [m (vs.core/aget maps i)]
                (if (nil? m)
                  (recur (+ i 1) acc)
                  (let [entries (-entries-of ctx m)]
                    (if (nil? entries)
                      js/undefined
                      (recur (+ i 1)
                             (loop [j 0 a acc]
                               (if (< j (.-length entries))
                                 (let [e (vs.core/aget entries j)
                                       na (knc-assoc-ref ctx a (vs.core/aget e 0) (vs.core/aget e 1))]
                                   (-retire-step ctx a na base)
                                   (recur (+ j 1) na))
                                 a))))))))))))))

;; (into to from) NATIVE — `to` MUST be knc (set/vec/map fixes the
;; result kind); `from` may be knc or eve. (into to nil) -> to.
(defn knc-into [ctx to from]
  (cond
    (not (knc? ctx to)) js/undefined

    (knc-set? ctx to)
    (if (nil? from)
      to
      (let [xs (-elements-of ctx from)]
        (if (nil? xs)
          js/undefined
          (loop [i 0 acc to]
            (if (< i (.-length xs))
              (let [na (knc-set-conj ctx acc (vs.core/aget xs i))]
                (-retire-step ctx acc na to)
                (recur (+ i 1) na))
              acc)))))

    :else
    (let [toKind (knc-kind ctx to)]
      (cond
        (and (not (js/Object.is toKind "vec"))
             (not (js/Object.is toKind "map")))
        js/undefined

        (nil? from) to

        :else
        (let [xs (-elements-of ctx from)]
          (cond
            (nil? xs) js/undefined

            (js/Object.is toKind "vec")
            (loop [i 0 acc to]
              (if (< i (.-length xs))
                (let [na (knc-conj-ref ctx acc (vs.core/aget xs i))]
                  (-retire-step ctx acc na to)
                  (recur (+ i 1) na))
                acc))

            :else
            (loop [i 0 acc to]
              (if (< i (.-length xs))
                (let [pair (-pair-of ctx (vs.core/aget xs i))]
                  (if (nil? pair)
                    js/undefined
                    (let [na (knc-assoc-ref ctx acc (vs.core/aget pair 0) (vs.core/aget pair 1))]
                      (-retire-step ctx acc na to)
                      (recur (+ i 1) na))))
                acc))))))))

;; (update m k f & args) NATIVE — `m` MUST be a knc map; `f` is a plain
;; JS fn called on the knc-get readback (missing key -> undefined).
(defn knc-update [ctx mapRef k f args]
  (if (or (not (knc? ctx mapRef))
          (knc-set? ctx mapRef)
          (not (js/Object.is (knc-kind ctx mapRef) "map")))
    js/undefined
    (let [old (knc-get-ref ctx mapRef k)
          nv (.apply f nil (.concat (js/Array.of old) (if args args (js/Array.of))))]
      (knc-assoc-ref ctx mapRef k nv))))

;; (group-by f coll) NATIVE — `coll` MUST be a knc vec; result is a knc
;; map of key -> knc vec (source order). ALL keys computed in ONE f pass
;; BEFORE any kernel write; a non-storable key -> undefined with zero
;; slab writes (the caller's non-kernel path re-runs f from the original args).
(defn knc-group-by [ctx f coll]
  (if (or (not (knc? ctx coll)) (not (js/Object.is (knc-kind ctx coll) "vec")))
    js/undefined
    (let [xs (knc-vec-vals-ref ctx coll)
          n (.-length xs)
          ks (js/Array.of)
          allOk (loop [i 0]
                  (if (< i n)
                    (let [k (f (vs.core/aget xs i))]
                      (if (or (nil? k) (js-number? k) (string? k) (js-boolean? k))
                        (do (.push ks k)
                            (recur (+ i 1)))
                        false))
                    true))]
      (if (not allOk)
        js/undefined
        (let [base (knc-map-ref ctx)]
          (loop [i 0 m base]
            (if (< i n)
              (let [existing (knc-get-ref ctx m (vs.core/aget ks i))
                    grown (knc-conj-ref ctx
                                      (if (js/Object.is existing js/undefined)
                                        (knc-vec-ref ctx)
                                        existing)
                                      (vs.core/aget xs i))
                    nm (knc-assoc-ref ctx m (vs.core/aget ks i) grown)]
                (-retire-step ctx m nm base)
                (recur (+ i 1) nm))
              m)))))))

;; (reduce-kv f init m) NATIVE — plain accumulation loop (the eve
;; reduceKv honors no `reduced`; mirror it exactly).
(defn knc-reduce-kv [ctx f init mapRef]
  (if (or (not (knc? ctx mapRef))
          (knc-set? ctx mapRef)
          (not (js/Object.is (knc-kind ctx mapRef) "map")))
    js/undefined
    (let [ks (knc-keys-ref ctx mapRef)]
      (loop [i 0 acc init]
        (if (< i (.-length ks))
          (recur (+ i 1) (f acc (vs.core/aget ks i) (knc-get-ref ctx mapRef (vs.core/aget ks i))))
          acc)))))

;; ── native NESTED-PATH + LOOKUP ops ───────────────────────────────────

;; Read a path/keyseq operand (knc vec/list, eve vec/list, or plain JS
;; array) into a plain JS array. nil/undefined -> empty path; nil when
;; unreadable (caller -> undefined -> fallback).
(defn -read-seq [ctx pathSeq]
  (cond
    (nil? pathSeq) (js/Array.of)
    (js/Array.isArray pathSeq) (.slice pathSeq)
    :else (-elements-of ctx pathSeq)))

;; Is m a knc MAP root? (excludes sets: knc-kind 'map' but registered-knc-set?).
(defn -knc-map? [ctx m]
  (if (and (knc? ctx m) (not (knc-set? ctx m)) (js/Object.is (knc-kind ctx m) "map"))
    true
    false))

;; (get-in m path notFound) NATIVE — walk a knc map tree by key; a
;; non-map / missing key mid-path -> notFound; empty path -> m.
(defn knc-get-in [ctx mapRef pathSeq notFound]
  (if (not (-knc-map? ctx mapRef))
    js/undefined
    (let [path (-read-seq ctx pathSeq)]
      (if (nil? path)
        js/undefined
        (loop [i 0 cur mapRef]
          (if (< i (.-length path))
            (if (and (-knc-map? ctx cur) (knc-contains-ref ctx cur (vs.core/aget path i)))
              (recur (+ i 1) (knc-get-ref ctx cur (vs.core/aget path i)))
              notFound)
            cur))))))

;; Recursive assoc-in core (auto-vivifying intermediate knc maps).
(defn -assoc-in-knc [ctx mapRef path v]
  (let [k (vs.core/aget path 0)]
    (if (js/Object.is (.-length path) 1)
      (knc-assoc-ref ctx mapRef k v)
      (let [existing (if (knc-contains-ref ctx mapRef k)
                       (knc-get-ref ctx mapRef k)
                       js/undefined)
            child (if (-knc-map? ctx existing) existing (knc-map-ref ctx))]
        (knc-assoc-ref ctx mapRef k (-assoc-in-knc ctx child (.slice path 1) v))))))

;; (assoc-in m path v) NATIVE — undefined on a non-knc-map m, an
;; unreadable path, or an empty path (defer to eve).
(defn knc-assoc-in [ctx mapRef pathSeq v]
  (if (not (-knc-map? ctx mapRef))
    js/undefined
    (let [path (-read-seq ctx pathSeq)]
      (if (or (nil? path) (js/Object.is (.-length path) 0))
        js/undefined
        (-assoc-in-knc ctx mapRef path v)))))

;; Recursive update-in core — the LEAF is f(currentLeaf, ...args).
(defn -update-in-knc [ctx mapRef path f args]
  (let [k (vs.core/aget path 0)]
    (if (js/Object.is (.-length path) 1)
      (let [old (if (knc-contains-ref ctx mapRef k)
                  (knc-get-ref ctx mapRef k)
                  js/undefined)]
        (knc-assoc-ref ctx mapRef k
                     (.apply f nil (.concat (js/Array.of old) args))))
      (let [existing (if (knc-contains-ref ctx mapRef k)
                       (knc-get-ref ctx mapRef k)
                       js/undefined)
            child (if (-knc-map? ctx existing) existing (knc-map-ref ctx))]
        (knc-assoc-ref ctx mapRef k
                     (-update-in-knc ctx child (.slice path 1) f args))))))

;; (update-in m path f & args) NATIVE.
(defn knc-update-in [ctx mapRef pathSeq f args]
  (if (not (-knc-map? ctx mapRef))
    js/undefined
    (let [path (-read-seq ctx pathSeq)]
      (if (or (nil? path) (js/Object.is (.-length path) 0))
        js/undefined
        (-update-in-knc ctx mapRef path f (if args args (js/Array.of)))))))

;; (find m k) NATIVE — routed through runtime_find (a [k v] VEC on a
;; hit, a NIL block on a miss). Element 0 stays the caller's own JS key
;; shape; element 1 reads back via runtime_nth + from-val.
(defn knc-find [ctx mapRef k]
  (if (not (-knc-map? ctx mapRef))
    js/undefined
    (let [rootOff (abs-of ctx mapRef)
          keyOff (to-key ctx k)
          entryOff (.runtime_find (.-R ctx) rootOff keyOff)]
      (._refreshViews (.-slab ctx))
      (-free-knc-temp (.-slab ctx) keyOff)
      (if (js/Object.is (-type-key ctx entryOff) typekey-nil)
        nil
        (let [idxOff (to-int ctx 1)
              valOff (.runtime_nth (.-R ctx) entryOff idxOff)]
          (._refreshViews (.-slab ctx))
          (-free-knc-temp (.-slab ctx) idxOff)
          (let [v (from-val ctx valOff)]
            (-map-entry k (if (js/Object.is v js/undefined) nil v))))))))

;; ── R2 sequence readers ───────────────────────────────────────────────
;; Per-op kind guards live in the runtime wrappers; these assume a
;; vec/list root. rest/next/cons exit into the eve list-seq shape.

;; (first coll) — head element, or undefined for empty (runtime_first
;; mints NIL there; normalized to undefined to match V.first of empty).
(defn knc-first [ctx ref]
  (let [eltOff (.runtime_first (.-R ctx) (abs-of ctx ref))]
    (._refreshViews (.-slab ctx))
    (if (js/Object.is (-type-key ctx eltOff) typekey-nil)
      js/undefined
      (from-val ctx eltOff))))

;; (peek coll) — vec last / list head, or null for empty.
(defn knc-peek [ctx ref]
  (let [eltOff (.runtime_peek (.-R ctx) (abs-of ctx ref))]
    (._refreshViews (.-slab ctx))
    (if (js/Object.is (-type-key ctx eltOff) typekey-nil)
      nil
      (from-val ctx eltOff))))

;; (empty? coll) — the BOOL block runtime_empty_p stamps (count == 0);
;; works for every knc kind (tag-dispatched monomorphic counts).
(defn knc-empty? [ctx ref]
  (let [boolOff (.runtime_empty_p (.-R ctx) (abs-of ctx ref))
        slab (.-slab ctx)]
    (._refreshViews slab)
    (let [empty (js/Object.is (.getInt32 (-kview slab) boolOff true) typekey-bool-true)]
      (-free-knc-temp slab boolOff)
      empty)))

;; (rest coll) — all-but-first as an eve list-seq (possibly empty, never
;; nil). runtime_rest is LIST-only, so a VEC normalizes via runtime_seq.
(defn knc-rest [ctx ref]
  (let [off0 (abs-of ctx ref)
        kind (knc-kind ctx off0)]
    (cond
      (js/Object.is kind "vec")
      (let [seqOff (.runtime_seq (.-R ctx) off0)]
        (._refreshViews (.-slab ctx))
        (if (js/Object.is (-type-key ctx seqOff) typekey-nil)
          (-as-eve-list-seq (js/Array.of))
          (let [restOff (.runtime_rest (.-R ctx) seqOff)]
            (._refreshViews (.-slab ctx))
            (-as-eve-list-seq (-read-knc-list ctx restOff)))))

      (js/Object.is kind "list")
      (let [restOff (.runtime_rest (.-R ctx) off0)]
        (._refreshViews (.-slab ctx))
        (-as-eve-list-seq (-read-knc-list ctx restOff)))

      :else js/undefined)))

;; (next coll) — all-but-first, or null when that rest is empty.
(defn knc-next [ctx ref]
  (let [nextOff (.runtime_next (.-R ctx) (abs-of ctx ref))]
    (._refreshViews (.-slab ctx))
    (if (js/Object.is (-type-key ctx nextOff) typekey-nil)
      nil
      (-as-eve-list-seq (-read-knc-list ctx nextOff)))))

;; (cons x coll) — prepend onto a knc vec/list -> eve list-seq.
(defn knc-cons [ctx ref x]
  (let [off (abs-of ctx ref)
        xOff (to-val ctx x)
        listOff (.runtime_cons (.-R ctx) xOff off)]
    (._refreshViews (.-slab ctx))
    (-as-eve-list-seq (-read-knc-list ctx listOff))))

;; (select-keys m ks) NATIVE — fresh knc map of the present-key subset.
(defn knc-select-keys [ctx mapRef ksSeq]
  (if (not (-knc-map? ctx mapRef))
    js/undefined
    (let [ks (-read-seq ctx ksSeq)]
      (if (nil? ks)
        js/undefined
        (loop [i 0 out (knc-map-ref ctx)]
          (if (< i (.-length ks))
            (if (knc-contains-ref ctx mapRef (vs.core/aget ks i))
              (recur (+ i 1)
                     (knc-assoc-ref ctx out (vs.core/aget ks i) (knc-get-ref ctx mapRef (vs.core/aget ks i))))
              (recur (+ i 1) out))
            out))))))

;; ═════════════════════════════════════════════════════════════════════
;; C4 — NODE/AST-node flat-slab blocks (the analyzer/IR nodes as slab
;;      blocks + their {op} object analog), the native-construction ABI,
;;      and the transient-vec accumulator substrate. Layouts mirror FORM
;;      (@+0 type-key · @+16 count · @+24+ slots); the tables drive the
;;      generic flat↔object converters in ir/analyzer. Type-keys MUST
;;      equal the constants the emitter/gates hand-assemble (same hex
;;      literals).
;; ═════════════════════════════════════════════════════════════════════

(def form-elem0-off 24)

;; ── NODE type-keys ('N…' 0x4e prefix, one per init-ir IR defType) ───
(def node-irliteral 0x4e4c4954)  ;; 'NLIT'
(def node-irlocal   0x4e4c4f43)  ;; 'NLOC'
(def node-ircall    0x4e43414c)  ;; 'NCAL'
(def node-irif      0x4e494620)  ;; 'NIF '
(def node-irdo      0x4e444f20)  ;; 'NDO '
(def node-irsymref  0x4e53594d)  ;; 'NSYM'
(def node-irmap     0x4e4d4150)  ;; 'NMAP'
(def node-irvector  0x4e564543)  ;; 'NVEC'
(def node-irset     0x4e534554)  ;; 'NSET'
(def node-irquote   0x4e515420)  ;; 'NQT '
(def node-irsetbang 0x4e534221)  ;; 'NSB!'
(def node-irns      0x4e4e5320)  ;; 'NNS '
(def node-ircatch   0x4e434154)  ;; 'NCAT'
(def node-irjsstar  0x4e4a5320)  ;; 'NJS '
(def node-irdef     0x4e444546)  ;; 'NDEF'
(def node-irfn      0x4e464e20)  ;; 'NFN '
(def node-irlet     0x4e4c4554)  ;; 'NLET'
(def node-irloop    0x4e4c5020)  ;; 'NLP '
(def node-irrecur   0x4e524543)  ;; 'NREC'
(def node-irthrow   0x4e544852)  ;; 'NTHR'
(def node-irtry     0x4e545259)  ;; 'NTRY'
(def node-irinterop 0x4e494e54)  ;; 'NINT'
(def node-irnew     0x4e4e4557)  ;; 'NNEW'
(def node-irjsawait 0x4e415754)  ;; 'NAWT'
(def node-irvarref  0x4e565246)  ;; 'NVRF'
(def node-irletfn   0x4e4c464e)  ;; 'NLFN'

;; ── AST-node type-keys ('A…' 0x41 prefix, one per analyzer {op} shape) ─
(def ast-node-literal    0x414c4954)  ;; 'ALIT'
(def ast-node-local      0x414c4f43)  ;; 'ALOC'
(def ast-node-call       0x4143414c)  ;; 'ACAL'
(def ast-node-if         0x41494620)  ;; 'AIF '
(def ast-node-do         0x41444f20)  ;; 'ADO '
(def ast-node-fn         0x41464e20)  ;; 'AFN '
(def ast-node-var        0x41564152)  ;; 'AVAR'
(def ast-node-varref     0x41565246)  ;; 'AVRF'
(def ast-node-jsvar      0x414a5652)  ;; 'AJVR'
(def ast-node-jsawait    0x41415754)  ;; 'AAWT'
(def ast-node-jsstar     0x414a5320)  ;; 'AJS '
(def ast-node-throw      0x41544852)  ;; 'ATHR'
(def ast-node-setbang    0x41534221)  ;; 'ASB!'
(def ast-node-interop    0x41494e54)  ;; 'AINT'
(def ast-node-interopprp 0x41495052)  ;; 'AIPR'
(def ast-node-iprsym     0x41495053)  ;; 'AIPS' — interop-prop-sym
(def ast-node-imsym      0x41494d53)  ;; 'AIMS' — interop-method-sym
(def ast-node-new        0x414e4557)  ;; 'ANEW'
(def ast-node-quote      0x41515420)  ;; 'AQT '
(def ast-node-map        0x414d4150)  ;; 'AMAP'
(def ast-node-vector     0x41564543)  ;; 'AVEC'
(def ast-node-set        0x41534554)  ;; 'ASET'
(def ast-node-ns         0x414e5320)  ;; 'ANS '
(def ast-node-recur      0x41524543)  ;; 'AREC'
(def ast-node-let        0x414c4554)  ;; 'ALET'
(def ast-node-loop       0x414c5020)  ;; 'ALP '
(def ast-node-letfn      0x414c464e)  ;; 'ALFN'
(def ast-node-try        0x41545259)  ;; 'ATRY'
(def ast-node-catch      0x41434154)  ;; 'ACAT'
(def ast-node-def        0x41444546)  ;; 'ADEF'
;; A BINDING record block (let/loop/letfn bindings + fn params) — NOT an
;; {op} node (deliberately NOT an ast-node-shapes key): flat 4-slot
;; [slot i32 · name str-leaf · init child-or-0 · rest bool].
(def ast-node-binding    0x4142494e)  ;; 'ABIN'

;; ── shape-table builders (plain-JS objects; kind vocabulary:
;;    NODE i32/ref/ref-handle/i32n; AST-node adds
;;    bool/val/str/child/children/bindings/metamap/aux/i32-children)
(defn -fld [n k] (js/Array.of n k))
(defn -mk-shape [name fields]
  (let [o (js/JSON.parse "{}")]
    (set! (.-name o) name)
    (set! (.-fields o) fields)
    o))
(defn -mk-ast-node-shape [name op fields]
  (let [o (js/JSON.parse "{}")]
    (set! (.-name o) name)
    (set! (.-op o) op)
    (set! (.-fields o) fields)
    o))

(defn -build-node-shapes []
  (let [o (js/JSON.parse "{}")]
    (vs.core/aset o node-irliteral (-mk-shape "IRLiteral" (js/Array.of (-fld "value" "i32") (-fld "kind" "i32") (-fld "valueHi" "i32"))))
    (vs.core/aset o node-irlocal   (-mk-shape "IRLocal"   (js/Array.of (-fld "slot" "i32"))))
    (vs.core/aset o node-irsymref  (-mk-shape "IRSymRef"  (js/Array.of (-fld "internId" "i32"))))
    (vs.core/aset o node-irvarref  (-mk-shape "IRVarRef"  (js/Array.of (-fld "internId" "i32"))))
    (vs.core/aset o node-irns      (-mk-shape "IRNs"      (js/Array.of (-fld "nameId" "i32"))))
    (vs.core/aset o node-ircall    (-mk-shape "IRCall"    (js/Array.of (-fld "fn" "ref") (-fld "args" "ref"))))
    (vs.core/aset o node-irif      (-mk-shape "IRIf"      (js/Array.of (-fld "test" "ref") (-fld "then" "ref") (-fld "else" "ref"))))
    (vs.core/aset o node-irdo      (-mk-shape "IRDo"      (js/Array.of (-fld "forms" "ref"))))
    (vs.core/aset o node-irmap     (-mk-shape "IRMap"     (js/Array.of (-fld "keys" "ref") (-fld "vals" "ref"))))
    (vs.core/aset o node-irvector  (-mk-shape "IRVector"  (js/Array.of (-fld "items" "ref"))))
    (vs.core/aset o node-irset     (-mk-shape "IRSet"     (js/Array.of (-fld "items" "ref"))))
    (vs.core/aset o node-irquote   (-mk-shape "IRQuote"   (js/Array.of (-fld "form" "ref"))))
    (vs.core/aset o node-irsetbang (-mk-shape "IRSetBang" (js/Array.of (-fld "target" "ref") (-fld "val" "ref"))))
    (vs.core/aset o node-ircatch   (-mk-shape "IRCatch"   (js/Array.of (-fld "bindSlot" "i32") (-fld "body" "ref"))))
    (vs.core/aset o node-irjsstar  (-mk-shape "IRJsStar"  (js/Array.of (-fld "template" "ref") (-fld "args" "ref"))))
    (vs.core/aset o node-irdef     (-mk-shape "IRDef"     (js/Array.of (-fld "nameId" "i32") (-fld "init" "ref") (-fld "meta" "ref"))))
    (vs.core/aset o node-irfn      (-mk-shape "IRFn"      (js/Array.of (-fld "params" "ref") (-fld "body" "ref") (-fld "meta" "ref-handle") (-fld "selfSlot" "i32") (-fld "variadic" "i32"))))
    (vs.core/aset o node-irlet     (-mk-shape "IRLet"     (js/Array.of (-fld "bindings" "ref") (-fld "body" "ref"))))
    (vs.core/aset o node-irloop    (-mk-shape "IRLoop"    (js/Array.of (-fld "bindings" "ref") (-fld "body" "ref") (-fld "budget" "i32n"))))
    (vs.core/aset o node-irletfn   (-mk-shape "IRLetfn"   (js/Array.of (-fld "bindings" "ref") (-fld "body" "ref"))))
    (vs.core/aset o node-irrecur   (-mk-shape "IRRecur"   (js/Array.of (-fld "args" "ref"))))
    (vs.core/aset o node-irthrow   (-mk-shape "IRThrow"   (js/Array.of (-fld "expr" "ref"))))
    (vs.core/aset o node-irjsawait (-mk-shape "IRJsAwait" (js/Array.of (-fld "expr" "ref"))))
    (vs.core/aset o node-irtry     (-mk-shape "IRTry"     (js/Array.of (-fld "body" "ref") (-fld "catches" "ref") (-fld "finally" "ref"))))
    (vs.core/aset o node-irinterop (-mk-shape "IRInterop" (js/Array.of (-fld "kind" "i32") (-fld "target" "ref") (-fld "nameId" "i32") (-fld "args" "ref"))))
    (vs.core/aset o node-irnew     (-mk-shape "IRNew"     (js/Array.of (-fld "classId" "i32") (-fld "args" "ref"))))
    o))
(def node-shapes (-build-node-shapes))

(defn -build-key-set [shapes]
  (let [s (js/Set.)
        ks (js/Object.keys shapes)]
    (loop [i 0]
      (if (< i (.-length ks))
        (do (.add s (js/Number (vs.core/aget ks i)))
            (recur (+ i 1)))
        nil))
    s))
(def -node-key-set (-build-key-set node-shapes))

;; name → { typeKey, fields } — drives the generic flat↔V.defType
;; converters in ir.
(defn -build-shape-by [shapes keyProp]
  (let [o (js/JSON.parse "{}")
        ks (js/Object.keys shapes)]
    (loop [i 0]
      (if (< i (.-length ks))
        (let [k (vs.core/aget ks i)
              s (vs.core/aget shapes k)
              e (js/JSON.parse "{}")]
          (set! (.-typeKey e) (js/Number k))
          (set! (.-fields e) (.-fields s))
          (vs.core/aset o (vs.core/aget s keyProp) e)
          (recur (+ i 1)))
        nil))
    o))
(def node-shape-by-name (-build-shape-by node-shapes "name"))

(defn -build-ast-node-shapes []
  (let [o (js/JSON.parse "{}")]
    (vs.core/aset o ast-node-literal    (-mk-ast-node-shape "literal" "literal" (js/Array.of (-fld "value" "val"))))
    (vs.core/aset o ast-node-local      (-mk-ast-node-shape "local"   "local"   (js/Array.of (-fld "slot" "i32") (-fld "name" "str"))))
    (vs.core/aset o ast-node-call       (-mk-ast-node-shape "call"    "call"    (js/Array.of (-fld "fn" "child") (-fld "args" "children"))))
    (vs.core/aset o ast-node-if         (-mk-ast-node-shape "if"      "if"      (js/Array.of (-fld "test" "child") (-fld "then" "child") (-fld "else" "child"))))
    (vs.core/aset o ast-node-do         (-mk-ast-node-shape "do"      "do"      (js/Array.of (-fld "forms" "children"))))
    (vs.core/aset o ast-node-var        (-mk-ast-node-shape "var"          "var"          (js/Array.of (-fld "id" "i32") (-fld "name" "str"))))
    (vs.core/aset o ast-node-varref     (-mk-ast-node-shape "var-ref"      "var-ref"      (js/Array.of (-fld "id" "i32") (-fld "name" "str"))))
    (vs.core/aset o ast-node-jsvar      (-mk-ast-node-shape "js-var"       "js-var"       (js/Array.of (-fld "name" "str"))))
    (vs.core/aset o ast-node-jsawait    (-mk-ast-node-shape "js-await"     "js-await"     (js/Array.of (-fld "expr" "child"))))
    (vs.core/aset o ast-node-jsstar     (-mk-ast-node-shape "js*"          "js*"          (js/Array.of (-fld "template" "str") (-fld "args" "children"))))
    (vs.core/aset o ast-node-throw      (-mk-ast-node-shape "throw"        "throw"        (js/Array.of (-fld "expr" "child"))))
    (vs.core/aset o ast-node-setbang    (-mk-ast-node-shape "set!"         "set!"         (js/Array.of (-fld "target" "child") (-fld "val" "child"))))
    (vs.core/aset o ast-node-interop    (-mk-ast-node-shape "interop"      "interop"      (js/Array.of (-fld "method" "str") (-fld "target" "child") (-fld "args" "children"))))
    (vs.core/aset o ast-node-interopprp (-mk-ast-node-shape "interop-prop" "interop-prop" (js/Array.of (-fld "prop" "str") (-fld "target" "child"))))
    (vs.core/aset o ast-node-iprsym     (-mk-ast-node-shape "interop-prop-sym"   "interop-prop-sym"   (js/Array.of (-fld "prop" "str"))))
    (vs.core/aset o ast-node-imsym      (-mk-ast-node-shape "interop-method-sym" "interop-method-sym" (js/Array.of (-fld "method" "str"))))
    (vs.core/aset o ast-node-new        (-mk-ast-node-shape "new"          "new"          (js/Array.of (-fld "class" "str") (-fld "args" "children"))))
    (vs.core/aset o ast-node-quote      (-mk-ast-node-shape "quote"        "quote"        (js/Array.of (-fld "form" "aux"))))
    (vs.core/aset o ast-node-map        (-mk-ast-node-shape "map"          "map"          (js/Array.of (-fld "keys" "children") (-fld "vals" "children"))))
    (vs.core/aset o ast-node-vector     (-mk-ast-node-shape "vector"       "vector"       (js/Array.of (-fld "items" "children"))))
    (vs.core/aset o ast-node-set        (-mk-ast-node-shape "set"          "set"          (js/Array.of (-fld "items" "children"))))
    (vs.core/aset o ast-node-ns         (-mk-ast-node-shape "ns"           "ns"           (js/Array.of (-fld "name" "str") (-fld "context" "aux"))))
    (vs.core/aset o ast-node-recur      (-mk-ast-node-shape "recur"        "recur"        (js/Array.of (-fld "args" "children"))))
    (vs.core/aset o ast-node-let        (-mk-ast-node-shape "let"          "let"          (js/Array.of (-fld "bindings" "bindings") (-fld "body" "child"))))
    (vs.core/aset o ast-node-loop       (-mk-ast-node-shape "loop"         "loop"         (js/Array.of (-fld "bindings" "bindings") (-fld "body" "child") (-fld "budget" "i32n"))))
    (vs.core/aset o ast-node-letfn      (-mk-ast-node-shape "letfn"        "letfn"        (js/Array.of (-fld "bindings" "bindings") (-fld "body" "child"))))
    (vs.core/aset o ast-node-try        (-mk-ast-node-shape "try"          "try"          (js/Array.of (-fld "body" "child") (-fld "catches" "children") (-fld "finally" "child"))))
    (vs.core/aset o ast-node-catch      (-mk-ast-node-shape "catch"        "catch"        (js/Array.of (-fld "type" "str") (-fld "bind" "str") (-fld "bindSlot" "i32") (-fld "body" "child"))))
    (vs.core/aset o ast-node-def        (-mk-ast-node-shape "def"          "def"          (js/Array.of (-fld "name" "str") (-fld "nameId" "i32") (-fld "init" "child") (-fld "meta" "metamap") (-fld "defName" "str"))))
    ;; fn — the WIDENED single+multi union (STAGE-1 slot positions
    ;; preserved: params=0, body=1, variadic=2; multi fields appended;
    ;; `finalized` slot 9 marks the __vs_finalizeSingleFn decoration).
    (vs.core/aset o ast-node-fn         (-mk-ast-node-shape "fn"           "fn"
      (js/Array.of (-fld "params" "bindings") (-fld "body" "child") (-fld "variadic" "bool")
                   (-fld "closedOver" "i32-children") (-fld "multi" "bool") (-fld "arities" "children")
                   (-fld "selfSlot" "i32n") (-fld "name" "str") (-fld "zone" "str") (-fld "finalized" "bool"))))
    o))
(def ast-node-shapes (-build-ast-node-shapes))
(def -ast-node-key-set (-build-key-set ast-node-shapes))
;; op-string → { typeKey, fields } — the mk* producer + emitIR consumer
;; index (an {op} arrives keyed by its op string, not a type-key).
(def ast-node-shape-by-op (-build-shape-by ast-node-shapes "op"))

;; Re-export the probed TYPEKEY constants as one object so a test can
;; assert distinctness against the live runtime without re-deriving.
(defn -build-knc-type-keys []
  (let [o (js/JSON.parse "{}")]
    (set! (.-INT32 o) typekey-int32)
    (set! (.-STRING o) typekey-string)
    (set! (.-BOOL_TRUE o) typekey-bool-true)
    (set! (.-BOOL_FALSE o) typekey-bool-false)
    (set! (.-NIL o) typekey-nil)
    (set! (.-HAMT o) typekey-hamt)
    (set! (.-VEC o) typekey-vec)
    (set! (.-LIST o) typekey-list)
    (set! (.-KEYWORD o) typekey-keyword)
    (set! (.-REGEX o) typekey-regex)
    (set! (.-BIGINT o) typekey-bigint)
    (set! (.-BIGDEC o) typekey-bigdec)
    (set! (.-RATIO o) typekey-ratio)
    o))
(def knc-type-keys (-build-knc-type-keys))

;; ── NODE accessors ────────────────────────────────────────────────────

;; Allocate a flat NODE block from an array of i32 field SLOTS (the
;; caller marshals children bottom-up). Reuses the FORM layout verbatim.
(defn node-create [ctx typeKey slots] (form-create ctx typeKey slots))

;; Raw type-key @+0 of a (purported) NODE block.
(defn node-op-key [ctx off] (-type-key ctx off))

;; Is `off` a NODE block we recognize? (type-key ∈ node-shapes)
(defn node-block? [ctx off] (.has -node-key-set (node-op-key ctx off)))

;; Node IR-type NAME (type-key → node-shapes.name), or null.
(defn node-type-name [ctx off]
  (let [s (vs.core/aget node-shapes (node-op-key ctx off))]
    (if s (.-name s) nil)))

;; field slot i's i32 (@+24+i*4) — scalar value OR child offset.
(defn node-slot [ctx off i] (form-nth ctx off i))

;; Index of a named field in a shape's fields array, or -1.
(defn -field-idx [flds fieldName]
  (loop [j 0]
    (if (< j (.-length flds))
      (if (js/Object.is (vs.core/aget (vs.core/aget flds j) 0) fieldName)
        j
        (recur (+ j 1)))
      -1)))

;; Ref-handle side table (i32 id ↔ eve-HAMT Ref) for 'ref-handle' fields
;; (IRDef/IRFn meta). Lives on the ctx; id 0 ⇒ null.
(defn store-ref-handle [ctx ref]
  (if (nil? ref)
    0
    (do
      (if (not (.-_refHandles ctx))
        (do (set! (.-_refHandles ctx) (js/JSON.parse "{}"))
            (set! (.-_nextRefHandle ctx) 1))
        nil)
      (let [id (.-_nextRefHandle ctx)]
        (set! (.-_nextRefHandle ctx) (+ id 1))
        (vs.core/aset (.-_refHandles ctx) id ref)
        id))))
(defn load-ref-handle [ctx id]
  (if (or (nil? id) (js/Object.is (-i32 id) 0) (not (.-_refHandles ctx)))
    nil
    (let [r (vs.core/aget (.-_refHandles ctx) id)]
      (if (js/Object.is r js/undefined) nil r))))

;; irGet(node, fieldName) over a flat NODE block — kind-aware:
;; 'i32' → raw slot · 'ref-handle' → side-table resolve (0 ⇒ null) ·
;; 'ref'/'i32n' → 0 ⇒ null else the slot.
(defn node-field [ctx off fieldName]
  (let [s (vs.core/aget node-shapes (node-op-key ctx off))]
    (if (not s)
      js/undefined
      (let [i (-field-idx (.-fields s) fieldName)]
        (if (< i 0)
          js/undefined
          (let [slot (node-slot ctx off i)
                kind (vs.core/aget (vs.core/aget (.-fields s) i) 1)]
            (cond
              (js/Object.is kind "i32") slot
              (js/Object.is kind "ref-handle")
              (if (js/Object.is slot 0) nil (load-ref-handle ctx slot))
              :else (if (js/Object.is slot 0) nil slot))))))))

;; ── AST-node accessors ────────────────────────────────────────────────

;; Allocate a flat AST-node block (reuses form-create verbatim).
(defn ast-node-create [ctx typeKey slots] (form-create ctx typeKey slots))

;; Raw type-key @+0 of a (purported) AST-node block.
(defn ast-node-type-key [ctx off] (-type-key ctx off))

;; Is `off` an AST-node block we recognize?
(defn ast-node-block? [ctx off] (.has -ast-node-key-set (ast-node-type-key ctx off)))

;; The analyzer op STRING of an AST-node block, or null.
(defn ast-node-op [ctx off]
  (let [s (vs.core/aget ast-node-shapes (ast-node-type-key ctx off))]
    (if s (.-op s) nil)))

;; field slot i's i32 (@+24+i*4).
(defn ast-node-slot [ctx off i] (form-nth ctx off i))

;; Decode a STRING_LEAF's bytes to a JS string (kx string reads).
(defn -read-leaf-str [ctx leaf]
  (let [n (.string_length (.-kx ctx) leaf)
        o (js/Uint8Array. n)]
    (loop [k 0]
      (if (< k n)
        (do (vs.core/aset o k (.string_byte_at (.-kx ctx) leaf k))
            (recur (+ k 1)))
        nil))
    (.decode -knc-dec o)))

;; Is `payload` in view bounds for a type-key/count read? (the pre-check
;; that stands in for a catch around probe reads.)
(defn -block-probe-in-bounds? [ctx payload]
  (let [slab (.-slab ctx)]
    (._refreshViews slab)
    (if (> (+ payload 28) (.-byteLength (-kview slab)))
      false
      true)))

;; Normalize a child-slot offset to the real child
;; AST-node/FORM offset. A leaf-producing arm's slot holds a BOXED-INT32
;; whose payload is the real child offset (its vs-analyze result crossed
;; the uni dispatcher tv → box_i32); a native-ctor arm's slot is a RAW
;; AST-node offset. Un-box iff the payload points at a recognized AST-node or
;; FORM block. Negative slots are io HANDLES — passed
;; through for the consumer's ctx.__uniDeref.
(defn ast-node-child-off [ctx slot]
  (cond
    (nil? slot) slot
    (js/Object.is (-i32 slot) 0) slot
    (< slot 0) slot
    (not (js/Object.is (-type-key ctx slot) typekey-int32)) slot
    :else
    (let [payload (from-int ctx slot)]
      (if (or (not (js-number? payload)) (<= payload 0))
        slot
        (if (not (-block-probe-in-bounds? ctx payload))
          slot
          (if (or (ast-node-block? ctx payload)
                  (form-list? ctx payload)
                  (form-vector? ctx payload))
            payload
            slot))))))

;; Marshal a raw JS string into a STRING_LEAF, returning its offset
;; (0 ⇒ null). For 'str' field producers.
(defn ast-node-str [ctx s]
  (if (nil? s)
    0
    (let [b (.encode -knc-enc (js/String s))
          slab (.-slab ctx)
          offset (.-offset (if (<= (.-length b) 64)
                            (.allocateInClass slab 4)
                            (.allocate slab (.-length b))))]
      (._refreshViews slab)
      (loop [i 0]
        (if (< i (.-length b))
          (do (vs.core/aset (-ku8 slab) (+ offset i) (vs.core/aget b i))
              (recur (+ i 1)))
          nil))
      (._refreshViews slab)
      (let [leaf (.string_create (.-kx ctx) offset (.-length b))]
        (._refreshViews slab)
        (-free-knc-temp slab offset)
        leaf))))

;; Write a single shape field of an EXISTING AST-node block IN PLACE — the
;; producer-side mirror for post-build decorations (finalizeSingleFn).
;; No-ops on an unknown field or a composite kind so it stays total.
(defn ast-node-set-field [ctx off fieldName value]
  (let [s (vs.core/aget ast-node-shapes (ast-node-type-key ctx off))]
    (if (not s)
      nil
      (let [idx (-field-idx (.-fields s) fieldName)]
        (if (< idx 0)
          nil
          (let [kind (vs.core/aget (vs.core/aget (.-fields s) idx) 1)
                slotVal (cond
                          (js/Object.is kind "i32") (-i32 value)
                          (js/Object.is kind "i32n") (if (nil? value) 0 (-i32 value))
                          (js/Object.is kind "bool") (if (-js-truthy value) 1 0)
                          (js/Object.is kind "val") (if (js/Object.is value js/undefined) 0 (to-form-val ctx value))
                          (js/Object.is kind "str") (ast-node-str ctx value)
                          (js/Object.is kind "child") (if (nil? value) 0 (-i32 value))
                          :else js/undefined)]
            (if (js/Object.is slotVal js/undefined)
              nil   ;; composite kind — not a single-slot scalar write
              (do
                (._refreshViews (.-slab ctx))
                (.setInt32 (-kview (.-slab ctx)) (+ (+ off form-elem0-off) (* idx 4)) slotVal true)
                nil))))))))

;; irGet(astNode, fieldName) — STAGE-1 kinds (i32/bool/val/str/child/
;; children). A FLOAT64 'val' re-tags as a reader-TAGGED float (boxed
;; Number + _isFloat) so emitLiteral emits LIT_FLOAT, scoped HERE.
(defn ast-node-field [ctx off fieldName]
  (let [s (vs.core/aget ast-node-shapes (ast-node-type-key ctx off))]
    (if (not s)
      js/undefined
      (let [i (-field-idx (.-fields s) fieldName)]
        (if (< i 0)
          js/undefined
          (let [slot (ast-node-slot ctx off i)
                kind (vs.core/aget (vs.core/aget (.-fields s) i) 1)]
            (cond
              (js/Object.is kind "i32") slot
              (js/Object.is kind "bool") (if (js/Object.is slot 0) false true)
              (js/Object.is kind "val")
              (if (js/Object.is slot 0)
                js/undefined
                (if (js/Object.is (-type-key ctx slot) typekey-float64)
                  (let [n (js/Object (from-float ctx slot))]
                    (set! (.-_isFloat n) true)
                    n)
                  (from-val ctx slot)))
              (js/Object.is kind "str")
              (if (js/Object.is slot 0) nil (-read-leaf-str ctx slot))
              (js/Object.is slot 0) nil
              (js/Object.is kind "child") (ast-node-child-off ctx slot)
              :else slot)))))))

;; ── offset-keyed AUX side table (loc/structPath/defName/form/context) ─
;; Mirrors ir's _irSourcePositions exactly; per-ctx, cleared by the
;; analyze prelude. The last-installed ctx rides a module box (same
;; single-thread contract as the JS module-level _lastAuxCtx).
(def -last-aux-ctx-box (js/Array.of nil))

(defn ast-node-aux-clear []
  (let [c (vs.core/aget -last-aux-ctx-box 0)]
    (if (and c (.-_astNodeAux c))
      ;; fresh-dict swap — the shim-era .clear was a silent no-op; every
      ;; reader re-derives the map through -ast-node-aux-map/ctx field reads,
      ;; so identity is not load-bearing across a clear.
      (do (set! (.-_astNodeAux c) (js/JSON.parse "{}")) nil)
      nil)))

;; loc for a DRIVER-RETURNED analyzed node via the __astNodeOff stamp:
;; only the analyze driver's return attaches loc.
(defn ast-node-loc-for [nd]
  (let [off (if (js-object? nd) (.-__astNodeOff nd) nil)
        c (vs.core/aget -last-aux-ctx-box 0)]
    (if (or (nil? off) (js/Object.is (-i32 off) 0)
            (nil? c) (not (.-_astNodeAux c)))
      js/undefined
      (let [r (vs.core/aget (.-_astNodeAux c) off)]
        (if r (.-loc r) js/undefined)))))

(defn -ast-node-aux-map [ctx]
  (if (not (.-_astNodeAux ctx)) (set! (.-_astNodeAux ctx) (js/JSON.parse "{}")) nil)
  (vs.core/aset -last-aux-ctx-box 0 ctx)
  (.-_astNodeAux ctx))

;; Record an aux value for an AST-node offset.
(defn ast-node-set-aux [ctx off key value]
  (if (or (nil? off) (js/Object.is (-i32 off) 0) (nil? value))
    nil
    (let [m (-ast-node-aux-map ctx)
          rec0 (vs.core/aget m off)
          rec (if rec0 rec0 (let [r (js/JSON.parse "{}")] (vs.core/aset m off r) r))]
      (vs.core/aset rec key value)
      nil)))

;; Read an aux value for an AST-node offset (undefined if unset).
(defn ast-node-get-aux [ctx off key]
  (let [m (.-_astNodeAux ctx)]
    (if (not m)
      js/undefined
      (let [rec (vs.core/aget m off)]
        (if rec (vs.core/aget rec key) js/undefined)))))

;; ── BINDING records (let/loop/letfn bindings + fn params) ─────────────
;; Flat 4-slot: slot i32 @+24 · name str-leaf @+28 · init child @+32
;; (0 ⇒ none) · rest bool @+36.
(defn ast-node-binding-create [ctx slot nameLeaf initOff rest]
  (form-create ctx ast-node-binding
              (js/Array.of (-i32 slot) (-i32 nameLeaf)
                           (-i32 initOff) (if (-js-truthy rest) 1 0))))
(defn ast-node-binding? [ctx off]
  (js/Object.is (-type-key ctx off) ast-node-binding))
(defn ast-node-binding-slot [ctx off] (form-nth ctx off 0))
(defn ast-node-binding-name [ctx off]
  (let [leaf (form-nth ctx off 1)]
    (if (js/Object.is leaf 0) nil (-read-leaf-str ctx leaf))))
;; init normalizes exactly as the 'child' field kind (a box_i32-of-
;; offset from a tv-crossed producer un-boxes to the payload).
(defn ast-node-binding-init [ctx off]
  (let [i (form-nth ctx off 2)]
    (if (js/Object.is i 0) nil (ast-node-child-off ctx i))))
(defn ast-node-binding-rest [ctx off]
  (if (js/Object.is (form-nth ctx off 3) 0) false true))
;; letfn two-pass: in-place write of the init CHILD slot (@+32). `off`
;; is a fresh, unsealed per-compile block, so the write is safe.
(defn ast-node-binding-set-init [ctx off initOff]
  (._refreshViews (.-slab ctx))
  (.setInt32 (-kview (.-slab ctx)) (+ (+ off form-elem0-off) 8) (-i32 initOff) true)
  off)

;; ── METAMAP (def/fn meta plain-JS object → flat MAP-form) ─────────────
;; line/col EXCLUDED (they ride the loc aux side table); 0 for
;; null/empty meta. Accepts the reader's flat [k v …] `._type === 'map'`
;; array (slab-forms-OFF leg-0) or a plain JS object.
(defn ast-node-meta-create [ctx meta]
  (cond
    (nil? meta) 0

    (and (js/Array.isArray meta) (js/Object.is (.-_type meta) "map"))
    (let [elems (js/Array.of)]
      (loop [i 0]
        (if (< (+ i 1) (.-length meta))
          (let [k (vs.core/aget meta i)
                name (if (and (js-object? k) (js/Object.is (.-_type k) "keyword"))
                       (if (.-ns k) (str (.-ns k) "/" (.-name k)) (.-name k))
                       (js/String k))]
            (if (or (js/Object.is name "line") (js/Object.is name "col"))
              nil
              (do (.push elems (-keyword-create ctx name nil))
                  (.push elems (to-form-val ctx (vs.core/aget meta (+ i 1))))))
            (recur (+ i 2)))
          nil))
      (if (js/Object.is (.-length elems) 0) 0 (form-map-create ctx elems)))

    :else
    (let [ks (js/Object.keys meta)
          elems (js/Array.of)]
      (loop [i 0]
        (if (< i (.-length ks))
          (let [k (vs.core/aget ks i)]
            (if (or (js/Object.is k "line") (js/Object.is k "col"))
              nil
              (do (.push elems (-keyword-create ctx k nil))
                  (.push elems (to-form-val ctx (vs.core/aget meta k)))))
            (recur (+ i 1)))
          nil))
      (if (js/Object.is (.-length elems) 0) 0 (form-map-create ctx elems)))))

;; Decode a flat meta MAP-form back to the plain JS meta object (0 ⇒ null).
(defn ast-node-meta-read [ctx off]
  (if (or (nil? off) (js/Object.is (-i32 off) 0))
    nil
    (let [n (form-count ctx off)
          out (js/JSON.parse "{}")]
      (loop [i 0]
        (if (< i n)
          (let [kw (-from-keyword ctx (form-nth ctx off i))
                key (if (.-ns kw) (str (.-ns kw) "/" (.-name kw)) (.-name kw))]
            (vs.core/aset out key (from-val ctx (form-nth ctx off (+ i 1))))
            (recur (+ i 2)))
          nil))
      out)))

;; ── ast-node-field-extended — kind-aware reader for the STAGE-2 field kinds ─
;; (i32n/metamap/bindings/i32-children/aux; delegates STAGE-1 kinds to
;; ast-node-field, byte-identical semantics.)
(defn ast-node-field-extended [ctx off fieldName]
  (let [s (vs.core/aget ast-node-shapes (ast-node-type-key ctx off))]
    (if (not s)
      js/undefined
      (let [i (-field-idx (.-fields s) fieldName)]
        (if (< i 0)
          js/undefined
          (let [kind (vs.core/aget (vs.core/aget (.-fields s) i) 1)
                slot (ast-node-slot ctx off i)]
            (cond
              (js/Object.is kind "i32n") (if (js/Object.is slot 0) nil slot)
              (js/Object.is kind "metamap") (ast-node-meta-read ctx slot)

              (js/Object.is kind "i32-children")
              (if (js/Object.is slot 0)
                nil
                (let [n (form-count ctx slot)
                      out (js/Array.of)]
                  (loop [k 0]
                    (if (< k n)
                      (do (.push out (form-nth ctx slot k))
                          (recur (+ k 1)))
                      nil))
                  out))

              (js/Object.is kind "bindings")
              (if (js/Object.is slot 0)
                nil
                (let [n (form-count ctx slot)
                      out (js/Array.of)]
                  (loop [k 0]
                    (if (< k n)
                      (let [b (form-nth ctx slot k)
                            rec (js/JSON.parse "{}")]
                        (set! (.-slot rec) (ast-node-binding-slot ctx b))
                        (set! (.-name rec) (ast-node-binding-name ctx b))
                        (let [init (ast-node-binding-init ctx b)]
                          (if (nil? init) nil (set! (.-init rec) init)))
                        (if (ast-node-binding-rest ctx b) (set! (.-rest rec) true) nil)
                        (.push out rec)
                        (recur (+ k 1)))
                      nil))
                  out))

              ;; a wasm-built node (jit_wasm.vs w5-emit-anode-ctor
              ;; make-quote-node) carries an aux field's slab offset IN THE SLOT a JS-built
              ;; node fills with the 0 placeholder, with no side-table entry; 0 stays unset.
              (js/Object.is kind "aux") (let [a (ast-node-get-aux ctx off fieldName)]
                                          (if (nil? a) (if (js/Object.is slot 0) js/undefined slot) a))
              :else (ast-node-field ctx off fieldName))))))))

;; raw slot for a named field (metamap/i32n round-trip paths).
(defn -ast-node-slot-of [ctx off fieldName]
  (let [s (vs.core/aget ast-node-shapes (ast-node-type-key ctx off))]
    (if (not s)
      0
      (let [i (-field-idx (.-fields s) fieldName)]
        (if (< i 0) 0 (ast-node-slot ctx off i))))))

;; count of a 'children'/'bindings'/'i32-children' field (slot is a
;; FORM-list).
(defn ast-node-child-count-extended [ctx off fieldName]
  (let [slot (-ast-node-slot-of ctx off fieldName)]
    (if (js/Object.is slot 0) 0 (form-count ctx slot))))

;; i-th child OFFSET of a 'children'/'bindings' field (box-normalized).
(defn ast-node-child-at-extended [ctx off fieldName k]
  (let [slot (-ast-node-slot-of ctx off fieldName)]
    (if (js/Object.is slot 0) 0 (ast-node-child-off ctx (form-nth ctx slot k)))))

;; ── from-ast-node — AST-node slab block → the JS {op} object (round-trip) ─
;; Decodes an AST node back to the exact plain-JS {op} object the
;; analyzer's mk* would have built (lossless; field order mirrors the
;; analyzer object literals; absent optional fields are null).

(defn -from-ast-node-child [ctx off name]
  (let [c (ast-node-field-extended ctx off name)]
    (if (nil? c) nil (from-ast-node ctx c))))

(defn -from-ast-node-children [ctx off name]
  (let [cnt (ast-node-child-count-extended ctx off name)
        out (js/Array.of)]
    (loop [i 0]
      (if (< i cnt)
        (do (.push out (from-ast-node ctx (ast-node-child-at-extended ctx off name i)))
            (recur (+ i 1)))
        nil))
    out))

(defn -from-ast-node-bindings [ctx off name]
  (let [recs (ast-node-field-extended ctx off name)
        out (js/Array.of)]
    (if (nil? recs)
      out
      (do
        (loop [i 0]
          (if (< i (.-length recs))
            (let [r (vs.core/aget recs i)
                  o (js/JSON.parse "{}")]
              (set! (.-slot o) (.-slot r))
              (set! (.-name o) (.-name r))
              (if (nil? (.-init r)) nil (set! (.-init o) (from-ast-node ctx (.-init r))))
              (if (.-rest r) (set! (.-rest o) true) nil)
              (.push out o)
              (recur (+ i 1)))
            nil))
        out))))

;; The per-op object build (field order = the analyzer literals).
(defn -from-ast-node-by-op [ctx off op]
  (let [o (js/JSON.parse "{}")]
    (set! (.-op o) op)
    (cond
      (js/Object.is op "literal") (set! (.-value o) (ast-node-field-extended ctx off "value"))
      (js/Object.is op "local")
      (do (set! (.-slot o) (ast-node-field-extended ctx off "slot"))
          (set! (.-name o) (ast-node-field-extended ctx off "name")))
      (or (js/Object.is op "var") (js/Object.is op "var-ref"))
      (do (set! (.-id o) (ast-node-field-extended ctx off "id"))
          (set! (.-name o) (ast-node-field-extended ctx off "name")))
      (js/Object.is op "js-var") (set! (.-name o) (ast-node-field-extended ctx off "name"))
      (or (js/Object.is op "js-await") (js/Object.is op "throw"))
      (set! (.-expr o) (-from-ast-node-child ctx off "expr"))
      (js/Object.is op "js*")
      (do (set! (.-template o) (ast-node-field-extended ctx off "template"))
          (set! (.-args o) (-from-ast-node-children ctx off "args")))
      (js/Object.is op "set!")
      (do (set! (.-target o) (-from-ast-node-child ctx off "target"))
          (set! (.-val o) (-from-ast-node-child ctx off "val")))
      (js/Object.is op "interop")
      (do (set! (.-method o) (ast-node-field-extended ctx off "method"))
          (set! (.-target o) (-from-ast-node-child ctx off "target"))
          (set! (.-args o) (-from-ast-node-children ctx off "args")))
      (js/Object.is op "interop-prop")
      (do (set! (.-prop o) (ast-node-field-extended ctx off "prop"))
          (set! (.-target o) (-from-ast-node-child ctx off "target")))
      (js/Object.is op "interop-prop-sym") (set! (.-prop o) (ast-node-field-extended ctx off "prop"))
      (js/Object.is op "interop-method-sym") (set! (.-method o) (ast-node-field-extended ctx off "method"))
      (js/Object.is op "new")
      (do (set! (.-class o) (ast-node-field-extended ctx off "class"))
          (set! (.-args o) (-from-ast-node-children ctx off "args")))
      (js/Object.is op "quote")
      ;; a wasm-built quote node carries the FORM offset in
      ;; slot 0 (see the "aux" arm above); __vs-toJsForm on the IR side decodes a slab form.
      (let [f0 (ast-node-get-aux ctx off "form")
            f1 (if (nil? f0) (-ast-node-slot-of ctx off "form") f0)]
        (set! (.-form o) (if (or (nil? f1) (js/Object.is f1 0)) nil f1)))
      (js/Object.is op "map")
      (do (set! (.-keys o) (-from-ast-node-children ctx off "keys"))
          (set! (.-vals o) (-from-ast-node-children ctx off "vals")))
      (or (js/Object.is op "vector") (js/Object.is op "set"))
      (set! (.-items o) (-from-ast-node-children ctx off "items"))
      (js/Object.is op "ns")
      (do (set! (.-name o) (ast-node-field-extended ctx off "name"))
          (let [c0 (ast-node-get-aux ctx off "context")]
            (set! (.-context o) (if (nil? c0) nil c0))))
      (js/Object.is op "recur") (set! (.-args o) (-from-ast-node-children ctx off "args"))
      (js/Object.is op "do") (set! (.-forms o) (-from-ast-node-children ctx off "forms"))
      (js/Object.is op "if")
      (do (set! (.-test o) (-from-ast-node-child ctx off "test"))
          (set! (.-then o) (-from-ast-node-child ctx off "then"))
          (set! (.-else o) (-from-ast-node-child ctx off "else")))
      (js/Object.is op "call")
      (do (set! (.-fn o) (-from-ast-node-child ctx off "fn"))
          (set! (.-args o) (-from-ast-node-children ctx off "args")))
      (or (js/Object.is op "let") (js/Object.is op "letfn"))
      (do (set! (.-bindings o) (-from-ast-node-bindings ctx off "bindings"))
          (set! (.-body o) (-from-ast-node-child ctx off "body")))
      (js/Object.is op "loop")
      (do (set! (.-bindings o) (-from-ast-node-bindings ctx off "bindings"))
          (set! (.-body o) (-from-ast-node-child ctx off "body"))
          (set! (.-budget o) (ast-node-field-extended ctx off "budget")))
      (js/Object.is op "try")
      (do (set! (.-body o) (-from-ast-node-child ctx off "body"))
          (set! (.-catches o) (-from-ast-node-children ctx off "catches"))
          (set! (.-finally o) (-from-ast-node-child ctx off "finally")))
      (js/Object.is op "catch")
      (do (set! (.-type o) (ast-node-field-extended ctx off "type"))
          (set! (.-bind o) (ast-node-field-extended ctx off "bind"))
          (set! (.-bindSlot o) (ast-node-field-extended ctx off "bindSlot"))
          (set! (.-body o) (-from-ast-node-child ctx off "body")))
      (js/Object.is op "def")
      (do (set! (.-name o) (ast-node-field-extended ctx off "name"))
          (set! (.-nameId o) (ast-node-field-extended ctx off "nameId"))
          (set! (.-init o) (-from-ast-node-child ctx off "init"))
          (set! (.-meta o) (ast-node-meta-read ctx (-ast-node-slot-of ctx off "meta")))
          (set! (.-defName o) (ast-node-field-extended ctx off "defName")))
      (js/Object.is op "fn")
      (if (ast-node-field-extended ctx off "multi")
        ;; multi-arity TOP node — name/selfSlot always carried.
        (do (set! (.-name o) (ast-node-field-extended ctx off "name"))
            (set! (.-arities o) (-from-ast-node-children ctx off "arities"))
            (set! (.-multi o) true)
            (set! (.-selfSlot o) (ast-node-field-extended ctx off "selfSlot")))
        ;; single-arity — name/selfSlot iff FINALIZED (the (fn […] …)
        ;; special form); letfn inner fns / multi arities stay bare.
        (do (set! (.-params o) (-from-ast-node-bindings ctx off "params"))
            (set! (.-body o) (-from-ast-node-child ctx off "body"))
            (set! (.-variadic o) (ast-node-field-extended ctx off "variadic"))
            (let [co (ast-node-field-extended ctx off "closedOver")]
              (set! (.-closedOver o) (if (nil? co) (js/Array.of) co)))
            (if (ast-node-field-extended ctx off "finalized")
              (do (set! (.-selfSlot o) (ast-node-field-extended ctx off "selfSlot"))
                  (set! (.-name o) (ast-node-field-extended ctx off "name")))
              nil)
            (let [zone (ast-node-field-extended ctx off "zone")]
              (if (nil? zone) nil (set! (.-zone o) zone)))))
      :else nil)
    o))

(defn from-ast-node [ctx off]
  (if (or (nil? off) (js/Object.is (-i32 off) 0))
    nil
    (let [tk (ast-node-type-key ctx off)
          s (vs.core/aget ast-node-shapes tk)]
      (cond
        (not s) nil

        ;; ast-node-binding is not an {op} node — guard for direct calls.
        (js/Object.is tk ast-node-binding)
        (let [rec (js/JSON.parse "{}")]
          (set! (.-slot rec) (ast-node-binding-slot ctx off))
          (set! (.-name rec) (ast-node-binding-name ctx off))
          (let [init (ast-node-binding-init ctx off)]
            (if (nil? init) nil (set! (.-init rec) (from-ast-node ctx init))))
          (if (ast-node-binding-rest ctx off) (set! (.-rest rec) true) nil)
          rec)

        :else
        (let [node (-from-ast-node-by-op ctx off (.-op s))]
          ;; B-LOC — universal structPath/defName decorations (presence-
          ;; gated exactly as the JS analyzer arm) + the non-enumerable
          ;; __astNodeOff source-offset stamp (frozen objects skipped —
          ;; the isExtensible pre-check replaces the JS catch).
          (let [sp (ast-node-get-aux ctx off "structPath")]
            (if (nil? sp) nil (set! (.-structPath node) sp)))
          (let [dn (ast-node-get-aux ctx off "defName")]
            (if (or (nil? dn) (not (nil? (.-defName node))))
              nil
              (set! (.-defName node) dn)))
          (if (js/Object.isExtensible node)
            (let [desc (js/JSON.parse "{}")]
              (set! (.-value desc) off)
              (set! (.-enumerable desc) false)
              (set! (.-configurable desc) true)
              (set! (.-writable desc) true)
              (js/Object.defineProperty node "__astNodeOff" desc)
              nil)
            nil)
          node)))))

;; ── native-construction ABI (pure ctors over pre-marshaled slots) ─────

;; The GENERAL flat-AST-node ctor: slots ride an existing FORM-list block.
(defn ast-node-ctor-slots [ctx typeKey slotsListOff]
  (if (or (nil? slotsListOff) (js/Object.is (-i32 slotsListOff) 0))
    (form-create ctx typeKey (js/Array.of))
    (let [n (form-count ctx slotsListOff)
          slots (js/Array.of)]
      (loop [i 0]
        (if (< i n)
          (do (.push slots (form-nth ctx slotsListOff i))
              (recur (+ i 1)))
          nil))
      (form-create ctx typeKey slots))))

;; Fixed-arity fast paths for the dominant small shapes.
(defn ast-node-ctor-1 [ctx typeKey a] (form-create ctx typeKey (js/Array.of (-i32 a))))
(defn ast-node-ctor-2 [ctx typeKey a b] (form-create ctx typeKey (js/Array.of (-i32 a) (-i32 b))))
(defn ast-node-ctor-3 [ctx typeKey a b c] (form-create ctx typeKey (js/Array.of (-i32 a) (-i32 b) (-i32 c))))
(defn ast-node-ctor-4 [ctx typeKey a b c d] (form-create ctx typeKey (js/Array.of (-i32 a) (-i32 b) (-i32 c) (-i32 d))))
(defn ast-node-ctor-5 [ctx typeKey a b c d e] (form-create ctx typeKey (js/Array.of (-i32 a) (-i32 b) (-i32 c) (-i32 d) (-i32 e))))

;; ast-node-fn family — ALL 10 slots always built (a native arm building
;; fewer would leave the trailing fields OOB).
(defn ast-node-fn-node-create [ctx params body]
  (form-create ctx ast-node-fn (js/Array.of (-i32 params) (-i32 body) 0 0 0 0 0 0 0 0)))
(defn ast-node-fn-arity-create [ctx params body variadic closedOver]
  (form-create ctx ast-node-fn (js/Array.of (-i32 params) (-i32 body) (if (-js-truthy variadic) 1 0) (-i32 closedOver) 0 0 0 0 0 0)))
(defn ast-node-fn-multi-create [ctx name arities selfSlot]
  (form-create ctx ast-node-fn (js/Array.of 0 0 0 0 1 (-i32 arities) (-i32 selfSlot) (-i32 name) 0 0)))

;; Nil-safe i32n unbox (k.uz) — a box_i32's payload @+16, or 0 for a
;; NIL/non-INT32 block (the inline unbox is NOT nil-safe).
(defn unbox-i32n-off [ctx off]
  (if (or (nil? off) (js/Object.is (-i32 off) 0))
    0
    (let [slab (.-slab ctx)]
      (._refreshViews slab)
      (if (not (js/Object.is (.getInt32 (-kview slab) off true) typekey-int32))
        0
        (.getInt32 (-kview slab) (+ off 16) true)))))

;; ── the TRANSIENT-VEC ACCUMULATOR substrate ───────────────────────────
;; create → push* → persist → read, TOTAL over the linear accumulator
;; use; -4 (VEC_MUT_SPILL_DEEP) falls over to the persistent path.

(def -VEC_MUT_SPILL_DEEP -4)

;; Stage a fresh 64-B slot for vec_push_mut* (written by the kernel's
;; slot writer; freed by the caller after the copy).
(defn -stage-extcid [ctx valOff]
  (let [slot (.-offset (.allocateInClass (.-slab ctx) 4))]   ;; 64 B: one slot
    (._refreshViews (.-slab ctx))
    (-stage-extcid-into ctx slot valOff)
    slot))

;; Create an owner-stamped transient accumulator vec (root offset > 0).
(defn vec-accumulator-create [ctx owner] (.vec_transient (.-kx ctx) (-i32 owner)))

;; Push a JS value; returns the root to CONTINUE with (same root in
;; place, or a NEW persistent root after the spill fall-over). Throws on
;; a kernel allocation failure (negative other than -4).
(defn vec-accumulator-push [ctx t v]
  (let [kx (.-kx ctx)
        slab (.-slab ctx)
        valOff (to-val ctx v)
        slot (-stage-extcid ctx valOff)
        r (if (js/Object.is (.vec_is_transient kx t) 1)
            (let [r1 (.vec_push_mut_spill kx t slot)]
              (if (js/Object.is r1 -VEC_MUT_SPILL_DEEP)
                ;; fall over: seal, then persistent-conj — linear-use-correct.
                (do (.vec_persistent kx t)
                    (.vec_conj_off kx t valOff))
                r1))
            (.vec_conj_off kx t valOff))]
    (._refreshViews slab)
    (-free-knc-temp slab slot)
    (if (< r 0)
      (throw (js/Error. (str "vec-accumulator-push: kernel sentinel " r)))
      r)))

;; In-place tail push for a LINEAR caller-OWNED root (the k.vj seam);
;; returns the root, or a NEGATIVE sentinel meaning "not appended, root
;; byte-identical" so the caller falls back to persistent conj. The
;; staging slot is not freed in a `finally`, so a wasm trap mid-push
;; leaks that one call-bounded slot (Invariant-F posture, same class as
;; the -read-vec-elem-offs note).
(defn vec-push-in-place [ctx root valOff]
  (let [kx (.-kx ctx)
        slab (.-slab ctx)]
    (if (or (nil? valOff) (js/Object.is (-i32 valOff) 0) (< valOff 0)
            (js/Object.is (.vec_is_transient kx root) 1))
      -VEC_MUT_SPILL_DEEP
      (let [slot (-stage-extcid ctx valOff)]
        (.vec_mark_transient kx root 0)
        (let [r (.vec_push_mut_spill kx root slot)]
          (._refreshViews slab)
          (-free-knc-temp slab slot)
          (if (< r 0)
            (do (.vec_unmark_transient kx root)
                r)
            (.vec_persistent kx r)))))))

;; Finish the accumulator: seal a still-transient root (idempotent).
(defn vec-accumulator-persist [ctx t]
  (if (js/Object.is (.vec_is_transient (.-kx ctx) t) 1)
    (.vec_persistent (.-kx ctx) t)
    t))

;; Free a STILL-TRANSIENT accumulator's root + tail leaf (@+289) + the
;; one spilled trie leaf (@+545), so a released accumulator leaks nothing.
;; No-op (false) for persistent roots. Element value blocks are NOT
;; freed here (vec-accumulator-drain owns that leg).
(defn vec-accumulator-release [ctx t]
  (let [kx (.-kx ctx)
        slab (.-slab ctx)]
    (if (or (nil? t) (js/Object.is (-i32 t) 0)
            (not (js/Object.is (.vec_is_transient kx t) 1)))
      false
      (do
        (._refreshViews slab)
        (let [tail (.getInt32 (-kview slab) (+ t 289) true)
              spill (.getInt32 (-kview slab) (+ t 353) true)]   ;; the trie slot's INNER (vec_transient.vs VECT_TRIE_SLOT_OFF 337 + 16; v2's 545)
          (if (js/Object.is tail 0) nil (-free-knc-temp slab tail))
          (if (js/Object.is spill 0) nil (-free-knc-temp slab spill))
          (-free-knc-temp slab t)
          true)))))

;; Element count (tag-agnostic kernel reader).
(defn vec-accumulator-count [ctx t] (.vec_count (.-kx ctx) t))

;; Decode element i back to a JS value via the kernel's own nth.
(defn vec-accumulator-nth [ctx t i] (from-val ctx (.vec_nth_off (.-kx ctx) t (-i32 i))))

;; Materialize the elements into a fresh JS array AND free each
;; element's value block (every element is a fresh single-owner scalar
;; leaf). Call before vec-accumulator-release.
(defn vec-accumulator-drain [ctx t]
  (let [kx (.-kx ctx)
        n (.vec_count kx t)
        a (js/Array.of)]
    (loop [i 0]
      (if (< i n)
        (let [off (.vec_nth_off kx t (-i32 i))]
          (.push a (from-val ctx off))
          (if (> off 0) (-free-knc-temp (.-slab ctx) off) nil)
          (recur (+ i 1)))
        nil))
    a))

;; ═══════════════════════════════════════════════════════════════════════
;; ── VEC-ACCUMULATOR HANDLE REGISTRY (the JS-runtime accumulators) ────
;;    ──────────────────────────────────────────────────────────────────
;;
;; The new-js-array / js-array-push accumulator idiom over the kernel
;; transient vec (the vec-accumulator-* substrate ABOVE — same ns, so the
;; registry sits beside its only dependency and is a singleton by
;; construction). Handles are negative ints counting DOWN from -0x40000000
;; (-1073741824) — disjoint from slab offsets, self-slots and -1
;; sentinels; membership is EXACT (a lookup in the registry), which
;; sentinel-decoding consumers depend on. Entry: {root, arr} — arr nil ⇒
;; vec-backed at root; arr non-nil ⇒ demoted, arr is the accumulator.
;; Demote-at-first-consume frees the vec's slab. Thread-safety
;; (auto-parallelizing runtime rule): the
;; registry is compile-time single-threaded state (the documented
;; reader/analyzer posture); it never crosses a worker boundary.
;; On the native slab target the slab vector builder below replaces
;; this registry (see -acc-slab-leg?).
;; NUMBER TRUTHINESS: .vs truthiness is Clojure's (0 is truthy), so
;; every "is the root nonzero" read below is an explicit Object.is.

;; typeof x === 'number' without typeof (the emit envelope has no typeof
;; builtin): finite, NaN, or ±Infinity.
(defn- -va-num? [x]
  (if (nil? x)
    false
    (or (js/Number.isFinite x) (js/Number.isNaN x)
        (js/Object.is x js/Infinity) (js/Object.is x (- 0 js/Infinity)))))

;; typeof-free string test (a primitive whose boxed ctor is String)
(defn- -va-host-obj? [x]
  (if (nil? x) false (js/Object.is (js/Object x) x)))
(defn- -va-str? [x]
  (if (nil? x)
    false
    (if (-va-host-obj? x) false (js/Object.is (.-constructor (js/Object x)) js/String))))

;; -0x40000000 SPELLED AS ARITHMETIC: the js-emit renders the literal
;; -1073741824 as the STRING "-1073741824" (measured — small negatives
;; like -4 emit as numbers; the large-magnitude negative falls off the
;; int-intern window into a string path). (bit-shift-left -1 30) is the
;; same i32, through proven small-literal vocabulary.
(def -VEC_ACCUMULATOR_HANDLE_BASE (bit-shift-left -1 30))

(defn- -mk-vec-accumulator-state []
  (let [o (js/Object.)]
    (set! (.-forced o) nil)
    (set! (.-ctx o) nil)
    (set! (.-nextHandle o) -VEC_ACCUMULATOR_HANDLE_BASE)
    (set! (.-minHandleEver o) -VEC_ACCUMULATOR_HANDLE_BASE)
    (set! (.-accumulators o) (js/JSON.parse "{}"))
    (set! (.-minted o) 0)
    (set! (.-demoted o) 0)
    (set! (.-vecPushes o) 0)
    (set! (.-released o) 0)
    (set! (.-dbgHits o) 0)
    o))
(def vec-accumulator-state (-mk-vec-accumulator-state))

(def -VEC_ACCUMULATOR_OWNER 0xb2)   ;; the accumulator owner stamp (vec_transient's ow param)

;; gate: default ON; VS_VEC_ACCUM=0/false opts out; test override wins
(defn vec-accumulator-enabled? []
  (let [f (.-forced vec-accumulator-state)]
    (if (nil? f)
      (let [env (-env-var "VS_VEC_ACCUM")]
        (not (or (js/Object.is env "0") (js/Object.is env "false"))))
      f)))

(defn set-vec-accumulator-ctx [ctx]
  (set! (.-ctx vec-accumulator-state) ctx)
  nil)

;; active ⇔ gate ON ∧ ctx wired ∧ the accumulator lifecycle exports
;; exist. The export checks are presence probes (a missing export reads
;; undefined → falsy; a present one is a fn → truthy).
(defn vec-accumulator-producer-active? []
  (if (vec-accumulator-enabled?)
    (let [c (.-ctx vec-accumulator-state)]
      (if c
        (let [kxo (.-kx c)]
          (if kxo
            (if (.-vec_transient kxo)
              (if (.-vec_push_mut_spill kxo) true false)
              false)
            false))
        false))
    false))

;; stale-handle diagnostic (VS_VEC_ACCUM_DEBUG=1) — first 8 with stacks
(defn- -va-dbg-stale [where x]
  (let [S vec-accumulator-state]
    (if (or (not (js/Object.is (-env-var "VS_VEC_ACCUM_DEBUG") "1"))
            (>= (.-dbgHits S) 8))
      nil
      (if (or (> x -VEC_ACCUMULATOR_HANDLE_BASE) (< x (.-minHandleEver S)))
        nil
        (do (set! (.-dbgHits S) (+ (.-dbgHits S) 1))
            (-console-error (str "[vec-accumulator DEBUG] STALE handle " x " at " where
                                   " (live=" (.-length (js/Object.keys (.-accumulators S)))
                                   ", nextHandle=" (.-nextHandle S)
                                   ", minEver=" (.-minHandleEver S) ")")))))))

;; exact membership: is x a handle this registry minted?
(defn accumulator-handle? [x]
  (if (-va-num? x) (js/Object.hasOwn (.-accumulators vec-accumulator-state) x) false))

;; static screen mirroring to-val's envelope (the try in accumulator-push is the
;; belt for anything this mis-admits)
(defn- -va-pushable [v]
  (if (nil? v)
    true
    (if (or (js/Object.is v true) (js/Object.is v false))
      true
      (if (-va-num? v)
        (if (js/Number.isInteger v) (js/Object.is (-i32 v) v) false)
        (if (-va-str? v) (<= (.-length v) 2048) false)))))

;; demote the entry IN PLACE: drain the vec's elements to a JS array,
;; free the vec's slab blocks, cache the array. Handle stays stable.
(defn- -va-demote [e]
  (let [S vec-accumulator-state
        a (vec-accumulator-drain (.-ctx S) (.-root e))]
    (try (if (vec-accumulator-release (.-ctx S) (.-root e))
           (set! (.-released S) (+ (.-released S) 1))
           nil)
         (catch :default err nil))
    (set! (.-arr e) a)
    (set! (.-root e) 0)
    a))

;; slab target: the slab vector builder. Otherwise, gate ON: mint a handle
;; over a fresh kernel transient vec; gate OFF: a plain JS array.
(defn accumulator-new []
  (if (-acc-slab-leg?)
    (-acc-new (-acc-ctx))                 ;; the slab vector builder (below)
    (if (not (vec-accumulator-producer-active?))
      (js/Array.of)
      (let [S vec-accumulator-state
            h (.-nextHandle S)]
        (set! (.-nextHandle S) (- h 1))
        (if (< h (.-minHandleEver S)) (set! (.-minHandleEver S) h) nil)
        (let [e (js/Object.)]
          (set! (.-root e) (vec-accumulator-create (.-ctx S) -VEC_ACCUMULATOR_OWNER))
          (set! (.-arr e) nil)
          (vs.core/aset (.-accumulators S) h e))
        (set! (.-minted S) (+ (.-minted S) 1))
        h))))

;; push v onto accumulator acc (handle or JS array); returns acc — the
;; handle is stable across in-place spill, fall-over, and demote.
(defn accumulator-push [acc v]
  (if (-acc-slab-leg?)
    (-acc-push! (-acc-ctx) acc v)         ;; the linear push, the handle back
  (if (not (-va-num? acc))
    (do (.push acc v) acc)   ;; JS-array leg (gate off)
    (let [S vec-accumulator-state
          e (vs.core/aget (.-accumulators S) acc)]
      (if (nil? e)
        (do (-va-dbg-stale "accumulator-push" acc)
            (throw (js/Error. (str "vec-accumulator: push on unknown handle " acc))))
        (if (not (nil? (.-arr e)))
          (do (.push (.-arr e) v) acc)   ;; already demoted
          (let [pushed (if (-va-pushable v)
                         (try (do (set! (.-root e) (vec-accumulator-push (.-ctx S) (.-root e) v))
                                  (set! (.-vecPushes S) (+ (.-vecPushes S) 1))
                                  true)
                              (catch :default err false))   ;; to-val rejected — demote
                         false)]
            (if pushed
              acc
              (let [a (-va-demote e)]
                (.push a v)
                (set! (.-demoted S) (+ (.-demoted S) 1))
                acc)))))))))

;; push every element of items (handle, array) onto acc
(defn accumulator-push-all [acc items]
  (let [src (resolve-accumulator items)
        n (.-length src)]
    (if (not (-va-num? acc))
      (loop [i 0]
        (if (< i n)
          (do (.push acc (vs.core/aget src i)) (recur (+ i 1)))
          acc))
      (loop [i 0]
        (if (< i n)
          (do (accumulator-push acc (vs.core/aget src i)) (recur (+ i 1)))
          acc)))))

;; The reader's core-vocab ACCUMULATOR PAIR under this ns's own names,
;; JS-identifier spelled, so a qualified call
;; (`(vs.kernel-collections/reader_accum_new)`) reaches the same bodies
;; as the `reader-accum-new` / `reader-accum-push` core vocabulary
;; without a seam wire; the runtime's qualified-key arm answers this
;; spelling by munge (`rt.reader_accum_new`). Native,
;; jit_wasm.vs's w5-uni-env? arm keys on the SHORT callee name and
;; takes both spellings (k.vc / k.vj, in-frame).
(defn reader_accum_new [] (accumulator-new))
(defn reader_accum_push [acc v] (accumulator-push acc v))

;; ── THE SLAB VECTOR BUILDER ───────────────────────────────────────────────
;; ONE representation for the analyzer's accumulators and the emitter's vectors on
;; the native slab target — the .vs source of truth for the rep program-runtime.wat
;; serves ($accnew / $accpush / $accconj / $acc_seal; jit_wasm.vs's `-acc-*`
;; functions spell the same layout over the frame family). Why (measured
;; over the compile arm's memory on jit_wasm.vs): with the kernel's
;; persistent vec as the accumulator, each one cost an 832-B root
;; + a 10,240-B tail leaf (32 × 256-B ExtCID slots) — 1,236 MiB of
;; 2,006 — for a sealed FORM of a few dozen bytes.
;;
;;   HANDLE  'ACCB' 0x42434341 @0 · 2 @16 · data @24 · len @28          (32 B, class 3)
;;   DATA    'vec ' 0x76656320 @0 · fill @16 · cap @20 · 4-byte slots @24+4i   (the FORM layout)
;;
;; The data block IS a 'vec ' FORM (typekey@+0 · count@+16 · slots@+24) whose count
;; word is the FILL — the slots written; a handle sees len ≤ fill of them. The
;; LINEAR push (`-acc-push!`, the accumulators' — most analyzer.vs push sites
;; discard the result, so the handle is stable across growth) rewrites the handle
;; in place; the PERSISTENT conj (`-acc-conj`, core's `conj` on this rep) never
;; writes the receiver: a fresh handle shares the data block when the append fits
;; in place (len == fill, room) and copies the first len slots otherwise. Growth
;; doubles (10 → 2(n+1) …); the old block is forgotten, never zeroed.
;; Seal (`-acc-seal`): the data block ITSELF when len == fill (re-tagged for a
;; list/set/map consumer; cap zeroed so no later push writes a sealed FORM), else
;; an exact copy. Slab access is this file's own view idiom (`-kview` /
;; `.getInt32` / `.setInt32` / `.allocateInClass`), the JS runtime's real slab, so the
;; deftest (test/vs/slab_vec_builder_test.vs) runs the rep here and pins it
;; against jit_wasm.vs's frame-family functions. `accumulator-new` / `accumulator-push` /
;; `resolve-accumulator` take this path on the slab target only; otherwise
;; they use the handle registry above.
(def -ACCB-TK 0x42434341)      ;; 'ACCB'
(def -ACC-VEC-TK 0x76656320)   ;; 'vec ' — the FORM_VEC typekey
(def -ACC-CAP0 10)             ;; 24 + 40 = 64 B: class 4 exactly

;; the target test. jit_wasm.vs spells it `(.-_slabLeg :slab)` (the h.g `_slabLeg` arm answers
;; true on the native slab target; a JS keyword object reads undefined). In THIS file a keyword
;; is a JS string and a property read on a primitive goes through the propOrGet
;; proxy, whose `p in t` THROWS on a string (MEASURED: every JS-runtime `try` / `loop` /
;; `defprotocol` form died in accumulator-new) — so the string rep is tested
;; first and answers false without a read; a keyword BLOCK (the native target) takes the arm.
(defn- -acc-slab-leg? []
  (let [k :slab]
    (if (-va-str? k) false (if (.-_slabLeg k) true false))))
(defn -acc-ctx []
  (let [c (.-ctx vec-accumulator-state)]
    (if (nil? c) (throw (js/Error. "slab vector builder: no kernel ctx (set-vec-accumulator-ctx first)")) c)))
(defn- -acc-i32 [ctx off]
  (let [slab (.-slab ctx)]
    (._refreshViews slab)
    (.getInt32 (-kview slab) off true)))
(defn- -acc-set-i32! [ctx off v]
  (let [slab (.-slab ctx)]
    (._refreshViews slab)
    (.setInt32 (-kview slab) off (-i32 v) true)
    nil))
(defn -acc-handle? [ctx x]
  (if (-va-num? x)
    (if (< x 65536)
      false
      (let [slab (.-slab ctx)]
        (._refreshViews slab)
        (if (>= (+ x 32) (.-byteLength (-kview slab))) false (js/Object.is (-acc-i32 ctx x) -ACCB-TK))))
    false))
(defn -acc-cap-for [m] (if (< (* m 2) -ACC-CAP0) -ACC-CAP0 (* m 2)))
;; a fresh data block: 'vec ' · fill 0 · cap · slots stale (written before read — fill bounds the reads)
(defn -acc-data-new [ctx cap]
  (let [size (+ 24 (* cap 4))
        slab (.-slab ctx)
        d (.-offset (if (<= size 64) (.allocateInClass slab 4) (.allocate slab size)))]
    (-acc-set-i32! ctx d -ACC-VEC-TK)
    (-acc-set-i32! ctx (+ d 16) 0)
    (-acc-set-i32! ctx (+ d 20) cap)
    d))
;; a fresh handle over data d with length n — class 3 exactly (24 + 2 × 4 = 32 B)
(defn -acc-handle [ctx d n]
  (let [h (.-offset (.allocateInClass (.-slab ctx) 3))]
    (-acc-set-i32! ctx h -ACCB-TK)
    (-acc-set-i32! ctx (+ h 16) 2)
    (-acc-set-i32! ctx (+ h 24) d)
    (-acc-set-i32! ctx (+ h 28) n)
    h))
(defn -acc-data [ctx h] (-acc-i32 ctx (+ h 24)))
(defn -acc-len [ctx h] (-acc-i32 ctx (+ h 28)))
(defn -acc-slot [ctx d i] (-acc-i32 ctx (+ (+ d 24) (* i 4))))
;; the first n slots of src (a data block or any FORM: slots @+24 either way) into a fresh
;; data block of capacity cap, fill n
(defn -acc-data-copy [ctx src n cap]
  (let [d (-acc-data-new ctx cap)]
    (loop [i 0]
      (when (< i n)
        (-acc-set-i32! ctx (+ (+ d 24) (* i 4)) (-acc-slot ctx src i))
        (recur (+ i 1))))
    (-acc-set-i32! ctx (+ d 16) n)
    d))
;; append x as element n: in place when d is a live 'vec ' data block whose fill is exactly n
;; with room left; else into a copy of the first n slots (doubled). Answers the data block
;; that now holds n+1 elements.
(defn -acc-append [ctx d n x]
  (let [d2 (if (or (not (js/Object.is (-acc-i32 ctx d) -ACC-VEC-TK))
                   (not (js/Object.is (-acc-i32 ctx (+ d 16)) n))
                   (>= n (-acc-i32 ctx (+ d 20))))
             (-acc-data-copy ctx d n (-acc-cap-for (+ n 1)))
             d)]
    (-acc-set-i32! ctx (+ (+ d2 24) (* n 4)) x)
    (-acc-set-i32! ctx (+ d2 16) (+ n 1))
    d2))
(defn -acc-new [ctx] (-acc-handle ctx (-acc-data-new ctx -ACC-CAP0) 0))
;; the LINEAR push: the handle rewritten in place and answered
(defn -acc-push! [ctx h x]
  (let [n (-acc-len ctx h)]
    (-acc-set-i32! ctx (+ h 24) (-acc-append ctx (-acc-data ctx h) n x))
    (-acc-set-i32! ctx (+ h 28) (+ n 1))
    h))
;; the PERSISTENT conj: a fresh handle; the receiver is never written
(defn -acc-conj [ctx h x]
  (let [n (-acc-len ctx h)]
    (-acc-handle ctx (-acc-append ctx (-acc-data ctx h) n x) (+ n 1))))
(defn -acc-nth [ctx h i]
  (if (or (< i 0) (>= i (-acc-len ctx h)))
    (throw (js/Error. (str "slab vector builder: nth " i " outside " (-acc-len ctx h))))
    (-acc-slot ctx (-acc-data ctx h) i)))
;; seal: the vector as a FORM of typekey tk (the data block itself when it can, see above)
(defn -acc-seal [ctx h tk]
  (let [d (-acc-data ctx h)
        n (-acc-len ctx h)]
    (if (and (js/Object.is (-acc-i32 ctx (+ d 16)) n) (js/Object.is (-acc-i32 ctx d) -ACC-VEC-TK))
      (do (-acc-set-i32! ctx d tk)
          (-acc-set-i32! ctx (+ d 20) 0)
          d)
      (let [b (-acc-data-copy ctx d n n)]
        (-acc-set-i32! ctx b tk)
        (-acc-set-i32! ctx (+ b 20) 0)
        b))))
;; the seal at the accumulator API: the FORM (slab leg) / the JS array (JS leg, tk is the
;; consumer's brand there)
(defn accumulator-seal [acc tk]
  (if (-acc-slab-leg?)
    (-acc-seal (-acc-ctx) acc tk)
    (resolve-accumulator acc)))

;; handle → the accumulator's CURRENT elements as a JS array (vec-backed
;; entries decode ONCE then demote in place — freeing the vec's slab);
;; anything else passes through untouched, so guarded read sites are
;; byte-inert when the gate is off.
(defn resolve-accumulator [x]
  (if (-acc-slab-leg?)
    ;; on the slab target the accumulator's elements ARE its sealed 'vec ' FORM
    (if (-acc-handle? (-acc-ctx) x) (-acc-seal (-acc-ctx) x -ACC-VEC-TK) x)
  (if (-va-num? x)
    (let [e (vs.core/aget (.-accumulators vec-accumulator-state) x)]
      (if (nil? e)
        (do (-va-dbg-stale "resolve-accumulator" x) x)
        (if (not (nil? (.-arr e))) (.-arr e) (-va-demote e))))
    x)))

;; ── test surface (gate override, reset, counters) ─────────────────────

(defn -set-vec-accumulator-for-tests [on]
  (set! (.-forced vec-accumulator-state) (if on true false))
  nil)

(defn -reset-vec-accumulator-for-tests []
  (let [S vec-accumulator-state]
    (if (.-ctx S)
      (let [es (js/Object.values (.-accumulators S))
            n (.-length es)]
        (loop [i 0]
          (if (< i n)
            (let [e (vs.core/aget es i)]
              (if (if (nil? (.-arr e))
                    (not (js/Object.is (.-root e) 0))
                    false)
                (try (vec-accumulator-release (.-ctx S) (.-root e))
                     (catch :default err nil))
                nil)
              (recur (+ i 1)))
            nil)))
      nil)
    (set! (.-forced S) nil)
    (set! (.-accumulators S) (js/JSON.parse "{}"))
    (set! (.-nextHandle S) -VEC_ACCUMULATOR_HANDLE_BASE)
    (set! (.-minted S) 0)
    (set! (.-demoted S) 0)
    (set! (.-vecPushes S) 0)
    (set! (.-released S) 0)
    nil))

(defn -accumulator-stats-for-tests []
  (let [S vec-accumulator-state
        o (js/Object.)]
    (set! (.-minted o) (.-minted S))
    (set! (.-demoted o) (.-demoted S))
    (set! (.-vecPushes o) (.-vecPushes S))
    (set! (.-released o) (.-released S))
    (set! (.-live o) (.-length (js/Object.keys (.-accumulators S))))
    o))

;; ── sorted-SET root ──
;; A sorted-SET root that says so IN-SLAB: the kernel's rb_create_set (ksort.vs `scs`,
;; t-rb-set-root 0x17 @+256, re-sealed) when the wired kernel carries it; on a kernel
;; without that export, the map-shaped `sc` root (the JS registry still
;; answers set-ness there; the native typeByte arm reads the tag, so it
;; answers 23 only on a kernel that has `scs`).
;; Every derived root keeps the tag (rb.vs alloc_rb_root_like).
(defn- -knc-sorted-set-create [ctx]
  (-assert-knc-mintable ctx)
  (let [ks (ks-of ctx)]
    (if (-js-fn? (.-scs ks)) (.scs ks) (.sc ks))))
;; ── end sorted-SET root ──
