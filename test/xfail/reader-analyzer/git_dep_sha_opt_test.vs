;; gaps: RAM-06 · constraints: C21
(ns git-dep-sha-opt-test
  "RAM-06, C21 — the `:sha` option spelling of a git coordinate resolves through the same fetch step as C19.

   VSv1 contract: `analyzer_scope.js:174-258@1b37d45e` (`parseRequire`: `:sha` / `:tag` / `:branch` options -> `addGitDep`),
   `loader.js:287-320` (`parseGitCoord`). Same bare-repository fixture as git_dep_require_test.vs."
  (:require [clojure.test :refer [deftest is]]
            [my.git.lib :as gl :sha "ee57df53108fb190eedd054f8e0b7fbf143a8f05" :git/repo "./ra/fixture/gitlib.git"]))

(deftest sha-option-spelling-is-fetched-and-composed
  (is (= :from-git (gl/f))))
