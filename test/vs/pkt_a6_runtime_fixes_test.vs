(ns a6.fixture.paths
  "A library namespace that defines core names, as java.nio.file.Paths/get and java.nio.file.Files/list do.")

(defn get [x] (str "paths:" x))
(defn list [& xs] (str "files:" (count xs)))
(defn sort [x] (str "sorted:" x))

(ns pkt-a6-runtime-fixes-test
  "UP1 A6 — the coordinator's runtime fixes (test/up1-conformance/A6-STATUS.md):
   (1) a library namespace's defn of a core name no longer takes the core fn program-wide (boot.wat $lk_nameeq);
   (2) a vector / map / set literal evaluates its items left to right when one is a do / let / try
       (program-runtime.wat $sv_hoistl); (3) slurp / spit of a source that is not a path string reach clojure.java.io
       (analyzer.vs java-io-form — exercised end to end in pkt_a6_import_file_test.vs)."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest core-names-stay-core
  (testing "the core fn, however it is spelled"
    (is (= 1 (get {:a 1} :a)))
    (is (= 1 (clojure.core/get {:a 1} :a)))
    (is (= 1 (:a {:a 1})))
    (is (= 7 (get [5 6 7] 2)))
    (is (= '(1 2) (list 1 2)))
    (is (= [1 2 3] (sort [3 1 2]))))
  (testing "the library's own vars, by their qualified names"
    (is (= "paths:x" (a6.fixture.paths/get "x")))
    (is (= "files:2" (a6.fixture.paths/list 1 2)))
    (is (= "sorted:y" (a6.fixture.paths/sort "y")))))

(deftest literal-items-run-left-to-right
  (testing "a do / let / try item runs after the items to its left"
    (let [a (atom 0)] (is (= [1 2] [(swap! a inc) (do (swap! a inc))])))
    (let [a (atom 0)] (is (= [1 2] (identity [(swap! a inc) (let [x (swap! a inc)] x)]))))
    (let [a (atom 0)] (is (= [1 2] [(swap! a inc) (try (swap! a inc) (catch :default e e))])))
    (let [c (atom 0)] (is (= [1 6] [(inc @c) (do (reset! c 5) (inc @c))])))
    (let [a (atom 0)] (is (= [1 [2 3]] [(swap! a inc) [(swap! a inc) (do (swap! a inc))]]))))
  (testing "a map's entries and a set's elements, in order"
    (let [a (atom 0)] (is (= {:x 1 :y 2} {:x (swap! a inc) :y (do (swap! a inc))})))
    (let [a (atom 0)] (is (= #{1 10} #{(swap! a inc) (do (swap! a inc) 10)}))))
  (testing "items after the last block run where they stand"
    (let [log (atom [])]
      (is (= [:a :b :c]
             (do [(swap! log conj :a) (do (swap! log conj :b)) (swap! log conj :c)] @log))))))
