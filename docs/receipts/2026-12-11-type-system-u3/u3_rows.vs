(ns u3.rows
  "Unit 3's rows (docs/type-system/U3-effects-ownership.md §5), rebuilt 2026-12-11: the archaeology's probe files
   (q-vol, the cell map, v1, v7, mb7 — docs/escape-analysis-ARCHAEOLOGY.md, \"Results on the probe pair\") are in no
   tree this checkout reaches, so each is written again from the shape the archaeology and escape_analysis_test.vs
   name. Beside them: modi's shape as modi writes it (u3_cell_map_test.vs) and the hand gates — the form each
   candidate rewrite would emit, written by hand — and the in-place rows of u3_in_place_test.vs.

     vs run u3_rows.vs <group> [scale]      group: arch | modi | cell | past | sb | inplace | all
                                            scale divides every wall n (default 1)

   One line a row:  U3ROW <name> allocs@<n1> <blocks>  wall@<n2> <ms> ms  <ns>/op  ans <answer>
   allocs: vs.core/start-alloc-tracking over n1 operations (load-independent). wall: System/nanoTime over n2, after
   the allocation run has warmed the fn. Several groups: a comma list (cell,sb)."
  (:require [clojure.string :as str]))

(defn allocs-of [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

(defn row [nm f n1 n2]
  (let [[_ a] (allocs-of #(f n1))
        t0 (System/nanoTime) r (f n2) t1 (System/nanoTime)
        ns (- t1 t0)]
    (println "U3ROW" nm (str "allocs@" n1) a (str "wall@" n2) (quot ns 1000000) "ms" (quot ns n2) "ns/op" "ans" (pr-str r))))

;; ── the archaeology's rows
(defn q-vol [n] (let [v (volatile! 0)] (dotimes [i n] (vswap! v + i)) @v))
(defn q-cellmap [n]
  (let [S {:sum (volatile! 0) :cnt (volatile! 0)}]
    (dotimes [i n] (vswap! (:sum S) + i) (vswap! (:cnt S) inc))
    [@(:sum S) @(:cnt S)]))
;; a cell that holds a collection: v1 through THE CARRIED LOOP, v7 through dotimes
(defn v1 [n] (let [v (volatile! [])] (loop [i 0] (if (< i n) (do (vswap! v conj i) (recur (inc i))) (count @v)))))
(defn v7 [n] (let [v (volatile! [])] (dotimes [i n] (vswap! v conj i)) (count @v)))
;; mb7: modi's state as a map literal of volatiles, written through one helper
(defn- emit-c! [F x] (vswap! (:code F) conj x))
(defn mb7 [n]
  (let [F {:code (volatile! []) :sk (volatile! [])}]
    (loop [i 0] (if (< i n) (do (emit-c! F (bit-and i 255)) (recur (inc i))) (count @(:code F))))))
;; NEGATIVE twins: the cell is captured, so it stays a cell
(defn r-vol [n] (let [v (volatile! 0) g (fn [] @v)] (dotimes [i n] (vswap! v + i)) (g)))
(defn r-v7 [n] (let [v (volatile! []) g (fn [] (count @v))] (dotimes [i n] (vswap! v conj i)) (g)))

;; ── modi's shape, as modi writes it (modi.vs:472 new-fn, :939 the assoc, :731 step): a constructor, helpers that take
;; the state first, a step that dispatches
(defn- new-st [n] {:n n :sk (volatile! []) :code (volatile! []) :depth (volatile! 0)})
(defn- ssize [F] (count @(:sk F)))
(defn- grew [F] (when (> (ssize F) @(:depth F)) (vreset! (:depth F) (ssize F))))
(defn- push* [F k] (vswap! (:sk F) conj k) (grew F))
(defn- spop [F] (vswap! (:sk F) pop))
(defn- emit [F op] (vswap! (:code F) conj op))
(defn- step [F c]
  (let [r (mod c 3)]
    (cond (= r 0) (do (push* F c) (emit F c))
          (= r 1) (do (push* F c) (push* F (inc c)) (emit F (- c)))
          :else (do (when (> (ssize F) 0) (spop F)) (spop F) (emit F 0)))))
(defn modi-shape [n]
  (let [F (assoc (new-st n) :tag :f)]
    (loop [k 0] (when (< k n) (step F k) (recur (inc k))))
    [(count @(:code F)) @(:depth F) (ssize F) (:n F)]))
(defn modi-captured [n]
  (let [F (new-st n) g (fn [] (ssize F))]
    (loop [k 0] (when (< k n) (step F k) (recur (inc k))))
    [(count @(:code F)) @(:depth F) (g) (:n F)]))
;; the same state as a map LITERAL in the let (ESC's THE CELL MAP reads this; the constructor it does not)
(defn modi-literal [n]
  (let [F {:n n :sk (volatile! []) :code (volatile! []) :depth (volatile! 0) :tag :f}]
    (loop [k 0] (when (< k n) (step F k) (recur (inc k))))
    [(count @(:code F)) @(:depth F) (ssize F) (:n F)]))

;; HAND GATE H1 — the floor: every helper inlined, the cells loop locals, the collections transients
(defn h1-floor [n]
  (loop [k 0 sk (transient []) code (transient []) depth 0]
    (if (< k n)
      (let [r (mod k 3)]
        (cond (= r 0) (let [sk (conj! sk k)] (recur (inc k) sk (conj! code k) (max depth (count sk))))
              (= r 1) (let [sk (conj! (conj! sk k) (inc k))] (recur (inc k) sk (conj! code (- k)) (max depth (count sk))))
              :else (let [sk (if (> (count sk) 0) (pop! sk) sk) sk (pop! sk)] (recur (inc k) sk (conj! code 0) depth))))
      [(count code) depth (count sk) n])))
;; the same with persistent collections: what inlining alone gives when ZH does not take the loop
(defn h1-persistent [n]
  (loop [k 0 sk [] code [] depth 0]
    (if (< k n)
      (let [r (mod k 3)]
        (cond (= r 0) (let [sk (conj sk k)] (recur (inc k) sk (conj code k) (max depth (count sk))))
              (= r 1) (let [sk (conj (conj sk k) (inc k))] (recur (inc k) sk (conj code (- k)) (max depth (count sk))))
              :else (let [sk (if (> (count sk) 0) (pop sk) sk) sk (pop sk)] (recur (inc k) sk (conj code 0) depth))))
      [(count code) depth (count sk) n])))

;; HAND GATE H2 — THE STATE VECTOR as U3 §3 step 8 writes it: every instance takes st (F's values in key order, the
;; cells' contents in their slots, the last slot the return value), rebuilds F over it, and answers st'; every call
;; site reads its cells into a fresh st and writes them back. Keys :n :sk :code :depth :tag -> slots 0..4, slot 5 the value
(defn- ssize-sv [st]
  (let [a0 (nth st 0) a1 (nth st 1) a2 (nth st 2) a3 (nth st 3) a4 (nth st 4)
        F {:n a0 :sk (volatile! a1) :code (volatile! a2) :depth (volatile! a3) :tag a4}]
    (let [r (count @(:sk F))]
      (assoc st 1 @(:sk F) 2 @(:code F) 3 @(:depth F) 5 r))))
(defn- grew-sv [st]
  (let [a0 (nth st 0) a1 (nth st 1) a2 (nth st 2) a3 (nth st 3) a4 (nth st 4)
        F {:n a0 :sk (volatile! a1) :code (volatile! a2) :depth (volatile! a3) :tag a4}]
    (let [r (when (> (let [t (ssize-sv [(:n F) @(:sk F) @(:code F) @(:depth F) (:tag F) nil])]
                       (vreset! (:sk F) (nth t 1)) (vreset! (:code F) (nth t 2)) (vreset! (:depth F) (nth t 3)) (nth t 5))
                     @(:depth F))
              (vreset! (:depth F)
                       (let [t (ssize-sv [(:n F) @(:sk F) @(:code F) @(:depth F) (:tag F) nil])]
                         (vreset! (:sk F) (nth t 1)) (vreset! (:code F) (nth t 2)) (vreset! (:depth F) (nth t 3)) (nth t 5))))]
      (assoc st 1 @(:sk F) 2 @(:code F) 3 @(:depth F) 5 r))))
(defn- push-sv [st k]
  (let [a0 (nth st 0) a1 (nth st 1) a2 (nth st 2) a3 (nth st 3) a4 (nth st 4)
        F {:n a0 :sk (volatile! a1) :code (volatile! a2) :depth (volatile! a3) :tag a4}]
    (let [r (do (vswap! (:sk F) conj k)
                (let [t (grew-sv [(:n F) @(:sk F) @(:code F) @(:depth F) (:tag F) nil])]
                  (vreset! (:sk F) (nth t 1)) (vreset! (:code F) (nth t 2)) (vreset! (:depth F) (nth t 3)) (nth t 5)))]
      (assoc st 1 @(:sk F) 2 @(:code F) 3 @(:depth F) 5 r))))
(defn- spop-sv [st]
  (let [a0 (nth st 0) a1 (nth st 1) a2 (nth st 2) a3 (nth st 3) a4 (nth st 4)
        F {:n a0 :sk (volatile! a1) :code (volatile! a2) :depth (volatile! a3) :tag a4}]
    (let [r (vswap! (:sk F) pop)]
      (assoc st 1 @(:sk F) 2 @(:code F) 3 @(:depth F) 5 r))))
(defn- emit-sv [st op]
  (let [a0 (nth st 0) a1 (nth st 1) a2 (nth st 2) a3 (nth st 3) a4 (nth st 4)
        F {:n a0 :sk (volatile! a1) :code (volatile! a2) :depth (volatile! a3) :tag a4}]
    (let [r (vswap! (:code F) conj op)]
      (assoc st 1 @(:sk F) 2 @(:code F) 3 @(:depth F) 5 r))))
(defn- step-sv [st c]
  (let [a0 (nth st 0) a1 (nth st 1) a2 (nth st 2) a3 (nth st 3) a4 (nth st 4)
        F {:n a0 :sk (volatile! a1) :code (volatile! a2) :depth (volatile! a3) :tag a4}]
    ;; every call site written out (a closure over F would make F shared, which the rewrite never does)
    (let [r0 (mod c 3)
          r (cond (= r0 0)
                  (do (let [t (push-sv [(:n F) @(:sk F) @(:code F) @(:depth F) (:tag F) nil] c)]
                        (vreset! (:sk F) (nth t 1)) (vreset! (:code F) (nth t 2)) (vreset! (:depth F) (nth t 3)) (nth t 5))
                      (let [t (emit-sv [(:n F) @(:sk F) @(:code F) @(:depth F) (:tag F) nil] c)]
                        (vreset! (:sk F) (nth t 1)) (vreset! (:code F) (nth t 2)) (vreset! (:depth F) (nth t 3)) (nth t 5)))
                  (= r0 1)
                  (do (let [t (push-sv [(:n F) @(:sk F) @(:code F) @(:depth F) (:tag F) nil] c)]
                        (vreset! (:sk F) (nth t 1)) (vreset! (:code F) (nth t 2)) (vreset! (:depth F) (nth t 3)) (nth t 5))
                      (let [t (push-sv [(:n F) @(:sk F) @(:code F) @(:depth F) (:tag F) nil] (inc c))]
                        (vreset! (:sk F) (nth t 1)) (vreset! (:code F) (nth t 2)) (vreset! (:depth F) (nth t 3)) (nth t 5))
                      (let [t (emit-sv [(:n F) @(:sk F) @(:code F) @(:depth F) (:tag F) nil] (- c))]
                        (vreset! (:sk F) (nth t 1)) (vreset! (:code F) (nth t 2)) (vreset! (:depth F) (nth t 3)) (nth t 5)))
                  :else
                  (do (when (> (let [t (ssize-sv [(:n F) @(:sk F) @(:code F) @(:depth F) (:tag F) nil])]
                                 (vreset! (:sk F) (nth t 1)) (vreset! (:code F) (nth t 2)) (vreset! (:depth F) (nth t 3)) (nth t 5))
                               0)
                        (let [t (spop-sv [(:n F) @(:sk F) @(:code F) @(:depth F) (:tag F) nil])]
                          (vreset! (:sk F) (nth t 1)) (vreset! (:code F) (nth t 2)) (vreset! (:depth F) (nth t 3)) (nth t 5)))
                      (let [t (spop-sv [(:n F) @(:sk F) @(:code F) @(:depth F) (:tag F) nil])]
                        (vreset! (:sk F) (nth t 1)) (vreset! (:code F) (nth t 2)) (vreset! (:depth F) (nth t 3)) (nth t 5))
                      (let [t (emit-sv [(:n F) @(:sk F) @(:code F) @(:depth F) (:tag F) nil] 0)]
                        (vreset! (:sk F) (nth t 1)) (vreset! (:code F) (nth t 2)) (vreset! (:depth F) (nth t 3)) (nth t 5))))]
      (assoc st 1 @(:sk F) 2 @(:code F) 3 @(:depth F) 5 r))))
(defn h2-state-vector [n]
  (loop [k 0 st [n [] [] 0 :f nil]]
    (if (< k n)
      (recur (inc k) (step-sv st k))
      [(count (nth st 2)) (nth st 3) (count (nth st 1)) (nth st 0)])))

;; HAND GATE H3 — THE SPREAD: an instance takes the contents of the cells its effect row names (a read cell by value,
;; a written cell by value and answered back), persistent collections. One written cell answers bare, several a tuple
(defn- ssize-sp [sk] (count sk))
(defn- grew-sp [sk depth] (if (> (ssize-sp sk) depth) (ssize-sp sk) depth))
(defn- push-sp [sk depth k] (let [sk (conj sk k)] [sk (grew-sp sk depth)]))
(defn- spop-sp [sk] (pop sk))
(defn- emit-sp [code op] (conj code op))
(defn- step-sp [sk code depth c]
  (let [r (mod c 3)]
    (cond (= r 0) (let [t (push-sp sk depth c) sk (nth t 0) depth (nth t 1) code (emit-sp code c)] [sk code depth])
          (= r 1) (let [t (push-sp sk depth c) sk (nth t 0) depth (nth t 1)
                        t (push-sp sk depth (inc c)) sk (nth t 0) depth (nth t 1)
                        code (emit-sp code (- c))]
                    [sk code depth])
          :else (let [sk (if (> (ssize-sp sk) 0) (spop-sp sk) sk) sk (spop-sp sk) code (emit-sp code 0)] [sk code depth]))))
(defn h3-spread [n]
  (loop [k 0 sk [] code [] depth 0]
    (if (< k n)
      (let [t (step-sp sk code depth k)] (recur (inc k) (nth t 0) (nth t 1) (nth t 2)))
      [(count code) depth (count sk) n])))

;; HAND GATE H4 — THE SPREAD, OWNED: H3 with each collection a transient passed through its helpers (what a [:reuse i]
;; helper's in-place copy gives, U3 §3 step 7)
(defn- ssize-ow [sk] (count sk))
(defn- grew-ow [sk depth] (if (> (ssize-ow sk) depth) (ssize-ow sk) depth))
(defn- push-ow [sk depth k] (let [sk (conj! sk k)] [sk (grew-ow sk depth)]))
(defn- spop-ow [sk] (pop! sk))
(defn- emit-ow [code op] (conj! code op))
(defn- step-ow [sk code depth c]
  (let [r (mod c 3)]
    (cond (= r 0) (let [t (push-ow sk depth c) sk (nth t 0) depth (nth t 1) code (emit-ow code c)] [sk code depth])
          (= r 1) (let [t (push-ow sk depth c) sk (nth t 0) depth (nth t 1)
                        t (push-ow sk depth (inc c)) sk (nth t 0) depth (nth t 1)
                        code (emit-ow code (- c))]
                    [sk code depth])
          :else (let [sk (if (> (ssize-ow sk) 0) (spop-ow sk) sk) sk (spop-ow sk) code (emit-ow code 0)] [sk code depth]))))
(defn h4-spread-owned [n]
  (loop [k 0 sk (transient []) code (transient []) depth 0]
    (if (< k n)
      (let [t (step-ow sk code depth k)] (recur (inc k) (nth t 0) (nth t 1) (nth t 2)))
      [(count code) depth (count sk) n])))

;; HAND GATE H5 — THE SPREAD, OWNED, ONE ANSWER: H4 where no instance answers a tuple — the scalar cell (depth) is a
;; one-slot long-array the instances write, the collections are transients each answered bare by the one helper that
;; writes it (a helper that writes two collections is split by the caller)
(defn- grew-o1 [sk ^longs dp] (when (> (count sk) (aget dp 0)) (aset dp 0 (count sk))))
(defn- push-o1 [sk dp k] (let [sk (conj! sk k)] (grew-o1 sk dp) sk))
(defn- step-sk-o1 [sk dp c]
  (let [r (mod c 3)]
    (cond (= r 0) (push-o1 sk dp c)
          (= r 1) (push-o1 (push-o1 sk dp c) dp (inc c))
          :else (pop! (if (> (count sk) 0) (pop! sk) sk)))))
(defn- step-code-o1 [code c]
  (let [r (mod c 3)] (conj! code (cond (= r 0) c (= r 1) (- c) :else 0))))
(defn h5-one-answer [n]
  (let [dp (long-array 1)]
    (loop [k 0 sk (transient []) code (transient [])]
      (if (< k n)
        (recur (inc k) (step-sk-o1 sk dp k) (step-code-o1 code k))
        [(count code) (aget dp 0) (count sk) n]))))

;; HAND GATE H6 — THE OWNED CELL: the state stays what modi builds (a constructor's map of cells, one block a cell,
;; built once a state), every helper keeps its name's arity and its statements' order; a cell every write of which is a
;; linear update (conj / pop through vswap!) holds its collection as a transient, updated in place
(defn- new-st-oc [n] {:n n :sk (volatile! (transient [])) :code (volatile! (transient [])) :depth (volatile! 0)})
(defn- ssize-oc [F] (count @(:sk F)))
(defn- grew-oc [F] (when (> (ssize-oc F) @(:depth F)) (vreset! (:depth F) (ssize-oc F))))
(defn- push-oc [F k] (vswap! (:sk F) conj! k) (grew-oc F))
(defn- spop-oc [F] (vswap! (:sk F) pop!))
(defn- emit-oc [F op] (vswap! (:code F) conj! op))
(defn- step-oc [F c]
  (let [r (mod c 3)]
    (cond (= r 0) (do (push-oc F c) (emit-oc F c))
          (= r 1) (do (push-oc F c) (push-oc F (inc c)) (emit-oc F (- c)))
          :else (do (when (> (ssize-oc F) 0) (spop-oc F)) (spop-oc F) (emit-oc F 0)))))
(defn h6-owned-cell [n]
  (let [F (assoc (new-st-oc n) :tag :f)]
    (loop [k 0] (when (< k n) (step-oc F k) (recur (inc k))))
    [(count @(:code F)) @(:depth F) (ssize-oc F) (:n F)]))
;; H6b — H6 with each cell update spelled (vreset! c (op @c …)), which is what Clojure's vswap! macro expands to: it
;; separates what vswap! itself costs on a heap cell (r-vol: 1.6 µs and 1.6 blocks a (vswap! v + i)) from what owning
;; the cell's content saves
(defn- ssize-ob [F] (count @(:sk F)))
(defn- grew-ob [F] (when (> (ssize-ob F) @(:depth F)) (vreset! (:depth F) (ssize-ob F))))
(defn- push-ob [F k] (let [c (:sk F)] (vreset! c (conj! @c k))) (grew-ob F))
(defn- spop-ob [F] (let [c (:sk F)] (vreset! c (pop! @c))))
(defn- emit-ob [F op] (let [c (:code F)] (vreset! c (conj! @c op))))
(defn- step-ob [F c]
  (let [r (mod c 3)]
    (cond (= r 0) (do (push-ob F c) (emit-ob F c))
          (= r 1) (do (push-ob F c) (push-ob F (inc c)) (emit-ob F (- c)))
          :else (do (when (> (ssize-ob F) 0) (spop-ob F)) (spop-ob F) (emit-ob F 0)))))
(defn h6b-owned-cell-vreset [n]
  (let [F (assoc (new-st-oc n) :tag :f)]
    (loop [k 0] (when (< k n) (step-ob F k) (recur (inc k))))
    [(count @(:code F)) @(:depth F) (ssize-ob F) (:n F)]))
;; the same spelling with PERSISTENT contents: what the vswap! spelling alone is worth on today's modi shape
(defn- ssize-pb [F] (count @(:sk F)))
(defn- grew-pb [F] (when (> (ssize-pb F) @(:depth F)) (vreset! (:depth F) (ssize-pb F))))
(defn- push-pb [F k] (let [c (:sk F)] (vreset! c (conj @c k))) (grew-pb F))
(defn- spop-pb [F] (let [c (:sk F)] (vreset! c (pop @c))))
(defn- emit-pb [F op] (let [c (:code F)] (vreset! c (conj @c op))))
(defn- step-pb [F c]
  (let [r (mod c 3)]
    (cond (= r 0) (do (push-pb F c) (emit-pb F c))
          (= r 1) (do (push-pb F c) (push-pb F (inc c)) (emit-pb F (- c)))
          :else (do (when (> (ssize-pb F) 0) (spop-pb F)) (spop-pb F) (emit-pb F 0)))))
(defn modi-vreset-persistent [n]
  (let [F (assoc (new-st n) :tag :f)]
    (loop [k 0] (when (< k n) (step-pb F k) (recur (inc k))))
    [(count @(:code F)) @(:depth F) (ssize-pb F) (:n F)]))
;; modi-literal with every helper ONE body form: push* is the only helper of the shape with two, and THE SEEN CALLEE
;; reads a unit defn of one body form (analyzer.vs f6-row-defn-parts :10432), so modi-literal passes F bare to push* and
;; the let is refused. Here push*'s two statements sit in a do — what the literal state gives once ESC inlines the chain
(defn- push-d [F k] (do (vswap! (:sk F) conj k) (grew F)))
(defn- step-d [F c]
  (let [r (mod c 3)]
    (cond (= r 0) (do (push-d F c) (emit F c))
          (= r 1) (do (push-d F c) (push-d F (inc c)) (emit F (- c)))
          :else (do (when (> (ssize F) 0) (spop F)) (spop F) (emit F 0)))))
(defn modi-literal-do [n]
  (let [F {:n n :sk (volatile! []) :code (volatile! []) :depth (volatile! 0) :tag :f}]
    (loop [k 0] (when (< k n) (step-d F k) (recur (inc k))))
    [(count @(:code F)) @(:depth F) (ssize F) (:n F)]))
;; H7 — H6 with the state a map LITERAL in the let (what THE CONSTRUCTOR SEEN hands ESC)
(defn h7-owned-cell-literal [n]
  (let [F {:n n :sk (volatile! (transient [])) :code (volatile! (transient [])) :depth (volatile! 0) :tag :f}]
    (loop [k 0] (when (< k n) (step-oc F k) (recur (inc k))))
    [(count @(:code F)) @(:depth F) (ssize-oc F) (:n F)]))

;; ── past ESC's reach (u3_cell_map_test.vs): a helper holding a loop, a chain six deep, a recursive helper
(defn- emit-n [F x k] (loop [j 0] (when (< j k) (vswap! (:code F) conj x) (recur (inc j)))))
(defn q-loop-helper [n] (let [F {:code (volatile! [])}] (dotimes [i n] (emit-n F i 2)) (count @(:code F))))
(defn- h6 [F x] (vswap! (:code F) conj x))
(defn- h5 [F x] (h6 F x))
(defn- h4 [F x] (h5 F x))
(defn- h3 [F x] (h4 F x))
(defn- h2 [F x] (h3 F x))
(defn- h1 [F x] (h2 F x))
(defn q-deep [n] (let [F {:code (volatile! [])}] (dotimes [i n] (h1 F i)) (count @(:code F))))
(defn- emit-rec [F k] (when (> k 0) (vswap! (:code F) conj k) (emit-rec F (dec k))))
(defn q-rec [n] (let [F {:code (volatile! [])}] (dotimes [i n] (emit-rec F 2)) (count @(:code F))))
(defn r-loop-helper [n] (let [F {:code (volatile! [])} g (fn [] F)] (dotimes [i n] (emit-n F i 2)) [(count @(:code F)) (some? (g))]))
(defn r-deep [n] (let [F {:code (volatile! [])} g (fn [] F)] (dotimes [i n] (h1 F i)) [(count @(:code F)) (some? (g))]))
(defn r-rec [n] (let [F {:code (volatile! [])} g (fn [] F)] (dotimes [i n] (emit-rec F 2)) [(count @(:code F)) (some? (g))]))
;; the three by THE OWNED CELL, by hand (group `past`): the cell stays and holds a transient; each helper's instance is
;; the helper, its `(vswap! c conj x)` spelled `(vreset! c (conj! @c x))`; the let's final read seals it
(defn- emit-n-oc [F x k] (loop [j 0] (when (< j k) (let [c (:code F)] (vreset! c (conj! @c x))) (recur (inc j)))))
(defn h-loop-helper [n] (let [F {:code (volatile! (transient []))}] (dotimes [i n] (emit-n-oc F i 2)) (count (persistent! @(:code F)))))
(defn- h6-oc [F x] (let [c (:code F)] (vreset! c (conj! @c x))))
(defn- h5-oc [F x] (h6-oc F x))
(defn- h4-oc [F x] (h5-oc F x))
(defn- h3-oc [F x] (h4-oc F x))
(defn- h2-oc [F x] (h3-oc F x))
(defn- h1-oc [F x] (h2-oc F x))
(defn h-deep [n] (let [F {:code (volatile! (transient []))}] (dotimes [i n] (h1-oc F i)) (count (persistent! @(:code F)))))
(defn- emit-rec-oc [F k] (when (> k 0) (let [c (:code F)] (vreset! c (conj! @c k))) (emit-rec-oc F (dec k))))
(defn h-rec [n] (let [F {:code (volatile! (transient []))}] (dotimes [i n] (emit-rec-oc F 2)) (count (persistent! @(:code F)))))

;; ── the in-place rows (u3_in_place_test.vs)
(defn floor-t [n] (loop [i 0 v (transient [])] (if (< i n) (recur (inc i) (conj! v i)) (count (persistent! v)))))
(defn lit-seed [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v))))   ;; ZH's own shape (the scoreboard's vec-conj)
(defn empty-acc [] [])
(defn build [n] (loop [i 0 v (empty-acc)] (if (< i n) (recur (inc i) (conj v i)) (count v))))
(defn add3 [v i] (conj (conj (conj v i) (inc i)) (+ i 2)))
(defn build3 [n] (loop [i 0 v []] (if (< i n) (recur (+ i 3) (add3 v i)) (count v))))
(defn build3-hand [n]   ;; the hand gate: add3's body in place on a transient
  (loop [i 0 v (transient [])] (if (< i n) (recur (+ i 3) (conj! (conj! (conj! v i) (inc i)) (+ i 2))) (count (persistent! v)))))
(defn put [mm i] (assoc mm (mod i 40) i))
(defn supersede-user [n] (loop [i 0 mm {}] (if (< i n) (recur (inc i) (put mm i)) (count mm))))
(defn supersede-core [n] (loop [i 0 mm {}] (if (< i n) (recur (inc i) (assoc mm (mod i 40) i)) (count mm))))
;; ── the scoreboard's unit-3 rows (test/perf/scoreboard/prim_rows.clj:39-42, PLAN §8 row 3) beside their hand floors:
;; is the row's update already in place on this pair? (vec-conj is lit-seed above, its floor floor-t)
(defn sb-map-assoc [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (rem i 1000) i)) (count m))))
(defn sb-map-assoc-floor [n] (loop [i 0 m (transient {})] (if (< i n) (recur (inc i) (assoc! m (rem i 1000) i)) (count (persistent! m)))))
(def v1000 (vec (range 1000)))
(defn sb-vec-assoc [n v] (loop [i 0 v v] (if (< i n) (recur (inc i) (assoc v (rem i 1000) i)) (count v))))
(defn sb-vec-assoc-floor [n v] (loop [i 0 v (transient v)] (if (< i n) (recur (inc i) (assoc! v (rem i 1000) i)) (count (persistent! v)))))
;; the same updates through a user fn: what unit 3 is asked to move
(defn put1000 [m i] (assoc m (rem i 1000) i))
(defn sb-map-assoc-user [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (put1000 m i)) (count m))))
(defn push1 [v i] (conj v i))
(defn sb-vec-conj-user [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (push1 v i)) (count v))))
(def x3 (byte-array 3))
(defn mk-pair [a b] [a b])
(defn reads-pair [p] (+ (count p) (count (nth p 1))))
(defn drop-user [n] (loop [i 0 s 0] (if (< i n) (let [p (mk-pair i x3)] (recur (inc i) (+ s (reads-pair p)))) s)))
(defn drop-core [n] (loop [i 0 s 0] (if (< i n) (let [p [i x3]] (recur (inc i) (+ s (+ (count p) (count (nth p 1)))))) s)))

(let [args *command-line-args*
      g (or (first args) "all")
      sc (if (second args) (parse-long (second args)) 1)
      on? (fn [k] (or (= g "all") (str/includes? (str "," g ",") (str "," k ","))))]
  (when (on? "arch")
    (row "q-vol" q-vol 10000 (quot 2000000 sc))
    (row "r-vol(captured)" r-vol 10000 (quot 2000000 sc))
    (row "q-cellmap" q-cellmap 10000 (quot 2000000 sc))
    (row "v1(carried-loop,coll)" v1 10000 (quot 1000000 sc))
    (row "v7(dotimes,coll)" v7 10000 (quot 1000000 sc))
    (row "r-v7(captured)" r-v7 10000 (quot 1000000 sc))
    (row "mb7(cell-map,helper)" mb7 10000 (quot 1000000 sc)))
  (when (on? "modi")
    (row "modi-shape(constructor)" modi-shape 10000 (quot 300000 sc))
    (row "modi-captured" modi-captured 10000 (quot 300000 sc))
    (row "modi-literal" modi-literal 10000 (quot 300000 sc))
    (row "H1-floor" h1-floor 10000 (quot 300000 sc))
    (row "H1-persistent" h1-persistent 10000 (quot 300000 sc))
    (row "H2-state-vector" h2-state-vector 10000 (quot 300000 sc))
    (row "H3-spread" h3-spread 10000 (quot 300000 sc))
    (row "H4-spread-owned" h4-spread-owned 10000 (quot 300000 sc))
    (row "H5-one-answer" h5-one-answer 10000 (quot 300000 sc))
    (row "H6-owned-cell" h6-owned-cell 10000 (quot 300000 sc))
    (row "H7-owned-cell-literal" h7-owned-cell-literal 10000 (quot 300000 sc)))
  (when (on? "cell")
    (row "modi-shape(constructor)" modi-shape 10000 (quot 300000 sc))
    (row "modi-literal-do" modi-literal-do 10000 (quot 300000 sc))
    (row "modi-vreset-persistent" modi-vreset-persistent 10000 (quot 300000 sc))
    (row "H6-owned-cell" h6-owned-cell 10000 (quot 300000 sc))
    (row "H6b-owned-cell-vreset" h6b-owned-cell-vreset 10000 (quot 300000 sc)))
  (when (on? "modi")
    (row "q-loop-helper" q-loop-helper 10000 (quot 300000 sc))
    (row "r-loop-helper" r-loop-helper 10000 (quot 300000 sc))
    (row "q-deep" q-deep 10000 (quot 300000 sc))
    (row "r-deep" r-deep 10000 (quot 300000 sc))
    (row "q-rec" q-rec 10000 (quot 300000 sc))
    (row "r-rec" r-rec 10000 (quot 300000 sc)))
  (when (on? "past")
    (row "q-loop-helper" q-loop-helper 10000 (quot 300000 sc))
    (row "H-loop-helper(owned-cell)" h-loop-helper 10000 (quot 300000 sc))
    (row "q-deep" q-deep 10000 (quot 300000 sc))
    (row "H-deep(owned-cell)" h-deep 10000 (quot 300000 sc))
    (row "q-rec" q-rec 10000 (quot 300000 sc))
    (row "H-rec(owned-cell)" h-rec 10000 (quot 300000 sc)))
  (when (on? "sb")
    (row "sb-vec-conj" lit-seed 10000 (quot 1000000 sc))
    (row "sb-vec-conj-floor" floor-t 10000 (quot 1000000 sc))
    (row "sb-vec-conj-user" sb-vec-conj-user 10000 (quot 1000000 sc))
    (row "sb-map-assoc" sb-map-assoc 10000 (quot 1000000 sc))
    (row "sb-map-assoc-floor" sb-map-assoc-floor 10000 (quot 1000000 sc))
    (row "sb-map-assoc-user" sb-map-assoc-user 10000 (quot 1000000 sc))
    (row "sb-vec-assoc" #(sb-vec-assoc % v1000) 10000 (quot 1000000 sc))
    (row "sb-vec-assoc-floor" #(sb-vec-assoc-floor % v1000) 10000 (quot 1000000 sc)))
  (when (on? "inplace")
    (row "floor(transient)" floor-t 10000 (quot 1000000 sc))
    (row "lit-seed(ZH)" lit-seed 10000 (quot 1000000 sc))
    (row "build(fresh-call-seed)" build 10000 (quot 1000000 sc))
    (row "build3(fbip-helper)" build3 10002 (quot 999999 sc))
    (row "build3-hand" build3-hand 10002 (quot 999999 sc))
    (row "supersede-user" supersede-user 10000 (quot 1000000 sc))
    (row "supersede-core" supersede-core 10000 (quot 1000000 sc))
    (row "drop-user" drop-user 10000 (quot 1000000 sc))
    (row "drop-core" drop-core 10000 (quot 1000000 sc)))
  (println "U3ROWS done" g))
