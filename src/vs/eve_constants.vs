;; eve_constants.vs — the eve/kernel slab layout constants (formerly eve/constants.js).
;; Pure data: numbers, vectors and one small function, native `.vs` (no host array, typed array or constructor — L14 C14
;; armed it: it loads on the shipped CLI, `(require '[vs.eve-constants :as ec])`, and the header-map gate reads its two
;; EXTERNAL cells, INTERN_REV_DIR_HDR_OFF and DTREG_HDR_OFF, from here). A byte array is a vector of 0..255.
(ns vs.eve-constants {:vs/lang true})

(def BLOCK_SIZES [48 64 96 128 176 256 352 448 576 768 1024 1408 1792 2560 10240 1])
(def NUM_CLASSES 16)
(def OVERFLOW_CLASS 15)
(def MAX_BLOCK_SIZE 10240)
(def NIL_BLOCK_ADDR -1)
(def DEFAULT_PAGE_SIZE 1048576)
(def WASM_PAGE_SIZE 65536)
(def GRADUATED_PAGE_SIZES [16384 65536 262144])
(def PAGE_HDR_SIZE 64)
(def PAGE_MAGIC 1346455365)
(def SLAB_MAGIC 1397506370)
(def SLAB_HDR_MAGIC 0)
(def SLAB_HDR_BLOCK_SIZE 4)
(def SLAB_HDR_TOTAL_BLOCKS 8)
(def SLAB_HDR_FREE_COUNT 12)
(def SLAB_HDR_ALLOC_CURSOR 16)
(def SLAB_HDR_CLASS_IDX 20)
(def SLAB_HDR_BITMAP_OFFSET 24)
(def SLAB_HDR_DATA_OFFSET 28)
(def SLAB_HEADER_SIZE 64)
(def INTERN_REV_DIR_HDR_OFF 256)
(def DTREG_HDR_OFF 260)
;; THE DESCRIPTOR COLUMNS (2026-10-25): a descriptor's fields live in per-field dense arrays (columns)
;; indexed by block index — there is no 28-byte row and no DESC_SIZE anymore. A field's entry sits at
;; table-base + N * (per-entry prefix bytes of the columns before its column) + idx * (column width)
;; + sub-offset. The column orders (prefix bytes per field):
;;   kernel class 15 (alloc.vs) — STATUS 0, GEOM 4 (DATA_OFFSET +0, BLOCK_CAPACITY +4), COUNT 12,
;;     LOCK+FLAGS 16, BIRTH 20 (LO +0, HI +4), EPOCH 28 — 32 B of columns per descriptor
;;   kernel bitmap classes (tally.vs) — STATUS 0, COUNT 4, FLAGS 8, SIDE 12, EPOCH 16 (all 4 wide)
;;     — 20 B of columns per block
;;   eve coalesc (coalesc.cljc) — STATUS 0, GEOM 4 (DATA_OFFSET +0, BLOCK_CAPACITY +4), COUNT 12,
;;     FLAGS 16, POINTER 20, EPOCH 24 — 28 B of columns per descriptor
(def DESC_COL_BYTES_C15 32)
(def DESC_COL_BYTES_BM 20)
(def DESC_COL_BYTES_COALESC 28)

(def STATUS_PENDING 3)
(def STATUS_FREE 0)
(def STATUS_ALLOCATED 1)
(def STATUS_RETIRED 2)
(def STATUS_ZEROED_UNUSED -1)
(def LOCK_UNLOCKED 0)
(def LOCK_SENTINEL 1)
(def COALESC_HDR_DATA_SIZE 32)
(def ROOT_EPOCH_SEQ_OFFSET 16)
(def ROOT_EPOCH_VAL_OFFSET 20)
(def ROOT_SWEPT_SEQ_OFFSET 36)
(def ROOT_SWEPT_VAL_OFFSET 40)
(def ROOT_REGION_MIN_SIZE 64)
(def EPOCH_READERS_OFFSET 0)
(def EPOCH_READERS_RING_SIZE 262144)
(def EPOCH_READERS_SIZE (* EPOCH_READERS_RING_SIZE 4))
(def EPOCH_RING_REGION_SIZE EPOCH_READERS_SIZE)
(def ROOT_FILE_SIZE 4096)
(def ENCRYPTION_REGION_OFFSET ROOT_REGION_MIN_SIZE)
(def ENCRYPTION_MAGIC_VAL 1162756946)
(def ENC_MAGIC 0)
(def ENC_VERSION 4)
(def ENC_KEY_STATUS 8)
(def ENC_KEY_ALGORITHM 12)
(def GAK_SIZE 32)
(def GAK_FINGERPRINT_SIZE 16)
(def ENC_GAK_BYTES 16)
(def ENC_GAK_FINGERPRINT 48)
(def ENC_EEK_RING_HEAD 64)
(def ENC_EEK_RING_SIZE 68)
(def ENC_EEK_RING_START 72)
(def EEK_ENTRY_SIZE 60)
(def EEK_EPOCH 0)
(def EEK_STATUS 4)
(def EEK_READER_COUNT 8)
(def EEK_KEY_BYTES 12)
(def EEK_IV_BYTES 44)
(def EEK_CREATED_TS 56)
(def EEK_MAX_ENTRIES 64)
(def EEK_KEY_SIZE 32)
(def EEK_IV_SIZE 12)
(def KEY_STATUS_UNINITIALIZED 0)
(def KEY_STATUS_AUTO 1)
(def KEY_STATUS_USER 2)
(def KEY_STATUS_USER_NO_STORE 3)
(def KEY_ALG_AES_256_CTR 1)
(def EEK_FREE 0)
(def EEK_ACTIVE 1)
(def EEK_DRAINING 2)
(def EEK_SHREDDED 3)
(def PAGE_CID_SIZE 16)
(def RAW_PAGE_CLASS_IDX 255)
(def ROOT_PAGE_CID [255 0 0 0 82 79 79 84 80 65 71 69 0 0 0 1])
(def ROOT_PAGE_CID_HEX "ff000000524f4f545041474500000001")
(def EPOCH_RING_PAGE_CID [255 0 0 0 69 80 79 67 72 82 73 78 71 0 0 1])
(def EPOCH_RING_PAGE_CID_HEX "ff00000045504f434852494e47000001")
(def PAGE_CID_HEX_LENGTH 32)
(def NIL_PAGE_CID (vec (repeat PAGE_CID_SIZE 0)))
(def BLOCK_ADDR_NIL_OFFSET -1)
(def PAGE_HEADER_VERSION 2)
(def PHV2_MAGIC 0)
(def PHV2_PAGE_CID 4)
(def PHV2_CLASS_IDX 20)
(def PHV2_BLOCK_SIZE 24)
(def PHV2_PAGE_SIZE 28)
(def PHV2_TOTAL_BLOCKS 32)
(def PHV2_BM_OFF 36)
(def PHV2_DATA_OFF 40)
(def PHV2_OWNER 44)
(def PHV2_VERSION 48)
(def PHV2_EPOCH 52)
(def RQ2_WRITE_CURSOR 0)
(def RQ2_READ_CURSOR 4)
(def RQ2_CAPACITY 8)
(def RQ2_LOCK 12)
(def RQ2_HEADER_SIZE 16)
(def RQ2_ENTRY_SIZE 4)
(def RQ2_INITIAL_ENTRIES 4096)
(def RQ2_INITIAL_SIZE (+ RQ2_HEADER_SIZE (* RQ2_INITIAL_ENTRIES RQ2_ENTRY_SIZE)))
(def STRUCT_ARRAY_TYPE_ID 218)
(def NONCE_SIZE 16)

;; sizeToClassIdx — the eve size→class table (mirrors kernel alloc.vs size_to_class); -1 = overflow (class 15)
(defn sizeToClassIdx [sizeBytes]
  (if (<= sizeBytes 48) 0
    (if (<= sizeBytes 64) 1
      (if (<= sizeBytes 96) 2
        (if (<= sizeBytes 128) 3
          (if (<= sizeBytes 176) 4
            (if (<= sizeBytes 256) 5
              (if (<= sizeBytes 352) 6
                (if (<= sizeBytes 448) 7
                  (if (<= sizeBytes 576) 8
                    (if (<= sizeBytes 768) 9
                      (if (<= sizeBytes 1024) 10
                        (if (<= sizeBytes 1408) 11
                          (if (<= sizeBytes 1792) 12
                            (if (<= sizeBytes 2560) 13
                              (if (<= sizeBytes 10240) 14 -1))))))))))))))))
;; The atom block type id (core_host.vs T-ATOM; formerly eve/atom.js's) — the
;; 136-byte network atom block (src/vs/net/remote_atom.js) and the local seqlock CAS block both start with this byte.
(def ATOM_TYPE_ID 160)   ;; 0xA0
