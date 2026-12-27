(ns inlined-closure-scope-test
  "THE INLINED CLOSURE (program_runtime.vs il_walk): a call of a let-bound fn runs THAT fn's body. The map the inliner read
   was by slot over the whole definition, and a slot is bound again by a later sibling let and inside a nested fn, so the
   call ran another binding's body. On the compiler before the fix 9 of these 12 answers were wrong: sibling-lets [100 100],
   in-a-row [500 500], three-siblings [2 2 2]; the expected values are Clojure 1.12's."
  (:require [clojure.test :refer [deftest is]]))

(defn sibling-lets [c]
  (if c
    (let [g (fn [x] (+ x 1))] (g 1))
    (let [h (fn [x] (* x 100))] (h 1))))

(defn in-a-row [c]
  [(let [g (fn [x] (+ x 1))] (g c))
   (let [h (fn [x] (* x 100))] (h c))])

(defn after-a-nested-fn [c]
  (let [k (fn [_] (let [g (fn [x] (* x 100))] (map g [1 2])))
        made (fn [n] (mapv (fn [y] (+ y n)) [1 2]))]
    [(vec (k 1)) (made c)]))

(defn shadowed [c]
  (let [g (fn [x] (+ x 1))
        a (let [g (fn [x] (* x 100))] (g c))]
    [a (g c)]))

(defn a-param-after [f c]
  [(let [g (fn [x] (* x 100))] (g c))
   (let [r (f c)] (r 1))])

(defn in-a-loop [c]
  (loop [i 0 out []]
    (if (= i 2)
      (let [h (fn [x] (* x 100))] (conj out (h c)))
      (recur (inc i) (let [g (fn [x] (+ x i))] (conj out (g c)))))))

(defn three-siblings [c]
  [(let [g (fn [x] (+ x 1))] (g c))
   (let [h (fn [x] (* x 100))] (h c))
   (let [k (fn [x] (- x 3))] (k c))])

(defn case-branches [t c]
  (case t
    :a (let [g (fn [x] (+ x 1))] (g c))
    :b (let [h (fn [x] (* x 100))] (h c))
    (let [k (fn [x] (- x 3))] (k c))))

(defn with-rest [c & more]
  [(let [g (fn [x] (+ x (count more)))] (g c))
   (let [h (fn [x] (* x (first more)))] (h c))])

(defn beside-a-letfn [c]
  [(let [g (fn [x] (+ x 1))] (g c))
   (letfn [(h [x] (* x 100))] (h c))
   (let [k (fn [x] (- x 3))] (k c))])

(defn letfn-branches [c]
  (if (odd? c)
    (letfn [(g [x] (+ x 1))] (g c))
    (letfn [(h [x] (* x 100))] (h c))))

(defn captured [c]
  (let [n (inc c)
        g (fn [x] (+ x n))
        a (let [m 100 h (fn [x] (* x m))] (h c))]
    [a (g c)]))

(deftest a-let-bound-fn-runs-its-own-body
  (is (= [2 100] [(sibling-lets true) (sibling-lets false)]))
  (is (= [6 500] (in-a-row 5)))
  (is (= [[100 200] [6 7]] (after-a-nested-fn 5)))
  (is (= [500 6] (shadowed 5)))
  (is (= [500 6] (a-param-after (fn [n] (fn [y] (+ n y))) 5)))
  (is (= [5 6 500] (in-a-loop 5)))
  (is (= [6 500 2] (three-siblings 5)))
  (is (= [6 500 2] [(case-branches :a 5) (case-branches :b 5) (case-branches :c 5)]))
  (is (= [7 35] (with-rest 5 7 8)))
  (is (= [6 500 2] (beside-a-letfn 5)))
  (is (= [6 400] [(letfn-branches 5) (letfn-branches 4)]))
  (is (= [500 11] (captured 5))))
