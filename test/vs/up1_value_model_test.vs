(ns up1-value-model-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as s]))

;; UP1 wave-2 value-model batch: the cljs predicate names, the sorted-collection
;; predicates, variadic transient conj!/disj!, the typed coercion fns, file-seq,
;; the LongRange class of a bigint-bounded range, BigInt through format's
;; integral conversions, a transducer descriptor CALLED as a fn, the reader's
;; lone-surrogate-at-end-of-input trap, and extends? of an inline defrecord.
;; Each deftest names the corpus rows (vendor/jolt-conformance ids) it pins.

(deftest cljs-predicates
  (testing "c2824: object? answers false — VS values are values, never raw host objects"
    (is (= false (object? 1)))
    (is (= false (object? {})))
    (is (= false (object? nil))))
  (testing "c2825: undefined? answers false of any value there is"
    (is (= false (undefined? 1)))
    (is (= false (undefined? nil)))))

(deftest sorted-predicates
  (testing "c3648 c3649: sorted-map?"
    (is (= true (sorted-map? (sorted-map 1 :a))))
    (is (= false (sorted-map? {:a 1})))
    (is (= false (sorted-map? (sorted-set 1)))))
  (testing "c3650 c3651 c3681: sorted-set?"
    (is (= true (sorted-set? (sorted-set 1))))
    (is (= false (sorted-set? #{1})))
    (is (= true (sorted-set? (empty (sorted-set 1)))))
    (is (= false (sorted-set? (sorted-map))))))

(deftest transient-variadic
  (testing "c3573 c3574: conj! folds its extra args, nil among them"
    (is (= 2 (count (persistent! (conj! (transient #{}) nil 1)))))
    (is (= true (contains? (persistent! (conj! (transient #{}) nil 1)) nil))))
  (testing "c3575 c3576: disj! folds its extra args"
    (is (= 1 (count (persistent! (disj! (conj! (transient #{}) nil 1) nil)))))
    (is (= false (contains? (persistent! (disj! (conj! (transient #{}) nil 1) nil)) nil))))
  (testing "c3944: onto a transient vector"
    (is (= [1 2 3] (persistent! (conj! (transient [1]) 2 3)))))
  (testing "c3967: set dedup across the fold"
    (is (= #{1 2 3} (persistent! (conj! (transient #{}) 1 2 2 3)))))
  (testing "c3973: two spellings of one entry count once"
    (is (= 1 (count (persistent! (conj! (transient #{}) {:a 1} (hash-map :a 1))))))))

(deftest coercion-fns
  (testing "c4096 c4099 c4100 c4101: the plural coercions answer a vector of the singular ones"
    (is (= '(true) (booleans [true])))
    (is (= '(1) (ints [1])))
    (is (= '(1) (longs [1])))
    (is (= '(1) (shorts [1]))))
  (testing "the elements are coerced, not copied — a BigInt element through the checked cast door (UP1 C3 row 3)"
    (is (= '(1 2) (ints [1.9 2])))
    (is (= '(5) (longs [(bigint 5)])))
    (is (= '(5) (ints [(bigint 5)]))))
  (testing "c4102: chars, and nil in is nil out"
    (is (= \a (first (chars [\a]))))
    (is (= nil (ints nil)))))

(deftest file-seq-walk
  (testing "c3700: the walk reaches the tree's files, the root among them"
    (is (= true (boolean (some (fn [p] (s/ends-with? p "README.md")) (file-seq "."))))))
  (testing "the walk never lists `.` or `..` (fs_readdir does; File.listFiles never): before, the root re-entered itself as ./. for ever (UP1 C3 row 1)"
    (is (not-any? (fn [p] (s/ends-with? p "/.")) (take 64 (file-seq ".")))))
  (testing "a path that is not a directory walks as itself alone (the step reads the SEQ of its pending paths, not the concat carrier)"
    (is (= '("no-such-dir-up1") (file-seq "no-such-dir-up1")))))

(deftest range-bigint-class
  (testing "c4156: a bigint bound that fits a long takes the LongRange path"
    (is (= clojure.lang.LongRange (class (range 0 (bigint 5)))))
    (is (= '(0 1 2 3 4) (range 0 (bigint 5))))
    (is (= '(-5 -4 -3 -2 -1) (range (bigint -5) 0))))   ;; a negative bound: the sign byte dropped, not a [1,0) leaf (UP1 C3 row 2)
  (testing "a bound past a long keeps the generic lazy range"
    (is (= 3 (count (take 3 (range 0 (bigint "99999999999999999999999"))))))))

(deftest format-bigint
  ;; %d %o %x refuse a BigInt, as the JDK refuses one (Clojure 1.12.0: clojure.lang.BigInt is no BigInteger). Until
  ;; 2026-12-04 this case pinned the jolt corpus's c6010 — a signed-magnitude spelling the corpus calls jolt-only — and
  ;; the overlay re-expects that row to the JVM's throw (vendor/jolt-conformance-overlay)
  (testing "c6010: %x of a BigInt throws IllegalFormatConversionException, as on the JVM"
    (is (= ["x != clojure.lang.BigInt" "x != clojure.lang.BigInt" "x != clojure.lang.BigInt"]
           (mapv (fn [n] (try (format "%x" n) (catch java.util.IllegalFormatConversionException e (ex-message e))))
                 [-1180591620717411303424N 1180591620717411303424N -9223372036854775809N]))))
  (testing "the other integral conversions refuse a bigint too"
    (is (= ["d != clojure.lang.BigInt" "o != clojure.lang.BigInt" "x != clojure.lang.BigInt"]
           (mapv (fn [[s n]] (try (format s n) (catch java.util.IllegalFormatConversionException e (ex-message e))))
                 [["%d" (bigint 42)] ["%o" (bigint 8)] ["%x" (bigint -255)]])))))

(deftest transducer-called-as-fn
  (testing "c5091 c5092: the descriptor applied to a reducing fn answers the step fn"
    (is (= [6] (((map +) conj) [] 1 2 3)))
    (is (= [3] (((map +) conj) [] 3))))
  (testing "the step fn's init and completion arities are the rf's"
    (let [step ((map inc) conj)]
      (is (= [] (step)))
      (is (= [2] (step [] 1)))
      (is (= [2] (step [2])))))
  (testing "stage state rides the step fn: filter's step has the rf's arities only (Clojure 1.12 throws too), take stops"
    ;; a transducer's step fn is 0/1/2-ary; four inputs at once is an ArityException, as on the JVM
    ;; (clojure.core/filter/fn--…: "Wrong number of args (5)"); a message-only divergence stays (VS counts the inputs, 4)
    (is (thrown? clojure.lang.ArityException (((filter odd?) conj) [] 1 2 3 4)))
    (is (= [3] (((filter odd?) conj) [] 3)))
    (is (= [] (((filter odd?) conj) [] 2)))
    (let [step ((take 2) conj)]
      (is (= [1] (step [] 1)))
      ;; the step that reaches the limit answers (reduced [1 2]) in Clojure and VS alike — read through unreduced
      (is (= [1 2] (unreduced (step [1] 2))))
      (is (= [1 2] (unreduced (step [1 2] 3))))))
  (testing "the descriptor still runs as a descriptor"
    (is (= [2 3 4] (sequence (map inc) [1 2 3])))
    (is (= 9 (transduce (map inc) + 0 [1 2 3])))))

(deftest reader-lone-surrogate
  (testing "c5755: a lone high surrogate at the end of the input is a reader error, not a trap"
    (is (= :threw (try (read-string "\"\\ud800\"") :returned (catch :default e :threw)))))
  (testing "a truncated unicode escape is a reader error too"
    (is (= :threw (try (read-string "\"\\u12\"") :returned (catch :default e :threw)))))
  (testing "a well-formed pair still combines"
    (is (= "😀" (read-string "\"\\ud83d\\ude00\"")))))

(deftest extends-inline-record
  (testing "c5799: a type that implements a protocol inline in its defrecord extends it"
    ;; the record's key is THIS ns's ("up1-value-model-test/R6m"), so the class symbol names this ns; c5799's own
    ;; `'user.R6m` holds in a ns-less program. A symbol's key is read through its text (the symbol arm before the
    ;; string arm in prog-h-type-key, UP1 C3 row 6); the type symbol itself names the same key
    (defprotocol P6m (p6m [x]))
    (defrecord R6m [] P6m (p6m [x] 1))
    (is (= true (extends? P6m 'up1-value-model-test.R6m)))
    (is (= true (extends? P6m R6m)))))
