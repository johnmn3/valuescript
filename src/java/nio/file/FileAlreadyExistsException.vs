(ns java.nio.file.FileAlreadyExistsException
  "java.nio.file.FileAlreadyExistsException — a file that already exists (UP1 A6b): a FileSystemException; constructed (file) or (file other reason)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.nio.file.FileSystemException :as fse]))

(i/register-class! "java.nio.file.FileAlreadyExistsException"
  {:super "java.nio.file.FileSystemException" :interfaces []
   :ctor (fse/-ctor "java.nio.file.FileAlreadyExistsException")})
