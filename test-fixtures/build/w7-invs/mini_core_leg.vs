(ns mini-core-leg
  "W7 compiled-leg entry: the miniature's mini.core (test-fixtures/build/mini/src/mini/core.cljc, unchanged), compiled
   by bin/vs compile with VS_LIB_ROOTS=test-fixtures/build/mini/src. Its one effect: print what mini.core answers."
  (:require [mini.core :as core]))

(println (core/stamp))
