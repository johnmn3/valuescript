(ns register-class-load-lib
    "A Clojure library that REGISTERS a class as it loads: a top-level register-class! whose info map names a
   builtin :super and :interfaces and carries fn-valued :ctor / :methods — the vendored tools.deps substitute's
   clojure.tools.deps.util.concurrent does exactly this with its SyncExecutor. Beside
   register_class_load_test.vs, which requires it."
    (:require [vs.interop :as i]))

(i/register-class! "com.example.Widget"
                   {:super "java.lang.Object"
                    :interfaces ["java.util.concurrent.ExecutorService"]
                    :ctor (fn [] (i/new-object "com.example.Widget" {:n 7}))
                    :methods {"greet" (fn [this] (str "widget-" (get this :n)))
                              "bump"  (fn [this x] (+ (get this :n) x))}})

(def registered true)
