;; vs-test-timeout: 300
;; gaps: TS-U8.1
(ns retire-by-u2-test
  "Unit 8 of docs/type-system/PLAN.md (spec docs/type-system/U8-retire-shape-passes.md): the shape passes that unit 2
   (unboxing from types) subsumes. THE SMALL VECTOR's opt-in lowering (analyzer.vs tuple-lit? / tuple-lit-form, under
   VS_TUPLE=lit; VS_TUPLE=force's tuple-force?) becomes the type table's tuple [T…] (docs/wave8-perf/P3-immediates.md
   §5.2, line 159); the rung's per-rule switches (jit_wasm.vs w5-f3-on-bit / w5-f3-read-mask: VS_F3a … VS_F3j and
   VS_T1) become typed rules that are always on, since unit 2's done bar has the rung read the table. The pins keep
   their answers and bounds: jit_long_rung_test.vs's loops under its 1,000-block bound, rung_loop_test.vs's answers,
   small_vector_tuple_test.vs's vector contract.
   Red today: the switches and tuple-lit? are in the tree (jit_wasm.vs 2182-2189, analyzer.vs 469-536,
   src/vs/main/build.vs 251-265)."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]))

(def analyzer-src (slurp "src/vs/analyzer.vs"))
(def jit-src (slurp "src/vs/jit_wasm.vs"))
(def build-src (slurp "src/vs/main/build.vs"))
(defn- shape-off [] (set (str/split (or (System/getenv "VS_SHAPE_OFF") "") #",")))
(defn- off? [src marker k] (or (not (str/includes? src marker)) (contains? (shape-off) k)))
(defn- allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + 0 (map :allocs (vs.core/stop-alloc-tracking)))]))

(def rung-switches ["VS_F3a" "VS_F3b" "VS_F3c" "VS_F3d" "VS_F3e" "VS_F3f" "VS_F3h" "VS_F3i" "VS_F3j" "VS_F3r" "VS_T1"])

(deftest ts-u8-1-the-rung-rules-have-no-switch
  (doseq [s rung-switches]
    (testing s
      (is (not (str/includes? jit-src (str "\"" s "\""))) "jit_wasm.vs reads no per-rule switch")
      (is (not (str/includes? build-src (str "\"" s "\""))) "the front forwards no per-rule switch"))))

;; U2-unboxing.md §3 step 8 and §6 "This unit → unit 8": T1's shape premise and the body scan are unit 8's to retire.
;; jit_wasm.vs:3960 w5-body-rung-frame? (the body-scan heuristic, U2 §2.2: "whether or not … fires"), :3843
;; w5-rung-mt-static (U2 retires it itself), :12796 w5-t1-plan's premise "exactly one binding a slab offset"
(deftest ts-u8-1-the-rung-reads-the-table-not-a-shape
  (is (not (str/includes? jit-src "(defn w5-body-rung-frame? ")) "the body scan is gone: the table types a slot")
  (is (not (str/includes? jit-src "(defn w5-rung-mt-static ")) "one op table, not two (U2 §2.2)")
  (is (not (str/includes? jit-src "exactly one binding a slab offset")) "T1's one-accumulator premise is gone"))

(deftest ts-u8-1-the-small-vector-lowering-is-off
  (is (off? analyzer-src "(defn tuple-lit? " "tuple") "THE SMALL VECTOR (analyzer.vs tuple-lit?)")
  (is (not (str/includes? analyzer-src "(System/getenv \"VS_TUPLE\")")) "VS_TUPLE=force / lit are read nowhere"))

;; jit_long_rung_test.vs:24-29 P1, P3, P6 and its alloc-bound (:39): a provably-Long / Double loop allocates its
;; result's box, not one a step
(defn- p1 [] (loop [i 0 acc 0] (if (< i 200000) (recur (inc i) (+ acc i)) acc)))
(defn- p3 [] (loop [i 0 a 1 b 2 c 3 d 4 acc 0] (if (< i 200000) (recur (inc i) a b c d (+ acc (+ a b c d))) acc)))
(defn- p6 [] (loop [i 0 acc 0.0] (if (< i 200000) (recur (inc i) (+ acc 0.5)) acc)))
;; rung_loop_test.vs:8-26 (skip-strings, mixed): an inner loop as a long, its throw no exit; a loop of mixed exits stays boxed
(defn skip-strings [s]
  (let [n (count s)]
    (loop [j 0 k 0]
      (if (>= j n)
        k
        (let [c (.charCodeAt s j)]
          (if (= c 34)
            (recur (loop [i (inc j)]
                     (let [d (.charCodeAt s i)]
                       (cond (< d 0) (throw (ex-info "unterminated" {:at i}))
                             (= d 34) (inc i)
                             (= d 92) (recur (+ i 2))
                             :else (recur (inc i)))))
                   (inc k))
            (recur (inc j) k)))))))
(defn mixed [n] (loop [i 0] (if (< i n) (recur (inc i)) (if (= i 3) :three i))))

(deftest ts-u8-1-typed-longs-and-doubles-stay-unboxed
  (doseq [s rung-switches] (is (not (str/includes? jit-src (str "\"" s "\"")))))
  (let [[r a] (allocs p1)] (is (= 19999900000 r)) (is (< a 1000) (str "p1 allocs " a)))
  (let [[r a] (allocs p3)] (is (= 2000000 r)) (is (< a 1000) (str "p3 allocs " a)))
  (let [[r a] (allocs p6)] (is (= 100000.0 r)) (is (< a 1000) (str "p6 allocs " a)))
  (is (= 2 (skip-strings "a\"bc\"d\"e\\\"f\"g")))
  (is (thrown? Exception (skip-strings "a\"bc")))
  (is (= :three (mixed 3)))
  (is (= 5 (mixed 5))))

;; a numeric literal that escapes into a collection: the table's tuple, no worse than the door the opt-in lowering
;; called (vs.core/prog-h-tuple-lit2, small_vector_tuple_test.vs:11), and a vector to every reader
(defn pairs [n] (mapv (fn [i] [i (* 2 i)]) (range n)))
(defn pairs-door [n] (mapv (fn [i] (vs.core/prog-h-tuple-lit2 i (* 2 i))) (range n)))

(deftest ts-u8-1-a-numeric-literal-is-the-tables-tuple
  (is (off? analyzer-src "(defn tuple-lit? " "tuple"))
  (let [[r a] (allocs #(pairs 1000)) [rd ad] (allocs #(pairs-door 1000))]
    (is (= r rd))
    (is (<= a ad) (str "pairs " a " the door " ad)))
  ;; NEGATIVE (small_vector_tuple_test.vs:20-46): whatever the representation, it is a vector
  (let [t (nth (pairs 4) 3) v (vector 3 6)]
    (is (vector? t)) (is (= t v)) (is (= (hash t) (hash v)))
    (is (= [3 6 9] (conj t 9))) (is (= [0 6] (assoc t 0 0))) (is (= "[3 6]" (pr-str t))))
  ;; NEGATIVE: a literal of mixed classes keeps its classes
  (let [t ((fn [a b] [a b]) 1 2.5)]
    (is (= [1 2.5] t)) (is (= 1 (nth t 0))) (is (= 2.5 (nth t 1)))))
