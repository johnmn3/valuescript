(ns java.io.FileInputStream
  "java.io.FileInputStream — the bytes of a file (UP1 A6b): (file-or-name). One that cannot be opened is
   java.io.FileNotFoundException `<path> (<reason>)` — (No such file or directory), (Is a directory), … at
   construction. Reads after close are java.io.IOException \"Stream Closed\".
   A REGULAR FILE on a runtime with the file arms is STREAMED (fast-lines): the constructor opens it (wasi/open, its
   filetype read: 4) and each read is one wasi/fd-read of at most 65,536 bytes, so nothing but the bytes asked for is in
   memory and a file past 4 GiB reads to its end (the descriptor's position is the host's, 64-bit; its size is
   wasi/file-size, an i64). State: :fd :pos (bytes handed out) :size :closed :path.
   Anything else (a builder without the arms, a path that does not open as a regular file) is read whole when the
   stream is constructed (the java.io.File host layer), State: :buf :pos :mark :count :closed :path."
  (:require [vs.interop :as i]
            [java.io.InputStream :as is]
            [java.io.ByteArrayInputStream :as bais]
            [java.io.FileNotFoundException]
            [java.io.File :as f]))

(defn- open-check [s] (if (get s :closed) (i/throw! "java.io.IOException" "Stream Closed") s))

(defn- open-regular
  "the descriptor of the regular file at `p`, or nil (no file arms, no such file, not a regular file)"
  [p]
  (if (f/-arms?)
    (let [fd (wasi/open p)]
      (cond (nil? fd) nil
            (= 4 (wasi/fd-filetype fd)) fd
            :else (do (wasi/close fd) nil)))
    nil))

;; the streamed stream's methods: -readBytes is one fd-read; -available the bytes left (an int, as the JDK's)
(def -stream-methods
  {"-readBytes" (fn [this n]
                  (let [st (is/-st this) s (open-check @st)]
                    (if (<= n 0)
                      nil
                      (let [bs (wasi/fd-read (get s :fd) (min n 65536))]
                        (if (nil? bs)
                          nil
                          (do (reset! st (assoc s :pos (+ (get s :pos) (vs.core/byte-count bs)))) bs))))))
   "-available" (fn [this] (let [s (open-check @(is/-st this))] (max 0 (min 2147483647 (- (get s :size) (get s :pos))))))
   "skip"       (fn [this n]
                  (loop [left n]
                    (if (<= left 0)
                      n
                      (let [bs (i/invoke this "-readBytes" (min left 65536))]
                        (if (nil? bs) (- n left) (recur (- left (vs.core/byte-count bs))))))))
   "close"      (fn [this]
                  (let [st (is/-st this) s @st]
                    (if (get s :closed) nil (do (reset! st (assoc s :closed true)) (wasi/close (get s :fd)) nil))))})

(defn- streamed? [this] (some? (get @(is/-st this) :fd)))

(def -whole-methods (merge (bais/-methods open-check)
                           {"close" (fn [this] (swap! (is/-st this) assoc :closed true) nil)}))

(defn- dispatch
  "a method that answers by the stream's mode: streamed (:fd) or read whole (:buf)"
  [mname]
  (let [a (get -stream-methods mname) b (get -whole-methods mname)]
    (fn [this & args] (apply (if (streamed? this) a b) this args))))

(i/register-class! "java.io.FileInputStream"
  {:super "java.io.InputStream" :interfaces []
   :ctor (fn [x]
           (let [p (f/-stream-path x)
                 fd (open-regular p)]
             (if (some? fd)
               (i/new-object "java.io.FileInputStream"
                             {:st (atom {:fd fd :pos 0 :size (wasi/file-size fd) :closed false :path p})})
               (let [r (f/-hread p)]
                 (if (number? r) (f/-fnf p r))
                 (i/new-object "java.io.FileInputStream"
                               {:st (atom {:buf r :pos 0 :mark 0 :count (vs.core/byte-count r) :closed false :path p})})))))
   :methods {"-readBytes" (dispatch "-readBytes")
             "-available" (dispatch "-available")
             "skip"       (dispatch "skip")
             "close"      (dispatch "close")}})
