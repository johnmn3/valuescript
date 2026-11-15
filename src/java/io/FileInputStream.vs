(ns java.io.FileInputStream
  "java.io.FileInputStream — the bytes of a file (UP1 A6b): (file-or-name). The file is read when the stream is
   constructed (the java.io.File host layer); one that cannot be opened is java.io.FileNotFoundException
   `<path> (<reason>)` — (No such file or directory), (Is a directory), … Reads after close are java.io.IOException
   \"Stream Closed\". State: :buf :pos :mark :count :closed :path." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.InputStream :as is]
            [java.io.ByteArrayInputStream :as bais]
            [java.io.FileNotFoundException]
            [java.io.File :as f]))

(defn- open-check [s] (if (get s :closed) (i/throw! "java.io.IOException" "Stream Closed") s))

(i/register-class! "java.io.FileInputStream"
  {:super "java.io.InputStream" :interfaces []
   :ctor (fn [x]
           (let [p (f/-stream-path x)
                 r (f/-hread p)]
             (if (number? r) (f/-fnf p r))
             (i/new-object "java.io.FileInputStream"
                           {:st (atom {:buf r :pos 0 :mark 0 :count (count r) :closed false :path p})})))
   :methods (merge (bais/-methods open-check)
                   {"close" (fn [this] (swap! (is/-st this) assoc :closed true) nil)})})
