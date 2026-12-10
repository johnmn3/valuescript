(ns java.sql.ParameterMetaData
  "java.sql.ParameterMetaData — the interface's constants (K6: next.jdbc over the host's SQL family)." {:vs/lang true}
  (:require [vs.interop :as i]))

(def parameterNoNulls 0)
(def parameterNullable 1)
(def parameterNullableUnknown 2)
(def parameterModeUnknown 0)
(def parameterModeIn 1)
(def parameterModeInOut 2)
(def parameterModeOut 4)

(i/register-class! "java.sql.ParameterMetaData" {:interfaces ["java.sql.Wrapper"]})
