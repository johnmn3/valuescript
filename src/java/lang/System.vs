(ns java.lang.System
  "java.lang.System — the JDK surface Clojure programs call (UP1 A6a; the clinj model, contract
   test/up1-conformance/A6-CONTRACT.md). The clock, the environment and exit are the program-runtime arms
   (prog:System/…), reached through an alias of their bare namespace; the properties are the WASI host's:
   a POSIX layout rooted at the preopened /." {:vs/lang true}
  (:require [vs.interop :as i]
            [System :as arm]))

(def defaults
  {"line.separator" "\n"
   "file.separator" "/"
   "path.separator" ":"
   "file.encoding" "UTF-8"
   "native.encoding" "UTF-8"
   "sun.jnu.encoding" "UTF-8"
   "user.dir" "/"
   "java.io.tmpdir" "/tmp"
   "os.name" "WASI"
   "os.arch" "wasm32"
   "os.version" "preview1"
   "java.version" "21"
   "java.specification.version" "21"
   "java.vendor" "ValueScript"
   "java.vm.name" "ValueScript"
   "java.class.path" ""
   "java.class.version" "65.0"})

(def overrides (atom {}))

(defn key!
  "the JDK's checkKey: NullPointerException for nil, IllegalArgumentException for \"\", ClassCastException
   for a non-string"
  [k]
  (cond (nil? k) (i/throw! "java.lang.NullPointerException" "key can't be null")
        (not (string? k)) (i/throw! "java.lang.ClassCastException"
                                    (str "class " (i/class-name-of k) " cannot be cast to class java.lang.String"))
        (= k "") (i/throw! "java.lang.IllegalArgumentException" "key can't be empty")
        :else k))

(defn getenv
  "System.getenv(name): the variable's value or nil; System.getenv() is the environment as a map (this host
   reads variables one at a time, so it is empty)"
  ([] {})
  ([k] (if (nil? k) (i/throw! "java.lang.NullPointerException" nil) (arm/getenv k))))

(defn property
  [k]
  (let [o (deref overrides)]
    (cond (contains? o k) (get o k)
          (= k "user.home") (or (getenv "HOME") "/")
          (= k "user.name") (or (getenv "USER") "")
          :else (get defaults k))))

(defn getProperty
  "System.getProperty(key) / (key, default)"
  ([k] (property (key! k)))
  ([k default] (let [v (property (key! k))] (if (nil? v) default v))))

(defn setProperty
  "System.setProperty: the previous value"
  [k v]
  (let [old (property (key! k))]
    (swap! overrides assoc k v)
    old))

(defn clearProperty
  [k]
  (let [old (property (key! k))]
    (swap! overrides assoc k nil)
    old))

(defn getProperties
  "the properties as a map"
  []
  (merge defaults {"user.home" (property "user.home") "user.name" (property "user.name")}
         (into {} (remove (fn [e] (nil? (second e))) (deref overrides)))))

(defn lineSeparator [] "\n")
(defn currentTimeMillis [] (arm/currentTimeMillis))
(defn nanoTime [] (arm/nanoTime))
(defn exit [status] (arm/exit status))

(defn identityHashCode
  "System.identityHashCode: 0 for nil, else a hash stable for the value"
  [x]
  (if (nil? x) 0 (i/invoke x "hashCode")))

(defn gc [] nil)
(defn runFinalization [] nil)

(i/register-class! "java.lang.System" {:super "java.lang.Object" :interfaces []})
