(ns java.sql.Timestamp
  "java.sql.Timestamp — the statics next.jdbc's date-time parameters call (K6). The host's SQL family stores a
   timestamp as its text: from / valueOf answer the argument's string, which a statement binds as TEXT." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn from [instant] (str instant))
(defn valueOf [x] (str x))
