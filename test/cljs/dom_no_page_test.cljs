(ns dom-no-page-test
    "A ClojureScript program that spells js/document and requires no library for it: the prelude brings vs.dom, and eve.dom
   behind it, which the compile serves from eve's records (vs.main.build served-stream-reached?). With no page the read
   is JavaScript's ReferenceError (vs.dom's docstring). MEASURED before (2026-12-24, dom_test.cljs, which required nothing
   for it): the compile was refused, `X 2 0 2881 macroexpand: the macro eve.host/defcore is not loaded`."
    (:require [clojure.test :refer [deftest is]]))

(defn title [] (.-title js/document))

(deftest no-page-is-a-reference-error
         (let [e (try (title) (catch :default e e))]
              (is (instance? js/ReferenceError e))
              (is (= "document is not defined" (.-message e)))))
