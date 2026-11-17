(ns vs.reader-cond-vs-feature-test
  "#?(:vs …): ValueScript's own reader feature holds in every read of a source, beside the dialect's."
  (:require [clojure.test :refer [deftest is]]))

(deftest vs-feature-selected
  (is (= :vs #?(:vs :vs :default :default)))
  (is (= :clj #?(:clj :clj :vs :vs)) "branches are tried in the order written")
  (is (= :vs #?(:cljs :cljs :vs :vs :default :default)))
  (is (= [1 2 3] [1 #?@(:vs [2 3] :default [9])])))

(deftest read-string-allow-takes-vs
  (is (= :vs (read-string {:read-cond :allow} "#?(:vs :vs :default :d)"))))
