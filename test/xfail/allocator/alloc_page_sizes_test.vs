;; gaps: ALLOC-09 · constraints: L03/C33 L03/C34 L03/C35
;; vs-test-timeout: 300
(ns alloc-page-sizes-test
  "ALLOC-09 — C33, C34, C35. Constraints: L03.

   C33: a thread's first page in a bitmap class is a 64 KB sub-page whose
        region's remaining sub-pages are ORPHAN pages adoptable by others.
   C34: pages graduate 64 KB → 256 KB → 1 MB (then 1 MB).
   C35: every walk addresses sub-pages by their own headers.
   VSv1: thread_alloc.js:222-245,275-304@bb18e8e35^ (pages start small and
   grow); constants.js:21-32 (GRADUATED_PAGE_SIZES); page_pool.js:240-263
   (every page is its own PageEntry)."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- stats [] (js/kr.alloc_thread_stats))
(defn- set-id [h] (js/kr.alloc_set_thread_id h))
(defn- page-size-of [off] (nth (js/kr.alloc_page_info off) 3))
(defn- owner-0-pages [cls]
  (reduce + (map second (filter #(= 0 (first %)) (js/kr.alloc_owner_census cls)))))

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

(deftest first-page-of-a-class-is-a-64k-sub-page-with-adoptable-siblings
  (testing "C33: first page is 64 KB; 15 ORPHAN siblings in the region"
    ;; class 10 (1,600 B): drained of orphans first, so id 7's first block MINTS (an instance adopts before it
    ;; claims, and the program's own pages leave orphan siblings of every class). The count is a DELTA: the slab
    ;; image's pre-layout pages are owner 0 too.
    (isolate-class 10 30)
    (set-id 6)
    (let [z0 (owner-0-pages 10)
          o (first (js/kr.alloc_blocks 10 1))
          p (js/kr.alloc_page_info o)
          z1 (owner-0-pages 10)]
      (is (= 65536 (nth p 3)) "the first page is a 64 KB sub-page")
      (is (= 15 (- z1 z0)) "15 adoptable 64 KB sibling sub-pages"))))

(deftest pages-graduate-64k-256k-1m
  (testing "C34: the k-th page graduates 64 KB, 256 KB, 1 MB, 1 MB"
    ;; class 12 (3,200 B), orphans drained first: an id's directory counts every page it holds, so adopted
    ;; siblings would graduate it past the small sizes before it claimed a page of its own
    (isolate-class 12 30)
    (set-id 6)
    (let [_ (loop [n 0]
              (when (and (< n 500) (< (count (js/kr.alloc_my_pages 12)) 4))
                (js/kr.alloc_blocks 12 50)
                (recur (inc n))))
          sizes (mapv #(nth (js/kr.alloc_page_info %) 3)
                      (js/kr.alloc_my_pages 12))]
      (is (= [65536 262144 1048576 1048576] sizes)
          "graduated page sizes in claim order")
      ;; and every page the live path minted, at each of the three sizes, carries a return queue whose
      ;; capacity is its block count (C12, round 4)
      (let [infos (map js/kr.alloc_page_info (js/kr.alloc_my_pages 12))]
        (is (every? #(= (nth % 4) (nth % 6)) infos) "rq_cap is exactly the block count on every minted page")
        (is (every? #(zero? (bit-and (nth % 9) 1)) infos) "every minted page has a queue (flags bit 0 clear)")))))

(deftest sub-page-blocks-free-and-census-by-their-own-page
  (testing "C35: sub-pages are addressed by their own headers"
    ;; class 11, orphans drained first, so aid 9's first block claims a region
    (isolate-class 11 30)
    (set-id 8) ;; aid 9
    (let [a0 (js/kr.alloc_class_audit)]
      ;; one class-11 block: claims a region, 16 x 64 KB sub-pages; sub-page 0 owned by 9, sub-pages 1-15 ORPHAN
      (let [o0 (first (js/kr.alloc_blocks 11 1))
            region (nth (js/kr.alloc_page_info o0) 0)
            sib6 (+ region (* 6 65536))]
        (set-id 9) ;; aid 10: adopt orphans until sub-page 6 is mine
        (let [_ (loop [n 0]
                  (when (and (< n 2000) (not (some #(= sib6 %) (js/kr.alloc_my_pages 11))))
                    (js/kr.alloc_blocks 11 1)
                    (recur (inc n))))
              o (first (js/kr.alloc_blocks 11 1))
              p6 (js/kr.alloc_page_info o)
              u (nth p6 5)]
          (is (= sib6 (nth p6 0)) "the block is on sub-page 6")
          ;; free it: exactly sub-page 6's bit clears
          (let [sib5 (+ region (* 5 65536))
                u5 (nth (js/kr.alloc_page_info (+ sib5 64)) 5)
                _ (js/kr.free_blocks [o])
                p6b (js/kr.alloc_page_info o)]
            (is (= (- u 1) (nth p6b 5)) "sub-page 6 used -1")
            (is (= u5 (nth (js/kr.alloc_page_info (+ sib5 64)) 5))
                "sub-page 5's used is unchanged — exactly sub-page 6's bit cleared")
            ;; adopt the rest (sub-pages 7-15) and count the delta: 16 pages
            (let [_ (dotimes [_ 9] (js/kr.alloc_blocks 11 1))
                  a1 (js/kr.alloc_class_audit)]
              (is (= 16 (- (nth a1 (+ 16 11)) (nth a0 (+ 16 11))))
                  "the audit counts each sub-page as a page"))))))))
