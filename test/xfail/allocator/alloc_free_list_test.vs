;; gaps: ALLOC-10 · constraints: L03/C24 L03/C25 L03/C26
;; vs-test-timeout: 300
(ns alloc-free-list-test
  "ALLOC-10 — C24, C25, C26. Constraints: L03.

   C24: an own free of a block on a NON-current owned page is followed by an
        allocation of that class returning that block, with no region walk.
   C25: drained foreign frees join the free list: after a drain of N entries,
        the next N allocations return exactly those N offsets.
   C26: releasing my pages drops my free lists and frees their blocks.
   VSv1: thread_alloc.js:186-196,328-335@bb18e8e35^ (free-list pop first; own
   free pushes); :462-493 (if (cleared) freeList.push(...)); :570-572."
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

(deftest own-free-then-alloc-returns-the-block-without-a-walk
  (testing "C24: free on a non-current page -> next alloc returns it, no walk"
    ;; class 13 (untouched by the observation rows, see warm), orphans drained first
    (isolate-class 13 30)
    (set-id 6)
    (warm)
    (let [a-offs (fill-page 13)
          page-a (page-of (first a-offs))
          b-off (first (js/kr.alloc_blocks 13 1))
          page-b (page-of b-off)
          a-off (first a-offs)]
      (is (not= page-a page-b))
      (js/kr.free_blocks [a-off])
      (let [s0 (stats)
            n (first (js/kr.alloc_blocks 13 1))
            s1 (stats)]
        (is (= a-off n) "the freed block is the next one handed out")
        (is (= 0 (- (nth s1 8) (nth s0 8))) "region walks: 0")))))

(deftest drained-frees-are-the-next-allocations
  (testing "C25: N drained entries -> the next N allocs return exactly those offsets"
    ;; two pages, both filled exactly (class 11, orphans drained first), so the next allocation is a miss and
    ;; drains every owned page
    (isolate-class 11 30)
    (set-id 1)
    (warm)
    (let [a-offs (fill-page 11)
          b-offs (fill-page 11)
          offs (concat a-offs b-offs)
          pages (distinct (map page-of offs))
          from-each (mapcat (fn [pg] (take 10 (filter #(= pg (page-of %)) offs))) pages)]
      (is (= 2 (count pages)))
      (set-id 2)
      (js/kr.free_blocks from-each)
      (set-id 1)
      (let [s0 (stats)
            new-offs (js/kr.alloc_blocks 11 (count from-each))
            s1 (stats)]
        (is (= (set from-each) (set new-offs)) "the drained blocks are next")
        (is (= 0 (- (nth s1 8) (nth s0 8))) "region walks: 0")))))

(deftest release-drops-the-free-lists
  (testing "C26: release drops the free lists and frees their blocks"
    ;; a fresh id (aid 5) and class 13: the page the instance releases is the only class-13 page it owns, and
    ;; no observation row touches the class
    (isolate-class 13 30)
    (set-id 4)
    (warm)
    (let [offs (js/kr.alloc_blocks 13 20)]
      (js/kr.free_blocks (take 5 offs))
      (let [b0 (nth (js/kr.alloc_class_audit) 14)
            _ (js/kr.alloc_release_pages)
            b1 (nth (js/kr.alloc_class_audit) 14)]
        (is (>= (- b0 b1) 2)
            "the class-14 blocks holding my class-13 directory and free list were released"))
      (is (= 0 (count (js/kr.alloc_my_pages 13))) "my pages dropped")
      (let [o (first (js/kr.alloc_blocks 13 1))]
        (is (= 5 (nth (js/kr.alloc_page_info o) 1))
            "the new block is on an adopted page owned by allocator id 5 (host id 4)")))))
