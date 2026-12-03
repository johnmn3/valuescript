;; doseq_cursor_test.vs — perf-C (2026-12-01): doseq's CURSOR WALK (macros.vs build-for-loops). Over a kernel vector the
;; walk keeps the collection and an index and reads (nth c i) — no seq cell an element; any other collection walks its seq
;; as before, in the same loop. MEASURED before (shipped pair fa6ad04c, one thread, a 1,000-long vector): the seq walk
;; 3,691 ns and 2.55 allocations an element, (doseq [x v] (swap! a + x)) 9,047-9,211 and 3.83.
;; EVERY expected value is JVM Clojure 1.12's, generated (shapes.clj on this box, 2026-12-01): twelve shapes — plain,
;; :when, :while, :let, nested, a nested binding that depends on the outer, an inner :while, destructuring with &, a count,
;; the nil answer, a throw mid-walk, three bindings — over sixteen sources; :throws where Clojure throws.
(ns doseq-cursor-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn d-plain [c] (let [a (atom [])] (doseq [x c] (swap! a conj x)) @a))
(defn d-when [c] (let [a (atom [])] (doseq [x c :when (not (nil? x))] (swap! a conj x)) @a))
(defn d-while [c] (let [a (atom [])] (doseq [x c :while (not= x 3)] (swap! a conj x)) @a))
(defn d-let [c] (let [a (atom [])] (doseq [x c :let [y [x x]]] (swap! a conj y)) @a))
(defn d-nested [c] (let [a (atom [])] (doseq [x c y [1 2]] (swap! a conj [x y])) @a))
(defn d-nested-dep [c] (let [a (atom [])] (doseq [x c y (if (vector? x) x [x])] (swap! a conj y)) @a))
(defn d-inner-while [c] (let [a (atom [])] (doseq [x c y [10 20 30] :while (< y 30)] (swap! a conj [x y])) @a))
(defn d-destr [c] (let [a (atom [])] (doseq [[p & q] c] (swap! a conj [p q])) @a))
(defn d-count [c] (let [a (atom 0)] (doseq [_ c] (swap! a inc)) @a))
(defn d-ret [c] (doseq [x c] x))
(defn d-throw [c] (let [a (atom [])] (try (doseq [x c] (when (= x 2) (throw (ex-info "stop" {}))) (swap! a conj x)) (catch Exception _ (swap! a conj :caught))) @a))
(defn d-three [c] (let [a (atom [])] (doseq [x c y c :when (= x y) z [x]] (swap! a conj z)) @a))

(def shapes
  {"plain" d-plain "when" d-when "while" d-while "let" d-let "nested" d-nested "nested-dep" d-nested-dep
   "inner-while" d-inner-while "destr" d-destr "count" d-count "ret" d-ret "throw" d-throw "three" d-three})

(def srcs
  {"empty" [] "one" [7] "v33" (vec (range 33)) "v100" (vec (range 100)) "sub" (subvec (vec (range 100)) 10 45)
   "nil" nil "lst" (apply list (range 6)) "rng" (range 6) "lazy" (map inc (range 6)) "map1" {:a 1}
   "entry" (first {:a 1}) "set1" #{1} "str" "hey" "pairs" [[1 2 3] [4] []] "lpairs" (list (list 1 2) (list 3))
   "mixed" [1 :k "s" nil 2.5 [3]]})

;; [shape source Clojure's answer]
(def expected
  '[["plain" "empty" []]
    ["plain" "one" [7]]
    ["plain" "v33" [0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32]]
    ["plain" "v100" [0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44 45 46 47 48 49 50 51 52 53 54 55 56 57 58 59 60 61 62 63 64 65 66 67 68 69 70 71 72 73 74 75 76 77 78 79 80 81 82 83 84 85 86 87 88 89 90 91 92 93 94 95 96 97 98 99]]
    ["plain" "sub" [10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44]]
    ["plain" "nil" []]
    ["plain" "lst" [0 1 2 3 4 5]]
    ["plain" "rng" [0 1 2 3 4 5]]
    ["plain" "lazy" [1 2 3 4 5 6]]
    ["plain" "map1" [[:a 1]]]
    ["plain" "entry" [:a 1]]
    ["plain" "set1" [1]]
    ["plain" "str" [\h \e \y]]
    ["plain" "pairs" [[1 2 3] [4] []]]
    ["plain" "lpairs" [(1 2) (3)]]
    ["plain" "mixed" [1 :k "s" nil 2.5 [3]]]
    ["when" "empty" []]
    ["when" "one" [7]]
    ["when" "v33" [0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32]]
    ["when" "v100" [0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44 45 46 47 48 49 50 51 52 53 54 55 56 57 58 59 60 61 62 63 64 65 66 67 68 69 70 71 72 73 74 75 76 77 78 79 80 81 82 83 84 85 86 87 88 89 90 91 92 93 94 95 96 97 98 99]]
    ["when" "sub" [10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44]]
    ["when" "nil" []]
    ["when" "lst" [0 1 2 3 4 5]]
    ["when" "rng" [0 1 2 3 4 5]]
    ["when" "lazy" [1 2 3 4 5 6]]
    ["when" "map1" [[:a 1]]]
    ["when" "entry" [:a 1]]
    ["when" "set1" [1]]
    ["when" "str" [\h \e \y]]
    ["when" "pairs" [[1 2 3] [4] []]]
    ["when" "lpairs" [(1 2) (3)]]
    ["when" "mixed" [1 :k "s" 2.5 [3]]]
    ["while" "empty" []]
    ["while" "one" [7]]
    ["while" "v33" [0 1 2]]
    ["while" "v100" [0 1 2]]
    ["while" "sub" [10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44]]
    ["while" "nil" []]
    ["while" "lst" [0 1 2]]
    ["while" "rng" [0 1 2]]
    ["while" "lazy" [1 2]]
    ["while" "map1" [[:a 1]]]
    ["while" "entry" [:a 1]]
    ["while" "set1" [1]]
    ["while" "str" [\h \e \y]]
    ["while" "pairs" [[1 2 3] [4] []]]
    ["while" "lpairs" [(1 2) (3)]]
    ["while" "mixed" [1 :k "s" nil 2.5 [3]]]
    ["let" "empty" []]
    ["let" "one" [[7 7]]]
    ["let" "v33" [[0 0] [1 1] [2 2] [3 3] [4 4] [5 5] [6 6] [7 7] [8 8] [9 9] [10 10] [11 11] [12 12] [13 13] [14 14] [15 15] [16 16] [17 17] [18 18] [19 19] [20 20] [21 21] [22 22] [23 23] [24 24] [25 25] [26 26] [27 27] [28 28] [29 29] [30 30] [31 31] [32 32]]]
    ["let" "v100" [[0 0] [1 1] [2 2] [3 3] [4 4] [5 5] [6 6] [7 7] [8 8] [9 9] [10 10] [11 11] [12 12] [13 13] [14 14] [15 15] [16 16] [17 17] [18 18] [19 19] [20 20] [21 21] [22 22] [23 23] [24 24] [25 25] [26 26] [27 27] [28 28] [29 29] [30 30] [31 31] [32 32] [33 33] [34 34] [35 35] [36 36] [37 37] [38 38] [39 39] [40 40] [41 41] [42 42] [43 43] [44 44] [45 45] [46 46] [47 47] [48 48] [49 49] [50 50] [51 51] [52 52] [53 53] [54 54] [55 55] [56 56] [57 57] [58 58] [59 59] [60 60] [61 61] [62 62] [63 63] [64 64] [65 65] [66 66] [67 67] [68 68] [69 69] [70 70] [71 71] [72 72] [73 73] [74 74] [75 75] [76 76] [77 77] [78 78] [79 79] [80 80] [81 81] [82 82] [83 83] [84 84] [85 85] [86 86] [87 87] [88 88] [89 89] [90 90] [91 91] [92 92] [93 93] [94 94] [95 95] [96 96] [97 97] [98 98] [99 99]]]
    ["let" "sub" [[10 10] [11 11] [12 12] [13 13] [14 14] [15 15] [16 16] [17 17] [18 18] [19 19] [20 20] [21 21] [22 22] [23 23] [24 24] [25 25] [26 26] [27 27] [28 28] [29 29] [30 30] [31 31] [32 32] [33 33] [34 34] [35 35] [36 36] [37 37] [38 38] [39 39] [40 40] [41 41] [42 42] [43 43] [44 44]]]
    ["let" "nil" []]
    ["let" "lst" [[0 0] [1 1] [2 2] [3 3] [4 4] [5 5]]]
    ["let" "rng" [[0 0] [1 1] [2 2] [3 3] [4 4] [5 5]]]
    ["let" "lazy" [[1 1] [2 2] [3 3] [4 4] [5 5] [6 6]]]
    ["let" "map1" [[[:a 1] [:a 1]]]]
    ["let" "entry" [[:a :a] [1 1]]]
    ["let" "set1" [[1 1]]]
    ["let" "str" [[\h \h] [\e \e] [\y \y]]]
    ["let" "pairs" [[[1 2 3] [1 2 3]] [[4] [4]] [[] []]]]
    ["let" "lpairs" [[(1 2) (1 2)] [(3) (3)]]]
    ["let" "mixed" [[1 1] [:k :k] ["s" "s"] [nil nil] [2.5 2.5] [[3] [3]]]]
    ["nested" "empty" []]
    ["nested" "one" [[7 1] [7 2]]]
    ["nested" "v33" [[0 1] [0 2] [1 1] [1 2] [2 1] [2 2] [3 1] [3 2] [4 1] [4 2] [5 1] [5 2] [6 1] [6 2] [7 1] [7 2] [8 1] [8 2] [9 1] [9 2] [10 1] [10 2] [11 1] [11 2] [12 1] [12 2] [13 1] [13 2] [14 1] [14 2] [15 1] [15 2] [16 1] [16 2] [17 1] [17 2] [18 1] [18 2] [19 1] [19 2] [20 1] [20 2] [21 1] [21 2] [22 1] [22 2] [23 1] [23 2] [24 1] [24 2] [25 1] [25 2] [26 1] [26 2] [27 1] [27 2] [28 1] [28 2] [29 1] [29 2] [30 1] [30 2] [31 1] [31 2] [32 1] [32 2]]]
    ["nested" "v100" [[0 1] [0 2] [1 1] [1 2] [2 1] [2 2] [3 1] [3 2] [4 1] [4 2] [5 1] [5 2] [6 1] [6 2] [7 1] [7 2] [8 1] [8 2] [9 1] [9 2] [10 1] [10 2] [11 1] [11 2] [12 1] [12 2] [13 1] [13 2] [14 1] [14 2] [15 1] [15 2] [16 1] [16 2] [17 1] [17 2] [18 1] [18 2] [19 1] [19 2] [20 1] [20 2] [21 1] [21 2] [22 1] [22 2] [23 1] [23 2] [24 1] [24 2] [25 1] [25 2] [26 1] [26 2] [27 1] [27 2] [28 1] [28 2] [29 1] [29 2] [30 1] [30 2] [31 1] [31 2] [32 1] [32 2] [33 1] [33 2] [34 1] [34 2] [35 1] [35 2] [36 1] [36 2] [37 1] [37 2] [38 1] [38 2] [39 1] [39 2] [40 1] [40 2] [41 1] [41 2] [42 1] [42 2] [43 1] [43 2] [44 1] [44 2] [45 1] [45 2] [46 1] [46 2] [47 1] [47 2] [48 1] [48 2] [49 1] [49 2] [50 1] [50 2] [51 1] [51 2] [52 1] [52 2] [53 1] [53 2] [54 1] [54 2] [55 1] [55 2] [56 1] [56 2] [57 1] [57 2] [58 1] [58 2] [59 1] [59 2] [60 1] [60 2] [61 1] [61 2] [62 1] [62 2] [63 1] [63 2] [64 1] [64 2] [65 1] [65 2] [66 1] [66 2] [67 1] [67 2] [68 1] [68 2] [69 1] [69 2] [70 1] [70 2] [71 1] [71 2] [72 1] [72 2] [73 1] [73 2] [74 1] [74 2] [75 1] [75 2] [76 1] [76 2] [77 1] [77 2] [78 1] [78 2] [79 1] [79 2] [80 1] [80 2] [81 1] [81 2] [82 1] [82 2] [83 1] [83 2] [84 1] [84 2] [85 1] [85 2] [86 1] [86 2] [87 1] [87 2] [88 1] [88 2] [89 1] [89 2] [90 1] [90 2] [91 1] [91 2] [92 1] [92 2] [93 1] [93 2] [94 1] [94 2] [95 1] [95 2] [96 1] [96 2] [97 1] [97 2] [98 1] [98 2] [99 1] [99 2]]]
    ["nested" "sub" [[10 1] [10 2] [11 1] [11 2] [12 1] [12 2] [13 1] [13 2] [14 1] [14 2] [15 1] [15 2] [16 1] [16 2] [17 1] [17 2] [18 1] [18 2] [19 1] [19 2] [20 1] [20 2] [21 1] [21 2] [22 1] [22 2] [23 1] [23 2] [24 1] [24 2] [25 1] [25 2] [26 1] [26 2] [27 1] [27 2] [28 1] [28 2] [29 1] [29 2] [30 1] [30 2] [31 1] [31 2] [32 1] [32 2] [33 1] [33 2] [34 1] [34 2] [35 1] [35 2] [36 1] [36 2] [37 1] [37 2] [38 1] [38 2] [39 1] [39 2] [40 1] [40 2] [41 1] [41 2] [42 1] [42 2] [43 1] [43 2] [44 1] [44 2]]]
    ["nested" "nil" []]
    ["nested" "lst" [[0 1] [0 2] [1 1] [1 2] [2 1] [2 2] [3 1] [3 2] [4 1] [4 2] [5 1] [5 2]]]
    ["nested" "rng" [[0 1] [0 2] [1 1] [1 2] [2 1] [2 2] [3 1] [3 2] [4 1] [4 2] [5 1] [5 2]]]
    ["nested" "lazy" [[1 1] [1 2] [2 1] [2 2] [3 1] [3 2] [4 1] [4 2] [5 1] [5 2] [6 1] [6 2]]]
    ["nested" "map1" [[[:a 1] 1] [[:a 1] 2]]]
    ["nested" "entry" [[:a 1] [:a 2] [1 1] [1 2]]]
    ["nested" "set1" [[1 1] [1 2]]]
    ["nested" "str" [[\h 1] [\h 2] [\e 1] [\e 2] [\y 1] [\y 2]]]
    ["nested" "pairs" [[[1 2 3] 1] [[1 2 3] 2] [[4] 1] [[4] 2] [[] 1] [[] 2]]]
    ["nested" "lpairs" [[(1 2) 1] [(1 2) 2] [(3) 1] [(3) 2]]]
    ["nested" "mixed" [[1 1] [1 2] [:k 1] [:k 2] ["s" 1] ["s" 2] [nil 1] [nil 2] [2.5 1] [2.5 2] [[3] 1] [[3] 2]]]
    ["nested-dep" "empty" []]
    ["nested-dep" "one" [7]]
    ["nested-dep" "v33" [0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32]]
    ["nested-dep" "v100" [0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44 45 46 47 48 49 50 51 52 53 54 55 56 57 58 59 60 61 62 63 64 65 66 67 68 69 70 71 72 73 74 75 76 77 78 79 80 81 82 83 84 85 86 87 88 89 90 91 92 93 94 95 96 97 98 99]]
    ["nested-dep" "sub" [10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44]]
    ["nested-dep" "nil" []]
    ["nested-dep" "lst" [0 1 2 3 4 5]]
    ["nested-dep" "rng" [0 1 2 3 4 5]]
    ["nested-dep" "lazy" [1 2 3 4 5 6]]
    ["nested-dep" "map1" [:a 1]]
    ["nested-dep" "entry" [:a 1]]
    ["nested-dep" "set1" [1]]
    ["nested-dep" "str" [\h \e \y]]
    ["nested-dep" "pairs" [1 2 3 4]]
    ["nested-dep" "lpairs" [(1 2) (3)]]
    ["nested-dep" "mixed" [1 :k "s" nil 2.5 3]]
    ["inner-while" "empty" []]
    ["inner-while" "one" [[7 10] [7 20]]]
    ["inner-while" "v33" [[0 10] [0 20] [1 10] [1 20] [2 10] [2 20] [3 10] [3 20] [4 10] [4 20] [5 10] [5 20] [6 10] [6 20] [7 10] [7 20] [8 10] [8 20] [9 10] [9 20] [10 10] [10 20] [11 10] [11 20] [12 10] [12 20] [13 10] [13 20] [14 10] [14 20] [15 10] [15 20] [16 10] [16 20] [17 10] [17 20] [18 10] [18 20] [19 10] [19 20] [20 10] [20 20] [21 10] [21 20] [22 10] [22 20] [23 10] [23 20] [24 10] [24 20] [25 10] [25 20] [26 10] [26 20] [27 10] [27 20] [28 10] [28 20] [29 10] [29 20] [30 10] [30 20] [31 10] [31 20] [32 10] [32 20]]]
    ["inner-while" "v100" [[0 10] [0 20] [1 10] [1 20] [2 10] [2 20] [3 10] [3 20] [4 10] [4 20] [5 10] [5 20] [6 10] [6 20] [7 10] [7 20] [8 10] [8 20] [9 10] [9 20] [10 10] [10 20] [11 10] [11 20] [12 10] [12 20] [13 10] [13 20] [14 10] [14 20] [15 10] [15 20] [16 10] [16 20] [17 10] [17 20] [18 10] [18 20] [19 10] [19 20] [20 10] [20 20] [21 10] [21 20] [22 10] [22 20] [23 10] [23 20] [24 10] [24 20] [25 10] [25 20] [26 10] [26 20] [27 10] [27 20] [28 10] [28 20] [29 10] [29 20] [30 10] [30 20] [31 10] [31 20] [32 10] [32 20] [33 10] [33 20] [34 10] [34 20] [35 10] [35 20] [36 10] [36 20] [37 10] [37 20] [38 10] [38 20] [39 10] [39 20] [40 10] [40 20] [41 10] [41 20] [42 10] [42 20] [43 10] [43 20] [44 10] [44 20] [45 10] [45 20] [46 10] [46 20] [47 10] [47 20] [48 10] [48 20] [49 10] [49 20] [50 10] [50 20] [51 10] [51 20] [52 10] [52 20] [53 10] [53 20] [54 10] [54 20] [55 10] [55 20] [56 10] [56 20] [57 10] [57 20] [58 10] [58 20] [59 10] [59 20] [60 10] [60 20] [61 10] [61 20] [62 10] [62 20] [63 10] [63 20] [64 10] [64 20] [65 10] [65 20] [66 10] [66 20] [67 10] [67 20] [68 10] [68 20] [69 10] [69 20] [70 10] [70 20] [71 10] [71 20] [72 10] [72 20] [73 10] [73 20] [74 10] [74 20] [75 10] [75 20] [76 10] [76 20] [77 10] [77 20] [78 10] [78 20] [79 10] [79 20] [80 10] [80 20] [81 10] [81 20] [82 10] [82 20] [83 10] [83 20] [84 10] [84 20] [85 10] [85 20] [86 10] [86 20] [87 10] [87 20] [88 10] [88 20] [89 10] [89 20] [90 10] [90 20] [91 10] [91 20] [92 10] [92 20] [93 10] [93 20] [94 10] [94 20] [95 10] [95 20] [96 10] [96 20] [97 10] [97 20] [98 10] [98 20] [99 10] [99 20]]]
    ["inner-while" "sub" [[10 10] [10 20] [11 10] [11 20] [12 10] [12 20] [13 10] [13 20] [14 10] [14 20] [15 10] [15 20] [16 10] [16 20] [17 10] [17 20] [18 10] [18 20] [19 10] [19 20] [20 10] [20 20] [21 10] [21 20] [22 10] [22 20] [23 10] [23 20] [24 10] [24 20] [25 10] [25 20] [26 10] [26 20] [27 10] [27 20] [28 10] [28 20] [29 10] [29 20] [30 10] [30 20] [31 10] [31 20] [32 10] [32 20] [33 10] [33 20] [34 10] [34 20] [35 10] [35 20] [36 10] [36 20] [37 10] [37 20] [38 10] [38 20] [39 10] [39 20] [40 10] [40 20] [41 10] [41 20] [42 10] [42 20] [43 10] [43 20] [44 10] [44 20]]]
    ["inner-while" "nil" []]
    ["inner-while" "lst" [[0 10] [0 20] [1 10] [1 20] [2 10] [2 20] [3 10] [3 20] [4 10] [4 20] [5 10] [5 20]]]
    ["inner-while" "rng" [[0 10] [0 20] [1 10] [1 20] [2 10] [2 20] [3 10] [3 20] [4 10] [4 20] [5 10] [5 20]]]
    ["inner-while" "lazy" [[1 10] [1 20] [2 10] [2 20] [3 10] [3 20] [4 10] [4 20] [5 10] [5 20] [6 10] [6 20]]]
    ["inner-while" "map1" [[[:a 1] 10] [[:a 1] 20]]]
    ["inner-while" "entry" [[:a 10] [:a 20] [1 10] [1 20]]]
    ["inner-while" "set1" [[1 10] [1 20]]]
    ["inner-while" "str" [[\h 10] [\h 20] [\e 10] [\e 20] [\y 10] [\y 20]]]
    ["inner-while" "pairs" [[[1 2 3] 10] [[1 2 3] 20] [[4] 10] [[4] 20] [[] 10] [[] 20]]]
    ["inner-while" "lpairs" [[(1 2) 10] [(1 2) 20] [(3) 10] [(3) 20]]]
    ["inner-while" "mixed" [[1 10] [1 20] [:k 10] [:k 20] ["s" 10] ["s" 20] [nil 10] [nil 20] [2.5 10] [2.5 20] [[3] 10] [[3] 20]]]
    ["destr" "empty" []]
    ["destr" "one" :throws]
    ["destr" "v33" :throws]
    ["destr" "v100" :throws]
    ["destr" "sub" :throws]
    ["destr" "nil" []]
    ["destr" "lst" :throws]
    ["destr" "rng" :throws]
    ["destr" "lazy" :throws]
    ["destr" "map1" [[:a (1)]]]
    ["destr" "entry" :throws]
    ["destr" "set1" :throws]
    ["destr" "str" :throws]
    ["destr" "pairs" [[1 (2 3)] [4 nil] [nil nil]]]
    ["destr" "lpairs" [[1 (2)] [3 nil]]]
    ["destr" "mixed" :throws]
    ["count" "empty" 0]
    ["count" "one" 1]
    ["count" "v33" 33]
    ["count" "v100" 100]
    ["count" "sub" 35]
    ["count" "nil" 0]
    ["count" "lst" 6]
    ["count" "rng" 6]
    ["count" "lazy" 6]
    ["count" "map1" 1]
    ["count" "entry" 2]
    ["count" "set1" 1]
    ["count" "str" 3]
    ["count" "pairs" 3]
    ["count" "lpairs" 2]
    ["count" "mixed" 6]
    ["ret" "empty" nil]
    ["ret" "one" nil]
    ["ret" "v33" nil]
    ["ret" "v100" nil]
    ["ret" "sub" nil]
    ["ret" "nil" nil]
    ["ret" "lst" nil]
    ["ret" "rng" nil]
    ["ret" "lazy" nil]
    ["ret" "map1" nil]
    ["ret" "entry" nil]
    ["ret" "set1" nil]
    ["ret" "str" nil]
    ["ret" "pairs" nil]
    ["ret" "lpairs" nil]
    ["ret" "mixed" nil]
    ["throw" "empty" []]
    ["throw" "one" [7]]
    ["throw" "v33" [0 1 :caught]]
    ["throw" "v100" [0 1 :caught]]
    ["throw" "sub" [10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44]]
    ["throw" "nil" []]
    ["throw" "lst" [0 1 :caught]]
    ["throw" "rng" [0 1 :caught]]
    ["throw" "lazy" [1 :caught]]
    ["throw" "map1" [[:a 1]]]
    ["throw" "entry" [:a 1]]
    ["throw" "set1" [1]]
    ["throw" "str" [\h \e \y]]
    ["throw" "pairs" [[1 2 3] [4] []]]
    ["throw" "lpairs" [(1 2) (3)]]
    ["throw" "mixed" [1 :k "s" nil 2.5 [3]]]
    ["three" "empty" []]
    ["three" "one" [7]]
    ["three" "v33" [0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32]]
    ["three" "v100" [0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44 45 46 47 48 49 50 51 52 53 54 55 56 57 58 59 60 61 62 63 64 65 66 67 68 69 70 71 72 73 74 75 76 77 78 79 80 81 82 83 84 85 86 87 88 89 90 91 92 93 94 95 96 97 98 99]]
    ["three" "sub" [10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44]]
    ["three" "nil" []]
    ["three" "lst" [0 1 2 3 4 5]]
    ["three" "rng" [0 1 2 3 4 5]]
    ["three" "lazy" [1 2 3 4 5 6]]
    ["three" "map1" [[:a 1]]]
    ["three" "entry" [:a 1]]
    ["three" "set1" [1]]
    ["three" "str" [\h \e \y]]
    ["three" "pairs" [[1 2 3] [4] []]]
    ["three" "lpairs" [(1 2) (3)]]
    ["three" "mixed" [1 :k "s" nil 2.5 [3]]]])

(deftest every-walk-answers-clojures
  (doseq [[sn vn want] expected]
    (let [f (get shapes sn) v (get srcs vn)]
      (testing (str sn " over " vn)
        (if (= want :throws)
          (is (thrown? Exception (f v)))
          (is (= want (f v))))))))

(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

;; THE WALK ITSELF MAKES NOTHING AN ELEMENT up to index 65,535, and one block an element past it: there the index is a
;; Long of 65,536 or more, which is a block when it crosses a call (docs/wave8-perf/PLAN.md M4), and (nth c i) is a call —
;; exactly what a plain (nth v i) loop over the same vector makes. The seq walk made 2.55 an element from the first.
;; MEASURED on this unit's first pair 0e64add94042e52a, one thread, blocks a walk, the body (when (= x 7) …):
;;   1,000 elements 27 · 65,536 elements 7 · 65,600 elements 71 · 100,000 elements 34,472 (a plain nth loop: 34,466).
;; The body is the pin's own to keep small: this file's first pin compared each element with 99,999 — (= x k) with k a
;; Long of 65,536 or more is ALSO a block a call (the same M4; MEASURED there: 65,673 blocks over 65,600 elements with
;; k = 65,599 against 71 with k = 7) — and failed for the body's reason, not the walk's. The plan's U1 (no number is a
;; block) takes both to none.
(defn d-find [c k] (let [a (atom nil)] (doseq [x c] (when (= x k) (reset! a x))) @a))
(deftest a-walk-over-a-vector-builds-nothing-an-element
  (let [v (vec (range 1000))
        [r n] (allocs (fn [] (d-find v 7)))]
    (is (= 7 r))
    (is (< n 100)))
  (let [v (vec (range 65536))
        [r n] (allocs (fn [] (d-find v 7)))]
    (is (= 7 r))
    (is (< n 100)))
  ;; past index 65,535: one block an index, no more
  (let [v (vec (range 100000))
        [r n] (allocs (fn [] (d-find v 7)))]
    (is (= 7 r))
    (is (< n (+ 100 (- 100000 65536))))))

;; the collection is evaluated ONCE, before the walk
(deftest the-collection-is-evaluated-once
  (let [calls (atom 0)
        out (atom [])]
    (doseq [x (do (swap! calls inc) [1 2 3])] (swap! out conj x))
    (is (= 1 @calls))
    (is (= [1 2 3] @out))))

;; A LAZY SEQ'S HEAD IS LET GO AS THE WALK ADVANCES: nothing but the loop's own local holds what is walked. Live blocks
;; read at the LAST element of a 2,000-long and of a 20,000-long lazy seq no program names differ by far less than the
;; 18,000 cells a held head keeps. MEASURED as programs on the shipped pair fa6ad04c
;; (bench/perfc/runs-2026-12-01/doseq-cursor-hand-gate.txt): the walk as built -302; a draft that bound the collection in a
;; let around the loop +18,649.
(defn- live-blocks [] (reduce + (:live (:classes (m/snapshot)))))
(defn lazy-of [n] (map (fn [i] (+ i 1)) (range n)))
(defn live-at-last [n]
  (let [out (atom 0)]
    (doseq [x (lazy-of n)] (when (= x n) (reset! out (live-blocks))))
    @out))
(deftest a-lazy-seqs-head-is-let-go-as-the-walk-advances
  (live-at-last 2000)
  (let [a (live-at-last 2000)
        b (live-at-last 20000)]
    (is (< (- b a) 6000))))
