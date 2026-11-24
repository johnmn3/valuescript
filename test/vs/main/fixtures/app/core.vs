;; a fixture of test/vs/main_test.vs (vs.main.compose): an ns form in every require shape
(ns app.core
  "A docstring naming (:require [not.a.lib]) requires nothing."
  (:require [app.util :as u]
            [clojure.string :as str]
            #?(:cljs [app.web :as w] :clj [app.jvm :as j])
            (app.pre [one :as one] two)
            [app.dual])
  (:use [app.legacy]))

(require 'app.extra)
; (require 'app.commented)
(defn f [] (str "(require 'app.instring)" \;))
