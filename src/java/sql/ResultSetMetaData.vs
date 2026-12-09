(ns java.sql.ResultSetMetaData
  "java.sql.ResultSetMetaData — the interface and its constants (K6: next.jdbc over the host's SQL family)." {:vs/lang true}
  (:require [vs.interop :as i]))

(def columnNoNulls 0)
(def columnNullable 1)
(def columnNullableUnknown 2)

(i/register-class! "java.sql.ResultSetMetaData" {:interfaces ["java.sql.Wrapper"]})
