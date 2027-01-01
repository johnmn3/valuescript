;; thread_word.vs — THE PER-THREAD RUNTIME WORDS (model-migration P6 "split the box table", census V12; scope §6 P6,
;; §14.4; D2-43).
;;
;; program_runtime.vs is global-free (toolchain/bake.vs `global-free`), so it kept words that belong to ONE THREAD
;; in its box table — the 32 KB block at slab cell 65532, shared by every thread:
;;   - rand's splitmix64 state (+32808), one stream every thread advanced by atomic add;
;;   - the STM transaction in force (+32828: core.vs THE STM, "one thread");
;;   - the binding-stack depth a foreign thread's body began at (+32832: an agent's action, a future's thunk);
;;   - the math context `with-precision` sets (+32816 the precision, +32820 the rounding mode), which numtower.vs's
;;     BigDecimal arithmetic reads;
;;   - the reader's number mark read-string sets around its read (+32800);
;;   - the four DIRECT-MAPPED MEMOS' tables — $bdm (+32776: leg:runtime.box-i32's values past 4,095), the DOUBLE and
;;     LONG literal caches (+32796, +32844) and the fn-value-by-name memo $fnval (+32784) — one shared table each, its
;;     entries written in place on every fill and eviction.
;; One word for all threads: two threads inside a dosync, or two future bodies, overwrote each other's transaction or
;; base, and one thread's with-precision or read-string changed every other thread's arithmetic and reads. Scope §6 P6's
;; homes for them: "STM transaction in force, foreign-thread binding base | EH1 / wasm globals (thread-confined by
;; meaning)", "rand's splitmix state | per-instance wasm global (a per-thread PRNG stream)" and "reader read mark,
;; MathContext | dynamic bindings (bnd.vs): they are per-thread dynamic context in Clojure". The last two are set and
;; restored around a body on one thread (core.vs with-precision*, num-read-string), as a binding is; what a bnd.vs
;; binding would add is CONVEYANCE — a future started inside with-precision computing under it, as Clojure's
;; binding-conveyor gives — which a per-thread word does not (the shared word conveyed it by leaking it to every thread).
;; The memos are scope §14.1(5)'s "per-thread memos (Q3)": each thread fills and evicts ITS OWN table, made on the
;; thread's first use (program_runtime.vs $tmemo, under the quiet tally) and named only by the global below. An entry
;; is keyed by content (a value, a double's bits, a name leaf), never stale; it holds the box or fn value it answers
;; (THE TALLY: held on fill, released on eviction, as before). What a per-thread memo changes: two threads each make a
;; box or a fn value for one key where one table made one — fn values by name are then identical within a thread, not
;; across threads (the shared memo's identity already broke on an eviction); and the tables cost each boxing thread its
;; own ~648 KB, kept for the instance's life.
;;
;; Here they are ThreadUnsafe_ globals of this module's instance — one instance per thread (rule 11) — never published
;; and never stored anywhere else; program_runtime.vs reads and writes them through the exports below. CLAUDE.md rule 12's
;; per-thread words: (a) a ThreadUnsafe_ global of the instance; (b) every word but one is a number, and the
;; transaction cell holds the value it names by THE TALLY (program_runtime.vs f1325: the new one held, the old one
;; released), as the box table's word did — no reader but this thread; (c) each starts at its first value (0: no
;; transaction, base 0, rand unseeded, no math context, no read mark, no memo table) with the instance; (d) nothing
;; outside this thread knows them. numtower.vs reads the math context's two globals directly (the same kernel instance).
;;
;; Spliced LAST into kernel.vs (after hmemo.vs), so every existing function and global keeps its index.

(ns vs.kernel.wasm.thread-word {:vs/lang true})

(def body
  '[
     (wasm/global ThreadUnsafe_THW_RAND {:mut :i64} :- :i64 0)   ;; rand's splitmix64 state, 0 = not seeded on this thread yet
     (wasm/global ThreadUnsafe_THW_TXN {:mut :i32} 0)            ;; the STM transaction in force on this thread, 0 = none
     (wasm/global ThreadUnsafe_THW_BASE {:mut :i32} 0)           ;; the binding-stack depth this thread's body began at
     (wasm/global ThreadUnsafe_THW_MC_PREC {:mut :i32} 0)        ;; the math context's precision, 0 = unlimited (no context)
     (wasm/global ThreadUnsafe_THW_MC_MODE {:mut :i32} 0)        ;; its RoundingMode ordinal, 0..7
     (wasm/global ThreadUnsafe_THW_READ_MARK {:mut :i32} 0)      ;; the reader's number mark, 0 / 1
     (wasm/global ThreadUnsafe_THW_MEMO_BDM {:mut :i32} 0)       ;; this thread's memo tables, 0 = not made yet: $bdm (512 KB)
     (wasm/global ThreadUnsafe_THW_MEMO_DBL {:mut :i32} 0)       ;;   the DOUBLE literal cache (64 KB)
     (wasm/global ThreadUnsafe_THW_MEMO_LNG {:mut :i32} 0)       ;;   the LONG literal cache (64 KB)
     (wasm/global ThreadUnsafe_THW_MEMO_FNV {:mut :i32} 0)       ;;   $fnval (8 KB)

     (wasm/defn thw_rand {:export true :return :i64} []
       (wasm/global-get ThreadUnsafe_THW_RAND))
     (wasm/defn thw_rand_set {:export true :return :none} [s :- :i64]
       (wasm/global-set ThreadUnsafe_THW_RAND s))
     (wasm/defn thw_txn {:export true} []
       (wasm/global-get ThreadUnsafe_THW_TXN))
     (wasm/defn thw_txn_set {:export true :return :none} [t]
       (wasm/global-set ThreadUnsafe_THW_TXN t))
     (wasm/defn thw_base {:export true} []
       (wasm/global-get ThreadUnsafe_THW_BASE))
     (wasm/defn thw_base_set {:export true :return :none} [n]
       (wasm/global-set ThreadUnsafe_THW_BASE n))
     ;; the math context packed as program_runtime.vs's num-mc-set answers it: precision << 3 | mode
     (wasm/defn thw_mc {:export true} []
       (wasm/bit-or (wasm/shl (wasm/global-get ThreadUnsafe_THW_MC_PREC) 3) (wasm/global-get ThreadUnsafe_THW_MC_MODE)))
     (wasm/defn thw_mc_set {:export true :return :none} [p m]
       (wasm/global-set ThreadUnsafe_THW_MC_PREC p)
       (wasm/global-set ThreadUnsafe_THW_MC_MODE (wasm/bit-and m 7)))
     (wasm/defn thw_read_mark {:export true} []
       (wasm/global-get ThreadUnsafe_THW_READ_MARK))
     (wasm/defn thw_read_mark_set {:export true :return :none} [on]
       (wasm/global-set ThreadUnsafe_THW_READ_MARK (wasm/not= on 0)))
     ;; this thread's memo table k (0 $bdm · 1 DOUBLE · 2 LONG · 3 $fnval · 7 THE PROTOCOL CALL-SITE CACHE, P2 2026-12-03 ·
     ;; 8 THE KEYWORD'S KEY MEMO, P 2026-12-09),
     ;; 0 when not made yet · set once its maker has written every entry; k 4 is THE KEY SCRATCH's block, k 5 THE CAS
     ;; SCRATCH's, k 6 THE PIN STACK's (program_runtime.vs), no memo: rule 12's per-thread scratch
     (wasm/defn thw_memo {:export true} [k]
       (wasm/if (wasm/= k 0) (wasm/global-get ThreadUnsafe_THW_MEMO_BDM)
         (wasm/if (wasm/= k 1) (wasm/global-get ThreadUnsafe_THW_MEMO_DBL)
           (wasm/if (wasm/= k 2) (wasm/global-get ThreadUnsafe_THW_MEMO_LNG)
             (wasm/if (wasm/= k 4) (wasm/global-get ThreadUnsafe_THW_KEY_SCRATCH)
               (wasm/if (wasm/= k 5) (wasm/global-get ThreadUnsafe_THW_CAS_SCRATCH)
                 (wasm/if (wasm/= k 6) (wasm/global-get ThreadUnsafe_THW_PIN_TAB)
                   (wasm/if (wasm/= k 7) (wasm/global-get ThreadUnsafe_THW_MEMO_PTC)
                     (wasm/if (wasm/= k 8) (wasm/global-get ThreadUnsafe_THW_MEMO_KKL)
                       (wasm/if (wasm/= k 9) (wasm/global-get ThreadUnsafe_THW_MEMO_KWH) (wasm/global-get ThreadUnsafe_THW_MEMO_FNV)))))))))))
     (wasm/defn thw_memo_set {:export true :return :none} [k t]
       (wasm/if (wasm/= k 0) (wasm/global-set ThreadUnsafe_THW_MEMO_BDM t)
         (wasm/if (wasm/= k 1) (wasm/global-set ThreadUnsafe_THW_MEMO_DBL t)
           (wasm/if (wasm/= k 2) (wasm/global-set ThreadUnsafe_THW_MEMO_LNG t)
             (wasm/if (wasm/= k 4) (wasm/global-set ThreadUnsafe_THW_KEY_SCRATCH t)
               (wasm/if (wasm/= k 5) (wasm/global-set ThreadUnsafe_THW_CAS_SCRATCH t)
                 (wasm/if (wasm/= k 6) (wasm/global-set ThreadUnsafe_THW_PIN_TAB t)
                   (wasm/if (wasm/= k 7) (wasm/global-set ThreadUnsafe_THW_MEMO_PTC t)
                     (wasm/if (wasm/= k 8) (wasm/global-set ThreadUnsafe_THW_MEMO_KKL t)
                       (wasm/if (wasm/= k 9) (wasm/global-set ThreadUnsafe_THW_MEMO_KWH t) (wasm/global-set ThreadUnsafe_THW_MEMO_FNV t)))))))))))

     ;; THE PERSISTENT SCRATCH'S PER-THREAD STATE (c-speed U2.1 K6e; PLAN.md §2.A "Per-thread state",
     ;; vs/bench/runs-2026-11-05/cspeed/PLAN.md:85-183): the vs.ThreadUnsafePscr rows' words — the head run (its first
     ;; 64 KiB holds the out-of-band chain of up to 32 (base, size) runs: no run carries a link word), the current run,
     ;; its bump TOP and END, the current FRAME (the table `open!` made last; every row traps unless handed this one),
     ;; and the two counters `stats` answers (regions claimed, the peak of TOP − the run's base). Appended LAST — after
     ;; every global and function above — so no existing global or function index moves. Rule 12's four clauses: (a)
     ;; ThreadUnsafe_ globals of this instance, one instance per thread (rule 11), never published; (b) each is an
     ;; address or a number, and the runs they name hold no value — no address in a run becomes a value word (the K5
     ;; backstops trap one that would: eve.vs _pscr_backstop); (c) each starts at 0 (no run, no frame, nothing claimed)
     ;; with the instance and is written before it is read; (d) the tally, the epoch and the free lists never learn of
     ;; them — runs are kept for the instance's life, as the memo tables are, and `close!` restores TOP.
     (wasm/global ThreadUnsafe_THW_PSCR_HEAD {:mut :i32} 0)      ;; the head run's base, 0 = no run claimed on this thread
     (wasm/global ThreadUnsafe_THW_PSCR_RUN {:mut :i32} 0)       ;; the run the bump allocates from, 0 = none
     (wasm/global ThreadUnsafe_THW_PSCR_TOP {:mut :i32} 0)       ;; its bump pointer
     (wasm/global ThreadUnsafe_THW_PSCR_END {:mut :i32} 0)       ;; its end (the first byte past the run)
     (wasm/global ThreadUnsafe_THW_PSCR_FRAME {:mut :i32} 0)     ;; the current frame's table, 0 = no frame open
     (wasm/global ThreadUnsafe_THW_PSCR_REGIONS {:mut :i32} 0)   ;; stats: regions claimed on this thread
     (wasm/global ThreadUnsafe_THW_PSCR_PEAK {:mut :i32} 0)      ;; stats: the peak of TOP − the run's base, in bytes
     (wasm/global ThreadUnsafe_THW_PSCR_WINROWS {:mut :i32} 0)   ;; stats: rows landed through add-row-w! on this thread (Landing C, W3 C8) — appended last, as every word here
     (wasm/global ThreadUnsafe_THW_KEY_SCRATCH {:mut :i32} 0)    ;; k 4 of thw_memo: program_runtime.vs THE KEY SCRATCH (2 KB, never zeroed), 0 = not made yet (lane D2) — appended last
     ;; THE ATOM SCRATCH and THE PIN STACK (stream 7, 2026-11-23) — appended last, so no global index moves. Rule 12's
     ;; four clauses, each held where the block is used (program_runtime.vs THE CAS SCRATCH / THE PIN STACK, atom.vs
     ;; atom_cas_x): (a) ThreadUnsafe_ globals of this instance, one instance a thread; (b) the blocks hold copies of 64-B
     ;; slot images and epoch tokens — no reader, slot or count names a block, no value word is ever one of their
     ;; addresses; (c) every word is written by its use before that use reads it, never zeroed; (d) made once by the
     ;; thread with the tally quiet, kept for the instance's life, freed by nothing — the tally and the free lists never
     ;; learn of them.
     (wasm/global ThreadUnsafe_THW_CAS_SCRATCH {:mut :i32} 0)    ;; k 5 of thw_memo: program_runtime.vs THE CAS SCRATCH (512 B), 0 = not made yet
     (wasm/global ThreadUnsafe_THW_PIN_TAB {:mut :i32} 0)        ;; k 6 of thw_memo: program_runtime.vs THE PIN STACK's tokens (16 KB), 0 = not made yet
     (wasm/global ThreadUnsafe_THW_PIN_TOP {:mut :i32} 0)        ;; THE PIN STACK's depth on this thread, 0 = no protocol pin held
     (wasm/global ThreadUnsafe_THW_ATOM_SCRATCH {:mut :i32} 0)   ;; atom.vs atom_cas_x's two prepared copies (128 B), 0 = not made yet
     (wasm/global ThreadUnsafe_THW_HM_SCRATCH {:mut :i32} 0)     ;; hamt.vs hm_get_or_off's cookie and key hash (64 B), 0 = not made yet
     (wasm/global ThreadUnsafe_THW_XXH_WS {:mut :i32} 0)         ;; xxhash.vs xxh3_128's workspace (128 B), 0 = not made yet — appended last
     (wasm/global ThreadUnsafe_THW_HMA_SCRATCH {:mut :i32} 0)    ;; hamt.vs hm_assoc_off's staging (slot, hash, cookie), 0 = not made yet — appended last
     (wasm/global ThreadUnsafe_THW_MEMO_PTC {:mut :i32} 0)       ;; k 7 of thw_memo: program_runtime.vs THE PROTOCOL CALL-SITE CACHE (16 KB), 0 = not made yet — appended last

     (wasm/defn thw_pscr_head {:export true} []
       (wasm/global-get ThreadUnsafe_THW_PSCR_HEAD))
     (wasm/defn thw_pscr_head_set {:export true :return :none} [b]
       (wasm/global-set ThreadUnsafe_THW_PSCR_HEAD b))
     (wasm/defn thw_pscr_run {:export true} []
       (wasm/global-get ThreadUnsafe_THW_PSCR_RUN))
     (wasm/defn thw_pscr_run_set {:export true :return :none} [b]
       (wasm/global-set ThreadUnsafe_THW_PSCR_RUN b))
     (wasm/defn thw_pscr_top {:export true} []
       (wasm/global-get ThreadUnsafe_THW_PSCR_TOP))
     (wasm/defn thw_pscr_top_set {:export true :return :none} [p]
       (wasm/global-set ThreadUnsafe_THW_PSCR_TOP p))
     (wasm/defn thw_pscr_end {:export true} []
       (wasm/global-get ThreadUnsafe_THW_PSCR_END))
     (wasm/defn thw_pscr_end_set {:export true :return :none} [p]
       (wasm/global-set ThreadUnsafe_THW_PSCR_END p))
     (wasm/defn thw_pscr_frame {:export true} []
       (wasm/global-get ThreadUnsafe_THW_PSCR_FRAME))
     (wasm/defn thw_pscr_frame_set {:export true :return :none} [t]
       (wasm/global-set ThreadUnsafe_THW_PSCR_FRAME t))
     (wasm/defn thw_pscr_regions {:export true} []
       (wasm/global-get ThreadUnsafe_THW_PSCR_REGIONS))
     (wasm/defn thw_pscr_regions_set {:export true :return :none} [n]
       (wasm/global-set ThreadUnsafe_THW_PSCR_REGIONS n))
     (wasm/defn thw_pscr_peak {:export true} []
       (wasm/global-get ThreadUnsafe_THW_PSCR_PEAK))
     (wasm/defn thw_pscr_peak_set {:export true :return :none} [n]
       (wasm/global-set ThreadUnsafe_THW_PSCR_PEAK n))
     (wasm/defn thw_pscr_winrows {:export true} []
       (wasm/global-get ThreadUnsafe_THW_PSCR_WINROWS))
     (wasm/defn thw_pscr_winrows_set {:export true :return :none} [n]
       (wasm/global-set ThreadUnsafe_THW_PSCR_WINROWS n))

     ;; THE PIN STACK's depth (program_runtime.vs rk_ep_pin / rk_ep_unpin) — appended last, as every function here
     (wasm/defn thw_pin_top {:export true} []
       (wasm/global-get ThreadUnsafe_THW_PIN_TOP))
     (wasm/defn thw_pin_top_set {:export true :return :none} [n]
       (wasm/global-set ThreadUnsafe_THW_PIN_TOP n))
     ;; THE ATOM SCRATCH (atom.vs atom_cas_x): this thread's 128-B block of the CAS's two prepared slot copies, made on
     ;; its first CAS with the tally quiet (no open log notes it, so no scope's toss frees it) and kept for the
     ;; instance's life; -1 when the allocator refused (the caller answers a lost CAS, as its own allocation did)
     (wasm/defn thw_atom_scratch {:export true} []
       (wasm/let [b :- :i32 0]
         (wasm/set! b (wasm/global-get ThreadUnsafe_THW_ATOM_SCRATCH))
         (wasm/when (wasm/zero? b)
           (wasm/drop (tally_quiet_begin))
           (wasm/set! b (alloc_block 5))   ;; class 5, 128 B: the current slot's copy @0, the expected slot's @64
           (wasm/drop (tally_quiet_end))
           (wasm/when (wasm/< b 0) (wasm/return -1))
           (wasm/global-set ThreadUnsafe_THW_ATOM_SCRATCH b))
         b))
     ;; THE HAMT GET SCRATCH (hamt.vs hm_get_or_off): this thread's 64-B block of a lookup's 8-B cookie and 16-B key hash,
     ;; made as THE ATOM SCRATCH is; -1 when the allocator refused (the caller answers that, as its own allocation did)
     (wasm/defn thw_hm_scratch {:export true} []
       (wasm/let [b :- :i32 0]
         (wasm/set! b (wasm/global-get ThreadUnsafe_THW_HM_SCRATCH))
         (wasm/when (wasm/zero? b)
           (wasm/drop (tally_quiet_begin))
           (wasm/set! b (alloc_block 4))
           (wasm/drop (tally_quiet_end))
           (wasm/when (wasm/< b 0) (wasm/return -1))
           (wasm/global-set ThreadUnsafe_THW_HM_SCRATCH b))
         b))
     ;; THE HASH WORKSPACE (xxhash.vs xxh3_128, wave 8): this thread's 128-B block of the hash's multiply high half, its
     ;; mix returns and its eight accumulators, made as THE ATOM SCRATCH is; -1 when the allocator refused (xxh3_128 then
     ;; returns without writing, as its own allocation's refusal did)
     (wasm/defn thw_xxh_ws {:export true} []
       (wasm/let [b :- :i32 0]
         (wasm/set! b (wasm/global-get ThreadUnsafe_THW_XXH_WS))
         (wasm/when (wasm/zero? b)
           (wasm/drop (tally_quiet_begin))
           (wasm/set! b (alloc_block 5))   ;; class 5, 128 B: MUL_HI @0, MIX32_LO @8, MIX32_HI @16, ACC @24..87
           (wasm/drop (tally_quiet_end))
           (wasm/when (wasm/< b 0) (wasm/return -1))
           (wasm/global-set ThreadUnsafe_THW_XXH_WS b))
         b))
     ;; THE ASSOC STAGING (hamt.vs hm_assoc_off, wave 8): this thread's block of one assoc's value slot (EXTCID_CORE B),
     ;; key hash (16 B) and count-delta cookie (4 B), sized from EXTCID_CORE and made as THE ATOM SCRATCH is; -1 when the
     ;; allocator refused (hm_assoc_off answers that sentinel, as its own allocation's refusal did)
     (wasm/defn thw_hma_scratch {:export true} []
       (wasm/let [b :- :i32 0]
         (wasm/set! b (wasm/global-get ThreadUnsafe_THW_HMA_SCRATCH))
         (wasm/when (wasm/zero? b)
           (wasm/drop (tally_quiet_begin))
           (wasm/set! b (alloc_block (size_to_class (wasm/+ (wasm/global-get EXTCID_CORE) 20))))
           (wasm/drop (tally_quiet_end))
           (wasm/when (wasm/< b 0) (wasm/return -1))
           (wasm/global-set ThreadUnsafe_THW_HMA_SCRATCH b))
         b))
   
     ;; ── THE DATA STACK (wave 8 P4, P4-scopes.md §3 half (b); John ruled 2026-12-06 7:13 PM ET: the arena is allowed) ──────
     ;; A per-thread region for TEMPORARIES the analyzer's escape analysis (analyzer.vs ESC) proves never leave their scope:
     ;; a scope saves the bump pointer (tally_ds_mark) in its own local, a temporary is bumped (tally_ds_box, 32 B: the
     ;; class-3 block every number box is — ec_box_i32 / _f64 / _long, cbox_i32's miss arm) and written whole by its
     ;; builder (rule 12 (c): never zeroed), and the close restores the pointer with one store (tally_ds_release). Nothing
     ;; here is known to the allocator, the tally, the epoch or a free list (rule 12 (d)); the region is the thread's for
     ;; the instance's life, as THE SCRATCH's runs are.
     ;; THE ONE POINT THE RULING CHANGES (P4-scopes.md §4): a data-stack address MAY be a value word in its own thread's
     ;; frames inside its scope — locals, arguments, returns. It may never be STORED: a counted store, an atom's write, a
     ;; frame-slot store, a keeper, a capture or a post to another thread first PROMOTES it (tally_hold_w / tally_store_w:
     ;; a fresh counted copy, the word to store), and a site not yet taught to promote TRAPS instead (eve.vs
     ;; _pscr_backstop: the region is marked foreign as a scratch run is — 'FRGN' @+0 stored last, region count @+4 — and
     ;; tagged 'DSTK' @+8, so tl_desc answers 0 for every address in it and the d = 0 arm of tally_hold / tally_store /
     ;; tally_permanent / a region bind reaches the backstop). So an escaping temporary costs today's box plus one range
     ;; compare, and one that reaches an unmigrated store is a trap, never a use-after-free: the region is never freed
     ;; under a holder because nothing counted ever names it. Another thread's address is outside this thread's
     ;; [BASE, LIM): its hold reaches the same backstop.
     ;; Layout: one 1 MiB region; [0, 64) its header, temporaries from BASE = region + 64 to LIM = region + 1 MiB. A box
     ;; that does not fit answers 0 and the caller boxes as today (never a trap, never a wrap). Appended LAST — after
     ;; every global and function above — so no existing global or function index moves.
     (wasm/global ThreadUnsafe_THW_DS_BASE {:mut :i32} 0)   ;; this thread's first temporary address, 0 = no region claimed
     (wasm/global ThreadUnsafe_THW_DS_SP {:mut :i32} 0)     ;; the bump pointer
     (wasm/global ThreadUnsafe_THW_DS_LIM {:mut :i32} 0)    ;; the first byte past the region
     (wasm/global ThreadUnsafe_THW_DS_PROMOTED {:mut :i32} 0)   ;; stats: temporaries promoted on this thread (the escape count)

     ;; _ds_claim() → 1 when this thread's region is claimed now, 0 when none could be (claim_region at the ceiling) — the
     ;; marking order is pscr_claim_run's: the -1 tombstone first, the tag and count, 'FRGN' last.
     ;; NOT IN THE FOREIGN-REGION RECORD (2026-12-22; alloc.vs region_foreign_mark), nor among THE REGIONS THAT HOLD NO PAGE
     ;; (claim_region, not claim_regions): the record is for a region whose first word may be its owner's byte, a mapped
     ;; file's, or past the file's end a SIGBUS. This region's first word is 'FRGN' for the
     ;; instance's life — its 64-B header is written here and by nobody else — so each reader that asks the record first
     ;; answers the same without it, from the word: tl_desc, eve_slot_check / _resolve / _resolve_held, _bp_gen,
     ;; _pt_in_adopted and pm_cid_at want PAGE_MAGIC (or EVCT); region_foreign_p and free_block_off want FRGN with a count.
     ;; What recording it cost: the record's first mark made the slab's list region (1 MiB) then, and rt-nth-door and
     ;; rt-get's door read slots in place only while there was none; now it would set NO_PAGE_ANY_OFF, and every slot read
     ;; would ask the record. MEASURED (native, stored-row loops, 100,000 a row, 4 runs,
     ;; pair c96fffa6ac170d1f against 3c962a81719309be): vec-nth 27.9 → 78.8 ns, kw-lookup 47.1 → 115 ns.
     (wasm/defn- _ds_claim []
       (wasm/let [first :- :i32 0]
         (wasm/set! first (claim_region))
         (wasm/when (wasm/< first 0) (wasm/return 0))
         (wasm/atomic-store :i32 first -1)
         (wasm/i32-store first 1263817540 :offset 8)   ;; 'DSTK'
         (wasm/i32-store first 0 :offset 12)
         (wasm/i32-store first 0 :offset 44)            ;; owner allocator id 0, read_page_owner's slot (as a scratch run)
         (wasm/i32-store first 1 :offset 4)             ;; one region
         (wasm/atomic-store :i32 first 1313296966)      ;; 'FRGN', last
         (wasm/global-set ThreadUnsafe_THW_DS_BASE (wasm/+ first 64))
         (wasm/global-set ThreadUnsafe_THW_DS_SP (wasm/+ first 64))
         (wasm/global-set ThreadUnsafe_THW_DS_LIM (wasm/+ first 1048576))
         1))
     ;; tally_ds_mark() → the bump pointer a scope saves at its open (its own local), claiming the region on first use; 0
     ;; when no region could be claimed (every tally_ds_box then answers 0: the scope boxes as today)
     (wasm/defn tally_ds_mark {:export true} []
       (wasm/when (wasm/zero? (wasm/global-get ThreadUnsafe_THW_DS_BASE))
         (wasm/when (wasm/zero? (_ds_claim)) (wasm/return 0)))
       (wasm/global-get ThreadUnsafe_THW_DS_SP))
     ;; tally_ds_release(m) — the close: the pointer back to the mark its open saved. 0 (no region) does nothing; a mark
     ;; outside [BASE, LIM] is a frame's lowering bug and traps
     (wasm/defn tally_ds_release {:export true :return :none} [m]
       (wasm/when (wasm/zero? m) (wasm/return))
       (wasm/when (wasm/bit-or (wasm/<u m (wasm/global-get ThreadUnsafe_THW_DS_BASE))
                               (wasm/>u m (wasm/global-get ThreadUnsafe_THW_DS_LIM)))
         (wasm/unreachable))
       (wasm/global-set ThreadUnsafe_THW_DS_SP m))
     ;; tally_ds_box() → a 32-B temporary (the class-3 block a number box is), for its builder to write whole; 0 when no
     ;; region or no room — the caller then allocates as today
     (wasm/defn tally_ds_box {:export true} []
       (wasm/let [r :- :i32 0]
         (wasm/set! r (wasm/global-get ThreadUnsafe_THW_DS_SP))
         (wasm/when (wasm/zero? r) (wasm/return 0))
         (wasm/when (wasm/>u (wasm/+ r 32) (wasm/global-get ThreadUnsafe_THW_DS_LIM)) (wasm/return 0))
         (wasm/global-set ThreadUnsafe_THW_DS_SP (wasm/+ r 32))
         r))
     ;; tally_ds_in(v) → 1 iff v is a temporary of THIS thread's data stack: one unsigned range compare (BASE 0 makes
     ;; every v fail: no region, no temporary)
     (wasm/defn tally_ds_in {:export true} [v]
       (wasm/bit-and (wasm/>=u v (wasm/global-get ThreadUnsafe_THW_DS_BASE))
                     (wasm/bit-and (wasm/<u v (wasm/global-get ThreadUnsafe_THW_DS_LIM))
                                   (wasm/not= (wasm/global-get ThreadUnsafe_THW_DS_BASE) 0))))
     ;; tally_ds_promote(v) → a fresh counted class-3 block holding v's 32 bytes, in eve shape already (a number box has no
     ;; self offset, no edge: the copy is the box). The new block is the allocator's, noted by the open log as any
     ;; allocation is; the caller's hold or store counts it from there. Refused allocation traps, as ec_box_* do
     (wasm/defn tally_ds_promote {:export true} [v]
       (wasm/let [r :- :i32 0]
         (wasm/set! r (alloc_block 3))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/memory-copy r v 32)
         (wasm/global-set ThreadUnsafe_THW_DS_PROMOTED (wasm/+ (wasm/global-get ThreadUnsafe_THW_DS_PROMOTED) 1))
         r))
     ;; tally_hold_w(v) → THE WORD TO STORE (P4-scopes.md §3 "the choke point"): a temporary of this thread is promoted and
     ;; the copy held; any other v is held as tally_hold holds it (its refusal and its no-block answer included: the word
     ;; answered is v, which the caller stores as it stored it before). A caller that records what it holds keeps
     ;; tally_hold's 1/0; a caller that STORES the value it holds moves to this, one site at a time — an unmoved site that
     ;; meets a temporary traps (the backstop), never stores it
     (wasm/defn tally_hold_w {:export true} [v]
       (wasm/let [p :- :i32 0]
         (wasm/when (tally_ds_in v)
           (wasm/set! p (tally_ds_promote v))
           (wasm/drop (tally_hold p))
           (wasm/return p))
         (wasm/drop (tally_hold v))
         v))
     ;; tally_store_w(c, old, new) → the word to store into c: tally_store's store rule over new, or over its promoted
     ;; copy when new is a temporary of this thread
     (wasm/defn tally_store_w {:export true} [c old new]
       (wasm/let [p :- :i32 new]
         (wasm/when (tally_ds_in new) (wasm/set! p (tally_ds_promote new)))
         (wasm/drop (tally_store c old p))
         p))
     ;; stats: the temporaries promoted on this thread (an escape the analysis did not prove away), and the bytes in use
     (wasm/defn tally_ds_promoted {:export true} [] (wasm/global-get ThreadUnsafe_THW_DS_PROMOTED))
     (wasm/defn tally_ds_used {:export true} []
       (wasm/if (wasm/zero? (wasm/global-get ThreadUnsafe_THW_DS_BASE))
         0
         (wasm/- (wasm/global-get ThreadUnsafe_THW_DS_SP) (wasm/global-get ThreadUnsafe_THW_DS_BASE))))
   ])

;; THE KEYWORD'S KEY MEMO's word (P, 2026-12-09): k 8 of thw_memo — program_runtime.vs THE KEYWORD'S KEY MEMO (4 KB), 0 = not
;; made yet. Its own splice, LAST in kernel.vs (after ed25519.vs, which defines globals after this file's body), so every
;; existing function and global keeps its index; thw_memo / thw_memo_set above name it. Rule 12's four clauses are held
;; where the table is used (program_runtime.vs).
;; THE BUILD'S WORK RECORDS (P, 2026-12-10): hamt.vs hm_build_entries' records for a build of at most 24 keys — this
;; thread's 576-B block (class 7), made as THE HASH WORKSPACE is; -1 when the allocator refused (the build then takes its
;; own block, as before). Its global and its maker are appended after THE KEYWORD'S KEY MEMO's word, in this splice,
;; LAST in kernel.vs, so every existing function and global keeps its index; rule 12's four clauses are held where the
;; block is used (hamt.vs hm_build_entries).
;; THE METER'S WORD (type-system unit 7 step 9, 2026-12-14; docs/metering.md, vs.toolchain.meter): the σ this thread has
;; spent, an i64. meter_left is i64 max − this word, so a thread no host has set a budget for has meter_left = i64 max
;; and no run exhausts. program_runtime.vs THE METER reads and writes it: `leg:k.mc` (the charge a metered block makes)
;; and the host words vs.core/rt-meter-left and rt-meter-set!. Appended after THE BUILD'S WORK RECORDS, in this splice,
;; LAST in kernel.vs, so every existing function and global keeps its index. Rule 12's four clauses: (a) a ThreadUnsafe_
;; global of this instance, one instance a thread; (b) a number, never a value or an address; (c) 0 with the instance;
;; (d) nothing outside this thread reads it, and the tally, the epoch and the free lists never learn of it.
(def kkl-body
  '[(wasm/global ThreadUnsafe_THW_MEMO_KKL {:mut :i32} 0)
    (wasm/global ThreadUnsafe_THW_HB_WORK {:mut :i32} 0)
    (wasm/defn thw_hb_work []
      (wasm/let [b :- :i32 0]
        (wasm/set! b (wasm/global-get ThreadUnsafe_THW_HB_WORK))
        (wasm/when (wasm/zero? b)
          (wasm/drop (tally_quiet_begin))
          (wasm/set! b (alloc_block 7))   ;; class 7, 576 B: 24 records of 24 B
          (wasm/drop (tally_quiet_end))
          (wasm/when (wasm/< b 0) (wasm/return -1))
          (wasm/global-set ThreadUnsafe_THW_HB_WORK b))
        b))
    (wasm/global ThreadUnsafe_THW_METER {:mut :i64} :- :i64 0)
    (wasm/defn thw_meter {:export true :return :i64} []
      (wasm/global-get ThreadUnsafe_THW_METER))
    (wasm/defn thw_meter_set {:export true :return :none} [v :- :i64]
      (wasm/global-set ThreadUnsafe_THW_METER v))])
;; THE METER'S CHARGE, ONE CALL (2026-12-19; docs/metering.md, program_runtime.vs THE METER): `(thw_meter_take fee)`
;; takes fee from this thread's meter and answers 0; where the fee would take meter_left below 0 it sets meter_left to
;; 0 (the word to i64 max) and answers 1, and the caller ends the run. The same rule $meter_charge held, in the word's
;; own module. MEASURED before (pair 79125d533fbccbd4, callgrind, the native engine): a charge was $meter_charge's
;; frame around two calls of this module — thw_meter, then thw_meter_set — 32 instructions, 2.8 ns on the session box;
;; the scoreboard's ^:balanced map-assoc makes 9 charges a key and ran 32.4 ns where the same loop unclaimed ran 2.8,
;; its vec-conj 3 charges an element and 17.3 ns against 6.2. LAST in kernel.vs, after tally.vs's memo-body-2, so every
;; existing function and global keeps its index. Rule 12's clauses are THE METER'S WORD's (above): the word is this
;; thread's number and nothing else reads it.
(def meter-take-body
  '[(wasm/defn thw_meter_take {:export true} [fee]
      (wasm/let [s :- :i64 0 f :- :i64 0]
        (wasm/set! s (wasm/global-get ThreadUnsafe_THW_METER))
        (wasm/set! f (wasm/i64-extend-i32-u fee))
        (wasm/when (wasm/>u f (wasm/- (wasm/i64-const "0x7fffffffffffffff") s))
          (wasm/global-set ThreadUnsafe_THW_METER (wasm/i64-const "0x7fffffffffffffff"))
          (wasm/return 1))
        (wasm/global-set ThreadUnsafe_THW_METER (wasm/+ s f))
        0))])
;; THE DATA STACK'S RUNS (2026-12-22; John's arena rulings of 2026-11-24 and 2026-12-06, docs/memory-model.md THE DATA
;; STACK): n bytes of THE DATA STACK (above) that ONE kernel or runtime row takes for itself and gives back before it
;; answers — a literal's items, a key's canonical leaf. Rule 12's four clauses: (a) the region is this thread's,
;; ThreadUnsafe_THW_DS_*; (b) no value is ever stored in it that outlives the row, and its address is stored nowhere —
;; the row that took a run is the only code that knows it; (c) its taker writes every byte it reads; (d) the tally, the
;; epoch and the free lists never learn of it.
;; Runs nest: a row that waits on a serve may let a program run on this thread, whose own rows take runs above this one
;; and give them back first. tally_ds_drop therefore only ever LOWERS the pointer, so several runs may be given back in
;; any order once all are dead, and a run left by a row an exception ended is given back with the next one below it.
;; HIT: the run was on the stack. MISS: 0 is answered (no region, no room, or VS_U1_OFF=dstack) and the caller takes a
;; block from the allocator. Appended LAST in kernel.vs, so every existing function and global keeps its index.
(def ds-run-body
  '[(wasm/global ThreadUnsafe_THW_DS_HITS {:mut :i32} 0)
    (wasm/global ThreadUnsafe_THW_DS_MISSES {:mut :i32} 0)
    (wasm/defn tally_ds_run {:export true} [n]
      (wasm/let [p :- :i32 (tally_ds_mark) e :- :i32 0]
        (wasm/set! e (wasm/+ p (wasm/bit-and (wasm/+ n 7) -8)))
        (wasm/when (wasm/bit-or (wasm/bit-or (wasm/zero? p) (wasm/>u n 1048512))
                                (wasm/bit-or (wasm/>u e (wasm/global-get ThreadUnsafe_THW_DS_LIM))
                                             (wasm/bit-and (wasm/i32-load (wasm/global-get U1_OFF) :memory data) 64)))
          (wasm/global-set ThreadUnsafe_THW_DS_MISSES (wasm/+ (wasm/global-get ThreadUnsafe_THW_DS_MISSES) 1))
          (wasm/return 0))
        (wasm/global-set ThreadUnsafe_THW_DS_SP e)
        (wasm/global-set ThreadUnsafe_THW_DS_HITS (wasm/+ (wasm/global-get ThreadUnsafe_THW_DS_HITS) 1))
        p))
    (wasm/defn tally_ds_drop {:export true :return :none} [p]
      (wasm/when (wasm/<u p (wasm/global-get ThreadUnsafe_THW_DS_SP))
        (wasm/global-set ThreadUnsafe_THW_DS_SP p)))
    (wasm/defn tally_ds_hits {:export true} [] (wasm/global-get ThreadUnsafe_THW_DS_HITS))
    (wasm/defn tally_ds_misses {:export true} [] (wasm/global-get ThreadUnsafe_THW_DS_MISSES))])

;; THE KEYWORD'S HASH's word (P, 2026-12-25; John's approval of the same day): k 9 of thw_memo — program_runtime.vs THE
;; KEYWORD'S HASH (16 KB), 0 = not made yet. LAST in kernel.vs, so every existing function and global keeps its index; rule
;; 12's four clauses are held where the table is used.
(def kwh-body
  '[(wasm/global ThreadUnsafe_THW_MEMO_KWH {:mut :i32} 0)])
