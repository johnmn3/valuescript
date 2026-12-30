(ns edit-callers-test
  "What an edit of a file takes along (src/vs/main/plan.vs callers): the definitions whose text names a changed one. A caller may
   hold a copy of its loop's step function, and its record says nothing of it; run whole, test/hosts/run-edits/driver.vs."
  (:require [clojure.string :as str] [clojure.test :refer [deftest is]] [vs.main.plan :as plan]))

(def forms
  ["(defn step [s] (assoc s :x (+ (:x s) 0.5)))" "(defn step' [s] s)"
   "(defn run [k] (loop [i 0 s {}] (if (< i k) (recur (inc i) (step s)) s)))" "(println (run 10))" "(defn other [x] (step' x))"
   "(defrecord R [q p])" "(defn mapped [] (:p (map->R {:p 1})))" "(defn made [] (R. 1 2))" "(defn read-one [^R r] (.q r))" "(defn placed [a] (u/->R a 1))"
   "(defn div [a] (/ a 2))"])
(defn made [f] (cond (str/starts-with? f "(println") ["m/__form4"] (str/starts-with? f "(defrecord") ["m/->R" "m/map->R" "m/R--vs-shape"] :else [(str "m/" (second (str/split f #" ")))]))
(defn takes [changed] (sort (plan/callers forms made changed)))

(deftest what-an-edit-takes-along
  (is (= ["m/__form4" "m/run" "m/step"] (takes ["m/step"])) "the caller, and what names the caller")
  (is (= ["m/other" "m/step'"] (takes ["step'"])) "a quote is part of a name")
  (is (= ["m/->R" "m/R--vs-shape" "m/made" "m/map->R" "m/mapped" "m/placed" "m/read-one"] (takes ["m/map->R"])) "a type by each of its constructors and as a hint")
  (is (= ["m/div"] (takes ["m//"])) "the function named /")
  (is (= [] (takes ["m/nobody"]) (takes [])) "nothing more"))
