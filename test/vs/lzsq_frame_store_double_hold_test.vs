;; vs-test-timeout: 300
;; lzsq_frame_store_double_hold_test.vs — b1 PLANS.md "Correctness findings" 2 (2026-11-05, from reading; not run when
;; written): THE LZSQ FRAME-STORE DOUBLE HOLD at depth 0 or inside a quiet window — a leak, never a use-after-free; Option
;; A's LZST state frame would inherit it.
;;
;; The code read: program_runtime.vs pg_frame_store (leg r.ss) holds `new` and drops `old` by hand when tally_store
;; answers 0 AND tally_reads c answers 0. tally.vs tally_store answers 0 in TWO different cases: (i) c is uncounted and an
;; open log noted it — K6 publishes c under the log and holds nothing for new (its publish counted the slots), and (ii) c
;; is uncounted and NO open log noted it — the U4 / "WIDENED" arm, which has ALREADY held new (TALLY_F_RULEHELD) before it
;; answers 0. An LZSQ carrier is no value form (tally.vs tl_value_form has no 'LZSQ'), so tally_reads answers 0 for it, and
;; in case (ii) pg_frame_store holds new a SECOND time. The carrier's free drops each edge once (tl_edges), so slot 0's
;; force closure and slot 2's atom keep one count each, for the run. Case (ii) needs c unlogged at the store: no scope open
;; (ThreadUnsafe_TALLY_DEPTH 0 — tl_log_note's tl_scope_mat_cur materializes any open scope) or ThreadUnsafe_TALLY_QUIET > 0.
;;
;; WHAT .vs CAN REACH, AND WHAT IT CANNOT (read, not run): the stores are core.vs lazy-seq* / lazy-seq-named's
;; frame-set-slot-offset, lowered to r.ss only in a frame with scopes (jit_wasm.vs, the frame-set-slot arm: `(if
;; (w5-sc-on? mb env) …`), and such a frame opens its own fn-body scope at $entry (jit_wasm.vs THE SCOPE PER FORM: "a fn
;; body (the UNI frame's $entry) — opens a scope on entry"), so the carrier's frame-create is noted by an open log and K6's
;; arm takes the store. No quiet window in program_runtime.vs runs program code (keep_alloc, the intern / HAMT / table
;; builds, bc_build, r.nq's n_arith: kernel allocations only). So from a program the double hold does not occur, and this
;; file pins only that carriers are reclaimed in every case a program reaches. THE REPRODUCTION is kernel-direct:
;; vs/wasm-threads/tests/kernel_direct_tally.py — with no scope open (and again between tally_quiet_begin / _end), mint an
;; uncounted 'LZSQ' frame, call the leg pg_frame_store (or tally_store then the leg's own tally_reads arm) with a fresh
;; counted block as `new`, and read new's COUNT word: 2 is the double hold, 1 is right. It is not written here (this run's
;; scope is new .vs deftests only).
;;
;; Run: vs test lzsq_frame_store_double_hold
(ns lzsq-frame-store-double-hold-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- live [] (reduce + (:live (m/classes))))

(defn- settle! []
  (dotimes [_ 4] (vs.core/rt-epoch-inc))
  (dotimes [_ 3] (vs.core/rt-sweep)))

;; n carriers, each made and dropped unforced
(defn- unforced [n]
  (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (realized? (lazy-seq (list i))) (inc acc) acc)) acc)))

;; n carriers, each made, realized and dropped (cached ints: the values take no block)
(defn- realized [n]
  (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (first (lazy-seq (list (mod i 1000)))))) acc)))

;; n carriers whose thunk answers ANOTHER carrier (the realized value is itself a carrier, forced through)
(defn- nested [n]
  (loop [i 0 acc 0]
    (if (< i n)
      (recur (inc i) (+ acc (first (lazy-seq (lazy-seq (list (mod i 1000)))))))
      acc)))

;; n named carriers (lazy-seq-named: the fourth slot, a class name) — `iterate` builds them
(defn- named [n]
  (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth (iterate inc (mod i 1000)) 3))) acc)))

(defn- growth [f n]
  (f 50)
  (settle!)
  (let [b (live)]
    (f n)
    (settle!)
    (- (live) b)))

(deftest a-carriers-made-in-a-scope-are-reclaimed
  (testing "2,000 carriers made and dropped unforced leave fewer than 2,000 live blocks (each carrier is a frame, a force
            closure, an atom and its pending state: a double-held edge leaves at least one of them per carrier)"
    (let [g (growth unforced 2000)]
      (is (< g 2000) (str "live blocks grew by " g))))
  (testing "2,000 carriers realized and dropped"
    (let [g (growth realized 2000)]
      (is (< g 2000) (str "live blocks grew by " g))))
  (testing "2,000 carriers each realized through a nested carrier"
    (let [g (growth nested 2000)]
      (is (< g 2000) (str "live blocks grew by " g))))
  (testing "2,000 named carriers (iterate), three steps each"
    (let [g (growth named 2000)]
      (is (< g 2000) (str "live blocks grew by " g))))
  (testing "the answers are the realized values"
    (is (= 0 (unforced 10)))
    (is (= 45 (realized 10)))
    (is (= 45 (nested 10)))
    (is (= 75 (named 10)))))
