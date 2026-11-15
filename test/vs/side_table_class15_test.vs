;; side_table_class15_test.vs — G1 D11's proof shape (D6-38/D6-40): side rows for class-15
;; blocks. A symbol is a string leaf; a symbol whose name passes ~10,215 bytes allocates
;; into OVERFLOW_CLASS 15, whose descriptor carries no SIDE word — before D11 its with-meta
;; row went to a registry fallback under an address key (a freed block's row could be read
;; by the next block at its address); now the row lives in the tally's side table (a tally
;; atom's HAMT keyed by the block's offset, removed inside tl_forget at the block's free).
;;
;; The round trip: with-meta on a symbol with a 12,000-byte name, the meta read back, then
;; the symbol dropped (its row must die with it — a later block reusing the offset must not
;; read it). The 2-worker leg puts and gets rows on distinct long symbols concurrently
;; (the table's swaps under contention) and checks every read.
;; Run: vs mesh vs/test/vs/side_table_class15_test.vs --workers 2
(ns vs.test.side-table-class15-test
  (:require [clojure.test :refer [deftest is]]))

(defn long-sym [n tag]
  (symbol (str "ns-" tag (apply str (repeat n "x")))))

(deftest class15-symbol-meta-round-trip
  (let [s (long-sym 12000 "a")
        m {:origin :d11-proof :n 12000}]
    (is (nil? (meta s)) "a fresh long symbol has no meta")
    (let [sm (with-meta s m)]
      (is (= m (meta sm)) "the meta reads back through the side table")
      (is (= m (meta sm)) "and again (the row is stable, not a one-shot)")
      (let [m2 {:origin :d11-proof-2}]
        (is (= m2 (meta (with-meta sm m2))) "a second with-meta replaces the row")))
    ;; s and sm go out of scope with the let: their rows are removed at their frees
    (let [s2 (long-sym 12000 "a")]
      (is (nil? (meta s2)) "a new block at a reused offset never inherits a dead row"))))

(deftest class15-row-dies-on-lost-log-close
  ;; B1 (D6-42): a scope whose allocation log closes LOST frees its blocks through
  ;; tl_lost_free -> free_block_off -> tl_forget with the tally flags otherwise clear
  ;; and the count already 0 — the shape tl_forget's fast exit (no flags + count 0)
  ;; answers early. Before the fix, a class-15 block's row survived that exit (no
  ;; descriptor flag marked it) and the next block at the offset read the stale meta.
  (let [stale {:origin :lost-row}]
    (try
      (let [s (long-sym 12000 "lost")]
        (with-meta s stale)
        (throw (ex-info "close this scope lost" {})))
      (catch Throwable _ nil))
    (try
      (let [f (future (let [s (long-sym 12000 "lost-f")]
                        (with-meta s stale)
                        (throw (ex-info "lost task" {}))))]
        (deref f))
      (catch Throwable _ nil))
    (dotimes [i 24]
      (let [fresh (long-sym 12000 (str "fresh-" i))]
        (is (not= stale (meta fresh))
            (str "a fresh block must not read a LOST-closed row (i=" i ")"))))))

(deftest small-symbol-meta-still-column
  (let [s 'short-sym
        m {:origin :column}]
    (is (= m (meta (with-meta s m))) "bitmap-class symbols keep the descriptor SIDE word")))

(deftest class15-side-table-two-workers
  (let [errors (atom [])
        worker (fn [tag]
                 (try
                   (dotimes [i 60]
                     (let [s (long-sym 12000 (str tag "-" i))
                           m {:tag tag :i i}]
                       (when (not= m (meta (with-meta s m)))
                         (swap! errors conj [:bad-round-trip tag i]))))
                   (catch Throwable t
                     (swap! errors conj [:threw tag (str t)]))))]
    (let [f1 (future (worker "w0"))
          f2 (future (worker "w1"))]
      (deref f1)
      (deref f2))
    (is (empty? @errors) (str "2-worker put/get errors: " @errors))))
