(ns clojure.lang.Compiler
  "clojure.lang.Compiler — the one static field Clojure libraries read by name: specials, the map whose keys are the
   special form symbols (clojure.tools.macro's special-forms is (into #{} (keys clojure.lang.Compiler/specials))).
   MEASURED before (2026-12-17, usermanager on cohost.core, run 26): no class file named the field, the name fell to a
   fn value at run time and form 1080 threw \"Don't know how to create ISeq from: clojure.lang.AFunction\"."
  {:vs/lang true}
  (:require [vs.interop :as i]))

;; the keys are Clojure 1.12's Compiler.specials, & included; a value is true where the JVM's is the form's parser
(def specials
  (zipmap '[def loop* recur if case* let* letfn* do fn* quote var clojure.core/import* . set! deftype* reify* try
            throw monitor-enter monitor-exit catch finally new &]
          (repeat true)))

(i/register-class! "clojure.lang.Compiler" {:super "java.lang.Object" :interfaces []})
