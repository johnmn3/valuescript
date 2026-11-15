(ns page-tier-atom-test
  "R15 (model migration, Act 6 lane claude/mm-a6-r15) — the page tier (program_runtime.vs
   PR_PAGE_TIER_OFF, cell 156) is a program atom's value and an install is the atom's counted
   write: rt-page-tier! answers the fn it replaced, nil removes, and two workers installing
   concurrently never answer a fn nobody installed. The serve path (pm_serve_g) reads the same
   atom through tier_now. Run on the mesh: vs mesh vs/test/vs/page_tier_atom_test.vs --workers 2"
  (:require [clojure.test :refer [deftest testing is]]
            [vs.thread :refer [thread-future thread-join]]))

(deftest r15-tier-installs-answer-the-replaced
  (testing "install / replace / remove answers track the atom's value"
    (let [f1 (fn [p] :one)
          f2 (fn [p] :two)
          f3 (fn [p] :three)]
      (is (nil? (vs.core/rt-page-tier! f1)))        ;; nothing installed before
      (is (identical? f1 (vs.core/rt-page-tier! f2)))
      (is (identical? f2 (vs.core/rt-page-tier! f3)))
      (is (identical? f3 (vs.core/rt-page-tier! nil)))   ;; nil removes
      (is (nil? (vs.core/rt-page-tier! nil)))            ;; already removed
      (vs.core/rt-page-tier! nil))))

(deftest r15-two-workers-installing
  (testing "2 workers install their own tiers in a loop; every answer is an installed fn"
    (let [fa (fn [p] :a)
          fb (fn [p] :b)
          race (fn [mine other]
                 (loop [i 0 answers []]
                   (if (< i 100)
                     (recur (inc i) (conj answers (vs.core/rt-page-tier! mine)))
                     answers)))
          f1 (thread-future (fn [] (race fa fb)))
          f2 (thread-future (fn [] (race fb fa)))
          a1 (thread-join f1)
          a2 (thread-join f2)
          all (concat a1 a2)]
      ;; no answer is a fn nobody installed, and none is lost to a torn read
      ;; (whether the two loops interleave is the scheduler's business, not the atom's)
      (is (every? (fn [x] (or (nil? x) (identical? x fa) (identical? x fb))) all))
      ;; the last install standing is one of the two, and removing answers it
      (let [last (vs.core/rt-page-tier! nil)]
        (is (or (identical? last fa) (identical? last fb)))))))
