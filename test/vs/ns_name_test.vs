(ns ns-name-test
  "vs.main.read/form-ns-name: the namespace a file's ns form names"
  (:require [clojure.test :refer [deftest is run-tests]]
            [vs.main.read :as rd]))

(deftest plain
  (is (= "a.b" (rd/form-ns-name "(ns a.b)")))
  (is (= "a.b" (rd/form-ns-name "  (ns\n  a.b\n  (:require [c.d]))")))
  (is (nil? (rd/form-ns-name nil)))
  (is (nil? (rd/form-ns-name "(ns )"))))

(deftest metadata-before-the-name
  (is (= "a.b" (rd/form-ns-name "(ns ^:no-doc a.b (:require [c.d]))")))
  (is (= "a.b" (rd/form-ns-name "(ns ^{:author \"A B\"\n      :doc \"Says (this) and } that.\"}\n  a.b\n  (:require [c.d]))")))
  (is (= "a.b" (rd/form-ns-name "(ns ^:x ^{:doc \"d\"} a.b)"))))

(deftest a-comment-or-a-doc-string-beside-it
  (is (= "a.b" (rd/form-ns-name "(ns ; what it is\n  a.b)")))
  (is (= "a.b" (rd/form-ns-name "(ns a.b\"doc\")"))))

(run-tests)
