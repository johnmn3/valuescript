(ns vs.base.atom
  "vs.base.atom (was vs.eve-disk; the base: a program names vs.atom, the facade over eve.atom that keeps these names —
   John's layering, INSPECT-SIMULATOR-PLAN U1 L2) — a ValueScript participant in eve's cross-process disk atoms (github.com/SeniorCareMarket/eve,
   src/eve/atom.cljc): the files {base}.root .rmap .slab0-.slab5 (+ .slabN.bm, .slabN.desc-count/-flags/-pointer) .slab6 that eve's JVM, Babashka and
   Node runtimes map and CAS. Everything here is the eve protocol written byte for byte against the mapped pages
   (vs.mmap): the .root worker registry and epochs, the per-class bitmap allocator with lazy growth, the coalescing
   class-6 allocator, the EVE scalar encoding, the HAMT map and set, the vector trie, the linked list, the atom slot
   table and its registry, and swap!'s CAS loop with epoch-gated retirement. Every write to the domain is counted
   into ROOT_INFLIGHT and yields to a lock-only host's ROOT_HOLD (eve doc/unification/FORMAT-DECISIONS.md §1), so bb
   shares a domain with this participant. It runs under vs-eve-host only.

     (join! base)              the domain at host path `base` (created when its .root does not exist) — a domain
     (close! d)                the worker slot released, the zero queue flushed where no reader is pinned
     (named-atom d name)       the atom named \"ns/name\" (the registry at slot 0), created holding nil when absent — a
                               block of the slab (FORMAT-DECISIONS §13); a name an older domain gave a slot reads as its slot
     (new-atom d v)            an anonymous atom holding v (a block no name holds; kept as long as its domain)
     (value a)                 the atom's value, read whole under a pinned epoch (a fresh VS value)
     (get-in* a path)          the value at `path` of a map-rooted atom, reading only that path
     (reset-value! a v)        the value replaced by v (a fresh tree; the old one let go)
     (update! a f & args)      (apply f old args) written as a fresh tree — swap! for any f
     (update-in! a path f & args)  swap! by path copy: only the nodes on the path are rewritten (eve's own assoc)
     (assoc-in! a path v)      (dissoc-in! a path)
     (edit! a f)               several path edits in one CAS: f takes and answers an editor
                               ((e-update-in e path f & args) (e-assoc-in e path v) (e-dissoc-in e path)
                               (e-get-in e path))

   Values: nil, booleans, Longs (INT32 / INT64), Doubles (FLOAT64), strings, keywords, symbols, maps, vectors, sets
   and lists, nested to any depth — what eve's JVM writer writes (mem.cljc value->eve-bytes / value+sio->eve-bytes).
   A Double that is integral is written FLOAT64 (VS keeps the class); a Node writer writes it INT32 (JS cannot tell).
   Instants, UUIDs and chars travel as themselves (0x0E, 0x0B, 0x14 [utf16:u16LE]); a collection that is a map key or
   a set element travels flat (0xED/0xEE/0xEF), a flat set's elements and a flat map's entries in canonical byte
   order — every eve host's format (FORMAT-DECISIONS.md §2-§4), pinned by eve's own fixtures
   (test/vs/eve_disk_test.vs). The numbers past a fixed width travel as eve's §8 writes them (eve.codec
   bigint->eve-bytes / ratio->eve-bytes / bigdec->eve-bytes): an integer by its magnitude — a BigInt in the long range
   is INT32 / INT64, past it BIGINT 0x16 [len:u32][two's complement, big-endian, minimal] — a Ratio 0x17 [len][numerator]
   [len][denominator], a BigDecimal 0x18 [scale:i32][len][unscaled], canonical (trailing zeros stripped down to scale
   0). A binary (B1) travels as eve's one bytes scalar 0x28 [len varint][bytes] — a byte[] on eve's JVM, a Uint8Array
   on its JS hosts — both ways. An atom (FORMAT-DECISIONS §13) travels as its block's reference 0x21 [block:i32] and
   reads back as its handle {:domain d :slot loc} — never its value; it is stored only in its own domain, never a slot
   atom, never as a key or a set element, and inside a collection only where eve.tally counts the reference
   (counts-atom-refs?). Typed arrays and objs (0x1C-0x1E) refuse loudly, and so does every value eve's format has no
   tag for.

   Reclamation is eve's own code, read as-is (eve's src/eve/tally.cljc, eve.deftype-proto.alloc — VS resolves eve's
   roots, scripts/vs-wasm-leg eve_vs_roots): the count of how many use each block, on its descriptor row, the same
   rows every eve process counts on. The domain's slabs are also an eve slab context over the same mapped files
   (alloc/make-jvm-slab-ctx over their addresses), so eve.tally reads, counts and frees through eve's allocator. A
   swap's slot holds the new root before its CAS (eve.tally/hold-root!); a won CAS lets the old root go, a lost one
   its own new root, and frees at once what the attempt allocated that no holder took (free-unheld!); a block at 0
   waits on this participant's zero queue until no ACTIVE, non-stale worker slot is pinned at or below its epoch
   (eve.tally/flush!). A value an eve process shares between atoms is freed only when its last holder lets it go,
   whichever participant drops it."
  (:require [System :as System] [Thread :as Thread] [vs.base.region :as vm]
            [eve.int32 :as i32]
            [eve.jlog :as jlog]
            [eve.tally :as tally]
            [eve.deftype-proto.alloc :as alloc]
            [eve.slab-io :as slab])
  (:refer-clojure :exclude [aset]))

;; ── layout constants (eve deftype_proto/data.cljc, alloc.cljc, coalesc.cljc, atom.cljc) ──────────────────────

(def ^:private SIZES [32 64 128 256 512 1024])
(def ^:private INIT_CAPS [65536 65536 32768 32768 16384 16384])
(def ^:private SLAB_MAGIC 1397506370)        ;; 0x534C4142 'SLAB'
(def ^:private HDR_TOTAL 8)
(def ^:private HDR_FREE 12)
(def ^:private HDR_CURSOR 16)
(def ^:private HDR_BITMAP_OFF 24)
(def ^:private HDR_DATA_OFF 28)
(def ^:private C6_DATA_SIZE 32)               ;; i64
(def ^:private C6_MAX_DESC 16384)
(def ^:private C6_INIT_DATA 65536)
(def ^:private C6_MAX_DATA 4503599627370496)  ;; 4 PiB
;; THE DESCRIPTOR COLUMNS (2026-10-25, coalesc.cljc's layout): the D_* are field ids, not byte offsets —
;; a field's entry sits at dt + C6_MAX_DESC * (column prefix) + i * (column width) + sub-offset.
;; Columns: STATUS(4) GEOM(8: OFF +0, CAP +4) LEN(4) LOCK(4) RES(4) RES2(4) = 28 B of columns per descriptor.
(def ^:private DESC_COL_BYTES 28)
(def ^:private D_STATUS 0)
(def ^:private D_OFF 1)
(def ^:private D_CAP 2)
(def ^:private D_LEN 3)
(def ^:private D_LOCK 4)
(def ^:private D_RES 5)
(def ^:private D_RES2 6)

(def ^:private ROOT_MAGIC_V2 1380929365)      ;; 0x524F4F55
(def ^:private ROOT_EPOCH 8)
(def ^:private ROOT_BYTES 8320)
(def ^:private RMAP_BYTES 262144)
(def ^:private WORKERS_START 64)
(def ^:private WORKER_SIZE 24)
(def ^:private MAX_WORKERS 256)
(def ^:private ATOM_TABLE_HDR 6208)
(def ^:private ATOM_TABLE 6272)
(def ^:private MAX_ATOMS 256)                  ;; the slots the .root header holds: the INITIAL capacity (FORMAT-DECISIONS §12)
(def ^:private ROOT_SLOT_CAP 20)               ;; root word 20: the slot capacity, grown by CAS (256 in every domain written before)
(def ^:private ROOT_SLOT_HINT 36)              ;; root word 36: the next-free slot hint (a claim starts there; 0 reads as 1)
(def ^:private HEARTBEAT_MS 30000)
(def ^:private ROOT_HOLD 24)                  ;; FORMAT-DECISIONS.md §1: the exclusive-hold words (zero before)
(def ^:private ROOT_INFLIGHT 28)
(def ^:private HOLD_JOINING 257)              ;; a lock-only joiner's hold before it has a slot (MAX_WORKERS + 1)
(def ^:private HOLD_RECOVERING 258)           ;; a joiner's recovery hold (eve.atom HOLD_RECOVERING, MAX_WORKERS + 2): no slot

(def ^:private NIL -1)
(def ^:private CLAIMED -2)
(def ^:private BLOCK_MASK 536870911)          ;; 2^29 - 1

;; FORMAT-DECISIONS §13 (2026-12-02): an atom is a block. One class-0 (32-byte) block of the domain's slab: +0 the i32
;; 0x00000021 (the kind byte 0x21, bytes 1-3 zero), +4 the root pointer (the CAS word a slot's first word is; NIL an atom
;; holding nil), +8 the FNV-1a hash of its name (0 anonymous), +12..+31 written 0. A value references one as
;; [0xEE 0xDB 0x21][block:i32LE], the tag the block's own kind byte; eve.atom's create-block-atom! / ptr-cell.
(def ^:private ATOM_KIND 33)                  ;; 0x21
(def ^:private ATOM_BLOCK_BYTES 32)
(def ^:private ATOM_BLOCK_PTR 4)
(def ^:private ATOM_BLOCK_HASH 8)

(def ^:private FLUSH_INTERVAL_MS 50)
(def ^:private FLUSH_QUEUE_THRESHOLD 64)
(def ^:private MAX_SWAP_RETRIES 1000)

;; ── 32-bit arithmetic, as eve's portable helpers compute it (hamt_util.cljc) ─────────────────────────────────
;; The bit operations here are 64-bit (Clojure's), so every 32-bit step says so: s32 is the signed int32 an i32 word
;; holds, ushr32 is >>> on the 32-bit pattern. Hashes, bitmaps and slab offsets are kept as signed int32s, the values
;; mmap/i32 reads back and the ones the eve formats pin.

(defn- s32
  "x's low 32 bits as a signed int32."
  [x]
  (let [m (bit-and x 0xffffffff)] (if (>= m 2147483648) (- m 4294967296) m)))

(defn- ushr32
  "x's 32-bit pattern shifted right n bits, zero-filled (>>> of an int32)."
  [x n]
  (unsigned-bit-shift-right (bit-and x 0xffffffff) n))

(defn imul
  "Math.imul: the low 32 bits of a * b, signed."
  [a b]
  (let [ah (bit-and (unsigned-bit-shift-right a 16) 65535)
        al (bit-and a 65535)
        bh (bit-and (unsigned-bit-shift-right b 16) 65535)
        bl (bit-and b 65535)]
    (s32 (+ (* al bl) (bit-shift-left (+ (* ah bl) (* al bh)) 16)))))

(defn- rotl [x r] (s32 (bit-or (bit-shift-left x r) (ushr32 x (- 32 r)))))

(defn- mix-k [k] (imul (rotl (imul k -862048943) 15) 461845907))   ;; 0xcc9e2d51 0x1b873593

(defn- mm3-blocks [a n]
  (let [nb (unsigned-bit-shift-right n 2)]
    (loop [i 0 h 0]
      (if (< i nb)
        (let [h1 (bit-xor h (mix-k (mmap/i32 (+ a (* i 4)))))]
          (recur (inc i) (s32 (+ (imul (rotl h1 13) 5) -430675100))))   ;; 0xe6546b64
        h))))

(defn- mm3-tail [a n]
  (let [t (+ a (* 4 (unsigned-bit-shift-right n 2)))
        r (bit-and n 3)]
    (cond (= r 3) (bit-or (mmap/u8 t) (bit-shift-left (mmap/u8 (+ t 1)) 8) (bit-shift-left (mmap/u8 (+ t 2)) 16))
          (= r 2) (bit-or (mmap/u8 t) (bit-shift-left (mmap/u8 (+ t 1)) 8))
          (= r 1) (mmap/u8 t)
          :else 0)))

(defn- mm3-fmix [h n]
  (let [h1 (bit-xor h n)
        h2 (bit-xor h1 (ushr32 h1 16))
        h3 (imul h2 -2048144789)                                          ;; 0x85ebca6b
        h4 (bit-xor h3 (ushr32 h3 13))
        h5 (imul h4 -1028477387)]                                         ;; 0xc2b2ae35
    (s32 (bit-xor h5 (ushr32 h5 16)))))

(defn murmur3
  "Murmur3_x86_32, seed 0, of the n bytes at address a — eve's portable-hash-bytes, the HAMT's navigation hash."
  [a n]
  (let [h (mm3-blocks a n)
        h1 (if (pos? (bit-and n 3)) (bit-xor h (mix-k (mm3-tail a n))) h)]
    (mm3-fmix h1 n)))

(defn- popcount [n]
  (let [n (bit-and n 0xffffffff)
        n1 (- n (bit-and (unsigned-bit-shift-right n 1) 1431655765))
        n2 (+ (bit-and n1 858993459) (bit-and (unsigned-bit-shift-right n1 2) 858993459))
        n3 (bit-and (+ n2 (unsigned-bit-shift-right n2 4)) 252645135)]
    (ushr32 (imul n3 16843009) 24)))

(defn mask-hash
  "The 5-bit trie index of hash kh at `shift`: bits [shift, shift+5) of its 32-bit pattern, so shift 30 reads two
   bits (eve FORMAT-DECISIONS §6). The hash is masked to its 32-bit pattern first: under 64-bit longs a negative hash
   would read its sign extension at shift 30 (slot 30/31 for eve's 2/3) — the rows in eve_disk_test.vs hold it to
   eve's."
  [kh shift]
  (bit-and (ushr32 kh shift) 31))

(defn- bitpos [kh shift] (s32 (bit-shift-left 1 (mask-hash kh shift))))
(defn- has-bit? [bm bit] (not= 0 (bit-and bm bit)))

(defn node-bit
  "The bit hash kh occupies in an existing bitmap node at `shift` (data bitmap dbm, child bitmap nbm) — eve's
   eve.hamt-util/node-bit: (bitpos kh shift), except in a shift-30 node a JVM or bb build wrote before eve's
   FORMAT-DECISIONS §6. That build indexed a negative hash by bits 30-34 of its sign-extended long, 28 slots above
   the 32-bit pattern's (30/31 for 2/3); when the pattern's slot is empty there and that one is set, the key is read,
   replaced and removed where it was written. A new key takes (bitpos kh shift)."
  [dbm nbm kh shift]
  (let [bit (bitpos kh shift)]
    (if (and (= shift 30) (neg? kh) (not (has-bit? dbm bit)) (not (has-bit? nbm bit)))
      (let [old (s32 (bit-shift-left bit 28))] (if (or (has-bit? dbm old) (has-bit? nbm old)) old bit))
      bit)))
(defn- get-index [bm bit] (popcount (bit-and bm (- bit 1))))
(defn- u32 [x] (bit-and x 0xffffffff))

;; ── slab-qualified offsets: [class:3 | block:29] ────────────────────────────────────────────────────────────────

(defn- so-class [so] (ushr32 so 29))
(defn- so-block [so] (bit-and so BLOCK_MASK))
(defn- encode-so [ci blk] (s32 (bit-or (bit-shift-left ci 29) (bit-and blk BLOCK_MASK))))

;; An atom's LOC (eve.atom's, FORMAT-DECISIONS §13): a slot of the root's table (0 the registry; 1-255 the atoms a domain
;; made before §13, and past 255 the ones this participant's §12 growth claimed), or a block of the slab as (- -1 block)
;; — an atom block is class 0, so its slab-qualified offset is below 2^29 and the loc negative. A handle is
;; {:domain d :slot loc}.
(defn- block-loc? [loc] (neg? loc))
(defn- loc-block [loc] (- -1 loc))
(defn- block-loc [so] (- -1 so))

(defn- blk
  "The address of the block a slab-qualified offset names."
  [d so]
  (let [ci (so-class so)]
    (cond (< ci 6) (+ (:addr (nth (:data d) ci)) 64 (* (so-block so) (nth SIZES ci)))
          (= ci 6) (+ (:addr (:c6 d)) @(:c6-data-off d) (so-block so))
          :else (throw (ex-info "eve-disk: a NIL or sentinel offset dereferenced" {:so so})))))

;; ── the per-attempt context: what this attempt allocated; the scratch bump ────────────────────────────────────

(defn- new-ctx [d]
  (reset! (:scratch-top d) 0)
  {:d d :allocs (atom [])})

(defn- scratch-alloc!
  "n bytes of the domain's scratch window (staging for encoded keys and values), reset per attempt."
  [d n]
  (let [s (:scratch d) top @(:scratch-top d)]
    (when (> (+ top n) (:len s))
      (throw (ex-info "eve-disk: a value larger than the scratch window" {:bytes n})))
    (reset! (:scratch-top d) (+ top n))
    (+ (:addr s) top)))

;; ── domain files ─────────────────────────────────────────────────────────────────────────────────────────────────

(defn- root-window-bytes []
  (let [s (System/getenv "VS_EVE_ROOT_MB")] (* 1048576 (if s (parse-long s) 1))))
(defn- window-bytes []
  (let [s (System/getenv "VS_EVE_WINDOW_MB")] (* 1048576 (if s (parse-long s) 64))))

(defn- c6-window-bytes
  "the .slab6 window: VS_EVE_C6_WINDOW_MB, else VS_EVE_WINDOW_MB's. Class 6 holds a domain's large values and grows by
   doubling; classes 0-5 stay near their first size (run 7's aegis-chat after 32 rows: each .slab0-5 file its initial
   65,600 B or less, .slab6 67,567,680 B — measured), so a host gives class 6 the window it needs and the rest a little"
  []
  (let [s (System/getenv "VS_EVE_C6_WINDOW_MB")] (if s (* 1048576 (parse-long s)) (window-bytes))))

(defn- bitmap-bytes [total]
  (* 16 (quot (+ (quot (+ total 7) 8) 15) 16)))

(defn- desc-col-bytes
  "one of a bitmap class's descriptor column files for `total` blocks (eve data.cljc desc-column-byte-size): a flat
   i32 array, 4 bytes a block"
  [total]
  (* 4 total))

(def ^:private DESC_COLS
  "a bitmap class's descriptor column files, in eve's [count flags pointer] order (data.cljc slab-desc-*-path)"
  [".desc-count" ".desc-flags" ".desc-pointer"])

(defn- hdr-addr [d ci] (:addr (nth (:data d) ci)))
(defn- bm-addr [d ci] (:addr (nth (:bm d) ci)))

(defn- root-addr [d off] (+ (:addr (:root d)) off))

(defn- ensure-class-capacity!
  "The data and bitmap files of class ci are long enough for `total` blocks (another process may have grown the
   header first: eve's remap at the header's size extends the files the same way)."
  [d ci total]
  (let [need (+ 64 (* total (nth SIZES ci)))]
    (when (> need (:len (nth (:data d) ci)))
      (throw (ex-info (str "eve-disk: .slab" ci " holds " total " blocks — past this process's window; raise "
                           "VS_EVE_WINDOW_MB") {:class ci :total total})))
    (vm/extend-file! (nth (:data d) ci) need)
    (vm/extend-file! (nth (:bm d) ci) (bitmap-bytes total))
    (doseq [w (nth (:desc d) ci)] (vm/extend-file! w (desc-col-bytes total)))
    (swap! (:totals d) assoc ci total)
    ;; eve's slab context over the same files reads the class's blocks up to its total (alloc ctx-allocated?)
    (when-let [s (:sio d)] (aset (.-total-blocks (slab/domain-ctx s)) ci total))))

(defn- c6-addr [d off] (+ (:addr (:c6 d)) off))

(defn- ensure-c6-capacity! [d data-size]
  (vm/extend-file! (:c6 d) (+ @(:c6-data-off d) data-size))
  (reset! (:c6-size d) data-size))

(defn- refresh!
  "eve's refresh-*-slab-regions!: a class whose header counts more blocks than this process has extended to is
   extended to them; the same for the coalescing data size."
  [d]
  (dotimes [ci 6]
    (let [t (mmap/load-i32 (+ (hdr-addr d ci) HDR_TOTAL))]
      (when (> t (nth @(:totals d) ci)) (ensure-class-capacity! d ci t))))
  (let [s (mmap/load-i64 (c6-addr d C6_DATA_SIZE))]
    (when (> s @(:c6-size d)) (ensure-c6-capacity! d s))))

;; ── the bitmap allocator, classes 0-5 (mem.cljc imr-bitmap-*, alloc.cljc JvmSlabCtx -sio-alloc!) ─────────────────

(defn- ctz [m] (loop [b 0] (if (or (>= b 32) (not= 0 (bit-and m (bit-shift-left 1 b)))) b (recur (inc b)))))

(defn- bm-find-free [bm total start]
  (let [words (unsigned-bit-shift-right (+ total 31) 5)]
    (loop [w (unsigned-bit-shift-right start 5) bit (bit-and start 31)]
      (if (>= w words)
        -1
        (let [inv (bit-not (mmap/load-i32 (+ bm (* w 4))))
              masked (if (pos? bit) (bit-and inv (bit-shift-left -1 bit)) inv)]
          (if (not= 0 masked)
            (let [abs (+ (* w 32) (ctz masked))] (if (< abs total) abs -1))
            (recur (inc w) 0)))))))

(defn- bm-alloc-cas! [bm idx]
  (let [a (+ bm (* 4 (unsigned-bit-shift-right idx 5)))
        mask (s32 (bit-shift-left 1 (bit-and idx 31)))]
    (loop [spin 0]
      (let [old (mmap/load-i32 a)]
        (if (not= 0 (bit-and old mask))
          false
          (if (= old (mmap/cas-i32! a old (bit-or old mask))) true (recur (inc spin))))))))

(defn- try-alloc [d ci]
  (let [hdr (hdr-addr d ci) bm (bm-addr d ci) total (nth @(:totals d) ci)
        cursor (mmap/load-i32 (+ hdr HDR_CURSOR))]
    (loop [start (mod cursor total) wrapped? false]
      (let [cand (bm-find-free bm total start)]
        (cond (not= cand -1)
              (if (bm-alloc-cas! bm cand)
                (do (mmap/store-i32! (+ hdr HDR_CURSOR) (mod (inc cand) total))
                    (mmap/add-i32! (+ hdr HDR_FREE) -1)
                    (encode-so ci cand))
                (recur (inc cand) wrapped?))
              (and (not wrapped?) (pos? start)) (recur 0 true)
              :else nil)))))

(defn- grow!
  "Double class ci by CAS on its header's total_blocks (the growth leader extends the files and credits the free
   count); a lost CAS or a header already past this process's view extends to the winner's size."
  [d ci]
  (let [hdr (hdr-addr d ci)
        cached (nth @(:totals d) ci)
        ht (mmap/load-i32 (+ hdr HDR_TOTAL))]
    (cond
      (> ht cached) (do (ensure-class-capacity! d ci ht) true)
      (> (+ 64 (* 2 ht (nth SIZES ci))) (:len (nth (:data d) ci))) false     ;; past the window: spill
      :else
      (let [nt (* 2 ht)
            w (mmap/cas-i32! (+ hdr HDR_TOTAL) ht nt)]
        (if (= w ht)
          (do (ensure-class-capacity! d ci nt) (mmap/add-i32! (+ hdr HDR_FREE) (- nt ht)) true)
          (do (ensure-class-capacity! d ci w) true))))))

;; ── the coalescing allocator, class 6 (coalesc.cljc) ──────────────────────────────────────────────────────────────

(defn- c6-dt [d] (mmap/load-i32 (c6-addr d HDR_BITMAP_OFF)))
(defn- c6-max [d] (mmap/load-i32 (c6-addr d HDR_TOTAL)))
(defn- desc-col-prefix [f]
  (cond (= f D_STATUS) 0 (= f D_LEN) 12 (= f D_LOCK) 16 (= f D_RES) 20 (= f D_RES2) 24 :else 4))
(defn- desc-col-width [f] (if (or (= f D_OFF) (= f D_CAP)) 8 4))
(defn- desc-col-sub [f] (if (= f D_CAP) 4 0))
(defn- desc-a [d dt i f] (c6-addr d (+ dt (* C6_MAX_DESC (desc-col-prefix f)) (* i (desc-col-width f)) (desc-col-sub f))))
(defn- desc-ld [d dt i f] (mmap/load-i32 (desc-a d dt i f)))
(defn- desc-st! [d dt i f v] (mmap/store-i32! (desc-a d dt i f) v))
(defn- try-lock! [d dt i] (let [w (desc-ld d dt i D_LOCK)] (and (= 0 (bit-and w 1)) (= w (mmap/cas-i32! (desc-a d dt i D_LOCK) w (bit-or w 1))))))
(defn- unlock! [d dt i] (loop [] (let [w (desc-ld d dt i D_LOCK)] (when-not (= w (mmap/cas-i32! (desc-a d dt i D_LOCK) w (bit-and w -2))) (recur)))))

(defn- find-zeroed [d dt mx hint]
  (loop [i hint wrapped? false]
    (cond (and (>= i mx) (not wrapped?)) (recur 0 true)
          (>= i mx) -1
          (and wrapped? (>= i hint)) -1
          (= -1 (desc-ld d dt i D_STATUS)) i
          :else (recur (inc i) wrapped?))))

(defn- c6-try-alloc
  "coalesc-alloc!: a FREE descriptor with room, locked, split when 32+ bytes would remain — the data-relative
   offset, or nil when no descriptor has room. Sizes round to 8 bytes, as eve's coalesc.cljc does, so every block
   starts 8-aligned: a :float64 array's data (8 bytes into its block) is then viewable by a CLJS Float64Array."
  [d size-bytes]
  (let [size (* 8 (quot (+ size-bytes 7) 8))
        dt (c6-dt d) mx (c6-max d)
        cursor (mmap/load-i32 (c6-addr d HDR_CURSOR))]
    (loop [i cursor wrapped? false]
      (cond
        (and wrapped? (>= i cursor)) nil
        (>= i mx) (if wrapped? nil (recur 0 true))
        :else
        (let [st (desc-ld d dt i D_STATUS)]
          (if (and (= st 0) (>= (desc-ld d dt i D_CAP) size) (try-lock! d dt i))
            (let [cap2 (desc-ld d dt i D_CAP)]
              (if (and (= 0 (desc-ld d dt i D_STATUS)) (>= cap2 size))
                (let [off (desc-ld d dt i D_OFF) rem (- cap2 size)]
                  (when (>= rem 32)
                    (let [s (find-zeroed d dt mx (mod (inc i) mx))]
                      (when (and (not= s -1) (try-lock! d dt s))
                        (if (= -1 (desc-ld d dt s D_STATUS))
                          (do (desc-st! d dt s D_OFF (+ off size))
                              (desc-st! d dt s D_LEN 0)
                              (desc-st! d dt s D_CAP rem)
                              (desc-st! d dt s D_RES -1)
                              (desc-st! d dt s D_RES2 0)
                              (desc-st! d dt s D_LOCK 1)
                              (desc-st! d dt s D_STATUS 0)
                              (unlock! d dt s)
                              (desc-st! d dt i D_CAP size))
                          (unlock! d dt s)))))
                  (desc-st! d dt i D_LEN 0)
                  (desc-st! d dt i D_LOCK 1)
                  (desc-st! d dt i D_RES -1)
                  (desc-st! d dt i D_RES2 0)
                  (desc-st! d dt i D_STATUS 1)
                  (mmap/store-i32! (c6-addr d HDR_CURSOR) (mod (inc i) mx))
                  (unlock! d dt i)
                  off)
                (do (unlock! d dt i) (recur (inc i) wrapped?))))
            (recur (inc i) wrapped?)))))))

(defn- c6-grow!
  "grow-coalesc-region!: double the data size by CAS on the header's i64; the leader adds a FREE descriptor over
   the new space. The file is extended to whatever size won."
  [d]
  (let [cur (mmap/load-i64 (c6-addr d C6_DATA_SIZE))]
    (when (< cur C6_MAX_DATA)
      (let [nw (min (* 2 cur) C6_MAX_DATA)]
        (when (> (+ @(:c6-data-off d) nw) (:len (:c6 d)))
          (throw (ex-info "eve-disk: .slab6 past this process's window; raise VS_EVE_C6_WINDOW_MB" {:size nw})))
        (let [w (mmap/cas-i64! (c6-addr d C6_DATA_SIZE) cur nw)]
          (if (= w cur)
            (do (ensure-c6-capacity! d nw)
                (let [dt (c6-dt d) s (find-zeroed d dt (c6-max d) 0)]
                  (when (and (not= s -1) (try-lock! d dt s))
                    (if (= -1 (desc-ld d dt s D_STATUS))
                      (do (desc-st! d dt s D_OFF cur)
                          (desc-st! d dt s D_LEN 0)
                          (desc-st! d dt s D_CAP (- nw cur))
                          (desc-st! d dt s D_RES -1)
                          (desc-st! d dt s D_RES2 0)
                          (desc-st! d dt s D_LOCK 1)
                          (desc-st! d dt s D_STATUS 0)
                          (unlock! d dt s))
                      (unlock! d dt s))))
                nw)
            (do (ensure-c6-capacity! d (mmap/load-i64 (c6-addr d C6_DATA_SIZE))) w)))))))

(defn- c6-alloc! [d n]
  (loop [k 0]
    (if-let [off (c6-try-alloc d n)]
      (encode-so 6 off)
      (if (and (< k 20) (c6-grow! d))
        (recur (inc k))
        (throw (ex-info "eve-disk: the coalescing allocator is out of memory" {:bytes n}))))))

;; ── alloc over every class (a free is eve's: alloc/ctx-free!, through eve.tally) ─────────────────────────────────────

(defn- size->class [n]
  (cond (<= n 32) 0 (<= n 64) 1 (<= n 128) 2 (<= n 256) 3 (<= n 512) 4 (<= n 1024) 5 :else -1))

(defn- alloc-in! [d n]
  (let [c (size->class n)]
    (if (= c -1)
      (c6-alloc! d n)
      (loop [ci c attempts 0]
        (or (try-alloc d ci)
            (cond (and (< attempts 20) (grow! d ci)) (recur ci (inc attempts))
                  (< ci 5) (recur (inc ci) 0)
                  :else (c6-alloc! d n)))))))

(defn- alloc!
  "A block of at least n bytes, logged on the attempt (freed if its CAS loses)."
  [ctx n]
  (let [so (alloc-in! (:d ctx) n)]
    (swap! (:allocs ctx) conj so)
    so))

;; ── the EVE scalar encoding (mem.cljc value->eve-bytes), staged in scratch: an encoding is [addr len] ─────────

(defn- put-hdr! [a tag] (mmap/u8! a 238) (mmap/u8! (+ a 1) 219) (mmap/u8! (+ a 2) tag))   ;; 0xEE 0xDB tag

(defn- enc-text
  "A tagged text: the short form [tag][len:u8][utf8] up to 255 bytes, else [tag+1][len:u32][utf8]."
  [d short-tag s]
  (let [n (.-length s)]
    (if (<= n 255)
      (let [a (scratch-alloc! d (+ 4 n))]
        (put-hdr! a short-tag) (mmap/u8! (+ a 3) n) (mmap/bytes! (+ a 4) s) [a (+ 4 n)])
      (let [a (scratch-alloc! d (+ 7 n))]
        (put-hdr! a (inc short-tag)) (mmap/i32! (+ a 3) n) (mmap/bytes! (+ a 7) s) [a (+ 7 n)]))))

(defn- long-symbol!
  "FORMAT-DECISIONS.md §4 (seam map L-40): a symbol's name and namespace each carry a one-byte length, so a segment
   past 255 UTF-8 bytes has no encoding; every host refuses it (before, each wrote the length mod 256)."
  [v]
  (throw (ex-info "eve: symbol segment longer than 255 bytes has no encoding" {:value v})))

(defn- enc-qualified
  "A namespaced keyword (0x09 short / 0x0A long) or symbol (0x0D, short only — as eve writes it; a segment past 255
   bytes is refused)."
  [d short-tag long-tag ns nm]
  (let [a1 (.-length ns) a2 (.-length nm)]
    (when (and (nil? long-tag) (or (> a1 255) (> a2 255)))
      (long-symbol! (symbol ns nm)))
    (if (or (and (<= a1 255) (<= a2 255)) (nil? long-tag))
      (let [a (scratch-alloc! d (+ 5 a1 a2))]
        (put-hdr! a short-tag) (mmap/u8! (+ a 3) a1) (mmap/bytes! (+ a 4) ns)
        (mmap/u8! (+ a 4 a1) a2) (mmap/bytes! (+ a 5 a1) nm) [a (+ 5 a1 a2)])
      (let [a (scratch-alloc! d (+ 11 a1 a2))]
        (put-hdr! a long-tag) (mmap/i32! (+ a 3) a1) (mmap/bytes! (+ a 7) ns)
        (mmap/i32! (+ a 7 a1) a2) (mmap/bytes! (+ a 11 a1) nm) [a (+ 11 a1 a2)]))))

(declare write-coll!)

(defn- enc-pointer [d tag so]
  (let [a (scratch-alloc! d 7)] (put-hdr! a tag) (mmap/i32! (+ a 3) so) [a 7]))

(defn- hex-val [c] (cond (<= c 57) (- c 48) (>= c 97) (- c 87) :else (- c 55)))

(defn- enc-uuid
  "A UUID (eve's 0x0B, mem.cljc value->eve-bytes): its 16 bytes most significant first — the hex digits of its
   canonical text, in order."
  [d v]
  (let [s (str v) t (scratch-alloc! d (.-length s)) n (mmap/bytes! t s)
        digits (filterv #(not= 45 %) (map #(mmap/u8 (+ t %)) (range n)))
        a (scratch-alloc! d 19)]
    (put-hdr! a 11)
    (dotimes [i 16]
      (mmap/u8! (+ a 3 i) (+ (* 16 (hex-val (nth digits (* 2 i)))) (hex-val (nth digits (inc (* 2 i)))))))
    [a 19]))

(declare enc-scalar)

(defn- cmp-bytes
  "eve.deftype-proto.data/compare-bytes over two encoded spans [addr len]: unsigned, lexicographic, a shorter prefix
   first — the canonical order of a flat set's elements and of a flat map's entries by key (FORMAT-DECISIONS.md §2)."
  [[a an] [b bn]]
  (let [n (min an bn)]
    (loop [i 0]
      (if (< i n)
        (let [x (mmap/u8 (+ a i)) y (mmap/u8 (+ b i))]
          (if (= x y) (recur (inc i)) (- x y)))
        (- an bn)))))

(defn- enc-flat
  "A collection as every eve host writes one where no slab pointer can go — a map key, a set element, or an element
   of one (FORMAT-DECISIONS.md §2-§3: 0xED map, 0xEE set, 0xEF vector): [tag][count:i32], then each part's EVE bytes
   led by their length — parts already encoded, in the order they are written (a map's as key then value)."
  [d tag cnt parts]
  (let [total (reduce + 7 (map #(+ 4 (second %)) parts))
        a (scratch-alloc! d total)]
    (put-hdr! a tag) (mmap/i32! (+ a 3) cnt)
    (loop [p (+ a 7) ps parts]
      (if-let [[ea en] (first ps)]
        (do (mmap/i32! p en) (mmap/copy! (+ p 4) ea en) (recur (+ p 4 en) (rest ps)))
        [a total]))))

(defn- vs-uuid?
  "uuid?, false for a sorted map. VS's UUID is a map ({:vs-type \"java.util.UUID\" …}) and core.vs's uuid?
   (prog-h-uuid?) looks up :vs-type in any map — in a sorted map whose comparator cannot take a keyword that lookup
   threw (MEASURED 2026-10-16: (uuid? (sorted-map-by > 1 :a)) threw ClassCastException; Clojure answers false).
   core.vs's prog-h-uuid? now asks a sorted map nothing, as prog-h-inst? does; the guard here is kept as the
   coop-atom round 2 report's §11 placed it, and costs one sorted? test."
  [v]
  (and (not (sorted? v)) (uuid? v)))

;; The numbers past a fixed width, over the language's number rows: every BigInt / Ratio / BigDecimal step names its
;; vs.core/num-* row (the rows a user namespace's `+' *' quot mod numerator …` route to — analyzer.vs num-core-name),
;; written when this was a language namespace, whose `+ * quot mod <` were fixed-width rows. A number's kind is
;; vs.core/rt-nkind: 0 Long · 1 Double · 2 BigInt · 3 Ratio · 4 BigDecimal.
(defn- nkind [v] (if (number? v) (vs.core/rt-nkind v) -1))

(defn- big-pow
  "b^e as a BigInt, e a small non-negative integer"
  [b e]
  (loop [i 0 x (vs.core/num-bigint 1)] (if (= i e) x (recur (inc i) (vs.core/num-mulp x b)))))

(defn- in-long? [n]
  (and (vs.core/num-ge n (vs.core/num-subp (vs.core/num-subp 0 (big-pow 2 62)) (big-pow 2 62)))
       (vs.core/num-lt n (vs.core/num-addp (big-pow 2 62) (big-pow 2 62)))))

(defn- twos
  "eve's integer->twos: the minimal big-endian two's complement bytes of the integer n (a vector of 0..255)"
  [n]
  (let [n (vs.core/num-bigint n)
        k (loop [k 1] (let [half (big-pow 2 (dec (* 8 k)))]
                        (if (and (vs.core/num-lt n half) (vs.core/num-ge n (vs.core/num-subp 0 half))) k (recur (inc k)))))
        u (if (vs.core/num-neg? n) (vs.core/num-addp n (big-pow 256 k)) n)]
    (loop [i 0 x u acc ()]
      (if (= i k)
        (vec acc)
        (recur (inc i) (vs.core/num-quot x 256) (conj acc (vs.core/num-long (vs.core/num-mod x 256))))))))

(defn- untwos
  "the integer the n big-endian two's complement bytes at a name"
  [a n]
  (let [u (loop [i 0 x (vs.core/num-bigint 0)]
            (if (= i n) x (recur (inc i) (vs.core/num-addp (vs.core/num-mulp x 256) (mmap/u8 (+ a i))))))]
    (if (and (pos? n) (>= (mmap/u8 a) 128)) (vs.core/num-subp u (big-pow 256 n)) u)))

(defn- put-twos!
  "[len:u32][bs] at address p; the address after"
  [p bs]
  (mmap/i32! p (count bs))
  (dotimes [i (count bs)] (mmap/u8! (+ p 4 i) (nth bs i)))
  (+ p 4 (count bs)))

(defn- bigdec-parts
  "eve's bigdec-parts: [unscaled scale] of the BigDecimal x, canonical — trailing zeros stripped down to scale 0 —
   read from its decimal text (VS's BigDecimal answers no .scale / .unscaledValue: MEASURED, work B2 2026-10-24)"
  [x]
  (let [t (str x)
        neg (= 45 (.charCodeAt t 0))                    ;; '-'
        t (if (or neg (= 43 (.charCodeAt t 0))) (subs t 1) t)
        dot (.indexOf t ".")
        ip (if (neg? dot) t (subs t 0 dot))
        fp (if (neg? dot) "" (subs t (inc dot)))
        fp (loop [f fp] (if (and (pos? (count f)) (= 48 (.charCodeAt f (dec (count f))))) (recur (subs f 0 (dec (count f)))) f))
        ds (str ip fp)
        u (loop [i 0 x (vs.core/num-bigint 0)]
            (if (= i (count ds)) x (recur (inc i) (vs.core/num-addp (vs.core/num-mulp x 10) (- (.charCodeAt ds i) 48)))))]
    [(if neg (vs.core/num-subp 0 u) u) (count fp)]))

(defn- enc-big
  "a §8 form: [0xEE 0xDB tag] then each part — an int (i32) or a byte vector (len:u32, bytes)"
  [d tag parts]
  (let [n (reduce + 3 (map (fn [x] (if (vector? x) (+ 4 (count x)) 4)) parts))
        a (scratch-alloc! d n)]
    (put-hdr! a tag)
    (reduce (fn [p x] (if (vector? x) (put-twos! p x) (do (mmap/i32! p x) (+ p 4)))) (+ a 3) parts)
    [a n]))

(defn- varint-len [n] (loop [x n k 1] (if (< x 128) k (recur (unsigned-bit-shift-right x 7) (inc k)))))

(defn- enc-bin
  "A binary (B1, docs/binary-native.md §7.1.2): eve's one bytes scalar [0xEE 0xDB 0x28][len varint][bytes] — eve
   serialize.cljc FAST_TAG_BYTES, FORMAT-V1 §3's bytes node with the magic in front, what eve's JVM codec writes for a
   byte[] (eve af8fd4e) and the image the binary's own hash reads (program_runtime.vs $wide_bin). The run is copied,
   never re-encoded."
  [d v]
  (let [n (vs.core/rt-bin-len v) k (varint-len n) a (scratch-alloc! d (+ 3 k n))]
    (put-hdr! a 40)
    (loop [x n p (+ a 3)]
      (if (< x 128)
        (mmap/u8! p x)
        (do (mmap/u8! p (bit-or 128 (bit-and x 127))) (recur (unsigned-bit-shift-right x 7) (inc p)))))
    (mmap/bytes! (+ a 3 k) (vs.core/rt-bin-str v))
    [a (+ 3 k n)]))

(defn- dec-bin
  "The binary of the bytes scalar at a (enc-bin): its varint, then that many bytes, copied into a fresh binary."
  [a]
  (loop [p (+ a 3) n 0 sh 0]
    (let [x (mmap/u8 p) n (bit-or n (bit-shift-left (bit-and x 127) sh))]
      (if (< x 128)
        (vs.core/rt-bin-of (mmap/bytes (inc p) n))
        (recur (inc p) n (+ sh 7))))))

;; ── an atom in a value (FORMAT-DECISIONS §13) ────────────────────────────────────────────────────────────────────

(defn atom-handle?
  "Is v an atom handle of this namespace — {:domain d :slot loc} over a joined domain (named-atom, new-atom, or a 0x21
   reference read out of a value)? A domain is never a value (it holds this process's mappings and has no EVE
   encoding), so no value is taken for a handle."
  [v]
  (and (map? v) (= 2 (count v)) (contains? v :slot)
       (let [d (:domain v)] (and (map? d) (contains? d :sio) (contains? d :root) (contains? d :base)))))

(defn- atom-ref-block
  "The block a handle is stored as — a value's [0xEE 0xDB 0x21 block] (eve.atom atom-ref-block): refused for a slot
   atom (a slot of the domain's root table is the domain's root, never a value) and for another domain's atom (its
   block offset names nothing here: no pointer leaks between domains). Two joins of one base are one domain."
  [d h]
  (let [loc (:slot h)]
    (when-not (block-loc? loc)
      (throw (ex-info (str "eve: an atom made before FORMAT-DECISIONS §13 (a slot of its domain's root table) is the "
                           "domain's root, not a value: it cannot be stored in one")
                      {:eve.atom/slot loc})))
    (when-not (= (:base (:domain h)) (:base d))
      (throw (ex-info (str "An Eve value allocated in a different slab domain cannot be put in this one: an atom is "
                           "a reference into its own domain (FORMAT-DECISIONS §13)")
                      {:eve.atom/block (loc-block loc) :domain (:base (:domain h)) :into (:base d)})))
    (loc-block loc)))

(defn- counts-atom-refs?
  "Does this build's eve.tally count a 0x21 reference a collection's block holds — its :atom kind (eve
   FORMAT-DECISIONS §13; eve's src/eve/tally.cljc tag-kind / refs)? Asked of the tally itself: its root-kind answers
   :atom for an atom block only where its walk reads that kind. The vendored eve (vendor/eve, 0.9.3.2) predates §13
   and answers :opaque: a reference written into a collection there would go uncounted, and the participant that
   later frees the collection (eve's tally reads 0x21) would let the atom go once more than it was held."
  [d so]
  (= :atom (tally/root-kind (:sio d) so)))

(defn- enc-atom-ref
  "A handle as the 7-byte reference a collection holds. The tally must count it (counts-atom-refs?), unless the writer
   holds the block's count for this holder itself (:atom-ok, the registry's: named-atom)."
  [ctx h]
  (let [d (:d ctx) so (atom-ref-block d h)]
    (when-not (or (and (:atom-ok ctx) (contains? (:atom-ok ctx) so)) (counts-atom-refs? d so))
      (throw (ex-info (str "eve-disk: an atom stored inside a collection is a reference eve.tally must count "
                           "(FORMAT-DECISIONS §13, tally kind :atom); this build's vendored eve.tally does not, so the "
                           "store is refused rather than left uncounted. An atom may be another atom's whole value.")
                      {:eve.atom/block so})))
    (enc-pointer d ATOM_KIND so)))

(defn- enc-scalar
  "The EVE bytes of a scalar (a map key, or a value that is no collection); a collection here is a key's (flat)."
  [d v]
  (cond
    (nil? v) [(scratch-alloc! d 0) 0]
    ;; an atom is a slab pointer, never flat bytes: no key, no element of a set or of a flat collection (eve's key
    ;; encoder, which takes no slab I/O, writes none either)
    (atom-handle? v) (throw (ex-info (str "eve-disk: an atom is a reference into its domain's slab (FORMAT-DECISIONS "
                                          "§13): it is no map key and no set element")
                                     {:eve.atom/slot (:slot v)}))
    (true? v) (let [a (scratch-alloc! d 3)] (put-hdr! a 2) [a 3])
    (false? v) (let [a (scratch-alloc! d 3)] (put-hdr! a 1) [a 3])
    (vs.core/rt-bin? v) (enc-bin d v)
    ;; an instant and a UUID before any map: VS's are maps ({:vs-type "java.util.Date" :millis …}, core.vs THE
    ;; INSTANT; {:vs-type "java.util.UUID" :uuid …}), so map? holds for them. MEASURED before (round 2): the wasm
    ;; participant wrote #inst as a HAMT map and eve's JVM read {:vs-type "java.util.Date", :millis 1792065600000}
    (inst? v) (let [a (scratch-alloc! d 11)] (put-hdr! a 14) (mmap/f64! (+ a 3) (double (inst-ms v))) [a 11])
    (vs-uuid? v) (enc-uuid d v)
    ;; a char: its UTF-16 unit, little-endian (eve FORMAT-DECISIONS.md §4, 0x14 — eve's JVM and bb write one; a
    ;; ClojureScript reader has no char and reads a one-character string)
    (char? v) (let [a (scratch-alloc! d 5) c (int v)]
                (put-hdr! a 20) (mmap/u8! (+ a 3) (bit-and c 255)) (mmap/u8! (+ a 4) (bit-shift-right c 8)) [a 5])
    ;; a Double vs a Long by the number's kind (vs.core/num-float? / num-int?, what a user namespace's double? and
    ;; int? compile to; a language namespace's double? was "not an int32", true of 4294967296123)
    (vs.core/num-float? v) (let [a (scratch-alloc! d 11)] (put-hdr! a 4) (mmap/f64! (+ a 3) v) [a 11])
    (= 3 (nkind v)) (enc-big d 23 [(twos (vs.core/num-numerator v)) (twos (vs.core/num-denominator v))])
    (= 4 (nkind v)) (let [[u sc] (bigdec-parts v)] (enc-big d 24 [sc (twos u)]))
    (= 2 (nkind v)) (if (in-long? v) (enc-scalar d (vs.core/num-long v)) (enc-big d 22 [(twos v)]))
    (vs.core/num-int? v) (if (and (>= v -2147483648) (<= v 2147483647))
                           (let [a (scratch-alloc! d 7)] (put-hdr! a 3) (mmap/i32! (+ a 3) v) [a 7])
                           (let [a (scratch-alloc! d 11)] (put-hdr! a 15) (mmap/i64! (+ a 3) v) [a 11]))
    (string? v) (enc-text d 5 v)
    (keyword? v) (if (namespace v) (enc-qualified d 9 10 (namespace v) (name v)) (enc-text d 7 (name v)))
    (symbol? v) (if (namespace v) (enc-qualified d 13 nil (namespace v) (name v))
                    (let [s (name v) n (.-length s)]
                      (when (> n 255) (long-symbol! v))
                      (let [a (scratch-alloc! d (+ 4 n))]
                        (put-hdr! a 12) (mmap/u8! (+ a 3) n) (mmap/bytes! (+ a 4) s) [a (+ 4 n)])))
    ;; a collection key: every host writes the flat form, so its hash is over these bytes (round 2: {[1 2] :v} was
    ;; refused here and a JVM-written one unreadable, W2). A set's elements and a map's entries go out in canonical
    ;; order (FORMAT-DECISIONS.md §2; round 2 K3: eve's JVM wrote #{1 2 3} as 1 3 2, this writer as 2 3 1)
    (map? v) (enc-flat d 237 (count v)
                       (mapcat identity (sort (fn [x y] (cmp-bytes (first x) (first y)))
                                              (mapv (fn [[k x]] [(enc-scalar d k) (enc-scalar d x)]) v))))
    (set? v) (enc-flat d 238 (count v) (sort cmp-bytes (mapv #(enc-scalar d %) v)))
    (or (sequential? v) (seq? v)) (enc-flat d 239 (count v) (mapv #(enc-scalar d %) v))
    :else (throw (ex-info (str "eve-disk: no EVE encoding for " (pr-str v)) {:value v}))))

(defn- eve-coll? [v]
  (and (not (vs.core/rt-bin? v)) (not (inst? v)) (not (vs-uuid? v)) (or (map? v) (set? v) (vector? v) (list? v) (seq? v))))

(defn- enc-value
  "A value's EVE bytes, a collection written to the slab first and named by its 7-byte pointer (0x10 map, 0x11 set,
   0x12 vector, 0x13 list — value+sio->eve-bytes); an atom handle as its block's (0x21, enc-atom-ref)."
  [ctx v]
  (cond (atom-handle? v) (enc-atom-ref ctx v)
        (eve-coll? v) (let [[tag so] (write-coll! ctx v)] (enc-pointer (:d ctx) tag so))
        :else (enc-scalar (:d ctx) v)))

(defn- bytes= [a an b bn]
  (and (= an bn)
       (loop [i 0]
         (cond (>= i an) true
               (<= (+ i 4) an) (if (= (mmap/i32 (+ a i)) (mmap/i32 (+ b i))) (recur (+ i 4)) false)
               (= (mmap/u8 (+ a i)) (mmap/u8 (+ b i))) (recur (inc i))
               :else false))))

;; ── decoding (mem.cljc eve-bytes->value) ────────────────────────────────────────────────────────────────────────

(declare read-coll)

(defn- hex2 [b] (let [s "0123456789abcdef"] (str (subs s (quot b 16) (inc (quot b 16))) (subs s (mod b 16) (inc (mod b 16))))))

(declare dec-value)

(defn- atom-handle-at
  "The handle of the atom block at slab offset so of domain d — a 0x21 reference read out of a value, or a root that is
   an atom (eve.atom's 0x21 constructor, decode-atom): read under the reader's pin, so the block is live, and refused
   unless it reads as an atom (class 0, kind byte 0x21). This host has no GC hook, so the handle holds no count of its
   own — eve.atom's counted-handle takes one only where eve.gc/available? (a handle there outlives its read)."
  [d so]
  (when-not (:sio d)
    (throw (ex-info "eve-disk: an atom reference (0x21) is read only inside its domain" {:eve.atom/block so})))
  (when-not (and (= 0 (so-class so)) (= ATOM_KIND (mmap/u8 (blk d so))))
    (throw (ex-info (str "eve-disk: a 0x21 reference names block " so ", which does not read as an atom")
                    {:eve.atom/block so})))
  {:domain d :slot (block-loc so)})

(defn- dec-flat
  "The elements of a flat collection at a (enc-flat): count, then each element led by its length — 2 × count of them
   for a map."
  [d a per]
  (loop [p (+ a 7) i 0 acc []]
    (if (>= i (* per (mmap/i32 (+ a 3))))
      acc
      (let [en (mmap/i32 p)] (recur (+ p 4 en) (inc i) (conj acc (dec-value d (+ p 4) en)))))))

(defn- dec-value
  "The value the n EVE bytes at address a encode."
  [d a n]
  (if (= n 0)
    nil
    (let [tag (mmap/u8 (+ a 2))]
      (case tag
        1 false
        2 true
        3 (mmap/i32 (+ a 3))
        15 (mmap/i64 (+ a 3))
        4 (mmap/f64 (+ a 3))
        ;; an instant as VS makes one (core.vs THE INSTANT: the reader's, (java.util.Date. ms)'s — that constructor
        ;; traps in a vs.* namespace, MEASURED round 2), and a UUID by its canonical text
        14 {:vs-type "java.util.Date" :millis (long (mmap/f64 (+ a 3)))}
        20 (char (bit-or (mmap/u8 (+ a 3)) (bit-shift-left (mmap/u8 (+ a 4)) 8)))
        11 (let [h (apply str (map #(hex2 (mmap/u8 (+ a 3 %))) (range 16)))]
             (uuid (str (subs h 0 8) "-" (subs h 8 12) "-" (subs h 12 16) "-" (subs h 16 20) "-" (subs h 20 32))))
        237 (apply hash-map (dec-flat d a 2))
        238 (set (dec-flat d a 1))
        239 (dec-flat d a 1)
        5 (mmap/bytes (+ a 4) (mmap/u8 (+ a 3)))
        6 (mmap/bytes (+ a 7) (mmap/i32 (+ a 3)))
        22 (untwos (+ a 7) (mmap/i32 (+ a 3)))
        23 (let [nl (mmap/i32 (+ a 3)) dl (mmap/i32 (+ a 7 nl))]
             (vs.core/num-div (untwos (+ a 7) nl) (untwos (+ a 11 nl) dl)))
        24 (let [sc (mmap/i32 (+ a 3)) u (untwos (+ a 11) (mmap/i32 (+ a 7)))]
             (vs.core/num-bigdec (if (neg? sc) (vs.core/num-mulp u (big-pow 10 (- sc))) (vs.core/num-div u (big-pow 10 sc)))))
        7 (keyword (mmap/bytes (+ a 4) (mmap/u8 (+ a 3))))
        8 (keyword (mmap/bytes (+ a 7) (mmap/i32 (+ a 3))))
        9 (let [nl (mmap/u8 (+ a 3)) ml (mmap/u8 (+ a 4 nl))]
            (keyword (mmap/bytes (+ a 4) nl) (mmap/bytes (+ a 5 nl) ml)))
        10 (let [nl (mmap/i32 (+ a 3)) ml (mmap/i32 (+ a 7 nl))]
             (keyword (mmap/bytes (+ a 7) nl) (mmap/bytes (+ a 11 nl) ml)))
        12 (symbol (mmap/bytes (+ a 4) (mmap/u8 (+ a 3))))
        13 (let [nl (mmap/u8 (+ a 3)) ml (mmap/u8 (+ a 4 nl))]
             (symbol (mmap/bytes (+ a 4) nl) (mmap/bytes (+ a 5 nl) ml)))
        16 (read-coll d (mmap/i32 (+ a 3)))
        17 (read-coll d (mmap/i32 (+ a 3)))
        18 (read-coll d (mmap/i32 (+ a 3)))
        19 (read-coll d (mmap/i32 (+ a 3)))
        ;; an atom (FORMAT-DECISIONS §13): its handle over the block, never its value
        33 (atom-handle-at d (mmap/i32 (+ a 3)))
        40 (dec-bin a)
        (throw (ex-info (str "eve-disk: EVE tag " tag " is not read here") {:tag tag}))))))

;; ── the scalar codec by itself — no domain, no host: a private scratch window (vs.mmap scratch!) ─────────────────

(def ^:private codec-scratch (atom nil))

(defn- codec-d []
  (or @codec-scratch (reset! codec-scratch {:scratch (vm/scratch! 65536) :scratch-top (atom 0)})))

(defn eve-bytes
  "The EVE bytes of scalar v (eve.mem value->eve-bytes: a map key, or a value that is no collection) — a vector of
   unsigned bytes, what every runtime sharing the atom writes for it."
  [v]
  (let [d (codec-d)]
    (reset! (:scratch-top d) 0)
    (let [[a n] (enc-scalar d v)] (mapv #(mmap/u8 (+ a %)) (range n)))))

(defn eve-value
  "The scalar the EVE bytes bs (a vector of unsigned bytes) encode (eve.mem eve-bytes->value)."
  [bs]
  (let [d (codec-d) n (count bs)]
    (reset! (:scratch-top d) 0)
    (let [a (scratch-alloc! d n)]
      (dotimes [i n] (mmap/u8! (+ a i) (nth bs i)))
      (dec-value d a n))))

(defn key-hash
  "The HAMT hash of map key k: murmur3 over its EVE bytes (eve.hamt-util portable-hash-bytes)."
  [k]
  (let [d (codec-d)]
    (reset! (:scratch-top d) 0)
    (let [[a n] (enc-scalar d k)] (murmur3 a n))))

;; ── the HAMT map (map.cljc): node [type 1][flags][kv_total:u16][data_bm][node_bm] children hashes KVs;
;;    collision [type 3][cnt][pad:u16][hash] KVs; header [0xED][flags 1][pad:u16][count][root] ────────────────────

(defn- kv-start [nbm dbm] (+ 12 (* 4 (popcount nbm)) (* 4 (popcount dbm))))
(defn- hashes-start [nbm] (+ 12 (* 4 (popcount nbm))))
(defn- skip-kv [p] (let [vo (+ p 4 (mmap/i32 p))] (+ vo 4 (mmap/i32 vo))))

(defn- kv-at
  "The idx-th KV of the bitmap node at address a: [kaddr klen vaddr vlen next]."
  [a dbm nbm idx]
  (loop [i 0 p (+ a (kv-start nbm dbm))]
    (if (= i idx)
      (let [kl (mmap/i32 p) vo (+ p 4 kl) vl (mmap/i32 vo)] [(+ p 4) kl (+ vo 4) vl (+ vo 4 vl)])
      (recur (inc i) (skip-kv p)))))

(defn- coll-kvs
  "The KVs of the collision node at address a: a vector of [kaddr klen vaddr vlen]."
  [a]
  (let [cnt (mmap/u8 (+ a 1))]
    (loop [i 0 p (+ a 8) acc []]
      (if (>= i cnt)
        acc
        (let [kl (mmap/i32 p) vo (+ p 4 kl) vl (mmap/i32 vo)]
          (recur (inc i) (+ vo 4 vl) (conj acc [(+ p 4) kl (+ vo 4) vl])))))))

(defn- write-kv!
  "[klen][k][vlen][v] at p from encodings (addr, len); the address past it."
  [p ka kl va vl]
  (mmap/i32! p kl)
  (mmap/copy! (+ p 4) ka kl)
  (mmap/i32! (+ p 4 kl) vl)
  (mmap/copy! (+ p 8 kl) va vl)
  (+ p 8 kl vl))

(defn- kv-size [kl vl] (+ 8 kl vl))

(defn- write-bitmap-node!
  "A fresh bitmap node: children (slab offsets, in node_bm bit order), and entries [kh ka kl va vl] in data_bm bit
   order — every field written (eve never zeroes a block)."
  [ctx dbm nbm children entries]
  (let [kvt (reduce (fn [s [_ _ kl _ vl]] (+ s (kv-size kl vl))) 0 entries)
        cc (count children) dc (count entries)
        so (alloc! ctx (+ 12 (* 4 cc) (* 4 dc) kvt))
        a (blk (:d ctx) so)]
    (mmap/u8! a 1) (mmap/u8! (+ a 1) 0) (mmap/u16! (+ a 2) (if (< kvt 65536) kvt 0))
    (mmap/i32! (+ a 4) dbm) (mmap/i32! (+ a 8) nbm)
    (dotimes [i cc] (mmap/i32! (+ a 12 (* 4 i)) (nth children i)))
    (dotimes [i dc] (mmap/i32! (+ a 12 (* 4 cc) (* 4 i)) (first (nth entries i))))
    (reduce (fn [p [_ ka kl va vl]] (write-kv! p ka kl va vl)) (+ a 12 (* 4 cc) (* 4 dc)) entries)
    so))

(defn- write-collision-node! [ctx kh entries]
  (let [kvt (reduce (fn [s [_ _ kl _ vl]] (+ s (kv-size kl vl))) 0 entries)
        so (alloc! ctx (+ 8 kvt))
        a (blk (:d ctx) so)]
    (mmap/u8! a 3) (mmap/u8! (+ a 1) (count entries)) (mmap/u16! (+ a 2) 0) (mmap/i32! (+ a 4) kh)
    (reduce (fn [p [_ ka kl va vl]] (write-kv! p ka kl va vl)) (+ a 8) entries)
    so))

(defn- node-entries
  "Every entry of the bitmap node at address a as [kh ka kl va vl] (addresses into the node), in data_bm order."
  [a dbm nbm]
  (let [dc (popcount dbm) hs (+ a (hashes-start nbm))]
    (loop [i 0 p (+ a (kv-start nbm dbm)) acc []]
      (if (>= i dc)
        acc
        (let [kl (mmap/i32 p) vo (+ p 4 kl) vl (mmap/i32 vo)]
          (recur (inc i) (+ vo 4 vl) (conj acc [(mmap/i32 (+ hs (* 4 i))) (+ p 4) kl (+ vo 4) vl])))))))

(defn- node-children [a nbm] (mapv #(mmap/i32 (+ a 12 (* 4 %))) (range (popcount nbm))))

(defn- build-map-node
  "The bulk build of map entries [kh ka kl va vl] at `shift` — the trie repeated hamt-assoc would make: a slot
   with one entry keeps it inline, a slot whose entries share one hash (or past shift 30) is a collision node,
   any other slot is a child node one level down."
  [ctx entries shift]
  (let [groups (group-by #(mask-hash (first %) shift) entries)
        idxs (sort (keys groups))]
    (loop [is idxs dbm 0 nbm 0 kids [] inl []]
      (if (empty? is)
        (write-bitmap-node! ctx dbm nbm kids inl)
        (let [i (first is) g (get groups i) bit (s32 (bit-shift-left 1 i))]
          (if (= 1 (count g))
            (recur (rest is) (bit-or dbm bit) nbm kids (conj inl (first g)))
            (let [h0 (first (first g))
                  child (if (or (>= shift 30) (every? #(= h0 (first %)) g))
                          (write-collision-node! ctx h0 g)
                          (build-map-node ctx g (+ shift 5)))]
              (recur (rest is) dbm (bit-or nbm bit) (conj kids child) inl))))))))

(defn- write-map-header! [ctx cnt root]
  (let [so (alloc! ctx 12) a (blk (:d ctx) so)]
    (mmap/u8! a 237) (mmap/u8! (+ a 1) 1) (mmap/u16! (+ a 2) 0) (mmap/i32! (+ a 4) cnt) (mmap/i32! (+ a 8) root)
    so))

(defn- enc-key [ctx k]
  (let [[ka kl] (enc-scalar (:d ctx) k)] [(murmur3 ka kl) ka kl]))

(defn- write-map! [ctx m]
  (if (empty? m)
    (write-map-header! ctx 0 NIL)
    (let [entries (mapv (fn [[k v]] (let [[kh ka kl] (enc-key ctx k) [va vl] (enc-value ctx v)] [kh ka kl va vl])) m)]
      (write-map-header! ctx (count m) (build-map-node ctx entries 0)))))

(defn- map-get-raw
  "The value KV of key encoding (kh ka kl) in the HAMT at `root`: [vaddr vlen], or nil."
  [d root kh ka kl]
  (loop [off root shift 0]
    (if (= off NIL)
      nil
      (let [a (blk d off) nt (mmap/u8 a)]
        (cond
          (= nt 1)
          (let [dbm (mmap/i32 (+ a 4)) nbm (mmap/i32 (+ a 8)) bit (node-bit dbm nbm kh shift)]
            (cond (has-bit? nbm bit) (recur (mmap/i32 (+ a 12 (* 4 (get-index nbm bit)))) (+ shift 5))
                  (has-bit? dbm bit)
                  (let [di (get-index dbm bit)]
                    (when (= kh (mmap/i32 (+ a (hashes-start nbm) (* 4 di))))
                      (let [[ka2 kl2 va vl] (kv-at a dbm nbm di)]
                        (when (bytes= ka2 kl2 ka kl) [va vl]))))
                  :else nil))
          (= nt 3)
          (when (= kh (mmap/i32 (+ a 4)))
            (some (fn [[ka2 kl2 va vl]] (when (bytes= ka2 kl2 ka kl) [va vl])) (coll-kvs a)))
          :else nil)))))

;; path copy (map.cljc hamt-assoc / hamt-dissoc and their copy-node-* helpers): every node the walk rewrites is
;; logged as replaced; the answer is [new-root changed? added?]

(defn- with-entry
  "The entries of a node with e inserted at data index di (or replacing it, when replace?)."
  [es di e replace?]
  (vec (concat (subvec es 0 di) [e] (subvec es (if replace? (inc di) di)))))

(declare hamt-assoc)

(defn- assoc-into-bitmap [ctx off a kh ka kl va vl shift]
  (let [dbm (mmap/i32 (+ a 4)) nbm (mmap/i32 (+ a 8)) bit (node-bit dbm nbm kh shift)
        kids (node-children a nbm) es (node-entries a dbm nbm)]
    (cond
      (has-bit? nbm bit)
      (let [ci (get-index nbm bit)
            [nc changed? added?] (hamt-assoc ctx (nth kids ci) kh ka kl va vl (+ shift 5))]
        (if (not changed?)
          [off false false]
          [(write-bitmap-node! ctx dbm nbm (assoc kids ci nc) es) true added?]))

      (has-bit? dbm bit)
      (let [di (get-index dbm bit) [ekh eka ekl eva evl] (nth es di)]
        (if (bytes= eka ekl ka kl)
          (if (bytes= eva evl va vl)
            [off false false]
            [(write-bitmap-node! ctx dbm nbm kids (with-entry es di [kh ka kl va vl] true)) true false])
          (let [sub (if (or (= ekh kh) (>= shift 30))
                      (write-collision-node! ctx kh [[ekh eka ekl eva evl] [kh ka kl va vl]])
                      (build-map-node ctx [[ekh eka ekl eva evl] [kh ka kl va vl]] (+ shift 5)))
                ndbm (bit-xor dbm bit) nnbm (bit-or nbm bit) nci (get-index nnbm bit)]
            [(write-bitmap-node! ctx ndbm nnbm (vec (concat (subvec kids 0 nci) [sub] (subvec kids nci)))
                                 (vec (concat (subvec es 0 di) (subvec es (inc di)))))
             true true])))

      :else
      (let [di (get-index dbm bit)]
        [(write-bitmap-node! ctx (bit-or dbm bit) nbm kids (with-entry es di [kh ka kl va vl] false)) true true]))))

(defn- assoc-into-collision [ctx off a kh ka kl va vl shift]
  (let [ch (mmap/i32 (+ a 4)) es (mapv (fn [[x y z w]] [ch x y z w]) (coll-kvs a))]
    (if (= kh ch)
      (let [i (first (keep-indexed (fn [i [_ eka ekl]] (when (bytes= eka ekl ka kl) i)) es))]
        (cond (nil? i) [(write-collision-node! ctx kh (conj es [kh ka kl va vl])) true true]
              (let [[_ _ _ eva evl] (nth es i)] (bytes= eva evl va vl)) [off false false]
              :else [(write-collision-node! ctx kh (assoc es i [kh ka kl va vl])) true false]))
      (if (>= shift 30)
        [(write-collision-node! ctx ch (conj es [kh ka kl va vl])) true true]
        (let [b1 (bitpos ch shift) b2 (bitpos kh shift)]
          (if (= b1 b2)
            (let [[nc _ _] (hamt-assoc ctx off kh ka kl va vl (+ shift 5))]
              [(write-bitmap-node! ctx 0 b1 [nc] []) true true])
            [(write-bitmap-node! ctx b2 b1 [off] [[kh ka kl va vl]]) true true]))))))

(defn- hamt-assoc [ctx off kh ka kl va vl shift]
  (if (= off NIL)
    [(write-bitmap-node! ctx (bitpos kh shift) 0 [] [[kh ka kl va vl]]) true true]
    (let [a (blk (:d ctx) off) nt (mmap/u8 a)]
      (cond (= nt 1) (assoc-into-bitmap ctx off a kh ka kl va vl shift)
            (= nt 3) (assoc-into-collision ctx off a kh ka kl va vl shift)
            :else [off false false]))))

(defn- hamt-dissoc [ctx off kh ka kl shift]
  (if (= off NIL)
    [off false]
    (let [a (blk (:d ctx) off) nt (mmap/u8 a)]
      (cond
        (= nt 1)
        (let [dbm (mmap/i32 (+ a 4)) nbm (mmap/i32 (+ a 8)) bit (node-bit dbm nbm kh shift)
              kids (node-children a nbm) es (node-entries a dbm nbm)]
          (cond
            (has-bit? nbm bit)
            (let [ci (get-index nbm bit) [nc removed?] (hamt-dissoc ctx (nth kids ci) kh ka kl (+ shift 5))]
              (if removed?
                [(write-bitmap-node! ctx dbm nbm (assoc kids ci nc) es) true]
                [off false]))
            (has-bit? dbm bit)
            (let [di (get-index dbm bit) [_ eka ekl] (nth es di)]
              (if (bytes= eka ekl ka kl)
                (let [ndbm (bit-xor dbm bit)]
                  (if (and (= 0 ndbm) (= 0 nbm))
                    [NIL true]
                    [(write-bitmap-node! ctx ndbm nbm kids (vec (concat (subvec es 0 di) (subvec es (inc di))))) true]))
                [off false]))
            :else [off false]))
        (= nt 3)
        (let [ch (mmap/i32 (+ a 4)) es (coll-kvs a)
              i (when (= kh ch) (first (keep-indexed (fn [i [eka ekl]] (when (bytes= eka ekl ka kl) i)) es)))]
          (cond (nil? i) [off false]
                (= 1 (count es)) [NIL true]
                :else [(write-collision-node! ctx kh (mapv (fn [[x y z w]] [ch x y z w])
                                                          (concat (subvec es 0 i) (subvec es (inc i)))))
                       true]))
        :else [off false]))))

;; ── the HAMT set (set.cljc): node [1][0][0:u16][data_bm][node_bm] children values; collision [2][cnt][0][hash][0]
;;    values; values are [len:u32][bytes]; header [0xEE][flags 1][pad][count][root] ──────────────────────────────

(defn- write-set-bitmap-node! [ctx dbm nbm children vals]
  (let [vt (reduce (fn [s [_ _ vl]] (+ s 4 vl)) 0 vals)
        cc (count children)
        so (alloc! ctx (+ 12 (* 4 cc) vt))
        a (blk (:d ctx) so)]
    (mmap/u8! a 1) (mmap/u8! (+ a 1) 0) (mmap/u16! (+ a 2) 0) (mmap/i32! (+ a 4) dbm) (mmap/i32! (+ a 8) nbm)
    (dotimes [i cc] (mmap/i32! (+ a 12 (* 4 i)) (nth children i)))
    (reduce (fn [p [_ va vl]] (mmap/i32! p vl) (mmap/copy! (+ p 4) va vl) (+ p 4 vl)) (+ a 12 (* 4 cc)) vals)
    so))

(defn- write-set-collision! [ctx vh vals]
  (let [vt (reduce (fn [s [_ _ vl]] (+ s 4 vl)) 0 vals)
        so (alloc! ctx (+ 12 vt))
        a (blk (:d ctx) so)]
    (mmap/u8! a 2) (mmap/u8! (+ a 1) (count vals)) (mmap/u16! (+ a 2) 0) (mmap/i32! (+ a 4) vh) (mmap/i32! (+ a 8) 0)
    (reduce (fn [p [_ va vl]] (mmap/i32! p vl) (mmap/copy! (+ p 4) va vl) (+ p 4 vl)) (+ a 12) vals)
    so))

(defn- build-set-node
  "hamt-conj's trie in bulk: one value inline, two or more pushed a level down — set.cljc compares no hashes, so
   equal hashes ride down to shift 30, where a collision node takes them."
  [ctx vals shift]
  (let [groups (group-by #(mask-hash (first %) shift) vals)
        idxs (sort (keys groups))]
    (loop [is idxs dbm 0 nbm 0 kids [] inl []]
      (if (empty? is)
        (write-set-bitmap-node! ctx dbm nbm kids inl)
        (let [i (first is) g (get groups i) bit (s32 (bit-shift-left 1 i))]
          (if (= 1 (count g))
            (recur (rest is) (bit-or dbm bit) nbm kids (conj inl (first g)))
            (recur (rest is) dbm (bit-or nbm bit)
                   (conj kids (if (>= shift 30) (write-set-collision! ctx (first (first g)) g)
                                  (build-set-node ctx g (+ shift 5))))
                   inl)))))))

(defn- write-set! [ctx s]
  ;; a set's elements are keys in the HAMT's sense — hashed and compared by their bytes — so a collection element is
  ;; flat, not a pointer (FORMAT-DECISIONS.md §3: eve.set encodes elements with the key encoder on every host)
  (let [vals (mapv (fn [v] (let [[va vl] (enc-scalar (:d ctx) v)] [(murmur3 va vl) va vl])) s)
        root (if (empty? vals) NIL (build-set-node ctx vals 0))
        so (alloc! ctx 12) a (blk (:d ctx) so)]
    (mmap/u8! a 238) (mmap/u8! (+ a 1) 1) (mmap/u16! (+ a 2) 0) (mmap/i32! (+ a 4) (count vals)) (mmap/i32! (+ a 8) root)
    so))

;; ── the vector trie (vec.cljc): nodes of 32 i32 slots (NIL-filled); value blocks [len:u32][bytes];
;;    header [0x12][..][cnt@4][shift@8][root@12][tail@16][tail-len@20] ────────────────────────────────────────────

(defn- write-vnode! [ctx offs]
  (let [so (alloc! ctx 128) a (blk (:d ctx) so)]
    (dotimes [i 32] (mmap/i32! (+ a (* 4 i)) (if (< i (count offs)) (nth offs i) NIL)))
    so))

(defn- write-vblock! [ctx [va vl]]
  (let [so (alloc! ctx (+ 4 vl)) a (blk (:d ctx) so)]
    (mmap/i32! a vl) (mmap/copy! (+ a 4) va vl) so))

(defn- write-vec! [ctx v]
  (let [cnt (count v)
        voffs (mapv #(write-vblock! ctx (enc-value ctx %)) v)
        toff (if (< cnt 32) 0 (bit-shift-left (unsigned-bit-shift-right (dec cnt) 5) 5))
        tail (write-vnode! ctx (subvec voffs toff cnt))
        [root sft] (if (= 0 toff)
                     [NIL 5]
                     (loop [nodes (mapv #(write-vnode! ctx (vec %)) (partition-all 32 (subvec voffs 0 toff))) sh 5]
                       (if (<= (count nodes) 32)
                         [(write-vnode! ctx nodes) sh]
                         (recur (mapv #(write-vnode! ctx (vec %)) (partition-all 32 nodes)) (+ sh 5)))))
        so (alloc! ctx 24) a (blk (:d ctx) so)]
    (mmap/u8! a 18) (mmap/u8! (+ a 1) 0) (mmap/u16! (+ a 2) 0)
    (mmap/i32! (+ a 4) cnt) (mmap/i32! (+ a 8) sft) (mmap/i32! (+ a 12) root) (mmap/i32! (+ a 16) tail)
    (mmap/i32! (+ a 20) (- cnt toff))
    so))

;; ── the linked list (list.cljc): node [next][vlen][bytes]; header [0x13][..][cnt@4][head@8] ──────────────────────

(defn- write-list! [ctx l]
  (let [items (vec l)
        head (reduce (fn [nxt v]
                       (let [[va vl] (enc-value ctx v) so (alloc! ctx (+ 8 vl)) a (blk (:d ctx) so)]
                         (mmap/i32! a nxt) (mmap/i32! (+ a 4) vl) (mmap/copy! (+ a 8) va vl) so))
                     NIL (rseq items))
        so (alloc! ctx 12) a (blk (:d ctx) so)]
    (mmap/u8! a 19) (mmap/u8! (+ a 1) 0) (mmap/u16! (+ a 2) 0) (mmap/i32! (+ a 4) (count items)) (mmap/i32! (+ a 8) head)
    so))

(defn- write-coll!
  "A collection written to the slab: [pointer-tag header-offset]."
  [ctx v]
  (cond (map? v) [16 (write-map! ctx v)]
        (set? v) [17 (write-set! ctx v)]
        (list? v) [19 (write-list! ctx v)]
        :else [18 (write-vec! ctx (vec v))]))

;; ── reading a collection whole ───────────────────────────────────────────────────────────────────────────────────

(defn- map-reduce-kv [d off f init]
  (if (= off NIL)
    init
    (let [a (blk d off) nt (mmap/u8 a)]
      (cond
        (= nt 1) (let [dbm (mmap/i32 (+ a 4)) nbm (mmap/i32 (+ a 8))
                       acc (reduce (fn [acc [_ ka kl va vl]] (f acc (dec-value d ka kl) (dec-value d va vl)))
                                   init (node-entries a dbm nbm))]
                   (reduce (fn [acc c] (map-reduce-kv d c f acc)) acc (node-children a nbm)))
        (= nt 3) (reduce (fn [acc [ka kl va vl]] (f acc (dec-value d ka kl) (dec-value d va vl))) init (coll-kvs a))
        :else init))))

(defn- set-vals [a nbm dbm]
  (let [dc (popcount dbm)]
    (loop [i 0 p (+ a 12 (* 4 (popcount nbm))) acc []]
      (if (>= i dc) acc (let [vl (mmap/i32 p)] (recur (inc i) (+ p 4 vl) (conj acc [(+ p 4) vl])))))))

(defn- set-reduce [d off f init]
  (if (= off NIL)
    init
    (let [a (blk d off) nt (mmap/u8 a)]
      (cond
        (= nt 1) (let [dbm (mmap/i32 (+ a 4)) nbm (mmap/i32 (+ a 8))
                       acc (reduce (fn [acc [va vl]] (f acc (dec-value d va vl))) init (set-vals a nbm dbm))]
                   (reduce (fn [acc c] (set-reduce d c f acc)) acc (node-children a nbm)))
        (= nt 2) (let [cnt (mmap/u8 (+ a 1))]
                   (loop [i 0 p (+ a 12) acc init]
                     (if (>= i cnt) acc (let [vl (mmap/i32 p)] (recur (inc i) (+ p 4 vl) (f acc (dec-value d (+ p 4) vl)))))))
        :else init))))

(defn- vec-nth [d cnt shift root tail n]
  (let [toff (if (< cnt 32) 0 (bit-shift-left (unsigned-bit-shift-right (dec cnt) 5) 5))
        voff (if (>= n toff)
               (mmap/i32 (+ (blk d tail) (* 4 (- n toff))))
               (loop [node root sh shift]
                 (let [idx (bit-and (unsigned-bit-shift-right n sh) 31)
                       c (mmap/i32 (+ (blk d node) (* 4 idx)))]
                   (if (= sh 0) c (recur c (- sh 5))))))]
    (when (not= voff NIL)
      (let [a (blk d voff)] (dec-value d (+ a 4) (mmap/i32 a))))))

(defn read-coll
  "The collection whose header block is at slab offset so, read whole."
  [d so]
  (let [a (blk d so) t (mmap/u8 a)]
    (case t
      237 (map-reduce-kv d (mmap/i32 (+ a 8)) assoc {})
      238 (set-reduce d (mmap/i32 (+ a 8)) conj #{})
      18 (let [cnt (mmap/i32 (+ a 4)) sh (mmap/i32 (+ a 8)) r (mmap/i32 (+ a 12)) tl (mmap/i32 (+ a 16))]
           (mapv #(vec-nth d cnt sh r tl %) (range cnt)))
      19 (let [cnt (mmap/i32 (+ a 4))]
           (loop [p (mmap/i32 (+ a 8)) i 0 acc []]
             (if (or (>= i cnt) (= p NIL))
               (apply list acc)
               (let [b (blk d p)] (recur (mmap/i32 b) (inc i) (conj acc (dec-value d (+ b 8) (mmap/i32 (+ b 4)))))))))
      (throw (ex-info (str "eve-disk: collection header type " t " is not read here") {:type t :so so})))))

(defn- c6-cap
  "The capacity of the class-6 block at data-relative offset off: its live descriptor's D_CAP (the block's whole span,
   8-rounded), 0 when no live descriptor names it."
  [d off]
  (let [dt (c6-dt d) mx (c6-max d)]
    (loop [i 0]
      (cond (>= i mx) 0
            (and (= 1 (desc-ld d dt i D_STATUS)) (= off (desc-ld d dt i D_OFF))) (desc-ld d dt i D_CAP)
            :else (recur (inc i))))))

(defn- block-bytes
  "The bytes the block at slab-qualified offset so spans: its class's size, or a class-6 block's capacity."
  [d so]
  (let [ci (so-class so)]
    (if (< ci 6) (nth SIZES ci) (c6-cap d (so-block so)))))

(defn- read-root
  "The value an atom slot's pointer names (atom.cljc jvm-read-root-value): nil for NIL and the claimed sentinel. A
   scalar root is the block [0x01][EVE bytes] write-root! allocated (inc el) bytes for; its EVE bytes are read over the
   block's span past the lead byte — a class-6 block's capacity from its descriptor (before, the span was read as
   (nth (conj SIZES 1) 6) = 1, so a scalar root over 1 KiB, a long string, read back nil: B0's K2)."
  [d ptr]
  (if (or (= ptr NIL) (= ptr CLAIMED))
    nil
    (let [a (blk d ptr) t (mmap/u8 a)]
      (cond (= t 1) (dec-value d (+ a 1) (- (block-bytes d ptr) 1))
            ;; an atom as another atom's whole value (FORMAT-DECISIONS §13; eve.tally root-kind 0x21): its handle
            (= t ATOM_KIND) (atom-handle-at d ptr)
            :else (read-coll d ptr)))))

(defn- write-root!
  "A value as an atom root (jvm-resolve-new-ptr): nil -> NIL, a collection -> its header, a scalar -> a block
   [0x01][EVE bytes], an atom (FORMAT-DECISIONS §13) -> its block — the root pointer names it, as an eve value's
   header is named. The slot's hold of it is the swap's own (eve.tally hold-root!: the block is counted, so the hold is
   one increment whatever kind the tally reads it as), so this store needs no :atom kind."
  [ctx v]
  (cond (nil? v) NIL
        (atom-handle? v) (atom-ref-block (:d ctx) v)
        (eve-coll? v) (second (write-coll! ctx v))
        :else (let [[ea el] (enc-scalar (:d ctx) v) so (alloc! ctx (inc el)) a (blk (:d ctx) so)]
                (mmap/u8! a 1) (mmap/copy! (+ a 1) ea el) so)))

;; ── .root: worker slots, epochs, heartbeats (atom.cljc) ──────────────────────────────────────────────────────────

(defn- ws-addr [d slot f] (root-addr d (+ WORKERS_START (* slot WORKER_SIZE) f)))

(defn- write-heartbeat! [d slot]
  (let [now (long (System/currentTimeMillis))]
    (mmap/store-i32! (ws-addr d slot 8) (s32 now))
    (mmap/store-i32! (ws-addr d slot 12) (quot now 4294967296))))

(defn- stale? [d slot]
  (let [lo (u32 (mmap/load-i32 (ws-addr d slot 8))) hi (mmap/load-i32 (ws-addr d slot 12))]
    (> (- (System/currentTimeMillis) (+ (* hi 4294967296) lo)) HEARTBEAT_MS)))

(defn- claim-worker-slot! [d]
  (or (loop [i 0]
        (when (< i MAX_WORKERS)
          (if (= 0 (mmap/cas-i32! (ws-addr d i 0) 0 1))
            (do (write-heartbeat! d i) (mmap/store-i32! (ws-addr d i 4) 0) i)
            (recur (inc i)))))
      (loop [i 0]
        (when (< i MAX_WORKERS)
          (if (and (= 1 (mmap/load-i32 (ws-addr d i 0))) (stale? d i) (= 1 (mmap/cas-i32! (ws-addr d i 0) 1 1)))
            (do (write-heartbeat! d i) (mmap/store-i32! (ws-addr d i 4) 0) i)
            (recur (inc i)))))
      (throw (ex-info "eve-disk: no free worker slot in .root" {}))))

;; ── the exclusive hold (FORMAT-DECISIONS.md §1; eve atom.cljc enter-inflight! / leave-inflight!) ─────────────────
;; This host is lock-free (wasm atomics, sequentially consistent): every write to the domain — a worker-slot claim,
;; an atom-slot claim, a swap attempt, a flush of retired blocks — is counted into ROOT_INFLIGHT, and backs off while
;; a lock-only host (bb) holds the domain in ROOT_HOLD. Each side writes its word before reading the other's, so of a
;; held write and an in-flight one at least one sees the other and yields. MEASURED before (main 3cf77f1b, eve
;; unified, 1:45 AM ET 2026-10-16): contention-all-runtimes (2 JVM + 2 Node + 2 bb + 2 wasm) errored, the JVM reading
;; a corrupted value (NullPointerException), every scenario without both bb and wasm passing.

(defn- inflight-corrupt! [d op old]
  (throw (ex-info "eve-disk: exclusive-hold protocol: ROOT_INFLIGHT count is corrupt"
                  {:op op :inflight-before old :hold (mmap/load-i32 (root-addr d ROOT_HOLD))})))

(defn- hold-stale?
  "A hold whose holder's heartbeat is HEARTBEAT_MS old, or a joining or recovering hold (no slot yet) watched that long
   (eve.atom hold-holder-stale?). MEASURED before (2026-12-02): HOLD_RECOVERING read as slot 257's heartbeat, a word
   past the worker table, so a waiter could clear an eve joiner's recovery hold while it recovered."
  [d hold waited-ms]
  (if (or (= hold HOLD_JOINING) (= hold HOLD_RECOVERING)) (> waited-ms HEARTBEAT_MS) (stale? d (dec hold))))

(defn- wait-hold-clear!
  "Spin, then sleep, until ROOT_HOLD is 0; a dead holder's hold is cleared."
  [d]
  (let [t0 (System/currentTimeMillis)]
    (loop [i 0]
      (let [hold (mmap/load-i32 (root-addr d ROOT_HOLD))]
        (when (not= 0 hold)
          (if (and (> i 1000) (hold-stale? d hold (- (System/currentTimeMillis) t0)))
            (mmap/cas-i32! (root-addr d ROOT_HOLD) hold 0)
            (do (when (> i 100) (Thread/sleep 1))
                (recur (inc i)))))))))

(defn- enter-inflight! [d]
  (loop []
    (let [old (mmap/add-i32! (root-addr d ROOT_INFLIGHT) 1)]
      (when (neg? old) (inflight-corrupt! d :enter old)))
    (when (not= 0 (mmap/load-i32 (root-addr d ROOT_HOLD)))
      (mmap/add-i32! (root-addr d ROOT_INFLIGHT) -1)
      (wait-hold-clear! d)
      (recur))))

(defn- leave-inflight! [d]
  (let [old (mmap/add-i32! (root-addr d ROOT_INFLIGHT) -1)]
    (when (< old 1) (inflight-corrupt! d :leave old))))

(defn- with-write
  "(f) as a write to the domain: in flight, never under a hold."
  [d f]
  (enter-inflight! d)
  (try (f) (finally (leave-inflight! d))))

(defn- pin! [d]
  (write-heartbeat! d (:slot d))
  (mmap/store-i32! (ws-addr d (:slot d) 4) (mmap/load-i32 (root-addr d ROOT_EPOCH))))

(defn- unpin! [d] (mmap/store-i32! (ws-addr d (:slot d) 4) 0))

(defn- min-safe-epoch [d]
  (loop [i 0 r nil]
    (if (>= i MAX_WORKERS)
      r
      (let [st (mmap/load-i32 (ws-addr d i 0)) e (mmap/load-i32 (ws-addr d i 4))]
        (if (and (= st 1) (not= e 0) (not (stale? d i)))
          (recur (inc i) (if (nil? r) e (min r e)))
          (recur (inc i) r))))))

(defn- park-fn
  "This participant's park!: a block whose count reached 0 queued on its zero queue at the epoch now."
  [d]
  (fn [off kind] (swap! (:retire d) conj {:off off :kind kind :epoch (mmap/load-i32 (root-addr d ROOT_EPOCH))})))

(defn- flush-retires!
  "jvm-try-flush-retires!, throttled: the zero queue's blocks still at 0 that every pinned reader has passed freed,
   and what they referenced let go (eve.tally/flush!)."
  ([d] (flush-retires! d false))
  ([d force?]
   (let [now (System/currentTimeMillis) q @(:retire d)]
     (when (or force? (> (- now @(:flush-ts d)) FLUSH_INTERVAL_MS) (> (count q) FLUSH_QUEUE_THRESHOLD))
       (reset! (:flush-ts d) now)
       (tally/flush! (:sio d) (:retire d)
                     (fn [] (mmap/load-i32 (root-addr d ROOT_EPOCH)))
                     (fn [] (min-safe-epoch d)))))))

;; ── the domain ──────────────────────────────────────────────────────────────────────────────────────────────────

(defn- open-files [base create?]
  (let [wb (window-bytes)
        opt (fn [min] {:min (if create? min 0) :create? create?})]
    {:root (vm/map-file! (str base ".root") (root-window-bytes) (opt ROOT_BYTES))
     :rmap (vm/map-file! (str base ".rmap") 1048576 {:min RMAP_BYTES :create? true})
     :data (mapv (fn [i] (vm/map-file! (str base ".slab" i) wb (opt (+ 64 (nth INIT_CAPS i))))) (range 6))
     :bm (mapv (fn [i] (vm/map-file! (str base ".slab" i ".bm") 1048576
                                      (opt (bitmap-bytes (quot (nth INIT_CAPS i) (nth SIZES i)))))) (range 6))
     ;; each class's descriptor columns (eve data.cljc: COUNT, FLAGS and POINTER, each its own file beside the .bm,
     ;; {base}.slabN.desc-count / .desc-flags / .desc-pointer, entry i block i's), created when a domain has none
     ;; (zero bytes: every entry virgin), extended with its class
     :desc (mapv (fn [i] (mapv (fn [col] (vm/map-file! (str base ".slab" i col) (desc-col-bytes (quot wb (nth SIZES i)))
                                                       {:min (desc-col-bytes (quot (nth INIT_CAPS i) (nth SIZES i)))
                                                        :create? true}))
                               DESC_COLS))
                 (range 6))
     :c6 (vm/map-file! (str base ".slab6") (c6-window-bytes) (opt 1)) }))

(defn- init-files!
  "jvm-open-mmap-domain!: every header written over freshly created files (the files' bytes are zero)."
  [f]
  (dotimes [i 6]
    (let [a (:addr (nth (:data f) i)) blocks (quot (nth INIT_CAPS i) (nth SIZES i))]
      (mmap/store-i32! a SLAB_MAGIC) (mmap/store-i32! (+ a 4) (nth SIZES i)) (mmap/store-i32! (+ a HDR_TOTAL) blocks)
      (mmap/store-i32! (+ a HDR_FREE) blocks) (mmap/store-i32! (+ a HDR_CURSOR) 0) (mmap/store-i32! (+ a 20) i)
      (mmap/store-i32! (+ a HDR_BITMAP_OFF) 0) (mmap/store-i32! (+ a HDR_DATA_OFF) 64)))
  (let [w (:c6 f) a (:addr w)
        dt 64 doff (* 16 (quot (+ dt (* C6_MAX_DESC DESC_COL_BYTES) 15) 16))]
    (vm/extend-file! w (+ doff C6_INIT_DATA))
    (mmap/store-i32! a SLAB_MAGIC) (mmap/store-i32! (+ a 4) 1) (mmap/store-i32! (+ a HDR_TOTAL) C6_MAX_DESC)
    (mmap/store-i32! (+ a HDR_FREE) 1) (mmap/store-i32! (+ a HDR_CURSOR) 0) (mmap/store-i32! (+ a 20) 6)
    (mmap/store-i32! (+ a HDR_BITMAP_OFF) dt) (mmap/store-i32! (+ a HDR_DATA_OFF) doff)
    (mmap/store-i64! (+ a C6_DATA_SIZE) C6_INIT_DATA)
    ;; descriptor 0 in column form: STATUS at the columns' base, each other field in its own column
    (let [d0 (+ a dt) cn (* C6_MAX_DESC 4)]
      (mmap/store-i32! d0 0) (mmap/store-i32! (+ d0 cn) 0) (mmap/store-i32! (+ d0 (* 3 cn)) 0)
      (mmap/store-i32! (+ d0 cn 4) C6_INIT_DATA) (mmap/store-i32! (+ d0 (* 5 cn)) -1) (mmap/store-i32! (+ d0 (* 4 cn)) 0)
      (mmap/store-i32! (+ d0 (* 6 cn)) 0))
    (loop [i 1]
      (when (< i C6_MAX_DESC)
        (mmap/store-i32! (+ a dt (* i 4)) -1) (mmap/store-i32! (+ a dt (* C6_MAX_DESC 16) (* i 4)) 0)
        (recur (inc i)))))
  (let [r (:addr (:root f))]
    (mmap/store-i32! (+ r 4) 0) (mmap/store-i32! (+ r ROOT_EPOCH) 1)
    (mmap/store-i32! (+ r 16) ATOM_TABLE) (mmap/store-i32! (+ r ROOT_SLOT_CAP) MAX_ATOMS) (mmap/store-i32! (+ r ROOT_SLOT_HINT) 1)
    (dotimes [s MAX_WORKERS] (mmap/store-i32! (+ r WORKERS_START (* s WORKER_SIZE)) 0))
    (mmap/store-i32! (+ r ATOM_TABLE_HDR) 1096044365) (mmap/store-i32! (+ r ATOM_TABLE_HDR 4) 0)   ;; 'ATOM'
    (dotimes [s MAX_ATOMS] (mmap/store-i32! (+ r ATOM_TABLE (* 8 s)) NIL) (mmap/store-i32! (+ r ATOM_TABLE (* 8 s) 4) 0))
    (mmap/store-i32! r ROOT_MAGIC_V2)))

(declare with-recovery-hold domain-live? jlog-recover!)

(defn join!
  "The eve domain at host path `base`: joined when its .root exists, else created (persistent-atom-domain). A journaled
   domain (one with a <base>.jlog) no live process holds is recovered from its log first, as eve's joiner recovers it."
  [base]
  (let [root? (vm/try-map-file! (str base ".root") 1048576 {})
        _ (when root? (vm/unmap! root?))
        f (open-files base (nil? root?))]
    (if (nil? root?)
      (init-files! f)
      (when (not= ROOT_MAGIC_V2 (mmap/load-i32 (:addr (:root f))))
        (throw (ex-info "eve-disk: .root has the wrong magic (an old format?)" {:base base}))))
    (let [d (merge f {:base base
                      :scratch (vm/scratch! 4194304) :scratch-top (atom 0)
                      :totals (atom [0 0 0 0 0 0])
                      :c6-data-off (atom (mmap/load-i32 (+ (:addr (:c6 f)) HDR_DATA_OFF)))
                      :c6-size (atom 0)
                      :retire (atom []) :flush-ts (atom 0)})
          _ (refresh! d)
          ;; eve's slab context over the same mapped files (classes 0-5 with their .bm and .desc, class 6): eve.tally
          ;; reads, counts and frees through it
          d (assoc d :sio (alloc/make-jvm-slab-ctx (conj (mapv :addr (:data f)) (:addr (:c6 f)))
                                                   (conj (mapv :addr (:bm f)) nil)
                                                   nil nil nil
                                                   ;; eve's [count flags pointer] triple a class (alloc.cljc
                                                   ;; make-jvm-slab-ctx desc-regions-vec), none for class 6
                                                   (conj (mapv (fn [t] (mapv :addr t)) (:desc f)) nil)))
          ;; a journaled domain (its <base>.jlog: eve's persistent-atom-domain makes one by default) is written through
          ;; its commit log, opened by eve.jlog itself
          jlp (str base ".jlog")
          jprobe (vm/try-map-file! jlp 4096 {})
          _ (when jprobe (vm/unmap! jprobe))]
      (if jprobe
        ;; eve.atom jlog-open!'s joiner: under the recovery hold, a live domain is joined as it stands (its log opened,
        ;; then a slot claimed as any write claims one); a domain no process holds is recovered first and this
        ;; process's slot claimed inside the hold (jlog-recover!)
        (let [r (with-recovery-hold d (fn [] (when (not (domain-live? d)) (jlog-recover! d jlp))))]
          (if r
            (assoc d :slot (:slot r) :journal {:log (:log r)})
            (let [log (jlog/open jlp HEARTBEAT_MS nil)]
              (assoc d :slot (with-write d #(claim-worker-slot! d)) :journal {:log log}))))
        (assoc d :slot (with-write d #(claim-worker-slot! d)))))))

(declare jlog-checkpoint!)

(defn flush!
  "eve.atom flush-zero-queue!: the zero queue flushed now, unthrottled — its blocks still at 0 that every pinned reader
   has passed freed, and what they referenced let go (eve.tally/flush!). A write parks what it let go and the flush is
   throttled (FLUSH_INTERVAL_MS, FLUSH_QUEUE_THRESHOLD), so a count read right after a write is read after one (eve's
   test/eve/atom_block_test.cljc reads its counts after a flush, as this host's tests do)."
  [d]
  (with-write d #(flush-retires! d true))
  nil)

(defn close!
  "close-atom-domain!: the zero queue flushed where no reader is pinned (the rest stay — eve leaks them the same way
   on close); a journaled domain anchors its log as it closes (eve.atom journal-checkpoint!: jlog-checkpoint!, then the
   reader map and the root forced); then the worker slot released."
  [d]
  (with-write d #(flush-retires! d true))
  (when (:journal d)
    (jlog-checkpoint! d)
    (doseq [w [(:rmap d) (:root d)]] (vm/sync! (:addr w) (min (:len w) (vm/file-size w)))))
  (mmap/store-i32! (ws-addr d (:slot d) 4) 0)
  (mmap/store-i32! (ws-addr d (:slot d) 0) 0)
  nil)

;; ── atoms: the slot table and swap!'s CAS loop (atom.cljc jvm-mmap-swap!) ──────────────────────────────────────────

(defn- slot-ptr [d slot] (root-addr d (+ ATOM_TABLE (* 8 slot))))

(defn- ptr-addr
  "Where the root pointer of the atom at loc lives (eve.atom ptr-cell): a slot's first word in the root's table, or a
   block's +4 word in its class-0 slab file (FORMAT-DECISIONS §13). The address is computed per access, as eve's is."
  [d loc]
  (if (block-loc? loc) (+ (blk d (loc-block loc)) ATOM_BLOCK_PTR) (slot-ptr d loc)))

(defn- backoff! [attempt]
  (when (> attempt 3)
    (Thread/sleep (inc (rand-int (min (bit-shift-left 1 (min (- attempt 3) 3)) 8))))))

(defn- root-ptr
  "The atom's root pointer — loaded under the caller's pin — with the slab classes re-checked for growth behind the
   load (eve patch 0004's order): the refresh before the pin can miss a class another process grew, allocated from
   and published under this root in between, and a block past this process's window must be refused, not read. loc
   is a slot or a block (ptr-addr)."
  [d loc]
  (let [p (mmap/load-i32 (ptr-addr d loc))]
    (refresh! d)
    p))

;; ── the commit log of a journaled domain (eve.jlog; eve doc/jlog-redo-spec.md) ─────────────────────────────────────
;; eve's disk domains are journaled by default (persistent-atom-domain: <base>.jlog, a ring of 4 KiB record slots), and
;; a recovery — an open no live process holds — folds the newest ANCHOR and the records after it over the root's table
;; and the atom blocks' root words. So this participant journals every commit as eve.atom's writer does, through eve's
;; own eve.jlog (over eve.region on this host's mapped windows): the seq reserved after the old root is read and before
;; the CAS (log order extends happens-before), a lost CAS's reservation written ABORT, a won one's record written — its
;; delta [loc old new hash] keyed by the slot, or by the block as (- -1 block) for a block atom (FORMAT-DECISIONS §13), and
;; its redo (the new blocks' bytes, flags and pointer column; the rows its holds touched) or, for a commit allocating in
;; the coalesced class, NOREDO after a force — then the wait until the prefix watermark passes it (the record durable),
;; and only then the old root let go. A block atom's making is a COMMIT keyed by the block (old CLAIMED, new NIL) whose
;; redo is the block itself, durable before the atom can be named. A reservation past half the ring checkpoints first,
;; and close! checkpoints as eve's close does.

(defn- jl [d] (:log (:journal d)))

(declare jlog-reserve!)

(defn- loc-name-hash
  "The name hash of the atom at loc: a slot's second word, a block's +8 word (eve.atom atom-name-hash)."
  [d loc]
  (if (block-loc? loc)
    (mmap/load-i32 (+ (blk d (loc-block loc)) ATOM_BLOCK_HASH))
    (mmap/load-i32 (+ (slot-ptr d loc) 4))))

(defn- force-domain!
  "Every window of the domain forced to its file (the host's msync): eve.atom jlog-force-domain!'s whole-domain force."
  [d]
  (doseq [w (concat [(:root d) (:c6 d)] (:data d) (:bm d) (apply concat (:desc d)))]
    (vm/sync! (:addr w) (min (:len w) (vm/file-size w)))))

(defn- jl-stale [d] (fn [w] (stale? d w)))

(defn- jlog-await!
  "Return once the log's prefix watermark has passed seq (eve.jlog/await-durable!: this process forces what is ready; a
   dead writer's hole is voided after a whole-domain force)."
  [d seq]
  (jlog/await-durable! (jl d) seq (jl-stale d) HEARTBEAT_MS (fn [] (force-domain! d))))

(defn- jlog-write!
  "Write the record of the cnt seqs from seq this process reserved (body split over them, each part its own CRC-checked
   record) and release the slots (eve.atom jlog-write!). false when a resolver voided a slot of the run first (this
   process was judged dead while alive): what it won is written ABORT."
  [d seq kind label body cnt]
  (let [log (jl d)
        me (:slot d)
        seqs (mapv (fn [i] (i32/i32 (+ seq i))) (range cnt))
        won (mapv (fn [x] (jlog/claim-seal! log x me)) seqs)
        ok? (every? true? won)
        parts (if (and ok? (> cnt 1)) (jlog/split-body body cnt) [body])]
    (dotimes [i cnt]
      (let [x (nth seqs i)]
        (when (nth won i)
          (jlog/write-slot! log x (if ok?
                                    (jlog/encode-record x kind label (:nonce log) (inc me) (nth parts i) (jlog/part-word i cnt))
                                    (jlog/encode-record x jlog/K_ABORT 0 (:nonce log) (inc me) nil)))
          (jlog/release! log x))))
    ok?))

(defn- reads-as-atom?
  "Is so allocated and does it read as the atom block of name hash h (kind byte 0x21; eve.atom reads-as-atom?)?"
  [d so h]
  (and (= 0 (so-class so)) (alloc/allocated? (:sio d) so)
       (= ATOM_KIND (mmap/u8 (blk d so))) (= h (mmap/load-i32 (+ (blk d so) ATOM_BLOCK_HASH)))))

(defn- jlog-checkpoint!
  "A checkpoint (eve.atom jlog-checkpoint!): reserve a run of seqs as wide as the anchor can be, wait until every seq
   before it is durable, force the whole domain, then write an ANCHOR there — the newest anchor's table folded with every
   delta between, and a statement of every live block atom's root word (BLK1: the newest anchor's statements folded with
   the deltas keyed by block, less the atoms the tally freed) — wait until it is durable and advance the anchor."
  [d]
  (let [log (jl d)
        bound (+ (count (jlog/anchor-blocks (jlog/read-anchor log (jlog/anchor-seq log)))) (:n log))
        cnt (jlog/parts-for (jlog/anchor-max-bytes bound))
        _ (when (> cnt (quot (:n log) 2))
            (throw (ex-info (str "eve.jlog: an anchor stating this domain's block atoms takes " cnt " slots, past half the log's "
                                 (:n log) ": the domain needs a larger :jlog-slots")
                            {:slots cnt :log-slots (:n log)})))
        seq (jlog-reserve! d true cnt)]
    (jlog-await! d (i32/i32 (dec seq)))
    (force-domain! d)
    (let [a (jlog/anchor-seq log)
          anchor (jlog/read-anchor log a)
          recs (loop [x (i32/i32 (+ a (or (:cnt anchor) 1))) acc []]
                 (if (= x seq) acc (recur (i32/i32 (inc x)) (conj acc (jlog/read-record log x)))))
          lrecs (jlog/logical (remove nil? recs))
          [table label] (jlog/fold anchor lrecs)
          rids (jlog/fold-rids anchor lrecs)
          blocks (into [] (keep (fn [[loc [root h]]] (when (reads-as-atom? d (loc-block loc) h) [loc root h])))
                       (sort-by key (jlog/fold-blocks anchor lrecs)))]
      (when (jlog-write! d seq jlog/K_ANCHOR label (jlog/encode-anchor-body table rids blocks) cnt)
        (jlog-await! d (i32/i32 (+ seq (dec cnt))))
        (jlog/advance-anchor! log seq)))))

(defn- jlog-reserve!
  "This process's next cnt consecutive seqs (the first answered; eve.atom jlog-reserve!). A commit may fill the ring to
   half its slots past the newest anchor; at that mark it runs a checkpoint first (checkpoint? true: the checkpoint's own
   reservation, which may use the other half)."
  [d checkpoint? cnt]
  (let [log (jl d)
        room (if checkpoint? (:n log) (quot (:n log) 2))
        gate (fn [t] (< (i32/i32 (- t (jlog/anchor-seq log))) room))]
    (loop [i 0]
      (let [r (jlog/reserve-run! log (:slot d) cnt (jl-stale d) HEARTBEAT_MS gate)]
        (cond (not= :full r) (:seq r)
              checkpoint? (do (when (> i 100) (Thread/sleep 1)) (recur (inc i)))
              :else (do (jlog-checkpoint! d) (recur (inc i))))))))

(defn- desc-word [row k] (slab/region-load-i32 (nth row k) (nth row (inc k))))

(defn- jlog-plan
  "How a commit is logged, decided before its CAS, after the hold of its new root (eve.atom jlog-plan): {:cnt :kept
   :pins} — kept the blocks the attempt allocated that a holder took (the new root reaches them), pins the other rows its
   holds touched, cnt the slots their redo takes — or :fallback (NOREDO after a force): an allocation in the coalesced
   class, or a redo past a quarter of the ring."
  [d allocs touches]
  (let [sio (:sio d)
        log (jl d)
        mine (set allocs)]
    (if (some (fn [so] (= 6 (so-class so))) allocs)
      :fallback
      (let [kept (filterv (fn [so] (when-let [row (alloc/desc-row sio so)]
                                     (not= 0 (bit-and (desc-word row 2) tally/F_PUB))))
                          allocs)
            pins (filterv (fn [so] (and (not (contains? mine so)) (alloc/desc-row sio so))) (distinct touches))
            body (+ 24 (reduce + 0 (map (fn [so] (+ 16 (nth SIZES (so-class so)))) kept)) (* 8 (count pins)))
            cnt (max 1 (quot (+ body (dec jlog/REC_MAX_BODY)) jlog/REC_MAX_BODY))]
        (if (> cnt (quot (:n log) 4)) :fallback {:cnt cnt :kept kept :pins pins})))))

(defn- jlog-redo
  "A commit's redo from its plan (eve.atom jlog-redo): [blocks pins] — each kept block with its bytes, flags and pointer
   column (W1-W3); each pinned row (W4)."
  [d kept pins]
  (let [sio (:sio d)]
    [(mapv (fn [so]
             (let [row (alloc/desc-row sio so)]
               {:off so :flags (desc-word row 2) :pointer (desc-word row 4)
                :bytes (slab/read-bytes sio so 0 (nth SIZES (so-class so)))}))
           kept)
     (mapv (fn [so] {:off so :flags 0}) pins)]))

(defn- jlog-commit!
  "A won commit, after its CAS and epoch bump (label): its record over the cnt seqs from seq — COMMIT with the redo, or
   NOREDO for a fallback (forced before its CAS) — then the wait until the watermark passes it, then the old root let go
   (eve.atom jlog-commit!, one commit a boundary). A record a resolver voided (this process judged dead) is replaced by
   a checkpoint, whose forced domain and ANCHOR cover the commit."
  [d seq cnt label loc old-ptr new-ptr plan fallback?]
  (let [sio (:sio d)
        delta {:slot loc :old old-ptr :new new-ptr :hash (loc-name-hash d loc)}
        body (if fallback?
               (jlog/encode-commit-body delta nil nil nil)
               (let [[blocks pins] (jlog-redo d (:kept plan) (:pins plan))] (jlog/encode-commit-body delta blocks pins nil)))]
    (if (jlog-write! d seq (if fallback? jlog/K_NOREDO jlog/K_COMMIT) label body cnt)
      (jlog-await! d (i32/i32 (+ seq (dec cnt))))
      (jlog-checkpoint! d))
    (tally/drop-root! sio old-ptr (park-fn d))))

(defn- jlog-abort!
  "A lost CAS's reservation of cnt slots: an ABORT record in each (the watermark forces them with their neighbours)."
  [d seq cnt]
  (dotimes [i cnt] (jlog-write! d (i32/i32 (+ seq i)) jlog/K_ABORT 0 nil 1)))

(defn- jlog-note-block!
  "An atom block made (FORMAT-DECISIONS §13), its fields written and its count taken: a COMMIT record keyed by the
   block — old CLAIMED, new NIL, its name hash — whose redo is the block itself (its 32 bytes, flags and pointer column),
   durable before the atom is used (eve.atom jlog-note-block!)."
  [d so]
  (let [x (jlog-reserve! d false 1)
        loc (block-loc so)
        [blocks pins] (jlog-redo d [so] [])]
    (jlog-write! d x jlog/K_COMMIT (mmap/load-i32 (root-addr d ROOT_EPOCH))
                 (jlog/encode-commit-body {:slot loc :old CLAIMED :new NIL :hash (loc-name-hash d loc)} blocks pins nil) 1)
    (jlog-await! d x)))

;; ── opening a journaled domain: the recovery hold and recovery (eve.atom jlog-open!, eve-mmap-journal-plan §4.4) ──
;; A joiner takes the recovery hold (ROOT_HOLD = HOLD_RECOVERING: writes and slot claims back off while it is set) and
;; judges the domain's liveness under it. A live domain is joined as it stands. One no process holds is recovered from
;; its log (doc/jlog-redo-spec.md §6): the newest ANCHOR and the prefix after it folded into the root's table, each
;; COMMIT's redo replayed in log order (block bytes, bitmap bits, flags and pointer columns; every row it names pinned
;; at CPERM), the block atoms' root words laid as the anchor states them and as the prefix's deltas keyed by block move
;; them, the domain forced, the table and epoch installed, the records past the prefix voided, the reservation state
;; rebuilt, and a fresh ANCHOR laid down; then this process's slot is claimed inside the hold.

(def ^:private RECOVERY_DRAIN_MS 1000)

(defn- with-recovery-hold
  "Run (f) holding the domain's recovery hold (eve.atom with-recovery-hold*, a lock-free host): taken by CAS once the
   hold is clear (a dead holder's is cleared by wait-hold-clear!), then up to RECOVERY_DRAIN_MS for the writes already
   in flight to finish; the hold let go after (f), whatever it throws."
  [d f]
  (let [h (root-addr d ROOT_HOLD)]
    (loop []
      (wait-hold-clear! d)
      (if (= 0 (mmap/cas-i32! h 0 HOLD_RECOVERING))
        (try
          (let [t0 (System/currentTimeMillis)]
            (loop [i 0]
              (when (and (pos? (mmap/load-i32 (root-addr d ROOT_INFLIGHT)))
                         (< (- (System/currentTimeMillis) t0) RECOVERY_DRAIN_MS))
                (when (> i 100) (Thread/sleep 1))
                (recur (inc i)))))
          (f)
          (finally (mmap/cas-i32! h HOLD_RECOVERING 0)))
        (recur)))))

(defn- domain-live?
  "Any worker slot ACTIVE with a fresh heartbeat: a process holds this domain open right now (eve.atom domain-live?)."
  [d]
  (loop [i 0]
    (cond (>= i MAX_WORKERS) false
          (and (= 1 (mmap/load-i32 (ws-addr d i 0))) (not (stale? d i))) true
          :else (recur (inc i)))))

(defn- lay-block-word!
  "The root word of the atom block at loc set to root where the block still reads as that atom (eve.atom
   lay-block-word!): recovery's write of a word the log states."
  [d loc root h]
  (let [so (loc-block loc)]
    (when (reads-as-atom? d so h)
      (mmap/store-i32! (+ (blk d so) ATOM_BLOCK_PTR) root))))

(defn- replay-block-delta!
  "Recovery's replay of one delta keyed by block, in log order after the redo of the records before it (eve.atom
   replay-block-delta!): the block's +4 word set to the delta's new root — only past the block's newest making record
   (born: block key -> seq) and only where the block still reads as that atom. A making record is its redo alone."
  [d born delta x]
  (let [loc (:slot delta)]
    (when (and (neg? loc)
               (not= (:old delta) CLAIMED)
               (let [b (get born loc)] (or (nil? b) (pos? (i32/i32 (- x b))))))
      (lay-block-word! d loc (:new delta) (:hash delta)))))

(defn- root-table-bytes
  "The root's atom table (jlog/TABLE_BYTES from ATOM_TABLE) as a byte array, what an ANCHOR states: each byte signed,
   as eve.jlog's own arrays hold it (a language-marked namespace has no cast family: unchecked-byte here was `Unable to
   resolve symbol`, MEASURED 2026-12-03 12:49 AM ET compiling eve_disk_jlog_test.vs on ff7d2555465f66ff)."
  [d]
  (let [a (root-addr d ATOM_TABLE) n jlog/TABLE_BYTES b (byte-array n)]
    (loop [i 0] (when (< i n) (aset b i (let [v (mmap/u8 (+ a i))] (if (> v 127) (- v 256) v))) (recur (inc i))))
    b))

(defn- jlog-anchor-fresh!
  "A fresh ANCHOR of the root's table (with rids and block statements, recovery's folds) at the log's tail, written by
   no worker (writer 0), forced, the anchor advanced (eve.atom jlog-anchor-fresh!). Run under the recovery hold."
  [d log rids blocks]
  (let [body (jlog/encode-anchor-body (root-table-bytes d) rids blocks)
        cnt (jlog/parts-for (alength body))
        x (:seq (jlog/reserve-run! log 0 cnt (fn [_] false) HEARTBEAT_MS nil))
        parts (if (> cnt 1) (jlog/split-body body cnt) [body])
        label (mmap/load-i32 (root-addr d ROOT_EPOCH))]
    (dotimes [i cnt]
      (let [s (i32/i32 (+ x i))]
        (jlog/claim-seal! log s 0)
        (jlog/write-slot! log s (jlog/encode-record s jlog/K_ANCHOR label (:nonce log) 0 (nth parts i) (jlog/part-word i cnt)))
        (jlog/release! log s)))
    (jlog/force-through! log)
    (jlog/advance-anchor! log x)
    x))

(defn- jlog-replay!
  "Recovery of a log under the recovery hold, no live writer (eve.atom jlog-replay!; doc/jlog-redo-spec.md §6)."
  [d log]
  (let [sio (:sio d)
        [anchor & recs] (jlog/recovery-prefix log)
        lrecs (jlog/logical recs)
        e-root (mmap/load-i32 (root-addr d ROOT_EPOCH))
        ;; each atom block's newest making record in the prefix (FORMAT-DECISIONS §13): its present life starts there
        born (reduce (fn [m rec]
                       (let [b (:body rec)]
                         (if (and (= jlog/K_COMMIT (:kind rec)) (neg? (jlog/body-slot b)) (= CLAIMED (jlog/body-old b)))
                           (assoc m (jlog/body-slot b) (:seq rec))
                           m)))
                     {} lrecs)]
    (when anchor
      ;; every block atom's root word as the anchor states it, before the prefix replays over it
      (doseq [[loc root h] (jlog/anchor-blocks anchor)]
        (lay-block-word! d loc root h))
      (doseq [rec lrecs]
        (when (or (= jlog/K_COMMIT (:kind rec))
                  ;; a delta-only record keyed by block (a forced commit's) is replayed onto its block too
                  (and (= jlog/K_NOREDO (:kind rec)) (neg? (jlog/body-slot (:body rec)))))
          (let [body (jlog/decode-commit-body (:body rec))]
            (doseq [{:keys [off flags pointer bytes]} (:blocks body)]
              (slab/write-bytes! sio off 0 bytes)
              (alloc/mark-allocated! sio off)
              (when-let [row (alloc/desc-row sio off)]
                (slab/region-store-i32! (nth row 2) (nth row 3) flags)
                (slab/region-store-i32! (nth row 4) (nth row 5) pointer)
                (slab/region-store-i32! (nth row 0) (nth row 1) tally/CPERM)))
            (doseq [p (:pins body)]
              (when-let [row (alloc/desc-row sio (:off p))]
                (slab/region-store-i32! (nth row 0) (nth row 1) tally/CPERM)))
            (replay-block-delta! d born body (:seq rec)))))
      (force-domain! d)
      (let [[table label] (jlog/fold anchor lrecs)
            a (root-addr d ATOM_TABLE)]
        (dotimes [i (alength table)] (mmap/u8! (+ a i) (bit-and (aget table i) 255)))
        (mmap/store-i32! (root-addr d ROOT_EPOCH) (if (pos? (i32/i32 (- label e-root))) label e-root))
        (vm/sync! (:addr (:root d)) (min (:len (:root d)) (vm/file-size (:root d))))))
    (let [nxt (if anchor
                ;; the prefix follows the anchor's run of slots
                (i32/i32 (+ (:seq anchor) (:cnt anchor) (count recs)))
                (i32/i32 (inc (or (jlog/max-seq (keep (fn [i] (jlog/read-slot log i)) (range (:n log)))) -1))))]
      ;; records at or past nxt were never acknowledged: voided before anything new is written there
      (jlog/void-from! log nxt)
      (jlog/rebuild-header! log nxt)
      (jlog-anchor-fresh! d log
                          (when anchor (jlog/fold-rids anchor lrecs))
                          (when anchor
                            (into [] (keep (fn [[loc [root h]]] (when (reads-as-atom? d (loc-block loc) h) [loc root h])))
                                  (sort-by key (jlog/fold-blocks anchor lrecs)))))
      (mmap/load-i32 (root-addr d ROOT_EPOCH)))))

(defn- jlog-recover!
  "Recovery of a non-live journaled domain under the recovery hold (eve.atom jlog-recover!): a leaked in-flight count
   repaired, the log opened (or laid down fresh when its creator died before its magic), its prefix replayed, this
   process's slot claimed inside the hold. {:log :slot}. A legacy <base>.journal is eve's to migrate: refused here."
  [d jlp]
  (mmap/store-i32! (root-addr d ROOT_INFLIGHT) 0)
  (when-let [w (vm/try-map-file! (str (:base d) ".journal") 4096 {})]
    (vm/unmap! w)
    (throw (ex-info "eve-disk: a legacy .journal beside the domain: an eve process migrates it" {:base (:base d)})))
  (let [log (if (not= 0 (jlog/magic jlp)) (jlog/open jlp HEARTBEAT_MS nil) (jlog/create! jlp {}))]
    (jlog-replay! d log)
    {:log log :slot (claim-worker-slot! d)}))

(defn- swap-attempt!
  "One swap attempt, run in flight: [:ok new-ptr] when its CAS lands (or nothing changed), [:retry nil] when another
   writer's did. The slot holds the new root before its CAS; a won CAS lets the old root go, a lost one its own new
   root and every block the attempt allocated that no holder took (eve.atom swap-attempt!'s three moves). The CAS word
   pa is a slot's or an atom block's +4 (FORMAT-DECISIONS §13: the slot protocol on the block's word). On a journaled
   domain the commit is logged as eve.atom's is (the journal section above): its seq reserved before the CAS, an ABORT
   for a lost one, the record and the wait for it to be durable before the old root goes."
  [d loc pa op]
  (refresh! d)
  (pin! d)
  (let [sio (:sio d)
        ctx (new-ctx d)
        old (root-ptr d loc)
        nw (try (op ctx old)
                (catch Exception e
                  (tally/free-unheld! sio @(:allocs ctx))
                  (unpin! d)
                  (throw e)))]
    (if (= nw old)
      (do (unpin! d) [:ok nw])
      (let [journaled? (some? (:journal d))
            ;; the rows the hold touches (eve.tally *touches*): a journaled commit's pins
            touches (atom [])
            _ (if journaled?
                (binding [tally/*touches* touches] (tally/hold-root! sio nw))
                (tally/hold-root! sio nw))
            plan (when journaled? (jlog-plan d @(:allocs ctx) @touches))
            fallback? (= :fallback plan)
            jcnt (if (map? plan) (:cnt plan) 1)
            ;; the fallback (NOREDO): what the commit wrote forced before its CAS can publish it
            _ (when fallback? (force-domain! d))
            ;; the log seq, after the old root was read and before the CAS
            jseq (when journaled? (jlog-reserve! d false jcnt))
            w (mmap/cas-i32! pa old nw)]
        (if (= w old)
          (let [label (i32/i32 (inc (mmap/add-i32! (root-addr d ROOT_EPOCH) 1)))]
            (if journaled?
              (jlog-commit! d jseq jcnt label loc old nw plan fallback?)
              (tally/drop-root! sio old (park-fn d)))
            (unpin! d)
            (flush-retires! d)
            [:ok nw])
          (do (when journaled? (jlog-abort! d jseq jcnt))
              (tally/drop-root! sio nw (park-fn d))
              (tally/free-unheld! sio @(:allocs ctx))
              (unpin! d)
              [:retry nil]))))))

(defn- swap-loop!
  "Run (op ctx old-ptr) -> new-ptr until its CAS lands; the committed value's pointer. Each attempt is a write to the
   domain (with-write); the back-off between attempts is not. loc is the atom's slot or block (ptr-addr)."
  [d loc op]
  (refresh! d)
  (let [pa (ptr-addr d loc)]
    (loop [attempt 0]
      (when (>= attempt MAX_SWAP_RETRIES)
        (throw (ex-info "eve-disk: swap! exceeded its retries" {:attempts attempt})))
      (let [[tag nw] (with-write d #(swap-attempt! d loc pa op))]
        (if (= tag :ok)
          nw
          (do (backoff! attempt)
              (recur (inc attempt))))))))

(defn- whole-op
  "An op writing (f old-value) as a fresh tree (the old value's blocks are let go by the count)."
  [f]
  (fn [ctx old] (write-root! ctx (f (read-root (:d ctx) old)))))

;; ── path edits over a map-rooted atom ──────────────────────────────────────────────────────────────────────────

(defn- map-header [d so] (let [a (blk d so)] [(mmap/i32 (+ a 4)) (mmap/i32 (+ a 8))]))

(defn- is-map? [d so] (and (not= so NIL) (not= so CLAIMED) (= 237 (mmap/u8 (blk d so)))))

(defn- raw-get
  "The raw value bytes [va vl] under key k in the map at header so, or nil."
  [ctx so k]
  (let [[kh ka kl] (enc-key ctx k) [_ root] (map-header (:d ctx) so)]
    (map-get-raw (:d ctx) root kh ka kl)))

(defn- nested-map-ptr
  "The header offset of the map a value's bytes point at, or nil."
  [d [va vl]]
  (when (and (= vl 7) (= 16 (mmap/u8 (+ va 2)))) (let [p (mmap/i32 (+ va 3))] (when (is-map? d p) p))))

(declare assoc-path)

(defn- map-assoc-enc
  "The map at header so with key k bound to the encoded value (va vl): the new header (so itself when nothing
   changed). Path copy: what the new header shares with the old is counted by the commit's hold."
  [ctx so k va vl]
  (let [d (:d ctx) [cnt root] (map-header d so) [kh ka kl] (enc-key ctx k)
        [nr changed? added?] (hamt-assoc ctx root kh ka kl va vl 0)]
    (if changed?
      (write-map-header! ctx (if added? (inc cnt) cnt) nr)
      so)))

(defn- assoc-path
  "The map at header so (NIL: an empty map) with `path` bound to v: the new header."
  [ctx so path v]
  (let [d (:d ctx) so (if (is-map? d so) so (write-map-header! ctx 0 NIL)) [k & ks] path]
    (if (empty? ks)
      (let [[va vl] (enc-value ctx v)] (map-assoc-enc ctx so k va vl))
      (let [raw (raw-get ctx so k) child (when raw (nested-map-ptr d raw))]
        (if child
          (let [nc (assoc-path ctx child ks v)]
            (if (= nc child) so (let [[va vl] (enc-pointer d 16 nc)] (map-assoc-enc ctx so k va vl))))
          (let [old (when raw (dec-value d (first raw) (second raw)))
                [va vl] (enc-value ctx (assoc-in (if (nil? old) {} old) ks v))]
            (map-assoc-enc ctx so k va vl)))))))

(defn- get-path [ctx so path]
  (let [d (:d ctx)]
    (loop [so so path path]
      (let [k (first path) ks (next path)]
      (if (not (is-map? d so))
        (when (and (not= so NIL) (not= so CLAIMED) (some? k)) (get-in (read-root d so) (cons k ks)))
        (let [raw (raw-get ctx so k)]
          (cond (nil? raw) nil
                (empty? ks) (dec-value d (first raw) (second raw))
                :else (if-let [c (nested-map-ptr d raw)]
                        (recur c ks)
                        (get-in (dec-value d (first raw) (second raw)) ks)))))))))

(defn- dissoc-path [ctx so path]
  (let [d (:d ctx) [k & ks] path]
    (if (not (is-map? d so))
      so
      (if (empty? ks)
        (let [[cnt root] (map-header d so) [kh ka kl] (enc-key ctx k) [nr removed?] (hamt-dissoc ctx root kh ka kl 0)]
          (if removed? (write-map-header! ctx (dec cnt) nr) so))
        (let [raw (raw-get ctx so k) child (when raw (nested-map-ptr d raw))]
          (if (nil? child)
            so
            (let [nc (dissoc-path ctx child ks)]
              (if (= nc child) so (let [[va vl] (enc-pointer d 16 nc)] (map-assoc-enc ctx so k va vl))))))))))

;; the editor: {:ctx :ptr} threaded through e-* calls

(defn e-get-in [e path] (get-path (:ctx e) (:ptr e) path))
(defn e-assoc-in [e path v] (assoc e :ptr (assoc-path (:ctx e) (:ptr e) path v)))
(defn e-update-in [e path f & args] (e-assoc-in e path (apply f (e-get-in e path) args)))
(defn e-dissoc-in [e path] (assoc e :ptr (dissoc-path (:ctx e) (:ptr e) path)))

;; ── the atom API ────────────────────────────────────────────────────────────────────────────────────────────────

(defn- fnv-1a [s]
  (loop [i 0 h -2128831035]                                              ;; 0x811c9dc5
    (if (>= i (.-length s)) h (recur (inc i) (imul (bit-xor h (bit-and (.charCodeAt s i) 255)) 16777619)))))

(defn- edit-op [f]
  (fn [ctx old] (:ptr (f {:ctx ctx :ptr old}))))

(defn- registry-loc
  "The loc a registry entry names (eve.atom registry-loc): a slot index (a domain written before FORMAT-DECISIONS §13),
   or the block of the atom a 0x21 reference names. nil for none."
  [v]
  (cond (nil? v) nil
        (atom-handle? v) (:slot v)
        :else v))

(defn- registry-get
  "The loc the registry (slot 0's map) gives name kw, or nil: the one entry read, under the caller's pin."
  [d kw]
  (let [ctx (new-ctx d) p (root-ptr d 0)]
    (when (is-map? d p)
      (let [raw (raw-get ctx p kw)] (when raw (registry-loc (dec-value d (first raw) (second raw))))))))

;; ── the slot table (FORMAT-DECISIONS §12, 2026-10-24; §13, 2026-12-02) ───────────────────────────────────────────────
;; Slot i lives at ATOM_TABLE + 8 i for every i: the 256 of the header are followed, past ROOT_BYTES, by as many as the
;; .root file holds; root word 20 is the capacity. Since §13 no participant claims a slot: every atom made is a block
;; (below), and the slots a domain has — 1-255, and those past 255 this participant's §12 growth claimed before —
;; stay readable and writable as they are. The registry at slot 0 (a map, path-copied under CAS) is unbounded.
(defn slot-capacity [d] (mmap/load-i32 (root-addr d ROOT_SLOT_CAP)))
(defn- slot-bytes [cap] (+ ATOM_TABLE (* 8 cap)))
(defn- ensure-root-capacity!
  "The .root file holds the capacity its word names (another process may have grown it)."
  [d]
  (let [need (slot-bytes (slot-capacity d))]
    (when (> need (:len (:root d)))
      (throw (ex-info (str "eve-disk: .root holds " (slot-capacity d) " atom slots — past this process's window; raise VS_EVE_ROOT_MB")
                      {:cap (slot-capacity d)})))
    (when (> need (vm/file-size (:root d))) (vm/extend-file! (:root d) need))))

;; ── atom blocks (FORMAT-DECISIONS §13; eve.atom create-block-atom!) ─────────────────────────────────────────────────
;; A block is held like any block (eve.tally): by each value whose bytes reference it, by the registry's map for a named
;; atom (for good), and by its maker for an anonymous one — this host has no GC hook, so that count is never let go and
;; the atom lives as long as its domain (eve.atom handle-token where eve.gc/available? is false: the leak direction,
;; never a use-after-free). On a journaled domain a block's making is a record of the commit log (jlog-note-block!).

(defn- alloc-atom-block!
  "One class-0 block for an atom (an atom block is never another class's), growing class 0 as alloc-in! does."
  [d]
  (loop [attempts 0]
    (or (try-alloc d 0)
        (if (and (< attempts 20) (grow! d 0))
          (recur (inc attempts))
          (throw (ex-info "eve-disk: no class-0 block for an atom (class 0 is past this process's window; raise VS_EVE_WINDOW_MB)"
                          {}))))))

(defn- create-block-atom!
  "A new atom block of domain d whose name hashes to name-hash (0: anonymous), holding nil — every field written (rule
   12: a block handed out again keeps its stale bytes, which this overwrites; nothing zeroes it beforehand), then
   counted once (eve.tally hold!, kind :atom): the caller's hold. Run in flight. Answers the block."
  [d name-hash]
  (let [so (alloc-atom-block! d) a (blk d so)]
    (mmap/store-i32! a ATOM_KIND)                        ;; +0 u8 0x21, +1..+3 0
    (mmap/store-i32! (+ a ATOM_BLOCK_PTR) NIL)           ;; +4 the root: nil
    (mmap/store-i32! (+ a ATOM_BLOCK_HASH) name-hash)    ;; +8
    (loop [o 12] (when (< o ATOM_BLOCK_BYTES) (mmap/store-i32! (+ a o) 0) (recur (+ o 4))))
    (tally/hold! (:sio d) so :atom)
    ;; on a journaled domain the block's making is logged and durable before anything can name it (jlog-note-block!)
    (when (:journal d) (jlog-note-block! d so))
    so))

(defn- drop-block-count!
  "The caller's count of atom block so let go (eve.tally drop!): at 0 it waits on this participant's zero queue."
  [d so]
  (with-write d #(tally/drop! (:sio d) so :atom (park-fn d))))

(defn- register-name!
  "kw -> the atom at block so in the registry, unless the name is there already (eve.atom register-name!): one swap of
   the registry, so of participants creating one name at once exactly one registers it. The entry is the block's 0x21
   reference, written with the creation's count standing for the registry's hold where the tally reads no 0x21
   (:atom-ok, named-atom). Answers the loc the name has, read under the committed attempt's pin."
  [d kw so]
  (let [got (atom nil)
        h {:domain d :slot (block-loc so)}]
    (swap-loop! d 0 (fn [ctx old]
                      ;; every attempt overwrites got: the committed one's stands
                      (let [have (when (is-map? d old)
                                   (when-let [raw (raw-get ctx old kw)] (registry-loc (dec-value d (first raw) (second raw)))))]
                        (reset! got (if (some? have) have (block-loc so)))
                        (if (some? have) old (assoc-path (assoc ctx :atom-ok #{so}) old [kw] h)))))
    @got))

(defn named-atom
  "The atom named `kw` (\"ns/name\") in domain d — looked up in the registry (slot 0's map: name -> a 0x21 reference, or a
   slot index in a domain written before FORMAT-DECISIONS §13), else created as eve.atom creates one since §13: a block
   (never a slot) made holding nil and counted once, then the name registered (register-name!). Where the tally counts
   a 0x21 reference (counts-atom-refs?) the registry's map holds the block from then on and the creation lets its own
   count go (eve.atom create-block-named-atom!); where it does not, the creation's count is the registry's, kept. A
   participant that lost the name to another lets its block go and answers the winner's. {:domain d :slot loc}."
  [d kw]
  (ensure-root-capacity! d)
  (refresh! d)
  (pin! d)
  (let [found (try (registry-get d kw) (finally (unpin! d)))]
    (if found
      {:domain d :slot found}
      (let [so (with-write d #(create-block-atom! d (fnv-1a kw)))
            loc (register-name! d kw so)]
        (when (or (not= loc (block-loc so)) (counts-atom-refs? d so))
          (drop-block-count! d so))
        {:domain d :slot loc}))))

(defn value
  "The atom's value, read whole under a pinned epoch."
  [a]
  (let [d (:domain a)]
    (refresh! d)
    (pin! d)
    (try (read-root d (root-ptr d (:slot a)))
         (finally (unpin! d)))))

(defn get-in*
  "The value at `path` of a map-rooted atom, reading only that path."
  [a path]
  (let [d (:domain a)]
    (refresh! d)
    (pin! d)
    (try (get-path (new-ctx d) (root-ptr d (:slot a)) path)
         (finally (unpin! d)))))

(defn update! [a f & args]
  (let [d (:domain a)] (read-root d (swap-loop! d (:slot a) (whole-op #(apply f % args))))))

(defn reset-value! [a v] (update! a (constantly v)) v)

(defn edit!
  "Several path edits in one CAS: (f editor) -> editor. Answers nil (read the atom for the value)."
  [a f]
  (swap-loop! (:domain a) (:slot a) (edit-op f))
  nil)

(defn update-in! [a path f & args] (edit! a #(apply e-update-in % path f args)))
(defn assoc-in! [a path v] (edit! a #(e-assoc-in % path v)))
(defn dissoc-in! [a path] (edit! a #(e-dissoc-in % path)))

(defn new-atom
  "A new anonymous atom of domain d holding v (eve.atom anonymous-atom!, FORMAT-DECISIONS §13): a block whose name hash
   is 0, held by its maker's count. This host has no GC hook to let that count go when the handle is dropped (eve.gc), so
   it is kept: the atom lives as long as its domain, as eve's does on a host without one. It is referenced by storing
   its handle — as another atom's whole value, or (where the tally counts 0x21) inside a collection. {:domain d :slot loc}."
  [d v]
  (let [so (with-write d #(create-block-atom! d 0))
        a {:domain d :slot (block-loc so)}]
    (when (some? v)
      (try (reset-value! a v)
           (catch Exception e
             ;; never published: the maker's count goes, and the block with it
             (drop-block-count! d so)
             (throw e))))
    a))

(defn atom-block-words
  "The eight i32 words of the block an atom handle names, read now — [0x21 root name-hash 0 0 0 0 0] as §13 lays it
   out — or nil for a slot atom."
  [a]
  (let [loc (:slot a) d (:domain a)]
    (when (block-loc? loc)
      (refresh! d)
      (let [b (blk d (loc-block loc))] (mapv #(mmap/load-i32 (+ b (* 4 %))) (range 8))))))

(defn atom-count
  "The count eve.tally keeps on the block an atom handle names (its holders: eve.tally count-of), or nil for a slot atom."
  [a]
  (let [loc (:slot a) d (:domain a)]
    (when (block-loc? loc)
      (refresh! d)
      (tally/count-of (:sio d) (loc-block loc)))))

(defn atom-refs-counted?
  "Does this build's eve.tally count a 0x21 reference a collection holds (counts-atom-refs?), asked of atom a's block?
   false for a slot atom."
  [a]
  (let [loc (:slot a)] (and (block-loc? loc) (counts-atom-refs? (:domain a) (loc-block loc)))))
