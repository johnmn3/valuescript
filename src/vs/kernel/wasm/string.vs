;; string.vs — kernel strings: STRING_LEAF, STRING_ROPE, KEYWORD, SYMBOL.
;;
;; Surface: string_create / string_length / string_bytes_off over a
;; STRING_LEAF; string_intern (content-addressed "same bytes → same
;; block" via an intern HAMT); STRING_ROPE (binary concat node) with
;; string_byte_at; the type predicates string_is_string /
;; string_is_keyword / string_is_symbol; string_canonical_span; and the
;; keyword/symbol constructors and keyword_to_name.
;;
;; STRING_LEAF layout:
;;   off 0..15   type_cid = STRING_LEAF_CID
;;   off 16..19  length (i32 — number of payload bytes)
;;   off 20..23  the index word (i32): 0 from every builder; program_runtime.vs
;;               THE INDEX WORD publishes the leaf's classification there
;;               (ASCII · the char count · its code-point index table) by CAS.
;;               Outside the leaf's image (eve.vs Tier 3 hashes the payload).
;;   off 24..    length bytes of UTF-8 content (no terminator)
;;
;; Block size is chosen via alloc's size_to_class lookup given
;; `24 + length` byte footprint. string_create returns -1 when no
;; sized class fits (largest class 10240 - 24 = 10216 payload bytes);
;; longer strings are built as STRING_ROPEs over leaves.

(ns vs.kernel.wasm.string {:vs/lang true})

(def body
  '[
     ;; Placeholder STRING_LEAF_CID — two i64 halves. A canonical
     ;; derivation via sha256(canonical_type_def_bytes) is not done;
     ;; the obviously-bogus 0x9798…9D32 / 0xAAAA… pattern
     ;; makes any accidental shipped value easy to spot.
     (wasm/global STRING_LEAF_CID_LO :- :i64 -7523094288207667918N)   ;; 0x9798999A9B9C9D32
     (wasm/global STRING_LEAF_CID_HI :- :i64 -6148914691236517206N)   ;; 0xAAAA...

     ;; BINARY_LEAF (binary-native spike, docs/binary-native-spike/SPEC.md D1): a flat-bytes
     ;; leaf with the STRING_LEAF layout (off 16 length, off 20 index word, off 24 payload)
     ;; under its own type-CID. The CID's low i32 is the typekey 'byte' (0x62797465), the
     ;; discriminant every leaf classifier reads. Placeholder-bogus patterns in the family
     ;; style (0xC1C2C3C4… / 0xC8C8…), not real SHA-256 digests — same status as
     ;; STRING_LEAF_CID. A binary leaf is not a string, keyword or symbol: string_is_string
     ;; and friends compare the LO word, and this LO is none of theirs.
     (wasm/global BINARY_LEAF_CID_LO :- :i64 -4484807030674459547N)   ;; 0xC1C2C3C462797465
     (wasm/global BINARY_LEAF_CID_HI :- :i64 -3978709506094217016N)   ;; 0xC8C8...

     (wasm/global STRING_LEN_OFF    16)
     (wasm/global STRING_IX_OFF     20)
     (wasm/global STRING_BYTES_OFF  24)

     ;; write_string_leaf_cid — stamps the 16-byte STRING_LEAF type-CID
     ;; at block offset 0. Two i64-stores cover the field.
     (wasm/defn- write_string_leaf_cid {:return :none} [block]
       (wasm/i64-store (wasm/+ block 0)
                    (wasm/global-get STRING_LEAF_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ block 8)
                    (wasm/global-get STRING_LEAF_CID_HI) :memory data))

     ;; string_create — intern-less allocation of a fresh STRING_LEAF.
     ;; Copies `len` bytes from `src_off` into the new block's payload
     ;; region. Returns the new block offset, or:
     ;;   -1 if length exceeds the largest single-class cap,
     ;;   propagated alloc_block negative sentinel on OOM.
     ;;
     ;; string_intern below wraps this with intern-HAMT lookup for
     ;; content-addressed dedup; callers that don't need intern
     ;; (e.g. build-transient string construction) use this directly.
     (wasm/defn string_create [src_off len]
       (wasm/let [need :- :i32 (wasm/+ (wasm/global-get STRING_BYTES_OFF) len)
               class_idx :- :i32 (size_to_class need)]
         (wasm/when (wasm/< class_idx 0) (wasm/return -1))
         (wasm/let [block :- :i32 (alloc_block class_idx)]
           (wasm/when (wasm/< block 0) (wasm/return block))
           (write_string_leaf_cid block)
           (wasm/i32-store (wasm/+ block (wasm/global-get STRING_LEN_OFF))
                        len :memory data)
           ;; the index word @20 (program_runtime.vs THE INDEX WORD): 0, not
           ;; classified. Written, never left as alloc_block handed the block
           ;; (rule 12: a reused block keeps its stale bytes, so a builder
           ;; writes every field) — a stale word would read as a classification.
           (wasm/i32-store (wasm/+ block (wasm/global-get STRING_IX_OFF))
                        0 :memory data)
           (wasm/when len
             (wasm/memory-copy (wasm/+ block (wasm/global-get STRING_BYTES_OFF))
                            src_off len :memory data))
           block)))

     ;; write_binary_leaf_cid — stamps the 16-byte BINARY_LEAF type-CID at block offset 0.
     (wasm/defn- write_binary_leaf_cid {:return :none} [block]
       (wasm/i64-store (wasm/+ block 0)
                    (wasm/global-get BINARY_LEAF_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ block 8)
                    (wasm/global-get BINARY_LEAF_CID_HI) :memory data))

     ;; binary_create — intern-less allocation of a fresh BINARY_LEAF: string_create's body
     ;; under the binary CID. Copies `len` bytes from `src_off`; returns the new block offset,
     ;; or -1 past the largest single-class cap, or alloc_block's negative sentinel on OOM.
     ;; Longer binaries (ropes) are out of the spike slice — SPEC §4.
     (wasm/defn binary_create [src_off len]
       (wasm/let [need :- :i32 (wasm/+ (wasm/global-get STRING_BYTES_OFF) len)
               class_idx :- :i32 (size_to_class need)]
         (wasm/when (wasm/< class_idx 0) (wasm/return -1))
         (wasm/let [block :- :i32 (alloc_block class_idx)]
           (wasm/when (wasm/< block 0) (wasm/return block))
           (write_binary_leaf_cid block)
           (wasm/i32-store (wasm/+ block (wasm/global-get STRING_LEN_OFF))
                        len :memory data)
           (wasm/i32-store (wasm/+ block (wasm/global-get STRING_IX_OFF))
                        0 :memory data)
           (wasm/when len
             (wasm/memory-copy (wasm/+ block (wasm/global-get STRING_BYTES_OFF))
                            src_off len :memory data))
           block)))

     ;; binary_is_binary(block) → 1 iff block's first CID i64 is BINARY_LEAF_CID_LO.
     ;; Single-word discriminant, the analogue of string_is_keyword / string_is_symbol.
     ;; VOID-tail convention (explicit return then terminal unreachable).
     (wasm/defn binary_is_binary {:return :i32} [block]
       (wasm/return (wasm/= (wasm/i64-load block :memory data)
                      (wasm/global-get BINARY_LEAF_CID_LO)))
       (wasm/unreachable))

     ;; string_length — read the i32 length field. Expects `block`
     ;; to be a STRING_LEAF or STRING_ROPE (both keep the length at
     ;; off 16); no type-cid guard — the caller is trusted.
     ;;
     (wasm/defn string_length [block]
       (wasm/i32-load (wasm/+ block (wasm/global-get STRING_LEN_OFF)) :memory data))

     ;; string_bytes_off — absolute $data offset where the string's
     ;; payload bytes begin. Callers read `length` bytes starting
     ;; here.
     (wasm/defn string_bytes_off [block]
       (wasm/+ block (wasm/global-get STRING_BYTES_OFF)))

     ;; ============================================================
     ;; string_intern
     ;;
     ;; Content-addressed string dedup. Given a byte range, returns
     ;; the STRING_LEAF block offset such that two intern calls with
     ;; byte-equal inputs return the same block.
     ;;
     ;; Every call takes one 32-B class-3 work block (16 B xxh3_128 out
     ;; + 4 B val + 8 B hm_get out + 4 B added flag) and frees it before
     ;; returning (Invariant A: caller-owned, never a fixed workspace).
     ;;
     ;; THE INTERN TABLE IS AN ATOM (model-migration P1, census R20; scope
     ;; §6 P1, §14.4 — tally.vs THE REGISTRY ATOM). Header cell 548
     ;; (STRING_INTERN_ROOT) is a SET-ONCE handle (scope §1 S3; 0 none) to
     ;; a kernel-level atom of the runtime domain whose value is the intern
     ;; HAMT. The first intern mints the atom over an empty HAMT and
     ;; publishes it by ONE CAS of the cell from 0 (a racing minter's atom
     ;; is let go: tally_reg_settle). An insert is a SWAP: pinned, the
     ;; current HAMT read (tally_atom_now), the key looked for, hm_assoc's
     ;; path copy, tally_atom_cas (hold new, drop old, the epoch advanced
     ;; once — THE TALLY reclaims the superseded path); a lost swap's
     ;; candidate is freed by the tally and the insert retries from the
     ;; fresh value, so a worker that lost to an intern of the same bytes
     ;; finds the winner's leaf there and the table stays single-valued.
     ;; A lookup pins and reads the current value: the HAMT is persistent,
     ;; a published version is never written, and the epoch-gated flush
     ;; frees a superseded path only once no pinned reader can reach it.
     ;; Nothing is patched; no lock, no init flag (cells 556 / 560, which
     ;; held them, are set-once atom handles now: header-map.vs).
     ;;
     ;; Stored values are the STRING_LEAF block-offset encoded as a
     ;; 4-byte little-endian i32 (no edge the tally reads: the table holds
     ;; each leaf for the run, tally_permanent). The leaf block never
     ;; moves, so the returned block is a stable, eternal reference.
     ;;
     ;; ============================================================

     (wasm/global STRING_INTERN_ROOT    548)

     ;; the intern table's atom, minted on first use: the cell's set-once CAS from 0 (scope §1 S3)
     (wasm/defn- string_intern_atom []
       (wasm/let [a :- :i32 (wasm/atomic-load :i32 (wasm/global-get STRING_INTERN_ROOT))
               n :- :i32 0]
         (wasm/when a (wasm/return a))
         (wasm/set! n (tally_reg_new))
         (wasm/when (wasm/< n 0) (wasm/return n))
         (tally_reg_settle n (wasm/atomic-rmw-cas :i32 (wasm/global-get STRING_INTERN_ROOT) 0 n))))

     ;; BOOTINTERN (box 2026-11-16): the boot batch (module docstring of specs/fold-fix/pair11/apply_bootintern.py).
     ;; SI_STATE 0 this thread never tried · 1 a batch is open · 2 no batch for the rest of the run
     (wasm/global ThreadUnsafe_SI_STATE {:mut :i32} 0)
     (wasm/global ThreadUnsafe_SI_BATCH {:mut :i32} 0)   ;; the open batch's transient root (0: none)
     (wasm/global ThreadUnsafe_SI_BASE {:mut :i32} 0)    ;; the table root it was opened over (the close CAS's old)
     (wasm/defn string_intern [src_off len]
       (wasm/when (wasm/zero? (wasm/global-get ThreadUnsafe_SI_STATE)) (wasm/drop (string_intern_batch_open)))
       (wasm/when (wasm/global-get ThreadUnsafe_SI_BATCH) (wasm/return (string_intern_b src_off len)))
       (string_intern_p src_off len))
     ;; one try per thread per run, on the main thread (alloc id 1: _start's own stamp; a mesh worker's is 2..N+1)
     (wasm/defn- string_intern_batch_open []
       (wasm/let [a :- :i32 0
               root :- :i32 0
               t :- :i32 0]
         (wasm/global-set ThreadUnsafe_SI_STATE 2)
         (wasm/when (wasm/not= (alloc_current_thread_id) 1) (wasm/return 0))
         (wasm/set! a (string_intern_atom))
         (wasm/when (wasm/<= a 0) (wasm/return 0))
         (wasm/set! root (tally_atom_now a))
         (wasm/when (wasm/<= root 0) (wasm/return 0))
         (wasm/drop (tally_quiet_begin))
         (wasm/set! t (hm_transient root))
         (wasm/drop (tally_quiet_end))
         (wasm/when (wasm/<= t 0) (wasm/return 0))
         (wasm/global-set ThreadUnsafe_SI_BASE root)
         (wasm/global-set ThreadUnsafe_SI_BATCH t)
         (wasm/global-set ThreadUnsafe_SI_STATE 1)
         1))
     ;; string_intern_batch_close() -> 1 closed and published · 0 none open. Idempotent; after it this thread never
     ;; opens another (eve_hold_reset: a run's start, before its first form)
     (wasm/defn string_intern_batch_close {:export true} []
       (wasm/let [t :- :i32 (wasm/global-get ThreadUnsafe_SI_BATCH)
               c :- :i32 0]
         (wasm/global-set ThreadUnsafe_SI_STATE 2)
         (wasm/when (wasm/zero? t) (wasm/return 0))
         (wasm/global-set ThreadUnsafe_SI_BATCH 0)
         (wasm/drop (tally_quiet_begin))
         (wasm/drop (hm_persistent t 1))
         (wasm/drop (tally_quiet_end))
         (wasm/set! c (tally_atom_cas (string_intern_atom) (wasm/global-get ThreadUnsafe_SI_BASE) t))
         (wasm/when (wasm/not= c 1) (wasm/unreachable))
         1))
     ;; a batch intern: string_intern_p's lookup and miss over the transient, the leaf made once and kept for the run
     (wasm/defn- string_intern_b [src_off len]
       (wasm/let [ws :- :i32 (alloc_block 3)
               t :- :i32 (wasm/global-get ThreadUnsafe_SI_BATCH)
               leaf :- :i32 0
               r :- :i32 0]
         (wasm/when (wasm/< ws 0) (wasm/return ws))
         (xxh3_128 src_off len ws)
         (wasm/if (hm_get t ws src_off len (wasm/+ ws 20))
           (wasm/set! leaf (wasm/i32-load (wasm/i32-load (wasm/+ ws 20) :memory data) :memory data))
           (wasm/do
             (wasm/set! leaf (string_create src_off len))
             (wasm/when (wasm/< leaf 0)
               (wasm/drop (free_block_off ws))
               (wasm/return leaf))
             (wasm/i32-store (wasm/+ ws 16) leaf :memory data)
             (wasm/drop (tally_quiet_begin))
             (wasm/set! r (hm_assoc_mut t ws src_off len (wasm/+ ws 16) 4 (wasm/+ ws 28)))
             (wasm/drop (tally_quiet_end))
             (wasm/when (wasm/< r 0)
               (wasm/drop (free_block_off ws))
               (wasm/return r))))
         (wasm/drop (free_block_off ws))
         (wasm/drop (tally_permanent leaf))
         leaf))
     (wasm/defn- string_intern_p [src_off len]
       ;; One 32-B class-3 work block, carved as:
       ;;   +0  hash_off (16 B xxh3_128 out) · +16 val_buf (4 B leaf)
       ;;   +20 get_out (8 B hm_get out) · +28 added (4 B hm_assoc flag).
       ;; Freed on every return (Invariant A).
       (wasm/let [ws :- :i32 (alloc_block 3)
               hash_off :- :i32 0
               val_buf :- :i32 0
               get_out :- :i32 0
               added :- :i32 0
               a :- :i32 0
               root :- :i32 0
               leaf :- :i32 0
               mine :- :i32 0
               new_root :- :i32 0
               g :- :i32 -1]
         (wasm/when (wasm/< ws 0) (wasm/return ws))
         ;; THE READER'S PIN (VSv1's: pin, then read the root) — a swap's superseded nodes are freed by the epoch-gated
         ;; flush, never under a lookup walking them
         (wasm/set! g (retire_begin_read))
         (wasm/set! hash_off ws)
         (wasm/set! val_buf (wasm/+ ws 16))
         (wasm/set! get_out (wasm/+ ws 20))
         (wasm/set! added (wasm/+ ws 28))
         ;; Hash the content.
         (xxh3_128 src_off len hash_off)
         (wasm/set! a (string_intern_atom))
         (wasm/when (wasm/< a 0)
           (wasm/drop (free_block_off ws))
           (string_intern_unpin g)
           (wasm/return a))
         (wasm/block done
           (wasm/loop swap
             (wasm/set! root (tally_atom_now a))
             ;; a hit: the table's leaf for these bytes — interned before, or by the worker whose swap beat ours
             (wasm/when (hm_get root hash_off src_off len get_out)
               (wasm/set! leaf (wasm/i32-load (wasm/i32-load get_out :memory data) :memory data))
               (wasm/br done))
             ;; a miss: the leaf, made once (a retry after a lost swap offers the same leaf again). A leaf made here that
             ;; a hit on the retry supersedes stays allocated and unreachable (benign: an open log's toss frees it; the
             ;; table keeps one leaf per content so interning stays single-valued)
             (wasm/when (wasm/zero? mine)
               (wasm/set! mine (string_create src_off len))
               (wasm/when (wasm/< mine 0)
                 (wasm/drop (free_block_off ws))
                 (string_intern_unpin g)
                 (wasm/return mine))
               (wasm/i32-store val_buf mine :memory data))
             (wasm/drop (tally_quiet_begin))
             (wasm/set! new_root (hm_assoc root hash_off src_off len val_buf 4 added))
             (wasm/drop (tally_quiet_end))
             ;; hm_assoc failure propagates; the table is unchanged
             (wasm/when (wasm/< new_root 0)
               (wasm/drop (free_block_off ws))
               (string_intern_unpin g)
               (wasm/return new_root))
             (wasm/set! leaf mine)
             (wasm/set! new_root (tally_atom_cas a root new_root))
             (wasm/br-if done (wasm/= new_root 1))
             ;; -2: a candidate on another domain's page — the runtime's table never takes a foreign reference (a crossing
             ;; copies; tally_atom_cas's FOREIGN REFUSAL): refused, never retried for ever
             (wasm/when (wasm/< new_root 0) (wasm/unreachable))
             (wasm/br swap)))
         (wasm/drop (free_block_off ws))
         ;; THE TALLY: the table holds the leaf for the run (its 4 value bytes are no edge the tally reads), so a program
         ;; value that drops it never frees what the table hands out again — a leaf interned before any log opened too
         (wasm/drop (tally_permanent leaf))
         (string_intern_unpin g)
         leaf))
     ;; the lookup's pin released (g < 0: the epoch ring could not be claimed, nothing was pinned) — Unit F
     (wasm/defn- string_intern_unpin {:return :none} [g]
       (wasm/when (wasm/>= g 0) (wasm/drop (retire_end_read g))))

     ;; ============================================================
     ;; STRING_ROPE — concat beyond single-leaf capacity.
     ;;
     ;; Binary rope: an interior node with left + right children. Each
     ;; child is either a STRING_LEAF or another STRING_ROPE; dispatch
     ;; is on the first i64 of the block's type-CID.
     ;;
     ;;   off 0..15   type_cid = STRING_ROPE_CID
     ;;   off 16..19  total_length (i32 — sum over both subtrees).
     ;;                 Shares its offset with STRING_LEAF.length so
     ;;                 string_length works for both node kinds
     ;;                 without dispatch.
     ;;   off 20..23  left_length (i32 — cached so byte_at doesn't
     ;;                 have to recurse for the pivot).
     ;;   off 24..87    left slot   (64 B, EXTCID_CORE — the child's core, eve.vs slot_store)
     ;;   off 88..151   right slot  (64 B)
     ;;
     ;; Total = 152 B → class 6 (288 B) in alloc.vs's class table (ExtCID v3: a child slot is 64 B, FORMAT.md §2.1).
     ;; ============================================================

     (wasm/global STRING_ROPE_CID_LO :- :i64 -4774451407313060183N)   ;; 0xBDBD…BEA9
     (wasm/global STRING_ROPE_CID_HI :- :i64 -3399988123389603552N)   ;; 0xD0D0…D120

     (wasm/global STRING_ROPE_LEFT_LEN_OFF  20)
     (wasm/global STRING_ROPE_LEFT_EXTCID   24)
     (wasm/global STRING_ROPE_RIGHT_EXTCID  88)   ;; STRING_ROPE_LEFT_EXTCID + EXTCID_CORE
     (wasm/global STRING_ROPE_SIZE         152)   ;; → class 6 (288 B)

     (wasm/defn- write_string_rope_cid {:return :none} [block]
       (wasm/i64-store (wasm/+ block 0)
                    (wasm/global-get STRING_ROPE_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ block 8)
                    (wasm/global-get STRING_ROPE_CID_HI) :memory data))

     ;; Dispatch: block is a STRING_ROPE iff the first i64 of its
     ;; type-CID matches STRING_ROPE_CID_LO. STRING_LEAF uses a
     ;; distinct _LO half so this single-word check suffices at
     ;; trusted call sites.
     (wasm/defn- string_is_rope [block]
       (wasm/= (wasm/i64-load block :memory data)
            (wasm/global-get STRING_ROPE_CID_LO)))

     ;; Build a rope from two already-allocated string blocks (leaf or
     ;; rope). Allocates a block of STRING_ROPE_SIZE's class, writes the type-CID + length
     ;; fields + the two child slots (eve.vs slot_store: each written whole, the child's image in it).
     ;; Returns the new rope block offset, or the propagated
     ;; alloc_block negative sentinel on OOM.
     (wasm/defn string_concat [left_block right_block]
       (wasm/let [left_len  :- :i32 (string_length left_block)
               right_len :- :i32 (string_length right_block)
               total     :- :i32 (wasm/+ left_len right_len)
               block     :- :i32 (alloc_block (size_to_class (wasm/global-get STRING_ROPE_SIZE)))]
         (wasm/when (wasm/< block 0) (wasm/return block))
         (write_string_rope_cid block)
         (wasm/i32-store (wasm/+ block (wasm/global-get STRING_LEN_OFF))
                      total :memory data)
         (wasm/i32-store (wasm/+ block (wasm/global-get STRING_ROPE_LEFT_LEN_OFF))
                      left_len :memory data)
         (slot_store
           (wasm/+ block (wasm/global-get STRING_ROPE_LEFT_EXTCID))
           left_block)
         (slot_store
           (wasm/+ block (wasm/global-get STRING_ROPE_RIGHT_EXTCID))
           right_block)
         block))

     ;; string_byte_at — return byte value at `idx` in the string tree
     ;; rooted at `block`. Returns -1 if idx is out of range.
     ;;
     ;; Iterative walk: at each rope, branch left/right by comparing
     ;; idx against left_length; descend until we hit a STRING_LEAF.
     (wasm/defn string_byte_at [block idx]
       (wasm/let [total :- :i32 (string_length block)
               cur   :- :i32 block
               j     :- :i32 idx]
         (wasm/when (wasm/< idx 0) (wasm/return -1))
         (wasm/when (wasm/>= idx total) (wasm/return -1))
         (wasm/block done_walk
           (wasm/loop step_walk
             (wasm/br-if done_walk (wasm/zero? (string_is_rope cur)))
             (wasm/let [ll :- :i32
                       (wasm/i32-load
                         (wasm/+ cur (wasm/global-get STRING_ROPE_LEFT_LEN_OFF))
                         :memory data)
                     child_slot :- :i32
                       (wasm/if (wasm/<u j ll)
                         (wasm/+ cur (wasm/global-get STRING_ROPE_LEFT_EXTCID))
                         (wasm/+ cur (wasm/global-get STRING_ROPE_RIGHT_EXTCID)))]
               (wasm/when (wasm/>=u j ll) (wasm/set! j (wasm/- j ll)))
               (wasm/set! cur (vec_read_extcid_block_off child_slot)))
             (wasm/br step_walk)))
         ;; cur is a STRING_LEAF; j is the in-leaf byte index.
         (wasm/i32-load8-u (wasm/+ cur
                             (wasm/+ (wasm/global-get STRING_BYTES_OFF) j))
                        :memory data)))

     ;; ============================================================
     ;; string_is_string — STRING type-tag check.
     ;;
     ;;   string_is_string(block) → 1 if `block` is a STRING_LEAF or a
     ;;   STRING_ROPE, else 0.
     ;;
     ;; STRING blocks are primitive-style 16-byte-CID blocks (the CID at
     ;; off 0..15 — NOT the off-256 collection type-tag that
     ;; read_block_type_tag reads). So the kind check is on the first i64
     ;; of the type-CID, matching either STRING_LEAF_CID_LO or
     ;; STRING_ROPE_CID_LO — the same single-word discriminant the private
     ;; string_is_rope uses. The two _LO halves are distinct, so a single
     ;; load + two compares classifies any block as string / not-string.
     ;; This is the type-tag predicate runtime_string_p dispatches on
     ;; (exported so the standalone runtime.wasm can import it).
     ;; VOID-tail convention (runtime.vs runtime_add §): the body is a
     ;; value-let whose value would forward-emit an UNLABELED block wrapper
     ;; that the wat→vs reverse re-labels, breaking the WAT-text fixpoint.
     ;; Returning via explicit `(wasm/return …)` then a terminal
     ;; `(wasm/unreachable)` keeps the let-body fall-through void → no wrapper
     ;; → fixpoint holds (the same convention every runtime_* op uses).
     (wasm/defn string_is_string {:return :i32} [block]
       (wasm/let [lo :- :i64 (wasm/i64-load block :memory data)]
         (wasm/return (wasm/bit-or (wasm/= lo (wasm/global-get STRING_LEAF_CID_LO))
                             (wasm/= lo (wasm/global-get STRING_ROPE_CID_LO))))
         (wasm/unreachable)))

     ;; ============================================================
     ;; string_canonical_span — the canonical-bytes accessor,
     ;; scoped to STRING blocks.
     ;;
     ;;   string_canonical_span(block) → i64 packing (data_off, len):
     ;;     bits 63..32 = data_off (absolute $data offset of the first
     ;;                   canonical byte)
     ;;     bits 31..0  = len      (number of canonical bytes)
     ;;
     ;; This lets a caller hash or copy a
     ;; string's bytes WITHOUT scratch (Invariant A): one i64 carries both
     ;; the span base and its length; hamt.vs key_canonical_span reads it
     ;; so hm_get_off / hm_assoc_off can take STRING keys alongside the
     ;; INT32 `[cid:16][i32:4]` special-case. Packing into one i64 (rather
     ;; than an out-buffer) keeps the accessor scratch-free; callers unpack
     ;; with (span >>> 32) and (span & 0xffffffff).
     ;;
     ;; STRING_LEAF: the canonical bytes are the contiguous UTF-8 payload —
     ;;   data_off = string_bytes_off(block), len = string_length(block).
     ;;   A clean span.
     ;;
     ;; STRING_ROPE: not supported — a rope's bytes are NON-CONTIGUOUS,
     ;;   split across leaf children reachable only via the left/right
     ;;   ExtCID slots (string_byte_at walks the tree byte-by-byte). There
     ;;   is no single (data_off, len) span without first FLATTENING the
     ;;   rope into a fresh contiguous leaf, and no string_flatten op
     ;;   exists. So a ROPE block traps (wasm/unreachable) rather than
     ;;   return a wrong span.
     ;;   Adding string_flatten and routing ROPE through it here would make
     ;;   the accessor total over all STRING blocks.
     ;;
     ;; VOID-tail convention: explicit `(wasm/return …)` then a terminal
     ;; `(wasm/unreachable)`, so the trailing-value reconstruction in the
     ;; wat→vs reverse doesn't fire and the WAT-text fixpoint holds. The
     ;; leading rope-trap `(wasm/when … (wasm/unreachable))` is itself a void
     ;; statement, consistent with the convention.
     (wasm/defn string_canonical_span {:return :i64} [block]
       (wasm/when (string_is_rope block) (wasm/unreachable))
       (wasm/return
         (wasm/bit-or
           (wasm/shl (wasm/i64-extend-i32-u (string_bytes_off block)) 32)
           (wasm/i64-extend-i32-u (string_length block))))
       (wasm/unreachable))

     ;; ============================================================
     ;; KEYWORD / SYMBOL
     ;;
     ;; Per the eve type system's bootstrap built-ins:
     ;;   KEYWORD — same block shape as STRING_LEAF, leading ":" byte
     ;;             is canonical, interned.
     ;;   SYMBOL  — same block shape as STRING_LEAF, leading 0x01 byte
     ;;             is canonical, interned.
     ;;
     ;; So a KEYWORD/SYMBOL block is BYTE-IDENTICAL to a STRING_LEAF
     ;; (off 16 = i32 len, off 24 = `len` payload bytes) EXCEPT for the
     ;; 16-byte type-CID at off 0, which is KEYWORD_CID / SYMBOL_CID
     ;; instead of STRING_LEAF_CID. The stored payload INCLUDES the
     ;; canonical leading byte (":" for a keyword, 0x01 for a symbol),
     ;; so `(name kw)` strips byte 0 and `(keyword "foo")` prepends ":".
     ;;
     ;; The _LO halves of the four CIDs (STRING_LEAF, STRING_ROPE,
     ;; KEYWORD, SYMBOL) are all distinct, so a single i64 load + compare
     ;; classifies any block by the same single-word discriminant
     ;; string_is_rope / string_is_string already use. The CIDs are
     ;; placeholder obviously-bogus patterns (0xDDDD… / 0xEEEE… for
     ;; KEYWORD, 0x7777… / 0x6666… for SYMBOL), not real SHA-256 digests
     ;; — same status as STRING_LEAF_CID / BOOL_*_CID.
     ;;
     ;; ============================================================

     (wasm/global KEYWORD_CID_LO :- :i64 -2459565876494606883N)   ;; 0xDDDD...
     (wasm/global KEYWORD_CID_HI :- :i64 -1229782938247303442N)   ;; 0xEEEE...
     ;; UP1 A1 program keywords are their own block class: the typekey 'kwlf'
     ;; (0x6b776c66) @+0 with zero @+4, so the i64 CID word @+0 reads 0x000000006b776c66.
     (wasm/global KEYWORD_KWLF_CID_LO :- :i64 1802988646N)
     (wasm/global SYMBOL_CID_LO  :- :i64 8608480567731124087N)    ;; 0x7777...
     (wasm/global SYMBOL_CID_HI  :- :i64 7378697629483820646N)    ;; 0x6666...

     ;; Canonical leading bytes per the spec.
     (wasm/global KEYWORD_LEAD_BYTE 58)   ;; ':' (0x3A)
     (wasm/global SYMBOL_LEAD_BYTE   1)   ;; 0x01

     (wasm/defn- write_keyword_cid {:return :none} [block]
       (wasm/i64-store (wasm/+ block 0)
                    (wasm/global-get KEYWORD_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ block 8)
                    (wasm/global-get KEYWORD_CID_HI) :memory data))

     (wasm/defn- write_symbol_cid {:return :none} [block]
       (wasm/i64-store (wasm/+ block 0)
                    (wasm/global-get SYMBOL_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ block 8)
                    (wasm/global-get SYMBOL_CID_HI) :memory data))

     ;; string_is_keyword(block) → 1 iff block's first CID i64 is
     ;; KEYWORD_CID_LO. Single-word discriminant (the analogue of
     ;; string_is_rope). Exported so runtime_keyword_p can import it.
     ;; VOID-tail convention (explicit return then terminal unreachable).
     (wasm/defn string_is_keyword {:return :i32} [block]
       (wasm/return (wasm/= (wasm/i64-load block :memory data)
                      (wasm/global-get KEYWORD_CID_LO)))
       (wasm/unreachable))

     ;; string_is_symbol(block) → 1 iff block's first CID i64 is
     ;; SYMBOL_CID_LO.
     (wasm/defn string_is_symbol {:return :i32} [block]
       (wasm/return (wasm/= (wasm/i64-load block :memory data)
                      (wasm/global-get SYMBOL_CID_LO)))
       (wasm/unreachable))

     ;; string_to_keyword(str_block) → keyword_block
     ;;
     ;; Build a KEYWORD block from a STRING_LEAF's name. Allocates a
     ;; fresh leaf-shaped block sized for (24 + 1 + name_len) — room for
     ;; the leading ":" + the name bytes — stamps KEYWORD_CID, writes
     ;; the length (1 + name_len, counting the canonical lead byte),
     ;; writes ":" at payload byte 0, and copies the name bytes after
     ;; it. Returns the new block offset, or a negative alloc_block /
     ;; size sentinel. (STRING_LEAF input assumed — contiguous payload;
     ;; a ROPE input would need flattening first, out of scope.)
     (wasm/defn string_to_keyword [str_block]
       (wasm/let [name_len  :- :i32 (string_length str_block)
               name_off  :- :i32 (string_bytes_off str_block)
               total     :- :i32 (wasm/+ name_len 1)
               need      :- :i32 (wasm/+ (wasm/global-get STRING_BYTES_OFF) total)
               class_idx :- :i32 (size_to_class need)]
         (wasm/when (wasm/< class_idx 0) (wasm/return -1))
         (wasm/let [block :- :i32 (alloc_block class_idx)]
           (wasm/when (wasm/< block 0) (wasm/return block))
           (write_keyword_cid block)
           (wasm/i32-store (wasm/+ block (wasm/global-get STRING_LEN_OFF))
                        total :memory data)
           ;; Leading ":" at payload byte 0.
           (wasm/i32-store8 (wasm/+ block (wasm/global-get STRING_BYTES_OFF))
                         (wasm/global-get KEYWORD_LEAD_BYTE) :memory data)
           ;; Name bytes after the lead byte.
           (wasm/when name_len
             (wasm/memory-copy (wasm/+ block (wasm/+ (wasm/global-get STRING_BYTES_OFF) 1))
                            name_off name_len :memory data))
           block)))

     ;; string_to_symbol(str_block) → symbol_block — analogous, with the
     ;; SYMBOL_CID + 0x01 lead byte.
     (wasm/defn string_to_symbol [str_block]
       (wasm/let [name_len  :- :i32 (string_length str_block)
               name_off  :- :i32 (string_bytes_off str_block)
               total     :- :i32 (wasm/+ name_len 1)
               need      :- :i32 (wasm/+ (wasm/global-get STRING_BYTES_OFF) total)
               class_idx :- :i32 (size_to_class need)]
         (wasm/when (wasm/< class_idx 0) (wasm/return -1))
         (wasm/let [block :- :i32 (alloc_block class_idx)]
           (wasm/when (wasm/< block 0) (wasm/return block))
           (write_symbol_cid block)
           (wasm/i32-store (wasm/+ block (wasm/global-get STRING_LEN_OFF))
                        total :memory data)
           (wasm/i32-store8 (wasm/+ block (wasm/global-get STRING_BYTES_OFF))
                         (wasm/global-get SYMBOL_LEAD_BYTE) :memory data)
           (wasm/when name_len
             (wasm/memory-copy (wasm/+ block (wasm/+ (wasm/global-get STRING_BYTES_OFF) 1))
                            name_off name_len :memory data))
           block)))

     ;; keyword_to_name(block) → string_block
     ;;
     ;; Return the NAME of a keyword / symbol / string as a fresh
     ;; STRING_LEAF. For a KEYWORD or SYMBOL the canonical leading byte
     ;; (":" / 0x01) is stripped: copy bytes[1 .. len) into a new leaf.
     ;; For a plain STRING_LEAF it's an identity-ish copy of all bytes
     ;; (Clojure `(name "foo")` → "foo"). Dispatch on the first-i64 CID
     ;; discriminant: if KEYWORD or SYMBOL, skip 1 lead byte; else copy
     ;; the whole payload. VOID-tail convention.
     (wasm/defn keyword_to_name [block]
       (wasm/let [lo        :- :i64 (wasm/i64-load block :memory data)
               is_kw_sym :- :i32
                 (wasm/bit-or (wasm/= lo (wasm/global-get KEYWORD_CID_LO))
                           (wasm/= lo (wasm/global-get SYMBOL_CID_LO)))
               full_len  :- :i32 (string_length block)
               bytes     :- :i32 (string_bytes_off block)
               skip      :- :i32 (wasm/if is_kw_sym 1 0)]
         (wasm/return (string_create (wasm/+ bytes skip) (wasm/- full_len skip)))
         (wasm/unreachable)))
   ])
