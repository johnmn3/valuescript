;; core.vs — KERNEL stratum: type-byte dispatch + value codec in one
;; standalone module (core.wasm). Its value ABI is the SHIPPED one
;; (vs/docs/abi.md) — do not modernize it backwards.
;;
;; NOT src/vs/core.vs (the language implementation). This is the
;; kernel-layer module that ships as its own core.wasm, instantiated by
;; the host against the kernel's exports (Slab.getCoreWasm in
;; src/vs/kernel_runtime.vs — the import object built there is the
;; binding contract).
;;
;; ── Module shape ──────────────────────────────────────────────────
;;
;; Standalone module (like runtime_module.vs / field_bn254_module.vs)
;; but self-contained: this file defines both `body` and `module-form`
;; so vs-to-wat.vs can transpile it directly:
;;
;;   vs --no-cache src/vs/kernel/wasm/vs-to-wat.vs \
;;     src/vs/kernel/wasm/core.vs /tmp/core.wat
;;
;; then wat → wasm via wabt with multi-memory enabled.
;;
;; Imports two memories: env.memory (`data` — the kernel slab) and
;; env.scratch (`scratch` — the host's staging memory). Kernel
;; collection I/O happens entirely in $data; the
;; PUBLIC core_* ABI takes key/val bytes staged by the
;; host in $scratch, copies them into core's own $data staging band,
;; and calls the kernel fns with $data offsets. The codec
;; (core_encode_* / core_decode_*) operates on $scratch only — it
;; matches eve's serializer wire format byte-for-byte
;; ([0xEE][0xDB][tag][payload…]; see the tag table below), which is
;; the shipped value ABI the host dispatch layer (kernel_dispatch.vs)
;; round-trips through serializeValue/deserializeValue.
;;
;; ── Type-byte dispatch ────────────────────────────────────────────
;;
;; core_count / core_is_* / core_conj / … dispatch on the single byte
;; at root+0: the first byte of each module's placeholder type-CID
;; (the i64 *_CID_LO constants written by every init_*_root_block):
;;
;;   0x99  HAMT map    (hamt.vs MAP_ROOT_CID_LO  0x9999…)
;;   0x55  Vec         (vec.vs  VEC_ROOT_CID_LO  0x5555…)
;;   0x11  List        (list.vs LIST_ROOT_CID_LO 0x1111…)
;;   0xFF  Sorted map  (rb.vs   SORTED_MAP_CID_LO 0xFFFF… = -1)
;;
;; FENCE NOTE: the byte at +0 (not the eve type-tag at +256) is used
;; deliberately — it is the only discriminator that reads INSIDE an
;; arbitrary small block (the gate pokes a 32-B block's byte 0 and
;; expects deterministic "unknown"). If the off-0 placeholders are ever
;; retired in favor of the off-256 type-tag (see vec.vs's header), this
;; dispatch (and the unknown-block probe) must migrate with it in the
;; same commit.
;;
;; ── Vec and list elements are BLOCKS (ExtCID v3, R2 / R9) ─────────
;;
;; A collection names its elements; it never holds a value in a slot.
;; core_conj / core_assoc_n (Vec) and core_conj (List) turn the host's
;; staged wire value into a kernel block first (core_elem_block: nil →
;; a NIL block, a boolean → a BOOL block, an int32 → a box_i32 block, a
;; float64 → a FLOAT64 block, a string → the interned string, a ':'-led
;; string → a KEYWORD block over the interned name; a typed array, a
;; bigint or a ref → 0, "unsupported"), then conj it BY REFERENCE
;; (vec_conj_off / list_conj_ref) or assoc it through a slot slot_store
;; writes at CORE_VEC_IN. The module therefore imports the allocator, the
;; value-block stampers and the string interner.
;;
;; ── Uniform read shape ────────────────────────────────────────────
;;
;; Readers return a $data offset whose first i32 is vlen, followed by
;; the value bytes ("$data out-pair"):
;;   - a vec or list element → its block serialized back to the eve
;;     wire (eve.vs serialize_value_write) at CORE_FIRST_STAGE+4, vlen
;;     at CORE_FIRST_STAGE (core_elem_out);
;;   - core_get publishes (val_off in $data) as the return value and
;;     vlen as an i32 at $scratch[CORE_HAMT_OUT_VLEN], uniform for
;;     HAMT and sorted-map; miss → -1.
;;
;; ── $data staging band ────────────────────────────────────────────
;;
;; Claims 20480..22559 in the slab-header band (0..65535). Nearest
;; neighbors: EVE_METHOD_NAME_REG_ROOT 15792, the host Slab's _SCRATCH_*
;; slots 16384..17183 (kernel_runtime.vs), field_bn254 constants from
;; 25600 (kernel_runtime.vs -FIELD-CONST-OFF). The 17184..25599 gap
;; carries no other kernel global; core takes the middle of it.
;;
;;   20480  CORE_KEY_STAGE    512 B  key bytes ($scratch → $data)
;;   20992  CORE_VAL_STAGE    512 B  val bytes ($scratch → $data)
;;   21504  CORE_HASH_STAGE    16 B  xxh3_128 output
;;   21520  CORE_OUT_STAGE      8 B  hm_get / rb_get out-pair
;;   21528  CORE_FLAG_STAGE     4 B  added/removed flag
;;   21536  CORE_VEC_IN        64 B  a slot slot_store writes (core_assoc_n)
;;   21792  CORE_VEC_OUT       64 B  vec_nth output (readers)
;;   22048  CORE_FIRST_STAGE  512 B  an element's [vlen][bytes] pair
;;
;; The returned staging pointer (CORE_FIRST_STAGE) is valid until the
;; next core_* call on the same slab — same liveness contract as the
;; host Slab's _SCRATCH_* slots. Builders fully overwrite their staging
;; before use (CLAUDE.md §12).
;;
;; ── Wire-format tag table (eve's serializer) ──────────────────────
;;
;;   header [0xEE][0xDB][tag], then:
;;   0x01 FALSE / 0x02 TRUE                    (3 B total)
;;   0x03 INT32         + i32 LE               (7 B)
;;   0x04 FLOAT64       + f64 LE               (11 B)
;;   0x05 STRING_SHORT  + len:u8 + bytes       (4+len)
;;   0x06 STRING_LONG   + len:u32 LE + bytes   (7+len)
;;   0x07 TYPED_ARRAY   + elem:u8 + count:u32 LE + data (8+byteLen)
;;   0x80 BIGINT        + len:u8 + ASCII decimal (4+len)
;;   nil encodes to 0 bytes; core_decode_tag(p, 0) → 0 (TAG_NIL).
;;   refs: core_encode_ref copies the value-ABI Ref — the block's 64-B
;;   core (FORMAT.md §2.1) — ($data → $scratch) verbatim, no header
;;   (opaque); its width is core_extcid_size() = EXTCID_CORE.
;;
;; These wire tags are DISTINCT from the kernel-internal serial.vs
;; tags (TAG_INT32=3-no-magic etc.) — serial.vs's header documents the
;; split. Globals here carry a WIRE_/CORE_ prefix so a splice
;; into kernel.vs could not collide with serial.vs/list.vs names.

(ns vs.kernel.wasm.core {:vs/lang true})

(def body
  '[
     ;; ============================================================
     ;; Imports — memories first (data = memory 0, scratch = 1),
     ;; then the kernel exports core dispatches onto. The import
     ;; object (gate test + Slab.getCoreWasm) provides a superset
     ;; (hm_dump_kv, rb_dump_kv, rb_node_val_off, rb_node_val_len
     ;; stay unimported — nothing here walks entries).
     ;; ============================================================
     (wasm/import env/memory  :memory 1 32768 :shared :as data)
     (wasm/import env/scratch :memory 1 16 :shared :as scratch)

     ;; hamt.vs — hm_get writes (val_off, val_len) to out_off on hit
     ;; (hamt.vs:358); hm_assoc/hm_dissoc take a pre-hashed key
     ;; (xxh3_128 of the canonical key bytes) + $data key/val spans
     ;; and return the new root or a negative sentinel.
     (wasm/import hamt/hm_count  [:i32] :- :i32)
     (wasm/import hamt/hm_create [] :- :i32)
     (wasm/import hamt/hm_get    [:i32 :i32 :i32 :i32 :i32] :- :i32)
     (wasm/import hamt/hm_assoc  [:i32 :i32 :i32 :i32 :i32 :i32 :i32] :- :i32)
     (wasm/import hamt/hm_dissoc [:i32 :i32 :i32 :i32 :i32] :- :i32)
     ;; xxhash.vs:556 — xxh3_128(data_off, len, out_off), all $data.
     (wasm/import xxhash/xxh3_128 [:i32 :i32 :i32] :- :none)
     ;; vec.vs — vec_conj_off conjs a block by reference; vec_assoc_n
     ;; takes a staged slot; vec_nth copies the element's slot to out_off
     ;; (0 ok, -1 oob); vec_pop returns -1 on empty.
     (wasm/import vec/vec_count    [:i32] :- :i32)
     (wasm/import vec/vec_create   [] :- :i32)
     (wasm/import vec/vec_nth      [:i32 :i32 :i32] :- :i32)
     (wasm/import vec/vec_conj_off [:i32 :i32] :- :i32)
     (wasm/import vec/vec_pop      [:i32] :- :i32)
     (wasm/import vec/vec_assoc_n  [:i32 :i32 :i32] :- :i32)
     ;; list.vs — list_conj_ref conses a block by reference; list_node_ref
     ;; answers the block a node names; list_rest returns a fresh root.
     (wasm/import list/list_count    [:i32] :- :i32)
     (wasm/import list/list_create   [] :- :i32)
     (wasm/import list/list_conj_ref [:i32 :i32] :- :i32)
     (wasm/import list/list_head_off [:i32] :- :i32)
     (wasm/import list/list_node_ref [:i32] :- :i32)
     (wasm/import list/list_rest     [:i32] :- :i32)
     ;; the element blocks: the allocator, the value-block stampers, the
     ;; string interner, the slot writer and the block → eve-wire writer.
     (wasm/import alloc/alloc_block            [:i32] :- :i32)
     (wasm/import eve/eve_int32_cid             [:i32] :- :none)
     (wasm/import eve/eve_nil_cid               [:i32] :- :none)
     (wasm/import eve/eve_bool_cid              [:i32 :i32] :- :none)
     (wasm/import eve/slot_store                [:i32 :i32] :- :none)
     (wasm/import eve/serialize_value_write     [:i32 :i32] :- :i32)
     (wasm/import string/string_intern          [:i32 :i32] :- :i32)
     (wasm/import string/string_to_keyword      [:i32] :- :i32)
     ;; rb.vs — byte-lex sorted map; same out-pair shape as hm_get.
     (wasm/import rb/rb_count  [:i32] :- :i32)
     (wasm/import rb/rb_create [] :- :i32)
     (wasm/import rb/rb_get    [:i32 :i32 :i32 :i32] :- :i32)
     (wasm/import rb/rb_assoc  [:i32 :i32 :i32 :i32 :i32 :i32] :- :i32)
     (wasm/import rb/rb_dissoc [:i32 :i32 :i32 :i32] :- :i32)

     ;; ============================================================
     ;; Dispatch bytes — placeholder-CID first bytes at root+0 (see
     ;; header FENCE NOTE).
     ;; ============================================================
     (wasm/global CORE_TB_MAP  153)   ;; 0x99 hamt.vs MAP_ROOT_CID_LO
     (wasm/global CORE_TB_VEC   85)   ;; 0x55 vec.vs  VEC_ROOT_CID_LO
     (wasm/global CORE_TB_LIST  17)   ;; 0x11 list.vs LIST_ROOT_CID_LO
     (wasm/global CORE_TB_RB   255)   ;; 0xFF rb.vs   SORTED_MAP_CID_LO

     ;; ============================================================
     ;; $data staging band (claim documented in the header).
     ;; ============================================================
     (wasm/global CORE_KEY_STAGE   20480)
     (wasm/global CORE_VAL_STAGE   20992)
     (wasm/global CORE_STAGE_CAP     512)
     (wasm/global CORE_HASH_STAGE  21504)
     (wasm/global CORE_OUT_STAGE   21520)
     (wasm/global CORE_FLAG_STAGE  21528)
     (wasm/global CORE_VEC_IN      21536)
     (wasm/global CORE_VEC_OUT     21792)
     (wasm/global CORE_FIRST_STAGE 22048)
     ;; The FLOAT64 value block's type-CID (eve.vs EVE_FLOAT64_CID_LO/HI — this module is assembled apart and
     ;; cannot read eve.vs's globals; the stamp is a type-CID, not an ExtCID layout constant).
     (wasm/global CORE_FLOAT64_CID_LO :- :i64 -651061555542690058N)   ;; 0xF6F6F6F6F6F6F6F6
     (wasm/global CORE_FLOAT64_CID_HI :- :i64 -795741901218843404N)   ;; 0xF4F4F4F4F4F4F4F4
     ;; vlen publish slot in $scratch for core_get (gate contract:
     ;; "vlen published at CORE_HAMT_OUT_VLEN (= 660; was 62200 inside W7DBG ring)").
     (wasm/global CORE_HAMT_OUT_VLEN 660)

     ;; ============================================================
     ;; Wire-format constants (eve serializer tags — see header).
     ;; ============================================================
     (wasm/global WIRE_MAGIC_0 238)   ;; 0xEE
     (wasm/global WIRE_MAGIC_1 219)   ;; 0xDB
     (wasm/global WIRE_TAG_NIL          0)
     (wasm/global WIRE_TAG_FALSE        1)
     (wasm/global WIRE_TAG_TRUE         2)
     (wasm/global WIRE_TAG_INT32        3)
     (wasm/global WIRE_TAG_FLOAT64      4)
     (wasm/global WIRE_TAG_STRING_SHORT 5)
     (wasm/global WIRE_TAG_STRING_LONG  6)
     (wasm/global WIRE_TAG_TYPED_ARRAY  7)
     (wasm/global WIRE_TAG_BIGINT     128)
     ;; The value-ABI Ref is the block's 64-B core (FORMAT.md §2.1). This module is assembled apart from kernel.vs,
     ;; so it carries extcid.vs's EXTCID_CORE as the equal copy scripts/check-extcid-consts admits (invariant A).
     (wasm/global EXTCID_CORE 64)
     (wasm/global EXTCID_INNER_OFF 16)

     ;; ============================================================
     ;; Private helpers
     ;; ============================================================

     ;; Dispatch discriminator — the placeholder-CID first byte.
     (wasm/defn- core_type_byte [root]
       (wasm/i32-load8-u root :memory data))

     ;; Copy key/val bytes from the host's $scratch staging into
     ;; core's $data band so kernel fns (which read $data only) can
     ;; consume them. Caller has already cap-checked the length.
     (wasm/defn- core_stage_key {:return :none} [src len]
       (wasm/when (wasm/zero? len) (wasm/return))
       (wasm/memory-copy (wasm/global-get CORE_KEY_STAGE) src len
                      :dst-memory data :src-memory scratch))

     (wasm/defn- core_stage_val {:return :none} [src len]
       (wasm/when (wasm/zero? len) (wasm/return))
       (wasm/memory-copy (wasm/global-get CORE_VAL_STAGE) src len
                      :dst-memory data :src-memory scratch))

     ;; core_elem_block(val_off, val_len) — the host's staged eve-wire value ($scratch) as a kernel BLOCK in $data
     ;; (header §elements); 0 for a value no block here represents, a negative on allocation failure.
     (wasm/defn- core_elem_block [val_off val_len]
       (wasm/let [tag :- :i32 0
               b :- :i32 0
               n :- :i32 0
               p :- :i32 0]
         (wasm/when (wasm/zero? val_len)                                   ;; nil encodes to 0 bytes
           (wasm/set! b (alloc/alloc_block 2))
           (wasm/when (wasm/< b 0) (wasm/return b))
           (eve/eve_nil_cid b)
           (wasm/return b))
         (wasm/when (wasm/<u val_len 3) (wasm/return 0))
         (wasm/set! tag (wasm/i32-load8-u (wasm/+ val_off 2) :memory scratch))
         (wasm/when (wasm/bit-or (wasm/= tag (wasm/global-get WIRE_TAG_FALSE)) (wasm/= tag (wasm/global-get WIRE_TAG_TRUE)))
           (wasm/set! b (alloc/alloc_block 2))
           (wasm/when (wasm/< b 0) (wasm/return b))
           (eve/eve_bool_cid (wasm/= tag (wasm/global-get WIRE_TAG_TRUE)) b)
           (wasm/return b))
         (wasm/when (wasm/= tag (wasm/global-get WIRE_TAG_INT32))
           (wasm/set! b (alloc/alloc_block 3))
           (wasm/when (wasm/< b 0) (wasm/return b))
           (eve/eve_int32_cid b)
           (wasm/i32-store (wasm/+ b 16) (wasm/i32-load (wasm/+ val_off 3) :memory scratch) :memory data)
           (wasm/return b))
         (wasm/when (wasm/= tag (wasm/global-get WIRE_TAG_FLOAT64))
           (wasm/set! b (alloc/alloc_block 3))
           (wasm/when (wasm/< b 0) (wasm/return b))
           (wasm/i64-store b (wasm/global-get CORE_FLOAT64_CID_LO) :memory data)
           (wasm/i64-store (wasm/+ b 8) (wasm/global-get CORE_FLOAT64_CID_HI) :memory data)
           (wasm/i64-store (wasm/+ b 16) (wasm/i64-load (wasm/+ val_off 3) :memory scratch) :memory data)
           (wasm/return b))
         (wasm/when (wasm/bit-or (wasm/= tag (wasm/global-get WIRE_TAG_STRING_SHORT))
                                 (wasm/= tag (wasm/global-get WIRE_TAG_STRING_LONG)))
           (wasm/if (wasm/= tag (wasm/global-get WIRE_TAG_STRING_SHORT))
             (wasm/do (wasm/set! n (wasm/i32-load8-u (wasm/+ val_off 3) :memory scratch))
                      (wasm/set! p (wasm/+ val_off 4)))
             (wasm/do (wasm/set! n (wasm/i32-load (wasm/+ val_off 3) :memory scratch))
                      (wasm/set! p (wasm/+ val_off 7))))
           (wasm/when (wasm/>u n (wasm/global-get CORE_STAGE_CAP)) (wasm/return 0))
           (core_stage_val p n)
           ;; a ':'-led payload is a keyword: its block over the interned name (eve's string form carries the lead byte)
           (wasm/when (wasm/bit-and (wasm/>=u n 2)
                                    (wasm/= (wasm/i32-load8-u (wasm/global-get CORE_VAL_STAGE) :memory data) 58))
             (wasm/set! b (string/string_intern (wasm/+ (wasm/global-get CORE_VAL_STAGE) 1) (wasm/- n 1)))
             (wasm/when (wasm/< b 0) (wasm/return b))
             (wasm/return (string/string_to_keyword b)))
           (wasm/return (string/string_intern (wasm/global-get CORE_VAL_STAGE) n)))
         0))

     ;; core_elem_out(blk) — the element block blk as the uniform [vlen][bytes] pair at CORE_FIRST_STAGE: its eve wire
     ;; form (eve.vs serialize_value_write). 0 for no block or one the serializer does not write.
     (wasm/defn- core_elem_out [blk]
       (wasm/let [n :- :i32 0]
         (wasm/when (wasm/<= blk 0) (wasm/return 0))
         (wasm/set! n (eve/serialize_value_write blk (wasm/+ (wasm/global-get CORE_FIRST_STAGE) 4)))
         (wasm/when (wasm/< n 0) (wasm/return 0))
         (wasm/i32-store (wasm/global-get CORE_FIRST_STAGE) n :memory data)
         (wasm/global-get CORE_FIRST_STAGE)))

     ;; core_vec_elt(root, idx) — the element at idx as the uniform pair (the block its slot names); 0 for oob or
     ;; an empty slot — the gate's miss contract.
     (wasm/defn- core_vec_elt [root idx]
       (wasm/when (wasm/< (vec/vec_nth root idx (wasm/global-get CORE_VEC_OUT)) 0) (wasm/return 0))
       (core_elem_out (wasm/i32-load (wasm/+ (wasm/global-get CORE_VEC_OUT) (wasm/global-get EXTCID_INNER_OFF))
                                     :memory data)))

     ;; Shared post-processing for core_get's two arms: publish vlen
     ;; to $scratch[CORE_HAMT_OUT_VLEN], return val_off; miss → -1.
     (wasm/defn- core_get_publish [found]
       (wasm/when (wasm/zero? found) (wasm/return -1))
       (wasm/let [voff :- :i32
                 (wasm/i32-load (wasm/global-get CORE_OUT_STAGE) :memory data)
               vlen :- :i32
                 (wasm/i32-load (wasm/+ (wasm/global-get CORE_OUT_STAGE) 4)
                             :memory data)]
         (wasm/i32-store (wasm/global-get CORE_HAMT_OUT_VLEN) vlen
                      :memory scratch)
         voff))

     ;; Wire header writer — [0xEE][0xDB][tag] at $scratch[dst].
     (wasm/defn- wire_header {:return :none} [dst tag]
       (wasm/i32-store8 dst (wasm/global-get WIRE_MAGIC_0) :memory scratch)
       (wasm/i32-store8 (wasm/+ dst 1) (wasm/global-get WIRE_MAGIC_1)
                     :memory scratch)
       (wasm/i32-store8 (wasm/+ dst 2) tag :memory scratch))

     ;; ============================================================
     ;; Public: dispatch surface
     ;; ============================================================

     ;; core_count — count of any recognized collection root; -1 for
     ;; an unrecognized type byte.
     (wasm/defn core_count [root]
       (wasm/let [tb :- :i32 (core_type_byte root)]
         (wasm/when (wasm/= tb (wasm/global-get CORE_TB_MAP))
           (wasm/return (hamt/hm_count root)))
         (wasm/when (wasm/= tb (wasm/global-get CORE_TB_VEC))
           (wasm/return (vec/vec_count root)))
         (wasm/when (wasm/= tb (wasm/global-get CORE_TB_LIST))
           (wasm/return (list/list_count root)))
         (wasm/when (wasm/= tb (wasm/global-get CORE_TB_RB))
           (wasm/return (rb/rb_count root)))
         -1))

     ;; Type predicates — 1/0 on the dispatch byte.
     (wasm/defn core_is_map [root]
       (wasm/= (core_type_byte root) (wasm/global-get CORE_TB_MAP)))
     (wasm/defn core_is_vec [root]
       (wasm/= (core_type_byte root) (wasm/global-get CORE_TB_VEC)))
     (wasm/defn core_is_list [root]
       (wasm/= (core_type_byte root) (wasm/global-get CORE_TB_LIST)))
     (wasm/defn core_is_sorted_map [root]
       (wasm/= (core_type_byte root) (wasm/global-get CORE_TB_RB)))

     ;; Constructors — direct pass-throughs (the kernel fns stamp the
     ;; placeholder CIDs + type-tags and seal).
     (wasm/defn core_create_map [] (hamt/hm_create))
     (wasm/defn core_create_vec [] (vec/vec_create))
     (wasm/defn core_create_list [] (list/list_create))
     (wasm/defn core_create_sorted_map [] (rb/rb_create))

     ;; core_conj — Vec append or List prepend of the staged value as its
     ;; block (core_elem_block), by reference. Anything else (or a value
     ;; no block represents) → 0.
     (wasm/defn core_conj [root val_off val_len]
       (wasm/let [tb :- :i32 (core_type_byte root)
               blk :- :i32 0]
         (wasm/when (wasm/bit-or (wasm/= tb (wasm/global-get CORE_TB_VEC))
                                 (wasm/= tb (wasm/global-get CORE_TB_LIST)))
           (wasm/set! blk (core_elem_block val_off val_len))
           (wasm/when (wasm/<= blk 0) (wasm/return 0))
           (wasm/when (wasm/= tb (wasm/global-get CORE_TB_VEC))
             (wasm/return (vec/vec_conj_off root blk)))
           (wasm/return (list/list_conj_ref root blk)))
         0))

     ;; core_rest — List tail (fresh root). Non-list → 0.
     (wasm/defn core_rest [root]
       (wasm/when (wasm/not= (core_type_byte root) (wasm/global-get CORE_TB_LIST))
         (wasm/return 0))
       (list/list_rest root))

     ;; core_pop — Vec without its last element. Non-vec → 0.
     ;; (vec_pop's own -1-on-empty passes through.)
     (wasm/defn core_pop [root]
       (wasm/when (wasm/not= (core_type_byte root) (wasm/global-get CORE_TB_VEC))
         (wasm/return 0))
       (vec/vec_pop root))

     ;; core_assoc_n — Vec indexed replace: the staged value's block named
     ;; by the slot slot_store writes at CORE_VEC_IN. Non-vec (or a value no
     ;; block represents) → 0; vec_assoc_n's -1 on oob passes through.
     (wasm/defn core_assoc_n [root idx val_off val_len]
       (wasm/let [blk :- :i32 0]
         (wasm/when (wasm/not= (core_type_byte root) (wasm/global-get CORE_TB_VEC))
           (wasm/return 0))
         (wasm/set! blk (core_elem_block val_off val_len))
         (wasm/when (wasm/<= blk 0) (wasm/return 0))
         (eve/slot_store (wasm/global-get CORE_VEC_IN) blk)
         (vec/vec_assoc_n root idx (wasm/global-get CORE_VEC_IN))))

     ;; core_assoc — HAMT (hash + assoc) or sorted-map (byte-lex
     ;; assoc). Key/val bytes arrive in $scratch; staged to $data.
     ;; Anything else → 0.
     (wasm/defn core_assoc [root key_off key_len val_off val_len]
       (wasm/let [tb :- :i32 (core_type_byte root)]
         (wasm/when (wasm/>u key_len (wasm/global-get CORE_STAGE_CAP))
           (wasm/return 0))
         (wasm/when (wasm/>u val_len (wasm/global-get CORE_STAGE_CAP))
           (wasm/return 0))
         (wasm/when (wasm/= tb (wasm/global-get CORE_TB_MAP))
           (core_stage_key key_off key_len)
           (core_stage_val val_off val_len)
           (xxhash/xxh3_128 (wasm/global-get CORE_KEY_STAGE) key_len
                            (wasm/global-get CORE_HASH_STAGE))
           (wasm/return (hamt/hm_assoc root (wasm/global-get CORE_HASH_STAGE)
                                    (wasm/global-get CORE_KEY_STAGE) key_len
                                    (wasm/global-get CORE_VAL_STAGE) val_len
                                    (wasm/global-get CORE_FLAG_STAGE))))
         (wasm/when (wasm/= tb (wasm/global-get CORE_TB_RB))
           (core_stage_key key_off key_len)
           (core_stage_val val_off val_len)
           (wasm/return (rb/rb_assoc root (wasm/global-get CORE_KEY_STAGE) key_len
                                  (wasm/global-get CORE_VAL_STAGE) val_len
                                  (wasm/global-get CORE_FLAG_STAGE))))
         0))

     ;; core_get — uniform map read for HAMT + sorted-map: hit →
     ;; value-bytes offset in $data (positive), vlen published at
     ;; $scratch[62200]; miss / non-map → -1.
     (wasm/defn core_get [root key_off key_len]
       (wasm/let [tb :- :i32 (core_type_byte root)
               found :- :i32 0]
         (wasm/when (wasm/>u key_len (wasm/global-get CORE_STAGE_CAP))
           (wasm/return -1))
         (wasm/when (wasm/= tb (wasm/global-get CORE_TB_MAP))
           (core_stage_key key_off key_len)
           (xxhash/xxh3_128 (wasm/global-get CORE_KEY_STAGE) key_len
                            (wasm/global-get CORE_HASH_STAGE))
           (wasm/set! found (hamt/hm_get root (wasm/global-get CORE_HASH_STAGE)
                                      (wasm/global-get CORE_KEY_STAGE) key_len
                                      (wasm/global-get CORE_OUT_STAGE)))
           (wasm/return (core_get_publish found)))
         (wasm/when (wasm/= tb (wasm/global-get CORE_TB_RB))
           (core_stage_key key_off key_len)
           (wasm/set! found (rb/rb_get root (wasm/global-get CORE_KEY_STAGE)
                                    key_len (wasm/global-get CORE_OUT_STAGE)))
           (wasm/return (core_get_publish found)))
         -1))

     ;; core_dissoc — HAMT (hash + dissoc) or sorted-map removal.
     ;; Kernel sentinels pass through (hm_dissoc returns the input
     ;; root on a miss, a fresh root on removal, negative on alloc
     ;; failure). Anything else → 0.
     (wasm/defn core_dissoc [root key_off key_len]
       (wasm/let [tb :- :i32 (core_type_byte root)]
         (wasm/when (wasm/>u key_len (wasm/global-get CORE_STAGE_CAP))
           (wasm/return 0))
         (wasm/when (wasm/= tb (wasm/global-get CORE_TB_MAP))
           (core_stage_key key_off key_len)
           (xxhash/xxh3_128 (wasm/global-get CORE_KEY_STAGE) key_len
                            (wasm/global-get CORE_HASH_STAGE))
           (wasm/return (hamt/hm_dissoc root (wasm/global-get CORE_HASH_STAGE)
                                     (wasm/global-get CORE_KEY_STAGE) key_len
                                     (wasm/global-get CORE_FLAG_STAGE))))
         (wasm/when (wasm/= tb (wasm/global-get CORE_TB_RB))
           (core_stage_key key_off key_len)
           (wasm/return (rb/rb_dissoc root (wasm/global-get CORE_KEY_STAGE)
                                   key_len (wasm/global-get CORE_FLAG_STAGE))))
         0))

     ;; core_nth — Vec indexed read → uniform [vlen][bytes] pointer;
     ;; 0 on oob / non-vec (bounds guard rides vec_nth's own check).
     (wasm/defn core_nth [root idx]
       (wasm/when (wasm/not= (core_type_byte root) (wasm/global-get CORE_TB_VEC))
         (wasm/return 0))
       (core_vec_elt root idx))

     ;; core_first — uniform [vlen][bytes] head read for Vec + List (the
     ;; head element's block, core_elem_out); 0 on empty / non-seq.
     (wasm/defn core_first [root]
       (wasm/let [tb :- :i32 (core_type_byte root)
               head :- :i32 0]
         (wasm/when (wasm/= tb (wasm/global-get CORE_TB_VEC))
           (wasm/when (wasm/zero? (vec/vec_count root)) (wasm/return 0))
           (wasm/return (core_vec_elt root 0)))
         (wasm/when (wasm/= tb (wasm/global-get CORE_TB_LIST))
           (wasm/set! head (list/list_head_off root))
           (wasm/when (wasm/zero? head) (wasm/return 0))
           (wasm/return (core_elem_out (list/list_node_ref head))))
         0))

     ;; core_extcid_size — the value-ABI Ref's width: the 64-B core.
     (wasm/defn core_extcid_size []
       (wasm/global-get EXTCID_CORE))

     ;; ============================================================
     ;; Public: wire-format codec ($scratch ⇄ $scratch, except
     ;; encode_ref's $data source). Matches eve's serializer.
     ;; ============================================================

     ;; nil — zero-byte encoding (the eve serializer writes nothing for nil).
     (wasm/defn core_encode_nil [dst]
       0)

     (wasm/defn core_encode_bool [b dst]
       (wire_header dst (wasm/if b (wasm/global-get WIRE_TAG_TRUE)
                               (wasm/global-get WIRE_TAG_FALSE)))
       3)

     (wasm/defn core_encode_int32 [v dst]
       (wire_header dst (wasm/global-get WIRE_TAG_INT32))
       (wasm/i32-store (wasm/+ dst 3) v :memory scratch)
       7)

     (wasm/defn core_encode_f64 [v :- :f64 dst :- :i32]
       (wire_header dst (wasm/global-get WIRE_TAG_FLOAT64))
       (wasm/f64-store (wasm/+ dst 3) v :memory scratch)
       11)

     (wasm/defn core_encode_string_short [src len dst]
       (wire_header dst (wasm/global-get WIRE_TAG_STRING_SHORT))
       (wasm/i32-store8 (wasm/+ dst 3) len :memory scratch)
       (wasm/when len
         (wasm/memory-copy (wasm/+ dst 4) src len
                        :dst-memory scratch :src-memory scratch))
       (wasm/+ 4 len))

     (wasm/defn core_encode_string_long [src len dst]
       (wire_header dst (wasm/global-get WIRE_TAG_STRING_LONG))
       (wasm/i32-store (wasm/+ dst 3) len :memory scratch)
       (wasm/when len
         (wasm/memory-copy (wasm/+ dst 7) src len
                        :dst-memory scratch :src-memory scratch))
       (wasm/+ 7 len))

     ;; BigInt — ASCII decimal payload, same shape as string_short
     ;; (len:u8; the eve serializer caps BigInt decimals under 256 chars).
     (wasm/defn core_encode_bigint [src len dst]
       (wire_header dst (wasm/global-get WIRE_TAG_BIGINT))
       (wasm/i32-store8 (wasm/+ dst 3) len :memory scratch)
       (wasm/when len
         (wasm/memory-copy (wasm/+ dst 4) src len
                        :dst-memory scratch :src-memory scratch))
       (wasm/+ 4 len))

     ;; Typed array — [elem_type:u8][count:u32 LE][data bytes].
     ;; `count` is the ELEMENT count; byte_len the payload width.
     (wasm/defn core_encode_typed_array [src elem_type count byte_len dst]
       (wire_header dst (wasm/global-get WIRE_TAG_TYPED_ARRAY))
       (wasm/i32-store8 (wasm/+ dst 3) elem_type :memory scratch)
       (wasm/i32-store (wasm/+ dst 4) count :memory scratch)
       (wasm/when byte_len
         (wasm/memory-copy (wasm/+ dst 8) src byte_len
                        :dst-memory scratch :src-memory scratch))
       (wasm/+ 8 byte_len))

     ;; Ref — opaque copy of the value-ABI Ref, the block's 64-B core,
     ;; from $data (where collection blocks live) into $scratch. No
     ;; header; the receiver knows the width from core_extcid_size.
     (wasm/defn core_encode_ref [extcid_src dst]
       (wasm/memory-copy dst extcid_src (wasm/global-get EXTCID_CORE)
                      :dst-memory scratch :src-memory data)
       (wasm/global-get EXTCID_CORE))

     ;; core_decode_tag — n = 0 is the nil encoding (TAG_NIL = 0);
     ;; otherwise the [0xEE][0xDB] magic must lead or the buffer is
     ;; malformed (-1).
     (wasm/defn core_decode_tag [p n]
       (wasm/when (wasm/zero? n) (wasm/return (wasm/global-get WIRE_TAG_NIL)))
       (wasm/when (wasm/<u n 3) (wasm/return -1))
       (wasm/when (wasm/not= (wasm/i32-load8-u p :memory scratch)
                       (wasm/global-get WIRE_MAGIC_0))
         (wasm/return -1))
       (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ p 1) :memory scratch)
                       (wasm/global-get WIRE_MAGIC_1))
         (wasm/return -1))
       (wasm/i32-load8-u (wasm/+ p 2) :memory scratch))

     (wasm/defn core_decode_bool [p]
       (wasm/= (wasm/i32-load8-u (wasm/+ p 2) :memory scratch)
            (wasm/global-get WIRE_TAG_TRUE)))

     (wasm/defn core_decode_int32 [p]
       (wasm/i32-load (wasm/+ p 3) :memory scratch))

     (wasm/defn core_decode_f64 {:return :f64} [p]
       (wasm/f64-load (wasm/+ p 3) :memory scratch))

     (wasm/defn core_decode_string_short_len [p]
       (wasm/i32-load8-u (wasm/+ p 3) :memory scratch))
     (wasm/defn core_decode_string_short_bytes [p]
       (wasm/+ p 4))

     (wasm/defn core_decode_string_long_len [p]
       (wasm/i32-load (wasm/+ p 3) :memory scratch))
     (wasm/defn core_decode_string_long_bytes [p]
       (wasm/+ p 7))

     (wasm/defn core_decode_bigint_len [p]
       (wasm/i32-load8-u (wasm/+ p 3) :memory scratch))
     (wasm/defn core_decode_bigint_bytes [p]
       (wasm/+ p 4))

     (wasm/defn core_decode_typed_array_elem_type [p]
       (wasm/i32-load8-u (wasm/+ p 3) :memory scratch))
     (wasm/defn core_decode_typed_array_count [p]
       (wasm/i32-load (wasm/+ p 4) :memory scratch))
     (wasm/defn core_decode_typed_array_bytes [p]
       (wasm/+ p 8))

     ;; decode_ref — symmetric identity: the staged copy IS the
     ;; decoded form (opaque bytes); hand the pointer back.
     (wasm/defn core_decode_ref [p]
       p)
   ])

;; vs-to-wat.vs transpiles the ns's `module-form`. Self-contained:
;; nothing splices core/body (core.wasm is a standalone module
;; instantiated by the host); a kernel.vs splice would `require` this
;; ns and splice `body` exactly like the other child modules.
(def module-form
  (apply list (cons 'wasm/module body)))
