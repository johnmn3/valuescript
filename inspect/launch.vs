(ns vs-inspect-launch
  "inspect/launch.vs — `vs inspect`'s host, in VS: the SIMULATOR and its dashboard (INSPECT-SIMULATOR-PLAN U6; John,
   2026-11-26: \"vs inspect is a simulator launcher … pure vs … simulate the CF scenario, with an atom broker, a blob
   broker, and one or more runtimes hosting threads … the inspector is a peer in that network\"). No bb, no Python.

       vs-aot --host --inherit-env --dir /::/ launch.wasm <vsroot> <dashboard.wasm> [port] [--open]
       (`vs inspect` compiles this, the dashboard and the simulator's programs, then runs it)

   Starts the simulator, each node a child of the native host (proc), every one the same program it is on Cloudflare:
     the blob broker      inspect/blob_broker.vs (S3 SigV4 presigned routes, the signature checked)
     the atom broker      atom.broker's broker/main.vs under inspect/cf_sim.vs (Worker + a Coordinator Durable Object
                          per domain, its SQLite through the sql family), bound to the blob broker as its object store
     thread runtimes ×N   inspect/thread_runtime.vs under its own cf_sim (eve.thread.server over the network rung: the
                          thread domain's cell at the broker)
   The programs' paths come from `vs inspect` (VS_INSPECT_CF_SIM, VS_INSPECT_BLOB, VS_INSPECT_THREAD,
   VS_INSPECT_BROKER_WASM, VS_AOT). Then it serves the dashboard page (inspect/dashboard.vs on the browser page host)
   and opens the browser. The routes, over vs.browser.serve:
     /                   the page (inspect/page.html with the simulator's settings: window.__INSPECT__)
     /api/topology       every node — url, alive, uptime — and what each one's /health answers
     /api/store          the blob broker
     /api/broker-log     the simulator's output (the broker's cf_sim)
     POST /api/eval      {code} -> a fresh `vs -e` over it: {rc out err ms}
     POST /api/job       {x} -> eve.thread.probe/who submitted to the :work pool by name, from THIS host as a peer of
                         the thread domain (vs.thread.domain over the network rung): {state ran y ms}
   /api answers only this server's own page (its Host the loopback address, a POST's Origin its own): else 403."
  (:require [vs.browser.serve :as serve]
            [vs.http.net :as net]
            [vs.host :as host]
            [vs.thread.domain :as dom]
            [vs.thread.net :as tnet]
            [vs.thread.probe]
            [java.io.File :as f]
            [java.lang.System :as System]
            [clojure.string :as str]))

(def THREADS 3)

;; a job from the page: eve.thread.probe/who submitted to the :work pool by name, from a member that runs no threads
;; a job from the page runs in this host as a peer of the thread domain (run-job): no external process

(defn- log! [msg] (binding [*out* *err*] (println (str "vs inspect: " msg)) (flush)))
(defn- now-ms [] (System/currentTimeMillis))
(def STARTED (now-ms))

;; ── JSON in launch.py's order: an object is [::obj [k v] …], a number's text [::raw text] ─────────────────────────
(defn obj [& kvs] (into [::obj] (partition 2 kvs)))
(defn- raw [t] [::raw t])

(defn emit
  "the JSON text of x as json.dumps writes it, objects in their given order"
  [x]
  (cond
    (and (vector? x) (= ::obj (first x)))
    (str "{" (str/join ", " (map (fn [[k v]] (str (serve/py-str k) ": " (emit v))) (rest x))) "}")
    (and (vector? x) (= ::raw (first x))) (second x)
    (or (vector? x) (seq? x)) (str "[" (str/join ", " (map emit x)) "]")
    :else (serve/py-json x)))

(defn- secs1
  "seconds from milliseconds, rounded to tenths, as Python prints round(x, 1)"
  [ms]
  (let [t (quot (+ ms 50) 100)] (raw (str (quot t 10) "." (rem t 10)))))

;; an ordered JSON reader (the /health answers and the POST bodies): objects as obj, numbers as their text
(defn- ws [s i] (if (and (< i (.-length s)) (contains? #{32 9 10 13} (.charCodeAt s i))) (recur s (inc i)) i))

(defn- utf8 [cp]
  (cond (< cp 128) (vs.core/rt-byte cp)
        (< cp 2048) (str (vs.core/rt-byte (bit-or 192 (bit-shift-right cp 6))) (vs.core/rt-byte (bit-or 128 (bit-and cp 63))))
        :else (str (vs.core/rt-byte (bit-or 224 (bit-shift-right cp 12)))
                   (vs.core/rt-byte (bit-or 128 (bit-and (bit-shift-right cp 6) 63)))
                   (vs.core/rt-byte (bit-or 128 (bit-and cp 63))))))

;; This reader compares bytes with `.charCodeAt` (not `.charAt`). inspect/launch.vs is not a `vs.*`
;; namespace: the analyzer lowers a user `.charAt` to `nth`, which answers a Character (UP1 A1),
;; so `(= (.charAt s i) "{")` is never true and every object/array/string reads as not JSON.
(defn- jstr [s i]
  (loop [i i out []]
    (let [c (.charCodeAt s i)]
      (cond
        (= c 34) [(apply str out) (inc i)]
        (= c 92) (let [e (.charCodeAt s (inc i))]
                   (if (= e 117)
                     (recur (+ i 6) (conj out (utf8 (reduce (fn [a k] (+ (* 16 a) (str/index-of "0123456789abcdef"
                                                                                                 (str/lower-case (vs.core/rt-byte (.charCodeAt s k))))))
                                                            0 (range (+ i 2) (+ i 6))))))
                     (let [ch (vs.core/rt-byte e)]
                       (recur (+ i 2) (conj out (get {"n" "\n" "t" "\t" "r" "\r" "b" "\b" "f" "\f"} ch ch))))))
        :else (recur (inc i) (conj out (vs.core/rt-byte c)))))))

(defn- jval [s i]
  (let [i (ws s i)
        c (.charCodeAt s i)]
    (cond
      (= c 123) (loop [i (ws s (inc i)) acc [::obj]]
                  (if (= 125 (.charCodeAt s i))
                    [acc (inc i)]
                    (let [[k i] (jstr s (inc (ws s i)))
                          i (ws s i)
                          _ (when-not (= 58 (.charCodeAt s i)) (throw (ex-info "not JSON" {})))
                          [v i] (jval s (inc i))
                          i (ws s i)
                          acc (conj acc [k v])]
                      (cond (= 44 (.charCodeAt s i)) (recur (ws s (inc i)) acc)
                            (= 125 (.charCodeAt s i)) [acc (inc i)]
                            :else (throw (ex-info "not JSON" {}))))))
      (= c 91) (loop [i (ws s (inc i)) acc []]
                  (if (= 93 (.charCodeAt s i))
                    [acc (inc i)]
                    (let [[v i] (jval s i) i (ws s i) acc (conj acc v)]
                      (cond (= 44 (.charCodeAt s i)) (recur (inc i) acc)
                            (= 93 (.charCodeAt s i)) [acc (inc i)]
                            :else (throw (ex-info "not JSON" {}))))))
      (= c 34) (jstr s (inc i))
      (str/starts-with? (vs.core/rt-ssub s i (.-length s)) "true") [true (+ i 4)]
      (str/starts-with? (vs.core/rt-ssub s i (.-length s)) "false") [false (+ i 5)]
      (str/starts-with? (vs.core/rt-ssub s i (.-length s)) "null") [nil (+ i 4)]
      :else (let [m (re-find #"^-?[0-9]+(\.[0-9]+)?([eE][-+]?[0-9]+)?" (vs.core/rt-ssub s i (.-length s)))
                  t (if (vector? m) (first m) m)]
              (if (or (nil? t) (= t "")) (throw (ex-info "not JSON" {})) [(raw t) (+ i (.-length t))])))))

(defn read-json
  "the value of the JSON text s, or ::bad"
  [s]
  (try (let [[v i] (jval s 0)] (if (= (ws s i) (.-length s)) v ::bad))
       (catch Exception e ::bad)))

(defn- jget [o k d] (if (and (vector? o) (= ::obj (first o))) (or (some (fn [[kk v]] (when (= kk k) [v])) (rest o)) [d]) [d]))

;; ── processes, read through /proc ────────────────────────────────────────────────────────────────────────────────
(defn- text [p] (let [r (f/-hread p)] (when-not (number? r) r)))

(defn- stat-of
  "[pid comm state ppid] of /proc/<pid>/stat, or nil"
  [pid]
  (when-let [s (text (str "/proc/" pid "/stat"))]
    (let [a (let [k (.indexOf s "(")] (when (>= k 0) k))       ; byte indexes, as rt-ssub cuts (str/index-of counts
          b (let [k (.lastIndexOf s ")")] (when (>= k 0) k))]   ; UTF-16 units here under B1: a non-ASCII comm broke it)
      (when (and a b)
        (let [rest-f (str/split (str/trim (vs.core/rt-ssub s (inc b) (.-length s))) #" ")]
          [(parse-long (str/trim (vs.core/rt-ssub s 0 a))) (vs.core/rt-ssub s (inc a) b) (first rest-f)
           (parse-long (second rest-f))])))))

(defn- own-pid [] (first (stat-of "self")))

(defn- pid-alive? [pid] (let [st (and pid (stat-of pid))] (and st (not= "Z" (nth st 2)))))

(defn- child-pid
  "the pid of this process's child named `comm`, or nil"
  [me comm]
  (let [ns (let [r (f/-hlist "/proc")] (if (number? r) [] r))]
    (some (fn [n] (when (re-matches #"[0-9]+" n)
                    (let [st (stat-of n)] (when (and st (= me (nth st 3)) (= comm (nth st 1))) (first st)))))
          ns)))

;; ── the network ──────────────────────────────────────────────────────────────────────────────────────────────────
(def -net (atom {}))   ; :ready {:broker :store :threads}, :domain, :key, :ids the spawn ids, :out / :err the logs

(defn- free-base
  "a port p with p .. p+n-1 all free (the simulator takes consecutive ports)"
  [n]
  (loop [tries 50]
    (when (pos? tries)
      (let [l (host/net-listen "127.0.0.1" 0) p (:port l)]
        (host/net-close (:handle l))
        (if (>= (+ p n) 65535)
          (recur (dec tries))
          (let [ok (loop [q p]
                     (if (>= q (+ p n))
                       true
                       (let [h (try (host/net-listen "127.0.0.1" q) (catch Exception e nil))]
                         (if (and h (:handle h)) (do (host/net-close (:handle h)) (recur (inc q))) false))))]
            (if ok p (recur (dec tries)))))))))

(defn- lines-of [p] (let [t (text p)] (if (or (nil? t) (= t "")) [] (str/split t #"\n"))))
(defn- net-lines [] (vec (concat (lines-of (:out (deref -net))) (lines-of (:err (deref -net))))))
(defn- tail-log [n] (str/join "\n" (take-last n (net-lines))))

(defn- need [k]
  (let [v (System/getenv k)]
    (when (or (nil? v) (= v "")) (log! (str k " is not set — `vs inspect` sets it (the simulator's programs)")) (System/exit 2))
    v))

(defn- up?
  "does url answer (any status): the node listens"
  [url]
  (number? (:status (try (host/fetch url {}) (catch Exception e {})))))

(defn- start-network!
  "the simulator: the blob broker, the atom broker under cf_sim, THREADS thread runtimes each under its own cf_sim —
   every one a child of this host (its group: proc-spawn :session), logs in tmp; {:broker :store :threads} once each
   answers, else the exit with an error naming the broker's last output"
  [tmp]
  (let [aot (need "VS_AOT") cf (need "VS_INSPECT_CF_SIM") blob (need "VS_INSPECT_BLOB") thr (need "VS_INSPECT_THREAD")
        brk (need "VS_INSPECT_BROKER_WASM")
        port (free-base (+ 2 THREADS))
        domain "sim"
        key (str "sk_sim_" (now-ms))
        store (str "http://127.0.0.1:" port)
        broker (str "http://127.0.0.1:" (inc port))
        threads (mapv (fn [i] (str "http://127.0.0.1:" (+ port 2 i))) (range THREADS))
        bindings {"EVE_API_KEY" key "TIGRIS_ENDPOINT" store "TIGRIS_BUCKET" "sim" "TIGRIS_ACCESS_KEY_ID" "sim-key"
                  "TIGRIS_SECRET_ACCESS_KEY" (str "sim-secret-" (now-ms)) "TIGRIS_REGION" "auto"}
        out (str tmp "/sim.out") err (str tmp "/sim.err")
        spawn (fn [wasm env o e]
                (host/proc-spawn [aot "--host" "--inherit-env" wasm]
                                 {:in :null :out :file :out-file o :err :file :err-file e :session true
                                  :env (merge bindings env)}))
        ids (into [(spawn blob {"BLOB_PORT" (str port)} (str tmp "/blob.out") (str tmp "/blob.err"))
                   (spawn cf {"SIM_PROGRAM" brk "SIM_PORT" (str (inc port)) "SIM_DIR" tmp} out err)]
                  (map-indexed (fn [i _]
                                 (spawn cf {"SIM_PROGRAM" thr "SIM_PORT" (str (+ port 2 i)) "SIM_DIR" tmp
                                            "SIM_BROKER" broker "SIM_DOMAIN" domain "THREAD_RID" (str "t" i)}
                                        (str tmp "/t" i ".out") (str tmp "/t" i ".err")))
                               threads))]
    (swap! -net assoc :ids ids :out out :err err :domain domain :key key)
    (let [deadline (+ (now-ms) 300000)
          urls (into [(str store "/") (str broker "/health")] (map (fn [u] (str u "/health")) threads))]
      (loop []
        (cond
          (every? up? urls) (swap! -net assoc :ready {:broker broker :store store :threads threads :app nil})
          (> (now-ms) deadline)
          (do (log! (str "the simulator was not up in 300 s:\n" (tail-log 30))) (System/exit 1))
          :else (do (host/timer-wait 300) (recur))))
      (:ready (deref -net)))))

;; ── the answers ──────────────────────────────────────────────────────────────────────────────────────────────────
(defn- health [url]
  (let [r (try (host/fetch (str url "/health") {}) (catch Exception e {:error "fetch"}))]
    (when (and (:status r) (>= (:status r) 200) (< (:status r) 300))
      (let [v (read-json (or (:body r) ""))] (when-not (= v ::bad) v)))))

(def -nodes (atom {}))

(defn- node-state [nid]
  (let [n (get (deref -nodes) nid)
        pid (:pid n)
        h (when (:probe n) (health (str/replace (:url n) #"/+$" "")))]
    (obj "id" nid "name" (:name n) "kind" (:kind n) "url" (:url n) "pid" pid
         "alive" (boolean (and (or (nil? pid) (pid-alive? pid)) (or (some? h) (not (:probe n)))))
         "uptime_s" (secs1 (- (now-ms) (:started n))) "program" (:program n) "health" h)))

(defn- topology []
  (let [ids (concat ["server" "broker" "store"] (map (fn [i] (str "t" i)) (range THREADS)))]
    (obj "nodes" (mapv node-state ids) "domain" (:domain (deref -net))
         "started" (raw (str (quot STARTED 1000) "." (subs (str (+ 1000 (rem STARTED 1000))) 1)))
         "edges" (into [["browser" "server"] ["browser" "broker"] ["browser" "store"]]
                       (mapcat (fn [i] [[(str "t" i) "broker"] [(str "t" i) "store"]]) (range THREADS))))))

(defn- tail-bytes [s n] (let [l (.-length s)] (if (> l n) (vs.core/rt-ssub s (- l n) l) s)))

(defn- run-job
  "eve.thread.probe/who of x, submitted to the :work pool by name from this host as a member that runs no threads (the
   page's job): {rc ran y state err ms x}"
  [_ x]
  (let [r (:ready (deref -net))
        t0 (now-ms)
        ans (try
              (let [cfg {:endpoint (:broker r) :domain-id (:domain (deref -net)) :api-key (:key (deref -net))}
                    dh (dom/attach! (tnet/rung cfg "eve.thread/cell")
                                    {:rid (str "inspect-" (now-ms)) :ttl 60000 :requires '[eve.thread.probe]
                                     :transports [{:rung :net :endpoint (:broker r) :domain-id (:domain (deref -net))}]})
                    pool (dom/pool dh :work {:threads 0})
                    ids (dom/submit-all! pool [['eve.thread.probe/who [x]]])
                    [res] (dom/collect dh ids :in-order)]
                (dom/detach! dh)
                [["rc" 0] ["ran" (get-in res [:value :ran])] ["y" (get-in res [:value :y])]
                 ["state" (when (:state res) (name (:state res)))] ["err" ""]])
              (catch Exception e [["rc" 1] ["ran" nil] ["err" (str (ex-message e))]]))]
    (into [::obj] (concat ans [["ms" (- (now-ms) t0)] ["x" x]]))))

(defn- run-eval [vsroot code]
  (let [t0 (now-ms)
        r (host/proc-run ["timeout" "120" (or (System/getenv "VS_BIN") (str vsroot "/bin/vs")) "-e" code]
                         {:cwd vsroot :in :null :out :capture :err :capture})
        ans (if (= 124 (:exit r))
              [["rc" 124] ["out" ""] ["err" "timed out after 120 s"]]
              [["rc" (:exit r)] ["out" (tail-bytes (or (:out r) "") 8000)] ["err" (tail-bytes (or (:err r) "") 4000)]])]
    (into [::obj] (conj ans ["ms" (- (now-ms) t0)]))))

(defn- int-of
  "Python's int() of a JSON value, or nil where it raises"
  [v]
  (cond
    (and (vector? v) (= ::raw (first v)))
    (let [t (second v)] (if (re-find #"[.eE]" t) (long (parse-double t)) (parse-long t)))
    (true? v) 1
    (false? v) 0
    (string? v) (let [t (str/trim v)] (when (re-matches #"[+-]?[0-9]+" t) (parse-long (str/replace t #"^\+" ""))))
    :else nil))

(defn- answer [code body]
  (serve/with-isolation {:status code :headers [["Content-Type" "application/json"] ["Content-Length" (str (.-length body))]]
                         :body body}))
(defn- janswer ([x] (answer 200 (emit x))) ([code x] (answer code (emit x))))

(defn- own? [req]
  (and (contains? (deref serve/-hosts) (get (:headers req) "host" ""))
       (let [o (get (:headers req) "origin")] (or (nil? o) (contains? (deref serve/-origins) o)))))

(defn handler [st]
  (let [inner (serve/handler (:serve st))]
    (fn [req]
      (let [route (first (str/split (:uri req) #"\?"))]
        (case (:method req)
          "GET"
          (cond
            (contains? #{"/" "/index.html"} route)
            (let [page (str/replace (or (text (str (:vsroot st) "/inspect/page.html")) "") "/*INSPECT-CONFIG*/"
                                    (str "window.__INSPECT__ = " (emit (:config st)) ";"))]
              (serve/with-isolation {:status 200 :headers [["Content-Type" "text/html; charset=utf-8"]
                                                           ["Content-Length" (str (.-length page))]] :body page}))
            (str/starts-with? route "/api/")
            (cond
              (not (own? req)) (janswer 403 (obj "error" "not this server's page"))
              (= route "/api/topology") (janswer (topology))
              (= route "/api/store") (janswer (obj "health" (health (:store (:ready (deref -net)))) "objects" [] "log" []))
              (= route "/api/broker-log") (janswer (obj "lines" (vec (take-last 80 (take-last 400 (net-lines))))))
              :else (janswer 404 (obj "error" "no such route")))
            :else (inner req))
          "POST"
          (if-not (contains? #{"/api/eval" "/api/job"} route)
            (inner req)
            (if-not (own? req)
              (janswer 403 (obj "error" "not this server's page"))
              (let [b (or (:body req) "")
                    v (read-json (if (= b "") "{}" b))]
                (cond
                  (= v ::bad) (janswer 400 (obj "error" "not JSON"))
                  (= route "/api/job")
                  (let [x (int-of (first (jget v "x" (raw "7"))))]
                    (if (nil? x) (janswer 400 (obj "error" "x is not an integer")) (janswer (run-job (:eve st) x))))
                  :else (let [c (first (jget v "code" ""))]
                          (janswer (run-eval (:vsroot st) (if (string? c) c (emit c)))))))))
          (inner req))))))

(defn main [argv]
  (let [want-open (some (fn [a] (= a "--open")) argv)
        args (vec (remove (fn [a] (= a "--open")) argv))
        [vsroot program port] args]
    (when-not (<= 2 (count args) 3)
      (log! "usage: launch.wasm <vsroot> <dashboard.wasm> [port] [--open]") (System/exit 2))
    (let [me (own-pid)
          tmp (str (or (System/getenv "TMPDIR") "/tmp") "/vs-inspect-" me)
          _ (f/-hmkdir tmp)
          _ (log! "starting the simulator (blob broker, atom broker, thread runtimes) ...")
          r (start-network! tmp)
          now (now-ms)]
      (reset! -nodes
              (merge {"broker" {:name "atom broker" :kind "broker" :url (:broker r) :started now :probe true
                                :program "atom.broker broker/main.vs (Worker + Coordinator) under inspect/cf_sim.vs"}
                      "store" {:name "blob broker" :kind "store" :url (:store r) :started now :probe false
                               :program "inspect/blob_broker.vs"}}
                     (into {} (map-indexed (fn [i u]
                                             [(str "t" i)
                                              {:name (str "thread runtime " i) :kind "thread" :url u :started now :probe true
                                               :program "inspect/thread_runtime.vs (eve.thread.server) under inspect/cf_sim.vs"}])
                                           (:threads r)))))
      (let [st (atom nil)]
        (net/serve (fn [req] ((deref st) req))
                   {:host "127.0.0.1"
                    :port (if port (parse-long port) 0)
                    :on-listen
                    (fn [p]
                      (let [hosts #{(str "127.0.0.1:" p) (str "localhost:" p)}]
                        (reset! serve/-hosts hosts)
                        (reset! serve/-origins (set (map (fn [h] (str "http://" h)) hosts))))
                      (swap! -nodes assoc "server" {:name "dashboard server" :kind "server" :url (str "http://127.0.0.1:" p "/")
                                                    :pid me :started STARTED :program "vs/inspect/launch.vs"})
                      (reset! st (handler {:vsroot vsroot :eve nil
                                           :serve {:root (str vsroot "/term/hosts/browser") :program program}
                                           :config (obj "broker" (:broker r) "store" (:store r) "apiKey" (:key (deref -net))
                                                        "domain" (:domain (deref -net)) "server" (str "http://127.0.0.1:" p)
                                                        "threads" (:threads r) "app" (:app r))}))
                      (let [url (str "http://127.0.0.1:" p "/")]
                        (println (str "vs inspect: " url "  (broker " (:broker r) ", store " (:store r) ", thread servers "
                                      (str/join " " (:threads r)) ")"))
                        (flush)
                        (when want-open (serve/open-page! url))))})
        0))))

(main *command-line-args*)
