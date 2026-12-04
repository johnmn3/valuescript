(ns reagami-counter-check
  "docs/examples/reagami_counter/check.vs — the reagami counter demo in Chromium, end to end, in VS (it replaces check.py: John,
   no Python or bash in our pipeline): the program (core.cljs compiled by VS) renders the counter into #app from its
   Web Worker; ten clicks count to 1000, d3 grows the bar to 100% and canvas-confetti fires at the tenth. The page is
   served by the browser host's VS server (src/term/hosts/browser/serve.vs) and driven over the DevTools protocol
   (vs.browser.cdp).

       vs-aot --host --inherit-env --dir /::/ check.wasm <vsroot> [program.wasm]   (compiles core.cljs when none is given)

   One line per check, then `REAGAMI-COUNTER: <passed>/<checks> -> PASS|FAIL`; exit 0 only when every check holds."
  (:require [vs.browser.cdp :as cdp]
            [vs.host :as host]
            [java.io.File :as f]
            [java.lang.System :as System]
            [clojure.string :as str]))

(def -checks (atom []))
(defn- now-ms [] (System/currentTimeMillis))

(defn- check [nm ok detail]
  (swap! -checks conj (boolean ok))
  (println (str "  " (if ok "PASS" "FAIL") "  " nm
                (when (and detail (not ok)) (str "  (" (let [d (str detail)] (subs d 0 (min 300 (count d)))) ")")))))

(defn- finish []
  (let [n (count @-checks) ok (count (filter true? @-checks)) pass (and (pos? n) (= ok n))]
    (println (str "REAGAMI-COUNTER: " ok "/" n " -> " (if pass "PASS" "FAIL")))
    (System/exit (if pass 0 1))))

(defn- text [p] (let [r (f/-hread p)] (when-not (number? r) r)))

(defn- vs-bin [root]
  (let [e (System/getenv "VS_BIN")]
    (if (and e (not= e "")) e (str root "/src/engine/aot/out/vs"))))

(defn- compile! "`vs compile src -o out` from root: out, or nil after a FAIL line" [root src out nm]
  (let [t0 (now-ms)
        r (host/proc-run [(vs-bin root) "compile" src "-o" out] {:cwd root :in :null :out :capture :err :capture})
        ok (and (= 0 (:exit r)) (some? (text out)))]
    (check (str nm " compiles (" (quot (- (now-ms) t0) 1000) " s)") ok
           (let [e (str (:err r) (:out r))] (subs e (max 0 (- (count e) 400)))))
    (when ok out)))

(defn- page-checks [url]
  (let [b (cdp/launch! {})]
    (try
      (let [t0 (now-ms)
            pg (cdp/open! b url)
            app-text (fn [] (cdp/text pg (cdp/one pg "#app")))
            painted (cdp/wait-until pg 120000 (fn [] (cdp/one pg "#app button")))]
        (check (str "first paint: the counter rendered " (- (now-ms) t0) " ms after navigation") painted nil)
        (when-not painted
          ;; nothing rendered: the rest would only time out; what the page said is the evidence
          (println (str "  page errors: " (str/join "; " (take 5 (cdp/errors pg)))))
          (println (str "  failed requests: " (str/join "; " (take 5 (cdp/failed pg)))))
          (println "  console (last 15):")
          (doseq [c (take-last 15 (cdp/console pg))] (println (str "    " (subs c 0 (min 300 (count c))))))
          (throw (ex-info "the counter never rendered" {})))
        (check "Counted: 0 before a click" (str/includes? (app-text) "Counted: 0") (app-text))
        (check "#app holds the svg bar" (= 1 (count (cdp/all pg "#app svg rect#bar"))) nil)
        (check "the page's placeholder is gone (the first render emptied #app)"
               (not (str/includes? (app-text) "Loading")) (app-text))
        (doseq [i (range 1 11)]
          (when-let [btn (cdp/one pg "#app button")] (cdp/click! pg btn))
          (cdp/wait-until pg 30000 (fn [] (str/includes? (app-text) (str "Counted: " (* i 100))))))
        (check "ten clicks: Counted: 1000" (str/includes? (app-text) "Counted: 1000") (app-text))
        (host/timer-wait 600)   ; d3's 300 ms transition
        (let [w (get (cdp/attrs pg (cdp/one pg "#bar")) "width")]
          (check "d3 grew the bar to 100%" (= "100%" w) w))
        (check "canvas-confetti fired at ten (its canvas is on the page)" (pos? (count (cdp/all pg "canvas"))) nil)
        (check "the program runs in a Web Worker (no JSPI on this page)" (empty? (cdp/all pg "script[src*='jspi']")) nil)
        (check "no page errors" (empty? (cdp/errors pg)) (str/join "; " (take 3 (cdp/errors pg))))
        (check "no failed requests" (empty? (cdp/failed pg)) (str/join "; " (take 3 (cdp/failed pg))))
        (when-not (every? true? @-checks)
          (println "  console (last 15):")
          (doseq [c (take-last 15 (cdp/console pg))] (println (str "    " (subs c 0 (min 300 (count c))))))))
      (catch Exception e (check "the page checks ran" false (ex-message e)))
      (finally (cdp/close! b)))))

(defn -main [& args]
  (let [root (or (first args) (System/getenv "VSROOT") ".")
        here (str root "/docs/examples/reagami_counter")
        tmp (str "/tmp/reagami-counter-check-" (now-ms))
        _ (f/-hmkdir tmp)
        wasm (or (second args) (compile! root (str here "/core.cljs") (str tmp "/program.wasm") "core.cljs"))
        serve (when wasm (compile! root (str root "/src/term/hosts/browser/serve.vs") (str tmp "/serve.wasm") "the page host"))]
    (if-not (and wasm serve)
      (finish)
      (let [out (str tmp "/serve.out")
            aot (let [e (System/getenv "VS_AOT")] (if (and e (not= e "")) e (str root "/src/engine/aot/out/vs-aot")))
            ;; serve.vs's root is the page host's directory (dom.js, worker.js), as `vs edit` passes it
            id (host/proc-spawn [aot "--host" "--inherit-env" "--dir" "/::/" serve (str root "/src/term/hosts/browser") wasm "0"
                                 "--page" (str here "/index.html")]
                                {:in :null :out :file :out-file out :err :file :err-file (str tmp "/serve.err") :session true})
            url (let [t0 (now-ms)]
                  (loop []
                    (let [m (re-find #"(http://127\.0\.0\.1:\d+/)" (or (text out) ""))]
                      (cond m (second m)
                            (> (- (now-ms) t0) 30000) nil
                            :else (do (host/timer-wait 200) (recur))))))]
        (check "the page host serves" url (or (text (str tmp "/serve.err")) ""))
        (when url (page-checks url))
        (host/proc-kill id 15)
        (try (host/proc-wait id) (catch Exception e nil))
        (finish)))))

(apply -main *command-line-args*)
