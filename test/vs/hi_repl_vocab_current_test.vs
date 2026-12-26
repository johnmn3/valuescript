;; vs-test-timeout: 600
;; work: L15 host-interop · constraint: C22
;; The REPL's vocabulary (vs/src/vs/repl/vocab.vs) is what vs/repl/gen-vocab.py writes from the tree; every name of
;; the analyzer's roster the artifact carries resolves in the REPL. Before (8f9b319): 59 roster names were missing
;; (`update-vals` -> `Unable to resolve symbol`). The gate line is `python3 src/repl/gen-vocab.py --arglists && git diff --exit-code src/vs/repl/vocab.vs
;; src/repl/arglists.tsv`.
(ns ^{:vs/repl true} hi-repl-vocab-current-test
  "L15 C22: roster names, and the everyday lines, resolve in the REPL."
  ;; Math: a program with the REPL has the host classes its text names; the evaluator of `vs -e` has all of vs.repl.classes
  (:require [clojure.test :refer [deftest is testing]]
            [java.lang.Math]))

(defn- ev [s] (try (eval (read-string s)) (catch :default e [:threw (ex-message e)])))

(deftest hi-c22-roster-names-resolve-in-the-repl
  (testing "three of the 59 names the committed vocab.vs lacked (they answer on the compiled path)"
    (is (= {:a 2} (ev "(update-vals {:a 1} inc)")))
    (is (= {:b 1} (ev "(update-keys {:a 1} (fn [k] :b))")))
    (is (= [[1 2] [3]] (ev "(partitionv-all 2 [1 2 3])")))))

;; EVERYDAY LINES (B-25, 2026-12-25). `vs -e` with no definition is answered by the same evaluator. When the compiler began to
;; write kernel rows at the site of a get, a nth, a two-part str, an assoc chain (the doors, 2026-12-09 … 12-23) and vocab.vs was
;; not written again, 33 of 69 such lines stopped with `Unable to resolve symbol: vs.core/rt-get-door`, `vs -e '(get {:a 1} :a)'`
;; among them: a fresh install then compiled for minutes to answer it.
(deftest everyday-lines-answer
  (doseq [[line answer]
          [["(get {:a 1} :a)" 1] ["(get {:a 1} :b 2)" 2] ["(:a {:a 1})" 1] ["(:b {:a 1} 7)" 7]
           ["(nth [1 2 3] 1)" 2] ["(nth (list 1 2 3) 1)" 2] ["(nth [1 2 3] 9 :x)" :x] ["(get \"abc\" 1)" \b] ["(nth \"abc\" 1)" \b]
           ["(str \"a\" 1)" "a1"] ["(str \"a\" \"b\")" "ab"] ["(str 1 2 3)" "123"] ["(let [m {:a 1}] (str (:a m) \"z\"))" "1z"]
           ["(assoc {} :a 1)" {:a 1}] ["(assoc {} :a 1 :b 2)" {:a 1 :b 2}] ["(assoc [1 2] 0 9 1 8)" [9 8]]
           ["(count (with-out-str (println 1)))" 2] ["(with-out-str (print \"abc\"))" "abc"]
           ["(with-in-str \"a\" (read-line))" "a"] ["(-> {} (assoc :a 1) (assoc :b 2))" {:a 1 :b 2}] ["(assoc-in {} [:a :b] 1)" {:a {:b 1}}]
           ["(update {:a 1} :a inc)" {:a 2}] ["(get-in {:a {:b 1}} [:a :b])" 1] ["(merge {:a 1} {:b 2})" {:a 1 :b 2}]
           ["(into {} [[:a 1]])" {:a 1}] ["(keys {:a 1})" [:a]] ["(contains? {:a 1} :a)" true] ["(group-by odd? [1 2 3])" {true [1 3] false [2]}]
           ["(loop [i 0 a []] (if (< i 3) (recur (inc i) (conj a i)) a))" [0 1 2]]
           ["(loop [i 0 a {}] (if (< i 3) (recur (inc i) (assoc a i i)) a))" {0 0 1 1 2 2}]
           ["(persistent! (conj! (transient []) 1))" [1]] ["(persistent! (assoc! (transient {}) :a 1))" {:a 1}]
           ["(let [a (atom 1)] (reset! a 2) @a)" 2] ["(let [a (atom 1)] (swap! a inc) @a)" 2] ["(let [v (volatile! 1)] (vreset! v 2) @v)" 2]
           ["(let [{:keys [a b] :or {b 2}} {:a 1}] [a b])" [1 2]] ["(let [[x y & z] [1 2 3 4]] [x y z])" [1 2 [3 4]]]
           ["(reduce + (range 10))" 45] ["(map (fn [x] (* x x)) [1 2 3])" [1 4 9]] ["(for [x [1 2] y [3 4]] [x y])" [[1 3] [1 4] [2 3] [2 4]]]
           ["(doseq [x [1 2]] x)" nil] ["(dotimes [i 2] i)" nil] ["(case 1 1 :one 2 :two :other)" :one] ["(cond-> 1 true inc false dec)" 2]
           ["(if-let [x 1] x 2)" 1] ["(when true 1)" 1] ["(try (throw (ex-info \"b\" {:a 1})) (catch Exception e (ex-message e)))" "b"]
           ["(format \"%d-%s\" 1 \"x\")" "1-x"] ["(clojure.string/join \",\" [1 2 3])" "1,2,3"] ["(apply str [\"a\" \"b\"])" "ab"]
           ["(subs \"hello\" 1 3)" "el"] ["(.indexOf \"abc\" \"b\")" 1] ["(re-find #\"a+\" \"baab\")" "aa"] ["(read-string \"(1 2)\")" [1 2]]
           ["(eval '(+ 1 2))" 3] ["(sort [3 1 2])" [1 2 3]] ["(partition 2 [1 2 3 4])" [[1 2] [3 4]]] ["(vec (range 3))" [0 1 2]]
           ["(first [1 2])" 1] ["(count [1 2])" 2] ["(= :a :a)" true] ["(not= :a :b)" true] ["(let [f #(+ %1 %2)] (f 1 2))" 3]
           ["(Math/sqrt 4)" 2.0] ["(aget (int-array [1 2]) 0)" 1] ["(with-out-str (println 1))" "1\n"] ["(do (defrecord R [a]) (:a (->R 1)))" 1]]]
    (is (= answer (ev line)) line)))
