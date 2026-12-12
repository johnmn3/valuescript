(ns java.io.ByteArrayInputStream
  "java.io.ByteArrayInputStream — an input stream over a byte array (UP1 A6b): (buf) · (buf off len), a byte string
   or a seqable of numbers; mark / reset supported; close has no effect. State: :buf :pos :mark :count."
  (:require [vs.interop :as i]
            [java.io.InputStream :as is]
            [java.nio.charset.Charset :as cs]))

(defn -methods
  "the methods of a stream whose state is {:buf :pos :mark :count} (ByteArrayInputStream, FileInputStream)"
  [closed-check]
  {"-readBytes"    (fn [this n]
                     (let [s (closed-check @(is/-st this)) pos (get s :pos) cnt (get s :count)]
                       (if (>= pos cnt)
                         nil
                         (let [e (min cnt (+ pos n))]
                           (reset! (is/-st this) (assoc s :pos e))
                           (vs.core/byte-subs (get s :buf) pos e)))))
   "-available"    (fn [this] (let [s (closed-check @(is/-st this))] (- (get s :count) (get s :pos))))
   "skip"          (fn [this n]
                     (let [s (closed-check @(is/-st this)) k (max 0 (min n (- (get s :count) (get s :pos))))]
                       (reset! (is/-st this) (assoc s :pos (+ (get s :pos) k)))
                       k))})

(defn- make [bs off len]
  (i/new-object "java.io.ByteArrayInputStream"
                {:st (atom {:buf bs :pos off :mark off :count (min (vs.core/byte-count bs) (+ off len))})}))

(i/register-class! "java.io.ByteArrayInputStream"
  {:super "java.io.InputStream" :interfaces []
   :ctor (fn ([b] (let [bs (cs/-byte-string b)] (make bs 0 (vs.core/byte-count bs))))
             ([b off len] (make (cs/-byte-string b) off len)))
   :methods (merge (-methods (fn [s] s))
                   {"markSupported" (fn [this] true)
                    "mark"          (fn [this limit] (swap! (is/-st this) (fn [s] (assoc s :mark (get s :pos)))) nil)
                    "reset"         (fn [this] (swap! (is/-st this) (fn [s] (assoc s :pos (get s :mark)))) nil)
                    "close"         (fn [this] nil)})})
