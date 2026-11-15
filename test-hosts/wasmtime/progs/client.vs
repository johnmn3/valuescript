(ns client
  "L18 C2 program: connect to 127.0.0.1:$ECHO_PORT, send a line, print the reply line."
  (:require [vs.host :as host]))

(let [c (host/net-connect "127.0.0.1" (parse-long (System/getenv "ECHO_PORT")))]
  (host/net-write c "hello from the program\n" :text)
  (println (str "reply:" (clojure.string/trim (host/net-read c 4096 :text))))
  (host/net-close c))
