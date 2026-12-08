(ns d1-rows
  "GAPS H3 program: the `d1` family over a D1 binding (DB), through vs.cf.d1, in both Cloudflare roles. As the entry
   Worker (cloudflare-worker) it serves the routes itself; GET /do/<route> forwards to the object named \"main\" (the
   same program as the Durable Object, cloudflare-do), which serves <route> over the same binding — so the Worker's and
   the object's wrappers both serve the family. Every answer is JSON.
     /setup    a batch (one transaction): drop, create, three inserts (one with a BLOB) — each statement's changes
     /write    execute: an insert with parameters (a string, nil) and an update — {:changes :last-id} each
     /read     query (every row, in id order), query-one (a row by a parameter), query-one of no row, first-row
     /missing  a call on a binding the host does not hold — the error's message"
  (:require [vs.http-server :as server]
            [vs.host :as host]
            [vs.cf.d1 :as d1]
            [vs.cljs.json :as json]))

(def db (d1/connect nil "DB"))

(defn- row-out [r] (when r (into {} (map (fn [[k v]] [(name k) v])) r)))

(defn- answer [x] {:status 200 :headers {"content-type" "application/json"} :body (json/write-str x)})

(defn- route [uri]
  (case uri
    "/setup"
    (answer (mapv :changes
                  (d1/batch db [["DROP TABLE IF EXISTS t" []]
                                ["CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT, n INTEGER, b BLOB)" []]
                                ["INSERT INTO t (id, name, n) VALUES (?, ?, ?)" [1 "alice" 3]]
                                ["INSERT INTO t (id, name, n) VALUES (?, ?, ?)" [2 "bob" 5]]
                                ["INSERT INTO t (id, name, n, b) VALUES (3, 'carol', 7, X'0102ff')" []]])))
    "/write"
    (let [a (d1/execute db "INSERT INTO t (name, n) VALUES (?, ?)" ["dave" nil])
          b (d1/execute db "UPDATE t SET n = n + 1 WHERE n IS NOT NULL" [])]
      (answer {"insert" {"changes" (:changes a) "last-id" (:last-id a)}
               "update" {"changes" (:changes b)}}))
    "/read"
    (answer {"all" (mapv row-out (d1/query db "SELECT id, name, n, b FROM t ORDER BY id" []))
             "one" (row-out (d1/query-one db "SELECT id, name FROM t WHERE name = ?" ["bob"]))
             "none" (row-out (d1/query-one db "SELECT id FROM t WHERE name = ?" ["nobody"]))
             "first" (row-out (d1/first-row db "SELECT count(*) AS c FROM t"))})
    "/missing"
    (answer {"error" (try (d1/query (d1/connect nil "NOPE") "SELECT 1" []) "no error"
                          (catch :default e (ex-message e)))})
    {:status 404 :headers {"content-type" "text/plain"} :body (str "no route " uri)}))

(defn handler [req]
  (let [uri (:uri req)]
    (if (and (= "cloudflare-worker" (host/host-name)) (clojure.string/starts-with? uri "/do/"))
      (let [r (host/do-fetch "PROGRAM_DO" "main" (str "https://do" (subs uri 3)))]
        {:status (:status r) :headers {"content-type" "application/json"} :body (:body r)})
      (route uri))))

(server/serve handler)
