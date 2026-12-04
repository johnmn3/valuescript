;; binding_holds_arg_proof.vs — the program frame_exec.py E8 compiles, RUNS and reads back, and binding_holds_emit.py reads (L04 MF1 → the
;; unification plan's check 5.30: a call ARGUMENT in flight is the form's own data). The shapes bind NOTHING host-typed themselves
;; (no `let` of an offset but in the control): every host call is the param fn `gp`, which the harness serves, so the frames run over a
;; member link of the emitter on a builder whose runtime has no hold legs (the legs the frames call are the REAL ones, instantiated by the
;; harness over the real kernel). The emitter holds a temporary argument — a call, an if, a do, a let or a loop that emits as a slab
;; offset and is not a known scalar — where it is produced (r.h, kept in a scratch local) and gives it back after the call's answer (r.l):
;; jit_wasm.vs THE CALL-ARGUMENT HOLDS.
(ns hold-arg)

;; the unification plan's shape: `(f (get m :a) (get m2 :b))` — row 1 answers X (a page value), the sibling row (the second argument)
;; runs the policy and evicts X's page, the callee (the outer call) faults and adopts a page and then reads X. Two held arguments.
(defn arg-flight [gp]
  (gp (gp 0) (gp 1)))

;; control: an argument that is a let local is held at its binding (r.h after the local.set) and passes as a local: NO second hold
(defn arg-let [gp]
  (let [x (gp 0)]
    (gp x (gp 1))))

;; nested: the inner call's arguments are in flight while the outer call's first argument still is — three held values, three scratch
;; locals at once (the walk's need), released innermost-first
(defn arg-nest [gp]
  (gp (gp 0) (gp (gp 1) (gp 2))))
