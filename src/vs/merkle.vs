(ns vs.merkle
  "vs.merkle — MD-3 (docs/merkle/lanes/MD-build-lanes-2026-10-19.md §MD-3,; gap MD-G5): a
   diff of two values pruned by the kernel's seals, and a watch helper over it.

   Every collection block carries its own SHA-256 in its header's SHA band (eve.vs seal_block; ExtCID v3, @32),
   and a node's seal folds each child slot as its 32-byte image — the SHA the
   slot carries, the child's digest (a set root's XOR 0xEE…; every scalar a block with its own digest, invariant J); a
   slot written under the defer flag carries zeros there and its image is computed from the child (§2.6, invariant E:
   the slot's head is never hashed). Equal content seals equal however it was built (MD-0's gate,
   vs/test/core-census/kernel_merkle_canon.py), so two subtrees whose images agree hold the same entries and the walk
   never enters them: between two versions of one value, and between values built apart, where an address-pruned walk
   (retire.vs's rule) shares nothing (P§4.2: 5,313 nodes by address against 4 by seal, one key apart at 20k).

   (diff-paths old new) — the paths at which old and new differ, each a vector of keys and indices as get-in takes them,
   in walk order, none twice. A path names an entry present on one side only, or a value that differs by Clojure's `=`
   at a place where the two sides are not both maps or both vectors (a kind mismatch is reported at its path, never
   descended). Two maps are walked HAMT node against HAMT node, bit position by bit position, a child pair entered only
   when the two child slots' images differ; an inline entry pair is compared by its KV bytes (the key leaf and the value
   slot's image); a differing value is diffed again under its key. Two vectors are walked trie slot against trie slot
   (the tail as one more leaf); a vector with a relaxed (RRB) node, or a map whose blocks this slab does not hold, is
   compared entry by entry instead — same answer, no pruning. Values whose images agree are equal (canonical form) —
   a NaN against a NaN included, where `=` says they differ (the MD-3 report's E1); values whose images differ are
   confirmed by `=` before a path is reported, so 0.0 against -0.0 is no difference.

   Keys come back from their leaves (kmap.vs tkn / tks / tkb / tkz, program_runtime.vs $k7tokey): [0][f64] a number, read
   as the integer it keyed · [1][text] a string, [1][':' text] a keyword, [1][0x01 text] a symbol · [2][b] a boolean ·
   [3] nil. The other leaves — a collection key ([4][sha]), a string escaped apart ([1][0x03 …]), a char ([1][0x04 …]),
   a double or exact number, a var, an identity key — are not decoded here: when one of them marks an entry that
   differs, that map's keys of those kinds are compared by `get` (diff-stats counts the fall-backs).

   (diff-stats old new) — {:paths (diff-paths old new) :nodes n :fallbacks m}: n the HAMT and vector nodes the walk read
   (a pair compared side by side is one, a one-sided subtree counts each node, root blocks are not counted — the
   research spike's shadiff count, docs/merkle/probes/md3/kernel_diff_counts.py); m the levels compared entry by entry.

   (watch-diff f) — watches stay Clojure's, (f key ref old new); this wraps a watch fn of five arguments so it is also
   handed the paths, as a delay: computed on first deref, never when the fn does not ask.

   A user namespace (no {:vs/lang true}, vs/docs/semantics.md): the `=` that confirms a difference is Clojure's, as the
   watches it serves are — under the language model (= 1 1.0) is true and {:a 1} against {:a 1.0} would read as equal.

   Every child is resolved through the kernel's page table before its bytes are read (slot-child below: a slot's
   INNER_OFFSET is its writer's, so a value whose pages this slab adopted at another base is walked as it is here).

   Reads only (vs.core/rt-addr, rt-block-text-bin, rt-child-image, rt-slot-value; every byte run read is a binary,
   vs.base.bin (U1b); the layout from rt-extcid-*, the kernel's
   one definition):
   no block is written, nothing is freed (rule 12 — the
   retire walk stays positional; a seal prunes a diff, never a reclamation)."
  (:require [vs.base.bin :as bytes]))   ; the binary (U1b: was vs.base.net.bytes, byte strings)

(def ^:private BASE 65536)
(def ^:private T-MAP 0xED)
(def ^:private T-HAMT 0x01)
(def ^:private T-COLL 0x03)
(def ^:private T-VEC 0x12)
(def ^:private VEC-TAIL 273)                          ;; vec.vs VEC_TAIL_OFF: the tail's slot; the trie's follows it
(def ^:private OWN (vs.core/rt-extcid-own))           ;; the own header's size: a body starts here, its type tag first
(def ^:private CPS (vs.core/rt-extcid-core))          ;; a slot: a child's 64-byte core; slots sit CPS apart (invariant D)
(def ^:private SHA-OFF (vs.core/rt-extcid-sha-off))   ;; a block's digest in its header, a child's in a slot
(def ^:private SHA-SIZE (vs.core/rt-extcid-sha-size))

(defn- rd [off n]
  (let [s (vs.core/rt-block-text-bin off n)]
    (when (nil? s) (throw (ex-info (str "merkle: " n " bytes at " off " are outside the slab") {:vs.merkle/fallback true})))
    s))

(defn- u32 [s o] (bytes/read-u32le s o))
(defn- u16 [s o] (bit-or (bytes/at s o) (bit-shift-left (bytes/at s (+ o 1)) 8)))
(defn- popcount [x] (loop [x x c 0] (if (zero? x) c (recur (bit-and x (dec x)) (inc c)))))
(defn- bit? [x b] (= 1 (bit-and (bit-shift-right x b) 1)))
(defn- pow2 [n] (loop [i 0 x 1] (if (< i n) (recur (inc i) (* 2 x)) x)))

(defn- same?
  "are the n bytes of sa at oa the n bytes of sb at ob — compared in place"
  [sa oa sb ob n]
  (loop [i 0]
    (cond (>= i n) true
          (= (bytes/at sa (+ oa i)) (bytes/at sb (+ ob i))) (recur (inc i))
          :else false)))

(defn- unresolved! [what off]
  (throw (ex-info (str "merkle: " what " at " off " is not in this slab") {:vs.merkle/fallback true})))

(defn- fallback? [e] (true? (:vs.merkle/fallback (ex-data e))))

;; ── a child, through the page table ─────────────────────────────────────────────────────────────────────────────────
;; A slot's INNER_OFFSET is the WRITER's absolute block offset (FORMAT.md §2.1): a page this slab adopted (a broker
;; adopting a client's pages, vs.tier's fault) sits at a base of this slab's own, and a block adopted by content
;; (rt-block-adopt!) is named by its SHA with no offset at all. The kernel's resolver answers the child in THIS slab:
;; the page CID's local region, the page table's rebase of an adopted page, the SHA table (eve.vs eve_slot_resolve,
;; through eve_slot_child's fault service — vs.core/rt-slot-value over the slot's 64 bytes). Every child the walk enters
;; is resolved so before a byte of it is read (B0's M1, 2026-10-24: the raw offset read another block's bytes in a broker
;; whose pages landed elsewhere — "merkle: block 20000704 is no HAMT node (tag 0)"). Resolving reads the slot, never the
;; child: it adds no node read.
(defn- slot-child
  "the offset in this slab of the block the 64-B slot at slab offset at names; 0 for an empty slot"
  [at]
  (let [v (vs.core/rt-slot-value (rd at CPS))]
    (if (nil? v) 0 (vs.core/rt-addr v))))

;; ── state: the paths in walk order (a transient vector), the nodes read, the levels compared entry by entry — each in a
;; volatile: one diff runs on one thread, and an atom's write would run the retire walk on every count (measured: 4.9 s
;; for 1% of 100k with atoms)
(defn- fresh-state [] {:paths (volatile! (transient [])) :nodes (volatile! 0) :fallbacks (volatile! 0)})
(defn- visit! [st] (vswap! (:nodes st) inc))
(defn- fell-back! [st] (vswap! (:fallbacks st) inc))
(defn- report! [st path] (vswap! (:paths st) conj! path))
(defn- mark [st] (count (deref (:paths st))))
(defn- truncate! [st m]
  (loop [] (when (> (mark st) m) (vswap! (:paths st) pop!) (recur))))

;; ── slot images ─────────────────────────────────────────────────────────────────────────────────────────────────────
;; A 64-B slot's image is the 32-byte SHA it carries (§2.6, invariant E) — what its parent's seal folds. A slot written
;; under the defer flag (eve.vs slot_store, L14 C5) holds 32 zero bytes there; its image is computed from the child
;; (rt-child-image, the image _slot_image folds), as core.vs child-sha does. A slot with no child (offset 0) and a zero
;; image is compared as the bytes it is. Images are read as binaries and compared by `=` (a binary = another of the same
;; bytes, core B1); nothing the walk keeps per node is a collection (a vector here is a root block and a tail node,
;; kilobytes, and a compiled program frees only what an atom's write replaces).
(defn- child-image
  "the 32-byte image of the child at offset c, computed now (vs.core/rt-child-image: the SHA band of its scratch block,
   read as one binary — before, eight word reads through a lazy mapcat and 32 one-byte pieces joined: ~40 blocks an
   image, measured to exhaust the slab once every slot of a linearly built vector was a deferred slot, eve.vs THE PENDING
   VECTOR SEAL). For a PENDING vector root or node the image computation seals the block itself (eve.vs vec_seal_pending),
   so its SHA reads afterwards."
  [c]
  (let [k (vs.core/rt-child-image c)
        img (rd (+ (vs.core/rt-addr k) SHA-OFF) SHA-SIZE)]
    (vs.core/rt-kstat-free k)
    img))

(defn- band
  "the 32-byte image of the slot at slab offset at: the SHA it carries, a deferred image computed from its child"
  [at]
  (let [b (rd (+ at SHA-OFF) SHA-SIZE)]
    (if (bytes/zero-at? b 0 SHA-SIZE)
      (let [c (slot-child at)]
        (if (>= c BASE) (child-image c) b))
      b)))

(defn- band= "do the slots at slab offsets a and b carry the same images" [a b] (= (band a) (band b)))
(defn- node-sha
  "the block's SHA; a PENDING vector root or node (a zero SHA — a linear construction's, eve.vs THE PENDING VECTOR SEAL) is
   sealed first through its image (child-image → vec_seal_pending) and then read"
  [x]
  (let [s (rd (+ x SHA-OFF) SHA-SIZE)]
    (if (bytes/zero-at? s 0 SHA-SIZE) (do (child-image x) (rd (+ x SHA-OFF) SHA-SIZE)) s)))
(defn- seal= "do the blocks at x and y carry the same SHA (a pending one sealed first)" [x y] (= (node-sha x) (node-sha y)))

;; ── keys ────────────────────────────────────────────────────────────────────────────────────────────────────────────
;; A key's leaf is read as a binary; its text is cut from the leaf's bytes as a string (rt-ssub over rt-bin-str). The
;; kernel's string form types a leaf by its lead byte — ':' a keyword, 0x01 a symbol — so a text that leads with one of them cannot come
;; back as a STRING this way: those strings ($str_key escapes them, [1][0x03 …]) and chars ([1][0x04 …]) are left to the
;; fall-back with the other leaves. A text whose first byte is 0x01 (B1 round 3: TXT1 in its index word) keys as
;; [1][0x03 0x01 …] (program_runtime.vs $txt1_key), never as the symbol's [1][0x01 …]: decode-key leaves it to the fall-back
;; and plain-string? refuses its lead, so neither arm below reads it as the symbol of its bytes.
(def ^:private UNDECODED :vs.merkle/undecoded)

(defn- text [leaf from] (vs.core/rt-ssub (vs.core/rt-bin-str leaf) from (bytes/len leaf)))

(defn- decode-key
  "the key the leaf (a binary) was minted from, or UNDECODED for a leaf not read here (the ns doc)"
  [leaf]
  (let [t (bytes/at leaf 0) n (bytes/len leaf)]
    (cond
      (= t 0) (let [d (vs.core/rt-dbl-bits (u32 leaf 5) (u32 leaf 1))]   ;; a Long within 2^53 ($num_key)
                (if (and (< d 2147483648) (> d -2147483649)) (int d) (long d)))
      (= t 2) (= 1 (bytes/at leaf 1))
      (= t 3) nil
      (= t 1) (if (= n 1)
                ""
                (let [c (bytes/at leaf 1)]
                  (cond (= c 58) (keyword (text leaf 2))
                        (= c 1) (symbol (text leaf 2))
                        (and (>= c 3) (<= c 8)) UNDECODED   ;; escaped string, char, exact number / double, var, identity, binary
                        :else (text leaf 1))))
      :else UNDECODED)))   ;; [4][sha]: a collection key

(defn- plain-string? [k]
  (and (string? k)
       (or (zero? (count k))
           (let [c (.charCodeAt k 0)] (not (or (= c 58) (and (>= c 1) (<= c 8))))))))

(defn- exotic-key?
  "a key whose leaf decode-key does not read: every key but nil, a boolean, a keyword, a symbol, a string that does not
   lead with ':' or 0x01..0x08, and an integer of magnitude under 2^53 ($num_key: a Long within 2^53 is the kernel's
   number key) — the complement of decode-key's arms, so a key is compared by the walk or by `get`, not by both (the
   sentinel itself, as a key, is compared by `get`)"
  [k]
  (or (= k UNDECODED)
      (not (or (nil? k) (true? k) (false? k) (keyword? k) (symbol? k) (plain-string? k)
               (and (int? k) (< k 9007199254740992) (> k -9007199254740992))))))

(declare diff*)

;; ── HAMT nodes ──────────────────────────────────────────────────────────────────────────────────────────────────────
;; hamt.vs: a bitmap node is [own header OWN][tag 0x01 @OWN][flags u16 @257][kv_total u16 @259][data bitmap @261][node
;; bitmap @265][children @269, CPS (64) B each][a 16-B key hash per entry][kv: per entry [klen u32][key leaf][vlen u32]
;; [value — a 64-B slot]]; a collision node is [tag 0x03][count u8 @257][hash @261][kv entries @293]. A node is read once, as
;; its bytes s; its entries are parsed in place as the walk passes them (p: an entry's offset in s).
(defn- node-bytes [off]
  (when (< off BASE) (unresolved! "a HAMT node" off))
  (let [h (rd (+ off OWN) 13) tag (bytes/at h 0)]
    (cond
      (= tag T-HAMT) (rd off (+ 269 (* (popcount (u32 h 9)) CPS) (* (popcount (u32 h 5)) 16) (u16 h 3)))
      ;; no kv_total in a collision node: read to the end of its entries, one entry at a time
      (= tag T-COLL) (let [n (bytes/at h 1)
                           end (loop [k 0 p 293]
                                 (if (>= k n)
                                   p
                                   (let [kl (u32 (rd (+ off p) 4) 0)]
                                     (recur (inc k) (+ p 8 kl (u32 (rd (+ off p 4 kl) 4) 0))))))]
                       (rd off end))
      :else (throw (ex-info (str "merkle: block " off " is no HAMT node (tag " tag ")") {:off off :tag tag})))))

(defn- hamt? [s] (= T-HAMT (bytes/at s OWN)))
(defn- kv0 [s] (if (hamt? s) (+ 269 (* (popcount (u32 s 265)) CPS) (* (popcount (u32 s 261)) 16)) 293))
(defn- entries-in [s] (if (hamt? s) (popcount (u32 s 261)) (bytes/at s 257)))
(defn- next-entry [s p] (let [kl (u32 s p)] (+ p 8 kl (u32 s (+ p 4 kl)))))
(defn- child-at "the child node i of the HAMT node at off, resolved (slot-child)" [off i]
  (let [c (slot-child (+ off 269 (* i CPS)))]
    (if (< c BASE) (unresolved! "a child node" c) c)))

(defn- leaf-at "the key leaf of the entry at p of the node at off (bytes s)" [off s p] (rd (+ off p 4) (u32 s p)))

(defn- entry
  "[leaf value-image] of the entry at p of the node at off (bytes s), materialized"
  [off s p]
  (let [kl (u32 s p) vl (u32 s (+ p 4 kl)) vo (+ p 8 kl)]
    [(rd (+ off p 4) kl) (if (= vl CPS) (band (+ off vo)) (rd (+ off vo) vl))]))

(defn- collect!
  "every entry of the subtree at off (bytes s), materialized (a one-sided subtree, or one beside an inline entry at the
   same bit position)"
  [st off s]
  (visit! st)
  (let [own (loop [k 0 p (kv0 s) acc []]
              (if (>= k (entries-in s)) acc (recur (inc k) (next-entry s p) (conj acc (entry off s p)))))]
    (reduce (fn [acc i] (let [c (child-at off i)] (into acc (collect! st c (node-bytes c)))))
            own (range (if (hamt? s) (popcount (u32 s 265)) 0)))))

;; cx — one map level's context, [st lv ex path]: the state, the two maps lv = [old new], the level's flag ex (a leaf
;; decode-key does not read marks an entry that differs; the level's keys of those kinds are then compared by `get`) and
;; the level's path. Bundled because a call of more than 8 arguments costs ~28 KB (9) to ~54 KB (10) of slab here, where
;; 1..8 cost none (measured; docs/merkle/lanes/MD-3-report-2026-10-19.md) — every fn here takes at most 8.
(defn- only! [cx leaf]
  (let [k (decode-key leaf)]
    (if (= k UNDECODED) (vreset! (nth cx 2) true) (report! (nth cx 0) (conj (nth cx 3) k)))))

(defn- value! [cx leaf]
  (let [k (decode-key leaf) lv (nth cx 1)]
    (if (= k UNDECODED)
      (vreset! (nth cx 2) true)
      (diff* (nth cx 0) (get (nth lv 0) k) (get (nth lv 1) k) (conj (nth cx 3) k)))))

(defn- entries-diff!
  "two materialized entry lists, matched by key leaf"
  [cx ga gb]
  (let [ib (into {} gb) ia (into {} ga)]
    (doseq [[leaf b] ga]
      (let [o (get ib leaf)]
        (cond (nil? o) (only! cx leaf)
              (not= b o) (value! cx leaf))))
    (doseq [[leaf _] gb]
      (when-not (contains? ia leaf) (only! cx leaf)))))

(defn- entry-pair!
  "the inline entries at pa of node oa (bytes sa) and pb of node ob (bytes sb), one bit position: by their KV bytes"
  [cx oa sa pa ob sb pb]
  (let [ka (u32 sa pa) kb (u32 sb pb)]
    (if (and (= ka kb) (same? sa (+ pa 4) sb (+ pb 4) ka))
      (let [va (u32 sa (+ pa 4 ka)) vb (u32 sb (+ pb 4 kb)) xa (+ pa 8 ka) xb (+ pb 8 kb)]
        (when-not (and (= va vb) (if (= va CPS) (band= (+ oa xa) (+ ob xb)) (same? sa xa sb xb va)))
          (value! cx (leaf-at oa sa pa))))
      (do (only! cx (leaf-at oa sa pa))
          (only! cx (leaf-at ob sb pb))))))

(defn- side
  "the entries at one bit position of one node, materialized: its inline entry, its child's subtree, or none"
  [st off s hd hc p c]
  (cond hd [(entry off s p)]
        hc (let [x (child-at off c)] (collect! st x (node-bytes x)))
        :else []))

(defn- node-diff!
  "the HAMT nodes at oa and ob (bytes sa, sb; a side may be nil) at one depth of one map level: a bit position at a time,
   a child pair entered only when the two slots' bands differ"
  [cx oa sa ob sb]
  (let [st (nth cx 0)]
    (cond
      (and sa sb (hamt? sa) (hamt? sb))
      (let [dba (u32 sa 261) nba (u32 sa 265) dbb (u32 sb 261) nbb (u32 sb 265)]
        (visit! st)
        (loop [bit 0 ca 0 cb 0 pa (kv0 sa) pb (kv0 sb)]
          (when (< bit 32)
            (let [hda (bit? dba bit) hca (bit? nba bit) hdb (bit? dbb bit) hcb (bit? nbb bit)]
              (cond
                (and hca hcb)
                (when-not (band= (+ oa 269 (* ca CPS)) (+ ob 269 (* cb CPS)))
                  (let [x (child-at oa ca) y (child-at ob cb)]
                    (node-diff! cx x (node-bytes x) y (node-bytes y))))
                (and hda hdb) (entry-pair! cx oa sa pa ob sb pb)
                (or hda hca hdb hcb)
                (entries-diff! cx (side st oa sa hda hca pa ca) (side st ob sb hdb hcb pb cb)))
              (recur (inc bit) (if hca (inc ca) ca) (if hcb (inc cb) cb)
                     (if hda (next-entry sa pa) pa) (if hdb (next-entry sb pb) pb))))))
      (or sa sb)
      ;; a collision node on either side, or a side with no node: the two subtrees' entries, matched by key
      (entries-diff! cx (if sa (collect! st oa sa) []) (if sb (collect! st ob sb) [])))))

(defn- map-child
  "the HAMT node under a HAMT-backed map value (hash, array or sorted: each keeps its entries in the HAMT, order outside
   the seal): its offset, 0 for an empty map, nil for a value this walk cannot read (no root block in this slab, a set, a
   root whose child is named by content and never faulted in)"
  [m]
  (let [off (vs.core/rt-addr m)]
    (when (and (number? off) (>= off BASE))
      ;; tag @OWN, count @257, the child's slot @261 (resolved: slot-child), the flag byte right past the slot
      ;; (hamt.vs ROOT_FLAGS_OFF, 261 + 64)
      (let [h (vs.core/rt-block-text-bin (+ off OWN) (+ 6 CPS))]
        (when (and (some? h) (= T-MAP (bytes/at h 0)) (zero? (bit-and (bytes/at h (+ 5 CPS)) 1)))
          (let [c (slot-child (+ off 261))]
            (cond (>= c BASE) c
                  (zero? (u32 h 1)) 0
                  :else nil)))))))

(defn- vec-block? [v]
  (let [off (vs.core/rt-addr v)]
    (and (number? off) (>= off BASE) (let [h (vs.core/rt-block-text-bin (+ off OWN) 1)] (and (some? h) (= T-VEC (bytes/at h 0)))))))

(defn- unchanged?
  "do the values x and y at one place need no descent: two maps or two vectors whose roots seal alike, other values `=`
   (a path is built only for a value that may differ)"
  [x y]
  (cond (and (map? x) (map? y)) (and (some? (map-child x)) (some? (map-child y))
                                     (seal= (vs.core/rt-addr x) (vs.core/rt-addr y)))
        (and (vector? x) (vector? y)) (and (vec-block? x) (vec-block? y) (seal= (vs.core/rt-addr x) (vs.core/rt-addr y)))
        :else (= x y)))

(defn- plain-map-diff!
  "the entry-by-entry comparison of the keys `pick` names, matched by `get`"
  [st a b path pick]
  (doseq [k (filter pick (keys a))]
    (if (contains? b k)
      (let [x (get a k) y (get b k)] (when-not (unchanged? x y) (diff* st x y (conj path k))))
      (report! st (conj path k))))
  (doseq [k (filter pick (keys b))]
    (when-not (contains? a k) (report! st (conj path k)))))

(defn- hwalk!
  "the HAMT walk under the map nodes ca, cb (0: an empty map) of one map level (cx): true, or false when it met a block
   this slab does not hold"
  [cx ca cb]
  (try (node-diff! cx (when (pos? ca) ca) (when (pos? ca) (node-bytes ca)) (when (pos? cb) cb) (when (pos? cb) (node-bytes cb)))
       true
       (catch Exception e (if (fallback? e) false (throw e)))))

(defn- any-key [_] true)

(defn- map-diff!
  "one map level: the HAMT walk, kept when it completes; when it meets a block this slab does not hold, what it reported
   (this level and below) is dropped back to the mark and the level is compared entry by entry — no path twice"
  [st a b path]
  (let [ca (map-child a) cb (map-child b)]
    (cond
      (not (and (some? ca) (some? cb))) (do (fell-back! st) (plain-map-diff! st a b path any-key))
      (seal= (vs.core/rt-addr a) (vs.core/rt-addr b)) nil
      :else
      (let [ex (volatile! false) m (mark st) ok (hwalk! [st [a b] ex path] ca cb)]
        (cond
          (not ok) (do (truncate! st m) (fell-back! st) (plain-map-diff! st a b path any-key))
          (deref ex) (do (fell-back! st) (plain-map-diff! st a b path exotic-key?)))))))

;; ── vectors ─────────────────────────────────────────────────────────────────────────────────────────────────────────
;; vec.vs: a root is [tag 0x12 @OWN][count @257][shift @261][tail_len @265][the tail's slot @273][the trie's slot, the next
;; CPS bytes: @337];
;; a node is [flags @257, bit 0 RELAXED][32 slots @265]. The trie holds [0, count - tail_len), its root at `shift`
;; (shift 0: the root is itself a leaf); a strict trie's every leaf is full, so the tail starts on a multiple of 32.
;; The walk's differences are integers, 2i + 1 for an index both vectors hold and 2i for one only one holds.
(defn- vec-root [v]
  (let [off (vs.core/rt-addr v)]
    (when (and (number? off) (>= off BASE))
      (let [h (vs.core/rt-block-text-bin off (+ VEC-TAIL CPS CPS))]
        (when (and (some? h) (= T-VEC (bytes/at h OWN)))
          (let [cnt (u32 h 257) tl (u32 h 265) tail (slot-child (+ off VEC-TAIL)) trie (slot-child (+ off VEC-TAIL CPS))]
            {:off off :cnt cnt :shift (u32 h 261) :tailoff (- cnt tl)
             :tail (when (>= tail BASE) tail) :trie (when (>= trie BASE) trie)}))))))

(defn- strict-root? [r]
  (and (zero? (mod (:tailoff r) 32))
       (or (zero? (:tailoff r)) (some? (:trie r)))
       (or (= (:cnt r) (:tailoff r)) (some? (:tail r)))))

(defn- strict-node!
  "an interior node a strict walk may enter: a relaxed one throws (the walk falls back)"
  [node]
  (when (bit? (u32 (rd (+ node 257) 4) 0) 0) (throw (ex-info "merkle: a relaxed vector node" {:vs.merkle/fallback true}))))

(defn- vchild
  "the node of root r at the level below, child c (range from clo) of node — or, where r has no node at this level (its
   trie is shallower), r's trie root when it sits exactly there"
  [r node level c clo]
  (if node
    (when (< clo (:tailoff r))
      (let [x (slot-child (+ node 265 (* c CPS)))]
        (if (>= x BASE) x (unresolved! "a vector node" x))))
    (when (and (:trie r) (= (- level 5) (:shift r)) (zero? clo)) (:trie r))))

(defn- leaf-base
  "the slab offset of the first element slot of the 32-element range from lo in root r — its trie leaf's or its tail's
   (+265) — or nil when r has no element there"
  [r nd lo]
  (cond
    (< lo (:tailoff r)) (if nd (+ nd 265) (throw (ex-info "merkle: no trie leaf" {:vs.merkle/fallback true})))
    (and (= lo (:tailoff r)) (< lo (:cnt r))) (+ (:tail r) 265)
    :else nil))

(defn- vleaf
  "the element slots of [lo, hi) side by side, each index that differs conj!'d onto acc"
  [ra rb lo hi na nb acc]
  (let [ba (leaf-base ra na lo) bb (leaf-base rb nb lo)]
    (reduce (fn [acc i]
              (let [pa (and (some? ba) (< i (:cnt ra))) pb (and (some? bb) (< i (:cnt rb))) o (* (- i lo) CPS)]
                (cond
                  (and pa pb) (if (band= (+ ba o) (+ bb o)) acc (conj! acc (+ (* 2 i) 1)))
                  (or pa pb) (conj! acc (* 2 i))
                  :else acc)))
            acc (range lo hi))))

(defn- vrange
  "the range [lo, lo + 2^(level+5)) of both vectors, na / nb their nodes covering it at `level` (nil: none there); vx is
   the pair's context [st ra rb maxc] (at most 8 arguments a call: see cx above)"
  [vx level lo na nb acc]
  (let [st (nth vx 0) ra (nth vx 1) rb (nth vx 2) maxc (nth vx 3)]
    (cond
      (and na nb (= (:tailoff ra) (:tailoff rb)) (seal= na nb))
      ;; equal subtrees hold equal elements up to the tries' end; a tail that starts inside this range is its own leaf
      (let [t (:tailoff ra)]
        (if (< t (+ lo (pow2 (+ level 5)))) (vleaf ra rb t (min (+ t 32) maxc) nil nil acc) acc))
      (zero? level) (do (when (or na nb) (visit! st)) (vleaf ra rb lo (min (+ lo 32) maxc) na nb acc))
      :else
      (let [span (pow2 level)]
        (when (or na nb) (visit! st))
        (when na (strict-node! na))
        (when nb (strict-node! nb))
        (loop [c 0 acc acc]
          (let [clo (+ lo (* c span))]
            (if (and (< c 32) (< clo maxc))
              (let [ca (vchild ra na level c clo) cb (vchild rb nb level c clo)]
                (recur (inc c)
                       (if (and (nil? ca) (nil? cb) (>= clo (:tailoff ra)) (>= clo (:tailoff rb)))
                         ;; past both tries: only the tails are here, one leaf range
                         (vleaf ra rb clo (min (+ clo 32) maxc) nil nil acc)
                         (vrange vx (- level 5) clo ca cb acc))))
              acc)))))))

(defn- top-level
  "the level of a node covering both vectors' ranges from 0: at least each trie root's shift"
  [ra rb maxc]
  (loop [l (max (if (:trie ra) (:shift ra) 0) (if (:trie rb) (:shift rb) 0))]
    (if (>= (pow2 (+ l 5)) maxc) l (recur (+ l 5)))))

(defn- at-level [r l] (when (and (:trie r) (= (:shift r) l)) (:trie r)))

(defn- vwalk
  "the differing indices of the strict vectors (roots ra, rb), coded 2i+1 / 2i, or nil when the walk meets a relaxed node
   or a block this slab does not hold"
  [st ra rb]
  (let [maxc (max (:cnt ra) (:cnt rb)) top (top-level ra rb maxc)]
    (try (persistent! (vrange [st ra rb maxc] top 0 (at-level ra top) (at-level rb top) (transient [])))
         (catch Exception e (if (fallback? e) nil (throw e))))))

(defn- plain-vec-diff! [st a b path]
  (let [ca (count a) cb (count b)]
    (doseq [i (range (max ca cb))]
      (if (and (< i ca) (< i cb))
        (let [x (nth a i) y (nth b i)] (when-not (unchanged? x y) (diff* st x y (conj path i))))
        (report! st (conj path i))))))

(defn- vec-diff! [st a b path]
  (let [ra (vec-root a) rb (vec-root b)]
    (cond
      (not (and ra rb (strict-root? ra) (strict-root? rb))) (do (fell-back! st) (plain-vec-diff! st a b path))
      (seal= (:off ra) (:off rb)) nil
      :else
      (let [d (vwalk st ra rb)]
        (if (nil? d)
          (do (fell-back! st) (plain-vec-diff! st a b path))
          (doseq [code d]
            (let [i (quot code 2)]
              (if (odd? code) (diff* st (nth a i) (nth b i) (conj path i)) (report! st (conj path i))))))))))

;; ── the diff ────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn- diff* [st a b path]
  (cond
    (and (map? a) (map? b)) (map-diff! st a b path)
    (and (vector? a) (vector? b)) (vec-diff! st a b path)
    (= a b) nil
    :else (report! st path)))

(defn diff-stats
  "{:paths [path …] :nodes n :fallbacks m} for old against new (the ns doc)"
  [old new]
  (let [st (fresh-state)]
    (diff* st old new [])
    {:paths (persistent! (deref (:paths st))) :nodes (deref (:nodes st)) :fallbacks (deref (:fallbacks st))}))

(defn diff-paths
  "the paths at which old and new differ (the ns doc): vectors of keys and indices, in walk order, none twice; [] when
   they are equal, [[]] when two values that are not both maps or both vectors differ"
  [old new]
  (:paths (diff-stats old new)))

(defn watch-diff
  "wraps f, a watch fn of five arguments (key ref old new paths), as a watch fn of Clojure's four: paths is a delay of
   (diff-paths old new), computed on its first deref"
  [f]
  (fn [k r old new] (f k r old new (delay (diff-paths old new)))))

;; ── the pages a value's blocks live in (B0's ruling, HEADER-RESTORE-STATUS.md 2026-10-24 1:08 PM ET) ────────
;; A client posts the pages its new blocks live in (B0's 11:10 AM ruling (b)). Naming them takes the nodes, not the
;; values: a map's HAMT nodes, a vector's tail and trie nodes, and the value block behind every entry and element slot
;; are blocks a reader enters that no value of the client's names, and the kernel places blocks by size class, each class
;; in its own pages. Every 64-B slot names its child's page — its PAGE_CID @0 (FORMAT.md §2.1; filled under the defer
;; flag too, L14 C5). The walk reads the slots each block holds, by the layouts the diff above reads: a map / set root's
;; child @261, a HAMT node's child nodes @269 and its entries' value slots (a collision node's from @293), a vector
;; root's tail @273 and trie @337 and its nodes' slots from @265 as the count and the shift bound them (a strict trie's
;; leaves are full; a relaxed node is refused by name). A list root is refused by name too (list.vs keeps an element's
;; root inline: vs.net.walk's "not portable"). Each child is entered through the kernel — slot-child, or the slot's value
;; for an entry or an element — as the diff does (M1); a value block (a string, a number …) holds no slot. A slot whose
;; page (held? cid) answers true is neither counted nor entered: an adopted page is never allocated from, so nothing
;; beneath it is new. A read for a post, not a collector — nothing is freed (rule 12 governs what frees memory).
;; px — the walk's context [held? pages cids seen]: the predicate, the CIDs in walk order and as a set (volatiles), the
;; block offsets entered (a block shared within the value is walked once).
(def ^:private T-LIST 0x13)

(defn- slot-cid "the PAGE_CID (32 hex) of the 64-B slot at slab offset at; nil when it names no page" [at]
  (let [c (rd at 16)] (when-not (bytes/zero-at? c 0 16) (bytes/hex c))))

(defn- page!
  "the slot at slab offset at, counted: true when it names a page `held?` does not answer true for (its CID kept once,
   in walk order) — a slot this walk enters"
  [px at]
  (let [cid (slot-cid at)]
    (cond (nil? cid) false
          ((nth px 0) cid) false
          :else (do (when-not (contains? (deref (nth px 2)) cid)
                      (vswap! (nth px 2) conj cid)
                      (vswap! (nth px 1) conj cid))
                    true))))

(defn- enter! "true the first time the block at off is entered" [px off]
  (if (contains? (deref (nth px 3)) off) false (do (vswap! (nth px 3) conj off) true)))

(declare pages-value!)

(defn- pages-slot! "a value's slot at `at` (an entry's, an element's): counted, and the value it names walked" [px at]
  (when (page! px at)
    (let [v (vs.core/rt-slot-value (rd at CPS))]
      (when (some? v) (pages-value! px v)))))

(defn- pages-hamt! "the HAMT or collision node at off: its child nodes, then its entries' value slots" [px off]
  (when (enter! px off)
    (let [s (node-bytes off)]
      (when (hamt? s)
        (doseq [i (range (popcount (u32 s 265)))]
          (let [at (+ off 269 (* i CPS))]
            (when (page! px at)
              (let [c (slot-child at)] (when (>= c BASE) (pages-hamt! px c)))))))
      (loop [k 0 p (kv0 s)]
        (when (< k (entries-in s))
          (let [kl (u32 s p)]
            (when (= CPS (u32 s (+ p 4 kl))) (pages-slot! px (+ off p 8 kl)))
            (recur (inc k) (next-entry s p))))))))

(defn- pages-vnode!
  "the vector node at `node`, `level` (0 a leaf), covering from lo: a leaf's element slots, an interior node's children
   — each below tailoff, where the tail begins"
  [px node level lo tailoff]
  (when (enter! px node)
    (when (bit? (u32 (rd (+ node 257) 4) 0) 0)
      (throw (ex-info "vs.merkle/block-pages: a relaxed vector node is not walked" {:off node})))
    (if (zero? level)
      (doseq [i (range (min 32 (- tailoff lo)))] (pages-slot! px (+ node 265 (* i CPS))))
      (let [span (pow2 level)]
        (doseq [c (range 32)]
          (let [clo (+ lo (* c span)) at (+ node 265 (* c CPS))]
            (when (and (< clo tailoff) (page! px at))
              (let [x (slot-child at)] (when (>= x BASE) (pages-vnode! px x (- level 5) clo tailoff))))))))))

(defn- pages-value!
  "the slots of the value v's block: a map's or a set's HAMT, a vector's tail and trie; a value block holds none"
  [px v]
  (let [off (vs.core/rt-addr v)]
    ;; a fixed-layout deftype instance (a kernel struct block) is refused by name, as vs.tier/write-pages refuses it: its
    ;; page would travel with the block's shape and layout words — this slab's addresses — and without its reference
    ;; fields' blocks, which this walk does not enter (lane M struct-defect, 2026-11-16)
    (when (vs.core/prog-h-struct? v)
      (throw (ex-info "vs.merkle/block-pages: a fixed-layout deftype instance is not walked" {:off off})))
    (when (and (or (map? v) (set? v) (vector? v) (list? v)) (number? off) (>= off BASE) (enter! px off))
      (let [tag (bytes/at (rd (+ off OWN) 1) 0)]
        (cond
          (= tag T-MAP)
          (let [at (+ off 261)]
            (when (page! px at) (let [c (slot-child at)] (when (>= c BASE) (pages-hamt! px c)))))

          (= tag T-VEC)
          (let [h (rd off (+ VEC-TAIL CPS CPS)) cnt (u32 h 257) tl (u32 h 265) tailoff (- cnt tl)]
            (when (and (pos? tl) (page! px (+ off VEC-TAIL)))
              (let [t (slot-child (+ off VEC-TAIL))]
                (when (and (>= t BASE) (enter! px t))
                  (doseq [i (range tl)] (pages-slot! px (+ t 265 (* i CPS)))))))
            (when (and (pos? tailoff) (page! px (+ off VEC-TAIL CPS)))
              (let [x (slot-child (+ off VEC-TAIL CPS))]
                (when (>= x BASE) (pages-vnode! px x (u32 h 261) 0 tailoff)))))

          (= tag T-LIST)
          (throw (ex-info "vs.merkle/block-pages: a list is not walked" {:off off}))

          :else nil)))))

(defn block-pages
  "the distinct page CIDs (32 hex), in walk order, of every block reachable from v — its root block; a map's or a set's
   HAMT nodes and every entry's value; a vector's tail, trie nodes and elements; recursively — never counting or
   entering a block whose page (held? cid) answers true (the section above). [] for a value with no page."
  [v held?]
  (let [px [held? (volatile! []) (volatile! #{}) (volatile! #{})]
        t (vs.core/rt-slot-text v)
        cid (when (string? t)
              (let [c (bytes/from-b64 t)] (when-not (bytes/zero-at? c 0 16) (bytes/hex-at c 0 16))))]
    (when (and (some? cid) (not (held? cid)))
      (vswap! (nth px 1) conj cid)
      (vswap! (nth px 2) conj cid)
      (pages-value! px v))
    (deref (nth px 1))))

;; ── the blocks a value reaches in a page set (ExtCID v3 invariant L, FORMAT.md §2.4, the gate's
;; claim/foreign-block) ─────────────────────────────────────────────────────────────────────────────────────────────────
;; The mark the gate's check reads: the slab offset of every block reachable from v whose page (in? cid) answers true —
;; v's root block; a map's or a set's HAMT and collision nodes; a vector's tail and trie nodes; every entry's and
;; element's value block, a scalar's included (invariant J: a string, a box, a keyword is a block of its own, named by
;; its slot's address band). The layouts are the ones the walks above read; each child is resolved through the kernel
;; (slot-child, rt-slot-value: M1) before a byte of it is read. A slot whose page in? does not answer true for — a block
;; the receiver holds, named by its own page or by its digest (CID zero) — is neither marked nor entered. A relaxed
;; vector node or a list root is marked and not entered: no writer posts one (vs.base.net.pages/write-pages refuses both), so what
;; it names in the set stays unmarked. A read, not a collector — nothing is written or freed (rule 12); the mark set is a
;; volatile local to one call.
(defn- in-slot? "does the 64-B slot at slab offset at name a page of the set" [in? at]
  (let [cid (slot-cid at)] (and (some? cid) (boolean (in? cid)))))

(defn- mark! "true the first time the block at off is marked" [mk off]
  (if (contains? (deref mk) off) false (do (vswap! mk conj off) true)))

(declare reach-value!)

(defn- reach-slot! "the value slot at `at`: the block it names marked, and walked, when its page is in the set" [in? mk at]
  (when (in-slot? in? at)
    (let [v (vs.core/rt-slot-value (rd at CPS))
          off (vs.core/rt-addr v)]
      (when (and (number? off) (>= off BASE)) (reach-value! in? mk v off)))))

(defn- reach-hamt! "the HAMT or collision node at off: marked, then its child nodes and its entries' value slots" [in? mk off]
  (when (mark! mk off)
    (let [s (node-bytes off)]
      (when (hamt? s)
        (doseq [i (range (popcount (u32 s 265)))]
          (let [at (+ off 269 (* i CPS))]
            (when (in-slot? in? at)
              (let [c (slot-child at)] (when (>= c BASE) (reach-hamt! in? mk c)))))))
      (loop [k 0 p (kv0 s)]
        (when (< k (entries-in s))
          (let [kl (u32 s p)]
            (when (= CPS (u32 s (+ p 4 kl))) (reach-slot! in? mk (+ off p 8 kl)))
            (recur (inc k) (next-entry s p))))))))

(defn- reach-vnode!
  "the vector node at `node`, `level` (0 a leaf), covering from lo: marked, then a leaf's element slots or an interior
   node's children — each below tailoff"
  [in? mk node level lo tailoff]
  (when (and (mark! mk node) (not (bit? (u32 (rd (+ node 257) 4) 0) 0)))
    (if (zero? level)
      (doseq [i (range (min 32 (- tailoff lo)))] (reach-slot! in? mk (+ node 265 (* i CPS))))
      (let [span (pow2 level)]
        (doseq [c (range 32)]
          (let [clo (+ lo (* c span)) at (+ node 265 (* c CPS))]
            (when (and (< clo tailoff) (in-slot? in? at))
              (let [x (slot-child at)] (when (>= x BASE) (reach-vnode! in? mk x (- level 5) clo tailoff))))))))))

(defn- reach-value! "the block of the value v at off: marked, then the slots of a map's, a set's or a vector's" [in? mk v off]
  (when (and (mark! mk off) (or (map? v) (set? v) (vector? v)))
    (let [tag (bytes/at (rd (+ off OWN) 1) 0)]
      (cond
        (= tag T-MAP)
        (let [at (+ off 261)]
          (when (in-slot? in? at) (let [c (slot-child at)] (when (>= c BASE) (reach-hamt! in? mk c)))))

        (= tag T-VEC)
        (let [h (rd off (+ VEC-TAIL CPS CPS)) cnt (u32 h 257) tl (u32 h 265) tailoff (- cnt tl)]
          (when (and (pos? tl) (in-slot? in? (+ off VEC-TAIL)))
            (let [t (slot-child (+ off VEC-TAIL))]
              (when (and (>= t BASE) (mark! mk t))
                (doseq [i (range tl)] (reach-slot! in? mk (+ t 265 (* i CPS)))))))
          (when (and (pos? tailoff) (in-slot? in? (+ off VEC-TAIL CPS)))
            (let [x (slot-child (+ off VEC-TAIL CPS))]
              (when (>= x BASE) (reach-vnode! in? mk x (u32 h 261) 0 tailoff)))))

        :else nil))))

(defn reached-blocks
  "the set of slab offsets of every block reachable from v whose page (in? cid) answers true — cid a page CID's 32 hex
   digits, or a set of them; v's own block when its page is in the set, then every block beneath it the section above
   enters. #{} for a value whose root block's page is not in the set, or that has no page."
  [v in?]
  (let [in? (if (set? in?) (fn [c] (contains? in? c)) in?)
        mk (volatile! #{})
        t (vs.core/rt-slot-text v)
        cid (when (string? t)
              (let [c (bytes/from-b64 t)] (when-not (bytes/zero-at? c 0 16) (bytes/hex-at c 0 16))))
        off (vs.core/rt-addr v)]
    (when (and (some? cid) (in? cid) (number? off) (>= off BASE))
      (reach-value! in? mk v off))
    (deref mk)))
