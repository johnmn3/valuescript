;; a defn inside a top-level let, recursive, the let's local in its body (test.check generators.cljc's
;; `(core/let [log2 (Math/log 2)] (defn ^:private random-pseudofactoring …))`). Clojure 1.12.0: LT (8 4 2 1) 2
(ns lt (:require [clojure.core :as core]))
(core/let [k 2]
  (defn ^:private f [n] (if (<= n 1) [n] (cons n (f (quot n k))))))
(println "LT" (f 8) (#'lt/f 2))
