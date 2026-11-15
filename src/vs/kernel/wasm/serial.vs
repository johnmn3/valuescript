;; serial.vs — value-bytes codec (the in-evaluator wire format).
;;
;; Wire format for VS values: a single tag byte followed by 0..8
;; bytes of payload for scalars, or tag + content-length + inline
;; bytes for short variable-length values. The scalar tag numbering
;; (0x00..0x04) matches eve's serializer; tags 0x10 and up are
;; kernel-internal. Note this is NOT eve's serializer (eve.vs
;; serialize_value is); it is the format eval/IR use for values.
;;
;; Covers scalars (nil / false / true / i32 / f64), fn values, error
;; values, raw bytes, and the seq / lazy-cons / collection-ref
;; carriers below.
;;
;; Tags (wire-byte 0):
;;   0x00  TAG_NIL
;;   0x01  TAG_FALSE
;;   0x02  TAG_TRUE
;;   0x03  TAG_INT32          + 4 bytes little-endian
;;   0x04  TAG_FLOAT64        + 8 bytes IEEE-754 little-endian
;;   0x05  TAG_FN             + 8 bytes — two i32 little-endian
;;                              offsets: the IR_OP_FN node's block
;;                              offset (bytes 1..4), then the
;;                              snapshot block holding captured-
;;                              value bytes (bytes 5..8). Snapshot
;;                              offset is 0 for pure fns (no
;;                              captures). The 9-B width lets
;;                              IR_OP_INDIRECT_CALL read the
;;                              snapshot at runtime and fits
;;                              IR_ENV_SLOT_SIZE exactly.
;;
;;   0x07  TAG_ERROR          + 8 bytes — two i32 little-endian
;;                              fields: type code (bytes 1..4) and
;;                              message-block offset (bytes 5..8).
;;                              The message-block offset is a slab
;;                              pointer to a TAG_BYTES-encoded
;;                              message; the message is NOT inlined.
;;                              Total wire size 9 B (matches TAG_FN's
;;                              IR_ENV_SLOT_SIZE-friendly layout).
;;                              TAG_ERROR is a value tag only;
;;                              it does NOT itself indicate an
;;                              in-flight throw — a throw sets the
;;                              ERROR_PENDING flag (eval.vs
;;                              IR_OP_THROW), and a TAG_ERROR
;;                              value decodes as {type, message}.
;;
;; Write helpers return the number of bytes written so callers can
;; pack multiple values sequentially into a buffer. Read helpers
;; assume the tag has already been consumed and read only the
;; payload; serial_read_tag reads the leading byte.

(ns vs.kernel.wasm.serial {:vs/lang true})

(def body
  '[
     (wasm/global TAG_NIL     0)
     (wasm/global TAG_FALSE   1)
     (wasm/global TAG_TRUE    2)
     (wasm/global TAG_INT32   3)
     (wasm/global TAG_FLOAT64 4)
     ;; TAG_FN — opaque fn-value pointer. Wire format:
     ;; [TAG_FN:1][i32 LE fn block][i32 LE snapshot block]; total 9
     ;; bytes (TAG_FN_SIZE). The fn block names an IR_OP_FN node in
     ;; slab memory. Values cross host boundaries by their block
     ;; offsets only — the receiver re-resolves shape via
     ;; `serial_read_fn_block` + the IR_OP_FN accessors.
     (wasm/global TAG_FN      5)
     ;; Wire-byte width of TAG_FN.
     ;; Includes the leading tag byte (1) + fn_block (4) +
     ;; snapshot_block (4). Used by serial_sizeof and any walker
     ;; that needs the size before the payload is decoded.
     (wasm/global TAG_FN_SIZE 9)
     ;; TAG_ERROR — value-tag for an error scalar (try/catch/throw/
     ;; finally). Wire format:
     ;;   [TAG_ERROR:1][type:i32 LE][message_block:i32 LE]
     ;; total 9 bytes. The type field is a caller-defined i32 code
     ;; (e.g. user-error, type-error, bounds-error, ...). The
     ;; message_block is a slab pointer to a TAG_BYTES-encoded
     ;; message blob; the message bytes are NOT inlined, so an
     ;; error scalar fits in 9 B (matches IR_ENV_SLOT_SIZE / TAG_FN
     ;; layout). TAG_ERROR by itself does NOT signal an in-flight throw;
     ;; propagation is the ERROR_PENDING flag eval's IR_OP_THROW sets.
     ;; The
     ;; pointer convention parallels TAG_FN's fn_block: a value
     ;; tag carries an offset, the receiver re-resolves shape via
     ;; the dedicated read helper.
     (wasm/global TAG_ERROR     7)
     (wasm/global TAG_ERROR_SIZE 9)
     ;; Kernel-internal raw bytes. Distinct from
     ;; eve's STR_SHORT/STR_LONG serializer tags (0x05/0x06) — TAG_BYTES is
     ;; for IR_LIT payloads carrying collection-op key/val bytes that
     ;; eval forwards through the kernel untouched. Wire
     ;; format: [TAG_BYTES:1][len:i32 LE][bytes...]; total = 5 + len.
     (wasm/global TAG_BYTES   16)   ;; 0x10
     ;; TAG_SEQ — compound seq value (lazy-carrier cons/list ABI).
     ;; Wire format: [TAG_SEQ:1][i32 LE kernel-LIST root]; total 5 B.
     ;; The payload i32 is a slab offset of a list.vs LIST root block,
     ;; NOT an integer — this is the tag that lets lazy_first/lazy_rest
     ;; tell a compound realization (a seq) from a scalar TAG_INT32 and
     ;; project head/tail through the list accessors. Distinct from
     ;; TAG_INT32 precisely so a list-root offset is never mistaken for
     ;; an int value. Kernel-internal (like TAG_BYTES); not an
     ;; eve serializer tag.
     (wasm/global TAG_SEQ     17)   ;; 0x11
     ;; TAG_CONS — LAZY cons cell (lazy-pipeline ABI).
     ;; Wire format:
     ;;   [TAG_CONS:1][head_list_root:i32 LE][tail_node:i32 LE] = 9 B
     ;; head_list_root is a list.vs LIST root holding EXACTLY ONE
     ;; element — the head's serial wire bytes (the IR_OP_SEQ storage
     ;; discipline), so lazy_first's TAG_CONS arm is list_first
     ;; verbatim. tail_node is a lazy.vs LAZY node offset, possibly
     ;; UNREALIZED (that's the point: the tail's thunk has not run),
     ;; or 0 for a nil tail (chunked_cons_create's more=0 convention).
     ;; Distinct from TAG_SEQ (whose payload is a COMPLETE eager
     ;; list): TAG_CONS is the realization shape that lets a lazy
     ;; pipeline realize ONE cell at a time. Kernel-internal (like
     ;; TAG_SEQ/TAG_BYTES); not an eve serializer tag. 9 B matches
     ;; the TAG_FN_SIZE/TAG_ERROR_SIZE two-i32 precedent.
     (wasm/global TAG_CONS      18)   ;; 0x12
     (wasm/global TAG_CONS_SIZE 9)
     ;; TAG_REF — a collection REFERENCE by
     ;; its 64-B slot, the value's core (eve serializeKeyContent's Ref half; ExtCID v3, FORMAT.md §2.1).
     ;; Wire: [TAG_REF:1][slot:EXTCID_CORE]; total 65 B. The slot carries the page-CID at 0, the inner block offset
     ;; at EXTCID_INNER_OFF, VERSION 3 at EXTCID_VERSION_OFF, FLAGS at EXTCID_FLAGS_OFF and the SHA at
     ;; EXTCID_SHA_OFF (eve.vs slot_store's layout).
     (wasm/global TAG_REF      19)   ;; 0x13
     (wasm/global TAG_REF_SIZE 65)   ;; 1 + EXTCID_CORE
     ;; TAG_BLK — a block by its address: [TAG_BLK:1][i32 LE block offset]; 5 B. The kernel evaluator's
     ;; collection roots and form blocks travel under it; TAG_INT32 means an integer only (R9; A0's ruling on Q2).
     (wasm/global TAG_BLK     20)   ;; 0x14

     ;; serial_read_tag — read the leading tag byte of a serialized
     ;; value at buf_off. Returns the tag as an i32 (0..255).
     (wasm/defn serial_read_tag [buf_off]
       (wasm/i32-load8-u buf_off :memory data))

     ;; serial_read_f64 — read the 8-byte payload at buf_off+1 as an
     ;; f64 directly. Convenience for hosts that want the float value
     ;; without bouncing through i64 + reinterpret (kernel_runtime.vs's
     ;; result decoding uses this for
     ;; TAG_FLOAT64).
     (wasm/defn serial_read_f64 {:return :f64} [buf_off]
       (wasm/f64-load (wasm/+ buf_off 1) :memory data))

     ;; serial_read_error_type — read the i32 type-code payload at
     ;; buf_off+1 (caller has already read the tag). Returns the raw
     ;; i32 type code.
     (wasm/defn serial_read_error_type [buf_off]
       (wasm/i32-load (wasm/+ buf_off 1) :memory data))

     ;; serial_read_error_message_block — read the i32 message-block-
     ;; offset payload at buf_off+5 (caller has already read the tag).
     ;; The returned offset names a TAG_BYTES wire form; resolve via
     ;; serial_read_bytes_off / serial_read_bytes_len.
     (wasm/defn serial_read_error_message_block [buf_off]
       (wasm/i32-load (wasm/+ buf_off 5) :memory data))

     ;; serial_sizeof — byte count a value with this tag occupies
     ;; on the wire (including the 1 tag byte). Returns -1 for
     ;; unknown tags so a buffer walker can bail cleanly. Caveat:
     ;; only handles fixed-size tags; TAG_BYTES is variable-length
     ;; and requires serial_sizeof_at (which reads the buffer).
     (wasm/defn serial_sizeof [tag]
       (wasm/when (wasm/= tag (wasm/global-get TAG_NIL))     (wasm/return 1))
       (wasm/when (wasm/= tag (wasm/global-get TAG_FALSE))   (wasm/return 1))
       (wasm/when (wasm/= tag (wasm/global-get TAG_TRUE))    (wasm/return 1))
       (wasm/when (wasm/= tag (wasm/global-get TAG_INT32))   (wasm/return 5))
       (wasm/when (wasm/= tag (wasm/global-get TAG_FLOAT64)) (wasm/return 9))
       (wasm/when (wasm/= tag (wasm/global-get TAG_FN))
         (wasm/return (wasm/global-get TAG_FN_SIZE)))
       (wasm/when (wasm/= tag (wasm/global-get TAG_ERROR))
         (wasm/return (wasm/global-get TAG_ERROR_SIZE)))
       (wasm/when (wasm/= tag (wasm/global-get TAG_SEQ))     (wasm/return 5))
       (wasm/when (wasm/= tag (wasm/global-get TAG_BLK))     (wasm/return 5))
       (wasm/when (wasm/= tag (wasm/global-get TAG_CONS))
         (wasm/return (wasm/global-get TAG_CONS_SIZE)))
       (wasm/when (wasm/= tag (wasm/global-get TAG_REF))
         (wasm/return (wasm/global-get TAG_REF_SIZE)))
       -1)

     ;; serial_write_ref — [TAG_REF][the 64-B slot copied from extcid_off].
     ;; Returns TAG_REF_SIZE.
     (wasm/defn serial_write_ref [buf_off extcid_off]
       (wasm/i32-store8 buf_off (wasm/global-get TAG_REF) :memory data)
       (wasm/memory-copy (wasm/+ buf_off 1) extcid_off (wasm/global-get EXTCID_CORE) :memory data)
       (wasm/global-get TAG_REF_SIZE))

     ;; serial_read_ref — copy the 64-B slot payload of a TAG_REF at
     ;; buf_off (tag already consumed by the caller's serial_read_tag —
     ;; buf_off still points at the tag byte, as every read helper here)
     ;; into out_off. Returns out_off.
     (wasm/defn serial_read_ref [buf_off out_off]
       (wasm/memory-copy out_off (wasm/+ buf_off 1) (wasm/global-get EXTCID_CORE) :memory data)
       out_off)

     ;; serial_read_ref_block — the referenced block's slab offset (the
     ;; ExtCID inner offset at +16) without copying.
     (wasm/defn serial_read_ref_block [buf_off]
       (wasm/i32-load (wasm/+ buf_off 17) :memory data))

     ;; serial_sizeof_at — buffer-aware size. Reads the tag byte at
     ;; buf_off and returns the total wire size (including the tag
     ;; byte). For TAG_BYTES, reads the embedded length to compute
     ;; 5 + len. For fixed-size tags, falls through to serial_sizeof.
     ;; Returns -1 for unknown tags.
     (wasm/defn serial_sizeof_at [buf_off]
       (wasm/let [tag :- :i32 (serial_read_tag buf_off)]
         (wasm/when (wasm/= tag (wasm/global-get TAG_BYTES))
           (wasm/return
             (wasm/+ 5 (wasm/i32-load (wasm/+ buf_off 1) :memory data))))
         (serial_sizeof tag)))
   ])
