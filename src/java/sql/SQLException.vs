(ns java.sql.SQLException
  "java.sql.SQLException — a database access error (K6: next.jdbc over the host's SQL family). Throwable's constructors
   are vs.interop's generic ones." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.sql.SQLException" {:super "java.lang.Exception" :interfaces []})
(i/register-class! "java.sql.SQLFeatureNotSupportedException" {:super "java.sql.SQLException" :interfaces []})
(i/register-class! "java.sql.BatchUpdateException" {:super "java.sql.SQLException" :interfaces []})
