(ns java.io.FileReader
  "java.io.FileReader — an InputStreamReader over a java.io.FileInputStream (UP1 A6b): (file-or-name) in UTF-8,
   (file-or-name charset). A file that cannot be opened is java.io.FileNotFoundException at construction." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.InputStreamReader :as isr]
            [java.io.FileInputStream]))

(i/register-class! "java.io.FileReader"
  {:super "java.io.InputStreamReader" :interfaces []
   :ctor (fn ([f] (i/new-object "java.io.FileReader"
                                {:st (atom (isr/-state (i/construct "java.io.FileInputStream" f) nil))}))
             ([f c] (i/new-object "java.io.FileReader"
                                  {:st (atom (isr/-state (i/construct "java.io.FileInputStream" f) c))})))})
