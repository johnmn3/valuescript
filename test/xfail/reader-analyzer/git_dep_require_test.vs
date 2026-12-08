;; gaps: RAM-06 · constraints: C19 C21
(ns git-dep-require-test
  "RAM-06, C19 + C21 — a git coordinate is fetched and composed.

   VSv1 contract: `loader.js:287-470@1b37d45e` (`parseGitCoord`, `gitSourceUrls`, `fetchGitSource` into the global cache
   under `valuescriptHome`) and `analyzer_scope.js:174-258` (`parseRequire` -> `addGitDep`); `require_system_test.js`
   'Git Dep Resolution'. The ns-form coordinate `^{:git/repo … :git/sha …}` is documented as shipped.

   The fixture `ra/fixture/gitlib.git` is a bare repository beside this file (one commit, `my/git/lib.vs`,
   sha ee57df53108fb190eedd054f8e0b7fbf143a8f05); the relative :git/repo is read against this file's directory. The launcher
   (scripts/vs-wasm-leg git_prefetch) clones it into the git-library cache (VS_HOME, default ~/.valuescript, under gitlibs/) and adds
   its source root. The `:sha` option spelling is
   git_dep_sha_opt_test.vs (C21)."
  (:require [clojure.test :refer [deftest is]]
            [^{:git/repo "./ra/fixture/gitlib.git" :git/sha "ee57df53108fb190eedd054f8e0b7fbf143a8f05"} my.git.lib :as gl]))

(deftest git-coordinate-require-is-fetched-and-composed
  (is (= :from-git (gl/f))))
