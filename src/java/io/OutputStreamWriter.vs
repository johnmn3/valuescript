(ns java.io.OutputStreamWriter
  "java.io.OutputStreamWriter — characters encoded to a byte OutputStream (UP1 A6b): encoded bytes wait in an
   8192-byte buffer (the JDK's StreamEncoder) and reach the stream on flush, close or a full buffer; UTF-8 by
   default; an unknown charset name is java.io.UnsupportedEncodingException. getEncoding answers the historical
   name, nil once closed. State: :out :cs :parts :n :closed."
  (:require [vs.interop :as i]
            [java.io.Reader :as r]
            [java.io.Writer :as w]
            [java.io.UnsupportedEncodingException]
            [java.nio.charset.Charset :as cs]))

(defn -state [out c]
  (if (nil? out) (i/throw! "java.lang.NullPointerException" nil))
  {:out out :cs (cs/-canonical c "java.io.UnsupportedEncodingException") :parts [] :n 0 :closed false})

(defn- flush-buffer [this]
  (let [st (w/-st this) s @st]
    (if (> (get s :n) 0)
      (do (reset! st (assoc s :parts [] :n 0))
          (i/invoke (get s :out) "write" (apply bytes (get s :parts)))))
    nil))

(defn -methods []
  {"-writeStr"   (fn [this s]
                   (let [st (w/-st this) m @st]
                     (if (get m :closed) (r/-closed!))
                     (let [bs (cs/-encode (get m :cs) s)]
                       (reset! st (assoc m :parts (conj (get m :parts) bs) :n (+ (get m :n) (vs.core/byte-count bs))))
                       (if (>= (+ (get m :n) (vs.core/byte-count bs)) 8192) (flush-buffer this))
                       nil)))
   "flush"       (fn [this]
                   (if (get @(w/-st this) :closed) (r/-closed!))
                   (flush-buffer this)
                   (i/invoke (get @(w/-st this) :out) "flush"))
   "close"       (fn [this]
                   (let [m @(w/-st this)]
                     (if (get m :closed)
                       nil
                       (do (flush-buffer this)
                           (swap! (w/-st this) assoc :closed true)
                           (i/invoke (get m :out) "close")
                           nil))))
   "getEncoding" (fn [this] (let [m @(w/-st this)] (if (get m :closed) nil (get cs/-historical (get m :cs)))))})

(i/register-class! "java.io.OutputStreamWriter"
  {:super "java.io.Writer" :interfaces []
   :ctor (fn ([out] (i/new-object "java.io.OutputStreamWriter" {:st (atom (-state out nil))}))
             ([out c]
              (if (nil? c) (i/throw! "java.lang.NullPointerException" "charsetName"))
              (i/new-object "java.io.OutputStreamWriter" {:st (atom (-state out c))})))
   :methods (-methods)})
