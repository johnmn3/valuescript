;; header-map.vs — the one registry of slab-header (region-0) cells (L02).
;;
;; Every region-0 address cell below 65536 is a row here: name, offset, width in bytes, kind, owning module, note.
;; The static gate vs/scripts/check-header-map reads these rows and the kernel sources and fails on: an overlap between
;; rows; a (wasm/global NAME n) def whose value differs from its row; a *_LOCK global that is not a lock row; a row
;; nothing references; a region-0 address use or LITERAL access (an integer literal address < 65536) with no row, or
;; one that runs past its row; a dead header-named global; a retired name defined or used again. The precise rules
;; are the header of the script. No lane picks a header cell: it takes the row this file assigns (master plan §2 rule 4).
;;
;; kind: cell    — one region-0 address cell
;;       lock    — a region-0 spinlock word (the C4 roster)
;;       scratch — a region-0 multi-byte scratch area
;;       band    — a reserved range several cells will live in
;;       retired — a cell that was deleted: its NAME must not be defined or referenced again (offset/width are the
;;                 last values it had, kept for the history; retired rows are exempt from the overlap rule)
;;
;; A row's NOTE may start with a marker that says how its cell is addressed:
;;   LITERAL:  the cell is reached only by integer-literal addresses (a module that is global-free, e.g.
;;             program_runtime.vs); there is no (wasm/global NAME n) def, so the row needs no def — it needs a literal
;;             access inside its extent.
;;   EXTERNAL: <path under vs/> — the cell's def lives outside the kernel .vs sources, in that file as (def NAME n);
;;             the gate checks the def.
;;   RESERVED: <lane> — assigned to a lane that has not declared its global yet, or a band its owner keeps reserved
;;             after its last use moved out (SHA_W_BASE); no def and no use is tolerated, and once the def appears its
;;             value must equal the row's (the gate says so otherwise). `check-header-map --strict` (the landing run)
;;             fails a RESERVED row that still has no def.
;;
;; A row's NOTE may also carry, anywhere in it, the marker that says the cell belongs to a RUN, not to the slab:
;;   RUN-SCOPED: <why> — a file-backed slab (vs-eve-host --cache-path, W2) is the previous run's memory, header cells
;;             included; vs-eve-host writes 0 to every run-scoped cell when it adopts one, before _start, so a run
;;             starts on them as on a formatted slab. EVERY lock row carries it (the gate's R12): a lock held when its
;;             run was killed is never released, and the next run would spin on it without bound (model-migration
;;             D1). The host's list is generated from these rows — `check-header-map --run-scoped-c`, which
;;             vs/hosts/eve-mmap/build runs — never kept by hand. A run-scoped cell is 4-aligned and a multiple of 4
;;             wide (the host clears it a 32-bit word at a time).
;;
;; A row's NOTE names the readers OUTSIDE the kernel's sources, which the gate does not read ("Read by its number outside
;; the kernel: <file> <definition>"; the list was made by a search of src/ on 2026-12-26). A change of what a cell says
;; changes those definitions in the same commit: 2026-12-26 the windows' record moved out of the region list, cell 176 no
;; longer said "a window exists", and two readers in core.vs still took it so.
;;
;; The registry is the SLAB's region 0. A module's second memory (core.vs imports env/scratch) has no rows here: a cell
;; addressed only with `:memory scratch` is not a slab cell (the gate's R11; CORE_HAMT_OUT_VLEN below).
;;
;; Widths come from the owning module's layout comments; "(est.)" marks a bound estimated from usage (the gate treats
;; the declared extent as authoritative — a lane that needs more widens the row first, and the overlap rule says
;; whether it may). Rows are kept sorted by offset.
;;
;; Required by nothing at run time; read by the gate. Not required by kernel.vs (it would splice data into the
;; module); it is documentation the build ignores.
(ns vs.kernel.wasm.header-map {:vs/lang true})

(def header-map-rows
  '[;; name                            off    w     kind      owner                 note
    ["REGION_CTR_OFF"                   0      4     "cell"    "alloc.vs"            "atomic i32 region counter. Read by its number outside the kernel: src/vs/base/region.vs claimed-regions"]
    ["CUR_PAGE_OFF"                     64     64    "cell"    "alloc.vs"            "16x i32 cur-page table (64..127)"]
    ["PAGE_CID_CTR_OFF"                 128    4     "cell"    "alloc.vs"            "atomic i32 CID sequence"]
    ["PR_REDEF_CELLS_OFF"               132    8     "cell"    "program_runtime.vs"  "LITERAL: (A) the :redef cell region: +0 its base, +4 FI0 (the first image fi with a cell; cell of fi = base + 4(fi - FI0)); THE LINK writes both as image data when it lays the region out (U2.3 A-LINK 2b), program_runtime's publication (redef_arm) reads them; 0 base = no region (a :direct link). Not run-scoped: link constants, valid from the first instruction. The region's words (0 = never redefined, else the name's permanent Var) live and persist with the var registry they point into (D4-74 (b), U2.2 iv)"]
    ["PR_LOC_STATE_OFF"                 144    4     "cell"    "program_runtime.vs"  "LITERAL: set-once handle to the source-location state atom (its value the LOCS block, 64 B); 0 = never begun; 132..191 was free"]
    ["PAGE_TABLE_ROOT_OFF"              148    4     "cell"    "eve.vs"              "L14 C6 the CID-to-region table's region base: 0 none, 1 being initialized, else the region (eve.vs _pt_root)"]
    ["PR_PAGE_TIER_OFF"                 156    4     "cell"    "program_runtime.vs"  "LITERAL: set-once handle (S3) to the program atom holding the page tier fn (model-migration P1, census R15): $tier_atom publishes it by one CAS from 0; rt-page-tier! is the atom's $kwrite, pm_serve_g reads through $tier_now; RUN-SCOPED: vs-eve-host writes 0 when it adopts a slab (L14 unit 7, M3)"]
    ["RUNTIME_ATOM_OFF"                 160    4     "cell"    "program_runtime.vs"  "LITERAL: L14 C11 the slab's runtime atom (VSv1 runtimeAtomDeref), 0 until minted: vs.core/runtime-atom"]
    ["PR_TIER_POLICY_OFF"               164    4     "cell"    "program_runtime.vs"  "LITERAL: set-once handle (S3) to the program atom holding the working-set policy fn (model-migration P1, census R16): $policy_atom publishes it by one CAS from 0; rt-tier-policy! is the atom's $kwrite, pm_tick reads through $policy_now; RUN-SCOPED: vs-eve-host writes 0 when it adopts a slab (L14 unit 7, M3)"]
    ["PR_TIER_TICK_OFF"                 168    4     "cell"    "program_runtime.vs"  "LITERAL: L14 C9 the read rows' tick counter (atomic add): the policy runs one entry in 4,096; RUN-SCOPED: vs-eve-host writes 0 when it adopts a slab (L14 unit 7, M3)"]
    ["PR_TIER_BUSY_OFF"                 172    4     "cell"    "program_runtime.vs"  "LITERAL: L14 C9 1 while a policy run is in progress (CAS), so it never re-enters itself; RUN-SCOPED: vs-eve-host writes 0 when it adopts a slab (L14 unit 7, M3)"]
    ["REGION_FL_OFF"                    176    4     "cell"    "alloc.vs"            "L14 unit 7 the region free list's region base: 0 none, 1 being made, else the region (alloc.vs _rfl_root; evicted regions reused under retire.vs's epoch gate). Read by its number outside the kernel: src/vs/core.vs prog-h-vd-run, prog-h-ld-sum"]
    ["SHA_TABLE_ROOT_OFF"               180    4     "cell"    "eve.vs"              "P8 (eve/doc/network-atoms) the SHA table's region base: 0 none, 1 being initialized, else the region (sha-256 -> the block adopted under it; eve_block_adopt / eve_block_lookup / _st_resolve)"]
    ["LOW_TOP_OFF"                      188    4     "cell"    "alloc.vs"            "THE LOW REGIONS' top T (alloc.vs claim_low): regions 1 .. T-1 are free for bookkeeping, below the data in region 16; the bake writes 16 (bake.vs data-segments); 0 = this slab gives none out (a standalone kernel, a slab an older pair saved). The count belongs to the slab, not to a run"]
    ;; EVE_ZERO_EXTCID_OFF (196, 256 B) is defined in eve.vs, has no use and no row: a dead global (its name is not
    ;; a header-cell suffix, so the gate's dead-global rule does not see it). eve.vs is L14's; it deletes it.
    ["EVE_REGISTRY_ATOM_OFF"            192    4     "cell"    "eve.vs"              "registry atom slot"]
    ["INTERN_REV_DIR_HDR_OFF"           256    4     "cell"    "eve_constants.vs"    "EXTERNAL: src/vs/eve_constants.vs TOP table of the reverse-intern page table (read by runtime.vs runtime_unintern)"]
    ["DTREG_HDR_OFF"                    260    4     "cell"    "eve_constants.vs"    "EXTERNAL: src/vs/eve_constants.vs deftype registry root (no kernel .vs access today)"]
    ["VARS_ROOT_OFF"                    264    4     "cell"    "vars.vs"             "LITERAL: U2.1b the var registry: a SET-ONCE handle (0 none, 1 being made) to the registry ATOM (program katom) whose value is [map key->Var, head Var]; vars.vs alone reads and writes it"]
    ["VARS_VER_OFF"                     268    4     "retired" "-"                   "deleted by G1 V02 (D6-33): was the registry's version, bumped after every won intern; the identity cache's entries name Vars (a name's Var never changes), so the version tag could never fire and is deleted with this cell"]
    ["VARS_CACHE_OFF"                   272    4     "cell"    "vars.vs"             "LITERAL: L20 the identity cache (the scope's EH2): the cache ATOM's handle, set once (G1 V02, the tbl_atom shape): 0 none, else an atom whose value is the entry block, 512 x 16-B entries [name][Var][pad]: vr-cached / vr-get / vr-find-root"]
    ["HSC_C15_CELL"                     452    4     "cell"    "hamt.vs"             "current class-15 coalescing page"]
    ["PR_SYM_META_TBL_OFF"              456    4     "cell"    "program_runtime.vs"  "LITERAL: set-once handle (S3) to the tally atom holding the reader symbol meta table root (model-migration P1, census R17): $tbl_atom publishes it by one CAS from 0; $tbl_put swaps, $tbl_get pins and scans, mkra2 clears by swapping the atom to an empty root"]
    ["PR_FORM_META_TBL_OFF"             460    4     "cell"    "program_runtime.vs"  "LITERAL: set-once handle (S3) to the tally atom holding the reader FORM meta table root (model-migration P1, census R17): $tbl_atom publishes it by one CAS from 0; $tbl_put swaps, $tbl_get pins and scans (persists)"]
    ["RETIRE_EPOCH_OFF"                 464    4     "cell"    "retire.vs"           "current epoch"]
    ["RETIRE_LAST_SWEPT_OFF"            468    4     "cell"    "retire.vs"           "sweep floor"]
    ["RETIRE_RING_BASE_OFF"             472    4     "cell"    "retire.vs"           "readers ring region"]
    ["AES_SBOX_BASE_OFF"                476    4     "cell"    "aes.vs"              "claimed sbox region pointer"]
    ["KS_ENABLED_OFF"                   480    4     "cell"    "ks.vs"               "keystream enabled flag"]
    ["KS_RK_BASE_OFF"                   484    4     "cell"    "ks.vs"               "claimed round-key region pointer"]
    ["KS_CACHE_BASE_OFF"                488    4     "cell"    "ks.vs"               "claimed cache region pointer"]
    ["SS_REG_SLOT"                      492    4     "cell"    "sstruct.vs"          "the shape registry's ATOM: a set-once handle (scope S3; 0 none), published by one CAS from 0; the signature HAMT is its value, every registration a swap (model-migration P1, census R22; tally.vs THE REGISTRY ATOM). Was collided by RT_RETIRED_BASE_OFF"]
    ["KI_SLOT"                          496    4     "cell"    "kmap.vs"             "the kmap key-ref registry's ATOM: a set-once handle (scope S3; 0 none), published by one CAS from 0; the sha HAMT is its value, every registration a swap (model-migration P1, census R21; tally.vs THE REGISTRY ATOM)"]
    ["PR_SELF_SLOT_CTR_OFF"             500    4     "retired" "-"                   "the ass self-slot counter lived here as a plain ++ on a header cell until census R18 (model-migration P1) moved it into the tally atom at PR_SELF_SLOT_ATOM (580); no writer remains"]
    ["PR_AUX_TABLE_OFF"                 504    4     "cell"    "program_runtime.vs"  "LITERAL: the ANODE aux side table's ATOM: a set-once handle (scope S3; 0 none), published by one CAS from 0; the HAMT keyed by ANODE offset is its value, every file a swap (aux_put/aux_get; model-migration P1, census R19). Was RT_RETIRED_BASE_OFF's second cell"]
    ["PR_ROSTER_OFF"                    508    4     "cell"    "program_runtime.vs"  "LITERAL: core-name roster [n][pad][off x n], baked at cut; was RT_RETIRED_N_OFF's second cell"]
    ["ENC_ROOT_OFF"                     512    4     "cell"    "enc.vs"              "L14 C7 the key ring's root region base: 0 none, 1 being claimed, else the region (enc.vs enc_root); the ENCR record lives at base+64"]
    ["PS_WORKSPACE_LOCK"                516    4     "lock"    "poseidon2.vs"        "poseidon workspace spinlock; RUN-SCOPED: a lock word belongs to the run that holds it (model-migration D1)"]
    ["CRYPTO_STAGE_OFF"                 520    4     "cell"    "alloc.vs"            "the rt-crypto rows' raw staging region base: 0 unclaimed, else the claimed region (alloc.vs crypto_stage)"]
    ["CRYPTO_STAGE_LOCK"                524    4     "lock"    "alloc.vs"            "spinlock serializing the shared crypto staging region (alloc.vs crypto_stage / crypto_stage_release); RUN-SCOPED: a lock word belongs to the run that holds it (model-migration D1)"]
    ["KS_DATA_KEYED_OFF"                528    4     "cell"    "ks.vs"               "boot's enc-policy! sets 1 before ks_enable when the key-ring record already existed (the slab's class-(d) data is already ciphertext under the record's GAK: skip ks_enable's in-place migration); ks_enable consumes and clears it"]
    ["PR_KW_INTERN_ATOM"                532    4     "cell"    "program_runtime.vs"  "LITERAL: the keyword / char / var / namespace intern table's ATOM: a set-once handle (scope S3; 0 none), published by one CAS from 0 ($itab_atom); the text-keyed HAMT is its value, every insert a swap ($tab_intern) — model-migration P1, census R23 + V13 (it replaced the open-addressing table at the box table's +32788, written in place under that word's bit-0 lock)"]
    ["PR_STD_OUT_SEAT"                  536    4     "cell"    "program_runtime.vs"  "LITERAL: System/out's standard stream, a set-once seat (scope S3; one CAS from 0, f1332) — the box table's +32836 until model-migration P6, census V12"]
    ["PR_STD_ERR_SEAT"                  540    4     "cell"    "program_runtime.vs"  "LITERAL: System/err's standard stream, a set-once seat (scope S3; one CAS from 0, f1332) — the box table's +32840 until model-migration P6, census V12"]
    ["PR_STD_IN_SEAT"                   544    4     "cell"    "program_runtime.vs"  "LITERAL: System/in's standard stream, a set-once seat (scope S3; one CAS from 0, f1332) — the box table's +32848 until model-migration P6, census V12"]
    ["STRING_INTERN_ROOT"               548    4     "cell"    "string.vs"           "the string intern table's ATOM: a set-once handle (scope S3; 0 none), published by one CAS from 0; the table is its value, every insert a swap (model-migration P1, census R20; tally.vs THE REGISTRY ATOM)"]
    ["SHA_WORKSPACE_LOCK"               552    4     "lock"    "sha256.vs"           "sha workspace spinlock; RUN-SCOPED: a lock word belongs to the run that holds it (model-migration D1)"]
    ["PR_NUM_INTERN_ATOM"               556    4     "cell"    "program_runtime.vs"  "LITERAL: the number intern table's ATOM: a set-once handle (scope S3; 0 none), published by one CAS from 0 ($nintern_atom); the canonical-bytes HAMT is its value, every insert a swap ($nintern) — model-migration P1, census R24 (it replaced the root word at the box table's +32804, CAS-published there in place; the cell was STRING_INTERN_READY's, retired by R20)"]
    ["SIDE_TABLE_ATOM"                  560    4     "cell"    "tally.vs"            "the class-15 side table's atom: a set-once handle (D11) to a tally atom whose value is a persistent HAMT from a class-15 block's offset (4 LE bytes, xxh3_128) to its side-row value; 0 = no table yet (the cell was STRING_INTERN_LOCK, retired by P1 R20)"]
    ["KI_READY"                         564    4     "retired" "-"                   "deleted by model-migration P1 R21 (the kmap registry became an atom: its set-once handle at 496 needs no init flag); its cell is free"]
    ["KI_LOCK"                          568    4     "retired" "-"                   "deleted by model-migration P1 R21 (a registration is a swap of the registry's atom: no lock); its cell is free"]
    ["SS_READY"                         572    4     "retired" "-"                   "deleted by model-migration P1 R22 (the shape registry became an atom: its set-once handle at 492 needs no init flag); its cell is free"]
    ["SS_LOCK"                          576    4     "retired" "-"                   "deleted by model-migration P1 R22 (a registration is a swap of the registry's atom: no lock; one swap wins per signature, P0-13); its cell is free"]
    ["VARS_LOCK"                        580    4     "retired" "-"                   "deleted by U2.1b (the var registry became an atom of Vars: an intern is a swap, a root write a CAS on the Var; no lock)"]
    ["PR_SELF_SLOT_ATOM"                580    4     "cell"    "program_runtime.vs"  "LITERAL: set-once handle (S3) to the tally atom holding the ass self-slot count, boxed (model-migration P1, census R18): $ass_atom publishes it by one CAS from 0; $ass is a swap on it. The cell was VARS_LOCK, retired by U2.1b"]
    ["HSC_LOCK"                         584    4     "lock"    "alloc.vs"            "class-15 serializing spinlock; the one implementation is alloc.vs alloc_c15_lock/unlock (moved from hamt.vs / program_runtime.vs by L03 C23); RUN-SCOPED: a lock word belongs to the run that holds it (model-migration D1)"]
    ["PR_OUT_NAME"                      588    4     "cell"    "program_runtime.vs"  "LITERAL: *out*'s interned name, a set-once cell (scope S3; one CAS from 0, $out_cur: every racer interns the same leaf) — the box table's +32824 until model-migration P6, census V12"]
    ["PAGE_CID_SALT_OFF"                592    32    "scratch" "alloc.vs"            "host-provisioned boot salt (592..623)"]
    ["RECUR_PENDING_FLAG_OFF"           624    4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was ir.vs's cell, recur pending flag"]
    ["ERROR_PENDING_OFF"                628    4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was ir.vs's cell, error pending flag"]
    ["READER_FN_SUGAR_SAW_PCT_OFF"      636    4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was reader.vs's cell, fn-sugar pct flag (L02: was 2404, collided with GENSYM_COUNTER_OFF)"]
    ["IR_INTERN_ROOT"                   640    4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was ir.vs's cell, intern HAMT root (the C2 clobber victim)"]
    ["ERROR_RESULT_OFF"                 644    16    "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was ir.vs's cell, error result slot: a 16 B reservation (644..660), ir.vs writes a 9-byte TAG_ERROR there"]
    ;; CORE_HAMT_OUT_VLEN (core.vs, 660) has no row: core_get_publish stores it with `:memory scratch` — core.vs's second
    ;; memory (it imports env/scratch), never the slab — so slab cell 660..663 is free (model-migration D8; R11).
    ["RT_RETIRED_BASE_OFF"              664    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (the retired list's region base; THE TALLY reclaims): its cell is free"]
    ["VARS_ROW_NEXT_OFF"                664    4     "cell"    "vars.vs"             "LITERAL: model-migration U2.1 THE ROW WORD: the next funcref-table row a load takes (vr-row-alloc's CAS; 0 written with the registry's first block); the cell RT_RETIRED_BASE_OFF freed"]
    ["RT_RETIRED_N_OFF"                 668    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (the retired list's count and lock; THE TALLY reclaims): its cell is free"]
    ["RT_CNT_RETIRED_OFF"               672    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (a retired-list counter; THE TALLY reclaims): its cell is free"]
    ["RT_CNT_FREED_NOW_OFF"             676    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (a retired-list counter; THE TALLY reclaims): its cell is free"]
    ["RT_CNT_SWEPT_OFF"                 680    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (a retired-list counter; THE TALLY reclaims): its cell is free"]
    ["RT_CNT_STALE_OFF"                 684    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (a retired-list counter; THE TALLY reclaims): its cell is free"]
    ["RT_CNT_OVERFLOW_OFF"              688    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (a retired-list counter; THE TALLY reclaims): its cell is free"]
    ["RT_CNT_RING_SLOTS_OFF"            692    4     "cell"    "retire.vs"           "RESERVED: L04 retire counter (atomic add); L04 declares the global at this value"]
    ["RT_CNT_SWEEPS_OFF"                696    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (a retired-list counter; THE TALLY reclaims): its cell is free"]
    ["RT_CNT_MODE2_OFF"                 700    4     "cell"    "retire.vs"           "RESERVED: L04 retire counter (atomic add); L04 declares the global at this value"]
    ["RT_CNT_REFUSED_OFF"               704    4     "cell"    "retire.vs"           "RESERVED: L04 retire counter (atomic add); L04 declares the global at this value"]
    ["RT_CNT_UNITS_OFF"                 708    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (the unit counter; THE TALLY reclaims): its cell is free"]
    ["EVAL_SOURCE_END_SLOT"             712    4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was repl.vs's cell, eval end slot"]
    ["RT_CNT_UNIT_RECLAIMED_OFF"        716    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (a unit-scan counter; THE TALLY reclaims): its cell is free"]
    ["RT_CNT_UNIT_VISITS_OFF"           720    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (a unit-scan counter; THE TALLY reclaims): its cell is free"]
    ["RT_UNIT_BIRTH_BASE_OFF"           724    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (the birth journal's base; THE TALLY reclaims): its cell is free"]
    ["RT_UNIT_ROOTS_BASE_OFF"           728    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (the roots journal's base; THE TALLY reclaims): its cell is free"]
    ["RT_DQ_HEAD_OFF"                   732    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (the deferred queue's head; THE TALLY reclaims): its cell is free"]
    ["RT_DQ_TAIL_OFF"                   736    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (the deferred queue's tail; THE TALLY reclaims): its cell is free"]
    ["RT_DQ_N_OFF"                      740    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (the deferred queue's length and lock; THE TALLY reclaims): its cell is free"]
    ["RT_CNT_DQ_ENQ_OFF"                744    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (a deferred-queue counter; THE TALLY reclaims): its cell is free"]
    ["RT_CNT_DQ_DONE_OFF"               748    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (a deferred-queue counter; THE TALLY reclaims): its cell is free"]
    ["RT_CNT_DQ_DROP_OFF"               752    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (a deferred-queue counter; THE TALLY reclaims): its cell is free"]
    ["RT_CNT_DQ_STEPS_OFF"              756    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (a deferred-queue counter; THE TALLY reclaims): its cell is free"]
    ["RT_CNT_DQ_VISITS_OFF"             760    4     "retired" "-"                   "deleted by atom-domain Phase 3 Unit B (a deferred-queue counter; THE TALLY reclaims): its cell is free"]
    ["TALLY_ROOT_OFF"                   800    4     "retired" "-"                   "deleted by the descriptor-table spike (the tally root region: the count table's segments, the counted bitmaps' leaves — every count and flag is on its block's descriptor now, eve's 28-byte row): its cell is free"]
    ["TALLY_STATS_ARM_OFF"              800    4     "cell"    "tally.vs"            "1BRC Unit 1 T1 item 7 (bench/runs-2026-11-05/b1/PLANS.md Area 3; the cell TALLY_ROOT_OFF freed): THE STATS ARM — 0 (the default: a fresh slab's word) the observation-only counters HOLDS, DROPS, ZEROS, TAKEN, PUBLISHED, FORGOT, FLUSHES and tl_free_private's FREED are not counted; non-zero they are — set before the first stats read by a rig's tally_stats_arm 1, by vs-mesh under VS_MESH_TALLY_STATS=1 (a host store before _start), or by boot.vs's switch VS_TALLY_STATS=1 (set-only: any other value leaves the cell). UNHELD, OVF, UNKNOWN, LOSTFREE and the flush round's FREED are counted always. Read by a plain load on every hold and drop; written only by those three. Not run-scoped: a value an adopted slab carries over only turns counting on (observation, never a decision)"]
    ["TALLY_ZQ_BASE_OFF"                804    4     "cell"    "tally.vs"            "atom-domain impl (THE TALLY): the zero queue's claimed region base ([off][epoch] entries; 0 = unclaimed)"]
    ["TALLY_ZQ_N_OFF"                   808    4     "cell"    "tally.vs"            "atom-domain impl (THE TALLY): the zero queue's entry count (bits 0-30) and its lock (bit 31), the retired list's protocol"]
    ["TALLY_ZP_HEAD_OFF"                812    4     "cell"    "tally.vs"            "D59 (the retired TALLY_TAB_LOCK cell, reused as row 800's freed cell was by TALLY_STATS_ARM_OFF): the pending-zero stack's head chunk — one-word zero entries in the tally's chunk form; chains are spliced here by tally_thread_release and popped whole by tl_zp_drain (0 = none)"]
    ["TALLY_CNT_HOLDS_OFF"              816    4     "cell"    "tally.vs"            "atom-domain impl (THE TALLY): counter: increments (take-backs included)"]
    ["TALLY_CNT_DROPS_OFF"              820    4     "cell"    "tally.vs"            "atom-domain impl (THE TALLY): counter: decrements"]
    ["TALLY_CNT_ZEROS_OFF"              824    4     "cell"    "tally.vs"            "atom-domain impl (THE TALLY): counter: blocks queued at zero"]
    ["TALLY_CNT_TAKEN_OFF"              828    4     "cell"    "tally.vs"            "atom-domain impl (THE TALLY): counter: take-backs (0 -> 1 before the flush)"]
    ["TALLY_CNT_FREED_OFF"              832    4     "cell"    "tally.vs"            "atom-domain impl (THE TALLY): counter: blocks the flush freed"]
    ["TALLY_CNT_OVF_OFF"                836    4     "cell"    "tally.vs"            "atom-domain impl (THE TALLY): counter: refusals (table or queue full), each a counted leak"]
    ["TALLY_CNT_UNHELD_OFF"             840    4     "cell"    "tally.vs"            "atom-domain impl (THE TALLY): counter: a drop of a hold never taken, a hold of a freed block"]
    ["TALLY_CNT_LOSTFREE_OFF"           844    4     "cell"    "tally.vs"            "atom-domain impl (THE TALLY): counter: blocks a lost attempt's allocation log freed"]
    ["TALLY_CNT_UNKNOWN_OFF"            848    4     "cell"    "tally.vs"            "atom-domain impl (THE TALLY): counter: blocks of no known kind held as leaves"]
    ["TALLY_CNT_PUBLISHED_OFF"          852    4     "cell"    "tally.vs"            "atom-domain impl (THE TALLY): counter: blocks made counted"]
    ["TALLY_CNT_FORGOT_OFF"             856    4     "cell"    "tally.vs"            "atom-domain impl (THE TALLY): counter: counted blocks freed by another path (their count forgotten)"]
    ["TALLY_CNT_FLUSHES_OFF"            860    4     "cell"    "tally.vs"            "atom-domain impl (THE TALLY): counter: flush rounds"]
    ;; THE SWITCHES (1BRC Unit 1, bench/runs-2026-11-05/b1/PLANS.md; operator 2026-11-05: "try it both ways and let me
    ;; know the tradeoffs" — batched vs strict toss flush, and the EEK draw skipped while the keystream is off). Two
    ;; 64-B lines of their own, so a hot-path read of a mode cell never shares a line with a counter another thread's
    ;; atomic add is writing: 896..923 the counters (atomic add, the TALLY_CNT_* protocol), 960..975 the modes (written
    ;; by boot.vs enc-policy! before any worker exists, read-only after; 972 is THE SPIKE's U1_OFF mask). Every one of the
    ;; eleven is written by boot-init on every boot (the modes from the environ, defaults when unset; the counters 0), so
    ;; no run reads a value an image or an earlier run left. Read by a program through vs.core/rt-kstat-tally (kernel tally_knobs; vs.memstat/tally).
    ["TALLY_CNT_FLUSH_CALLS_OFF"        896    4     "cell"    "tally.vs"            "THE SWITCHES: counter: advancing flush calls (tally_flush: a scope's toss, r.cf, an explicit drain; tally_flush_gated is not counted)"]
    ["TALLY_CNT_FLUSH_EMPTY_OFF"        900    4     "cell"    "tally.vs"            "THE SWITCHES: counter: advancing flush calls that freed nothing"]
    ["EEK_CNT_ISSUE_OFF"                904    4     "cell"    "program_runtime.vs"  "LITERAL: THE SWITCHES: counter: eek_issue calls (one per won kcas / kwrite CAS), counted until a second thread exists (TALLY_MT_OFF)"]
    ["EEK_CNT_FILL_OFF"                 908    4     "cell"    "enc.vs"              "THE SWITCHES: counter: eek_pool_fill calls (a batch drawn: one host random_get each)"]
    ["EEK_CNT_RING_BUSY_OFF"            912    4     "cell"    "program_runtime.vs"  "LITERAL: THE SWITCHES: counter: eek_issue entries into the ring-wrap branch (the next slot ACTIVE or DRAINING: drained first)"]
    ["EEK_CNT_NOKEY_OFF"                916    4     "cell"    "program_runtime.vs"  "LITERAL: THE SWITCHES: counter: ring-wrap branch entries that returned with no key (the slot still live after the drain)"]
    ["EEK_CNT_SKIPPED_OFF"              920    4     "cell"    "program_runtime.vs"  "LITERAL: THE SWITCHES: counter: key draws skipped (EEK_MODE_OFF 1 with the keystream off; the epoch advance is never skipped), counted until a second thread exists (TALLY_MT_OFF)"]
    ["TALLY_MT_OFF"                     928    4     "cell"    "tally.vs"            "THE READ FLOOR's gate (tally.vs tl_floor_rel): 1 once another thread may read main's containers — raised by the SPAWNER before a task is published (program_runtime.vs rt-mesh-hold -> tally_mt_spawn, an atomic RMW on the spawn path), and also when a worker sets its thread id (alloc.vs alloc_set_current_thread_id, tid >= 2) or a non-main thread opens a unit (tally_unit_enter). While 0, main's release skips the handshake's CAS on TALLY_UNITS_OFF (one plain atomic load). Never written by boot (a fresh slab's word is 0; an adopted slab's 1 only costs the CAS)"]
    ["TALLY_UNITS_OFF"                  924    4     "cell"    "tally.vs"            "THE READ FLOOR's gate (tally.vs tl_floor_rel): the units open on every thread — tally_unit_enter / tally_unit_leave, atomic add / sub, from program_runtime.vs rt-unit-begin / rt-unit-end. The run's main thread releases to its own floor only while it reads its own count (an atomic RMW, after the slot's write). Never written by boot (a fresh slab's word is 0; a run killed with units open, or an adopted slab, leaves it above 0: the run keeps, conservative — K2 review B1's ordering cannot clear a worker's count)"]
    ["TALLY_FLUSH_MODE_OFF"             960    4     "cell"    "tally.vs"            "THE SWITCHES: the toss flush's mode: 0 strict (VS_TALLY_FLUSH set to anything but batched: the unit's toss, queue pressure, or a toss that queued a zero) · 1 batched (boot's default since 2026-11-13: the unit's toss or TALLY_FLUSH_T_OFF further zeros)"]
    ["TALLY_FLUSH_T_OFF"                964    4     "cell"    "tally.vs"            "THE SWITCHES: the batched mode's T, further zeros before a flush (VS_TALLY_FLUSH_T=<1..65535>; default 1024); read only in mode 1"]
    ["EEK_MODE_OFF"                     968    4     "cell"    "program_runtime.vs"  "LITERAL: THE SWITCHES: the EEK draw's mode: 0 draw as before (VS_EEK set to anything but skip-when-ks-off) · 1 skip the key draw and the pool fill while the keystream is off (the default since the W2b landing, 2026-11-13: VS_EEK unset or skip-when-ks-off; boot.vs THE SWITCHES); the epoch advance and the ring drain are never skipped"]
    ["U1_OFF"                           972    4     "cell"    "tally.vs"            "THE SPIKE (1BRC Unit 1 leave-one-out, operator 2026-11-05: spike out that plan, then measure each piece): a bitmask of the Unit 1 items switched OFF for the run — lazy 1 · flushgate 2 · handover 4 · logstage 8 · derive 16; a set bit runs that item's pre-Unit-1 behaviour (22f1b1c132^), a clear bit Unit 1's. Written by boot.vs enc-policy! on every boot (0, every item ON, then VS_U1_OFF=<comma-separated item names>: exact names, unknown ignored) before the first top-level form and before any worker; read-only after, so no item changes mode while values made under the other mode are live. Read by a plain load on the mode line (960..975, never written during a run): tally.vs (and the kernel module's other bodies) through (wasm/global-get U1_OFF), a global-free module (program_runtime.vs, runtime.vs) by literal 972. Reported by tally_knobs word 10 (vs.memstat/tally :u1-off)"]
    ["COMPILE_DEFN_ROOT"                2080   4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's cell, defn HAMT root"]
    ["COMPILE_DEFN_HASH"                2088   32    "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's scratch, xxh3_128 buffer"]
    ["COMPILE_DEFN_GET_OUT"             2120   8     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's cell, hm_get out-param"]
    ["COMPILE_DEFN_VAL"                 2128   8     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's cell, fn_block-i32 + added flag"]
    ["COMPILE_LOOP_FRAME_BASE"          2140   128   "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's scratch, 16x8B loop frames (2140..2268)"]
    ["COMPILE_LOOP_FRAME_PTR"           2268   4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's cell, loop-frame stack ptr"]
    ["COMPILE_DEFMACRO_ROOT"            2272   4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's cell, defmacro HAMT root"]
    ["COMPILE_DEFMACRO_HASH"            2280   32    "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's scratch, xxh3_128 buffer"]
    ["COMPILE_DEFMACRO_GET_OUT"         2312   8     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's cell, hm_get out-param"]
    ["COMPILE_DEFMACRO_VAL"             2320   8     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's cell, fn_block-i32 + added flag"]
    ["COMPILE_DEFS_ROOT"                2328   4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's cell, defs HAMT root"]
    ["COMPILE_DEFS_HASH"                2336   32    "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's scratch, xxh3_128 buffer"]
    ["COMPILE_DEFS_GET_OUT"             2368   8     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's cell, hm_get out-param"]
    ["COMPILE_DEFS_VAL"                 2376   16    "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's scratch, 16B scratch + added-flag@+12 (2376..2392)"]
    ["CURRENT_CAPTURES_OFF"             2400   4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was ir.vs's cell, current captures ptr"]
    ["GENSYM_COUNTER_OFF"               2404   4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was ir.vs's cell, gensym counter (was collided by READER_FN_SUGAR_SAW_PCT_OFF)"]
    ["SYNTAX_QUOTE_SUBST_OFF"           2408   4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was ir.vs's cell, syntax-quote subst slot"]
    ["ATOM_SEQ_OFF"                     2412   4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was ir.vs's cell, atom sequence"]
    ["COMPILE_NS_ROOT"                  2416   4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's cell, ns HAMT root"]
    ["COMPILE_NS_HASH"                  2420   32    "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's scratch, xxh3_128 buffer"]
    ["COMPILE_NS_GET_OUT"               2452   8     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's cell, hm_get out-param"]
    ["COMPILE_NS_VAL"                   2460   8     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's cell, fn_block-i32 + added flag"]
    ["COMPILE_CURRENT_NS"               2480   4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's cell, current ns ptr"]
    ["COMPILE_FN_FRAME_BASE"            2500   320   "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's scratch, 8x40B fn frames (2500..2820)"]
    ["COMPILE_FN_FRAME_PTR"             2820   4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's cell, fn-frame stack ptr"]
    ["COMPILE_DT_TYPE_CID_BUF"          3000   16    "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's scratch, type CID bytes"]
    ["COMPILE_DT_USER_CID_BUF"          3016   16    "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's scratch, user CID bytes"]
    ["SHA_W_BASE"                       4096   256   "scratch" "sha256.vs"           "RESERVED: sha256.vs (L17) — no longer written: the message schedule is sixteen locals of sha_compress; the band stays reserved so the header layout does not move (sha256.vs header)"]
    ["SHA_PAD_BASE"                     4352   108   "scratch" "sha256.vs"           "one-shot streaming state"]
    ["SHA_K_BASE"                       4608   256   "scratch" "sha256.vs"           "64x i32 round constants"]
    ["SHA_K_INIT_FLAG"                  4864   4     "cell"    "sha256.vs"           "K init flag"]
    ["EVE_CANONICAL_SCRATCH"            6144   1024  "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's scratch, canonical bytes scratch"]
    ["EVE_SHA_OUT_OFF"                  7168   32    "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's scratch, sha256 output"]
    ["EVE_NAME_HASH_SCRATCH"            7200   16    "scratch" "eve.vs"              "name hash (est.)"]
    ["EVE_VAL_SCRATCH"                  7216   4     "cell"    "eve.vs"              "value scratch word"]
    ["EVE_ADDED_FLAG"                   7220   4     "cell"    "eve.vs"              "added flag"]
    ["EVE_META_TYPE_CID_BYTES"          7224   16    "scratch" "eve.vs"              "2x i64 type CID"]
    ["EVE_BOOT_NAME_BUF"                7240   32    "scratch" "eve.vs"              "boot name (7240..7272)"]
    ["EVE_REG_EXTCID_BUF"               7272   64    "scratch" "eve.vs"              "the registry atom's slot (EXTCID_CORE)"]
    ["EVE_HMGET_OUT_SCRATCH"            7528   8     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's scratch, hmget out (7528..7536)"]
    ["EVE_REG_NEW_EXTCID_BUF"           7536   64    "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's scratch, the registry atom's new slot (EXTCID_CORE)"]
    ["EVE_VERIFY_FAIL_KIND"             7792   4     "cell"    "eve.vs"              "verify fail kind"]
    ["EVE_VERIFY_NAME_BUF"              7796   68    "scratch" "eve.vs"              "verify name (7796..7864)"]
    ["EVE_VERIFY_VAL_BUF"               7864   64    "scratch" "eve.vs"              "verify value (est.)"]
    ["COMPILE_DT_FIELDS_BUF"            7928   2048  "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's scratch, per-field canonical bytes"]
    ["NO_PAGE_OFF"                      8192  256   "cell"    "alloc.vs"            "THE REGIONS THAT HOLD NO PAGE: one bit a region slot (0..2046), set by claim_regions, claim_low and region_foreign_mark before the run's first byte; asked by every walk over regions by index (alloc.vs region_head) and by region_in_foreign_run. Read by its number outside the kernel: src/vs/core.vs prog-h-vd-run, prog-h-ld-sum"]
    ["WINDOW_OFF"                       8448  256   "cell"    "alloc.vs"            "the regions of a foreign run among them, one bit a slot (region_foreign_mark): what the mmap atomics are held to (region_window_p). Read by its number outside the kernel: src/vs/core.vs prog-h-vd-run, prog-h-ld-sum"]
    ["NO_PAGE_ANY_OFF"                  8704  4     "cell"    "alloc.vs"            "0 until the first run in NO_PAGE_OFF that a value, a program's bytes or a window lies in; then 1 (region_in_foreign_run's first question; program_runtime.vs $vnth_fast and $slot_fast load it by its literal). Read by its number outside the kernel: src/vs/core.vs prog-h-vd-run, prog-h-ld-sum"]
    ["XXH_SECRET_BASE"                  13312  192   "scratch" "xxhash.vs"           "xxhash3 secret (13312..13504)"]
    ["XXH_INIT_FLAG"                    13592  4     "cell"    "xxhash.vs"           "secret init-once CAS flag"]
    ["EVE_FIELD_HAMT_ROOT"              14000  4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's cell, field intern HAMT root (was collided by COMPILE_NS_QUALIFY_BUF)"]
    ["EVE_FIELD_KEY_BUF"                14008  64    "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's scratch, key bytes (KEY_NAME_LIMIT 64)"]
    ["EVE_FIELD_HASH_BUF"               14088  16    "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's scratch, 128-bit hash (14088..14104)"]
    ["EVE_FIELD_GET_OUT"                14104  4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's cell, get out-param"]
    ["EVE_FIELD_VAL_BUF"                14112  4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's cell, value word"]
    ["COMPILE_NS_QUALIFY_BUF"           14116  256   "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's scratch, ns-qualified key scratch (L02: was 14000, collided with EVE_FIELD_HAMT_ROOT)"]
    ["IR_INTERN_STAGE"                  15656  64    "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was ir.vs's scratch, intern stage (15656..15720)"]
    ["IR_INTERN_HASH"                   15720  16    "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was ir.vs's scratch, 128-bit hash (15720..15736)"]
    ["IR_INTERN_GET_OUT"                15736  4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was ir.vs's cell, get out-param"]
    ["IR_INTERN_VAL"                    15744  4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was ir.vs's cell, value word"]
    ["IR_INTERN_ADDED"                  15748  4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was ir.vs's cell, added flag"]
    ["EVE_METHOD_NAME_REG_ROOT"         15792  4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's cell, method name registry root"]
    ["EVE_PROTOCOL_REG_ROOT"            15796  4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's cell, protocol registry root"]
    ["EVE_METHOD_CACHE_ROOT"            15800  4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's cell, method cache root"]
    ["EVE_METHOD_CACHE_HITS"            15804  4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's cell, cache hits counter"]
    ["EVE_METHOD_CACHE_MISSES"          15808  4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's cell, cache misses counter"]
    ["EVE_METHOD_KEY_BUF"               15812  80    "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's scratch, key bytes (15812..15892)"]
    ["EVE_METHOD_HASH_BUF"              15892  16    "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's scratch, 128-bit hash (15892..15908)"]
    ["EVE_METHOD_GET_OUT"               15908  4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's cell, get out-param"]
    ["EVE_METHOD_VAL_BUF"               15916  4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's cell, value word"]
    ["EVE_USER_CID_REG_ROOT"            15920  4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was eve.vs's cell, user CID registry root"]
    ["EVAL_SOURCE_ENV_SLOT"             16384  2304  "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was repl.vs's scratch, 256 x 9B env slots (16384..18688)"]
    ["CORE_KEY_STAGE"                   20480  512   "scratch" "core.vs"             "key staging"]
    ["CORE_VAL_STAGE"                   20992  512   "scratch" "core.vs"             "value staging"]
    ["CORE_HASH_STAGE"                  21504  16    "scratch" "core.vs"             "128-bit hash"]
    ["CORE_OUT_STAGE"                   21520  8     "scratch" "core.vs"             "out staging"]
    ["CORE_FLAG_STAGE"                  21528  8     "scratch" "core.vs"             "flag staging"]
    ["CORE_VEC_OUT"                     21792  64    "scratch" "core.vs"             "vec out staging (one slot, EXTCID_CORE)"]
    ["CORE_FIRST_STAGE"                 22048  512   "scratch" "core.vs"             "4B vlen + up to 508B value"]
    ["CONST_P"                          25600  32    "scratch" "field_bn254.vs"      "8 limbs (P)"]
    ["CONST_R2"                         25632  32    "scratch" "field_bn254.vs"      "8 limbs (R^2 mod P)"]
    ["CONST_ONE"                        25664  32    "scratch" "field_bn254.vs"      "8 limbs (1)"]
    ["CONST_N32"                        25696  4     "cell"    "field_bn254.vs"      "1 limb (-P^-1 mod 2^32)"]
    ["CRYPTO_CONSTS_STATE"              25700  4     "cell"    "field_bn254.vs"      "init state word"]
    ["T_OFF"                            25728  40    "scratch" "field_bn254.vs"      "10 limbs CIOS acc"]
    ["MONT_AM"                          25768  32    "scratch" "field_bn254.vs"      "8 limbs"]
    ["MONT_BM"                          25800  32    "scratch" "field_bn254.vs"      "8 limbs"]
    ["MONT_X"                           25832  32    "scratch" "field_bn254.vs"      "8 limbs"]
    ["MONT_Y"                           25864  32    "scratch" "field_bn254.vs"      "8 limbs"]
    ["MONT_Z"                           25896  32    "scratch" "field_bn254.vs"      "8 limbs"]
    ["PS_RC_FIRST"                      26624  384   "scratch" "poseidon2.vs"        "12 elems"]
    ["PS_RC_PART"                       27008  1792  "scratch" "poseidon2.vs"        "56 elems"]
    ["PS_RC_SECOND"                     28800  384   "scratch" "poseidon2.vs"        "12 elems"]
    ["PS_S"                             29184  96    "scratch" "poseidon2.vs"        "state[3]"]
    ["PS_SUM"                           29280  32    "scratch" "poseidon2.vs"        "linear-layer sum"]
    ["PS_TMP"                           29312  32    "scratch" "poseidon2.vs"        "2*S2 scratch"]
    ["PS_SB0"                           29344  32    "scratch" "poseidon2.vs"        "sbox temp (in^2)"]
    ["PS_SB1"                           29376  32    "scratch" "poseidon2.vs"        "sbox temp (in^4)"]
    ["PS_HASH_IN"                       29408  96    "scratch" "poseidon2.vs"        "hash input [a,b,0]"]
    ["PS2_STATE"                        29504  32    "scratch" "poseidon2.vs"        "stringToField sponge"]
    ["PS2_CHUNK"                        29536  32    "scratch" "poseidon2.vs"        "31-byte chunk field"]
    ["PS2_LEN"                          29568  32    "scratch" "poseidon2.vs"        "length-binding field"]
    ["PS2_KF"                           29600  32    "scratch" "poseidon2.vs"        "stringToField(key)"]
    ["PS2_VF"                           29632  32    "scratch" "poseidon2.vs"        "stringToField(val)"]
    ["PS2_COMMIT"                       29664  32    "scratch" "poseidon2.vs"        "kvCommit"]
    ["PS2_KVH"                          29696  32    "scratch" "poseidon2.vs"        "kvHashField"]
    ["PS2_ACC"                          29728  32    "scratch" "poseidon2.vs"        "pos_hash_n accumulator"]
    ["PS2_DS"                           29760  32    "scratch" "poseidon2.vs"        "pos_digest384 state S"]
    ["PS2_DW"                           29792  32    "scratch" "poseidon2.vs"        "pos_digest384 work field"]
    ["KW3_ZH"                           30720  672   "scratch" "merkle.vs"           "21x32B zh"]
    ["KW3_ZH_READY"                     31392  4     "cell"    "merkle.vs"           "ready word"]
    ["COMPILE_SCOPE_BASE"               31396  3072  "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's scratch, 256x12B scopes (L02: was 18688..21760, which overlapped CORE_KEY_STAGE..; relocated)"]
    ["COMPILE_SCOPE_PTR"                34468  4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's cell, scope stack ptr"]
    ["COMPILE_NEXT_SLOT"                34472  4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's cell, next slot counter"]
    ["KERNEL_LOCK_OFF"                  34476  4     "retired" "-"                   "deleted by model-migration P0 (the kernel interpreter retired, lane claude/mm-p0-interp-retire): was compile.vs's lock, the interpreter's spinlock"]
    ["SEAL_EMERG_BASE"                  34480  4     "retired" "-"                   "deleted by model-migration V06 (Act 5 G1): the emergency seal area is each thread's seal reserve in its EH1 region (alloc.vs eh1_seal_reserve, eve.vs _seal_emerg_m), not a slab-wide block published here"]
    ["SEAL_EMERG_MLOCK"                 34484  4     "retired" "-"                   "deleted by model-migration V06: a per-thread reserve's partition takes no lock (eve.vs ThreadUnsafe_EVE_SEAL_EMERG_M)"]
    ["SEAL_EMERG_TLOCK"                 34488  4     "retired" "-"                   "deleted by model-migration V06: a per-thread reserve's partition takes no lock (eve.vs ThreadUnsafe_EVE_SEAL_EMERG_T)"]
    ["W7DBG_EN"                         53312  4     "cell"    "alloc.vs"            "debug flag"]
    ["W7DBG_SEQ"                        53316  4     "cell"    "alloc.vs"            "event counter"]
    ["WIN_CLOCK_OFF"                    53320  8     "cell"    "alloc.vs"            "i64 write-window clock (53320..53328; i64 atomics in vars.vs/program_runtime.vs)"]
    ["W7DBG_REC0"                       53328  12144 "scratch" "alloc.vs"            "759x16B ring (53328..65472)"]
    ["WIN_OPEN_OFF"                     65472  4     "cell"    "program_runtime.vs"  "LITERAL: the write windows open on every thread (i32 atomics, rt-win-open / rt-win-close); 0: a store leaves WIN_CLOCK_OFF alone. VS_U1_OFF=wingate starts it at 1 (boot.vs): every store advances the clock, as before 2026-12-22"]
    ["PR_LIT_DEFNAME_OFF"               65492  4     "cell"    "program_runtime.vs"  "LITERAL: cached string leaf '_defName' (lit_defname)"]
    ["PR_LIT_STRUCTPATH_US_OFF"         65496  4     "cell"    "program_runtime.vs"  "LITERAL: cached string leaf '_structPath'"]
    ["PR_LIT_ALLOWUNRESOLVED_OFF"       65500  4     "cell"    "program_runtime.vs"  "LITERAL: cached string leaf 'allowUnresolved'"]
    ["PR_LIT_NAME_OFF"                  65504  4     "cell"    "program_runtime.vs"  "LITERAL: cached string leaf 'name'"]
    ["SYMTAB_ROOT_OFF"                  65508  4     "cell"    "boot.vs"             "LITERAL: the running module's symbol table root (a cut images it; vars.vs reads it)"]
    ["PR_LIT_LOC_OFF"                   65512  4     "cell"    "program_runtime.vs"  "LITERAL: cached string leaf 'loc'"]
    ["PR_LIT_STRUCTPATH_OFF"            65516  4     "cell"    "program_runtime.vs"  "LITERAL: cached string leaf 'structPath'"]
    ["PR_LIT_DEFNAME2_OFF"              65524  4     "cell"    "program_runtime.vs"  "LITERAL: cached string leaf 'defName'"]
    ["PR_LIT_DOC_OFF"                   65528  4     "cell"    "program_runtime.vs"  "LITERAL: cached string leaf 'doc'"]
    ["PR_BOX_CACHE_OFF"                 65532  4     "cell"    "program_runtime.vs"  "LITERAL: by-name box cache table pointer (bcache)"]
    ;; retired names (kind retired): defining or referencing one again fails the gate
    ["PR_LITERAL_CHAIN_OFF"             65520  4     "retired" "-"                   "deleted by model-migration D2-37 unit 1 (U4: the literal chain cell was vestigial for linked programs — THE LINK sends every k.vj but the conj-slab loop's to leg:k.vp, and that loop's r.t had zeroed it): its cell is free"]
    ["PAGE_CID_MINT_LOCK"               628    4     "retired" "-"                   "deleted by L02 (the mint no longer needs a lock): its cell is free"]
    ["PAGE_CID_SEED_OFF"                632    41    "retired" "-"                   "deleted by L02 (the 41 B seed scratch clobbered IR_INTERN_ROOT at 640)"]
    ["RT_RETIRED_CAP_OFF"               632    4     "retired" "-"                   "deleted by L02: never read (was 500, then 632)"]
    ["PAGE_CID_DIGEST_OFF"              673    32    "retired" "-"                   "deleted by L02 (the 32 B digest scratch)"]
    ["COMPILE_NS_ALIAS_ROOT"            2476   4     "retired" "-"                   "deleted by L02: dead (no use, no row)"]
    ["COMPILE_NS_REFER_ROOT"            2484   4     "retired" "-"                   "deleted by L02: dead (no use, no row)"]
    ["KW4B_EN"                          31424  4     "retired" "-"                   "deleted by L02: the retired host-seeded seal flag; sat inside COMPILE_SCOPE_BASE"]
    ["PR_BLOCK_TIER_OFF"                184    4     "retired" "-"                   "deleted by EM6: the block tier is gone (rt-block-tier!, pm_serve's tier ask); a network atom's reader decodes its value whole (vs.net.remote-atom over eve.net.codec): its cell is free"]
    ["EVE_DEFER_SEAL_OFF"               152    4     "retired" "-"                   "deleted by L14 round 3: the defer-seal flag is per thread (eve.vs ThreadUnsafe_EVE_DEFER_SEAL global, rt-defer-seal!), not a shared cell"]
])
