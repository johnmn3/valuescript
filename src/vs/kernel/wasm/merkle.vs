;; merkle.vs — the kernel's binary Merkle machinery over Poseidon2 for aegis commitments
;; (design: docs/vs-crypto-libs/kernel-wasm-crypto-plan.md §KW3): the zero-hash table, the depth-20 root and
;; openings over a leaf sequence, the incremental rightmost-path frontier for tail-append, and the nullifier
;; derivations.
;;
;; ALLOCATOR-FREE AND IMPORT-FREE: every work buffer here is the CALLER's (an argument), so the standalone module
;; (merkle_module.vs: field_bn254 + poseidon2 + merkle, its own memory, no imports) is what W5 `:require-wasm` takes.
;; Built on poseidon2.vs (pos_hash — it self-provisions the constants page) and field_bn254.vs; the flat kernel splice
;; resolves them. Its callers pass every buffer. (The sorted-entry core a HAMT map's Merkle commitment rode in its own
;; header is deleted with that commitment, ExtCID v3 R-A1.3 / R-A3.2: a map is bound by its SHA-256 seal alone.)
;;
;; Field elements cross every boundary as 32 bytes LITTLE-endian, fully reduced (< P). The tree is binary, depth
;; D = 20 (2^20 leaf slots), interior = pos_hash(left, right), empty slots = 0, so an all-empty subtree at level l
;; is zh[l]: zh[0] = 0, zh[l+1] = pos_hash(zh[l], zh[l]).
;;
;; ── exports ────────────────────────────────────────────────────────────────────────────────────────────────────
;;   mk_root(leaves, n, work, out) -> i32     root over n contiguous 32-B leaves, slots >= n empty: 0 ok · -1 n >
;;                                            2^20 (out untouched). n = 0 -> zh[20]. `work` is MK_WORK_BYTES (832)
;;                                            of caller scratch, contents unspecified after; it must not overlap the
;;                                            leaves. out may alias the leaves (every leaf is read before out is
;;                                            written). (KW3's pos_merkle_root(leaves, n, out) is gone: its arity
;;                                            changed, and a caller still passing three arguments would have written
;;                                            the root at offset 0.)
;;   mk_opening(leaves, n, index, work, out) -> i32
;;                                            the OPENING (below) of slot `index` (an empty slot opens as leaf 0):
;;                                            0 ok · -1 n > 2^20 or index >= 2^20. work as mk_root; out must overlap
;;                                            neither the leaves nor work.
;;   mk_path_root(opening, out)               the root an OPENING folds to (merkle.nr merkle_path_root<20>); out
;;                                            must not overlap the opening.
;;   mk_work_bytes() -> i32                   MK_WORK_BYTES (832), for callers sizing `work`.
;;   pos_frontier_init(state)                 an empty frontier: frontier[0..20) = 0, length 0, root zh[20].
;;   pos_frontier_append(state, leaf) -> i32  append one leaf (merkle_frontier.vs appendToFrontier): 0 ok · -1 the
;;                                            tree is full (length >= 2^20; state untouched).
;;   pos_frontier_siblings(state, out)        20 × 32 B: bit i of length 0 -> zh[i], 1 -> frontier[i]
;;                                            (siblingsForAppend — the merkle_tail_append witness).
;;   pos_frontier_directions(state, out)      20 bytes 0/1: bit i of length (directionsForAppend).
;;   pos_nullifier(principal, epoch, out)     pos_hash(principal, epoch) — nullifier.nr nullifier_for_epoch.
;;   nf_atom_id_field(atom, len, out)         the :once-per-atom external nullifier (app_ir.vs -atomIdToField).
;;   nf_per_atom_per_day(atom, len, now_ms:f64, out) -> i32   the :per-atom-per-day one (0 ok · -1 refused).
;;   nf_per_session(session, pcommit, valid, out) -> i32      the :per-session one (0 ok · -1 valid != 1).
;;   nf_external(scope, epoch, atom, len, now_ms:f64, session, pcommit, valid, out) -> i32
;;                                            deriveExternalNullifier's scope dispatch (codes below).
;;   For every nf_*: out must not overlap the atom bytes; on -1, out is untouched.
;;
;; ── memory layouts ─────────────────────────────────────────────────────────────────────────────────────────────
;;   OPENING (696 B): [0] leaf 32 · [32] tree index i32 · [36] directions 20 B (0/1, bit l of the index; 1 = the
;;     node is the RIGHT child at level l) · [56] siblings 20 × 32 (level 0 first). merkle.nr
;;     merkle_path_membership<20>(leaf, directions, siblings, root) verifies it.
;;   FRONTIER state (704 B, the caller's): [0] frontier[20] × 32 · [640] length i32 · [644..672) unused ·
;;     [672] root 32. pos_frontier_append folds in place in the root slot; no scratch.
;;   WORK (the caller's scratch): the fold's control block, MTC_* offsets below — MK_WORK_BYTES = 832 (src / n, the
;;     accumulator, the 21-slot fold stack).
;;
;; ── where the work lives (CLAUDE.md rules 11 + 12) ─────────────────────────────────────────────────────────────
;;   * The zero-hash table zh[0..20] is constants, not scratch: SLAB-resident at KW3_ZH (30720, 21 × 32 B), computed
;;     ONCE with pos_hash and published through its own ready word KW3_ZH_READY (31392; the old KW3_CUR cell): 0
;;     absent · 1 one caller computing (claimed by CAS 0 -> 1) · 2 ready (atomic store after the table is
;;     written). Every reader goes through mt_zh_ensure first; a caller that loses the CAS spins on the atomic load
;;     until 2. Fresh memory is zero, so the word starts absent; pos_hash provisions the constants it needs itself.
;;   * Every other buffer is an argument: nothing here allocates, holds memory aside or zeroes memory for reuse;
;;     every field read is written first.
;;   * The fold never copies the leaves: a binary-counter stack of 21 subtree roots (the frontier construction)
;;     folds them in one pass, n - popcount(n) merges plus at most 20 closing hashes — the dense fold's count — in
;;     O(depth) memory, so n up to 2^20 needs only the fixed 832-B work block (a dense n × 32 B work copy could not
;;     be call-local in the kernel anyway: one class-15 block tops out near 996 KB).
;;   * The KW3_WORK fold band (32768) and the KW3_CUR scratch (31392) are gone; the header band 31396..53312 is free
;;     again (header-map.vs says what is taken).
;;   * pos_hash computes in poseidon2.vs's header-band temporaries, serialized by poseidon2.vs's
;;     PS_WORKSPACE_LOCK — a call here is as thread-safe as pos_hash and no less.
;;
;; ── nullifiers (aegis.broker.app-ir deriveExternalNullifier — the :nullifier-scopes builder) ───────────────────
;;   Scope codes for nf_external, in NULLIFIER_SCOPES order: 0 per-epoch · 1 once-per-atom · 2 per-atom-per-day ·
;;   3 per-session; any other code takes the reference's default arm (per-epoch).
;;   * per-epoch: the epoch itself (no hash): out = epoch.
;;   * once-per-atom: acc = (acc * 131 + c) mod 2^128 over the UTF-16 code units c of the atom id. The kernel takes
;;     the id as UTF-8 bytes and decodes them as the WHATWG UTF-8 decoder does (each ill-formed sequence -> one
;;     U+FFFD; a code point past U+FFFF -> its two surrogates; a leading U+FEFF kept), which inverts TextEncoder
;;     exactly — a JS string holding a lone surrogate has no UTF-8 image, so it cannot reach this boundary.
;;   * per-atom-per-day: (atomField * 1000003 + day) % 2^128 with day = floor(now_ms / 86400000) in IEEE f64, as
;;     JS computes it, exactly for every finite day (BigInt(day) is exact; a day past 2^63 is taken from the f64's
;;     significand and exponent). The reference's `%` truncates, so a negative sum stays negative (no field):
;;     refused (-1) — unless 2^128 divides it, where `%` gives 0n (a field: 0). A NaN / infinite day is refused
;;     (BigInt throws there).
;;   * per-session: pos_hash(sessionId, principalCommit), refused (-1) unless crossAtomRefs[0].valid == 1 (the
;;     caller passes that normalised valid).
;;   * :custom has no derivation: the closed app-ir set refuses the name and emit_noir.vs throws at emit time
;;     ("requires defprimitive").
;;
;; Value-parity gate: test/aegis/kw3_merkle_parity_test.js.

(ns vs.kernel.wasm.merkle {:vs/lang true})

(def body
  '[
     ;; ── slab-resident constants of the tree ──
     (wasm/global KW3_ZH       30720)    ;; zh[0..20], 21 × 32 B LE (ends 31392)
     (wasm/global KW3_ZH_READY 31392)    ;; i32 ready word: 0 absent · 1 computing · 2 ready
     (wasm/global MT_CAP       1048576)  ;; 2^20 leaf slots (D = 20)

     ;; ── the work block (the caller's) ──
     (wasm/global MTC_SRC    4)     ;; i32 the leaves' address (bytes 0..3 unused)
     (wasm/global MTC_N      8)     ;; i32 the leaf count (bytes 12..127 unused)
     (wasm/global MTC_ACC  128)     ;; 32 B the fold accumulator
     (wasm/global MTC_STK  160)     ;; 21 × 32 B the fold stack (ends 832)
     (wasm/global MK_WORK_BYTES 832) ;; what mk_root / mk_opening use

     ;; ── the zero-hash table ──

     ;; mt_zh_ensure: zh[0..20] computed once into KW3_ZH, published by KW3_ZH_READY (0 -> 1 -> 2).
     (wasm/defn- mt_zh_ensure {:return :none} []
       (wasm/let [zh :- :i32 (wasm/global-get KW3_ZH)
               rdy :- :i32 (wasm/global-get KW3_ZH_READY)
               l :- :i32 0]
         (wasm/when (wasm/= (wasm/atomic-load :i32 rdy) 2) (wasm/return))
         (wasm/if (wasm/= (wasm/atomic-rmw-cas :i32 rdy 0 1) 0)
           (wasm/do
             (wasm/memory-fill zh 0 32 :memory data)             ;; zh[0] = 0
             (wasm/block c (wasm/loop ll
               (wasm/br-if c (wasm/>=u l 20))
               (pos_hash (wasm/+ zh (wasm/* l 32)) (wasm/+ zh (wasm/* l 32)) (wasm/+ zh (wasm/* (wasm/+ l 1) 32)))
               (wasm/set! l (wasm/+ l 1)) (wasm/br ll)))
             (wasm/atomic-store :i32 rdy 2))
           (wasm/block w (wasm/loop lw
             (wasm/br-if w (wasm/= (wasm/atomic-load :i32 rdy) 2))
             (wasm/br lw))))))

     ;; ── the fold ──

     (wasm/defn- mt_ctx_set {:return :none} [ctx src n]
       (wasm/i32-store (wasm/+ ctx (wasm/global-get MTC_SRC)) src :memory data)
       (wasm/i32-store (wasm/+ ctx (wasm/global-get MTC_N)) n :memory data))

     ;; mt_leaf(ctx, t): the address of tree slot t's leaf: leaves[t], zero (zh[0]) past n.
     (wasm/defn- mt_leaf [ctx t]
       (wasm/when (wasm/<u t (wasm/i32-load (wasm/+ ctx (wasm/global-get MTC_N)) :memory data))
         (wasm/return (wasm/+ (wasm/i32-load (wasm/+ ctx (wasm/global-get MTC_SRC)) :memory data)
                              (wasm/* t 32))))
       (wasm/global-get KW3_ZH))

     ;; mt_fold(ctx, start, cnt, depth, out): the root of the depth-`depth` subtree whose first `cnt` slots are the
     ;; source's slots [start, start + cnt) and the rest empty (0 <= cnt <= 2^depth). One pass over the leaves on a
     ;; binary-counter stack: after j pushes, stk[l] holds the complete level-l subtree iff bit l of j is set.
     (wasm/defn- mt_fold {:return :none} [ctx start cnt depth out]
       (wasm/let [stk :- :i32 (wasm/+ ctx (wasm/global-get MTC_STK))
               acc :- :i32 (wasm/+ ctx (wasm/global-get MTC_ACC))
               zh :- :i32 (wasm/global-get KW3_ZH)
               j :- :i32 0
               c :- :i32 0
               lvl :- :i32 0
               p :- :i32 0]
         (wasm/when (wasm/zero? cnt)
           (wasm/memory-copy out (wasm/+ zh (wasm/* depth 32)) 32 :memory data)
           (wasm/return))
         (wasm/block pushed (wasm/loop push
           (wasm/br-if pushed (wasm/>=u j cnt))
           (wasm/set! p (mt_leaf ctx (wasm/+ start j)))
           (wasm/if (wasm/bit-and j 1)
             (wasm/do
               (pos_hash stk p acc)                                 ;; level 1 node
               (wasm/set! lvl 1)
               (wasm/set! c (wasm/shr-u j 1))
               (wasm/block carried (wasm/loop carry
                 (wasm/br-if carried (wasm/zero? (wasm/bit-and c 1)))
                 (pos_hash (wasm/+ stk (wasm/* lvl 32)) acc acc)
                 (wasm/set! lvl (wasm/+ lvl 1))
                 (wasm/set! c (wasm/shr-u c 1))
                 (wasm/br carry)))
               (wasm/memory-copy (wasm/+ stk (wasm/* lvl 32)) acc 32 :memory data))
             (wasm/memory-copy stk p 32 :memory data))
           (wasm/set! j (wasm/+ j 1))
           (wasm/br push)))
         ;; a full subtree: its root is the top of the stack
         (wasm/when (wasm/= cnt (wasm/shl 1 depth))
           (wasm/memory-copy out (wasm/+ stk (wasm/* depth 32)) 32 :memory data)
           (wasm/return))
         ;; close: from the lowest set bit of cnt (below it every node over slot cnt is all-empty: zh[l]) climb to
         ;; `depth`, a set bit's complete left subtree from the stack, a clear bit's empty right one from zh
         (wasm/set! lvl (wasm/i32-ctz cnt))
         (wasm/memory-copy acc (wasm/+ zh (wasm/* lvl 32)) 32 :memory data)
         (wasm/block up (wasm/loop climb
           (wasm/br-if up (wasm/>=u lvl depth))
           (wasm/if (wasm/bit-and (wasm/shr-u cnt lvl) 1)
             (pos_hash (wasm/+ stk (wasm/* lvl 32)) acc acc)
             (pos_hash acc (wasm/+ zh (wasm/* lvl 32)) acc))
           (wasm/set! lvl (wasm/+ lvl 1))
           (wasm/br climb)))
         (wasm/memory-copy out acc 32 :memory data)))

     ;; mt_open(ctx, t, total, out): the OPENING of tree slot t over `total` filled slots. Each sibling is the root
     ;; of a disjoint subtree, so the whole opening costs one pass over the filled slots.
     (wasm/defn- mt_open {:return :none} [ctx t total out]
       (wasm/let [zh :- :i32 (wasm/global-get KW3_ZH)
               l :- :i32 0
               s :- :i32 0
               c :- :i32 0
               w :- :i32 0]
         (wasm/memory-copy out (mt_leaf ctx t) 32 :memory data)
         (wasm/i32-store (wasm/+ out 32) t :memory data)
         (wasm/block d (wasm/loop lv
           (wasm/br-if d (wasm/>=u l 20))
           (wasm/i32-store8 (wasm/+ (wasm/+ out 36) l) (wasm/bit-and (wasm/shr-u t l) 1) :memory data)
           (wasm/set! s (wasm/shl (wasm/bit-xor (wasm/shr-u t l) 1) l))       ;; the sibling subtree's first slot
           (wasm/set! w (wasm/+ (wasm/+ out 56) (wasm/* l 32)))
           (wasm/if (wasm/>=u s total)
             (wasm/memory-copy w (wasm/+ zh (wasm/* l 32)) 32 :memory data)
             (wasm/do
               (wasm/set! c (wasm/- total s))
               (wasm/when (wasm/>u c (wasm/shl 1 l)) (wasm/set! c (wasm/shl 1 l)))
               (mt_fold ctx s c l w)))
           (wasm/set! l (wasm/+ l 1))
           (wasm/br lv)))))

     ;; ── roots and openings over a leaf sequence ──

     ;; mk_root(leaves_off, n, work_off, out_off): see the header. 0 ok · -1 n > 2^20.
     (wasm/defn mk_root [leaves_off n work_off out_off]
       (wasm/when (wasm/>u n (wasm/global-get MT_CAP)) (wasm/return -1))
       (mt_zh_ensure)
       (mt_ctx_set work_off leaves_off n)
       (mt_fold work_off 0 n 20 out_off)
       0)

     ;; mk_opening(leaves_off, n, index, work_off, out_off): see the header. 0 ok · -1 n > 2^20 or index >= 2^20.
     (wasm/defn mk_opening [leaves_off n index work_off out_off]
       (wasm/when (wasm/>u n (wasm/global-get MT_CAP)) (wasm/return -1))
       (wasm/when (wasm/>=u index (wasm/global-get MT_CAP)) (wasm/return -1))
       (mt_zh_ensure)
       (mt_ctx_set work_off leaves_off n)
       (mt_open work_off index n out_off)
       0)

     ;; mk_path_root(opening_off, out_off): fold an OPENING's leaf up its siblings (left when the direction is 0).
     (wasm/defn mk_path_root {:return :none} [op out]
       (wasm/let [l :- :i32 0
               sib :- :i32 0]
         (wasm/memory-copy out op 32 :memory data)
         (wasm/block d (wasm/loop lv
           (wasm/br-if d (wasm/>=u l 20))
           (wasm/set! sib (wasm/+ (wasm/+ op 56) (wasm/* l 32)))
           (wasm/if (wasm/i32-load8-u (wasm/+ (wasm/+ op 36) l) :memory data)
             (pos_hash sib out out)
             (pos_hash out sib out))
           (wasm/set! l (wasm/+ l 1))
           (wasm/br lv)))))

     ;; mk_work_bytes(): the work block mk_root / mk_opening need.
     (wasm/defn mk_work_bytes []
       (wasm/global-get MK_WORK_BYTES))

     ;; ── the incremental frontier (merkle_frontier.vs, D = 20) ──

     (wasm/defn pos_frontier_init {:return :none} [state_off]
       (mt_zh_ensure)
       (wasm/memory-fill state_off 0 640 :memory data)                       ;; frontier = [0 × 20]
       (wasm/i32-store (wasm/+ state_off 640) 0 :memory data)                ;; length 0
       (wasm/memory-copy (wasm/+ state_off 672) (wasm/+ (wasm/global-get KW3_ZH) 640) 32 :memory data))

     ;; pos_frontier_append(state_off, leaf_off): bit i of length 0 -> frontier[i] = cur, cur = H(cur, zh[i]);
     ;; 1 -> cur = H(frontier[i], cur); the root is the final cur. `cur` is the state's own root slot.
     (wasm/defn pos_frontier_append [state_off leaf_off]
       (wasm/let [zh :- :i32 (wasm/global-get KW3_ZH)
               cur :- :i32 (wasm/+ state_off 672)
               len :- :i32 (wasm/i32-load (wasm/+ state_off 640) :memory data)
               i :- :i32 0
               f :- :i32 0]
         (wasm/when (wasm/>=u len (wasm/global-get MT_CAP)) (wasm/return -1))
         (mt_zh_ensure)
         (wasm/memory-copy cur leaf_off 32 :memory data)
         (wasm/block d (wasm/loop il
           (wasm/br-if d (wasm/>=u i 20))
           (wasm/set! f (wasm/+ state_off (wasm/* i 32)))
           (wasm/if (wasm/bit-and (wasm/shr-u len i) 1)
             (pos_hash f cur cur)
             (wasm/do
               (wasm/memory-copy f cur 32 :memory data)
               (pos_hash cur (wasm/+ zh (wasm/* i 32)) cur)))
           (wasm/set! i (wasm/+ i 1)) (wasm/br il)))
         (wasm/i32-store (wasm/+ state_off 640) (wasm/+ len 1) :memory data)
         0))

     (wasm/defn pos_frontier_siblings {:return :none} [state_off out_off]
       (wasm/let [zh :- :i32 (wasm/global-get KW3_ZH)
               len :- :i32 (wasm/i32-load (wasm/+ state_off 640) :memory data)
               i :- :i32 0]
         (mt_zh_ensure)
         (wasm/block d (wasm/loop l
           (wasm/br-if d (wasm/>=u i 20))
           (wasm/memory-copy (wasm/+ out_off (wasm/* i 32))
                             (wasm/select (wasm/+ state_off (wasm/* i 32)) (wasm/+ zh (wasm/* i 32))
                                          (wasm/bit-and (wasm/shr-u len i) 1))
                             32 :memory data)
           (wasm/set! i (wasm/+ i 1)) (wasm/br l)))))

     (wasm/defn pos_frontier_directions {:return :none} [state_off out_off]
       (wasm/let [len :- :i32 (wasm/i32-load (wasm/+ state_off 640) :memory data)
               i :- :i32 0]
         (wasm/block d (wasm/loop l
           (wasm/br-if d (wasm/>=u i 20))
           (wasm/i32-store8 (wasm/+ out_off i) (wasm/bit-and (wasm/shr-u len i) 1) :memory data)
           (wasm/set! i (wasm/+ i 1)) (wasm/br l)))))

     ;; ── nullifiers ──

     ;; pos_nullifier(principal, epoch, out) = t3([principal, epoch, 0])[0] (nullifier.nr).
     (wasm/defn pos_nullifier {:return :none} [principal_off epoch_off out_off]
       (pos_hash principal_off epoch_off out_off))

     ;; nf_fold_cu(acc, cu): acc = (acc * 131 + cu) mod 2^128 over a 16-byte LE accumulator.
     (wasm/defn- nf_fold_cu {:return :none} [acc cu]
       (wasm/let [k :- :i32 0
               t :- :i64 0
               c :- :i64 (wasm/i64-extend-i32-u cu)]
         (wasm/block d (wasm/loop l
           (wasm/br-if d (wasm/>=u k 4))
           (wasm/set! t (wasm/+ (wasm/* (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ acc (wasm/* k 4)) :memory data))
                                        131)
                                c))
           (wasm/i32-store (wasm/+ acc (wasm/* k 4)) (wasm/i32-wrap-i64 t) :memory data)
           (wasm/set! c (wasm/shr-u t 32))
           (wasm/set! k (wasm/+ k 1)) (wasm/br l)))))

     ;; nf_fold_cp(acc, cp): fold one code point as its UTF-16 code unit(s).
     (wasm/defn- nf_fold_cp {:return :none} [acc cp]
       (wasm/if (wasm/<=u cp 65535)
         (nf_fold_cu acc cp)
         (wasm/do
           (nf_fold_cu acc (wasm/bit-or 55296 (wasm/shr-u (wasm/- cp 65536) 10)))      ;; 0xD800 | high ten
           (nf_fold_cu acc (wasm/bit-or 56320 (wasm/bit-and (wasm/- cp 65536) 1023)))))) ;; 0xDC00 | low ten

     ;; nf_atom_id_field(atom_off, atom_len, out_off): the once-per-atom field (header) as 32 B LE (< 2^128).
     ;; The UTF-8 decode is the WHATWG decoder's: an invalid continuation byte ends the sequence with U+FFFD and
     ;; is read again as a lead byte; a truncated sequence at the end is one U+FFFD.
     (wasm/defn nf_atom_id_field {:return :none} [atom_off atom_len out_off]
       (wasm/let [i :- :i32 0
               b :- :i32 0
               need :- :i32 0
               seen :- :i32 0
               cp :- :i32 0
               lower :- :i32 128
               upper :- :i32 191]
         (wasm/memory-fill out_off 0 32 :memory data)                ;; acc = 0; bytes 16..32 stay 0
         (wasm/block done (wasm/loop step
           (wasm/when (wasm/>=u i atom_len)
             (wasm/when need (nf_fold_cp out_off 65533))
             (wasm/br done))
           (wasm/set! b (wasm/i32-load8-u (wasm/+ atom_off i) :memory data))
           (wasm/if (wasm/zero? need)
             (wasm/do
               (wasm/if (wasm/<=u b 127)
                 (nf_fold_cp out_off b)
                 (wasm/if (wasm/bit-and (wasm/>=u b 194) (wasm/<=u b 223))
                   (wasm/do (wasm/set! need 1) (wasm/set! cp (wasm/bit-and b 31)))
                   (wasm/if (wasm/bit-and (wasm/>=u b 224) (wasm/<=u b 239))
                     (wasm/do
                       (wasm/when (wasm/= b 224) (wasm/set! lower 160))
                       (wasm/when (wasm/= b 237) (wasm/set! upper 159))
                       (wasm/set! need 2) (wasm/set! cp (wasm/bit-and b 15)))
                     (wasm/if (wasm/bit-and (wasm/>=u b 240) (wasm/<=u b 244))
                       (wasm/do
                         (wasm/when (wasm/= b 240) (wasm/set! lower 144))
                         (wasm/when (wasm/= b 244) (wasm/set! upper 143))
                         (wasm/set! need 3) (wasm/set! cp (wasm/bit-and b 7)))
                       (nf_fold_cp out_off 65533)))))
               (wasm/set! i (wasm/+ i 1)))
             (wasm/if (wasm/bit-or (wasm/<u b lower) (wasm/>u b upper))
               (wasm/do                                       ;; U+FFFD, reset, re-read b as a lead byte
                 (wasm/set! cp 0) (wasm/set! need 0) (wasm/set! seen 0)
                 (wasm/set! lower 128) (wasm/set! upper 191)
                 (nf_fold_cp out_off 65533))
               (wasm/do
                 (wasm/set! lower 128) (wasm/set! upper 191)
                 (wasm/set! cp (wasm/bit-or (wasm/shl cp 6) (wasm/bit-and b 63)))
                 (wasm/set! seen (wasm/+ seen 1))
                 (wasm/set! i (wasm/+ i 1))
                 (wasm/when (wasm/= seen need)
                   (nf_fold_cp out_off cp)
                   (wasm/set! cp 0) (wasm/set! need 0) (wasm/set! seen 0)))))
           (wasm/br step)))))

     ;; nf_limb(mant, sh): bits [0, 32) of mant · 2^sh (mant < 2^53, sh of either sign), in [0, 2^32): limb j of
     ;; mant · 2^k is nf_limb(mant, k - 32j). A 64-bit wasm shift takes its count mod 64, so the counts past the
     ;; significand answer 0 here, not through the shift.
     (wasm/defn- nf_limb {:return :i64} [mant :- :i64 sh :- :i32]
       (wasm/when (wasm/>= sh 32) (wasm/return (wasm/i64-const "0")))
       (wasm/when (wasm/>= sh 0)
         (wasm/return (wasm/bit-and (wasm/shl mant (wasm/i64-extend-i32-u sh)) (wasm/i64-const "4294967295"))))
       (wasm/when (wasm/<= sh -53) (wasm/return (wasm/i64-const "0")))
       (wasm/bit-and (wasm/shr-u mant (wasm/i64-extend-i32-u (wasm/- 0 sh))) (wasm/i64-const "4294967295")))

     ;; nf_per_atom_per_day(atom_off, atom_len, now_ms, out_off): the per-atom-per-day field (header), with the
     ;; reference's BigInt arithmetic exactly, for EVERY finite day. The atom field is folded into out; A =
     ;; atomField * 1000003 (< 2^148) and |day| run in five 32-bit limbs (i64 locals): |day| < 2^63 from its i64,
     ;; past that as mant · 2^k (the f64's own 53-bit significand, k >= 11), mod 2^160. S = A + day: a day >= 0
     ;; answers S mod 2^128 (only the low limbs matter); a negative day subtracts with borrow — S >= 0 answers
     ;; S mod 2^128, and S < 0 (the final borrow, or |day| >= 2^148 > A) is refused unless 2^128 divides S, where
     ;; the reference's truncating `%` gives 0n (a field: 0). 0 ok · -1 refused (out restored to its bytes on entry).
     (wasm/defn nf_per_atom_per_day [atom_off :- :i32 atom_len :- :i32 now_ms :- :f64 out_off :- :i32]
       (wasm/let [day :- :f64 (wasm/f64-floor (wasm/div now_ms (wasm/f64-const "86400000")))
               fin :- :f64 (wasm/f64-const "0")
               m :- :i64 (wasm/i64-const "4294967295")
               d :- :i64 0
               t :- :i64 0
               bits :- :i64 0
               mant :- :i64 0
               k :- :i32 0
               big :- :i32 0
               neg :- :i32 0
               a0 :- :i64 0
               a1 :- :i64 0
               a2 :- :i64 0
               a3 :- :i64 0
               a4 :- :i64 0
               d0 :- :i64 0
               d1 :- :i64 0
               d2 :- :i64 0
               d3 :- :i64 0
               d4 :- :i64 0
               s0 :- :i64 0
               s1 :- :i64 0
               s2 :- :i64 0
               s3 :- :i64 0]
         (wasm/set! fin (wasm/- day day))
         (wasm/when (wasm/not= fin fin) (wasm/return -1))                     ;; NaN, ±inf: BigInt(day) throws
         (wasm/set! s0 (wasm/i64-load out_off :memory data))
         (wasm/set! s1 (wasm/i64-load (wasm/+ out_off 8) :memory data))
         (wasm/set! s2 (wasm/i64-load (wasm/+ out_off 16) :memory data))
         (wasm/set! s3 (wasm/i64-load (wasm/+ out_off 24) :memory data))
         (nf_atom_id_field atom_off atom_len out_off)                  ;; out[0..16) = atomField, out[16..32) = 0
         ;; A = atomField * 1000003 (< 2^148)
         (wasm/set! t (wasm/* (wasm/i64-extend-i32-u (wasm/i32-load out_off :memory data)) 1000003))
         (wasm/set! a0 (wasm/bit-and t m))
         (wasm/set! t (wasm/+ (wasm/* (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ out_off 4) :memory data)) 1000003)
                              (wasm/shr-u t 32)))
         (wasm/set! a1 (wasm/bit-and t m))
         (wasm/set! t (wasm/+ (wasm/* (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ out_off 8) :memory data)) 1000003)
                              (wasm/shr-u t 32)))
         (wasm/set! a2 (wasm/bit-and t m))
         (wasm/set! t (wasm/+ (wasm/* (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ out_off 12) :memory data)) 1000003)
                              (wasm/shr-u t 32)))
         (wasm/set! a3 (wasm/bit-and t m))
         (wasm/set! a4 (wasm/shr-u t 32))
         ;; D = |day| in five limbs (mod 2^160); big: |day| >= 2^148 > A
         (wasm/if (wasm/< (wasm/f64-abs day) (wasm/f64-const "0x1p63"))
           (wasm/do
             (wasm/set! d (wasm/i64-trunc-f64 (wasm/f64-abs day)))            ;; exact: |day| < 2^63
             (wasm/set! d0 (wasm/bit-and d m))
             (wasm/set! d1 (wasm/shr-u d 32)))
           (wasm/do
             (wasm/set! bits (wasm/i64-reinterpret-f64 day))
             (wasm/set! mant (wasm/bit-or (wasm/bit-and bits (wasm/i64-const "4503599627370495"))   ;; 2^52 - 1
                                          (wasm/i64-const "4503599627370496")))                     ;; the hidden 1
             (wasm/set! k (wasm/- (wasm/i32-wrap-i64 (wasm/bit-and (wasm/shr-u bits 52) (wasm/i64-const "2047")))
                                  1075))
             (wasm/set! d0 (nf_limb mant k))
             (wasm/set! d1 (nf_limb mant (wasm/- k 32)))
             (wasm/set! d2 (nf_limb mant (wasm/- k 64)))
             (wasm/set! d3 (nf_limb mant (wasm/- k 96)))
             (wasm/set! d4 (nf_limb mant (wasm/- k 128)))
             (wasm/set! big (wasm/>= k 96))))
         (wasm/if (wasm/< day (wasm/f64-const "0"))
           (wasm/do
             ;; S = A - D, five limbs with borrow (t >>s 32 is the borrow: 0 or -1)
             (wasm/set! t (wasm/- a0 d0))
             (wasm/set! a0 (wasm/bit-and t m))
             (wasm/set! t (wasm/+ (wasm/- a1 d1) (wasm/shr t 32)))
             (wasm/set! a1 (wasm/bit-and t m))
             (wasm/set! t (wasm/+ (wasm/- a2 d2) (wasm/shr t 32)))
             (wasm/set! a2 (wasm/bit-and t m))
             (wasm/set! t (wasm/+ (wasm/- a3 d3) (wasm/shr t 32)))
             (wasm/set! a3 (wasm/bit-and t m))
             (wasm/set! t (wasm/+ (wasm/- a4 d4) (wasm/shr t 32)))
             (wasm/set! neg (wasm/bit-or big (wasm/< t 0))))
           (wasm/do
             ;; S = A + D >= 0; its low 128 bits
             (wasm/set! t (wasm/+ a0 d0))
             (wasm/set! a0 (wasm/bit-and t m))
             (wasm/set! t (wasm/+ (wasm/+ a1 d1) (wasm/shr-u t 32)))
             (wasm/set! a1 (wasm/bit-and t m))
             (wasm/set! t (wasm/+ (wasm/+ a2 d2) (wasm/shr-u t 32)))
             (wasm/set! a2 (wasm/bit-and t m))
             (wasm/set! t (wasm/+ (wasm/+ a3 d3) (wasm/shr-u t 32)))
             (wasm/set! a3 (wasm/bit-and t m))))
         ;; S < 0: the reference's truncating `%` keeps it negative — no field — unless 2^128 divides S (0n)
         (wasm/when neg
           (wasm/when (wasm/not= (wasm/bit-or (wasm/bit-or a0 a1) (wasm/bit-or a2 a3)) (wasm/i64-const "0"))
             (wasm/i64-store out_off s0 :memory data)
             (wasm/i64-store (wasm/+ out_off 8) s1 :memory data)
             (wasm/i64-store (wasm/+ out_off 16) s2 :memory data)
             (wasm/i64-store (wasm/+ out_off 24) s3 :memory data)
             (wasm/return -1)))
         (wasm/i32-store out_off (wasm/i32-wrap-i64 a0) :memory data)            ;; S mod 2^128; out[16..32) = 0
         (wasm/i32-store (wasm/+ out_off 4) (wasm/i32-wrap-i64 a1) :memory data)
         (wasm/i32-store (wasm/+ out_off 8) (wasm/i32-wrap-i64 a2) :memory data)
         (wasm/i32-store (wasm/+ out_off 12) (wasm/i32-wrap-i64 a3) :memory data)
         0))

     ;; nf_per_session(session_off, pcommit_off, valid, out_off): pos_hash(sessionId, principalCommit); -1 unless
     ;; valid == 1 (out untouched).
     (wasm/defn nf_per_session [session_off pcommit_off valid out_off]
       (wasm/when (wasm/not= valid 1) (wasm/return -1))
       (pos_hash session_off pcommit_off out_off)
       0)

     ;; nf_external: deriveExternalNullifier's dispatch (scope codes in the header; others -> per-epoch).
     (wasm/defn nf_external [scope :- :i32 epoch_off :- :i32 atom_off :- :i32 atom_len :- :i32 now_ms :- :f64
                             session_off :- :i32 pcommit_off :- :i32 valid :- :i32 out_off :- :i32]
       (wasm/when (wasm/= scope 1)
         (nf_atom_id_field atom_off atom_len out_off)
         (wasm/return 0))
       (wasm/when (wasm/= scope 2)
         (wasm/return (nf_per_atom_per_day atom_off atom_len now_ms out_off)))
       (wasm/when (wasm/= scope 3)
         (wasm/return (nf_per_session session_off pcommit_off valid out_off)))
       (wasm/memory-copy out_off epoch_off 32 :memory data)
       0)
   ])
