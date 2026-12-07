;; unshared_atom_test.vs — perf-C (2026-12-01): THE UNSHARED ATOM and THE COUNTED RANGE (analyzer.vs ua-let-form,
;; rng-doseq-form). An atom that nothing but its own frame's statements touches is loop locals; a doseq over (range N) is
;; a counting loop. The answers are Clojure's whether a let qualifies or not — a let whose atom is observable (passed,
;; captured by a fn, returned, watched, compared-and-set, inside a try, written by workers) is refused and keeps its atom.
;; MEASURED before (shipped pair fa6ad04c, one thread; bench/perfc/runs-2026-12-01/unshared-atom-hand-gate.txt): a swap!
;; on an unshared atom 3,135-5,578 ns a write; museum c16 atom_counter 15,976 ns and 6.79 allocations a unit.
;; EVERY expected value is JVM Clojure 1.12's, generated from these same definitions (gen.clj on this box, 2026-12-01).
(ns unshared-atom-test
  (:require [clojure.test :refer [deftest is testing]]))

;; ── qualifying: the atom never leaves its frame
(defn q-counter [n] (let [total (atom 0) odd (atom 0)] (doseq [i (range n)] (swap! total + (mod (* i 7919) 1000)) (when (odd? i) (swap! odd inc))) [@total @odd]))
(defn q-vconj [n] (let [hits (atom []) last-seen (atom nil)] (doseq [i (range n)] (let [x (mod (* i 2654435761) 1000003)] (when (< (mod x 100) 3) (swap! hits conj x)) (reset! last-seen x))) [(count @hits) (reduce + @hits) @last-seen]))
(defn q-maccum [n] (let [acc (atom {})] (doseq [i (range n)] (swap! acc update (mod (* i 31) 101) (fnil + 0) i)) (let [m @acc] [(count m) (reduce + (vals m)) (get m 7)])))
(defn q-dotimes [n] (let [a (atom 0)] (dotimes [i n] (swap! a + i)) @a))
(defn q-nested [n] (let [a (atom 0)] (doseq [i (range n)] (doseq [j (range 3)] (swap! a + (* i j)))) @a))
(defn q-walk [coll] (let [a (atom [])] (doseq [x coll] (swap! a conj (* 2 x))) @a))
(defn q-two-branches [n] (let [ev (atom 0) od (atom 0)] (doseq [i (range n)] (if (even? i) (swap! ev + i) (swap! od + i))) [@ev @od]))
(defn q-when-not [n] (let [a (atom 0)] (doseq [i (range n)] (when-not (zero? (mod i 3)) (swap! a inc))) @a))
(defn q-if-not [n] (let [a (atom 0) b (atom 0)] (doseq [i (range n)] (if-not (odd? i) (swap! a inc) (swap! b dec))) [@a @b]))
(defn q-fib [n] (let [a (atom 1) b (atom 1)] (dotimes [_ n] (let [t @a] (reset! a @b) (reset! b (+ t @b)))) @a))
(defn q-straight [x] (let [a (atom x)] (swap! a inc) (swap! a * 2) @a))
(defn q-running [n] (let [a (atom 0) out (atom [])] (doseq [i (range n)] (swap! a + i) (swap! out conj @a)) @out))
(defn q-destructure [pairs] (let [a (atom 0)] (doseq [[k v] pairs] (swap! a + (* k v))) @a))
(defn q-flag [coll] (let [found (atom false) seen (atom 0)] (doseq [x coll] (swap! seen inc) (when (= x 7) (reset! found true))) [@found @seen]))
(defn q-do [n] (let [a (atom 0) b (atom 10)] (doseq [i (range n)] (do (swap! a + i) (when (> i 2) (do (swap! b - 1) (swap! a + 100))))) [@a @b]))
(defn q-other-binding [n] (let [k 3 a (atom 0) m (* k 2)] (doseq [i (range n)] (swap! a + (* i k m))) (+ @a k)))
(defn q-read-only-loop [n] (let [a (atom 5) out (atom [])] (swap! a * 2) (doseq [i (range n)] (swap! out conj (+ i @a))) (swap! a inc) [@a @out]))
(defn q-many-args [n] (let [a (atom {})] (doseq [i (range n)] (swap! a assoc i (* i i) (- i) i)) (count @a)))
(defn q-range2 [n] (let [a (atom 0)] (doseq [i (range 2 n)] (swap! a + i)) @a))
(defn q-double-n [x] (let [a (atom [])] (doseq [i (range x)] (swap! a conj i)) @a))
;; ── refused: the atom is observable, so it stays an atom — the answers are a real atom's
(defn bump! [a] (swap! a inc))
(defn r-passed [n] (let [a (atom 0)] (dotimes [_ n] (bump! a)) @a))
(defn r-closure [coll] (let [a (atom 0)] (run! (fn [x] (swap! a + x)) coll) @a))
(defn r-returned [] (let [a (atom 1)] (swap! a inc) a))
(defn r-swap-value [] (let [a (atom 1)] (swap! a + 5)))
(defn r-watch [] (let [a (atom 0) log (atom [])] (add-watch a :k (fn [_ _ o n] (swap! log conj [o n]))) (swap! a inc) (swap! a inc) @log))
(defn r-cas [] (let [a (atom 0)] (compare-and-set! a 0 5) (compare-and-set! a 0 9) @a))
(defn r-try [] (let [a (atom 0)] (try (doseq [i (range 5)] (swap! a + i) (when (= i 3) (throw (ex-info "x" {})))) (catch Exception _ nil)) @a))
(defn r-pmap [] (let [a (atom 0)] (doall (pmap (fn [x] (swap! a + x)) (range 100))) @a))
(defn r-shadow [] (let [a (atom 0)] (doseq [a [1 2 3]] nil) @a))
(defn r-two-bindings [n] (let [a (atom 0)] (doseq [i (range n) :when (odd? i)] (swap! a + i)) @a))
(defn r-in-map [] (let [a (atom 1)] (swap! a inc) {:v @a}))
(defn r-vals [] (let [a (atom 0)] (dotimes [_ 3] (swap! a inc)) (swap-vals! a + 10)))
;; ── the counted range alone: the collector comes from outside, so it stays an atom
(defn rd1 [out n] (doseq [i (range n)] (swap! out conj i)) @out)
(defn rd2 [out a e] (doseq [i (range a e)] (swap! out conj i)) @out)
(defn rd-two [out n] (doseq [i (range n) j (range i)] (swap! out conj [i j])) @out)
(defn rd-when [out n] (doseq [i (range n) j (range 3) :when (not= i j)] (swap! out conj [i j])) @out)
(defn rd-destr [out n] (doseq [i (range n)] (swap! out conj (* i i)) (swap! out conj :sep)) (count @out))

;; [case its call]
(def cases
  [["counter 0" (fn [] (q-counter 0))]
   ["vconj 0" (fn [] (q-vconj 0))]
   ["maccum 0" (fn [] (q-maccum 0))]
   ["dotimes 0" (fn [] (q-dotimes 0))]
   ["nested 0" (fn [] (q-nested 0))]
   ["two-branches 0" (fn [] (q-two-branches 0))]
   ["when-not 0" (fn [] (q-when-not 0))]
   ["if-not 0" (fn [] (q-if-not 0))]
   ["do 0" (fn [] (q-do 0))]
   ["other-binding 0" (fn [] (q-other-binding 0))]
   ["many-args 0" (fn [] (q-many-args 0))]
   ["range2 0" (fn [] (q-range2 0))]
   ["passed 0" (fn [] (r-passed 0))]
   ["two-bindings 0" (fn [] (r-two-bindings 0))]
   ["counter 1" (fn [] (q-counter 1))]
   ["vconj 1" (fn [] (q-vconj 1))]
   ["maccum 1" (fn [] (q-maccum 1))]
   ["dotimes 1" (fn [] (q-dotimes 1))]
   ["nested 1" (fn [] (q-nested 1))]
   ["two-branches 1" (fn [] (q-two-branches 1))]
   ["when-not 1" (fn [] (q-when-not 1))]
   ["if-not 1" (fn [] (q-if-not 1))]
   ["do 1" (fn [] (q-do 1))]
   ["other-binding 1" (fn [] (q-other-binding 1))]
   ["many-args 1" (fn [] (q-many-args 1))]
   ["range2 1" (fn [] (q-range2 1))]
   ["passed 1" (fn [] (r-passed 1))]
   ["two-bindings 1" (fn [] (r-two-bindings 1))]
   ["counter 10" (fn [] (q-counter 10))]
   ["vconj 10" (fn [] (q-vconj 10))]
   ["maccum 10" (fn [] (q-maccum 10))]
   ["dotimes 10" (fn [] (q-dotimes 10))]
   ["nested 10" (fn [] (q-nested 10))]
   ["two-branches 10" (fn [] (q-two-branches 10))]
   ["when-not 10" (fn [] (q-when-not 10))]
   ["if-not 10" (fn [] (q-if-not 10))]
   ["do 10" (fn [] (q-do 10))]
   ["other-binding 10" (fn [] (q-other-binding 10))]
   ["many-args 10" (fn [] (q-many-args 10))]
   ["range2 10" (fn [] (q-range2 10))]
   ["passed 10" (fn [] (r-passed 10))]
   ["two-bindings 10" (fn [] (r-two-bindings 10))]
   ["counter 1000" (fn [] (q-counter 1000))]
   ["vconj 1000" (fn [] (q-vconj 1000))]
   ["maccum 1000" (fn [] (q-maccum 1000))]
   ["dotimes 1000" (fn [] (q-dotimes 1000))]
   ["nested 1000" (fn [] (q-nested 1000))]
   ["two-branches 1000" (fn [] (q-two-branches 1000))]
   ["when-not 1000" (fn [] (q-when-not 1000))]
   ["if-not 1000" (fn [] (q-if-not 1000))]
   ["do 1000" (fn [] (q-do 1000))]
   ["other-binding 1000" (fn [] (q-other-binding 1000))]
   ["many-args 1000" (fn [] (q-many-args 1000))]
   ["range2 1000" (fn [] (q-range2 1000))]
   ["passed 1000" (fn [] (r-passed 1000))]
   ["two-bindings 1000" (fn [] (r-two-bindings 1000))]
   ["fib 0" (fn [] (q-fib 0))]
   ["running 0" (fn [] (q-running 0))]
   ["read-only-loop 0" (fn [] (q-read-only-loop 0))]
   ["fib 1" (fn [] (q-fib 1))]
   ["running 1" (fn [] (q-running 1))]
   ["read-only-loop 1" (fn [] (q-read-only-loop 1))]
   ["fib 10" (fn [] (q-fib 10))]
   ["running 10" (fn [] (q-running 10))]
   ["read-only-loop 10" (fn [] (q-read-only-loop 10))]
   ["fib 60" (fn [] (q-fib 60))]
   ["running 60" (fn [] (q-running 60))]
   ["read-only-loop 60" (fn [] (q-read-only-loop 60))]
   ["walk vec" (fn [] (q-walk [1 2 3]))]
   ["flag vec" (fn [] (q-flag [1 2 3]))]
   ["closure vec" (fn [] (r-closure [1 2 3]))]
   ["walk empty" (fn [] (q-walk []))]
   ["flag empty" (fn [] (q-flag []))]
   ["closure empty" (fn [] (r-closure []))]
   ["walk list" (fn [] (q-walk (list 4 5)))]
   ["flag list" (fn [] (q-flag (list 4 5)))]
   ["closure list" (fn [] (r-closure (list 4 5)))]
   ["walk range" (fn [] (q-walk (range 5)))]
   ["flag range" (fn [] (q-flag (range 5)))]
   ["closure range" (fn [] (r-closure (range 5)))]
   ["walk nil" (fn [] (q-walk nil))]
   ["flag nil" (fn [] (q-flag nil))]
   ["closure nil" (fn [] (r-closure nil))]
   ["walk sevens" (fn [] (q-walk [7 1 7]))]
   ["flag sevens" (fn [] (q-flag [7 1 7]))]
   ["closure sevens" (fn [] (r-closure [7 1 7]))]
   ["destructure" (fn [] (q-destructure [[1 2] [3 4] [5 6]]))]
   ["destructure-map" (fn [] (q-destructure {2 3 4 5}))]
   ["straight 0" (fn [] (q-straight 0))]
   ["double-n 0" (fn [] (q-double-n 0))]
   ["straight 5" (fn [] (q-straight 5))]
   ["double-n 5" (fn [] (q-double-n 5))]
   ["straight 2.5" (fn [] (q-straight 2.5))]
   ["double-n 2.5" (fn [] (q-double-n 2.5))]
   ["straight -1" (fn [] (q-straight -1))]
   ["double-n -1" (fn [] (q-double-n -1))]
   ["straight 7/2" (fn [] (q-straight 7/2))]
   ["double-n 7/2" (fn [] (q-double-n 7/2))]
   ["straight 3N" (fn [] (q-straight 3N))]
   ["double-n 3N" (fn [] (q-double-n 3N))]
   ["returned" (fn [] (let [r (r-returned)] [:atom (deref r)]))]
   ["swap-value" (fn [] (r-swap-value))]
   ["watch" (fn [] (r-watch))]
   ["cas" (fn [] (r-cas))]
   ["try" (fn [] (r-try))]
   ["pmap" (fn [] (r-pmap))]
   ["shadow" (fn [] (r-shadow))]
   ["in-map" (fn [] (r-in-map))]
   ["vals" (fn [] (r-vals))]
   ["rd1 0" (fn [] (rd1 (atom []) 0))]
   ["rd1 1" (fn [] (rd1 (atom []) 1))]
   ["rd1 5" (fn [] (rd1 (atom []) 5))]
   ["rd1 2.5" (fn [] (rd1 (atom []) 2.5))]
   ["rd1 -3" (fn [] (rd1 (atom []) -3))]
   ["rd1 7/2" (fn [] (rd1 (atom []) 7/2))]
   ["rd1 3N" (fn [] (rd1 (atom []) 3N))]
   ["rd2 2 6" (fn [] (rd2 (atom []) 2 6))]
   ["rd2 5 2" (fn [] (rd2 (atom []) 5 2))]
   ["rd2 0.5 3" (fn [] (rd2 (atom []) 0.5 3))]
   ["rd2 -2 2" (fn [] (rd2 (atom []) -2 2))]
   ["rd2 1 2.5" (fn [] (rd2 (atom []) 1 2.5))]
   ["rd2 3 3" (fn [] (rd2 (atom []) 3 3))]
   ["rd-two 0" (fn [] (rd-two (atom []) 0))]
   ["rd-when 0" (fn [] (rd-when (atom []) 0))]
   ["rd-destr 0" (fn [] (rd-destr (atom []) 0))]
   ["rd-two 1" (fn [] (rd-two (atom []) 1))]
   ["rd-when 1" (fn [] (rd-when (atom []) 1))]
   ["rd-destr 1" (fn [] (rd-destr (atom []) 1))]
   ["rd-two 4" (fn [] (rd-two (atom []) 4))]
   ["rd-when 4" (fn [] (rd-when (atom []) 4))]
   ["rd-destr 4" (fn [] (rd-destr (atom []) 4))]])

;; [case Clojure's answer]
(def expected
  '[["counter 0" [0 0]]
    ["vconj 0" [0 0 nil]]
    ["maccum 0" [0 0 nil]]
    ["dotimes 0" 0]
    ["nested 0" 0]
    ["two-branches 0" [0 0]]
    ["when-not 0" 0]
    ["if-not 0" [0 0]]
    ["do 0" [0 10]]
    ["other-binding 0" 3]
    ["many-args 0" 0]
    ["range2 0" 0]
    ["passed 0" 0]
    ["two-bindings 0" 0]
    ["counter 1" [0 0]]
    ["vconj 1" [1 0 0]]
    ["maccum 1" [1 0 nil]]
    ["dotimes 1" 0]
    ["nested 1" 0]
    ["two-branches 1" [0 0]]
    ["when-not 1" 0]
    ["if-not 1" [1 0]]
    ["do 1" [0 10]]
    ["other-binding 1" 3]
    ["many-args 1" 1]
    ["range2 1" 0]
    ["passed 1" 1]
    ["two-bindings 1" 0]
    ["counter 10" [5355 5]]
    ["vconj 10" [1 0 850182]]
    ["maccum 10" [10 45 nil]]
    ["dotimes 10" 45]
    ["nested 10" 135]
    ["two-branches 10" [20 25]]
    ["when-not 10" 6]
    ["if-not 10" [5 -5]]
    ["do 10" [745 3]]
    ["other-binding 10" 813]
    ["many-args 10" 19]
    ["range2 10" 44]
    ["passed 10" 10]
    ["two-bindings 10" 25]
    ["counter 1000" [499500 500]]
    ["vconj 1000" [30 14276330 369920]]
    ["maccum 1000" [101 499500 4645]]
    ["dotimes 1000" 499500]
    ["nested 1000" 1498500]
    ["two-branches 1000" [249500 250000]]
    ["when-not 1000" 666]
    ["if-not 1000" [500 -500]]
    ["do 1000" [599200 -987]]
    ["other-binding 1000" 8991003]
    ["many-args 1000" 1999]
    ["range2 1000" 499499]
    ["passed 1000" 1000]
    ["two-bindings 1000" 250000]
    ["fib 0" 1]
    ["running 0" []]
    ["read-only-loop 0" [11 []]]
    ["fib 1" 1]
    ["running 1" [0]]
    ["read-only-loop 1" [11 [10]]]
    ["fib 10" 89]
    ["running 10" [0 1 3 6 10 15 21 28 36 45]]
    ["read-only-loop 10" [11 [10 11 12 13 14 15 16 17 18 19]]]
    ["fib 60" 2504730781961]
    ["running 60" [0 1 3 6 10 15 21 28 36 45 55 66 78 91 105 120 136 153 171 190 210 231 253 276 300 325 351 378 406 435 465 496 528 561 595 630 666 703 741 780 820 861 903 946 990 1035 1081 1128 1176 1225 1275 1326 1378 1431 1485 1540 1596 1653 1711 1770]]
    ["read-only-loop 60" [11 [10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44 45 46 47 48 49 50 51 52 53 54 55 56 57 58 59 60 61 62 63 64 65 66 67 68 69]]]
    ["walk vec" [2 4 6]]
    ["flag vec" [false 3]]
    ["closure vec" 6]
    ["walk empty" []]
    ["flag empty" [false 0]]
    ["closure empty" 0]
    ["walk list" [8 10]]
    ["flag list" [false 2]]
    ["closure list" 9]
    ["walk range" [0 2 4 6 8]]
    ["flag range" [false 5]]
    ["closure range" 10]
    ["walk nil" []]
    ["flag nil" [false 0]]
    ["closure nil" 0]
    ["walk sevens" [14 2 14]]
    ["flag sevens" [true 3]]
    ["closure sevens" 15]
    ["destructure" 44]
    ["destructure-map" 26]
    ["straight 0" 2]
    ["double-n 0" []]
    ["straight 5" 12]
    ["double-n 5" [0 1 2 3 4]]
    ["straight 2.5" 7.0]
    ["double-n 2.5" [0 1 2]]
    ["straight -1" 0]
    ["double-n -1" []]
    ["straight 7/2" 9N]
    ["double-n 7/2" [0 1 2 3]]
    ["straight 3N" 8N]
    ["double-n 3N" [0 1 2]]
    ["returned" [:atom 2]]
    ["swap-value" 6]
    ["watch" [[0 1] [1 2]]]
    ["cas" 5]
    ["try" 6]
    ["pmap" 4950]
    ["shadow" 0]
    ["in-map" {:v 2}]
    ["vals" [3 13]]
    ["rd1 0" []]
    ["rd1 1" [0]]
    ["rd1 5" [0 1 2 3 4]]
    ["rd1 2.5" [0 1 2]]
    ["rd1 -3" []]
    ["rd1 7/2" [0 1 2 3]]
    ["rd1 3N" [0 1 2]]
    ["rd2 2 6" [2 3 4 5]]
    ["rd2 5 2" []]
    ["rd2 0.5 3" [0.5 1.5 2.5]]
    ["rd2 -2 2" [-2 -1 0 1]]
    ["rd2 1 2.5" [1 2]]
    ["rd2 3 3" []]
    ["rd-two 0" []]
    ["rd-when 0" []]
    ["rd-destr 0" 0]
    ["rd-two 1" []]
    ["rd-when 1" [[0 1] [0 2]]]
    ["rd-destr 1" 2]
    ["rd-two 4" [[1 0] [2 0] [2 1] [3 0] [3 1] [3 2]]]
    ["rd-when 4" [[0 1] [0 2] [1 0] [1 2] [2 0] [2 1] [3 0] [3 1] [3 2]]]
    ["rd-destr 4" 8]])

(deftest every-shape-answers-clojures
  (let [want (into {} expected)]
    (doseq [[nm f] cases]
      (testing nm
        (is (= (get want nm) (f)))))))

(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

;; the qualifying shapes write no atom: 10,000 units of museum c16's counter make fewer blocks than one a hundred units
;; (as an atom: 6.79 a unit, measured on the shipped pair)
(deftest an-unshared-atom-builds-nothing-a-write
  (let [[r n] (allocs (fn [] (q-counter 10000)))]
    (is (= [4995000 5000] r))
    (is (< n 100)))
  (let [[r n] (allocs (fn [] (q-dotimes 10000)))]
    (is (= 49995000 r))
    (is (< n 100))))
