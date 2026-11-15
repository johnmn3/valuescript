(ns echo-server
  "L18 C2 program: listen on port 0, print the port, echo each connection's bytes (base64 passthrough, so any byte
   survives). Many connections at once: one accept and one read per live connection are in flight together and
   whichever the host answers first is served (vs.host/await-any!)."
  (:require [vs.host :as host]))

(defn serve [lh]
  (loop [acc (host/net-accept-request lh)
         reads {}]                                  ; read request id -> connection handle
    (let [pair (host/await-any! (cons acc (keys reads)))
          rid (first pair)
          m (second pair)]
      (if (= rid acc)
        (let [c (long (host/value-of m))]
          (recur (host/net-accept-request lh) (assoc reads (host/net-read-request c 65536 :b64) c)))
        (let [c (get reads rid)
              v (host/value-of m)]
          (if (get v "eof")
            (do (host/net-close c) (recur acc (dissoc reads rid)))
            (do (host/net-write c (get v "data") :b64)
                (recur acc (assoc (dissoc reads rid) (host/net-read-request c 65536 :b64) c)))))))))

(let [l (host/net-listen 0)]
  (println (:port l))
  (serve (:handle l)))
