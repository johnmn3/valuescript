(ns fetch-kv
  "L18 C11 program: inside a Worker, one request makes three asynchronous host calls — an outbound fetch ($PEER_URL),
   a KV put and get, and a Durable Object stub call — and answers all three results in one JSON response. The DO
   stub's target is this same program running as the object: it answers GET /do-target. The KV put is then listed
   through vs.cf.kv's client (connect's `list`: the page the facade builds from the host's answer). U1: the peer's
   /bytes256 fetched :as :bytes, and the same bytes POSTed to its /echo as a binary body — each `status|binary?|count|=`."
  (:require [vs.http-server :as server]
            [vs.host :as host]
            [vs.cf.kv :as kv]
            [vs.cljs.json :as json]))

(def all-bytes (apply binary (range 256)))

(defn- bytes-line [r]
  (str (:status r) "|" (binary? (:body r)) "|" (count (:body r)) "|" (= (:body r) all-bytes)))

(defn handler [req]
  (if (= "/do-target" (:uri req))
    {:status 200 :headers {"content-type" "text/plain"} :body "the object answers"}
    (let [f (host/fetch (System/getenv "PEER_URL"))
          _ (host/kv-put "greeting" "hello kv")
          v (host/kv-get "greeting")
          l ((get (kv/connect nil "") "list") {"prefix" "gree" "limit" 3})
          d (host/do-fetch "PROGRAM_DO" "obj" "https://do/do-target")
          peer (clojure.string/replace (System/getenv "PEER_URL") "/hello" "")
          bg (host/fetch (str peer "/bytes256") {:as :bytes})
          bp (host/fetch (str peer "/echo") {:method "POST" :body all-bytes :as :bytes})]
      {:status 200
       :headers {"content-type" "application/json"}
       :body (json/write-str {:fetch (:body f) :fetch-status (:status f) :kv v :list {:names (mapv (fn [k] (get k ":name")) (get l ":keys")) :complete (get l ":list-complete")} :do (:body d) :do-status (:status d)
                              :bytes-get (bytes-line bg) :bytes-post (bytes-line bp)})})))

(server/serve handler)
