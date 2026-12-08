(ns vs.meter.input
  "vs.meter.input — MD-8 (docs/merkle/lanes/MD-build-lanes-2026-10-19.md §MD-8; gap MD-G11;
   ruling D-MD-5): the INPUT COMMITMENT a metering event names. The settlement event (metering plan §4.6;
   the event v2, plan §4.3) signs {module-cid, metered-cid, schedule-id, profile,
   input-commitment, transcript-root, …}; its writer (vs.meter, MW-5 / MW-6's sign-event) fills :input-commitment with
   (input-commitment args).

   (input-commitment args) — \"sha256:<64 hex>\": the seal of the vector of the arguments' SLOT IMAGES. The arguments are
   conj'd one by one into a fresh vector (persistent conj, the defer-seal flag off, so every slot carries its image
   eagerly and the trie is strict), and the commitment is that vector's own SHA (@32, ExtCID v3: FORMAT.md §2.1) — the
   SHA-256 of its wire image,
   which folds each element's slot image (eve.vs _slot_image) through the tail leaf and trie nodes: tier 1 a sealed
   collection's root SHA (a set root's XOR 0xEE…), tier 2 a scalar's inline [type-CID][payload][zeros], tier 3 / 3b a
   string's, keyword's, char's or exact number's SHA-256 of its canonical bytes. Equal content seals equal however it was
   built (MD-0's gate, vs/test/core-census/kernel_merkle_canon.py), so equal inputs give one commitment, and no new
   hashing runs: the image of a sealed collection is the 32 bytes its root already carries. The commitment follows
   bits, as replay does: two NaNs with one bit pattern are one input, 0.0 and -0.0 are two (merkle plan §5.4 #4).

   NOT COMMITTABLE (refused with the paths): a value the kernel images by REFERENCE — tier 4 [type-CID 16][block offset
   4][zeros 12]: a fn, an atom, a volatile, a var, a regex, a lazy seq, a range, a rope — or tier 0 [zeros 16][handle
   4][zeros 12] — anywhere in the input, as vs.net.walk refuses them: an image that names a block offset is no
   commitment another slab can reproduce. Also refused as walk refuses them: a list node holding a copy of its
   element's block (list.vs list_conj_off; a list holding its elements by reference, list_conj_ref, is content) and a
   block kind the seal walk does not dispatch (an rb.vs tree, whose shape is its history: D-MD-4). The refusal is an
   ex-info whose data holds :vs.meter.input/refused, one {:path :role :what} per offending part: :path as get-in takes
   it from the argument vector (the argument's index first), :role :argument / :value / :key / :member / :element.

   WHAT IT DOES NOT BIND — what lies outside a root's sealed payload, which `=` ignores too: metadata (+332), an array
   map's insertion order and a sorted collection's SORTED bit, key class and comparator (the flag byte +325 and the
   metadata slot; a program's sorted map is a kernel map root, measured: (sorted-map :a 1) and {:a 1} image alike). Equal
   by `=`, one commitment — as the twelve histories are, whose insertion orders an array map would iterate in.

   A SIZE MEASURE CHECKABLE FROM THE COMMITMENT (metering plan §4.6 #5: a certificate bounds meter ≤ bound(size(input)),
   and a size is typed data). A map root's count sits inside its sealed payload (hamt.vs ROOT_COUNT_OFF 257,
   ROOT_PAYLOAD_SIZE 68: [count 4][the root child's slot 64], the root block 325 B). (opening args i) is what a host
   hands a verifier for argument i — {:commitment :index :blocks :root-block}: the argument vector's raw blocks from its
   root down to the leaf holding the argument, and the argument's own raw root block (325 B for a map or a set, 401 B
   for a vector), every reference image in them eager. (checked-count commitment o) re-hashes bottom-up — the root
   block's image (THE SEAL IMAGE, eve.vs, §2.6: [tag][payload], each 64-B slot as the 32-byte image it carries) to its key,
   that key against the leaf's band at the argument's slot, each block's image to the band its parent carries, the
   vector root's to the commitment — and only then reads the count at 257. A forged count, a forged band, a block from
   another vector or another index each fail a re-hash. The images are derived here from the raw bytes, not cut by the
   kernel (block-image); the SHA-256 is the kernel's (vs.core/rt-crypto-sha256).

   Reads only (vs.core/rt-addr, rt-block-text, rt-block-image; the layout from rt-extcid-*, the kernel's one
   definition): nothing is written or freed (rule 12)." {:vs/lang true}
  (:require [vs.base.bin :as bytes]))   ; the binary (U1b: was vs.base.net.bytes, byte strings)

(def ^:private base 65536)
(def ^:private T-MAP 0xED)
(def ^:private T-HAMT 0x01)
(def ^:private T-COLL 0x03)
(def ^:private T-VEC 0x12)
(def ^:private T-LIST 0x13)
(def ^:private OWN (vs.core/rt-extcid-own))             ;; a body starts here, its type tag first
(def ^:private CPS (vs.core/rt-extcid-core))            ;; a slot: 64 bytes, slots CPS apart (invariant D)
(def ^:private INNER-OFF (vs.core/rt-extcid-inner-off))
(def ^:private VERSION-OFF (vs.core/rt-extcid-version-off))
(def ^:private FLAGS-OFF (vs.core/rt-extcid-flags-off))
(def ^:private SHA-OFF (vs.core/rt-extcid-sha-off))
(def ^:private IMG (vs.core/rt-extcid-sha-size))        ;; a slot's image: the 32 bytes it carries @SHA-OFF (§2.6)
(def ^:private MAP-SLOT 261)                             ;; hamt.vs ROOT_CHILD_OFF, list.vs LIST_HEAD_OFF / LNODE_NEXT_OFF
(def ^:private MAP-ROOT-SIZE (+ MAP-SLOT CPS))           ;; hamt.vs ROOT_BLOCK_SIZE (325)
(def ^:private LNODE-VALUE (+ MAP-SLOT CPS))             ;; list.vs LNODE_HEADER_SIZE: a list node's value region (325)
(def ^:private VEC-TAIL 273)                             ;; vec.vs VEC_TAIL_OFF
(def ^:private VEC-TRIE (+ VEC-TAIL CPS))                ;; vec.vs VEC_TRIE_OFF (337)
(def ^:private VEC-ROOT-SIZE (+ VEC-TRIE CPS))           ;; vec.vs VEC_ROOT_SIZE (401)
(def ^:private NODE-SLOTS 265)                           ;; vec.vs VEC_NODE_CHILDREN_OFF
(def ^:private COUNT-OFF 257)                            ;; hamt.vs ROOT_COUNT_OFF, vec.vs VEC_COUNT_OFF

;; the 16-byte CIDs (hex, as the bytes lie) a slot images INLINE (eve.vs _tier2_span, vs.net.walk TIER2-SPAN): nil, false,
;; true · an INT32 · a FLOAT64 and a LONG box · a program DOUBLE (UPA2dbl) · a program LONG (UPA2lng)
(def ^:private TIER2
  #{"eaeaeaeaeaeaeaeaeeeeeeeeeeeeeeee" "88888888888888889999999999999999" "ababababababababc4c4c4c4c4c4c4c4"
    "d1d0d0d0d0d0d0d01379116eb4d4d4d4" "f6f6f6f6f6f6f6f6f4f4f4f4f4f4f4f4" "f5f5f5f5f5f5f5f5f3f3f3f3f3f3f3f3"
    "f6f6f6f6f6f6f6f65550413264626c20" "f6f6f6f6f6f6f6f6555041326c6e6720"})
;; the same CIDs as eight little-endian u16 words each: the scan compares a band's head word by word in place — a word
;; is a raw scalar, so a band costs no allocation (hex text per band cost ~28 KB of slab an entry, measured: MD-8 report)
(def ^:private TIER2-WORDS
  (mapv (fn [h] (let [b (bytes/unhex h)] (mapv (fn [i] (+ (bytes/at b (* 2 i)) (* 256 (bytes/at b (+ 1 (* 2 i)))))) (range 8))))
        TIER2))
(def ^:private BY-REFERENCE "a value the kernel images by reference (its block offset): no portable image")

(defn- refused [msg data] (ex-info msg (assoc data :vs.meter.input/scan true)))

(defn- rd [off n]
  (let [s (vs.core/rt-block-text off n)]
    (when (nil? s) (throw (ex-info (str "input-commitment: " n " bytes at " off " are outside the slab") {:off off})))
    (bytes/bin s)))

(defn- u32 [s o] (bytes/read-u32le s o))
(defn- u16 [s o] (+ (bytes/at s o) (* 256 (bytes/at s (+ o 1)))))
(defn- popcount [x] (loop [x x c 0] (if (zero? x) c (recur (bit-and x (dec x)) (inc c)))))

;; ── the scan: every band the argument vector's tree carries is a content image ──────────────────────────────────────
;; One image per collection block (vs.core/rt-block-image: its deferred slots' images filled), its slots and kv keys read
;; in place; per band at most a 4-byte read of the slot's inner offset and, for a child that may be a collection, the
;; child's ExtCID head.

(defn- tier2-at?
  "is the band at o of s an inline scalar's image: its head one of TIER2's CIDs (eve.vs _slot_image tier 2)"
  [s o]
  (loop [j 0]
    (cond (= j (count TIER2-WORDS)) false
          (let [w (nth TIER2-WORDS j)]
            (loop [i 0] (cond (= i 8) true (= (nth w i) (u16 s (+ o (* 2 i)))) (recur (inc i)) :else false)))
          true
          :else (recur (inc j)))))

(defn- extcid-headed?
  "is the block at off ExtCID-headed (INNER_OFFSET its own offset, VERSION 3, ACTIVE: FORMAT.md §2.1): a collection
   block, the kernel's tier-1 probe"
  [off]
  (let [h (rd off (+ FLAGS-OFF 4))]
    (and (= off (u32 h INNER-OFF)) (= (vs.core/rt-extcid-version) (bytes/at h VERSION-OFF))
         (= 1 (bit-and (bytes/at h FLAGS-OFF) (vs.core/rt-extcid-f-active))))))

(defn- band-child
  "the band at image offset b of the block at off (its slot at block offset pos): nil for a content image — empty, an
   inline scalar (tier 2), a child named by content and never faulted in, a value blob (tier 3 / 3b); the child's
   offset for a sealed collection, to scan; throws for a reference image (tier 4, tier 0: [16 B][the child's offset
   4][zeros 12])"
  [off image pos b]
  (when-not (or (bytes/zero-at? image b IMG) (tier2-at? image b))
    (let [inner (u32 (rd (+ off pos INNER-OFF) 4) 0)]
      (cond
        (and (bytes/zero-at? image (+ b 20) 12) (= inner (u32 image (+ b 16))))
        (throw (refused BY-REFERENCE {:head (bytes/hex-at image b 16)}))
        (< inner base) nil
        (extcid-headed? inner) inner
        :else nil))))

(defn- scan-block!
  "throws unless every image of the collection block at off, and of every collection below it, is a content image. The
   slots by kind (eve.vs _ser_walk; vs.net.walk slot-positions): a map / list root or list node @261 (image 5) · a list
   node's value region @LNODE-VALUE (image 5 + IMG; a reference — a copy is refused, as walk refuses it) · a vec root
   @VEC-TAIL and @VEC-TRIE · a vec node's occupied slots @265 · a bitmap node's children @269, then its kv entries —
   each key leaf (kmap.vs) and each 64-B kv value — · a collision node's kv entries. A key minted by its identity,
   [1][0x07][its address] (program_runtime.vs $ident_key), is refused like a reference image"
  [off]
  (let [image (vs.core/rt-block-image off)
        _ (when (nil? image) (throw (refused "a block the kernel cuts no image of" {:off off})))
        image (bytes/bin image)]
    (let [tag (bytes/at image 0)
          n (bytes/len image)
          slot! (fn [pos b] (let [c (band-child off image pos b)] (when (some? c) (scan-block! c))))]
      (cond
        (or (= tag T-MAP) (= tag T-LIST))
        (do (slot! MAP-SLOT 5)
            (when (and (= tag T-LIST) (not= n (+ 5 IMG)))
              (when (not= (u32 image 1) CPS)
                (throw (refused "a list node holding a copy of its element's block (list.vs list_conj_off), as walk refuses it"
                                {:vlen (u32 image 1)})))
              (slot! LNODE-VALUE (+ 5 IMG))))
        (= tag T-VEC)
        (if (= n (+ 17 IMG IMG))
          (do (slot! VEC-TAIL 17) (slot! VEC-TRIE (+ 17 IMG)))
          (loop [i 0] (when (< i (quot (- n 9) IMG)) (slot! (+ NODE-SLOTS (* CPS i)) (+ 9 (* IMG i))) (recur (inc i)))))
        (or (= tag T-HAMT) (= tag T-COLL))
        (let [hamt? (= tag T-HAMT)
              cc (if hamt? (popcount (u32 image 9)) 0)
              dc (if hamt? (popcount (u32 image 5)) (bytes/at image 1))]
          (loop [i 0] (when (< i cc) (slot! (+ 269 (* CPS i)) (+ 13 (* IMG i))) (recur (inc i))))
          (loop [k 0
                 kv (if hamt? (+ 13 (* cc IMG) (* dc 16)) 37)
                 bkv (if hamt? (+ 269 (* cc CPS) (* dc 16)) 293)]
            (when (< k dc)
              (let [klen (u32 image kv) vlen (u32 image (+ kv 4 klen)) v (+ kv 8 klen) bv (+ bkv 8 klen)]
                (when (and (>= klen 2) (= 1 (bytes/at image (+ kv 4))) (= 7 (bytes/at image (+ kv 5))))
                  (throw (refused BY-REFERENCE {:key (bytes/hex-at image (+ kv 4) klen)})))
                (if (and (= vlen CPS) (< (+ cc k) 32))
                  (do (slot! bv v) (recur (inc k) (+ v IMG) (+ bv CPS)))
                  (recur (inc k) (+ v vlen) (+ bv vlen)))))))
        :else
        (throw (refused "a block kind the seal walk does not dispatch (an rb.vs tree: its shape is its history, D-MD-4)"
                        {:tag tag}))))
    nil))

(defn- scan-error? [e] (true? (:vs.meter.input/scan (ex-data e))))

(defn- scan-refusal
  "nil when every band of the vector v's tree is a content image; else the scan's reason"
  [v]
  (try (scan-block! (vs.core/rt-addr v)) nil
       (catch :default e (if (scan-error? e) (ex-message e) (throw e)))))

;; ── the argument vector ─────────────────────────────────────────────────────────────────────────────────────────────

(defn- arg-vector
  "the arguments conj'd one by one into a fresh vector: a strict trie whose every slot carries its image eagerly (the
   defer-seal flag off for the build — a caller inside a transduce has it on — and restored after)"
  [args]
  (let [prev (set-defer-seal! false)]
    (try (loop [v [] s (seq args)] (if s (recur (conj v (first s)) (next s)) v))
         (finally (set-defer-seal! prev)))))

(defn- what
  "a name for the part x the scan refused, for the reason it gave"
  [x reason]
  (cond (fn? x) "a fn"
        (vs.core/rt-regex? x) "a regex"
        (string? x) "a string the kernel images by reference (a rope)"
        (list? x) "a list holding a collection"
        (seq? x) "a seq"
        ;; a collection read back out of a list is the copy list.vs kept inline: no block of its own to seal
        (coll? x) (if (= reason BY-REFERENCE) "a collection the kernel images by reference (a list's inline copy)" reason)
        :else "a value the kernel images by reference (an atom, a volatile, a var …)"))

(defn- parts
  "x's parts as [path-step part role]: a map's keys and values, a set's members, a vector's or a list's elements; none
   for anything else (a lazy or infinite seq is never walked)"
  [x]
  (cond (map? x) (mapcat (fn [e] [[(key e) (key e) :key] [(key e) (val e) :value]]) x)
        (set? x) (map (fn [m] [m m :member]) x)
        (or (vector? x) (list? x)) (map-indexed (fn [i e] [i e :element]) x)
        :else []))

(defn- offenders
  "the parts of x, under path, that the scan refuses — the deepest that refuse; x itself when it refuses and no part of
   it does (a tier-4 value, a block kind the walk does not dispatch). A list's elements are parts like a vector's: a
   list node holds each by reference (ExtCID v3, list.vs list_conj_ref), so an element is its own block and a refusal
   inside a list is named where it lies; an inline-copy node (list_conj_off) refuses at the copy, named by `what`"
  [x path role]
  (let [reason (scan-refusal (arg-vector [x]))]
    (cond
      (nil? reason) []
      :else (let [below (vec (mapcat (fn [p] (offenders (nth p 1) (conj path (nth p 0)) (nth p 2))) (parts x)))]
              (if (seq below) below [{:path path :role role :what (what x reason)}])))))

(defn- refuse! [args]
  (let [found (vec (mapcat (fn [i] (offenders (nth (vec args) i) [i] :argument)) (range (count args))))]
    (throw (ex-info (str "input-commitment: not committable — "
                         (if (seq found)
                           (apply str (interpose ", " (map (fn [o] (str (:what o) " at " (pr-str (:path o)))) found)))
                           "the argument vector")
                         " (merkle plan §5.4 #4: no portable image)")
                    {:vs.meter.input/refused found}))))

(defn- seal-hex [off] (bytes/hex (rd (+ off SHA-OFF) IMG)))

(defn input-commitment
  "\"sha256:<64 hex>\": the commitment a metering event names for the argument vector args (the ns doc); throws an ex-info
   carrying :vs.meter.input/refused [{:path :role :what} …] when a part of the input has no content image"
  [args]
  (let [v (arg-vector args)]
    (when (some? (scan-refusal v)) (refuse! args))
    (str "sha256:" (seal-hex (vs.core/rt-addr v)))))

;; ── the opening and the checker ─────────────────────────────────────────────────────────────────────────────────────

(defn- slice [s from to] (bytes/slice s from to))   ; vs.base.bin/slice: one kernel cut

(defn- slot-image
  "the 32-byte image of the 64-B slot at offset h of the raw block s (eve.vs _ser_slot, §2.6): the image it carries
   @SHA-OFF — its head (0..31) is never imaged (invariant E)"
  [s h]
  (slice s (+ h SHA-OFF) (+ h SHA-OFF IMG)))

(defn block-image
  "THE SEAL IMAGE of a raw block (a byte string: a map or set root of MAP-ROOT-SIZE B, a vector root of VEC-ROOT-SIZE B, a
   vector node of 265 + 64·n B holding n occupied slots), derived here from its bytes — [tag][payload], each slot as its
   32-byte image; throws for any other block"
  [s]
  (let [s (bytes/bin s)   ; a binary; a host's byte string is taken
        n (bytes/len s) tag (if (> n OWN) (bytes/at s OWN) -1)]
    (cond
      (and (= tag T-MAP) (= n MAP-ROOT-SIZE)) (bytes/join [(slice s OWN MAP-SLOT) (slot-image s MAP-SLOT)])
      (and (= tag T-VEC) (= n VEC-ROOT-SIZE)) (bytes/join [(slice s OWN VEC-TAIL) (slot-image s VEC-TAIL) (slot-image s VEC-TRIE)])
      (and (= tag T-VEC) (> n NODE-SLOTS) (zero? (mod (- n NODE-SLOTS) CPS)))
      (bytes/join (into [(slice s OWN NODE-SLOTS)] (map (fn [i] (slot-image s (+ NODE-SLOTS (* CPS i)))) (range (quot (- n NODE-SLOTS) CPS)))))
      :else (throw (ex-info (str "input-commitment: not a map root, a vector root or a vector node (" n " B, tag " tag ")")
                            {:vs.meter.input/check :block-kind})))))

(defn- key-of [s] (bytes/hex (vs.core/rt-crypto-sha256 (block-image s))))
;; XOR 0xEE flips each nibble with 0xE, so a hex text's XOR-0xEE is a digit-for-digit map, one pass (U1b: this was hex →
;; bytes → a vector of ints → bytes → hex); either case in, lower-case out
(def ^:private -XE-DIGIT
  (let [h "0123456789abcdef" H "0123456789ABCDEF"]
    (into {} (mapcat (fn [i] [[(.charCodeAt h i) (.charCodeAt h (bit-xor i 14))] [(.charCodeAt H i) (.charCodeAt h (bit-xor i 14))]])
                     (range 16)))))
(defn- xor-ee [hex-key] (vs.core/rt-bin-str (bytes/of-ints (mapv (fn [i] (get -XE-DIGIT (.charCodeAt hex-key i))) (range (.-length hex-key))))))   ; hex TEXT

(defn- leaf-path
  "the argument vector's path to element i, from its root's count @257, shift @261 and tail length @265: [[slot-offset
   …] from the root down] — the root's tail slot then the tail leaf's, or the root's trie slot then one per level (a
   strict trie: shift 0 is a leaf, vec.vs vec_nth)"
  [root i]
  (let [cnt (u32 root 257) sh (u32 root 261) tail (u32 root 265) tailoff (- cnt tail)]
    (when-not (and (>= i 0) (< i cnt))
      (throw (ex-info (str "input-commitment: argument " i " of " cnt) {:vs.meter.input/check :index})))
    (if (>= i tailoff)
      [VEC-TAIL (+ NODE-SLOTS (* CPS (- i tailoff)))]
      (loop [s sh acc [VEC-TRIE]]
        (if (zero? s)
          (conj acc (+ NODE-SLOTS (* CPS (bit-and i 31))))
          (recur (- s 5) (conj acc (+ NODE-SLOTS (* CPS (bit-and (bit-shift-right i s) 31))))))))))

(defn- child-at [s h] (u32 s (+ h INNER-OFF)))

(defn- banded
  "the raw block s read at slab offset off, its slots from s0 on, CPS apart, with each slot band the slab holds as 32
   zero bytes filled from the kernel's image of off (rt-block-image: [s from OWN to s0][each slot's 32-byte image]) —
   a slot written deferred (P5, seal at the crossing: eve.vs _ser_deferred) keeps a zero band in the slab, and the image
   carries the band an eager writer would have written, so the opening's blocks re-hash as the seal did"
  [s off s0]
  (let [image (vs.core/rt-block-image off)]
    (if (nil? image)
      s
      (let [image (bytes/bin image) il (bytes/len image)]
        (reduce (fn [s k]
                  (let [h (+ s0 (* CPS k)) ib (+ (- s0 OWN) (* IMG k))]
                    (if (and (bytes/zero-at? s (+ h SHA-OFF) IMG) (<= (+ ib IMG) il))
                      (bytes/join [(slice s 0 (+ h SHA-OFF)) (slice image ib (+ ib IMG)) (slice s (+ h SHA-OFF IMG) (bytes/len s))])
                      s)))
                s (range (quot (- (bytes/len s) s0) CPS)))))))

(defn opening
  "what a host hands a verifier for argument i of args (a map, a set or a vector): {:commitment (input-commitment args)
   :index i :blocks [the argument vector's raw blocks, its root first, down to the leaf holding argument i] :root-block
   [the argument's raw root block, its root-child band filled when it was written deferred]}"
  [args i]
  (let [c (input-commitment args)
        v (arg-vector args)
        root-off (vs.core/rt-addr v)
        root (banded (rd root-off VEC-ROOT-SIZE) root-off VEC-TAIL)
        path (leaf-path root i)
        tail-len (u32 root 265)
        ;; the blocks below the root along the path, each read at its sealed size (a leaf: its occupied slots)
        ;; (an interior trie node is a full-size allocation, vec.vs alloc_vec_node: its 32 slots are in bounds to scan)
        blocks (loop [ps path acc [root] depth 0]
                 (if (= 1 (count ps))
                   acc
                   (let [child (child-at (nth acc depth) (first ps))
                         occ (cond (= (first ps) VEC-TAIL) tail-len
                                   (= 2 (count ps)) 32
                                   ;; an unoccupied slot reads VERSION 0 (vec.vs vec_node_occupied)
                                   :else (loop [j 32]
                                           (if (and (> j 0) (zero? (bytes/at (rd (+ child NODE-SLOTS (* CPS (dec j)) VERSION-OFF) 1) 0)))
                                             (recur (dec j)) j)))]
                     (recur (rest ps) (conj acc (banded (rd child (+ NODE-SLOTS (* CPS occ))) child NODE-SLOTS)) (inc depth)))))
        arg-off (child-at (peek blocks) (peek path))
        tag (bytes/at (rd arg-off (inc OWN)) OWN)
        raw (cond (= tag T-MAP) (rd arg-off MAP-ROOT-SIZE)
                  (= tag T-VEC) (rd arg-off VEC-ROOT-SIZE)
                  :else (throw (ex-info "input-commitment: argument is not a map, a set or a vector"
                                        {:vs.meter.input/check :argument-kind})))
        image (let [i (vs.core/rt-block-image arg-off)] (when (some? i) (bytes/bin i)))
        ;; an image written under the defer flag reads 32 zero bytes in the slab; the opening carries the image the
        ;; kernel's seal folded for it (eve.vs _ser_deferred), so the block is the one an eager writer would have made
        filled (fn [s h ib] (if (bytes/zero-at? s (+ h SHA-OFF) IMG)
                              (bytes/join [(slice s 0 (+ h SHA-OFF)) (slice image ib (+ ib IMG)) (slice s (+ h SHA-OFF IMG) (bytes/len s))])
                              s))
        root-block (if (= tag T-MAP) (filled raw MAP-SLOT 5) (filled (filled raw VEC-TAIL 17) VEC-TRIE (+ 17 IMG)))]
    {:commitment c :index i :blocks blocks :root-block root-block}))

(defn- check! [ok? what]
  (when-not ok? (throw (ex-info (str "input-commitment: the opening does not check — " what) {:vs.meter.input/check what}))))

(defn checked-count
  "the count of argument (:index o) of the input `commitment` names, read at @257 of its root block once the opening o
   (opening's shape) has re-hashed bottom-up to the commitment; throws {:vs.meter.input/check …} at the first re-hash
   that disagrees"
  [commitment o]
  (let [i (:index o) blocks (when (vector? (:blocks o)) (mapv bytes/bin (:blocks o))) rb (bytes/bin (:root-block o))
        _ (check! (and (string? commitment) (= "sha256:" (subs commitment 0 7))) :commitment-form)
        _ (check! (and (vector? blocks) (seq blocks)) :blocks)
        path (leaf-path (first blocks) i)
        _ (check! (= (count path) (count blocks)) :path-length)
        k (key-of rb)
        ;; the leaf's band for the argument: its key, or a set root's XOR 0xEE…
        leaf-band (bytes/hex-at (peek blocks) (+ (peek path) SHA-OFF) IMG)
        _ (check! (or (= leaf-band k) (= leaf-band (xor-ee k))) :argument-band)
        top (loop [j (dec (count blocks))]
              (let [h (key-of (nth blocks j))]
                (if (zero? j)
                  h
                  (do (check! (= h (bytes/hex-at (nth blocks (dec j)) (+ (nth path (dec j)) SHA-OFF) IMG)) :node-band)
                      (recur (dec j))))))]
    (check! (= top (subs commitment 7)) :commitment)
    (u32 rb COUNT-OFF)))
