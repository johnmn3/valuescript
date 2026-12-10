(ns k6-cohost-refer-macro-test
  (:require [clojure.test :refer [deftest is]]
            [cohost.core :refer [sorted-map-by sorted-map atom count deref class?]]))

;; cohost.core's fns called by a macro's helper while the macro expands, in a namespace referring them from cohost.core.
;; sorted-map-by / sorted-set-by carry a one-argument arity (vendor/cohost-core core.vs) so each has a plain
;; cohost.core/<name> record: THE SESSION's lazy install pulls in a pending definition a request names, and a
;; single-arity [x & rest] def had only its private raw row, which it never matched (boot.vs ses_nmatch). MEASURED before
;; (probe smb, THE SESSION with eve's bundle installed): (sorted-map-by >) from a macro's helper threw
;; `E … cohost.core/sorted-map-by` while sorted-map, atom, apply and assoc answered; usermanager's compojure routes reach
;; instaparse's (sorted-map-by >) that way.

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

;; cohost.core's class? of a VS class value: the host's java.lang.Class (vendor/cohost hosts/vs.vs :host-class), as
;; clojure.java.data's defnumbers asserts of `(resolve box)` while it expands. MEASURED before (usermanager, THE
;; SESSION on the cohost default core, form 2605): `Assert failed: (class? box-cls)`.
(defmacro resolved-class? [box] (class? (resolve box)))

(deftest cohost-class?-of-a-host-class
  (is (true? (resolved-class? Byte)))
  (is (true? (class? Long)))
  (is (true? (class? (resolve 'Integer))))
  (is (false? (class? {:vs-type "nope"})))
  (is (false? (class? 'java.lang.Long-not-a-class-value))))
