(ns java.nio.file.Paths
  "java.nio.file.Paths — Paths/get, the Path factory (UP1 A6b): (first) · (first more), `more` a seqable of strings
   (the Java varargs array), or (uri). The Path class is java.nio.file.Path's sun.nio.fs.UnixPath.

   `get` is a core fn's name: on a builder whose link binds a bare core reference to any program def with that
   tail (BASE's boot.wat $lk_nameeq), loading this file replaces clojure.core/get program-wide. The coordinator's
   link fix scopes that match to vs.* defs; verify this file only with a fixed builder." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.nio.file.Path :as p]))

(defn get
  ([x] (p/of x))
  ([first more] (p/of first more)))

(i/register-class! "java.nio.file.Paths" {:super "java.lang.Object" :interfaces []})
