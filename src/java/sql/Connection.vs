(ns java.sql.Connection
  "java.sql.Connection — the interface and its transaction-isolation constants (K6: next.jdbc over the host's SQL
   family; the class the host answers is java.sql.DriverManager's)." {:vs/lang true}
  (:require [vs.interop :as i]))

(def TRANSACTION_NONE 0)
(def TRANSACTION_READ_UNCOMMITTED 1)
(def TRANSACTION_READ_COMMITTED 2)
(def TRANSACTION_REPEATABLE_READ 4)
(def TRANSACTION_SERIALIZABLE 8)

(i/register-class! "java.sql.Connection" {:interfaces ["java.sql.Wrapper" "java.lang.AutoCloseable"]})
