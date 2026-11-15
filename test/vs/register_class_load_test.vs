;; gaps: none · constraints: L17/C5
;; A library that registers a class while it LOADS — a full info map: a builtin :super, :interfaces, fn-valued
;; :ctor / :methods — loads clean, and a value of the registered class dispatches its methods: the launcher
;; composes the Java layer the libraries' spellings name (vs.interop and the class files) in FRONT of the
;; libraries, and in the layer's own order, vs.interop before the class files (scripts/vs-wasm-leg,
;; compose_argv). MEASURED before (shipped builder on fea3a7a82): the library's :super string named
;; java.lang.Object, its class file was composed in front of vs.interop.vs, and the class file's own top-level
;; register-class! ran before vs.interop's defs were stored — RUN-TRIP form 5, ClassCastException
;; "#object[fn]" (open-defects register #63).
(ns register-class-load-test
  (:require [clojure.test :refer [deftest is]]
            [vs.interop :as i]
            [register-class-load-lib :as lib]))

(deftest registration-at-load
  (is (= true lib/registered))
  (is (= "com.example.Widget" (:name (i/class-for "com.example.Widget"))))
  (is (= "java.lang.Object" (:super (i/class-info "com.example.Widget")))))

(deftest registered-class-dispatches
  (let [w (i/construct "com.example.Widget")]
    (is (= "com.example.Widget" (:vs-type w)))
    (is (= "widget-7" (i/invoke w "greet")))
    (is (= 42 (i/invoke w "bump" 35))))
  (is (= "widget-3" (i/invoke {:vs-type "com.example.Widget" :n 3} "greet"))))
