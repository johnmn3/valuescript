;; gaps: ALLOC-11 · constraints: L03/C27 L03/C28 L03/C29
;; vs-test-timeout: 300
(ns alloc-stats-test
  "ALLOC-11 — C27, C28, C29. Constraints: L03.

   C27: (js/kr.alloc_thread_stats) answers the 12 live per-instance counters.
   C28: start-alloc-tracking arms per-class alloc/free counters;
        stop-alloc-tracking answers them and disarms.
   C29: the kernel alloc-trace ring has a program reader.
   VSv1: thread_alloc.js:113-121,624-636@bb18e8e35^ (getStats);
   vs/src/vs/eve/alloc.js:53-80@bb18e8e35^ (enableAllocTracking etc.);
   runtime.js:110-130@bb18e8e35^ (the host-drained W7DBG ring)."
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

(deftest thread-stats-row-moves-with-the-operations
  (testing "C27: the 12 counters move with their operations"
    ;; classes 13 and 11, the two no observation row touches (see warm), their orphans drained first: the
    ;; program's own pages leave orphan siblings (a first page is a 64 KB sub-page, its region's other 15 are
    ;; adoptable) and an instance adopts before it claims
    (isolate-class 13 30)
    (isolate-class 11 30)
    (set-id 6)
    (is (= 12 (count (stats))) "twelve counters")
    (warm)
    (let [s0 (stats)]
      (js/kr.alloc_blocks 13 1)
      (let [s1 (stats)]
        ;; the warm claimed the observer's pages in every class it touches, so the class-13 block is the
        ;; window's only claim (plan C27: "after claiming a fresh region index 1 is +1")
        (is (= 1 (- (nth s1 1) (nth s0 1))) "pages-claimed +1 (C27)")))
    (set-id 1)
    (warm)
    (let [offs (js/kr.alloc_blocks 11 25)]
      (set-id 2)
      (warm)
      (let [s0 (stats)]
        (js/kr.free_blocks offs)
        (let [s1 (stats)]
          (is (= 25 (- (nth s1 6) (nth s0 6))) "foreign-pushes +25"))
        ;; the drain window: s0 is read under the foreign id so the owner's observation receipts
        ;; cannot drain class 11 before the measured allocation does
        (set-id 1)
        (js/kr.alloc_blocks 11 1)
        (let [s1 (stats)]
          (is (= 1 (- (nth s1 4) (nth s0 4))) "rq-drains +1")
          (is (= 25 (- (nth s1 5) (nth s0 5))) "rq-drained +25"))))
    (let [s0 (stats)
          n (js/kr.alloc_release_pages)
          s1 (stats)]
      (is (= n (- (nth s1 3) (nth s0 3))) "pages-released += the release count"))))

(deftest tracking-counts-allocs-and-frees-per-class
  (testing "C28: start/stop-alloc-tracking counts allocs and frees per class"
    (set-id 6)
    (is (nil? (start-alloc-tracking)) "start answers nil")
    (js/kr.alloc_blocks 4 1000)
    (js/kr.free_blocks (js/kr.alloc_blocks 4 400))
    (let [st (stop-alloc-tracking)]
      (is (= 16 (count st)) "16 rows")
      (is (>= (:allocs (nth st 4)) 1000) "class-4 allocs >= 1000")
      (is (>= (:frees (nth st 4)) 400) "class-4 frees >= 400")
      (is (every? #(= (:leaked %) (- (:allocs %) (:frees %))) st) "leaked = allocs - frees")
      (let [st2 (stop-alloc-tracking)]
        (is (every? #(= 0 (:allocs %)) st2) "second stop: all-zero (disarmed)")))))

(deftest trace-ring-has-a-program-reader
  (testing "C29: the alloc-trace ring is readable from a program"
    (set-id 6)
    (js/kr.alloc_trace_on)
    (let [offs (js/kr.alloc_blocks 4 50)]
      ;; trace-off BEFORE any read: the observation program allocates too (the row's receipt, its result
      ;; vectors) and while the ring is on those allocations are records as well, so a count taken before
      ;; the off would still move while the reader builds its result
      (js/kr.alloc_trace_off)
      (let [tr (js/kr.alloc_trace)
            mine (set (map first (filter #(and (= 1 (nth % 2)) (= 64 (nth % 1))) tr)))
            n0 (count tr)]
        (is (every? mine offs) "each of the 50 allocations is in the ring (the ring also holds the observer's own)")
        (js/kr.alloc_blocks 4 50)
        (let [tr2 (js/kr.alloc_trace)]
          (is (= n0 (count tr2)) "the ring is unchanged after trace-off"))))))
