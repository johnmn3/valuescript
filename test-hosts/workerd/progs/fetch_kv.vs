(ns fetch-kv
  "L18 C11 program: inside a Worker, one request makes three asynchronous host calls — an outbound fetch ($PEER_URL),
   a KV put and get, and a Durable Object stub call — and answers all three results in one JSON response. The DO
   stub's target is this same program running as the object: it answers GET /do-target. The KV put is then listed
   through vs.cf.kv's client (connect's `list`: the page the facade builds from the host's answer)."
  (:require [vs.http.server :as server]
            [vs.host :as host]
            [vs.cf.kv :as kv]
            [vs.cljs.json :as json]))

(defn handler [req]
  (if (= "/do-target" (:uri req))
    {:status 200 :headers {"content-type" "text/plain"} :body "the object answers"}
    (let [f (host/fetch (System/getenv "PEER_URL"))
          _ (host/kv-put "greeting" "hello kv")
          v (host/kv-get "greeting")
          l ((get (kv/connect nil "") "list") {"prefix" "gree" "limit" 3})
          d (host/do-fetch "PROGRAM_DO" "obj" "https://do/do-target")]
      {:status 200
       :headers {"content-type" "application/json"}
       :body (json/write-str {:fetch (:body f) :fetch-status (:status f) :kv v :list {:names (mapv (fn [k] (get k ":name")) (get l ":keys")) :complete (get l ":list-complete")} :do (:body d) :do-status (:status d)})})))

(server/serve handler)
