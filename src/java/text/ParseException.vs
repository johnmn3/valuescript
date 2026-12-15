(ns java.text.ParseException
  "java.text.ParseException — thrown by java.text.SimpleDateFormat/parse (UP1 A6c; A6-CONTRACT.md §4): a checked
   Exception whose getErrorOffset is the position the parse failed at." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.text.ParseException"
  {:super "java.lang.Exception"
   :interfaces []
   :ctor (fn [s offset] (assoc (i/throwable "java.text.ParseException" s nil) :errorOffset offset))
   :methods {"getErrorOffset" (fn [this] (get this :errorOffset))}})
