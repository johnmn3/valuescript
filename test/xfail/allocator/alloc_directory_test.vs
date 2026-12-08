;; gaps: ALLOC-03 ALLOC-10 · constraints: L03/C7
;; vs-test-timeout: 300
(ns alloc-directory-test
  "ALLOC-03/ALLOC-10 — C7. Constraints: L03.

   C7: a current-page miss that another owned page of the class can serve walks
   no region: region walks happen only to adopt or claim, so
   region_walks <= pages_adopted + pages_claimed holds at every point of a run.
   VSv1: thread_alloc.js:140-154,198-220@bb18e8e35^ (_myPages[cls], _liveStart:
   the owned-page search is over the thread's own list)."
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

;; Allocate class-`cls` blocks until the page the first one landed on is exactly full; answer the offsets (all on that
;; one page). The capacity is read from the page: the first pages an id takes are adopted 64 KB sub-pages, so no test
;; may hard-code a block count per page.
;; (cons, not into/conj: a persistent vector grown by conj leaves a block of its own in classes 8-13 on every step --
;; MEASURED, eleven conjs leave blocks in classes 8, 9, 10, 11 (two) and 12 (three) -- so a vector built that way in
;; the middle of a fill would put blocks on the very page being filled exactly.)
(defn- fill-page [cls]
  (let [o (first (js/kr.alloc_blocks cls 1))
        p (js/kr.alloc_page_info o)]
    (cons o (js/kr.alloc_blocks cls (- (nth p 4) (nth p 5))))))

;; Class 11 (about 1,900 B a block, tens of blocks a page): three full pages are a few hundred blocks. The first
;; version took 50,000 class-4 blocks and grouped them by page; every row result and every group-by of that size is
;; a program value the compiled program never frees ("a compiled program frees only what an atom's write replaces"),
;; and the grouping alone ran the slab out of memory (the run trapped in oom_blk, MEASURED on the integrated builder).
(deftest owned-page-miss-walks-no-regions
  (testing "C7: serving a miss from another owned page walks no region"
    (isolate-class 11 30)
    (set-id 6)
    (warm)
    (let [a (fill-page 11)
          b (fill-page 11)
          c (fill-page 11)
          pages (distinct (map page-of (concat a b c)))
          freed (take 20 a)]
      (is (>= (count pages) 3) "at least three class-11 pages")
      (is (pos? (count freed)) "the first page holds blocks to free")
      (js/kr.free_blocks freed)
      (let [s0 (stats)
            new-offs (js/kr.alloc_blocks 11 (count freed))
            s1 (stats)]
        (is (= (set freed) (set new-offs))
            "the freed blocks are the next ones handed out")
        (is (= 0 (- (nth s1 8) (nth s0 8)))
            "region walks: 0"))
      (let [_ (js/kr.alloc_blocks 11 1)
            s3 (stats)]
        (is (<= (nth s3 8) (+ (nth s3 1) (nth s3 2)))
            "region_walks <= pages_claimed + pages_adopted")))))
