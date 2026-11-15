;; binding_holds_proof.vs — the program binding_holds_emit.py compiles (L04 MF1 round 2b): every shape of binding site the
;; emitter holds or leaves alone. The emitter's frames hold a let / loop local whose machine type is a slab offset (r.h after
;; the local.set), give it back where its scope ends (r.l) and replace a rebound loop local at the recur; a local the analyzer
;; typed a raw scalar is never held.
(ns hold-proof)

;; two offset-typed lets in one scope: two holds, released at the value exit, the last bound first
(defn hold-let [m k]
  (let [x (get m k)
        y (get x k)]
    (get y m)))

;; scalars only: no hold, no release
(defn hold-scalar [a]
  (let [x (+ a 1)
        y (* x 2)]
    (- y a)))

;; a loop whose local is an offset, rebound at every recur: hold the new value, release the replaced one; released at the exit
(defn hold-loop [m n]
  (loop [i 0 v m]
    (if (< i n) (recur (inc i) (get v i)) v)))

;; proof (d)'s shape: a loop scanning pages with a let-bound page value per iteration — the let is released at the recur
(defn hold-scan [pages]
  (loop [i 0 acc 0]
    (if (< i 140)
      (let [p (get pages i)]
        (recur (inc i) (+ acc (count p))))
      acc)))

;; a let in the tail position of a loop that exits through the value path: released at the leaf
(defn hold-tail-let [pages]
  (loop [i 0]
    (let [p (get pages i)]
      (if (< i 3) (recur (inc i)) p))))

;; literals are program constants (interned in the program's own memory): a binding whose value is one is never held
(defn lit-let [m]
  (let [a 5
        b "s"
        c :k]
    (get m a)))

;; the literal is skipped, the read is held
(defn mixed [m]
  (let [a 5
        x (get m a)]
    (get x a)))
