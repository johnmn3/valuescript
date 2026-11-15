;; sha256.vs — FIPS 180-4 SHA-256 on slab I/O.
;;
;; One-shot export:
;;
;;   sha256(msg_off, msg_len, out_off) → void
;;
;; `msg_off` / `out_off` are absolute offsets into `$data`. Writes 32
;; bytes (8 × big-endian i32) to `out_off`. No scratch memory — all
;; workspace lives in a reserved slab-header band at `SHA_W_BASE`.
;; Also exported: the streaming hasher sha256_stream_init / update /
;; zeros / final over a caller-supplied 108-byte state block.
;;
;; The 64 round constants come from a case-lookup helper (k_const) and
;; are copied once into a table at SHA_K_BASE for the compression loop.
;;
;; Known-answer values:
;;   sha256("")    → e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
;;   sha256("abc") → ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
;;
;; Threading: SHA_PAD_BASE (the one-shot's state) is a shared workspace; the one-shot sha256 serializes on
;; SHA_WORKSPACE_LOCK (see below). The compression itself touches nothing shared (its message schedule is sixteen
;; locals, sha_compress below), so the streaming API over a caller-supplied state is thread-safe by construction.
;; SHA_W_BASE is no longer written: the band stays reserved so the header layout and the modules that splice this body
;; do not move.
;;
;; ;; TODO SIMD: the message-schedule extension loop (W[16..63]) and the
;; compression-loop's Σ/Ch/Maj can vectorize via v128 i32x4. Aegis
;; uses Poseidon more than SHA-256 in its tight loops; defer
;; SIMD until sha256 shows up in a hot-path profile.

(ns vs.kernel.wasm.sha256 {:vs/lang true})

(def body
  '[
     ;; ============================================================
     ;; Workspace — reserved band in the slab header region
     ;; (alloc.vs uses 0..191; eve.vs uses 192..451; 452..511 the
     ;; coalescing-page band; 512..547 free (was string.vs's fixed
     ;; workspace, removed 2026-10-09); 548..551 STRING_INTERN_ROOT (the intern table's atom);
     ;; 552..591 the thread-safety lock/ready cells, see below).
     ;; SHA uses 4096..12287 — 8 KB total.
     ;; ============================================================

     (wasm/global SHA_W_BASE       4096)   ;; 64 × i32 message schedule -- RESERVED, no longer written (L17: the schedule is call-local)
     (wasm/global SHA_PAD_BASE     4352)   ;; the one-shot's streaming state (108 B)
     ;; vec-node seal_block hashes 8201-byte payloads → padded length
     ;; 8256; hamt-bitmap-node seals are similar (~8200 B). The limit is
     ;; 9216; xxhash's secret (xxhash.vs XXH_SECRET_BASE) sits at 13312+
     ;; to stay clear.
     (wasm/global SHA_PAD_LIMIT    9216)   ;; max bytes the padding buffer holds
     ;; Thread-safety: SHA_PAD_BASE (the one-shot's state) is a shared workspace.
     ;; The one-shot sha256 below serializes on this spinlock (slab header
     ;; offset 552, in the lock/ready cell band 552..591). 512 was the
     ;; first choice but aliases string.vs's STRING_WS_HASH at the same
     ;; address — a lock cell must not share bytes with any other user.
     ;; The streaming API (sha256_stream_*) takes caller-supplied state
     ;; and, since L17, is thread-safe by construction (sha_compress keeps
     ;; its schedule in locals; it was a shared band before) — only the
     ;; one-shot's SHA_PAD_BASE state needs the lock.
     ;;
     ;; Lock/ready cell band (all i32; locks 0=free,1=held; ready 0=uninit,1=claim,2=done):
     ;;   516 PS_WORKSPACE_LOCK (poseidon2.vs)   552 SHA_WORKSPACE_LOCK   584 HSC_LOCK
     ;;   (560 is the tally side table's atom handle, D11; 564..580 retired: the kmap and sstruct registries' flags and
     ;;   locks, and VARS_LOCK; 556 was the string intern's ready flag, retired by R20, since claimed by the NUMBER intern
     ;;   table's atom (R24), and 532 is the KEYWORD / CHAR / VAR / NAMESPACE intern table's atom (R23 + V13) — each
     ;;   registry is an atom now, its cell a set-once handle: model-migration P1, header-map.vs)
     (wasm/global SHA_WORKSPACE_LOCK 552)   ;; i32 spinlock, 0=free, 1=held

     ;; ============================================================
     ;; Initial hash values (FIPS 180-4 §5.3.3)
     ;; ============================================================

     (wasm/global H0_INIT  1779033703)    ;; 0x6a09e667
     (wasm/global H1_INIT  3144134277)    ;; 0xbb67ae85
     (wasm/global H2_INIT  1013904242)    ;; 0x3c6ef372
     (wasm/global H3_INIT  2773480762)    ;; 0xa54ff53a
     (wasm/global H4_INIT  1359893119)    ;; 0x510e527f
     (wasm/global H5_INIT  2600822924)    ;; 0x9b05688c
     (wasm/global H6_INIT   528734635)    ;; 0x1f83d9ab
     (wasm/global H7_INIT  1541459225)    ;; 0x5be0cd19

     ;; ============================================================
     ;; Private helpers
     ;; ============================================================

     (wasm/defn- read_be32 [off]
       (wasm/bit-or
         (wasm/bit-or (wasm/shl (wasm/i32-load8-u off :memory data) 24)
                   (wasm/shl (wasm/i32-load8-u (wasm/+ off 1) :memory data) 16))
         (wasm/bit-or (wasm/shl (wasm/i32-load8-u (wasm/+ off 2) :memory data) 8)
                   (wasm/i32-load8-u (wasm/+ off 3) :memory data))))

     (wasm/defn- write_be32 {:return :none} [off val]
       (wasm/i32-store8 off (wasm/shr-u val 24) :memory data)
       (wasm/i32-store8 (wasm/+ off 1) (wasm/bit-and (wasm/shr-u val 16) 255) :memory data)
       (wasm/i32-store8 (wasm/+ off 2) (wasm/bit-and (wasm/shr-u val 8)  255) :memory data)
       (wasm/i32-store8 (wasm/+ off 3) (wasm/bit-and val              255) :memory data))

     ;; K[] — FIPS 180-4 §4.2.2. 64 round constants as a case-lookup.
     ;; sha_k_fill copies them into the SHA_K_BASE table once; the
     ;; compression loop reads the table.
     (wasm/defn- k_const [i]
       (wasm/when (wasm/= i 0)  (wasm/return 1116352408))
       (wasm/when (wasm/= i 1)  (wasm/return 1899447441))
       (wasm/when (wasm/= i 2)  (wasm/return -1245643825))
       (wasm/when (wasm/= i 3)  (wasm/return -373957723))   ;; 0xe9b5dba5
       (wasm/when (wasm/= i 4)  (wasm/return 961987163))
       (wasm/when (wasm/= i 5)  (wasm/return 1508970993))
       (wasm/when (wasm/= i 6)  (wasm/return -1841331548))
       (wasm/when (wasm/= i 7)  (wasm/return -1424204075))
       (wasm/when (wasm/= i 8)  (wasm/return -670586216))
       (wasm/when (wasm/= i 9)  (wasm/return 310598401))
       (wasm/when (wasm/= i 10) (wasm/return 607225278))
       (wasm/when (wasm/= i 11) (wasm/return 1426881987))
       (wasm/when (wasm/= i 12) (wasm/return 1925078388))
       (wasm/when (wasm/= i 13) (wasm/return -2132889090))
       (wasm/when (wasm/= i 14) (wasm/return -1680079193))
       (wasm/when (wasm/= i 15) (wasm/return -1046744716))
       (wasm/when (wasm/= i 16) (wasm/return -459576895))
       (wasm/when (wasm/= i 17) (wasm/return -272742522))
       (wasm/when (wasm/= i 18) (wasm/return 264347078))
       (wasm/when (wasm/= i 19) (wasm/return 604807628))
       (wasm/when (wasm/= i 20) (wasm/return 770255983))
       (wasm/when (wasm/= i 21) (wasm/return 1249150122))
       (wasm/when (wasm/= i 22) (wasm/return 1555081692))
       (wasm/when (wasm/= i 23) (wasm/return 1996064986))
       (wasm/when (wasm/= i 24) (wasm/return -1740746414))
       (wasm/when (wasm/= i 25) (wasm/return -1473132947))
       (wasm/when (wasm/= i 26) (wasm/return -1341970488))
       (wasm/when (wasm/= i 27) (wasm/return -1084653625))
       (wasm/when (wasm/= i 28) (wasm/return -958395405))
       (wasm/when (wasm/= i 29) (wasm/return -710438585))
       (wasm/when (wasm/= i 30) (wasm/return 113926993))
       (wasm/when (wasm/= i 31) (wasm/return 338241895))
       (wasm/when (wasm/= i 32) (wasm/return 666307205))
       (wasm/when (wasm/= i 33) (wasm/return 773529912))
       (wasm/when (wasm/= i 34) (wasm/return 1294757372))
       (wasm/when (wasm/= i 35) (wasm/return 1396182291))
       (wasm/when (wasm/= i 36) (wasm/return 1695183700))
       (wasm/when (wasm/= i 37) (wasm/return 1986661051))
       (wasm/when (wasm/= i 38) (wasm/return -2117940946))
       (wasm/when (wasm/= i 39) (wasm/return -1838011259))
       (wasm/when (wasm/= i 40) (wasm/return -1564481375))
       (wasm/when (wasm/= i 41) (wasm/return -1474664885))
       (wasm/when (wasm/= i 42) (wasm/return -1035236496))
       (wasm/when (wasm/= i 43) (wasm/return -949202525))
       (wasm/when (wasm/= i 44) (wasm/return -778901479))
       (wasm/when (wasm/= i 45) (wasm/return -694614492))
       (wasm/when (wasm/= i 46) (wasm/return -200395387))
       (wasm/when (wasm/= i 47) (wasm/return 275423344))
       (wasm/when (wasm/= i 48) (wasm/return 430227734))
       (wasm/when (wasm/= i 49) (wasm/return 506948616))
       (wasm/when (wasm/= i 50) (wasm/return 659060556))
       (wasm/when (wasm/= i 51) (wasm/return 883997877))
       (wasm/when (wasm/= i 52) (wasm/return 958139571))
       (wasm/when (wasm/= i 53) (wasm/return 1322822218))
       (wasm/when (wasm/= i 54) (wasm/return 1537002063))
       (wasm/when (wasm/= i 55) (wasm/return 1747873779))
       (wasm/when (wasm/= i 56) (wasm/return 1955562222))
       (wasm/when (wasm/= i 57) (wasm/return 2024104815))
       (wasm/when (wasm/= i 58) (wasm/return -2067236844))
       (wasm/when (wasm/= i 59) (wasm/return -1933114872))
       (wasm/when (wasm/= i 60) (wasm/return -1866530822))
       (wasm/when (wasm/= i 61) (wasm/return -1538233109))
       (wasm/when (wasm/= i 62) (wasm/return -1090935817))
       (wasm/when (wasm/= i 63) (wasm/return -965641998))
       0)

     ;; ============================================================
     ;; sha256(msg_off, msg_len, out_off) — NIST FIPS 180-4, one shot.
     ;;
     ;; The one-shot runs the STREAMING hasher below
     ;; (init / update / final) with its 108-B state at SHA_PAD_BASE, so a
     ;; message of any length hashes with whole blocks compressed straight
     ;; from the message and only the final partial block buffered.
     ;; Nothing copies the whole message into the workspace: an unbounded
     ;; copy at SHA_PAD_BASE (4352) would let a message padded past 9,240 B
     ;; run over XXH_SECRET_BASE (13312), the accumulators and
     ;; XXH_INIT_FLAG (13592) — MEASURED: sealing a HAMT node of the intern
     ;; table holding ~150 distinct 384-B keys cleared the flag, and the
     ;; next xxh3_128 spun in its init guard forever (and a message between
     ;; 8,960 and 9,216 B silently rewrote the xxh3 secret). The stream's
     ;; digest equals the one-shot digest for any chunking.
     ;;
     ;; ============================================================

     ;; Acquire the SHA workspace spinlock (atomic CAS 0->1, spin on failure).
     (wasm/defn sha_workspace_lock {:return :none} []
       (wasm/block done
         (wasm/loop spin
           (wasm/br-if done
             (wasm/= (wasm/atomic-rmw-cas :i32
                        (wasm/global-get SHA_WORKSPACE_LOCK) 0 1)
                     0))
           (wasm/br spin))))

     ;; Release the SHA workspace spinlock.
     (wasm/defn sha_workspace_unlock {:return :none} []
       (wasm/atomic-store :i32 (wasm/global-get SHA_WORKSPACE_LOCK) 0))

     (wasm/defn sha256 {:return :none} [msg_off msg_len out_off]
       (wasm/let [st :- :i32 (wasm/global-get SHA_PAD_BASE)]
         (sha_workspace_lock)
         (sha256_stream_init st)
         (sha256_stream_update st msg_off msg_len)
         (sha256_stream_final st out_off)
         (sha_workspace_unlock)))

     ;; ============================================================
     ;; STREAMING sha256 (used e.g. by the IR content hasher). State
     ;; block of 108 B
     ;; (caller-allocated, e.g. alloc_block 5):
     ;;   +0   H[8]      8 × u32 (native order)
     ;;   +32  len_lo    u32   bytes hashed so far (low word)
     ;;   +36  len_hi    u32   (high word)
     ;;   +40  buf[64]   the pending partial block
     ;;   +104 buf_len   u32   0..63
     ;; sha256_stream_init / update / final over it; final writes the
     ;; 32-byte big-endian digest to out_off. Digest == sha256(whole msg)
     ;; for any chunking.
     ;; ============================================================
     (wasm/global SHA_ST_LEN_LO  32)
     (wasm/global SHA_ST_LEN_HI  36)
     (wasm/global SHA_ST_BUF     40)
     (wasm/global SHA_ST_BUFLEN 104)

     ;; The rotations are the native rotate and K is read from
     ;; the table at SHA_K_BASE — MEASURED: the innermost frames of every
     ;; SHA profile sample were the rotr / w_load helper calls, and
     ;; k_const is a 64-case compare ladder that would otherwise run once
     ;; per round.
     (wasm/global SHA_K_BASE 4608)   ;; 64 × i32 round constants (inside SHA's band)
     (wasm/global SHA_K_INIT_FLAG 4864)
     (wasm/defn- sha_k_fill {:return :none} []
       (wasm/let [i :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i 64))
             (wasm/i32-store (wasm/+ (wasm/global-get SHA_K_BASE) (wasm/* i 4)) (k_const i) :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))))
     ;; Ensure the K table is filled, exactly once. CAS-claims the fill:
     ;; the winner fills while losers spin on the flag going -1 -> 1.
     ;; (The old check-then-fill on K[0] was racy: a thread could see K[0]
     ;; filled while K[1..63] were still zeros.)
     (wasm/defn- sha_k_ensure {:return :none} []
       (wasm/let [flag :- :i32 (wasm/global-get SHA_K_INIT_FLAG)
               cur :- :i32 (wasm/atomic-load :i32 flag)]
         (wasm/when (wasm/= cur 1) (wasm/return))
         ;; CAS 0 -> -1 (filling). Winner fills; losers spin.
         (wasm/when (wasm/= (wasm/atomic-rmw-cas :i32 flag 0 -1) 0)
           (sha_k_fill)
           (wasm/atomic-store :i32 flag 1)
           (wasm/return))
         ;; Lost the race. Spin until the flag flips to 1.
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/= (wasm/atomic-load :i32 flag) 1))
             (wasm/br l)))))
     ;; sha_compress — one 64-byte block at blk into the H at st. THREAD-SAFE BY CONSTRUCTION (L17 mesh rows): the
     ;; message schedule is the sixteen locals w0..w15, a rolling window (W[i] = W[i-16] + s0(W[i-15]) + W[i-7] +
     ;; s1(W[i-2]), done in place as W[i&15] += s0(W[(i+1)&15]) + W[(i+9)&15] + s1(W[(i+14)&15])), four groups of sixteen
     ;; rounds with the group's constants K[16*grp ..] read from the table at SHA_K_BASE (written once, read-only after).
     ;; It used to be the 64-word array at SHA_W_BASE: ONE band, every thread's compress wrote it, and the header here
     ;; claimed "the streaming API is thread-safe by construction" -- but only the one-shot took the lock, and the vec leaf's
     ;; kept stream (eve.vs _vec_leaf_hash, every slot of every linear conj) compresses unlocked. Two threads sealing at
     ;; once overwrote each other's schedule and stored a wrong digest in a block (MEASURED 2026-10-15 on the mesh: 3000
     ;; identical worker-built one-element vectors held 1,077 distinct root SHAs; a root's stored SHA differed from the
     ;; SHA of its own bytes; l05-mf3-pmap-chunks-conveyed / -sync-conveyed). No memory outside `st`, `blk` and the
     ;; constant table is written, so no lock, no allocation (the self-contained modules that splice this body have no
     ;; allocator) and no per-thread state are needed.
     (wasm/defn- sha_compress {:return :none} [st blk]
       (wasm/let [a :- :i32 0 b :- :i32 0 c :- :i32 0 d :- :i32 0
               e :- :i32 0 f :- :i32 0 g :- :i32 0 h :- :i32 0
               w0 :- :i32 0 w1 :- :i32 0 w2 :- :i32 0 w3 :- :i32 0 w4 :- :i32 0 w5 :- :i32 0 w6 :- :i32 0 w7 :- :i32 0 w8 :- :i32 0 w9 :- :i32 0 w10 :- :i32 0 w11 :- :i32 0 w12 :- :i32 0 w13 :- :i32 0 w14 :- :i32 0 w15 :- :i32 0
               grp :- :i32 0
               s0 :- :i32 0 s1 :- :i32 0
               ch :- :i32 0 maj :- :i32 0
               t1 :- :i32 0 t2 :- :i32 0
               x :- :i32 0
               kb :- :i32 (wasm/global-get SHA_K_BASE)
               kg :- :i32 0]
         ;; the K table, filled exactly once under CAS (sha_k_ensure)
         (sha_k_ensure)
         (wasm/set! w0 (read_be32 (wasm/+ blk 0)))
         (wasm/set! w1 (read_be32 (wasm/+ blk 4)))
         (wasm/set! w2 (read_be32 (wasm/+ blk 8)))
         (wasm/set! w3 (read_be32 (wasm/+ blk 12)))
         (wasm/set! w4 (read_be32 (wasm/+ blk 16)))
         (wasm/set! w5 (read_be32 (wasm/+ blk 20)))
         (wasm/set! w6 (read_be32 (wasm/+ blk 24)))
         (wasm/set! w7 (read_be32 (wasm/+ blk 28)))
         (wasm/set! w8 (read_be32 (wasm/+ blk 32)))
         (wasm/set! w9 (read_be32 (wasm/+ blk 36)))
         (wasm/set! w10 (read_be32 (wasm/+ blk 40)))
         (wasm/set! w11 (read_be32 (wasm/+ blk 44)))
         (wasm/set! w12 (read_be32 (wasm/+ blk 48)))
         (wasm/set! w13 (read_be32 (wasm/+ blk 52)))
         (wasm/set! w14 (read_be32 (wasm/+ blk 56)))
         (wasm/set! w15 (read_be32 (wasm/+ blk 60)))
         (wasm/set! a (wasm/i32-load st :memory data))
         (wasm/set! b (wasm/i32-load (wasm/+ st 4) :memory data))
         (wasm/set! c (wasm/i32-load (wasm/+ st 8) :memory data))
         (wasm/set! d (wasm/i32-load (wasm/+ st 12) :memory data))
         (wasm/set! e (wasm/i32-load (wasm/+ st 16) :memory data))
         (wasm/set! f (wasm/i32-load (wasm/+ st 20) :memory data))
         (wasm/set! g (wasm/i32-load (wasm/+ st 24) :memory data))
         (wasm/set! h (wasm/i32-load (wasm/+ st 28) :memory data))
         (wasm/block d_groups
           (wasm/loop groups
             (wasm/br-if d_groups (wasm/>=u grp 4))
             (wasm/set! kg (wasm/+ kb (wasm/shl grp 6)))
         ;; round 0 of the group
         (wasm/when grp
           (wasm/set! x w1)
           (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 7) (wasm/rotr x 18)) (wasm/shr-u x 3)))
           (wasm/set! x w14)
           (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 17) (wasm/rotr x 19)) (wasm/shr-u x 10)))
           (wasm/set! w0 (wasm/+ w0 (wasm/+ s0 (wasm/+ w9 s1)))))
         (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr e 6) (wasm/rotr e 11)) (wasm/rotr e 25)))
         (wasm/set! ch (wasm/bit-xor (wasm/bit-and e f) (wasm/bit-and (wasm/bit-xor e -1) g)))
         (wasm/set! t1 (wasm/+ h (wasm/+ s1 (wasm/+ ch (wasm/+ (wasm/i32-load (wasm/+ kg 0) :memory data) w0)))))
         (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr a 2) (wasm/rotr a 13)) (wasm/rotr a 22)))
         (wasm/set! maj (wasm/bit-xor (wasm/bit-xor (wasm/bit-and a b) (wasm/bit-and a c)) (wasm/bit-and b c)))
         (wasm/set! t2 (wasm/+ s0 maj))
         (wasm/set! h g) (wasm/set! g f) (wasm/set! f e)
         (wasm/set! e (wasm/+ d t1))
         (wasm/set! d c) (wasm/set! c b) (wasm/set! b a)
         (wasm/set! a (wasm/+ t1 t2))
         ;; round 1 of the group
         (wasm/when grp
           (wasm/set! x w2)
           (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 7) (wasm/rotr x 18)) (wasm/shr-u x 3)))
           (wasm/set! x w15)
           (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 17) (wasm/rotr x 19)) (wasm/shr-u x 10)))
           (wasm/set! w1 (wasm/+ w1 (wasm/+ s0 (wasm/+ w10 s1)))))
         (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr e 6) (wasm/rotr e 11)) (wasm/rotr e 25)))
         (wasm/set! ch (wasm/bit-xor (wasm/bit-and e f) (wasm/bit-and (wasm/bit-xor e -1) g)))
         (wasm/set! t1 (wasm/+ h (wasm/+ s1 (wasm/+ ch (wasm/+ (wasm/i32-load (wasm/+ kg 4) :memory data) w1)))))
         (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr a 2) (wasm/rotr a 13)) (wasm/rotr a 22)))
         (wasm/set! maj (wasm/bit-xor (wasm/bit-xor (wasm/bit-and a b) (wasm/bit-and a c)) (wasm/bit-and b c)))
         (wasm/set! t2 (wasm/+ s0 maj))
         (wasm/set! h g) (wasm/set! g f) (wasm/set! f e)
         (wasm/set! e (wasm/+ d t1))
         (wasm/set! d c) (wasm/set! c b) (wasm/set! b a)
         (wasm/set! a (wasm/+ t1 t2))
         ;; round 2 of the group
         (wasm/when grp
           (wasm/set! x w3)
           (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 7) (wasm/rotr x 18)) (wasm/shr-u x 3)))
           (wasm/set! x w0)
           (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 17) (wasm/rotr x 19)) (wasm/shr-u x 10)))
           (wasm/set! w2 (wasm/+ w2 (wasm/+ s0 (wasm/+ w11 s1)))))
         (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr e 6) (wasm/rotr e 11)) (wasm/rotr e 25)))
         (wasm/set! ch (wasm/bit-xor (wasm/bit-and e f) (wasm/bit-and (wasm/bit-xor e -1) g)))
         (wasm/set! t1 (wasm/+ h (wasm/+ s1 (wasm/+ ch (wasm/+ (wasm/i32-load (wasm/+ kg 8) :memory data) w2)))))
         (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr a 2) (wasm/rotr a 13)) (wasm/rotr a 22)))
         (wasm/set! maj (wasm/bit-xor (wasm/bit-xor (wasm/bit-and a b) (wasm/bit-and a c)) (wasm/bit-and b c)))
         (wasm/set! t2 (wasm/+ s0 maj))
         (wasm/set! h g) (wasm/set! g f) (wasm/set! f e)
         (wasm/set! e (wasm/+ d t1))
         (wasm/set! d c) (wasm/set! c b) (wasm/set! b a)
         (wasm/set! a (wasm/+ t1 t2))
         ;; round 3 of the group
         (wasm/when grp
           (wasm/set! x w4)
           (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 7) (wasm/rotr x 18)) (wasm/shr-u x 3)))
           (wasm/set! x w1)
           (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 17) (wasm/rotr x 19)) (wasm/shr-u x 10)))
           (wasm/set! w3 (wasm/+ w3 (wasm/+ s0 (wasm/+ w12 s1)))))
         (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr e 6) (wasm/rotr e 11)) (wasm/rotr e 25)))
         (wasm/set! ch (wasm/bit-xor (wasm/bit-and e f) (wasm/bit-and (wasm/bit-xor e -1) g)))
         (wasm/set! t1 (wasm/+ h (wasm/+ s1 (wasm/+ ch (wasm/+ (wasm/i32-load (wasm/+ kg 12) :memory data) w3)))))
         (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr a 2) (wasm/rotr a 13)) (wasm/rotr a 22)))
         (wasm/set! maj (wasm/bit-xor (wasm/bit-xor (wasm/bit-and a b) (wasm/bit-and a c)) (wasm/bit-and b c)))
         (wasm/set! t2 (wasm/+ s0 maj))
         (wasm/set! h g) (wasm/set! g f) (wasm/set! f e)
         (wasm/set! e (wasm/+ d t1))
         (wasm/set! d c) (wasm/set! c b) (wasm/set! b a)
         (wasm/set! a (wasm/+ t1 t2))
         ;; round 4 of the group
         (wasm/when grp
           (wasm/set! x w5)
           (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 7) (wasm/rotr x 18)) (wasm/shr-u x 3)))
           (wasm/set! x w2)
           (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 17) (wasm/rotr x 19)) (wasm/shr-u x 10)))
           (wasm/set! w4 (wasm/+ w4 (wasm/+ s0 (wasm/+ w13 s1)))))
         (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr e 6) (wasm/rotr e 11)) (wasm/rotr e 25)))
         (wasm/set! ch (wasm/bit-xor (wasm/bit-and e f) (wasm/bit-and (wasm/bit-xor e -1) g)))
         (wasm/set! t1 (wasm/+ h (wasm/+ s1 (wasm/+ ch (wasm/+ (wasm/i32-load (wasm/+ kg 16) :memory data) w4)))))
         (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr a 2) (wasm/rotr a 13)) (wasm/rotr a 22)))
         (wasm/set! maj (wasm/bit-xor (wasm/bit-xor (wasm/bit-and a b) (wasm/bit-and a c)) (wasm/bit-and b c)))
         (wasm/set! t2 (wasm/+ s0 maj))
         (wasm/set! h g) (wasm/set! g f) (wasm/set! f e)
         (wasm/set! e (wasm/+ d t1))
         (wasm/set! d c) (wasm/set! c b) (wasm/set! b a)
         (wasm/set! a (wasm/+ t1 t2))
         ;; round 5 of the group
         (wasm/when grp
           (wasm/set! x w6)
           (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 7) (wasm/rotr x 18)) (wasm/shr-u x 3)))
           (wasm/set! x w3)
           (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 17) (wasm/rotr x 19)) (wasm/shr-u x 10)))
           (wasm/set! w5 (wasm/+ w5 (wasm/+ s0 (wasm/+ w14 s1)))))
         (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr e 6) (wasm/rotr e 11)) (wasm/rotr e 25)))
         (wasm/set! ch (wasm/bit-xor (wasm/bit-and e f) (wasm/bit-and (wasm/bit-xor e -1) g)))
         (wasm/set! t1 (wasm/+ h (wasm/+ s1 (wasm/+ ch (wasm/+ (wasm/i32-load (wasm/+ kg 20) :memory data) w5)))))
         (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr a 2) (wasm/rotr a 13)) (wasm/rotr a 22)))
         (wasm/set! maj (wasm/bit-xor (wasm/bit-xor (wasm/bit-and a b) (wasm/bit-and a c)) (wasm/bit-and b c)))
         (wasm/set! t2 (wasm/+ s0 maj))
         (wasm/set! h g) (wasm/set! g f) (wasm/set! f e)
         (wasm/set! e (wasm/+ d t1))
         (wasm/set! d c) (wasm/set! c b) (wasm/set! b a)
         (wasm/set! a (wasm/+ t1 t2))
         ;; round 6 of the group
         (wasm/when grp
           (wasm/set! x w7)
           (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 7) (wasm/rotr x 18)) (wasm/shr-u x 3)))
           (wasm/set! x w4)
           (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 17) (wasm/rotr x 19)) (wasm/shr-u x 10)))
           (wasm/set! w6 (wasm/+ w6 (wasm/+ s0 (wasm/+ w15 s1)))))
         (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr e 6) (wasm/rotr e 11)) (wasm/rotr e 25)))
         (wasm/set! ch (wasm/bit-xor (wasm/bit-and e f) (wasm/bit-and (wasm/bit-xor e -1) g)))
         (wasm/set! t1 (wasm/+ h (wasm/+ s1 (wasm/+ ch (wasm/+ (wasm/i32-load (wasm/+ kg 24) :memory data) w6)))))
         (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr a 2) (wasm/rotr a 13)) (wasm/rotr a 22)))
         (wasm/set! maj (wasm/bit-xor (wasm/bit-xor (wasm/bit-and a b) (wasm/bit-and a c)) (wasm/bit-and b c)))
         (wasm/set! t2 (wasm/+ s0 maj))
         (wasm/set! h g) (wasm/set! g f) (wasm/set! f e)
         (wasm/set! e (wasm/+ d t1))
         (wasm/set! d c) (wasm/set! c b) (wasm/set! b a)
         (wasm/set! a (wasm/+ t1 t2))
         ;; round 7 of the group
         (wasm/when grp
           (wasm/set! x w8)
           (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 7) (wasm/rotr x 18)) (wasm/shr-u x 3)))
           (wasm/set! x w5)
           (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 17) (wasm/rotr x 19)) (wasm/shr-u x 10)))
           (wasm/set! w7 (wasm/+ w7 (wasm/+ s0 (wasm/+ w0 s1)))))
         (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr e 6) (wasm/rotr e 11)) (wasm/rotr e 25)))
         (wasm/set! ch (wasm/bit-xor (wasm/bit-and e f) (wasm/bit-and (wasm/bit-xor e -1) g)))
         (wasm/set! t1 (wasm/+ h (wasm/+ s1 (wasm/+ ch (wasm/+ (wasm/i32-load (wasm/+ kg 28) :memory data) w7)))))
         (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr a 2) (wasm/rotr a 13)) (wasm/rotr a 22)))
         (wasm/set! maj (wasm/bit-xor (wasm/bit-xor (wasm/bit-and a b) (wasm/bit-and a c)) (wasm/bit-and b c)))
         (wasm/set! t2 (wasm/+ s0 maj))
         (wasm/set! h g) (wasm/set! g f) (wasm/set! f e)
         (wasm/set! e (wasm/+ d t1))
         (wasm/set! d c) (wasm/set! c b) (wasm/set! b a)
         (wasm/set! a (wasm/+ t1 t2))
         ;; round 8 of the group
         (wasm/when grp
           (wasm/set! x w9)
           (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 7) (wasm/rotr x 18)) (wasm/shr-u x 3)))
           (wasm/set! x w6)
           (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 17) (wasm/rotr x 19)) (wasm/shr-u x 10)))
           (wasm/set! w8 (wasm/+ w8 (wasm/+ s0 (wasm/+ w1 s1)))))
         (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr e 6) (wasm/rotr e 11)) (wasm/rotr e 25)))
         (wasm/set! ch (wasm/bit-xor (wasm/bit-and e f) (wasm/bit-and (wasm/bit-xor e -1) g)))
         (wasm/set! t1 (wasm/+ h (wasm/+ s1 (wasm/+ ch (wasm/+ (wasm/i32-load (wasm/+ kg 32) :memory data) w8)))))
         (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr a 2) (wasm/rotr a 13)) (wasm/rotr a 22)))
         (wasm/set! maj (wasm/bit-xor (wasm/bit-xor (wasm/bit-and a b) (wasm/bit-and a c)) (wasm/bit-and b c)))
         (wasm/set! t2 (wasm/+ s0 maj))
         (wasm/set! h g) (wasm/set! g f) (wasm/set! f e)
         (wasm/set! e (wasm/+ d t1))
         (wasm/set! d c) (wasm/set! c b) (wasm/set! b a)
         (wasm/set! a (wasm/+ t1 t2))
         ;; round 9 of the group
         (wasm/when grp
           (wasm/set! x w10)
           (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 7) (wasm/rotr x 18)) (wasm/shr-u x 3)))
           (wasm/set! x w7)
           (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 17) (wasm/rotr x 19)) (wasm/shr-u x 10)))
           (wasm/set! w9 (wasm/+ w9 (wasm/+ s0 (wasm/+ w2 s1)))))
         (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr e 6) (wasm/rotr e 11)) (wasm/rotr e 25)))
         (wasm/set! ch (wasm/bit-xor (wasm/bit-and e f) (wasm/bit-and (wasm/bit-xor e -1) g)))
         (wasm/set! t1 (wasm/+ h (wasm/+ s1 (wasm/+ ch (wasm/+ (wasm/i32-load (wasm/+ kg 36) :memory data) w9)))))
         (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr a 2) (wasm/rotr a 13)) (wasm/rotr a 22)))
         (wasm/set! maj (wasm/bit-xor (wasm/bit-xor (wasm/bit-and a b) (wasm/bit-and a c)) (wasm/bit-and b c)))
         (wasm/set! t2 (wasm/+ s0 maj))
         (wasm/set! h g) (wasm/set! g f) (wasm/set! f e)
         (wasm/set! e (wasm/+ d t1))
         (wasm/set! d c) (wasm/set! c b) (wasm/set! b a)
         (wasm/set! a (wasm/+ t1 t2))
         ;; round 10 of the group
         (wasm/when grp
           (wasm/set! x w11)
           (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 7) (wasm/rotr x 18)) (wasm/shr-u x 3)))
           (wasm/set! x w8)
           (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 17) (wasm/rotr x 19)) (wasm/shr-u x 10)))
           (wasm/set! w10 (wasm/+ w10 (wasm/+ s0 (wasm/+ w3 s1)))))
         (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr e 6) (wasm/rotr e 11)) (wasm/rotr e 25)))
         (wasm/set! ch (wasm/bit-xor (wasm/bit-and e f) (wasm/bit-and (wasm/bit-xor e -1) g)))
         (wasm/set! t1 (wasm/+ h (wasm/+ s1 (wasm/+ ch (wasm/+ (wasm/i32-load (wasm/+ kg 40) :memory data) w10)))))
         (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr a 2) (wasm/rotr a 13)) (wasm/rotr a 22)))
         (wasm/set! maj (wasm/bit-xor (wasm/bit-xor (wasm/bit-and a b) (wasm/bit-and a c)) (wasm/bit-and b c)))
         (wasm/set! t2 (wasm/+ s0 maj))
         (wasm/set! h g) (wasm/set! g f) (wasm/set! f e)
         (wasm/set! e (wasm/+ d t1))
         (wasm/set! d c) (wasm/set! c b) (wasm/set! b a)
         (wasm/set! a (wasm/+ t1 t2))
         ;; round 11 of the group
         (wasm/when grp
           (wasm/set! x w12)
           (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 7) (wasm/rotr x 18)) (wasm/shr-u x 3)))
           (wasm/set! x w9)
           (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 17) (wasm/rotr x 19)) (wasm/shr-u x 10)))
           (wasm/set! w11 (wasm/+ w11 (wasm/+ s0 (wasm/+ w4 s1)))))
         (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr e 6) (wasm/rotr e 11)) (wasm/rotr e 25)))
         (wasm/set! ch (wasm/bit-xor (wasm/bit-and e f) (wasm/bit-and (wasm/bit-xor e -1) g)))
         (wasm/set! t1 (wasm/+ h (wasm/+ s1 (wasm/+ ch (wasm/+ (wasm/i32-load (wasm/+ kg 44) :memory data) w11)))))
         (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr a 2) (wasm/rotr a 13)) (wasm/rotr a 22)))
         (wasm/set! maj (wasm/bit-xor (wasm/bit-xor (wasm/bit-and a b) (wasm/bit-and a c)) (wasm/bit-and b c)))
         (wasm/set! t2 (wasm/+ s0 maj))
         (wasm/set! h g) (wasm/set! g f) (wasm/set! f e)
         (wasm/set! e (wasm/+ d t1))
         (wasm/set! d c) (wasm/set! c b) (wasm/set! b a)
         (wasm/set! a (wasm/+ t1 t2))
         ;; round 12 of the group
         (wasm/when grp
           (wasm/set! x w13)
           (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 7) (wasm/rotr x 18)) (wasm/shr-u x 3)))
           (wasm/set! x w10)
           (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 17) (wasm/rotr x 19)) (wasm/shr-u x 10)))
           (wasm/set! w12 (wasm/+ w12 (wasm/+ s0 (wasm/+ w5 s1)))))
         (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr e 6) (wasm/rotr e 11)) (wasm/rotr e 25)))
         (wasm/set! ch (wasm/bit-xor (wasm/bit-and e f) (wasm/bit-and (wasm/bit-xor e -1) g)))
         (wasm/set! t1 (wasm/+ h (wasm/+ s1 (wasm/+ ch (wasm/+ (wasm/i32-load (wasm/+ kg 48) :memory data) w12)))))
         (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr a 2) (wasm/rotr a 13)) (wasm/rotr a 22)))
         (wasm/set! maj (wasm/bit-xor (wasm/bit-xor (wasm/bit-and a b) (wasm/bit-and a c)) (wasm/bit-and b c)))
         (wasm/set! t2 (wasm/+ s0 maj))
         (wasm/set! h g) (wasm/set! g f) (wasm/set! f e)
         (wasm/set! e (wasm/+ d t1))
         (wasm/set! d c) (wasm/set! c b) (wasm/set! b a)
         (wasm/set! a (wasm/+ t1 t2))
         ;; round 13 of the group
         (wasm/when grp
           (wasm/set! x w14)
           (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 7) (wasm/rotr x 18)) (wasm/shr-u x 3)))
           (wasm/set! x w11)
           (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 17) (wasm/rotr x 19)) (wasm/shr-u x 10)))
           (wasm/set! w13 (wasm/+ w13 (wasm/+ s0 (wasm/+ w6 s1)))))
         (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr e 6) (wasm/rotr e 11)) (wasm/rotr e 25)))
         (wasm/set! ch (wasm/bit-xor (wasm/bit-and e f) (wasm/bit-and (wasm/bit-xor e -1) g)))
         (wasm/set! t1 (wasm/+ h (wasm/+ s1 (wasm/+ ch (wasm/+ (wasm/i32-load (wasm/+ kg 52) :memory data) w13)))))
         (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr a 2) (wasm/rotr a 13)) (wasm/rotr a 22)))
         (wasm/set! maj (wasm/bit-xor (wasm/bit-xor (wasm/bit-and a b) (wasm/bit-and a c)) (wasm/bit-and b c)))
         (wasm/set! t2 (wasm/+ s0 maj))
         (wasm/set! h g) (wasm/set! g f) (wasm/set! f e)
         (wasm/set! e (wasm/+ d t1))
         (wasm/set! d c) (wasm/set! c b) (wasm/set! b a)
         (wasm/set! a (wasm/+ t1 t2))
         ;; round 14 of the group
         (wasm/when grp
           (wasm/set! x w15)
           (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 7) (wasm/rotr x 18)) (wasm/shr-u x 3)))
           (wasm/set! x w12)
           (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 17) (wasm/rotr x 19)) (wasm/shr-u x 10)))
           (wasm/set! w14 (wasm/+ w14 (wasm/+ s0 (wasm/+ w7 s1)))))
         (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr e 6) (wasm/rotr e 11)) (wasm/rotr e 25)))
         (wasm/set! ch (wasm/bit-xor (wasm/bit-and e f) (wasm/bit-and (wasm/bit-xor e -1) g)))
         (wasm/set! t1 (wasm/+ h (wasm/+ s1 (wasm/+ ch (wasm/+ (wasm/i32-load (wasm/+ kg 56) :memory data) w14)))))
         (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr a 2) (wasm/rotr a 13)) (wasm/rotr a 22)))
         (wasm/set! maj (wasm/bit-xor (wasm/bit-xor (wasm/bit-and a b) (wasm/bit-and a c)) (wasm/bit-and b c)))
         (wasm/set! t2 (wasm/+ s0 maj))
         (wasm/set! h g) (wasm/set! g f) (wasm/set! f e)
         (wasm/set! e (wasm/+ d t1))
         (wasm/set! d c) (wasm/set! c b) (wasm/set! b a)
         (wasm/set! a (wasm/+ t1 t2))
         ;; round 15 of the group
         (wasm/when grp
           (wasm/set! x w0)
           (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 7) (wasm/rotr x 18)) (wasm/shr-u x 3)))
           (wasm/set! x w13)
           (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 17) (wasm/rotr x 19)) (wasm/shr-u x 10)))
           (wasm/set! w15 (wasm/+ w15 (wasm/+ s0 (wasm/+ w8 s1)))))
         (wasm/set! s1 (wasm/bit-xor (wasm/bit-xor (wasm/rotr e 6) (wasm/rotr e 11)) (wasm/rotr e 25)))
         (wasm/set! ch (wasm/bit-xor (wasm/bit-and e f) (wasm/bit-and (wasm/bit-xor e -1) g)))
         (wasm/set! t1 (wasm/+ h (wasm/+ s1 (wasm/+ ch (wasm/+ (wasm/i32-load (wasm/+ kg 60) :memory data) w15)))))
         (wasm/set! s0 (wasm/bit-xor (wasm/bit-xor (wasm/rotr a 2) (wasm/rotr a 13)) (wasm/rotr a 22)))
         (wasm/set! maj (wasm/bit-xor (wasm/bit-xor (wasm/bit-and a b) (wasm/bit-and a c)) (wasm/bit-and b c)))
         (wasm/set! t2 (wasm/+ s0 maj))
         (wasm/set! h g) (wasm/set! g f) (wasm/set! f e)
         (wasm/set! e (wasm/+ d t1))
         (wasm/set! d c) (wasm/set! c b) (wasm/set! b a)
         (wasm/set! a (wasm/+ t1 t2))
             (wasm/set! grp (wasm/+ grp 1))
             (wasm/br groups)))
         (wasm/i32-store st (wasm/+ (wasm/i32-load st :memory data) a) :memory data)
         (wasm/i32-store (wasm/+ st 4) (wasm/+ (wasm/i32-load (wasm/+ st 4) :memory data) b) :memory data)
         (wasm/i32-store (wasm/+ st 8) (wasm/+ (wasm/i32-load (wasm/+ st 8) :memory data) c) :memory data)
         (wasm/i32-store (wasm/+ st 12) (wasm/+ (wasm/i32-load (wasm/+ st 12) :memory data) d) :memory data)
         (wasm/i32-store (wasm/+ st 16) (wasm/+ (wasm/i32-load (wasm/+ st 16) :memory data) e) :memory data)
         (wasm/i32-store (wasm/+ st 20) (wasm/+ (wasm/i32-load (wasm/+ st 20) :memory data) f) :memory data)
         (wasm/i32-store (wasm/+ st 24) (wasm/+ (wasm/i32-load (wasm/+ st 24) :memory data) g) :memory data)
         (wasm/i32-store (wasm/+ st 28) (wasm/+ (wasm/i32-load (wasm/+ st 28) :memory data) h) :memory data)))

     (wasm/defn sha256_stream_init {:return :none} [st]
       (wasm/i32-store st (wasm/global-get H0_INIT) :memory data)
       (wasm/i32-store (wasm/+ st 4) (wasm/global-get H1_INIT) :memory data)
       (wasm/i32-store (wasm/+ st 8) (wasm/global-get H2_INIT) :memory data)
       (wasm/i32-store (wasm/+ st 12) (wasm/global-get H3_INIT) :memory data)
       (wasm/i32-store (wasm/+ st 16) (wasm/global-get H4_INIT) :memory data)
       (wasm/i32-store (wasm/+ st 20) (wasm/global-get H5_INIT) :memory data)
       (wasm/i32-store (wasm/+ st 24) (wasm/global-get H6_INIT) :memory data)
       (wasm/i32-store (wasm/+ st 28) (wasm/global-get H7_INIT) :memory data)
       (wasm/i32-store (wasm/+ st (wasm/global-get SHA_ST_LEN_LO)) 0 :memory data)
       (wasm/i32-store (wasm/+ st (wasm/global-get SHA_ST_LEN_HI)) 0 :memory data)
       (wasm/i32-store (wasm/+ st (wasm/global-get SHA_ST_BUFLEN)) 0 :memory data))

     (wasm/defn sha256_stream_update {:return :none} [st msg_off len]
       (wasm/let [buf :- :i32 (wasm/+ st (wasm/global-get SHA_ST_BUF))
               blen :- :i32 (wasm/i32-load (wasm/+ st (wasm/global-get SHA_ST_BUFLEN)) :memory data)
               lo :- :i32 (wasm/i32-load (wasm/+ st (wasm/global-get SHA_ST_LEN_LO)) :memory data)
               take :- :i32 0]
         ;; byte count (64-bit as two words; carry when the low word wraps)
         (wasm/i32-store (wasm/+ st (wasm/global-get SHA_ST_LEN_LO)) (wasm/+ lo len) :memory data)
         (wasm/when (wasm/<u (wasm/+ lo len) lo)
           (wasm/i32-store (wasm/+ st (wasm/global-get SHA_ST_LEN_HI))
                        (wasm/+ (wasm/i32-load (wasm/+ st (wasm/global-get SHA_ST_LEN_HI)) :memory data) 1)
                        :memory data))
         ;; top up a pending partial block first
         (wasm/when (wasm/bit-and (wasm/not= blen 0) (wasm/not= len 0))
           (wasm/set! take (wasm/- 64 blen))
           (wasm/when (wasm/>u take len) (wasm/set! take len))
           (wasm/memory-copy (wasm/+ buf blen) msg_off take :memory data)
           (wasm/set! blen (wasm/+ blen take))
           (wasm/set! msg_off (wasm/+ msg_off take))
           (wasm/set! len (wasm/- len take))
           (wasm/when (wasm/= blen 64)
             (sha_compress st buf)
             (wasm/set! blen 0)))
         ;; whole blocks straight from the message
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/<u len 64))
             (sha_compress st msg_off)
             (wasm/set! msg_off (wasm/+ msg_off 64))
             (wasm/set! len (wasm/- len 64))
             (wasm/br step)))
         ;; remainder into the buffer
         (wasm/when len
           (wasm/memory-copy (wasm/+ buf blen) msg_off len :memory data)
           (wasm/set! blen (wasm/+ blen len)))
         (wasm/i32-store (wasm/+ st (wasm/global-get SHA_ST_BUFLEN)) blen :memory data)))

     ;; sha256_stream_zeros — feed `n` ZERO bytes into the stream (the
     ;; masked 48-byte addressing head of every vec slot, eve.vs vec_leaf_hash): the
     ;; pending block buffer (part of the stream state, written as message
     ;; bytes, not scrubbed) is topped up with zeros and compressed per 64.
     (wasm/defn sha256_stream_zeros {:return :none} [st n]
       (wasm/let [buf :- :i32 (wasm/+ st (wasm/global-get SHA_ST_BUF))
               blen :- :i32 (wasm/i32-load (wasm/+ st (wasm/global-get SHA_ST_BUFLEN)) :memory data)
               lo :- :i32 (wasm/i32-load (wasm/+ st (wasm/global-get SHA_ST_LEN_LO)) :memory data)
               take :- :i32 0]
         (wasm/i32-store (wasm/+ st (wasm/global-get SHA_ST_LEN_LO)) (wasm/+ lo n) :memory data)
         (wasm/when (wasm/<u (wasm/+ lo n) lo)
           (wasm/i32-store (wasm/+ st (wasm/global-get SHA_ST_LEN_HI))
                        (wasm/+ (wasm/i32-load (wasm/+ st (wasm/global-get SHA_ST_LEN_HI)) :memory data) 1)
                        :memory data))
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/zero? n))
             (wasm/set! take (wasm/- 64 blen))
             (wasm/when (wasm/>u take n) (wasm/set! take n))
             (wasm/memory-fill (wasm/+ buf blen) 0 take :memory data)
             (wasm/set! blen (wasm/+ blen take))
             (wasm/set! n (wasm/- n take))
             (wasm/when (wasm/= blen 64)
               (sha_compress st buf)
               (wasm/set! blen 0))
             (wasm/br step)))
         (wasm/i32-store (wasm/+ st (wasm/global-get SHA_ST_BUFLEN)) blen :memory data)))

     (wasm/defn sha256_stream_final {:return :none} [st out_off]
       (wasm/let [buf :- :i32 (wasm/+ st (wasm/global-get SHA_ST_BUF))
               blen :- :i32 (wasm/i32-load (wasm/+ st (wasm/global-get SHA_ST_BUFLEN)) :memory data)
               lo :- :i32 (wasm/i32-load (wasm/+ st (wasm/global-get SHA_ST_LEN_LO)) :memory data)
               hi :- :i32 (wasm/i32-load (wasm/+ st (wasm/global-get SHA_ST_LEN_HI)) :memory data)]
         (wasm/i32-store8 (wasm/+ buf blen) 128 :memory data)
         (wasm/set! blen (wasm/+ blen 1))
         (wasm/when (wasm/>u blen 56)
           (wasm/memory-fill (wasm/+ buf blen) 0 (wasm/- 64 blen) :memory data)
           (sha_compress st buf)
           (wasm/set! blen 0))
         (wasm/memory-fill (wasm/+ buf blen) 0 (wasm/- 56 blen) :memory data)
         ;; bit length, big-endian 64-bit: hi:lo bytes << 3
         (write_be32 (wasm/+ buf 56) (wasm/bit-or (wasm/shl hi 3) (wasm/shr-u lo 29)))
         (write_be32 (wasm/+ buf 60) (wasm/shl lo 3))
         (sha_compress st buf)
         (write_be32 out_off (wasm/i32-load st :memory data))
         (write_be32 (wasm/+ out_off 4) (wasm/i32-load (wasm/+ st 4) :memory data))
         (write_be32 (wasm/+ out_off 8) (wasm/i32-load (wasm/+ st 8) :memory data))
         (write_be32 (wasm/+ out_off 12) (wasm/i32-load (wasm/+ st 12) :memory data))
         (write_be32 (wasm/+ out_off 16) (wasm/i32-load (wasm/+ st 16) :memory data))
         (write_be32 (wasm/+ out_off 20) (wasm/i32-load (wasm/+ st 20) :memory data))
         (write_be32 (wasm/+ out_off 24) (wasm/i32-load (wasm/+ st 24) :memory data))
         (write_be32 (wasm/+ out_off 28) (wasm/i32-load (wasm/+ st 28) :memory data))))
   ])
