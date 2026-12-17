(ns java.io.PipedInputStream
  "java.io.PipedInputStream — the reading end of a pipe (UP1 A6b). One VS program is one thread: a writer (a future
   included — VS runs a future's body when it is made) has written everything it will before a read, so the pipe
   is a shared byte queue: an empty pipe whose writer closed reads -1, one whose writer did not is
   java.io.IOException \"Write end dead\" (the JVM's answer once a writing thread has ended). Unconnected:
   \"Pipe not connected\"; closed by the reader: \"Pipe closed\". State: :pipe (the shared atom, nil until
   connected) :closed; the pipe holds :data (byte strings) :writer-closed :reader-closed."
  (:require [vs.interop :as i]
            [java.io.InputStream :as is]
            [java.io.IOException]))

(defn -new-pipe [] (atom {:data [] :writer-closed false :reader-closed false}))

(defn -pipe-of [x] (get @(is/-st x) :pipe))

(defn -connect!
  "connects the reading end `in` and the writing end `out` to one new pipe; either already connected is
   java.io.IOException \"Already connected\""
  [in out]
  (if (or (nil? in) (nil? out)) (i/throw! "java.lang.NullPointerException" nil))
  (if (or (not (nil? (-pipe-of in))) (not (nil? (-pipe-of out))))
    (i/throw! "java.io.IOException" "Already connected"))
  (let [p (-new-pipe)]
    (swap! (is/-st in) assoc :pipe p)
    (swap! (is/-st out) assoc :pipe p)
    nil))

(defn- live-pipe [this]
  (let [p (-pipe-of this)]
    (cond (nil? p) (i/throw! "java.io.IOException" "Pipe not connected")
          (get @p :reader-closed) (i/throw! "java.io.IOException" "Pipe closed")
          :else p)))

(i/register-class! "java.io.PipedInputStream"
  {:super "java.io.InputStream" :interfaces []
   :ctor (fn ([] (i/new-object "java.io.PipedInputStream" {:st (atom {:pipe nil :closed false})}))
             ([x] (let [in (i/new-object "java.io.PipedInputStream" {:st (atom {:pipe nil :closed false})})]
                    (if (number? x)
                      (if (<= x 0) (i/throw! "java.lang.IllegalArgumentException" "Pipe Size <= 0"))
                      (-connect! in x))
                    in))
             ([out size]
              (if (<= size 0) (i/throw! "java.lang.IllegalArgumentException" "Pipe Size <= 0"))
              (let [in (i/new-object "java.io.PipedInputStream" {:st (atom {:pipe nil :closed false})})]
                (-connect! in out)
                in)))
   :methods {"-readBytes" (fn [this n]
                            (let [p (live-pipe this) d (get @p :data)]
                              (cond
                                (> (count d) 0)
                                  (let [b (first d)]
                                    (if (<= (vs.core/byte-count b) n)
                                      (do (swap! p assoc :data (subvec d 1)) b)
                                      (do (swap! p assoc :data (into [(vs.core/byte-subs b n)] (subvec d 1))) (vs.core/byte-subs b 0 n))))
                                (get @p :writer-closed) nil
                                :else (i/throw! "java.io.IOException" "Write end dead"))))
             "-available" (fn [this] (let [p (-pipe-of this)]
                                       (if (nil? p) 0 (reduce + 0 (map count (get @p :data))))))
             "connect"    (fn [this out] (-connect! this out))
             "close"      (fn [this] (let [p (-pipe-of this)]
                                       (if (not (nil? p)) (swap! p (fn [m] (assoc m :reader-closed true :data []))))
                                       nil))}})
