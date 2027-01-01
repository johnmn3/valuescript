(ns statement-records-test
  "Where the units of a file's load stand (vs.toolchain.records form-units): each under the reader form the session's Z
   row names, and never by its root number. A record under another form's span outlives an edit of its own form and is
   thrown away by an edit of that one; a unit under no form has no record, and a program loaded from its records then
   skips a statement. The whole path is test/hosts/statement-records/driver.vs."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.records :as records]))

;; (ns a) · (defn note …) and its Var's store · (note :one) · (do (defn twice …) (note 1) (note 2)) · #?(:cljs …) ·
;; #?(:clj (note :clj)) · (both 5 6), a macro of two calls · (note :last)
(def spans [[0 6] [7 30] [31 42] [43 90] [91 110] [111 130] [131 141] [142 154]])
(def zrows [[0 1 0 6] [1 2 7 30] [3 1 30 30] [4 1 31 42] [5 2 90 90] [7 1 90 90] [8 1 90 90] [9 1 90 90] [10 1 111 130]
            [11 1 141 141] [12 1 141 141] [13 1 142 154]])
(def units [[0 nil nil nil] [1 "a/note" 7 30] [3 nil nil nil] [4 nil nil nil] [5 "a/twice" nil nil] [7 nil nil nil]
            [8 nil nil nil] [9 nil nil nil] [10 nil nil nil] [11 nil nil nil] [12 nil nil nil] [13 nil nil nil]])

(deftest every-unit-under-its-own-form
  (let [at (records/form-units spans zrows units)]
    (is (= (count units) (count at)))
    (testing "[form, rank in it, the statement's number]"
      (is (= [[0 0 0] [1 0 nil] [1 1 1] [2 0 2]
              [3 0 nil] [3 1 3] [3 2 1000003] [3 3 2000003]
              [5 0 5] [6 0 6] [6 1 1000006] [7 0 7]]
             (mapv (fn [u] (vec (take 3 (get at (first u))))) units))))
    (testing "the span is the whole reader form's"
      (is (= [43 90] (vec (drop 3 (get at 7)))))
      (is (= [142 154] (vec (drop 3 (get at 13))))))))

(deftest a-unit-no-row-places-is-left-out
  (is (nil? (get (records/form-units spans (vec (take 3 zrows)) units) 4)))
  (is (= {} (records/form-units spans [] [[4 nil nil nil]])))
  (is (= {} (records/form-units [] zrows [[4 nil nil nil]]))))

;; (ns l) · (defn jn ([] 0) ([a & more] …)) in a file in the compiler's own mode, as THE SESSION's rows give them: the Var's
;; store (record 2, root 2), then the fixed arm (3) and the rest arm (4), both of root 1; the defn's own row counts none
(deftest a-rest-arm-stands-with-its-definition
  (let [spans [[0 24] [25 68]] zrows [[0 2 0 24] [2 1 68 68]]
        at (records/root-places [[4 [0] nil nil] [4 [1] 25 68] [4 [1] nil nil]])]
    (is (= {[4 1] [nil nil 25 68]} at))
    (is (nil? (get at [5 1])) "another request's root 1 is another form")
    (is (nil? (get (records/form-units spans zrows [[4 "rest arm" nil nil]]) 4)) "no row places it")
    (is (= [1 0 nil 25 68] (get (records/form-units spans zrows [(into [4 "rest arm"] (drop 2 (get at [4 1])))]) 4)))))

;; the session holds cohost.core's record (0) that names clo-pop, and makes: a file's statement (2) and function (3) with its
;; closure (4), a second file's statement (5), and in a request of no file (9, `emit`) the closures it still held: the first
;; statement's (6, 7) and the second's (8)
(deftest a-closure-is-of-the-form-that-made-it
  (let [r (fn [form name & leaves] {:form form :name name :leaves (vec (map-indexed vector leaves)) :clos (seq (filter (fn [l] (= "clo-" (subs l 0 (min 4 (count l))))) leaves))})
        recs [(r 1 "cohost.core/with-bindings*" "clo-pop") (r 1 "clo-pop" "cohost.core/pop")
              (r 2 "" "p/*x*" "clo-body" "clo-pop") (r 3 "p/f" "clo-pop") (r 3 "clo-pop" "cohost.core/pop")
              (r 4 "" "clo-pop")
              (r 2 "clo-body" "p/*x*") (r 2 "clo-pop" "cohost.core/pop") (r 4 "clo-pop" "cohost.core/pop")]
        win (fn [i] (cond (< i 2) 1 (< i 5) 4 (< i 6) 6 :else 9))
        of (records/closure-owners recs win #{4 6} true)]
    (is (= 2 (of 6)))
    (is (= 2 (of 7)) "the statement's, not the core's")
    (is (= 3 (of 4)) "its own request's and form's comes first")
    (is (= 5 (of 8)) "another file's is another's")
    (is (= 0 (of 1)) "the core's own")
    (is (nil? (of 2)))
    (testing "a closure in a closure, both held to the end"
      (let [recs [(r 1 "cohost.core/with-bindings*" "clo-pop") (r 2 "" "clo-f") (r 2 "clo-pop" "cohost.core/pop") (r 2 "clo-f" "clo-pop")]
            of (records/closure-owners recs (fn [i] (get [1 4 9 9] i)) #{4} true)]
        (is (= 3 (of 2)))
        (is (= 1 (of 3)))))
    (testing "without --load: the session's first"
      (is (= 0 ((records/closure-owners recs win #{4 6} false) 7))))))

;; (defn both …) edited beside: its function's record stands with rank 0, its Var's store is compiled and comes after it
(deftest a-form-s-ranks-with-some-held
  (is (= [0 1 2] (map (fn [k] (records/free-rank nil k)) (range 3))))
  (is (= [1 2] (map (fn [k] (records/free-rank #{0} k)) (range 2))))
  (is (= [0 2 4] (map (fn [k] (records/free-rank #{1 3} k)) (range 3)))))
