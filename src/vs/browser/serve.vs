(ns vs.browser.serve
  "vs.browser.serve — the browser host's server, in VS (it replaces serve.py), as a library: its program is
   src/term/hosts/browser/serve.vs (`main` over the command line), and `vs inspect`'s host (src/inspect/launch.vs) composes
   `handler` under its own routes, as launch.py subclassed serve.py's Handler. It serves the page with the cross-origin isolation
   a SharedArrayBuffer and the program's shared memory need (Cross-Origin-Opener-Policy: same-origin,
   Cross-Origin-Embedder-Policy: require-corp), over the host bridge's net family (vs.http.net) — the HTTP meaning, the
   routes and the checks are this program's, the sockets the host's (the native host: vs-load --host).

       vs-aot --host --inherit-env --dir /::/ serve.wasm <root> <program.wasm> [port]
              [--file PATH | --project FILE [--css CSS] | --page FILE] [--open]

   <root> is the browser host's directory (src/term/hosts/browser: its pages and scripts are served from it); the paths
   are absolute host paths (the host preopens `/`). /program.wasm is the program given; port 0 is any free port
   (default 8765).

   --file PATH is `vs edit --browser`'s file edge (vs/term/SCOPE-DECISIONS.md, decision 7). GET /file answers PATH's
   bytes (404 while it does not exist) with an X-Veil-File header naming it (percent-encoded), so the worker preopens
   it as the one file of `/` and passes its name as the program's argument; PUT /file writes the request's body to
   PATH — the editor's save. Nothing else is written, nothing else is read this way, and /file answers only a request
   whose Host is this server's own loopback address (a page elsewhere cannot reach it by DNS rebinding, and PUT is not
   a simple request: another origin cannot send one without a CORS preflight, which this server never grants).
   Without --file, /file is 404 with no header.
   --page FILE answers / with FILE instead of the root's index.html.
   --open opens the page in the desktop's browser (xdg-open / open) when there is a display to show it.
   --project FILE [--css CSS] is the Veil page's file edge (`vs edit --dom`; vs/term/SCOPE-DECISIONS.md, decision 9):
   FILE's directory is the project, and / answers the page (dom.html). GET /api/init answers {file, content, root,
   fileTree}; POST /api/open {path} answers {ok, path, text}; POST /api/save {path, text} writes one ({ok}). A path
   that leaves the project is refused (ok false). The text is the file's UTF-8 with its line ends as LF; a file whose
   first line ends in CR LF is saved with CR LF again, and a file that is not UTF-8 text is never written. GET /app.css
   answers CSS. Like /file, these answer only a request whose Host is this server's loopback address; a POST must also
   be `Content-Type: application/json` (415 otherwise) and, when the browser names an Origin, come from this server's
   own (403 otherwise).

   Differences from serve.py, named: a directory under the root with no index.html is 404 (serve.py listed it; the
   root has no such directory); no Last-Modified / If-Modified-Since (every answer is Cache-Control: no-store); a
   project path is resolved lexically (. and ..), where serve.py's realpath also resolved symbolic links; the Server
   and Date headers are not sent. A JSON answer is written as serve.py's json.dumps wrote it (py-json), byte for
   byte."
  (:require [System :as System] [vs.http.net :as net]
            [vs.base.bin :as bin]
            [vs.host :as host]
            [vs.cljs.json :as json]
            [java.io.File :as f]
            [java.lang.System :as System]   ; composed before this library (its program had THE JAVA PRELUDE in front)
            [clojure.string :as str]))

;; ── the command line ─────────────────────────────────────────────────────────────────────────────────────────
(defn parse-args [argv]
  (loop [a (vec argv) pos [] o {}]
    (if (= 0 (count a))
      (assoc o :pos pos)
      (let [x (first a) more (subvec a 1)]
        (cond
          (and (= x "--file") (pos? (count more))) (recur (subvec more 1) pos (assoc o :file (first more)))
          (and (= x "--project") (pos? (count more))) (recur (subvec more 1) pos (assoc o :project (first more)))
          (and (= x "--css") (pos? (count more))) (recur (subvec more 1) pos (assoc o :css (first more)))
          (and (= x "--page") (pos? (count more))) (recur (subvec more 1) pos (assoc o :page (first more)))
          (= x "--open") (recur more pos (assoc o :open true))
          :else (recur more (conj pos x) o))))))

;; ── paths (lexical: . and .. resolved, runs of / collapsed) ──────────────────────────────────────────────────
(defn normpath [p]
  (let [abs (str/starts-with? p "/")
        parts (reduce (fn [acc w]
                        (cond (or (= w "") (= w ".")) acc
                              (= w "..") (if (and (pos? (count acc)) (not= (peek acc) "..")) (pop acc) (if abs acc (conj acc w)))
                              :else (conj acc w)))
                      [] (str/split p #"/"))]
    (str (if abs "/" "") (str/join "/" parts))))

(defn- blast "the byte index of the last sub in s, or nil — the index rt-ssub cuts at (str/last-index-of counts UTF-16
   units here under B1: a non-ASCII path was cut at the wrong byte; U1b-BYTE-STRINGS-INVENTORY.md item 3)"
  [s sub] (let [i (.lastIndexOf s sub)] (when (>= i 0) i)))

(defn dirname [p]
  (let [i (blast p "/")]
    (cond (nil? i) "" (= i 0) "/" :else (vs.core/rt-ssub p 0 i))))

(defn basename [p]
  (let [i (blast p "/")]
    (if (nil? i) p (vs.core/rt-ssub p (inc i) (.-length p)))))

(defn- join-path [a b] (if (str/ends-with? a "/") (str a b) (str a "/" b)))

(defn- stat [p] (let [s (f/-hstat p)] (if (number? s) nil s)))
(defn- dir? [p] (= 3 (:type (stat p))))
(defn- file? [p] (= 4 (:type (stat p))))
(defn- read-bytes [p] (let [r (f/-hread p)] (if (number? r) nil r)))

;; ── percent-encoding (urllib.parse's quote / unquote) ─────────────────────────────────────────────────────────
(def HEX "0123456789ABCDEF")
(defn quote-path
  "urllib.parse.quote(s): every byte but A-Z a-z 0-9 _ . - ~ / as %XX"
  [s]
  (let [n (.-length s)
        safe? (fn [c] (or (and (>= c 65) (<= c 90)) (and (>= c 97) (<= c 122)) (and (>= c 48) (<= c 57))
                          (contains? #{95 46 45 126 47} c)))]
    ;; a path with nothing to escape is answered as itself; else its bytes (each safe byte, or % and two hex digits)
    ;; are gathered as ints and joined once, its one string view (U4: each safe byte was an rt-byte piece)
    (if (loop [i 0] (cond (>= i n) true (safe? (.charCodeAt s i)) (recur (inc i)) :else false))
      s
      (loop [i 0 out (transient [])]
        (if (>= i n)
          (vs.core/rt-bin-str (bin/of-ints (persistent! out)))
          (let [c (.charCodeAt s i)]
            (recur (inc i)
                   (if (safe? c)
                     (conj! out c)
                     (-> out (conj! 37) (conj! (.charCodeAt HEX (quot c 16))) (conj! (.charCodeAt HEX (mod c 16))))))))))))

(defn- hexval [c] (cond (and (>= c 48) (<= c 57)) (- c 48) (and (>= c 65) (<= c 70)) (- c 55)
                        (and (>= c 97) (<= c 102)) (- c 87) :else -1))
(defn unquote-path
  "%XX sequences as their bytes; anything else as it is. A path with no % is answered as itself; otherwise its bytes
   are gathered as ints and joined once (vs.base.bin/of-ints), its one string view — U1b: each byte was an rt-byte
   piece and the pieces a join"
  [s]
  (let [n (.-length s)]
    (if (nil? (str/index-of s "%"))
      s
      (loop [i 0 out (transient [])]
        (if (>= i n)
          (vs.core/rt-bin-str (bin/of-ints (persistent! out)))
          (let [c (.charCodeAt s i)
                h (when (and (= c 37) (< (+ i 2) n)) (hexval (.charCodeAt s (inc i))))
                l (when (and h (>= h 0)) (hexval (.charCodeAt s (+ i 2))))]
            (if (and l (>= l 0))
              (recur (+ i 3) (conj! out (+ (* 16 h) l)))
              (recur (inc i) (conj! out c)))))))))

;; ── answers ──────────────────────────────────────────────────────────────────────────────────────────────────
(def ISOLATION [["Cross-Origin-Opener-Policy" "same-origin"] ["Cross-Origin-Embedder-Policy" "require-corp"]
                ["Cache-Control" "no-store"]])

(defn with-isolation [resp] (update resp :headers (fn [h] (into (vec h) ISOLATION))))

(defn- answer
  "serve.py's answer(): the bytes as application/octet-stream, X-Veil-File naming the file when named"
  ([code] (answer code "" nil))
  ([code body named]
   {:status code
    :headers (into (if named [["X-Veil-File" (quote-path (basename named))]] [])
                   [["Content-Type" "application/octet-stream"] ["Content-Length" (str (.-length body))]])
    :body body}))

(defn- typed [code ctype body]
  {:status code :headers [["Content-Type" ctype] ["Content-Length" (str (.-length body))]] :body body})

(def EXPLAIN {400 "Bad request syntax or unsupported method." 404 "Nothing matches the given URI."
              501 "Server does not support this operation."})

(defn- error-page
  "http.server's send_error: its HTML page"
  [code message]
  (let [body (str "<!DOCTYPE HTML>\n<html lang=\"en\">\n    <head>\n        <meta charset=\"utf-8\">\n"
                  "        <title>Error response</title>\n    </head>\n    <body>\n        <h1>Error response</h1>\n"
                  "        <p>Error code: " code "</p>\n        <p>Message: " message ".</p>\n"
                  "        <p>Error code explanation: " code " - " (get EXPLAIN code "") "</p>\n    </body>\n</html>\n")]
    {:status code
     :headers [["Connection" "close"] ["Content-Type" "text/html;charset=utf-8"] ["Content-Length" (str (.-length body))]]
     :body body}))

;; JSON as serve.py's json.dumps wrote it (its defaults: ", " and ": " between items, every byte outside printable
;; ASCII as a \uXXXX escape, a code point past U+FFFF as its surrogate pair) — the answers' bytes are serve.py's, which
;; the page's drivers compare (vs/veil/test/edit_dom_test.cjs reads a refusal's body as text)
(def ^:private HEXL "0123456789abcdef")
(defn- u4 [n]
  (str "\\u" (.charAt HEXL (bit-and (bit-shift-right n 12) 15)) (.charAt HEXL (bit-and (bit-shift-right n 8) 15))
       (.charAt HEXL (bit-and (bit-shift-right n 4) 15)) (.charAt HEXL (bit-and n 15))))

(def ^:private SHORT {34 "\\\"" 92 "\\\\" 10 "\\n" 13 "\\r" 9 "\\t" 8 "\\b" 12 "\\f"})

(defn- utf8-at
  "[code point, byte length] of the UTF-8 sequence at i (U+FFFD and 1 for a byte that does not start a whole one)"
  [s i n]
  (let [c (.charCodeAt s i)
        [k lead] (cond (and (>= c 192) (< c 224)) [2 (bit-and c 31)] (and (>= c 224) (< c 240)) [3 (bit-and c 15)]
                       (and (>= c 240) (< c 248)) [4 (bit-and c 7)] :else [1 nil])]
    (if (or (nil? lead) (> (+ i k) n))
      [65533 1]
      (loop [j 1 cp lead]
        (if (= j k)
          [cp k]
          (let [d (.charCodeAt s (+ i j))]
            (if (= 128 (bit-and d 192)) (recur (inc j) (bit-or (bit-shift-left cp 6) (bit-and d 63))) [65533 1])))))))

(defn py-str
  "the JSON string of the text s, as json.dumps writes it (ensure_ascii): runs of printable ASCII cut whole"
  [s]
  (let [n (.-length s)]
    (loop [i 0 from 0 out ["\""]]
      (if (>= i n)
        (apply str (conj out (vs.core/rt-ssub s from n) "\""))
        (let [c (.charCodeAt s i)]
          (if (and (>= c 32) (< c 127) (not= c 34) (not= c 92))
            (recur (inc i) from out)
            (let [out (conj out (vs.core/rt-ssub s from i))]
              (if-let [e (get SHORT c)]
                (recur (inc i) (inc i) (conj out e))
                (if (< c 128)
                  (recur (inc i) (inc i) (conj out (u4 c)))
                  (let [[cp k] (utf8-at s i n)
                        esc (if (> cp 65535)
                              (let [v (- cp 65536)] (str (u4 (+ 55296 (bit-shift-right v 10))) (u4 (+ 56320 (bit-and v 1023)))))
                              (u4 cp))]
                    (recur (+ i k) (+ i k) (conj out esc))))))))))))

(defn- text-of [x] (if (keyword? x) (str x) x))   ; a text whose first byte is `:` reads as a keyword: its whole text

(defn py-json
  "the JSON text of x as json.dumps writes it: maps in their order, vectors, texts, booleans, nil, numbers"
  [x]
  (cond (nil? x) "null"
        (true? x) "true"
        (false? x) "false"
        (or (string? x) (keyword? x)) (py-str (text-of x))
        (number? x) (str x)
        (map? x) (str "{" (str/join ", " (map (fn [[k v]] (str (py-str (text-of k)) ": " (py-json v))) x)) "}")
        :else (str "[" (str/join ", " (map py-json x)) "]")))

(defn- json-answer [obj] (typed 200 "application/json" (py-json obj)))

;; ── the root's files (http.server's SimpleHTTPRequestHandler: translate_path, send_head) ─────────────────────────
(def TYPES {"html" "text/html" "htm" "text/html" "js" "text/javascript" "mjs" "text/javascript" "css" "text/css"
            "wasm" "application/wasm" "json" "application/json" "md" "text/markdown" "txt" "text/plain"
            "svg" "image/svg+xml" "png" "image/png" "py" "text/x-python" "map" "application/json"})

(defn- type-of [p]
  (let [b (basename p) i (blast b ".")]
    (get TYPES (if (and i (pos? i)) (str/lower-case (vs.core/rt-ssub b (inc i) (.-length b))) "") "application/octet-stream")))

(defn- static [root req]
  (let [raw (first (str/split (:uri req) #"#"))
        trailing (str/ends-with? (str/trim raw) "/")
        words (remove (fn [w] (or (= w "") (= w ".") (= w ".."))) (str/split (normpath (unquote-path raw)) #"/"))
        p (str (reduce join-path root words) (if trailing "/" ""))
        head? (= (:request-method req) :head)]
    (cond
      (dir? (if trailing (vs.core/rt-ssub p 0 (dec (.-length p))) p))
      (if (not trailing)
        {:status 301 :headers [["Location" (str (:uri req) "/" (if (:query-string req) (str "?" (:query-string req)) ""))]
                               ["Content-Length" "0"]] :body ""}
        (let [ix (join-path p "index.html")]
          (if (file? ix)
            (let [b (read-bytes ix)] (assoc (typed 200 "text/html" b) :head? head?))
            (error-page 404 "File not found"))))
      trailing (error-page 404 "File not found")
      :else
      (let [b (read-bytes p)]
        (if (nil? b)
          (error-page 404 "File not found")
          {:status 200 :headers [["Content-type" (type-of p)] ["Content-Length" (str (.-length b))]] :body b
           :head? head?})))))

;; ── the project edge (--project) ─────────────────────────────────────────────────────────────────────────────
(def -crlf (atom #{}))         ; project files read with CR LF line ends: saved with them again
(def -undecodable (atom #{}))  ; project files that are not UTF-8 text: never saved

(defn utf8?
  "is the byte string s well-formed UTF-8 (the decoder's strict rule)"
  [s]
  (let [n (.-length s)]
    (loop [i 0]
      (if (>= i n)
        true
        (let [c (.charCodeAt s i)
              [need lo hi] (cond (< c 128) [0 0 0]
                                 (and (>= c 194) (<= c 223)) [1 128 191]
                                 (= c 224) [2 160 191]
                                 (or (and (>= c 225) (<= c 236)) (= c 238) (= c 239)) [2 128 191]
                                 (= c 237) [2 128 159]
                                 (= c 240) [3 144 191]
                                 (and (>= c 241) (<= c 243)) [3 128 191]
                                 (= c 244) [3 128 143]
                                 :else nil)]
          (cond
            (nil? need) false
            (= need 0) (recur (inc i))
            (> (+ i need) (dec n)) false
            :else (let [ok (loop [k 1]
                             (if (> k need)
                               true
                               (let [d (.charCodeAt s (+ i k))]
                                 (if (if (= k 1) (and (>= d lo) (<= d hi)) (and (>= d 128) (<= d 191)))
                                   (recur (inc k))
                                   false))))]
                    (if ok (recur (+ i need 1)) false))))))))

;; an OSError's text as Python prints it ([Errno n] strerror: 'path'): the WASI errno the file arms answer, as POSIX numbers it
(def POSIX-ERRNO {44 2 2 13 76 13 31 21 54 20 20 17 28 22 37 36 51 28 63 1 69 30})
(defn- os-error [errno p]
  (str "[Errno " (get POSIX-ERRNO errno errno) "] " (f/-reason errno) ": '" p "'"))

(defn- read-text
  "the project file p's text for the page (UTF-8, line ends LF), or nil when p is not UTF-8 text; a file whose first
   line ends in CR LF is remembered and saved with CR LF again"
  [p]
  (let [raw (f/-hread p)]
    (cond
      (number? raw) (throw (ex-info (os-error raw p) {:errno raw}))
      (not (utf8? raw)) (do (swap! -undecodable conj p) nil)
      :else
      (let [nl (let [k (.indexOf raw "\n")] (when (>= k 0) k))]   ; a byte index: .charCodeAt reads bytes
        (swap! -undecodable disj p)
        (if (and nl (pos? nl) (= 13 (.charCodeAt raw (dec nl)))) (swap! -crlf conj p) (swap! -crlf disj p))
        (str/replace (str/replace raw "\r\n" "\n") "\r" "\n")))))

(defn- write-text [p text]
  (let [t (if (contains? (deref -crlf) p) (str/replace (str/replace text "\r\n" "\n") "\n" "\r\n") text)
        r (f/-hwrite p t 0)]
    (when (not= r 0) (throw (ex-info (os-error r p) {:errno r})))))

(defn- in-project [cfg rel]
  (let [root (dirname (:project cfg))
        p (normpath (if (str/starts-with? rel "/") rel (join-path root rel)))]
    (when (or (= p root) (str/starts-with? p (str root "/"))) p)))

(defn- tree [cfg d depth]
  (let [root (dirname (:project cfg))
        names (let [r (f/-hlist d)] (if (number? r) [] (sort (remove (fn [n] (str/starts-with? n ".")) r))))]
    (mapv (fn [name]
            (let [p (join-path d name)
                  rel (vs.core/rt-ssub p (inc (.-length root)) (.-length p))]
              (if (dir? p)
                {"name" name "path" rel "type" "dir" "children" (if (> depth 1) (tree cfg p (dec depth)) [])}
                {"name" name "path" rel "type" "file"})))
          names)))

;; ── the routes ───────────────────────────────────────────────────────────────────────────────────────────────
(def -hosts (atom #{}))     ; the Host values /file and /api answer: this server's loopback address and port
(def -origins (atom #{}))   ; the Origin values a POST /api may name: this server's own

(defn- host-ok? [cfg req] (contains? (deref -hosts) (get (:headers req) "host" "")))

(defn- route-of [req] (first (str/split (:uri req) #"\?")))

(defn- api-post-refusal
  "nil when this POST /api may write; else its answer (415 not JSON, 403 another origin)"
  [cfg req]
  (let [ct (str/lower-case (str/trim (first (str/split (get (:headers req) "content-type" "") #";"))))
        origin (get (:headers req) "origin")]
    (cond (not= ct "application/json") (answer 415)
          (and (some? origin) (not (contains? (deref -origins) origin))) (answer 403)
          :else nil)))

(defn- do-post [cfg req]
  (let [route (route-of req)]
    (cond
      (not (contains? #{"/api/open" "/api/save"} route)) (answer 404)
      (nil? (:project cfg)) (answer 404)
      (not (host-ok? cfg req)) (answer 403)
      :else
      (or (api-post-refusal cfg req)
          (let [n (get (:headers req) "content-length" "")
                body (try (if (re-matches #"[0-9]+" n) (json/read-str (:body req)) {}) (catch Exception e {}))
                body (if (map? body) body {})
                path (let [x (get body "path" "")] (if (string? x) x (str x)))
                p (in-project cfg path)]
            (if (nil? p)
              (json-answer {"ok" false "error" "outside the project"})
              (try
                (if (= route "/api/open")
                  (let [text (read-text p)]
                    (if (nil? text)
                      (json-answer {"ok" false "error" "not UTF-8 text"})
                      (json-answer {"ok" true "path" (get body "path") "text" text})))
                  (if (contains? (deref -undecodable) p)
                    (json-answer {"ok" false "error" "not UTF-8 text: never saved from the page"})
                    (do (write-text p (str (get body "text" "")))
                        (json-answer {"ok" true "path" (get body "path")}))))
                (catch Exception e (json-answer {"ok" false "error" (ex-message e)})))))))))

(defn- do-get [cfg req]
  (let [route (route-of req)]
    (cond
      (= route "/api/init")
      (cond (nil? (:project cfg)) (answer 404)
            (not (host-ok? cfg req)) (answer 403)
            :else (let [root (dirname (:project cfg))
                        text (try (read-text (:project cfg)) (catch Exception e ""))]
                    (json-answer {"file" (basename (:project cfg)) "content" (or text "")
                                  "root" (basename root) "fileTree" (tree cfg root 2)})))
      (= route "/app.css")
      (if (nil? (:css cfg)) (answer 404) (typed 200 "text/css" (or (read-bytes (:css cfg)) "")))
      (= route "/program.wasm")
      (typed 200 "application/wasm" (or (read-bytes (:program cfg)) ""))
      (= route "/file")
      (cond (nil? (:file cfg)) (answer 404)
            (not (host-ok? cfg req)) (answer 403)
            :else (let [b (read-bytes (:file cfg))]
                    (if (nil? b) (answer 404 "" (:file cfg)) (answer 200 b (:file cfg)))))
      (and (contains? #{"/" "/index.html"} route) (some? (:page cfg)))
      (typed 200 "text/html; charset=utf-8" (or (read-bytes (:page cfg)) ""))
      (and (= route "/") (some? (:project cfg)))
      (static (:root cfg) (assoc req :uri "/dom.html"))
      :else (static (:root cfg) req))))

(defn- do-put [cfg req]
  (cond
    (or (not= (route-of req) "/file") (nil? (:file cfg))) (answer 404)
    (not (host-ok? cfg req)) (answer 403)
    (not (re-matches #"[0-9]+" (get (:headers req) "content-length" ""))) (answer 411)
    :else (if (= 0 (f/-hwrite (:file cfg) (:body req) 0)) (answer 204) (answer 500))))

(defn handler [cfg]
  (fn [req]
    (with-isolation
      (case (:method req)
        "GET" (do-get cfg req)
        "HEAD" (static (:root cfg) req)
        "POST" (do-post cfg req)
        "PUT" (do-put cfg req)
        (error-page 501 (str "Unsupported method ('" (:method req) "')"))))))

;; ── the desktop's browser (--open) ───────────────────────────────────────────────────────────────────────────
(defn open-page! [url]
  (let [cmd (cond (or (System/getenv "DISPLAY") (System/getenv "WAYLAND_DISPLAY")) "xdg-open"
                  (= "Darwin\n" (:out (try (host/proc-run ["uname" "-s"] {:out :capture :err :null}) (catch Exception e {}))))
                  "open"
                  :else nil)]
    (when cmd
      (try (host/proc-spawn [cmd url] {:out :null :err :null}) (catch Exception e nil)))))

(defn main [argv]
  (let [o (parse-args argv)
        [root program port] (:pos o)]
    (if (or (nil? program) (> (count (:pos o)) 3))
      (do (binding [*out* *err*]
            (println "usage: serve.wasm <root> <program.wasm> [port] [--file PATH] [--project FILE [--css CSS]] [--page FILE] [--open]"))
          (System/exit 2))
      (let [cfg (assoc o :root root :program program)]
        (net/serve (handler cfg)
                   {:host "127.0.0.1"
                    :port (if port (parse-long port) 8765)
                    :on-listen
                    (fn [p]
                      ;; the cfg the handler closes over is fixed at start; the loopback names come from the port
                      (let [hosts #{(str "127.0.0.1:" p) (str "localhost:" p)}]
                        (reset! -hosts hosts)
                        (reset! -origins (set (map (fn [h] (str "http://" h)) hosts))))
                      (let [url (str "http://127.0.0.1:" p "/")
                            edge (cond (:file o) (str ", file " (:file o))
                                       (:project o) (str ", project " (:project o))
                                       (:page o) (str ", page " (:page o))
                                       :else "")]
                        (println (str "vs-term browser host: " url "  (program " program edge ")"))
                        (flush)
                        (when (:open o) (open-page! url))))})
        0))))

