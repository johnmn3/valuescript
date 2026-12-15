(ns java.io.FilterReader
  "java.io.FilterReader — a reader that passes every call to the reader it wraps, :in in its state (UP1 A6b)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.Reader :as r]))

(defn- inner [this] (get @(r/-st this) :in))

(i/register-class! "java.io.FilterReader"
  {:super "java.io.Reader" :interfaces []
   :methods {"-readChars"    (fn [this n] (r/-read-chars (inner this) n))
             "-ready"        (fn [this] (i/invoke (inner this) "ready"))
             "read"          (fn ([this] (i/invoke (inner this) "read"))
                                 ([this cbuf] (i/invoke this "read" cbuf 0 (count cbuf)))
                                 ([this cbuf off len] (i/invoke (inner this) "read" cbuf off len)))
             "skip"          (fn [this n] (i/invoke (inner this) "skip" n))
             "ready"         (fn [this] (i/invoke (inner this) "ready"))
             "markSupported" (fn [this] (i/invoke (inner this) "markSupported"))
             "mark"          (fn [this limit] (i/invoke (inner this) "mark" limit))
             "reset"         (fn [this] (i/invoke (inner this) "reset"))
             "close"         (fn [this] (i/invoke (inner this) "close"))}})
