(ns method-recur-refused-test
  "A recur that gives the object to the head of a reify, deftype or defrecord method is refused, as Clojure refuses it: the
   method's recur leaves the object out (method_recur_test.vs). A refused form does not compile, so no test file can hold
   one; this file reads the forms as text and asks the step that refuses them (macros.vs method-recurs), which answers the
   compile error's text, or the form to compile. MEASURED before (main 5febf4addbf, its session): these forms compiled, and
   Clojure 1.12 answers \"Mismatched argument count to recur, expected: 1 args, got: 2\"."
  (:require [clojure.test :refer [deftest testing is]]
            [clojure.string :as str]))

(defn read-methods "[the form read from `text`, what the step makes of it]" [text start cljs]
  (let [f (vs.reader/read-string text nil)] [f (vs.macros/method-recurs f start cljs)]))
(defn message [text start] (let [m (second (read-methods text start false))] (if (string? m) m :compiles)))
(defn unchanged? [text start cljs] (let [[f g] (read-methods text start cljs)] (identical? f g)))

(deftest a-recur-that-gives-the-object-is-refused
  (doseq [[what text start want]
          [["reify" "(reify D (d [this n] (if (= n 0) :ok (recur this (dec n)))))" 1 "expected: 1 args, got: 2"]
           ["deftype" "(deftype T [a] D (d [this n m] (recur this (dec n) m)))" 3 "expected: 2 args, got: 3"]
           ["defrecord" "(defrecord T [a] D (e [this] a) (d [this n] (let [m (dec n)] (recur this m))))" 3 "expected: 1 args, got: 2"]
           ["the second recur of a method" "(reify D (d [this n] (if (odd? n) (recur (dec n)) (recur this (dec n)))))" 1 "expected: 1 args, got: 2"]
           ["one arity of two" "(reify D (d ([this] 1) ([this n] (recur this (dec n)))))" 1 "expected: 1 args, got: 2"]]]
    (is (= (str "Mismatched argument count to recur, " want " (a recur in a method leaves out its first parameter, the object)")
           (message text start))
        what)))

(deftest the-object-left-out-compiles
  (is (= :compiles (message "(reify D (d [this n] (if (= n 0) :ok (recur (dec n)))))" 1)))
  (is (= :compiles (message "(deftype T [a] D (d ([this] 1) ([this n] (recur (dec n)))))" 3))))

(deftest a-form-whose-methods-do-not-recur-is-left-as-it-is
  (doseq [text ["(reify D (d [this n] (dec n)))"
                "(reify D (d [this n] (loop [i n] (if (= i 0) this (recur (dec i))))))"
                "(reify D (d [this n] ((fn [m k] (if (= m 0) k (recur (dec m) k))) n this)))"
                "(reify D (d ([this] this) ([this n] (map #(if % (recur false) n) [n]))))"
                "(reify D (d [this n] (reify D (d [_ m] m))))"
                "(reify D (d [this n] (quote (recur this n))))"
                "(reify D (d [this] (clojure.core/loop [n 0] (if (< n 3) (recur (inc n)) n))))"
                "(reify D (d [this n] ((clojure.core/fn [a b] (if (= a 0) b (recur (dec a) b))) n this)))"
                "(reify D (d [this ch] (a/go-loop [n 0] (recur (inc n)))))"
                ;; another macro may keep the recur: one operand for the object's one parameter, two for two, three for two
                "(reify D (d [this] (my-loop [n 0] (if (< n 3) (recur (inc n)) n))))"
                "(reify D (d [this n] (my-loop [i n j 0] (if (= i 0) j (recur (dec i) (inc j))))))"
                "(reify D (d [this n] (my-loop [i n j 0 k 0] (if (= i 0) j (recur (dec i) (inc j) k)))))"]]
    (is (unchanged? text 1 false) text))
  (testing "the ClojureScript dialect takes both spellings: a recur that gives the object keeps the plain fn"
    (is (unchanged? "(deftype T [a] D (d [this n] (recur this (dec n))))" 3 true))
    (is (not (unchanged? "(deftype T [a] D (d [this n] (recur (dec n))))" 3 true)))))
