;; tally.vs — THE TALLY: writer-maintained holder counts with deferred release (atom-domain implementation, Phases 1-3).
;;
;; THE RULING. vs/docs/reclaim/atom-domains.md §4.1, RULED by the operator 2026-10-20: "you have to tally it". Counts are
;; maintained on EVERY write, by the writer, at store/drop time, inside the runtime domain, WITH deferred release: a count
;; reaching zero only QUEUES the block; a later store can take it back; the flush frees only a block still at zero, and
;; only then releases its children. vs/docs/memory-model.md §THE TALLY is the model; vs/docs/reclaim/atom-domains-plan.md
;; (rev 2) the plan. It is not the hold ledger (compiler-emitted, consulted as a liveness oracle at free time): a count
;; here is a holder tally the writer keeps, and the only consult is the flush's still-zero check, which is exact.
;;
;; WHAT A COUNT IS. A block's count is its number of holders: another counted block that references it, an atom's slot
;; (the slot holds the atom's current value), a scope, a table. It lives in the block's DESCRIPTOR (the operator's
;; rulings of 2026-10-21 and 2026-10-22: alloc.vs gives every class a descriptor table — one descriptor per block, beside
;; the blocks, never in them — in eve's layout, the same in eve and vs; since 2026-10-25 the layout is per-field
;; COLUMNS, not 28-byte rows), in two words of it. The COUNT word
;; (the COUNT column): "used by how many", a u32 — 0 means unused, all ones (TALLY_CPERM) held forever
;; (a table's or a cache's block, never freed here), and TALLY_CDEAD a block a flush has claimed. The FLAGS word
;; (the FLAGS column: the LOCK + FLAGS word — bit 0 is class 15's lock, bits 1-8 the flags — "the flags can go in the free word",
;; 2026-10-22): PUB (a holder took it: its edges are held, so a block at 0 with PUB is PARKED, waiting for the flush, not
;; fresh), QUEUED (its entry is on the zero queue), LOGGED, LOGHELD, KEPT, SIDE, LEAF, TAKEN (taken back while its entry
;; was queued: that entry's epoch is older than the block's next zero). A fresh block's words are 0: the free that came
;; before reset them, or the page's mint made it so. Every change is one atomic on one of the two words (a CAS for the
;; count, an OR / AND / CAS for a flag) — no table, no lock — and touches no other block's descriptor: on a bitmap class
;; descriptor i is block i's for the page's life (they never split or merge), so a block's management never reaches past
;; its own descriptor.
;;
;; THE OPERATIONS.
;;   hold (the store rule): a holder gains v. Counted: +1 (a queued 0 is TAKEN BACK to 1). Uncounted: v becomes counted
;;     with count 1, and every block v references is held in turn — so storing a fresh tree counts its edges once, and
;;     storing a block another holder already has costs one increment. Nothing reads a counted block's reach.
;;   drop: a holder lets v go. k -> k-1; 1 -> 0 queues v on the zero queue at the current epoch. NOT descended.
;;   flush: every queued entry stamped 2+ epochs behind the oldest pinned reader (retire.vs's margin, model point 4) is
;;     taken off the queue; a block whose count is STILL 0 is freed, and only then are its children dropped (a child
;;     reaching 0 is queued at the CURRENT epoch: a reader may have reached it through another holder). With no reader
;;     pinned, the flush advances the epoch past the children it queued and runs again, so a dropped tree is freed whole.
;;   commit: a won write of an atom from old to new — hold new, then drop old (counts apply only after the CAS wins).
;;   the allocation log: per write attempt and per scope, per thread (eve's LoggingSlabIO): alloc_block notes every block
;;     it hands out while a log is open, and sets the block's LOGGED bit; a LOST attempt frees its noted blocks that no
;;     holder took (still uncounted) and none freed since (logged bit still set) — never a walk of the winner's tree (the
;;     audit's G7); a WON attempt's log is spliced onto the enclosing log (the scope's), for free; a scope's toss closes
;;     its log as lost (Phase 3: the blocks no holder ever takes — superseded intermediates — are found this way).
;;   the log's hold (Unit E): a block an open log notes is KEPT by that log (its close frees it while no holder counts it).
;;     Its first holder makes it counted at 2 — the holder's count and the log's — and sets its LOG-HELD bit; the noting
;;     log's close takes the bit and drops that count. A release of a block an open log still notes only drops the
;;     holder's count: the log keeps it for every frame inside the log's scope. MEASURED before (the Unit D builder,
;;     09d83285): a value made in an outer unit, stored and superseded inside an inner one (reset! / swap! / a volatile),
;;     was counted 1, dropped to 0 and freed under the outer unit's frames — `(nth v 39)` read out of bounds.
;;   the run's scope: no scope open on a thread is the run itself (a compile, a program's top level, a REPL's), which
;;     never tosses: it keeps a block by holding it once (its RUN-KEPT bit) and never lets go, and it logs nothing.
;;   side rows (ML-13): a value kept under a block's identity (with-meta's map, a promise's cell) is the block's SIDE
;;     word (the SIDE column: a bitmap class's side-row value), holding its value; y's free takes it and
;;     drops the value — the row lives exactly as long as y. A class-15 block has no side word: -1, the caller's table.
;;   forget: every free (alloc.vs free_block_off) takes the freed block's COUNT word and its flags — BEFORE the free hands
;;     the block back — so a reused block never inherits a count and a stale log entry never frees it.
;;
;; RULE 12, verbatim. Nothing in a block: every per-block signal is the block's DESCRIPTOR, out of band (alloc.vs: the
;; table sits between the page's return queue and its blocks), the zero queue its own region ([off][epoch] entries, the
;; retired list's protocol and eve's retire queue; TAKEN keeps a re-parked block judged by its last zero). Nothing zeroed
;; on reuse:
;; a page's mint initialises its descriptors as its own structure, and a free resets the freed block's descriptor (its
;; management record, never its bytes). No arena, no scratch: a worklist or a log is an ordinary caller-owned allocation,
;; freed when the call ends.
;;
;; THREADS (rule 11). Every shared structure is slab-resident; a block's descriptor words are changed only by atomics on
;; the descriptor itself, and the zero queue is guarded by bit 31 of its count word (TALLY_ZQ_N_OFF, the retired list's
;; protocol). A per-thread log or worklist lives in that instance's globals (ThreadUnsafe_*: one allocator instance per
;; thread).
;;
;; THE STORER'S PIN. A hold of a block that a concurrent drop may have queued is safe only while the holder's pin is held:
;; the queued entry cannot pass the epoch gate until that pin is released (the ruling's ordering bar). Callers pin
;; (retire_begin_read) before they read what they will store, and unpin after the hold.
;;
;; KINDS (the edges a block holds), classified by the 16-B type-CID at +0 — never by the tag @+256 of a block not known to
;; be a root (retire.vs CLASSIFICATION): map root (child node, metadata), vec root (tail, trie, metadata), list root
;; (head, metadata), HAMT bitmap / collision node (children, key and value blocks), vec node (child slots), list node
;; (next, and its element's slot @LNODE_HEADER_SIZE — the element by reference, list.vs list_put), closure (captures), FORM frames ('vec ' slots,
;; builder handle's data block — a numeric builder's data block is held as a LEAF —, lazy seq thunk + value, cons first +
;; rest), sorted comparator box and index node, record type box ('rtyp' +24), slab struct (its ref fields by shape), atom /
;; volatile (DROP only: its current value — the slot's hold, taken by the commits, not by holding the atom block).
;; A queue or worklist entry with bit 31 set is a LEAF hold (no edges). Scalars are leaves; a block of no known kind is
;; held as a leaf and counted (TALLY_CNT_UNKNOWN).
;;
;; EXPORTS:
;;   tally_hold [v]            -> 1 | 0 (not a block / refused)       tally_drop [v]       -> 1 | 0
;;   tally_commit [old new]    -> 1                                   tally_permanent [v]  -> 1
;;   tally_count [v]           -> -1 uncounted · 0 queued · k · 2147483647 permanent
;;   tally_flush []            -> blocks freed                        tally_stats [out]    -> 1 (14 i32 at out; entries 0)
;;   tally_stats_arm [on]      -> 1 (on != 0: the observation-only counters tally_stats reads are counted; 0, the default:
;;                                only UNHELD, OVF, UNKNOWN, LOSTFREE and the flush round's FREED are)
;;   tally_flush_gated []      -> blocks freed: one round, the epoch never moved (the write path's flush, the sweep row)
;;   tally_log_open []         -> 1                                   tally_log_close [won] -> blocks freed (lost)
;;   tally_atom_new [v]        -> atom (its slot holds v; the atom block is counted, its creator's hold)
;;   tally_atom_cas [a old new] -> 1 won (epoch advanced, commit applied) | 0 lost
;;   tally_atom_value [a]      -> the atom's current value (seqlocked read)
;;   tally_atom_now [a]        -> the same value, read as one word under the seqlock (no staging block; the caller pins)
;;   tally_reg_new []          -> a fresh registry atom over an empty HAMT (THE REGISTRY ATOM, P1), < 0 when hm_create fails
;;   tally_reg_settle [n prev] -> the registry's atom: n kept for the run when its set-once CAS found 0, else n let go, prev
;;   tally_store [c old new]   -> 1 applied (c counted, or logged: published under its log — holds new, drops old) | 0 (c
;;                                uncounted and unlogged: the store holds new; c's publish counts c itself)
;;   tally_store_rel [c a old new] -> tally_store's answer; when 1, new written at a, then old released with bottom 2 (THE
;;                                READ FLOOR: pstore's path)
;;   tally_unit_enter [] / tally_unit_leave [] -> 0 (a unit opens / closes on this thread: THE READ FLOOR's gate)
;;   tally_units_open []       -> the units open now on every thread (the working-set policy's AT REST gate)
;;   tally_floor_main []       -> 0 (this thread began the program's run: THE READ FLOOR's gate)
;;   tally_mt_spawn []         -> 0 (a task is about to be posted to another thread: the spawner raises TALLY_MT_OFF)
;;   tally_floor_mark []        -> 0 (a store-ruled slot was handed out uncounted at this thread's open depth: THE READ FLOOR)
;;   tally_scope_open_mark []   -> the scope's depth (tally_scope_open, its depth marked: THE READ FLOOR AT THE SCOPE)
;;   tally_floor_reset [] -> 0 (a top-level form ended: the run's mark goes, at depth 0 only)
;;   tally_keep_set [d j v]    -> v (scope d's keep slot j holds v, the old dropped: a loop's carry, L24 K7)
;;   tally_scope_open []       -> the scope's depth (THE LAZY SCOPE)     tally_scope_keep [v] -> v (held by the scope)
;;   tally_scope_toss [d]      -> blocks the flush freed (the scopes at d and above closed; their logs lost first)
;;   tally_scope_current []    -> this thread's open depth, 0 the run's       tally_deref [a]      -> @a, kept by the scope
;;   tally_side_put [y v]      -> 1 (y's side row holds v) | 0 v's hold refused, no row | -1 no block
;;   tally_side_get [y]        -> the row's value (0 none), kept | -1
;;   tally_retire [b]          -> 1 queued at zero (a dead block of the positional diff, uncounted) | 0 a holder counts it
;;   tally_log_census [out]    -> 1 (observation only: the open log's entries, classified, a 400-B record at out)
;;   tally_knobs [out]         -> 1 (observation only: THE SWITCHES' modes and counters and THE SPIKE's U1_OFF mask, 11 i32 at
;;                                out — below tally_stats)

(ns vs.kernel.wasm.tally {:vs/lang true})

(def body
  '[
     ;; ── header cells (header-map.vs rows, band 800..863) ──
     ;; THE STATS ARM (1BRC Unit 1 T1 item 7, PLANS.md Area 3): 0 (the default) — HOLDS, DROPS, ZEROS, TAKEN, PUBLISHED,
     ;; FORGOT, FLUSHES and tl_free_private's FREED are not counted (no control decision reads them; they were one atomic
     ;; add each on the hot path, all on the 816..860 line); non-zero — counted. Three writers set it, each before the first
     ;; stats read: a rig's tally_stats_arm 1 (kernel_direct_tally.py, kernel_direct_refused_hold.py), vs-mesh under
     ;; VS_MESH_TALLY_STATS=1 (a host store before _start), and boot.vs's switch VS_TALLY_STATS=1 (set-only). UNHELD, OVF,
     ;; UNKNOWN, LOSTFREE and the flush round's FREED are counted always
     (wasm/global TALLY_STATS_ARM_OFF     800)
     (wasm/global TALLY_ZQ_BASE_OFF       804)   ;; the zero queue's region base (0 = not claimed yet)
     (wasm/global TALLY_ZQ_N_OFF          808)   ;; bits 0-30 entries; bit 31 the queue lock
     (wasm/global TALLY_ZP_HEAD_OFF       812)   ;; D59: the pending-zero stack's head chunk (header-map row 812, the retired TALLY_TAB_LOCK cell — reused as row 800's freed cell was by TALLY_STATS_ARM_OFF): chains spliced here by tally_thread_release, popped whole by tl_zp_drain (0 = none)
     (wasm/global TALLY_CNT_HOLDS_OFF     816)   ;; increments (a take-back included)
     (wasm/global TALLY_CNT_DROPS_OFF     820)   ;; decrements
     (wasm/global TALLY_CNT_ZEROS_OFF     824)   ;; blocks queued at zero
     (wasm/global TALLY_CNT_TAKEN_OFF     828)   ;; take-backs (0 -> 1 before the flush)
     (wasm/global TALLY_CNT_FREED_OFF     832)   ;; blocks the flush freed
     (wasm/global TALLY_CNT_OVF_OFF       836)   ;; refusals (table full, queue full): each one a counted leak
     (wasm/global TALLY_CNT_UNHELD_OFF    840)   ;; a drop of a hold never taken, a hold of a freed block
     (wasm/global TALLY_CNT_LOSTFREE_OFF  844)   ;; blocks a lost attempt's log freed
     (wasm/global TALLY_CNT_UNKNOWN_OFF   848)   ;; blocks of no known kind held as leaves
     (wasm/global TALLY_CNT_PUBLISHED_OFF 852)   ;; blocks made counted
     (wasm/global TALLY_CNT_FORGOT_OFF    856)   ;; counted blocks freed by another path (their count forgotten)
     (wasm/global TALLY_CNT_FLUSHES_OFF   860)   ;; flush rounds
     ;; THE SWITCHES (header-map.vs rows 896..975; 1BRC Unit 1, operator 2026-11-05 "try it both ways"): the counters on
     ;; their own 64-B line, the modes on another (boot.vs enc-policy! writes them before any worker; read-only after)
     (wasm/global TALLY_CNT_FLUSH_CALLS_OFF 896)  ;; advancing flush calls (tally_flush; the gated flush is not counted)
     (wasm/global TALLY_CNT_FLUSH_EMPTY_OFF 900)  ;; of them, calls that freed nothing
     (wasm/global TALLY_FLUSH_MODE_OFF      960)  ;; the toss flush: 0 strict · 1 batched (boot's default since 2026-11-13)
     (wasm/global TALLY_FLUSH_T_OFF         964)  ;; the batched mode's T (further zeros before a flush), default 1024
     (wasm/global TALLY_UNITS_OFF           924)  ;; header-map row 924: the units open on every thread (tally_unit_enter / _leave) — THE READ FLOOR's gate
     (wasm/global TALLY_MT_OFF              928)  ;; header-map row 928: 1 once a worker set its id or a non-main thread opened a unit — the gate's CAS only then
     ;; THE SPIKE (1BRC Unit 1 leave-one-out; operator 2026-11-05 "spike out that plan" -> "measure each piece"): U1_OFF,
     ;; a bitmask of the Unit 1 items switched OFF for the run. boot.vs enc-policy! writes it on every boot (0, then
     ;; VS_U1_OFF=<names>) before the first top-level form and before any worker; nothing writes it after, so every
     ;; instance reads the same mask for the whole run and no item changes mode while values made under the other mode
     ;; are live. A set bit runs that item's pre-Unit-1 behaviour (git show 22f1b1c132^:<file>), a clear bit Unit 1's.
     ;; THE READ, on a hot path, is one plain load of the mode line (960..975: written only by boot):
     ;;   (wasm/bit-and (wasm/i32-load (wasm/global-get U1_OFF) :memory data) (wasm/global-get U1_<ITEM>))   ;; non-zero: OFF
     ;; the same form TALLY_FLUSH_MODE_OFF (tl_toss_flush_due) and TALLY_STATS_ARM_OFF (tl_cnt) are read by. Not an instance
     ;; global: a wasm global is per instance, and a worker instance's only per-instance hook is the mesh transform's
     ;; adopt, which calls ks_sync alone and only when the link exports it (wasm-threads/transform.py vs_globals_adopt;
     ;; bake.vs host-kernel-exports' note: links measured exporting none) — a mirror set on main would read 0 (every item
     ;; ON) on a worker of an OFF run. A global-free module (program_runtime.vs, runtime.vs) loads literal 972.
     (wasm/global U1_OFF                    972)  ;; header-map.vs row 972
     (wasm/global U1_LAZY                     1)  ;; lazy carriers as LZST frames (Area 1 A: core.vs lazy-*, tl_edges, tl_freeable)
     (wasm/global U1_FLUSHGATE                2)  ;; the toss flush's gate (Area 2 A)
     (wasm/global U1_HANDOVER                 4)  ;; the close hands its hold to the parent's keep (Area 2 C + T2)
     (wasm/global U1_LOGSTAGE                 8)  ;; log-chunk staging (Area 2 D)
     ;; Area 3 T1 items 1-3, 4-narrowed, 6, 7 (VS_U1_OFF=derive). OFF runs 22f1b1c132^'s per-operation bodies, chosen by
     ;; ONE plain load at each operation's entry (or, where the operation already loads the mask, a local): tally_hold ->
     ;; tl_hold_d_u0 (per-field derivation, the allocator's free check always, the full tl_desc push filter: the walk mode
     ;; TALLY_HOLD_U0, always-counted stats) · tl_drop_y -> tl_drop_y_u0 · tally_retire's tail · tally_count ·
     ;; tl_keep_skip · tl_claim_private · the flush's two re-queues (tl_enqueue_u0: the stamp's own tl_desc) · the
     ;; standalone armed counters (tl_cnt_ad: FLUSHES, FORGOT, atom_new's PUBLISHED, the private free's FREED) ·
     ;; tally_log_close's entries and tally_scope_close's hold and drop (each on the mask its other switch already loads).
     ;; Unit 1's other items' additions inside those bodies (the flush gate's ZPEND count) stay in both arms
     (wasm/global U1_DERIVE                  16)
     ;; ── THE DESCRIPTOR (alloc.vs DESC_*: per-field COLUMNS, one layout on every class, in eve and vs alike) ──
     ;; A descriptor d (tl_desc's answer) is the address of the block's STATUS-column entry; tl_col(d, col) gives
     ;; any other field's address from it. The columns, in order on a bitmap-class page (all 4 B): STATUS, COUNT,
     ;; FLAGS, SIDE, EPOCH. On a class-15 page the same fields live in alloc.vs's columns (STATUS, GEOM, COUNT,
     ;; FLAGS, BIRTH, EPOCH — tl_col maps SIDE there to the GEOM capacity word, the word the row form kept at @12).
     (wasm/global TL_COL_STATUS             0)   ;; the STATUS column: tl_desc's anchor itself
     (wasm/global TL_COL_COUNT              1)   ;; the COUNT column ("used by how many", a u32)
     (wasm/global TL_COL_FLAGS              2)   ;; the FLAGS column (the LOCK + FLAGS word): bit 0 the lock, bits 1-8 flags
     (wasm/global TL_COL_SIDE               3)   ;; the SIDE column: a bitmap class's side row (its BLOCK_CAPACITY word)
     ;; THE PARK EPOCH (K3d close; the row form landed it for bitmap classes only — perf-1brc 2026-10-25, the audit
     ;; in tally-zq-epoch-2026-10-25.md §3-4 — because on class 15 the row's @24 word was the write window's BIRTH_HI.
     ;; The column layout gives BIRTH its own column, so the EPOCH column exists on EVERY class and the close is
     ;; full: the stamp holds the epoch of the block's one live zero-queue entry. A block freed while queued
     ;; (tl_forget cannot remove the entry), handed out again and parked again gets a new entry with a new stamp;
     ;; the stale entry's epoch no longer matches and the flush drops it without touching the block — before, the
     ;; flush judged the stale entry by the NEW occupant's count and freed it live (K3d).
     (wasm/global TL_COL_EPOCH              4)   ;; the EPOCH column: the park epoch, every class
     (wasm/global STATUS_PENDING            3)   ;; a bitmap-class block's STATUS from a foreign free until its drain
     (wasm/global PAGE_DESC_VERSION         5)   ;; the first page header version that carries descriptor columns
     (wasm/global TALLY_CPERM              -1)   ;; the count all ones: permanent, never freed here
     (wasm/global TALLY_CDEAD              -2)   ;; claimed by a flush (being freed): a hold of it is refused
     (wasm/global TALLY_CMAX               -3)   ;; the last count a hold raises by one; the next hold makes it permanent
     (wasm/global TALLY_F_PUB               2)   ;; bit 1: a holder took it — its edges are held
     (wasm/global TALLY_F_QUEUED            4)   ;; bit 2: an entry for it is on the zero queue (it is parked)
     (wasm/global TALLY_F_LOGGED            8)   ;; bit 3: an open log notes it
     (wasm/global TALLY_F_LOGHELD          16)   ;; bit 4: the noting log's keeping is one of its holders
     (wasm/global TALLY_F_KEPT             32)   ;; bit 5: the run's scope holds it
     (wasm/global TALLY_F_SIDE             64)   ;; bit 6: it has a side row (the SIDE column)
     (wasm/global TALLY_F_LEAF            128)   ;; bit 7: held as a leaf (its words are never read as edges)
     (wasm/global TALLY_F_TAKEN           256)   ;; bit 8: taken back while its entry was queued (the entry's epoch is old)
     (wasm/global TALLY_F_PENDED         1024)   ;; bit 10 (D59): the block's one live zero entry is on the pending stack, not the queue — QUEUED stays set beside it; the entry is claimed by the drain whose atomic AND takes this bit
     (wasm/global TALLY_F_RULEHELD        512)   ;; bit 9: a store under the uncounted store rule holds it (arm (C)'s record; tally_drop_ruled claims it)
     (wasm/global TALLY_F_ALL            6142)   ;; bits 1-10 and 12: every flag a free forgets (bit 0 is class 15's lock, never the tally's)
     (wasm/global TALLY_F_TRANSIENT     4096)   ;; bit 12: a transient's own block (THE TRANSIENT OWNER PROTOCOL, below tally_count)
     (wasm/global TALLY_PERM        2147483647)
     (wasm/global TALLY_ZQ_CAP          131070)   ;; [off][epoch] entries in the 1-MB queue region
     (wasm/global TALLY_LOCK_BIT   -2147483648)
     (wasm/global TALLY_LOW31       2147483647)
     (wasm/global TALLY_SPIN          16777216)
     (wasm/global TALLY_LEAF_FLAG  -2147483648)   ;; bit 31 of a queue / worklist entry: hold as a leaf
     (wasm/global TALLY_CHUNK_CLASS         14)   ;; a worklist / log chunk: one 10,240-B block
     (wasm/global TALLY_CHUNK_CAP         2556)   ;; (10,240 - 16) / 4 entries
     (wasm/global TALLY_CHUNK_FIRST_CLASS    5)   ;; L24 K3: a log's or a worklist's FIRST chunk is 128 B ((128 - 16) / 4 = 28 entries); the chain grows in TALLY_CHUNK_CLASS. A chunk's capacity is its own word +12
     (wasm/global TALLY_RTYP_TAG    1887007858)   ;; 'rtyp': a record's type box (program_runtime.vs), its type @+24
     (wasm/global TALLY_LOCS_TAG    1280263763)   ;; 'LOCS': the source-location state (program_runtime.vs $loc_build), its field atoms @+16 +32..+52
     (wasm/global TALLY_FORM_MARK   1297239878)   ;; 'FORM' @+4 of every FORM block (program_runtime.vs mkblk and the FORM makers)
     (wasm/global TALLY_TK_VAR       544366966)   ;; 'var ': a var (program_runtime.vs var_mk) — interned for the run
     (wasm/global TALLY_TK_NSP       544240494)   ;; 'nsp ': a namespace — interned for the run
     ;; THE MODULE BUFFER's kinds (program_runtime.vs $wbnew, THE WRITE BUFFER): the record, its chunk table, a chunk, the
     ;; int-keyed dict and set reps
     (wasm/global TALLY_TK_WBUF     1463964998)   ;; 'WBUF' · 54 @16 · slots @24: 0 or a slab offset (slot 0 the chunk table)
     (wasm/global TALLY_TK_WBCT     1463960404)   ;; 'WBCT' · cap @16 · chunk offsets @24 (0 unminted)
     (wasm/global TALLY_TK_WBCH     1463960392)   ;; 'WBCH' · 8192 @16 · bytes @24
     (wasm/global TALLY_TK_WBMP     1463962960)   ;; 'WBMP' · cap @16 · n @24 · int-keyed pairs
     (wasm/global TALLY_TK_WBST     1463964500)   ;; 'WBST' · cap @16 · n @24 · int elements
     ;; runtime.wasm's reader shapes (runtime.vs RT_CURSOR_CID / RT_EOF_SENTINEL_CID / RT_SKIP_SENTINEL_CID / RT_SPLICE_CID,
     ;; copied: that module sits above the kernel) — Unit E
     (wasm/global TALLY_CURSOR_CID_LO :- :i64 7812738666512280684N)   ;; 0x6C…: a reader CURSOR [pos line col input@+28]
     (wasm/global TALLY_CURSOR_CID_HI :- :i64 7885078839350357357N)
     (wasm/global TALLY_EOF_CID_LO    :- :i64 6799976246779207262N)   ;; the EOF sentinel
     (wasm/global TALLY_EOF_CID_HI    :- :i64 6872316419617283935N)
     (wasm/global TALLY_SKIP_CID_LO   :- :i64 6655295901103053916N)   ;; the SKIP sentinel
     (wasm/global TALLY_SKIP_CID_HI   :- :i64 6727636073941130589N)
     (wasm/global TALLY_SPLICE_CID_LO :- :i64 6582955728264977243N)   ;; a SPLICE wrap [form@+16]
     (wasm/global TALLY_SPLICE_CID_HI :- :i64 6510615555426900570N)
     ;; THE BINARY VALUE (program_runtime.vs bin_new, docs/binary-native.md §2): STRING_LEAF's layout under its own type-CID
     ;; — LO 0xC1C2C3C462797465 (its low i32 the typekey 'byte'), HI 0xC8C8C8C8C8C8C8C8 — a count @16 and the bytes @24, no
     ;; reference. A leaf, freeable as a string leaf is (tl_freeable, tl_edges). MEASURED before (2026-12-05, a unit loop of
     ;; vs.base.wire encode / decode): every binary a unit made was refused by tl_freeable and, once held, noted as an
     ;; unknown kind (tl_unknown_note) — 29,102 binaries and ~2.5 regions a turn kept for the run, never reused
     (wasm/global TALLY_BIN_CID_LO :- :i64 -4484807030674459547N)   ;; 0xC1C2C3C462797465
     ;; THE EXACT NUMBERS (numtower.vs nt_lit): a BIGINT 'bign', a RATIO 'rato', a BIGDEC 'bdec' — the typekey @+0, a count
     ;; @16, the canonical digits @24, no reference: leaves, freeable as a string leaf is. Read by the typekey word ALONE:
     ;; nt_lit writes +0 and +16 and leaves +4..15 as the block's last owner left them, so the 8-byte CID compare the other
     ;; leaves take cannot name them. MEASURED before (2026-12-05, chat01's recorded Durable Object turns replayed through
     ;; aegis.broker.main/handle, each turn a unit): the claim gate's signature arithmetic left ~85,000 class-5 / class-6
     ;; blocks a committed cas-root, never freed — a second pass of the same turns over an emptied store claimed 43 more
     ;; regions (185 against 142); with these arms the same two passes end at 100 regions, the second adding 1
     (wasm/global TALLY_TK_BIGN 1651074926)   ;; 'bign' (bytes 6e 67 69 62)
     (wasm/global TALLY_TK_RATO 1918989423)   ;; 'rato'
     (wasm/global TALLY_TK_BDEC 1650746723)   ;; 'bdec'
     ;; the BIGF mark "UPA2big " a FLOAT64 box carries @+8 (program_runtime.vs bigfp): its BIGINT block @+24 is an edge
     (wasm/global TALLY_BIGF_CID_HI :- :i64 2334950802285744213N)   ;; 0x2067696232415055
     (wasm/global TALLY_HOLD                 1)
     (wasm/global TALLY_DROP                 2)
     ;; THE SPIKE (U1_DERIVE OFF): a HOLD walk with 22f1b1c132^'s push filter — tl_push_ref / tl_push_leaf test
     ;; (= mode TALLY_HOLD) for T1 item 4's tl_ref_shaped, so this mode takes their tl_is_block arm, the full tl_desc at
     ;; the push; tl_edges tests only (= mode TALLY_DROP) besides, so it walks as HOLD does (an atom's value not pushed).
     ;; Only tl_hold_d_u0 passes it
     (wasm/global TALLY_HOLD_U0              3)
     ;; ── per-instance (per-thread) state ──
     (wasm/global ThreadUnsafe_TALLY_LOG   {:mut :i32} 0)   ;; the innermost open log's newest chunk (an attempt's or a scope's), 0 none
     (wasm/global ThreadUnsafe_TALLY_QUIET {:mut :i32} 0)   ;; > 0: the tally's own blocks are not logged
     (wasm/global ThreadUnsafe_TALLY_SCOPE {:mut :i32} 0)   ;; this thread's innermost MATERIALIZED scope: its FRAME (U5.9 1′; a raw address on the frame stack), 0 none
     (wasm/global ThreadUnsafe_TALLY_DEPTH {:mut :i32} 0)   ;; L24 R6: this thread's open scopes, materialized or not (a handle is its depth)
     (wasm/global ThreadUnsafe_TALLY_SDEPTH {:mut :i32} 0)  ;; the depth of ThreadUnsafe_TALLY_SCOPE (0: the run's)
     ;; THE READ FLOOR (bottom 2, tl_keep_rel): bit k — a value was handed out of a store-ruled slot (a builder's, a
     ;; stream's: pstore's containers) UNCOUNTED while depth min(k, 31) was this thread's innermost open scope, since that
     ;; scope opened. A toss of depth d clears bits d and up (tl_floor_toss); bit 0, the run's, is cleared only at a
     ;; program's top-level form end (tally_floor_reset). Raw bits, never an edge
     (wasm/global ThreadUnsafe_TALLY_RMASK {:mut :i32} 0)
     ;; THE FLOOR CHAIN: this thread's newest floor keep block (0 none) — a keep block (tl_keep_block) whose +8 word is the
     ;; depth whose toss drops it and whose +4 word links the next older block (raw; the same block its slot 0 holds),
     ;; their depths never above a newer one's
     (wasm/global ThreadUnsafe_TALLY_FLR {:mut :i32} 0)
     ;; THE READ FLOOR's gate, this thread's part: 1 on the thread that began the program's run (tally_floor_main, from
     ;; core.vs's run-begin hook — a worker instance never runs it), and the units open on this thread
     (wasm/global ThreadUnsafe_TALLY_MAIN {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TALLY_OWNU {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TALLY_PINS  {:mut :i32} 0)   ;; the writer pins this thread holds (tally_pin_enter / _leave)
     (wasm/global ThreadUnsafe_TALLY_REQG  {:mut :i32} 0)   ;; THE GATE's re-queues a round made (followed by a unit's toss only)
     (wasm/global ThreadUnsafe_TALLY_UNIT  {:mut :i32} 0)   ;; 1 while a depth-1 toss runs its flush (tally_scope_toss)
     (wasm/global ThreadUnsafe_TALLY_REQ   {:mut :i32} 0)   ;; the children a flush round queued (tl_flush_round -> tl_flush_run; before: a 4-B cell allocated and freed per flush run)
     ;; THE TOSS'S FLUSH GATE (1BRC Unit 1, PLANS.md Area 2 Option A): the zeros THIS thread parked (tl_drop_yd's 1 -> 0,
     ;; tally_retire) since its last advancing flush — a raw count in an instance global, never a value, never memory, never
     ;; read by another thread. tl_flush_run (advancing) rewrites it at its exit: 0 when the queue is empty then, 1 when
     ;; entries remain (a pinned reader, the round cap, another thread's), so the next toss retries as every toss did.
     ;; THE SPIKE: kept in both modes of U1_FLUSHGATE — with the gate OFF nothing reads it (tally_scope_toss never asks
     ;; tl_toss_flush_due), so it decides nothing; gating its writes would cost each park a memory load to save a global add
     (wasm/global ThreadUnsafe_TALLY_ZPEND {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TALLY_PEND {:mut :i32} 0)   ;; D59: this thread's pending-zero chain's newest chunk (the tally's own chunk form below): the zeros this thread's enqueues were refused, drained by tl_zp_drain at this thread's next flush and spliced to TALLY_ZP_HEAD_OFF by tally_thread_release — never a value, never read by another thread while it is this thread's
     (wasm/global ThreadUnsafe_TALLY_FLUSHING {:mut :i32} 0)   ;; D11: tl_flush_run's re-entry guard — set for the run's duration, cleared on every exit; a flush entered while it is set TRAPS (the D11 design's invariant: no flush is reachable from inside a swap, a drop, a HAMT op or a free, so a re-entry is a broken invariant announcing itself, never a state to serve)
     ;; U5.9 1′, THE SCOPE FRAME (D0-10, 2026-10-30; D7-32 G2, the inline keep): a materialized scope is a 20-B frame
     ;; [keep @+0][parent @+4][depth @+8][marker @+12][inline @+16] on this thread's frame stack — raw words only: no
     ;; frame word owns a count or is read as an edge, and no value names a frame. The keep word @+0 is 0 (nothing kept),
     ;; KEEP_INLINE -1 (ONE value kept inline at @+16 — the D7-32 lazy keep: no class-5 block until a SECOND distinct
     ;; value), or a counted keep-block pointer. The frames live in tally-owned segments (tl_alloc class 14: never
     ;; logged, never counted) [prev @+0][next @+4][spare][spare][frames…], thrown away by tally_thread_release
     (wasm/global ThreadUnsafe_TALLY_SSEG  {:mut :i32} 0)   ;; the frame segment holding the next free frame (0: none yet)
     (wasm/global ThreadUnsafe_TALLY_SSP   {:mut :i32} 0)   ;; the next free frame's address in it
     (wasm/global TALLY_FRAME_SEG_CLASS    14)              ;; a frame segment: one 10,240-B block, (10,240 - 16) / 20 = 511 frames (the 20-B U5.9 1′ frame with its inline keep word)
     (wasm/global TALLY_KEEP_INLINE       -1)              ;; D7-32: the frame keep word's INLINE sentinel — the scope keeps exactly one value, stored at frame +16 (no class-5 block until a second distinct value)
     ;; U5.9 4′, THE CHUNK STACK (the judges' six conditions, receipt 3 of the U5.9 lane): EMPTY worklist and flush-todo
     ;; chunks, staged only by the code that drained them to n = 0, taken by worklist / todo makers, each taken one given
     ;; back before the tally call that took it returns. 1BRC Unit 1 (PLANS.md Area 2 Option D (1)): LOG chunks too — taken
     ;; by tl_chunk (a log's chunk lives as long as its log, across calls, as its allocation did), given back ONLY by
     ;; tally_log_close's read loop after the chunk's last entry and its older word were read and every entry's LOGGED
     ;; taken (never on the WON splice, whose chunks become the enclosing log's). A given-back log chunk's n and entries are
     ;; stale raw words, named by no value and read by nothing: the take writes all four header words before any read and
     ;; reads entries only below the new n (rule 12's four conditions, the U5.9 4′ precedent). THE SPIKE: under VS_U1_OFF=logstage
     ;; (U1_LOGSTAGE in U1_OFF, fixed for the run) no log chunk is taken or given — tl_chunk allocates, tally_log_close frees,
     ;; the pre-Unit-1 contract ("never a log's") exactly — and the stages hold worklist / todo chunks only. One stage per chunk capacity (68: a
     ;; worklist's first, class 6; 28: a todo's first, class 5; 2556: a class-14 growth chunk), each a class-5 block
     ;; [n][entries × 31] of raw chunk offsets — this thread's own backing, named by no value, thrown away by
     ;; tally_thread_release. A take writes every header word (tl_chunk_first / tl_wchunk); nothing is zeroed
     (wasm/global ThreadUnsafe_TALLY_CSTK5  {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TALLY_CSTK6  {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TALLY_CSTK14 {:mut :i32} 0)
     (wasm/global TALLY_CSTK_CAP           31)              ;; (128 - 4) / 4 staged chunks per stage
     (wasm/global TALLY_TK_VEC_FORM 1986356000)   ;; 'vec ': a FORM block of slots (count @+16, slots @+24)
     (wasm/global TALLY_KEEP_FIRST_CLASS     5)   ;; L24 K3: a scope's FIRST keep block is 128 B ((128 - 24) / 4 = 26 slots — a form keeps its value); a full one chains a class-14 block. A keep block's capacity is its own word +20
     (wasm/global TALLY_KEEP_FIRST_CAP      26)   ;; that first block's capacity word (+20); any other capacity is a CHAINED block, whose slot 0 is the block it replaced (tally_scope_close's detach never takes it)
     (wasm/global ThreadUnsafe_TALLY_TRACE {:mut :i32} 0)   ;; OBSERVATION ONLY: a caller's [cap][n][off…] buffer, 0 none

     ;; THE FREE TRACE (observation only, off by default: one global load a free). The rigs name exactly which blocks the
     ;; tally freed — a freed block may be handed out again at once (the allocator's own class-14 free-list storage
     ;; takes one in the first flush that frees a 32-way node), so "free now" is no witness. n counts past cap.
     (wasm/defn tally_trace {:export true} [buf]
       (wasm/global-set ThreadUnsafe_TALLY_TRACE buf)
       1)

     (wasm/defn- tl_trace_note {:return :none} [b]
       (wasm/let [buf :- :i32 (wasm/global-get ThreadUnsafe_TALLY_TRACE)
               n :- :i32 0]
         (wasm/when (wasm/zero? buf) (wasm/return))
         (wasm/set! n (wasm/i32-load (wasm/+ buf 4) :memory data))
         (wasm/when (wasm/<u n (wasm/i32-load buf :memory data))
           (wasm/i32-store (wasm/+ (wasm/+ buf 8) (wasm/shl n 2)) b :memory data))
         (wasm/i32-store (wasm/+ buf 4) (wasm/+ n 1) :memory data)))

     (wasm/defn- tl_cnt {:return :none} [cell d]
       (wasm/drop (wasm/atomic-rmw-add :i32 cell d)))

     ;; an ARMED counter (T1 item 7): counted only while TALLY_STATS_ARM_OFF is set. A plain load of a word only a setup
     ;; writes (a rig's tally_stats_arm, a host before _start, boot's VS_TALLY_STATS): a racy read drops or adds one observation, never a count, flag, epoch or free decision
     (wasm/defn- tl_cnt_a {:return :none} [cell d]
       (wasm/when (wasm/i32-load (wasm/global-get TALLY_STATS_ARM_OFF) :memory data)
         (wasm/drop (wasm/atomic-rmw-add :i32 cell d))))

     ;; THE SPIKE (U1_DERIVE, header-map.vs 972): an armed counter at a site that is no switched operation's body (the
     ;; flush round's FLUSHES, tl_forget's FORGOT, tally_atom_new's PUBLISHED, tl_free_private's FREED) — counted while
     ;; armed, as tl_cnt_a, OR while derive is OFF (22f1b1c132^'s tl_cnt: always). ON (the default) pays one plain load of
     ;; the boot-written mode line over tl_cnt_a; the switched bodies (tl_hold_one_d_u0, tl_drop_y_u0, tl_drop_yd_u0,
     ;; tally_retire's OFF tail) call tl_cnt directly and their ON twins keep tl_cnt_a unchanged
     (wasm/defn- tl_cnt_ad {:return :none} [cell d]
       (wasm/when (wasm/bit-or (wasm/i32-load (wasm/global-get TALLY_STATS_ARM_OFF) :memory data)
                               (wasm/bit-and (wasm/i32-load (wasm/global-get U1_OFF) :memory data) (wasm/global-get U1_DERIVE)))
         (wasm/drop (wasm/atomic-rmw-add :i32 cell d))))

     ;; arm (on != 0) or disarm the observation-only counters (tl_cnt_a); a test-time act, before the first stats read.
     ;; A program arms them without this export: boot.vs's switch VS_TALLY_STATS=1, or vs-mesh's VS_MESH_TALLY_STATS=1
     (wasm/defn tally_stats_arm {:export true} [on]
       (wasm/atomic-store :i32 (wasm/global-get TALLY_STATS_ARM_OFF) (wasm/select 1 0 (wasm/not= on 0)))
       1)

     ;; a block the tally's own structures use: never noted by an open log
     (wasm/defn- tl_alloc [cls]
       (wasm/let [b :- :i32 0]
         (wasm/global-set ThreadUnsafe_TALLY_QUIET (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_QUIET) 1))
         (wasm/set! b (alloc_block cls))
         (wasm/global-set ThreadUnsafe_TALLY_QUIET (wasm/- (wasm/global-get ThreadUnsafe_TALLY_QUIET) 1))
         b))

     ;; ── THE DESCRIPTOR of block v: its address, or 0 when v is no block the tally manages. A bitmap class: arithmetic
     ;; on the page header (alloc.vs: the columns end at DATA_OFF; descriptor i is block i's), v a block's first byte on a
     ;; page of version 5 or later — never a scan. Class 15: its coalescing table's ALLOCATED descriptor at v's exact data
     ;; offset (that table's own lookup). An offset past the header, 4-aligned, inside the memory, on an allocator page,
     ;; not of a foreign region (another domain's: never counted here) — tl_is_block's old guards, kept in its order ──
     ;; THE DESCRIPTOR, ONCE (linear-runs troubleshoot, 2026-10-28): the same guards in the same order, but the region, the
     ;; page and the header fields are computed here, inline — before, each touch of a block paid rt_mem_end, rt_block_page,
     ;; region_foreign_p (→ region_in_foreign_run, a second region base), page_of (a third, and its own magic read) and five
     ;; read_* accessor calls: ~14 calls per tl_desc, and tl_col paid page_of + two accessors again for every field.
     ;; MEASURED (wasmtime guest profile of parts.vs / variants2.vs, 2026-10-28 ~19:50 ET): a form's scope close was
     ;; 45–63 % of every row and tl_desc + tl_col + their page helpers ~35 % of it; the 4-op accessors alone 20 % of all
     ;; samples. Cranelift folds the immutable globals (page_of's divides are masks, measured on its CLIF), so the cost was
     ;; the calls, not the arithmetic; wasmtime inlines nothing by default (`-C inlining=y` took 33 % off every row).
     ;; A page's region base is a mask (REGION_SIZE and HEADER_SIZE are powers of two); a sub-page (64 KB, 256 KB, 1 MB) is
     ;; the region's PHV2_PAGE_SIZE word, a mask again (page_of's rule); the foreign test is region_foreign_p's, inline, on
     ;; the magic word this function already read. No field moves, no header byte changes: the descriptor address is the
     ;; same address, reached with one call (region_in_foreign_run, the record read) instead of fourteen.
     (wasm/defn- tl_desc [v]
       (wasm/let [page :- :i32 0
               cls :- :i32 0
               bs :- :i32 0
               n :- :i32 0
               doff :- :i32 0
               rel :- :i32 0
               idx :- :i32 0
               dt :- :i32 0
               region :- :i32 0
               mend :- :i32 0
               s :- :i32 0
               mg :- :i64 0]
         ;; THE DESCRIPTOR MEMO (P, 2026-12-09; tl_dm_fill below the module's last splice): this thread's last eight (four
         ;; until 2026-12-18, EIGHT PAGES below)
         ;; bitmap-class pages, each as its block span [lo, lo + len), its block size, the size's reciprocal and its STATUS
         ;; column. A v inside a span answers from it with no guard, no header read and no call — (S2) below is why: every
         ;; guard this function reads, and every header word, never moves for a page it accepted, so any v of that page's
         ;; span gets the same answer the guards would give. Only the v-specific tests remain: v a block's first byte
         ;; (idx * bs = rel), the span's own bound (rel <u len), and v + 32 inside the memory (the fill takes only a span
         ;; whose end + 32 is inside it; memory only grows). An empty entry has len 0 and never answers. MEASURED before
         ;; (pair 220fc409133a1236, perf annotate of /dev/shm/p-prof/Gsm.data, stored-map2): this function was 12.95 % of
         ;; the loop's samples by itself, most of them its guard chain's ten loads, two calls and keystream tests; its
         ;; divide 9 % of it.
         (wasm/block m
           (wasm/set! rel (wasm/- v (wasm/global-get ThreadUnsafe_TDM_LO0)))
           (wasm/when (wasm/<u rel (wasm/global-get ThreadUnsafe_TDM_LEN0))
             (wasm/set! bs (wasm/global-get ThreadUnsafe_TDM_BS0))
             (wasm/set! mg (wasm/global-get ThreadUnsafe_TDM_MG0))
             (wasm/set! dt (wasm/global-get ThreadUnsafe_TDM_COL0))
             (wasm/br m))
           (wasm/set! rel (wasm/- v (wasm/global-get ThreadUnsafe_TDM_LO1)))
           (wasm/when (wasm/<u rel (wasm/global-get ThreadUnsafe_TDM_LEN1))
             (wasm/set! bs (wasm/global-get ThreadUnsafe_TDM_BS1))
             (wasm/set! mg (wasm/global-get ThreadUnsafe_TDM_MG1))
             (wasm/set! dt (wasm/global-get ThreadUnsafe_TDM_COL1))
             (wasm/br m))
           (wasm/set! rel (wasm/- v (wasm/global-get ThreadUnsafe_TDM_LO2)))
           (wasm/when (wasm/<u rel (wasm/global-get ThreadUnsafe_TDM_LEN2))
             (wasm/set! bs (wasm/global-get ThreadUnsafe_TDM_BS2))
             (wasm/set! mg (wasm/global-get ThreadUnsafe_TDM_MG2))
             (wasm/set! dt (wasm/global-get ThreadUnsafe_TDM_COL2))
             (wasm/br m))
           (wasm/set! rel (wasm/- v (wasm/global-get ThreadUnsafe_TDM_LO3)))
           (wasm/when (wasm/<u rel (wasm/global-get ThreadUnsafe_TDM_LEN3))
             (wasm/set! bs (wasm/global-get ThreadUnsafe_TDM_BS3))
             (wasm/set! mg (wasm/global-get ThreadUnsafe_TDM_MG3))
             (wasm/set! dt (wasm/global-get ThreadUnsafe_TDM_COL3))
             (wasm/br m))
           ;; EIGHT PAGES (2026-12-18; memo-body-2 at this file's end): entries 4-7, the same test on four more spans.
           ;; MEASURED before (pair 84d843e7bb4b9a9b, callgrind of the scoreboard's map-assoc, 400,000 assocs): an
           ;; assoc! asks for 15.5 descriptors on more than four pages — the fresh box's, the transient root's, each
           ;; node's on the key's path, the tally's chunks' — and the four-entry round robin sent 5.4 of them down the
           ;; guard chain (tl_desc 1,200 of an assoc!'s 9,756 instructions by itself, region_in_foreign_run under it)
           (wasm/set! rel (wasm/- v (wasm/global-get ThreadUnsafe_TDM_LO4)))
           (wasm/when (wasm/<u rel (wasm/global-get ThreadUnsafe_TDM_LEN4))
             (wasm/set! bs (wasm/global-get ThreadUnsafe_TDM_BS4))
             (wasm/set! mg (wasm/global-get ThreadUnsafe_TDM_MG4))
             (wasm/set! dt (wasm/global-get ThreadUnsafe_TDM_COL4))
             (wasm/br m))
           (wasm/set! rel (wasm/- v (wasm/global-get ThreadUnsafe_TDM_LO5)))
           (wasm/when (wasm/<u rel (wasm/global-get ThreadUnsafe_TDM_LEN5))
             (wasm/set! bs (wasm/global-get ThreadUnsafe_TDM_BS5))
             (wasm/set! mg (wasm/global-get ThreadUnsafe_TDM_MG5))
             (wasm/set! dt (wasm/global-get ThreadUnsafe_TDM_COL5))
             (wasm/br m))
           (wasm/set! rel (wasm/- v (wasm/global-get ThreadUnsafe_TDM_LO6)))
           (wasm/when (wasm/<u rel (wasm/global-get ThreadUnsafe_TDM_LEN6))
             (wasm/set! bs (wasm/global-get ThreadUnsafe_TDM_BS6))
             (wasm/set! mg (wasm/global-get ThreadUnsafe_TDM_MG6))
             (wasm/set! dt (wasm/global-get ThreadUnsafe_TDM_COL6))
             (wasm/br m))
           (wasm/set! rel (wasm/- v (wasm/global-get ThreadUnsafe_TDM_LO7)))
           (wasm/when (wasm/<u rel (wasm/global-get ThreadUnsafe_TDM_LEN7))
             (wasm/set! bs (wasm/global-get ThreadUnsafe_TDM_BS7))
             (wasm/set! mg (wasm/global-get ThreadUnsafe_TDM_MG7))
             (wasm/set! dt (wasm/global-get ThreadUnsafe_TDM_COL7))
             (wasm/br m)))
         (wasm/when bs                                   ;; a hit: bs >= 4 (a miss leaves the let's 0)
           ;; idx = floor(rel / bs) exactly: mg = ceil(2^38 / bs), and rel < 2^20 (the fill's bound) keeps the error under
           ;; 2^-18 < 1 / bs (bs <= 10,240 < 2^14): never across an integer. rel * mg < 2^20 * 2^36
           (wasm/set! idx (wasm/i32-wrap-i64 (wasm/shr-u (wasm/* (wasm/i64-extend-i32-u rel) mg) 38)))
           (wasm/when (wasm/not= (wasm/* idx bs) rel) (wasm/return 0))   ;; inside a block, not its first byte
           (wasm/return (wasm/+ dt (wasm/shl idx 2))))
         ;; THE CLASS-15 MEMO (P, 2026-12-09; c15-memo-body at this file's end): this thread's last class-15 answer — the
         ;; block v, its STATUS entry d, its DATA_OFFSET entry and v's offset in the page's data. A v equal to it answers
         ;; d when d still says ALLOCATED and its DATA_OFFSET still names v: exactly the arm's answer below, which is the
         ;; first descriptor not ZEROED_UNUSED whose DATA_OFFSET is v's, when that one is ALLOCATED — and a page holds at
         ;; most one such descriptor (alloc.vs: an allocation turns a FREE descriptor ALLOCATED at its own offset and
         ;; gives the remainder a ZEROED_UNUSED slot at another; a merge turns the absorbed descriptor ZEROED_UNUSED). A
         ;; descriptor reused for another block, or v freed, fails one of the two reads and takes the arm. The guards
         ;; before the arm never move for a page they accepted (S2's argument is the page's, not the descriptor's). The
         ;; empty memo (all 0) never answers: d and its offset entry are one word, which cannot read both 1 and 0.
         ;; MEASURED before (pair 220fc409133a1236, perf --call-graph dwarf of the scoreboard, /dev/shm/p-prof/Gsd.data):
         ;; vec-conj's every push looks up its growing data block (class 15 past 10,240 B) — tl_desc 22 % of the row,
         ;; find_desc_by_data_off, desc_load, desc_addr and desc_col_width under it.
         (wasm/when (wasm/= v (wasm/global-get ThreadUnsafe_TDC_V))
           (wasm/when (wasm/= (wasm/i32-load (wasm/global-get ThreadUnsafe_TDC_D) :memory data) (wasm/global-get STATUS_ALLOCATED))
             (wasm/when (wasm/= (wasm/i32-load (wasm/global-get ThreadUnsafe_TDC_O) :memory data) (wasm/global-get ThreadUnsafe_TDC_R))
               (wasm/return (wasm/global-get ThreadUnsafe_TDC_D)))))
         (wasm/when (wasm/<u v (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         (wasm/when (wasm/bit-and v 3) (wasm/return 0))
         ;; v + 32 must lie inside the memory, compared without wrapping: a raw negative word (0xfff10000) wraps v + 32 to a
         ;; small number, and the page read below faulted on it (MEASURED, chain-p3e gen-1: 2,662 of 2,687 windows)
         (wasm/set! mend (wasm/shl (wasm/memory-size) 16))
         (wasm/when (wasm/>u v (wasm/- mend 32)) (wasm/return 0))
         ;; the region base (rt_block_page / page_of / _eve_region_base's formula, a mask) and its magic word, read once
         (wasm/set! region (wasm/+ (wasm/global-get HEADER_SIZE)
                                   (wasm/bit-and (wasm/- v (wasm/global-get HEADER_SIZE))
                                                 (wasm/- 0 (wasm/global-get REGION_SIZE)))))
         (wasm/when (wasm/not= (wasm/i32-load region :memory data) (wasm/global-get PAGE_MAGIC)) (wasm/return 0))
         ;; region_foreign_p, inline: a region of a foreign run (the record), or a PAGE region owned by the foreign owner
         ;; (its other two arms, EVCT and FRGN, cannot apply: the magic is PAGE here); its memory bound kept as it was
         (wasm/when (region_in_foreign_run v) (wasm/return 0))
         (wasm/when (wasm/<=u (wasm/+ region 48) mend)
           (wasm/when (wasm/= (wasm/atomic-load :i32 (wasm/+ region (wasm/global-get PHV2_OWNER))) 2147483646)
             (wasm/return 0)))
         ;; page_of, inline: one of the three sub-page sizes addresses the sub-page by its own header
         (wasm/set! s (wasm/i32-load (wasm/+ region (wasm/global-get PHV2_PAGE_SIZE)) :memory data))
         (wasm/set! page region)
         (wasm/when (wasm/bit-or (wasm/= s 65536) (wasm/bit-or (wasm/= s 262144) (wasm/= s 1048576)))
           (wasm/set! page (wasm/+ region (wasm/bit-and (wasm/- v region) (wasm/- 0 s))))
           (wasm/when (wasm/not= page region)
             (wasm/when (wasm/not= (wasm/i32-load page :memory data) (wasm/global-get PAGE_MAGIC)) (wasm/return 0))))
         (wasm/set! cls (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_CLASS_IDX)) :memory data))
         (wasm/set! doff (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_DATA_OFF)) :memory data))
         (wasm/when (wasm/= cls (wasm/global-get OVERFLOW_CLASS))
           (wasm/when (wasm/<u v (wasm/+ page doff)) (wasm/return 0))
           (wasm/set! dt (wasm/+ page (read_bm_off page)))
           (wasm/set! idx (find_desc_by_data_off dt (read_total_blocks page) (wasm/- v (wasm/+ page doff))))
           (wasm/when (wasm/< idx 0) (wasm/return 0))
           (wasm/when (wasm/not= (desc_load dt (read_total_blocks page) idx (wasm/global-get DESC_STATUS)) (wasm/global-get STATUS_ALLOCATED))
             (wasm/return 0))
           ;; THE CLASS-15 MEMO's fill (above): this answer, its offset entry and v's offset
           (wasm/global-set ThreadUnsafe_TDC_V v)
           (wasm/global-set ThreadUnsafe_TDC_D (desc_addr dt (read_total_blocks page) idx (wasm/global-get DESC_STATUS)))
           (wasm/global-set ThreadUnsafe_TDC_O (desc_addr dt (read_total_blocks page) idx (wasm/global-get DESC_DATA_OFFSET)))
           (wasm/global-set ThreadUnsafe_TDC_R (wasm/- v (wasm/+ page doff)))
           (wasm/return (desc_addr dt (read_total_blocks page) idx (wasm/global-get DESC_STATUS))))
         (wasm/when (wasm/<u (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_VERSION)) :memory data)
                             (wasm/global-get PAGE_DESC_VERSION))
           (wasm/return 0))                                                   ;; a page with no descriptor table
         (wasm/set! bs (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_BLOCK_SIZE)) :memory data))
         (wasm/set! n (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_TOTAL_BLOCKS)) :memory data))
         (wasm/set! rel (wasm/- v (wasm/+ page doff)))
         (wasm/when (wasm/>=u rel (wasm/* n bs)) (wasm/return 0))             ;; before the blocks (wraps) or past the last
         ;; THE DESCRIPTOR MEMO's fill: v is in this page's span and no entry held it, so no entry holds the page
         (tl_dm_fill (wasm/+ page doff) (wasm/* n bs) bs mend
                     (wasm/- (wasm/+ page doff)
                             (wasm/bit-and (wasm/+ (wasm/* n (wasm/global-get DESC_COL_BYTES_BM)) 15) -16)))
         ;; inside a block, not its first byte → 0. Block classes 0–5 (4 … 128 bytes) are powers of two: their index is a
         ;; shift, their alignment a mask — the native engine's divide was 7–11 % of a lookup row's scope close (MEASURED
         ;; 2026-12-09, perf on the lk3 kw-lookup probe). bs = 0 never reaches here: rel >=u 0 returned above.
         (wasm/if (wasm/zero? (wasm/bit-and bs (wasm/- bs 1)))
           (wasm/do
             (wasm/when (wasm/bit-and rel (wasm/- bs 1)) (wasm/return 0))
             (wasm/set! idx (wasm/shr-u rel (wasm/i32-ctz bs))))
           (wasm/do
             (wasm/set! idx (wasm/div-u rel bs))
             (wasm/when (wasm/not= (wasm/* idx bs) rel) (wasm/return 0))))
         ;; the STATUS column's entry for idx: the columns end at DATA_OFF, the STATUS column first (desc_bytes_for, inline)
         (wasm/+ (wasm/- (wasm/+ page doff)
                         (wasm/bit-and (wasm/+ (wasm/* n (wasm/global-get DESC_COL_BYTES_BM)) 15) -16))
                 (wasm/* idx 4))))

     ;; ── THE DESCRIPTOR'S STABILITY (levers T3 / T6, 2026-12-03): what lets an operation derive a block's descriptor ONCE
     ;; and use it for every later step of the same operation, instead of calling tl_desc again at each entry point.
     ;;   (S1) Any block, while the operation holds it (a holder's count, a claim, a log entry it took, the caller's pin):
     ;;        tl_desc reads nothing the operation's own steps write. Its inputs are the page's header words (written once,
     ;;        at mint: alloc.vs page_init / the class-15 mint — the T1 note at tl_dn_pg below), the region's magic, owner
     ;;        and foreign record (see S2), and, on class 15 only, the descriptor's STATUS (ALLOCATED until the block's
     ;;        free). This is the rule T1 already uses: tl_hold_one_d takes tally_hold's d, and tally_scope_close keeps its
     ;;        vd across its own toss.
     ;;   (S2) A bitmap-class block, ALWAYS, even across another thread's free of it: once tl_desc(v) = d != 0, tl_desc(v)
     ;;        answers d for the slab's life. On a bitmap class descriptor i is block i's for the page's life (header note,
     ;;        line 23: they never split or merge) and tl_desc's bitmap arm never reads the descriptor itself. The guards it
     ;;        does read never move for a page it accepted: memory only grows; a page alloc.vs minted is never evicted
     ;;        (eve.vs eve_region_evict refuses any owner but PT_ADOPTED_OWNER — its own note: "a page of this slab's own
     ;;        allocator is never evicted here"), never released (region_free_push's three callers push an EH1 region,
     ;;        a refused claim and an evicted adopted region), never recorded foreign (region_foreign_mark's callers —
     ;;        eve.vs _pt_refuse, eve_core.vs ec_mm_reserve, program_runtime.vs mm_reserve and pscr_claim_run — mark only
     ;;        regions they just claimed), and never stamped PT_ADOPTED_OWNER (eve.vs _pt_own_region and _bp_make stamp
     ;;        only a registered adoption's region or a fresh block page, both refused by tl_desc's owner test).
     ;;   Class 15 has no (S2): a freed class-15 descriptor is merged or split away (alloc.vs coalesce_adjacent) and may
     ;;   name another block, so a d kept past a point where another thread could free the block is re-derived there.

     ;; ── tl_page_of_desc(d) — the page whose header band holds descriptor d (tl_desc's answer: a bitmap class's STATUS
     ;; column entry, or a class-15 table entry, both inside the page's header, so the page is the mask page_of takes for
     ;; any offset in it: the region, then the sub-page the region's PHV2_PAGE_SIZE word names). No magic read: d is a
     ;; descriptor this file computed. Two loads, no call — where tl_col paid page_of and two accessors per field ──
     (wasm/defn- tl_page_of_desc [d]
       (wasm/let [region :- :i32 (wasm/+ (wasm/global-get HEADER_SIZE)
                                         (wasm/bit-and (wasm/- d (wasm/global-get HEADER_SIZE))
                                                       (wasm/- 0 (wasm/global-get REGION_SIZE))))
               s :- :i32 0]
         (wasm/set! s (wasm/i32-load (wasm/+ region (wasm/global-get PHV2_PAGE_SIZE)) :memory data))
         (wasm/when (wasm/bit-or (wasm/= s 65536) (wasm/bit-or (wasm/= s 262144) (wasm/= s 1048576)))
           (wasm/return (wasm/+ region (wasm/bit-and (wasm/- d region) (wasm/- 0 s)))))
         region))

     ;; ── tl_col(d, col) — the address of descriptor d's field in column col. d is tl_desc's answer: the
     ;; STATUS-column entry's address. A bitmap class: every column is 4 B wide and STATUS is column 0, so the
     ;; field sits at d + N * 4 * col. Class 15: the columns are alloc.vs's (STATUS 4, GEOM 8, COUNT 4, FLAGS 4,
     ;; BIRTH 8, EPOCH 4); the entry index comes back out of d (the STATUS entry is at table base + idx * 4) ──
     ;; P, 2026-12-09: tl_page_of_desc written out (the same mask and the same PHV2_PAGE_SIZE load) — every tl_word,
     ;; tl_set_flag, tl_take_flag and tl_count_word paid it as a third call (tl_log_note's tl_set_flag on every allocation:
     ;; 2.74 % of stored-map2's loop on pair 220fc409133a1236, /dev/shm/p-prof/Gsm.data)
     (wasm/defn- tl_col [d col]
       (wasm/let [page :- :i32 0
               n :- :i32 0
               base :- :i32 0
               idx :- :i32 0]
         (wasm/set! page (wasm/+ (wasm/global-get HEADER_SIZE)
                                 (wasm/bit-and (wasm/- d (wasm/global-get HEADER_SIZE)) (wasm/- 0 (wasm/global-get REGION_SIZE)))))
         (wasm/set! n (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_PAGE_SIZE)) :memory data))
         (wasm/when (wasm/bit-or (wasm/= n 65536) (wasm/bit-or (wasm/= n 262144) (wasm/= n 1048576)))
           (wasm/set! page (wasm/+ page (wasm/bit-and (wasm/- d page) (wasm/- 0 n)))))
         (wasm/set! n (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_TOTAL_BLOCKS)) :memory data))
         (wasm/if (wasm/= (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_CLASS_IDX)) :memory data)
                          (wasm/global-get OVERFLOW_CLASS))
           (wasm/do
             (wasm/set! base (wasm/+ page (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_BM_OFF)) :memory data)))
             (wasm/set! idx (wasm/div-u (wasm/- d base) 4))
             (wasm/+ base (wasm/+ (wasm/* n (tl_col_prefix15 col))
                                  (wasm/+ (wasm/* idx (tl_col_width15 col)) (tl_col_sub15 col)))))
           (wasm/+ d (wasm/* (wasm/* n 4) col)))))

     ;; the class-15 column geometry of a tally column: per-entry prefix bytes, entry width, sub-offset
     ;; (STATUS 0/4/0, COUNT 12/4/0, FLAGS 16/4/0, SIDE = the GEOM capacity word 4/8/4, EPOCH 28/4/0)
     (wasm/defn- tl_col_prefix15 [col]
       (wasm/if (wasm/= col (wasm/global-get TL_COL_COUNT)) 12
         (wasm/if (wasm/= col (wasm/global-get TL_COL_FLAGS)) 16
           (wasm/if (wasm/= col (wasm/global-get TL_COL_SIDE)) 4
             (wasm/if (wasm/= col (wasm/global-get TL_COL_EPOCH)) 28
               0)))))

     (wasm/defn- tl_col_width15 [col]
       (wasm/if (wasm/= col (wasm/global-get TL_COL_SIDE)) 8 4))

     (wasm/defn- tl_col_sub15 [col]
       (wasm/if (wasm/= col (wasm/global-get TL_COL_SIDE)) 4 0))

     ;; ── tl_col with the page geometry in hand (the flush computes it once per entry: page_of is a divide
     ;; and two header loads, and the row form's per-field cost over (d + const) was zero — the column form
     ;; pays its addressing once per entry, not once per field) ──
     (wasm/defn- tl_col_pg [d page n col]
       (wasm/let [base :- :i32 0
               idx :- :i32 0]
         (wasm/if (wasm/= (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_CLASS_IDX)) :memory data)
                          (wasm/global-get OVERFLOW_CLASS))
           (wasm/do
             (wasm/set! base (wasm/+ page (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_BM_OFF)) :memory data)))
             (wasm/set! idx (wasm/div-u (wasm/- d base) 4))
             (wasm/+ base (wasm/+ (wasm/* n (tl_col_prefix15 col))
                                  (wasm/+ (wasm/* idx (tl_col_width15 col)) (tl_col_sub15 col)))))
           (wasm/+ d (wasm/* (wasm/* n 4) col)))))

     (wasm/defn- tl_word_pg [d page n]
       (wasm/atomic-load :i32 (tl_col_pg d page n (wasm/global-get TL_COL_FLAGS))))

     (wasm/defn- tl_count_word_pg [d page n]
       (wasm/atomic-load :i32 (tl_col_pg d page n (wasm/global-get TL_COL_COUNT))))

     (wasm/defn- tl_ccas_pg [d page n old new]
       (wasm/atomic-rmw-cas :i32 (tl_col_pg d page n (wasm/global-get TL_COL_COUNT)) old new))

     ;; ── DERIVE ONCE (1BRC Unit 1 T1 items 1-2, PLANS.md Area 3): an operation on one block computes its descriptor d once
     ;; (it already did) and now its page's column geometry once too — before, every tl_word / tl_count_word / tl_ccas /
     ;; tl_set_flag / tl_take_flag paid tl_col → tl_page_of_desc and two header loads again (3 page derivations a counted
     ;; hold, 4 a take-back). tl_dn(d) answers the geometry word n: the page's TOTAL_BLOCKS on a bitmap class, -1 on class
     ;; 15. Its inputs never change while the page exists (above: descriptor i is block i's for the page's life;
     ;; TOTAL_BLOCKS and CLASS_IDX are written only at mint, alloc.vs page_init / the class-15 mint), and every caller
     ;; already holds d for the whole operation, so caching n opens no window d did not. The _n forms are the same atomic
     ;; on the same address in the same order: a bitmap class's field is d + n * 4 * col (tl_col's own arithmetic, here
     ;; with n in hand); class 15 (n -1) keeps tl_col, its own tl_col_pg arithmetic, unchanged ──
     (wasm/defn- tl_dn_pg [page]
       (wasm/when (wasm/= (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_CLASS_IDX)) :memory data)
                          (wasm/global-get OVERFLOW_CLASS))
         (wasm/return -1))
       (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_TOTAL_BLOCKS)) :memory data))

     ;; P, 2026-12-09: tl_page_of_desc and tl_dn_pg written out (the same loads) — two calls per descriptor the scope
     ;; close's log walk reads (tally_log_close: 0.84 % of stored-map2's loop on pair 220fc409133a1236)
     (wasm/defn- tl_dn [d]
       (wasm/let [page :- :i32 0
               s :- :i32 0]
         (wasm/set! page (wasm/+ (wasm/global-get HEADER_SIZE)
                                 (wasm/bit-and (wasm/- d (wasm/global-get HEADER_SIZE)) (wasm/- 0 (wasm/global-get REGION_SIZE)))))
         (wasm/set! s (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_PAGE_SIZE)) :memory data))
         (wasm/when (wasm/bit-or (wasm/= s 65536) (wasm/bit-or (wasm/= s 262144) (wasm/= s 1048576)))
           (wasm/set! page (wasm/+ page (wasm/bit-and (wasm/- d page) (wasm/- 0 s)))))
         (wasm/when (wasm/= (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_CLASS_IDX)) :memory data)
                            (wasm/global-get OVERFLOW_CLASS))
           (wasm/return -1))
         (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_TOTAL_BLOCKS)) :memory data)))

     (wasm/defn- tl_col_n [d n col]
       (wasm/if (wasm/< n 0)
         (tl_col d col)
         (wasm/+ d (wasm/* (wasm/* n 4) col))))

     (wasm/defn- tl_word_n [d n]
       (wasm/atomic-load :i32 (tl_col_n d n (wasm/global-get TL_COL_FLAGS))))

     (wasm/defn- tl_fcas_n [d n old new]
       (wasm/atomic-rmw-cas :i32 (tl_col_n d n (wasm/global-get TL_COL_FLAGS)) old new))

     (wasm/defn- tl_count_word_n [d n]
       (wasm/atomic-load :i32 (tl_col_n d n (wasm/global-get TL_COL_COUNT))))

     (wasm/defn- tl_ccas_n [d n old new]
       (wasm/atomic-rmw-cas :i32 (tl_col_n d n (wasm/global-get TL_COL_COUNT)) old new))

     ;; tl_set_flag / tl_take_flag with n in hand: the same answers (1 already set / 1 this call cleared it)
     (wasm/defn- tl_set_flag_n [d n f]
       (wasm/not= (wasm/bit-and (wasm/atomic-rmw-or :i32 (tl_col_n d n (wasm/global-get TL_COL_FLAGS)) f) f) 0))

     (wasm/defn- tl_take_flag_n [d n f]
       (wasm/when (wasm/zero? (wasm/bit-and (tl_word_n d n) f)) (wasm/return 0))
       (wasm/not= (wasm/bit-and (wasm/atomic-rmw-and :i32 (tl_col_n d n (wasm/global-get TL_COL_FLAGS)) (wasm/bit-xor f -1)) f) 0))

     ;; what the tally treats as a block: one with a descriptor (tl_desc)
     (wasm/defn- tl_is_block [v]
       (wasm/not= (tl_desc v) 0))

     ;; a bitmap-class block's descriptor (the side word lives there only), or 0
     (wasm/defn- tl_side_desc [v]
       (wasm/let [d :- :i32 (tl_desc v)]
         (wasm/when (wasm/zero? d) (wasm/return 0))
         (wasm/when (wasm/= (read_class_idx (page_of v)) (wasm/global-get OVERFLOW_CLASS)) (wasm/return 0))
         d))

     ;; ── the FLAGS word and the COUNT word of descriptor d: one atomic each ──
     (wasm/defn- tl_word [d]
       (wasm/atomic-load :i32 (tl_col d (wasm/global-get TL_COL_FLAGS))))

     (wasm/defn- tl_fcas [d old new]
       (wasm/atomic-rmw-cas :i32 (tl_col d (wasm/global-get TL_COL_FLAGS)) old new))

     (wasm/defn- tl_count_word [d]
       (wasm/atomic-load :i32 (tl_col d (wasm/global-get TL_COL_COUNT))))

     (wasm/defn- tl_ccas [d old new]
       (wasm/atomic-rmw-cas :i32 (tl_col d (wasm/global-get TL_COL_COUNT)) old new))

     ;; a count one higher: the last regular count becomes permanent (a block more than ~4.3 billion holders share is
     ;; never freed here — "a gb ref is probably big enough", 2026-10-22)
     (wasm/defn- tl_inc [c]
       (wasm/if (wasm/= c (wasm/global-get TALLY_CMAX)) (wasm/global-get TALLY_CPERM) (wasm/+ c 1)))

     ;; set flag f; answers 1 when it was already set
     (wasm/defn- tl_set_flag [d f]
       (wasm/not= (wasm/bit-and (wasm/atomic-rmw-or :i32 (tl_col d (wasm/global-get TL_COL_FLAGS)) f) f) 0))

     ;; clear flag f; answers 1 when this call cleared it
     (wasm/defn- tl_take_flag [d f]
       (wasm/when (wasm/zero? (wasm/bit-and (tl_word d) f)) (wasm/return 0))
       (wasm/not= (wasm/bit-and (wasm/atomic-rmw-and :i32 (tl_col d (wasm/global-get TL_COL_FLAGS)) (wasm/bit-xor f -1)) f) 0))

     ;; does block v's word carry flag f? read only (0 for no block)
     (wasm/defn- tl_has [v f]
       (wasm/let [d :- :i32 (tl_desc v)]
         (wasm/when (wasm/zero? d) (wasm/return 0))
         (wasm/not= (wasm/bit-and (tl_word d) f) 0)))
     ;; T3 (2026-12-03): tl_has with v's descriptor d = tl_desc(v) in hand (0: no block) — the same one atomic load of the
     ;; same FLAGS word, without deriving d again. tl_counted / tl_is_logged / tl_is_logheld are tl_has of one flag, so an
     ;; operation that asks several of them of one block (tally_store, tally_release) reads each through this
     (wasm/defn- tl_has_d [d f]
       (wasm/when (wasm/zero? d) (wasm/return 0))
       (wasm/not= (wasm/bit-and (tl_word d) f) 0))

     ;; counted: a holder took it (PUB)
     (wasm/defn- tl_counted [off]
       (tl_has off (wasm/global-get TALLY_F_PUB)))

     ;; ── the LOGGED flag: an open log sets it when it notes the block; every free clears it (tl_forget). A log entry whose
     ;; flag is clear names a block freed since it was noted — perhaps handed out again to a structure no log noted, or
     ;; freed by another thread with its return still pending — so a closing log never frees it; taking the flag makes a
     ;; second entry for one block a no-op ──
     (wasm/defn- tl_is_logged [off]
       (tl_has off (wasm/global-get TALLY_F_LOGGED)))

     ;; ── the LOGHELD flag: set when a block an open log notes is first held (tl_hold_one: the log's keeping becomes one of
     ;; its holders); the noting log's close takes it and drops that count; every free clears it (tl_forget) ──
     (wasm/defn- tl_is_logheld [off]
       (tl_has off (wasm/global-get TALLY_F_LOGHELD)))

     ;; ── chunks: a worklist or a log is a chain of class-14 blocks [older][n][outer][spare][entries…] ──
     ;; a chunk of a log or a worklist. THE FIRST chunk (older 0) is small — a form's log and a value's edge list are
     ;; short — and the chain grows in class 14 (L24 K3; MEASURED before, kernel_scope_spike.py KS5: seven 10,240-B chunks
     ;; allocated and freed per scope open + toss, 71,940 B). Word +12 is the chunk's own capacity, read at every push
     ;; 1BRC Unit 1 (PLANS.md Area 2 Option D (1)): an idle chunk of its capacity off the stage when one is staged (a log
     ;; chunk a close gave back, or a drained worklist / todo chunk of the same class), else allocated; all four header
     ;; words written either way before anything reads it (U5.9 4′ condition 5 — nothing is zeroed: entries are read only
     ;; below n). MEASURED before (PLANS.md Area 2): one chunk alloc + free per materialized scope's log
     ;; THE SPIKE (1BRC Unit 1 leave-one-out, operator 2026-11-05; header-map.vs U1_OFF 972): with U1_LOGSTAGE set in U1_OFF
     ;; (VS_U1_OFF=logstage) no stage is asked and the chunk is allocated, 22f1b1c132^ tally.vs:471-480 exactly (tl_alloc
     ;; cls, then the same four header words; cap is the same expression it stored at +12). Its cost ON: one plain load of
     ;; the boot-written mode line per chunk made (a log's open, a log's growth) — tl_chunk makes only log chunks
     ;; (tally_log_open / tl_log_note; worklists and todos come from tl_wchunk / tl_chunk_first, not switched)
     (wasm/defn- tl_chunk [older outer]
       (wasm/let [cls :- :i32 (wasm/if (wasm/zero? older) (wasm/global-get TALLY_CHUNK_FIRST_CLASS) (wasm/global-get TALLY_CHUNK_CLASS))
               cap :- :i32 0
               c :- :i32 0]
         (wasm/set! cap (wasm/shr-u (wasm/- (class_to_block_size cls) 16) 2))
         (wasm/when (wasm/zero? (wasm/bit-and (wasm/i32-load (wasm/global-get U1_OFF) :memory data) (wasm/global-get U1_LOGSTAGE)))
           (wasm/set! c (tl_chunk_take cap)))
         (wasm/when (wasm/zero? c) (wasm/set! c (tl_alloc cls)))
         (wasm/when (wasm/<= c 0) (wasm/unreachable))
         (wasm/i32-store c older :memory data)
         (wasm/i32-store (wasm/+ c 4) 0 :memory data)
         (wasm/i32-store (wasm/+ c 8) outer :memory data)
         (wasm/i32-store (wasm/+ c 12) cap :memory data)
         c))
     ;; a worklist's FIRST chunk: one 288-B block (class 6) of 68 entries, its capacity @+12 (the spare word, 0 — the
     ;; class-14 capacity — in every other chunk). A hold's walk is a stack that pops as it pushes, so most walks never
     ;; outgrow it (perf-1brc 2026-10-25, MEASURED before: a 10,240-B chunk allocated and freed per hold of a vector)
     ;; U5.9 4′: the stage for chunks of capacity cap (68 / 28 / anything else: class 14), made when mk and absent; 0 when
     ;; there is none
     (wasm/defn- tl_cstk [cap mk]
       (wasm/let [s :- :i32 0]
         (wasm/if (wasm/= cap 68)
           (wasm/set! s (wasm/global-get ThreadUnsafe_TALLY_CSTK6))
           (wasm/if (wasm/= cap 28)
             (wasm/set! s (wasm/global-get ThreadUnsafe_TALLY_CSTK5))
             (wasm/set! s (wasm/global-get ThreadUnsafe_TALLY_CSTK14))))
         (wasm/when (wasm/bit-and (wasm/zero? s) (wasm/not= mk 0))
           (wasm/set! s (tl_alloc 5))
           (wasm/when (wasm/<= s 0) (wasm/return 0))
           (wasm/i32-store s 0 :memory data)
           (wasm/if (wasm/= cap 68)
             (wasm/global-set ThreadUnsafe_TALLY_CSTK6 s)
             (wasm/if (wasm/= cap 28)
               (wasm/global-set ThreadUnsafe_TALLY_CSTK5 s)
               (wasm/global-set ThreadUnsafe_TALLY_CSTK14 s))))
         s))

     ;; an idle chunk of capacity cap off its stage, 0 when none is staged
     (wasm/defn- tl_chunk_take [cap]
       (wasm/let [s :- :i32 (tl_cstk cap 0)
               n :- :i32 0]
         (wasm/when (wasm/zero? s) (wasm/return 0))
         (wasm/set! n (wasm/i32-load s :memory data))
         (wasm/when (wasm/zero? n) (wasm/return 0))
         (wasm/set! n (wasm/- n 1))
         (wasm/i32-store s n :memory data)
         (wasm/i32-load (wasm/+ (wasm/+ s 4) (wasm/shl n 2)) :memory data)))

     ;; give back a worklist / todo chunk its code drained to n = 0 (condition 1), or a LOG chunk its close has read through
     ;; (1BRC Unit 1, PLANS.md Area 2 Option D (1): only from tally_log_close's read loop, after the chunk's last entry and
     ;; its older word were read and each entry's LOGGED taken; never a WON splice's chunk, which the enclosing log keeps):
     ;; staged, or freed when its stage is full. A given-back log chunk keeps its stale n and entries — raw words no value
     ;; names and nothing reads: its next take (tl_chunk / tl_wchunk / tl_chunk_first) writes all four header words, older
     ;; n outer cap (n = 0), before any entry is read, and entries are read only below n. Never called with a chunk a live
     ;; log or worklist still links, nor with a log chunk the WON splice handed to the enclosing log (a trap leaks a taken
     ;; chunk; none is re-staged)
     (wasm/defn- tl_chunk_give {:return :none} [c]
       (wasm/let [s :- :i32 0
               n :- :i32 0]
         (wasm/when (wasm/zero? c) (wasm/return))
         (wasm/set! s (tl_cstk (wasm/i32-load (wasm/+ c 12) :memory data) 1))
         (wasm/when (wasm/zero? s)
           (wasm/drop (free_block_off c))
           (wasm/return))
         (wasm/set! n (wasm/i32-load s :memory data))
         (wasm/when (wasm/>=u n (wasm/global-get TALLY_CSTK_CAP))
           (wasm/drop (free_block_off c))
           (wasm/return))
         (wasm/i32-store (wasm/+ (wasm/+ s 4) (wasm/shl n 2)) c :memory data)
         (wasm/i32-store s (wasm/+ n 1) :memory data)))

     (wasm/defn- tl_chunk_first []
       (wasm/let [c :- :i32 (tl_chunk_take 68)]
         (wasm/when (wasm/zero? c) (wasm/set! c (tl_alloc 6)))
         (wasm/when (wasm/<= c 0) (wasm/unreachable))
         (wasm/i32-store c 0 :memory data)
         (wasm/i32-store (wasm/+ c 4) 0 :memory data)
         (wasm/i32-store (wasm/+ c 8) 0 :memory data)
         (wasm/i32-store (wasm/+ c 12) 68 :memory data)
         c))

     ;; U5.9 4′: a WORKLIST or flush-TODO chunk (never a log's: tl_chunk makes those) — an idle one of its capacity off the
     ;; stage, else allocated as tl_chunk allocates; every header word written either way (condition 5)
     (wasm/defn- tl_wchunk [older]
       (wasm/let [cls :- :i32 (wasm/if (wasm/zero? older) (wasm/global-get TALLY_CHUNK_FIRST_CLASS) (wasm/global-get TALLY_CHUNK_CLASS))
               cap :- :i32 0
               c :- :i32 0]
         (wasm/set! cap (wasm/shr-u (wasm/- (class_to_block_size cls) 16) 2))
         (wasm/set! c (tl_chunk_take cap))
         (wasm/when (wasm/zero? c) (wasm/set! c (tl_alloc cls)))
         (wasm/when (wasm/<= c 0) (wasm/unreachable))
         (wasm/i32-store c older :memory data)
         (wasm/i32-store (wasm/+ c 4) 0 :memory data)
         (wasm/i32-store (wasm/+ c 8) 0 :memory data)
         (wasm/i32-store (wasm/+ c 12) cap :memory data)
         c))

     ;; push x on the worklist whose newest chunk is wl; answers the (possibly new) newest chunk. wl 0 is the empty
     ;; worklist: its first chunk is made by its first push, so a walk of a block with no edges (a number, a string — every
     ;; hold of a fresh box) makes none (perf-1brc 2026-10-25, MEASURED before: one class-14 alloc + free per hold)
     (wasm/defn- tl_push [wl x]
       (wasm/let [n :- :i32 0
               c :- :i32 wl]
         (wasm/when (wasm/zero? c) (wasm/set! c (tl_chunk_first)))
         (wasm/set! n (wasm/i32-load (wasm/+ c 4) :memory data))
         (wasm/when (wasm/>=u n (wasm/select (wasm/global-get TALLY_CHUNK_CAP) (wasm/i32-load (wasm/+ c 12) :memory data)
                                             (wasm/zero? (wasm/i32-load (wasm/+ c 12) :memory data))))
           (wasm/set! c (tl_wchunk c))   ;; U5.9 4′: a worklist's growth chunk (tl_chunk c 0 before)
           (wasm/set! n 0))
         (wasm/i32-store (wasm/+ (wasm/+ c 16) (wasm/shl n 2)) x :memory data)
         (wasm/i32-store (wasm/+ c 4) (wasm/+ n 1) :memory data)
         c))

     ;; a reference-shaped child: pushed when it can name a block (0 / a raw scalar / not a block are skipped). mode is the
     ;; walk's (tl_edges): a DROP walk (the flush, tl_free_private, tl_lost_free) keeps the full tl_desc test at the push —
     ;; their children are collected BEFORE the block's free and dropped AFTER it, so a raw word that is no block at the
     ;; push but becomes a live one before the pop (another thread mints a page there, or a class-15 slot is allocated)
     ;; would have its drop decrement an unrelated holder's block: a premature free. The HOLD walk (tally_hold) alone
     ;; pushes after tl_ref_shaped's cheaper test (T1 item 4, narrowed): its pop runs tl_desc on every entry anyway
     ;; (tl_hold_one: a word that names no block holds nothing), so a word the full test would have refused is refused
     ;; there instead; one that became a live block in between is held — a leak, never a free
     (wasm/defn- tl_push_ref [mode wl x]
       (wasm/if (wasm/if (wasm/= mode (wasm/global-get TALLY_HOLD)) (tl_ref_shaped x) (tl_is_block x)) (tl_push wl x) wl))

     (wasm/defn- tl_push_leaf [mode wl x]
       (wasm/if (wasm/if (wasm/= mode (wasm/global-get TALLY_HOLD)) (tl_ref_shaped x) (tl_is_block x))
         (tl_push wl (wasm/bit-or x (wasm/global-get TALLY_LEAF_FLAG)))
         wl))

     ;; the HOLD walk's push filter (T1 item 4, PLANS.md Area 3 amendment): tl_desc's first guards, exactly and in its
     ;; order — at least HEADER_SIZE, 4-aligned, v <=u memory end - 32 — plus bit 31 clear (the worklist's LEAF flag: a
     ;; word with it set would pop as the block at x & 0x7fffffff; tl_desc refuses it only through the memory bound, which
     ;; a 2-GiB memory would no longer give) and the region's PAGE_MAGIC load. Everything past the magic (the foreign
     ;; run, the owner word, the sub-page, class, version, block bounds) is left to the pop's tl_desc
     (wasm/defn- tl_ref_shaped [v]
       (wasm/let [mend :- :i32 0
               region :- :i32 0]
         (wasm/when (wasm/<u v (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         (wasm/when (wasm/bit-and v 3) (wasm/return 0))
         (wasm/when (wasm/bit-and v (wasm/global-get TALLY_LEAF_FLAG)) (wasm/return 0))
         (wasm/set! mend (wasm/shl (wasm/memory-size) 16))
         (wasm/when (wasm/>u v (wasm/- mend 32)) (wasm/return 0))
         (wasm/set! region (wasm/+ (wasm/global-get HEADER_SIZE)
                                   (wasm/bit-and (wasm/- v (wasm/global-get HEADER_SIZE))
                                                 (wasm/- 0 (wasm/global-get REGION_SIZE)))))
         (wasm/= (wasm/i32-load region :memory data) (wasm/global-get PAGE_MAGIC))))

     ;; a VALUE FORM block whose slots the tally reads (program_runtime.vs mkblk, map_alloc, the 'list' makers): its typekey
     ;; @0 one of the value forms below, TALLY_FORM_MARK @+4 and the typekey's complement @+8 (two words a raw table does not
     ;; hold by chance), its slot count @+16, its slots @+24 — the reader's 'list' / 'map ' / 'set ' forms, the fn objects
     ;; ('cst ' 'bxt ' 'afn ' 'bfn ' 'mfn ' 'vfn '), a stream, a var, a namespace, the exception boxes ('vsx ' 'vst '). The
     ;; analyzer's IR nodes and frames carry the mark too but keep RAW words in their slots (slot indices, flags, the
     ;; negative self-slot ids), so they are leaves here and never freeable (leak over UAF): MEASURED, chain-p3e gen-1 —
     ;; reading an IR node's slots held a raw 0xfff10000 and the hold faulted in 2,662 of 2,687 compile windows
     ;; 'RDCD' (c-speed U2.1 K3): a `reduced` — a one-slot FORM frame (core.vs prog--reduced--1: frame-create 1145259090 1,
     ;; its slot 0 the value), so its one slot is an edge (tl_edges' FORM arm) and the frame is freeable (tl_freeable's
     ;; tl_formp); unlisted, tl_rawformp walked it when held and tl_freeable refused it: the frame and its value never freed
     (wasm/defn- tl_value_form [lo]
       (wasm/bit-or
         (wasm/bit-or (wasm/bit-or (wasm/= lo 1818850164) (wasm/= lo 1835102240))            ;; 'list' 'map '
                      (wasm/bit-or (wasm/bit-or (wasm/= lo 1936028704) (wasm/= lo 1836217459))   ;; 'set ' 'strm'
                                   (wasm/= lo 1145259090)))                                  ;; 'RDCD'
         (wasm/bit-or
           (wasm/bit-or (wasm/bit-or (wasm/= lo 544502627) (wasm/= lo 544503906))            ;; 'cst ' 'bxt '
                        (wasm/bit-or (wasm/= lo 544106081) (wasm/= lo 544106082)))           ;; 'afn ' 'bfn '
           (wasm/bit-or
             (wasm/bit-or (wasm/= lo 544106093) (wasm/= lo 544106102))                       ;; 'mfn ' 'vfn '
             (wasm/bit-or (wasm/bit-or (wasm/= lo (wasm/global-get TALLY_TK_VAR)) (wasm/= lo (wasm/global-get TALLY_TK_NSP)))
                          (wasm/bit-or (wasm/= lo 1987278880) (wasm/= lo 1987277856)))))))   ;; 'vsx ' 'vst '
     (wasm/defn- tl_formp [b lo]
       (wasm/let [n :- :i32 0]
         (wasm/when (wasm/zero? (tl_value_form lo)) (wasm/return 0))
         (wasm/when (wasm/not= (wasm/i32-load (wasm/+ b 4) :memory data) (wasm/global-get TALLY_FORM_MARK)) (wasm/return 0))
         (wasm/when (wasm/not= (wasm/i32-load (wasm/+ b 8) :memory data) (wasm/bit-xor lo -1)) (wasm/return 0))
         (wasm/set! n (wasm/i32-load (wasm/+ b 16) :memory data))
         (wasm/when (wasm/>u n 65535) (wasm/return 0))
         (wasm/<=u (wasm/+ (wasm/+ b 24) (wasm/shl n 2)) (rt_mem_end))))

     ;; a RAW frame: the FORM mark and its typekey's complement, a sane count, its slots inside the memory — any typekey
     (wasm/defn- tl_rawformp [b lo]
       (wasm/let [n :- :i32 0]
         (wasm/when (wasm/not= (wasm/i32-load (wasm/+ b 4) :memory data) (wasm/global-get TALLY_FORM_MARK)) (wasm/return 0))
         (wasm/when (wasm/not= (wasm/i32-load (wasm/+ b 8) :memory data) (wasm/bit-xor lo -1)) (wasm/return 0))
         (wasm/set! n (wasm/i32-load (wasm/+ b 16) :memory data))
         (wasm/when (wasm/>u n 65535) (wasm/return 0))
         (wasm/<=u (wasm/+ (wasm/+ b 24) (wasm/shl n 2)) (rt_mem_end))))

     ;; L24: does the tally READ c's slots (a VALUE form, tl_formp)? The frame-store leg (program_runtime.vs leg:r.ss) asks
     ;; before holding a stored value by hand: a value form's publish counts its slots (an uncounted one holds nothing yet,
     ;; tally_store's rule); a raw frame (an analyzer frame, an IR node) is read by no one, so the store itself holds
     (wasm/defn tally_reads {:export true} [c]
       (wasm/if (tl_is_block c) (tl_formp c (wasm/i32-load c :memory data)) 0))

     ;; THE MODULE BUFFER (program_runtime.vs THE WRITE BUFFER): 1 a 'WBUF' record, 2 its 'WBCT' chunk table, 3 a 'WBCH'
     ;; chunk, 4 a 'WBMP' / 'WBST' rep, each told by its tag @0 and the size word @16 its maker writes; else 0. A request's
     ;; frame bundle mints one record and its chunks per frame try (boot.vs $e4_frames), every one dead once the session has
     ;; copied the module out (ses_keep) or the try gapped: MEASURED, `session units` kept 3.68 pages a tiny defn in stage 4
     (wasm/defn- tl_wbk [b lo]
       (wasm/let [n :- :i32 (wasm/i32-load (wasm/+ b 16) :memory data)]
         (wasm/when (wasm/= lo (wasm/global-get TALLY_TK_WBUF)) (wasm/return (wasm/if (wasm/= n 54) 1 0)))
         (wasm/when (wasm/= lo (wasm/global-get TALLY_TK_WBCT))
           (wasm/return (wasm/if (wasm/bit-and (wasm/>=u n 8) (wasm/<=u n 65536)) 2 0)))
         (wasm/when (wasm/= lo (wasm/global-get TALLY_TK_WBCH)) (wasm/return (wasm/if (wasm/= n 8192) 3 0)))
         (wasm/when (wasm/bit-or (wasm/= lo (wasm/global-get TALLY_TK_WBMP)) (wasm/= lo (wasm/global-get TALLY_TK_WBST)))
           (wasm/return (wasm/if (wasm/<=u n 65536) 4 0)))
         0))
     ;; is block b's 16-B type-CID (lo, hi)?
     (wasm/defn- tl_cid16 [b :- :i32 lo :- :i64 hi :- :i64]
       (wasm/bit-and (wasm/= (wasm/i64-load b :memory data) lo) (wasm/= (wasm/i64-load (wasm/+ b 8) :memory data) hi)))

     ;; THE TOSS'S GATE: a block a closing log may free is of a kind whose every reference the tally reads — a collection
     ;; root or node, a FORM, a closure, a builder, a lazy seq, a lazy seq's state ('LZST': its one edge, slot 0, read), a cons, a sorted shape, a slab struct, a string, a binary, a number
     ;; box, an exact number (BIGINT / RATIO / BIGDEC), a record's type box ('rtyp': its one reference, the meta @+24, is read — Unit D; MEASURED before on the Unit C
     ;; builder: one 64-B block a `(->R …)` instance stayed), a regex value ('rgxp': its source bytes inline, no reference — Unit E;
     ;; MEASURED before on the Unit D builder: one 64-B block a `re-pattern`, and a regex literal's evaluation). Never a raw table, an atom or a volatile (its creator's scope
     ;; keeps it), a keyword, a char, a var, a namespace, an intern holder: those live for the run or are
     ;; kept, and a kind the tally does not read may hold what it names. Leak over use-after-free (rule 12)
     ;; is lo (a block's first word) the typekey of an exact number — BIGINT, RATIO, BIGDEC (numtower.vs nt_lit)?
     (wasm/defn- tl_exact_num [lo :- :i32]
       (wasm/bit-or (wasm/= lo (wasm/global-get TALLY_TK_BIGN))
                    (wasm/bit-or (wasm/= lo (wasm/global-get TALLY_TK_RATO)) (wasm/= lo (wasm/global-get TALLY_TK_BDEC)))))
     (wasm/defn- tl_freeable [b]
       (wasm/let [lo :- :i32 (wasm/i32-load b :memory data)
               c64 :- :i64 (wasm/i64-load b :memory data)
               tag :- :i32 0]
         (wasm/when (wasm/bit-or (wasm/= c64 (wasm/global-get RT_ATOM_CID_LO)) (wasm/= c64 (wasm/global-get RT_VOL_CID_LO)))
           (wasm/return 0))
         (wasm/when (wasm/bit-or (wasm/bit-or (wasm/= c64 (wasm/global-get STRING_LEAF_CID_LO))
                                              (wasm/= c64 (wasm/global-get TALLY_BIN_CID_LO)))   ;; a binary: a string leaf's layout
                                 (wasm/bit-or (wasm/= c64 (wasm/global-get INT32_TYPE_CID_LO))
                                              (wasm/= c64 (wasm/global-get EVE_FLOAT64_CID_LO))))
           (wasm/return 1))
         (wasm/when (tl_exact_num lo) (wasm/return 1))   ;; a BIGINT, RATIO or BIGDEC: a leaf (TALLY_TK_BIGN)
         (wasm/when (wasm/bit-or (wasm/bit-or (wasm/= lo (wasm/global-get RT_SCMP_TAG)) (wasm/= lo (wasm/global-get RT_SIDX_TAG)))
                                 (wasm/bit-or (wasm/bit-or (wasm/= lo (wasm/global-get RT_TK_CLO)) (wasm/= lo (wasm/global-get RT_TK_VEC_FORM)))
                                              (wasm/bit-or (wasm/bit-or (wasm/= lo (wasm/global-get RT_TK_ACCB))
                                                                        (wasm/= lo (wasm/global-get RT_TK_LZSQ)))
                                                           (wasm/bit-or (wasm/= lo (wasm/global-get RT_TK_CONS))
                                                                        (wasm/= lo (wasm/global-get RT_TK_LZST))))))
           (wasm/return 1))
         (wasm/set! tag (rt_root_tag b))
         (wasm/when (wasm/bit-or (wasm/= tag (wasm/global-get RT_T_MAP))
                                 (wasm/bit-or (wasm/= tag (wasm/global-get RT_T_VEC)) (wasm/= tag (wasm/global-get RT_T_LIST))))
           (wasm/return 1))
         (wasm/when (wasm/bit-or (wasm/= c64 (wasm/global-get HAMT_NODE_CID_LO))
                                 (wasm/bit-or (wasm/= c64 (wasm/global-get VEC_NODE_CID_LO)) (wasm/= c64 (wasm/global-get LIST_NODE_CID_LO))))
           (wasm/return 1))
         (wasm/when (wasm/bit-and (wasm/= lo 0) (wasm/= (wasm/i32-load (wasm/+ b 16) :memory data) b))
           (wasm/return (wasm/= (rt_tag b) 26)))
         (wasm/when (wasm/bit-or (wasm/= lo (wasm/global-get TALLY_TK_VAR)) (wasm/= lo (wasm/global-get TALLY_TK_NSP)))
           (wasm/return 0))
         (wasm/when (tl_wbk b lo) (wasm/return 1))   ;; the module buffer's kinds: every reference they hold is read
         (wasm/when (wasm/= lo (wasm/global-get TALLY_RTYP_TAG)) (wasm/return 1))   ;; a record's type box (Unit D)
         (wasm/when (wasm/= lo (wasm/global-get TALLY_LOCS_TAG)) (wasm/return 1))   ;; the source-location state: its every reference read (D10-4)
         (wasm/when (wasm/= lo 1919383664) (wasm/return 1))   ;; 'rgxp': a regex value, its source inline, no reference (Unit E)
         ;; 'rawa': a raw array's data block (program_runtime.vs THE RAW ARRAY) — 8-byte numbers, no reference
         (wasm/when (wasm/= lo 1635213682) (wasm/return (wasm/zero? (wasm/i32-load (wasm/+ b 4) :memory data))))
         ;; 'keyw': the READER's keyword form (program_runtime.vs kw2 / kw_of_str: its bytes inline, no reference), minted
         ;; fresh for every keyword a read reads — never the runtime keyword value ('kwlf', interned for the run). Unit F;
         ;; MEASURED before on the interim builder: one 64-B block every keyword a read-string read, the same `:a` each time
         (wasm/when (wasm/= lo 1801812343) (wasm/return 1))
         ;; a BOOL or NIL block a call minted (Unit E): the canonical ones are permanent (program_runtime.vs $box_bool /
         ;; $box_nil: counted, so never a toss's), and a BOOL or NIL holds nothing — an uncounted one is a fresh mint. The
         ;; 16-B type-CID is read whole. MEASURED before (the Unit D builder's disassembly): the corpus calls runtime.wasm's
         ;; minting runtime_box_bool / runtime_box_nil at 253 and 65 sites (vs.core, vs.reader, the compiler, the macros) —
         ;; vs-read-symbol alone left seven 32-B BOOLs a symbol read
         (wasm/when (tl_cid16 b (wasm/global-get BOOL_TRUE_CID_LO) (wasm/global-get BOOL_TRUE_CID_HI)) (wasm/return 1))
         (wasm/when (tl_cid16 b (wasm/global-get BOOL_FALSE_CID_LO) (wasm/global-get BOOL_FALSE_CID_HI)) (wasm/return 1))
         (wasm/when (tl_cid16 b (wasm/global-get NIL_VALUE_CID_LO) (wasm/global-get NIL_VALUE_CID_HI)) (wasm/return 1))
         ;; the reader's shapes (Unit E): a CURSOR (its input @+28 read), the EOF and SKIP sentinels (no reference), a SPLICE
         ;; wrap (its form @+16 read). MEASURED before: every read-string left its 64-B cursor
         (wasm/when (tl_cid16 b (wasm/global-get TALLY_CURSOR_CID_LO) (wasm/global-get TALLY_CURSOR_CID_HI)) (wasm/return 1))
         (wasm/when (tl_cid16 b (wasm/global-get TALLY_EOF_CID_LO) (wasm/global-get TALLY_EOF_CID_HI)) (wasm/return 1))
         (wasm/when (tl_cid16 b (wasm/global-get TALLY_SKIP_CID_LO) (wasm/global-get TALLY_SKIP_CID_HI)) (wasm/return 1))
         (wasm/when (tl_cid16 b (wasm/global-get TALLY_SPLICE_CID_LO) (wasm/global-get TALLY_SPLICE_CID_HI)) (wasm/return 1))
         (tl_formp b lo)))

     ;; what the flush may free: a freeable kind, or an atom / volatile (the tally's own, its value dropped with it)
     (wasm/defn- tl_flushable [b]
       (wasm/let [c64 :- :i64 (wasm/i64-load b :memory data)]
         (wasm/when (wasm/bit-or (wasm/= c64 (wasm/global-get RT_ATOM_CID_LO)) (wasm/= c64 (wasm/global-get RT_VOL_CID_LO)))
           (wasm/return 1))
         (tl_freeable b)))

     ;; ── the edges of block b, pushed on wl (answers the newest chunk). mode HOLD or DROP (an atom's value is DROP only;
     ;; mode also picks the push filter, tl_push_ref) ──
     (wasm/defn- tl_kv_edges [mode wl e n]
       (wasm/let [i :- :i32 0
               len :- :i32 0
               w :- :i32 wl]
         (wasm/block d
           (wasm/loop step
             (wasm/br-if d (wasm/>=u i n))
             (wasm/set! len (wasm/i32-load e :memory data))                             ;; klen
             ;; a 64-B key or value is an edge only when it IS a slot (eve.vs _ser_is_ref, the seal's own test):
             ;; 64 bytes of raw key or value content are content, never an address to count
             (wasm/when (wasm/= len (wasm/global-get EXTCID_CORE))
               (wasm/when (_ser_is_ref (wasm/+ e 4)) (wasm/set! w (tl_push_ref mode w (rt_slot_off (wasm/+ e 4))))))
             (wasm/set! e (wasm/+ e (wasm/+ 4 len)))
             (wasm/set! len (wasm/i32-load e :memory data))                             ;; vlen
             ;; a 64-B key or value is an edge only when it IS a slot (eve.vs _ser_is_ref, the seal's own test):
             ;; 64 bytes of raw key or value content are content, never an address to count
             (wasm/when (wasm/= len (wasm/global-get EXTCID_CORE))
               (wasm/when (_ser_is_ref (wasm/+ e 4)) (wasm/set! w (tl_push_ref mode w (rt_slot_off (wasm/+ e 4))))))
             (wasm/set! e (wasm/+ e (wasm/+ 4 len)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         w))

     (wasm/defn- tl_slots [mode wl v from to]
       (wasm/let [i :- :i32 from
               w :- :i32 wl]
         (wasm/block d
           (wasm/loop step
             (wasm/br-if d (wasm/>=u i to))
             (wasm/set! w (tl_push_ref mode w (wasm/i32-load (wasm/+ v (wasm/+ (wasm/global-get RT_FORM_SLOTS_OFF) (wasm/shl i 2))) :memory data)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         w))

     (wasm/defn- tl_edges [b wl mode]
       (wasm/let [lo :- :i32 (wasm/i32-load b :memory data)
               c64 :- :i64 (wasm/i64-load b :memory data)
               w :- :i32 wl
               tag :- :i32 0
               n :- :i32 0
               i :- :i32 0
               cc :- :i32 0
               dc :- :i32 0
               sh :- :i32 0
               vlen :- :i32 0
               kind :- :i32 0]
         ;; THE LEAF FIRST (P, 2026-12-09): a string leaf, an INT32 box and a FLOAT64 box (but THE BIGF, below) — the blocks a toss frees most, one
         ;; per string a loop builds and per boxed number it lets go — have no edge, and were told so only by the last arm
         ;; below ($rt_leaf_scalar) after every other kind's test: two 16-B CID compares ($tl_cid16), the root tag
         ;; ($rt_root_tag), the module buffer's ($tl_wbk), the FORM tests ($tl_formp, $tl_rawformp), each a call. No arm
         ;; above the last matches these three full CID words (their first words are no ASCII typekey, no root's, no node's,
         ;; not 0; their +8 is never the complement $tl_rawformp asks), so the answer is the last arm's: w, nothing pushed,
         ;; nothing noted — $tl_freeable's first arm, test for test. MEASURED before (pair 220fc409133a1236, perf of the
         ;; scoreboard, /dev/shm/p-prof/Gsd.data, 2026-12-09): tl_edges 31 of str-concat's 340 samples, under every toss.
         (wasm/when (wasm/bit-or (wasm/= c64 (wasm/global-get STRING_LEAF_CID_LO))
                                 (wasm/= c64 (wasm/global-get INT32_TYPE_CID_LO)))
           (wasm/return w))
         ;; THE BIGF'S ONE EDGE (2026-12-25): a FLOAT64 box is a leaf but for the BIGF, the compiler's reading of an integer
         ;; token past a long (program_runtime.vs int_tok), which names its BIGINT block @+24; the mark @+8 tells it (every
         ;; maker of a FLOAT64 box writes +8, so a mark is never a stale byte), and the DOUBLE and LONG marks' boxes hold
         ;; numbers alone. The BIGINT is freeable since 2db3917f477 (2026-12-05), so an edge not read here freed it at the
         ;; reading unit's toss under the literal. MEASURED before (pair 7e9b17a4afec7c58): `vs -e '9223372036854775808'`
         ;; printed a piece of the program's text, (= 12345678901234567890 12345678901234567890N) was false, and
         ;; (pr-str (+ 1 9223372036854775808)) trapped. The edge is held and dropped as any other is: one walk, both modes
         (wasm/when (wasm/= c64 (wasm/global-get EVE_FLOAT64_CID_LO))
           (wasm/when (wasm/= (wasm/i64-load (wasm/+ b 8) :memory data) (wasm/global-get TALLY_BIGF_CID_HI))
             (wasm/return (tl_push_ref mode w (wasm/i32-load (wasm/+ b 24) :memory data))))
           (wasm/return w))
         ;; a slab struct: CID word 0, self-offset @+16, tag 0x1A @+256 (sstruct.vs); its REF fields (type 4) by shape — the
         ;; shape's count @+257 (SS_REC_N), field i's record @+265 + 16i (SS_REC_FIELDS, SS_FIELD_SIZE) with its type @+8 and
         ;; offset @+12, the field's edge word at b + 272 + offset (the slot's inner offset; sstruct.vs struct_alloc writes it
         ;; 0 at the make). THE STRUCT SECOND (P, 2026-12-09): this arm stood below every collection's, after two 16-B CID
         ;; compares ($tl_cid16), the root tag ($rt_root_tag) and eleven word compares, and read the shape through
         ;; shape_count / shape_field_type / shape_field_off (one call per read). No arm it now precedes matches a struct:
         ;; their CID words and tags (atom 0xD6…, volatile 0xD7…, cursor, splice, 'scmp' 'sidx' 'rtyp' 'LOCS' 'clo ' the
         ;; vector form 'rawa' the builder 'LZSQ' 'CONS' 'LZST', HAMT 0xDD…, vector node 0x77…, list node 0x33…) all have a
         ;; nonzero first word, and the root tags are 0xED 0x12 0x13, not 0x1A — so a struct takes this arm wherever it
         ;; stands, and any other block falls through to the same arms in the same order. MEASURED before (pair
         ;; 220fc409133a1236, /dev/shm/p-prof/Gsd.data, stored-record): tl_edges 31 of rt-struct-set-mut's samples
         (wasm/when (wasm/bit-and (wasm/= lo 0) (wasm/= (wasm/i32-load (wasm/+ b 16) :memory data) b))
           (wasm/when (wasm/= (rt_tag b) 26)
             (wasm/set! sh (wasm/i32-load (wasm/+ b 260) :memory data))
             (wasm/set! n (wasm/i32-load (wasm/+ sh 257) :memory data))
             (wasm/block sd
               (wasm/loop sl
                 (wasm/br-if sd (wasm/>=u i n))
                 (wasm/set! cc (wasm/+ sh (wasm/+ 265 (wasm/shl i 4))))
                 (wasm/when (wasm/= (wasm/i32-load (wasm/+ cc 8) :memory data) 4)
                   (wasm/set! w (tl_push_ref mode w (wasm/i32-load (wasm/+ b (wasm/+ 272 (wasm/i32-load (wasm/+ cc 12) :memory data))) :memory data))))
                 (wasm/set! i (wasm/+ i 1))
                 (wasm/br sl)))
             (wasm/return w)))
         ;; atoms and volatiles: the slot's hold of the current value is the commits' — released with the atom block
         (wasm/when (wasm/bit-or (wasm/= c64 (wasm/global-get RT_ATOM_CID_LO)) (wasm/= c64 (wasm/global-get RT_VOL_CID_LO)))
           (wasm/when (wasm/= mode (wasm/global-get TALLY_DROP))
             (wasm/set! w (tl_push_ref mode w (rt_slot_off (wasm/+ b (wasm/global-get ATOM_EXTCID_OFF)))))
             ;; the atom's meta map (watches, validator: program_runtime.vs kamset @ATOM_AUX0_OFF) is its state too
             (wasm/set! w (tl_push_ref mode w (wasm/i32-load (wasm/+ b (wasm/global-get ATOM_AUX0_OFF)) :memory data))))
           (wasm/return w))
         ;; runtime.wasm's reader shapes (Unit E): a CURSOR holds its input @+28, a SPLICE wrap its form @+16
         (wasm/when (tl_cid16 b (wasm/global-get TALLY_CURSOR_CID_LO) (wasm/global-get TALLY_CURSOR_CID_HI))
           (wasm/return (tl_push_ref mode w (wasm/i32-load (wasm/+ b 28) :memory data))))
         (wasm/when (tl_cid16 b (wasm/global-get TALLY_SPLICE_CID_LO) (wasm/global-get TALLY_SPLICE_CID_HI))
           (wasm/return (tl_push_ref mode w (wasm/i32-load (wasm/+ b 16) :memory data))))
         ;; the program-runtime shapes told by the i32 @+0
         (wasm/when (wasm/= lo (wasm/global-get RT_SCMP_TAG))
           (wasm/set! w (tl_push_ref mode w (wasm/i32-load (wasm/+ b (wasm/global-get RT_SB_META_OFF)) :memory data)))
           (wasm/set! w (tl_push_ref mode w (wasm/i32-load (wasm/+ b (wasm/global-get RT_SB_CMP_OFF)) :memory data)))
           (wasm/return (tl_push_ref mode w (wasm/i32-load (wasm/+ b (wasm/global-get RT_SB_IDX_OFF)) :memory data))))
         (wasm/when (wasm/= lo (wasm/global-get RT_SIDX_TAG))
           (wasm/set! w (tl_push_ref mode w (wasm/i32-load (wasm/+ b (wasm/global-get RT_SX_LEFT_OFF)) :memory data)))
           (wasm/set! w (tl_push_ref mode w (wasm/i32-load (wasm/+ b (wasm/global-get RT_SX_RIGHT_OFF)) :memory data)))
           (wasm/return (tl_push_ref mode w (wasm/i32-load (wasm/+ b (wasm/global-get RT_SX_KEY_OFF)) :memory data))))
         (wasm/when (wasm/= lo (wasm/global-get TALLY_RTYP_TAG))
           (wasm/return (tl_push_ref mode w (wasm/i32-load (wasm/+ b 24) :memory data))))
         ;; the source-location state 'LOCS' (program_runtime.vs $loc_build; census R14, D10-4 leak (1)): its field atoms
         ;; are its state — the table atom @+16 and the six @+32..+52 — each counted ONCE for the state (the creator's hold of
         ;; tally_atom_new, or $loc_lend's hold of an arm a cleared state keeps), so, as an atom's value, they are DROP-only
         ;; edges: the state's last drop lets them go, and with them the table's HAMT and the vectors. Its +20 / +24 are
         ;; kept names (run keepers) and +28 a raw line number: never edges. MEASURED before: a replaced state was an
         ;; unknown leaf (tl_unknown_note) and one table atom, its HAMT and five more atoms stayed per $srcbegin
         (wasm/when (wasm/= lo (wasm/global-get TALLY_LOCS_TAG))
           (wasm/when (wasm/= mode (wasm/global-get TALLY_DROP))
             (wasm/set! w (tl_push_ref mode w (wasm/i32-load (wasm/+ b 16) :memory data)))
             (wasm/set! w (tl_push_ref mode w (wasm/i32-load (wasm/+ b 32) :memory data)))
             (wasm/set! w (tl_push_ref mode w (wasm/i32-load (wasm/+ b 36) :memory data)))
             (wasm/set! w (tl_push_ref mode w (wasm/i32-load (wasm/+ b 40) :memory data)))
             (wasm/set! w (tl_push_ref mode w (wasm/i32-load (wasm/+ b 44) :memory data)))
             (wasm/set! w (tl_push_ref mode w (wasm/i32-load (wasm/+ b 48) :memory data)))
             (wasm/set! w (tl_push_ref mode w (wasm/i32-load (wasm/+ b 52) :memory data))))
           (wasm/return w))
         (wasm/when (wasm/= lo (wasm/global-get RT_TK_CLO))
           (wasm/set! n (wasm/i32-load (wasm/+ b (wasm/global-get RT_CLO_CAPC_OFF)) :memory data))
           (wasm/when (wasm/>u n 65535) (tl_cnt (wasm/global-get TALLY_CNT_UNKNOWN_OFF) 1) (wasm/return w))
           (wasm/block dn
             (wasm/loop st
               (wasm/br-if dn (wasm/>=u i n))
               (wasm/set! w (tl_push_ref mode w (wasm/i32-load (wasm/+ b (wasm/+ (wasm/global-get RT_CLO_BYTES) (wasm/shl i 2))) :memory data)))
               (wasm/set! i (wasm/+ i 1))
               (wasm/br st)))
           (wasm/return w))
         (wasm/when (wasm/= lo (wasm/global-get RT_TK_VEC_FORM))
           (wasm/set! n (rt_form_n b lo))
           (wasm/when (wasm/< n 0) (tl_cnt (wasm/global-get TALLY_CNT_UNKNOWN_OFF) 1) (wasm/return w))
           (wasm/return (tl_slots mode w b 0 n)))
         ;; a raw array's data block 'rawa' (program_runtime.vs THE RAW ARRAY): 8-byte numbers, no edge
         (wasm/when (wasm/= lo 1635213682) (wasm/return w))
         (wasm/when (wasm/= lo (wasm/global-get RT_TK_ACCB))
           ;; the builder handle holds its data block; a NUMERIC builder's (kinds 1-8) slots are numbers: held as a leaf
           (wasm/set! kind (wasm/i32-load (wasm/+ b (wasm/global-get RT_ACCB_KIND_OFF)) :memory data))
           (wasm/set! n (wasm/i32-load (wasm/+ b (wasm/global-get RT_FORM_SLOTS_OFF)) :memory data))
           (wasm/return (wasm/if (wasm/bit-and (wasm/>=u kind 1) (wasm/<=u kind 8))
                          (tl_push_leaf mode w n)
                          (tl_push_ref mode w n))))
         (wasm/when (wasm/= lo (wasm/global-get RT_TK_LZSQ))
           (wasm/set! w (tl_slots mode w b 0 1))
           (wasm/return (tl_slots mode w b 2 3)))
         (wasm/when (wasm/= lo (wasm/global-get RT_TK_CONS))
           (wasm/return (tl_slots mode w b 0 2)))
         ;; a lazy seq's STATE 'LZST' (core.vs lazy-force; retire.vs RT_TK_LZST): slot 0, f or v, is its one edge; slots 1 and
         ;; 2 (the tag, the claiming thread's id) are raw ints, never walked. This arm stands BEFORE the tl_formp /
         ;; tl_rawformp tests below: frame-create marks the state FORM, so without it tl_rawformp would walk it and
         ;; tl_freeable would refuse it — every state, and the f or v it holds, a silent leak (never an unknown leaf)
         (wasm/when (wasm/= lo (wasm/global-get RT_TK_LZST))
           (wasm/return (tl_slots mode w b 0 1)))
         ;; kernel collection roots (CID @+0 and the matching tag @+256: every root is >= 288 B)
         (wasm/set! tag (rt_root_tag b))
         (wasm/when (wasm/= tag (wasm/global-get RT_T_MAP))
           (wasm/set! w (tl_push_ref mode w (rt_slot_off (wasm/+ b (wasm/global-get RT_ROOT_CHILD_OFF)))))
           (wasm/when (wasm/= lo (wasm/global-get RT_CID_MAP))
             (wasm/set! w (tl_push_ref mode w (wasm/i32-load (wasm/+ b (wasm/global-get ROOT_META_OFF)) :memory data))))
           (wasm/return w))
         (wasm/when (wasm/= tag (wasm/global-get RT_T_VEC))
           (wasm/set! w (tl_push_ref mode w (rt_slot_off (wasm/+ b (wasm/global-get RT_VEC_TAIL_OFF)))))
           (wasm/set! w (tl_push_ref mode w (rt_slot_off (wasm/+ b (wasm/global-get VEC_TRIE_OFF)))))
           (wasm/return (tl_push_ref mode w (wasm/i32-load (wasm/+ b (wasm/global-get VEC_META_OFF)) :memory data))))
         (wasm/when (wasm/= tag (wasm/global-get RT_T_LIST))
           (wasm/set! w (tl_push_ref mode w (rt_slot_off (wasm/+ b (wasm/global-get RT_LIST_HEAD_OFF)))))
           (wasm/return (tl_push_ref mode w (wasm/i32-load (wasm/+ b (wasm/global-get LIST_META_OFF)) :memory data))))
         ;; kernel collection nodes (told by the node CID @+0)
         (wasm/when (wasm/= c64 (wasm/global-get HAMT_NODE_CID_LO))
           (wasm/set! tag (rt_tag b))
           (wasm/when (wasm/= tag (wasm/global-get RT_NODE_BITMAP))
             (wasm/set! cc (rt_popcount (wasm/i32-load (wasm/+ b (wasm/global-get RT_NODE_NODE_BM_OFF)) :memory data)))
             (wasm/set! dc (rt_popcount (wasm/i32-load (wasm/+ b (wasm/global-get RT_NODE_DATA_BM_OFF)) :memory data)))
             (wasm/block cd
               (wasm/loop cl
                 (wasm/br-if cd (wasm/>=u i cc))
                 (wasm/set! w (tl_push_ref mode w (rt_child_off b i)))
                 (wasm/set! i (wasm/+ i 1))
                 (wasm/br cl)))
             (wasm/return (tl_kv_edges mode w (rt_node_kv_base b cc dc) dc)))
           (wasm/when (wasm/= tag (wasm/global-get RT_MAP_NODE_COLLISION))
             (wasm/return (tl_kv_edges mode w (wasm/+ b (wasm/global-get RT_MAP_COLL_ENTRIES_OFF)) (rt_coll_count b))))
           (tl_cnt (wasm/global-get TALLY_CNT_UNKNOWN_OFF) 1)
           (wasm/return w))
         (wasm/when (wasm/= c64 (wasm/global-get VEC_NODE_CID_LO))
           (wasm/set! n (eve_vec_node_cap b))
           (wasm/block vd
             (wasm/loop vl
               (wasm/br-if vd (wasm/>=u i n))
               (wasm/set! w (tl_push_ref mode w (rt_slot_off (wasm/+ b (wasm/+ (wasm/global-get RT_VEC_NODE_CHILDREN_OFF)
                                                                        (wasm/* i (wasm/global-get EXTCID_CORE)))))))
               (wasm/set! i (wasm/+ i 1))
               (wasm/br vl)))
           (wasm/return w))
         (wasm/when (wasm/= c64 (wasm/global-get LIST_NODE_CID_LO))
           (wasm/set! w (tl_push_ref mode w (rt_slot_off (wasm/+ b (wasm/global-get RT_LNODE_NEXT_OFF)))))
           (wasm/set! vlen (wasm/i32-load (wasm/+ b (wasm/global-get RT_LNODE_VLEN_OFF)) :memory data))
           ;; the element: the node's value slot names its block (list.vs: every element by reference, vlen EXTCID_CORE)
           (wasm/when (wasm/= vlen (wasm/global-get EXTCID_CORE))
             (wasm/return (tl_push_ref mode w (rt_slot_off (wasm/+ b (wasm/global-get LNODE_HEADER_SIZE))))))
           (wasm/return w))
         ;; a slab struct took its arm above (THE STRUCT SECOND)
         ;; the module buffer: a record's slots and a chunk table's chunks are its edges; a chunk and the int-keyed reps
         ;; are leaves (their words are bytes and raw ints)
         (wasm/set! kind (tl_wbk b lo))
         ;; the record's slot 1 is `_wbLen`, a RAW byte length (program_runtime.vs THE WRITE BUFFER): never an edge —
         ;; a 4-aligned length inside the slab would pass tl_push_ref's block test and a DROP walk would decrement a
         ;; stranger (l24-d1, 2026-10-27: the LOST free of a record now drops what the record holds, tl_lost_free)
         (wasm/when (wasm/= kind 1)
           (wasm/return (tl_slots mode (tl_slots mode w b 0 1) b 2 (wasm/i32-load (wasm/+ b 16) :memory data))))
         (wasm/when (wasm/= kind 2)
           (wasm/return (tl_slots mode w b 0 (wasm/i32-load (wasm/+ b 16) :memory data))))
         (wasm/when kind (wasm/return w))
         ;; any other FORM block: its slots
         (wasm/when (tl_formp b lo)
           (wasm/return (tl_slots mode w b 0 (wasm/i32-load (wasm/+ b 16) :memory data))))
         ;; L24: a RAW frame (an IR node, an analyzer frame: the FORM mark and the typekey's complement, any typekey) is
         ;; walked when held — a reference in its slots is held with it — and stays unfreeable (tl_freeable: leak over
         ;; UAF). Its raw words (slot indices, flags, negative ids) are skipped by tl_push_ref's block test (tl_desc's range,
         ;; alignment and page checks; in the HOLD walk, tl_ref_shaped's first guards at the push and tl_desc at the
         ;; pop). MEASURED before (.work/l24/chain5-fp1, the corpus compiled by the scoped pair): a
         ;; value form a kernel row stored into an IR node (mkthunk's 'list', the desugar rows' children) was freed at its
         ;; scope's close under the kept root, and the reused block closed a cycle — every compile exhausted the stack
         (wasm/when (tl_rawformp b lo)
           (wasm/return (tl_slots mode w b 0 (wasm/i32-load (wasm/+ b 16) :memory data))))
         ;; a binary (TALLY_BIN_CID_LO) and an exact number (tl_exact_num) are leaves with no edge, as a string leaf is
         (wasm/when (wasm/zero? (wasm/bit-or (wasm/bit-or (rt_leaf_scalar b) (wasm/= c64 (wasm/global-get TALLY_BIN_CID_LO)))
                                             (tl_exact_num lo)))
           (tl_unknown_note b))
         w))
     ;; DIAGNOSTIC (perf-1brc 2026-10-25: name the kinds the walk holds as leaves — a block of an unknown kind is held
     ;; but what it references is not, so a unit's toss frees those under the holder): the unknown count, and the first
     ;; 64 such blocks noted in the alloc-trace ring's records 0..63 (alloc.vs W7DBG_REC0, an observation band no module
     ;; writes while that trace is unarmed — never arm both): [offset][word @0][word @256 when inside memory][class].
     ;; vs-mesh prints them under VS_MESH_TALLY_STATS=1.
     (wasm/defn- tl_unknown_note {:return :none} [b]
       (wasm/let [k :- :i32 (wasm/atomic-rmw-add :i32 (wasm/global-get TALLY_CNT_UNKNOWN_OFF) 1)
               r :- :i32 0]
         (wasm/when (wasm/>=u k 64) (wasm/return))
         (wasm/set! r (wasm/+ 53328 (wasm/shl k 4)))
         (wasm/i32-store r b :memory data)
         (wasm/i32-store (wasm/+ r 4) (wasm/i32-load b :memory data) :memory data)
         (wasm/i32-store (wasm/+ r 8)
                         (wasm/if (wasm/<u b (wasm/- (rt_mem_end) 264)) (wasm/i32-load (wasm/+ b 256) :memory data) -1)
                         :memory data)
         (wasm/i32-store (wasm/+ r 12) (read_class_idx (page_of b)) :memory data)))

     ;; ── the zero queue: [off][epoch] entries in its own region (eve's retire queue: [{:offsets :epoch}]; bit 31 of off:
     ;; release as a leaf); bit 31 of TALLY_ZQ_N_OFF is the lock. A block keeps ONE entry while QUEUED; one taken back and
     ;; dropped again keeps that entry, and its TAKEN flag has the flush re-queue it at the epoch then — so it is judged by
     ;; its LAST zero, never by the older stamp ──
     (wasm/defn- tl_zq_base []
       (wasm/let [base :- :i32 (wasm/atomic-load :i32 (wasm/global-get TALLY_ZQ_BASE_OFF))
               prev :- :i32 0]
         (wasm/when (wasm/not= base 0) (wasm/return base))
         (wasm/set! base (claim_low 1))
         (wasm/when (wasm/< base 0) (wasm/return -1))
         (wasm/set! prev (wasm/atomic-rmw-cas :i32 (wasm/global-get TALLY_ZQ_BASE_OFF) 0 base))
         (wasm/if (wasm/= prev 0) base prev)))

     ;; take the queue lock: answers the count n (the lock is then held), or -1 after `spin` tries
     (wasm/defn- tl_zq_lock [spin]
       (wasm/let [n :- :i32 0
               tries :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/set! n (wasm/atomic-load :i32 (wasm/global-get TALLY_ZQ_N_OFF)))
             (wasm/when (wasm/= (wasm/bit-and n (wasm/global-get TALLY_LOCK_BIT)) 0)
               (wasm/when (wasm/= (wasm/atomic-rmw-cas :i32 (wasm/global-get TALLY_ZQ_N_OFF) n
                                                       (wasm/bit-or n (wasm/global-get TALLY_LOCK_BIT))) n)
                 (wasm/return n)))
             (wasm/set! tries (wasm/+ tries 1))
             (wasm/br-if d (wasm/>=u tries spin))
             (wasm/br l)))
         -1))

     ;; queue x (an offset, bit 31 the leaf flag); a put the queue refuses is PENDED by the enqueues below (D59,
     ;; THE PENDING-ZERO STACK): the block keeps QUEUED, gains PENDED, and its entry waits on the pending chain
     ;; for the next flush's drain — the caller takes QUEUED back only when a pend itself is refused (no chunk
     ;; could be made: the allocator's own refusal), the one counted leak that remains
     ;; THE PARK EPOCH (above): a block's EPOCH column := ep, on EVERY class (the column layout closes class 15
     ;; too — in row form its @24 word was BIRTH_HI and could not be stamped); no-descriptor blocks untouched
     (wasm/defn- tl_park_d [b]
       (tl_desc b))
     ;; the stamp takes the block's descriptor d and its geometry n (tl_dn) from the caller — T1 item 2: every enqueuer
     ;; (tl_drop_yd, the flush's re-queue, tally_retire) holds both; before, the enqueue re-derived the descriptor (a
     ;; second tl_desc of the block the caller had just changed) and its page
     (wasm/defn- tl_park_stamp_d {:return :none} [d n ep]
       (wasm/when d (wasm/atomic-store :i32 (tl_col_n d n (wasm/global-get TL_COL_EPOCH)) ep)))
     ;; 1 when an entry stamped ep is stale for b: a block whose park stamp names another epoch
     (wasm/defn- tl_park_stale [b ep]
       (wasm/let [d :- :i32 (tl_park_d b)]
         (wasm/when (wasm/zero? d) (wasm/return 0))
         (wasm/not= (wasm/atomic-load :i32 (tl_col d (wasm/global-get TL_COL_EPOCH))) ep)))
     ;; x's descriptor dd (0: none, no stamp) and its geometry dn (tl_dn) come from the caller (T1 item 2). The stamp is
     ;; written while the queue lock is held, exactly where the old tl_enqueue's tl_park_stamp wrote it
     ;; the queue put, shared by the enqueue and the pending drain: 1 when x is queued at epoch ep, 0 when the
     ;; queue refuses (its base unclaimable, the lock spun out, or the queue full) — a refusal here counts
     ;; nothing and stamps nothing; answering it is the caller's (the enqueue pends, the drain keeps the entry)
     (wasm/defn- tl_zq_put_d [x dd dn ep]
       (wasm/let [base :- :i32 (tl_zq_base)
               n :- :i32 0
               e :- :i32 0]
         (wasm/when (wasm/< base 0) (wasm/return 0))
         (wasm/set! n (tl_zq_lock (wasm/global-get TALLY_SPIN)))
         (wasm/when (wasm/< n 0) (wasm/return 0))
         (wasm/when (wasm/>=u n (wasm/global-get TALLY_ZQ_CAP))
           (wasm/atomic-store :i32 (wasm/global-get TALLY_ZQ_N_OFF) n)
           (wasm/return 0))
         (wasm/set! e (wasm/+ base (wasm/shl n 3)))
         (wasm/i32-store e x :memory data)
         (wasm/i32-store (wasm/+ e 4) ep :memory data)
         (tl_park_stamp_d dd dn ep)   ;; THE PARK EPOCH: stamp and entry agree
         (wasm/atomic-store :i32 (wasm/global-get TALLY_ZQ_N_OFF) (wasm/+ n 1))
         1))
     (wasm/defn- tl_enqueue_d [x dd dn]
       (wasm/if (wasm/= (tl_zq_put_d x dd dn (retire_epoch_current)) 0)
         (tl_zp_pend_d x dd dn)   ;; the queue refused: pend (D59-ENQ, perfb 2026-11-26 — the arms were swapped: a put that QUEUED was pended too, one that was refused answered 1 with no entry)
         1))
     ;; THE SPIKE, U1_DERIVE OFF (T1 item 2 reverted): 22f1b1c132^ tally.vs:955-957 and 963-981 verbatim — the enqueue
     ;; re-derives x's descriptor for its park stamp (tl_park_d) and the stamp's page (tl_col). Called only by the OFF
     ;; bodies (tl_drop_y_u0, tl_drop_yd_u0, tally_retire's OFF tail) and the flush's OFF re-queues
     (wasm/defn- tl_park_stamp_u0 {:return :none} [b ep]
       (wasm/let [d :- :i32 (tl_park_d b)]
         (wasm/when d (wasm/atomic-store :i32 (tl_col d (wasm/global-get TL_COL_EPOCH)) ep))))
     (wasm/defn- tl_zq_put_u0 [x ep]
       (wasm/let [base :- :i32 (tl_zq_base)
               n :- :i32 0
               e :- :i32 0]
         (wasm/when (wasm/< base 0) (wasm/return 0))
         (wasm/set! n (tl_zq_lock (wasm/global-get TALLY_SPIN)))
         (wasm/when (wasm/< n 0) (wasm/return 0))
         (wasm/when (wasm/>=u n (wasm/global-get TALLY_ZQ_CAP))
           (wasm/atomic-store :i32 (wasm/global-get TALLY_ZQ_N_OFF) n)
           (wasm/return 0))
         (wasm/set! e (wasm/+ base (wasm/shl n 3)))
         (wasm/i32-store e x :memory data)
         (wasm/i32-store (wasm/+ e 4) ep :memory data)
         (tl_park_stamp_u0 (wasm/bit-and x (wasm/global-get TALLY_LOW31)) ep)   ;; THE PARK EPOCH: stamp and entry agree
         (wasm/atomic-store :i32 (wasm/global-get TALLY_ZQ_N_OFF) (wasm/+ n 1))
         1))
     (wasm/defn- tl_enqueue_u0 [x]
       (wasm/if (wasm/= (tl_zq_put_u0 x (retire_epoch_current)) 0)
         (tl_zp_pend_u0 x)   ;; the queue refused: pend (D59-ENQ, perfb 2026-11-26 — the arms were swapped: a put that QUEUED was pended too, one that was refused answered 1 with no entry)
         1))

     ;; ── D59: THE PENDING-ZERO STACK ──
     ;; A zero the queue refuses is pended, not leaked. The entry is ONE word (x, as a queue entry's first word)
     ;; in a chunk of the tally's own chunk form ([older][n][outer][cap][entries…]), on a chain whose newest
     ;; chunk is this thread's ThreadUnsafe_TALLY_PEND. The block's park stamp is written at its zero, in its
     ;; EPOCH column, exactly as a queue put writes it — while PENDED nothing else writes that column, so the
     ;; column is the entry's epoch of record and no second word is carried. QUEUED (the caller's, set before
     ;; the enqueue) STAYS set and PENDED joins it: the block has ONE live entry, on the chain. State lives in
     ;; the tally's own structures and the block's own descriptor — no journal, no scan (the drain walks its
     ;; own chain's entries, as every worklist consumer in this file walks its own), no header counter (the
     ;; chain's n is a chunk's own word, as a worklist's is), no arena. The chain is drained by tl_zp_drain
     ;; inside this thread's next tl_flush_run; tally_thread_release splices what is left onto the shared
     ;; stack at TALLY_ZP_HEAD_OFF, which any thread's drain pops whole — a chain changes owners only through
     ;; that one CAS or that one xchg, so exactly one drain walks a chain at a time.
     ;; a chunk for the pending chain, or 0: tl_wchunk's form without its trap — a staged chunk of the capacity
     ;; or a fresh tl_alloc. The slots are NOT zeroed (rule 12: scratch is fully overwritten by each use
     ;; before any read, never zeroed): a pending chunk is read by its slots only up to its count word, and
     ;; tl_zp_push writes slot n before it raises that count, so no stale word is ever read.
     (wasm/defn- tl_zp_chunk [older]
       (wasm/let [cls :- :i32 (wasm/if (wasm/zero? older) (wasm/global-get TALLY_CHUNK_FIRST_CLASS) (wasm/global-get TALLY_CHUNK_CLASS))
               cap :- :i32 0
               c :- :i32 0
               i :- :i32 0]
         (wasm/set! cap (wasm/shr-u (wasm/- (class_to_block_size cls) 16) 2))
         (wasm/set! c (tl_chunk_take cap))
         (wasm/when (wasm/zero? c) (wasm/set! c (tl_alloc cls)))
         (wasm/when (wasm/<= c 0) (wasm/return 0))
         (wasm/i32-store c older :memory data)
         (wasm/i32-store (wasm/+ c 4) 0 :memory data)
         (wasm/i32-store (wasm/+ c 8) 0 :memory data)
         (wasm/i32-store (wasm/+ c 12) cap :memory data)
         c))
     ;; push x on this thread's pending chain; 0 only when no chunk could be made (the allocator's own refusal:
     ;; tl_alloc answered <= 0). Single-threaded by construction — the chain is this instance's until release
     (wasm/defn- tl_zp_push [x]
       (wasm/let [c :- :i32 (wasm/global-get ThreadUnsafe_TALLY_PEND)
               n :- :i32 0]
         (wasm/when (wasm/not= c 0)
           (wasm/set! n (wasm/i32-load (wasm/+ c 4) :memory data))
           (wasm/when (wasm/>=u n (wasm/i32-load (wasm/+ c 12) :memory data))
             (wasm/set! c 0)))
         (wasm/when (wasm/zero? c)
           (wasm/set! c (tl_zp_chunk (wasm/global-get ThreadUnsafe_TALLY_PEND)))
           (wasm/when (wasm/zero? c) (wasm/return 0))
           (wasm/global-set ThreadUnsafe_TALLY_PEND c)
           (wasm/set! n 0))
         (wasm/i32-store (wasm/+ (wasm/+ c 16) (wasm/shl n 2)) x :memory data)
         (wasm/i32-store (wasm/+ c 4) (wasm/+ n 1) :memory data)
         1))
     ;; THE REFUSED PEND FLUSHES AND RETRIES (2026-12-03, coordinator): a pend whose chunk the allocator refuses was the
     ;; one counted leak left on the zero path (TALLY_CNT_OVF_OFF, header-map.vs 151 — the queue-full refusal itself has
     ;; been pended, not leaked, since D59). Outside a flush, the refusal now runs the GATED flush (tl_flush_run 0: one
     ;; round of what is already 2 epochs behind the oldest pinned reader, the epoch never moved — the write path's own
     ;; post-swap flush and the sweep row, run at any program point) and asks for the chunk once more: the blocks that round
     ;; frees are the allocator's again. Inside a flush (ThreadUnsafe_TALLY_FLUSHING: a round's child drop, the drain) the
     ;; flush cannot re-enter, so the refusal is counted as before. Nothing is scanned, nothing is kept aside: the flush is
     ;; THE TALLY's own (docs/memory-model.md §THE TALLY), the push its own chunk. MEASURED before: not measured on a built
     ;; pair (the coordinator's order, 2026-12-03 ~12:30 PM ET: edit only, a timing was running); read from tl_zp_pend_d /
     ;; tl_zp_pend_u0, whose second refusal arm counted the leak with no retry
     (wasm/defn- tl_zp_push_retry [x]
       (wasm/when (tl_zp_push x) (wasm/return 1))
       (wasm/when (wasm/global-get ThreadUnsafe_TALLY_FLUSHING) (wasm/return 0))
       (wasm/drop (tl_flush_run 0))
       (tl_zp_push x))
     ;; pend x's zero (D59): stamp first (the zero's own epoch), PENDED on, then the entry — a drain can only
     ;; ever see an entry whose stamp and claim bit are already written. 1 pended; 0 only when x has no
     ;; descriptor to claim (no enqueue caller reaches it: every one holds d) or no chunk could be made even after
     ;; the gated flush (tl_zp_push_retry) — both counted here, as the refusal they replace was
     (wasm/defn- tl_zp_pend_d [x dd dn]
       (wasm/when (wasm/zero? dd) (tl_cnt (wasm/global-get TALLY_CNT_OVF_OFF) 1) (wasm/return 0))
       (tl_park_stamp_d dd dn (retire_epoch_current))
       (wasm/drop (tl_set_flag_n dd dn (wasm/global-get TALLY_F_PENDED)))
       (wasm/when (wasm/zero? (tl_zp_push_retry x))
         (wasm/drop (tl_take_flag_n dd dn (wasm/global-get TALLY_F_PENDED)))
         (tl_cnt (wasm/global-get TALLY_CNT_OVF_OFF) 1)
         (wasm/return 0))
       1)
     (wasm/defn- tl_zp_pend_u0 [x]
       (wasm/let [d :- :i32 (tl_park_d (wasm/bit-and x (wasm/global-get TALLY_LOW31)))]
         (wasm/when (wasm/zero? d) (tl_cnt (wasm/global-get TALLY_CNT_OVF_OFF) 1) (wasm/return 0))
         (tl_park_stamp_u0 (wasm/bit-and x (wasm/global-get TALLY_LOW31)) (retire_epoch_current))
         (wasm/drop (tl_set_flag d (wasm/global-get TALLY_F_PENDED)))
         (wasm/when (wasm/zero? (tl_zp_push_retry x))
           (wasm/drop (tl_take_flag d (wasm/global-get TALLY_F_PENDED)))
           (tl_cnt (wasm/global-get TALLY_CNT_OVF_OFF) 1)
           (wasm/return 0))
         1))

     ;; ── hold / drop ──
     ;; one holder gains b (the store rule): a CAS on b's COUNT word (a counted block), or a CAS that takes PUB on its
     ;; FLAGS word and then the count's add (an uncounted one). Answers 1 when b became counted here (its edges must be
     ;; held), 0 when b was held without that (a counted block's add; a permanent block, or no block: nothing to hold), and
     ;; -1 when the hold is REFUSED — the block is being freed (claimed by a flush: CDEAD) or the allocator calls it free:
     ;; the caller holds a dangling reference and must record nothing (THE REFUSED HOLD, below tally_hold). leaf: b is held
     ;; as a leaf (its LEAF flag set with PUB: no edge of it is ever read)
     (wasm/defn- tl_hold_one [b leaf]
       (tl_hold_one_d b (tl_desc b) leaf))
     ;; the same, with b's descriptor d in hand (tally_hold computes it once: before, the block's descriptor was derived
     ;; twice per hold — tl_is_block's and this one's — and the answer never differed)
     ;; T1 (1BRC Unit 1): the page geometry n is derived once here (tl_dn), not once per field (items 1-2)
     (wasm/defn- tl_hold_one_d [b d leaf]
       (wasm/when (wasm/zero? d) (wasm/return 0))
       (tl_hold_one_dn b d (tl_dn d) leaf))
     ;; T3 (2026-12-03): the same with d's geometry n = tl_dn(d) in hand too — tl_hold_one_d's body from its (tl_dn d) on,
     ;; unchanged; a caller that already holds n (tally_scope_close's vn) passes it instead of a second tl_dn. Exact: tl_dn's
     ;; inputs are the page's CLASS_IDX and TOTAL_BLOCKS, written once at mint (the T1 note at tl_dn_pg)
     ;; P, 2026-12-09: the FLAGS and COUNT fields' addresses once for a bitmap class (n >= 0: d + n * 4 * col, tl_col_n's
     ;; arm), and the counted and publish arms' tl_word_n / tl_count_word_n / tl_set_flag_n / tl_ccas_n / tl_fcas_n
     ;; written out over them; class 15 (n -1) asks tl_col at each access, as tl_col_n did — the same atomics on the same
     ;; words in the same order (the refusal and the publish-add loop keep the calls). MEASURED before on pair
     ;; 220fc409133a1236, stored-map2 (/dev/shm/p-prof/Gsm.data): the accessors under tl_hold_one_dn 49 of 3,583 samples
     (wasm/defn- tl_hold_one_dn [b d n leaf]
       (wasm/let [t :- :i32 0
               c :- :i32 0
               nt :- :i32 0
               k :- :i32 0
               fa :- :i32 (wasm/+ d (wasm/* (wasm/* n 4) (wasm/global-get TL_COL_FLAGS)))
               ca :- :i32 (wasm/+ d (wasm/* (wasm/* n 4) (wasm/global-get TL_COL_COUNT)))]
         (wasm/when (wasm/zero? d) (wasm/return 0))
         (wasm/block done
           (wasm/loop again
             (wasm/set! t (wasm/atomic-load :i32 (wasm/if (wasm/< n 0) (tl_col d (wasm/global-get TL_COL_FLAGS)) fa)))
             (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_PUB))
               (wasm/set! c (wasm/atomic-load :i32 (wasm/if (wasm/< n 0) (tl_col d (wasm/global-get TL_COL_COUNT)) ca)))
               (wasm/when (wasm/= c (wasm/global-get TALLY_CPERM)) (wasm/return 0))
               ;; claimed by a flush: the block is being freed, so a hold of it is a dangling reference in the caller
               (wasm/when (wasm/= c (wasm/global-get TALLY_CDEAD))
                 (tl_cnt (wasm/global-get TALLY_CNT_UNHELD_OFF) 1)
                 (wasm/return -1))
               ;; a parked 0 is TAKEN BACK to 1. While its entry is still queued, TAKEN goes on FIRST — a flush that then
               ;; sees the block at 0 (dropped again) sees TAKEN, and re-queues that entry at the epoch then
               (wasm/when (wasm/zero? c)
                 (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_QUEUED))
                   (wasm/drop (tl_set_flag_n d n (wasm/global-get TALLY_F_TAKEN)))))
               (wasm/br-if again (wasm/not= (wasm/atomic-rmw-cas :i32 (wasm/if (wasm/< n 0) (tl_col d (wasm/global-get TL_COL_COUNT)) ca)
                                              c (tl_inc c))
                                            c))
               (wasm/when (wasm/zero? c) (tl_cnt_a (wasm/global-get TALLY_CNT_TAKEN_OFF) 1))
               (tl_cnt_a (wasm/global-get TALLY_CNT_HOLDS_OFF) 1)
               (wasm/return 0))
             ;; uncounted: a hold of a block the allocator calls free (or a foreign free has queued: PENDING) is a dangling
             ;; reference in the caller — refused, counted.
             ;; T1 item 6 (PLANS.md Area 3): asked only when t lacks LOGGED. LOGGED is set by tl_log_note right after
             ;; alloc_block hands the block out and cleared by tl_forget, which every free runs BEFORE its dispatch
             ;; (alloc.vs free_block_off; a foreign free resets the descriptor before it publishes PENDING), so a t read with
             ;; LOGGED set is a block allocated and not freed since. The fcas below compares the WHOLE flags word: a free
             ;; that clears LOGGED after this read fails it, and the retry reads t without LOGGED and asks the allocator. (A
             ;; free and a re-allocation the same log notes again in between give back the same word — that ABA was already
             ;; open between the allocator's answer and the fcas; it is marginally wider now — the free-to-realloc gap, which the
             ;; allocator's answer used to refuse — with the same failure kind: both need a caller already holding a dangling
             ;; reference.) tally_log_close frees on the same
             ;; implication
             (wasm/when (wasm/zero? (wasm/bit-and t (wasm/global-get TALLY_F_LOGGED)))
               (wasm/when (wasm/= (alloc_kstat_block_free b) 1)
                 (tl_cnt (wasm/global-get TALLY_CNT_UNHELD_OFF) 1)
                 (wasm/return -1)))
             ;; PUBLISH: whoever's CAS takes PUB holds the edges; its count follows. THE LOG'S HOLD: a block an open log
             ;; notes was kept by that log; from its first holder on, the log holds it as a count — 2, the holder's and the
             ;; log's — which the noting log's close drops (tally_log_close)
             (wasm/set! nt (wasm/bit-or t (wasm/global-get TALLY_F_PUB)))
             (wasm/when leaf (wasm/set! nt (wasm/bit-or nt (wasm/global-get TALLY_F_LEAF))))
             (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_LOGGED))
               (wasm/set! nt (wasm/bit-or nt (wasm/global-get TALLY_F_LOGHELD))))
             (wasm/br-if again (wasm/not= (wasm/atomic-rmw-cas :i32 (wasm/if (wasm/< n 0) (tl_col d (wasm/global-get TL_COL_FLAGS)) fa)
                                            t nt)
                                          t))
             ;; D58 MOVE 1 (E7): the publish arm decides on the COUNT word, the same word the flush claims with --
             ;; CAS 0 -> k (k = 2 when the LOGGED/log-hold case applies, else 1: the two values the rmw-add this
             ;; replaces could produce from a legitimate uncounted 0). No pre-check anywhere: this CAS and the
             ;; flush's claim CAS (0 -> CDEAD) serialize on one word; exactly one wins.
             (wasm/set! k (wasm/if (wasm/bit-and t (wasm/global-get TALLY_F_LOGGED)) 2 1))
             (wasm/set! c (wasm/atomic-rmw-cas :i32 (wasm/if (wasm/< n 0) (tl_col d (wasm/global-get TL_COL_COUNT)) ca) 0 k))
             (wasm/when (wasm/not= c 0)
               (wasm/when (wasm/= c (wasm/global-get TALLY_CDEAD))
                 ;; claimed by a flush: undo this call's flags-CAS -- only while the count still reads CDEAD
                 ;; (S4's re-verify) and only if the flags word still equals the word this call installed --
                 ;; then answer REFUSED, the counted arm's contract.
                 (wasm/when (wasm/= (tl_count_word_n d n) (wasm/global-get TALLY_CDEAD))
                   (wasm/drop (tl_fcas_n d n nt t)))
                 (tl_cnt_a (wasm/global-get TALLY_CNT_UNHELD_OFF) 1)
                 (wasm/return -1))
               ;; (a non-CDEAD nonzero c is a counted-arm take-back 0 -> 1 that landed after this call set PUB: the
               ;; count transition out of 0 DID happen and that holder relies on the publisher walking the edges, so
               ;; the publish stands -- it is not refused.) THIS HOLDER'S k IS ADDED to the count that stands (W4,
               ;; 2026-11-22): the publish arm returned here without it, so a block two threads held at once — a
               ;; worker settling its result while the caller's join held the same value — kept one hold too few, was
               ;; parked and freed while a holder still read it, and a freed parent's children were dropped a second
               ;; time. MEASURED (vs/specs/fold-fix/cohost-parfuse LOG, 2026-11-22): vanilla_main, VS_F6=0, 4 workers
               ;; on CP14: 4 of 30 runs wrong or thrown, the first UNHELD tick a drop of a block with PUB clear or count
               ;; 0; 1 worker 0 of 30. The old arm's rmw-add (tl_hold_one_d_u0) never lost it; D58 MOVE 1's CAS did.
               ;; The same loop as the counted arm: a count back at 0 meanwhile is a take-back (TAKEN while queued);
               ;; CDEAD is a flush's claim — refused, as above.
               (wasm/block added
                 (wasm/loop more
                   (wasm/br-if added (wasm/= c (wasm/global-get TALLY_CPERM)))
                   (wasm/when (wasm/= c (wasm/global-get TALLY_CDEAD))
                     (tl_cnt_a (wasm/global-get TALLY_CNT_UNHELD_OFF) 1)
                     (wasm/return -1))
                   (wasm/when (wasm/zero? c)
                     (wasm/when (wasm/bit-and (tl_word_n d n) (wasm/global-get TALLY_F_QUEUED))
                       (wasm/drop (tl_set_flag_n d n (wasm/global-get TALLY_F_TAKEN)))))
                   (wasm/br-if added (wasm/= (tl_ccas_n d n c (wasm/if (wasm/= k 2) (tl_inc (tl_inc c)) (tl_inc c))) c))
                   (wasm/set! c (tl_count_word_n d n))
                   (wasm/br more))))
             (tl_cnt_a (wasm/global-get TALLY_CNT_PUBLISHED_OFF) 1)
             (wasm/return 1)))
         0))

     ;; THE SPIKE, U1_DERIVE OFF: 22f1b1c132^ tally.vs:990-1035 verbatim — the hold of one block with a page derivation
     ;; per field access (tl_word / tl_count_word / tl_set_flag / tl_ccas / tl_fcas / tl_col: items 1-2 reverted), the
     ;; allocator's free check asked of EVERY uncounted block (item 6 reverted: LOGGED skips nothing) and HOLDS / TAKEN /
     ;; PUBLISHED counted always (tl_cnt: item 7 reverted). Reached only from tl_hold_d_u0
     (wasm/defn- tl_hold_one_u0 [b leaf]
       (tl_hold_one_d_u0 b (tl_desc b) leaf))
     (wasm/defn- tl_hold_one_d_u0 [b d leaf]
       (wasm/let [t :- :i32 0
               c :- :i32 0
               nt :- :i32 0]
         (wasm/when (wasm/zero? d) (wasm/return 0))
         (wasm/block done
           (wasm/loop again
             (wasm/set! t (tl_word d))
             (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_PUB))
               (wasm/set! c (tl_count_word d))
               (wasm/when (wasm/= c (wasm/global-get TALLY_CPERM)) (wasm/return 0))
               (wasm/when (wasm/= c (wasm/global-get TALLY_CDEAD))
                 (tl_cnt (wasm/global-get TALLY_CNT_UNHELD_OFF) 1)
                 (wasm/return -1))
               (wasm/when (wasm/zero? c)
                 (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_QUEUED))
                   (wasm/drop (tl_set_flag d (wasm/global-get TALLY_F_TAKEN)))))
               (wasm/br-if again (wasm/not= (tl_ccas d c (tl_inc c)) c))
               (wasm/when (wasm/zero? c) (tl_cnt (wasm/global-get TALLY_CNT_TAKEN_OFF) 1))
               (tl_cnt (wasm/global-get TALLY_CNT_HOLDS_OFF) 1)
               (wasm/return 0))
             (wasm/when (wasm/= (alloc_kstat_block_free b) 1)
               (tl_cnt (wasm/global-get TALLY_CNT_UNHELD_OFF) 1)
               (wasm/return -1))
             (wasm/set! nt (wasm/bit-or t (wasm/global-get TALLY_F_PUB)))
             (wasm/when leaf (wasm/set! nt (wasm/bit-or nt (wasm/global-get TALLY_F_LEAF))))
             (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_LOGGED))
               (wasm/set! nt (wasm/bit-or nt (wasm/global-get TALLY_F_LOGHELD))))
             (wasm/br-if again (wasm/not= (tl_fcas d t nt) t))
             (wasm/drop (wasm/atomic-rmw-add :i32 (tl_col d (wasm/global-get TL_COL_COUNT))
                                             (wasm/if (wasm/bit-and t (wasm/global-get TALLY_F_LOGGED)) 2 1)))
             (tl_cnt (wasm/global-get TALLY_CNT_PUBLISHED_OFF) 1)
             (wasm/return 1)))
         0))

     ;; hold v and, through the blocks it makes counted, everything they reference (an explicit worklist: no recursion
     ;; depth bound on a long list or a deep tree). Answers 1 when v is held, 0 when v is no block or the hold is REFUSED.
     ;; THE REFUSED HOLD (Act 5 BUILD 3b, the K0 custody lane's named defect, claude/mm-p2-k0-custody a9eee5baf): a hold of
     ;; a block being freed (CDEAD) or one the allocator calls free takes no count — and answered 1 all the same, so
     ;; every caller that records what it holds (a scope's keep slot, a carry slot, a side row) recorded the dangling
     ;; value and dropped it later: on whatever block then sat at that address, the free of an unrelated LIVE block. Now the
     ;; refusal is answered, and a recording caller records nothing for it — a leak at worst, never a use-after-free
     ;; (rule 12). MEASURED before (vs/wasm-threads/tests/kernel_direct_refused_hold.py, shipped kernel 04b40e25,
     ;; 2026-10-31 11:55 AM ET): 0/5 — each recording caller freed the live block later handed out at the refused address
     ;; THE SPIKE (header-map.vs U1_OFF 972): U1_DERIVE set -> tl_hold_d_u0, 22f1b1c132^'s hold; clear (the default) ->
     ;; Unit 1's tl_hold_d, unchanged. ON pays one plain load of the boot-written mode line per hold (the walk's per-edge
     ;; holds inside tl_hold_d read nothing). tally_scope_close's handover arm picks between the two itself, on the mask
     ;; it already loaded. Fixed for the run (boot.vs enc-policy!, before the first form and any worker): every hold of
     ;; the run takes one arm; both write the same flags and counts the same way, so neither leaves a state the other
     ;; could not read
     (wasm/defn tally_hold {:export true} [v]
       (tl_hold_dv v (tl_desc v)))
     ;; T3 (2026-12-03): tally_hold with v's descriptor d = tl_desc(v) in hand (0: no block) — tally_hold's own body from its
     ;; d on, unchanged, THE SPIKE's choice included (U1_DERIVE set: tl_hold_d_u0; clear: tl_hold_d). An operation that
     ;; already derived d for its own tests (a keep's skip test, a store's flag reads, a release's) holds through this
     ;; instead of tally_hold, which derived d again. Exact under THE DESCRIPTOR'S STABILITY (S1): the operation holds v
     ;; from its derivation to this hold, so tl_desc(v) here is the d it passes. As T1 item 5 kept the close's vd in both
     ;; arms of the spike, the shared d is this lever's, not a U1 item's: OFF still runs 22f1b1c132^'s hold body on it
     (wasm/defn- tl_hold_dv [v d]
       (wasm/if (wasm/bit-and (wasm/i32-load (wasm/global-get U1_OFF) :memory data) (wasm/global-get U1_DERIVE))
         (tl_hold_d_u0 v d)
         (tl_hold_d v d)))
     ;; THE SPIKE, U1_DERIVE OFF: 22f1b1c132^ tally.vs:1046-1084's tally_hold body from its d on, verbatim but for the walk
     ;; mode TALLY_HOLD_U0 (the push filter is tl_desc's, item 4 reverted) and the _u0 one-block holds
     (wasm/defn- tl_hold_d_u0 [v d]
       (wasm/let [wl :- :i32 0
               x :- :i32 0
               b :- :i32 0
               n :- :i32 0
               old :- :i32 0
               h :- :i32 0]
         ;; no block: a per-thread scratch address traps (c-speed U2.1 K5, eve.vs _pscr_backstop); any other word holds nothing
         (wasm/when (wasm/zero? d) (_pscr_backstop v) (wasm/return 0))
         (wasm/set! h (tl_hold_one_d_u0 v d 0))
         (wasm/when (wasm/< h 0) (wasm/return 0))   ;; refused: nothing held, reported
         (wasm/when (wasm/zero? h) (wasm/return 1))
         (wasm/set! wl (tl_edges v 0 (wasm/global-get TALLY_HOLD_U0)))
         (wasm/when (wasm/zero? wl) (wasm/return 1))
         (wasm/block done
           (wasm/loop step
             (wasm/set! n (wasm/i32-load (wasm/+ wl 4) :memory data))
             (wasm/when (wasm/= n 0)
               (wasm/set! old (wasm/i32-load wl :memory data))
               (wasm/br-if done (wasm/= old 0))
               (tl_chunk_give wl)   ;; U5.9 4′: drained to n = 0 here
               (wasm/set! wl old)
               (wasm/br step))
             (wasm/set! n (wasm/- n 1))
             (wasm/i32-store (wasm/+ wl 4) n :memory data)
             (wasm/set! x (wasm/i32-load (wasm/+ (wasm/+ wl 16) (wasm/shl n 2)) :memory data))
             (wasm/set! b (wasm/bit-and x (wasm/global-get TALLY_LOW31)))
             (wasm/when (wasm/= (tl_hold_one_u0 b (wasm/bit-and x (wasm/global-get TALLY_LEAF_FLAG))) 1)   ;; not a refused edge's
               (wasm/when (wasm/zero? (wasm/bit-and x (wasm/global-get TALLY_LEAF_FLAG)))
                 (wasm/set! wl (tl_edges b wl (wasm/global-get TALLY_HOLD_U0)))))
             (wasm/br step)))
         (tl_chunk_give wl)   ;; U5.9 4′: the last chunk, drained
         1))
     ;; tally_hold with v's descriptor d in hand (0: no block). T1 item 5: tally_scope_close derived it once for its skip
     ;; test, its hold and its drop (before: three tl_desc of the same block)
     (wasm/defn- tl_hold_d [v d]
       ;; no block: a per-thread scratch address traps (c-speed U2.1 K5, eve.vs _pscr_backstop); any other word holds nothing
       (wasm/when (wasm/zero? d) (_pscr_backstop v) (wasm/return 0))
       (tl_hold_dn v d (tl_dn d)))
     ;; T3 (2026-12-03): tl_hold_d with d's geometry n = tl_dn(d) in hand (tally_scope_close's vn): tl_hold_d's body, the
     ;; root's one-block hold given n (tl_hold_one_dn) instead of deriving it again. The walk's per-edge holds are other
     ;; blocks and derive their own, as before
     (wasm/defn- tl_hold_dn [v d n]
       (wasm/let [wl :- :i32 0
               x :- :i32 0
               b :- :i32 0
               k :- :i32 0
               old :- :i32 0
               h :- :i32 0]
         ;; no block: a per-thread scratch address traps (c-speed U2.1 K5, eve.vs _pscr_backstop); any other word holds nothing
         (wasm/when (wasm/zero? d) (_pscr_backstop v) (wasm/return 0))
         (wasm/set! h (tl_hold_one_dn v d n 0))
         (wasm/when (wasm/< h 0) (wasm/return 0))   ;; refused: nothing held, reported
         (wasm/when (wasm/zero? h) (wasm/return 1))
         ;; the worklist starts empty (tl_push makes its chunk): a block with no edge — a fresh keep block, a leaf — costs
         ;; no allocation (T1 item 4's filter, tl_ref_shaped, can push a raw in-page word of a FORM slot that the pop's
         ;; tl_desc then refuses: such a block costs one chunk and holds nothing more). MEASURED before (L24 R6, fuel samples of the port gate's window): 2 of 12 in this chunk's alloc/free
         (wasm/set! wl (tl_edges v 0 (wasm/global-get TALLY_HOLD)))
         (wasm/when (wasm/zero? wl) (wasm/return 1))
         (wasm/block done
           (wasm/loop step
             (wasm/set! k (wasm/i32-load (wasm/+ wl 4) :memory data))
             (wasm/when (wasm/= k 0)
               (wasm/set! old (wasm/i32-load wl :memory data))
               (wasm/br-if done (wasm/= old 0))
               (tl_chunk_give wl)   ;; U5.9 4′: drained to k = 0 here
               (wasm/set! wl old)
               (wasm/br step))
             (wasm/set! k (wasm/- k 1))
             (wasm/i32-store (wasm/+ wl 4) k :memory data)
             (wasm/set! x (wasm/i32-load (wasm/+ (wasm/+ wl 16) (wasm/shl k 2)) :memory data))
             (wasm/set! b (wasm/bit-and x (wasm/global-get TALLY_LOW31)))
             (wasm/when (wasm/= (tl_hold_one b (wasm/bit-and x (wasm/global-get TALLY_LEAF_FLAG))) 1)   ;; not a refused edge's
               (wasm/when (wasm/zero? (wasm/bit-and x (wasm/global-get TALLY_LEAF_FLAG)))
                 (wasm/set! wl (tl_edges b wl (wasm/global-get TALLY_HOLD)))))
             (wasm/br step)))
         (tl_chunk_give wl)   ;; U5.9 4′: the last chunk, drained
         1))

     ;; one holder lets x go (bit 31: a leaf hold): a CAS on its COUNT word. k -> k-1; 1 -> 0 PARKS it: then QUEUED goes
     ;; on by one atomic OR, and whoever's OR finds it clear queues the block's one entry, stamped with the epoch now (at or
     ;; after the zero) — an entry still queued from an earlier parking serves instead (the take-back set TAKEN, so the
     ;; flush re-queues it at a later epoch). NOT descended. Answers 2 when it parked the block, 1 for any other drop, 0
     ;; for a drop of a hold never taken
     ;; THE SPIKE (header-map.vs U1_OFF 972): U1_DERIVE set -> tl_drop_y_u0, 22f1b1c132^'s drop, whole; clear (the
     ;; default) -> Unit 1's body below, unchanged. ON pays one plain load of the boot-written mode line per drop, before
     ;; anything else (the mask is fixed for the run: boot.vs enc-policy!, before the first form and any worker)
     (wasm/defn- tl_drop_y [x]
       (wasm/when (wasm/bit-and (wasm/i32-load (wasm/global-get U1_OFF) :memory data) (wasm/global-get U1_DERIVE))
         (wasm/return (tl_drop_y_u0 x)))
       (wasm/let [d :- :i32 (tl_desc (wasm/bit-and x (wasm/global-get TALLY_LOW31)))]
         (wasm/when (wasm/zero? d) (wasm/return 0))
         (tl_drop_yd x d (tl_dn d))))
     ;; T3 (2026-12-03): tl_drop_y x with d = tl_desc(x) in hand, for an operation that derived it for its own tests (a
     ;; store's container, a release's value). The same answer, by the same body: tl_drop_y's spike test first (U1_DERIVE
     ;; set: tl_drop_y_u0, which derives its own — 22f1b1c132^'s drop exactly), then its own arm with d. tl_drop_y derives
     ;; from x & LOW31; an x with bit 31 set (no holder names such a block — the bit is a worklist entry's LEAF flag) is
     ;; given to tl_drop_y itself, so d is only ever used where tl_desc(x) and tl_desc(x & LOW31) are the same call. Exact
     ;; under THE DESCRIPTOR'S STABILITY (S1): the caller holds x from its derivation to this drop
     (wasm/defn- tl_drop_dv [x d]
       (wasm/when (wasm/bit-and x (wasm/global-get TALLY_LEAF_FLAG)) (wasm/return (tl_drop_y x)))
       (wasm/when (wasm/bit-and (wasm/i32-load (wasm/global-get U1_OFF) :memory data) (wasm/global-get U1_DERIVE))
         (wasm/return (tl_drop_y_u0 x)))
       (wasm/when (wasm/zero? d) (wasm/return 0))
       (tl_drop_yd x d (tl_dn d)))
     ;; THE SPIKE, U1_DERIVE OFF: 22f1b1c132^ tally.vs:1087-1116 verbatim — a page derivation per field access (items 1-2
     ;; reverted), the enqueue's own tl_desc for its park stamp (tl_enqueue_u0: item 2 reverted), DROPS and ZEROS counted
     ;; always (item 7 reverted) — plus Area 2 A's ZPEND count exactly where tl_drop_yd keeps it (the flush gate is its
     ;; own switch, U1_FLUSHGATE; it reads ZPEND in either derive mode). Called by tl_drop_y (OFF) and tally_log_close's
     ;; OFF entries (whose own load already chose the mode)
     (wasm/defn- tl_drop_y_u0 [x]
       (wasm/let [b :- :i32 (wasm/bit-and x (wasm/global-get TALLY_LOW31))
               d :- :i32 0
               c :- :i32 0]
         (wasm/set! d (tl_desc b))
         (wasm/when (wasm/zero? d) (wasm/return 0))
         (wasm/when (wasm/zero? (wasm/bit-and (tl_word d) (wasm/global-get TALLY_F_PUB)))   ;; a hold never taken
           (tl_cnt (wasm/global-get TALLY_CNT_UNHELD_OFF) 1)
           (wasm/return 0))
         (wasm/block done
           (wasm/loop again
             (wasm/set! c (tl_count_word d))
             (wasm/when (wasm/= c (wasm/global-get TALLY_CPERM)) (wasm/return 1))
             (wasm/when (wasm/zero? c)
               (tl_cnt (wasm/global-get TALLY_CNT_UNHELD_OFF) 1)
               (wasm/return 0))
             (wasm/when (wasm/= c (wasm/global-get TALLY_CDEAD))
               (tl_cnt (wasm/global-get TALLY_CNT_UNHELD_OFF) 1)
               (wasm/return 0))
             (wasm/br-if again (wasm/not= (tl_ccas d c (wasm/- c 1)) c))))
         (tl_cnt (wasm/global-get TALLY_CNT_DROPS_OFF) 1)
         (wasm/when (wasm/not= c 1) (wasm/return 1))
         (tl_cnt (wasm/global-get TALLY_CNT_ZEROS_OFF) 1)
         (wasm/global-set ThreadUnsafe_TALLY_ZPEND (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_ZPEND) 1))   ;; the toss's gate (Area 2 A)
         (wasm/when (wasm/zero? (tl_set_flag d (wasm/global-get TALLY_F_QUEUED)))
           (wasm/when (wasm/zero? (tl_enqueue_u0 x))
             (wasm/drop (tl_take_flag d (wasm/global-get TALLY_F_QUEUED)))))
         2))
     ;; the same with x's descriptor d (non-zero) in hand: tl_drop_y_u0 from its d on. Its one caller is
     ;; tally_scope_close's handover arm under U1_DERIVE OFF — the close derived d once for its skip, hold and drop (T1
     ;; item 5, the HANDOVER's share, U1_HANDOVER), so derive OFF reverts only what is derive's: the per-field page
     ;; derivations, the enqueue's second tl_desc and the always-counted DROPS / ZEROS. A separate body, not a call from
     ;; tl_drop_y_u0, so the OFF drop pays no call 22f1b1c132^'s did not
     (wasm/defn- tl_drop_yd_u0 [x d]
       (wasm/let [c :- :i32 0]
         (wasm/when (wasm/zero? (wasm/bit-and (tl_word d) (wasm/global-get TALLY_F_PUB)))   ;; a hold never taken
           (tl_cnt (wasm/global-get TALLY_CNT_UNHELD_OFF) 1)
           (wasm/return 0))
         (wasm/block done
           (wasm/loop again
             (wasm/set! c (tl_count_word d))
             (wasm/when (wasm/= c (wasm/global-get TALLY_CPERM)) (wasm/return 1))
             (wasm/when (wasm/zero? c)
               (tl_cnt (wasm/global-get TALLY_CNT_UNHELD_OFF) 1)
               (wasm/return 0))
             (wasm/when (wasm/= c (wasm/global-get TALLY_CDEAD))
               (tl_cnt (wasm/global-get TALLY_CNT_UNHELD_OFF) 1)
               (wasm/return 0))
             (wasm/br-if again (wasm/not= (tl_ccas d c (wasm/- c 1)) c))))
         (tl_cnt (wasm/global-get TALLY_CNT_DROPS_OFF) 1)
         (wasm/when (wasm/not= c 1) (wasm/return 1))
         (tl_cnt (wasm/global-get TALLY_CNT_ZEROS_OFF) 1)
         (wasm/global-set ThreadUnsafe_TALLY_ZPEND (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_ZPEND) 1))   ;; the toss's gate (Area 2 A)
         (wasm/when (wasm/zero? (tl_set_flag d (wasm/global-get TALLY_F_QUEUED)))
           (wasm/when (wasm/zero? (tl_enqueue_u0 x))
             (wasm/drop (tl_take_flag d (wasm/global-get TALLY_F_QUEUED)))))
         2))
     ;; the drop with x's descriptor d (non-zero) and its geometry n (tl_dn) in hand — T1 items 1-2: one page derivation
     ;; a drop, where each field access and the enqueue's park stamp (a second tl_desc of the same block) paid their own
     ;; P, 2026-12-09: the FLAGS and COUNT fields' addresses once for a bitmap class (n >= 0: d + n * 4 * col, tl_col_n's
     ;; arm), and tl_word_n / tl_count_word_n / tl_ccas_n / tl_set_flag_n written out over them; class 15 (n -1) asks
     ;; tl_col at each access, as tl_col_n did — the same atomics on the same words in the same order. MEASURED before
     ;; on pair 220fc409133a1236, stored-map2 (/dev/shm/p-prof/Gsm.data): the four accessors under tl_drop_yd 62 of
     ;; 3,583 samples
     (wasm/defn- tl_drop_yd [x d n]
       (wasm/let [c :- :i32 0
               fa :- :i32 (wasm/+ d (wasm/* (wasm/* n 4) (wasm/global-get TL_COL_FLAGS)))
               ca :- :i32 (wasm/+ d (wasm/* (wasm/* n 4) (wasm/global-get TL_COL_COUNT)))]
         (wasm/when (wasm/zero? (wasm/bit-and (wasm/atomic-load :i32 (wasm/if (wasm/< n 0) (tl_col d (wasm/global-get TL_COL_FLAGS)) fa))
                                              (wasm/global-get TALLY_F_PUB)))   ;; a hold never taken
           (tl_cnt (wasm/global-get TALLY_CNT_UNHELD_OFF) 1)
           (wasm/return 0))
         (wasm/block done
           (wasm/loop again
             (wasm/set! c (wasm/atomic-load :i32 (wasm/if (wasm/< n 0) (tl_col d (wasm/global-get TL_COL_COUNT)) ca)))
             (wasm/when (wasm/= c (wasm/global-get TALLY_CPERM)) (wasm/return 1))
             ;; already parked (a second drop of one hold), or claimed by a flush
             (wasm/when (wasm/zero? c)
               (tl_cnt (wasm/global-get TALLY_CNT_UNHELD_OFF) 1)
               (wasm/return 0))
             (wasm/when (wasm/= c (wasm/global-get TALLY_CDEAD))
               (tl_cnt (wasm/global-get TALLY_CNT_UNHELD_OFF) 1)
               (wasm/return 0))
             (wasm/br-if again (wasm/not= (wasm/atomic-rmw-cas :i32 (wasm/if (wasm/< n 0) (tl_col d (wasm/global-get TL_COL_COUNT)) ca)
                                            c (wasm/- c 1))
                                          c))))
         (tl_cnt_a (wasm/global-get TALLY_CNT_DROPS_OFF) 1)
         (wasm/when (wasm/not= c 1) (wasm/return 1))
         (tl_cnt_a (wasm/global-get TALLY_CNT_ZEROS_OFF) 1)
         ;; THE TOSS'S FLUSH GATE: one more zero this thread parked since its last advancing flush (a global, no memory)
         (wasm/global-set ThreadUnsafe_TALLY_ZPEND (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_ZPEND) 1))
         (wasm/when (wasm/zero? (wasm/bit-and (wasm/atomic-rmw-or :i32 (wasm/if (wasm/< n 0) (tl_col d (wasm/global-get TL_COL_FLAGS)) fa)
                                                                  (wasm/global-get TALLY_F_QUEUED))
                                              (wasm/global-get TALLY_F_QUEUED)))
           (wasm/when (wasm/zero? (tl_enqueue_d x d n))
             ;; not queued and not pended (no pend chunk could be made — a counted leak): QUEUED goes back, so its next zero queues it
             (wasm/drop (tl_take_flag_n d n (wasm/global-get TALLY_F_QUEUED)))))
         2))

     ;; a dead block the positional diff names (retire.vs rt_emit, mode 0): parked at zero as a LEAF (the diff names each
     ;; dead block itself) when no holder counts it, and freed by the flush 2+ epochs behind the oldest pinned reader; 0
     ;; when a holder counts it (it is that holder's, never the diff's), it is no block, or the allocator calls it free
     (wasm/defn tally_retire {:export true} [b]
       (wasm/let [d :- :i32 (tl_desc b)
               t :- :i32 0]
         (wasm/when (wasm/zero? d) (wasm/return 0))
         (wasm/when (wasm/= (alloc_kstat_block_free b) 1) (wasm/return 0))
         ;; parked at once: PUB, QUEUED and LEAF in one CAS of the flags word (its count stays 0)
         (wasm/block done
           (wasm/loop again
             (wasm/set! t (tl_word d))
             (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_PUB)) (wasm/return 0))
             (wasm/br-if again
               (wasm/not= (tl_fcas d t (wasm/bit-or t (wasm/bit-or (wasm/global-get TALLY_F_PUB)
                                                                   (wasm/bit-or (wasm/global-get TALLY_F_QUEUED)
                                                                                (wasm/global-get TALLY_F_LEAF)))))
                          t))))
         ;; THE SPIKE (header-map.vs U1_OFF 972): the retire's prefix above is the same text in 22f1b1c132^ and Unit 1, so
         ;; the choice is made here, once, on the parking path only (an early return reads nothing). U1_DERIVE set:
         ;; 22f1b1c132^ tally.vs:1135-1137 — ZEROS always counted, the enqueue re-deriving the descriptor for its stamp
         ;; (tl_enqueue_u0) — plus Area 2 A's ZPEND count as Unit 1 keeps it; clear (the default): Unit 1's tail, unchanged
         (wasm/when (wasm/bit-and (wasm/i32-load (wasm/global-get U1_OFF) :memory data) (wasm/global-get U1_DERIVE))
           (tl_cnt (wasm/global-get TALLY_CNT_ZEROS_OFF) 1)
           (wasm/global-set ThreadUnsafe_TALLY_ZPEND (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_ZPEND) 1))   ;; the toss's gate
           (wasm/when (wasm/zero? (tl_enqueue_u0 (wasm/bit-or b (wasm/global-get TALLY_LEAF_FLAG))))
             (wasm/drop (tl_take_flag d (wasm/global-get TALLY_F_QUEUED))))
           (wasm/return 1))
         (tl_cnt_a (wasm/global-get TALLY_CNT_ZEROS_OFF) 1)
         (wasm/global-set ThreadUnsafe_TALLY_ZPEND (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_ZPEND) 1))   ;; the toss's gate
         (wasm/when (wasm/zero? (tl_enqueue_d (wasm/bit-or b (wasm/global-get TALLY_LEAF_FLAG)) d (tl_dn d)))
           (wasm/drop (tl_take_flag d (wasm/global-get TALLY_F_QUEUED))))
         1))

     (wasm/defn tally_drop {:export true} [v]
       (wasm/if (wasm/zero? (tl_drop_y v)) 0 1))
     (wasm/defn tally_drop_ruled {:export true} [v]
            (wasm/let [d :- :i32 (tl_desc v)]
              (wasm/when (wasm/zero? d) (wasm/return 0))
              (wasm/when (wasm/zero? (tl_take_flag d (wasm/global-get TALLY_F_RULEHELD))) (wasm/return 0))
              (tally_drop v)))

     ;; a won write: the new value gains the slot's hold, then the old one loses it (counts apply only after the CAS won)
     (wasm/defn tally_commit {:export true} [old new]
       (wasm/when (wasm/not= old new)
         (wasm/drop (tally_hold new))
         (wasm/drop (tally_drop old)))
       1)

     ;; an IN-PLACE store into container c (a volatile's cell, a transient's node, a lazy seq's realized cell, a cache's
     ;; slot): the store rule — c holds new, then lets old go. An uncounted c holds nothing yet (its edges are counted when
     ;; a holder takes it: its publish), so nothing is done and the answer is 0. The storer pins (THE STORER'S PIN).
     ;; L24 K6 (2026-10-24): an uncounted c that an OPEN LOG noted is published under that log first — a hold (count 2: the
     ;; holder's and the log's, tl_hold_one) then the holder's drop (count 1: the log's alone) — so c's edges are counted and
     ;; c is freed, with what it holds, when its log closes. MEASURED before: a builder (acc_put_data) or a transient's node
     ;; written inside a scope nested under the container's scope stored a block that scope's toss freed under it (veil
     ;; ClassCastException :length, q12's transient reduce, the pair's own compiler once compiled with scopes). A c no log
     ;; noted (the run's, a quiet block) keeps the old answer: its publish counts it.
     (wasm/defn tally_store {:export true} [c old new]
       (tl_store c old new -1))
     ;; T3 (2026-12-03), DERIVE ONCE: tally_store's body with c's descriptor dc derived once for the whole store — before,
     ;; tl_counted c, tl_is_logged c, tally_hold c, tally_drop c and the second tl_counted c derived it five times on the
     ;; logged arm (K6), twice on the unlogged arm (C) — and new's dn derived once for its hold and its RULEHELD flag (two
     ;; before; tally_store_rel passes the one it already has: three before, counting its tl_keep_run). dnw is tl_desc(new),
     ;; or -1 (no descriptor address is negative: tl_desc answers 0 or an offset past HEADER_SIZE) when the caller has not
     ;; derived it — then it is derived where tally_hold new derived it, and only there. Every flag read is the same
     ;; atomic load of the same word in the same order (tl_has_d), every hold and drop the same body (tl_hold_dv /
     ;; tl_drop_dv). Exact under THE DESCRIPTOR'S STABILITY (S1): c is the container being stored into and new the value
     ;; being stored, both held by the caller across the store
     (wasm/defn- tl_store [c old new dnw]
       (wasm/let [dc :- :i32 (tl_desc c)
               dn :- :i32 dnw]
         (wasm/when (wasm/zero? (tl_has_d dc (wasm/global-get TALLY_F_PUB)))   ;; tl_counted c
           ;; COMPOSED at the L24 landing merge (2026-10-25): the two arms partition on whether an open log noted c —
           ;; U4's arm (perf-1brc, below) fires only when NO log noted c (its own guard says so), K6's (L24, the defn
           ;; header above) only when one did; each side left the other's case at the old answer, so both texts stand.
           (wasm/when (wasm/zero? (tl_has_d dc (wasm/global-get TALLY_F_LOGGED)))   ;; tl_is_logged c
             ;; THE STORE RULE for an uncounted container (U4, perf-1brc-vanilla 2026-10-25): a block an open log noted (new,
             ;; allocated inside the unit) stored into a container no open log noted (c: a frame-held carrier made before the
             ;; unit, a shared lazy seq's) gains a holder — the store — or the unit's toss frees it under every reader of c.
             ;; MEASURED before: a lazy seq shared across units read a freed cell (l06-c1 `cat` at 10,000 elements on the
             ;; mesh; at 1,025 and 10,000 on one thread when the serial future ran as a unit). The hold is never given back
             ;; (c is uncounted: no drop reaches it) — what a frame holds lives on, as the model says of frames. A c the same
             ;; log noted dies with new; a c an enclosing open log noted is not told apart from one the same log noted (the
             ;; flag names no log) — a unit inside a unit keeps the old rule.
             ;; WIDENED (lazy-carrier custody fix, 2026-10-28): the logged-new condition left the twin case open — a new
             ;; no open log notes at the store instant, whose only custody was the producing unit's log (that log's toss
             ;; is what frees it, before or after the store): the store held nothing and the value was freed under the
             ;; carrier that names it. MEASURED: the kernel rebuild dies at eval_ir — emit:fn's dedup loop lazily
             ;; realizes collect-locals (~10,250 visits, 669 locals) and partway through, a force-store into an
             ;; uncounted, unlogged LZSQ carrier (program_runtime.vs cv_lzhead) stored a realized value no arm held;
             ;; the next realization step read it freed — the page fault or the ISeq throw, the death point wandering
             ;; run to run (scope-chunk-diagnosis-2026-10-28.md; the eager-realization A/B completes 3/3). The rule
             ;; now: an uncounted, unlogged container's store holds what it names, logged or not — the same
             ;; never-given-back hold this arm already took, extended to the case whose custody is the weakest.
             (wasm/when (wasm/not= old new)
               (wasm/when (wasm/= dn -1) (wasm/set! dn (tl_desc new)))
               ;; T3: tl_hold_dv answers 1 only for dn != 0 (tl_hold_d / tl_hold_d_u0 answer 0 for no block), so the
               ;; flag's dn is new's descriptor, as the old (tl_desc new) was
               (wasm/when (tl_hold_dv new dn) (wasm/drop (tl_set_flag dn (wasm/global-get TALLY_F_RULEHELD)))))
             (wasm/return 0))
           (wasm/drop (tl_hold_dv c dc))   ;; tally_hold c
           (wasm/drop (tl_drop_dv c dc))   ;; tally_drop c (its answer dropped, as before)
           (wasm/when (wasm/zero? (tl_has_d dc (wasm/global-get TALLY_F_PUB))) (wasm/return 0)))   ;; tl_counted c
         (wasm/when (wasm/not= old new)
           (wasm/when (wasm/= dn -1) (wasm/set! dn (tl_desc new)))
           (wasm/drop (tl_hold_dv new dn))   ;; tally_hold new
           ;; a store into an empty slot (old 0: a builder's append, a first child) lets nothing go: tally_drop of 0 answers
           ;; 0 and does nothing (tl_drop_y: tl_desc(0) is 0, in either derive mode), so it is not called. MEASURED before
           ;; (pair 84d843e7bb4b9a9b, callgrind of the scoreboard's vec-conj): 73 instructions a conj, every one this call
           (wasm/when old (wasm/drop (tally_drop old))))
         1))

     ;; v is held forever (a table's or a cache's block): counted first (its edges held), then its count all ones —
     ;; never freed here. A v the hold refused (the allocator calls it free) is left as it is. No block: a per-thread
     ;; scratch address traps (c-speed U2.1 K5, eve.vs _pscr_backstop) — a table or cache never holds scratch
     (wasm/defn tally_permanent {:export true} [v]
       (wasm/let [d :- :i32 0
               c :- :i32 0]
         (wasm/when (wasm/zero? (tl_is_block v)) (_pscr_backstop v) (wasm/return 0))
         (wasm/drop (tally_hold v))
         (wasm/set! d (tl_desc v))
         (wasm/when (wasm/zero? (wasm/bit-and (tl_word d) (wasm/global-get TALLY_F_PUB))) (wasm/return 1))
         (wasm/block done
           (wasm/loop again
             (wasm/set! c (tl_count_word d))
             (wasm/br-if done (wasm/= c (wasm/global-get TALLY_CPERM)))
             (wasm/br-if done (wasm/= c (wasm/global-get TALLY_CDEAD)))
             (wasm/br-if again (wasm/not= (tl_ccas d c (wasm/global-get TALLY_CPERM)) c))))
         1))

     ;; -1 uncounted · 0 parked (or claimed by a flush) · k holders · TALLY_PERM (permanent, and a count past 2^31 - 1)
     (wasm/defn tally_count {:export true} [v]
       (wasm/let [d :- :i32 (tl_desc v)
               n :- :i32 0
               c :- :i32 0]
         (wasm/when (wasm/zero? d) (wasm/return -1))
         ;; THE SPIKE, U1_DERIVE set (header-map.vs U1_OFF 972): 22f1b1c132^ tally.vs:1221-1224, a page derivation per
         ;; read; clear (the default): Unit 1's below, one plain load added
         (wasm/when (wasm/bit-and (wasm/i32-load (wasm/global-get U1_OFF) :memory data) (wasm/global-get U1_DERIVE))
           (wasm/when (wasm/zero? (wasm/bit-and (tl_word d) (wasm/global-get TALLY_F_PUB))) (wasm/return -1))
           (wasm/set! c (tl_count_word d))
           (wasm/when (wasm/= c (wasm/global-get TALLY_CDEAD)) (wasm/return 0))
           (wasm/return (wasm/if (wasm/< c 0) (wasm/global-get TALLY_PERM) c)))
         (wasm/set! n (tl_dn d))   ;; T1: the page geometry once for both reads
         (wasm/when (wasm/zero? (wasm/bit-and (tl_word_n d n) (wasm/global-get TALLY_F_PUB))) (wasm/return -1))
         (wasm/set! c (tl_count_word_n d n))
         (wasm/when (wasm/= c (wasm/global-get TALLY_CDEAD)) (wasm/return 0))
         (wasm/if (wasm/< c 0) (wasm/global-get TALLY_PERM) c)))

     ;; ── THE TRANSIENT OWNER PROTOCOL (Act 5 Phase 1, scope §4: ONE owner protocol, in the descriptor) ──
     ;; A transient's own blocks — a transient root, and the nodes a transient's writes made — carry TRANSIENT, bit 12 of
     ;; their FLAGS word; nothing about ownership is in their bytes (vec's +269 thread-id stamp and hamt's node edit id
     ;; are retired). Their OWNER is the thread that allocated them: the block's page owner (alloc.vs PHV2_OWNER,
     ;; read_page_owner) against this instance's allocator id (alloc_current_thread_id) — the one id every host publishes
     ;; (main 1, set by the link driver at program start; a mesh worker its id + 1; 0 = an instance with no id, which
     ;; allocates on the shared owner-0 pages and is one identity with every other such instance). An owned allocation
     ;; lands on a page stamped with the allocating id on every path (alloc_block_owned: free list, current page,
     ;; directory, adoption by CAS, mint; coalesc_alloc_owned for class 15), so the owner needs no word of its own and
     ;; nothing wraps. TRANSIENT lives exactly as long as the transient: persistent! clears it, and every free forgets it
     ;; (tl_forget clears TALLY_F_ALL, which carries bit 12), so a reused block never inherits it.
     ;;   tally_transient_mark b   a block this thread allocated becomes a transient's own (another thread's: trap)
     ;;   tally_transient_own b    1: TRANSIENT and this thread's (write in place) · 0: not TRANSIENT (copy on write) ·
     ;;                            TRAP: TRANSIENT and another thread's — an off-owner mutation
     ;;   tally_transient_guard t  THE OWNER GUARD, run by every transient mutator on its transient: TRANSIENT and this
     ;;                            thread's, else trap (a persisted transient, a persistent block, another thread's)
     ;;   tally_transient_clear b  persistent!'s half: TRANSIENT off (the caller has guarded b)
     ;;   tally_transient_p b      1 when b's FLAGS say TRANSIENT, whoever owns it
     ;;   tally_refuse_transient v THE PUBLISH REFUSAL: a store that publishes v (an atom's slot — atom.vs atom_cas — or a
     ;;                            var's root — vars.vs vr_store) traps when v is TRANSIENT and another thread's
     ;;                            (TRANSFIX: the owner may publish its own transient)
     ;;   tally_linear_guard r     the LINEAR conj's guard (vec.vs vec_conj_lin_0, no TRANSIENT: its root is sealed every push):
     ;;                            a root another thread allocated traps; one on a shared owner-0 page passes (no one to
     ;;                            attribute it to — as the retired claim-on-first-write stamp let an unclaimed 0 pass)
     (wasm/defn- tl_owner_is_me [b]
       (wasm/= (read_page_owner (page_of b)) (alloc_current_thread_id)))
     (wasm/defn tally_transient_mark {:export true} [b]
       (wasm/let [d :- :i32 (tl_desc b)]
         (wasm/when (wasm/zero? d) (wasm/unreachable))   ;; a block with no descriptor cannot be a transient's
         (wasm/when (wasm/zero? (tl_owner_is_me b)) (wasm/unreachable))
         (wasm/drop (tl_set_flag d (wasm/global-get TALLY_F_TRANSIENT)))
         1))
     (wasm/defn tally_transient_own {:export true} [b]
       (wasm/let [d :- :i32 (tl_desc b)]
         (wasm/when (wasm/zero? d) (wasm/return 0))
         (wasm/when (wasm/zero? (wasm/bit-and (tl_word d) (wasm/global-get TALLY_F_TRANSIENT))) (wasm/return 0))
         (wasm/when (wasm/zero? (tl_owner_is_me b)) (wasm/unreachable))
         1))
     (wasm/defn tally_transient_guard {:export true} [t]
       (wasm/when (wasm/zero? (tally_transient_own t)) (wasm/unreachable))
       1)
     (wasm/defn tally_transient_clear {:export true} [b]
       (wasm/let [d :- :i32 (tl_desc b)]
         (wasm/when d (wasm/drop (tl_take_flag d (wasm/global-get TALLY_F_TRANSIENT))))
         1))
     (wasm/defn tally_transient_p {:export true} [b]
       (tl_has b (wasm/global-get TALLY_F_TRANSIENT)))
     ;; TRANSFIX (box 2026-11-15, John: "Clojure allows a transient in a def"): the owner thread may publish its own
     ;; transient (a def / an atom slot holding it); a transient another thread owns still traps. Owner-only mutation
     ;; (tally_transient_guard) and persistent!'s clear are unchanged.
     (wasm/defn tally_refuse_transient {:export true} [v]
       (wasm/when (tl_has v (wasm/global-get TALLY_F_TRANSIENT))
         (wasm/when (wasm/zero? (tl_owner_is_me v)) (wasm/unreachable)))
       1)
     (wasm/defn tally_linear_guard [r]
       (wasm/let [ow :- :i32 (read_page_owner (page_of r))]
         (wasm/when (wasm/bit-and (wasm/not= ow 0) (wasm/not= ow (alloc_current_thread_id))) (wasm/unreachable))
         1))

     ;; ── the flush ──
     ;; THE RE-QUEUE IS A ROUND'S WORK (2026-12-03): a round that queues a TAKEN entry again at the epoch now (taken back
     ;; and dropped again since its stamp: judged by its last zero; THE GATE's newer-stamp re-queue is not counted — see
     ;; there) counts it in ThreadUnsafe_TALLY_REQ as it counts the children it parks, so an advancing flush with no reader
     ;; pinned moves the epoch two and runs the round that frees it (the still-zero CAS, the park epoch and the gate decide
     ;; there exactly as for a child). Before, only the children counted: a round whose listed entries were all TAKEN
     ;; re-queued them and tl_flush_run stopped (REQ 0), so a depth-1 toss left every TAKEN zero — and the subtree it holds —
     ;; for the NEXT toss. MEASURED before (landing C pair 97d1257895fb7b67, scope_per_form_test d7c: three top-level forms,
     ;; each unit's toss depth 1 and advancing; nested-inline-keep-form keeps build's map in the caller after build's close
     ;; parked it at 0, so the hold sets TAKEN and the caller's drop re-zeroes it): left by class after 1,000 repetitions
     ;; [[4 12] [5 4] [7 271] [8 154] [9 78] [10 28] [11 49] [12 69]] against [[5 1]] after 0 — the HAMT nodes (classes 7-12)
     ;; of the maps whose roots the last batch re-queued. Termination: a re-queued zero is freed by the next round or held
     ;; (then it leaves the queue); the round cap (4096) and the pinned-reader exit stand
     (wasm/defn- tl_req_bump {:return :none} []
       (wasm/global-set ThreadUnsafe_TALLY_REQ (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_REQ) 1)))
     ;; one round. THE PARTITION (under the queue lock, which nothing it calls takes again): an entry whose block is no
     ;; longer QUEUED (freed by another path, or a duplicate an earlier entry served) or is claimed by another flush leaves;
     ;; one whose block is parked at 0, not TAKEN, and whose epoch is NOT yet 2 behind min_safe stays; every other one goes to
     ;; a caller-owned list. THE ROUND (no lock held), per listed entry, on the block's own two words: taken back and held ->
     ;; its QUEUED and TAKEN go (a drop that zeroed it meanwhile saw QUEUED and queued nothing, so it is parked again here:
     ;; whoever's OR finds QUEUED clear queues its one entry); TAKEN (taken back and dropped again since the entry's stamp)
     ;; -> the entry is queued again at the epoch now; still at 0 -> THE STILL-ZERO CHECK claims it (one CAS of the count, 0
     ;; to TALLY_CDEAD: a hold racing in is refused), then it is freed and its children dropped (the ones reaching 0 are
     ;; queued at the current epoch). Answers blocks freed; ThreadUnsafe_TALLY_REQ counts the children it queued (the
     ;; caller zeroes it before the round).
     (wasm/defn- tl_flush_round [ms]
       (wasm/let [base :- :i32 (wasm/atomic-load :i32 (wasm/global-get TALLY_ZQ_BASE_OFF))
               n :- :i32 0
               i :- :i32 0
               j :- :i32 0
               x :- :i32 0
               ep :- :i32 0
               d :- :i32 0
               t :- :i32 0
               c :- :i32 0
               keep :- :i32 0
               todo :- :i32 0
               b :- :i32 0
               ok :- :i32 0
               leaf :- :i32 0
               wl :- :i32 0
               old :- :i32 0
               ix :- :i32 0
               freed :- :i32 0
               pg :- :i32 0
               tn :- :i32 0
               k :- :i32 0
               fa :- :i32 0
               ca :- :i32 0
               ea :- :i32 0]
         (wasm/when (wasm/<= base 0) (wasm/return 0))
         (wasm/when (wasm/= (wasm/bit-and (wasm/atomic-load :i32 (wasm/global-get TALLY_ZQ_N_OFF)) (wasm/global-get TALLY_LOW31)) 0)
           (wasm/return 0))
         (wasm/set! n (tl_zq_lock (wasm/global-get TALLY_SPIN)))
         (wasm/when (wasm/< n 0) (wasm/return 0))
         ;; THE PARTITION (two-pointer compaction of the entries that stay)
         ;; U5.9 4′: the todo chunk off the stage when one is idle (tl_chunk 0 0 before).
         ;; T3 (2026-12-03), THE TODO MADE BY ITS FIRST PUSH: todo stays 0 until the partition lists an entry, and is made
         ;; then by the same call (tl_wchunk 0), still under the queue lock; a round whose partition lists nothing (every
         ;; entry kept for its epoch, or left) takes no chunk and runs no round loop. Exact: the partition reads and writes
         ;; no chunk but todo, and nothing between the old take and the first push allocates, so the first push's chunk is
         ;; the one the old take answered. A round that lists nothing: before, it took the todo, popped nothing (its n 0,
         ;; its older 0) and gave it back — with an idle chunk staged that is the same chunk off the stage's top and back
         ;; on it, stage unchanged (its header words are raw: rewritten by every take before any read, tl_chunk_give's
         ;; note); with none staged it was an allocation and a give, now neither (the round below is skipped when todo is
         ;; 0, and the tail's tl_chunk_give of 0 gives nothing)
         (wasm/set! todo 0)
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/>=u i n))
             (wasm/set! x (wasm/i32-load (wasm/+ base (wasm/shl i 3)) :memory data))
             (wasm/set! ep (wasm/i32-load (wasm/+ base (wasm/+ (wasm/shl i 3) 4)) :memory data))
             (wasm/set! d (tl_desc (wasm/bit-and x (wasm/global-get TALLY_LOW31))))
             (wasm/set! keep 0)
             (wasm/when (wasm/not= d 0)
               ;; P, 2026-12-09: the page and the entry's three field addresses written out, once per entry —
               ;; tl_page_of_desc's mask and PHV2_PAGE_SIZE load, then tl_col_pg's class test made once where tl_word_pg,
               ;; tl_count_word_pg and the epoch's tl_col_pg each made it (a bitmap class: d + n * 4 * col; class 15 keeps
               ;; tl_col_pg). The same atomics on the same words in the same order. MEASURED before on pair
               ;; 220fc409133a1236, stored-map2 (/dev/shm/p-prof/Gsm.data): tl_page_of_desc and tl_col_pg under
               ;; tl_flush_round, 60 of 3,583 samples
               (wasm/set! pg (wasm/+ (wasm/global-get HEADER_SIZE)
                                     (wasm/bit-and (wasm/- d (wasm/global-get HEADER_SIZE)) (wasm/- 0 (wasm/global-get REGION_SIZE)))))
               (wasm/set! tn (wasm/i32-load (wasm/+ pg (wasm/global-get PHV2_PAGE_SIZE)) :memory data))
               (wasm/when (wasm/bit-or (wasm/= tn 65536) (wasm/bit-or (wasm/= tn 262144) (wasm/= tn 1048576)))
                 (wasm/set! pg (wasm/+ pg (wasm/bit-and (wasm/- d pg) (wasm/- 0 tn)))))
               (wasm/set! tn (wasm/i32-load (wasm/+ pg (wasm/global-get PHV2_TOTAL_BLOCKS)) :memory data))
               (wasm/if (wasm/= (wasm/i32-load (wasm/+ pg (wasm/global-get PHV2_CLASS_IDX)) :memory data)
                                (wasm/global-get OVERFLOW_CLASS))
                 (wasm/do
                   (wasm/set! fa (tl_col_pg d pg tn (wasm/global-get TL_COL_FLAGS)))
                   (wasm/set! ca (tl_col_pg d pg tn (wasm/global-get TL_COL_COUNT)))
                   (wasm/set! ea (tl_col_pg d pg tn (wasm/global-get TL_COL_EPOCH))))
                 (wasm/do
                   (wasm/set! fa (wasm/+ d (wasm/* (wasm/* tn 4) (wasm/global-get TL_COL_FLAGS))))
                   (wasm/set! ca (wasm/+ d (wasm/* (wasm/* tn 4) (wasm/global-get TL_COL_COUNT))))
                   (wasm/set! ea (wasm/+ d (wasm/* (wasm/* tn 4) (wasm/global-get TL_COL_EPOCH))))))
               (wasm/set! t (wasm/atomic-load :i32 fa))
               (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_QUEUED))
                 (wasm/set! c (wasm/atomic-load :i32 ca))
                 (wasm/when (wasm/not= c (wasm/global-get TALLY_CDEAD))
                   (wasm/if (wasm/bit-or (wasm/not= c 0) (wasm/not= (wasm/bit-and t (wasm/global-get TALLY_F_TAKEN)) 0))
                     (wasm/do (wasm/when (wasm/zero? todo) (wasm/set! todo (tl_wchunk 0)))   ;; T3: the todo, at its first push
                              (wasm/set! todo (tl_push todo x)))
                     ;; THE PARK EPOCH (K3d): a count-0, not-TAKEN entry whose block carries another park's stamp is a stale
                     ;; entry of a block freed while queued and handed out again — dropped here, the block untouched (its live
                     ;; park, if any, is its own entry's business)
                     (wasm/when (wasm/zero? (wasm/not= (wasm/atomic-load :i32 ea) ep))
                       (wasm/if (wasm/>= (wasm/- ms ep) 2)
                         (wasm/do (wasm/when (wasm/zero? todo) (wasm/set! todo (tl_wchunk 0)))   ;; T3: the todo, at its first push
                                  (wasm/set! todo (tl_push todo x)))
                         (wasm/set! keep 1)))))))
             (wasm/when keep
               (wasm/when (wasm/not= i j)
                 (wasm/i32-store (wasm/+ base (wasm/shl j 3)) x :memory data)
                 (wasm/i32-store (wasm/+ base (wasm/+ (wasm/shl j 3) 4)) ep :memory data))
               (wasm/set! j (wasm/+ j 1)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         (wasm/atomic-store :i32 (wasm/global-get TALLY_ZQ_N_OFF) j)       ;; releases the queue lock
         ;; THE ROUND
         (wasm/block fdone
           ;; T3: a partition that listed nothing took no todo — no round (the tail's give of 0 gives nothing)
           (wasm/br-if fdone (wasm/zero? todo))
           (wasm/loop fstep
             (wasm/set! k (wasm/i32-load (wasm/+ todo 4) :memory data))
             (wasm/when (wasm/= k 0)
               (wasm/set! old (wasm/i32-load todo :memory data))
               (wasm/br-if fdone (wasm/= old 0))
               (tl_chunk_give todo)   ;; U5.9 4′: drained
               (wasm/set! todo old)
               (wasm/br fstep))
             (wasm/set! k (wasm/- k 1))
             (wasm/i32-store (wasm/+ todo 4) k :memory data)
             (wasm/set! x (wasm/i32-load (wasm/+ (wasm/+ todo 16) (wasm/shl k 2)) :memory data))
             (wasm/set! b (wasm/bit-and x (wasm/global-get TALLY_LOW31)))
             (wasm/set! d (tl_desc b))
             (wasm/set! ok 0)
             (wasm/when (wasm/not= d 0)
               (wasm/block got
               ;; P, 2026-12-09: the page written out (tl_page_of_desc's mask and load), as in the partition above
               (wasm/set! pg (wasm/+ (wasm/global-get HEADER_SIZE)
                                     (wasm/bit-and (wasm/- d (wasm/global-get HEADER_SIZE)) (wasm/- 0 (wasm/global-get REGION_SIZE)))))
               (wasm/set! tn (wasm/i32-load (wasm/+ pg (wasm/global-get PHV2_PAGE_SIZE)) :memory data))
               (wasm/when (wasm/bit-or (wasm/= tn 65536) (wasm/bit-or (wasm/= tn 262144) (wasm/= tn 1048576)))
                 (wasm/set! pg (wasm/+ pg (wasm/bit-and (wasm/- d pg) (wasm/- 0 tn)))))
               (wasm/set! tn (wasm/i32-load (wasm/+ pg (wasm/global-get PHV2_TOTAL_BLOCKS)) :memory data))
               ;; the entry's three descriptor words, located ONCE (each tl_col_pg reads the page's class word; the claim
               ;; below touches the flags word three times and the count word up to three: MEASURED, the first claim of
               ;; this lane re-located every access and the land's speed gate read 1.05-1.06 three times). P, 2026-12-09:
               ;; the class test made once, a bitmap class's three addresses d + n * 4 * col written out (tl_col_pg's arm)
               (wasm/if (wasm/= (wasm/i32-load (wasm/+ pg (wasm/global-get PHV2_CLASS_IDX)) :memory data)
                                (wasm/global-get OVERFLOW_CLASS))
                 (wasm/do
                   (wasm/set! fa (tl_col_pg d pg tn (wasm/global-get TL_COL_FLAGS)))
                   (wasm/set! ca (tl_col_pg d pg tn (wasm/global-get TL_COL_COUNT)))
                   (wasm/set! ea (tl_col_pg d pg tn (wasm/global-get TL_COL_EPOCH))))
                 (wasm/do
                   (wasm/set! fa (wasm/+ d (wasm/* (wasm/* tn 4) (wasm/global-get TL_COL_FLAGS))))
                   (wasm/set! ca (wasm/+ d (wasm/* (wasm/* tn 4) (wasm/global-get TL_COL_COUNT))))
                   (wasm/set! ea (wasm/+ d (wasm/* (wasm/* tn 4) (wasm/global-get TL_COL_EPOCH))))))
                 (wasm/loop again
                   (wasm/set! t (wasm/atomic-load :i32 fa))
                   (wasm/br-if got (wasm/zero? (wasm/bit-and t (wasm/global-get TALLY_F_QUEUED))))
                   (wasm/set! c (wasm/atomic-load :i32 ca))
                   (wasm/br-if got (wasm/= c (wasm/global-get TALLY_CDEAD)))
                   ;; taken back and held: QUEUED and TAKEN go with the entry, then a zero that came meanwhile is parked
                   ;; again (its drop saw QUEUED set and queued nothing): the OR that finds QUEUED clear queues the entry
                   (wasm/when (wasm/not= c 0)
                     (wasm/drop (wasm/atomic-rmw-and :i32 fa
                                                     (wasm/bit-xor (wasm/bit-or (wasm/global-get TALLY_F_QUEUED)
                                                                                (wasm/global-get TALLY_F_TAKEN))
                                                                   -1)))
                     (wasm/when (wasm/zero? (wasm/atomic-load :i32 ca))
                       (wasm/when (wasm/zero? (tl_set_flag d (wasm/global-get TALLY_F_QUEUED)))
                         ;; T1 item 2: d and the page in hand. THE SPIKE: U1_DERIVE set -> 22f1b1c132^ tally.vs:1385's
                         ;; tl_enqueue (re-deriving d for the stamp); one plain load on this re-queue path only
                         (wasm/when (wasm/zero? (wasm/if (wasm/bit-and (wasm/i32-load (wasm/global-get U1_OFF) :memory data) (wasm/global-get U1_DERIVE))
                                                         (tl_enqueue_u0 x)
                                                         (tl_enqueue_d x d (tl_dn_pg pg))))
                           (wasm/drop (tl_take_flag d (wasm/global-get TALLY_F_QUEUED))))))
                     (wasm/br got))
                   ;; taken back and dropped again since this entry's stamp: queued again at the epoch now (the block
                   ;; keeps QUEUED: it keeps one entry)
                   (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_TAKEN))
                     (wasm/drop (tl_take_flag d (wasm/global-get TALLY_F_TAKEN)))
                     ;; T1 item 2: d and the page in hand. THE SPIKE: U1_DERIVE set -> 22f1b1c132^ tally.vs:1392's
                     ;; tl_enqueue; one plain load on this re-queue path only
                     ;; THE RE-QUEUE IS A ROUND'S WORK (tl_req_bump, below the round): the entry is queued again at the epoch
                     ;; now, so an advancing flush runs one more round past it, as it does for the children it parks
                     (wasm/if (wasm/zero? (wasm/if (wasm/bit-and (wasm/i32-load (wasm/global-get U1_OFF) :memory data) (wasm/global-get U1_DERIVE))
                                                   (tl_enqueue_u0 x)
                                                   (tl_enqueue_d x d (tl_dn_pg pg))))
                       (wasm/drop (tl_take_flag d (wasm/global-get TALLY_F_QUEUED)))
                       (tl_req_bump))
                     (wasm/br got))
                   ;; THE CLAIM TAKES THE ZERO FIRST (W4, 2026-11-22). QUEUED goes by one CAS of the whole flags word this
                   ;; pass read (t): only the flusher whose CAS takes it owns this zero; any other re-reads, finds QUEUED
                   ;; clear and leaves. The count CAS alone (0 -> TALLY_CDEAD) was a check-then-act: two flushers holding
                   ;; entries for one block (a duplicate the partition tolerates) both read QUEUED; the first claimed and
                   ;; freed it, its tl_forget put the count back to 0, and the second's CAS then claimed a FREE block —
                   ;; its stale slots walked and every child dropped a second time. MEASURED (vs/specs/fold-fix/
                   ;; cohost-parfuse LOG, 2026-11-21/22, w4bug/plC.vs): a trap after this CAS when PUB+QUEUED were not
                   ;; both set fired on 4 of 4 runs on 4 workers (flags 0 or QUEUED alone), never on 1 worker; UNHELD
                   ;; (tl_drop_yd's second drop of one hold, tl_hold_one_d's hold of a dead block) 0 on 1 worker, 5-120
                   ;; on 2 and 4, and the fold's answer wrong or thrown on most 4-worker runs.
                   (wasm/when (wasm/= (wasm/atomic-rmw-cas :i32 fa t (wasm/bit-and t (wasm/bit-xor (wasm/global-get TALLY_F_QUEUED) -1))) t)
                     ;; THE GATE, on the zero just taken: a zero parked since this entry's (its block freed and handed out
                     ;; again, or held and dropped again with no TAKEN) carries a newer stamp; one not yet 2 behind ms is
                     ;; not this round's — QUEUED goes back and the block is queued again at the epoch now
                     (wasm/when (wasm/< (wasm/- ms (wasm/atomic-load :i32 ea)) 2)
                       (wasm/when (wasm/zero? (tl_set_flag d (wasm/global-get TALLY_F_QUEUED)))
                         ;; A UNIT'S round's work only (REQG, not REQ): a stamp not yet 2 behind is the unit's own last
                         ;; garbage — its toss (d 1, tl_flush_run's TALLY_UNIT) moves the epoch and runs the round that
                         ;; frees it; any other flush leaves it queued. MEASURED: bumping REQ here (every flush follows it),
                         ;; land speed gate over 54 MB, e94279628e9308e3 8.57 / 9.46 / 9.80 s against 97d1257895fb7b67's
                         ;; 8.19 / 8.34 / 8.66 s; not counting it at all, scope_per_form_test d7c left [[4 12] [5 4] [7 271]
                         ;; [8 154] [9 78] [10 28] [11 49] [12 69]] after 1,000 against [[5 1]] (pair 3fc5dd85cc65685e)
                         (wasm/if (wasm/zero? (wasm/if (wasm/bit-and (wasm/i32-load (wasm/global-get U1_OFF) :memory data) (wasm/global-get U1_DERIVE))
                                                       (tl_enqueue_u0 x)
                                                       (tl_enqueue_d x d (tl_dn_pg pg))))
                           (wasm/drop (tl_take_flag d (wasm/global-get TALLY_F_QUEUED)))
                           (wasm/global-set ThreadUnsafe_TALLY_REQG (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_REQG) 1))))
                       (wasm/br got))
                     ;; THE STILL-ZERO CHECK, one CAS of the count: 0 -> TALLY_CDEAD claims it (a hold racing in is refused)
                     (wasm/when (wasm/= (wasm/atomic-rmw-cas :i32 ca 0 (wasm/global-get TALLY_CDEAD)) 0)
                       ;; PUB goes (QUEUED went with the take): the block is no holder's now. The AND's old word is the
                       ;; check: a free by another path since this pass read t forgot the block (its flags cleared, its
                       ;; count put back to 0) — not this round's to free, so the count goes back
                       (wasm/when (wasm/zero? (wasm/bit-and (wasm/atomic-rmw-and :i32 fa
                                                                                 (wasm/bit-xor (wasm/bit-or (wasm/global-get TALLY_F_QUEUED)
                                                                                                            (wasm/global-get TALLY_F_PUB))
                                                                                               -1))
                                                            (wasm/global-get TALLY_F_PUB)))
                         (wasm/drop (wasm/atomic-rmw-cas :i32 ca (wasm/global-get TALLY_CDEAD) 0))
                         (wasm/br got))
                       (wasm/set! ok 1)
                       (wasm/set! leaf (wasm/bit-or (wasm/bit-and x (wasm/global-get TALLY_LEAF_FLAG))
                                                    (wasm/bit-and t (wasm/global-get TALLY_F_LEAF))))
                       (wasm/br got))
                     ;; the count moved after the take. CDEAD: a flusher that took an earlier zero's QUEUED holds it — its
                     ;; free stands. Held again: the taken-back arm's case — TAKEN goes with the entry, then a zero that
                     ;; came meanwhile is parked (its drop saw QUEUED clear and queued its own entry, or this re-check does)
                     (wasm/when (wasm/not= (wasm/atomic-load :i32 ca) (wasm/global-get TALLY_CDEAD))
                       (wasm/drop (tl_take_flag d (wasm/global-get TALLY_F_TAKEN)))
                       (wasm/when (wasm/zero? (wasm/atomic-load :i32 ca))
                         (wasm/when (wasm/zero? (tl_set_flag d (wasm/global-get TALLY_F_QUEUED)))
                           (wasm/when (wasm/zero? (wasm/if (wasm/bit-and (wasm/i32-load (wasm/global-get U1_OFF) :memory data) (wasm/global-get U1_DERIVE))
                                                           (tl_enqueue_u0 x)
                                                           (tl_enqueue_d x d (tl_dn_pg pg))))
                             (wasm/drop (tl_take_flag d (wasm/global-get TALLY_F_QUEUED)))))))
                     (wasm/br got))
                   (wasm/br again))))
             ;; THE FLUSH'S GATE (the toss's own, tl_freeable, plus the atoms the tally makes): a block at zero is freed only
             ;; when it is a kind whose every reference the tally reads; any other — a frame, an IR node, a raw table some
             ;; value's slot happened to name and a hold counted as a leaf — is forgotten here, never freed: its raw owner
             ;; holds no count (its claimed count goes back to 0: uncounted). MEASURED without it (`session units`, form
             ;; ~1,670 of 5,000 tiny defns): the session's top scope frame, named raw by the session and counted through a
             ;; value's slot, was freed by a drop's flush
             (wasm/when ok
               (wasm/when (wasm/zero? (tl_flushable b))
                 ;; D58 MOVE 2 (E8): the not-flushable reset is a CAS CDEAD -> 0, never a plain store (a store
                 ;; could erase a racing hold's count). Failure means the count is no longer this round's to
                 ;; reset -- an invariant break: trap, do not overwrite.
                 (wasm/when (wasm/not= (tl_ccas_pg d pg tn (wasm/global-get TALLY_CDEAD) 0) (wasm/global-get TALLY_CDEAD))
                   (wasm/unreachable))
                 (wasm/set! ok 0)))
             (wasm/when ok
               ;; the children are read before the free (after it the block may be handed out again)
               (wasm/set! wl 0)
               (wasm/when (wasm/zero? leaf)
                 (wasm/set! wl (tl_edges b wl (wasm/global-get TALLY_DROP))))
               (wasm/set! ix (rt_leaf_ix b))
               (wasm/when (wasm/= (free_block_off b) 1)
                 (tl_trace_note b)
                 (wasm/when (wasm/not= ix 0) (wasm/drop (free_block_off ix)))
                 (wasm/set! freed (wasm/+ freed 1)))
               (wasm/block cdone
                 (wasm/br-if cdone (wasm/zero? wl))
                 (wasm/loop cstep
                   (wasm/set! k (wasm/i32-load (wasm/+ wl 4) :memory data))
                   (wasm/when (wasm/= k 0)
                     (wasm/set! old (wasm/i32-load wl :memory data))
                     (wasm/br-if cdone (wasm/= old 0))
                     (tl_chunk_give wl)   ;; U5.9 4′: drained
                     (wasm/set! wl old)
                     (wasm/br cstep))
                   (wasm/set! k (wasm/- k 1))
                   (wasm/i32-store (wasm/+ wl 4) k :memory data)
                   (wasm/when (tl_drop_child (wasm/i32-load (wasm/+ (wasm/+ wl 16) (wasm/shl k 2)) :memory data))
                     (wasm/global-set ThreadUnsafe_TALLY_REQ (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_REQ) 1)))
                   (wasm/br cstep)))
               (tl_chunk_give wl))   ;; U5.9 4′: the last chunk, drained — 0 gives nothing
             (wasm/br fstep)))
         (tl_chunk_give todo)   ;; U5.9 4′: the last todo chunk, drained
         (tl_cnt (wasm/global-get TALLY_CNT_FREED_OFF) freed)   ;; the round's FREED: counted always (the rigs gate on it)
         (tl_cnt_ad (wasm/global-get TALLY_CNT_FLUSHES_OFF) 1)   ;; T1 item 7 (THE SPIKE: always counted under U1_DERIVE OFF)
         freed))

     ;; a child's drop inside the flush: 1 when it reached 0 (parked)
     (wasm/defn- tl_drop_child [x]
       (wasm/= (tl_drop_y x) 2))

     ;; THE FLUSH, two ways. tally_flush (a scope's toss, an explicit drain): with no reader pinned it moves the epoch past
     ;; what it queued, round after round, so a dropped tree is freed whole. tally_flush_gated (the write path's post-swap
     ;; flush, the sweep row): one round of what is already two epochs behind the oldest pinned reader — it never moves the
     ;; epoch, so a won CAS advances it exactly once (the key ring's contract: enc.vs's pool serves only epochs within 64 of
     ;; its draw — MEASURED with the advancing flush on every write, kernel_direct_key_ring.py: the pool never drained);
     ;; what it does not reach yet, a later write's flush or the next toss does. 1BRC Unit 1 (PLANS.md Area 2 Option A):
     ;; a scope's toss calls tally_flush only when tl_toss_flush_due says so; tally_flush itself, the gated flush, r.cf and
     ;; every explicit drain are unchanged — every safety check (still-zero CAS, 2-epoch margin, TAKEN, park epoch) is
     ;; inside tl_flush_round, whenever it runs
     (wasm/defn tally_flush {:export true} [] (tl_flush_run 1))

     ;; THE TOSS'S FLUSH GATE (1BRC Unit 1, PLANS.md Area 2 Option A; the operator, 2026-11-05, "try it both ways"): does
     ;; the materialized toss of depth d run the advancing flush? The mode is TALLY_FLUSH_MODE_OFF (header-map.vs 960;
     ;; boot.vs writes it from VS_TALLY_FLUSH before any worker, read-only after: a plain load).
     ;;   always — d 1 (the thread's unit: the depth-1 rigs, kernel_direct_tally.py, rely on it), and QUEUE PRESSURE (the
     ;;     shared queue at TALLY_ZQ_CAP / 2 or more, read masked as tl_flush_run reads it), in both modes;
     ;;   0 STRICT (a fresh slab's word; boot stores 1 unless VS_TALLY_FLUSH opts out) — any zero THIS thread parked since its last advancing flush
     ;;     (ThreadUnsafe_TALLY_ZPEND: this toss's own — its log close's LOG'S HOLD drops, its keep blocks' private frees,
     ;;     its inline drop — and the r.ls / kcas / store drops before it, or entries a pinned reader left). Every zero this
     ;;     thread parks is flushed at its next materialized toss, as when every toss flushed (L24, memory-model.md
     ;;     180-183 and 210, unchanged); what is skipped is a flush with nothing of this thread's to serve. This is a
     ;;     SUPERSET of the plan's "this toss parked a block" trigger: that one alone let r.ls- and kcas-parked zeros wait
     ;;     for an unrelated toss's park (on a lazy chain, up to the CAP/2 pressure), which is the batched relaxation;
     ;;   1 BATCHED (the boot default since 2026-11-13: boot.vs stores mode 1; any other VS_TALLY_FLUSH is the strict opt-out) — counted-then-
     ;;     dropped blocks wait for the unit's toss, the pressure, or T = TALLY_FLUSH_T_OFF (964; boot's default 1024, a
     ;;     word 0 read as 1) zeros this thread parked since its last advancing flush.
     ;; Skipping frees nothing early: a queued block stays queued (the state the gated write flush leaves between writes)
     ;; and a hold that takes it back is the designed TAKEN path. Thread-safe: one shared atomic load, one plain load of a
     ;; boot-written cell, one instance global; another thread's flush serves the shared queue as before
     (wasm/defn- tl_toss_flush_due [d]
       (wasm/let [zp :- :i32 (wasm/global-get ThreadUnsafe_TALLY_ZPEND)
               t :- :i32 0]
         (wasm/when (wasm/= d 1) (wasm/return 1))
         (wasm/when (wasm/not= zp 0)
           (wasm/when (wasm/zero? (wasm/i32-load (wasm/global-get TALLY_FLUSH_MODE_OFF) :memory data)) (wasm/return 1))
           (wasm/set! t (wasm/i32-load (wasm/global-get TALLY_FLUSH_T_OFF) :memory data))
           (wasm/when (wasm/>=u zp (wasm/select t 1 (wasm/> t 0))) (wasm/return 1)))
         (wasm/>=u (wasm/bit-and (wasm/atomic-load :i32 (wasm/global-get TALLY_ZQ_N_OFF)) (wasm/global-get TALLY_LOW31))
                   (wasm/shr-u (wasm/global-get TALLY_ZQ_CAP) 1))))
     ;; THE GATE ASKED BY MEMORY (2026-12-26): alloc.vs coalesc_alloc_in_page hands out a block of `size` bytes, one of the
     ;; class for blocks over 10,240 B. Each 8 MB of them this thread takes while it has a parked zero waiting, its next
     ;; materialized toss flushes. The gate counts zeros and cannot see what they hold: a long array is parked as its small
     ;; record, and the 983,040-B chunk behind it is reached only by the flush. MEASURED before (pair 0b0cd587efd67929): 200
     ;; calls that each made one array of 122,877 longs and let it go took 3,216 of memory's 64-KiB pages, with
     ;; VS_TALLY_FLUSH_T=1 none; asked at a fresh 1 MB page alone they took 304 and never settled (each such flush came one
     ;; page later than the last). A flush sooner frees nothing early: its epoch gate judges each entry as before
     (wasm/global ThreadUnsafe_TALLY_BIG {:mut :i32} 0)   ;; bytes of such blocks taken since the gate was last asked; at 8 MB it waits there for a zero
     (wasm/defn- tl_big_made {:return :none} [size]
       (wasm/let [n :- :i32 (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_BIG) size)]
         (wasm/when (wasm/>=u n 8388608)
           (wasm/if (wasm/zero? (wasm/global-get ThreadUnsafe_TALLY_ZPEND))
             (wasm/set! n 8388608)
             (wasm/do
               (wasm/global-set ThreadUnsafe_TALLY_ZPEND 1073741824)   ;; past any T, and far from wrapping under the parks to come
               (wasm/set! n 0))))
         (wasm/global-set ThreadUnsafe_TALLY_BIG n)))
     (wasm/defn tally_flush_gated {:export true} [] (tl_flush_run 0))

     ;; D59: drain the pending stack into the queue — the shared stack (popped whole by one xchg: exactly one
     ;; drain walks it) with this thread's own chain linked behind it, entry by entry. Per entry the PENDED bit
     ;; is the CLAIM: one atomic AND takes it, and the returned word says whether this entry was the block's
     ;; live one — a copy whose claim finds the bit clear (a block freed since its pend: tl_forget took the
     ;; bit; a block re-pended since: the newer pend's entry holds it) is dropped untouched. A claimed entry at
     ;; zero is put on the queue AT ITS PARK EPOCH (its EPOCH column, read before the claim: while PENDED
     ;; nothing else writes it) — judged by its zero, never by its drain; a TAKEN one is put at the epoch now
     ;; (the round's own TAKEN rule: judged by its last zero). A claimed entry whose block is held again runs
     ;; the round's taken-back arm verbatim (QUEUED and TAKEN go, then a zero that landed meanwhile is parked
     ;; by the re-check). A put that refuses re-stamps the entry at the epoch it attempted, re-arms PENDED and
     ;; leaves it on a leftover list; leftovers are pushed on the DRAINING thread's own chain (ownership moves
     ;; with the drain) — a leftover push the allocator refuses is the counted leak again, the one refusal a
     ;; pend keeps. Runs only inside tl_flush_run (the re-entry guard already set): it calls the put, never
     ;; the enqueue, so a drain cannot pend into itself. Chunks are given back drained; their slots are not zeroed (rule 12: every read of a chunk's slots is bounded by its count word).
     (wasm/defn- tl_zp_drain {:return :none} []
       (wasm/let [chain :- :i32 0
               own :- :i32 0
               c :- :i32 0
               nx :- :i32 0
               n :- :i32 0
               i :- :i32 0
               x :- :i32 0
               b :- :i32 0
               d :- :i32 0
               dn :- :i32 0
               t :- :i32 0
               cnt :- :i32 0
               ep :- :i32 0
               left :- :i32 0
               lx :- :i32 0]
         ;; T3 (2026-12-03), NOTHING PENDED: this thread's own chain empty and the shared stack read empty — the drain
         ;; below would do nothing (chain 0 and own 0: no walk, no entry, no leftover; PEND already 0). Exact: the xchg it
         ;; skips would have swapped 0 for 0, so this atomic load (seq-cst, as the xchg) reads the same write the xchg would
         ;; have read and the drain linearizes there; a push racing after it is the next drain's, as it is when it lands
         ;; just after the xchg. tl_flush_run calls the drain once per call and once per round, most of them with nothing
         ;; pended (a pend is the full-queue refusal path, D59)
         (wasm/when (wasm/zero? (wasm/global-get ThreadUnsafe_TALLY_PEND))
           (wasm/when (wasm/zero? (wasm/atomic-load :i32 (wasm/global-get TALLY_ZP_HEAD_OFF)))
             (wasm/return)))
         (wasm/set! chain (wasm/atomic-rmw-xchg :i32 (wasm/global-get TALLY_ZP_HEAD_OFF) 0))
         (wasm/set! own (wasm/global-get ThreadUnsafe_TALLY_PEND))
         (wasm/global-set ThreadUnsafe_TALLY_PEND 0)
         (wasm/when (wasm/zero? chain) (wasm/set! chain own) (wasm/set! own 0))
         (wasm/when (wasm/not= own 0)
           (wasm/set! c chain)
           (wasm/block td
             (wasm/loop tl
               (wasm/set! nx (wasm/i32-load c :memory data))
               (wasm/br-if td (wasm/zero? nx))
               (wasm/set! c nx)
               (wasm/br tl)))
           (wasm/i32-store c own :memory data))
         (wasm/block cd
           (wasm/loop cl
             (wasm/br-if cd (wasm/zero? chain))
             (wasm/set! c chain)
             (wasm/set! chain (wasm/i32-load c :memory data))
             (wasm/set! n (wasm/i32-load (wasm/+ c 4) :memory data))
             (wasm/set! i 0)
             (wasm/block ed
               (wasm/loop el
                 (wasm/br-if ed (wasm/>=u i n))
                 (wasm/set! x (wasm/i32-load (wasm/+ (wasm/+ c 16) (wasm/shl i 2)) :memory data))
                 (wasm/when (wasm/not= x 0)
                   (wasm/set! b (wasm/bit-and x (wasm/global-get TALLY_LOW31)))
                   (wasm/set! d (tl_desc b))
                   (wasm/when (wasm/not= d 0)
                     (wasm/set! dn (tl_dn d))
                     (wasm/set! t (wasm/atomic-rmw-and :i32 (tl_col_n d dn (wasm/global-get TL_COL_FLAGS))
                                                        (wasm/bit-xor (wasm/global-get TALLY_F_PENDED) -1)))
                     (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_PENDED))
                       ;; the claim is taken: the stamp and the flags are read AFTER it (a free and a
                       ;; re-pend that raced the claim restamped and re-armed before they pushed, so the
                       ;; column read now names the live zero; a claim that raced the free itself finds
                       ;; QUEUED clear in the fresh word and drops the entry)
                       (wasm/set! t (tl_word_n d dn))
                       (wasm/set! ep (wasm/atomic-load :i32 (tl_col_n d dn (wasm/global-get TL_COL_EPOCH))))
                       (wasm/set! cnt (tl_count_word_n d dn))
                       (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_QUEUED))
                       (wasm/if (wasm/not= cnt 0)
                         ;; taken back and held: QUEUED and TAKEN go with the entry, then a zero that came
                         ;; meanwhile is parked here (its drop saw QUEUED and queued nothing)
                         (wasm/block hb
                           (wasm/drop (wasm/atomic-rmw-and :i32 (tl_col_n d dn (wasm/global-get TL_COL_FLAGS))
                                                           (wasm/bit-xor (wasm/bit-or (wasm/global-get TALLY_F_QUEUED)
                                                                                      (wasm/global-get TALLY_F_TAKEN)) -1)))
                           (wasm/when (wasm/zero? (tl_count_word_n d dn))
                             (wasm/set! ep (retire_epoch_current))
                             (wasm/when (wasm/zero? (tl_set_flag_n d dn (wasm/global-get TALLY_F_QUEUED)))
                               (wasm/when (wasm/zero? (tl_zq_put_d x d dn ep))
                                 (tl_park_stamp_d d dn ep)
                                 (wasm/drop (tl_set_flag_n d dn (wasm/global-get TALLY_F_PENDED)))
                                 (wasm/set! left (tl_push left x))))))
                         ;; still at zero: TAKEN judges it by its last zero (the epoch now); a plain park
                         ;; keeps the epoch of its zero (ep, read above)
                         (wasm/block zb
                           (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_TAKEN))
                             (wasm/drop (tl_take_flag_n d dn (wasm/global-get TALLY_F_TAKEN)))
                             (wasm/set! ep (retire_epoch_current)))
                           (wasm/when (wasm/zero? (tl_zq_put_d x d dn ep))
                             (tl_park_stamp_d d dn ep)
                             (wasm/drop (tl_set_flag_n d dn (wasm/global-get TALLY_F_PENDED)))
                             (wasm/set! left (tl_push left x)))))))))
                 (wasm/set! i (wasm/+ i 1))
                 (wasm/br el)))
             (tl_chunk_give c)
             (wasm/br cl)))
         ;; the leftovers, re-stamped and re-pended above, go on this thread's own chain
         (wasm/block ld
           (wasm/loop ll
             (wasm/br-if ld (wasm/zero? left))
             (wasm/set! n (wasm/i32-load (wasm/+ left 4) :memory data))
             ;; TALLYFIX 2026-11-15: pop while the leftover chunk HOLDS entries (n != 0). The guard read (= n 0),
             ;; so a non-empty chunk never popped and an empty one went to n = -1: `ll` spun forever on any
             ;; leftover. Leftovers appear once the zero queue is full (TALLY_ZQ_CAP 131070 words = 65535
             ;; [off][epoch] entries): a scope close releasing > 65535 values (split-lines past 65536 lines).
             (wasm/when (wasm/not= n 0)
               (wasm/set! n (wasm/- n 1))
               (wasm/i32-store (wasm/+ left 4) n :memory data)
               (wasm/set! lx (wasm/i32-load (wasm/+ (wasm/+ left 16) (wasm/shl n 2)) :memory data))
               (wasm/when (wasm/zero? (tl_zp_push lx))
                 ;; no chunk could be made even for the leftover: its PENDED goes back and the leak is
                 ;; counted, exactly the refusal the pend replaced — reachable only when the allocator
                 ;; itself cannot hand out one chunk during a flush
                 (wasm/set! d (tl_desc (wasm/bit-and lx (wasm/global-get TALLY_LOW31))))
                 (wasm/when (wasm/not= d 0)
                   (wasm/drop (tl_take_flag d (wasm/global-get TALLY_F_PENDED)))
                   (tl_cnt (wasm/global-get TALLY_CNT_OVF_OFF) 1))))
             (wasm/when (wasm/zero? n)
               (wasm/set! c (wasm/i32-load left :memory data))
               (tl_chunk_give left)
               (wasm/set! left c))
             (wasm/br ll)))))

     (wasm/defn- tl_flush_run [advance]
       (wasm/let [ms :- :i32 0
               freed :- :i32 0
               rounds :- :i32 0]
         ;; NOTHING QUEUED: no round can free anything — the floor is still advanced (the reader scan's start), and no
         ;; round counter is allocated. MEASURED before (L24 R6): a toss of a scope that freed nothing paid the counter's
         ;; alloc, a round's worklist and the epoch moves — 7 of 12 fuel samples of the port gate's window were the flush
         (wasm/when (wasm/global-get ThreadUnsafe_TALLY_FLUSHING) (wasm/unreachable))
         (wasm/global-set ThreadUnsafe_TALLY_FLUSHING 1)
         ;; THE SWITCHES' flush counters (advancing calls only: the toss's flush, the one the gate decides): one atomic add
         ;; per call, two when it frees nothing — on the counters' own line, never the TALLY_CNT_* line every hold writes
         (wasm/when advance (tl_cnt (wasm/global-get TALLY_CNT_FLUSH_CALLS_OFF) 1))
         ;; D59: the pending stack drains into the queue before the queue is read — a queue that reads empty
         ;; with a chain behind it is not empty, and a drain that serves everything leaves nothing behind
         (tl_zp_drain)
         (wasm/when (wasm/zero? (wasm/bit-and (wasm/atomic-load :i32 (wasm/global-get TALLY_ZQ_N_OFF)) (wasm/global-get TALLY_LOW31)))
           (wasm/when advance (tl_cnt (wasm/global-get TALLY_CNT_FLUSH_EMPTY_OFF) 1))
           (wasm/when advance (wasm/global-set ThreadUnsafe_TALLY_ZPEND (wasm/not= (wasm/global-get ThreadUnsafe_TALLY_PEND) 0)))   ;; the toss's gate: 1 when the drain left leftovers on this thread's chain
           (wasm/drop (retire_set_last_swept (retire_min_safe_epoch)))
           (wasm/global-set ThreadUnsafe_TALLY_FLUSHING 0)
           (wasm/return 0))
         ;; NO READER PINNED: the epoch moves two, so everything queued so far is past the gate's margin (model point 4).
         ;; A reader that pins from here on pins at the moved epoch and reads only what the atoms hold now.
         (wasm/when (wasm/bit-and advance
                                  (wasm/bit-and (wasm/> (wasm/bit-and (wasm/atomic-load :i32 (wasm/global-get TALLY_ZQ_N_OFF)) (wasm/global-get TALLY_LOW31)) 0)
                                                (wasm/= (retire_min_safe_epoch) (retire_epoch_current))))
           (wasm/drop (retire_epoch_inc))
           (wasm/drop (retire_epoch_inc)))
         ;; the round counter, a per-call block in class 4 (64 B), which every program populates — class 2 holds no
         ;; program allocation, so a 16-B block there claimed a whole region (Unit F, MEASURED: 16 class-2 pages, 1 MB)
         (wasm/block done
           (wasm/loop round
             (wasm/global-set ThreadUnsafe_TALLY_REQ 0)
             (wasm/global-set ThreadUnsafe_TALLY_REQG 0)
             (tl_zp_drain)   ;; D59: the children the last round pended (its drops under a full queue) drain before this round's partition reads the queue
             (wasm/set! ms (retire_min_safe_epoch))
             (wasm/drop (retire_set_last_swept ms))
             (wasm/set! freed (wasm/+ freed (tl_flush_round ms)))
             (wasm/set! rounds (wasm/+ rounds 1))
             (wasm/br-if done (wasm/zero? advance))                         ;; gated: one round, the epoch untouched
             ;; THE GATE's re-queues (REQG) run another round only for a unit's toss (TALLY_UNIT): a stamp not yet 2 behind
             ;; is the unit's own last garbage, which its toss must serve; a pressure flush inside a unit leaves it for a
             ;; later toss (MEASURED, land speed gate: REQG followed by every flush cost the probe 8.57 s against 8.19 s)
             (wasm/br-if done (wasm/bit-and (wasm/= (wasm/global-get ThreadUnsafe_TALLY_REQ) 0)
                                            (wasm/bit-or (wasm/zero? (wasm/global-get ThreadUnsafe_TALLY_UNIT))
                                                         (wasm/= (wasm/global-get ThreadUnsafe_TALLY_REQG) 0))))
             ;; a reader is pinned: the children it may still reach wait for its unpin
             (wasm/br-if done (wasm/< (retire_min_safe_epoch) (retire_epoch_current)))
             (wasm/br-if done (wasm/>=u rounds 4096))
             ;; no reader: move the epoch two past the children's stamp, so the next round frees them
             (wasm/drop (retire_epoch_inc))
             (wasm/drop (retire_epoch_inc))
             (wasm/br round)))
         (wasm/when (wasm/bit-and advance (wasm/zero? freed)) (tl_cnt (wasm/global-get TALLY_CNT_FLUSH_EMPTY_OFF) 1))
         ;; THE TOSS'S FLUSH GATE (tl_toss_flush_due): an advancing flush served every zero this thread parked before it
         ;; (and the children its rounds parked: their own count is overwritten here). Entries still queued — a pinned
         ;; reader's margin, the round cap, another thread's (a TAKEN re-queue runs another round: tl_req_bump) — leave 1 pending, so the next toss flushes
         ;; again exactly as every toss did. The gated flush (advance 0) serves only what is already 2 behind: it leaves the
         ;; count as it is
         (wasm/when advance
           (wasm/global-set ThreadUnsafe_TALLY_ZPEND
                            (wasm/bit-or (wasm/not= (wasm/bit-and (wasm/atomic-load :i32 (wasm/global-get TALLY_ZQ_N_OFF)) (wasm/global-get TALLY_LOW31)) 0)
                                         (wasm/bit-or (wasm/not= (wasm/atomic-load :i32 (wasm/global-get TALLY_ZP_HEAD_OFF)) 0)
                                                      (wasm/not= (wasm/global-get ThreadUnsafe_TALLY_PEND) 0)))))
         (wasm/global-set ThreadUnsafe_TALLY_FLUSHING 0)
         freed))

     ;; ── forget: a block freed by any path has its COUNT word taken and its flags cleared (alloc.vs free_block_off calls
     ;; this BEFORE the free hands the block back) — PUB, QUEUED, LOGGED, LOGHELD, KEPT, SIDE, LEAF, TAKEN; bit 0, class
     ;; 15's lock, is the coalescer's and stays — and its side row dropped. A block the tally never touched costs two
     ;; loads. Its own descriptor only ──
     (wasm/defn- tl_forget {:return :none} [off]
       (wasm/let [d :- :i32 (tl_desc off)
               pg :- :i32 0
               tn :- :i32 0
               t :- :i32 0
               v :- :i32 0
               c15 :- :i32 0
               ps :- :i32 0]
         (wasm/when (wasm/zero? d) (wasm/return))
         ;; tl_page_of_desc, inline (P, 2026-12-09): the region, a mask, then the sub-page its PHV2_PAGE_SIZE word names
         (wasm/set! pg (wasm/+ (wasm/global-get HEADER_SIZE)
                               (wasm/bit-and (wasm/- d (wasm/global-get HEADER_SIZE)) (wasm/- 0 (wasm/global-get REGION_SIZE)))))
         (wasm/set! ps (wasm/i32-load (wasm/+ pg (wasm/global-get PHV2_PAGE_SIZE)) :memory data))
         (wasm/when (wasm/bit-or (wasm/= ps 65536) (wasm/bit-or (wasm/= ps 262144) (wasm/= ps 1048576)))
           (wasm/set! pg (wasm/+ pg (wasm/bit-and (wasm/- d pg) (wasm/- 0 ps)))))
         (wasm/set! tn (wasm/i32-load (wasm/+ pg (wasm/global-get PHV2_TOTAL_BLOCKS)) :memory data))
         ;; the fast exit first (D6-44 (1)): an untouched block pays its two loads and nothing more — c15 is
         ;; derived only for a block the tally actually holds, and a row-carrying class-15 block never reaches
         ;; the exit (its SIDE flag is inside TALLY_F_ALL). A bitmap class's two words are read inline (P, 2026-12-09:
         ;; tl_col_pg's bitmap arm, d + n * 4 * col — the same two atomic loads in the same order, without tl_word_pg,
         ;; tl_count_word_pg and their two tl_col_pg calls; MEASURED before on pair 220fc409133a1236, stored-map2,
         ;; /dev/shm/p-prof/Gsm.data: tl_forget's own samples and its accessors were 4.7 % of the loop beside its
         ;; tl_desc). Class 15 keeps the accessors
         (wasm/if (wasm/not= (wasm/i32-load (wasm/+ pg (wasm/global-get PHV2_CLASS_IDX)) :memory data)
                             (wasm/global-get OVERFLOW_CLASS))
           (wasm/when (wasm/zero? (wasm/bit-and (wasm/atomic-load :i32 (wasm/+ d (wasm/* (wasm/* tn 4) (wasm/global-get TL_COL_FLAGS))))
                                                (wasm/global-get TALLY_F_ALL)))
             (wasm/when (wasm/zero? (wasm/atomic-load :i32 (wasm/+ d (wasm/* (wasm/* tn 4) (wasm/global-get TL_COL_COUNT)))))
               (wasm/return)))
           (wasm/when (wasm/zero? (wasm/bit-and (tl_word_pg d pg tn) (wasm/global-get TALLY_F_ALL)))
             (wasm/when (wasm/zero? (tl_count_word_pg d pg tn)) (wasm/return))))
         (wasm/set! c15 (wasm/= (read_class_idx (page_of off)) (wasm/global-get OVERFLOW_CLASS)))
         (wasm/drop (wasm/atomic-rmw-xchg :i32 (tl_col_pg d pg tn (wasm/global-get TL_COL_COUNT)) 0))
         (wasm/set! t (wasm/atomic-rmw-and :i32 (tl_col_pg d pg tn (wasm/global-get TL_COL_FLAGS))
                                           (wasm/bit-xor (wasm/global-get TALLY_F_ALL) -1)))
         ;; the side row goes with its block: its value is dropped as a child of the block would be (queued at the current
         ;; epoch: a reader may have reached it through the row). The column arm is for BITMAP classes only: a class-15
         ;; block's SIDE flag (set by tl_side_put15, B1) marks a row in the side table, and its descriptor's SIDE
         ;; address is its capacity word, which no arm here may touch
         (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_SIDE))
           (wasm/when (wasm/zero? c15)
             (wasm/set! v (wasm/atomic-rmw-xchg :i32 (tl_col_pg d pg tn (wasm/global-get TL_COL_SIDE)) 0))
             (wasm/when (wasm/not= v 0) (wasm/drop (tl_drop_child v)))))
         ;; a class-15 block's row lives in the side table (D11): removed here, in the one free funnel, so the row
         ;; lives exactly as long as the block (tl_side_forget, in the SIDE ROWS section below)
         (wasm/when c15
           (tl_side_forget off))
         (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_PUB))
           (tl_cnt_ad (wasm/global-get TALLY_CNT_FORGOT_OFF) 1))))   ;; T1 item 7 (THE SPIKE: always counted under U1_DERIVE OFF)

     ;; ── the allocation log: per write attempt and per scope, per thread; logs nest (a chunk's word +8 names the log
     ;; that encloses it). A scope's log is that scope's state: it opens when the scope materializes, and the scope's toss closes it ──
     ;; a write attempt's log opens inside the innermost scope's: that scope is materialized first (THE LAZY SCOPE)
     (wasm/defn tally_log_open {:export true} []
       (tl_scope_mat_cur)
       (tl_log_open_raw)
       1)
     (wasm/defn- tl_log_open_raw {:return :none} []
       (wasm/global-set ThreadUnsafe_TALLY_LOG (tl_chunk 0 (wasm/global-get ThreadUnsafe_TALLY_LOG))))

     ;; the alloc_block hook (alloc.vs): note r in the open log
     (wasm/defn- tl_log_note {:return :none} [r]
       (wasm/let [lg :- :i32 0
               n :- :i32 0]
         (wasm/when (wasm/global-get ThreadUnsafe_TALLY_QUIET) (wasm/return))
         ;; a MANUAL-LIFETIME allocation (retire.vs rt_alloc_manual: the diff's sink, typedefs, eve.vs's scratch and hold
         ;; chunks — freed by hand) is no scope's
         (wasm/when (wasm/> (wasm/global-get rt_manual_hold) 0) (wasm/return))
         ;; THE LAZY SCOPE: the innermost scope's first logged allocation materializes it (its record and log).
         ;; T3 / T6 (2026-12-03): tl_scope_mat_cur's test written here (its whole body, the same signed compare of the same
         ;; two globals), so a note into an already materialized scope — every note but a scope's first — pays no call
         (wasm/when (wasm/< (wasm/global-get ThreadUnsafe_TALLY_SDEPTH) (wasm/global-get ThreadUnsafe_TALLY_DEPTH))
           (tl_scope_mat))
         (wasm/set! lg (wasm/global-get ThreadUnsafe_TALLY_LOG))
         (wasm/when (wasm/zero? lg) (wasm/return))
         (wasm/set! n (wasm/i32-load (wasm/+ lg 4) :memory data))
         (wasm/when (wasm/>=u n (wasm/i32-load (wasm/+ lg 12) :memory data))
           (wasm/set! lg (tl_chunk lg (wasm/i32-load (wasm/+ lg 8) :memory data)))
           (wasm/global-set ThreadUnsafe_TALLY_LOG lg)
           (wasm/set! n 0))
         (wasm/i32-store (wasm/+ (wasm/+ lg 16) (wasm/shl n 2)) r :memory data)
         (wasm/i32-store (wasm/+ lg 4) (wasm/+ n 1) :memory data)
         ;; the block's LOGGED flag, on its own descriptor. P, 2026-12-09: tl_set_flag's tl_col written out for a bitmap
         ;; class (the page by tl_page_of_desc's mask and load into lg, its TOTAL_BLOCKS into n, the FLAGS field at
         ;; d + n * 4 * col: the same atomic OR on the same word); class 15 keeps tl_set_flag. MEASURED before on pair
         ;; 220fc409133a1236, stored-map2 (/dev/shm/p-prof/Gsm.data): tl_set_flag and its tl_col under tl_log_note, 78 of
         ;; 3,583 samples
         (wasm/let [d :- :i32 (tl_desc r)]
           (wasm/when (wasm/zero? d) (wasm/return))
           (wasm/set! lg (wasm/+ (wasm/global-get HEADER_SIZE)
                                 (wasm/bit-and (wasm/- d (wasm/global-get HEADER_SIZE)) (wasm/- 0 (wasm/global-get REGION_SIZE)))))
           (wasm/set! n (wasm/i32-load (wasm/+ lg (wasm/global-get PHV2_PAGE_SIZE)) :memory data))
           (wasm/when (wasm/bit-or (wasm/= n 65536) (wasm/bit-or (wasm/= n 262144) (wasm/= n 1048576)))
             (wasm/set! lg (wasm/+ lg (wasm/bit-and (wasm/- d lg) (wasm/- 0 n)))))
           (wasm/if (wasm/= (wasm/i32-load (wasm/+ lg (wasm/global-get PHV2_CLASS_IDX)) :memory data)
                            (wasm/global-get OVERFLOW_CLASS))
             (wasm/drop (tl_set_flag d (wasm/global-get TALLY_F_LOGGED)))
             (wasm/drop (wasm/atomic-rmw-or :i32
                          (wasm/+ d (wasm/* (wasm/* (wasm/i32-load (wasm/+ lg (wasm/global-get PHV2_TOTAL_BLOCKS)) :memory data) 4)
                                            (wasm/global-get TL_COL_FLAGS)))
                          (wasm/global-get TALLY_F_LOGGED)))))))

     ;; L24 d1 (2026-10-27): a module-buffer record or chunk table (tl_wbk 1 / 2) the LOST close frees HOLDS the blocks its
     ;; slots name (program_runtime.vs wb_put — the store rule at construction: the chunks, the reps, the field boxes), so
     ;; its free drops them, in tl_free_private's own order: the edges collected, the block freed, each edge dropped (the
     ;; ones reaching 0 are queued for the flush). Every other kind the close frees held nothing through itself (its
     ;; children are their own holders'), so it is freed as before, no walk. A refused free lets the collected list go
     (wasm/defn- tl_lost_free [b]
       (wasm/let [lo :- :i32 (wasm/i32-load b :memory data)
               kind :- :i32 0
               wl :- :i32 0
               old :- :i32 0
               k :- :i32 0]
         (wasm/set! kind (tl_wbk b lo))
         (wasm/when (wasm/bit-or (wasm/= kind 1) (wasm/= kind 2))
           (wasm/set! wl (tl_edges b 0 (wasm/global-get TALLY_DROP))))
         (wasm/when (wasm/not= (free_block_off b) 1)
           (wasm/block d0
             (wasm/loop s0
               (wasm/br-if d0 (wasm/zero? wl))
               (wasm/set! old (wasm/i32-load wl :memory data))
               (wasm/drop (free_block_off wl))
               (wasm/set! wl old)
               (wasm/br s0)))
           (wasm/return 0))
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/zero? wl))
             (wasm/set! k (wasm/i32-load (wasm/+ wl 4) :memory data))
             (wasm/when (wasm/= k 0)
               (wasm/set! old (wasm/i32-load wl :memory data))
               (tl_chunk_give wl)   ;; U5.9 4′: drained to k = 0
               (wasm/set! wl old)
               (wasm/br step))
             (wasm/set! k (wasm/- k 1))
             (wasm/i32-store (wasm/+ wl 4) k :memory data)
             (wasm/drop (tl_drop_y (wasm/i32-load (wasm/+ (wasm/+ wl 16) (wasm/shl k 2)) :memory data)))
             (wasm/br step)))
         1))

     ;; close the innermost log. LOST (won 0): every noted block that no holder took (still uncounted) and that was not freed
     ;; since it was noted (its logged bit) is freed now, without a walk — the attempt's own, never the winner's (G7). A
     ;; scope's toss closes its log this way. WON (won 1): the commit counted what the new value holds; what it did not take
     ;; belongs to the enclosing log, so the chunks are spliced onto it and nothing is read (the operator, 2026-10-20 6:36 PM
     ;; ET: "they should merge into the runtime atom if they aren't thrown away, for free") — the scope around the write
     ;; frees them at its toss. A won log with no enclosing log is forgotten: its entries' logged bits are taken (no log
     ;; notes them now). Every log that closes drops THE LOG'S HOLD of each entry it holds (its LOG-HELD bit taken).
     (wasm/defn tally_log_close {:export true} [won]
       (wasm/let [lg :- :i32 (wasm/global-get ThreadUnsafe_TALLY_LOG)
               outer :- :i32 0
               d :- :i32 0
               dn :- :i32 0
               n :- :i32 0
               i :- :i32 0
               b :- :i32 0
               older :- :i32 0
               last :- :i32 0
               t :- :i32 0
               lso :- :i32 0
               ldo :- :i32 0
               lx :- :i32 0
               fa :- :i32 0
               freed :- :i32 0]
         (wasm/when (wasm/zero? lg) (wasm/return 0))
         (wasm/set! outer (wasm/i32-load (wasm/+ lg 8) :memory data))
         (wasm/global-set ThreadUnsafe_TALLY_LOG 0)
         ;; WON inside an enclosing log: the oldest chunk's older link takes the enclosing log's newest chunk, and the newest
         ;; chunk takes the enclosing log's own outer — one walk down this log's chunks, no entry read
         (wasm/when (wasm/bit-and (wasm/not= won 0) (wasm/not= outer 0))
           (wasm/set! last lg)
           (wasm/block found
             (wasm/loop walk
               (wasm/set! older (wasm/i32-load last :memory data))
               (wasm/br-if found (wasm/= older 0))
               (wasm/set! last older)
               (wasm/br walk)))
           (wasm/i32-store last outer :memory data)
           (wasm/i32-store (wasm/+ lg 8) (wasm/i32-load (wasm/+ outer 8) :memory data) :memory data)
           (wasm/global-set ThreadUnsafe_TALLY_LOG lg)
           (wasm/return 0))
         ;; THE SPIKE (1BRC Unit 1 leave-one-out, operator 2026-11-05; header-map.vs U1_OFF 972): lso is 1 when U1_LOGSTAGE
         ;; is set in U1_OFF (VS_U1_OFF=logstage) — Area 2 D OFF: each entry's LOGGED and LOGHELD taken by two separate
         ;; take-flags with the free judgement between them, and each read-through chunk freed (22f1b1c132^ tally.vs:
         ;; 1651-1676) — 0 (the default) for Unit 1's single CAS and chunk staging below, unchanged. ONE plain load of the
         ;; boot-written mode line per read-through close (the WON splice above reads nothing), then a local per entry. The
         ;; mask is fixed for the run (boot.vs enc-policy! writes it before the first top-level form and before any worker;
         ;; nothing writes it after), so a log opened in one mode (tl_chunk's take or allocation) is closed in the same
         ;; mode, on every thread: no mode word is needed in the log record. Neither arm leaves a state the other could
         ;; not serve anyway — a staged chunk is a live allocated block of the class its cap names, and a chunk freed here
         ;; was never staged — so the guarantee is the fixed mask, not the record
         ;; THE SPIKE, U1_DERIVE: ldo is 1 when it is set (VS_U1_OFF=derive), from the SAME load (lso's), so the close
         ;; still reads the mode line once; lx is "either OFF", the one local test each entry pays — the cost the logstage
         ;; arm alone paid before. Under ldo every entry runs with a page derivation per field access (tl_take_flag /
         ;; tl_word / tl_fcas: items 1-2 reverted) and the LOG'S HOLD drop through tl_drop_y_u0 (its own tl_desc, the
         ;; enqueue's own, DROPS / ZEROS always counted), in Area 2 D's shape when D is ON and 22f1b1c132^'s when it is OFF
         (wasm/set! ldo (wasm/i32-load (wasm/global-get U1_OFF) :memory data))
         (wasm/set! lso (wasm/not= (wasm/bit-and ldo (wasm/global-get U1_LOGSTAGE)) 0))
         (wasm/set! ldo (wasm/not= (wasm/bit-and ldo (wasm/global-get U1_DERIVE)) 0))
         (wasm/set! lx (wasm/bit-or lso ldo))
         (wasm/block done
           (wasm/loop chunk
             (wasm/br-if done (wasm/= lg 0))
             (wasm/set! n (wasm/i32-load (wasm/+ lg 4) :memory data))
             (wasm/set! i 0)
             (wasm/block ed
               (wasm/loop el
                 (wasm/br-if ed (wasm/>=u i n))
                 (wasm/set! b (wasm/i32-load (wasm/+ (wasm/+ lg 16) (wasm/shl i 2)) :memory data))
                 (wasm/set! d (tl_desc b))
                 ;; THE SPIKE, logstage OFF: 22f1b1c132^ tally.vs:1661-1670's entry body — the same atomics on the same
                 ;; flags/count words in the same order (an atomic load + AND for LOGGED; a load for PUB; the free; a load +
                 ;; AND for LOGHELD; the drop). Its address forms are the _n ones with dn (DERIVE ONCE's tl_take_flag_n /
                 ;; tl_word_n / tl_drop_yd: the same address tl_take_flag / tl_word / tl_drop_y compute), so this arm
                 ;; removes only Area 2 D's own change and leaves the page derivation to U1_DERIVE (no share counted twice);
                 ;; the entry's `continue` (i + 1, br el) skips Unit 1's arm below
                 (wasm/when (wasm/bit-and lx (wasm/not= d 0))
                   (wasm/if ldo
                     (wasm/if lso
                       ;; derive OFF, logstage OFF: 22f1b1c132^ tally.vs:1661-1670 verbatim (its tl_drop_y is
                       ;; tl_drop_y_u0 here: the body tl_drop_y itself would choose under this mask, without the reload)
                       (wasm/when (tl_take_flag d (wasm/global-get TALLY_F_LOGGED))
                         (wasm/when (wasm/zero? won)
                           (wasm/when (wasm/zero? (wasm/bit-and (tl_word d) (wasm/global-get TALLY_F_PUB)))
                             (wasm/when (tl_freeable b)
                               (wasm/when (wasm/= (tl_lost_free b) 1)
                                 (tl_trace_note b)
                                 (wasm/set! freed (wasm/+ freed 1))))))
                         (wasm/when (tl_take_flag d (wasm/global-get TALLY_F_LOGHELD)) (wasm/drop (tl_drop_y_u0 b))))
                       ;; derive OFF, logstage ON: Area 2 D (2)'s one CAS below, with tl_word / tl_fcas (a page derivation
                       ;; each) for tl_word_n / tl_fcas_n — the same atomics on the same words in the same order
                       (wasm/do
                         (wasm/block taken0
                           (wasm/loop again0
                             (wasm/set! t (tl_word d))
                             (wasm/when (wasm/zero? (wasm/bit-and t (wasm/global-get TALLY_F_LOGGED)))
                               (wasm/set! t 0)
                               (wasm/br taken0))
                             (wasm/br-if taken0
                               (wasm/= (tl_fcas d t
                                                (wasm/bit-and t (wasm/bit-xor (wasm/bit-or (wasm/global-get TALLY_F_LOGGED)
                                                                                            (wasm/global-get TALLY_F_LOGHELD))
                                                                              -1)))
                                       t))
                             (wasm/br again0)))
                         (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_LOGGED))
                           (wasm/when (wasm/zero? won)
                             (wasm/when (wasm/zero? (wasm/bit-and (tl_word d) (wasm/global-get TALLY_F_PUB)))
                               (wasm/when (tl_freeable b)
                                 (wasm/when (wasm/= (tl_lost_free b) 1)
                                   (tl_trace_note b)
                                   (wasm/set! freed (wasm/+ freed 1))))))
                           (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_LOGHELD)) (wasm/drop (tl_drop_y_u0 b))))))
                     ;; derive ON, logstage OFF: the logstage step's arm, unchanged
                     (wasm/do
                       (wasm/set! dn (tl_dn d))
                       (wasm/when (tl_take_flag_n d dn (wasm/global-get TALLY_F_LOGGED))
                         (wasm/when (wasm/zero? won)
                           (wasm/when (wasm/zero? (wasm/bit-and (tl_word_n d dn) (wasm/global-get TALLY_F_PUB)))
                             (wasm/when (tl_freeable b)
                               (wasm/when (wasm/= (tl_lost_free b) 1)
                                 (tl_trace_note b)
                                 (wasm/set! freed (wasm/+ freed 1))))))
                         ;; THE LOG'S HOLD goes with the log (a block freed just now has no LOGHELD: its word was taken)
                         (wasm/when (tl_take_flag_n d dn (wasm/global-get TALLY_F_LOGHELD)) (wasm/drop (tl_drop_yd b d dn))))))
                   (wasm/set! i (wasm/+ i 1))
                   (wasm/br el))
                 (wasm/when (wasm/not= d 0)
                   ;; T1 items 1-2: the entry's page geometry once (the loop paid a page derivation for each of its up to
                   ;; five field accesses, and the LOG'S HOLD drop a second tl_desc of the same block)
                   (wasm/set! dn (tl_dn d))
                   ;; P, 2026-12-09: the FLAGS field's address once per entry for a bitmap class (dn >= 0: d + dn * 4 * col,
                   ;; tl_col_n's arm); each tl_word_n / tl_fcas_n below written out over it (class 15, dn -1, keeps tl_col)
                   ;; — the same atomics on the same word. MEASURED before on pair 220fc409133a1236, stored-map2
                   ;; (/dev/shm/p-prof/Gsm.data): tl_word_n and tl_fcas_n under tally_log_close 43 of 3,583 samples
                   (wasm/set! fa (wasm/+ d (wasm/* (wasm/* dn 4) (wasm/global-get TL_COL_FLAGS))))
                   ;; 1BRC Unit 1 (PLANS.md Area 2 Option D (2)): LOGGED and LOGHELD taken in ONE CAS of the flags word that
                   ;; REQUIRES LOGGED (t: the word it replaced; 0 when LOGGED was clear — then nothing is cleared and nothing
                   ;; dropped, as before). Whoever clears LOGGED owns LOGHELD with it, so a LOGHELD another log's close or
                   ;; publish set on a block freed, reused and logged again is never taken here (a plain AND of both bits
                   ;; could drop a count that is another log's). The whole word is compared: a concurrent change (a publish,
                   ;; class 15's lock bit) fails it and the loop reads again. LOGHELD is set only in the publish fcas with
                   ;; PUB, so a t with LOGHELD never reaches the free below, and PUB is still read after the take as before
                   (wasm/block taken
                     (wasm/loop again
                       (wasm/set! t (wasm/atomic-load :i32 (wasm/if (wasm/< dn 0) (tl_col d (wasm/global-get TL_COL_FLAGS)) fa)))
                       (wasm/when (wasm/zero? (wasm/bit-and t (wasm/global-get TALLY_F_LOGGED)))
                         (wasm/set! t 0)
                         (wasm/br taken))
                       (wasm/br-if taken
                         (wasm/= (wasm/atomic-rmw-cas :i32 (wasm/if (wasm/< dn 0) (tl_col d (wasm/global-get TL_COL_FLAGS)) fa)
                                   t
                                   (wasm/bit-and t (wasm/bit-xor (wasm/bit-or (wasm/global-get TALLY_F_LOGGED)
                                                                              (wasm/global-get TALLY_F_LOGHELD))
                                                                 -1)))
                                 t))
                       (wasm/br again)))
                   (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_LOGGED))
                     (wasm/when (wasm/zero? won)
                       (wasm/when (wasm/zero? (wasm/bit-and (wasm/atomic-load :i32 (wasm/if (wasm/< dn 0) (tl_col d (wasm/global-get TL_COL_FLAGS)) fa))
                                                            (wasm/global-get TALLY_F_PUB)))
                         (wasm/when (tl_freeable b)
                           (wasm/when (wasm/= (tl_lost_free b) 1)
                             (tl_trace_note b)
                             (wasm/set! freed (wasm/+ freed 1))))))
                     ;; THE LOG'S HOLD goes with the log (taken in the CAS above; a block with it is PUB, never freed here)
                     (wasm/when (wasm/bit-and t (wasm/global-get TALLY_F_LOGHELD)) (wasm/drop (tl_drop_yd b d dn)))))
                 (wasm/set! i (wasm/+ i 1))
                 (wasm/br el)))
             (wasm/set! older (wasm/i32-load lg :memory data))
             ;; Option D (1): the chunk is read through (every entry below n, its older word): staged for the next log or
             ;; worklist of its capacity (tl_chunk_give: freed when the stage is full). The WON splice above gives nothing.
             ;; THE SPIKE, logstage OFF (lso): freed, 22f1b1c132^ tally.vs:1674 `(wasm/drop (free_block_off lg))` — no log
             ;; chunk ever reaches a stage, as tl_chunk_give's pre-Unit-1 contract required
             (wasm/if lso
               (wasm/drop (free_block_off lg))
               (tl_chunk_give lg))
             (wasm/set! lg older)
             (wasm/br chunk)))
         (wasm/global-set ThreadUnsafe_TALLY_LOG outer)
         (tl_cnt (wasm/global-get TALLY_CNT_LOSTFREE_OFF) freed)
         freed))

     ;; ── DOMAINS: owners shrink to page labels (the audit's G6). An allocator id stays per thread; a page's LABEL
     ;; (alloc.vs PHV2_LABEL, header word +52) is its domain, stamped at mint from the minting id and never rewritten.
     ;; The runtime is ONE domain (0): every id a runtime thread holds is a plain id. Another domain's allocations run
     ;; under an id carrying bit 30 and the domain number in bits 16-29 (a true domain crossing: rare, never on a
     ;; swap, scope or free path). ──
     (wasm/defn alloc_domain_of_id [id]
       (wasm/if (wasm/bit-and id 1073741824) (wasm/bit-and (wasm/shr-u id 16) 16383) 0))

     ;; the domain of the page holding block v (sub-page aware: alloc.vs page_of), or -1 when v is on no allocator page
     ;; (alloc.vs alloc_page_at: below the slab header, past the memory, a region with no PAGE_MAGIC — a program's static
     ;; constant) — never that region's payload read as a label (A0's arbitration, 2026-10-24). tally_atom_cas asks it only
     ;; of a block tl_is_block passed and of the atom, both on pages
     (wasm/defn alloc_page_label {:export true} [v]
       (wasm/let [page :- :i32 (alloc_page_at v)]
         (wasm/when (wasm/zero? page) (wasm/return -1))
         (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_LABEL)) :memory data)))

     ;; ── kernel-level atoms over the tallyally (the rigs' entry; program_runtime.vs's katom / kcas take the same steps in
     ;; Phase 2): the 64-B slot k_extcid mints, byte for byte (atom_cas compares slots) — eve.vs slot_store_root writes it
     ;; whole ──
     (wasm/defn- tl_extcid [v]
       (wasm/let [s :- :i32 (tl_alloc (size_to_class (wasm/global-get EXTCID_CORE)))]
         (wasm/when (wasm/< s 0) (wasm/unreachable))
         (slot_store_root s v)
         s))

     (wasm/defn tally_atom_new {:export true} [v]
       (wasm/let [a :- :i32 (atom_alloc_root v)]
         (wasm/when (wasm/< a 0) (wasm/unreachable))
         (wasm/i64-store a (wasm/i64-const "0xD6D6D6D6D6D6D6D6") :memory data)
         (wasm/i64-store (wasm/+ a 8) (wasm/i64-const "0xD6D6D6D6D6D6D6D7") :memory data)
         (wasm/i32-store (wasm/+ a (wasm/global-get ATOM_AUX0_OFF)) 0 :memory data)
         (wasm/i32-store (wasm/+ a (wasm/global-get ATOM_AUX1_OFF)) v :memory data)
         (wasm/drop (tally_hold v))                                       ;; the slot holds its value
         ;; the atom block: counted, its creator's hold (a fresh block: PUB on, then its count 0 -> 1)
         (wasm/let [d :- :i32 (tl_desc a)]
           (wasm/when (wasm/not= d 0)
             (wasm/drop (tl_set_flag d (wasm/global-get TALLY_F_PUB)))
             (wasm/drop (wasm/atomic-rmw-add :i32 (tl_col d (wasm/global-get TL_COL_COUNT)) 1))))
         (tl_cnt_ad (wasm/global-get TALLY_CNT_PUBLISHED_OFF) 1)   ;; T1 item 7: an armed counter (THE SPIKE: always counted under U1_DERIVE OFF)
         a))

     (wasm/defn tally_atom_value {:export true} [a]
       (wasm/let [s :- :i32 (tl_alloc (size_to_class (wasm/global-get EXTCID_CORE)))
               v :- :i32 0]
         (wasm/when (wasm/< s 0) (wasm/unreachable))
         (wasm/when (wasm/zero? (atom_deref a s)) (wasm/unreachable))
         (wasm/set! v (wasm/i32-load (wasm/+ s 16) :memory data))
         (wasm/drop (free_block_off s))
         v))

     ;; a won CAS advances the epoch exactly once (kcas's rule) and applies the commit; a lost one changes nothing.
     ;; FOREIGN REFUSAL: a new value whose root lies on another domain's page is refused (-2), the atom unchanged — a
     ;; crossing copies (eve: "swap!: value allocated in a different slab domain"); same-domain stores pay one load.
     (wasm/defn tally_atom_cas {:export true} [a old new]
       (wasm/let [e :- :i32 0
               n :- :i32 0
               d :- :i32 0
               dw :- :i32 0
               r :- :i32 0]
         (wasm/when (tl_is_block new)
           (wasm/when (wasm/not= (alloc_page_label new) (alloc_page_label a))
             (wasm/return -2)))
         (wasm/set! e (tl_extcid old))
         (wasm/set! n (tl_extcid new))
         (wasm/set! d (tl_alloc (size_to_class (wasm/global-get EXTCID_CORE))))   ;; D57 E6: the displaced slot's staging
         (wasm/when (wasm/< d 0) (wasm/unreachable))
         ;; the new value is held BEFORE the CAS publishes it: a writer on another thread that replaces it at once then drops
         ;; a counted value (a drop of one never held would be lost, and the late hold a leak). A won CAS lets the old value
         ;; go, a lost one the new
         (wasm/when (wasm/not= old new) (wasm/drop (tally_hold new)))
         (wasm/set! r (atom_cas_x a e n d))
         (wasm/when r (wasm/set! dw (wasm/i32-load (wasm/+ d 16) :memory data)))   ;; the DISPLACED block (E1's report)
         (wasm/drop (free_block_off e))
         (wasm/drop (free_block_off n))
         (wasm/drop (free_block_off d))
         (wasm/when r (wasm/drop (retire_epoch_inc)))
         ;; D57 E6: on a win release the DISPLACED block, never `old`. The old == new arm too: it took no hold for
         ;; `new`, and a win against a content-equal stranger transfers the slot's hold from the stranger -- exactly
         ;; one drop of the displaced word, and only when it differs from old.
         (wasm/when (wasm/not= old new)
           (wasm/if r (wasm/drop (tally_drop dw)) (wasm/drop (tally_drop new))))
         (wasm/when (wasm/= old new)
           (wasm/when r (wasm/when (wasm/not= dw old) (wasm/drop (tally_drop dw)))))
         r))
     ;; the atom's current value as tally_atom_value answers it, read as ONE word under the atom's seqlock (atom.vs
     ;; atom_deref's protocol over the slot's INNER_OFFSET alone): no 64-B staging block allocated and freed per read — a
     ;; registry's every lookup reads it. The caller pins. A writer wedged holding WIP past ATOM_DEREF_RETRY_CAP traps
     ;; (atom_deref's backstop: a refused read, never an unwritten one — L04 deref-answer)
     (wasm/defn tally_atom_now {:export true} [a]
       (wasm/let [vp :- :i32 (wasm/+ a (wasm/global-get ATOM_VERSION_OFF))
               v1 :- :i32 0
               x :- :i32 0
               tries :- :i32 0]
         (wasm/block done
           (wasm/loop retry
             (wasm/when (wasm/>=u tries (wasm/global-get ATOM_DEREF_RETRY_CAP)) (wasm/unreachable))
             (wasm/set! tries (wasm/+ tries 1))
             (wasm/set! v1 (ks_atomic_load32 vp))
             (wasm/br-if retry (wasm/bit-and v1 (wasm/global-get ATOM_WIP_BIT)))
             (wasm/set! x (wasm/i32-load (wasm/+ a (wasm/+ (wasm/global-get ATOM_EXTCID_OFF) (wasm/global-get EXTCID_INNER_OFF)))
                                         :memory data))
             (wasm/br-if done (wasm/= v1 (ks_atomic_load32 vp)))
             (wasm/br retry)))
         x))

     ;; ── THE REGISTRY ATOM (model-migration P1; census R20 R21 R22 — scope §6 P1, §14.4: "registries and roots become
     ;; atoms"). A kernel registry — string.vs's intern table, kmap.vs's key-ref registry, sstruct.vs's shape registry —
     ;; is a kernel-level atom of the runtime domain whose value is the registry's persistent HAMT. Its header cell is a
     ;; SET-ONCE handle (scope §1 S3: 0 none, else the atom), published by ONE CAS from 0 written in the registry's own
     ;; file. Every change is a swap: pinned, the current value read (tally_atom_now), the new version built by hm_assoc's
     ;; path copy, tally_atom_cas (hold new, drop old, the epoch advanced once) — so THE TALLY reclaims the superseded
     ;; path (the "old roots never retired" defect closes with it) and a lost swap's candidate is held then dropped, freed
     ;; by the flush with the path it copied. No lock and no init flag: the cells those held are retired (header-map.vs).
     ;; tally_reg_new: the registry's first value and its atom, noted by no open log (THE TALLY's quiet: they live for the
     ;; run, or die by the tally — never by a scope's toss) ──
     (wasm/defn tally_reg_new {:export true} []
       (wasm/let [r :- :i32 0
               a :- :i32 0]
         (wasm/drop (tally_quiet_begin))
         (wasm/set! r (hm_create))
         (wasm/when (wasm/>= r 0) (wasm/set! a (tally_atom_new r)))
         (wasm/drop (tally_quiet_end))
         (wasm/when (wasm/< r 0) (wasm/return r))
         a))

     ;; the registry's set-once CAS answered prev (the cell's word before it): 0 — this call's atom n is published, and
     ;; the cell holds it for the run (tally_permanent); else another thread's atom got there first — n, seen by no one,
     ;; is let go (tally_drop: its creator's hold, the last, so the flush frees the atom and drops the empty HAMT it holds)
     ;; and the winner's atom answers
     (wasm/defn tally_reg_settle {:export true} [n prev]
       (wasm/when (wasm/zero? prev)
         (wasm/drop (tally_permanent n))
         (wasm/return n))
       (wasm/drop (tally_drop n))
       prev)

     ;; a kernel module's own long-lived structure (string.vs's intern table nodes): what it allocates between these two
     ;; calls is not noted by an open log — it lives for the run, and no toss decides it. Nests
     (wasm/defn tally_quiet_begin {:export true} []
       (wasm/global-set ThreadUnsafe_TALLY_QUIET (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_QUIET) 1))
       1)
     (wasm/defn tally_quiet_end {:export true} []
       (wasm/global-set ThreadUnsafe_TALLY_QUIET (wasm/- (wasm/global-get ThreadUnsafe_TALLY_QUIET) 1))
       1)

     ;; THE WRITER'S PIN, counted per thread (program_runtime.vs rt-epoch-pin / rt-epoch-unpin). Inside it a value the
     ;; write protocol reads needs no keep: the pin holds back the flush of what the commit drops. Outside it a value an
     ;; atom hands out (a peek) is kept by the open scope (tally_handout) — a later write drops the version, and the flush
     ;; would free it under the reader
     (wasm/defn tally_pin_enter {:export true} []
       (wasm/global-set ThreadUnsafe_TALLY_PINS (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_PINS) 1))
       1)
     (wasm/defn tally_pin_leave {:export true} []
       (wasm/when (wasm/> (wasm/global-get ThreadUnsafe_TALLY_PINS) 0)
         (wasm/global-set ThreadUnsafe_TALLY_PINS (wasm/- (wasm/global-get ThreadUnsafe_TALLY_PINS) 1)))
       1)
     ;; THE SESSION'S TRIP RECOVERY (retire.vs, THIS THREAD'S OPEN PINS): a trip crossing rt-epoch-pin's region leaves its
     ;; count up (rt-epoch-unpin never runs), and while it is up tally_handout keeps nothing — the session holds no writer
     ;; pin at a request's end, so it clears what a trip left. Answers the count cleared
     (wasm/defn tally_pins_reset {:export true} []
       (wasm/let [n :- :i32 (wasm/global-get ThreadUnsafe_TALLY_PINS)]
         (wasm/global-set ThreadUnsafe_TALLY_PINS 0)
         n))
     (wasm/defn tally_handout {:export true} [v]
       (wasm/when (wasm/zero? (wasm/global-get ThreadUnsafe_TALLY_PINS))
         (wasm/drop (tally_scope_keep v)))
       v)

     ;; ── SCOPES ARE ATOMS (Phase 2). A scope (a top-level form, a task, a request, a REPL input) is a slot atom of the
     ;; runtime domain; its state is what it keeps: a 'vec ' FORM block of slots (a full one is replaced by a write: the new
     ;; block's slot 0 holds the old). KEEP is an in-place store, so it holds what it stores (the store rule); nothing
     ;; else marks, journals or scans. The toss drops the scope atom: the counts release its state and whatever only it
     ;; held. No pin lasts the scope's life (the audit's G5): a read is pinned only until its value is kept
     ;; (tally_deref). Promotion is a STORE by the adopter (tally_atom_cas): no copy, no forward table (G3/G4). Scopes nest
     ;; per thread: the parent is kept in the scope atom's word +284 (a raw offset, never an edge — the child does not
     ;; hold its parent; the escape mark that word held is not the tally's).
     ;; L24 R6 (2026-10-25): a scope is no longer an atom — its state never left its thread (the per-thread globals hold
     ;; it; every consumer of a handle was traced), so the atom was an envelope. A scope is its depth until it owns
     ;; something (THE LAZY SCOPE), then its RECORD: the keep block itself, parent @+4 (THE SCOPE RECORD, tl_scope_mat).
     ;; The log was always a per-thread chunk chain, as below; values cross threads by holds, never through a scope.
     ;; THE SCOPE'S LOG (Phase 3; the operator, 2026-10-20 6:36 PM ET: "Just put the journal in an atom and it'll be cross
     ;; thread safe. And they should merge into the runtime atom if they aren't thrown away, for free"). A block no holder
     ;; ever takes — a superseded intermediate of (assoc (assoc m :a 1) :b 2), I-1's thousands per build — never has a count
     ;; to reach zero, so the tally alone cannot find it. The scope's state therefore includes its allocation log: every
     ;; block handed out while the scope is innermost, and every won write's log inside it (spliced on, for free). The toss
     ;; closes that log LOST: what no holder took is freed, without a walk; what a holder took is counted and stays.
     ;; the scope's keep block: the FIRST (prev 0) is small (TALLY_KEEP_FIRST_CLASS: a form keeps its value, a unit a few
     ;; derefs); a full one is replaced by a class-14 block holding it (L24 K3). Word +20 is the block's own capacity
     (wasm/defn- tl_keep_block [prev]
       (wasm/let [cls :- :i32 (wasm/if (wasm/zero? prev) (wasm/global-get TALLY_KEEP_FIRST_CLASS) 14)
               f :- :i32 0]
         (wasm/set! f (tl_alloc cls))
         (wasm/when (wasm/<= f 0) (wasm/unreachable))
         (wasm/i32-store f (wasm/global-get TALLY_TK_VEC_FORM) :memory data)
         ;; word +4: the scope's PARENT (the materialized scope it opened under, 0 the run's; a raw offset, never an edge)
         (wasm/i32-store (wasm/+ f 4) (wasm/if (wasm/zero? prev) 0 (wasm/i32-load (wasm/+ prev 4) :memory data)) :memory data)
         ;; word +8: the scope's DEPTH on its thread (L24 R6, a raw count, never an edge), carried over; like the marker it
         ;; is written before the atom's mint (the slot image is made of these first bytes)
         (wasm/i32-store (wasm/+ f 8) (wasm/if (wasm/zero? prev) 0 (wasm/i32-load (wasm/+ prev 8) :memory data)) :memory data)
         ;; word +12: the scope's log MARKER (the log enclosing the scope's own; a raw offset, never an edge), carried over
         (wasm/i32-store (wasm/+ f 12) (wasm/if (wasm/zero? prev) 0 (wasm/i32-load (wasm/+ prev 12) :memory data)) :memory data)
         (wasm/i32-store (wasm/+ f 20) (wasm/shr-u (wasm/- (class_to_block_size cls) 24) 2) :memory data)
         (wasm/if (wasm/zero? prev)
           (wasm/i32-store (wasm/+ f 16) 0 :memory data)
           (wasm/do (wasm/i32-store (wasm/+ f 24) prev :memory data)
                    (wasm/i32-store (wasm/+ f 16) 1 :memory data)))
         f))

     ;; THE LAZY SCOPE (L24 R6). MEASURED (the port gate's w21 window, kernel 8, counters spliced into the scope path —
     ;; L24-STATUS 10:44 AM ET): 70,202,721 scopes, 40,221,326 (57%) tossed with nothing kept and nothing logged, and 98.7%
     ;; of the keeps of a block were of a PERMANENT block; each scope minted and freed an atom, a keep block and a log
     ;; chunk (~4,700 instructions). An empty scope's toss closes an empty log and drops an atom over an empty keep block:
     ;; it frees nothing and keeps nothing. So a scope OPENS as a depth (the handle: 1, 2, … on its thread; 0 is the run)
     ;; and MATERIALIZES — its record (THE SCOPE RECORD) and its log — at the first thing it must own: a logged
     ;; allocation while it is innermost (tl_log_note, tally_log_open), a keep of a block that is not permanent
     ;; (tally_scope_keep, tally_release), or a carry slot (tally_keep_set). Only the innermost scope materializes; the
     ;; close keeps its value into the parent after the toss (tally_scope_close), and a carry scope is materialized by its
     ;; first keep, made while it is innermost (the loop's entry).
     (wasm/defn tally_scope_open {:export true} []
       (wasm/global-set ThreadUnsafe_TALLY_DEPTH (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_DEPTH) 1))
       (wasm/global-get ThreadUnsafe_TALLY_DEPTH))
     ;; THE READ FLOOR AT THE SCOPE (jit_wasm.vs w5-emit-sc-open-for): the open, and the new depth marked as a read there
     ;; would mark it (tally_floor_mark) — for a scope whose region holds an inline aget, so the read itself pays nothing
     (wasm/defn tally_scope_open_mark {:export true} []
       (wasm/let [d :- :i32 (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_DEPTH) 1)]
         (wasm/global-set ThreadUnsafe_TALLY_DEPTH d)
         (wasm/global-set ThreadUnsafe_TALLY_RMASK
           (wasm/bit-or (wasm/global-get ThreadUnsafe_TALLY_RMASK) (wasm/shl 1 (wasm/select d 31 (wasm/<u d 31)))))
         d))

     ;; materialize the innermost scope when it is not: its record, its log opened
     (wasm/defn- tl_scope_mat_cur {:return :none} []
       (wasm/when (wasm/< (wasm/global-get ThreadUnsafe_TALLY_SDEPTH) (wasm/global-get ThreadUnsafe_TALLY_DEPTH))
         (tl_scope_mat)))

     ;; L24 R6, THE SCOPE RECORD (operator, 2026-10-25: a scope's state never leaves its thread — its atom was an envelope;
     ;; "let's make the scope management cheaper"): a materialized scope IS its keep block — parent @+4, depth @+8, log
     ;; marker @+12, the kept values from +24 — held once by its thread (count 1) and freed whole at the toss (THE
     ;; PRIVATE FREE, the kept values dropped). No atom, no slot image, no CAS when the block chains. MEASURED before (the
     ;; build-18 driver's fuel samples): 3 of 8 in a materialization — the atom's mint and the keep block's hold
     ;; U5.9 1′ (D0-10, 2026-10-30): the record is no longer made here. A materialized scope is a FRAME pushed on this
     ;; thread's frame stack — [keep @+0][parent @+4][depth @+8][marker @+12], every word written before the stack top or
     ;; ThreadUnsafe_TALLY_SCOPE names it (a trap mid-push leaves the old top intact). The keep block (the old record, a
     ;; counted 'vec ' FORM) is made at the scope's first keep (tl_scope_keepblk). MEASURED before (U5.9 lane, 2:26 PM ET
     ;; probe, the vanilla fold v100k): 6.50 of 17.50 materialized scopes a row kept nothing — each paid a record's alloc,
     ;; hold, claim, empty edge walk and free
     (wasm/defn- tl_scope_mat {:return :none} []
       (wasm/let [f :- :i32 (tl_frame_slot)]
         (wasm/i32-store f 0 :memory data)             ;; keep word: 0 = nothing kept yet (D7-32: the FIRST keep goes inline, no block)
         (wasm/i32-store (wasm/+ f 4) (wasm/global-get ThreadUnsafe_TALLY_SCOPE) :memory data)
         (wasm/i32-store (wasm/+ f 8) (wasm/global-get ThreadUnsafe_TALLY_DEPTH) :memory data)
         (wasm/i32-store (wasm/+ f 16) 0 :memory data)  ;; D7-32: the inline keep slot (this frame's own word, written at push)
         ;; THE MARKER: the log enclosing this scope's own (opened next, with no allocation between)
         (wasm/i32-store (wasm/+ f 12) (wasm/global-get ThreadUnsafe_TALLY_LOG) :memory data)
         (wasm/global-set ThreadUnsafe_TALLY_SSP (wasm/+ f 20))   ;; published last (D7-34: the 20-B frame — at +16 the next frame's push overwrites this frame's inline keep slot)
         (wasm/global-set ThreadUnsafe_TALLY_SCOPE f)
         (wasm/global-set ThreadUnsafe_TALLY_SDEPTH (wasm/global-get ThreadUnsafe_TALLY_DEPTH))
         (tl_log_open_raw)))

     ;; U5.9 1′: the address of the next free frame (the stack top), its segment made or entered when the current one is full;
     ;; nothing is written into the frame and the top does not move (tl_scope_mat publishes it)
     (wasm/defn- tl_frame_slot []
       (wasm/let [seg :- :i32 (wasm/global-get ThreadUnsafe_TALLY_SSEG)
               nx :- :i32 0]
         (wasm/when (wasm/zero? seg)
           (wasm/set! seg (tl_frame_seg 0))
           (wasm/global-set ThreadUnsafe_TALLY_SSEG seg)
           (wasm/global-set ThreadUnsafe_TALLY_SSP (wasm/+ seg 20)))   ;; U5.9 1′ + D7-32: the 20-B frame (keepers past the two link words)
         (wasm/when (wasm/>u (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_SSP) 20)
                            (wasm/+ seg (class_to_block_size (wasm/global-get TALLY_FRAME_SEG_CLASS))))
           (wasm/set! nx (wasm/i32-load (wasm/+ seg 4) :memory data))
           (wasm/when (wasm/zero? nx)
             (wasm/set! nx (tl_frame_seg seg))
             (wasm/i32-store (wasm/+ seg 4) nx :memory data))
           (wasm/global-set ThreadUnsafe_TALLY_SSEG nx)
           (wasm/global-set ThreadUnsafe_TALLY_SSP (wasm/+ nx 20)))
         (wasm/global-get ThreadUnsafe_TALLY_SSP)))

     ;; a frame segment after prev (0: the first): its two link words written; its frames are written by their pushes
     (wasm/defn- tl_frame_seg [prev]
       (wasm/let [s :- :i32 (tl_alloc (wasm/global-get TALLY_FRAME_SEG_CLASS))]
         (wasm/when (wasm/<= s 0) (wasm/unreachable))
         (wasm/i32-store s prev :memory data)
         (wasm/i32-store (wasm/+ s 4) 0 :memory data)
         s))

     ;; U5.9 1′: pop the stack down to frame f (the lowest frame a toss pops): the top is f again, in f's segment
     (wasm/defn- tl_frame_pop_to {:return :none} [f]
       (wasm/let [seg :- :i32 (wasm/global-get ThreadUnsafe_TALLY_SSEG)
               sz :- :i32 (class_to_block_size (wasm/global-get TALLY_FRAME_SEG_CLASS))]
         (wasm/block found
           (wasm/loop l
             (wasm/when (wasm/zero? seg) (wasm/unreachable))   ;; f is no frame of this thread's stack: a defect
             (wasm/br-if found (wasm/bit-and (wasm/>=u f (wasm/+ seg 16)) (wasm/<u f (wasm/+ seg sz))))
             (wasm/set! seg (wasm/i32-load seg :memory data))
             (wasm/br l)))
         (wasm/global-set ThreadUnsafe_TALLY_SSEG seg)
         (wasm/global-set ThreadUnsafe_TALLY_SSP f)))

     ;; U5.9 1′: frame s's keep block — made at the scope's first keep (tl_keep_block 0, held once by the thread, its count
     ;; 1: the private free claims it at the toss) and named by the frame's keep word, a raw word (never an edge)
     (wasm/defn- tl_scope_keepblk [s]
       (wasm/let [f :- :i32 (wasm/i32-load s :memory data)]
         (wasm/when (wasm/zero? f)
           (wasm/set! f (tl_keep_block 0))
           (wasm/drop (tally_hold f))   ;; the thread's hold
           (wasm/i32-store s f :memory data))
         (wasm/when (wasm/= f (wasm/global-get TALLY_KEEP_INLINE))
           ;; D7-32: the scope was INLINE (one value at +16) and something needs a keep block now (a carry slot, or a
           ;; second distinct keep via the old path): promote, carrying the inline value into slot 0 exactly once.
           (wasm/let [b :- :i32 (tl_keep_block 0)]
             (wasm/drop (tally_hold b))                 ;; the thread's hold of the new block
             (wasm/i32-store (wasm/+ b 16) 1 :memory data)
             (wasm/i32-store (wasm/+ (wasm/+ b 24) 0) (wasm/i32-load (wasm/+ s 16) :memory data) :memory data)
             (wasm/i32-store s b :memory data)
             (wasm/i32-store (wasm/+ s 16) 0 :memory data)
             (wasm/set! f b)))
         f))

     ;; U5.9 1′ / 4′: THE THREAD'S RELEASE — the tally throws its per-thread backing away on its own thread: every staged
     ;; chunk and the three stages, every frame segment. A frame still open is abandoned (its keep block's hold leaks, nothing
     ;; it kept is freed), as an orphaned record was. alloc.vs alloc_release_thread_pages calls it first (a worker's exit);
     ;; the main thread's end of run is its other caller (a link input: before _start's proc_exit). Answers the blocks freed
     (wasm/defn tally_thread_release {:export true} []
       (wasm/let [freed :- :i32 0
               s :- :i32 0
               n :- :i32 0
               k :- :i32 0
               nx :- :i32 0
               tail :- :i32 0
               head :- :i32 0]
         ;; D59: this thread's pending chain is spliced onto the shared stack before anything is thrown
         ;; away — the chain's tail is linked to the old head, then one CAS publishes the chain; a lost CAS
         ;; re-reads the head and re-links. The next flush on any thread drains it (tl_zp_drain). This is
         ;; the tally's one teardown funnel: a chain changes owners here or in a drain, nowhere else
         (wasm/when (wasm/not= (wasm/global-get ThreadUnsafe_TALLY_PEND) 0)
           (wasm/set! tail (wasm/global-get ThreadUnsafe_TALLY_PEND))
           (wasm/block wd
             (wasm/loop wl
               (wasm/br-if wd (wasm/zero? (wasm/i32-load tail :memory data)))
               (wasm/set! tail (wasm/i32-load tail :memory data))
               (wasm/br wl)))
           (wasm/block xd
             (wasm/loop xl
               (wasm/set! head (wasm/atomic-load :i32 (wasm/global-get TALLY_ZP_HEAD_OFF)))
               (wasm/i32-store tail head :memory data)
               (wasm/br-if xd (wasm/= (wasm/atomic-rmw-cas :i32 (wasm/global-get TALLY_ZP_HEAD_OFF) head (wasm/global-get ThreadUnsafe_TALLY_PEND)) head))
               (wasm/br xl)))
           (wasm/global-set ThreadUnsafe_TALLY_PEND 0))
         ;; the stages: each staged chunk, then the stage
         (wasm/set! k 0)
         (wasm/block sd
           (wasm/loop sl
             (wasm/br-if sd (wasm/>=u k 3))
             (wasm/set! s (wasm/if (wasm/= k 0) (wasm/global-get ThreadUnsafe_TALLY_CSTK5)
                            (wasm/if (wasm/= k 1) (wasm/global-get ThreadUnsafe_TALLY_CSTK6) (wasm/global-get ThreadUnsafe_TALLY_CSTK14))))
             (wasm/when (wasm/not= s 0)
               (wasm/set! n (wasm/i32-load s :memory data))
               (wasm/block cd
                 (wasm/loop cl
                   (wasm/br-if cd (wasm/zero? n))
                   (wasm/set! n (wasm/- n 1))
                   (wasm/drop (free_block_off (wasm/i32-load (wasm/+ (wasm/+ s 4) (wasm/shl n 2)) :memory data)))
                   (wasm/set! freed (wasm/+ freed 1))
                   (wasm/br cl)))
               (wasm/drop (free_block_off s))
               (wasm/set! freed (wasm/+ freed 1)))
             (wasm/set! k (wasm/+ k 1))
             (wasm/br sl)))
         (wasm/global-set ThreadUnsafe_TALLY_CSTK5 0)
         (wasm/global-set ThreadUnsafe_TALLY_CSTK6 0)
         (wasm/global-set ThreadUnsafe_TALLY_CSTK14 0)
         ;; the frame segments: down to the first by the prev words, then up by the next words, each freed
         (wasm/set! s (wasm/global-get ThreadUnsafe_TALLY_SSEG))
         (wasm/when (wasm/not= s 0)
           (wasm/block bd
             (wasm/loop bl
               (wasm/br-if bd (wasm/zero? (wasm/i32-load s :memory data)))
               (wasm/set! s (wasm/i32-load s :memory data))
               (wasm/br bl)))
           (wasm/block fd
             (wasm/loop fl
               (wasm/br-if fd (wasm/zero? s))
               (wasm/set! nx (wasm/i32-load (wasm/+ s 4) :memory data))
               (wasm/drop (free_block_off s))
               (wasm/set! freed (wasm/+ freed 1))
               (wasm/set! s nx)
               (wasm/br fl))))
         (wasm/global-set ThreadUnsafe_TALLY_SSEG 0)
         (wasm/global-set ThreadUnsafe_TALLY_SSP 0)
         (wasm/global-set ThreadUnsafe_TALLY_SCOPE 0)
         (wasm/global-set ThreadUnsafe_TALLY_SDEPTH 0)
         ;; THE READ FLOOR: the marks go, and the floor chain is abandoned as an open frame's keep block is (its hold leaks,
         ;; nothing it kept is freed)
         (wasm/global-set ThreadUnsafe_TALLY_RMASK 0)
         (wasm/global-set ThreadUnsafe_TALLY_FLR 0)
         (wasm/global-set ThreadUnsafe_TALLY_MAIN 0)
         ;; THIS THREAD'S OPEN PINS (retire.vs): any still noted are released, and the note block is thrown away
         (wasm/drop (retire_thread_unpin_all 1))
         (wasm/global-set ThreadUnsafe_TALLY_PINS 0)
         freed))

     ;; a materialized scope's parent (+4), depth (+8) and log marker (+12)
     (wasm/defn- tl_scope_parent [s] (wasm/i32-load (wasm/+ s 4) :memory data))
     (wasm/defn- tl_scope_depth [s] (wasm/i32-load (wasm/+ s 8) :memory data))
     (wasm/defn- tl_scope_marker [s] (wasm/i32-load (wasm/+ s 12) :memory data))

     ;; the materialized scope at depth d (the innermost materialized first when d is the innermost open scope); a scope
     ;; at d that is not materialized below the innermost is a caller's defect (the emitter's carry keeps are made at the
     ;; loop's entry, while the carry scope is innermost): a trap
     (wasm/defn- tl_scope_at [d]
       (wasm/let [s :- :i32 0]
         (wasm/when (wasm/= d (wasm/global-get ThreadUnsafe_TALLY_DEPTH)) (tl_scope_mat_cur))
         (wasm/set! s (wasm/global-get ThreadUnsafe_TALLY_SCOPE))
         (wasm/block d0
           (wasm/loop l
             (wasm/br-if d0 (wasm/zero? s))
             (wasm/br-if d0 (wasm/<= (tl_scope_depth s) d))
             (wasm/set! s (tl_scope_parent s))
             (wasm/br l)))
         (wasm/when (wasm/zero? s) (wasm/unreachable))
         (wasm/when (wasm/not= (tl_scope_depth s) d) (wasm/unreachable))
         s))

     ;; close logs LOST down to and including the one whose enclosing log is marker: the scope's own, and any write
     ;; attempt's left open inside it (an exception unwound past its close)
     (wasm/defn- tl_close_to {:return :none} [marker]
       (wasm/let [lg :- :i32 0
               o :- :i32 0]
         (wasm/block done
           (wasm/loop l
             (wasm/set! lg (wasm/global-get ThreadUnsafe_TALLY_LOG))
             (wasm/br-if done (wasm/zero? lg))
             (wasm/set! o (wasm/i32-load (wasm/+ lg 8) :memory data))
             (wasm/drop (tally_log_close 0))
             (wasm/br-if done (wasm/= o marker))
             (wasm/br l)))))

     ;; this thread's open scope (its depth: 0 is the run's)
     (wasm/defn tally_scope_current {:export true} []
       (wasm/global-get ThreadUnsafe_TALLY_DEPTH))

     ;; the open scope keeps v (holds it); answers v. No scope open: the run's scope keeps it (tl_keep_run)
     (wasm/defn tally_scope_keep {:export true} [v]
       (tl_scope_keep_d v (tl_desc v)))
     ;; T3 (2026-12-03), DERIVE ONCE: the keep with v's descriptor d = tl_desc(v) in hand. Before, one keep derived it three
     ;; times — tl_keep_skip here, tl_keep_skip again inside tl_keep_in, tally_hold's — and tl_dn twice; now once (tl_desc is
     ;; a pure read, so deriving it before the depth test changes nothing the test reads). tally_release's keepers
     ;; (tl_keep_rel_d) pass the d they derived. The second skip test is gone: between the two only tl_scope_mat_cur runs
     ;; (this thread's frame push and its log's chunk — no hold, drop or free of v), so on this thread the second answer was
     ;; the first; another thread can change it only by tally_permanent's CAS to TALLY_CPERM, and then the hold below finds
     ;; CPERM and changes nothing (tl_hold_one_dn's first arm), the slot records v, and the toss's drop of a CPERM block
     ;; changes nothing (tl_drop_yd) — the same counts and the same frees as answering the second skip. Exact under THE
     ;; DESCRIPTOR'S STABILITY (S1): the caller holds v (its pin, or its own hold) across the keep
     (wasm/defn- tl_scope_keep_d [v d]
       (wasm/when (wasm/zero? (wasm/global-get ThreadUnsafe_TALLY_DEPTH)) (wasm/return (tl_keep_run_d v d)))
       (wasm/when (tl_keep_skip_d d) (wasm/return v))
       (tl_scope_mat_cur)
       (tl_keep_in_d (wasm/global-get ThreadUnsafe_TALLY_SCOPE) v d))
     ;; D58 MOVE 3 (E9): the strict keep -- 1 kept / 0 REFUSED, the refusal threaded out instead of swallowed.
     ;; The dedupe arms (skip / inline value already v / newest slot already v / the run scope's KEPT bit) answer
     ;; 1 WITHOUT a new hold, justified by the pairing invariant (a recorded slot owns exactly one count unit
     ;; from its recording hold until it is unrecorded at scope close, so count >= 1 stands and the flush's
     ;; claim CAS cannot fire). As defence in depth each dedupe arm validates the count word once and TRAPS on
     ;; 0 or CDEAD -- a pairing break announces itself instead of silently serving an unprotected value.
     ;; T3 (2026-12-03): the validation with v's descriptor d = tl_desc(v) in hand (the strict keeps derived it) — the same
     ;; one count-word load and the same trap. tl_keep_validate itself had no other caller
     (wasm/defn- tl_keep_validate_d [d]
       (wasm/let [c :- :i32 0]
         (wasm/when (wasm/not= d 0)
           (wasm/set! c (tl_count_word d))
           (wasm/when (wasm/bit-or (wasm/zero? c) (wasm/= c (wasm/global-get TALLY_CDEAD)))
             (wasm/unreachable)))
         1))
     ;; T3: the strict run keep derives v's descriptor once for its tests, its validation and its hold (tl_desc 2 -> 1;
     ;; THE DESCRIPTOR'S STABILITY (S1): the caller holds v)
     (wasm/defn- tl_keep_run_strict [v]
       (wasm/let [d :- :i32 (tl_desc v)]
         (wasm/when (wasm/zero? d) (wasm/return 1))
         (wasm/when (wasm/= (tl_count_word d) (wasm/global-get TALLY_CPERM)) (wasm/return 1))
         (wasm/when (wasm/= (alloc_kstat_block_free v) 1) (wasm/return 0))   ;; dangling: nothing kept
         (wasm/when (tl_set_flag d (wasm/global-get TALLY_F_KEPT))
           (wasm/drop (tl_keep_validate_d d))
           (wasm/return 1))
         (wasm/if (wasm/zero? (tl_hold_dv v d))
           (wasm/do (wasm/drop (tl_take_flag d (wasm/global-get TALLY_F_KEPT))) 0)
           1)))
     ;; T3 (2026-12-03): tl_keep_in_strict with v's descriptor d in hand, its skip test already asked by its one caller
     ;; (tally_scope_keep_strict, on the same d, with only tl_scope_mat_cur between: the argument at tl_scope_keep_d). Every
     ;; tally_hold v is tl_hold_dv v d and every tl_keep_validate v is tl_keep_validate_d d (tl_desc 2-3 -> 0 here)
     (wasm/defn- tl_keep_in_strict_d [s v d]
       (wasm/let [f :- :i32 0
               n :- :i32 0
               nf :- :i32 0]
         (wasm/when (wasm/zero? s) (wasm/return (tl_keep_run_strict v)))
         (wasm/set! f (wasm/i32-load s :memory data))
         (wasm/when (wasm/zero? f)
           (wasm/return (wasm/if (wasm/zero? (tl_hold_dv v d))
                          0
                          (wasm/do (wasm/i32-store s (wasm/global-get TALLY_KEEP_INLINE) :memory data)
                                   (wasm/i32-store (wasm/+ s 16) v :memory data)
                                   1))))
         (wasm/when (wasm/= f (wasm/global-get TALLY_KEEP_INLINE))
           (wasm/if (wasm/= (wasm/i32-load (wasm/+ s 16) :memory data) v)
             (wasm/do (wasm/drop (tl_keep_validate_d d)) (wasm/return 1))
             (wasm/do
               (wasm/when (wasm/zero? (tl_hold_dv v d)) (wasm/return 0))
               (wasm/set! nf (tl_keep_block 0))
               (wasm/drop (tally_hold nf))
               (wasm/i32-store (wasm/+ nf 16) 1 :memory data)
               (wasm/i32-store (wasm/+ (wasm/+ nf 24) 0) (wasm/i32-load (wasm/+ s 16) :memory data) :memory data)
               (wasm/i32-store (wasm/+ (wasm/+ nf 24) 4) v :memory data)
               (wasm/i32-store (wasm/+ nf 16) 2 :memory data)
               (wasm/i32-store s nf :memory data)
               (wasm/i32-store (wasm/+ s 16) 0 :memory data)
               (wasm/return 1))))
         (wasm/set! n (wasm/i32-load (wasm/+ f 16) :memory data))
         (wasm/when (wasm/> n 0)
           (wasm/when (wasm/= (wasm/i32-load (wasm/+ (wasm/+ f 24) (wasm/shl (wasm/- n 1) 2)) :memory data) v)
             (wasm/drop (tl_keep_validate_d d))
             (wasm/return 1)))
         (wasm/when (wasm/zero? (tl_hold_dv v d)) (wasm/return 0))
         (wasm/when (wasm/>=u n (wasm/i32-load (wasm/+ f 20) :memory data))
           (wasm/set! nf (tl_keep_block f))
           (wasm/drop (tally_hold nf))
           (wasm/drop (tally_drop f))
           (wasm/i32-store s nf :memory data)
           (wasm/set! f nf)
           (wasm/set! n 1))
         (wasm/i32-store (wasm/+ (wasm/+ f 24) (wasm/shl n 2)) v :memory data)
         (wasm/i32-store (wasm/+ f 16) (wasm/+ n 1) :memory data)
         1))
     ;; T3: v's descriptor derived once for the skip test and tl_keep_in_strict_d (before: tl_keep_skip here, again inside
     ;; tl_keep_in_strict, and each tally_hold / tl_keep_validate). The depth-0 arm is unchanged (tl_keep_run_strict derives
     ;; its own, once)
     (wasm/defn tally_scope_keep_strict {:export true} [v]
       (wasm/let [d :- :i32 0]
         (wasm/when (wasm/zero? (wasm/global-get ThreadUnsafe_TALLY_DEPTH)) (wasm/return (tl_keep_run_strict v)))
         (wasm/set! d (tl_desc v))
         (wasm/when (tl_keep_skip_d d) (wasm/return 1))
         (tl_scope_mat_cur)
         (tl_keep_in_strict_d (wasm/global-get ThreadUnsafe_TALLY_SCOPE) v d)))
     ;; the handout, strict (E9/E11): inside the writer's pin the pin keeps it (1, nothing recorded); outside,
     ;; the strict keep's answer.
     (wasm/defn tally_handout_strict {:export true} [v]
       (wasm/if (wasm/zero? (wasm/global-get ThreadUnsafe_TALLY_PINS))
         (tally_scope_keep_strict v)
         1))

     ;; a value no scope need keep: no block, or a PERMANENT one (its count all ones: a table's, a cache's, an interned
     ;; literal — never freed). MEASURED (L24 R6): 46,684,738 of 47,283,856 keeps of a block in one window were of these
     (wasm/defn- tl_keep_skip [v]
       (tl_keep_skip_d (tl_desc v)))   ;; once: tl_is_block is this same descriptor's existence
     ;; T3 (2026-12-03): tl_keep_skip's body with v's descriptor d = tl_desc(v) in hand (0: no block), unchanged — the keeps
     ;; that derived d for their hold too ask through it
     (wasm/defn- tl_keep_skip_d [d]
       (wasm/when (wasm/zero? d) (wasm/return 1))
       ;; THE SPIKE, U1_DERIVE set (header-map.vs U1_OFF 972): 22f1b1c132^ tally.vs:2083, the count read with its own
       ;; page derivation; clear (the default): Unit 1's, one plain load added
       (wasm/if (wasm/bit-and (wasm/i32-load (wasm/global-get U1_OFF) :memory data) (wasm/global-get U1_DERIVE))
         (wasm/= (tl_count_word d) (wasm/global-get TALLY_CPERM))
         (tl_keep_skip_dn d (tl_dn d))))
     ;; the same with the block's descriptor d (non-zero) and its geometry n in hand (T1 item 5: the close path derives
     ;; them once, tally_scope_close)
     (wasm/defn- tl_keep_skip_dn [d n]
       (wasm/= (tl_count_word_n d n) (wasm/global-get TALLY_CPERM)))

     ;; THE RUN'S SCOPE: no scope open on the thread is the run itself (a compile, a program's top level, a REPL's), which
     ;; never tosses. It keeps a block by HOLDING it once — the run-kept bit says it already has — and never lets go, so a
     ;; read outside every scope costs one bit per distinct value, not a slot per read; it opens no log (no toss would
     ;; close it). MEASURED without it (chain-p3b, gen-0's smoke): the compile verb opens no scope, a deref there kept
     ;; nothing, and the next write's flush freed what the analyzer still read — `Unable to resolve symbol: x`
     (wasm/defn- tl_keep_run [v]
       (tl_keep_run_d v (tl_desc v)))
     ;; T3 (2026-12-03): the run's keep with v's descriptor d = tl_desc(v) in hand — tl_keep_run's body from its d on, its
     ;; hold through tl_hold_dv v d (tally_hold derived d a second time: tl_desc 2 -> 1 a keep, and 0 more for a caller
     ;; that passes its own d: tl_scope_keep_d's depth-0 arm, tally_store_rel, the read floor). Exact under THE DESCRIPTOR'S
     ;; STABILITY (S1): the caller holds v across the keep
     (wasm/defn- tl_keep_run_d [v d]
       (wasm/when (wasm/zero? d) (wasm/return v))
       (wasm/when (wasm/= (tl_count_word d) (wasm/global-get TALLY_CPERM)) (wasm/return v))   ;; permanent: nothing to keep
       (wasm/when (wasm/= (alloc_kstat_block_free v) 1) (wasm/return v))   ;; a dangling reference is its caller's
       (wasm/when (tl_set_flag d (wasm/global-get TALLY_F_KEPT)) (wasm/return v))
       ;; THE REFUSED HOLD: the run-kept bit is this keep's record — taken back when the hold is refused (a block a flush
       ;; claimed after the free test above), so no later keep reads the bit and skips its own hold
       (wasm/when (wasm/zero? (tl_hold_dv v d))
         (wasm/drop (tl_take_flag d (wasm/global-get TALLY_F_KEPT))))
       v)

     ;; scope s keeps v (answers v). The newest value s kept is kept once however often it is handed out again (a loop
     ;; that derefs an unchanged atom keeps one slot); s 0 is the run's scope.
     ;; T3 (2026-12-03): tl_keep_in became tl_keep_in_d — v's descriptor d = tl_desc(v) in hand from its one caller
     ;; (tl_scope_keep_d), which asked the skip test on that d; the second test here is gone (the argument at
     ;; tl_scope_keep_d), and each tally_hold v is tl_hold_dv v d (tally_hold's own body, tl_desc not re-derived: THE
     ;; DESCRIPTOR'S STABILITY, S1 — the caller holds v)
     (wasm/defn- tl_keep_in_d [s v d]
       (wasm/let [f :- :i32 0
               n :- :i32 0
               nf :- :i32 0]
         (wasm/when (wasm/zero? s) (wasm/return (tl_keep_run_d v d)))
         (wasm/set! f (wasm/i32-load s :memory data))   ;; the frame's keep word: 0 none, KEEP_INLINE one kept inline, else a block
         (wasm/when (wasm/zero? f)
           ;; D7-32 (the lazy keep): the scope's FIRST keep stores the value INLINE in the frame — no class-5 block.
           ;; The value's hold is taken below (a refused hold records nothing, rule 2), so the frame's inline word is
           ;; written only after the hold took.
           (wasm/if (wasm/zero? (tl_hold_dv v d))
             (wasm/return v)
             (wasm/do (wasm/i32-store s (wasm/global-get TALLY_KEEP_INLINE) :memory data)
                      (wasm/i32-store (wasm/+ s 16) v :memory data)
                      (wasm/return v))))
         (wasm/when (wasm/= f (wasm/global-get TALLY_KEEP_INLINE))
           ;; INLINE already: dedupe against the one inline value; a SECOND distinct value promotes to a keep block,
           ;; carrying the inline value over into slot 0 exactly once (rule 1: no double drop, no lost drop).
           (wasm/if (wasm/= (wasm/i32-load (wasm/+ s 16) :memory data) v)
             (wasm/return v)
             (wasm/do
               ;; THE REFUSED HOLD before the promotion: a refused v leaves the scope inline as it was
               (wasm/when (wasm/zero? (tl_hold_dv v d)) (wasm/return v))
               (wasm/set! nf (tl_keep_block 0))
               (wasm/drop (tally_hold nf))              ;; the thread's hold of the new block
               (wasm/i32-store (wasm/+ nf 16) 1 :memory data)               ;; count: 1 slot now
               (wasm/i32-store (wasm/+ (wasm/+ nf 24) 0) (wasm/i32-load (wasm/+ s 16) :memory data) :memory data)  ;; the carried inline value
               (wasm/i32-store (wasm/+ (wasm/+ nf 24) 4) v :memory data)  ;; the new second value
               (wasm/i32-store (wasm/+ nf 16) 2 :memory data)               ;; count: 2 slots
               (wasm/i32-store s nf :memory data)                          ;; the keep word follows it (a raw word)
               (wasm/i32-store (wasm/+ s 16) 0 :memory data)               ;; the inline slot is no longer a kept value (the block owns it)
               (wasm/return v))))
         ;; a keep BLOCK already (the frame's keep word is the block): the today path — dedupe against the newest, then the
         ;; refused hold, then append / chain a full block
         (wasm/set! n (wasm/i32-load (wasm/+ f 16) :memory data))
         (wasm/when (wasm/> n 0)
           (wasm/when (wasm/= (wasm/i32-load (wasm/+ (wasm/+ f 24) (wasm/shl (wasm/- n 1) 2)) :memory data) v)
             (wasm/return v)))
         ;; THE REFUSED HOLD: the hold before the record — a refused one leaves the scope as it was (no slot, no growth)
         (wasm/when (wasm/zero? (tl_hold_dv v d)) (wasm/return v))
         (wasm/when (wasm/>=u n (wasm/i32-load (wasm/+ f 20) :memory data))
           ;; full: a new keep block holding the old one (its slot 0) — the thread's hold moves to it and the frame's keep
           ;; word follows it (a raw word)
           (wasm/set! nf (tl_keep_block f))
           (wasm/drop (tally_hold nf))
           (wasm/drop (tally_drop f))
           (wasm/i32-store s nf :memory data)
           (wasm/set! f nf)
           (wasm/set! n 1))
         (wasm/i32-store (wasm/+ (wasm/+ f 24) (wasm/shl n 2)) v :memory data)
         (wasm/i32-store (wasm/+ f 16) (wasm/+ n 1) :memory data)
         v))

     ;; THE HANDOVER (1BRC Unit 1, PLANS.md Area 2 Option C merged with tally T2): scope s keeps v with the CALLER'S hold —
     ;; tl_keep_in's body with no tally_hold of v. The caller (tally_scope_close) already holds v once and has already
     ;; asked tl_keep_skip. Answers 1 when that hold is now recorded (v's slot owns it: the inline word, a promoted block's
     ;; slot 1, an appended slot), 0 when the caller must drop it: s 0 (the run's scope, which keeps by its own hold or its
     ;; KEPT bit — tl_keep_run), the inline value already v, the newest slot already v. There is no refusal arm: v is held,
     ;; so tl_keep_in's two refused-hold tests have no counterpart here, and every branch either records v or answers 0.
     ;; The new keep block's own hold (tally_hold nf, the thread's) stays as in tl_keep_in: a fresh quiet block is never
     ;; refused (not CDEAD, not free); were it ever refused, v stays recorded in it — a leak, never a free of v under the
     ;; form that returns it (rule 12: leak over use-after-free). Counts: today's close is +1 (its hold), +1 (the keep's),
     ;; -1 (its drop); this is +1 recorded — the same at every quiescent point and never lower at any instant
     (wasm/defn- tl_keep_in_owned [s v]
       (wasm/let [f :- :i32 0
               n :- :i32 0
               nf :- :i32 0]
         (wasm/when (wasm/zero? s)
           (wasm/drop (tl_keep_run v))
           (wasm/return 0))
         (wasm/set! f (wasm/i32-load s :memory data))
         (wasm/when (wasm/zero? f)
           ;; D7-32: the scope's first keep, inline — v's hold is the caller's
           (wasm/i32-store s (wasm/global-get TALLY_KEEP_INLINE) :memory data)
           (wasm/i32-store (wasm/+ s 16) v :memory data)
           (wasm/return 1))
         (wasm/when (wasm/= f (wasm/global-get TALLY_KEEP_INLINE))
           (wasm/when (wasm/= (wasm/i32-load (wasm/+ s 16) :memory data) v) (wasm/return 0))
           ;; a SECOND distinct value: promote, the inline value carried into slot 0 exactly once, v into slot 1
           (wasm/set! nf (tl_keep_block 0))
           (wasm/drop (tally_hold nf))              ;; the thread's hold of the new block (its slots not yet written: none held)
           (wasm/i32-store (wasm/+ nf 16) 1 :memory data)
           (wasm/i32-store (wasm/+ nf 24) (wasm/i32-load (wasm/+ s 16) :memory data) :memory data)
           (wasm/i32-store (wasm/+ nf 28) v :memory data)
           (wasm/i32-store (wasm/+ nf 16) 2 :memory data)
           (wasm/i32-store s nf :memory data)
           (wasm/i32-store (wasm/+ s 16) 0 :memory data)
           (wasm/return 1))
         ;; a keep BLOCK: dedupe against the newest, then append / chain a full block, as tl_keep_in
         (wasm/set! n (wasm/i32-load (wasm/+ f 16) :memory data))
         (wasm/when (wasm/> n 0)
           (wasm/when (wasm/= (wasm/i32-load (wasm/+ (wasm/+ f 24) (wasm/shl (wasm/- n 1) 2)) :memory data) v)
             (wasm/return 0)))
         (wasm/when (wasm/>=u n (wasm/i32-load (wasm/+ f 20) :memory data))
           (wasm/set! nf (tl_keep_block f))
           (wasm/drop (tally_hold nf))
           (wasm/drop (tally_drop f))
           (wasm/i32-store s nf :memory data)
           (wasm/set! f nf)
           (wasm/set! n 1))
         (wasm/i32-store (wasm/+ (wasm/+ f 24) (wasm/shl n 2)) v :memory data)
         (wasm/i32-store (wasm/+ f 16) (wasm/+ n 1) :memory data)
         1))

     ;; L24 K7 (2026-10-24): scope s's keep slot j holds v, replacing what it held (v held, the old dropped) — A LOOP'S
     ;; CARRY: the emitter opens a carry scope around a loop whose locals carry slab offsets and keeps each carried value
     ;; at its own slot, replaced at every recur; the carry scope's toss — the loop's value leaf, or a throw's pop
     ;; (tally_scope_toss) — drops the current ones. MEASURED before (vs/spike/l24/q11_loop_throw.vs): the carried holds
     ;; (r.hs at a recur, r.ls at the next) were skipped by a throw out of the loop, 17 blocks kept a round. Slots below
     ;; j not yet kept read 0 (a drop of 0 is none). The carry scope keeps nothing else but the loop's value at its leaf,
     ;; so its first keep block never chains below the emitter's bound (j < 24)
     (wasm/defn tally_keep_set {:export true} [d j v]
       (wasm/let [f :- :i32 0
               n :- :i32 0
               old :- :i32 0
               s :- :i32 (tl_scope_at d)]   ;; THE LAZY SCOPE: the carry scope is materialized by its first keep (the loop's entry)
         (wasm/set! f (tl_scope_keepblk s))   ;; U5.9 1′: s is a frame; the carry slots live in its keep block
         (wasm/when (wasm/>=u j (wasm/i32-load (wasm/+ f 20) :memory data)) (wasm/unreachable))
         (wasm/set! n (wasm/i32-load (wasm/+ f 16) :memory data))
         (wasm/block filled
           (wasm/loop fill
             (wasm/br-if filled (wasm/>u n j))
             (wasm/i32-store (wasm/+ (wasm/+ f 24) (wasm/shl n 2)) 0 :memory data)
             (wasm/set! n (wasm/+ n 1))
             (wasm/br fill)))
         (wasm/i32-store (wasm/+ f 16) n :memory data)
         (wasm/set! old (wasm/i32-load (wasm/+ (wasm/+ f 24) (wasm/shl j 2)) :memory data))
         (wasm/when (wasm/not= old v)
           ;; THE REFUSED HOLD: the slot records v only when its hold took (a refused v reads 0, as a scalar does), so
           ;; the next replacement or the toss never drops a block the slot never held
           (wasm/i32-store (wasm/+ (wasm/+ f 24) (wasm/shl j 2))
                           (wasm/if (tl_is_block v) (wasm/if (tally_hold v) v 0) 0) :memory data)
           (wasm/when (wasm/not= old 0) (wasm/drop (tally_drop old))))
         v))

     ;; RELEASE: a raw holder (a var's root row, a binding frame, an atom's meta cell, a runtime table) lets v go while the
     ;; program may still hold v uncounted — handed out with no keep. A drop alone would free it at the next flush, under that
     ;; holder. So a scope keeps v first — the thread's innermost (bottom 0: a binding's value, whose body ran inside it; no
     ;; scope open, the run's) or the run's (bottom 1: a var's replaced root, which a frame of any scope may still read) or
     ;; THE READ FLOOR's (bottom 2: an in-place store's old, pstore — kept until the toss of the lowest depth a frame that
     ;; read such a slot uncounted still runs at, tl_floor_rel) — and v lives until that scope's toss (the run's: never);
     ;; then the holder's hold goes
     ;; T3 (2026-12-03), DERIVE ONCE: v's descriptor d = tl_desc(v) derived once for the whole release. Before, each of
     ;; tl_is_block, tl_is_logged, tl_is_logheld, tl_counted (once or twice), the keeper's skip tests and hold, and
     ;; tally_drop derived it again — a counted release kept by its innermost scope paid tl_desc ~7 times, a plain read-floor
     ;; release 4; now once. Each test is the same atomic load of the same FLAGS word in the same order (tl_has_d), each
     ;; keep the same body (tl_keep_rel_d and below), the drop tally_drop's own body (tl_drop_dv: tally_drop v is
     ;; (if (zero? (tl_drop_y v)) 0 1)). Exact under THE DESCRIPTOR'S STABILITY (S1): the raw holder letting v go holds it
     ;; until this call's own drop, which is the release's last step
     (wasm/defn tally_release {:export true} [v bottom]
       (wasm/let [d :- :i32 (tl_desc v)]
         (wasm/when (wasm/zero? d) (wasm/return 0))   ;; tl_is_block v
         ;; THE LOG'S HOLD (Unit E): a block an open log still notes is that log's until its close — every frame that may
         ;; still read it runs inside the log's scope — so the holder's count simply goes (a log-held block), or there is
         ;; nothing to do (one no holder counted: the log frees it at its close). MEASURED before (the Unit D builder): the
         ;; run's scope kept every value a raw holder let go — each new number's box the int memo evicted (one 32-B block a
         ;; `swap!` of a counter), each future (the core's " vs-yield-scope" row), each agent action's held sends, each
         ;; watch map add-watch / remove-watch replaced
         (wasm/when (tl_has_d d (wasm/global-get TALLY_F_LOGGED))   ;; tl_is_logged v
           (wasm/when (tl_has_d d (wasm/global-get TALLY_F_LOGHELD)) (wasm/drop (tl_drop_dv v d)) (wasm/return 0))
           (wasm/when (wasm/zero? (tl_has_d d (wasm/global-get TALLY_F_PUB))) (wasm/return 0)))
         ;; a value no holder ever counted (stored by a path the store rule did not see) is only kept: a drop would free it
         (wasm/when (wasm/zero? (tl_has_d d (wasm/global-get TALLY_F_PUB)))   ;; tl_counted v
           ;; THE READ FLOOR: whoever holds a value no holder counted is unknown — bottom 2 keeps it for the run here, so
           ;; tl_floor_rel needs no count test of its own
           (wasm/drop (tl_keep_rel_d v d (wasm/select 1 bottom (wasm/= bottom 2))))
           (wasm/return 0))
         (wasm/drop (tl_keep_rel_d v d bottom))
         (wasm/if (wasm/zero? (tl_drop_dv v d)) 0 1)))   ;; tally_drop v

     ;; the release's keeper: the thread's innermost scope (bottom 0: materialized when it must keep v), the run's (bottom
     ;; 1), or THE READ FLOOR's (bottom 2, pstore: tl_floor_rel).
     ;; T3: tl_keep_rel became tl_keep_rel_d (its one caller is tally_release), v's descriptor d in hand: tl_keep_run v ->
     ;; tl_keep_run_d v d, tally_scope_keep v -> tl_scope_keep_d v d (tally_scope_keep's own body), tl_floor_rel ->
     ;; tl_floor_rel_d
     (wasm/defn- tl_keep_rel_d [v d bottom]
       (wasm/if (wasm/= bottom 2)
         (tl_floor_rel_d v d)
         (wasm/if (wasm/not= bottom 0) (tl_keep_run_d v d) (tl_scope_keep_d v d))))

     ;; ── THE READ FLOOR (bottom 2: pstore's release narrowed from the run to the scope of the task) ──────────────────────
     ;; An in-place store (pstore: a builder's slot, a stream's) lets go of old, which a frame may still hold UNCOUNTED: a
     ;; read of that slot handed it out with no keep (an aget, an nth, a seq step). Such a frame read it while some depth k
     ;; was this thread's innermost scope, and it holds it no longer than that scope is open — a value leaving a scope
     ;; leaves through its close, which keeps it in the parent (tally_scope_close), or through a counted store. Every such
     ;; read marks its depth (RMASK bit min(k, 31)): a runtime row's read through tally_floor_mark, an inline aget's at its
     ;; scope's open (tally_scope_open_mark, THE READ FLOOR AT THE SCOPE: the open marks the depth the read will run at). So old is kept until the toss of depth
     ;;   t = min(DEPTH, the lowest marked depth still open)
     ;; and no later: every frame that read a store-ruled slot uncounted and is still running is inside scope t (a scope
     ;; at depth k < t that is open now was open, untouched, for the whole of scope t — a frame below it never ran while t
     ;; was open), and a read at a depth below t after this release needs scope t tossed first. t 0 (a read at the run's
     ;; depth, a top-level form's frame) is today's release: the run keeps it (bottom 1). The operator's ruling of
     ;; 2026-11-21 (memory-model.md: "only putting in the pathway of execution those dependencies required from the scope
     ;; of the task") answers PLANS.md question 4: the run was never the design. MEASURED before (bench/plb2/matmul.vs
     ;; 500, CP17 pair 9556c54e): every aset run-kept its overwritten box, ~50 B a store, the run trapped (unreachable)
     ;; after ~4 min on 1 and 4 workers.
     ;; The chain is ordered: a block's depth is never above a newer one's (a keep at t needs every scope above t, and
     ;; with it every block kept deeper, tossed — tl_floor_toss — or a read below t, which needs the same). So a keep at t
     ;; appends to the newest block when its depth is t, else starts a block of depth t over it.
     ;; THE GATE — PER THREAD (2026-11-23; before, any worker instance turned bottom 2 into bottom 1 for the slab's life,
     ;; and `vs run`'s default mesh has workers, so matmul at 4 workers kept every release). The marks and the chain are
     ;; this thread's (ThreadUnsafe_). A value read uncounted on ANOTHER thread is the case: its reader's marks are not
     ;; ours. Another thread runs program code only inside a unit (a mesh task, a future on the mesh: vs_run_task opens
     ;; one, rt-unit-begin -> tally_unit_enter), and the program's main thread may hold, in a frame suspended in a join,
     ;; what it read before it handed a container over. So:
     ;;   - a thread that is not the run's MAIN (ThreadUnsafe_TALLY_MAIN 0: a worker, a session, a compile) releases to
     ;;     the run, as before;
     ;;   - MAIN releases to its own floor only while every open unit is its own (TALLY_UNITS_OFF equals its own count,
     ;;     ThreadUnsafe_TALLY_OWNU), else to the run. No thread id is read: a worker set up without
     ;;     alloc_set_current_thread_id (vs-mesh --no-alloc-id) is still no main.
     ;; The handshake (pstore, program_runtime.vs): main WRITES the slot first and then reads the count with an atomic
     ;; RMW; a worker's enter is an atomic RMW on the same word before its task reads anything. The two RMWs are ordered:
     ;; main's first — the worker's later reads see the new value, never old; the worker's first — main reads more than
     ;; its own and the run keeps old. A unit an exception skipped the end of leaves the count high: the run keeps.
     ;; THE CHEAP ARMS (2026-11-23, CP18's speed gate: one aget + one aset an iteration 1.08x CP17 — the CAS, the chain
     ;; append and the toss's walk on every release). In order:
     ;;   - not the run's main: the run keeps v, as before;
     ;;   - THE GATE's cross-thread test only when another thread ever opened a unit or set its id (TALLY_MT_OFF, one plain
     ;;     atomic load; the CAS of the handshake only then);
     ;;   - NO MARK open on this thread (RMASK 0): nothing was handed out uncounted in any open scope, so no frame of this
     ;;     thread holds v by a read — a PLAIN release: nothing kept, the holder's drop is the whole release (cheaper than
     ;;     CP17's run keep, and v is freed);
     ;;   - the lowest mark at the innermost depth: the innermost scope keeps v (tally_scope_keep: the frame's inline slot
     ;;     for a first keep, no block), dropped by that scope's own toss — no chain, no walk;
     ;;   - a lower mark: the floor chain (tl_floor_keep), dropped at that depth's toss (tl_floor_toss);
     ;;   - the run's mark (bit 0): the run keeps v.
     ;; T3 (2026-12-03): tl_floor_rel became tl_floor_rel_d (its one caller is tl_keep_rel_d), v's descriptor vd in hand;
     ;; each keeper is its _d body with vd (tl_keep_run_d, tl_scope_keep_d, tl_floor_keep_d), the arms' order unchanged.
     ;; The local d (this thread's depth) keeps its name; the descriptor is vd here
     (wasm/defn- tl_floor_rel_d [v vd]
       (wasm/let [d :- :i32 (wasm/global-get ThreadUnsafe_TALLY_DEPTH)
               m :- :i32 (wasm/global-get ThreadUnsafe_TALLY_RMASK)
               t :- :i32 0]
         ;; (a value no holder counted never comes here: tally_release's uncounted arm keeps it for the run)
         (wasm/when (wasm/zero? (wasm/global-get ThreadUnsafe_TALLY_MAIN)) (wasm/return (tl_keep_run_d v vd)))
         (wasm/when (wasm/not= (wasm/atomic-load :i32 (wasm/global-get TALLY_MT_OFF)) 0)
           (wasm/when (wasm/not= (wasm/atomic-rmw-cas :i32 (wasm/global-get TALLY_UNITS_OFF) 0 0)
                                 (wasm/global-get ThreadUnsafe_TALLY_OWNU))
             (wasm/return (tl_keep_run_d v vd))))
         (wasm/when (wasm/zero? m) (wasm/return v))
         (wasm/set! t (wasm/i32-ctz m))
         (wasm/when (wasm/>u t d) (wasm/set! t d))
         (wasm/when (wasm/zero? t) (wasm/return (tl_keep_run_d v vd)))
         (wasm/when (wasm/= t d) (wasm/return (tl_scope_keep_d v vd)))
         (tl_floor_keep_d v vd t)))

     ;; a unit opens / closes on this thread (program_runtime.vs rt-unit-begin / rt-unit-end): counted on the slab and on
     ;; the thread (THE GATE above); a thread that is not the run's main also raises TALLY_MT_OFF (once: a plain load
     ;; first). Answer 0
     (wasm/defn tally_unit_enter {:export true} []
       (wasm/when (wasm/zero? (wasm/global-get ThreadUnsafe_TALLY_MAIN))
         (wasm/when (wasm/zero? (wasm/atomic-load :i32 (wasm/global-get TALLY_MT_OFF)))
           (wasm/atomic-store :i32 (wasm/global-get TALLY_MT_OFF) 1)))
       (wasm/global-set ThreadUnsafe_TALLY_OWNU (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_OWNU) 1))
       (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/global-get TALLY_UNITS_OFF) 1))
       0)
     (wasm/defn tally_unit_leave {:export true} []
       (wasm/when (wasm/>u (wasm/global-get ThreadUnsafe_TALLY_OWNU) 0)
         (wasm/drop (wasm/atomic-rmw-sub :i32 (wasm/global-get TALLY_UNITS_OFF) 1))
         (wasm/global-set ThreadUnsafe_TALLY_OWNU (wasm/- (wasm/global-get ThreadUnsafe_TALLY_OWNU) 1)))
       0)
     ;; the units open now on every thread (TALLY_UNITS_OFF): program_runtime.vs's working-set policy runs only when none is
     ;; (rt-unit-end's AT REST, pm_tick), so no unit's frame holds a value in a page the policy releases
     (wasm/defn tally_units_open {:export true} []
       (wasm/atomic-load :i32 (wasm/global-get TALLY_UNITS_OFF)))
     ;; THE SPAWNER RAISES THE GATE (program_runtime.vs rt-mesh-hold, on the spawn path before the task is published): an
     ;; atomic RMW on TALLY_MT_OFF, so every store this thread makes after it takes the handshake's CAS, and every store
     ;; before it is ordered before the task's publish, which the worker synchronizes with before it can read anything —
     ;; whether or not the worker ever sets an alloc id (vs-mesh --no-alloc-id). A plain load first: once raised, free
     (wasm/defn tally_mt_spawn {:export true} []
       (wasm/when (wasm/zero? (wasm/atomic-load :i32 (wasm/global-get TALLY_MT_OFF)))
         (wasm/drop (wasm/atomic-rmw-or :i32 (wasm/global-get TALLY_MT_OFF) 1)))
       0)
     ;; this thread began the program's run (core.vs prog--vs--run-begin--0, before the first top-level form). Answer 0
     (wasm/defn tally_floor_main {:export true} []
       (wasm/global-set ThreadUnsafe_TALLY_MAIN 1)
       0)

     ;; the floor chain keeps v until the toss of depth t (answers v); a refused hold keeps nothing, as tl_keep_in.
     ;; T3 (2026-12-03): tl_floor_keep became tl_floor_keep_d (its one caller is tl_floor_rel_d), v's descriptor vd in hand:
     ;; the skip test, the run's keep and the hold read it (tl_keep_skip_d, tl_keep_run_d, tl_hold_dv — each the same body
     ;; with tl_desc not re-derived; tl_desc 3 -> 0 here), S1: the releasing holder holds v
     (wasm/defn- tl_floor_keep_d [v vd t]
       (wasm/let [f :- :i32 (wasm/global-get ThreadUnsafe_TALLY_FLR)
               n :- :i32 0
               nf :- :i32 0]
         (wasm/when (tl_keep_skip_d vd) (wasm/return v))
         ;; the chain's order, defended: a newest block deeper than t is never there (see above); were it, the run keeps v
         (wasm/when (wasm/bit-and (wasm/not= f 0) (wasm/>u (wasm/i32-load (wasm/+ f 8) :memory data) t))
           (wasm/return (tl_keep_run_d v vd)))
         ;; THE REFUSED HOLD: the hold before the record
         (wasm/when (wasm/zero? (tl_hold_dv v vd)) (wasm/return v))
         (wasm/when (wasm/bit-or (wasm/zero? f) (wasm/not= (wasm/i32-load (wasm/+ f 8) :memory data) t))
           ;; a block of depth t over the chain: it holds the older newest block in its slot 0 (the thread's hold moves to it)
           (wasm/set! nf (tl_keep_block f))
           (wasm/i32-store (wasm/+ nf 4) f :memory data)   ;; the chain's link, a raw word (never an edge): slot 0 is a value in a first block
           (wasm/i32-store (wasm/+ nf 8) t :memory data)
           (wasm/drop (tally_hold nf))
           (wasm/when (wasm/not= f 0) (wasm/drop (tally_drop f)))
           (wasm/global-set ThreadUnsafe_TALLY_FLR nf)
           (wasm/set! f nf))
         (wasm/set! n (wasm/i32-load (wasm/+ f 16) :memory data))
         (wasm/when (wasm/>=u n (wasm/i32-load (wasm/+ f 20) :memory data))
           ;; full: a new block of the same depth holding it (its slot 0), as tl_keep_in chains a scope's keep block
           (wasm/set! nf (tl_keep_block f))
           (wasm/i32-store (wasm/+ nf 4) f :memory data)
           (wasm/i32-store (wasm/+ nf 8) t :memory data)
           (wasm/drop (tally_hold nf))
           (wasm/drop (tally_drop f))
           (wasm/global-set ThreadUnsafe_TALLY_FLR nf)
           (wasm/set! f nf)
           (wasm/set! n 1))
         (wasm/i32-store (wasm/+ (wasm/+ f 24) (wasm/shl n 2)) v :memory data)
         (wasm/i32-store (wasm/+ f 16) (wasm/+ n 1) :memory data)
         v))

     ;; the toss of depth d: the marks at d and up go (their readers ran inside the closing scopes), and the floor blocks of
     ;; depth d and up are dropped — the newest older block held first, so the drop of the last tossed block's slot 0 never
     ;; takes it to zero. Their values were kept for the closing scopes only; a value nothing else holds is queued at zero
     ;; and freed by a flush (the toss's own, or a later one)
     (wasm/defn- tl_floor_toss {:return :none} [d]
       (wasm/let [f :- :i32 (wasm/global-get ThreadUnsafe_TALLY_FLR)
               b :- :i32 0]
         ;; (the marks at d and up were cleared by the toss, inline)
         (wasm/when (wasm/zero? f) (wasm/return))
         (wasm/when (wasm/<u (wasm/i32-load (wasm/+ f 8) :memory data) d) (wasm/return))
         ;; b: the newest block below d (0 none) — reached through each tossed block's link (+4; the same block its slot 0
         ;; holds when it has one)
         (wasm/set! b f)
         (wasm/block found
           (wasm/loop l
             (wasm/br-if found (wasm/zero? b))
             (wasm/br-if found (wasm/<u (wasm/i32-load (wasm/+ b 8) :memory data) d))
             (wasm/set! b (wasm/i32-load (wasm/+ b 4) :memory data))
             (wasm/br l)))
         (wasm/when (wasm/not= b 0) (wasm/drop (tally_hold b)))
         (wasm/global-set ThreadUnsafe_TALLY_FLR b)
         (wasm/drop (tally_drop f))))

     ;; a read handed a store-ruled slot's value out uncounted at this thread's open depth (THE READ FLOOR): its mark
     (wasm/defn tally_floor_mark {:export true} []
       (wasm/let [d :- :i32 (wasm/global-get ThreadUnsafe_TALLY_DEPTH)]
         (wasm/when (wasm/>u d 31) (wasm/set! d 31))
         (wasm/global-set ThreadUnsafe_TALLY_RMASK
           (wasm/bit-or (wasm/global-get ThreadUnsafe_TALLY_RMASK) (wasm/shl 1 d)))
         0))

     ;; a program's top-level form ended (core.vs vs/form-end, after each top-level form of a program link): no frame of
     ;; that form holds anything, so the run's mark goes — only at the run's depth (a form-end inside a scope clears nothing)
     ;; THE UNIT'S FLUSH AT THE FORM'S END (2026-12-03): the batched flush (mode 1) leaves counted-then-dropped zeros for
     ;; "the unit's toss", but a top-level form whose depth-1 scope never materialized has no toss that flushes
     ;; (tally_scope_toss flushes only past a materialized scope), so its last batch — up to T zeros and the subtrees they
     ;; hold — waited for some later form. The form's end is that unit's end: at the run's depth, with a zero this thread
     ;; parked waiting (ZPEND) and no flush running, it runs the advancing flush as a unit's toss does (TALLY_UNIT: THE
     ;; GATE's re-queues followed too). Every safety check is tl_flush_round's, unchanged. MEASURED before (pair
     ;; 379a41b0f45aaba2, scope_per_form_test d7c, the window spanning three top-level forms): left [[4 12] [5 4] [7 271]
     ;; [8 154] [9 78] [10 28] [11 49] [12 69]] after 1,000 against [[5 1]] — identical on 97d1257895fb7b67 and
     ;; 3fc5dd85cc65685e, whatever the flush rounds counted: the flush never ran
     (wasm/defn tally_floor_reset {:export true} []
       (wasm/when (wasm/zero? (wasm/global-get ThreadUnsafe_TALLY_DEPTH))
         (wasm/global-set ThreadUnsafe_TALLY_RMASK
           (wasm/bit-and (wasm/global-get ThreadUnsafe_TALLY_RMASK) -2))
         (wasm/when (wasm/bit-and (wasm/not= (wasm/global-get ThreadUnsafe_TALLY_ZPEND) 0)
                                  (wasm/zero? (wasm/global-get ThreadUnsafe_TALLY_FLUSHING)))
           (wasm/global-set ThreadUnsafe_TALLY_UNIT 1)
           (wasm/drop (tally_flush))
           (wasm/global-set ThreadUnsafe_TALLY_UNIT 0)))
       0)

     ;; pstore's applied path (program_runtime.vs) in one call — the store rule, the slot written (at a, THE GATE's
     ;; handshake: the write before the release reads the worker count), then old's release with bottom 2. Answers
     ;; tally_store's answer: 0 (c uncounted and unlogged: arm (C), the caller's; nothing written or released). A new that is a block no
     ;; holder counted and no open log noted is RUN-LEVEL data (made at the run's depth, in a quiet window, a manual
     ;; lifetime: tl_log_note notes none of them) that a frame below every open scope may hold: the run keeps it at its
     ;; store (it was run-kept at its first overwrite before THE READ FLOOR; now at the store — a value stored once and never
     ;; overwritten is the one change: kept where its container's free would have dropped it, a leak, never a free)
     (wasm/defn tally_store_rel {:export true} [c a old new]
       (wasm/let [run :- :i32 0
               d :- :i32 (tl_desc new)]
         ;; ONE descriptor and ONE flags word (CP18's speed gate: three derivations here cost an aset loop 2-10%)
         (wasm/when (wasm/not= d 0)
           (wasm/when (wasm/zero? (wasm/bit-and (tl_word d) (wasm/bit-or (wasm/global-get TALLY_F_PUB) (wasm/global-get TALLY_F_LOGGED))))
             (wasm/set! run 1)))
         ;; old passed 0, as pstore's tally_store call: c holds new and drops nothing — old's release is below.
         ;; T3 (2026-12-03): new's descriptor d, derived above, is handed to the store (tl_store's dnw: tally_store's own
         ;; body, which derived it once more for new's hold; d may be 0, which is what that derivation answered for no
         ;; block) and to the run's keep (tl_keep_run_d: tl_keep_run's body, which derived it twice — its own and its
         ;; hold's). tl_desc 4 -> 1 on a run-kept store, 2 -> 1 on the others. S1: the caller holds new across the store
         (wasm/when (wasm/zero? (tl_store c 0 new d)) (wasm/return 0))
         (wasm/i32-store a new :memory data)
         (wasm/when run (wasm/drop (tl_keep_run_d new d)))
         (wasm/drop (tally_release old 2))
         1))

     ;; the toss: the scope's parent is open again; the scope's log closes LOST; the scope's record is freed (its state with
     ;; it) and the flush runs. THE UNWINDING (L24 K2): a scope an exception left open ABOVE d (its own toss never ran) is
     ;; still open; the toss closes every scope from the open one down to d (what only they kept is freed) — MEASURED
     ;; before (kernel_scope_spike.py KS2): the thread's open scope stayed the inner one, stale, and its 257 kept blocks
     ;; leaked. L24 R6, THE LAZY SCOPE: the handle is the scope's depth d. The scopes at d and above close — the open depth is d-1
     ;; again; the materialized ones among them (the innermost materialized scopes whose depth is d or more) have their logs
     ;; closed LOST down to the lowest one's marker, and each is freed (tl_free_private: its record, the values
     ;; it kept dropped), then the flush when tl_toss_flush_due says so (1BRC Unit 1). A toss of scopes that never materialized is two global writes. A depth not open
     ;; (a caller's error, a second toss) pops nothing
     (wasm/defn tally_scope_toss {:export true} [d]
       (wasm/let [low :- :i32 0
               c :- :i32 0
               p :- :i32 0
               kb :- :i32 0
               freed :- :i32 0]
         (wasm/when (wasm/bit-or (wasm/< d 1) (wasm/> d (wasm/global-get ThreadUnsafe_TALLY_DEPTH))) (wasm/return 0))
         ;; THE READ FLOOR, inline (CP18's speed gate: every marked scope's toss called tl_floor_toss, 96 instructions): the
         ;; closing depths' marks go — a load and a branch when none is set (d <= 31: bits d and up; above 31, bit 31 stays) —
         ;; and the chain is dropped down to d only when its newest block's depth is d or more (a load and a branch when empty)
         (wasm/when (wasm/not= (wasm/global-get ThreadUnsafe_TALLY_RMASK) 0)
           (wasm/when (wasm/<=u d 31)
             (wasm/global-set ThreadUnsafe_TALLY_RMASK
               (wasm/bit-and (wasm/global-get ThreadUnsafe_TALLY_RMASK) (wasm/- (wasm/shl 1 d) 1)))))
         (wasm/when (wasm/not= (wasm/global-get ThreadUnsafe_TALLY_FLR) 0)
           (wasm/when (wasm/>=u (wasm/i32-load (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_FLR) 8) :memory data) d)
             (tl_floor_toss d)))
         (wasm/when (wasm/>= (wasm/global-get ThreadUnsafe_TALLY_SDEPTH) d)
           (wasm/set! low (wasm/global-get ThreadUnsafe_TALLY_SCOPE))
           (wasm/block found
             (wasm/loop l
               (wasm/set! p (tl_scope_parent low))
               (wasm/br-if found (wasm/zero? p))
               (wasm/br-if found (wasm/< (tl_scope_depth p) d))
               (wasm/set! low p)
               (wasm/br l)))
           (tl_close_to (tl_scope_marker low))
           (wasm/set! c (wasm/global-get ThreadUnsafe_TALLY_SCOPE))
           ;; U5.9 1′: per popped frame, its keep block (if the scope kept anything) is unlinked first — the keep word read,
           ;; then written 0, so a trap mid-toss leaks rather than re-drops — and freed by the private free exactly as the
           ;; record was (its claim and edge walk drop each kept slot once). A scope that kept nothing frees nothing here
           (wasm/block done
             (wasm/loop l2
               (wasm/set! p (tl_scope_parent c))
               (wasm/set! kb (wasm/i32-load c :memory data))
               (wasm/when (wasm/not= kb 0)
                 (wasm/when (wasm/= kb (wasm/global-get TALLY_KEEP_INLINE))
                   ;; D7-32: the scope kept ONE value inline — drop it (one count dec; never a block free), then clear the word
                   (wasm/drop (tally_drop (wasm/i32-load (wasm/+ c 16) :memory data)))
                   (wasm/i32-store c 0 :memory data))
                 (wasm/when (wasm/not= kb (wasm/global-get TALLY_KEEP_INLINE))
                   ;; a keep BLOCK: unlinked first, then freed by the private free exactly as the record was
                   (wasm/i32-store c 0 :memory data)
                   (wasm/drop (tl_free_private kb))))
               (wasm/br-if done (wasm/= c low))
               (wasm/set! c p)
               (wasm/br l2)))
           ;; the pop: global writes only (no frame word is read as a count or an edge)
           (tl_frame_pop_to low)
           (wasm/global-set ThreadUnsafe_TALLY_SCOPE p)
           (wasm/global-set ThreadUnsafe_TALLY_SDEPTH (wasm/if (wasm/zero? p) 0 (tl_scope_depth p)))
           ;; THE DEPTH DROPS WITH THE POP, before the flush: the flush runs in the parent's scope. Lowered after it, every
           ;; allocation inside the flush (a free that allocates: the side table's staging, tl_side_forget) met SDEPTH < DEPTH in
           ;; tl_log_note and MATERIALIZED A SCOPE AT THE TOSSED DEPTH — an orphan whose open log took the parent's later
           ;; allocations, closed LOST by the next scope opened at that depth: the parent's live uncounted blocks freed.
           ;; MEASURED before (cohost boot, defect A, 2026-12-04): a load whose reader minted the side table (one vector
           ;; literal of >= 1535 elements) died "vs-analyze: unsupported form ?" at java.lang.Double/toPrecision
           (wasm/global-set ThreadUnsafe_TALLY_DEPTH (wasm/- d 1))
           ;; THE TOSS'S FLUSH GATE (1BRC Unit 1, PLANS.md Area 2 Option A): the flush when tl_toss_flush_due says so (the
           ;; default, strict: whenever this thread has a zero waiting); otherwise its zeros stay queued for a later one.
           ;; THE SPIKE: with U1_FLUSHGATE set in U1_OFF (VS_U1_OFF=flushgate) the gate is never asked and every
           ;; materialized toss flushes, the pre-Unit-1 toss exactly (22f1b1c132^ tally.vs:2266 `(wasm/set! freed
           ;; (tally_flush))`). The read is one plain load of the boot-written mode line (header-map.vs 972) per
           ;; materialized toss; the wasm/if evaluates tl_toss_flush_due only on the ON arm, so OFF pays no gate. The
           ;; mask is fixed for the run (boot.vs enc-policy!, before the first form and any worker), so a toss never
           ;; changes mode while zeros queued under the other mode wait: either mode leaves only queued blocks behind,
           ;; and the next advancing flush (or another thread's) serves them through tl_flush_round's checks unchanged
           (wasm/when (wasm/if (wasm/bit-and (wasm/i32-load (wasm/global-get U1_OFF) :memory data) (wasm/global-get U1_FLUSHGATE))
                               1
                               (tl_toss_flush_due d))
             ;; THE UNIT'S TOSS (d 1) follows THE GATE's re-queues too (tl_flush_run, ThreadUnsafe_TALLY_REQG)
             (wasm/global-set ThreadUnsafe_TALLY_UNIT (wasm/= d 1))
             (wasm/set! freed (tally_flush))
             (wasm/global-set ThreadUnsafe_TALLY_UNIT 0)))
         (wasm/global-set ThreadUnsafe_TALLY_DEPTH (wasm/- d 1))
         freed))

     ;; THE PRIVATE FREE (L24 R6): a block this thread alone holds, once, is claimed by the still-zero check's own CAS (count
     ;; 1 -> TALLY_CDEAD: a hold racing in is refused) and freed now, and only then are its children dropped (the ones
     ;; reaching 0 are queued at the current epoch, as the flush drops a freed block's children). A block another holder
     ;; counts, or one with an entry on the zero queue, is dropped instead (the flush's path). Answers 1 freed here, 0 dropped
     (wasm/defn- tl_free_private [b]
       (wasm/let [d :- :i32 (tl_desc b)
               wl :- :i32 0
               old :- :i32 0
               k :- :i32 0]
         (wasm/when (wasm/zero? d) (wasm/return 0))
         (wasm/when (wasm/zero? (tl_claim_private d))
           (wasm/drop (tally_drop b))
           (wasm/return 0))
         (wasm/set! wl (tl_edges b 0 (wasm/global-get TALLY_DROP)))
         (wasm/drop (free_block_off b))
         (tl_cnt_ad (wasm/global-get TALLY_CNT_FREED_OFF) 1)   ;; T1 item 7: the private free's FREED is an armed counter (THE SPIKE: always counted under U1_DERIVE OFF)
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/zero? wl))
             (wasm/set! k (wasm/i32-load (wasm/+ wl 4) :memory data))
             (wasm/when (wasm/= k 0)
               (wasm/set! old (wasm/i32-load wl :memory data))
               (tl_chunk_give wl)   ;; U5.9 4′: drained to k = 0
               (wasm/set! wl old)
               (wasm/br step))
             (wasm/set! k (wasm/- k 1))
             (wasm/i32-store (wasm/+ wl 4) k :memory data)
             (wasm/drop (tl_drop_y (wasm/i32-load (wasm/+ (wasm/+ wl 16) (wasm/shl k 2)) :memory data)))
             (wasm/br step)))
         1))

     ;; d's block held once, never queued: claimed (1 -> TALLY_CDEAD) — 1 when claimed
     ;; THE SPIKE, U1_DERIVE set (header-map.vs U1_OFF 972): 22f1b1c132^ tally.vs:2302-2304, a page derivation per access;
     ;; clear (the default): Unit 1's below, one plain load added before its let (so OFF never pays tl_dn)
     (wasm/defn- tl_claim_private [d]
       (wasm/when (wasm/bit-and (wasm/i32-load (wasm/global-get U1_OFF) :memory data) (wasm/global-get U1_DERIVE))
         (wasm/when (wasm/not= (wasm/bit-and (tl_word d) (wasm/global-get TALLY_F_QUEUED)) 0) (wasm/return 0))
         (wasm/return (wasm/= (tl_ccas d 1 (wasm/global-get TALLY_CDEAD)) 1)))
       (wasm/let [n :- :i32 (tl_dn d)]   ;; T1: the page geometry once for both accesses
         (wasm/when (wasm/not= (wasm/bit-and (tl_word_n d n) (wasm/global-get TALLY_F_QUEUED)) 0) (wasm/return 0))
         (wasm/= (tl_ccas_n d n 1 (wasm/global-get TALLY_CDEAD)) 1)))

     ;; THE CLOSE (L24 K1): the form's value v is kept into s's PARENT scope (the deref: "the return from that form is like
     ;; derefing that form"), then s is tossed — what the form allocated and no holder took is freed, v stays. Answers v.
     ;; MEASURED before (kernel_scope_spike.py KS1 a): kept into s itself, v went with s's state at the toss (631 of 631
     ;; blocks); KS1 c: held before the toss and kept by the parent after, 0 freed, whole, freed at the parent's toss
     ;; L24 R6, THE LAZY SCOPE: the parent may not be materialized (only the innermost scope ever is), so v is HELD across
     ;; the toss (its log's close leaves a held block alone), kept by the scope open after it (the parent, materialized
     ;; then if it must keep v), and the hold given back — the same counts as keeping first. A value no scope need keep
     ;; (a scalar, a permanent block) costs the toss alone
     ;; 1BRC Unit 1, THE HANDOVER (PLANS.md Area 2 Option C merged with tally T2, and T1 item 5's close-path derive-once):
     ;;   - v's descriptor and geometry are derived ONCE (tl_desc, tl_dn) for the skip test, the hold and the final drop:
     ;;     before, tl_keep_skip ran three times (here, tally_scope_keep, tl_keep_in) and tl_desc four;
     ;;   - DETACH (T2): when the closing scope is the innermost MATERIALIZED one (SDEPTH = d and the frame at
     ;;     ThreadUnsafe_TALLY_SCOPE has depth d) and that frame itself keeps v — its inline word is v, or its keep block's
     ;;     newest slot is v (never slot 0 of a CHAINED block: that is the block it replaced) — the slot is cleared (the
     ;;     inline word 0 / the block's n one lower) BEFORE the toss's log close and its keep-block free, and its count IS
     ;;     the close's hold: no new hold. The toss then never reaches v through the frame (no double drop); an older slot
     ;;     still naming v drops its own count as before;
     ;;   - otherwise the hold as before; REFUSED (h 0): today's path exactly — the toss, then tally_scope_keep, which tries
     ;;     the hold again, and no drop (kernel_direct_refused_hold.py h3: unheld +2, unchanged);
     ;;   - after the toss: depth 0 — tl_keep_run (it keeps by its own hold or the KEPT bit) and the hold dropped, as
     ;;     before; else the open scope materialized and tl_keep_in_owned records v WITH this hold, or answers 0 (already
     ;;     kept) and the hold is dropped.
     ;; Counts: the same as before at the close's end on every path, and never lower at any instant, so no other thread's
     ;; still-zero CAS can newly succeed. Frames, keep blocks and depths are this thread's (ThreadUnsafe_*); every count
     ;; change is the same atomic as before
     ;; THE SPIKE (1BRC Unit 1 leave-one-out, operator 2026-11-05; header-map.vs U1_OFF 972): with U1_HANDOVER set in
     ;; U1_OFF (VS_U1_OFF=handover) the close runs the pre-Unit-1 body, verbatim from 22f1b1c132^ tally.vs:2314-2323:
     ;; tl_keep_skip, a separate hold of v, the toss, tally_scope_keep (which holds v again for the parent's keep), the
     ;; drop of the close's hold — no detach, no tl_keep_in_owned, no close-path _d. ON (the bit clear, the default) runs
     ;; Unit 1's body below unchanged; its only added cost is this one plain load of the boot-written mode line (vd's
     ;; tl_desc moved from the let's initializer to the first statement after the test: the same one call). The mask is
     ;; fixed for the run (boot.vs enc-policy! writes it before the first top-level form and before any worker; nothing
     ;; writes it after), so every close of the run, on every thread, takes one arm. Neither arm leaves a state the other
     ;; could not read anyway: both end with v recorded once in the open scope's inline word or keep block (tl_keep_in /
     ;; tl_keep_in_owned write the same D7-32 layout; tl_keep_block, unchanged by Unit 1, writes TALLY_KEEP_FIRST_CAP into
     ;; every first block), and both end with the same counts
     ;; T2 (taxes, 2026-12-02), THE EMPTY CLOSE: a value below HEADER_SIZE (nil, a raw scalar — tl_desc's first answer 0,
     ;; so both arms below only toss) closing a scope that never materialized (SDEPTH < d) with no read mark and no floor
     ;; chain is the toss's two global tests and its depth write, which is all tally_scope_toss does for it (its
     ;; materialized-scope block and its flush are under SDEPTH >= d). Answered here, before the mode line's load, the
     ;; tl_desc call and the toss's call. MEASURED before (GEOMEAN-LEVERS §4.1 T2): leg:r.sc → tally_scope_close → tl_desc
     ;; + tally_scope_toss on every row whose iteration builds nothing — aset-long 74.5 %, aget-long 61, kw-eq 34 (with
     ;; the open). Every other close takes the body below unchanged
     (wasm/defn tally_scope_close {:export true} [d v]
       ;; THE EMPTY CLOSE's plainest case alone (P, 2026-12-25), so the emitter can copy it to the call: a value below
       ;; HEADER_SIZE, a scope that never materialized, no floor chain, no read mark at d or deeper — the close is its depth
       ;; write. Every other close is tally_scope_close_body (this function before, whole; appended last in kernel.vs)
       (wasm/when (wasm/<u v (wasm/global-get HEADER_SIZE))
         (wasm/when (wasm/<= d (wasm/global-get ThreadUnsafe_TALLY_DEPTH))
           (wasm/when (wasm/< (wasm/global-get ThreadUnsafe_TALLY_SDEPTH) d)   ;; SDEPTH >= 0, so d >= 1
             (wasm/when (wasm/zero? (wasm/bit-or (wasm/global-get ThreadUnsafe_TALLY_FLR)
                                                 (wasm/shr-u (wasm/global-get ThreadUnsafe_TALLY_RMASK) (wasm/bit-and d 31))))
               (wasm/global-set ThreadUnsafe_TALLY_DEPTH (wasm/- d 1))
               (wasm/return v)))))
       (tally_scope_close_body d v))

     ;; a deref: pinned only until the value is kept by the open scope (one operation, never the scope's life)
     (wasm/defn tally_deref {:export true} [a]
       (wasm/let [e :- :i32 (retire_begin_read)
               v :- :i32 (tally_atom_value a)]
         (wasm/drop (tally_scope_keep v))
         (wasm/when (wasm/>= e 0) (wasm/drop (retire_end_read e)))
         v))

     ;; ── SIDE ROWS (ML-13): a value kept under block y's IDENTITY — with-meta's map on a symbol or a fn copy, a promise's
     ;; cell, a multimethod's state, a binding frame's boxes. A row is y's descriptor's SIDE word (a bitmap class: its
     ;; BLOCK_CAPACITY word, arithmetic there) with the SIDE flag, holding the value; y's free takes the flag and drops the
     ;; value (tl_forget). The row lives exactly as long as y, in whatever scope y lives: it never outlives y, and the block
     ;; reused at y's address never reads it. -1: y is no block. A class-15 block (no side word: its descriptor's word is
     ;; its capacity) keeps its row in THE SIDE TABLE (D11, below): a tally atom's persistent HAMT keyed by the block's
     ;; offset, removed by tl_forget in the same free that takes the block
     (wasm/defn tally_side_put {:export true} [y v]
       (wasm/let [d :- :i32 (tl_desc y)
               old :- :i32 0]
         (wasm/when (wasm/zero? d) (wasm/return -1))
         (wasm/when (wasm/= (read_class_idx (page_of y)) (wasm/global-get OVERFLOW_CLASS))
           (wasm/return (tl_side_put15 y v d)))
         ;; THE REFUSED HOLD: a refused v is no row — 0, the row as it was (a v that is no block is stored as before)
         (wasm/when (tl_is_block v)
           (wasm/when (wasm/zero? (tally_hold v)) (wasm/return 0)))
         (wasm/set! old (wasm/atomic-rmw-xchg :i32 (tl_col d (wasm/global-get TL_COL_SIDE)) v))
         ;; the flag after the value: a free takes the flag, then the value (tl_forget)
         (wasm/drop (tl_set_flag d (wasm/global-get TALLY_F_SIDE)))
         (wasm/when (wasm/not= old 0) (wasm/drop (tally_drop old)))
         1))

     ;; y's side row's value (0: none), kept by the open scope (the run's when none is open) before the read's pin ends;
     ;; -1: y is no block. A class-15 block's row is read from the side table (D11, below)
     (wasm/defn tally_side_get {:export true} [y]
       (wasm/let [d :- :i32 (tl_desc y)
               e :- :i32 0
               v :- :i32 0]
         (wasm/when (wasm/zero? d) (wasm/return -1))
         (wasm/when (wasm/= (read_class_idx (page_of y)) (wasm/global-get OVERFLOW_CLASS))
           (wasm/return (tl_side_get15 y)))
         (wasm/set! e (retire_begin_read))
         (wasm/when (wasm/bit-and (tl_word d) (wasm/global-get TALLY_F_SIDE))
           (wasm/set! v (wasm/atomic-load :i32 (tl_col d (wasm/global-get TL_COL_SIDE)))))
         (wasm/when (wasm/not= v 0) (wasm/drop (tally_scope_keep v)))
         (wasm/when (wasm/>= e 0) (wasm/drop (retire_end_read e)))
         v))

     ;; ── THE SIDE TABLE (D11): side rows for class-15 blocks ─────────────────────────────────────────────────────
     ;; A bitmap-class block keeps its row in its descriptor's SIDE word (above); a class-15 block has no SIDE word,
     ;; so its row lives here: a persistent byte-key HAMT (hamt.vs hm_*) in a TALLY ATOM, keyed by the block's OFFSET
     ;; as 4 little-endian bytes under xxh3_128 — identity, not content (the hm _off family keys by a key block's
     ;; canonical span: two equal-text symbols would share a row, and a side row is identity by definition). The
     ;; atom's set-once handle is header cell 560. Every change is a pinned swap (tally_atom_now -> hm path copy ->
     ;; tally_atom_cas, retry on a loss; a lost swap's candidate is dropped by the CAS itself). The row's value is
     ;; held by the row (the put's tally_hold, the column arm's rule) and released by the dissoc in tl_forget
     ;; (tl_drop_child, the column arm's own release): the row lives exactly as long as the block.
     (wasm/global SIDE_TABLE_ATOM        560)   ;; header cell (header-map.vs): the side table's set-once atom handle
     ;; the handle, validated as the D6-34 lesson requires: 0 is none (the callers branch on it), a small word or a
     ;; non-atom is a stale or foreign word and traps, never a handle to trust
     (wasm/defn- tl_side_handle [a]
       (wasm/when (wasm/<=u a 65535) (wasm/unreachable))
       (wasm/when (wasm/not= (wasm/i64-load a :memory data) (wasm/i64-const "0xD6D6D6D6D6D6D6D6")) (wasm/unreachable))
       a)
     ;; the table's atom, minting and publishing it on first use (tally_reg_new + tally_reg_settle: the winner is
     ;; made permanent, a losing minter's atom is dropped by the settle)
     (wasm/defn- tl_side_atom []
       (wasm/let [a :- :i32 (wasm/atomic-load :i32 (wasm/global-get SIDE_TABLE_ATOM))
               n :- :i32 0]
         (wasm/when (wasm/not= a 0) (wasm/return (tl_side_handle a)))
         (wasm/set! n (tally_reg_new))
         (wasm/when (wasm/< n 0) (wasm/unreachable))
         (tl_side_handle (tally_reg_settle n (ks_atomic_cas32 (wasm/global-get SIDE_TABLE_ATOM) 0 n)))))
     ;; the table's atom if one exists, 0 when none was ever minted (a read or a free mints nothing)
     (wasm/defn- tl_side_atom_peek []
       (wasm/let [a :- :i32 (wasm/atomic-load :i32 (wasm/global-get SIDE_TABLE_ATOM))]
         (wasm/if (wasm/zero? a) 0 (tl_side_handle a))))
     ;; one operation's staging (freed by the caller on every path): the key's 4 bytes at w, their hash at w+16,
     ;; the hm op's flag word at w+32 (the $nintern w-buffer pattern)
     (wasm/defn- tl_side_stage [y]
       (wasm/let [w :- :i32 (alloc_block 4)]
         (wasm/when (wasm/< w 0) (wasm/unreachable))
         (wasm/i32-store w y :memory data)
         (xxh3_128 w 4 (wasm/+ w 16))
         w))
     ;; the row's value for y's key in the map root (0: no row). The caller pins
     (wasm/defn- tl_side_lookup [root w]
       (wasm/let [out :- :i32 (alloc_block 4)
               v :- :i32 0]
         (wasm/when (wasm/< out 0) (wasm/unreachable))
         (wasm/when (hm_get root (wasm/+ w 16) w 4 out)
           (wasm/set! v (rt_slot_off (wasm/i32-load out :memory data))))
         (wasm/drop (free_block_off out))
         v))
     ;; a class-15 block's row := v (the tally_side_put arm): the refused hold first (a refused v is no row, the
     ;; column arm's answer), then the pinned swap; the replaced value is dropped after the winning CAS, as the
     ;; column arm drops its xchg's old
     (wasm/defn- tl_side_put15 [y v d]
       (wasm/let [a :- :i32 0
               w :- :i32 0
               slot :- :i32 0
               e :- :i32 0
               cur :- :i32 0
               old :- :i32 0
               new :- :i32 0
               r :- :i32 0]
         (wasm/when (tl_is_block v)
           (wasm/when (wasm/zero? (tally_hold v)) (wasm/return 0)))
         (wasm/set! a (tl_side_atom))
         (wasm/set! w (tl_side_stage y))
         (wasm/set! slot (alloc_block 4))
         (wasm/when (wasm/< slot 0) (wasm/unreachable))
         (write_extcid_local slot v)
         (wasm/set! e (retire_begin_read))
         (wasm/block done
           (wasm/loop again
             (wasm/set! cur (tally_atom_now a))
             (wasm/set! old (tl_side_lookup cur w))
             (wasm/set! new (hm_assoc cur (wasm/+ w 16) w 4 slot 64 (wasm/+ w 32)))
             (wasm/when (wasm/< new 0) (wasm/unreachable))
             (wasm/set! r (tally_atom_cas a cur new))
             (wasm/when (wasm/< r 0) (wasm/unreachable))
             (wasm/br-if done (wasm/= r 1))
             (wasm/br again)))
         ;; THE ROW'S MARK (B1): the descriptor's SIDE flag, set now that the row stands — tl_forget's fast exit
         ;; (no flags AND count 0 -> return) must never fire for a block with a row: the log-close LOST path
         ;; reaches forget with the flags otherwise clear and the count already 0, and the bitmap arm survives
         ;; that exit by exactly this flag. tl_forget's class arm removes the row; its column arm is class-gated
         ;; and never touches a class-15 descriptor's SIDE address (the capacity word)
         (wasm/drop (tl_set_flag d (wasm/global-get TALLY_F_SIDE)))
         (wasm/when (wasm/>= e 0) (wasm/drop (retire_end_read e)))
         (wasm/drop (free_block_off w))
         (wasm/drop (free_block_off slot))
         (wasm/when (wasm/not= old 0) (wasm/drop (tally_drop old)))
         1))
     ;; a class-15 block's row (the tally_side_get arm): a pinned read, the value kept by the open scope before the
     ;; pin ends — the column arm's discipline, through the table
     (wasm/defn- tl_side_get15 [y]
       (wasm/let [a :- :i32 (tl_side_atom_peek)
               w :- :i32 0
               e :- :i32 0
               v :- :i32 0]
         (wasm/when (wasm/zero? a) (wasm/return 0))
         (wasm/set! w (tl_side_stage y))
         (wasm/set! e (retire_begin_read))
         (wasm/set! v (tl_side_lookup (tally_atom_now a) w))
         (wasm/when (wasm/not= v 0) (wasm/drop (tally_scope_keep v)))
         (wasm/when (wasm/>= e 0) (wasm/drop (retire_end_read e)))
         (wasm/drop (free_block_off w))
         v))
     ;; a class-15 block's row removed at its free (called from tl_forget, the one free funnel — inline drops and
     ;; flush frees alike; the swap it runs is the D6-39-verified shape: nothing in it flushes, allocates backward,
     ;; or re-enters a counted free). The removed value's hold returns by tl_drop_child, queued at the current
     ;; epoch — the column arm's release, so no user value is freed inside this free
     (wasm/defn- tl_side_forget {:return :none} [y]
       (wasm/let [a :- :i32 (tl_side_atom_peek)
               w :- :i32 0
               e :- :i32 0
               cur :- :i32 0
               old :- :i32 0
               new :- :i32 0
               r :- :i32 0]
         (wasm/when (wasm/zero? a) (wasm/return))
         (wasm/set! w (tl_side_stage y))
         (wasm/set! e (retire_begin_read))
         (wasm/block done
           (wasm/loop again
             (wasm/set! cur (tally_atom_now a))
             (wasm/set! old (tl_side_lookup cur w))
             ;; a row whose value decodes to 0 reads as no row here (and in get15): with-meta never puts nil,
             ;; so that shape is unreachable today (D6-44, noted)
             (wasm/br-if done (wasm/zero? old))
             (wasm/set! new (hm_dissoc cur (wasm/+ w 16) w 4 (wasm/+ w 32)))
             (wasm/when (wasm/< new 0) (wasm/unreachable))
             (wasm/set! r (tally_atom_cas a cur new))
             (wasm/when (wasm/< r 0) (wasm/unreachable))
             (wasm/br-if done (wasm/= r 1))
             (wasm/br again)))
         (wasm/when (wasm/>= e 0) (wasm/drop (retire_end_read e)))
         (wasm/drop (free_block_off w))
         (wasm/when (wasm/not= old 0) (wasm/drop (tl_drop_child old)))))

     ;; fourteen i32 at out: holds · drops · zeros · taken back · freed · overflow · unheld · lost-attempt frees ·
     ;; unknown kinds · made counted · forgotten · flush rounds · table entries (0: there is no count table — every count
     ;; is on its block's descriptor) · queue entries. T1 item 7: holds, drops, zeros, taken back, made counted, forgotten,
     ;; flush rounds and the private free's share of freed advance only while tally_stats_arm armed them (0 otherwise);
     ;; overflow, unheld, lost-attempt frees, unknown kinds and the flush round's freed always do
     (wasm/defn tally_stats {:export true} [out]
       (wasm/let [i :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i 12))
             (wasm/i32-store (wasm/+ out (wasm/shl i 2))
                             (wasm/atomic-load :i32 (wasm/+ (wasm/global-get TALLY_CNT_HOLDS_OFF) (wasm/shl i 2))) :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (wasm/i32-store (wasm/+ out 48) 0 :memory data)
         (wasm/i32-store (wasm/+ out 52) (wasm/bit-and (wasm/atomic-load :i32 (wasm/global-get TALLY_ZQ_N_OFF)) (wasm/global-get TALLY_LOW31)) :memory data)
         1))

     ;; THE SWITCHES' readout (1BRC Unit 1; header-map.vs rows 896..975) — OBSERVATION ONLY, eleven i32 at out, every one
     ;; written: the flush mode (0 strict · 1 batched) · T · the EEK mode (0 draw · 1 skip while the keystream is off) ·
     ;; advancing flush calls · of them, calls that freed nothing · eek_issue calls · eek_pool_fill calls · ring-wrap
     ;; (ACTIVE/DRAINING) branch entries · of them, returns with no key · key draws skipped · THE SPIKE's U1_OFF mask
     ;; (lazy 1 · flushgate 2 · handover 4 · logstage 8 · derive 16; a set bit: that item OFF for the run). Its one
     ;; caller, program_runtime.vs rk_tally, writes it at +56 of a class-5 (128-B) block: 56 + 44 = 100 B fits. A separate export, not more
     ;; words of tally_stats: boot.vs's U row and the kernel rigs give tally_stats a 64-B (16-word) record
     (wasm/defn tally_knobs {:export true} [out]
       (wasm/i32-store out (wasm/atomic-load :i32 (wasm/global-get TALLY_FLUSH_MODE_OFF)) :memory data)
       (wasm/i32-store (wasm/+ out 4) (wasm/atomic-load :i32 (wasm/global-get TALLY_FLUSH_T_OFF)) :memory data)
       (wasm/i32-store (wasm/+ out 8) (wasm/atomic-load :i32 968) :memory data)     ;; EEK_MODE_OFF (program_runtime.vs's)
       (wasm/i32-store (wasm/+ out 12) (wasm/atomic-load :i32 (wasm/global-get TALLY_CNT_FLUSH_CALLS_OFF)) :memory data)
       (wasm/i32-store (wasm/+ out 16) (wasm/atomic-load :i32 (wasm/global-get TALLY_CNT_FLUSH_EMPTY_OFF)) :memory data)
       (wasm/i32-store (wasm/+ out 20) (wasm/atomic-load :i32 904) :memory data)    ;; EEK_CNT_ISSUE_OFF
       (wasm/i32-store (wasm/+ out 24) (wasm/atomic-load :i32 908) :memory data)    ;; EEK_CNT_FILL_OFF (enc.vs's)
       (wasm/i32-store (wasm/+ out 28) (wasm/atomic-load :i32 912) :memory data)    ;; EEK_CNT_RING_BUSY_OFF
       (wasm/i32-store (wasm/+ out 32) (wasm/atomic-load :i32 916) :memory data)    ;; EEK_CNT_NOKEY_OFF
       (wasm/i32-store (wasm/+ out 36) (wasm/atomic-load :i32 920) :memory data)    ;; EEK_CNT_SKIPPED_OFF
       (wasm/i32-store (wasm/+ out 40) (wasm/atomic-load :i32 (wasm/global-get U1_OFF)) :memory data)
       1)

     ;; THE LOG CENSUS — OBSERVATION ONLY (the session's `census` rows): the innermost open log's entries whose logged bit is
     ;; still set, classified as its close will see them — out @0 entries, @4 counted (a holder took it: it stays), @8
     ;; freeable and uncounted (the close frees it), @12 neither (uncounted, of a kind the close never frees); @16 24 (tag,
     ;; count) pairs of the neither kind, @208 24 pairs of the counted kind (a tag is the block's i32 @0; the 24th pair, tag
     ;; -1, counts the rest). It writes its 400-B record and nothing else: no bit, count or log entry is touched
     (wasm/defn- tl_hist {:return :none} [h tag]
       (wasm/let [i :- :i32 0
               t :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i 23))
             (wasm/set! t (wasm/i32-load (wasm/+ h (wasm/shl i 3)) :memory data))
             (wasm/br-if d (wasm/= t tag))
             (wasm/when (wasm/zero? (wasm/i32-load (wasm/+ h (wasm/+ (wasm/shl i 3) 4)) :memory data))
               (wasm/i32-store (wasm/+ h (wasm/shl i 3)) tag :memory data)
               (wasm/br d))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (wasm/when (wasm/= i 23) (wasm/i32-store (wasm/+ h 184) -1 :memory data))
         (wasm/i32-store (wasm/+ h (wasm/+ (wasm/shl i 3) 4))
                         (wasm/+ (wasm/i32-load (wasm/+ h (wasm/+ (wasm/shl i 3) 4)) :memory data) 1) :memory data)))

     (wasm/defn tally_log_census {:export true} [out]
       (wasm/let [lg :- :i32 (wasm/global-get ThreadUnsafe_TALLY_LOG)
               d :- :i32 0
               n :- :i32 0
               i :- :i32 0
               b :- :i32 0
               k :- :i32 0]
         (wasm/block z
           (wasm/loop zl
             (wasm/br-if z (wasm/>=u k 100))
             (wasm/i32-store (wasm/+ out (wasm/shl k 2)) 0 :memory data)
             (wasm/set! k (wasm/+ k 1))
             (wasm/br zl)))
         (wasm/block done
           (wasm/loop chunk
             (wasm/br-if done (wasm/zero? lg))
             (wasm/set! n (wasm/i32-load (wasm/+ lg 4) :memory data))
             (wasm/set! i 0)
             (wasm/block ed
               (wasm/loop el
                 (wasm/br-if ed (wasm/>=u i n))
                 (wasm/set! b (wasm/i32-load (wasm/+ (wasm/+ lg 16) (wasm/shl i 2)) :memory data))
                 (wasm/set! d (tl_desc b))
                 (wasm/when (wasm/if (wasm/zero? d) 0 (wasm/bit-and (tl_word d) (wasm/global-get TALLY_F_LOGGED)))
                   (wasm/i32-store out (wasm/+ (wasm/i32-load out :memory data) 1) :memory data)
                   (wasm/if (wasm/bit-and (tl_word d) (wasm/global-get TALLY_F_PUB))
                     (wasm/do
                       (wasm/i32-store (wasm/+ out 4) (wasm/+ (wasm/i32-load (wasm/+ out 4) :memory data) 1) :memory data)
                       (tl_hist (wasm/+ out 208) (wasm/i32-load b :memory data)))
                     (wasm/if (tl_freeable b)
                       (wasm/i32-store (wasm/+ out 8) (wasm/+ (wasm/i32-load (wasm/+ out 8) :memory data) 1) :memory data)
                       (wasm/do
                         (wasm/i32-store (wasm/+ out 12) (wasm/+ (wasm/i32-load (wasm/+ out 12) :memory data) 1) :memory data)
                         (tl_hist (wasm/+ out 16) (wasm/i32-load b :memory data))))))
                 (wasm/set! i (wasm/+ i 1))
                 (wasm/br el)))
             (wasm/set! lg (wasm/i32-load lg :memory data))
             (wasm/br chunk)))
         1))

     ;; ── THE ALLOCATOR'S DESCRIPTOR HELPERS (the descriptor-table spike; here, at the module's end, so no function
     ;; before them moves). A bitmap-class page of version 5 or later carries its descriptor columns right before its blocks
     ;; (alloc.vs page header) ──

     ;; the columns' region on a bitmap-class page: desc_bytes_for(TOTAL_BLKS), 0 below version 5 (page_has_queue's layout)
     (wasm/defn- alloc_page_dt_bytes [page]
       (wasm/if (wasm/<u (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_VERSION)) :memory data)
                         (wasm/global-get PAGE_DESC_VERSION))
         0
         (desc_bytes_for (read_total_blocks page))))

     ;; block idx's STATUS on a bitmap-class page := s (a page with no columns: nothing). The STATUS column is
     ;; the first column: its entry sits at columns-end (DATA_OFF) - desc_bytes_for(n) + idx * 4
     (wasm/defn- alloc_desc_status {:return :none} [page idx s]
       (wasm/when (wasm/>=u (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_VERSION)) :memory data)
                            (wasm/global-get PAGE_DESC_VERSION))
         (wasm/atomic-store :i32
           (wasm/+ (wasm/- (wasm/+ page (read_data_off page)) (desc_bytes_for (read_total_blocks page)))
                   (wasm/* idx 4))
           s)))

     ;; 1 when block idx of a bitmap-class page is PENDING (a foreign free waits on the return queue), else 0
     (wasm/defn- alloc_desc_pending [page idx]
       (wasm/when (wasm/<u (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_VERSION)) :memory data)
                           (wasm/global-get PAGE_DESC_VERSION))
         (wasm/return 0))
       (wasm/= (wasm/atomic-load :i32
                 (wasm/+ (wasm/- (wasm/+ page (read_data_off page)) (desc_bytes_for (read_total_blocks page)))
                         (wasm/* idx 4)))
               (wasm/global-get STATUS_PENDING)))

     ;; desc_bytes_for(n) — the descriptor columns' region on a bitmap-class page of n blocks: n * 20 (five 4-byte
     ;; columns) rounded up to 16 (alloc.vs page header). The columns end at DATA_OFF (STATUS entry i at
     ;; DATA_OFF - desc_bytes_for(n) + i * 4) and the 0, 4, 8 or 12 bytes of rounding sit before them, never read:
     ;; DATA_OFF — hence every block — stays 16-aligned for every n (an odd n left every block of the page at 4 mod 8).
     (wasm/defn- desc_bytes_for [n]
       (wasm/bit-and (wasm/+ (wasm/* n (wasm/global-get DESC_COL_BYTES_BM)) 15) -16))
   ])

;; ── THE DESCRIPTOR MEMO (P, 2026-12-09) — spliced LAST into kernel.vs (after ed25519.vs), so every existing function and
;; global keeps its index. tl_desc reads the entries; tl_dm_fill writes one after the guard chain accepted a bitmap-class
;; page. Per thread and holding no value: ThreadUnsafe_ globals of the instance (rule 12, the operator's 2026-10-29 "memo
;; tricks that are kept safe per thread"): never shared, never published, no block in memory, no count, no reader; an
;; instance starts with every entry empty (len 0). Sound by tl_desc's (S2): for a page it accepted, no guard it read and
;; no header word it used ever moves, so an entry never goes stale; class 15 (no (S2)) is never memoized.
(def memo-body
  '[
     (wasm/global ThreadUnsafe_TDM_LO0  {:mut :i32} 0)   ;; entry 0: the first block's address (page + DATA_OFF)
     (wasm/global ThreadUnsafe_TDM_LEN0 {:mut :i32} 0)   ;;   the span's bytes (n * bs), 0 = empty
     (wasm/global ThreadUnsafe_TDM_BS0  {:mut :i32} 0)   ;;   the block size
     (wasm/global ThreadUnsafe_TDM_MG0  {:mut :i64} :- :i64 0)   ;;   ceil(2^38 / bs)
     (wasm/global ThreadUnsafe_TDM_COL0 {:mut :i32} 0)   ;;   the STATUS column's first entry
     (wasm/global ThreadUnsafe_TDM_LO1  {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_LEN1 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_BS1  {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_MG1  {:mut :i64} :- :i64 0)
     (wasm/global ThreadUnsafe_TDM_COL1 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_LO2  {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_LEN2 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_BS2  {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_MG2  {:mut :i64} :- :i64 0)
     (wasm/global ThreadUnsafe_TDM_COL2 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_LO3  {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_LEN3 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_BS3  {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_MG3  {:mut :i64} :- :i64 0)
     (wasm/global ThreadUnsafe_TDM_COL3 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_NEXT {:mut :i32} 0)   ;; the entry the next fill takes (round robin, 0..7: memo-body-2)

     ;; tl_dm_fill(lo, len, bs, mend, col) — the next entry takes the page whose blocks span [lo, lo + len). Refused, so
     ;; tl_desc keeps its guard chain for the page: an empty span (bs 0 never divides), a span past 2^20 bytes (the
     ;; reciprocal's exactness bound; a page is at most a 1 MB region), and a span whose end + 32 is past the memory's end
     ;; mend (tl_desc's v + 32 test, which the entry would skip; the memory only grows, so a span it took stays inside)
     (wasm/defn- tl_dm_fill {:return :none} [lo len bs mend col]
       (wasm/let [w :- :i32 0
               mg :- :i64 0]
         (wasm/when (wasm/zero? len) (wasm/return))
         (wasm/when (wasm/>u len 1048576) (wasm/return))
         (wasm/when (wasm/>u (wasm/+ lo len) (wasm/- mend 32)) (wasm/return))
         (wasm/set! mg (wasm/div-u (wasm/+ (wasm/shl (wasm/i64-extend-i32-u 1) 38) (wasm/i64-extend-i32-u (wasm/- bs 1)))
                                   (wasm/i64-extend-i32-u bs)))
         (wasm/set! w (wasm/global-get ThreadUnsafe_TDM_NEXT))
         (wasm/global-set ThreadUnsafe_TDM_NEXT (wasm/bit-and (wasm/+ w 1) 7))   ;; EIGHT PAGES (memo-body-2): 0..7
         (wasm/if (wasm/= w 0)
           (wasm/do (wasm/global-set ThreadUnsafe_TDM_LO0 lo) (wasm/global-set ThreadUnsafe_TDM_LEN0 len)
                    (wasm/global-set ThreadUnsafe_TDM_BS0 bs) (wasm/global-set ThreadUnsafe_TDM_MG0 mg)
                    (wasm/global-set ThreadUnsafe_TDM_COL0 col))
           (wasm/if (wasm/= w 1)
             (wasm/do (wasm/global-set ThreadUnsafe_TDM_LO1 lo) (wasm/global-set ThreadUnsafe_TDM_LEN1 len)
                      (wasm/global-set ThreadUnsafe_TDM_BS1 bs) (wasm/global-set ThreadUnsafe_TDM_MG1 mg)
                      (wasm/global-set ThreadUnsafe_TDM_COL1 col))
             (wasm/if (wasm/= w 2)
               (wasm/do (wasm/global-set ThreadUnsafe_TDM_LO2 lo) (wasm/global-set ThreadUnsafe_TDM_LEN2 len)
                        (wasm/global-set ThreadUnsafe_TDM_BS2 bs) (wasm/global-set ThreadUnsafe_TDM_MG2 mg)
                        (wasm/global-set ThreadUnsafe_TDM_COL2 col))
               (wasm/if (wasm/= w 3)
                 (wasm/do (wasm/global-set ThreadUnsafe_TDM_LO3 lo) (wasm/global-set ThreadUnsafe_TDM_LEN3 len)
                          (wasm/global-set ThreadUnsafe_TDM_BS3 bs) (wasm/global-set ThreadUnsafe_TDM_MG3 mg)
                          (wasm/global-set ThreadUnsafe_TDM_COL3 col))
                 (wasm/if (wasm/= w 4)
                   (wasm/do (wasm/global-set ThreadUnsafe_TDM_LO4 lo) (wasm/global-set ThreadUnsafe_TDM_LEN4 len)
                            (wasm/global-set ThreadUnsafe_TDM_BS4 bs) (wasm/global-set ThreadUnsafe_TDM_MG4 mg)
                            (wasm/global-set ThreadUnsafe_TDM_COL4 col))
                   (wasm/if (wasm/= w 5)
                     (wasm/do (wasm/global-set ThreadUnsafe_TDM_LO5 lo) (wasm/global-set ThreadUnsafe_TDM_LEN5 len)
                              (wasm/global-set ThreadUnsafe_TDM_BS5 bs) (wasm/global-set ThreadUnsafe_TDM_MG5 mg)
                              (wasm/global-set ThreadUnsafe_TDM_COL5 col))
                     (wasm/if (wasm/= w 6)
                       (wasm/do (wasm/global-set ThreadUnsafe_TDM_LO6 lo) (wasm/global-set ThreadUnsafe_TDM_LEN6 len)
                                (wasm/global-set ThreadUnsafe_TDM_BS6 bs) (wasm/global-set ThreadUnsafe_TDM_MG6 mg)
                                (wasm/global-set ThreadUnsafe_TDM_COL6 col))
                       (wasm/do (wasm/global-set ThreadUnsafe_TDM_LO7 lo) (wasm/global-set ThreadUnsafe_TDM_LEN7 len)
                                (wasm/global-set ThreadUnsafe_TDM_BS7 bs) (wasm/global-set ThreadUnsafe_TDM_MG7 mg)
                                (wasm/global-set ThreadUnsafe_TDM_COL7 col)))))))))))
   ])

;; ── THE CLASS-15 MEMO (P, 2026-12-09) — spliced LAST into kernel.vs (after ed25519.vs), so every existing function and
;; global keeps its index. tl_desc reads it first and fills it in its class-15 arm (the notes there). Per thread and
;; holding no value: ThreadUnsafe_ globals of the instance (rule 12, the operator's 2026-10-29 "memo tricks that are kept
;; safe per thread"): never shared, never published, no block in memory, no count, no reader; v is a key compared, never
;; read through, and every answer is checked against the descriptor's two words before it is given. An instance starts
;; empty (all 0), which never answers.
(def c15-memo-body
  '[
     (wasm/global ThreadUnsafe_TDC_V {:mut :i32} 0)   ;; the block last answered by the class-15 arm
     (wasm/global ThreadUnsafe_TDC_D {:mut :i32} 0)   ;;   its STATUS entry (the answer)
     (wasm/global ThreadUnsafe_TDC_O {:mut :i32} 0)   ;;   its DATA_OFFSET entry
     (wasm/global ThreadUnsafe_TDC_R {:mut :i32} 0)   ;;   v's offset in the page's data (DATA_OFFSET's word for v)
   ])

;; ── THE DESCRIPTOR MEMO's entries 4-7 (2026-12-18, EIGHT PAGES) — spliced LAST into kernel.vs (after thread_word.vs's
;; kkl-body), so every existing function and global keeps its index. The same five words an entry as memo-body's four,
;; read by tl_desc after them and written by tl_dm_fill's round robin (now 0..7); the same rule-12 standing and the same
;; (S2) soundness: an entry is a page tl_desc's guard chain accepted, and nothing it read there ever moves.
(def memo-body-2
  '[
     (wasm/global ThreadUnsafe_TDM_LO4  {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_LEN4 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_BS4  {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_MG4  {:mut :i64} :- :i64 0)
     (wasm/global ThreadUnsafe_TDM_COL4 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_LO5  {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_LEN5 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_BS5  {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_MG5  {:mut :i64} :- :i64 0)
     (wasm/global ThreadUnsafe_TDM_COL5 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_LO6  {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_LEN6 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_BS6  {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_MG6  {:mut :i64} :- :i64 0)
     (wasm/global ThreadUnsafe_TDM_COL6 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_LO7  {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_LEN7 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_BS7  {:mut :i32} 0)
     (wasm/global ThreadUnsafe_TDM_MG7  {:mut :i64} :- :i64 0)
     (wasm/global ThreadUnsafe_TDM_COL7 {:mut :i32} 0)
   ])

;; tally_scope_close past its plainest case (P, 2026-12-25): its body as it was, THE EMPTY CLOSE UNDER AN OUTER MARK
;; included. LAST in kernel.vs, so every existing function and global keeps its index.
(def close-body
  '[
     (wasm/defn- tally_scope_close_body [d v]
       (wasm/let [h :- :i32 0
               vd :- :i32 0
               vn :- :i32 0
               s :- :i32 0
               f :- :i32 0
               n :- :i32 0
               m :- :i32 0]
         ;; THE EMPTY CLOSE UNDER AN OUTER MARK (2026-12-19): the toss of a scope that never materialized is, whatever
         ;; the outer scopes hold, its read-floor block (the closing depths' mark bits cleared; tl_floor_toss only when
         ;; the chain's newest block is at depth d or deeper) and its depth write — so that is what this answer does,
         ;; test for test, and a mark or a floor block of an OUTER depth no longer sends the close to the body below.
         ;; MEASURED before (pair 9ff48c81b3ae6314, callgrind of the scoreboard's rows, 14 calls x 2,000 iterations):
         ;; one tl_desc, one tally_scope_toss and this body on every iteration of vec-nth, kw-lookup, record-field and
         ;; map-get-int — 156 instructions an iteration of their 744, 1,199, 717 and 1,884 — because the program's
         ;; -main had set a mark at its own depth (tally_floor_mark, 7,088 calls a run) and the test read the whole mask
         (wasm/when (wasm/<u v (wasm/global-get HEADER_SIZE))
           (wasm/when (wasm/bit-and (wasm/bit-and (wasm/>= d 1) (wasm/<= d (wasm/global-get ThreadUnsafe_TALLY_DEPTH)))
                                    (wasm/< (wasm/global-get ThreadUnsafe_TALLY_SDEPTH) d))
             (wasm/when (wasm/bit-or (wasm/zero? (wasm/global-get ThreadUnsafe_TALLY_FLR))
                                     (wasm/<u (wasm/i32-load (wasm/+ (wasm/global-get ThreadUnsafe_TALLY_FLR) 8) :memory data) d))
               (wasm/when (wasm/not= (wasm/global-get ThreadUnsafe_TALLY_RMASK) 0)
                 (wasm/when (wasm/<=u d 31)
                   (wasm/global-set ThreadUnsafe_TALLY_RMASK
                     (wasm/bit-and (wasm/global-get ThreadUnsafe_TALLY_RMASK) (wasm/- (wasm/shl 1 d) 1)))))
               (wasm/global-set ThreadUnsafe_TALLY_DEPTH (wasm/- d 1))
               (wasm/return v))))
         ;; the U1_OFF mask, ONE plain load per close: the handover's test here and U1_DERIVE's two choices below (the
         ;; hold, tl_hold_d or tl_hold_d_u0; the drop, tl_drop_yd or tl_drop_yd_u0) read this local, not the line again
         (wasm/set! m (wasm/i32-load (wasm/global-get U1_OFF) :memory data))
         (wasm/when (wasm/bit-and m (wasm/global-get U1_HANDOVER))
           ;; OFF: 22f1b1c132^'s tally_scope_close body, as it was
           (wasm/when (tl_keep_skip v)
             (wasm/drop (tally_scope_toss d))
             (wasm/return v))
           (wasm/set! h (tally_hold v))   ;; 0 when refused (THE REFUSED HOLD): no hold to give back below
           (wasm/drop (tally_scope_toss d))
           (wasm/drop (tally_scope_keep v))
           (wasm/when h (wasm/drop (tally_drop v)))
           (wasm/return v))
         (wasm/set! vd (tl_desc v))
         (wasm/when (wasm/zero? vd)
           (wasm/drop (tally_scope_toss d))
           (wasm/return v))
         (wasm/set! vn (tl_dn vd))
         (wasm/when (tl_keep_skip_dn vd vn)
           (wasm/drop (tally_scope_toss d))
           (wasm/return v))
         ;; DETACH (T2), before tl_close_to and before the keep block's free (both inside the toss)
         (wasm/set! s (wasm/global-get ThreadUnsafe_TALLY_SCOPE))
         (wasm/when (wasm/bit-and (wasm/bit-and (wasm/>= d 1) (wasm/not= s 0))
                                  (wasm/bit-and (wasm/= (wasm/global-get ThreadUnsafe_TALLY_SDEPTH) d)
                                                (wasm/= (tl_scope_depth s) d)))
           (wasm/set! f (wasm/i32-load s :memory data))
           (wasm/if (wasm/= f (wasm/global-get TALLY_KEEP_INLINE))
             (wasm/when (wasm/= (wasm/i32-load (wasm/+ s 16) :memory data) v)
               (wasm/i32-store s 0 :memory data)
               (wasm/i32-store (wasm/+ s 16) 0 :memory data)
               (wasm/set! h 1))
             (wasm/when (wasm/not= f 0)
               (wasm/set! n (wasm/i32-load (wasm/+ f 16) :memory data))
               (wasm/when (wasm/>u n 0)
                 (wasm/when (wasm/= (wasm/i32-load (wasm/+ (wasm/+ f 24) (wasm/shl (wasm/- n 1) 2)) :memory data) v)
                   (wasm/when (wasm/bit-or (wasm/>u n 1)
                                           (wasm/= (wasm/i32-load (wasm/+ f 20) :memory data) (wasm/global-get TALLY_KEEP_FIRST_CAP)))
                     (wasm/i32-store (wasm/+ f 16) (wasm/- n 1) :memory data)
                     (wasm/set! h 1)))))))
         ;; THE SPIKE, U1_DERIVE (m): set -> 22f1b1c132^'s hold body on the close's one descriptor (tl_hold_d_u0: per-field
         ;; derivation, the free check always, the full push filter, always-counted stats); clear -> Unit 1's tl_hold_d.
         ;; The shared vd is T1 item 5's, the handover's share, so it stays in both
         ;; T3 (2026-12-03): the clear arm takes the close's vn too (tl_hold_dn: tl_hold_d's body after its two first steps,
         ;; vd = 0 — answered above, never here — and n = tl_dn vd, which vn already is): tl_dn 2 -> 1 a close
         (wasm/when (wasm/zero? h)
           (wasm/set! h (wasm/if (wasm/bit-and m (wasm/global-get U1_DERIVE))
                          (tl_hold_d_u0 v vd)
                          (tl_hold_dn v vd vn))))   ;; 0 when refused (THE REFUSED HOLD)
         (wasm/when (wasm/zero? h)
           ;; THE REFUSED HOLD: today's path — the toss, the keep's own (refused again) hold attempt, no drop
           (wasm/drop (tally_scope_toss d))
           (wasm/drop (tally_scope_keep v))
           (wasm/return v))
         (wasm/drop (tally_scope_toss d))
         (wasm/if (wasm/zero? (wasm/global-get ThreadUnsafe_TALLY_DEPTH))
           ;; THE SPIKE, U1_DERIVE (m): set -> tl_drop_yd_u0 (22f1b1c132^'s drop on the close's one descriptor); clear ->
           ;; Unit 1's tl_drop_yd, unchanged
           ;; T3: the run's keep on the close's vd (tl_keep_run_d: tl_keep_run's body, its own tl_desc and its hold's not
           ;; re-derived — tl_desc 2 -> 0 here). v is held by h across the toss (the drop below gives that hold back), the
           ;; same S1 the drop's vd already relies on
           (wasm/do (wasm/drop (tl_keep_run_d v vd))
                    (wasm/drop (wasm/if (wasm/bit-and m (wasm/global-get U1_DERIVE))
                                 (tl_drop_yd_u0 v vd)
                                 (tl_drop_yd v vd vn))))
           (wasm/do (tl_scope_mat_cur)
                    (wasm/when (wasm/zero? (tl_keep_in_owned (wasm/global-get ThreadUnsafe_TALLY_SCOPE) v))
                      (wasm/drop (wasm/if (wasm/bit-and m (wasm/global-get U1_DERIVE))
                                   (tl_drop_yd_u0 v vd)
                                   (tl_drop_yd v vd vn))))))
         v))])
