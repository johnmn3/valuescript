;; gaps: ALLOC-06 ALLOC-07 · constraints: L03/C20 L03/C21 L03/C22 L03/C23
;; vs-test-timeout: 600
(ns alloc-class15-test
  "ALLOC-06/ALLOC-07 — C20, C21, C22, C23. Constraints: L03.

   C20: a class-15 allocation that does not fit the current coalescing page is
        served from any claimed class-15 page holding a FREE extent of at least
        the requested size, before a region is claimed.
   C21: a class-15 free on an earlier page re-arms reuse of that page.
   C22: a set-id instance allocates class-15 blocks from its own current
        coalescing page without acquiring HSC_LOCK; the lock serializes only
        the shared owner-0 protocol.
   C23: a foreign free of a class-15 block on an OWNED page is queued and
        merged by the owner's drain; the audit stays consistent.
   VSv1: thread_alloc.js:349-403@bb18e8e35^ (_allocOverflow per-thread pages,
   no global lock); :487-491 (overflow cursor reset); :339-344 (class-15
   foreign frees queue)."
  (:require [clojure.test :refer [deftest is testing]]))

(def blob-size 12000)
;; One class-15 block of `bytes` bytes: js/kr.alloc_big is alloc_sized, a program's own allocation of that size. A
;; program's large string is not one block (MEASURED on the integrated builder: `(apply str (repeat 12000 "x"))`
;; takes seven blocks and ~184 KB, `(str s 5)` eight and ~196 KB, and a compiled program frees none of them), so the
;; first version of these tests, which built blobs with str, asked for 70 reuses of a 1 MB freed extent while each
;; blob took ~190 KB of its own temporaries: every page count, every "lands on page 1" and every lock count was the
;; temporaries'. Blocks are freed with free_blocks (free_block_off's class-15 arm), the same free a retire makes.
(defn- big [bytes] (js/kr.alloc_big bytes))
(defn- release [off] (js/kr.free_blocks [off]))
(defn- stats [] (js/kr.alloc_thread_stats))
(defn- set-id [h] (js/kr.alloc_set_thread_id h))
(defn- audit [] (js/kr.alloc_c15_audit))
(defn- consistent? [a]
  (and (= 0 (nth a 6)) (= 0 (nth a 7)) (= 0 (nth a 8)) (= 0 (nth a 9))))
(defn- page-of [off] (nth (js/kr.alloc_page_info off) 0))

(deftest class-15-reuses-earlier-pages-before-claiming
  (testing "C20: freed extents on earlier class-15 pages are reused before a claim"
    (set-id 20)
    (let [v (mapv (fn [i] (big blob-size)) (range 240))]
      (doseq [i (range 80)]
        (is (= 1 (release (nth v i))) "each release frees one block"))
      (let [a1 (audit)
            _ (dotimes [i 70] (big blob-size))
            a2 (audit)]
        (is (>= (nth a1 10) blob-size) "a free extent of >= 12,000 B exists")
        (is (= (nth a1 0) (nth a2 0)) "page count unchanged — no fresh region")
        (is (consistent? a2) "tiling 0, unmerged 0, bad 0, locked 0")))))

(deftest class-15-free-re-arms-reuse-on-its-page
  (testing "C21: freeing on an earlier page makes the next fitting alloc take it"
    (set-id 22)
    ;; fill two pages: page 1, then page 2 (current). A page holds about 83 blocks of 12,000 B, so page 2's tail
    ;; fits the request below as well: the freed extent on page 1 must win ANYWAY (C21: "rather than the current
    ;; page's tail" -- the cursor walk a free re-arms goes before the current page).
    (let [v1 (mapv (fn [i] (big blob-size)) (range 80))
          p1 (page-of (nth v1 0))
          v2 (mapv (fn [i] (big blob-size)) (range 80))
          ;; the LAST block of the second batch: the first blocks of the second batch still fill page 1's tail
          p2 (page-of (peek v2))]
      (is (not= p1 p2) "two class-15 pages")
      ;; release one 12 KB block on page 1
      (let [victim (first (filter #(= p1 (page-of %)) v1))]
        (is (= 1 (release victim)))
        (let [b (big blob-size)]
          (is (= p1 (page-of b))
              "the new block lands on page 1, not the current page 2"))))))

(deftest owned-class-15-path-takes-no-global-lock
  (testing "C22: the owned class-15 path takes no HSC_LOCK; the shared path does"
    (set-id 24)
    (let [s0 (stats)
          _ (dotimes [i 2000] (big 20480))
          s1 (stats)]
      (is (= 0 (- (nth s1 9) (nth s0 9)))
          "c15_lock_acquires +0 with id set — no global lock on the owned path"))
    (set-id -1)
    (let [s1 (stats)
          _ (dotimes [i 100] (big 20480))
          s2 (stats)]
      (is (= 100 (- (nth s2 9) (nth s1 9)))
          "c15_lock_acquires +100 unset — the shared protocol takes the lock"))))

(deftest foreign-class-15-free-queues-and-the-owner-merges-it
  (testing "C23: foreign class-15 frees queue; the owner's drain merges them"
    (set-id 26)
    (let [blobs (mapv (fn [i] (big blob-size)) (range 8))
          pg (page-of (first blobs))]
      (set-id 28)
      (let [a0 (audit)]
        (doseq [i (range 4)]
          (is (= 1 (release (nth blobs i)))))
        (let [p (js/kr.alloc_page_info (first blobs))]
          (is (= 4 (nth p 7)) "4 foreign frees queued (rq_write)")
          (is (= (nth a0 1) (nth (audit) 1)) "audit allocated count unchanged"))
        (set-id 26)
        (let [s0 (stats)
              b0 (nth (audit) 2)
              _ (big blob-size) ;; runs the drain
              s1 (stats)
              a1 (audit)]
          (is (= 4 (- (nth s1 5) (nth s0 5))) "rq_drained +4")
          (is (consistent? a1) "the audit stays consistent")
          (is (>= (- b0 (nth a1 2)) (* 3 blob-size))
              "allocated bytes fell by >= 3 x 12,000"))))))
