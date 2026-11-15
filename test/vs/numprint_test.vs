(ns numprint-test
  (:require [clojure.test :refer [deftest is testing]]))
;; UP1 A2: a user namespace's `byte` is Clojure's checked cast; the one-byte string of vs/docs/abi.md §Bytes is
;; `vs.core/byte` (MEASURED on chain s6: (byte 233) threw "Value out of range for byte: 233")

;; The number, printing, transient and misc surface the port
;; dropped, restored. Every expectation is Clojure's answer as this runtime prints it; the named divergences are the
;; status file's STEP 0d.

;; Throwable, not Exception: `assert` raises an AssertionError, an Error, which `(catch Exception …)` does not take
(defn- thrown [f]
  (try (do (f) [:returned]) (catch Throwable e [:thrown e])))

(deftest abs-magnitude
  (is (= 5 (abs -5)))
  (is (= 7 (abs 7)))
  (is (= 0 (abs 0)))
  (is (= 3.5 (abs -3.5)))
  (is (= 2.25 (abs 2.25)))
  (is (= 2147483648 (abs -2147483648))))

(deftest compare-numbers
  (is (= 1 (compare 2 1)))
  (is (= -1 (compare 1 2)))
  (is (= 0 (compare 1 1.0)))
  (is (= 0 (compare 2.0 2)))
  (is (= 1 (compare 1.5 1)))
  (is (= -1 (compare 1 1.5)))
  (is (= 1 (compare 4294967296 1)))
  (is (= -1 (compare -70000 70000)))
  (is (= -1 (compare 2147483647 2147483648))))

(deftest compare-nil-strings-idents
  (is (= -1 (compare nil 1)))
  (is (= 0 (compare nil nil)))
  (is (= 1 (compare "a" nil)))
  (is (= 1 (compare "b" "a")))
  (is (= 2 (compare "abc" "a")))
  (is (= -2 (compare "a" "c")))
  (is (= 0 (compare "" "")))
  (is (= -1 (compare \a \b)))
  (is (= -1 (compare :a :b)))
  (is (= -1 (compare :b :a/z)))
  (is (= -1 (compare :a/b :a/c)))
  (is (= -1 (compare 'x 'y)))
  (is (= 1 (compare 'n/x 'y))))

(deftest compare-booleans-vectors
  (is (= -1 (compare false true)))
  (is (= 0 (compare true true)))
  (is (= -1 (compare [1 2] [1 3])))
  (is (= 1 (compare [1 2 3] [9 9])))
  (is (= 0 (compare [] [])))
  (is (= -1 (compare [1 :a] [1 :b]))))

(deftest compare-refuses-mixed-kinds
  (is (= :thrown (first (thrown (fn [] (compare 1 "a"))))))
  (is (= :thrown (first (thrown (fn [] (compare :a "a"))))))
  (is (= :thrown (first (thrown (fn [] (compare {} {})))))))

(deftest comparisons-as-values
  (is (= true ((fn [f a b] (f a b)) > 3 1)))
  (is (= false ((fn [f a b] (f a b)) < 3 1)))
  (is (= false (apply < [3 1])))
  (is (= true (apply <= [1 1])))
  (is (= true (apply >= [2 1])))
  (is (= 1 ((fn [f a b] (f a b)) compare 2 1))))

;; bit-test / bit-set / bit-clear / bit-flip take x a long and the bit index mod 64 — Clojure's, as every bit op of a user
;; namespace is (UP1 A2; the boundary values below MEASURED with babashka)
(deftest bit-test-set-clear-flip
  (is (= true (bit-test 6 1)))
  (is (= false (bit-test 6 0)))
  (is (= 7 (bit-set 6 0)))
  (is (= 4 (bit-clear 6 1)))
  (is (= 7 (bit-flip 6 0)))
  (is (= -2 (bit-flip -1 0)))
  (is (= 4 (bit-flip 5 64))))

(deftest bit-ops-at-the-i32-i64-boundary
  ;; an operand past i32 is a long, a bit index past 31 one of its 64 bits
  (is (= 2147483648 (bit-set 0 31)))
  (is (= 1099511627776 (bit-set 0 40)))
  (is (= true (bit-test 1099511627776 40)))
  (is (= false (bit-test 1099511627776 8)))
  (is (= 2147483647 (bit-clear 4294967295 31)))
  (is (= 4294967296 (bit-flip 0 32)))
  (is (= 1099511627776 (bit-or 0 (bit-shift-left 1 40))))
  (is (= (bit-set 0 40) (bit-or 0 (bit-shift-left 1 40)))))

(deftest pr-family-strings
  (is (= "\"a\" :k" (pr-str "a" :k)))
  (is (= "" (pr-str)))
  (is (= "{:a 1}" (pr-str {:a 1})))
  (is (= "[1 \"b\"] nil" (pr-str [1 "b"] nil)))
  (is (= "\"x\"\n" (prn-str "x")))
  (is (= "a :k sym" (print-str "a" :k 'sym)))
  (is (= "nil" (print-str nil)))
  (is (= "x\n" (println-str "x")))
  (is (= "1 2 3 4 5" (print-str 1 2 3 4 5)))
  (is (= "#\"a+\"" (pr-str #"a+"))))

(deftest fnil-defaults
  (is (= 1 ((fnil inc 0) nil)))
  (is (= 6 ((fnil inc 0) 5)))
  (is (= 3 ((fnil + 1 2) nil nil)))
  (is (= 13 ((fnil + 10) nil 1 2)))
  (is (= 6 ((fnil + 1 2 3) nil nil nil)))
  (is (= {:n 1} (update {} :n (fnil inc 0))))
  (is (= {:n "a"} (update {} :n (partial str "a")))))
;; pr-str of the 0xC0 0xC1 byte string: its two bytes as they are inside the quotes, 4 bytes (vs/docs/abi.md §Bytes).
;; This pinned 6 — each byte re-encoded as the character of its value — the defect FIXES-d2a.md D2a fixes.
(deftest pr-of-c0-c1-bytes
  (is (= 4 (count (pr-str (bytes (vs.core/byte 0xC0) (vs.core/byte 0xC1))))))
  (is (= (bytes "\"" (vs.core/byte 0xC0) (vs.core/byte 0xC1) "\"") (pr-str (bytes (vs.core/byte 0xC0) (vs.core/byte 0xC1)))))
  (is (= 3 (count (println-str (bytes (vs.core/byte 0xC0) (vs.core/byte 0xC1)))))))

(deftest memoize-caches
  (let [calls (atom 0)
        f (memoize (fn [x y] (swap! calls inc) (+ x y)))]
    (is (= 3 (f 1 2)))
    (is (= 3 (f 1 2)))
    (is (= 5 (f 2 3)))
    (is (= 2 @calls))))

(deftest delay-forces-once
  (let [n (atom 0)
        d (delay (swap! n inc) :v)]
    (is (= 0 @n))
    (is (= true (delay? d)))
    (is (= false (realized? d)))
    (is (= :v @d))
    (is (= :v (force d)))
    (is (= :v (deref d)))
    (is (= 1 @n))
    (is (= true (realized? d))))
  (is (= false (delay? 1)))
  (is (= 5 (force 5))))

(deftest delay-keeps-its-exception
  (let [n (atom 0)
        d (delay (swap! n inc) (throw (ex-info "boom" {})))]
    (is (= :thrown (first (thrown (fn [] @d)))))
    (is (= :thrown (first (thrown (fn [] (force d))))))
    (is (= 1 @n))))

(deftest gensym-fresh
  (is (= true (symbol? (gensym))))
  (is (= true (symbol? (gensym "g"))))
  (is (not= (gensym) (gensym)))
  (is (= "G__" (subs (name (gensym)) 0 3)))
  (is (= "gx" (subs (name (gensym "gx")) 0 2))))

(deftest assert-arities
  (is (nil? (assert true)))
  (is (nil? (assert (= 1 1) "fine")))
  (is (= "Assert failed: (= 1 2)" (ex-message (second (thrown (fn [] (assert (= 1 2))))))))
  (is (= "Assert failed: boom\n(= 1 2)" (ex-message (second (thrown (fn [] (assert (= 1 2) "boom")))))))
  (let [n (atom 0)]
    (assert (= 1 1) (do (swap! n inc) "msg"))
    (is (= 0 @n))))

(deftest transients
  (is (= [1 2 3] (persistent! (conj! (transient [1 2]) 3))))
  (is (= [9 2] (persistent! (assoc! (transient [1 2]) 0 9))))
  (is (= [1 2 3] (persistent! (assoc! (transient [1 2]) 2 3))))
  (is (= [1] (persistent! (pop! (transient [1 2])))))
  (is (= [0 1 2 3 4] (persistent! (reduce conj! (transient []) (range 5)))))
  (is (= true (vector? (persistent! (transient [1])))))
  (let [v [1 2]
        t (transient v)]
    (conj! t 3)
    (is (= [1 2] v)))
  (is (= {:a 1} (persistent! (assoc! (transient {}) :a 1))))
  (is (= {:b 2} (persistent! (dissoc! (transient {:a 1 :b 2}) :a))))
  (is (= #{1 2} (persistent! (conj! (transient #{1}) 2))))
  (is (= #{1} (persistent! (disj! (transient #{1 2}) 2)))))

(deftest sort-and-sort-by
  (is (= [1 2 3] (sort [3 1 2])))
  (is (= [1.5 2 3] (sort [3 1.5 2])))
  (is (= ["C" "a" "b"] (sort ["b" "a" "C"])))
  (is (= [:a :b :c] (sort [:c :a :b])))
  (is (= [1 2 3] (sort #{3 1 2})))
  (is (= [1 3] (sort (list 3 1))))
  (is (= true (empty? (sort []))))
  (is (= true (empty? (sort nil))))
  (is (= [3 2 1] (sort > [1 3 2])))
  (is (= [3 2 1] (sort (fn [a b] (- b a)) [1 3 2])))
  (is (= [1 2] (sort compare [2 1])))
  (is (= [{:a 1} {:a 2}] (sort-by :a [{:a 2} {:a 1}])))
  (is (= [[0 :a] [1 :b] [1 :a]] (sort-by first [[1 :b] [0 :a] [1 :a]])))
  (is (= ["ccc" "aa" "b"] (sort-by count > ["aa" "b" "ccc"])))
  (is (= [nil 1 2] (sort [2 nil 1]))))
