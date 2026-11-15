(ns injest-path-test
  "Port of injest/path_test.cljc — path threading + transducer composition."
  (:require [clojure.test :refer [deftest is testing]]))

;; ===================================================================
;; Path navigation: integer, string, keyword, nil, boolean
;; ===================================================================

(deftest lookup-by-integer-key-in-map
  (testing "Get value from map by integer key"
    (is (= :b (+> {0 :a 2 :b} 2)))
    (is (= :b (+>> {0 :a 2 :b} 2)))
    (is (= :b (x> {0 :a 2 :b} 2)))
    (is (= :b (x>> {0 :a 2 :b} 2)))
    (is (= :b (=> {0 :a 2 :b} 2)))
    (is (= :b (=>> {0 :a 2 :b} 2)))))

(deftest index-into-vector
  (testing "Get value of index in vector"
    (is (= 5 (+> [0 2 5] 2)))
    (is (= 5 (+>> [0 2 5] 2)))
    (is (= 5 (x> [0 2 5] 2)))
    (is (= 5 (x>> [0 2 5] 2)))
    (is (= 5 (=> [0 2 5] 2)))
    (is (= 5 (=>> [0 2 5] 2)))))

(deftest lookup-by-keyword
  (testing "Get value by keyword key"
    (is (= 5 (+> {0 :a :k 5} :k)))
    (is (= 5 (+>> {0 :a :k 5} :k)))
    (is (= 5 (x> {0 :a :k 5} :k)))
    (is (= 5 (x>> {0 :a :k 5} :k)))
    (is (= 5 (=> {0 :a :k 5} :k)))
    (is (= 5 (=>> {0 :a :k 5} :k)))))

(deftest lookup-by-string
  (testing "Get value by string key"
    (is (= 5 (+> {0 :a "s" 5} "s")))
    (is (= 5 (+>> {0 :a "s" 5} "s")))
    (is (= 5 (x> {0 :a "s" 5} "s")))
    (is (= 5 (x>> {0 :a "s" 5} "s")))))

(deftest lambda-wrapping
  (testing "Lambdas called with threaded value"
    (is (= 8 (+> 1 (fn [x] (- 10 (+ x 1))))))
    (is (= 8 (+>> 1 (fn [x] (- 10 (+ x 1))))))
    (is (= 8 (x> 1 (fn [x] (- 10 (+ x 1))))))
    (is (= 8 (x>> 1 (fn [x] (- 10 (+ x 1))))))))

;; ===================================================================
;; Thread-first semantics
;; ===================================================================

(deftest thread-first-with-multi-arg
  (testing "+> threads as first arg"
    (is (= {:a 1 :b 2} (+> {:a 1} (assoc :b 2))))
    (is (= {:a 1 :b 2 :c 3} (+> {:a 1} (assoc :b 2) (assoc :c 3))))))

(deftest thread-first-conj
  (testing "+> with conj threads as first arg"
    (is (= [1 2 3] (+> [1 2] (conj 3))))))

;; ===================================================================
;; Thread-last semantics
;; ===================================================================

(deftest thread-last-conj
  (testing "+>> threads as last arg"
    (is (= [1 2 3 99] (+>> 99 (conj [1 2 3]))))))

(deftest thread-last-str
  (testing "+>> with str"
    (is (= "hello world" (+>> " world" (str "hello"))))))

;; ===================================================================
;; Transducer composition: x>> pipeline
;; ===================================================================

(deftest xf-thread-last-map
  (testing "x>> composes map transducer"
    (is (= [2 3 4] (vec (x>> [1 2 3] (map inc)))))))

(deftest xf-thread-last-map-and-filter
  (testing "x>> composes map and filter"
    (is (= [2 4] (vec (x>> [1 2 3 4] (map inc) (filter even?)))))))

(deftest xf-thread-last-with-apply
  (testing "x>> with transducers then apply"
    (is (= 9 (x>> [1 2 3] (map inc) (apply +))))))

(deftest xf-non-transducer-then-transducers
  (testing "x>> with non-transducer then transducers"
    (is (= [1 2 3 4 5]
           (vec (x>> 5 (range) (map inc)))))))

(deftest xf-thread-first-map
  (testing "x> composes map transducer"
    (is (= [2 3 4] (vec (x> [1 2 3] (map inc)))))))

(deftest xf-thread-first-map-and-filter
  (testing "x> composes map and filter"
    (is (= [2 4] (vec (x> [1 2 3 4] (map inc) (filter even?)))))))

;; ===================================================================
;; Parallel transducers: =>> pipeline
;; ===================================================================

(deftest par-thread-last-map
  (testing "=>> with map"
    (is (= [2 3 4 5 6] (vec (=>> [1 2 3 4 5] (map inc)))))))

(deftest par-thread-last-filter
  (testing "=>> with filter"
    (is (= [2 4 6 8 10] (vec (=>> (range 1 11) (filter even?)))))))

(deftest par-thread-last-map-filter
  (testing "=>> with map and filter"
    (is (= [3 5 7 9] (vec (=>> (range 1 10) (map inc) (filter odd?)))))))

(deftest par-thread-last-apply
  (testing "=>> with apply"
    (is (= 15 (=>> [1 2 3 4 5] (map identity) (apply +))))))

(deftest par-thread-first-map
  (testing "=> with map"
    (is (= [2 3 4] (vec (=> [1 2 3] (map inc)))))))

(deftest par-thread-first-filter
  (testing "=> with filter"
    (is (= [1 3 5] (vec (=> [1 2 3 4 5] (filter odd?)))))))

;; ===================================================================
;; JSON-like data navigation
;; ===================================================================

(deftest json-navigation
  (testing "navigating JSON-like nested data"
    (let [api-response {:status 200
                        :body {:users [{:name "Alice" :age 30}
                                       {:name "Bob" :age 25}
                                       {:name "Carol" :age 35}]}}]
      (is (= "Bob" (+> api-response :body :users 1 :name)))
      (is (= 35 (+> api-response :body :users 2 :age))))))

(deftest config-navigation
  (testing "navigating config-like nested data"
    (let [config {:db {:host "localhost"
                       :port 5432
                       :pools {"main" {:size 10}
                               "read" {:size 20}}}}]
      (is (= 5432 (+> config :db :port)))
      (is (= 10 (+> config :db :pools "main" :size)))
      (is (= 20 (+>> config :db :pools "read" :size))))))

;; ===================================================================
;; Equivalence
;; ===================================================================

(deftest all-macros-equivalent-simple
  (let [data {:a [10 20 30]}]
    (testing "all macros same result on simple path"
      (is (= 20 (+>  data :a 1)))
      (is (= 20 (+>> data :a 1)))
      (is (= 20 (x>  data :a 1)))
      (is (= 20 (x>> data :a 1)))
      (is (= 20 (=>  data :a 1)))
      (is (= 20 (=>> data :a 1))))))

(deftest xf-and-par-equivalent
  (testing "x>> and =>> produce same result"
    (is (= (x>> (range 50) (map inc) (filter odd?) (apply +))
           (=>> (range 50) (map inc) (filter odd?) (apply +))))))

;; ── Print results ─────────────────────────────────────────────────

(let [r (deref *test-results*)]
  (println (str "\ninjest-path-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
