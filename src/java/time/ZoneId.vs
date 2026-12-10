(ns java.time.ZoneId
  "java.time.ZoneId — a time-zone id (K6: ring.middleware.cookies and Selmer build their formatters with one at load).
   A zone here is its id; java.time's arithmetic is not carried." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.time.ZoneId"
  {:super "java.lang.Object" :interfaces ["java.io.Serializable"]
   :methods {"getId"    (fn [this] (get this :id))
             "toString" (fn [this] (get this :id))}})

(defn of [id] (i/new-object "java.time.ZoneId" {:id (str id)}))
(defn systemDefault [] (of "UTC"))
