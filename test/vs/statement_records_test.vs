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
