;; sstruct.vs — the slab-struct genus in the kernel (K-6 of the 2026-09-03
;; pivot, step A): eve slab_struct.js's shape registry + fixed-layout struct
;; blocks, slab-resident so every thread sees one registry (eve's is a
;; per-thread JS Map — the very thing that could not cross the auto-par
;; boundary, rule 11).
;;
;; SHAPE RECORD block (its offset IS the shape id; stable per slab):
;;   +0..255  the own header (EXTCID_OWN) · +256 tag T_SSHAPE (0x1D) · +257 n:i32 · +261 stride:i32
;;   +265     fields: n × 16 B — [key_off:i32][key_len:i32][type:i32][field_off:i32]
;;            (key bytes live in a STRING_LEAF the record points at)
;; Field types (eve slab_struct.js): 1 int32 (4 B, align 4) · 2 float64
;; (8, 8) · 3 boolean (1, 1) · 4 ref (a 64-B slot, EXTCID_CORE, align 8) · 5 int64 (8, 8 — c-speed U2.1 K6a, PLAN.md
;; §2.B 1: a Long field, raw; before it a code 5 took the ref arm's 64 B). The
;; layout is eve's _computeLayout over the keys AS GIVEN (the caller — the
;; .vs wrapper — sorts them, as registerShape does): header 8 B, each field
;; aligned, stride rounded to 8.
;; REGISTRY: a kernel hamt keyed by the signature bytes (the caller's
;; "k:type|k:type" string) → the record offset, the value of an ATOM whose
;; set-once handle is kernel header slot 492 (SS_REG_SLOT; the 452..511 band
;; eve.vs leaves free). Lazily created; a registration is a swap (below).
;; STRUCT block: +0..255 the own header · +256 tag T_SSTRUCT (0x1A, eve's id) ·
;; +257 flags:u8 · +258 pad:2 · +260 shape:i32 · +264.. fields at
;; 264 + (field_off - 8). The body (tag through the last field) is `stride` bytes from +256 (eve's 8-B header lands
;; on tag+flags+pad+shape), so a struct is 256 + stride bytes. Persistent: struct_set allocates a copy.
;; Rule 12 (never zero, no scratch): struct_alloc writes the block's HEADER only (ExtCID, tag, flags, shape) and
;; leaves the payload as the allocator handed it — stale bytes and all. A fixed-layout block is BUILT, not cleared:
;; the constructor writes every live field from its initial value (struct_put / struct_put_f64, one call per field of
;; the shape, before the block is handed to anyone) — a field the builder does not write is the builder's bug, and no
;; memset hides it. struct_set copies the whole payload of an already-built struct (every live byte overwritten).
;; Field accessors: struct_get (int32 · boolean 0/1 · ref = the referenced value word), struct_get_f64, struct_get_i64;
;; writers struct_put (int32 · boolean · ref: the field's whole 64-B slot written by eve.vs slot_store), struct_put_f64,
;; struct_put_i64. The flags byte @+257 is struct_alloc's operand (PLAN.md §2.B 2: a tuple's 0x40 typed, 0x80|n uniform;
;; 0 a plain struct).

(ns vs.kernel.wasm.sstruct {:vs/lang true})

(def body
  '[
     (wasm/global SS_REG_SLOT      492)     ;; header slot: the shape registry's atom, a set-once handle (0 = none); band 452..511: 456/460 alloc, 464..472 retire, 476 aes, 480..488 ks
     (wasm/global T_SSHAPE         0x1D)
     (wasm/global T_SSTRUCT        0x1A)
     (wasm/global SS_REC_N         257)
     (wasm/global SS_REC_STRIDE    261)
     (wasm/global SS_REC_FIELDS    265)
     (wasm/global SS_FIELD_SIZE     16)
     (wasm/global SS_HDR             8)     ;; eve HEADER_SIZE — field offsets are relative to this layout
     (wasm/global SS_BLK_FIELDS    264)     ;; struct block: where eve's byte 8 lands (256 + 8)
     (wasm/global SS_T_INT32 1) (wasm/global SS_T_F64 2) (wasm/global SS_T_BOOL 3) (wasm/global SS_T_REF 4)
     (wasm/global SS_T_I64 5)     ;; int64 (c-speed U2.1 K6a): 8 B, align 8, raw — the tally reads only type-4 fields

     (wasm/defn- ss_type_size [t]
       (wasm/if (wasm/= t (wasm/global-get SS_T_INT32)) 4
         (wasm/if (wasm/bit-or (wasm/= t (wasm/global-get SS_T_F64)) (wasm/= t (wasm/global-get SS_T_I64))) 8
           (wasm/if (wasm/= t (wasm/global-get SS_T_BOOL)) 1 (wasm/global-get EXTCID_CORE)))))
     (wasm/defn- ss_type_align [t]
       (wasm/if (wasm/= t (wasm/global-get SS_T_INT32)) 4
         (wasm/if (wasm/bit-or (wasm/= t (wasm/global-get SS_T_F64)) (wasm/= t (wasm/global-get SS_T_I64))) 8
           (wasm/if (wasm/= t (wasm/global-get SS_T_BOOL)) 1 8))))

     ;; THE SHAPE REGISTRY IS AN ATOM (model-migration P1, census R22; scope §6 P1, §14.4 — tally.vs THE REGISTRY ATOM).
     ;; SS_REG_SLOT is a SET-ONCE handle (scope §1 S3; 0 none) to a kernel-level atom of the runtime domain whose value is
     ;; the signature -> shape-id HAMT, published by ONE CAS of the cell from 0. A registration is a SWAP (pinned: read
     ;; the current HAMT, look for the signature, hm_assoc's path copy, tally_atom_cas — THE TALLY reclaims the superseded
     ;; path, a lost swap's candidate is freed and the swap retried from the fresh value), so two workers cannot mint two
     ;; shape ids for one signature (P0-13): one swap wins, the other finds the winner's id on its retry. No lock, no init
     ;; flag (cells 572 / 576, which held them, are retired: header-map.vs).
     (wasm/defn- ss_registry []
       (wasm/let [a :- :i32 (wasm/atomic-load :i32 (wasm/global-get SS_REG_SLOT))
               n :- :i32 0]
         (wasm/when a (wasm/return a))
         (wasm/set! n (tally_reg_new))
         (wasm/when (wasm/< n 0) (wasm/return n))
         (tally_reg_settle n (wasm/atomic-rmw-cas :i32 (wasm/global-get SS_REG_SLOT) 0 n))))

     ;; shape_lookup_sig(sig_off, sig_len) → shape id | 0 when unregistered.
     ;; (eve lookupShapeBySignature; the signature is the caller's sorted
     ;; "k:type|k:type" bytes.) Pinned while the registry's current HAMT is walked and the id read.
     (wasm/defn shape_lookup_sig [sig_off sig_len]
       (wasm/let [a :- :i32 (wasm/atomic-load :i32 (wasm/global-get SS_REG_SLOT))
               hash :- :i32 0
               out :- :i32 0
               found :- :i32 0
               id :- :i32 0
               g :- :i32 -1]
         (wasm/when (wasm/zero? a) (wasm/return 0))
         (wasm/set! hash (alloc_block 3))
         (wasm/when (wasm/< hash 0) (wasm/return 0))
         (wasm/set! out (alloc_block 3))
         (wasm/when (wasm/< out 0) (wasm/set! id (free_block_off hash)) (wasm/return 0))
         (xxh3_128 sig_off sig_len hash)
         (wasm/set! g (retire_begin_read))
         (wasm/set! found (hm_get (tally_atom_now a) hash sig_off sig_len out))
         (wasm/when found
           (wasm/set! id (wasm/i32-load (wasm/i32-load out :memory data) :memory data)))
         (wasm/when (wasm/>= g 0) (wasm/drop (retire_end_read g)))
         (wasm/set! found (free_block_off hash))
         (wasm/set! found (free_block_off out))
         id))

     ;; shape_register(sig_off, sig_len, n, keys_off, types_off) → shape id.
     ;; keys_off: n × [key_off:i32][key_len:i32] (the key bytes anywhere in
     ;; slab memory — they are COPIED into one STRING_LEAF per key so the
     ;; record owns them); types_off: n × i32 type codes. Idempotent on the
     ;; signature (the existing id is returned).
     ;; THE TALLY (tally.vs): a shape lives for the run — the registry's nodes, the shape record and its key leaves are
     ;; no scope's, so no open log notes them
     (wasm/defn shape_register [sig_off sig_len n keys_off types_off]
       (wasm/let [r :- :i32 0]
         (wasm/drop (tally_quiet_begin))
         (wasm/set! r (shape_register_q sig_off sig_len n keys_off types_off))
         (wasm/drop (tally_quiet_end))
         r))
     ;; the record and its key leaves built here are published only by the swap that registers them: a registration that
     ;; finds the signature registered by a worker whose swap won (P0-13) frees them — seen by no one, noted by no log
     (wasm/defn- shape_register_q [sig_off sig_len n keys_off types_off]
       (wasm/let [existing :- :i32 (shape_lookup_sig sig_off sig_len)
               rec :- :i32 0
               a :- :i32 0
               root :- :i32 0
               off :- :i32 (wasm/global-get SS_HDR)
               i :- :i32 0
               t :- :i32 0
               al :- :i32 0
               f :- :i32 0
               kb :- :i32 0
               hash :- :i32 0
               val :- :i32 0
               flag :- :i32 0
               r :- :i32 0
               g :- :i32 -1]
         (wasm/when existing (wasm/return existing))
         (wasm/set! rec (alloc_block (size_to_class (wasm/+ (wasm/global-get SS_REC_FIELDS) (wasm/* n (wasm/global-get SS_FIELD_SIZE))))))
         (wasm/when (wasm/< rec 0) (wasm/return rec))
         (init_block_extcid rec)
         (write_block_type_tag rec (wasm/global-get T_SSHAPE))
         (wasm/i32-store (wasm/+ rec (wasm/global-get SS_REC_N)) n :memory data)
         (wasm/block d
           (wasm/loop nxt
             (wasm/br-if d (wasm/>=u i n))
             (wasm/set! t (wasm/i32-load (wasm/+ types_off (wasm/* i 4)) :memory data))
             (wasm/set! al (ss_type_align t))
             (wasm/when (wasm/rem-u off al) (wasm/set! off (wasm/+ off (wasm/- al (wasm/rem-u off al)))))
             (wasm/set! f (wasm/+ rec (wasm/+ (wasm/global-get SS_REC_FIELDS) (wasm/* i (wasm/global-get SS_FIELD_SIZE)))))
             (wasm/set! kb (string_create (wasm/i32-load (wasm/+ keys_off (wasm/* i 8)) :memory data)
                                       (wasm/i32-load (wasm/+ keys_off (wasm/+ (wasm/* i 8) 4)) :memory data)))
             (wasm/when (wasm/< kb 0) (wasm/return kb))
             (wasm/i32-store f kb :memory data)
             (wasm/i32-store (wasm/+ f 4) (wasm/i32-load (wasm/+ keys_off (wasm/+ (wasm/* i 8) 4)) :memory data) :memory data)
             (wasm/i32-store (wasm/+ f 8) t :memory data)
             (wasm/i32-store (wasm/+ f 12) off :memory data)
             (wasm/set! off (wasm/+ off (ss_type_size t)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br nxt)))
         (wasm/when (wasm/rem-u off 8) (wasm/set! off (wasm/+ off (wasm/- 8 (wasm/rem-u off 8)))))
         (wasm/i32-store (wasm/+ rec (wasm/global-get SS_REC_STRIDE)) off :memory data)
         ;; THE SHAPE SEAL (ss_shape_seal): the record's digest is SHA-256 of its tag byte and its signature, written into
         ;; its SHA field before the swap publishes it — the same bytes in every process for one type, apart for two types
         ;; of one field list (the signature leads with the qualified name). program_runtime.vs $wide_struct seeds a
         ;; struct's hash with these bytes. MEASURED before (struct_value_test, 2026-11-20): init_block_extcid's SHA field
         ;; was never written, every shape's seed 32 zero bytes, and (hash (P. 1 2)) = (hash (P2. 1 2)). sha256's own
         ;; state under its lock, as eve.vs _val_canon_sha: nothing allocated.
         (sha_workspace_lock)
         (sha256_stream_init (wasm/global-get SHA_PAD_BASE))
         (sha256_stream_update (wasm/global-get SHA_PAD_BASE) (wasm/+ rec 256) 1)
         (sha256_stream_update (wasm/global-get SHA_PAD_BASE) sig_off sig_len)
         (sha256_stream_final (wasm/global-get SHA_PAD_BASE) (wasm/+ rec (wasm/global-get EXTCID_SHA_OFF)))
         (sha_workspace_unlock)
         ;; register: registry[sig] = rec (value = 4 bytes holding rec), one swap of the registry's atom
         (wasm/set! a (ss_registry))
         (wasm/when (wasm/< a 0) (wasm/return a))
         ;; hash: the signature's xxh3_128 @+0 (16 B) and hm_get's out @+16 (8 B); val: rec, the 4 value bytes; flag: hm_assoc's
         (wasm/set! hash (alloc_block 3)) (wasm/set! val (alloc_block 3)) (wasm/set! flag (alloc_block 3))
         (wasm/when (wasm/bit-or (wasm/< hash 0) (wasm/bit-or (wasm/< val 0) (wasm/< flag 0))) (wasm/return -1))
         (xxh3_128 sig_off sig_len hash)
         (wasm/i32-store val rec :memory data)
         ;; THE READER'S PIN: the HAMT this swap reads and copies is not freed under it by a concurrent swap's commit
         (wasm/set! g (retire_begin_read))
         (wasm/block done
           (wasm/loop swap
             (wasm/set! root (tally_atom_now a))
             ;; registered meanwhile by a worker whose swap won: its id answers
             (wasm/when (hm_get root hash sig_off sig_len (wasm/+ hash 16))
               (wasm/set! existing (wasm/i32-load (wasm/i32-load (wasm/+ hash 16) :memory data) :memory data))
               (wasm/br done))
             (wasm/set! r (hm_assoc root hash sig_off sig_len val 4 flag))
             (wasm/when (wasm/< r 0)
               (wasm/when (wasm/>= g 0) (wasm/drop (retire_end_read g)))
               (wasm/return r))
             (wasm/set! r (tally_atom_cas a root r))
             (wasm/br-if done (wasm/= r 1))
             ;; -2: a candidate on another domain's page (tally_atom_cas's FOREIGN REFUSAL) — refused, never retried for ever
             (wasm/when (wasm/< r 0) (wasm/unreachable))
             (wasm/br swap)))
         (wasm/when (wasm/>= g 0) (wasm/drop (retire_end_read g)))
         (wasm/set! r (free_block_off hash)) (wasm/set! r (free_block_off val)) (wasm/set! r (free_block_off flag))
         (wasm/when existing
           ;; this record lost to the winner's: it and its key leaves, published nowhere, are freed (rule 12: the
           ;; descriptor reclaimed, the bytes forgotten)
           (wasm/set! i 0)
           (wasm/block fd
             (wasm/loop fl
               (wasm/br-if fd (wasm/>=u i n))
               (wasm/set! r (free_block_off (wasm/i32-load (wasm/+ rec (wasm/+ (wasm/global-get SS_REC_FIELDS)
                                                                             (wasm/* i (wasm/global-get SS_FIELD_SIZE))))
                                                           :memory data)))
               (wasm/set! i (wasm/+ i 1))
               (wasm/br fl)))
           (wasm/set! r (free_block_off rec))
           (wasm/return existing))
         rec))

     (wasm/defn shape_count [shape] (wasm/i32-load (wasm/+ shape (wasm/global-get SS_REC_N)) :memory data))
     (wasm/defn shape_stride [shape] (wasm/i32-load (wasm/+ shape (wasm/global-get SS_REC_STRIDE)) :memory data))
     ;; per-field accessors by index i
     (wasm/defn- ss_field [shape i]
       (wasm/+ shape (wasm/+ (wasm/global-get SS_REC_FIELDS) (wasm/* i (wasm/global-get SS_FIELD_SIZE)))))
     (wasm/defn shape_key_block [shape i] (wasm/i32-load (ss_field shape i) :memory data))       ;; STRING_LEAF
     (wasm/defn shape_field_type [shape i] (wasm/i32-load (wasm/+ (ss_field shape i) 8) :memory data))
     (wasm/defn shape_field_off [shape i] (wasm/i32-load (wasm/+ (ss_field shape i) 12) :memory data))

     (wasm/defn- ss_bytes_eq [a b len]
       (wasm/let [i :- :i32 0]
         (wasm/block d
           (wasm/loop nxt
             (wasm/br-if d (wasm/>=u i len))
             (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ a i) :memory data) (wasm/i32-load8-u (wasm/+ b i) :memory data))
               (wasm/return 0))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br nxt)))
         1))

     ;; shape_index_of(shape, key_off, key_len) → field index | -1 (linear;
     ;; shapes are small).
     (wasm/defn shape_index_of [shape key_off key_len]
       (wasm/let [n :- :i32 (shape_count shape)
               i :- :i32 0
               f :- :i32 0
               kb :- :i32 0]
         (wasm/block d
           (wasm/loop nxt
             (wasm/br-if d (wasm/>=u i n))
             (wasm/set! f (ss_field shape i))
             (wasm/when (wasm/= (wasm/i32-load (wasm/+ f 4) :memory data) key_len)
               (wasm/set! kb (wasm/i32-load f :memory data))
               (wasm/when (ss_bytes_eq (string_bytes_off kb) key_off key_len) (wasm/return i)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br nxt)))
         -1))

     ;; ── structs ──
     ;; struct_alloc(shape, flags) → block: the header written (ExtCID, tag, the flags byte, shape id); the payload is NOT
     ;; touched (rule 12: no memset) — the caller writes all shape_count(shape) fields with struct_put / struct_put_f64 /
     ;; struct_put_i64 before it publishes the block. flags is the byte @+257 (c-speed U2.1 K6a, PLAN.md §2.B 2 "the
     ;; constructor writes the flags"): 0 a plain struct, 0x40 a typed tuple, 0x80|n a uniform tuple of n Longs — written
     ;; here, by the constructor, never after (a tuple built with flags 0 is B-1.5's defect). A negative answer is the
     ;; allocator's failure.
     ;; THE EDGE WORDS AT THE MAKE (P, 2026-12-09): each REF field's EDGE WORD — the slot's inner-offset word @+16, which
     ;; the tally's walk reads as the field's edge (tally.vs tl_edges: blk + 272 + the field's offset) — is written here,
     ;; "no edge" (0: under HEADER_SIZE, refused by tl_ref_shaped and tl_is_block), before the block is answered. The walk
     ;; can run before the builder's stores: the FIRST ref store publishes the block under its log (program_runtime.vs
     ;; sst_put's tally_store, the K6 arm: a hold that walks the edges, BEFORE the field's own slot_store), and a builder
     ;; that answers the block from a call before writing it (core.vs prog-h-tup-new) is kept by that call's scope close —
     ;; a hold and a walk. Before, both walks read the reused block's stale slots — the previous occupant's field values —
     ;; and held each as an edge the struct does not own: a count on a stranger, never given back (the store drops old 0).
     ;; MEASURED before (pair 220fc409133a1236, the scoreboard under perf record --call-graph dwarf,
     ;; /dev/shm/p-prof/Gsd.data, stored-record): tl_hold_one 22 of rt-struct-set-mut's samples ran under the first
     ;; store's publish walk (tl_hold_dn's worklist pop), when no field had been written yet. Only the edge word is written,
     ;; one per ref field; the payload is otherwise the builder's (rule 12: the builder initialises every field that is
     ;; read, and the walk reads this one first); slot_store writes the whole slot, this word with it.
     (wasm/defn struct_alloc [shape flags]
       (wasm/let [stride :- :i32 (shape_stride shape)
               blk :- :i32 (alloc_block (size_to_class (wasm/+ 256 stride)))
               n :- :i32 0
               i :- :i32 0
               f :- :i32 0]
         (wasm/when (wasm/< blk 0) (wasm/return blk))
         (init_block_extcid blk)
         (write_block_type_tag blk (wasm/global-get T_SSTRUCT))
         (wasm/i32-store8 (wasm/+ blk 257) flags :memory data)
         (wasm/i32-store16 (wasm/+ blk 258) 0 :memory data)
         (wasm/i32-store (wasm/+ blk 260) shape :memory data)
         (wasm/set! n (wasm/i32-load (wasm/+ shape (wasm/global-get SS_REC_N)) :memory data))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i n))
             (wasm/set! f (wasm/+ shape (wasm/+ (wasm/global-get SS_REC_FIELDS) (wasm/shl i 4))))
             (wasm/when (wasm/= (wasm/i32-load (wasm/+ f 8) :memory data) (wasm/global-get SS_T_REF))
               (wasm/i32-store (wasm/+ blk (wasm/+ 272 (wasm/i32-load (wasm/+ f 12) :memory data))) 0 :memory data))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         blk))
     (wasm/defn struct_shape [s] (wasm/i32-load (wasm/+ s 260) :memory data))
     (wasm/defn struct_is [s] (wasm/if (wasm/= (wasm/i32-load8-u (wasm/+ s 256) :memory data) (wasm/global-get T_SSTRUCT)) 1 0))
     ;; struct_field_addr(s, i) → the field's slab offset (read it by its type)
     (wasm/defn struct_field_addr [s i]
       (wasm/+ s (wasm/+ (wasm/global-get SS_BLK_FIELDS)
                   (wasm/- (shape_field_off (struct_shape s) i) (wasm/global-get SS_HDR)))))
     ;; struct_get(s, i) → i32: field i of an int32 field (sign kept), a boolean field (0 | 1), a ref field (the value word
     ;; its slot references: the slot's inner offset, +16). A float64 field is struct_get_f64's — asking this for one is a
     ;; caller bug and traps rather than answer half of a double.
     (wasm/defn struct_get [s i]
       (wasm/let [a :- :i32 (struct_field_addr s i)
               t :- :i32 (shape_field_type (struct_shape s) i)]
         (wasm/when (wasm/= t (wasm/global-get SS_T_INT32)) (wasm/return (wasm/i32-load a :memory data)))
         (wasm/when (wasm/= t (wasm/global-get SS_T_BOOL)) (wasm/return (wasm/i32-load8-u a :memory data)))
         (wasm/when (wasm/= t (wasm/global-get SS_T_REF)) (wasm/return (eve_slot_child a)))
         (wasm/unreachable)))
     (wasm/defn struct_get_f64 {:return :f64} [s i]
       (wasm/f64-load (struct_field_addr s i) :memory data))
     ;; struct_get_i64(s, i) → field i of an int64 field (code 5), its eight bytes (c-speed U2.1 K6a). struct_get traps on
     ;; one rather than answer half of it, as it does on a float64 field
     (wasm/defn struct_get_i64 {:return :i64} [s i]
       (wasm/i64-load (struct_field_addr s i) :memory data))
     ;; struct_put(s, i, v): write field i of s IN PLACE from the i32 v — an int32 field its four bytes, a boolean field
     ;; one byte (v != 0), a ref field its whole 64-B slot referencing the value word v (eve.vs slot_store: page-CID,
     ;; INNER_OFFSET v, VERSION 3, FLAGS, the child's image — every byte, as the field's own initial value). A float64
     ;; field is struct_put_f64's.
     ;; In place: for the builder, before the block is published (struct_set is the persistent copy-and-write).
     (wasm/defn struct_put {:return :none} [s i v]
       (wasm/let [a :- :i32 (struct_field_addr s i)
               t :- :i32 (shape_field_type (struct_shape s) i)]
         (wasm/when (wasm/= t (wasm/global-get SS_T_INT32))
           (wasm/i32-store a v :memory data)
           (wasm/return))
         (wasm/when (wasm/= t (wasm/global-get SS_T_BOOL))
           (wasm/i32-store8 a (wasm/if v 1 0) :memory data)
           (wasm/return))
         (wasm/when (wasm/= t (wasm/global-get SS_T_REF))
           (slot_store a v)
           (wasm/return))
         (wasm/unreachable)))
     (wasm/defn struct_put_f64 {:return :none} [s :- :i32 i :- :i32 v :- :f64]
       (wasm/f64-store (struct_field_addr s i) v :memory data))
     ;; struct_put_i64(s, i, v): write the int64 field i of s IN PLACE (the builder's, before the block is published), as
     ;; struct_put_f64 (c-speed U2.1 K6a)
     (wasm/defn struct_put_i64 {:return :none} [s :- :i32 i :- :i32 v :- :i64]
       (wasm/i64-store (struct_field_addr s i) v :memory data))
     ;; struct_set(s, i, src_off) → s': a copy of s with field i overwritten
     ;; from src_off (ss_type_size bytes). Persistent, as eve slabStructSet. The copy is the body, `stride` bytes from
     ;; +256 (the tag, flags, pad, shape and every field). DEFECT FIXED (rule 25, 2026-10-23, by reading — census note
     ;; `OWN-HEADER?` on this line): the copy length was 256 + stride - SS_HDR, 248 bytes past the body, so struct_set
     ;; read 248 B past s's body and WROTE 248 B past the new block's (a 16-B-stride struct is a 272-B, class-6 block:
     ;; the copy ended at blk+520, 232 B into the next block). Pinned by kernel_v3_hamt.py STRUCT.
     (wasm/defn struct_set [s i src_off]
       (wasm/let [shape :- :i32 (struct_shape s)
               stride :- :i32 (shape_stride shape)
               blk :- :i32 (alloc_block (size_to_class (wasm/+ 256 stride)))
               t :- :i32 (shape_field_type shape i)]
         (wasm/when (wasm/< blk 0) (wasm/return blk))
         (init_block_extcid blk)
         (wasm/memory-copy (wasm/+ blk (wasm/global-get EXTCID_OWN)) (wasm/+ s (wasm/global-get EXTCID_OWN)) stride :memory data)
         (wasm/memory-copy (struct_field_addr blk i) src_off (ss_type_size t) :memory data)
         blk))
     ;; struct_set_mut(s, i, src_off): in place (the .vs wrapper's transient path).
     (wasm/defn struct_set_mut {:return :none} [s i src_off]
       (wasm/memory-copy (struct_field_addr s i) src_off
                      (ss_type_size (shape_field_type (struct_shape s) i)) :memory data))
   ])
