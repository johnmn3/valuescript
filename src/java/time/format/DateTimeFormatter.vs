(ns java.time.format.DateTimeFormatter
  "java.time.format.DateTimeFormatter — the factories and withers ring.middleware.cookies and Selmer call at load (K6).
   A formatter here holds its pattern or style, zone and locale; formatting a temporal is not carried and throws
   java.lang.UnsupportedOperationException (labeled distance: java.time is not shimmed)." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn- -fmt [m] (i/new-object "java.time.format.DateTimeFormatter" m))

(i/register-class! "java.time.format.DateTimeFormatter"
  {:super "java.lang.Object" :interfaces []
   :methods {"withZone"   (fn [this z] (assoc this :zone z))
             "withLocale" (fn [this l] (assoc this :locale l))
             "getZone"    (fn [this] (get this :zone))
             "getLocale"  (fn [this] (get this :locale))
             "format"     (fn [this t] (i/throw! "java.lang.UnsupportedOperationException"
                                                 "java.time formatting is not carried on this runtime"))
             "toString"   (fn [this] (str (or (get this :pattern) (get this :kind))))}})

(defn ofPattern ([p] (-fmt {:pattern (str p)})) ([p locale] (-fmt {:pattern (str p) :locale locale})))
(defn ofLocalizedDate [style] (-fmt {:kind "date" :style style}))
(defn ofLocalizedTime [style] (-fmt {:kind "time" :style style}))
(defn ofLocalizedDateTime ([style] (-fmt {:kind "date-time" :style style})) ([ds ts] (-fmt {:kind "date-time" :style ds})))
