(ns js-error-class-test
    "JavaScript's error classes as values: `(instance? js/ReferenceError e)` asks whether e is one, and every one of them is an
   instance of js/Error. src/js/Error.vs holds them; dom_no_page_test.cljs is the program that names one alone."
    (:require [clojure.test :refer [deftest is]]))

(defn a-missing-global [] (.-title js/noSuchGlobal))

(deftest an-error-is-an-instance-of-its-class
         (let [e (try (a-missing-global) (catch :default e e))]
              (is (= "ReferenceError" (.-name e)))
              (is (instance? js/ReferenceError e))
              (is (instance? js/Error e))
              (is (not (instance? js/TypeError e)))))
