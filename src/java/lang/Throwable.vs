(ns java.lang.Throwable
  "java.lang.Throwable — the instance methods every exception inherits (UP1 A6a; the clinj model, contract
   test/up1-conformance/A6-CONTRACT.md). A Throwable is a value {:vs-type \"<fqcn>\" :message m :cause c}
   (vs.interop/throwable; ex-info's carries :data and the class clojure.lang.ExceptionInfo), so the methods are
   registered on \"java.lang.Throwable\" and found through any exception's superclass chain.

   A Throwable value is immutable: initCause returns the throwable with its cause set, and both initCause and
   addSuppressed record their argument against the throwable's value, which getCause / getSuppressed read.
   There is no stack: getStackTrace is empty, printStackTrace prints nothing (no stderr stream here)." {:vs/lang true}
  (:require [vs.interop :as i]))

(def recorded-causes (atom {}))
(def recorded-suppressed (atom {}))

(defn message [t] (get t :message))

(defn cause
  "the throwable's cause: its :cause, else one initCause recorded, else nil"
  [t]
  (let [c (get t :cause)]
    (if (nil? c) (get (deref recorded-causes) t) c)))

(defn -to-string
  "Throwable.toString: \"<fqcn>: <message>\", or \"<fqcn>\" with no message (not `to-string`: the name is an emitter
   intrinsic, which the analyzer refuses as a def outside the vs. namespaces — MEASURED, every compile that loads this
   file walled, on a builder built from main's corpus too)"
  [t]
  (let [m (i/invoke t "getLocalizedMessage")
        n (i/class-name-of t)]
    (if (nil? m) n (str n ": " m))))

(defn init-cause
  "Throwable.initCause: the throwable with cause c; IllegalStateException once a cause is set,
   IllegalArgumentException for itself"
  [t c]
  (cond (some? (cause t))
          (i/throw! "java.lang.IllegalStateException"
                    (str "Can't overwrite cause with " (if (nil? c) "a null" (i/invoke c "toString"))) t)
        (= t c) (i/throw! "java.lang.IllegalArgumentException" "Self-causation not permitted" t)
        :else (do (swap! recorded-causes assoc t c) (assoc t :cause c))))

(defn add-suppressed
  "Throwable.addSuppressed: NullPointerException for nil, IllegalArgumentException for itself"
  [t s]
  (cond (nil? s) (i/throw! "java.lang.NullPointerException" "Cannot suppress a null exception.")
        (= t s) (i/throw! "java.lang.IllegalArgumentException" "Self-suppression not permitted" s)
        :else (do (swap! recorded-suppressed update t (fn [v] (conj (if (nil? v) [] v) s))) nil)))

(i/register-class! "java.lang.Throwable"
  {:super "java.lang.Object"
   :interfaces ["java.io.Serializable"]
   :methods {"getMessage"          (fn [this] (message this))
             "getLocalizedMessage" (fn [this] (i/invoke this "getMessage"))
             "getCause"            (fn [this] (cause this))
             "initCause"           (fn [this c] (init-cause this c))
             "toString"            (fn [this] (-to-string this))
             "getStackTrace"       (fn [this] [])
             "setStackTrace"       (fn [this st] nil)
             "fillInStackTrace"    (fn [this] this)
             "printStackTrace"     (fn ([this] nil) ([this s] nil))
             "getSuppressed"       (fn [this] (get (deref recorded-suppressed) this []))
             "addSuppressed"       (fn [this s] (add-suppressed this s))}})
