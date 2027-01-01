;; kmap.vs — the kernel's map-key codec (tk* encode a key leaf, fk* decode it, plus composite block-ref keys),
;; used by vs.kernel-collections (knc).
;; These bodies run INSIDE the kernel module: kernel.vs splices `body`, so
;; the K1 build lowers them like every other kernel fn and their slab reads
;; and writes go through the same path. (Run as a separate module doing RAW
;; loads/stores over the shared memory, they would stage ciphertext for the
;; wrong position under K1.)
;; The bodies were generated from WAT by wat-to-vs.vs (raw pipeline): imports
;; dropped (the kernel defines every callee), `kk/` prefixes stripped,
;; private helpers prefixed `km_` for the flat splice namespace.
;; vs.kernel-k-twins hands knc these exports.

(ns vs.kernel.wasm.kmap {:vs/lang true})

(def body
  '[(wasm/defn- km_alloc_sized [size]
    (wasm/let [cls 0 blk 0] (wasm/if (wasm/<=u size 64) (wasm/set! cls 4) (wasm/do (wasm/set! cls (size_to_class size)) (wasm/when (wasm/< cls 0) (wasm/unreachable)))) (wasm/set! blk (alloc_block cls)) (wasm/when (wasm/< blk 0) (wasm/unreachable)) blk))

     ;; L08 K1: `src` is ALWAYS the km_alloc_sized staging block of the caller (tkn / tks / tkb / tkz / tkr).
     ;; string_create COPIES the n bytes into a fresh leaf (it does not adopt the block), so the staging block is dead the
     ;; moment the copy is made: released through the allocator's own free (out of band: no zeroing, no arena). Without
     ;; this every key mint left one class-4 block behind (measured 2026-10-13: +1001 per 1,000 `(assoc big :k3 3)`).
     (wasm/defn- km_mk_leaf [src n]
    (wasm/let [leaf (string_create src n) d 0]
      (wasm/set! d (free_block_off src))
      leaf))

     (wasm/defn tkn [v :- :f64]
    (wasm/let [b (km_alloc_sized 9)] (wasm/i32-store8 b 0) (wasm/f64-store b v :offset 1 :align 1) (km_mk_leaf b 9)))

     ;; tks — a string-kind key [1][bytes], at most 8,192 bytes: the leaf is staged in one bitmap-class block and its
     ;; bytes sit inline in a HAMT node (hamt.vs: a node is at most 65,535 B). A program's longer text never reaches it:
     ;; program_runtime.vs $k7tokey keys it by content through tkr ([4][sha32], K6 of ExtCID v3 Phase B, B0's build).
     (wasm/defn tks [src len]
    (wasm/let [b 0] (wasm/when (wasm/>u len 8192) (wasm/unreachable)) (wasm/set! b (km_alloc_sized (wasm/+ len 1))) (wasm/i32-store8 b 1) (wasm/memory-copy (wasm/+ b 1) src len) (km_mk_leaf b (wasm/+ len 1))))

     (wasm/defn tkb [v]
    (wasm/let [b (km_alloc_sized 2)] (wasm/i32-store8 b 2) (wasm/i32-store8 b (wasm/not= v 0) :offset 1) (km_mk_leaf b 2)))

     (wasm/defn tkz []
    (wasm/let [b (km_alloc_sized 1)] (wasm/i32-store8 b 3) (km_mk_leaf b 1)))

     (wasm/defn fkk [off]
    (wasm/let [p (wasm/i32-load8-u (string_bytes_off off))] (wasm/when (wasm/zero? p) (wasm/return 1)) (wasm/when (wasm/= p 1) (wasm/return 2)) (wasm/when (wasm/= p 2) (wasm/return 3)) (wasm/when (wasm/= p 3) (wasm/return 4)) (wasm/when (wasm/= p 4) (wasm/return 5)) 0))

     (wasm/defn fkn {:return :f64} [off]
    (wasm/f64-load (string_bytes_off off) :offset 1 :align 1))

     (wasm/defn fkb [off]
    (wasm/= (wasm/i32-load8-u (string_bytes_off off) :offset 1) 1))

     (wasm/defn fko [off]
    (wasm/+ (string_bytes_off off) 1))

     (wasm/defn fkl [off]
    (wasm/- (string_length off) 1))

     ;; ── composite keys (maps and sets keyed by collections).
     ;; A kernel-block REF as a
     ;; key: leaf = [4][sha32]. Identity = the block's content SHA (sealed
     ;; kernel blocks are content-addressed), so two structurally-equal keys
     ;; minted apart meet as ONE key, and hashing/compare stay the plain
     ;; key-byte paths every hamt site already runs. `keys`/seq recover the
     ;; block through the sha->abs INTERN registry whose handle is header slot KI_SLOT
     ;; (496; band 452..511: 456/460 alloc, 464..472 retire, 476 aes,
     ;; 480..488 ks, 492 sstruct). Interned key blocks stay reachable from
     ;; that registry. fkk answers 5 for this prefix.
     ;;
     ;; THE REGISTRY IS AN ATOM (model-migration P1, census R21; scope §6 P1,
     ;; §14.4 — tally.vs THE REGISTRY ATOM). KI_SLOT is a SET-ONCE handle
     ;; (scope §1 S3; 0 none) to a kernel-level atom of the runtime domain
     ;; whose value is the sha -> abs HAMT, published by ONE CAS of the cell
     ;; from 0. A registration is a SWAP (pinned: read the current HAMT, look
     ;; for the sha, hm_assoc's path copy, tally_atom_cas — THE TALLY reclaims
     ;; the superseded path, a lost swap's candidate is freed and the swap
     ;; retried from the fresh value), so the FIRST interned block for a sha
     ;; stays the one answered: a worker whose swap lost to an equal key finds
     ;; it on the retry. A lookup pins and reads the current value. No lock,
     ;; no init flag (cells 564 / 568, which held them, are retired:
     ;; header-map.vs).
     (wasm/global KI_SLOT 496)

     ;; the registry's atom, minted on first use: the cell's set-once CAS from 0 (scope §1 S3)
     (wasm/defn- ki_registry []
       (wasm/let [a :- :i32 (wasm/atomic-load :i32 (wasm/global-get KI_SLOT))
               n :- :i32 0]
         (wasm/when a (wasm/return a))
         (wasm/set! n (tally_reg_new))
         (wasm/when (wasm/< n 0) (wasm/return n))
         (tally_reg_settle n (wasm/atomic-rmw-cas :i32 (wasm/global-get KI_SLOT) 0 n))))
     (wasm/defn tkr [abs]
       (wasm/let [tmp :- :i32 0   ;; one 64-B slot: the image @32..63
               sha :- :i32 0
               b :- :i32 0
               a :- :i32 0
               root :- :i32 0
               hash :- :i32 0
               val :- :i32 0
               flag :- :i32 0
               r :- :i32 0
               g :- :i32 -1]
         ;; the key image, computed here: a slot written under the defer flag carries zeros (L14 C5), a key never does —
         ;; and one whose digest needs a page this slab does not hold (eve.vs THE SEAL MISS) is no key: the page is faulted
         ;; in, tmp released first, and the image made again (program_runtime.vs pg_tkr is the guard). Before (2026-12-25)
         ;; the key was then the digest over 32 zero bytes, one key for every value alike but for the absent page
         (wasm/block done
           (wasm/loop again
             (wasm/set! tmp (alloc_block (size_to_class (wasm/global-get EXTCID_CORE))))
             (wasm/when (wasm/< tmp 0) (wasm/return tmp))
             (wasm/global-set ThreadUnsafe_EVE_SER_MISS 0)
             (wasm/drop (_slot_image tmp abs))
             (wasm/br-if done (wasm/zero? (wasm/global-get ThreadUnsafe_EVE_SER_MISS)))
             (wasm/drop (free_block_off tmp))
             (wasm/drop (_ser_miss_serve))
             (wasm/br again)))
         (wasm/set! sha (wasm/+ tmp (wasm/global-get EXTCID_SHA_OFF)))
         (wasm/set! b (km_alloc_sized (wasm/+ 1 (wasm/global-get EXTCID_SHA_SIZE))))   ;; the canon [4][sha]
         (wasm/i32-store8 b 4)
         (wasm/memory-copy (wasm/+ b 1) sha (wasm/global-get EXTCID_SHA_SIZE))
         (wasm/set! a (ki_registry))
         (wasm/when (wasm/< a 0) (wasm/return a))
         ;; hash: the key's xxh3_128 @+0 (16 B) and hm_get's out @+16 (8 B); val: abs, the 4 value bytes; flag: hm_assoc's
         (wasm/set! hash (alloc_block 3)) (wasm/set! val (alloc_block 3)) (wasm/set! flag (alloc_block 3))
         (wasm/when (wasm/bit-or (wasm/< hash 0) (wasm/bit-or (wasm/< val 0) (wasm/< flag 0))) (wasm/return -1))
         (xxh3_128 sha (wasm/global-get EXTCID_SHA_SIZE) hash)
         (wasm/i32-store val abs :memory data)
         ;; THE READER'S PIN: the HAMT this swap reads and copies is not freed under it by a concurrent swap's commit
         (wasm/set! g (retire_begin_read))
         (wasm/block done
           (wasm/loop swap
             (wasm/set! root (tally_atom_now a))
             ;; FIRST interned block wins: an equal-content key minted later maps to the block already interned (hm_assoc
             ;; would REPLACE the value — measured on a standalone build: fkr returned the newer abs)
             (wasm/br-if done (hm_get root hash sha (wasm/global-get EXTCID_SHA_SIZE) (wasm/+ hash 16)))
             (wasm/drop (tally_quiet_begin))   ;; THE TALLY: the registry's nodes are no scope's (no open log notes them)
             (wasm/set! r (hm_assoc root hash sha (wasm/global-get EXTCID_SHA_SIZE) val 4 flag))
             (wasm/drop (tally_quiet_end))
             (wasm/when (wasm/< r 0)
               (wasm/when (wasm/>= g 0) (wasm/drop (retire_end_read g)))
               (wasm/return r))
             (wasm/set! r (tally_atom_cas a root r))
             (wasm/when (wasm/= r 1)
               ;; THE TALLY: the registry keeps abs for the run (its 4 value bytes are no edge the tally reads)
               (wasm/drop (tally_permanent abs))
               (wasm/br done))
             ;; -2: a candidate on another domain's page (tally_atom_cas's FOREIGN REFUSAL) — refused, never retried for ever
             (wasm/when (wasm/< r 0) (wasm/unreachable))
             (wasm/br swap)))
         (wasm/when (wasm/>= g 0) (wasm/drop (retire_end_read g)))
         (wasm/set! r (free_block_off hash)) (wasm/set! r (free_block_off val)) (wasm/set! r (free_block_off flag))
         (wasm/set! r (free_block_off tmp))
         (km_mk_leaf b (wasm/+ 1 (wasm/global-get EXTCID_SHA_SIZE)))))
     ;; the block a [4][sha] key names, 0 when the registry has none — pinned while the HAMT is walked and the value read
     (wasm/defn fkr [off]
       (wasm/let [a :- :i32 (wasm/atomic-load :i32 (wasm/global-get KI_SLOT))
               sha :- :i32 (wasm/+ (string_bytes_off off) 1)
               hash :- :i32 0
               out :- :i32 0
               found :- :i32 0
               abs :- :i32 0
               g :- :i32 -1]
         (wasm/when (wasm/zero? a) (wasm/return 0))
         (wasm/set! hash (alloc_block 3))
         (wasm/when (wasm/< hash 0) (wasm/return 0))
         (wasm/set! out (alloc_block 3))
         (wasm/when (wasm/< out 0) (wasm/set! found (free_block_off hash)) (wasm/return 0))
         (xxh3_128 sha (wasm/global-get EXTCID_SHA_SIZE) hash)
         (wasm/set! g (retire_begin_read))
         (wasm/set! found (hm_get (tally_atom_now a) hash sha (wasm/global-get EXTCID_SHA_SIZE) out))
         (wasm/when found
           (wasm/set! abs (wasm/i32-load (wasm/i32-load out :memory data) :memory data)))
         (wasm/when (wasm/>= g 0) (wasm/drop (retire_end_read g)))
         (wasm/set! found (free_block_off hash))
         (wasm/set! found (free_block_off out))
         abs))

     (wasm/defn mc []
    (hm_create))

     (wasm/defn kp [root keyLeaf]
    (wasm/not= (hm_contains_key_off root keyLeaf) 0))
   ])
