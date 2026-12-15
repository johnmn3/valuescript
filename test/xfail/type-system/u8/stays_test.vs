;; vs-test-timeout: 300
;; gaps: TS-U8.9
(ns stays-test
  "Unit 8 of docs/type-system/PLAN.md (spec docs/type-system/U8-retire-shape-passes.md §1.2, the rows marked STAYS): the
   shape passes no typed rule of units 2, 3 or 5 covers stay in the tree, and still fire once their neighbours retire.
   They are PAR (analyzer.vs par-site?), F6 C9 (f6-c9-site), F6 DIRECT (f6-direct-walk), DEFER (rd-hook?), F5 AGG and its
   census (agg-walk-top, agg-census-root!), F6 S1 (f6-s1-top), F6 FWD (f6-fwd-note-form!), the T8 hoist (h8-loop-site)
   with the zh-walk driver that reaches it (zh-walk-top), the four doors (gd-get-form, sd-str-form, td-form,
   rd-reset-form), F1's verdict notes that AGG, ZH and PAR read (f1-note-def!, f1-premark-redefs!), the kernel's
   inliner, unique-use and borrow walks (program_runtime.vs il_root, uq_root, bw_root), the macros' user-facing auto
   walk (macros.vs auto-walk-form, expand-auto-ns) and the purity join F1 reads (purity-join).
   The reason each stays is in the spec's table: the plan names no typed rule for a parallel split, a cross-chunk merge,
   the byte row or a deferred def, and the doors are the Any path every typed rule falls back to.
   Red today: the first deftest asserts the neighbours are retired (gone from analyzer.vs, or all named in
   VS_SHAPE_OFF), and today every one is in the tree and nothing reads VS_SHAPE_OFF. The other deftests are the stays'
   own pins' key cases, run in that state: t8_hoist_test.vs:28-39 (a step fn stays for the fold, under 1 allocation an
   element) and get_door_test.vs:13-50 (the GET door's answers)."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]))

(def analyzer-src (slurp "src/vs/analyzer.vs"))
(def macros-src (slurp "src/vs/macros.vs"))
(def kernel-src (slurp "src/vs/kernel/wasm/program_runtime.vs"))
(defn- shape-off [] (set (str/split (or (System/getenv "VS_SHAPE_OFF") "") #",")))

;; every pass units 2, 3 and 5 subsume: [file-src marker key], as retire_by_u2/u3/u5_test.vs spell them
(def retired
  [[analyzer-src "(defn tuple-lit? " "tuple"]
   [analyzer-src "(defn esc-sra-let " "esc"] [analyzer-src "(defn ua-let-form1 " "ua"]
   [analyzer-src "(defn zh-loop-site " "zh-loop"] [analyzer-src "(defn ksr-walk-top " "ksr"]
   [analyzer-src "(defn sbv-let-form " "sbv"] [analyzer-src "(defn rv-form " "rv"]
   [analyzer-src "(defn rvm-hit " "rvm"] [analyzer-src "(defn cvw-loop-form " "cvw"]
   [kernel-src "(dvw_walk (wasm/+ hold 24))" "dvw"] [analyzer-src "(defn lu-let-form " "lu"]
   [analyzer-src "(defn line-src-form " "ls"] [analyzer-src "(defn rng-doseq-form " "rng"]
   [analyzer-src "(defn sc-loop-site " "sc"] [analyzer-src "(defn tc-loop-site " "tc"]
   [analyzer-src "(defn rm-site " "rm"] [analyzer-src "(defn zh-sp-site " "zh-sp"]
   [analyzer-src "(defn zh-site " "zh-reduce"] [analyzer-src "(defn f6-lin-site " "f6-lin"]
   [analyzer-src "(vs.macros/auto-walk-form f1 true)" "arrow"]])

(deftest ts-u8-9-the-neighbours-are-retired
  (doseq [[src marker k] retired]
    (testing k
      (is (or (not (str/includes? src marker)) (contains? (shape-off) k))
          (str marker " is gone, or VS_SHAPE_OFF names " k)))))

(deftest ts-u8-9-the-stays-are-in-the-tree
  (doseq [d ["par-site?" "f6-c9-site" "f6-direct-walk" "rd-hook?" "agg-walk-top" "agg-census-root!" "f6-s1-top"
             "f6-fwd-note-form!" "h8-loop-site" "zh-walk-top" "gd-get-form" "sd-str-form" "td-form" "rd-reset-form"
             "f1-note-def!" "f1-premark-redefs!"]]
    (is (str/includes? analyzer-src (str "(defn " d " ")) (str "analyzer.vs keeps " d)))
  (doseq [d ["il_root" "uq_root" "bw_root"]]
    (is (str/includes? kernel-src (str "(wasm/defn- " d " ")) (str "program_runtime.vs keeps " d)))
  (doseq [d ["auto-walk-form" "expand-auto-ns" "purity-join" "agg-walk-form"]]
    (is (str/includes? macros-src (str "(defn " d " ")) (str "macros.vs keeps " d)))
  (doseq [s ["VS_PAR" "VS_F5" "VS_F6_FWD"]]
    (is (str/includes? analyzer-src (str "(System/getenv \"" s "\")")) (str "analyzer.vs still reads " s)))
  (is (str/includes? macros-src "(System/getenv \"VS_F6\")") "macros.vs still reads VS_F6"))

;; t8_hoist_test.vs:28-39: a step fn stays for the fold. F1's fold reads map's step by its name; with F1 retired the
;; fused pipeline is unit 5's, and it must still walk the vector with no seq cell an element
(defn fn-over-map [n v] (loop [k 0 acc 0] (if (< k n) (recur (inc k) (reduce (fn [a x] (+ a x)) acc (map inc v))) acc)))
(defn- allocs-per-element [n v]
  (vs.core/start-alloc-tracking)
  (let [r (fn-over-map n v)] [r (/ (double (reduce + (map :allocs (vs.core/stop-alloc-tracking)))) (* n (count v)))]))

(deftest ts-u8-9-the-t8-hoist-still-serves-the-fold
  (let [[r a] (allocs-per-element 10 (vec (range 1000)))]
    (is (= 5005000 r))
    (is (< a 1) (str "allocations an element: " a))))

;; t8_hoist_test.vs:7: the hoist itself, and :13: a with-redefs inside the loop keeps its meaning
(defn swap-sum [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a + i) (recur (inc i))) @a))))
(defn redef [n] (loop [i 0 out []] (if (< i n) (recur (inc i) (conj out (with-redefs [identity (fn [_] :r)] (map identity [i])))) out)))

(deftest ts-u8-9-the-t8-hoist-answers
  (is (= 45 (swap-sum 10)))
  (is (= [[:r]] (mapv vec (redef 1)))))

;; get_door_test.vs:13-50: the GET door is the Any path; its answers are Clojure's whatever retired around it
(defrecord R [a b])

(deftest ts-u8-9-the-get-door-answers
  (let [m (zipmap [:a :b :c] [1 2 nil])
        r (R. 1 nil)]
    (is (= 1 (get m :a)))
    (is (nil? (get m :c :nf)) "a key holding nil is present")
    (is (= :nf (:z m :nf)))
    (is (identical? m (get m :z m)))
    (is (= 1 (:a r)))
    (is (nil? (get r :b :nf)) "a field holding nil is present")))
