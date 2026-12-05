(ns vs-term-browser-serve
  "serve.vs — the browser host's server, in VS (it replaces serve.py): the program over the library vs.browser.serve
   (src/vs/browser/serve.vs: the routes, the checks and the command line, documented there).

       vs-aot --host --inherit-env --dir /::/ serve.wasm <root> <program.wasm> [port]
              [--file PATH | --project FILE [--css CSS] | --page FILE] [--open]
              [--mesh MESH.wasm]

   --mesh MESH.wasm serves the browser mesh (mesh.html, NOTES.md §The browser mesh): MESH.wasm (mesh.vs compiled) is
   /mesh.wasm, the program is a thread-transformed module and /program.tcb.json is its sidecar beside it
   (<program.wasm>.tcb.json); every other route is the library's."
  (:require [vs.browser.serve :as serve]
            [vs.http.net :as net]
            [java.io.File :as f]
            [clojure.string :as str]))

(defn- file-answer [path ctype]
  (let [b (when path (f/-hread path))]
    (if (or (nil? b) (number? b))
      {:status 404 :headers [["Content-Type" "text/plain"] ["Content-Length" "10"]] :body "not found\n"}
      {:status 200 :headers [["Content-Type" ctype] ["Content-Length" (str (.-length b))]] :body b})))

(defn- mesh-args
  "argv without `--mesh FILE`, and FILE (nil when absent)"
  [argv]
  (loop [a (vec argv) out [] mesh nil]
    (cond
      (= 0 (count a)) [out mesh]
      (and (= (first a) "--mesh") (> (count a) 1)) (recur (subvec a 2) out (nth a 1))
      :else (recur (subvec a 1) (conj out (first a)) mesh))))

(defn mesh-main [argv mesh]
  (let [o (serve/parse-args argv)
        [root program port] (:pos o)]
    (if (or (nil? program) (> (count (:pos o)) 3))
      (do (binding [*out* *err*]
            (println "usage: serve.wasm <root> <program.threads.wasm> [port] --mesh MESH.wasm"))
          (System/exit 2))
      (let [inner (serve/handler (assoc o :root root :program program))
            h (fn [req]
                (let [route (first (str/split (:uri req) #"\?"))]
                  (cond
                    (and (= (:method req) "GET") (= route "/mesh.wasm"))
                    (serve/with-isolation (file-answer mesh "application/wasm"))
                    (and (= (:method req) "GET") (= route "/program.tcb.json"))
                    (serve/with-isolation (file-answer (str program ".tcb.json") "application/json"))
                    :else (inner req))))]
        (net/serve h
                   {:host "127.0.0.1"
                    :port (if port (parse-long port) 8765)
                    :on-listen
                    (fn [p]
                      (let [hosts #{(str "127.0.0.1:" p) (str "localhost:" p)}]
                        (reset! serve/-hosts hosts)
                        (reset! serve/-origins (set (map (fn [h] (str "http://" h)) hosts))))
                      (println (str "vs-term browser host: http://127.0.0.1:" p "/mesh.html  (program " program ", mesh " mesh ")"))
                      (flush))})
        0))))

(let [[argv mesh] (mesh-args *command-line-args*)]
  (if mesh (mesh-main argv mesh) (serve/main *command-line-args*)))
