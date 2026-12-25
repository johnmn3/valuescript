;; vs-test-timeout: 600
(ns ^{:vs/repl true} scalar-blocks-test   ;; R-A4.7's quoted form is evaluated: `vs test` compiles it with the REPL
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.bin :as bytes]))

;; ExtCID v3, work A4 — every element a collection holds is a BLOCK the slot names (IMPL-PLAN.md §5 A4: R-A4.1, R-A4.2,
;; R-A4.6, R-A4.7; R9 — the INT32 direct path is gone; invariant J). A slot's address band holds an address and nothing
;; else: for every element of a vector, the slot's INNER_OFFSET is the address of a live block of the element's own kind
;; (its type-CID at 0..15 is the one the same literal's own block carries — A0's ruling on A4's Q1: the kernel's
;; scalar blocks are its existing box_i32 / FLOAT64 / NIL / BOOL / string / keyword blocks — flat value blocks,
;; FORMAT.md §2.4 J: a 16-byte type-CID then the payload, no ExtCID header), and never
;; the element's value. Reads only (vs.core/rt-addr, rt-block-text, rt-kstat-block-free, wasm-memory-read-u32): nothing
;; is written or freed.
;;
;; An address is held as a NUMBER, never as a word the program assembles: `inner` reads INNER_OFFSET through the memory
;; read row (wasm-memory-read-u32 → mmap/i32, whose answer is cbox_i32'd: a box_i32 whose payload is the address), the
;; form every offset seam's uzp reads as the address. A word assembled from the slot's bytes by arithmetic reaches a seam
;; raw, and a raw word in the slab is a REFERENCE: the address of 7's box_i32 block IS 7 to uzp, and the address of
;; 1.5's FLOAT64 block is 1 (program_runtime.vs uzp, read in code). MEASURED by A0 2026-10-24 7:09 AM ET over the landed
;; builder (912591e8a5c042ea): the row "the address is a live block" trapped in rt-kstat-block-free (`wasm trap: integer
;; divide by zero`). Read this way, 1.5's slot answers its block's address and that block live (.work/extcid/logs/A4/
;; sbprobe.log, 7:18 AM ET). retire_stride_test.vs reads its INNER_OFFSETs the same way.
;;
;; "Live" is asked of the allocator only for an allocator block. A string literal's block is the program's constant: it
;; lies in a region whose first u32 is not PAGE_MAGIC, the discriminator alloc.vs page_of reads, and nothing frees it.
;; MEASURED 2026-10-24 7:20 AM ET over the same builder: "s"'s block at 16949968,
;; region 16842752's first u32 0, no page-headed region within 40 regions back, the same block the literal "s"
;; evaluates to; the other five elements on a class-3 page. alloc_kstat_block_free has no answer for such a region
;; (page_of hands back the bare region and the block size read is payload, 0: the same trap, .work/extcid/logs/A4/
;; sbprobe.log, element 2). So a static element's row is that its slot names the literal's own block.
;;
;; The layout names below are FORMAT.md §2.1's and vec.vs's (vs/test/core-census/v3_layout.py --check holds the
;; EXTCID_* table of vs/test/vs/extcid_v3_layout_test.vs to extcid.vs; these are the same values).
(def EXTCID_OWN 256)
(def EXTCID_CORE 64)
(def EXTCID_INNER_OFF 16)
(def EXTCID_INNER_SIZE 6)
(def EXTCID_VERSION_OFF 22)
(def EXTCID_VERSION 3)
(def SLAB-BASE 65536)                       ;; the first block offset of the slab
(def SLAB-END 2147483647)
(def VEC-TAIL (+ EXTCID_OWN 17))            ;; vec.vs VEC_TAIL_OFF (273): the tail leaf's slot
(def VEC-TAIL-LEN (+ EXTCID_OWN 9))         ;; vec.vs VEC_TAIL_LEN_OFF (265)
(def VEC-NODE-CHILDREN (+ EXTCID_OWN 9))    ;; vec.vs VEC_NODE_CHILDREN_OFF (265): a node's first slot
(def INT32-TYPEKEY 3503345873)              ;; 0xd0d0d0d1: a box_i32 block's first u32 (runtime.vs runtime_box_i32)
(def BOX-PAYLOAD 16)                        ;; a box_i32 / FLOAT64 block's payload offset
(def PAGE-MAGIC 1346455365)                 ;; alloc.vs PAGE_MAGIC ('PAGE' LE): an allocator region's first u32
(def REGION 1048576)                        ;; alloc.vs REGION_SIZE; regions start at HEADER_SIZE = SLAB-BASE

(defn- le [s o n] (loop [i (dec n) x 0] (if (neg? i) x (recur (dec i) (+ (* x 256) (bytes/at s (+ o i)))))))
(defn- at [off n] (when (and (number? off) (>= off SLAB-BASE) (< (+ off n) SLAB-END)) (vs.core/rt-block-text-bin off n)))   ; a binary (U4)
(defn- inner "the INNER_OFFSET of the slot at s, as a number (its six bytes: the low four the address, the high two zero;
  -1 when the slot is unreadable or its high bytes are not zero)" [s]
  (let [c (at s EXTCID_CORE)]
    (if (and (some? c) (= 0 (le c (+ EXTCID_INNER_OFF 4) (- EXTCID_INNER_SIZE 4))))
      (wasm-memory-read-u32 0 (+ s EXTCID_INNER_OFF))
      -1)))
(defn- allocator-block? "a lies in a page-headed region (alloc.vs page_of's own test)" [a]
  (= PAGE-MAGIC (wasm-memory-read-u32 0 (+ SLAB-BASE (* REGION (quot (- a SLAB-BASE) REGION))))))
(defn- cid "a block's 16-byte type-CID, as hex" [off] (let [c (at off 16)] (when (some? c) (bytes/hex c))))
(defn- elem-slots "the slots of a tail-only vector's elements (count ≤ 32)" [v]
  (let [off (vs.core/rt-addr v)
        n (le (at off (+ VEC-TAIL-LEN 4)) VEC-TAIL-LEN 4)
        tail (inner (+ off VEC-TAIL))]
    (mapv (fn [i] (+ tail VEC-NODE-CHILDREN (* i EXTCID_CORE))) (range n))))

(def LITS [:k 1.5 "s" nil true 7])

(deftest vec-nth-is-each-literal
  (let [v [:k 1.5 "s" nil true 7]]
    (doseq [i (range (count LITS))]
      (is (= (nth LITS i) (nth v i)) (str "element " i)))))

(deftest every-element-is-a-live-block-of-its-kind-never-its-value
  (let [v [:k 1.5 "s" nil true 7]
        slots (elem-slots v)]
    (is (= (count LITS) (count slots)) "six element slots in the tail")
    (doseq [[i s] (map-indexed vector slots)]
      (let [c (inner s)
            lit (nth LITS i)]
        (testing (str "element " i " " (pr-str lit))
          (is (= EXTCID_VERSION (bytes/at (at s EXTCID_CORE) EXTCID_VERSION_OFF)) "a v3 slot")
          (is (>= c SLAB-BASE) "the address band holds a block's address, not a value")
          (if (allocator-block? c)
            (is (= 0 (vs.core/rt-kstat-block-free c)) "the address is a live block")
            (is (= (vs.core/rt-addr lit) c) "a static block: the literal's own, which nothing frees"))
          (when (some? lit)
            (let [own (vs.core/rt-addr lit)]
              (when (and (number? own) (>= own SLAB-BASE))
                (is (= (cid own) (cid c)) "the block's type-CID is the literal's own kind")))))))
    (let [c7 (inner (nth slots 5))
          b (at c7 (+ BOX-PAYLOAD 4))]
      (is (not= 7 c7) "7's slot does not hold 7")
      (is (= INT32-TYPEKEY (le b 0 4)) "7 is a box_i32 block")
      (is (= 7 (le b BOX-PAYLOAD 4)) "whose payload is 7"))))

(deftest equality-and-lookup-over-block-elements
  (is (= 1 (get {:a 1} :a)))
  (is (= [:a :a] [:a :a]))
  (is (= [1 2 3] [1 2 3]))
  (let [mix (fn [] (into [] (take 40 (cycle LITS))))
        a (mix)
        b (vec (take 40 (cycle [:k 1.5 "s" nil true 7])))]
    (is (= 40 (count a)))
    (is (= a b) "a 40-element mixed vector is = to a fresh build")
    (is (= (nth a 39) (nth LITS (mod 39 6))))))

(deftest lists-and-forms-hold-blocks
  (let [l (list 1 2 3)]
    (is (= '(1 2 3) l))
    (is (= 1 (first l)) "(first (list 1 2 3)) is the box_i32 block = 1")
    (let [f (vs.core/rt-addr (first l))
          b (at f (+ BOX-PAYLOAD 4))]
      (when (some? b)
        (is (= INT32-TYPEKEY (le b 0 4)) "the head is a box_i32 block")
        (is (= 1 (le b BOX-PAYLOAD 4)))))
    (is (= 3 (nth l 2)))
    (is (= 6 (apply + l))))
  (let [form '(f 1 2)]
    (testing "a quoted form evaluated and walked"
      (is (= 'f (first form)))
      (is (= [1 2] (vec (rest form))))
      (is (= 3 (count form)))
      (is (= 3 (eval (list 'let ['f '(fn [a b] (+ a b))] form)))))))

(deftest keywords-are-one-block-per-name
  (let [v1 [:a 1]
        v2 [2 :a]]
    (is (= (inner (nth (elem-slots v1) 0)) (inner (nth (elem-slots v2) 1)))
        "two vectors' :a elements name one block")
    (is (identical? (nth v1 0) (nth v2 1))))
  (is (identical? (key (first {:a 1})) (key (first {:a 2}))) "two maps' :a keys are one keyword"))
