(ns beside-test
  "The objects of a program's finished files are made while the later ones are compiled (vs.main.beside): one build at a time,
   none for a few records, each record asked for once."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.main.beside :as beside]))

(defn- fake [] (let [log (atom {:lists [] :over #{} :closed []})]
                 [{:start! (fn [t] (swap! log update :lists conj t) (count (:lists @log)))
                   :ended? (fn [h ms] (when (pos? ms) (swap! log update :over conj h)) (contains? (:over @log) h))
                   :close! (fn [h] (swap! log update :closed conj h))} log]))
(defn- unit [clos run] {:clos clos :run run})

(deftest built-in-batches-one-at-a-time
  (let [[io log] (fake) b (beside/builder io "/r" 3)]
    (is (not (beside/add! b (unit [["clo-1" "c1\n"]] "a1\n"))))
    (is (= [] (:lists @log)) "two records are no batch")
    (is (beside/add! b (unit [["clo-1" "c1\n"] ["clo-2" "c2\n"]] "b1\n")))
    (is (= ["root /r\nc1\na1\nc2\nb1\n"] (:lists @log)) "a closure two files share is asked for once")
    (is (beside/add! b (unit [] "d1\nd2\nd3\nd4\n")))
    (is (= 1 (count (:lists @log))) "none beside the one that runs")
    (swap! log update :over conj 1)
    (is (beside/turn! b))
    (is (= [1] (:closed @log)))
    (is (= "root /r\nd1\nd2\nd3\nd4\n" (second (:lists @log))))
    (is (beside/add! b (unit [] "e1\ne2\ne3\n")))
    (is (nil? (beside/done! b)))
    (is (= [1 2] (:closed @log)) "the one that runs is waited for")
    (is (= 2 (count (:lists @log))) "and no other is begun: the launch's own build makes the rest")))

(deftest one-that-cannot-start-costs-nothing
  (let [n (atom 0) b (beside/builder {:start! (fn [_] (swap! n inc) nil) :ended? (fn [_ _] true) :close! (fn [_] (is false))} "/r" 1)]
    (is (not (beside/add! b (unit [] "a\n"))))
    (is (= 1 @n))
    (is (nil? (beside/done! b)))))
