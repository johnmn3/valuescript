;; gaps: ALLOC-04 · constraints: L03/C12 L03/C13
(ns alloc-return-queue-test
  "ALLOC-04 — C12, C13. Constraints: L03.

   C12 (round 4, the operator's M9c ruling of 2026-10-12, about 4:55 PM ET — verbatim):
     \"How did VSv1 do it? Did not every page have its own allocator? For sure every
     thread has its own allocator.... I'm not understanding why there's an atomicity
     problem over smaller classes... I don't remember this problem existing. IDK, I'd
     think every page needs a full allocator because smaller class blobs still need
     to be globally addressable... And for network atoms in VSv1, we had network atoms
     with small blobs that were globally addressable by page and linear ids, so I would
     just expect you to make it work like VSv1.\"
        Every page of every class 0-14, at every page size, that an instance with an
        allocator id mints carries a return queue whose capacity is its block count;
        no class is ATOMIC-ONLY and there is no 16,384-entry ceiling. (Rounds 1-2
        asserted the opposite for classes 0-3: those eight assertions were the
        ATOMIC-ONLY mode's, a plan invention; VSv1 had no such mode.)
   C13: a foreign-free storm over every block of an OWNED-PLAIN page, followed
        by the owner's drain, leaves 0 live blocks and takes the fallback
        (refused push -> atomic clear) 0 times.
   VSv1: thread_alloc.js@bb18e8e35^ (alloc, free, _pushReturnQueue, _drainReturnQueue);
   test/kernel_return_queue_test.mjs:46-121@1b37d45e;
   thread_owned_correctness_test.js@1b37d45e T-8-8."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- stats [] (js/kr.alloc_thread_stats))
(defn- set-id [h] (js/kr.alloc_set_thread_id h))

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
    (js/kr.free_blocks (js/kr.alloc_blocks 3 n))))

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

;; Allocate class-`cls` blocks until the page the first one landed on is exactly full; answer the offsets (all on
;; that one page). The capacity is read from the page: a class's first page is a 64 KB sub-page and later pages
;; graduate (C33/C34), so no test may hard-code a block count per page. (cons, not into/conj: a persistent vector
;; grown by conj leaves blocks of its own in classes 8-13.)
(defn- fill-page [cls]
  (let [o (first (js/kr.alloc_blocks cls 1))
        p (js/kr.alloc_page_info o)]
    (cons o (js/kr.alloc_blocks cls (- (nth p 4) (nth p 5))))))

;; The mint itself, class by class: vs.core/rt-kstat-page-format is alloc_page_for_thread over one 1 MB region for an
;; owned id (the kernel's own layout, the function every minting path of an instance with an id calls). A first block
;; through js/kr.alloc_blocks is not a mint here: the program starts with adoptable pages in every class 3-14 (the
;; slab image's pre-layout pages, which have NO queue by L00's rule, and the orphan siblings of its own first
;; pages), and an instance adopts before it claims. The live path's page sizes are alloc_page_sizes_test's.
(deftest queue-capacity-covers-every-queued-class
  (testing "C12 (round 4): rq_cap = total_blocks and not NO-QUEUE, for every class 0-14"
    (doseq [c (range 0 15)]
      (let [pg (vs.core/rt-kstat-page-format c 7)
            p (js/kr.alloc_page_info pg)]
        (is (= pg (nth p 0)) (str "class " c ": the mint answered the page"))
        (is (= (nth p 4) (nth p 6)) (str "class " c ": rq_cap is exactly the block count"))
        (is (zero? (bit-and (nth p 9) 1)) (str "class " c ": the page has a queue (flags bit 0 clear)"))))))

(deftest full-page-foreign-storm-leaves-nothing-live-no-fallback
  (testing "C13: storm over a full page drains clean with 0 fallback clears"
    ;; classes 11 and 13 (a small-count and a large-block class): no observation row touches either (see warm),
    ;; their orphans drained first, so each page under test is one the owner minted, with a queue
    (isolate-class 11 30)
    (isolate-class 13 30)
    (set-id 1)
    (warm)
    (let [o4 (fill-page 11)
          o14 (fill-page 13)]
      (set-id 2)
      (warm)
      (let [f4 (js/kr.free_blocks o4)
            f14 (js/kr.free_blocks o14)]
        (is (= (count o4) f4))
        (is (= (count o14) f14))
        (set-id 1)
        (let [s0 (stats)]
          (js/kr.alloc_blocks 11 1)
          (js/kr.alloc_blocks 13 1)
          (let [s1 (stats)
                i4 (js/kr.alloc_page_info (first o4))
                i14 (js/kr.alloc_page_info (first o14))]
            (is (= 1 (nth i4 5)) "class-11 page: one live block")
            (is (= 1 (nth i14 5)) "class-13 page: one live block")
            (is (= 0 (- (nth s1 7) (nth s0 7))) "fallback clears: 0")))))))

;; C12 (round 4): a page of MORE than the old 16,384-entry ceiling. Allocate class `cls` until the page a block
;; lands on holds more than `ceiling` blocks (pages graduate 64 KB, 256 KB, 1 MB, C33/C34: each smaller page is
;; filled exactly so the next block lands on the next one), then fill THAT page exactly; answer the offsets of
;; every block of it. Class 2 (16-byte blocks: 4,000 / 16,000 / 65,000 to the three page sizes) is one no program
;; allocates, so the counts are exact and the first page is a mint.
(defn- big-page [cls ceiling]
  (loop [o (first (js/kr.alloc_blocks cls 1))]
    (let [p (js/kr.alloc_page_info o)
          total (nth p 4)
          fill (js/kr.alloc_blocks cls (- total (nth p 5)))]
      (if (> total ceiling)
        (cons o fill)
        (recur (first (js/kr.alloc_blocks cls 1)))))))

(deftest foreign-free-beyond-the-old-ceiling-loses-nothing
  (testing "C12 (round 4): a page of more than 16,384 blocks queues every foreign free and the owner drains all of them"
    (set-id 7)
    (warm)
    (let [offs (big-page 2 16384)
          n (count offs)]
      (is (> n 16384) "the page is past the old RQ_MAX_ENTRIES ceiling")
      (is (= n (nth (js/kr.alloc_page_info (first offs)) 4)) "the offsets are the whole page")
      (set-id 8)
      (warm)
      (let [s0 (stats)
            p0 (js/kr.alloc_page_info (first offs))
            freed (js/kr.free_blocks offs)
            s1 (stats)
            p1 (js/kr.alloc_page_info (first offs))]
        (is (= n freed) "every foreign free is accepted")
        (is (= n (- (nth p1 7) (nth p0 7))) "write rises by every block: none refused")
        (is (= n (nth p1 5)) "every bit is still set until the owner drains")
        (is (= n (- (nth s1 6) (nth s0 6))) "pushes: every free queued")
        (is (= 0 (- (nth s1 7) (nth s0 7))) "fallback clears: 0")
        (set-id 7)
        (let [s2 (stats)
              again (js/kr.alloc_blocks 2 1)
              s3 (stats)
              p2 (js/kr.alloc_page_info (first offs))]
          (is (= 1 (count again)))
          (is (= n (nth p2 7)) "count in")
          (is (= n (nth p2 8)) "count drained")
          (is (= n (- (nth s3 5) (nth s2 5))) "the owner's drained stat")
          (is (= 1 (nth p2 5)) "one live block: the one just handed out"))))))

(deftest a-duplicate-foreign-free-is-refused
  (testing "a second foreign free of a pending block answers 0 and is counted once"
    (isolate-class 11 30)
    (set-id 3)
    (warm)
    (let [o (first (js/kr.alloc_blocks 11 1))
          p0 (js/kr.alloc_page_info o)]
      (set-id 4)
      (warm)
      (is (= 1 (js/kr.free_blocks [o])))
      (is (= 0 (js/kr.free_blocks [o])) "the bit is already pending: a double free")
      (is (= 1 (- (nth (js/kr.alloc_page_info o) 7) (nth p0 7))) "counted once")
      (set-id 3)
      (let [n (first (js/kr.alloc_blocks 11 1))
            p2 (js/kr.alloc_page_info o)]
        (is (= o n) "the drain frees it exactly once: it is the next block handed out")
        (is (= (nth p2 7) (nth p2 8)))))))
