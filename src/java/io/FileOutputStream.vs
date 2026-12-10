(ns java.io.FileOutputStream
  "java.io.FileOutputStream — bytes written to a file (UP1 A6b): (file-or-name) · (file-or-name append). The file is
   created, or truncated unless appending, at construction; one that cannot be opened is
   java.io.FileNotFoundException `<path> (<reason>)`. Every write reaches the file at once (appended through the
   java.io.File host layer). Writes after close are java.io.IOException \"Stream Closed\"." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.OutputStream :as os]
            [java.io.FileNotFoundException]
            [java.io.File :as f]))

(i/register-class! "java.io.FileOutputStream"
  {:super "java.io.OutputStream" :interfaces []
   :ctor (fn ([x] (i/construct "java.io.FileOutputStream" x false))
             ([x append]
              (let [p (f/-stream-path x)
                    r (f/-hwrite p "" (if append 1 0))]
                (if (not= r 0) (f/-fnf p r))
                (i/new-object "java.io.FileOutputStream" {:st (atom {:path p :closed false})}))))
   :methods {"-writeBytes" (fn [this bs]
                             (let [s @(os/-st this)]
                               (if (get s :closed) (i/throw! "java.io.IOException" "Stream Closed"))
                               (if (> (.-length bs) 0)
                                 (let [r (f/-hwrite (get s :path) bs 1)]
                                   (if (not= r 0) (i/throw! "java.io.IOException" (f/-reason r)))))
                               nil))
             "close"       (fn [this] (swap! (os/-st this) assoc :closed true) nil)}})
