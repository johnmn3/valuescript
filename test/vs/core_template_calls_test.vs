;; vs-test-timeout: 300
(ns vs.core-template-calls-test
  "A row the shipped core keeps must reach every definition it calls. The 16265df1 landing's core left 117 vs.core
   definitions out (vs/toolchain/core-modules.vs `drop lib`) that rows it kept call directly — prog--conj kept, the
   prog-h-conj-seqv it calls replaced by `unreachable` — and a program spelled no name that linked them back, so every
   `conj` onto a vector trapped (merge2 rc 134; `(println (conj [1] 2))`). These are the kept rows of that landing whose
   callees were stubs, each called the way a program calls it — and, because a test's own clojure.test names link the
   `lib` module back in (so the calls above pass even over that core), the shipped core read as bytes: no vs.core
   function of valuescript-core.wasm is a stub (a body of nothing but `unreachable`). 16265df1's core: 117. A user
   namespace: the names file is read by its byte offsets (vs.toolchain.symtab), so a name is cut out by `.slice`."
  {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.wasm :as wasm]
            [vs.toolchain.symtab :as symtab])
  (:refer-clojure :exclude [aget]))

(defn- kernel-file [f]
  (try (slurp (str "src/vs/kernel/wasm/" f)) (catch :default e (slurp (str "vs/src/vs/kernel/wasm/" f)))))

(defn- kernel-names [f]
  (or (symtab/read-names (str "src/vs/kernel/wasm/" f)) (symtab/read-names (str "vs/src/vs/kernel/wasm/" f))))

(defn- stubbed-core-rows
  "the vs.core functions of the shipped core whose body is `unreachable` alone (no locals · unreachable · end)"
  []
  (let [b (kernel-file "valuescript-core.wasm") m (wasm/parse b) names (kernel-names "valuescript-core.names")
        nimp (:nimp m) nf (wasm/func-count m)]
    (loop [k 0 out []]
      (if (< k (:n names))
        (let [f (aget (:idx names) k) nm (.slice (:bytes names) (aget (:at names) k) (aget (:end names) k))]
          (recur (+ k 1)
                 (if (and (>= f nimp) (< f nf) (.startsWith nm "vs.core/")
                          (= 3 (- (wasm/body-end m f) (wasm/body-start m f)))
                          (= 0 (.charCodeAt b (+ (wasm/body-start m f) 1))))
                   (conj out nm)
                   out)))
        out))))

(deftest shipped-core-carries-every-row-it-calls
  (is (= [] (stubbed-core-rows))))

(deftest conj-reaches-its-helpers
  (testing "conj onto each collection kind"
    (is (= [1 2] (conj [1] 2)))
    (is (= [1 2 3] (conj [] 1 2 3)))
    (is (= '(0 1) (conj '(1) 0)))
    (is (= #{1 2} (conj #{1} 2)))
    (is (= {:a 1 :b 2} (conj {:a 1} [:b 2])))
    (is (= [[0 1] [1 2]] (loop [p 0 kept []] (if (>= p 2) kept (recur (+ p 1) (conj kept [p (+ p 1)]))))))))

(deftest collection-rows-reach-their-helpers
  (testing "the rows the template keeps"
    (is (= [1 2 3] (into [] [1 2 3])))
    (is (= [2 3 4] (mapv inc [1 2 3])))
    (is (= [2] (filterv even? [1 2 3])))
    (is (= #{1} (disj #{1 2} 2)))
    (is (= [:a 1] (find {:a 1} :a)))
    (is (= 3 (peek [1 2 3])))
    (is (= [1 2] (pop [1 2 3])))
    (is (= [1 2] (vec (distinct [1 1 2]))))
    (is (= [1 0 2] (vec (interpose 0 [1 2]))))
    (is (= {:a 1} (select-keys {:a 1 :b 2} [:a])))
    (is (= [1 3] (vec (keep (fn [x] (when (odd? x) x)) [1 2 3]))))
    (is (= [1 2] (vec (take-while (fn [x] (< x 3)) [1 2 3 1]))))
    (is (= [3 1] (vec (drop-while (fn [x] (< x 3)) [1 2 3 1]))))
    (is (= [[0 :a] [1 :b]] (vec (map-indexed (fn [i x] [i x]) [:a :b]))))
    (is (= 2 (some (fn [x] (when (even? x) x)) [1 2 3])))
    (is (= false ((complement odd?) 1)))
    (is (= 7 ((constantly 7) 1 2)))
    (is (= [:x :x] (vec (repeat 2 :x))))
    (is (= [1 1] (vec (repeatedly 2 (fn [] 1)))))
    (let [v (volatile! 1)] (vreset! v 2) (is (= 2 @v)))))
