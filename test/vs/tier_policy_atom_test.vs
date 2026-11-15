(ns tier-policy-atom-test
  "R16 (model migration, Act 6 lane claude/mm-a6-r16) — the working-set policy
   (program_runtime.vs PR_TIER_POLICY_OFF, cell 164) is a program atom's value and an install
   is the atom's counted write: rt-tier-policy! answers the fn it replaced, nil removes, and
   two workers installing concurrently never answer a fn nobody installed. The tick path
   (pm_tick) reads the same atom through policy_now. Run on the mesh:
   vs mesh vs/test/vs/tier_policy_atom_test.vs --workers 2"
  (:require [clojure.test :refer [deftest testing is]]
            [vs.thread :refer [thread-future thread-join]]))

(deftest r16-policy-installs-answer-the-replaced
  (testing "install / replace / remove answers track the atom's value"
    (let [f1 (fn [] :one)
          f2 (fn [] :two)
          f3 (fn [] :three)]
      (is (nil? (vs.core/rt-tier-policy! f1)))        ;; nothing installed before
      (is (identical? f1 (vs.core/rt-tier-policy! f2)))
      (is (identical? f2 (vs.core/rt-tier-policy! f3)))
      (is (identical? f3 (vs.core/rt-tier-policy! nil)))   ;; nil removes
      (is (nil? (vs.core/rt-tier-policy! nil)))            ;; already removed
      (vs.core/rt-tier-policy! nil))))

(deftest r16-two-workers-installing
  (testing "2 workers install their own policies in a loop; every answer is an installed fn"
    (let [fa (fn [] :a)
          fb (fn [] :b)
          race (fn [mine]
                 (loop [i 0 answers []]
                   (if (< i 100)
                     (recur (inc i) (conj answers (vs.core/rt-tier-policy! mine)))
                     answers)))
          f1 (thread-future (fn [] (race fa)))
          f2 (thread-future (fn [] (race fb)))
          all (concat (thread-join f1) (thread-join f2))]
      ;; no answer is a fn nobody installed, and none is lost to a torn read
      ;; (whether the two loops interleave is the scheduler's business, not the atom's)
      (is (every? (fn [x] (or (nil? x) (identical? x fa) (identical? x fb))) all))
      ;; the last install standing is one of the two, and removing answers it
      (let [last (vs.core/rt-tier-policy! nil)]
        (is (or (identical? last fa) (identical? last fb)))))))
