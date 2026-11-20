(ns d11-d12-test
  "D11 and D12 (specs/eve-surface/EVE-IN-LANDING-PLAN.md). D11: quote keeps reader metadata below the datum's top
   (analyzer.vs quote-meta-build). D12: println renders as print does, so a string or char nested in a collection prints
   bare (core.vs prog--println--0..8). Every expectation is Clojure 1.12's."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest d11-nested-quoted-meta
  (is (= {:int32 true} (meta (first '[^:int32 a]))))
  (is (= [{:x true}] (map meta '(^:x c))))
  (is (= [nil {:tag 'long}] (mapv meta '[a ^long b])))
  (is (= {:k 1} (meta (second '[1 ^{:k 1} [2]]))))
  (is (= {:x true} (meta (first (first '[[^:x d]])))))
  (testing "the datum is unchanged"
    (is (= '[a b] '[^:int32 a b]))
    (is (vector? '[^:int32 a]))
    (is (list? '(^:x c)))
    (is (= '(1 [2 x]) '(1 [2 ^:y x])))))

(deftest d12-println-renders-as-print
  (is (= "[a b]\n" (with-out-str (println ["a" "b"]))))
  (is (= "{:k v}\n" (with-out-str (println {:k "v"}))))
  (is (= "(x) y\n" (with-out-str (println '("x") "y"))))
  (is (= "[c]\n" (with-out-str (println [\c]))))
  (is (= "\n" (with-out-str (println))))
  (is (= "1 2 3 4 5 6 7 8 9\n" (with-out-str (println 1 2 3 4 5 6 7 8 9))))
  (is (= "a b\n" (with-out-str (println "a" "b")))))
