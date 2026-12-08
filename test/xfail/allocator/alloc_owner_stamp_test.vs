;; gaps: ALLOC-03 · constraints: L03/C4 L03/C6 L03/C8
;; vs-test-timeout: 300
(ns alloc-owner-stamp-test
  "ALLOC-03 — C4, C6, C8. Constraints: L03.

   C4: with its id set, every block an instance allocates lies on a page whose
       PHV2_OWNER is its own id, and its frees are plain stores.
   C6: every class-15 page a set-id instance mints carries its id at PHV2_OWNER.
   C8: (js/kr.alloc_owner_census cls) lists every claimed page under its owner,
       summing to alloc_class_audit's region count.
   VSv1: thread_alloc.js:166-305@bb18e8e35^ (alloc: all on pages owned by
   this.threadId); :293,317 (class-15 pages per-thread); page_pool.js:240-263
   (a directory of PageEntry by CID with owner)."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- stats [] (js/kr.alloc_thread_stats))
(defn- set-id [h] (js/kr.alloc_set_thread_id h))
(defn- page-owner [off] (nth (js/kr.alloc_page_info off) 1))

(deftest live-path-page-carries-my-id
  (testing "C4: blocks allocated with id set live on my pages; my frees are plain"
    (set-id 6)
    (is (= 7 (nth (stats) 0)) "host id 6 stores 7")
    (let [s0 (stats)
          offs (js/kr.alloc_blocks 7 30000)
          owners (distinct (map page-owner offs))]
      (is (= [7] owners) "every block sits on a page owned by my id (7)")
      (let [freed (js/kr.free_blocks offs)
            s1 (stats)]
        (is (= 30000 freed))
        (is (= 0 (- (nth s1 10) (nth s0 10)))
            "atomic bitmap ops unchanged — my frees were plain stores")))))

(deftest class-15-page-carries-my-id
  (testing "C6: class-15 pages minted with id set carry my id"
    ;; a FRESH id (21): the first deftest's 30,000-element result already put a class-15 block, and so a
    ;; class-15 page, under id 7
    (set-id 20)
    (is (= 21 (nth (stats) 0)) "host id 20 stores 21")
    (let [c0 (set (map first (js/kr.alloc_owner_census 15)))
          ;; one fresh 12 KB blob: straight into class 15, on a page the owned protocol claims for id 21
          ;; (no id-21 page exists yet)
          _ (apply str (repeat 12000 "x"))
          c1 (js/kr.alloc_owner_census 15)
          new-owners (remove c0 (map first c1))]
      (is (= [21] new-owners)
          "every class-15 page minted since carries owner 21"))))

(deftest owner-census-sums-to-the-page-count
  (testing "C8: the owner census sums to alloc_class_audit's region count"
    (set-id 6)
    (let [_ (js/kr.alloc_blocks 7 30000)
          a (js/kr.alloc_class_audit)
          census (js/kr.alloc_owner_census 7)
          pages (reduce + (map second census))]
      (is (= (nth a (+ 16 7)) pages)
          "owner-census page count = the class-7 region count"))))
