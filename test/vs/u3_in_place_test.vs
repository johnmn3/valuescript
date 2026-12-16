;; vs-test-timeout: 300
;; gaps: TS-U3.4 TS-U3.7
(ns ts-u3-in-place-test
  "Unit 3 (docs/type-system/U3-effects-ownership.md §3 steps 6-7): ownership drives the in-place update and the drop.
   An owned vector built by a conj chain is the transient's own work — each block allocated once, no path copy — when
   its seed is a user call whose summary result is :fresh (ZH admits only an empty literal or a local today,
   analyzer.vs zh-init-ok? :12341) and when each update goes through a user helper whose summary result is
   [:reuse 0] (FBIP; ZH's zh-lin admits only core updates). A fresh value passed to a user callee that borrows it is
   dropped at its last use, and a loop local superseded through a user helper keeps one version (L21's C4 and A2
   read only corpus callees' notes today, analyzer.vs lu-use-call :23542). The bound on kept bytes is lu_frees_test's
   (test/xfail/vs-temporaries/lu_frees_test.vs): a box or two an iteration. NEGATIVE: a seed the caller still reads
   after the loop stays persistent and unchanged. Red until landing #19 (pair a0388bd686e1352b; moved here from test/xfail 2026-12-16): the analyzer read no summary."
  (:require [vs.memstat :as m]
            [clojure.test :refer [deftest is]]))

(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

;; the floor: the same n pushes into a transient by hand — every block the result needs, each allocated once
(defn floor [n] (loop [i 0 v (transient [])] (if (< i n) (recur (inc i) (conj! v i)) (persistent! v))))

;; ── an owned conj chain
(defn empty-acc [] [])                                      ;; summary result :fresh
(defn build [n] (loop [i 0 v (empty-acc)] (if (< i n) (recur (inc i) (conj v i)) v)))
(defn add3 [v i] (conj (conj (conj v i) (inc i)) (+ i 2)))  ;; own c,b -> reuse:0
(defn build3 [n] (loop [i 0 v []] (if (< i n) (recur (+ i 3) (add3 v i)) v)))

(deftest an-owned-conj-chain-allocates-once
  (let [[r0 n0] (allocs #(floor 10000))
        [r n] (allocs #(build 10000))]
    (is (= r0 r))
    (is (<= n (+ n0 4)) (str "build 10000 allocs " n " against the transient floor " n0))))

(deftest an-fbip-helper-updates-in-place
  (let [[r0 n0] (allocs #(floor 10002))
        [r n] (allocs #(build3 10002))]
    (is (= r0 r))
    (is (<= n (+ n0 4)) (str "build3 10002 allocs " n " against the transient floor " n0))))

;; NEGATIVE: the seed is read after the loop, so it is shared with the caller: the loop may not write it in place
(defn keep-seed [n] (let [s (empty-acc) s (conj s :seed)] [(loop [i 0 v s] (if (< i n) (recur (inc i) (conj v i)) (count v))) s]))
(defn keep-old [] (let [v0 (empty-acc) v1 (conj v0 1)] [v0 v1]))

(deftest a-shared-seed-stays-persistent
  (is (= [10001 [:seed]] (keep-seed 10000)) "the seed is unchanged")
  (is (= [[] [1]] (keep-old)) "a value used after it was consumed is not updated in place")
  (let [[_ n0] (allocs #(floor 10000))
        [_ n] (allocs #(keep-seed 10000))]
    (is (> n n0) "the shared seed's loop path-copies")))

;; ── drops balanced (lu_frees_test's form: lap vs.memstat around n iterations, bound the bytes KEPT per iteration)
(def n 2000)
(def x (byte-array 3))
(defn kept-per-op [lap] (let [[a f] (m/lap-bytes lap)] (quot (- a f) n)))

(defn mk-pair [a b] [a b])                           ;; result :fresh
(defn reads-pair [p] (+ (count p) (count (nth p 1)))) ;; own b -> scalar: a user callee that only reads
(defn drop-through-user [] (loop [i 0 s 0] (if (< i n) (let [p (mk-pair i x)] (recur (inc i) (+ s (reads-pair p)))) s)))

(defn put [mm i] (assoc mm (mod i 40) i))            ;; own c,b -> reuse:0
(defn supersede-through-user [] (loop [i 0 mm {}] (if (< i n) (recur (inc i) (put mm i)) (count mm))))

(deftest drops-balance-through-a-user-callee
  (m/lap!)
  (is (= (* 5 n) (drop-through-user)))
  (is (<= (kept-per-op (m/lap!)) 64)))

(deftest a-user-supersession-keeps-one-version
  (m/lap!)
  (is (= 40 (supersede-through-user)))
  (is (<= (kept-per-op (m/lap!)) 64)))

;; the drop takes the pair's own nodes, never its elements (lu_frees_test's last row, through a user callee)
(deftest a-dropped-pairs-element-survives
  (let [s (apply str (repeat 20000 "a"))
        c (let [p (mk-pair s s)] (reads-pair p))]
    (is (= 20002 c))
    (is (= 20000 (count s)))
    (is (= \a (nth s 19999)))))
