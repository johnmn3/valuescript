;; kval.vs — the kernel's value codec (tv* encode a scalar into a slab value block, fv* read one back),
;; used by vs.kernel-collections (knc).
;; These bodies run INSIDE the kernel module: kernel.vs splices `body`, so
;; the K1 build lowers them like every other kernel fn and their slab reads
;; and writes go through the same path. (Run as a separate module doing RAW
;; loads/stores over the shared memory, they would stage ciphertext for the
;; wrong position under K1.)
;; The bodies were generated from WAT by wat-to-vs.vs (raw pipeline): imports
;; dropped (the kernel defines every callee), `kk/` prefixes stripped,
;; private helpers prefixed `val-` for the flat splice namespace.
;; vs.kernel-k-twins hands knc these exports.

(ns vs.kernel.wasm.kval {:vs/lang true})

(def body
  '[(wasm/defn- val-alloc-cls [cls]
    (wasm/let [blk (alloc_block cls)] (wasm/when (wasm/< blk 0) (wasm/unreachable)) blk))

     (wasm/defn- val-alloc-sized [size]
    (wasm/let [cls 0 blk 0] (wasm/if (wasm/<=u size 64) (wasm/set! cls 4) (wasm/do (wasm/set! cls (size_to_class size)) (wasm/when (wasm/< cls 0) (wasm/unreachable)))) (wasm/set! blk (alloc_block cls)) (wasm/when (wasm/< blk 0) (wasm/unreachable)) blk))

     ;; val-bytes-blk / fmc — a flat value block [typekey:4][zeros:12][count @16][zeros:4][payload @24]: the full
     ;; 16-byte type id (the typekey zero-extended, as the program runtime's $kw_mk / $ch_mk write theirs) and the pad
     ;; are written, never left as the allocator left them (rule 12: a reused block holds its last owner's bytes, and
     ;; bytes 0..15 head every image of the block — eve.vs _slot_image). Unit KD, 2026-10-07: the typekey alone was
     ;; written, so a keyword built twice carried two type ids.
     (wasm/defn- val-bytes-blk [tk src n]
    (wasm/let [blk (val-alloc-sized (wasm/+ n 24))] (wasm/i32-store blk tk) (wasm/i32-store (wasm/+ blk 4) 0) (wasm/i32-store (wasm/+ blk 8) 0) (wasm/i32-store (wasm/+ blk 12) 0) (wasm/i32-store (wasm/+ blk 16) n) (wasm/i32-store (wasm/+ blk 20) 0) (wasm/memory-copy (wasm/+ blk 24) src n) blk))

     (wasm/defn tvi [v]
    (wasm/let [blk (val-alloc-cls 3)] (eve_int32_cid blk) (wasm/i32-store (wasm/+ blk 16) v) blk))

     (wasm/defn tvn []
    (wasm/let [blk (val-alloc-cls 3)] (eve_nil_cid blk) blk))

     (wasm/defn tvb [v]
    (wasm/let [blk (val-alloc-cls 3)] (eve_bool_cid (wasm/not= v 0) blk) blk))

     ;; tvs / tvr / tvk — each stages its bytes in a call-local block, copies them into the value block, and frees the
     ;; stage before return (rule 12: a work buffer is call-local). Unit KD, 2026-10-07: the stage was never freed —
     ;; measured with alloc_census, one block left allocated by every tvs, tvr and namespaced tvk call.
     (wasm/defn tvs [src len]
    (wasm/let [scratch 0 r 0 d 0] (wasm/when (wasm/>u len 8192) (wasm/unreachable)) (wasm/set! scratch (val-alloc-sized len)) (wasm/memory-copy scratch src len) (wasm/set! r (string_create scratch len)) (wasm/set! d (free_block_off scratch)) r))

     (wasm/defn tvg [decLeaf]
    (val-bytes-blk 1651074926 (string_bytes_off decLeaf) (string_length decLeaf)))

     (wasm/defn tvr [srcLeaf flagsLeaf]
    (wasm/let [sl (string_length srcLeaf) fl (string_length flagsLeaf) scratch 0 n (wasm/+ (wasm/+ sl 1) fl) r 0 d 0] (wasm/set! scratch (val-alloc-sized n)) (wasm/memory-copy scratch (string_bytes_off srcLeaf) sl) (wasm/i32-store8 (wasm/+ scratch sl) 0) (wasm/memory-copy (wasm/+ (wasm/+ scratch sl) 1) (string_bytes_off flagsLeaf) fl) (wasm/set! r (val-bytes-blk 1919383664 scratch n)) (wasm/set! d (free_block_off scratch)) r))

     (wasm/defn tvk [nameLeaf nsLeaf]
    (wasm/let [nl (string_length nameLeaf) sl 0 scratch 0 n 0 r 0 d 0] (wasm/when (wasm/zero? nsLeaf) (wasm/return (val-bytes-blk 1801812343 (string_bytes_off nameLeaf) nl))) (wasm/set! sl (string_length nsLeaf)) (wasm/set! n (wasm/+ (wasm/+ sl 1) nl)) (wasm/set! scratch (val-alloc-sized n)) (wasm/memory-copy scratch (string_bytes_off nsLeaf) sl) (wasm/i32-store8 (wasm/+ scratch sl) 0) (wasm/memory-copy (wasm/+ (wasm/+ scratch sl) 1) (string_bytes_off nameLeaf) nl) (wasm/set! r (val-bytes-blk 1801812343 scratch n)) (wasm/set! d (free_block_off scratch)) r))

     (wasm/defn fmc [tk src n]
    (wasm/let [blk (val-alloc-sized (wasm/+ 24 (wasm/* n 4)))] (wasm/i32-store blk tk) (wasm/i32-store (wasm/+ blk 4) 0) (wasm/i32-store (wasm/+ blk 8) 0) (wasm/i32-store (wasm/+ blk 12) 0) (wasm/i32-store (wasm/+ blk 16) n) (wasm/i32-store (wasm/+ blk 20) 0) (wasm/memory-copy (wasm/+ blk 24) src (wasm/* n 4)) blk))

     (wasm/defn fvk [off]
    (wasm/let [tk (wasm/i32-load off)] (wasm/when (wasm/= tk 1818850164) (wasm/return 1)) (wasm/when (wasm/= tk 1986356000) (wasm/return 2)) (wasm/when (wasm/= tk 1835102240) (wasm/return 3)) (wasm/when (wasm/= tk 1936028704) (wasm/return 4)) (wasm/when (wasm/= tk 1801812343) (wasm/return 5)) (wasm/when (wasm/= tk 1919383664) (wasm/return 6)) (wasm/when (wasm/= tk 1651074926) (wasm/return 7)) (wasm/when (wasm/= tk -707406379) (wasm/return 8)) (wasm/when (wasm/= tk 1396854340) (wasm/return 9)) (wasm/when (wasm/= tk -791621423) (wasm/return 10)) (wasm/when (wasm/= tk -151587082) (wasm/return 11)) (wasm/when (wasm/= tk -1684234958) (wasm/return 12)) (wasm/when (wasm/= tk -1414812757) (wasm/return 13)) (wasm/when (wasm/= tk -2004318072) (wasm/return 14)) (wasm/when (wasm/= tk -353703190) (wasm/return 15)) (wasm/when (wasm/= tk -1717986919) (wasm/return 16)) (wasm/when (wasm/= tk 1431655765) (wasm/return 17)) (wasm/when (wasm/= tk 286331153) (wasm/return 18)) (wasm/when (wasm/= tk 1650746723) (wasm/return 19)) (wasm/when (wasm/= tk 1918989423) (wasm/return 20)) (wasm/when (wasm/= tk 1652126821) (wasm/return 21)) 0))

     (wasm/defn fvi [off]
    (wasm/i32-load (wasm/+ off 16)))

     (wasm/defn fvn [off]
    (wasm/i32-load (wasm/+ off 16)))

     (wasm/defn fvo [off]
    (wasm/+ off 24))

     (wasm/defn fvb [off]
    (string_bytes_off off))

     (wasm/defn fvsf [off]
    (wasm/let [n (wasm/i32-load (wasm/+ off 16)) base (wasm/+ off 24) i 0] (wasm/block done (wasm/loop L (wasm/br-if done (wasm/>= i n)) (wasm/when (wasm/zero? (wasm/i32-load8-u (wasm/+ base i))) (wasm/return i)) (wasm/set! i (wasm/+ i 1)) (wasm/br L))) -1))

     (wasm/defn fvsl [off]
    (wasm/let [n (wasm/i32-load (wasm/+ off 16)) base (wasm/+ off 24) i (wasm/- n 1)] (wasm/block done (wasm/loop L (wasm/br-if done (wasm/< i 0)) (wasm/when (wasm/zero? (wasm/i32-load8-u (wasm/+ base i))) (wasm/return i)) (wasm/set! i (wasm/- i 1)) (wasm/br L))) -1))

     (wasm/defn fvc [off]
    (wasm/i32-load (wasm/+ off 16)))

     (wasm/defn fve [off i]
    (wasm/i32-load (wasm/+ (wasm/+ off 24) (wasm/* i 4))))
   ])
