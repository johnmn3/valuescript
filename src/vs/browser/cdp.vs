(ns vs.browser.cdp
  "vs.browser.cdp — Chromium driven from VS over the DevTools protocol: the browser a child process (the host's `proc`
   family), its protocol a WebSocket over a socket (the `net` family), the frames and the messages written here. It
   replaces the Python Playwright drivers of the page checks (src/inspect/check.py, docs/examples/reagami_counter/check.py: John,
   no Python or bash in our pipeline). Only the protocol's DOM, Input, Page, Runtime-event and Emulation domains are
   used — the page is queried by CSS selectors and clicked at its elements' boxes; nothing is evaluated in it.

     (launch! opts)               Chromium headless: {:proc id :port p}; opts :exe (else $CHROMIUM, else
                                  /opt/pw-browsers/chromium) :width :height
     (open! b url)                a new page at url, its protocol connected: a page handle
     (call! pg method params)     one command's result (throws its error); events read meanwhile are kept
     (errors pg) (console pg)     the page's uncaught exceptions and console lines so far
     (failed pg)                  its failed requests and its answers of status 400 or more so far
     (all pg sel) (one pg sel)    node ids of a selector's matches (fresh each call); the first or nil
     (html pg id) (text pg id)    an element's outer HTML; its text (tags as spaces, entities decoded)
     (attrs pg id)                an element's attributes, a map
     (with-text pg sel s)         the first match whose text holds s, or nil
     (click! pg id)               a left click at the element's box centre (scrolled into view first)
     (type! pg id s)              the element focused, its contents selected, s inserted in their place
     (wait-until pg ms f)         f's value once it is truthy, polling every 250 ms, else nil after ms
     (close! b)                   the browser stopped" {:vs/lang true}
  (:require [System :as System] [vs.base.bin :as bin]
            [vs.cljs.json :as json]
            [vs.host :as host]
            [java.io.File :as f]
            [java.lang.System :as System]
            [clojure.string :as str]))

(defn- now-ms [] (System/currentTimeMillis))

;; ── the socket: bytes in, a buffer of what came ─────────────────────────────────────────────────────────────────
(defn- fill!
  "more bytes from the connection onto st's buffer; throws at the end of input"
  [st]
  (let [d (host/net-read (:h @st) 65536 :b64)]
    (when (nil? d) (throw (ex-info "cdp: the browser closed the connection" {})))
    (swap! st update :buf (fn [b] (bin/join [b (bin/from-b64 d)])))))

(defn- take! "the first n bytes of st's buffer, removed from it" [st n]
  (let [b (:buf @st)] (swap! st assoc :buf (bin/slice b n (bin/len b))) (bin/slice b 0 n)))

(defn- crlf2 "the offset just past the first CR LF CR LF in b, or nil" [b]
  (let [n (bin/len b)]
    (loop [i 0]
      (cond (> (+ i 4) n) nil
            (and (= 13 (bin/at b i)) (= 10 (bin/at b (+ i 1))) (= 13 (bin/at b (+ i 2))) (= 10 (bin/at b (+ i 3))))
            (+ i 4)
            :else (recur (inc i))))))

;; ── the WebSocket (RFC 6455): a client's frames are masked; the key here is zero, which leaves the bytes as they are ─
(defn- frame "a masked text frame of payload p (a binary)" [p]
  (let [n (bin/len p)
        head (cond (< n 126) [0x81 (bit-or 128 n)]
                   (< n 65536) [0x81 (bit-or 128 126) (bit-and (bit-shift-right n 8) 255) (bit-and n 255)]
                   :else [0x81 (bit-or 128 127) 0 0 0 0 (bit-and (unsigned-bit-shift-right n 24) 255)
                          (bit-and (bit-shift-right n 16) 255) (bit-and (bit-shift-right n 8) 255) (bit-and n 255)])]
    (bin/join [(bin/of-ints (concat head [0 0 0 0])) p])))

(defn- send-text! [st s]
  (host/net-write (:h @st) (bin/to-b64 (frame (vs.core/rt-bin-of s))) :b64))

(defn- read-frame!
  "the next frame: [opcode fin payload]"
  [st]
  (loop []
    (let [b (:buf @st) n (bin/len b)]
      (if (< n 2)
        (do (fill! st) (recur))
        (let [b0 (bin/at b 0) b1 (bin/at b 1) l7 (bit-and b1 127)
              [hs len] (cond (< l7 126) [2 l7]
                             (= l7 126) (if (< n 4) [nil nil] [4 (+ (* 256 (bin/at b 2)) (bin/at b 3))])
                             :else (if (< n 10) [nil nil]
                                       [10 (reduce (fn [a i] (+ (* a 256) (bin/at b i))) 0 (range 2 10))]))
              hs (when hs (if (pos? (bit-and b1 128)) (+ hs 4) hs))]
          (if (or (nil? hs) (< n (+ hs len)))
            (do (fill! st) (recur))
            (let [fr (take! st (+ hs len))]
              [(bit-and b0 15) (pos? (bit-and b0 128)) (bin/slice fr hs (+ hs len))])))))))

(defn- read-message!
  "the next text message (continuation frames joined); a ping is answered, a close throws"
  [st]
  (loop [parts []]
    (let [[op fin p] (read-frame! st)]
      (cond (= op 8) (throw (ex-info "cdp: the browser closed the WebSocket" {}))
            (= op 9) (do (host/net-write (:h @st) (bin/to-b64 (bin/join [(bin/of-ints [0x8A (bit-or 128 (bin/len p)) 0 0 0 0]) p])) :b64)
                         (recur parts))
            (= op 10) (recur parts)
            fin (vs.core/rt-bin-str (bin/join (conj parts p)))
            :else (recur (conj parts p))))))

(defn- ws-connect!
  "a WebSocket to ws://host:port/path: the connection's state"
  [hostname port path]
  (let [h (host/net-connect hostname port)
        st (atom {:h h :buf (binary) :id 0 :errors [] :console [] :failed []})]
    (host/net-write h (str "GET " path " HTTP/1.1\r\nHost: " hostname ":" port "\r\nUpgrade: websocket\r\n"
                           "Connection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n"
                           "Sec-WebSocket-Version: 13\r\n\r\n") :text)
    (loop []
      (if-let [e (crlf2 (:buf @st))]
        (let [head (vs.core/rt-bin-str (take! st e))]
          (when-not (re-find #"^HTTP/1\.1 101" head)
            (throw (ex-info (str "cdp: the WebSocket upgrade was refused: " (first (str/split-lines head))) {})))
          st)
        (do (fill! st) (recur))))))

;; ── the protocol ────────────────────────────────────────────────────────────────────────────────────────────────
(defn- event! [st m]
  (let [method (get m "method") p (get m "params")]
    (cond
      (= method "Runtime.exceptionThrown")
      (let [d (get p "exceptionDetails")]
        (swap! st update :errors conj (or (get-in d ["exception" "description"]) (get d "text") "an exception")))
      (= method "Runtime.consoleAPICalled")
      (swap! st update :console conj
             (str (get p "type") ": " (str/join " " (map (fn [a] (str (or (get a "value") (get a "description") ""))) (get p "args")))))
      (= method "Network.loadingFailed")
      (swap! st update :failed conj (str (get p "requestId") " " (get p "errorText")))
      (and (= method "Network.responseReceived") (>= (or (get-in p ["response" "status"]) 0) 400))
      (swap! st update :failed conj (str (get-in p ["response" "status"]) " " (get-in p ["response" "url"])))
      :else nil)))

(defn call!
  "the result of the protocol command `method` with `params` (a map); a command's error throws"
  ([pg method] (call! pg method {}))
  ([pg method params]
   (let [id (:id (swap! pg update :id inc))]
     (send-text! pg (json/write-str {"id" id "method" method "params" params}))
     (loop []
       (let [m (json/read-str (read-message! pg))]
         (cond (not= id (get m "id")) (do (when (get m "method") (event! pg m)) (recur))
               (get m "error") (throw (ex-info (str "cdp: " method ": " (get-in m ["error" "message"])) {:error (get m "error")}))
               :else (get m "result")))))))

(defn errors [pg] (:errors @pg))
(defn console [pg] (:console @pg))
(defn failed "the page's failed requests and its answers of status 400 or more" [pg] (:failed @pg))

;; ── the browser ─────────────────────────────────────────────────────────────────────────────────────────────────
(defn- exe [opts]
  (or (:exe opts) (let [e (System/getenv "CHROMIUM")] (when (and e (not= e "")) e)) "/opt/pw-browsers/chromium"))

(defn launch!
  "Chromium headless with its DevTools port: {:proc id :port p :dir profile}; its stderr names the port"
  [opts]
  (let [dir (str "/tmp/vs-cdp-" (now-ms))
        err (str dir ".err")
        id (host/proc-spawn [(exe opts) "--headless=new" "--no-sandbox" "--disable-gpu" "--no-first-run"
                             "--remote-debugging-port=0" (str "--user-data-dir=" dir)
                             (str "--window-size=" (or (:width opts) 1400) "," (or (:height opts) 900)) "about:blank"]
                            {:in :null :out :null :err :file :err-file err :session true})
        deadline (+ (now-ms) 60000)]
    (loop []
      (let [t (let [r (f/-hread err)] (when-not (number? r) r))
            m (when t (re-find #"DevTools listening on ws://127\.0\.0\.1:(\d+)/" t))]
        (cond m {:proc id :port (parse-long (second m)) :dir dir}
              (> (now-ms) deadline) (throw (ex-info (str "cdp: Chromium named no DevTools port in 60 s: " t) {}))
              :else (do (host/timer-wait 200) (recur)))))))

(defn open!
  "a new page at url (the browser's /json/new), its protocol connected and its events on (Page, Runtime, DOM), the
   viewport the browser's: the page handle"
  [b url]
  ;; the target is made blank and navigated over the protocol: the URL then travels in the JSON params, never in
  ;; /json/new's query (MEASURED: a data: URL there came back as no JSON)
  (let [r (host/fetch (str "http://127.0.0.1:" (:port b) "/json/new?about:blank") {:method "PUT"})
        t (when (string? (:body r)) (try (json/read-str (:body r)) (catch Exception e nil)))
        ws (get t "webSocketDebuggerUrl")
        _ (when-not ws (throw (ex-info (str "cdp: /json/new answered no target: " (pr-str r)) {})))
        [_ hp path] (re-find #"^ws://([^/]+)(/.*)$" ws)
        [hn p] (str/split hp #":")
        pg (ws-connect! hn (parse-long p) path)]
    (call! pg "Page.enable")
    (call! pg "Runtime.enable")
    (call! pg "DOM.enable")
    (call! pg "Network.enable")
    (call! pg "Page.navigate" {"url" url})
    pg))

(defn close!
  "the browser stopped (SIGTERM to its group, then SIGKILL)"
  [b]
  (try (host/proc-kill (:proc b) 15) (catch Exception e nil))
  (host/timer-wait 300)
  (try (host/proc-kill (:proc b) 9) (catch Exception e nil))
  (try (host/proc-wait (:proc b)) (catch Exception e nil))
  nil)

;; ── the page's DOM ──────────────────────────────────────────────────────────────────────────────────────────────
(defn- root [pg] (get-in (call! pg "DOM.getDocument" {"depth" 0}) ["root" "nodeId"]))

(defn all "the node ids of selector sel's matches, in document order" [pg sel]
  (vec (get (call! pg "DOM.querySelectorAll" {"nodeId" (root pg) "selector" sel}) "nodeIds")))

(defn one "the first match of sel, or nil" [pg sel] (first (all pg sel)))

(defn html "the element's outer HTML" [pg id] (get (call! pg "DOM.getOuterHTML" {"nodeId" id}) "outerHTML"))

(defn- entities [s]
  (-> s (str/replace "&lt;" "<") (str/replace "&gt;" ">") (str/replace "&quot;" "\"") (str/replace "&#39;" "'")
      (str/replace "&nbsp;" " ") (str/replace "&amp;" "&")))

(defn text
  "the element's text: its outer HTML with every tag a space and the entities decoded (a block's text is apart from
   the next one's, as innerText keeps it)"
  [pg id]
  (entities (str/replace (html pg id) #"<[^>]*>" " ")))

(defn attrs "the element's attributes, a map of name to value" [pg id]
  (apply hash-map (get (call! pg "DOM.getAttributes" {"nodeId" id}) "attributes")))

(defn with-text "the first match of sel whose text holds s, or nil" [pg sel s]
  (some (fn [id] (when (str/includes? (text pg id) s) id)) (all pg sel)))

(defn click!
  "a left click at the centre of the element's border box, scrolled into view first"
  [pg id]
  (call! pg "DOM.scrollIntoViewIfNeeded" {"nodeId" id})
  (let [q (get-in (call! pg "DOM.getBoxModel" {"nodeId" id}) ["model" "border"])
        x (/ (double (+ (nth q 0) (nth q 2) (nth q 4) (nth q 6))) 4)   ; a double: whole-number quads make no ratio
        y (/ (double (+ (nth q 1) (nth q 3) (nth q 5) (nth q 7))) 4)
        ev (fn [t] {"type" t "x" x "y" y "button" "left" "buttons" (if (= t "mouseReleased") 0 1) "clickCount" 1})]
    (call! pg "Input.dispatchMouseEvent" {"type" "mouseMoved" "x" x "y" y})
    (call! pg "Input.dispatchMouseEvent" (ev "mousePressed"))
    (call! pg "Input.dispatchMouseEvent" (ev "mouseReleased"))
    nil))

(defn type!
  "the element focused, its contents selected and s inserted in their place (Playwright's fill)"
  [pg id s]
  (call! pg "DOM.focus" {"nodeId" id})
  (call! pg "Input.dispatchKeyEvent" {"type" "rawKeyDown" "key" "a" "code" "KeyA" "windowsVirtualKeyCode" 65
                                      "modifiers" 2 "commands" ["selectAll"]})
  (call! pg "Input.dispatchKeyEvent" {"type" "keyUp" "key" "a" "code" "KeyA" "windowsVirtualKeyCode" 65 "modifiers" 2})
  (call! pg "Input.insertText" {"text" s})
  nil)

(defn wait-until
  "f's value once it is truthy, polling every 250 ms; nil when ms pass first"
  [pg ms f]
  (let [deadline (+ (now-ms) ms)]
    (loop []
      (let [v (try (f) (catch Exception e nil))]
        (cond v v
              (> (now-ms) deadline) nil
              :else (do (host/timer-wait 250) (recur)))))))
