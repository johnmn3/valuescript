;; wasm_builder.vs — Plan #27 Lane 0 substrate: the WASM "rope".
;;
;; STRATUM (CLAUDE.md rule 13): src/vs/jit/wasm_builder.vs — host-side
;; lang-impl, the module builder for the JIT's WASM emission target.
;; Sibling to src/vs/jit.vs (the JS-text emitter). Name this layer in
;; every commit subject.
;;
;; WHAT THIS IS — the analog of jit.js's `Rope`, but for wasm bytes.
;; jit.vs writes JS text onto an opaque `rope` host object via the
;; __vs-ropeWrite bridge; the WASM target writes binary wasm bytes into
;; a CHUNKED byte buffer carried by the `mb` (module builder) host
;; handle — the Rope model literally: append-only 8 KiB Uint8Array
;; parts (`mb._wbChunks`) + a live length (`mb._wbLen`); parts are
;; never copied, never zeroed, never reused, and dropped to GC after
;; the emit. ALL byte ops AND all encoding LOGIC (LEB128, section
;; framing, opcode bytes) are pure .vs, right here — the former
;; __vs_wb_* host bridges are deleted. The host's only surviving read
;; is WasmBuf.u8() (marshal-out for WebAssembly.Module).
;;
;; WP-4 FIX-ARC (2026-07-23, collation-35 reopen): the parts are
;; JS-HEAP Uint8Arrays, NOT slab blocks. Slab-backed parts (eve
;; slabTypedArray, both routed and unrouted, both 8 KiB and 4 KiB
;; geometry, and the first-cut contiguous buffer) were measured to
;; OVERLAP live blocks on the W1-merged tree's 631-member cluster emit
;; — three distinct corruption signatures, all vanishing without WP-4
;; (an IR node's internId slot scribbled to an emitted byte value → the
;; id-42 getvar gap; a chunk-geometry change moved the scribble into an
;; import field name → invalid UTF-8 at module compile). Emit-scoped
;; scratch belongs on the GC heap — the SAME doctrine the emit-window
;; ephemeral-coll predicate (jit_host.js) already encodes. The
;; slab-resident end-state remains real but belongs to the KERNEL
;; allocator (the jeu w/* lineage) when the in-wasm emitter consumes wb
;; state — recorded, out of WP-4's scope (the census: no wasm-leg wb
;; consumer exists today).
;;
;; PORT SOURCE (design §8 reuse #1): kernel/wasm/jit_emit_user.vs
;; jeu_emit_* (plan-28). That file is a *kernel* .vs (w/* ops writing to
;; slab memory). This is a *host-side* .vs (normal .vs over a host
;; buffer). The ALGORITHMS are ported byte-for-byte; the substrate is
;; not. The debugged gotchas are carried (see notes inline):
;;   - SLEB termination + the 0x40 boolean trap (compare to 0 explicitly,
;;     never rely on (bit-and b 0x40) as a boolean) — jeu_emit_sleb.
;;   - single-byte section-size LEB cap (<=127) with in-place backpatch
;;     — jeu_emit_code_section_for_expr. W-lanes lift via 5-byte reserve.
;;   - shr is arithmetic (sign-preserving) for SLEB; ULEB uses the
;;     unsigned shift.
;;   - JIT'd wasm uses its own slab env slot, never slot 0 — N/A here
;;     (host buffer), noted for the slab-resident end-state.
;;
;; PER-TYPE FROM DAY ONE (operator Q3 ruling → lane W27-7): the const /
;; binop / result / functype surfaces are parameterized by value type,
;; with i32 AND f64 shipped now, so W27-7's unboxed numeric ABI widens
;; without a builder redesign.
;;
;; BYTE OPS (this-ns .vs defns since P25 WP-4 — no bridges; sibling
;; namespaces with unqualified call forms carry thin same-name
;; delegates per the WP-0 same-name-defn pattern):
;;   (wasm-buffer-put-byte mb b)      append one byte (b & 0xff); returns nil
;;   (wasm-buffer-length  mb)        current buffer length (for backpatch posns)
;;   (wasm-buffer-patch-byte mb i b)   overwrite byte at index i (size backpatch)
;;   (wasm-buffer-put-f64  mb x)      append the 8 little-endian IEEE-754 bytes
;;                            of double x — the encode is ARITHMETIC in .vs
;;                            (wave 9 lane E9; the DataView scratch is gone)
;;   (wasm-buffer-u8   mb)        materialize the buffer as a JS-heap
;;                            Uint8Array copy (detached from the slab)
;; NOTE (wasm leg, unchanged): in a wb frame the Lane-WB arm of
;; w5-emit-call still lowers `wb-put-byte/len/patch/f64` CALL SITES to
;; `call <funcidx>` against imported writers by CALLEE NAME — the arm
;; (jit_wasm.vs:6223) precedes member resolution, so these defns never
;; enter a wb-framed module's bytes (fixed point safe by arm order).

(ns vs.jit.wasm-builder)

;; ══ the byte store (P25 WP-4: .vs-owned, CHUNKED, JS-heap parts) ═════
;;
;; Representation on the mb handle (created lazily by the ops below —
;; a fresh WasmBuf carries neither field):
;;   mb._wbChunks  JS array of 8 KiB JS-heap Uint8Arrays, minted by
;;                 (js/HeapUint8Array. 8192) → `new Uint8Array(8192)`
;;                 (the Heap escape bypasses the j-slab-fn table — no
;;                 slab allocation, no vs.core dispatch, GC-owned)
;;   mb._wbLen     live byte count; byte i lives in chunk (i >> 13) at
;;                 offset (i & 8191)
;; Append-only parts never copy on grow; the tail of the last chunk
;; beyond _wbLen is uninitialized and never read before written. See
;; the FIX-ARC header note for why the parts are heap, not slab.

;; ── WAVE 9 LANE E9 — the f64 encode goes native ─────────────────────
;; WHAT IT WAS: an 8-byte DataView over an ArrayBuffer (`js/DataView.` +
;; `js/ArrayBuffer.`, this file's 2 of its 6 host sites) written with
;; setFloat64 LE and read back byte by byte. Rule 16 arm (a): a DataView
;; float encode is computation wearing a host API. NATIVE: IEEE-754
;; binary64 split by arithmetic into its two int32 words — sign, biased
;; exponent, 52-bit mantissa — every step exact: power-of-two scaling
;; never rounds while the result is representable, the mantissa integer
;; is < 2^53, and the normalize loop only doubles / halves. `wasm-buffer-pow2`
;; builds 2^k from 1.0 (exact down to 2^-1074; 2^1024 is +Infinity, which
;; is how the Infinity / NaN arms are spelled without a literal). The
;; inverse decode is jit_wasm.vs's `lit-float` (same ladder).
(defn wasm-buffer-pow2 [k]
  (if (>= k 0)
    (loop [i 0 acc 1.0] (if (< i k) (recur (inc i) (* acc 2.0)) acc))
    (loop [i 0 acc 1.0] (if (< i (- 0 k)) (recur (inc i) (* acc 0.5)) acc))))

;; x → [lo hi], the two int32 words of its binary64 encoding (lo = bits
;; 0-31, hi = bits 32-63), the values `new Int32Array(buf)` would read
;; after `setFloat64(0, x, true)`. NaN encodes canonical (0x7ff8000000000000,
;; what a JS engine writes for its NaN); ±0 keeps its sign via 1/x.
;; NO `=` AGAINST A FLOAT LITERAL HERE, and this is measured, not style: the
;; js-emit tags an integral float literal (`0.0` → `$.tagFloat(0)`) and
;; compiles `=` to `_valEq`, which keeps Clojure's int/float distinction —
;; `(= 0 0.0)` is false — so the first cut's `(= x 0.0)` arm let a zero fall
;; into the normalize loop, which never exits for 0 (2026-09-10 4:53 PM ET:
;; the emit probe and the direct encode probe both spun at 100 % on x = 0).
;; The specials are decided by ORDERING comparisons only, which coerce.
(defn wasm-buffer-f64-bits [x]
  (cond
    (not (or (< x 0) (>= x 0))) [0 0x7ff80000]                        ;; NaN — every comparison is false
    (>= x (wasm-buffer-pow2 1024)) [0 0x7ff00000]                              ;; +Infinity — the only x ≥ 2^1024
    (<= x (- 0 (wasm-buffer-pow2 1024))) [0 -1048576]                          ;; -Infinity (0xfff00000)
    (and (>= x 0) (<= x 0)) (if (< (/ 1.0 x) 0) [0 -2147483648] [0 0]) ;; ±0 by the sign of 1/x
    :else
    (let [neg (< x 0)
          a (if neg (- 0 x) x)
          e (loop [e 0 v (* a 1.0)]                                   ;; floor(log2 a), exact — the init as a RAW f64:
                                                                       ;; a host init crossed the pair's int-only coercion
                                                                       ;; (2026-09-25: -2^31 trapped there; 0.5 would spin)
              (if (>= v 2.0) (recur (inc e) (* v 0.5))
                (if (< v 1.0) (recur (dec e) (* v 2.0)) e)))
          normal (>= e -1022)
          biased (if normal (+ e 1023) 0)
          m (if normal
              (* (- (* a (wasm-buffer-pow2 (- 0 e))) 1.0) (wasm-buffer-pow2 52))      ;; (a·2^-e − 1)·2^52, an integer < 2^52
              (* (* a (wasm-buffer-pow2 1022)) (wasm-buffer-pow2 52)))                   ;; subnormal: a·2^1074 in TWO exact steps —
                                                                       ;; 2^1074 itself is not a double (2^1024 is
                                                                       ;; Infinity; measured: every subnormal encoded
                                                                       ;; as mantissa 0 in the first cut); a·2^1022 is
                                                                       ;; an exact normal < 1, then ·2^52 an integer
          m-hi (bit-or (* m (wasm-buffer-pow2 -32)) 0)                          ;; the high 20 mantissa bits (ToInt32 truncates);
                                                                       ;; m · 2^-32, exact — the shipped `/` arm read m (an
                                                                       ;; F64 box ≈ 2^52) through the int unbox: `integer
                                                                       ;; overflow` on 2147483647.0 (2026-09-25, gen-1)
          m-lo (- m (* m-hi (wasm-buffer-pow2 32)))                             ;; the low 32, in [0, 2^32)
          hi (bit-or (bit-or (if neg -2147483648 0) (bit-shift-left biased 20)) m-hi)
          lo (bit-or (if (>= m-lo (wasm-buffer-pow2 31)) (- m-lo (wasm-buffer-pow2 32)) m-lo) 0)]
      [lo hi])))

;; ══ wave 9 Act 2, lane E9 r4 (2026-09-15) — THE SLAB BYTE STORE, the HOSTLESS ═══
;; ══ leg's mb ══════════════════════════════════════════════════════════════════
;;
;; One representation, two legs. The JS leg keeps the host WasmBuf above
;; (jit_host.vs `wasmBufCreate`; `wasmBufU8` its one surviving read), so the
;; cross-leg layout contract `_wbChunks` / `_wbLen` never moves and no
;; `*_host.vs` line changes. HOSTLESS the mb is a slab RECORD:
;;
;;   'WBUF' 0x57425546 @0 · 49 @16 · one word per slot @24+4i —
;;     slot 0  `_wbChunks`  the chunk TABLE ('WBCT': cap @16, chunk ptrs from
;;                          slot 0; 0 = not yet minted) or nil (0)
;;     slot 1  `_wbLen`     the live byte length, a RAW int
;;     slots 2..48          the 47 fields jit_wasm.vs reads off the mb, in
;;                          `wbuf-slot-names`' order (sorted by name); each holds
;;                          nil (0) or the slab offset its writer stored — a boxed
;;                          int, a true flag, or a 'WBMP' / 'WBST' block below
;;   a chunk is 'WBCH' 0x57424348: 2048 words @16 = the host's 8 KiB part — byte i
;;   lives at chunk (i >> 13), byte offset (i & 8191), the same arithmetic as the
;;   JS-heap `_wbChunks[i >> 13][i & 8191]`, in slab memory.
;;
;; The blocks are minted with `__vs-frameCreate` [tk n] and read / written with
;; the `__vs-frameSlotInt` / `__vs-frameSlotOff` / `__vs-frameSetSlotInt` /
;; `__vs-frameSetSlotOff` family — analyzer_scope.vs's native scope idiom
;; (`-sframe-new`), which the wasm emitter lowers to inline i32.load / i32.store
;; (jit_wasm.vs, the wave-6 lane Z frame arms) and the JS leg serves from
;; scope_host.vs over the same slab. A byte is a read-modify-write of its word
;; (little-endian: byte k of a word is bits 8k..8k+7); rule 12 holds — a chunk
;; is never zeroed, and every byte is written by `-wasm-buffer-slab-byte` before
;; `-wasm-buffer-slab-patch` / `-wasm-buffer-slab-u8` read it (both refuse an index >= len).
;;
;; The int-keyed collection reps (core's `{}` / `assoc` / `get` / `#{}` /
;; `conj` / `contains?` are not hostless on the landed pair — see the f1 block):
;;   'WBMP' 0x57424d50: cap @16 · n pairs at slot 0 · pair j = slots 1+2j (k), 2+2j (v)
;;   'WBST' 0x57425354: cap @16 · n at slot 0 · elements from slot 1
;;
;; WHICH LEG: `(.-_wbSlab mb)` — an h.g read the hostless leg's arm answers TRUE
;; for a 'WBUF' record and 0 for anything else; on the JS leg a host WasmBuf has
;; no such property (nil), so the host path below is taken and the JS leg's
;; emitted bytes are unchanged. The `-wb-slab-*` bodies themselves run on BOTH
;; legs (the frame family is a real slab on the JS leg too), which is how
;; test/vs/wbuf_record_test.vs pins them by execution before any bake.
;;
;; THE SAME LAYOUT IS THE f1 ARMS' (program-runtime.wat, the E9 r4 block: $wbnew,
;; $wbbyte, $wblen, $wbpatch, $wbf64, $wbu8, the 'WBMP'/'WBST' helpers and the
;; 49 $hgwb* field arms) — those serve the landed pair's absent members and
;; redirected bodies until Act 2's bake emits these twins; the shape table below
;; and the WAT's are one list.
(def -WBUF-TK 0x57425546)   ;; 'WBUF' — the record
(def -WBCT-TK 0x57424354)   ;; 'WBCT' — the chunk table
(def -WBCH-TK 0x57424348)   ;; 'WBCH' — an 8 KiB chunk (2048 words)
(def -WBMP-TK 0x57424d50)   ;; 'WBMP' — an int-keyed dict
(def -WBST-TK 0x57425354)   ;; 'WBST' — an int set
(def -WBU8-TK 0x57425538)   ;; 'WBU8' — the contiguous copy-out
(def wbuf-slot-count 54)   ;; UNIT 37 (2026-09-20): slot 49 `_selfNameOff` appended; U39: slots 50..53 the per-member memo (f1 $wbnew grows with them)
;; slots 2..48, sorted by field name — ONE list with program-runtime.wat's $hgwb* table
(def wbuf-slot-names
  ["_anodeCtorFi" "_applyArrFi" "_applyBase" "_arityType" "_boolBox" "_boxBoolFi" "_boxNilFi" "_collBase" "_constEnv" "_coreNameFi" "_defStoreFuncIdx" "_eqFuncidx" "_fnCtorFi" "_fnTableEnv" "_funcMultiMax" "_funcrefParamSlots" "_hostAbi" "_hostCallAbi" "_kernelFrame" "_mcnFi" "_mkcloFi" "_multiArity" "_multiMaxArity" "_numboxScratch" "_objmodelArmFi" "_pcFi" "_r1Fi" "_readerBase" "_readerCtorFi" "_recurCounterFrame" "_refslotNilNorm" "_scanActive" "_scanBase" "_selfFuncidx" "_selfSlot" "_slabFormFi" "_slotFnEnv" "_slotRemap" "_strFi" "_strFrame" "_symsliceFi" "_uniCall" "_uninternFi" "_wbBridgeBase" "_wbFrame" "_wcallFi" "_whpFrame" "_selfNameOff" "_w39ParamEnvFn" "_w39ParamEnv" "_w39PairsFn" "_w39Pairs"])   ;; UNIT 37: slot 49 appended past the sorted 2..48 range; U39: slots 50..53
;; the record slot of a field name (2 + its index), or -1
(defn wasm-buffer-slot [name]
  (loop [i 0]
    (if (< i 52)                                   ;; UNIT 37 + U39: 52 names (2..53)
      (if (= (nth wbuf-slot-names i) name) (+ i 2) (recur (inc i)))
      -1)))
;; an EMPTY offset slot reads 0 on the JS leg (scope_host.vs frameSlotOff hands the
;; word back) and nil on the wasm leg (the seam ABI's 0 => nil) — analyzer_scope.vs:850's
;; `(if (= 0 v) nil v)` is the both-leg test, so every absence check here is this one
(defn -wasm-buffer-absent? [x] (or (nil? x) (= 0 x)))
(defn -wasm-buffer-zero-slots [blk n]
  (loop [i 0]
    (when (< i n)
      (__vs-frameSetSlotInt blk (bit-or (+ i 0.0) 0) 0)   ;; the index form (see -wasm-buffer-slab-chunk)
      (recur (inc i))))
  blk)
;; wasm-buf-new — the hostless leg's mb: a fresh record, every slot nil, exactly
;; the mb `wasmBufCreate` mints with no host stamps (the boot driver's compile
;; arm mints one per top-level IR node; f1's $wbnew is this ctor's WAT twin)
(defn wasm-buf-new []
  (-wasm-buffer-zero-slots (__vs-frameCreate -WBUF-TK wbuf-slot-count) wbuf-slot-count))
;; byte k (0..3) of word w
(defn -wasm-buffer-word-byte [w k] (bit-and (bit-shift-right w (* 8 k)) 0xff))
;; word w with byte k replaced by b: clear the byte arithmetically (no bit-not),
;; then add the shifted byte — exact in int32 on both legs (a byte-3 write lands
;; in [-2^31, 2^31) as the i32 store wraps it)
(defn -wasm-buffer-word-put-byte [w k b]
  (let [sh (* 8 k)]
    (+ (- w (bit-and w (bit-shift-left 0xff sh))) (bit-shift-left (bit-and b 0xff) sh))))
;; the chunk holding byte index i, minted on demand; the table doubled when i's
;; chunk index is past its cap (the only writer of slot 0)
(defn -wasm-buffer-slab-chunk [mb i]
  (let [ci  (bit-shift-right i 13)
        t0  (__vs-frameSlotOff mb 0)
        t1  (if (-wasm-buffer-absent? t0)
              (let [t (-wasm-buffer-zero-slots (__vs-frameCreate -WBCT-TK 8) 8)]
                (__vs-frameSetSlotOff mb 0 t)
                t)
              t0)
        cap (__vs-frameCount t1)
        t   (if (>= ci cap)
              (let [ncap (loop [c cap] (if (> c ci) c (recur (* c 2))))
                    nt   (-wasm-buffer-zero-slots (__vs-frameCreate -WBCT-TK ncap) ncap)]
                ;; 2026-09-25 (THE LINK, gen-1): every frame index below takes the NUMERIC form `(bit-or (+ x 0.0) 0)`.
                ;; The shipped (baked) emitter keeps this grow path's loop counter as a BOXED f64 and its frame-op index
                ;; coercion knows one box kind (INT32), so the box ADDRESS became the slot index: a wild copy once the
                ;; buffer passed 8 chunks (MEASURED: gen-2's reader.vs, 53 modules in, `out of bounds` here; the scan of
                ;; the linked gen-1 named exactly these two sites). The form takes the two-arm compare prelude and
                ;; truncates (jit_wasm.vs -acc-nth's precedent); a raw index is unchanged by it.
                (loop [k 0]
                  (when (< k cap)
                    (__vs-frameSetSlotOff nt (bit-or (+ k 0.0) 0) (__vs-frameSlotOff t1 (bit-or (+ k 0.0) 0)))
                    (recur (inc k))))
                (__vs-frameSetSlotOff mb 0 nt)
                nt)
              t1)
        c0  (__vs-frameSlotOff t (bit-or (+ ci 0.0) 0))]
    (if (-wasm-buffer-absent? c0)
      (let [c (__vs-frameCreate -WBCH-TK 2048)]     ;; NOT zeroed (rule 12): written before read
        (__vs-frameSetSlotOff t (bit-or (+ ci 0.0) 0) c)
        c)
      c0)))
;; the chunk holding an ALREADY-WRITTEN byte (i < len): never mints
(defn -wasm-buffer-slab-chunk-at [mb i]
  (let [t (__vs-frameSlotOff mb 0)]
    (__vs-frameSlotOff t (bit-shift-right i 13))))
(defn -wasm-buffer-slab-byte [mb b]
  (let [len (__vs-frameSlotInt mb 1)
        c   (-wasm-buffer-slab-chunk mb len)
        j   (bit-and len 8191)
        w   (bit-shift-right j 2)]
    (__vs-frameSetSlotInt c w (-wasm-buffer-word-put-byte (__vs-frameSlotInt c w) (bit-and j 3) b))
    (__vs-frameSetSlotInt mb 1 (+ len 1))
    nil))
(defn -wasm-buffer-slab-len [mb] (__vs-frameSlotInt mb 1))
(defn -wasm-buffer-slab-byte-at [mb i]
  (let [c (-wasm-buffer-slab-chunk-at mb i)
        j (bit-and i 8191)]
    (-wasm-buffer-word-byte (__vs-frameSlotInt c (bit-shift-right j 2)) (bit-and j 3))))
(defn -wasm-buffer-slab-patch [mb i b]
  (let [c (-wasm-buffer-slab-chunk-at mb i)
        j (bit-and i 8191)
        w (bit-shift-right j 2)]
    (__vs-frameSetSlotInt c w (-wasm-buffer-word-put-byte (__vs-frameSlotInt c w) (bit-and j 3) b))
    nil))
;; the contiguous copy-out: 'WBU8' · 1+ceil(len/4) slots @16 · slot 0 = len · the
;; bytes from slot 1 (whole words copied; the tail past len is stale, never read)
(defn -wasm-buffer-slab-u8 [mb]
  (let [len    (__vs-frameSlotInt mb 1)
        nwords (bit-shift-right (+ len 3) 2)
        out    (__vs-frameCreate -WBU8-TK (+ 1 nwords))]
    (__vs-frameSetSlotInt out 0 len)
    (loop [w 0]
      (when (< w nwords)
        (let [i (* w 4)
              c (-wasm-buffer-slab-chunk-at mb i)]
          (__vs-frameSetSlotInt out (+ 1 w) (__vs-frameSlotInt c (bit-shift-right (bit-and i 8191) 2)))
          (recur (inc w)))))
    out))
;; ── the int-keyed dict / set over the record's collection slots ──────────────
(defn -wasm-buffer-map-new [pairs]
  (let [cap (+ 1 (* 2 pairs))
        m   (__vs-frameCreate -WBMP-TK cap)]
    (__vs-frameSetSlotInt m 0 0)
    m))
;; pair index of key k in m (nil ⇒ none), or -1
(defn wasm-buffer-map-find [m k]
  (if (-wasm-buffer-absent? m)
    -1
    (let [n (__vs-frameSlotInt m 0)]
      (loop [j 0]
        (if (< j n)
          (if (= (__vs-frameSlotInt m (+ 1 (* 2 j))) k) j (recur (inc j)))
          -1)))))
(defn wasm-buffer-map-val [m j] (__vs-frameSlotInt m (+ 2 (* 2 j))))
;; (get m k dflt) over the rep
(defn wasm-buffer-map-get-or [m k dflt]
  (let [j (wasm-buffer-map-find m k)]
    (if (< j 0) dflt (wasm-buffer-map-val m j))))
;; (assoc (if (nil? m) {} m) k v) into record slot si: overwrite in place, else
;; append (the block doubled when full); the record slot is rewritten
(defn wasm-buffer-map-put [mb si k v]                              ;; index form on si / t: see -wasm-buffer-slab-chunk (2026-09-25)
  (let [m0 (__vs-frameSlotOff mb (bit-or (+ si 0.0) 0))
        m  (if (-wasm-buffer-absent? m0) (let [m (-wasm-buffer-map-new 4)] (__vs-frameSetSlotOff mb (bit-or (+ si 0.0) 0) m) m) m0)
        j  (wasm-buffer-map-find m k)]
    (if (>= j 0)
      (__vs-frameSetSlotInt m (+ 2 (* 2 j)) v)
      (let [n   (__vs-frameSlotInt m 0)
            cap (__vs-frameCount m)
            m2  (if (> (+ 3 (* 2 n)) cap)
                  (let [nm (-wasm-buffer-map-new (+ 1 (* 2 n)))]
                    (loop [t 0]
                      (when (<= t (* 2 n))
                        (__vs-frameSetSlotInt nm (bit-or (+ t 0.0) 0) (__vs-frameSlotInt m (bit-or (+ t 0.0) 0)))
                        (recur (inc t))))
                    (__vs-frameSetSlotOff mb (bit-or (+ si 0.0) 0) nm)
                    nm)
                  m)]
        (__vs-frameSetSlotInt m2 (+ 1 (* 2 n)) k)
        (__vs-frameSetSlotInt m2 (+ 2 (* 2 n)) v)
        (__vs-frameSetSlotInt m2 0 (+ n 1))))
    nil))
(defn -wasm-buffer-set-new [elems]
  (let [s (__vs-frameCreate -WBST-TK (+ 1 elems))]
    (__vs-frameSetSlotInt s 0 0)
    s))
(defn wasm-buffer-set-has [s k]
  (if (-wasm-buffer-absent? s)
    false
    (let [n (__vs-frameSlotInt s 0)]
      (loop [j 0]
        (if (< j n)
          (if (= (__vs-frameSlotInt s (+ 1 j)) k) true (recur (inc j)))
          false)))))
;; (conj (if (nil? s) #{} s) k) into record slot si
(defn wasm-buffer-set-add [mb si k]                                ;; index form on si / t: see -wasm-buffer-slab-chunk (2026-09-25)
  (let [s0 (__vs-frameSlotOff mb (bit-or (+ si 0.0) 0))
        s  (if (-wasm-buffer-absent? s0) (let [s (-wasm-buffer-set-new 4)] (__vs-frameSetSlotOff mb (bit-or (+ si 0.0) 0) s) s) s0)]
    (when (not (wasm-buffer-set-has s k))
      (let [n   (__vs-frameSlotInt s 0)
            cap (__vs-frameCount s)
            s2  (if (> (+ n 2) cap)
                  (let [ns (-wasm-buffer-set-new (* 2 (+ n 1)))]
                    (loop [t 0]
                      (when (<= t n)
                        (__vs-frameSetSlotInt ns (bit-or (+ t 0.0) 0) (__vs-frameSlotInt s (bit-or (+ t 0.0) 0)))
                        (recur (inc t))))
                    (__vs-frameSetSlotOff mb (bit-or (+ si 0.0) 0) ns)
                    ns)
                  s)]
        (__vs-frameSetSlotInt s2 (+ 1 n) k)
        (__vs-frameSetSlotInt s2 0 (+ n 1))))
    nil))

;; the five byte ops — value-behavior matches the retired __vs_wb_*
;; bridges byte-for-byte on every leg (bridge returned null → defns
;; return nil; masking, LE order, copy-out semantics identical).
;; E9 r4: each branches on the mb's REP — `(.-_wbSlab mb)` true → the slab
;; record (native .vs over the frame family), else the host WasmBuf path, kept
;; verbatim in a `-wb-host-*` defn of its own: its `set!`s of a host field are
;; what the wasm emitter gaps, so isolating them is what lets `wasm-buffer-put-byte`
;; frame as a MEMBER at the next bake (on the landed pair it is ABSENT for
;; exactly that reason — the stage-4 trip this unit moves). The host bodies'
;; `js/HeapUint8Array.` / `js/HeapArray.` sites are rule-16 arm-(b) interop
;; call sites and die with the JS leg.
(defn -wasm-buffer-host-byte [mb b]
  (when (nil? (.-_wbChunks mb))
    (set! (.-_wbChunks mb) (js/HeapArray.))
    (set! (.-_wbLen mb) 0))
  (let [len    (.-_wbLen mb)
        chunks (.-_wbChunks mb)
        ci     (bit-shift-right len 13)]
    (when (>= ci (alength chunks))
      (.push chunks (js/HeapUint8Array. 8192)))
    (aset (aget chunks ci) (bit-and len 8191) (bit-and b 0xff))
    (set! (.-_wbLen mb) (+ len 1)))
  nil)
(defn wasm-buffer-put-byte [mb b]
  (if (.-_wbSlab mb) (-wasm-buffer-slab-byte mb b) (-wasm-buffer-host-byte mb b))
  nil)

(defn -wasm-buffer-host-len [mb]
  (if (nil? (.-_wbLen mb)) 0 (.-_wbLen mb)))
(defn wasm-buffer-length [mb]
  (if (.-_wbSlab mb) (-wasm-buffer-slab-len mb) (-wasm-buffer-host-len mb)))

(defn -wasm-buffer-host-patch [mb i b]
  (aset (aget (.-_wbChunks mb) (bit-shift-right i 13))
        (bit-and i 8191)
        (bit-and b 0xff))
  nil)
(defn wasm-buffer-patch-byte [mb i b]
  (if (.-_wbSlab mb) (-wasm-buffer-slab-patch mb i b) (-wasm-buffer-host-patch mb i b))
  nil)

;; the eight LE bytes of x's binary64 — one body for both reps (it only appends)
(defn wasm-buffer-put-f64 [mb x]
  (let [b (wasm-buffer-f64-bits x)
        lo (nth b 0)
        hi (nth b 1)]
    (wasm-buffer-put-byte mb (bit-and lo 0xff))
    (wasm-buffer-put-byte mb (bit-and (bit-shift-right lo 8) 0xff))
    (wasm-buffer-put-byte mb (bit-and (bit-shift-right lo 16) 0xff))
    (wasm-buffer-put-byte mb (bit-and (bit-shift-right lo 24) 0xff))
    (wasm-buffer-put-byte mb (bit-and hi 0xff))
    (wasm-buffer-put-byte mb (bit-and (bit-shift-right hi 8) 0xff))
    (wasm-buffer-put-byte mb (bit-and (bit-shift-right hi 16) 0xff))
    (wasm-buffer-put-byte mb (bit-and (bit-shift-right hi 24) 0xff)))
  nil)

(defn -wb-host-u8 [mb]
  (let [chunks (.-_wbChunks mb)]
    (if (nil? chunks)
      (js/HeapUint8Array. 0)
      (let [len (.-_wbLen mb)
            out (js/HeapUint8Array. len)]
        (loop [ci 0 off 0]
          (if (< off len)
            (let [n (if (< (- len off) 8192) (- len off) 8192)]
              (.set out (.subarray (aget chunks ci) 0 n) off)
              (recur (inc ci) (+ off n)))
            out))))))
;; slab rep: ONE contiguous slab byte block (its consumer on this leg is a receipt /
;; a WASI write, never a JS view); host rep: the JS-heap Uint8Array copy, as before
(defn wasm-buffer-u8 [mb]
  (if (.-_wbSlab mb) (-wasm-buffer-slab-u8 mb) (-wb-host-u8 mb)))

;; ── value-type byte constants (wasm binary 5.3.1) ────────────────────
;; i32 0x7f · i64 0x7e · f32 0x7d · f64 0x7c. Exposed as defns so the
;; harness and sibling lanes name a type, not a magic byte.
(defn ty-i32 [] 0x7f)
(defn ty-i64 [] 0x7e)
(defn ty-f32 [] 0x7d)
(defn ty-f64 [] 0x7c)

;; ══ low-level byte writers ═══════════════════════════════════════════

;; wasm-buffer-byte — one byte. Thin .vs over the bridge so callers stay in .vs.
(defn wasm-buffer-byte [mb b]
  (wasm-buffer-put-byte mb b)
  :ok)

;; wasm-buffer-bytes — a vector of bytes, in order. Port of jeu_emit_bytes (but
;; over a host buffer, not memory-copy).
(defn wasm-buffer-bytes [mb bs]
  ;; Z-f13: the export-name byte carrier may be a Node Buffer / Uint8Array (the
  ;; P16 whole-program multi path feeds `Buffer.from(name,"utf8")` at
  ;; jit_host.vs:12651) — `.vs count`/`nth` THROW on a Uint8Array (not a JS
  ;; Array/string/seq — `count: can't apply to `, the Z-f13 S3 wall). The
  ;; byte-count/byte-read the wasm writer needs is the same for every carrier
  ;; (Array / Buffer / Uint8Array / String): `.length` + numeric index. Same
  ;; emitted bytes for every existing caller (all pass plain JS array literals).
  (let [n (.-length bs)]
    (loop [i 0]
      (when (< i n)
        (wasm-buffer-put-byte mb (aget bs i))
        (recur (inc i)))))
  :ok)

;; wasm-buffer-uleb — unsigned LEB128 of a non-negative i32 (1..5 bytes).
;; Port of jeu_emit_uleb (jit_emit_user.vs:152). Unsigned shift.
(defn wasm-buffer-uleb [mb n]
  (loop [n n]
    (let [b    (bit-and n 0x7f)
          more (unsigned-bit-shift-right n 7)]
      (if (= more 0)
        (wasm-buffer-put-byte mb b)
        (do (wasm-buffer-put-byte mb (bit-or b 0x80))
            (recur more)))))
  :ok)

;; wasm-buffer-patch5 — backpatch a non-minimal FIXED-WIDTH 5-byte uleb of `v` at byte
;; positions i..i+4 (v < 2^28; section/body sizes never approach that). The
;; non-minimal (0x80-padded) encoding is valid wasm — WebAssembly.validate
;; accepts it — and lets a size be RESERVED as 5 placeholder bytes up front
;; then backpatched WITHOUT shifting the buffer (the single-byte backpatch's
;; 127-cap limitation, lifted for the wide-framed uni code section only; the
;; §3 scalar lanes keep the byte-stable 1-byte path untouched).
(defn wasm-buffer-patch5 [mb i v]
  (wasm-buffer-patch-byte mb i       (bit-or (bit-and v 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ i 1) (bit-or (bit-and (unsigned-bit-shift-right v 7) 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ i 2) (bit-or (bit-and (unsigned-bit-shift-right v 14) 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ i 3) (bit-or (bit-and (unsigned-bit-shift-right v 21) 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ i 4) (bit-and (unsigned-bit-shift-right v 28) 0x0f))
  :ok)

;; ── fixed-width 5-byte (non-minimal) ULEB128 — for BACKPATCHED section/body
;; sizes that may exceed 127. A single-byte size (the wb-uleb/code-end path)
;; caps a section at 127 B, which truncates a large fn body. Reserve a 5-byte
;; placeholder up front (constant width ⇒ the content offset is deterministic),
;; then patch it with the padded encoding (continuation bit set on bytes 0-3).
;; V8/Node accept a non-minimal LEB128 for a u32 size, the standard backpatch
;; trick. Only the wext frame uses these (its bodies can be large); every other
;; frame keeps the single-byte path, so their bytes are byte-identical.
(defn wasm-buffer-uleb5-ph [mb]
  (wasm-buffer-put-byte mb 0x00) (wasm-buffer-put-byte mb 0x00) (wasm-buffer-put-byte mb 0x00)
  (wasm-buffer-put-byte mb 0x00) (wasm-buffer-put-byte mb 0x00) :ok)
(defn patch-uleb5 [mb pos n]
  (wasm-buffer-patch-byte mb pos        (bit-or (bit-and n 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ pos 1)  (bit-or (bit-and (unsigned-bit-shift-right n 7) 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ pos 2)  (bit-or (bit-and (unsigned-bit-shift-right n 14) 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ pos 3)  (bit-or (bit-and (unsigned-bit-shift-right n 21) 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ pos 4)  (bit-and (unsigned-bit-shift-right n 28) 0x7f))
  :ok)

;; wasm-buffer-sleb — signed LEB128 of an i32 (1..5 bytes).
;; Port of jeu_emit_sleb (jit_emit_user.vs:175). Arithmetic shift so the
;; sign propagates. Termination: positive n=0 with the payload sign bit
;; (0x40) CLEAR, or negative n=-1 with it SET. The 0x40 trap: never test
;; (bit-and b 0x40) as a truth value — compare to 0 explicitly.
(defn wasm-buffer-sleb [mb n]
  (loop [n n]
    (let [b    (bit-and n 0x7f)
          more (bit-shift-right n 7)
          sign-set (not= (bit-and b 0x40) 0)
          done (or (and (= more 0)  (not sign-set))
                   (and (= more -1) sign-set))]
      (if done
        (wasm-buffer-put-byte mb b)
        (do (wasm-buffer-put-byte mb (bit-or b 0x80))
            (recur more)))))
  :ok)

;; ══ scalar constants ═════════════════════════════════════════════════

;; i32.const N (opcode 0x41 + SLEB payload) — jeu IRLiteral{INT} arm.
(defn i32-const [mb n]
  (wasm-buffer-put-byte mb 0x41)
  (wasm-buffer-sleb mb n)
  :ok)

;; f64.const X (opcode 0x44 + 8 LE bytes). The double→bytes is the one
;; host primitive (no DataView in .vs). Per the Q3 ruling, f64 ships in
;; the slice's substrate even though the §3 acceptance corpus is i32.
(defn f64-const [mb x]
  (wasm-buffer-put-byte mb 0x44)
  (wasm-buffer-put-f64 mb x)
  :ok)

;; ══ binary operators — per-type, opcode-byte direct ══════════════════
;; The op byte is the kernel's jeu_fn_id_to_op output (jit_emit_user.vs
;; :448). W27-3 maps intrinsic fn-ids → these; Lane 0 exposes the bytes.

;; i32
(defn i32-add  [mb] (wasm-buffer-put-byte mb 0x6a) :ok)
(defn i32-sub  [mb] (wasm-buffer-put-byte mb 0x6b) :ok)
(defn i32-mul  [mb] (wasm-buffer-put-byte mb 0x6c) :ok)
(defn i32-lt-s [mb] (wasm-buffer-put-byte mb 0x48) :ok)
(defn i32-gt-s [mb] (wasm-buffer-put-byte mb 0x4a) :ok)
(defn i32-eq   [mb] (wasm-buffer-put-byte mb 0x46) :ok)
(defn i32-ne   [mb] (wasm-buffer-put-byte mb 0x47) :ok)
(defn i32-eqz  [mb] (wasm-buffer-put-byte mb 0x45) :ok)   ;; (x == 0) → i32 0/1 — used to invert eq for not=
(defn i32-le-s [mb] (wasm-buffer-put-byte mb 0x4c) :ok)
(defn i32-ge-s [mb] (wasm-buffer-put-byte mb 0x4e) :ok)
(defn i32-ge-u [mb] (wasm-buffer-put-byte mb 0x4f) :ok)   ;; Target-B B0: unsigned >= (slab handle bounds-guard: off >= memory.size*65536)
(defn i32-lt-u [mb] (wasm-buffer-put-byte mb 0x49) :ok)   ;; object-model B10: unsigned < — the vec bounds-guard `idx <u cnt` is TRUE iff 0<=idx<cnt (a negative idx as unsigned is huge ≥ cnt), so it folds the JS arm's `idx<0 || idx>=c` OOB test into ONE compare

;; f64 (W27-7 readiness — arithmetic 0xa0.. + compares 0x61..)
(defn f64-add [mb] (wasm-buffer-put-byte mb 0xa0) :ok)
(defn f64-sub [mb] (wasm-buffer-put-byte mb 0xa1) :ok)
(defn f64-mul [mb] (wasm-buffer-put-byte mb 0xa2) :ok)
(defn f64-div [mb] (wasm-buffer-put-byte mb 0xa3) :ok)
(defn f64-eq  [mb] (wasm-buffer-put-byte mb 0x61) :ok)
(defn f64-lt  [mb] (wasm-buffer-put-byte mb 0x63) :ok)
(defn f64-gt  [mb] (wasm-buffer-put-byte mb 0x64) :ok)
(defn f64-le  [mb] (wasm-buffer-put-byte mb 0x65) :ok)
(defn f64-ge  [mb] (wasm-buffer-put-byte mb 0x66) :ok)

;; ── W27-7 typed-surface extension (numeric typing & unboxed ABI) ──────
;; The per-type opcodes the monomorphic-numeric emit path (wasm_numtype.vs)
;; needs beyond Lane 0's const/binop/compare set: int↔float conversion
;; (if-join widening + the boundary narrow), f64.ne (truthiness + it
;; completes the f64 compare set), and the i32 bitwise family — the SOUND
;; i32 domain, since JS coerces bitwise operands via ToInt32 so i32.* is
;; bit-exact vs JS. §4b/§7 assign the per-type builder extension to W27-7.

;; f64.convert_i32_s (0xb7) — widen a signed i32 to f64. THE if-join
;; coercion: when one arm is :int32 and the join widens to :float64/:mixed,
;; the int arm is converted so both arms leave an f64 on the stack. Also
;; the int→float operand coercion inside a mixed-operand f64 binop.
(defn f64-convert-i32-s [mb] (wasm-buffer-put-byte mb 0xb7) :ok)
;; f64.convert_i32_u (0xb8) — unsigned widen (completeness).
(defn f64-convert-i32-u [mb] (wasm-buffer-put-byte mb 0xb8) :ok)
;; i32.trunc_f64_s (0xaa) — narrow f64→i32, truncating toward zero. LOSSY;
;; the boundary-narrow primitive for the integer-coercion sub-slice (r8a
;; §7 int/long). NOT used in the numeric value path (an f64 if-test's
;; truthiness uses f64.ne against 0.0, never a truncation).
(defn i32-trunc-f64-s [mb] (wasm-buffer-put-byte mb 0xaa) :ok)

;; f64.ne (0x62) — completes the f64 compare set (Lane 0 shipped f64-eq
;; 0x61). Used for f64 truthiness: (x ≠ 0.0) → i32 0/1.
(defn f64-ne [mb] (wasm-buffer-put-byte mb 0x62) :ok)

;; i32 bitwise — opcodes 0x71..0x76 (within the jeu_fn_id_to_op range).
(defn i32-and   [mb] (wasm-buffer-put-byte mb 0x71) :ok)
(defn i32-or    [mb] (wasm-buffer-put-byte mb 0x72) :ok)
(defn i32-xor   [mb] (wasm-buffer-put-byte mb 0x73) :ok)
;; i32.const for an integer that is NOT a leaf address (2026-09-26). THE LINK finds a program's leaf constants
;; by scanning its code (boot.wat $lk_leafp: an `i32.const` of an 8-aligned value from 65536 up, below the
;; heap bound, whose target block carries the string-leaf header) — a test over the EMITTING process's heap, so an
;; integer that happens to equal a string block's address there is taken for a leaf and relocated. MEASURED in
;; gen-2's w6nb-walk / w8-walk: the typekey 0x4E4D4150 ('NMAP') addressed a string ("_isLazySeq" in one build,
;; "s.jit-wasm/-ACCB-TK" in the next) and the linked code compared node typekeys against a re-interned string's
;; address; gen-3 did not (its heap held nothing there), so gen-2 and gen-3 differed. Every leaf-like non-leaf
;; constant in gen-3's 2,889 modules (9,758 sites, 30 values) is an integer literal or the emitter's own constant
;; (65536 at 9,459 of them); such a value is emitted here as (v|1) xor 1 — the same i32, and neither operand is
;; leaf-like (odd; below 65536). The integer-literal emitters and the emitter's 65536 guards call this.
(defn i32-const-int [mb n]
  (if (and (>= n 65536) (< n 2147483648) (= (bit-and n 7) 0))
    (do (i32-const mb (bit-or n 1)) (i32-const mb 1) (i32-xor mb) :ok)
    (i32-const mb n)))
(defn i32-shl   [mb] (wasm-buffer-put-byte mb 0x74) :ok)
(defn i32-shr-s [mb] (wasm-buffer-put-byte mb 0x75) :ok)
(defn i32-shr-u [mb] (wasm-buffer-put-byte mb 0x76) :ok)

;; ── memory loads + size (Target-B B0: native slab-block reads) ──────────
;; A frame that imports env.memory can read a slab block's fields directly. The
;; eve block layout puts the type-CID's first word at +0; a STRING_LEAF its i32
;; length at +16 and UTF-8 payload at +24 (src/vs/kernel/wasm/string.vs), the
;; offsets the __vs-isSym native arm reads (proven by execution in
;; test/v_vsinvs_b0_symbol_test.mjs). i32.load/i32.load8_u take a memarg
;; (align uleb, offset uleb); memory.size (0x3f 0x00) → page count, for the
;; out-of-slab handle guard. Additive (new fns, no caller-byte change, like i32-eq).
(defn i32-load [mb align offset]
  (wasm-buffer-put-byte mb 0x28) (wasm-buffer-uleb mb align) (wasm-buffer-uleb mb offset) :ok)
(defn i32-load8-u [mb align offset]
  (wasm-buffer-put-byte mb 0x2d) (wasm-buffer-uleb mb align) (wasm-buffer-uleb mb offset) :ok)
(defn memory-size [mb]
  (wasm-buffer-put-byte mb 0x3f) (wasm-buffer-put-byte mb 0x00) :ok)

;; emit an op given a raw opcode byte (for table-driven W27-3 lowering)
(defn binop [mb op-byte] (wasm-buffer-put-byte mb op-byte) :ok)

;; ══ control flow ═════════════════════════════════════════════════════
;; if needs a block result type (jeu_emit_if: 0x04 + result-type byte).
(defn if-result [mb ty]  (wasm-buffer-put-byte mb 0x04) (wasm-buffer-put-byte mb ty) :ok)
(defn if-result-i32 [mb] (if-result mb 0x7f))
(defn if-result-f64 [mb] (if-result mb 0x7c))
(defn wasm-buffer-else [mb] (wasm-buffer-put-byte mb 0x05) :ok)
(defn wasm-buffer-end  [mb] (wasm-buffer-put-byte mb 0x0b) :ok)
(defn wasm-buffer-drop [mb] (wasm-buffer-put-byte mb 0x1a) :ok)

;; ── block / loop / branch (Target-B B8 scan-loop substrate) ──────────────
;; The structured-control primitives a slab scan loop needs — promoted into
;; the builder from the raw `wasm-buffer-byte` calls scattered in jit_wasm.vs
;; (w5-loop-open's 0x03, w5-br's 0x0c, w5-emit-apply-fold's inline 0x02 block
;; + 0x0d br_if). block/loop take a BLOCKTYPE byte just like if-result: 0x40 is
;; the void blocktype (no stack result), a valtype byte (0x7f i32 / 0x7c f64) is
;; a single-result block, and a positive SLEB of a type index is a multi-value
;; (param→result) block (Node/V8 accept it — verified by execution, the loop
;; carries state on the operand stack across the back-edge). br / br-if take a
;; RELATIVE label depth as a uleb (0 = the innermost enclosing block/loop). A
;; `br` to a `loop` label is the BACK-EDGE (re-enter); a `br`/`br_if` to a
;; `block` label is the forward EXIT. ADDITIVE — new fns, no caller-byte change.
(defn wasm-buffer-block [mb blocktype]  (wasm-buffer-put-byte mb 0x02) (wasm-buffer-put-byte mb blocktype) :ok)
(defn wasm-buffer-block-void [mb]       (wasm-buffer-block mb 0x40))
(defn wasm-buffer-loop  [mb blocktype]  (wasm-buffer-put-byte mb 0x03) (wasm-buffer-put-byte mb blocktype) :ok)
(defn wasm-buffer-loop-void [mb]        (wasm-buffer-loop mb 0x40))
(defn wasm-buffer-br    [mb depth]      (wasm-buffer-put-byte mb 0x0c) (wasm-buffer-uleb mb depth) :ok)
(defn wasm-buffer-br-if [mb depth]      (wasm-buffer-put-byte mb 0x0d) (wasm-buffer-uleb mb depth) :ok)

;; i32.div_u (0x6e) — unsigned division. The B11 alignUp arm emits this as a raw
;; byte today; promoted to a named writer for the scan-loop / arithmetic surface.
(defn i32-div-u [mb] (wasm-buffer-put-byte mb 0x6e) :ok)

;; ══ locals ═══════════════════════════════════════════════════════════
(defn local-get [mb slot] (wasm-buffer-put-byte mb 0x20) (wasm-buffer-uleb mb slot) :ok)
(defn local-set [mb slot] (wasm-buffer-put-byte mb 0x21) (wasm-buffer-uleb mb slot) :ok)
(defn local-tee [mb slot] (wasm-buffer-put-byte mb 0x22) (wasm-buffer-uleb mb slot) :ok)

;; ══ calls ════════════════════════════════════════════════════════════
;; call FNIDX (0x10) — direct import/local call.
(defn wasm-buffer-call [mb fnidx] (wasm-buffer-put-byte mb 0x10) (wasm-buffer-uleb mb fnidx) :ok)
;; call_indirect TYPEIDX TABLEIDX (0x11) — IFn / closure dispatch (§4b).
(defn wasm-buffer-call-indirect [mb typeidx tableidx]
  (wasm-buffer-put-byte mb 0x11)
  (wasm-buffer-uleb mb typeidx)
  (wasm-buffer-uleb mb tableidx)
  :ok)

;; ══ module framing ═══════════════════════════════════════════════════
;; A single-function module:
;;   header · type-section(params→result) · function-section ·
;;   export-section("$entry") · code-section(locals + body + end).
;; Cross-form/runtime imports + the shared funcref table (Decision 5,
;; Q1) are W-lane/seam concerns; the §3 acceptance module is import-free.

;; \0asm + version 1 (jeu_emit_header).
(defn header [mb]
  (wasm-buffer-bytes mb [0x00 0x61 0x73 0x6d 0x01 0x00 0x00 0x00]))

;; type section with ONE functype params→result. params = vec of
;; type-bytes; result = a single type-byte. Generalizes
;; jeu_emit_type_section_void_to_i32. Single-byte sizes (slice).
(defn type-section-one [mb param-types result-type]
  (let [pc   (count param-types)
        size (+ 5 pc)]                 ;; 0x01 0x60 <pc uleb=1B> params 0x01 result
    (wasm-buffer-byte mb 0x01)                  ;; section id: type
    (wasm-buffer-byte mb size)                  ;; section size (pc<123 ⇒ 1 byte)
    (wasm-buffer-byte mb 0x01)                  ;; 1 type
    (wasm-buffer-byte mb 0x60)                  ;; functype tag
    (wasm-buffer-uleb mb pc)                    ;; param count
    (wasm-buffer-bytes mb param-types)          ;; param types
    (wasm-buffer-byte mb 0x01)                  ;; result count = 1
    (wasm-buffer-byte mb result-type))          ;; result type
  :ok)

;; type-section-void — convenience for ()→result (no params), avoiding a
;; param-vector across the JS↔.vs boundary. Byte-identical to
;; jeu_emit_type_section_void_to_i32 when result-type is 0x7f. content =
;; 0x01 0x60 0x00 0x01 <result> = 5 bytes (section size 0x05).
(defn type-section-void [mb result-type]
  (wasm-buffer-byte mb 0x01)                    ;; section id: type
  (wasm-buffer-byte mb 0x05)                    ;; section size = 5
  (wasm-buffer-byte mb 0x01)                    ;; 1 type
  (wasm-buffer-byte mb 0x60)                    ;; functype tag
  (wasm-buffer-byte mb 0x00)                    ;; param count = 0
  (wasm-buffer-byte mb 0x01)                    ;; result count = 1
  (wasm-buffer-byte mb result-type)             ;; result type
  :ok)

;; function section: one entry → type idx 0 (jeu_emit_function_section_one).
(defn func-section-one [mb]
  (wasm-buffer-bytes mb [0x03 0x02 0x01 0x00]))

;; export section: func 0 as "$entry" (6 bytes: $ e n t r y).
;; content = vec(1) namelen(6) name(6) kind(0) idx(0) = 10 bytes (0x0a).
(defn export-section-entry [mb]
  (wasm-buffer-bytes mb [0x07 0x0a 0x01 0x06 0x24 0x65 0x6e 0x74 0x72 0x79 0x00 0x00]))

;; wasm-buffer-fixed5 — reserve 5 placeholder bytes for a later fixed-width LEB128
;; backpatch. Emitted as five 0x00 so the slot is len()-stable; code-end /
;; func-body-end overwrite all five via patch-fixed5. (W-lane lift of the
;; jeu single-byte cap: V8 accepts a non-minimal fixed-width 5-byte LEB for
;; the section-size / body-size fields — precheck verified — so a size up to
;; 2^31-1 fits with no byte-shifting.)
(defn wasm-buffer-fixed5 [mb]
  (wasm-buffer-byte mb 0x00) (wasm-buffer-byte mb 0x00) (wasm-buffer-byte mb 0x00) (wasm-buffer-byte mb 0x00) (wasm-buffer-byte mb 0x00)
  :ok)

;; patch-fixed5 — write value V at `pos` as a fixed-width 5-byte LEB128,
;; overwriting the 5 bytes wasm-buffer-fixed5 reserved. wasm-buffer-patch-byte is one byte at a
;; time, so loop the five. Bytes 0..3 carry the continuation bit (0x80); byte
;; 4 is the final group (top bit clear). V is a non-negative i32; the unsigned
;; shift keeps the high group correct for sizes up to 2^31-1.
(defn patch-fixed5 [mb pos v]
  (wasm-buffer-patch-byte mb pos          (bit-or (bit-and v 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ pos 1)    (bit-or (bit-and (unsigned-bit-shift-right v 7)  0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ pos 2)    (bit-or (bit-and (unsigned-bit-shift-right v 14) 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ pos 3)    (bit-or (bit-and (unsigned-bit-shift-right v 21) 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ pos 4)    (bit-and (unsigned-bit-shift-right v 28) 0x7f))
  :ok)

;; code-begin — open the code section for one function with `nlocals`
;; i32 locals. Emits FIXED-WIDTH 5-byte section-size + body-size placeholders,
;; the locals declaration, and returns the backpatch positions
;; [sec-size-pos content-start body-size-pos body-start].
;; Port of jeu_emit_code_section_for_expr's prologue; the W-lane lift replaces
;; the single-byte backpatch (capped body/section at 127) with a fixed-width
;; 5-byte LEB so bodies up to 2^31-1 emit (precheck: V8 accepts non-minimal).
(defn code-begin [mb nlocals]
  (wasm-buffer-byte mb 0x0a)                              ;; section id: code
  (let [sec-size-pos (wasm-buffer-length mb)]
    (wasm-buffer-fixed5 mb)                               ;; section-size placeholder (5B)
    (let [content-start (wasm-buffer-length mb)]
      (wasm-buffer-byte mb 0x01)                          ;; func vec count = 1
      (let [body-size-pos (wasm-buffer-length mb)]
        (wasm-buffer-fixed5 mb)                           ;; body-size placeholder (5B)
        (let [body-start (wasm-buffer-length mb)]
          (if (= nlocals 0)
            (wasm-buffer-byte mb 0x00)                    ;; 0 local-decl entries
            (do (wasm-buffer-byte mb 0x01)                ;; 1 local-decl entry…
                (wasm-buffer-uleb mb nlocals)             ;; …of nlocals…
                (wasm-buffer-byte mb 0x7f)))              ;; …i32
          [sec-size-pos content-start body-size-pos body-start])))))

;; code-end — close the function: emit `end`, compute + backpatch the
;; body and section sizes. positions is code-begin's return vector.
;; The W-lane lift: both sizes are written as FIXED-WIDTH 5-byte LEB128 into
;; the (5-byte) reserved slots, so the 127-byte single-byte cap is gone —
;; bodies up to 2^31-1 emit. Always returns :ok (no :overflow path).
(defn code-end [mb positions]
  (wasm-buffer-byte mb 0x0b)                              ;; end opcode
  (let [end-pos       (wasm-buffer-length mb)
        sec-size-pos  (nth positions 0)
        content-start (nth positions 1)
        body-size-pos (nth positions 2)
        body-start    (nth positions 3)
        body-size     (- end-pos body-start)
        sec-size      (- end-pos content-start)]
    (patch-fixed5 mb body-size-pos body-size)
    (patch-fixed5 mb sec-size-pos sec-size)
    :ok))

;; finish — materialize the accumulated bytes as a Uint8Array.
(defn finish [mb]
  (wasm-buffer-u8 mb))

;; ══ import-bearing / multi-func / elem framing ════════════════════════════
;; Plan #27 wasmtime + import-surface lane (deck #9) + the W27-4 builder
;; addendum. APPEND-ONLY: the §3 single-func import-FREE framing above stays
;; byte-stable for the scalar lanes (W27-1/3/5/7). These NEW primitives frame
;; modules that (a) import the kernel namespaces (W27-2 collections: a JIT
;; module calls vec_create/vec_conj_off/box_i32 over the shared env.memory) or
;; (b) declare multiple funcs + register them in the shared funcref table
;; (W27-4 closures). Section sizes are single-byte (the slice cap shared with
;; code-begin/code-end — builder debt, reported); callers keep each section
;; < 128 B (short import field-names) and receive :overflow if a size exceeds
;; the cap, never a corrupt module.

;; wasm-buffer-name — a wasm name: [len:uleb][utf8 bytes]. `bytes` is a byte-vector; the
;; caller/bridge does the string→UTF-8 (JS-side, where it is trivial).
(defn wasm-buffer-name [mb bytes]
  (wasm-buffer-uleb mb (count bytes))
  (wasm-buffer-bytes mb bytes)
  :ok)

;; type-section-many — a type section with N functypes. `functypes` is a vec of
;; [param-type-bytes result-type-bytes] (each a byte-vector). ORDER MATTERS: a
;; func/import references a type by index, so put ()→i32 (the $entry type) FIRST
;; — then func-section-one (typeidx 0) still frames a single $entry. Returns :ok
;; or :overflow (content ≥ 128 B).
(defn type-section-many [mb functypes]
  (let [nt (count functypes)
        sz (loop [i 0 s 1]                       ;; 1 = the type-count byte
             (if (< i nt)
               (let [ft (nth functypes i)]
                 (recur (inc i) (+ s 3 (count (nth ft 0)) (count (nth ft 1)))))
               s))]
    (wasm-buffer-byte mb 0x01)                            ;; section id: type
    (if (> sz 127)
      :overflow
      (do
        (wasm-buffer-byte mb sz)
        (wasm-buffer-uleb mb nt)
        (loop [i 0]
          (when (< i nt)
            (let [ft (nth functypes i)]
              (wasm-buffer-byte mb 0x60)                  ;; functype tag
              (wasm-buffer-uleb mb (count (nth ft 0)))    ;; param count
              (wasm-buffer-bytes mb (nth ft 0))           ;; param types
              (wasm-buffer-uleb mb (count (nth ft 1)))    ;; result count
              (wasm-buffer-bytes mb (nth ft 1)))          ;; result types
            (recur (inc i))))
        :ok))))

;; ── import section (memory + funcs + table) — begin / entries / end ──
;; import-section-begin emits the id + a size placeholder + the import COUNT
;; (the vec count is part of the sized content), returning the backpatch
;; positions [size-pos content-start]. Emit `count` entries via import-mem /
;; import-func / import-table, then import-section-end backpatches the size.
(defn import-section-begin [mb nimports]
  (wasm-buffer-byte mb 0x02)                              ;; section id: import
  (let [size-pos (wasm-buffer-length mb)]
    (wasm-buffer-byte mb 0x00)                            ;; size placeholder
    (let [content-start (wasm-buffer-length mb)]
      (wasm-buffer-uleb mb nimports)                      ;; import vec count
      [size-pos content-start])))

;; WIDE import section (5-byte backpatched size) — for a frame whose import
;; section exceeds 127 B (the wext host-call frame imports 22 funcs: the host
;; ABI + u.d0..d8 + heq/htruthy/unbox). Mirrors import-section-begin but reserves a
;; 5-byte ULEB128 placeholder. Only wext uses it; every other frame keeps the
;; single-byte path, so their bytes are byte-identical.
(defn import-section-begin-wide [mb nimports]
  (wasm-buffer-byte mb 0x02)
  (let [size-pos (wasm-buffer-length mb)]
    (wasm-buffer-uleb5-ph mb)
    (let [content-start (wasm-buffer-length mb)]
      (wasm-buffer-uleb mb nimports)
      [size-pos content-start])))
(defn import-section-end-wide [mb positions]
  (patch-uleb5 mb (nth positions 0) (- (wasm-buffer-length mb) (nth positions 1))) :ok)

;; a SHARED memory import matching the kernel slab (runtime.vs:60 / design §2:
;; (memory 1 32768 shared)). flags 0x03 = has-max | shared.
(defn import-mem [mb mod-bytes field-bytes min max]
  (wasm-buffer-name mb mod-bytes) (wasm-buffer-name mb field-bytes)
  (wasm-buffer-byte mb 0x02)                              ;; external kind: memory
  (wasm-buffer-byte mb 0x03)                              ;; limits flags: shared + has-max
  (wasm-buffer-uleb mb min) (wasm-buffer-uleb mb max)
  :ok)

;; a func import of the given type index.
(defn import-func [mb mod-bytes field-bytes typeidx]
  (wasm-buffer-name mb mod-bytes) (wasm-buffer-name mb field-bytes)
  (wasm-buffer-byte mb 0x00)                              ;; external kind: func
  (wasm-buffer-uleb mb typeidx)
  :ok)

;; a funcref table import (the shared call_indirect fabric, tbl.fns). No-max
;; limits (flags 0x00, min only) — the host Table sizes itself (W27-4 / §5).
(defn import-table [mb mod-bytes field-bytes min]
  (wasm-buffer-name mb mod-bytes) (wasm-buffer-name mb field-bytes)
  (wasm-buffer-byte mb 0x01)                              ;; external kind: table
  (wasm-buffer-byte mb 0x70)                              ;; elemtype: funcref
  (wasm-buffer-byte mb 0x00)                              ;; limits flags: min only
  (wasm-buffer-uleb mb min)
  :ok)

(defn import-section-end [mb positions]
  (let [sz (- (wasm-buffer-length mb) (nth positions 1))]
    (if (> sz 127)
      :overflow
      (do (wasm-buffer-patch-byte mb (nth positions 0) sz) :ok))))

;; WIDE import-section framing (5-byte padded-LEB size) — the import analog of
;; the wuni code framing: lifts the single-byte 127B cap so the uni frame can
;; declare its full import superset (interop + call_named 0-6). Non-minimal LEB
;; validates (same as the wide code section). Uni-only; the §3 lanes keep
;; import-section-begin/end's byte-stable 1-byte path.
(defn wuni-import-section-begin [mb nimports]
  (wasm-buffer-byte mb 0x02)                              ;; section id: import
  (let [size-pos (wasm-buffer-length mb)]
    (wasm-buffer-byte mb 0x00) (wasm-buffer-byte mb 0x00) (wasm-buffer-byte mb 0x00) (wasm-buffer-byte mb 0x00) (wasm-buffer-byte mb 0x00)
    (let [content-start (wasm-buffer-length mb)]
      (wasm-buffer-uleb mb nimports)
      [size-pos content-start])))

(defn wuni-import-section-end [mb positions]
  (wasm-buffer-patch5 mb (nth positions 0) (- (wasm-buffer-length mb) (nth positions 1)))
  :ok)

;; func-section-many — declare N local funcs by type index (vec of typeidxs).
;; (func-section-one above stays the single-$entry convenience.)
(defn func-section-many [mb typeidxs]
  (let [n       (count typeidxs)
        ;; content = count-uleb + Σ typeidx-uleb. Host-ABI typeidxs are ≤ 8 (1 byte
        ;; each), so content = uleb-size(n) + n. The ≤127 branch stays BYTE-IDENTICAL
        ;; to the pre-scale single-byte form (n ≤ 126 ⇒ uleb-size(n)=1 ⇒ content=1+n).
        content (+ (uleb-size n) n)]
    (wasm-buffer-byte mb 0x03)                            ;; section id: function
    (if (<= content 127)
      (do (wasm-buffer-byte mb content)                   ;; 1-byte size (byte-identical small path)
          (wasm-buffer-uleb mb n)
          (loop [i 0] (when (< i n) (wasm-buffer-uleb mb (nth typeidxs i)) (recur (inc i))))
          :ok)
      ;; WIDE: a whole-program cluster (P17, >126 members) needs a 5-byte size —
      ;; same non-minimal-LEB reserve+backpatch the import/code sections use.
      (let [size-pos (wasm-buffer-length mb)]
        (wasm-buffer-uleb5-ph mb)
        (let [content-start (wasm-buffer-length mb)]
          (wasm-buffer-uleb mb n)
          (loop [i 0] (when (< i n) (wasm-buffer-uleb mb (nth typeidxs i)) (recur (inc i))))
          (patch-uleb5 mb size-pos (- (wasm-buffer-length mb) content-start))
          :ok)))))

;; export-func-at — export a local func as "$entry" at an arbitrary func index.
;; An import-bearing module's $entry sits AFTER the imported funcs, so its index
;; is num-imported-funcs (not 0). Like export-section-entry but parameterized;
;; assumes funcidx < 128 (1-byte ⇒ content stays 10 B).
(defn export-func-at [mb funcidx]
  (if (> funcidx 127)
    :overflow
    (do
      (wasm-buffer-byte mb 0x07)                          ;; section id: export
      (wasm-buffer-byte mb 0x0a)                          ;; content size = 10
      (wasm-buffer-byte mb 0x01)                          ;; 1 export
      (wasm-buffer-byte mb 0x06)                          ;; namelen = 6
      (wasm-buffer-bytes mb [0x24 0x65 0x6e 0x74 0x72 0x79])  ;; "$entry"
      (wasm-buffer-byte mb 0x00)                          ;; export kind: func
      (wasm-buffer-byte mb funcidx)                       ;; func index (< 128 ⇒ 1 byte)
      :ok)))

;; export TWO funcs: "$clo" (the closure body) at clo-fi + "$entry" at entry-fi.
;; Used by wretclo-module-for (a fn that RETURNS a closure value): the harness/
;; caller invokes $entry to build the captured env, then applies $clo over it.
;; content = count(1) + ["$clo"=namelen1+4+kind1+idx1=7] + ["$entry"=1+6+1+1=9] = 17.
(defn export-clo-entry [mb clo-fi entry-fi]
  (if (or (> clo-fi 127) (> entry-fi 127))
    :overflow
    (do
      (wasm-buffer-byte mb 0x07)                          ;; section id: export
      (wasm-buffer-byte mb 17)                            ;; content size
      (wasm-buffer-byte mb 0x02)                          ;; 2 exports
      (wasm-buffer-byte mb 0x04)                          ;; namelen = 4
      (wasm-buffer-bytes mb [0x24 0x63 0x6c 0x6f])        ;; "$clo"
      (wasm-buffer-byte mb 0x00) (wasm-buffer-byte mb clo-fi)      ;; func clo-fi
      (wasm-buffer-byte mb 0x06)                          ;; namelen = 6
      (wasm-buffer-bytes mb [0x24 0x65 0x6e 0x74 0x72 0x79])  ;; "$entry"
      (wasm-buffer-byte mb 0x00) (wasm-buffer-byte mb entry-fi)    ;; func entry-fi
      :ok)))

;; uleb-size — how many bytes the unsigned-LEB128 encoding of n occupies (n≥0).
(defn uleb-size [n]
  (loop [n n c 1]
    (if (= (unsigned-bit-shift-right n 7) 0)
      c
      (recur (unsigned-bit-shift-right n 7) (inc c)))))

;; export-funcs-named — a MULTI-func export section (P16 whole-program wic).
;; `exports` is a vec of [name-byte-vec member-idx] pairs; the exported funcidx
;; is (+ base member-idx) — base = the cluster's total func-import count K, so a
;; member i's export names funcidx K+i, exactly like export-func-at's (+ ktot
;; entry-idx). namelen + funcidx ride wasm-buffer-uleb (a large cluster's member funcidx
;; may exceed 127). Section size: a 1-byte size when content ≤ 127 (byte-identical
;; small path — e.g. the reader's 2 short entries), else a 5-byte non-minimal LEB
;; (P17 whole-program: many public entries push the section past 127 B).
;; Byte-shape per entry: namelen(uleb) name(bytes) 0x00(func-kind) funcidx(uleb).
;; A ONE-entry call is NOT byte-identical to export-func-at (that hard-codes the
;; name "$entry"); the single-$entry path keeps using export-func-at.
(defn export-funcs-named [mb base exports]
  ;; Z-f13: `exports` name is a byte carrier that may be a Node Buffer/Uint8Array
  ;; (the P16 multi seam) — `.vs count` must not run on it (it throws on a
  ;; Uint8Array; the length the uleb needs is `.length` for every carrier).
  (let [n       (count exports)
        entries (loop [i 0 s 0]                    ;; Σ per-entry bytes
                  (if (< i n)
                    (let [e (nth exports i)]
                      (recur (inc i) (+ s (uleb-size (.-length (nth e 0))) (.-length (nth e 0)) 1 (uleb-size (+ base (nth e 1))))))
                    s))
        content (+ (uleb-size n) entries)]
    (wasm-buffer-byte mb 0x07)                              ;; section id: export
    (if (<= content 127)
      (do
        (wasm-buffer-byte mb content)                       ;; 1-byte size (byte-identical small path)
        (wasm-buffer-uleb mb n)
        (loop [i 0]
          (when (< i n)
            (let [e (nth exports i)]
              (wasm-buffer-uleb mb (.-length (nth e 0))) (wasm-buffer-bytes mb (nth e 0)) (wasm-buffer-byte mb 0x00) (wasm-buffer-uleb mb (+ base (nth e 1))))
            (recur (inc i))))
        :ok)
      (let [size-pos (wasm-buffer-length mb)]             ;; WIDE 5-byte size (whole-program exports)
        (wasm-buffer-uleb5-ph mb)
        (let [cs (wasm-buffer-length mb)]
          (wasm-buffer-uleb mb n)
          (loop [i 0]
            (when (< i n)
              (let [e (nth exports i)]
                (wasm-buffer-uleb mb (.-length (nth e 0))) (wasm-buffer-bytes mb (nth e 0)) (wasm-buffer-byte mb 0x00) (wasm-buffer-uleb mb (+ base (nth e 1))))
              (recur (inc i))))
          (patch-uleb5 mb size-pos (- (wasm-buffer-length mb) cs))
          :ok)))))

;; ── multi-func code section (W27-4 closures) — begin / per-body / end ──
;; Generalizes code-begin/code-end (which frame exactly one func body) to N
;; bodies: code-section-begin opens the section with the func count, then per
;; func func-body-begin/func-body-end frames one body, then code-section-end
;; backpatches the section size. All sizes single-byte (slice cap; :overflow
;; past 127). For a single import-bearing func, code-begin/code-end still apply
;; (one body) — the collection path uses those; this serves multi-func modules.
(defn code-section-begin [mb nfuncs]
  (wasm-buffer-byte mb 0x0a)                              ;; section id: code
  (let [size-pos (wasm-buffer-length mb)]
    (wasm-buffer-byte mb 0x00)                            ;; section-size placeholder
    (let [content-start (wasm-buffer-length mb)]
      (wasm-buffer-uleb mb nfuncs)                        ;; func body count
      [size-pos content-start])))

(defn func-body-begin [mb nlocals]
  (let [body-size-pos (wasm-buffer-length mb)]
    (wasm-buffer-byte mb 0x00)                            ;; body-size placeholder
    (let [body-start (wasm-buffer-length mb)]
      (if (= nlocals 0)
        (wasm-buffer-byte mb 0x00)                        ;; 0 local-decl entries
        (do (wasm-buffer-byte mb 0x01) (wasm-buffer-uleb mb nlocals) (wasm-buffer-byte mb 0x7f)))
      [body-size-pos body-start])))

(defn func-body-end [mb body-positions]
  (wasm-buffer-byte mb 0x0b)                              ;; end opcode
  (let [body-size (- (wasm-buffer-length mb) (nth body-positions 1))]
    (if (> body-size 127)
      :overflow
      (do (wasm-buffer-patch-byte mb (nth body-positions 0) body-size) :ok))))

(defn code-section-end [mb positions]
  (let [sz (- (wasm-buffer-length mb) (nth positions 1))]
    (if (> sz 127)
      :overflow
      (do (wasm-buffer-patch-byte mb (nth positions 0) sz) :ok))))

;; elem-section — one ACTIVE element segment installing `funcidxs` into table 0
;; from offset `base` (i32.const base). For W27-4's closure-table registration
;; into the imported tbl.fns. base < 64 (1-byte i32.const sleb); size < 128.
(defn elem-section [mb base funcidxs]
  (let [n  (count funcidxs)
        sz (+ 6 n)]                              ;; flags+i32.const+base+end+count + n idxs
    (wasm-buffer-byte mb 0x09)                            ;; section id: element
    (if (or (> sz 127) (> base 63))
      :overflow
      (do (wasm-buffer-byte mb sz)
          (wasm-buffer-byte mb 0x01)                      ;; 1 segment
          (wasm-buffer-byte mb 0x00)                      ;; flags: active, table 0, expr offset
          (wasm-buffer-byte mb 0x41) (wasm-buffer-byte mb base) (wasm-buffer-byte mb 0x0b)  ;; i32.const base ; end
          (wasm-buffer-uleb mb n)
          (loop [i 0] (when (< i n) (wasm-buffer-uleb mb (nth funcidxs i)) (recur (inc i))))
          :ok))))

;; table-section — a LOCAL funcref table: the IMPORT-FREE call_indirect fabric.
;; The shipped closure path imports the shared tbl.fns (import-table); a
;; self-contained HOSTLESS module declares its OWN table here, so elem-section
;; (active segment into table 0) + call_indirect need NO host import. id 4, 1
;; table, elemtype funcref (0x70), limits flags 0x00 (min only). min < 128 ⇒
;; content is the fixed 4 bytes [01 70 00 <min>]. This is the only piece the
;; §3 slice lacked for a hostless funcref value-rep (wasm_builder.vs had only
;; import-table); the funcref dispatch keystone the closure ABI grows on.
(defn table-section [mb min]
  (if (> min 127)
    :overflow
    (do
      (wasm-buffer-byte mb 0x04)                          ;; section id: table
      (wasm-buffer-byte mb 0x04)                          ;; content size = 4
      (wasm-buffer-byte mb 0x01)                          ;; 1 table
      (wasm-buffer-byte mb 0x70)                          ;; elemtype: funcref
      (wasm-buffer-byte mb 0x00)                          ;; limits flags: min only
      (wasm-buffer-uleb mb min)                           ;; min (< 128 ⇒ 1 byte)
      :ok)))
