(ns java.sql.PreparedStatement
  "java.sql.PreparedStatement — the interface (K6: next.jdbc over the host's SQL family)." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.sql.PreparedStatement" {:interfaces ["java.sql.Statement"]})
