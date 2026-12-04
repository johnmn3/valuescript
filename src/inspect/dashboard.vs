(ns vs.inspect.dashboard
  "`vs inspect`'s page: the simulator (vs/inspect/launch.vs) as a live map, on the browser page host (dom.js) in
   its Web Worker, rendered with reagami (vs/src/reagami/core.vs).

   The nodes: this browser (the page itself), the dashboard server (launch.vs), the simulator's atom broker and blob
   broker, three thread runtimes, and the domain's atoms under the broker. Every 2 s the page asks the server for the processes it started (/api/topology), the broker
   for /health, and the broker for each atom's root and epoch (a deref, its lease released); each answer's time is the
   node's latency, each failure a red node. Selecting a node shows what it holds: the store's PUT count, a thread
   server's pool and jobs, the network's own output, an atom's value. The atoms are real: `swap!` runs the network atom
   from this page (presign, PUT direct to the store, cas-root), and the store counts the PUTs. The console runs a fresh
   `vs -e` on the server.

   A pool job (eve.thread.probe/who, submitted by name through the server) lights the thread server that ran it.

   The settings come from window.__INSPECT__ {broker store apiKey domain server threads app}."
  (:require [clojure.string :as str]
            [reagami.core :as r]
            [vs.cljs :as j]
            [vs.cljs.json :as json]
            [vs.dom :as dom]
            [vs.host :as host]
            [vs.base.net.wire :as coord]
            [vs.atom :as va]))

(def POLL-MS 2000)
(def ATOMS ["counter" "app-state"])

(defn- now [] (j/now-ms))

(def -cfg (atom {}))
(def -st (atom {:selected "browser" :topology nil :health {} :atoms {} :log [] :counts {} :store nil
                :broker-log [] :code "(map inc [1 2 3])" :eval nil :started 0 :agent nil :ready false :job nil :jobs 0}))

(defn- read-config! []
  (let [c (or (j/to-clj (j/global "__INSPECT__")) {})]
    (reset! -cfg {:broker (get c "broker") :store (get c "store") :api-key (get c "apiKey")
                  :domain (get c "domain") :server (get c "server") :threads (or (get c "threads") [])})))

(defn- atom-cfg [id]
  (let [c (deref -cfg)]
    {:endpoint (:broker c) :domain-id (:domain c) :atom-id id :api-key (:api-key c)}))

;; ── the operations log: every request this page makes, timed ──────────────────────────────────────────────────────
(defn- note! [what ok ms detail]
  (swap! -st (fn [s]
               (-> s
                   (assoc :log (vec (take-last 40 (conj (:log s) {:at (now) :what what :ok ok :ms ms :detail detail}))))
                   (assoc-in [:counts what] (inc (get-in s [:counts what] 0)))))))

(defn- timed
  "f's value, the call noted under `what` with its time; nil (and a red row) when it throws"
  [what f]
  (let [t0 (now)]
    (try
      (let [v (f)]
        (note! what true (- (now) t0) nil)
        v)
      (catch :default e
        (note! what false (- (now) t0) (str (or (ex-message e) e)))
        nil))))

(defn- get-json [url]
  (let [res (host/fetch url {})]
    (if (= 200 (:status res))
      (json/read-str (:body res))
      (throw (ex-info (str "HTTP " (or (:status res) (:error res)) " " url) {})))))

;; ── the reads ─────────────────────────────────────────────────────────────────────────────────────────────────────
(defn- probe! [id url]
  (let [t0 (now)
        res (host/fetch url {})
        ms (- (now) t0)
        ok (some? (:status res))]
    (swap! -st assoc-in [:health id] {:ok ok :status (:status res) :ms ms :at (now)})
    (note! (str id " " url) ok ms (when-not ok (:error res)))))

(defn- topology! []
  (let [t (timed "GET /api/topology" (fn [] (get-json "/api/topology")))]
    (swap! -st assoc :topology t)))

(defn- atom-meta! [id]
  (let [cfg (atom-cfg id)
        t0 (now)
        dr (try (coord/deref-atom cfg) (catch :default e {:error (str (or (ex-message e) e))}))
        ms (- (now) t0)]
    (when-let [l (:lease-id dr)] (try (coord/release-reader cfg l) (catch :default _ nil)))
    (note! (str "deref " id) (nil? (:error dr)) ms (:error dr))
    (swap! -st assoc-in [:atoms id :meta] {:epoch (:epoch dr) :root-key (:root-key dr) :ms ms :error (:error dr)})))

(defn- atom-at
  "the broker's atom a cfg names, as an ordinary atom (vs.atom/at: the core's deref / swap! / reset! on it)"
  [c]
  (va/at {:rung :net :endpoint (:endpoint c) :domain-id (:domain-id c) :name (:atom-id c) :api-key (:api-key c)}))

(defn- atom-value! [id]
  (let [a (atom-at (atom-cfg id))
        v (timed (str "value " id) (fn [] (try (deref a) (finally (va/release! a)))))]
    (swap! -st assoc-in [:atoms id :value] v)))

(defn- details! []
  (let [sel (:selected (deref -st))]
    (cond
      (= sel "store") (swap! -st assoc :store (timed "GET /api/store" (fn [] (get-json "/api/store"))))
      (= sel "broker") (swap! -st assoc :broker-log (get (timed "GET /api/broker-log" (fn [] (get-json "/api/broker-log")))
                                                         "lines" []))
      (str/starts-with? sel "atom:") (atom-value! (subs sel 5))
      :else nil)))

(declare render!)

(defn- refresh! []
  (let [c (deref -cfg)]
    (topology!)
    (probe! "broker" (str (:broker c) "/health"))
    (doseq [id ATOMS] (atom-meta! id))
    (details!)
    (render!)))

;; ── the actions ───────────────────────────────────────────────────────────────────────────────────────────────────
(defn- ensure-atoms! []
  (doseq [id ATOMS] (timed (str "create " id) (fn [] (coord/create-atom (atom-cfg id)))))
  (let [a (atom-at (atom-cfg "counter"))]
    (timed "init counter" (fn [] (try (when (empty? (deref a)) (reset! a {:n 0})) (finally (va/release! a))))))
  (let [a (atom-at (atom-cfg "app-state"))]
    (timed "swap! app-state"
           (fn [] (try (swap! a (fn [v] (-> v
                                               (assoc :boots (inc (get v :boots 0)))
                                               (assoc :last-boot (now))
                                               (assoc :page "vs inspect"))))
                       (finally (va/release! a)))))))

(defn- swap-counter! []
  (let [a (atom-at (atom-cfg "counter"))]
    (timed "swap! counter" (fn [] (try (swap! a (fn [v] (assoc v :n (inc (get v :n 0))))) (finally (va/release! a))))))
  (refresh!))

(defn- run-job! []
  (let [k (inc (:jobs (deref -st)))
        res (timed "POST /api/job"
                   (fn [] (let [x (host/fetch "/api/job" {:method "POST" :headers {"content-type" "application/json"}
                                                          :body (json/write-str {"x" k})})]
                            (json/read-str (:body x)))))]
    (swap! -st assoc :job res :jobs k)
    (refresh!)))

(defn- select! [id]
  (swap! -st assoc :selected id)
  (details!)
  (render!))

(defn- eval! []
  (let [code (:code (deref -st))
        res (timed "POST /api/eval"
                   (fn [] (let [x (host/fetch "/api/eval" {:method "POST" :headers {"content-type" "application/json"}
                                                           :body (json/write-str {"code" code})})]
                            (json/read-str (:body x)))))]
    (swap! -st assoc :eval res)
    (render!)))

;; ── the view ──────────────────────────────────────────────────────────────────────────────────────────────────────
(def W 170)
(def H 58)
(def THREADS ["t0" "t1" "t2"])
(def LAYOUT {"server" [20 40] "browser" [20 190] "broker" [330 190] "store" [640 190]
             "t0" [140 480] "t1" [380 480] "t2" [620 480]})

(defn- atom-pos [i] [(+ 245 (* i 190)) 330])

(defn- topo-node [s id]
  (first (filter (fn [n] (= id (get n "id"))) (get (:topology s) "nodes"))))

(defn- clip [k n] (if (and (string? k) (> (count k) n)) (str (subs k 0 n) "…") (str k)))

(defn- status
  "a node's :up / :down / :unknown and its subtitle"
  [s id]
  (let [tn (topo-node s id)
        h (get-in s [:health id])]
    (cond
      (= id "browser") [:up "this page · Web Worker"]
      (= id "server") (if (:topology s) [:up (clip (get tn "url") 26)] [:down "no answer"])
      (= id "broker") (let [errs (keep (fn [a] (get-in s [:atoms a :meta :error])) ATOMS)]
                        (cond (nil? h) [:unknown "…"]
                              (not (and (:ok h) (= 200 (:status h)))) [:down (str "/health " (or (:status h) "failed"))]
                              (seq errs) [:down "deref failed"]
                              :else [:up (str "/health " (:ms h) " ms")]))
      (= id "store") (cond (nil? tn) [:unknown "…"]
                           (get tn "alive") [:up (str (get-in tn ["health" "puts"]) " PUTs")]
                           :else [:down "stopped"])
      (str/starts-with? id "t") (cond (nil? tn) [:unknown "…"]
                                      (get tn "alive") [:up (str "pool " (get-in tn ["health" "pool"]) " · "
                                                                 (get-in tn ["health" "jobs"]) " jobs")]
                                      :else [:down "stopped"])
      :else [:unknown ""])))

(def FILL {:up "#12361d" :down "#3d1416" :unknown "#1f2430"})
(def DOT {:up "#3fb950" :down "#f85149" :unknown "#6e7681"})
(def NAMES {"browser" "browser" "server" "dashboard server" "broker" "atom broker" "store" "blob store"
            "t0" "thread 0 · app host" "t1" "thread server 1" "t2" "thread server 2"})

(defn- box [s id x y title sub st]
  [:g {:class (if (= id (:selected s)) "node sel" "node") :on-click (fn [_] (select! id))}
   [:rect (merge {:x x :y y :width W :height H :rx 8 :fill (get FILL st)}
                 (when (= id (get (:job s) "ran")) {:stroke "#d29922" :stroke-width 3}))]
   [:circle {:cx (+ x 14) :cy (+ y 18) :r 5 :fill (get DOT st)}]
   [:text {:x (+ x 26) :y (+ y 22)} title]
   [:text {:class "small" :x (+ x 12) :y (+ y 44)} sub]])

(defn- center [[x y]] [(+ x (/ W 2)) (+ y (/ H 2))])

(defn- edge [a b label]
  (let [[x1 y1] (center a) [x2 y2] (center b)]
    [:g {:class "edge"}
     [:line {:x1 x1 :y1 y1 :x2 x2 :y2 y2}]
     [:text {:x (/ (+ x1 x2) 2) :y (- (/ (+ y1 y2) 2) 5) :text-anchor (if (= y1 y2) "middle" "start")} label]]))

(defn- arc
  "an edge drawn as a curve over the boxes between a and b (the browser's direct line to the store passes the broker's
   box), its label above the curve's top"
  [a b label]
  (let [[x1 y1] (center a) [x2 y2] (center b) mx (/ (+ x1 x2) 2) ctl (- (min y1 y2) 200)]
    [:g {:class "edge"}
     [:path {:d (str "M " x1 " " y1 " Q " mx " " ctl " " x2 " " y2) :fill "none" :stroke "#3b4252" :stroke-width 2
             :stroke-dasharray "6 4"}]
     ;; a quadratic curve's top is halfway between its ends and its control point
     [:text {:x mx :y (- (/ (+ y1 ctl) 2) 8) :text-anchor "middle"} label]]))

(defn- topology-map [s]
  (do
    [:svg {:viewBox "0 0 850 560"}
     (edge (LAYOUT "browser") (LAYOUT "server") "/api · program.wasm")
     (edge (LAYOUT "browser") (LAYOUT "broker") (str "deref · cas · presign"))
     (arc (LAYOUT "browser") (LAYOUT "store") "blocks: presigned GET / PUT, direct to the store")
     (edge (LAYOUT "broker") (LAYOUT "store") "signs the URLs")
     (map-indexed (fn [i a] (edge (LAYOUT "broker") (atom-pos i) "")) ATOMS)
     (map (fn [t] (edge (LAYOUT t) (LAYOUT "broker") (if (= t "t0") "deref · cas · presign" ""))) THREADS)
     (map (fn [t] (edge (LAYOUT t) (LAYOUT "store") (if (= t "t2") "GET / PUT" ""))) THREADS)
     (map (fn [id] (let [[x y] (LAYOUT id) [st sub] (status s id)] (box s id x y (NAMES id) sub st)))
          (concat ["server" "browser" "broker" "store"] THREADS))
     (map-indexed (fn [i a]
                    (let [[x y] (atom-pos i) m (get-in s [:atoms a :meta])]
                      (box s (str "atom:" a) x y (str "atom " a)
                           (if m (str "epoch " (:epoch m) " · " (clip (:root-key m) 8)) "…")
                           (cond (nil? m) :unknown (:error m) :down :else :up))))
                  ATOMS)]))

(defn- kv-table [rows]
  [:table (map (fn [[k v]] [:tr [:td {:class "k"} k] [:td (str v)]]) rows)])

(defn- node-rows [s id]
  (let [tn (topo-node s id)]
    [["process" (if (get tn "pid") (str "pid " (get tn "pid")) "—")]
     ["url" (or (get tn "url") "—")]
     ["up" (if tn (str (get tn "uptime_s") " s") "—")]
     ["program" (or (get tn "program") "—")]]))

(defn- details [s]
  (let [sel (:selected s)]
    (cond
      (= sel "browser")
      [:div [:h2 "browser — this page"]
       (kv-table [["user agent" (or (:agent s) "—")]
                  ["program" "vs/inspect/dashboard.vs in dom.js's Web Worker"]
                  ["up" (str (quot (- (now) (:started s)) 1000) " s")]
                  ["requests" (reduce + 0 (vals (:counts s)))]])
       [:h2 "requests by kind"]
       (kv-table (sort-by first (:counts s)))]

      (= sel "server")
      [:div [:h2 "dashboard server"] (kv-table (node-rows s "server"))
       [:p "Serves this page and its program, and answers /api/topology, /api/store, /api/broker-log, /api/eval."]]

      (= sel "broker")
      [:div [:h2 "atom broker"]
       (kv-table (conj (node-rows s "broker")
                       ["/health" (let [h (get-in s [:health "broker"])] (if h (str (:status h) " · " (:ms h) " ms") "—"))]
                       ["storage" (or (get (topo-node s "broker") "detail") "—")]))
       [:h2 (str "atoms of " (:domain (deref -cfg)))]
       [:table (map (fn [a] (let [m (get-in s [:atoms a :meta])]
                              [:tr [:td {:class "k"} a]
                               [:td (if m (str "epoch " (:epoch m) " · root " (clip (:root-key m) 16) " · " (:ms m) " ms")
                                      "—")]]))
                    ATOMS)]
       [:button {:on-click (fn [_] (swap-counter!))} "swap! counter (inc :n)"]
       [:h2 "the network's output (bb net:local)"]
       [:pre (if (seq (:broker-log s)) (str/join "\n" (take-last 30 (:broker-log s))) "(nothing yet)")]]

      (= sel "store")
      (let [tn (topo-node s "store")]
        [:div [:h2 "blob store"]
         (kv-table (conj (node-rows s "store") ["PUTs" (str (get-in tn ["health" "puts"]))]))])

      (str/starts-with? sel "t")
      (let [tn (topo-node s sel) h (get tn "health") j (:job s)]
        [:div [:h2 (NAMES sel)]
         (kv-table (conj (node-rows s sel)
                         ["rid" (or (get h "rid") "—")] ["pool" (str (get h "pool") " · " (get h "threads") " threads")]
                         ["jobs run" (str (get h "jobs"))]))
         [:button {:on-click (fn [_] (run-job!))} "run who on the pool"]
         (when j
           [:p (str "who(" (get j "x") ") = " (get j "y") ", ran on " (get j "ran") " (" (get j "state") ", "
                    (get j "ms") " ms)")])])

      (str/starts-with? sel "atom:")
      (let [a (subs sel 5) m (get-in s [:atoms a :meta]) v (get-in s [:atoms a :value])]
        [:div [:h2 (str "atom " (:domain (deref -cfg)) "/" a)]
         (kv-table [["epoch" (:epoch m)] ["root key" (or (:root-key m) "—")] ["deref" (str (:ms m) " ms")]])
         [:h2 "value"]
         [:pre (pr-str v)]
         (when (= a "counter") [:button {:on-click (fn [_] (swap-counter!))} "swap! (inc :n)"])
         [:button {:on-click (fn [_] (atom-value! a) (render!))} "deref"]])

      :else [:div "—"])))

(defn- console [s]
  (let [e (:eval s)]
    [:div [:h2 "console — vs -e on the server"]
     [:textarea {:rows 3 :on-input (fn [ev] (swap! -st assoc :code (j/get-prop (j/get-prop ev "target") "value")))}
      "(map inc [1 2 3])"]
     [:button {:on-click (fn [_] (eval!))} "run"]
     (when e
       [:pre (str (get e "out") (when (seq (get e "err")) (str "\n" (get e "err")))
                  "\n— rc " (get e "rc") " · " (get e "ms") " ms")])]))

(defn- footer [s]
  [:footer
   (map (fn [l] [:div {:class "row"}
                 [:span {:class (if (:ok l) "ok" "bad")} (if (:ok l) "✓ " "✗ ")]
                 [:b (:what l)] (str "  " (:ms l) " ms" (when (:detail l) (str "  — " (:detail l))))])
        (reverse (take-last 12 (:log s))))])

(defn- app []
  (let [s (deref -st)
        t (:topology s)]
    ;; data-ready: the dashboard booted (its atoms made and read) — what src/inspect/check.vs waits for in the DOM
    [:div {:style "display:contents" :data-ready (if (:ready s) "1" "0")}
     [:header [:h1 "VS Inspector"]
      [:span {:class "sub"} (str "the local network · domain " (:domain (deref -cfg)))]
      [:span {:class "pill"} (if t (str "up " (long (/ (- (now) (* 1000 (get t "started" 0))) 1000)) " s") "connecting…")]]
     [:div {:id "map"} (topology-map s)]
     [:aside (details s) (console s)]
     (footer s)]))

(defn- render! [] (r/render (j/invoke (j/global "document") "querySelector" "#app") [app]))

(defn boot! []
  (read-config!)
  (swap! -st assoc :started (now)
         :agent (try (j/get-prop (j/global "navigator") "userAgent") (catch :default _ nil)))
  (render!)
  (ensure-atoms!)
  (refresh!)
  (swap! -st assoc :ready true)
  (dom/page-set! (j/global "window") "__INSPECT_READY__" true)
  (j/set-timer! (fn [] (refresh!)) POLL-MS true))

(boot!)
(dom/run!)
