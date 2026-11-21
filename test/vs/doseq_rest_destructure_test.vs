(ns doseq-rest-destructure-test
  "doseq over a binding that destructures with & walks the COLLECTION, as Clojure 1.12.0's does.

   MEASURED before (2026-11-20, pair 0dd582b0): doseq's loop temp and a & destructuring's walk temp were both seq__0,
   so the loop's recur stepped through the destructured rest — (doseq [[k & args] '((:require [clojure.string :as s]))]
   …) bound k :require, then k clojure.string / args (:as s), then threw `Don't know how to create ISeq from:
   clojure.lang.Keyword`. Every expectation is JVM Clojure 1.12.0's answer to the same form."
  (:require [clojure.test :refer [deftest is]]))

(defn- collect [f] (let [acc (atom [])] (f (fn [x] (swap! acc conj x))) @acc))

(deftest a-rest-binding-walks-the-collection
  (is (= [[:require '([clojure.string :as s])]]
         (collect (fn [out] (doseq [[k & args] '((:require [clojure.string :as s]))] (out [k args]))))))
  (is (= [[:a '(1 2)] [:b '(3)]]
         (collect (fn [out] (doseq [[k & args] '((:a 1 2) (:b 3))] (out [k args]))))))
  (is (= [[:a nil]]
         (collect (fn [out] (doseq [[k & args] '((:a))] (out [k args])))))))

(deftest nested-and-mixed-bindings
  (is (= [[1 :x '(:y)] [1 :p '(:q)] [2 :x '(:y)] [2 :p '(:q)]]
         (collect (fn [out] (doseq [i [1 2] [k & r] [[:x :y] [:p :q]]] (out [i k r]))))))
  (is (= [[:a 1 '(2)]]
         (collect (fn [out] (doseq [[k [a & more]] [[:a [1 2]]]] (out [k a more])))))))
