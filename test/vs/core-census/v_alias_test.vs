;; gaps: CC-MISC-05 · constraints: C15
;;
;; C15: the v/ rewrite (analyzer.vs vs-analyze-symbol, `(= sNs "v")`, the v/*-array names) does not pre-empt a user's
;; own `v` alias: `v/<name>` with `(:require [<ns> :as v])` is that namespace's var, as Clojure resolves an alias
;; (audit CC-MISC-05 note: the rewrite precedes alias resolution). The fixture namespace v-alias-lib
;; (v_alias_lib.vs beside this file, found through the test file's own directory) defines its own int-array.
;;
;; RED on the committed builder: `(v/int-array 3)` is rewritten to vs.core/vs-v-int-array, an int array.
(ns v-alias-test
  (:require [clojure.test :refer [deftest testing is]]
            [v-alias-lib :as v]))

(deftest user-v-alias-wins
  (is (= [:lib 3] (v/int-array 3)) "the alias's own int-array")
  (is (= :lib-upper (v/upper-case "a"))))

(deftest clojure-string-as-v
  (is (= "A" (clojure.string/upper-case "a"))))
