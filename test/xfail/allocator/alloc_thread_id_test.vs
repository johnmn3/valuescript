;; gaps: ALLOC-01 ALLOC-02 · constraints: L03/C1 L03/C2 L03/C5
;; vs-test-timeout: 300
(ns alloc-thread-id-test
  "ALLOC-01/ALLOC-02 — C1, C2, C5. Constraints: L03.

   C1: an instance whose allocator id is unset never takes a plain bitmap operation.
   C2: the kernel setter stores the ALLOCATOR id verbatim (L02's contract: hosts
       pass host thread id + 1, main = 1, workers >= 2); the test row
       js/kr.alloc_set_thread_id models a host (host id h -> allocator id h+1,
       h = -1 -> 0 = unset); main's id is 1 at program start (the link's
       driver calls the setter before the program's first form).
   C5: the owner-only claim/free bodies take no atomic bitmap op.
   VSv1: thread_alloc.js:127-137@bb18e8e35^ (threadId per allocator, 0 the orphan sentinel);
   thread.js:2205-2210@1b37d45e (workers init at threadId=0 race without the id);
   thread_alloc.js:1-32@bb18e8e35^ (no CAS on the hot alloc path)."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- stats [] (js/kr.alloc_thread_stats))
(defn- my-aid [] (nth (stats) 0))
(defn- set-id [h] (js/kr.alloc_set_thread_id h))

;; C2's first half MUST run before any setter call in this program: deftests run
;; in definition order, so this is first.
(deftest main-id-is-one-at-program-start
  (testing "C2: a linked program's main instance holds id 1 before its first setter call"
    (is (= 1 (my-aid))
        "the program's _start (the link's driver) sets the main id before its first try_table: main = host thread 0 + 1")))

;; ORDER. The two deftests that run id-less (setter -1, unset-id) come LAST. An instance with no id mints owner-0
;; NO-QUEUE pages (every row it runs allocates, class 4 at least), and an instance with an id adopts an owner-0 page
;; with room before it mints, so an owned-path measurement taken after an id-less stretch would adopt those pages and
;; count their atomic claims and frees as its own.
(deftest owned-path-takes-no-atomic-claim
  (testing "C5: 100,000 owned alloc+free pairs take 0 atomic ops"
    (set-id 6)
    (let [s0 (stats)
          offs (js/kr.alloc_blocks 4 100000)
          freed (js/kr.free_blocks offs)
          s1 (stats)]
      (is (= 100000 (count offs)))
      (is (= 100000 freed))
      (is (= 0 (- (nth s1 10) (nth s0 10))) "atomic bitmap ops unchanged")
      ;; The observing program's own allocations (the result vector, the row's buffer) take plain claims
      ;; too, so the owned path's count is a floor.
      (is (>= (- (nth s1 11) (nth s0 11)) 100000) "plain claims >= 100,000"))))

(deftest setter-stores-host-id-plus-one
  (testing "C2: a host publishing host id h yields allocator id h+1; -1 unsets"
    (set-id 4)
    (is (= 5 (my-aid)) "host id 4 stores 5")
    (set-id 0)
    (is (= 1 (my-aid)) "host id 0 (main) stores 1")
    (set-id -1)
    (is (= 0 (my-aid)) "host id -1 stores 0 (unset)")))

(deftest unset-id-mints-atomic-only-owner-zero-pages
  (testing "C1: unset id -> minted pages are owner 0 + NO-QUEUE (atomic: nobody exists to drain a queue)"
    (set-id -1)
    (is (= 0 (my-aid)) "h=-1 stores 0 = unset")
    (let [s0 (stats)
          offs (js/kr.alloc_blocks 4 20000)
          pages (distinct (map #(nth (js/kr.alloc_page_info %) 0) offs))
          infos (map #(js/kr.alloc_page_info %) pages)
          s1 (stats)]
      (is (pos? (count pages)) "blocks were minted")
      (is (every? #(= 0 (nth % 1)) infos) "every minted page carries owner 0")
      (is (every? #(pos? (bit-and (nth % 9) 1)) infos) "every page is NO-QUEUE (flags bit 0)")
      (is (= 0 (- (nth s1 11) (nth s0 11))) "plain claims: 0")
      (is (= 0 (- (nth s1 2) (nth s0 2))) "pages adopted: 0"))))

