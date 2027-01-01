;; retire_stride_test.vs — ExtCID v3, work A3 (R-A3.4, R-A3.5).
;;
;; A map root, its nodes and an atom hold their children in 64-byte slots (FORMAT.md §2.1, invariant D: the slot is the
;; child's core; the next slot begins at +64), and the retire walk reads them at that stride: a committed swap! frees
;; what it superseded AT THE WRITE (VSv1's walk over old and new, the old version's path copy back to
;; the allocator) while the new version's blocks stay live. (2026-12-04: that walk is deleted; under THE TALLY the write drops
;; the version it replaced and the flush frees it, and the path copy under it, once nothing else holds it — the last deftest.)
;; Blocks are read in place — the slab bytes by address
;; (vs.core/rt-addr, wasm-memory-read-*) and the allocator's own bit through the page-inspection row the census names,
;; vs.core/rt-kstat-block-free (program_runtime.vs → alloc.vs alloc_kstat_block_free: 1 = the block's free-bitmap bit
;; is clear, or set with its descriptor pending; 0 = live). The superseded version is never dereferenced: its address is
;; read out of the atom's slot, so no scope is handed it and nothing but the atom held it.
;;
;; Run: vs test vs/test/vs/retire_stride_test.vs   (green on A0's merged Phase-A build; the layout rows read v3 bytes)
(ns retire-stride-test
  (:require [clojure.test :refer [deftest is testing]]))

;; The positions this file reads — extcid.vs's layout (FORMAT.md §2.1) and the owners' body offsets (hamt.vs, atom.vs).
(def EXTCID_CORE        64)    ;; one slot; the stride between slots
(def EXTCID_INNER_OFF   16)    ;; INNER_OFFSET (low 4 bytes read)
(def EXTCID_VERSION_OFF 22)    ;; VERSION byte = 3
(def EXTCID_VERSION      3)
(def EXTCID_FLAGS_OFF   24)    ;; FLAGS u32
(def EXTCID_F_ACTIVE     1)
(def EXTCID_F_SLOT     961)    ;; ACTIVE | the seal-equality bits: all a slot's FLAGS may hold
(def ROOT_CHILD_OFF    261)    ;; hamt.vs: the map root's child slot, 261..324
(def NODE_NODE_BM_OFF  265)    ;; hamt.vs: a bitmap node's child bitmap
(def NODE_CHILDREN_OFF 269)    ;; hamt.vs: the first child slot; slot i at + i × EXTCID_CORE
(def ATOM_EXTCID_OFF    24)    ;; atom.vs: the atom's value slot, 24..87

(defn- u8 [a] (wasm-memory-read-u8 0 a))
(defn- u32 [a] (wasm-memory-read-u32 0 a))
(defn- addr [x] (vs.core/rt-addr x))
(defn- block-free [b] (vs.core/rt-kstat-block-free b))
(defn- inner [slot] (u32 (+ slot EXTCID_INNER_OFF)))
(defn- popcount [x] (loop [x x n 0] (if (zero? x) n (recur (bit-and x (dec x)) (inc n)))))

;; §2.1's slot column, read in place: VERSION 3, the reserved byte 23 and bytes 28..31 zero, FLAGS ACTIVE and nothing
;; past the seal-equality bits, and an INNER_OFFSET that names a block whose own INNER_OFFSET is itself
(defn- slot-ok? [s]
  (let [f (u32 (+ s EXTCID_FLAGS_OFF)) c (inner s)]
    (and (= EXTCID_VERSION (u8 (+ s EXTCID_VERSION_OFF)))
         (zero? (u8 (+ s EXTCID_VERSION_OFF 1)))
         (zero? (u32 (+ s EXTCID_FLAGS_OFF 4)))
         (= EXTCID_F_ACTIVE (bit-and f EXTCID_F_ACTIVE))
         (zero? (bit-and f (bit-not EXTCID_F_SLOT)))
         (= c (inner c)))))

(defn- table [n] (zipmap (range n) (map (fn [i] (* 10 i)) (range n))))
;; the atom's current version, read out of its slot (no deref: nothing hands the version to this scope)
(defn- current-root [a] (inner (+ (addr a) ATOM_EXTCID_OFF)))

(deftest an-atom-swap-and-cas-round-trip
  ;; R-A3.4: the atom's slot is one 64-B core; swap! / compare-and-set! / reset! move it whole
  (let [a (atom {:a 1 :b 2})]
    (is (= {:a 3 :b 2} (swap! a assoc :a 3)))
    (is (= {:a 3 :b 2} @a))
    (let [v @a]
      (is (true? (compare-and-set! a v {:x 1})) "a CAS on the current version commits")
      (is (= {:x 1} @a))
      (is (false? (compare-and-set! a v {:y 2})) "a CAS on a superseded version loses")
      (is (= {:x 1} @a)))
    (reset! a [1 2 3])
    (is (= [1 2 3] @a))
    (is (= [1 2 3 4] (swap! a conj 4)))
    (is (slot-ok? (+ (addr a) ATOM_EXTCID_OFF)) "the atom's value slot is a v3 slot")
    (is (= (current-root a) (addr @a)) "the slot names the version deref answers")))

(deftest a-map-holds-its-children-at-the-64-byte-stride
  ;; R-A3.1: the root slot at 261..324 and every child slot of the root node, at 269 + 64·i
  (let [m (table 40)
        r (addr m)
        node (inner (+ r ROOT_CHILD_OFF))
        cc (popcount (u32 (+ node NODE_NODE_BM_OFF)))]
    (is (slot-ok? (+ r ROOT_CHILD_OFF)) "the root's child slot")
    (is (pos? cc) "a 40-key map's root node has a child node")
    (doseq [i (range cc)]
      (is (slot-ok? (+ node NODE_CHILDREN_OFF (* i EXTCID_CORE))) (str "child slot " i " at +" (* i EXTCID_CORE))))
    (is (= 40 (count m)))
    (is (every? (fn [i] (= (* 10 i) (get m i))) (range 40)))))

;; Frees are queued with the write's epoch and released by the flush once no reader can still be on it (the memory
;; model: below the minimum pinned epoch − 2). THE FLUSH IS BATCHED (docs/maintenance.md, 2026-11-13; boot.vs's default):
;; it waits until 1,024 blocks stand at zero, so this asks for one, as the census tests settle. MEASURED (2026-12-25, pair
;; 7e9b17a4afec7c58): after eight writes elsewhere, which this file made before, v1's root and node read live; the same
;; program under VS_TALLY_FLUSH=strict reads both freed, and there 100, 1,000 and 4,000 swaps of a 40-key map leave the same
;; 3 blocks. So the blocks waited, they did not leak
(defn- advance! []
  (dotimes [_ 4] (vs.core/rt-epoch-inc))
  (dotimes [_ 3] (vs.core/rt-sweep)))

(def T_HAMT_NODE_BITMAP 1)    ;; eve.vs: a bitmap node's tag @256
;; every bitmap node under a map root, reached through the slots at the 64-byte stride (the walk retire.vs makes)
(defn- nodes-of [root]
  (loop [todo [(inner (+ root ROOT_CHILD_OFF))] out []]
    (if (empty? todo)
      out
      (let [n (peek todo) todo (pop todo)]
        (if (= T_HAMT_NODE_BITMAP (u8 (+ n 256)))
          (let [cc (popcount (u32 (+ n NODE_NODE_BM_OFF)))]
            (recur (into todo (map (fn [i] (inner (+ n NODE_CHILDREN_OFF (* i EXTCID_CORE)))) (range cc))) (conj out n)))
          (recur todo (conj out n)))))))

(deftest a-swap-frees-the-superseded-path-copy-at-the-write
  ;; R-A3.5, a swap! replacing one key: the second swap! path-copies v1's root node, and v1 — the atom's drop at the write
  ;; its last hold — frees with the path copy under it once the epoch has moved past the write (advance!). UNDER THE TALLY
  ;; (memory-model.md §THE TALLY, 2026-10-20): a value handed out is kept by the scope it is handed out in (the first
  ;; swap!'s result, the second's fn argument), and a block's children are released only when the block itself frees, so
  ;; each swap! runs in a scope of its own — a loop iteration's, which closes with nil — and v1 has no holder but the atom
  ;; when the write lets go of it. MEASURED on the shipped pair (source c50888b67, 2026-12-04): with both swaps in this
  ;; deftest's own scope, as this row was first written (VSv1's walk freed the path copy at the write, whoever held the
  ;; root), v1's root and root node read live after the write and the advance; with each swap in an iteration's scope, both
  ;; read freed. Only the node is asserted: v1's root block is of the class every new map root takes, and the reads
  ;; between the free and an assertion of it (the `is` rows above it) take it back as-is (MEASURED: freed in the probe,
  ;; live again by its row here). v2's root and every node of v2 read live.
  (let [a (atom (table 40))]
    (dotimes [_ 1] (swap! a assoc 1 -1) nil)
    (let [r1 (current-root a)
          n1 (inner (+ r1 ROOT_CHILD_OFF))]
      (is (= 0 (block-free n1)) "v1's root node is live while the atom holds it")
      (dotimes [_ 1] (swap! a assoc 2 -2) nil)
      (advance!)
      (let [r2 (current-root a)
            n2 (inner (+ r2 ROOT_CHILD_OFF))]
        (is (not= r1 r2))
        (is (not= n1 n2))
        (is (= 1 (block-free n1)) "v1's root node: freed with v1, the write's drop its last hold")
        (is (= 0 (block-free r2)) "v2's root: live")
        (is (= 0 (block-free n2)) "v2's root node: live")
        (is (every? (fn [b] (= 0 (block-free b))) (nodes-of r2)) "every node of v2, reached at the 64-byte stride: live")
        (is (slot-ok? (+ r2 ROOT_CHILD_OFF)) "v2's root slot")
        (is (= (assoc (table 40) 1 -1 2 -2) @a))))))
