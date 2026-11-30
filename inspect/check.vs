(ns vs-inspect-check
  "inspect/check.vs — `vs inspect` end to end (INSPECT-SIMULATOR-PLAN U7), in VS (it replaces check.py: John, no Python
   or bash in our pipeline). The verb starts the simulator — the blob broker, the atom broker (atom.broker's program
   under inspect/cf_sim.vs), three thread runtimes — and serves the dashboard; the page (Chromium, driven over the
   DevTools protocol by vs.browser.cdp) maps every node green — browser, server, broker, blob broker, three thread
   runtimes, two atoms — a swap! from the page moves the counter's epoch and value and the store counts the PUTs, the
   broker answers /health, a pool job runs on a thread runtime and the map lights it, the console runs `vs -e` on the
   server, and Ctrl+C stops every node (each node's pid gone, each port closed).

       vs-aot --host --inherit-env --dir /::/ check.wasm <vsroot>

   One line per check, then `VS-INSPECT: <passed>/<checks> -> PASS|FAIL`; exit 0 only when every check holds."
  (:require [vs.browser.cdp :as cdp]
            [vs.cljs.json :as json]
            [vs.host :as host]
            [java.io.File :as f]
            [java.lang.System :as System]
            [clojure.string :as str]))

(def GREEN "#3fb950")
(def -checks (atom []))
(defn- now-ms [] (System/currentTimeMillis))
(defn- secs [t0] (/ (Math/round (/ (- (now-ms) t0) 100.0)) 10.0))

(defn- check [nm ok detail]
  (swap! -checks conj (boolean ok))
  (println (str "  " (if ok "PASS" "FAIL") "  " nm
                (when (and detail (not ok)) (str "  (" (let [d (str detail)] (subs d 0 (min 300 (count d)))) ")")))))

(defn- finish []
  (let [n (count @-checks) ok (count (filter true? @-checks)) pass (and (pos? n) (= ok n))]
    (println (str "VS-INSPECT: " ok "/" n " -> " (if pass "PASS" "FAIL")))
    (System/exit (if pass 0 1))))

(defn- text [p] (let [r (f/-hread p)] (when-not (number? r) r)))

(defn- alive? "is pid a live process (not a zombie)" [pid]
  (when-let [s (text (str "/proc/" pid "/stat"))]
    (let [b (.lastIndexOf s ")")]
      (and (>= b 0) (not= "Z" (first (str/split (str/trim (vs.core/rt-ssub s (inc b) (.-length s))) #" ")))))))

(defn- open? "does 127.0.0.1:port take a connection" [port]
  (try (host/net-close (host/net-connect "127.0.0.1" port)) true (catch Exception e false)))

(defn- vs-bin [root]
  (let [e (System/getenv "VS_BIN")]
    (if (and e (not= e "")) e (str root "/spike/chicory-selfhost/aot/out/vs"))))

(defn- start!
  "`vs inspect --no-open` in a process group of its own, its output in tmp: [id url-or-nil lines]"
  [root tmp]
  (let [out (str tmp "/inspect.out") err (str tmp "/inspect.err")
        id (host/proc-spawn [(vs-bin root) "inspect" "--no-open"]
                            {:in :null :out :file :out-file out :err :file :err-file err :session true :cwd root})
        t0 (now-ms)
        lines (fn [] (vec (concat (str/split-lines (or (text out) "")) (str/split-lines (or (text err) "")))))]
    (loop []
      (let [ls (lines)
            url (some (fn [l] (second (re-find #"vs inspect: (http://127\.0\.0\.1:\d+/)" l))) ls)]
        (cond url [id url ls (secs t0)]
              (> (- (now-ms) t0) 900000) [id nil ls (secs t0)]
              :else (do (host/timer-wait 500) (recur)))))))

(defn- topology [url]
  (try (get (json/read-str (:body (host/fetch (str url "api/topology") {}))) "nodes")
       (catch Exception e [])))

(defn- num-after "the integer after re's group in s, or nil" [re s]
  (when-let [m (re-find re s)] (parse-long (second m))))

(defn- page-checks [url]
  (let [b (cdp/launch! {:width 1400 :height 900})]
    (try
      (let [pg (cdp/open! b url)
            t1 (now-ms)
            booted (cdp/wait-until pg 180000 (fn [] (cdp/one pg "[data-ready='1']")))
            body (fn [] (cdp/text pg (cdp/one pg "body")))
            aside (fn [] (cdp/text pg (cdp/one pg "aside")))
            node! (fn [label] (when-let [id (cdp/with-text pg "#map g.node" label)] (cdp/click! pg id)) (host/timer-wait 400))]
        (check (str "the dashboard booted: its atoms made and read (" (secs t1) " s)") booted nil)
        (check "the page's placeholder is gone" (not (str/includes? (body) "Starting the inspector")) nil)
        (let [n (count (cdp/all pg "#map g.node"))]
          (check "the map holds nine nodes (browser, server, broker, blob broker, three thread runtimes, two atoms)"
                 (and (= 9 n) (nil? (cdp/with-text pg "#map g.node" "Coordinator"))) n))
        (let [fills (atom nil)
              green (cdp/wait-until pg 15000
                                    (fn [] (let [fs (mapv (fn [id] (get (cdp/attrs pg id) "fill")) (cdp/all pg "#map g.node circle"))]
                                             (reset! fills fs)
                                             (and (seq fs) (every? (fn [x] (= x GREEN)) fs)))))]
          (check "every node is up (green)" green @fills))
        (node! "atom broker")
        (host/timer-wait 2500)
        (let [t (aside)] (check "the broker answers /health 200" (str/includes? t "200") (subs t 0 (min 200 (count t)))))
        (node! "atom counter")
        (host/timer-wait 2500)
        (let [t (aside)
              e0 (or (num-after #"epoch\s+(\d+)" t) -1)
              n0 (or (num-after #":n (\d+)" t) -1)]
          (check "the counter's value is on the page" (>= n0 0) (subs t 0 (min 200 (count t))))
          (when-let [btn (cdp/with-text pg "aside button" "swap!")] (cdp/click! pg btn))
          (let [moved (cdp/wait-until pg 20000
                                      (fn [] (let [t (aside) e (num-after #"epoch\s+(\d+)" t) n (num-after #":n (\d+)" t)]
                                               (and e n (> e e0) (= n (inc n0))))))]
            (check "swap! from the page: the epoch moved and :n is one more" moved (aside))))
        (node! "blob broker")
        (host/timer-wait 2500)
        (let [t (aside) p (num-after #"PUTs\s+(\d+)" t)]
          (check "the store counts the presigned PUTs" (and p (pos? p)) (subs t 0 (min 200 (count t)))))
        (node! "thread runtime 0")
        (when-let [btn (cdp/with-text pg "aside button" "run who")] (cdp/click! pg btn))
        (let [ran (cdp/wait-until pg 120000 (fn [] (second (re-find #"ran on (t\d+)" (aside)))))
              lit (count (cdp/all pg "#map g.node rect[stroke='#d29922']"))]
          (check (str "a pool job ran on a thread runtime (" ran ") and the map lights it") (and ran (= 1 lit)) (aside)))
        (when-let [ta (cdp/one pg "aside textarea")] (cdp/type! pg ta "(map inc [1 2 3])"))
        ;; exactly "run": the pool's button reads "run who on the pool"
        (when-let [btn (some (fn [id] (when (= "run" (str/trim (cdp/text pg id))) id)) (cdp/all pg "aside button"))]
          (cdp/click! pg btn))
        (check "the console ran `vs -e` on the server: (2 3 4)"
               (cdp/wait-until pg 60000 (fn [] (str/includes? (aside) "(2 3 4)"))) (aside))
        (check "no page errors" (empty? (cdp/errors pg)) (str/join "; " (take 3 (cdp/errors pg))))
        (when-not (every? true? @-checks)
          (println "  console (last 15):")
          (doseq [c (take-last 15 (cdp/console pg))] (println (str "    " (subs c 0 (min 300 (count c))))))))
      (catch Exception e (check "the page checks ran" false (ex-message e)))
      (finally (cdp/close! b)))))

(defn -main [& args]
  (let [root (or (first args) (System/getenv "VSROOT") ".")
        tmp (str "/tmp/vs-inspect-check-" (now-ms))
        _ (f/-hmkdir tmp)
        [id url lines t] (start! root tmp)]
    (check (str "`vs inspect --no-open` starts the network and serves the dashboard (" t " s)") url
           (str/join "\n" (take-last 12 lines)))
    (if-not url
      (do (host/proc-kill id 9) (finish))
      (let [nodes (topology url)
            pids (keep (fn [n] (get n "pid")) nodes)
            ports (keep (fn [n] (num-after #":(\d+)" (or (get n "url") ""))) nodes)]
        (page-checks url)
        ;; Ctrl+C: SIGINT to the launcher's group; every node's pid gone and every port closed
        (host/proc-kill id 2)
        (let [t2 (now-ms)
              own (num-after #":(\d+)/" url)
              stopped (loop []
                        (cond (and (not-any? alive? pids) (not-any? open? (cons own ports))) true
                              (> (- (now-ms) t2) 45000) false
                              :else (do (host/timer-wait 250) (recur))))]
          (when-not stopped (host/proc-kill id 9))
          (try (host/proc-wait id) (catch Exception e nil))
          (check (str "Ctrl+C stops every node (no node of the run left after " (secs t2) " s, the ports closed)")
                 stopped (str "alive " (vec (filter alive? pids)) " open " (vec (filter open? (cons own ports))))))
        (finish)))))

(apply -main *command-line-args*)
