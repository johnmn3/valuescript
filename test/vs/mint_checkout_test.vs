(ns mint-checkout-test
  "A build tool reads the checkout it was started for (vs.toolchain.mintplan/checkout-of, toolchain/vs-build.vs mint), not a
   directory named vs that happens to lie beside it: a mint started from one worktree took the sources of the next one."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.mintplan :as mp]))

(defn- on "the paths there are" [& paths] (fn [p] (contains? (set paths) p)))

(deftest the-tree-itself
  (testing "a checkout with another one named vs beside it"
    (is (= "/w/vs-seal" (mp/checkout-of "/w/vs-seal" (on "/w/vs-seal/src/vs/core.vs" "/w/vs/src/vs/core.vs" "/w/vs/toolchain/records.py")))))
  (testing "a checkout alone, and one named vs"
    (is (= "/w/tree" (mp/checkout-of "/w/tree" (on "/w/tree/src/vs/core.vs"))))
    (is (= "/w/vs" (mp/checkout-of "/w/vs" (on "/w/vs/src/vs/core.vs"))))))

(deftest nested-in-a-repository
  (testing "a directory that is no checkout: the one named vs beside it"
    (is (= "/r/vs" (mp/checkout-of "/r/other" (on "/r/vs/src/vs/core.vs"))))
    (is (= "/vs" (mp/checkout-of "/other" (on "/vs/src/vs/core.vs"))))))
