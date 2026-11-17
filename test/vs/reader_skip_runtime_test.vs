(ns vs.reader-skip-runtime-test
  "The reader drops a skipped form at run time: a #_ discard and a reader conditional no branch of which is selected."
  (:require [clojure.test :refer [deftest is]]))

(deftest discard-is-dropped
  (is (= [1 3] (read-string "[1 #_2 3]")))
  (is (= '(a c) (read-string "(a #_b c)")))
  (is (= 7 (read-string "#_5 7"))))

(deftest unselected-conditional-is-dropped
  (is (= [1 3] (read-string {:read-cond :allow} "[1 #?(:cljs 2) 3]")))
  (is (= [1 3] (read-string {:read-cond :allow :features #{:foo}} "[1 #?(:cljs 2 :jank 4) 3]")))
  (is (= 7 (read-string {:read-cond :allow} "#?(:cljs 2) 7")))
  (is (= [1 2 3] (read-string {:read-cond :allow :features #{:cljs}} "[1 #?(:cljs 2) 3]"))))
