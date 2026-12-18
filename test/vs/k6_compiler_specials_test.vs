(ns k6-compiler-specials-test
  "K6: clojure.lang.Compiler/specials is the map of Clojure's special form symbols. MEASURED before (2026-12-17,
   usermanager run 26): the name had no class file, fell to a fn value at run time, and clojure.tools.macro's
   (into #{} (keys clojure.lang.Compiler/specials)) threw \"Don't know how to create ISeq from: clojure.lang.AFunction\"."
  (:require [clojure.test :refer [deftest is]]))

(deftest specials-is-a-map-of-the-special-forms
  (is (map? clojure.lang.Compiler/specials))
  (let [ks (into #{} (keys clojure.lang.Compiler/specials))]
    (is (= 24 (count ks)))
    (is (every? ks '[def if do let* loop* recur fn* quote var throw try catch finally new set! . & letfn* case*]))
    (is (contains? ks 'clojure.core/import*))))
