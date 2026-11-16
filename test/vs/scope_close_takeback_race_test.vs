;; vs-test-timeout: 300
;; scope_close_takeback_race_test.vs — b1 PLANS.md "Correctness findings" 3 (2026-11-05, from reading; not run when
;; written): THE CROSS-THREAD TAKE-BACK WINDOW between r.ls and r.sc.
;;
;; The code read: a let that answers its own local runs, at its end, the local's release — program_runtime.vs
;; pg_hold_release_sc (leg r.ls: `kernel/tally_drop x`) — and then the scope close — pg_scope_close (leg r.sc) →
;; tally.vs tally_scope_close, whose `(tally_hold v)` takes the value back before the toss. A value no open log notes
;; (no LOG'S HOLD, tally.vs header "the log's hold (Unit E)") and held only by the binding drops to 0 at r.ls and is QUEUED
;; on the zero queue at the current epoch. The take-back at r.sc is not under the storer's pin (tally.vs header, THE
;; STORER'S PIN: "a hold of a block that a concurrent drop may have queued is safe only while the holder's pin is held"),
;; and the zero queue is shared: ANOTHER thread's advancing flush (tally_flush: two epoch advances a round with no reader
;; pinned) can pass the entry's epoch through the 2-epoch margin and free the block — its count still 0 — before this
;; thread's hold. The hold then counts a free block (or is refused), and the let answers a block the allocator hands out
;; again. A block of that shape: a loop-carried arithmetic result, minted QUIET by the r.nq leg (program_runtime.vs
;; pg_num_quiet: "its result minted QUIET … no open log notes it"), bound to a let and answered by it.
;;
;; THREADS. On `vs test` the futures share one thread (lazy_atom_test.vs's note) and run in turn, so this file passes there
;; trivially and only checks the shapes compute. The race needs real workers — run it on the mesh, as
;; scope_threads_test.vs is run:
;;   vs mesh vs/test/vs/scope_close_takeback_race_test.vs --workers 4
;; Two tasks bind quiet boxes in lets and keep what each let answers; two tasks run tight loops whose every recur ends in
;; the r.cf leg's advancing flush (pg_num_quiet's note: "r.cf … then the advancing flush (tally_flush …)"). A box freed
;; inside the window is handed out again by its owner's next allocation, so a kept answer reads another number (or its
;; block reads free). Probability, not certainty: a pass on the mesh is no-reproduce at that count, not a proof.
(ns scope-close-takeback-race-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.thread :refer [thread-future thread-join]]))

(def ^:private base 1000000)   ;; past the 4,095 box table: every sum below is a fresh box

;; the let's value is its own local, bound to a loop-carried sum (r.nq: minted quiet) — the let's body reads only x
(defn- quiet-let [i]
  (let [x (loop [j 0 acc (+ base (* 4 i))] (if (< j 3) (recur (inc j) (+ acc 1)) acc))]
    x))

;; the same, with a body that allocates (the let's scope materializes; the toss has work to do between hold and keep)
(defn- quiet-let-mat [i]
  (let [x (loop [j 0 acc (+ base (* 4 i))] (if (< j 3) (recur (inc j) (+ acc 1)) acc))]
    (when (neg? (count (vector x i))) (throw (ex-info "never" {})))
    x))

;; n answers of f, kept in a vector; then the count of answers that do not read (+ base (* 4 i) 3)
(defn- binder [f n]
  (let [out (loop [i 0 out []] (if (< i n) (recur (inc i) (conj out (f i))) out))]
    (loop [i 0 bad 0]
      (if (< i n) (recur (inc i) (if (= (nth out i) (+ base (* 4 i) 3)) bad (inc bad))) bad))))

;; a tight loop of carried sums: every recur's r.cf runs the advancing flush
(defn- flusher [n]
  (loop [j 0 acc base] (if (< j n) (recur (inc j) (+ acc 7)) acc)))

(deftest a-a-let-s-quiet-answer-survives-other-threads-flushes
  (testing "two binder tasks (both shapes) beside two flusher tasks: every kept answer reads its own sum"
    (let [n 200000
          f0 (thread-future (fn [] (binder quiet-let n)))
          f1 (thread-future (fn [] (flusher (* 4 n))))
          f2 (thread-future (fn [] (binder quiet-let-mat n)))
          f3 (thread-future (fn [] (flusher (* 4 n))))
          b0 (thread-join f0)
          s1 (thread-join f1)
          b2 (thread-join f2)
          s3 (thread-join f3)]
      (is (= 0 b0) (str b0 " of " n " quiet-let answers changed"))
      (is (= 0 b2) (str b2 " of " n " quiet-let-mat answers changed"))
      (is (= (+ base (* 7 4 n)) s1 s3)))))

(deftest b-the-answers-are-live-blocks
  (testing "a quiet-let answer kept across a flusher's run still reads as an allocated block"
    (let [n 2000
          f0 (thread-future (fn [] (loop [i 0 out []] (if (< i n) (recur (inc i) (conj out (quiet-let-mat i))) out))))
          f1 (thread-future (fn [] (flusher 400000)))
          out (thread-join f0)
          _ (thread-join f1)
          dead (count (filter (fn [v] (not= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr v)))) out))]
      (is (= n (count out)))
      (is (= 0 dead) (str dead " of " n " kept answers read as free blocks")))))

(deftest c-one-thread-control
  (testing "on one thread the window is closed (no other flush runs between r.ls and r.sc): the shapes compute"
    (is (= 0 (binder quiet-let 5000)))
    (is (= 0 (binder quiet-let-mat 5000)))
    (is (= (+ base 7000) (flusher 1000)))))
