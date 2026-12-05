(ns vs-term-browser-serve
  "serve.vs — the browser host's server, in VS (it replaces serve.py): the program over the library vs.browser.serve
   (src/vs/browser/serve.vs: the routes, the checks and the command line, documented there).

       vs-aot --host --inherit-env --dir /::/ serve.wasm <root> <program.wasm> [port]
              [--file PATH | --project FILE [--css CSS] | --page FILE] [--open]
              [--mesh MESH.wasm]

   --mesh MESH.wasm serves the browser mesh (NOTES.md §The browser mesh): the program is a thread-transformed module,
   served as /threads.wasm, its sidecar (<program.wasm>.tcb.json) as /threads.tcb.json, and MESH.wasm (mesh.vs
   compiled) as /program.wasm — the page program dom.js runs on a mesh page (mesh.html; or the --page FILE, served at /
   with its dom.js script tag pointed at mesh-page.js, which starts dom.js with the `mesh` family). These routes answer
   HEAD as GET without the body (from the file's stat); every other route is the library's."
  (:require [vs.browser.serve :as serve]
            [vs.http.net :as net]
            [java.io.File :as f]
            [clojure.string :as str]))

(defn- file-answer
  "the file at `path` as a `ctype` answer (404 when it cannot be read); HEAD's: its head alone, the length its stat's"
  [path ctype head?]
  (let [st (when path (f/-hstat path))
        b (when (and (map? st) (not head?)) (f/-hread path))]
    (cond
      (or (not (map? st)) (not= 4 (:type st)) (number? b))
      {:status 404 :headers [["Content-Type" "text/plain"] ["Content-Length" "10"]] :body "not found\n" :head? head?}
      head? {:status 200 :headers [["Content-Type" ctype] ["Content-Length" (str (:size st))]] :body "" :head? true}
      :else {:status 200 :headers [["Content-Type" ctype] ["Content-Length" (str (.-length b))]] :body b})))

(defn- mesh-page
  "the --page FILE as a mesh page: its dom.js script tag pointed at mesh-page.js"
  [page head?]
  (let [b (f/-hread page)]
    (if (number? b)
      (file-answer nil "text/html" head?)
      (let [t (str/replace b "<script src=\"dom.js\"></script>" "<script src=\"mesh-page.js\"></script>")]
        {:status 200 :headers [["Content-Type" "text/html; charset=utf-8"] ["Content-Length" (str (.-length t))]]
         :body (if head? "" t) :head? head?}))))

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
                (let [route (first (str/split (:uri req) #"\?"))
                      head? (= (:method req) "HEAD")]
                  (if-not (or head? (= (:method req) "GET"))
                    (inner req)
                    (cond
                      (= route "/program.wasm") (serve/with-isolation (file-answer mesh "application/wasm" head?))
                      (= route "/threads.wasm") (serve/with-isolation (file-answer program "application/wasm" head?))
                      (= route "/threads.tcb.json")
                      (serve/with-isolation (file-answer (str program ".tcb.json") "application/json" head?))
                      (and (contains? #{"/" "/index.html"} route) (some? (:page o)))
                      (serve/with-isolation (mesh-page (:page o) head?))
                      :else (inner req)))))]
        (net/serve h
                   {:host "127.0.0.1"
                    :port (if port (parse-long port) 8765)
                    :on-listen
                    (fn [p]
                      (let [hosts #{(str "127.0.0.1:" p) (str "localhost:" p)}]
                        (reset! serve/-hosts hosts)
                        (reset! serve/-origins (set (map (fn [h] (str "http://" h)) hosts))))
                      (println (str "vs-term browser host: http://127.0.0.1:" p (if (:page o) "/" "/mesh.html") "  (program " program ", mesh " mesh ")"))
                      (flush))})
        0))))

(let [[argv mesh] (mesh-args *command-line-args*)]
  (if mesh (mesh-main argv mesh) (serve/main *command-line-args*)))
