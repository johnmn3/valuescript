;; binding_holds_exec_proof.vs — the program frame_exec.py compiles AND RUNS (L04 MF1 round 3, M-2): the shapes of the round-2b
;; audit's blockers, written so that every host call is the param fn `gp`, which the harness serves (it hands out page values,
;; runs a scan, answers nil) — no core call sits between a binding and what the harness asserts about it.
(ns hold-exec)

;; B1 / P1: a let binds a page value (r.h), a closure captures it (u.C1), the let ends (r.l); the closure — the let's value — escapes
(defn mk-clo [gp]
  (let [p (gp 0)]
    (fn [] p)))

;; M-1: a recur whose args swap the loop locals — the old value of each is read AFTER the other arg's hold is taken
(defn rec-swap [a b gp]
  (loop [x a y b]
    (if (gp x) (recur y x) x)))

;; proof (b): a let-bound page value across a scan the harness runs inside the second `gp` call
(defn bound-scan [gp]
  (let [p (gp 0)]
    (gp 1)
    p))

;; proof (d): a loop whose local is a page value rebound at every recur; `gp` answers the next page's value until it answers nil
(defn loop-scan [gp]
  (loop [p (gp 0)]
    (if p (recur (gp p)) 0)))
