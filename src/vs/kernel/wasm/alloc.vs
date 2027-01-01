;; alloc.vs — slab allocator.
;;
;; Bump-region claim + bitmap alloc + per-class current-page table.
;; No scratch. Caller gets back a block offset in $data and writes
;; fields directly at that offset — no stage-then-commit pattern.
;;
;; 16 size classes (15 sized + overflow). The rainbow is tuned to
;; the block shapes the kernel produces
;; under invariants B (16-byte type-CID prefix) + E (256-byte ExtCID
;; v2 child slots): it avoids wasting space at every root-header
;; block and fits 32-way interior nodes (8216 B). Class 14 is capped
;; at 10240 B to also fit
;; the eve-side HAMT bitmap node shape (8720 B with interleaved
;; kvHashes) with ~1.5 KB breathing room:
;;
;;   0:     4 B   — inline fragment (future packed-slot use)
;;   1:     8 B   — inline fragment
;;   2:    16 B   — type-CID-only singleton (nil/true/false)
;;   3:    32 B   — boxed primitive (16 B hdr + i32/f64/char payload)
;;   4:    64 B   — short string/keyword (≤ 44 B payload post-hdr)
;;   5:   128 B   — medium string, small ArrayMap
;;   6:   288 B   — list/map/rb/vec root (16 + 4 + 256 = 276), HAMT 1-child
;;   7:   576 B   — RB node w/ short kv (536+), HAMT 2-child (540),
;;                  vec root (544)
;;   8:   832 B   — HAMT 3-child (796), type-def block (544 after
;;                  eve bootstrap expansion, room for growth)
;;   9:  1088 B   — HAMT 4-child (1052)
;;  10:  1600 B   — HAMT 6-child (1564), vec relaxed size table
;;  11:  2112 B   — HAMT 8-child (2076)
;;  12:  3200 B   — HAMT 12-child (3100), heavier RB nodes
;;  13:  4224 B   — HAMT 16-child (4124), half vec leaf
;;  14: 10240 B   — HAMT 32-child (8220), full 32-slot vec leaf or
;;                  interior (8216) — the invariant-E 256 B ExtCID
;;                  slots × 32 = 8192, plus 24 B header. 2 KB
;;                  breathing room above the kernel interior shape
;;                  (8216) and above eve-side HAMT bitmap nodes
;;                  (8720 = 12 hdr + 32 × 16 kvHashes + 32 × 256
;;                  childSlots). Same as eve_constants.vs
;;                  BLOCK_SIZES[14] so both allocators agree.
;;  15: coalescing overflow (variable-size descriptors; see Class-15)
;;
;; Alignment: every size is a multiple of 16 B to keep v128 SIMD
;; loads on the children region well-aligned.
;;
;; Slab layout in $data (first 64 KB reserved for metadata):
;;
;;   off 0..3          REGION_CTR                    atomic i32
;;   off 64..127       CUR_PAGE_TABLE (16 × i32)     per-class active page
;;   off 128..191      PAGE_CID_CTR                  atomic i32, sequence
;;   off 64K+ …        region-aligned allocation     1 MB per region

(ns vs.kernel.wasm.alloc {:vs/lang true})

(def body
  '[
     ;; ============================================================
     ;; Size class table (15 sized + overflow)
     ;; ============================================================

     (wasm/global CLASS_COUNT     16)
     (wasm/global OVERFLOW_CLASS  15)

     ;; ============================================================
     ;; Slab header layout (within the first 64 KB of $data)
     ;; ============================================================

     (wasm/global HEADER_SIZE      65536)
     (wasm/global REGION_CTR_OFF   0)
     (wasm/global CUR_PAGE_OFF     64)
     (wasm/global PAGE_CID_CTR_OFF 128)
     ;; Page-CID salt (PT-12: salted-SHA page CIDs). L02 deleted the
     ;; seed/digest scratch (632..704) and the mint lock: the mint now
     ;; hashes into a call-private area at the start of the fresh page's
     ;; own bitmap / descriptor-table region (see next_page_cid) — the
     ;; old scratch clobbered IR_INTERN_ROOT (640). Every cell below
     ;; 65,536 is a row of header-map.vs (the registry gate says which
     ;; cells are free; the 664..707 band is the retired list's).
     ;; The 32-byte salt is HOST-PROVISIONED (VSv1 architecture: the JS
     ;; host supplied entropy; the kernel only consumes it). Hosts write
     ;; 32 bytes of entropy to PAGE_CID_SALT_OFF before first allocation.
     ;; A zero salt is legal and yields deterministic (but still
     ;; non-sequential) CIDs; per-boot uniqueness requires provisioning.
     (wasm/global PAGE_CID_SALT_OFF   592)   ;; 32 B boot salt (4 x u64 LE), host-provisioned
     (wasm/global HSC_LOCK            584)   ;; i32 class-15 spinlock (header-map row HSC_LOCK; the one implementation is alloc_c15_lock)
     (wasm/global CRYPTO_STAGE_OFF    520)   ;; the rt-crypto rows' raw staging region base (header-map row CRYPTO_STAGE_OFF; 0 = unclaimed)
     (wasm/global CRYPTO_STAGE_LOCK   524)   ;; i32 spinlock serializing the shared crypto staging region (header-map row CRYPTO_STAGE_LOCK)
     ;; Cross-page block reuse is by an OUT-OF-BAND per-thread free list
     ;; (L03), falling back to bitmap scan. eve forgets memory; it never
     ;; threads an intrusive next-pointer through a freed block (that would
     ;; mutate bytes an epoch-pinned reader may still hold, and reintroduce
     ;; zero-on-reuse pressure — see CLAUDE.md rule 12). The free list is a
     ;; side structure ({offset} entries per class in this instance's EH1
     ;; region, THE EH1 REGION below); the freed block's own bytes are
     ;; never touched.
     ;; Own frees push; allocations pop before the current-page claim; a
     ;; full list falls through to the bitmap (the bit is already clear).
     ;; bitmap_free_in_page just clears the bit; the builder that writes
     ;; into a reused block is responsible for fully overwriting every live
     ;; field.

     ;; ============================================================
     ;; Region layout
     ;; ============================================================

     (wasm/global REGION_SIZE       1048576)    ;; 1 MB per region
     (wasm/global WASM_PAGE_SIZE    65536)
     ;; The LAST region slot whose every byte
     ;; stays below 2^31. Offsets are i32 throughout the kernel ABI and
     ;; the host marshal band reads a negative i32 as a HANDLE/sentinel, so a
     ;; block minted at or past 2^31 reads back NEGATIVE and aliases live
     ;; state (measured as non-determinism: 7 uncapped runs -> 5x
     ;; claim_region OOM, 2x "not a function" after a swallowed
     ;; unreachable). HEADER + (slot+1) * REGION <= 2^31  <=>  slot <= 2046
     ;; (slot 2047 ends 65536 bytes PAST 2^31; kernel_runtime.vs
     ;; FIRST_OVERFLOW_REGION_SLOT = 2048 is the first slot whose BASE
     ;; crosses). claim_region refuses anything above this slot with the
     ;; documented -1 sentinel BEFORE memory.grow, so the failure past the
     ;; ceiling is always the attributed OutOfBlocksError and never a
     ;; negative offset — the non-determinism class is closed by
     ;; construction, whatever the host's memory ceiling says.
     (wasm/global LAST_SOUND_REGION_SLOT 2046)

     ;; THE LOW REGIONS (2026-12-25): a pair's data lies in region 16 (bake.vs interned-base), and its region counter
     ;; starts at 17, so nothing wrote regions 0-15: 16 MiB of every program's memory. Regions 1-15 now hold bookkeeping
     ;; (claim_low). Cell LOW_TOP_OFF is T: regions 1 .. T-1 are free. The bake writes 16 beside the region counter; 0 is a
     ;; slab that gives none out (a standalone kernel, whose pages start low; a slab an older pair saved).
     ;; NO VALUE LIES BELOW LOW_END: no page, and no data stack (thread_word.vs), whose bytes are leaves and number boxes.
     ;; THE LINK finds the string a constant names by its address (boot.vs lk_leafp), so a leaf down there would make an
     ;; ordinary number, 1114112 say, a string; lk_leafp takes no address below LOW_END, since a window's bytes may look
     ;; like one. Region 0 is given to nobody: region 1 starts at 0x110000, past every code point.
     (wasm/global LOW_TOP_OFF 188)
     (wasm/global LOW_END 16842752)   ;; region 16's base: HEADER_SIZE + 16 MiB

     ;; THE REGIONS THAT HOLD NO PAGE (2026-12-26). A run of whole regions is claimed for one large block, for the
     ;; kernel's own tables or for a window (claim_regions, claim_low), and carries no page header: at the base of any of
     ;; its regions lie the bytes its owner put there — a text's, a file's, a cipher's — and those may read like a header.
     ;; So the run is ENTERED here before its first byte is written, and every reader that comes to a region by its index,
     ;; or by an address it did not take from a block it holds, asks here before it believes a region's first word.
     ;; One bit per region slot (bit k&31 of the i32 at NO_PAGE_OFF + 4 * (k>>5)); all LAST_SOUND_REGION_SLOT + 1 slots have
     ;; one, so there is no full record and no run that could not be entered. In the slab's header, not in a region: a
     ;; region would have to be claimed first, and could be refused.
     ;; WINDOW_OFF is the same map for the runs among them an embedder may map a file over (region_foreign_mark, THE
     ;; FOREIGN-REGION RECORD): their bytes are not read at all, and the mmap atomics are held to them.
     ;; NO_PAGE_ANY_OFF is 0 until the first run that a value, a program's bytes or a window lies in: region_in_foreign_run,
     ;; which every free, hold and slot read asks, answers from that one word in a slab that has none.
     ;; A bit leaves the record (region_foreign_clear) only when the region holds a page whose header names its owner
     ;; (eve.vs _pt_own_region) or comes off the region free list for a new one (claim_region_reuse); a large block's
     ;; regions are never given back, so its bits stay.
     (wasm/global NO_PAGE_OFF     8192)
     (wasm/global WINDOW_OFF      8448)
     (wasm/global NO_PAGE_ANY_OFF 8704)

     ;; ============================================================
     ;; Page header v2 (at the start of every region)
     ;;
     ;;   [0..3]    PAGE_MAGIC  ('PAGE' = 0x50414745 LE)
     ;;   [4..19]   PAGE_CID    16 B (derived from CID counter)
     ;;   [20..23]  CLASS_IDX   u32
     ;;   [24..27]  BLOCK_SIZE  u32
     ;;   [28..31]  PAGE_SIZE   u32
     ;;   [32..35]  TOTAL_BLKS  u32
     ;;   [36..39]  BM_OFF      u32 (relative to page base)
     ;;   [40..43]  DATA_OFF    u32 (relative to page base)
     ;;   [44..47]  OWNER       u32 (thread id; 0 = shared)
     ;;   [48..51]  VERSION     u32 (= 3; see PAGE_QUEUE_MIN_VERSION)
     ;;   [52..55]  LABEL       u32 (the page's DOMAIN: 0 = the runtime domain; stamped at mint from the minting
     ;;                         id (tally.vs alloc_domain_of_id), never rewritten — an adopter takes only a page of
     ;;                         its own domain; the atom-domain implementation, Phase 1: owners shrink to page labels)
     ;;   [56..59]  RQ_OFF      u32 (queue region offset; 0 = no queue —
     ;;                         read it ONLY through read_page_rq_off)
     ;;   [60..63]  NEXT_FIT    i32 (bitmap word cursor; -1 = full since
     ;;                         the last free — see bitmap_alloc)
     ;;
     ;; THE DESCRIPTOR COLUMNS (version 5; the descriptor-table spike's rows, version 4, became per-field
     ;; columns on the operator's ruling of 2026-10-25: each field its own dense array, transactional fields
     ;; collocated): a page of a bitmap class carries one descriptor per block, as five 4-byte columns
     ;; (STATUS, COUNT, FLAGS, SIDE, EPOCH — tally.vs), block i's entry in column c at table_base + TOTAL_BLKS * 4 * c
     ;; + i * 4 — the columns end where the blocks begin, so the header finds them by arithmetic, no new word. The
     ;; bitmap stays the allocation index (a claim never reads or writes a descriptor); the descriptor is the block's
     ;; management record (tally.vs: the count, the tally's flags, the side row; PENDING while a foreign free waits on
     ;; the return queue). On these classes descriptors never split or merge: descriptor i is
     ;; block i's, positionally, for the page's life, so every operation on a block touches its own descriptor only.
     ;; Layout: [header 64][bitmap][return queue][pad][descriptor columns][blocks]. The columns' region is
     ;; desc_bytes_for(TOTAL_BLKS) = TOTAL_BLKS * 20 rounded up to 16 (tally.vs), its pad (0, 4, 8 or 12 bytes,
     ;; never read) BEFORE the columns, so the columns still end at DATA_OFF and DATA_OFF — hence every block — stays
     ;; 16-aligned whatever the block count: unrounded tables over an odd count left every block of the page at 4 mod 8
     ;; (MEASURED by A0 2026-10-24 over kernel c0248a67: classes 0, 6, 7, 8, 10, 11; a WASI fd_filestat_get on boot's
     ;; 4096-B scratch block refused "Pointer not aligned to 8").
     ;; ============================================================

     (wasm/global PAGE_HDR_SIZE        64)
     (wasm/global PAGE_MAGIC           1346455365)   ;; 'PAGE' LE
     (wasm/global PHV2_MAGIC           0)
     ;; A FOREIGN RUN — consecutive regions program_runtime's (mmap/reserve! n) claimed for a window an embedder maps a
     ;; file over (vs/hosts/eve-mmap/NOTES.md). The run's first region starts with FOREIGN_MAGIC 1313296966 ('FRGN' LE)
     ;; and, at +4, the run's region count; the window begins 64 KB in. The region walks below skip a foreign run whole
     ;; and read nothing of it past those 8 bytes: its other region starts are a file's bytes — past the file's end a
     ;; read faults (SIGBUS), and bytes that spelled PAGE_MAGIC and a class would be adopted as a page and allocated
     ;; from. (Literals, not globals: a global here would renumber every global the kernel declares after it.)
     (wasm/global PHV2_PAGE_CID        4)
     (wasm/global PHV2_CLASS_IDX       20)
     (wasm/global PHV2_BLOCK_SIZE      24)
     (wasm/global PHV2_PAGE_SIZE       28)
     (wasm/global PHV2_TOTAL_BLOCKS    32)
     (wasm/global PHV2_BM_OFF          36)
     (wasm/global PHV2_DATA_OFF        40)
     (wasm/global PHV2_OWNER           44)
     (wasm/global PHV2_VERSION         48)
     (wasm/global PHV2_LABEL           52)
     (wasm/global PHV2_RQ_OFF          56)   ;; queue region offset
     (wasm/global PHV2_NEXT_FIT        60)   ;; next-fit word cursor
     ;; Page header versions. 2 is MAIN's layout: page_init wrote RQ_OFF = BM_OFF + bitmap bytes and its callers passed
     ;; DATA_OFF = the same, so RQ_OFF == DATA_OFF and the bytes a queue header would occupy are block 0 (the layout
     ;; the frozen compiler pair's embedded allocator still formats, in the same slab, at run time). 3 is the queue
     ;; layout: DATA_OFF - RQ_OFF holds the return queue (ret_bytes_for: the pending-free bitmap of a bitmap class,
     ;; the descriptor-sized entry queue of class 15). A page of version below PAGE_QUEUE_MIN_VERSION, or one whose
     ;; DATA_OFF - RQ_OFF leaves no room for a queue header and one entry, or whose queue does not validate against its
     ;; layout (page_has_queue), has NO return queue (read_page_rq_off answers 0 — the class-15 meaning it already had):
     ;; a foreign free to it is the atomic bitmap clear, rq_drain answers 0, its owner uses atomic bitmap operations.
     ;; (L03 round 4, the M9c ruling: the only other page without a queue is the one an instance with NO allocator id
     ;; mints — owner 0, nobody exists to drain it. No class and no page size is queue-less.)
     ;; 4 was the descriptor-table spike's (version 3's layout with the descriptor table between the queue
     ;; and the blocks); 5 is this kernel's: the same region carries per-field descriptor COLUMNS instead of
     ;; rows (DATA_OFF - RQ_OFF = the queue's bytes + desc_bytes_for(TOTAL_BLKS); a page with no queue has the
     ;; columns' region right after its bitmap). A page below version 5 has no descriptor columns this code
     ;; reads: tally.vs manages no block of it.
     (wasm/global PAGE_HEADER_VERSION  5)
     (wasm/global PAGE_QUEUE_MIN_VERSION 3)
     (wasm/global PAGE_LEGACY_VERSION  2)

     ;; ============================================================
     ;; RQ2 — per-page return queue (L03 round 4, the operator's M9c ruling).
     ;;
     ;; "How did VSv1 do it? Did not every page have its own allocator? ... I'd think every page needs a full
     ;; allocator because smaller class blobs still need to be globally addressable ... make it work like VSv1."
     ;; (operator, 2026-10-12, about 4:55 PM ET). So EVERY page of every class, at every page size, that an instance
     ;; with an allocator id mints carries a return queue whose capacity is its block count: a foreign free of any
     ;; block of it is always accepted. There is no ATOMIC-ONLY mode of a class or a size and no entry ceiling.
     ;; A block is addressed by (page id, linear index): page = page_of(off), index = (off - page - data_off) /
     ;; block_size, in either direction, in any thread, with no table (VSv1's (pageCID, offset) in the slab's form).
     ;;
     ;; The queue sits inline at the page-relative offset PHV2_RQ_OFF holds. All classes share a 16-byte header:
     ;;   [ 0.. 3]  write     atomic i32, cumulative: pushes accepted (any thread)
     ;;   [ 4.. 7]  read      i32, the owner's / adopter's snapshot of write taken at the start of its last drain
     ;;                       (class 15: cumulative entries drained)
     ;;   [ 8..11]  capacity  i32: a bitmap class = the page's block count; class 15 = its descriptor count
     ;;   [12..15]  flags     i32, 0 (reserved)
     ;; BITMAP CLASSES 0-14: a PENDING-FREE BITMAP, one bit per block (VSv1 grew an entry queue by doubling; a
     ;; queue that grows in a shared wasm slab needs its old block reclaimed while a pusher may still hold its
     ;; address, which needs a per-page quiescence cell the 64-byte page header does not have. Sized to the page's
     ;; block count and in bits it cannot overflow, so nothing grows, swaps or is reclaimed — design §4.3 step 5's
     ;; "proportional to the bitmap"):
     ;;   [16 .. 16+S)        summary: one bit per pending-bitmap WORD, S = ret_summary_bytes(blocks)
     ;;   [16+S .. 16+S+B)    pending bitmap, B = bm_bytes_for(blocks); bit i = block i has a foreign free queued
     ;; ret_push sets the pending bit (atomic OR; an already-set bit is a double free and is refused), ORs the
     ;; summary bit (always: idempotent, and it repairs a pusher that died between its two ORs), then adds 1 to
     ;; write; ret_drain loads write, exchanges the summary and the flagged pending words with 0, clears the
     ;; allocation bit of each pending block still allocated and pushes it to the owner's out-of-band free list, then
     ;; stores that loaded write into read (read = "the pushes this drain's scan is known to cover"; it never
     ;; exceeds write, so write != read never goes false while an accepted push is unseen). The freed block's bytes are never touched.
     ;; CLASS 15: [16 ..) entries[capacity] x i32 block offsets, each ORed with RQ_ENTRY_READY once published
     ;; (rq_push / rq_drain_ex). Its capacity is the descriptor count, which no set of allocated blocks exceeds.
     ;; ============================================================

     (wasm/global RQ2_WRITE_CURSOR    0)
     (wasm/global RQ2_READ_CURSOR     4)
     (wasm/global RQ2_CAPACITY        8)
     (wasm/global RQ2_FLAGS          12)
     ;; alloc_page_info's flags word reads this bit on a page with NO return queue (a pre-layout image page, or the
     ;; page an instance with no allocator id minted): its claims are CAS and its frees atomic clears.
     (wasm/global PAGE_FLAG_NO_QUEUE  1)
     ;; Class-15 entry publish bit: block offsets are < 2^31 (LAST_SOUND_REGION_SLOT), so the sign bit is free to mark
     ;; a published slot.
     (wasm/global RQ_ENTRY_READY -2147483648)  ;; 0x80000000
     ;; The class-15 descriptor ceiling (coalesc_max_descs_for_page clamps to it): the one bound a class-15 queue's
     ;; validation needs.
     (wasm/global C15_MAX_DESC      16384)
     (wasm/global RQ2_HEADER_SIZE    16)
     (wasm/global RQ2_ENTRY_SIZE      4)
     ;; The legacy layout's queue size (alloc_kstat_page_format_legacy formats main's pre-queue layout with it).
     (wasm/global RQ2_INITIAL_SIZE    16400)  ;; 16 + 4096*4

     ;; ============================================================
     ;; Class-15 coalescing.
     ;;
     ;; Sizes > MAX_BLOCK_SIZE (10240 B) don't fit any bitmap class
     ;; and route to class 15. Each class-15 page carries a
     ;; descriptor table where entries track FREE and ALLOCATED
     ;; contiguous regions; on free, adjacent FREE descriptors are
     ;; merged immediately (address-sorted left+right coalesce).
     ;;
     ;; Layout (inside a 1 MB region claimed by alloc_coalesc_page):
     ;;   [0..63]        PHV2 page header (same as bitmap classes,
     ;;                  but bm_off points at the descriptor table
     ;;                  and RQ_OFF is 0 — a class-15 page carries
     ;;                  no inline return queue; frees go through
     ;;                  coalesc_free_in_page instead of
     ;;                  bitmap_free_in_page).
     ;;
     ;;   [64..dt_end]   Descriptor columns (maxDesc × 32 B of columns)
     ;;   [dt_end..]     Data region
     ;;
     ;; Descriptor layout matches eve's (eve/src/eve/deftype_proto/coalesc.cljc DESC_*, vs/src/vs/eve_constants.vs) —
     ;; ONE layout on every class and in eve and vs alike (the operator, 2026-10-22: "I don't want different layouts
     ;; and different impls"; since 2026-10-25 the layout is per-field COLUMNS, not 28-byte rows — see THE COLUMN
     ;; LAYOUT at the DESC_* globals below; a bitmap-class page carries the same fields as its own column set, one
     ;; entry per block — see the page header above). Each field's word lives in its column:
     ;;   STATUS           class 15: 0=FREE 1=ALLOCATED -1=ZEROED_UNUSED. A bitmap class: 0, or
     ;;                              STATUS_PENDING from a foreign free until the owner's drain takes its bit
     ;;   DATA_OFFSET      class 15: byte offset within data region (the GEOM column, +0). A bitmap class: arithmetic, unused
     ;;   DATA_LENGTH      ≡ COUNT: "used by how many" (tally.vs DESC_COUNT) — a u32, 0 unused, all ones
     ;;                              permanent; every class (the kernel never read DATA_LENGTH: it was written 0)
     ;;   BLOCK_CAPACITY   class 15: actual reserved size (≥ requested) (the GEOM column, +4). A bitmap class: the class's block
     ;;                              size, arithmetic — the word is the SIDE row's value (tally.vs DESC_SIDE)
     ;;   LOCK_OWNER       ≡ LOCK + FLAGS: bit 0 the lock (class 15's coalescing: taken by a CAS that sets it,
     ;;                              released by an atomic AND that clears it); bits 1-8 the tally's flags (tally.vs
     ;;                              DESC_FLAGS), every class ("the flags can go in the free word", 2026-10-22)
     ;;   EPOCH            the tally's park epoch (the K3d close): stamped at enqueue, judged at flush, on
     ;;                              every class (in row form class 15 had no park stamp — the column closes it)
     ;;   BIRTH (hi:lo): the WRITE WINDOW clock (WIN_CLOCK_OFF below) when coalesc_alloc_in_page handed
     ;;   the block out — the retire's test of whether a big string a swap! wrote was made inside its
     ;;   window (retire.vs retire_blob_fresh, through alloc_c15_birth_ge). Class 15 only: a bitmap
     ;;   class's birth has no reader, so it is not stamped (no BIRTH column there).
     ;;
     ;; maxDesc is sized from the page: ~1/20th the page for descriptors,
     ;; floor by the 32-byte column total. For a 1 MB page: budget = 52368,
     ;; maxDesc = min(16384, max(16, 52368/32)) = 1636.
     ;; ============================================================

     ;; THE COLUMN LAYOUT (descriptor columns, 2026-10-25): a field id names a COLUMN, not a byte offset in a
     ;; row. desc_addr computes the entry's address from the id: column base = table base + N * (per-entry
     ;; prefix bytes of the columns before it), entry = base + idx * column width + sub-offset. The class-15
     ;; columns, in order: STATUS (4), GEOM (8: DATA_OFFSET at +0, BLOCK_CAPACITY at +4), DATA_LENGTH = the
     ;; COUNT (4), LOCK_OWNER = LOCK + FLAGS (4), BIRTH (8: LO at +0, HI at +4), EPOCH (4) — 32 bytes of
     ;; columns per descriptor. A bitmap-class page carries its own column set (tally.vs: STATUS, COUNT,
     ;; FLAGS, SIDE, EPOCH — 20 bytes per block).
     (wasm/global DESC_STATUS           0)   ;; field id: the STATUS column
     (wasm/global DESC_DATA_OFFSET      1)   ;; field id: the GEOM column, +0
     (wasm/global DESC_BLOCK_CAPACITY   2)   ;; field id: the GEOM column, +4
     (wasm/global DESC_DATA_LENGTH      3)   ;; field id: the COUNT column ("used by how many")
     (wasm/global DESC_LOCK_OWNER       4)   ;; field id: the LOCK + FLAGS column
     (wasm/global DESC_BIRTH_LO         5)   ;; field id: the BIRTH column, +0
     (wasm/global DESC_BIRTH_HI         6)   ;; field id: the BIRTH column, +4
     (wasm/global DESC_EPOCH            7)   ;; field id: the EPOCH column (the tally's park epoch, K3d)
     (wasm/global DESC_COL_BYTES_C15   32)   ;; total column bytes per class-15 descriptor
     (wasm/global DESC_COL_BYTES_BM    20)   ;; total column bytes per bitmap-class block (tally.vs columns)

     ;; THE WRITE WINDOW CLOCK — slab-header cell 53320, an i64 (the eight bytes between the W7DBG
     ;; ring's event counter at 53316 and its first record at 53328, which no module used): +1 each
     ;; time a statement swap! opens its window, before its operands are evaluated; +65536 at each
     ;; store a program makes into a place that outlives the call (program-runtime.wat $store_bump,
     ;; vars.wat vr-set). Every class-15 block is stamped with it when handed out (c15_stamp). Fresh
     ;; memory is zero, so the clock starts at 0; 2^48 stores before it wraps.
     (wasm/global WIN_CLOCK_OFF     53320)
     ;; THE OPEN WINDOWS (scaling-solutions-design.md §4.4, ruled 2026-12-22) — slab-header cell 65472, an i32: how many
     ;; windows are open on every thread. The clock is read only to judge a window, so a store advances it only while
     ;; this count is not 0 (program_runtime.vs $store_bump holds the rule and why it is enough). WIN_OPEN_OFF is read by
     ;; its number there and in vars.vs, as the clock is: those modules name no kernel global.

     (wasm/global STATUS_FREE           0)
     (wasm/global STATUS_ALLOCATED      1)
     (wasm/global STATUS_RETIRED        2)
     (wasm/global STATUS_ZEROED_UNUSED -1)
     (wasm/global LOCK_UNLOCKED         0)
     (wasm/global LOCK_SENTINEL         1)

     ;; Slab header fields (shared layout with eve_constants.vs
     ;; SLAB_HDR_* — reused here for the class-15 page's metadata).
     ;; Kept inside the PHV2 header so we don't need a second
     ;; structure; we overload PHV2_BM_OFF to point at the descriptor
     ;; table and PHV2_DATA_OFF at the data region.

     ;; ============================================================
     ;; W7DBG — kernel alloc-trace ring.
     ;;
     ;; OBSERVATION-ONLY, default-inert. Kernel-internal allocations
     ;; (hamt.vs → alloc_block direct calls) are invisible to a
     ;; host-side allocation ledger, so allocator invariants checked
     ;; there miss them. This ring closes that gap: every alloc/free that
     ;; mutates allocator state appends a 16 B record
     ;; (abs_offset, size, site, seq) to a fixed ring in the header
     ;; band, which the host drains after each kernel export call
     ;; (kernel_runtime.vs, VS_DBG_KRING=1) and merges
     ;; with the VS_DBG_UAF2 ledger.
     ;;
     ;; Same-layout guarantee: the ring lives at fixed header-band
     ;; offsets (53312..65488 — free band above the KW4B_RECS end 53312,
     ;; checked against every (wasm/global …) in the kernel; its
     ;; unused 53320..53327 is the write window clock, WIN_CLOCK_OFF),
     ;; claims no regions, and allocates nothing — enabling it CANNOT
     ;; shift block-reuse landing (observation of a reuse bug only
     ;; counts if the layout is unchanged). Flag off (the
     ;; default — fresh memory is zero) = one i32 load + branch per
     ;; site, no stores, byte-identical memory layout.
     ;;
     ;; Sites: 1 bitmap alloc ok · 2 coalesc alloc ok · 3 bitmap free
     ;; ok · 4 coalesc free ok · 5 claim_region · 6 rq_push accepted ·
     ;; 7 bitmap free REJECTED (bit already clear) · 8 coalesc free
     ;; REJECTED (unknown desc / lock fail / not-allocated).
     ;; ============================================================

     (wasm/global W7DBG_EN   53312)  ;; i32 flag: 0=off (default), 1=on (host-seeded)
     (wasm/global W7DBG_SEQ  53316)  ;; i32 monotonic event counter (atomic slot claim)
     (wasm/global W7DBG_REC0 53328)  ;; ring records base (16 B per record)
     (wasm/global W7DBG_CAP  759)    ;; ring capacity in records (759*16 = 12144 B, ends 65472; the 760th's 16 B: WIN_OPEN below)

     ;; ============================================================
     ;; Thread-ownership state (scaling design §4.3, Phase A+B).
     ;;
     ;; Wasm globals are per instance = per thread (the vec.vs
     ;; VEC_CURRENT_THREAD_ID precedent). Declared after alloc.vs's
     ;; existing globals so no existing global index shifts
     ;; (PHV2_OWNER stays global 19).
     ;;
     ;; N6 (L03 round 4, CLAUDE.md rule 12): a structure whose backing
     ;; store is thread-local — a wasm global is one — carries the
     ;; ThreadUnsafe prefix, so no caller mistakes it for state another
     ;; thread can see. Every per-instance allocator global below is
     ;; named ThreadUnsafe_ALLOC_*: the identity, the 16 current pages,
     ;; the EH1 region's base (the directories and free lists, V07/V08),
     ;; the stats, the tracking counters (V09), the class-15 page and
     ;; cursor, the kstat counters. check-alloc-surface fails an un-prefixed per-instance
     ;; global (`(wasm/global ALLOC_* {:mut ...})`).
     ;; ============================================================

     ;; This instance's allocator thread id, set by the threading host
     ;; via alloc_set_current_thread_id once per worker instance.
     ;; 0 = unset (reads as main, allocator id 1 — see
     ;; alloc_current_thread_id).
     (wasm/global ThreadUnsafe_ALLOC_CURRENT_THREAD_ID {:mut :i32} 0)

     ;; Per-instance current page per class (Phase A). Slot(cls) != 0
     ;; means this instance owns that page (its PHV2_OWNER is this
     ;; instance's allocator id) and allocates from it via the
     ;; owner-only path. The shared header table at CUR_PAGE_OFF is
     ;; still published on every claim (slab-image row 0).
     (wasm/global ThreadUnsafe_ALLOC_MY_PAGE_0 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_MY_PAGE_1 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_MY_PAGE_2 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_MY_PAGE_3 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_MY_PAGE_4 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_MY_PAGE_5 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_MY_PAGE_6 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_MY_PAGE_7 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_MY_PAGE_8 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_MY_PAGE_9 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_MY_PAGE_10 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_MY_PAGE_11 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_MY_PAGE_12 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_MY_PAGE_13 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_MY_PAGE_14 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_MY_PAGE_15 {:mut :i32} 0)

     ;; THE SHARED SCAN'S CURSOR (2026-11-07, docs/vs-cohost/STATUS.md 2:05 PM ET): per class, where scan_pages_for_free
     ;; last found a free block — region index * 4096 + sub-page index — so the next miss on the current page resumes
     ;; there and wraps once, next-fit across regions as PHV2_NEXT_FIT is within a page. MEASURED before: a program on
     ;; the main thread (allocator id 0, the shared path) whose deferred frees had scattered single free bits over every
     ;; region paid a scan from region 0 on EVERY allocation once its current page missed — 3 µs → 5-14 ms a block,
     ;; flat for the rest of the run (the stock-core twin, docs/vs-cohost/perf: OPS rows at forms 80 → 100).
     ;; Per instance, never shared, holds no value: ThreadUnsafe (CLAUDE.md rule 12).
     (wasm/global ThreadUnsafe_ALLOC_SCAN_0 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_SCAN_1 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_SCAN_2 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_SCAN_3 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_SCAN_4 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_SCAN_5 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_SCAN_6 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_SCAN_7 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_SCAN_8 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_SCAN_9 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_SCAN_10 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_SCAN_11 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_SCAN_12 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_SCAN_13 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_SCAN_14 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_SCAN_15 {:mut :i32} 0)

     ;; THE EH1 REGION — this instance's thread-confined allocator bookkeeping (model-migration scope §5 EH1 and §16
     ;; condition 2; P4 V07/V08, P5 V06; Q4 answered EH1 by the capstone, STATUS 2026-10-31 3:03 PM ET). One claimed
     ;; region per allocator instance, rooted ONLY in ThreadUnsafe_ALLOC_EH1 (EH1 rule 1: no header cell, atom or
     ;; descriptor names it), stamped EH1_MAGIC ('EH1T' LE) at +0 and its owner's allocator id at +4. It carries no
     ;; PAGE_MAGIC, so no region walk adopts or allocates from it and W1 never exports it (rule 2) — crypto_stage's region
     ;; and alloc_sized's runs are the precedent; the keystream passes it raw, and it holds page and block OFFSETS only,
     ;; never a value (rule 5). Run-scoped (rule 3): the run that wakes on a slab takes back, in rebuild_owner_state's
     ;; walk, the region its allocator id left (re-stamped, every count re-initialized) and frees any other stamped with
     ;; that id (tombstone EH1_DEAD, then the region free list); alloc_release_thread_pages frees it at thread exit
     ;; (rule 4). Layout: [header 64][16 owned-page directories x EH1_DIR_STRIDE: count, then up to EH1_DIR_CAP page
     ;; offsets in claim order][16 free lists x EH1_FL_STRIDE: count, then up to EH1_FL_CAP freed block offsets, a
     ;; stack — out of band (rule 12): a freed block's bytes are never touched; fl_push on own free of OWNED-PLAIN and
     ;; on every drained entry, fl_pop before the current-page claim][the seal reserve, EH1_SEAL_SIZE: eve.vs's
     ;; per-thread emergency seal work area (V06, eve.vs THE SEAL RESERVE) — scratch every use overwrites before it
     ;; reads, never a value, never published]. A structure's count is its whole live state: an
     ;; entry is written before the count that covers it, so bytes past the count are never read and never cleared
     ;; (rule 12). Before V07/V08 each directory and each free list was a class-14 slab block named by one of 32
     ;; ThreadUnsafe_ALLOC_MY_PAGES_n / ThreadUnsafe_ALLOC_FL_n globals, written in place.
     (wasm/global ThreadUnsafe_ALLOC_EH1 {:mut :i32} 0)
     (wasm/global EH1_MAGIC       1412515909)   ;; 'EH1T' LE
     (wasm/global EH1_DEAD        1479624773)   ;; 'EH1X' LE: freed, never taken back
     (wasm/global EH1_OWNER       4)
     (wasm/global EH1_DIR_OFF     64)
     (wasm/global EH1_DIR_STRIDE  10240)
     (wasm/global EH1_DIR_CAP     2558)
     (wasm/global EH1_FL_OFF      163904)   ;; EH1_DIR_OFF + 16 * EH1_DIR_STRIDE
     (wasm/global EH1_FL_STRIDE   5120)
     (wasm/global EH1_FL_CAP      1279)
     (wasm/global EH1_SEAL_OFF    245824)   ;; EH1_FL_OFF + 16 * EH1_FL_STRIDE
     (wasm/global EH1_SEAL_SIZE   1664)     ;; = eve.vs SEAL_EMERG_SIZE; the region's last byte used is 247,487 < REGION_SIZE
     ;; Per-instance allocator stats (L03 U4, C27). Bumped at the named
     ;; sites; alloc_thread_stats writes [aid, claimed, adopted,
     ;; released, drains, drained, pushes, fallback, walks, c15lock,
     ;; atomic_ops, plain_claims].
     (wasm/global ThreadUnsafe_ALLOC_ST_CLAIMED {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_ST_ADOPTED {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_ST_RELEASED {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_ST_DRAINS {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_ST_DRAINED {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_ST_PUSHES {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_ST_FALLBACK {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_ST_WALKS {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_ST_C15LOCK {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_ST_ATOMIC {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_ST_PLAIN {:mut :i32} 0)
     ;; Per-instance alloc tracking (L03 U4, C28): ThreadUnsafe_ALLOC_TRACK_ON is 1 while armed; the 16 alloc and 16 free
     ;; counters are wasm globals A0..A15 / F0..F15 (model-migration V09, P4: thread-confined bookkeeping lives in this
     ;; instance's globals, run-scoped by construction — never a slab block, nothing to free, nothing a wake inherits).
     (wasm/global ThreadUnsafe_ALLOC_TRACK_ON {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_A0 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_A1 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_A2 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_A3 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_A4 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_A5 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_A6 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_A7 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_A8 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_A9 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_A10 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_A11 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_A12 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_A13 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_A14 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_A15 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_F0 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_F1 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_F2 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_F3 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_F4 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_F5 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_F6 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_F7 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_F8 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_F9 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_F10 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_F11 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_F12 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_F13 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_F14 {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_TRACK_F15 {:mut :i32} 0)
     ;; Owned current coalescing page (L03 U3, C22): the instance's
     ;; class-15 page, or 0.
     (wasm/global ThreadUnsafe_ALLOC_MY_C15_PAGE {:mut :i32} 0)
     ;; Class-15 owned-page scan cursor (L03 U3, C21): reset to 0 by any
     ;; class-15 free on my pages.
     (wasm/global ThreadUnsafe_ALLOC_C15_CURSOR {:mut :i32} 0)
     ;; C21: 1 when a class-15 free (mine, or a foreign one my drain merged) has reset the scan cursor since the last
     ;; owned class-15 allocation: the next one walks my pages from the cursor FIRST, current page included, instead of
     ;; trying the current page's tail first (VSv1 _allocOverflow: the cursor resets to 0 when space was freed, and the
     ;; walk starts there). Per instance, like the cursor: nothing here is slab-resident.
     (wasm/global ThreadUnsafe_ALLOC_C15_REARM {:mut :i32} 0)
     ;; Per-instance allocator counters (read through alloc_kstat_counters; no header cell): pages with no inline queue
     ;; this instance adopted (try_adopt_page won), rq_drain calls that drained at least one entry, rq_drain calls that
     ;; found no queue and answered 0.
     (wasm/global ThreadUnsafe_ALLOC_KSTAT_LEGACY_ADOPTIONS {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_KSTAT_DRAINS {:mut :i32} 0)
     (wasm/global ThreadUnsafe_ALLOC_KSTAT_DRAINS_SKIPPED {:mut :i32} 0)

     ;; O1(c), b1 2026-11-05: every call site tests the same W7DBG_EN cell before it calls, so an unarmed trace costs
     ;; the site one i32 load and no call; the test inside stays, so an unguarded future caller is still safe. Every
     ;; site's arguments are locals, global-gets and arithmetic (no side effect is skipped when unarmed) except fl_pop's,
     ;; whose bitmap_mark_plain is hoisted out of the guard.
     (wasm/defn- w7dbg_trace {:return :none} [off size site]
       (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data)
         (wasm/let [seq :- :i32 (wasm/atomic-rmw-add :i32 (wasm/global-get W7DBG_SEQ) 1)
                 rec :- :i32 (wasm/+ (wasm/global-get W7DBG_REC0)
                                  (wasm/* (wasm/rem-u seq (wasm/global-get W7DBG_CAP)) 16))]
           (wasm/i32-store rec off :memory data)
           (wasm/i32-store (wasm/+ rec 4) size :memory data)
           (wasm/i32-store (wasm/+ rec 8) site :memory data)
           (wasm/i32-store (wasm/+ rec 12) seq :memory data))))

     ;; ============================================================
     ;; size_to_class — byte size → class index (or -1 if too big)
     ;; ============================================================

     (wasm/defn size_to_class [size]
       (wasm/when (wasm/<=u size 4)    (wasm/return 0))
       (wasm/when (wasm/<=u size 8)    (wasm/return 1))
       (wasm/when (wasm/<=u size 16)   (wasm/return 2))
       (wasm/when (wasm/<=u size 32)   (wasm/return 3))
       (wasm/when (wasm/<=u size 64)   (wasm/return 4))
       (wasm/when (wasm/<=u size 128)  (wasm/return 5))
       (wasm/when (wasm/<=u size 288)  (wasm/return 6))
       (wasm/when (wasm/<=u size 576)  (wasm/return 7))
       (wasm/when (wasm/<=u size 832)  (wasm/return 8))
       (wasm/when (wasm/<=u size 1088) (wasm/return 9))
       (wasm/when (wasm/<=u size 1600) (wasm/return 10))
       (wasm/when (wasm/<=u size 2112) (wasm/return 11))
       (wasm/when (wasm/<=u size 3200) (wasm/return 12))
       (wasm/when (wasm/<=u size 4224) (wasm/return 13))
       (wasm/when (wasm/<=u size 10240) (wasm/return 14))
       -1)

     ;; ============================================================
     ;; class_to_block_size — class index → block size in bytes
     ;; ============================================================

     (wasm/defn class_to_block_size [class_idx]
       (wasm/when (wasm/= class_idx 0)  (wasm/return 4))
       (wasm/when (wasm/= class_idx 1)  (wasm/return 8))
       (wasm/when (wasm/= class_idx 2)  (wasm/return 16))
       (wasm/when (wasm/= class_idx 3)  (wasm/return 32))
       (wasm/when (wasm/= class_idx 4)  (wasm/return 64))
       (wasm/when (wasm/= class_idx 5)  (wasm/return 128))
       (wasm/when (wasm/= class_idx 6)  (wasm/return 288))
       (wasm/when (wasm/= class_idx 7)  (wasm/return 576))
       (wasm/when (wasm/= class_idx 8)  (wasm/return 832))
       (wasm/when (wasm/= class_idx 9)  (wasm/return 1088))
       (wasm/when (wasm/= class_idx 10) (wasm/return 1600))
       (wasm/when (wasm/= class_idx 11) (wasm/return 2112))
       (wasm/when (wasm/= class_idx 12) (wasm/return 3200))
       (wasm/when (wasm/= class_idx 13) (wasm/return 4224))
       (wasm/when (wasm/= class_idx 14) (wasm/return 10240))
       -1)

     ;; ============================================================
     ;; Page header readers (all read :memory data)
     ;; ============================================================

     (wasm/defn- read_block_size [page]
       (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_BLOCK_SIZE)) :memory data))

     (wasm/defn- read_total_blocks [page]
       (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_TOTAL_BLOCKS)) :memory data))

     (wasm/defn- read_data_off [page]
       (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_DATA_OFF)) :memory data))

     (wasm/defn- read_bm_off [page]
       (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_BM_OFF)) :memory data))

     (wasm/defn- read_class_idx [page]
       (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_CLASS_IDX)) :memory data))

     ;; ============================================================
     ;; Per-class current-page table access (lives in $data, not
     ;; scratch). 16 × i32 slots at CUR_PAGE_OFF. Atomic-write on set
     ;; so cross-thread readers see a coherent page-offset.
     ;; ============================================================

     ;; U1-K: atomic load/store on the per-class cur_page slot so a
     ;; cross-thread reader always observes a coherent page-offset (the
     ;; header intent at :322). A stale read is a benign hint miss (one
     ;; wasted bitmap_alloc on a full page → scan_pages_for_free), never
     ;; a torn value. Single-thread: atomic-load/store on the same slot
     ;; is byte-identical to the old i32-load/store. Slot 64+class*4 is
     ;; 4-byte aligned (CUR_PAGE_OFF=64), so the i32 atomic is legal.
     ;; (get_cur_page removed: the alloc fast path uses per-instance
     ;; current pages now; the shared table is publish-only. See
     ;; my_cur_page_get / set_cur_page.)

     (wasm/defn- set_cur_page {:return :none} [class_idx page_off]
       (wasm/atomic-store :i32 (wasm/+ (wasm/global-get CUR_PAGE_OFF)
                                 (wasm/* class_idx 4))
                       page_off))

     ;; ============================================================
     ;; max_blocks_for — the shrink loop over an explicit queue-byte
     ;; budget: the largest N with
     ;;   64 + bm_bytes(N) + rq_bytes + desc_bytes_for(N) + N*block_size <= page_size
     ;; (each block brings its descriptor columns; the columns' region rounded to 16, tally.vs).
     ;; Used (rq_bytes 0) only for a page with NO return queue (the id-less shared mint); a queued page is laid out
     ;; by layout_blocks, whose queue bytes depend on N.
     ;; ============================================================
     (wasm/defn- max_blocks_for [block_size page_size rq_bytes]
       (wasm/let [bm_off :- :i32 (wasm/global-get PAGE_HDR_SIZE)
               usable :- :i32 (wasm/- (wasm/- page_size bm_off) rq_bytes)
               max_blocks :- :i32 (wasm/div-u usable (wasm/+ (wasm/+ block_size (wasm/global-get DESC_COL_BYTES_BM)) 1))
               bmb :- :i32 0
               data_off :- :i32 0]
         (wasm/when (wasm/<= max_blocks 0) (wasm/return 0))
         (wasm/set! bmb (bm_bytes_for max_blocks))
         (wasm/set! data_off (wasm/+ (wasm/+ bm_off bmb) rq_bytes))
         (wasm/block done
           (wasm/loop shrink
             (wasm/br-if done (wasm/<=u (wasm/+ (wasm/+ data_off (desc_bytes_for max_blocks)) (wasm/* max_blocks block_size))
                                  page_size))
             (wasm/br-if done (wasm/<= max_blocks 1))
             (wasm/set! max_blocks (wasm/- max_blocks 1))
             (wasm/set! bmb (bm_bytes_for max_blocks))
             (wasm/set! data_off (wasm/+ (wasm/+ bm_off bmb) rq_bytes))
             (wasm/br shrink)))
         max_blocks))

     ;; ============================================================
     ;; The return-queue layout of a bitmap-class page (L03 round 4). For a page of n blocks:
     ;;   ret_summary_bytes(n)  the summary: one bit per pending-bitmap word, 16-aligned
     ;;   ret_pending_off(n)    the pending bitmap's offset from the queue region's start (header + summary)
     ;;   ret_bytes_for(n)      the whole region: header + summary + pending bitmap (bm_bytes_for(n), the allocation
     ;;                         bitmap's own size), a multiple of 16 so data_off — hence every block — stays 16-aligned
     ;;                         (L00's invariant: the string-leaf link reads a leaf at v & 7 == 0); the descriptor
     ;;                         table's region after it is desc_bytes_for(n), a multiple of 16 for the same reason.
     ;; ============================================================
     (wasm/defn- ret_summary_bytes [n]
       (wasm/let [words :- :i32 (wasm/shr-u (wasm/+ n 31) 5)
               sw :- :i32 (wasm/shr-u (wasm/+ words 31) 5)]
         (wasm/bit-and (wasm/+ (wasm/shl sw 2) 15) -16)))

     (wasm/defn- ret_pending_off [n]
       (wasm/+ (wasm/global-get RQ2_HEADER_SIZE) (ret_summary_bytes n)))

     (wasm/defn- ret_bytes_for [n]
       (wasm/+ (ret_pending_off n) (bm_bytes_for n)))

     ;; layout_blocks — the largest N with
     ;;   64 + bm_bytes(N) + ret_bytes_for(N) + desc_bytes_for(N) + N*block_size <= page_size
     ;; (each block brings its descriptor columns; the columns' region rounded to 16, tally.vs).
     ;; The seed is an upper bound (two bits of bookkeeping per block, 96 bytes of fixed header, queue header and
     ;; summary), so the shrink loop only ever decreases it to the answer (the left side is nondecreasing in N); a few
     ;; steps at most (the 16-byte roundings).
     (wasm/defn- layout_blocks [block_size page_size]
       (wasm/let [n :- :i32 (wasm/div-u (wasm/* (wasm/- page_size 96) 8)
                                  (wasm/+ (wasm/* (wasm/+ block_size (wasm/global-get DESC_COL_BYTES_BM)) 8) 2))]
         (wasm/when (wasm/<= n 0) (wasm/return 0))
         (wasm/block done
           (wasm/loop shrink
             (wasm/br-if done
               (wasm/<=u (wasm/+ (wasm/+ (wasm/+ (wasm/global-get PAGE_HDR_SIZE) (bm_bytes_for n))
                                         (wasm/+ (ret_bytes_for n) (desc_bytes_for n)))
                                 (wasm/* n block_size))
                         page_size))
             (wasm/br-if done (wasm/<= n 1))
             (wasm/set! n (wasm/- n 1))
             (wasm/br shrink)))
         n))

     ;; ============================================================
     ;; compute_page_layout — given block_size + page_size, return
     ;; (total_blocks, bm_off, data_off) packed into the caller's
     ;; out_* locals via a shared-layout helper. Since WASM MVP
     ;; returns one value, we return total_blocks and the caller
     ;; recomputes bm_off / data_off from the size.
     ;;
     ;; Layout:
     ;;   [0..63]       page header v2
     ;;   [64..bm_end]  bitmap (1 bit per block, rounded up to 16 B)
     ;;   [data_off..]  block region
     ;; ============================================================

     (wasm/defn- bm_bytes_for [total_blocks]
       ;; (total_blocks + 7) / 8, rounded up to 16 B alignment.
       ;; Mask 0xFFFFFFF0 encoded as signed i32 (-16) so a portable
       ;; reader doesn't have to widen past 2^31.
       (wasm/let [raw :- :i32 (wasm/shr-u (wasm/+ total_blocks 7) 3)]
         (wasm/bit-and (wasm/+ raw 15) -16)))

     ;; ============================================================
     ;; claim_region — atomic bump of the region counter. Returns the
     ;; absolute offset of a freshly-claimed 1 MB region. Grows
     ;; $data via memory.grow as needed. Multi-thread safe via
     ;; atomic-rmw-add.
     ;;
     ;; RETURNS -1 WHEN THE MEMORY CEILING IS REACHED (memory.grow
     ;; answers -1) AND when the slot would cross the signed-i32 offset
     ;; cliff (slot > LAST_SOUND_REGION_SLOT — see the global's
     ;; note). It must NOT trap: every caller in the tree is
     ;; written against a negative sentinel — `Slab._allocInClass`
     ;; checks `off < 0` and raises OutOfBlocksError, `vec_conj_off`
     ;; does `(wasm/when (wasm/< slot 0) (wasm/return slot))`, and each of the
     ;; three in-module callers below propagates its own documented
     ;; failure code. A `(wasm/unreachable)` here would amputate all of
     ;; that and surface as a bare `RuntimeError: unreachable` with no
     ;; attribution.
     ;;
     ;; DIAGNOSABILITY ONLY — this changes no green path, and on its
     ;; own it converts `unreachable` into `OutOfBlocksError` without
     ;; making an exhausted compile succeed; running out is a matter of
     ;; allocation VOLUME, not of this function.
     ;; ============================================================

          ;; regions a walk may visit. claim_region refuses every slot past
     ;; LAST_SOUND_REGION_SLOT but leaves the counter bumped (monotonic
     ;; reserve), so under sustained allocation pressure after exhaustion the
     ;; raw counter grows without bound and a walk keyed on it wraps its i32
     ;; page arithmetic (F12, 2026-10-16: scan_pages_for_free trapped at a
     ;; wrapped page address ~2k refused claims past exhaustion). Regions past
     ;; the sound slot can never exist -- no walk loses anything by stopping
     ;; there, and every walk's addresses stay inside the sound frontier.
     (wasm/defn- region_ctr_sound []
       (wasm/let [ctr :- :i32 (wasm/atomic-load :i32 (wasm/global-get REGION_CTR_OFF))]
         (wasm/if (wasm/>u ctr (wasm/+ (wasm/global-get LAST_SOUND_REGION_SLOT) 1))
           (wasm/+ (wasm/global-get LAST_SOUND_REGION_SLOT) 1)
           ctr)))

     (wasm/defn claim_region []
       (wasm/let [slot :- :i32 (wasm/atomic-rmw-add :i32
                              (wasm/global-get REGION_CTR_OFF) 1)
               offset :- :i32 (wasm/+ (wasm/global-get HEADER_SIZE)
                                   (wasm/* slot (wasm/global-get REGION_SIZE)))
               needed_pages :- :i32 (wasm/div-u
                                      (wasm/+ offset (wasm/global-get REGION_SIZE))
                                      (wasm/global-get WASM_PAGE_SIZE))
               cur_pages :- :i32 (wasm/memory-size)]
         ;; The i32 offset cliff. A slot past LAST_SOUND_REGION_SLOT
         ;; would mint offsets >= 2^31 (negative as i32) — refuse it with
         ;; the same sentinel the ceiling uses, before touching memory.
         ;; The counter stays bumped (monotonic reserve); every later
         ;; claim refuses the same way, so exhaustion is deterministic.
         (wasm/when (wasm/>u slot (wasm/global-get LAST_SOUND_REGION_SLOT))
           (wasm/return -1))
         (wasm/when (wasm/<u cur_pages needed_pages)
           (wasm/when (wasm/= (wasm/memory-grow (wasm/- needed_pages cur_pages))
                        -1)
             (wasm/return -1)))
         (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data) (w7dbg_trace offset (wasm/global-get REGION_SIZE) 5))
         offset))

     ;; claim_regions(k) — k CONSECUTIVE regions in ONE atomic add of k (perf-1brc-stream, 2026-10-25): the run a
     ;; large block (program_runtime.vs $alloc_sized past 983,040 B) or a window ($mm_reserve) spans, claimed whole, so
     ;; no other thread's claim can land inside it. Before, the run was claim_region k times, and a claim another thread
     ;; made in between broke it — $alloc_sized trapped (`unreachable`), $mm_reserve answered nil: MEASURED, two workers
     ;; slurping 68 MB files at once trapped every run (bench_files.vs 2w/4w, perf-1brc-revive §7), and every window had
     ;; to be reserved on main before a future existed. Answers the first region's offset; -1 at the memory ceiling or
     ;; when the run would pass the sound slot, the counter staying bumped (monotonic reserve, as claim_region). The
     ;; trace records the run as one event of k regions (site 5, claim_region's). Every region of the run is entered as
     ;; holding no page (THE REGIONS THAT HOLD NO PAGE, NO_PAGE_OFF) before the caller has its address; claim_region's one
     ;; region is not: it is claimed to become a page.
     (wasm/defn claim_regions [k]
       (wasm/let [slot :- :i32 (wasm/atomic-rmw-add :i32
                              (wasm/global-get REGION_CTR_OFF) k)
               offset :- :i32 (wasm/+ (wasm/global-get HEADER_SIZE)
                                   (wasm/* slot (wasm/global-get REGION_SIZE)))
               needed_pages :- :i32 (wasm/div-u
                                      (wasm/+ offset (wasm/* k (wasm/global-get REGION_SIZE)))
                                      (wasm/global-get WASM_PAGE_SIZE))
               cur_pages :- :i32 (wasm/memory-size)]
         (wasm/when (wasm/>u (wasm/+ slot (wasm/- k 1)) (wasm/global-get LAST_SOUND_REGION_SLOT))
           (wasm/return -1))
         (wasm/when (wasm/<u cur_pages needed_pages)
           (wasm/when (wasm/= (wasm/memory-grow (wasm/- needed_pages cur_pages))
                        -1)
             (wasm/return -1)))
         (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data) (w7dbg_trace offset (wasm/* k (wasm/global-get REGION_SIZE)) 5))
         (_no_page_mark slot k)
         (wasm/atomic-store :i32 (wasm/global-get NO_PAGE_ANY_OFF) 1)
         (wasm/atomic-fence)
         offset))

     ;; _no_page_mark(slot, n) — the n regions from region slot `slot` on are entered as holding no page: one atomic OR a
     ;; region, no lock; the caller fences before the run's first byte (a reader that sees such a byte sees the bit)
     (wasm/defn- _no_page_mark {:return :none :raw-memory true} [slot n]
       (wasm/let [end :- :i32 (wasm/+ slot n)]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u slot end))
             (wasm/drop (wasm/atomic-rmw-or :i32 (wasm/+ (wasm/global-get NO_PAGE_OFF) (wasm/shl (wasm/shr-u slot 5) 2))
                                            (wasm/shl 1 (wasm/bit-and slot 31))))
             (wasm/set! slot (wasm/+ slot 1))
             (wasm/br l)))))

     ;; region_no_page_p(base) → 1 iff the region at region base `base` is entered as holding no page. For a walk over the
     ;; claimed regions, whose bases are region bases below the counter: nothing else is checked, no byte of it is read.
     (wasm/defn- region_no_page_p {:raw-memory true} [base]
       (wasm/let [k :- :i32 (wasm/shr-u (wasm/- base (wasm/global-get HEADER_SIZE)) 20)]
         (wasm/bit-and (wasm/shr-u (wasm/atomic-load :i32 (wasm/+ (wasm/global-get NO_PAGE_OFF) (wasm/shl (wasm/shr-u k 5) 2)))
                                   (wasm/bit-and k 31))
                       1)))

     ;; region_head(base) → the first word of the region at region base `base` (PAGE_MAGIC, EH1_MAGIC, a foreign run's
     ;; marker, or 0: fresh memory), and 0 for a region entered as holding no page: what a walk by region index reads
     ;; instead of the word. Asked twice: before the load, since a window's byte may lie past its file's end; after it,
     ;; since the run may have been claimed, entered and written between the two — the word is then the owner's byte, and
     ;; the entry made before it is seen here.
     (wasm/defn region_head {:raw-memory true} [base]
       (wasm/let [m :- :i32 0]
         (wasm/when (region_no_page_p base) (wasm/return 0))
         (wasm/set! m (wasm/atomic-load :i32 (wasm/+ base (wasm/global-get PHV2_MAGIC))))
         (wasm/when (region_no_page_p base) (wasm/return 0))
         m))

     ;; claim_low(k) — k CONSECUTIVE regions for BOOKKEEPING: from THE LOW REGIONS (LOW_TOP_OFF above) while k are free,
     ;; else claim_regions(k), whose answers it shares (the first region's offset; -1 at the ceiling). For a region the
     ;; kernel keeps its own tables in or an embedder maps a window over, never for a page, a block or a data stack
     ;; (LOW_END's note).
     ;; One CAS lowers T by k and the run is regions T-k .. T-1, so two threads never get one region; T only falls: a low
     ;; region is never given back (eh1_free), so each is claimed once and is still the zero memory the program started
     ;; with, as claim_region's is. The memory covers them: the data above them is there from the start. Each is entered as
     ;; holding no page (NO_PAGE_OFF) first; NO_PAGE_ANY_OFF is left alone, since no value lies in one (crypto_stage, whose
     ;; region takes a program's bytes, sets it).
     (wasm/defn claim_low [k]
       (wasm/let [t :- :i32 (wasm/atomic-load :i32 (wasm/global-get LOW_TOP_OFF))
               w :- :i32 0]
         (wasm/block none
           (wasm/loop again
             (wasm/br-if none (wasm/bit-or (wasm/<=u t k) (wasm/>u t 16)))
             (wasm/set! w (wasm/atomic-rmw-cas :i32 (wasm/global-get LOW_TOP_OFF) t (wasm/- t k)))
             (wasm/when (wasm/= w t)
               (wasm/set! w (wasm/+ (wasm/global-get HEADER_SIZE) (wasm/* (wasm/- t k) (wasm/global-get REGION_SIZE))))
               (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data) (w7dbg_trace w (wasm/* k (wasm/global-get REGION_SIZE)) 5))
               (_no_page_mark (wasm/- t k) k)
               (wasm/atomic-fence)
               (wasm/return w))
             (wasm/set! t w)
             (wasm/br again)))
         (claim_regions k)))

     ;; ============================================================
     ;; THE REGION FREE LIST (L14 unit 7 — the working-set bound of plan C9 / C16 / C17; the coordinator's ruling of
     ;; 2026-10-13: "a logical bound that REUSES evicted regions holds total memory near 64 regions + working set").
     ;; claim_region is a bump allocator: a region it hands out is never handed out again, so a slab that adopts pages from
     ;; a tier (a browser page, a Durable Object, run 2 reading run 1) claims one region per adoption for ever. A region
     ;; the page table EVICTS (eve.vs eve_region_release: an adopted page this slab's allocator never owned) comes here,
     ;; and claim_region_reuse hands it out again before the bump moves — but only once no reader can still see it:
     ;;   THE GATE is retire.vs's, not a second one. Each entry carries the epoch its eviction was stamped with (the
     ;;   post-increment epoch, as retire_tree_diff stamps a retired block); an entry is reusable when
     ;;   min_safe - stamp >= 2, where min_safe is retire_min_safe_epoch (the lowest epoch a reader still pins) — the
     ;;   2-epoch margin retire_sweep frees blocks under (RE-M8: a reader pinning between the scan and the reuse). The
     ;;   caller passes min_safe (this file stays free of retire.vs: the standalone collators aes / enc / ks splice it
     ;;   alone). A reader pinned on an epoch that could see the region keeps it out of every claim until it unpins.
     ;; Rule 12 (CLAUDE.md), applied verbatim: OUT OF BAND — the entries live in a region of their own (REGION_FL_OFF 176,
     ;; header-map.vs: 0 none, 1 being made, else its base), never threaded through a freed region; NEVER ZEROED — a reused
     ;; region comes back with every byte its last page left, and its new page's builder (eve_page_adopt_b64's decode)
     ;; overwrites what it uses; ADOPT-THEN-DRAIN — a push only appends, a claim only takes an entry whose gate is clear.
     ;; Layout: +0 count (bits 0-30) and THE LOCK (bit 31; taken by CAS, released by the atomic store of the new count, the
     ;; retired list's protocol) · +4 pushes · +8 reuses · +12 refused (a push that found no list, a full list or a lock it
     ;; could not take: the region stays claimed — leak over reuse) · entries from +16, [base:i32][stamp:i32], at most
     ;; RFL_CAP (one per region slot: a slab never has more regions). Every header word is written before the base is
     ;; published; an entry is written before the count that makes it readable.
     ;; ============================================================
     (wasm/global REGION_FL_OFF   176)
     (wasm/global RFL_HDR          16)
     (wasm/global RFL_CAP        2047)
     (wasm/global RFL_SPIN   16777216)
     (wasm/global RFL_BUSY   -2147483648)
     (wasm/global RFL_LOW31   2147483647)
     ;; THE HOLD COUNTS (L04 MF1, the operator ruling of 2026-10-13 late evening ET and the coordinator's decision of
     ;; 2026-10-14 under it): a region backing a value a form HOLDS (eve.vs eve_region_bind, taken by the compiled form's r.h at
     ;; the value's binding; retire.vs's ledger hold for a stored value and for what a stored closure or a stored collection REACHES; eve_region_bind again for a closure's captures, one count each) may be evicted — residency is the working-set bound's — but never REUSED while held:
     ;; claim_region_reuse skips an entry whose region's count is non-zero. The counts live in the list's own region,
     ;; RFL_HOLDS bytes past its base, one i32 per region slot (0..LAST_SOUND_REGION_SLOT, 2,047 words), then three
     ;; counters (RFL_HSTAT: regions held now · holds taken · holds released). Out of band (rule 12): nothing is written
     ;; into a held region; every word is written by _rfl_root before the list is published. Indexed by REGION, not by the
     ;; page-table entry: a reload takes a stale entry over with a new base, and the region still held keeps its count.
     (wasm/global RFL_HOLDS      65536)
     (wasm/global RFL_HSTAT      73728)
     ;; THE FOREIGN-REGION RECORD (ExtCID v3 Phase B, B0's build, K1 + K4; in the slab's header beside THE REGIONS THAT HOLD
     ;; NO PAGE since 2026-12-26): one bit per region slot in both maps, set for every region of a FOREIGN RUN — each region
     ;; (mmap/reserve! n) claims for a window an embedder maps a file over (program_runtime.vs mm_reserve), and the one
     ;; region eve.vs _pt_refuse marks — and cleared when claim_region_reuse hands a region out again or the page table takes
     ;; the region as an adopted page (region_foreign_clear: vs.tier's window-tier registers page files mapped over a run's
     ;; slots). The run's in-band marker ('FRGN' + count) sits in its FIRST region only, so a reader holding an arbitrary
     ;; offset or a region index cannot tell an interior region without loading its first word, and past a mapped file's
     ;; end that load is a SIGBUS
     ;; (K1: tier/page-ids over a .root window; K4: eve_slot_resolve over a writer's offset inside .slab0's window).
     ;; region_in_foreign_run answers from these bits alone. Out of band (rule 12): nothing is written into a foreign
     ;; region. A bitmap, not a run table: a test is one atomic load on eve_slot_resolve's path, and a mark or a clear is
     ;; one atomic OR / AND with no lock.

     ;; _rfl_root(create) → the list's region base, or 0 (none yet and !create; claim_region failed; a maker that died)
     (wasm/defn- _rfl_root [create]
       (wasm/let [t :- :i32 0
               r :- :i32 0
               w :- :i32 0]
         (wasm/block done
           (wasm/loop spin
             (wasm/set! t (wasm/atomic-load :i32 (wasm/global-get REGION_FL_OFF)))
             (wasm/br-if done (wasm/>u t 1))
             (wasm/when (wasm/zero? create) (wasm/return 0))
             (wasm/set! w (wasm/+ w 1))
             (wasm/when (wasm/>u w (wasm/global-get RFL_SPIN)) (wasm/return 0))
             (wasm/when (wasm/zero? t)
               (wasm/when (wasm/zero? (wasm/atomic-rmw-cas :i32 (wasm/global-get REGION_FL_OFF) 0 1))
                 (wasm/set! r (claim_low 1))
                 (wasm/when (wasm/< r 0)
                   (wasm/atomic-store :i32 (wasm/global-get REGION_FL_OFF) 0)
                   (wasm/return 0))
                 (wasm/i32-store r 0 :memory data)
                 (wasm/i32-store (wasm/+ r 4) 0 :memory data)
                 (wasm/i32-store (wasm/+ r 8) 0 :memory data)
                 (wasm/i32-store (wasm/+ r 12) 0 :memory data)
                 ;; the hold counts and their three counters: every live word written before the base is published
                 (wasm/set! w 0)
                 (wasm/block hz
                   (wasm/loop hl
                     (wasm/br-if hz (wasm/>u w (wasm/global-get LAST_SOUND_REGION_SLOT)))
                     (wasm/i32-store (wasm/+ r (wasm/+ (wasm/global-get RFL_HOLDS) (wasm/shl w 2))) 0 :memory data)
                     (wasm/set! w (wasm/+ w 1))
                     (wasm/br hl)))
                 (wasm/i32-store (wasm/+ r (wasm/global-get RFL_HSTAT)) 0 :memory data)
                 (wasm/i32-store (wasm/+ r (wasm/+ (wasm/global-get RFL_HSTAT) 4)) 0 :memory data)
                 (wasm/i32-store (wasm/+ r (wasm/+ (wasm/global-get RFL_HSTAT) 8)) 0 :memory data)
                 (wasm/atomic-store :i32 (wasm/global-get REGION_FL_OFF) r)
                 (wasm/return r)))
             (wasm/br spin)))
         t))

     ;; _rfl_lock(r) → the count, the lock taken; -1 when it could not be taken in RFL_SPIN tries
     (wasm/defn- _rfl_lock [r]
       (wasm/let [n :- :i32 0
               tries :- :i32 0]
         (wasm/block busy
           (wasm/loop again
             (wasm/set! n (wasm/atomic-load :i32 r))
             (wasm/when (wasm/>= n 0)
               (wasm/when (wasm/= (wasm/atomic-rmw-cas :i32 r n (wasm/bit-or n (wasm/global-get RFL_BUSY))) n)
                 (wasm/return n)))
             (wasm/set! tries (wasm/+ tries 1))
             (wasm/br-if busy (wasm/>=u tries (wasm/global-get RFL_SPIN)))
             (wasm/br again)))
         -1))

     ;; region_free_push(base, stamp) → 1 the region is on the list (reusable once min_safe - stamp >= 2) · 0 it stays
     ;; claimed (not a region base; no list; a full list; the lock not taken) — counted as refused. Nothing in the region
     ;; is read or written.
     (wasm/defn region_free_push [base stamp]
       (wasm/let [r :- :i32 0
               n :- :i32 0
               e :- :i32 0]
         (wasm/when (wasm/<u base (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         (wasm/when (wasm/bit-and (wasm/- base (wasm/global-get HEADER_SIZE)) (wasm/- (wasm/global-get REGION_SIZE) 1))
           (wasm/return 0))
         (wasm/set! r (_rfl_root 1))
         (wasm/when (wasm/zero? r) (wasm/return 0))
         (wasm/set! n (_rfl_lock r))
         (wasm/when (wasm/< n 0)
           (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ r 12) 1))
           (wasm/return 0))
         (wasm/when (wasm/>=u n (wasm/global-get RFL_CAP))
           (wasm/atomic-store :i32 r n)
           (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ r 12) 1))
           (wasm/return 0))
         (wasm/set! e (wasm/+ r (wasm/+ (wasm/global-get RFL_HDR) (wasm/shl n 3))))
         (wasm/i32-store e base :memory data)
         (wasm/i32-store (wasm/+ e 4) stamp :memory data)
         (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ r 4) 1))
         (wasm/atomic-store :i32 r (wasm/+ n 1))
         1))

     ;; region_free_len() → the entries on the list now (0 with no list): a claimer asks retire_min_safe_epoch only when
     ;; there is something to gate
     (wasm/defn region_free_len []
       (wasm/let [r :- :i32 (_rfl_root 0)]
         (wasm/when (wasm/zero? r) (wasm/return 0))
         (wasm/bit-and (wasm/atomic-load :i32 r) (wasm/global-get RFL_LOW31))))

     ;; claim_region_reuse(min_safe) → the OLDEST region on the list whose stamp is 2+ epochs behind min_safe (the caller's
     ;; retire_min_safe_epoch) AND that no form holds (region_held: L04 MF1 — the transition that would replace a held
     ;; value's bytes does not happen; it waits for the holder's release), taken off it; else claim_region's bump (-1 at the ceiling, as claim_region). The list keeps
     ;; its order (the entries after the one taken move down one). The region comes back as its last page left it.
     (wasm/defn claim_region_reuse [min_safe]
       (wasm/let [r :- :i32 (_rfl_root 0)
               n :- :i32 0
               i :- :i32 0
               j :- :i32 0
               e :- :i32 0
               b :- :i32 0]
         (wasm/when (wasm/zero? r) (wasm/return (claim_region)))
         (wasm/when (wasm/zero? (wasm/bit-and (wasm/atomic-load :i32 r) (wasm/global-get RFL_LOW31)))
           (wasm/return (claim_region)))
         (wasm/set! n (_rfl_lock r))
         (wasm/when (wasm/< n 0) (wasm/return (claim_region)))
         (wasm/block found
           (wasm/loop scan
             (wasm/when (wasm/>=u i n)
               (wasm/atomic-store :i32 r n)
               (wasm/return (claim_region)))
             (wasm/set! e (wasm/+ r (wasm/+ (wasm/global-get RFL_HDR) (wasm/shl i 3))))
             ;; the epoch gate, then the hold: a region a form holds stays on the list (claimable after its last release)
             (wasm/when (wasm/>= (wasm/- min_safe (wasm/i32-load (wasm/+ e 4) :memory data)) 2)
               (wasm/br-if found (wasm/zero? (_rfl_hold_word r (wasm/i32-load e :memory data)))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br scan)))
         (wasm/set! b (wasm/i32-load e :memory data))
         ;; the region leaves the list as whatever its next owner makes it: a region _pt_refuse recorded foreign is
         ;; foreign no more (THE FOREIGN-REGION RECORD; a reserve!'s run never comes to this list)
         (region_foreign_clear b)
         (wasm/set! j (wasm/+ i 1))
         (wasm/block shifted
           (wasm/loop shift
             (wasm/br-if shifted (wasm/>=u j n))
             (wasm/set! e (wasm/+ r (wasm/+ (wasm/global-get RFL_HDR) (wasm/shl j 3))))
             (wasm/i64-store (wasm/- e 8) (wasm/i64-load e :memory data) :memory data)
             (wasm/set! j (wasm/+ j 1))
             (wasm/br shift)))
         (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ r 8) 1))
         (wasm/atomic-store :i32 r (wasm/- n 1))
         b))

     ;; region_free_stats(out) — four i32 at out, every one written: entries on the list · pushes · reuses · refused
     (wasm/defn region_free_stats {:return :none} [out]
       (wasm/let [r :- :i32 (_rfl_root 0)]
         (wasm/i32-store out (wasm/if r (wasm/bit-and (wasm/atomic-load :i32 r) (wasm/global-get RFL_LOW31)) 0) :memory data)
         (wasm/i32-store (wasm/+ out 4) (wasm/if r (wasm/atomic-load :i32 (wasm/+ r 4)) 0) :memory data)
         (wasm/i32-store (wasm/+ out 8) (wasm/if r (wasm/atomic-load :i32 (wasm/+ r 8)) 0) :memory data)
         (wasm/i32-store (wasm/+ out 12) (wasm/if r (wasm/atomic-load :i32 (wasm/+ r 12)) 0) :memory data)))

     ;; _rfl_slot(base) → the region slot of a region base (0..LAST_SOUND_REGION_SLOT), or -1 when base is not one
     (wasm/defn- _rfl_slot [base]
       (wasm/let [k :- :i32 0]
         (wasm/when (wasm/<u base (wasm/global-get HEADER_SIZE)) (wasm/return -1))
         (wasm/when (wasm/bit-and (wasm/- base (wasm/global-get HEADER_SIZE)) (wasm/- (wasm/global-get REGION_SIZE) 1))
           (wasm/return -1))
         (wasm/set! k (wasm/shr-u (wasm/- base (wasm/global-get HEADER_SIZE)) (wasm/i32-ctz (wasm/global-get REGION_SIZE))))
         (wasm/when (wasm/>u k (wasm/global-get LAST_SOUND_REGION_SLOT)) (wasm/return -1))
         k))

     ;; region_foreign_mark(base, n) → 1 when each of the n regions from the region base `base` is recorded foreign (THE
     ;; FOREIGN-REGION RECORD above), 0 when nothing is recorded: base not a region base, n below 1, or a run past
     ;; LAST_SOUND_REGION_SLOT. The writers:
     ;; program_runtime.vs mm_reserve for every region of the run it claims (a 0 here and reserve! answers nil: no window is
     ;; handed out, so none is mapped), eve.vs _pt_refuse for its one region. Nothing in the regions is read or written.
     (wasm/defn region_foreign_mark [base n]
       (wasm/let [k :- :i32 (_rfl_slot base)
               i :- :i32 0
               j :- :i32 0]
         (wasm/when (wasm/< k 0) (wasm/return 0))
         (wasm/when (wasm/< n 1) (wasm/return 0))
         (wasm/when (wasm/>u n (wasm/- (wasm/+ (wasm/global-get LAST_SOUND_REGION_SLOT) 1) k)) (wasm/return 0))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i n))
             (wasm/set! j (wasm/+ k i))
             (wasm/drop (wasm/atomic-rmw-or :i32 (wasm/+ (wasm/global-get WINDOW_OFF) (wasm/shl (wasm/shr-u j 5) 2))
                                            (wasm/shl 1 (wasm/bit-and j 31))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (_no_page_mark k n)
         (wasm/atomic-store :i32 (wasm/global-get NO_PAGE_ANY_OFF) 1)
         1))

     ;; region_in_foreign_run(off) → 1 iff the region slab offset off lies in is entered as holding no page — a foreign
     ;; run's, a large block's or a table's — else 0 (below the slab header, past the sound slots, no run a value or a
     ;; program's bytes lie in yet: NO_PAGE_ANY_OFF). The record ONLY: no byte of the region is read, so it is the
     ;; test every reader asks before a load at a region base it took from an arbitrary offset or a region index (eve.vs
     ;; eve_slot_check, eve_slot_resolve, eve_slot_resolve_held, _pt_in_adopted, _bp_gen; region_foreign_p and
     ;; alloc_kstat_page_extent here; tally.vs tl_desc; ks.vs ks_class; program_runtime.vs pm_cid_at, $vnth_fast, $slot_fast).
     ;; A region it names holds no page of this slab: its reader answers "not local / not a page", and resolution goes on to
     ;; the page table and the fault as for any non-local CID. (A walk by region index asks region_head.)
     (wasm/defn region_in_foreign_run {:raw-memory true} [off]
       (wasm/let [k :- :i32 0]
         (wasm/when (wasm/zero? (wasm/atomic-load :i32 (wasm/global-get NO_PAGE_ANY_OFF))) (wasm/return 0))
         (wasm/when (wasm/<u off (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         (wasm/set! k (wasm/shr-u (wasm/- off (wasm/global-get HEADER_SIZE)) 20))
         (wasm/when (wasm/>u k (wasm/global-get LAST_SOUND_REGION_SLOT)) (wasm/return 0))
         (wasm/bit-and (wasm/shr-u (wasm/atomic-load :i32 (wasm/+ (wasm/global-get NO_PAGE_OFF) (wasm/shl (wasm/shr-u k 5) 2)))
                                   (wasm/bit-and k 31))
                       1)))

     ;; region_window_p(off) → 1 iff off lies in a foreign run (the record's second map): what the mmap atomics are held to
     ;; (program_runtime.vs $mm_aa, eve_core.vs ec_mm_aa). A large block's region answers 0: its bytes are a value's.
     (wasm/defn region_window_p {:raw-memory true} [off]
       (wasm/let [k :- :i32 0]
         (wasm/when (wasm/<u off (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         (wasm/set! k (wasm/shr-u (wasm/- off (wasm/global-get HEADER_SIZE)) 20))
         (wasm/when (wasm/>u k (wasm/global-get LAST_SOUND_REGION_SLOT)) (wasm/return 0))
         (wasm/bit-and (wasm/shr-u (wasm/atomic-load :i32 (wasm/+ (wasm/global-get WINDOW_OFF) (wasm/shl (wasm/shr-u k 5) 2)))
                                   (wasm/bit-and k 31))
                       1)))

     ;; region_foreign_clear(base) — region base's bit cleared in both maps (nothing when base is not a region base):
     ;; claim_region_reuse hands the region out again, eh1_base takes a low region its walk must find, or the page table
     ;; takes base as an ADOPTED page (eve.vs _pt_own_region, both eve_page_register paths). A reserve! run is not only a data window: vs.tier's
     ;; window-tier (vs.mmap page-window!, C12) maps page files over the run's slots and pm_serve registers each slot as the
     ;; page it now holds — from then on the region is a page every reader may load (the file is mapped whole over it), and
     ;; _pt_in_adopted, rt-page-cid-at and the rest must answer for it as for any adopted page.
     (wasm/defn region_foreign_clear {:return :none} [base]
       (wasm/let [k :- :i32 (_rfl_slot base)
               w :- :i32 0
               m :- :i32 0]
         (wasm/when (wasm/< k 0) (wasm/return))
         (wasm/set! w (wasm/shl (wasm/shr-u k 5) 2))
         (wasm/set! m (wasm/bit-xor (wasm/shl 1 (wasm/bit-and k 31)) -1))
         (wasm/drop (wasm/atomic-rmw-and :i32 (wasm/+ (wasm/global-get WINDOW_OFF) w) m))
         (wasm/drop (wasm/atomic-rmw-and :i32 (wasm/+ (wasm/global-get NO_PAGE_OFF) w) m))))

     ;; _rfl_hold_word(r, base) → the hold count of region base on list region r (0 when base is not a region base)
     (wasm/defn- _rfl_hold_word [r base]
       (wasm/let [k :- :i32 (_rfl_slot base)]
         (wasm/when (wasm/< k 0) (wasm/return 0))
         (wasm/atomic-load :i32 (wasm/+ r (wasm/+ (wasm/global-get RFL_HOLDS) (wasm/shl k 2))))))

     ;; region_hold_add(base, delta) → the region's hold count after adding delta (+1 a hold taken, -1 one released), or
     ;; -1 when base is not a region base or no list exists and none could be made (the hold is then NOT taken: the caller
     ;; answers "not held"). A release never takes a count below 0 (an unpaired release is a no-op, as retire_end_read's).
     ;; The counters: regions held now (a count 0 -> 1 / 1 -> 0) · holds taken · holds released.
     (wasm/defn region_hold_add [base delta]
       (wasm/let [r :- :i32 0
               k :- :i32 (_rfl_slot base)
               c :- :i32 0
               o :- :i32 0]
         (wasm/when (wasm/< k 0) (wasm/return -1))
         (wasm/set! r (_rfl_root (wasm/> delta 0)))
         (wasm/when (wasm/zero? r) (wasm/return -1))
         (wasm/set! c (wasm/+ r (wasm/+ (wasm/global-get RFL_HOLDS) (wasm/shl k 2))))
         (wasm/when (wasm/> delta 0)
           (wasm/set! o (wasm/atomic-rmw-add :i32 c 1))
           (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ r (wasm/+ (wasm/global-get RFL_HSTAT) 4)) 1))
           (wasm/when (wasm/zero? o)
             (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ r (wasm/global-get RFL_HSTAT)) 1)))
           (wasm/return (wasm/+ o 1)))
         (wasm/block done
           (wasm/loop again
             (wasm/set! o (wasm/atomic-load :i32 c))
             (wasm/br-if done (wasm/<= o 0))
             (wasm/br-if again (wasm/not= (wasm/atomic-rmw-cas :i32 c o (wasm/- o 1)) o))
             (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ r (wasm/+ (wasm/global-get RFL_HSTAT) 8)) 1))
             (wasm/when (wasm/= o 1)
               (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ r (wasm/global-get RFL_HSTAT)) -1)))
             (wasm/return (wasm/- o 1))))
         0))

     ;; region_held(base) → the hold count of the region at base (0: not held, not a region base, or no list)
     (wasm/defn region_held [base]
       (wasm/let [r :- :i32 (_rfl_root 0)]
         (wasm/when (wasm/zero? r) (wasm/return 0))
         (_rfl_hold_word r base)))

     ;; region_hold_stats(out) — three i32 at out, every one written: regions held now · holds taken · holds released
     (wasm/defn region_hold_stats {:return :none} [out]
       (wasm/let [r :- :i32 (_rfl_root 0)]
         (wasm/i32-store out (wasm/if r (wasm/atomic-load :i32 (wasm/+ r (wasm/global-get RFL_HSTAT))) 0) :memory data)
         (wasm/i32-store (wasm/+ out 4) (wasm/if r (wasm/atomic-load :i32 (wasm/+ r (wasm/+ (wasm/global-get RFL_HSTAT) 4))) 0) :memory data)
         (wasm/i32-store (wasm/+ out 8) (wasm/if r (wasm/atomic-load :i32 (wasm/+ r (wasm/+ (wasm/global-get RFL_HSTAT) 8))) 0) :memory data)))

     ;; region_adopted_base(off) → the region base of an ADOPTED page (PHV2_OWNER 2147483646, magic PAGE or 'EVCT'
     ;; 1413699141) off lies in, else 0: a block of this slab's own allocator, a header cell, an immediate, an offset past
     ;; memory. The binding-site hold's range check (eve.vs eve_region_bind, retire.vs's hold ledger): a load of the
     ;; region's owner word only when off is in range, no allocation, nothing written. Literals, not globals (see
     ;; region_foreign_p below: this file is spliced alone into the standalone collators).
     (wasm/defn region_adopted_base [off]
       (wasm/let [k :- :i32 0
               b :- :i32 0
               m :- :i32 0]
         (wasm/when (wasm/<u off (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         (wasm/set! k (wasm/shr-u (wasm/- off (wasm/global-get HEADER_SIZE)) (wasm/i32-ctz (wasm/global-get REGION_SIZE))))
         (wasm/when (wasm/>u k (wasm/global-get LAST_SOUND_REGION_SLOT)) (wasm/return 0))
         (wasm/set! b (wasm/+ (wasm/global-get HEADER_SIZE) (wasm/* k (wasm/global-get REGION_SIZE))))
         (wasm/when (wasm/>u (wasm/shr-u (wasm/+ b (wasm/global-get REGION_SIZE)) 16) (wasm/memory-size)) (wasm/return 0))
         (wasm/when (wasm/not= (wasm/atomic-load :i32 (wasm/+ b (wasm/global-get PHV2_OWNER))) 2147483646) (wasm/return 0))
         (wasm/set! m (wasm/atomic-load :i32 b))
         (wasm/when (wasm/and (wasm/not= m (wasm/global-get PAGE_MAGIC)) (wasm/not= m 1413699141))
           (wasm/return 0))
         b))

     ;; region_hold_reset() → 1 when a hold table existed and its counts were reset, else 0 (no table: nothing to reset,
     ;; and none is made). A run's start (program_runtime.vs rt-hold-reset, called by THE LINK's run-begin hook before the
     ;; first form of a program link, on the main thread, before any worker exists): every hold count and the three
     ;; counters are written 0 — a slab image a previous run left (a persisted slab restored by an embedder) carries counts
     ;; of holders that died with that run, which would keep their regions from ever being reused (L04 MF1 round 2, M3: the
     ;; counts live in the free list's region, never in a header cell the host could clear). These are the table's live
     ;; words written explicitly, as _rfl_root writes them when it makes the table; no block is zeroed.
     (wasm/defn region_hold_reset []
       (wasm/let [r :- :i32 (_rfl_root 0)
               w :- :i32 0]
         (wasm/when (wasm/zero? r) (wasm/return 0))
         (wasm/block hz
           (wasm/loop hl
             (wasm/br-if hz (wasm/>u w (wasm/global-get LAST_SOUND_REGION_SLOT)))
             (wasm/atomic-store :i32 (wasm/+ r (wasm/+ (wasm/global-get RFL_HOLDS) (wasm/shl w 2))) 0)
             (wasm/set! w (wasm/+ w 1))
             (wasm/br hl)))
         (wasm/atomic-store :i32 (wasm/+ r (wasm/global-get RFL_HSTAT)) 0)
         (wasm/atomic-store :i32 (wasm/+ r (wasm/+ (wasm/global-get RFL_HSTAT) 4)) 0)
         (wasm/atomic-store :i32 (wasm/+ r (wasm/+ (wasm/global-get RFL_HSTAT) 8)) 0)
         1))

     ;; region_foreign_p(off) → 1 iff off lies in a region no allocator of this slab owns, whose blocks are never freed,
     ;; queued or retired here: a page ADOPTED from another slab (PHV2_OWNER 2147483646 at the region base — eve.vs
     ;; PT_ADOPTED_OWNER, L14 F5), a region the page table EVICTED ('EVCT' 1413699141, eve.vs eve_region_evict — which
     ;; turns only an adopted page's magic, so its owner word still reads 2147483646) or REFUSED / a foreign run ('FRGN'
     ;; 1313296966 and a run count >= 1 at +4: _pt_refuse writes 1, reserve! the run's length). An evicted region may be
     ;; reused for another page (THE REGION FREE LIST): a free, a retire mark or a sweep that wrote into it then would write
     ;; into that page. Literals, not globals (see FOREIGN above): this file is spliced alone into the standalone collators.
     ;; THE FIRST WORD OF A REGION: a region base holds a page header, a foreign-run marker, or ANY BYTES AT ALL — a run of
     ;; whole regions carries no header, and what lies at its bases is its owner's (the head of a work buffer, the second
     ;; and every further MiB of a large text or binary; until 2026-12-26 this comment said a large block's first word was
     ;; always its type tag, and the walks relied on it). Such a run is entered in THE REGIONS THAT HOLD NO PAGE, which is
     ;; asked here before the word is read. The checks below (EVCT with the adopted owner word, FRGN with a run count)
     ;; narrow the rest; a false answer could only refuse a free (a leak, never a write into a reused region).
     (wasm/defn- region_foreign_p [off]
       (wasm/let [b :- :i32 0
               m :- :i32 0]
         (wasm/when (wasm/<u off (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         ;; a region of a foreign run, from the record alone (K1 + K4): an interior region's first word is a mapped file's
         ;; byte, past the file's end a SIGBUS — the load below never runs for it
         (wasm/when (region_in_foreign_run off) (wasm/return 1))
         (wasm/set! b (wasm/+ (wasm/global-get HEADER_SIZE)
                              (wasm/bit-and (wasm/- off (wasm/global-get HEADER_SIZE)) (wasm/- 0 (wasm/global-get REGION_SIZE)))))
         (wasm/when (wasm/>u (wasm/+ b 48) (wasm/* (wasm/memory-size) 65536)) (wasm/return 0))
         (wasm/set! m (wasm/atomic-load :i32 b))
         (wasm/when (wasm/= m 1413699141)
           (wasm/return (wasm/= (wasm/atomic-load :i32 (wasm/+ b (wasm/global-get PHV2_OWNER))) 2147483646)))
         (wasm/when (wasm/= m 1313296966) (wasm/return (wasm/>= (wasm/i32-load (wasm/+ b 4) :memory data) 1)))
         (wasm/when (wasm/not= m (wasm/global-get PAGE_MAGIC)) (wasm/return 0))
         (wasm/= (wasm/atomic-load :i32 (wasm/+ b (wasm/global-get PHV2_OWNER))) 2147483646)))

     ;; ============================================================
     ;; Salted-SHA page CIDs (PT-12).
     ;;
     ;; VSv1 minted page-CIDs as SHA-256 over a seeded buffer
     ;; (src/vs/eve/blockaddr.js, commit 1b37d45e):
     ;;
     ;;   seed = [salt:32][counter:8][timestamp:8][classIdx:1]  (49 B)
     ;;   cid  = SHA-256(seed)[0..16]; cid[0] = classIdx & 0xFF
     ;;   (debuggability, as in VSv1).
     ;;
     ;; The wasm kernel keeps the recipe but drops the timestamp: the
     ;; kernel cannot source wall-clock time without a host import, and
     ;; a wasi_snapshot_preview1 import on kernel.wasm breaks wasmtime
     ;; --preload consumers (vs/test/kernel-set-image: wasmtime cannot
     ;; satisfy WASI imports of preloaded modules). The 32-byte salt is
     ;; HOST-PROVISIONED -- the VSv1 architecture, where the JS host
     ;; supplied entropy via node:crypto/getRandomValues and the kernel
     ;; only consumed it. kernel.wasm deliberately imports ONLY
     ;; env/memory (see kernel.vs).
     ;;
     ;;   seed = [salt:32][counter:8][classIdx:1]  (41 B)
     ;;   cid  = SHA-256(seed)[0..16]; cid[0] = classIdx & 0xFF
     ;;
     ;; The salt carries per-boot uniqueness; the counter keeps its old
     ;; semantics (atomic, 1-based). The seed/digest scratch is a
     ;; call-private area at the start of the fresh page's own bitmap /
     ;; descriptor-table region (L02) — no shared header scratch, no
     ;; mint lock, and no salt residue: page_init / alloc_coalesc_page
     ;; zero-fill that region (the bitmap's own initialization) right
     ;; after the mint, so the seed's copy of the PT-12 salt never
     ;; reaches a page image.
     ;; ============================================================

     ;; next_page_cid -- mint a 16-byte page-CID into $data at dst_off.
     ;; Reads the host-provisioned salt at PAGE_CID_SALT_OFF (a zero
     ;; salt yields deterministic-but-non-sequential CIDs; production
     ;; hosts must provision 32 bytes of entropy before first
     ;; allocation). L02: the 41-byte seed and 32-byte digest live in
     ;; $scratch (8-aligned here, 80 bytes used): the caller passes the
     ;; first byte of the fresh page's bitmap + queue region (page_init:
     ;; [bm_off, data_off), at least 400 bytes for every class) or
     ;; descriptor table (alloc_coalesc_page: [dt_off, data_off), at
     ;; least 448 bytes). Both callers zero-fill that region immediately
     ;; after this call as the structure's own initialization, so the
     ;; scratch is overwritten before the page is used and nothing is
     ;; zeroed for its sake (rule 12 holds: no free-and-scrub, no extra
     ;; memset, no arena). page_init publishes PAGE_MAGIC last, so no
     ;; scanner reads the scratch there; alloc_coalesc_page stores its
     ;; magic first (a pre-existing order, L03's to fix: that page's
     ;; header is half-written for the whole of its init, scratch or
     ;; not). No shared header scratch (the old 632..704 scratch
     ;; clobbered IR_INTERN_ROOT at 640), no mint lock (the salt is
     ;; read-only after provisioning; the counter is an atomic add). The
     ;; only header write is dst_off's own 16 bytes.
     (wasm/defn- next_page_cid {:return :none} [dst_off class_idx scratch]
       (wasm/let [seq :- :i32 (wasm/atomic-rmw-add :i32
                             (wasm/global-get PAGE_CID_CTR_OFF) 1)
                  s :- :i32 (wasm/shl (wasm/shr-u (wasm/+ scratch 7) 3) 3)
                  seed :- :i32 s
                  digest :- :i32 (wasm/+ s 48)
                  salt :- :i32 (wasm/global-get PAGE_CID_SALT_OFF)]
         ;; seed[0..32] = the host-provisioned boot salt
         (wasm/i64-store seed
           (wasm/i64-load salt :memory data) :memory data)
         (wasm/i64-store (wasm/+ seed 8)
           (wasm/i64-load (wasm/+ salt 8) :memory data) :memory data)
         (wasm/i64-store (wasm/+ seed 16)
           (wasm/i64-load (wasm/+ salt 16) :memory data) :memory data)
         (wasm/i64-store (wasm/+ seed 24)
           (wasm/i64-load (wasm/+ salt 24) :memory data) :memory data)
         ;; seed[32..40] = counter, u64 LE (1-based, as before)
         (wasm/i64-store (wasm/+ seed 32)
           (wasm/i64-extend-i32-u (wasm/+ seq 1)) :memory data)
         ;; seed[40] = classIdx
         (wasm/i32-store8 (wasm/+ seed 40)
           (wasm/bit-and class_idx 255) :memory data)
         ;; digest = SHA-256(seed)
         (sha256 seed 41 digest)
         ;; cid = digest[0..16]; cid[0] = classIdx (debuggability, VSv1)
         (wasm/i64-store dst_off
           (wasm/i64-load digest :memory data) :memory data)
         (wasm/i64-store (wasm/+ dst_off 8)
           (wasm/i64-load (wasm/+ digest 8) :memory data) :memory data)
         (wasm/i32-store8 dst_off
           (wasm/bit-and class_idx 255) :memory data)))

     ;; ============================================================
     ;; page_init — write page header v2 directly into $data at
     ;; `page`. Zeros the bitmap. All writes go straight to $data;
     ;; no scratch.
     ;; ============================================================

     ;; page_has_queue [page] -> 1 | 0: the page carries a VALID return
     ;; queue: RQ_OFF non-zero (read_page_rq_off) and the queue validates
     ;; against the page's layout. A bitmap class: capacity = total_blocks
     ;; and DATA_OFF - RQ_OFF = ret_bytes_for(total_blocks), plus the
     ;; descriptor columns' region (desc_bytes_for) on a version-5 page (a page this
     ;; kernel formatted; a page an earlier build formatted with an entry
     ;; queue has capacity > total_blocks and fails). Class 15: capacity in
     ;; [1, C15_MAX_DESC] and its entry queue (16 + cap*4 bytes at RQ_OFF)
     ;; ends within 15 bytes of DATA_OFF (the 16-byte alignment class 15
     ;; adds). A pre-layout image page (main's layout: RQ_OFF == DATA_OFF,
     ;; the "queue" bytes are block 0) fails every test — L00's rule,
     ;; validated against data_off here so it holds without the version cell.
     ;; THE QUEUE TEST, INLINE (P, 2026-12-09): the same tests on the same header words in the same order, the accessors
     ;; written out — read_page_rq_off (page_rq_off_cell, the version, read_data_off), read_class_idx, read_total_blocks,
     ;; ret_bytes_for (ret_pending_off, ret_summary_bytes, bm_bytes_for) and alloc_page_dt_bytes (desc_bytes_for) were
     ;; eleven calls a test, and every free of a block on an owned page asks it (free_on_owned_page). The native engine
     ;; inlines no call. MEASURED before (pair 220fc409133a1236, perf --call-graph dwarf of stored-map2,
     ;; /dev/shm/p-prof/Gsm.data): page_no_queue was 3.68 % of the loop, more than the bitmap clear it gates (1.76 %).
     (wasm/defn- page_has_queue [page]
       (wasm/let [rq_off :- :i32 0
               cap :- :i32 0
               doff :- :i32 0
               ver :- :i32 0
               words :- :i32 0]
         ;; read_page_rq_off: 0 below PAGE_QUEUE_MIN_VERSION, or when DATA_OFF - RQ_OFF holds no header and entry
         (wasm/set! ver (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_VERSION)) :memory data))
         (wasm/when (wasm/< ver (wasm/global-get PAGE_QUEUE_MIN_VERSION)) (wasm/return 0))
         (wasm/set! rq_off (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_RQ_OFF)) :memory data))
         (wasm/set! doff (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_DATA_OFF)) :memory data))
         (wasm/when (wasm/< (wasm/- doff rq_off)
                            (wasm/+ (wasm/global-get RQ2_HEADER_SIZE) (wasm/global-get RQ2_ENTRY_SIZE)))
           (wasm/return 0))
         (wasm/when (wasm/zero? rq_off) (wasm/return 0))
         (wasm/set! cap (wasm/i32-load
                          (wasm/+ (wasm/+ page rq_off)
                                  (wasm/global-get RQ2_CAPACITY))
                          :memory data))
         (wasm/when (wasm/= (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_CLASS_IDX)) :memory data)
                            (wasm/global-get OVERFLOW_CLASS))
           (wasm/when (wasm/bit-or (wasm/<= cap 0)
                              (wasm/>u cap (wasm/global-get C15_MAX_DESC)))
             (wasm/return 0))
           (wasm/return
             (wasm/<u (wasm/- doff
                              (wasm/+ (wasm/+ rq_off (wasm/global-get RQ2_HEADER_SIZE))
                                      (wasm/* cap (wasm/global-get RQ2_ENTRY_SIZE))))
                      16)))
         (wasm/when (wasm/not= cap (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_TOTAL_BLOCKS)) :memory data))
           (wasm/return 0))
         ;; ret_bytes_for(cap) = RQ2_HEADER_SIZE + ret_summary_bytes(cap) + bm_bytes_for(cap); version 5: the descriptor
         ;; columns (desc_bytes_for of the block count, which is cap here) sit between the queue and the blocks
         (wasm/set! words (wasm/shr-u (wasm/+ cap 31) 5))
         (wasm/<u (wasm/- (wasm/- doff rq_off)
                          (wasm/+ (wasm/+ (wasm/+ (wasm/global-get RQ2_HEADER_SIZE)
                                                  (wasm/bit-and (wasm/+ (wasm/shl (wasm/shr-u (wasm/+ words 31) 5) 2) 15) -16))
                                          (wasm/bit-and (wasm/+ (wasm/shr-u (wasm/+ cap 7) 3) 15) -16))
                                  (wasm/if (wasm/<u ver (wasm/global-get PAGE_DESC_VERSION))
                                    0
                                    (wasm/bit-and (wasm/+ (wasm/* cap (wasm/global-get DESC_COL_BYTES_BM)) 15) -16))))
                  16)))   ;; ... within the mint's 16-rounding of data_off

     ;; page_no_queue [page] -> 1 | 0: the page has NO valid return queue
     ;; (a pre-layout image page, L00's rule, or the page an instance with
     ;; no allocator id minted: owner 0, nobody to drain). Its claims are
     ;; CAS and its frees atomic clears, whoever the owner is; alloc_page_info
     ;; reports rq_cap 0 and PAGE_FLAG_NO_QUEUE for it, and it is never
     ;; drained. (Round 4: this is the only reason a page is operated
     ;; atomically — never its class, never its size.)
     (wasm/defn- page_no_queue [page]
       (wasm/zero? (page_has_queue page)))

     ;; page_init — write page header v2 directly into $data at `page`:
     ;; the bitmap and, unless no_queue, the return region (capacity =
     ;; total_blocks), then the descriptor table (the caller passed data_off
     ;; past all three). Zeros the bitmap, the queue region and the
     ;; descriptor table (a fresh page's own structure, not a reused block:
     ;; every descriptor starts virgin — tally.vs's 0). All writes go straight
     ;; to $data; no scratch.
     (wasm/defn- page_init {:return :none}
         [page class_idx block_size page_size total_blocks bm_off data_off
          owner_id no_queue]
       (wasm/let [bmb :- :i32 (bm_bytes_for total_blocks)
               rq_off :- :i32 (wasm/+ bm_off bmb)
               rq_abs :- :i32 (wasm/+ page rq_off)]
         ;; U1-K-CASFIX: PAGE_MAGIC is written LAST (see the fenced
         ;; atomic-store at the end of this fn), NOT here. Writing it
         ;; first exposed a half-initialized header to a concurrent
         ;; scan_pages_for_free that reaches this region via the
         ;; already-bumped REGION_CTR (bypassing the cur_page publish
         ;; fence). All other header fields + the bitmap zero-fill run
         ;; before the magic becomes observable.
         (next_page_cid (wasm/+ page (wasm/global-get PHV2_PAGE_CID)) class_idx
                        (wasm/+ page bm_off))
         (wasm/i32-store (wasm/+ page (wasm/global-get PHV2_CLASS_IDX))
                      class_idx :memory data)
         (wasm/i32-store (wasm/+ page (wasm/global-get PHV2_BLOCK_SIZE))
                      block_size :memory data)
         (wasm/i32-store (wasm/+ page (wasm/global-get PHV2_PAGE_SIZE))
                      page_size :memory data)
         (wasm/i32-store (wasm/+ page (wasm/global-get PHV2_TOTAL_BLOCKS))
                      total_blocks :memory data)
         (wasm/i32-store (wasm/+ page (wasm/global-get PHV2_BM_OFF))
                      bm_off :memory data)
         (wasm/i32-store (wasm/+ page (wasm/global-get PHV2_DATA_OFF))
                      data_off :memory data)
         (wasm/i32-store (wasm/+ page (wasm/global-get PHV2_OWNER))
                      owner_id :memory data)
         (wasm/i32-store (wasm/+ page (wasm/global-get PHV2_VERSION))
                      (wasm/global-get PAGE_HEADER_VERSION) :memory data)
         (wasm/i32-store (wasm/+ page (wasm/global-get PHV2_LABEL)) (alloc_domain_of_id owner_id) :memory data)
         ;; RQ_OFF is 0 for a page with NO queue (no_queue: data_off == the
         ;; end of the bitmap) — the one encoding of "no return queue"
         ;; (L00's rule: such a page is never drained; its frees are atomic
         ;; clears). Nothing is written at rq_abs then: it is block 0's
         ;; first bytes.
         (wasm/i32-store (wasm/+ page (wasm/global-get PHV2_RQ_OFF))
                      (wasm/if no_queue 0 rq_off) :memory data)
         (wasm/i32-store (wasm/+ page (wasm/global-get PHV2_NEXT_FIT)) 0 :memory data)
         ;; Zero the bitmap + return region (write/read cursors, flags,
         ;; summary and pending bitmap start at 0) + the descriptor table
         ;; (every descriptor virgin), then install the
         ;; capacity: the page's block count (C12, round 4).
         (wasm/memory-fill (wasm/+ page bm_off) 0 (wasm/- data_off bm_off) :memory data)
         (wasm/when (wasm/zero? no_queue)
           (wasm/i32-store (wasm/+ rq_abs (wasm/global-get RQ2_CAPACITY))
                        total_blocks :memory data))
         ;; U1-K-CASFIX: publish PAGE_MAGIC LAST, behind a release
         ;; fence. scan_pages_for_free walks regions [0..REGION_CTR)
         ;; and REGION_CTR is bumped by claim_region BEFORE this
         ;; page_init runs — so a region is scan-visible while its
         ;; header is still fresh-zero memory. A scanner that observed
         ;; the OLD magic-first ordering could match PAGE_MAGIC while
         ;; TOTAL_BLOCKS was already written but BM_OFF/DATA_OFF were
         ;; still 0, then run bitmap_alloc over the page HEADER bytes
         ;; (abs_bm = page + 0), CAS-claiming a "free bit" in the
         ;; header and returning a wild/aliased block offset — the two
         ;; threads then get the same/overlapping block (duplicate
         ;; owner) and one of the frees finds the bit already clear
         ;; (double free). By storing magic last with a fence, any
         ;; scanner that reads PAGE_MAGIC (via the acquire atomic-load
         ;; below) is guaranteed to see the fully-written header and
         ;; the zeroed bitmap; a scanner that catches the region
         ;; pre-magic simply skips it (benign — the region's own
         ;; creator will alloc from it and a later scan finds it).
         (wasm/atomic-fence)
         (wasm/atomic-store :i32 (wasm/+ page (wasm/global-get PHV2_MAGIC))
                         (wasm/global-get PAGE_MAGIC))))

     ;; ============================================================
     ;; bitmap_alloc — find a free bit in the page's bitmap, set it,
     ;; return the absolute offset of the corresponding block. Returns
     ;; -1 if the page is full.
     ;;
     ;; U1-K (#30, was slice-1a TODO): lock-free multi-thread alloc via
     ;; a word-granular CAS-claim loop. Operate on the bitmap in i32
     ;; WORDS (the bitmap is 16-byte aligned — bm_bytes_for rounds to 16
     ;; — and abs_bm = page(65536-aligned)+bm_off(64) is 4-aligned, so
     ;; word atomics are legal). For each word low→high: atomic-load a
     ;; snapshot, find the lowest clear bit, then atomic-rmw-cmpxchg the
     ;; WHOLE word from the snapshot to snapshot|mask. Only one thread
     ;; can flip a given clear bit to set (a double hand-out is
     ;; impossible); the CAS loser sees prev != snapshot, reloads,
     ;; retries the same word. No ABA tag needed — the word fully
     ;; describes the occupancy of its 32 blocks (rule 12: no intrusive
     ;; free-list pointer), so a plain CAS is ABA-immune.
     ;;
     ;; Bit order: within a word, lowest-clear-bit-first visits block
     ;; indices in ascending order (little-endian: word bit b ↔ block
     ;; wi*32+b ↔ the matching memory byte/bit). With no contention
     ;; cmpxchg always sees prev==snapshot and sets exactly that one
     ;; bit.
     ;;
     ;; NEXT-FIT. The scan starts
     ;; at the page's word cursor (PHV2_NEXT_FIT, page header — out of
     ;; band, never a block byte) and wraps once; a claim leaves the
     ;; cursor on its word. A full wrap with no clear bit CASes the
     ;; cursor from the value it started at to -1 (FULL), so the next call
     ;; on a full page — every alloc_block fast-path miss and every region
     ;; in scan_pages_for_free — answers -1 after ONE load instead of a
     ;; walk over total_words. bitmap_free_in_page points the cursor back
     ;; at the freed word, which also clears FULL; a free racing a wrap
     ;; changes the cursor, so that wrap's CAS fails and FULL is not set.
     ;; (ABA: a free storing exactly the start word during the wrap lets
     ;; FULL stand over one clear bit until the next free on the page — a
     ;; slot left unused, never a double hand-out: the bitmap CAS below is
     ;; still the only claim.) The bitmap, the claim, and rule 12 are
     ;; unchanged: nothing is zeroed, no free list, the block's bytes are
     ;; untouched. The layout differs from lowest-clear-first: a freed
     ;; slot behind the cursor is taken when the cursor is sent to it by
     ;; the free, not by a scan from word 0.
     ;; MEASURED: a from-word-0 scan makes the kernel's
     ;; allocation quadratic — transpile over the kernel module ran into
     ;; the 32,768-page wall with every filled page rescanned per alloc.
     ;; ============================================================

     (wasm/defn- bitmap_alloc [page]
       (wasm/let [bm_off :- :i32 (read_bm_off page)
               data_off :- :i32 (read_data_off page)
               total_blocks :- :i32 (read_total_blocks page)
               block_size :- :i32 (read_block_size page)
               total_words :- :i32 (wasm/shr-u (wasm/+ total_blocks 31) 5)
               abs_bm :- :i32 (wasm/+ page bm_off)
               cur_addr :- :i32 (wasm/+ page (wasm/global-get PHV2_NEXT_FIT))
               start :- :i32 0
               wi :- :i32 0
               seen :- :i32 0
               word_addr :- :i32 0
               w :- :i32 0
               bit :- :i32 0
               mask :- :i32 0
               block_idx :- :i32 0
               prev :- :i32 0
               res :- :i32 0]
         (wasm/set! start (wasm/atomic-load :i32 cur_addr))
         ;; FULL since the last free: one load, no walk.
         (wasm/when (wasm/< start 0) (wasm/return -1))
         (wasm/when (wasm/>=u start total_words) (wasm/set! start 0))
         (wasm/set! wi start)
         (wasm/block full
           (wasm/loop scan_word
             (wasm/br-if full (wasm/>=u seen total_words))
             (wasm/set! word_addr (wasm/+ abs_bm (wasm/shl wi 2)))
             (wasm/block next_word
               (wasm/loop claim
                 ;; Atomic snapshot of the whole 32-block word.
                 (wasm/set! w (wasm/atomic-load :i32 word_addr))
                 ;; Word full (all 32 bits set) → move to next word.
                 (wasm/br-if next_word (wasm/= w -1))
                 ;; Find the lowest clear bit in the snapshot.
                 (wasm/set! bit 0)
                 (wasm/block found_bit
                   (wasm/loop scan_bit
                     (wasm/br-if next_word (wasm/>=u bit 32))
                     (wasm/set! mask (wasm/shl 1 bit))
                     (wasm/br-if found_bit (wasm/zero? (wasm/bit-and w mask)))
                     (wasm/set! bit (wasm/+ bit 1))
                     (wasm/br scan_bit)))
                 (wasm/set! block_idx (wasm/+ (wasm/shl wi 5) bit))
                 ;; Lowest clear bit is a padding bit past total_blocks
                 ;; (only possible in the last word) → no block in this
                 ;; word; the wrap continues at word 0.
                 (wasm/br-if next_word (wasm/>=u block_idx total_blocks))
                 ;; Claim the bit atomically. Winner: prev == snapshot.
                 (wasm/set! prev (wasm/atomic-rmw-cas :i32 word_addr w
                                                (wasm/bit-or w mask)))
                 (wasm/when (wasm/= prev w)
                   (wasm/atomic-store :i32 cur_addr wi)
                   (wasm/set! res (wasm/+ page (wasm/+ data_off
                                              (wasm/* block_idx block_size))))
                   (wasm/global-set ThreadUnsafe_ALLOC_ST_ATOMIC
                     (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_ATOMIC) 1))
                   (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data) (w7dbg_trace res block_size 1))
                   (wasm/return res))
                 ;; Lost the race — reload the word and retry.
                 (wasm/br claim)))
             (wasm/set! seen (wasm/+ seen 1))
             (wasm/set! wi (wasm/+ wi 1))
             (wasm/when (wasm/>=u wi total_words) (wasm/set! wi 0))
             (wasm/br scan_word)))
         ;; A full wrap found no clear bit: FULL, unless a free moved the
         ;; cursor meanwhile (then the CAS fails and the next call rescans).
         (wasm/set! prev (wasm/atomic-rmw-cas :i32 cur_addr start -1))
         -1))

     ;; foreign_skip(page) — how many regions past `page` a walk steps over when `page` starts a FOREIGN RUN: its
     ;; count less one (the walk's own step is the last); 0 for a count below 2, so a torn count never stalls a walk.
     (wasm/defn- foreign_skip [page]
       (wasm/let [k :- :i32 (wasm/i32-load (wasm/+ page 4) :memory data)
               r :- :i32 0]
         (wasm/when (wasm/>u k 1) (wasm/set! r (wasm/- k 1)))
         r))

     ;; ============================================================
     ;; scan_pages_for_free — eve-model cross-page reuse. When a class's
     ;; cur_page is full, walk every region already claimed (0..REGION_CTR)
     ;; and, for any page of this class that holds a cleared bitmap bit,
     ;; claim that block and return it. No free list, no zeroing: the
     ;; block comes back with its previous bytes intact and the caller's
     ;; builder overwrites every live field (CLAUDE.md rule 12).
     ;;
     ;; Owner filter (NF-4, design §4.3 step 3): for thread T, visit
     ;; pages whose PHV2_OWNER is T's allocator id (my_aid), and
     ;; owner-0 pages (shared at mint, or released) — on an owner-0
     ;; page every bitmap op stays atomic, since another thread may be
     ;; claiming on it or adopting it. Another thread's owned pages
     ;; are skipped outright. On success the page is promoted to this
     ;; thread's current page (and the shared slot) so the next alloc
     ;; takes the fast path. Returns the block offset, or -1 if no
     ;; visited page of this class has a free slot (caller then tries
     ;; adopt_orphan_page, then claims a new region).
     ;; ============================================================

     (wasm/defn- scan_pages_for_free [class_idx my_aid]
       ;; L03 C1/C10/C35: the shared scan. Walks regions (sub-pages by
       ;; their own headers) for owner-0 pages of the class. An
       ;; NO-QUEUE page (an id-less mint or a pre-layout page: no
       ;; return queue, so no plain owner) is claimed with the atomic
       ;; bitmap path, whoever the caller is. A queued ORPHAN page is never claimed
       ;; on directly (C18): this scan skips it, and a caller with an id
       ;; adopts it through adopt_orphan_page (CAS, directory push,
       ;; drain, then the free-list pop before any bitmap claim). Its
       ;; only caller is alloc_block_shared (my_aid 0). Never touches an
       ;; owned page (my pages are covered by the directory walk). Bumps
       ;; WALKS. Returns the block offset, or -1.
       ;;
       ;; THE CURSOR (2026-11-07): the walk starts at the class's cursor (the region and sub-page of the last hit,
       ;; ThreadUnsafe_ALLOC_SCAN_<class>), runs to the newest region, then wraps once from region 0 up to and
       ;; including the cursor's region; a hit leaves the cursor at the hit. Before, every walk started at region 0:
       ;; with scattered free bits (deferred frees clear bits in place on owner-0 pages) each allocation after a
       ;; current-page miss walked the whole heap to the next bit — O(heap) a block, flat for the rest of the run.
       ;; The bounds guard on each region (claim_region's reserve-then-commit window: a region index below
       ;; REGION_CTR may not be backed yet; memory.size is compared, never dereferenced) is kept as it was.
       (wasm/let [region_ctr :- :i32 (region_ctr_sound)
               cur :- :i32 (scan_cursor_get class_idx)
               ri0 :- :i32 0
               k0 :- :i32 0
               pass :- :i32 0
               ri :- :i32 0
               end :- :i32 0
               kstart :- :i32 0
               page :- :i32 0
               need :- :i32 0
               magic :- :i32 0
               owner :- :i32 0
               block :- :i32 0
               s :- :i32 0
               n_sub :- :i32 0
               k :- :i32 0
               sp :- :i32 0]
         (wasm/global-set ThreadUnsafe_ALLOC_ST_WALKS
           (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_WALKS) 1))
         (wasm/set! ri0 (wasm/shr-u cur 12))
         (wasm/set! k0 (wasm/bit-and cur 4095))
         ;; a cursor past the newest region (an identity change, a stale value) starts at region 0
         (wasm/when (wasm/>=u ri0 region_ctr)
           (wasm/set! ri0 0)
           (wasm/set! k0 0))
         (wasm/block alldone
           (wasm/loop passes
             (wasm/br-if alldone (wasm/>=u pass 2))
             (wasm/if (wasm/= pass 0)
               (wasm/do (wasm/set! ri ri0)
                        (wasm/set! end region_ctr)
                        (wasm/set! kstart k0))
               (wasm/do (wasm/set! ri 0)
                        (wasm/set! end (wasm/if (wasm/<u (wasm/+ ri0 1) region_ctr) (wasm/+ ri0 1) region_ctr))
                        (wasm/set! kstart 0)))
             (wasm/block done
               (wasm/loop scan
                 (wasm/br-if done (wasm/>=u ri end))
                 (wasm/set! page (wasm/+ (wasm/global-get HEADER_SIZE)
                                   (wasm/* ri (wasm/global-get REGION_SIZE))))
                 (wasm/set! need (wasm/div-u (wasm/+ page (wasm/global-get REGION_SIZE))
                                       (wasm/global-get WASM_PAGE_SIZE)))
                 (wasm/when (wasm/>=u (wasm/memory-size) need)
                   (wasm/set! magic (region_head page))
                   (wasm/when (wasm/= magic (wasm/global-get PAGE_MAGIC))
                     (wasm/set! s (region_sub_size page))
                     (wasm/set! n_sub (wasm/div-u (wasm/global-get REGION_SIZE) s))
                     ;; the cursor's region starts at its sub-page; every later region at 0
                     (wasm/set! k kstart)
                     (wasm/set! kstart 0)
                     (wasm/block subdone
                       (wasm/loop sublp
                         (wasm/br-if subdone (wasm/>=u k n_sub))
                         (wasm/set! sp (wasm/+ page (wasm/* k s)))
                         (wasm/when (wasm/= (wasm/atomic-load :i32 (wasm/+ sp (wasm/global-get PHV2_MAGIC)))
                                       (wasm/global-get PAGE_MAGIC))
                           (wasm/when (wasm/= (read_class_idx sp) class_idx)
                             (wasm/set! owner (wasm/atomic-load :i32
                                                (wasm/+ sp (wasm/global-get PHV2_OWNER))))
                             (wasm/when (wasm/= owner 0)
                               (wasm/when (page_no_queue sp)
                                 (wasm/set! block (bitmap_alloc sp))
                                 (wasm/when (wasm/>= block 0)
                                   (scan_cursor_set class_idx (wasm/+ (wasm/shl ri 12) k))
                                   (wasm/return block)))
                               )))
                         (wasm/set! k (wasm/+ k 1))
                         (wasm/br sublp))))
                   (wasm/when (wasm/= magic 1313296966)
                     (wasm/set! ri (wasm/+ ri (foreign_skip page)))))
                 (wasm/set! kstart 0)
                 (wasm/set! ri (wasm/+ ri 1))
                 (wasm/br scan)))
             (wasm/set! pass (wasm/+ pass 1))
             (wasm/br passes)))
         -1))

     ;; alloc_census(class_idx, out_off) — eve's slab-census row for one
     ;; class over the kernel arena: three i32
     ;; at out_off — pages, total_blocks, used_blocks (bitmap popcount).
     ;; Same region walk as scan_pages_for_free.
     (wasm/defn alloc_census {:return :none} [class_idx out_off]
       ;; L03 C35: sub-pages count as pages, addressed by their own
       ;; headers (the inner loop).
       (wasm/let [region_ctr :- :i32 (region_ctr_sound)
               ri :- :i32 0
               page :- :i32 0
               need :- :i32 0
               magic :- :i32 0
               pages :- :i32 0
               total :- :i32 0
               used :- :i32 0
               tb :- :i32 0
               bm :- :i32 0
               b :- :i32 0
               s :- :i32 0
               n_sub :- :i32 0
               k :- :i32 0
               sp :- :i32 0]
         (wasm/block done
           (wasm/loop scan
             (wasm/br-if done (wasm/>=u ri region_ctr))
             (wasm/set! page (wasm/+ (wasm/global-get HEADER_SIZE) (wasm/* ri (wasm/global-get REGION_SIZE))))
             (wasm/set! need (wasm/div-u (wasm/+ page (wasm/global-get REGION_SIZE)) (wasm/global-get WASM_PAGE_SIZE)))
             (wasm/when (wasm/>=u (wasm/memory-size) need)
               (wasm/set! magic (region_head page))
               (wasm/when (wasm/= magic 1313296966)
                 (wasm/set! ri (wasm/+ ri (foreign_skip page))))
               (wasm/when (wasm/= magic (wasm/global-get PAGE_MAGIC))
                 (wasm/set! s (region_sub_size page))
                 (wasm/set! n_sub (wasm/div-u (wasm/global-get REGION_SIZE) s))
                 (wasm/set! k 0)
                 (wasm/block subdone
                   (wasm/loop sublp
                     (wasm/br-if subdone (wasm/>=u k n_sub))
                     (wasm/set! sp (wasm/+ page (wasm/* k s)))
                     (wasm/when (wasm/= (wasm/atomic-load :i32 (wasm/+ sp (wasm/global-get PHV2_MAGIC)))
                                   (wasm/global-get PAGE_MAGIC))
                       (wasm/when (wasm/= (read_class_idx sp) class_idx)
                         (wasm/set! pages (wasm/+ pages 1))
                         (wasm/set! tb (read_total_blocks sp))
                         (wasm/set! total (wasm/+ total tb))
                         (wasm/set! bm (wasm/+ sp (read_bm_off sp)))
                         (wasm/set! b 0)
                         (wasm/block bd
                           (wasm/loop bs
                             (wasm/br-if bd (wasm/>=u b tb))
                             (wasm/when (wasm/bit-and (wasm/i32-load8-u (wasm/+ bm (wasm/shr-u b 3)) :memory data)
                                                (wasm/shl 1 (wasm/bit-and b 7)))
                               (wasm/set! used (wasm/+ used 1)))
                             (wasm/set! b (wasm/+ b 1))
                             (wasm/br bs)))))
                     (wasm/set! k (wasm/+ k 1))
                     (wasm/br sublp)))))
             (wasm/set! ri (wasm/+ ri 1))
             (wasm/br scan)))
         (wasm/i32-store out_off pages :memory data)
         (wasm/i32-store (wasm/+ out_off 4) total :memory data)
         (wasm/i32-store (wasm/+ out_off 8) used :memory data)))

     ;; alloc_c15_audit(out_off) — a READ-ONLY census of
     ;; every class-15 coalescing page (the same region walk as alloc_census), used to
     ;; check retirement / coalescing. Nothing here allocates, locks, or writes allocator
     ;; state. Fourteen i32 at out_off:
     ;;   +0 pages · +4 ALLOCATED descriptors · +8 their bytes · +12 FREE descriptors · +16
     ;;   their bytes · +20 ZEROED_UNUSED descriptors · +24 descriptors with any other status
     ;;   · +28 descriptors whose lock is held · +32 TILING violations — the live (FREE /
     ;;   ALLOCATED / RETIRED) extents, walked in address order from data offset 0, must
     ;;   cover each page's data region exactly once: a gap, a zero-length extent, an
     ;;   overrun, or a live extent the walk never reaches (an overlap) each count · +36
     ;;   FREE extents that follow a FREE extent (an unmerged pair: coalesce_adjacent merges
     ;;   both sides on every free) · +40 the largest FREE extent · +44 one page's data-region
     ;;   size · +48 RETIRED descriptors (L04 C8: a parked block is a live extent, not bad)
     ;;   · +52 their bytes.
     (wasm/defn alloc_c15_audit {:return :none} [out_off]
       (wasm/let [region_ctr :- :i32 (region_ctr_sound)
               ri :- :i32 0
               page :- :i32 0
               need :- :i32 0
               magic :- :i32 0
               pages :- :i32 0
               na :- :i32 0
               ba :- :i32 0
               nf :- :i32 0
               bf :- :i32 0
               nr :- :i32 0
               br :- :i32 0
               nu :- :i32 0
               bad :- :i32 0
               locked :- :i32 0
               tiling :- :i32 0
               unmerged :- :i32 0
               maxf :- :i32 0
               dt_abs :- :i32 0
               max_desc :- :i32 0
               data_size :- :i32 0
               j :- :i32 0
               s :- :i32 0
               cap :- :i32 0
               live :- :i32 0
               seen :- :i32 0
               cursor :- :i32 0
               k :- :i32 0
               hit :- :i32 0
               prev_free :- :i32 0
               broke :- :i32 0]
         (wasm/block done
           (wasm/loop scan
             (wasm/br-if done (wasm/>=u ri region_ctr))
             (wasm/set! page (wasm/+ (wasm/global-get HEADER_SIZE) (wasm/* ri (wasm/global-get REGION_SIZE))))
             (wasm/set! need (wasm/div-u (wasm/+ page (wasm/global-get REGION_SIZE)) (wasm/global-get WASM_PAGE_SIZE)))
             (wasm/when (wasm/>=u (wasm/memory-size) need)
               (wasm/set! magic (region_head page))
               (wasm/when (wasm/= magic 1313296966)
                 (wasm/set! ri (wasm/+ ri (foreign_skip page))))
               (wasm/when (wasm/= magic (wasm/global-get PAGE_MAGIC))
                 (wasm/when (wasm/= (read_class_idx page) (wasm/global-get OVERFLOW_CLASS))
                   (wasm/set! pages (wasm/+ pages 1))
                   (wasm/set! dt_abs (wasm/+ page (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_BM_OFF)) :memory data)))
                   (wasm/set! max_desc (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_TOTAL_BLOCKS)) :memory data))
                   (wasm/set! data_size (wasm/- (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_PAGE_SIZE)) :memory data)
                                          (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_DATA_OFF)) :memory data)))
                   ;; per-descriptor counts
                   (wasm/set! live 0)
                   (wasm/set! j 0)
                   (wasm/block dd
                     (wasm/loop dl
                       (wasm/br-if dd (wasm/>=u j max_desc))
                       (wasm/set! s (desc_load dt_abs max_desc j (wasm/global-get DESC_STATUS)))
                       (wasm/set! cap (desc_load dt_abs max_desc j (wasm/global-get DESC_BLOCK_CAPACITY)))
                       (wasm/when (wasm/bit-and (desc_load dt_abs max_desc j (wasm/global-get DESC_LOCK_OWNER))
                                                (wasm/global-get LOCK_SENTINEL))
                         (wasm/set! locked (wasm/+ locked 1)))
                       (wasm/if (wasm/= s (wasm/global-get STATUS_ALLOCATED))
                         (wasm/do (wasm/set! na (wasm/+ na 1)) (wasm/set! ba (wasm/+ ba cap)) (wasm/set! live (wasm/+ live 1)))
                         (wasm/if (wasm/= s (wasm/global-get STATUS_FREE))
                           (wasm/do (wasm/set! nf (wasm/+ nf 1)) (wasm/set! bf (wasm/+ bf cap)) (wasm/set! live (wasm/+ live 1))
                                 (wasm/when (wasm/>u cap maxf) (wasm/set! maxf cap)))
                           (wasm/if (wasm/= s (wasm/global-get STATUS_RETIRED))
                             ;; L04 C8: a parked block is a live extent -- counted,
                             ;; never bad, never a tiling violation.
                             (wasm/do (wasm/set! nr (wasm/+ nr 1)) (wasm/set! br (wasm/+ br cap)) (wasm/set! live (wasm/+ live 1)))
                             (wasm/if (wasm/= s (wasm/global-get STATUS_ZEROED_UNUSED))
                               (wasm/set! nu (wasm/+ nu 1))
                               (wasm/set! bad (wasm/+ bad 1))))))
                       (wasm/set! j (wasm/+ j 1))
                       (wasm/br dl)))
                   ;; the address-order walk over the live extents
                   (wasm/set! cursor 0)
                   (wasm/set! seen 0)
                   (wasm/set! prev_free 0)
                   (wasm/set! broke 0)
                   (wasm/block wd
                     (wasm/loop wl
                       (wasm/br-if wd (wasm/>=u cursor data_size))
                       (wasm/set! hit -1)
                       (wasm/set! k 0)
                       (wasm/block fd
                         (wasm/loop fl
                           (wasm/br-if fd (wasm/>=u k max_desc))
                           (wasm/set! s (desc_load dt_abs max_desc k (wasm/global-get DESC_STATUS)))
                           (wasm/when (wasm/bit-or (wasm/bit-or (wasm/= s (wasm/global-get STATUS_FREE)) (wasm/= s (wasm/global-get STATUS_ALLOCATED))) (wasm/= s (wasm/global-get STATUS_RETIRED)))
                             (wasm/when (wasm/= (desc_load dt_abs max_desc k (wasm/global-get DESC_DATA_OFFSET)) cursor)
                               (wasm/set! hit k)
                               (wasm/br fd)))
                           (wasm/set! k (wasm/+ k 1))
                           (wasm/br fl)))
                       (wasm/when (wasm/< hit 0) (wasm/set! broke 1) (wasm/br wd))                ;; a gap
                       (wasm/set! s (desc_load dt_abs max_desc hit (wasm/global-get DESC_STATUS)))
                       (wasm/set! cap (desc_load dt_abs max_desc hit (wasm/global-get DESC_BLOCK_CAPACITY)))
                       (wasm/when (wasm/= cap 0) (wasm/set! broke 1) (wasm/br wd))                ;; would never advance
                       (wasm/when (wasm/= s (wasm/global-get STATUS_FREE))
                         (wasm/when prev_free (wasm/set! unmerged (wasm/+ unmerged 1))))
                       (wasm/set! prev_free (wasm/= s (wasm/global-get STATUS_FREE)))
                       (wasm/set! seen (wasm/+ seen 1))
                       (wasm/set! cursor (wasm/+ cursor cap))
                       (wasm/br wl)))
                   (wasm/if broke
                     (wasm/set! tiling (wasm/+ tiling 1))
                     (wasm/do (wasm/when (wasm/not= cursor data_size) (wasm/set! tiling (wasm/+ tiling 1)))      ;; an overrun
                           (wasm/when (wasm/not= seen live) (wasm/set! tiling (wasm/+ tiling 1))))))))       ;; an overlap
             (wasm/set! ri (wasm/+ ri 1))
             (wasm/br scan)))
         (wasm/i32-store out_off pages :memory data)
         (wasm/i32-store (wasm/+ out_off 4) na :memory data)
         (wasm/i32-store (wasm/+ out_off 8) ba :memory data)
         (wasm/i32-store (wasm/+ out_off 12) nf :memory data)
         (wasm/i32-store (wasm/+ out_off 16) bf :memory data)
         (wasm/i32-store (wasm/+ out_off 20) nu :memory data)
         (wasm/i32-store (wasm/+ out_off 24) bad :memory data)
         (wasm/i32-store (wasm/+ out_off 28) locked :memory data)
         (wasm/i32-store (wasm/+ out_off 32) tiling :memory data)
         (wasm/i32-store (wasm/+ out_off 36) unmerged :memory data)
         (wasm/i32-store (wasm/+ out_off 40) maxf :memory data)
         (wasm/i32-store (wasm/+ out_off 44) data_size :memory data)
         (wasm/i32-store (wasm/+ out_off 48) nr :memory data)
         (wasm/i32-store (wasm/+ out_off 52) br :memory data)))

     ;; alloc_from_my_page [page class_idx] -> off | 0: claim one block
     ;; from a page I own. Plain (owner-only) when the page is not
     ;; atomic-only; atomic when it is. A 0 means FULL — the caller
     ;; moves on.
     (wasm/defn- alloc_from_my_page [page class_idx]
       (wasm/when (page_no_queue page)
         (wasm/return (bitmap_alloc page)))
       (wasm/return (bitmap_alloc_in_page page)))

     ;; alloc_from_my_dir [class_idx] -> off | 0: walk my directory for
     ;; a page with a free bit (C7: directory walk, NO region walk).
     (wasm/defn- alloc_from_my_dir [class_idx]
       (wasm/let [n :- :i32 (dir_count class_idx)
               i :- :i32 0
               page :- :i32 0
               off :- :i32 0]
         (wasm/block done
           (wasm/loop lp
             (wasm/br-if done (wasm/>=u i n))
             (wasm/set! page (dir_get class_idx i))
             (wasm/set! off (alloc_from_my_page page class_idx))
             (wasm/when (wasm/> off 0)
               (my_cur_page_set class_idx page))
             (wasm/br-if done (wasm/> off 0))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br lp)))
         off))

     ;; claim_owned_page [page class_idx]: publish a page as my current
     ;; page and register it in my directory (U2).
     (wasm/defn- claim_owned_page {:return :none} [page class_idx]
       (my_cur_page_set class_idx page)
       (dir_push class_idx page))

     ;; drain_page_if_queued [page]: drain the page's return queue when
     ;; it is non-empty (one atomic load to test write != read). The
     ;; VSv1 top-of-alloc drain, scoped to one page (C10).
     (wasm/defn- drain_page_if_queued {:return :none} [page]
       (wasm/let [rq_off :- :i32 (read_page_rq_off page)
               rq :- :i32 0]
         (wasm/when (wasm/not= rq_off 0)
           (wasm/set! rq (wasm/+ page rq_off))
           (wasm/when (wasm/not=
                        (wasm/atomic-load :i32
                          (wasm/+ rq (wasm/global-get RQ2_WRITE_CURSOR)))
                        (wasm/i32-load
                          (wasm/+ rq (wasm/global-get RQ2_READ_CURSOR))
                          :memory data))
             (wasm/drop (rq_drain page))))))

     ;; alloc_block_owned [class_idx] -> offset | -1 | -2: the owned
     ;; allocation path (L03 C1, C7, C11). Free list, current page,
     ;; drain-on-miss, free list retry, current page retry, directory
     ;; walk (NO region walk), adopt an orphan, mint.
     ;; P, 2026-12-09: alloc_current_thread_id's global read written here, and drain_page_if_queued with its
     ;; read_page_rq_off written out (the same loads, the same test, the same rq_drain call; off holds the queue's
     ;; offset and then its address, and is written again before its next read). MEASURED before on pair
     ;; 220fc409133a1236, stored-map2 (/dev/shm/p-prof/Gsm.data): drain_page_if_queued and its read_page_rq_off 60,
     ;; alloc_current_thread_id 11, of 3,583 samples
     (wasm/defn- alloc_block_owned [class_idx]
       (wasm/let [my :- :i32 (wasm/global-get ThreadUnsafe_ALLOC_CURRENT_THREAD_ID)
               page :- :i32 (my_cur_page_get class_idx)
               off :- :i32 0
               popped :- :i32 0]
         ;; Fast path (VSv1): drain the current page's queue first,
         ;; then the free list, then claim on the current page (C10).
         (wasm/when (wasm/not= page 0)
           (wasm/set! off (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_RQ_OFF)) :memory data))
           (wasm/if (wasm/< (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_VERSION)) :memory data)
                            (wasm/global-get PAGE_QUEUE_MIN_VERSION))
             (wasm/set! off 0)
             (wasm/when (wasm/< (wasm/- (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_DATA_OFF)) :memory data) off)
                                (wasm/+ (wasm/global-get RQ2_HEADER_SIZE) (wasm/global-get RQ2_ENTRY_SIZE)))
               (wasm/set! off 0)))
           (wasm/when (wasm/not= off 0)
             (wasm/set! off (wasm/+ page off))
             (wasm/when (wasm/not= (wasm/atomic-load :i32 (wasm/+ off (wasm/global-get RQ2_WRITE_CURSOR)))
                                   (wasm/i32-load (wasm/+ off (wasm/global-get RQ2_READ_CURSOR)) :memory data))
               (wasm/drop (rq_drain page)))))
         (wasm/set! popped (fl_pop class_idx))
         (wasm/when popped (wasm/return popped))
         (wasm/when (wasm/not= page 0)
           (wasm/set! off (alloc_from_my_page page class_idx))
           (wasm/when (wasm/> off 0) (wasm/return off)))
         ;; Miss on the current page: drain ALL my pages' queues (C11)
         ;; — a concurrent free on another page is the common reason the
         ;; current page looks full.
         (drain_my_pages class_idx)
         (wasm/set! popped (fl_pop class_idx))
         (wasm/when popped (wasm/return popped))
         (wasm/when (wasm/not= page 0)
           (wasm/set! off (alloc_from_my_page page class_idx))
           (wasm/when (wasm/> off 0) (wasm/return off)))
         ;; Directory walk (C7): my pages, no region walk.
         (wasm/set! off (alloc_from_my_dir class_idx))
         (wasm/when (wasm/> off 0) (wasm/return off))
         ;; Adopt a released page of this class before minting (design
         ;; §4.3 step 6).
         (wasm/set! page (adopt_orphan_page class_idx my 1))
         (wasm/when (wasm/not= page 0)
           ;; adopt_orphan_page already registered the page (dir_push)
           ;; and drained its queue: the drained offsets are on my free
           ;; list with their bitmap bits CLEAR. Pop the list BEFORE any
           ;; bitmap claim — a claim could return one of those clear
           ;; bits and the list would hand the same block out again
           ;; (L03 B4: double hand-out after adoption).
           (my_cur_page_set class_idx page)
           (wasm/set! popped (fl_pop class_idx))
           (wasm/when popped (wasm/return popped))
           (wasm/set! off (alloc_from_my_page page class_idx))
           (wasm/when (wasm/> off 0) (wasm/return off)))
         ;; Mint a fresh region stamped with my id. Graduated size
         ;; (C34): the k-th page I claim in the class is 64 KB, then
         ;; 256 KB, then 1 MB — picked from my directory count.
         (wasm/set! page (alloc_page_for_thread class_idx
                                             (wasm/if (wasm/zero? (dir_count class_idx))
                                               65536
                                               (wasm/if (wasm/= (dir_count class_idx) 1)
                                                 262144
                                                 (wasm/global-get REGION_SIZE)))
                                             my))
         (wasm/when (wasm/< page 0) (wasm/return page))
         (claim_owned_page page class_idx)
         (wasm/global-set ThreadUnsafe_ALLOC_ST_CLAIMED
           (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_CLAIMED) 1))
         (wasm/set! off (alloc_from_my_page page class_idx))
         (wasm/when (wasm/> off 0) (wasm/return off))
         -2))

     ;; alloc_block_shared [class_idx] -> offset | -1 | -2: the shared
     ;; path for an instance with NO allocator id (L03 C1). Mints an
     ;; owner-0 NO-QUEUE page (no queue, no directory, no adopt).
     ;; Every claim and free is atomic; the page is never adopted by
     ;; the minting instance.
     (wasm/defn- alloc_block_shared [class_idx]
       ;; L03 C1: the shared protocol. Cache of the shared slot, then
       ;; the shared scan (owner-0 NO-QUEUE pages), then mint an
       ;; owner-0 NO-QUEUE page. Never adopts, never owns.
       (wasm/let [page :- :i32 (my_cur_page_get class_idx)
               off :- :i32 0]
         (wasm/when (wasm/not= page 0)
           (wasm/set! off (bitmap_alloc page))
           (wasm/when (wasm/> off 0) (wasm/return off)))
         (wasm/set! off (scan_pages_for_free class_idx 0))
         (wasm/when (wasm/>= off 0)
           (my_cur_page_set class_idx (page_of off))
           (wasm/return off))
         (wasm/set! page (alloc_page_for_thread class_idx
                                   (wasm/global-get REGION_SIZE) 0))
         (wasm/when (wasm/< page 0) (wasm/return page))
         (my_cur_page_set class_idx page)
         (set_cur_page class_idx page)
         (wasm/global-set ThreadUnsafe_ALLOC_ST_CLAIMED
           (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_CLAIMED) 1))
         (wasm/set! off (bitmap_alloc page))
         (wasm/when (wasm/> off 0) (wasm/return off))
         -2))

     (wasm/defn alloc_block [class_idx]
       (wasm/when (wasm/bit-or (wasm/< class_idx 0)
                         (wasm/>= class_idx (wasm/global-get CLASS_COUNT)))
         (wasm/return -1))
       (wasm/when (wasm/= class_idx (wasm/global-get OVERFLOW_CLASS))
         ;; Class 15 is served by coalesc_alloc_in_page, not here.
         (wasm/return -1))
       ;; L03 C1: unset id -> shared atomic path (never adopts, never
       ;; owns). Set id -> owned path.
       ;; P, 2026-12-09: alloc_current_thread_id's global read and track_alloc_bump's ON test written here (the call
       ;; runs only when tracking is on, as its body's own first test made it)
       (wasm/let [r :- :i32 (wasm/if (wasm/zero? (wasm/global-get ThreadUnsafe_ALLOC_CURRENT_THREAD_ID))
                              (alloc_block_shared class_idx)
                              (alloc_block_owned class_idx))]
         (wasm/when (wasm/> r 0)
           (wasm/when (wasm/global-get ThreadUnsafe_ALLOC_TRACK_ON) (track_alloc_bump class_idx)))
         ;; THE TALLY's allocation log (tally.vs): a block handed out while this instance's write attempt has its log open
         ;; is noted there — a lost attempt frees the ones no holder took
         (wasm/when (wasm/> r 0) (tl_log_note r))
         r))

     ;; ============================================================
     ;; Per-thread allocator surface (eve's thread allocator).
     ;;
     ;; The single-thread `alloc_block` above maintains a shared
     ;; `cur_page` table per class — not race-free under concurrent
     ;; allocation. These exports let a per-thread host ThreadAllocator
     ;; drive its own page lifecycle without sharing bitmap state:
     ;;
     ;;   alloc_page_for_thread(class_idx, page_size, owner_id)
     ;;     Claims a region (1 MB minimum) and initializes a page
     ;;     header v2 with the caller's owner_id stamped at PHV2_OWNER.
     ;;     Returns the page offset or -1 (class oob) / -2 (layout fail).
     ;;     The caller becomes the exclusive allocator on this page —
     ;;     subsequent bitmap_alloc_in_page / bitmap_free_in_page are
     ;;     owner-only (no atomics); cross-thread frees route through
     ;;     a return queue (RQ2, above).
     ;;
     ;;   bitmap_alloc_in_page(page_off)
     ;;     Owner-only. Scans the page's bitmap for a free bit, sets
     ;;     it, returns the block's absolute offset, or -1 if full.
     ;;
     ;;   bitmap_free_in_page(page_off, block_off)
     ;;     Owner-only. Clears the bitmap bit corresponding to the
     ;;     passed-in block. Returns 1 on success, 0 on double-free
     ;;     (bit was already clear).
     ;;
     ;;   read_page_owner(page_off)
     ;;     Reads the current owner_id at PHV2_OWNER. Used by the host for
     ;;     orphan detection + adoption CAS (see Orphan adoption).
     ;;
     ;; These match eve's ownerBitmapAlloc / ownerBitmapFree / page.owner
     ;; (host side: kernel_thread_alloc.vs).
     ;; ============================================================

     (wasm/defn alloc_page_for_thread
         [class_idx page_size owner_id]
       (wasm/when (wasm/bit-or (wasm/< class_idx 0)
                         (wasm/>= class_idx (wasm/global-get CLASS_COUNT)))
         (wasm/return -1))
       (wasm/when (wasm/= class_idx (wasm/global-get OVERFLOW_CLASS))
         ;; Coalescing class follows its own layout (slice A.6) —
         ;; this path is bitmap-only.
         (wasm/return -1))
       (wasm/let [block_size :- :i32 (class_to_block_size class_idx)
               region :- :i32 0
               ;; L03 U5: graduated page sizes. page_size is one of
               ;; {65536, 262144, 1048576} (the caller picks from the
               ;; instance's directory count); anything else clamps to
               ;; REGION_SIZE. Sub-pages share one claimed region (U5).
               ps :- :i32 page_size
               n_sub :- :i32 1
               k :- :i32 0
               sub :- :i32 0
               ;; layout temporaries
               no_queue :- :i32 0
               total_blocks :- :i32 0
               bmb :- :i32 0
               bm_off :- :i32 (wasm/global-get PAGE_HDR_SIZE)
               data_off :- :i32 0]
         (wasm/when (wasm/< block_size 0) (wasm/return -1))
         ;; ps is clamped to REGION_SIZE only when it is NONE of the three
         ;; sub-page sizes (L03 B1: the clamp was an `or` of three `not=`s —
         ;; true for every ps — so every page was 1 MB).
         (wasm/when (wasm/bit-and (wasm/not= ps 65536)
                             (wasm/bit-and (wasm/not= ps 262144)
                                           (wasm/not= ps 1048576)))
           (wasm/set! ps (wasm/global-get REGION_SIZE)))
         ;; Memory-ceiling sentinel from claim_region → this fn's own
         ;; documented -1 failure code (never a trap).
         (wasm/set! region (claim_region))
         (wasm/when (wasm/< region 0) (wasm/return -1))
         ;; C12 (round 4, the M9c ruling): EVERY page an instance with an
         ;; allocator id mints is laid out with its return queue, whatever
         ;; its class and size — layout_blocks finds the largest block count
         ;; that fits the page with both bitmaps (the allocation bitmap and
         ;; the pending-free bitmap, capacity = the block count). Only an
         ;; instance with NO allocator id (owner 0, C1) mints a page with no
         ;; queue: whole 1 MB, nobody exists to drain it. Orphan sub-pages
         ;; (k > 0) of an owned mint carry the queue too (adoptable,
         ;; drainable — U5).
         (wasm/when (wasm/zero? owner_id)
           (wasm/set! no_queue 1)
           (wasm/set! ps (wasm/global-get REGION_SIZE)))
         (wasm/if no_queue
           (wasm/set! total_blocks (max_blocks_for block_size ps 0))
           (wasm/set! total_blocks (layout_blocks block_size ps)))
         (wasm/when (wasm/zero? total_blocks) (wasm/return -2))
         (wasm/set! bmb (bm_bytes_for total_blocks))
         ;; the descriptor columns (five 4-byte columns per block) end at data_off, after the queue; their region,
         ;; desc_bytes_for(total_blocks), is a multiple of 16 (its pad before the columns), so data_off is 16-aligned — every
         ;; block 16-aligned (L00's invariant; main's binding-door lane, 2026-10-24, met the unrounded case: the linker's stage block
         ;; came 4-aligned and fd_filestat_get trapped on it; the pad is the same fix, placed before the table)
         (wasm/set! data_off (wasm/+ (wasm/+ (wasm/+ bm_off bmb)
                                             (wasm/if no_queue 0 (ret_bytes_for total_blocks)))
                                     (desc_bytes_for total_blocks)))
         ;; Lay out the sub-pages (U5): the first carries owner_id, the
         ;; rest are ORPHAN (owner 0, adoptable, queued). Each sub-page
         ;; gets its own PHV2 header with PHV2_PAGE_SIZE = ps, magic
         ;; published last per sub-page.
         (wasm/set! n_sub (wasm/div-u (wasm/global-get REGION_SIZE) ps))
         (wasm/set! k 0)
         (wasm/block laid
           (wasm/loop lay
             (wasm/br-if laid (wasm/>=u k n_sub))
             (wasm/set! sub (wasm/+ region (wasm/* k ps)))
             (page_init sub class_idx block_size ps
                        total_blocks bm_off data_off
                        (wasm/if (wasm/zero? k) owner_id 0)
                        no_queue)
             (wasm/set! k (wasm/+ k 1))
             (wasm/br lay)))
         ;; Return the first sub-page (the caller's page).
         region))

     (wasm/defn bitmap_alloc_in_page [page]
       ;; Owner-only: plain loads/stores, no atomics. The caller must
       ;; own the page (PHV2_OWNER == its allocator id) and the page
       ;; must have a return queue (page_no_queue is 0: every foreign free
       ;; is queued, never a clear in place) — then
       ;; no other thread touches this bitmap and the CAS is pure
       ;; overhead. Same next-fit order and FULL protocol as
       ;; bitmap_alloc, so the two are interchangeable block-for-block.
       (wasm/let [bm_off :- :i32 (read_bm_off page)
               data_off :- :i32 (read_data_off page)
               total_blocks :- :i32 (read_total_blocks page)
               block_size :- :i32 (read_block_size page)
               total_words :- :i32 (wasm/shr-u (wasm/+ total_blocks 31) 5)
               abs_bm :- :i32 (wasm/+ page bm_off)
               cur_addr :- :i32 (wasm/+ page (wasm/global-get PHV2_NEXT_FIT))
               start :- :i32 0
               wi :- :i32 0
               seen :- :i32 0
               word_addr :- :i32 0
               w :- :i32 0
               bit :- :i32 0
               mask :- :i32 0
               block_idx :- :i32 0]
         (wasm/set! start (wasm/i32-load cur_addr :memory data))
         ;; FULL since the last free: one load, no walk.
         (wasm/when (wasm/< start 0) (wasm/return -1))
         (wasm/when (wasm/>=u start total_words) (wasm/set! start 0))
         (wasm/set! wi start)
         (wasm/block full
           (wasm/loop scan_word
             (wasm/br-if full (wasm/>=u seen total_words))
             (wasm/set! word_addr (wasm/+ abs_bm (wasm/shl wi 2)))
             (wasm/block next_word
               ;; Plain snapshot: only the owner writes this word.
               (wasm/set! w (wasm/i32-load word_addr :memory data))
               ;; Word full (all 32 bits set) -> move to next word.
               (wasm/br-if next_word (wasm/= w -1))
               ;; Find the lowest clear bit in the snapshot.
               (wasm/set! bit 0)
               (wasm/block found_bit
                 (wasm/loop scan_bit
                   (wasm/br-if next_word (wasm/>=u bit 32))
                   (wasm/set! mask (wasm/shl 1 bit))
                   (wasm/br-if found_bit (wasm/zero? (wasm/bit-and w mask)))
                   (wasm/set! bit (wasm/+ bit 1))
                   (wasm/br scan_bit)))
               (wasm/set! block_idx (wasm/+ (wasm/shl wi 5) bit))
               ;; Padding bit past total_blocks (last word only) ->
               ;; no block in this word; the wrap continues at word 0.
               (wasm/br-if next_word (wasm/>=u block_idx total_blocks))
               ;; Claim the bit with a plain store. No CAS: the owner
               ;; is the only writer.
               (wasm/i32-store word_addr (wasm/bit-or w mask) :memory data)
               (wasm/i32-store cur_addr wi :memory data)
               (wasm/global-set ThreadUnsafe_ALLOC_ST_PLAIN
                 (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_PLAIN) 1))
               (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data) (w7dbg_trace (wasm/+ page (wasm/+ data_off
                                              (wasm/* block_idx block_size)))
                            block_size 1))
               (wasm/return (wasm/+ page (wasm/+ data_off
                                              (wasm/* block_idx block_size)))))
             (wasm/set! seen (wasm/+ seen 1))
             (wasm/set! wi (wasm/+ wi 1))
             (wasm/when (wasm/>=u wi total_words) (wasm/set! wi 0))
             (wasm/br scan_word)))
         ;; A full wrap found no clear bit: mark FULL with a plain
         ;; store (owner-only). A concurrent foreign free queues (it
         ;; never touches the bitmap), so unlike the atomic path no
         ;; free can race this store — the drain moves the cursor.
         (wasm/i32-store cur_addr -1 :memory data)
         -1))

     (wasm/defn bitmap_free_in_page [page block_off]
       (wasm/let [bm_off :- :i32 (read_bm_off page)
               data_off :- :i32 (read_data_off page)
               block_size :- :i32 (read_block_size page)
               abs_bm :- :i32 (wasm/+ page bm_off)
               block_idx :- :i32 0
               word_idx :- :i32 0
               bit :- :i32 0
               mask :- :i32 0
               word_addr :- :i32 0
               prev :- :i32 0]
         ;; block_idx = (block_off - (page + data_off)) / block_size
         (wasm/set! block_idx
           (wasm/if (wasm/bit-and (wasm/not= block_size 0) (wasm/= (wasm/bit-and block_size (wasm/- block_size 1)) 0))
             (wasm/shr-u (wasm/- block_off (wasm/+ page data_off)) (wasm/i32-ctz block_size))
             (wasm/div-u (wasm/- block_off (wasm/+ page data_off)) block_size)))
         (wasm/set! word_idx (wasm/shr-u block_idx 5))
         (wasm/set! bit (wasm/bit-and block_idx 31))
         (wasm/set! mask (wasm/shl 1 bit))
         (wasm/set! word_addr (wasm/+ abs_bm (wasm/shl word_idx 2)))
         ;; U1-K: atomically clear the bit in the whole word. rmw.and
         ;; returns the pre-op value, so the double-free check (bit was
         ;; already clear) is preserved without a CAS loop, and a
         ;; concurrent alloc/free on a DIFFERENT bit of the same word
         ;; cannot tear the byte.
         ;; Idempotent: if the bit was clear, w & ~mask == w (no memory
         ;; change).
         (wasm/set! prev (wasm/atomic-rmw-and :i32 word_addr (wasm/bit-xor mask -1)))
         (wasm/when (wasm/zero? (wasm/bit-and prev mask))
           ;; Bit was already clear — double-free.
           (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data) (w7dbg_trace block_off block_size 7))
           (wasm/return 0))
         ;; Next-fit: send the page's cursor to the freed word (clears
         ;; FULL; see bitmap_alloc). Header state, out of band.
         (wasm/atomic-store :i32 (wasm/+ page (wasm/global-get PHV2_NEXT_FIT)) word_idx)
         ;; The block keeps its bytes untouched (an epoch-pinned reader
         ;; may still hold it); the builder overwrites it (rule 12).
         ;; The free-list push (if any) is the caller's job:
         ;; free_on_owned_page pushes, the atomic paths do not.
         (wasm/global-set ThreadUnsafe_ALLOC_ST_ATOMIC
           (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_ATOMIC) 1))
         (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data) (w7dbg_trace block_off block_size 3))
         1))

     (wasm/defn read_page_owner [page]
       ;; Atomic load: the contract is concurrent orphan detection +
       ;; adoption CAS (see try_adopt_page). A plain load here would be
       ;; a data race against release_page_ownership's atomic store
       ;; and try_adopt_page's CAS.
       (wasm/atomic-load :i32 (wasm/+ page (wasm/global-get PHV2_OWNER))))

     ;; rt_kstat_header_u32 / rt_kstat_page_owner — L02 observability
     ;; hooks for the slab-header registry tests (program_runtime.vs
     ;; rows vs.core/rt-kstat-header-u32, vs.core/rt-kstat-page-owner).
     ;; Read-only. $off is a region-0 cell for the first; a block
     ;; offset for the second (page found the free_block_off way).
     (wasm/defn rt_kstat_header_u32 [off]
       (wasm/i32-load off :memory data))

     ;; rt_kstat_page_owner(off) → the PHV2_OWNER of the page holding off, or -1 for an off on no allocator page (below the
     ;; slab header, past the memory, a region with no PAGE_MAGIC: alloc_page_at) — never that region's payload read as an
     ;; owner word (A0's arbitration, 2026-10-24)
     (wasm/defn rt_kstat_page_owner [off]
       ;; alloc_page_at → page_of: the SUB-page's own header (a region holds 64 KB / 256 KB
       ;; sub-pages whose owners differ from the region's first page).
       (wasm/let [page :- :i32 (alloc_page_at off)]
         (wasm/when (wasm/zero? page) (wasm/return -1))
         (read_page_owner page)))

     ;; ============================================================
     ;; Return queue accessors.
     ;;
     ;; read_page_rq_off  — where's the queue region for a page? (page_init:
     ;;                      bm_off + bm_bytes.) 0 = the page has NO inline
     ;;                      queue (class 15, or main's layout, version < 3).
     ;; rq_push           — atomically push a block offset onto the
     ;;                      queue. Returns 1 on success, 0 if the
     ;;                      queue is full. Safe to call concurrently
     ;;                      from any thread.
     ;; rq_read_write     — read the write cursor (owner uses this
     ;;                      as the drain endpoint).
     ;; rq_read_read      — read the read cursor. Owner writes it
     ;;                      via rq_set_read after draining.
     ;; rq_set_read       — write read cursor (owner only).
     ;; rq_entry_at       — read the i32 entry at a slot index.
     ;; ============================================================

     ;; The header cell as written (page_init, the class-15 initializer, the legacy formatter write it; this is its
     ;; only reader besides the kstat receipt). Everything else asks read_page_rq_off.
     (wasm/defn- page_rq_off_cell [page]
       (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_RQ_OFF)) :memory data))

     ;; read_page_rq_off(page) -> the queue region's offset in the page, or 0 when the page has NO inline return queue:
     ;; class 15, a header version below PAGE_QUEUE_MIN_VERSION, or a layout whose DATA_OFF - RQ_OFF cannot hold a
     ;; queue header and one entry (main's pages, RQ_OFF == DATA_OFF: the "queue" is block 0's bytes).
     ;; P, 2026-12-09: page_rq_off_cell and read_data_off written out (the same two loads) — every allocation asks this
     ;; (drain_page_if_queued: 1.12 % of stored-map2's loop on pair 220fc409133a1236, /dev/shm/p-prof/Gsm.data)
     (wasm/defn read_page_rq_off [page]
       (wasm/let [rq_off :- :i32 (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_RQ_OFF)) :memory data)]
         (wasm/when (wasm/< (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_VERSION)) :memory data)
                            (wasm/global-get PAGE_QUEUE_MIN_VERSION))
           (wasm/return 0))
         (wasm/when (wasm/< (wasm/- (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_DATA_OFF)) :memory data) rq_off)
                            (wasm/+ (wasm/global-get RQ2_HEADER_SIZE)
                                    (wasm/global-get RQ2_ENTRY_SIZE)))
           (wasm/return 0))
         rq_off))

     (wasm/defn rq_push [rq_abs entry_off]
       ;; Atomically push a block offset onto the queue. Returns 1 on
       ;; success, 0 if the queue is full. Safe to call concurrently
       ;; from any thread (MPSC: many pushers, one owner-drainer).
       ;;
       ;; L03 C14: the slot is reserved ONLY by a CAS that fails closed.
       ;; The loop loads w (write) and rc (read); it refuses with NO
       ;; write when w - rc >= cap, else CASes write w -> w+1 and, on
       ;; winning, publishes the entry with ONE plain store of
       ;; entry|RQ_ENTRY_READY. There is no atomic-rmw-add and no
       ;; rollback, so no reserved slot is ever left unpublished (a
       ;; reserved-but-unpublished slot would stall rq_drain and let a
       ;; later pusher overwrite a live entry — the re-check's missed
       ;; item 4). The drainer stops at the first slot without the
       ;; ready bit and clears each slot after processing, so a
       ;; wraparound reuse never sees a stale ready bit. (Block offsets
       ;; are < 2^31, so the sign bit is free.)
       (wasm/let [cap :- :i32
                 (wasm/i32-load (wasm/+ rq_abs (wasm/global-get RQ2_CAPACITY))
                             :memory data)
               w :- :i32 0
               rc :- :i32 0
               slot_off :- :i32 0]
         (wasm/when (wasm/<= cap 0) (wasm/return 0))
         (wasm/block done
           (wasm/loop retry
             (wasm/set! w (wasm/atomic-load :i32
                            (wasm/+ rq_abs (wasm/global-get RQ2_WRITE_CURSOR))))
             (wasm/set! rc (wasm/atomic-load :i32
                             (wasm/+ rq_abs (wasm/global-get RQ2_READ_CURSOR))))
             ;; Fail closed: refuse with no write when full.
             (wasm/br-if done (wasm/>= (wasm/- w rc) cap))
             ;; Reserve the slot by CAS; on a lost race, retry.
             (wasm/br-if retry
               (wasm/not= (wasm/atomic-rmw-cas :i32
                             (wasm/+ rq_abs (wasm/global-get RQ2_WRITE_CURSOR))
                             w (wasm/+ w 1))
                          w))
             (wasm/set! slot_off
               (wasm/+ rq_abs (wasm/+ (wasm/global-get RQ2_HEADER_SIZE)
                                (wasm/* (wasm/rem-u w cap)
                                     (wasm/global-get RQ2_ENTRY_SIZE)))))
             (wasm/i32-store slot_off
                          (wasm/bit-or entry_off (wasm/global-get RQ_ENTRY_READY))
                          :memory data)
             (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data) (w7dbg_trace entry_off 0 6))
             (wasm/return 1)))
         0))

     (wasm/defn rq_read_write [rq_abs]
       (wasm/atomic-load :i32 (wasm/+ rq_abs (wasm/global-get RQ2_WRITE_CURSOR))))

     (wasm/defn rq_read_read [rq_abs]
       (wasm/i32-load (wasm/+ rq_abs (wasm/global-get RQ2_READ_CURSOR)) :memory data))

     (wasm/defn rq_set_read {:return :none} [rq_abs new_read]
       (wasm/i32-store (wasm/+ rq_abs (wasm/global-get RQ2_READ_CURSOR))
                    new_read :memory data))

     (wasm/defn rq_entry_at [rq_abs slot_idx]
       (wasm/let [cap :- :i32
                 (wasm/i32-load (wasm/+ rq_abs (wasm/global-get RQ2_CAPACITY))
                             :memory data)
               slot_off :- :i32
                 (wasm/+ rq_abs (wasm/+ (wasm/global-get RQ2_HEADER_SIZE)
                                  (wasm/* (wasm/rem-u slot_idx cap)
                                       (wasm/global-get RQ2_ENTRY_SIZE))))]
         ;; Mask the publish bit: readers see the logical block offset.
         (wasm/bit-and (wasm/i32-load slot_off :memory data)
                       (wasm/bit-xor (wasm/global-get RQ_ENTRY_READY) -1))))

     ;; ============================================================
     ;; ret_push — the bitmap classes' foreign free (L03 round 4, C12/C14).
     ;; Sets the pending bit of the block `off` in the queue of `page` (the
     ;; caller checked page_has_queue): an atomic OR of the block's bit in
     ;; the pending bitmap; then an atomic OR of the word's bit in the
     ;; summary, UNCONDITIONALLY (L03 round 5, M-R3-3 (i): the OR is
     ;; idempotent on a set bit, and a pusher that dies between the two ORs
     ;; leaves the word non-empty with its summary bit clear — which the
     ;; old "only the pusher that saw an empty word sets the summary" rule
     ;; could never repair; now ANY later push into the word repairs it. Cost:
     ;; one more atomic RMW per accepted push instead of one per first-bit-
     ;; in-word, contended only on the summary word, which sits in the
     ;; queue header of the page and is 1 bit per 32 pending words);
     ;; then ONE atomic add of 1 on write. The bit is set BEFORE the count
     ;; moves, so a double free (the bit already set: the OR returns the old
     ;; word) is refused before anything is counted and no count is ever
     ;; rolled back; the drain reads write only as "is there anything new
     ;; to look for" (ret_drain's gate). Answers 1 (accepted), 0 (a
     ;; double free, or an offset past the page's last block). It cannot
     ;; refuse for want of room: capacity is the block count. Safe from any
     ;; thread, concurrently with the owner's ret_drain (which takes whole
     ;; words by exchange: a bit set after the exchange is the next drain's).
     ;; ============================================================
     (wasm/defn- ret_push [page off]
       (wasm/let [rq :- :i32 (wasm/+ page (read_page_rq_off page))
               total :- :i32 (read_total_blocks page)
               idx :- :i32 (wasm/div-u (wasm/- off (wasm/+ page (read_data_off page)))
                                       (read_block_size page))
               wi :- :i32 (wasm/shr-u idx 5)
               mask :- :i32 (wasm/shl 1 (wasm/bit-and idx 31))
               old :- :i32 0]
         (wasm/when (wasm/>=u idx total) (wasm/return 0))
         ;; THE DESCRIPTOR'S SHARE OF A FOREIGN FREE (the descriptor-table spike): the freeing thread has already reset
         ;; the block's management record itself (free_block_off -> tl_forget: its COUNT, flags and SIDE words, one RMW
         ;; each on the block's own descriptor — none is owner-private); here it marks the block PENDING, BEFORE the pending
         ;; bit is published, so the owner's drain, which clears it, can never run first. The queue keeps its own job:
         ;; carrying the free to the owner, whose drain alone writes the allocation bitmap. Neighbour-only: one
         ;; descriptor, the block's own (a double free stores PENDING over PENDING and is refused below)
         (alloc_desc_status page idx (wasm/global-get STATUS_PENDING))
         (wasm/set! old (wasm/atomic-rmw-or :i32
                          (wasm/+ (wasm/+ rq (ret_pending_off total)) (wasm/shl wi 2))
                          mask))
         (wasm/when (wasm/not= (wasm/bit-and old mask) 0) (wasm/return 0))
         (wasm/drop (wasm/atomic-rmw-or :i32
                      (wasm/+ (wasm/+ rq (wasm/global-get RQ2_HEADER_SIZE))
                              (wasm/shl (wasm/shr-u wi 5) 2))
                      (wasm/shl 1 (wasm/bit-and wi 31))))
         (wasm/drop (wasm/atomic-rmw-add :i32
                      (wasm/+ rq (wasm/global-get RQ2_WRITE_CURSOR)) 1))
         1))

     (wasm/defn page_of [off]
       (wasm/let [region :- :i32 (wasm/+ (wasm/global-get HEADER_SIZE)
                                   (wasm/bit-and (wasm/- off (wasm/global-get HEADER_SIZE))
                                                 (wasm/- 0 (wasm/global-get REGION_SIZE))))
               magic :- :i32 (wasm/i32-load
                               (wasm/+ region (wasm/global-get PHV2_MAGIC))
                               :memory data)
               s :- :i32 0]
         (wasm/when (wasm/not= magic (wasm/global-get PAGE_MAGIC))
           (wasm/return region))
         (wasm/set! s (wasm/i32-load
                        (wasm/+ region (wasm/global-get PHV2_PAGE_SIZE))
                        :memory data))
         ;; One of the three sub-page sizes (64K, 256K, 1M): address the
         ;; sub-page by its own header. Anything else: a legacy 1 MB
         ;; page, answered by its region base.
         (wasm/when (wasm/bit-or (wasm/= s 65536)
                            (wasm/bit-or (wasm/= s 262144)
                                         (wasm/= s 1048576)))
           (wasm/return
             (wasm/+ region (wasm/bit-and (wasm/- off region) (wasm/- 0 s)))))
         region))

     ;; alloc_page_at(off) → the allocator page holding off (page_of's answer, sub-page aware), or 0 when off is on NO
     ;; allocator page: below the slab header, past the memory, or a region whose page_of base carries no PAGE_MAGIC — a
     ;; program's static constant (a string literal's block in the template's data, which a v3 slot names where v2 embedded
     ;; the value) or a run past 960 KB (alloc_sized's claimed regions). The QUERIES' page (A0's arbitration, 2026-10-24):
     ;; alloc_kstat_block_free, rt_kstat_page_owner, alloc_page_info and tally.vs alloc_page_label answer "no page" from a
     ;; 0 here and never read such a region's payload as a header. page_init stamps PAGE_MAGIC on every page and sub-page it
     ;; mints, so every allocator block passes (free_block_off_dispatch makes the same magic test inline)
     (wasm/defn- alloc_page_at [off]
       (wasm/let [page :- :i32 0]
         (wasm/when (wasm/<u off (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         (wasm/when (wasm/>u off (wasm/- (wasm/* (wasm/memory-size) 65536) 32)) (wasm/return 0))
         (wasm/set! page (page_of off))
         (wasm/when (wasm/not= (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_MAGIC)) :memory data)
                               (wasm/global-get PAGE_MAGIC))
           (wasm/return 0))
         page))

     ;; ============================================================
     ;; Per-instance owned-page directory + free lists (L03 U1/U2).
     ;; ============================================================

     ;; region_sub_size [region] -> the sub-page size S of a region:
     ;; the region-base header's PHV2_PAGE_SIZE when it is one of
     ;; {65536, 262144, 1048576} on a PAGE_MAGIC page, else REGION_SIZE
     ;; (legacy and foreign regions are one 1 MB page).
     (wasm/defn- region_sub_size [region]
       (wasm/let [magic :- :i32 (wasm/atomic-load :i32
                                  (wasm/+ region (wasm/global-get PHV2_MAGIC)))
               s :- :i32 0]
         (wasm/when (wasm/not= magic (wasm/global-get PAGE_MAGIC))
           (wasm/return (wasm/global-get REGION_SIZE)))
         (wasm/set! s (wasm/i32-load
                        (wasm/+ region (wasm/global-get PHV2_PAGE_SIZE))
                        :memory data))
         (wasm/when (wasm/bit-or (wasm/= s 65536)
                            (wasm/bit-or (wasm/= s 262144)
                                         (wasm/= s 1048576)))
           (wasm/return s))
         (wasm/global-get REGION_SIZE)))

     ;; Alloc-tracking counters (L03 U4, C28; model-migration V09): counter k is A<k> for k < 16 (allocations of class k),
     ;; F<k-16> for 16 <= k < 32 (frees of class k-16) — wasm globals, so a bump is a global read and a global write, no
     ;; memory. One global load + branch per site while disarmed (the W7DBG doctrine).
     (wasm/defn- track_get [k]
       (wasm/when (wasm/= k 0) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_A0)))
       (wasm/when (wasm/= k 1) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_A1)))
       (wasm/when (wasm/= k 2) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_A2)))
       (wasm/when (wasm/= k 3) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_A3)))
       (wasm/when (wasm/= k 4) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_A4)))
       (wasm/when (wasm/= k 5) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_A5)))
       (wasm/when (wasm/= k 6) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_A6)))
       (wasm/when (wasm/= k 7) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_A7)))
       (wasm/when (wasm/= k 8) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_A8)))
       (wasm/when (wasm/= k 9) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_A9)))
       (wasm/when (wasm/= k 10) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_A10)))
       (wasm/when (wasm/= k 11) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_A11)))
       (wasm/when (wasm/= k 12) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_A12)))
       (wasm/when (wasm/= k 13) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_A13)))
       (wasm/when (wasm/= k 14) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_A14)))
       (wasm/when (wasm/= k 15) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_A15)))
       (wasm/when (wasm/= k 16) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_F0)))
       (wasm/when (wasm/= k 17) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_F1)))
       (wasm/when (wasm/= k 18) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_F2)))
       (wasm/when (wasm/= k 19) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_F3)))
       (wasm/when (wasm/= k 20) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_F4)))
       (wasm/when (wasm/= k 21) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_F5)))
       (wasm/when (wasm/= k 22) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_F6)))
       (wasm/when (wasm/= k 23) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_F7)))
       (wasm/when (wasm/= k 24) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_F8)))
       (wasm/when (wasm/= k 25) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_F9)))
       (wasm/when (wasm/= k 26) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_F10)))
       (wasm/when (wasm/= k 27) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_F11)))
       (wasm/when (wasm/= k 28) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_F12)))
       (wasm/when (wasm/= k 29) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_F13)))
       (wasm/when (wasm/= k 30) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_F14)))
       (wasm/when (wasm/= k 31) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_TRACK_F15)))
       0)

     (wasm/defn- track_set {:return :none} [k v]
       (wasm/when (wasm/= k 0) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_A0 v) (wasm/return)))
       (wasm/when (wasm/= k 1) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_A1 v) (wasm/return)))
       (wasm/when (wasm/= k 2) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_A2 v) (wasm/return)))
       (wasm/when (wasm/= k 3) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_A3 v) (wasm/return)))
       (wasm/when (wasm/= k 4) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_A4 v) (wasm/return)))
       (wasm/when (wasm/= k 5) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_A5 v) (wasm/return)))
       (wasm/when (wasm/= k 6) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_A6 v) (wasm/return)))
       (wasm/when (wasm/= k 7) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_A7 v) (wasm/return)))
       (wasm/when (wasm/= k 8) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_A8 v) (wasm/return)))
       (wasm/when (wasm/= k 9) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_A9 v) (wasm/return)))
       (wasm/when (wasm/= k 10) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_A10 v) (wasm/return)))
       (wasm/when (wasm/= k 11) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_A11 v) (wasm/return)))
       (wasm/when (wasm/= k 12) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_A12 v) (wasm/return)))
       (wasm/when (wasm/= k 13) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_A13 v) (wasm/return)))
       (wasm/when (wasm/= k 14) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_A14 v) (wasm/return)))
       (wasm/when (wasm/= k 15) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_A15 v) (wasm/return)))
       (wasm/when (wasm/= k 16) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_F0 v) (wasm/return)))
       (wasm/when (wasm/= k 17) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_F1 v) (wasm/return)))
       (wasm/when (wasm/= k 18) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_F2 v) (wasm/return)))
       (wasm/when (wasm/= k 19) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_F3 v) (wasm/return)))
       (wasm/when (wasm/= k 20) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_F4 v) (wasm/return)))
       (wasm/when (wasm/= k 21) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_F5 v) (wasm/return)))
       (wasm/when (wasm/= k 22) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_F6 v) (wasm/return)))
       (wasm/when (wasm/= k 23) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_F7 v) (wasm/return)))
       (wasm/when (wasm/= k 24) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_F8 v) (wasm/return)))
       (wasm/when (wasm/= k 25) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_F9 v) (wasm/return)))
       (wasm/when (wasm/= k 26) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_F10 v) (wasm/return)))
       (wasm/when (wasm/= k 27) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_F11 v) (wasm/return)))
       (wasm/when (wasm/= k 28) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_F12 v) (wasm/return)))
       (wasm/when (wasm/= k 29) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_F13 v) (wasm/return)))
       (wasm/when (wasm/= k 30) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_F14 v) (wasm/return)))
       (wasm/when (wasm/= k 31) (wasm/do (wasm/global-set ThreadUnsafe_ALLOC_TRACK_F15 v) (wasm/return)))
       (wasm/return))

     (wasm/defn- track_alloc_bump {:return :none} [cls]
       (wasm/when (wasm/global-get ThreadUnsafe_ALLOC_TRACK_ON)
         (wasm/when (wasm/bit-and (wasm/>= cls 0) (wasm/< cls 16))
           (track_set cls (wasm/+ (track_get cls) 1)))))

     (wasm/defn- track_free_bump {:return :none} [cls]
       (wasm/when (wasm/global-get ThreadUnsafe_ALLOC_TRACK_ON)
         (wasm/when (wasm/bit-and (wasm/>= cls 0) (wasm/< cls 16))
           (track_set (wasm/+ cls 16) (wasm/+ (track_get (wasm/+ cls 16)) 1)))))

     ;; eh1_stamp(b, aid) — b becomes this instance's EH1 region, owned by aid: the owner, every structure's count (a
     ;; count is that structure's whole live state), then the magic, the word a walk reads first (atomic, after the rest).
     (wasm/defn- eh1_stamp {:return :none} [b aid]
       (wasm/let [c :- :i32 0]
         (wasm/i32-store (wasm/+ b (wasm/global-get EH1_OWNER)) aid :memory data)
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u c 16))
             (wasm/i32-store (wasm/+ b (wasm/+ (wasm/global-get EH1_DIR_OFF) (wasm/* c (wasm/global-get EH1_DIR_STRIDE))))
                             0 :memory data)
             (wasm/i32-store (wasm/+ b (wasm/+ (wasm/global-get EH1_FL_OFF) (wasm/* c (wasm/global-get EH1_FL_STRIDE))))
                             0 :memory data)
             (wasm/set! c (wasm/+ c 1))
             (wasm/br l)))
         (wasm/atomic-store :i32 b (wasm/global-get EH1_MAGIC))
         (wasm/global-set ThreadUnsafe_ALLOC_EH1 b)))

     ;; eh1_base() → this instance's EH1 region, claimed (claim_low) and stamped on first use; 0 when no region can be
     ;; claimed — then every push drops, as a full structure's push always did (a page stays reachable by the region
     ;; walk, a freed block by its clear bit).
     (wasm/defn- eh1_base []
       (wasm/let [b :- :i32 (wasm/global-get ThreadUnsafe_ALLOC_EH1)]
         (wasm/when b (wasm/return b))
         (wasm/set! b (claim_low 1))
         (wasm/when (wasm/< b 0) (wasm/return 0))
         (region_foreign_clear b)   ;; its first word is its own (EH1_MAGIC), and rebuild_owner_state's walk looks for it
         (eh1_stamp b (alloc_current_thread_id))
         b))

     ;; eh1_free(b) — b is no instance's EH1 region any more: the tombstone first (no walk takes it back), then the region
     ;; free list, stamped two epochs behind the lowest pin — no reader was ever handed an address in it (EH1 rule 1), so
     ;; nothing is waited for (eve.vs _pt_release_refused's stamp). A push the list refuses leaves it claimed and
     ;; tombstoned: nothing names it. A LOW REGION is never pushed: the list gives its regions to adopted pages, and no
     ;; page lies below LOW_END. It stays tombstoned — at most the 15 MiB no program used before.
     (wasm/defn- eh1_free {:return :none} [b]
       (wasm/atomic-store :i32 b (wasm/global-get EH1_DEAD))
       (wasm/when (wasm/bit-and (wasm/<u b (wasm/global-get LOW_END))
                                (wasm/not= (wasm/atomic-load :i32 (wasm/global-get LOW_TOP_OFF)) 0))
         (wasm/return))
       (wasm/drop (region_free_push b (wasm/- (retire_min_safe_epoch) 2))))

     ;; eh1_take(b, my) — the walk found b, an EH1 region stamped with my allocator id that is not my own: the region a
     ;; dead run of this id left (W2 adopt), or a second one. With none of my own I take it back (re-stamped: every count
     ;; re-initialized, the dead run's entries named its pages and its lists); else it is freed.
     (wasm/defn- eh1_take {:return :none} [b my]
       (wasm/if (wasm/global-get ThreadUnsafe_ALLOC_EH1)
         (eh1_free b)
         (eh1_stamp b my)))

     ;; eh1_seal_reserve() → this instance's seal reserve (EH1_SEAL_SIZE bytes; eve.vs THE SEAL RESERVE, V06) in its EH1
     ;; region, claimed on first use; 0 when no region can be claimed. An owned instance has its region from its first
     ;; page on, long before an exhaustion engages the reserve.
     (wasm/defn- eh1_seal_reserve []
       (wasm/let [b :- :i32 (eh1_base)]
         (wasm/when (wasm/zero? b) (wasm/return 0))
         (wasm/+ b (wasm/global-get EH1_SEAL_OFF))))

     ;; eh1_dir(cls) → the class's owned-page directory (its count word) in the EH1 region; 0 with no region or a class
     ;; out of range. A read never claims.
     (wasm/defn- eh1_dir [cls]
       (wasm/let [b :- :i32 (wasm/global-get ThreadUnsafe_ALLOC_EH1)]
         (wasm/when (wasm/bit-or (wasm/zero? b) (wasm/>=u cls 16)) (wasm/return 0))
         (wasm/+ b (wasm/+ (wasm/global-get EH1_DIR_OFF) (wasm/* cls (wasm/global-get EH1_DIR_STRIDE))))))

     ;; eh1_push(stk, cap, v) → 1 when v is appended to the count-prefixed array at stk (the entry, then the count that
     ;; covers it); 0 when it is full or there is none.
     (wasm/defn- eh1_push [stk cap v]
       (wasm/let [n :- :i32 0]
         (wasm/when (wasm/zero? stk) (wasm/return 0))
         (wasm/set! n (wasm/i32-load stk :memory data))
         (wasm/when (wasm/>=u n cap) (wasm/return 0))
         (wasm/i32-store (wasm/+ stk (wasm/+ 4 (wasm/* n 4))) v :memory data)
         (wasm/i32-store stk (wasm/+ n 1) :memory data)
         1))

     ;; eh1_pop(stk) → the last entry of the count-prefixed array at stk, the count lowered; 0 when it is empty or there
     ;; is none.
     (wasm/defn- eh1_pop [stk]
       (wasm/let [n :- :i32 0]
         (wasm/when (wasm/zero? stk) (wasm/return 0))
         (wasm/set! n (wasm/i32-load stk :memory data))
         (wasm/when (wasm/zero? n) (wasm/return 0))
         (wasm/set! n (wasm/- n 1))
         (wasm/i32-store stk n :memory data)
         (wasm/i32-load (wasm/+ stk (wasm/+ 4 (wasm/* n 4))) :memory data)))

     ;; eh1_fl(cls) → the class's free list (its count word) in the EH1 region; 0 with no region or a class out of range.
     ;; A read never claims.
     (wasm/defn- eh1_fl [cls]
       (wasm/let [b :- :i32 (wasm/global-get ThreadUnsafe_ALLOC_EH1)]
         (wasm/when (wasm/bit-or (wasm/zero? b) (wasm/>=u cls 16)) (wasm/return 0))
         (wasm/+ b (wasm/+ (wasm/global-get EH1_FL_OFF) (wasm/* cls (wasm/global-get EH1_FL_STRIDE))))))

     ;; dir_push [cls page]: append a page to the class's directory in the EH1 region (claimed on first use), once (a page
     ;; already listed is not listed again: adoption and claim_owned_page both register the same page). A full directory
     ;; (EH1_DIR_CAP pages) or no region drops the push (the page stays usable via the region walk).
     (wasm/defn- dir_push {:return :none} [cls page]
       (wasm/let [blk :- :i32 0
               n :- :i32 0
               i :- :i32 0]
         (wasm/drop (eh1_base))
         (wasm/set! blk (eh1_dir cls))
         (wasm/when (wasm/zero? blk) (wasm/return))
         (wasm/set! n (wasm/i32-load blk :memory data))
         (wasm/block seen
           (wasm/loop sl
             (wasm/br-if seen (wasm/>=u i n))
             (wasm/when (wasm/= (wasm/i32-load (wasm/+ blk (wasm/+ 4 (wasm/* i 4))) :memory data) page)
               (wasm/return))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br sl)))
         (wasm/drop (eh1_push blk (wasm/global-get EH1_DIR_CAP) page))))

     (wasm/defn- dir_count [cls]
       (wasm/let [blk :- :i32 (eh1_dir cls)]
         (wasm/when (wasm/zero? blk) (wasm/return 0))
         (wasm/i32-load blk :memory data)))

     (wasm/defn- dir_get [cls idx]
       (wasm/i32-load (wasm/+ (eh1_dir cls)
                              (wasm/+ 4 (wasm/* idx 4)))
                      :memory data))

     ;; fl_push [cls off]: push a freed offset onto the class's free list in the EH1 region (claimed on first use). The
     ;; caller has already cleared the bit (rule 12: the list is out of band). A full list (EH1_FL_CAP entries) or no
     ;; region drops the push — the bit is clear, so the owned-page search finds the block. (L03 B10's case — the first
     ;; class-14 free becoming the list's own storage — is gone with the class-14 list blocks.)
     ;; P, 2026-12-09: eh1_base's first test (a region claimed: its global non-zero), eh1_fl and eh1_push written out —
     ;; the same claim on first use (eh1_base, called only while the global is 0), the same list address, the same full
     ;; test and stores. MEASURED before on pair 220fc409133a1236, stored-map2 (/dev/shm/p-prof/Gsm.data): eh1_push
     ;; under fl_push 29 of 3,583 samples
     (wasm/defn- fl_push {:return :none} [cls off]
       (wasm/let [stk :- :i32 (wasm/global-get ThreadUnsafe_ALLOC_EH1)
               n :- :i32 0]
         (wasm/when (wasm/zero? stk)
           (wasm/drop (eh1_base))
           (wasm/set! stk (wasm/global-get ThreadUnsafe_ALLOC_EH1)))
         (wasm/when (wasm/bit-or (wasm/zero? stk) (wasm/>=u cls 16)) (wasm/return))
         (wasm/set! stk (wasm/+ stk (wasm/+ (wasm/global-get EH1_FL_OFF) (wasm/* cls (wasm/global-get EH1_FL_STRIDE)))))
         (wasm/set! n (wasm/i32-load stk :memory data))
         (wasm/when (wasm/>=u n (wasm/global-get EH1_FL_CAP)) (wasm/return))
         (wasm/i32-store (wasm/+ stk (wasm/+ 4 (wasm/* n 4))) off :memory data)
         (wasm/i32-store stk (wasm/+ n 1) :memory data)))

     ;; fl_pop [cls] -> off | 0: pop a freed offset and re-set its bit (bitmap_mark_plain: plain, owner-only). The bit
     ;; was cleared when the offset was pushed; setting it here re-marks the block live.
     ;; P, 2026-12-09: eh1_fl and eh1_pop written out (the same list address, the same empty test, the same count store
     ;; and entry load). MEASURED before (as fl_push): eh1_pop and eh1_fl under fl_pop 24 of 3,583 samples
     (wasm/defn- fl_pop [cls]
       (wasm/let [off :- :i32 0
               stk :- :i32 (wasm/global-get ThreadUnsafe_ALLOC_EH1)
               n :- :i32 0]
         (wasm/when (wasm/bit-or (wasm/zero? stk) (wasm/>=u cls 16)) (wasm/return 0))
         (wasm/set! stk (wasm/+ stk (wasm/+ (wasm/global-get EH1_FL_OFF) (wasm/* cls (wasm/global-get EH1_FL_STRIDE)))))
         (wasm/set! n (wasm/i32-load stk :memory data))
         (wasm/when (wasm/zero? n) (wasm/return 0))
         (wasm/set! n (wasm/- n 1))
         (wasm/i32-store stk n :memory data)
         (wasm/set! off (wasm/i32-load (wasm/+ stk (wasm/+ 4 (wasm/* n 4))) :memory data))
         (wasm/when (wasm/zero? off) (wasm/return 0))
         (wasm/global-set ThreadUnsafe_ALLOC_ST_PLAIN
           (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_PLAIN) 1))
         ;; O1(c), b1 2026-11-05: the re-mark is the side effect and runs first, armed or not; only the trace of its
         ;; answer is guarded, so an unarmed pop pays one i32 load for the trace and no call.
         (wasm/let [bs :- :i32 (bitmap_mark_plain off)]
           (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data)
             (w7dbg_trace off bs 1)))
         off))

     ;; bitmap_mark_plain [off] -> block size: set the bitmap bit of the block at off on its page (a plain owner op — the
     ;; page is mine; the bitmap is the page's own allocation index, H4) and answer the page's block size.
     ;; P, 2026-12-09: page_of written out (its region mask, its magic test, its sub-page arm: the same loads in the same
     ;; order, block_size standing in for its s). MEASURED before on pair 220fc409133a1236, stored-map2
     ;; (/dev/shm/p-prof/Gsm.data): page_of under bitmap_mark_plain, 20 of 3,583 samples
     (wasm/defn- bitmap_mark_plain [off]
       (wasm/let [page :- :i32 (wasm/+ (wasm/global-get HEADER_SIZE)
                                       (wasm/bit-and (wasm/- off (wasm/global-get HEADER_SIZE))
                                                     (wasm/- 0 (wasm/global-get REGION_SIZE))))
               bm_off :- :i32 0
               data_off :- :i32 0
               block_size :- :i32 0
               block_idx :- :i32 0
               word_addr :- :i32 0]
         (wasm/when (wasm/= (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_MAGIC)) :memory data)
                            (wasm/global-get PAGE_MAGIC))
           (wasm/set! block_size (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_PAGE_SIZE)) :memory data))
           (wasm/when (wasm/bit-or (wasm/= block_size 65536)
                                   (wasm/bit-or (wasm/= block_size 262144) (wasm/= block_size 1048576)))
             (wasm/set! page (wasm/+ page (wasm/bit-and (wasm/- off page) (wasm/- 0 block_size))))))
         ;; O1(d), b1 2026-11-05: the readers' loads written inline, not three calls.
         (wasm/set! bm_off (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_BM_OFF)) :memory data))
         (wasm/set! data_off (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_DATA_OFF)) :memory data))
         (wasm/set! block_size (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_BLOCK_SIZE)) :memory data))
         (wasm/set! block_idx
           (wasm/if (wasm/bit-and (wasm/not= block_size 0) (wasm/= (wasm/bit-and block_size (wasm/- block_size 1)) 0))
             (wasm/shr-u (wasm/- off (wasm/+ page data_off)) (wasm/i32-ctz block_size))
             (wasm/div-u (wasm/- off (wasm/+ page data_off)) block_size)))
         (wasm/set! word_addr
           (wasm/+ (wasm/+ page bm_off)
                   (wasm/* (wasm/shr-u block_idx 5) 4)))
         (wasm/i32-store word_addr
                      (wasm/bit-or (wasm/i32-load word_addr :memory data)
                                   (wasm/shl 1 (wasm/bit-and block_idx 31)))
                      :memory data)
         block_size))

     ;; drain_my_pages [cls]: on a current-page miss, drain every owned
     ;; page of the class with a non-empty queue (C11). One atomic load
     ;; per page to test write != read.
     (wasm/defn- drain_my_pages {:return :none} [cls]
       (wasm/let [n :- :i32 (dir_count cls)
               i :- :i32 0
               page :- :i32 0
               rq :- :i32 0]
         (wasm/block done
           (wasm/loop lp
             (wasm/br-if done (wasm/>=u i n))
             (wasm/set! page (dir_get cls i))
             (wasm/set! rq (wasm/+ page (read_page_rq_off page)))
             (wasm/when (wasm/not= rq page)
               (wasm/when (wasm/not=
                            (wasm/atomic-load :i32
                              (wasm/+ rq (wasm/global-get RQ2_WRITE_CURSOR)))
                            (wasm/i32-load
                              (wasm/+ rq (wasm/global-get RQ2_READ_CURSOR))
                              :memory data))
                 (wasm/drop (rq_drain page))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br lp)))))

     ;; ============================================================
     ;; Orphan adoption.
     ;;
     ;; When a thread exits it calls release_page_ownership(page) to
     ;; zero PHV2_OWNER — the page becomes an orphan visible to every
     ;; other thread. Another thread adopts by CASing PHV2_OWNER from
     ;; 0 to its own thread_id. Loses the race? Someone else got it;
     ;; try another page. Same protocol as eve's
     ;; releaseThreadPages / _tryAdoptOrphan (PHV2_OWNER CAS loop).
     ;;
     ;;   release_page_ownership(page) → void
     ;;     Atomic store PHV2_OWNER = 0. Caller SHOULD drain the
     ;;     page's RQ first (otherwise pending foreign frees race
     ;;     with the next owner's drain).
     ;;
     ;;   try_adopt_page(page, new_owner) → 1 | 0
     ;;     Atomically CAS PHV2_OWNER from 0 → new_owner. Returns
     ;;     1 on success, 0 if page is already owned (CAS raced).
     ;; ============================================================

     (wasm/defn release_page_ownership {:return :none} [page]
       (wasm/atomic-store :i32
         (wasm/+ page (wasm/global-get PHV2_OWNER)) 0))

     (wasm/defn try_adopt_page [page new_owner]
       (wasm/let [prev :- :i32
                 (wasm/atomic-rmw-cas :i32
                   (wasm/+ page (wasm/global-get PHV2_OWNER)) 0 new_owner)]
         (wasm/when (wasm/zero? prev) (wasm/return 1))
         0))

     ;; ============================================================
     ;; Class-15 coalescing helpers (slice A.6).
     ;;
     ;; All descriptor indices are 0-based; descriptor idx's field lives in that
     ;; field's COLUMN: dt_abs + N * prefix(field) + idx * width(field) +
     ;; sub(field), where N is the page's descriptor count (max_desc, the
     ;; header's TOTAL_BLKS word) and `dt_abs` is the absolute start of the
     ;; columns in $data.
     ;; ============================================================

     ;; desc_col_prefix — the per-entry bytes of the columns before field's column:
     ;; STATUS 0, GEOM (DATA_OFFSET/BLOCK_CAPACITY) 4, DATA_LENGTH 12, LOCK_OWNER 16, BIRTH (LO/HI) 20, EPOCH 28
     (wasm/defn- desc_col_prefix [field]
       (wasm/if (wasm/= field (wasm/global-get DESC_STATUS)) 0
         (wasm/if (wasm/= field (wasm/global-get DESC_DATA_LENGTH)) 12
           (wasm/if (wasm/= field (wasm/global-get DESC_LOCK_OWNER)) 16
             (wasm/if (wasm/= field (wasm/global-get DESC_EPOCH)) 28
               (wasm/if (wasm/bit-or (wasm/= field (wasm/global-get DESC_BIRTH_LO))
                                     (wasm/= field (wasm/global-get DESC_BIRTH_HI)))
                 20
                 4))))))

     ;; desc_col_width — the column's entry width: GEOM and BIRTH entries are 8 bytes, the rest 4
     (wasm/defn- desc_col_width [field]
       (wasm/if (wasm/bit-or (wasm/bit-or (wasm/= field (wasm/global-get DESC_DATA_OFFSET))
                                          (wasm/= field (wasm/global-get DESC_BLOCK_CAPACITY)))
                             (wasm/bit-or (wasm/= field (wasm/global-get DESC_BIRTH_LO))
                                          (wasm/= field (wasm/global-get DESC_BIRTH_HI))))
         8 4))

     ;; desc_col_sub — the field's offset within its column entry: BLOCK_CAPACITY and BIRTH_HI sit at +4
     (wasm/defn- desc_col_sub [field]
       (wasm/if (wasm/bit-or (wasm/= field (wasm/global-get DESC_BLOCK_CAPACITY))
                             (wasm/= field (wasm/global-get DESC_BIRTH_HI)))
         4 0))

     (wasm/defn- desc_addr [dt_abs n idx field]
       (wasm/+ dt_abs (wasm/+ (wasm/* n (desc_col_prefix field))
                              (wasm/+ (wasm/* idx (desc_col_width field))
                                      (desc_col_sub field)))))

     (wasm/defn- desc_load [dt_abs n idx field]
       (wasm/i32-load (desc_addr dt_abs n idx field) :memory data))

     (wasm/defn- desc_store {:return :none} [dt_abs n idx field val]
       (wasm/i32-store (desc_addr dt_abs n idx field) val :memory data))

     (wasm/defn- desc_cas [dt_abs n idx field expected desired]
       (wasm/atomic-rmw-cas :i32
         (desc_addr dt_abs n idx field) expected desired))

     ;; the lock is bit 0 of the LOCK_OWNER word; bits 1-8 are the tally's flags (tally.vs DESC_FLAGS), which other
     ;; threads set and clear with atomic ORs and ANDs — so the lock is taken by a CAS that sets bit 0 in the word as
     ;; read (a flag that moved meanwhile fails it: try again) and released by an atomic AND that clears bit 0 alone
     (wasm/defn- try_desc_lock [dt_abs n idx]
       (wasm/let [w :- :i32 (wasm/atomic-load :i32 (desc_addr dt_abs n idx (wasm/global-get DESC_LOCK_OWNER)))]
         (wasm/when (wasm/bit-and w (wasm/global-get LOCK_SENTINEL)) (wasm/return 0))
         (wasm/= (desc_cas dt_abs n idx (wasm/global-get DESC_LOCK_OWNER) w
                           (wasm/bit-or w (wasm/global-get LOCK_SENTINEL)))
                 w)))

     (wasm/defn- unlock_desc {:return :none} [dt_abs n idx]
       (wasm/drop (wasm/atomic-rmw-and :i32 (desc_addr dt_abs n idx (wasm/global-get DESC_LOCK_OWNER))
                                       (wasm/bit-xor (wasm/global-get LOCK_SENTINEL) -1))))

     (wasm/defn- spin_desc_lock [dt_abs n idx max_retries]
       (wasm/let [i :- :i32 0]
         (wasm/block done
           (wasm/loop retry
             (wasm/br-if done (wasm/>u i max_retries))
             (wasm/when (try_desc_lock dt_abs n idx) (wasm/return 1))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br retry)))
         0))

     ;; find_zeroed_slot — linear scan for a ZEROED_UNUSED descriptor
     ;; starting at hint (wrapping). Returns idx or -1.
     (wasm/defn- find_zeroed_slot [dt_abs max_desc hint]
       (wasm/let [count :- :i32 0
               i :- :i32 0]
         (wasm/block done
           (wasm/loop scan
             (wasm/br-if done (wasm/>=u count max_desc))
             (wasm/set! i (wasm/rem-u (wasm/+ hint count) max_desc))
             (wasm/when (wasm/= (desc_load dt_abs max_desc i (wasm/global-get DESC_STATUS))
                          (wasm/global-get STATUS_ZEROED_UNUSED))
               (wasm/return i))
             (wasm/set! count (wasm/+ count 1))
             (wasm/br scan)))
         -1))

     ;; find_desc_by_data_off — scan all descriptors for one whose
     ;; DATA_OFFSET equals target. Returns idx or -1.
     ;; P, 2026-12-09: the two columns' first entries and entry widths once, before the scan — desc_addr is linear in idx
     ;; (dt_abs + n * prefix + idx * width + sub), so entry i of a column is its first entry + i * width: the same two
     ;; plain loads of the same words in the same order, without desc_load / desc_addr / desc_col_prefix / _width / _sub
     ;; per entry (the native engine inlines no call). MEASURED before (pair 220fc409133a1236, /dev/shm/p-prof/Gsd.data):
     ;; under vec-conj's pushes, desc_load 7.5 %, desc_addr 7.0 % and desc_col_width 3.5 % (self) of the row's samples
     (wasm/defn- find_desc_by_data_off [dt_abs max_desc target]
       (wasm/let [i :- :i32 0
               s :- :i32 0
               sa :- :i32 (desc_addr dt_abs max_desc 0 (wasm/global-get DESC_STATUS))
               sw :- :i32 (desc_col_width (wasm/global-get DESC_STATUS))
               oa :- :i32 (desc_addr dt_abs max_desc 0 (wasm/global-get DESC_DATA_OFFSET))
               ow :- :i32 (desc_col_width (wasm/global-get DESC_DATA_OFFSET))]
         (wasm/block done
           (wasm/loop scan
             (wasm/br-if done (wasm/>=u i max_desc))
             (wasm/set! s (wasm/i32-load (wasm/+ sa (wasm/* i sw)) :memory data))
             (wasm/when (wasm/not= s (wasm/global-get STATUS_ZEROED_UNUSED))
               (wasm/when (wasm/= (wasm/i32-load (wasm/+ oa (wasm/* i ow)) :memory data)
                            target)
                 (wasm/return i)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br scan)))
         -1))

     ;; c15_stamp — the BIRTH words of descriptor idx: the write window clock now
     (wasm/defn- c15_stamp {:return :none} [dt_abs n idx]
       (wasm/let [w :- :i64 (wasm/atomic-load :i64 (wasm/global-get WIN_CLOCK_OFF))]
         (desc_store dt_abs n idx (wasm/global-get DESC_BIRTH_LO) (wasm/i32-wrap-i64 w))
         (desc_store dt_abs n idx (wasm/global-get DESC_BIRTH_HI) (wasm/i32-wrap-i64 (wasm/shr-u w 32)))))

     ;; alloc_c15_birth_ge(blk, wlo, whi) → 1 when blk is an ALLOCATED block of a class-15 page (the
     ;; caller has read the page: retire.vs rt_owned_blob) handed out at or after the window clock value
     ;; whi:wlo (unsigned 64 bits), else 0 — a block the descriptor table does not name ALLOCATED is not
     ;; one, so it answers 0 (the caller's conservative answer)
     (wasm/defn- alloc_c15_birth_ge [blk wlo whi]
       (wasm/let [page :- :i32 0
               dt_abs :- :i32 0
               n :- :i32 0
               idx :- :i32 0
               born :- :i64 0
               w :- :i64 0]
         (wasm/when (wasm/<u blk (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         (wasm/set! page (wasm/+ (wasm/global-get HEADER_SIZE)
                           (wasm/* (wasm/div-u (wasm/- blk (wasm/global-get HEADER_SIZE))
                                         (wasm/global-get REGION_SIZE))
                                (wasm/global-get REGION_SIZE))))
         (wasm/when (wasm/not= (read_class_idx page) (wasm/global-get OVERFLOW_CLASS)) (wasm/return 0))
         (wasm/set! dt_abs (wasm/+ page (read_bm_off page)))
         (wasm/set! n (read_total_blocks page))
         (wasm/set! idx (find_desc_by_data_off dt_abs n
                                               (wasm/- blk (wasm/+ page (read_data_off page)))))
         (wasm/when (wasm/< idx 0) (wasm/return 0))
         (wasm/when (wasm/not= (desc_load dt_abs n idx (wasm/global-get DESC_STATUS))
                          (wasm/global-get STATUS_ALLOCATED))
           (wasm/return 0))
         (wasm/set! born (wasm/bit-or (wasm/shl (wasm/i64-extend-i32-u (desc_load dt_abs n idx (wasm/global-get DESC_BIRTH_HI))) 32)
                                   (wasm/i64-extend-i32-u (desc_load dt_abs n idx (wasm/global-get DESC_BIRTH_LO)))))
         (wasm/set! w (wasm/bit-or (wasm/shl (wasm/i64-extend-i32-u whi) 32) (wasm/i64-extend-i32-u wlo)))
         (wasm/>=u born w)))

     ;; coalesc_max_descs_for_page — same sizing as eve's
     ;; coalescMaxDescsForPage. Descriptors get ~1/20 of the
     ;; page; floor by the 32-byte column total; clamp [16, 16384].
     (wasm/defn- coalesc_max_descs_for_page [page_size]
       (wasm/let [budget :- :i32 (wasm/- (wasm/div-u page_size 20) 64)
               n :- :i32 0]
         (wasm/when (wasm/<= budget 0) (wasm/return 16))
         (wasm/set! n (wasm/div-u budget (wasm/global-get DESC_COL_BYTES_C15)))
         (wasm/when (wasm/< n 16) (wasm/return 16))
         (wasm/when (wasm/> n 16384) (wasm/return 16384))
         n))

     ;; coalesc_data_off — aligned data region start for a page
     ;; given max_desc: header + descriptor table + return queue
     ;; (16 + 4*max_desc), aligned to 16 B. Port of
     ;; coalescLayout.dataOffset, extended for the queue (L03 U3).
     (wasm/defn- coalesc_data_off [max_desc]
       (wasm/let [dt_off :- :i32 (wasm/global-get PAGE_HDR_SIZE)
               dt_size :- :i32 (wasm/* max_desc (wasm/global-get DESC_COL_BYTES_C15))
               rq_size :- :i32 (wasm/+ (wasm/global-get RQ2_HEADER_SIZE)
                                  (wasm/* max_desc (wasm/global-get RQ2_ENTRY_SIZE)))
               raw :- :i32 (wasm/+ (wasm/+ dt_off dt_size) rq_size)]
         ;; Align to 16 B.
         (wasm/shl (wasm/shr-u (wasm/+ raw 15) 4) 4)))

     ;; ============================================================
     ;; alloc_coalesc_page — claim a 1 MB region for class 15 use.
     ;; Installs a PHV2 header, descriptor table, and one big FREE
     ;; descriptor covering the whole data region.
     ;; Returns the page offset or -1 on failure.
     ;; ============================================================

     (wasm/defn alloc_coalesc_page [owner_id]
       ;; L03 U3: layout is [header][desc table][return queue][data]:
       ;; the queue (16 + 4*max_desc bytes, capacity max_desc) sits
       ;; between the descriptor table and the data region, and
       ;; PHV2_RQ_OFF names it — class-15 pages gain a queue so a
       ;; foreign free can queue for the owner's drain (C20-C23).
       ;; Pre-layout class-15 pages (RQ_OFF 0) keep the old protocol.
       (wasm/let [region :- :i32 (claim_region)
               page_size :- :i32 (wasm/global-get REGION_SIZE)
               max_desc :- :i32 0
               dt_off :- :i32 (wasm/global-get PAGE_HDR_SIZE)
               rq_off :- :i32 0
               data_off :- :i32 0
               data_size :- :i32 0
               dt_abs :- :i32 0
               i :- :i32 1]
         ;; Memory-ceiling sentinel from claim_region → this fn's own
         ;; documented -1 failure code (never a trap). Checked BEFORE
         ;; any header write, so a refused region is never touched.
         (wasm/when (wasm/< region 0) (wasm/return -1))
         (wasm/set! max_desc (coalesc_max_descs_for_page page_size))
         (wasm/set! rq_off (wasm/+ dt_off (wasm/* max_desc (wasm/global-get DESC_COL_BYTES_C15))))
         (wasm/set! data_off (coalesc_data_off max_desc))
         (wasm/set! data_size (wasm/- page_size data_off))
         (wasm/set! dt_abs (wasm/+ region dt_off))
         ;; Install PHV2 header. class_idx = OVERFLOW_CLASS (15);
         ;; block_size is nominal (1) since class 15 is variable.
         ;; bm_off points at the descriptor table; data_off past it.
         ;; total_blocks holds max_desc (reusing the field for the
         ;; descriptor table size). PAGE_MAGIC is deliberately NOT
         ;; stored in this sequence — it is published LAST, after the
         ;; descriptor fill (see the note at the end of this defn).
         (next_page_cid (wasm/+ region (wasm/global-get PHV2_PAGE_CID)) (wasm/global-get OVERFLOW_CLASS)
                        (wasm/+ region dt_off))
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_CLASS_IDX))
                      (wasm/global-get OVERFLOW_CLASS) :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_BLOCK_SIZE))
                      1 :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_PAGE_SIZE))
                      page_size :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_TOTAL_BLOCKS))
                      max_desc :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_BM_OFF))
                      dt_off :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_DATA_OFF))
                      data_off :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_OWNER))
                      owner_id :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_VERSION))
                      (wasm/global-get PAGE_HEADER_VERSION) :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_LABEL))
                      (alloc_domain_of_id owner_id) :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_RQ_OFF))
                      rq_off :memory data)
         ;; Zero the descriptor columns + queue region (the fill covers
         ;; both; queue cursors and flags start at 0).
         (wasm/memory-fill dt_abs 0 (wasm/- data_off dt_off) :memory data)
         ;; Queue capacity = max_desc (foreign frees can never outrun
         ;; the descriptor count).
         (wasm/i32-store (wasm/+ (wasm/+ region rq_off) (wasm/global-get RQ2_CAPACITY))
                      max_desc :memory data)
         ;; Descriptor 0: one FREE block covering the whole data region.
         ;; (The row form also stored RESERVED -1 here; that word is the BIRTH
         ;; column now — 0 from the fill until c15_stamp, and read only for an
         ;; ALLOCATED descriptor, whose stamp precedes the status store.)
         (desc_store dt_abs max_desc 0 (wasm/global-get DESC_STATUS)
                     (wasm/global-get STATUS_FREE))
         (desc_store dt_abs max_desc 0 (wasm/global-get DESC_DATA_OFFSET) 0)
         (desc_store dt_abs max_desc 0 (wasm/global-get DESC_DATA_LENGTH) 0)
         (desc_store dt_abs max_desc 0 (wasm/global-get DESC_BLOCK_CAPACITY) data_size)
         (desc_store dt_abs max_desc 0 (wasm/global-get DESC_LOCK_OWNER)
                     (wasm/global-get LOCK_UNLOCKED))
         (desc_store dt_abs max_desc 0 (wasm/global-get DESC_EPOCH) 0)
         ;; All remaining descriptors: ZEROED_UNUSED.
         (wasm/block fill_done
           (wasm/loop fill_loop
             (wasm/br-if fill_done (wasm/>=u i max_desc))
             (desc_store dt_abs max_desc i (wasm/global-get DESC_STATUS)
                         (wasm/global-get STATUS_ZEROED_UNUSED))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br fill_loop)))
         ;; Publish PAGE_MAGIC LAST, behind a release fence — the
         ;; page_init discipline (U1-K-CASFIX), load-bearing twice
         ;; over. (1) The page walks key on PAGE_MAGIC, and the region
         ;; is walk-visible from claim_region's REGION_CTR bump, so
         ;; magic-first would expose a half-built header. (2) In a
         ;; keystream build this module's own plain stores are lowered
         ;; and ks_class classifies an address BY the header being
         ;; installed: with PAGE_MAGIC down and the DATA_OFF field
         ;; still 0 (a fresh region), every later header/descriptor
         ;; store classifies as block data and is keystream-XORed —
         ;; magic-first installed a corrupt page whose descriptor
         ;; table no allocation could ever find (measured
         ;; 2026-10-15: coalesc_alloc_in_page on a fresh keystream
         ;; page always refused, and the crypto rows' >10,240 B
         ;; staging trapped through oom_blk). Pre-magic, every store
         ;; above classifies as a raw region and lands plain; the
         ;; magic store below is the one that makes the page — and
         ;; its now-complete header — visible to both.
         (wasm/atomic-fence)
         (wasm/atomic-store :i32 (wasm/+ region (wasm/global-get PHV2_MAGIC))
                         (wasm/global-get PAGE_MAGIC))
         region))

     ;; ============================================================
     ;; coalesc_alloc_in_page — first-fit descriptor scan + split.
     ;;
     ;; size is rounded up to 4-byte alignment. Scans descriptors
     ;; from index 0 (no cursor for simplicity in v1); first FREE
     ;; descriptor with capacity >= size wins. Try-locks the
     ;; descriptor via CAS; rechecks status/capacity post-lock
     ;; (TOCTOU). If remainder >= 32 B, splits into a new
     ;; descriptor. Marks ALLOCATED, returns absolute block offset
     ;; (page + data_off + desc.data_offset).
     ;;
     ;; Returns -1 if no suitable descriptor (page is full).
     ;; ============================================================

     (wasm/defn coalesc_alloc_in_page [page size]
       (wasm/let [size_a :- :i32 (wasm/shl (wasm/shr-u (wasm/+ size 3) 2) 2)
               dt_off :- :i32
                 (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_BM_OFF))
                             :memory data)
               data_off :- :i32
                 (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_DATA_OFF))
                             :memory data)
               max_desc :- :i32
                 (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_TOTAL_BLOCKS))
                             :memory data)
               dt_abs :- :i32 (wasm/+ page dt_off)
               i :- :i32 0
               status :- :i32 0
               capacity :- :i32 0
               cap2 :- :i32 0
               stat2 :- :i32 0
               off :- :i32 0
               remainder :- :i32 0
               split_idx :- :i32 0
               split_stat :- :i32 0]
         (wasm/block done
           (wasm/loop scan
             (wasm/br-if done (wasm/>=u i max_desc))
             (wasm/set! status (desc_load dt_abs max_desc i
                                       (wasm/global-get DESC_STATUS)))
             (wasm/when (wasm/= status (wasm/global-get STATUS_FREE))
               (wasm/set! capacity (desc_load dt_abs max_desc i
                                           (wasm/global-get DESC_BLOCK_CAPACITY)))
               (wasm/when (wasm/>=u capacity size_a)
                 ;; Candidate — try to lock.
                 (wasm/when (try_desc_lock dt_abs max_desc i)
                   ;; Re-check under the lock.
                   (wasm/set! stat2 (desc_load dt_abs max_desc i
                                            (wasm/global-get DESC_STATUS)))
                   (wasm/set! cap2 (desc_load dt_abs max_desc i
                                           (wasm/global-get DESC_BLOCK_CAPACITY)))
                   (wasm/when (wasm/= stat2 (wasm/global-get STATUS_FREE))
                     (wasm/when (wasm/>=u cap2 size_a)
                       (wasm/set! off (desc_load dt_abs max_desc i
                                              (wasm/global-get DESC_DATA_OFFSET)))
                       (wasm/set! remainder (wasm/- cap2 size_a))
                       ;; Split if remainder ≥ 32 B.
                       (wasm/when (wasm/>=u remainder 32)
                         (wasm/set! split_idx
                           (find_zeroed_slot dt_abs max_desc
                             (wasm/rem-u (wasm/+ i 1) max_desc)))
                         (wasm/when (wasm/>= split_idx 0)
                           (wasm/when (try_desc_lock dt_abs max_desc split_idx)
                             (wasm/set! split_stat
                               (desc_load dt_abs max_desc split_idx
                                          (wasm/global-get DESC_STATUS)))
                             (wasm/when (wasm/= split_stat
                                          (wasm/global-get STATUS_ZEROED_UNUSED))
                               (desc_store dt_abs max_desc split_idx
                                           (wasm/global-get DESC_DATA_OFFSET)
                                           (wasm/+ off size_a))
                               (desc_store dt_abs max_desc split_idx
                                           (wasm/global-get DESC_DATA_LENGTH) 0)
                               (desc_store dt_abs max_desc split_idx
                                           (wasm/global-get DESC_BLOCK_CAPACITY)
                                           remainder)
                               ;; (the row form's RESERVED -1 store is gone: that word is the
                               ;; BIRTH column now, read only for an ALLOCATED descriptor)
                               (desc_store dt_abs max_desc split_idx
                                           (wasm/global-get DESC_EPOCH) 0)
                               ;; the remainder's flags start clear (its lock, bit 0, is ours until the unlock)
                               (desc_store dt_abs max_desc split_idx (wasm/global-get DESC_LOCK_OWNER)
                                           (wasm/global-get LOCK_SENTINEL))
                               (desc_store dt_abs max_desc split_idx
                                           (wasm/global-get DESC_STATUS)
                                           (wasm/global-get STATUS_FREE)))
                             (unlock_desc dt_abs max_desc split_idx)
                             ;; Shrink our capacity to size_a.
                             (desc_store dt_abs max_desc i
                                         (wasm/global-get DESC_BLOCK_CAPACITY)
                                         size_a))))
                       ;; the block starts virgin to the tally: DATA_LENGTH is its COUNT (0: unused) and its flags,
                       ;; bits 1-8 of the lock word, start clear (bit 0, the lock, is ours until the unlock)
                       (desc_store dt_abs max_desc i
                                   (wasm/global-get DESC_DATA_LENGTH) 0)
                       (desc_store dt_abs max_desc i (wasm/global-get DESC_LOCK_OWNER)
                                   (wasm/global-get LOCK_SENTINEL))
                       (c15_stamp dt_abs max_desc i)
                       (desc_store dt_abs max_desc i
                                   (wasm/global-get DESC_STATUS)
                                   (wasm/global-get STATUS_ALLOCATED))
                       (unlock_desc dt_abs max_desc i)
                       (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data) (w7dbg_trace (wasm/+ (wasm/+ page data_off) off) size_a 2))
                       ;; THE TALLY's allocation log (tally.vs tl_log_note), as alloc_block's: this is the funnel's one
                       ;; success return — a class-15 block handed out while a log is open is noted there, so a big
                       ;; temporary of a unit goes at its toss (the failure returns answer 0)
                       (wasm/let [r :- :i32 (wasm/+ (wasm/+ page data_off) off)]
                         (tl_log_note r)
                         (tl_big_made size_a)   ;; the toss's flush gate asked by memory (tally.vs)
                         (wasm/return r))))
                   ;; Lost TOCTOU — unlock + continue.
                   (unlock_desc dt_abs max_desc i))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br scan)))
         -1))

     ;; ============================================================
     ;; coalesce_adjacent — after a descriptor is flipped FREE,
     ;; scan for left/right neighbors (address-sorted merge) and
     ;; absorb them. Survivor holds the merged descriptor.
     ;;
     ;; Preconditions: caller holds `idx`'s lock.
     ;; Postconditions: releases `idx` (or survivor if merged away).
     ;; ============================================================

     (wasm/defn- coalesce_adjacent {:return :none} [dt_abs max_desc idx]
       (wasm/let [our_off :- :i32
                 (desc_load dt_abs max_desc idx (wasm/global-get DESC_DATA_OFFSET))
               our_cap :- :i32
                 (desc_load dt_abs max_desc idx (wasm/global-get DESC_BLOCK_CAPACITY))
               survivor :- :i32 idx
               surv_off :- :i32 0
               surv_cap :- :i32 0
               left_idx :- :i32 -1
               right_idx :- :i32 -1
               surv_end :- :i32 0
               j :- :i32 0
               s :- :i32 0
               loff :- :i32 0
               lcap :- :i32 0
               new_cap :- :i32 0]
         (wasm/set! surv_off our_off)
         (wasm/set! surv_cap our_cap)

         ;; Phase 1: left coalesce.
         (wasm/block l_find_done
           (wasm/loop l_find
             (wasm/br-if l_find_done (wasm/>=u j max_desc))
             (wasm/when (wasm/not= j idx)
               (wasm/set! s (desc_load dt_abs max_desc j (wasm/global-get DESC_STATUS)))
               (wasm/when (wasm/= s (wasm/global-get STATUS_FREE))
                 (wasm/set! loff (desc_load dt_abs max_desc j
                                         (wasm/global-get DESC_DATA_OFFSET)))
                 (wasm/set! lcap (desc_load dt_abs max_desc j
                                         (wasm/global-get DESC_BLOCK_CAPACITY)))
                 (wasm/when (wasm/= (wasm/+ loff lcap) our_off)
                   (wasm/set! left_idx j)
                   (wasm/br l_find_done))))
             (wasm/set! j (wasm/+ j 1))
             (wasm/br l_find)))

         (wasm/when (wasm/>= left_idx 0)
           (wasm/when (spin_desc_lock dt_abs max_desc left_idx 200)
             (wasm/set! s (desc_load dt_abs max_desc left_idx
                                  (wasm/global-get DESC_STATUS)))
             (wasm/when (wasm/= s (wasm/global-get STATUS_FREE))
               (wasm/set! loff (desc_load dt_abs max_desc left_idx
                                       (wasm/global-get DESC_DATA_OFFSET)))
               (wasm/set! lcap (desc_load dt_abs max_desc left_idx
                                       (wasm/global-get DESC_BLOCK_CAPACITY)))
               (wasm/when (wasm/= (wasm/+ loff lcap) our_off)
                 ;; Merge: left absorbs us.
                 (wasm/set! new_cap (wasm/+ lcap our_cap))
                 (desc_store dt_abs max_desc left_idx
                             (wasm/global-get DESC_BLOCK_CAPACITY) new_cap)
                 (desc_store dt_abs max_desc idx (wasm/global-get DESC_STATUS)
                             (wasm/global-get STATUS_ZEROED_UNUSED))
                 (desc_store dt_abs max_desc idx (wasm/global-get DESC_LOCK_OWNER)
                             (wasm/global-get LOCK_UNLOCKED))
                 (wasm/set! survivor left_idx)
                 (wasm/set! surv_off loff)
                 (wasm/set! surv_cap new_cap)
                 (wasm/set! s -1)))
             (wasm/when (wasm/not= s -1) (unlock_desc dt_abs max_desc left_idx))))

         ;; Phase 2: right coalesce.
         (wasm/set! surv_end (wasm/+ surv_off surv_cap))
         (wasm/set! j 0)
         (wasm/block r_find_done
           (wasm/loop r_find
             (wasm/br-if r_find_done (wasm/>=u j max_desc))
             (wasm/when (wasm/not= j survivor)
               (wasm/set! s (desc_load dt_abs max_desc j (wasm/global-get DESC_STATUS)))
               (wasm/when (wasm/= s (wasm/global-get STATUS_FREE))
                 (wasm/when (wasm/= (desc_load dt_abs max_desc j
                                         (wasm/global-get DESC_DATA_OFFSET))
                              surv_end)
                   (wasm/set! right_idx j)
                   (wasm/br r_find_done))))
             (wasm/set! j (wasm/+ j 1))
             (wasm/br r_find)))

         (wasm/when (wasm/>= right_idx 0)
           (wasm/when (spin_desc_lock dt_abs max_desc right_idx 200)
             (wasm/set! s (desc_load dt_abs max_desc right_idx
                                  (wasm/global-get DESC_STATUS)))
             (wasm/when (wasm/= s (wasm/global-get STATUS_FREE))
               (wasm/when (wasm/= (desc_load dt_abs max_desc right_idx
                                       (wasm/global-get DESC_DATA_OFFSET))
                            surv_end)
                 (wasm/set! lcap (desc_load dt_abs max_desc right_idx
                                         (wasm/global-get DESC_BLOCK_CAPACITY)))
                 (desc_store dt_abs max_desc survivor
                             (wasm/global-get DESC_BLOCK_CAPACITY)
                             (wasm/+ surv_cap lcap))
                 (desc_store dt_abs max_desc right_idx (wasm/global-get DESC_STATUS)
                             (wasm/global-get STATUS_ZEROED_UNUSED))
                 (wasm/set! s -1)))
             (unlock_desc dt_abs max_desc right_idx)))

         ;; Release the survivor.
         (unlock_desc dt_abs max_desc survivor)))

     ;; ============================================================
     ;; coalesc_free_in_page — free a class-15 allocation by
     ;; absolute offset. Looks up the descriptor by data_offset,
     ;; spin-locks it, marks FREE, and coalesces adjacent FREE
     ;; descriptors (immediate).
     ;; Returns 1 on success, 0 on unknown offset / not-allocated.
     ;; ============================================================

     (wasm/defn coalesc_free_in_page [page block_off]
       (wasm/let [dt_off :- :i32
                 (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_BM_OFF))
                             :memory data)
               data_off :- :i32
                 (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_DATA_OFF))
                             :memory data)
               max_desc :- :i32
                 (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_TOTAL_BLOCKS))
                             :memory data)
               dt_abs :- :i32 (wasm/+ page dt_off)
               inner_off :- :i32 (wasm/- block_off (wasm/+ page data_off))
               idx :- :i32 0
               cap0 :- :i32 0
               status :- :i32 0]
         (wasm/set! idx (find_desc_by_data_off dt_abs max_desc inner_off))
         (wasm/when (wasm/< idx 0)
           (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data) (w7dbg_trace block_off 0 8))
           (wasm/return 0))
         (wasm/when (wasm/zero? (spin_desc_lock dt_abs max_desc idx 400))
           (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data) (w7dbg_trace block_off 0 8))
           (wasm/return 0))
         (wasm/set! status (desc_load dt_abs max_desc idx (wasm/global-get DESC_STATUS)))
         (wasm/when (wasm/not= status (wasm/global-get STATUS_ALLOCATED))
           (unlock_desc dt_abs max_desc idx)
           (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data) (w7dbg_trace block_off 0 8))
           (wasm/return 0))
         (wasm/set! cap0 (desc_load dt_abs max_desc idx (wasm/global-get DESC_BLOCK_CAPACITY)))
         (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data) (w7dbg_trace block_off cap0 4))
         ;; Mark FREE + coalesce (releases our lock internally).
         (desc_store dt_abs max_desc idx (wasm/global-get DESC_DATA_LENGTH) 0)
         (desc_store dt_abs max_desc idx (wasm/global-get DESC_STATUS)
                     (wasm/global-get STATUS_FREE))
         (coalesce_adjacent dt_abs max_desc idx)
         1))

     ;; free_block_off — free a block given only its absolute slab offset.
     ;; Computes the owning 1 MB region/page, reads its size class, and
     ;; dispatches to the coalescing freer (class 15) or the bitmap freer
     ;; (classes 0-14). The kernel counterpart of the host `-free-knc-temp`: lets the
     ;; kernel read ops free their own per-call scratch (hm_get_off's
     ;; buf/hash_off, etc.) instead of leaking it — the category-B
     ;; transient reclaim applied in-kernel (CLAUDE.md rule 12: forget,
     ;; don't accumulate). Returns 1 on free, 0 on no-op/double-free.
     ;;
     ;; Phase B step 5 (design §4.3): the free path consults the page
     ;; owner (atomic load) before touching the bitmap. Owner ->
     ;; plain bit clear (atomic on a page with no queue); a page with no
     ;; queue (an image page, or an id-less mint) -> atomic clear
     ;; directly (nobody drains a queue for it); foreign-owned or orphan
     ;; -> the block's pending bit is set on the page's return queue
     ;; (ret_push, round 4) and the allocation bitmap is untouched until
     ;; the owner drains (VSv1 thread_alloc.js:311-345). The queue cannot
     ;; be full (capacity = the page's block count): no fallback.
     (wasm/defn free_block_off [off]
       ;; The public free: the descriptor reset, the dispatch, then the
       ;; tracking bump (C28) on a successful free.
       (wasm/let [rc :- :i32 0]
         ;; THE TALLY (tally.vs tl_forget): the block's descriptor is reset BEFORE the dispatch hands the block back —
         ;; its COUNT word and its flags taken (the lock bit stays), its side row dropped — so its next owner starts uncounted:
         ;; after the dispatch an atomic clear may already have let another thread claim it, and a class-15 free merges
         ;; its descriptor away. The block's own descriptor, nothing else (the descriptor-table spike)
         (tl_forget off)
         (wasm/set! rc (free_block_off_dispatch off))
         ;; O1(a), b1 2026-11-05: the tracking bump's page_of + read_class_idx only feed track_free_bump, which does
         ;; nothing unless tracking is armed (ThreadUnsafe_ALLOC_TRACK_ON, default 0): test the flag first, so an
         ;; unarmed free pays one global read for tracking and no lookup. Armed, the reads and the bump are as before.
         (wasm/when (wasm/global-get ThreadUnsafe_ALLOC_TRACK_ON)
           (wasm/when (wasm/= rc 1)
             (wasm/when (wasm/>=u off (wasm/global-get HEADER_SIZE))
               (track_free_bump (read_class_idx (page_of off))))))
         rc))

     (wasm/defn- free_block_off_dispatch [off]
       ;; L03 U1/U3: the free dispatch. page_of answers the owning
       ;; page (sub-page aware). Cases:
       ;;  - class 15, mine: coalesc_free_in_page, and my class-15
       ;;    scan cursor resets (C21). Class 15, owner 0 (shared):
       ;;    coalesc_free_in_page under the per-descriptor locks (as
       ;;    before this lane). Class 15, foreign: rq_push on the
       ;;    page's queue (the owner drains it into
       ;;    coalesc_free_in_page); a queue-less class-15 page falls
       ;;    back to the descriptor-lock protocol.
       ;;  - bitmap, mine (owner == my non-zero id): free_on_owned_page
       ;;    (plain, or atomic when the page is NO-QUEUE;
       ;;    OWNED-PLAIN pushes the offset to the free list).
       ;;  - bitmap, NO-QUEUE page (an id-less mint or a pre-layout image
       ;;    page, owned or not: the only pages without a queue): atomic
       ;;    clear, whoever asks (C1/C17).
       ;;  - bitmap, queued page (foreign-owned or ORPHAN): ret_push of
       ;;    the block's pending bit (C12/C14, round 4); the adopter drains
       ;;    an orphan's queue (C17). The queue's capacity is the page's
       ;;    block count, so there is no full-queue fallback and no sticky
       ;;    flag; only a double free is refused (0).
       (wasm/when (wasm/<u off (wasm/global-get HEADER_SIZE)) (wasm/return 0))
       ;; ExtCID v3 (A0's arbitration, 2026-10-24): a block on NO allocator page is not this allocator's to free either —
       ;; refused (0), as a foreign region's is. Its page_of base carries no PAGE_MAGIC: a program's static constant (a
       ;; string literal's block in the template's data, which a v3 slot names where a v2 slot embedded the value), or a run
       ;; past 960 KB (alloc_sized's claimed regions, which nothing frees). Read as a page header, its payload sent the
       ;; bitmap free into a division by a block size of 0 (MEASURED on the landed builder: rt-kstat-free-as of the literal
       ;; "s"'s block, `wasm trap: integer divide by zero`), or would set a bit and a descriptor inside the static region.
       ;; tally.vs tl_desc refuses the same blocks by the same test, so no count, queue or flush ever names one.
       ;; O1(b), b1 2026-11-05: page_of runs once per free — the page the magic test reads is the page the dispatch
       ;; uses (same call, same off). cls, my and owner are read after the magic test, in the order they were before.
       ;; THE DISPATCH'S PAGE, INLINE (P, 2026-12-09): region_foreign_p and page_of written out over one region base —
       ;; the same loads in the same order (the foreign tests' atomic loads stay atomic), with the region base, a mask,
       ;; computed once where each computed its own. MEASURED before (pair 220fc409133a1236, perf --call-graph dwarf of
       ;; stored-map2, /dev/shm/p-prof/Gsm.data): the two calls were 1.54 % of the loop (0.98 % and 0.56 %).
       (wasm/let [page :- :i32 0
               cls  :- :i32 0
               my :- :i32 0
               owner :- :i32 0
               rq :- :i32 0
               region :- :i32 0
               m :- :i32 0
               s :- :i32 0]
         ;; L14 unit 7: a block of an adopted, evicted or refused region is never freed here (refused, 0): nothing of this
         ;; slab is reclaimed from it, and its region may be reused for another page (region_foreign_p, inline: a region of
         ;; a foreign run from the record alone — an interior region's first word may be a mapped file's byte, past the
         ;; file's end a SIGBUS, so no load runs for it; then, inside the memory, an evicted region held by the adopted
         ;; owner, a refused region's run, or a PAGE region of the adopted owner)
         (wasm/when (region_in_foreign_run off) (wasm/return 0))
         (wasm/set! region (wasm/+ (wasm/global-get HEADER_SIZE)
                                   (wasm/bit-and (wasm/- off (wasm/global-get HEADER_SIZE)) (wasm/- 0 (wasm/global-get REGION_SIZE)))))
         (wasm/when (wasm/<=u (wasm/+ region 48) (wasm/* (wasm/memory-size) 65536))
           (wasm/set! m (wasm/atomic-load :i32 region))
           (wasm/when (wasm/= m 1413699141)                                     ;; 'EVCT'
             (wasm/when (wasm/= (wasm/atomic-load :i32 (wasm/+ region (wasm/global-get PHV2_OWNER))) 2147483646)
               (wasm/return 0)))
           (wasm/when (wasm/= m 1313296966)                                     ;; 'FRGN'
             (wasm/when (wasm/>= (wasm/i32-load (wasm/+ region 4) :memory data) 1)
               (wasm/return 0)))
           (wasm/when (wasm/= m (wasm/global-get PAGE_MAGIC))
             (wasm/when (wasm/= (wasm/atomic-load :i32 (wasm/+ region (wasm/global-get PHV2_OWNER))) 2147483646)
               (wasm/return 0))))
         ;; page_of, inline: one of the three sub-page sizes addresses the sub-page by its own header, else the region
         (wasm/set! page region)
         (wasm/when (wasm/= (wasm/i32-load (wasm/+ region (wasm/global-get PHV2_MAGIC)) :memory data)
                            (wasm/global-get PAGE_MAGIC))
           (wasm/set! s (wasm/i32-load (wasm/+ region (wasm/global-get PHV2_PAGE_SIZE)) :memory data))
           (wasm/when (wasm/bit-or (wasm/= s 65536) (wasm/bit-or (wasm/= s 262144) (wasm/= s 1048576)))
             (wasm/set! page (wasm/+ region (wasm/bit-and (wasm/- off region) (wasm/- 0 s))))))
         (wasm/when (wasm/not= (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_MAGIC)) :memory data)
                               (wasm/global-get PAGE_MAGIC))
           (wasm/return 0))
         (wasm/set! cls (read_class_idx page))
         (wasm/set! my (alloc_current_thread_id))
         (wasm/set! owner (wasm/atomic-load :i32
                            (wasm/+ page (wasm/global-get PHV2_OWNER))))
         (wasm/when (wasm/= cls (wasm/global-get OVERFLOW_CLASS))
           (wasm/when (wasm/bit-and (wasm/= owner my) (wasm/not= my 0))
             (wasm/global-set ThreadUnsafe_ALLOC_C15_CURSOR 0)
             (wasm/global-set ThreadUnsafe_ALLOC_C15_REARM 1)
             (wasm/return (coalesc_free_in_page page off)))
           (wasm/when (wasm/zero? owner)
             (wasm/return (coalesc_free_in_page page off)))
           ;; Foreign class-15 page: queue it when the page has one.
           (wasm/set! rq (wasm/+ page (read_page_rq_off page)))
           (wasm/when (wasm/not= rq page)
             (wasm/when (wasm/= (rq_push rq off) 1)
               (wasm/global-set ThreadUnsafe_ALLOC_ST_PUSHES
                 (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_PUSHES) 1))
               (wasm/return 1))
             (wasm/global-set ThreadUnsafe_ALLOC_ST_FALLBACK
               (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_FALLBACK) 1)))
           (wasm/return (coalesc_free_in_page page off)))
         ;; Bitmap classes.
         (wasm/when (wasm/bit-and (wasm/= owner my) (wasm/not= my 0))
           (wasm/return (free_on_owned_page page off cls)))
         ;; A page with NO return queue (a pre-layout image page, L00's rule,
         ;; or the page an id-less instance minted) takes the atomic clear,
         ;; whoever frees: nobody drains anything for it.
         (wasm/when (page_no_queue page)
           (wasm/return (bitmap_free_in_page page off)))
         ;; Every other page of every class has a return queue (C12, round
         ;; 4): the free is a push of the block's pending bit on the OWNER's
         ;; page (or the orphan's, for its adopter). ret_push refuses only a
         ;; double free (the bit is already pending) or an offset that is not
         ;; a block of the page — a refused free is a no-op, answered 0 like
         ;; every double free. The queue cannot be full: its capacity is the
         ;; page's block count.
         (wasm/when (wasm/= (ret_push page off) 1)
           (wasm/global-set ThreadUnsafe_ALLOC_ST_PUSHES
             (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_PUSHES) 1))
           (wasm/return 1))
         (wasm/return 0)))
     ;; ============================================================
     ;; Thread-identity plumbing (scaling design §4.3 Phase A,
     ;; step 1). Appended after the last existing defn so no existing
     ;; function index shifts.
     ;; ============================================================

     ;; alloc_set_current_thread_id(tid) -> tid: publish this instance's
     ;; ALLOCATOR id. Contract (L02's, merged here — one contract, no
     ;; second +1): the argument IS the allocator id and is stored
     ;; verbatim. Hosts pass host thread id + 1 (main = 1, workers >= 2;
     ;; mesh.mjs `allocSetter(workerId + 1)`; boot.vs `_start` passes 1
     ;; for main). 0 = UNSET: the instance takes the shared atomic path
     ;; and mints owner-0 NO-QUEUE pages (C1); PHV2_OWNER 0 is the
     ;; orphan/shared sentinel and is never a live owner's id.
     ;; When the id CHANGES the old identity's per-id state (16 cur
     ;; pages, 16 directories, 16 free lists) is dropped — its state
     ;; blocks freed, its pages left OWNED by the old id — and the new
     ;; identity's directory is rebuilt from the PHV2_OWNER stamps (see
     ;; "Identity state" below), so an id switched away from and back to
     ;; finds its pages again. The threading host calls it once per
     ;; worker instance (the vec_set_current_thread_id pattern). Kept in
     ;; the link's liveness keep-list (boot.vs) since no in-core caller
     ;; references it.
     ;; ============================================================
     ;; Identity state (L03 B3/M6). An instance's per-id state is its 16
     ;; current pages, 16 directories and 16 free lists (the 48 globals,
     ;; slab blocks behind them). It is DERIVED, never the only copy of
     ;; ownership: the owner of a page is its PHV2_OWNER stamp. So a
     ;; change of id (a) frees the old identity's state blocks — the
     ;; pages stay owned by the old id, nothing is orphaned — and (b)
     ;; rebuilds the new identity's directory from the stamps, so an id
     ;; that is switched away from and back to finds its pages (and the
     ;; queued frees on them) again.
     ;; ============================================================

     ;; clear_identity_globals: the per-id globals (the 16 current pages)
     ;; + the class-15 current page and cursor go to 0 (no slab block is
     ;; touched). The EH1 region is not a per-id global: it stays this
     ;; instance's (alloc_set_current_thread_id re-stamps it,
     ;; alloc_release_thread_pages frees it); the directories and free
     ;; lists in it go with its stamp.
     (wasm/defn- clear_identity_globals {:return :none} []
       (my_cur_page_clear_all)
       (scan_cursor_clear_all)
       (wasm/global-set ThreadUnsafe_ALLOC_MY_C15_PAGE 0)
       (wasm/global-set ThreadUnsafe_ALLOC_C15_CURSOR 0)
       (wasm/global-set ThreadUnsafe_ALLOC_C15_REARM 0))

     ;; rebuild_adopt_page [cls sp]: register a page the stamps say is
     ;; mine in my directory (and make it the class's current page; the
     ;; class-15 page is ThreadUnsafe_ALLOC_MY_C15_PAGE).
     (wasm/defn- rebuild_adopt_page {:return :none} [cls sp]
       (wasm/if (wasm/= cls (wasm/global-get OVERFLOW_CLASS))
         (wasm/do (dir_push cls sp)
                  (wasm/global-set ThreadUnsafe_ALLOC_MY_C15_PAGE sp))
         (wasm/do (my_cur_page_set cls sp)
                  (dir_push cls sp))))

     ;; rebuild_owner_state [my]: walk the claimed regions (sub-pages by
     ;; their own headers) and register every page stamped `my`. Two
     ;; passes: pass 0 the EH1 regions stamped `my` that are not mine
     ;; (eh1_take: the one a dead run of this id left is taken back, any
     ;; other is freed — W2's wake costs no walk of its own), pass 1 every
     ;; page stamped `my` into the directories (the EH1 region, taken back
     ;; or claimed on the first push). Not a hot path: it runs when an
     ;; instance publishes or changes its id.
     (wasm/defn- rebuild_owner_state {:return :none} [my]
       (wasm/let [region_ctr :- :i32 (region_ctr_sound)
               pass :- :i32 0
               ri :- :i32 0
               page :- :i32 0
               need :- :i32 0
               magic :- :i32 0
               s :- :i32 0
               n_sub :- :i32 0
               k :- :i32 0
               sp :- :i32 0
               cls :- :i32 0]
         (wasm/block pdone
           (wasm/loop plp
             (wasm/br-if pdone (wasm/>=u pass 2))
             (wasm/set! ri 0)
             (wasm/block done
               (wasm/loop scan
                 (wasm/br-if done (wasm/>=u ri region_ctr))
                 (wasm/set! page (wasm/+ (wasm/global-get HEADER_SIZE)
                                   (wasm/* ri (wasm/global-get REGION_SIZE))))
                 (wasm/set! need (wasm/div-u (wasm/+ page (wasm/global-get REGION_SIZE))
                                       (wasm/global-get WASM_PAGE_SIZE)))
                 (wasm/when (wasm/>=u (wasm/memory-size) need)
                   (wasm/set! magic (region_head page))
                   (wasm/when (wasm/= magic 1313296966)
                     (wasm/set! ri (wasm/+ ri (foreign_skip page))))
                   (wasm/when (wasm/bit-and (wasm/zero? pass) (wasm/= magic (wasm/global-get EH1_MAGIC)))
                     (wasm/when (wasm/bit-and (wasm/not= page (wasm/global-get ThreadUnsafe_ALLOC_EH1))
                                              (wasm/= (wasm/i32-load (wasm/+ page (wasm/global-get EH1_OWNER)) :memory data) my))
                       (eh1_take page my)))
                   (wasm/when (wasm/bit-and pass (wasm/= magic (wasm/global-get PAGE_MAGIC)))
                     (wasm/set! s (region_sub_size page))
                     (wasm/set! n_sub (wasm/div-u (wasm/global-get REGION_SIZE) s))
                     (wasm/set! k 0)
                     (wasm/block subdone
                       (wasm/loop sublp
                         (wasm/br-if subdone (wasm/>=u k n_sub))
                         (wasm/set! sp (wasm/+ page (wasm/* k s)))
                         (wasm/when (wasm/= (wasm/atomic-load :i32 (wasm/+ sp (wasm/global-get PHV2_MAGIC)))
                                       (wasm/global-get PAGE_MAGIC))
                           (wasm/when (wasm/= (wasm/atomic-load :i32 (wasm/+ sp (wasm/global-get PHV2_OWNER))) my)
                             (wasm/set! cls (read_class_idx sp))
                             (wasm/when (wasm/<u cls 16)
                               (rebuild_adopt_page cls sp))))
                         (wasm/set! k (wasm/+ k 1))
                         (wasm/br sublp)))))
                 (wasm/set! ri (wasm/+ ri 1))
                 (wasm/br scan)))
             (wasm/set! pass (wasm/+ pass 1))
             (wasm/br plp)))))

     (wasm/defn alloc_set_current_thread_id [tid]
       (wasm/let [old :- :i32 (wasm/global-get ThreadUnsafe_ALLOC_CURRENT_THREAD_ID)]
         (wasm/when (wasm/not= tid old)
           ;; The old identity's per-id globals go (for an unset instance,
           ;; whose cur-page cache is the shared one, a no-op); no slab
           ;; block holds its state (V07/V08: the EH1 region does).
           (clear_identity_globals)
           (wasm/global-set ThreadUnsafe_ALLOC_CURRENT_THREAD_ID tid)
           ;; The EH1 region stays this instance's: stamped with the new id, every count re-initialized (its directories
           ;; named the old id's pages); rebuild_owner_state then lists the new id's.
           (wasm/when (wasm/global-get ThreadUnsafe_ALLOC_EH1)
             (eh1_stamp (wasm/global-get ThreadUnsafe_ALLOC_EH1) tid))
           (wasm/when (wasm/not= tid 0)
             (rebuild_owner_state tid)))
         ;; THE READ FLOOR's gate (tally.vs tl_floor_rel, header-map row 928): a worker exists — main's releases take the
         ;; cross-thread test (set at the worker's instantiation, before it runs a task; never written by boot)
         (wasm/when (wasm/>=u tid 2) (wasm/atomic-store :i32 928 1))
         tid))

     ;; alloc_current_thread_id() -> i32: this instance's allocator id
     ;; (L03 C9). Returns the stored value directly: 0 = unset (the
     ;; shared path), non-zero = a live allocator id (stored verbatim
     ;; by the setter — hosts pass host thread id + 1), so the getter is
     ;; a plain load.
     (wasm/defn alloc_current_thread_id []
       (wasm/global-get ThreadUnsafe_ALLOC_CURRENT_THREAD_ID))

     ;; Per-instance current page accessors (Phase A). class_idx in
     ;; [0,16); out-of-range reads 0, out-of-range writes are dropped.

     ;; scan_cursor_get / scan_cursor_set / scan_cursor_clear_all: the shared scan's per-class cursor (above)
     (wasm/defn- scan_cursor_get [class_idx]
       (wasm/when (wasm/= class_idx 0) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_SCAN_0)))
       (wasm/when (wasm/= class_idx 1) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_SCAN_1)))
       (wasm/when (wasm/= class_idx 2) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_SCAN_2)))
       (wasm/when (wasm/= class_idx 3) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_SCAN_3)))
       (wasm/when (wasm/= class_idx 4) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_SCAN_4)))
       (wasm/when (wasm/= class_idx 5) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_SCAN_5)))
       (wasm/when (wasm/= class_idx 6) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_SCAN_6)))
       (wasm/when (wasm/= class_idx 7) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_SCAN_7)))
       (wasm/when (wasm/= class_idx 8) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_SCAN_8)))
       (wasm/when (wasm/= class_idx 9) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_SCAN_9)))
       (wasm/when (wasm/= class_idx 10) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_SCAN_10)))
       (wasm/when (wasm/= class_idx 11) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_SCAN_11)))
       (wasm/when (wasm/= class_idx 12) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_SCAN_12)))
       (wasm/when (wasm/= class_idx 13) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_SCAN_13)))
       (wasm/when (wasm/= class_idx 14) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_SCAN_14)))
       (wasm/when (wasm/= class_idx 15) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_SCAN_15)))
       0)

     (wasm/defn- scan_cursor_set {:return :none} [class_idx cur]
       (wasm/when (wasm/= class_idx 0) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_SCAN_0 cur)))
       (wasm/when (wasm/= class_idx 1) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_SCAN_1 cur)))
       (wasm/when (wasm/= class_idx 2) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_SCAN_2 cur)))
       (wasm/when (wasm/= class_idx 3) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_SCAN_3 cur)))
       (wasm/when (wasm/= class_idx 4) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_SCAN_4 cur)))
       (wasm/when (wasm/= class_idx 5) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_SCAN_5 cur)))
       (wasm/when (wasm/= class_idx 6) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_SCAN_6 cur)))
       (wasm/when (wasm/= class_idx 7) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_SCAN_7 cur)))
       (wasm/when (wasm/= class_idx 8) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_SCAN_8 cur)))
       (wasm/when (wasm/= class_idx 9) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_SCAN_9 cur)))
       (wasm/when (wasm/= class_idx 10) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_SCAN_10 cur)))
       (wasm/when (wasm/= class_idx 11) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_SCAN_11 cur)))
       (wasm/when (wasm/= class_idx 12) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_SCAN_12 cur)))
       (wasm/when (wasm/= class_idx 13) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_SCAN_13 cur)))
       (wasm/when (wasm/= class_idx 14) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_SCAN_14 cur)))
       (wasm/when (wasm/= class_idx 15) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_SCAN_15 cur)))
       )

     (wasm/defn- scan_cursor_clear_all {:return :none} []
       (wasm/global-set ThreadUnsafe_ALLOC_SCAN_0 0)
       (wasm/global-set ThreadUnsafe_ALLOC_SCAN_1 0)
       (wasm/global-set ThreadUnsafe_ALLOC_SCAN_2 0)
       (wasm/global-set ThreadUnsafe_ALLOC_SCAN_3 0)
       (wasm/global-set ThreadUnsafe_ALLOC_SCAN_4 0)
       (wasm/global-set ThreadUnsafe_ALLOC_SCAN_5 0)
       (wasm/global-set ThreadUnsafe_ALLOC_SCAN_6 0)
       (wasm/global-set ThreadUnsafe_ALLOC_SCAN_7 0)
       (wasm/global-set ThreadUnsafe_ALLOC_SCAN_8 0)
       (wasm/global-set ThreadUnsafe_ALLOC_SCAN_9 0)
       (wasm/global-set ThreadUnsafe_ALLOC_SCAN_10 0)
       (wasm/global-set ThreadUnsafe_ALLOC_SCAN_11 0)
       (wasm/global-set ThreadUnsafe_ALLOC_SCAN_12 0)
       (wasm/global-set ThreadUnsafe_ALLOC_SCAN_13 0)
       (wasm/global-set ThreadUnsafe_ALLOC_SCAN_14 0)
       (wasm/global-set ThreadUnsafe_ALLOC_SCAN_15 0)
       )

     (wasm/defn- my_cur_page_get [class_idx]
       (wasm/when (wasm/= class_idx 0) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_MY_PAGE_0)))
       (wasm/when (wasm/= class_idx 1) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_MY_PAGE_1)))
       (wasm/when (wasm/= class_idx 2) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_MY_PAGE_2)))
       (wasm/when (wasm/= class_idx 3) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_MY_PAGE_3)))
       (wasm/when (wasm/= class_idx 4) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_MY_PAGE_4)))
       (wasm/when (wasm/= class_idx 5) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_MY_PAGE_5)))
       (wasm/when (wasm/= class_idx 6) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_MY_PAGE_6)))
       (wasm/when (wasm/= class_idx 7) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_MY_PAGE_7)))
       (wasm/when (wasm/= class_idx 8) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_MY_PAGE_8)))
       (wasm/when (wasm/= class_idx 9) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_MY_PAGE_9)))
       (wasm/when (wasm/= class_idx 10) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_MY_PAGE_10)))
       (wasm/when (wasm/= class_idx 11) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_MY_PAGE_11)))
       (wasm/when (wasm/= class_idx 12) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_MY_PAGE_12)))
       (wasm/when (wasm/= class_idx 13) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_MY_PAGE_13)))
       (wasm/when (wasm/= class_idx 14) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_MY_PAGE_14)))
       (wasm/when (wasm/= class_idx 15) (wasm/return (wasm/global-get ThreadUnsafe_ALLOC_MY_PAGE_15)))
       0)

     (wasm/defn- my_cur_page_set {:return :none} [class_idx page]
       (wasm/when (wasm/= class_idx 0) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_0 page)))
       (wasm/when (wasm/= class_idx 1) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_1 page)))
       (wasm/when (wasm/= class_idx 2) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_2 page)))
       (wasm/when (wasm/= class_idx 3) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_3 page)))
       (wasm/when (wasm/= class_idx 4) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_4 page)))
       (wasm/when (wasm/= class_idx 5) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_5 page)))
       (wasm/when (wasm/= class_idx 6) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_6 page)))
       (wasm/when (wasm/= class_idx 7) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_7 page)))
       (wasm/when (wasm/= class_idx 8) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_8 page)))
       (wasm/when (wasm/= class_idx 9) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_9 page)))
       (wasm/when (wasm/= class_idx 10) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_10 page)))
       (wasm/when (wasm/= class_idx 11) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_11 page)))
       (wasm/when (wasm/= class_idx 12) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_12 page)))
       (wasm/when (wasm/= class_idx 13) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_13 page)))
       (wasm/when (wasm/= class_idx 14) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_14 page)))
       (wasm/when (wasm/= class_idx 15) (wasm/return (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_15 page)))
       (wasm/return))

     ;; Drop every per-instance current page (worker-exit path: this
     ;; instance owns nothing afterwards).
     (wasm/defn- my_cur_page_clear_all {:return :none} []
       (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_0 0)
       (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_1 0)
       (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_2 0)
       (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_3 0)
       (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_4 0)
       (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_5 0)
       (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_6 0)
       (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_7 0)
       (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_8 0)
       (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_9 0)
       (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_10 0)
       (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_11 0)
       (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_12 0)
       (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_13 0)
       (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_14 0)
       (wasm/global-set ThreadUnsafe_ALLOC_MY_PAGE_15 0)
       (wasm/return))
     ;; ============================================================
     ;; Owner-only plain free + owned-page dispatch (Phase B).
     ;; ============================================================

     ;; bitmap_free_in_page_plain(page, block_off) -> 1 | 0: the
     ;; owner-only counterpart of bitmap_free_in_page. Clears the bit
     ;; with plain loads/stores (no atomics) and points NEXT_FIT at
     ;; the freed word. Only sound when the caller owns the page and
     ;; the page has a return queue (no other thread clears its bits).
     ;; O1(d), b1 2026-11-05: the three header reads are the readers' loads written inline (read_bm_off, read_data_off,
     ;; read_block_size: the same address, the same order), not three calls.
     (wasm/defn- bitmap_free_in_page_plain [page block_off]
       (wasm/let [bm_off :- :i32 (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_BM_OFF)) :memory data)
               data_off :- :i32 (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_DATA_OFF)) :memory data)
               block_size :- :i32 (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_BLOCK_SIZE)) :memory data)
               abs_bm :- :i32 (wasm/+ page bm_off)
               block_idx :- :i32 0
               word_idx :- :i32 0
               bit :- :i32 0
               mask :- :i32 0
               word_addr :- :i32 0
               w :- :i32 0]
         (wasm/set! block_idx
           (wasm/if (wasm/bit-and (wasm/not= block_size 0) (wasm/= (wasm/bit-and block_size (wasm/- block_size 1)) 0))
             (wasm/shr-u (wasm/- block_off (wasm/+ page data_off)) (wasm/i32-ctz block_size))
             (wasm/div-u (wasm/- block_off (wasm/+ page data_off)) block_size)))
         (wasm/set! word_idx (wasm/shr-u block_idx 5))
         (wasm/set! bit (wasm/bit-and block_idx 31))
         (wasm/set! mask (wasm/shl 1 bit))
         (wasm/set! word_addr (wasm/+ abs_bm (wasm/shl word_idx 2)))
         (wasm/set! w (wasm/i32-load word_addr :memory data))
         (wasm/when (wasm/zero? (wasm/bit-and w mask))
           ;; Bit was already clear — double-free.
           (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data) (w7dbg_trace block_off block_size 7))
           (wasm/return 0))
         (wasm/i32-store word_addr (wasm/bit-and w (wasm/bit-xor mask -1))
                      :memory data)
         ;; Next-fit: send the page's cursor to the freed word (clears
         ;; FULL; see bitmap_alloc). Header state, out of band.
         (wasm/i32-store (wasm/+ page (wasm/global-get PHV2_NEXT_FIT))
                      word_idx :memory data)
         (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data) (w7dbg_trace block_off block_size 3))
         1))

     ;; free_on_owned_page(page, block_off) -> 1 | 0: the free-side
     ;; counterpart (L03 U1/U2). Plain owner clear unless the page is
     ;; atomic-only; on an OWNED-PLAIN free, push the offset to the
     ;; class's out-of-band free list (VSv1). The list is a side
     ;; structure — the freed block's bytes are never touched
     ;; (rule 12). An atomic-only page has no list: just clear.
     ;; O1(b), b1 2026-11-05: cls is the class free_block_off_dispatch (the single caller) read from this page in the
     ;; same call, for the same off, after the page passed the magic test — not re-read here.
     (wasm/defn- free_on_owned_page [page block_off cls]
       (wasm/let [rc :- :i32 0]
         (wasm/when (page_no_queue page)
           (wasm/return (bitmap_free_in_page page block_off)))
         (wasm/set! rc (bitmap_free_in_page_plain page block_off))
         (wasm/when (wasm/= rc 1)
           (fl_push cls block_off))
         rc))

     ;; ============================================================
     ;; rq_drain — the return-queue drain (M1, design §4.3 step 5).
     ;; Owner-only (or the adopter's, right after its CAS). A bitmap class
     ;; drains its pending-free bitmap (ret_drain); class 15 pops its
     ;; entries FIFO via the read cursor, stopping at the first slot
     ;; without RQ_ENTRY_READY (a pusher still between slot reservation and
     ;; entry store — its store lands before the next drain). Returns the
     ;; number of entries drained.
     ;; ============================================================

     (wasm/defn rq_drain [page]
       (rq_drain_ex page 1))

     ;; ret_drain [page push_fl] — the bitmap classes' drain (round 4; the
     ;; gate and the read cursor reworked in round 5, M-R3-3 (ii)). The
     ;; gate loads write ONCE (w) and compares it with read: a page whose
     ;; every counted push the last drain's scan already covered
     ;; (w == read: one atomic load) answers 0. read is the SNAPSHOT of
     ;; write that a drain stores when it finishes — not a running sum of
     ;; the bits it took. A sum could exceed write while a pusher sat
     ;; between its ORs and its write add (the drain takes its bit,
     ;; counts it; the pusher counts it again later), and a later complete
     ;; push then made write == read with a bit pending: the gate answered
     ;; 0 for a bit whose pusher had FINISHED, and a pusher that died
     ;; there left write permanently one short. With the snapshot,
     ;; read <= write always: a pusher that has finished its add has made
     ;; write != read until a drain whose scan started after the add has
     ;; stored it, and every bit ORed before that add is taken by that
     ;; scan (the pusher ORs pending, then summary, then adds; the drain
     ;; loads w, then exchanges the summary, then the words); a pusher that
     ;; has not finished only delays its own bit until its add (or until
     ;; any later push). A straggler's add after the snapshot costs one
     ;; extra scan, never a missed bit. Otherwise, for each non-empty summary word (taken by exchange
     ;; with 0) and each flagged pending word (taken by exchange with 0):
     ;; every pending block is cleared in the allocation bitmap with the
     ;; plain owner clear (bitmap_free_in_page_plain: 0 when the bit was
     ;; already clear — a block the owner itself freed meanwhile) and, when
     ;; push_fl, pushed to my out-of-band free list (rule 12: the block's
     ;; bytes are never touched). One block is in flight at a time — the
     ;; bit is cleared and the block listed before the next is cleared — so
     ;; the free-list creation inside fl_push can never hand out a block
     ;; that is cleared but not yet listed (the B10 invariant). `read`
     ;; advances by the bits taken, RE-READ at the end: a nested drain of
     ;; this page (fl_push's allocation drains my pages) has added its own.
     ;; push_fl = 0 leaves the offsets off my lists (the release path, which
     ;; is tearing the lists down).
     (wasm/defn- ret_drain [page push_fl]
       (wasm/let [rq :- :i32 (wasm/+ page (read_page_rq_off page))
               total :- :i32 (read_total_blocks page)
               cls :- :i32 (read_class_idx page)
               bs :- :i32 (read_block_size page)
               base :- :i32 (wasm/+ page (read_data_off page))
               words :- :i32 (wasm/shr-u (wasm/+ total 31) 5)
               sws :- :i32 (wasm/shr-u (wasm/+ words 31) 5)
               summ :- :i32 (wasm/+ rq (wasm/global-get RQ2_HEADER_SIZE))
               pend :- :i32 (wasm/+ rq (ret_pending_off total))
               count :- :i32 0
               si :- :i32 0
               s :- :i32 0
               wi :- :i32 0
               p :- :i32 0
               b :- :i32 0
               off :- :i32 0
               w :- :i32 0
               my :- :i32 (alloc_current_thread_id)
               ;; Only the page's owner lists blocks: a drain by anyone else (the kstat hook) clears bits but never
               ;; pushes a block onto this instance's list (it would hand out a block of a page it does not own).
               pf :- :i32 (wasm/bit-and push_fl
                            (wasm/bit-and (wasm/not= my 0)
                                          (wasm/= (wasm/atomic-load :i32 (wasm/+ page (wasm/global-get PHV2_OWNER))) my)))]
         (wasm/set! w (wasm/atomic-load :i32 (wasm/+ rq (wasm/global-get RQ2_WRITE_CURSOR))))
         (wasm/when (wasm/= w (wasm/i32-load (wasm/+ rq (wasm/global-get RQ2_READ_CURSOR)) :memory data))
           (wasm/return 0))
         (wasm/block done
           (wasm/loop sl
             (wasm/br-if done (wasm/>=u si sws))
             (wasm/when (wasm/not= (wasm/atomic-load :i32 (wasm/+ summ (wasm/shl si 2))) 0)
               (wasm/set! s (wasm/atomic-rmw-xchg :i32 (wasm/+ summ (wasm/shl si 2)) 0))
               (wasm/block sdone
                 (wasm/loop bl
                   (wasm/br-if sdone (wasm/zero? s))
                   (wasm/set! b (wasm/i32-ctz s))
                   (wasm/set! s (wasm/bit-and s (wasm/- s 1)))
                   (wasm/set! wi (wasm/+ (wasm/shl si 5) b))
                   (wasm/when (wasm/<u wi words)
                     (wasm/set! p (wasm/atomic-rmw-xchg :i32 (wasm/+ pend (wasm/shl wi 2)) 0))
                     (wasm/set! count (wasm/+ count (wasm/i32-popcnt p)))
                     (wasm/block pdone
                       (wasm/loop pl
                         (wasm/br-if pdone (wasm/zero? p))
                         (wasm/set! b (wasm/i32-ctz p))
                         (wasm/set! p (wasm/bit-and p (wasm/- p 1)))
                         (wasm/set! off (wasm/+ base (wasm/* (wasm/+ (wasm/shl wi 5) b) bs)))
                         ;; the block's descriptor leaves PENDING (the descriptor-table spike) before the block can be
                         ;; listed or claimed again — every taken bit, a refused clear included (no stale PENDING)
                         (alloc_desc_status page (wasm/+ (wasm/shl wi 5) b) 0)
                         (wasm/when (wasm/= (bitmap_free_in_page_plain page off) 1)
                           (wasm/when pf (fl_push cls off)))
                         (wasm/br pl))))
                   (wasm/br bl))))
             (wasm/set! si (wasm/+ si 1))
             (wasm/br sl)))
         ;; read := the write this drain started from, unless a nested drain
         ;; (fl_push's allocation drains my pages) already stored a later one.
         (wasm/when (wasm/< (wasm/- w (wasm/i32-load (wasm/+ rq (wasm/global-get RQ2_READ_CURSOR)) :memory data)) 0)
           (wasm/set! w (wasm/i32-load (wasm/+ rq (wasm/global-get RQ2_READ_CURSOR)) :memory data)))
         (rq_set_read rq w)
         (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data) (w7dbg_trace page count 9))
         (wasm/when (wasm/> count 0)
           (wasm/global-set ThreadUnsafe_ALLOC_KSTAT_DRAINS
             (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_KSTAT_DRAINS) 1))
           (wasm/global-set ThreadUnsafe_ALLOC_ST_DRAINS
             (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_DRAINS) 1))
           (wasm/global-set ThreadUnsafe_ALLOC_ST_DRAINED
             (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_DRAINED) count)))
         count))

     ;; rq_drain_ex [page push_fl]: rq_drain; push_fl = 0 leaves the
     ;; drained offsets OFF my free lists (the release path, which is
     ;; tearing the lists down). A page with no VALID queue (rq_off 0,
     ;; or a header that does not validate against its layout — a
     ;; pre-layout image page, L00's rule) is never drained. A bitmap
     ;; class goes to ret_drain; class 15 pops its entries here.
     (wasm/defn- rq_drain_ex [page push_fl]
       (wasm/when (wasm/zero? (page_has_queue page))
         (wasm/global-set ThreadUnsafe_ALLOC_KSTAT_DRAINS_SKIPPED
           (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_KSTAT_DRAINS_SKIPPED) 1))
         (wasm/return 0))
       (wasm/when (wasm/not= (read_class_idx page) (wasm/global-get OVERFLOW_CLASS))
         (wasm/return (ret_drain page push_fl)))
       (wasm/let [rq_abs :- :i32 (wasm/+ page (read_page_rq_off page))
               cap :- :i32
                 (wasm/i32-load (wasm/+ rq_abs (wasm/global-get RQ2_CAPACITY))
                             :memory data)
               write :- :i32
                 (wasm/atomic-load :i32
                   (wasm/+ rq_abs (wasm/global-get RQ2_WRITE_CURSOR)))
               read :- :i32
                 (wasm/i32-load (wasm/+ rq_abs (wasm/global-get RQ2_READ_CURSOR))
                             :memory data)
               count :- :i32 0
               slot_off :- :i32 0
               entry :- :i32 0
               off :- :i32 0]
         (wasm/when (wasm/<= cap 0) (wasm/return 0))
         (wasm/block done
           (wasm/loop lp
             (wasm/br-if done (wasm/>=u read write))
             (wasm/set! slot_off
               (wasm/+ rq_abs (wasm/+ (wasm/global-get RQ2_HEADER_SIZE)
                                (wasm/* (wasm/rem-u read cap)
                                     (wasm/global-get RQ2_ENTRY_SIZE)))))
             (wasm/set! entry (wasm/i32-load slot_off :memory data))
             ;; Not yet published: stop. The pusher's store is already
             ;; ordered after its reservation (which is inside write),
             ;; so the next drain sees it.
             (wasm/br-if done
               (wasm/zero? (wasm/bit-and entry (wasm/global-get RQ_ENTRY_READY))))
             (wasm/set! off (wasm/bit-and entry
                                       (wasm/bit-xor (wasm/global-get RQ_ENTRY_READY) -1)))
             ;; Clear the slot so a wraparound reuse never sees a
             ;; stale ready bit. Only the drainer writes here, and a
             ;; pusher's slot is always >= read: no race.
             (wasm/i32-store slot_off 0 :memory data)
             ;; A class-15 entry frees through the coalescing protocol
             ;; (and resets my class-15 scan cursor, C21).
             (wasm/drop (coalesc_free_in_page page off))
             (wasm/global-set ThreadUnsafe_ALLOC_C15_CURSOR 0)
             (wasm/global-set ThreadUnsafe_ALLOC_C15_REARM 1)
             (wasm/set! read (wasm/+ read 1))
             (wasm/set! count (wasm/+ count 1))
             (wasm/br lp)))
         ;; Publish the read cursor (owner-only plain store).
         (rq_set_read rq_abs read)
         (wasm/when (wasm/i32-load (wasm/global-get W7DBG_EN) :memory data) (w7dbg_trace page count 9))
         (wasm/when (wasm/> count 0)
           (wasm/global-set ThreadUnsafe_ALLOC_KSTAT_DRAINS
             (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_KSTAT_DRAINS) 1))
           (wasm/global-set ThreadUnsafe_ALLOC_ST_DRAINS
             (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_DRAINS) 1))
           (wasm/global-set ThreadUnsafe_ALLOC_ST_DRAINED
             (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_DRAINED) count)))
         count))

     ;; page_has_clear_bit [page] -> 1 | 0: a bitmap-class page has a clear allocation bit among its
     ;; block bits (whole words first, then the tail bits). A fresh or part-used page answers at its
     ;; first word; only a full page reads the whole bitmap, and only the adoption walk asks.
     (wasm/defn- page_has_clear_bit [page]
       (wasm/let [tb :- :i32 (read_total_blocks page)
               bm :- :i32 (wasm/+ page (read_bm_off page))
               full :- :i32 (wasm/shr-u tb 5)
               i :- :i32 0
               b :- :i32 0]
         (wasm/block wd
           (wasm/loop wl
             (wasm/br-if wd (wasm/>=u i full))
             (wasm/when (wasm/not= (wasm/atomic-load :i32 (wasm/+ bm (wasm/shl i 2))) -1)
               (wasm/return 1))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br wl)))
         (wasm/set! b (wasm/shl full 5))
         (wasm/block td
           (wasm/loop tl
             (wasm/br-if td (wasm/>=u b tb))
             (wasm/when (wasm/zero? (wasm/bit-and (wasm/atomic-load :i32 (wasm/+ bm (wasm/shl (wasm/shr-u b 5) 2)))
                                                  (wasm/shl 1 (wasm/bit-and b 31))))
               (wasm/return 1))
             (wasm/set! b (wasm/+ b 1))
             (wasm/br tl)))
         0))

     ;; page_has_free [page] -> 1 | 0 (M-R2-3): the page may have a block to
     ;; hand out — its next-fit cursor is not FULL (a free resets it, and a
     ;; fresh page reads 0), or frees are pending on its return queue
     ;; (write != read: the adopter's drain turns them into free bits).
     (wasm/defn- page_has_free [page]
       (wasm/let [rq :- :i32 0]
         ;; The cursor is only a hint (a page filled exactly by its last claim is never probed, so its cursor
         ;; never reads FULL): a cursor that is not FULL is believed only when a clear allocation bit exists
         ;; (L03 round 5, the round-3 audit's orphan corner: such a page was adopted and a region minted for
         ;; nothing). Class 15's cursor is its descriptor probe and is trusted as before.
         (wasm/when (wasm/>= (wasm/atomic-load :i32 (wasm/+ page (wasm/global-get PHV2_NEXT_FIT))) 0)
           (wasm/when (wasm/bit-or (wasm/= (read_class_idx page) (wasm/global-get OVERFLOW_CLASS))
                                   (page_has_clear_bit page))
             (wasm/return 1)))
         (wasm/when (page_has_queue page)
           (wasm/set! rq (wasm/+ page (read_page_rq_off page)))
           (wasm/return
             (wasm/not= (wasm/atomic-load :i32 (wasm/+ rq (wasm/global-get RQ2_WRITE_CURSOR)))
                        (wasm/i32-load (wasm/+ rq (wasm/global-get RQ2_READ_CURSOR)) :memory data))))
         0))

     ;; ============================================================
     ;; adopt_orphan_page — try to adopt a released (owner-0) page of
     ;; the class before claiming a fresh region (design §4.3 step 6,
     ;; VSv1's _tryAdoptOrphan). Walks claimed regions; the first
     ;; class-matching page whose PHV2_OWNER CASes 0 -> my_aid is
     ;; returned (ownership transferred). Returns 0 when no adoptable
     ;; page exists. Gives try_adopt_page its live caller.
     ;; ============================================================

     (wasm/defn- adopt_orphan_page [class_idx my_aid register]
       ;; L03 U1/U2: adopt a released (owner-0) page of the class.
       ;; Walks claimed regions; the first class-matching page whose
       ;; PHV2_OWNER CASes 0 -> my_aid is adopted: with `register` it is
       ;; pushed to my directory and drained (queued frees from its
       ;; orphan era become my free-list entries); without it (the
       ;; nodir path, which builds the directories themselves) it is
       ;; drained with NO free-list push and the CALLER registers it.
       ;; The ADOPTED stat bumps. Returns the page or 0.
       (wasm/let [region_ctr :- :i32 (region_ctr_sound)
               ri :- :i32 0
               page :- :i32 0
               need :- :i32 0
               magic :- :i32 0
               owner :- :i32 0
               s :- :i32 0
               n_sub :- :i32 0
               k :- :i32 0
               sp :- :i32 0]
         ;; the adoption walk is a region walk (C7 counts it)
         (wasm/global-set ThreadUnsafe_ALLOC_ST_WALKS
           (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_WALKS) 1))
         (wasm/block done
           (wasm/loop scan
             (wasm/br-if done (wasm/>=u ri region_ctr))
             (wasm/set! page (wasm/+ (wasm/global-get HEADER_SIZE)
                               (wasm/* ri (wasm/global-get REGION_SIZE))))
             ;; Same reserve-then-commit bounds guard as
             ;; scan_pages_for_free: never touch an un-backed region.
             (wasm/set! need (wasm/div-u (wasm/+ page (wasm/global-get REGION_SIZE))
                                       (wasm/global-get WASM_PAGE_SIZE)))
             (wasm/when (wasm/>=u (wasm/memory-size) need)
               (wasm/set! magic (region_head page))
               (wasm/when (wasm/= magic (wasm/global-get PAGE_MAGIC))
                   ;; A region whose base page is MINE is skipped
                   ;; whole: its spare sub-pages are my growth reserve
                   ;; (graduation mints the next size, C34); they stay
                   ;; adoptable by everyone else.
                   (wasm/when (wasm/not= (wasm/atomic-load :i32
                                           (wasm/+ page (wasm/global-get PHV2_OWNER)))
                                    my_aid)
                     (wasm/set! s (region_sub_size page))
                     (wasm/set! n_sub (wasm/div-u (wasm/global-get REGION_SIZE) s))
                     (wasm/set! k 0)
                     (wasm/block subdone
                       (wasm/loop sublp
                         (wasm/br-if subdone (wasm/>=u k n_sub))
                         (wasm/set! sp (wasm/+ page (wasm/* k s)))
                         (wasm/when (wasm/= (wasm/atomic-load :i32 (wasm/+ sp (wasm/global-get PHV2_MAGIC)))
                                       (wasm/global-get PAGE_MAGIC))
                           (wasm/when (wasm/= (read_class_idx sp) class_idx)
                             (wasm/set! owner (wasm/atomic-load :i32
                                                 (wasm/+ sp (wasm/global-get PHV2_OWNER))))
                             ;; Orphan (owner 0): CAS-adopt. Losing the
                             ;; race just means someone else got it.
                             ;; (M-R2-3: an orphan with no free bit and nothing
                             ;; pending is skipped — adopting it would fail the
                             ;; claim and send the caller to mint a region while a
                             ;; later orphan has room.)
                             (wasm/when (wasm/bit-and (wasm/= owner 0)
                                                     ;; a page of another domain is never adopted (its LABEL)
                                                     (wasm/= (wasm/i32-load (wasm/+ sp (wasm/global-get PHV2_LABEL)) :memory data)
                                                             (alloc_domain_of_id my_aid)))
                               (wasm/when (page_has_free sp)
                               (wasm/when (wasm/= (try_adopt_page sp my_aid) 1)
                                 (note_adoption sp)
                                 (wasm/if register
                                   (wasm/do (dir_push class_idx sp)
                                            (wasm/drop (rq_drain sp)))
                                   (wasm/drop (rq_drain_ex sp 0)))
                                 (wasm/global-set ThreadUnsafe_ALLOC_ST_ADOPTED
                                   (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_ADOPTED) 1))
                                 (wasm/return sp))))))
                         (wasm/set! k (wasm/+ k 1))
                         (wasm/br sublp)))))
               (wasm/when (wasm/= magic 1313296966)
                 (wasm/set! ri (wasm/+ ri (foreign_skip page)))))
             (wasm/set! ri (wasm/+ ri 1))
             (wasm/br scan)))
         0))

     ;; ============================================================
     ;; alloc_release_thread_pages — worker-exit hook (design §4.3
     ;; step 6). Drains and releases every page owned by this
     ;; instance's allocator id, then drops its per-instance current
     ;; pages. Returns the number of pages released. The threading
     ;; host (transform's vs_worker_loop) calls it once per worker at
     ;; shutdown. Gives release_page_ownership its live caller. Kept
     ;; in the link's liveness keep-list (boot.vs) since no in-core
     ;; caller references it.
     ;; ============================================================

     (wasm/defn alloc_release_thread_pages []
       ;; Worker-exit hook (design §4.3 step 6). Orphans every page in
       ;; my directories (final drain first), frees my EH1 region (the
       ;; directories and free lists), disarms tracking, clears the per-id globals,
       ;; and bumps RELEASED. Returns the number of pages released. Kept in
       ;; the link's liveness keep-list (boot.vs) since no in-core
       ;; caller references it.
       ;; ORDER: no state block sits on my pages (V07/V08: the directories
       ;; and free lists are in the EH1 region), so every class is drained
       ;; and orphaned in one pass (L03 M6's class-14-last order served the
       ;; class-14 state blocks), and the EH1 region is freed after the
       ;; last directory read. The drains here leave the free lists out
       ;; (push_fl 0).
       (wasm/let [cls :- :i32 0
               n :- :i32 0
               i :- :i32 0
               page :- :i32 0
               released :- :i32 0]
         (wasm/when (wasm/zero? (alloc_current_thread_id)) (wasm/return 0))
         ;; U5.9 1′ / 4′: the tally's per-thread backing (its frame segments, its staged chunks) is freed by the tally on this
         ;; thread first, while my pages are still mine (tally.vs tally_thread_release)
         (wasm/drop (tally_thread_release))
         ;; Tracking disarms (its counters are this instance's globals: nothing to free, V09).
         (wasm/global-set ThreadUnsafe_ALLOC_TRACK_ON 0)
         ;; Every class — drain, orphan.
         (wasm/block cls_done
           (wasm/loop cls_lp
             (wasm/br-if cls_done (wasm/>=u cls 16))
             (wasm/set! n (dir_count cls))
             (wasm/set! i 0)
             (wasm/block pg_done
               (wasm/loop pg_lp
                 (wasm/br-if pg_done (wasm/>=u i n))
                 (wasm/set! page (dir_get cls i))
                 (wasm/drop (rq_drain_ex page 0))
                 (release_page_ownership page)
                 (wasm/set! released (wasm/+ released 1))
                 (wasm/set! i (wasm/+ i 1))
                 (wasm/br pg_lp)))
             (wasm/set! cls (wasm/+ cls 1))
             (wasm/br cls_lp)))
         ;; The EH1 region, after the last directory read (EH1 rule 4).
         (wasm/when (wasm/global-get ThreadUnsafe_ALLOC_EH1)
           (eh1_free (wasm/global-get ThreadUnsafe_ALLOC_EH1))
           (wasm/global-set ThreadUnsafe_ALLOC_EH1 0))
         ;; This instance owns nothing now.
         (clear_identity_globals)
         (wasm/global-set ThreadUnsafe_ALLOC_ST_RELEASED
           (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_RELEASED) released))
         released))

     ;; ============================================================
     ;; L03 observability + owned class-15 exports (U3/U4). All have
     ;; in-core callers (program_runtime.vs rows), so none needs a
     ;; keep-list entry.
     ;; ============================================================

     ;; page_used_count [page]: live blocks on a page — bitmap
     ;; popcount for bitmap classes, ALLOCATED descriptors for 15.
     (wasm/defn- page_used_count [page]
       (wasm/let [cls :- :i32 (read_class_idx page)
               tb :- :i32 (read_total_blocks page)
               bm :- :i32 0
               b :- :i32 0
               used :- :i32 0
               dt_abs :- :i32 0
               j :- :i32 0]
         (wasm/when (wasm/= cls (wasm/global-get OVERFLOW_CLASS))
           (wasm/set! dt_abs (wasm/+ page (read_bm_off page)))
           (wasm/block dd
             (wasm/loop dl
               (wasm/br-if dd (wasm/>=u j tb))
               (wasm/when (wasm/= (desc_load dt_abs tb j (wasm/global-get DESC_STATUS))
                             (wasm/global-get STATUS_ALLOCATED))
                 (wasm/set! used (wasm/+ used 1)))
               (wasm/set! j (wasm/+ j 1))
               (wasm/br dl)))
           (wasm/return used))
         (wasm/set! bm (wasm/+ page (read_bm_off page)))
         (wasm/block bd
           (wasm/loop bs
             (wasm/br-if bd (wasm/>=u b tb))
             (wasm/when (wasm/bit-and (wasm/i32-load8-u (wasm/+ bm (wasm/shr-u b 3)) :memory data)
                                (wasm/shl 1 (wasm/bit-and b 7)))
               (wasm/set! used (wasm/+ used 1)))
             (wasm/set! b (wasm/+ b 1))
             (wasm/br bs)))
         used))

     ;; alloc_thread_stats [out] — this instance's 12 counters (C27):
     ;; [aid claimed adopted released drains drained pushes fallback
     ;;  walks c15lock atomic plain].
     (wasm/defn alloc_thread_stats {:return :none} [out]
       (wasm/i32-store out (alloc_current_thread_id) :memory data)
       (wasm/i32-store (wasm/+ out 4) (wasm/global-get ThreadUnsafe_ALLOC_ST_CLAIMED) :memory data)
       (wasm/i32-store (wasm/+ out 8) (wasm/global-get ThreadUnsafe_ALLOC_ST_ADOPTED) :memory data)
       (wasm/i32-store (wasm/+ out 12) (wasm/global-get ThreadUnsafe_ALLOC_ST_RELEASED) :memory data)
       (wasm/i32-store (wasm/+ out 16) (wasm/global-get ThreadUnsafe_ALLOC_ST_DRAINS) :memory data)
       (wasm/i32-store (wasm/+ out 20) (wasm/global-get ThreadUnsafe_ALLOC_ST_DRAINED) :memory data)
       (wasm/i32-store (wasm/+ out 24) (wasm/global-get ThreadUnsafe_ALLOC_ST_PUSHES) :memory data)
       (wasm/i32-store (wasm/+ out 28) (wasm/global-get ThreadUnsafe_ALLOC_ST_FALLBACK) :memory data)
       (wasm/i32-store (wasm/+ out 32) (wasm/global-get ThreadUnsafe_ALLOC_ST_WALKS) :memory data)
       (wasm/i32-store (wasm/+ out 36) (wasm/global-get ThreadUnsafe_ALLOC_ST_C15LOCK) :memory data)
       (wasm/i32-store (wasm/+ out 40) (wasm/global-get ThreadUnsafe_ALLOC_ST_ATOMIC) :memory data)
       (wasm/i32-store (wasm/+ out 44) (wasm/global-get ThreadUnsafe_ALLOC_ST_PLAIN) :memory data))

     ;; alloc_page_info [off out] — the 11-field page row (C-observe):
     ;; [page owner class page_size total used rq_cap rq_write rq_read
     ;;  flags next_fit]. An off on NO allocator page (alloc_page_at's 0:
     ;; below the slab header, past the memory, a region with no
     ;; PAGE_MAGIC — a program's static constant, a run past 960 KB) is
     ;; answered by the row with all 11 fields 0, page 0 meaning "no
     ;; allocator page": the row's own answer, every field written (rule
     ;; 12: field init, not a scrub) — never page_used_count,
     ;; read_total_blocks or the queue readers over a region's payload
     ;; read as a header (A0's arbitration, 2026-10-24).
     (wasm/defn alloc_page_info {:return :none} [off out]
       ;; The VALIDATED view (L03 M7): a page with no valid inline return
       ;; queue (RQ_OFF 0, or a pre-layout image page whose header does
       ;; not validate against data_off) reports rq_cap/write/read 0 and
       ;; the NO-QUEUE flag (PAGE_FLAG_NO_QUEUE); a queued page reports its cells.
       (wasm/let [page :- :i32 (alloc_page_at off)
               rq :- :i32 0]
         (wasm/when (wasm/zero? page)
           (wasm/memory-fill out 0 44 :memory data)   ;; the 11 fields, 4 B each, every one 0
           (wasm/return))
         (wasm/i32-store out page :memory data)
         (wasm/i32-store (wasm/+ out 4)
                      (wasm/atomic-load :i32 (wasm/+ page (wasm/global-get PHV2_OWNER)))
                      :memory data)
         (wasm/i32-store (wasm/+ out 8) (read_class_idx page) :memory data)
         (wasm/i32-store (wasm/+ out 12)
                      (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_PAGE_SIZE)) :memory data)
                      :memory data)
         (wasm/i32-store (wasm/+ out 16) (read_total_blocks page) :memory data)
         (wasm/i32-store (wasm/+ out 20) (page_used_count page) :memory data)
         (wasm/if (page_has_queue page)
           (wasm/do
             (wasm/set! rq (wasm/+ page (read_page_rq_off page)))
             (wasm/i32-store (wasm/+ out 24)
                          (wasm/i32-load (wasm/+ rq (wasm/global-get RQ2_CAPACITY)) :memory data)
                          :memory data)
             (wasm/i32-store (wasm/+ out 28)
                          (wasm/atomic-load :i32 (wasm/+ rq (wasm/global-get RQ2_WRITE_CURSOR)))
                          :memory data)
             (wasm/i32-store (wasm/+ out 32)
                          (wasm/i32-load (wasm/+ rq (wasm/global-get RQ2_READ_CURSOR)) :memory data)
                          :memory data)
             (wasm/i32-store (wasm/+ out 36)
                          (wasm/i32-load (wasm/+ rq (wasm/global-get RQ2_FLAGS)) :memory data)
                          :memory data))
           (wasm/do
             (wasm/i32-store (wasm/+ out 24) 0 :memory data)
             (wasm/i32-store (wasm/+ out 28) 0 :memory data)
             (wasm/i32-store (wasm/+ out 32) 0 :memory data)
             (wasm/i32-store (wasm/+ out 36) (wasm/global-get PAGE_FLAG_NO_QUEUE) :memory data)))
         (wasm/i32-store (wasm/+ out 40)
                      (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_NEXT_FIT)) :memory data)
                      :memory data)))

     ;; alloc_blocks [cls n out] -> count: allocate n blocks, writing
     ;; their offsets to out; stops at the first failure.
     (wasm/defn alloc_blocks [cls n out]
       (wasm/let [i :- :i32 0
               off :- :i32 0]
         (wasm/block done
           (wasm/loop lp
             (wasm/br-if done (wasm/>=u i n))
             (wasm/set! off (alloc_block cls))
             (wasm/br-if done (wasm/<= off 0))
             (wasm/i32-store (wasm/+ out (wasm/* i 4)) off :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br lp)))
         i))

     ;; alloc_free_blocks [in n] -> count freed (sum of the 1s).
     (wasm/defn alloc_free_blocks [in n]
       (wasm/let [i :- :i32 0
               cnt :- :i32 0]
         (wasm/block done
           (wasm/loop lp
             (wasm/br-if done (wasm/>=u i n))
             (wasm/set! cnt (wasm/+ cnt
                              (free_block_off
                                (wasm/i32-load (wasm/+ in (wasm/* i 4)) :memory data))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br lp)))
         cnt))

     ;; alloc_free_pairs [cls n] -> count: n alloc/free pairs (the
     ;; caller times it, C38/P3).
     (wasm/defn alloc_free_pairs [cls n]
       (wasm/let [i :- :i32 0
               off :- :i32 0]
         (wasm/block done
           (wasm/loop lp
             (wasm/br-if done (wasm/>=u i n))
             (wasm/set! off (alloc_block cls))
             (wasm/br-if done (wasm/<= off 0))
             (wasm/drop (free_block_off off))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br lp)))
         i))

     ;; alloc_owner_census [cls out cap] -> rows: (owner, pages) pairs
     ;; for every page of the class (sub-pages counted as pages, C8/C35).
     (wasm/defn alloc_owner_census [cls out cap]
       (wasm/let [region_ctr :- :i32 (region_ctr_sound)
               ri :- :i32 0
               page :- :i32 0
               need :- :i32 0
               magic :- :i32 0
               s :- :i32 0
               n_sub :- :i32 0
               k :- :i32 0
               sp :- :i32 0
               owner :- :i32 0
               rows :- :i32 0
               r :- :i32 0
               found :- :i32 0]
         (wasm/block done
           (wasm/loop scan
             (wasm/br-if done (wasm/>=u ri region_ctr))
             (wasm/set! page (wasm/+ (wasm/global-get HEADER_SIZE) (wasm/* ri (wasm/global-get REGION_SIZE))))
             (wasm/set! need (wasm/div-u (wasm/+ page (wasm/global-get REGION_SIZE)) (wasm/global-get WASM_PAGE_SIZE)))
             (wasm/when (wasm/>=u (wasm/memory-size) need)
               (wasm/set! magic (region_head page))
               (wasm/when (wasm/= magic 1313296966)
                 (wasm/set! ri (wasm/+ ri (foreign_skip page))))
               (wasm/when (wasm/= magic (wasm/global-get PAGE_MAGIC))
                 (wasm/set! s (region_sub_size page))
                 (wasm/set! n_sub (wasm/div-u (wasm/global-get REGION_SIZE) s))
                 (wasm/set! k 0)
                 (wasm/block subdone
                   (wasm/loop sublp
                     (wasm/br-if subdone (wasm/>=u k n_sub))
                     (wasm/set! sp (wasm/+ page (wasm/* k s)))
                     (wasm/when (wasm/= (wasm/atomic-load :i32 (wasm/+ sp (wasm/global-get PHV2_MAGIC)))
                                   (wasm/global-get PAGE_MAGIC))
                       (wasm/when (wasm/= (read_class_idx sp) cls)
                         (wasm/set! owner (wasm/atomic-load :i32
                                            (wasm/+ sp (wasm/global-get PHV2_OWNER))))
                         (wasm/set! r 0)
                         (wasm/set! found 0)
                         (wasm/block fd
                           (wasm/loop fl
                             (wasm/br-if fd (wasm/>=u r rows))
                             (wasm/when (wasm/= (wasm/i32-load (wasm/+ out (wasm/* r 8)) :memory data) owner)
                               (wasm/i32-store (wasm/+ out (wasm/+ (wasm/* r 8) 4))
                                 (wasm/+ (wasm/i32-load (wasm/+ out (wasm/+ (wasm/* r 8) 4)) :memory data) 1)
                                 :memory data)
                               (wasm/set! found 1)
                               (wasm/br fd))
                             (wasm/set! r (wasm/+ r 1))
                             (wasm/br fl)))
                         (wasm/when (wasm/bit-and (wasm/zero? found) (wasm/<u rows cap))
                           (wasm/i32-store (wasm/+ out (wasm/* rows 8)) owner :memory data)
                           (wasm/i32-store (wasm/+ out (wasm/+ (wasm/* rows 8) 4)) 1 :memory data)
                           (wasm/set! rows (wasm/+ rows 1)))))
                     (wasm/set! k (wasm/+ k 1))
                     (wasm/br sublp)))))
             (wasm/set! ri (wasm/+ ri 1))
             (wasm/br scan)))
         rows))

     ;; alloc_my_pages [cls out cap] -> total: copy my directory pages
     ;; for the class (claim order, C34) into out, up to cap.
     (wasm/defn alloc_my_pages [cls out cap]
       (wasm/let [blk :- :i32 (eh1_dir cls)
               cnt :- :i32 0
               m :- :i32 0
               i :- :i32 0]
         (wasm/when (wasm/zero? blk) (wasm/return 0))
         (wasm/set! cnt (wasm/i32-load blk :memory data))
         (wasm/set! m cnt)
         (wasm/when (wasm/>u m cap) (wasm/set! m cap))
         (wasm/block done
           (wasm/loop lp
             (wasm/br-if done (wasm/>=u i m))
             (wasm/i32-store (wasm/+ out (wasm/* i 4))
                          (wasm/i32-load (wasm/+ blk (wasm/+ 4 (wasm/* i 4))) :memory data)
                          :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br lp)))
         cnt))

     ;; alloc_track_start [] -> 1 (C28): arm the tracking counters (the wasm globals A0..A15 / F0..F15, model-migration
     ;; V09), each set to 0 — a counter's start value, not a block cleared for reuse: there is no block. Already armed:
     ;; 1, the counts kept. (It answered the class-5 block's offset before V09; its one caller, program_runtime.vs
     ;; rk_atrkstart, drops the answer.)
     (wasm/defn alloc_track_start []
       (wasm/when (wasm/global-get ThreadUnsafe_ALLOC_TRACK_ON)
         (wasm/return 1))
       (wasm/let [k :- :i32 0]
         (wasm/block zd
           (wasm/loop zl
             (wasm/br-if zd (wasm/>=u k 32))
             (track_set k 0)
             (wasm/set! k (wasm/+ k 1))
             (wasm/br zl))))
       (wasm/global-set ThreadUnsafe_ALLOC_TRACK_ON 1)
       1)

     ;; alloc_track_stop [out] -> 1 | 0 (C28): copy the 32 counters into out (128 B), disarm. A disarmed stop writes
     ;; zeros (the out buffer may be a reused block — rule 12, no memory-fill: 32 explicit stores either way).
     (wasm/defn alloc_track_stop [out]
       (wasm/let [on :- :i32 (wasm/global-get ThreadUnsafe_ALLOC_TRACK_ON)
               i :- :i32 0]
         (wasm/block done
           (wasm/loop lp
             (wasm/br-if done (wasm/>=u i 32))
             (wasm/i32-store (wasm/+ out (wasm/* i 4))
                          (wasm/if on (track_get i) 0)
                          :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br lp)))
         (wasm/global-set ThreadUnsafe_ALLOC_TRACK_ON 0)
         on))

     ;; alloc_trace_on/off/read (C29): the W7DBG ring's program face.
     (wasm/defn alloc_trace_on []
       (wasm/i32-store (wasm/global-get W7DBG_EN) 1 :memory data)
       1)

     (wasm/defn alloc_trace_off []
       (wasm/i32-store (wasm/global-get W7DBG_EN) 0 :memory data)
       0)

     ;; alloc_trace_read [out cap] -> n: copy the newest n records
     ;; ([off size site seq], 16 B each) ending at the ring's seq.
     (wasm/defn alloc_trace_read [out cap]
       (wasm/let [seq :- :i32 (wasm/i32-load (wasm/global-get W7DBG_SEQ) :memory data)
               n :- :i32 0
               start :- :i32 0
               i :- :i32 0
               rec :- :i32 0
               dst :- :i32 0]
         (wasm/set! n seq)
         (wasm/when (wasm/>u n cap) (wasm/set! n cap))
         (wasm/when (wasm/>u n (wasm/global-get W7DBG_CAP))
           (wasm/set! n (wasm/global-get W7DBG_CAP)))
         (wasm/set! start (wasm/- seq n))
         (wasm/block done
           (wasm/loop lp
             (wasm/br-if done (wasm/>=u i n))
             (wasm/set! rec (wasm/+ (wasm/global-get W7DBG_REC0)
                              (wasm/* (wasm/rem-u (wasm/+ start i) (wasm/global-get W7DBG_CAP)) 16)))
             (wasm/set! dst (wasm/+ out (wasm/* i 16)))
             (wasm/i32-store dst (wasm/i32-load rec :memory data) :memory data)
             (wasm/i32-store (wasm/+ dst 4) (wasm/i32-load (wasm/+ rec 4) :memory data) :memory data)
             (wasm/i32-store (wasm/+ dst 8) (wasm/i32-load (wasm/+ rec 8) :memory data) :memory data)
             (wasm/i32-store (wasm/+ dst 12) (wasm/i32-load (wasm/+ rec 12) :memory data) :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br lp)))
         n))

     ;; alloc_c15_lock / alloc_c15_unlock (C23): the one class-15
     ;; spinlock (header cell 584), moved here from program_runtime.vs
     ;; and hamt.vs; acquires count c15_lock_acquires (index 9).
     (wasm/defn alloc_c15_lock {:return :none} []
       (wasm/block done
         (wasm/loop spin
           (wasm/br-if done
             (wasm/= (wasm/atomic-rmw-cas :i32 (wasm/global-get HSC_LOCK) 0 1) 0))
           (wasm/br spin)))
       (wasm/global-set ThreadUnsafe_ALLOC_ST_C15LOCK
         (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_C15LOCK) 1)))

     (wasm/defn alloc_c15_unlock {:return :none} []
       (wasm/atomic-store :i32 (wasm/global-get HSC_LOCK) 0))

     ;; crypto_stage / crypto_stage_release — the raw staging the
     ;; rt-crypto-* rows (program_runtime.vs) hand to the raw-memory
     ;; crypto functions. aes.vs / gcm.vs state their buffer contract
     ;; plainly: "its buffers are raw regions". A page-data block
     ;; cannot serve: in a keystream build the rows' staging writes
     ;; are lowered, so bytes staged in a page rest ENCRYPTED and
     ;; the raw functions read ciphertext (measured 2026-10-15: the
     ;; aes-ctr NIST vector is wrong flag-on at every size, right
     ;; flag-off). A claimed region carries no PAGE_MAGIC, so the
     ;; keystream classification passes it raw in both directions:
     ;; the rows stage plaintext there, the raw functions read
     ;; plaintext, and the rows' leaf_of_buf reads the result back
     ;; through the same passthrough into a correctly encrypted
     ;; leaf.
     ;;   size <= REGION_SIZE: the ONE shared region at
     ;;   CRYPTO_STAGE_OFF, claimed lazily by whichever caller first
     ;;   needs it and serialized by the CRYPTO_STAGE_LOCK spinlock,
     ;;   held from here until crypto_stage_release — the sha
     ;;   workspace discipline (sha256.vs's lock is likewise held
     ;;   across a whole hash; a trap mid-row leaves it held, as a
     ;;   trap inside sha256 leaves SHA_WORKSPACE_LOCK held — traps
     ;;   are instance-fatal). Claiming under the lock needs no
     ;;   publish sentinel: the first holder claims, stores the
     ;;   base, and every later holder reads it.
     ;;   size > REGION_SIZE: a run of consecutive regions (claim_regions),
     ;;   this call's own (alloc_sized tier 1's pattern, no lock);
     ;;   release is then a no-op — claimed regions stay claimed,
     ;;   as tier 1's do.
     ;; Returns the staging base, or -1 when a claim was refused
     ;; (the caller turns it into its oom path).
     (wasm/defn crypto_stage [size]
       (wasm/let [blk :- :i32 0]
         (wasm/when (wasm/<=u size (wasm/global-get REGION_SIZE))
           (wasm/block ldone
             (wasm/loop lspin
               (wasm/br-if ldone
                 (wasm/= (wasm/atomic-rmw-cas :i32 (wasm/global-get CRYPTO_STAGE_LOCK) 0 1) 0))
               (wasm/br lspin)))
           (wasm/set! blk (wasm/atomic-load :i32 (wasm/global-get CRYPTO_STAGE_OFF)))
           (wasm/when (wasm/zero? blk)
             (wasm/set! blk (claim_low 1))
             (wasm/when (wasm/< blk 0)
               (wasm/atomic-store :i32 (wasm/global-get CRYPTO_STAGE_LOCK) 0)
               (wasm/return -1))
             (wasm/atomic-store :i32 (wasm/global-get NO_PAGE_ANY_OFF) 1)   ;; a program's bytes lie in it
             (wasm/atomic-store :i32 (wasm/global-get CRYPTO_STAGE_OFF) blk))
           (wasm/return blk))
         (claim_regions (wasm/shr-u (wasm/+ size 1048575) 20))))

     ;; Release a crypto_stage staging: only the shared-region
     ;; path holds anything (the CRYPTO_STAGE_LOCK); a claimed
     ;; run is the caller's own and stays claimed.
     (wasm/defn crypto_stage_release {:return :none} [size]
       (wasm/when (wasm/<=u size (wasm/global-get REGION_SIZE))
         (wasm/atomic-store :i32 (wasm/global-get CRYPTO_STAGE_LOCK) 0)))

     ;; alloc_c15_page_for_thread [my] -> page | -1: the owned
     ;; class-15 claim: lay out a page, register it in my directory,
     ;; make it my current coalescing page.
     (wasm/defn alloc_c15_page_for_thread [my]
       (wasm/let [page :- :i32 (alloc_coalesc_page my)]
         (wasm/when (wasm/< page 0) (wasm/return page))
         (dir_push (wasm/global-get OVERFLOW_CLASS) page)
         (wasm/global-set ThreadUnsafe_ALLOC_MY_C15_PAGE page)
         (wasm/global-set ThreadUnsafe_ALLOC_ST_CLAIMED
           (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_CLAIMED) 1))
         page))

     ;; coalesc_scan_my_pages [my size] -> off | -1: VSv1
     ;; _allocOverflow's cursor-forward walk over my class-15
     ;; directory (C21). The cursor names the directory index to
     ;; start from; any class-15 free on my pages resets it to 0.
     (wasm/defn- coalesc_scan_my_pages [my size]
       (wasm/let [n :- :i32 (dir_count (wasm/global-get OVERFLOW_CLASS))
               start :- :i32 (wasm/global-get ThreadUnsafe_ALLOC_C15_CURSOR)
               j :- :i32 0
               idx :- :i32 0
               page :- :i32 0
               off :- :i32 0]
         (wasm/when (wasm/zero? n) (wasm/return -1))
         (wasm/when (wasm/>=u start n) (wasm/set! start 0))
         (wasm/block done
           (wasm/loop lp
             (wasm/br-if done (wasm/>=u j n))
             (wasm/set! idx (wasm/rem-u (wasm/+ start j) n))
             (wasm/set! page (dir_get (wasm/global-get OVERFLOW_CLASS) idx))
             (wasm/set! off (coalesc_alloc_in_page page size))
             (wasm/when (wasm/>= off 0)
               (wasm/global-set ThreadUnsafe_ALLOC_MY_C15_PAGE page)
               (wasm/global-set ThreadUnsafe_ALLOC_C15_CURSOR idx)
               (wasm/return off))
             (wasm/set! j (wasm/+ j 1))
             (wasm/br lp)))
         -1))

     ;; coalesc_alloc_owned [my size] -> off | -1: the owned class-15
     ;; protocol (C20-C22) with NO lock: drain my class-15 pages'
     ;; queues, try my current page, walk my directory
     ;; cursor-forward, then claim a fresh page.
     (wasm/defn coalesc_alloc_owned [my size]
       (wasm/let [n :- :i32 (dir_count (wasm/global-get OVERFLOW_CLASS))
               i :- :i32 0
               page :- :i32 (wasm/global-get ThreadUnsafe_ALLOC_MY_C15_PAGE)
               off :- :i32 0]
         (wasm/block dd
           (wasm/loop dl
             (wasm/br-if dd (wasm/>=u i n))
             (drain_page_if_queued (dir_get (wasm/global-get OVERFLOW_CLASS) i))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br dl)))
         (wasm/block claim
           ;; C21: a free since the last allocation re-armed the cursor walk: it goes FIRST, from the cursor (reset
           ;; to 0), so an earlier page's freed extent is taken before the current page's tail. The walk includes
           ;; the current page, so a miss goes straight to the claim.
           (wasm/when (wasm/global-get ThreadUnsafe_ALLOC_C15_REARM)
             (wasm/global-set ThreadUnsafe_ALLOC_C15_REARM 0)
             (wasm/set! off (coalesc_scan_my_pages my size))
             (wasm/when (wasm/>= off 0) (wasm/return off))
             (wasm/br claim))
           (wasm/when (wasm/not= page 0)
             (wasm/set! off (coalesc_alloc_in_page page size))
             (wasm/when (wasm/>= off 0) (wasm/return off)))
           (wasm/set! off (coalesc_scan_my_pages my size))
           (wasm/when (wasm/>= off 0) (wasm/return off)))
         (wasm/set! page (alloc_c15_page_for_thread my))
         (wasm/when (wasm/< page 0) (wasm/return page))
         (coalesc_alloc_in_page page size)))

   
     ;; coalesc_alloc_shared_walk [size] -> off | -1 (L03 C20): the
     ;; shared protocol's cross-page walk — try every owner-0
     ;; class-15 page (whole regions only; class 15 has no sub-pages)
     ;; before the caller claims a fresh page. The caller holds
     ;; alloc_c15_lock; coalesc_alloc_in_page's per-descriptor locks
     ;; keep each try sound.
     (wasm/defn coalesc_alloc_shared_walk [size]
       (wasm/let [region_ctr :- :i32 (region_ctr_sound)
               ri :- :i32 0
               page :- :i32 0
               need :- :i32 0
               magic :- :i32 0
               off :- :i32 0]
         (wasm/block done
           (wasm/loop scan
             (wasm/br-if done (wasm/>=u ri region_ctr))
             (wasm/set! page (wasm/+ (wasm/global-get HEADER_SIZE)
                               (wasm/* ri (wasm/global-get REGION_SIZE))))
             (wasm/set! need (wasm/div-u (wasm/+ page (wasm/global-get REGION_SIZE))
                                   (wasm/global-get WASM_PAGE_SIZE)))
             (wasm/when (wasm/>=u (wasm/memory-size) need)
               (wasm/set! magic (region_head page))
               (wasm/when (wasm/= magic (wasm/global-get PAGE_MAGIC))
                 (wasm/when (wasm/= (read_class_idx page) (wasm/global-get OVERFLOW_CLASS))
                   (wasm/when (wasm/= (wasm/atomic-load :i32
                                         (wasm/+ page (wasm/global-get PHV2_OWNER)))
                                0)
                     (wasm/set! off (coalesc_alloc_in_page page size))
                     (wasm/when (wasm/>= off 0) (wasm/return off)))))
               (wasm/when (wasm/= magic 1313296966)
                 (wasm/set! ri (wasm/+ ri (foreign_skip page)))))
             (wasm/set! ri (wasm/+ ri 1))
             (wasm/br scan)))
         -1))

     ;; ============================================================
     ;; L00 K0a — adoption counting and the kstat surface for the
     ;; no-queue page rule (read_page_rq_off). Appended after the last
     ;; existing defn. The kstat exports are the observability the
     ;; program-runtime rows `rt-kstat-page` `rt-kstat-alloc`
     ;; `rt-kstat-page-rq-off` `rt-kstat-page-format-legacy`
     ;; `rt-kstat-page-format` `rt-kstat-alloc-as` `rt-kstat-free-as`
     ;; `rt-kstat-block-free` `rt-kstat-drain` reach; they allocate
     ;; nothing, claim nothing but the one region the formatter is
     ;; asked for, and keep their state in the per-instance counters.
     ;; ============================================================

     ;; note_adoption(page) — a successful try_adopt_page just made
     ;; `page` this instance's: count it when the page has no queue.
     (wasm/defn- note_adoption {:return :none} [page]
       (wasm/when (wasm/zero? (read_page_rq_off page))
         (wasm/global-set ThreadUnsafe_ALLOC_KSTAT_LEGACY_ADOPTIONS
           (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_KSTAT_LEGACY_ADOPTIONS) 1)))
       (wasm/return))

     ;; alloc_kstat_page(page, out) — eight i32 at out: owner, class,
     ;; header version, the queue offset read_page_rq_off answers, data
     ;; offset, queue depth (write - read cursors; 0 without a queue),
     ;; queue pushes (the write cursor; 0 without a queue), the raw
     ;; RQ_OFF header cell.
     (wasm/defn alloc_kstat_page {:return :none} [page out]
       (wasm/let [rq_off :- :i32 (read_page_rq_off page)
               w :- :i32 0
               r :- :i32 0]
         (wasm/when rq_off
           (wasm/set! w (rq_read_write (wasm/+ page rq_off)))
           (wasm/set! r (rq_read_read (wasm/+ page rq_off))))
         (wasm/i32-store out (read_page_owner page) :memory data)
         (wasm/i32-store (wasm/+ out 4) (read_class_idx page) :memory data)
         (wasm/i32-store (wasm/+ out 8)
           (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_VERSION)) :memory data)
           :memory data)
         (wasm/i32-store (wasm/+ out 12) rq_off :memory data)
         (wasm/i32-store (wasm/+ out 16) (read_data_off page) :memory data)
         (wasm/i32-store (wasm/+ out 20) (wasm/- w r) :memory data)
         (wasm/i32-store (wasm/+ out 24) w :memory data)
         (wasm/i32-store (wasm/+ out 28) (page_rq_off_cell page) :memory data)
         (wasm/return)))

     ;; alloc_kstat_counters(out) — three i32 at out: legacy adoptions,
     ;; drains (rq_drain calls that drained an entry), drains skipped
     ;; (rq_drain calls on a page with no queue).
     (wasm/defn alloc_kstat_counters {:return :none} [out]
       (wasm/i32-store out (wasm/global-get ThreadUnsafe_ALLOC_KSTAT_LEGACY_ADOPTIONS) :memory data)
       (wasm/i32-store (wasm/+ out 4) (wasm/global-get ThreadUnsafe_ALLOC_KSTAT_DRAINS) :memory data)
       (wasm/i32-store (wasm/+ out 8) (wasm/global-get ThreadUnsafe_ALLOC_KSTAT_DRAINS_SKIPPED) :memory data)
       (wasm/return))

     ;; alloc_kstat_page_format_legacy(class_idx, owner_id) -> page | -1
     ;; Claims a region and formats a page of the class the way MAIN's
     ;; page_init did (the layout the frozen pair's allocator still
     ;; writes): version 2, the block count sized for a 4096-entry queue
     ;; (RQ2_INITIAL_SIZE) that DATA_OFF never made room for, so
     ;; RQ_OFF == DATA_OFF == BM_OFF + bitmap bytes, a counter page CID,
     ;; NEXT_FIT 0. Block 0 — free, as the bitmap says — carries a
     ;; poison queue header (write cursor 0x30000003, read 0x30000000,
     ;; capacity 0x7fffffff): what a kernel that trusted RQ_OFF would
     ;; drain, and a slot address 3 GB past any memory. The magic is
     ;; published last behind a fence, as page_init does.
     (wasm/defn alloc_kstat_page_format_legacy [class_idx owner_id]
       (wasm/when (wasm/bit-or (wasm/< class_idx 0)
                         (wasm/>= class_idx (wasm/global-get OVERFLOW_CLASS)))
         (wasm/return -1))
       (wasm/let [block_size :- :i32 (class_to_block_size class_idx)
               page_size :- :i32 (wasm/global-get REGION_SIZE)
               bm_off :- :i32 (wasm/global-get PAGE_HDR_SIZE)
               region :- :i32 0
               total_blocks :- :i32 0
               bmb :- :i32 0
               data_off :- :i32 0]
         (wasm/when (wasm/< block_size 0) (wasm/return -1))
         (wasm/set! region (claim_region))
         (wasm/when (wasm/< region 0) (wasm/return -1))
         (wasm/set! total_blocks
           (wasm/div-u (wasm/- (wasm/- page_size bm_off)
                               (wasm/global-get RQ2_INITIAL_SIZE))
                       (wasm/+ block_size 1)))
         (wasm/set! bmb (bm_bytes_for total_blocks))
         (wasm/set! data_off (wasm/+ bm_off bmb))
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_PAGE_CID))
           (wasm/atomic-rmw-add :i32 (wasm/global-get PAGE_CID_CTR_OFF) 1)
           :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_CLASS_IDX))
                      class_idx :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_BLOCK_SIZE))
                      block_size :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_PAGE_SIZE))
                      page_size :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_TOTAL_BLOCKS))
                      total_blocks :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_BM_OFF))
                      bm_off :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_DATA_OFF))
                      data_off :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_OWNER))
                      owner_id :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_VERSION))
                      (wasm/global-get PAGE_LEGACY_VERSION) :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_LABEL)) 0 :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_RQ_OFF))
                      data_off :memory data)
         (wasm/i32-store (wasm/+ region (wasm/global-get PHV2_NEXT_FIT)) 0 :memory data)
         ;; The bitmap of a fresh page starts clear (page_init fills it
         ;; too); block 0's poison is written into a FREE block.
         (wasm/memory-fill (wasm/+ region bm_off) 0 bmb :memory data)
         (wasm/i32-store (wasm/+ region data_off) 805306371 :memory data)
         (wasm/i32-store (wasm/+ (wasm/+ region data_off) 4) 805306368 :memory data)
         (wasm/i32-store (wasm/+ (wasm/+ region data_off) 8) 2147483647 :memory data)
         (wasm/i32-store (wasm/+ (wasm/+ region data_off) 12) 0 :memory data)
         (wasm/atomic-fence)
         (wasm/atomic-store :i32 (wasm/+ region (wasm/global-get PHV2_MAGIC))
                         (wasm/global-get PAGE_MAGIC))
         region))

     ;; alloc_kstat_alloc_as(class_idx, id) -> block | negative
     ;; One alloc_block as allocator id `id`: the instance's identity is switched to `id` through
     ;; alloc_set_current_thread_id (an identity owns its directories, free lists and current pages: setting the id
     ;; global alone — what L00's version did, before the directories existed — made the call pop and walk the
     ;; CALLER's state), the call runs with the pages `id` owns (a thread with none takes the scan and adoption
     ;; paths), then the caller's identity is put back and rebuilt from its pages' stamps. The page the call adopted
     ;; or claimed stays stamped with `id`.
     (wasm/defn alloc_kstat_alloc_as [class_idx id]
       (wasm/when (wasm/bit-or (wasm/< class_idx 0)
                         (wasm/>= class_idx (wasm/global-get OVERFLOW_CLASS)))
         (wasm/return -1))
       (wasm/let [saved_id :- :i32 (wasm/global-get ThreadUnsafe_ALLOC_CURRENT_THREAD_ID)
               block :- :i32 0]
         (wasm/drop (alloc_set_current_thread_id id))
         (wasm/set! block (alloc_block class_idx))
         (wasm/drop (alloc_set_current_thread_id saved_id))
         block))

;; alloc_kstat_alloc_from_page(page, id) -> block | negative
     ;; One allocation as allocator id `id` FROM THE NAMED PAGE (L03 round 5, M-R3-2): the page is the one the caller
     ;; holds a receipt for (alloc_kstat_page_format_legacy / rt-kstat-page-format return it), not whichever owner-0
     ;; page of the class the adoption walk meets first — with graduated sub-pages an id's first page has adoptable
     ;; siblings in earlier regions, so "the first owner-0 page" is no contract. An ORPHAN page is adopted by `id`
     ;; exactly as adopt_orphan_page adopts it (CAS, legacy-adoption count, directory push, drain, ADOPTED), made
     ;; its current page for the class, then one block is taken (free list first, as the owned path does, then a
     ;; claim on the page). A page `id` already owns is taken as it stands; a page another id owns answers -3. A
     ;; class-15 page or an offset that is no page answers -1. The caller's identity is put back (see
     ;; alloc_kstat_alloc_as).
     (wasm/defn alloc_kstat_alloc_from_page [page id]
       (wasm/when (wasm/not= (wasm/atomic-load :i32 (wasm/+ page (wasm/global-get PHV2_MAGIC)))
                             (wasm/global-get PAGE_MAGIC))
         (wasm/return -1))
       (wasm/let [cls :- :i32 (read_class_idx page)
               saved_id :- :i32 (wasm/global-get ThreadUnsafe_ALLOC_CURRENT_THREAD_ID)
               owner :- :i32 0
               block :- :i32 -3]
         (wasm/when (wasm/bit-or (wasm/< cls 0) (wasm/>= cls (wasm/global-get OVERFLOW_CLASS)))
           (wasm/return -1))
         (wasm/when (wasm/zero? id) (wasm/return -3))
         (wasm/drop (alloc_set_current_thread_id id))
         (wasm/set! owner (wasm/atomic-load :i32 (wasm/+ page (wasm/global-get PHV2_OWNER))))
         (wasm/when (wasm/= owner 0)
           (wasm/when (wasm/= (try_adopt_page page id) 1)
             (note_adoption page)
             (dir_push cls page)
             (wasm/drop (rq_drain page))
             (wasm/global-set ThreadUnsafe_ALLOC_ST_ADOPTED
               (wasm/+ (wasm/global-get ThreadUnsafe_ALLOC_ST_ADOPTED) 1))
             (wasm/set! owner id)))
         (wasm/when (wasm/= owner id)
           (my_cur_page_set cls page)
           (wasm/set! block (fl_pop cls))
           (wasm/when (wasm/zero? block)
             (wasm/set! block (alloc_from_my_page page cls)))
           (wasm/when (wasm/> block 0) (track_alloc_bump cls)))
         (wasm/drop (alloc_set_current_thread_id saved_id))
         block))

     ;; alloc_kstat_free_as(off, id) -> free_block_off's answer
     ;; One free_block_off as allocator id `id`, the caller's identity put back (see alloc_kstat_alloc_as).
     (wasm/defn alloc_kstat_free_as [off id]
       (wasm/let [saved_id :- :i32 (wasm/global-get ThreadUnsafe_ALLOC_CURRENT_THREAD_ID)
               r :- :i32 0]
         (wasm/drop (alloc_set_current_thread_id id))
         (wasm/set! r (free_block_off off))
         (wasm/drop (alloc_set_current_thread_id saved_id))
         r))

     ;; alloc_kstat_block_free(off) -> 1 when the bitmap bit of the block
     ;; at `off` is clear — or set with the block's descriptor PENDING (a
     ;; foreign free waiting on the return queue: freed, its bit not yet
     ;; taken by the owner's drain; the descriptor-table spike) — 0 when
     ;; set and live, -1 for a class-15 page, and -1 for a block the
     ;; allocator has no answer for: an offset below the slab header or
     ;; past the memory, a region whose page_of base carries no PAGE_MAGIC
     ;; (a program's static constant — a string literal's block, named by
     ;; a v3 slot where v2 embedded the value — or a run past 960 KB), a
     ;; page whose block size reads 0, or an offset before its first block
     ;; or past its last. A query answers; it never divides by payload
     ;; (MEASURED on the landed builder, A4's sbprobe element 2: the
     ;; literal "s"'s block in a region whose first u32 is 0 → `integer
     ;; divide by zero`).
     (wasm/defn alloc_kstat_block_free [off]
       (wasm/let [page :- :i32 0
               bs :- :i32 0
               block_idx :- :i32 0
               w :- :i32 0]
         (wasm/set! page (alloc_page_at off))   ;; page_of, sub-page aware (round-3 audit nit N8); 0: no allocator page
         (wasm/when (wasm/zero? page) (wasm/return -1))
         (wasm/when (wasm/= (read_class_idx page) (wasm/global-get OVERFLOW_CLASS))
           (wasm/return -1))
         (wasm/set! bs (read_block_size page))
         (wasm/when (wasm/zero? bs) (wasm/return -1))
         (wasm/set! block_idx (wasm/div-u (wasm/- off (wasm/+ page (read_data_off page))) bs))
         (wasm/when (wasm/>=u block_idx (read_total_blocks page)) (wasm/return -1))
         (wasm/set! w (wasm/atomic-load :i32
                        (wasm/+ (wasm/+ page (read_bm_off page))
                                (wasm/shl (wasm/shr-u block_idx 5) 2))))
         (wasm/when (wasm/zero? (wasm/bit-and w (wasm/shl 1 (wasm/bit-and block_idx 31)))) (wasm/return 1))
         (alloc_desc_pending page block_idx)))

     ;; alloc_kstat_page_extent(page) → the byte offset, from the (sub-)page at `page`, of the end of its last ALLOCATED or
     ;; RETIRED block — the prefix of the page a reader needs (vs.tier page-extent: eve's page writer sends that prefix);
     ;; DATA_OFF when the page holds none; -1 when `page` is not the base of an allocator page (a region the foreign record
     ;; names, asked before any load: K1 + K4; a region with no PAGE_MAGIC; an offset inside a page). ExtCID v3 Phase B,
     ;; B0's build, K3 (B5's ask, HEADER-RESTORE-STATUS 2026-10-24 11:40 AM ET).
     ;;   bitmap classes 0..14: the highest SET bit's block end, DATA_OFF + (i + 1) * BLOCK_SIZE — a set bit is a block
     ;;     allocated, retired and not yet freed, or freed by another thread with its drain still to come: each of them bytes
     ;;     a reader may be handed;
     ;;   class 15: the max of DATA_OFF + DATA_OFFSET + BLOCK_CAPACITY over the descriptors whose STATUS is ALLOCATED or
     ;;     RETIRED (a FREE extent and a ZEROED_UNUSED row are no block);
     ;;   a page with no block index (TOTAL_BLOCKS 0 or BLOCK_SIZE 0: eve.vs's BLOCK PAGES, bump-filled): its PAGE_SIZE,
     ;;     the whole page — no answer here can name its last block.
     ;; A query: reads the header, the bitmap or the descriptor table; allocates and writes nothing.
     (wasm/defn alloc_kstat_page_extent [page]
       (wasm/let [d :- :i32 0
               bs :- :i32 0
               total :- :i32 0
               bm :- :i32 0
               wi :- :i32 0
               wd :- :i32 0
               hi :- :i32 -1
               j :- :i32 0
               s :- :i32 0
               e :- :i32 0
               ext :- :i32 0]
         (wasm/when (region_in_foreign_run page) (wasm/return -1))
         (wasm/when (wasm/not= (alloc_page_at page) page) (wasm/return -1))
         (wasm/set! d (read_data_off page))
         (wasm/set! total (read_total_blocks page))
         (wasm/when (wasm/= (read_class_idx page) (wasm/global-get OVERFLOW_CLASS))
           (wasm/set! bm (wasm/+ page (read_bm_off page)))   ;; class 15: BM_OFF names the descriptor table
           (wasm/set! ext d)
           (wasm/block cd
             (wasm/loop cl
               (wasm/br-if cd (wasm/>=u j total))
               (wasm/set! s (desc_load bm total j (wasm/global-get DESC_STATUS)))
               (wasm/when (wasm/or (wasm/= s (wasm/global-get STATUS_ALLOCATED)) (wasm/= s (wasm/global-get STATUS_RETIRED)))
                 (wasm/set! e (wasm/+ d (wasm/+ (desc_load bm total j (wasm/global-get DESC_DATA_OFFSET))
                                                (desc_load bm total j (wasm/global-get DESC_BLOCK_CAPACITY)))))
                 (wasm/when (wasm/>u e ext) (wasm/set! ext e)))
               (wasm/set! j (wasm/+ j 1))
               (wasm/br cl)))
           (wasm/return ext))
         (wasm/set! bs (read_block_size page))
         (wasm/when (wasm/or (wasm/zero? total) (wasm/zero? bs))
           (wasm/return (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_PAGE_SIZE)) :memory data)))
         (wasm/set! bm (wasm/+ page (read_bm_off page)))
         (wasm/set! wi (wasm/shr-u (wasm/+ total 31) 5))
         (wasm/block bd
           (wasm/loop bl
             (wasm/br-if bd (wasm/zero? wi))
             (wasm/set! wi (wasm/- wi 1))
             (wasm/set! wd (wasm/atomic-load :i32 (wasm/+ bm (wasm/shl wi 2))))
             (wasm/when wd
               (wasm/set! hi (wasm/+ (wasm/shl wi 5) (wasm/- 31 (wasm/i32-clz wd))))
               (wasm/br bd))
             (wasm/br bl)))
         (wasm/when (wasm/< hi 0) (wasm/return d))
         (wasm/when (wasm/>=u hi total) (wasm/set! hi (wasm/- total 1)))
         (wasm/+ d (wasm/* (wasm/+ hi 1) bs))))
   ])
