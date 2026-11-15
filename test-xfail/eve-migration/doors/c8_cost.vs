(ns em4.c8-cost
  "EM4 C8 (PROPOSAL.md §4), the doors' costs on VS, modeled — PERFORMANCE.md R-9 / R-10 name them measured where the
   doors exist, and they do not yet: on VS's kernel atoms (pre-flip) a store or a deref copies nothing. So the door's
   walk is modeled as what it is at its worst: `materialize`, a rebuild of every collection node of the value through
   transients (a node of another owner copied into the storing / derefing domain; PROPOSAL.md §1, §2), against the
   kernel's plain `deref` (no copy) and `$`-style navigation (one path read under the deref, nothing copied).
   *command-line-args* <op> <n> <reps>, one reading a process (a compiled program frees only what an atom's write
   replaces):
     deref  <n> — @a of an n-entry nested map                         (R-10, the kernel's row)
     mat    <n> — materialize(@a)                                      (R-10, the door's row)
     nav    <n> — (get-in @a [(key i) :v 1])                           (R-10, `$`'s row)
     move   <n> — (swap! b assoc :moved (materialize (:sub @a)))      (R-9, a cross-atom transfer of foreign subtrees)
     self   <n> — (swap! b update :n inc) over b holding the n entries (R-9, a same-atom swap: the door pays 0)
   Prints `C8 <op> <n> ns/op <t> B/op <kept>` (vs.memstat laps)."
  (:require [vs.memstat :as ms]))

(def args *command-line-args*)
(def op (or (first args) "deref"))
(def n (parse-long (or (second args) "500")))
(def reps (parse-long (or (nth args 2 nil) "200")))

(defn- entry [i] {:v [i (* 2 i) (str "s" i)] :w {:x i}})
(def value (persistent! (reduce (fn [m i] (assoc! m (keyword (str "k" i)) (entry i))) (transient {}) (range n))))

(defn materialize
  "every collection node of v rebuilt (the door's walk, at its worst: nothing of v is the destination's own)"
  [v]
  (cond
    (map? v) (persistent! (reduce-kv (fn [m k x] (assoc! m k (materialize x))) (transient {}) v))
    (vector? v) (persistent! (reduce (fn [acc x] (conj! acc (materialize x))) (transient []) v))
    (set? v) (persistent! (reduce (fn [acc x] (conj! acc (materialize x))) (transient #{}) v))
    :else v))

(def a (atom {:sub value}))
(def b (atom {:n 0 :held value}))
(def sink (atom nil))
(def k7 (keyword (str "k" (quot n 2))))

(ms/lap!)
(let [t0 (System/nanoTime)]
  (case op
    "deref" (dotimes [_ reps] (reset! sink @a))
    "mat" (dotimes [_ reps] (reset! sink (materialize @a)))
    "nav" (dotimes [_ reps] (reset! sink (get-in @a [:sub k7 :v 1])))
    "move" (dotimes [_ reps] (swap! b assoc :moved (materialize (:sub @a))))
    "self" (dotimes [_ reps] (swap! b update :n inc)))
  (let [dt (- (System/nanoTime) t0) lap (ms/lap!) [al fr] (ms/lap-bytes lap)]
    (println "C8" op n "ns/op" (quot dt reps) "B/op" (quot (- al fr) reps))))
