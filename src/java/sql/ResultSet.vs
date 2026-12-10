(ns java.sql.ResultSet
  "java.sql.ResultSet — the interface and its constants (K6: next.jdbc over the host's SQL family)." {:vs/lang true}
  (:require [vs.interop :as i]))

(def FETCH_FORWARD 1000)
(def FETCH_REVERSE 1001)
(def FETCH_UNKNOWN 1002)
(def TYPE_FORWARD_ONLY 1003)
(def TYPE_SCROLL_INSENSITIVE 1004)
(def TYPE_SCROLL_SENSITIVE 1005)
(def CONCUR_READ_ONLY 1007)
(def CONCUR_UPDATABLE 1008)
(def HOLD_CURSORS_OVER_COMMIT 1)
(def CLOSE_CURSORS_AT_COMMIT 2)

(i/register-class! "java.sql.ResultSet" {:interfaces ["java.sql.Wrapper" "java.lang.AutoCloseable"]})
