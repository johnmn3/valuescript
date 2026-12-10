(ns java.io.ByteArrayOutputStream
  "java.io.ByteArrayOutputStream — an output stream collecting bytes (UP1 A6b): toByteArray answers them as a byte[]
   (java.nio.charset.Charset/-byte-array: signed numbers), toString decodes them (UTF-8, or the charset given), size, reset, writeTo; close has no effect.
   State: :parts :n." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.OutputStream :as os]
            [java.io.UnsupportedEncodingException]
            [java.nio.charset.Charset :as cs]))

(defn -bytes
  "everything written so far, one byte string (the pieces joined once and kept joined)"
  [this]
  (let [st (os/-st this) m @st parts (get m :parts)]
    (cond (= 0 (count parts)) ""
          (= 1 (count parts)) (first parts)
          :else (let [b (apply str parts)] (reset! st (assoc m :parts [b])) b))))

(defn- make [] (i/new-object "java.io.ByteArrayOutputStream" {:st (atom {:parts [] :n 0})}))

(i/register-class! "java.io.ByteArrayOutputStream"
  {:super "java.io.OutputStream" :interfaces []
   :ctor (fn ([] (make))
             ([size] (if (< size 0) (i/throw! "java.lang.IllegalArgumentException" (str "Negative initial size: " size)))
                     (make)))
   :methods {"-writeBytes" (fn [this bs]
                             (swap! (os/-st this) (fn [m] (assoc m :parts (conj (get m :parts) bs) :n (+ (get m :n) (.-length bs)))))
                             nil)
             "writeBytes"  (fn [this b] (os/-write this b))
             "toByteArray" (fn [this] (cs/-byte-array (-bytes this)))
             "size"        (fn [this] (get @(os/-st this) :n))
             "reset"       (fn [this] (reset! (os/-st this) {:parts [] :n 0}) nil)
             "toString"    (fn ([this] (cs/-decode "UTF-8" (-bytes this)))
                               ([this c] (cs/-decode (cs/-canonical c "java.io.UnsupportedEncodingException") (-bytes this))))
             "writeTo"     (fn [this out] (i/invoke out "write" (-bytes this)))
             "close"       (fn [this] nil)}})
