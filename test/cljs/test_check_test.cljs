(ns test-check-test
    "CLJSJ: test.check 1.1.3 (vendored unmodified under vs/vendor/cljs/test.check) — its splittable random number
   generator over goog.math.Long (vs/src/goog/math/Long.vs; the expected words are Java's SplittableRandom's, computed
   independently), generators, and quick-check with shrinking, through the function API (for-all* — for-all is a
   macro)."
    (:require [clojure.test :refer [deftest is]]
              [clojure.test.check :as tc]
              [clojure.test.check.generators :as gen]
              [clojure.test.check.properties :as prop]
              [clojure.test.check.random :as random]
              [goog.math.Long :as long]))

(defn words [l] [(.getHighBits l) (.getLowBits l)])

;; clj-kondo/ignore reason: the test's name is its label in the suite's reports;
;; cljs.core/longs (the shadowed referred var) is never called in this namespace.
#_{:clj-kondo/ignore [:redefined-var]}
(deftest longs
         (is (= [-1084733587 484763065] (words (long/fromString "bf58476d1ce4e5b9" 16))))
         (is (= [1121248276 1825122771] (words (.multiply (long/fromString "bf58476d1ce4e5b9" 16)
                                                          (long/fromString "94d049bb133111eb" 16)))))
         (is (= "-1" (str (long/fromNumber -1))))
         (is (= "12345678901234" (str (long/fromString "12345678901234" 10))))
         (is (= [0 -2147483648] [(.getHighBits (.shiftRightUnsigned (long/fromBits 0 -1) 32)) (.getHighBits (long/fromBits 0 -2147483648))])))

(deftest splittable-random
  ;; Java: new SplittableRandom(seed).nextLong() — mix64(seed + golden gamma)
         (is (= [-1109970394 803958421] (words (random/rand-long (random/make-random 42)))))
         (is (= [-501176263 2065550767] (words (random/rand-long (random/make-random 0)))))
         (is (= 0.7415648787718233 (random/rand-double (random/make-random 42))))
         (let [[a b] (random/split (random/make-random 42))]
              (is (not= (words (random/rand-long a)) (words (random/rand-long b))))))

(deftest generators
         (is (= 20 (count (gen/sample gen/small-integer 20))))
         (is (every? integer? (gen/sample gen/small-integer 20)))
         (is (every? boolean? (gen/sample gen/boolean 10)))
         (is (every? vector? (gen/sample (gen/vector gen/nat) 10))))

(deftest quick-check
         (let [r (tc/quick-check 50 (prop/for-all* [gen/small-integer gen/small-integer] (fn [a b] (= (+ a b) (+ b a))))
                                 :seed 42)]
              (is (true? (:pass? r)))
              (is (= 50 (:num-tests r))))
         (let [r (tc/quick-check 100 (prop/for-all* [(gen/vector gen/small-integer)] (fn [v] (< (count v) 5))) :seed 7)]
              (is (false? (:pass? r)))
              (is (= [[0 0 0 0 0]] (-> r :shrunk :smallest)))))
