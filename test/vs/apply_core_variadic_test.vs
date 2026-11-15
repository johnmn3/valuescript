(ns apply-core-variadic-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; F24 (sim-fixes-3). A CORE fn value carries only the invoke entries of 0-3 args (its cid is its name leaf), so
;; `apply` past three args — and a call through a value of four or more args, which the runtime makes an `apply` —
;; reached `rt-calln`, which threw Clojure's arity error whatever the fn's arities: `(apply hash-set [1 2 3 4])` ->
;; "Wrong number of args (4) passed to a fn". Several names also trapped at three args or fewer through apply, where
;; their rows stop at two (`(apply max [1 2 3])`, `(apply = [1 1 1])`, `(apply not= [1 2])`), `max-key` / `min-key`
;; had no row at all, and `list*` did not resolve. core.vs `prog-h-hof-spread` now spreads each variadic core name by
;; its own rule, at any count. MEASURED on the committed builder (2026-10-04, 11:04 AM - 12:20 PM ET): every call
;; under `the-eighteen` caught the arity error (`list*`'s refused to compile, rc 75).

(defn- caught [thunk] (try (thunk) :returned (catch :default e e)))
(defn- msg [thunk]
  (let [e (caught thunk)
        m (if (string? e) e (ex-message e))
        i (when (string? m) (str/index-of m " passed to"))]
    (cond i (subs m 0 (+ i 10)) (some? m) m :else e)))

(deftest the-eighteen
  (testing "the writeup's eighteen Clojure-valid calls (FIXES-sf3-f24.md, edge map)"
    (is (= #{1 2 3 4} (apply hash-set [1 2 3 4])))
    (is (= 4 (count (apply hash-set [1 2 3 4]))))
    (is (= {} (apply dissoc [{:a 1 :b 2 :c 3} :a :b :c])))
    (is (= #{4} (apply disj [#{1 2 3 4} 1 2 3])))
    (is (= {:a 6} (apply merge-with [+ {:a 1} {:a 2} {:a 3}])))
    (is (= true (apply = [1 1 1 1])))
    (is (= true (apply < [1 2 3 4])))
    (is (= '(1 2 3 4) (apply interleave [[1] [2] [3] [4]])))
    (is (= '(1 2 3 4) (apply list* [1 2 3 [4]])))
    (is (= [[1 2 3]] (apply mapv [vector [1] [2] [3]])))
    (is (= 4 ((apply comp [inc inc inc inc]) 0)))
    (is (= 10 ((apply partial [+ 1 2 3]) 4)))
    (is (= [2 0 2 0] ((apply juxt [inc dec inc dec]) 1)))
    (is (= "ccc" (apply max-key [count "a" "bb" "ccc"])))
    (is (= #{1 2 3 4} ((fn [g] (g 1 2 3 4)) hash-set)))
    (is (= true ((fn [g] (g 1 1 1 1)) =)))
    (is (= {:a 1 :b 2} (apply assoc [{} :a 1 :b 2])))
    (is (= {:a 4} (apply update [{:a 1} :a + 1 2])))
    (is (= {:a 1 :b 2} ((fn [g] (g {} :a 1 :b 2)) assoc)))))

(deftest hash-set-edges
  (testing "an empty seq, one item, duplicates, many items"
    (is (= #{} (apply hash-set [])))
    (is (= true (set? (apply hash-set []))))
    (is (= 0 (count (apply hash-set []))))
    (is (= #{7} (apply hash-set [7])))
    (is (= #{1 2 3} (apply hash-set [1 1 2 2 3])))
    (is (= 3 (count (apply hash-set [1 1 2 2 3]))))
    (is (= 100 (count (apply hash-set (range 100)))))
    (is (= #{1 2 3} (apply hash-set [1 2 3]))))
  (testing "a list, a lazy seq, a set as the arg seq"
    (is (= #{1 2 3 4 5} (apply hash-set '(1 2 3 4 5))))
    (is (= #{2 3 4 5 6} (apply hash-set (map inc [1 2 3 4 5]))))
    (is (= #{1 2 3 4 5} (apply hash-set #{1 2 3 4 5})))
    (is (= #{0 1 2 3 4 5} (apply hash-set (range 6)))))
  (testing "leading fixed args"
    (is (= #{1 2 3 4 5} (apply hash-set 1 2 [3 4 5])))
    (is (= #{1 2 3 4 5} (apply hash-set 1 2 3 4 [5])))
    (is (= #{1} (apply hash-set 1 []))))
  (testing "the set behaves as one"
    (is (= true (contains? (apply hash-set [1 2 3 4]) 3)))
    (is (= #{1 2 3 4 5} (conj (apply hash-set [1 2 3 4]) 5)))
    (is (= #{1 2 3} (disj (apply hash-set [1 2 3 4]) 4)))))

(deftest collection-constructors
  (testing "every variadic constructor through apply, at any count"
    (is (= {:a 1 :b 2 :c 3} (apply array-map [:a 1 :b 2 :c 3])))
    (is (= {} (apply array-map [])))
    (is (= {1 2 3 4 5 6 7 8 9 10} (apply hash-map [1 2 3 4 5 6 7 8 9 10])))
    (is (= [0 1 2 3 4 5 6 7 8] (apply vector (range 9))))
    (is (= '(1 2 3 4 5) (apply list [1 2 3 4 5])))
    (is (= [1 2 3 4] (vec (apply sorted-set [4 3 2 1]))))
    (is (= [1 3] (keys (apply sorted-map [3 4 1 2]))))
    (is (= "1234" (apply str [1 2 3 4])))
    (is (= '(1 2 3 4) (apply concat [[1] [2] [3] [4]])))
    (is (= [1 2 3 4] (apply conj [[] 1 2 3 4])))))

(deftest associative-writes
  (testing "assoc / dissoc / disj / update / update-in past their rows"
    (is (= {:a 1 :b 2 :c 3 :d 4} (apply assoc [{} :a 1 :b 2 :c 3 :d 4])))
    (is (= {:a 1 :b 2 :c 3} (apply assoc {} :a 1 [:b 2 :c 3])))
    (is (= [:x 2 :z] (apply assoc [[1 2 3] 0 :x 2 :z])))
    (is (= "assoc expects even number of arguments after map/vector, found odd number"
           (msg (fn [] (apply assoc [{} :a 1 :b])))))
    (is (= {:d 4} (apply dissoc {:a 1 :b 2 :c 3 :d 4} [:a :b :c])))
    (is (= #{5} (apply disj #{1 2 3 4 5} [1 2 3 4])))
    (is (= {:a 7} (apply update [{:a 1} :a + 1 2 3])))
    (is (= {:a 2} (apply update {:a 1} [:a + 1])))
    (is (= {:a {:b 4}} (apply update-in [{:a {:b 1}} [:a :b] + 1 2])))
    (is (= {:a {:b 7}} (apply update-in {:a {:b 1}} [[:a :b] + 1 2 3])))
    (is (= {:a 3 :b 6} (apply merge-with + {:a 1} [{:a 2 :b 1} {:b 5}])))
    (is (= {:a 1 :b 2 :c 3 :d 4} (apply merge [{:a 1} {:b 2} {:c 3} {:d 4}])))))

(deftest comparisons-and-folds
  (testing "= < > <= >= not= over any count of args"
    (is (= true (apply = [1])))
    (is (= true (apply = [:a :a :a])))
    (is (= false (apply = [1 1 2 1])))
    (is (= true (apply = [[1 2] '(1 2) [1 2] (list 1 2)])))
    (is (= true (apply < [5])))
    (is (= false (apply < [1 3 2 4])))
    (is (= true (apply > [4 3 2 1])))
    (is (= true (apply <= [1 2 2 4])))
    (is (= true (apply >= [4 3 3 1])))
    (is (= true (apply not= [1 1 1 2])))
    (is (= false (apply not= [1 1 1 1])))
    (is (= true (apply not= [1 2])))
    (is (= false (apply not= [1]))))
  (testing "the left folds, from three args"
    (is (= 5 (apply max [1 5 3])))
    (is (= 1 (apply min [4 2 3 1])))
    (is (= 7 (apply - [10 1 2])))
    (is (= 15 (apply + [1 2 3 4 5])))
    (is (= 1 (apply bit-and [15 7 3 1])))
    (is (= 7 (apply bit-or [1 2 4])))
    (is (= 14 (apply bit-xor [1 2 4 8 1])))
    (is (= "4" ((apply comp [str inc inc inc inc]) 0)))
    (is (= [1 2 3] (persistent! (apply conj! [(transient []) 1 2 3]))))))

(deftest seqs-and-fns
  (testing "map / mapv / mapcat / interleave over three or more colls"
    (is (= '([1 3 5 7] [2 4 6 8]) (apply map vector [[1 2] [3 4] [5 6] [7 8]])))
    (is (= [[1 3 5 7] [2 4 6 8]] (apply mapv vector [[1 2] [3 4] [5 6] [7 8]])))
    (is (= '(111 222) (apply map + [[1 2 3] [10 20] [100 200 300]])))
    (is (= '(1 3 5 2 4 6) (apply mapcat list [[1 2] [3 4] [5 6]])))
    (is (= '(1 3 5 7 2 4 6 8) (apply interleave [[1 2] [3 4] [5 6] [7 8]]))))
  (testing "juxt / partial / trampoline / swap! past their rows"
    (is (= [2 0 "1" [1] '(1)] ((apply juxt [inc dec str vector list]) 1)))
    (is (= [1 2 3 4 5 6] ((apply partial [vector 1 2 3 4]) 5 6)))
    (is (= 6 (apply trampoline [(fn [a b c] (+ a b c)) 1 2 3])))
    (is (= 6 (let [a (atom 0)] (apply swap! a + [1 2 3]) @a))))
  (testing "max-key / min-key, the last of equals"
    (is (= "bb" (apply max-key [count "aa" "bb" "c"])))
    (is (= "c" (apply min-key [count "aaa" "bb" "c" "dd"])))
    (is (= "bb" (max-key count "a" "bb")))
    (is (= "a" (min-key count "a" "bb")))
    (is (= "ccc" (max-key count "a" "ccc" "bb"))))
  (testing "list*: (seq x) at one arg, else consed onto the last"
    (is (= '(1 2 3) (list* 1 [2 3])))
    (is (= nil (list* [])))
    (is (= '(1) (list* 1 [])))
    (is (= '(1 2 3 4 5 6) (apply list* 1 2 [3 4 [5 6]])))
    (is (= '(1 2 0 1 2) (take 5 (apply list* [1 2 (range)])))))
  (testing "the string printers"
    (is (= "1 \"a\" :b nil" (apply pr-str [1 "a" :b nil])))
    (is (= "1 \"a\" :b nil\n" (apply prn-str [1 "a" :b nil])))
    (is (= "1 a :b nil" (apply print-str [1 "a" :b nil])))
    (is (= "1 a :b nil\n" (apply println-str [1 "a" :b nil])))))

(deftest through-a-value
  (testing "a call of four or more args through a fn value is an apply"
    (is (= 15 ((fn [g] (g 1 2 3 4 5)) +)))
    (is (= false ((fn [g] (g 1 3 2 4)) <)))
    (is (= '([1 2 3]) ((fn [g] (g vector [1] [2] [3])) map)))
    (is (= #{1 2 3 4 5 6} ((fn [g] (g 1 2 3 4 5 6)) hash-set)))
    (is (= {:a 1 :b 2 :c 3} ((fn [g] (g {} :a 1 :b 2 :c 3)) assoc)))))

(deftest no-rule-keeps-the-arity-error
  (testing "a core fn with no variadic arity still throws Clojure's arity error"
    (is (= "Wrong number of args (4) passed to" (msg (fn [] (apply inc [1 2 3 4])))))))
