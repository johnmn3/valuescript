(ns java.io.FileWriter
  "java.io.FileWriter — an OutputStreamWriter over a java.io.FileOutputStream (UP1 A6b): (file-or-name),
   (file-or-name append), (file-or-name charset), (file-or-name charset append). The file is created (or truncated,
   unless appending) at construction; one that cannot be is java.io.FileNotFoundException then." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.OutputStreamWriter :as osw]
            [java.io.FileOutputStream]))

(defn- make [f c append]
  (i/new-object "java.io.FileWriter"
                {:st (atom (osw/-state (i/construct "java.io.FileOutputStream" f append) c))}))

(i/register-class! "java.io.FileWriter"
  {:super "java.io.OutputStreamWriter" :interfaces []
   :ctor (fn ([f] (make f nil false))
             ([f x] (if (boolean? x) (make f nil x) (make f x false)))
             ([f c append] (make f c append)))})
