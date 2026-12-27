(ns class-value-test
  "A class value is a java.lang.Class: (class? (resolve 'Byte)) and (class? String) are true on the default core, as on
   the JVM. K6: MEASURED before (dev image 49864fb6c9476cf4-8dd38aabba40ba66, scratchpad rec39): both false — the VS
   host's host-instance? answered for a program's own types only — and usermanager's `vs run` stopped at
   clojure.java.data's defnumbers, `Assert failed: (class? box-cls)`."
  (:require [clojure.test :refer [deftest is]]))

(deftest class-values-are-classes
  (is (true? (class? String)))
  (is (true? (class? (resolve 'Byte))))
  (is (true? (instance? Class (resolve 'Long))))
  (is (false? (class? "String")))
  (is (false? (class? {:name "java.lang.Byte"}))))
