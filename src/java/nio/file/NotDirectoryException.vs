(ns java.nio.file.NotDirectoryException
  "java.nio.file.NotDirectoryException — a file that is not a directory (UP1 A6b): a FileSystemException; constructed (file) or (file other reason)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.nio.file.FileSystemException :as fse]))

(i/register-class! "java.nio.file.NotDirectoryException"
  {:super "java.nio.file.FileSystemException" :interfaces []
   :ctor (fse/-ctor "java.nio.file.NotDirectoryException")})
