;; vs-test-timeout: 300
;; gaps: TS-U3.5 TS-U3.6 TS-U3.9
(ns ts-u3-cell-map-test
  "Unit 3's done bar (docs/type-system/U3-effects-ownership.md §0, §3 step 8): modi's map of volatiles, as modi writes
   it (0433c035507:src/engine/emit-c/modc-vs/modi.vs: the state built by a constructor, `F (assoc (new-fn …) :writes …)` at :939,
   threaded through helpers and a large step fn at :731), classes :local and its cells' collections are built in
   place — THE CONSTRUCTOR SEEN makes the init a literal, and THE OWNED CELL makes each cell whose every write is a
   linear update hold a transient, in the frame and in each borrowing helper's instance (U3 §3 step 8; THE STATE
   VECTOR this docstring first named was measured at 18 times the blocks, docs/receipts/2026-12-11-type-system-u3
   §3, and is not built; no assertion below changed). Also past ESC's reach: a helper holding a loop / recur, a chain six deep, a recursive
   helper. The frame-local rows ESC already holds (q-vol, the cell map: escape_analysis_test's own pins) must keep.
   NEGATIVE: state captured by a closure, stored in an atom, passed to an unseen callee, or read by a catch keeps its
   cells, and every shape answers Clojure's. A with-redefs of a helper reaches the site (zh-guard's fallback). Red
   until landing #19 (pair a0388bd686e1352b; moved here from test/xfail 2026-12-16): ESC's THE CELL MAP takes only a map literal (analyzer.vs:6583) and THE SEEN CALLEE inlines only recur-free
   unit defns to depth 4 (:6464, :6520); eo-binding-classes is in analyzer.vs's U3 section, which the shipped pair does
   not carry (the-modi-state-is-local passes with the section loaded into the dev-image session, receipt §10)."
  (:require [vs.analyzer :as an]
            [clojure.test :refer [deftest is testing]]))

(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

;; ── the modi shape: a constructor, helpers that take F first, a step that dispatches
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

;; ── past ESC's reach
(defn- emit-n [F x k] (loop [j 0] (when (< j k) (vswap! (:code F) conj x) (recur (inc j)))))   ;; a recur in the helper
(defn q-loop-helper [n] (let [F {:code (volatile! [])}] (dotimes [i n] (emit-n F i 2)) (count @(:code F))))
(defn- h6 [F x] (vswap! (:code F) conj x))
(defn- h5 [F x] (h6 F x))
(defn- h4 [F x] (h5 F x))
(defn- h3 [F x] (h4 F x))
(defn- h2 [F x] (h3 F x))
(defn- h1 [F x] (h2 F x))
(defn q-deep [n] (let [F {:code (volatile! [])}] (dotimes [i n] (h1 F i)) (count @(:code F))))
(defn- emit-rec [F k] (when (> k 0) (vswap! (:code F) conj k) (emit-rec F (dec k))))   ;; a recursive helper
(defn q-rec [n] (let [F {:code (volatile! [])}] (dotimes [i n] (emit-rec F 2)) (count @(:code F))))

;; ── the frame-local rows ESC holds (escape_analysis_test.vs q-vol / q-cellmap-direct)
(defn q-vol [n] (let [v (volatile! 0)] (dotimes [i n] (vswap! v + i)) @v))
(defn q-cellmap [n] (let [S {:sum (volatile! 0) :cnt (volatile! 0)}] (dotimes [i n] (vswap! (:sum S) + i) (vswap! (:cnt S) inc)) [@(:sum S) @(get S :cnt)]))

;; ── NEGATIVE: the state is observable, so its cells stay
(defn r-captured [n] (let [F (new-st n) g (fn [] (ssize F))] (loop [k 0] (when (< k n) (step F k) (recur (inc k)))) [(count @(:code F)) (g)]))
(def reg (atom nil))
(defn r-stored [n] (let [F (new-st n)] (reset! reg F) (loop [k 0] (when (< k n) (step F k) (recur (inc k)))) [(count @(:code F)) (ssize @reg)]))
(declare later-h)
(defn r-unseen [n] (let [F (new-st n)] (loop [k 0] (when (< k n) (step F k) (later-h F) (recur (inc k)))) (count @(:code F))))
(defn- later-h [F] (count @(:code F)))
(defn r-catch [n] (let [F (new-st n)]
                    (try (loop [k 0] (when (< k n) (step F k) (when (= k (dec n)) (throw (ex-info "stop" {}))) (recur (inc k))))
                         (catch Exception e (count @(:code F))))))

(defn- twin-answers [n]   ;; Clojure's answers, computed without any cell: the reference for every shape above
  (loop [k 0 sk [] code [] depth 0]
    (if (< k n)
      (let [r (mod k 3)]
        (cond (= r 0) (let [sk (conj sk k)] (recur (inc k) sk (conj code k) (max depth (count sk))))
              (= r 1) (let [sk (conj sk k (inc k))] (recur (inc k) sk (conj code (- k)) (max depth (count sk))))
              :else (let [sk (if (> (count sk) 0) (pop sk) sk) sk (pop sk)] (recur (inc k) sk (conj code 0) depth))))
      [(count code) depth (count sk) n])))

(deftest modi-shape-answers-clojures
  (doseq [n [0 1 2 3 10 1000]]
    (testing n
      (is (= (twin-answers n) (modi-shape n)))
      (is (= [(first (twin-answers n)) (nth (twin-answers n) 2)] (r-captured n)))
      (is (= [(first (twin-answers n)) (nth (twin-answers n) 2)] (r-stored n)))
      (is (= (first (twin-answers n)) (r-unseen n)))))
  (is (= (first (twin-answers 10)) (r-catch 10)) "the catch sees every write the steps made before the throw")
  (is (= 20 (q-loop-helper 10)))
  (is (= 10 (q-deep 10)))
  (is (= 20 (q-rec 10)))
  (is (= 4950 (q-vol 100)))
  (is (= [45 10] (q-cellmap 10))))

(def modi-src
  (str "(ns u3.cm)\n"
       "(defn- new-st [n] {:n n :sk (volatile! []) :code (volatile! []) :depth (volatile! 0)})\n"
       "(defn- ssize [F] (count @(:sk F)))\n"
       "(defn- grew [F] (when (> (ssize F) @(:depth F)) (vreset! (:depth F) (ssize F))))\n"
       "(defn- push* [F k] (vswap! (:sk F) conj k) (grew F))\n"
       "(defn- spop [F] (vswap! (:sk F) pop))\n"
       "(defn- emit [F op] (vswap! (:code F) conj op))\n"
       "(defn- step [F c] (let [r (mod c 3)] (cond (= r 0) (do (push* F c) (emit F c)) (= r 1) (do (push* F c) (push* F (inc c)) (emit F (- c))) :else (do (when (> (ssize F) 0) (spop F)) (spop F) (emit F 0)))))\n"
       "(defn modi-shape [n] (let [F (assoc (new-st n) :tag :f)] (loop [k 0] (when (< k n) (step F k) (recur (inc k)))) [(count @(:code F)) @(:depth F) (ssize F) (:n F)]))\n"
       "(defn r-captured [n] (let [F (new-st n) g (fn [] (ssize F))] (loop [k 0] (when (< k n) (step F k) (recur (inc k)))) [(count @(:code F)) (g)]))\n"))

(deftest the-modi-state-is-local
  (let [sums (an/eo-infer-source modi-src)]
    (is (= :fresh (:result (:own (an/eo-summary sums "u3.cm/new-st")))) "the constructor's map is fresh")
    (doseq [h ["ssize" "grew" "push*" "spop" "emit" "step"]]
      (testing h (is (= :borrowed (first (:params (:own (an/eo-summary sums (str "u3.cm/" h))))))))))
  (is (= :local (get (an/eo-binding-classes modi-src "u3.cm/modi-shape") "F")))
  (is (= :shared (get (an/eo-binding-classes modi-src "u3.cm/r-captured") "F")) "NEGATIVE: captured by a closure"))

;; the relative pin: the local shape against its captured twin, the same steps (the-remediation-builds-in-place's form)
(deftest the-modi-shape-leaves-the-heap
  (let [[r1 n1] (allocs #(modi-shape 10000))
        [r2 n2] (allocs #(r-captured 10000))]
    (is (= [(first r1) (nth r1 2)] r2))
    (is (< (* 2 n1) n2) (str "modi-shape 10000 allocs " n1 ", captured " n2))))

(defn r-loop-helper [n] (let [F {:code (volatile! [])} g (fn [] F)] (dotimes [i n] (emit-n F i 2)) [(count @(:code F)) (some? (g))]))
(defn r-deep [n] (let [F {:code (volatile! [])} g (fn [] F)] (dotimes [i n] (h1 F i)) [(count @(:code F)) (some? (g))]))
(defn r-rec [n] (let [F {:code (volatile! [])} g (fn [] F)] (dotimes [i n] (emit-rec F 2)) [(count @(:code F)) (some? (g))]))

(deftest helpers-past-escs-reach
  (doseq [[nm q r] [["loop-helper" q-loop-helper r-loop-helper] ["deep" q-deep r-deep] ["rec" q-rec r-rec]]]
    (testing nm
      (let [[a1 n1] (allocs #(q 10000))
            [a2 n2] (allocs #(r 10000))]
        (is (= [a1 true] a2))
        (is (< (* 2 n1) n2) (str nm " 10000 allocs " n1 ", captured " n2))))))

(deftest the-frame-local-rows-hold
  (let [[r n] (allocs #(q-vol 10000))] (is (= 49995000 r)) (is (< n 100) (str "q-vol 10000 allocs " n)))
  (let [[r n] (allocs #(q-cellmap 10000))] (is (= [49995000 10000] r)) (is (< n 100) (str "q-cellmap 10000 allocs " n))))

;; NEGATIVE: each observable state keeps its cells: it allocates more than the local shape over the same steps
(deftest shared-state-keeps-its-cells
  (let [[_ n0] (allocs #(modi-shape 10000))]
    (doseq [[nm g] [["captured" #(r-captured 10000)] ["stored" #(r-stored 10000)] ["unseen" #(r-unseen 10000)]]]
      (testing nm (let [[_ n] (allocs g)] (is (> n n0)))))))

;; a with-redefs of a helper the site made an instance of: zh-guard sends the site to the let as written, so the
;; rewritten site answers what the same site with its state captured (never rewritten) answers, redefinition or not.
;; (Whether a with-redefs reaches a directly linked call at all is the ABI's question — lu-fresh's note, analyzer.vs
;; :23193-23194 — not this unit's: the pin compares the two sites, not Clojure's answer.)
(defn- tag-op [F op] (vswap! (:code F) conj op))
(defn uses-tag-op [n] (let [F {:code (volatile! [])}] (dotimes [i n] (tag-op F i)) @(:code F)))
(defn r-uses-tag-op [n] (let [F {:code (volatile! [])} g (fn [] F)] (dotimes [i n] (tag-op F i)) (when (g) @(:code F))))

(deftest a-redefined-helper-runs-as-written
  (is (= [0 1 2] (uses-tag-op 3) (r-uses-tag-op 3)))
  (let [redef (fn [F op] (vswap! (:code F) conj (* 10 op)))]
    (is (= (with-redefs [tag-op redef] (r-uses-tag-op 3))
           (with-redefs [tag-op redef] (uses-tag-op 3))))))
