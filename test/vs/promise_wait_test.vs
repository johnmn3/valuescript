(ns promise-wait-test
  "core.vs THE PROMISE WAIT: a timed deref of a promise waits up to its time for a deliver from any thread, then
   answers the timeout value; on the workers @p waits until one. Expected values: JVM Clojure 1.12.0 (each form below
   answers the same there); the elapsed bounds are the waits' own."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- ms-since [t0] (/ (- (System/nanoTime) t0) 1000000.0))

(deftest the-promise-wait
  (testing "an undelivered promise: the timeout value, after waiting its time"
    (let [t0 (System/nanoTime) r (deref (promise) 30 :timeout)]
      (is (= :timeout r))
      (is (>= (ms-since t0) 25))))
  (testing "a negative or zero time answers at once"
    (is (= :t (deref (promise) -5 :t)))
    (is (= :t (deref (promise) 0 :t))))
  (testing "a delivered promise answers its value, timed or not"
    (let [p (promise)] (deliver p 7) (is (= [7 7] [(deref p 30 :t) @p]))))
  (testing "a deliver from a future (another worker under `vs run`) is seen"
    (let [p (promise)]
      (future (Thread/sleep 20) (deliver p :late))
      (is (= :late (deref p 2000 :t)))))
  (testing "a promise realized? only once delivered"
    (let [p (promise)] (is (= [false true] [(realized? p) (do (deliver p 1) (realized? p))])))))
