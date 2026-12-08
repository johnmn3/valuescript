;; gaps: ALLOC-04 · constraints: L03/C9 L03/C10 L03/C11
;; vs-test-timeout: 300
(ns alloc-foreign-free-test
  "ALLOC-04 — C9, C10, C11. Constraints: L03.

   C9: a free of a block on another id's OWNED-PLAIN page pushes the offset onto
       that page's queue (write cursor +1) and leaves the bitmap bit set.
   C10: the owner's next allocation of the class drains the page's queue FIFO;
        the drained blocks are the next blocks handed out.
   C11: queued frees on the owner's NON-current pages are reclaimed before the
        owner claims a fresh region for that class.
   VSv1: thread_alloc.js:339-344,429-449@bb18e8e35^ (_pushReturnQueue);
   :180-185,462-493 (drain at the top of alloc into the free list).

   NOTE on C11 vs the sub-plan: the plan's '100 on page B' leaves B's fast path
   able to serve the re-allocation. Filling B makes the miss (and the pre-claim
   drain) deterministic; the pinned contract — no fresh region — is unchanged.
   Pages are filled by reading their capacity from alloc_page_info (a class's
   first page is a 64 KB sub-page, the next 256 KB: C33/C34), never by a
   hard-coded block count.

   IDS: js/kr.alloc_set_thread_id models a host: host id h publishes allocator
   id h+1 (L02's contract: the kernel setter stores its argument verbatim)."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- stats [] (js/kr.alloc_thread_stats))
(defn- set-id [h] (js/kr.alloc_set_thread_id h))
(defn- page-of [off] (nth (js/kr.alloc_page_info off) 0))

;; THE OBSERVER'S FOOTPRINT. The observation rows are programs: each takes a receipt block in a size class of its own
;; (stats / page_info / blocks: class 4, the owner census: 9, the class audit: 6, my-pages: 14), builds its result
;; vector through a builder (classes 4-8 and the vector's own nodes), and an id's first call of each claims -- or
;; adopts -- a page in each of those classes. MEASURED (the owner census of a fresh id after one call of every row):
;; classes 3-10, 12 and 14 all hold observer pages; classes 11 and 13 are never touched. So a test that reads exact
;; counts of a class (a page filled exactly, one live block, a free-list reuse) takes class 11 or 13, and `warm` runs
;; every row once under the current id so a measured window sees none of the observer's own claims, adoptions or
;; region walks (the counters are global across classes).
;; The `alloc_blocks` receipt is a block of (n + 1) x 4 bytes, so a call of n between about 500 and 530 takes a class-11
;; block and one between about 800 and 1,050 a class-13 block: `warm` and the tests keep their n out of those bands.
(defn- warm []
  (stats)
  (js/kr.alloc_page_info 65536)
  (js/kr.alloc_owner_census 3)
  (js/kr.alloc_my_pages 3)
  (js/kr.alloc_class_audit)
  (js/kr.region_ctr)
  (doseq [n [1 10 25 40 100]]
    (js/kr.free_blocks (js/kr.alloc_blocks 3 n)))
  ;; a class's first block under an id takes a directory block (and later a free-list block), both class 14: put a
  ;; few class-14 blocks on the free list, so the first block of a measured class finds its state blocks there and
  ;; does not claim or adopt a class-14 page inside the window
  (js/kr.free_blocks (js/kr.alloc_blocks 14 4)))

;; Class `cls` free of adoptable orphans. An instance with an id adopts an owner-0 page with free blocks BEFORE it
;; mints (design 4.3 step 6), and the program under test starts with such pages: the slab image's pre-layout pages
;; (NO-QUEUE: an adopter's claims and frees on them are atomic, a foreign free never queues), the orphan siblings of
;; every first 64 KB page its own instance minted, and the pages an id-less instance minted. A test of the owned,
;; queued path must leave none for its instance to find: a scratch id allocates until it has to MINT a 1 MB page,
;; which it does only when no orphan with room is left (adopt-before-mint) and which has no orphan siblings (its
;; directory already holds the pages it adopted); a mint is told from an adoption by the directory growing by more
;; pages than the batch adopted. Bounded: a class the scratch id cannot drain in 4,000 batches
;; leaves the measured assertions to fail, never the run to hang.
(defn- isolate-class [cls scratch-h]
  (set-id scratch-h)
  (loop [n 0]
    (when (< n 4000)
      (let [d0 (count (js/kr.alloc_my_pages cls))
            s0 (stats)
            o (last (js/kr.alloc_blocks cls 50))
            s1 (stats)
            d1 (count (js/kr.alloc_my_pages cls))]
        ;; a MINT of this class happened in the batch iff the directory gained more pages than the
        ;; batch adopted (an adoption adds a page too), and a 1 MB mint has no orphan siblings
        (when-not (and (> (- d1 d0) (- (nth s1 2) (nth s0 2)))
                       (= 1048576 (nth (js/kr.alloc_page_info o) 3)))
          (recur (inc n)))))))

;; (cons, not into/conj: a persistent vector grown by conj leaves a block of its own in classes 8-13 on every step --
;; MEASURED, eleven conjs leave blocks in classes 8, 9, 10, 11 (two) and 12 (three) -- so a vector built that way in
;; the middle of a fill would put blocks on the very page being filled exactly.)
(defn- fill-page [cls]
  (let [o (first (js/kr.alloc_blocks cls 1))
        p (js/kr.alloc_page_info o)]
    (cons o (js/kr.alloc_blocks cls (- (nth p 4) (nth p 5))))))

(deftest foreign-free-queues-and-leaves-the-bit-set
  (testing "C9: foreign free queues; the bit stays set until the owner drains"
    ;; class 13 (about 4,200 B, 15 blocks to a 64 KB page): untouched by the observation rows (see warm), its
    ;; orphans drained first so the owner's page is one it minted, with a queue
    (isolate-class 13 30)
    (set-id 1)
    (warm)
    (let [offs (js/kr.alloc_blocks 13 10)
          p0 (js/kr.alloc_page_info (first offs))]
      (set-id 2)
      (warm)
      (let [freed (js/kr.free_blocks offs)
            p1 (js/kr.alloc_page_info (first offs))]
        (is (= 10 freed))
        (is (= (+ 10 (nth p0 7)) (nth p1 7)) "rq_write +10")
        (is (= (nth p0 5) (nth p1 5)) "used unchanged — the bit is still set")))))

(deftest owner-drain-reuses-the-drained-blocks
  (testing "C10: the owner's next alloc drains FIFO and hands out the drained blocks"
    (set-id 1)
    (let [offs (js/kr.alloc_blocks 13 10)]
      (set-id 2)
      (js/kr.free_blocks offs)
      ;; s0 is read under the foreign id, so the window is exactly the owner's next allocation
      (let [s0 (stats)]
        (set-id 1)
        (let [new-offs (js/kr.alloc_blocks 13 10)
              s1 (stats)
              p2 (js/kr.alloc_page_info (first offs))]
          (is (= (set offs) (set new-offs)) "the drained blocks are handed out")
          (is (= (nth p2 7) (nth p2 8)) "rq_read == rq_write after the drain")
          (is (= 10 (- (nth s1 5) (nth s0 5))) "rq_drained +10"))))))

(deftest queued-frees-on-non-current-pages-reclaimed-before-a-fresh-region
  (testing "C11: a current-page miss drains non-current owned pages before claiming"
    ;; class 11, orphans drained first: page A (a 64 KB sub-page) filled exactly, then page B filled exactly,
    ;; so the current page is full and the next allocation is a miss
    (isolate-class 11 30)
    (set-id 3)
    (warm)
    (let [a-offs (fill-page 11)
          page-a (page-of (first a-offs))
          b-offs (fill-page 11)
          page-b (page-of (first b-offs))]
      (is (not= page-a page-b) "two pages")
      (is (every? #(= page-a (page-of %)) a-offs) "A is exactly one full page")
      (set-id 2)
      (let [freed (js/kr.free_blocks a-offs)]
        (is (= (count a-offs) freed))
        (set-id 3)
        (let [r0 (js/kr.region_ctr)
              new-offs (js/kr.alloc_blocks 11 (count a-offs))
              r1 (js/kr.region_ctr)]
          (is (= r0 r1) "no fresh region claimed")
          (is (= (set a-offs) (set new-offs)) "the reclaimed blocks are A's"))))))
