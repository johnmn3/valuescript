(ns k6-cohost-refer-macro-test
  (:require [clojure.test :refer [deftest is]]
            [cohost.core :refer [sorted-map-by sorted-map atom count deref]]))

;; A core var referred from cohost.core reads as the core's bare name (analyzer.vs cohost-core-unrefer), so a macro's
;; helper calling it while the macro expands reaches the core's fn. MEASURED before (probe smb, THE SESSION): (atom 7),
;; (sorted-map 1 :a) and (sorted-map-by >) each threw `E … cohost.core/<name>` from a macro's helper in a namespace
;; referring cohost.core; usermanager's compojure routes reach instaparse's (sorted-map-by >) that way.

(defn helper-sorted [] (count (sorted-map-by > 1 :a 2 :b 3 :c)))
(defmacro expand-sorted [] (helper-sorted))

(defn helper-atom [] @(atom 7))
(defmacro expand-atom [] (helper-atom))

(defn helper-empty [] (count (sorted-map-by >)))
(defmacro expand-empty [] (helper-empty))

(deftest referred-core-fns-called-while-a-macro-expands
  (is (= 3 (expand-sorted)))
  (is (= 7 (expand-atom)))
  (is (= 0 (expand-empty))))

(deftest referred-core-fns-at-run-time
  (is (= [3 2 1] (keys (sorted-map-by > 1 :a 2 :b 3 :c))))
  (is (= {1 :a} (sorted-map 1 :a))))

;; Class.getField: a box's static TYPE is its primitive class (java/lang/Class.vs field), as clojure.java.data's
;; defnumbers reads it while it expands. MEASURED before (usermanager, THE SESSION): `E 5 2593 … No matching method
;; getField found taking 1 args for class java.lang.Class`.
(defmacro prim-name [box] (.getName (.get (.getField (resolve box) "TYPE") (resolve box))))

(deftest a-box-type-field-is-its-primitive-class
  (is (= "byte" (prim-name Byte)))
  (is (= "long" (prim-name Long)))
  (is (= "double" (.getName (.get (.getField Double "TYPE") Double))))
  (is (= "TYPE" (.getName (.getField Integer "TYPE"))))
  (is (thrown? Exception (.getField Long "NOPE"))))
