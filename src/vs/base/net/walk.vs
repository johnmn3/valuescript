(ns vs.base.net.walk
  "vs.base.net.walk (was vs.net.walk; the base — a program names vs.net.blobs, the facade over eve.net.blobs that keeps these names: John's layering, INSPECT-SIMULATOR-PLAN U1 L8) — vs.net.walk — P4 (eve's doc/network-atoms/IMPL-PLAN.md §4.2, §9 A9): the blocks of a value as the wire carries them
   (WIRE.md §7). A collection block's blob is its WIRE IMAGE — the bytes its own SHA (@32, ExtCID v3)
   is the SHA-256 of, cut by the kernel (vs.core/rt-block-image-bin: its seal
   image, [tag][payload] with every inner 64-byte slot imaged by the 32-byte image it carries @32 — and a deferred slot's
   content image filled, as seal_block folds it; eve.vs THE SEAL IMAGE) — stored under that SHA, a SET root's under the
   SHA XOR 0xEE… (the image its parent carries). The slot's width and offsets are the program runtime's
   (vs.core/rt-extcid-*), the kernel's one definition. A string / keyword / symbol / char / flat number held in a collection is a VALUE
   blob: its canonical bytes ([CID or typekey 16][count 4][0, a char's code point 4][bytes]), stored under their
   SHA-256 — the band its parent's image carries for it. A scalar (nil, a boolean, an int32, a double, a long) rides
   inline in its parent's band and is no blob. The kernel's adopt row rebuilds each block from its blob (eve.vs
   eve_block_adopt).

   A walk from a collection value answers {:root key :blocks {key bytes} :kinds {key kind} :keys #{key …} :set-root?
   bool}: :blocks the blobs to upload (each a binary, vs.base.bin — U1b; keys are hex text), :keys every block the tree reaches (the ones known to the store too). A block
   the store already holds — `known?` answers true for its key; by default the kernel's SHA table (a block this slab
   adopted came from the store) — is neither banked nor descended, and neither is a child still named BY CONTENT (a
   slot whose block was never faulted in: it is in the store by construction). So a swap! after a deref walks the
   blocks it changed, not the tree.

   NOT PORTABLE (refused, the kind named): a value the kernel images by reference (tier 4: a string past one leaf — a
   rope —, a fn, an atom, a regex, a big-integer literal box), a list node holding a collection (list.vs keeps a copy of
   the element's root block inline, local offsets and all), a sorted map or set — at any depth, a cut included
   (refuse-sorted!, refuse-sorted-beneath!: its wire image is the hash collection's, and so is every ancestor's), a
   fixed-layout deftype instance — a root or a child (refuse-struct!: it has a digest and no wire form). `delta`
   names, between an old and a new
   walk, the new tree's blocks, the blobs to upload and the retired keys; `upload!` PUTs blobs through
   vs.net.blob-io (its HEAD dedup).

   A FETCHED TREE IS CHECKED BEFORE IT IS TRUSTED (MD-2). A tree the store sent is trusted for its keys — a known
   child is neither banked nor descended, a known root walks to {:root key} — only once `check-canonical!` passes it:
   the kernel's verifier (vs.core/rt-check-canonical, hamt.vs THE CANONICAL-FORM VERIFIER) over every block of it this
   slab holds, since a seal decides an answer only over a tree in canonical form. The adopt row already refused each
   block that breaks a rule alone; this is the whole tree's check (a count, where an entry lies, a node below another
   adopted after it). A fetched block is one the kernel's SHA table holds; each is checked once a walk." {:vs/lang true}
  (:require [vs.base.bin :as bytes]   ; the binary (U1b: was vs.base.net.bytes, byte strings)
            [vs.base.net.blobs :as blob-io]))

(def base 65536)
(def T-MAP 0xED)
(def T-HAMT 0x01)
(def T-COLL 0x03)
(def T-VEC 0x12)
(def T-LIST 0x13)
(def ^:private OWN (vs.core/rt-extcid-own))               ;; a body starts here, its type tag first
(def ^:private CPS (vs.core/rt-extcid-core))              ;; a slot: 64 bytes, slots CPS apart
(def ^:private INNER-OFF (vs.core/rt-extcid-inner-off))
(def ^:private VERSION-OFF (vs.core/rt-extcid-version-off))
(def ^:private FLAGS-OFF (vs.core/rt-extcid-flags-off))
(def ^:private SHA-OFF (vs.core/rt-extcid-sha-off))
(def ^:private IMG (vs.core/rt-extcid-sha-size))          ;; a slot's image in a wire image: 32 bytes
(def ^:private ROOT-FLAGS (+ 261 CPS))                    ;; hamt.vs ROOT_FLAGS_OFF: the byte past a map root's slot
(def ^:private ROOT-META (+ ROOT-FLAGS 7))                ;; hamt.vs ROOT_META_OFF
(def ^:private LNODE-VALUE (+ 261 CPS))                   ;; list.vs LNODE_HEADER_SIZE: a list node's value region

(defn- read! [off n]
  (let [s (vs.core/rt-block-text-bin off n)]
    (when (nil? s) (throw (ex-info (str "walk: " n " bytes at " off " are outside the slab") {:off off :n n})))
    s))

(def ^:private ZERO-SHA (apply str (repeat 64 "0")))
(defn- own-sha
  "the SHA @SHA-OFF of the block at off, as hex. A pending collection seal (eve.vs coll_seal_pending: a linear build's
   root is sealed on first read) reads as 32 zero bytes, which no sealed block holds: the image cut (rt-block-image-bin,
   eve_block_image) seals it, and the SHA is read again"
  [off]
  (let [h (bytes/hex (read! (+ off SHA-OFF) IMG))]
    (if (= h ZERO-SHA)
      (do (vs.core/rt-block-image-bin off) (bytes/hex (read! (+ off SHA-OFF) IMG)))
      h)))

(defn- u32 [b o] (bytes/read-u32le b o))
(defn- popcount [x] (loop [x x c 0] (if (zero? x) c (recur (bit-and x (dec x)) (inc c)))))
(defn popcount* "the set bits of a u32 (a hamt node's bitmaps)" [x] (popcount x))
(defn- sha-hex [s] (bytes/hex (vs.core/rt-crypto-sha256 s)))
;; XOR 0xEE flips each nibble with 0xE, so a hex text's XOR-0xEE is a digit-for-digit map, one pass (U1b: this was hex →
;; bytes → a vector of ints → bytes → hex); either case in, lower-case out, the hex TEXT (the digits' binary as a string)
(def ^:private -XE-DIGIT
  (let [h "0123456789abcdef" H "0123456789ABCDEF"]
    (into {} (mapcat (fn [i] [[(.charCodeAt h i) (.charCodeAt h (bit-xor i 14))] [(.charCodeAt H i) (.charCodeAt h (bit-xor i 14))]])
                     (range 16)))))
(defn xor-ee "a set root's key: its SHA XOR 0xEE…" [hex-sha]
  (vs.core/rt-bin-str (bytes/of-ints (mapv (fn [i] (get -XE-DIGIT (.charCodeAt hex-sha i))) (range (.-length hex-sha))))))

;; the 16-byte CIDs (hex, as the bytes lie) of the scalars a slot images INLINE, with their payload spans (eve.vs
;; _tier2_span): nil, false, true 0 · an INT32 4 · a FLOAT64 and a LONG box 8 · a program DOUBLE (a FLOAT64 box marked
;; UPA2dbl) 8 · a program LONG (marked UPA2lng) 16
(def TIER2-SPAN
  {"eaeaeaeaeaeaeaeaeeeeeeeeeeeeeeee" 0 "88888888888888889999999999999999" 0 "ababababababababc4c4c4c4c4c4c4c4" 0
   "d1d0d0d0d0d0d0d01379116eb4d4d4d4" 4 "f6f6f6f6f6f6f6f6f4f4f4f4f4f4f4f4" 8 "f5f5f5f5f5f5f5f5f3f3f3f3f3f3f3f3" 8
   "f6f6f6f6f6f6f6f65550413264626c20" 8 "f6f6f6f6f6f6f6f6555041326c6e6720" 16})
(def ^:private STRING-LEAF "329d9c9b9a999897aaaaaaaaaaaaaaaa")
;; a kernel keyword leaf (string.vs KEYWORD_CID, 0xDD×8 0xEE×8): imaged by content when its count is at least 2 and its
;; text leads with ':' (eve.vs _val_kind 3, A0's ruling; A1's _val_canon_sha hashes it as a string). hamt.vs's node CID is
;; the same pattern; a node's word @16 is its own offset (never under the slab base) and its byte @24 its FLAGS (never ':')
(def ^:private KEYWORD-CID "ddddddddddddddddeeeeeeeeeeeeeeee")
;; the flat-bytes typekeys (eve.vs _slot_flat_kind), hex as the bytes lie: keyw bign bdec rato kwlf chlf
(def ^:private FLAT-TK #{"7779656b" "6e676962" "63656462" "6f746172" "666c776b" "666c6863"})
(def ^:private CHLF "666c6863")

(defn- head-hex [s] (bytes/hex-at s 0 16))

(defn- tier2-at?
  "is the 32-byte band at off of s an inline scalar image ([CID 16][payload][zeros], eve.vs _slot_image tier 2) — read in
   place"
  [s off]
  (let [span (get TIER2-SPAN (bytes/hex-at s off 16))]
    (and (some? span) (bytes/zero-at? s (+ off 16 span) (- 16 span)))))

(defn value-canon
  "the canonical bytes of the value block at off ([CID or typekey 16][count][0, a char's code point][bytes]) as a
   binary, or nil
   when it is no value kind (eve.vs _val_canon_sha): a string leaf, a kernel keyword leaf (':' name, as a string), a flat
   typekey value"
  [off]
  (let [h (read! off 24)
        tk (bytes/hex-at h 0 4)
        n (u32 h 16)]
    (cond
      (= STRING-LEAF (head-hex h))
      (bytes/join [(bytes/slice h 0 20) (bytes/of-ints [0 0 0 0]) (if (pos? n) (read! (+ off 24) n) (binary))])
      (and (= KEYWORD-CID (head-hex h)) (>= n 2) (< n base) (= 58 (bytes/at (read! (+ off 24) 1) 0)))
      (bytes/join [(bytes/slice h 0 20) (bytes/of-ints [0 0 0 0]) (read! (+ off 24) n)])
      (contains? FLAT-TK tk)
      (bytes/join [(bytes/slice h 0 4) (bytes/of-ints (repeat 12 0)) (bytes/slice h 16 20)
                   (if (= tk CHLF) (bytes/slice h 20 24) (bytes/of-ints [0 0 0 0]))
                   (if (pos? n) (read! (+ off 24) n) (binary))])
      :else nil)))

(defn string-blob
  "the wire form of the string s as a VALUE blob (a binary): its canonical bytes [the STRING_LEAF CID 16][byte
   count u32 LE][0 u32][the bytes] — what the kernel adopts as that string (eve.vs eve_block_adopt) under the SHA-256
   of these bytes, the band a parent's image carries for it. s is text, a byte string or a binary (its bytes)"
  [s]
  (let [b (bytes/bin s)]
    (bytes/join [(bytes/unhex STRING-LEAF) (bytes/u32le (bytes/len b)) (bytes/of-ints [0 0 0 0]) b])))

(defn- extcid-headed?
  "is the block at off ExtCID-headed (INNER_OFFSET its own offset, VERSION 3, ACTIVE: FORMAT.md §2.1)"
  [off]
  (let [h (read! off (+ FLAGS-OFF 4))]
    (and (= off (u32 h INNER-OFF)) (= (vs.core/rt-extcid-version) (bytes/at h VERSION-OFF))
         (= 1 (bit-and (bytes/at h FLAGS-OFF) (vs.core/rt-extcid-f-active))))))

(defn- set-root?
  "is the block at off a map root carrying the set flag (ROOT-FLAGS bit 0)"
  [off image]
  (and (= T-MAP (bytes/at image 0)) (= 1 (bit-and (bytes/at (read! (+ off ROOT-FLAGS) 1) 0) 1))))

(defn- refuse-sorted!
  "refuses the ExtCID-headed block at off when it is a map root carrying the SORTED flag (ROOT-FLAGS bit 1): the
   language's sorted map or set (program-runtime rt-sorted-map0 / rt-sorted-set0). Its order, key class, ordered index
   and comparator (ROOT-FLAGS bits 2-4, the box @ROOT-META) lie outside its wire image, which is the hash map's with the same entries —
   the same key, the same blobs — so a reader would adopt a hash map. Sorted collections have no identity
   (D-MD-4, docs/merkle/sorted-identity.md). MEASURED before this refusal (MD-6, at 92b72b56): a 20-entry sorted map,
   sorted set and sorted-map-by walked to the hash collection's root key, blocks and kind, nested or not."
  [off]
  (when (and (= T-MAP (bytes/at (read! (+ off OWN) 1) 0)) (= 2 (bit-and (bytes/at (read! (+ off ROOT-FLAGS) 1) 0) 2)))
    (throw (ex-info "walk: not portable — a sorted map or set (its order and comparator lie outside its wire image)"
                    {:off off :kind :sorted}))))

(defn slot-positions
  "the inner 64-B slots of a block whose wire image is `image`, as the seal's walk images them (eve.vs _ser_walk,
   _adopt_expand): each [its block offset, the image offset of its 32-byte image] — a slot is its IMG bytes in the
   image: a map / list root or list node's next slot @261 (image 5) · a list node's value region @LNODE-VALUE (image 37:
   its SHA, in both forms) · a vec root @273 and the trie's slot past it · a vec node's slots @265 · a bitmap node's
   children @269 and its 64-B kv values · a collision node's 64-B kv values"
  [image]
  (let [image (bytes/bin image) tag (bytes/at image 0) n (bytes/len image)]
    (cond
      (= tag T-MAP) [[261 5]]
      (= tag T-LIST) (if (= n (+ 5 IMG)) [[261 5]] [[261 5] [LNODE-VALUE (+ 5 IMG)]])
      (= tag T-VEC) (if (= n (+ 17 IMG IMG))
                      [[273 17] [(+ 273 CPS) (+ 17 IMG)]]
                      (mapv (fn [i] [(+ 265 (* CPS i)) (+ 9 (* IMG i))]) (range (quot (- n 9) IMG))))
      (or (= tag T-HAMT) (= tag T-COLL))
      (let [[kv bkv cnt idx0 children]
            (if (= tag T-HAMT)
              (let [cc (popcount (u32 image 9)) dc (popcount (u32 image 5))]
                [(+ 13 (* cc IMG) (* dc 16)) (+ 269 (* cc CPS) (* dc 16)) dc cc
                 (mapv (fn [i] [(+ 269 (* CPS i)) (+ 13 (* IMG i))]) (range cc))])
              [37 293 (bytes/at image 1) 0 []])]
        (loop [k 0 kv kv bkv bkv acc children]
          (if (>= k cnt)
            acc
            (let [klen (u32 image kv) vlen (u32 image (+ kv 4 klen)) v (+ kv 8 klen) bv (+ bkv 8 klen)]
              (if (and (= vlen CPS) (< (+ idx0 k) 32))
                (recur (inc k) (+ v IMG) (+ bv CPS) (conj acc [bv v]))
                (recur (inc k) (+ v vlen) (+ bv vlen) acc))))))
      :else (throw (ex-info (str "walk: not portable — a block of tag " tag " (a sorted map?)") {:tag tag})))))

(defn child-keys
  "the keys a block's wire image names for its children (every non-empty band that is no inline scalar): the blocks a
   reader faults in next — vs.tier's block tier fetches them as one batch"
  [image]
  (let [image (bytes/bin image)]
    (if (contains? #{T-MAP T-HAMT T-COLL T-VEC T-LIST} (bytes/at image 0))
      (vec (keep (fn [sp]
                   (let [b (nth sp 1)]
                     (when-not (or (bytes/zero-at? image b IMG) (tier2-at? image b)) (bytes/hex-at image b IMG))))
                 (slot-positions image)))
      [])))

(defn- kind-of [image off]
  (let [tag (bytes/at image 0) n (bytes/len image)]
    (cond (= tag T-MAP) (if (set-root? off image) :set-root :map-root)
          (= tag T-HAMT) :hamt-node
          (= tag T-COLL) :collision-node
          (= tag T-VEC) (if (= n (+ 17 IMG IMG)) :vec-root :vec-node)
          (= tag T-LIST) (if (= n (+ 5 IMG)) :list-root :list-node)
          :else :unknown)))

(defn- list-value-portable!
  "a list node holds its element by reference (list.vs list_conj_ref: a 64-B slot, vlen = CPS) or as a copy of the
   element's block (list_conj_off). Its image carries the value region's SHA in both forms, and the kernel's adopt row
   rebuilds the reference form only (eve.vs eve_block_adopt) — a copy is refused"
  [image]
  (let [vlen (u32 image 1)]
    (when (not= vlen CPS)
      (throw (ex-info "walk: not portable — a list node holding a copy of its element's block (the adopt row rebuilds a reference only)"
                      {:vlen vlen})))))

(def CANON-REASONS
  "the kernel verifier's reason codes (hamt.vs THE CANONICAL-FORM VERIFIER)"
  {-1 "the kernel could not allocate its work block" -5 "not a block of this slab"
   2 "a seal that is not the SHA-256 of its block's image" 7 "a slot whose digest is not its child's image"
   8 "a nil child under a set bit, or a hole in a vector node" 9 "a lone survivor KR gives back to its parent"
   10 "a bucket out of key-byte order" 11 "a node whose one content is a bucket" 12 "a key hash that is not its key's"
   13 "an entry where its hash does not lead" 14 "a count that is not its entries" 15 "a field the producers write otherwise"
   16 "a child this slab does not hold" 17 "an RRB relaxed vector node"})

(defn check-canonical!
  "throws unless the tree at block offset off is in canonical form over every block of it this slab holds
   (vs.core/rt-check-canonical); key names it in the message. nil"
  [off key]
  (let [r (vs.core/rt-check-canonical off)]
    (when-not (zero? r)
      (throw (ex-info (str "walk: the fetched tree " (subs key 0 (min 16 (count key))) "… is not in canonical form ("
                           (get CANON-REASONS r (str "code " r)) ")")
                      {:off off :key key :code r})))
    nil))

(defn- trust!
  "a known block is trusted for its key; one the store sent (the SHA table holds it) is checked first, once a walk"
  [st off key]
  (when (and (some? (vs.core/rt-block-lookup key)) (not (contains? (:checked (deref st)) key)))
    (check-canonical! off key)
    (clojure.core/swap! st (fn [s] (assoc s :checked (conj (or (:checked s) #{}) key))))))
(defn- refuse-sorted-beneath!
  "refuses when a sorted map or set lies at or beneath the block at off, which a CUT is about to skip (its key known, or
   banked earlier in this walk). A sorted collection images as the hash collection with its entries, so every ancestor's
   image — its key — is the hash version's too, and a cut there would publish the hash version. MD-1's seal bits bound
   the check: a sorted root marks every ancestor IDENT (eve.vs _seq_tier1_bits, gathered by each seal into the block's
   FLAGS @24), so a block without IDENT holds none, and neither does the block adopted under its own key (a blob carries no
   SORTED flag) — only a local block with IDENT set is descended."
  [off key]
  (when (extcid-headed? off)
    (refuse-sorted! off)
    (when (and (not (zero? (bit-and (vs.core/rt-extcid-f-ident) (u32 (read! (+ off FLAGS-OFF) 4) 0))))
               (not= off (vs.core/rt-block-lookup key)))
      (let [image (vs.core/rt-block-image-bin off)]
        (when (some? image)
          (doseq [sp (slot-positions image)]
            (let [b (nth sp 1)]
              (when-not (or (bytes/zero-at? image b IMG) (tier2-at? image b))
                (let [inner (u32 (read! (+ off (nth sp 0) INNER-OFF) 4) 0)]
                  (when (>= inner base) (refuse-sorted-beneath! inner (bytes/hex-at image b IMG))))))))))))

;; A FIXED-LAYOUT DEFTYPE INSTANCE (a kernel struct block: sstruct.vs T_SSTRUCT, the tag below) is a value with a digest
;; (eve.vs THE STRUCT SEAL: its type's identity and its fields) and NO WIRE FORM: its block names its shape record and
;; its layout by this slab's addresses, and the kernel cuts no image of it (eve_block_image). It is refused by name — as
;; a root (value-key, walk-block!) and as a child, whose band in its parent's image is its digest (lane M struct-defect,
;; 2026-11-16). MEASURED before (valuescript e62199fce, docs/vs-flat-analysis/spikes/struct-defect/probes/walkprobe.log,
;; this namespace less upload!): an instance's band was 32 zero bytes, which walk-child! reads as an empty slot, so a
;; holder walked to a tree WITHOUT the instance and without a word — `{:k (Q. "name-in-a-field" [1 2 3])}` to 2 blocks,
;; the map root and its node, where a vector in the instance's place walks to 7.
(def T-STRUCT 0x1A)
(defn- refuse-struct! [off]
  (when (= T-STRUCT (bytes/at (read! (+ off OWN) 1) 0))
    (throw (ex-info (str "walk: not portable — a fixed-layout deftype instance (block " off
                         "): its shape and layout are this slab's addresses")
                    {:off off :kind :struct}))))

(declare walk-block! walk-all)

(defn- walk-child!
  "the child the slot at block offset pos of block off names — its image at image offset b: nothing (empty, an inline
   scalar), a value blob, a known block, or a collection walked"
  [st known? off image sp]
  (let [pos (nth sp 0) b (nth sp 1)]
    (cond
      (bytes/zero-at? image b IMG) nil
      (tier2-at? image b) nil
      :else
      (let [key (bytes/hex-at image b IMG)
            inner (u32 (read! (+ off pos INNER-OFF) 4) 0)]
        (clojure.core/swap! st (fn [s] (assoc s :keys (conj (:keys s) key)
                                              :offs (if (< inner base) (:offs s) (assoc (:offs s) key inner)))))
        (cond
          ;; a child named by content and never faulted in: the store holds it (it came from there)
          (< inner base) nil
          ;; a cut: nothing sorted may hide beneath it (a sorted collection keys as the hash collection);
          ;; a store-held child is also canonical-checked, once a walk (MD-2's trust!)
          (known? key) (do (trust! st inner key) (refuse-sorted-beneath! inner key))
          (contains? (:blocks (deref st)) key) (refuse-sorted-beneath! inner key)
          :else
          (let [canon (value-canon inner)]
            (cond
              (some? canon)
              (let [got (sha-hex canon)]
                (when (not= got key)
                  (throw (ex-info (str "walk: value block " inner ": its canonical bytes hash to " got ", its parent's band is " key)
                                  {:off inner})))
                (clojure.core/swap! st (fn [s] (assoc s :blocks (assoc (:blocks s) key canon)
                                                       :kinds (assoc (:kinds s) key :value)))))
              (extcid-headed? inner)
              (let [ck (walk-block! st known? inner)]
                (when (not= ck key)
                  (throw (ex-info (str "walk: block " inner " keys as " ck ", its parent's band is " key) {:off inner}))))
              :else
              (throw (ex-info (str "walk: not portable — a value the kernel images by reference (a rope, a fn, an atom, "
                                   "a regex, a big-integer box), head " (head-hex (read! inner 16)))
                              {:off inner})))))))))

(def ^:private ATTESTED 2048)   ;; extcid.vs EXTCID_F_ATTESTED: a record (its band is in its digest)
(def ^:private BAND-OFF 64)     ;; extcid.vs EXTCID_ATTEST_OFF: the attested band, own header bytes 64..191
(def ^:private BAND 128)        ;; extcid.vs EXTCID_ATTEST_SIZE

(defn band-at
  "the attested band (a binary, 128 bytes) of the block at off when it is an ATTESTED record (aegis FORMAT.md §2.6: its
   digest SHA-256(image ‖ band)), else nil"
  [off]
  (when (not (zero? (bit-and (u32 (read! (+ off FLAGS-OFF) 4) 0) ATTESTED)))
    (read! (+ off BAND-OFF) BAND)))

(defn walk-block!
  "walks the collection block at off: its key; banks its image unless it is known — a RECORD's (ATTESTED: its digest
   SHA-256(image ‖ band), FORMAT.md §2.6) with its band under :bands, stored as eve.net.route's kind 4"
  [st known? off]
  (refuse-struct! off)
  (refuse-sorted! off)
  (let [image (vs.core/rt-block-image-bin off)]
    (when (nil? image) (throw (ex-info (str "walk: not portable — the kernel cuts no image of block " off) {:off off})))
    (let [own (bytes/hex (read! (+ off SHA-OFF) IMG))
          band (band-at off)
          got (sha-hex (if band (bytes/join [image band]) image))
          _ (when (not= own got)
              (throw (ex-info (str "walk: the " (if band "image ‖ band" "image") " of block " off " hashes to " got
                                   ", its SHA is " own)
                              {:off off})))
          kind (kind-of image off)
          key (if (= kind :set-root) (xor-ee own) own)]
      (when (= kind :list-node) (list-value-portable! image))
      (clojure.core/swap! st (fn [s] (cond-> (assoc s :keys (conj (:keys s) key)
                                                    :blocks (assoc (:blocks s) key image)
                                                    :kinds (assoc (:kinds s) key kind))
                                       band (assoc :bands (assoc (:bands s) key band)))))
      (doseq [sp (slot-positions image)] (walk-child! st known? off image sp))
      key)))

(defn adopted? "the default known?: the kernel's SHA table holds the key (a block this slab took from the store)"
  [key] (some? (vs.core/rt-block-lookup key)))

(defn- root-off [v]
  (let [off (vs.core/rt-addr v)]
    (when (or (not (number? off)) (< off base) (not (extcid-headed? off)))
      (throw (ex-info "walk: not a collection block" {:off off})))
    off))

(defn value-key
  "the key the collection value v is stored under: its block's SHA, a set root's XOR 0xEE…"
  [v]
  (let [off (root-off v)
        _ (refuse-struct! off)
        _ (refuse-sorted! off)
        ;; P5 (P5-seal.md crossing #11): a collection's SHA is written on first need, so the root is sealed before its
        ;; SHA is read — rt-seal-verify seals a pending block first (attest.vs eve_seal_verify), a no-op seal on any other
        _ (vs.core/rt-seal-verify v)
        own (own-sha off)
        h (read! (+ off OWN) 1)]
    (if (and (= T-MAP (bytes/at h 0)) (= 1 (bit-and (bytes/at (read! (+ off ROOT-FLAGS) 1) 0) 1))) (xor-ee own) own)))

(defn walk
  "{:root key :blocks {key bytes} :bands {key band} :kinds {key kind} :keys #{key …} :set-root? bool} of the collection
   value v (:bands the records among the blocks, each its attested band); known?
   (default adopted?) names the blocks the store already holds. `walk` banks the root unless known? names it (a value
   the store already holds walks to {:root key :blocks {} :keys #{key}}); `walk-all` always walks the root"
  ([v] (walk v adopted?))
  ([v known?]
   (let [k (value-key v)]
     (if (known? k)
       (do (refuse-sorted-beneath! (root-off v) k)
           (when (some? (vs.core/rt-block-lookup k)) (check-canonical! (root-off v) k))
           {:root k :blocks {} :bands {} :kinds {} :keys #{k} :offs {k (root-off v)} :set-root? false})
       (walk-all v known?)))))

(defn walk-all
  "walk, the root always walked"
  ([v] (walk-all v adopted?))
  ([v known?]
   (let [off (root-off v)
         st (atom {:blocks {} :bands {} :kinds {} :keys #{} :offs {}})
         root (walk-block! st known? off)
         s (deref st)]
     {:root root :blocks (:blocks s) :bands (:bands s) :kinds (:kinds s) :keys (:keys s) :offs (assoc (:offs s) root off)
      :set-root? (= :set-root (get (:kinds s) root))})))

(defn images-of
  "a key → the wire image (a binary) of a block of the local tree a walk reached, or nil: offs ({key offset}, a walk's
   :offs) names the blocks the walk reached — the ones it cut at included — and each block imaged here names its own
   children, so every block beneath a cut resolves as its parent is imaged (eve.net.atom's tally walks parents first).
   A value block's image is its canonical bytes. A writer that cut its walk at blocks the store holds (a reader in the
   slab adopted them) still knows the whole tree it holds this way: MEASURED before (2026-12-07, probe ntd9 over pair
   a3acd7b36129c1e8), its tally stopped at the first block no reader had adopted, and its next swap imaged an unchanged
   block again and named it on the graft's branch (blobs 6, branch 6, retired 5 for a 5-block path)"
  [offs]
  (let [offs (atom (or offs {}))]
    (fn [k]
      (when-let [off (get (deref offs) k)]
        (let [img (vs.core/rt-block-image-bin off)]
          (if (and (some? img) (pos? (bytes/len img)))
            (do (doseq [sp (slot-positions img)]
                  (let [b (nth sp 1)]
                    (when-not (or (bytes/zero-at? img b IMG) (tier2-at? img b))
                      (let [inner (u32 (read! (+ off (nth sp 0) INNER-OFF) 4) 0)]
                        (when (>= inner base)
                          (clojure.core/swap! offs (fn [m] (if (contains? m (bytes/hex-at img b IMG)) m
                                                             (assoc m (bytes/hex-at img b IMG) inner)))))))))
                img)
            (value-canon off)))))))

(defn delta
  "between the old tree's keys (nil for none) and a new walk: {:branch [key…] (the new walk's blobs, the root first)
   :new [key…] (blobs the old tree does not hold) :retired [key…] (old keys the new tree does not reach)}"
  [old-keys w]
  (let [new-keys (:keys w)
        old (or old-keys #{})
        mine (set (keys (:blocks w)))]
    {:branch (into [(:root w)] (sort (disj mine (:root w))))
     :new (vec (sort (remove (fn [k] (contains? old k)) mine)))
     :retired (vec (sort (remove (fn [k] (contains? new-keys k)) old)))}))

(defn upload!
  "PUTs the blobs of w named in `ks` (default all) to the store (vs.base.net.blobs/upload-blob: a HEAD first, the PUT only
   for a blob the store lacks); the count"
  ([store w] (upload! store w (keys (:blocks w))))
  ([store w ks]
   (reduce (fn [n k] (blob-io/upload-blob nil store k (get (:blocks w) k)) (inc n)) 0 ks)))
