;; vs-test-host: jvm
(ns bad-line-test
  "test_host_marker_test.vs's: a file whose `vs-test-host` line says what the runner does not know is a failure, not compiled."
  (:require [clojure.test :refer [deftest is]]))

(deftest never-run (is true))
