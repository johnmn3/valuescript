(ns java.io.BufferedInputStream
  "java.io.BufferedInputStream — bytes read 8192 (or the size given) at a time from the wrapped stream (UP1 A6b):
   mark(limit) keeps the bytes read since it until more than max(limit, size) have passed (then reset is
   java.io.IOException \"Resetting to invalid mark\"); available counts the buffer and the wrapped stream.
   State: :in :buf (bytes since the mark, or since the last fill) :pos :mk :lim :size :closed."
  (:require [vs.interop :as i]
            [java.io.InputStream :as is]))

(defn- open-state [this]
  (let [s @(is/-st this)] (if (get s :closed) (i/throw! "java.io.IOException" "Stream closed") s)))

(defn- fill
  "the state after one read of the wrapped stream (`s` has consumed its buffer); nil at end of input"
  [s]
  (let [bs (is/-read-bytes (get s :in) (get s :size))]
    (cond (nil? bs) nil
          (< (get s :mk) 0) (assoc s :buf bs :pos 0)
          :else (let [kept (vs.core/byte-subs (get s :buf) (get s :mk))]
                  (if (> (vs.core/byte-count kept) (max (get s :lim) (get s :size)))
                    (assoc s :mk -1 :buf bs :pos 0)
                    (assoc s :buf (bytes kept bs) :pos (vs.core/byte-count kept) :mk 0))))))

(i/register-class! "java.io.BufferedInputStream"
  {:super "java.io.InputStream" :interfaces []
   :ctor (fn ([in] (i/construct "java.io.BufferedInputStream" in 8192))
             ([in size]
              (if (<= size 0) (i/throw! "java.lang.IllegalArgumentException" "Buffer size <= 0"))
              (i/new-object "java.io.BufferedInputStream"
                            {:st (atom {:in in :buf "" :pos 0 :mk -1 :lim 0 :size size :closed false})})))
   :methods {"-readBytes"    (fn [this n]
                               (let [s (open-state this)]
                                 ;; the JDK's read1 bypass: a read of at least the buffer's size, unmarked, with the
                                 ;; buffer used up, reads the wrapped stream directly (fast-lines: a FileInputStream's
                                 ;; 64 KB chunk reaches InputStreamReader whole, so its all-ASCII test can answer)
                                 (if (and (>= (get s :pos) (vs.core/byte-count (get s :buf))) (>= n (get s :size)) (< (get s :mk) 0))
                                   (is/-read-bytes (get s :in) n)
                               (let [s (if (>= (get s :pos) (vs.core/byte-count (get s :buf))) (fill s) s)]
                                 (if (or (nil? s) (>= (get s :pos) (vs.core/byte-count (get s :buf))))
                                   nil
                                   (let [e (min (vs.core/byte-count (get s :buf)) (+ (get s :pos) n))]
                                     (reset! (is/-st this) (assoc s :pos e))
                                     (vs.core/byte-subs (get s :buf) (get s :pos) e)))))))
             "-available"    (fn [this] (let [s (open-state this)]
                                          (+ (- (vs.core/byte-count (get s :buf)) (get s :pos)) (i/invoke (get s :in) "available"))))
             "markSupported" (fn [this] true)
             "mark"          (fn [this limit]
                               (let [s @(is/-st this)]
                                 (reset! (is/-st this) (assoc s :lim limit :mk (get s :pos)))
                                 nil))
             "reset"         (fn [this]
                               (let [s (open-state this)]
                                 (if (< (get s :mk) 0) (i/throw! "java.io.IOException" "Resetting to invalid mark"))
                                 (reset! (is/-st this) (assoc s :pos (get s :mk)))
                                 nil))
             "close"         (fn [this] (let [s @(is/-st this)]
                                          (if (get s :closed) nil
                                            (do (swap! (is/-st this) assoc :closed true)
                                                (i/invoke (get s :in) "close")
                                                nil))))}})
