;; gaps: ALLOC-05 · constraints: L03/C15 L03/C16 L03/C17 L03/C18
;; vs-test-timeout: 300
(ns alloc-orphan-test
  "ALLOC-05 — C15, C16, C17, C18. Constraints: L03.

   C15: alloc_release_thread_pages drains and releases every page of my id.
   C16: an instance with no free owned page adopts an ORPHAN page before
        claiming a region.
   C17: frees queued on an ORPHAN page are reclaimed by its adopter at
        adoption; a pre-layout image page (queue header invalid) is NO-QUEUE.
   C18: no thread sets a bitmap bit on a page it does not own; frees on an
        ORPHAN page queue; claims on an ORPHAN happen only after adoption.
   VSv1: thread_alloc.js:553-573,247-273,580-620,166-305@bb18e8e35^.

   NOTE on C15 vs the sub-plan's (= 3 n): the instance also owns its class-14
   directory block (and temp-block pages), so the count is >= the pages of the
   class. The pinned contract — every known page drained and orphaned — is
   unchanged.

   IDS: the test row js/kr.alloc_set_thread_id models a host: host id h
   publishes allocator id h+1 (L02's contract; the kernel setter stores its
   argument verbatim). So (set-id 1) is allocator id 2 and (set-id 2) is
   allocator id 3.

   ISOLATION: the deftests of one file share one program (one kernel
   instance), and an earlier test's released pages stay adoptable. Each
   deftest therefore drains its class's orphans first (isolate-class: a scratch
   id adopts every orphan with room), and takes class 11 or 13 -- the two
   classes no observation row, builder or result vector allocates in (see
   the footprint note below) -- alternating, so the page a test adopts is the
   page it released and the rows' receipts cannot adopt it first."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- stats [] (js/kr.alloc_thread_stats))
(defn- set-id [h] (js/kr.alloc_set_thread_id h))
(defn- page-of [off] (nth (js/kr.alloc_page_info off) 0))
(defn- owner-of [off] (nth (js/kr.alloc_page_info off) 1))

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

;; (cons, not into/conj: a persistent vector grown by conj leaves blocks of its own in classes 8-13.)
(defn- fill-page [cls]
  (let [o (first (js/kr.alloc_blocks cls 1))
        p (js/kr.alloc_page_info o)]
    (cons o (js/kr.alloc_blocks cls (- (nth p 4) (nth p 5))))))

(deftest release-drains-and-orphans-every-owned-page
  (testing "C15: release drains, zeroes owners, drops my pages"
    (isolate-class 13 30)
    (set-id 1)
    (warm)
    (let [offs (js/kr.alloc_blocks 13 300)
          pages (distinct (map page-of offs))]
      (is (>= (count pages) 3) "300 class-13 blocks span graduated 64K/256K/1M pages")
      (set-id 2)
      (let [p1 (first pages)
            on-p1 (filter #(= p1 (page-of %)) offs)]
        (js/kr.free_blocks (take 5 on-p1))
        (set-id 1)
        (let [n (js/kr.alloc_release_pages)]
          (is (>= n (count pages)) "at least the class-13 pages released")
          (is (every? #(= 0 (owner-of %)) pages) "every page owner -> 0")
          (let [p1i (js/kr.alloc_page_info (first on-p1))]
            (is (= (nth p1i 7) (nth p1i 8)) "page 1 drained"))
          (is (= 0 (count (js/kr.alloc_my_pages 13))) "my pages dropped"))))))

(deftest adopt-before-claim-keeps-the-region-count
  (testing "C16: adoption precedes claim; the region count is unchanged"
    (isolate-class 11 30)
    (set-id 3)
    (warm)
    ;; 10 blocks: the 64 KB first page (30 blocks) keeps free blocks to adopt
    (js/kr.alloc_blocks 11 10)
    (let [n (js/kr.alloc_release_pages)]
      (is (pos? n))
      ;; the adopter warms FIRST (it adopts the orphan pages the first id's warm left in the classes the
      ;; observer touches, or claims its own where those do not suffice), then r0 is read: the window is
      ;; the class-11 allocation alone, a class no observation row touches, so the only orphan class-11
      ;; page with room is the one the first id released and its first block must adopt it (plan C16:
      ;; "the region count is unchanged"; B11 was exactly a nodir state page minting a region here).
      (set-id 4)
      (warm)
      (let [r0 (js/kr.region_ctr)
            s0 (stats)
            o (first (js/kr.alloc_blocks 11 1))
            s1 (stats)]
        (is (= r0 (js/kr.region_ctr)) "no fresh region — the orphan was adopted (C16)")
        (is (= 5 (owner-of o)) "the adopter owns the page (host id 4 -> allocator id 5)")
        (is (= 1 (- (nth s1 2) (nth s0 2))) "pages adopted +1 (C16)")))))

(deftest adopter-drains-the-orphan-queue-before-its-first-claim
  (testing "C17: the adopter reclaims the orphan's queued frees at adoption"
    (isolate-class 13 30)
    (set-id 5)
    (warm)
    (let [offs (fill-page 13)]
      (set-id 6)
      (warm)
      (let [freed (take (quot (count offs) 2) offs)]
        (js/kr.free_blocks freed)
        (set-id 5)
        (js/kr.alloc_release_pages)
        (set-id 6)
        (let [s0 (stats)
              new-offs (js/kr.alloc_blocks 13 (count freed))
              s1 (stats)]
          (is (= (set freed) (set new-offs)) "the queued frees are the first blocks handed out")
          (is (= 1 (- (nth s1 2) (nth s0 2))) "pages adopted +1 (C17)")))))
  (testing "C17: the slab image's first page is NO-QUEUE (L00's legacy rule) with rq_cap 0"
    (let [p (js/kr.alloc_page_info 65536)]
      (is (pos? (bit-and (nth p 9) 1)) "NO-QUEUE flag set on the image page")
      (is (= 0 (nth p 6)) "rq_cap 0 — nothing is drained from it"))))

(deftest a-free-on-an-orphan-page-queues-never-clears
  (testing "C18: frees on ORPHAN pages queue; claims adopt first"
    (isolate-class 11 30)
    (set-id 7)
    (warm)
    (let [o (first (js/kr.alloc_blocks 11 10))
          p0 (js/kr.alloc_page_info o)]
      (js/kr.alloc_release_pages)
      (set-id 8)
      (warm)
      (let [p0w (nth p0 7)
            p0u (nth p0 5)]
        (js/kr.free_blocks [o])
        (let [p1 (js/kr.alloc_page_info o)]
          (is (= (+ 1 p0w) (nth p1 7)) "the free was queued (rq_write +1)")
          (is (= p0u (nth p1 5)) "the bit is still set — no clear on an ORPHAN"))
        (let [o2 (first (js/kr.alloc_blocks 11 1))]
          (is (= 9 (owner-of o2)) "adopted first (host id 8 -> allocator id 9)")
          (is (= o o2) "the drained block is the one handed out"))))))

;; M-R2-3 (round 4, the round-2 audit's ADOPT-FULL): adoption takes an orphan with room, never a full one. Class 13,
;; orphans drained first: id 2 fills a first page exactly, takes one block on a second, releases; id 3's first block must
;; not be on the full first page, no region is claimed, and the adopted stat rises by one.
(deftest adopt-skips-a-full-orphan-for-one-with-room
  (testing "M-R2-3: a full orphan is skipped; an orphan with room is adopted; the region counter does not move"
    (isolate-class 13 30)
    (set-id 9)
    (warm)
    (let [o1 (first (js/kr.alloc_blocks 13 1))
          p1 (js/kr.alloc_page_info o1)
          _ (js/kr.alloc_blocks 13 (- (nth p1 4) (nth p1 5)))
          o2 (first (js/kr.alloc_blocks 13 1))
          pg1 (nth p1 0)
          pg2 (page-of o2)]
      (is (not= pg1 pg2) "the second block is on a second page: the first is full")
      (js/kr.alloc_release_pages)
      (set-id 10)
      (warm)
      (let [r0 (js/kr.region_ctr)
            s0 (stats)
            b (first (js/kr.alloc_blocks 13 1))
            s1 (stats)]
        (is (not= pg1 (page-of b)) "the full first page is skipped")
        (is (= r0 (js/kr.region_ctr)) "no region claimed: an orphan with room existed")
        (is (= 1 (- (nth s1 2) (nth s0 2))) "adopted +1")
        (is (= 11 (owner-of b)) "the adopter owns it")))))

;; The round-3 audit's orphan corner (fixed in round 5): a page filled EXACTLY by its last claim is never probed again, so its
;; next-fit cursor never reads FULL; adoption believed the cursor, adopted the full page, failed the claim and minted a region while
;; sibling orphans had room. The contract: an orphan with no free block and nothing pending is skipped, whatever its cursor says.
;; (Class 11, orphans drained first.)
(deftest adopt-skips-a-page-filled-exactly-and-never-probed
  (testing "round-3 audit corner: an exactly-full orphan whose cursor was never probed is skipped, no region is claimed"
    (isolate-class 11 30)
    (set-id 11)
    (warm)
    (let [offs (fill-page 11)
          pg (page-of (first offs))
          p (js/kr.alloc_page_info (first offs))]
      (is (= (nth p 4) (nth p 5)) "the page is filled exactly: every block of it is allocated")
      (js/kr.alloc_release_pages)
      (set-id 12)
      (warm)
      (let [r0 (js/kr.region_ctr)
            b (first (js/kr.alloc_blocks 11 1))]
        (is (not= pg (page-of b)) "the exactly-full orphan is skipped")
        (is (= r0 (js/kr.region_ctr)) "no region claimed: an orphan with room existed")
        (is (= 13 (owner-of b)) "the adopter owns the page it took (host id 12 -> allocator id 13)")))))
