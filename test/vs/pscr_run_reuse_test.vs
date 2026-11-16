;; pscr_run_reuse_test.vs — K2 pin for STATUS-CLOJURE-RUNTIME entry 5 B (1): program_runtime.vs pscr_bump's run reuse
;; (try 1) tests only a run's live-FRAME count (+12), which pscr_open bumps on the run the table header landed in and
;; pscr_doclose drops there. A frame's later bumps — its key records after an overflow switch, its grown arrays — land in
;; other runs that stay at live 0, so once RUN moves on again, the next overflow REUSES such a run (TOP = run + 64 KiB)
;; while the frame that wrote records there is still open: the records are overwritten, the slots that point at them
;; compare garbage, and promotion emits the overwriting keys.
;;
;; THE ARITHMETIC (program_runtime.vs at 100fe2d4a7c6: pscr_open 88663-88736, pscr_bump 88378-88423, pscr_probe's record
;; 88557-88566). The first run is 1 MiB; a frame with nf = 1 bumps 65,536 + 307,368 B (the window + the fixed part), so
;; 610,136 B of run A remain for key records. A record of an 8,000-byte key is (28 + 8000 + 7) & ~7 = 8,032 B: records
;; 1..75 fit in A; the 76th overflows, try 1 finds nothing to reuse (A is RUN), try 2 claims B (2 MiB) — records 76..327;
;; C (4 MiB) takes 328..841; the 842nd overflows C and try 1 takes B (not RUN, live 0, large enough): TOP = B + 65,536,
;; the address of record 76. From then on every insert overwrites a live record of this frame.
;;
;; THE PIN: 900 distinct 8,000-byte keys added once with 1, then once more with 1 — every key a hit the second time — must
;; promote to 900 entries, every value [2], and the frame must have claimed three runs (B, C, D: stats' region count
;; grows by 3 under the frame; the reusing logic claimed two). Under the defect the second pass misses the clobbered keys
;; (new entries, new records clobbering more), so the count and the values are wrong, or promotion traps on the duplicate
;; keys it emits.
;;
;; THE KEYS PROMOTE (K3): an 8,000-byte key is past the HAMT's inline line (program_runtime.vs $str_key_long, 1,950
;; canonical bytes: hamt.vs builds no node past 65,535 B, and fifty inline 8,001-byte entries built none — the candidate
;; pair 0bb72c9e8afa8bd0 trapped `(count m)` at 0xffffffff on the sentinel promotion handed back), so promotion keys each
;; record by content ($pscr_key_leaf → kmap.vs tkr, the leaf interned) exactly as `get` keys the probe string ($k7tokey),
;; and the frame itself stores any key to 8,192 bytes ($pscr_key_over). The run arithmetic above is untouched.
;; vs-test-timeout: 300
(ns pscr-run-reuse-test
  (:require [clojure.test :refer [deftest is testing]]))

;; the uniform one-Long tuple's shape: one int64 field (code 5), what a promoted nf = 1 table's values are built with
(def shape1 (vs.core/rt-shape-register "a:5" ["a"] [5]))

;; open! [nf shape flags spec-lo spec-hi]: nf 1, combiner byte 1 (checked +) for field 0
(defn open1 [] (vs.ThreadUnsafePscr/open! 1 shape1 0 1 0))
;; stage field 0, then add!: 0 = stored (a miss's INI or a hit's combine), 2 = deopt
(defn add1! [tab k v]
  (vs.ThreadUnsafePscr/stage! tab 0 v)
  (vs.ThreadUnsafePscr/add! tab k))

(deftest surface-binds
  (let [tab (open1)]
    (is (not= 0 tab) "the frame opens")
    (is (= 0 (add1! tab "a" 1)))
    (is (= 0 (add1! tab "b" 2)))
    (is (= 0 (add1! tab "a" 10)) "a hit combines")
    (let [m (vs.ThreadUnsafePscr/finish! tab 2)]
      (is (= 2 (count m)))
      (is (= [11] (get m "a")))
      (is (= [2] (get m "b"))))))

(def klen 8000)
(def prefix (apply str (repeat (- klen 4) "k")))
;; key i: the prefix and a 4-digit suffix — every key exactly klen bytes, one record size, so the arithmetic above holds
(defn key-of [i] (str prefix (+ 1000 i)))
(def n-keys 900)
;; every key added once with 1; answers the deopt count (a loop, not a reduce over an fn comparing a call's answer: that
;; shape trips the shipped builder's own strict-equal? host leg at compile, STATUS entry 10)
(defn add-all! [tab]
  (loop [i 0 deopts 0]
    (if (< i n-keys)
      (recur (inc i) (if (= 0 (add1! tab (key-of i) 1)) deopts (inc deopts)))
      deopts)))

(deftest records-survive-run-growth
  (let [tab (open1)
        st0 (vs.ThreadUnsafePscr/stats)]   ;; [runs claimed on this thread, peak] — read after open! (a first open! claims A)
    (is (not= 0 tab) "the frame opens")
    (is (= klen (count (key-of 0))))
    (is (= klen (count (key-of (- n-keys 1)))))
    (let [deopts1 (add-all! tab)
          deopts2 (add-all! tab)
          st1 (vs.ThreadUnsafePscr/stats)
          m (vs.ThreadUnsafePscr/finish! tab 2)]
      (is (= 0 deopts1) "pass 1: every key stored")
      (is (= 0 deopts2) "pass 2: every key stored (a hit)")
      (is (= 3 (- (nth st1 0) (nth st0 0))) "the frame claimed B, C and D: B, counted live, was not reused")
      (is (= n-keys (count m)) "900 distinct keys promote to 900 entries")
      (is (= n-keys (loop [i 0 ok 0] (if (< i n-keys) (recur (inc i) (if (= [2] (get m (key-of i))) (inc ok) ok)) ok)))
          "every key was hit once: [2]")
      (is (every? (fn [v] (= [2] v)) (vals m)) "no entry carries a clobbered record's value"))))

;; THE REGION PIN (2026-11-09, STATUS-CLOJURE-RUNTIME entry 21, master plan D9): a top-level open! claimed a new 1 MiB run
;; whenever RUN was 0 — and close! restores RUN to 0 — so every call of a function holding an F5-lowered site took a fresh
;; region and a thread trapped near 1,990 calls (measured by the F5 pre-build review). pscr_open now claims only when the
;; thread has no head run; pscr_bump's try 1 reuses a run whose live count close! dropped to 0.
(deftest top-level-frames-reuse-their-run
  (let [r0 (first (vs.ThreadUnsafePscr/stats))
        sh (vs.core/prog-h-tuple-shape 2 5)
        go1 (fn [i]
              (let [t (vs.ThreadUnsafePscr/open! 2 sh 2 256 0)]
                (vs.ThreadUnsafePscr/stage! t 0 i) (vs.ThreadUnsafePscr/stage! t 1 1)
                (vs.ThreadUnsafePscr/add! t "k")
                (let [m (vs.ThreadUnsafePscr/to-persistent! t)]
                  (vs.ThreadUnsafePscr/close! t)
                  m)))
        last-m (loop [i 0 m nil] (if (< i 3000) (recur (inc i) (go1 i)) m))]
    (is (= {"k" [2999 1]} last-m) "min of one row, then the count — the table's answer, as vectors (flags bit1)")
    (is (vector? (get last-m "k")))
    (is (not (vs.core/rt-tuple? (get last-m "k"))) "flags bit1 promotes to vectors, not tuples")
    (is (<= (- (first (vs.ThreadUnsafePscr/stats)) r0) 1)
        (str "3,000 top-level frames claim at most one run; claimed: " (- (first (vs.ThreadUnsafePscr/stats)) r0)))))
