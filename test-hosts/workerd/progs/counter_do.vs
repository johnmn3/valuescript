(ns counter-do
  "L18 C9 program: a Durable Object bundle is ONE program that answers in two roles, told apart by VS_HOST. As the
   entry Worker (cloudflare-worker) it decides which object serves a request — here the one named \"main\" — and forwards
   the request with host/do-fetch; as the object (cloudflare-do) every request answers the count of requests this OBJECT
   has seen: an atom in the program, persisted to the object's SQLite storage (sql family) so a restarted object, or a
   fresh program after a trap, re-reads it. GET /row: a sql round trip (create table, insert, select) answered as JSON.
   GET /alarm/<ms>: waits that long through the host's timer (over 30 s: the object's alarm). GET /arm/<ms>: sets the
   object's own alarm (vs.cf.worker/set-alarm!); when it is due the wrapper delivers POST vs.cf.worker/ALARM-PATH, which
   counts it (in sql, like the count); GET /alarms answers how many arrived. GET /census: the allocator's used blocks per
   class (vs.core/get-slab-census, classes 0-15, as a JSON array) — the memory soak's probe (do_test.py DO_MEM_CENSUS=1;
   A1). GET /trap: overflows the stack past the
   handler's catch (a wasm trap) — the host answers 500 and starts a new program."
  (:require [vs.http-server :as server]
            [vs.host :as host]
            [vs.cf.worker :as cf]
            [vs.cljs.json :as json]))

(def n (atom 0))

(defn load! []
  (host/sql-exec "CREATE TABLE IF NOT EXISTS counter (id INTEGER PRIMARY KEY, n INTEGER)")
  (let [rows (host/sql-exec "SELECT n FROM counter WHERE id = 1")]
    (reset! n (if (seq rows) (long (get (first rows) "n")) 0))))

(defn bump! []
  (swap! n inc)
  (host/sql-exec "INSERT INTO counter (id, n) VALUES (1, ?) ON CONFLICT(id) DO UPDATE SET n = excluded.n" [(deref n)])
  (deref n))

(defn alarms []
  (host/sql-exec "CREATE TABLE IF NOT EXISTS alarms (id INTEGER PRIMARY KEY, n INTEGER)")
  (let [rows (host/sql-exec "SELECT n FROM alarms WHERE id = 1")]
    (if (seq rows) (long (get (first rows) "n")) 0)))

(defn alarmed! []
  (let [k (inc (alarms))]
    (host/sql-exec "INSERT INTO alarms (id, n) VALUES (1, ?) ON CONFLICT(id) DO UPDATE SET n = excluded.n" [k])
    k))

(defn- text [s] {:status 200 :headers {"content-type" "text/plain"} :body s})

(defn- boom [k] (+ 1 (boom (inc k))))      ; no tail call: the stack runs out, which is a trap and not a throw

(defn do-handler [req]
  (let [uri (:uri req)]
    (cond
      (= "/trap" uri) (boom 0)
      ;; GET /alarm/<ms>: a wait the host cannot hold in the request (over 30 s) is the object's alarm
      (clojure.string/starts-with? uri "/alarm/")
      (let [ms (parse-long (subs uri 7))]
        (host/timer-wait ms)
        {:status 200 :headers {"content-type" "text/plain"} :body (str "alarmed " ms)})
      (clojure.string/starts-with? uri "/arm/")
      (let [ms (parse-long (subs uri 5))]
        (cf/set-alarm! ms)
        (text (str "armed " ms)))
      (= cf/ALARM-PATH uri) (text (str "alarm " (alarmed!)))
      (= "/alarms" uri) (text (str (alarms)))
      (= "/census" uri)
      {:status 200 :headers {"content-type" "application/json"}
       :body (json/write-str (mapv (fn [r] (:usedBlocks r)) (vs.core/get-slab-census)))}
      (= "/row" uri)
      (do (host/sql-exec "CREATE TABLE IF NOT EXISTS notes (id INTEGER PRIMARY KEY, body TEXT)")
          (host/sql-exec "INSERT INTO notes (body) VALUES (?)" ["hello row"])
          {:status 200 :headers {"content-type" "application/json"}
           :body (json/write-str (host/sql-exec "SELECT id, body FROM notes ORDER BY id DESC LIMIT 1"))})
      :else {:status 200 :headers {"content-type" "text/plain"} :body (str (bump!))})))

(defn forward
  "the entry Worker's handler: the object that serves a request is chosen here, the request is sent to it, its answer returned"
  [req]
  (let [body (:body req)
        r (host/do-fetch "PROGRAM_DO" "main" (:href req)
                         {:method (clojure.string/upper-case (name (:request-method req)))
                          :headers (select-keys (:headers req) ["content-type"])
                          :body (when (not= "" body) body)})]
    {:status (:status r) :headers (:headers r) :body (:body r)}))

(if (= "cloudflare-do" (host/host-name))
  (do (load!) (server/serve do-handler))
  (server/serve forward))
