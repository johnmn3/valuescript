(ns pipe-probe (:require [vs.host :as h]))
(let [c (h/proc-open ["cat"] {:in :pipe :out :pipe})]
  (h/net-write (:in c) "line one\n" :text)
  (println "read1" (pr-str (h/net-read (:out c) 4096 :text)))
  (h/net-write (:in c) "héllo two\n" :text)
  (println "read2" (pr-str (h/net-read (:out c) 4096 :text)))
  (h/net-close (:in c))
  (println "eof" (pr-str (h/net-read (:out c) 4096 :text)))
  (println "exit" (:exit (h/proc-wait (:id c)))))
(let [c (h/proc-open ["sleep" "30"] {})]
  (h/proc-kill (:id c))
  (println "killed" (:exit (h/proc-wait (:id c)))))
