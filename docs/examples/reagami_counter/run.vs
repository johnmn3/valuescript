(ns reagami-counter-run
  "docs/examples/reagami_counter/run.vs — compiles the reagami counter demo (core.cljs, VS's ClojureScript dialect) and serves it
   on the browser page host with its own page (index.html: d3 and canvas-confetti, then dom.js), opening the browser.
   In VS (it replaces the bash `run` over serve.py: John, no Python or bash in our pipeline).

       vs-aot --host --inherit-env --dir /::/ run.wasm <vsroot> [port] [--no-open]       default port 8770

   The program and the page host are compiled by this tree's `vs` into /tmp/reagami-counter."
  (:require [vs.host :as host]
            [java.io.File :as f]
            [java.lang.System :as System]))

(defn- env-or [k d] (let [e (System/getenv k)] (if (and e (not= e "")) e d)))

(defn- compile! [root vs src out]
  (binding [*out* *err*] (println (str "compiling " src " ...")))
  (let [r (host/proc-run [vs "compile" src "-o" out] {:cwd root :in :null})]
    (when-not (= 0 (:exit r)) (System/exit (:exit r)))
    out))

(defn -main [root & args]
  (let [port (or (first (remove (fn [a] (= a "--no-open")) args)) "8770")
        open (if (some (fn [a] (= a "--no-open")) args) [] ["--open"])
        vs (env-or "VS_BIN" (str root "/src/engine/aot/out/vs"))
        aot (env-or "VS_AOT" (str root "/src/engine/aot/out/vs-aot"))
        out "/tmp/reagami-counter"
        _ (f/-hmkdir out)
        prog (compile! root vs (str root "/docs/examples/reagami_counter/core.cljs") (str out "/program.wasm"))
        serve (compile! root vs (str root "/src/term/hosts/browser/serve.vs") (str out "/serve.wasm"))
        r (host/proc-run (into [aot "--host" "--inherit-env" "--dir" "/::/" serve (str root "/src/term/hosts/browser") prog port
                                "--page" (str root "/docs/examples/reagami_counter/index.html")] open)
                         {:in :inherit :out :inherit :err :inherit})]
    (System/exit (:exit r))))

(apply -main *command-line-args*)
