(ns java.io.StringWriter
  "java.io.StringWriter — a writer collecting a string (UP1 A6b): toString (and getBuffer, as a string) answers what
   was written; flush and close have no effect (the JDK's: writes after close still land)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.Writer :as w]))

(defn -text
  "everything written so far, one string (the pieces joined once and kept joined)"
  [this]
  (let [st (w/-st this) parts (get @st :parts)]
    (cond (= 0 (count parts)) ""
          (= 1 (count parts)) (first parts)
          :else (let [t (apply str parts)] (reset! st {:parts [t]}) t))))

(defn -new [] (i/new-object "java.io.StringWriter" {:st (atom {:parts []})}))

(i/register-class! "java.io.StringWriter"
  {:super "java.io.Writer" :interfaces []
   :ctor (fn ([] (-new))
             ([n] (if (< n 0) (i/throw! "java.lang.IllegalArgumentException" "Negative buffer size")) (-new)))
   :methods {"-writeStr" (fn [this s] (swap! (w/-st this) (fn [m] {:parts (conj (get m :parts) s)})) nil)
             "toString"  -text
             "getBuffer" -text
             "flush"     (fn [this] nil)
             "close"     (fn [this] nil)}})
