;; escape_analysis_test.vs — ESC (analyzer.vs, 2026-12-06): THE UNSHARED CELL for volatiles, THE CARRIED LOOP, THE CELL
;; MAP and THE SEEN CALLEE (docs/escape-analysis-ARCHAEOLOGY.md). A cell only its own frame touches is loop locals; a map
;; of cells read only by its keys is its cells; a unit defn handed the map is its body. The answers are Clojure's whether
;; a let qualifies or not. NEGATIVE: a cell another thread, an atom, a closure or an unseen callee can reach keeps the
;; cell and its compare-and-set — the concurrent cases lose an update if it did not (2,000 increments must read 2,000).
(ns escape-analysis-test
  (:require [clojure.test :refer [deftest is testing]]))

;; ── qualifying
(defn- emit! [F x] (vswap! (:code F) conj x))
(defn- note! [F] (vswap! (:n F) inc))
(defn q-modi [n]   ;; modi.vs's shape: function state as a map of volatiles, written through helpers
  (let [F {:code (volatile! []) :n (volatile! 0)}]
    (loop [i 0] (if (< i n) (do (emit! F (bit-and i 255)) (note! F) (recur (inc i))) [(count @(:code F)) @(:n F)]))))
(defn q-vol [n] (let [v (volatile! 0)] (dotimes [i n] (vswap! v + i)) @v))
(defn q-vreset [n] (let [v (volatile! 0)] (dotimes [i n] (vreset! v (+ @v i))) @v))
(defn q-vloop [n] (let [v (volatile! [])] (loop [i 0] (if (< i n) (do (vswap! v conj i) (recur (inc i))) (count @v)))))
(defn q-vcond [n] (let [v (volatile! 0)] (loop [i 0] (cond (= i n) @v (odd? i) (do (vswap! v + i) (recur (inc i))) :else (recur (inc i))))))
(defn q-atom-loop [n] (let [a (atom 0)] (loop [i 0] (when (< i n) (swap! a + i) (recur (inc i)))) @a))
(defn q-cellmap-direct [n] (let [S {:sum (volatile! 0) :cnt (volatile! 0)}] (dotimes [i n] (vswap! (:sum S) + i) (vswap! (:cnt S) inc)) [@(:sum S) @(get S :cnt)]))
;; ── collection cells: the carried cell is ZH's owned loop accumulator (a transient), and the snapshots stay persistent
(defn q-vdot [n] (let [v (volatile! [])] (dotimes [i n] (vswap! v conj i)) (count @v)))
(defn q-vseed [n] (let [xs [1 2] v (volatile! xs)] (dotimes [i n] (vswap! v conj i)) [xs @v]))   ;; the seed is not written
(defn q-vsnap [n] (let [v (volatile! [])] (loop [i 0 acc []] (if (< i n) (do (vswap! v conj i) (recur (inc i) (conj acc @v))) [acc @v]))))
(defn q-vmap [n] (let [v (volatile! {})] (dotimes [i n] (vswap! v assoc (mod i 7) i)) @v))
(defn- emit-c! [F x] (vswap! (:code F) conj x))
(defn q-mb7 [n] (let [F {:code (volatile! []) :sk (volatile! [])}] (loop [i 0] (if (< i n) (do (emit-c! F (bit-and i 255)) (recur (inc i))) (count @(:code F))))))
(defn r-vfuture [n] (let [v (volatile! []) f (future (count @v))] (dotimes [i n] (vswap! v conj i)) @f (count @v)))
(defn r-vcaptured [n] (let [v (volatile! []) g (fn [] (count @v))] (dotimes [i n] (vswap! v conj i)) (g)))
(defn r-vescape [n] (let [v (volatile! []) h (atom nil)] (reset! h v) (dotimes [i n] (vswap! v conj i)) [(count @v) (count @@h)]))
;; ── try, case, a loop statement (ESC, step c)
(defn q-try [n] (let [v (volatile! 0)] (try (dotimes [i n] (vswap! v + i)) @v (catch Exception e -1))))
(defn q-try-modi [n] (let [F {:code (volatile! []) :n (volatile! 0)}]
                       (try (loop [k 0] (when (< k n) (emit! F k) (note! F) (recur (inc k)))) [(count @(:code F)) @(:n F)]
                            (catch Exception e :refused))))
(defn q-case [n] (let [v (volatile! 0)] (dotimes [i n] (case (mod i 3) 0 (vswap! v + i) 1 (vswap! v inc) nil)) @v))
(defn q-case-tail [n] (let [v (volatile! 0)] (loop [i 0] (case (if (< i n) 1 0) 1 (do (vswap! v + i) (recur (inc i))) @v))))
(defn q-loop-stmt [n] (let [v (volatile! [])] (loop [i 0] (when (< i n) (vswap! v conj i) (recur (inc i)))) (count @v)))
(defn q-loop-stmt2 [n] (let [a (atom 0) b (volatile! [])] (loop [i 0] (if (< i n) (do (swap! a + i) (vswap! b conj i) (recur (inc i))) :done)) [@a (count @b)]))
(defn q-cond [n] (let [v (volatile! 0)] (dotimes [i n] (let [k (mod i 3)] (cond (= k 0) (vswap! v + i) (= k 1) (vswap! v inc) :else nil))) @v))
(defn q-exit-let [n] (let [v (volatile! 0)] (dotimes [i n] (vswap! v + i)) (let [r @v] (* 2 r))))
(defn q-mb7-direct [n] (let [F {:code (volatile! []) :sk (volatile! [])}] (loop [i 0] (if (< i n) (do (vswap! (:code F) conj (bit-and i 255)) (recur (inc i))) (count @(:code F))))))
;; NEGATIVE: the catch reads the cell (its partial writes must be seen), a case arm hands the atom to a future
(defn r-try-catch [n] (let [v (volatile! 0)] (try (dotimes [i n] (vswap! v + i)) (throw (ex-info "boom" {})) (catch Exception e @v))))
(defn r-case-future [n] (let [a (atom 0)] (case n 5 @(future (swap! a inc)) nil) (swap! a inc) @a))
(defn r-loop-future [n] (let [a (atom 0)] (loop [i 0] (when (< i n) @(future (swap! a inc)) (recur (inc i)))) @a))
(defn r-cond-future [n] (let [a (atom 0)] (cond (= n 5) @(future (swap! a inc)) :else nil) (swap! a inc) @a))
;; a cell map's seen callee whose second param is named as the map: inlined with every param renamed first, (bump-at F i)
;; is (vswap! (:c F) + i) — substituted in order, the map's name would meet the param F and read (:c i)
(defn- bump-at [k F] (vswap! (:c k) + F))
(defn q-param-named-cell [n] (let [F {:c (volatile! 0)}] (dotimes [i n] (bump-at F i)) @(:c F)))
(defn- hand-off [F] @(future (vswap! (:c F) inc)))
(defn r-param-handoff [n] (let [F {:c (volatile! 0)}] (dotimes [_ n] (hand-off F)) @(:c F)))   ;; inlined, F goes to a future
(defn q-read-thru [n] (let [v (volatile! 0)] (dotimes [i n] (vswap! v + i)) (if (when (> @v 0) (and true (pos? @v))) (let [x @v] (+ x 1)) 0)))
(defn r-read-thru-fn [n] (let [v (volatile! 0)] (dotimes [i n] (vswap! v + i)) (if (pos? @v) ((fn [] (+ @v 1))) 0)))   ;; a fn under the if
(defn r-exit-future [n] (let [a (atom 0)] (swap! a inc) (let [f (future (swap! a inc))] @f @a)))
;; ── refused: the cell is observable, so it stays a cell
(defn r-future [n] (let [a (atom 0) f (future (dotimes [_ n] (swap! a inc)))] (dotimes [_ n] (swap! a inc)) @f @a))
(defn r-stored [n] (let [a (atom 0) h (atom nil)] (reset! h a) (dotimes [i n] (swap! a + i)) [@a @@h]))
(defn r-captured [n] (let [v (volatile! 0) g (fn [] @v)] (dotimes [i n] (vswap! v + i)) (g)))
(defn r-map-escapes [n] (let [F {:c (volatile! 0)}] (dotimes [i n] (vswap! (:c F) + i)) [@(:c F) (count (keys F))]))
(defn r-map-to-agent [n] (let [F {:c (atom 0)} ag (agent nil)] (send ag (fn [_] (dotimes [_ n] (swap! (:c F) inc)))) (dotimes [_ n] (swap! (:c F) inc)) (await ag) @(:c F)))
(defn- opaque [m] (vals m))
(defn r-unseen-callee [n] (let [F {:c (volatile! 0)}] (dotimes [i n] (vswap! (:c F) + i)) (opaque F) @(:c F)))
(defn r-kind [n] (let [v (volatile! 0)] (dotimes [i n] (swap! v + i)) @v))   ;; swap! of a volatile: written as is

(def cases
  [["q-modi" #(q-modi 1000) [1000 1000]] ["q-vol" #(q-vol 100) 4950] ["q-vreset" #(q-vreset 100) 4950]
   ["q-vloop" #(q-vloop 50) 50] ["q-vcond" #(q-vcond 10) 25] ["q-atom-loop" #(q-atom-loop 100) 4950]
   ["q-cellmap-direct" #(q-cellmap-direct 10) [45 10]]
   ["r-future" #(r-future 1000) 2000] ["r-stored" #(r-stored 100) [4950 4950]] ["r-captured" #(r-captured 100) 4950]
   ["r-map-escapes" #(r-map-escapes 10) [45 1]] ["r-map-to-agent" #(r-map-to-agent 1000) 2000]
   ["r-unseen-callee" #(r-unseen-callee 10) 45] ["r-kind" #(r-kind 10) 45]
   ["q-vdot" #(q-vdot 100) 100] ["q-vseed" #(q-vseed 3) [[1 2] [1 2 0 1 2]]]
   ["q-vsnap" #(q-vsnap 3) [[[0] [0 1] [0 1 2]] [0 1 2]]] ["q-vmap" #(q-vmap 10) {0 7 1 8 2 9 3 3 4 4 5 5 6 6}]
   ["q-mb7" #(q-mb7 1000) 1000] ["r-vfuture" #(r-vfuture 100) 100] ["r-vcaptured" #(r-vcaptured 100) 100]
   ["r-vescape" #(r-vescape 100) [100 100]]
   ["q-try" #(q-try 100) 4950] ["q-try-modi" #(q-try-modi 100) [100 100]] ["q-case" #(q-case 10) 21]
   ["q-case-tail" #(q-case-tail 10) 45] ["q-loop-stmt" #(q-loop-stmt 10) 10] ["q-loop-stmt2" #(q-loop-stmt2 10) [45 10]]
   ["r-try-catch" #(r-try-catch 100) 4950] ["r-case-future" #(r-case-future 5) 2] ["r-loop-future" #(r-loop-future 10) 10]
   ["q-cond" #(q-cond 10) 21] ["r-cond-future" #(r-cond-future 5) 2]
   ["q-exit-let" #(q-exit-let 100) 9900] ["q-mb7-direct" #(q-mb7-direct 1000) 1000] ["r-exit-future" #(r-exit-future 1) 2]
   ["q-param-named-cell" #(q-param-named-cell 10) 45] ["r-param-handoff" #(r-param-handoff 10) 10]
   ["q-read-thru" #(q-read-thru 10) 46] ["r-read-thru-fn" #(r-read-thru-fn 10) 46]])

(deftest every-shape-answers-clojures
  (doseq [[nm f want] cases]
    (testing nm (is (= want (f))))))

(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

;; a qualifying volatile writes no cell: 10,000 writes make fewer blocks than a hundred cell writes would
(deftest an-unshared-volatile-builds-nothing-a-write
  (let [[r n] (allocs #(q-vol 10000))] (is (= 49995000 r)) (is (< n 100)))
  (let [[r n] (allocs #(q-cellmap-direct 10000))] (is (= [49995000 10000] r)) (is (< n 100))))
;; NEGATIVE: the captured volatile keeps its cell — its writes cost blocks the local's do not
(deftest a-shared-volatile-keeps-its-cell
  (let [[r1 n1] (allocs #(q-vol 10000))
        [r2 n2] (allocs #(r-captured 10000))]
    (is (= r1 r2 49995000))
    (is (> n2 n1))))

;; a carried collection cell is a transient: 10,000 conj build far fewer blocks than the persistent path (~5 a conj on the
;; shipped builder, 51,194 for q-vloop 10,000); a captured one keeps its cell and its persistent conj
(deftest a-collection-cell-is-a-transient
  (let [[r n] (allocs #(q-vdot 10000))] (is (= 10000 r)) (is (< n 20000) (str "q-vdot 10000 allocs " n)))
  ;; q-mb7 through its seen callee emit-c!, whose param shares the cell map's name F (ESC, 2026-12-07; 51,199 on the
  ;; shipped builder)
  (let [[r n] (allocs #(q-mb7 10000))] (is (= 10000 r)) (is (< n 20000) (str "q-mb7 10000 allocs " n))))
(deftest a-shared-collection-cell-stays-persistent
  (let [[r1 n1] (allocs #(q-vdot 10000))
        [r2 n2] (allocs #(r-vcaptured 10000))]
    (is (= r1 r2 10000))
    (is (> n2 n1))))

;; try / case / a loop statement keep the cell out of the heap: their writes build what a loop-local does
(deftest try-case-and-loop-statements-are-local
  (let [[r1 n1] (allocs #(q-try 10000))
        [r2 n2] (allocs #(q-case 9999))]
    (is (= 49995000 r1)) (is (< n1 100))
    (is (= 16661667 r2)) (is (< n2 100))))

;; a cond statement and a loop statement keep the cell out of the heap too: the cond's pairs are if statements, a
;; core-qualified loop head is loop (ESC, 2026-12-07); a carried vector cell is a transient, as q-vdot's is
(deftest cond-and-loop-statements-are-local
  (let [[r1 n1] (allocs #(q-cond 9999))
        [r2 n2] (allocs #(q-loop-stmt 10000))]
    (is (= 16661667 r1)) (is (< n1 100) (str "q-cond 9999 allocs " n1))
    (is (= 10000 r2)) (is (< n2 20000) (str "q-loop-stmt 10000 allocs " n2))))

;; a let as the frame's value is walked as a tail (ESC, 2026-12-07): its reads of the cell are the local, and a cell map
;; whose rewrite ends in a let keeps its cells as locals
(deftest a-let-exit-is-local
  (let [[r1 n1] (allocs #(q-exit-let 10000))
        [r2 n2] (allocs #(q-mb7-direct 10000))]
    (is (= 99990000 r1)) (is (< n1 100) (str "q-exit-let 10000 allocs " n1))
    (is (= 10000 r2)) (is (< n2 20000) (str "q-mb7-direct 10000 allocs " n2))))

;; a seen callee whose param is named as the call site's cell inlines: the params are renamed before the arguments go in
(deftest a-callee-param-named-as-the-cell-inlines
  (let [[r n] (allocs #(q-param-named-cell 10000))] (is (= 49995000 r)) (is (< n 100) (str "q-param-named-cell 10000 allocs " n)))
  ;; NEGATIVE: inlined, the callee hands the cell to a future — the cell stays
  (is (= 100 (r-param-handoff 100))))

;; a read under if / when / and / let reads the local (ESC, 2026-12-07): the cell is a local, its writes no blocks
(deftest a-read-under-if-and-let-is-local
  (let [[r1 n1] (allocs #(q-read-thru 10000))
        [r2 n2] (allocs #(r-read-thru-fn 10000))]
    (is (= 49995001 r1)) (is (< n1 100) (str "q-read-thru 10000 allocs " n1))
    ;; NEGATIVE: a fn under the if captures the cell — it stays a cell, its writes cost blocks
    (is (= 49995001 r2)) (is (> n2 n1))))
;; clojure.test's is reads a cell where it stands: the let is rewritten and the assertion sees the local's value
(deftest an-is-reads-the-local
  (let [a (atom 0)]
    (dotimes [i 100] (swap! a + i))
    (is (= 4950 @a))))

;; ── remediation, 2026-12-08 (the museum c16 gap analysis)
;; G1 THE BOUND IN PLACE: a range / dotimes bound that is a local is compared where it stands; one read from a cell is
;; snapshotted first — the loop writes the cell, the bound must not move
(defn q-range-param [n] (let [a (atom 0)] (doseq [i (range n)] (swap! a + i)) @a))
(defn q-range-local [n] (let [m (* 2 n) a (atom 0)] (doseq [i (range m)] (swap! a + i)) @a))
(defn q-range-from [n] (let [s 2 a (atom 0)] (doseq [i (range s n)] (swap! a + i)) @a))
(defn r-range-cell [n] (let [a (atom n)] (doseq [i (range @a)] (swap! a inc)) @a))
(defn r-dotimes-cell [n] (let [a (atom n)] (dotimes [i @a] (swap! a inc)) @a))
;; G2: a fused reduce's fallback `((deref (var reduce)) + @a)` reads the cell in place
(defn q-reduce-read [n] (let [hits (atom [])] (dotimes [i n] (swap! hits conj i)) (reduce + @hits)))
(defn r-reduce-captured [n] (let [hits (atom []) g (fn [] (count @hits))] (dotimes [i n] (swap! hits conj i)) [(g) (reduce + @hits)]))
;; G3: a carried map cell updated through (fnil + 0) is a transient; a record or a map with metadata keeps its kind
(defn q-map-update [n] (let [acc (atom {})] (doseq [i (range n)] (swap! acc update (mod i 7) (fnil + 0) i)) @acc))
(defn r-map-update-captured [n] (let [acc (atom {}) g (fn [] (count @acc))] (doseq [i (range n)] (swap! acc update (mod i 7) (fnil + 0) i)) [(g) @acc]))
(defn q-map-meta [n] (let [acc (atom (with-meta {} {:m 1}))] (dotimes [i n] (swap! acc assoc i i)) [(count @acc) (meta @acc)]))
(defrecord EscP [x])
(defn q-map-record [n] (let [acc (atom (->EscP 0))] (dotimes [i n] (swap! acc update :x + i)) [(record? @acc) (:x @acc)]))
(defn q-p9-map-seed [m n] (loop [i 0 acc m] (if (< i n) (recur (inc i) (assoc acc i i)) [(count acc) (meta acc) (count m)])))

(deftest the-remediation-answers-clojures
  (is (= 4950 (q-range-param 100)))
  (is (= 19900 (q-range-local 100)))
  (is (= 4949 (q-range-from 100)))
  (is (= 10 (r-range-cell 5)))
  (is (= 10 (r-dotimes-cell 5)))
  (is (= 4950 (q-reduce-read 100)))
  (is (= [100 4950] (r-reduce-captured 100)))
  (is (= {0 196 1 154 2 161 3 168 4 175 5 182 6 189} (q-map-update 50)))
  (is (= [7 {0 196 1 154 2 161 3 168 4 175 5 182 6 189}] (r-map-update-captured 50)))
  (is (= [10 {:m 1}] (q-map-meta 10)))
  (is (= [true 45] (q-map-record 10)))
  (is (= [10 {:k 1} 0] (q-p9-map-seed (with-meta {} {:k 1}) 10)))
  (is (= [10 nil 1] (q-p9-map-seed {:a 1} 9))))

;; the read-through and the in-place map build fewer blocks than their captured twins
(deftest the-remediation-builds-in-place
  (let [[r1 n1] (allocs #(q-reduce-read 10000))
        [r2 n2] (allocs #(r-reduce-captured 10000))]
    (is (= 49995000 r1)) (is (= [10000 49995000] r2))
    (is (< n1 20000) (str "q-reduce-read 10000 allocs " n1)) (is (> n2 n1)))
  (let [[r1 n1] (allocs #(q-map-update 10000))
        [r2 n2] (allocs #(r-map-update-captured 10000))]
    (is (= r1 (second r2)))
    (is (< (* 2 n1) n2) (str "q-map-update 10000 allocs " n1 " captured " n2))))
