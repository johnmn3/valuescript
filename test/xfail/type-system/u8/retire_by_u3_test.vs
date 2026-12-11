;; vs-test-timeout: 600
;; gaps: TS-U8.2 TS-U8.3 TS-U8.4 TS-U8.5 TS-U8.6
(ns retire-by-u3-test
  "Unit 8 of docs/type-system/PLAN.md (spec docs/type-system/U8-retire-shape-passes.md): the shape passes that unit 3
   (effects and ownership) subsumes, each run with its pass gone or switched off. TS-U8.2 the cells (ESC, THE UNSHARED
   ATOM); TS-U8.3 owned state (ZH's OWNED LOOP ACCUMULATOR, KSR); TS-U8.4 never built (SBV, THE VIEW IN FLIGHT / ITS
   METHODS / CARRIED, THE IN-FRAME VIEW); TS-U8.5 drops at last use (L21); TS-U8.6 effects (purity-infer).
   Each deftest first asserts its pass is gone from its file, or that VS_SHAPE_OFF names its key (the A/B before the
   deletion, spec §2.1). It then runs its existing pins' key cases (copied, smallest shapes; each names its source
   line) and asserts Clojure's answer and no more allocations than the pin's own bound, or than the pass's rewrite
   written by hand (the twin). The NEGATIVE cases are the values the typed rules must leave shared: they keep their
   cell, and the concurrent ones keep every update.
   Red today: every pass is in the tree and nothing reads VS_SHAPE_OFF, so the first assertion of each deftest fails.
   With the switch read but unit 3 not landed, the allocation bounds fail (escape_analysis_test.vs's own record: 18
   passed, 2 failed on a builder without ESC, docs/escape-analysis-ARCHAEOLOGY.md \"Results on the probe pair\")."
  (:require [clojure.string :as str]
            [vs.memstat :as m]
            [clojure.test :refer [deftest is testing]]))

;; ── the pass is gone, or switched off for the A/B ───────────────────────────────────────────────────────────────────
(def analyzer-src (slurp "src/vs/analyzer.vs"))
(def macros-src (slurp "src/vs/macros.vs"))
(def kernel-src (slurp "src/vs/kernel/wasm/program_runtime.vs"))
(defn- shape-off [] (set (str/split (or (System/getenv "VS_SHAPE_OFF") "") #",")))
(defn- off?
  "true when `marker` (the pass's entry, spelled as its file spells it) is gone from `src`, or VS_SHAPE_OFF names the
   pass's key `k`, or the pass's own switch `sw` reads \"0\""
  ([src marker k] (off? src marker k nil))
  ([src marker k sw]
   (or (not (str/includes? src marker))
       (contains? (shape-off) k)
       (if (nil? sw) false (= "0" (System/getenv sw))))))

(defn- allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + 0 (map :allocs (vs.core/stop-alloc-tracking)))]))

;; ── TS-U8.2 cells: ESC and THE UNSHARED ATOM ────────────────────────────────────────────────────────────────────────
;; escape_analysis_test.vs:15 (q-vol), :20 (q-cellmap-direct), :22 (q-vdot), :27 (q-mb7), :60 (r-captured), :29 (r-vcaptured), :58 (r-future), :64 (r-unseen-callee)
(defn q-vol [n] (let [v (volatile! 0)] (dotimes [i n] (vswap! v + i)) @v))
(defn q-cellmap-direct [n] (let [S {:sum (volatile! 0) :cnt (volatile! 0)}] (dotimes [i n] (vswap! (:sum S) + i) (vswap! (:cnt S) inc)) [@(:sum S) @(get S :cnt)]))
(defn q-vdot [n] (let [v (volatile! [])] (dotimes [i n] (vswap! v conj i)) (count @v)))
(defn- emit-c! [F x] (vswap! (:code F) conj x))
(defn q-mb7 [n] (let [F {:code (volatile! []) :sk (volatile! [])}] (loop [i 0] (if (< i n) (do (emit-c! F (bit-and i 255)) (recur (inc i))) (count @(:code F))))))
(defn r-captured [n] (let [v (volatile! 0) g (fn [] @v)] (dotimes [i n] (vswap! v + i)) (g)))
(defn r-vcaptured [n] (let [v (volatile! []) g (fn [] (count @v))] (dotimes [i n] (vswap! v conj i)) (g)))
(defn r-future [n] (let [a (atom 0) f (future (dotimes [_ n] (swap! a inc)))] (dotimes [_ n] (swap! a inc)) @f @a))
(defn- opaque [m] (vals m))
(defn r-unseen-callee [n] (let [F {:c (volatile! 0)}] (dotimes [i n] (vswap! (:c F) + i)) (opaque F) @(:c F)))
;; unshared_atom_test.vs:12, :15
(defn q-counter [n] (let [total (atom 0) odd (atom 0)] (doseq [i (range n)] (swap! total + (mod (* i 7919) 1000)) (when (odd? i) (swap! odd inc))) [@total @odd]))
(defn q-dotimes [n] (let [a (atom 0)] (dotimes [i n] (swap! a + i)) @a))

(deftest ts-u8-2-the-cell-passes-are-off
  (is (off? analyzer-src "(defn esc-sra-let " "esc") "ESC (analyzer.vs ESC, esc-sra-let)")
  (is (off? analyzer-src "(defn ua-let-form1 " "ua") "THE UNSHARED ATOM (analyzer.vs ua-let-form1)"))

;; escape_analysis_test.vs:95-97 and unshared_atom_test.vs:331-339: a frame-local cell writes no block
(deftest ts-u8-2-a-frame-local-cell-builds-nothing-a-write
  (is (off? analyzer-src "(defn esc-sra-let " "esc"))
  (is (off? analyzer-src "(defn ua-let-form1 " "ua"))
  (let [[r n] (allocs #(q-vol 10000))] (is (= 49995000 r)) (is (< n 100) (str "q-vol 10000 allocs " n)))
  (let [[r n] (allocs #(q-cellmap-direct 10000))] (is (= [49995000 10000] r)) (is (< n 100) (str "q-cellmap-direct allocs " n)))
  (let [[r n] (allocs #(q-counter 10000))] (is (= [4995000 5000] r)) (is (< n 100) (str "q-counter allocs " n)))
  (let [[r n] (allocs #(q-dotimes 10000))] (is (= 49995000 r)) (is (< n 100) (str "q-dotimes allocs " n))))

;; escape_analysis_test.vs:107-111: a collection cell is owned, and so updated in place — modi's shape (q-mb7) included
(deftest ts-u8-2-a-collection-cell-is-owned
  (is (off? analyzer-src "(defn esc-sra-let " "esc"))
  (let [[r n] (allocs #(q-vdot 10000))] (is (= 10000 r)) (is (< n 20000) (str "q-vdot 10000 allocs " n)))
  (let [[r n] (allocs #(q-mb7 10000))] (is (= 10000 r)) (is (< n 20000) (str "q-mb7 10000 allocs " n))))

;; NEGATIVE (escape_analysis_test.vs:99-103, :112-116 and its cases table): a cell another thread, a closure or an
;; unseen callee can reach keeps its cell, its compare-and-set and its writes' blocks
(deftest ts-u8-2-a-shared-cell-stays-a-cell
  (is (off? analyzer-src "(defn esc-sra-let " "esc"))
  (let [[r1 n1] (allocs #(q-vol 10000)) [r2 n2] (allocs #(r-captured 10000))]
    (is (= r1 r2 49995000))
    (is (> n2 n1) "a captured volatile keeps its cell"))
  (let [[r1 n1] (allocs #(q-vdot 10000)) [r2 n2] (allocs #(r-vcaptured 10000))]
    (is (= r1 r2 10000))
    (is (> n2 n1) "a captured collection cell stays persistent"))
  (is (= 2000 (r-future 1000)) "two threads' 2,000 increments read 2,000")
  (is (= 45 (r-unseen-callee 10))))

;; ── TS-U8.3 owned state: ZH's OWNED LOOP ACCUMULATOR and KSR ────────────────────────────────────────────────────────
;; THE OWNED LOOP ACCUMULATOR (analyzer.vs 12737-): a loop accumulator seeded by an empty literal is its transient twin
(defn own-vec [n] (loop [i 0 acc []] (if (< i n) (recur (inc i) (conj acc i)) acc)))
(defn own-vec-twin [n] (persistent! (loop [i 0 acc (transient [])] (if (< i n) (recur (inc i) (conj! acc i)) acc))))
(defn own-map [n] (loop [i 0 acc {}] (if (< i n) (recur (inc i) (assoc acc (mod i 97) i)) acc)))
(defn own-map-twin [n] (persistent! (loop [i 0 acc (transient {})] (if (< i n) (recur (inc i) (assoc! acc (mod i 97) i)) acc))))
;; zh_local_seed_test.vs:7 (P9): seeded from a local vector, which is never written
(defn bump-all [v] (loop [acc v i 0] (if (< i (count acc)) (recur (assoc acc i (* 10 (get acc i))) (inc i)) acc)))
;; KSR (analyzer.vs 14067-), the shape of test/perf/museum/c17-keyed-state/map_loop_state.vs: a map state with a known
;; key set, rebuilt by a named step; the twin is the scalar loop KSR writes, the map built once at the exit
(defn ball-step [{:keys [x y vx vy] :as s}]
  (let [vy (- vy 0.05) nx (+ x vx) ny (+ y vy)]
    (if (neg? ny)
      (-> s (assoc :x nx :y (- ny) :vx vx :vy (* -0.95 vy)) (update :bounces inc))
      (assoc s :x nx :y ny :vy vy))))
(defn ball [n]
  (loop [i 0 s {:x 0.0 :y 50.0 :vx 0.5 :vy 0.0 :bounces 0}]
    (if (< i n) (recur (inc i) (ball-step s)) [(:x s) (:y s) (:bounces s)])))
(defn ball-twin [n]
  (loop [i 0 x 0.0 y 50.0 vx 0.5 vy 0.0 b 0]
    (if (< i n)
      (let [vy (- vy 0.05) nx (+ x vx) ny (+ y vy)]
        (if (neg? ny) (recur (inc i) nx (- ny) vx (* -0.95 vy) (inc b)) (recur (inc i) nx ny vx vy b)))
      (let [s {:x x :y y :vx vx :vy vy :bounces b}] [(:x s) (:y s) (:bounces s)]))))

(deftest ts-u8-3-the-owned-state-passes-are-off
  (is (off? analyzer-src "(defn zh-loop-site " "zh-loop") "ZH's OWNED LOOP ACCUMULATOR (analyzer.vs zh-loop-site)")
  (is (off? analyzer-src "(defn ksr-walk-top " "ksr" "VS_KSR") "KSR (analyzer.vs ksr-walk-top)"))

(deftest ts-u8-3-an-owned-loop-accumulator-is-written-in-place
  (is (off? analyzer-src "(defn zh-loop-site " "zh-loop"))
  (let [[r a] (allocs #(own-vec 10000)) [rt at] (allocs #(own-vec-twin 10000))]
    (is (= r rt (vec (range 10000))))
    (is (<= a at) (str "own-vec " a " twin " at)))
  (let [[r a] (allocs #(own-map 10000)) [rt at] (allocs #(own-map-twin 10000))]
    (is (= r rt))
    (is (<= a at) (str "own-map " a " twin " at)))
  ;; NEGATIVE (zh_local_seed_test.vs:19-25): the seed is the caller's, never written
  (let [v [1 2 3 4 5]]
    (is (= [10 20 30 40 50] (bump-all v)))
    (is (= [1 2 3 4 5] v))))

(deftest ts-u8-3-keyed-state-is-its-slots
  (is (off? analyzer-src "(defn ksr-walk-top " "ksr" "VS_KSR"))
  (let [[r a] (allocs #(ball 10000)) [rt at] (allocs #(ball-twin 10000))]
    (is (= r rt))
    (is (<= a at) (str "ball " a " twin " at))))

;; ── TS-U8.4 never built: SBV, the views, the in-frame view ──────────────────────────────────────────────────────────
;; sbv_static_binding_vecs_test.vs:13's shape as a loop; the twin is SBV's slot loop
(defn fib-loop [n] (loop [[a b] [0 1] k n] (if (zero? k) a (recur [b (+ a b)] (dec k)))))
(defn fib-loop-twin [n] (loop [a 0 b 1 k n] (if (zero? k) a (recur b (+ a b) (dec k)))))
;; view_type_test.vs:10, :18 · view_carried_test.vs:19-21 · view_door_test.vs:117 (the in-frame view) and :125 (NEGATIVE)
(defrecord R [a b])
(defn mk [i] (R. i 2))
(defn sum-new [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b (R. i 2)))) acc)))
(defn alloc-vec2 [n] (loop [i 0 v [0 0]] (if (< i n) (recur (inc i) [i (nth v 0)]) (+ (nth v 0) (nth v 1)))))
(defn alloc-map2 [n] (loop [i 0 m {:a 0 :b 0}] (if (< i n) (recur (inc i) {:a i :b (:a m)}) (+ (:a m) (:b m)))))
(defn record-new [n] (loop [i 0 r (R. 0 0)] (if (< i n) (recur (inc i) (R. i (:a r))) (+ (:a r) (:b r)))))
(defn sum-let [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [r {:a i :b 2}] (+ acc (+ (:a r) (:b r))))) acc)))
(defn keep-mk [n] (loop [i 0 k nil] (if (< i n) (recur (inc i) (mk i)) k)))
;; view_method_test.vs:10, :12, :14 (THE VIEW'S METHODS)
(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)))
(defn sum-pm [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [t (T1. 3)] (+ acc (pm t i)))) acc)))

(deftest ts-u8-4-the-never-build-passes-are-off
  (is (off? analyzer-src "(defn sbv-let-form " "sbv" "VS_SBV") "SBV (analyzer.vs sbv-let-form)")
  (is (off? analyzer-src "(defn rv-form " "rv") "THE VIEW, IN FLIGHT (analyzer.vs rv-form)")
  (is (off? analyzer-src "(defn rvm-hit " "rvm") "THE VIEW'S METHODS (analyzer.vs rvm-hit)")
  (is (off? analyzer-src "(defn cvw-loop-form " "cvw") "THE VIEW, CARRIED (analyzer.vs cvw-loop-form)")
  (is (off? kernel-src "(dvw_walk (wasm/+ hold 24))" "dvw") "THE IN-FRAME VIEW (program_runtime.vs clobox's dvw_walk)"))

(deftest ts-u8-4-a-value-only-its-frame-reads-is-never-built
  (is (off? analyzer-src "(defn sbv-let-form " "sbv" "VS_SBV"))
  (is (off? analyzer-src "(defn rv-form " "rv"))
  (is (off? analyzer-src "(defn cvw-loop-form " "cvw"))
  (is (off? kernel-src "(dvw_walk (wasm/+ hold 24))" "dvw"))
  (let [[r a] (allocs #(fib-loop 80)) [rt at] (allocs #(fib-loop-twin 80))]
    (is (= r rt 23416728348467685))
    (is (<= a at) (str "fib-loop " a " twin " at)))
  ;; view_type_test.vs:65-67 and view_carried_test.vs:101-103: under 20 allocations for 1,000
  (let [[r a] (allocs #(sum-new 1000))] (is (= 2000 r)) (is (< a 20) (str "sum-new allocs " a)))
  (let [[r a] (allocs #(alloc-vec2 1000))] (is (= 1997 r)) (is (< a 20) (str "alloc-vec2 allocs " a)))
  (let [[r a] (allocs #(alloc-map2 1000))] (is (= 1997 r)) (is (< a 20) (str "alloc-map2 allocs " a)))
  (let [[r a] (allocs #(record-new 1000))] (is (= 1997 r)) (is (< a 20) (str "record-new allocs " a)))
  ;; view_door_test.vs:142-150: under 100 for 1,000
  (let [[r a] (allocs #(sum-let 1000))] (is (= 501500 r)) (is (< a 100) (str "sum-let allocs " a)))
  ;; view_method_test.vs:113: a method of a value built in the frame, under 20 for 1,000
  (let [[r a] (allocs #(sum-pm 1000))] (is (= 502500 r)) (is (< a 20) (str "sum-pm allocs " a))))

;; NEGATIVE (view_door_test.vs:151): a value that leaves the loop is built each pass
(deftest ts-u8-4-a-value-that-leaves-is-built
  (is (off? kernel-src "(dvw_walk (wasm/+ hold 24))" "dvw"))
  (let [[r a] (allocs #(keep-mk 1000))]
    (is (= (R. 999 2) r))
    (is (> a 1000) (str "keep-mk allocs " a))))

;; ── TS-U8.5 drops at last use: L21 ──────────────────────────────────────────────────────────────────────────────────
;; test/xfail/vs-temporaries/lu_frees_test.vs:20's shape (let-literal); the twin is L21 A1's rewrite (analyzer.vs 23195-23203), the
;; drop written where the let's body is done with the value
(def n 2000)
(def x (byte-array 3))
(defn let-literal [] (loop [i 0 s 0] (if (< i n) (let [v [x i]] (recur (inc i) (+ s (count v)))) s)))
(defn let-literal-twin [] (loop [i 0 s 0] (if (< i n) (let [v [x i] c (count v)] (vs.core/rt-drop-own v) (recur (inc i) (+ s c))) s)))
(defn- kept-per-op [lap] (let [[a f] (m/lap-bytes lap)] (quot (- a f) n)))
;; supersede_carry_scope_test.vs:28, :32, :49 (the carry scope's pin: a supersede inside a carried loop frees nothing)
(defn- mode2-frees [] (frame-slot-int 0 169))
(defn- gather [xs] (loop [i 0 v []] (if (= i (count xs)) v (recur (inc i) (conj v (nth xs i))))))

(deftest ts-u8-5-l21-is-off
  (is (off? analyzer-src "(defn lu-let-form " "lu") "L21 (analyzer.vs lu-let-form)"))

(deftest ts-u8-5-a-let-bound-fresh-value-is-dropped-at-its-last-use
  (is (off? analyzer-src "(defn lu-let-form " "lu"))
  (m/lap!)
  (is (= (* 2 n) (let-literal)))
  (let [k (kept-per-op (m/lap!))
        _ (m/lap!)
        _ (is (= (* 2 n) (let-literal-twin)))
        kt (kept-per-op (m/lap!))]
    (is (<= k kt) (str "let-literal keeps " k " B an op, the twin " kt))))

;; NEGATIVE: the drop takes the literal's own nodes, never its elements (lu_frees_test.vs:53); a carried
;; accumulator's superseded version is its holder's (supersede_carry_scope_test.vs: zero mode-2 frees)
(deftest ts-u8-5-a-drop-frees-nothing-a-holder-counts
  (is (off? analyzer-src "(defn lu-let-form " "lu"))
  (let [s (apply str (repeat 20000 "a"))
        c (let [v [s s]] (count v))]
    (is (= 2 c))
    (is (= 20000 (count s)))
    (is (= \a (nth s 19999))))
  (let [xs (vec (map (fn [i] {:k i :v (str "v" i) :w [i (+ i 1)]}) (range 60)))
        f0 (mode2-frees)
        v (gather xs)]
    (is (= 0 (- (mode2-frees) f0)))
    (is (= xs v))))

;; ── TS-U8.6 effects: purity-infer and the purity gates ──────────────────────────────────────────────────────────────
(deftest ts-u8-6-purity-infer-is-gone
  ;; macros.vs 8837 / 8849 / 8780: no caller in src/vs (U8 spec §1.3); the analyzer's f1-join reads purity-join, which stays
  (is (not (str/includes? macros-src "(defn purity-infer ")))
  (is (not (str/includes? macros-src "(defn inferPurity ")))
  (is (not (str/includes? macros-src "(defn purity-infer2 ")))
  (is (str/includes? macros-src "(defn purity-join ")))

;; NEGATIVE (analyzer.vs THE PURITY GATE, 6975-6987): a step that writes output is not fused against its reducer — the
;; effect row, not a name roster, keeps Clojure's chunked order
(deftest ts-u8-6-an-effectful-step-keeps-its-order
  (is (= "g 1g 2g 3F 1F 2F 3"
         (with-out-str (reduce (fn [a x] (print "F" x) (+ a x)) 0 (map (fn [x] (print "g" x) x) [1 2 3])))))
  (is (= 6 (reduce (fn [a x] (+ a x)) 0 (map (fn [x] x) [1 2 3])))))
