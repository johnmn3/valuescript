(ns vfuture-resolve-test
  "The VFuture resolve/deref round trip.
   The regression it guards, measured before the fix: an EMPTY kernel atom derefs to the kernel's
   -1 'no block' sentinel, which -kd-back adapted into a BlockAddr-shaped
   {entry obj, offset -65537}; -rh-vf-resolve-at's atomCAS then threw
   'a BlockAddr that is not a kernel-native block reached the kernel arm'
   inside its guard-call-js and set the status word to RESOLVED
   anyway — so every future delivered nil, silently."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest future-delivers-its-value
  (testing "a future's value survives the slab round trip"
    (is (= 42 @@(future (+ 40 2))))))

(deftest future-delivers-a-string
  (testing "a non-numeric value too"
    (is (= "hi" @@(future (str "h" "i"))))))

(deftest nested-future-does-not-deadlock
  (testing "the microtask dispatch keeps a nested future from deadlocking"
    (is (= 99 @@(future @@(future 99))))))

(deftest future-closes-over-its-lexical-scope
  (testing "the thunk is a closure, not a shipped body"
    (let [x 10]
      (is (= 20 @@(future (* x 2)))))))
