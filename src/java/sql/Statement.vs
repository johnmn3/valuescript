(ns java.sql.Statement
  "java.sql.Statement — the interface and its constants (K6: next.jdbc over the host's SQL family)." {:vs/lang true}
  (:require [vs.interop :as i]))

(def CLOSE_CURRENT_RESULT 1)
(def KEEP_CURRENT_RESULT 2)
(def CLOSE_ALL_RESULTS 3)
(def SUCCESS_NO_INFO -2)
(def EXECUTE_FAILED -3)
(def RETURN_GENERATED_KEYS 1)
(def NO_GENERATED_KEYS 2)

(i/register-class! "java.sql.Statement" {:interfaces ["java.sql.Wrapper" "java.lang.AutoCloseable"]})
