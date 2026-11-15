(ns java.io.PipedOutputStream
  "java.io.PipedOutputStream — the writing end of a pipe (UP1 A6b; java.io.PipedInputStream says how one thread
   serves it). Unconnected: java.io.IOException \"Pipe not connected\"; the pipe closed: \"Pipe closed\"." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.OutputStream :as os]
            [java.io.PipedInputStream :as pis]))

(i/register-class! "java.io.PipedOutputStream"
  {:super "java.io.OutputStream" :interfaces []
   :ctor (fn ([] (i/new-object "java.io.PipedOutputStream" {:st (atom {:pipe nil})}))
             ([in] (let [out (i/new-object "java.io.PipedOutputStream" {:st (atom {:pipe nil})})]
                     (pis/-connect! in out)
                     out)))
   :methods {"-writeBytes" (fn [this bs]
                             (let [p (pis/-pipe-of this)]
                               (cond (nil? p) (i/throw! "java.io.IOException" "Pipe not connected")
                                     (or (get @p :writer-closed) (get @p :reader-closed))
                                       (i/throw! "java.io.IOException" "Pipe closed")
                                     :else (swap! p (fn [m] (assoc m :data (conj (get m :data) bs)))))
                               nil))
             "connect"     (fn [this in] (pis/-connect! in this))
             "flush"       (fn [this] nil)
             "close"       (fn [this] (let [p (pis/-pipe-of this)]
                                        (if (not (nil? p)) (swap! p assoc :writer-closed true))
                                        nil))}})
