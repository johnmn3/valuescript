(ns java.nio.file.FileSystemException
  "java.nio.file.FileSystemException — a file system operation failed on one or two files (UP1 A6b). Its message
   is the JDK's: `<file>[ -> <other>][: <reason>]`, or the reason alone when there is no file." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.IOException]))

(defn -make
  "the throwable of class `fqcn` (this class or a subclass) for `file`, `other` and `reason` (each may be nil)"
  [fqcn file other reason]
  (assoc (i/throwable fqcn
                      (if (and (nil? file) (nil? other))
                        reason
                        (str (if (nil? file) "" file)
                             (if (nil? other) "" (str " -> " other))
                             (if (nil? reason) "" (str ": " reason)))))
         :file file :other other :reason reason))

(defn -ctor
  "the constructor of class `fqcn`: (file) · (file other reason)"
  [fqcn]
  (fn ([file] (-make fqcn file nil nil))
      ([file other reason] (-make fqcn file other reason))))

(i/register-class! "java.nio.file.FileSystemException"
  {:super "java.io.IOException" :interfaces []
   :ctor (-ctor "java.nio.file.FileSystemException")
   :methods {"getFile"      (fn [this] (get this :file))
             "getOtherFile" (fn [this] (get this :other))
             "getReason"    (fn [this] (get this :reason))}})
