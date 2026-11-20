;; an out-of-order close traps (frames are LIFO, C-8) — port surface,
;; reads on the assembled pair. PSCRFIX2, measured on pair 6 (probe D):
;; the trap is pscr_frameof's HARD wasm trap (program_runtime.vs, the
;; pscr_close row: "the FRAME check every row runs: the handle must name
;; the live frame" — a non-live handle executes `unreachable`), not a
;; catchable exception. It aborts the program, so no in-process
;; assertion can observe it: an (is (thrown? Exception (close! t1)))
;; here kills the test process at the assertion — the same dead stop
;; the old surface produced at its open!. The trap itself is pinned at
;; program level by probe D (open! x2 answer distinct non-zero handles;
;; close! of the outer tab inside a try traps `unreachable`).
;; Asserted in process here: the handles are real and distinct, and
;; LIFO-order closes restore the frame state (a fresh frame claims).
(deftest out-of-order-close-traps
  (let [t1 (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 0 0)
        t2 (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 0 0)]
    (is (not= 0 t1) "the outer frame claims")
    (is (not= 0 t2) "the inner frame claims")
    (is (not= t1 t2) "the two frames are distinct")
    (vs.ThreadUnsafePscr/close! t2)
    (vs.ThreadUnsafePscr/close! t1)
    (let [t3 (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 0 0)]
      (is (not= 0 t3) "after LIFO-order closes a fresh frame claims")
      (vs.ThreadUnsafePscr/close! t3))))
