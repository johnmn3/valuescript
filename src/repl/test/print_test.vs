(ns print-test
  "vs.repl.print/render — the REPL's bounded printer — standalone: Clojure's *print-length* / *print-level* semantics
   in the walk, the byte budget that stops it, equality with pr-str when unbounded. Run with
   VS_TEST_DIR=src/repl/test bin/vs test -v print_test."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.repl.print :as p]))

(defn r
  "the printed text under opts"
  ([v] (r v {}))
  ([v opts] (nth (p/render v opts) 0)))

(defn trunc? [v opts] (nth (p/render v opts) 1))

(deftest unbounded-is-pr-str
  ;; with every bound nil the walk spells exactly what pr-str spells
  (doseq [v [nil true false 0 -7 1.5 "s" "q\"x" :k :a/b 'sym (symbol "#'user/x")
             [] () {} #{} (range 0) (seq [])
             [1 2 3] '(1 2) (list) {:a 1 :b 2} #{1} [1 [2 [3 [4]]]]
             {:a [1 {:b #{2}}] :c nil} (map inc [1 2 3]) (range 5) (cons 0 [1 2]) (sorted-map :b 1 :a 2)
             [nil "x" [:y]] (lazy-seq [1 (lazy-seq [2])])]]
    (is (= (pr-str v) (r v)) (pr-str v))
    (is (= (pr-str v) (r v {:length nil :level nil :limit nil})))
    (is (false? (trunc? v {})))))

(deftest print-length-truncates-each-collection
  (is (= "[1 2 ...]" (r [1 2 3] {:length 2})))
  (is (= "[1 2 3]" (r [1 2 3] {:length 3})) "exactly n items: no ...")
  (is (= "[...]" (r [1] {:length 0})))
  (is (= "[]" (r [] {:length 0})) "an empty collection has nothing to elide")
  (is (= "(1 2 ...)" (r '(1 2 3 4) {:length 2})))
  (is (= "{:a 1, :b 2, ...}" (r {:a 1 :b 2 :c 3} {:length 2})))
  (is (= "#{...}" (r #{1 2} {:length 0})))
  (testing "nested: the bound applies to every collection at every depth"
    (is (= "[[1 2 ...] [4 5 ...] ...]" (r [[1 2 3] [4 5 6] [7]] {:length 2})))
    (is (= "{:a [1 ...], ...}" (r {:a [1 2] :b {:c 1 :d 2}} {:length 1 :level nil})))
    (is (= "[(0 1 ...)]" (r [(range)] {:length 2})))))

(deftest print-level-truncates-depth
  (is (= "#" (r [1] {:level 0})) "level 0: any collection is #")
  (is (= "5" (r 5 {:level 0})) "a leaf is not a level")
  (is (= "[1 #]" (r [1 [2]] {:level 1})))
  (is (= "[1 [2 #]]" (r [1 [2 [3 [4]]]] {:level 2})))
  (is (= "{:a #}" (r {:a {:b 1}} {:level 1})) "a map's entries are not a level; its values are")
  (is (= "{#{1} 2}" (r {#{1} 2} {:level 2})))
  (is (= "(1 (2 #) [4])" (r '(1 (2 (3)) [4]) {:level 2})))
  (testing "level and length together"
    (is (= "[1 [2 #] ...]" (r [1 [2 [3]] 4] {:level 2 :length 2})))))

(deftest nil-bounds-are-unbounded
  (is (= "[1 [2 [3 [4 [5 [6]]]]]]" (r [1 [2 [3 [4 [5 [6]]]]]] {:level nil :length nil})))
  (is (= (pr-str (vec (range 100))) (r (vec (range 100)) {:length nil}))))

(deftest infinite-seqs-end-under-every-bound
  (is (= "(0 1 2 3 4 ...)" (r (range) {:length 5})))
  (is (= "(:x :x :x ...)" (r (repeat :x) {:length 3})))
  (is (= "(1 2 1 2 ...)" (r (cycle [1 2]) {:length 4})))
  (is (= "(0 1 2 ...)" (r (iterate inc 0) {:length 3})))
  (testing "no length: the byte budget stops the walk"
    (let [[t full] (p/render (range) {:limit 40})]
      (is full)
      (is (= 40 (count t)))
      (is (= "(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 1" t))))
  (testing "nested infinite seqs under a budget"
    (let [[t full] (p/render [(range) (range)] {:limit 30})]
      (is full)
      (is (= "[(0 1 2 3 4 5 6 7 8 9 10 11 12" t)))))

(deftest the-budget
  (is (= ["[1 2 3]" false] (p/render [1 2 3] {:limit 7})) "exactly the budget is not truncated")
  (is (= ["[1 2 3" true] (p/render [1 2 3] {:limit 6})))
  (is (= ["" true] (p/render [1] {:limit 0})))
  (testing "a cut never splits a UTF-8 sequence"
    ;; λ is 2 bytes: 4 bytes of λλλ hold two of them; 5 bytes hold two too
    (is (= ["λλ" true] (p/render "λλλ" {:limit 4 :readably false})))
    (is (= ["λλ" true] (p/render "λλλ" {:limit 5 :readably false})))
    (is (= ["λλλ" false] (p/render "λλλ" {:limit 6 :readably false})))))

(deftest print-mode
  (is (= "abc" (r "abc" {:readably false})) "a top-level string: its bytes")
  ;; Clojure's print renders a string or a char bare at any depth: (print-str ["a" :b]) is "[a :b]". This line pinned VS's
  ;; old print, which kept the quotes inside a collection ("[\"a\" :b]"); the UP1 state work brought the language's print to
  ;; Clojure's (core.vs prog-h-pr-join, UP1 C6), so the REPL's print mode follows it — still the line's subject: print's
  ;; spelling inside a collection, equal to the language's print-str (the next line)
  (is (= "[a :b]" (r ["a" :b] {:readably false})) "inside a collection print renders a string bare, as Clojure's")
  (is (= (print-str ["a" "b"]) (r ["a" "b"] {:readably false})))
  (is (= "{a [b c]}" (r {"a" ["b" \c]} {:readably false})) "at every depth, a char too")
  (is (= "[a b ...]" (r ["a" "b" "c"] {:readably false :length 2})) "bare under the bounds as well")
  (is (= "(0 1 ...)" (p/print-limited (range) {:length 2})))
  (is (= "\"s\"" (p/pr-limited "s" {:length 1}))))

(defrecord Pt [x y])

(deftest a-record-prints-with-its-class
  ;; pr-str's text for each: a record from its constructor is a fixed-layout struct, one with a further key a map
  (doseq [v [(->Pt 1 2) (map->Pt {:x 1 :z 2}) (assoc (->Pt 1 2) :z 3) (update (->Pt 1 2) :x inc) [(->Pt 1 [2])] #{(->Pt 1 2)}
             {:k (->Pt "a" nil)} (map ->Pt [1 2] [3 4])]]
    (is (= (pr-str v) (r v)) (pr-str v)))
  (is (= "#print_test.Pt{:x 1, :y 2}" (r (->Pt 1 2))))
  (is (= "#print_test.Pt{:x 1, :y 2, :z 3}" (r (assoc (->Pt 1 2) :z 3))))
  (is (= "#print_test.Pt{:x a, :y b}" (r (->Pt "a" "b") {:readably false})) "print's mode: the strings bare")
  (is (= "#print_test.Pt{:x 1, ...}" (r (->Pt 1 2) {:length 1})))
  (is (= "[#print_test.Pt#]" (r [(->Pt 1 2)] {:level 1})) "past the level: its name, as Clojure's"))

(defmethod print-method ::mine [o w] (.write w "MY"))

(deftest an-unbounded-render-asks-print-method
  (let [v (with-meta [1] {:type ::mine})]
    (is (= "MY" (r v)))
    (is (= "[MY 2]" (r [v 2])))
    (is (= (pr-str {:a v}) (r {:a v})))))
