(ns java.io.CharArrayReader
  "java.io.CharArrayReader — a reader over a char array (UP1 A6b): (buf) · (buf off len); a char is a char or a code
   point. ready while characters remain; mark (limit ignored) and reset; a negative skip skips
   nothing." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.Reader :as r]
            [java.io.Writer :as w]
            [java.io.StringReader :as sr]))

(defn- make [chars]
  (i/new-object "java.io.CharArrayReader" {:st (atom {:s chars :pos 0 :mark 0 :closed false})}))

(def -string-methods
  (sr/-methods (fn [this] (let [s @(r/-st this)]
                            (if (get s :closed) (r/-closed!))
                            (< (get s :pos) (.-length (get s :s)))))))

(i/register-class! "java.io.CharArrayReader"
  {:super "java.io.Reader" :interfaces []
   :ctor (fn ([buf] (make (w/-chars-of buf)))
             ([buf off len] (make (w/-chars-of (take len (drop off (seq buf)))))))
   :methods (assoc -string-methods
                   "skip" (fn [this n] (if (< n 0) 0 ((get -string-methods "skip") this n))))})
