(ns clojure.lang.RT
  "clojure.lang.RT — the runtime statics Clojure programs call by name (UP1 A6a; contract
   test/up1-conformance/A6-CONTRACT.md): classForName and classForNameNonLoading answer as Class/forName does.
   RT's statics named like core fns (count, nth, get, seq, …) are clojure.core's own and are not shadowed here." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.lang.Class :as c]))

(defn classForName
  "RT.classForName: the Class when the runtime knows it, else java.lang.ClassNotFoundException"
  ([n] (c/forName n))
  ([n load loader] (c/forName n)))

(defn classForNameNonLoading [n] (c/forName n))

(defn loadClassForName
  "RT.loadClassForName: the Class when the runtime knows it, else nil (the JVM's answer to a ClassNotFoundException;
   next.jdbc loads a dbtype's driver class through it)"
  [n]
  (if (c/known? n) (c/forName n) nil))

(defn booleanCast [x] (if (boolean? x) x (some? x)))

(defn intCast
  "RT.intCast: a char its code; a number truncated, IllegalArgumentException \"Value out of range for int: x\" past an
   int; anything else ClassCastException (unit N: a one-character string is no char, as on the JVM — the marked
   (int \"x\") answered its code)"
  [x]
  (cond (char? x) (int x)
        (not (number? x)) (i/throw! "java.lang.ClassCastException"
                                    (str "class " (i/class-name-of x) " cannot be cast to class java.lang.Number"))
        (or (< x -2147483648) (> x 2147483647)) (i/throw! "java.lang.IllegalArgumentException" (str "Value out of range for int: " x))
        :else (long x)))

(i/register-class! "clojure.lang.RT" {:super "java.lang.Object" :interfaces []})
