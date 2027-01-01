;; vs-test-timeout: 120
(ns extcid-v3-layout-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.bin :as bytes]))

;; ExtCID v3 — docs/extcid-v3-format.md §2.1 (the core: the first 64 bytes of every own header and the whole of
;; every slot) and §2.4 D (a child pointer is 64 bytes: a slot occupies bytes 0..63 of its position and the next slot
;; begins at +64), asserted on the blocks the kernel builds: a map, a vector, and a 33-key map (a HAMT root with child
;; nodes). IMPL-PLAN.md §5 A5, R-A5.1. Reads only (vs.core/rt-addr, rt-block-text): nothing is written or freed.
;;
;; The layout values are the ones this test ASSERTS. vs/test/core-census/v3_layout.py --check reads every
;; (def EXTCID_<NAME> n) below and refuses one that differs from vs/src/vs/kernel/wasm/extcid.vs (the one definition,
;; invariant A) or from FORMAT.md, so no second value can exist.
(def EXTCID_OWN 256)
(def EXTCID_CORE 64)
(def EXTCID_VERSION 3)
(def EXTCID_INNER_OFF 16)
(def EXTCID_INNER_SIZE 6)
(def EXTCID_VERSION_OFF 22)
(def EXTCID_FLAGS_OFF 24)
(def EXTCID_FLAGS_SIZE 4)
(def EXTCID_SHA_OFF 32)
(def EXTCID_SHA_SIZE 32)
(def EXTCID_EXT_OFF 64)
(def EXTCID_F_ACTIVE 1)
(def EXTCID_F_EXT 1024)
(def EXTCID_F_ATTESTED 2048)
(def EXTCID_F_SEQ_ALL 960)
(def EXTCID_F_SLOT 961)

;; The bodies: each collection's own layout (hamt.vs, vec.vs). Invariant C: nothing in a body moves but the slot stride,
;; so every field before a body's first slot keeps its place; what follows a slot is found by the stride.
(def SLAB-BASE 65536)                          ;; the first block offset of the slab (vs.merkle BASE)
(def SLAB-END 2147483647)                      ;; past every i32 offset: a garbage address is refused, not unboxed
(def MAP-TAG 0xED)                             ;; a map value's root: tag, count u32, the HAMT node's slot (ROOT_CHILD_OFF)
(def MAP-SLOT (+ EXTCID_OWN 5))
(def HAMT-TAG 0x01)                            ;; a bitmap node: tag, flags u16, kv_total u16, data bitmap u32,
(def HAMT-DATAMAP (+ EXTCID_OWN 5))            ;;   node bitmap u32, the children's slots, a 16-B key hash per entry,
(def HAMT-NODEMAP (+ EXTCID_OWN 9))            ;;   then per entry [klen u32][key leaf][vlen u32][the value's slot]
(def HAMT-CHILDREN (+ EXTCID_OWN 13))
(def HAMT-HASH 16)
(def COLL-TAG 0x03)                            ;; a collision node: tag, count u8, the hash, then the entries
(def COLL-COUNT (+ EXTCID_OWN 1))
(def COLL-KV (+ EXTCID_OWN 37))
(def VEC-TAG 0x12)                             ;; a vector root: tag, count, shift, tail_len u32, owner, the tail's slot,
(def VEC-SHIFT (+ EXTCID_OWN 5))
(def VEC-TAIL-LEN (+ EXTCID_OWN 9))            ;;   then the trie's slot (VEC_TAIL_OFF, VEC_TRIE_OFF)
(def VEC-TAIL (+ EXTCID_OWN 17))
(def VEC-TRIE (+ VEC-TAIL EXTCID_CORE))
(def VEC-NODE-CHILDREN (+ EXTCID_OWN 9))       ;; a vector node: tag, flags, then the children's slots

(defn- le "the n-byte little-endian unsigned integer at o of the binary s" [s o n]
  (loop [i (dec n) x 0] (if (neg? i) x (recur (dec i) (+ (* x 256) (bytes/at s (+ o i)))))))
(defn- popcount [x] (loop [x x c 0] (if (zero? x) c (recur (bit-and x (dec x)) (inc c)))))
(defn- at "the n bytes at slab offset off (a binary: the kernel's -bin row), or nil outside the slab" [off n]
  (when (and (number? off) (>= off SLAB-BASE) (< (+ off n) SLAB-END)) (vs.core/rt-block-text-bin off n)))
(defn- tag-of [off] (let [t (at (+ off EXTCID_OWN) 1)] (if (some? t) (bytes/at t 0) -1)))

(defn- core-of "the 64-byte core at slab offset off, decoded by §2.1's names (nil outside the slab)" [off]
  (let [c (at off EXTCID_CORE)
        rsv (+ EXTCID_FLAGS_OFF EXTCID_FLAGS_SIZE)]
    (when (some? c)
      {:inner (le c EXTCID_INNER_OFF EXTCID_INNER_SIZE)
       :version (bytes/at c EXTCID_VERSION_OFF)
       :rsv23 (bytes/at c (inc EXTCID_VERSION_OFF))
       :rsv28-zero (bytes/zero-at? c rsv (- EXTCID_SHA_OFF rsv))
       :flags (le c EXTCID_FLAGS_OFF EXTCID_FLAGS_SIZE)
       :sha (bytes/hex (bytes/slice c EXTCID_SHA_OFF (+ EXTCID_SHA_OFF EXTCID_SHA_SIZE)))
       :sha-zero (bytes/zero-at? c EXTCID_SHA_OFF EXTCID_SHA_SIZE)})))

(defn- own-ok
  "§2.1 on the own header of the block at off (INNER_OFFSET is off, VERSION 3, bytes 23 and 28..31 zero, ACTIVE, no FLAGS
   bit past 11) and §2.2's closing line with invariant G (a collection node carries no EXT: bytes 64..255 are zero).
   Answers the decoded core, or nil when off names no block in the slab."
  [what off]
  (let [h (core-of off)
        x (at off EXTCID_OWN)]
    (testing (str what " own header @" off)
      (is (and (some? h) (some? x)) "a block in the slab")
      (when (and (some? h) (some? x))
        (is (= off (:inner h)) "INNER_OFFSET is the block's own offset")
        (is (= EXTCID_VERSION (:version h)) "VERSION is 3")
        (is (zero? (:rsv23 h)) "byte 23 is zero")
        (is (:rsv28-zero h) "bytes 28..31 are zero")
        (is (= EXTCID_F_ACTIVE (bit-and (:flags h) EXTCID_F_ACTIVE)) "FLAGS holds ACTIVE")
        (is (< (:flags h) (* 2 EXTCID_F_ATTESTED)) "no FLAGS bit past 11")
        (is (zero? (bit-and (:flags h) EXTCID_F_EXT)) "no EXT on a collection node (invariant G)")
        (is (bytes/zero-at? x EXTCID_EXT_OFF (- EXTCID_OWN EXTCID_EXT_OFF)) "bytes 64..255 are zero without EXT")
        h))))

(defn- slot-ok
  "§2.1's slot column and §2.4 D on the 64 bytes at s: an address in the address band (invariant J), VERSION 3, reserved
   bytes zero, FLAGS only ACTIVE and seal-equality bits. When the child is a collection node (node? true) it is a v3
   block (own-ok) and the slot carries its seal-equality bits and its own SHA (zero only while deferred). Answers the
   child's offset (0 when the slot holds none)."
  ([what s] (slot-ok what s true))
  ([what s node?]
   (let [sl (core-of s)]
     (testing (str what " slot @" s)
       (is (some? sl) "the slot lies in the slab")
       (if (nil? sl)
         0
         (let [c (:inner sl)]
           (is (>= c SLAB-BASE) "the address band holds a block's address")
           (is (= EXTCID_VERSION (:version sl)) "slot VERSION is 3")
           (is (zero? (:rsv23 sl)) "slot byte 23 is zero")
           (is (:rsv28-zero sl) "slot bytes 28..31 are zero")
           (is (= EXTCID_F_ACTIVE (bit-and (:flags sl) EXTCID_F_ACTIVE)) "slot FLAGS holds ACTIVE")
           (is (= (:flags sl) (bit-and (:flags sl) EXTCID_F_SLOT)) "slot FLAGS: ACTIVE and the seal-equality bits only")
           (when (and node? (>= c SLAB-BASE))
             (let [ch (own-ok (str what " child") c)]
               (when (some? ch)
                 (is (= (bit-and (:flags sl) EXTCID_F_SEQ_ALL) (bit-and (:flags ch) EXTCID_F_SEQ_ALL))
                     "the slot carries the child's seal-equality bits")
                 (is (or (:sha-zero sl) (= (:sha sl) (:sha ch))) "the slot's SHA is the child's own"))))
           (if (>= c SLAB-BASE) c 0)))))))

(defn- entries-walk
  "the n entries from p: each [klen u32][key leaf][vlen u32][value], the value one 64-byte slot naming a block (invariant
   J). A vlen that is not 64 fails and ends the walk (what follows it cannot be located). Answers the entries reached."
  [what n p]
  (loop [i 0 p p]
    (if (< i n)
      (let [kb (at p 4)
            kl (if (some? kb) (le kb 0 4) -1)
            vb (when (and (>= kl 0) (< kl SLAB-BASE)) (at (+ p 4 kl) 4))
            vl (if (some? vb) (le vb 0 4) -1)]
        (is (= EXTCID_CORE vl) (str what " entry " i ": the value is one 64-byte slot"))
        (if (= EXTCID_CORE vl)
          (do (slot-ok (str what " value " i) (+ p 8 kl) false)
              (recur (inc i) (+ p 8 kl vl)))
          i))
      n)))

(defn- hamt-walk
  "every node under the HAMT node at off: own-ok; the children's slots at +64 apiece (§2.4 D); each entry's value a
   64-byte slot. Answers the number of entries reached."
  [what off]
  (let [t (tag-of off)]
    (is (or (= t HAMT-TAG) (= t COLL-TAG)) (str what ": a HAMT node's tag"))
    (cond
      (= t COLL-TAG)
      (do (own-ok what off)
          (entries-walk (str what " collision") (bytes/at (at (+ off COLL-COUNT) 1) 0) (+ off COLL-KV)))
      (= t HAMT-TAG)
      (let [_ (own-ok what off)
            hb (at off HAMT-CHILDREN)
            ne (popcount (le hb HAMT-DATAMAP 4))
            nc (popcount (le hb HAMT-NODEMAP 4))
            below (reduce + 0 (map (fn [i] (hamt-walk (str what "/" i)
                                                      (slot-ok (str what " child " i)
                                                               (+ off HAMT-CHILDREN (* i EXTCID_CORE)))))
                                   (range nc)))]
        (+ below (entries-walk what ne (+ off HAMT-CHILDREN (* nc EXTCID_CORE) (* ne HAMT-HASH)))))
      :else 0)))

(defn- map-walk [what m]
  (let [off (vs.core/rt-addr m)]
    (is (and (number? off) (>= off SLAB-BASE)) (str what ": a block in the slab"))
    (is (= MAP-TAG (tag-of off)) (str what ": a map root's tag"))
    (own-ok what off)
    (let [n (hamt-walk (str what " node") (slot-ok (str what " root") (+ off MAP-SLOT)))
          node (:inner (core-of (+ off MAP-SLOT)))]
      ;; A collection's digest is computed on first need, not where the collection is built (P5, seal at the crossing: eve.vs
      ;; THE PENDING COLLECTION SEAL; attestation_test.vs reads its digests the same way since 58a0fb467f8, 2026-12-08). Until
      ;; then the digest and the slot naming the block read zero, and the slot stays so: a seal computes a deferred slot's
      ;; image and writes nothing into it. rt-seal-verify asks for the root's digest and recomputes it.
      (is (= 1 (vs.core/rt-seal-verify m)) (str what ": the root's digest is the one its bytes give"))
      (is (false? (:sha-zero (core-of off))) (str what ": the root carries its SHA once it is asked for"))
      (is (false? (:sha-zero (core-of node))) (str what ": so does its node, whose digest the root's folds in"))
      (let [slot (core-of (+ off MAP-SLOT))]
        (is (or (:sha-zero slot) (= (:sha slot) (:sha (core-of node))))
            (str what ": the root's slot carries its node's SHA, or none while deferred")))
      n)))

(deftest a-map
  (is (= 3 (map-walk "{:a 1 :b \"two\" :c 3.5}" {:a 1 :b "two" :c 3.5}))))

(deftest a-33-key-map
  (let [m (into {} (map (fn [i] [i (keyword (str "k" i))]) (range 33)))
        off (vs.core/rt-addr m)
        node (:inner (core-of (+ off MAP-SLOT)))]
    (is (= 33 (map-walk "33 keys" m)) "every entry reached through 64-byte slots")
    (testing "33 keys over 32 ways: the root node has child nodes, their slots 64 bytes apart"
      (let [h (at node (+ HAMT-NODEMAP 4))]
        (is (and (some? h) (pos? (popcount (le h HAMT-NODEMAP 4)))))))))

(deftest a-vector
  (let [v (conj [] :a "b" 3.5)
        off (vs.core/rt-addr v)]
    (is (= VEC-TAG (tag-of off)) "a vector root's tag")
    (own-ok "[:a \"b\" 3.5]" off)
    (is (= 3 (le (at off (+ VEC-TAIL-LEN 4)) VEC-TAIL-LEN 4)))
    (let [tail (slot-ok "the tail" (+ off VEC-TAIL))]
      (doseq [i (range 3)]
        (slot-ok (str "element " i) (+ tail VEC-NODE-CHILDREN (* i EXTCID_CORE)) false)))))

(deftest a-vector-with-a-trie
  (let [v (vec (range 40))
        off (vs.core/rt-addr v)
        n (le (at off (+ VEC-TAIL-LEN 4)) VEC-TAIL-LEN 4)]
    (own-ok "(vec (range 40))" off)
    (is (= 8 n) "40 elements: a full leaf in the trie, 8 in the tail")
    (let [tail (slot-ok "the tail" (+ off VEC-TAIL))
          trie (slot-ok "the trie, the next slot at +64" (+ off VEC-TRIE))]
      (doseq [i (range n)]
        (slot-ok (str "tail element " i) (+ tail VEC-NODE-CHILDREN (* i EXTCID_CORE)) false))
      ;; a trie node above the leaves (shift > 0) holds node slots; a leaf holds element slots
      (slot-ok "the trie's first child" (+ trie VEC-NODE-CHILDREN) (pos? (le (at off (+ VEC-SHIFT 4)) VEC-SHIFT 4))))))
