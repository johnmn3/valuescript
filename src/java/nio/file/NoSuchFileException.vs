(ns java.nio.file.NoSuchFileException
  "java.nio.file.NoSuchFileException — a file that does not exist (UP1 A6b): a FileSystemException; constructed (file) or (file other reason)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.nio.file.FileSystemException :as fse]))

(i/register-class! "java.nio.file.NoSuchFileException"
  {:super "java.nio.file.FileSystemException" :interfaces []
   :ctor (fse/-ctor "java.nio.file.NoSuchFileException")})
