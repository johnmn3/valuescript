;; ── RACE-NK VSF: THE FLAT MAP (race-nk/flat/DESIGN.md; LOG 2026-11-16 "change list FROZEN") ──────────────────────
;; A ROW fold's answer as TWO string leaves instead of a HAMT. CHUNK is an eve EVS1 packed chunk (eve
;; doc/flat/FORMAT-V1.md §2/§4/§5): a 32-byte header (magic EVS1, version 1, kind 0, flags bit 0 WIDE, length, root), a
;; KMAP root over a utf-8 key COL (n+1 u32 offsets, then the bytes) and a VEC of i64 COL tuples, keys in eve's key-byte
;; order (a string's scalar bytes [0x05][len][utf-8] below 256 bytes: length first); eve's JVM reader reads it as it lies
;; (race-nk LOG, the probe entry). ORDER is n u32 row indices in the order the HAMT of the same entries iterates (kernel
;; xxh3_128 over the stored key [0x01][bytes], the CHAMP walk — measured exact on five key sets), so a cursor over it
;; answers what the HAMT would, order included. Built only by the ROW helpers' __row-flat (analyzer.vs rd-tpl-vsf), which
;; writes every byte of both leaves; every tuple COL sits at an 8-aligned node [0x23][nc][10][pad], its data 8 bytes on.
;; It lives only in a deferred def (analyzer.vs rd-*): a root form whose every read is a cursor site reads it raw, any
;; other read is preceded by the force (flat-map->map), so no code outside the analyzer's sight ever holds one.
(defn flat-map-qname [] "vs.core/FlatMap")
(defn flat-map-shape []
  (let [id (rt-var-find " vs-flat-map-shape")]
    (if (rt-nil? id)
      (let [q (flat-map-qname)
            names ["chunk" "order"]
            types [4 4]
            sh (prog-h-type-shape! q names types)]
        (rt-var-set! " vs-flat-map-word" (prog-h-type-claim! q))
        (rt-var-set! " vs-flat-map-lay"
                     (prog--keyword--1 (prog--str--2 "vs-lay-" (rt-str-hash32 (prog-h-shape-sig q names types)))))
        (rt-var-set! " vs-flat-map-shape" sh)
        (rt-var-set! " vs-flat-map?" (fn [x] (= (rt-struct-shape x) sh)))
        sh)
      id)))
;; is x a FlatMap: a struct block of its shape (false before any was built)
(defn flat-map? [x]
  (if (prog-h-struct? x)
    (let [h (rt-var-find " vs-flat-map?")]
      (if (rt-nil? h) false (rt-truthy? (rt-call1 h x))))
    false))
;; the builder: one struct block, both fields written before it is answered (the leaves are __row-flat's, whole)
(defn flat-map [chunk order]
  (let [sh (flat-map-shape)
        s (rt-struct-alloc-t sh (rt-var-find " vs-flat-map-word") (rt-var-find " vs-flat-map-lay") 0)]
    (rt-struct-set-mut s 0 chunk)
    (rt-struct-set-mut s 1 order)
    s))
;; an offset of the chunk's width at address p (u32 in a WIDE chunk, else u16) · the unsigned LEB128 at p (a row count:
;; three bytes at most) · its length
(defn flat-off-at [p ow] (if (= ow 4) (mmap/i32 p) (mmap/u16 p)))
(defn flat-varint-at [p]
  (let [x0 (mmap/u8 p)]
    (if (< x0 128)
      x0
      (let [x1 (mmap/u8 (+ p 1))]
        (if (< x1 128)
          (+ (bit-and x0 127) (* 128 x1))
          (+ (+ (bit-and x0 127) (* 128 (bit-and x1 127))) (* 16384 (mmap/u8 (+ p 2)))))))))
(defn flat-varint-len [v] (if (< v 128) 1 (if (< v 16384) 2 3)))
;; THE GEOMETRY, read from the chunk's own header and root (the cursor sites' one call a site):
;; [b n ko kb vo ow ob nc] — the chunk payload's address, the row count, the key COL's offset table and key bytes
;; (addresses), the VEC's offset table (address) and its offset width, the order leaf's payload address, the tuple width.
;; Alignment is from the chunk's start (FORMAT-V1 §5), so it is computed on chunk-relative offsets.
(defn flat-map-geom [fm]
  (let [chunk (rt-struct-get fm 0)
        b (rt-blob-off chunk)
        ow (if (= 1 (bit-and (mmap/u16 (+ b 6)) 1)) 4 2)
        root (mmap/i32 (+ b 12))
        n (flat-varint-at (+ (+ b root) 1))
        nv (flat-varint-len n)
        kc (flat-off-at (+ (+ b root) (+ 1 nv)) ow)
        vc (flat-off-at (+ (+ (+ b root) (+ 1 nv)) ow) ow)
        ko (bit-and (+ (+ kc (+ 2 nv)) 3) -4)
        kb (+ ko (* 4 (+ n 1)))
        vo (+ vc (+ 1 nv))
        nc (if (< 0 n) (mmap/u8 (+ (+ b (flat-off-at (+ b vo) ow)) 1)) 0)]
    [b n (+ b ko) (+ b kb) (+ b vo) ow (rt-blob-off (rt-struct-get fm 1)) nc]))
(defn flat-map-count [fm] (rt-seqat (flat-map-geom fm) 1 1))
;; row i (key order) of fm under its geometry g: its key, a fresh string of the key's bytes (rt-ssub over the chunk) ·
;; its tuple, the vector of its nc longs — what the HAMT holds at that key
(defn flat-map-key [fm i g]
  (let [b (rt-seqat g 1 0)
        ko (rt-seqat g 1 2)
        kb (- (rt-seqat g 1 3) b)
        a (mmap/i32 (+ ko (* 4 i)))]
    (rt-ssub (rt-struct-get fm 0) (+ kb a) (+ kb (mmap/i32 (+ ko (* 4 (+ i 1))))))))
(defn flat-map-row-g [i g]
  (let [b (rt-seqat g 1 0)
        vo (rt-seqat g 1 4)
        ow (rt-seqat g 1 5)
        nc (rt-seqat g 1 7)
        d (+ (+ b (flat-off-at (+ vo (* ow i)) ow)) 8)]
    (loop [j 0 v []]
      (if (< j nc) (recur (+ j 1) (rt-vconj v (mmap/i64 (+ d (* 8 j))))) v))))
(defn flat-map-row [fm i] (flat-map-row-g i (flat-map-geom fm)))
;; THE FORCE: the HAMT of fm's entries (the map the ROW path built before the flat map; equal, and — the HAMT being
;; canonical — iterating in the order the cursor sites walked)
(defn flat-map->map [fm]
  (let [g (flat-map-geom fm)
        n (rt-seqat g 1 1)
        ob (rt-seqat g 1 6)]
    (loop [j 0 ks [] vs []]
      (if (< j n)
        (let [i (mmap/i32 (+ ob (* 4 j)))]
          (recur (+ j 1) (rt-vconj ks (flat-map-key fm i g)) (rt-vconj vs (flat-map-row-g i g))))
        (rt-hash-zipmap ks vs)))))
;; eve's key-byte order of two strings ([0x05][len u8][bytes] below 256 bytes, [0x06][len u32 LE][bytes] from 256):
;; (a loop whose every exit is a comparison answers the raw 0/1 as a number on this JIT — LOG 2026-11-17 JIT-LOOPBOOL — so
;; each comparison exit is spelled (if c true false)) · is length la before lb · the compare of the key at address p (pl bytes) with string k (kl bytes): -1, 0, 1
(defn flat-len-lt? [la lb]
  (if (< la 256)
    (if (< lb 256) (< la lb) true)
    (if (< lb 256)
      false
      (loop [s 0]
        (let [x (bit-and (unsigned-bit-shift-right la s) 255)
              y (bit-and (unsigned-bit-shift-right lb s) 255)]
          (if (= x y) (recur (+ s 8)) (if (< x y) true false)))))))
(defn flat-key-cmp [p pl k kl]
  (if (= pl kl)
    (loop [i 0]
      (if (< i pl)
        (let [x (mmap/u8 (+ p i))
              y (rt-str-byte-at k i)]
          (if (= x y) (recur (+ i 1)) (if (< x y) -1 1)))
        0))
    (if (flat-len-lt? pl kl) -1 1)))
;; (get fm k nf): a binary search in key order; only a string can equal a string key
(defn flat-map-get [fm k nf]
  (if (prog--string?--1 k)
    (let [g (flat-map-geom fm)
          n (rt-seqat g 1 1)
          ko (rt-seqat g 1 2)
          kb (rt-seqat g 1 3)
          kl (rt-strlen k)]
      (loop [lo 0 hi n]
        (if (< lo hi)
          (let [mid (unsigned-bit-shift-right (+ lo hi) 1)   ;; R7.2: core spells division num-quot; a bare quot is an unserved call here (U1, RUN-TRIP … quot)
                a (mmap/i32 (+ ko (* 4 mid)))
                c (flat-key-cmp (+ kb a) (- (mmap/i32 (+ ko (* 4 (+ mid 1)))) a) k kl)]
            (if (= c 0)
              (flat-map-row-g mid g)
              (if (< c 0) (recur (+ mid 1) hi) (recur lo mid))))
          nf)))
    nf))
