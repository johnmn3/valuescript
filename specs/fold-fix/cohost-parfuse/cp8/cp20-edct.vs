;; clojure.test + vs.eve-disk + one trivial deftest: does eve_disk_test's load-time throw need anything more?
(ns edct (:require [clojure.test :refer [deftest is testing]] [vs.eve-disk :as ed]))
(deftest trivial (is (= [238 219 3 5 0 0 0] (ed/eve-bytes 5))))
(println "EDCT loaded")
