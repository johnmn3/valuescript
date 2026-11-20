     ;; RACE-NK VSF (box 2026-11-16, race-nk/r7): the kernel's xxh3_128 over the bytes [a, a+n) into the 16 bytes at o —
     ;; the HAMT's own key hash (hamt.vs key_canonical_span over a STORED key; a string key is [0x01][bytes], kmap.vs
     ;; tks), so the ROW helpers' flat map walks its rows in the order the HAMT of the same entries iterates (race-nk LOG,
     ;; measured exact on five key sets). Every byte the hash reads and writes is the caller's (a window's scratch);
     ;; answers nil (the 0 sentinel).
     (wasm/defn rk_xxh3 {:export "prog:vs.core/rt-xxh3-128!"} [a n o]
       (kernel/xxh3_128 (uzp a) (uzp n) (uzp o))
       0)
