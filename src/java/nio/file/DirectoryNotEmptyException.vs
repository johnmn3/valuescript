(ns java.nio.file.DirectoryNotEmptyException
  "java.nio.file.DirectoryNotEmptyException — a directory that is not empty (UP1 A6b): a FileSystemException; constructed (file) or (file other reason)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.nio.file.FileSystemException :as fse]))

(i/register-class! "java.nio.file.DirectoryNotEmptyException"
  {:super "java.nio.file.FileSystemException" :interfaces []
   :ctor (fse/-ctor "java.nio.file.DirectoryNotEmptyException")})
