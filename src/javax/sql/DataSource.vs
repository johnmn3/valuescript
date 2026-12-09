(ns javax.sql.DataSource
  "javax.sql.DataSource — the interface next.jdbc reifies (K6)." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "javax.sql.DataSource" {:interfaces ["java.sql.Wrapper"]})
