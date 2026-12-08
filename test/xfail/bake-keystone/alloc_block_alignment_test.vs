;; gaps: L00-K0 · constraints: L00 the fixed-point failure's producer
(ns alloc-block-alignment-test
  (:require [clojure.test :refer [deftest is testing]]))

;; L00 bake-keystone, the fixed-point failure's producer.
;;
;; THE CONTRACT. Every block alloc_block hands out is 16-byte aligned, in every size class: the string leaf's CID word and
;; length are read as 8-byte words, and the link (boot.vs lk_leafp) takes a constant as a string leaf only when `v & 7`
;; is 0 — a literal at 4 mod 8 is emitted as the compile's raw heap address, which no two generations agree on.
;;
;; THE DEFECT (MEASURED kernel-direct, alloc_block twice per class, on the L00 tip and the design tip kernel.wasm): the
;; proportional return queue's region is 16 + 4 * entries bytes (page_rq_bytes), data_off = 64 + bitmap (16-multiple) +
;; that, and every block sits at data_off + i * block_size, so an odd entry count put classes 6, 8 and 9 (block sizes 288,
;; 832, 1088) at 4 mod 8 — a string literal of 110..256, 600 or 1000 bytes got a 4-mod-8 address — and classes 4 and 12
;; at 8 mod 16. The kernel at fc45a5aa3 (the committed builder's) is 16-aligned in all 15 classes.
;;
;; The page a class mints is read back through the same receipt the legacy-page tests use (rt-kstat-page-format: a page in
;; the kernel's own layout; the data-off cell is where its first block is).

(defn- data-off-of [class]
  (let [pg (vs.core/rt-kstat-page-format class 0)
        s (vs.core/rt-kstat-page-hdr pg)
        off (vs.core/rt-kstat-at s 4)]
    (vs.core/rt-kstat-free s)
    off))

(deftest every-class-first-block-is-16-aligned
  (doseq [class (range 15)]
    (testing (str "class " class)
      (is (zero? (mod (data-off-of class) 16))
          "data_off is a multiple of 16, so every block of the page is aligned to its size's multiple of 16"))))

;; classes 6, 8, 9 are the 288-, 832- and 1088-byte classes a string literal of 110..256, 600 and 1000 bytes lives in
(deftest a-block-of-the-string-leaf-classes-is-16-aligned
  (doseq [class [6 8 9]]
    (is (zero? (mod (vs.core/rt-kstat-alloc-as class 2) 16)) (str "class " class))))
