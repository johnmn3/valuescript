;; nth of a transient already made persistent is refused, as on the JVM; main 958fa00a9e2 answers an element
(ns transient-nth-spent-test (:require [clojure.test :refer [deftest is testing]]))
(defn thrown [f] (try (f) (catch IllegalAccessError e [:spent (ex-message e)])))
(deftest a-spent-transient-is-refused
  (doseq [n [1 2 33 1100]]
    (let [t (transient (vec (range n)))]
      (persistent! t)
      (is (= [:spent "Transient used after persistent! call"] (thrown #(nth t 0)))))))
(deftest at-an-index-past-the-end-too
  (let [t (transient [1 2])] (persistent! t)
    (is (= [:spent "Transient used after persistent! call"] (thrown #(nth t 9))))
    (is (= [:spent "Transient used after persistent! call"] (thrown #(nth t -1))))))
(println "TEST-END transient-nth-spent-test")
