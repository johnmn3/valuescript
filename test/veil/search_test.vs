(ns veil.search-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is]]
            [veil.text :as t]
            [veil.search :as s]
            [veil.rangeset :as rs]))

(deftest search-all
  (let [doc (t/text-from-string "hello world hello")
        m1 (s/find-matches doc (s/make-query "hello"))
        m2 (s/find-matches doc (s/make-query "xyz"))
        doc2 (t/text-from-string "Hello HELLO hello")
        m3 (s/find-matches doc2 (s/make-query "hello"))
        m4 (s/find-matches doc2 (s/make-query "hello" {:case-sensitive true}))
        doc3 (t/text-from-string "foo123 bar456")
        m5 (s/find-matches doc3 (s/make-query "\\d+" {:regex true}))
        rset (s/matches->rangeset m1)
        doc4 (t/text-from-string "aa bb aa bb aa")
        ss (s/update-search (s/make-search-state) doc4 (s/make-query "aa"))
        ss2 (s/next-match ss)]
    (is (= 2 (count m1)) "literal")
    (is (= 0 (count m2)) "no match")
    (is (= 3 (count m3)) "case-insensitive")
    (is (= 1 (count m4)) "case-sensitive")
    (is (= 2 (count m5)) "regex")
    (is (= 2 (rs/range-set-size rset)) "rangeset")
    (is (= 0 (:current-match ss)) "first match")
    (is (= 1 (:current-match ss2)) "next match")))
