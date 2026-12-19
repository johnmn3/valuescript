;; wasm_builder.vs — the WASM emission target's byte substrate.
;;
;; LAYER: src/vs/jit/wasm_builder.vs — compiler (lang-impl) module, the
;; module builder for the JIT's WASM emission target.
;;
;; WHAT THIS IS — an append-only byte store and the wasm encoders over it.
;; The module builder `mb` is a 'WBUF' slab record (THE SLAB BYTE STORE,
;; below): bytes append into 8 KiB chunks hung off the record's chunk table,
;; so a write never copies earlier output.
;; The byte ops and all encoding logic (LEB128, section framing, opcode
;; bytes) are .vs, right here. The record's other slots carry the emitter's
;; per-module state (jit_wasm.vs's funcidx marks and frame flags).
;;
;; ENCODING: the known gotchas the code guards against (see notes inline):
;;
;;   - SLEB termination + the 0x40 boolean trap (compare to 0 explicitly,
;;     never rely on (bit-and b 0x40) as a boolean).
;;   - single-byte section-size LEB cap (<=127) with in-place backpatch;
;;     the wide frames lift it via the 5-byte reserve.
;;   - shr is arithmetic (sign-preserving) for SLEB; ULEB uses the
;;     unsigned shift.
;;
;; PER-TYPE SURFACES: the const / binop / result / functype surfaces are
;; parameterized by value type, with i32 AND f64 both present, so the
;; unboxed numeric ABI (jit_wasm.vs REGION numbers) widens without a
;; builder redesign.
;;
;; BYTE OPS:
;;   (wasm-buffer-put-byte mb b)      append one byte (b & 0xff); returns nil
;;   (wasm-buffer-length mb)          current buffer length (for backpatch posns)
;;   (wasm-buffer-patch-byte mb i b)  overwrite byte at index i (size backpatch)
;;   (wasm-buffer-put-f64 mb x)       append the 8 little-endian IEEE-754 bytes
;;                                    of double x (an arithmetic encode)
;;   (wasm-buffer-u8 mb)              copy the bytes out as one contiguous
;;                                    'WBU8' slab block

(ns vs.jit.wasm-builder)

;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare uleb-size)

;; ── the f64 encode ──────────────────────────────────────────────────
;; IEEE-754 binary64 split by arithmetic into its two int32 words — sign, biased
;; exponent, 52-bit mantissa — every step exact: power-of-two scaling
;; never rounds while the result is representable, the mantissa integer
;; is < 2^53, and the normalize loop only doubles / halves. `wasm-buffer-pow2`
;; builds 2^k from 1.0 (exact down to 2^-1074; 2^1024 is +Infinity, which
;; is how the Infinity / NaN arms are spelled without a literal). The
;; inverse decode is jit_wasm.vs's `lit-float` (same ladder).
;;
(defn wasm-buffer-pow2 [k]
  (if (>= k 0)
    (loop [i 0 acc 1.0] (if (< i k) (recur (inc i) (* acc 2.0)) acc))
    (loop [i 0 acc 1.0] (if (< i (- 0 k)) (recur (inc i) (* acc 0.5)) acc))))

;; x → [lo hi], the two int32 words of its binary64 encoding (lo = bits
;; 0-31, hi = bits 32-63), the values `new Int32Array(buf)` would read
;; after `setFloat64(0, x, true)`. NaN encodes canonical (0x7ff8000000000000);
;; ±0 keeps its sign via 1/x.
;; No `=` against a float literal here: `=` keeps Clojure's int/float
;; distinction — `(= 0 0.0)` is false — so an `(= x 0.0)` arm would let an
;; integer zero fall into the normalize loop, which never exits for 0.
;; The specials are decided by ORDERING comparisons only, which coerce.
(defn wasm-buffer-f64-bits [x]
  (cond
    (not (or (< x 0) (>= x 0))) [0 0x7ff80000]                        ;; NaN — every comparison is false
    (>= x (wasm-buffer-pow2 1024)) [0 0x7ff00000]                              ;; +Infinity — the only x ≥ 2^1024
    (<= x (- 0 (wasm-buffer-pow2 1024))) [0 -1048576]                          ;; -Infinity (0xfff00000)
    (and (>= x 0) (<= x 0)) (if (< (/ 1.0 x) 0) [0 (- -2147483647 1)] [0 0]) ;; ±0 by the sign of 1/x
    :else
    (let [neg (< x 0)
          a (if neg (- 0 x) x)
          e (loop [e 0 v (* a 1.0)]                                   ;; floor(log2 a), exact — `(* a 1.0)` starts the
                                                                       ;; loop value as an f64; an int-typed one would
                                                                       ;; truncate (0.5 would spin)
              (if (>= v 2.0) (recur (inc e) (* v 0.5))
                (if (< v 1.0) (recur (dec e) (* v 2.0)) e)))
          normal (>= e -1022)
          biased (if normal (+ e 1023) 0)
          m (if normal
              (* (- (* a (wasm-buffer-pow2 (- 0 e))) 1.0) (wasm-buffer-pow2 52))      ;; (a·2^-e − 1)·2^52, an integer < 2^52
              (* (* a (wasm-buffer-pow2 1022)) (wasm-buffer-pow2 52)))                   ;; subnormal: a·2^1074 in TWO exact steps —
                                                                       ;; 2^1074 itself is not a double (2^1024 is
                                                                       ;; Infinity); a·2^1022 is an exact normal < 1,
                                                                       ;; then ·2^52 an integer
          m-hi (long (* m (wasm-buffer-pow2 -32)))                              ;; the high 20 mantissa bits (`long` truncates);
                                                                       ;; m · 2^-32, exact (not `/`: the compiled `/`
                                                                       ;; reads m, an f64 ≈ 2^52, through the int
                                                                       ;; unbox, which overflows)
          m-lo (- m (* m-hi (wasm-buffer-pow2 32)))                             ;; the low 32, in [0, 2^32)
          hi (bit-or (bit-or (if neg (- -2147483647 1) 0) (bit-shift-left biased 20)) m-hi)
          lo (long (if (>= m-lo (wasm-buffer-pow2 31)) (- m-lo (wasm-buffer-pow2 32)) m-lo))]   ;; an integral double in [-2^31, 2^31)
      [lo hi])))

;; ══ THE SLAB BYTE STORE ═══════════════════════════════════════════════════════
;;
;; The mb is a slab RECORD:
;;
;;  'WBUF' 0x57425546 @0 · the slot count @16 · one word per slot @24+4i —
;;     slot 0  `_wbChunks`  the chunk TABLE ('WBCT': cap @16, chunk ptrs from
;;                          slot 0; 0 = not yet minted) or nil (0)
;;     slot 1  `_wbLen`     the live byte length, a RAW int
;;     slots 2..48          the 47 fields jit_wasm.vs reads off the mb, in
;;                          `wbuf-slot-names`' order (sorted by name); each holds
;;                          nil (0) or the slab offset its writer stored — a boxed
;;                          int, a true flag, or a 'WBMP' / 'WBST' block below
;;     slots 49..53         appended past the sorted range (see wbuf-slot-count)
;;   a chunk is 'WBCH' 0x57424348: its words @16 (2048 = 8 KiB; chunk 0 starts at 64
;;   and doubles, -wasm-buffer-slab-chunk) — byte i lives at chunk (i >> 13), byte
;;   offset (i & 8191).
;;
;; The blocks are minted with `frame-create` [tk n] and read / written with
;; the `frame-slot-int` / `frame-slot-offset` / `frame-set-slot-int` /
;; `frame-set-slot-offset` family — analyzer_scope.vs's native scope idiom
;; (`-sframe-new`), which the wasm emitter lowers to inline i32.load / i32.store
;; (jit_wasm.vs's frame arms). A byte is a read-modify-write of its word
;; (little-endian: byte k of a word is bits 8k..8k+7). A chunk is never zeroed:
;; `-wasm-buffer-slab-byte` writes every byte before it is read — a patch
;; rewrites an already-written byte, and the copy-out records len, past which
;; its last word's tail is never read.
;;
;; The record's int-keyed dict and set fields use two small block reps:
;;   'WBMP' 0x57424d50: cap @16 · n pairs at slot 0 · pair j = slots 1+2j (k), 2+2j (v)
;;   'WBST' 0x57425354: cap @16 · n at slot 0 · elements from slot 1
;;
;; `(.-_wbSlab mb)` (an h.g property read) answers true for a 'WBUF' record and
;; 0 for anything else, nil included; the store's writers write only into a
;; record. test/vs/wbuf_record_test.vs pins the `-wasm-buffer-slab-*` bodies by
;; execution.
;;
;; program-runtime.wat's byte-store block ($wbnew, $wbbyte, $wblen, $wbpatch,
;; $wbf64, $wbu8, the 'WBMP'/'WBST' helpers and the $hgwb* field reads) works
;; over the same layout; the shape table below and the WAT's are one list.
(def -WBUF-TK 0x57425546)   ;; 'WBUF' — the record
(def -WBCT-TK 0x57424354)   ;; 'WBCT' — the chunk table
(def -WBCH-TK 0x57424348)   ;; 'WBCH' — an 8 KiB chunk (2048 words)
(def -WBMP-TK 0x57424d50)   ;; 'WBMP' — an int-keyed dict
(def -WBST-TK 0x57425354)   ;; 'WBST' — an int set
(def -WBU8-TK 0x57425538)   ;; 'WBU8' — the contiguous copy-out
(def wbuf-slot-count 54)   ;; slot 49 `_selfNameOff` and slots 50..53 (the per-member memo) sit past the sorted range (program-runtime.wat's $wbnew sizes the same)
;; slots 2..48, sorted by field name — ONE list with program-runtime.wat's $hgwb* table
(def wbuf-slot-names
  ["_anodeCtorFi" "_applyArrFi" "_applyBase" "_arityType" "_boolBox" "_boxBoolFi" "_boxNilFi" "_collBase" "_constEnv" "_coreNameFi" "_defStoreFuncIdx" "_eqFuncidx" "_fnCtorFi" "_fnTableEnv" "_funcMultiMax" "_funcrefParamSlots" "_hostAbi" "_hostCallAbi" "_kernelFrame" "_mcnFi" "_mkcloFi" "_multiArity" "_multiMaxArity" "_numboxScratch" "_objmodelArmFi" "_pcFi" "_r1Fi" "_readerBase" "_readerCtorFi" "_recurCounterFrame" "_refslotNilNorm" "_scanActive" "_scanBase" "_selfFuncidx" "_selfSlot" "_slabFormFi" "_slotFnEnv" "_slotRemap" "_strFi" "_strFrame" "_symsliceFi" "_uniCall" "_uninternFi" "_wbBridgeBase" "_wbFrame" "_wcallFi" "_whpFrame" "_selfNameOff" "_w39ParamEnvFn" "_w39ParamEnv" "_w39PairsFn" "_w39Pairs"])   ;; slots 49..53 appended past the sorted 2..48 range
;; the record slot of a field name (2 + its index), or -1
(defn wasm-buffer-slot [name]
  (loop [i 0]
    (if (< i 52)                                   ;; 52 names (slots 2..53)
      (if (= (nth wbuf-slot-names i) name) (+ i 2) (recur (inc i)))
      -1)))
;; an EMPTY offset slot: the frame read hands an empty word back as nil, and a raw
;; 0 counts as empty too — every absence check here is this one
(defn -wasm-buffer-absent? [x] (or (nil? x) (= 0 x)))
(defn -wasm-buffer-zero-slots [blk n]
  (loop [i 0]
    (when (< i n)
      (frame-set-slot-int blk (int i) 0)   ;; the index form (see -wasm-buffer-slab-chunk)
      (recur (inc i))))
  blk)
;; wasm-buf-new — a fresh mb record, every slot nil (the boot driver's compile
;; arm mints one per top-level IR node; program-runtime.wat's $wbnew builds the
;; same record)
(defn wasm-buf-new []
  (-wasm-buffer-zero-slots (frame-create -WBUF-TK wbuf-slot-count) wbuf-slot-count))
;; byte k (0..3) of word w
(defn -wasm-buffer-word-byte [w k] (bit-and (bit-shift-right w (* 8 k)) 0xff))
;; word w with byte k replaced by b: clear the byte arithmetically (no bit-not),
;; then add the shifted byte, the word read back as a signed i32 by the shift pair
;; (-wasm-buffer-slab-byte's note: a byte-3 write leaves the i32 range in 64 bits)
(defn -wasm-buffer-word-put-byte [w k b]
  (let [sh (* 8 k)]
    (bit-shift-right (bit-shift-left (+ (- w (bit-and w (bit-shift-left 0xff sh))) (bit-shift-left (bit-and b 0xff) sh)) 32) 32)))
;; the chunk holding byte index i, minted on demand; the table doubled when i's
;; chunk index is past its cap (the only writer of slot 0)
(defn -wasm-buffer-slab-chunk [mb i]
  (let [ci (bit-shift-right i 13)
        t0 (frame-slot-offset mb 0)
        t1 (if (-wasm-buffer-absent? t0)
             (let [t (-wasm-buffer-zero-slots (frame-create -WBCT-TK 8) 8)]
               (frame-set-slot-offset mb 0 t)
               t)
             t0)
        cap (frame-count t1)
        t (if (>= ci cap)
            (let [ncap (loop [c cap]
                         (if (> c ci) c (recur (* c 2))))
                  nt (-wasm-buffer-zero-slots (frame-create -WBCT-TK ncap) ncap)]
              ;; every frame index below takes the form `(int x)`. Under the old marker the compiled emitter kept
              ;; this grow path's loop counter as a BOXED f64, and its frame-op index coercion reads one box kind
              ;; (INT32), so without a truncation the box ADDRESS would become the slot index — a wild copy once the
              ;; buffer passes 8 chunks; the marked form was `(bit-or (+ x 0.0) 0)`, which Clojure refuses (bit ops take
              ;; no double). In one number model the counter is a long, and `(int x)` is its i32 (type-system unit N,
              ;; UN §2.6); a raw index is unchanged by it.
              (loop [k 0]
                (when (< k cap)
                  (frame-set-slot-offset nt (int k)
                                         (frame-slot-offset t1
                                                            (int k)))
                  (recur (inc k))))
              (frame-set-slot-offset mb 0 nt)
              nt)
            t1)
        c0 (frame-slot-offset t (int ci))]
    ;; chunk 0 is minted at 64 words (256 B) and doubles while it is not whole — its words copied, the outgrown block
    ;; freed at once (vs.core/rt-wb-chunk-free: the buffer's own block, no one else holds it); every later chunk is
    ;; whole (2,048 words). program_runtime.vs $wb_chunk grows it by the same rule. MEASURED before: a tiny defn's
    ;; 444-B module took one 10,240-B block. NOT zeroed: every byte is written before it is read.
    (if (-wasm-buffer-absent? c0)
      (let [c (frame-create -WBCH-TK (if (= ci 0) 64 2048))]
        (frame-set-slot-offset t (int ci) c)
        c)
      (if (= ci 0)
        (let [n (frame-count c0)
              w (bit-shift-right i 2)]
          (if (< w n)
            c0
            (let [m0 (loop [m (* n 2)]
                       (if (> m w) m (recur (* m 2))))
                  m (if (> m0 2048) 2048 m0)
                  c (frame-create -WBCH-TK m)]
              (loop [k 0]
                (when (< k n)
                  (frame-set-slot-int c (int k)
                                      (frame-slot-int c0 (int k)))
                  (recur (inc k))))
              (frame-set-slot-offset t 0 c)
              (vs.core/rt-wb-chunk-free c0)
              c)))
        c0))))
;; the chunk holding an ALREADY-WRITTEN byte (i < len): never mints
(defn -wasm-buffer-slab-chunk-at [mb i]
  (let [t (frame-slot-offset mb 0)]
    (frame-slot-offset t (bit-shift-right i 13))))
(defn -wasm-buffer-slab-byte [mb b]
  (let [len (frame-slot-int mb 1)
        c   (-wasm-buffer-slab-chunk mb len)
        j   (bit-and len 8191)
        w   (bit-shift-right j 2)]
    ;; byte k of the word replaced by bit ops written at the store (no call): the value's static type is i32, so a
    ;; scoped emitter stores the word plain, without the custody leg (U1.1; a call to a sibling defn types as an offset).
    ;; The word is read back as a signed i32 by the shift pair `(bit-shift-right (bit-shift-left x 32) 32)`: a byte-3
    ;; write of b >= 128 over a non-negative word sets bit 31, which a 64-bit `bit-or` leaves a long past 2^31 - 1
    ;; (type-system unit N: one number model; under the old marker the 32-bit ops wrapped it, and the shift pair is
    ;; that wrap in both models — a shift by 32 is a shift by 0 in a 32-bit word)
    (let [sh (bit-shift-left (bit-and j 3) 3)
          old (frame-slot-int c w)]
      (frame-set-slot-int c w (bit-shift-right (bit-shift-left (bit-or (bit-and old (bit-xor -1 (bit-shift-left 255 sh))) (bit-shift-left (bit-and b 255) sh)) 32) 32)))
    (frame-set-slot-int mb 1 (+ len 1))
    nil))
(defn -wasm-buffer-slab-len [mb] (frame-slot-int mb 1))
(defn -wasm-buffer-slab-byte-at [mb i]
  (let [c (-wasm-buffer-slab-chunk-at mb i)
        j (bit-and i 8191)]
    (-wasm-buffer-word-byte (frame-slot-int c (bit-shift-right j 2)) (bit-and j 3))))
(defn -wasm-buffer-slab-patch [mb i b]
  (let [c (-wasm-buffer-slab-chunk-at mb i)
        j (bit-and i 8191)
        w (bit-shift-right j 2)]
    ;; byte k of the word replaced by bit ops written at the store (no call): the value's static type is i32, so a
    ;; scoped emitter stores the word plain, without the custody leg (U1.1; a call to a sibling defn types as an offset).
    ;; The word is read back as a signed i32 by the shift pair `(bit-shift-right (bit-shift-left x 32) 32)`: a byte-3
    ;; write of b >= 128 over a non-negative word sets bit 31, which a 64-bit `bit-or` leaves a long past 2^31 - 1
    ;; (type-system unit N: one number model; under the old marker the 32-bit ops wrapped it, and the shift pair is
    ;; that wrap in both models — a shift by 32 is a shift by 0 in a 32-bit word)
    (let [sh (bit-shift-left (bit-and j 3) 3)
          old (frame-slot-int c w)]
      (frame-set-slot-int c w (bit-shift-right (bit-shift-left (bit-or (bit-and old (bit-xor -1 (bit-shift-left 255 sh))) (bit-shift-left (bit-and b 255) sh)) 32) 32)))
    nil))
;; the contiguous copy-out: 'WBU8' · 1+ceil(len/4) slots @16 · slot 0 = len · the
;; bytes from slot 1 (whole words copied; the tail past len is stale, never read)
(defn -wasm-buffer-slab-u8 [mb]
  (let [len    (frame-slot-int mb 1)
        nwords (bit-shift-right (+ len 3) 2)
        out    (frame-create -WBU8-TK (+ 1 nwords))]
    (frame-set-slot-int out 0 len)
    (loop [w 0]
      (when (< w nwords)
        (let [i (* w 4)
              c (-wasm-buffer-slab-chunk-at mb i)]
          (frame-set-slot-int out (+ 1 w) (frame-slot-int c (bit-shift-right (bit-and i 8191) 2)))
          (recur (inc w)))))
    out))
;; ── the int-keyed dict / set over the record's collection slots ──────────────
(defn -wasm-buffer-map-new [pairs]
  (let [cap (+ 1 (* 2 pairs))
        m   (frame-create -WBMP-TK cap)]
    (frame-set-slot-int m 0 0)
    m))
;; pair index of key k in m (nil ⇒ none), or -1
(defn wasm-buffer-map-find [m k]
  (if (-wasm-buffer-absent? m)
    -1
    (let [n (frame-slot-int m 0)]
      (loop [j 0]
        (if (< j n)
          (if (= (frame-slot-int m (+ 1 (* 2 j))) k) j (recur (inc j)))
          -1)))))
(defn wasm-buffer-map-val [m j] (frame-slot-int m (+ 2 (* 2 j))))
;; (get m k dflt) over the rep
(defn wasm-buffer-map-get-or [m k dflt]
  (let [j (wasm-buffer-map-find m k)]
    (if (< j 0) dflt (wasm-buffer-map-val m j))))
;; (assoc (if (nil? m) {} m) k v) into record slot si: overwrite in place, else
;; append (the block doubled when full); the record slot is rewritten
(defn wasm-buffer-map-put [mb si k v]                              ;; index form on si / t: see -wasm-buffer-slab-chunk
  (let [m0 (frame-slot-offset mb (int si))
        m  (if (-wasm-buffer-absent? m0) (let [m (-wasm-buffer-map-new 4)] (frame-set-slot-offset mb (int si) m) m) m0)
        j  (wasm-buffer-map-find m k)]
    (if (>= j 0)
      (frame-set-slot-int m (+ 2 (* 2 j)) v)
      (let [n   (frame-slot-int m 0)
            cap (frame-count m)
            m2  (if (> (+ 3 (* 2 n)) cap)
                  (let [nm (-wasm-buffer-map-new (+ 1 (* 2 n)))]
                    (loop [t 0]
                      (when (<= t (* 2 n))
                        (frame-set-slot-int nm (int t) (frame-slot-int m (int t)))
                        (recur (inc t))))
                    (frame-set-slot-offset mb (int si) nm)
                    nm)
                  m)]
        (frame-set-slot-int m2 (+ 1 (* 2 n)) k)
        (frame-set-slot-int m2 (+ 2 (* 2 n)) v)
        (frame-set-slot-int m2 0 (+ n 1))))
    nil))
(defn -wasm-buffer-set-new [elems]
  (let [s (frame-create -WBST-TK (+ 1 elems))]
    (frame-set-slot-int s 0 0)
    s))
(defn wasm-buffer-set-has [s k]
  (if (-wasm-buffer-absent? s)
    false
    (let [n (frame-slot-int s 0)]
      (loop [j 0]
        (if (< j n)
          (if (= (frame-slot-int s (+ 1 j)) k) true (recur (inc j)))
          false)))))
;; (conj (if (nil? s) #{} s) k) into record slot si
(defn wasm-buffer-set-add [mb si k]                                ;; index form on si / t: see -wasm-buffer-slab-chunk
  (let [s0 (frame-slot-offset mb (int si))
        s  (if (-wasm-buffer-absent? s0) (let [s (-wasm-buffer-set-new 4)] (frame-set-slot-offset mb (int si) s) s) s0)]
    (when (not (wasm-buffer-set-has s k))
      (let [n   (frame-slot-int s 0)
            cap (frame-count s)
            s2  (if (> (+ n 2) cap)
                  (let [ns (-wasm-buffer-set-new (* 2 (+ n 1)))]
                    (loop [t 0]
                      (when (<= t n)
                        (frame-set-slot-int ns (int t) (frame-slot-int s (int t)))
                        (recur (inc t))))
                    (frame-set-slot-offset mb (int si) ns)
                    ns)
                  s)]
        (frame-set-slot-int s2 (+ 1 n) k)
        (frame-set-slot-int s2 0 (+ n 1))))
    nil))

;; the byte ops over the 'WBUF' record: the two writers store only into a
;; record and return nil; the length and the copy-out read it.
(defn wasm-buffer-put-byte [mb b]
  (when (.-_wbSlab mb) (-wasm-buffer-slab-byte mb b))
  nil)

(defn wasm-buffer-length [mb] (-wasm-buffer-slab-len mb))
;; the bytes from n on dropped (n at most the length): the length (slot 1, program_runtime.vs's `_wbLen` too) set back to n
;; and the bytes left as they are — every byte is written before it is read, the copy-out reads to the length, and the chunks
;; below the old length stay minted for the writes that follow. THE RAW INSTANCE's walk the watch noted (jit_wasm.vs
;; w5-emit-raw-body), whose forms the backend drops
(defn wasm-buffer-rewind [mb n]
  (when (.-_wbSlab mb) (frame-set-slot-int mb 1 (bit-or n 0)))
  nil)

(defn wasm-buffer-patch-byte [mb i b]
  (when (.-_wbSlab mb) (-wasm-buffer-slab-patch mb i b))
  nil)

;; the eight LE bytes of x's binary64, appended through wasm-buffer-put-byte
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

;; the bytes as ONE contiguous 'WBU8' slab block (its consumers are a receipt or
;; a WASI write)
(defn wasm-buffer-u8 [mb] (-wasm-buffer-slab-u8 mb))

;; ── value-type byte constants (wasm binary 5.3.1) ────────────────────
;; i32 0x7f · i64 0x7e · f32 0x7d · f64 0x7c. Exposed as defns so sibling
;; modules name a type, not a magic byte.
(defn ty-i32 [] 0x7f)
(defn ty-i64 [] 0x7e)
(defn ty-f32 [] 0x7d)
(defn ty-f64 [] 0x7c)

;; ══ low-level byte writers ═══════════════════════════════════════════

;; wasm-buffer-byte — one byte; returns :ok.
(defn wasm-buffer-byte [mb b]
  (wasm-buffer-put-byte mb b)
  :ok)

;; wasm-buffer-bytes — a vector of bytes, in order, one wasm-buffer-byte
;; per element (no bulk memory-copy).
(defn wasm-buffer-bytes [mb bs]
  ;; `bs` is an indexed byte carrier: `.length` gives its byte count and
  ;; aget reads each byte.
  (let [n (.-length bs)]
    (loop [i 0]
      (when (< i n)
        (wasm-buffer-put-byte mb (aget bs i))
        (recur (inc i)))))
  :ok)

;; wasm-buffer-uleb — unsigned LEB128 of a non-negative i32 (1..5 bytes).
;; 7-bit groups, low first. Unsigned shift.
(defn wasm-buffer-uleb [mb n]
  (loop [n (unsigned-bit-shift-right (bit-shift-left n 32) 32)]   ;; n's low 32 bits, unsigned (a no-op in 32 bits)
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
;; then backpatched WITHOUT shifting the buffer. The wide uni sections use it
;; to pass the single-byte backpatch's 127 B cap; the scalar frames keep the
;; 1-byte size.
(defn wasm-buffer-patch5 [mb i v]
  (wasm-buffer-patch-byte mb i       (bit-or (bit-and v 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ i 1) (bit-or (bit-and (unsigned-bit-shift-right v 7) 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ i 2) (bit-or (bit-and (unsigned-bit-shift-right v 14) 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ i 3) (bit-or (bit-and (unsigned-bit-shift-right v 21) 0x7f) 0x80))
  (wasm-buffer-patch-byte mb (+ i 4) (bit-and (unsigned-bit-shift-right v 28) 0x0f))
  :ok)

;; ── fixed-width 5-byte (non-minimal) ULEB128 — for BACKPATCHED section/body
;; sizes that may exceed 127. A single-byte size (wasm-buffer-uleb / code-end)
;; caps a section at 127 B, which truncates a large fn body. Reserve a 5-byte
;; placeholder up front (constant width ⇒ the content offset is deterministic),
;; then patch it with the padded encoding (continuation bit set on bytes 0-3).
;; V8/Node accept a non-minimal LEB128 for a u32 size, the standard backpatch
;; trick. Sections that can exceed 127 B use these; every other section keeps
;; the single-byte size.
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
;; 7-bit groups, low first. Arithmetic shift so the
;; sign propagates. Termination: positive n=0 with the payload sign bit
;; (0x40) CLEAR, or negative n=-1 with it SET. The 0x40 trap: never test
;; (bit-and b 0x40) as a truth value — compare to 0 explicitly.
(defn wasm-buffer-sleb [mb n]
  (loop [n (bit-shift-right (bit-shift-left n 32) 32)]   ;; n as a signed i32 (the word an i32.const holds; a no-op in 32 bits)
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

;; i32.const N (opcode 0x41 + SLEB payload) — the IRLiteral{INT} encoding.
(defn i32-const [mb n]
  (wasm-buffer-put-byte mb 0x41)
  (wasm-buffer-sleb mb n)
  :ok)

;; f64.const X (opcode 0x44 + 8 LE bytes). The double→bytes encode is
;; wasm-buffer-put-f64's arithmetic IEEE-754 split (no DataView). Used by
;; the unboxed-f64 numeric path.
(defn f64-const [mb x]
  (wasm-buffer-put-byte mb 0x44)
  (wasm-buffer-put-f64 mb x)
  :ok)

;; ══ binary operators — per-type, opcode-byte direct ══════════════════
;; The op byte is the wasm opcode itself. REGION calls (jit_wasm.vs)
;; maps intrinsic fn-ids → these; this file only exposes the bytes.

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
(defn i32-ge-u [mb] (wasm-buffer-put-byte mb 0x4f) :ok)   ;; unsigned >= (slab handle bounds-guard: off >= memory.size*65536)
(defn i32-lt-u [mb] (wasm-buffer-put-byte mb 0x49) :ok)   ;; unsigned < — the object-model vec bounds-guard `idx <u cnt` is TRUE iff 0<=idx<cnt (a negative idx as unsigned is huge ≥ cnt), so it folds the `idx<0 || idx>=c` OOB test into ONE compare

;; f64 (arithmetic 0xa0.. + compares 0x61..)
(defn f64-add [mb] (wasm-buffer-put-byte mb 0xa0) :ok)
(defn f64-sub [mb] (wasm-buffer-put-byte mb 0xa1) :ok)
(defn f64-mul [mb] (wasm-buffer-put-byte mb 0xa2) :ok)
(defn f64-div [mb] (wasm-buffer-put-byte mb 0xa3) :ok)
(defn f64-eq  [mb] (wasm-buffer-put-byte mb 0x61) :ok)
(defn f64-lt  [mb] (wasm-buffer-put-byte mb 0x63) :ok)
(defn f64-gt  [mb] (wasm-buffer-put-byte mb 0x64) :ok)
(defn f64-le  [mb] (wasm-buffer-put-byte mb 0x65) :ok)
(defn f64-ge  [mb] (wasm-buffer-put-byte mb 0x66) :ok)

;; ── typed-surface extension (numeric typing & unboxed ABI) ────────────
;; The per-type opcodes the monomorphic-numeric emit path (wasm_numtype.vs)
;; needs beyond the base const/binop/compare set: int↔float conversion
;; (if-join widening + the boundary narrow), f64.ne (truthiness + it
;; completes the f64 compare set), and the i32 bitwise family — sound in the
;; i32 domain, since bitwise operators coerce their operands via ToInt32, so
;; i32.* gives the same bits.

;; f64.convert_i32_s (0xb7) — widen a signed i32 to f64. THE if-join
;; coercion: when one arm is :int32 and the join widens to :float64/:mixed,
;; the int arm is converted so both arms leave an f64 on the stack. Also
;; the int→float operand coercion inside a mixed-operand f64 binop.
(defn f64-convert-i32-s [mb] (wasm-buffer-put-byte mb 0xb7) :ok)
;; f64.convert_i32_u (0xb8) — unsigned widen (completeness).
(defn f64-convert-i32-u [mb] (wasm-buffer-put-byte mb 0xb8) :ok)
;; i32.trunc_f64_s (0xaa) — narrow f64→i32, truncating toward zero. LOSSY;
;; the boundary-narrow primitive for integer coercion (int/long).
;; NOT used in the numeric value path (an f64 if-test's
;; truthiness uses f64.ne against 0.0, never a truncation).
(defn i32-trunc-f64-s [mb] (wasm-buffer-put-byte mb 0xaa) :ok)

;; f64.ne (0x62) — completes the f64 compare set (with f64-eq 0x61).
;; Used for f64 truthiness: (x ≠ 0.0) → i32 0/1.
(defn f64-ne [mb] (wasm-buffer-put-byte mb 0x62) :ok)

;; i32 bitwise — opcodes 0x71..0x76 (and, or, xor, shl, shr_s, shr_u).
(defn i32-and   [mb] (wasm-buffer-put-byte mb 0x71) :ok)
(defn i32-or    [mb] (wasm-buffer-put-byte mb 0x72) :ok)
(defn i32-xor   [mb] (wasm-buffer-put-byte mb 0x73) :ok)
;; i32.const for an integer that is NOT a leaf address. The link step finds a program's leaf constants by scanning
;; its code (boot.wat $lk_leafp: an `i32.const` of an 8-aligned value from 65536 up, below the heap bound, whose
;; target block carries the string-leaf header) — a test over the EMITTING process's heap, so an integer that
;; happens to equal a string block's address there is taken for a leaf and relocated — a typekey such as
;; 0x4E4D4150 ('NMAP') can address a string in one build and nothing in the next, so the linked code would differ
;; between builds. Every leaf-like non-leaf constant is an integer literal or the emitter's own constant (65536
;; most often); such a value is emitted here as (v|1) xor 1 — the same i32, and neither operand is leaf-like (odd;
;; below 65536). The integer-literal emitters and the emitter's 65536 guards call this.
(defn i32-const-int [mb n]
  (if (and (>= n 65536) (< n 2147483648) (= (bit-and n 7) 0))
    (do (i32-const mb (bit-or n 1)) (i32-const mb 1) (i32-xor mb) :ok)
    (i32-const mb n)))
(defn i32-shl   [mb] (wasm-buffer-put-byte mb 0x74) :ok)
(defn i32-shr-s [mb] (wasm-buffer-put-byte mb 0x75) :ok)
(defn i32-shr-u [mb] (wasm-buffer-put-byte mb 0x76) :ok)

;; ── memory loads + size (native slab-block reads) ───────────────────────
;; A frame that imports env.memory can read a slab block's fields directly. The eve
;; block layout puts the type-CID's first word at +0; a STRING_LEAF its i32 length
;; at +16 and UTF-8 payload at +24 (src/vs/kernel/wasm/string.vs), the offsets the
;; reader-symbol? native arm reads (proven by execution). i32.load/i32.load8_u take
;; a memarg (align uleb, offset uleb); memory.size (0x3f 0x00) → page count, for the
;; out-of-slab handle guard. Additive (new fns, no caller-byte change, like i32-eq).
;;
(defn i32-load [mb align offset]
  (wasm-buffer-put-byte mb 0x28) (wasm-buffer-uleb mb align) (wasm-buffer-uleb mb offset) :ok)
(defn i32-load8-u [mb align offset]
  (wasm-buffer-put-byte mb 0x2d) (wasm-buffer-uleb mb align) (wasm-buffer-uleb mb offset) :ok)
(defn memory-size [mb]
  (wasm-buffer-put-byte mb 0x3f) (wasm-buffer-put-byte mb 0x00) :ok)

;; emit an op given a raw opcode byte (table-driven intrinsic lowering)
(defn binop [mb op-byte] (wasm-buffer-put-byte mb op-byte) :ok)

;; ══ control flow ═════════════════════════════════════════════════════
;; if needs a block result type (0x04 + result-type byte).
(defn if-result [mb ty]  (wasm-buffer-put-byte mb 0x04) (wasm-buffer-put-byte mb ty) :ok)
(defn if-result-i32 [mb] (if-result mb 0x7f))
(defn if-result-f64 [mb] (if-result mb 0x7c))
(defn wasm-buffer-else [mb] (wasm-buffer-put-byte mb 0x05) :ok)
(defn wasm-buffer-end  [mb] (wasm-buffer-put-byte mb 0x0b) :ok)
(defn wasm-buffer-drop [mb] (wasm-buffer-put-byte mb 0x1a) :ok)

;; ── block / loop / branch (the scan-loop substrate) ──────────────────────
;; The structured-control primitives a slab scan loop needs — promoted into the
;; builder from the raw `wasm-buffer-byte` calls scattered in jit_wasm.vs
;; (w5-loop-open's 0x03, w5-br's 0x0c, w5-emit-apply-fold's inline 0x02 block +
;; 0x0d br_if). block/loop take a BLOCKTYPE byte just like if-result: 0x40 is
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

;; i32.div_u (0x6e) — unsigned division. The align-up arm emits this as a raw
;; byte; a named writer for the scan-loop / arithmetic surface.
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
;; This frame is import-free; imports and the shared funcref table are
;; framed by the import-bearing / multi-func primitives below.

;; \0asm + version 1 (the module header).
(defn header [mb]
  (wasm-buffer-bytes mb [0x00 0x61 0x73 0x6d 0x01 0x00 0x00 0x00]))

;; ══ THE LAZY DEF ROOT's `$meta` (type-system unit N, the lazy def-metadata builder) ══
;; A def root whose metadata the analyzer printed (analyzer.vs lazy-meta-text; the coordinator's yes, 2026-12-12
;; 7:02 AM ET: "The metadata is a leaf in the def's own module, read when asked: in band, no side record") answers it
;; from its own module: one more function, `$meta () -> i32`, exported, whose body is `i32.const <the text's
;; STRING_LEAF>` — a literal, which the records make the leaf's import as they make every literal's. runtime_abi.vs
;; def-module-for arms it for the buffer it frames (meta-arm!) and closes it (meta-finish!). Armed, the writers add
;; $meta's entries to the sections they write: a () -> i32 type where the frame declares none (type-section-many), its
;; function (func-section-one, func-section-many), its export (export-func-at, export-clo-entry; runtime_abi.vs
;; invoke-export-section and vs.wasm.encode's writer through meta-export-bytes); and meta-finish! appends its body as
;; the code section's last. Every vs.pos mark is an absolute byte offset in the module, recorded while the code is
;; written, so a body after the last moves none. A writer not armed for its buffer writes what it wrote before, byte for
;; byte. The state is one atom keyed by the buffer: compile time is single-threaded (analyzer.vs def-meta-kind's reason),
;; and a buffer other than the armed one — a closure's, a retried frame's fresh one — is not armed
(def meta-pending (atom nil))   ;; [mb leaf void-typeidx func? export?] while def-module-for frames mb, else nil
(defn meta-armed [mb]
  (let [p @meta-pending] (if (nil? p) nil (if (identical? (nth p 0) mb) p nil))))
(defn meta-arm! [mb leaf] (reset! meta-pending [mb leaf 0 false false]) nil)
(defn meta-disarm! [] (reset! meta-pending nil) nil)
(defn meta-set! [i v] (let [p @meta-pending] (when (not (nil? p)) (reset! meta-pending (assoc p i v)))) nil)
;; the LEB128 at byte i of the buffer: [its value, the index after it]
(defn -meta-uleb-at [mb i]
  (loop [i i v 0 sh 0]
    (let [b (-wasm-buffer-slab-byte-at mb i)
          v2 (bit-or v (bit-shift-left (bit-and b 0x7f) sh))]
      (if (= (bit-and b 0x80) 0) [v2 (+ i 1)] (recur (+ i 1) v2 (+ sh 7))))))
(defn -meta-after-name [mb i] (let [r (-meta-uleb-at mb i)] (+ (nth r 1) (nth r 0))))
(defn -meta-after-limits [mb i]
  (let [r (-meta-uleb-at mb (+ i 1))]
    (if (= (bit-and (-wasm-buffer-slab-byte-at mb i) 1) 0) (nth r 1) (nth (-meta-uleb-at mb (nth r 1)) 1))))
(defn -meta-func-imports [mb i n]   ;; the func imports among the import section's n entries from byte i
  (loop [k 0 i i c 0]
    (if (< k n)
      (let [j (-meta-after-name mb (-meta-after-name mb i))
            kind (-wasm-buffer-slab-byte-at mb j)]
        (cond (= kind 0) (recur (+ k 1) (nth (-meta-uleb-at mb (+ j 1)) 1) (+ c 1))
              (= kind 1) (recur (+ k 1) (-meta-after-limits mb (+ j 2)) c)   ;; table: its reftype, its limits
              (= kind 2) (recur (+ k 1) (-meta-after-limits mb (+ j 1)) c)   ;; memory: its limits
              :else (recur (+ k 1) (+ j 3) c)))                             ;; global: its type, its mutability
      c)))
;; $meta's function index, read from the sections written so far: the func imports, then the defined functions, of
;; which $meta is the last
(defn meta-funcidx [mb]
  (let [len (wasm-buffer-length mb)]
    (loop [i 8 fi 0 nd 0]
      (if (< i len)
        (let [r (-meta-uleb-at mb (+ i 1))
              c (nth r 1)
              id (-wasm-buffer-slab-byte-at mb i)]
          (cond (= id 2) (let [n (-meta-uleb-at mb c)] (recur (+ c (nth r 0)) (-meta-func-imports mb (nth n 1) (nth n 0)) nd))
                (= id 3) (recur (+ c (nth r 0)) fi (nth (-meta-uleb-at mb c) 0))
                :else (recur (+ c (nth r 0)) fi nd)))
        (- (+ fi nd) 1)))))
;; the export entry "$meta" an armed writer appends (8 bytes: name length, "$meta", kind func, the index), else nil; an
;; index past 127 is not armed, and meta-finish! refuses the module
(defn meta-export-bytes [mb]
  (if (nil? (meta-armed mb))
    nil
    (let [fi (meta-funcidx mb)]
      (if (> fi 127)
        nil
        (do (meta-set! 4 true)
            [0x05 0x24 0x6d 0x65 0x74 0x61 0x00 fi])))))
;; xs (a vector, or a DSL list: vs.wasm.encode passes one) with x last, as a vector
(defn meta-append [xs x]
  (let [n (count xs)] (loop [i 0 v []] (if (< i n) (recur (+ i 1) (conj v (nth xs i))) (conj v x)))))
(defn meta-typeidx [mb] (let [p (meta-armed mb)] (if (nil? p) -1 (nth p 2))))
(defn meta-func-noted! [mb] (when (meta-armed mb) (meta-set! 3 true)) nil)
;; the functypes an armed type-section-many writes: a () -> i32 found (its index noted) or appended
(defn meta-functypes [mb functypes]
  (if (nil? (meta-armed mb))
    functypes
    (let [n (count functypes)
          k (loop [i 0] (if (< i n)
                          (let [ft (nth functypes i)]
                            (if (and (= (count (nth ft 0)) 0) (= (count (nth ft 1)) 1) (= (nth (nth ft 1) 0) 0x7f))
                              i
                              (recur (+ i 1))))
                          -1))]
      (if (>= k 0)
        (do (meta-set! 2 k) functypes)
        (do (meta-set! 2 n) (meta-append functypes [[] [0x7f]]))))))
;; close the armed buffer: append $meta's body as the code section's last — its size, no locals, `i32.const <leaf>`,
;; `end` — then the section's function count and size re-patched in their own widths (one byte, or the 5-byte LEB
;; code-begin reserves). :ok, or why not: the caller refuses the module, since its def took no eager statement
(defn meta-finish! [mb]
  (let [p (meta-armed mb)]
    (meta-disarm!)
    (cond
      (nil? p) :ok
      (not (and (nth p 3) (nth p 4))) :meta-unframed   ;; a writer that does not know $meta framed this module
      :else
        (let [len (wasm-buffer-length mb)
              cs (loop [i 8 last -1]
                   (if (< i len)
                     (let [r (-meta-uleb-at mb (+ i 1))] (recur (+ (nth r 1) (nth r 0)) i))
                     (if (= i len) last -1)))]
          (if (or (< cs 0) (not (= (-wasm-buffer-slab-byte-at mb cs) 0x0a)))
            :meta-no-code-last
            (let [r (-meta-uleb-at mb (+ cs 1))
                  szpos (+ cs 1)
                  cstart (nth r 1)
                  szw (- cstart szpos)
                  cnt (-wasm-buffer-slab-byte-at mb cstart)]
              (if (or (> cnt 126) (not (or (= szw 1) (= szw 5))))
                :meta-code-shape
                (let [bpos (wasm-buffer-length mb)]
                  (wasm-buffer-byte mb 0x00)   ;; the body's size, patched below
                  (wasm-buffer-byte mb 0x00)   ;; no locals
                  (i32-const mb (nth p 1))
                  (wasm-buffer-byte mb 0x0b)
                  (wasm-buffer-patch-byte mb bpos (- (- (wasm-buffer-length mb) bpos) 1))
                  (wasm-buffer-patch-byte mb cstart (+ cnt 1))
                  (let [sz (- (wasm-buffer-length mb) cstart)]
                    (if (= szw 5)
                      (do (patch-uleb5 mb szpos sz) :ok)
                      (if (> sz 127) :meta-code-overflow (do (wasm-buffer-patch-byte mb szpos sz) :ok))))))))))))

;; type section with ONE functype params→result. params = vec of
;; type-bytes; result = a single type-byte. Single-byte section size
;; (params + result must stay under 128 bytes).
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
;; param-vector argument. For result-type 0x7f this is the ()→i32
;; type section. content =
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

;; function section: one entry → type idx 0.
(defn func-section-one [mb]
  (if (nil? (meta-armed mb))
    (wasm-buffer-bytes mb [0x03 0x02 0x01 0x00])
    (do (meta-func-noted! mb) (wasm-buffer-bytes mb [0x03 0x03 0x02 0x00 (meta-typeidx mb)]))))   ;; armed: $meta after $entry

;; export section: func 0 as "$entry" (6 bytes: $ e n t r y).
;; content = vec(1) namelen(6) name(6) kind(0) idx(0) = 10 bytes (0x0a).
(defn export-section-entry [mb]
  (wasm-buffer-bytes mb [0x07 0x0a 0x01 0x06 0x24 0x65 0x6e 0x74 0x72 0x79 0x00 0x00]))

;; wasm-buffer-fixed5 — reserve 5 placeholder bytes for a later fixed-width LEB128
;; backpatch. Emitted as five 0x00 so the slot is len()-stable; code-end /
;; func-body-end overwrite all five via patch-fixed5. (This lifts the
;; single-byte 127 cap: V8 accepts a non-minimal fixed-width 5-byte LEB for
;; the section-size / body-size fields — verified by execution — so a size up
;; to 2^31-1 fits with no byte-shifting.)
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
;; The fixed-width 5-byte LEB replaces a single-byte backpatch (which would
;; cap body/section at 127) so bodies up to 2^31-1 emit (V8 accepts the
;; non-minimal encoding).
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
;; Both sizes are written as FIXED-WIDTH 5-byte LEB128 into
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

;; finish — the accumulated bytes as one contiguous 'WBU8' slab block (wasm-buffer-u8).
(defn finish [mb]
  (wasm-buffer-u8 mb))

;; ══ import-bearing / multi-func / elem framing ════════════════════════════
;; The single-func import-FREE framing above serves the scalar regions
;; (leaves, calls, control, numbers). These primitives
;; frame modules that (a) import the kernel namespaces (collections: a JIT
;; module calls vec_create/vec_conj_off/box_i32 over the shared env.memory) or
;; (b) declare multiple funcs + register them in the shared funcref table
;; (closures). Section sizes are single-byte (the 127 B cap; the wide
;; frames use the 5-byte variants instead); callers keep each section < 128 B
;; (short import field-names) and receive :overflow if a size exceeds the cap,
;; never a corrupt module.
;;

;; wasm-buffer-name — a wasm name: [len:uleb][utf8 bytes]. `bytes` is a byte-vector
;; the caller has already UTF-8 encoded.
(defn wasm-buffer-name [mb bytes]
  (wasm-buffer-uleb mb (count bytes))
  (wasm-buffer-bytes mb bytes)
  :ok)

;; type-section-many — a type section with N functypes. `functypes` is a vec of
;; [param-type-bytes result-type-bytes] (each a byte-vector). ORDER MATTERS: a
;; func/import references a type by index, so put ()→i32 (the $entry type) FIRST
;; — then func-section-one (typeidx 0) still frames a single $entry. Returns :ok
;; or :overflow (content ≥ 128 B).
(defn type-section-many [mb functypes0]
  (let [functypes (meta-functypes mb functypes0)   ;; armed: $meta's () -> i32, found or appended
        nt (count functypes)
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
;; 5-byte ULEB128 placeholder. The wext and wxc frames use it; every other
;; frame keeps the single-byte size.
(defn import-section-begin-wide [mb nimports]
  (wasm-buffer-byte mb 0x02)
  (let [size-pos (wasm-buffer-length mb)]
    (wasm-buffer-uleb5-ph mb)
    (let [content-start (wasm-buffer-length mb)]
      (wasm-buffer-uleb mb nimports)
      [size-pos content-start])))
(defn import-section-end-wide [mb positions]
  (patch-uleb5 mb (nth positions 0) (- (wasm-buffer-length mb) (nth positions 1))) :ok)

;; a SHARED memory import matching the kernel slab (runtime.vs:56 / design §2:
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
;; limits (flags 0x00, min only) — the host Table sizes itself.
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
;; validates (same as the wide code section). Uni-only; scalar frames use
;; import-section-begin/end's 1-byte size.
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
(defn func-section-many [mb typeidxs0]
  (let [typeidxs (if (nil? (meta-armed mb)) typeidxs0 (do (meta-func-noted! mb) (meta-append typeidxs0 (meta-typeidx mb))))   ;; armed: $meta last
        n       (count typeidxs)
        ;; content = count-uleb + Σ typeidx-uleb. The frames' typeidxs are ≤ 8 (1 byte
        ;; each), so content = uleb-size(n) + n; n ≤ 126 fits a 1-byte size.
        content (+ (uleb-size n) n)]
    (wasm-buffer-byte mb 0x03)                            ;; section id: function
    (if (<= content 127)
      (do (wasm-buffer-byte mb content)                   ;; 1-byte size
          (wasm-buffer-uleb mb n)
          (loop [i 0] (when (< i n) (wasm-buffer-uleb mb (nth typeidxs i)) (recur (inc i))))
          :ok)
      ;; WIDE: more than 126 funcs need a 5-byte size — the same
      ;; non-minimal-LEB reserve+backpatch the import/code sections use.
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
    (let [mx (meta-export-bytes mb)]   ;; armed: "$meta" after "$entry" (content 18, 2 exports)
      (wasm-buffer-byte mb 0x07)                          ;; section id: export
      (wasm-buffer-byte mb (if mx 18 0x0a))               ;; content size = 10
      (wasm-buffer-byte mb (if mx 2 0x01))                ;; 1 export
      (wasm-buffer-byte mb 0x06)                          ;; namelen = 6
      (wasm-buffer-bytes mb [0x24 0x65 0x6e 0x74 0x72 0x79])  ;; "$entry"
      (wasm-buffer-byte mb 0x00)                          ;; export kind: func
      (wasm-buffer-byte mb funcidx)                       ;; func index (< 128 ⇒ 1 byte)
      (when mx (wasm-buffer-bytes mb mx))
      :ok)))

;; export TWO funcs: "$clo" (the closure body) at clo-fi + "$entry" at entry-fi.
;; Used by wretclo-module-for (a fn that RETURNS a closure value): the caller
;; invokes $entry to get the captured env, then applies $clo over it.
;; content = count(1) + ["$clo"=namelen1+4+kind1+idx1=7] + ["$entry"=1+6+1+1=9] = 17.
(defn export-clo-entry [mb clo-fi entry-fi]
  (if (or (> clo-fi 127) (> entry-fi 127))
    :overflow
    (let [mx (meta-export-bytes mb)]   ;; armed: "$meta" last (content 25, 3 exports)
      (wasm-buffer-byte mb 0x07)                          ;; section id: export
      (wasm-buffer-byte mb (if mx 25 17))                 ;; content size
      (wasm-buffer-byte mb (if mx 3 0x02))                ;; 2 exports
      (wasm-buffer-byte mb 0x04)                          ;; namelen = 4
      (wasm-buffer-bytes mb [0x24 0x63 0x6c 0x6f])        ;; "$clo"
      (wasm-buffer-byte mb 0x00) (wasm-buffer-byte mb clo-fi)      ;; func clo-fi
      (wasm-buffer-byte mb 0x06)                          ;; namelen = 6
      (wasm-buffer-bytes mb [0x24 0x65 0x6e 0x74 0x72 0x79])  ;; "$entry"
      (wasm-buffer-byte mb 0x00) (wasm-buffer-byte mb entry-fi)    ;; func entry-fi
      (when mx (wasm-buffer-bytes mb mx))
      :ok)))

;; uleb-size — how many bytes the unsigned-LEB128 encoding of n occupies (n≥0).
(defn uleb-size [n]
  (loop [n n c 1]
    (if (= (unsigned-bit-shift-right n 7) 0)
      c
      (recur (unsigned-bit-shift-right n 7) (inc c)))))

;; ── multi-func code section (closures) — begin / per-body / end ──
;; Generalizes code-begin/code-end (which frame exactly one func body) to N
;; bodies: code-section-begin opens the section with the func count, then per
;; func func-body-begin/func-body-end frames one body, then code-section-end
;; backpatches the section size. All sizes single-byte (127 B cap; :overflow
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
;; from offset `base` (i32.const base). For the closure-table registration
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
;; content is the fixed 4 bytes [01 70 00 <min>]. With import-table it gives
;; both funcref reps: an imported shared table, or a module-local one for a
;; hostless module; the closure ABI's call_indirect dispatch uses either.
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
