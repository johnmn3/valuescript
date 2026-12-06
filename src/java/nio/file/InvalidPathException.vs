(ns java.nio.file.InvalidPathException
  "java.nio.file.InvalidPathException — a path string that cannot be a Path (UP1 A6b); the message is the JDK's
   `<reason>[ at index <i>]: <input>`." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.net.URISyntaxException :as u]))

(i/register-class! "java.nio.file.InvalidPathException"
  {:super "java.lang.IllegalArgumentException" :interfaces []
   :ctor (fn ([input reason] (u/-make "java.nio.file.InvalidPathException" input reason -1))
             ([input reason index] (u/-make "java.nio.file.InvalidPathException" input reason index)))
   :methods {"getInput"  (fn [this] (get this :input))
             "getReason" (fn [this] (get this :reason))
             "getIndex"  (fn [this] (get this :index))}})
