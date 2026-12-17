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

   A user namespace (no language marker, vs/docs/semantics.md): the `=` that confirms a difference is Clojure's, as the
   watches it serves are — under the language model (= 1 1.0) is true and {:a 1} against {:a 1.0} would read as equal.

   Every child is resolved through the kernel's page table before its bytes are read (slot-child below: a slot's
   INNER_OFFSET is its writer's, so a value whose pages this slab adopted at another base is walked as it is here).

   Reads only (vs.core/rt-addr, rt-block-text-bin, rt-child-image, rt-slot-value; every byte run read is a binary,
   vs.base.bin (U1b); the layout from rt-extcid-*, the kernel's
   one definition):
   no block is written, nothing is freed (rule 12 — the
   retire walk stays positional; a seal prunes a diff, never a reclamation).

   (opening r0 r1 paths [opts]), (opening* r0 r1 paths [opts]), (verify-opening r0-key r1-image paths opening [graft
   [opts]]) — THE REGION OPENING (FORMAT.md §2.9): the images of the blocks a walk from each root enters down a write's
   claimed paths, cut by the client from its slab, and the broker's check of them over the images alone (the section at
   the end of this file). opts {:reads [path …] :whole [path …]}: paths read and never claimed (a change below one is
   claim/extra-change), and paths whose values are read whole (every block beneath opened, so the value decodes) — the
   evaluator's reads beside the write's changes; a read-only atom is opened with r0 = r1 and no claimed path.
   (value-band v) — the 32-byte image a parent's slot carries for v."
  (:require [vs.base.bin :as bytes]   ; the binary (U1b: was vs.base.net.bytes, byte strings)
            [eve.net.xxh3 :as xxh]))  ; the HAMT's key hash (the kernel's xxhash.vs, ported path for path)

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

;; ══ THE REGION OPENING (FORMAT.md §2.9; aegis/docs/chat-peer/U2-REGION-OPENING.md §2–§3, §2a) ═══════════════════════
;; A write proves to the broker the region it touched: the images of the blocks a walk from R₀ and from R₁ enters down
;; the claimed paths, each keyed by its SHA (§2.6: a block's digest is the SHA-256 of its image, every child slot
;; replaced by the child's 32-byte image — so the chain of images from a root to a slot is a Merkle proof of that slot,
;; and an untouched child is 32 bytes in its parent's image, never sent).
;;
;; THE WALK is one, run by both ends over images only (`run-walk`): the client's `opening` runs it with a fetch that cuts
;; each image out of its own slab (eve.vs eve_block_image, vs.core/rt-block-image-bin; a value block's canonical bytes,
;; vs.base.net.walk/value-canon's rule) and keeps every image it was asked for — that set IS the opening; the broker's
;; `verify-opening` runs it with a fetch that only looks a key up in the opening it was handed. Nothing on the broker's
;; side reads the slab, resolves a slot, faults a block in or asks the store: a block the walk needs and the opening
;; lacks is a refusal, never a fetch.
;;
;; What the walk enters, side by side (side 0 the walk from R₀, side 1 from R₁):
;;   · the pruned diff of R₀ against R₁, restricted to the claimed paths: a pair of slots whose images agree is never
;;     entered; where they differ, the walk descends only along claimed keys — a difference at a key no claimed path
;;     names is `claim/extra-change` (as diff-paths reports it: a value absent on one side, or of another kind, is a
;;     difference at its own path, never descended); at a claimed path's end the whole pruned diff of the two values
;;     below it is entered (a new value's every block, a removed value's every block — the graft's lists name them);
;;   · then, per claimed path and side, the lookup that answers the evaluator: the blocks from the root to the slot, the
;;     value's own block. For a write whose paths are its changes these are blocks the diff already entered.
;; A map level is walked HAMT node against HAMT node, bit position by bit position (hamt.vs: the key's xxh3-128, five
;; bits a level, mask_hash's clamp at the last byte); where the two sides' shapes differ at a claimed position (a
;; collision made a child, a removal folded one back) both sides' entries under it are gathered and matched by key leaf,
;; each entry's hash checked against the bits that placed it. A vector is walked as a strict 32-way trie plus tail
;; (vec.vs): the common trie range node against node, pruned by image; the range past the shorter trie leaf against
;; leaf (a tail against the trie leaf it became, by image); an index present on one side only must be claimed. A
;; relaxed (RRB) node, which diff-paths compares entry by entry, is refused here by name: the broker cannot fall back.
;;
;; The broker's answer — what the evaluator reads, from images only — per claimed path and side: {:present true :band
;; image-hex [:value v] [:coll {...}] :in container} or {:present false :at where …}: an absent map key's proof position
;; (:empty-map, :empty-bit, :other-key — an entry of another key at the key's bit —, :collision — a bucket without it),
;; an index past a vector's count (:beyond-count), a parent that is no collection (:not-a-collection). :in is the
;; container read: {:kind :map :count n} or {:kind :vector :count n :tail-len l :tail band}. :value is decoded for an
;; inline scalar, a string or keyword block, and a collection whose every block the walk entered on that side.
;;
;; Refusals (data, as the gate's: {:ok false :reason r :detail d}):
;;   claim/opening-hash        an image in the opening does not hash to its key (a set root's key is its SHA XOR 0xEE…)
;;   claim/opening-incomplete  {:path p :sha s} a block the walk needs is not in the opening
;;   claim/extra-change        {:path p} a slot differs off the claimed paths (a map's count against its claimed keys too)
;;   claim/graft-mismatch      the graft's branch / retired lists are not the blocks entered on side 1 only / side 0 only
;;   claim/opening-malformed   {:sha s :reason r} an image that is no block of its place (a length, a bitmap, an entry
;;                             hash that does not place it, a relaxed vector node)
;;   claim/opening-path        {:path p} a path key whose kernel key leaf this namespace does not encode (a collection,
;;                             a double, a string that leads with ':' or 0x01..0x08 or passes 1,950 bytes)
(def ^:private IMG SHA-SIZE)
;; an attested record's band (FORMAT.md §2.6: digest = SHA-256(image ‖ hdr[64..191]) when ATTESTED is set): its root's
;; image in an opening is followed by the band, EPOCH ‖ SPEC_ID ‖ GROUP_ROOT ‖ PRINCIPAL_COMMIT ‖ EVALUATOR
(def ^:private ATT 128)
(def ^:private ATT-OFF 64)
(def ^:private ZERO-BAND (apply str (repeat 64 "0")))
;; the 16-byte CIDs (hex, as the bytes lie) of the scalars a slot images INLINE ([CID][payload][zeros], eve.vs
;; _tier2_span; the same table as vs.base.net.walk/TIER2-SPAN): payload span and kind
(def ^:private TIER2
  {"eaeaeaeaeaeaeaeaeeeeeeeeeeeeeeee" [0 :nil] "88888888888888889999999999999999" [0 :false]
   "ababababababababc4c4c4c4c4c4c4c4" [0 :true] "d1d0d0d0d0d0d0d01379116eb4d4d4d4" [4 :int32]
   "f6f6f6f6f6f6f6f6f4f4f4f4f4f4f4f4" [8 :float64] "f5f5f5f5f5f5f5f5f3f3f3f3f3f3f3f3" [8 :long]
   "f6f6f6f6f6f6f6f65550413264626c20" [8 :double] "f6f6f6f6f6f6f6f6555041326c6e6720" [16 :plong]})
(def ^:private STRING-LEAF "329d9c9b9a999897aaaaaaaaaaaaaaaa")
(def ^:private KEYWORD-CID "ddddddddddddddddeeeeeeeeeeeeeeee")
(def ^:private FLAT-TK #{"7779656b" "6e676962" "63656462" "6f746172" "666c776b" "666c6863"})

(defn- refuse! [reason detail] (throw (ex-info (str "vs.merkle: " reason) {:vs.merkle/refusal reason :vs.merkle/detail detail})))
(defn- bad! [band why] (refuse! :claim/opening-malformed {:sha band :reason why}))

(defn- raw? [b] (and (string? b) (> (count b) 4) (= "raw:" (subs b 0 4))))

(defn- tier2-band?
  "is the band (64 hex) an inline scalar image"
  [b]
  (let [t (get TIER2 (subs b 0 32))]
    (and (some? t) (= (subs b (+ 32 (* 2 (nth t 0))) 64) (subs ZERO-BAND (+ 32 (* 2 (nth t 0))) 64)))))

(defn- block?
  "does the value band b name a block (a collection or a value block) — not empty, not an inline scalar, not raw bytes"
  [b]
  (and (string? b) (= 64 (count b)) (not= b ZERO-BAND) (not (tier2-band? b))))

(defn- sha-hex [b] (bytes/hex (vs.core/rt-crypto-sha256 b)))

;; XOR 0xEE flips each nibble with 0xE (vs.base.net.walk/xor-ee): a set root's key, its SHA XOR 0xEE…
(def ^:private HEXD "0123456789abcdef")
(defn- xor-ee [h]
  (apply str (map (fn [i] (let [c (.charCodeAt h i) v (if (<= c 57) (- c 48) (- c 87))] (subs HEXD (bit-xor v 14) (inc (bit-xor v 14)))))
                  (range (count h)))))

;; ── the images, parsed ──────────────────────────────────────────────────────────────────────────────────────────────
;; Each kind's image is its block's [tag][payload] with every slot imaged as 32 bytes (eve.vs _ser_walk; the positions
;; are vs.base.net.walk/slot-positions'): a map / set root [0xED][count u32][child 32] (37 B) · a vector root [0x12][count
;; u32][shift u32][tail_len u32][pad u32][tail 32][trie 32] (81 B) · a vector node [0x12][flags u32, bit 0 RELAXED][pad
;; u32][its occupied slots, 32 B each] · a bitmap node [0x01][flags u16][kv_total u16][data bitmap u32 @5][node bitmap
;; u32 @9][children, 32 B each @13][a 16-B key hash per inline entry][entries] · a collision node [0x03][count u8][pad 3]
;; [hash 16 @5][16 zero][entries @37] — an entry [klen u32][key leaf][vlen u32][value: a 64-B slot imaged as 32 B, at
;; walk index < 32 (_ser_kv_values); any other value its raw bytes] · a list root or node [0x13][…][slot @5][value @37]
;; · a value block (a string, a keyword …) its canonical bytes [CID or typekey 16][count u32][…][bytes]. Every parse
;; names the slots' block offsets beside their image offsets (:slots [[block image] …]) — the client's fetch resolves a
;; child through them — and their bands (:kb).
(defn- band-or-nil [img o] (when-not (bytes/zero-at? img o IMG) (bytes/hex-at img o IMG)))

(defn- value-image? [img]
  (and (>= (bytes/len img) 24)
       (let [h (bytes/hex-at img 0 16)] (or (= h STRING-LEAF) (= h KEYWORD-CID) (contains? FLAT-TK (subs h 0 8))))))

(defn- parse-kv
  "the n kv entries of img from image offset p (block offset q; walk index idx0 for the first): [entries slots end]"
  [img band p q n idx0]
  (let [len (bytes/len img)]
    (loop [j 0 p p q q es (transient []) ss (transient [])]
      (if (>= j n)
        [(persistent! es) (persistent! ss) p]
        (do
          (when (> (+ p 4) len) (bad! band :kv))
          (let [kl (u32 img p) vo (+ p 4 kl)]
            (when (> (+ vo 4) len) (bad! band :kv))
            (let [vl (u32 img vo) x (+ vo 4) slot? (and (= vl CPS) (< (+ idx0 j) 32)) w (if slot? IMG vl)]
              (when (> (+ x w) len) (bad! band :kv))
              (recur (inc j) (+ x w) (+ q 8 kl vl)
                     (conj! es {:leaf (bytes/slice img (+ p 4) vo)
                                :v (if slot? (bytes/hex-at img x IMG) (str "raw:" (bytes/hex-at img x vl)))})
                     (if slot? (conj! ss [(+ q 8 kl) x]) ss)))))))))

(defn- bits-of "the set bits of a u32, low first" [x] (filterv (fn [b] (bit? x b)) (range 32)))

(defn- parse-hamt [band img]
  (let [n (bytes/len img)]
    (when (< n 13) (bad! band :hamt-node))
    (let [dbm (u32 img 5) nbm (u32 img 9) cb (bits-of nbm) db (bits-of dbm) cc (count cb) dc (count db)
          h0 (+ 13 (* cc IMG)) kv (+ h0 (* dc 16))]
      (when-not (zero? (bit-and dbm nbm)) (bad! band :bitmaps))
      (when (> kv n) (bad! band :hamt-node))
      (let [r (parse-kv img band kv (+ 269 (* cc CPS) (* dc 16)) dc cc)
            es (vec (map-indexed (fn [j e] (assoc e :hash (bytes/slice img (+ h0 (* 16 j)) (+ h0 (* 16 j) 16)) :bit (nth db j)))
                                 (nth r 0)))
            kids (mapv (fn [i] (bytes/hex-at img (+ 13 (* i IMG)) IMG)) (range cc))
            pos (persistent! (reduce (fn [t i] (assoc! t (nth cb i) [:node (nth kids i)]))
                                     (reduce (fn [t e] (assoc! t (:bit e) [:data e])) (transient (vec (repeat 32 nil))) es)
                                     (range cc)))
            slots (into (mapv (fn [i] [(+ 269 (* i CPS)) (+ 13 (* i IMG))]) (range cc)) (nth r 1))]
        (when (not= (nth r 2) n) (bad! band :length))
        {:t :hamt :pos pos :entries es :slots slots}))))

(defn- parse-coll [band img]
  (let [n (bytes/len img)]
    (when (< n 37) (bad! band :collision-node))
    (let [h (bytes/slice img 5 21)
          r (parse-kv img band 37 293 (bytes/at img 1) 0)]
      (when (not= (nth r 2) n) (bad! band :length))
      {:t :coll :hash h :entries (mapv (fn [e] (assoc e :hash h)) (nth r 0)) :slots (nth r 1)})))

(defn- parse*
  "the parsed image img of the block keyed band"
  [band img]
  (let [n (bytes/len img)
        p (cond
            (value-image? img) {:t :value :slots []}
            (zero? n) (bad! band :empty)
            :else
            (let [tag (bytes/at img 0)]
              (cond
                (= tag T-MAP) (do (when-not (or (= n 37) (= n (+ 37 ATT))) (bad! band :map-root))
                                  (cond-> {:t :map :count (u32 img 1) :child (band-or-nil img 5) :slots [[261 5]]}
                                    (= n (+ 37 ATT)) (assoc :attested (bytes/slice img 37 n))))
                (= tag T-VEC)
                (if (or (= n 81) (= n (+ 81 ATT)))
                  (cond-> {:t :vec :count (u32 img 1) :shift (u32 img 5) :tl (u32 img 9) :tail (band-or-nil img 17)
                           :trie (band-or-nil img 49) :slots [[VEC-TAIL 17] [(+ VEC-TAIL CPS) 49]]}
                    (= n (+ 81 ATT)) (assoc :attested (bytes/slice img 81 n)))
                  (do (when (or (< n 9) (not (zero? (mod (- n 9) IMG)))) (bad! band :vector-node))
                      (let [k (quot (- n 9) IMG)]
                        {:t :vnode :relaxed (bit? (u32 img 1) 0)
                         :bands (mapv (fn [i] (bytes/hex-at img (+ 9 (* i IMG)) IMG)) (range k))
                         :slots (mapv (fn [i] [(+ 265 (* i CPS)) (+ 9 (* i IMG))]) (range k))})))
                (= tag T-HAMT) (parse-hamt band img)
                (= tag T-COLL) (parse-coll band img)
                (= tag T-LIST) {:t :list :slots (if (= n (+ 5 IMG)) [[261 5]] [[261 5] [(+ 261 CPS) (+ 5 IMG)]])}
                :else (bad! band :tag))))]
    (assoc p :kb (mapv (fn [s] (bytes/hex-at img (nth s 1) IMG)) (:slots p)))))

;; ── keys: the kernel's key leaf and its hash ────────────────────────────────────────────────────────────────────────
;; The leaf a path key is stored under (kmap.vs tkn / tks / tkb / tkz through program_runtime.vs $k7tokey): nil [3] · a
;; boolean [2][0|1] · an integer of magnitude under 2^53 [0][its f64, little-endian] · a keyword [1][':' text] · a symbol
;; [1][0x01 text] · a string [1][its bytes] (one that leads with ':' or 0x01..0x08 is escaped apart, and one past 1,950
;; bytes is keyed by content — neither is encoded here). Its hash is xxh3-128 of the leaf, the 16 bytes big-endian hi
;; then lo as the kernel stores them (eve.net.xxh3, the kernel's xxhash.vs ported path for path).
(defn- f64-int-bytes
  "the IEEE-754 binary64 of the integer n (|n| < 2^53), little-endian"
  [n]
  (if (zero? n)
    (bytes/of-ints [0 0 0 0 0 0 0 0])
    (let [neg (neg? n) a (if neg (- n) n)
          e (loop [e 0 p 2] (if (> p a) e (recur (inc e) (* p 2))))
          m (- (* a (pow2 (- 52 e))) 4503599627370496)
          hi (+ (if neg 2147483648 0) (* (+ e 1023) 1048576) (quot m 4294967296))]
      (bytes/join [(bytes/u32le (mod m 4294967296)) (bytes/u32le hi)]))))

(defn- key-leaf "the kernel key leaf of k (a binary), nil for a kind not encoded here" [k]
  (cond (nil? k) (bytes/of-ints [3])
        (true? k) (bytes/of-ints [2 1])
        (false? k) (bytes/of-ints [2 0])
        (and (int? k) (< k 9007199254740992) (> k -9007199254740992)) (bytes/join [(bytes/of-ints [0]) (f64-int-bytes k)])
        (keyword? k) (bytes/join [(bytes/of-ints [1]) (bytes/bin (str k))])
        (symbol? k) (bytes/join [(bytes/of-ints [1 1]) (bytes/bin (str k))])
        (plain-string? k) (let [b (bytes/bin k)] (when (<= (bytes/len b) 1950) (bytes/join [(bytes/of-ints [1]) b])))
        :else nil))

(defn- key-hash "the 16-byte xxh3-128 of a key leaf, as the kernel stores it" [leaf]
  (bytes/of-ints (xxh/xxh3-128 (bytes/ints leaf))))

(defn- hslice
  "the 5-bit slice of the 16-byte hash h at depth d (hamt.vs mask_hash: bits 5d.., the last byte read alone)"
  [h d]
  (let [sh (* 5 d) bi (bit-shift-right sh 3) bo (bit-and sh 7)
        c (if (>= bi 15) (bytes/at h 15) (bit-or (bytes/at h bi) (bit-shift-left (bytes/at h (inc bi)) 8)))]
    (bit-and (bit-shift-right c bo) 31)))

(defn- leaf-key "a path element for the leaf: the key it decodes to, or {:leaf hex}" [leaf]
  (let [k (decode-key leaf)] (if (= k UNDECODED) {:leaf (bytes/hex leaf)} k)))

;; ── the claimed paths, as a trie ────────────────────────────────────────────────────────────────────────────────────
;; {:end bool :kids {key node}}: :end, a path ends here — it covers every change at and below its place; WILD, the
;; node below an end
(def ^:private WILD {:end true :kids {}})
(defn- pt-add [nd p]
  (if (empty? p)
    (assoc nd :end true)
    (let [k (first p)]
      (assoc nd :kids (assoc (:kids nd) k (pt-add (or (get (:kids nd) k) {:end false :kids {}}) (rest p)))))))
(defn- ptrie [paths] (reduce (fn [t p] (pt-add t (vec p))) {:end false :kids {}} paths))
(defn- sub [nd k] (cond (nil? nd) nil (:end nd) WILD :else (get (:kids nd) k)))

;; ── the walk's context: [fetch reads entered-0 entered-1 parsed] ────────────────────────────────────────────────────
(defn- ox-new [fetch] {:fetch fetch :reads (volatile! 0) :ent [(volatile! #{}) (volatile! #{})] :parsed (volatile! {})})

(defn- fetch!
  "the image keyed band, through the walk's fetch, entered on `side` — a read counted; a band the fetch does not answer
   is claim/opening-incomplete"
  [ox side band path]
  (let [img ((:fetch ox) band)]
    (vswap! (:reads ox) inc)
    (when (nil? img) (refuse! :claim/opening-incomplete {:path path :sha band}))
    (vswap! (nth (:ent ox) side) conj band)
    img))

(defn- node! "the parsed block keyed band, entered on side" [ox side band path]
  (let [img (fetch! ox side band path)]
    (or (get (deref (:parsed ox)) band)
        (let [p (parse* band img)] (vswap! (:parsed ox) assoc band p) p))))

(defn- hnode! "a HAMT bitmap or collision node" [ox side band path]
  (let [p (node! ox side band path)]
    (when-not (contains? #{:hamt :coll} (:t p)) (bad! band :not-a-hamt-node))
    p))

(defn- vnode! "a strict vector node" [ox side band path]
  (when (nil? band) (bad! band :missing-vector-node))
  (let [p (node! ox side band path)]
    (when-not (= :vnode (:t p)) (bad! band :not-a-vector-node))
    (when (:relaxed p) (bad! band :relaxed-vector-node))
    p))

(declare diff-val!)

(defn- enter-all!
  "every block beneath the band on side (a value no claim descends: new or removed whole)"
  [ox side band path]
  (when (block? band)
    (doseq [b (:kb (node! ox side band path))] (enter-all! ox side b path))))

;; ── maps ────────────────────────────────────────────────────────────────────────────────────────────────────────────
;; ks — one map level's claimed keys: :all under an end, else [{:k :leaf :hash :nd} …]
(defn- kinfo [nd path]
  (if (:end nd)
    :all
    (mapv (fn [kv]
            (let [k (first kv) leaf (key-leaf k)]
              (when (nil? leaf) (refuse! :claim/opening-path {:path (conj path k)}))
              {:k k :leaf leaf :hash (key-hash leaf) :nd (second kv)}))
          (:kids nd))))
(defn- ks-at [ks d bit] (if (= ks :all) :all (filterv (fn [x] (= bit (hslice (:hash x) d))) ks)))
(defn- ks-none? [ks] (and (not= ks :all) (empty? ks)))
(defn- claim-of "[key node] of the claimed key with this leaf, or nil" [ks leaf]
  (if (= ks :all)
    [(leaf-key leaf) WILD]
    (some (fn [x] (when (= leaf (:leaf x)) [(:k x) (:nd x) (:hash x)])) ks)))

(defn- placed?
  "does the hash h lead to the position whose bits (from depth 0) are bits"
  [h bits]
  (loop [i 0] (cond (>= i (count bits)) true (= (nth bits i) (hslice h i)) (recur (inc i)) :else false)))

(defn- gather!
  "the entries beneath the position content c ([:data e], [:node band] or nil) at the bit path bits, on side — every
   block entered, each entry's hash checked against the bits that placed it"
  [ox side c bits path]
  (cond
    (nil? c) []
    (= :data (nth c 0)) (let [e (nth c 1)] (when-not (placed? (:hash e) bits) (bad! nil :entry-placement)) [e])
    :else
    (let [band (nth c 1) n (hnode! ox side band path)]
      (if (= :coll (:t n))
        (do (when-not (placed? (:hash n) bits) (bad! band :collision-placement)) (:entries n))
        (reduce (fn [acc bit] (into acc (gather! ox side (nth (:pos n) bit) (conj bits bit) path)))
                [] (range 32))))))

(declare gather-diff! hdiff!)

(defn- unclaimed!
  "the position contents cs = [c0 c1] differ where no claimed key lies: claim/extra-change, named at the differing
   entry's key where the images at hand reach it (a deeper node the opening lacks names the map's own path)"
  [ox cs path d bits]
  (let [c0 (nth cs 0) c1 (nth cs 1)]
    (try (if (and (= :node (first c0)) (= :node (first c1)))
           (hdiff! ox [(nth c0 1) (nth c1 1)] (inc d) [] path bits)
           (gather-diff! ox cs [] path bits))
         (catch Exception e
           (when (= :claim/extra-change (:vs.merkle/refusal (ex-data e))) (throw e))))
    (refuse! :claim/extra-change {:path path})))

(defn- gather-diff!
  "two position contents cs = [c0 c1] whose shapes differ: both sides' entries matched by key leaf — an unclaimed entry
   must be the same on both, a claimed one's values are diffed under its node"
  [ox cs ks path bits]
  (let [g0 (gather! ox 0 (nth cs 0) bits path) g1 (gather! ox 1 (nth cs 1) bits path)
        m0 (into {} (map (fn [e] [(:leaf e) e]) g0)) m1 (into {} (map (fn [e] [(:leaf e) e]) g1))]
    (doseq [leaf (distinct (concat (map :leaf g0) (map :leaf g1)))]
      (let [e0 (get m0 leaf) e1 (get m1 leaf) c (claim-of ks leaf)]
        (if (nil? c)
          (when-not (and e0 e1 (= (:v e0) (:v e1)) (= (:hash e0) (:hash e1)))
            (refuse! :claim/extra-change {:path (conj path (leaf-key leaf))}))
          (do (when (and e0 e1 (not= (:hash e0) (:hash e1))) (bad! nil :entry-hash))
              (when (and e1 (some? (nth c 2 nil)) (not= (:hash e1) (nth c 2))) (bad! nil :entry-hash))
              (diff-val! ox (:v e0) (:v e1) (nth c 1) (conj path (nth c 0)))))))))

(defn- hdiff!
  "the HAMT nodes hs = [h0 h1] (bands; nil: none) at depth d of one map level, claimed keys ks: a position at a time, a
   child pair entered only when their bands differ"
  [ox hs d ks path bits]
  (let [h0 (nth hs 0) h1 (nth hs 1)]
    (when-not (= h0 h1)
      (let [n0 (when h0 (hnode! ox 0 h0 path)) n1 (when h1 (hnode! ox 1 h1 path))]
        (if (and n0 n1 (= :hamt (:t n0)) (= :hamt (:t n1)))
          (loop [bit 0]
            (when (< bit 32)
              (let [c0 (nth (:pos n0) bit) c1 (nth (:pos n1) bit)]
                (when-not (= c0 c1)
                  (let [kb (ks-at ks d bit)]
                    (cond
                      (ks-none? kb) (unclaimed! ox [c0 c1] path d (conj bits bit))
                      (and (= :node (first c0)) (= :node (first c1)))
                      (hdiff! ox [(nth c0 1) (nth c1 1)] (inc d) kb path (conj bits bit))
                      :else (gather-diff! ox [c0 c1] kb path (conj bits bit))))))
              (recur (inc bit))))
          (gather-diff! ox [(when h0 [:node h0]) (when h1 [:node h1])] ks path bits))))))

(defn- hlookup
  "the key (leaf, hash) under the HAMT node band (nil: an empty map), on side: {:present true :v band} or its absence's
   proof position"
  [ox side band leaf h path]
  (if (nil? band)
    {:present false :at :empty-map}
    (loop [band band d 0]
      (when (> d 25) (bad! band :depth))
      (let [n (hnode! ox side band path)]
        (if (= :coll (:t n))
          (let [e (some (fn [e] (when (= leaf (:leaf e)) e)) (:entries n))]
            (if e {:present true :v (:v e)} {:present false :at :collision :depth d :node band}))
          (let [bit (hslice h d) c (nth (:pos n) bit)]
            (cond (nil? c) {:present false :at :empty-bit :depth d :bit bit :node band}
                  (= :node (nth c 0)) (recur (nth c 1) (inc d))
                  (= leaf (:leaf (nth c 1))) (do (when (not= h (:hash (nth c 1))) (bad! band :entry-hash))
                                                 {:present true :v (:v (nth c 1))})
                  :else {:present false :at :other-key :depth d :bit bit :node band})))))))

(defn- claim-map-diff!
  "two map roots p0 p1 under the claim node nd: the HAMT walk, then the count against the claimed keys' presence"
  [ox p0 p1 nd path]
  (let [ks (kinfo nd path)]
    (hdiff! ox [(:child p0) (:child p1)] 0 ks path [])
    (when-not (= ks :all)
      (let [delta (reduce (fn [acc x]
                            (+ acc (if (:present (hlookup ox 1 (:child p1) (:leaf x) (:hash x) (conj path (:k x)))) 1 0)
                               (if (:present (hlookup ox 0 (:child p0) (:leaf x) (:hash x) (conj path (:k x)))) -1 0)))
                          0 ks)]
        (when (not= delta (- (:count p1) (:count p0)))
          (refuse! :claim/extra-change {:path path :count [(:count p0) (:count p1)]}))))))

;; ── vectors ─────────────────────────────────────────────────────────────────────────────────────────────────────────
;; a root's tail starts at t = count − tail_len; a strict trie holds [0, t), full leaves, t a multiple of 32
(defn- tailoff [p] (- (:count p) (:tl p)))
(defn- vroot-check! [band p]
  (when (or (> (:tl p) 32) (> (:tl p) (:count p)) (not (zero? (mod (:shift p) 5))) (> (:shift p) 30)
            (and (pos? (:count p)) (zero? (:tl p))))
    (bad! band :vector-root))
  (when-not (zero? (mod (tailoff p) 32)) (bad! band :relaxed-vector))
  (when (and (pos? (tailoff p)) (nil? (:trie p))) (bad! band :vector-root)))

(defn- vtail! "the tail node of root p, its slots checked against tail_len" [ox side p path]
  (let [t (vnode! ox side (:tail p) path)]
    (when (not= (count (:bands t)) (:tl p)) (bad! (:tail p) :tail-length))
    t))

(defn- vleaf-band
  "the band of the trie leaf holding index i (< t) of root p, on side: the descent's nodes entered"
  [ox side p i path]
  (loop [band (:trie p) l (:shift p)]
    (if (zero? l)
      band
      (let [n (vnode! ox side band path) c (bit-and (bit-shift-right i l) 31)]
        (when (>= c (count (:bands n))) (bad! band :vector-node))
        (recur (nth (:bands n) c) (- l 5))))))

(defn- vget "the element band of index i (0 <= i < count) of root p, on side" [ox side p i path]
  (let [t (tailoff p)]
    (if (>= i t)
      (nth (:bands (vtail! ox side p path)) (- i t))
      (let [leaf (vnode! ox side (vleaf-band ox side p i path) path)]
        (when (not= 32 (count (:bands leaf))) (bad! nil :vector-leaf))
        (nth (:bands leaf) (bit-and i 31))))))

(defn- vclaimed? [nd i] (or (:end nd) (contains? (:kids nd) i)))

(defn- vcompare!
  "the element bands of [lo, hi) side by side (the nodes a b hold them from lo): a differing index must be claimed"
  [ox a b lo hi nd path]
  (loop [i lo]
    (when (< i hi)
      (let [x (nth (:bands a) (- i lo) nil) y (nth (:bands b) (- i lo) nil)]
        (when (or (nil? x) (nil? y)) (bad! nil :vector-leaf))
        (when-not (= x y)
          (if (vclaimed? nd i) (diff-val! ox x y (sub nd i) (conj path i)) (refuse! :claim/extra-change {:path (conj path i)}))))
      (recur (inc i)))))

(defn- claim-vchild [n p l c clo]
  (if n
    (nth (:bands n) c nil)
    (when (and (= (- l 5) (:shift p)) (zero? clo)) (:trie p))))

(defn- vtrie!
  "the common trie range [lo, min(lo + 2^(l+5), T)) of both roots, n0 / n1 their nodes at level l there (nil: that root's
   trie is shallower); vx = [ox p0 p1 nd path T]"
  [vx l lo n0 n1]
  (let [ox (nth vx 0) p0 (nth vx 1) p1 (nth vx 2) nd (nth vx 3) path (nth vx 4) T (nth vx 5)]
    (when (and (< lo T) (not (and n0 n1 (= n0 n1))))
      (let [hi (min (+ lo (pow2 (+ l 5))) T)]
        (if (zero? l)
          (vcompare! ox (vnode! ox 0 n0 path) (vnode! ox 1 n1 path) lo hi nd path)
          (let [a (when n0 (vnode! ox 0 n0 path)) b (when n1 (vnode! ox 1 n1 path)) span (pow2 l)]
            (loop [c 0]
              (let [clo (+ lo (* c span))]
                (when (and (< c 32) (< clo hi))
                  (vtrie! vx (- l 5) clo (claim-vchild a p0 l c clo) (claim-vchild b p1 l c clo))
                  (recur (inc c)))))))))))

(defn- vholder "the band of the block holding the 32 elements from lo (a multiple of 32, lo < count): a trie leaf or the tail"
  [ox side p lo path]
  (if (< lo (tailoff p)) (vleaf-band ox side p lo path) (:tail p)))

(defn- claim-vec-diff!
  "two vector roots p0 p1 (bands b0 b1) under the claim node nd: the indices on one side only (each claimed), the common
   trie range, then the range past the shorter trie, leaf against leaf"
  [ox p0 p1 nd path]
  (let [c0 (:count p0) c1 (:count p1) m (min c0 c1) T (min (tailoff p0) (tailoff p1))]
    (loop [i m]
      (when (< i (max c0 c1))
        (if (vclaimed? nd i)
          (diff-val! ox (when (< i c0) (vget ox 0 p0 i path)) (when (< i c1) (vget ox 1 p1 i path)) (sub nd i) (conj path i))
          (refuse! :claim/extra-change {:path (conj path i)}))
        (recur (inc i))))
    (when (pos? T)
      (let [l (max (:shift p0) (:shift p1))]
        (vtrie! [ox p0 p1 nd path T] l 0 (when (= l (:shift p0)) (:trie p0)) (when (= l (:shift p1)) (:trie p1)))))
    (loop [lo T]
      (when (< lo m)
        (let [h0 (vholder ox 0 p0 lo path) h1 (vholder ox 1 p1 lo path)]
          (when-not (= h0 h1)
            (let [a (if (< lo (tailoff p0)) (vnode! ox 0 h0 path) (vtail! ox 0 p0 path))
                  b (if (< lo (tailoff p1)) (vnode! ox 1 h1 path) (vtail! ox 1 p1 path))]
              (vcompare! ox a b lo (min (+ lo 32) m) nd path))))
        (recur (+ lo 32))))))

;; ── the diff of two values at one place ─────────────────────────────────────────────────────────────────────────────
(defn- diff-val!
  "the values with bands b0 b1 (nil: absent) at path under the claim node nd (nil: unclaimed)"
  [ox b0 b1 nd path]
  (cond
    (= b0 b1) nil
    (nil? nd) (refuse! :claim/extra-change {:path path})
    :else
    (let [p0 (when (block? b0) (node! ox 0 b0 path)) p1 (when (block? b1) (node! ox 1 b1 path))
          t0 (:t p0) t1 (:t p1)]
      (when (= t0 :vec) (vroot-check! b0 p0))
      (when (= t1 :vec) (vroot-check! b1 p1))
      (cond
        (and (= t0 :map) (= t1 :map)) (claim-map-diff! ox p0 p1 nd path)
        (and (= t0 :vec) (= t1 :vec)) (claim-vec-diff! ox p0 p1 nd path)
        (:end nd) (do (when p0 (doseq [b (:kb p0)] (enter-all! ox 0 b path)))
                      (when p1 (doseq [b (:kb p1)] (enter-all! ox 1 b path))))
        :else (refuse! :claim/extra-change {:path path})))))

;; ── the evaluator's reads ───────────────────────────────────────────────────────────────────────────────────────────
(defn- dbl-at [b o] (vs.core/rt-dbl-bits (u32 b (+ o 4)) (u32 b o)))
(defn- i64-at [b o] (+ (* (bytes/read-i32le b (+ o 4)) 4294967296) (u32 b o)))
;; :float64 is an UNMARKED FLOAT64 box (the :double band is the box marked UPA2dbl): the runtime's own number past i32
;; — the clock's (program_runtime.vs f905 → pnum), a Long literal's (mk_lng → lng_box). ec_nkind (eve_core.vs:112-134)
;; reads such a box as a Long when its value is integral within ±2^63 and not -0.0, else as a Double; rt-dbl-bits
;; (mk_dbl) marks it a Double whatever it holds, so a record's millisecond :ts read back from an opening was no integer
;; and eve.aegis.merkle field-of refused the record (claim/malformed, e2e B3's first post-message)
(defn- f64-at [b o]
  (let [d (dbl-at b o)]
    (if (and (>= d -9223372036854775808.0) (< d 9223372036854775808.0)
             (not (and (zero? (u32 b o)) (= 2147483648 (u32 b (+ o 4)))))
             (== d (long d)))
      (long d)
      d)))

(defn- tier2-value [band]
  (let [b (bytes/unhex band) k (nth (get TIER2 (subs band 0 32)) 1)]
    (case k
      :nil nil :false false :true true
      :int32 (bytes/read-i32le b 16)
      :float64 (f64-at b 16) :double (dbl-at b 16)
      :long (i64-at b 16) :plong (i64-at b 24))))

(defn- value-image-value [img]
  (let [h (bytes/hex-at img 0 16) n (u32 img 16) t (vs.core/rt-bin-str (bytes/slice img 24 (+ 24 n)))]
    (cond (= h STRING-LEAF) t
          (= h KEYWORD-CID) (keyword (subs t 1))
          (contains? #{"7779656b" "666c776b"} (subs h 0 8)) (keyword (if (= ":" (subs t 0 1)) (subs t 1) t))
          :else {:vs.merkle/opaque (bytes/hex img)})))

(declare decode-band decode-parse decode-entries decode-vnodes)

(defn- decode-node
  "the value of the parsed block p (band) from images entered on side — the volatile miss set when one is not"
  [dx p band]
  (case (:t p)
    :map (let [es (if (:child p) (decode-entries dx (:child p)) [])]
           (into {} (map (fn [e] [(decode-key (:leaf e)) (decode-band dx (:v e))]) es)))
    :vec (let [t (tailoff p)
               trie (if (pos? t) (decode-vnodes dx (:trie p) (:shift p)) [])
               tail (if (:tail p) (:bands (decode-parse dx (:tail p))) [])]
           (mapv (fn [b] (decode-band dx b)) (into trie tail)))
    (throw (ex-info "undecodable" {:vs.merkle/miss band}))))

(defn- decode-parse [dx band]
  (let [ox (nth dx 0) side (nth dx 1)]
    (when-not (contains? (deref (nth (:ent ox) side)) band) (throw (ex-info "not entered" {:vs.merkle/miss band})))
    (get (deref (:parsed ox)) band)))

(defn- decode-entries [dx band]
  (let [n (decode-parse dx band)]
    (if (= :coll (:t n))
      (:entries n)
      (reduce (fn [acc c] (cond (nil? c) acc (= :data (nth c 0)) (conj acc (nth c 1)) :else (into acc (decode-entries dx (nth c 1)))))
              [] (:pos n)))))

(defn- decode-vnodes [dx band l]
  (let [n (decode-parse dx band)]
    (if (zero? l) (:bands n) (reduce (fn [acc b] (into acc (decode-vnodes dx b (- l 5)))) [] (:bands n)))))

(defn- decode-band [dx band]
  (cond (not (string? band)) nil
        (raw? band) {:vs.merkle/raw (subs band 4)}
        (tier2-band? band) (tier2-value band)
        (= band ZERO-BAND) nil
        :else (let [p (decode-parse dx band)]
                (if (= :value (:t p))
                  (value-image-value ((:fetch (nth dx 0)) band))
                  (decode-node dx p band)))))

(defn- container [p]
  (case (:t p)
    :map {:kind :map :count (:count p)}
    :vec {:kind :vector :count (:count p) :tail-len (:tl p) :tail (:tail p)}
    {:kind (:t p)}))

(defn- value-info
  "the value at a path's end (its band), on side: its block entered; decoded where its every block is entered — and
   with whole? every block beneath it entered first, so it decodes (a block the opening lacks: claim/opening-incomplete)"
  [ox side band path whole?]
  (cond
    (raw? band) {:present true :band band}
    (not (block? band)) {:present true :band band :value (if (= band ZERO-BAND) nil (tier2-value band))}
    :else
    (let [_ (when whole? (enter-all! ox side band path))
          p (node! ox side band path)
          base (cond-> {:present true :band band}
                 (contains? #{:map :vec} (:t p)) (assoc :coll (container p))
                 (some? (:attested p)) (assoc :attested (:attested p)))]
      (try (assoc base :value (decode-band [ox side] band))
           (catch Exception e (if (contains? (ex-data e) :vs.merkle/miss) base (throw e)))))))

(defn- read-path
  "the evaluator's read of the path from the root band, on side (whole?: the value at its end read whole)"
  [ox side root path whole?]
  (if (empty? path)
    (value-info ox side root [] whole?)
    (loop [band root i 0]
      (let [k (nth path i) at (subvec (vec path) 0 (inc i))
            p (node! ox side band at)
            r (case (:t p)
                :map (let [leaf (key-leaf k)]
                       (when (nil? leaf) (refuse! :claim/opening-path {:path at}))
                       (hlookup ox side (:child p) leaf (key-hash leaf) at))
                :vec (do (vroot-check! band p)
                         (if (and (int? k) (>= k 0) (< k (:count p)))
                           {:present true :v (vget ox side p k at)}
                           {:present false :at :beyond-count :count (:count p)}))
                {:present false :at :not-a-collection :path (subvec (vec path) 0 i)})
            in (container p)]
        (cond
          (not (:present r)) (assoc r :in in)
          (= i (dec (count path))) (assoc (value-info ox side (:v r) at whole?) :in in)
          (block? (:v r)) (recur (:v r) (inc i))
          :else {:present false :at :not-a-collection :path at :in in})))))

(defn- run-walk
  "the walk over images (the section's notes) from the root keys r0 r1 down the paths, through fetch: {:values {path
   [side-0 side-1]} :reads n :ent [#{…} #{…}]} — or a refusal thrown. opts: :reads, paths read and never claimed (a
   change below one is claim/extra-change like any other); :whole, paths (claimed or read) whose values are read whole"
  [fetch r0 r1 paths opts]
  (let [ox (ox-new fetch)
        whole (set (map vec (:whole opts)))
        read (distinct (map vec (concat paths (:reads opts) (:whole opts))))]
    (diff-val! ox r0 r1 (ptrie paths) [])
    (let [values (into {} (map (fn [p] (let [w (contains? whole p)]
                                         [p [(read-path ox 0 r0 p w) (read-path ox 1 r1 p w)]]))
                               read))]
      {:values values :reads (deref (:reads ox))
       :ent [(deref (nth (:ent ox) 0)) (deref (nth (:ent ox) 1))]})))

(defn- lists
  "the blocks entered: :branch on side 1 only (the new tree's), :retired on side 0 only (the old tree's), :shared on
   both (read through an unchanged place) — each sorted"
  [ent]
  (let [e0 (nth ent 0) e1 (nth ent 1)]
    {:branch (vec (sort (remove (fn [k] (contains? e0 k)) e1)))
     :retired (vec (sort (remove (fn [k] (contains? e1 k)) e0)))
     :shared (vec (sort (filter (fn [k] (contains? e1 k)) e0)))}))

(defn- refusal [e]
  (let [d (ex-data e)]
    (when (contains? d :vs.merkle/refusal) {:ok false :reason (:vs.merkle/refusal d) :detail (:vs.merkle/detail d)})))

;; ── the client: the opening, cut from its own slab ──────────────────────────────────────────────────────────────────
(declare value-canon)

(def ^:private REGION 1048576)              ;; alloc.vs REGION_SIZE: regions sit REGION apart from BASE (HEADER_SIZE)
(def ^:private ADOPTED-OWNER 2147483646)    ;; alloc.vs PT_ADOPTED_OWNER, the word at a region's PHV2_OWNER (+44)
(def ^:private PAGE-MAGIC 1346455365)       ;; 'PAGE' LE, at a page region's base
(def ^:private EVCT-MAGIC 1413699141)       ;; 'EVCT' LE

(defn- adopted-region?
  "does off lie in a region holding an ADOPTED page — alloc.vs region_adopted_base: the region's owner word (+44) is
   PT_ADOPTED_OWNER and its magic PAGE or EVCT"
  [off]
  (let [h (rd (+ BASE (* (quot (- off BASE) REGION) REGION)) 48) m (u32 h 0)]
    (and (= ADOPTED-OWNER (u32 h 44)) (or (= m PAGE-MAGIC) (= m EVCT-MAGIC)))))

(defn- headed?
  "is the block at off ExtCID-headed (INNER_OFFSET its own offset, VERSION 3, ACTIVE: FORMAT.md §2.1) — the kernel's
   _hdr_live (eve.vs:2863-2891; no rt- builtin exposes it), its adopted branch included (K5, B0's build 2026-10-24;
   the region test is alloc.vs region_adopted_base, adopted-region? here): a block on an ADOPTED page keeps its
   writer's INNER_OFFSET, the same offset within its region, and is headed when it is no value kind and its region is
   an adopted page. Without that branch every collection of an adopted value (a relay's chat atom, a client's deref'd
   state) cut no image here (atom.broker e2e B3, 2026-12-06 12:30 AM ET: `the kernel cuts no image of block …`)"
  [off]
  (let [h (rd off (+ (vs.core/rt-extcid-flags-off) 4)) i (u32 h (vs.core/rt-extcid-inner-off))]
    (and (or (= off i)
             (and (>= i BASE) (>= off BASE) (= (mod (- i BASE) REGION) (mod (- off BASE) REGION))
                  (nil? (value-canon off)) (adopted-region? off)))
         (= (vs.core/rt-extcid-version) (bytes/at h (vs.core/rt-extcid-version-off)))
         (= 1 (bit-and (bytes/at h (vs.core/rt-extcid-flags-off)) (vs.core/rt-extcid-f-active))))))

(defn- attested? "does the headed block at off carry FLAGS.ATTESTED (FORMAT.md §2.3)" [off]
  (not (zero? (bit-and (u32 (rd off (+ (vs.core/rt-extcid-flags-off) 4)) (vs.core/rt-extcid-flags-off)) 2048))))

(defn- value-canon
  "the canonical bytes of the value block at off ([CID or typekey 16][count][0, a char's code point][bytes]: eve.vs
   _val_canon_sha — vs.base.net.walk/value-canon's rule), or nil for a block of no value kind"
  [off]
  (let [h (rd off 24) tk (bytes/hex-at h 0 4) n (u32 h 16) head (bytes/hex-at h 0 16)
        body (fn [] (if (pos? n) (rd (+ off 24) n) (binary)))]
    (cond
      (= STRING-LEAF head) (bytes/join [(bytes/slice h 0 20) (bytes/of-ints [0 0 0 0]) (body)])
      (and (= KEYWORD-CID head) (>= n 2) (< n BASE) (= 58 (bytes/at (rd (+ off 24) 1) 0)))
      (bytes/join [(bytes/slice h 0 20) (bytes/of-ints [0 0 0 0]) (body)])
      (contains? FLAT-TK tk)
      (bytes/join [(bytes/slice h 0 4) (bytes/of-ints (repeat 12 0)) (bytes/slice h 16 20)
                   (if (= tk "666c6863") (bytes/slice h 20 24) (bytes/of-ints [0 0 0 0])) (body)])
      :else nil)))

(defn value-band
  "the 32-byte image (64 hex) the value v's parent slot carries for it — a collection's SHA (a set's XOR 0xEE…), a value
   block's canonical SHA, an inline scalar's image: the band an opening's answer names a value by"
  [v]
  (bytes/hex-at (vs.core/rt-slot-bin v) SHA-OFF IMG))

(defn- client-fetch
  "the client's fetch: a band's image cut from this slab — the block reached through the slots of an image fetched
   before (offs: band → slab offset, seeded with the two roots)"
  [offs]
  (fn [band]
    (let [off (get (deref offs) band)]
      (when (and (number? off) (>= off BASE))
        (let [img (if (headed? off) (vs.core/rt-block-image-bin off) (value-canon off))
              ;; an attested record: its digest covers the band too (§2.6) — cut beside the image when the kernel's
              ;; image does not carry it, so the key the parent's slot names is the SHA of what is sent
              img (if (and (some? img) (headed? off) (attested? off) (not= band (sha-hex img)))
                    (bytes/join [img (rd (+ off ATT-OFF) ATT)])
                    img)]
          (when (nil? img) (throw (ex-info (str "vs.merkle/opening: the kernel cuts no image of block " off) {:off off})))
          (when (headed? off)
            (doseq [s (:slots (parse* band img))]
              (let [b (bytes/hex-at img (nth s 1) IMG)]
                (when (and (block? b) (not (contains? (deref offs) b)))
                  (let [c (slot-child (+ off (nth s 0)))] (when (>= c BASE) (vswap! offs assoc b c)))))))
          img)))))

(defn opening*
  "the client's walk for a write from r0 to r1 at the claimed paths (vectors of keys and indices, as get-in takes them):
   {:opening {sha → image} :branch [sha …] :retired [sha …] :shared [sha …] :values … :reads n} — :branch and :retired
   the swap's graft lists for this region (GRFT V3's branch, side 1 only; retired, side 0 only); throws the refusal the
   broker would answer (a change off the claimed paths: claim/extra-change)"
  ([r0 r1 paths] (opening* r0 r1 paths nil))
  ([r0 r1 paths opts]
  (let [b0 (value-band r0) b1 (value-band r1)
        offs (volatile! {b0 (vs.core/rt-addr r0) b1 (vs.core/rt-addr r1)})
        imgs (volatile! {})
        f (client-fetch offs)
        fetch (fn [band] (or (get (deref imgs) band) (let [i (f band)] (when i (vswap! imgs assoc band i)) i)))
        res (try (run-walk fetch b0 b1 paths opts)
                 (catch Exception e
                   (if-let [r (refusal e)]
                     (throw (ex-info (str "vs.merkle/opening: " (:reason r) " " (pr-str (:detail r))) r))
                     (throw e))))
        ent (:ent res)
        keep (into (nth ent 0) (nth ent 1))]
    (merge {:opening (into {} (filter (fn [kv] (contains? keep (nth kv 0)))) (deref imgs))
            :old-key b0 :new-key b1 :values (:values res) :reads (:reads res)}
           (lists ent)))))

(defn opening
  "the region opening of a write from r0 to r1 at the claimed paths: {sha (64 hex) → image (a binary)}, the images of
   the blocks the walk from r0 and from r1 enters down the paths (the section's notes) — the swap's graft branch ∪
   retired with their images, root blocks included (opts: opening*'s)"
  ([r0 r1 paths] (opening r0 r1 paths nil))
  ([r0 r1 paths opts] (:opening (opening* r0 r1 paths opts))))

(defn opening-bytes "the bytes an opening carries: each image and its 32-byte key" [op]
  (reduce (fn [n kv] (+ n IMG (bytes/len (nth kv 1)))) 0 op))

;; ── the broker: verify-opening ──────────────────────────────────────────────────────────────────────────────────────
(defn- hash-check!
  "every image hashes to its key (a set root's: its SHA XOR 0xEE…) — else claim/opening-hash"
  [op]
  (doseq [kv op]
    (let [k (nth kv 0) img (nth kv 1) h (sha-hex img)]
      (when-not (or (= k h) (and (= k (xor-ee h)) (= 37 (bytes/len img)) (= T-MAP (bytes/at img 0))))
        (refuse! :claim/opening-hash {:sha k :hashes-to h})))))

(defn- graft-check!
  "the graft's lists against the blocks entered — else claim/graft-mismatch, naming what each list lacks and adds"
  [ls graft]
  (when (some? graft)
    (let [d (fn [want got] (let [w (set want) g (set got)]
                             {:unlisted (vec (sort (remove w g))) :unreached (vec (sort (remove g w)))}))
          b (d (:branch graft) (:branch ls)) r (d (:retired graft) (:retired ls))]
      (when (some seq (concat (vals b) (vals r)))
        (refuse! :claim/graft-mismatch {:branch b :retired r})))))

(defn verify-opening
  "the broker's check of a write's region (FORMAT.md §2.9): r0-key the old root's SHA (64 hex), r1-image the new root
   block's image (a binary), paths the claimed paths, opening {sha → image}, graft (optional) {:branch [sha …] :retired
   [sha …]} — the GRFT V3 lists (vs.base.net.graft/decode). Reads ONLY the opening's images (no slab block, no fetch).
   {:ok true :old-key :new-key :values {path [side-0 side-1]} :reads n :blocks {:branch :retired :shared} :unused [sha …]
   :bytes n}, or {:ok false :reason r :detail d}: claim/opening-hash · claim/opening-incomplete {:path :sha} ·
   claim/extra-change {:path} · claim/graft-mismatch · claim/opening-malformed · claim/opening-path"
  ([r0-key r1-image paths opening] (verify-opening r0-key r1-image paths opening nil nil))
  ([r0-key r1-image paths opening graft] (verify-opening r0-key r1-image paths opening graft nil))
  ([r0-key r1-image paths opening graft opts]
   (try
     (let [r1-image (bytes/bin r1-image)
           r1-key (sha-hex r1-image)
           op (into {} (map (fn [kv] [(nth kv 0) (bytes/bin (nth kv 1))])) opening)
           _ (hash-check! op)
           op (assoc op r1-key r1-image)
           res (run-walk (fn [band] (get op band)) r0-key r1-key paths opts)
           ls (lists (:ent res))
           _ (graft-check! ls graft)
           used (into (nth (:ent res) 0) (nth (:ent res) 1))]
       {:ok true :old-key r0-key :new-key r1-key :values (:values res) :reads (:reads res) :blocks ls
        :unused (vec (sort (remove (fn [k] (contains? used k)) (keys op)))) :bytes (opening-bytes op)})
     (catch Exception e (or (refusal e) (throw e))))))
