(ns no-line-test
  "test_host_marker_test.vs's: a file that starts a program and does not ask for a host is walled."
  (:require [clojure.test :refer [deftest is]]
            [vs.host :as h]))

(deftest starts-a-program (is (= 0 (:exit (h/proc-run ["true"])))))
