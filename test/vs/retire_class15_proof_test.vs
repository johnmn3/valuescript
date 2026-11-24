(ns retire-class15-proof-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Atom writes over class-15 blobs — the allocator's coalescing path under THE TALLY (atom-domain, 2026-10-20).
;;
;; A committed swap! / reset! holds the new value and drops the old (tally.vs tally_commit): a superseded blob — a
;; STRING_LEAF in a class-15 coalescing page (> 10,216 B) — reaches a holder count of zero, is queued, and the
;; epoch-gated flush frees it (coalesc_free_in_page → coalesce_adjacent); a block a unit made that no holder took goes at
;; the unit's toss. The retire diff never frees a string: its owned-blob arm is deleted (atom-domain Phase 3), and its
;; receipt counts only the replaced nodes. So the flush is the BULK client of alloc.vs's class-15 merge path. Every
;; churn here runs inside a UNIT (vs.core/rt-unit-begin / rt-unit-end — a scope, as a task or a request is): with no unit
;; open, the run's own scope keeps what it makes for the run, so a top-level loop reclaims nothing it made itself. The
;; flush is (js/kr.retire_sweep). The suite reads the allocator back through the kernel's read-only audit:
;;   (js/kr.alloc_c15_audit) → [pages allocated allocated-bytes free free-bytes unused bad-status locked
;;                              tiling-violations unmerged-free-pairs largest-free data-size]
;;   (js/kr.retire_diff_stats old new) → the diff's receipt [emitted refused candidates inconclusive overflow released]:
;;                              with a new value named, the replaced nodes are candidates and nothing is emitted
;; The four properties: (a) memory stays flat, (b) the descriptor table stays consistent after the merges,
;; (c) released space is reused, (d) no double free (a second free of a block handed out again frees it under its new
;; holder: every live blob reads whole) — plus the safety the tally exists for: a blob held elsewhere in the new value is
;; kept, a blob a map or a vector holds survives the toss of the unit that made it, and scalar atoms are a no-op.
;;
;; Rewritten 2026-10-21 (atom-domain Unit F) against the tally, rule 13: the suite asserted the deleted walker's receipts
;; (a blob released by the diff, a second retire refused by the RETIRED status) and churned at the top level.

(def blob-size 12000)
(def base (apply str (repeat blob-size "x")))        ;; one class-15 STRING_LEAF
(defn blob [i] (str base i))                         ;; a fresh one: ONE allocation, straight into class 15
(defn blob-of? [s i]
  (and (string? s)
       (= (+ blob-size (count (str i))) (count s))
       (= (str i) (subs s blob-size))))
(defn in-unit [f] (let [m (vs.core/rt-unit-begin)] (f) (vs.core/rt-unit-end m) nil))
(defn audit [] (js/kr.retire_sweep) (js/kr.alloc_c15_audit))
;; THE ADVANCING FLUSH, from the program: tally.vs tally_flush's own loop — with no reader pinned the epoch moves two and a
;; round runs, so the children a round queued at the current epoch are freed by the next — eight rounds, then the census.
;; kr.retire_sweep is the GATED flush (tally_flush_gated: one round of what is already two epochs behind, the epoch never
;; moved — tally.vs:2041-2046, memory-model.md 229-231), so one sweep frees one level of a dropped tree; and a unit whose
;; scope never materialized (it kept nothing: `(reset! a {})`) tosses with no flush (tally_scope_toss, THE LAZY SCOPE).
;; MEASURED 2026-11-22 on builder 3535c2e5: inside a deftest the 8 blobs a `(reset! a {})` unit drops stay ALLOCATED
;; after one sweep and are all freed by the 3rd-4th round; the same unit at the top level frees them at once (a depth-1
;; toss always flushes, tl_toss_flush_due).
(defn settled [] (dotimes [_ 8]
                   (when (= (js/kr.retire_min_safe_epoch) (js/kr.retire_epoch_current))
                     (js/kr.retire_epoch_inc) (js/kr.retire_epoch_inc))
                   (js/kr.retire_sweep))
  (js/kr.alloc_c15_audit))
(defn c15-pages [a] (nth a 0))
(defn c15-alloc-bytes [a] (nth a 2))
(defn consistent? [a]
  (and (= 0 (nth a 6)) (= 0 (nth a 7)) (= 0 (nth a 8)) (= 0 (nth a 9))))

(deftest blob-churn-stays-flat
  (let [a (atom {})
        k 8
        n 4000]
    (in-unit (fn [] (dotimes [i k] (swap! a assoc i (blob i)))))
    (in-unit (fn [] (dotimes [i 400] (swap! a assoc (mod i k) (blob i)))))
    (let [a0 (audit)]
      (dotimes [u 40]
        (in-unit (fn [] (dotimes [j 100] (let [i (+ (* u 100) j)] (swap! a assoc (mod i k) (blob (+ 400 i))))))))
      (let [a1 (audit)
            m @a]
        (println "  class-15 audit before / after 4,000 blob swaps:" a0 a1)
        (testing "(a) memory stays flat: 4,000 x 12 KB of class-15 allocations claim no page"
          (is (= (c15-pages a0) (c15-pages a1)))
          (is (<= (c15-alloc-bytes a1) (+ (c15-alloc-bytes a0) (* 2 blob-size)))))
        (testing "(b) the descriptor table is consistent after the merges"
          (is (consistent? a1)))
        (testing "every live blob is the last one written at its key"
          (is (= k (count m)))
          (is (every? (fn [j] (blob-of? (get m j) (+ 400 (- n k) j))) (range k))))))))

(deftest released-blobs-are-reused
  (let [a (atom {})
        k 8]
    (in-unit (fn [] (dotimes [i k] (swap! a assoc i (blob (+ 9000 i))))))
    (let [a1 (settled)]
      (in-unit (fn [] (reset! a {})))
      (let [a2 (settled)]
        (println "  class-15 audit holding 8 blobs / after releasing them:" a1 a2)
        (testing "(c) the advancing flush releases every blob the new value drops (both censuses settled)"
          (is (>= (- (c15-alloc-bytes a1) (c15-alloc-bytes a2)) (* k blob-size)))
          (is (consistent? a2)))
        (testing "(c) a later block larger than any one released blob takes freed space, no new page"
          (let [big (apply str (repeat k base))
                a3 (audit)]
            (println "  class-15 audit after one 96 KB allocation:" a3)
            (is (= (* k blob-size) (count big)))
            (is (= (c15-pages a2) (c15-pages a3)))
            (is (consistent? a3))))))))

(deftest the-flush-never-double-frees
  (testing "(d) 1,000 blob swaps in ten units, a flush after each: every live blob whole, the table consistent, flat"
    (let [a (atom {})]
      (in-unit (fn [] (dotimes [i 8] (swap! a assoc i (blob i)))))
      (let [b0 (c15-alloc-bytes (audit))]
        (dotimes [u 10]
          (in-unit (fn [] (dotimes [j 100] (let [i (+ (* u 100) j)] (swap! a assoc (mod i 8) (blob (+ 20000 i)))))))
          (js/kr.retire_sweep))
        (let [m @a]
          (is (< (- (c15-alloc-bytes (audit)) b0) (* 32 blob-size)))
          (is (every? (fn [j] (blob-of? (get m j) (+ 20000 (- 1000 8) j))) (range 8)))
          (is (consistent? (audit)))))))
  (testing "(d) the retire diff never frees a string: two diffs of one blob against nil release and refuse nothing"
    ;; a blob's one release is the tally's flush, when its last holder lets go (the owned-blob arm, which released it
    ;; here and refused the second retire by the descriptor's RETIRED status, is deleted)
    (let [b (blob 77)
          s1 (js/kr.retire_diff_stats b nil)
          s2 (js/kr.retire_diff_stats b nil)]
      (is (= [0 0] [(nth s1 5) (nth s1 1)]) "the first diff releases nothing and refuses nothing")
      (is (= [0 0] [(nth s2 5) (nth s2 1)]) "the second diff releases nothing and refuses nothing")
      (is (blob-of? b 77))
      (is (consistent? (audit))))))

(deftest held-blobs-are-kept
  (testing "one blob at two keys: the diff of replacing one key names the replaced nodes, never the blob"
    (let [s (blob 1)
          m1 {:a s :b s}
          m2 (assoc m1 :a (blob 2))
          st (js/kr.retire_diff_stats m1 m2)]
      ;; [candidates released inconclusive]: the replaced root and node are candidates, nothing is emitted
      (is (= [2 0 0] [(nth st 2) (nth st 5) (nth st 3)]))
      (is (blob-of? (:b m2) 1))))
  (testing "one blob at two keys of an atom: replacing one key keeps it"
    (let [a (atom {})]
      (in-unit (fn [] (let [s (blob 5)] (swap! a assoc :a s :b s))))
      (in-unit (fn [] (swap! a assoc :a (blob 6))))
      (in-unit (fn [] (dotimes [i 50] (blob (+ 100 i)))))
      (js/kr.retire_sweep)
      (is (blob-of? (:a @a) 6))
      (is (blob-of? (:b @a) 5))))
  (testing "a blob moved to another key in the same swap stays"
    (let [a (atom {})]
      (in-unit (fn [] (swap! a assoc :cur (blob 3))))
      (in-unit (fn [] (swap! a (fn [m] (-> m (assoc :prev (:cur m)) (assoc :cur (blob 4)))))))
      (in-unit (fn [] (dotimes [i 50] (blob (+ 100 i)))))
      (js/kr.retire_sweep)
      (is (blob-of? (:prev @a) 3))
      (is (blob-of? (:cur @a) 4))))
  (testing "a blob a map or a vector holds survives the toss of the unit that made it"
    ;; a class-15 block begins 4-aligned (alloc.vs coalesc_alloc_in_page rounds a size to 4 B): the tally read every one
    ;; off the 16-B grid as no block, so a held blob there was never counted and the toss freed it (Unit F, tally.vs
    ;; tl_is_block; MEASURED on the Unit E builder: a map's and a vector's 12,004-char strings read another value's bytes)
    (let [m (atom {})
          v (atom [])]
      (in-unit (fn [] (dotimes [i 4] (swap! m assoc i (blob (+ 9100 i))) (swap! v conj (blob (+ 9200 i))))))
      (in-unit (fn [] (dotimes [i 40] (blob (+ 100 i)))))
      (js/kr.retire_sweep)
      (is (every? (fn [i] (blob-of? (get @m i) (+ 9100 i))) (range 4)))
      (is (every? (fn [i] (blob-of? (nth @v i) (+ 9200 i))) (range 4))))))

(deftest scalar-atoms-are-a-safe-no-op
  (testing "an int atom swapped 5,000 times"
    (let [c (atom 0)]
      (dotimes [_ 5000] (swap! c inc))
      (is (= 5000 @c))
      (is (= 100 (+ 50 50)))
      (is (= [0 1 2 3] (vec (range 4))))))
  (testing "a map whose int value is replaced 5,000 times keeps every cached box intact"
    (let [m (atom {:n 0 :tag :idle :s "lit"})]
      (dotimes [_ 5000] (swap! m update :n inc))
      (swap! m assoc :tag :busy :s "other")
      (is (= 5000 (:n @m)))
      (is (= :busy (:tag @m)))
      (is (= "other" (:s @m)))
      (is (= :idle (keyword "idle")))
      (is (= 7 (+ 3 4)))))
  (testing "keyword, string, nil and boolean atoms"
    (let [k (atom :a)
          s (atom "x")
          z (atom nil)
          b (atom true)]
      (dotimes [i 1000]
        (reset! k (if (even? i) :b :a))
        (reset! s (str "s" i))
        (reset! z (when (odd? i) i))
        (reset! b (odd? i)))
      (is (= :a @k))
      (is (= "s999" @s))
      (is (= 999 @z))
      (is (= true @b))
      (is (= :a (keyword "a"))))))

(deftest watches-see-old-before-the-retire
  (let [a (atom {:v (blob 0)})
        seen (atom [])]
    (add-watch a :w (fn [_ _ old new] (swap! seen conj [(count (:v old)) (count (:v new))])))
    (dotimes [i 20] (swap! a assoc :v (blob (inc i))))
    (is (= 20 (count @seen)))
    (is (every? (fn [[o n]] (and (<= blob-size o) (<= blob-size n))) @seen))
    (is (blob-of? (:v @a) 20))))
