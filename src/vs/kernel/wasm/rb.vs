;; rb.vs — left-leaning red-black tree.
;;
;; Persistent sorted-map backed by an LLRB tree. Insert / lookup /
;; delete all run O(log n); every mutation allocates fresh nodes
;; along the rebalance path (no in-place updates per invariant E).
;;
;; Kernel invariants this module keeps:
;;
;;   - every block carries a 16-byte type-CID at off 0 (invariant B).
;;   - a child slot is 64 B (EXTCID_CORE; ExtCID v3 invariant D).
;;   - alloc-then-write-direct; no scratch staging (invariant A).
;;   - rb_get + rb_assoc + rb_dissoc publish results via
;;     caller-provided slab out-buffers (no scratch cookie).
;;
;; Block layout matches list/vec/hamt.vs.
;;
;; Root layout (325 B → class 7 = 576 B):
;;   off   0..255  the own header (EXTCID_OWN; its 64-B core: type-CID, INNER_OFFSET, VERSION 3, FLAGS, SHA @32)
;;   off 256       type-tag = t-rb-root (0x14)
;;   off 257..260  count (i32)
;;   off 261..324  root node slot (64 B, EXTCID_CORE)
;;
;; Node layout (header = 393 B; total = 393 + key_len + 4 + val_len):
;;   off   0..255  the own header (EXTCID_OWN)
;;   off 256       type-tag = T_RB_NODE (0x15)
;;   off 257       color (u8 — 0=BLACK, 1=RED)
;;   off 258       flags (u8 — bit 0 = HAS_VALUE)
;;   off 259..260  pad
;;   off 261..324  left slot (64 B, all-zero = nil)
;;   off 325..388  right slot (64 B)
;;   off 389..392  key_len (i32)
;;   off 393..     key_bytes, then val_len (i32), then val_bytes
;;
;; What the seal covers. seal_block (eve.vs) hashes [type_tag][payload]
;; from off 256; the block's own header (0..255) is never hashed. A root
;; seals RB_ROOT_PAYLOAD (68: count + root node slot, through off
;; 324). A node seals RB_NODE_FIXED_PAYLOAD (140) + key_len + val_len =
;; node_size_of - 257: every byte from the tag through the last value
;; byte — color, flags, pad, both child slots (each imaged by its 32-B
;; SHA, FORMAT.md §2.6: eve.vs _ser_walk),
;; key_len, key, val_len, value. Before 2026-10-07 the constant was 520
;; (val_len uncounted): a node's last 4 bytes — a value's last 4 bytes,
;; all of a value of 4 bytes or fewer — were outside the seal, so sorted
;; maps whose values differed only there sealed alike
;; (test/aegis/kw4_extcid_values_test.js pins the fix).
;;
;; Placeholder CIDs: the init helpers below write
;; SORTED_MAP_CID_LO/HI and RB_NODE_CID_LO/HI at off 0..15, as vec.vs
;; init_vec_root_block does, so eve.vs's verify_invariant_b
;; returns 1. core.vs's type-byte dispatch reads SORTED_MAP_CID_LO's
;; leading byte (0xFF) to recognise a sorted-map root; the patterns
;; are uniform-byte placeholders chosen distinct from the other
;; collections'.
;;

(ns vs.kernel.wasm.rb {:vs/lang true})

(def body
  '[

     ;; Placeholder type-CIDs at off 0..15 (see header for rationale).
     (wasm/global SORTED_MAP_CID_LO :- :i64 -1N)                    ;; 0xFFFF...
     (wasm/global SORTED_MAP_CID_HI :- :i64 1302123111085380114N)   ;; 0x1212...
     (wasm/global RB_NODE_CID_LO    :- :i64 3761688987579986996N)   ;; 0x3434...
     (wasm/global RB_NODE_CID_HI    :- :i64 6221254864074593878N)   ;; 0x5656...

     ;; Root field offsets (+241 from pre-correction).
     (wasm/global RB_ROOT_COUNT_OFF   257)
     (wasm/global RB_ROOT_NODE_OFF    261)
     (wasm/global RB_ROOT_PAYLOAD     68)    ;; count(4) + node slot(EXTCID_CORE)
     (wasm/global RB_ROOT_SIZE        325)

     ;; Node field offsets (+241 from pre-correction).
     (wasm/global RB_COLOR_OFF        257)
     (wasm/global RB_FLAGS_OFF        258)
     (wasm/global RB_LEFT_OFF         261)
     (wasm/global RB_RIGHT_OFF        325)   ;; RB_LEFT_OFF + EXTCID_CORE
     (wasm/global RB_KEYLEN_OFF       389)   ;; RB_RIGHT_OFF + EXTCID_CORE
     (wasm/global RB_KEY_BYTES_OFF    393)
     (wasm/global RB_NODE_HEADER_SIZE 393)
     ;; A node's sealed payload less its key and value bytes:
     ;; color(1) + flags(1) + pad(2) + left_extcid(256) + right_extcid(256)
     ;; + key_len(4) + val_len(4) = 140 (= RB_NODE_HEADER_SIZE + 4 - 257).
     ;; Plus key+val bytes: the whole node (header "What the seal covers").
     (wasm/global RB_NODE_FIXED_PAYLOAD 140)

     ;; Colors + flags.
     (wasm/global RB_BLACK    0)
     (wasm/global RB_RED      1)
     (wasm/global HAS_VALUE_BIT 1)
     ;; The sortedSet is the rb map with
     ;; empty values under its OWN root tag, so readers can tell the two
     ;; apart (eve SORTED_SET_TYPE vs SORTED_MAP_TYPE). Every root minted by
     ;; rb_assoc / rb_dissoc inherits the source root's tag.
     (wasm/global t-rb-set-root 0x17)

     ;; -------- Block init helpers --------

     (wasm/defn- init_rb_root_block {:return :none} [block]
       (init_block_extcid block)
       (wasm/i64-store (wasm/+ block 0) (wasm/global-get SORTED_MAP_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ block 8) (wasm/global-get SORTED_MAP_CID_HI) :memory data)
       (write_block_type_tag block (wasm/global-get t-rb-root)))

     (wasm/defn- init_rb_node_block {:return :none} [block]
       (init_block_extcid block)
       (wasm/i64-store (wasm/+ block 0) (wasm/global-get RB_NODE_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ block 8) (wasm/global-get RB_NODE_CID_HI) :memory data)
       (write_block_type_tag block (wasm/global-get T_RB_NODE)))

     ;; -------- ExtCID helpers (local-in-slab only) --------

     ;; the slot referencing child_block (eve.vs slot_store writes all 64 bytes), or the empty slot — all 64 bytes zero —
     ;; for child_block 0 (nil): written once, whole
     (wasm/defn- rb_write_extcid_local {:return :none} [slot_off child_block]
       (wasm/if child_block
         (slot_store slot_off child_block)
         (wasm/memory-fill slot_off 0 (wasm/global-get EXTCID_CORE) :memory data)))

     (wasm/defn- rb_read_extcid_block [slot_off]
       (wasm/when (wasm/zero? (wasm/bit-and (wasm/i32-load (wasm/+ slot_off (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                            (wasm/global-get EXTCID_F_ACTIVE)))
         (wasm/return 0))
       (eve_slot_child slot_off))

     ;; -------- Public: rb_create + rb_count --------

     (wasm/defn- alloc_rb_root []
       (wasm/let [block :- :i32 (alloc_block 7)]   ;; class 7 = 576 B (fits the 325-B root)
         (wasm/when (wasm/< block 0) (wasm/return block))
         (init_rb_root_block block)
         block))

     ;; alloc_rb_root_like — a fresh root carrying `root`'s tag (map or set).
     (wasm/defn- alloc_rb_root_like [root]
       (wasm/let [block :- :i32 (alloc_rb_root)]
         (wasm/when (wasm/< block 0) (wasm/return block))
         (wasm/when (wasm/= (wasm/i32-load8-u (wasm/+ root 256) :memory data)
                      (wasm/global-get t-rb-set-root))
           (write_block_type_tag block (wasm/global-get t-rb-set-root)))
         block))

     (wasm/defn rb_create []
       (wasm/let [root :- :i32 (alloc_rb_root)]
         (wasm/when (wasm/< root 0) (wasm/return root))
         (wasm/i32-store (wasm/+ root (wasm/global-get RB_ROOT_COUNT_OFF))
                      0 :memory data)
         (wasm/memory-fill (wasm/+ root (wasm/global-get RB_ROOT_NODE_OFF))
                        0 (wasm/global-get EXTCID_CORE) :memory data)
         (seal_block root (wasm/global-get RB_ROOT_PAYLOAD))
         root))

     (wasm/defn rb_count [root]
       (wasm/i32-load (wasm/+ root (wasm/global-get RB_ROOT_COUNT_OFF)) :memory data))

     (wasm/defn- rb_root_node [root]
       (rb_read_extcid_block (wasm/+ root (wasm/global-get RB_ROOT_NODE_OFF))))

     ;; -------- Node field readers --------

     (wasm/defn- node_color [node]
       (wasm/i32-load8-u (wasm/+ node (wasm/global-get RB_COLOR_OFF)) :memory data))

     (wasm/defn- node_has_value [node]
       (wasm/bit-and (wasm/i32-load8-u (wasm/+ node (wasm/global-get RB_FLAGS_OFF))
                                 :memory data)
                  (wasm/global-get HAS_VALUE_BIT)))

     (wasm/defn- node_left [node]
       (rb_read_extcid_block (wasm/+ node (wasm/global-get RB_LEFT_OFF))))

     (wasm/defn- node_right [node]
       (rb_read_extcid_block (wasm/+ node (wasm/global-get RB_RIGHT_OFF))))

     (wasm/defn- node_key_len [node]
       (wasm/i32-load (wasm/+ node (wasm/global-get RB_KEYLEN_OFF)) :memory data))

     (wasm/defn- node_key_off [node]
       (wasm/+ node (wasm/global-get RB_KEY_BYTES_OFF)))

     (wasm/defn- node_val_len [node]
       (wasm/let [klen :- :i32 (node_key_len node)]
         (wasm/i32-load (wasm/+ node (wasm/+ (wasm/global-get RB_KEY_BYTES_OFF) klen))
                     :memory data)))

     (wasm/defn- node_val_off [node]
       (wasm/let [klen :- :i32 (node_key_len node)]
         (wasm/+ node (wasm/+ (wasm/global-get RB_KEY_BYTES_OFF) (wasm/+ klen 4)))))

     (wasm/defn- is_red [node]
       (wasm/when (wasm/zero? node) (wasm/return 0))
       (wasm/if (wasm/= (node_color node) (wasm/global-get RB_RED)) 1 0))

     ;; key_cmp — lexicographic byte comparison; both operands live
     ;; in $data. Returns -1 if a<b, 0 if equal, 1 if a>b.
     (wasm/defn- key_cmp [a_off a_len b_off b_len]
       (wasm/let [i :- :i32 0
               min_len :- :i32 0
               av :- :i32 0
               bv :- :i32 0]
         (wasm/if (wasm/<u a_len b_len)
           (wasm/set! min_len a_len)
           (wasm/set! min_len b_len))
         (wasm/block done
           (wasm/loop cmp
             (wasm/br-if done (wasm/>=u i min_len))
             (wasm/set! av (wasm/i32-load8-u (wasm/+ a_off i) :memory data))
             (wasm/set! bv (wasm/i32-load8-u (wasm/+ b_off i) :memory data))
             (wasm/when (wasm/<u av bv) (wasm/return -1))
             (wasm/when (wasm/>u av bv) (wasm/return 1))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br cmp)))
         (wasm/when (wasm/<u a_len b_len) (wasm/return -1))
         (wasm/when (wasm/>u a_len b_len) (wasm/return 1))
         0))

     ;; -------- rb_get: lookup via in-order BST walk --------

     ;; Signature:
     ;;   rb_get(root, key_off, key_len, out_off) → found?
     ;;
     ;; On hit: writes (val_off, val_len) as two i32s at out_off+0 /
     ;; out_off+4 and returns 1. On miss: returns 0.
     (wasm/defn rb_get [root key_off key_len out_off]
       (wasm/let [node :- :i32 (rb_root_node root)
               c :- :i32 0
               stored_klen :- :i32 0
               stored_koff :- :i32 0
               stored_voff :- :i32 0
               stored_vlen :- :i32 0]
         (wasm/block done
           (wasm/loop walk
             (wasm/br-if done (wasm/zero? node))
             (wasm/set! stored_klen (node_key_len node))
             (wasm/set! stored_koff (node_key_off node))
             (wasm/set! c (key_cmp key_off key_len
                                stored_koff stored_klen))
             (wasm/when (wasm/zero? c)
               (wasm/when (wasm/zero? (node_has_value node)) (wasm/return 0))
               (wasm/set! stored_voff (node_val_off node))
               (wasm/set! stored_vlen (node_val_len node))
               (wasm/i32-store out_off stored_voff :memory data)
               (wasm/i32-store (wasm/+ out_off 4) stored_vlen :memory data)
               (wasm/return 1))
             (wasm/if (wasm/< c 0)
               (wasm/set! node (node_left node))
               (wasm/set! node (node_right node)))
             (wasm/br walk)))
         0))

     ;; ============================================================
     ;; Mutation helpers
     ;; ============================================================

     ;; node_size — byte size of a node block given its key + val lengths.
     (wasm/defn- node_size_of [klen vlen]
       (wasm/+ (wasm/global-get RB_NODE_HEADER_SIZE)
            (wasm/+ klen (wasm/+ 4 vlen))))

     ;; Node block writer: given a freshly-alloc'd block and all the
     ;; layout fields, stamp the full node + seal it. Caller supplies:
     ;;   color (0/1), has_value (0/1)
     ;;   left_ref, right_ref  — block offsets of children (0 = nil)
     ;;   key_src (where to read key bytes from), key_len
     ;;   val_src (where to read val bytes from), val_len
     ;; Sealing happens in this writer, AFTER all
     ;; fields are populated, so the node is content-addressed before
     ;; any parent write_extcid_local can copy its SHA.
     (wasm/defn- write_rb_node {:return :none}
         [block color has_value left_ref right_ref
          key_src key_len val_src val_len]
       (init_rb_node_block block)
       (wasm/i32-store8 (wasm/+ block (wasm/global-get RB_COLOR_OFF))
                     color :memory data)
       (wasm/i32-store8 (wasm/+ block (wasm/global-get RB_FLAGS_OFF))
                     has_value :memory data)
       ;; pad bytes 259..260
       (wasm/i32-store8 (wasm/+ block 259) 0 :memory data)
       (wasm/i32-store8 (wasm/+ block 260) 0 :memory data)
       (rb_write_extcid_local
         (wasm/+ block (wasm/global-get RB_LEFT_OFF)) left_ref)
       (rb_write_extcid_local
         (wasm/+ block (wasm/global-get RB_RIGHT_OFF)) right_ref)
       (wasm/i32-store (wasm/+ block (wasm/global-get RB_KEYLEN_OFF))
                    key_len :memory data)
       (wasm/when key_len
         (wasm/memory-copy (wasm/+ block (wasm/global-get RB_KEY_BYTES_OFF))
                        key_src key_len :memory data))
       (wasm/i32-store (wasm/+ block (wasm/+ (wasm/global-get RB_KEY_BYTES_OFF) key_len))
                    val_len :memory data)
       (wasm/when val_len
         (wasm/memory-copy
           (wasm/+ block (wasm/+ (wasm/global-get RB_KEY_BYTES_OFF)
                           (wasm/+ key_len 4)))
           val_src val_len :memory data))
       ;; Seal: payload covers color(1) + flags(1) + pad(2) +
       ;; left_extcid(256) + right_extcid(256) + key_len(4) +
       ;; key_bytes + val_len(4) + val_bytes
       ;; = RB_NODE_FIXED_PAYLOAD + key_len + val_len
       ;; = node_size_of(key_len, val_len) - 257: through the last value byte.
       (seal_block block (wasm/+ (wasm/global-get RB_NODE_FIXED_PAYLOAD)
                              (wasm/+ key_len val_len))))

     ;; alloc_fresh_node — a RED node with the given kv, no children.
     (wasm/defn- alloc_fresh_node [key_off key_len val_off val_len]
       (wasm/let [total :- :i32 (node_size_of key_len val_len)
               class :- :i32 (size_to_class total)
               block :- :i32 0]
         (wasm/when (wasm/< class 0) (wasm/return -1))
         (wasm/set! block (alloc_block class))
         (wasm/when (wasm/< block 0) (wasm/return block))
         (write_rb_node block (wasm/global-get RB_RED) 1 0 0
                        key_off key_len val_off val_len)
         block))

     ;; clone_node — copy `src` but replace color / left / right.
     ;; `new_left_ref` / `new_right_ref` = -1 means "keep src's".
     (wasm/defn- clone_node [src color new_left_ref new_right_ref]
       (wasm/let [klen :- :i32 (node_key_len src)
               vlen :- :i32 (node_val_len src)
               total :- :i32 (node_size_of klen vlen)
               class :- :i32 (size_to_class total)
               block :- :i32 0
               lref :- :i32 new_left_ref
               rref :- :i32 new_right_ref
               has_val :- :i32 (node_has_value src)]
         (wasm/when (wasm/< class 0) (wasm/return -1))
         (wasm/set! block (alloc_block class))
         (wasm/when (wasm/< block 0) (wasm/return block))
         (wasm/when (wasm/= new_left_ref -1) (wasm/set! lref (node_left src)))
         (wasm/when (wasm/= new_right_ref -1) (wasm/set! rref (node_right src)))
         (write_rb_node block color (wasm/if has_val 1 0) lref rref
                        (node_key_off src) klen
                        (node_val_off src) vlen)
         block))

     ;; clone_node_set_val — same key + children, replace value.
     ;; Enforces HAS_VALUE = 1.
     (wasm/defn- clone_node_set_val [src val_off val_len]
       (wasm/let [klen :- :i32 (node_key_len src)
               total :- :i32 (node_size_of klen val_len)
               class :- :i32 (size_to_class total)
               block :- :i32 0]
         (wasm/when (wasm/< class 0) (wasm/return -1))
         (wasm/set! block (alloc_block class))
         (wasm/when (wasm/< block 0) (wasm/return block))
         (write_rb_node block (node_color src) 1
                        (node_left src) (node_right src)
                        (node_key_off src) klen
                        val_off val_len)
         block))

     ;; rotate_left(h) — h's right child x becomes the new subtree
     ;; root; x's old left becomes h's new right; colors swap.
     (wasm/defn- rotate_left [h]
       (wasm/let [x :- :i32 (node_right h)
               x_left :- :i32 (node_left x)
               h_color :- :i32 (node_color h)
               new_h :- :i32 (clone_node h (wasm/global-get RB_RED)
                                         -1 x_left)]
         (wasm/when (wasm/< new_h 0) (wasm/return new_h))
         (clone_node x h_color new_h -1)))

     (wasm/defn- rotate_right [h]
       (wasm/let [x :- :i32 (node_left h)
               x_right :- :i32 (node_right x)
               h_color :- :i32 (node_color h)
               new_h :- :i32 (clone_node h (wasm/global-get RB_RED)
                                         x_right -1)]
         (wasm/when (wasm/< new_h 0) (wasm/return new_h))
         (clone_node x h_color -1 new_h)))

     ;; flip_colors — toggle h and both children's colors.
     (wasm/defn- flip_colors [h]
       (wasm/let [old_l :- :i32 (node_left h)
               old_r :- :i32 (node_right h)
               new_l_color :- :i32 0
               new_r_color :- :i32 0
               new_h_color :- :i32 0
               new_l :- :i32 0
               new_r :- :i32 0]
         (wasm/if (wasm/= (node_color old_l) (wasm/global-get RB_RED))
           (wasm/set! new_l_color (wasm/global-get RB_BLACK))
           (wasm/set! new_l_color (wasm/global-get RB_RED)))
         (wasm/if (wasm/= (node_color old_r) (wasm/global-get RB_RED))
           (wasm/set! new_r_color (wasm/global-get RB_BLACK))
           (wasm/set! new_r_color (wasm/global-get RB_RED)))
         (wasm/if (wasm/= (node_color h) (wasm/global-get RB_RED))
           (wasm/set! new_h_color (wasm/global-get RB_BLACK))
           (wasm/set! new_h_color (wasm/global-get RB_RED)))
         (wasm/set! new_l (clone_node old_l new_l_color -1 -1))
         (wasm/when (wasm/< new_l 0) (wasm/return new_l))
         (wasm/set! new_r (clone_node old_r new_r_color -1 -1))
         (wasm/when (wasm/< new_r 0) (wasm/return new_r))
         (clone_node h new_h_color new_l new_r)))

     ;; fix_up — LLRB rebalance: left-lean, flip on two reds.
     (wasm/defn- fix_up [h]
       (wasm/let [left :- :i32 0
               right :- :i32 (node_right h)
               left_left :- :i32 0]
         (wasm/set! left (node_left h))
         (wasm/when (wasm/bit-and (is_red right) (wasm/zero? (is_red left)))
           (wasm/set! h (rotate_left h))
           (wasm/when (wasm/< h 0) (wasm/return h))
           (wasm/set! left (node_left h))
           (wasm/set! right (node_right h)))
         (wasm/if left
           (wasm/set! left_left (node_left left))
           (wasm/set! left_left 0))
         (wasm/when (wasm/bit-and (is_red left) (is_red left_left))
           (wasm/set! h (rotate_right h))
           (wasm/when (wasm/< h 0) (wasm/return h))
           (wasm/set! left (node_left h))
           (wasm/set! right (node_right h)))
         (wasm/when (wasm/bit-and (is_red left) (is_red right))
           (wasm/set! h (flip_colors h))
           (wasm/when (wasm/< h 0) (wasm/return h)))
         h))

     ;; insert_node(h, key_off, key_len, val_off, val_len,
     ;;             added_flag_off) → new_h_block
     ;;
     ;; h = 0 signals "nil subtree" — insert becomes a fresh RED leaf.
     (wasm/defn- insert_node [h key_off key_len val_off val_len added_flag_off]
       (wasm/let [c :- :i32 0
               new_child :- :i32 0]
         (wasm/when (wasm/zero? h)
           (wasm/i32-store added_flag_off 1 :memory data)
           (wasm/return (alloc_fresh_node key_off key_len val_off val_len)))
         (wasm/set! c (key_cmp key_off key_len
                            (node_key_off h) (node_key_len h)))
         (wasm/if (wasm/< c 0)
           (wasm/do
             (wasm/set! new_child
               (insert_node (node_left h) key_off key_len
                            val_off val_len added_flag_off))
             (wasm/when (wasm/< new_child 0) (wasm/return new_child))
             (wasm/set! h (clone_node h (node_color h) new_child -1)))
           (wasm/if (wasm/> c 0)
             (wasm/do
               (wasm/set! new_child
                 (insert_node (node_right h) key_off key_len
                              val_off val_len added_flag_off))
               (wasm/when (wasm/< new_child 0) (wasm/return new_child))
               (wasm/set! h (clone_node h (node_color h) -1 new_child)))
             (wasm/do
               ;; Same key — replace value; don't bump count.
               (wasm/i32-store added_flag_off 0 :memory data)
               (wasm/set! h (clone_node_set_val h val_off val_len)))))
         (wasm/when (wasm/< h 0) (wasm/return h))
         (fix_up h)))

     ;; rb_assoc — public.
     ;; Signature:
     ;;   rb_assoc(root, key_off, key_len, val_off, val_len,
     ;;            added_flag_off) → new_root
     (wasm/defn rb_assoc
         [root key_off key_len val_off val_len added_flag_off]
       (wasm/let [old_cnt :- :i32 (rb_count root)
               old_root_node :- :i32 (rb_root_node root)
               new_root_node :- :i32 0
               blackened :- :i32 0
               new_root :- :i32 0]
         (wasm/i32-store added_flag_off 0 :memory data)
         (wasm/set! new_root_node
           (insert_node old_root_node key_off key_len
                        val_off val_len added_flag_off))
         (wasm/when (wasm/< new_root_node 0) (wasm/return new_root_node))
         ;; LLRB invariant: the root must be BLACK.
         (wasm/if (wasm/= (node_color new_root_node) (wasm/global-get RB_RED))
           (wasm/do
             (wasm/set! blackened
               (clone_node new_root_node (wasm/global-get RB_BLACK) -1 -1))
             (wasm/when (wasm/< blackened 0) (wasm/return blackened))
             (wasm/set! new_root_node blackened)))
         ;; Alloc new root block.
         (wasm/set! new_root (alloc_rb_root_like root))
         (wasm/when (wasm/< new_root 0) (wasm/return new_root))
         (wasm/i32-store (wasm/+ new_root (wasm/global-get RB_ROOT_COUNT_OFF))
                      (wasm/+ old_cnt
                           (wasm/i32-load added_flag_off :memory data))
                      :memory data)
         (rb_write_extcid_local
           (wasm/+ new_root (wasm/global-get RB_ROOT_NODE_OFF)) new_root_node)
         (seal_block new_root (wasm/global-get RB_ROOT_PAYLOAD))
         new_root))

     ;; ============================================================
     ;; Delete path
     ;;
     ;; Sedgewick LLRB delete. move_red_left / move_red_right shift a
     ;; red bit toward the side we're about to descend into so the
     ;; invariant ("no red right child, no two consecutive reds on
     ;; left") holds through the delete. find_min + delete_min
     ;; scrape the in-order successor during a mid-tree delete.
     ;; clone_with_successor_kv rebuilds the victim node with the
     ;; successor's k/v + the passed right subtree.
     ;; ============================================================

     (wasm/defn- move_red_left [h]
       (wasm/let [right :- :i32 0
               left_of_right :- :i32 0
               new_right :- :i32 0]
         (wasm/set! h (flip_colors h))
         (wasm/when (wasm/< h 0) (wasm/return h))
         (wasm/set! right (node_right h))
         (wasm/set! left_of_right (node_left right))
         (wasm/when (is_red left_of_right)
           (wasm/set! new_right (rotate_right right))
           (wasm/when (wasm/< new_right 0) (wasm/return new_right))
           (wasm/set! h (clone_node h (node_color h) -1 new_right))
           (wasm/when (wasm/< h 0) (wasm/return h))
           (wasm/set! h (rotate_left h))
           (wasm/when (wasm/< h 0) (wasm/return h))
           (wasm/set! h (flip_colors h))
           (wasm/when (wasm/< h 0) (wasm/return h)))
         h))

     (wasm/defn- move_red_right [h]
       (wasm/let [left_of_left :- :i32 0]
         (wasm/set! h (flip_colors h))
         (wasm/when (wasm/< h 0) (wasm/return h))
         (wasm/set! left_of_left (node_left (node_left h)))
         (wasm/when (is_red left_of_left)
           (wasm/set! h (rotate_right h))
           (wasm/when (wasm/< h 0) (wasm/return h))
           (wasm/set! h (flip_colors h))
           (wasm/when (wasm/< h 0) (wasm/return h)))
         h))

     (wasm/defn- delete_min [h]
       (wasm/let [left :- :i32 (node_left h)
               left_of_left :- :i32 0
               new_left :- :i32 0]
         (wasm/when (wasm/zero? left) (wasm/return 0))
         (wasm/set! left_of_left (node_left left))
         (wasm/when (wasm/bit-and (wasm/zero? (is_red left))
                            (wasm/zero? (is_red left_of_left)))
           (wasm/set! h (move_red_left h))
           (wasm/when (wasm/< h 0) (wasm/return h))
           (wasm/set! left (node_left h)))
         (wasm/set! new_left (delete_min left))
         (wasm/when (wasm/< new_left 0) (wasm/return new_left))
         (wasm/set! h (clone_node h (node_color h) new_left -1))
         (wasm/when (wasm/< h 0) (wasm/return h))
         (fix_up h)))

     (wasm/defn- find_min [h]
       (wasm/let [next :- :i32 0]
         (wasm/block done
           (wasm/loop walk
             (wasm/set! next (node_left h))
             (wasm/br-if done (wasm/zero? next))
             (wasm/set! h next)
             (wasm/br walk)))
         h))

     ;; clone_with_successor_kv — rebuild h using the successor's
     ;; (key, val) and the supplied right subtree reference. Keeps
     ;; h's color; left subtree unchanged.
     (wasm/defn- clone_with_successor_kv [src_node right_ref succ_node]
       (wasm/let [klen :- :i32 (node_key_len succ_node)
               vlen :- :i32 (wasm/if (node_has_value succ_node)
                              (node_val_len succ_node)
                              0)
               total :- :i32 (node_size_of klen vlen)
               class :- :i32 (size_to_class total)
               block :- :i32 0
               has_val :- :i32 (wasm/if (node_has_value succ_node) 1 0)]
         (wasm/when (wasm/< class 0) (wasm/return -1))
         (wasm/set! block (alloc_block class))
         (wasm/when (wasm/< block 0) (wasm/return block))
         (write_rb_node block (node_color src_node) has_val
                        (node_left src_node) right_ref
                        (node_key_off succ_node) klen
                        (node_val_off succ_node) vlen)
         block))

     ;; delete_node — recursive. Uses an added_flag_off slot to
     ;; report whether a key was actually removed.
     (wasm/defn- delete_node [h key_off key_len added_flag_off]
       (wasm/let [c :- :i32 0
               left :- :i32 0
               right :- :i32 0
               left_of_left :- :i32 0
               left_of_right :- :i32 0
               new_left :- :i32 0
               new_right :- :i32 0
               successor :- :i32 0]
         (wasm/when (wasm/zero? h)
           (wasm/i32-store added_flag_off 0 :memory data)
           (wasm/return 0))
         (wasm/set! c (key_cmp key_off key_len
                            (node_key_off h) (node_key_len h)))
         (wasm/if (wasm/< c 0)
           (wasm/do
             (wasm/set! left (node_left h))
             (wasm/when (wasm/zero? left)
               (wasm/i32-store added_flag_off 0 :memory data)
               (wasm/return h))
             (wasm/set! left_of_left (node_left left))
             (wasm/when (wasm/bit-and (wasm/zero? (is_red left))
                                (wasm/zero? (is_red left_of_left)))
               (wasm/set! h (move_red_left h))
               (wasm/when (wasm/< h 0) (wasm/return h))
               (wasm/set! left (node_left h)))
             (wasm/set! new_left (delete_node left key_off key_len
                                           added_flag_off))
             (wasm/when (wasm/< new_left 0) (wasm/return new_left))
             (wasm/set! h (clone_node h (node_color h) new_left -1))
             (wasm/when (wasm/< h 0) (wasm/return h))
             (wasm/return (fix_up h)))
           (wasm/do
             (wasm/when (is_red (node_left h))
               (wasm/set! h (rotate_right h))
               (wasm/when (wasm/< h 0) (wasm/return h)))
             (wasm/set! c (key_cmp key_off key_len
                                (node_key_off h) (node_key_len h)))
             (wasm/when (wasm/bit-and (wasm/zero? c) (wasm/zero? (node_right h)))
               (wasm/i32-store added_flag_off 1 :memory data)
               (wasm/return 0))
             (wasm/set! right (node_right h))
             (wasm/when (wasm/zero? right)
               (wasm/i32-store added_flag_off 0 :memory data)
               (wasm/return h))
             (wasm/set! left_of_right (node_left right))
             (wasm/when (wasm/bit-and (wasm/zero? (is_red right))
                                (wasm/zero? (is_red left_of_right)))
               (wasm/set! h (move_red_right h))
               (wasm/when (wasm/< h 0) (wasm/return h)))
             (wasm/set! c (key_cmp key_off key_len
                                (node_key_off h) (node_key_len h)))
             (wasm/if (wasm/zero? c)
               (wasm/do
                 (wasm/set! successor (find_min (node_right h)))
                 (wasm/set! new_right (delete_min (node_right h)))
                 (wasm/when (wasm/< new_right 0) (wasm/return new_right))
                 (wasm/set! h (clone_with_successor_kv
                             h new_right successor))
                 (wasm/when (wasm/< h 0) (wasm/return h))
                 (wasm/i32-store added_flag_off 1 :memory data))
               (wasm/do
                 (wasm/set! new_right (delete_node (node_right h)
                                                key_off key_len
                                                added_flag_off))
                 (wasm/when (wasm/< new_right 0) (wasm/return new_right))
                 (wasm/set! h (clone_node h (node_color h)
                                       -1 new_right))
                 (wasm/when (wasm/< h 0) (wasm/return h))))
             (fix_up h)))))

     ;; rb_dissoc — public. Writes 0/1 to removed_flag_off.
     ;; On key-not-found: returns the original root unchanged;
     ;; removed_flag=0.
     (wasm/defn rb_dissoc [root key_off key_len removed_flag_off]
       (wasm/let [old_cnt :- :i32 (rb_count root)
               old_root_node :- :i32 (rb_root_node root)
               new_root_node :- :i32 0
               removed :- :i32 0
               blackened :- :i32 0
               new_root :- :i32 0]
         (wasm/i32-store removed_flag_off 0 :memory data)
         (wasm/when (wasm/zero? old_root_node) (wasm/return root))
         (wasm/set! new_root_node
           (delete_node old_root_node key_off key_len removed_flag_off))
         (wasm/when (wasm/< new_root_node 0) (wasm/return new_root_node))
         (wasm/set! removed (wasm/i32-load removed_flag_off :memory data))
         (wasm/when (wasm/zero? removed) (wasm/return root))
         (wasm/when new_root_node
           (wasm/when (is_red new_root_node)
             (wasm/set! blackened
               (clone_node new_root_node (wasm/global-get RB_BLACK) -1 -1))
             (wasm/when (wasm/< blackened 0) (wasm/return blackened))
             (wasm/set! new_root_node blackened)))
         (wasm/set! new_root (alloc_rb_root_like root))
         (wasm/when (wasm/< new_root 0) (wasm/return new_root))
         (wasm/i32-store (wasm/+ new_root (wasm/global-get RB_ROOT_COUNT_OFF))
                      (wasm/- old_cnt 1) :memory data)
         (wasm/if (wasm/zero? new_root_node)
           (wasm/memory-fill
             (wasm/+ new_root (wasm/global-get RB_ROOT_NODE_OFF))
             0 (wasm/global-get EXTCID_CORE) :memory data)
           (rb_write_extcid_local
             (wasm/+ new_root (wasm/global-get RB_ROOT_NODE_OFF))
             new_root_node))
         (seal_block new_root (wasm/global-get RB_ROOT_PAYLOAD))
         new_root))

     ;; ============================================================
     ;; sortedSet root · contains · keys / vals
     ;; ============================================================

     ;; rb_create_set() → an empty sorted SET root (t-rb-set-root). Its
     ;; entries are rb_assoc'd with val_len 0; rb_get / rb_dissoc /
     ;; rb_count / rb_dump_kv / rb_nth / rb_rank_of / rb_union /
     ;; rb_intersect / rb_difference apply unchanged (eve sortedSetConj /
     ;; Disj / Has / Count / Seq).
     (wasm/defn rb_create_set []
       (wasm/let [root :- :i32 (rb_create)]
         (wasm/when (wasm/< root 0) (wasm/return root))
         (write_block_type_tag root (wasm/global-get t-rb-set-root))
         (seal_block root (wasm/global-get RB_ROOT_PAYLOAD))
         root))

     ;; rb_is_set(root) → 1 iff the root carries the set tag.
     (wasm/defn rb_is_set [root]
       (wasm/if (wasm/= (wasm/i32-load8-u (wasm/+ root 256) :memory data)
                  (wasm/global-get t-rb-set-root))
         1 0))

     ;; rb_contains(root, key_off, key_len) → 1 | 0 — rb_get's verdict
     ;; without the out buffer (eve sortedMapContains / sortedSetHas).
     (wasm/defn rb_contains [root key_off key_len]
       (wasm/let [node :- :i32 (rb_root_node root)
               c :- :i32 0]
         (wasm/block done
           (wasm/loop walk
             (wasm/br-if done (wasm/zero? node))
             (wasm/set! c (key_cmp key_off key_len (node_key_off node) (node_key_len node)))
             (wasm/when (wasm/zero? c)
               (wasm/return (wasm/if (node_has_value node) 1 0)))
             (wasm/set! node (wasm/if (wasm/< c 0) (node_left node) (node_right node)))
             (wasm/br walk)))
         0))

     ;; rb_collect — in-order walk appending keys (select 0) or values
     ;; (select 1) to a vec, minting each element exactly as hamt.vs
     ;; node_collect does: a STRING_LEAF of the canonical bytes, or the
     ;; referenced block when the stored value is a VERSION=2 256-B ExtCID.
     (wasm/defn- rb_collect [node vec_root select]
       (wasm/let [elt :- :i32 0
               klen :- :i32 0
               vlen :- :i32 0
               vbytes :- :i32 0]
         (wasm/when (wasm/zero? node) (wasm/return vec_root))
         (wasm/set! vec_root (rb_collect (node_left node) vec_root select))
         (wasm/when (node_has_value node)
           (wasm/if (wasm/zero? select)
             (wasm/do
               (wasm/set! klen (node_key_len node))
               (wasm/set! elt (string_create (node_key_off node) klen)))
             (wasm/do
               (wasm/set! vlen (node_val_len node))
               (wasm/set! vbytes (node_val_off node))
               ;; a value that IS a slot (vlen EXTCID_CORE and eve.vs _ser_is_ref, the seal's own test) names its
               ;; block; 64 bytes of anything else are content
               (wasm/if (wasm/= vlen (wasm/global-get EXTCID_CORE))
                 (wasm/if (_ser_is_ref vbytes)
                   (wasm/set! elt (eve_slot_child vbytes))
                   (wasm/set! elt (string_create vbytes vlen)))
                 (wasm/set! elt (string_create vbytes vlen)))))
           (wasm/set! vec_root (vec_conj_off vec_root elt)))
         (rb_collect (node_right node) vec_root select)))

     ;; rb_keys / rb_vals — the sorted keys / values as a fresh vec
     ;; (eve sortedMapKeys / sortedMapVals / sortedSetSeq).
     (wasm/defn rb_keys [root]
       (rb_collect (rb_root_node root) (vec_create) 0))
     (wasm/defn rb_vals [root]
       (rb_collect (rb_root_node root) (vec_create) 1))

     ;; ============================================================
     ;; rb_dump_kv — in-order walk
     ;;
     ;; Writes [klen:i32][kbytes][vlen:i32][vbytes]+ to out_off in
     ;; ascending key order (BST in-order traversal). Returns total
     ;; bytes written. 0 for an empty tree.
     ;;
     ;; Matches the output format of hm_dump_kv; callers can thus
     ;; walk either with the same parser.
     ;; ============================================================

     (wasm/defn- node_dump_kv_rb [node out]
       (wasm/let [left :- :i32 0
               right :- :i32 0
               klen :- :i32 0
               vlen :- :i32 0
               koff :- :i32 0
               voff :- :i32 0]
         (wasm/when (wasm/zero? node) (wasm/return out))
         (wasm/set! left (node_left node))
         (wasm/set! right (node_right node))
         (wasm/when left (wasm/set! out (node_dump_kv_rb left out)))
         (wasm/when (node_has_value node)
           (wasm/set! klen (node_key_len node))
           (wasm/set! vlen (node_val_len node))
           (wasm/set! koff (node_key_off node))
           (wasm/set! voff (node_val_off node))
           (wasm/i32-store out klen :memory data)
           (wasm/when klen
             (wasm/memory-copy (wasm/+ out 4) koff klen :memory data))
           (wasm/i32-store (wasm/+ out (wasm/+ 4 klen)) vlen :memory data)
           (wasm/when vlen
             (wasm/memory-copy (wasm/+ out (wasm/+ 8 klen)) voff vlen :memory data))
           (wasm/set! out (wasm/+ out (wasm/+ 8 (wasm/+ klen vlen)))))
         (wasm/when right (wasm/set! out (node_dump_kv_rb right out)))
         out))

     (wasm/defn rb_dump_kv [root out_off]
       (wasm/let [root_node :- :i32 (rb_root_node root)
               final :- :i32 out_off]
         (wasm/when (wasm/zero? root_node) (wasm/return 0))
         (wasm/set! final (node_dump_kv_rb root_node out_off))
         (wasm/- final out_off)))

   ])
