;; A class's constructor is read alone, and a class's parents are walked by index (src/vs/interop.vs class-info-of,
;; subclass?, -own-method). Every value of the first four tests is Clojure 1.12.0's; the last two ask vs.interop itself.
(ns constructor-and-chain-reads-test
  (:require [clojure.test :refer [deftest is]]
            [vs.interop :as i]))

(defn answer [f] (try (f) (catch Throwable e (.getName (class e)))))

(deftest constructors
  (is (= "" (String.)))
  (is (= "abc" (String. "abc")))
  (is (= "aé" (String. (.getBytes "aé" "UTF-8") "UTF-8")))
  (is (= "bc" (String. (char-array "abcd") 1 2)))
  (is (= "ab" (str (StringBuilder. "ab"))))
  (is (= "" (str (StringBuilder.))))
  (is (= 0 (.size (java.util.HashMap.))))
  (is (= 1 (.get (java.util.HashMap. {:a 1}) :a)))
  (is (= [1 2] (vec (java.util.ArrayList. [1 2]))))
  (is (= "Thu" (subs (str (java.util.Date. 0)) 0 3))))

(deftest throwables
  (is (= ["m" nil] (let [e (Exception. "m")] [(.getMessage e) (.getCause e)])))
  (is (= [nil nil] (let [e (Exception.)] [(.getMessage e) (.getCause e)])))
  (is (= ["m" "c"] (let [e (RuntimeException. "m" (Exception. "c"))] [(.getMessage e) (.getMessage (.getCause e))])))
  (is (= "java.lang.Exception: c" (.getMessage (RuntimeException. (Exception. "c")))))
  (is (= :caught (try (throw (java.io.FileNotFoundException. "f")) (catch java.io.IOException _ :caught))))
  (is (= :other (try (throw (java.io.IOException. "f"))
                     (catch IllegalStateException _ :state)
                     (catch Exception _ :other)))))

(deftest parents
  (let [e (java.io.FileNotFoundException. "f")]
    (is (= [true true true true true false false]
           (mapv #(instance? % e) [java.io.FileNotFoundException java.io.IOException Exception Throwable Object
                                   RuntimeException Error]))))
  (is (= [true true false] (mapv #(instance? % (java.util.ArrayList.)) [java.util.List java.util.Collection java.util.Map])))
  (is (= [true false] (mapv #(instance? % (java.util.HashMap.)) [java.util.Map java.util.List])))
  (is (= [true true true false] (mapv #(instance? % "s") [String CharSequence Object Number])))
  (is (= [false false] (mapv #(instance? % nil) [Object String]))))

(defprotocol Named (named [x]))
(defrecord R [a])
(deftype T [a] Object (toString [_] (str "T" a)) (equals [_ o] (and (instance? T o) (= a (.-a o)))) (hashCode [_] 7))
(deftype Pair [a b] clojure.lang.Indexed (nth [_ i] (case i 0 a 1 b)) (nth [_ i d] (case i 0 a 1 b d)) clojure.lang.Counted (count [_] 2))
(extend-protocol Named R (named [_] :r) T (named [_] :t) Object (named [_] :object) nil (named [_] :nil))

(deftest own-types
  (is (= ["T1" "T1"] [(str (T. 1)) (.toString (T. 1))]))
  (is (= [true false false] [(= (T. 1) (T. 1)) (= (T. 1) (T. 2)) (= (T. 1) 1)]))
  (is (= 7 (hash (T. 1))))
  (is (= [:x :y :none 2] [(nth (Pair. :x :y) 0) (nth (Pair. :x :y) 1) (nth (Pair. :x :y) 2 :none) (count (Pair. :x :y))]))
  ;; (instance? clojure.lang.IPersistentMap (R. 1)) is wrong, and was before: docs/semantics.md, A record's class: open
  (is (= [true true false] [(instance? R (R. 1)) (map? (R. 1)) (instance? R (T. 1))]))
  (is (= [:r :t :object :nil] (mapv named [(R. 1) (T. 1) "s" nil]))))

(deftest a-registered-class
  (i/register-class! "com.example.Top" {:super "java.lang.Object" :ctor (fn [& xs] [:top (vec xs)]) :methods {"m" (fn [_] :top)}})
  (i/register-class! "com.example.Low" {:super "com.example.Top" :interfaces ["com.example.Face"]})
  (is (= [:top []] (i/construct "com.example.Top")))
  (is (= [:top [1 2]] (i/construct "com.example.Top" 1 2)))
  (i/register-class! "com.example.Top" {:methods {"n" (fn [_] :n)}})
  (is (= [:top [3]] (i/construct "com.example.Top" 3)) "a second registration without :ctor keeps the first one's")
  (is (= [true true true false] [(i/subclass? "com.example.Top" "com.example.Low") (i/subclass? "com.example.Face" "com.example.Low")
                                 (i/subclass? "java.lang.Object" "com.example.Low") (i/subclass? "com.example.Low" "com.example.Top")]))
  (is (= [:top :n nil] [((i/-own-method "com.example.Low" "m") nil) ((i/-own-method "com.example.Low" "n") nil)
                        (i/-own-method "com.example.Low" "none")])))

(deftest a-class-of-the-table-with-methods-added
  (let [before (answer #(str (StringBuilder. "ab")))]
    (i/register-class! "java.lang.StringBuilder" {:methods {"added" (fn [_] :added)}})
    (is (= "ab" before (answer #(str (StringBuilder. "ab")))) "its constructor is still the table's")))
