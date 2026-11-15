(ns l07-c3-lost-candidate-kept-test
  "L07 C3 -- a lost attempt's unpublished candidate is kept, not released: a held value a losing attempt answered is
   whole after the win and 3,000 further writes.

   RE-6 is by design: retire.vs:159-164 \"No export releases a LOST CAS's unpublished tree (the attempt's path copy
   stays allocated; rule 12: leak over UAF)\"; vs/docs/reclaim/js-parity.md:186 X1 DELIBERATELY DIFFERENT -- `(f old
   ...)` may be built from blocks held anywhere, and the caller holds what it answered. VSv1 freed it
   (core.js:4025 `_retireNewTree`); vs/docs/semantics.md:51-81 is the model that replaced that (the escape mark).
   So the constraint is soundness, not release. A census assertion that the candidate IS released would contradict
   RE-6 and is not written.
   Plan: the L07 plan C3 (gap ATOM-01)."
  (:require [clojure.test :refer [deftest testing is]]))

(defn- table [n] (zipmap (range n) (range n)))
(defn- churn! [a n] (dotimes [i n] (swap! a assoc (mod i 300) (mod i 1000))))
(defn- whole? [m n] (and (= n (count m)) (every? (fn [i] (contains? m i)) (range n))))

(deftest a-lost-attempts-candidate-is-kept-whole
  (testing "f answers the held map on its first call after a winning reset!, (inc old) on every later call"
    (let [held (table 300)
          a (atom 0)
          calls (atom 0)
          f (fn [old]
              (if (= 1 (swap! calls inc))
                (do (reset! a 999) held)
                (inc old)))
          _ (swap! a f)
          final @a
          b (atom (table 300))]
      (churn! b 3000)
      (is (= 1000 final) "the lost attempt's `held` is not installed: the retry re-applied f to 999")
      (is (whole? held 300) "the lost attempt's candidate is whole after 3,000 writes of another atom"))))
