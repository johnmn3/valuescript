(ns java.sql.Clob
  "java.sql.Clob — the interface (K6: the host's SQL family answers TEXT as a string, never a Clob)."
  (:require [vs.interop :as i]))

(i/register-class! "java.sql.Clob" {:interfaces []})
