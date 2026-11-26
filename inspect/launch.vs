(ns vs-inspect-launch
  "inspect/launch.vs — `vs inspect`'s host, in VS (it replaces launch.py): eve's local network and its dashboard.

       vs-aot --host --inherit-env --dir /::/ launch.wasm <vsroot> <dashboard.wasm> [port] [--open]
       (`vs inspect` compiles this and the dashboard, then runs it)

   Starts eve's local network as one child process — `bb net:local --no-open --no-build` from eve's tree
   (VS_INSPECT_EVE, default the eve/ beside <vsroot>): an atom broker and a blob store in that process, three thread
   servers (thread server 0 is also the app host) — reads its ready line for the addresses, the domain and the run's
   API key, then serves the dashboard page (inspect/dashboard.vs on the browser page host: dom.js, worker.js) and
   opens the browser. babashka (`bb`) must be on PATH. The routes are launch.py's, over the browser host's server
   vs.browser.serve (its `handler` answers everything not below, as launch.py's Handler deferred to serve.py's):
     /                   the page (inspect/page.html with the network's settings: window.__INSPECT__)
     /api/topology       every node — pid, url, alive, uptime — and what each one's /health answers
     /api/store          the store's /health
     /api/broker-log     the network's own output (bb net:local's lines)
     POST /api/eval      {code} -> a fresh `vs -e` over it (VS_BIN, else <vsroot>/bin/vs): {rc out err ms}
     POST /api/job       {x} -> eve.thread.probe/who submitted to the thread pool by name: {state ran y ms}
   /api answers only this server's own page (its Host the loopback address, a POST's Origin its own): else 403. The
   JSON is written as launch.py's json.dumps wrote it (vs.browser.serve/py-str), keys in launch.py's order.

   Differences from launch.py, named: the server answers one request at a time (vs.http.net's loop: a /api/eval or
   /api/job holds the others until it answers; launch.py's ThreadingHTTPServer ran them side by side); the network's
   stdout and stderr are two files the log reads in turn (launch.py merged the streams into one pipe), so
   /api/broker-log lists its stdout's lines before its stderr's; the network starts as its own process group
   (`proc-spawn` :session true, as launch.py's start_new_session) and a SIGTERM/SIGHUP/SIGINT of this host stops
   that group (net:local's shutdown hook, then SIGKILL), as launch.py did; this host does not notice the network
   exiting by itself (its nodes read alive false in /api/topology); a /health fetch has no 1.5 s bound; the two
   subprocesses' 120 s bound is coreutils `timeout` (its exit 124 is launch.py's timeout answer); `started` and
   `uptime_s` are written from millisecond clocks; the dashboard server's node names this program, vs/inspect/launch.vs."
  (:require [vs.browser.serve :as serve]
            [vs.http.net :as net]
            [vs.host :as host]
            [java.io.File :as f]
            [java.lang.System :as System]
            [clojure.string :as str]))

(def THREADS 3)

;; a job from the page: eve.thread.probe/who submitted to the :work pool by name, from a member that runs no threads
(def JOB-CLJ "
  (require '[babashka.classpath :as cp] '[clojure.edn :as edn] '[clojure.string :as str])
  (cp/add-classpath (str/join \":\" (map (fn [r] (str (System/getProperty \"user.dir\") \"/\" r))
                                       (cons \"src\" (:bb (edn/read-string (slurp \"hosts.edn\")))))))
  (require '[eve.thread.domain :as dom] '[eve.thread.net :as net] '[eve.thread.probe])
  (let [[e d x] *command-line-args*
        cfg {:endpoint e :domain-id d :api-key (System/getenv \"EVE_API_KEY\")}
        dh (dom/attach! (net/rung cfg \"eve.thread/cell\")
                        {:rid (str \"inspect-\" (System/currentTimeMillis)) :ttl 60000 :requires '[eve.thread.probe]
                         :transports [{:rung :net :endpoint e :domain-id d}]})
        pool (dom/pool dh :work {:threads 0})
        ids (dom/submit-all! pool [['eve.thread.probe/who [(parse-long x)]]])
        [r] (dom/collect dh ids :in-order)]
    (println (pr-str {:state (:state r) :ran (get-in r [:value :ran]) :y (get-in r [:value :y])}))
    (flush)
    (dom/detach! dh)
    (System/exit 0))
")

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
(def -net (atom {}))   ; :id the spawn id, :pid bb's, :out / :err the log files, :ready, :domain, :key

(defn- free-base
  "a port p with p .. p+n-1 all free (the network takes consecutive ports)"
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

(defn- quoted [re s] (map second (re-seq re (or s ""))))

(defn- read-lines!
  "launch.py's _reader over the log so far: the domain and key, the ready line"
  []
  (doseq [line (net-lines)]
    (when-let [m (re-find #"\(domain\s+([^\s,]+)\s*,\s*API key\s+([^\s)]+)\s*\)" line)]
      (swap! -net assoc :domain (nth m 1) :key (nth m 2)))
    (when (str/starts-with? line "{:step :ready")
      (let [k (fn [w] (second (re-find (re-pattern (str ":" w " \"([^\"]+)\"")) line)))
            inner (fn [w] (second (re-find (re-pattern (str ":" w " \\[([^\\]]*)\\]")) line)))]
        (swap! -net assoc :ready
               {:broker (k "broker") :store (k "store") :app (k "app")
                :threads (vec (quoted #"\"(http://[^\"]+)\"" (inner "threads")))
                :pids (mapv parse-long (remove (fn [w] (= w "")) (str/split (or (inner "pids") "") #"\s+")))
                :hosts (vec (quoted #"\"([^\"]+)\"" (inner "hosts")))})))))

(defn- tail-log [n] (str/join "\n" (take-last n (net-lines))))

(defn- start-network!
  "bb net:local, its output in two files; its ready line, or the exit with an error naming its last output"
  [eve tmp me]
  (when-not (some (fn [d] (= 4 (:type (f/-hstat (str d "/bb")))))
                  (remove (fn [d] (= d "")) (str/split (or (System/getenv "PATH") "") #":")))
    (log! "babashka (bb) is not on PATH — the local network runs on it (https://babashka.org)") (System/exit 1))
  (when-not (= 4 (:type (f/-hstat (str eve "/scripts/net-local.clj"))))
    (log! (str "eve's tree is absent (" eve ") — set VS_INSPECT_EVE to it")) (System/exit 1))
  (let [port (free-base (+ 2 THREADS))
        out (str tmp "/net.out") err (str tmp "/net.err")
        id (host/proc-spawn ["bb" "net:local" "--no-open" "--no-build" "--port" (str port) "--threads" (str THREADS)]
                            {:cwd eve :in :null :out :file :out-file out :err :file :err-file err :session true})]
    (swap! -net assoc :id id :out out :err err)
    (let [deadline (+ (now-ms) 600000)]
      (loop []
        (read-lines!)
        (when-not (:pid (deref -net)) (swap! -net assoc :pid (child-pid me "bb")))
        (cond
          (and (:ready (deref -net)) (:key (deref -net))) (:ready (deref -net))
          (and (:pid (deref -net)) (not (pid-alive? (:pid (deref -net)))))
          (let [r (host/proc-wait id)]
            (log! (str "the local network exited (rc " (:exit r) "):\n" (tail-log 30))) (System/exit 1))
          (> (now-ms) deadline)
          (do (log! (str "the local network was not ready in 600 s:\n" (tail-log 30))) (System/exit 1))
          :else (do (host/timer-wait 200) (recur)))))))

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
         "alive" (boolean (and (pid-alive? pid) (or (some? h) (not (:probe n)))))
         "uptime_s" (secs1 (- (now-ms) (:started n))) "program" (:program n) "health" h)))

(defn- topology []
  (let [ids (concat ["server" "broker" "store"] (map (fn [i] (str "t" i)) (range THREADS)))]
    (obj "nodes" (mapv node-state ids) "domain" (:domain (deref -net))
         "started" (raw (str (quot STARTED 1000) "." (subs (str (+ 1000 (rem STARTED 1000))) 1)))
         "edges" (into [["browser" "server"] ["browser" "broker"] ["browser" "store"]]
                       (mapcat (fn [i] [[(str "t" i) "broker"] [(str "t" i) "store"]]) (range THREADS))))))

(defn- tail-bytes [s n] (let [l (.-length s)] (if (> l n) (vs.core/rt-ssub s (- l n) l) s)))

(defn- run-job [eve x]
  (let [r (:ready (deref -net))
        t0 (now-ms)
        p (host/proc-run ["timeout" "120" "bb" "-e" JOB-CLJ (:broker r) (:domain (deref -net)) (str x)]
                         {:cwd eve :in :null :out :capture :err :capture :env {"EVE_API_KEY" (:key (deref -net))}})
        ans (if (= 124 (:exit p))
              [["rc" 124] ["ran" nil] ["err" "timed out after 120 s"]]
              (let [so (str/trim (or (:out p) ""))
                    out (if (= so "") "" (last (str/split so #"\n")))
                    m (re-find #":ran \"([^\"]+)\"" out)
                    y (re-find #":y ([0-9]+)" out)
                    st (re-find #":state :([^\s,}]+)[,} ]" out)]
                [["rc" (:exit p)] ["ran" (when m (second m))] ["y" (when y (raw (second y)))]
                 ["state" (when st (second st))] ["err" (if (= 0 (:exit p)) "" (tail-bytes (or (:err p) "") 2000))]]))]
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
    (let [eve (or (System/getenv "VS_INSPECT_EVE") (str (serve/dirname vsroot) "/eve"))
          me (own-pid)
          tmp (str (or (System/getenv "TMPDIR") "/tmp") "/vs-inspect-" me)
          _ (f/-hmkdir tmp)
          _ (log! "starting eve's local network (bb net:local) ...")
          r (start-network! eve tmp me)
          now (now-ms)
          bb (:pid (deref -net))]
      (reset! -nodes
              (merge {"broker" {:name "atom broker" :kind "broker" :url (:broker r) :pid bb :started now :probe true
                                :program "eve.net.broker (bb net:local)"}
                      "store" {:name "blob store" :kind "store" :url (:store r) :pid bb :started now :probe true
                               :program "eve.net.store (bb net:local)"}}
                     (into {} (map-indexed (fn [i u]
                                             [(str "t" i)
                                              {:name (str "thread server " i (if (= i 0) " · app host" "")) :kind "thread"
                                               :url u :pid (nth (:pids r) i nil) :started now :probe true
                                               :program (str "eve.thread.server (" (nth (:hosts r) i "bb") ")")}])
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
                      (reset! st (handler {:vsroot vsroot :eve eve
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
