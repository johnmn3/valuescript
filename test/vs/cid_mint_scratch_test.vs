(ns cid-mint-scratch-test
  (:require [clojure.test :refer [deftest is testing]]))

;; L02 C2. Minting a page CID never writes outside the CID's own 16 bytes in the page header.
;; Regression: next_page_cid hashed into a 41-byte seed scratch at 632..672 (PAGE_CID_SEED_OFF) and a 32-byte
;; digest scratch at 673..704 (PAGE_CID_DIGEST_OFF), clobbering IR_INTERN_ROOT (640), the intern HAMT root
;; (ir.vs:2412-2500; port-gap-analysis recheck_eve-tiers-persistence-network: "the IR_INTERN_ROOT clobber is
;; MANIFEST on the real kernel-eval path"). VSv1 (src/vs/eve/blockaddr.js, 1b37d45e): the CID mint touches only the
;; page header's own bytes.
;;
;; The old mint copied the host-provisioned salt (592..623) into the seed, so seed[8..12] = salt[8..12] landed on
;; cell 640. Under `vs test` no host provisions a salt, and a zero salt writes zeros over a root that is zero in a
;; plain program: a read before and after would pass vacuously on the unfixed kernel. So the test provisions a
;; non-zero salt itself and plants a sentinel in the cell AFTER a warm-up that has already minted pages, then
;; mints more: any write over 640 changes the sentinel. Only the mmap/i32 and mmap/i32! primitives are used (they
;; read and write the program's linear memory at an absolute address; the wasm-memory-* family trips on the
;; committed builder), so the test runs on the committed builder as on a rebuilt one.
;;
;; MEASURED (2026-10-12): on the committed builder this file PASSES for want of a defect to see: a program
;; compiled by it carries no seed-scratch mint (`wasm-objdump -d` of the compiled test: no i32.const 628, 632 or
;; 673 anywhere), the unfixed mint lives in the committed kernel.wasm and in any template baked from it. The
;; defect is observable on the kernel-direct leg: kernel.wasm instantiated over a shared memory, a non-zero salt
;; written at 592, alloc_block(3) until the region counter moves, a sentinel planted at 640 after the first mint,
;; six more page mints: the unfixed kernel leaves 640 = 0x5e575049 (salt[8..12]; FAIL), the rebuilt one leaves
;; 0x2e4910e1 (PASS). This file is the program-level guard for a gen-1 whose template carries the mint
;; (VALUESCRIPT_PATH=<scratch>/gen1.wasm vs test cid_mint); it moves to vs/test/vs/ when that run reads PASS.

(def salt-cell 592)                 ;; PAGE_CID_SALT_OFF (header-map.vs), 32 bytes
(def intern-root-cell 640)          ;; IR_INTERN_ROOT
(def sentinel 776540385)            ;; 0x2E4910E1, below 2^31

(defn- provision-salt! []
  (dotimes [i 8]
    (mmap/i32! (+ salt-cell (* 4 i)) (+ 287454020 (* i 16843009)))))   ;; 0x11223344 + i * 0x01010101

;; ~1.4 KB of slab per element on the committed builder (MEASURED: one (vec (range 100000)) grows the memory by
;; 2,240 64-KiB pages = 140 MB), and nothing is collected: 20 vecs of 1,000 elements grow the memory by 256 64-KiB pages (16 one-MB regions, MEASURED), enough
;; for dozens of page mints, and stay far under the test run's memory ceiling (64 x 100,000 elements, the first
;; draft, is ~9 GB and traps).
(defn- mint-pages []
  (dotimes [_ 20]
    (vec (range 1000))))

(deftest page-mint-leaves-intern-root
  (testing "minting pages (20 x 1,000-element vecs) after a non-zero salt is provisioned leaves cell 640 alone"
    (provision-salt!)
    (mint-pages)                                        ;; warm-up: pages minted before the sentinel exists
    (let [orig (mmap/i32 intern-root-cell)]
      (mmap/i32! intern-root-cell sentinel)
      (mint-pages)
      (let [after (mmap/i32 intern-root-cell)]
        (mmap/i32! intern-root-cell orig)  ;; restore whatever the run itself had there
        (is (= sentinel after))))))
