(ns default-core-inline-test
  "The names Clojure's compiler inlines (core.clj's :inline fns), on the default core: a call is the operation, as on the
   JVM, where (+ a b) is Numbers.add and never reads #'+; the name in any other position is still the core's var. Each
   expectation is JVM Clojure 1.12's answer."
  (:require [clojure.test :refer [deftest is testing]]))

(defn add2 [a b] (+ a b))
(defn alias2 [x] (first x))
(defn local-shadow [nth] (nth 3))
(defn throws [f] (try (f) :none (catch Throwable t (.getSimpleName (class t)))))

(deftest a-call-is-the-operation
  (is (= 5 (add2 2 3)))
  (is (= 5.5 (add2 2 3.5)))
  (is (= [true false] [(= 1 1) (= 1 1.0)]))
  (is (= [2 :none nil] [(get {:a 2} :a) (get {} :a :none) (get nil :a)]))
  (is (= [1 -1 -1 2] [(rem 7 3) (rem -7 3) (rem -7 2) (mod -7 3)]))
  (is (= [3 1] [(max 1 3 2) (min 3 1 2)]))
  (is (= 0 (count nil)))
  (is (= [6 10 24] [(+ 1 2 3) (+ 1 2 3 4) (* 1 2 3 4)])))

(deftest a-redefinition-does-not-reach-an-inlined-call
  (testing "with-redefs of an inlined name leaves a compiled call of it alone; a value use of it reads the var"
    (with-redefs [+ (fn [& _] :redefined)]
      (is (= 5 (add2 2 3)))
      (is (= :redefined (apply + [2 3])))))
  (testing "a name core.clj does not inline is called through its var"
    (with-redefs [first (fn [_] :redefined)]
      (is (= :redefined (alias2 [1 2]))))))

(deftest a-value-is-the-core's-var
  (is (= 6 (reduce + [1 2 3])))
  (is (= [2 3 4] (map inc [1 2 3])))
  (is (identical? + @#'+))
  (is (= "#'clojure.core/+" (str #'+)))
  (is (= 'clojure.core/+ `+))
  (is (= '(clojure.core/get m k) `(get ~'m ~'k))))

(deftest a-local-or-own-name-wins
  (is (= 6 (local-shadow (fn [x] (* 2 x)))))
  (is (= :mine (let [get (fn [_ _] :mine)] (get {:a 1} :a)))))

(deftest char-refuses-what-is-no-character
  (is (= [\a \a "IllegalArgumentException" "IllegalArgumentException" "NullPointerException" "ClassCastException"]
         [(char 97) (char \a) (throws #(char 2147483648.0)) (throws #(char -1)) (throws #(char nil)) (throws #(char "a"))])))
