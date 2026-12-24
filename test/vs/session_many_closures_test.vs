;; vs-test-timeout: 1800
;; session_many_closures_test.vs — a program with more lifted closures than one block of THE CLOSURE TABLE holds, compiled
;; through THE SESSION and linked. The table grows by 64 KB blocks of 4,094 rows (boot.vs clo_blk_new, clo_row); a reader
;; that indexes it as one flat block takes the bytes past row 4,093 for a row. MEASURED before (2026-12-23, pair
;; 3c962a81719309be): the dump of 4,200 closures held 4,094 rows and 106 blank ones, rc 0, and the clojurians mirror's page
;; (4,157) lost 60 closures the same way and trapped at start: the blank name was a function value's name, so an "" of the
;; program was that value's row number.
;; 84 groups of 50 are 4,200 closures, each capturing a value read at run time: a closure that captures nothing is still
;; reached by its name when its row is lost (MEASURED: such a program ran right over the 106 blank rows).
(ns session-many-closures-test
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]))

(def GROUPS 84)
(def SIZE 50)
(def base (atom 100000))

;; (a file that defines a macro takes THE SESSION) n defs fs0, fs1, …, each a vector of 50 closures: closure i adds i and
;; the base its group read
(defmacro def-groups [n]
  (let [syms (mapv (fn [g] (symbol (str "fs" g))) (range n))]
    `(do ~@(map (fn [g] `(def ~(nth syms g)
                           (let [~'b (deref base)]
                             ~(mapv (fn [k] (let [i (+ (* g 50) k)] `(fn [~'x] (+ ~'x ~'b ~i)))) (range 50)))))
                (range n))
         (def ~'all-fns (vec (concat ~@syms))))))

(def-groups 84)

(deftest every-closure-is-its-own
  (is (= (* GROUPS SIZE) (count all-fns)))
  (is (= [] (vec (take 5 (remove (fn [i] (= (+ 100007 i) ((nth all-fns i) 7))) (range (count all-fns))))))
      "closure i adds i, those past the table's first block too"))

(defn- blank-of [s] (if (= s "") "" s))
(def table {"" :empty "a" :a})

(deftest the-empty-string-is-a-string
  (testing "no function value is named by the empty name"
    (is (string? (blank-of (subs "a" 1))))
    (is (= 0 (count (blank-of (subs "a" 1)))))
    (is (= "ab" (str "a" (blank-of "") "b")))
    (is (= :empty (get table (subs "a" 1))))
    (is (= "ab" (str/replace "a-b" "-" "")))
    (is (= ["" "x"] (str/split ",x" #",")))
    (is (= [""] (vec (filter (fn [s] (= "" s)) ["" "x"]))))))
