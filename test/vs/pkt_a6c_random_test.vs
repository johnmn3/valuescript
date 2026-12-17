(ns pkt-a6c-random-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.util.Random :as R]))

;; UP1 A6c — java.util.Random, the JDK's 48-bit LCG bit for bit. The five `interop / java.util.Random seeded LCG`
;; corpus rows (c5701–c5705) verbatim through vs.interop ((java.util.Random. 42) is (i/construct "java.util.Random" 42),
;; (.nextInt r) is (i/invoke r "nextInt")), and the JDK's known values for other seeds and nextGaussian.

(defn inv
  "(.m o args…) through vs.interop with fixed arities (never (apply i/invoke …): A6d measured a variadic arity
   mis-dispatched when called as a value)"
  ([o m] (i/invoke o m))
  ([o m a] (i/invoke o m a))
  ([o m a b] (i/invoke o m a b))
  ([o m a b c] (i/invoke o m a b c))
  ([o m a b c d] (i/invoke o m a b c d)))
(defn rnd [seed] (i/construct "java.util.Random" seed))

(deftest corpus-rows
  (is (= [-1170105035 234785527] (let [r (rnd 42)] [(inv r "nextInt") (inv r "nextInt")])))
  (is (= 30 (inv (rnd 42) "nextInt" 100)))
  (is (= -5025562857975149833 (inv (rnd 42) "nextLong")))
  (is (= 0.7275636800328681 (inv (rnd 42) "nextDouble")))
  (is (= true (inv (rnd 42) "nextBoolean"))))

(deftest other-seeds
  (is (= -1155484576 (inv (rnd 0) "nextInt")))
  (is (= 1155099827 (inv (rnd -1) "nextInt")))
  (testing "setSeed restarts the sequence"
    (let [r (rnd 7)]
      (inv r "nextInt")
      (inv r "setSeed" 42)
      (is (= -1170105035 (inv r "nextInt")))))
  (testing "bounds"
    (is (= "bound must be positive" (try (inv (rnd 1) "nextInt" 0) (catch :default e (ex-message e)))))
    (is (= true (let [v (inv (rnd 3) "nextInt" 5 10)] (and (>= v 5) (< v 10)))))))

(deftest gaussian
  (testing "the polar method over StrictMath sqrt / log: the JDK's values for seed 42"
    (is (= [1.1419053154730547 0.9194079489827879] (let [r (rnd 42)] [(inv r "nextGaussian") (inv r "nextGaussian")]))))
  (testing "the StrictMath helpers"
    (is (= [-0.6931471805599453 -2.3025850929940455 -0.2876820724517809 -23.025850929940457 0.0]
           [(R/-log 0.5) (R/-log 0.1) (R/-log 0.75) (R/-log 1e-10) (R/-log 1.0)]))
    (is (= [1.4142135623730951 2.0 0.31622776601683794 1e150]
           [(R/-sqrt 2.0) (R/-sqrt 4.0) (R/-sqrt 0.1) (R/-sqrt 1e300)]))))
