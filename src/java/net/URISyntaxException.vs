(ns java.net.URISyntaxException
  "java.net.URISyntaxException — a string that could not be parsed as a URI (UP1 A6b). Its message is the JDK's:
   `<reason>[ at index <i>]: <input>`." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn -make
  "the throwable of class `fqcn` (this class or java.nio.file.InvalidPathException, which share the shape)"
  [fqcn input reason index]
  (assoc (i/throwable fqcn (str reason (if (> index -1) (str " at index " index) "") ": " input))
         :input input :reason reason :index index))

(i/register-class! "java.net.URISyntaxException"
  {:super "java.lang.Exception" :interfaces []
   :ctor (fn ([input reason] (-make "java.net.URISyntaxException" input reason -1))
             ([input reason index] (-make "java.net.URISyntaxException" input reason index)))
   :methods {"getInput"  (fn [this] (get this :input))
             "getReason" (fn [this] (get this :reason))
             "getIndex"  (fn [this] (get this :index))}})
