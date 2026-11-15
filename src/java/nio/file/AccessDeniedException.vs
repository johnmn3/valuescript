(ns java.nio.file.AccessDeniedException
  "java.nio.file.AccessDeniedException — an access refused by the file system (UP1 A6b): a FileSystemException; constructed (file) or (file other reason)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.nio.file.FileSystemException :as fse]))

(i/register-class! "java.nio.file.AccessDeniedException"
  {:super "java.nio.file.FileSystemException" :interfaces []
   :ctor (fse/-ctor "java.nio.file.AccessDeniedException")})
