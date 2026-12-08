;; gaps: L00-K0a · constraints: L00/C1 L00/C3 L00/C4 L00/C5 L00/C6
(ns legacy-page-queue-test
  (:require [clojure.test :refer [deftest is testing]]))

;; L00 bake-keystone, K0a — constraints C1, C3, C4, C5, C6 of the L00 plan.
;;
;; THE CONTRACT. A page whose header predates the proportional return-queue layout has NO inline return queue: a page of
;; header version below 3, or whose DATA_OFF - RQ_OFF leaves no room for a queue header (16 B) and one entry (4 B).
;; Main's page_init wrote RQ_OFF = BM_OFF + bitmap bytes and its callers passed DATA_OFF = the same, so on such a page
;; the bytes "after the bitmap" are block 0. Every reader of the queue (rq_push, rq_drain, rq_overflowed,
;; free_block_off's foreign path, alloc_release_thread_pages) goes through read_page_rq_off and treats 0 as "no
;; queue": a foreign free takes the atomic bitmap clear (the class-15 behaviour), rq_drain answers 0, the owner of such
;; a page uses atomic bitmap operations. VSv1 source: thread_alloc.js:311-345 (a foreign free queues on the page's RQ
;; only when the page has one; release_page / _tryAdoptOrphan adopt orphan pages and drain what they have).
;;
;; WHERE LEGACY PAGES COME FROM (MEASURED, report 2026-10-12): the frozen compiler pair carries its own copy of main's
;; allocator, which formats class pages in the legacy layout (owner 1, version 2, RQ_OFF == DATA_OFF) in the same slab
;; the tip kernel allocates from. The tip kernel's scan took such a page as its own and drained block 0's bytes as a queue
;; header (memory fault, every compile window). The rows below format such a page on demand:
;;   (vs.core/rt-kstat-page-format-legacy class owner)  a version-2, RQ_OFF == DATA_OFF page of the class, its block 0
;;                                                       holding a poison queue header (what a draining kernel would read)
;;   (vs.core/rt-kstat-page-format class owner)         a page in the kernel's own layout
;;   (vs.core/rt-kstat-alloc-as class id)               one alloc_block as allocator id `id`, the caller's id and current
;;                                                       page for the class restored after
;;   (vs.core/rt-kstat-alloc-from-page page id)         one allocation as allocator id `id` FROM THE PAGE the receipt names:
;;                                                       an orphan page is adopted, the block comes from it (never from an
;;                                                       adoptable sibling the adoption walk would meet first)
;;   (vs.core/rt-kstat-free-as off id)                  one free_block_off as allocator id `id`
;;   (vs.core/rt-kstat-page-hdr off)                    receipt of the page holding `off`
;;   (vs.core/rt-kstat-alloc-counters)                           receipt of the allocator's counters
;;   (vs.core/rt-kstat-page-rq-off off)                 what read_page_rq_off answers for the page holding `off`
;;   (vs.core/rt-kstat-block-free off)                  1 when the block's bitmap bit is clear
;;   (vs.core/rt-kstat-drain page)                      rq_drain of the page, the entries it drained
;; Every test that must allocate FROM the page it formatted does so through the page's receipt (rt-kstat-alloc-from-page),
;; not through "the first owner-0 page of the class": an allocator id's first page has adoptable sibling pages in earlier
;; regions (graduated sub-pages), so which orphan alloc_block adopts is an order, not a contract. The adoption of a page
;; the walk reaches by itself is the last test's (image-pages-still-serve-the-scan-path), which asserts counters, not a page.
;; Each test still takes its own size class so the pages it formats are the only owner-0 pages of that class that matter.

(defn- kpage [off]
  (let [s (vs.core/rt-kstat-page-hdr off)
        m {:owner (vs.core/rt-kstat-at s 0)
           :class (vs.core/rt-kstat-at s 1)
           :version (vs.core/rt-kstat-at s 2)
           :rq-off (vs.core/rt-kstat-at s 3)
           :data-off (vs.core/rt-kstat-at s 4)
           :rq-depth (vs.core/rt-kstat-at s 5)
           :rq-pushes (vs.core/rt-kstat-at s 6)
           :raw-rq-off (vs.core/rt-kstat-at s 7)}]
    (vs.core/rt-kstat-free s)
    m))

(defn- kcounters []
  (let [s (vs.core/rt-kstat-alloc-counters)
        m {:legacy-adoptions (vs.core/rt-kstat-at s 0)
           :drains (vs.core/rt-kstat-at s 1)
           :drains-skipped (vs.core/rt-kstat-at s 2)}]
    (vs.core/rt-kstat-free s)
    m))

(defn- page-of [off] (+ 65536 (* 1048576 (quot (- off 65536) 1048576))))
(defn- free? [off] (= 1 (vs.core/rt-kstat-block-free off)))

(deftest legacy-layout-page-has-no-queue
  (let [lp (vs.core/rt-kstat-page-format-legacy 14 0)
        kp (vs.core/rt-kstat-page-format 13 0)]
    (testing "a page in the legacy layout answers no queue"
      (is (= 0 (vs.core/rt-kstat-page-rq-off lp)))
      (is (= 0 (:rq-off (kpage lp))))
      (is (= 2 (:version (kpage lp))))
      (is (= (:data-off (kpage lp)) (:raw-rq-off (kpage lp)))
          "the legacy layout: the queue region is the first data block"))
    (testing "a page the kernel formats itself has one"
      (is (pos? (vs.core/rt-kstat-page-rq-off kp)))
      (is (= 3 (:version (kpage kp))))
      (is (< (:raw-rq-off (kpage kp)) (:data-off (kpage kp)))))))

(deftest legacy-page-drain-is-a-no-op
  (let [lp (vs.core/rt-kstat-page-format-legacy 12 0)
        c0 (kcounters)]
    (is (= 0 (vs.core/rt-kstat-drain lp))
        "block 0 holds a poison queue header; a drain that trusted it would read past the end of memory")
    (is (pos? (- (:drains-skipped (kcounters)) (:drains-skipped c0)))
        "the skipped drain is counted")))

(deftest legacy-page-foreign-free-is-atomic
  (let [lp (vs.core/rt-kstat-page-format-legacy 11 0)
        b (vs.core/rt-kstat-alloc-from-page lp 2)]
    (is (= lp (page-of b)) "the allocation came from the legacy page")
    (is (not (free? b)))
    (is (= 1 (vs.core/rt-kstat-free-as b 3)) "the foreign free is accepted")
    (is (= 0 (:rq-pushes (kpage lp))) "no queue push on a page with no queue")
    (is (free? b) "the free took the atomic bitmap clear")))

(deftest legacy-page-adopted-with-no-queue
  (let [lp (vs.core/rt-kstat-page-format-legacy 10 0)
        c0 (kcounters)
        b (vs.core/rt-kstat-alloc-from-page lp 2)
        c1 (kcounters)]
    (is (= lp (page-of b)) "the block came from the page the receipt names")
    (is (= 2 (:owner (kpage lp))) "the legacy page is adoptable")
    (is (= 0 (:rq-off (kpage lp))) "and stays without a queue")
    (is (= 1 (- (:legacy-adoptions c1) (:legacy-adoptions c0))))
    (is (= 0 (vs.core/rt-kstat-drain lp)))
    (is (= 0 (- (:drains (kcounters)) (:drains c0))) "nothing was drained from it")
    (is (= (page-of (vs.core/rt-kstat-alloc-as 10 2)) lp)
        "the owner allocates from it again")))

(deftest queued-page-keeps-its-queue
  (let [kp (vs.core/rt-kstat-page-format 9 0)
        b (vs.core/rt-kstat-alloc-from-page kp 2)]
    (is (= kp (page-of b)))
    (is (pos? (:rq-off (kpage kp))))
    (is (= 1 (vs.core/rt-kstat-free-as b 3)))
    (is (= 1 (:rq-pushes (kpage kp))) "a foreign free to a page with a queue is queued")
    (is (not (free? b)) "its bit stays set until the owner drains")
    (is (= 1 (vs.core/rt-kstat-drain kp)))
    (is (free? b))))

;; The pages the compile windows ran into. 100,000 boxed numbers cross several class-3 pages (29,786 blocks each); with
;; a legacy class-3 page present the scan reaches it (an owner-0 page with free bits), adopts it, and the next
;; alloc_block drains its current page — the exact path of the trap's backtrace (runtime_box_i32 -> alloc_block 3 ->
;; rq_drain).
(deftest image-pages-still-serve-the-scan-path
  (let [lp (vs.core/rt-kstat-page-format-legacy 3 0)
        c0 (kcounters)
        v (mapv #(.indexOf (str "ab" %) "b") (range 100000))
        c1 (kcounters)]
    (is (= 100000 (reduce + v)))
    (is (pos? (- (:legacy-adoptions c1) (:legacy-adoptions c0)))
        "the allocation crossed onto the legacy page")
    (is (pos? (- (:drains-skipped c1) (:drains-skipped c0)))
        "and its current-page drain was skipped, not trusted")))
