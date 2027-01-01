;; host_collections_test.vs — Clojure's functions over a java.util collection. A program that makes an ArrayList or a HashMap
;; asks count, get, contains?, nth and a keyword of it as of any collection, and Clojure's RT answers each from the object
;; (RT.count: Collection .size, Map .size, CharSequence .length; RT.get: Map .get; RT.contains: Map .containsKey, Set
;; .contains; RT.nth: RandomAccess .get, CharSequence .charAt). seq, first, reduce, map and into already did (core.vs, THE
;; CLOJURE VIEW OF A JAVA COLLECTION). Every expected value is Clojure 1.12.0's own answer. MEASURED before (main 5febf4addbf,
;; 2026-12-25): count read the shim object's own fields — 2 for every collection, 3 for a StringBuilder — get and the
;; keyword call answered nil, contains? false, map? true, and nth threw UnsupportedOperationException.
(ns host-collections-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn al [& xs] (let [a (java.util.ArrayList.)] (doseq [x xs] (.add a x)) a))
(defn hm [& kvs] (let [m (java.util.HashMap.)] (doseq [[k v] (partition 2 kvs)] (.put m k v)) m))
(defn hs [& xs] (let [s (java.util.HashSet.)] (doseq [x xs] (.add s x)) s))
(defn thrown [f] (try (f) :none (catch IndexOutOfBoundsException _ :bounds) (catch UnsupportedOperationException _ :unsupported)
                   (catch IllegalArgumentException _ :argument)))

(deftest count-is-the-collections-size
  (is (= [0 1 3] [(count (al)) (count (al 1)) (count (al 1 2 3))]))
  (is (= [0 1 2] [(count (hm)) (count (hm :a 1)) (count (hm :a 1 :b 2))]))
  (is (= [0 1 2] [(count (hs)) (count (hs 1 1)) (count (hs 1 2))]))
  (is (= 3 (count (java.util.LinkedList. [1 2 3]))))
  (is (= 3 (count (java.util.ArrayDeque. [1 2 3]))))
  (is (= 1 (count (java.util.TreeMap. {:a 1}))))
  (is (= 3 (count (java.util.Arrays/asList (to-array [1 2 3])))))
  (is (= [1 1] [(count (.keySet (hm :a 1))) (count (.entrySet (hm :a 1)))]))
  (testing "through a value, and bounded"
    (is (= [2 1 0] (mapv count [(al 1 2) (hm :a 1) (hs)])))
    (is (= 2 (apply count [(al 1 2)])))
    (is (= 3 (bounded-count 5 (al 1 2 3)))))
  (testing "a StringBuilder is a CharSequence"
    (is (= [0 2] [(count (StringBuilder.)) (count (StringBuilder. "ab"))]))))

(deftest get-and-the-keyword-call-read-a-map
  (let [m (hm :a 1 "k" 2 nil 3)]
    (is (= [1 2 3 nil :nf] [(get m :a) (get m "k") (get m nil) (get m :b) (get m :b :nf)]))
    (is (= [1 nil :nf] [(:a m) (:b m) (:b m :nf)]))
    (is (= 1 (get-in {:x m} [:x :a])))
    (is (= [1 nil] (mapv (fn [k] (get m k)) [:a :z]))))   ;; a keyword handed over as a value: test/xfail/host-interop/java_collection_value_test.vs
  (testing "a held nil is found"
    (is (nil? (get (hm :a nil) :a :nf))))
  (testing "a set and a list: get reads neither a java.util.Set nor a List"
    (is (= [nil :nf] [(get (hs 1) 1) (get (al 5) 0 :nf)]))))

;; `(.m x …)` of a name a string's method has too is compiled as a test of x's class, then the string's row: a java.util
;; collection and a StringBuilder are told from a string there
(deftest a-method-whose-name-a-string-has-too
  (let [a (al :x :y :x) m (hm :a 1) b (StringBuilder. "abcabc")]
    (is (= [1 -1 2] [(.indexOf a :y) (.indexOf a :z) (.lastIndexOf a :x)]))
    (is (= [:y 1 nil] [(.get a 1) (.get m :a) (.get m :b)]))
    (is (= [1 2] [(.replace m :a 2) (.get m :a)]))
    (is (= [\b 1 4] [(.charAt b 1) (.indexOf b "b") (.lastIndexOf b "b")]))
    (is (= ["cabc" "bc"] [(.substring b 2) (.substring b 1 3)]))))

(deftest contains-asks-the-collection
  (is (= [true false] [(contains? (hm :a 1) :a) (contains? (hm :a 1) :b)]))
  (is (= [true false] [(contains? (hs 1 :k) :k) (contains? (hs 1) 2)]))
  (is (true? (contains? (hm :a nil) :a)))
  (testing "a list is refused, as Clojure refuses it"
    (is (= :argument (thrown (fn [] (contains? (al 1) 0)))))))

(deftest nth-reads-by-index
  (is (= [1 3] [(nth (al 1 2 3) 0) (nth (al 1 2 3) 2)]))
  (is (= :nf (nth (al 1) 4 :nf)))
  (is (= :bounds (thrown (fn [] (nth (al 1) 4)))))
  (is (= [1 2] (let [[a b] (al 1 2)] [a b])))
  (is (= \b (nth (StringBuilder. "abc") 1)))
  (testing "a list without random access, a set and a map are refused"
    (is (= :unsupported (thrown (fn [] (nth (java.util.LinkedList. [1 2 3]) 1)))))
    (is (= :unsupported (thrown (fn [] (nth (hs 1) 0)))))
    (is (= :unsupported (thrown (fn [] (nth (hm :a 1) 0)))))))

(deftest none-of-them-is-clojures-own
  (is (= [false false false false] [(map? (hm :a 1)) (set? (hs 1)) (vector? (al 1)) (sequential? (al 1))]))
  (is (= [false false] [(coll? (hm :a 1)) (associative? (hm :a 1))]))
  (is (= [true true] [(seqable? (hm :a 1)) (seqable? (al 1))]))
  (is (= [false false] [(counted? (al 1)) (counted? (hm))])))

(deftest equality-with-clojures-own
  (testing "a List equals a vector of equal elements, a Map a map, from either side as Clojure answers"
    (is (= [true true] [(= [1 2 3] (al 1 2 3)) (= (al 1 2 3) [1 2 3])]))
    (is (= [false false] [(= [1 2] (al 1 2 3)) (= (al 2 1) [1 2])]))
    (is (= (hm :a 1) {:a 1}))   ;; the map first: test/xfail/host-interop/java_collection_value_test.vs
    (is (= [true true] [(= #{1 2} (hs 1 2)) (= (hs 1 2) #{1 2})]))
    (is (= [true false] [(= (al 1 2) (al 1 2)) (= (al 1) (al 2))]))))

(deftest what-already-answered-stays
  (is (= [1 6 '(2 3 4) [1 2 3] false true] [(first (al 1 2 3)) (reduce + (al 1 2 3)) (map inc (al 1 2 3)) (into [] (al 1 2 3)) (empty? (al 1)) (empty? (al))]))
  (is (= [[:a 1]] (mapv (fn [e] [(key e) (val e)]) (hm :a 1))))
  (is (= {:a 1} (into {} (hm :a 1))))
  (is (= [[:a] [1]] [(vec (keys (hm :a 1))) (vec (vals (hm :a 1)))]))
  (is (= '(1 2 3) (sort (al 3 1 2)))))

(deftest a-map-is-read-by-key-everywhere
  (testing "find, select-keys, destructuring and get-in ask the Map"
    (is (= [[:a 1] nil] [(find (hm :a 1) :a) (find (hm :a 1) :z)]))
    (is (= [:a 1] [(key (find (hm :a 1) :a)) (val (find (hm :a 1) :a))]))
    (is (= {:a 1} (select-keys (hm :a 1 :b 2) [:a :z])))
    (is (= [2 nil :nf] [(get-in (hm :a {:b 2}) [:a :b]) (get-in (hm :a 1) [:z :b]) (get-in (hm :a (hm :b 2)) [:a :z] :nf)]))
    (is (= [1 9] (let [{:keys [a z] :or {z 9}} (hm :a 1)] [a z]))))
  (testing "its own keys are the user's, whatever they are called"
    (is (= [5 6 2] (let [m (hm :state 5 :vs-type 6)] [(get m :state) (:vs-type m) (count m)]))))
  (testing "into a map, and over its entries"
    (is (= [{:b 2 :a 1} {:b 2 :a 1}] [(merge {:b 2} (hm :a 1)) (conj {:b 2} (hm :a 1))]))
    (is (= [{1 :a} {:a 2}] [(reduce-kv (fn [m k v] (assoc m v k)) {} (hm :a 1)) (update-vals (hm :a 1) inc)]))))

(deftest items-by-place
  (is (= [2 nil 3 nil] [(second (al 1 2)) (second (al 1)) (last (al 1 2 3)) (last (al))]))
  (is (= [[:b 2] [:b 2]] [(vec (second (array-map :a 1 :b 2))) (vec (last (array-map :a 1 :b 2)))])))

(deftest printed-as-clojure-prints-them
  (is (= ["[1 \"a\" :k]" "{:a \"b\"}" "#{1}" "(1 2)"]
         [(pr-str (al 1 "a" :k)) (pr-str (hm :a "b")) (pr-str (hs 1)) (pr-str (java.util.LinkedList. [1 2]))]))
  (is (= ["{:x [1]}" "[[] {}]"] [(pr-str {:x (al 1)}) (pr-str [(al) (hm)])]))
  (is (= ["[1, a, null]" "{:a=b}" "ab"] [(str (al 1 "a" nil)) (str (hm :a "b")) (str (StringBuilder. "ab"))]))
  (testing "print writes the object, its text bare"
    (is (re-matches #"#object\[java\.util\.ArrayList 0x[0-9a-f]+ \[1, a\]\]" (with-out-str (print (al 1 "a")))))
    (is (re-matches #"\[#object\[java\.util\.HashMap 0x[0-9a-f]+ \{:a=b\}\]\]" (with-out-str (print [(hm :a "b")]))))
    (is (re-matches #"#object\[java\.lang\.StringBuilder 0x[0-9a-f]+ \"ab\"\]" (pr-str (StringBuilder. "ab"))))))

(deftest not-written-as-clojures-own
  (let [cce (fn [f] (try (f) :none (catch ClassCastException _ :cast)))]
    (is (= [:cast :cast :cast :cast]
           [(cce (fn [] (conj (al) 1))) (cce (fn [] (assoc (hm) :a 1))) (cce (fn [] (dissoc (hm :a 1) :a))) (cce (fn [] ((hm :a 1) :a)))]))))
