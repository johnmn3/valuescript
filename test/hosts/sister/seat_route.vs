(ns seat-route
  "The route from a VS program to the TeaVM sister (vs.cohost.sister): commons-io's
   classes, which no shim and no VS java.* class serves, answered by the seat. Each claim prints one ROUTE line; run
   on a host that serves the bridge's java family (the native host: vs-bridge-java.h), with VS_SISTER naming the seat
   src/engine/sister-c/seat-build.vs built from seat-classes.txt; the seat runs inside the program's process. The
   classes are only imported, as a library imports them: the front finds their namespaces under VS_JAVA_ROOTS."
  (:import [org.apache.commons.io FilenameUtils]
           [org.apache.commons.io.output StringBuilderWriter]))

(defn check [what got want]
  (println (str "ROUTE " (if (= got want) "pass " "FAIL ") what " -> " (pr-str got)
                (when (not= got want) (str " (want " (pr-str want) ")")))))

(let [w (StringBuilderWriter.)]
  (check "a constructor answers a seat object of its class" (:vs-type w) "org.apache.commons.io.output.StringBuilderWriter")
  (.write w "hello, world" 0 5)
  (.write w ", sister")
  (check "instance methods, overloads chosen by their arguments" (.toString w) "hello, sister")
  (check "str of a seat object is its toString" (str w) "hello, sister")
  (check "a static method" (FilenameUtils/getExtension "a/b/c.txt") "txt")
  (check "a static method's answer as a VS value" (FilenameUtils/getBaseName "/x/y/report.pdf") "report")
  (check "a call no overload takes throws the seat's exception as its class"
         (try (.write w true) :no-throw
              (catch IllegalArgumentException e (subs (ex-message e) 0 26)))
         "seat: no overload of org.a"))
(println "ROUTE done")
