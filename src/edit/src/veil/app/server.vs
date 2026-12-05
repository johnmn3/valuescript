(ns veil.app.server
  "Veil editor server — request dispatch + HTML shell + git-output
   parsing.

   The whole server is this namespace. Route decisions, parameter
   validation, git command composition + output parsing and response
   composition are written in-language; the Node plumbing (PeerServer +
   the provider modules, the vs-runtime bring-up and the .vs precompile
   cache, the PTY terminal sessions, the fs walk, path resolution, child
   processes) is host interop at the end of this file, and the launcher
   pair
   editFile / closeEditor is what the e2e rows construct the server
   through (installed into the booted runtime, read through $ns). The
   handler is attached to the started PeerServer instance
   (`_handleRequest` replaced after start).

   Platform contract (the plain JS object -platform builds):

     title, css, bootJS, initState  :string
     rootDir         :string                   editor root (abs)
     resolveVeil     (relPath) -> file|nil     path-safe against src/
     resolveRoot     (relPath) -> abs|nil      path-safe against rootDir
     resolveLang     (relPath) -> file|nil     path-safe against vs/ (the language tree)
     readFile        (file) -> string          throws on miss
     readFileBytes   (file) -> Buffer          throws on miss (wasm + artifacts)
     fileExists      (file) -> boolean
     writeFile       (abs, text) -> nil        mkdirp'd by caller side
     mkdirp          (abs) -> nil              recursive dir create
     mkdirpParent    (abs) -> nil              ensure dirname exists
     rename          (from, to) -> nil
     rmrf            (abs) -> nil              recursive force remove
     scanTree        () -> tree                fresh file-tree scan
     compileVs       (file, relPath) -> string precompiled ES module
     execShell       (cmd, timeoutMs) -> {ok, output} |
                                         {ok:false, error, stdout, stderr}
     gitCommit       (message) -> execShell shape (temp-file -F trick)
     termNew         () -> {ok, id} | {ok:false, error}
     termExists      (id) -> boolean
     termAttach      (id, req, res) -> nil     SSE headers+replay+track
     termInput       (id, text) -> boolean     found?
     termWrite       (id, str) -> boolean      raw stdin write (resize)
     termClose       (id) -> nil
     readBodyText    (req) -> Promise<string>
     origHandler     (req, res) -> any         PeerServer fallback")

;; ── response helpers ───────────────────────────────────────────

(defn- send-json [res status obj]
  (.writeHead res status (js-obj "Content-Type" "application/json"))
  (.end res (js/JSON.stringify obj)))

(defn- send-text [res status body]
  (.writeHead res status (js-obj "Content-Type" "text/plain"))
  (.end res body))

(defn- send-body [res status content-type body]
  (.writeHead res status
    (js-obj "Content-Type" content-type "Cache-Control" "no-cache"))
  (.end res body))

;; ── HTML shell ─────────────────────────────────────────────────

(defn- html-shell [title init-state-json]
  (str "<!DOCTYPE html>\n"
       "<html lang=\"en\">\n"
       "<head>\n"
       "  <meta charset=\"utf-8\">\n"
       "  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n"
       "  <title>" title "</title>\n"
       "  <link rel=\"stylesheet\" href=\"/veil.css\">\n"
       "  <style>\n"
       "    #veil-boot {\n"
       "      position: fixed; inset: 0; display: flex; flex-direction: column;\n"
       "      align-items: center; justify-content: center; font-family: ui-monospace,Menlo,Consolas,monospace;\n"
       "      background: #1e1e2e; color: #cdd6f4; z-index: 9999;\n"
       "      transition: opacity .2s;\n"
       "    }\n"
       "    #veil-boot.done { opacity: 0; pointer-events: none; }\n"
       "    #veil-boot-logo { font-size: 32px; letter-spacing: 4px; margin-bottom: 20px; color: #89b4fa; }\n"
       "    #veil-boot-status { font-size: 13px; color: #a6adc8; margin-bottom: 14px; }\n"
       "    #veil-boot-bar { width: 320px; height: 3px; background: #313244; border-radius: 2px; overflow: hidden; }\n"
       "    #veil-boot-bar > div { height: 100%; width: 0; background: #89b4fa; transition: width .25s ease-out; }\n"
       "    #veil-boot-tip { margin-top: 30px; font-size: 11px; color: #6c7086; max-width: 380px; text-align: center; line-height: 1.5; }\n"
       "    #veil-boot-err { margin-top: 18px; padding: 10px 14px; background: #f38ba8; color: #1e1e2e; border-radius: 4px; font-size: 12px; white-space: pre; max-width: 80ch; display: none; }\n"
       "  </style>\n"
       "</head>\n"
       "<body>\n"
       "  <div id=\"veil-boot\" data-testid=\"veil-boot\">\n"
       "    <div id=\"veil-boot-logo\">VEIL</div>\n"
       "    <div id=\"veil-boot-status\" data-testid=\"veil-boot-status\">booting…</div>\n"
       "    <div id=\"veil-boot-bar\"><div data-testid=\"veil-boot-bar-fill\"></div></div>\n"
       "    <div id=\"veil-boot-tip\">First load compiles the editor from source (~30–75s). Subsequent loads will be faster.</div>\n"
       "    <pre id=\"veil-boot-err\" data-testid=\"veil-boot-err\"></pre>\n"
       "  </div>\n"
       "  <div id=\"app\"></div>\n"
       "  <script>\n"
       "    window.__VEIL_INIT = " init-state-json ";\n"
       "    window.__VEIL_BOOT_STATE = { t0: performance.now() };\n"
       ;; the kernel floor needs the wasm runtime wired; in a page the only
       ;; switch is this global (no process.env), read by V.init — set before
       ;; the module script so the boot text does not have to know.
       "    window.__VS_WASM_RUNTIME = true;\n"
       "    window.__veilBootProgress = function(msg, pct) {\n"
       "      const s = document.getElementById('veil-boot-status');\n"
       "      const f = document.querySelector('#veil-boot-bar > div');\n"
       "      if (s && msg != null) s.textContent = msg;\n"
       "      if (f && pct != null) f.style.width = Math.max(0, Math.min(100, pct)) + '%';\n"
       "    };\n"
       "    window.__veilBootDone = function() {\n"
       "      const el = document.getElementById('veil-boot');\n"
       "      if (!el) return;\n"
       "      el.classList.add('done');\n"
       "      setTimeout(() => el.remove(), 250);\n"
       "    };\n"
       "    window.__veilBootError = function(err) {\n"
       "      const s = document.getElementById('veil-boot-status');\n"
       "      const e = document.getElementById('veil-boot-err');\n"
       "      if (s) s.textContent = 'boot error';\n"
       "      if (e) { e.style.display = 'block'; e.textContent = (err && err.stack) || String(err); }\n"
       "    };\n"
       "  </script>\n"
       "  <script type=\"module\" src=\"/boot.js\"></script>\n"
       "</body>\n"
       "</html>"))

;; ── git output parsers (pure string logic) ─────────────────────

;; Control characters built at runtime — literal control bytes in
;; source are invisible and reader-fragile.
(def ^:private US  (js/String.fromCharCode 31))   ; unit separator (git pretty-format field delim)
(def ^:private NAK (js/String.fromCharCode 21))   ; Ctrl-U — clears the in-progress readline prompt

(defn- parse-git-status
  "git status --porcelain → JS array of {file, status}."
  [output]
  (let [files (js/Array.of)
        lines (.split output "\n")]
    (loop [i 0]
      (when (< i (.-length lines))
        (let [line (vs.core/aget lines i)]
          (when (and line (>= (.-length line) 3))
            (let [xy   (.slice line 0 2)
                  file (.trim (.slice line 3))
                  status (cond
                           (= xy "??") "??"
                           (or (= (.slice xy 1 2) "M") (= (.slice xy 0 1) "M")) "M"
                           (= (.slice xy 0 1) "A") "A"
                           (or (= (.slice xy 1 2) "D") (= (.slice xy 0 1) "D")) "D"
                           (= (.slice xy 0 1) "R") "R"
                           :else (.trim xy))]
              (when (not= file "")
                (.push files (js-obj "file" file "status" status))))))
        (recur (inc i))))
    files))

(defn- parse-git-log
  "git log --oneline → JS array of {hash, message}."
  [output]
  (let [commits (js/Array.of)
        lines (.split output "\n")]
    (loop [i 0]
      (when (< i (.-length lines))
        (let [line (vs.core/aget lines i)]
          (when (not= (.trim line) "")
            (let [space-idx (__vs-rt-str-find line " " 0)]
              (if (and (some? space-idx) (> space-idx 0))
                (.push commits (js-obj "hash" (.slice line 0 space-idx)
                                       "message" (.slice line (inc space-idx))))
                (.push commits (js-obj "hash" (.trim line) "message" ""))))))
        (recur (inc i))))
    commits))

(defn- parse-git-file-log
  "git log --pretty=%h␟%cr␟%an␟%s output → JS array of
   {hash, when, author, subject} (unit-separator-delimited)."
  [output]
  (let [commits (js/Array.of)
        lines (.split output "\n")]
    (loop [i 0]
      (when (< i (.-length lines))
        (let [line (vs.core/aget lines i)]
          (when (not= line "")
            (let [parts (.split line US)]
              (.push commits (js-obj "hash"    (or (vs.core/aget parts 0) "")
                                     "when"    (or (vs.core/aget parts 1) "")
                                     "author"  (or (vs.core/aget parts 2) "")
                                     "subject" (or (vs.core/aget parts 3) ""))))))
        (recur (inc i))))
    commits))

(defn- parse-git-branches
  "git branch --all --no-color → {current, all: [{name, remote}]}.
   Skips the `remotes/... -> ...` HEAD alias lines."
  [output]
  (let [all (js/Array.of)
        lines (.split output "\n")]
    (loop [i 0 current ""]
      (if (>= i (.-length lines))
        (js-obj "current" current "all" all)
        (let [line (vs.core/aget lines i)]
          (if (= (.trim line) "")
            (recur (inc i) current)
            (let [marked (.startsWith line "* ")
                  name   (.trim (.replace line (js/RegExp. "^[*+ ]+") ""))]
              (if (and (.startsWith name "remotes/") (.includes name " -> "))
                (recur (inc i) current)
                (do (.push all (js-obj "name" name
                                       "remote" (.startsWith name "remotes/")))
                    (recur (inc i) (if marked name current)))))))))))

;; ── shared route shapes ────────────────────────────────────────

(defn- js-num-or
  "JS `Number(x) || dflt` semantics: NaN, ±0, and non-numerics all
   take the default (VS `or` would pass NaN/0 through — Clojure
   truthiness)."
  [x dflt]
  (let [n (js/Number x)]
    (if (or (not (js/Number.isFinite n)) (== n 0)) dflt n)))

(defn- exec-ok-or-error
  "Shape for the git mutation routes: 200 {ok true, output} on
   success, 200 {ok false, error} on failure (stderr preferred)."
  [res r]
  (if (vs.core/aget r "ok")
    (send-json res 200 (js-obj "ok" true "output" (vs.core/aget r "output")))
    (send-json res 200 (js-obj "ok" false
                               "error" (or (vs.core/aget r "stderr")
                                           (vs.core/aget r "error"))))))

(defn- with-json-body*
  "Collect the request body, JSON-parse it, and hand it to `f`.
   Malformed JSON / a throwing `f` → `err-status` {ok false, error}.
   `empty-default` (a JSON string or nil): substitute for an empty
   body — the term routes' `JSON.parse(body || '{}')` shape."
  [platform req res err-status empty-default f]
  (-> ((vs.core/aget platform "readBodyText") req)
      (.then (fn [body]
               (try
                 (f (js/JSON.parse
                      (if (and empty-default (or (nil? body) (= body "")))
                        empty-default
                        body)))
                 (catch :default e
                   (send-json res err-status
                     (js-obj "ok" false "error" (or (.-message e) "bad body")))))))
      (.catch (fn [e]
                (send-json res err-status
                  (js-obj "ok" false "error" (or (and e (.-message e)) "read failed")))))))

(defn- with-json-body [platform req res f]
  (with-json-body* platform req res 500 nil f))

;; ── file-route path validation ─────────────────────────────────

;; ── static mime by extension (the language-tree route) ─────────

(defn- mime-for [pathname]
  (cond
    (or (.endsWith pathname ".js") (.endsWith pathname ".mjs")) "application/javascript; charset=utf-8"
    (.endsWith pathname ".wasm") "application/wasm"
    (.endsWith pathname ".json") "application/json; charset=utf-8"
    (.endsWith pathname ".css")  "text/css; charset=utf-8"
    :else "text/plain; charset=utf-8"))

(defn- bad-rel-path? [rel]
  (or (nil? rel) (= rel "") (.includes (str rel) "..")))

;; ── the request handler ────────────────────────────────────────

(defn make-request-handler
  "Build the request handler the launcher attaches as
   PeerServer._handleRequest. Returns a function of [req res]."
  [platform]
  (fn [req res]
    (let [host     (or (vs.core/aget (.-headers req) "host") "localhost")
          url      (js/URL. (.-url req) (str "http://" host))
          pathname (.-pathname url)
          method   (.-method req)
          root     (vs.core/aget platform "rootDir")]
      ;; CORS headers required for SharedArrayBuffer in browsers
      (.setHeader res "Cross-Origin-Opener-Policy"   "same-origin")
      (.setHeader res "Cross-Origin-Embedder-Policy" "credentialless")
      (cond
        ;; HTML shell
        (or (= pathname "/") (= pathname "/index.html"))
        (do (.writeHead res 200
              (js-obj "Content-Type" "text/html; charset=utf-8"
                      "Cache-Control" "no-cache, no-store"))
            (.end res (html-shell (vs.core/aget platform "title")
                                  (vs.core/aget platform "initState"))))

        (= pathname "/veil.css")
        (send-body res 200 "text/css; charset=utf-8" (vs.core/aget platform "css"))

        (= pathname "/boot.js")
        (send-body res 200 "application/javascript; charset=utf-8"
                   (vs.core/aget platform "bootJS"))

        ;; AOT-compiled vs namespace as an ES module: the browser
        ;; imports it and calls install($, $ns) to skip the
        ;; in-browser compile (~9s saved on cold boot).
        ;; /compiled/veil/app/tabs.vs.js → src/veil/app/tabs.vs
        (and (.startsWith pathname "/compiled/") (.endsWith pathname ".vs.js"))
        (let [rel  (.slice pathname (.-length "/compiled/")
                           (- (.-length pathname) (.-length ".js")))
              file ((vs.core/aget platform "resolveVeil") rel)]
          (if (or (nil? file) (not ((vs.core/aget platform "fileExists") file)))
            (send-text res 404 "Not found")
            (try
              (let [out ((vs.core/aget platform "compileVs") file rel)]
                (.writeHead res 200
                  (js-obj "Content-Type" "application/javascript; charset=utf-8"
                          "Cache-Control" "no-cache"
                          "Access-Control-Allow-Origin" "*"))
                (.end res out))
              (catch :default e
                ;; 404 so the browser loader falls back to the source.
                (send-text res 404
                  (str "compile error: " (or (.-message e) "unknown")))))))

        ;; src/edit/ source files (browser loader + imports). .js files
        ;; are ESM — MIME must be application/javascript or the
        ;; browser refuses to import them.
        (.startsWith pathname "/veil/")
        (let [rel  (.slice pathname 1)
              file ((vs.core/aget platform "resolveVeil") rel)]
          (if (and file ((vs.core/aget platform "fileExists") file))
            (try
              (let [src  ((vs.core/aget platform "readFile") file)
                    mime (if (or (.endsWith pathname ".js")
                                 (.endsWith pathname ".mjs"))
                           "application/javascript; charset=utf-8"
                           "text/plain; charset=utf-8")]
                (.writeHead res 200
                  (js-obj "Content-Type" mime
                          "Cache-Control" "no-cache"
                          "Access-Control-Allow-Origin" "*"))
                (.end res src))
              (catch :default _ (send-text res 404 "Not found")))
            (send-text res 404 "Not found")))

        ;; the language tree (vs/): the boot artifacts at /vs/src/vs/…, the
        ;; kernel wasm and the .vscache seeds beside them. The artifacts live
        ;; under vs/, and every browser-side importer names them by this one
        ;; URL prefix, so a page holds ONE instance; without this leg the
        ;; browser boot graph 404s.
        ;;
        (.startsWith pathname "/vs/")
        (let [rel  (.slice pathname (.-length "/vs/"))
              file ((vs.core/aget platform "resolveLang") rel)]
          (if (and file ((vs.core/aget platform "fileExists") file))
            ;; bytes first, headers after — a directory / unreadable file 404s
            ;; before anything is sent (a throw after writeHead cannot be answered)
            (try
              (let [bytes ((vs.core/aget platform "readFileBytes") file)]
                (.writeHead res 200
                  (js-obj "Content-Type" (mime-for pathname)
                          "Cache-Control" "no-cache"
                          "Access-Control-Allow-Origin" "*"))
                (.end res bytes))
              (catch :default _ (send-text res 404 "Not found")))
            (send-text res 404 "Not found")))

        ;; ── file ops ────────────────────────────────────────────
        (and (= pathname "/api/save") (= method "POST"))
        (with-json-body platform req res
          (fn [body]
            (let [rel  (or (vs.core/aget body "path") (vs.core/aget platform "initialFile") "untitled.vs")
                  abs  ((vs.core/aget platform "resolveRoot") rel)]
              (if (nil? abs)
                (send-json res 500 (js-obj "ok" false "error" "path outside root"))
                (do ((vs.core/aget platform "writeFile") abs (vs.core/aget body "text"))
                    (send-json res 200 (js-obj "ok" true)))))))

        (and (= pathname "/api/open") (= method "POST"))
        (with-json-body platform req res
          (fn [body]
            (let [rel (vs.core/aget body "path")
                  abs ((vs.core/aget platform "resolveRoot") rel)]
              (if (nil? abs)
                (send-json res 500 (js-obj "ok" false "error" "path outside root"))
                (let [text ((vs.core/aget platform "readFile") abs)]
                  (send-json res 200
                    (js-obj "ok" true "text" text "path" rel)))))))

        (and (= pathname "/api/exec") (= method "POST"))
        (with-json-body platform req res
          (fn [body]
            (let [r ((vs.core/aget platform "execShell") (vs.core/aget body "command") 10000)]
              ;; original replies ok:true with stderr/stdout text even
              ;; on failure — the terminal shows whatever came back
              (send-json res 200
                (js-obj "ok" true
                        "output" (if (vs.core/aget r "ok")
                                   (vs.core/aget r "output")
                                   (or (vs.core/aget r "stderr") (vs.core/aget r "stdout")
                                       (vs.core/aget r "error"))))))))

        ;; ── git reads ───────────────────────────────────────────
        (and (= pathname "/api/git/status") (= method "POST"))
        (let [r ((vs.core/aget platform "execShell") "git status --porcelain" 5000)]
          (if (vs.core/aget r "ok")
            (send-json res 200 (js-obj "ok" true
                                       "files" (parse-git-status (vs.core/aget r "output"))))
            (send-json res 200 (js-obj "ok" false "files" (js/Array.of)
                                       "error" (vs.core/aget r "error")))))

        (and (= pathname "/api/git/diff") (= method "POST"))
        (with-json-body platform req res
          (fn [body]
            (let [file (vs.core/aget body "file")
                  r ((vs.core/aget platform "execShell")
                     (str "git diff -- " (js/JSON.stringify file)) 5000)]
              ;; failure still answers ok:true with whatever stdout came back
              (send-json res 200
                (js-obj "ok" true "diff" (if (vs.core/aget r "ok")
                                           (vs.core/aget r "output")
                                           (or (vs.core/aget r "stdout") "")))))))

        (and (= pathname "/api/git/log") (= method "GET"))
        (let [r ((vs.core/aget platform "execShell") "git log --oneline -20" 5000)]
          (if (vs.core/aget r "ok")
            (send-json res 200 (js-obj "ok" true
                                       "commits" (parse-git-log (vs.core/aget r "output"))))
            (send-json res 200 (js-obj "ok" false "commits" (js/Array.of)
                                       "error" (vs.core/aget r "error")))))

        (and (= pathname "/api/git/file-log") (= method "POST"))
        (with-json-body platform req res
          (fn [body]
            (let [file (vs.core/aget body "file")]
              (if (or (nil? file) (= file ""))
                (send-json res 400 (js-obj "ok" false "error" "no file"))
                ;; Clamp; fetch one extra to detect "has more".
                (let [n (long (js/Math.max 1 (js/Math.min 500 (js-num-or (vs.core/aget body "limit") 20))))
                      s (long (js/Math.max 0 (js-num-or (vs.core/aget body "skip") 0)))
                      fetched (inc n)
                      r ((vs.core/aget platform "execShell")
                         (str "git log --no-color --skip=" s " -" fetched
                              " --pretty=format:'%h" US "%cr" US "%an" US "%s' -- "
                              (js/JSON.stringify file))
                         8000)]
                  (if (vs.core/aget r "ok")
                    (let [commits (parse-git-file-log (vs.core/aget r "output"))
                          has-more (> (.-length commits) n)
                          pruned (if has-more (.slice commits 0 n) commits)]
                      (send-json res 200
                        (js-obj "ok" true "commits" pruned "hasMore" has-more
                                "skip" s "limit" n)))
                    (send-json res 200 (js-obj "ok" false "commits" (js/Array.of)
                                               "error" (vs.core/aget r "error")))))))))

        (and (= pathname "/api/git/show") (= method "POST"))
        (with-json-body platform req res
          (fn [body]
            (let [hash (vs.core/aget body "hash")
                  file (vs.core/aget body "file")]
              (if (or (nil? hash) (= hash "") (nil? file) (= file ""))
                (send-json res 400 (js-obj "ok" false "error" "need hash+file"))
                (let [r ((vs.core/aget platform "execShell")
                         (str "git show --no-color " (js/JSON.stringify hash)
                              " -- " (js/JSON.stringify file))
                         10000)]
                  (send-json res 200
                    (js-obj "ok" true "diff" (if (vs.core/aget r "ok")
                                               (vs.core/aget r "output")
                                               (or (vs.core/aget r "stdout") "")))))))))

        (and (= pathname "/api/git/branch") (= method "GET"))
        (let [r ((vs.core/aget platform "execShell") "git rev-parse --abbrev-ref HEAD" 5000)]
          (if (vs.core/aget r "ok")
            (send-json res 200 (js-obj "ok" true "branch" (.trim (vs.core/aget r "output"))))
            (send-json res 200 (js-obj "ok" false "branch" ""
                                       "error" (vs.core/aget r "error")))))

        (and (= pathname "/api/git/branches") (= method "GET"))
        (let [r ((vs.core/aget platform "execShell") "git branch --all --no-color" 5000)]
          (if (vs.core/aget r "ok")
            (let [parsed (parse-git-branches (vs.core/aget r "output"))]
              (send-json res 200 (js-obj "ok" true
                                         "current" (vs.core/aget parsed "current")
                                         "all" (vs.core/aget parsed "all"))))
            (send-json res 200 (js-obj "ok" false "error" (vs.core/aget r "error")
                                       "all" (js/Array.of)))))

        ;; ── git mutations ───────────────────────────────────────
        (and (= pathname "/api/git/stage") (= method "POST"))
        (with-json-body platform req res
          (fn [body]
            (let [r ((vs.core/aget platform "execShell")
                     (str "git add -- " (js/JSON.stringify (vs.core/aget body "file"))) 10000)]
              (if (vs.core/aget r "ok")
                (send-json res 200 (js-obj "ok" true))
                (send-json res 200 (js-obj "ok" false "error" (vs.core/aget r "error")))))))

        (and (= pathname "/api/git/unstage") (= method "POST"))
        (with-json-body platform req res
          (fn [body]
            (let [r ((vs.core/aget platform "execShell")
                     (str "git reset HEAD -- " (js/JSON.stringify (vs.core/aget body "file"))) 10000)]
              (if (vs.core/aget r "ok")
                (send-json res 200 (js-obj "ok" true))
                (send-json res 200 (js-obj "ok" false "error" (vs.core/aget r "error")))))))

        (and (= pathname "/api/git/commit") (= method "POST"))
        (with-json-body platform req res
          (fn [body]
            (let [message (vs.core/aget body "message")]
              (if (or (nil? message) (= (.trim (str message)) ""))
                (send-json res 400 (js-obj "ok" false "error" "empty message"))
                (exec-ok-or-error res ((vs.core/aget platform "gitCommit") (str message)))))))

        (and (= pathname "/api/git/discard") (= method "POST"))
        (with-json-body platform req res
          (fn [body]
            (let [r ((vs.core/aget platform "execShell")
                     (str "git checkout -- " (js/JSON.stringify (vs.core/aget body "file"))) 10000)]
              (if (vs.core/aget r "ok")
                (send-json res 200 (js-obj "ok" true))
                (send-json res 200 (js-obj "ok" false "error" (vs.core/aget r "error")))))))

        (and (= pathname "/api/git/checkout") (= method "POST"))
        (with-json-body platform req res
          (fn [body]
            (let [branch (vs.core/aget body "branch")]
              (if (or (nil? branch) (= branch ""))
                (send-json res 400 (js-obj "ok" false "error" "no branch"))
                ;; Strip the remotes/ prefix (git tracks the remote
                ;; automatically on first checkout of a remote name).
                (let [bare (.replace (str branch)
                                     (js/RegExp. "^remotes/[^/]+/") "")
                      cmd (if (vs.core/aget body "create")
                            (str "git checkout -b " (js/JSON.stringify bare))
                            (str "git checkout " (js/JSON.stringify bare)))]
                  (exec-ok-or-error res ((vs.core/aget platform "execShell") cmd 15000)))))))

        (and (= pathname "/api/git/pull") (= method "POST"))
        (exec-ok-or-error res ((vs.core/aget platform "execShell") "git pull --ff-only" 60000))

        (and (= pathname "/api/git/push") (= method "POST"))
        (exec-ok-or-error res ((vs.core/aget platform "execShell") "git push" 60000))

        ;; ── terminal sessions ───────────────────────────────────
        (and (= pathname "/api/term/new") (= method "POST"))
        (let [r ((vs.core/aget platform "termNew"))]
          (if (vs.core/aget r "ok")
            (send-json res 200 (js-obj "ok" true "id" (vs.core/aget r "id")))
            (send-json res 500 (js-obj "ok" false "error" (vs.core/aget r "error")))))

        (and (= method "GET")
             (.match pathname (js/RegExp. "^/api/term/([^/]+)/stream$")))
        (let [m  (.match pathname (js/RegExp. "^/api/term/([^/]+)/stream$"))
              id (vs.core/aget m 1)]
          (if-not ((vs.core/aget platform "termExists") id)
            (do (.writeHead res 404) (.end res "no session"))
            ;; SSE mechanics (headers, buffer replay, client tracking,
            ;; close hook) are stream plumbing — platform-side.
            ((vs.core/aget platform "termAttach") id req res)))

        (and (= method "POST")
             (.match pathname (js/RegExp. "^/api/term/([^/]+)/input$")))
        (let [m  (.match pathname (js/RegExp. "^/api/term/([^/]+)/input$"))
              id (vs.core/aget m 1)]
          (if-not ((vs.core/aget platform "termExists") id)
            (do (.writeHead res 404) (.end res "no session"))
            ;; bad JSON answers 400; empty body reads as {} — original shape
            (with-json-body* platform req res 400 "{}"
              (fn [body]
                (let [text (vs.core/aget body "text")]
                  (when (string? text)
                    ((vs.core/aget platform "termInput") id text))
                  (send-json res 200 (js-obj "ok" true)))))))

        (and (= method "POST")
             (.match pathname (js/RegExp. "^/api/term/([^/]+)/close$")))
        (let [m  (.match pathname (js/RegExp. "^/api/term/([^/]+)/close$"))
              id (vs.core/aget m 1)]
          ((vs.core/aget platform "termClose") id)
          (send-json res 200 (js-obj "ok" true)))

        ;; No PTY ioctl without node-pty — `stty` inside the bash
        ;; updates the PTY dimensions that new children inherit
        ;; (full-screen TUIs that only check SIGWINCH won't redraw).
        (and (= method "POST")
             (.match pathname (js/RegExp. "^/api/term/([^/]+)/resize$")))
        (let [m  (.match pathname (js/RegExp. "^/api/term/([^/]+)/resize$"))
              id (vs.core/aget m 1)]
          (if-not ((vs.core/aget platform "termExists") id)
            (do (.writeHead res 404) (.end res "no session"))
            (with-json-body* platform req res 400 "{}"
              (fn [body]
                (let [c (long (js/Math.max 10 (js/Math.min 1000 (js-num-or (vs.core/aget body "cols") 80))))
                      r (long (js/Math.max 5  (js/Math.min 500  (js-num-or (vs.core/aget body "rows") 24))))]
                  ;; NAK (Ctrl-U) clears any in-progress
                  ;; prompt before the stty write.
                  ((vs.core/aget platform "termWrite") id
                   (str NAK "stty cols " c " rows " r "\n"))
                  (send-json res 200 (js-obj "ok" true)))))))

        ;; ── file tree ───────────────────────────────────────────
        (and (= pathname "/api/files") (= method "GET"))
        (send-json res 200 (js-obj "tree" ((vs.core/aget platform "scanTree"))))

        (and (= pathname "/api/file/create") (= method "POST"))
        (with-json-body platform req res
          (fn [body]
            (let [rel  (vs.core/aget body "path")
                  kind (vs.core/aget body "kind")]
              (if (bad-rel-path? rel)
                (send-json res 400 (js-obj "ok" false "error" "bad path"))
                (let [abs ((vs.core/aget platform "resolveRoot") rel)]
                  (cond
                    (nil? abs)
                    (send-json res 400 (js-obj "ok" false "error" "path outside root"))
                    ((vs.core/aget platform "fileExists") abs)
                    (send-json res 409 (js-obj "ok" false "error" "exists"))
                    :else
                    (do (if (= kind "dir")
                          ((vs.core/aget platform "mkdirp") abs)
                          (do ((vs.core/aget platform "mkdirpParent") abs)
                              ((vs.core/aget platform "writeFile") abs "")))
                        (send-json res 200
                          (js-obj "ok" true "tree" ((vs.core/aget platform "scanTree")))))))))))

        (and (= pathname "/api/file/rename") (= method "POST"))
        (with-json-body platform req res
          (fn [body]
            (let [from (vs.core/aget body "from")
                  to   (vs.core/aget body "to")]
              (if (or (bad-rel-path? from) (bad-rel-path? to))
                (send-json res 400 (js-obj "ok" false "error" "bad path"))
                (let [abs-from ((vs.core/aget platform "resolveRoot") from)
                      abs-to   ((vs.core/aget platform "resolveRoot") to)]
                  (cond
                    (or (nil? abs-from) (nil? abs-to))
                    (send-json res 400 (js-obj "ok" false "error" "path outside root"))
                    (not ((vs.core/aget platform "fileExists") abs-from))
                    (send-json res 404 (js-obj "ok" false "error" "not found"))
                    ((vs.core/aget platform "fileExists") abs-to)
                    (send-json res 409 (js-obj "ok" false "error" "target exists"))
                    :else
                    (do ((vs.core/aget platform "mkdirpParent") abs-to)
                        ((vs.core/aget platform "rename") abs-from abs-to)
                        (send-json res 200
                          (js-obj "ok" true "tree" ((vs.core/aget platform "scanTree")))))))))))

        (and (= pathname "/api/file/delete") (= method "POST"))
        (with-json-body platform req res
          (fn [body]
            (let [rel (vs.core/aget body "path")]
              (if (bad-rel-path? rel)
                (send-json res 400 (js-obj "ok" false "error" "bad path"))
                (let [abs ((vs.core/aget platform "resolveRoot") rel)]
                  (cond
                    (or (nil? abs) (= abs root))
                    (send-json res 400 (js-obj "ok" false "error" "path outside root"))
                    (not ((vs.core/aget platform "fileExists") abs))
                    (send-json res 404 (js-obj "ok" false "error" "not found"))
                    :else
                    (do ((vs.core/aget platform "rmrf") abs)
                        (send-json res 200
                          (js-obj "ok" true "tree" ((vs.core/aget platform "scanTree")))))))))))

        :else
        ((vs.core/aget platform "origHandler") req res)))))

;; ═══════════════════════════════════════════════════════════════════
;; The Node plumbing: host interop written from .vs — node:fs /
;; node:path / node:child_process / node:crypto through
;; process.getBuiltinModule, the boot artifacts and the
;; provider + peer-server modules through (js/import …), the PTY
;; sessions, the on-disk precompile cache, the fs walk, and the
;; launcher pair editFile / closeEditor the e2e rows construct
;; this server through.
;; ═══════════════════════════════════════════════════════════════════

(defn- -node [nm] (js/process.getBuiltinModule nm))
(def -fs     (-node "node:fs"))
(def -path   (-node "node:path"))
(def -cp     (-node "node:child_process"))
(def -url    (-node "node:url"))
(def -crypto (-node "node:crypto"))
;; this artifact's directory (src/veil/app — where server.vs.js is emitted)
(def -dirname (.dirname -path (.fileURLToPath -url (.-url js/import.meta))))
(def -NUL (js/String.fromCharCode 0))
(def TERM_BUFFER_MAX (* 64 1024))
(def -PRECOMPILE-VERSION "v1")

;; Module state, one per runtime that installs this namespace (so one per
;; process in practice): the live editors by port, the PTY sessions by id, the
;; id counter, the one-shot boot promise, the in-memory precompile cache, and
;; the two boot-artifact modules the boot loads.
(def -state (js-obj "editors"      (js/Reflect.construct js/Map (js/Array.of))
                    "termSessions" (js/Reflect.construct js/Map (js/Array.of))
                    "nextTermId"   0
                    "initPromise"  nil
                    "inMemCache"   (js/Reflect.construct js/Map (js/Array.of))
                    "core"         nil
                    "compileNs"    nil))

;; ── PTY terminal sessions ──────────────────────────────────────────
;; No node-pty: util-linux's `script(1)` wraps bash in a real PTY and
;; forwards its bytes through its own stdio, so it spawns as a normal
;; child process. A session is {id proc clients buffer}; the buffer keeps
;; the last ~64KB so a reconnecting client sees recent history.

(defn- -sse-frame
  "SSE frame: `data: <line>` per line (newlines in data must be emitted as
   multiple data: lines), terminated by a blank line."
  [text]
  (.concat (.join (.map (.split text (js/RegExp. "\\r?\\n")) (fn [l] (.concat "data: " l))) "\n")
           "\n\n"))

(defn- -term-broadcast! [session text]
  (vs.core/aset session "buffer" (.slice (.concat (vs.core/aget session "buffer") text) (- 0 TERM_BUFFER_MAX)))
  (let [payload (-sse-frame text)]
    (.forEach (vs.core/aget session "clients")
              (fn [res] (try (.write res payload) (catch :default _ nil))))))

(defn- -term-exit! [session id code]
  (vs.core/aset session "buffer"
        (.concat (vs.core/aget session "buffer") "\n[session " id " exited (" (js/String code) ")]\n"))
  (.forEach (vs.core/aget session "clients")
            (fn [res] (try (do (.write res (.concat "event: end\ndata: " (js/String code) "\n\n"))
                               (.end res))
                           (catch :default _ nil))))
  (.clear (vs.core/aget session "clients"))
  (.delete (vs.core/aget -state "termSessions") id))

(defn- -term-spawn [cwd]
  (let [n (+ (vs.core/aget -state "nextTermId") 1)]
    (vs.core/aset -state "nextTermId" n)
    (let [id      (js/String n)
          env     (js/Object.assign (js-obj) js/process.env (js-obj "TERM" "xterm-256color"))
          proc    (.spawn -cp "script"
                          (js/Array.of "-q" "-f" "-c" "bash --noediting -i" "/dev/null")
                          (js-obj "cwd" cwd "stdio" (js/Array.of "pipe" "pipe" "pipe") "env" env))
          session (js-obj "id" id "proc" proc
                          "clients" (js/Reflect.construct js/Set (js/Array.of))
                          "buffer" "")
          on-data (fn [data] (-term-broadcast! session (.toString data "utf8")))]
      (.on (.-stdout proc) "data" on-data)
      (.on (.-stderr proc) "data" on-data)
      (.on proc "exit" (fn [code] (-term-exit! session id code)))
      (.set (vs.core/aget -state "termSessions") id session)
      session)))

(defn- -term-close! [id]
  (let [s (.get (vs.core/aget -state "termSessions") id)]
    (when (not (nil? s))
      (try (.end (.-stdin (.-proc s))) (catch :default _ nil))
      (try (.kill (.-proc s) "SIGHUP") (catch :default _ nil))
      (.forEach (vs.core/aget s "clients") (fn [res] (try (.end res) (catch :default _ nil))))
      (.clear (vs.core/aget s "clients"))
      (.delete (vs.core/aget -state "termSessions") id))))

(defn- -term-attach!
  "SSE attach: headers, buffer replay (so a reconnecting client does not see a
   blank screen), client tracking, close hook."
  [id req res]
  (let [s (.get (vs.core/aget -state "termSessions") id)]
    (if (nil? s)
      (do (.writeHead res 404) (.end res "no session"))
      (do (.writeHead res 200 (js-obj "Content-Type" "text/event-stream; charset=utf-8"
                                      "Cache-Control" "no-cache, no-transform"
                                      "Connection" "keep-alive"
                                      "X-Accel-Buffering" "no"))
          (when (not (js/Object.is (vs.core/aget s "buffer") ""))
            (try (.write res (-sse-frame (vs.core/aget s "buffer"))) (catch :default _ nil)))
          (.add (vs.core/aget s "clients") res)
          (.on req "close" (fn [] (.delete (vs.core/aget s "clients") res)))
          nil))))

(defn- -term-new [rootDir]
  (try (js-obj "ok" true "id" (vs.core/aget (-term-spawn rootDir) "id"))
       (catch :default e (js-obj "ok" false "error" (.-message e)))))

(defn- -term-input! [id text]
  (let [s (.get (vs.core/aget -state "termSessions") id)]
    (if (nil? s)
      false
      (do (.write (.-stdin (.-proc s)) text) true))))

;; ── the vs boot + precompile cache ────────────────────────────────
;; The server runs the vs compile pipeline once per unique source hash and
;; caches the ES module on disk at <repo>/.vscache (gitignored); the browser
;; fetches /compiled/<path>.vs.js and imports it directly.

(defn- -boot!
  "One-shot per process: V.init (bare when a runtime is already booted — an
   opts-bearing init re-creates the slab and orphans the caller's state; the
   eve page pools are deleted, so useTieredPool is gone) + initIR, and the
   emitter the /compiled/ route and the cache use."
  [core jit]
  (vs.core/aset -state "core" core)
  (vs.core/aset -state "compileNs" (.-compileNamespaceToJsModule jit))
  (.then ((.-init core) (if (nil? ((.-_runtimeForJit core))) (js-obj "encrypt" false) (js-obj)))
         (fn [_] ((.-initIR core)) nil)))

(defn- -ensure-init []
  (let [p (vs.core/aget -state "initPromise")]
    (if (not (nil? p))
      p
      (let [p2 (.then (js/Promise.all
                        (js/Array.of (js/import "../../../../../src/vs/core_surface_boot_artifact.mjs")
                                     (js/import "../../../../../src/vs/jit_host_boot_artifact.mjs")))
                      (fn [ms] (-boot! (vs.core/aget ms 0) (vs.core/aget ms 1))))]
        (vs.core/aset -state "initPromise" p2)
        p2))))

(defn- -cache-dir
  ".vscache sits at vs/'s root (four dirs up from src/edit/src/veil/app) — gitignored
   with the other build artifacts."
  []
  (let [dir (.resolve -path -dirname "../../../../../.vscache")]
    (try (.mkdirSync -fs dir (js-obj "recursive" true)) (catch :default _ nil))
    dir))

(defn- -sha256-tagged
  "sha256(tag ‖ NUL ‖ src) as hex — the cache key; bump the tag when the
   compiler's output format changes."
  [tag src]
  (.digest (.update (.update (.update (.createHash -crypto "sha256") tag) -NUL) src) "hex"))

(defn- -compile-fresh [src logicalPath cacheFile]
  (when (nil? (vs.core/aget -state "initPromise")) (throw (js/Error. "vs runtime not initialized yet")))
  (let [result ((vs.core/aget -state "compileNs") src logicalPath)]
    (when (nil? result) (throw (js/Error. "precompile returned null (unsupported form?)")))
    (let [out (.-module result)]
      (try (.writeFileSync -fs cacheFile out "utf-8") (catch :default _ nil))
      out)))

(defn- -compile-cached
  "The precompiled ES module for a .vs file: the in-memory cache, then the
   on-disk cache, then a fresh emit (written to both)."
  [filePath logicalPath]
  (let [src (.readFileSync -fs filePath "utf-8")
        sha (-sha256-tagged -PRECOMPILE-VERSION src)
        mem (vs.core/aget -state "inMemCache")
        hit (.get mem sha)]
    (if (not (nil? hit))
      hit
      (let [cacheFile (.join -path (-cache-dir) (.concat sha ".js"))
            out (if (.existsSync -fs cacheFile)
                  (.readFileSync -fs cacheFile "utf-8")
                  (-compile-fresh src logicalPath cacheFile))]
        (.set mem sha out)
        out))))

;; ── file tree ──────────────────────────────────────────────────────

(def -IGNORE-DIRS
  (js/Reflect.construct js/Set
    (js/Array.of (js/Array.of "node_modules" ".git" ".vscache" "target" ".cljs_node_repl"
                              ".shadow-cljs" "build" "dist" ".next" "__pycache__" ".DS_Store"))))

(defn- -dir-names [dirPath]
  (try (.readdirSync -fs dirPath) (catch :default _ (js/Array.of))))

(defn- -skip-name? [name]
  (or (and (.startsWith name ".") (not (js/Object.is name ".env")))
      (.has -IGNORE-DIRS name)))

(defn- -scan-entry! [entries dirPath rootPath name depth maxDepth]
  (let [fullPath (.join -path dirPath name)]
    (try
      (let [stat    (.statSync -fs fullPath)
            relPath (.relative -path rootPath fullPath)]
        (if (.isDirectory stat)
          (.push entries (js-obj "name" name "path" relPath "type" "dir"
                                 "children" (-scan-dir fullPath rootPath (+ depth 1) maxDepth)))
          (when (.isFile stat)
            (.push entries (js-obj "name" name "path" relPath "type" "file" "size" (.-size stat))))))
      (catch :default _ nil))))

(defn- -entry-order
  "dirs first, then files, alphabetical"
  [a b]
  (if (not (js/Object.is (.-type a) (.-type b)))
    (if (js/Object.is (.-type a) "dir") -1 1)
    (.localeCompare (.-name a) (.-name b))))

(defn- -scan-dir [dirPath rootPath depth maxDepth]
  (if (> depth maxDepth)
    (js/Array.of)
    (let [entries (js/Array.of)
          items   (-dir-names dirPath)
          n       (.-length items)]
      (loop [i 0]
        (when (< i n)
          (let [name (vs.core/aget items i)]
            (when (not (-skip-name? name))
              (-scan-entry! entries dirPath rootPath name depth maxDepth)))
          (recur (+ i 1))))
      (.sort entries (fn [a b] (-entry-order a b)))
      entries)))

(defn- -scan-tree [rootDir] (-scan-dir rootDir rootDir 0 4))

;; ── exec (the handler composes commands; this runs them) ───────────

(defn- -buf-str [b] (if (nil? b) js/undefined (.toString b)))

(defn- -exec-failure [e]
  (js-obj "ok" false "error" (.-message e)
          "stdout" (-buf-str (.-stdout e))
          "stderr" (-buf-str (.-stderr e))))

(defn- -exec-shell [rootDir]
  (fn [cmd timeoutMs]
    (try (js-obj "ok" true
                 "output" (.execSync -cp cmd (js-obj "cwd" rootDir
                                                     "timeout" (js-num-or timeoutMs 10000)
                                                     "encoding" "utf-8"
                                                     "maxBuffer" (* 1024 1024)
                                                     "stdio" (js/Array.of "pipe" "pipe" "pipe"))))
         (catch :default e (-exec-failure e)))))

(defn- -git-commit
  "The message goes through a temp file (-F) to avoid shell escaping."
  [rootDir message]
  (let [msgFile (.join -path rootDir ".git" "COMMIT_EDITMSG_VEIL")]
    (try
      (do (.writeFileSync -fs msgFile (js/String message) "utf-8")
          (js-obj "ok" true
                  "output" (.execSync -cp (.concat "git commit -F " (js/JSON.stringify msgFile))
                                      (js-obj "cwd" rootDir "timeout" 15000 "encoding" "utf-8"
                                              "stdio" (js/Array.of "pipe" "pipe" "pipe")))))
      (catch :default e
        (js-obj "ok" false "error" (.-message e) "stderr" (-buf-str (.-stderr e)))))))

;; ── the platform object ────────────────────────────────────────────

(defn- -resolve-under
  "resolve rel against base; nil when the result escapes base."
  [base rel]
  (let [f (.resolve -path base rel)]
    (if (.startsWith f base) f nil)))

(defn- -read-body-text [req]
  (js/Promise. (fn [ok fail]
                 (let [cell (js-obj "body" "")]
                   (.on req "data" (fn [c] (vs.core/aset cell "body" (.concat (vs.core/aget cell "body") c))))
                   (.on req "end" (fn [] (ok (vs.core/aget cell "body"))))
                   (.on req "error" fail)))))

(defn- -platform [rootDir title veilCSS bootJS initState initialFile veilBase langBase origHandler]
  (js-obj "title"        title
          "css"          veilCSS
          "bootJS"       bootJS
          "initState"    initState
          "rootDir"      rootDir
          "initialFile"  initialFile
          "resolveVeil"  (fn [rel] (-resolve-under veilBase rel))
          "resolveRoot"  (fn [rel] (-resolve-under rootDir rel))
          "resolveLang"  (fn [rel] (-resolve-under langBase rel))
          "readFile"     (fn [f] (.readFileSync -fs f "utf-8"))
          "readFileBytes" (fn [f] (.readFileSync -fs f))
          "fileExists"   (fn [f] (.existsSync -fs f))
          "writeFile"    (fn [abs text] (.writeFileSync -fs abs (if (nil? text) "" text) "utf-8") nil)
          "mkdirp"       (fn [abs] (.mkdirSync -fs abs (js-obj "recursive" true)) nil)
          "mkdirpParent" (fn [abs] (.mkdirSync -fs (.dirname -path abs) (js-obj "recursive" true)) nil)
          "rename"       (fn [from to] (.renameSync -fs from to) nil)
          "rmrf"         (fn [abs] (.rmSync -fs abs (js-obj "recursive" true "force" true)) nil)
          "scanTree"     (fn [] (-scan-tree rootDir))
          "compileVs"    (fn [file rel] (-compile-cached file rel))
          "execShell"    (-exec-shell rootDir)
          "gitCommit"    (fn [message] (-git-commit rootDir message))
          "termNew"      (fn [] (-term-new rootDir))
          "termExists"   (fn [id] (.has (vs.core/aget -state "termSessions") id))
          "termAttach"   (fn [id req res] (-term-attach! id req res))
          "termInput"    (fn [id text] (-term-input! id text))
          "termWrite"    (fn [id s] (-term-input! id s))
          "termClose"    (fn [id] (-term-close! id))
          "readBodyText" (fn [req] (-read-body-text req))
          "origHandler"  origHandler))

;; ── the launcher ───────────────────────────────────────────────────

(defn- -opt
  "opts.k ?? opts[':k'] ?? dflt"
  [opts k kk dflt]
  (let [v (vs.core/aget opts k)]
    (if (not (nil? v))
      v
      (let [v2 (vs.core/aget opts kk)] (if (not (nil? v2)) v2 dflt)))))

(defn- -is-dir? [absPath]
  (try (js/Boolean (.isDirectory (.statSync -fs absPath))) (catch :default _ (js/Boolean false))))

(defn- -read-or-empty [absPath]
  (try (.readFileSync -fs absPath "utf-8") (catch :default _ "")))

(defn- -install-twins!
  "The provider modules and the peer-server module, installed into the runtime
   once each (distinctive-member probes); the runtime's $ns."
  [rt]
  (.then (js/Promise.all
           (js/Array.of (js/import "../../vs/provider_boot_artifact.mjs")
                        (js/import "../../vs/provider/atom_native.vs.js")
                        (js/import "../../vs/provider/blob_native.vs.js")
                        (js/import "../../vs/provider/system.vs.js")
                        (js/import "../../vs/provider/extensions.vs.js")
                        (js/import "../../vs/net/peer_server.vs.js")))
         (fn [ms]
           (let [ns (vs.core/aget rt "$ns")]
             (when (nil? (vs.core/aget ns "vs.provider/protocols")) (.install (vs.core/aget ms 0) rt ns))
             (when (nil? (vs.core/aget ns "vs.provider.atom-native/nativeAtomProvider")) (.install (vs.core/aget ms 1) rt ns))
             (when (nil? (vs.core/aget ns "vs.provider.blob-native/nativeBlobProvider")) (.install (vs.core/aget ms 2) rt ns))
             (when (nil? (vs.core/aget ns "vs.provider.system/createSystem")) (.install (vs.core/aget ms 3) rt ns))
             (when (nil? (vs.core/aget ns "vs.provider.extensions/memoryVaultProvider")) (.install (vs.core/aget ms 4) rt ns))
             (when (nil? (vs.core/aget ns "vs.net.peer-server/PeerServer")) (.install (vs.core/aget ms 5) rt ns))
             ns))))

(defn- -make-system [ns]
  ((vs.core/aget ns "vs.provider.system/createSystem") "veil-editor"
    (js-obj "atom"  ((vs.core/aget ns "vs.provider.atom-native/nativeAtomProvider") (js-obj "port" -1 "gcInterval" 0))
            "blob"  ((vs.core/aget ns "vs.provider.blob-native/nativeBlobProvider") (js-obj "port" 0))
            "vault" ((vs.core/aget ns "vs.provider.extensions/memoryVaultProvider"))
            "sql"   ((vs.core/aget ns "vs.provider.extensions/memorySqlProvider"))
            "kv"    ((vs.core/aget ns "vs.provider.extensions/memoryKvProvider")))))

(defn- -open-cmd [url]
  (let [plat js/process.platform]
    (if (js/Object.is plat "darwin")
      (.concat "open -na \"Google Chrome\" --args --app=\"" url "\" --new-window")
      (if (js/Object.is plat "win32")
        (.concat "start chrome --app=\"" url "\" --new-window")
        (.concat "google-chrome --app=\"" url "\" --new-window 2>/dev/null || chromium --app=\""
                 url "\" --new-window 2>/dev/null || xdg-open \"" url "\"")))))

(defn- -open-fallback-cmd [url]
  (let [plat js/process.platform]
    (if (js/Object.is plat "darwin") (.concat "open \"" url "\"")
      (if (js/Object.is plat "win32") (.concat "start \"" url "\"")
        (.concat "xdg-open \"" url "\"")))))

(defn- -maybe-open!
  "Chrome --app mode as a standalone window, else the default browser."
  [shouldOpen url]
  (when (and shouldOpen (not (js/Object.is (js/typeof js/process) "undefined")))
    (try (.exec -cp (-open-cmd url))
         (catch :default _ (try (.exec -cp (-open-fallback-cmd url)) (catch :default _2 nil))))
    nil))

(defn- -attach!
  "Wire the request handler onto the started server: the served CSS + boot
   text, the initial state for the browser, the platform object, and the
   dispatch through the instance (`_handleRequest` replaced after start)."
  [server rootDir title content initialFile fileTree]
  (let [veilCSS     (.readFileSync -fs (.resolve -path -dirname "veil.css") "utf-8")
        ;; the page's boot text is the standalone compile of boot_entry.vs, served
        ;; at /boot.js, the name the shell loads
        bootJS      (.readFileSync -fs (.resolve -path -dirname "boot_entry_vs_artifact.mjs") "utf-8")
        initState   (js/JSON.stringify (js-obj "content" content
                                               "file" (if (nil? initialFile) "" initialFile)
                                               "root" (.basename -path rootDir)
                                               "fileTree" fileTree))
        origHandler (.bind (.-_handleRequest server) server)
        veilBase    (.resolve -path -dirname "../..")
        langBase    (.resolve -path -dirname "../../../vs")
        platform    (-platform rootDir title veilCSS bootJS initState initialFile veilBase langBase origHandler)]
    (vs.core/aset server "vsRuntime" js/$)
    (vs.core/aset server "_handleRequest" (make-request-handler platform))
    (.set (vs.core/aget -state "editors") (.-port server) (js-obj "server" server "rootDir" rootDir))
    nil))

(defn- -launch! [ns port title rootDir content initialFile fileTree shouldOpen]
  (let [system (-make-system ns)
        server (js/Reflect.construct (vs.core/aget ns "vs.net.peer-server/PeerServer")
                 (js/Array.of (js-obj "port" port "title" title "appCode" "" "system" system)))]
    (.then (.start server)
           (fn [_]
             (-attach! server rootDir title content initialFile fileTree)
             (-maybe-open! shouldOpen (.-url server))
             (.-url server)))))

(defn editFile
  "Open the editor on a file (file mode) or a directory (directory mode, file
   tree sidebar). opts: port (0 = ephemeral), open (launch a browser), title —
   bare or ':k' keys. Resolves to the server URL."
  ([targetPath] (editFile targetPath nil))
  ([targetPath opts0]
   (let [opts        (if (nil? opts0) (js-obj) opts0)
         port        (-opt opts "port" ":port" 0)
         shouldOpen  (-opt opts "open" ":open" true)
         absPath     (.resolve -path (if (nil? targetPath) "." targetPath))
         isDir       (-is-dir? absPath)
         rootDir     (if isDir absPath (.dirname -path absPath))
         fileName    (.basename -path absPath)
         title       (-opt opts "title" ":title" (.concat "Veil — " fileName))
         content     (if isDir "" (-read-or-empty absPath))
         initialFile (if isDir nil (.relative -path rootDir absPath))
         fileTree    (-scan-tree rootDir)]
     (.then (-ensure-init)
            (fn [_]
              (let [rt ((.-_runtimeForJit (vs.core/aget -state "core")))]
                (.then (-install-twins! rt)
                       (fn [ns] (-launch! ns port title rootDir content initialFile fileTree shouldOpen)))))))))

(defn closeEditor
  "Stop the editor on `port`: every live PTY session is killed (they are not
   tracked per editor), then the peer server. Resolves when stopped."
  [port]
  (let [entry (.get (vs.core/aget -state "editors") port)]
    (if (nil? entry)
      (js/Promise.resolve nil)
      (do (.forEach (js/Array.from (.keys (vs.core/aget -state "termSessions"))) (fn [id] (-term-close! id)))
          (.then (.stop (vs.core/aget entry "server"))
                 (fn [_] (.delete (vs.core/aget -state "editors") port) nil))))))
