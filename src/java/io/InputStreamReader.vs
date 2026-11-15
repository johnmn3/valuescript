(ns java.io.InputStreamReader
  "java.io.InputStreamReader — characters decoded from a byte InputStream (UP1 A6b): 8192 bytes a read, decoded in the
   charset (UTF-8 by default) with malformed input replaced as the JDK's decoders do; a character split between two
   reads waits for the next bytes, and at the end of input an incomplete one is one U+FFFD. getEncoding answers the
   historical name (UTF8 for UTF-8), nil once closed. State: :in :cs :pending (undecoded bytes) :buf (decoded code
   points) :eof :closed." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.Reader :as r]
            [java.io.InputStream :as is]
            [java.io.UnsupportedEncodingException]
            [java.nio.charset.Charset :as cs]))

(defn -state
  "the fields of a reader decoding the InputStream `in` in the charset `c` (a name, a Charset, or nil: UTF-8)"
  [in c]
  (if (nil? in) (i/throw! "java.lang.NullPointerException" nil))
  {:in in :cs (cs/-canonical c "java.io.UnsupportedEncodingException") :pending "" :buf [] :eof false :closed false})

(defn- fetch
  "the state with decoded code points in :buf, unless the input is exhausted"
  [st]
  (loop [s @st]
    (if (or (> (count (get s :buf)) 0) (get s :eof))
      (do (reset! st s) s)
      (let [bs (is/-read-bytes (get s :in) 8192)]
        (if (nil? bs)
          (if (= "" (get s :pending))
            (recur (assoc s :eof true))
            (recur (assoc s :eof true :pending ""
                            :buf (cs/-code-points (first (cs/-decode-part (get s :cs) (get s :pending) true))))))
          (let [all (bytes (get s :pending) bs)
                [txt k] (cs/-decode-part (get s :cs) all false)]
            (recur (assoc s :pending (subs all k) :buf (into (get s :buf) (cs/-code-points txt))))))))))

(defn -read-chars [this n]
  (let [st (r/-st this)]
    (if (get @st :closed) (r/-closed!))
    (let [s (fetch st) buf (get s :buf)]
      (if (= 0 (count buf))
        nil
        (let [k (min n (count buf))]
          (reset! st (assoc s :buf (subvec buf k)))
          (subvec buf 0 k))))))

(defn -ready [this]
  (let [s @(r/-st this)]
    (if (get s :closed) (r/-closed!))
    (or (> (count (get s :buf)) 0) (> (i/invoke (get s :in) "available") 0))))

(defn -methods []
  {"-readChars"  -read-chars
   "-ready"      -ready
   "ready"       -ready
   "getEncoding" (fn [this] (let [s @(r/-st this)] (if (get s :closed) nil (get cs/-historical (get s :cs)))))
   "close"       (fn [this] (let [s @(r/-st this)]
                              (if (get s :closed) nil
                                (do (i/invoke (get s :in) "close")
                                    (reset! (r/-st this) (assoc s :closed true :buf []))
                                    nil))))})

(i/register-class! "java.io.InputStreamReader"
  {:super "java.io.Reader" :interfaces []
   :ctor (fn ([in] (i/new-object "java.io.InputStreamReader" {:st (atom (-state in nil))}))
             ([in c]
              (if (nil? c) (i/throw! "java.lang.NullPointerException" "charsetName"))
              (i/new-object "java.io.InputStreamReader" {:st (atom (-state in c))})))
   :methods (-methods)})
