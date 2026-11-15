;; gap_coll_c7_row_mints_freed_test.vs — L08 C7.
;;
;; The four public rows that mint a key free the mint on every path — rt-set-assoc (set conj), rt-map-assoc (entry
;; conj, into, zipmap, distinct), rt-coll-map-dissoc (dissoc, disj), rt-coll-map-has? (find, update, select-keys,
;; merge-with): 1,000 calls of each with a short keyword key grow class 4 (the 64-byte class every key mint of at
;; most 64 bytes lands in, kmap.vs km_alloc_sized) by 0.
;;
;; Mirrors: master plan §2 rule 3 (nothing retained past its use); 326c77387's own subject "free
;; minted keys" against the audit's new defect #5 ("four public rows still leak their k7tokey mint per call"); the
;; pattern the work set in passoc, tr_assoc and tr_dissoc ("the mint is dead: hm_assoc_off hashed its span").
;;
;; WHAT CLASS 4 COUNTS (measured 2026-10-13, integrated builder; found while implementing the work): the signal the plan
;; chose reads one block per key MINT, whether or not the row frees it. kmap.vs `tks` (and tkn / tkb / tkz) stage the key's
;; bytes in a km_alloc_sized block (class 4 for any key of at most 64 bytes), string_create COPIES them into the leaf
;; (class 3 for a short keyword's), and the staging block is never freed. So passoc, whose `free_block_off x` frees the
;; leaf, still grows class 4 by 1,000 per 1,000 calls — class 3 +5, class 4 +1001 for (assoc big :k3 3), an identical-value
;; assoc that mints, frees, and returns; (dissoc big :zz), which does not free, reads class 3 +1005, class 4 +1001. The rows'
;; frees (this work's C7 change) are visible in class 3; class 4 reads 0 only once kmap.vs frees its staging block — a
;; kernel source outside this work's files (plan §7), named in the work report with the four-line patch. Until then this
;; file's arms read +1000 each in class 4 even with every row freeing its mint.
;;
;; Run: VS_TEST_DIR=test-xfail/collections vs test gap_coll_c7
(ns gap-coll-c7-row-mints-freed-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Class 4's live blocks over 1,000 calls of f. The two audit VECTORS are bound before anything is read out of them: a
;; read-out `(nth (js/kr.alloc_class_audit) 4)` boxes a count past the small-int cache, which is itself one class-4
;; block per read (measured 2026-10-13: two reads in a row differ by 1) and would read as a leak of 1.
(defn grow [f]
  (let [a (js/kr.alloc_class_audit)
        _ (dotimes [i 1000] (f))
        b (js/kr.alloc_class_audit)]
    (- (nth b 4) (nth a 4))))

;; The audit vector's own allocation lands in the window: the bare loop reads 0 on the builder §1.9 measured and 1 on
;; the integrated builder (2026-10-13), so a row's growth is what it adds over the bare loop measured here.
(def base (grow #(do :a)))
(defn leak [f] (- (grow f) base))

(def s (sorted-set :a :b))
(def hs #{:a :b})
(def m (sorted-map :a 1 :b 2))
(def h {:a 1 :b 2})
(def e [:a 1])
(def e2 [:zz 9])

(deftest the-signal-is-quiet-on-a-bare-loop
  (is (<= 0 base 1) "a loop that mints nothing grows class 4 by 0 (§1.9) or by the audit vector's own block")
  (is (= 0 (leak #(do :a))) "and the same loop measured twice agrees"))

(deftest set-conj-frees-its-key-mint
  (is (= 0 (leak #(conj s :a))) "a member already held")
  (is (= 0 (leak #(conj s :zz))) "a new member")
  (is (= 0 (leak #(conj hs :zz))) "a hash set"))

(deftest map-entry-conj-frees-its-key-mint
  (is (= 0 (leak #(conj m e))) "an entry already held")
  (is (= 0 (leak #(conj h e2))) "a new entry, hash map")
  (is (= 0 (leak #(assoc m :zz 9))) "assoc, the earlier fix (passoc)"))

(deftest dissoc-and-disj-free-their-key-mint
  (is (= 0 (leak #(dissoc m :zz))))
  (is (= 0 (leak #(dissoc h :a))))
  (is (= 0 (leak #(disj s :zz)))))

(deftest find-frees-its-key-mint
  ;; Warm first (fix-wave-d item 4, measured): the first use of a fn AS A VALUE mints
  ;; its fn-value object once — one class-4 block the var's fn-value cache keeps, paid
  ;; once per distinct fn, never per call. `update`'s row is this file's first value-use
  ;; of `identity`, so unwarmed it read +1 while its key mint (assoc / find / get on the
  ;; same key) read 0; the warm call pays that one-time mint outside the windows, the
  ;; c3b rule (first-touch interning is not the signal).
  (update h :a identity)
  (is (= 0 (leak #(find m :zz))))
  (is (= 0 (leak #(find h :zz))))
  (is (= 0 (leak #(update h :a identity)))))
