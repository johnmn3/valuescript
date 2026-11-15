(ns clojure.lang.ExceptionInfo
  "clojure.lang.ExceptionInfo — ex-info's class (UP1 A6a; contract test/up1-conformance/A6-CONTRACT.md):
   ex-info's value {:vs-type \"clojure.lang.ExceptionInfo\" :message m :data d} reads as an ExceptionInfo (vs.interop/class-name-of), a
   RuntimeException, so the Throwable methods reach it through its superclass chain; this file adds
   getData and ExceptionInfo's own toString (\"clojure.lang.ExceptionInfo: <message> <data>\")." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.lang.Throwable]))

(i/register-class! "clojure.lang.ExceptionInfo"
  {:super "java.lang.RuntimeException"
   :interfaces ["clojure.lang.IExceptionInfo"]
   :ctor (fn ([msg data] (ex-info msg data)) ([msg data cause] (ex-info msg data cause)))
   :methods {"getData"  (fn [this] (get this :data))
             "toString" (fn [this] (str "clojure.lang.ExceptionInfo: " (get this :message) " " (pr-str (get this :data))))}})
