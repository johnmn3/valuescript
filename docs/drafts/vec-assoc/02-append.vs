     ;; ── THE TRANSIENT VECTOR'S RAW LONGS ── (replaces 01's $tv_set; append after the module's last wasm/defn)
     ;; A transient vector (a builder handle: kind 0 @+12, no SEQ @+20) whose elements are ALL Longs may hold them as THE
     ;; RAW ARRAY does (class 1 @+4, the length @+8, 0 @+28). Every reader reads a builder through $acc_len / $acc_get, or
     ;; bounds its index by @+28 and falls to the row; conj!, pop! and persistent! give the value slots back ($acc_unraw).
     ;; THE GUARD is by class: $nkind 0, a Long. Not $lngp, which answers 1 for an integral Double and a fitting BigInt.
     ;; WHEN: value slots leave @+8 free (0, read only under class 1), and it counts the stores since the slots were made;
     ;; at n of them the block is read once and made raw, so the pass costs at most one element a store. A block holding
     ;; anything else, and a raw one given anything else, is marked -1 and never tried again. Only a handle $acc_handle
     ;; made (0 @+4) is counted: a frame-made one carries its FORM words there.
     ;; h's slots made raw; 0 when an element is no Long. The old block goes through $pstore, THE READ FLOOR's release: a
     ;; frame may hold an element it read uncounted, so the block and its boxes live until that frame's scope is tossed
     ;; ($acc_mkraw's plain tally_store is right only at an array's creation, before any read)
     (wasm/defn- tv_raw [h n]
       (wasm/let [d 0 od 0 i 0]
         (wasm/set! od (acc_data h))
         (wasm/set! i 0)
         (wasm/block chk
           (wasm/loop cl
             (wasm/br-if chk (wasm/>=u i n))
             (wasm/when (nkind (wasm/i32-load (wasm/+ (wasm/+ od 24) (wasm/shl i 2)))) (wasm/return 0))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br cl)))
         (wasm/set! d (alloc_sized (wasm/+ 24 (wasm/shl n 3))))
         (wasm/i32-store d 1635213682)
         (wasm/i32-store d 0 :offset 4)
         (wasm/i32-store d 1 :offset 8)
         (wasm/i32-store d 0 :offset 12)
         (wasm/i32-store d n :offset 16)
         (wasm/i32-store d n :offset 20)
         (wasm/set! i 0)
         (wasm/block done
           (wasm/loop L
             (wasm/br-if done (wasm/>=u i n))
             (wasm/i64-store (wasm/+ (wasm/+ d 24) (wasm/shl i 3))
               (lng_v (wasm/i32-load (wasm/+ (wasm/+ od 24) (wasm/shl i 2)))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br L)))
         (pstore h (wasm/+ h 24) od d)
         (wasm/i32-store h n :offset 8)
         (wasm/i32-store h 0 :offset 28)
         (wasm/i32-store h 1 :offset 4)
         1))
     ;; element j (< n, the caller's bound; n = $acc_len b) of the transient vector b set to x
     (wasm/defn- tv_set {:return :none} [b j n x]
       (wasm/let [d 0 a 0 c 0 lng 0]
         (wasm/set! lng (wasm/zero? (nkind x)))
         (wasm/when (wasm/zero? (wasm/i32-load b :offset 4))
           (wasm/set! c (wasm/i32-load b :offset 8))
           (wasm/when (wasm/>= c 0)
             (wasm/set! c (wasm/+ c 1))
             (wasm/i32-store b c :offset 8)
             (wasm/when (wasm/bit-and lng (wasm/bit-and (wasm/>=u c n) (wasm/>=u n 32)))
               (wasm/when (wasm/zero? (tv_raw b n)) (wasm/i32-store b -1 :offset 8)))))
         (wasm/when (acc_rawk b)
           (wasm/when lng
             (wasm/i64-store (wasm/+ (wasm/+ (acc_data b) 24) (wasm/shl j 3)) (lng_v x))
             (wasm/return))
           (wasm/drop (acc_unraw b))
           (wasm/i32-store b -1 :offset 8))
         (wasm/set! d (acc_data b))
         (wasm/set! a (wasm/+ (wasm/+ d 24) (wasm/shl j 2)))
         (pstore d a (wasm/i32-load a) x)))
