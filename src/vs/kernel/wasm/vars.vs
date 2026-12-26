(ns vs.kernel.wasm.vars
  "The wasm-DSL source of the kernel module `vars` (VS-DSL phase 2): `module-form`, forward-transpiled by
   vs.wasm.transpile and assembled by wabt, is byte-identical to the assembled vars.wat — the gate is
   `scripts/dsl-port-gate vars`. Converted from vars.wat by toolchain/wat-port-gen (vs.wasm.parse/wat->vs-raw,
   the faithful ingest) with the WAT's comments beside the forms they annotate; the module's own notes follow." {:vs/lang true})

;; vars.wat — the in-wasm var registry (resolves the h.V import in-module).
;;
;; Linked by the bake; `vr-get` RESOLVES vs1's h.V import
;; in-module (bake.vs: `h.V -> vars' vr-get`).
;;
;; Design, grounded in the binary census (53 h.V call sites, ALL
;; 53 name operands compile-time interned constants — zero from locals —
;; over 30 distinct names): a compiled read passes the interned-name OFFSET, so the
;; identity cache answers it by i32 identity, no byte compare. The names the
;; host resolver finds dynamically (over $ns/runtime/globalThis)
;; become REGISTERED values here, installed by the boot tier (boot.wat) or
;; built from the module's symbol table on first read:
;;   - the 8 vs.jit emitstate singletons (21 sites: j-loop-depth j-meter
;;     j-loop-stack j-tanth j-async-stack j-fnbound j-binop-table
;;     j-slab-fn-table — installed as value-defs by the module that
;;     owns them),
;;   - the 3 reader char-table defs (vs-digit-chars vs-hex-chars
;;     vs-terminator-chars),
;;   - the core fn values (conj/pop/assoc/... + __vs-* fallbacks, 18
;;     sites), as in-module fn values,
;;   - js/$ + js/V.* (4 sites) resolve at the loader edge with the interop legs.
;;
;; THE REGISTRY IS AN ATOM OF VARS (model-migration U2.1b, plan P1 / census V01; scope §6 P1 "the var registry gets a
;; Clojure-shaped design", §13.3 / §14.1 item 2 "reference types are wrappers with their own CAS words"). It was a
;; locked table patched in place (a spinlock at cell 580, rows [name, value, mark] rewritten under it, a regrow that
;; re-pointed the root); now:
;;   - THE REGISTRY ATOM. Slab-header cell 264 is a SET-ONCE handle (scope §1 S3) to a program-runtime ATOM block
;;     (program/katom; 0 none, 1 being made). The atom's value is an immutable 2-vector [map, head]: `map` a kernel HAMT
;;     key → Var (hamt.vs, content-keyed: a string key by its bytes, so a read by identity and a read by content find
;;     the same Var — vr-set's old $key_eq relation), `head` the Var interned last. The value changes ONLY when a new
;;     name is interned (rare): a new map by hm_assoc_off (path copy), a new 2-vector, and one swap (program/kcas —
;;     the runtime's own commit: hold new, drop old, the epoch advanced, THE TALLY reclaims the superseded path). A
;;     lost swap rebuilds from the fresh value; nothing is patched.
;;   - THE VAR. A wrapper block (20 B, class of size_to_class 20), made once per name and held for the run
;;     (tally_permanent: like Clojure, a name's Var never changes once interned):
;;       +0 'vvar' · +4 'VAR!' (two constant tags: the first 16 bytes — what a slot's reference image copies — never
;;       change) · +8 the key (a string leaf, or a non-string key's raw i32) · +12 prev (the Var interned before it, 0
;;       for the first: the intern order vr-get-tail walks) · +16 ATOM. Every word is set once, before the Var is
;;       published; none is ever rewritten (G1 Y7: +20, THE READ MARK's CAS word, is retired — below).
;;   - THE VAR'S ATOM (Act 1 G1 Y1, D1-2 item 2; the operator's ruling Q2 of 2026-10-31, D5-62: "Just ephemeral atoms,
;;     hanging off the runtime atom domain ... All mutations over those things are controlled by our singular atom/swap
;;     abstraction"). The root is the value of the Var's own ephemeral atom: a program-runtime ATOM block (program/katom,
;;     the block every `atom` is) minted over the first root when the Var is made, its handle at +16 SET ONCE before the
;;     Var is published and held for the run with the Var (tally_permanent). Every root write — def, alter-var-root, set!
;;     of a root, with-redefs, the bake's caches — is a swap / reset of that atom by the runtime's own commit
;;     (program/kcas: hold new, drop old, the epoch advanced; vr_store, vr-cas); alter-var-root's f runs INSIDE the swap
;;     (core.vs prog-h-var-swap!, over vr-cas: a lost swap re-runs f on the fresh root). A read derefs the atom (vr_aval:
;;     the atom's seqlock, narrowed to its value word). The ROOT CAS word this replaces (84b1f5b7ba, the withdrawn scope
;;     §14.1(2)) is retired: no write of a root bypasses the atom. Binding frames are not the root and never touch the
;;     atom (bnd.vs, thread-confined: D1-2 item 6). Every field is written before the Var is published (rule 12).
;;   - A READ DEREFS THE VAR'S ATOM (Act 1 G1 Y7, D1-2: "Reads deref the atom"), by kderef's protocol (program-runtime
;;     kderef; vs/docs/memory-model.md §THE TALLY: "a value handed out is kept by the scope it is handed out in"): the
;;     reader PINS, reads the atom's value, the open scope KEEPS it (tally_scope_keep: a hold; no scope open, the run's
;;     scope holds it once, RUN-KEPT) before the pin ends — so a write that replaces it at once queues a block the pin
;;     holds back from the flush, and the keep takes it back (vr_var_val). THE READ MARK this replaces (L04 C10: +20, the
;;     last value a read handed out, held until the Var's next hand-out displaced it, by a CAS on the Var block — census
;;     V01) is retired with its CAS word, as the atom's own escape mark was (memory-model.md, "Deleted with it from the
;;     kernel ... the escape mark"): a read writes nothing shared, and two readers of one value each keep their own.
;;   - A NON-STRING KEY (a fn value's cid, vt_val; an offset) is keyed in the map by the interned leaf "\0\0" + its 4
;;     little-endian bytes (vr_mkey): no name leads with two NULs (a symbol's one NUL separates its namespace; the meta
;;     side table's keys lead with byte 1, program-runtime $mtkey, so byte 1 would meet a 5-byte "\x01mt:" key), so it
;;     never meets a string key's bytes, and two equal raw keys share one leaf — the identity relation $key_eq gave them.
;;   - THE IDENTITY CACHE (L20, cell 272) stays as the read path IN FRONT of the atom: it is the scope's EH2
;;     (§5; the operator's D2-6 / D2-11: P1 with the identity cache kept as the EH2 read path). An entry names the
;;     VAR, not a value: a name's Var never changes, so an entry is never stale; the hit derefs the Var's atom live
;;     (pinned and kept, as every read). Cell 272 holds the cache's ATOM, set once (G1 V02, D6-33 Option A): the
;;     atom's value is the entry block. The version tag the entries once carried (cell 268, bumped after every won
;;     intern) is DELETED with its cell: entries name Vars, so no entry can go stale and the tag's gate could
;;     never fire. Never the only copy of anything (the map is), no pointer into it is stored anywhere, its only
;;     atomics are on its own entry words (EH2 rules 1, 4, 5).
;; A miss on vr-get THROWS the name ($gap) — the in-module image of the resolver's `wext get-var: unresolved` throw.
;;
;; Symbol-table vars (vs/docs/abi.md `var`): the BAKE's vars — the fn values and the
;; def literals — are vs-symtab rows, not boot-time installs. A read that misses the registry looks
;; its key's bytes up in the running module's table (root cell 65508) and, on a `var` row, builds the
;; value from the row and caches it here under the row's key, once. A cut has its table from the
;; first instruction; a generation from its `_start`'s install on; a linked program has none (a miss
;; stays a miss).
;;
;; Thread-safety: no lock. An intern is a swap of the registry atom (a racing intern of the same name loses its swap,
;; finds the winner's Var on the retry and writes through it); a root write is a swap of the Var's atom; a reader pins
;; (retire_begin_read) for its deref of the atom and its walk of the map, so a node a concurrent intern's commit drops
;; cannot be freed under it, keeps what it hands out in its own scope before it unpins, and reads the Var's words by
;; atomic load. No word of a Var is written after it is published.

(def module-form
  '(wasm/module (wasm/import env/memory :memory 1 32768 :shared)
                (wasm/import kernel/size_to_class [:i32])
                (wasm/import kernel/alloc_block [:i32])
                (wasm/import kernel/free_block_off [:i32])
                ;; THE TALLY (tally.vs; atom-domain impl Phase 3): a Var's atom holds its value (its commit holds it before it
                ;; is published); a lost intern RELEASES what it took (the form's scope keeps it first); a read is KEPT by the
                ;; reader's scope (tally_scope_keep, kderef's protocol); a Var and the registry atom live for the run
                ;; (tally_permanent)
                (wasm/import kernel/tally_hold [:i32])
                (wasm/import kernel/tally_drop [:i32])
                (wasm/import kernel/tally_atom_new [:i32])
                (wasm/import kernel/tally_atom_now [:i32])
                (wasm/import kernel/tally_release [:i32 :i32])
                (wasm/import kernel/tally_permanent [:i32])
                (wasm/import kernel/tally_scope_keep [:i32])
                (wasm/import kernel/tally_quiet_begin [])
                (wasm/import kernel/tally_quiet_end [])
                ;; THE PUBLISH REFUSAL (tally.vs, Act 5 Phase 1): a var's root is a published place — a TRANSIENT value traps
                (wasm/import kernel/tally_refuse_transient [:i32])
                ;; THE KEYSTREAM-DOMAIN ATOMICS (ks.vs): a Var's ATOM word and an atom's version word are atomic-accessed
                ;; words inside class-(d) page spans; ks_migrate XORs those spans at the encryption flip, so raw atomics
                ;; would read ciphertext as values. The ks_atomic ops translate the domain (raw when off or not class (d)).
                (wasm/import kernel/ks_atomic_load32 [:i32])
                (wasm/import kernel/ks_atomic_store32 [:i32 :i32] :- :none)
                ;; ... and the identity cache's entries (P0 D2, 2026-10-30): its block is class (d), written empty by
                ;; lowered stores (vr_cache_blk), so its i64 key word and i32 value word are read, claimed and published
                ;; through the i64 ops and the i32 ones above — raw, they read ciphertext and every entry missed
                (wasm/import kernel/ks_atomic_load64 [:i32] :- :i64)
                (wasm/import kernel/ks_atomic_store64 [:i32 :i64] :- :none)
                (wasm/import kernel/ks_atomic_cas64 [:i32 :i64 :i64] :- :i64)
                ;; the reader's pin (retire.vs THE READER RING): a read pins before it derefs the registry, as kderef does,
                ;; so neither the map it walks nor the version it is about to keep can be freed under it
                (wasm/import kernel/retire_begin_read [])
                (wasm/import kernel/retire_end_read [:i32])
                ;; THE REGISTRY ATOM's value: the kernel's persistent HAMT and vector, read through the atom's seqlocked slot
                (wasm/import kernel/atom_deref [:i32 :i32])
                (wasm/import kernel/hm_create [])
                (wasm/import kernel/hm_get_or_off [:i32 :i32 :i32])
                (wasm/import kernel/hm_assoc_off [:i32 :i32 :i32])
                (wasm/import kernel/vec_create [])
                (wasm/import kernel/vec_conj_off [:i32 :i32])
                (wasm/import kernel/vec_nth_off [:i32 :i32])
                ;; the tail lookup arm needs the string accessors.
                (wasm/import kernel/string_length [:i32])
                (wasm/import kernel/string_byte_at [:i32 :i32])
                (wasm/import kernel/string_is_string [:i32])
                ;; what a `var` row's value is built with, on its first read ($vt_val); and a non-string key's map key
                (wasm/import kernel/string_bytes_off [:i32])
                (wasm/import kernel/string_intern [:i32 :i32])
                (wasm/import runtime/runtime_box_i32 [:i32])
                ;; the runtime's atom: its mint and its commit (program-runtime katom / kcas — the swap every `swap!` takes)
                (wasm/import program/katom [:i32])
                (wasm/import program/kcas [:i32 :i32 :i32])
                (wasm/import closures/clo0 [:i32])
                (wasm/import program/leg!buf [:i32])  ;; $alloc_sized + 8: the identity cache's block
                ;; THE PER-THREAD BINDING STACK (kernel bnd.vs, L05 C7): a reader answers this thread's newest binding of a name
                ;; before the Var's ROOT (the registry holds the ROOTS; `binding` pushes frames there, never here)
                (wasm/import kernel/bnd_n [])
                (wasm/import kernel/bnd_slot [:i32])
                ;; The miss is a THROW, not a trap, matching the resolver's
                ;; `wext get-var: unresolved <name>` throw: on a `--gap-throws` cut the boot's stage-4 try_table catches it per
                ;; form and prints `V <form> 0 <name>`, so an unresolved var names itself and the file continues.
                ;; The tag is the SAME shape the boot declares ((param i32) = the name's STRING_LEAF offset);
                ;; the bake emits exactly one tag for the merged module, so `throw 0` here binds to it.
                ;;
                (wasm/tag gap [:i32])
                ;; ── THE REGISTRY ATOM ─────────────────────────────────────────────────────────────────────────────────────
                ;; the registry atom's value now: atom_deref's seqlocked copy of its slot into a call-local 64-B block, the
                ;; INNER_OFFSET @+16 read, the block freed (program-runtime $katom_now's read). The caller pins. A deref that
                ;; gave up (atom.vs ATOM_DEREF_RETRY_CAP: only a writer wedged holding the WIP bit) left the block unwritten:
                ;; refused, never read (L04 deref-answer)
                ;; stream 7 (2026-11-23): the INNER_OFFSET word read alone under the atom's seqlock (kernel tally_atom_now,
                ;; the same wedge backstop: a trap) — no 64-B block allocated and freed per registry read. MEASURED before
                ;; (pair 9556c54e, a compiled program, 20,000 reads): a core fn read as a value (`+`) 256 B a read, its
                ;; registry lookups' staging among them
                (wasm/defn- vr_reg [a]
                  (kernel/tally_atom_now a))
                ;; the map key of key k: a string leaf is its own key; any other k the interned leaf "\0\0" + k's 4 bytes
                ;; (built in a call-local block, interned, the block freed — string_intern copies the bytes)
                (wasm/defn- vr_mkey [k]
                  (wasm/let [b 0
                             l 0]
                    (wasm/when (kernel/string_is_string k) (wasm/return k))
                    (wasm/set! b (kernel/alloc_block 3))
                    (wasm/when (wasm/< b 0) (wasm/unreachable))
                    (wasm/i32-store16 b 0)
                    (wasm/i32-store b k :offset 2)
                    (wasm/set! l (kernel/string_intern b 6))
                    (wasm/drop (kernel/free_block_off b))
                    (wasm/when (wasm/<= l 0) (wasm/unreachable))
                    l))
                ;; the Var of key k, or 0 (no registry yet, or no such name) — the caller pins
                (wasm/defn- vr_lookup [k]
                  (wasm/let [a 0
                             v 0]
                    (wasm/set! a (wasm/atomic-load :i32 264))
                    (wasm/when (wasm/<=u a 1) (wasm/return 0))
                    (wasm/set! v (kernel/hm_get_or_off (kernel/vec_nth_off (vr_reg a) 0) (vr_mkey k) 0))
                    (wasm/when (wasm/< v 0) (wasm/return 0))
                    v))
                ;; a new Var for key k whose atom is minted over root v (program/katom: the atom's slot holds v) and prev p, every field
                ;; written before it is handed to a swap; its key is held for the run (an interned key is permanent already)
                (wasm/defn- vr_var_new [k v p]
                  (wasm/let [b 0]
                    (wasm/set! b (kernel/alloc_block (kernel/size_to_class 20)))
                    (wasm/when (wasm/< b 0) (wasm/unreachable))
                    (wasm/i32-store b 1918989942)   ;; 'vvar'
                    (wasm/i32-store b 559038806 :offset 4)   ;; 'VAR!'
                    (wasm/i32-store b k :offset 8)
                    (wasm/i32-store b p :offset 12)
                    (kernel/ks_atomic_store32 (wasm/+ b 16) (program/katom v))   ;; THE VAR'S ATOM: set once, here
                    (wasm/drop (kernel/tally_hold k))
                    b))
                ;; INTERN: the Var of key k, made with its atom over v when the registry has no such name — one swap of the registry
                ;; atom. -> the Var with bit 31 CLEAR when this call made it (v is its ROOT now), the existing Var with bit 31
                ;; SET when the name was there (v is not stored). The caller has pinned (the map this builds on is read under
                ;; the pin, kwrite's write window). A lost swap leaves its Var to the tally with the 2-vector it rode in (the
                ;; lost value is released into the open scope by kcas; the lost Var's atom, kept by the scope katom made it
                ;; in, releases v when it is freed) and retries from the fresh value with a fresh Var.
                (wasm/defn- vr_intern [k v]
                  (wasm/let [a 0
                             r 0
                             m 0
                             x 0
                             b 0
                             n 0]
                    (wasm/block won
                                (wasm/loop again
                                  (wasm/set! a (wasm/atomic-load :i32 264))
                                  ;; another thread is minting the registry: its publish follows at once
                                  (wasm/br-if again (wasm/= a 1))
                                  (wasm/when (wasm/zero? a)
                                    ;; the first intern mints the registry: claim the cell (0 -> 1), build the first value,
                                    ;; mint the atom over it, hold it for the run, then publish the handle (set once)
                                    (wasm/br-if again (wasm/atomic-rmw-cas :i32 264 0 1))
                                    (wasm/set! b (vr_var_new k v 0))
                                    (wasm/set! m (kernel/hm_assoc_off (kernel/hm_create) (vr_mkey k) b))
                                    (wasm/when (wasm/< m 0) (wasm/unreachable))
                                    (wasm/set! n (kernel/vec_conj_off (kernel/vec_conj_off (kernel/vec_create) m) b))
                                    (wasm/when (wasm/< n 0) (wasm/unreachable))
                                    (wasm/set! a (program/katom n))
                                    (wasm/drop (kernel/tally_permanent a))
                                    ;; THE ROW WORD (vr-row-alloc, below) is the registry's too: the builder that mints the
                                    ;; registry writes it (0: no row loaded), before the handle is published
                                    (wasm/atomic-store :i32 664 0)
                                    (wasm/atomic-store :i32 264 a)
                                    (wasm/br won))
                                  (wasm/set! r (vr_reg a))
                                  (wasm/set! m (kernel/vec_nth_off r 0))
                                  (wasm/set! x (kernel/hm_get_or_off m (vr_mkey k) 0))
                                  (wasm/when (wasm/> x 0) (wasm/return (wasm/bit-or x -2147483648)))
                                  (wasm/set! b (vr_var_new k v (kernel/vec_nth_off r 1)))
                                  (wasm/set! m (kernel/hm_assoc_off m (vr_mkey k) b))
                                  (wasm/when (wasm/< m 0) (wasm/unreachable))
                                  (wasm/set! n (kernel/vec_conj_off (kernel/vec_conj_off (kernel/vec_create) m) b))
                                  (wasm/when (wasm/< n 0) (wasm/unreachable))
                                  ;; kcas answers its cached INT32 0 / 1 box (payload @+16)
                                  (wasm/br-if won (wasm/i32-load (program/kcas a r n) :offset 16))
                                  ;; lost: the key's hold this Var took is given back (the caller's still: a Var block is a leaf to
                                  ;; the tally, so nothing else returns it). v is NOT released here: the lost Var's atom is kept
                                  ;; only by the scope katom made it in, and the atom's free releases its slot's hold of v (tally.vs
                                  ;; tl_edges, the atom arm: "released with the atom block"). D54 (2026-11-10): a second release
                                  ;; here dropped v once more than it was held — every lost registry CAS (two threads making ANY
                                  ;; two vars at once) under-counted the loser's value, which vr_store then installed as the
                                  ;; Var's root and the flush freed under it. MEASURED on pair ef1da003 (scratchpad
                                  ;; landing/d54/stress/vi.vs: 16 tasks × 600 distinct rt-var-set! of strings, read back): 4
                                  ;; workers 4/4 corrupt (crashes; 1,185/9,600 wrong values; unheld up to 71,482), 1 worker clean;
                                  ;; with this call removed, 5/5 clean, unheld 0. At depth 0 (the run's scope, which never
                                  ;; tosses) the lost atom and v stay kept for the run — a leak, never a free (rule 12)
                                  (wasm/drop (kernel/tally_release k 0))
                                  (wasm/br again)))
                    ;; the Var and its atom live for the run
                    (wasm/drop (kernel/tally_permanent b))
                    (wasm/drop (kernel/tally_permanent (kernel/ks_atomic_load32 (wasm/+ b 16))))
                    b))
                ;; THE PUBLICATION (L04 round 5, B2; the operator's ruling of 2026-10-12: all places are atoms; G1 Y1: the place IS an
                ;; atom). Every root a Var is given is written by its atom's commit (program/kcas, or katom for the first): held
                ;; BEFORE the CAS publishes it, the value it replaced dropped by the winner, so an overwrite gives up exactly the
                ;; value it replaced, once, whichever thread wins. Every caller -- `def`, alter-var-root, set!, binding, the with-meta
                ;; table, the bake's caches -- publishes through here, so no Var publishes a value that is unheld and no
                ;; release can reach a value some other Var never held.
                (wasm/defn vr_set
                  {:export "vr-set"}
                  [name val]
                  (vr_store name val 1))
                ;; THE ROW WORD (model-migration U2.1, the hooks in the image; slab-header cell 664, VARS_ROW_NEXT_OFF). A record loaded
                ;; at run time (L2) is a funcref-table ROW, as every closure and fn value of a link is (boot.vs lk_rowpro: a cid
                ;; below 65536 is row R, applied through entries 4R + k by call_indirect on table 0). The wasm threads proposal
                ;; shares the memory, never a table: every thread is its own instance with its own table, so the row a load
                ;; takes is assigned HERE, from this one shared word, and every instance materializes the record's four
                ;; entries at 4R..4R+3 of its own table (the embedder's table.grow / table.set: at the load for the live
                ;; instances, at start for a new one). The var's slot (its Var's ROOT, one CAS word) then holds the fn value whose cid
                ;; is R — the index rides the value, no second word. -> R, at least $base (the image's own rows: its table's
                ;; minimum / 4, the same in every instance), or -1 when the row space a cid can name (65536 rows; the
                ;; generation's table max 262144) is spent. Lock-free: a CAS from the word's value to the next row; a word
                ;; below $base is raised to it by the same CAS.
                (wasm/defn vr_row_alloc
                  {:export "vr-row-alloc"}
                  [base]
                  (wasm/let [cur 0
                             nxt 0]
                    (wasm/block won
                                (wasm/loop again
                                  (wasm/set! cur (wasm/atomic-load :i32 664))
                                  (wasm/set! nxt (wasm/select cur base (wasm/>u cur base)))
                                  (wasm/when (wasm/>=u nxt 65536) (wasm/return -1))
                                  (wasm/br-if won (wasm/= (wasm/atomic-rmw-cas :i32 664 cur (wasm/+ nxt 1)) cur))
                                  (wasm/br again)))
                    nxt))
                ;; vr-put-absent (name, val) -> the Var's value: val stored when the registry has no such name, else the
                ;; Var's ROOT, nothing written -- the intern swap decides it, so of two threads making one Var at once exactly
                ;; one value lands and both answer it (L05 C13 / C16: a place made once, an atom, is never made twice)
                (wasm/defn vr-put-absent [name val]
                  (vr_store name val 0))
;; THE REPLACED ROOT IS PERMANENT (T8, GEOMEAN-LEVERS §4.1 T8's variant; John's ruling of 2026-12-02, OPTIMIZATION-
                ;; IMPL-PLAN §1: "a def's value read without a hold (a redefined def's old value is permanent) — APPROVED: build
                ;; it"). One commit of a Var's ROOT: the replaced value prev is held BEFORE the atom's commit (program/kcas: hold
                ;; new, drop old) and, when the commit wins, made permanent (tally_permanent: its count all ones, never freed) —
                ;; so no root a Var ever held reaches a zero count: held by the slot while it is the root, permanent once it is
                ;; not. The hold comes first so the commit's drop never parks prev at zero (no window where a flush may claim
                ;; it); a lost commit gives the hold back (a lost CAS frees what it took). The caller pins (prev's blocks). This
                ;; is what lets vr-cached hand a root out with no pin and no keep. -> 1 won, 0 lost (kcas's INT32 box payload)
                (wasm/defn- vr_commit_root [a prev val]
                  (wasm/let [h 0
                             r 0]
                    (wasm/when prev (wasm/set! h (kernel/tally_hold prev)))
                    (wasm/set! r (wasm/i32-load (program/kcas a prev val) :offset 16))
                    (wasm/when h
                      (wasm/if r
                        (wasm/drop (kernel/tally_permanent prev))
                        (wasm/drop (kernel/tally_drop prev))))
                    r))
                (wasm/defn- vr_store [name val overwrite]
                  (wasm/let [e 0
                             x 0
                             a 0
                             prev 0]
                    ;; THE PUBLISH REFUSAL (Act 5 Phase 1): a transient is published only after persistent! (the atom's commit,
                    ;; kcas → atom.vs atom_cas / katom → atom_alloc, refuses it too; the hold is kcas's, G1 Y1)
                    (wasm/when val
                      (wasm/drop (kernel/tally_refuse_transient val)))
                    ;; a var write is a store a program makes into a place that outlives the call: THE WRITE WINDOW's clock (slab
                    ;; header 53320, alloc.vs WIN_CLOCK_OFF; program-runtime.wat $store_bump) advances by a store's 65536,
                    ;; while a window is open (cell 65472: $store_bump's THE WINDOW GATE)
                    (wasm/when (wasm/atomic-load :i32 65472) (wasm/drop (wasm/atomic-rmw-add :i64 53320 65536)))
                    ;; THE EQUALITY IS THE LOOKUP'S. `vr-find-str` — the arm the eval seam resolves every source symbol
                    ;; through — matches by CONTENT. A symbol just read from source is a freshly minted STRING_LEAF, so if a
                    ;; write keyed by OFFSET, `(def x 1)` then `(def x 2)` would make a second Var and every later `x` would
                    ;; read the first: 1, silently, forever (measured on the table this replaced, and the same for a
                    ;; re-`defn`). The map is content-keyed: identity still hits (the 53 compiled h.V sites pass interned
                    ;; constants), and a content-equal key writes the one Var.
                    ;; The pin covers the lookup, the intern and the reset: kcas reads the replaced root's blocks for its image.
                    (wasm/set! e (kernel/retire_begin_read))
                    (wasm/set! x (vr_lookup name))
                    (wasm/when (wasm/zero? x)
                      (wasm/set! x (vr_intern name val))
                      (wasm/when (wasm/>= x 0)
                        ;; this call made the Var: val is its atom's first value
                        (wasm/when (wasm/>= e 0) (wasm/drop (kernel/retire_end_read e)))
                        (wasm/return val))
                      (wasm/set! x (wasm/bit-and x 2147483647)))
                    (wasm/set! a (kernel/ks_atomic_load32 (wasm/+ x 16)))
                    (wasm/when (wasm/zero? overwrite)
                      ;; put-absent: the Var stands, its atom's value answers; val was never stored
                      (wasm/set! prev (vr_aval a))
                      (wasm/when (wasm/>= e 0) (wasm/drop (kernel/retire_end_read e)))
                      (wasm/return prev))
                    ;; THE ROOT WRITE IS A RESET OF THE VAR'S ATOM: the runtime's commit (program/kcas), retried on the atom's
                    ;; fresh value until it wins — the swap every `reset!` takes; no CAS word of the Var's own
                    (wasm/block done
                                (wasm/loop again
                                  (wasm/set! prev (vr_aval a))
                                  ;; kcas answers its cached INT32 0 / 1 box (payload @+16)
                                  (wasm/br-if done (vr_commit_root a prev val))
                                  (wasm/br again)))
                    (wasm/when (wasm/>= e 0) (wasm/drop (kernel/retire_end_read e)))
                    val))
                ;; THE ATOM'S VALUE NOW (the var's deref): atom.vs atom_deref's seqlock — the version word read, a WIP bit
                ;; or a version that moved across the read retries — narrowed to the one word a deref answers, the slot's
                ;; INNER_OFFSET (ATOM_EXTCID_OFF 24 + EXTCID_INNER_OFF 16): the bytes atom_deref copies and katom_now reads,
                ;; with no staging block. The caller pins (the value's blocks).
                (wasm/defn- vr_aval [a]
                  (wasm/let [v1 0
                             v 0]
                    (wasm/block got
                                (wasm/loop again
                                  (wasm/set! v1 (kernel/ks_atomic_load32 (wasm/+ a 16)))
                                  (wasm/br-if again (wasm/bit-and v1 1))
                                  ;; a block word: the keystream-domain load (the ks_atomic imports' note), raw when off
                                  (wasm/set! v (kernel/ks_atomic_load32 (wasm/+ a 40)))
                                  (wasm/br-if got (wasm/= (kernel/ks_atomic_load32 (wasm/+ a 16)) v1))
                                  (wasm/br again)))
                    v))
                ;; the root of Var $x: its atom's value now. The caller pins.
                (wasm/defn- vr_root [x]
                  (vr_aval (kernel/ks_atomic_load32 (wasm/+ x 16))))
                ;; vr-cas (name, exp, new) -> 1 when the var's root was exp and is now new, else 0: ONE swap attempt on the
                ;; Var's atom (program/kcas), the step alter-var-root's swap loop retries (core.vs prog-h-var-swap!, through
                ;; program-runtime's rt-var-cas-root!). A name with no Var: exp 0 makes it with root new by the intern swap
                ;; (1 when this call made it); any other exp is a lost attempt.
                (wasm/defn vr-cas [name exp new]
                  (wasm/let [e 0
                             x 0
                             a 0
                             r 0]
                    (wasm/when (wasm/atomic-load :i32 65472) (wasm/drop (wasm/atomic-rmw-add :i64 53320 65536)))   ;; a store into a place that outlives the call
                    (wasm/set! e (kernel/retire_begin_read))
                    (wasm/set! x (vr_lookup name))
                    (wasm/block out
                                (wasm/when (wasm/zero? x)
                                  (wasm/when exp (wasm/br out))
                                  (wasm/set! r (wasm/>= (vr_intern name new) 0))
                                  (wasm/br out))
                                (wasm/set! a (kernel/ks_atomic_load32 (wasm/+ x 16)))
                                (wasm/when (wasm/not= (vr_aval a) exp) (wasm/br out))
                                (wasm/set! r (vr_commit_root a exp new)))
                    (wasm/when (wasm/>= e 0) (wasm/drop (kernel/retire_end_read e)))
                    r))
                ;; THE READ (G1 Y7; D1-2: "Reads deref the atom"). A value read from a var and kept is the reader's own data
                ;; (semantics.md, the operator's ruling of 2026-10-13): an overwrite publishes a new version and cannot change
                ;; what the kept value reads, and the kept value's blocks are held for as long as it is kept. The read is
                ;; kderef's (program-runtime; memory-model.md §THE TALLY: "a value handed out is kept by the scope it is handed
                ;; out in"): under the caller's pin the Var's atom's value is read and the open scope KEEPS it — a hold, taken
                ;; before the pin ends, so a write that replaced it at once (its commit drops the slot's hold) queued a block the
                ;; pin held back from the flush, and the keep takes it back; no scope open, the run's scope holds it once
                ;; (RUN-KEPT). Nothing shared is written: two readers of one value each keep their own, so there is no race of
                ;; hand-outs to settle. THE READ MARK this replaces (L04 C10: +20, held from a hand-out until the Var's next
                ;; hand-out displaced it, by a CAS on the Var block — census V01) is retired, as the atom's escape mark was.
                ;; Hand Var $x's ROOT out. The caller pins.
                (wasm/defn- vr_var_val [x]
                  (kernel/tally_scope_keep (vr_root x)))
                ;; ── THE IDENTITY CACHE (L20 vs-hot-path; the scope's EH2, the read path in front of the atom) ─────────────
                ;; A compiled read of a def passes its name as an interned constant (MEASURED before the cache: ~160 ns a read
                ;; scanning ~300 rows, `docs/eve-on-vs/probes/p3.vs` reading `mr` once an iteration). The cache answers a read
                ;; by the name leaf's identity with the name's VAR: 512 entries of 16 B in the block that is the value of
                ;; the cache's atom (its handle at header cell 272, 0 none, set once by vr_cache_atom), entry (name >> 4)
                ;; & 511 holding [key:i64 = name][var:i32] [pad:i32]. The map only grows and a name's Var never changes,
                ;; so an entry, once filled, is the lookup's own answer for the run.
                ;; Only an IDENTITY hit enters (the Var's key is the very leaf: held for the run by the Var, so the offset is
                ;; never another name's). A filler claims the entry (key 1, which no name is) by CAS before it writes the Var
                ;; and publishes the key, so two fillers never interleave; a reader that sees the same key before and after it
                ;; loads the Var has a Var no filler was writing. The cache names Vars, so it holds no value: the hit reads the
                ;; Var's ROOT live. A thread with a binding in force never reads it (vr-find-str, vr-cached).
                ;; a 272 word is the cache's handle only if it is an atom block: past the header's small words and
                ;; carrying the ATOM magic ($tbl_atom's check, program_runtime.vs). 0 means no cache yet. ANY other
                ;; nonzero word — a stale 1 from the claim protocol this cell spoke before V02, or any non-atom
                ;; word — traps: it must never be trusted or deref'd (D6-34 F2)
                (wasm/defn- vr_cache_handle [a]
                  (wasm/when (wasm/zero? a) (wasm/return 0))
                  (wasm/when (wasm/<=u a 65535) (wasm/unreachable))
                  (wasm/when (wasm/not= (wasm/i64-load a) (wasm/i64-const "0xD6D6D6D6D6D6D6D6")) (wasm/unreachable))
                  a)
                ;; THE CACHE'S ATOM (G1 V02, D6-33 Option A; the tbl_atom / locs_atom set-once shape): cell 272 holds
                ;; its handle (0 none). The first caller builds the block — explicit stores into the fresh block while
                ;; it is still this thread's alone (rule 12: the builder initializes what it hands out) — mints a
                ;; TALLY atom over it (tally_atom_new: counted, the creator's hold, no scope keep — so a loser's
                ;; tally_drop frees its atom and its block at once) and publishes the handle by one CAS from 0. The
                ;; winner permanents its atom (the cache lives for the run); a loser drops its atom and answers the
                ;; winner's handle, validated like any 272 word. No claim state: a caller that finds 0 builds, and
                ;; exactly one build is published.
                (wasm/defn- vr_cache_atom []
                  (wasm/let [a 0
                             b 0
                             i 0]
                    (wasm/set! a (vr_cache_handle (wasm/atomic-load :i32 272)))
                    (wasm/when (wasm/>u a 1) (wasm/return a))
                    (wasm/set! b (program/leg!buf 8192))
                    (wasm/when (wasm/< b 0) (wasm/return 0))
                    (wasm/block d
                                (wasm/loop l
                                  (wasm/br-if d (wasm/>=u i 8192))
                                  (wasm/i64-store (wasm/+ b i) 0N)
                                  (wasm/set! i (wasm/+ i 8))
                                  (wasm/br l)))
                    (wasm/set! a (kernel/tally_atom_new b))
                    (wasm/if (wasm/= (wasm/atomic-rmw-cas :i32 272 0 a) 0)
                      (wasm/do (wasm/drop (kernel/tally_permanent a)) a)
                      (wasm/do (wasm/drop (kernel/tally_drop a))
                               (vr_cache_handle (wasm/atomic-load :i32 272))))))
                ;; the cache's entry block: the cache atom's value, read as ONE WORD with NO pin and NO keep
                ;; (D6-59 P1). THE PROOF the read needs neither: the cache atom is set-once (vr_cache_atom: one
                ;; CAS from 0 publishes it) and PERMANENT (tally_permanent on the winner), and its value is
                ;; NEVER swapped -- grep -c tally_atom_cas on this file answers 0: no defn here swaps any
                ;; atom's value, and vr_cache_fill writes entries IN PLACE inside the block under the entry
                ;; claim protocol (vr_cached reads them with ks_atomic loads, key before and after). The
                ;; block is held by the permanent atom's slot for the run: it can neither be replaced nor
                ;; freed under a reader, so there is nothing for a pin to hold back and nothing for a keep to
                ;; keep. The handle's magic check stays (vr_cache_handle, inside vr_cache_atom). 0 when there
                ;; is no cache and the build failed -- a miss, never a wrong answer
                ;; THE CACHE'S WORD (P, 2026-12-09): the value word read ONCE, a plain load — the atom's value word @+40
                ;; (atom.vs ATOM_EXTCID_OFF 24 + core.vs EXTCID_INNER_OFF 16: the word kernel tally_atom_now reads, as
                ;; $vr_aval does) — with no seqlock pass: the seqlock orders a read against a WRITER of the word, and this
                ;; atom has none after the store tally_atom_new makes before the CAS that publishes it (the proof above). The
                ;; handle's atomic load of cell 272 orders this load after that store. MEASURED before (pair 220fc409133a1236,
                ;; perf --call-graph dwarf, a loop calling a multimethod Var, /dev/shm/p-prof/Gmm.data): prog:lookup-value
                ;; 6.4 % of the loop, $vr_cache_blk's tally_atom_now (a kernel call and two ks_atomic_load32 calls) 1.9 %
                (wasm/defn- vr_cache_blk []
                  (wasm/let [a 0]
                    (wasm/set! a (vr_cache_atom))
                    (wasm/when (wasm/zero? a) (wasm/return 0))
                    (wasm/i32-load (wasm/+ a 40))))
                ;; the cached Var of name leaf $s, or 0
                (wasm/defn- vr_cached [s]
                  (wasm/let [c 0
                             e 0
                             x 0
                             k :-
                             :i64 0]
                    (wasm/set! c (vr_cache_blk))
                    (wasm/when (wasm/zero? c) (wasm/return 0))
                    (wasm/set! e
                               (wasm/+ c
                                       (wasm/shl (wasm/bit-and (wasm/shr-u s 4)
                                                               511) 4)))
                    (wasm/set! k (kernel/ks_atomic_load64 e))
                    (wasm/when (wasm/not= (wasm/i32-wrap-i64 k) s)
                      (wasm/return 0))
                    (wasm/set! x (kernel/ks_atomic_load32 (wasm/+ e 8)))
                    (wasm/when (wasm/not= (kernel/ks_atomic_load64 e) k)
                      (wasm/return 0))
                    x))
                ;; enter (name $s, Var $x): claim the entry, write the Var, publish the key (the name alone)
                (wasm/defn- vr_cache_fill
                  {:return :none}
                  [s x]
                  (wasm/let [c 0
                             e 0
                             old :-
                             :i64 0]
                    (wasm/set! c (vr_cache_blk))
                    (wasm/when (wasm/zero? c) (wasm/return))
                    (wasm/set! e
                               (wasm/+ c
                                       (wasm/shl (wasm/bit-and (wasm/shr-u s 4)
                                                               511) 4)))
                    (wasm/set! old (kernel/ks_atomic_load64 e))
                    (wasm/when (wasm/= old 1N) (wasm/return))  ;; another filler holds it
                    (wasm/when (wasm/not= (kernel/ks_atomic_cas64 e old 1N)
                                          old)
                      (wasm/return))
                    (kernel/ks_atomic_store32 (wasm/+ e 8) x)
                    (kernel/ks_atomic_store64 e (wasm/i64-extend-i32-u s))))
                ;; vr-cached (name) -> the root value the cache answers for this name leaf, 0 on a miss or when this thread has a
                ;; binding in force (its reads take vr-find-str's binding pass): the read program_runtime's lookup-value tries
                ;; first. The hit names the Var; its atom's value is read as ONE WORD with NO pin and NO keep (T8's read without a
                ;; hold, 2026-12-03). THE PROOF: the Var and its atom are permanent (vr_intern), the cache block is permanent
                ;; (vr_cache_blk), and the value word is a root the Var holds — the slot's hold while it is the root, and once a
                ;; commit replaces it, permanent (vr_commit_root, the only root commit: vr_store and vr-cas, a kcas whose exp is
                ;; the value the slot held). So the value read can reach no zero count, and no flush can free it under the reader
                ;; or after; nothing is kept, so nothing is given back. MEASURED before (GEOMEAN-LEVERS §4.1 T8,
                ;; prog:lookup-value): 14 % of protocol-mono, 13 % of protocol-bi (the protocol table's var, before P2's call-site
                ;; cache), 9 % of atom-swap — each read a pin (retire_begin_read / retire_end_read: two atomic RMWs on the
                ;; thread's epoch word) and a scope keep (a counted hold, and its release at the scope's close)
                ;; IN ONE PASS (P, 2026-12-25): the cache atom's block, the entry and the root's word read in place — the value under the
                ;; atom's version word, once; a writer in progress, a miss or a keyed slab asks $vr_cached_g, the read as it was
                (wasm/defn vr-cached {:raw-memory true} [s]
                  (wasm/let [a 0 e 0 x 0 w 0 v 0 k :- :i64 0]
                    (wasm/when (kernel/bnd_n) (wasm/return 0))
                    (wasm/when (wasm/atomic-load :i32 480) (wasm/return (vr_cached_g s)))
                    (wasm/set! a (wasm/atomic-load :i32 272))
                    (wasm/when (wasm/<=u a 65535) (wasm/return (vr_cached_g s)))
                    (wasm/when (wasm/not= (wasm/i64-load a) (wasm/i64-const "0xD6D6D6D6D6D6D6D6")) (wasm/return (vr_cached_g s)))
                    (wasm/set! e (wasm/+ (wasm/i32-load a :offset 40) (wasm/shl (wasm/bit-and (wasm/shr-u s 4) 511) 4)))
                    (wasm/set! k (wasm/atomic-load :i64 e))
                    (wasm/when (wasm/not= (wasm/i32-wrap-i64 k) s) (wasm/return (vr_cached_g s)))
                    (wasm/set! x (wasm/atomic-load :i32 (wasm/+ e 8)))
                    (wasm/when (wasm/not= (wasm/atomic-load :i64 e) k) (wasm/return (vr_cached_g s)))
                    (wasm/set! a (wasm/atomic-load :i32 (wasm/+ x 16)))
                    (wasm/set! w (wasm/atomic-load :i32 (wasm/+ a 16)))
                    (wasm/when (wasm/bit-and w 1) (wasm/return (vr_cached_g s)))
                    (wasm/set! v (wasm/i32-load a :offset 40))
                    (wasm/when (wasm/not= (wasm/atomic-load :i32 (wasm/+ a 16)) w) (wasm/return (vr_cached_g s)))
                    v))
                ;; vr-gen -> the registry's current VALUE (its map's 2-vector, the atom at cell 264's slot; 0 or 1 before it
                ;; exists), read as ONE WORD with no pin: it is compared, never dereferenced. Every intern swaps the registry
                ;; atom to a new value, so an unchanged word says no name was registered since it was read — program_runtime's
                ;; negative fn-value cache (f1024, T8 2026-12-03) keys its "no row for this name" on it
                (wasm/defn vr-gen []
                  (wasm/let [a 0]
                    (wasm/set! a (wasm/atomic-load :i32 264))
                    (wasm/when (wasm/<=u a 1) (wasm/return a))
                    (vr_reg a)))
                ;; P2 (GEOMEAN-LEVERS §4.2, 2026-12-03): the two reads program_runtime's PROTOCOL CALL-SITE CACHE (rt-ptc-*)
                ;; needs. vr-var-leaf (name) -> the Var whose KEY IS the leaf $s itself, by THE IDENTITY CACHE alone
                ;; ($vr_cached: only an identity hit ever enters it), else 0. No pin: the cache block is permanent and its
                ;; entries are read key-before-and-after. So a caller holding the answer knows the leaf is held for the run
                ;; by that Var — its offset is never another name's.
                (wasm/defn vr-var-leaf [s]
                  (vr_cached s))
                ;; vr-var-word (Var x) -> x's ROOT as ONE WORD ($vr_root: the atom's seqlock, its value word), with NO pin and
                ;; NO keep: it is compared, never dereferenced. The Var and its atom are permanent (set once, tally_permanent),
                ;; so the read touches only run-lifetime blocks; no binding is consulted (the caller tests bnd_n)
                (wasm/defn vr-var-word [x]
                  (vr_root x))
                ;; the ROOT read of name $s, whatever binding this thread has in force: the identity cache, else the registry
                ;; (pinned: the walk, the deref and the keep), else the module's `var` rows -> the value, or -1 on a miss
                (wasm/defn- vr_root_read [s]
                  (wasm/let [x 0
                             v 0
                             e 0
                             p 0]
                    (wasm/set! x (vr_cached s))
                    ;; the read pins before it looks (kderef's order): the pin covers the lookup, the deref and the keep, so a
                    ;; version the Var's atom names cannot be freed before the reader's scope holds it; every exit below unpins
                    (wasm/set! e (kernel/retire_begin_read))
                    (wasm/when x
                      ;; THE IDENTITY CACHE's hit: the Var it names (a name's Var never changes), read as every read is
                      (wasm/set! v (vr_var_val x))
                      (wasm/when (wasm/>= e 0)
                        (wasm/drop (kernel/retire_end_read e)))
                      (wasm/return v))
                    (wasm/set! x (vr_lookup s))
                    (wasm/when x
                      (wasm/set! v (vr_var_val x))
                      (wasm/when (wasm/>= e 0)
                        (wasm/drop (kernel/retire_end_read e)))
                      ;; only an identity hit enters the identity cache (it is keyed by leaf)
                      (wasm/when (wasm/= (wasm/i32-load x :offset 8) s)
                        (vr_cache_fill s x))
                      (wasm/return v))
                    ;; the bake's vars are table rows, built on this first read (vt_val keeps its own hand-out)
                    (wasm/set! p (vt_hit s))
                    (wasm/when p
                      (wasm/set! v (vt_val p))
                      (wasm/when (wasm/>= e 0)
                        (wasm/drop (kernel/retire_end_read e)))
                      (wasm/return v))
                    (wasm/when (wasm/>= e 0)
                      (wasm/drop (kernel/retire_end_read e)))
                    -1))
                (wasm/defn vr-get [name]
                  (wasm/let [p 0
                             v 0]
                    ;; this thread's binding first (L05 C7)
                    (wasm/when (kernel/bnd_n)
                      (wasm/set! p (kernel/bnd_slot name))
                      (wasm/when p (wasm/return (wasm/i32-load p))))
                    ;; THE NAME's Var, by content: an identity hit (the compiler's own reads pass the Var's own leaf) and a
                    ;; CONTENT hit alike. MEASURED why content counts: a linked PROGRAM stores its defs under its own re-interned
                    ;; name leaf (leg:def.set -> vr-set), which a pair member's baked h.V constant never equals by offset —
                    ;; without it, `(wb/wbuf-slot "b")` after the program's `(def wbuf-slot-names …)` under
                    ;; vs.jit.wasm-builder threw `vs.jit.wasm-builder/wbuf-slot-names`.
                    (wasm/set! v (vr_root_read name))
                    (wasm/when (wasm/not= v -1) (wasm/return v))
                    ;; miss = the resolver's `wext get-var: unresolved <name>` throw — thrown, so a
                    ;; --gap-throws cut's stage 4 catches it per form and names the var
                    (wasm/throw gap name)))
                ;; ── vr-find-str — the CONTENT-keyed lookup arm ────────────────────────
                ;; `vr-get` serves the 53 compiled h.V sites (every one passes a compile-time interned
                ;; constant). The eval seam (interpreter.wat) needs the other direction: a
                ;; symbol just READ from source is a freshly minted STRING_LEAF at an offset
                ;; nothing else knows, so it can only meet a baked key by CONTENT — the map's own relation.
                ;;
                ;; Contract difference, deliberate: a MISS returns 0 rather than throwing,
                ;; because the seam distinguishes "unresolved" from "resolved to nil" at
                ;; its own call site (it stores a NIL block, never 0). The registry's layout has exactly one owner: this
                ;; module.
                ;;
                ;; does the string nm (nl bytes) hold, from byte off, the n low bytes of the little-endian word w?
                (wasm/defn- str_has_p [nm nl off w n]
                  (wasm/let [i 0]
                    (wasm/when (wasm/< nl (wasm/+ off n)) (wasm/return 0))
                    (wasm/block d
                                (wasm/loop l
                                  (wasm/br-if d (wasm/>= i n))
                                  (wasm/when (wasm/not= (kernel/string_byte_at nm (wasm/+ off i)) (wasm/bit-and (wasm/shr-u w (wasm/shl i 3)) 255))
                                    (wasm/return 0))
                                  (wasm/set! i (wasm/+ i 1))
                                  (wasm/br l)))
                    1))
                ;; is a registered name a LANGUAGE namespace's — led by "vs." or "clojure."? vr-get-tail answers only those (below)
                (wasm/defn- lang_str_p [nm nl]
                  (wasm/when (str_has_p nm nl 0 3044214 3) (wasm/return 1))   ;; "vs."
                  (wasm/bit-and (str_has_p nm nl 0 1785687139 4) (str_has_p nm nl 4 778400373 4)))   ;; "cloj" "ure."
                ;; ... and a `var` row's key, its kl bytes at kp
                (wasm/defn- lang_key_p [kp kl]
                  (wasm/when (wasm/bit-and (wasm/>= kl 3) (wasm/= (wasm/bit-and (wasm/i32-load kp) 16777215) 3044214)) (wasm/return 1))
                  (wasm/bit-and (wasm/>= kl 8)
                    (wasm/bit-and (wasm/= (wasm/i32-load kp) 1785687139) (wasm/= (wasm/i32-load kp :offset 4) 778400373))))
                ;; vr-get-tail (bare) -> the value of the first registered name whose tail after its last '/' is
                ;; `bare` (by content), else 0. A pair member reads its own ns's VALUE DEF bare — `(lookup-value
                ;; "-ACCB-TK")`, the ns-context spelling the analyzer kept — while THE LINK's pl:init stores the
                ;; record's QUALIFIED name (leg:def.set -> vr-set "vs.jit-wasm/-ACCB-TK"). f1's leg:host.var-or-fn-value ($var_or_fnval)
                ;; takes this on an unqualified miss and caches the hit under the bare name. (MEASURED: without it,
                ;; -acc-handle? compared a typekey with the name's FN VALUE — the var-miss closure — and
                ;; answered false for every accumulator handle, so the emitter's own sequences fell to `nth`.)
                ;; Only a LANGUAGE namespace's Var answers ("vs." or "clojure." — every corpus namespace is vs.*): the analyzer reads
                ;; a user namespace's own def QUALIFIED (vs.analyzer-scope/nsc-resolve) and a clojure.core name BARE (vs-analyze-symbol,
                ;; core-var?), so a bare read's tail hit in a user namespace was another namespace's def answering for the core's
                ;; (EM4 held half, 2026-10-20). MEASURED before (committed builder 4fdc2474): a namespace's `(declare seq)` registers
                ;; `<ns>/seq` as a nil VALUE row (its defn is a linked fn, which never rewrites the row), and `seq` as a value in any
                ;; other namespace read that nil — `{:seq seq}` called threw NullPointerException; without the declare, (1 2)
                ;; (vs/test-xfail/eve-migration/probes/declare_value_ref.vs, eve.core's and eve.array's declares).
                ;; "First registered" is the intern order: the walk goes newest-first down the Vars' prev links from the
                ;; registry value's head, so the LAST match it meets is the first registered.
                (wasm/defn vr-get-tail [bare]
                  (wasm/let [a 0
                             x 0
                             hit 0
                             nm 0
                             bl 0
                             nl 0
                             j 0
                             ok 0
                             v 0
                             e 0
                             p 0]
                    (wasm/when (wasm/zero? (kernel/string_is_string bare))
                      (wasm/return 0))
                    (wasm/set! e (kernel/retire_begin_read))
                    (wasm/set! bl (kernel/string_length bare))
                    (wasm/set! a (wasm/atomic-load :i32 264))
                    (wasm/when (wasm/>u a 1)   ;; an empty registry reads the table
                      (wasm/set! x (kernel/vec_nth_off (vr_reg a) 1)))
                    (wasm/block walked
                                (wasm/loop walk
                                  (wasm/br-if walked (wasm/zero? x))
                                  (wasm/set! nm (wasm/i32-load x :offset 8))
                                  (wasm/when (kernel/string_is_string nm)
                                    (wasm/set! nl (kernel/string_length nm))
                                    (wasm/when (wasm/bit-and (wasm/bit-and (wasm/> nl bl)
                                                                           (wasm/= (kernel/string_byte_at nm (wasm/- (wasm/- nl bl) 1)) 47))
                                                             (lang_str_p nm nl))
                                      (wasm/set! ok 1)
                                      (wasm/set! j 0)
                                      (wasm/block cd
                                                  (wasm/loop cl
                                                    (wasm/br-if cd
                                                                (wasm/>= j bl))
                                                    (wasm/when
                                                      (wasm/not= (kernel/string_byte_at nm
                                                                   (wasm/+ (wasm/- nl
                                                                             bl)
                                                                           j))
                                                                 (kernel/string_byte_at bare j))
                                                      (wasm/set! ok 0)
                                                      (wasm/br cd))
                                                    (wasm/set! j (wasm/+ j 1))
                                                    (wasm/br cl)))
                                      (wasm/when ok (wasm/set! hit x))))
                                  (wasm/set! x (wasm/i32-load x :offset 12))
                                  (wasm/br walk)))
                    (wasm/when hit
                      (wasm/set! v (vr_var_val hit))
                      (wasm/when (wasm/>= e 0)
                        (wasm/drop (kernel/retire_end_read e)))
                      (wasm/return v))
                    ;; the table's `var` rows, by the same tail rule
                    (wasm/set! p (vt_tail (kernel/string_bytes_off bare) bl))
                    (wasm/when p
                      (wasm/set! v (vt_val p))
                      (wasm/when (wasm/>= e 0)
                        (wasm/drop (kernel/retire_end_read e)))
                      (wasm/return v))
                    (wasm/when (wasm/>= e 0)
                      (wasm/drop (kernel/retire_end_read e)))
                    0))
                ;; vr-find-str: this thread's newest binding of s (kernel bnd.vs, L05 C7), else the Var's ROOT ($vr-find-root)
                (wasm/defn vr-find-str [s]
                  (wasm/let [p 0]
                    (wasm/when (kernel/bnd_n)
                      (wasm/set! p (kernel/bnd_slot s))
                      (wasm/when p (wasm/return (wasm/i32-load p))))
                    (vr-find-root s)))
                ;; vr-find-root: the Var's ROOT for s -- whatever binding this thread has in force (rt-var-root); a miss is 0
                (wasm/defn vr-find-root [s]
                  (wasm/let [v 0]
                    (wasm/set! v (vr_root_read s))
                    (wasm/when (wasm/= v -1) (wasm/return 0))
                    v))
                ;; THE CELL'S READS (model-migration U2.2 (iv); dynamic-link-abi.md §3): a `:redef` site reads a word its
                ;; publication wrote once — the name's VAR block, permanent for the run (vr_intern's tally_permanent) — and
                ;; never looks the name up. vr-var-of: the Var of name s by the registry's own lookup (content-keyed, vr_lookup)
                ;; under the read pin, or 0; nothing minted, nothing held (a Var is never freed)
                (wasm/defn vr_var_of
                  {:export "vr-var-of"}
                  [s]
                  (wasm/let [e 0
                             x 0]
                    (wasm/set! e (kernel/retire_begin_read))
                    (wasm/set! x (vr_lookup s))
                    (wasm/when (wasm/>= e 0)
                      (wasm/drop (kernel/retire_end_read e)))
                    x))
                ;; vr-var-root: Var block x's ROOT, handed out as every root read is (vr_var_val: its mark holds it), under
                ;; the read pin; no binding consulted
                (wasm/defn vr_var_root
                  {:export "vr-var-root"}
                  [x]
                  (wasm/let [e 0
                             v 0]
                    (wasm/set! e (kernel/retire_begin_read))
                    (wasm/set! v (vr_var_val x))
                    (wasm/when (wasm/>= e 0)
                      (wasm/drop (kernel/retire_end_read e)))
                    v))
                ;; ── the `var` rows of vs-symtab (vs/docs/abi.md) ─────────────────────────
                ;; The header (the bake's symEncode; boot.wat's $st_* read the same bytes): magic VSYM @0, nrows @16, rows off
                ;; @20, pool off @32 (both relative to the image). A 24-byte row: key off (pool-relative) u32 @0 · key len u16 @4
                ;; · kind u8 @6 · n u8 @7 · fi @8 · sig u8 @15 · extra @20; rows sorted by (key bytes, kind, n). A `var` row is
                ;; kind 7, n 255: sig 0 an int (extra = the literal) · 1 an atom of that int · 2 a fn value (extra = the cid).
                ;; the running module's table, or 0: a generation's root cell names its template's emptied image until
                ;; `_start` installs the successor, and a linked program's always does — no VSYM there, so no table
                (wasm/defn- vt_root []
                  (wasm/let [t 0]
                    (wasm/set! t (wasm/i32-load 65508))
                    (wasm/when (wasm/bit-or (wasm/<u t 65536)
                                            (wasm/>u (wasm/+ t 192)
                                                     (wasm/shl (wasm/memory-size)
                                                               16)))
                      (wasm/return 0))
                    (wasm/when (wasm/not= (wasm/i32-load t) 1297699670)
                      (wasm/return 0))
                    t))
                ;; bytes [a, a+al) against [b, b+bl): <0 · 0 · >0, as the bake's Buffer.compare orders the rows
                (wasm/defn- vt_cmp [a al b bl]
                  (wasm/let [i 0
                             n 0
                             d 0]
                    (wasm/set! n (wasm/select al bl (wasm/<u al bl)))
                    (wasm/block d0
                                (wasm/loop l
                                  (wasm/br-if d0 (wasm/>=u i n))
                                  (wasm/set! d
                                             (wasm/- (wasm/i32-load8-u (wasm/+ a
                                                                               i))
                                                     (wasm/i32-load8-u (wasm/+ b
                                                                               i))))
                                  (wasm/when d (wasm/return d))
                                  (wasm/set! i (wasm/+ i 1))
                                  (wasm/br l)))
                    (wasm/- al bl)))
                ;; the `var` row of key [kp, kp+kl), or 0 — a binary search, (key, kind 7, n 255) being the row's sort key
                (wasm/defn- vt_find [kp kl]
                  (wasm/let [t 0
                             rows 0
                             pool 0
                             lo 0
                             hi 0
                             mid 0
                             r 0
                             c 0]
                    (wasm/set! t (vt_root))
                    (wasm/when (wasm/zero? t) (wasm/return 0))
                    (wasm/set! rows (wasm/+ t (wasm/i32-load t :offset 20)))
                    (wasm/set! pool (wasm/+ t (wasm/i32-load t :offset 32)))
                    (wasm/set! hi (wasm/i32-load t :offset 16))
                    (wasm/block d
                                (wasm/loop l
                                  (wasm/br-if d (wasm/>=u lo hi))
                                  (wasm/set! mid (wasm/shr-u (wasm/+ lo hi) 1))
                                  (wasm/set! r (wasm/+ rows (wasm/* mid 24)))
                                  (wasm/set! c
                                             (vt_cmp (wasm/+ pool
                                                             (wasm/i32-load r))
                                                     (wasm/i32-load16-u r
                                                                        :offset
                                                                        4)
                                                     kp kl))
                                  (wasm/when (wasm/zero? c)
                                    (wasm/set! c
                                               (wasm/- (wasm/i32-load8-u r
                                                                         :offset
                                                                         6) 7)))
                                  (wasm/when (wasm/zero? c)
                                    (wasm/set! c
                                               (wasm/- (wasm/i32-load8-u r
                                                                         :offset
                                                                         7) 255)))
                                  (wasm/if (wasm/< c 0)
                                    (wasm/set! lo (wasm/+ mid 1))
                                    (wasm/set! hi mid))
                                  (wasm/br l)))
                    (wasm/when (wasm/>=u lo (wasm/i32-load t :offset 16))
                      (wasm/return 0))
                    (wasm/set! r (wasm/+ rows (wasm/* lo 24)))
                    (wasm/when (wasm/not= (wasm/i32-load8-u r :offset 6) 7)
                      (wasm/return 0))
                    (wasm/when (vt_cmp (wasm/+ pool (wasm/i32-load r))
                                       (wasm/i32-load16-u r :offset 4) kp kl)
                      (wasm/return 0))
                    r))
                ;; the `var` row of string $s's bytes, or 0
                (wasm/defn- vt_hit [s]
                  (wasm/when (wasm/zero? (kernel/string_is_string s))
                    (wasm/return 0))
                  (vt_find (kernel/string_bytes_off s) (kernel/string_length s)))
                ;; the first `var` row of a language namespace whose key's tail after a '/' is [bp, bp+bl) — vr-get-tail's rule — or 0
                (wasm/defn- vt_tail [bp bl]
                  (wasm/let [t 0
                             rows 0
                             pool 0
                             i 0
                             r 0
                             kl 0
                             kp 0]
                    (wasm/set! t (vt_root))
                    (wasm/when (wasm/zero? t) (wasm/return 0))
                    (wasm/set! rows (wasm/+ t (wasm/i32-load t :offset 20)))
                    (wasm/set! pool (wasm/+ t (wasm/i32-load t :offset 32)))
                    (wasm/block d
                                (wasm/loop l
                                  (wasm/br-if d
                                              (wasm/>=u i
                                                        (wasm/i32-load t :offset
                                                                       16)))
                                  (wasm/set! r (wasm/+ rows (wasm/* i 24)))
                                  (wasm/set! kl (wasm/i32-load16-u r :offset 4))
                                  (wasm/when
                                    (wasm/bit-and (wasm/= (wasm/i32-load8-u r
                                                                            :offset
                                                                            6) 7)
                                                  (wasm/>u kl bl))
                                    (wasm/set! kp
                                               (wasm/+ pool (wasm/i32-load r)))
                                    (wasm/when
                                      (wasm/bit-and (wasm/= (wasm/i32-load8-u (wasm/+ kp (wasm/- (wasm/- kl bl) 1))) 47)
                                                    (lang_key_p kp kl))
                                      (wasm/when (wasm/zero? (vt_cmp (wasm/+ kp
                                                                             (wasm/-
                                                                               kl
                                                                               bl))
                                                                     bl bp bl))
                                        (wasm/return r))))
                                  (wasm/set! i (wasm/+ i 1))
                                  (wasm/br l)))
                    0))
                ;; row $r's value, built on its first read (a fn row: clo0 over the member's interned name), cached in the registry under the row's
                ;; key (a fn value's cid; else the key's interned leaf) so every later read hits by identity
                ;; slot `var.value` (vs/docs/abi.md): its clo0 mints a var row's `extra`
                (wasm/defn vt_val
                  {:export "var-value"}
                  [r]
                  (wasm/let [t 0
                             x 0
                             k 0
                             v 0
                             e 0]
                    (wasm/set! t (vt_root))
                    (wasm/set! x (wasm/i32-load r :offset 20))
                    ;; this hand-out is a read like any other (THE READ): the value it answers is kept by the reader's scope,
                    ;; under a pin taken before vr_set publishes it, so a write that replaces it at once cannot free it first
                    (wasm/set! e (kernel/retire_begin_read))
                    (wasm/when (wasm/= (wasm/i32-load8-u r :offset 15) 2)
                      (wasm/set! v (kernel/tally_scope_keep (vr_set x (closures/clo0 x))))
                      (wasm/when (wasm/>= e 0) (wasm/drop (kernel/retire_end_read e)))
                      (wasm/return v))
                    (wasm/set! k
                               (kernel/string_intern (wasm/+ (wasm/+ t
                                                                     (wasm/i32-load t
                                                                       :offset
                                                                       32))
                                                             (wasm/i32-load r))
                                                     (wasm/i32-load16-u r
                                                                        :offset
                                                                        4)))
                    (wasm/when (wasm/<= k 0) (wasm/unreachable))
                    (wasm/set! v (runtime/runtime_box_i32 x))
                    (wasm/when (wasm/= (wasm/i32-load8-u r :offset 15) 1)
                      (wasm/set! v (program/katom v)))
                    (wasm/set! v (kernel/tally_scope_keep (vr_set k v)))
                    (wasm/when (wasm/>= e 0) (wasm/drop (kernel/retire_end_read e)))
                    v))
                ;; vr-cached past its one pass (P, 2026-12-25): the read as it was, for a keyed slab, a cache not made yet, an
                ;; entry another name holds and a root being written now
                (wasm/defn- vr_cached_g [s]
                  (wasm/let [x 0]
                    (wasm/when (kernel/bnd_n) (wasm/return 0))
                    (wasm/set! x (vr_cached s))
                    (wasm/when (wasm/zero? x) (wasm/return 0))
                    (vr_root x)))))
