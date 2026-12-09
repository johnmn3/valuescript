(ns fetch-prog
  "L18 C4 program: vs.host/fetch against a local fixture ($FIXTURE_PORT) and a refused port ($REFUSED_PORT). Prints one
   line per case so the driver can check status, one header, the body, and that a refusal is an answer, not a trap."
  (:require [vs.host :as host]))

(def base (str "http://127.0.0.1:" (System/getenv "FIXTURE_PORT")))

(let [g (host/fetch (str base "/hello"))]
  (println (str "get:" (:status g) "|" (get (:headers g) "x-fixture") "|" (:body g))))

(let [p (host/fetch (str base "/echo")
                    {:method "POST" :headers {"content-type" "text/plain"} :body "posted body"})]
  (println (str "post:" (:status p) "|" (:body p))))

(let [m (host/fetch (str base "/missing"))]
  (println (str "missing:" (:status m))))

(let [r (host/fetch (str "http://127.0.0.1:" (System/getenv "REFUSED_PORT") "/"))]
  (println (str "refused:" (if (contains? r :error) "error" "no-error") "|" (contains? r :status))))

;; U1 — bytes cross as bytes: the body as a binary (:as :bytes), a binary body sent as its raw bytes
(def all-bytes (apply binary (range 256)))

(let [g (host/fetch (str base "/bytes256") {:as :bytes})
      b (:body g)]
  (println (str "bytes-get:" (:status g) "|" (binary? b) "|" (count b) "|" (= b all-bytes))))

(let [p (host/fetch (str base "/echo") {:method "POST" :headers {"content-type" "application/octet-stream"}
                                        :body all-bytes :as :bytes})
      b (:body p)]
  (println (str "bytes-post:" (:status p) "|" (binary? b) "|" (count b) "|" (= b all-bytes))))
